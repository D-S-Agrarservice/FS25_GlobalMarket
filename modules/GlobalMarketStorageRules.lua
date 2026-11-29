-- =========================================================================================
-- FS25_GlobalMarket - GlobalMarketStorageRules.lua
-- Trade rules for production storages and storages of other placeables (#49).
-- They follow what the game allows at the stations: goods can be loaded out only where a
-- loading station offers them, and delivered only where an unloading station accepts them.
-- Author: D-S-Agrarservice
-- =========================================================================================

---Returns the production point of a placeable: basegame productions and the sandbox
---productions of Pumps N' Hoses (e.g. the biogas fermenter)
---@param placeable table|nil
---@return table|nil productionPoint
function GlobalMarket.getPlaceableProductionPoint(placeable)
    if placeable == nil then
        return nil
    end
    if placeable.spec_productionPoint ~= nil and placeable.spec_productionPoint.productionPoint ~= nil then
        return placeable.spec_productionPoint.productionPoint
    end
    local sandboxSpec = placeable.spec_sandboxPlaceableProductionPoint
    if sandboxSpec ~= nil and sandboxSpec.productionPoint ~= nil then
        return sandboxSpec.productionPoint
    end
    return nil
end

---Production points: sell only their outputs, buy only their inputs
---@param entry table Bulk storage entry (ownerPlaceable, specType = "productionPoint")
---@param fillTypeIndex number
---@param isSelling boolean
---@return boolean allowed
function GlobalMarket:getIsProductionFillTypeAllowed(entry, fillTypeIndex, isSelling)
    local productionPoint = GlobalMarket.getPlaceableProductionPoint(entry.ownerPlaceable)
    if productionPoint == nil then
        return false
    end

    local fillTypeIds = isSelling and productionPoint.outputFillTypeIds or productionPoint.inputFillTypeIds
    if fillTypeIds == nil then
        return false
    end
    return fillTypeIds[fillTypeIndex] == true
end

---Storages of other placeables: selling needs a loading station, buying an unloading station
---that supports the fill type. Delivery-only storages (e.g. wildlife feeders) can't be sold from.
---@param storage table Storage object
---@param fillTypeIndex number
---@param isSelling boolean
---@return boolean allowed
function GlobalMarket:getIsStationFillTypeAllowed(storage, fillTypeIndex, isSelling)
    if storage == nil then
        return false
    end

    local stations = isSelling and storage.loadingStations or storage.unloadingStations
    if stations == nil then
        return false
    end

    for _, station in pairs(stations) do
        if station.getIsFillTypeSupported ~= nil and station:getIsFillTypeSupported(fillTypeIndex) then
            return true
        end
    end
    return false
end

---True if a bale or pallet format fits the size limits of an object storage
---(objectStorage#maxLength / #maxWidth / #maxHeight, the same check the game does when storing).
---Unknown sizes or storages without limits count as fitting.
---@param placeable table object storage placeable
---@param xmlFilename string bale or pallet XML
---@param isBale boolean
---@return boolean fits
function GlobalMarket.getIsObjectFormatFittingStorage(placeable, xmlFilename, isBale)
    local spec = placeable ~= nil and placeable.spec_objectStorage or nil
    if spec == nil or xmlFilename == nil then
        return true
    end
    local maxLength = spec.maxLength or math.huge
    local maxWidth = spec.maxWidth or math.huge
    local maxHeight = spec.maxHeight or math.huge
    if maxLength == math.huge and maxWidth == math.huge and maxHeight == math.huge then
        return true
    end

    local width, height, length
    if isBale then
        if g_baleManager == nil then
            return true
        end
        local isRound, bWidth, bHeight, bLength, bDiameter = g_baleManager:getBaleInfoByXMLFilename(xmlFilename)
        width = bWidth
        if isRound then
            height, length = bDiameter, bDiameter
        else
            height, length = bHeight, bLength
        end
    else
        local palletClass = PlaceableObjectStorage ~= nil and PlaceableObjectStorage.ABSTRACT_OBJECTS_BY_CLASS_NAME ~= nil
            and PlaceableObjectStorage.ABSTRACT_OBJECTS_BY_CLASS_NAME["Vehicle"] or nil
        local size = (palletClass ~= nil and palletClass.getSize ~= nil) and palletClass.getSize(xmlFilename) or nil
        if size == nil then
            return true
        end
        width, height, length = size.width, size.height, size.length
    end

    if width == nil or height == nil or length == nil or (width <= 0 and height <= 0 and length <= 0) then
        return true
    end
    return length <= maxLength and width <= maxWidth and height <= maxHeight
end
