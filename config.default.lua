-- d8-minimap default configuration.
-- Copy to config.lua in this folder to customize without editing defaults.

Config = {
    -- Default visibility on spawn.
    VisibleByDefault = true,

    -- Default shape: 'square' | 'round'
    DefaultShape = 'square',

    -- Default corner: 'top-left' | 'top-right' | 'bottom-left' | 'bottom-right'
    -- top-left is the free corner of the game's own HUD (its stat bars and buffs fill the bottom left).
    DefaultPosition = 'top-left',

    -- Default rotation mode: true = player-rotating (heading up), false = north-up.
    DefaultRotate = true,

    -- Default minimap canvas size in pixels (150 - 280).
    DefaultSize = 196,

    -- Voxel scan radius passed to GetRadarVoxels(radius, 1).
    VoxelRadius = 22,

    -- Client HUD refresh interval in milliseconds (voxel + heading update).
    RefreshIntervalMs = 200,

    -- Server player blip broadcast interval (ms) and max visibility radius (meters).
    ShowNearbyPlayers = true,
    PlayerSyncIntervalMs = 1500,
    PlayerSyncRadius = 180.0,

    -- Default keybinds.
    ToggleKey = 'N',   -- M opens the world map (d8-map)
    ZoomInKey = 'EQUALS',
    ZoomOutKey = 'MINUS',
}
