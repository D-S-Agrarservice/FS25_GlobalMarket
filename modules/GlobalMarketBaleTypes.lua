-- =========================================================================================
-- FS25_GlobalMarket - GlobalMarketBaleTypes.lua
-- Fill types a bale format supports (#50).
-- The game's bale list (g_baleManager.bales) only holds the fill types from the bale XML.
-- Mods can add more through Bale.loadFillTypesFromXML (e.g. a fermentation output of their own),
-- which only applies to bales loaded in the world. This module merges both, so such fill types
-- show up as bale formats when buying.
-- Author: D-S-Agrarservice
-- =========================================================================================

GlobalMarketBaleTypes = {}

-- xmlFilename -> list of { fillTypeIndex, capacity }
GlobalMarketBaleTypes.cache = {}

---Clears the cache (fill type indices are per mission)
function GlobalMarketBaleTypes.resetCache()
    GlobalMarketBaleTypes.cache = {}
end

---Reads the fill types the game's bale loader produces for a bale XML (including mod additions)
---@param bale table Entry of g_baleManager.bales
---@return table list of fill type infos, empty if the XML can't be read
function GlobalMarketBaleTypes.loadLoaderFillTypes(bale)
    local loaded = {}
    if bale.xmlFilename == nil or Bale == nil or Bale.loadFillTypesFromXML == nil
        or BaleManager == nil or BaleManager.baleXMLSchema == nil then
        return loaded
    end

    local xmlFile = XMLFile.load("GMBaleFillTypes", bale.xmlFilename, BaleManager.baleXMLSchema)
    if xmlFile == nil then
        return loaded
    end
    Bale.loadFillTypesFromXML(loaded, xmlFile, bale.baseDirectory)
    xmlFile:delete()
    return loaded
end

---Returns all fill types of a bale format: the bale list entries plus those added by the bale loader
---@param bale table Entry of g_baleManager.bales
---@return table list of { fillTypeIndex = number, capacity = number }
function GlobalMarketBaleTypes.getFillTypes(bale)
    if bale == nil then
        return {}
    end
    local key = bale.xmlFilename or tostring(bale)
    local cached = GlobalMarketBaleTypes.cache[key]
    if cached ~= nil then
        return cached
    end

    local result = {}
    local seen = {}
    for _, ftData in ipairs(bale.fillTypes or {}) do
        table.insert(result, { fillTypeIndex = ftData.fillTypeIndex, capacity = ftData.capacity })
        seen[ftData.fillTypeIndex] = true
    end

    for _, info in ipairs(GlobalMarketBaleTypes.loadLoaderFillTypes(bale)) do
        if info.fillTypeIndex ~= nil and not seen[info.fillTypeIndex] then
            table.insert(result, { fillTypeIndex = info.fillTypeIndex, capacity = info.capacity })
            seen[info.fillTypeIndex] = true
        end
    end

    GlobalMarketBaleTypes.cache[key] = result
    return result
end
