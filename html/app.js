// d8-minimap HTML5 Canvas HUD and settings drawer controller.
(() => {
    const RES_NAME = 'd8-minimap';

    const hudEl = document.getElementById('minimap-hud');
    const compassEl = document.getElementById('compass-strip');
    const compassDir = document.getElementById('compass-dir');
    const compassDeg = document.getElementById('compass-deg');
    const zoomTag = document.getElementById('zoom-tag');
    const frameEl = document.getElementById('map-frame');
    const canvas = document.getElementById('map-canvas');
    const ctx = canvas.getContext('2d');
    const coordsEl = document.getElementById('coords-strip');
    const coordsText = document.getElementById('coords-text');

    const overlayEl = document.getElementById('drawer-overlay');
    const closeBtn = document.getElementById('btn-close');
    const sizeRange = document.getElementById('size-range');
    const sizeVal = document.getElementById('size-val');
    const chkVisible = document.getElementById('chk-visible');
    const chkRotate = document.getElementById('chk-rotate');
    const chkCompass = document.getElementById('chk-compass');
    const chkCoords = document.getElementById('chk-coords');
    const chkBlips = document.getElementById('chk-blips');
    const chkPlayers = document.getElementById('chk-players');
    const wpLabelInput = document.getElementById('wp-label');
    const wpHereBtn = document.getElementById('btn-wp-here');
    const wpClearBtn = document.getElementById('btn-wp-clear');
    const wpListEl = document.getElementById('wp-list');

    const shapeBtns = Array.from(document.querySelectorAll('[data-shape]'));
    const posBtns = Array.from(document.querySelectorAll('[data-pos]'));

    const DIRS = ['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'];

    const state = {
        drawerOpen: false,
        prefs: {
            visible: true,
            shape: 'square',
            position: 'top-left',
            rotate: true,
            size: 196,
            showCompass: true,
            showCoords: true,
            showBlips: true,
            showPlayers: true,
        },
        x: 0,
        y: 0,
        z: 0,
        heading: 0,
        zoom: 1.0,
        voxels: null,
        blips: [],
        players: [],
        waypoints: [],
    };

    function postNui(action, payload) {
        fetch(`https://${RES_NAME}/${action}`, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify(payload || {}),
        }).catch(() => {});
    }

    // blocks.js: the blocks around the player, from what changed
    const blocks = window.Day8Blocks.create(() => postNui('blocks'));

    function headingToDir(deg) {
        const norm = ((deg % 360) + 360) % 360;
        return DIRS[Math.round(norm / 45) % 8];
    }

    function applyPrefsToDom() {
        const p = state.prefs;
        hudEl.classList.toggle('hidden', !p.visible);
        hudEl.className = 'hud pos-' + (p.position || 'top-left') + (p.visible ? '' : ' hidden');
        frameEl.classList.toggle('round', p.shape === 'round');
        compassEl.classList.toggle('hidden', !p.showCompass);
        coordsEl.classList.toggle('hidden', !p.showCoords);

        const sz = Math.max(150, Math.min(280, Number(p.size) || 196));
        if (canvas.width !== sz || canvas.height !== sz) {
            canvas.width = sz;
            canvas.height = sz;
        }
        zoomTag.textContent = state.zoom.toFixed(1) + 'x';

        shapeBtns.forEach((b) => b.classList.toggle('active', b.dataset.shape === p.shape));
        posBtns.forEach((b) => b.classList.toggle('active', b.dataset.pos === p.position));
        sizeRange.value = String(sz);
        sizeVal.textContent = sz + 'px';
        chkVisible.checked = Boolean(p.visible);
        chkRotate.checked = Boolean(p.rotate);
        chkCompass.checked = Boolean(p.showCompass);
        chkCoords.checked = Boolean(p.showCoords);
        chkBlips.checked = Boolean(p.showBlips);
        chkPlayers.checked = Boolean(p.showPlayers);
    }

    function renderWaypointList() {
        wpListEl.innerHTML = '';
        if (!state.waypoints.length) {
            const empty = document.createElement('div');
            empty.className = 'wp-row';
            empty.style.color = '#766b60';
            empty.textContent = 'No custom waypoints';
            wpListEl.appendChild(empty);
            return;
        }
        state.waypoints.forEach((wp) => {
            const row = document.createElement('div');
            row.className = 'wp-row';
            const lbl = document.createElement('span');
            lbl.textContent = `${wp.label} (${wp.x}, ${wp.z})`;
            const del = document.createElement('button');
            del.className = 'wp-del';
            del.textContent = 'DEL';
            del.addEventListener('click', () => postNui('removeWaypoint', { id: wp.id }));
            row.appendChild(lbl);
            row.appendChild(del);
            wpListEl.appendChild(row);
        });
    }

    // colors.js: GetRadarVoxels cells (3 water, 4 foliage, 5 container) and GetMapBlips colours
    const cellColor = window.D8MinimapColors.voxelColor;
    const blipColor = window.D8MinimapColors.blipColor;

    function worldToMap(wx, wz, cx, cz, scale, radRot, half) {
        const dx = wx - cx;
        const dz = wz - cz;
        // 7DTD: +X = East, +Z = North
        let rx = dx;
        let ry = -dz;
        if (state.prefs.rotate) {
            const cos = Math.cos(radRot);
            const sin = Math.sin(radRot);
            const nx = rx * cos - ry * sin;
            const ny = rx * sin + ry * cos;
            rx = nx;
            ry = ny;
        }
        return {
            px: half + rx * scale,
            py: half + ry * scale,
        };
    }

    function drawMap() {
        const w = canvas.width;
        const h = canvas.height;
        const half = w / 2;
        const scale = (w / 48) * state.zoom;
        const headingRad = (state.heading * Math.PI) / 180;
        const rotRad = -headingRad;

        ctx.clearRect(0, 0, w, h);
        ctx.fillStyle = '#0d0a08';
        ctx.fillRect(0, 0, w, h);

        // Subtle tactical grid
        ctx.strokeStyle = '#1a1512';
        ctx.lineWidth = 1;
        const step = Math.max(16, Math.round(scale * 8));
        for (let g = half % step; g < w; g += step) {
            ctx.beginPath();
            ctx.moveTo(g, 0);
            ctx.lineTo(g, h);
            ctx.stroke();
            ctx.beginPath();
            ctx.moveTo(0, g);
            ctx.lineTo(w, g);
            ctx.stroke();
        }

        // Voxel terrain/building footprint from GetRadarVoxels
        const vox = state.voxels;
        if (vox && Array.isArray(vox.levels) && vox.levels.length > 0) {
            const level = vox.levels[0];
            const size = Number(vox.size) || (vox.radius ? vox.radius * 2 + 1 : 0);
            const vcx = Number(vox.cx) || state.x;
            const vcz = Number(vox.cz) || state.z;
            const rad = Math.floor(size / 2);

            ctx.save();
            ctx.translate(half, half);
            if (state.prefs.rotate) {
                ctx.rotate(rotRad);
            }
            const cellPx = Math.max(1.5, scale);
            const offX = (vcx - state.x) * scale;
            const offY = -(vcz - state.z) * scale;

            if (Array.isArray(level) && size > 0) {
                for (let idx = 0; idx < level.length; idx++) {
                    const row = level[idx];
                    if (Array.isArray(row)) {
                        for (let col = 0; col < row.length; col++) {
                            const c = cellColor(row[col]);
                            if (c) {
                                const gx = (col - rad) * scale + offX;
                                const gy = -(idx - rad) * scale + offY;
                                ctx.fillStyle = c;
                                ctx.fillRect(gx - cellPx / 2, gy - cellPx / 2, cellPx + 0.5, cellPx + 0.5);
                            }
                        }
                    } else {
                        const c = cellColor(row);
                        if (c) {
                            const col = idx % size;
                            const r = Math.floor(idx / size);
                            const gx = (col - rad) * scale + offX;
                            const gy = -(r - rad) * scale + offY;
                            ctx.fillStyle = c;
                            ctx.fillRect(gx - cellPx / 2, gy - cellPx / 2, cellPx + 0.5, cellPx + 0.5);
                        }
                    }
                }
            }
            ctx.restore();
        }

        // World Blips
        if (state.prefs.showBlips && Array.isArray(state.blips)) {
            state.blips.forEach((b) => {
                const bx = b.x !== undefined ? b.x : (b.pos && b.pos.x);
                const bz = b.z !== undefined ? b.z : (b.pos && b.pos.z);
                if (bx === undefined || bz === undefined) return;
                const pt = worldToMap(bx, bz, state.x, state.z, scale, rotRad, half);
                ctx.fillStyle = blipColor(b.color, '#f5ebe2');
                ctx.fillRect(pt.px - 3, pt.py - 3, 6, 6);
            });
        }

        // Custom Waypoints
        if (Array.isArray(state.waypoints)) {
            state.waypoints.forEach((wp) => {
                const pt = worldToMap(wp.x, wp.z, state.x, state.z, scale, rotRad, half);
                const clampedX = Math.max(8, Math.min(w - 8, pt.px));
                const clampedY = Math.max(8, Math.min(h - 8, pt.py));
                ctx.fillStyle = '#e3561a';
                ctx.beginPath();
                ctx.moveTo(clampedX, clampedY - 5);
                ctx.lineTo(clampedX + 4, clampedY);
                ctx.lineTo(clampedX, clampedY + 5);
                ctx.lineTo(clampedX - 4, clampedY);
                ctx.closePath();
                ctx.fill();
            });
        }

        // Nearby Players / Teammates
        if (state.prefs.showPlayers && Array.isArray(state.players)) {
            state.players.forEach((pl) => {
                const pt = worldToMap(pl.x, pl.z, state.x, state.z, scale, rotRad, half);
                if (pt.px < 2 || pt.px > w - 2 || pt.py < 2 || pt.py > h - 2) return;
                ctx.fillStyle = '#8fcf3c';
                ctx.beginPath();
                ctx.arc(pt.px, pt.py, 3.5, 0, Math.PI * 2);
                ctx.fill();
            });
        }

        // North marker on rim
        const northPt = worldToMap(state.x, state.z + 1000, state.x, state.z, scale, rotRad, half);
        const angleN = Math.atan2(northPt.py - half, northPt.px - half);
        const rim = half - 10;
        const nx = half + Math.cos(angleN) * rim;
        const ny = half + Math.sin(angleN) * rim;
        ctx.fillStyle = '#e3561a';
        ctx.font = '600 10px "Space Grotesk", sans-serif';
        ctx.textAlign = 'center';
        ctx.textBaseline = 'middle';
        ctx.fillText('N', nx, ny);

        // Player center directional arrow
        ctx.save();
        ctx.translate(half, half);
        if (!state.prefs.rotate) {
            ctx.rotate(headingRad);
        }
        ctx.fillStyle = '#f5ebe2';
        ctx.beginPath();
        ctx.moveTo(0, -7);
        ctx.lineTo(5, 5);
        ctx.lineTo(0, 2);
        ctx.lineTo(-5, 5);
        ctx.closePath();
        ctx.fill();
        ctx.restore();
    }

    function pushPrefsUpdate(patch) {
        Object.assign(state.prefs, patch);
        applyPrefsToDom();
        drawMap();
        postNui('updatePrefs', state.prefs);
    }

    shapeBtns.forEach((b) => b.addEventListener('click', () => pushPrefsUpdate({ shape: b.dataset.shape })));
    posBtns.forEach((b) => b.addEventListener('click', () => pushPrefsUpdate({ position: b.dataset.pos })));
    sizeRange.addEventListener('input', () => pushPrefsUpdate({ size: Number(sizeRange.value) }));
    chkVisible.addEventListener('change', () => pushPrefsUpdate({ visible: chkVisible.checked }));
    chkRotate.addEventListener('change', () => pushPrefsUpdate({ rotate: chkRotate.checked }));
    chkCompass.addEventListener('change', () => pushPrefsUpdate({ showCompass: chkCompass.checked }));
    chkCoords.addEventListener('change', () => pushPrefsUpdate({ showCoords: chkCoords.checked }));
    chkBlips.addEventListener('change', () => pushPrefsUpdate({ showBlips: chkBlips.checked }));
    chkPlayers.addEventListener('change', () => pushPrefsUpdate({ showPlayers: chkPlayers.checked }));

    wpHereBtn.addEventListener('click', () => {
        postNui('addWaypointHere', { label: wpLabelInput.value.trim() });
        wpLabelInput.value = '';
    });

    wpClearBtn.addEventListener('click', () => postNui('clearWaypoints'));

    closeBtn.addEventListener('click', () => {
        state.drawerOpen = false;
        overlayEl.classList.add('hidden');
        postNui('closeDrawer');
    });

    window.addEventListener('keydown', (e) => {
        if (state.drawerOpen && e.code === 'Escape') {
            e.preventDefault();
            state.drawerOpen = false;
            overlayEl.classList.add('hidden');
            postNui('closeDrawer');
        }
    });

    // SetSpotlight from client Lua (d8-tour and other films): { place = 'center' | 'lift' | 'frame', scale,
    // safe = { top, bottom, side } } in parts of the screen. center: in the middle of the safe frame, larger; lift: where
    // it is, but above the frame's bottom edge; frame: a full-screen page inside the frame. false puts it back. Only
    // the properties it set are put back, and nothing is saved.
    function spotlight(el, opts, place) {
        if (!el) return;
        const was = el._spot || {};
        for (const k in was) {
            if (was[k][0]) el.style.setProperty(k, was[k][0], was[k][1]); else el.style.removeProperty(k);
        }
        el._spot = null;
        if (opts && typeof opts === 'object') {
            const s = opts.safe || {};
            const part = (v, d) => (Number.isFinite(Number(v)) && v !== null && v !== '' ? Number(v) : d) * 100;
            const top = part(s.top, 0.12), bottom = part(s.bottom, 0.12), side = part(s.side, 0.04);
            const how = opts.place || place;
            let props;
            if (how === 'frame') {
                props = { position: 'fixed', top: top + 'vh', bottom: bottom + 'vh', left: side + 'vw', right: side + 'vw', width: 'auto', height: 'auto' };
            } else if (how === 'lift') {
                props = { bottom: `calc(${bottom}vh + 2vh)`, top: 'auto' };
            } else {
                const r = el.getBoundingClientRect();   // as the page draws it now
                const room = Math.min(innerHeight * (100 - top - bottom) / 100 / Math.max(1, r.height),
                    innerWidth * (100 - 2 * side) / 100 / Math.max(1, r.width));
                const k = Math.max(1, Math.min(Number(opts.scale) || 2, room * 0.92));
                props = { position: 'fixed', left: '50%', top: (top + 100 - bottom) / 2 + 'vh', right: 'auto', bottom: 'auto', margin: '0',
                    transform: `translate(-50%, -50%) scale(${k.toFixed(3)})`, 'transform-origin': '50% 50%' };
            }
            const keep = {};
            for (const k in props) {
                keep[k] = [el.style.getPropertyValue(k), el.style.getPropertyPriority(k)];
                el.style.setProperty(k, props[k], 'important');
            }
            el._spot = keep;
        }
        requestAnimationFrame(() => window.dispatchEvent(new Event('resize')));   // a canvas page measures itself again
    }

    window.addEventListener('message', (e) => {
        const msg = e.data;
        if (!msg || typeof msg !== 'object') return;
        if (msg.type === 'spotlight') { spotlight(hudEl, msg.opts, 'center'); return; }

        if (msg.type === 'minimapSettings') {
            if (msg.prefs) Object.assign(state.prefs, msg.prefs);
            if (msg.zoom) state.zoom = Number(msg.zoom) || 1.0;
            if (Array.isArray(msg.waypoints)) state.waypoints = msg.waypoints;
            applyPrefsToDom();
            renderWaypointList();
            drawMap();
            return;
        }

        if (msg.type === 'setDrawerOpen') {
            state.drawerOpen = Boolean(msg.open);
            if (msg.prefs) Object.assign(state.prefs, msg.prefs);
            if (msg.zoom) state.zoom = Number(msg.zoom) || 1.0;
            if (Array.isArray(msg.waypoints)) state.waypoints = msg.waypoints;
            applyPrefsToDom();
            renderWaypointList();
            overlayEl.classList.toggle('hidden', !state.drawerOpen);
            return;
        }

        if (msg.type === 'day8:place') {   // from Day8 itself (SetNuiPlace)
            takePlace(msg);
            drawNext();
        } else if (msg.type === 'minimapTick') {
            if (msg.x !== undefined) takePlace(msg);   // with SetNuiPlace the place does not come along
            if (msg.zoom) state.zoom = Number(msg.zoom) || 1.0;
            if (msg.blocks) state.voxels = blocks.take(msg.blocks, msg.number) || state.voxels;
            else blocks.check(msg.number);
            if (msg.voxels) state.voxels = msg.voxels;   // Day8Core before 0.7.232
            if (Array.isArray(msg.blips)) state.blips = msg.blips;
            if (Array.isArray(msg.players)) state.players = msg.players;
            if (Array.isArray(msg.waypoints)) state.waypoints = msg.waypoints;

            if (msg.x === undefined) drawNext(); else showTick();
        }
    });

    function takePlace(p) {
        state.x = Number(p.x) || 0;
        state.y = Number(p.y) || 0;
        state.z = Number(p.z) || 0;
        state.heading = Number(p.heading) || 0;
    }

    // The place and the blocks may come as two messages in one frame: one drawing for both.
    let drawSoon = false;
    function drawNext() {
        if (drawSoon) return;
        drawSoon = true;
        requestAnimationFrame(() => { drawSoon = false; showTick(); });
    }

    function showTick() {
        const normDeg = Math.round(((state.heading % 360) + 360) % 360);
        compassDir.textContent = headingToDir(normDeg);
        compassDeg.textContent = String(normDeg).padStart(3, '0') + '\u00B0';
        zoomTag.textContent = state.zoom.toFixed(1) + 'x';

        const ex = Math.round(state.x);
        const nz = Math.round(state.z);
        coordsText.textContent = `${Math.abs(ex)} ${ex >= 0 ? 'E' : 'W'}, ${Math.abs(nz)} ${nz >= 0 ? 'N' : 'S'}`;
        drawMap();
    }
    postNui('ready');
})();
