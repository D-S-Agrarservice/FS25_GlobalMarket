-- =========================================================================================
-- FS25_GlobalMarket - GlobalMarketSiloSync.lua
-- Rate-limited sync of the per-farm GM terminal levels (#51).
-- While tipping, setFillLevel runs nearly every frame. Changes are collected per storage,
-- farm and fill type and sent at most every MIN_INTERVAL_MS; the last level is always sent.
-- Server only.
-- Author: D-S-Agrarservice
-- =========================================================================================

GlobalMarketSiloSync = {}
GlobalMarketSiloSync.MIN_INTERVAL_MS = 250

-- storage -> true, storages with unsent changes
GlobalMarketSiloSync.pendingStorages = {}

---Clears pending changes (new mission)
function GlobalMarketSiloSync.reset()
    GlobalMarketSiloSync.pendingStorages = {}
end

---Sends the collected changes of one storage
---@param storage table
---@param now number g_time in ms
function GlobalMarketSiloSync.flush(storage, now)
    local pending = storage.gmSyncPending
    storage.gmSyncPending = nil
    storage.gmSyncTimer = now
    GlobalMarketSiloSync.pendingStorages[storage] = nil

    if pending == nil or g_server == nil or SyncGmSiloEvent == nil then
        return
    end
    local placeable = storage.owningPlaceable
    if placeable ~= nil and (placeable.isDeleted or placeable.isDeleting) then
        return
    end

    for farmId, fillTypes in pairs(pending) do
        local levels = (storage.gmFarmFillLevels ~= nil and storage.gmFarmFillLevels[farmId]) or {}
        for fillType, _ in pairs(fillTypes) do
            g_server:broadcastEvent(SyncGmSiloEvent.new(storage, farmId, fillType, levels[fillType] or 0))
        end
    end

    -- The host broadcasts to clients but doesn't receive the event back
    if g_dedicatedServer == nil and GlobalMarket.updateUi ~= nil then
        GlobalMarket.updateUi()
    end
end

---Records a changed farm level and sends right away if the storage hasn't sent recently
---@param storage table GM terminal storage
---@param farmId number
---@param fillType number
function GlobalMarketSiloSync.markDirty(storage, farmId, fillType)
    if storage == nil or farmId == nil or fillType == nil then
        return
    end
    storage.gmSyncPending = storage.gmSyncPending or {}
    storage.gmSyncPending[farmId] = storage.gmSyncPending[farmId] or {}
    storage.gmSyncPending[farmId][fillType] = true
    GlobalMarketSiloSync.pendingStorages[storage] = true

    local now = g_time or 0
    if storage.gmSyncTimer == nil or now - storage.gmSyncTimer >= GlobalMarketSiloSync.MIN_INTERVAL_MS then
        GlobalMarketSiloSync.flush(storage, now)
    end
end

---Sends the remaining changes once their storage's interval has passed. Call every frame on the server.
function GlobalMarketSiloSync.update()
    if next(GlobalMarketSiloSync.pendingStorages) == nil then
        return
    end
    local now = g_time or 0
    for storage, _ in pairs(GlobalMarketSiloSync.pendingStorages) do
        if now - (storage.gmSyncTimer or 0) >= GlobalMarketSiloSync.MIN_INTERVAL_MS then
            GlobalMarketSiloSync.flush(storage, now)
        end
    end
end
