-- =========================================================================================
-- FS25_GlobalMarket - AnimalOnlineBridgeEvent.lua
-- Cross-server animal market (#37): relay between the authoritative server and a remote
-- Data-Host. Server -> Data-Host: animalAction payloads to write for the companion client.
-- Data-Host -> server: parsed animalData packets (listings, action results, settlements).
-- Animal snapshots travel as their <animals> XML text (GlobalMarketAnimalOnline.writeSnapshotStream).
-- Author: D-S-Agrarservice
-- =========================================================================================

AnimalOnlineBridgeEvent = {}
local AnimalOnlineBridgeEvent_mt = Class(AnimalOnlineBridgeEvent, Event)
InitEventClass(AnimalOnlineBridgeEvent, "AnimalOnlineBridgeEvent")

AnimalOnlineBridgeEvent.MODE_EXPORT_ACTION = 1
AnimalOnlineBridgeEvent.MODE_SYNC_PACKET = 2

function AnimalOnlineBridgeEvent.emptyNew()
    return Event.new(AnimalOnlineBridgeEvent_mt)
end

---Server -> Data-Host: one outgoing animalAction payload
---@param payload table
function AnimalOnlineBridgeEvent.newExportAction(payload)
    local self = AnimalOnlineBridgeEvent.emptyNew()
    self.mode = AnimalOnlineBridgeEvent.MODE_EXPORT_ACTION
    self.payload = payload or {}
    return self
end

---Data-Host -> server: one parsed animalData packet
---@param packet table
function AnimalOnlineBridgeEvent.newSyncPacket(packet)
    local self = AnimalOnlineBridgeEvent.emptyNew()
    self.mode = AnimalOnlineBridgeEvent.MODE_SYNC_PACKET
    self.packet = packet or {}
    return self
end

---Writes an animalData packet
local function writePacket(streamId, pkt)
    local writeSnapshot = GlobalMarketAnimalOnline.writeSnapshotStream
    streamWriteBool(streamId, pkt.hasListings == true)
    local listings = pkt.listings or {}
    streamWriteUInt16(streamId, #listings)
    for _, e in ipairs(listings) do
        streamWriteString(streamId, e.remoteId or "")
        streamWriteString(streamId, e.createActionId or "")
        streamWriteString(streamId, e.saleMode or "FIXED")
        streamWriteString(streamId, e.sellerServerId or "")
        streamWriteUIntN(streamId, e.sellerFarmId or 0, FarmManager.FARM_ID_SEND_NUM_BITS)
        streamWriteString(streamId, e.sellerName or "")
        streamWriteFloat32(streamId, e.priceFactor or 1)
        streamWriteInt32(streamId, e.remainingSeconds or 0)
        streamWriteString(streamId, e.status or "OPEN")
        streamWriteFloat32(streamId, e.startFactor or 0)
        streamWriteFloat32(streamId, e.buyNowFactor or 0)
        streamWriteBool(streamId, e.buyNowAvailable == true)
        streamWriteFloat32(streamId, e.highFactor or 0)
        streamWriteUInt16(streamId, math.min(e.bidCount or 0, 65535))
        streamWriteString(streamId, e.highBidServerId or "")
        streamWriteUIntN(streamId, e.highBidFarmId or 0, FarmManager.FARM_ID_SEND_NUM_BITS)
        writeSnapshot(streamId, e.snapshot)
    end
    local results = pkt.actionResults or {}
    streamWriteUInt16(streamId, #results)
    for _, r in ipairs(results) do
        streamWriteString(streamId, r.actionId or "")
        streamWriteString(streamId, r.subAction or "")
        streamWriteString(streamId, r.status or "")
        streamWriteString(streamId, r.reason or "")
        streamWriteString(streamId, r.remoteId or "")
        streamWriteInt32(streamId, r.remainingSeconds or 0)
    end
    local settlements = pkt.settlements or {}
    streamWriteUInt16(streamId, #settlements)
    for _, s in ipairs(settlements) do
        streamWriteString(streamId, s.settlementId or "")
        streamWriteString(streamId, s.type or "")
        streamWriteString(streamId, s.targetServerId or "")
        streamWriteUIntN(streamId, s.targetFarmId or 0, FarmManager.FARM_ID_SEND_NUM_BITS)
        streamWriteString(streamId, s.remoteId or "")
        streamWriteString(streamId, s.createActionId or "")
        streamWriteString(streamId, s.buyActionId or "")
        streamWriteFloat32(streamId, s.priceFactor or 1)
        streamWriteString(streamId, s.otherName or "")
        streamWriteString(streamId, s.bidActionId or "")
        streamWriteString(streamId, s.reason or "")
        streamWriteString(streamId, s.subTypeName or "")
        writeSnapshot(streamId, s.snapshot)
    end
    GlobalMarketServerIdentity.writeStream(streamId, pkt.serverIdentity)
end

---Reads an animalData packet written by writePacket
local function readPacket(streamId)
    local readSnapshot = GlobalMarketAnimalOnline.readSnapshotStream
    local pkt = { hasListings = streamReadBool(streamId), listings = {}, actionResults = {}, settlements = {} }
    for _ = 1, streamReadUInt16(streamId) do
        local e = {
            remoteId = streamReadString(streamId),
            createActionId = streamReadString(streamId),
            saleMode = streamReadString(streamId),
            sellerServerId = streamReadString(streamId),
            sellerFarmId = streamReadUIntN(streamId, FarmManager.FARM_ID_SEND_NUM_BITS),
            sellerName = streamReadString(streamId),
            priceFactor = streamReadFloat32(streamId),
            remainingSeconds = streamReadInt32(streamId),
            status = streamReadString(streamId),
            startFactor = streamReadFloat32(streamId),
            buyNowFactor = streamReadFloat32(streamId),
            buyNowAvailable = streamReadBool(streamId),
            highFactor = streamReadFloat32(streamId),
            bidCount = streamReadUInt16(streamId),
            highBidServerId = streamReadString(streamId),
            highBidFarmId = streamReadUIntN(streamId, FarmManager.FARM_ID_SEND_NUM_BITS)
        }
        e.snapshot = readSnapshot(streamId)
        table.insert(pkt.listings, e)
    end
    for _ = 1, streamReadUInt16(streamId) do
        table.insert(pkt.actionResults, {
            actionId = streamReadString(streamId),
            subAction = streamReadString(streamId),
            status = streamReadString(streamId),
            reason = streamReadString(streamId),
            remoteId = streamReadString(streamId),
            remainingSeconds = streamReadInt32(streamId)
        })
    end
    for _ = 1, streamReadUInt16(streamId) do
        local s = {
            settlementId = streamReadString(streamId),
            type = streamReadString(streamId),
            targetServerId = streamReadString(streamId),
            targetFarmId = streamReadUIntN(streamId, FarmManager.FARM_ID_SEND_NUM_BITS),
            remoteId = streamReadString(streamId),
            createActionId = streamReadString(streamId),
            buyActionId = streamReadString(streamId),
            priceFactor = streamReadFloat32(streamId),
            otherName = streamReadString(streamId),
            bidActionId = streamReadString(streamId),
            reason = streamReadString(streamId),
            subTypeName = streamReadString(streamId)
        }
        s.snapshot = readSnapshot(streamId)
        table.insert(pkt.settlements, s)
    end
    pkt.serverIdentity = GlobalMarketServerIdentity.readStream(streamId)
    return pkt
end

function AnimalOnlineBridgeEvent:writeStream(streamId, connection)
    streamWriteUInt8(streamId, self.mode or AnimalOnlineBridgeEvent.MODE_EXPORT_ACTION)
    if self.mode == AnimalOnlineBridgeEvent.MODE_SYNC_PACKET then
        writePacket(streamId, self.packet or {})
        return
    end
    local p = self.payload or {}
    streamWriteString(streamId, p.subAction or "")
    streamWriteString(streamId, p.actionId or "")
    streamWriteString(streamId, p.serverId or "")
    streamWriteUIntN(streamId, p.farmId or 0, FarmManager.FARM_ID_SEND_NUM_BITS)
    streamWriteString(streamId, p.farmName or "")
    streamWriteString(streamId, p.saleMode or "")
    streamWriteFloat32(streamId, p.priceFactor or 0)
    streamWriteFloat32(streamId, p.buyNowFactor or 0)
    streamWriteFloat32(streamId, p.bidFactor or 0)
    streamWriteUInt16(streamId, p.durationHours or 0)
    streamWriteString(streamId, p.remoteId or "")
    streamWriteString(streamId, p.createActionId or "")
    streamWriteString(streamId, p.settlementIds or "")
    -- Savegame credential (#42): this event only goes to the active Data-Host
    streamWriteString(streamId, p.serverSecret or "")
    GlobalMarketAnimalOnline.writeSnapshotStream(streamId, p.snapshot)
end

function AnimalOnlineBridgeEvent:readStream(streamId, connection)
    self.mode = streamReadUInt8(streamId)
    if self.mode == AnimalOnlineBridgeEvent.MODE_SYNC_PACKET then
        self.packet = readPacket(streamId)
        self:run(connection)
        return
    end
    self.payload = {
        subAction = streamReadString(streamId),
        actionId = streamReadString(streamId),
        serverId = streamReadString(streamId),
        farmId = streamReadUIntN(streamId, FarmManager.FARM_ID_SEND_NUM_BITS),
        farmName = streamReadString(streamId),
        saleMode = streamReadString(streamId),
        priceFactor = streamReadFloat32(streamId),
        buyNowFactor = streamReadFloat32(streamId),
        bidFactor = streamReadFloat32(streamId),
        durationHours = streamReadUInt16(streamId),
        remoteId = streamReadString(streamId),
        createActionId = streamReadString(streamId),
        settlementIds = streamReadString(streamId),
        serverSecret = streamReadString(streamId)
    }
    self.payload.snapshot = GlobalMarketAnimalOnline.readSnapshotStream(streamId)
    self:run(connection)
end

function AnimalOnlineBridgeEvent:run(connection)
    local gm = g_currentMission ~= nil and g_currentMission.globalMarket or nil
    if gm == nil then
        return
    end
    -- Packets are accepted from the active Data-Host only
    if self.mode == AnimalOnlineBridgeEvent.MODE_SYNC_PACKET then
        if not connection:getIsServer() and g_server ~= nil and gm.dataHostConnection == connection then
            gm:applyAnimalSyncPacket(self.packet)
        elseif gm.debugManager ~= nil then
            gm.debugManager:warning("AnimalOnline: Ignored animalData relay from a client without Data-Host role.")
        end
        return
    end
    -- Only the server may hand actions to the Data-Host
    if self.mode == AnimalOnlineBridgeEvent.MODE_EXPORT_ACTION and connection:getIsServer() then
        if gm.isDataHost and gm.exportAnimalAction ~= nil then
            gm:exportAnimalAction(self.payload)
        elseif gm.debugManager ~= nil then
            gm.debugManager:warning("AnimalOnline: Received animalAction '%s' without Data-Host role, dropped.", tostring(self.payload.subAction))
        end
    end
end
