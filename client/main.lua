-- d8-minimap client controller: samples player position/heading, GetRadarVoxels footprint,
-- Day8 blips, custom waypoints, zoom/settings, and pushes frames to the Minimal Dark Canvas HUD.

local warnedMissingRadar = false
local settingsOpen = false
local nearbyPlayers = {}
local waypoints = {} -- { { id, x, z, label }, ... }
local nextWaypointId = 1

local ZOOMS = { 0.75, 1.0, 1.35, 1.8 }
local zoomIdx = 2

local prefs = {
    visible = not (Config and Config.VisibleByDefault == false),
    shape = (Config and Config.DefaultShape) or 'square',
    position = (Config and Config.DefaultPosition) or 'top-left',
    rotate = not (Config and Config.DefaultRotate == false),
    size = (Config and Config.DefaultSize) or 196,
    showCompass = true,
    showCoords = true,
    showBlips = true,
    showPlayers = true,
}

-- ---------------------------------------------------------------------------------------------------------------
-- Memory: what this player chose, kept on their own PC with Day8Core's client storage (SetResourceKvp in client
-- scripts, Day8Core 0.7.217 and newer). On an older Day8Core nothing is kept and the defaults apply, as before. A kept
-- value that is broken or from an older version never breaks anything: check() cleans it, or the default is used.
-- save() writes only when the value differs from what was kept, so it can be called on every change.
-- The same block is in d8-map, d8-minimap, d8-radar and d8-radio.
-- ---------------------------------------------------------------------------------------------------------------
local Memory = {}
do
    local set, get = rawget(_G, 'SetResourceKvp'), rawget(_G, 'GetResourceKvp')
    Memory.available = type(set) == 'function' and type(get) == 'function'
    local kept = {}
    local function encode(v, depth)
        depth = depth or 0
        if type(v) == 'table' and depth < 8 then
            local keys = {}
            for k in pairs(v) do keys[#keys + 1] = k end
            table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
            local parts = {}
            for _, k in ipairs(keys) do parts[#parts + 1] = tostring(k) .. '=' .. encode(v[k], depth + 1) end
            return '{' .. table.concat(parts, ',') .. '}'
        end
        return type(v) .. ':' .. tostring(v)
    end
    -- The kept value of key, cleaned by check(value) (returns the value to use, or nil), else fallback.
    -- place: nil for every server, 'server' for the server the player is on now.
    function Memory.load(key, check, fallback, place)
        local value = fallback
        if Memory.available then
            local ok, v = pcall(get, key, place)
            if ok and v ~= nil then
                local fine, clean = pcall(check, v)
                if fine and clean ~= nil then value = clean end
            end
        end
        kept[(place or '') .. '|' .. key] = encode(value)
        return value
    end
    -- Keeps value under key when it changed. True when it was written.
    function Memory.save(key, value, place)
        if not Memory.available then return false end
        local id, enc = (place or '') .. '|' .. key, encode(value)
        if kept[id] == enc then return false end
        kept[id] = enc
        return (pcall(set, key, value, place))
    end
end

-- A prefs table from the page or from memory: only known fields with sensible values change target.
local function applyPrefs(target, data)
    if type(data) ~= 'table' then return target end
    if data.visible ~= nil then target.visible = data.visible == true end
    if data.shape == 'square' or data.shape == 'round' then target.shape = data.shape end
    if data.position == 'top-left' or data.position == 'top-right' or data.position == 'bottom-left' or data.position == 'bottom-right' then
        target.position = data.position
    end
    if data.rotate ~= nil then target.rotate = data.rotate == true end
    if tonumber(data.size) then target.size = math.max(150, math.min(280, math.floor(tonumber(data.size)))) end
    if data.showCompass ~= nil then target.showCompass = data.showCompass == true end
    if data.showCoords ~= nil then target.showCoords = data.showCoords == true end
    if data.showBlips ~= nil then target.showBlips = data.showBlips == true end
    if data.showPlayers ~= nil then target.showPlayers = data.showPlayers == true end
    return target
end

-- The player's own minimap: its look (every server), its zoom (every server) and their waypoints (this server).
local function copyPrefs(src) local t = {} for k, v in pairs(src) do t[k] = v end return t end
prefs = Memory.load('prefs', function(v) if type(v) == 'table' then return applyPrefs(copyPrefs(prefs), v) end end, prefs)
zoomIdx = Memory.load('zoom', function(v) v = tonumber(v) if v and ZOOMS[math.floor(v)] then return math.floor(v) end end, zoomIdx)
waypoints = Memory.load('waypoints', function(v)
    if type(v) ~= 'table' then return nil end
    local list = {}
    for _, w in ipairs(v) do
        if type(w) == 'table' and tonumber(w.x) and tonumber(w.z) and #list < 50 then
            list[#list + 1] = { id = #list + 1, x = math.floor(tonumber(w.x)), z = math.floor(tonumber(w.z)),
                label = type(w.label) == 'string' and w.label:sub(1, 24) or ('WP ' .. tostring(#list + 1)) }
        end
    end
    return list
end, waypoints, 'server')
nextWaypointId = #waypoints + 1

-- What the player chose themselves. Only this is kept: what another resource does through an export (hide the minimap
-- for a cutscene, add or clear waypoints for a tour) counts for this session only and never overwrites the player's own.
local own = { prefs = copyPrefs(prefs), waypoints = {} }
for _, w in ipairs(waypoints) do own.waypoints[#own.waypoints + 1] = w end

-- The player changed prefs (keys, the settings page, /minimap): what now differs from what is shown is their choice.
local function playerChanged(data)
    local wanted = applyPrefs(copyPrefs(prefs), data)
    for k, v in pairs(wanted) do
        if v ~= prefs[k] then prefs[k] = v; own.prefs[k] = v end
    end
end

local function remember()
    Memory.save('prefs', own.prefs)
    Memory.save('zoom', zoomIdx)
    Memory.save('waypoints', own.waypoints, 'server')
end

local function safeGetVoxels(radius)
    local fn = rawget(_G, 'GetRadarVoxels')
    if type(fn) ~= 'function' then
        if not warnedMissingRadar then
            warnedMissingRadar = true
            print('[d8-minimap] Warning: GetRadarVoxels native not found. Terrain footprint requires Day8Core 0.7.156+.')
        end
        return nil
    end
    local ok, data = pcall(fn, radius, 1)
    if ok and type(data) == 'table' then
        return data
    end
    return nil
end

-- The server's blips this player sees (AddBlip on the server), from Day8Core's GetMapBlips: { id, label, icon, x, y,
-- z, color = { r, g, b } }. Read at most once a second; the map draws every tick.
local blipCache, blipCacheAt = {}, nil
local function safeGetBlips()
    local now = GetGameTimer()
    if blipCacheAt and now - blipCacheAt < 1000 then return blipCache end
    blipCacheAt = now
    local fn = rawget(_G, 'GetMapBlips')
    blipCache = {}
    if type(fn) ~= 'function' then return blipCache end
    local ok, blips = pcall(fn)
    if ok and type(blips) == 'table' then
        blipCache = blips
    end
    return blipCache
end

-- Goes up with every change of the settings, the zoom or the waypoints: the loop below sees by it that there is something to do.
local settingsCount = 0

local function pushSettings()
    settingsCount = settingsCount + 1
    remember()
    SendNUIMessage({
        type = 'minimapSettings',
        prefs = prefs,
        zoom = ZOOMS[zoomIdx],
        waypoints = waypoints,
    })
end

local function setSettingsDrawer(open)
    settingsOpen = open == true
    SetNuiFocus(settingsOpen, settingsOpen)
    SendNUIMessage({
        type = 'setDrawerOpen',
        open = settingsOpen,
        prefs = prefs,
        zoom = ZOOMS[zoomIdx],
        waypoints = waypoints,
    })
end

-- A restart while the settings drawer is open must not leave the cursor stuck on screen.
AddEventHandler('onClientResourceStop', function(name)
    if name == GetCurrentResourceName() and settingsOpen then
        settingsOpen = false
        SetNuiFocus(false, false)
    end
end)

-- byScript: added through the export, shown this session but not kept.
local function addWaypoint(x, z, label, byScript)
    nextWaypointId = nextWaypointId + 1
    local wp = {
        id = nextWaypointId,
        x = math.floor(tonumber(x) or 0),
        z = math.floor(tonumber(z) or 0),
        label = (type(label) == 'string' and label ~= '') and label:sub(1, 24) or ('WP ' .. tostring(#waypoints + 1)),
    }
    waypoints[#waypoints + 1] = wp
    if not byScript then own.waypoints[#own.waypoints + 1] = wp end
    pushSettings()
end

-- The player clears their waypoints: the ones shown and the kept ones.
local function playerClearWaypoints()
    waypoints = {}
    own.waypoints = {}
    pushSettings()
end

-- NUI Callbacks
RegisterNUICallback('closeDrawer', function(_, cb)
    setSettingsDrawer(false)
    cb({ ok = true })
end)

RegisterNUICallback('updatePrefs', function(data, cb)
    playerChanged(data)
    pushSettings()
    cb({ ok = true })
end)

RegisterNUICallback('addWaypointHere', function(data, cb)
    local ped = PlayerPedId()
    local c = ped and GetEntityCoords(ped)
    if c then
        addWaypoint(c.x, c.z, data and data.label)
    end
    cb({ ok = true })
end)

RegisterNUICallback('addWaypointCoord', function(data, cb)
    if type(data) == 'table' and tonumber(data.x) and tonumber(data.z) then
        addWaypoint(tonumber(data.x), tonumber(data.z), data.label)
    end
    cb({ ok = true })
end)

RegisterNUICallback('removeWaypoint', function(data, cb)
    local id = data and tonumber(data.id)
    if id then
        for _, list in ipairs({ waypoints, own.waypoints }) do
            for i = #list, 1, -1 do
                if list[i].id == id then
                    table.remove(list, i)
                end
            end
        end
        pushSettings()
    end
    cb({ ok = true })
end)

RegisterNUICallback('clearWaypoints', function(_, cb)
    playerClearWaypoints()
    cb({ ok = true })
end)

-- Commands & Keybinds
RegisterCommand('minimap', function(_, args)
    local sub = args and args[1] and args[1]:lower()
    if sub == 'toggle' then
        playerChanged({ visible = not prefs.visible })
        pushSettings()
        return
    end
    setSettingsDrawer(not settingsOpen)
end, false)

RegisterCommand('waypoint', function(_, args)
    local ped = PlayerPedId()
    local c = ped and GetEntityCoords(ped)
    if args and args[1] == 'clear' then
        playerClearWaypoints()
        return
    end
    local wx = args and tonumber(args[1])
    local wz = args and tonumber(args[2])
    if wx and wz then
        addWaypoint(wx, wz, args[3] or 'Waypoint')
    elseif c then
        addWaypoint(c.x, c.z, (args and args[1]) or 'Pin')
    end
end, false)

RegisterCommand('+d8_minimap_toggle', function()
    if IsNuiFocused() then return end
    playerChanged({ visible = not prefs.visible })
    pushSettings()
end, false)

RegisterCommand('+d8_minimap_zoomin', function()
    if IsNuiFocused() then return end
    zoomIdx = math.min(#ZOOMS, zoomIdx + 1)
    pushSettings()
end, false)

RegisterCommand('+d8_minimap_zoomout', function()
    if IsNuiFocused() then return end
    zoomIdx = math.max(1, zoomIdx - 1)
    pushSettings()
end, false)

RegisterKeyMapping('+d8_minimap_toggle', 'Toggle minimap visibility', 'keyboard', (Config and Config.ToggleKey) or 'N')
RegisterKeyMapping('+d8_minimap_zoomin', 'Minimap zoom in', 'keyboard', (Config and Config.ZoomInKey) or 'EQUALS')
RegisterKeyMapping('+d8_minimap_zoomout', 'Minimap zoom out', 'keyboard', (Config and Config.ZoomOutKey) or 'MINUS')

-- Main HUD sampling loop. The page keeps what it was sent last, so a tick carries only what changed: nothing at all
-- while the player stands still, the terrain grid only when it is different, the blips, players and waypoints only
-- when they changed. Every 10 s everything is sent again, in case the page was reloaded.
local function sameVoxels(a, b)
    if type(a) ~= 'table' or type(b) ~= 'table' then return false end
    if a.cx ~= b.cx or a.cy ~= b.cy or a.cz ~= b.cz or a.size ~= b.size then return false end
    local la, lb = a.levels or {}, b.levels or {}
    if #la ~= #lb then return false end
    for l = 1, #la do
        local ga, gb = la[l], lb[l]
        if type(ga) ~= 'table' or type(gb) ~= 'table' or #ga ~= #gb then return false end
        for i = 1, #ga do if ga[i] ~= gb[i] then return false end end
    end
    local ea, eb = a.entities or {}, b.entities or {}
    if #ea ~= #eb then return false end
    for i = 1, #ea do
        local x, y = ea[i], eb[i]
        if type(x) ~= 'table' or type(y) ~= 'table' or x.id ~= y.id or x.type ~= y.type
            or math.floor((x.x or 0) * 2) ~= math.floor((y.x or 0) * 2) or math.floor((x.z or 0) * 2) ~= math.floor((y.z or 0) * 2)
            or math.floor((x.yaw or 0) / 5) ~= math.floor((y.yaw or 0) / 5) then return false end
    end
    return true
end

-- A short text that changes when a list of blips, players or waypoints changes (what the page draws of them).
local function signature(list)
    if type(list) ~= 'table' then return '' end
    local parts = {}
    for i, e in ipairs(list) do
        if type(e) == 'table' then
            local c = type(e.color) == 'table' and table.concat({ tostring(e.color[1]), tostring(e.color[2]), tostring(e.color[3]) }, ',') or ''
            parts[i] = table.concat({ tostring(e.id), tostring(e.label or e.name), tostring(e.icon), c,
                ('%.1f'):format(tonumber(e.x) or 0), ('%.1f'):format(tonumber(e.z) or 0) }, '|')
        else
            parts[i] = tostring(e)
        end
    end
    return table.concat(parts, ';')
end

-- What changed around the player since the last look (Day8Core 0.7.232): the table for the page, or nil when there is
-- nothing new. whole: everything, for a page that has nothing yet. Without this native the whole area is read and
-- compared on every look (GetRadarVoxels), as before.
local radarChanges = rawget(_G, 'GetRadarChanges')
if type(radarChanges) ~= 'function' then radarChanges = nil end
local wantWhole, changesSent = true, 0   -- changesSent goes along with every tick: the page sees that it missed one

local function lookAround(radius, levels, whole)
    whole = whole or wantWhole
    local ok, d = pcall(radarChanges, radius, levels, whole)
    if not ok or type(d) ~= 'table' then
        if whole then wantWhole = true end
        return nil
    end
    if d.full then wantWhole = false end
    return d
end

-- What of the changes the page has to know. The minimap draws no entities, so one that moved is no news.
local shown = {}
local function news(d)
    if not d then return nil end
    if not d.full and not d.changes and d.cx == shown.cx and d.cy == shown.cy and d.cz == shown.cz then return nil end
    shown.cx, shown.cy, shown.cz = d.cx, d.cy, d.cz
    d.entities = nil
    changesSent = changesSent + 1
    return d
end

local lastTick = nil   -- what the page was sent last: x, y, z, heading, zoom, voxels, blips/players/waypoints signatures
local VOXEL_REFRESH_MS, KEYFRAME_MS = 2000, 10000

-- The page is there (it may open later than this script starts): the settings now, everything else with the next tick.
RegisterNUICallback('ready', function(_, cb)
    cb({ ok = true })
    pushSettings()
    lastTick = nil
end)

-- The page missed a message.
RegisterNUICallback('blocks', function(_, cb)
    cb({ ok = true })
    wantWhole = true
end)

RegisterNetEvent('d8-minimap:players', function(list)
    if type(list) == 'table' then
        nearbyPlayers = list
    end
end)

-- Where the player is: x, y, z, heading, or false while the page has them there already, or nil without a player. With
-- GetPlayerPlace that is one answer and nothing to compare; an older Day8 has only the two natives.
local place = rawget(_G, 'GetPlayerPlace')
-- Day8 gives the page the place itself (SetNuiPlace). The script then looks only half as often, for new blocks, blips,
-- players and waypoints, and needs the place only to know when the player is in another block.
local feed = place and radarChanges and rawget(_G, 'SetNuiPlace') or nil
local function whereNow(last)
    if place then return place(0.05, feed and 360 or 0.5, last == nil) end
    local ped = PlayerPedId()
    local pos = ped and GetEntityCoords(ped)
    if not pos then return nil end
    local x, y, z, heading = pos.x or 0, pos.y or 0, pos.z or 0, GetEntityHeading(ped) or 0
    if last and math.abs(x - last.x) < 0.05 and math.abs(z - last.z) < 0.05 and math.abs(y - last.y) < 0.2
        and math.abs(((heading - last.heading + 540) % 360) - 180) < 0.5 then return false end
    return x, y, z, heading
end

-- Standing still is what a player does most: a look looks first and makes a message only when there is something to tell.
-- Every list has its own sign that it may have changed: the blips are due once a second, the players come as a new table,
-- the waypoints and the zoom count in settingsCount.
CreateThread(function()
    Wait(800)
    pushSettings()
    TriggerServerEvent('d8-minimap:requestPlayers')

    local voxelRadius = (Config and Config.VoxelRadius) or 22
    local interval = math.max(100, (Config and Config.RefreshIntervalMs) or 200)
    local odd = false
    local pause = feed and interval * 2 or interval
    local voxelAt, stepped = 0, true   -- stepped: in another block than the terrain was read for
    local cellX, cellY, cellZ = nil, nil, nil
    local waySig, wayCount = '', -1
    local none = {}

    while true do
        Wait(pause)

        if not prefs.visible then
            if feed and lastTick then feed(false) end
            lastTick = nil   -- shown again: send everything
        else
            local last = lastTick
            local x, y, z, heading = whereNow(last)
            if x ~= nil then
                local moved = x ~= false
                if moved then
                    local cx, cy, cz = math.floor(x), math.floor(y), math.floor(z)
                    if cx ~= cellX or cy ~= cellY or cz ~= cellZ then cellX, cellY, cellZ, stepped = cx, cy, cz, true end
                else
                    x, y, z, heading = last.x, last.y, last.z, last.heading
                end
                local now = GetGameTimer()
                local full = last == nil or now - last.at >= KEYFRAME_MS
                odd = feed ~= nil or not odd
                if full and feed then feed(true, interval) end   -- one at once, for a page that has nothing yet

                -- The terrain grid: read every 2nd tick at most, and only after a step into another block or 2 s.
                local blocks, voxels = nil, nil
                if full or odd or (wantWhole and radarChanges) then
                    if full or stepped or wantWhole and radarChanges or now - voxelAt >= VOXEL_REFRESH_MS then
                        voxelAt, stepped = now, false
                        if radarChanges then
                            blocks = lookAround(voxelRadius, 1, full)
                            if blocks then blocks = news(blocks) end
                        else
                            voxels = safeGetVoxels(voxelRadius)
                            if voxels and not full and sameVoxels(voxels, last.voxels) then voxels = nil end
                        end
                    end
                end

                -- A list that is the same table as last time is unchanged (the blips are read once a second, the
                -- players come with the server's message); only a new table is compared.
                local blips = none
                if prefs.showBlips then
                    if not blipCacheAt or now - blipCacheAt >= 1000 then blips = safeGetBlips() else blips = blipCache end
                end
                local players = prefs.showPlayers and nearbyPlayers or none
                local blipSig, playerSig = last and last.blipSig, last and last.playerSig
                if not last or blips ~= last.blips then blipSig = signature(blips) end
                if not last or players ~= last.players then playerSig = signature(players) end
                if wayCount ~= settingsCount then waySig, wayCount = signature(waypoints), settingsCount end
                local zoom = ZOOMS[zoomIdx]

                local newBlips, newPlayers = full or blipSig ~= last.blipSig, full or playerSig ~= last.playerSig
                local newWays = full or waySig ~= last.waySig
                if full or (moved and not feed) or blocks or voxels or newBlips or newPlayers or newWays or zoom ~= last.zoom then
                    SendNUIMessage({
                        type = 'minimapTick', x = not feed and x or nil, y = not feed and y or nil, z = not feed and z or nil,
                        heading = not feed and heading or nil, zoom = zoom, blocks = blocks, voxels = voxels,
                        blips = newBlips and blips or nil, players = newPlayers and players or nil, waypoints = newWays and waypoints or nil,
                        number = radarChanges and changesSent or nil,
                    })
                    if not last then last = {} lastTick = last end
                    if full then last.at = now end
                    last.zoom, last.waySig = zoom, waySig
                    if voxels then last.voxels = voxels end
                end
                last.x, last.y, last.z, last.heading = x, y, z, heading
                last.blips, last.players, last.blipSig, last.playerSig = blips, players, blipSig, playerSig
            end
        end
    end
end)

-- Exports change the minimap for this session only; the player's own choices stay kept (see own above).
exports('SetMinimapVisible', function(visible)
    prefs.visible = visible == true
    pushSettings()
end)

exports('AddWaypoint', function(x, z, label)
    addWaypoint(x, z, label, true)
end)

exports('ClearWaypoints', function()
    waypoints = {}
    pushSettings()
end)

exports('OpenMinimapSettings', function()
    setSettingsDrawer(true)
end)

-- For films and showcases (d8-tour): SetSpotlight({ place = 'center' | 'lift' | 'frame', scale = 2,
-- safe = { top = 0.12, bottom = 0.12, side = 0.04 }, by = 'd8-tour' }) shows this screen in the middle of the picture
-- and larger (center), above the bottom of the safe frame (lift), or a full-screen page inside it (frame); the parts are
-- of the screen. SetSpotlight(nil) puts it back. Nothing is saved, and it ends by itself when the resource `by` stops.
local spotlightBy = nil
exports('SetSpotlight', function(opts)
    if type(opts) ~= 'table' then opts = nil end
    spotlightBy = opts and opts.by or nil
    SendNUIMessage({ type = 'spotlight', opts = opts or false })
end)
AddEventHandler('onClientResourceStop', function(name)
    if spotlightBy ~= nil and name == spotlightBy then
        spotlightBy = nil
        SendNUIMessage({ type = 'spotlight', opts = false })
    end
end)
