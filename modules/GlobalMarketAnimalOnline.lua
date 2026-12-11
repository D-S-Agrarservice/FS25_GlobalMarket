-- =========================================================================================
-- FS25_GlobalMarket - GlobalMarketAnimalOnline.lua
-- Cross-server animal market (spec sections 3.7 and 3.8): capability gate, admin switch,
-- the <animals> snapshot format, the outgoing animalAction export and the own online
-- listings in escrow. Built like the online vehicle market: listings stay local unless
-- the active Data-Host's client reports animalsSupported and the admin setting allows it.
-- Author: D-S-Agrarservice
-- =========================================================================================

GlobalMarketAnimalOnline = {}

-- Admin setting "Online animal market" (set by GlobalMarketSettings, synced)
GlobalMarket.ANIMAL_ONLINE_ENABLED = true

GlobalMarket.ANIMAL_ONLINE = {
    DURATION_HOURS = { 24, 48, 72, 168 }, -- Real-time durations offered in the listing dialog
    FILE_PREFIX = "animalAction_",
    MAX_ANIMALS = 250                     -- numAnimals limit of spec 3.7
}

-- =========================================================================
-- CAPABILITY & ADMIN SWITCH
-- =========================================================================

---Server: stores the animalsSupported / animalAuctionsSupported capabilities of the active Data-Host
---and informs clients on change
---@param supported boolean
---@param auctionsSupported boolean|nil
function GlobalMarket:setOnlineAnimalsSupported(supported, auctionsSupported)
    if g_server == nil then
        return
    end
    supported = (supported == true)
    auctionsSupported = supported and auctionsSupported == true
    if (self.onlineAnimalsSupported == true) == supported and (self.onlineAnimalAuctionsSupported == true) == auctionsSupported then
        return
    end
    self.onlineAnimalsSupported = supported
    self.onlineAnimalAuctionsSupported = auctionsSupported
    if self.debugManager ~= nil then
        self.debugManager:info("AnimalOnline: Client capability animalsSupported=%s, animalAuctionsSupported=%s.",
            tostring(supported), tostring(auctionsSupported))
    end
    if self.broadcastAnimalMarketState ~= nil then
        self:broadcastAnimalMarketState()
    end
end

---Returns true when animals may be listed and bought across servers right now.
---Server: admin setting, animal market, online market and Data-Host capability; clients: last synced value.
---@return boolean
function GlobalMarket:getAreOnlineAnimalsAvailable()
    if g_server == nil then
        return self.onlineAnimalsAvailableSynced == true
    end
    return GlobalMarket.ANIMAL_ONLINE_ENABLED == true and GlobalMarketAnimalListings.getIsAvailable()
        and self:getIsMarketOnline() and self.onlineAnimalsSupported == true
end

---Returns true when animals may also be auctioned across servers right now (spec 3.8)
---@return boolean
function GlobalMarket:getAreOnlineAnimalAuctionsAvailable()
    if g_server == nil then
        return self.onlineAnimalAuctionsAvailableSynced == true
    end
    return self:getAreOnlineAnimalsAvailable() and self.onlineAnimalAuctionsSupported == true
end

---Client: applies the availability flags received with the animal market state
---@param available boolean
---@param auctionsAvailable boolean|nil
function GlobalMarket:applyOnlineAnimalsAvailable(available, auctionsAvailable)
    self.onlineAnimalsAvailableSynced = (available == true)
    self.onlineAnimalAuctionsAvailableSynced = (auctionsAvailable == true)
end

---Reacts to the admin setting "Online animal market" (server and clients)
---@param enabled boolean
function GlobalMarket:onAnimalOnlineModeChanged(enabled)
    if self.debugManager ~= nil then
        self.debugManager:info("AnimalOnline: Online animal market %s by admin.", enabled and "enabled" or "disabled")
    end
    if g_server ~= nil and self.broadcastAnimalMarketState ~= nil then
        self:broadcastAnimalMarketState()
    end
end

-- =========================================================================
-- SNAPSHOT FORMAT (<animals>, spec 3.7)
-- =========================================================================

---Writes a snapshot as spec 3.7 <animals>: subType and type, then the cluster's own save function
---(numAnimals, age, health, reproduction and the breed-specific values, e.g. a horse's name and fitness)
---@param xmlFile table
---@param key string
---@param snapshot table
function GlobalMarketAnimalOnline.writeAnimalsXml(xmlFile, key, snapshot)
    local cluster = snapshot.cluster
    xmlFile:setString(key .. "#subType", snapshot.subTypeName or "")
    local typeName = (cluster ~= nil) and GlobalMarketAnimalListings.getTypeName(cluster:getSubTypeIndex()) or nil
    xmlFile:setString(key .. "#type", typeName or "")
    if cluster ~= nil then
        cluster:saveToXMLFile(xmlFile, key, nil)
        return
    end
    local raw = snapshot.raw or {}
    xmlFile:setInt(key .. "#numAnimals", raw.numAnimals or 0)
    xmlFile:setInt(key .. "#age", raw.age or 0)
    xmlFile:setInt(key .. "#health", raw.health or 0)
    xmlFile:setInt(key .. "#reproduction", raw.reproduction or 0)
end

---Reads a spec 3.7 <animals> element. Only breeds that exist on this server are loaded (the
---cluster's own load function clamps every value to what the game allows).
---@param xmlFile table
---@param key string
---@return table|nil snapshot nil if missing, empty or the breed does not exist here
---@return string|nil subTypeName
function GlobalMarketAnimalOnline.readAnimalsXml(xmlFile, key)
    local subTypeName = xmlFile:getString(key .. "#subType")
    if subTypeName == nil or subTypeName == "" then
        return nil, nil
    end
    subTypeName = string.upper(subTypeName)
    local subTypeIndex = GlobalMarketAnimalListings.getSubTypeIndexByName(subTypeName)
    if subTypeIndex == nil then
        return nil, subTypeName
    end
    local cluster = g_currentMission.animalSystem:createClusterFromSubTypeIndex(subTypeIndex)
    if cluster == nil or not cluster:loadFromXMLFile(xmlFile, key) or cluster:getNumAnimals() <= 0 then
        return nil, subTypeName
    end
    return GlobalMarketAnimalListings.createSnapshot(cluster), subTypeName
end

---Writes a snapshot to a network stream as its <animals> XML text (bridge relay between the server
---and a remote Data-Host). The text form keeps the stream intact even if a breed exists on one side only.
---@param streamId number
---@param snapshot table|nil
function GlobalMarketAnimalOnline.writeSnapshotStream(streamId, snapshot)
    local text = ""
    if snapshot ~= nil then
        local xmlFile = XMLFile.create("gmAnimalsRelay", "", "animals")
        if xmlFile ~= nil then
            GlobalMarketAnimalOnline.writeAnimalsXml(xmlFile, "animals", snapshot)
            text = xmlFile:getAsString() or ""
            xmlFile:delete()
        end
    end
    streamWriteString(streamId, text)
end

---Reads a snapshot written by writeSnapshotStream
---@param streamId number
---@return table|nil snapshot nil if empty or the breed does not exist here
function GlobalMarketAnimalOnline.readSnapshotStream(streamId)
    local text = streamReadString(streamId)
    if text == "" or loadXMLFileFromMemory == nil then
        return nil
    end
    local handle = loadXMLFileFromMemory("gmAnimalsRelay", text)
    if handle == nil or handle == 0 then
        return nil
    end
    local xmlFile = XMLFile.new("gmAnimalsRelay", "", handle)
    local snapshot = GlobalMarketAnimalOnline.readAnimalsXml(xmlFile, "animals")
    xmlFile:delete()
    return snapshot
end

-- =========================================================================
-- OUTGOING ACTIONS (write/animalAction_<date>_<seq>.xml, spec 3.7)
-- =========================================================================

---Server: sends an animalAction to the companion client of the active Data-Host
---@param payload table subAction, farmId, farmName, saleMode, priceFactor, buyNowFactor, bidFactor,
---durationHours, remoteId, createActionId, settlementIds, snapshot (actionId and serverId are filled in)
---@return boolean dispatched
function GlobalMarket:dispatchAnimalAction(payload)
    if g_server == nil or payload == nil or not self:getAreOnlineAnimalsAvailable() then
        return false
    end
    payload.actionId = payload.actionId or self:nextOnlineContractActionId()
    payload.serverId = payload.serverId or self:ensureServerInstanceId()
    -- Same savegame credential as contracts and vehicles; only the Data-Host receives it
    payload.serverSecret = self:getServerSecret()
    if self.isDataHost then
        return self:exportAnimalAction(payload)
    elseif type(self.dataHostConnection) == "table" and AnimalOnlineBridgeEvent ~= nil then
        self.dataHostConnection:sendEvent(AnimalOnlineBridgeEvent.newExportAction(payload))
        return true
    end
    return false
end

---Data-Host: writes write/animalAction_<date>_<seq>.xml for the companion client
---@param payload table
---@return boolean written
function GlobalMarket:exportAnimalAction(payload)
    if not self.isDataHost or self.writeFolder == nil or payload == nil or (payload.subAction or "") == "" then
        return false
    end
    self.animalActionCounter = (self.animalActionCounter or 0) + 1
    local xmlPath = string.format("%s%s%s_%d.xml", self.writeFolder, GlobalMarket.ANIMAL_ONLINE.FILE_PREFIX,
        getDate("%Y%m%d_%H%M%S"), self.animalActionCounter)
    local xmlFile = XMLFile.create("gmAnimalAction", xmlPath, "gmDataSync")
    if xmlFile == nil then
        return false
    end
    xmlFile:setString("gmDataSync#action", "animalAction")
    local key = "gmDataSync.request(0)"
    xmlFile:setString(key .. "#subAction", payload.subAction)
    xmlFile:setString(key .. "#actionId", payload.actionId or "")
    xmlFile:setString(key .. "#serverId", payload.serverId or "")
    xmlFile:setString(key .. "#serverSecret", payload.serverSecret or "")
    if (payload.farmId or 0) > 0 then
        xmlFile:setInt(key .. "#farmId", payload.farmId)
    end
    if (payload.farmName or "") ~= "" then
        xmlFile:setString(key .. "#farmName", payload.farmName)
    end
    if (payload.saleMode or "") ~= "" then
        xmlFile:setString(key .. "#saleMode", payload.saleMode)
    end
    if (payload.priceFactor or 0) > 0 then
        xmlFile:setString(key .. "#priceFactor", string.format("%.2f", payload.priceFactor))
    end
    if (payload.buyNowFactor or 0) > 0 then
        xmlFile:setString(key .. "#buyNowFactor", string.format("%.2f", payload.buyNowFactor))
    end
    if (payload.bidFactor or 0) > 0 then
        xmlFile:setString(key .. "#bidFactor", string.format("%.2f", payload.bidFactor))
    end
    if (payload.durationHours or 0) > 0 then
        xmlFile:setInt(key .. "#durationHours", payload.durationHours)
    end
    if (payload.remoteId or "") ~= "" then
        xmlFile:setString(key .. "#remoteId", payload.remoteId)
    end
    if (payload.createActionId or "") ~= "" then
        xmlFile:setString(key .. "#createActionId", payload.createActionId)
    end
    if (payload.settlementIds or "") ~= "" then
        xmlFile:setString(key .. "#settlementIds", payload.settlementIds)
    end
    if payload.snapshot ~= nil then
        GlobalMarketAnimalOnline.writeAnimalsXml(xmlFile, key .. ".animals", payload.snapshot)
    end
    xmlFile:save()
    xmlFile:delete()
    if self.debugManager ~= nil then
        self.debugManager:info("AnimalOnline: Exported animalAction '%s' (actionId=%s).", payload.subAction, tostring(payload.actionId))
    end
    return true
end

-- =========================================================================
-- OWN ONLINE LISTINGS & ESCROW (Server)
-- =========================================================================

---Returns true if hours is one of the offered online durations
---@param hours number|nil
---@return boolean
function GlobalMarketAnimalOnline.isValidDuration(hours)
    for _, value in ipairs(GlobalMarket.ANIMAL_ONLINE.DURATION_HOURS) do
        if value == hours then
            return true
        end
    end
    return false
end

---Checks the online-only rules of a new listing before the animals leave the barn
---@param numAnimals number
---@param hours number|nil
---@return string|nil reason
function GlobalMarket:getOnlineAnimalListingBlock(numAnimals, hours)
    if not self:getAreOnlineAnimalsAvailable() then
        return "onlineUnavailable"
    end
    if not GlobalMarketAnimalOnline.isValidDuration(hours) then
        return "invalid"
    end
    if numAnimals > GlobalMarket.ANIMAL_ONLINE.MAX_ANIMALS then
        return "onlineTooMany"
    end
    return nil
end

---Marks a new listing as online (escrow, PENDING_CREATE) and sends CREATE_LISTING.
---The caller keeps the listing only if this returns true.
---@param listing table Listing built by createAnimalListing (not yet stored)
---@param hours number Real-time duration
---@return boolean submitted
function GlobalMarket:submitOnlineAnimalListing(listing, hours)
    local actionId = self:nextOnlineContractActionId()
    local auction = listing.auction
    local submitted = self:dispatchAnimalAction({
        subAction = "CREATE_LISTING",
        actionId = actionId,
        farmId = listing.sellerFarmId,
        farmName = self:formatOnlineIssuerDisplayName(listing.sellerFarmId),
        saleMode = (auction ~= nil) and "AUCTION" or "FIXED",
        priceFactor = listing.priceFactor,
        buyNowFactor = (auction ~= nil) and auction.buyNowFactor or nil,
        durationHours = hours,
        snapshot = listing.snapshot
    })
    if not submitted then
        return false
    end
    listing.isOnline = true
    listing.status = GlobalMarket.ANIMAL_LISTING_STATUS.PENDING_CREATE
    listing.createActionId = actionId
    -- The seller is paid priceFactor x this value (animals in escrow do not age)
    listing.listedValue = GlobalMarketAnimalListings.getDealerValue(listing.snapshot) or 0
    listing.durationHours = hours
    listing.remainingSeconds = hours * 3600
    listing.pendingSinceMs = g_time
    return true
end

---Sends CANCEL_LISTING for an open online listing; the animals return once the backend accepted
---@param listing table
---@return boolean success
---@return string|nil reason
function GlobalMarket:requestCancelOnlineAnimalListing(listing)
    if listing.status ~= GlobalMarket.ANIMAL_LISTING_STATUS.OPEN or (listing.remoteId or "") == "" then
        return false, "listingBusy"
    end
    local payload = { subAction = "CANCEL_LISTING", farmId = listing.sellerFarmId, remoteId = listing.remoteId }
    if not self:dispatchAnimalAction(payload) then
        return false, "onlineUnavailable"
    end
    listing.status = GlobalMarket.ANIMAL_LISTING_STATUS.PENDING_CANCEL
    listing.cancelActionId = payload.actionId
    listing.pendingSinceMs = g_time
    self:broadcastAnimalMarketState()
    return true, nil
end

---Withdraws the online listing of a deleted farm at the backend (best effort, the animals have no owner)
---@param listing table
function GlobalMarket:withdrawOnlineAnimalListingForDeletedFarm(listing)
    local payload = { subAction = "CANCEL_LISTING", farmId = listing.sellerFarmId }
    if (listing.remoteId or "") ~= "" then
        payload.remoteId = listing.remoteId
    else
        payload.createActionId = listing.createActionId
    end
    if not self:dispatchAnimalAction(payload) and self.debugManager ~= nil then
        self.debugManager:warning("AnimalOnline: Could not withdraw online listing #%d of deleted farm %d (offline).",
            listing.id, listing.sellerFarmId or 0)
    end
end

---Writes the online fields of a listing into globalMarket.xml
---@param xmlFile table
---@param key string
---@param listing table
function GlobalMarketAnimalOnline.saveListingOnlineFields(xmlFile, key, listing)
    xmlFile:setBool(key .. "#isOnline", true)
    xmlFile:setString(key .. "#remoteId", listing.remoteId or "")
    xmlFile:setString(key .. "#createActionId", listing.createActionId or "")
    xmlFile:setString(key .. "#cancelActionId", listing.cancelActionId or "")
    xmlFile:setInt(key .. "#durationHours", listing.durationHours or 0)
    xmlFile:setInt(key .. "#remainingSeconds", math.floor(listing.remainingSeconds or 0))
    xmlFile:setInt(key .. "#listedValue", math.floor(listing.listedValue or 0))
end

---Reads the online fields of a listing (no-op for local listings)
---@param xmlFile table
---@param key string
---@param listing table
function GlobalMarketAnimalOnline.loadListingOnlineFields(xmlFile, key, listing)
    if not xmlFile:getBool(key .. "#isOnline", false) then
        return
    end
    local function optString(name)
        local value = xmlFile:getString(key .. "#" .. name, "")
        return (value ~= "") and value or nil
    end
    listing.isOnline = true
    listing.remoteId = optString("remoteId")
    listing.createActionId = optString("createActionId")
    listing.cancelActionId = optString("cancelActionId")
    listing.durationHours = xmlFile:getInt(key .. "#durationHours", 0)
    listing.remainingSeconds = xmlFile:getInt(key .. "#remainingSeconds", 0)
    listing.listedValue = xmlFile:getInt(key .. "#listedValue", 0)
end

---Counts down the real-time remaining seconds of open online listings (server and clients, display only)
---@param dt number
---@return boolean isFullSecond
function GlobalMarket:updateOnlineAnimalTimers(dt)
    self.animalOnlineTimerMs = (self.animalOnlineTimerMs or 0) + (dt or 0)
    if self.animalOnlineTimerMs < 1000 then
        return false
    end
    local elapsedSec = math.floor(self.animalOnlineTimerMs / 1000)
    self.animalOnlineTimerMs = self.animalOnlineTimerMs - elapsedSec * 1000
    for _, list in ipairs({ self.animalListings or {}, self.onlineAnimalListings or {} }) do
        for _, listing in ipairs(list) do
            if listing.isOnline and listing.status == GlobalMarket.ANIMAL_LISTING_STATUS.OPEN and (listing.remainingSeconds or 0) > 0 then
                listing.remainingSeconds = math.max(0, listing.remainingSeconds - elapsedSec)
                if listing.auction ~= nil then
                    listing.auction.hoursRemaining = listing.remainingSeconds / 3600
                end
            end
        end
    end
    return true
end

-- =========================================================================
-- TICK
-- =========================================================================

---Requests a full listing snapshot whenever the online animal market becomes available or the
---Data-Host changes (the snapshot also reconciles listings in escrow)
---@param dt number
function GlobalMarket:updateAnimalOnline(dt)
    local isFullSecond = self:updateOnlineAnimalTimers(dt)
    -- Server only, once per second: timeouts are minutes long and trades check availability themselves
    if g_server == nil or not isFullSecond then
        return
    end
    if self.updateOnlineAnimalBuys ~= nil then
        self:updateOnlineAnimalBuys()
    end
    if self.updateOnlineAnimalBids ~= nil then
        self:updateOnlineAnimalBids()
    end
    local available = self:getAreOnlineAnimalsAvailable()
    if not available and self.clearRemoteAnimalListings ~= nil then
        self:clearRemoteAnimalListings()
    end
    if not available then
        self.animalOnlineWasAvailable = false
        return
    end
    local host = self.dataHostConnection
    if not self.animalOnlineWasAvailable or host ~= self.animalOnlineSyncedHost then
        if self:dispatchAnimalAction({ subAction = "REQUEST_SYNC" }) then
            self.animalOnlineSyncedHost = host
            self.animalOnlineWasAvailable = true
        end
    end
    if self.reconcilePendingAnimalListings ~= nil then
        self:reconcilePendingAnimalListings()
    end
end
