// d8-minimap: the colours of what Day8Core gives the map (also loaded by tests/d8-mapcolors_test.js with node).
(function (root) {
    // GetRadarVoxels cells: 0 air, 1 solid, 2 door, 3 water, 4 foliage or crop, 5 container or workstation
    const VOXEL = {
        1: '#3b322b',   // solid: walls, rock, the ground at head height
        2: '#e3561a',   // door
        3: '#2c4c63',   // water
        4: '#2f4426',   // grass, bushes, crops
        5: '#8fcf3c',   // container or workstation
    };
    const OTHER = '#26201b';
    // the same cells by name, as older or other pages send them
    const NAMED = { w: 1, wall: 1, solid: 1, d: 2, door: 2, water: 3, foliage: 4, plant: 4, crop: 4, c: 5, container: 5 };

    function voxelColor(val) {
        if (!val) return null;
        if (typeof val === 'number') return VOXEL[val] || OTHER;
        if (typeof val === 'string') {
            const code = NAMED[val.toLowerCase()];
            return code ? VOXEL[code] : OTHER;
        }
        return VOXEL[1];
    }

    // GetMapBlips colours are [r, g, b] (0..1 or 0..255, as AddBlip got them) or nil; a CSS colour passes through.
    function blipColor(c, fallback) {
        if (Array.isArray(c) && c.length === 3 && c.every((v) => Number.isFinite(Number(v)))) {
            const k = c.some((v) => Number(v) > 1) ? 1 : 255;
            return `rgb(${c.map((v) => Math.max(0, Math.min(255, Math.round(Number(v) * k)))).join(',')})`;
        }
        if (typeof c === 'string' && c !== '') return c;
        return fallback;
    }

    const api = { VOXEL, voxelColor, blipColor };
    if (typeof module !== 'undefined' && module.exports) module.exports = api;
    else root.D8MinimapColors = api;
})(typeof window !== 'undefined' ? window : this);
