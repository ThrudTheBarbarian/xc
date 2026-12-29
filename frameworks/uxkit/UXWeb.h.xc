// UXWeb.h.xc — the web backend's host surface (doc/UXKit-WEB-BACKEND.md §0/§2).
//
// The Win32 driver's counterpart of UXWin32.h.xc: every call the wasm module makes
// OUT to the browser, declared once.  Plain externs land in the `env` import
// namespace, which the generated loader backs with globalThis.xccImports.env — the
// browser page supplies a Canvas2D shim, the Node test rig supplies a recording
// stub, and a missing function fails AT CALL TIME (the loader's env is a Proxy),
// so a partial shim runs everything it can — which is what lets the driver grow.
//
// Strings cross as addresses into linear memory; the JS side re-derives its
// Uint8Array view PER CALL — memory.grow detaches cached views, and the design
// doc calls that "the single most likely source of a baffling first bug" (§4).
//
// Colours cross as 8-bit r,g,b triplets: the pen→colour mapping is xtc-side
// (UXCanvasGraphics.penR/G/B), so the JS surface never needs the VDI pen table.

// ── boot / windows ──────────────────────────────────────────────────────────
// ux_boot fills the screen (page canvas) size.  A window is a JS-side handle —
// on the real page an OffscreenCanvas layer, in the Node rig a plain record.
extern i32 ux_boot(i32* w, i32* h);
extern i32 ux_win_create(i32 x, i32 y, i32 w, i32 h);
extern void ux_win_open(i32 h, i32 x, i32 y, i32 w, i32 hh);
extern void ux_win_destroy(i32 h);
extern void ux_win_set_title(i32 h, u8* s);
extern void ux_win_order_front(i32 h);
extern void ux_win_geometry(i32 h, i32* w, i32* hh);
// Commit the window's surface to the visible canvas (worker: OffscreenCanvas
// commit / transfer; Node rig: a counter).  Once per consolidated repaint.
extern void ux_present(i32 h);

// ── drawing (Canvas2D) ──────────────────────────────────────────────────────
// All drawing lands on the CURRENT target, selected once per paint pass —
// mirrors the one-HDC-in-flight model the GDI driver uses (gW32CurHdc).
extern void ux_gfx_target(i32 h);
extern void ux_backdrop(i32 x, i32 y, i32 w, i32 h); // the window's backdrop under the damage (window-local)
extern void ux_clip(i32 x, i32 y, i32 w, i32 h);
extern void ux_clip_end(void);
extern void ux_fill_rect(i32 x, i32 y, i32 w, i32 h, i32 r, i32 g, i32 b, i32 a);
// Canvas2D's clearRect: the rect comes back transparent, whatever was under it.
extern void ux_clear_rect(i32 x, i32 y, i32 w, i32 h);
// ux_clip with rounded corners (a rounded panel's subtree); ux_clip_end pops it.
extern void ux_clip_round(i32 x, i32 y, i32 w, i32 h, i32 r);
// A region of a bitmap in wasm memory, scaled into a rect, with an overall alpha: Canvas2D's
// drawImage(img, sx, sy, sw, sh, dx, dy, dw, dh).  format is UXPIX_*; the host may keep what it builds
// from `data`, keyed by its address, so the bytes must not change once drawn.
// The menu bar, for the page to build as DOM: JSON [{title, items: [{text, checked?, disabled?} |
// {sep:1}]}], len bytes.  A pick comes back through the ring as type 9 (a = title, b = item).
extern void ux_menu_set(u8* json, i32 len);
// A focused text field as a REAL <input> on the page (the worker run loop): 1 if the page will show
// one over (x, y, w, h) of window `win` with this text; its edits come back through the ring (types
// 12-14).  0 where there is no page (the toolkit's own editor carries on).
extern i32 ux_field_overlay_show(i32 win, i32 token, i32 x, i32 y, i32 w, i32 h, u8* text, i32 secure, i32 cap);
extern void ux_field_overlay_hide(i32 token);
extern void ux_web_download(u8* name, u8* mime, u8* bytes, i32 n); // UXWorkspace.openFile: the browser downloads the bytes as name
// UXKit's own file store for UXFileIO on the web (ux_web_browser.js; ux_web_node.js in the Node rig):
// files by path where the module runs; a write handle is downloaded when it is closed.
extern i32 ux_web_file_open(u8* path, u8* mode);
extern i32 ux_web_file_read(i32 handle, u8* buf, u32 n);
extern i32 ux_web_file_write(i32 handle, u8* buf, u32 n);
extern void ux_web_file_close(i32 handle);
extern i32 ux_web_file_size(u8* path);
extern i32 ux_web_bundle_take(i32 id, u8* out, i32 cap); // Foundation Bundle worker bridge: the page's bytes for request id
extern i32 ux_web_open_url(u8* url); // UXWorkspace.openURL: window.open with no opener
// The spelling dictionary's ignored and learned words (#1523): the page keeps them in IndexedDB by
// language.  Load asks for lang's saved list (the page answers through ring type 47), Save keeps the
// whole list (UTF-8, one word per line), Take pulls an answered list into out.  1/0 whether there is
// a page to ask.
extern i32 ux_web_spell_load(i32 id, u8* lang, i32 n);
extern i32 ux_web_spell_save(u8* lang, i32 ln, u8* bytes, i32 n);
extern i32 ux_web_spell_take(i32 id, u8* out, i32 cap);
extern void ux_field_set_placeholder(i32 token, u8* text); // the field's placeholder on the page's <input> ("" none)
// That <input>'s selection in code points, set, and typed over: 1 when the page's input for this token
// answered, 0 when there is none (the toolkit keeps the field's selection then).
extern i32 ux_field_selection(i32 token, i32* start, i32* length);
extern i32 ux_field_set_selection(i32 token, i32 start, i32 length);
extern i32 ux_field_focus(i32 token); // the page's <input> over the field takes the keyboard
extern i32 ux_field_replace_selection(i32 token, u8* text);
extern void ux_field_set_text(i32 token, u8* text);       // text set from code while the page's <input> is up
extern i32 ux_field_text(i32 token, u8* buf, i32 cap);    // the <input>'s text now (UTF-8 bytes), or -1
// The text view (UXTextView) as a contenteditable on the page: ux_web_page.js.
extern i32 ux_tv_available(void);
extern i32 ux_tv_make(i32 win, i32 node, i32 x, i32 y, i32 w, i32 h, i32 hidden);
extern i32 ux_tv_frame(i32 win, i32 node, i32 x, i32 y, i32 w, i32 h, i32 hidden);
extern i32 ux_tv_remove(i32 win, i32 node);
extern i32 ux_tv_set_all(i32 win, i32 node, u8* text, i32 nbytes, i32* runs, i32 nruns);
extern i32 ux_tv_replace(i32 win, i32 node, i32 start, i32 len, u8* text, i32 nbytes, i32* runs, i32 nruns, i32 attrsOnly);
extern void ux_tv_size(i32 win, i32 node, i32* nbytes, i32* nruns);
extern i32 ux_tv_read(i32 win, i32 node, u8* buf, i32 cap, i32* runs, i32 maxRuns);
extern void ux_tv_selection(i32 win, i32 node, i32* start, i32* len);
extern i32 ux_tv_set_selection(i32 win, i32 node, i32 start, i32 len);
extern i32 ux_tv_set_find_marks(i32 win, i32 node, i32* ranges, i32 n, i32 current);
extern i32 ux_tv_test_find_mark(i32 win, i32 node, i32 at);
extern i32 ux_tv_set_typing(i32 win, i32 node, i32 flags, i32 colour, i32 size);
extern i32 ux_tv_focus(i32 win, i32 node);
extern i32 ux_tv_has_focus(i32 win, i32 node); // 1 when the editor is the page's active element
// The byte offset a caret takes at point (x, y) of the editor (-1: not there), and where a caret at
// byte offset `at` is drawn: x, y, height into xyh (1 if filled).  UXTextView.indexAtPoint, caretRectAt.
extern i32 ux_tv_index_at(i32 win, i32 node, i32 x, i32 y);
extern i32 ux_tv_caret_rect(i32 win, i32 node, i32 at, i32* xyh);
extern i32 ux_tv_font(i32 index, u8* name);
extern i32 ux_tv_set_look(i32 win, i32 node, i32 bg, i32 ink, i32 caret, i32 sel, i32 size, i32 mono);
// Sensitive text (UXTextView.setSensitive): no spellcheck, correction, completion or writing suggestions.
extern i32 ux_tv_set_sensitive(i32 win, i32 node, i32 on);
// Read-only (still selectable), and the height its text takes at its width (UXTextView.setEditable, contentHeight).
extern i32 ux_tv_set_editable(i32 win, i32 node, i32 on);
extern i32 ux_tv_set_embedded(i32 win, i32 node, i32 on);
extern i32 ux_tv_set_spelling(i32 win, i32 node, i32 flags);
extern i32 ux_tv_spelling(i32 win, i32 node);
// On-device web spelling (#1523): the editor's misspelled-range highlight.
extern i32 ux_tv_set_spell_marks(i32 win, i32 node, i32* ranges, i32 n);
extern i32 ux_spell_policy(i32 open);
// A shortcut being recorded (1): the page's menus take no key press as a shortcut until 0.
extern i32 ux_menu_suspend(i32 on);
extern i32 ux_tv_test_framed(i32 win, i32 node); // the rigs': 1 with a border or a scroller, 0 with neither
extern i32 ux_tv_set_placeholder(i32 win, i32 node, u8* text);
// Whether the editor reports its caret's edges (UX_TV_EDGE_*, event 30) and leaves an edge key to the
// toolkit: on for a view whose delegate takes them (a document's text block).
extern i32 ux_tv_set_edges(i32 win, i32 node, i32 on);
extern i32 ux_tv_set_tabs(i32 win, i32 node, i32 on);
// A view the toolkit draws took the keyboard (a document's part selected): the focus leaves any editor
// for the drawn canvas, so the keys come to the toolkit, not the editor.
extern i32 ux_tv_focus_drawn(i32 win);
extern i32 ux_tv_content_height(i32 win, i32 node, i32 width);
// The HTML view (UXHTMLView) as a sandboxed <iframe> on the page: ux_web_page.js.  The page's cid:
// parts are staged with ux_html_part before ux_html_load; a link the user clicks comes back through
// the ring (type 24) and its address with ux_html_link.
extern i32 ux_html_make(i32 win, i32 node, i32 x, i32 y, i32 w, i32 h, i32 hidden);
extern i32 ux_html_frame(i32 win, i32 node, i32 x, i32 y, i32 w, i32 h, i32 hidden);
extern i32 ux_html_remove(i32 win, i32 node);
extern void ux_html_part(i32 win, i32 node, u8* url, u8* bytes, i32 n, u8* mime);
extern i32 ux_html_load(i32 win, i32 node, u8* html, i32 nbytes);
// Print a page (UXPrint): made with ux_html_make (window 0, node = the job), its parts staged and loaded,
// then this; the page prints its frame once loaded and pushes ring type 28 (a = the job, b = the result).
extern i32 ux_html_print(i32 win, i32 node, u8* title);
extern i32 ux_html_print_make(i32 job); // the job's frame (window 0), off the visible page; 0 with no page
extern i32 ux_html_link(i32 win, i32 node, u8* buf, i32 cap);
// A modal alert shown by the PAGE (a real browser's worker run loop): 1 if it was handed over (the
// answer comes back through the ring as type 7), 0 where there is no page to show it.
extern i32 ux_web_alert_show(i32 icon, u8* lines, u8* buttons, i32 defaultBtn);
// Files: a page to show the open dialog (the worker run loop), the dialog, and a picked file's
// path once its token has come back through the ring (type 15).
extern i32 ux_web_has_page(void);
extern i32 ux_web_file_open_show(u8* prompt);
extern i32 ux_web_file_take(i32 token, u8* out, i32 cap);
// The colour dialog (the worker run loop): its answer comes back through the ring as type 16.
extern i32 ux_web_color_show(i32 r, i32 g, i32 b);
// The window's content as it is on screen: GL views and the 2-D layer, composed (UXWindow.snapshot).
extern i32 ux_web_snapshot(i32 handle, i32 x, i32 y, i32 w, i32 h, u32* out);
extern i32 ux_offscreen_begin(i32 w, i32 h);
extern void ux_offscreen_clip(i32 x, i32 y, i32 w, i32 h);
extern i32 ux_offscreen_end(u32* out);
// Accessibility: the window's readable items as JSON [{x, y, w, h, role, label, desc, roledesc, level}]
// (frames in the window, the window at ox, oy on the canvas), for the page's ARIA layer over the
// canvas; and words for its live region.
extern void ux_web_acc(i32 handle, i32 ox, i32 oy, u8* json);
// The window's tooltip regions, [{x,y,w,h,t}] in its own coordinates (ox, oy its origin on the canvas):
// the page sets the canvas's title to the words of the region under the pointer.
extern void ux_web_tips(i32 handle, i32 ox, i32 oy, u8* json);
extern void ux_web_announce(u8* text);
// A popup button's list, for the page to show at the button: JSON {token, x, y, w, selected,
// items: [title...]}.  A pick comes back through the ring as type 10 (a = token, b = item).
extern void ux_popup_open(u8* json, i32 len);
// One item's state: what 0 = ticked, 1 = enabled; on 0/1.
extern void ux_menu_state(i32 t, i32 j, i32 what, i32 on);
// One item's new title (UXMenuItem.setTitle).
extern void ux_menu_title(i32 t, i32 j, u8* title);
// The page's full screen (UXWindow.setFullScreen): 1 enter, 0 leave.  A browser allows it only during a
// click's or key's activation, so it works from a menu item or a key, not from a timer.
extern void ux_win_fullscreen(i32 on);
// A sound: 16-bit mono PCM at rate, played by its own source node (1 = started).
extern i32 ux_audio_play(i16* pcm, i32 frames, i32 rate);
// The application's icon: the page's favicon (1 = set).
extern i32 ux_app_set_icon(u8* data, i32 w, i32 h, i32 format);
extern void ux_draw_pixels(u8* data, i32 w, i32 h, i32 format, i32 sx, i32 sy, i32 sw, i32 sh,
                           i32 dx, i32 dy, i32 dw, i32 dh, i32 alpha);
extern void ux_fill_circle(i32 cx, i32 cy, i32 rad, i32 r, i32 g, i32 b);
extern void ux_draw_line(i32 x0, i32 y0, i32 x1, i32 y1, i32 r, i32 g, i32 b);
extern void ux_fill_poly(i16* xy, i32 n, i32 r, i32 g, i32 b, i32 a);
extern void ux_fill_poly_fx(i32* xy, i32 n, i32 r, i32 g, i32 b, i32 a); // vertices in 1/16 px
// The UXSTROKE_* op run, walked JS-side into one Path2D + stroke() — Canvas2D
// strokes real cubics with joins/caps, and dashes with setLineDash, so the web
// answers strokesNatively and dashesNatively true.  `dash`/`ndash`/`phase` is the
// on/off run in device pixels and the offset into it (ndash 0 = solid); setLineDash
// restarts that offset at every subpath, which is the rule the seam promises.
// `a` is the straight 0..255 alpha; Canvas2D blends it source-over.  `width` is in device pixels
// and may be fractional (lineWidth is a double), so a 1.536-px border is a 1.536-px border.
extern void ux_stroke_ops(i32* ops, i32 n, double width, i32 cap, i32 join,
                          i32* dash, i32 ndash, i32 phase, i32 r, i32 g, i32 b, i32 a);
extern void ux_draw_text(u8* s, i32 x, i32 y, u8* family, i32 size, i32 bold, i32 italic,
                         i32 r, i32 g, i32 b, i32 a);
// Text at a numeric CSS weight (400/600/700) — the shorthand takes it straight, so a semibold
// label is a real semibold and not a bold.
extern void ux_draw_text_weight(u8* s, i32 x, i32 y, u8* family, i32 size, i32 weight, i32 italic,
                                i32 r, i32 g, i32 b, i32 a);
// A themed 9-slice: `slice` names an ImageBitmap the page preloaded (Aristo
// assets).  The Node rig and a theme-less page fill a grey stand-in.
extern void ux_draw_theme(u8* slice, i32 x, i32 y, i32 w, i32 h);
// A 1px control border (the stand-in for Win32's DrawEdge on the fallback
// button/field/table boxes) — one import instead of four lines per box.
extern void ux_stroke_rect_edges(i32 x, i32 y, i32 w, i32 h);
// ctx.measureText — real shaped-width measurement, the thing UXTextLayout needs
// to agree with what drawTextFont later paints.
extern i32 ux_text_width(u8* s, u8* family, i32 size, i32 bold, i32 italic);
// The same measure at a numeric weight — the face the DW call above would paint in.
extern i32 ux_text_width_weight(u8* s, u8* family, i32 size, i32 weight, i32 italic);
// The face's ascent: how far below the y a drawText places the line the baseline sits (the shim
// paints with textBaseline 'top', so this is fontBoundingBoxAscent).
extern i32 ux_text_ascent(u8* family, i32 size, i32 weight, i32 italic);

// ── GL (WebGL2) ─────────────────────────────────────────────────────────────
// The SURFACE is a canvas the host owns: the driver asks for one at realization
// and asks the host to set the viewport and to present.  All four are no-ops
// where the host has no GL, so a GL view falls back to drawRect by the seam's
// own rule rather than by a special case.
//
// The ENTRY POINTS are NOT here.  The renderer declares glCreateShader and the
// rest itself and the loader binds them to host imports — the link IS the
// loader, exactly as on Apple.  That is not a shortcut but a constraint: on wasm
// a pointer to an import is not a callable funcref (calling one traps with
// "null function or function signature mismatch"), so glProc cannot hand them
// out and the renderer must not ask it to.  See UXWebDriver.glProc.
extern void ux_gl_create(i32 h, i32 node, i32 x, i32 y, i32 w, i32 hh);
extern i32  ux_gl_make_current(i32 h, i32 node);
extern i32  ux_gl_drawable(i32 h, i32 node, i32* pw, i32* ph);       // a GL view's canvas size in pixels
extern i32  ux_gl_read(i32 h, i32 node, u32* out, i32 pw, i32 ph);  // its last frame, top-down 0xAARRGGBB
extern void ux_gl_viewport(i32 h, i32 node);
extern void ux_gl_present(i32 h, i32 node);

// ── time / zone ─────────────────────────────────────────────────────────────
// nowMs maps to the loader's own time_ms (already in the base env).
extern i32 time_ms(void);
extern void ux_now_utc(i32* out7);
extern i32 ux_tz_offmin(void);

// ── persistent settings (localStorage) ──────────────────────────────────────
extern i32 ux_setting_get(u8* domain, u8* key, u8* out, i32 cap);
extern i32 ux_setting_set(u8* domain, u8* key, u8* value);
extern i32 ux_setting_remove(u8* domain, u8* key);

// ── the run-loop seam (the loader's third role) ────────
// Provided by the generated loader ONLY in Worker mode (or by a test harness
// that owns a ring): 8-i32 events [type,a,b,...], type 1/2/3 mouse down/up/
// move (a=x, b=y, c=button), 4/5 key down/up (a=keyCode).  _xt_ring_wait
// blocks — the whole reason the module runs in a Worker (§3).
extern i32 _xt_ring_wait(i32 timeoutMs);
extern i32 _xt_ring_read(i32* ev8);
extern i32 _xt_req_block(i32 kind, i32 a, i32 b, i32 c);
