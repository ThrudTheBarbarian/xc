// ux_web_node.js — the Node rig for the web driver: a recording canvas stub.
//
// The design doc's "headless here means node with a canvas/DOM shim" (§5).
// Loaded with `node --require`, so globalThis.xccImports exists before the
// generated loader instantiates the module.  Every draw import records an op
// against the current target window; ux_test_pixel replays the recorded fills
// (last-writer-wins, clip applied at record time) — the web analogue of the
// AppKit rig's cacheDisplayInRect bitmap readback.  The browser page shim
// (canvas2d, later) implements this same surface over real contexts.
//
// Memory views are re-derived PER CALL: memory.grow detaches them (§4), and a
// cached Uint8Array here is exactly the baffling first bug the doc predicts.
'use strict';

const wins = new Map();
let nextH = 1;
let target = 0;
let offPrev = null;                    // the target and clips while UXView.renderAt draws offscreen
let clip = null;                       // {x,y,w,h} or null
const clipStack = [];                  // the clips under the current one
const settings = new Map();
const accItems = new Map();            // window -> the accessibility items it last listed
const tipSets = new Map();             // window -> the tooltip regions it last handed the page
const accSaid = [];                    // every announcement, in order

const U8  = () => new Uint8Array(globalThis.xcc.memory.buffer);
const I32 = () => new Int32Array(globalThis.xcc.memory.buffer);
const I16 = () => new Int16Array(globalThis.xcc.memory.buffer);
const cstr = (p) => {
  const m = U8(); let e = p >>> 0;
  while (m[e]) e++;
  return Buffer.from(m.subarray(p >>> 0, e)).toString('latin1');
};
const wi32 = (p, v) => { I32()[(p >>> 0) >> 2] = v; };

const clipRect = (x, y, w, h) => {
  if (!clip) return { x, y, w, h };
  const x0 = Math.max(x, clip.x), y0 = Math.max(y, clip.y);
  const x1 = Math.min(x + w, clip.x + clip.w), y1 = Math.min(y + h, clip.y + clip.h);
  if (x1 <= x0 || y1 <= y0) return null;
  return { x: x0, y: y0, w: x1 - x0, h: y1 - y0 };
};
const rec = (op) => { const w = wins.get(target); if (w) w.ops.push(clip && clip.rounds ? { ...op, rounds: clip.rounds } : op); };
// Is (px, py) -- a pixel centre -- inside every rounded clip an op was recorded under?
const inRounds = (o, px, py) => (o.rounds || []).every(({ x, y, w, h, r }) => {
  const cx = Math.min(Math.max(px, x + r), x + w - r), cy = Math.min(Math.max(py, y + r), y + h - r);
  return (px - cx) ** 2 + (py - cy) ** 2 <= r * r;
});

globalThis.xccImports = { env: {
  // ── boot / windows ──
  ux_boot: (pw, ph) => { wi32(pw, 640); wi32(ph, 400); return 1; },
  ux_web_alert_show: () => 0, // the rig answers alerts through _xt_req_block instead
  // The clipboard: what was copied, for a test to read (globalThis.uxClip).
  ux_web_clip_set: (p) => { globalThis.uxClip = cstr(p); return 1; },
  // A copy of several kinds (text and HTML as UTF-8, a picture as PNG): no page, so the text is kept.
  ux_web_clip_items: (tp, hp, pp, pn) => {
    if (tp) globalThis.uxClip = cstr(tp);
    return 1;
  },
  // The appearance: UX_TEST_DARK=1 for dark (globalThis.uxTestDark, when a test sets it, wins).
  ux_web_dark: () => (globalThis.uxTestDark !== undefined ? globalThis.uxTestDark : process.env.UX_TEST_DARK === '1' ? 1 : 0),
  ux_web_reduced_motion: () => (globalThis.uxTestMotion !== undefined ? globalThis.uxTestMotion : process.env.UX_TEST_MOTION === '1' ? 1 : 0),
  // The system's languages: UX_TEST_LANGUAGES when a test sets it, else node's navigator.languages.
  ux_web_languages: (bp, cap) => {
    const l = process.env.UX_TEST_LANGUAGES || ((globalThis.navigator && navigator.languages) ? Array.from(navigator.languages).join(',') : '');
    const b = new TextEncoder().encode(l);
    if (cap <= 0 || b.length >= cap) return 0;
    U8().set(b, bp >>> 0); U8()[(bp >>> 0) + b.length] = 0;
    return b.length;
  },
  ux_field_overlay_show: () => 0, // no page: the toolkit's own editor
  ux_field_overlay_hide: () => {},
  ux_field_selection: () => 0,    // no page: the toolkit keeps the field's selection
  ux_field_set_selection: () => 0,
  ux_field_replace_selection: () => 0,
  ux_field_set_text: () => {},
  ux_field_text: () => -1,
  ux_tv_available: () => 0,       // no page: the text view draws itself
  ux_tv_set_sensitive: () => 0,
  ux_tv_set_editable: () => 0,
  ux_tv_set_embedded: () => 0,
  ux_tv_set_spelling: () => 0,
  ux_tv_spelling: () => -1,
  ux_spell_policy: () => 0,
  ux_menu_suspend: () => 0,
  ux_tv_test_framed: () => -1,
  ux_tv_set_edges: () => 0,
  ux_tv_focus_drawn: () => 0,
  ux_tv_has_focus: () => -1,
  ux_tv_index_at: () => -1,        // no page: no editor to ask
  ux_tv_caret_rect: () => 0,
  ux_tv_set_find_marks: () => 0,   // no page: the drawn view draws its own find marks
  ux_tv_test_find_mark: () => -1,
  ux_tv_font: () => 0,
  ux_tv_test_type: () => 0,
  ux_tv_test_look: () => 0,
  ux_tv_content_height: () => 0,   // ...and no page's text services to keep it from
  ux_html_print_make: () => 0,    // ...and no page to print through
  // A GL entry point as the web delivers it: a host import (see UXWeb.h.xc).  The
  // rig has one so the delivery path is exercised; a page shim has the real set.
  ux_host_add: (a, b) => (a + b) | 0,
  // as the page does (ux_web_browser.js): a closed window's handle is reused, round from the last
  // one given, and 0 only when all 63 the toolkit's tables hold are open at once
  ux_win_create: (x, y, w, h) => {
    for (let i = 0; i < 63; i++) {
      const hh = 1 + (nextH - 1 + i) % 63;
      if (!wins.has(hh)) {
        nextH = hh % 63 + 1;
        wins.set(hh, { x, y, w, h, open: 0, title: '', ops: [], presents: 0 });
        return hh;
      }
    }
    return 0;
  },
  ux_win_open:    (h, x, y, w, hh) => { const s = wins.get(h); if (s) { s.x = x; s.y = y; s.w = w; s.h = hh; s.open = 1; } },
  ux_win_destroy: (h) => { wins.delete(h); },
  ux_win_set_title: (h, sp) => { const s = wins.get(h); if (s) s.title = cstr(sp); },
  ux_win_order_front: (h) => {},
  ux_win_geometry: (h, pw, ph) => { const s = wins.get(h); wi32(pw, s ? s.w : 0); wi32(ph, s ? s.h : 0); },
  ux_present: (h) => { const s = wins.get(h); if (s) s.presents++; },
  // a snapshot is the replay of what was drawn, point by point, over the page's white (no GPU here)
  // UXView.renderAt: the draws record into a scratch window of their own (no offset), each view's
  // clip replacing the last, and the end replays it as ux_test_pixel does, transparent where nothing
  // was painted, then drops it and puts the target and clips back.
  ux_offscreen_begin: (w, hh) => {
    if (offPrev || w <= 0 || hh <= 0) return 0;
    const h = -1; // the scratch window: never a handle the toolkit is given
    wins.set(h, { x: 0, y: 0, w, h: hh, open: 0, title: '', ops: [], presents: 0, offscreen: 1 });
    offPrev = { h, target, clip, stack: clipStack.splice(0) };
    target = h;
    clip = null;
    return 1;
  },
  ux_offscreen_clip: (x, y, w, hh) => { if (offPrev) clip = { x, y, w, h: hh }; },
  ux_offscreen_end: (out) => {
    if (!offPrev) return 0;
    const s = wins.get(offPrev.h), m = new DataView(globalThis.xcc.memory.buffer), at = out >>> 0;
    for (let j = 0; j < s.h; j++)
      for (let i = 0; i < s.w; i++) {
        const v = globalThis.xccImports.env.ux_test_pixel(offPrev.h, i, j);
        m.setUint32(at + (j * s.w + i) * 4, v < 0 ? 0 : (0xff000000 | v) >>> 0, true); // any alignment
      }
    wins.delete(offPrev.h);
    target = offPrev.target;
    clip = offPrev.clip;
    clipStack.push(...offPrev.stack);
    offPrev = null;
    return 1;
  },
  ux_web_snapshot: (h, x, y, w, hh, out) => {
    const s = wins.get(h);
    if (!s || w <= 0 || hh <= 0) return 0;
    const m = new DataView(globalThis.xcc.memory.buffer), at = out >>> 0;
    for (let j = 0; j < hh; j++)
      for (let i = 0; i < w; i++) {
        const v = globalThis.xccImports.env.ux_test_pixel(h, x + i, y + j);
        m.setUint32(at + (j * w + i) * 4, (0xff000000 | (v < 0 ? 0xffffff : v)) >>> 0, true); // any alignment
      }
    return 1;
  },
  // no page here: the panels draw their own (files are the loader's real ones under node)
  ux_web_has_page: () => 0,
  ux_web_file_open_show: (pp) => 0,
  ux_web_file_take: (token, out, cap) => 0,

  // ── text measurement ──
  // The rig has no font: widths are the same 0.6-per-character estimate its drawn text uses, so a
  // layout that wraps under the rig wraps the same way twice.
  ux_text_width: (sp, famp, size, bold, italic) => Math.round(cstr(sp).length * 0.6 * (size > 0 ? size : 13)),
  ux_text_width_weight: (sp, famp, size, weight, italic) => Math.round(cstr(sp).length * 0.6 * (size > 0 ? size : 13)),
  ux_text_ascent: (famp, size, weight, italic) => Math.round(0.8 * (size > 0 ? size : 13)),

  // ── GL (WebGL2) ──
  // The rig has no GPU: it RECORDS the surface calls the way it records fills.
  // A page shim implements the same surface over a real WebGL2 context.  The
  // viewport is the canvas pixel size, which here is the window size.
  ux_gl_create: (h, node, x, y, w, hh) => {
    const s = wins.get(h);
    if (s) s.gl = { node, x, y, w, h: hh, created: 1, current: 0, vp: null, presents: 0 };
  },
  ux_gl_make_current: (h, node) => {
    const s = wins.get(h);
    if (!s || !s.gl || s.gl.node !== node) return 0;
    s.gl.current = 1;
    return 1;
  },
  ux_gl_viewport: (h, node) => {
    const s = wins.get(h);
    if (!s || !s.gl || s.gl.node !== node) return;
    s.gl.vp = [0, 0, s.gl.w, s.gl.h];
  },
  ux_gl_present: (h, node) => {
    const s = wins.get(h);
    if (s && s.gl && s.gl.node === node) s.gl.presents++;
  },

  // ── drawing ──
  ux_gfx_target: (h) => { target = h; },
  ux_backdrop: (x, y, w, h) => {},
  // A STACK, as the page's save/clip/restore is: a view's clip nested inside a clipping subtree
  // intersects with it, and ending the inner one restores the outer.
  ux_clip:     (x, y, w, h) => {
    clipStack.push(clip);
    if (clip) {
      const x1 = Math.max(x, clip.x), y1 = Math.max(y, clip.y);
      const x2 = Math.min(x + w, clip.x + clip.w), y2 = Math.min(y + h, clip.y + clip.h);
      clip = { x: x1, y: y1, w: Math.max(0, x2 - x1), h: Math.max(0, y2 - y1), rounds: clip.rounds };
    } else clip = { x, y, w, h };
  },
  ux_clip_end: () => { clip = clipStack.length ? clipStack.pop() : null; },
  // A rounded clip: its rectangle clips as ux_clip does, and the rounded shape rides on the clip so
  // every op recorded under it carries it -- ux_test_pixel then drops a point outside a corner, the
  // way the page's roundRect clip would.
  ux_clip_round: (x, y, w, h, r) => {
    globalThis.xccImports.env.ux_clip(x, y, w, h);
    const rr = Math.max(0, Math.min(r, w / 2, h / 2));
    if (rr > 0) clip = { ...clip, rounds: [...(clip.rounds || []), { x, y, w, h, r: rr }] };
  },
  ux_fill_rect: (x, y, w, h, r, g, b, a) => {
    const c = clipRect(x, y, w, h);
    if (c) rec({ op: 'fill', ...c, rgb: (r << 16) | (g << 8) | b, a });
  },
  // A clear: the rect carries nothing afterwards, so the replay drops whatever was painted there and
  // leaves the backdrop showing.  Recorded as its own op so ux_test_pixel can honour it in order.
  ux_clear_rect: (x, y, w, h) => {
    const c = clipRect(x, y, w, h);
    if (c) rec({ op: 'clear', ...c });
  },
  // drawPixels: recorded with a COPY of the source region (the memory may move on), and replayed by
  // ux_test_pixel with nearest sampling and the alpha applied -- enough to read the picture back.
  // The menu bar, recorded as the page would receive it: the parsed JSON, with state changes applied.
  ux_menu_set: (p, len) => {
    globalThis.uxMenuModel = JSON.parse(Buffer.from(U8().slice(p >>> 0, (p >>> 0) + len)).toString('utf8'));
  },
  ux_popup_open: (p, len) => {
    globalThis.uxPopupOpen = JSON.parse(Buffer.from(U8().slice(p >>> 0, (p >>> 0) + len)).toString('utf8'));
  },
  // The open popup list: what -1 its token, -2 its item count, -3 the selected index; else item
  // `what`'s title length.  -100 when none is open.
  ux_test_popup: (what) => {
    const o = globalThis.uxPopupOpen;
    if (!o) return -100;
    return what === -1 ? o.token : what === -2 ? o.items.length : what === -3 ? o.selected : (o.items[what] || '').length;
  },
  ux_menu_state: (t, j, what, on) => {
    const it = globalThis.uxMenuModel && globalThis.uxMenuModel[t] && globalThis.uxMenuModel[t].items[j];
    if (it) { if (what === 0) it.checked = on ? 1 : 0; else it.disabled = on ? 0 : 1; }
  },
  ux_menu_title: (t, j, p) => {
    const it = globalThis.uxMenuModel && globalThis.uxMenuModel[t] && globalThis.uxMenuModel[t].items[j];
    if (it) it.text = cstr(p);
  },
  // the page's full screen, recorded: the rig has no screen
  ux_win_fullscreen: (on) => { globalThis.uxFullscreenAsked = on ? 1 : 0; },
  // For tests: item (t, j)'s title into buf (its length; -1 none).
  ux_test_menu_title: (t, j, bp, cap) => {
    const it = globalThis.uxMenuModel && globalThis.uxMenuModel[t] && globalThis.uxMenuModel[t].items[j];
    if (!it || cap <= 0) return -1;
    const b = Buffer.from(String(it.text || ''), 'utf8').subarray(0, cap - 1);
    const m = new Uint8Array(globalThis.xcc.memory.buffer);
    m.set(b, bp >>> 0);
    m[(bp >>> 0) + b.length] = 0;
    return b.length;
  },
  // titles: t = -1; items of a title: j = -1; else bit 0 enabled, bit 1 ticked, bit 2 separator.
  ux_test_menu: (t, j) => {
    const m = globalThis.uxMenuModel;
    if (!m) return -1;
    if (t < 0) return m.length;
    const e = m[t];
    if (!e) return -1;
    if (j < 0) return e.items.length;
    const it = e.items[j];
    if (!it) return -1;
    return it.sep ? 4 : ((it.disabled ? 0 : 1) | (it.checked ? 2 : 0));
  },
  // The text of a title (j = -1) or item, into a buffer: its length.
  ux_test_menu_text: (t, j, out, cap) => {
    const m = globalThis.uxMenuModel;
    const s = !m || !m[t] ? '' : j < 0 ? m[t].title : (m[t].items[j] && m[t].items[j].text) || '';
    const b = Buffer.from(s, 'utf8');
    const n = Math.min(b.length, cap - 1);
    U8().set(b.subarray(0, n), out >>> 0);
    U8()[(out >>> 0) + n] = 0;
    return n;
  },
  // Sound, recorded: how many were played and the last one's length and rate.
  ux_audio_play: (p, frames, rate) => {
    if (frames <= 0 || rate <= 0) return 0;
    const s = new Int16Array(globalThis.xcc.memory.buffer, p >>> 0, frames);
    let peak = 0;
    for (let i = 0; i < frames; i++) peak = Math.max(peak, Math.abs(s[i]));
    globalThis.uxAudioLog = (globalThis.uxAudioLog || []).concat([{ frames, rate, peak }]);
    return 1;
  },
  ux_test_audio: (k, what) => {
    const log = globalThis.uxAudioLog || [];
    if (k < 0) return log.length;
    const e = log[k];
    return !e ? -1 : what === 0 ? e.frames : what === 1 ? e.rate : e.peak;
  },
  // The favicon, recorded: its size and its pixels as RGBA, for ux_test_app_icon.
  ux_app_set_icon: (p, w, h, fmt) => {
    if (w <= 0 || h <= 0) return 0;
    const src = U8().slice(p >>> 0, (p >>> 0) + w * h * 4);
    if (fmt === 1) for (let i = 0; i < w * h * 4; i += 4) { const r = src[i + 2]; src[i + 2] = src[i]; src[i] = r; }
    globalThis.uxAppIcon = { w, h, px: src };
    return 1;
  },
  ux_test_done: () => {},
  ux_test_sound_done: () => {},
  ux_test_menu_done: () => {},
  ux_test_popup_done: () => {},
  // The recorded icon's colour (0xRRGGBB) at (x,y), or -1; with x = -1 its width, y = -1 its height.
  ux_test_app_icon: (x, y) => {
    const ic = globalThis.uxAppIcon;
    if (!ic) return -1;
    if (x === -1) return ic.w;
    if (y === -1) return ic.h;
    const k = (y * ic.w + x) * 4;
    return (ic.px[k] << 16) | (ic.px[k + 1] << 8) | ic.px[k + 2];
  },
  ux_draw_pixels: (p, w, h, fmt, sx, sy, sw, sh, dx, dy, dw, dh, a) => {
    if (w <= 0 || h <= 0 || sw <= 0 || sh <= 0 || dw <= 0 || dh <= 0 || a <= 0) return;
    const m = U8(); const px = new Uint8Array(sw * sh * 4);
    for (let y = 0; y < sh; y++)
      for (let x = 0; x < sw; x++) {
        const s = (p >>> 0) + (((sy + y) * w + (sx + x)) * 4), d = (y * sw + x) * 4;
        if (fmt === 1) { px[d] = m[s + 2]; px[d + 1] = m[s + 1]; px[d + 2] = m[s]; px[d + 3] = m[s + 3]; }
        else { px[d] = m[s]; px[d + 1] = m[s + 1]; px[d + 2] = m[s + 2]; px[d + 3] = m[s + 3]; }
      }
    const c = clipRect(dx, dy, dw, dh);
    if (c) rec({ op: 'pixels', ...c, dx, dy, dw, dh, sw, sh, px, a });
  },
  ux_fill_circle: (cx, cy, rad, r, g, b) => {
    const c = clipRect(cx - rad, cy - rad, rad * 2, rad * 2);
    if (c) rec({ op: 'fill', ...c, rgb: (r << 16) | (g << 8) | b, a: 255 });   // box stand-in, like GDI's
  },
  ux_draw_line: (x0, y0, x1, y1, r, g, b) => { rec({ op: 'line', x0, y0, x1, y1 }); },
  ux_fill_poly: (xyp, n, r, g, b, a) => {
    // Record the polygon's bounding box as a fill — enough for pixel replay.
    const m = I16(); const base = (xyp >>> 0) >> 1;
    let x0 = 32767, y0 = 32767, x1 = -32768, y1 = -32768;
    for (let i = 0; i < n; i++) {
      const x = m[base + i * 2], y = m[base + i * 2 + 1];
      if (x < x0) x0 = x; if (x > x1) x1 = x;
      if (y < y0) y0 = y; if (y > y1) y1 = y;
    }
    const c = clipRect(x0, y0, x1 - x0, y1 - y0);
    if (c) rec({ op: 'fill', ...c, rgb: (r << 16) | (g << 8) | b, a });
  },
  // Canvas2D strokes real cubics; the rig only counts them, so alpha, join and the dash run are
  // carried through to the record rather than drawn — a test can then ask what the seam actually
  // handed over, which is the part that is ours.
  ux_stroke_ops: (ops, n, width, cap, join, dashp, ndash, phase, r, g, b, a) => {
    const dm = I32(); const dbase = (dashp >>> 0) >> 2;
    const pat = [];
    for (let k = 0; k < ndash && k < 8; k++) pat.push(dm[dbase + k]);
    rec({ op: 'stroke', n, width, join, ndash, phase, pat, a });
  },
  ux_draw_text: (sp, x, y, fam, size, bold, italic, r, g, b, a) => {
    rec({ op: 'text', x, y, s: cstr(sp), size, bold, a });
  },
  ux_draw_text_weight: (sp, x, y, fam, size, weight, italic, r, g, b, a) => {
    rec({ op: 'text', x, y, s: cstr(sp), weight, a });
  },
  ux_draw_theme: (slicep, x, y, w, h) => {
    const c = clipRect(x, y, w, h);
    if (c) rec({ op: 'fill', ...c, rgb: 0xC0C0C0, a: 255, theme: cstr(slicep) });
  },
  ux_stroke_rect_edges: (x, y, w, h) => { rec({ op: 'edges', x, y, w, h }); },
  ux_text_width: (sp, fam, size, bold, italic) => cstr(sp).length * 7,

  // ── time / zone ──
  ux_now_utc: (p7) => {
    const d = new Date();
    const v = [d.getUTCFullYear(), d.getUTCMonth() + 1, d.getUTCDate(),
               d.getUTCHours(), d.getUTCMinutes(), d.getUTCSeconds(),
               d.getUTCMilliseconds() * 1000];
    for (let i = 0; i < 7; i++) wi32((p7 >>> 0) + i * 4, v[i]);
  },
  ux_tz_offmin: () => -new Date().getTimezoneOffset(),

  // ── settings ──
  ux_setting_get: (dp, kp, out, cap) => {
    const v = settings.get(cstr(dp) + ' ' + cstr(kp));
    if (v === undefined) return 0;
    const m = U8(); let i = 0;
    for (; i < v.length && i < cap - 1; i++) m[(out >>> 0) + i] = v.charCodeAt(i) & 0xFF;
    m[(out >>> 0) + i] = 0;
    return 1;
  },
  ux_setting_set:    (dp, kp, vp) => { settings.set(cstr(dp) + ' ' + cstr(kp), cstr(vp)); return 1; },
  ux_setting_remove: (dp, kp) => { settings.delete(cstr(dp) + ' ' + cstr(kp)); return 1; },

  // ── the run-loop seam, degenerate (no worker, no ring): a blocking request
  // answers its default synchronously, so headless tests keep old behaviour ──
  _xt_req_block: (kind, a, b, c) => c & 0xff,

  // ── test introspection (the rig's own surface, not the driver's) ──
  // Replays the recorded fills in order, source-over, over an opaque white backdrop (what
  // gfx_target lays down for a non-GL window).  An opaque fill (a == 255) replaces the pixel
  // exactly; a translucent one blends, which is what a real Canvas2D would do.
  ux_test_pixel: (h, x, y) => {
    const s = wins.get(h);
    if (!s) return -1;
    let r = 255, g = 255, b = 255, painted = false;
    for (const o of s.ops)
      if ((o.op === 'fill' || o.op === 'clear' || o.op === 'pixels') && x >= o.x && x < o.x + o.w && y >= o.y && y < o.y + o.h
          && inRounds(o, x + 0.5, y + 0.5)) {
        if (o.op === 'clear') { r = 255; g = 255; b = 255; painted = false; continue; }
        if (o.op === 'pixels') {
          const u = Math.min(o.sw - 1, Math.floor((x - o.dx) * o.sw / o.dw));
          const v = Math.min(o.sh - 1, Math.floor((y - o.dy) * o.sh / o.dh));
          const k = (v * o.sw + u) * 4, pa = o.px[k + 3] * o.a / 255;
          r = (o.px[k] * pa + r * (255 - pa)) / 255;
          g = (o.px[k + 1] * pa + g * (255 - pa)) / 255;
          b = (o.px[k + 2] * pa + b * (255 - pa)) / 255;
          painted = true;
          continue;
        }
        const a = o.a === undefined ? 255 : o.a;
        const sr = (o.rgb >> 16) & 255, sg = (o.rgb >> 8) & 255, sb = o.rgb & 255;
        r = (sr * a + r * (255 - a)) / 255;
        g = (sg * a + g * (255 - a)) / 255;
        b = (sb * a + b * (255 - a)) / 255;
        painted = true;
      }
    if (!painted) return -1;
    return ((Math.round(r) & 255) << 16) | ((Math.round(g) & 255) << 8) | (Math.round(b) & 255);
  },
  ux_test_op_count: (h, namep) => {
    const s = wins.get(h);
    if (!s) return 0;
    const name = cstr(namep);
    return s.ops.filter((o) => o.op === name).length;
  },
  // The k-th text drawn in window h: its text into out (cap bytes), and x, y, size, bold into at[0..3];
  // its byte count, or -1 for none.  For a gate that reads what a label drew where.
  ux_test_text_op: (h, k, out, cap, at) => {
    const s = wins.get(h);
    if (!s) return -1;
    const texts = s.ops.filter((o) => o.op === 'text');
    if (k < 0 || k >= texts.length) return -1;
    const o = texts[k];
    const b = Buffer.from(o.s, 'latin1');
    const n = Math.min(b.length, cap - 1);
    const m = U8();
    m.set(b.subarray(0, n), out >>> 0);
    m[(out >>> 0) + n] = 0;
    wi32(at, o.x); wi32(at + 4, o.y); wi32(at + 8, o.size || 0); wi32(at + 12, o.bold || (o.weight >= 600 ? 1 : 0));
    return n;
  },
  // ACCESSIBILITY: the page's ARIA layer, recorded (the items each window last listed) and its live
  // region (every announcement), for the gates.
  ux_web_acc: (h, ox, oy, jp) => {
    const m = U8(); let e = jp >>> 0; while (m[e]) e++;
    accItems.set(h, JSON.parse(Buffer.from(m.subarray(jp >>> 0, e)).toString('utf8')));
  },
  ux_web_tips: (h, ox, oy, jp) => {
    const m = U8(); let e = jp >>> 0; while (m[e]) e++;
    tipSets.set(h, JSON.parse(Buffer.from(m.subarray(jp >>> 0, e)).toString('utf8')));
  },
  // the regions window h handed the page, one "x,y,w,h|words" line each, into out
  ux_test_tip_rects: (h, out, cap) => {
    const b = Buffer.from((tipSets.get(h) || []).map((t) => `${t.x},${t.y},${t.w},${t.h}|${t.t}\n`).join(''), 'utf8');
    const n = Math.min(b.length, cap - 1), mm = U8();
    mm.set(b.subarray(0, n), out >>> 0); mm[(out >>> 0) + n] = 0;
    return n;
  },
  ux_web_announce: (tp) => {
    const m = U8(); let e = tp >>> 0; while (m[e]) e++;
    accSaid.push(Buffer.from(m.subarray(tp >>> 0, e)).toString('utf8'));
  },
  // how many items window h listed, and the k-th as "role|label|desc|x,y,w,h" into out
  ux_test_acc_count: (h) => (accItems.get(h) || []).length,
  ux_test_acc_item: (h, k, out, cap) => {
    const a = accItems.get(h) || [];
    if (k < 0 || k >= a.length) return -1;
    const o = a[k];
    const b = Buffer.from(`${o.role}|${o.label || ''}|${o.desc || ''}|${o.x},${o.y},${o.w},${o.h}`, 'utf8');
    const n = Math.min(b.length, cap - 1), mm = U8();
    mm.set(b.subarray(0, n), out >>> 0); mm[(out >>> 0) + n] = 0;
    return n;
  },
  // how many announcements so far, the last one's words into out
  ux_test_acc_said: (out, cap) => {
    const t = accSaid.length ? accSaid[accSaid.length - 1] : '';
    const b = Buffer.from(t, 'utf8'), n = Math.min(b.length, cap - 1), mm = U8();
    mm.set(b.subarray(0, n), out >>> 0); mm[(out >>> 0) + n] = 0;
    return accSaid.length;
  },
  ux_test_presents: (h) => { const s = wins.get(h); return s ? s.presents : 0; },
  ux_test_gl_state: (h, out4) => {
    const s = wins.get(h);
    if (!s || !s.gl) { wi32(out4, 0); wi32((out4 >>> 0) + 4, 0); wi32((out4 >>> 0) + 8, 0); wi32((out4 >>> 0) + 12, 0); return 0; }
    wi32(out4, s.gl.created);
    wi32((out4 >>> 0) + 4, s.gl.current);
    wi32((out4 >>> 0) + 8, s.gl.vp ? s.gl.vp[2] : 0);
    wi32((out4 >>> 0) + 12, s.gl.vp ? s.gl.vp[3] : 0);
    return 1;
  },
  ux_test_gl_presents: (h) => { const s = wins.get(h); return s && s.gl ? s.gl.presents : 0; },
  // UXKit's web file store (UXFileIO, UXWorkspace.exists on wasm32): real files under node
  ux_web_file_open: (pp, mp) => {
    try { return require('fs').openSync(cstr(pp), cstr(mp).replace(/b/g, '')); } catch (e) { return -1; }
  },
  ux_web_file_read: (h, bp, n) => {
    try { return require('fs').readSync(h, U8(), bp >>> 0, n >>> 0, null); } catch (e) { return -1; }
  },
  ux_web_file_write: (h, bp, n) => {
    try { return require('fs').writeSync(h, U8(), bp >>> 0, n >>> 0); } catch (e) { return -1; }
  },
  ux_web_file_close: (h) => { try { require('fs').closeSync(h); } catch (e) {} },
  ux_web_file_size: (pp) => {
    try { return require('fs').statSync(cstr(pp)).size; } catch (e) { return -1; }
  },
  ux_web_file_exists: (pp) => {
    try { return require('fs').existsSync(cstr(pp)) ? 1 : 0; } catch (e) { return 0; }
  },
  // the spelling dictionary's ignored and learned words (#1523): the Node rig has no page to keep them on
  ux_web_spell_load: () => 0,
  ux_web_spell_save: () => 0,
  ux_web_spell_take: () => -1,
} };
