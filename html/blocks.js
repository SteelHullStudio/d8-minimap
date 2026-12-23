// The blocks around the player, kept in the page. The client script sends what GetRadarChanges gives (Day8Core 0.7.232):
// everything once, after that only what changed. Every block has a fixed place in the grid, worked out from where it is in
// the world, so a step only replaces the row that was left behind. The same file is in d8-radar, d8-minimap and
// orp-minimap.
(function (root) {
    const mod = (a, n) => ((a % n) + n) % n;

    // ask: called when the page needs everything again, because it has nothing yet or missed a message.
    function create(ask) {
        let grid = null, number = 0, wait = 0;
        const view = { cx: 0, cy: 0, cz: 0, radius: 0, size: 0, levels: [], entities: [] };

        // The part of the world the player sees, in the form GetRadarVoxels has: levels from low to high, each row by row.
        function look(d) {
            const n = d.size, h = d.heightLevels, low = d.cy - Math.floor(h / 2);
            view.cx = d.cx; view.cy = d.cy; view.cz = d.cz; view.radius = d.radius; view.size = n;
            view.levels.length = h;
            for (let l = 0; l < h; l++) {
                const level = view.levels[l] || (view.levels[l] = []);
                level.length = n * n;
                const floor = mod(low + l, h) * n;
                let to = 0;
                for (let row = 0; row < n; row++) {
                    const line = (floor + mod(d.cz - d.radius + row, n)) * n;
                    let x = mod(d.cx - d.radius, n);
                    for (let col = 0; col < n; col++) {
                        level[to++] = grid[line + x];
                        if (++x === n) x = 0;
                    }
                }
            }
            return view;
        }

        // Every message says how many had changes so far. A message without any: is one missing?
        function check(count) {
            if (count === undefined || (grid && count === number)) return;
            if (wait > 0) { wait--; return; }   // asked: the answer comes with one of the next messages, or it is asked again
            wait = 3;
            ask();
        }

        // The blocks after this message, or null when it cannot be used: keep showing what is there.
        function take(d, count) {
            if (!d || typeof d !== 'object') return null;
            if (!d.full && (!grid || count !== number + 1)) { check(count); return null; }
            const places = d.size * d.size * d.heightLevels;
            if (!grid || grid.length !== places) grid = new Uint8Array(places);
            number = count;
            wait = 0;
            const changes = d.changes || '';
            for (let i = 0; i < changes.length; i++) {
                let at = 0;
                for (; i < changes.length && changes.charCodeAt(i) !== 58; i++) at = at * 10 + changes.charCodeAt(i) - 48;   // up to ':'
                for (i++; i < changes.length && changes.charCodeAt(i) !== 44; i++) grid[at++] = changes.charCodeAt(i) - 48;   // up to ','
            }
            if (Array.isArray(d.entities)) view.entities = d.entities;
            else if (d.full) view.entities = [];
            return look(d);
        }

        return { take, check };
    }

    const api = { create };
    if (typeof module !== 'undefined' && module.exports) module.exports = api;
    root.Day8Blocks = api;
})(typeof window !== 'undefined' ? window : globalThis);
