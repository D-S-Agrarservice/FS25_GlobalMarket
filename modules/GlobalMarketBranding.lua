-- =========================================================================================
-- FS25_GlobalMarket - GlobalMarketBranding.lua
-- 3-tier online market branding (synced private market title & local modSettings logo),
-- companion client status per connection and Data-Host selection.
-- Author: D-S-Agrarservice
-- =========================================================================================

GlobalMarketBranding = {}
GlobalMarketBranding.MAX_MARKET_NAME_LEN = 48
-- GIANTS Engine requires power-of-two BC3/DXT5 .dds textures with prebuilt mipmaps (e.g. 512x256 2:1 canvas)
GlobalMarketBranding.DEFAULT_LOGO_CANDIDATES = {
    "marketLogo.dds",
    "logos/marketLogo.dds"
}

---Sanitizes an incoming custom market name string for safe HUD/UI rendering and MP streaming
---@param rawName string|nil
---@return string|nil
function GlobalMarketBranding.sanitizeMarketName(rawName)
    if type(rawName) ~= "string" then
        return nil
    end

    local clean = string.gsub(rawName, "%c+", " ")
    clean = string.gsub(clean, "%s+", " ")
    clean = string.gsub(clean, "^%s+", "")
    clean = string.gsub(clean, "%s+$", "")

    if clean == "" then
        return nil
    end

    if string.len(clean) > GlobalMarketBranding.MAX_MARKET_NAME_LEN then
        clean = string.sub(clean, 1, GlobalMarketBranding.MAX_MARKET_NAME_LEN)
        clean = string.gsub(clean, "%s+$", "")
    end

    return (clean ~= "") and clean or nil
end

---Validates a relative logo filename inside modSettings/FS25_GlobalMarket/ (.dds only to avoid GIANTS raw/mip warnings)
---@param rawLogoFile string|nil
---@return string|nil
function GlobalMarketBranding.sanitizeLogoRelPath(rawLogoFile)
    if type(rawLogoFile) ~= "string" then
        return nil
    end

    local clean = string.gsub(rawLogoFile, "\\", "/")
    clean = string.gsub(clean, "^%s+", "")
    clean = string.gsub(clean, "%s+$", "")

    if clean == "" or string.find(clean, "..", 1, true) ~= nil or string.find(clean, ":", 1, true) ~= nil then
        return nil
    end

    local isBareFile = string.match(clean, "^[%w_%-%.]+$") ~= nil
    local isLogosSubFile = string.match(clean, "^logos/[%w_%-%.]+$") ~= nil
    if not isBareFile and not isLogosSubFile then
        return nil
    end

    if string.match(string.lower(clean), "%.dds$") == nil then
        return nil
    end

    return clean
end

---Initializes branding fields on the GlobalMarket instance
function GlobalMarket:initBrandingState()
    self.onlineMarketName = nil
    self.isPrivateOnlineMarket = false
    self.localExeMarketName = nil
    self.localExeIsPrivateMarket = false
    self.localCustomLogoFile = nil
    self.localHasCustomLogo = false
    self.localExeContractsSupported = false
    self.onlineContractsSupported = false
    self.localExeVehiclesSupported = false
    self.onlineVehiclesSupported = false
    self.localExeAnimalsSupported = false
    self.onlineAnimalsSupported = false
    self.localExeAnimalAuctionsSupported = false
    self.onlineAnimalAuctionsSupported = false
    self.brandingLogoReloadPending = false
    self.debugBrandingOverrideActive = false
    self.debugBrandingMarketName = nil
    self.debugBrandingLogoPath = nil
    if self.clearMarketProfiles ~= nil then
        self:clearMarketProfiles()
    end
end

---Reads optional 3-tier branding metadata from globalMarketOnline.xml
---@param xmlFile table Loaded XMLFile instance for globalMarketOnline.xml
---@return boolean changed True when any local branding attribute changed
function GlobalMarket:readHeartbeatBranding(xmlFile)
    if xmlFile == nil then
        return false
    end

    local rawName = xmlFile:getString("globalMarketOnline#marketName") or xmlFile:getString("globalMarketOnline.marketName")
    local rawLogo = xmlFile:getString("globalMarketOnline#logoFile") or xmlFile:getString("globalMarketOnline.logoFile")
    local rawTier = xmlFile:getInt("globalMarketOnline#brandingTier") or xmlFile:getInt("globalMarketOnline.brandingTier")
    local cleanName = GlobalMarketBranding.sanitizeMarketName(rawName)
    local cleanLogo = GlobalMarketBranding.sanitizeLogoRelPath(rawLogo)

    local hasLogoFlag = xmlFile:getBool("globalMarketOnline#hasCustomLogo", false)
        or xmlFile:getBool("globalMarketOnline.hasCustomLogo", false)
        or (cleanLogo ~= nil)
        or (rawTier == 1 or rawTier == 3)

    local isPrivate = xmlFile:getBool("globalMarketOnline#isPrivateMarket",
        xmlFile:getBool("globalMarketOnline.isPrivateMarket", cleanName ~= nil))
        or (rawTier == 2 or rawTier == 3)

    -- Enforce tier boundaries when explicit brandingTier (1, 2, 3) is supplied by GlobalMarketClient
    if rawTier == 1 then
        cleanName = nil
        isPrivate = false
    elseif rawTier == 2 then
        cleanLogo = nil
        hasLogoFlag = false
    elseif rawTier == 0 then
        cleanName = nil
        isPrivate = false
        cleanLogo = nil
        hasLogoFlag = false
    end

    local logoChanged = (cleanLogo ~= self.localCustomLogoFile)
        or (hasLogoFlag ~= self.localHasCustomLogo)
        or (not self.isExeRunningLocal and hasLogoFlag)

    local contractsSup = xmlFile:getBool("globalMarketOnline#contractsSupported",
        xmlFile:getBool("globalMarketOnline.contractsSupported", false)) == true
    -- Cross-server vehicle market (spec 3.6)
    local vehiclesSup = xmlFile:getBool("globalMarketOnline#vehiclesSupported", false) == true
    -- Cross-server animal market and auctions (spec 3.7, 3.8)
    local animalsSup = xmlFile:getBool("globalMarketOnline#animalsSupported", false) == true
    local animalAuctionsSup = xmlFile:getBool("globalMarketOnline#animalAuctionsSupported", false) == true

    local changed = (cleanName ~= self.localExeMarketName)
        or (isPrivate ~= self.localExeIsPrivateMarket)
        or (contractsSup ~= self.localExeContractsSupported)
        or (vehiclesSup ~= self.localExeVehiclesSupported)
        or (animalsSup ~= self.localExeAnimalsSupported)
        or (animalAuctionsSup ~= self.localExeAnimalAuctionsSupported)
        or logoChanged

    self.localExeMarketName = cleanName
    self.localExeIsPrivateMarket = (isPrivate == true)
    self.localCustomLogoFile = cleanLogo
    self.localHasCustomLogo = (hasLogoFlag == true)
    self.localExeContractsSupported = contractsSup
    self.localExeVehiclesSupported = vehiclesSup
    self.localExeAnimalsSupported = animalsSup
    self.localExeAnimalAuctionsSupported = animalAuctionsSup

    if logoChanged then
        self.brandingLogoReloadPending = true
    end

    -- Market profiles for the in-game market switch
    if self.readHeartbeatMarketProfiles ~= nil then
        self:readHeartbeatMarketProfiles(xmlFile)
    end

    return changed
end

---Clears local companion client branding when globalMarketOnline.xml goes offline
---@return boolean changed
function GlobalMarket:clearLocalBranding()
    local changed = (self.localExeMarketName ~= nil)
        or (self.localExeIsPrivateMarket == true)
        or (self.localCustomLogoFile ~= nil)
        or (self.localHasCustomLogo == true)
        or (self.localExeContractsSupported == true)
        or (self.localExeVehiclesSupported == true)
        or (self.localExeAnimalsSupported == true)
        or (self.localExeAnimalAuctionsSupported == true)

    self.localExeMarketName = nil
    self.localExeIsPrivateMarket = false
    self.localCustomLogoFile = nil
    self.localHasCustomLogo = false
    self.localExeContractsSupported = false
    self.localExeVehiclesSupported = false
    self.localExeAnimalsSupported = false
    self.localExeAnimalAuctionsSupported = false
    if self.clearMarketProfiles ~= nil then
        self:clearMarketProfiles()
    end

    return changed
end

---Reads optional branding overrides from gmDataSync (action="marketData") packets on the Data-Host
---@param xmlFile table Loaded XMLFile instance for gmDataSync
function GlobalMarket:readMarketSyncBranding(xmlFile)
    if xmlFile == nil then
        return
    end

    local rawName = xmlFile:getString("gmDataSync#marketName") or xmlFile:getString("gmDataSync.marketName")
    local rawPrivAttr = xmlFile:getBool("gmDataSync#isPrivateMarket")
    local rawTier = xmlFile:getInt("gmDataSync#brandingTier")
    local rawLogo = xmlFile:getString("gmDataSync#logoFile") or xmlFile:getString("gmDataSync.logoFile")

    if rawName ~= nil or rawPrivAttr ~= nil or rawTier ~= nil then
        -- Tiers 0 and 1 are the public market and never carry a market name
        local cleanName = nil
        if rawTier ~= 1 and rawTier ~= 0 then
            cleanName = GlobalMarketBranding.sanitizeMarketName(rawName)
        end
        local isPriv = (rawTier ~= 1 and rawTier ~= 0) and ((rawPrivAttr == true) or (rawTier == 2 or rawTier == 3) or (cleanName ~= nil))
        self.localExeMarketName = cleanName
        self.localExeIsPrivateMarket = isPriv
    end

    if rawLogo ~= nil then
        local cleanLogo = GlobalMarketBranding.sanitizeLogoRelPath(rawLogo)
        if cleanLogo ~= self.localCustomLogoFile then
            self.localCustomLogoFile = cleanLogo
            self.localHasCustomLogo = (cleanLogo ~= nil)
            self.brandingLogoReloadPending = true
        end
    end
end

---Returns true if a tracked companion client entry is active and connected to the backend
---@param state table|nil Entry from self.clientExeStates
---@return boolean
function GlobalMarketBranding.isStateReady(state)
    return state ~= nil and state.isExeRunning == true and state.hasBackendConnection == true
end

---Extracts the sanitized private market name from a client state (nil for Official Market)
---@param state table|nil Entry from self.clientExeStates
---@return string|nil
function GlobalMarketBranding.getStatePrivateMarketName(state)
    if state == nil or state.isPrivateMarket ~= true then
        return nil
    end
    return GlobalMarketBranding.sanitizeMarketName(state.marketName)
end

---Returns true if a client state matches the given online market identity
---@param state table|nil Entry from self.clientExeStates
---@param targetName string|nil Active onlineMarketName (nil for Official Market)
---@param targetIsPrivate boolean Whether the target market is a Private Market
---@return boolean
function GlobalMarketBranding.statesMatchMarket(state, targetName, targetIsPrivate)
    if state == nil then
        return false
    end
    local privName = GlobalMarketBranding.getStatePrivateMarketName(state)
    local isPriv = (state.isPrivateMarket == true) or (privName ~= nil)
    if targetIsPrivate == true then
        return isPriv == true and privName ~= nil and privName == targetName
    end
    return isPriv == false and privName == nil
end

---Restores all market items to their Offline baseline without clearing online branding
function GlobalMarket:resetMarketItemsForMarketSwitch()
    if self.offlineMarketFillTypes == nil or self.restoreItemOfflineState == nil then
        return
    end
    local currentLimit = GlobalMarket.MARKET_CAPACITY or 2000000
    for _, item in pairs(self.offlineMarketFillTypes) do
        self:restoreItemOfflineState(item, currentLimit)
    end
end

---Checks whether a companion client state is active, connected, and carries valid branding metadata
---@param state table|nil Entry from self.clientExeStates
---@return boolean
function GlobalMarket:isClientEligibleForSessionMarket(state)
    if not GlobalMarketBranding.isStateReady(state) then
        return false
    end
    if state.isPrivateMarket == true and GlobalMarketBranding.getStatePrivateMarketName(state) == nil then
        return false
    end
    return true
end

---Server: true if a connection may hold the Data-Host role: the hosting server itself, an admin,
---or any player when the Data-Host setting allows every player with the client
---@param connection any "LOCAL_HOST" or MP connection
---@return boolean
function GlobalMarket:getIsTrustedDataHostConnection(connection)
    if connection == "LOCAL_HOST" or GlobalMarket.DATA_HOST_ALL_PLAYERS == true then
        return true
    end
    local userManager = (g_currentMission ~= nil) and g_currentMission.userManager or nil
    if userManager == nil or type(connection) ~= "table" then
        return false
    end
    local user = userManager:getUserByConnection(connection)
    return user ~= nil and user:getIsMasterUser()
end

---Server: true if a connection is ready for the session market and may hold the Data-Host role
---@param connection any "LOCAL_HOST" or MP connection
---@param state table|nil Entry from self.clientExeStates
---@return boolean
function GlobalMarket:getIsDataHostCandidate(connection, state)
    return state ~= nil and self:isClientEligibleForSessionMarket(state) and self:getIsTrustedDataHostConnection(connection)
end

---Server: re-runs the Data-Host choice after admin rights or the Data-Host setting changed
function GlobalMarket:refreshDataHostCandidates()
    if g_currentMission == nil or not g_currentMission:getIsServer() or self.clientExeStates == nil then
        return
    end
    for conn, state in pairs(self.clientExeStates) do
        if self:getIsDataHostCandidate(conn, state) then
            if state.readySeq == nil then
                self.nextExeReadySeq = (self.nextExeReadySeq or 0) + 1
                state.readySeq = self.nextExeReadySeq
            end
        else
            state.readySeq = nil
        end
    end

    local current = self.dataHostConnection
    local currentLost = current ~= nil and not self:getIsDataHostCandidate(current, self.clientExeStates[current])
    local hostWaiting = current ~= "LOCAL_HOST" and self:getIsDataHostCandidate("LOCAL_HOST", self.clientExeStates["LOCAL_HOST"])
    local newCandidate = current == nil and self:selectNextDataHostConnection() ~= nil
    if currentLost or hostWaiting or newCandidate then
        self:assignNextDataHost()
    end
end

---Called when the Data-Host setting changed (server and clients)
function GlobalMarket:onDataHostModeChanged()
    self:refreshDataHostCandidates()
    self:updateHudIconState()
end

---MessageCenter MASTERUSER_ADDED: a player logged in as admin (server and clients)
---@param user table
function GlobalMarket:onGmMasterUserAdded(user)
    if user ~= nil and g_currentMission ~= nil and user:getId() == g_currentMission.playerUserId then
        self.isLocalMasterUser = true
    end
    self:refreshDataHostCandidates()
    self:updateHudIconState()
end

---Client: true if the local client is ignored because only admins may be the Data-Host and this player is none
---@return boolean
function GlobalMarket:getIsLocalDataHostBlocked()
    local mission = g_currentMission
    if mission == nil or mission:getIsServer() or GlobalMarket.DATA_HOST_ALL_PLAYERS == true then
        return false
    end
    return not (mission.isMasterUser == true or self.isLocalMasterUser == true)
end

---Client: tells the player once per session that only an admin connects this server to the online market
function GlobalMarket:showDataHostBlockedNotice()
    if self.dataHostBlockedNoticeShown == true or g_currentMission == nil or g_currentMission.addIngameNotification == nil then
        return
    end
    self.dataHostBlockedNoticeShown = true
    g_currentMission:addIngameNotification(FSBaseMission.INGAME_NOTIFICATION_INFO, g_i18n:getText("ui_gm_notification_dataHostAdminOnly"))
end

-- Plausible ranges for market values received from the Data-Host
GlobalMarket.ONLINE_ITEM_LIMITS = {
    STATUS = { APPROVED = true, PENDING = true, REJECTED = true },
    TREND_MIN = 0.5,
    TREND_MAX = 2.0,
    GREAT_DEMAND_BONUS_MAX = 1.0
}

---Returns value clamped to [minValue, maxValue], or fallback if it is no number (nil, NaN)
---@param value any
---@param minValue number
---@param maxValue number
---@param fallback number
---@return number
function GlobalMarket.clampOnlineNumber(value, minValue, maxValue, fallback)
    value = tonumber(value)
    if value == nil or value ~= value then
        return fallback
    end
    return math.max(minValue, math.min(maxValue, value))
end

---Server: clamps one market item of a Data-Host packet to plausible values
---@param item table Parsed item (status, fillLevel, trend, greatDemandBonus, greatDemandRemainingLiters)
---@param capacity number Market capacity in liters
function GlobalMarket.sanitizeOnlineMarketItem(item, capacity)
    local limits = GlobalMarket.ONLINE_ITEM_LIMITS
    if item.status ~= nil and not limits.STATUS[item.status] then
        item.status = "PENDING"
    end
    item.fillLevel = GlobalMarket.clampOnlineNumber(item.fillLevel, 0, capacity, 0)
    if item.trend ~= nil then
        item.trend = GlobalMarket.clampOnlineNumber(item.trend, limits.TREND_MIN, limits.TREND_MAX, nil)
    end
    if item.greatDemandBonus ~= nil then
        item.greatDemandBonus = GlobalMarket.clampOnlineNumber(item.greatDemandBonus, 0, limits.GREAT_DEMAND_BONUS_MAX, nil)
    end
    if item.greatDemandRemainingLiters ~= nil then
        item.greatDemandRemainingLiters = GlobalMarket.clampOnlineNumber(item.greatDemandRemainingLiters, 0, capacity, nil)
    end
end

---Selects the next Data-Host connection, preferring earliest standby clients on the same active market
---@return any|nil
function GlobalMarket:selectNextDataHostConnection()
    if self.clientExeStates == nil then
        return nil
    end

    local targetName = self.onlineMarketName
    local targetIsPrivate = (self.isPrivateOnlineMarket == true)

    local function pickBestCandidate(matchSameMarketOnly)
        local bestConn = nil
        local bestSeq = math.huge
        for conn, state in pairs(self.clientExeStates) do
            local matches = (not matchSameMarketOnly)
                or GlobalMarketBranding.statesMatchMarket(state, targetName, targetIsPrivate)
            if matches and self:getIsDataHostCandidate(conn, state) then
                -- The hosting server always comes first
                if conn == "LOCAL_HOST" then
                    return conn
                end
                local seq = state.readySeq or math.huge
                if bestConn == nil or seq < bestSeq then
                    bestConn = conn
                    bestSeq = seq
                end
            end
        end
        return bestConn
    end

    if self.isOnline == true then
        local sameMarketConn = pickBestCandidate(true)
        if sameMarketConn ~= nil then
            return sameMarketConn
        end
    end

    return pickBestCandidate(false)
end

function GlobalMarket:handleClientExeStatus(connection, isExeRunning, hasBackendConnection, marketName, isPrivateMarket, contractsSupported,
    vehiclesSupported, animalsSupported, animalAuctionsSupported)
    if not g_currentMission:getIsServer() or connection == nil then return end

    self.clientExeStates = self.clientExeStates or {}
    local prevState = self.clientExeStates[connection]
    local state = {
        isExeRunning = (isExeRunning == true),
        hasBackendConnection = (hasBackendConnection ~= false),
        marketName = marketName,
        isPrivateMarket = (isPrivateMarket == true),
        contractsSupported = (contractsSupported == true),
        vehiclesSupported = (vehiclesSupported == true),
        animalsSupported = (animalsSupported == true),
        animalAuctionsSupported = (animalAuctionsSupported == true),
        readySeq = (prevState ~= nil) and prevState.readySeq or nil
    }
    local eligible = self:getIsDataHostCandidate(connection, state)
    if eligible then
        if state.readySeq == nil then
            self.nextExeReadySeq = (self.nextExeReadySeq or 0) + 1
            state.readySeq = self.nextExeReadySeq
        end
    else
        state.readySeq = nil
    end
    self.clientExeStates[connection] = state

    if eligible then
        if self.dataHostConnection == nil or (connection == "LOCAL_HOST" and self.dataHostConnection ~= "LOCAL_HOST") then
            self:assignNextDataHost()
        elseif self.dataHostConnection == connection and self.updateActiveDataHostBranding ~= nil then
            self:updateActiveDataHostBranding(connection)
        end
    elseif self.dataHostConnection == connection then
        self:assignNextDataHost()
    end
end

-- Safety hook called by GlobalMarket.lua when a client disconnects from the server
function GlobalMarket:onClientDisconnected(connection)
    if not g_currentMission:getIsServer() or connection == nil then return end

    if self.clientExeStates ~= nil then
        self.clientExeStates[connection] = nil
    end

    if self.dataHostConnection == connection then
        if self.debugManager ~= nil then
            self.debugManager:info("Sync: Active Data-Host disconnected. Reassigning token or falling back to Offline mode...")
        end
        self.dataHostConnection = nil
        self:assignNextDataHost()
    end
end

---Dispatches the server map whitelist to the specified Data-Host connection
---@param connection any Active Data-Host connection key ("LOCAL_HOST" or MP Connection)
function GlobalMarket:dispatchDataHostWhitelist(connection)
    if self.requestOnlineContractsSync ~= nil then
        self:requestOnlineContractsSync()
    end
    if connection == "LOCAL_HOST" then
        if self.receiveDataHostToken ~= nil then
            self:receiveDataHostToken(self.serverWhitelist)
        end
    elseif SyncMarketWhitelistEvent ~= nil and type(connection) == "table" and connection.sendEvent ~= nil then
        connection:sendEvent(SyncMarketWhitelistEvent.new(self.serverWhitelist, true))
    end
end

---Applies branding from the promoted Data-Host connection state on the Server
---@param hostState table|nil Entry from self.clientExeStates[nextConn]
function GlobalMarket:applyDataHostBranding(hostState)
    local privName = GlobalMarketBranding.getStatePrivateMarketName(hostState)
    self.onlineMarketName = privName
    self.isPrivateOnlineMarket = (privName ~= nil)
    self.onlineContractsSupported = (hostState ~= nil and hostState.contractsSupported == true)
    if self.setOnlineVehiclesSupported ~= nil then
        self:setOnlineVehiclesSupported(hostState ~= nil and hostState.vehiclesSupported == true)
    end
    if self.setOnlineAnimalsSupported ~= nil then
        self:setOnlineAnimalsSupported(hostState ~= nil and hostState.animalsSupported == true,
            hostState ~= nil and hostState.animalAuctionsSupported == true)
    end
end

---Applies host branding on failover or promotion and clears stale items if market identity changed
---@param hostState table|nil Entry from self.clientExeStates[nextConn]
---@param prevWasOnline boolean Whether server was already online before selecting the new host
function GlobalMarket:onDataHostSelectedBranding(hostState, prevWasOnline)
    local prevName = self.onlineMarketName
    local prevPriv = (self.isPrivateOnlineMarket == true)
    self:applyDataHostBranding(hostState)

    if prevWasOnline and (self.onlineMarketName ~= prevName or self.isPrivateOnlineMarket ~= prevPriv) then
        self:resetMarketItemsForMarketSwitch()
        if self.onOnlineMarketSwitchedContracts ~= nil then
            self:onOnlineMarketSwitchedContracts()
        end
    elseif self.broadcastContractsState ~= nil then
        self:broadcastContractsState()
    end
    self:refreshBrandingUiIfOpen()
end

---Updates server branding live when the active Data-Host switches markets mid-session
---@param connection any Active Data-Host connection key ("LOCAL_HOST" or MP Connection)
function GlobalMarket:updateActiveDataHostBranding(connection)
    local hostState = (self.clientExeStates ~= nil) and self.clientExeStates[connection] or nil
    if not self:isClientEligibleForSessionMarket(hostState) then
        if self.assignNextDataHost ~= nil then
            self:assignNextDataHost()
        end
        return
    end

    local newContractsSup = (hostState.contractsSupported == true)
    local contractsSupChanged = (newContractsSup ~= (self.onlineContractsSupported == true))
    self.onlineContractsSupported = newContractsSup
    if self.setOnlineVehiclesSupported ~= nil then
        self:setOnlineVehiclesSupported(hostState.vehiclesSupported == true)
    end
    if self.setOnlineAnimalsSupported ~= nil then
        self:setOnlineAnimalsSupported(hostState.animalsSupported == true, hostState.animalAuctionsSupported == true)
    end

    local newPrivName = GlobalMarketBranding.getStatePrivateMarketName(hostState)
    local newPriv = (newPrivName ~= nil)

    if newPrivName == self.onlineMarketName and newPriv == self.isPrivateOnlineMarket then
        if contractsSupChanged and self.broadcastContractsState ~= nil then
            self:broadcastContractsState()
        end
        return
    end

    self.onlineMarketName = newPrivName
    self.isPrivateOnlineMarket = newPriv
    self:resetMarketItemsForMarketSwitch()
    if self.onOnlineMarketSwitchedContracts ~= nil then
        self:onOnlineMarketSwitchedContracts()
    end
    self:refreshBrandingUiIfOpen()
    self:dispatchDataHostWhitelist(connection)

    if self.refreshMarketPrices ~= nil then
        self:refreshMarketPrices()
    end
    if g_server ~= nil and SynchOfflineMarketEvent ~= nil then
        g_server:broadcastEvent(SynchOfflineMarketEvent.new())
    end
end

---Validates incoming Data-Host market sync branding and refreshes whitelist if market changed
---@param connection any Active Data-Host connection ("LOCAL_HOST" or MP Connection)
---@param marketName string|nil Market name carried by sync payload
---@param isPrivateMarket boolean|nil Private market flag carried by sync payload
---@return boolean isAllowed True if packet branding is valid and accepted
function GlobalMarket:onDataHostPacketBranding(connection, marketName, isPrivateMarket)
    if self.dataHostConnection ~= connection then
        return false
    end

    local cleanName = GlobalMarketBranding.sanitizeMarketName(marketName)
    local newPriv = (isPrivateMarket == true) or (cleanName ~= nil)
    if newPriv and cleanName == nil then
        return false
    end
    local effectiveName = newPriv and cleanName or nil

    if self.clientExeStates ~= nil and self.clientExeStates[connection] ~= nil then
        self.clientExeStates[connection].marketName = effectiveName
        self.clientExeStates[connection].isPrivateMarket = newPriv
    end

    if effectiveName ~= self.onlineMarketName or newPriv ~= self.isPrivateOnlineMarket then
        self:dispatchDataHostWhitelist(connection)
    end

    return true
end

---Validates, applies, and broadcasts an authoritative server market data payload
---@param connection any Active Data-Host connection ("LOCAL_HOST" or MP Connection)
---@param marketData table Parsed market payload from companion client
---@param marketName string|nil Market name carried by payload
---@param isPrivateMarket boolean|nil Private market flag carried by payload
function GlobalMarket:applyAndBroadcastServerMarketPacket(connection, marketData, marketName, isPrivateMarket)
    if not self:onDataHostPacketBranding(connection, marketName, isPrivateMarket) then
        return
    end
    self:applySyncedBranding(marketName, isPrivateMarket)
    if self.applySyncedMarketData ~= nil then
        self:applySyncedMarketData(marketData)
    end
    if g_server ~= nil and MarketDataSyncEvent ~= nil then
        g_server:broadcastEvent(MarketDataSyncEvent.newFromServerState(self))
    end
end

---Applies authoritative server branding received via MarketDataSyncEvent or SynchOfflineMarketEvent
---@param marketName string|nil
---@param isPrivateMarket boolean|nil
function GlobalMarket:applySyncedBranding(marketName, isPrivateMarket)
    local cleanName = GlobalMarketBranding.sanitizeMarketName(marketName)
    local newPriv = (isPrivateMarket == true) or (cleanName ~= nil)
    local changed = (cleanName ~= self.onlineMarketName or newPriv ~= self.isPrivateOnlineMarket)
    if self.isOnline == true and changed then
        self:resetMarketItemsForMarketSwitch()
    end
    self.onlineMarketName = cleanName
    self.isPrivateOnlineMarket = newPriv
    if changed then
        self:refreshBrandingUiIfOpen()
    end
end

---Resets authoritative online market branding when falling back to Offline mode
function GlobalMarket:clearOnlineMarketBranding()
    self.onlineMarketName = nil
    self.isPrivateOnlineMarket = false
    self.onlineContractsSupported = false
    if self.setOnlineVehiclesSupported ~= nil then
        self:setOnlineVehiclesSupported(false)
    end
    if self.setOnlineAnimalsSupported ~= nil then
        self:setOnlineAnimalsSupported(false, false)
    end
end

---Resolves the validated full local filesystem path for the custom market logo, or nil if unavailable
---@return string|nil
function GlobalMarket:resolveLocalLogoFullPath()
    if self.debugBrandingOverrideActive then
        if self.debugBrandingLogoPath ~= nil and fileExists(self.debugBrandingLogoPath) then
            return self.debugBrandingLogoPath
        end
        return nil
    end

    if not self:getIsMarketOnline() or not self.isExeRunningLocal or not self.hasBackendConnection then
        return nil
    end

    -- On Standby MP clients, only display local logo if connected to the same market as the active Data-Host
    if not self.isDataHost and (self.localExeMarketName or "") ~= (self.onlineMarketName or "") then
        return nil
    end

    local baseFolder = self.settingsFolder or (getUserProfileAppPath() .. "modSettings/" .. GlobalMarket.modName .. "/")

    if self.localCustomLogoFile ~= nil then
        local explicitPath = baseFolder .. self.localCustomLogoFile
        if fileExists(explicitPath) then
            return explicitPath
        end
    end

    if self.localHasCustomLogo then
        for _, candidate in ipairs(GlobalMarketBranding.DEFAULT_LOGO_CANDIDATES) do
            local candidatePath = baseFolder .. candidate
            if fileExists(candidatePath) then
                return candidatePath
            end
        end
    end

    return nil
end

---Refreshes the GlobalMarket menu header immediately if the frame is currently visible
function GlobalMarket:refreshBrandingUiIfOpen()
    local ui = self.ui or (g_currentMission ~= nil and g_currentMission.globalMarketUi or nil)
    if ui ~= nil and ui:getIsVisible() then
        GlobalMarketBranding.updateMenuHeader(ui, self)
    end
end

---Updates marketStatusTitle, marketStatusDesc, and marketCustomLogo on GlobalMarketUI
---@param ui table GlobalMarketUI controller instance
---@param gm table GlobalMarket instance
function GlobalMarketBranding.updateMenuHeader(ui, gm)
    if ui == nil or gm == nil then
        return
    end

    local isOnline = gm:getIsMarketOnline() or (gm.debugBrandingOverrideActive == true)
    local maintenanceTitle, maintenanceDesc = nil, nil
    if gm.getMaintenanceHeader ~= nil then
        maintenanceTitle, maintenanceDesc = gm:getMaintenanceHeader()
    end
    -- Map refused by the backend: same header slot as maintenance
    if maintenanceTitle == nil and gm.getUnsupportedContentHeader ~= nil then
        maintenanceTitle, maintenanceDesc = gm:getUnsupportedContentHeader()
    end
    local effectiveName = gm.debugBrandingOverrideActive and gm.debugBrandingMarketName or gm.onlineMarketName

    if ui.marketStatusTitle ~= nil and ui.marketStatusDesc ~= nil then
        if maintenanceTitle ~= nil then
            ui.marketStatusTitle:setText(maintenanceTitle)
            ui.marketStatusDesc:setText(maintenanceDesc)
        elseif isOnline then
            if effectiveName ~= nil and effectiveName ~= "" then
                local fmt = ui.i18n:getText("ui_ingameMenuGlobalMarketOnlineCustom")
                ui.marketStatusTitle:setText(string.format(fmt, effectiveName))
                ui.marketStatusDesc:setText(ui.i18n:getText("ui_ingameMenuGlobalMarketOnlineCustomDesc"))
            else
                ui.marketStatusTitle:setText(ui.i18n:getText("ui_ingameMenuGlobalMarketOnline"))
                ui.marketStatusDesc:setText(ui.i18n:getText("ui_ingameMenuGlobalMarketOnlineDesc"))
            end
        else
            ui.marketStatusTitle:setText(ui.i18n:getText("ui_ingameMenuGlobalMarketOffline"))
            ui.marketStatusDesc:setText(ui.i18n:getText("ui_ingameMenuGlobalMarketOfflineDesc"))
        end
    end

    if ui.marketCustomLogo ~= nil then
        local logoPath = isOnline and gm:resolveLocalLogoFullPath() or nil
        if logoPath ~= nil then
            if gm.brandingLogoReloadPending or ui.loadedCustomLogoPath ~= logoPath then
                if gm.brandingLogoReloadPending and ui.marketCustomLogo.overlay ~= nil then
                    GuiOverlay.deleteOverlay(ui.marketCustomLogo.overlay)
                end
                ui.marketCustomLogo:setImageFilename(logoPath)
                ui.loadedCustomLogoPath = logoPath
                gm.brandingLogoReloadPending = false
            end

            local hasOverlay = ui.marketCustomLogo.overlay ~= nil
                and ui.marketCustomLogo.overlay.overlay ~= nil
                and ui.marketCustomLogo.overlay.overlay ~= 0
            ui.marketCustomLogo:setVisible(hasOverlay)
        else
            ui.marketCustomLogo:setVisible(false)
        end
    end
end

---Debug console command to preview all 3 online branding tiers ingame (requires GM Debug Mode)
function GlobalMarket:consoleCommandTestBranding(tierArg, nameOrLogoArg, logoArg)
    if GlobalMarketSettings == nil or GlobalMarketSettings.current == nil or not GlobalMarketSettings.current.isDebugActive then
        return "GM Debug Mode is disabled."
    end

    if tierArg == nil or tierArg == "" or tierArg == "off" or tierArg == "0" then
        self.debugBrandingOverrideActive = false
        self.debugBrandingMarketName = nil
        self.debugBrandingLogoPath = nil
        self.brandingLogoReloadPending = true
        self:refreshBrandingUiIfOpen()
        return "GM Branding Preview disabled (restored live market header)."
    end

    local tier = tonumber(tierArg)
    if tier ~= 1 and tier ~= 2 and tier ~= 3 then
        return "Usage: gmTestBranding <0|off | 1 [logoFile] | 2 [marketName] | 3 [marketName] [logoFile]>"
    end

    local baseFolder = self.settingsFolder or (getUserProfileAppPath() .. "modSettings/" .. GlobalMarket.modName .. "/")
    local chosenLogoFile = (tier == 1) and nameOrLogoArg or logoArg
    local resolvedLogo = nil

    if tier == 1 or tier == 3 then
        local cleanRel = GlobalMarketBranding.sanitizeLogoRelPath(chosenLogoFile)
        if cleanRel ~= nil and fileExists(baseFolder .. cleanRel) then
            resolvedLogo = baseFolder .. cleanRel
        else
            for _, candidate in ipairs(GlobalMarketBranding.DEFAULT_LOGO_CANDIDATES) do
                if fileExists(baseFolder .. candidate) then
                    resolvedLogo = baseFolder .. candidate
                    break
                end
            end
            if resolvedLogo == nil then
                resolvedLogo = GlobalMarket.dir .. "icon_GM.dds"
            end
        end
    end

    self.debugBrandingOverrideActive = true
    self.debugBrandingMarketName = (tier == 2 or tier == 3)
        and (GlobalMarketBranding.sanitizeMarketName(nameOrLogoArg) or "WeekendFarmers")
        or nil
    self.debugBrandingLogoPath = resolvedLogo
    self.brandingLogoReloadPending = true
    self:refreshBrandingUiIfOpen()

    return string.format("GM Branding Preview Tier %d active (Market='%s', Logo='%s')",
        tier, tostring(self.debugBrandingMarketName or "Official"), tostring(resolvedLogo or "None"))
end
