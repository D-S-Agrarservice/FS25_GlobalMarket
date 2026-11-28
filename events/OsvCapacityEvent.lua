-- =========================================================================================
-- FS25_GlobalMarket - OsvCapacityEvent.lua
-- Client -> server: free space request for one buy format of an OSV object storage (#53).
-- Server -> client: OSV status and the number of additional objects that fit.
-- The OSV capacity API only runs on the server; the token lets the dialog drop old answers.
-- Author: D-S-Agrarservice
-- =========================================================================================

OsvCapacityEvent = {}
local OsvCapacityEvent_mt = Class(OsvCapacityEvent, Event)
InitEventClass(OsvCapacityEvent, "OsvCapacityEvent")

OsvCapacityEvent.MAX_PIECES = 10000

function OsvCapacityEvent.emptyNew()
    return Event.new(OsvCapacityEvent_mt)
end

---Request from a client
function OsvCapacityEvent.newRequest(token, placeable, isBale, xmlFilename, fillTypeIndex, litersPerObject, maxPieces)
    local self = OsvCapacityEvent.emptyNew()
    self.isResponse = false
    self.token = token
    self.placeable = placeable
    self.isBale = isBale == true
    self.xmlFilename = xmlFilename or ""
    self.fillTypeIndex = fillTypeIndex or FillType.UNKNOWN
    self.litersPerObject = litersPerObject or 0
    self.maxPieces = math.max(0, math.min(math.floor(maxPieces or 0), OsvCapacityEvent.MAX_PIECES))
    return self
end

---Answer from the server
function OsvCapacityEvent.newResponse(token, status, count, reason)
    local self = OsvCapacityEvent.emptyNew()
    self.isResponse = true
    self.token = token
    self.status = status or "error"
    self.count = math.max(0, math.floor(count or 0))
    self.reason = reason or ""
    return self
end

function OsvCapacityEvent:writeStream(streamId, connection)
    streamWriteBool(streamId, self.isResponse)
    streamWriteInt32(streamId, self.token or 0)
    if self.isResponse then
        streamWriteString(streamId, self.status or "error")
        streamWriteInt32(streamId, self.count or 0)
        streamWriteString(streamId, self.reason or "")
    else
        NetworkUtil.writeNodeObject(streamId, self.placeable)
        streamWriteBool(streamId, self.isBale)
        streamWriteString(streamId, NetworkUtil.convertToNetworkFilename(self.xmlFilename))
        streamWriteUIntN(streamId, self.fillTypeIndex, FillTypeManager.SEND_NUM_BITS)
        streamWriteFloat32(streamId, self.litersPerObject)
        streamWriteInt32(streamId, self.maxPieces)
    end
end

function OsvCapacityEvent:readStream(streamId, connection)
    self.isResponse = streamReadBool(streamId)
    self.token = streamReadInt32(streamId)
    if self.isResponse then
        self.status = streamReadString(streamId)
        self.count = streamReadInt32(streamId)
        self.reason = streamReadString(streamId)
    else
        self.placeable = NetworkUtil.readNodeObject(streamId)
        self.isBale = streamReadBool(streamId)
        self.xmlFilename = NetworkUtil.convertFromNetworkFilename(streamReadString(streamId))
        self.fillTypeIndex = streamReadUIntN(streamId, FillTypeManager.SEND_NUM_BITS)
        self.litersPerObject = streamReadFloat32(streamId)
        self.maxPieces = streamReadInt32(streamId)
    end
    self:run(connection)
end

---Farm of the user behind a client connection (same lookup as the other GM server events)
---@param connection table
---@return number|nil farmId
function OsvCapacityEvent.getFarmIdOfConnection(connection)
    local userManager = g_currentMission ~= nil and g_currentMission.userManager or nil
    if userManager == nil or g_farmManager == nil or g_farmManager.getFarmByUserId == nil then
        return nil
    end
    local user = userManager:getUserByConnection(connection)
    if user == nil then
        return nil
    end
    local farm = g_farmManager:getFarmByUserId(user:getId())
    return farm ~= nil and farm.farmId or nil
end

function OsvCapacityEvent:run(connection)
    if GlobalMarketOsvCapacity == nil then
        return
    end

    if self.isResponse then
        -- Answers only come from the server
        if connection:getIsServer() then
            GlobalMarketOsvCapacity.onDialogResult(self.token, self.status, self.count, self.reason)
        end
        return
    end

    -- Requests only come from clients
    if connection:getIsServer() then
        return
    end

    local token = self.token
    local function respond(status, count, reason)
        -- The answer may come frames later; the client could have left meanwhile
        if connection.isConnected and g_server ~= nil and g_server.clientConnections ~= nil
            and g_server.clientConnections[connection.streamId] == connection then
            connection:sendEvent(OsvCapacityEvent.newResponse(token, status, count, reason))
        end
    end

    local placeable = self.placeable
    local farmId = OsvCapacityEvent.getFarmIdOfConnection(connection)
    if placeable == nil or placeable.spec_objectStorage == nil or farmId == nil
        or (placeable:getOwnerFarmId() ~= farmId and not placeable.isGmMarket) then
        respond("invalid", 0, "STORAGE_NOT_ACCESSIBLE")
        return
    end

    local format = GlobalMarketOsvCapacity.buildFormat(self.isBale, self.xmlFilename, self.fillTypeIndex,
        self.litersPerObject, farmId)
    GlobalMarketOsvCapacity.requestOnServer(placeable, format, self.maxPieces, respond)
end
