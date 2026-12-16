-- =========================================================================================
-- FS25_GlobalMarket - GlobalMarketSettings.lua
-- Multi-profile modSettings persistence (SP/MP/Dedi), option callbacks and network sync.
-- The options page itself is GlobalMarketSettingsDialog.
-- Author: D-S-Agrarservice
-- =========================================================================================

GlobalMarketSettings = {}
GlobalMarketSettings.MOD_NAME = g_currentModName
GlobalMarketSettings.isMenuInjected = false
GlobalMarketSettings.CONTROLS = {}

GlobalMarketSettings.OPTIONS = {
    DELIVERY_BASE = {0, 10, 25, 50, 75, 100, 150, 200},
    DELIVERY_LITER = {0.0, 0.01, 0.02, 0.05, 0.10, 0.20},
    -- Dealer Markup in percent (e.g., 5 = 5% price increase when buying)
    DEALER_MARKUP = {0, 2, 5, 10, 15, 20, 25}, 
    -- Market Capacity in Liters (500k, 1M, 2M, 5M, 10M, 20M)
    MARKET_CAPACITY = {500000, 1000000, 2000000, 5000000, 10000000, 20000000},
    STORAGE_DECAY = {0, 3, 6, 9, 12},
    -- 1=Scarcity (Stock-based), 2=Random (Time/Quota-based), 3=Off
    GREAT_DEMAND_MODE = {1, 2, 3},
    -- 1=All (Contracts+Offers), 2=Contracts Only, 3=Players Only (PvP)
    NPC_ACTIVITY_MODE = {1, 2, 3},
    -- 1=All Online+Local, 2=Contracts Online, 3=Offers Online, 4=Local Only
    ONLINE_CONTRACTS_MODE = {1, 2, 3, 4},
    -- Contract board limits: active contracts per farm, NPC board target counts (0 = Off)
    MAX_FARM_CONTRACTS = {1, 2, 3, 5, 8},
    NPC_CONTRACTS_TARGET = {0, 3, 5, 8, 12, 16},
    NPC_OFFERS_TARGET = {0, 2, 3, 5, 8, 12},
    -- Used vehicle market: NPC vehicle trading 0=Off, 1=Low, 2=Normal
    VEHICLE_NPC_MODE = {0, 1, 2},
    -- Cross-server vehicle market: 1=Off, 2=On
    VEHICLE_ONLINE_MODE = {false, true},
    -- Cross-server animal market: 1=Off, 2=On
    ANIMAL_ONLINE_MODE = {false, true},
    -- Livestock market: NPC animal trading 0=Off, 1=Low, 2=Normal
    ANIMAL_NPC_MODE = {0, 1, 2},
    -- Online market Data-Host on a server: 1=Admins only, 2=Every player with the client
    DATA_HOST_MODE = {1, 2},
    -- Log severity levels ordered from Info to Trace
    DEBUG_LEVEL = {"Info", "Warning", "Error", "Debug", "Trace"},
    DEBUG_DURATION = {"1 Hour", "3 Hours"},
    -- 1=Ignore, 2=Warn Only, 3=Smart (Default), 4=Paranoia
    COMPAT_MODE = {"1: Ignore", "2: Warn Only", "3: Smart (Default*)", "4: Paranoia*"}
}

GlobalMarketSettings.current = {
    deliveryBaseIndex = 4,   -- Default: 50
    deliveryLiterIndex = 4,  -- Default: 0.05
    dealerMarkupIndex = 3,   -- Default: 5%
    capacityIndex = 3,       -- Default 2M Liters
    storageDecayIndex = 3,   -- Default: 6 Months (Index 3)
    greatDemandModeIndex = 1,-- Default: 1 (Stock/Scarcity-based)
    npcActivityModeIndex = 1,-- Default: 1 (All NPC Contracts & Offers)
    onlineContractsModeIndex = 1, -- Default: 1 (All Online + Local)
    maxFarmContractsIndex = 3,    -- Default: 3 active contracts per farm
    npcContractsTargetIndex = 3,  -- Default: 5 open NPC supply contracts
    npcOffersTargetIndex = 3,     -- Default: 3 open NPC direct offers
    vehicleNpcModeIndex = 3,      -- Default: Normal NPC vehicle trading
    vehicleOnlineModeIndex = 2,   -- Default: On (online vehicle market when the client supports it)
    animalNpcModeIndex = 3,       -- Default: Normal NPC animal trading
    animalOnlineModeIndex = 2,    -- Default: On (online animal market when the client supports it)
    dataHostModeIndex = 1,        -- Default: Admins only may connect the server to the online market
    showVehicleNotices = true,    -- Default: On (personal HUD notice for new vehicle listings)
    isDebugActive = false,   -- Default: Off (Boolean for BinaryOption)
    debugLevelIndex = 1,     -- Default: Info
    debugDurationIndex = 1,  -- Default: 1 Hour
    isDetailedFinance = false, -- Default: Off (Simple Finance)
    compatModeIndex = 3,     -- Default: Strict (Auto-resolve known conflicts)
    isIconPulseActive = true,  -- Default: On
    showStatusIcon = true    -- Default: On (Controls HUD icon visibility)
}

-- Option list of every index setting, used to reject indices from the network or a hand-edited settings.xml
GlobalMarketSettings.INDEX_OPTIONS = {
    deliveryBaseIndex = "DELIVERY_BASE",
    deliveryLiterIndex = "DELIVERY_LITER",
    dealerMarkupIndex = "DEALER_MARKUP",
    capacityIndex = "MARKET_CAPACITY",
    storageDecayIndex = "STORAGE_DECAY",
    greatDemandModeIndex = "GREAT_DEMAND_MODE",
    npcActivityModeIndex = "NPC_ACTIVITY_MODE",
    onlineContractsModeIndex = "ONLINE_CONTRACTS_MODE",
    maxFarmContractsIndex = "MAX_FARM_CONTRACTS",
    npcContractsTargetIndex = "NPC_CONTRACTS_TARGET",
    npcOffersTargetIndex = "NPC_OFFERS_TARGET",
    vehicleNpcModeIndex = "VEHICLE_NPC_MODE",
    vehicleOnlineModeIndex = "VEHICLE_ONLINE_MODE",
    animalNpcModeIndex = "ANIMAL_NPC_MODE",
    animalOnlineModeIndex = "ANIMAL_ONLINE_MODE",
    dataHostModeIndex = "DATA_HOST_MODE",
    debugLevelIndex = "DEBUG_LEVEL",
    debugDurationIndex = "DEBUG_DURATION",
    compatModeIndex = "COMPAT_MODE"
}

-- Static defaults of the index settings (the difficulty-based ones come from getDefaultIndices)
GlobalMarketSettings.DEFAULT_INDICES = {}
for field in pairs(GlobalMarketSettings.INDEX_OPTIONS) do
    GlobalMarketSettings.DEFAULT_INDICES[field] = GlobalMarketSettings.current[field]
end

---Returns index if it points into the option list of a setting, otherwise fallback
---@param field string Key in GlobalMarketSettings.current, e.g. "deliveryBaseIndex"
---@param index number|nil
---@param fallback number
---@return number
function GlobalMarketSettings.getValidIndex(field, index, fallback)
    local options = GlobalMarketSettings.OPTIONS[GlobalMarketSettings.INDEX_OPTIONS[field] or ""]
    index = tonumber(index)
    if options ~= nil and index ~= nil and index == math.floor(index) and index >= 1 and index <= #options then
        return index
    end
    return fallback
end

-- Gets default indices based on the game's economic difficulty
-- 1 = Easy, 2 = Normal, 3 = Hard
-- Returns: deliveryBaseIndex, deliveryLiterIndex, dealerMarkupIndex, capacityIndex
function GlobalMarketSettings:getDefaultIndices()
    local diff = 2
    if g_currentMission ~= nil and g_currentMission.missionInfo ~= nil then
        diff = g_currentMission.missionInfo.economicDifficulty
    end

    if diff == 1 then
        return 2, 2, 2, 4 -- Easy: Base=10, Liter=0.01, Markup=2%, Capacity=5M (Index 4)
    elseif diff == 3 then
        return 6, 5, 5, 2 -- Hard: Base=100, Liter=0.10, Markup=15%, Capacity=1M (Index 2)
    else
        return 4, 4, 3, 3 -- Normal: Base=50, Liter=0.05, Markup=5%, Capacity=2M (Index 3)
    end
end

---Replaces invalid indices in the current settings with their defaults
function GlobalMarketSettings:sanitizeCurrentIndices()
    local defaultBase, defaultLiter, defaultMarkup, defaultCapacity = self:getDefaultIndices()
    local defaults = {
        deliveryBaseIndex = defaultBase,
        deliveryLiterIndex = defaultLiter,
        dealerMarkupIndex = defaultMarkup,
        capacityIndex = defaultCapacity
    }
    for field in pairs(GlobalMarketSettings.INDEX_OPTIONS) do
        local fallback = defaults[field] or GlobalMarketSettings.DEFAULT_INDICES[field]
        self.current[field] = GlobalMarketSettings.getValidIndex(field, self.current[field], fallback)
    end
end

-- ============================================================================
-- Debug Module Synchronization
-- ============================================================================

-- Syncs the UI settings with the actual Debug Module logic
function GlobalMarketSettings:applyDebugSettings()
    -- Only proceed if the debug manager has been initialized by the core script
    if GlobalMarket.debugManager == nil then return end

    GlobalMarket.debugManager.isActive = self.current.isDebugActive

    -- Keep developer console commands synchronized with the active GM Debug Mode
    if g_currentMission ~= nil and g_currentMission.globalMarket ~= nil and g_currentMission.globalMarket.syncDebugConsoleCommands ~= nil then
        g_currentMission.globalMarket:syncDebugConsoleCommands(false)
    end

    -- If disabled, ensure deep logging is turned off
    if not GlobalMarket.debugManager.isActive then
        GlobalMarket.debugManager.deepLogActive = false
        return
    end

    -- Handle Deep Logging activation based on Level (4 = Debug, 5 = Trace)
    if self.current.debugLevelIndex >= 4 then
        local durationHours = (self.current.debugDurationIndex == 1) and 1 or 3
        GlobalMarket.debugManager:enableDeepLogging(durationHours)
    else
        GlobalMarket.debugManager.deepLogActive = false
    end
end

-- ============================================================================
-- Contract Board Limits
-- ============================================================================

-- Pushes the selected contract board limits into the live GlobalMarketContracts values
-- (out-of-range indices from hand-edited XML fall back to the defaults 3 / 5 / 3)
function GlobalMarketSettings:applyContractLimits()
    if GlobalMarketContracts == nil then return end
    local c = self.current
    GlobalMarketContracts.MAX_ACTIVE_CONTRACTS_PER_FARM = self.OPTIONS.MAX_FARM_CONTRACTS[c.maxFarmContractsIndex or 3] or 3
    GlobalMarketContracts.TARGET_NPC_CONTRACTS = self.OPTIONS.NPC_CONTRACTS_TARGET[c.npcContractsTargetIndex or 3] or 5
    GlobalMarketContracts.TARGET_NPC_OFFERS = self.OPTIONS.NPC_OFFERS_TARGET[c.npcOffersTargetIndex or 3] or 3
end

-- Applies the limits and lets the authoritative server trim/replenish the NPC board immediately
function GlobalMarketSettings:onContractLimitsUpdated()
    self:applyContractLimits()
    if g_currentMission ~= nil and g_currentMission.globalMarket ~= nil and g_currentMission.globalMarket.onContractLimitsChanged ~= nil then
        g_currentMission.globalMarket:onContractLimitsChanged()
    end
end

-- ============================================================================
-- XML Storage Manager (Multi-Profile Edition)
-- ============================================================================

-- Ensure the settings directory exists, fallback to standard modSettings folder
local settingsDirectory = g_currentModSettingsDirectory
if settingsDirectory == nil or settingsDirectory == "" then
    settingsDirectory = string.format("%smodSettings/%s/", getUserProfileAppPath(), GlobalMarketSettings.MOD_NAME)
end

-- Helper: Determines the correct XML Node prefix based on the environment.
function GlobalMarketSettings:getEnvPrefix()
    local isDedi = (g_dedicatedServer ~= nil)
    if not isDedi and StartParams ~= nil and type(StartParams.getIsSet) == "function" then
        isDedi = StartParams.getIsSet("server") or StartParams.getIsSet("serverWithGui")
    end

    if not isDedi and g_currentMission ~= nil then
        isDedi = g_currentMission.connectedToDedicatedServer
    end

    if isDedi then
        return "globalMarketSettings.profiles.dedi"
    elseif g_currentMission ~= nil and g_currentMission.missionDynamicInfo ~= nil and g_currentMission.missionDynamicInfo.isMultiplayer then
        return "globalMarketSettings.profiles.mp"
    else
        return "globalMarketSettings.profiles.sp"
    end
end

function GlobalMarketSettings:loadFromXML()
    local savePath = settingsDirectory .. "settings.xml"
    local prefix = self:getEnvPrefix()

    -- Fetch dynamic defaults based on game difficulty
    local defaultBase, defaultLiter, defaultMarkup, defaultCapacity = self:getDefaultIndices()

    local xmlFile = nil
    if fileExists(savePath) then
        xmlFile = XMLFile.load("GlobalMarketSettingsXML", savePath)
        if xmlFile == nil then
            Logging.warning("[%s] settings.xml could not be read, default settings restored.", tostring(self.MOD_NAME))
        end
    end

    -- No settings file yet or an unreadable one: apply the defaults and write a fresh file
    if xmlFile == nil then
        self.current.deliveryBaseIndex = defaultBase
        self.current.deliveryLiterIndex = defaultLiter
        self.current.dealerMarkupIndex = defaultMarkup
        self.current.capacityIndex = defaultCapacity
        self.current.storageDecayIndex = 3
        self.current.greatDemandModeIndex = 1
        self.current.npcActivityModeIndex = 1
        self.current.onlineContractsModeIndex = 1
        self.current.maxFarmContractsIndex = 3
        self.current.npcContractsTargetIndex = 3
        self.current.npcOffersTargetIndex = 3
        self.current.vehicleNpcModeIndex = 3
        self.current.vehicleOnlineModeIndex = 2
        self.current.animalNpcModeIndex = 3
        self.current.animalOnlineModeIndex = 2
        self.current.dataHostModeIndex = 1
        self.current.showVehicleNotices = true
        self.current.isDetailedFinance = false
        self.current.isDebugActive = false
        self.current.debugLevelIndex = 1
        self.current.debugDurationIndex = 1
        self.current.compatModeIndex = 3
        self.current.isIconPulseActive = true
        self.current.showStatusIcon = true 

        self:saveToXML()
        self:applyDebugSettings()

        GlobalMarket.DELIVER_COST = self.OPTIONS.DELIVERY_BASE[self.current.deliveryBaseIndex]
        GlobalMarket.DELIVER_COST_PERLITER = self.OPTIONS.DELIVERY_LITER[self.current.deliveryLiterIndex]
        GlobalMarket.DEALER_MARKUP = self.OPTIONS.DEALER_MARKUP[self.current.dealerMarkupIndex]
        GlobalMarket.MARKET_CAPACITY = self.OPTIONS.MARKET_CAPACITY[self.current.capacityIndex]
        GlobalMarket.STORAGE_DECAY_MONTHS = self.OPTIONS.STORAGE_DECAY[self.current.storageDecayIndex] or 6
        GlobalMarket.GREAT_DEMAND_MODE = self.OPTIONS.GREAT_DEMAND_MODE[self.current.greatDemandModeIndex] or 1
        GlobalMarket.NPC_ACTIVITY_MODE = self.OPTIONS.NPC_ACTIVITY_MODE[self.current.npcActivityModeIndex] or 1
        GlobalMarket.ONLINE_CONTRACTS_MODE = self.OPTIONS.ONLINE_CONTRACTS_MODE[self.current.onlineContractsModeIndex] or 1
        GlobalMarket.VEHICLE_NPC_LEVEL = self.OPTIONS.VEHICLE_NPC_MODE[self.current.vehicleNpcModeIndex] or 2
        GlobalMarket.VEHICLE_ONLINE_ENABLED = self.OPTIONS.VEHICLE_ONLINE_MODE[self.current.vehicleOnlineModeIndex] ~= false
        GlobalMarket.ANIMAL_NPC_LEVEL = self.OPTIONS.ANIMAL_NPC_MODE[self.current.animalNpcModeIndex] or 2
        GlobalMarket.ANIMAL_ONLINE_ENABLED = self.OPTIONS.ANIMAL_ONLINE_MODE[self.current.animalOnlineModeIndex] ~= false
        self:applyDataHostMode()
        self:applyContractLimits()
        if GlobalMarketFinance ~= nil then
            GlobalMarketFinance.isDetailedCached = false
        end
        return
    end

    local profileExisted = xmlFile:hasProperty(prefix)
    -- Load Delivery & Markup Costs
    self.current.deliveryBaseIndex = xmlFile:getInt(prefix .. "#deliveryBaseIndex", defaultBase)
    self.current.deliveryLiterIndex = xmlFile:getInt(prefix .. "#deliveryLiterIndex", defaultLiter)
    self.current.dealerMarkupIndex = xmlFile:getInt(prefix .. "#dealerMarkupIndex", defaultMarkup)
    self.current.capacityIndex = xmlFile:getInt(prefix .. "#capacityIndex", defaultCapacity)
    self.current.storageDecayIndex = xmlFile:getInt(prefix .. "#storageDecayIndex", 3)
    self.current.greatDemandModeIndex = xmlFile:getInt(prefix .. "#greatDemandModeIndex", 1)
    self.current.npcActivityModeIndex = xmlFile:getInt(prefix .. "#npcActivityModeIndex", 1)
    self.current.onlineContractsModeIndex = xmlFile:getInt(prefix .. "#onlineContractsModeIndex", 1)
    self.current.maxFarmContractsIndex = xmlFile:getInt(prefix .. ".contractLimits#maxFarmContractsIndex", 3)
    self.current.npcContractsTargetIndex = xmlFile:getInt(prefix .. ".contractLimits#npcContractsTargetIndex", 3)
    self.current.npcOffersTargetIndex = xmlFile:getInt(prefix .. ".contractLimits#npcOffersTargetIndex", 3)
    self.current.vehicleNpcModeIndex = xmlFile:getInt(prefix .. ".vehicleMarket#npcModeIndex", 3)
    self.current.vehicleOnlineModeIndex = xmlFile:getInt(prefix .. ".vehicleMarket#onlineModeIndex", 2)
    self.current.animalNpcModeIndex = xmlFile:getInt(prefix .. ".animalMarket#npcModeIndex", 3)
    self.current.animalOnlineModeIndex = xmlFile:getInt(prefix .. ".animalMarket#onlineModeIndex", 2)
    self.current.dataHostModeIndex = xmlFile:getInt(prefix .. ".onlineMarket#dataHostModeIndex", 1)
    self.current.showVehicleNotices = xmlFile:getBool(prefix .. ".vehicleMarket#showNotices", true)

    -- Load Detailed Finance Setting
    self.current.isDetailedFinance = xmlFile:getBool(prefix .. "#isDetailedFinance", false)
    if GlobalMarketFinance ~= nil then
        GlobalMarketFinance.isDetailedCached = (self.current.isDetailedFinance == true)
    end

    -- Load Debug Settings
    self.current.isDebugActive = xmlFile:getBool(prefix .. ".debug#isActive", false)
    self.current.debugLevelIndex = xmlFile:getInt(prefix .. ".debug#levelIndex", 1)
    self.current.debugDurationIndex = xmlFile:getInt(prefix .. ".debug#durationIndex", 1)

    -- Load Compatibility Setting
    self.current.compatModeIndex = xmlFile:getInt(prefix .. ".compatibility#modeIndex", 3)
    self.current.isIconPulseActive = xmlFile:getBool(prefix .. "#isIconPulseActive", true)
    self.current.showStatusIcon = xmlFile:getBool(prefix .. "#showStatusIcon", true)
    self:sanitizeCurrentIndices()

    -- Apply loaded values to active global variables
    GlobalMarket.DELIVER_COST = self.OPTIONS.DELIVERY_BASE[self.current.deliveryBaseIndex]
    GlobalMarket.DELIVER_COST_PERLITER = self.OPTIONS.DELIVERY_LITER[self.current.deliveryLiterIndex]
    GlobalMarket.DEALER_MARKUP = self.OPTIONS.DEALER_MARKUP[self.current.dealerMarkupIndex]
    GlobalMarket.MARKET_CAPACITY = self.OPTIONS.MARKET_CAPACITY[self.current.capacityIndex]
    GlobalMarket.STORAGE_DECAY_MONTHS = self.OPTIONS.STORAGE_DECAY[self.current.storageDecayIndex] or 6
    GlobalMarket.GREAT_DEMAND_MODE = self.OPTIONS.GREAT_DEMAND_MODE[self.current.greatDemandModeIndex] or 1
    GlobalMarket.NPC_ACTIVITY_MODE = self.OPTIONS.NPC_ACTIVITY_MODE[self.current.npcActivityModeIndex] or 1
    GlobalMarket.ONLINE_CONTRACTS_MODE = self.OPTIONS.ONLINE_CONTRACTS_MODE[self.current.onlineContractsModeIndex] or 1
    GlobalMarket.VEHICLE_NPC_LEVEL = self.OPTIONS.VEHICLE_NPC_MODE[self.current.vehicleNpcModeIndex] or 2
    GlobalMarket.VEHICLE_ONLINE_ENABLED = self.OPTIONS.VEHICLE_ONLINE_MODE[self.current.vehicleOnlineModeIndex] ~= false
    GlobalMarket.ANIMAL_NPC_LEVEL = self.OPTIONS.ANIMAL_NPC_MODE[self.current.animalNpcModeIndex] or 2
    GlobalMarket.ANIMAL_ONLINE_ENABLED = self.OPTIONS.ANIMAL_ONLINE_MODE[self.current.animalOnlineModeIndex] ~= false
    self:applyDataHostMode()
    self:applyContractLimits()

    self:applyDebugSettings()
    xmlFile:delete()

    if GlobalMarket.debugManager ~= nil then
        GlobalMarket.debugManager:info("Settings: Loaded profile '%s' from XML.", prefix)
    end

    -- Persist the environment profile (sp/mp/dedi) if it did not exist in settings.xml yet
    if not profileExisted then
        self:saveToXML()
    end
end

function GlobalMarketSettings:saveToXML()
    createFolder(settingsDirectory)
    local savePath = settingsDirectory .. "settings.xml"
    local prefix = self:getEnvPrefix()

    local xmlFile
    if fileExists(savePath) then
        xmlFile = XMLFile.load("GlobalMarketSettingsXML", savePath)
    end
    -- New file, or replace an unreadable one
    if xmlFile == nil then
        xmlFile = XMLFile.create("GlobalMarketSettingsXML", savePath, "globalMarketSettings")
    end

    if xmlFile ~= nil then
        xmlFile:setInt(prefix .. "#deliveryBaseIndex", self.current.deliveryBaseIndex)
        xmlFile:setInt(prefix .. "#deliveryLiterIndex", self.current.deliveryLiterIndex)
        xmlFile:setInt(prefix .. "#dealerMarkupIndex", self.current.dealerMarkupIndex)
        xmlFile:setInt(prefix .. "#capacityIndex", self.current.capacityIndex)
        xmlFile:setInt(prefix .. "#storageDecayIndex", self.current.storageDecayIndex or 3)
        xmlFile:setInt(prefix .. "#greatDemandModeIndex", self.current.greatDemandModeIndex or 1)
        xmlFile:setInt(prefix .. "#npcActivityModeIndex", self.current.npcActivityModeIndex or 1)
        xmlFile:setInt(prefix .. "#onlineContractsModeIndex", self.current.onlineContractsModeIndex or 1)
        xmlFile:setInt(prefix .. ".contractLimits#maxFarmContractsIndex", self.current.maxFarmContractsIndex or 3)
        xmlFile:setInt(prefix .. ".contractLimits#npcContractsTargetIndex", self.current.npcContractsTargetIndex or 3)
        xmlFile:setInt(prefix .. ".contractLimits#npcOffersTargetIndex", self.current.npcOffersTargetIndex or 3)
        xmlFile:setInt(prefix .. ".vehicleMarket#npcModeIndex", self.current.vehicleNpcModeIndex or 3)
        xmlFile:setInt(prefix .. ".vehicleMarket#onlineModeIndex", self.current.vehicleOnlineModeIndex or 2)
        xmlFile:setInt(prefix .. ".animalMarket#npcModeIndex", self.current.animalNpcModeIndex or 3)
        xmlFile:setInt(prefix .. ".animalMarket#onlineModeIndex", self.current.animalOnlineModeIndex or 2)
        xmlFile:setInt(prefix .. ".onlineMarket#dataHostModeIndex", self.current.dataHostModeIndex or 1)
        xmlFile:setBool(prefix .. ".vehicleMarket#showNotices", self.current.showVehicleNotices ~= false)

        xmlFile:setBool(prefix .. "#isDetailedFinance", self.current.isDetailedFinance)

        xmlFile:setBool(prefix .. ".debug#isActive", self.current.isDebugActive)
        xmlFile:setInt(prefix .. ".debug#levelIndex", self.current.debugLevelIndex)
        xmlFile:setInt(prefix .. ".debug#durationIndex", self.current.debugDurationIndex)

        xmlFile:setInt(prefix .. ".compatibility#modeIndex", self.current.compatModeIndex)
        xmlFile:setBool(prefix .. "#isIconPulseActive", self.current.isIconPulseActive)
        xmlFile:setBool(prefix .. "#showStatusIcon", self.current.showStatusIcon)

        xmlFile:save()
        xmlFile:delete()

        if GlobalMarket.debugManager ~= nil then
            GlobalMarket.debugManager:info("Settings: Saved profile '%s' to XML.", prefix)
        end
    end
end

function GlobalMarketSettings:broadcastChanges()
    if SyncGlobalMarketSettingsEvent == nil then return end

    local c = self.current

    -- Save locally immediately across all environments (SP, Dedi, or MP Client).
    -- This ensures the client admin saves their own changes before the network sync,
    -- bypassing the issue where the sender is ignored by the server's broadcast echo.
    if self.saveToXML ~= nil then
        self:saveToXML()
    end

    -- Network Synchronization (skip for purely local client comfort settings)
    if self.isLocalChange then
        self.isLocalChange = false
        return
    end
    if g_server ~= nil then
        -- Server broadcasts the changes to all connected clients
        g_server:broadcastEvent(SyncGlobalMarketSettingsEvent.new(
            c.deliveryBaseIndex, c.deliveryLiterIndex, c.isDetailedFinance, c.isDebugActive,
            c.debugLevelIndex, c.debugDurationIndex, c.compatModeIndex, c.isIconPulseActive,
            c.showStatusIcon, c.dealerMarkupIndex, c.capacityIndex, c.storageDecayIndex,
            c.greatDemandModeIndex, c.npcActivityModeIndex, c.onlineContractsModeIndex,
            c.maxFarmContractsIndex, c.npcContractsTargetIndex, c.npcOffersTargetIndex, c.vehicleNpcModeIndex,
            c.animalNpcModeIndex, c.vehicleOnlineModeIndex, c.animalOnlineModeIndex, c.dataHostModeIndex
        ))
    else
        -- Client admin sends the changes to the dedicated server
        g_client:getServerConnection():sendEvent(SyncGlobalMarketSettingsEvent.new(
            c.deliveryBaseIndex, c.deliveryLiterIndex, c.isDetailedFinance, c.isDebugActive,
            c.debugLevelIndex, c.debugDurationIndex, c.compatModeIndex, c.isIconPulseActive,
            c.showStatusIcon, c.dealerMarkupIndex, c.capacityIndex, c.storageDecayIndex,
            c.greatDemandModeIndex, c.npcActivityModeIndex, c.onlineContractsModeIndex,
            c.maxFarmContractsIndex, c.npcContractsTargetIndex, c.npcOffersTargetIndex, c.vehicleNpcModeIndex,
            c.animalNpcModeIndex, c.vehicleOnlineModeIndex, c.animalOnlineModeIndex, c.dataHostModeIndex
        ))
    end
end

-- ============================================================================
-- Callbacks
-- ============================================================================

function GlobalMarketSettings:onBaseCostChanged(state)
    self.current.deliveryBaseIndex = state
    GlobalMarket.DELIVER_COST = self.OPTIONS.DELIVERY_BASE[state]
    self:broadcastChanges()
end

function GlobalMarketSettings:onLiterCostChanged(state)
    self.current.deliveryLiterIndex = state
    GlobalMarket.DELIVER_COST_PERLITER = self.OPTIONS.DELIVERY_LITER[state]
    self:broadcastChanges()
end

function GlobalMarketSettings:onDealerMarkupChanged(state)
    self.current.dealerMarkupIndex = state
    GlobalMarket.DEALER_MARKUP = self.OPTIONS.DEALER_MARKUP[state]
    self:broadcastChanges()
end

function GlobalMarketSettings:onCapacityChanged(state)
    self.current.capacityIndex = state
    GlobalMarket.MARKET_CAPACITY = self.OPTIONS.MARKET_CAPACITY[state]
    self:broadcastChanges()
end

function GlobalMarketSettings:onStorageDecayChanged(state)
    self.current.storageDecayIndex = state
    GlobalMarket.STORAGE_DECAY_MONTHS = self.OPTIONS.STORAGE_DECAY[state] or 6
    self:broadcastChanges()
end

function GlobalMarketSettings:onGreatDemandModeChanged(state)
    self.current.greatDemandModeIndex = state
    GlobalMarket.GREAT_DEMAND_MODE = self.OPTIONS.GREAT_DEMAND_MODE[state] or 1
    if g_currentMission ~= nil and g_currentMission.globalMarket ~= nil and g_currentMission.globalMarket.onGreatDemandModeChanged ~= nil then
        g_currentMission.globalMarket:onGreatDemandModeChanged(GlobalMarket.GREAT_DEMAND_MODE)
    end
    self:broadcastChanges()
end

function GlobalMarketSettings:onNpcActivityModeChanged(state)
    self.current.npcActivityModeIndex = state
    GlobalMarket.NPC_ACTIVITY_MODE = self.OPTIONS.NPC_ACTIVITY_MODE[state] or 1
    if g_currentMission ~= nil and g_currentMission.globalMarket ~= nil and g_currentMission.globalMarket.onNpcActivityModeChanged ~= nil then
        g_currentMission.globalMarket:onNpcActivityModeChanged(GlobalMarket.NPC_ACTIVITY_MODE)
    end
    self:broadcastChanges()
end

function GlobalMarketSettings:onOnlineContractsModeChanged(state)
    self.current.onlineContractsModeIndex = state
    GlobalMarket.ONLINE_CONTRACTS_MODE = self.OPTIONS.ONLINE_CONTRACTS_MODE[state] or 1
    if g_currentMission ~= nil and g_currentMission.globalMarket ~= nil and g_currentMission.globalMarket.onOnlineContractsModeChanged ~= nil then
        g_currentMission.globalMarket:onOnlineContractsModeChanged(GlobalMarket.ONLINE_CONTRACTS_MODE)
    end
    self:broadcastChanges()
end

function GlobalMarketSettings:onMaxFarmContractsChanged(state)
    self.current.maxFarmContractsIndex = state
    self:onContractLimitsUpdated()
    self:broadcastChanges()
end

function GlobalMarketSettings:onNpcContractsTargetChanged(state)
    self.current.npcContractsTargetIndex = state
    self:onContractLimitsUpdated()
    self:broadcastChanges()
end

function GlobalMarketSettings:onNpcOffersTargetChanged(state)
    self.current.npcOffersTargetIndex = state
    self:onContractLimitsUpdated()
    self:broadcastChanges()
end

function GlobalMarketSettings:onDetailedFinanceChanged(state)
    self.current.isDetailedFinance = (state == 2)
    if GlobalMarketFinance ~= nil then
        GlobalMarketFinance.isDetailedCached = self.current.isDetailedFinance
    end
    self.isLocalChange = true
    self:broadcastChanges()
    self.refreshMenuState()
end

function GlobalMarketSettings:onShowIconChanged(state)
    self.current.showStatusIcon = (state == 2)
    self.isLocalChange = true
    self:broadcastChanges()
    if GlobalMarketSettings.refreshMenuState ~= nil then
        GlobalMarketSettings.refreshMenuState()
    end
end

function GlobalMarketSettings:onIconPulseChanged(state)
    self.current.isIconPulseActive = (state == 2)
    self.isLocalChange = true
    self:broadcastChanges()
end

function GlobalMarketSettings:onCompatModeChanged(state)
    self.current.compatModeIndex = state
    self:broadcastChanges()
    if g_currentMission ~= nil and g_currentMission.globalMarket ~= nil and g_currentMission.globalMarket.compatibilityManager ~= nil then
        g_currentMission.globalMarket.compatibilityManager:checkActiveMods()
    end
end

function GlobalMarketSettings:onDebugModeChanged(state)
    self.current.isDebugActive = (state == 2)
    self:applyDebugSettings()
    self:broadcastChanges()
    self.refreshMenuState()
end

function GlobalMarketSettings:onDebugLevelChanged(state)
    self.current.debugLevelIndex = state
    self:applyDebugSettings()
    self:broadcastChanges()
    self.refreshMenuState()
end

function GlobalMarketSettings:onDebugDurationChanged(state)
    self.current.debugDurationIndex = state
    self:applyDebugSettings()
    self:broadcastChanges()
end

-- Used vehicle market: admin NPC trading level (synced)
function GlobalMarketSettings:onVehicleNpcModeChanged(state)
    self.current.vehicleNpcModeIndex = state
    GlobalMarket.VEHICLE_NPC_LEVEL = self.OPTIONS.VEHICLE_NPC_MODE[state] or 2
    if g_currentMission ~= nil and g_currentMission.globalMarket ~= nil and g_currentMission.globalMarket.onVehicleNpcModeChanged ~= nil then
        g_currentMission.globalMarket:onVehicleNpcModeChanged(GlobalMarket.VEHICLE_NPC_LEVEL)
    end
    self:broadcastChanges()
end

-- Cross-server vehicle market: admin switch (synced)
function GlobalMarketSettings:onVehicleOnlineModeChanged(state)
    self.current.vehicleOnlineModeIndex = state
    GlobalMarket.VEHICLE_ONLINE_ENABLED = self.OPTIONS.VEHICLE_ONLINE_MODE[state] ~= false
    if g_currentMission ~= nil and g_currentMission.globalMarket ~= nil and g_currentMission.globalMarket.onVehicleOnlineModeChanged ~= nil then
        g_currentMission.globalMarket:onVehicleOnlineModeChanged(GlobalMarket.VEHICLE_ONLINE_ENABLED)
    end
    self:broadcastChanges()
end

-- Cross-server animal market: admin switch (synced)
function GlobalMarketSettings:onAnimalOnlineModeChanged(state)
    self.current.animalOnlineModeIndex = state
    GlobalMarket.ANIMAL_ONLINE_ENABLED = self.OPTIONS.ANIMAL_ONLINE_MODE[state] ~= false
    if g_currentMission ~= nil and g_currentMission.globalMarket ~= nil and g_currentMission.globalMarket.onAnimalOnlineModeChanged ~= nil then
        g_currentMission.globalMarket:onAnimalOnlineModeChanged(GlobalMarket.ANIMAL_ONLINE_ENABLED)
    end
    self:broadcastChanges()
end

---Applies the Data-Host setting: true lets every player with the client become the Data-Host
function GlobalMarketSettings:applyDataHostMode()
    GlobalMarket.DATA_HOST_ALL_PLAYERS = self.OPTIONS.DATA_HOST_MODE[self.current.dataHostModeIndex] == 2
end

-- Online market Data-Host: who may connect a server to the online market (synced)
function GlobalMarketSettings:onDataHostModeChanged(state)
    self.current.dataHostModeIndex = state
    self:applyDataHostMode()
    if g_currentMission ~= nil and g_currentMission.globalMarket ~= nil and g_currentMission.globalMarket.onDataHostModeChanged ~= nil then
        g_currentMission.globalMarket:onDataHostModeChanged()
    end
    self:broadcastChanges()
end

-- Livestock market: admin NPC animal trading level (synced)
function GlobalMarketSettings:onAnimalNpcModeChanged(state)
    self.current.animalNpcModeIndex = state
    GlobalMarket.ANIMAL_NPC_LEVEL = self.OPTIONS.ANIMAL_NPC_MODE[state] or 2
    if g_currentMission ~= nil and g_currentMission.globalMarket ~= nil and g_currentMission.globalMarket.onAnimalNpcModeChanged ~= nil then
        g_currentMission.globalMarket:onAnimalNpcModeChanged(GlobalMarket.ANIMAL_NPC_LEVEL)
    end
    self:broadcastChanges()
end

-- Used vehicle market: personal HUD notice for new listings (not synced)
function GlobalMarketSettings:onVehicleNoticesChanged(state)
    self.current.showVehicleNotices = (state == 2)
    self.isLocalChange = true
    self:broadcastChanges()
end
