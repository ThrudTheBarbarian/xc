// UXAppKitDriver.xc — the AppKit realization of UXViewDriver.  The sibling of UXWin32Driver: it
// implements the SAME neutral interface, so the neutral toolkit (UXView/UXWindow/UXViewTree/the
// widgets) runs native on macOS unchanged.
//
// Like the Win32 driver it keeps its own SHADOW TREE (a flat node array with parent/sibling links)
// and walks it for painting and hit-testing — that logic is backend-neutral and shared in shape
// with UXWin32Driver.  What is AppKit-specific goes through libUXAppKit.m (the shim owns every
// NSRect): NSApplication/NSWindow, a flipped UXDrawView whose drawRect: is the paint seam, and an
// NSGraphicsContext drawing vocabulary (UXCocoaGraphics).
//
// Events, menus, alerts, scrolling, tables/outlines, the native open/colour/font panels and the
// whole window chrome are live here now: the title, the subtitle (NSWindow.subtitle), the modified
// dot (documentEdited) and the title-bar icon (representedURL — the proxy icon of the document the
// window stands for).  The AES's info LINE has no macOS counterpart and is the one chrome call that
// is deliberately empty.  The toolkit's own file-panel ops (listDir/fileDelete/...) are unused for
// the same reason: macOS presents NSOpenPanel.
// The system frameworks the driver and its Objective-C shim (libUXAppKit.m) use: imported, a
// framework is linked, so neither a program nor libUXKit names them on the command line.
#import <Cocoa>
#import <OpenGL>
#import <QuartzCore>
#import "UXViewDriver.xc"
#import "UXMenu.xc"        // uxMenuWillOpen / uxMenuPicked: the menu hooks this driver calls
#import "UXAuthSession.xc" // ux_auth_finished: the shim ends a sign-in through it
#import "UXNotifier.xc"
#import "UXCamera.xc"   // ux_camera_event: the shim's frames and refusals
#import "UXBackgroundRefresh.xc" // ux_bg_run: the shim runs a refresh through it    // ux_notify_permission / ux_notify_opened: the shim answers through them
#import "UXGeometry.xc"
#import "UXGraphics.xc"
#import "UXCocoaGraphics.xc"
#import "UXEvent.xc"
#import "UXApplication.xc"      // interactive mode drives the toolkit's dispatch under [NSApp run]
#import "UXTableView.xc"        // a native NSTableView overlay reads its data straight from this
#import "UXOutlineView.xc"      // a native NSOutlineView overlay reads the item tree from this
#import "UXControl.xc"          // UXCheckbox / UXRadioButton — read toggle state for native check/radio
#import "UXSlider.xc"           // a native NSSlider overlay reads/writes this widget's value
#import "UXPopUpButton.xc"      // a native NSPopUpButton overlay reads its items + selection
#import "UXStepper.xc"          // a native NSStepper overlay
#import "UXSegmentedControl.xc" // a native NSSegmentedControl overlay
#import "UXProgressBar.xc"      // a native NSProgressIndicator overlay
#import "UXToolbar.xc"          // realized as a native NSToolbar (window chrome), not a subview
#import "UXTextView.xc"         // a native NSTextView in an NSScrollView
#import "UXHTMLView.xc"         // a sandboxed WKWebView
#import "UXPrint.xc"            // printing, through the same sandboxed web view
#import "UXLibc.xc"

// The shim (libUXAppKit.m).  Primitive signatures only — no NSRect crosses into xtc.
void ux_ak_boot(void);
void ux_ak_window_make_sheet(i32 handle, i32 parent);
void ux_ak_window_make_popover(i32 handle, i32 parent, i32 x, i32 y, i32 w, i32 h, i32 edge);
void ux_ak_set_popover_hook(pointer fn);
i32 ux_ak_auth_start(i32 handle, u8* url, u8* scheme, i32 ephemeral, pointer sess);
void ux_ak_auth_cancel(pointer sess);
void ux_ak_set_auth_hook(pointer fn);
void ux_ak_set_notify_hooks(pointer answer, pointer opened);
void ux_ak_set_camera_hook(pointer fn);
i32 ux_ak_camera_open(i32 facing);
i32 ux_ak_camera_frame(u8* buf, i32 cap, i32* w, i32* h);
void ux_ak_camera_close(void);
void ux_ak_set_bg_hook(pointer fn);
i32 ux_ak_bg_start(u8* ident, i32 secs, pointer peer);
void ux_ak_bg_done(pointer peer, i32 ok);
void ux_ak_bg_stop(u8* ident);
void ux_ak_notify_boot(void);
i32 ux_ak_notify_permission(void);
i32 ux_ak_notify_request(void);
i32 ux_ak_notify_post(u8* ident, u8* title, u8* body);
void ux_ak_notify_remove(u8* ident);
i32 ux_ak_notify_badge(i32 n);
i32 ux_ak_open_file(u8* path);
i32 ux_ak_open_url(u8* url);
void ux_ak_set_notify_action_hook(pointer fn);
i32 ux_ak_notify_supports_actions(void);
i32 ux_ak_notify_category(u8* ident, u8* spec);
i32 ux_ak_notify_post_category(u8* ident, u8* title, u8* body, u8* category);
i32 ux_ak_window_create(i32 x, i32 y, i32 w, i32 h);
i32 ux_ak_display_list(i32* out, i32 cap);
i32 ux_ak_window_create_cover(i32 x, i32 y, i32 w, i32 h, i32 display);
void ux_ak_window_open_cover(i32 handle);
i32 ux_ak_window_test_cover(i32 handle);
i64 ux_ak_idle_seconds(void);
i32 ux_ak_window_snapshot(i32 handle, i32 x, i32 y, i32 w, i32 h, u32* out);
void ux_ak_window_set_content(i32 handle, pointer fn, pointer ud);
void ux_ak_window_open(i32 handle);
void ux_ak_window_front(i32 handle);
void ux_ak_window_set_visible(i32 handle, i32 on);
void ux_ak_window_set_state(i32 handle, i32 state);
void ux_ak_window_set_fullscreen(i32 handle, i32 on);
i32 ux_ak_window_fullscreen(i32 handle);
i32 ux_ak_window_set_toolbar_visible(i32 handle, i32 on);
i32 ux_ak_window_toolbar_visible(i32 handle);
i32 ux_ak_window_set_private(i32 handle, i32 on);
i32 ux_ak_window_test_private(i32 handle);
i32 ux_ak_window_state(i32 handle);
i32 ux_ak_open_panel(u8* prompt, u8* startDir, u8* out, i32 outCap);
i32 ux_ak_save_panel(u8* prompt, u8* startDir, u8* defaultName, u8* out, i32 outCap);
i32 ux_ak_color_panel(i32 r, i32 g, i32 b, i32* outR, i32* outG, i32* outB);
i32 ux_ak_font_panel(u8* inFamily, i32 inSize, i32 inBold, i32 inItalic, u8* outFamily, i32 outCap, i32* outSize, i32* outBold, i32* outItalic);
void ux_ak_window_close(i32 handle);
void ux_ak_window_set_title(i32 handle, u8* s);
void ux_ak_window_set_subtitle(i32 handle, u8* s);  // NSWindow.subtitle (macOS 11+)
void ux_ak_window_set_modified(i32 handle, i32 on); // the dot in the close button
void ux_ak_window_set_icon(i32 handle, u8* s);      // NSWindow.representedURL — the proxy icon
i32 ux_ak_app_set_icon(u8* data, i32 w, i32 h, i32 fmt); // the Dock tile
i32 ux_ak_audio_play(i16* pcm, i32 frames, i32 rate); // NSSound
i32 ux_ak_window_modified(i32 handle);              // read-back, for tests
i32 ux_ak_window_subtitle(i32 handle, u8* out, i32 cap);
i32 ux_ak_window_icon(i32 handle, u8* out, i32 cap);
i32 ux_ak_last_mouse_win(void); // the window the headless pump's last mouse event was for
i32 ux_ak_pointer_window(i32* x, i32* y);              // the app's window under the pointer, and the point in it
i32 ux_ak_test_warp_pointer(i32 handle, i32 x, i32 y);  // tests: move the pointer into a window
i32 ux_ak_test_window_at(i32 handle, i32 x, i32 y, i32* ox, i32* oy); // tests: the window under a window's point
void ux_ak_window_invalidate(i32 handle);
i32 ux_ak_native_count(void);
void ux_ak_content_size(i32 handle, i32 w, i32 h); // scrolling: document-view extent + set offset
void ux_ak_set_scroll(i32 handle, i32 x, i32 y);
void ux_ak_table_select(i32 handle, i32 node, i32* rows, i32 n); // model selection -> NSTableView
void ux_ak_content_geometry(i32 handle, i32* w, i32* h);         // the window's current content-area size
i32 ux_ak_next_event(i32 timeoutMs, i32* kind, i32* x, i32* y, i32* key);
void ux_ak_post_click(i32 handle, i32 tx, i32 ty); // tests: simulate the OS delivering a click
void ux_ak_post_key(i32 ch);                       // tests: simulate a keystroke
void ux_ak_post_resize(i32 handle, i32 w, i32 h);  // tests: simulate the user resizing a window
void ux_ak_post_quit(void);                        // tests: end the run loop
void ux_ak_set_interactive(i32 on);                // GUI mode: show windows, block on real events
i32 ux_ak_interactive(void);
i32 ux_ak_capture(void); // capture booth: native controls realized, no window shown
void ux_ak_set_capture(i32 on);
void ux_ak_close_after_ms(i32 ms);
i32 ux_ak_gl_backing(pointer peer, i32* out4);
i32 ux_ak_gl_read(pointer peer, u32* out, i32 pw, i32 ph);
bool gAKHeadless; // UXApplication.setHeadless(true) was asked for
void ux_ak_run(void); // interactive: [NSApp run] owns the loop
i32 ux_ak_quit(void); // nonzero once the close box was hit
void ux_ak_stop(void);
void ux_ak_menu_item_key(pointer sub, i32 tag, i32 key, i32 shift);
void ux_ak_menu_item_keymods(pointer sub, i32 tag, i32 key, i32 mods);
void ux_ak_menu_set_keymods(pointer bar, i32 tag, i32 key, i32 mods);
void ux_ak_menu_suspend(i32 on);
void ux_ak_set_dispatch(pointer fn);
void ux_ak_set_file_drop(pointer fn); // files dropped on a window: xgAKFileDrop
void ux_ak_set_item_drop(pointer fn); // a table row dropped on a window: xgAKItemDrop
void ux_ak_set_item_hover(pointer fn); // a table row dragged over a window: xgAKItemHover
void ux_ak_set_file_hover(pointer fn); // files dragged over a window: xgAKFileHover
void ux_ak_set_row_drag_began(pointer fn); // a native table starts dragging a row: xgAKRowDragBegan
i32 ux_ak_textview_index_at(i32 handle, i32 node, i32 x, i32 y);
i32 ux_ak_textview_caret_rect(i32 handle, i32 node, i32 index, i32* x, i32* y, i32* h);
i32 ux_ak_test_textview_takes_files(i32 handle, i32 node);
void ux_ak_set_table_drag_hook(pointer fn);
void ux_ak_set_table_cell_hooks(pointer drawn, pointer drawcell, pointer height);
void ux_ak_set_table_acc_hook(pointer fn);
void ux_ak_set_table_swipe_hooks(pointer count, pointer title, pointer color, pointer style, pointer chose);
void ux_ak_set_table_menu_hooks(pointer menu, pointer key);
void ux_ak_set_table_key_hook(pointer fn);
void ux_ak_table_scroll_to_row(i32 handle, i32 node, i32 row);
i32 ux_ak_menu_popup(i32 handle, pointer titles, pointer flags, i32 n, i32 x, i32 y);
void ux_ak_set_outline_drag_hook(pointer fn);
pointer ux_ak_outline_item_at(i32 handle, i32 node, i32 x, i32 y);
void ux_ak_window_line(i32 handle, i32 on, i32 x0, i32 y0, i32 x1, i32 y1, i32 hx, i32 hy, i32 hw, i32 hh);
// The native text view (UXTextView): an NSTextView in an NSScrollView.
void ux_ak_make_textview(i32 handle, i32 node, i32 x, i32 y, i32 w, i32 h);
void ux_ak_textview_set_embedded(i32 handle, i32 node, i32 on);
void ux_ak_textview_set_spelling(i32 handle, i32 node, i32 flags);
i32 ux_ak_textview_spelling(i32 handle, i32 node);
i32 ux_ak_textview_spell_command(i32 handle, i32 node, i32 cmd);
i32 ux_ak_test_textview_spell_marks(i32 handle, i32 node);
void ux_ak_textview_set_hooks(pointer changed, pointer selected);
void ux_ak_textview_set_edge_hook(pointer fn);
void ux_ak_textview_set_click_hook(pointer fn); // a click in a read-only text view: its byte offset
void ux_ak_make_htmlview(i32 handle, i32 node, i32 x, i32 y, i32 w, i32 h);
void ux_ak_htmlview_warm(void);
void ux_ak_htmlview_load(i32 handle, i32 node, u8 * html, i32 nbytes);
i32 ux_ak_htmlview_ready(i32 handle, i32 node);
void ux_ak_htmlview_text(i32 handle, i32 node, u8 * text, i32 nbytes);
i32 ux_ak_htmlview_eval(i32 handle, i32 node, u8* expr, u8* out, i32 cap);
void ux_ak_htmlview_set_hooks(pointer resource, pointer link);
void ux_ak_print_set_hook(pointer done);
i32 ux_ak_print_html(i32 job, u8* html, i32 nbytes, u8* title, u8* pdfPath);
i32 ux_ak_print_image(i32 job, u8* rgba, i32 w, i32 h, u8* title, u8* pdfPath);
void ux_ak_htmlview_reply(pointer reply, u8 * bytes, i32 n, u8 * mime);
i32 ux_ak_has_webkit(void);
void ux_ak_textview_set_all(i32 handle, i32 node, u8* text, i32 nbytes, i32* runs, i32 nruns);
void ux_ak_textview_replace(i32 handle, i32 node, i32 start, i32 len, u8* text, i32 nbytes, i32* runs, i32 nruns,
                            i32 attrsOnly);
void ux_ak_textview_size(i32 handle, i32 node, i32* nbytes, i32* nruns);
i32 ux_ak_textview_read(i32 handle, i32 node, u8* buf, i32 cap, i32* runs, i32 maxRuns);
void ux_ak_textview_selection(i32 handle, i32 node, i32* start, i32* len);
void ux_ak_textview_set_selection(i32 handle, i32 node, i32 start, i32 len);
void ux_ak_textview_set_find_marks(i32 handle, i32 node, i32* ranges, i32 n, i32 current);
i32 ux_ak_test_textview_mark_at(i32 handle, i32 node, i32 at);
i32 ux_ak_textview_undo(i32 handle, i32 node, i32 what);
void ux_ak_textview_set_typing(i32 handle, i32 node, i32 flags, i32 colour, i32 size);
void ux_ak_text_font_name(i32 index, u8* name);
i32 ux_ak_text_font_families(u8* buf, i32 cap);
void ux_ak_textview_set_editable(i32 handle, i32 node, i32 on);
void ux_ak_textview_set_placeholder(i32 handle, i32 node, u8* text);
void ux_ak_textview_set_native_undo(i32 handle, i32 node, i32 on);
i32 ux_ak_textview_content_height(i32 handle, i32 node, i32 width);
void ux_ak_textview_focus(i32 handle, i32 node);
i32 ux_ak_textview_has_focus(i32 handle, i32 node);
void ux_ak_textview_set_look(i32 handle, i32 node, i32 bg, i32 ink, i32 caret, i32 sel, i32 size, i32 mono);
void ux_ak_textview_sensitive(i32 handle, i32 node, i32 on);
void ux_ak_set_field_sensitive(i32 handle, i32 node, i32 on);
void ux_ak_window_set_min_size(i32 handle, i32 w, i32 h);
void ux_ak_acc_control(i32 handle, i32 node, i32 role, u8* label, u8* hint, u8* value, u8* roleDesc);
void ux_ak_acc_begin(i32 handle);
void ux_ak_acc_hide(i32 handle, i32 node);
void ux_ak_acc_element(i32 handle, i32 x, i32 y, i32 w, i32 h, i32 role, u8* label, u8* hint, u8* value, u8* roleDesc);
void ux_ak_acc_end(i32 handle);
void ux_ak_acc_announce(i32 handle, u8* text);
i32 ux_ak_window_set_frame(i32 handle, i32 x, i32 y, i32 w, i32 h);     // register the toolkit event forwarder
void ux_ak_set_turn_hook(pointer fn, i32 ms); // the frame clock: the display link, or a timer for a slow tick
void ux_ak_set_posted_hook(pointer fn); // posted work: fn runs on the main queue after a wake
void ux_ak_wake_posted(void);           // any thread
void ux_ak_set_busy(i32 on, u8* reason); // an NSProcessInfo activity
void ux_ak_set_control_fire(pointer fn); // register the control-click -> action forwarder
pointer ux_ak_menu_new(void);
pointer ux_ak_menu_add_submenu(pointer sub, u8* title, i32 tag, i32 disabled);
pointer ux_ak_menu_add_title(pointer bar, u8* title);
void ux_ak_menu_watch(pointer menu, i32 t);
void ux_ak_set_menu_open_hook(pointer fn);
void ux_ak_menu_add_item(pointer sub, u8* text, i32 tag, i32 checked, i32 disabled, i32 sep);
void ux_ak_menu_set_main(pointer bar);
void ux_ak_menu_check(pointer bar, i32 tag, i32 on);
void ux_ak_menu_enable(pointer bar, i32 tag, i32 on);
void ux_ak_menu_set_title(pointer bar, i32 tag, u8* title);
void ux_ak_test_menu_title(pointer bar, i32 tag, u8* out, i32 cap);
void ux_ak_appearance_watch(pointer fn);
i32 ux_ak_font_panel_show(u8* family, i32 size, i32 bold, i32 italic, pointer chose); // the modeless font panel
void ux_ak_font_panel_set(u8* family, i32 size, i32 bold, i32 italic);
i32 ux_ak_font_panel_visible();
void ux_ak_test_font_panel_pick(u8* family, i32 size, i32 bold, i32 italic);
i32 ux_ak_color_panel_show(i32 rgb, pointer chose);                                  // the modeless colour panel
void ux_ak_color_panel_set(i32 rgb);
i32 ux_ak_color_panel_visible();
void ux_ak_test_color_panel_pick(i32 rgb);
void ux_ak_motion_watch(pointer fn);   // the reduce-motion setting changed: fn() (uxReducedMotionChanged)
i32 ux_ak_reduced_motion(void);        // NSWorkspace's accessibilityDisplayShouldReduceMotion
void ux_ak_set_app_appearance(i32 mode);
void ux_ak_set_reopen_hook(pointer fn);
void ux_ak_set_quit_hook(pointer fn);   // AppKit asks whether the app may end: uxAskQuit
void ux_ak_quit_reply(i32 ok);          // ...and the later answer
i32 ux_ak_test_should_terminate(i32 reason);
// status items (UXStatusItem) and opening at login (UXLoginItem)
void ux_ak_set_status_hook(pointer fn);
i32 ux_ak_status_create();
void ux_ak_status_image(i32 id, u32* px, i32 w, i32 h, i32 tmpl);
void ux_ak_status_title(i32 id, u8* t);
void ux_ak_status_tooltip(i32 id, u8* t);
void ux_ak_toolbar_tip(i32 tag, u8* tip);
void ux_ak_toolbar_set_enabled(i32 handle, i32 tag, i32 on);
i32 ux_ak_test_toolbar_item_enabled(i32 handle, i32 tag);
i32 ux_ak_test_toolbar_item_tip(i32 handle, i32 tag, u8* buf, i32 cap);
void ux_ak_tips_begin(i32 handle);
void ux_ak_tip(i32 handle, i32 node, i32 x, i32 y, i32 w, i32 h, u8* text);
i32 ux_ak_test_tip_rects(i32 handle, u8* buf, i32 cap);
i32 ux_ak_test_control_tip(i32 handle, i32 node, u8* buf, i32 cap);
void ux_ak_status_acc_label(i32 id, u8* t);
void ux_ak_status_visible(i32 id, i32 on);
void ux_ak_status_remove(i32 id);
i32 ux_ak_status_menu(i32 id, pointer titles, pointer flags, i32 n);
i32 ux_ak_login_state();
i32 ux_ak_login_set(i32 on);
i32 ux_ak_appearance_is_dark(void);
void ux_ak_menu_role(pointer bar, i32 titleOrd, i32 tag, u8* role);
i32 ux_ak_alert(i32 icon, u8* lines, u8* buttons, i32 defaultBtn);
// Native controls (interactive): real NSButton/NSTextField subviews overlaying the shadow tree.
i32 ux_ak_has_control(i32 handle, i32 node);
void ux_ak_node_gone(i32 handle, i32 node);
void ux_ak_make_button(i32 handle, i32 node, i32 x, i32 y, i32 w, i32 h, u8* title);
void ux_ak_set_control_clip(i32 handle, i32 node, i32 x, i32 y, i32 w, i32 h, i32 on);
void ux_ak_button_set_quiet(i32 handle, i32 node, i32 on);
i32 ux_ak_test_button_quiet(i32 handle, i32 node);
void ux_ak_test_control_clip(i32 handle, i32 node, i32* x, i32* y, i32* w, i32* h);
void ux_ak_make_check(i32 handle, i32 node, i32 x, i32 y, i32 w, i32 h, u8* title, i32 flags); // flags: bit0=checked, bit1=radio (8 args: bug 017)
void ux_ak_set_control_check(i32 handle, i32 node, i32 on);
void ux_ak_set_control_align(i32 handle, i32 node, i32 a); // label/field text alignment
void ux_ak_set_label_style(i32 handle, i32 node, i32 wraps, i32 style); // UXLabel.setWraps / setTextStyle
void ux_ak_note_control_frame(i32 handle, i32 node, i32 x, i32 y, i32 w, i32 h);
void ux_ak_set_control_frame_if_moved(i32 handle, i32 node, i32 x, i32 y, i32 w, i32 h);
void ux_ak_set_label_style(i32 handle, i32 node, i32 wraps, i32 style); // UXLabel.setWraps / setTextStyle
i32 ux_ak_control_align(i32 handle, i32 node);             // ...and what it actually is
void ux_ak_make_field(i32 handle, i32 node, i32 x, i32 y, i32 w, i32 h, u8* buf, i32 cap, i32 secure);
void ux_ak_update_field(i32 handle, i32 node);
i32 ux_ak_offscreen_begin(i32 w, i32 h);
void ux_ak_offscreen_clip(i32 x, i32 y, i32 w, i32 h);
i32 ux_ak_offscreen_end(u32* out);
void ux_ak_make_label(i32 handle, i32 node, i32 x, i32 y, i32 w, i32 h, u8* text);
void ux_ak_set_label_text(i32 handle, i32 node, u8* text);
void ux_ak_set_control_frame(i32 handle, i32 node, i32 x, i32 y, i32 w, i32 h);
void ux_ak_set_control_enabled(i32 handle, i32 node, i32 on);
i32 ux_ak_control_enabled(i32 handle, i32 node);
i32 ux_ak_control_check(i32 handle, i32 node); // the toggle's ACTUAL state; -1 = no control
i32 ux_ak_control_frame(i32 handle, i32 node, i32* x, i32* y, i32* w, i32* h);
void ux_ak_set_control_hidden(i32 handle, i32 node, i32 on);
void ux_ak_set_control_autoresize(i32 handle, i32 node, i32 mask); // springs & struts (live resize)
// Native NSTableView (interactive): make one bound to the peer UXTableView, and reload its data.
// The shim pulls rows/columns/selection through the hooks registered by ux_ak_set_table_hooks.
void ux_ak_make_table(i32 handle, i32 node, i32 x, i32 y, i32 w, i32 h, pointer peer);
void ux_ak_table_set_alternating(i32 handle, i32 node, i32 on);
void ux_ak_table_reload(i32 handle, i32 node);
void ux_ak_set_table_hooks(pointer rows, pointer cell, pointer cols, pointer title, pointer width,
                           pointer multi, pointer selectset);
// Native NSOutlineView (interactive): a TREE bound to the peer UXOutlineView, driven by item hooks.
void ux_ak_make_outline(i32 handle, i32 node, i32 x, i32 y, i32 w, i32 h, pointer peer);
void ux_ak_outline_reload(i32 handle, i32 node);
void ux_ak_set_outline_hooks(pointer children, pointer child, pointer expandable, pointer value, pointer didexpand);
void ux_ak_set_sourcelist_hooks(pointer isSourceList, pointer badge, pointer group, pointer icon);
void ux_ak_set_outline_expanded_hook(pointer fn);
// The NSTextField's controlTextDidChange: calls this (handle, node) after syncing the buffer.
void ux_ak_set_field_hooks(pointer changed);
// The same delegate's controlTextDidEndEditing with a RETURN movement: the field's onSubmit.
void ux_ak_set_field_submit_hooks(pointer submitted);
void ux_ak_set_field_end_hooks(pointer ended);
void ux_ak_set_field_begin_hooks(pointer began);
void ux_ak_set_field_key_hooks(pointer key);
i32 ux_ak_field_get_selection(i32 handle, i32 node, i32* start, i32* length);
i32 ux_ak_field_set_selection(i32 handle, i32 node, i32 start, i32 length);
i32 ux_ak_field_set_text(i32 handle, i32 node, u8* text);
i32 ux_ak_field_replace_selection(i32 handle, i32 node, u8* text);
void ux_ak_set_field_placeholder(i32 handle, i32 node, u8* text); // -> NSTextField placeholderString
// Native NSScrollView over a generic scroll view: its document view draws the scroll's subtree.
void ux_ak_make_scroll(i32 handle, i32 node, i32 x, i32 y, i32 w, i32 h, i32 contentH, pointer sv);
void ux_ak_scroll_reload(i32 handle, i32 node, i32 contentH);
void ux_ak_scroll_set(i32 handle, i32 node, i32 px); // drive it from the toolkit
i32 ux_ak_scroll_get(i32 handle, i32 node);          // ...and read where it ended up
void ux_ak_set_scroll_content(pointer fn);
// A native scroll view's rounding and edge (UXScrollView.setCornerRadius / setBorderRGB); rgb -1 = no edge.
void ux_ak_scroll_style(i32 handle, i32 node, i32 radius, i32 rgb);
// A transparency layer over (x,y,w,h) of the current 2-D context, and its end: a self-surface
// view's own layer inside the one surface (see drawOne).
void ux_ak_layer_begin(i32 x, i32 y, i32 w, i32 h);
// A clip to (x,y,w,h) of the current 2-D context, and its pop: a view's drawing stays in its frame.
void ux_ak_clip_push(i32 x, i32 y, i32 w, i32 h);
void ux_ak_clip_pop();
// The same push, with rounded corners (a rounded panel's subtree): popped by ux_ak_clip_pop.
void ux_ak_clip_round(i32 x, i32 y, i32 w, i32 h, i32 r);
void ux_ak_layer_end();
// Move a native control into the document view of a scroll view it is inside, so it scrolls and
// clips with the scroll (ax,ay is the control's absolute origin; setFrame 0 leaves it to AppKit).
void ux_ak_reparent_to_scroll(i32 handle, i32 node, i32 scrollNode, i32 ax, i32 ay, i32 aw, i32 ah, i32 setFrame);
i32 ux_ak_drag_next(i32* x, i32* y);
i32 ux_ak_drag_next_within(i32* x, i32* y, i32 ms); // 2: nothing within ms
i32 ux_ak_modifiers(void);
i32 ux_ak_wheel_dx(void); // the dispatched wheel's horizontal delta, DOM sense // the modifier keys held now, as UX_MOD_*
// The input shield (UXKindShield): a real NSView above the controls, so a click on a
// design surface reaches the toolkit instead of pressing the button under it.
void ux_ak_make_shield(i32 handle, i32 x, i32 y, i32 w, i32 h, i32 hidden);
void ux_ak_raise_shield(i32 handle);
i32 ux_ak_has_shield(i32 handle); // one modal drag-track step (split divider): 1 = dragging, 0 = up
// Native value controls (slider/stepper/popup/segmented): a value-changed callback carries the number.
void ux_ak_set_value_changed(pointer fn);
void ux_ak_make_slider(i32 handle, i32 node, i32 x, i32 y, i32 w, i32 h, i32 lo, i32 hi, i32 val);
void ux_ak_set_slider_value(i32 handle, i32 node, i32 val);
void ux_ak_make_popup(i32 handle, i32 node, i32 x, i32 y, i32 w, i32 h);
void ux_ak_popup_add_item(i32 handle, i32 node, u8* title);
void ux_ak_popup_clear(i32 handle, i32 node);
i32 ux_ak_popup_item_count(i32 handle, i32 node);
void ux_ak_popup_select(i32 handle, i32 node, i32 i);
void ux_ak_make_stepper(i32 handle, i32 node, i32 x, i32 y, i32 w, i32 h, i32 lo, i32 hi, i32 step, i32 wraps, i32 val);
void ux_ak_set_stepper_value(i32 handle, i32 node, i32 val);
void ux_ak_make_segmented(i32 handle, i32 node, i32 x, i32 y, i32 w, i32 h, i32 nseg);
void ux_ak_seg_reset(i32 handle, i32 node, i32 nseg);
void ux_ak_seg_set_label(i32 handle, i32 node, i32 seg, u8* label);
void ux_ak_seg_select(i32 handle, i32 node, i32 seg);
void ux_ak_make_progress(i32 handle, i32 node, i32 x, i32 y, i32 w, i32 h);
void ux_ak_set_progress(i32 handle, i32 node, i32 mille, i32 indeterminate);
void ux_ak_toolbar_begin(i32 handle, i32 node); // build a native NSToolbar (window chrome)
void ux_ak_toolbar_add(i32 handle, i32 node, i32 tag, u8* label, i32 type);
void ux_ak_toolbar_symbol(i32 tag, u8* sym);
void ux_ak_toolbar_pixels(i32 tag, u32* argb, i32 w, i32 h);
void ux_ak_toolbar_install(i32 handle, i32 node);
void ux_ak_toolbar_options(i32 selectable, i32 preference);
void ux_ak_toolbar_select(i32 handle, i32 tag);
void ux_ak_toolbar_add_search(i32 handle, i32 node, i32 tag, u8* prompt, i32 width);
void ux_ak_toolbar_search_set(i32 handle, i32 node, i32 tag, u8* text);
i32 ux_ak_toolbar_search_focus(i32 handle, i32 node, i32 tag);
i32 ux_ak_toolbar_search_has_focus(i32 handle, i32 node, i32 tag);
void ux_ak_set_toolbar_search_hooks(pointer changed, pointer submitted);
void ux_ak_set_toolbar_changed_hook(pointer changed);
void ux_ak_toolbar_allow(i32 tag, u8* label, i32 search, i32 width); // an item the palette offers, not on the bar
void ux_ak_toolbar_default(i32 tag, i32 type);                       // the app's default set, item by item
i32 ux_ak_toolbar_run_customization(i32 handle);
// GL (UXKindGLView).  The surface is placed during realization, like every other native
// thing here; the context is made on request, so a GL view that never asks for one costs
// nothing.  `peer` is the neutral view pointer, which is the only name the two sides share.
i32 ux_ak_gl_kind(void);
pointer ux_ak_gl_proc(u8* name);
void ux_ak_gl_place(i32 handle, pointer peer, i32 x, i32 y, i32 w, i32 h, i32 hidden);
pointer ux_ak_gl_make(pointer peer);
void ux_ak_gl_resize(pointer peer, i32 w, i32 h);
void ux_ak_gl_present(pointer peer);
// Draw a GL view's texture into the current 2-D context (the one-surface decision); 1 if drawn.
i32 ux_ak_gl_draw_view(pointer peer, i32 x, i32 y, i32 w, i32 h);
void ux_ak_gl_vsync(i32 interval);
void ux_ak_gl_destroy(pointer peer);
void ux_ak_gl_close(i32 handle);

// The draw-seam callbacks, as callable function-pointer types (xtc can call these directly).
typedef void UXContentFn(i32 handle, i32 wx, i32 wy, i32 ww, i32 wh, pointer ud);
typedef i32 UXUserDrawFn(pointer tree, i32 obj, pointer ud);

// ── the shadow tree (shape shared with UXWin32Driver) ───────────────────────
struct AKNode
    {
    i32 kind;
    i32 x;
    i32 y;
    i32 w;
    i32 h;
    i32 hidden;
    i32 selected;
    i32 enabled;
    i32 clips;
    i32 clipR;     // a clipping node's corner radius (structSetClipShape)
    i32 clipIn;    // ...and the inset of its clip from its frame
    i32 selectable;
    i32 editable;
    i32 autoresize;
    pointer spec;
    pointer peer; // the neutral widget (UXTableView / UXCheckbox / …), kept out of spec so a
                  // control's title (also in spec) survives — see structSetPeer
    i32 gone;     // its view was taken out for good and its control taken down (structNodeGone)
    i32 next;
    i32 head;
    i32 tail;
    i32 parent;
    }
    // `win` is the window handle this tree was last realized into.  The native controls live in
    // g_ctl[handle][node] on the shim side, so any driver op that reaches a control needs the handle —
    // and the neutral tree ops only ever hand over the tree.  realizeTree records it here.
    struct AKTree
    {
    AKNode* nodes;
    i32 count;
    i32 cap;
    i32 win;
    }

    // A field editor: the app's buffer, capacity, optional per-position validation string.  AppKit has
    // no edit engine for a custom-drawn field, so the driver edits it — same code as the Win32 driver.
    struct AKField
    {
    u8* buf;
    i32 cap;
    u8* valid;
    u8* place;
    i32 secure;
    i32 sensitive;
    }

    // ── driver state ────────────────────────────────────────────────────────────
    UXCocoaGraphics* gAKGfx; // the one graphics object, bound per paint
    UXCocoaGraphics* gAKOffGfx; // UXView.renderAt's, bound per view into the offscreen bitmap
i32 gAKDrawOX;               // draw-origin offset (a scroll view's document surface subtracts its
i32 gAKDrawOY;               // own absolute position, so its subtree draws at that surface's 0,0)
pointer gAKUserFn;           // the per-view draw callback (ux_userdraw)
pointer gAKUserUd;

// Interactive mode: [NSApp run] owns the loop, so content events arrive here (from the content
// view's mouseDown:/keyDown: and menu items) rather than through the neutral run loop's nextEvent.
// This trampoline is registered with the shim (ux_ak_set_dispatch) and dispatches straight into the
// running app.  A close/stop breaks [NSApp run] so the neutral loop can unwind.
UXApplication* gAKApp;
UXEvent* gAKEvent;
i32 gAKMouseWin; // handle of the window that received the current mouse-down (ak_mouseDown)
// A file dropped on a window, from the shim: to the app's handler.
void xgAKFileDrop(u8* path, i32 win, i32 x, i32 y)
    {
    if (gAKApp != (UXApplication*)0)
        {
        gAKApp.deliverFileDrop(path, win, x, y);
        }
    }
// A popover the user closed (a click outside it, Esc): its window is closed, as a close box would.
UXEvent* gAKPopEvent;
void xgAKPopoverClosed(i32 handle)
    {
    if (gApp == (UXApplication*)0)
        {
        return;
        }
    if (gAKPopEvent == (UXEvent*)0)
        {
        gAKPopEvent = new UXEvent();
        }
    gAKPopEvent.init();
    gAKPopEvent.kind = (u8)UXEventClose;
    gAKPopEvent.handle = handle;
    gApp.dispatchEvent(gAKPopEvent);
    gApp.displayIfNeeded();
    }
void xgAKDispatch(i32 kind, i32 x, i32 y, i32 key)
    {
    if (gAKApp == (UXApplication*)0)
        {
        return;
        }
    if (gAKEvent == (UXEvent*)0)
        {
        gAKEvent = new UXEvent();
        }
    gAKEvent.init();
    gAKEvent.kind = (u8)kind;
    gAKEvent.x = (i32)x;
    gAKEvent.y = (i32)y;
    gAKEvent.key = (u16)key;
    // the modifier keys held, on every input event (a menu pick or a resize does not care)
    if (kind == (i32)UXEventMouseDown || kind == (i32)UXEventRightMouseDown || kind == (i32)UXEventOtherMouseDown ||
        kind == (i32)UXEventWheel || kind == (i32)UXEventMouseMoved || kind == (i32)UXEventKeyDown ||
        kind == (i32)UXEventKeyUp || kind == (i32)UXEventMagnify)
        {
        gUXModifiers = (u16)ux_ak_modifiers();
        gAKEvent.modifiers = gUXModifiers;
        }
    // which button a press came from
    if (kind == (i32)UXEventMouseDown)
        {
        gAKEvent.buttons = (u16)UX_BUTTON_LEFT;
        }
    if (kind == (i32)UXEventRightMouseDown)
        {
        gAKEvent.buttons = (u16)UX_BUTTON_RIGHT;
        }
    if (kind == (i32)UXEventOtherMouseDown)
        {
        gAKEvent.buttons = (u16)UX_BUTTON_MIDDLE;
        }
    // title+2 ordinal
    if (kind == (i32)UXEventMenuSelect)
        {
        gAKEvent.a = x + (i32)2;
        gAKEvent.b = y;
        }
    // x carried the handle
    if (kind == (i32)UXEventResize || kind == (i32)UXEventClose)
        {
        gAKEvent.handle = x;
        }
    // key carried the window handle
    if (kind == (i32)UXEventMouseDown)
        {
        gAKMouseWin = key;
        }
    // Hover and the right-click tag the window that got the event, so the toolkit routes to THAT
    // window and not by guessing from the point.
    if (kind == (i32)UXEventMouseMoved || kind == (i32)UXEventRightMouseDown || kind == (i32)UXEventOtherMouseDown)
        {
        gAKEvent.handle = key;
        }
    // a key's dispatch word is the key itself, and it goes to the key window
    if (kind == (i32)UXEventKeyUp)
        {
        gAKEvent.key = (u16)key;
        }
    // The wheel packs (window, AppKit's delta in PIXELS) into the one dispatch word: window in the
    // high bits, the signed pixel delta in the low 16 (AK_WHEEL_PACK in libUXAppKit.m).  AppKit's
    // delta is positive scrolling up; UXEventWheel.b is the DOM's deltaY (positive DOWN), so it is
    // negated, and a = notches, positive up.
    if (kind == (i32)UXEventWheel)
        {
        i32 px = key & (i32)$FFFF;
        if (px >= (i32)32768)
            {
            px = px - (i32)65536;
            }
        gAKEvent.handle = key >> 16;
        gAKEvent.b = (i32)0 - px;      // AppKit counts scrolling UP as positive; the DOM, DOWN
        gAKEvent.a = px / (i32)100;
        gAKEvent.dx = ux_ak_wheel_dx(); // the horizontal delta, already in the DOM's sense
        }
    // a pinch packs (window, the change in scale in thousandths) the same way
    if (kind == (i32)UXEventMagnify)
        {
        i32 m = key & (i32)$FFFF;
        if (m >= (i32)32768)
            {
            m = m - (i32)65536;
            }
        gAKEvent.handle = key >> 16;
        gAKEvent.a = m;
        }
    gAKApp.dispatchEvent(gAKEvent);
    gAKApp.displayIfNeeded();
    // A close with no window (the demos' unattended end, or a quit) ends the app; a window's close box
    // closed only that window above (UXApplication.closeWindow), which ends the app itself when it
    // was the last one and the app quits then.
    if (kind == (i32)UXEventClose && x == (i32)0)
        {
        gAKApp.stop();
        }
    // stop() called -> break [NSApp run]
    if (!gAKApp.isRunning())
        {
        ux_ak_stop();
        }
    }

// A native button/check/radio was clicked: fire its neutral widget's action DIRECTLY (by handle+node),
// no synthetic-click hit-test.  The widget rides gAKCtlPeer, populated in realizeTree.
pointer gAKCtlPeer[262144]; // [handle*4096 + node] (UX_MAXN in the shim) -> the control's neutral widget
i32 gAKToolbarGen[262144];  // [handle*4096 + node] the toolbar's arrangement the NSToolbar was built from
u32 gAKSegSig[262144];      // [handle*4096 + node] -> a native segmented control's segments as last given it (nativeSegsSig)
pointer gAKFieldPlace[262144]; // [handle*4096 + node] -> the placeholder last given a native field (the field's own copy)
u32 gAKPopupSig[262144];    // [handle*4096 + node] -> a native popup's items as last given it (akPopupSig)
// A popup's items, as one number: they changed when it does (FNV-1a over the count and the titles).
u32 akPopupSig(UXPopUpButton* pv)
    {
    u32 h = (u32)2166136261;
    i32 n = pv.nativeItemCount();
    h = (h ^ (u32)n) * (u32)16777619;
    for (i32 j = (i32)0; j < n; j = j + (i32)1)
        {
        u8* t = pv.nativeItemTitle(j);
        for (i32 k = (i32)0; t != (u8*)0 && t[k] != (u8)0; k = k + (i32)1)
            {
            h = (h ^ (u32)t[k]) * (u32)16777619;
            }
        h = (h ^ (u32)255) * (u32)16777619;
        }
    return h | (u32)1;
    }
UXEvent* gAKClickEvent;
void xgAKFireControl(i32 handle, i32 node)
    {
    if (handle < (i32)0 || handle >= (i32)64 || node < (i32)0 || node >= (i32)4096)
        {
        return;
        }
    UXControl* ctl = (UXControl* ?)(Object*)gAKCtlPeer[handle * (i32)4096 + node];
    if (ctl == (UXControl*)0)
        {
        return;
        }
    if (gAKClickEvent == (UXEvent*)0)
        {
        gAKClickEvent = new UXEvent();
        }
    gAKClickEvent.init();
    gAKClickEvent.kind = (u8)UXEventMouseDown;
    // Position it and announce it to the tap before acting.  AppKit hands us a notification, not a
    // click, and fires the action by handle+node with no hit-test at all — so a tap watching the
    // app's dispatch recorded NOTHING here.  A positioned event is also what makes it replayable:
    // replay goes back through the ordinary hit test to this same control.
    UXRect cf = ctl.absoluteFrame();
    gAKClickEvent.x = (i32)((i32)cf.x + (i32)cf.w / (i32)2);
    gAKClickEvent.y = (i32)((i32)cf.y + (i32)cf.h / (i32)2);
    gAKClickEvent.handle = handle;
    if (gEventTap != (callback void(UXEvent * e))0)
        {
        gEventTap(gAKClickEvent);
        }
    ctl.mouseDown(gAKClickEvent); // toggles checkbox/radio, fires the action
    if (gAKApp != (UXApplication*)0)
        {
        gAKApp.displayIfNeeded(); // reflect effects (field clear, status, check)
        // Quit -> break [NSApp run]
        if (!gAKApp.isRunning())
            {
            ux_ak_stop();
            }
        }
    }

// A native value control (slider/…) moved: adopt the number into the peer widget, then fire its action.
void xgAKValueChanged(i32 handle, i32 node, i32 value)
    {
    if (handle < (i32)0 || handle >= (i32)64 || node < (i32)0 || node >= (i32)4096)
        {
        return;
        }
    UXControl* ctl = (UXControl* ?)(Object*)gAKCtlPeer[handle * (i32)4096 + node];
    if (ctl == (UXControl*)0)
        {
        return;
        }
    UXSlider* sl = (UXSlider* ?)ctl;
    if (sl != (UXSlider*)0)
        {
        sl.applyNativeValue(value);
        }
    UXPopUpButton* pu = (UXPopUpButton* ?)ctl;
    if (pu != (UXPopUpButton*)0)
        {
        pu.applyNativeSelection(value);
        }
    UXStepper* stp = (UXStepper* ?)ctl;
    if (stp != (UXStepper*)0)
        {
        stp.applyNativeValue(value);
        }
    UXSegmentedControl* seg = (UXSegmentedControl* ?)ctl;
    if (seg != (UXSegmentedControl*)0)
        {
        seg.applyNativeSelection(value);
        }
    UXToolbar* tbc = (UXToolbar* ?)ctl;
    // value carried the item's tag
    if (tbc != (UXToolbar*)0)
        {
        tbc.applyNativeItemClick(value);
        }
    ctl.fire(); // the app's onChange/action sees the new value
    if (gAKApp != (UXApplication*)0)
        {
        gAKApp.displayIfNeeded();
        if (!gAKApp.isRunning())
            {
            ux_ak_stop();
            }
        }
    }

// A native NSTextField's text changed: find the neutral field (parked in gAKCtlPeer at make time,
// exactly like a button) and fire its onChange.  buf is already synced shim-side.
void xgAKFieldChanged(i32 handle, i32 node)
    {
    if (handle < (i32)0 || handle >= (i32)64 || node < (i32)0 || node >= (i32)4096)
        {
        return;
        }
    UXTextField* f = (UXTextField* ?)(Object*)gAKCtlPeer[handle * (i32)4096 + node];
    if (f == (UXTextField*)0)
        {
        return;
        }
    f.fieldDidChange();
    // reflect any live effects
    if (gAKApp != (UXApplication*)0)
        {
        gAKApp.displayIfNeeded();
        }
    }

// A sandboxed web view asks for a resource its page names, or reports a link the user activated: to
// the UXHTMLView parked in gAKCtlPeer when the view was made.
UXHTMLView* xgAKHtmlViewAt(i32 handle, i32 node)
    {
    if (handle < (i32)0 || handle >= (i32)64 || node < (i32)0 || node >= (i32)4096)
        {
        return (UXHTMLView*)0;
        }
    return (UXHTMLView* ?)(Object*)gAKCtlPeer[handle * (i32)4096 + node];
    }
void xgAKHtmlResource(i32 handle, i32 node, u8* url, pointer reply)
    {
    // handle 0: a print job's offscreen page (node = the job)
    UXHTMLView* v = handle != (i32)0 ? xgAKHtmlViewAt(handle, node) : (UXHTMLView*)0;
    if (v == (UXHTMLView*)0 && handle != (i32)0)
        {
        return;
        }
    UXHTMLResource* r = handle == (i32)0 ? UXPrint.resource(node, url) : v.nativeResource(url);
    if (r != (UXHTMLResource*)0 && r.bytes != (Data*)0)
        {
        ux_ak_htmlview_reply(reply, r.bytes.bytes(), (i32)r.bytes.length(), r.mimeType);
        }
    }
void xgAKPrintDone(i32 job, i32 result)
    {
    UXPrint.finished(job, result);
    }
void xgAKHtmlLink(i32 handle, i32 node, u8* url)
    {
    UXHTMLView* v = xgAKHtmlViewAt(handle, node);
    if (v != (UXHTMLView*)0)
        {
        v.nativeLinkActivated(url);
        }
    if (gAKApp != (UXApplication*)0)
        {
        gAKApp.displayIfNeeded();
        }
    }

// The user edited a native text view, or moved its selection: tell the UXTextView parked in
// gAKCtlPeer when the view was made.
UXTextView* xgAKTextViewAt(i32 handle, i32 node)
    {
    if (handle < (i32)0 || handle >= (i32)64 || node < (i32)0 || node >= (i32)4096)
        {
        return (UXTextView*)0;
        }
    return (UXTextView* ?)(Object*)gAKCtlPeer[handle * (i32)4096 + node];
    }
void xgAKTextViewChanged(i32 handle, i32 node)
    {
    UXTextView* tv = xgAKTextViewAt(handle, node);
    if (tv != (UXTextView*)0)
        {
        tv.nativeDidChange();
        }
    if (gAKApp != (UXApplication*)0)
        {
        gAKApp.displayIfNeeded();
        }
    }
i32 xgAKTextViewEdge(i32 handle, i32 node, i32 edge)
    {
    UXTextView* tv = xgAKTextViewAt(handle, node);
    i32 took = tv != (UXTextView*)0 && tv.nativeEdge(edge) ? (i32)1 : (i32)0;
    if (gAKApp != (UXApplication*)0)
        {
        gAKApp.displayIfNeeded();
        }
    return took;
    }
// A click in a read-only native text view (no drag): a link there goes to the view's delegate.
void xgAKTextViewClicked(i32 handle, i32 node, i32 byte)
    {
    UXTextView* tv = xgAKTextViewAt(handle, node);
    if (tv != (UXTextView*)0)
        {
        tv.nativeClicked(byte);
        }
    if (gAKApp != (UXApplication*)0)
        {
        gAKApp.displayIfNeeded();
        }
    }
void xgAKTextViewSelected(i32 handle, i32 node)
    {
    UXTextView* tv = xgAKTextViewAt(handle, node);
    if (tv != (UXTextView*)0)
        {
        tv.nativeDidSelect();
        }
    if (gAKApp != (UXApplication*)0)
        {
        gAKApp.displayIfNeeded();
        }
    }

// Return in a native NSTextField: the field's onSubmit.  The delegate's buffer sync has already
// happened (controlTextDidChange fires per keystroke), so this is the announcement and nothing else.
void xgAKFieldBegan(i32 handle, i32 node)
    {
    if (handle < (i32)0 || handle >= (i32)64 || node < (i32)0 || node >= (i32)4096 || gApp == (UXApplication*)0)
        {
        return;
        }
    UXTextField* f = (UXTextField* ?)(Object*)gAKCtlPeer[handle * (i32)4096 + node];
    if (f != (UXTextField*)0)
        {
        gApp.controlTookFocus((UXView*)f);
        }
    }
void xgAKFieldEnded(i32 handle, i32 node, i32 x, i32 y)
    {
    if (handle < (i32)0 || handle >= (i32)64 || node < (i32)0 || node >= (i32)4096)
        {
        return;
        }
    UXTextField* f = (UXTextField* ?)(Object*)gAKCtlPeer[handle * (i32)4096 + node];
    if (f == (UXTextField*)0)
        {
        return;
        }
    f.fieldDidEndEditingAt(x, y);
    if (gAKApp != (UXApplication*)0)
        {
        gAKApp.displayIfNeeded();
        }
    }
// Up, Down, Escape or Backspace at the start in a native field: its owner first (UXTextField.setOnKey)
i32 xgAKFieldKey(i32 handle, i32 node, i32 key)
    {
    if (handle < (i32)0 || handle >= (i32)64 || node < (i32)0 || node >= (i32)4096)
        {
        return (i32)0;
        }
    UXTextField* f = (UXTextField* ?)(Object*)gAKCtlPeer[handle * (i32)4096 + node];
    if (f == (UXTextField*)0 || !f.fieldKey(key))
        {
        return (i32)0;
        }
    if (gAKApp != (UXApplication*)0)
        {
        gAKApp.displayIfNeeded();
        }
    return (i32)1;
    }
void xgAKFieldSubmitted(i32 handle, i32 node)
    {
    if (handle < (i32)0 || handle >= (i32)64 || node < (i32)0 || node >= (i32)4096)
        {
        return;
        }
    UXTextField* f = (UXTextField* ?)(Object*)gAKCtlPeer[handle * (i32)4096 + node];
    if (f == (UXTextField*)0)
        {
        return;
        }
    f.fieldDidSubmit();
    if (gAKApp != (UXApplication*)0)
        {
        gAKApp.displayIfNeeded();
        }
    }

// Table-data trampolines: the shim's NSTableView datasource calls these with the peer UXTableView
// (stored at make_table time), so the SAME neutral datasource that feeds the GEM subtree feeds the
// native table.  Registered once with the shim (ux_ak_set_table_hooks) in boot.
i32 xgAKTableRows(pointer tbl)
    {
    return ((UXTableView*)tbl).nativeRowCount();
    }
u8* xgAKTableCell(pointer tbl, i32 r, i32 c)
    {
    return ((UXTableView*)tbl).nativeCellText(r, c);
    }
i32 xgAKTableCols(pointer tbl)
    {
    return ((UXTableView*)tbl).numberOfColumns();
    }
u8* xgAKTableColTitle(pointer tbl, i32 c)
    {
    return ((UXTableView*)tbl).columnTitle(c);
    }
i32 xgAKTableColWidth(pointer tbl, i32 c)
    {
    return (i32)((UXTableView*)tbl).columnWidth(c);
    }
i32 xgAKTableMulti(pointer tbl)
    {
    return ((UXTableView*)tbl).nativeAllowsMultiple();
    }
i32 xgAKTableDrags(pointer tbl)
    {
    return ((UXTableView*)tbl).nativeDragsRows();
    }
// A row of one of the app's tables dragged over a window, from the shim: to the app's handler.
void xgAKItemHover(u8* item, i32 win, i32 x, i32 y)
    {
    if (gAKApp != (UXApplication*)0)
        {
        gAKApp.deliverItemHover(item, win, x, y);
        }
    }
// Files dragged over a window, from the shim: to the app, which asks the view under them.
void xgAKFileHover(i32 win, i32 x, i32 y)
    {
    if (gAKApp != (UXApplication*)0)
        {
        gAKApp.deliverFileHover(win, x, y);
        }
    }
// A native table begins dragging one of its rows: what the drag offers comes from the table.
void xgAKRowDragBegan(pointer tbl, i32 row)
    {
    ((UXTableView*)tbl).noteRowDragBegan(row);
    }
// A row of one of the app's tables dropped on a window, from the shim: to the app's handler.
void xgAKItemDrop(u8* item, i32 win, i32 x, i32 y)
    {
    if (gAKApp != (UXApplication*)0)
        {
        gAKApp.deliverItemDrop(item, win, x, y);
        }
    }
// The NSTableView owns the click UX (ctrl/shift), so it hands us the whole selected set at once.
void xgAKTableSelectSet(pointer tbl, i32* rows, i32 n)
    {
    ((UXTableView*)tbl).applyNativeSelection(rows, n);
    // the delegate may have redrawn
    if (gAKApp != (UXApplication*)0)
        {
        gAKApp.displayIfNeeded();
        }
    }

// NSOutlineView item hooks -> the peer UXOutlineView (item = the app's node, boxed by the shim).
i32 xgAKOutlineChildren(pointer o, pointer item)
    {
    return ((UXOutlineView*)o).nativeChildren(item);
    }
pointer xgAKOutlineChild(pointer o, pointer item, i32 i)
    {
    return ((UXOutlineView*)o).nativeChild(item, i);
    }
i32 xgAKOutlineExpandable(pointer o, pointer item)
    {
    return ((UXOutlineView*)o).nativeExpandable(item);
    }
u8* xgAKOutlineValue(pointer o, pointer item, i32 c)
    {
    return ((UXOutlineView*)o).nativeItemValue(item, c);
    }
// The source-list look: whether the outline wants it, and a row's badge, heading flag and icon (the
// icon as its SF Symbol name).
i32 xgAKOutlineIsExpanded(pointer o, pointer item)
    {
    return ((UXOutlineView*)o).nativeIsItemExpanded(item);
    }
i32 xgAKOutlineIsSourceList(pointer o)
    {
    return ((UXOutlineView*)o).nativeIsSourceList();
    }
u8* xgAKOutlineBadge(pointer o, pointer item)
    {
    return ((UXOutlineView*)o).nativeItemBadge(item);
    }
i32 xgAKOutlineIsGroup(pointer o, pointer item)
    {
    return ((UXOutlineView*)o).nativeItemIsGroup(item);
    }
u8* xgAKOutlineIcon(pointer o, pointer item)
    {
    u8* name = ((UXOutlineView*)o).nativeItemIcon(item);
    return name != (u8*)0 ? UXIcon.sfSymbol(name) : (u8*)0;
    }
// The user edited a native toolbar search field, or pressed Return in it: to the UXToolbar.
// The user rearranged a native toolbar (the customization palette): the model takes the arrangement
// (and saves it), and the NSToolbar, which already shows it, is not rebuilt.
void xgAKToolbarChanged(i32 handle, i32 node, u8* items)
    {
    if (handle < (i32)0 || handle >= (i32)64 || node < (i32)0 || node >= (i32)4096)
        {
        return;
        }
    UXToolbar* tb = (UXToolbar* ?)(Object*)gAKCtlPeer[handle * (i32)4096 + node];
    if (tb == (UXToolbar*)0)
        {
        return;
        }
    tb.nativeArranged(items);
    gAKToolbarGen[handle * (i32)4096 + node] = tb.nativeGeneration();
    if (gAKApp != (UXApplication*)0)
        {
        gAKApp.displayIfNeeded();
        }
    }
void xgAKToolbarSearchChanged(i32 handle, i32 node, i32 tag, u8* text)
    {
    if (handle < (i32)0 || handle >= (i32)64 || node < (i32)0 || node >= (i32)4096)
        {
        return;
        }
    UXToolbar* tb = (UXToolbar* ?)(Object*)gAKCtlPeer[handle * (i32)4096 + node];
    if (tb != (UXToolbar*)0)
        {
        tb.nativeSearchChanged(tag, text);
        }
    if (gAKApp != (UXApplication*)0)
        {
        gAKApp.displayIfNeeded();
        }
    }
void xgAKToolbarSearchSubmitted(i32 handle, i32 node, i32 tag)
    {
    if (handle < (i32)0 || handle >= (i32)64 || node < (i32)0 || node >= (i32)4096)
        {
        return;
        }
    UXToolbar* tb = (UXToolbar* ?)(Object*)gAKCtlPeer[handle * (i32)4096 + node];
    if (tb != (UXToolbar*)0)
        {
        tb.nativeSearchSubmitted(tag);
        }
    if (gAKApp != (UXApplication*)0)
        {
        gAKApp.displayIfNeeded();
        }
    }
// A table row's swipe actions: how many, each one's title, colour and style, and the one chosen.
// A row's context menu: a secondary click on the native table's row (at x, y in the window's content),
// and the selected row's from the keyboard or the accessibility "show menu" action.
i32 xgAKTableMenu(pointer t, i32 row, i32 x, i32 y)
    {
    UXTableView* tv = (UXTableView* ?)(Object*)t;
    return tv != (UXTableView*)0 && tv.nativeRowSecondaryClick(row, x, y) ? (i32)1 : (i32)0;
    }
// A key at the native table or outline: the app's tableKey, then the table's keyDown; 1 when taken.
i32 xgAKTableKey(pointer t, i32 key, i32 mods)
    {
    UXTableView* tv = (UXTableView* ?)(Object*)t;
    i32 took = tv != (UXTableView*)0 && tv.nativeKey(key, mods) ? (i32)1 : (i32)0;
    if (took != (i32)0 && gAKApp != (UXApplication*)0)
        {
        gAKApp.displayIfNeeded();
        }
    return took;
    }
i32 xgAKTableMenuKey(pointer t)
    {
    UXTableView* tv = (UXTableView* ?)(Object*)t;
    return tv != (UXTableView*)0 && tv.showMenuForSelection() ? (i32)1 : (i32)0;
    }
i32 xgAKSwipeCount(pointer t, i32 row, i32 leading)
    {
    UXTableView* tv = (UXTableView* ?)(Object*)t;
    return tv != (UXTableView*)0 ? tv.nativeSwipeCount(row, leading) : (i32)0;
    }
u8* xgAKSwipeTitle(pointer t, i32 row, i32 leading, i32 k)
    {
    UXTableView* tv = (UXTableView* ?)(Object*)t;
    return tv != (UXTableView*)0 ? tv.nativeSwipeTitle(row, leading, k) : (u8*)"";
    }
i32 xgAKSwipeColor(pointer t, i32 row, i32 leading, i32 k)
    {
    UXTableView* tv = (UXTableView* ?)(Object*)t;
    return tv != (UXTableView*)0 ? tv.nativeSwipeColor(row, leading, k) : (i32)0;
    }
i32 xgAKSwipeStyle(pointer t, i32 row, i32 leading, i32 k)
    {
    UXTableView* tv = (UXTableView* ?)(Object*)t;
    return tv != (UXTableView*)0 ? tv.nativeSwipeStyle(row, leading, k) : (i32)0;
    }
void xgAKSwipeChose(pointer t, i32 row, i32 leading, i32 k)
    {
    UXTableView* tv = (UXTableView* ?)(Object*)t;
    if (tv != (UXTableView*)0)
        {
        tv.nativeSwipeChose(row, leading, k);
        }
    }
// A table's cells that draw themselves, drawing one, and a row's own height.
i32 xgAKTableCellDrawn(pointer t, i32 row, i32 col)
    {
    return ((UXTableView*)t).nativeCellIsDrawn(row, col);
    }
void xgAKTableDrawCell(pointer t, i32 row, i32 col, i32 w, i32 h, i32 state)
    {
    ((UXTableView*)t).nativeDrawCellIn(row, col, w, h, state); // state: the native row's (1 selected, 2 emphasised)
    }
// What a drawn native cell is read as (its cell view's accessibility words)
u8* xgAKTableCellAcc(pointer t, i32 row, i32 col)
    {
    return ((UXTableView*)t).nativeCellAccessibility(row, col);
    }
i32 xgAKTableRowHeight(pointer t, i32 row)
    {
    return ((UXTableView*)t).nativeRowHeight(row);
    }
u8* xgAKOutlineDragText(pointer o, pointer item, i32 unused)
    {
    return ((UXOutlineView*)o).nativeDragText(item);
    }
void xgAKOutlineDidExpand(pointer o, pointer item, i32 on)
    {
    ((UXOutlineView*)o).nativeDidExpand(item, on);
    }

// The app's turn, wrapped as every dispatched event is: a stop() made from the turn must break
// [NSApp run] too.  Called raw, the stop waited for the next event's dispatch to notice it, and with
// no event to come the app sat in [NSApp run] with its turn already cancelled.
turnHook_t* gAKTurnFn;
void uxAKTurn(void)
    {
    if (gAKTurnFn != (turnHook_t*)0)
        {
        gAKTurnFn();
        }
    if (gAKApp != (UXApplication*)0 && !gAKApp.isRunning())
        {
        ux_ak_stop();
        }
    }

// the drawn file panel's file operations (ux_posix_fs.h, compiled into the shim)
i32 ux_posix_listdir(u8* path, u8* out, i32 cap);
i32 ux_posix_delete(u8* path);
i32 ux_posix_rename(u8* src, u8* dst);
i32 ux_posix_copy(u8* src, u8* dst);

// The camera's frame or refusal, from the main queue but outside the run loop's own events: draw what
// it changed now (a scanner's preview).
void xgAkCameraEvent(i32 what)
    {
    ux_camera_event(what);
    if (gApp != (UXApplication*)0)
        {
        gApp.displayIfNeeded();
        }
    }

i32 ux_ak_window_get_frame(i32 handle, i32* x, i32* y, i32* w, i32* h);
i32 ux_ak_window_set_frame_animated(i32 handle, i32 x, i32 y, i32 w, i32 h);
i32 ux_ak_clip_set(u8* s);
u8* ux_ak_clip_text(void);
i32 ux_ak_clip_count(void);
i32 ux_ak_clip_kinds(void);            // the clipboard's kinds, UX_CLIP_* bits
i32 ux_ak_clip_read(i32 kind, u8* out, i32 cap);
i32 ux_ak_clip_write_begin(void);
void ux_ak_clip_write_add(i32 kind, u8* b, i32 n);
i32 ux_ak_clip_write_end(void);
i32 ux_ak_clip_private(i32 on);        // a private NSPasteboard for native text views' cut, copy, paste
void ux_ak_clip_private_set(u8* s);
u8* ux_ak_clip_private_text(void);
i32 ux_ak_clip_private_count(void);
void ux_ak_set_label_selectable(i32 handle, i32 node, i32 on);
void ux_ak_set_field_editable(i32 handle, i32 node, i32 on);
void ux_ak_set_focus_hook(pointer fn);
void ux_ak_set_can_focus_hook(pointer fn);
void ux_ak_focus_proxy_hidden(i32 handle, i32 node, i32 hidden);
void ux_ak_set_edit_hook(pointer fn);
// scrollNode: the nearest realized scroll view it is inside (the proxy goes in its document), or -1
void ux_ak_focus_proxy(i32 handle, i32 node, i32 scrollNode, i32 x, i32 y, i32 w, i32 h, i32 hidden);
void ux_ak_focus_proxy_tab(i32 handle, i32 node, i32 takesTab);
void ux_ak_focus_view(i32 handle, i32 node);
void ux_ak_field_focus(i32 handle, i32 node);
// AppKit's Tab reached a drawn view's focus proxy: the view becomes the window's first responder.
// An Edit role from the menu or its key while a drawn view has the keyboard: the window's responder
// chain (perform != 0), or whether it would take it (perform == 0).  1 if taken.
i32 xgAKEditRole(i32 handle, u8* role, i32 perform)
    {
    if (gApp == (UXApplication*)0)
        {
        return (i32)0;
        }
    UXWindow* w = gApp.windowWithHandle(handle);
    if (w == (UXWindow*)0)
        {
        return (i32)0;
        }
    return w.editRole(role, perform != (i32)0) ? (i32)1 : (i32)0;
    }
// A menu of the bar is about to open (t = its title's ordinal), or the bar is about to match a key
// equivalent (t = -1): the items are validated first (UXMenuBar.setValidator).
void xgAKMenuWillOpen(i32 t)
    {
    uxMenuWillOpen(t);
    }
void xgAKViewFocus(i32 handle, i32 node)
    {
    if (gApp == (UXApplication*)0)
        {
        return;
        }
    UXWindow* w = gApp.windowWithHandle(handle);
    if (w == (UXWindow*)0 || node < (i32)0 || node >= (i32)w.tree.length())
        {
        return;
        }
    UXView* v = (UXView* ?)w.tree.viewAt((u32)node);
    if (v != (UXView*)0 && v.canBecomeKeyView())
        {
        w.makeFirstResponder(v);
        }
    }
// AppKit's Tab loop asks whether a drawn view's proxy is a stop: a disabled view, or one in a hidden
// view that has no NSView of its own to hide the proxy with, is not.
i32 xgAKViewCanFocus(i32 handle, i32 node)
    {
    if (gApp == (UXApplication*)0)
        {
        return (i32)1;
        }
    UXWindow* w = gApp.windowWithHandle(handle);
    if (w == (UXWindow*)0 || node < (i32)0 || node >= (i32)w.tree.length())
        {
        return (i32)0;
        }
    UXView* v = (UXView* ?)w.tree.viewAt((u32)node);
    return v != (UXView*)0 && v.canBecomeKeyView() ? (i32)1 : (i32)0;
    }
class UXAppKitDriver : Object<UXViewDriver>
    {
    void init(void)
        {
        }

    // ---- boot ----------------------------------------------------------------
    bool boot(i32* screenW, i32* screenH)
        {
        ux_ak_boot();
        gUXCommandModifier = (u16)UX_MOD_CMD; // Command is the Mac's command key, not Control
        gAKGfx = new UXCocoaGraphics();
        gUXPixelsGone = &ux_ak_pixels_gone;
        ux_ak_set_table_hooks((pointer)&xgAKTableRows, (pointer)&xgAKTableCell, (pointer)&xgAKTableCols,
                              (pointer)&xgAKTableColTitle, (pointer)&xgAKTableColWidth,
                              (pointer)&xgAKTableMulti, (pointer)&xgAKTableSelectSet);
        ux_ak_set_table_drag_hook((pointer)&xgAKTableDrags);
        ux_ak_set_table_cell_hooks((pointer)&xgAKTableCellDrawn, (pointer)&xgAKTableDrawCell, (pointer)&xgAKTableRowHeight);
        ux_ak_set_table_acc_hook((pointer)&xgAKTableCellAcc);
        ux_ak_set_notify_hooks((pointer)&ux_notify_permission, (pointer)&ux_notify_opened);
        ux_ak_set_notify_action_hook((pointer)&ux_notify_action);
        ux_ak_set_camera_hook((pointer)&xgAkCameraEvent);
        ux_ak_notify_boot();
        ux_ak_set_bg_hook((pointer)&ux_bg_run);
        ux_ak_appearance_watch((pointer)&uxAppearanceChanged); // light <-> dark: UXApplication.appearanceChanged
        ux_ak_motion_watch((pointer)&uxReducedMotionChanged);  // Reduce Motion on or off: UXAccessibility
        ux_ak_set_reopen_hook((pointer)&uxAppReopened);          // the Dock icon clicked
        ux_ak_set_quit_hook((pointer)&uxAskQuit);                // Quit, or the session ending
        ux_ak_set_status_hook((pointer)&ux_status_clicked);      // a status item clicked
        ux_ak_set_focus_hook((pointer)&xgAKViewFocus);             // Tab onto a drawn view
        ux_ak_set_can_focus_hook((pointer)&xgAKViewCanFocus);      // ...only one that can take it now
        ux_ak_set_edit_hook((pointer)&xgAKEditRole);               // the Edit menu to a drawn view
        ux_ak_set_table_swipe_hooks((pointer)&xgAKSwipeCount, (pointer)&xgAKSwipeTitle, (pointer)&xgAKSwipeColor, (pointer)&xgAKSwipeStyle,
                                    (pointer)&xgAKSwipeChose);
        ux_ak_set_table_menu_hooks((pointer)&xgAKTableMenu, (pointer)&xgAKTableMenuKey);
        ux_ak_set_table_key_hook((pointer)&xgAKTableKey);
        ux_ak_set_outline_hooks((pointer)&xgAKOutlineChildren, (pointer)&xgAKOutlineChild,
                                (pointer)&xgAKOutlineExpandable, (pointer)&xgAKOutlineValue,
                                (pointer)&xgAKOutlineDidExpand);
        ux_ak_set_outline_drag_hook((pointer)&xgAKOutlineDragText);
        ux_ak_set_toolbar_search_hooks((pointer)&xgAKToolbarSearchChanged, (pointer)&xgAKToolbarSearchSubmitted);
        ux_ak_set_toolbar_changed_hook((pointer)&xgAKToolbarChanged);
        ux_ak_set_sourcelist_hooks((pointer)&xgAKOutlineIsSourceList, (pointer)&xgAKOutlineBadge,
                                   (pointer)&xgAKOutlineIsGroup, (pointer)&xgAKOutlineIcon);
        ux_ak_set_outline_expanded_hook((pointer)&xgAKOutlineIsExpanded);
        ux_ak_set_field_hooks((pointer)&xgAKFieldChanged);  // NSTextField edits fire onChange
        ux_ak_set_field_submit_hooks((pointer)&xgAKFieldSubmitted); // ...and Return fires onSubmit
        ux_ak_set_field_begin_hooks((pointer)&xgAKFieldBegan);      // a click or Tab into a field: the first responder follows
        ux_ak_set_field_end_hooks((pointer)&xgAKFieldEnded);        // ...and any end of editing onEndEditing
        ux_ak_set_field_key_hooks((pointer)&xgAKFieldKey);          // ...and Up, Down, Escape, Backspace at the start
        ux_ak_textview_set_hooks((pointer)&xgAKTextViewChanged, (pointer)&xgAKTextViewSelected);
        ux_ak_textview_set_click_hook((pointer)&xgAKTextViewClicked);
        ux_ak_textview_set_edge_hook((pointer)&xgAKTextViewEdge);
        ux_ak_htmlview_set_hooks((pointer)&xgAKHtmlResource, (pointer)&xgAKHtmlLink);
        ux_ak_set_scroll_content((pointer)&ux_scroll_draw); // a scroll doc view draws its subtree
        screenW[0] = (i32)1440;
        screenH[0] = (i32)900;
        return true;
        }

    // ---- windows -------------------------------------------------------------
    i32 windowCreate(i32 x, i32 y, i32 w, i32 h)
        {
        return ux_ak_window_create(x, y, w, h);
        }
    void windowSetContent(i32 handle, pointer fn, pointer ud)
        {
        ux_ak_window_set_content(handle, fn, ud);
        }
    void windowOpen(i32 handle, i32 x, i32 y, i32 w, i32 h)
        {
        ux_ak_window_open(handle);
        }
    void windowDestroy(i32 handle)
        {
        ux_ak_window_close(handle);
        }
    // The displays (UXApplication.displays) and the screensaver cover (UXScreenSaver).
    i32 displayList(i32* out, i32 cap)
        {
        return ux_ak_display_list(out, cap);
        }
    // A cover window (UXScreenSaver, UXWindow.openCover): borderless, above the menu bar and the Dock.
    i32 windowCreateCover(i32 x, i32 y, i32 w, i32 h, i32 display)
        {
        return ux_ak_window_create_cover(x, y, w, h, display);
        }
    void windowOpenCover(i32 handle)
        {
        ux_ak_window_open_cover(handle);
        }
    // The system's idle time in seconds, -1 where it is unknown (UXScreenSaver).
    i64 idleSeconds(void)
        {
        return ux_ak_idle_seconds();
        }
    // sign-in through the system browser: ASWebAuthenticationSession
    i32 authStart(i32 handle, u8* url, u8* scheme, i32 ephemeral, pointer sess)
        {
        ux_ak_set_auth_hook((pointer)&ux_auth_finished);
        return ux_ak_auth_start(handle, url, scheme, ephemeral, sess);
        }
    void authCancel(pointer sess)
        {
        ux_ak_auth_cancel(sess);
        }
    // status items: NSStatusItem in the menu bar
    i32 statusItemCreate(void)
        {
        return ux_ak_status_create();
        }
    void statusItemImage(i32 id, u32* px, i32 w, i32 h, i32 template)
        {
        ux_ak_status_image(id, px, w, h, template);
        }
    void statusItemTitle(i32 id, u8* title)
        {
        ux_ak_status_title(id, title);
        }
    void statusItemToolTip(i32 id, u8* tip)
        {
        ux_ak_status_tooltip(id, tip);
        }
    void statusItemAccessibilityLabel(i32 id, u8* label)
        {
        ux_ak_status_acc_label(id, label);
        }
    void statusItemVisible(i32 id, i32 on)
        {
        ux_ak_status_visible(id, on);
        }
    void statusItemRemove(i32 id)
        {
        ux_ak_status_remove(id);
        }
    i32 statusItemMenu(i32 id, pointer titles, pointer flags, i32 n)
        {
        return ux_ak_status_menu(id, titles, flags, n);
        }
    // opening at login: SMAppService (an app bundle's; the identifier is the bundle's own)
    i32 loginItemState(u8* ident)
        {
        return ux_ak_login_state();
        }
    i32 loginItemSet(u8* ident, i32 on)
        {
        return ux_ak_login_set(on);
        }
    // notifications: the notification centre (an app bundle's), and the Dock tile's badge
    i32 notifyPermission(void)
        {
        return ux_ak_notify_permission();
        }
    i32 notifyRequest(void)
        {
        return ux_ak_notify_request();
        }
    i32 notifyPost(u8* ident, u8* title, u8* body)
        {
        return ux_ak_notify_post(ident, title, body);
        }
    void notifyRemove(u8* ident)
        {
        ux_ak_notify_remove(ident);
        }
    // the camera: AVFoundation (ux_av_camera.h), loaded at run time
    i32 cameraOpen(i32 facing)
        {
        return ux_ak_camera_open(facing);
        }
    i32 cameraFrame(u8* buf, i32 cap, i32* w, i32* h)
        {
        return ux_ak_camera_frame(buf, cap, w, h);
        }
    void cameraClose(void)
        {
        ux_ak_camera_close();
        }
    i32 notifyBadge(i32 n)
        {
        return ux_ak_notify_badge(n);
        }
    i32 openFile(u8* path, u8* mime)
        {
        return ux_ak_open_file(path);
        }
    i32 openURL(u8* url)
        {
        return ux_ak_open_url(url);
        }
    i32 notifySupportsActions(void)
        {
        return ux_ak_notify_supports_actions();
        }
    i32 notifyCategory(u8* ident, u8* spec)
        {
        return ux_ak_notify_category(ident, spec);
        }
    i32 notifyPostCategory(u8* ident, u8* title, u8* body, u8* category)
        {
        return ux_ak_notify_post_category(ident, title, body, category);
        }
    // background refresh
    i32 bgStart(u8* id, i32 secs, pointer peer)
        {
        return ux_ak_bg_start(id, secs, peer);
        }
    void bgDone(pointer peer, i32 ok)
        {
        ux_ak_bg_done(peer, ok);
        }
    void bgStop(u8* id)
        {
        ux_ak_bg_stop(id);
        }
    // a sheet: attached to the parent's title bar (style is the size the app gave; no half height here)
    void windowMakeSheet(i32 handle, i32 parent, i32 style)
        {
        ux_ak_window_make_sheet(handle, parent);
        }
    // a popover: an NSPopover pointing at (x, y, w, h) in the parent's content; the user closing it is a
    // UXEventClose for its handle (xgAKPopoverClosed)
    void windowMakePopover(i32 handle, i32 parent, i32 x, i32 y, i32 w, i32 h, i32 edge)
        {
        ux_ak_set_popover_hook((pointer)&xgAKPopoverClosed);
        ux_ak_window_make_popover(handle, parent, x, y, w, h, edge);
        }
    void windowOrderFront(i32 handle)
        {
        ux_ak_window_front(handle);
        }
    void windowSetVisible(i32 handle, bool on)
        {
        ux_ak_window_set_visible(handle, on ? (i32)1 : (i32)0);
        }
    void windowSetState(i32 handle, i32 state)
        {
        ux_ak_window_set_state(handle, state);
        }
    i32 windowState(i32 handle)
        {
        return ux_ak_window_state(handle);
        }
    void windowSetFullScreen(i32 handle, i32 on)
        {
        ux_ak_window_set_fullscreen(handle, on);
        }
    i32 windowFullScreen(i32 handle)
        {
        return ux_ak_window_fullscreen(handle);
        }
    i32 windowSetToolbarVisible(i32 handle, i32 on)
        {
        return ux_ak_window_set_toolbar_visible(handle, on);
        }
    i32 windowToolbarVisible(i32 handle)
        {
        return ux_ak_window_toolbar_visible(handle);
        }
    i32 windowSetPrivate(i32 handle, i32 on)
        {
        return ux_ak_window_set_private(handle, on);
        }
    bool hasNativeFileOpen(void)
        {
        return true;
        }
    // no platform navigation stack here: UXNavigationController draws its own bar
    bool hasNativeNavigation(void)
        {
        return false;
        }
    pointer navAttach(i32 win, i32 navId, i32 x, i32 y, i32 w, i32 h)
        {
        return (pointer)0;
        }
    void navPush(pointer nav, u8* title, i32 animated)
        {
        }
    void navPop(pointer nav, i32 animated)
        {
        }
    bool hasNativeFileSave(void)
        {
        return true;
        }
    i32 fileSave(u8* prompt, u8* startDir, u8* defaultName, u8* out, i32 outCap)
        {
        return ux_ak_save_panel(prompt, startDir, defaultName, out, outCap);
        }
    i32 fileOpen(u8* prompt, u8* startDir, u8* out, i32 outCap)
        {
        return ux_ak_open_panel(prompt, startDir, out, outCap);
        }
    bool hasNativeColorPicker(void)
        {
        return true;
        }
    i32 pickColor(i32 r, i32 g, i32 b, i32* outR, i32* outG, i32* outB)
        {
        return ux_ak_color_panel(r, g, b, outR, outG, outB);
        }
    bool hasNativeFontPicker(void)
        {
        return true;
        }
    i32 fontPanelShow(u8* family, i32 size, i32 bold, i32 italic, pointer chose)
        {
        return ux_ak_font_panel_show(family, size, bold, italic, chose);
        }
    void fontPanelSet(u8* family, i32 size, i32 bold, i32 italic)
        {
        ux_ak_font_panel_set(family, size, bold, italic);
        }
    i32 fontPanelVisible(void)
        {
        return ux_ak_font_panel_visible();
        }
    void testFontPanelPick(u8* family, i32 size, i32 bold, i32 italic)
        {
        ux_ak_test_font_panel_pick(family, size, bold, italic);
        }
    i32 colorPanelShow(i32 rgb, pointer chose)
        {
        return ux_ak_color_panel_show(rgb, chose);
        }
    void colorPanelSet(i32 rgb)
        {
        ux_ak_color_panel_set(rgb);
        }
    i32 colorPanelVisible(void)
        {
        return ux_ak_color_panel_visible();
        }
    void testColorPanelPick(i32 rgb)
        {
        ux_ak_test_color_panel_pick(rgb);
        }
    i32 pickFont(u8* inF, i32 inS, i32 inB, i32 inI, u8* outF, i32 cap, i32* outS, i32* outB, i32* outI)
        {
        return ux_ak_font_panel(inF, inS, inB, inI, outF, cap, outS, outB, outI);
        }
    i32 nowMs(void)
        {
        return ux_ak_now_ms();
        }
    i32 nowUs(void)
        {
        return ux_ak_now_us();
        }
    void nowUTC(i32* out7)
        {
        ux_ak_now_utc(out7);
        }
    i32 localOffsetMinutes(void)
        {
        return ux_ak_local_offset_minutes();
        }
    // Settings are NSUserDefaults — a suite per domain, the standard suite for the shared one, so a
    // preference UXKit saves is `defaults read`-able like any other app's.  NOTE the one asymmetry with
    // the other backends: the shared domain is machine-wide on XTOS and Win32 but APP-wide here,
    // because macOS's machine-wide equivalent is NSGlobalDomain and a toolkit has no business
    // writing to it.  (Reads still see it: the standard suite falls back to NSGlobalDomain itself.)
    bool settingGet(u8* domain, u8* key, u8* out, i32 cap)
        {
        return ux_ak_setting_get(domain, key, out, cap) != (i32)0;
        }
    bool settingSet(u8* domain, u8* key, u8* value)
        {
        return ux_ak_setting_set(domain, key, value) != (i32)0;
        }
    bool settingRemove(u8* domain, u8* key)
        {
        return ux_ak_setting_remove(domain, key) != (i32)0;
        }
    i32 textWidth(u8* s, i32 size)
        {
        return ux_ak_text_width(s, size);
        }
    i32 textWidthStyled(u8* s, u8* family, i32 size, bool bold, bool italic)
        {
        return self.textWidthWeight(s, family, size,
                                    bold ? (i32)UXWEIGHT_SEMIBOLD : (i32)UXWEIGHT_NORMAL, italic);
        }
    i32 textWidthWeight(u8* s, u8* family, i32 size, i32 weight, bool italic)
        {
        return ux_ak_text_width_weight(s, family, size, weight, italic ? (i32)1 : (i32)0);
        }
    i32 textAscent(u8* family, i32 size, i32 weight, bool italic)
        {
        return ux_ak_text_ascent(family, size, weight, italic ? (i32)1 : (i32)0);
        }
    // NSPopUpButton pops its own menu and reports back through applyNativeSelection — nothing to run here.
    i32 runPopupMenu(pointer peer, i32 x, i32 y)
        {
        return (i32)-1;
        }
    // Family list for the toolkit chooser (protocol conformance — macOS presents the native NSFontPanel,
    // so the toolkit chooser is not shown here; kept complete for when it is exercised in tests).
    u8* akFamily(i32 i)
        {
        if (i == (i32)0)
            {
            return (u8*)"Helvetica";
            }
        if (i == (i32)1)
            {
            return (u8*)"Times";
            }
        if (i == (i32)2)
            {
            return (u8*)"Courier";
            }
        if (i == (i32)3)
            {
            return (u8*)"Georgia";
            }
        if (i == (i32)4)
            {
            return (u8*)"Verdana";
            }
        if (i == (i32)5)
            {
            return (u8*)"Menlo";
            }
        if (i == (i32)6)
            {
            return (u8*)"Palatino";
            }
        if (i == (i32)7)
            {
            return (u8*)"Optima";
            }
        if (i == (i32)8)
            {
            return (u8*)"Futura";
            }
        return (u8*)"Baskerville";
        }
    i32 fontFamilyCount(void)
        {
        return (i32)10;
        }
    i32 fontFamilyName(i32 idx, u8* out, i32 cap)
        {
        if (idx < (i32)0 || idx >= (i32)10)
            {
            return (i32)-1;
            }
        u8* nm = self.akFamily(idx);
        i32 i = (i32)0;
        while (nm[i] != (u8)0 && i < cap - (i32)1)
            {
            out[i] = nm[i];
            i = i + (i32)1;
            }
        out[i] = (u8)0;
        return i;
        }
    // Drive the NSScrollView the toolkit's UXScrollView maps to.  The offset lives in the clip view;
    // the document view is flipped, so px is from the top like everything else the toolkit measures.
    void nativeScrollTo(pointer h, i32 node, i32 px)
        {
        ux_ak_scroll_set(((AKTree*)h).win, node, px);
        }
    i32 nativeScrollPx(pointer h, i32 node)
        {
        return ux_ak_scroll_get(((AKTree*)h).win, node);
        }
    // native panel reads the FS itself
    i32 listDir(u8* path, u8* out, i32 outCap)
        {
        return ux_posix_listdir(path, out, outCap);
        }
    // the drawn panel's operations: AppKit opens natively, but a toolkit panel (and the tests) list here
    i32 fileDelete(u8* path)
        {
        return ux_posix_delete(path);
        }
    i32 fileRename(u8* src, u8* dst)
        {
        return ux_posix_rename(src, dst);
        }
    i32 fileCopy(u8* src, u8* dst)
        {
        return ux_posix_copy(src, dst);
        }
    void windowSetTitle(i32 handle, u8* s)
        {
        ux_ak_window_set_title(handle, s);
        }
    void windowSetSubtitle(i32 handle, u8* s)
        {
        ux_ak_window_set_subtitle(handle, s);
        }
    // The AES's info LINE is a strip of text below the title bar that macOS simply does not have (a
    // toolbar or an accessory view is the idiom, and neither is this call's shape).  No-op on
    // purpose.
    void windowSetInfo(i32 handle, u8* s)
        {
        }
    // The title-bar icon: macOS has no window-title image, but it draws the PROXY ICON of the
    // document a window stands for, which is what WF_ICON means ("proxy / document icon").  A path
    // names that document; a bare theme slice name is GEM-only art and clears the icon.
    // NSSound, from an in-memory WAV.
    bool audioPlay(i16* pcm, i32 frames, i32 rate)
        {
        return ux_ak_audio_play(pcm, frames, rate) != (i32)0;
        }
    // The Dock tile.
    bool appSetIcon(u8* data, i32 w, i32 h, i32 format)
        {
        return ux_ak_app_set_icon(data, w, h, format) != (i32)0;
        }
    void windowSetIcon(i32 handle, u8* slice)
        {
        ux_ak_window_set_icon(handle, slice);
        }
    void windowSetModified(i32 handle, bool m)
        {
        ux_ak_window_set_modified(handle, m ? (i32)1 : (i32)0);
        }
    // Scrolling via a native NSScrollView: report the content extent (the document view grows to it,
    // NSScrollView scrolls it), and let NSScrollView own the offset.  scrollX/Y return 0 so the
    // neutral layoutFor does NOT also shift the tree (that would double the offset) — the tree draws
    // at absolute positions and NSScrollView moves it.  Hit-testing still "scrolls for free" because
    // clicks reach the document view already in scrolled (document) coordinates.
    void windowContentSize(i32 handle, i32 w, i32 h)
        {
        ux_ak_content_size(handle, w, h);
        }
    i32 windowScrollX(i32 handle)
        {
        return (i32)0;
        }
    i32 windowScrollY(i32 handle)
        {
        return (i32)0;
        }
    void windowSetScroll(i32 handle, i32 x, i32 y)
        {
        ux_ak_set_scroll(handle, x, y);
        }
    void windowContentGeometry(i32 handle, i32* w, i32* h)
        {
        ux_ak_content_geometry(handle, w, h);
        }
    // the content view and its subviews rendered at 1x into a bitmap (libUXAppKit.m)
    i32 windowSnapshot(i32 handle, i32 x, i32 y, i32 w, i32 h, u32* out)
        {
        return ux_ak_window_snapshot(handle, x, y, w, h, out);
        }
    void windowInvalidate(i32 handle)
        {
        ux_ak_window_invalidate(handle);
        }
    void windowInvalidateRect(i32 handle, i32 x, i32 y, i32 w, i32 h)
        {
        self.windowInvalidate(handle);
        }
    // The window that actually received the NSEvent, not a guess from coordinates — and the coords in
    // the event are already local to it, which is what dispatchMouse wants.  Interactive: the content
    // view that got the press resolved itself to a handle and handed it in (ak_mouseDown ->
    // gAKMouseWin).  Headless: the posted click was pulled by the neutral pump, and the NSEvent still
    // says which window it was for, so the shim recorded that.  Only an event with no window behind
    // it at all (a synthetic event a test built by hand) falls back to the first window.
    i32 windowAtPoint(i32 x, i32 y)
        {
        if (gAKMouseWin != (i32)0)
            {
            return gAKMouseWin;
            }
        i32 h = ux_ak_last_mouse_win();
        return h != (i32)0 ? h : (i32)1;
        }
    // Native tables own their own drag-select, but a toolkit-drawn drag (a split divider) needs a modal
    // step: pull the next NSEvent mouse-dragged/up.  (Tables never call this — they route through AppKit.)
    // the app's window under the pointer: a drag that crosses into another of its windows lands there
    i32 pointerWindow(i32* x, i32* y)
        {
        return ux_ak_pointer_window(x, y);
        }
    i32 testWarpPointer(i32 handle, i32 x, i32 y)
        {
        return ux_ak_test_warp_pointer(handle, x, y);
        }
    // a view may loop on trackDragStep inside its mouseDown
    bool dragTrackingIsModal(void)
        {
        return true;
        }
    i32 trackDragStep(i32* x, i32* y)
        {
        // see gInputReplay (UXEvent.xc)
        if (gInputReplay)
            {
            return (i32)0;
            }
        return self.akDragStep(x, y, (i32)0);
        }
    i32 trackDragStepWithin(i32* x, i32* y, i32 ms)
        {
        return self.akDragStep(x, y, ms > (i32)0 ? ms : (i32)1);
        }
    i32 akDragStep(i32* x, i32* y, i32 within)
        {
        i32 scripted = uxScriptedDragStep(x, y, within);
        if (scripted >= (i32)0)
            {
            return scripted; // a path a test scripted (UXWindow.scriptDragTo): not the platform's pointer
            }
        if (gInputReplay)
            {
            return (i32)0;
            }
        i32 r = ux_ak_drag_next_within(x, y, within);
        if (r == (i32)2)
            {
            return r; // nothing within the time: x, y are where they were
            }
        gUXModifiers = (u16)ux_ak_modifiers(); // as held at this step
        x[0] = x[0] + gUXDragDX; // in the press's terms: a drag that began on a scrolled document
        y[0] = y[0] + gUXDragDY;
        return r;
        }

    // ---- the shadow tree (pure data structure — shared shape with UXWin32Driver) --------------
    pointer structNew(void)
        {
        AKTree* t = (AKTree*)malloc((u32)sizeof(AKTree));
        t.cap = (i32)16;
        t.count = (i32)0;
        t.nodes = (AKNode*)calloc((u32)t.cap, (u32)sizeof(AKNode));
        return (pointer)t;
        }
    void structFree(pointer h)
        {
        if (h == (pointer)0)
            {
            return;
            }
        AKTree* t = (AKTree*)h;
        if (t.nodes != (AKNode*)0)
            {
            free((pointer)t.nodes);
            }
        free(h);
        }
    // no .rsc on AppKit (yet)
    void structAdopt(pointer h, pointer t, i32 n)
        {
        }
    pointer structObjects(pointer h)
        {
        return h;
        }
    i32 structLength(pointer h)
        {
        return ((AKTree*)h).count;
        }

    void structGrow(pointer h, i32 want)
        {
        AKTree* t = (AKTree*)h;
        if (want <= t.cap)
            {
            return;
            }
        i32 cap = t.cap;
        while (cap < want)
            {
            cap = cap * (i32)2;
            }
        t.nodes = (AKNode*)realloc((pointer)t.nodes, (u32)cap * (u32)sizeof(AKNode));
        t.cap = cap;
        }
    i32 structAppend(pointer h, i32 kind, i32 x, i32 y, i32 w, i32 ht)
        {
        AKTree* t = (AKTree*)h;
        self.structGrow(h, t.count + (i32)1);
        i32 i = t.count;
        AKNode* n = &t.nodes[i];
        n.kind = kind;
        n.x = (i32)x;
        n.y = (i32)y;
        n.w = (i32)w;
        n.h = (i32)ht;
        n.hidden = (i32)0;
        n.selected = (i32)0;
        n.enabled = (i32)1;
        n.clips = (i32)0;
        n.clipR = (i32)0;
        n.clipIn = (i32)0;
        n.selectable = (i32)0;
        n.editable = (i32)0;
        n.autoresize = (i32)0;
        n.spec = (pointer)0;
        n.next = (i32)-1;
        n.head = (i32)-1;
        n.tail = (i32)-1;
        n.parent = (i32)-1;
        n.peer = (pointer)0; // grown trees are raw realloc memory — garbage
                             // here becomes a fire-by-peer jump through junk
        n.gone = (i32)0;
        t.count = i + (i32)1;
        return i;
        }
    void structAddChild(pointer h, i32 parent, i32 child)
        {
        AKNode* t = ((AKTree*)h).nodes;
        t[child].parent = parent;
        t[child].next = (i32)-1;
        if (t[parent].head == (i32)-1)
            {
            t[parent].head = child;
            }
        else
            {
            t[t[parent].tail].next = child;
            }
        t[parent].tail = child;
        }
    void structRemoveChild(pointer h, i32 parent, i32 child)
        {
        AKNode* t = ((AKTree*)h).nodes;
        i32 c = t[parent].head;
        if (c == child)
            {
            t[parent].head = t[child].next;
            }
        else
            {
            while (c != (i32)-1 && t[c].next != child)
                {
                c = t[c].next;
                }
            if (c != (i32)-1)
                {
                t[c].next = t[child].next;
                }
            }
        if (t[parent].tail == child)
            {
            t[parent].tail = c;
            }
        t[child].next = (i32)-1;
        t[child].parent = (i32)-1;
        self.pushHiddenSubtree(h, child); // it is off the tree; take it off screen
        }
    void structFinalise(pointer h)
        {
        }

    // Move the native control NOW, as gtk/ios/android already do.  AppKit and
    // Win32 wrote only the shadow tree and left the real move to the next
    // realizeTree, which setFrame does not trigger — so a programmatic move
    // appeared to do nothing until some unrelated redraw happened to rebuild.
    // A control under an autoresize mask is skipped: AppKit owns its placement
    // once masked, and re-setting the frame here fights the live track (the
    // same rule realizeTree follows).
    void structSetFrame(pointer h, i32 i, i32 x, i32 y, i32 w, i32 ht)
        {
        AKTree* t = (AKTree*)h;
        AKNode* n = &t.nodes[i];
        n.x = (i32)x;
        n.y = (i32)y;
        n.w = (i32)w;
        n.h = (i32)ht;
        if (t.win > (i32)0 && n.autoresize == (i32)0 && ux_ak_has_control(t.win, i) != (i32)0)
            {
            i32 ax = (i32)0;
            i32 ay = (i32)0;
            i32 aw = (i32)0;
            i32 ah = (i32)0;
            self.structAbsFrame(h, i, &ax, &ay, &aw, &ah);
            ux_ak_set_control_frame(t.win, i, ax, ay, aw, ah);
            }
        // A GL view has no native control, so the test above cannot see it and a
        // programmatic move would leave the map where it was born.  Its NSView carries no
        // autoresizing mask -- the toolkit lays it out, as it does a custom view, mask or not --
        // so it is moved now whatever its mask.
        if (t.win > (i32)0 && n.kind == (i32)UXKindGLView)
            {
            i32 ax = (i32)0;
            i32 ay = (i32)0;
            i32 aw = (i32)0;
            i32 ah = (i32)0;
            self.structAbsFrame(h, i, &ax, &ay, &aw, &ah);
            ux_ak_gl_place(t.win, t.nodes[i].peer, ax, ay, aw, ah, (i32)n.hidden);
            // A moved GL view must take its DRAWABLE and viewport with it, or the old drawable is
            // stretched over the new frame (the app hit this and now calls resizeGL itself; doing it
            // here means the next client need not).
            ux_ak_gl_resize(t.nodes[i].peer, aw, ah);
            }
        }
    void structFrame(pointer h, i32 i, i32* x, i32* y, i32* w, i32* ht)
        {
        AKNode* n = &((AKTree*)h).nodes[i];
        x[0] = (i32)n.x;
        y[0] = (i32)n.y;
        w[0] = (i32)n.w;
        ht[0] = (i32)n.h;
        }
    // Setting hidden must reach the DESCENDANTS' native controls immediately,
    // not at some later realize: an editor hides a pane and expects it gone on
    // the next paint.  The subtree walk is bounded by the node count, so a
    // malformed tree cannot spin.
    void structSetHidden(pointer h, i32 i, i32 on)
        {
        AKTree* t = (AKTree*)h;
        t.nodes[i].hidden = (i32)on;
        if (t.win > (i32)0)
            {
            self.pushHiddenSubtree(h, i);
            }
        }
    void pushHiddenSubtree(pointer h, i32 i)
        {
        AKTree* t = (AKTree*)h;
        if (i < (i32)0 || i >= t.count)
            {
            return;
            }
        if (ux_ak_has_control(t.win, i) != (i32)0)
            {
            ux_ak_set_control_hidden(t.win, i, self.effectiveHidden(h, i));
            }
        ux_ak_focus_proxy_hidden(t.win, i, self.effectiveHidden(h, i)); // a drawn view's place in the Tab loop
        i32 c = (i32)t.nodes[i].head;
        i32 guard = (i32)0;
        while (c >= (i32)0 && c < t.count && guard <= t.count)
            {
            self.pushHiddenSubtree(h, c);
            c = (i32)t.nodes[c].next;
            guard = guard + (i32)1;
            }
        }

    // HIDDEN IS INHERITED.  A native control is its own NSView, positioned
    // absolutely, so it does not disappear just because an ancestor did — the
    // app-drawn walk skips a hidden subtree (see drawOne) but a real NSButton
    // has no idea its container went away.  Asking the question of the whole
    // ancestor chain is what makes "hide this pane" mean the same thing for
    // drawn content and native controls, which is what UXTabView and any
    // editor swapping one form for another both rely on.
    // Node 0 is the root.  Walking parents must reach it; hitting -1 first
    // means this node was removed from the tree and is merely still occupying
    // its slot in the array.
    i32 isDetached(pointer h, i32 i)
        {
        AKNode* t = ((AKTree*)h).nodes;
        i32 cur = i;
        i32 guard = (i32)0;
        while (guard <= (i32)4096)
            {
            // reached the root
            if (cur == (i32)0)
                {
                return (i32)0;
                }
            if (t[cur].parent < (i32)0)
                {
                return (i32)1;
                }
            cur = (i32)t[cur].parent;
            guard = guard + (i32)1;
            }
        return (i32)0;
        }
    i32 effectiveHidden(pointer h, i32 i)
        {
        AKNode* t = ((AKTree*)h).nodes;
        // DETACHED COUNTS AS HIDDEN.  structRemoveChild unlinks a node and
        // leaves parent = -1, but realizeTree walks every node in the array,
        // and structAbsFrame on a parentless node returns its LOCAL
        // coordinates — so a removed view was re-realized at the window's
        // top-left, on top of everything.  A node that cannot be reached from
        // the root is not in the interface, so it is not shown.
        if (self.isDetached(h, i) != (i32)0)
            {
            return (i32)1;
            }
        i32 cur = i;
        i32 guard = (i32)0;
        while (cur >= (i32)0 && guard <= (i32)4096)
            {
            if (t[cur].hidden != (i32)0)
                {
                return (i32)1;
                }
            cur = (i32)t[cur].parent;
            guard = guard + (i32)1; // a malformed tree must not hang the UI
            }
        return (i32)0;
        }
    i32 structIsHidden(pointer h, i32 i)
        {
        return (i32)((AKTree*)h).nodes[i].hidden;
        }
    // Push to the native control immediately, as structSetHidden does and as
    // the win32/gtk/ios/android drivers already did.  AppKit was the only one
    // that just set the shadow flag and waited for a realize pass that
    // setEnabled does not trigger — so re-enabling a native control did
    // nothing visible until something else happened to rebuild the tree.
    // Not inherited: disabling a container does not disable its children,
    // matching AppKit itself and the other four drivers.  Hidden is inherited
    // because an invisible parent genuinely cannot show a visible child;
    // enabled has no such implication.
    // What the NATIVE control actually reports, for gates that must
    // distinguish "the flag was set" from "the control changed".  -1 = no
    // native control for that node.
    i32 controlEnabled(pointer h, i32 i)
        {
        AKTree* t = (AKTree*)h;
        if (t.win <= (i32)0)
            {
            return (i32)-1;
            }
        return ux_ak_control_enabled(t.win, i);
        }

    // What the NATIVE toggle actually shows; see controlEnabled.  A radio whose
    // peer says "selected" while the NSButton still reads off is exactly the
    // failure a shadow-only assertion cannot see.
    i32 controlChecked(pointer h, i32 i)
        {
        AKTree* t = (AKTree*)h;
        if (t.win <= (i32)0)
            {
            return (i32)-1;
            }
        return ux_ak_control_check(t.win, i);
        }

    // What the NATIVE control's frame actually is; see controlEnabled.
    i32 controlFrame(pointer h, i32 i, i32* x, i32* y, i32* w, i32* ht)
        {
        AKTree* t = (AKTree*)h;
        if (t.win <= (i32)0)
            {
            return (i32)0;
            }
        return ux_ak_control_frame(t.win, i, x, y, w, ht);
        }

    void structSetEnabled(pointer h, i32 i, i32 on)
        {
        AKTree* t = (AKTree*)h;
        t.nodes[i].enabled = (i32)on;
        if (t.win > (i32)0 && ux_ak_has_control(t.win, i) != (i32)0)
            {
            ux_ak_set_control_enabled(t.win, i, on);
            }
        }
    i32 structIsEnabled(pointer h, i32 i)
        {
        return (i32)((AKTree*)h).nodes[i].enabled;
        }
    void structSetSelected(pointer h, i32 i, i32 on)
        {
        ((AKTree*)h).nodes[i].selected = (i32)on;
        }
    i32 structIsSelected(pointer h, i32 i)
        {
        return (i32)((AKTree*)h).nodes[i].selected;
        }
    void structSetClips(pointer h, i32 i, i32 on)
        {
        ((AKTree*)h).nodes[i].clips = (i32)on;
        }
    void structSetClipShape(pointer h, i32 i, i32 radius, i32 inset)
        {
        ((AKTree*)h).nodes[i].clipR = (i32)radius;
        ((AKTree*)h).nodes[i].clipIn = (i32)inset;
        }
    void structSetSpec(pointer h, i32 i, pointer spec)
        {
        ((AKTree*)h).nodes[i].spec = spec;
        }
    // A table node's spec is otherwise unused on AppKit (a box draws no text), so park the peer
    // UXTableView here — realizeTree reads it back to drive the native NSTableView.
    // NOT spec (title lives there)
    void structSetPeer(pointer h, i32 i, pointer peer)
        {
        ((AKTree*)h).nodes[i].peer = peer;
        if (peer != (pointer)0)
            {
            ((AKTree*)h).nodes[i].gone = (i32)0; // put back: realizeTree makes its control again
            }
        }
    // A peer's view taken out of the window for good: the shim takes its native control down and
    // forgets it, and every table here keyed on the node lets the view's address go, so no callback
    // reaches it.  The node is not realized again until a view is its peer once more.
    i32 structNodeGone(pointer h, i32 i)
        {
        AKTree* t = (AKTree*)h;
        if (i < (i32)0 || i >= t.count || t.nodes[i].kind == (i32)UXKindGLView)
            {
            return (i32)0; // a GL view's surface is the shim's own, keyed on the view: it is kept
            }
        i32 handle = t.win;
        if (handle > (i32)0 && handle < (i32)64 && i < (i32)4096)
            {
            ux_ak_node_gone(handle, i);
            i32 k = handle * (i32)4096 + i;
            gAKCtlPeer[k] = (pointer)0;
            gAKToolbarGen[k] = (i32)0;
            gAKSegSig[k] = (u32)0;
            gAKFieldPlace[k] = (pointer)0;
            gAKPopupSig[k] = (u32)0;
            }
        UXTextView* tv = (UXTextView* ?)(Object*)t.nodes[i].peer;
        if (tv != (UXTextView*)0)
            {
            tv.nativeGone();
            }
        UXHTMLView* hv = (UXHTMLView* ?)(Object*)t.nodes[i].peer;
        if (hv != (UXHTMLView*)0)
            {
            hv.nativeGone();
            }
        t.nodes[i].peer = (pointer)0;
        t.nodes[i].gone = (i32)1;
        return (i32)1;
        }
    // Node i used again for a new view (UXViewTree.recycle gave it back once its view was freed): any
    // native widget left there is taken down as structNodeGone does, and the node starts again as
    // structAppend makes it.  The tree has already taken it out of its parent and its children out of
    // it; a node still linked, or one structNodeGone keeps (a GL view's surface), is not used again.
    i32 structReuse(pointer h, i32 i, i32 kind, i32 x, i32 y, i32 w, i32 ht)
        {
        AKTree* t = (AKTree*)h;
        if (i < (i32)0 || i >= t.count || t.nodes[i].parent != (i32)-1 || t.nodes[i].head != (i32)-1)
            {
            return (i32)0;
            }
        if (t.nodes[i].gone == (i32)0 && self.structNodeGone(h, i) != (i32)1)
            {
            return (i32)0;
            }
        i32 count = t.count;
        t.count = i; // structAppend makes the node at t.count
        self.structAppend(h, kind, x, y, w, ht);
        t.count = count;
        return (i32)1;
        }
    void structSetAutoresize(pointer h, i32 i, i32 mask)
        {
        ((AKTree*)h).nodes[i].autoresize = mask;
        }
    // NSView autoresizing tracks it live
    // The neutral springs and struts lay every view out, native controls included.  AppKit's own
    // masks cannot do it: the native controls are flat children of the window's content view, so a
    // mask measures against the window, not the pane a control sits in -- a table in a right-hand
    // column stretched by the whole window's growth instead of moving with its column.  The
    // resize reflows the tree and realizeTree puts each native control at its new frame.
    // Accessibility: a native control's node takes its item itself; anything else is an element.
    void toolTipsSync(i32 handle, pointer regions)
        {
        Array* a = (Array*)regions;
        ux_ak_tips_begin(handle);
        for (u32 i = (u32)0; i < a.count(); i = i + (u32)1)
            {
            UXToolTipRegion* r = (UXToolTipRegion*)a.get(i);
            ux_ak_tip(handle, r.node, r.x, r.y, r.w, r.h, r.text);
            }
        }
    void accSync(i32 handle, pointer items)
        {
        Array* a = (Array*)items;
        ux_ak_acc_begin(handle);
        for (u32 i = (u32)0; i < a.count(); i = i + (u32)1)
            {
            UXAccItem* it = (UXAccItem*)a.get(i);
            if (it.hidden)
                {
                ux_ak_acc_hide(handle, it.node);
                }
            else if (it.node >= (i32)0 && ux_ak_has_control(handle, it.node) != (i32)0)
                {
                ux_ak_acc_control(handle, it.node, it.role, it.label, it.hint, it.value, it.roleDescription);
                }
            else
                {
                ux_ak_acc_element(handle, it.x, it.y, it.w, it.h, it.role, it.label != (u8*)0 ? it.label : it.text, it.hint, it.value,
                                  it.roleDescription);
                }
            }
        ux_ak_acc_end(handle);
        }
    void accAnnounce(i32 handle, u8* text)
        {
        ux_ak_acc_announce(handle, text);
        }
    bool printHTML(i32 job, u8* doc, i32 n, u8* title, u8* pdfPath)
        {
        ux_ak_print_set_hook((pointer)&xgAKPrintDone);
        return ux_ak_print_html(job, doc, n, title, pdfPath) != (i32)0;
        }
    bool printImage(i32 job, u8* rgba, i32 w, i32 h, u8* title, u8* pdfPath)
        {
        ux_ak_print_set_hook((pointer)&xgAKPrintDone);
        return ux_ak_print_image(job, rgba, w, h, title, pdfPath) != (i32)0;
        }
    void windowSetMinSize(i32 handle, i32 w, i32 h)
        {
        ux_ak_window_set_min_size(handle, w, h);
        }
    bool windowSetFrame(i32 handle, i32 x, i32 y, i32 w, i32 h)
        {
        return ux_ak_window_set_frame(handle, x, y, w, h) != (i32)0;
        }
    void viewTookFocus(i32 handle, i32 node)
        {
        ux_ak_focus_view(handle, node);
        }
    void fieldFocus(pointer ed, i32 handle, i32 node)
        {
        ux_ak_field_focus(handle, node);
        }
    bool windowSetFrameAnimated(i32 handle, i32 x, i32 y, i32 w, i32 h)
        {
        return ux_ak_window_set_frame_animated(handle, x, y, w, h) != (i32)0;
        }
    bool windowGetFrame(i32 handle, i32* x, i32* y, i32* w, i32* h)
        {
        return ux_ak_window_get_frame(handle, x, y, w, h) != (i32)0;
        }
    // a clear child window over the content
    void windowLine(i32 handle, i32 on, i32 x0, i32 y0, i32 x1, i32 y1, i32 hx, i32 hy, i32 hw, i32 hh)
        {
        ux_ak_window_line(handle, on, x0, y0, x1, y1, hx, hy, hw, hh);
        }
    pointer outlineItemAt(i32 handle, i32 node, i32 x, i32 y)
        {
        return ux_ak_outline_item_at(handle, node, x, y);
        }
    // NSMenu, popped up where the click was
    i32 menuPopUp(i32 handle, pointer titles, pointer flags, i32 n, i32 x, i32 y)
        {
        return ux_ak_menu_popup(handle, titles, flags, n, x, y);
        }
    // NSToolbar: the window's title bar holds it
    bool toolbarInChrome(void)
        {
        return true;
        }
    bool driverAutoresizes(void)
        {
        return false;
        }

    // ---- the native text view (UXTextView) -----------------------------------------------------
    // Before any window lays out the first UXHTMLView: make WebKit's non-persistent data store, whose
    // first creation asks LaunchServices and can stall on the main thread (#1571).
    void htmlViewWarm(void)
        {
        ux_ak_htmlview_warm();
        }
    i32 htmlViewEvaluate(i32 handle, i32 node, u8* expr, u8* out, i32 cap)
        {
        return ux_ak_htmlview_eval(handle, node, expr, out, cap);
        }
    void htmlViewLoad(i32 handle, i32 node, u8* html, i32 nbytes)
        {
        if (ux_ak_htmlview_ready(handle, node) == (i32)0)
            {
            // without its content rule list a page could reach the network: its text instead
            String* t = UXHTMLView.textInstead(html);
            ux_ak_htmlview_text(handle, node, t.cString(), (i32)t.byteLength());
            return;
            }
        ux_ak_htmlview_load(handle, node, html, nbytes);
        }
    // A native NSToolbar (interactive) makes the toolbar's search fields itself.
    i32 nativeToolbarSearch(void)
        {
        return ux_ak_interactive() != (i32)0 && ux_ak_capture() == (i32)0 ? (i32)1 : (i32)0;
        }
    void toolbarSetItemEnabled(i32 handle, i32 node, i32 tag, i32 on)
        {
        ux_ak_toolbar_set_enabled(handle, tag, on);
        }
    void toolbarSearchSetText(i32 handle, i32 node, i32 tag, u8* text)
        {
        ux_ak_toolbar_search_set(handle, node, tag, text);
        }
    i32 toolbarSearchFocus(i32 handle, i32 node, i32 tag)
        {
        return ux_ak_toolbar_search_focus(handle, node, tag);
        }
    i32 toolbarSearchHasFocus(i32 handle, i32 node, i32 tag)
        {
        return ux_ak_toolbar_search_has_focus(handle, node, tag);
        }
    i32 toolbarRunCustomization(i32 handle, i32 node)
        {
        return ux_ak_toolbar_run_customization(handle);
        }
    void textViewSetAll(i32 handle, i32 node, u8* text, i32 nbytes, i32* runs, i32 nruns)
        {
        ux_ak_textview_set_all(handle, node, text, nbytes, runs, nruns);
        }
    void textViewReplace(i32 handle, i32 node, i32 start, i32 len, u8* text, i32 nbytes, i32* runs, i32 nruns,
                         i32 attrsOnly)
        {
        ux_ak_textview_replace(handle, node, start, len, text, nbytes, runs, nruns, attrsOnly);
        }
    void textViewSize(i32 handle, i32 node, i32* nbytes, i32* nruns)
        {
        ux_ak_textview_size(handle, node, nbytes, nruns);
        }
    i32 textViewRead(i32 handle, i32 node, u8* buf, i32 cap, i32* runs, i32 maxRuns)
        {
        return ux_ak_textview_read(handle, node, buf, cap, runs, maxRuns);
        }
    void textViewSelection(i32 handle, i32 node, i32* start, i32* len)
        {
        ux_ak_textview_selection(handle, node, start, len);
        }
    i32 textViewIndexAt(i32 handle, i32 node, i32 x, i32 y)
        {
        return ux_ak_textview_index_at(handle, node, x, y);
        }
    i32 textViewCaretRect(i32 handle, i32 node, i32 index, i32* x, i32* y, i32* h)
        {
        return ux_ak_textview_caret_rect(handle, node, index, x, y, h);
        }
    void textViewSetFindMarks(i32 handle, i32 node, i32* ranges, i32 n, i32 current)
        {
        ux_ak_textview_set_find_marks(handle, node, ranges, n, current);
        }
    void textViewSetSelection(i32 handle, i32 node, i32 start, i32 len)
        {
        ux_ak_textview_set_selection(handle, node, start, len);
        }
    i32 textViewUndo(i32 handle, i32 node, i32 what)
        {
        return ux_ak_textview_undo(handle, node, what);
        }
    void textViewSetTyping(i32 handle, i32 node, i32 flags, i32 colour, i32 size)
        {
        ux_ak_textview_set_typing(handle, node, flags, colour, size);
        }
    void textFontName(i32 index, u8* name)
        {
        ux_ak_text_font_name(index, name);
        }
    i32 textFontFamilies(u8* buf, i32 cap)
        {
        return ux_ak_text_font_families(buf, cap);
        }
    void textViewFocus(i32 handle, i32 node)
        {
        ux_ak_textview_focus(handle, node);
        }
    i32 textViewHasFocus(i32 handle, i32 node)
        {
        return ux_ak_textview_has_focus(handle, node);
        }
    void textViewSetEditable(i32 handle, i32 node, i32 on)
        {
        ux_ak_textview_set_editable(handle, node, on);
        }
    void textViewSetEmbedded(i32 handle, i32 node, i32 on)
        {
        ux_ak_textview_set_embedded(handle, node, on);
        }
    void textViewSetSpelling(i32 handle, i32 node, i32 flags)
        {
        ux_ak_textview_set_spelling(handle, node, flags);
        }
    i32 textViewSpelling(i32 handle, i32 node)
        {
        return ux_ak_textview_spelling(handle, node);
        }
    // NSSpellChecker checks on the device.
    i32 spellCheckerIsLocal(void)
        {
        return (i32)1;
        }
    i32 textViewSpellCommand(i32 handle, i32 node, i32 cmd)
        {
        return ux_ak_textview_spell_command(handle, node, cmd);
        }
    void textViewSetPlaceholder(i32 handle, i32 node, u8* text)
        {
        ux_ak_textview_set_placeholder(handle, node, text);
        }
    void textViewSetNativeUndo(i32 handle, i32 node, i32 on)
        {
        ux_ak_textview_set_native_undo(handle, node, on);
        }
    i32 textViewContentHeight(i32 handle, i32 node, i32 width)
        {
        return ux_ak_textview_content_height(handle, node, width);
        }
    void textViewSetLook(i32 handle, i32 node, i32 background, i32 ink, i32 caret, i32 selection, i32 size,
                         i32 monospace)
        {
        ux_ak_textview_set_look(handle, node, background, ink, caret, selection, size, monospace);
        }
    void structSetSelectable(pointer h, i32 i, i32 on)
        {
        ((AKTree*)h).nodes[i].selectable = (i32)on;
        }
    void structSetEditable(pointer h, i32 i, i32 on)
        {
        ((AKTree*)h).nodes[i].editable = (i32)on;
        }

    void treeOffset(pointer tree, i32 obj, i32* ax, i32* ay)
        {
        ax[0] = (i32)0;
        ay[0] = (i32)0;
        }
    // Native controls are cut to the clipping views they are in (UXView.setClipsOf): the platform holds them
    // in the window, or in a native scroll view's document, where no view of ours cuts them, so a button or a
    // field in a clipping panel stood out past its edge.  The clip is the meet of the clipping views above
    // the control, up to its nearest native scroll view (which cuts and scrolls its own document); a layer mask (the part outside it is not drawn).
    void clipNatives(pointer tree, i32 handle)
        {
        AKTree* t = (AKTree*)tree;
        for (i32 i = (i32)0; i < t.count; i = i + (i32)1)
            {
            if (ux_ak_has_control(handle, i) == (i32)0)
                {
                continue;
                }
            i32 ax = (i32)0;
            i32 ay = (i32)0;
            i32 aw = (i32)0;
            i32 ah = (i32)0;
            self.structAbsFrame(tree, i, &ax, &ay, &aw, &ah);
            i32 x0 = ax;
            i32 y0 = ay;
            i32 x1 = ax + aw;
            i32 y1 = ay + ah;
            bool cut = false;
            i32 anc = (i32)t.nodes[i].parent;
            while (anc >= (i32)0)
                {
                i32 up = (i32)t.nodes[anc].parent;
                if ((i32)t.nodes[anc].kind == (i32)UXKindScroll && ux_ak_has_control(handle, anc) != (i32)0)
                    {
                    break;
                    }
                if (up >= (i32)0 && (i32)t.nodes[up].kind == (i32)UXKindScroll && ux_ak_has_control(handle, up) != (i32)0)
                    {
                    break; // the native scroll view's own clip view: the platform scrolls what is under it
                    }
                if (t.nodes[anc].clips != (i32)0)
                    {
                    i32 cx = (i32)0;
                    i32 cy = (i32)0;
                    i32 cw = (i32)0;
                    i32 ch = (i32)0;
                    self.structAbsFrame(tree, anc, &cx, &cy, &cw, &ch);
                    x0 = cx > x0 ? cx : x0;
                    y0 = cy > y0 ? cy : y0;
                    x1 = cx + cw < x1 ? cx + cw : x1;
                    y1 = cy + ch < y1 ? cy + ch : y1;
                    cut = true;
                    }
                anc = (i32)t.nodes[anc].parent;
                }
            if (!cut || (x0 <= ax && y0 <= ay && x1 >= ax + aw && y1 >= ay + ah))
                {
                ux_ak_set_control_clip(handle, i, (i32)0, (i32)0, (i32)0, (i32)0, (i32)0);
                }
            else
                {
                ux_ak_set_control_clip(handle, i, x0 - ax, y0 - ay, x1 > x0 ? x1 - x0 : (i32)0, y1 > y0 ? y1 - y0 : (i32)0, (i32)1);
                }
            }
        }
    void structAbsFrame(pointer h, i32 i, i32* x, i32* y, i32* w, i32* ht)
        {
        AKNode* t = ((AKTree*)h).nodes;
        i32 ax = (i32)t[i].x;
        i32 ay = (i32)t[i].y;
        i32 p = t[i].parent;
        while (p >= (i32)0)
            {
            ax = ax + (i32)t[p].x;
            ay = ay + (i32)t[p].y;
            p = t[p].parent;
            }
        x[0] = ax;
        y[0] = ay;
        w[0] = (i32)t[i].w;
        ht[0] = (i32)t[i].h;
        }

    // Deepest visible node whose ABSOLUTE rect contains (px,py), or -1.
    i32 hitOne(AKNode* t, i32 i, i32 ox, i32 oy, i32 px, i32 py)
        {
        if (i < (i32)0 || t[i].hidden != (i32)0)
            {
            return (i32)-1;
            }
        i32 ax = ox + (i32)t[i].x;
        i32 ay = oy + (i32)t[i].y;
        i32 inside = (px >= ax && px < ax + (i32)t[i].w && py >= ay && py < ay + (i32)t[i].h) ? (i32)1 : (i32)0;
        if (inside == (i32)0 && t[i].clips != (i32)0)
            {
            return (i32)-1; // a clipping view cuts its subtree to its frame: nothing under it is hit outside it
            }
        i32 best = inside != (i32)0 ? i : (i32)-1;
        i32 c = t[i].head;
        while (c >= (i32)0)
            {
            i32 hc = self.hitOne(t, (i32)c, ax, ay, px, py);
            if (hc >= (i32)0)
                {
                best = hc;
                }
            c = t[c].next;
            }
        return best;
        }
    i32 treeHitTest(pointer tree, i32 start, i32 x, i32 y)
        {
        // never deref null
        if (tree == (pointer)0 || ((AKTree*)tree).nodes == (AKNode*)0)
            {
            return (i32)-1;
            }
        return self.hitOne(((AKTree*)tree).nodes, start, (i32)0, (i32)0, x, y);
        }

    // Native NSControls exist when the GUI is interactive OR the capture booth
    // asked for them (headless portraits) — ONE predicate for realize + draw,
    // so the two can never disagree about who paints a widget.
    bool appearanceIsDark(void)
        {
        return ux_ak_appearance_is_dark() != (i32)0;
        }
    // System Settings > Accessibility > Display > Reduce motion
    bool reducedMotion(void)
        {
        return ux_ak_reduced_motion() != (i32)0;
        }
    // the system clipboard's plain text (UXPasteboard.general)
    bool clipboardSetText(u8* s)
        {
        return ux_ak_clip_set(s) != (i32)0;
        }
    u8* clipboardText(void)
        {
        return ux_ak_clip_text();
        }
    i32 clipboardChangeCount(void)
        {
        return ux_ak_clip_count();
        }
    // its HTML and pictures too (public.html; public.png, a TIFF converted), and a copy of several kinds
    i32 clipboardKinds(void)
        {
        return ux_ak_clip_kinds();
        }
    i32 clipboardRead(i32 kind, u8* out, i32 cap)
        {
        return ux_ak_clip_read(kind, out, cap);
        }
    bool clipboardWriteBegin(void)
        {
        return ux_ak_clip_write_begin() != (i32)0;
        }
    void clipboardWriteAdd(i32 kind, u8* bytes, i32 n)
        {
        ux_ak_clip_write_add(kind, bytes, n);
        }
    bool clipboardWriteEnd(void)
        {
        return ux_ak_clip_write_end() != (i32)0;
        }
    // a clipboard of the app's own (UXPasteboard.setGeneral): every NSTextView (a field's editor too)
    // cuts, copies and pastes through a private NSPasteboard while it is on
    bool clipboardSetPrivate(bool on)
        {
        return ux_ak_clip_private(on ? (i32)1 : (i32)0) != (i32)0;
        }
    void clipboardPrivateSetText(u8* s)
        {
        ux_ak_clip_private_set(s);
        }
    u8* clipboardPrivateText(void)
        {
        return ux_ak_clip_private_text();
        }
    i32 clipboardPrivateChangeCount(void)
        {
        return ux_ak_clip_private_count();
        }
    void appearanceSet(i32 mode)
        {
        ux_ak_set_app_appearance(mode);
        }
    i32 nativeUI(void)
        {
        return ux_ak_interactive() != (i32)0 || ux_ak_capture() != (i32)0 ? (i32)1 : (i32)0;
        }

    // ---- painting ------------------------------------------------------------
    void treeSetUserDraw(pointer fn, pointer ud)
        {
        gAKUserFn = fn;
        gAKUserUd = ud;
        }
    // Walk the shadow tree; a custom view calls back into drawRect via the userdraw callback, and a
    // stock widget is drawn by the driver (the AppKit analogue of GEM's native widget art).
    // A view that asked for its OWN SURFACE draws its subtree into a transparency layer of the one
    // 2-D surface: it starts empty, a clearRect inside it erases only that view's own ink (never the
    // map painted beneath it), and the layer is composited over everything below when it ends.
    // That is what "its own surface" means to a client -- the browser's #ink canvas -- with no native
    // layer and no second plane.  Headless keeps the plain inline draw.
    void drawOne(AKTree* t, i32 i)
        {
        if (i >= (i32)0 && t.nodes[i].hidden == (i32)0 && (i32)t.nodes[i].kind == (i32)UXKindSurface && self.nativeUI() != (i32)0)
            {
            i32 ax = (i32)0;
            i32 ay = (i32)0;
            i32 w = (i32)0;
            i32 hh = (i32)0;
            self.structAbsFrame((pointer)t, i, &ax, &ay, &w, &hh);
            ux_ak_layer_begin(ax - gAKDrawOX, ay - gAKDrawOY, w, hh);
            self.drawNode(t, i);
            ux_ak_layer_end();
            return;
            }
        self.drawNode(t, i);
        }
    void drawNode(AKTree* t, i32 i)
        {
        if (i < (i32)0 || t.nodes[i].hidden != (i32)0)
            {
            return;
            }
        i32 k = t.nodes[i].kind;
        // A native NSTableView (realizeTree) covers the table's whole area interactively, so don't
        // draw the box or recurse into its rows/cells; headless falls through and draws the subtree.
        if ((k == (i32)UXKindTable || k == (i32)UXKindTextView || k == (i32)UXKindHTMLView) && self.nativeUI() != (i32)0)
            {
            return;
            }
        // A native NSScrollView (realizeTree) overlays the scroll view's whole area and draws its
        // document subtree into its own surface, so don't also draw it inline here.
        if (k == (i32)UXKindScroll && self.nativeUI() != (i32)0)
            {
            return;
            }
        // A view that asked for its OWN SURFACE (UXKindSurface) is drawn right here, inline, like any
        // UXKindView: the GL map is painted into this same 2-D pass (the offscreen surface), so a view
        // after it in the tree already lands over it by draw order and needs no native layer.  This
        // is AppKit DECLINING the surface, as every backend without a GL plane does.
        // Interactive: check boxes / radios are native NSButtons (realizeTree), so don't also app-draw
        // the diamond under them.  Headless still draws them (the seam below).
        if ((k == (i32)UXKindCheckbox || k == (i32)UXKindRadio) && self.nativeUI() != (i32)0)
            {
            return;
            }
        // native NSSlider overlays
        if (k == (i32)UXKindSlider && self.nativeUI() != (i32)0)
            {
            return;
            }
        // native NSPopUpButton overlays
        if (k == (i32)UXKindPopup && self.nativeUI() != (i32)0)
            {
            return;
            }
        // native NSStepper overlays
        if (k == (i32)UXKindStepper && self.nativeUI() != (i32)0)
            {
            return;
            }
        // native NSSegmentedControl overlays
        if (k == (i32)UXKindSegmented && self.nativeUI() != (i32)0)
            {
            return;
            }
        // native NSProgressIndicator overlays
        if (k == (i32)UXKindProgress && self.nativeUI() != (i32)0)
            {
            return;
            }
        // Native NSToolbar is WINDOW CHROME — invisible to a content cache, so
        // the capture booth app-draws the fallback instead of showing nothing.
        if (k == (i32)UXKindToolbar && self.nativeUI() != (i32)0 && ux_ak_capture() == (i32)0)
            {
            return;
            }
        // A SHIELD is app-drawn too: it intercepts input, it is not invisible.  Leaving it
        // out of this list is subtle -- the shield keeps working and its drawRect silently
        // stops being called, so an overlay that draws alignment guides goes blank.
        // A GL view is in this list for the same reason the shield is: it has to be able to
        // draw.  What it draws is its SOFTWARE FALLBACK -- the raster it wants when there is
        // no context, which is every backend without GL and the capture booth.  Once makeGL
        // has bound a context the neutral ux_userdraw declines to enter app code at all, so
        // the surface is the picture and this costs one virtual call.
        // A GL VIEW is drawn by the DRIVER here: its texture, as an image, in this very 2-D pass --
        // the map is part of the one surface, not a plane beside it.  Where there is no surface (a
        // backend with no GL, or a context not made yet), fall through to the software fallback.
        if (k == (i32)UXKindGLView)
            {
            i32 gax = (i32)0;
            i32 gay = (i32)0;
            i32 gaw = (i32)0;
            i32 gah = (i32)0;
            self.structAbsFrame((pointer)t, i, &gax, &gay, &gaw, &gah);
            // in the surface's own space, as every other drawing here is: a scroll view's document
            // surface has an origin of its own (setDrawOffset)
            if (ux_ak_gl_draw_view(t.nodes[i].peer, gax - gAKDrawOX, gay - gAKDrawOY, gaw, gah) != (i32)0)
                {
                return;
                }
            }
        if ((k == (i32)UXKindView || k == (i32)UXKindSurface || k == (i32)UXKindShield || k == (i32)UXKindGLView || k == (i32)UXKindCheckbox || k == (i32)UXKindRadio || k == (i32)UXKindToolbar || k == (i32)UXKindTextView) && gAKUserFn != (pointer)0)
            {
            // A view's drawing stays INSIDE ITS FRAME, as an NSView's does: a panel that draws its own
            // page offset by a scroll relies on its box to cut the rest off.
            i32 vx = (i32)0;
            i32 vy = (i32)0;
            i32 vw = (i32)0;
            i32 vh = (i32)0;
            self.structAbsFrame((pointer)t, i, &vx, &vy, &vw, &vh);
            ux_ak_clip_push(vx - gAKDrawOX, vy - gAKDrawOY, vw, vh);
            UXUserDrawFn* f = (UXUserDrawFn*)gAKUserFn; // checkbox/radio: app-drawn on AppKit (no native art yet)
            f((pointer)t.nodes, i, gAKUserUd);
            ux_ak_clip_pop();
            }
        else if (k == (i32)UXKindButton)
            {
            // Interactive mode overlays a real NSButton (see realizeTree), so don't draw an
            // imitation; headless still draws (the pixel tests check it).
            if (self.nativeUI() == (i32)0)
                {
                i32 ax = (i32)0;
                i32 ay = (i32)0;
                i32 w = (i32)0;
                i32 hh = (i32)0;
                self.structAbsFrame((pointer)t, i, &ax, &ay, &w, &hh);
                ux_ak_fill(ax, ay, w, hh, (i32)192, (i32)192, (i32)192, (i32)255); // raised grey box
                if (t.nodes[i].spec != (pointer)0)
                    {
                    i32 c = t.nodes[i].enabled != (i32)0 ? (i32)0 : (i32)128; // black / grey if disabled
                    ux_ak_text((u8*)t.nodes[i].spec, ax + (i32)6, ay + (i32)3, c, c, c, (i32)255, (i32)12);
                    }
                }
            }
        else if (k == (i32)UXKindField)
            {
            // native NSTextField when GUI
            if (self.nativeUI() == (i32)0)
                {
                i32 ax = (i32)0;
                i32 ay = (i32)0;
                i32 w = (i32)0;
                i32 hh = (i32)0;
                self.structAbsFrame((pointer)t, i, &ax, &ay, &w, &hh);
                ux_ak_fill(ax, ay, w, hh, (i32)255, (i32)255, (i32)255, (i32)255); // white field box
                AKField* f = (AKField*)t.nodes[i].spec;
                if (f != (AKField*)0 && f.buf[0] != (u8)0)
                    {
                    ux_ak_text(f.buf, ax + (i32)3, ay + (i32)2, (i32)0, (i32)0, (i32)0, (i32)255, (i32)12);
                    }
                }
            }
        else if (k == (i32)UXKindLabel && t.nodes[i].spec != (pointer)0)
            {
            // native label when GUI
            if (self.nativeUI() == (i32)0)
                {
                i32 ax = (i32)0;
                i32 ay = (i32)0;
                i32 w = (i32)0;
                i32 hh = (i32)0;
                self.structAbsFrame((pointer)t, i, &ax, &ay, &w, &hh);
                // drawn: the style's size, wrapped to the width when the label wraps
                UXLabel* dl = (UXLabel* ?)(Object*)t.nodes[i].peer;
                i32 st = dl != (UXLabel*)0 ? dl.textStyle : (i32)UX_TEXT_BODY;
                i32 sz = UXLabel.textSize(st, false);
                u8* txt = (u8*)t.nodes[i].spec;
                Array<Range>* lines = UXLabel.linesOf(txt, w - (i32)4, sz, dl != (UXLabel*)0 && dl.wraps);
                i32 ly = ay + (i32)2;
                for (u32 li = (u32)0; li < lines.count(); li = li + (u32)1)
                    {
                    Range* rg = (Range* ?)lines.get(li);
                    // a line too long for the label ends in "..." (a wrapped line already fits)
                    u8* piece = UXLabel.fitted(&txt[rg.loc], rg.len, w - (i32)4, sz);
                    ux_ak_text(piece, ax + (i32)2, ly, (i32)0, (i32)0, (i32)0, (i32)255, sz);
                    free((pointer)piece);
                    ly = ly + UXLabel.lineHeight(sz);
                    }
                }
            }
        // A CLIPPING view (setClipsOf: a scroll view's viewport, a table's rows) keeps its whole
        // subtree inside its frame.
        bool clips = t.nodes[i].clips != (i32)0;
        if (clips)
            {
            i32 cx = (i32)0;
            i32 cy = (i32)0;
            i32 cw = (i32)0;
            i32 chh = (i32)0;
            self.structAbsFrame((pointer)t, i, &cx, &cy, &cw, &chh);
            i32 ci = (i32)t.nodes[i].clipIn;
            ux_ak_clip_round(cx - gAKDrawOX + ci, cy - gAKDrawOY + ci, cw - ci * (i32)2, chh - ci * (i32)2, (i32)t.nodes[i].clipR);
            }
        i32 c = t.nodes[i].head;
        while (c >= (i32)0)
            {
            self.drawOne(t, (i32)c);
            c = t.nodes[c].next;
            }
        if (clips)
            {
            ux_ak_clip_pop();
            }
        }
    void treeDraw(pointer tree, i32 start, i32 clx, i32 cly, i32 clw, i32 clh)
        {
        self.drawOne((AKTree*)tree, start);
        }
    // the view is clipped to its frame by this driver's own tree walk
    void endViewDraw(void)
        {
        }
    // ---- offscreen drawing: UXView.renderAt ----
    bool offscreenBegin(i32 w, i32 h)
        {
        if (gAKOffGfx == (UXCocoaGraphics*)0)
            {
            gAKOffGfx = new UXCocoaGraphics();
            }
        return ux_ak_offscreen_begin(w, h) != (i32)0;
        }
    UXGraphics* offscreenBind(i32 x, i32 y, i32 w, i32 h, i32 cx, i32 cy, i32 cw, i32 ch)
        {
        ux_ak_offscreen_clip(cx, cy, cw, ch);
        gAKOffGfx.bind(UXGeom.make((i32)x, (i32)y, (i32)w, (i32)h));
        return gAKOffGfx;
        }
    bool offscreenEnd(u32* out)
        {
        return ux_ak_offscreen_end(out) != (i32)0;
        }
    UXGraphics* beginViewDraw(i32 ax, i32 ay, i32 aw, i32 ah)
        {
        gAKGfx.bind(UXGeom.make((i32)(ax - gAKDrawOX), (i32)(ay - gAKDrawOY), (i32)aw, (i32)ah));
        return gAKGfx;
        }
    void setDrawOffset(i32 x, i32 y)
        {
        gAKDrawOX = x;
        gAKDrawOY = y;
        }
    // NSScrollView owns the offset
    bool scrollsNatively(void)
        {
        return true;
        }

    // True if any ancestor of node i is a table: its rows/cells belong to the native NSTableView,
    // so they must NOT also be realized as standalone native labels.
    i32 isUnderTable(AKTree* t, i32 i)
        {
        i32 p = t.nodes[i].parent;
        while (p >= (i32)0)
            {
            if ((i32)t.nodes[p].kind == (i32)UXKindTable)
                {
                return (i32)1;
                }
            p = t.nodes[p].parent;
            }
        return (i32)0;
        }

    // Native controls (interactive only): reconcile real NSButton/NSTextField/NSTableView subviews
    // with the tree's control nodes — create the missing ones on the window's content view,
    // reposition/re-state the rest.  Called from UXWindow.displayAll (outside the draw), so no
    // re-entrant view mutation.  Headless is a no-op — the controls are drawn (see drawOne).
    // Read a checkbox's / radio's checked state from its neutral peer widget.
    // A control's text alignment, read from its PEER.  Alignment lives on the
    // control rather than in the shadow tree, so this is the read that carries
    // it to the native widget -- the same shape as toggleState below.
    i32 alignOf(pointer peer)
        {
        UXControl* c = (UXControl* ?)(Object*)peer;
        if (c == (UXControl*)0)
            {
            return (i32)UX_ALIGN_LEFT;
            }
        return c.alignment();
        }
    // What the NATIVE control's alignment actually is; see controlEnabled.
    i32 controlAlign(pointer h, i32 i)
        {
        AKTree* t = (AKTree*)h;
        if (t.win <= (i32)0)
            {
            return (i32)-1;
            }
        return ux_ak_control_align(t.win, i);
        }

    i32 toggleState(pointer peer, i32 k)
        {
        if (k == (i32)UXKindCheckbox)
            {
            UXCheckbox* cb = (UXCheckbox* ?)(Object*)peer;
            if (cb != (UXCheckbox*)0 && cb.isChecked())
                {
                return (i32)1;
                }
            }
        else
            {
            UXRadioButton* rb = (UXRadioButton* ?)(Object*)peer;
            if (rb != (UXRadioButton*)0 && rb.isSelected())
                {
                return (i32)1;
                }
            }
        return (i32)0;
        }
    void realizeTree(i32 handle, pointer tree)
        {
        if (self.nativeUI() == (i32)0)
            {
            return;
            }
        AKTree* t = (AKTree*)tree;
        t.win = handle; // so a later tree-only op can still find its controls
        UXWindow* kw = gApp != (UXApplication*)0 ? gApp.windowWithHandle(handle) : (UXWindow*)0;
        // a window's native controls have 4096 places (UX_MAXN in the shim, and the tables here are
        // handle * 4096 + node): a view past them has no control, rather than one in the next window's places
        for (i32 i = (i32)0; i < t.count && i < (i32)4096; i = i + (i32)1)
            {
            if (t.nodes[i].gone != (i32)0)
                {
                continue; // taken out for good: its control is gone and stays gone
                }
            i32 k = (i32)t.nodes[i].kind;
            // a drawn view that takes the keyboard joins AppKit's Tab loop through a focus proxy
            if (k == (i32)UXKindView && kw != (UXWindow*)0 && i < (i32)kw.tree.length())
                {
                UXView* fv = (UXView* ?)kw.tree.viewAt((u32)i);
                if (fv != (UXView*)0 && fv.acceptsFirstResponder())
                    {
                    i32 fx = (i32)0;
                    i32 fy = (i32)0;
                    i32 fw = (i32)0;
                    i32 fh = (i32)0;
                    self.structAbsFrame(tree, i, &fx, &fy, &fw, &fh);
                    // inside a scroll view, the proxy (and the focus ring AppKit draws round it) scrolls
                    // and clips with the document, as a native control there does
                    i32 fs = (i32)t.nodes[i].parent;
                    while (fs >= (i32)0 && !((i32)t.nodes[fs].kind == (i32)UXKindScroll && ux_ak_has_control(handle, fs) != (i32)0))
                        {
                        fs = (i32)t.nodes[fs].parent;
                        }
                    ux_ak_focus_proxy(handle, i, fs, fx, fy, fw, fh, self.effectiveHidden(tree, i));
                    ux_ak_focus_proxy_tab(handle, i, fv.takesTabKey() ? (i32)1 : (i32)0);
                    }
                }
            if (k == (i32)UXKindShield)
                {
                // A bare native view above everything, so a press on a design
                // surface reaches the toolkit rather than the control under it.
                i32 ax = (i32)0;
                i32 ay = (i32)0;
                i32 w = (i32)0;
                i32 hh = (i32)0;
                self.structAbsFrame(tree, i, &ax, &ay, &w, &hh);
                ux_ak_make_shield(handle, ax, ay, w, hh, self.effectiveHidden(tree, i));
                }
            else if (k == (i32)UXKindGLView)
                {
                // The SURFACE, not the context.  A real NSView, placed at the BOTTOM of
                // the content view (the shim does that) so a sibling that paints 2D lands
                // over it, which is the client's two-layer stack.  No context is made
                // here: makeGLContext does that when the app asks, so a view that never
                // asks -- or a run that never realizes at all, like every headless gate --
                // leaves nothing behind.
                //
                // A HEADLESS CLIENT THAT WANTS GL MUST CALL ux_ak_set_capture(1) FIRST.
                // realizeTree returns above when nativeUI() is false, and the surface is
                // made here, so in a plain non-interactive run there is no surface for
                // makeGL to bind and it fails with "no GL context" on a backend whose
                // glKind says otherwise.  Capture mode is the switch that realises
                // WITHOUT showing -- the same "realise without showing" a headless GL
                // gate wants, which is why the portrait pipeline and this share it.
                i32 ax = (i32)0;
                i32 ay = (i32)0;
                i32 w = (i32)0;
                i32 hh = (i32)0;
                self.structAbsFrame(tree, i, &ax, &ay, &w, &hh);
                ux_ak_gl_place(handle, t.nodes[i].peer, ax, ay, w, hh, self.effectiveHidden(tree, i));
                }
            else if (k == (i32)UXKindCheckbox || k == (i32)UXKindRadio)
                {
                // A native NSButton switch/radio.  Title is in spec; the checked/selected state comes
                // from the peer widget every display (the neutral UXCheckbox/UXRadioGroup owns it).
                i32 ax = (i32)0;
                i32 ay = (i32)0;
                i32 w = (i32)0;
                i32 hh = (i32)0;
                self.structAbsFrame(tree, i, &ax, &ay, &w, &hh);
                i32 on = self.toggleState(t.nodes[i].peer, k);
                if (ux_ak_has_control(handle, i) == (i32)0)
                    {
                    u8* title = t.nodes[i].spec != (pointer)0 ? (u8*)t.nodes[i].spec : (u8*)"";
                    i32 flags = on | (k == (i32)UXKindRadio ? (i32)2 : (i32)0);
                    ux_ak_make_check(handle, i, ax, ay, w, hh, title, flags);
                    gAKCtlPeer[handle * (i32)4096 + i] = t.nodes[i].peer;
                    ux_ak_set_control_autoresize(handle, i, (i32)t.nodes[i].autoresize);
                    ux_ak_note_control_frame(handle, i, ax, ay, w, hh); // made at this frame
                    }
                else
                    {
                    if ((i32)t.nodes[i].autoresize == (i32)0)
                        {
                        ux_ak_set_control_frame(handle, i, ax, ay, w, hh);
                        }
                    else
                        {
                        // code moved it (a relayout; shown again after it was laid out hidden, at no size)
                        ux_ak_set_control_frame_if_moved(handle, i, ax, ay, w, hh);
                        }
                    ux_ak_set_control_check(handle, i, on);
                    ux_ak_set_label_text(handle, i, t.nodes[i].spec != (pointer)0 ? (u8*)t.nodes[i].spec : (u8*)"");
                    }
                ux_ak_set_control_hidden(handle, i, self.effectiveHidden(tree, i));
                }
            else if (k == (i32)UXKindSlider)
                {
                // A native NSSlider: the peer UXSlider owns min/max/value; drags flow back via xgAKValueChanged.
                i32 ax = (i32)0;
                i32 ay = (i32)0;
                i32 w = (i32)0;
                i32 hh = (i32)0;
                self.structAbsFrame(tree, i, &ax, &ay, &w, &hh);
                UXSlider* sv = (UXSlider* ?)(Object*)t.nodes[i].peer;
                if (sv != (UXSlider*)0)
                    {
                    if (ux_ak_has_control(handle, i) == (i32)0)
                        {
                        ux_ak_make_slider(handle, i, ax, ay, w, hh, sv.nativeMin(), sv.nativeMax(), sv.nativeValue());
                        gAKCtlPeer[handle * (i32)4096 + i] = t.nodes[i].peer;
                        ux_ak_set_control_autoresize(handle, i, (i32)t.nodes[i].autoresize);
                        ux_ak_note_control_frame(handle, i, ax, ay, w, hh); // made at this frame
                        }
                    else
                        {
                        if ((i32)t.nodes[i].autoresize == (i32)0)
                            {
                            ux_ak_set_control_frame(handle, i, ax, ay, w, hh);
                            }
                        else
                            {
                            ux_ak_set_control_frame_if_moved(handle, i, ax, ay, w, hh); // code moved it (a relayout)
                            }
                        ux_ak_set_slider_value(handle, i, sv.nativeValue());
                        }
                    ux_ak_set_control_hidden(handle, i, self.effectiveHidden(tree, i));
                    }
                }
            else if (k == (i32)UXKindPopup)
                {
                // A native NSPopUpButton: built with its items; items that change are given again, and the
                // selection syncs each display.
                i32 ax = (i32)0;
                i32 ay = (i32)0;
                i32 w = (i32)0;
                i32 hh = (i32)0;
                self.structAbsFrame(tree, i, &ax, &ay, &w, &hh);
                UXPopUpButton* pv = (UXPopUpButton* ?)(Object*)t.nodes[i].peer;
                if (pv != (UXPopUpButton*)0)
                    {
                    if (ux_ak_has_control(handle, i) == (i32)0)
                        {
                        ux_ak_make_popup(handle, i, ax, ay, w, hh);
                        for (i32 j = (i32)0; j < pv.nativeItemCount(); j = j + (i32)1)
                            {
                            ux_ak_popup_add_item(handle, i, pv.nativeItemTitle(j));
                            }
                        ux_ak_popup_select(handle, i, pv.nativeSelected());
                        gAKPopupSig[handle * (i32)4096 + i] = akPopupSig(pv);
                        gAKCtlPeer[handle * (i32)4096 + i] = t.nodes[i].peer;
                        ux_ak_note_control_frame(handle, i, ax, ay, w, hh); // made at this frame
                        ux_ak_set_control_autoresize(handle, i, (i32)t.nodes[i].autoresize);
                        }
                    else
                        {
                        if ((i32)t.nodes[i].autoresize == (i32)0)
                            {
                            ux_ak_set_control_frame(handle, i, ax, ay, w, hh);
                            }
                        else
                            {
                            ux_ak_set_control_frame_if_moved(handle, i, ax, ay, w, hh); // code moved it (a relayout)
                            }
                        // items added, removed or retitled since: given to the native popup again
                        u32 sig = akPopupSig(pv);
                        if (sig != gAKPopupSig[handle * (i32)4096 + i])
                            {
                            ux_ak_popup_clear(handle, i);
                            for (i32 j = (i32)0; j < pv.nativeItemCount(); j = j + (i32)1)
                                {
                                ux_ak_popup_add_item(handle, i, pv.nativeItemTitle(j));
                                }
                            gAKPopupSig[handle * (i32)4096 + i] = sig;
                            }
                        ux_ak_popup_select(handle, i, pv.nativeSelected());
                        }
                    ux_ak_set_control_hidden(handle, i, self.effectiveHidden(tree, i));
                    }
                }
            else if (k == (i32)UXKindStepper)
                {
                i32 ax = (i32)0;
                i32 ay = (i32)0;
                i32 w = (i32)0;
                i32 hh = (i32)0;
                self.structAbsFrame(tree, i, &ax, &ay, &w, &hh);
                UXStepper* sv = (UXStepper* ?)(Object*)t.nodes[i].peer;
                if (sv != (UXStepper*)0)
                    {
                    if (ux_ak_has_control(handle, i) == (i32)0)
                        {
                        ux_ak_make_stepper(handle, i, ax, ay, w, hh, sv.nativeMin(), sv.nativeMax(), sv.nativeStep(), sv.nativeWraps() ? (i32)1 : (i32)0, sv.nativeValue());
                        gAKCtlPeer[handle * (i32)4096 + i] = t.nodes[i].peer;
                        ux_ak_note_control_frame(handle, i, ax, ay, w, hh); // made at this frame
                        ux_ak_set_control_autoresize(handle, i, (i32)t.nodes[i].autoresize);
                        }
                    else
                        {
                        if ((i32)t.nodes[i].autoresize == (i32)0)
                            {
                            ux_ak_set_control_frame(handle, i, ax, ay, w, hh);
                            }
                        else
                            {
                            ux_ak_set_control_frame_if_moved(handle, i, ax, ay, w, hh); // code moved it (a relayout)
                            }
                        ux_ak_set_stepper_value(handle, i, sv.nativeValue());
                        }
                    ux_ak_set_control_hidden(handle, i, self.effectiveHidden(tree, i));
                    }
                }
            else if (k == (i32)UXKindSegmented)
                {
                i32 ax = (i32)0;
                i32 ay = (i32)0;
                i32 w = (i32)0;
                i32 hh = (i32)0;
                self.structAbsFrame(tree, i, &ax, &ay, &w, &hh);
                UXSegmentedControl* gv = (UXSegmentedControl* ?)(Object*)t.nodes[i].peer;
                if (gv != (UXSegmentedControl*)0)
                    {
                    if (ux_ak_has_control(handle, i) == (i32)0)
                        {
                        ux_ak_make_segmented(handle, i, ax, ay, w, hh, gv.nativeSegCount());
                        for (i32 j = (i32)0; j < gv.nativeSegCount(); j = j + (i32)1)
                            {
                            ux_ak_seg_set_label(handle, i, j, gv.nativeSegLabel(j));
                            }
                        ux_ak_seg_select(handle, i, gv.nativeSelectedSeg());
                        gAKSegSig[handle * (i32)4096 + i] = gv.nativeSegsSig();
                        gAKCtlPeer[handle * (i32)4096 + i] = t.nodes[i].peer;
                        ux_ak_note_control_frame(handle, i, ax, ay, w, hh); // made at this frame
                        ux_ak_set_control_autoresize(handle, i, (i32)t.nodes[i].autoresize);
                        }
                    else
                        {
                        if ((i32)t.nodes[i].autoresize == (i32)0)
                            {
                            ux_ak_set_control_frame(handle, i, ax, ay, w, hh);
                            }
                        else
                            {
                            ux_ak_set_control_frame_if_moved(handle, i, ax, ay, w, hh); // code moved it (a relayout)
                            }
                        // segments added or relabelled since the control was made: built again
                        if (gv.nativeSegsSig() != gAKSegSig[handle * (i32)4096 + i])
                            {
                            ux_ak_seg_reset(handle, i, gv.nativeSegCount());
                            for (i32 j = (i32)0; j < gv.nativeSegCount(); j = j + (i32)1)
                                {
                                ux_ak_seg_set_label(handle, i, j, gv.nativeSegLabel(j));
                                }
                            gAKSegSig[handle * (i32)4096 + i] = gv.nativeSegsSig();
                            }
                        ux_ak_seg_select(handle, i, gv.nativeSelectedSeg());
                        }
                    ux_ak_set_control_hidden(handle, i, self.effectiveHidden(tree, i));
                    }
                }
            else if (k == (i32)UXKindProgress)
                {
                i32 ax = (i32)0;
                i32 ay = (i32)0;
                i32 w = (i32)0;
                i32 hh = (i32)0;
                self.structAbsFrame(tree, i, &ax, &ay, &w, &hh);
                UXProgressBar* pgv = (UXProgressBar* ?)(Object*)t.nodes[i].peer;
                if (pgv != (UXProgressBar*)0)
                    {
                    if (ux_ak_has_control(handle, i) == (i32)0)
                        {
                        ux_ak_make_progress(handle, i, ax, ay, w, hh);
                        gAKCtlPeer[handle * (i32)4096 + i] = t.nodes[i].peer;
                        ux_ak_note_control_frame(handle, i, ax, ay, w, hh); // made at this frame
                        ux_ak_set_control_autoresize(handle, i, (i32)t.nodes[i].autoresize);
                        }
                    else if ((i32)t.nodes[i].autoresize == (i32)0)
                        {
                        ux_ak_set_control_frame(handle, i, ax, ay, w, hh);
                        }
                    else
                        {
                        ux_ak_set_control_frame_if_moved(handle, i, ax, ay, w, hh); // code moved it (a relayout)
                        }
                    ux_ak_set_progress(handle, i, pgv.nativeFractionMille(), pgv.nativeIndeterminate());
                    ux_ak_set_control_hidden(handle, i, self.effectiveHidden(tree, i));
                    }
                }
            else if (k == (i32)UXKindToolbar && ux_ak_capture() == (i32)0)
                {
                // A native NSToolbar (window chrome): built from the peer's items, again when the app
                // rearranges them (setItemIdentifiers, resetToDefaults); no subview.
                UXToolbar* tv = (UXToolbar* ?)(Object*)t.nodes[i].peer;
                if (tv != (UXToolbar*)0 && (gAKCtlPeer[handle * (i32)4096 + i] == (pointer)0 || gAKToolbarGen[handle * (i32)4096 + i] != tv.nativeGeneration()))
                    {
                    gAKToolbarGen[handle * (i32)4096 + i] = tv.nativeGeneration();
                    ux_ak_toolbar_begin(handle, i);
                    for (i32 j = (i32)0; j < tv.nativeItemCount(); j = j + (i32)1)
                        {
                        if (tv.nativeItemType(j) == (i32)UXTB_SEARCH)
                            {
                            ux_ak_toolbar_add_search(handle, i, tv.nativeItemTag(j), tv.nativeItemPlaceholder(j), (i32)tv.nativeItemWidth(j));
                            continue;
                            }
                        ux_ak_toolbar_add(handle, i, tv.nativeItemTag(j), tv.nativeItemLabel(j), tv.nativeItemType(j));
                        ux_ak_toolbar_tip(tv.nativeItemTag(j), tv.nativeItemToolTip(j));
                        ux_ak_toolbar_set_enabled(handle, tv.nativeItemTag(j), tv.nativeItemEnabled(j)); // applied as it's made
                        // its picture: the app's own, else the SF Symbol for its UXIcon name, else none
                        UXImage* pic = tv.nativeItemImage(j);
                        if (pic != (UXImage*)0)
                            {
                            i32 pw = pic.width();
                            i32 ph = pic.height();
                            u32* px = (u32*)malloc((u32)(pw * ph) * (u32)4);
                            for (i32 q = (i32)0; q < pw * ph; q = q + (i32)1)
                                {
                                px[q] = pic.pixelRaw(q % pw, q / pw);
                                }
                            ux_ak_toolbar_pixels(tv.nativeItemTag(j), px, pw, ph);
                            free((pointer)px);
                            }
                        else
                            {
                            ux_ak_toolbar_symbol(tv.nativeItemTag(j), UXIcon.sfSymbol(tv.nativeItemIcon(j)));
                            }
                        }
                    // a customisable toolbar: the items the palette offers that are not on the bar, and
                    // the app's default set
                    for (i32 j = (i32)0; j < tv.allowedCount(); j = j + (i32)1)
                        {
                        UXToolbarItem* al = tv.allowedAt(j);
                        if (tv.onBar(al.ident))
                            {
                            continue;
                            }
                        ux_ak_toolbar_allow(al.tag, al.label, al.type == (i32)UXTB_SEARCH ? (i32)1 : (i32)0, (i32)al.natWidth);
                        ux_ak_toolbar_set_enabled(handle, al.tag, tv.isItemEnabled(al.tag) ? (i32)1 : (i32)0);
                        if (al.image == (UXImage*)0 && al.type != (i32)UXTB_SEARCH)
                            {
                            ux_ak_toolbar_symbol(al.tag, UXIcon.sfSymbol(al.icon));
                            }
                        }
                    for (i32 j = (i32)0; j < tv.nativeDefaultCount(); j = j + (i32)1)
                        {
                        ux_ak_toolbar_default(tv.nativeDefaultTag(j), tv.nativeDefaultType(j));
                        }
                    ux_ak_toolbar_options(tv.nativeSelectable(), tv.nativePreference());
                    ux_ak_toolbar_install(handle, i);
                    tv.nativeAttachSearch(handle, i);
                    gAKCtlPeer[handle * (i32)4096 + i] = t.nodes[i].peer; // realized-flag + click-routing peer
                    }
                // a selectable toolbar's selection, as the model has it (setSelectedItem, or a click)
                if (tv != (UXToolbar*)0 && tv.nativeSelectable() != (i32)0)
                    {
                    ux_ak_toolbar_select(handle, tv.nativeSelectedTag());
                    }
                }
            else if (k == (i32)UXKindTextView)
                {
                i32 ax = (i32)0;
                i32 ay = (i32)0;
                i32 w = (i32)0;
                i32 hh = (i32)0;
                self.structAbsFrame(tree, i, &ax, &ay, &w, &hh);
                i32 mask = (i32)t.nodes[i].autoresize;
                if (ux_ak_has_control(handle, i) == (i32)0)
                    {
                    ux_ak_make_textview(handle, i, ax, ay, w, hh);
                    ux_ak_note_control_frame(handle, i, ax, ay, w, hh); // made at this frame
                    ux_ak_set_control_autoresize(handle, i, mask);
                    gAKCtlPeer[handle * (i32)4096 + i] = t.nodes[i].peer;
                    UXTextView* tvp = (UXTextView* ?)(Object*)t.nodes[i].peer;
                    if (tvp != (UXTextView*)0)
                        {
                        tvp.nativeAttach(handle, i);
                        }
                    }
                else if (mask == (i32)0)
                    {
                    ux_ak_set_control_frame(handle, i, ax, ay, w, hh);
                    }
                else
                    {
                    // AppKit moves it on a resize; the toolkit only when code moved it (a form's relayout)
                    ux_ak_set_control_frame_if_moved(handle, i, ax, ay, w, hh);
                    }
                ux_ak_set_control_hidden(handle, i, self.effectiveHidden(tree, i));
                }
            else if (k == (i32)UXKindHTMLView)
                {
                i32 ax = (i32)0;
                i32 ay = (i32)0;
                i32 w = (i32)0;
                i32 hh = (i32)0;
                self.structAbsFrame(tree, i, &ax, &ay, &w, &hh);
                i32 mask = (i32)t.nodes[i].autoresize;
                if (ux_ak_has_control(handle, i) == (i32)0)
                    {
                    ux_ak_make_htmlview(handle, i, ax, ay, w, hh);
                    ux_ak_note_control_frame(handle, i, ax, ay, w, hh); // made at this frame
                    ux_ak_set_control_autoresize(handle, i, mask);
                    gAKCtlPeer[handle * (i32)4096 + i] = t.nodes[i].peer;
                    UXHTMLView* hv = (UXHTMLView* ?)(Object*)t.nodes[i].peer;
                    if (hv != (UXHTMLView*)0)
                        {
                        hv.nativeAttach(handle, i);
                        }
                    }
                else if (mask == (i32)0)
                    {
                    ux_ak_set_control_frame(handle, i, ax, ay, w, hh);
                    }
                else
                    {
                    // AppKit moves it on a resize; the toolkit only when code moved it (a form's relayout)
                    ux_ak_set_control_frame_if_moved(handle, i, ax, ay, w, hh);
                    }
                ux_ak_set_control_hidden(handle, i, self.effectiveHidden(tree, i));
                }
            else if (k == (i32)UXKindTable)
                {
                i32 ax = (i32)0;
                i32 ay = (i32)0;
                i32 w = (i32)0;
                i32 hh = (i32)0;
                self.structAbsFrame(tree, i, &ax, &ay, &w, &hh);
                i32 outline = ((UXTableView*)t.nodes[i].peer).nativeIsOutline(); // tree vs flat list
                if (ux_ak_has_control(handle, i) == (i32)0)
                    {
                    if (outline != (i32)0)
                        {
                        ux_ak_make_outline(handle, i, ax, ay, w, hh, t.nodes[i].peer);
                        self.pushSelection(handle, i, (UXTableView* ?)(Object*)t.nodes[i].peer); // made before it was shown
                        }
                    else
                        {
                        ux_ak_make_table(handle, i, ax, ay, w, hh, t.nodes[i].peer);
                        UXTableView* ntv = (UXTableView* ?)(Object*)t.nodes[i].peer;
                        if (ntv != (UXTableView*)0)
                            {
                            ntv.nativeShown = true; // its cells are read through the NSTableView
                            ux_ak_table_set_alternating(handle, i, ntv.nativeAlternatingRows() ? (i32)1 : (i32)0);
                            self.pushSelection(handle, i, ntv); // a selection made before it was shown
                            }
                        }
                    }
                else
                    {
                    ux_ak_set_control_frame(handle, i, ax, ay, w, hh);
                    UXTableView* stp = (UXTableView* ?)(Object*)t.nodes[i].peer;
                    if (stp != (UXTableView*)0)
                        {
                        ux_ak_table_set_alternating(handle, i, stp.nativeAlternatingRows() ? (i32)1 : (i32)0); // set since it was made
                        }
                    if (outline != (i32)0)
                        {
                        ux_ak_outline_reload(handle, i);
                        }
                    else
                        {
                        ux_ak_table_reload(handle, i);
                        }
                    // A selection the MODEL made (a replay, or app code: selectRow after reloadData) has to
                    // be sent the other way, to a table and an outline (a source list) alike: the native
                    // view is the visible truth and never reads the model back.
                    self.pushSelection(handle, i, (UXTableView* ?)(Object*)t.nodes[i].peer);
                    }
                ux_ak_set_control_hidden(handle, i, self.effectiveHidden(tree, i));
                }
            else if (k == (i32)UXKindScroll && self.isUnderTable(t, i) == (i32)0)
                {
                // A table/outline's OWN scroll child must NOT become a native NSScrollView: the native
                // NSTableView/NSOutlineView already overlays this subtree and provides its own scrolling.
                // Realizing one here (regressed by the native-scroll commit) drew an empty scroll ON TOP
                // of the outline, stealing its clicks (no disclosure) and hiding its selection.  bug 020.
                i32 ax = (i32)0;
                i32 ay = (i32)0;
                i32 w = (i32)0;
                i32 hh = (i32)0;
                self.structAbsFrame(tree, i, &ax, &ay, &w, &hh);
                UXScrollView* svp = (UXScrollView*)t.nodes[i].peer;
                i32 ch = svp.nativeContentHeight();
                if (ux_ak_has_control(handle, i) == (i32)0)
                    {
                    ux_ak_make_scroll(handle, i, ax, ay, w, hh, ch, t.nodes[i].peer);
                    }
                else
                    {
                    ux_ak_set_control_frame(handle, i, ax, ay, w, hh);
                    ux_ak_scroll_reload(handle, i, ch);
                    }
                ux_ak_scroll_style(handle, i, svp.nativeCornerRadius(), svp.nativeBorderRGB());
                ux_ak_set_control_hidden(handle, i, self.effectiveHidden(tree, i));
                }
            else if ((k == (i32)UXKindButton || k == (i32)UXKindField || k == (i32)UXKindLabel) && self.isUnderTable(t, i) == (i32)0)
                {
                i32 ax = (i32)0;
                i32 ay = (i32)0;
                i32 w = (i32)0;
                i32 hh = (i32)0;
                self.structAbsFrame(tree, i, &ax, &ay, &w, &hh);
                i32 mask = (i32)t.nodes[i].autoresize;
                if (ux_ak_has_control(handle, i) == (i32)0)
                    {
                    if (k == (i32)UXKindButton)
                        {
                        u8* title = t.nodes[i].spec != (pointer)0 ? (u8*)t.nodes[i].spec : (u8*)"";
                        ux_ak_make_button(handle, i, ax, ay, w, hh, title);
                        gAKCtlPeer[handle * (i32)4096 + i] = t.nodes[i].peer;
                        UXButton* qb = (UXButton* ?)(Object*)t.nodes[i].peer;
                        if (qb != (UXButton*)0 && qb.quiet)
                            {
                            ux_ak_button_set_quiet(handle, i, (i32)1);
                            }
                        }
                    else if (k == (i32)UXKindField)
                        {
                        AKField* f = (AKField*)t.nodes[i].spec;
                        u8* buf = f != (AKField*)0 ? f.buf : (u8*)0;
                        i32 cap = f != (AKField*)0 ? f.cap : (i32)0;
                        i32 sec = f != (AKField*)0 ? f.secure : (i32)0;
                        ux_ak_make_field(handle, i, ax, ay, w, hh, buf, cap, sec);
                        ux_ak_set_field_sensitive(handle, i, f != (AKField*)0 ? f.sensitive : (i32)0);
                        gAKCtlPeer[handle * (i32)4096 + i] = t.nodes[i].peer; // so onChange can find the field
                        if (f != (AKField*)0 && f.place != (u8*)0)
                            {
                            ux_ak_set_field_placeholder(handle, i, f.place);
                            }
                        gAKFieldPlace[handle * (i32)4096 + i] = f != (AKField*)0 ? (pointer)f.place : (pointer)0;
                        }
                    else
                        {
                        u8* text = t.nodes[i].spec != (pointer)0 ? (u8*)t.nodes[i].spec : (u8*)"";
                        ux_ak_make_label(handle, i, ax, ay, w, hh, text);
                        }
                    ux_ak_note_control_frame(handle, i, ax, ay, w, hh); // made at this frame
                    ux_ak_set_control_autoresize(handle, i, mask); // set once, at creation
                    }
                else
                    {
                    // A masked control is owned by AppKit's autoresizing after placement; re-setting
                    // its frame here (from the unchanged tree) would fight it and undo the live track.
                    if (mask == (i32)0)
                        {
                        ux_ak_set_control_frame(handle, i, ax, ay, w, hh);
                        }
                    else
                        {
                        // AppKit moves it on a resize; the toolkit only when code moved it
                        ux_ak_set_control_frame_if_moved(handle, i, ax, ay, w, hh);
                        }
                    if (k == (i32)UXKindField)
                        {
                        AKField* sf = (AKField*)t.nodes[i].spec;
                        ux_ak_set_field_sensitive(handle, i, sf != (AKField*)0 ? sf.sensitive : (i32)0);
                        ux_ak_update_field(handle, i);
                        }
                    if (k == (i32)UXKindLabel || k == (i32)UXKindButton)
                        {
                        // the text or title as it is now: it may have changed since the control was made
                        u8* text = t.nodes[i].spec != (pointer)0 ? (u8*)t.nodes[i].spec : (u8*)"";
                        ux_ak_set_label_text(handle, i, text);
                        }
                    }
                ux_ak_set_control_enabled(handle, i, (i32)t.nodes[i].enabled);
                ux_ak_set_control_hidden(handle, i, self.effectiveHidden(tree, i));
                }
            // apply the node's INITIAL state to a control created THIS pass —
            // relying on a second display pass to push it is timing, not design
            if (ux_ak_has_control(handle, i) != (i32)0)
                {
                if (t.nodes[i].enabled == (i32)0)
                    {
                    ux_ak_set_control_enabled(handle, i, (i32)0);
                    }
                if (t.nodes[i].hidden != (i32)0)
                    {
                    ux_ak_set_control_hidden(handle, i, (i32)1);
                    }
                // Alignment is pushed EVERY pass, not only on the first: it is
                // changed after realize (an editor's inspector does exactly
                // that), and a first-pass-only push is the bug that made
                // "Checked" go stale on GTK.
                if (k == (i32)UXKindLabel || k == (i32)UXKindField)
                    {
                    ux_ak_set_control_align(handle, i, self.alignOf(t.nodes[i].peer));
                    }
                // wrapping and text style, every pass for the same reason
                UXLabel* lab = (UXLabel* ?)(Object*)t.nodes[i].peer;
                if (k == (i32)UXKindLabel && lab != (UXLabel*)0)
                    {
                    ux_ak_set_label_style(handle, i, lab.wraps ? (i32)1 : (i32)0, lab.textStyle);
                    ux_ak_set_label_selectable(handle, i, lab.nativeSelectable()); // selectable and copyable text
                    }
                UXTextField* edf = (UXTextField* ?)(Object*)t.nodes[i].peer;
                if (k == (i32)UXKindField && edf != (UXTextField*)0)
                    {
                    ux_ak_set_field_editable(handle, i, edf.nativeEditable()); // read-only, still selectable
                    // the placeholder as it is now: setPlaceholder after the field was made reached only
                    // the toolkit (each call keeps a fresh copy, so a different pointer is a new prompt)
                    if ((pointer)edf.place != gAKFieldPlace[handle * (i32)4096 + i])
                        {
                        ux_ak_set_field_placeholder(handle, i, edf.place != (u8*)0 ? edf.place : (u8*)"");
                        gAKFieldPlace[handle * (i32)4096 + i] = (pointer)edf.place;
                        }
                    }
                }
            }
        // Native controls are created FLAT, as children of the window's content view, so a control
        // inside a scroll view's document stayed put when the scroll moved and was not clipped to
        // it.  One pass after the loop (when every control exists) moves each such control into its
        // nearest realized scroll's DOCUMENT view, at a frame relative to it.  A scroll/table/GL
        // node owns its own scrolling and is left where it is (nesting one in another scroll is the
        // bug, not the fix).  Runs before the shield is raised, so the shield still ends up on top.
        for (i32 i = (i32)0; i < t.count; i = i + (i32)1)
            {
            i32 kk = (i32)t.nodes[i].kind;
            if (kk == (i32)UXKindScroll || kk == (i32)UXKindTable || kk == (i32)UXKindGLView)
                {
                continue;
                }
            i32 anc = (i32)t.nodes[i].parent;
            while (anc >= (i32)0)
                {
                if ((i32)t.nodes[anc].kind == (i32)UXKindScroll && ux_ak_has_control(handle, anc) != (i32)0)
                    {
                    i32 ax = (i32)0;
                    i32 ay = (i32)0;
                    i32 aw = (i32)0;
                    i32 ah = (i32)0;
                    self.structAbsFrame(tree, i, &ax, &ay, &aw, &ah);
                    // A masked control is tracked by AppKit, so leave its frame; a mask-free one is
                    // ours to place, relative to the document.
                    i32 setFrame = (i32)t.nodes[i].autoresize == (i32)0 ? (i32)1 : (i32)0;
                    ux_ak_reparent_to_scroll(handle, i, anc, ax, ay, aw, ah, setFrame);
                    break;
                    }
                anc = (i32)t.nodes[anc].parent;
                }
            }
        self.clipNatives(tree, handle); // after the moves into documents
        // Anything realized during THIS pass was added above the shield, so put
        // it back on top.  A shield that stops working the moment the next
        // widget appears is worse than none: it works while you are testing it.
        if (ux_ak_has_shield(handle) != (i32)0)
            {
            ux_ak_raise_shield(handle);
            }
        }

    // ---- text editing (identical logic to the Win32 driver — the driver IS the edit engine) ----
    pointer fieldEditorNew(u8* buf, i32 cap)
        {
        AKField* f = (AKField*)malloc((u32)sizeof(AKField));
        f.buf = buf;
        f.cap = cap;
        f.valid = (u8*)0;
        f.place = (u8*)0;
        f.secure = (i32)0;
        f.sensitive = (i32)0;
        return (pointer)f;
        }
    void fieldEditorSetValid(pointer ed, u8* valid)
        {
        ((AKField*)ed).valid = valid;
        }
    void fieldEditorSetPlaceholder(pointer ed, u8* s)
        {
        ((AKField*)ed).place = s;
        }
    void fieldEditorSetSecure(pointer ed, i32 on)
        {
        ((AKField*)ed).secure = on;
        }
    // the field editor's selection while the field is being edited (code points)
    i32 fieldGetSelection(pointer ed, i32 handle, i32 node, i32* start, i32* length)
        {
        return ux_ak_field_get_selection(handle, node, start, length);
        }
    i32 fieldSetSelection(pointer ed, i32 handle, i32 node, i32 start, i32 length)
        {
        return ux_ak_field_set_selection(handle, node, start, length);
        }
    i32 fieldReplaceSelection(pointer ed, i32 handle, i32 node, u8* text)
        {
        return ux_ak_field_replace_selection(handle, node, text);
        }
    i32 fieldSetText(pointer ed, i32 handle, i32 node, u8* text)
        {
        return ux_ak_field_set_text(handle, node, text);
        }
    void fieldEditorSetSensitive(pointer ed, i32 on)
        {
        ((AKField*)ed).sensitive = on;
        }
    void textViewSetSensitive(i32 handle, i32 node, i32 on)
        {
        ux_ak_textview_sensitive(handle, node, on);
        }
    void fieldEditorFree(pointer ed)
        {
        if (ed != (pointer)0)
            {
            free(ed);
            }
        }

    bool validOk(u8 code, i32 ch)
        {
        if (code == (u8)57)
            {
            return ch >= (i32)48 && ch <= (i32)57;
            }
        if (code == (u8)65)
            {
            return (ch >= (i32)65 && ch <= (i32)90) || ch == (i32)32;
            }
        if (code == (u8)97)
            {
            return (ch >= (i32)97 && ch <= (i32)122) || (ch >= (i32)65 && ch <= (i32)90);
            }
        return true;
        }
    i32 editText(pointer tree, i32 obj, i32 key, i32* caret, i32 mode)
        {
        AKField* f = (AKField*)((AKTree*)tree).nodes[obj].spec;
        if (f == (AKField*)0)
            {
            return (i32)0;
            }
        u8* b = f.buf;
        i32 len = (i32)0;
        while (b[len] != (u8)0)
            {
            len = len + (i32)1;
            }
        i32 c = caret[0];
        if (c < (i32)0)
            {
            c = (i32)0;
            }
        if (c > len)
            {
            c = len;
            }
        if (mode == (i32)UXEditBegin || mode == (i32)UXEditEnd)
            {
            caret[0] = len;
            return (i32)1;
            }
        i32 ch = key & (i32)$FF;
        if (ch == (i32)8)
            {
            if (c == (i32)0)
                {
                return (i32)1;
                }
            for (i32 i = c - (i32)1; i < len; i = i + (i32)1)
                {
                b[i] = b[i + (i32)1];
                }
            caret[0] = c - (i32)1;
            return (i32)1;
            }
        if (ch >= (i32)32 && ch < (i32)127)
            {
            if (len >= f.cap - (i32)1)
                {
                return (i32)1;
                }
            if (f.valid != (u8*)0)
                {
                i32 vn = (i32)0;
                while (f.valid[vn] != (u8)0)
                    {
                    vn = vn + (i32)1;
                    }
                if (c < vn && !self.validOk(f.valid[c], ch))
                    {
                    return (i32)1;
                    }
                }
            for (i32 i = len; i > c; i = i - (i32)1)
                {
                b[i] = b[i - (i32)1];
                }
            b[c] = (u8)ch;
            b[len + (i32)1] = (u8)0;
            caret[0] = c + (i32)1;
            return (i32)1;
            }
        return (i32)0;
        }

    // ---- menus (NSMenu, built from the neutral UXMenuDef — same walk as UXWin32Driver) ---------
    // The model's selection into the native table or outline, when the model changed it (not a click).
    i32 tablesNative(void)
        {
        return (i32)1;
        }
    void pushSelection(i32 handle, i32 node, UXTableView* tv)
        {
        if (tv != (UXTableView*)0 && tv.nativeScrollTarget() >= (i32)0)
            {
            ux_ak_table_scroll_to_row(handle, node, tv.nativeScrollTarget());
            tv.clearNativeScroll();
            }
        if (tv == (UXTableView*)0 || !tv.nativeSelectionNeedsPush())
            {
            return;
            }
        i32 rows[256];
        i32 n = tv.selectedRowList(&rows[(i32)0], (i32)256);
        ux_ak_table_select(handle, node, &rows[(i32)0], n);
        tv.clearNativeSelectionPush();
        }
    i32 menuTag(i32 titleOrd, i32 itemOrd)
        {
        return titleOrd * (i32)256 + itemOrd;
        }
    pointer menuBuild(pointer defs, i32 n, i32 screenW)
        {
        UXMenuDef* d = (UXMenuDef*)defs;
        pointer bar = ux_ak_menu_new();
        ux_ak_set_menu_open_hook((pointer)&xgAKMenuWillOpen); // and before a key equivalent is matched
        pointer open[16]; // the menu being filled at each depth: the title's, then its submenus
        for (i32 t = (i32)0; t < n; t = t + (i32)1)
            {
            i32 depth = (i32)0;
            open[0] = ux_ak_menu_add_title(bar, d[t].title);
            ux_ak_menu_watch(open[0], t); // validated as it opens (UXMenuBar.setValidator)
            u8** items = d[t].items;
            for (i32 j = (i32)0; j < d[t].nitems; j = j + (i32)1)
                {
                u8* s = items[j];
                i32 tag = self.menuTag(t, j);
                pointer sub = open[depth];
                // \x04: a submenu ends
                if (s[0] == (u8)4)
                    {
                    if (depth > (i32)0)
                        {
                        depth = depth - (i32)1;
                        }
                    continue;
                    }
                // \x03: a submenu's item, its own entries following
                bool opens = s[0] == (u8)3;
                if (opens)
                    {
                    s = &s[1];
                    }
                // "-" : a separator
                if (s[0] == (u8)45 && s[1] == (u8)0)
                    {
                    ux_ak_menu_add_item(sub, (u8*)"", tag, (i32)0, (i32)0, (i32)1);
                    }
                else if (opens)
                    {
                    u8* text = s[0] == (u8)1 || s[0] == (u8)2 ? &s[1] : s;
                    pointer child = ux_ak_menu_add_submenu(sub, UXMenuKey.title(text), tag, s[0] == (u8)2 ? (i32)1 : (i32)0);
                    ux_ak_menu_watch(child, t);
                    if (depth < (i32)15)
                        {
                        depth = depth + (i32)1;
                        open[depth] = child;
                        }
                    }
                else
                    {
                    i32 checked = (i32)0;
                    i32 disabled = (i32)0;
                    u8* text = s;
                    // pre-ticked
                    if (s[0] == (u8)1)
                        {
                        checked = (i32)1;
                        text = &s[1];
                        }
                    // disabled
                    else if (s[0] == (u8)2)
                        {
                        disabled = (i32)1;
                        text = &s[1];
                        }
                    ux_ak_menu_add_item(sub, UXMenuKey.title(text), tag, checked, disabled, (i32)0);
                    // AppKit fires a key equivalent itself, before the window sees the key
                    if (UXMenuKey.keyFor(text, true) != (u8)0)
                        {
                        ux_ak_menu_item_keymods(sub, tag, (i32)UXMenuKey.keyFor(text, true), UXMenuKey.modsFor(text, true));
                        }
                    }
                }
            }
        return bar;
        }
    void menuShow(pointer menu, i32 show)
        {
        if (show != (i32)0)
            {
            ux_ak_menu_set_main(menu);
            }
        }
    // NSMenu nests: a submenu's item holds its own menu
    bool menuSubmenus(void)
        {
        return true;
        }
    // ids ARE ordinals
    i32 menuItemOrd(pointer menu, i32 titleOrd, i32 itemObj)
        {
        return itemObj;
        }
    void menuCheck(pointer menu, i32 titleOrd, i32 itemOrd, i32 on)
        {
        ux_ak_menu_check(menu, self.menuTag(titleOrd, itemOrd), on);
        }
    // a changed shortcut, in place: the item's key equivalent and its modifiers (none: cleared)
    void menuSetShortcut(pointer menu, i32 titleOrd, i32 itemOrd, u8* encoded)
        {
        u8* text = encoded[0] == (u8)1 || encoded[0] == (u8)2 ? &encoded[1] : encoded;
        ux_ak_menu_set_keymods(menu, self.menuTag(titleOrd, itemOrd), (i32)UXMenuKey.keyFor(text, true), UXMenuKey.modsFor(text, true));
        }
    // a shortcut being recorded: the window's view takes every key equivalent before the main menu
    void menuSuspendShortcuts(i32 on)
        {
        ux_ak_menu_suspend(on);
        }
    void menuSetTitle(pointer menu, i32 titleOrd, i32 itemOrd, u8* title)
        {
        ux_ak_menu_set_title(menu, self.menuTag(titleOrd, itemOrd), title);
        }
    // For tests: the live title of a built bar's item.
    u8* testMenuTitle(pointer menu, i32 titleOrd, i32 itemOrd)
        {
        u8* buf = (u8*)malloc((u32)256);
        ux_ak_test_menu_title(menu, self.menuTag(titleOrd, itemOrd), buf, (i32)256);
        return buf;
        }
    void menuEnable(pointer menu, i32 titleOrd, i32 itemOrd, i32 on)
        {
        ux_ak_menu_enable(menu, self.menuTag(titleOrd, itemOrd), on);
        }
    void menuRole(pointer menu, i32 titleOrd, i32 itemOrd, u8* role)
        {
        ux_ak_menu_role(menu, titleOrd, itemOrd >= (i32)0 ? self.menuTag(titleOrd, itemOrd) : (i32)-1, role);
        }

    i32 alertRun(i32 icon, u8* lines, u8* buttons, i32 defaultBtn)
        {
        return ux_ak_alert(icon, lines, buttons, defaultBtn);
        }

    // The neutral run loop calls this.  INTERACTIVE: hand the whole loop to [NSApp run] — content
    // events are forwarded to the toolkit by xgAKDispatch, so this blocks until the app is stopped
    // (close box or app.stop()), then reports None (running is already false, so the loop unwinds).
    // HEADLESS: decode one synthesized event from the queue.
    void nextEvent(i32 timeoutMs, UXEvent* ev)
        {
        ev.kind = (u8)UXEventNone;
        if (ux_ak_interactive() != (i32)0)
            {
            ux_ak_run(); // blocks in [NSApp run] until stopped
            // The close box breaks [NSApp run] via ux_ak_stop but does NOT reach the neutral app, so
            // surface it as a Close here -> dispatchEvent calls app.stop() and this loop unwinds
            // (otherwise it would just re-enter [NSApp run] on a window-less app).
            if (ux_ak_quit() != (i32)0)
                {
                ev.kind = (u8)UXEventClose;
                }
            return;
            }
        i32 kind = (i32)0;
        i32 x = (i32)0;
        i32 y = (i32)0;
        i32 key = (i32)0;
        ux_ak_next_event(timeoutMs, &kind, &x, &y, &key);
        ev.kind = (u8)kind;
        ev.x = (i32)x;
        ev.y = (i32)y;
        ev.key = (u16)key;
        if (kind == (i32)UXEventMenuSelect)
            {
            ev.a = x + (i32)2;
            ev.b = y;
            }
        // x carried the handle (headless)
        if (kind == (i32)UXEventResize)
            {
            ev.handle = x;
            }
        }
    void pumpMessages(i32 timeoutMs, UXEvent* ev)
        {
        ev.kind = (u8)UXEventNone;
        }

    i32 liveNativeCount(void)
        {
        return ux_ak_native_count();
        }
    // ---- GL ------------------------------------------------------------------
    // A 3.2 or 4.1 CORE profile: the call set GL.xc compiles GLSL ES 3.00 for, so the
    // answer is GL33 and not a version.  The surface is an NSView realized with the rest
    // of the tree; the context is made only when the app asks, and a view that never
    // asks is an ordinary UXView drawn by drawRect -- which is what a headless run gets.
    i32 glKind(void)
        {
        return ux_ak_gl_kind();
        }
    // No GL plane: the frame is rendered offscreen and the driver paints it into the window's one
    // 2-D pass, ordered with the 2-D views by tree order.
    bool compositesWithGL(void)
        {
        return false;
        }
    // On Apple nothing has to be loaded: the framework's symbols are bound at link time when
    // the process starts, so the answer is a lookup in the loaded images.  The renderer still
    // asks by name, which is what keeps it from knowing that.
    pointer glProc(u8* name)
        {
        return ux_ak_gl_proc(name);
        }
    pointer makeGLContext(pointer view)
        {
        return ux_ak_gl_make(view);
        }
    void destroyGLContext(pointer view)
        {
        ux_ak_gl_destroy(view);
        }
    void resizeGL(pointer view, i32 w, i32 h)
        {
        ux_ak_gl_resize(view, w, h);
        }
    void presentGL(pointer view)
        {
        ux_ak_gl_present(view);
        }
    void glSetSwapInterval(i32 interval)
        {
        ux_ak_gl_vsync(interval);
        }
    // a GL view's drawable (bounds times the backing scale) and its last frame (the IOSurface the
    // view renders into, which keeps it)
    i32 glDrawableSize(pointer view, i32* pw, i32* ph)
        {
        i32 b[4];
        if (ux_ak_gl_backing(view, &b[(i32)0]) == (i32)0)
            {
            return (i32)0;
            }
        pw[0] = b[(i32)2];
        ph[0] = b[(i32)3];
        return (i32)1;
        }
    i32 glReadFrame(pointer view, u32* out, i32 pw, i32 ph)
        {
        return ux_ak_gl_read(view, out, pw, ph);
        }
    // The frame clock.  INTERACTIVE AppKit owns the loop -- nextEvent blocks inside [NSApp run]
    // -- so the driver provides the turns itself and answers true: the shim paces fn by the window's
    // display link (a turn of 30 a second or more) or a timer (a slower one), in the common run-loop
    // modes.  HEADLESS, nextEvent is the neutral loop's
    // and it takes the wait, so the driver hands the work back and answers false.
    bool setTurnHook(turnHook_t* fn, i32 ms)
        {
        if (ux_ak_interactive() != (i32)0)
            {
            gAKTurnFn = fn;
            ux_ak_set_turn_hook(fn != (turnHook_t*)0 ? (pointer)&uxAKTurn : (pointer)0, ms);
            return true;
            }
        ux_ak_set_turn_hook((pointer)0, (i32)0);
        return false;
        }
    // Posted work: a wake puts one block on the main dispatch queue, which [NSApp run] and the
    // headless nextEventMatchingMask both serve, in every run-loop mode a modal loop uses.
    void setPostedHook(turnHook_t* fn)
        {
        ux_ak_set_posted_hook((pointer)fn);
        }
    void wakeForPosted(void)
        {
        ux_ak_wake_posted();
        }
    // busy: an NSProcessInfo activity (user-initiated, idle sleep allowed), which keeps App Nap off
    void setBusy(bool busy, u8* reason)
        {
        ux_ak_set_busy(busy ? (i32)1 : (i32)0, reason);
        }

    i32 formFactorClass(void)
        {
        return (i32)UX_FORM_DESKTOP;
        }
    // the desktop has no orientation axis
    i32 orientation(void)
        {
        return (i32)UX_ORIENT_NONE;
        }
    bool driverOwnsRunLoop(void)
        {
        return false;
        }

    // the application's lifecycle (UXViewDriver).  Through UXApplication.setDriver a Mac app shows
    // its windows and [NSApp run] owns the loop, as on every other backend, unless it asks for
    // headless; the AppKit-only setInteractive / attachApp below stay for code that calls them.
    void appAttached(pointer app)
        {
        self.attachApp((UXApplication*)(Object*)app);
        if (!gAKHeadless)
            {
            ux_ak_set_interactive((i32)1);
            }
        }
    // UXApplication.replyToQuit after a UX_QUIT_LATER: AppKit waits for it (NSTerminateLater).
    void quitReply(bool ok)
        {
        ux_ak_quit_reply(ok ? (i32)1 : (i32)0);
        }
    void requestStop(void)
        {
        if (ux_ak_interactive() != (i32)0)
            {
            ux_ak_stop(); // [NSApp run] does not look at `running` until an event comes
            }
        }
    // headless: no window shown, painted offscreen, and a GL view still gets its context
    void setHeadless(bool on)
        {
        gAKHeadless = on;
        ux_ak_set_interactive(on ? (i32)0 : (i32)1);
        ux_ak_set_capture(on ? (i32)1 : (i32)0);
        }
    bool stopAfterMs(i32 ms)
        {
        if (ux_ak_interactive() == (i32)0)
            {
            return false; // headless: the neutral loop runs, and keeps the time itself
            }
        ux_ak_close_after_ms(ms);
        return true;
        }
    void runLoop(void)
        {
        }

    // ---- AppKit-specific (not part of UXViewDriver) --------------------------
    // GUI mode: show windows and let [NSApp run] own the loop.  A test leaves this off (headless:
    // offscreen paint + synthetic events).  Call before boot.
    void setInteractive(bool on)
        {
        ux_ak_set_interactive(on ? (i32)1 : (i32)0);
        }
    // Wire native event forwarding to `app` (interactive).  Call after creating the UXApplication.
    void attachApp(UXApplication* app)
        {
        gAKApp = app;
        ux_ak_set_dispatch((pointer)&xgAKDispatch);
        ux_ak_set_file_drop((pointer)&xgAKFileDrop);
        ux_ak_set_item_drop((pointer)&xgAKItemDrop);
        ux_ak_set_item_hover((pointer)&xgAKItemHover);
        ux_ak_set_file_hover((pointer)&xgAKFileHover);
        ux_ak_set_row_drag_began((pointer)&xgAKRowDragBegan);
        ux_ak_set_control_fire((pointer)&xgAKFireControl);
        ux_ak_set_value_changed((pointer)&xgAKValueChanged); // slider/stepper/... value changes
        }
    }
