-- =========================================================================================
-- FS25_GlobalMarket - GlobalMarketOsvCapacity.lua
-- Free space of object storages managed by Object Storage Visuals (OSV, #53).
-- OSV storages with dynamic capacity decide by size, stacking and area whether another
-- bale or pallet fits; the XML capacity is not the real limit. OSV offers a capacity API
-- (g_currentMission.wfObjectStorageVisualsCapacityApi, version 1) that only runs on the
-- server. GM uses it for the buy dialog (async, via OsvCapacityEvent for MP clients) and
-- right before a purchase on the server (synchronous). Without OSV nothing changes.
-- Author: D-S-Agrarservice
-- =========================================================================================

GlobalMarketOsvCapacity = {}
GlobalMarketOsvCapacity.API_VERSION = 1

-- Client side: token of the latest dialog request; older answers are dropped.
-- activeDialog is the dialog that sent it (market buy dialog or contract dialog).
GlobalMarketOsvCapacity.nextToken = 0
GlobalMarketOsvCapacity.activeDialog = nil

---Returns the OSV capacity API (version 1) or nil
---@return table|nil
function GlobalMarketOsvCapacity.getApi()
    local api = g_currentMission ~= nil and g_currentMission.wfObjectStorageVisualsCapacityApi or nil
    if api == nil or api.apiVersion ~= GlobalMarketOsvCapacity.API_VERSION then
        return nil
    end
    return api
end

---True if OSV is active and handles visuals for this object storage (it may still answer notHandled)
---@param placeable table|nil
---@return boolean
function GlobalMarketOsvCapacity.getIsOsvStorage(placeable)
    return placeable ~= nil and placeable.spec_wfObjectStorageVisuals ~= nil
        and GlobalMarketOsvCapacity.getApi() ~= nil
end

---Builds the OSV format description exactly like the objects GM creates when buying
---@param isBale boolean
---@param xmlFilename string resolved bale or pallet XML
---@param fillTypeIndex number
---@param litersPerObject number
---@param farmId number
---@return table format
function GlobalMarketOsvCapacity.buildFormat(isBale, xmlFilename, fillTypeIndex, litersPerObject, farmId)
    local format = {
        kind = isBale and "bale" or "pallet",
        xmlFilename = xmlFilename,
        fillTypeIndex = fillTypeIndex,
        fillLevel = litersPerObject,
        ownerFarmId = farmId
    }
    if isBale then
        format.wrappingState = 0
        format.variationIndex = 1
        format.wrappingColor = { 1, 1, 1 }
    else
        local lowerXml = string.lower(xmlFilename or "")
        format.configurations = { fillUnit = 1 }
        format.isBigBag = string.find(lowerXml, "bigbag", 1, true) ~= nil
            and string.find(lowerXml, "bigbagpallet", 1, true) == nil
    end
    return format
end

-- =========================================================================
-- SERVER
-- =========================================================================

---Fresh check right before a purchase. Returns the number of objects that may be created,
---or nil if OSV doesn't handle this storage (then the caller keeps its own capacity logic).
---@param placeable table
---@param format table
---@param requestedCount number
---@return number|nil allowedCount
---@return string status
function GlobalMarketOsvCapacity.validatePurchase(placeable, format, requestedCount)
    local api = GlobalMarketOsvCapacity.getApi()
    if api == nil or placeable == nil or placeable.spec_wfObjectStorageVisuals == nil then
        return nil, "notHandled"
    end
    local count = math.max(0, math.min(math.floor(requestedCount or 0), 10000))
    local result = api:validateCapacity(placeable, format, count)
    if result == nil or result.status == "notHandled" then
        return nil, "notHandled"
    end
    if result.status ~= "ready" then
        return 0, tostring(result.status)
    end
    return math.max(0, math.min(count, math.floor(result.additionalCount or 0))), "ready"
end

---Runs an async capacity request on the server and calls onDone(status, count) exactly once
---@param placeable table
---@param format table
---@param maxPieces number
---@param onDone function
function GlobalMarketOsvCapacity.requestOnServer(placeable, format, maxPieces, onDone)
    local api = GlobalMarketOsvCapacity.getApi()
    if api == nil or placeable == nil or placeable.spec_wfObjectStorageVisuals == nil then
        onDone("notHandled", 0)
        return
    end

    local answered = false
    local function answer(result)
        if answered then
            return
        end
        answered = true
        local status = result ~= nil and result.status or "error"
        local count = (status == "ready" and result.additionalCount ~= nil) and math.floor(result.additionalCount) or 0
        onDone(status, count)
    end

    local limit = math.max(0, math.min(math.floor(maxPieces or 0), 10000))
    local result = api:requestCapacity(placeable, format, answer, limit)
    -- Queue limits answer without calling back; a pending job calls back later
    if result ~= nil and result.status ~= "pending" then
        answer(result)
    end
end

-- =========================================================================
-- DIALOG (client side)
-- =========================================================================

---Applies a piece limit and an optional hint to the dialog. Dialogs with their own info text
---handling implement dialog:applyOsvMaxPieces(maxPieces, hintKey); the default fits GlobalMarketDialog.
---@param dialog table GlobalMarketDialog or GlobalMarketContractDialog
---@param maxPieces number
---@param hintKey string|nil l10n key appended to the info text
function GlobalMarketOsvCapacity.applyToDialog(dialog, maxPieces, hintKey)
    if dialog.applyOsvMaxPieces ~= nil then
        dialog:applyOsvMaxPieces(math.max(0, math.floor(maxPieces or 0)), hintKey)
        return
    end
    dialog.currentMaxPieces = math.max(0, math.floor(maxPieces or 0))
    local infoText = string.format(g_i18n:getText("ui_gm_format_info"),
        dialog.osvFormatTitle or "", dialog.currentMaxPieces, dialog.currentCountFactor or 0)
    if hintKey ~= nil then
        infoText = infoText .. " | " .. g_i18n:getText(hintKey)
    end
    infoText = infoText .. (dialog.storageAgeSuffix or "")
    dialog.baseInfoText = infoText
    if dialog.dialogInfoTextElement ~= nil then
        dialog.dialogInfoTextElement:setText(infoText)
    end
    if dialog.updateStepButtonLabels ~= nil then
        dialog:updateStepButtonLabels()
    end
    if dialog.amountInput ~= nil then
        dialog.amountInput:setText("0")
    end
    if dialog.onAmountChanged ~= nil then
        dialog:onAmountChanged()
    end
end

---Starts the capacity request for the selected buy format of an OSV storage. Call after the
---dialog applied its normal format limit; shows "checking" until the answer arrives.
---@param dialog table GlobalMarketDialog
---@param placeable table selected object storage
---@param selectedFormat table entry of dialog.availableFormats
---@param fallbackMaxPieces number normal limit (free slots and market stock)
---@param marketMaxPieces number limit from market stock and per-transaction cap
---@return boolean handled false = OSV doesn't apply, the normal limit stays
function GlobalMarketOsvCapacity.requestForDialog(dialog, placeable, selectedFormat, fallbackMaxPieces, marketMaxPieces)
    if not GlobalMarketOsvCapacity.getIsOsvStorage(placeable) or selectedFormat == nil or selectedFormat.xml == nil then
        return false
    end
    local fillType = g_fillTypeManager:getFillTypeByName(dialog.fillTypeName)
    if fillType == nil then
        return false
    end

    GlobalMarketOsvCapacity.nextToken = GlobalMarketOsvCapacity.nextToken + 1
    local token = GlobalMarketOsvCapacity.nextToken
    GlobalMarketOsvCapacity.activeDialog = dialog
    dialog.osvRequestToken = token
    dialog.osvFallbackMaxPieces = fallbackMaxPieces
    dialog.osvMarketMaxPieces = marketMaxPieces
    dialog.osvFormatTitle = selectedFormat.title

    local isBale = selectedFormat.unitKey == "ui_gm_unit_bale"
    local farmId = g_currentMission:getFarmId()

    -- Nothing can be bought until OSV answered
    GlobalMarketOsvCapacity.applyToDialog(dialog, 0, "ui_gm_osv_calculating")

    if g_currentMission:getIsServer() then
        -- Singleplayer and MP host ask OSV directly (the answer may come right away)
        local format = GlobalMarketOsvCapacity.buildFormat(isBale, selectedFormat.xml, fillType.index,
            selectedFormat.capacity or 0, farmId)
        GlobalMarketOsvCapacity.requestOnServer(placeable, format, marketMaxPieces, function(status, count)
            GlobalMarketOsvCapacity.onDialogResult(token, status, count)
        end)
    elseif OsvCapacityEvent ~= nil and g_client ~= nil then
        g_client:getServerConnection():sendEvent(OsvCapacityEvent.newRequest(token, placeable, isBale,
            selectedFormat.xml, fillType.index, selectedFormat.capacity or 0, marketMaxPieces))
    else
        dialog.osvRequestToken = nil
        GlobalMarketOsvCapacity.applyToDialog(dialog, fallbackMaxPieces, nil)
    end
    return true
end

---Applies a capacity answer to the open buy dialog if it belongs to the latest request
---@param token number
---@param status string
---@param count number
function GlobalMarketOsvCapacity.onDialogResult(token, status, count)
    local dialog = GlobalMarketOsvCapacity.activeDialog
    if dialog == nil or dialog.osvRequestToken ~= token then
        return
    end
    dialog.osvRequestToken = nil

    if status == "ready" then
        GlobalMarketOsvCapacity.applyToDialog(dialog, math.min(count or 0, dialog.osvMarketMaxPieces or 0), nil)
    elseif status == "notHandled" then
        GlobalMarketOsvCapacity.applyToDialog(dialog, dialog.osvFallbackMaxPieces or 0, nil)
    else
        -- pending, busy, stale, error ...: never release a guessed amount
        GlobalMarketOsvCapacity.applyToDialog(dialog, 0, "ui_gm_osv_failed")
    end
end
