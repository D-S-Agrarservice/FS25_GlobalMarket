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

---True if OSV decides the free space of this object storage. OSV adds its spec to every object
---storage, so the spec alone isn't enough: like OSV's API, only pure bale storages with dynamic
---capacity or bale area groups and pure pallet storages with dynamic capacity count. All others keep
---the normal capacity (the API would answer notHandled for them).
---@param placeable table|nil
---@return boolean
function GlobalMarketOsvCapacity.getIsOsvStorage(placeable)
    if placeable == nil or GlobalMarketOsvCapacity.getApi() == nil then
        return false
    end
    local wf = placeable.spec_wfObjectStorageVisuals
    local spec = placeable.spec_objectStorage
    if wf == nil or spec == nil then
        return false
    end
    local pureBales = spec.supportsBales == true and spec.supportsPallets == false
    local purePallets = spec.supportsPallets == true and spec.supportsBales == false
    if pureBales then
        return wf.dynamicCapacity == true or wf.baleAreaGroupsEnabled == true
    end
    if purePallets then
        return wf.palletDynamicCapacity == true
    end
    return false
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

-- The two OSV calls run once per player action (dialog, purchase), not per frame. They are
-- protected so an error inside OSV can't break the dialog or the purchase; the message is logged
-- and the call counts as status "error" (0 pieces, nothing bought).

---Logs an error thrown by the OSV API and returns the reason code
---@param functionName string
---@param message any
---@return string reason
function GlobalMarketOsvCapacity.logApiError(functionName, message)
    local text = tostring(message)
    if GlobalMarket ~= nil and GlobalMarket.debugManager ~= nil then
        GlobalMarket.debugManager:warning("OSV capacity API %s failed: %s", functionName, text)
    else
        Logging.warning("[FS25_GlobalMarket] OSV capacity API %s failed: %s", functionName, text)
    end
    return "API_ERROR: " .. text
end

---Fresh check right before a purchase. Returns the number of objects that may be created,
---or nil if OSV doesn't handle this storage (then the caller keeps its own capacity logic).
---@param placeable table
---@param format table
---@param requestedCount number
---@return number|nil allowedCount
---@return string status
---@return string reason OSV reason code
function GlobalMarketOsvCapacity.validatePurchase(placeable, format, requestedCount)
    local api = GlobalMarketOsvCapacity.getApi()
    if api == nil or placeable == nil or placeable.spec_wfObjectStorageVisuals == nil then
        return nil, "notHandled", "NO_OSV_STORAGE"
    end
    local count = math.max(0, math.min(math.floor(requestedCount or 0), 10000))
    local ok, result = pcall(api.validateCapacity, api, placeable, format, count)
    if not ok then
        return 0, "error", GlobalMarketOsvCapacity.logApiError("validateCapacity", result)
    end
    local reason = result ~= nil and tostring(result.reason or "") or ""
    if result == nil or result.status == "notHandled" then
        return nil, "notHandled", reason
    end
    if result.status ~= "ready" then
        return 0, tostring(result.status), reason
    end
    return math.max(0, math.min(count, math.floor(result.additionalCount or 0))), "ready", reason
end

---Runs an async capacity request on the server and calls onDone(status, count) exactly once
---@param placeable table
---@param format table
---@param maxPieces number
---@param onDone function
function GlobalMarketOsvCapacity.requestOnServer(placeable, format, maxPieces, onDone)
    local api = GlobalMarketOsvCapacity.getApi()
    if api == nil or placeable == nil or placeable.spec_wfObjectStorageVisuals == nil then
        onDone("notHandled", 0, "NO_OSV_STORAGE")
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
        local reason = result ~= nil and result.reason ~= nil and tostring(result.reason) or ""
        onDone(status, count, reason)
    end

    local limit = math.max(0, math.min(math.floor(maxPieces or 0), 10000))
    local ok, result = pcall(api.requestCapacity, api, placeable, format, answer, limit)
    if not ok then
        answer({ status = "error", reason = GlobalMarketOsvCapacity.logApiError("requestCapacity", result) })
        return
    end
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

    GlobalMarketOsvCapacity.activeDialog = dialog
    dialog.osvFallbackMaxPieces = fallbackMaxPieces
    dialog.osvMarketMaxPieces = marketMaxPieces
    dialog.osvFormatTitle = selectedFormat.title
    dialog.osvRequest = {
        placeable = placeable,
        isBale = selectedFormat.unitKey == "ui_gm_unit_bale",
        xmlFilename = selectedFormat.xml,
        fillTypeIndex = fillType.index,
        litersPerObject = selectedFormat.capacity or 0,
        retries = 0
    }
    dialog.osvRetryAtMs = nil

    -- Nothing can be bought until OSV answered
    GlobalMarketOsvCapacity.applyToDialog(dialog, 0, "ui_gm_osv_calculating")
    GlobalMarketOsvCapacity.sendDialogRequest(dialog)
    return true
end

---Sends (or resends) the stored request of a dialog with a new token
---@param dialog table
function GlobalMarketOsvCapacity.sendDialogRequest(dialog)
    local request = dialog.osvRequest
    if request == nil then
        return
    end
    GlobalMarketOsvCapacity.nextToken = GlobalMarketOsvCapacity.nextToken + 1
    local token = GlobalMarketOsvCapacity.nextToken
    dialog.osvRequestToken = token
    dialog.osvRequestSentMs = g_time or 0

    if g_currentMission:getIsServer() then
        -- Singleplayer and MP host ask OSV directly (the answer may come right away)
        local format = GlobalMarketOsvCapacity.buildFormat(request.isBale, request.xmlFilename,
            request.fillTypeIndex, request.litersPerObject, g_currentMission:getFarmId())
        GlobalMarketOsvCapacity.requestOnServer(request.placeable, format, dialog.osvMarketMaxPieces,
            function(status, count, reason)
                GlobalMarketOsvCapacity.onDialogResult(token, status, count, reason)
            end)
    elseif OsvCapacityEvent ~= nil and g_client ~= nil then
        g_client:getServerConnection():sendEvent(OsvCapacityEvent.newRequest(token, request.placeable, request.isBale,
            request.xmlFilename, request.fillTypeIndex, request.litersPerObject, dialog.osvMarketMaxPieces))
    else
        GlobalMarketOsvCapacity.cancelForDialog(dialog)
        GlobalMarketOsvCapacity.applyToDialog(dialog, dialog.osvFallbackMaxPieces or 0, nil)
    end
end

---Drops a running request and a planned retry (storage or format changed)
---@param dialog table
function GlobalMarketOsvCapacity.cancelForDialog(dialog)
    if dialog == nil then
        return
    end
    dialog.osvRequestToken = nil
    dialog.osvRetryAtMs = nil
    dialog.osvRequest = nil
end

-- Answers OSV asks to repeat later; retried a few times before the dialog shows the failure
GlobalMarketOsvCapacity.RETRY_STATUS = { pending = true, busy = true, stale = true, notReady = true }
GlobalMarketOsvCapacity.MAX_RETRIES = 4
GlobalMarketOsvCapacity.RETRY_DELAY_MS = 750
-- No answer from the server within this time (e.g. it failed): the dialog shows the failure
GlobalMarketOsvCapacity.ANSWER_TIMEOUT_MS = 8000

---Applies a capacity answer to the open buy dialog if it belongs to the latest request
---@param token number
---@param status string
---@param count number
---@param reason string|nil OSV reason code
function GlobalMarketOsvCapacity.onDialogResult(token, status, count, reason)
    local dialog = GlobalMarketOsvCapacity.activeDialog
    if dialog == nil or dialog.osvRequestToken ~= token then
        return
    end
    dialog.osvRequestToken = nil

    local request = dialog.osvRequest
    if GlobalMarket.debugManager ~= nil then
        GlobalMarket.debugManager:debug("OSV capacity (dialog): status %s, reason %s, %d fit, storage '%s', format '%s', retry %d",
            tostring(status), tostring(reason or ""), count or 0,
            (request ~= nil and request.placeable ~= nil and request.placeable.getName ~= nil) and request.placeable:getName() or "?",
            tostring(request ~= nil and request.xmlFilename or "?"), request ~= nil and request.retries or 0)
    end

    if status == "ready" then
        GlobalMarketOsvCapacity.applyToDialog(dialog, math.min(count or 0, dialog.osvMarketMaxPieces or 0), nil)
    elseif status == "notHandled" then
        GlobalMarketOsvCapacity.applyToDialog(dialog, dialog.osvFallbackMaxPieces or 0, nil)
    elseif GlobalMarketOsvCapacity.RETRY_STATUS[status] and request ~= nil
        and request.retries < GlobalMarketOsvCapacity.MAX_RETRIES then
        -- Storage still changing (e.g. right after a purchase): ask again shortly, keep "checking"
        request.retries = request.retries + 1
        dialog.osvRetryAtMs = (g_time or 0) + GlobalMarketOsvCapacity.RETRY_DELAY_MS
    else
        -- error, invalid, retries used up ...: never release a guessed amount
        GlobalMarketOsvCapacity.applyToDialog(dialog, 0, "ui_gm_osv_failed")
    end
end

---Sends planned retries. Call every frame (client and server).
function GlobalMarketOsvCapacity.update()
    local dialog = GlobalMarketOsvCapacity.activeDialog
    if dialog == nil then
        return
    end
    -- A request without answer ends as failure instead of "checking" forever
    if dialog.osvRequestToken ~= nil and dialog.osvRequestSentMs ~= nil
        and (g_time or 0) - dialog.osvRequestSentMs > GlobalMarketOsvCapacity.ANSWER_TIMEOUT_MS then
        GlobalMarketOsvCapacity.onDialogResult(dialog.osvRequestToken, "error", 0, "NO_ANSWER_FROM_SERVER")
        return
    end
    if dialog.osvRetryAtMs == nil or (g_time or 0) < dialog.osvRetryAtMs then
        return
    end
    dialog.osvRetryAtMs = nil
    if dialog.isOpen == false then
        GlobalMarketOsvCapacity.cancelForDialog(dialog)
        return
    end
    GlobalMarketOsvCapacity.sendDialogRequest(dialog)
end
