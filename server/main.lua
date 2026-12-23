-- d8-minimap server controller: broadcasts nearby player positions for teammate/player blips.

-- GetPlayer's position; nil before the player has spawned (entityId -1, position all zero), so nobody shows up at
-- the middle of the map while loading in. (Servers have no GetEntityCoords: the position comes from GetPlayer only.)
local function getPlayerPos(source)
    local p = GetPlayer(source)
    if not p or type(p.position) ~= 'table' or (tonumber(p.entityId) or -1) < 0 then return nil end
    local pos = p.position
    if (pos.x or 0) == 0 and (pos.y or 0) == 0 and (pos.z or 0) == 0 then return nil end
    return pos
end

local function buildNearbyList(targetSrc, allPositions, maxRadius)
    local me = allPositions[targetSrc]
    if not me then return {} end
    local r2 = maxRadius * maxRadius
    local out = {}
    for src, info in pairs(allPositions) do
        if src ~= targetSrc then
            local dx = info.x - me.x
            local dz = info.z - me.z
            if (dx * dx + dz * dz) <= r2 then
                out[#out + 1] = {
                    id = src,
                    name = info.name,
                    x = math.floor(info.x + 0.5),
                    z = math.floor(info.z + 0.5),
                }
            end
        end
    end
    return out
end

-- What each player was sent last (see the broadcast below), and whether a new list is the same.
local lastSent = {}
local function sameList(a, b)
    if type(a) ~= 'table' or type(b) ~= 'table' or #a ~= #b then return false end
    for i = 1, #a do
        local x, y = a[i], b[i]
        if x.id ~= y.id or x.x ~= y.x or x.z ~= y.z or x.name ~= y.name then return false end
    end
    return true
end

-- Allow clients to request an immediate nearby-player refresh (net-guarded).
RegisterNetEvent('d8-minimap:requestPlayers', {
    rate = 2,
    burst = 4,
    maxBytes = 64,
    args = {},
}, function()
    local source = source
    if Config and Config.ShowNearbyPlayers == false then return end
    local maxRadius = (Config and Config.PlayerSyncRadius) or 180.0
    local allPos = {}
    for _, src in ipairs(GetPlayers()) do
        local pos = getPlayerPos(src)
        if pos then
            allPos[src] = {
                x = pos.x or 0,
                z = pos.z or 0,
                name = GetPlayerName(src) or ('Player ' .. tostring(src)),
            }
        end
    end
    local list = buildNearbyList(source, allPos, maxRadius)
    lastSent[source] = list
    TriggerClientEvent('d8-minimap:players', source, list)
end)

-- Periodic lightweight player position broadcast.
CreateThread(function()
    while true do
        local interval = math.max(500, (Config and Config.PlayerSyncIntervalMs) or 1500)
        Wait(interval)
        if not Config or Config.ShowNearbyPlayers ~= false then
            local players = GetPlayers()
            if #players > 1 then
                local maxRadius = (Config and Config.PlayerSyncRadius) or 180.0
                local allPos = {}
                for _, src in ipairs(players) do
                    local pos = getPlayerPos(src)
                    if pos then
                        allPos[src] = {
                            x = pos.x or 0,
                            z = pos.z or 0,
                            name = GetPlayerName(src) or ('Player ' .. tostring(src)),
                        }
                    end
                end
                for _, src in ipairs(players) do
                    if allPos[src] then
                        -- Only a list that changed goes out: nobody near (or the same people standing still) costs nothing.
                        local list = buildNearbyList(src, allPos, maxRadius)
                        if not sameList(list, lastSent[src]) then
                            lastSent[src] = list
                            TriggerClientEvent('d8-minimap:players', src, list)
                        end
                    end
                end
            end
        end
    end
end)

AddEventHandler('playerDropped', function()
    lastSent[source] = nil
end)
