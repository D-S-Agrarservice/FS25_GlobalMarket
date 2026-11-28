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
