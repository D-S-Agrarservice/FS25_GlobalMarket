-- =========================================================================================
-- FS25_GlobalMarket - GlobalMarketAnimalOnlineAuction.lua
-- Cross-server animal auctions (spec section 3.8): bids of this server's farms on online
-- auctions. The backend runs the auction; money moves only like this:
-- * PLACE_BID / buy-now BUY_LISTING sent: the amount is reserved (not taken yet)
-- * ACCEPTED result: the amount is taken into escrow (HELD)
-- * REJECTED result: the reservation is released
-- * BID_REFUND settlement: a HELD amount goes back to the farm
-- * LISTING_BOUGHT settlement: the win; charged only if the amount was never HELD
-- Every accepted bid ends with exactly one BID_REFUND or LISTING_BOUGHT.
-- Author: D-S-Agrarservice
-- =========================================================================================

GlobalMarketAnimalOnline.BID_STATE = {
    PENDING = "PENDING",          -- Sent, reserved, no answer yet
    HELD = "HELD",                -- Accepted, money in escrow
    UNCONFIRMED = "UNCONFIRMED"   -- No answer in time: reservation released, no money held
}
-- A bid without answer releases its reservation after this time (the record stays for its settlement)
GlobalMarketAnimalOnline.BID_TIMEOUT_MS = 300000
GlobalMarketAnimalOnline.MAX_BIDS = 64
-- Active bids per farm the online market accepts
GlobalMarketAnimalOnline.MAX_BIDS_PER_FARM = 20

local EPSILON = 0.0001

---Returns the money a farm has reserved for bids without answer
---@param farmId number
---@return number
function GlobalMarket:getPendingOnlineAnimalBidMoney(farmId)
    local sum = 0
    for _, bid in pairs(self.animalBids or {}) do
        if bid.farmId == farmId and bid.state == GlobalMarketAnimalOnline.BID_STATE.PENDING then
            sum = sum + (bid.amount or 0)
        end
    end
    return sum
end

---Returns the farms of this server with an open bid on an online auction
---@param remoteId string
---@return table farmId -> true
function GlobalMarket:getOnlineAnimalBidFarms(remoteId)
    local farms = {}
    for _, bid in pairs(self.animalBids or {}) do
        if bid.remoteId == remoteId then
            farms[bid.farmId] = true
        end
    end
    return farms
end

---Counts the bid records (pending, held, unconfirmed)
---@param gm table
---@return number
local function countBids(gm)
    local count = 0
    for _ in pairs(gm.animalBids or {}) do
        count = count + 1
    end
    return count
end

---Counts a farm's bid records on other auctions (a raise replaces the farm's bid on the same auction)
---@param gm table
---@param farmId number
---@param remoteId string
---@return number
local function countFarmBids(gm, farmId, remoteId)
    local count = 0
    for _, bid in pairs(gm.animalBids or {}) do
        if bid.farmId == farmId and bid.remoteId ~= remoteId then
            count = count + 1
        end
    end
    return count
end

---Validates the common preconditions of a bid on an online auction
---@param remoteId string
---@param farmId number
---@return table|nil listing
---@return number|nil baseValue Local dealer value of the animals
---@return string|nil reason
function GlobalMarket:getOnlineAnimalAuctionForBid(remoteId, farmId)
    if g_server == nil then
        return nil, nil, "notServer"
    end
    if not self:getAreOnlineAnimalAuctionsAvailable() then
        return nil, nil, "onlineUnavailable"
    end
    if not GlobalMarketAnimalListings.getIsPlayerFarm(farmId) then
        return nil, nil, "notOwned"
    end
    local listing = self:findOnlineAnimalListingByRemoteId(remoteId)
    if listing == nil then
        return nil, nil, "listingNotFound"
    end
    if not GlobalMarket.getIsAnimalAuction(listing) then
        return nil, nil, "notAuction"
    end
    if listing.status ~= GlobalMarket.ANIMAL_LISTING_STATUS.OPEN then
        return nil, nil, "listingBusy"
    end
    if not listing.isRemote and listing.sellerFarmId == farmId then
        return nil, nil, "ownListing"
    end
    local baseValue = GlobalMarketAnimalListings.getIsResolved(listing.snapshot) and GlobalMarketAnimalListings.getDealerValue(listing.snapshot) or nil
    if baseValue == nil or baseValue <= 0 then
        return nil, nil, "notAvailable"
    end
    return listing, baseValue, nil
end

---Sends a bid (PLACE_BID) or a buy-now (BUY_LISTING) on an online auction and reserves its amount
---@param remoteId string
---@param farmId number
---@param factor number|nil Bid factor of the local dealer value (ignored for buy-now)
---@param isBuyNow boolean
---@return table|nil bid
---@return string|nil reason
function GlobalMarket:placeOnlineAnimalBid(remoteId, farmId, factor, isBuyNow)
    local listing, baseValue, reason = self:getOnlineAnimalAuctionForBid(remoteId, farmId)
    if listing == nil then
        return nil, reason
    end
    local auction = listing.auction
    local cfg = GlobalMarketAuction.CONFIG
    local hasBuyNow = GlobalMarketAuction.getIsBuyNowAvailable(auction)
    factor = tonumber(factor)
    if not isBuyNow and hasBuyNow and factor ~= nil and factor >= auction.buyNowFactor - EPSILON then
        isBuyNow = true
    end
    if isBuyNow then
        if not hasBuyNow then
            return nil, "buyNowUnavailable"
        end
        factor = auction.buyNowFactor
    elseif factor == nil or factor > cfg.BUY_NOW_FACTOR_MAX + EPSILON then
        return nil, "invalid"
    elseif factor < GlobalMarketAuction.getMinBidFactor(auction) - EPSILON then
        return nil, "bidTooLow"
    end
    if countBids(self) >= GlobalMarketAnimalOnline.MAX_BIDS then
        return nil, "online_LIMIT_REACHED"
    end
    if not isBuyNow and countFarmBids(self, farmId, remoteId) >= GlobalMarketAnimalOnline.MAX_BIDS_PER_FARM then
        return nil, "onlineBidLimit"
    end
    local amount = GlobalMarketAuction.getAmount(factor, baseValue)
    if g_currentMission:getMoney(farmId) - self:getReservedOnlineAnimalMoney(farmId) < amount then
        return nil, "notEnoughMoney"
    end
    local payload = { subAction = isBuyNow and "BUY_LISTING" or "PLACE_BID", farmId = farmId,
        farmName = self:formatOnlineIssuerDisplayName(farmId), remoteId = remoteId }
    if not isBuyNow then
        payload.bidFactor = factor
    end
    if not self:dispatchAnimalAction(payload) then
        return nil, "onlineUnavailable"
    end
    local bid = {
        actionId = payload.actionId,
        remoteId = remoteId,
        farmId = farmId,
        factor = factor,
        amount = amount,
        isBuyNow = isBuyNow,
        state = GlobalMarketAnimalOnline.BID_STATE.PENDING,
        createdAtMs = g_time or 0
    }
    self.animalBids = self.animalBids or {}
    self.animalBids[bid.actionId] = bid
    auction.bidders = auction.bidders or {}
    auction.bidders[farmId] = true
    if isBuyNow then
        listing.status = GlobalMarket.ANIMAL_LISTING_STATUS.BUYING
    end
    self:broadcastAnimalMarketState()
    if self.debugManager ~= nil then
        self.debugManager:info("AnimalOnline: Farm %d %s %s at %.0f%% = %d.", farmId, isBuyNow and "buys now" or "bids on",
            remoteId, factor * 100, amount)
    end
    return bid, nil
end

---Applies the answer to an own PLACE_BID or buy-now BUY_LISTING
---@param result table
---@return boolean handled
function GlobalMarket:applyAnimalBidResult(result)
    local bid = (self.animalBids or {})[result.actionId]
    if bid == nil then
        return false
    end
    local S = GlobalMarketAnimalOnline.BID_STATE
    local listing = self:findOnlineAnimalListingByRemoteId(bid.remoteId)
    if result.status == "ACCEPTED" then
        if bid.state ~= S.HELD then
            g_currentMission:addMoney(-bid.amount, bid.farmId, MoneyType.NEW_ANIMALS_COST, true, true)
            bid.state = S.HELD
        end
        if listing ~= nil and (result.remainingSeconds or 0) > 0 then
            listing.remainingSeconds = result.remainingSeconds
        end
        return true
    end
    -- Rejected: nothing was taken unless an earlier ACCEPTED said otherwise (never for one actionId)
    if bid.state == S.HELD and GlobalMarketAnimalListings.getIsPlayerFarm(bid.farmId) then
        g_currentMission:addMoney(bid.amount, bid.farmId, MoneyType.NEW_ANIMALS_COST, true, true)
    end
    self.animalBids[result.actionId] = nil
    if listing ~= nil and bid.isBuyNow and listing.status == GlobalMarket.ANIMAL_LISTING_STATUS.BUYING then
        listing.status = GlobalMarket.ANIMAL_LISTING_STATUS.OPEN
    end
    GlobalMarketAnimalOnline.notifyResult(self, bid.farmId, GlobalMarketAnimalOnline.getRejectCode(result.reason))
    return true
end

---Releases reservations of bids without answer (server, every frame)
function GlobalMarket:updateOnlineAnimalBids()
    if self.animalBids == nil or next(self.animalBids) == nil then
        return
    end
    local S = GlobalMarketAnimalOnline.BID_STATE
    local now = g_time or 0
    for _, bid in pairs(self.animalBids) do
        if bid.state == S.PENDING and now - (bid.createdAtMs or 0) >= GlobalMarketAnimalOnline.BID_TIMEOUT_MS then
            bid.state = S.UNCONFIRMED
            local listing = self:findOnlineAnimalListingByRemoteId(bid.remoteId)
            if bid.isBuyNow and listing ~= nil and listing.status == GlobalMarket.ANIMAL_LISTING_STATUS.BUYING then
                listing.status = GlobalMarket.ANIMAL_LISTING_STATUS.OPEN
                self:broadcastAnimalMarketState()
            end
        end
    end
end

-- =========================================================================
-- SETTLEMENTS (Server)
-- =========================================================================

---BID_REFUND: a held bid goes back to its farm (outbid, raised, auction ended or removed)
---@param settlement table
function GlobalMarket:applyAnimalBidRefundSettlement(settlement)
    local bid = (self.animalBids or {})[settlement.bidActionId]
    if bid == nil then
        return
    end
    self.animalBids[settlement.bidActionId] = nil
    if bid.state ~= GlobalMarketAnimalOnline.BID_STATE.HELD or not GlobalMarketAnimalListings.getIsPlayerFarm(bid.farmId) then
        return
    end
    g_currentMission:addMoney(bid.amount, bid.farmId, MoneyType.NEW_ANIMALS_COST, true, true)
    if settlement.reason == "OUTBID" then
        local listing = self:findOnlineAnimalListingByRemoteId(bid.remoteId)
        local snapshot = (listing ~= nil) and listing.snapshot or nil
        self:notifyAnimalMarketFarms(GlobalMarket.ANIMAL_NOTICE.OUTBID, bid.farmId, 0,
            (snapshot ~= nil) and snapshot.subTypeName or settlement.subTypeName or "",
            (snapshot ~= nil) and GlobalMarketAnimalListings.getNumAnimals(snapshot) or 0, bid.amount, "")
    end
end

---Drops a bid whose animals cannot be delivered here and returns its held money
---@param actionId string
function GlobalMarket:releaseOnlineAnimalBid(actionId)
    local bid = (self.animalBids or {})[actionId]
    if bid == nil then
        return
    end
    self.animalBids[actionId] = nil
    if bid.state == GlobalMarketAnimalOnline.BID_STATE.HELD and GlobalMarketAnimalListings.getIsPlayerFarm(bid.farmId) then
        g_currentMission:addMoney(bid.amount, bid.farmId, MoneyType.NEW_ANIMALS_COST, true, true)
    end
end

---LISTING_BOUGHT of a won auction: charged only if the bid was never held, delivered like a local
---auction win (barns plus transport fee for the animals placed there, the rest into the pickup box)
---@param settlement table
---@param bid table
function GlobalMarket:applyOnlineAnimalAuctionWin(settlement, bid)
    self.animalBids[bid.actionId] = nil
    local farmId = bid.farmId
    local snapshot = settlement.snapshot
    local numAnimals = GlobalMarketAnimalListings.getNumAnimals(snapshot)
    local price = bid.amount
    if bid.state ~= GlobalMarketAnimalOnline.BID_STATE.HELD then
        local factor = GlobalMarket.getOnlineAnimalFactor(settlement.priceFactor, bid.factor or 1)
        price = GlobalMarketAuction.getAmount(factor, GlobalMarketAnimalListings.getDealerValue(snapshot) or 0)
        g_currentMission:addMoney(-price, farmId, MoneyType.NEW_ANIMALS_COST, true, true)
    end
    local feeTotal = GlobalMarketAnimalListings.getTransportFee(snapshot) or 0
    local moved = self:deliverAnimalsToFarmBarns(snapshot, farmId)
    local fee = (numAnimals > 0) and math.floor(feeTotal * moved / numAnimals + 0.5) or 0
    if fee > 0 then
        g_currentMission:addMoney(-fee, farmId, MoneyType.NEW_ANIMALS_COST, true, true)
    end
    if GlobalMarketAnimalListings.getNumAnimals(snapshot) > 0 then
        self:addAnimalPickup(farmId, snapshot, GlobalMarket.ANIMAL_PICKUP_REASON.BOUGHT)
    end
    self:notifyAnimalMarketFarms(GlobalMarket.ANIMAL_NOTICE.AUCTION_WON, farmId, 0, snapshot.subTypeName, numAnimals, price + fee, "")
    if self.debugManager ~= nil then
        self.debugManager:info("AnimalOnline: %s won %s by farm %d for %d (+%d transport fee).", settlement.settlementId,
            bid.remoteId, farmId, price, fee)
    end
end

-- =========================================================================
-- DELETED FARMS & SAVEGAME (Server)
-- =========================================================================

---Drops the bids of a deleted farm: their money is gone with the farm, late settlements are ignored
---@param farmId number
---@return boolean changed
function GlobalMarket:cleanupAnimalBidsForDeletedFarm(farmId)
    local changed = false
    for actionId, bid in pairs(self.animalBids or {}) do
        if bid.farmId == farmId then
            self:markOrphanedOnlineRemoteId(actionId)
            self.animalBids[actionId] = nil
            changed = true
        end
    end
    return changed
end

---Writes the bids below the animal market key (a pending reservation is saved as unconfirmed)
---@param xmlFile table
---@param rootKey string
function GlobalMarket:saveAnimalBidsToXml(xmlFile, rootKey)
    local S = GlobalMarketAnimalOnline.BID_STATE
    local i = 0
    for _, bid in pairs(self.animalBids or {}) do
        local key = string.format("%s.bid(%d)", rootKey, i)
        xmlFile:setString(key .. "#actionId", bid.actionId)
        xmlFile:setString(key .. "#remoteId", bid.remoteId)
        xmlFile:setInt(key .. "#farmId", bid.farmId)
        xmlFile:setFloat(key .. "#factor", bid.factor)
        xmlFile:setInt(key .. "#amount", bid.amount)
        xmlFile:setBool(key .. "#isBuyNow", bid.isBuyNow == true)
        xmlFile:setString(key .. "#state", (bid.state == S.HELD) and S.HELD or S.UNCONFIRMED)
        i = i + 1
    end
end

---Reads the bids written by saveAnimalBidsToXml
---@param xmlFile table
---@param rootKey string
function GlobalMarket:loadAnimalBidsFromXml(xmlFile, rootKey)
    self.animalBids = {}
    local S = GlobalMarketAnimalOnline.BID_STATE
    xmlFile:iterate(rootKey .. ".bid", function(_, key)
        local actionId = xmlFile:getString(key .. "#actionId", "")
        if actionId ~= "" then
            self.animalBids[actionId] = {
                actionId = actionId,
                remoteId = xmlFile:getString(key .. "#remoteId", ""),
                farmId = xmlFile:getInt(key .. "#farmId", 0),
                factor = xmlFile:getFloat(key .. "#factor", 1),
                amount = xmlFile:getInt(key .. "#amount", 0),
                isBuyNow = xmlFile:getBool(key .. "#isBuyNow", false),
                state = (xmlFile:getString(key .. "#state", "") == S.HELD) and S.HELD or S.UNCONFIRMED,
                createdAtMs = 0
            }
        end
    end)
end
