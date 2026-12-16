-- =========================================================================================
-- FS25_GlobalMarket - GlobalMarketAnimalOnlineTrade.lua
-- Cross-server animal market (spec section 3.7): buying online listings and the
-- settlements LISTING_SOLD / LISTING_EXPIRED / LISTING_BOUGHT. A purchase is booked only
-- through the redelivered LISTING_BOUGHT settlement; the buyer's delivery choice (barn or
-- pickup at the animal dealer) stays local and is kept with the request (persisted).
-- Author: D-S-Agrarservice
-- =========================================================================================

-- A purchase request without backend answer releases its money reservation after this time
GlobalMarketAnimalOnline.BUY_TIMEOUT_MS = 300000
-- Purchase requests remembered (persisted) until they are rejected or settled
GlobalMarketAnimalOnline.MAX_BUY_LOG = 64

-- Backend rejection reasons mapped to the local reason texts
local BUY_REJECT_REASONS = {
    LISTING_NOT_FOUND = "listingNotFound",
    LISTING_SOLD = "listingBusy",
    LISTING_BUSY = "listingBusy",
    OWN_LISTING = "ownListing"
}

-- =========================================================================
-- BUYING (Server)
-- =========================================================================

---Returns an online listing by its backend ID (foreign or own server)
---@param remoteId string
---@return table|nil listing
function GlobalMarket:findOnlineAnimalListingByRemoteId(remoteId)
    if remoteId == nil or remoteId == "" then
        return nil
    end
    for _, list in ipairs({ self.onlineAnimalListings or {}, self.animalListings or {} }) do
        for _, listing in ipairs(list) do
            if listing.isOnline and listing.remoteId == remoteId then
                return listing
            end
        end
    end
    return nil
end

---Returns the money a farm has reserved for open online purchase requests
---@param farmId number
---@return number
function GlobalMarket:getReservedOnlineAnimalMoney(farmId)
    local sum = 0
    for _, buy in pairs(self.pendingAnimalBuys or {}) do
        if buy.farmId == farmId then
            sum = sum + (buy.price or 0)
        end
    end
    if self.getPendingOnlineAnimalBidMoney ~= nil then
        sum = sum + self:getPendingOnlineAnimalBidMoney(farmId)
    end
    return sum
end

---Remembers a purchase request with the buyer's delivery choice (outlives the reservation and a restart)
---@param entry table { actionId, farmId, deliveryMode, barnId }
function GlobalMarket:addAnimalBuyLog(entry)
    self.animalBuyLog = self.animalBuyLog or {}
    table.insert(self.animalBuyLog, entry)
    while #self.animalBuyLog > GlobalMarketAnimalOnline.MAX_BUY_LOG do
        table.remove(self.animalBuyLog, 1)
    end
end

---Returns and forgets a purchase request that was rejected or settled
---@param actionId string|nil
---@return table|nil entry
function GlobalMarket:removeAnimalBuyLog(actionId)
    for i, entry in ipairs(self.animalBuyLog or {}) do
        if entry.actionId == actionId then
            return table.remove(self.animalBuyLog, i)
        end
    end
    return nil
end

---Validates an online purchase and returns its price parts (same checks as a local purchase)
---@param remoteId string
---@param buyerFarmId number
---@param deliveryMode number GlobalMarket.ANIMAL_DELIVERY
---@param targetBarn table|nil
---@return table|nil purchase { listing, price, fee, numAnimals }
---@return string|nil reason
function GlobalMarket:getOnlineAnimalPurchase(remoteId, buyerFarmId, deliveryMode, targetBarn)
    if not self:getAreOnlineAnimalsAvailable() then
        return nil, "onlineUnavailable"
    end
    if not GlobalMarketAnimalListings.getIsPlayerFarm(buyerFarmId) then
        return nil, "notOwned"
    end
    local listing = self:findOnlineAnimalListingByRemoteId(remoteId)
    if listing == nil then
        return nil, "listingNotFound"
    end
    if listing.status ~= GlobalMarket.ANIMAL_LISTING_STATUS.OPEN then
        return nil, "listingBusy"
    end
    if GlobalMarket.getIsAnimalAuction(listing) then
        return nil, "isAuction"
    end
    if not listing.isRemote and listing.sellerFarmId == buyerFarmId then
        return nil, "ownListing"
    end
    local snapshot = listing.snapshot
    local numAnimals = GlobalMarketAnimalListings.getNumAnimals(snapshot)
    local price = GlobalMarketAnimalListings.getListingPrice(listing)
    if not GlobalMarketAnimalListings.getIsResolved(snapshot) or price == nil or numAnimals <= 0 then
        return nil, "notAvailable"
    end
    local fee = 0
    local D = GlobalMarket.ANIMAL_DELIVERY
    if deliveryMode == D.BARN then
        if targetBarn ~= nil and not GlobalMarketAnimalListings.getIsBarn(targetBarn) then
            return nil, "invalid"
        end
        if targetBarn == nil and #GlobalMarketAnimalListings.getFarmBarns(buyerFarmId, snapshot.cluster:getSubTypeIndex()) == 0 then
            return nil, "noBarn"
        end
        if GlobalMarket.getAnimalBarnCapacity(buyerFarmId, snapshot, targetBarn) < numAnimals then
            return nil, "noSpace"
        end
        fee = math.floor(GlobalMarketAnimalListings.getTransportFee(snapshot) + 0.5)
    elseif deliveryMode == D.PICKUP then
        if not GlobalMarket.getHasAnimalDealer() then
            return nil, "noDealer"
        end
    else
        return nil, "invalid"
    end
    if g_currentMission:getMoney(buyerFarmId) - self:getReservedOnlineAnimalMoney(buyerFarmId) < price + fee then
        return nil, "notEnoughMoney"
    end
    return { listing = listing, price = price, fee = fee, numAnimals = numAnimals }, nil
end

---Sends BUY_LISTING for an online listing; money is reserved, charged with LISTING_BOUGHT
---@param remoteId string
---@param buyerFarmId number
---@param deliveryMode number GlobalMarket.ANIMAL_DELIVERY
---@param targetBarn table|nil
---@return table|nil purchase
---@return string|nil reason
function GlobalMarket:buyOnlineAnimalListing(remoteId, buyerFarmId, deliveryMode, targetBarn)
    if g_server == nil then
        return nil, "notServer"
    end
    local purchase, reason = self:getOnlineAnimalPurchase(remoteId, buyerFarmId, deliveryMode, targetBarn)
    if purchase == nil then
        return nil, reason
    end
    local payload = { subAction = "BUY_LISTING", farmId = buyerFarmId,
        farmName = self:formatOnlineIssuerDisplayName(buyerFarmId), remoteId = remoteId }
    if not self:dispatchAnimalAction(payload) then
        return nil, "onlineUnavailable"
    end
    self.pendingAnimalBuys = self.pendingAnimalBuys or {}
    self.pendingAnimalBuys[payload.actionId] = {
        farmId = buyerFarmId,
        remoteId = remoteId,
        price = purchase.price + purchase.fee,
        createdAtMs = g_time or 0
    }
    self:addAnimalBuyLog({
        actionId = payload.actionId,
        farmId = buyerFarmId,
        deliveryMode = deliveryMode,
        barnId = (targetBarn ~= nil and targetBarn.getUniqueId ~= nil) and targetBarn:getUniqueId() or nil
    })
    purchase.listing.status = GlobalMarket.ANIMAL_LISTING_STATUS.BUYING
    self:broadcastAnimalMarketState()
    return purchase, nil
end

---Applies the backend answer to an own BUY_LISTING request (the animals come with LISTING_BOUGHT)
---@param result table
---@return boolean changed
function GlobalMarket:applyAnimalBuyResult(result)
    if result.status ~= "ACCEPTED" then
        self:removeAnimalBuyLog(result.actionId)
    end
    local buy = (self.pendingAnimalBuys or {})[result.actionId]
    if buy == nil then
        return false
    end
    if result.status == "ACCEPTED" then
        buy.accepted = true
        return false
    end
    self.pendingAnimalBuys[result.actionId] = nil
    local listing = self:findOnlineAnimalListingByRemoteId(buy.remoteId)
    if listing ~= nil and listing.status == GlobalMarket.ANIMAL_LISTING_STATUS.BUYING then
        listing.status = GlobalMarket.ANIMAL_LISTING_STATUS.OPEN
    end
    GlobalMarketAnimalOnline.notifyResult(self, buy.farmId,
        BUY_REJECT_REASONS[result.reason] or GlobalMarketAnimalOnline.getRejectCode(result.reason))
    return true
end

---Releases purchase reservations without backend answer (called once per second on the server)
function GlobalMarket:updateOnlineAnimalBuys()
    if self.pendingAnimalBuys == nil or next(self.pendingAnimalBuys) == nil then
        return
    end
    local now = g_time or 0
    for actionId, buy in pairs(self.pendingAnimalBuys) do
        if now - (buy.createdAtMs or 0) >= GlobalMarketAnimalOnline.BUY_TIMEOUT_MS then
            self.pendingAnimalBuys[actionId] = nil
            local listing = self:findOnlineAnimalListingByRemoteId(buy.remoteId)
            if not buy.accepted and listing ~= nil and listing.status == GlobalMarket.ANIMAL_LISTING_STATUS.BUYING then
                listing.status = GlobalMarket.ANIMAL_LISTING_STATUS.OPEN
                self:broadcastAnimalMarketState()
            end
        end
    end
end

-- =========================================================================
-- SETTLEMENTS (Server)
-- =========================================================================

---Finds the own online listing a settlement refers to (remoteId, or createActionId if the create result was lost)
---@param settlement table
---@return table|nil listing
function GlobalMarket:findOwnOnlineAnimalListing(settlement)
    for _, listing in ipairs(self.animalListings or {}) do
        if listing.isOnline and ((settlement.remoteId ~= "" and listing.remoteId == settlement.remoteId)
            or (settlement.createActionId ~= "" and listing.createActionId == settlement.createActionId)) then
            return listing
        end
    end
    return nil
end

---Returns a settlement price factor limited to the online animal range (auction start minimum to buy-now maximum)
---@param factor number|nil
---@param fallback number Used for a missing or non-positive factor
---@return number
function GlobalMarket.getOnlineAnimalFactor(factor, fallback)
    local cfg = GlobalMarketAuction.CONFIG
    if (tonumber(factor) or 0) <= 0 then
        factor = fallback
    end
    return GlobalMarket.clampOnlineNumber(factor, cfg.START_FACTOR_MIN, cfg.BUY_NOW_FACTOR_MAX, 1)
end

---LISTING_SOLD: pays the seller priceFactor x the dealer value at listing time and closes the listing
---@param settlement table
function GlobalMarket:applyAnimalSoldSettlement(settlement)
    local listing = self:findOwnOnlineAnimalListing(settlement)
    if listing == nil then
        return
    end
    local factor = GlobalMarket.getOnlineAnimalFactor(settlement.priceFactor, listing.priceFactor or 1)
    local value = listing.listedValue or 0
    if value <= 0 then
        value = GlobalMarketAnimalListings.getDealerValue(listing.snapshot) or 0
    end
    local payout = math.floor(value * factor + 0.5)
    local numAnimals = GlobalMarketAnimalListings.getNumAnimals(listing.snapshot)
    self:removeAnimalListing(listing)
    if GlobalMarketAnimalListings.getIsPlayerFarm(listing.sellerFarmId) then
        g_currentMission:addMoney(payout, listing.sellerFarmId, MoneyType.SOLD_ANIMALS, true, true)
        self:notifyAnimalMarketFarms(GlobalMarket.ANIMAL_NOTICE.SOLD, listing.sellerFarmId, 0, listing.snapshot.subTypeName,
            numAnimals, payout, settlement.otherName or "")
    end
end

---LISTING_EXPIRED: returns the animals in escrow to their seller
---@param settlement table
function GlobalMarket:applyAnimalExpiredSettlement(settlement)
    local listing = self:findOwnOnlineAnimalListing(settlement)
    if listing == nil then
        return
    end
    self:notifyAnimalMarketFarms(GlobalMarket.ANIMAL_NOTICE.EXPIRED, listing.sellerFarmId, 0, listing.snapshot.subTypeName,
        GlobalMarketAnimalListings.getNumAnimals(listing.snapshot), 0, "")
    self:returnAnimalListing(listing)
end

---Returns the barn chosen with a purchase request if it still belongs to the buyer
---@param barnId string|nil
---@param farmId number
---@return table|nil barn
local function resolveTargetBarn(barnId, farmId)
    if barnId == nil or barnId == "" or g_currentMission.placeableSystem == nil then
        return nil
    end
    local barn = g_currentMission.placeableSystem:getPlaceableByUniqueId(barnId)
    if GlobalMarketAnimalListings.getIsBarn(barn) and barn:getOwnerFarmId() == farmId then
        return barn
    end
    return nil
end

---LISTING_BOUGHT: charges the buyer and delivers the animals as chosen with the request
---@param settlement table
function GlobalMarket:applyAnimalBoughtSettlement(settlement)
    if (self.pendingAnimalBuys or {})[settlement.buyActionId] ~= nil then
        self.pendingAnimalBuys[settlement.buyActionId] = nil
    end
    local request = self:removeAnimalBuyLog(settlement.buyActionId) or {}
    -- The bought foreign listing is gone from the market
    for i, listing in ipairs(self.onlineAnimalListings or {}) do
        if listing.remoteId == settlement.remoteId then
            table.remove(self.onlineAnimalListings, i)
            break
        end
    end
    if self.isOrphanedOnlineRemoteId ~= nil and self:isOrphanedOnlineRemoteId(settlement.buyActionId) then
        -- Bought by a deleted farm: acknowledged, never booked onto a farm with the same ID
        if self.debugManager ~= nil then
            self.debugManager:info("AnimalOnline: LISTING_BOUGHT %s belongs to a deleted farm, dropped.", settlement.settlementId)
        end
        return
    end
    local farmId = settlement.targetFarmId
    if not GlobalMarketAnimalListings.getIsPlayerFarm(farmId) then
        if self.debugManager ~= nil then
            self.debugManager:warning("AnimalOnline: LISTING_BOUGHT %s for missing farm %d, dropped.", settlement.settlementId, farmId or 0)
        end
        return
    end
    local snapshot = settlement.snapshot
    local auctionBid = (self.animalBids or {})[settlement.buyActionId]
    if not GlobalMarketAnimalListings.getIsResolved(snapshot) or GlobalMarketAnimalListings.getNumAnimals(snapshot) <= 0 then
        -- Breed not on this server (any more): nothing to deliver, nothing charged, a held bid goes back
        if auctionBid ~= nil then
            self:releaseOnlineAnimalBid(settlement.buyActionId)
        end
        GlobalMarketAnimalOnline.notifyResult(self, farmId, "notAvailable")
        if self.debugManager ~= nil then
            self.debugManager:warning("AnimalOnline: LISTING_BOUGHT %s with breed '%s' not available here, dropped.",
                settlement.settlementId, tostring(settlement.subTypeName))
        end
        return
    end
    if auctionBid ~= nil then
        self:applyOnlineAnimalAuctionWin(settlement, auctionBid)
        return
    end

    local D = GlobalMarket.ANIMAL_DELIVERY
    local N = GlobalMarket.ANIMAL_NOTICE
    local deliveryMode = (request.deliveryMode == D.PICKUP and GlobalMarket.getHasAnimalDealer()) and D.PICKUP or D.BARN
    local factor = GlobalMarket.getOnlineAnimalFactor(settlement.priceFactor, 1)
    local numAnimals = GlobalMarketAnimalListings.getNumAnimals(snapshot)
    local price = math.floor((GlobalMarketAnimalListings.getDealerValue(snapshot) or 0) * factor + 0.5)
    local fee = (deliveryMode == D.BARN) and math.floor(GlobalMarketAnimalListings.getTransportFee(snapshot) + 0.5) or 0
    local total = price + fee
    g_currentMission:addMoney(-total, farmId, MoneyType.NEW_ANIMALS_COST, true, true)

    if deliveryMode == D.BARN then
        local barn = resolveTargetBarn(request.barnId, farmId)
        if barn ~= nil then
            self:restoreAnimalsToSource(barn, snapshot, farmId)
        else
            self:deliverAnimalsToFarmBarns(snapshot, farmId)
            -- Barns filled up since the request: the rest waits in the pickup box and is retried hourly
            if GlobalMarketAnimalListings.getNumAnimals(snapshot) > 0 then
                self:addAnimalPickup(farmId, snapshot, GlobalMarket.ANIMAL_PICKUP_REASON.RETURN)
            end
        end
        self:notifyAnimalMarketFarms(N.BOUGHT, farmId, 0, snapshot.subTypeName, numAnimals, total, "")
    else
        self:addAnimalPickup(farmId, snapshot, GlobalMarket.ANIMAL_PICKUP_REASON.BOUGHT)
        self:notifyAnimalMarketFarms(N.BOUGHT_PICKUP, farmId, 0, snapshot.subTypeName, numAnimals, total, "")
    end
    if self.debugManager ~= nil then
        self.debugManager:info("AnimalOnline: %s bought %d x %s for %d (+%d transport fee, %s).", settlement.settlementId,
            numAnimals, snapshot.subTypeName, price, fee, deliveryMode == D.BARN and "barn delivery" or "dealer pickup")
    end
end

---Applies settlements once (shared deduplication log with contracts and vehicles). They are acknowledged
---after the next save (GlobalMarketSettlementAck), so a crash redelivers what the savegame does not contain.
---@param settlements table
---@return boolean changed
function GlobalMarket:applyAnimalSettlements(settlements)
    local ownServerId = self:ensureServerInstanceId()
    local acks = {}
    local changed = false
    for _, s in ipairs(settlements) do
        if s.targetServerId == "" or s.targetServerId == ownServerId then
            if not (self.processedSettlementLookup or {})[s.settlementId] then
                if s.type == "LISTING_SOLD" then
                    self:applyAnimalSoldSettlement(s)
                elseif s.type == "LISTING_EXPIRED" then
                    self:applyAnimalExpiredSettlement(s)
                elseif s.type == "LISTING_BOUGHT" then
                    self:applyAnimalBoughtSettlement(s)
                elseif s.type == "BID_REFUND" then
                    self:applyAnimalBidRefundSettlement(s)
                elseif self.debugManager ~= nil then
                    self.debugManager:warning("AnimalOnline: Unknown settlement type '%s' (%s) acknowledged.", s.type, s.settlementId)
                end
                self:markSettlementProcessed(s.settlementId)
                self:deferSettlementAck(GlobalMarketSettlementAck.ANIMALS, s.settlementId)
                changed = true
            elseif not self:isSettlementAckDeferred(s.settlementId) then
                -- Saved earlier, but the ACK was lost or not possible
                table.insert(acks, s.settlementId)
            end
        end
    end
    self:sendSettlementAck(GlobalMarketSettlementAck.ANIMALS, table.concat(acks, ","))
    return changed
end

-- =========================================================================
-- DELETED FARMS & SAVEGAME (Server)
-- =========================================================================

---Drops the purchase requests of a deleted farm, so a new farm with the reused ID inherits nothing
---@param farmId number
---@return boolean changed
function GlobalMarket:cleanupAnimalBuysForDeletedFarm(farmId)
    local changed = false
    -- Late LISTING_BOUGHT settlements are recognized by the actionId (persisted orphan list)
    for i = #(self.animalBuyLog or {}), 1, -1 do
        local entry = self.animalBuyLog[i]
        if entry.farmId == farmId then
            self:markOrphanedOnlineRemoteId(entry.actionId)
            table.remove(self.animalBuyLog, i)
        end
    end
    for actionId, buy in pairs(self.pendingAnimalBuys or {}) do
        if buy.farmId == farmId then
            self:markOrphanedOnlineRemoteId(actionId)
            self.pendingAnimalBuys[actionId] = nil
            local listing = self:findOnlineAnimalListingByRemoteId(buy.remoteId)
            if not buy.accepted and listing ~= nil and listing.status == GlobalMarket.ANIMAL_LISTING_STATUS.BUYING then
                listing.status = GlobalMarket.ANIMAL_LISTING_STATUS.OPEN
            end
            changed = true
        end
    end
    return changed
end

---Writes the open purchase requests below the animal market key
---@param xmlFile table
---@param rootKey string
function GlobalMarket:saveAnimalBuysToXml(xmlFile, rootKey)
    for i, entry in ipairs(self.animalBuyLog or {}) do
        local key = string.format("%s.openBuy(%d)", rootKey, i - 1)
        xmlFile:setString(key .. "#actionId", entry.actionId)
        xmlFile:setInt(key .. "#farmId", entry.farmId)
        xmlFile:setInt(key .. "#deliveryMode", entry.deliveryMode or GlobalMarket.ANIMAL_DELIVERY.BARN)
        if entry.barnId ~= nil then
            xmlFile:setString(key .. "#barnId", entry.barnId)
        end
    end
end

---Reads the open purchase requests (the money reservation itself is not kept)
---@param xmlFile table
---@param rootKey string
function GlobalMarket:loadAnimalBuysFromXml(xmlFile, rootKey)
    self.animalBuyLog = {}
    self.pendingAnimalBuys = {}
    xmlFile:iterate(rootKey .. ".openBuy", function(_, key)
        local actionId = xmlFile:getString(key .. "#actionId", "")
        if actionId ~= "" then
            self:addAnimalBuyLog({
                actionId = actionId,
                farmId = xmlFile:getInt(key .. "#farmId", 0),
                deliveryMode = xmlFile:getInt(key .. "#deliveryMode", GlobalMarket.ANIMAL_DELIVERY.BARN),
                barnId = xmlFile:getString(key .. "#barnId")
            })
        end
    end)
end
