// UXIosDriver.xc — the iOS realization of UXViewDriver: the fifth backend, and
// AppKit's sibling by design (private:PLAN-UXKIT.md phase 1, corrected model): the
// framework's founding pattern is USE THE NATIVE UI — GEM's AES objects, Win32
// HWNDs, AppKit NSControls — and here that means real UIKit views, with all of
// Apple's polish inherited rather than re-earned.
//
// The run loop is the settled B + A shape (spikes/ios-loop, PASS): UIKit owns
// the main thread's loop; UXApplication.run()'s iOS inside enters the shell
// (ux_ios_shell_run == UIApplicationMain) and the app starts from
// didFinishLaunching.  Nothing here blocks: input arrives as target-actions
// through the control-fire seam, exactly the mac driver's notification model.
//
// Bring-up state (the ios-real gate): windows, the shadow tree, custom-view
// painting through CGContext (UXIosGraphics), native UIButton/UILabel overlays
// via realizeTree, the fire-by-peer action path, time/settings/measurement.
// Deliberately stubbed, each with its milestone: menus (UIMenu), alertRun
// (UIAlertController + nested CFRunLoop — the sync-modal shape), UIScrollView
// containers, the field overlay (UITextField), tables (UITableView), and the
// ring-fed nextEvent (ios-loop).  formFactorClass answers phone/tablet from
// the idiom — the first backend that does not say desktop.
#import "UXViewDriver.xc"
#import "UXAuthSession.xc" // ux_auth_finished: the shim ends a sign-in through it
#import "UXNotifier.xc"
#import "UXCamera.xc"   // ux_camera_event: the shim's frames and refusals
#import "UXBackgroundRefresh.xc" // ux_bg_run: the shim runs a refresh through it    // ux_notify_permission / ux_notify_opened: the shim answers through them
#import "UXGeometry.xc"
#import "UXGraphics.xc"
#import "UXIosGraphics.xc"
#import "UXEvent.xc"
#import "UXControl.xc"
#import "UXChoiceSheet.xc" // uxChoiceSheetPressed: the action sheet answers through it
#import "UXSlider.xc"           // native UISlider overlay reads/writes this widget's value
#import "UXStepper.xc"          // native UIStepper overlay
#import "UXPopUpButton.xc"      // native UIButton+UIMenu pull-down
#import "UXSegmentedControl.xc" // native UISegmentedControl overlay
#import "UXToolbar.xc"          // native UIToolbar
#import "UXProgressBar.xc"      // native UIProgressView overlay
#import "UXTouch.xc"              // drawn content's touches -> mouse events
#import "UXNavigationController.xc" // a user's pop on the native stack comes back through uxNavNativePopped
#import "UXTableView.xc"        // the native UITableView reads its rows from the peer table
#import "UXScrollView.xc"       // a scroll view is a UIScrollView
#import "UXTextView.xc"         // a UITextView edits it
#import "UXOutlineView.xc"      // a source list's badges, headings and icons
#import "UXHTMLView.xc"         // a sandboxed WKWebView shows it
#import "UXPrint.xc"            // printing, through the same sandboxed web view
#import "UXMenuEncode.xc"       // the app's menus, handed to the "more" button as one string
#import "UXApplication.xc"      // gApp: the driver-owned loop starts the delegate, and stop() quits
#import "UXLibc.xc"
#import "UXFileIO.xc"         // the save panel's sink: a write to its path is copied on to the chosen document

// The shim (libUXIos.m).  Primitive signatures only — no CGRect crosses into xtc.
i32 ux_ios_boot(i32* w, i32* h);
i32 ux_ios_alert(i32 icon, u8* lines, u8* buttons, i32 defBtn);
i32 ux_ios_form_factor(void);
i32 ux_ios_orientation(void); // 1 portrait, 2 landscape
pointer ux_ios_nav_attach(i32 win, i32 navId, i32 x, i32 y, i32 w, i32 h);
void ux_ios_nav_push(pointer nav, u8* title, i32 animated);
void ux_ios_nav_pop(pointer nav, i32 animated);
void ux_ios_set_nav_popped(pointer fn);
// The native table (UITableView), fed by the peer UXTableView through these hooks.
void ux_ios_set_table_hooks(pointer rows, pointer cell, pointer cols, pointer title, pointer width, pointer multi, pointer selset);
void ux_ios_make_table(i32 handle, i32 node, i32 x, i32 y, i32 w, i32 h, pointer peer, i32 outline);
void ux_ios_set_outline_hooks(pointer level, pointer disclosure, pointer toggle);
void ux_ios_set_table_cell_hooks(pointer drawn, pointer drawcell, pointer height);
void ux_ios_set_table_refresh_hook(pointer fn);
void ux_ios_set_table_swipe_hooks(pointer count, pointer title, pointer color, pointer style, pointer chose);
void ux_ios_set_table_menu_hook(pointer fn);
i32 ux_ios_menu_popup(i32 handle, pointer titles, pointer flags, i32 n, i32 x, i32 y);
void ux_ios_set_sheet_hook(pointer fn);
i32 ux_ios_auth_start(i32 handle, u8* url, u8* scheme, i32 ephemeral, pointer sess);
void ux_ios_auth_cancel(pointer sess);
void ux_ios_set_auth_hook(pointer fn);
void ux_ios_set_notify_hooks(pointer answer, pointer opened);
void ux_ios_set_camera_hook(pointer fn);
i32 ux_ios_camera_open(i32 facing);
i32 ux_ios_camera_frame(u8* buf, i32 cap, i32* w, i32* h);
void ux_ios_camera_close(void);
void ux_ios_set_bg_hook(pointer fn);
i32 ux_ios_bg_start(u8* ident, i32 secs, pointer peer);
void ux_ios_bg_done(pointer peer, i32 ok);
void ux_ios_bg_stop(u8* ident);
void ux_ios_notify_boot(void);
i32 ux_ios_notify_permission(void);
i32 ux_ios_notify_request(void);
i32 ux_ios_notify_post(u8* ident, u8* title, u8* body);
void ux_ios_notify_remove(u8* ident);
i32 ux_ios_notify_badge(i32 n);
i32 ux_ios_open_file(u8* path, u8* mime);
i32 ux_ios_open_url(u8* url);
void ux_ios_set_notify_action_hook(pointer fn);
i32 ux_ios_notify_supports_actions(void);
i32 ux_ios_notify_category(u8* ident, u8* spec);
i32 ux_ios_notify_post_category(u8* ident, u8* title, u8* body, u8* category);
void ux_ios_window_make_sheet(i32 handle, i32 parent, i32 style);
void ux_ios_table_attach_refresh(i32 handle, i32 node);
void ux_ios_table_set_refreshing(i32 handle, i32 node, i32 on);
void ux_ios_set_sourcelist_hooks(pointer isSourceList, pointer badge, pointer group, pointer icon);
// The app's menus, from a "more" button (UXMenuEncode's string); a pick comes back as (title, item).
void ux_ios_set_menu_pick(pointer fn);
void ux_ios_menu_set(u8* enc);
void ux_ios_menu_state(i32 t, i32 j, i32 what, i32 on);
// The system document picker (import mode); the picked document's private copy's path.
i32 ux_ios_file_open(u8* out, i32 cap);
i32 ux_ios_window_snapshot(i32 handle, i32 x, i32 y, i32 w, i32 h, u32* out);
// The export picker for the save panel, and the copy on to the chosen document after a write.
i32 ux_ios_file_save(u8* defaultName, u8* out, i32 cap);
i32 ux_ios_file_written(u8* path);
i32 ux_ios_file_matches(u8* path);   // the chosen document read back: still the same bytes
// The system colour and font pickers, modal.
i32 ux_ios_pick_color(i32 r, i32 g, i32 b, i32* outR, i32* outG, i32* outB);
i32 ux_ios_pick_font(i32 inSize, u8* outFamily, i32 cap, i32* outSize, i32* outBold, i32* outItalic);
// GL (OpenGL ES 3, offscreen): entry points, a context per view, its resize, present and paint.
pointer ux_ios_gl_proc(u8* name);
pointer ux_ios_gl_make(pointer view, i32 w, i32 h);
void ux_ios_gl_resize(pointer view, i32 w, i32 h);
void ux_ios_gl_destroy(pointer view);
void ux_ios_gl_present(pointer view);
i32 ux_ios_gl_paint(pointer view, i32 win, i32 x, i32 y, i32 w, i32 h);
void ux_ios_table_reload(i32 handle, i32 node);
void ux_ios_table_select(i32 handle, i32 node, i32* rows, i32 n);
void ux_ios_table_scroll_to(i32 handle, i32 node, i32 row);
void ux_ios_set_touch(pointer fn);
// native scroll containers: a UIScrollView whose document view draws the scroll view's subtree
void ux_ios_set_scroll_content(pointer fn);
void ux_ios_make_scroll(i32 handle, i32 node, i32 x, i32 y, i32 w, i32 h, i32 contentH, pointer sv, i32 docX, i32 docY);
void ux_ios_scroll_reload(i32 handle, i32 node, i32 w, i32 h, i32 contentH, i32 docX, i32 docY);
void ux_ios_scroll_set(i32 handle, i32 node, i32 px);
i32 ux_ios_scroll_get(i32 handle, i32 node);
void ux_ios_scroll_style(i32 handle, i32 node, i32 radius, i32 rgb);
void ux_ios_reparent_to_scroll(i32 handle, i32 node, i32 scrollNode, i32 ax, i32 ay);
i32 ux_ios_window_create(i32 x, i32 y, i32 w, i32 h);
void ux_ios_window_set_content(i32 handle, pointer fn, pointer ud);
void ux_ios_window_open(i32 handle, i32 x, i32 y, i32 w, i32 h);
void ux_ios_window_front(i32 handle);
void ux_ios_window_close(i32 handle);
i32 ux_ios_window_set_private(i32 handle, i32 on);
i32 ux_ios_test_private_cover(i32 leaving);
void ux_ios_window_invalidate(i32 handle);
void ux_ios_content_geometry(i32 handle, i32* w, i32* h);
i32 ux_ios_native_count(void);
i32 ux_ios_has_control(i32 handle, i32 node);
void ux_ios_node_gone(i32 handle, i32 node);
void ux_ios_acc_control(i32 handle, i32 node, i32 role, u8* label, u8* hint, u8* value);
void ux_ios_acc_begin(i32 handle);
void ux_ios_acc_hide(i32 handle, i32 node);
void ux_ios_acc_element(i32 handle, i32 x, i32 y, i32 w, i32 h, i32 role, u8* label, u8* hint, u8* value);
void ux_ios_acc_end(i32 handle);
void ux_ios_acc_announce(u8* text);
void ux_ios_make_button(i32 handle, i32 node, i32 x, i32 y, i32 w, i32 h, u8* title);
void ux_ios_set_control_clip(i32 handle, i32 node, i32 x, i32 y, i32 w, i32 h, i32 on);
void ux_ios_button_set_quiet(i32 handle, i32 node, i32 on);
i32 ux_ios_test_button_quiet(i32 handle, i32 node);
i32 ux_ios_quiet_button_natural_width(u8* text);
void ux_ios_make_label(i32 handle, i32 node, i32 x, i32 y, i32 w, i32 h, u8* text);
void ux_ios_set_label_style(i32 handle, i32 node, i32 wraps, i32 style); // UXLabel.setWraps / setTextStyle
i32 ux_ios_label_text_size(i32 style);                                     // the size it draws a style in
void ux_ios_set_choice_hook(pointer fn);                                   // UXChoiceSheet: the answer
i32 ux_ios_choice_show(i32 handle, i32 x, i32 y, i32 w, i32 h, u8* title, u8* text, pointer titles, pointer flags, i32 n, u8* cancel);
void ux_ios_choice_dismiss(void);
i32 ux_ios_choice_is_up(void);
void ux_ios_set_control_align(i32 handle, i32 node, i32 a);                // a label's / field's alignment
void ux_ios_set_control_frame(i32 handle, i32 node, i32 x, i32 y, i32 w, i32 h);
void ux_ios_set_control_enabled(i32 handle, i32 node, i32 on);
void ux_ios_set_control_hidden(i32 handle, i32 node, i32 on);
void ux_ios_set_control_fire(pointer fn);
void ux_ios_set_value_changed(pointer fn);
void ux_ios_make_switch(i32 handle, i32 node, i32 x, i32 y, i32 w, i32 h, u8* title, i32 on);
void ux_ios_set_switch(i32 handle, i32 node, i32 on);
void ux_ios_make_shield(i32 handle, i32 x, i32 y, i32 w, i32 h, i32 hidden);
i32 ux_ios_gl_drawable(pointer view, i32* pw, i32* ph);
i32 ux_ios_gl_read(pointer view, u32* out, i32 pw, i32 ph);
void ux_ios_raise_shield(i32 handle);
void ux_ios_make_radio(i32 handle, i32 node, i32 x, i32 y, i32 w, i32 h, u8* title, i32 on);
void ux_ios_set_radio(i32 handle, i32 node, i32 on);
void ux_ios_make_slider(i32 handle, i32 node, i32 x, i32 y, i32 w, i32 h, i32 lo, i32 hi, i32 val);
void ux_ios_set_slider_value(i32 handle, i32 node, i32 val);
void ux_ios_make_stepper(i32 handle, i32 node, i32 x, i32 y, i32 w, i32 h, i32 lo, i32 hi, i32 step, i32 wraps, i32 val);
void ux_ios_set_stepper_value(i32 handle, i32 node, i32 val);
void ux_ios_make_progress(i32 handle, i32 node, i32 x, i32 y, i32 w, i32 h, i32 mille);
void ux_ios_set_progress(i32 handle, i32 node, i32 mille, i32 indeterminate);
void ux_ios_make_segmented(i32 handle, i32 node, i32 x, i32 y, i32 w, i32 h, i32 nseg);
void ux_ios_seg_reset(i32 handle, i32 node, i32 nseg);
void ux_ios_seg_set_label(i32 handle, i32 node, i32 seg, u8* label);
void ux_ios_seg_select(i32 handle, i32 node, i32 seg);
// the toolbar: a real UIToolbar; type is UXTB_ITEM / SPACE / FLEX / SEP
void ux_ios_make_toolbar(i32 handle, i32 node, i32 x, i32 y, i32 w, i32 h);
void ux_ios_toolbar_add(i32 handle, i32 node, i32 type, u8* label, i32 tag);
void ux_ios_toolbar_add_search(i32 handle, i32 node, i32 tag, u8* prompt, i32 width);
void ux_ios_toolbar_search_set(i32 handle, i32 node, i32 tag, u8* text);
i32 ux_ios_toolbar_search_focus(i32 handle, i32 node, i32 tag);
i32 ux_ios_toolbar_search_has_focus(i32 handle, i32 node, i32 tag);
void ux_ios_set_toolbar_search_hooks(pointer changed, pointer submitted);
void ux_ios_toolbar_symbol(i32 handle, i32 node, i32 tag, u8* sym);
void ux_ios_toolbar_set_enabled(i32 handle, i32 node, i32 tag, i32 on);
i32 ux_ios_test_toolbar_item_enabled(i32 handle, i32 node, i32 tag);
void ux_ios_toolbar_pixels(i32 handle, i32 node, i32 tag, u32* argb, i32 w, i32 h);
void ux_ios_make_popup(i32 handle, i32 node, i32 x, i32 y, i32 w, i32 h);
void ux_ios_set_field_hooks(pointer fn);
void ux_ios_set_field_submit_hooks(pointer fn);
void ux_ios_set_field_end_hooks(pointer fn);
void ux_ios_set_field_begin_hooks(pointer fn);
void ux_ios_set_field_key_hooks(pointer fn);
i32 ux_ios_field_get_selection(i32 handle, i32 node, i32* start, i32* length);
i32 ux_ios_field_set_selection(i32 handle, i32 node, i32 start, i32 length);
i32 ux_ios_offscreen_begin(i32 w, i32 h);
void ux_ios_offscreen_clip(i32 x, i32 y, i32 w, i32 h);
i32 ux_ios_offscreen_end(u32* out);
i32 ux_ios_field_set_text(i32 handle, i32 node, u8* text);
i32 ux_ios_field_replace_selection(i32 handle, i32 node, u8* text);
void ux_ios_make_field(i32 handle, i32 node, i32 x, i32 y, i32 w, i32 h, u8* buf, i32 cap, i32 secure);
// The native text view (UXTextView): a UITextView.
void ux_ios_make_textview(i32 handle, i32 node, i32 x, i32 y, i32 w, i32 h);
void ux_ios_textview_set_hooks(pointer changed, pointer selected, pointer undo, pointer can);
void ux_ios_textview_set_edge_hook(pointer fn);
void ux_ios_textview_set_click_hook(pointer fn); // a tap in a read-only text view: its byte offset
void ux_ios_set_key_hook(pointer fn);
void ux_ios_view_took_focus(i32 handle);
void ux_ios_field_focus(i32 handle, i32 node);
void ux_ios_make_htmlview(i32 handle, i32 node, i32 x, i32 y, i32 w, i32 h);
void ux_ios_htmlview_load(i32 handle, i32 node, u8 * html, i32 nbytes);
i32 ux_ios_htmlview_ready(i32 handle, i32 node);
void ux_ios_htmlview_text(i32 handle, i32 node, u8 * text, i32 nbytes);
i32 ux_ios_htmlview_eval(i32 handle, i32 node, u8* expr, u8* out, i32 cap);
void ux_ios_htmlview_set_hooks(pointer resource, pointer link);
void ux_ios_print_set_hook(pointer done);
i32 ux_ios_print_html(i32 job, u8* html, i32 nbytes, u8* title, u8* pdfPath);
i32 ux_ios_print_image(i32 job, u8* rgba, i32 w, i32 h, u8* title, u8* pdfPath);
void ux_ios_htmlview_reply(pointer reply, u8 * bytes, i32 n, u8 * mime);
void ux_ios_textview_set_all(i32 handle, i32 node, u8* text, i32 nbytes, i32* runs, i32 nruns);
void ux_ios_textview_replace(i32 handle, i32 node, i32 start, i32 len, u8* text, i32 nbytes, i32* runs, i32 nruns,
                             i32 attrsOnly);
void ux_ios_textview_size(i32 handle, i32 node, i32* nbytes, i32* nruns);
i32 ux_ios_textview_read(i32 handle, i32 node, u8* buf, i32 cap, i32* runs, i32 maxRuns);
void ux_ios_textview_selection(i32 handle, i32 node, i32* start, i32* len);
void ux_ios_textview_set_selection(i32 handle, i32 node, i32 start, i32 len);
void ux_ios_textview_set_typing(i32 handle, i32 node, i32 flags, i32 colour, i32 size);
void ux_ios_text_font_name(i32 index, u8* name);
i32 ux_ios_text_font_families(u8* buf, i32 cap);
void ux_ios_textview_focus(i32 handle, i32 node);
i32 ux_ios_textview_has_focus(i32 handle, i32 node);
void ux_ios_textview_set_editable(i32 handle, i32 node, i32 on);
void ux_ios_textview_set_embedded(i32 handle, i32 node, i32 on);
void ux_ios_textview_set_spelling(i32 handle, i32 node, i32 flags);
i32 ux_ios_textview_spelling(i32 handle, i32 node);
void ux_ios_textview_set_placeholder(i32 handle, i32 node, u8* text);
void ux_ios_set_field_placeholder(i32 handle, i32 node, u8* text);
i32 ux_ios_textview_content_height(i32 handle, i32 node, i32 width);
void ux_ios_textview_set_look(i32 handle, i32 node, i32 bg, i32 ink, i32 caret, i32 sel, i32 size, i32 mono);
void ux_ios_update_field(i32 handle, i32 node);
void ux_ios_set_sensitive(i32 handle, i32 node, i32 on);
void ux_ios_set_keyboard(i32 handle, i32 node, i32 kind);
void ux_ios_set_control_text(i32 handle, i32 node, u8* text);
i32 ux_ios_control_natural_width(i32 kind, u8* text);
void ux_ios_popup_add_item(i32 handle, i32 node, u8* title);
void ux_ios_popup_select(i32 handle, i32 node, i32 i);
void ux_ios_popup_clear(i32 handle, i32 node);
i32 ux_ios_test_popup_count(i32 handle, i32 node);
void ux_ios_set_entry(pointer fn);
void ux_ios_set_turn_hook(pointer fn, i32 ms);
void ux_ios_set_posted_hook(pointer fn);
void ux_ios_wake_posted(void); // any thread
void ux_ios_set_busy(i32 on, u8* reason);
void ux_ios_shell_run(void);
void ux_ios_quit(i32 rc);
void ux_ios_clip(i32 x, i32 y, i32 w, i32 h);
void ux_ios_clip_end(void);
void ux_ios_clip_round(i32 x, i32 y, i32 w, i32 h, i32 r); // ...with rounded corners
i32 ux_ios_text_width(u8* s, i32 size);
i32 ux_ios_text_width_font(u8* s, u8* family, i32 size, i32 bold, i32 italic);
i32 ux_ios_text_width_weight(u8* s, u8* family, i32 size, i32 weight, i32 italic);
i32 ux_ios_text_ascent(u8* family, i32 size, i32 weight, i32 italic);
i32 ux_ios_now_ms(void);
void ux_ios_now_utc(i32* out7);
i32 ux_ios_local_offset_minutes(void);
i32 ux_ios_setting_get(u8* domain, u8* key, u8* out, i32 cap);
i32 ux_ios_setting_set(u8* domain, u8* key, u8* value);
i32 ux_ios_setting_remove(u8* domain, u8* key);

// The draw-seam callbacks (§4 rule: these signatures ARE the ABI).
typedef i32 UXIosUserDrawFn(pointer tree, i32 obj, pointer ud);

// ── the shadow tree (the shared shape: Win32/AppKit/web) ────────────────────
struct IONode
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
    pointer spec;
    i32 next;
    i32 head;
    i32 tail;
    i32 parent;
    pointer peer;
    i32 gone; // its view was taken out for good and its control taken down (structNodeGone)
    } struct IOTree
    {
    IONode* nodes;
    i32 count;
    i32 cap;
    i32 win;
    }

    struct IOField
    {
    u8* buf;
    i32 cap;
    u8* valid;
    u8* place;
    i32 secure;
    }

    // ── driver state ────────────────────────────────────────────────────────────
    UXIosGraphics* gIosGfx;
    UXIosGraphics* gIosGfxOff; // UXView.renderAt's, bound per view into the offscreen bitmap
i32 gIosDrawOX;
i32 gIosDrawOY;
pointer gIosUserFn;
pointer gIosUserUd;
IOTree* gIosDrawTree;

// A native control was tapped: fire its neutral widget's action directly, by
// (handle, node) — the mac driver's fire-by-peer pattern, verbatim.
pointer gIosCtlPeer[65536]; // [handle*1024 + node] -> the control's neutral widget
UXEvent* gIosClickEvent;
// The driver-owned loop's start moment: didFinishLaunching lands here, and the
// neutral delegate starts exactly where the desktop loop would have started it.
// Table-data trampolines for the native UITableView: the shim calls these with the peer UXTableView.
// A long press on a native table's row (or VoiceOver's "Show menu" on it): the row's context menu.
i32 xgIosTableMenu(pointer t, i32 row, i32 x, i32 y)
    {
    UXTableView* tv = (UXTableView* ?)(Object*)t;
    return tv != (UXTableView*)0 && tv.pressRowMenu(row, x, y) ? (i32)1 : (i32)0;
    }
i32 xgIosTableRows(pointer tbl)
    {
    return ((UXTableView* ?)(Object*)tbl).nativeRowCount();
    }
u8* xgIosTableCell(pointer tbl, i32 r, i32 c)
    {
    return ((UXTableView* ?)(Object*)tbl).nativeCellText(r, c);
    }
i32 xgIosTableCols(pointer tbl)
    {
    return ((UXTableView* ?)(Object*)tbl).numberOfColumns();
    }
u8* xgIosTableColTitle(pointer tbl, i32 c)
    {
    return ((UXTableView* ?)(Object*)tbl).columnTitle(c);
    }
i32 xgIosTableColWidth(pointer tbl, i32 c)
    {
    return (i32)((UXTableView* ?)(Object*)tbl).columnWidth(c);
    }
i32 xgIosTableMulti(pointer tbl)
    {
    return ((UXTableView* ?)(Object*)tbl).nativeAllowsMultiple();
    }
// A pick from the "more" button's menu: the same event a desktop's menu bar sends (a = the title's
// object number, title + 2, as handleSelection expects; b = the item).
UXEvent* gIosMenuEvent;
void xgIosMenuPick(i32 t, i32 j)
    {
    if (gApp == (UXApplication*)0)
        {
        return;
        }
    if (gIosMenuEvent == (UXEvent*)0)
        {
        gIosMenuEvent = new UXEvent();
        }
    gIosMenuEvent.init();
    gIosMenuEvent.kind = (u8)UXEventMenuSelect;
    gIosMenuEvent.a = t + (i32)2;
    gIosMenuEvent.b = j;
    gApp.dispatchEvent(gIosMenuEvent);
    gApp.displayIfNeeded();
    }
// An outline's rows: depth, disclosure (bit 0 can open, bit 1 open), and a chevron tap.
// The source-list look, by row, for an outline (0 for a plain table).
i32 xgIosTableIsSourceList(pointer tbl)
    {
    UXOutlineView* o = (UXOutlineView* ?)(Object*)tbl;
    return o != (UXOutlineView*)0 ? o.nativeIsSourceList() : (i32)0;
    }
u8* xgIosTableBadge(pointer tbl, i32 r)
    {
    UXOutlineView* o = (UXOutlineView* ?)(Object*)tbl;
    return o != (UXOutlineView*)0 ? o.rowBadge(r) : (u8*)0;
    }
i32 xgIosTableGroup(pointer tbl, i32 r)
    {
    UXOutlineView* o = (UXOutlineView* ?)(Object*)tbl;
    return o != (UXOutlineView*)0 && o.isGroupRow(r) ? (i32)1 : (i32)0;
    }
u8* xgIosTableIcon(pointer tbl, i32 r)
    {
    UXOutlineView* o = (UXOutlineView* ?)(Object*)tbl;
    u8* name = o != (UXOutlineView*)0 ? o.rowIcon(r) : (u8*)0;
    return name != (u8*)0 ? UXIcon.sfSymbol(name) : (u8*)0;
    }
// The user edited a toolbar's search bar, or pressed Search: to the UXToolbar.
void xgIosToolbarSearchChanged(i32 handle, i32 node, i32 tag, u8* text)
    {
    if (handle < (i32)0 || handle >= (i32)64 || node < (i32)0 || node >= (i32)1024)
        {
        return;
        }
    UXToolbar* tb = (UXToolbar* ?)(Object*)gIosCtlPeer[handle * (i32)1024 + node];
    if (tb != (UXToolbar*)0)
        {
        tb.nativeSearchChanged(tag, text);
        }
    }
void xgIosToolbarSearchSubmitted(i32 handle, i32 node, i32 tag)
    {
    if (handle < (i32)0 || handle >= (i32)64 || node < (i32)0 || node >= (i32)1024)
        {
        return;
        }
    UXToolbar* tb = (UXToolbar* ?)(Object*)gIosCtlPeer[handle * (i32)1024 + node];
    if (tb != (UXToolbar*)0)
        {
        tb.nativeSearchSubmitted(tag);
        }
    }
// A sheet settled at a new size (what 0), or the user swiped it away (what 1).
UXEvent* gIosSheetEvent;
void xgIosSheet(i32 handle, i32 what)
    {
    if (gApp == (UXApplication*)0)
        {
        return;
        }
    if (gIosSheetEvent == (UXEvent*)0)
        {
        gIosSheetEvent = new UXEvent();
        }
    gIosSheetEvent.init();
    gIosSheetEvent.kind = what == (i32)1 ? (u8)UXEventClose : (u8)UXEventResize;
    gIosSheetEvent.handle = handle;
    gApp.dispatchEvent(gIosSheetEvent);
    gApp.displayIfNeeded();
    }
// A table row's swipe actions: how many, each one's title, colour and style, and the one chosen.
i32 xgIosSwipeCount(pointer t, i32 row, i32 leading)
    {
    UXTableView* tv = (UXTableView* ?)(Object*)t;
    return tv != (UXTableView*)0 ? tv.nativeSwipeCount(row, leading) : (i32)0;
    }
u8* xgIosSwipeTitle(pointer t, i32 row, i32 leading, i32 k)
    {
    UXTableView* tv = (UXTableView* ?)(Object*)t;
    return tv != (UXTableView*)0 ? tv.nativeSwipeTitle(row, leading, k) : (u8*)"";
    }
i32 xgIosSwipeColor(pointer t, i32 row, i32 leading, i32 k)
    {
    UXTableView* tv = (UXTableView* ?)(Object*)t;
    return tv != (UXTableView*)0 ? tv.nativeSwipeColor(row, leading, k) : (i32)0;
    }
i32 xgIosSwipeStyle(pointer t, i32 row, i32 leading, i32 k)
    {
    UXTableView* tv = (UXTableView* ?)(Object*)t;
    return tv != (UXTableView*)0 ? tv.nativeSwipeStyle(row, leading, k) : (i32)0;
    }
void xgIosSwipeChose(pointer t, i32 row, i32 leading, i32 k)
    {
    UXTableView* tv = (UXTableView* ?)(Object*)t;
    if (tv != (UXTableView*)0)
        {
        tv.nativeSwipeChose(row, leading, k);
        }
    }
// The user pulled a table to refresh it.
void xgIosTableRefresh(pointer tbl)
    {
    UXTableView* tv = (UXTableView* ?)(Object*)tbl;
    if (tv != (UXTableView*)0)
        {
        tv.nativeRefreshStarted();
        }
    }
// A table's cells that draw themselves, drawing one, and a row's own height.
i32 xgIosTableCellDrawn(pointer tbl, i32 row, i32 col)
    {
    return ((UXTableView* ?)(Object*)tbl).nativeCellIsDrawn(row, col);
    }
void xgIosTableDrawCell(pointer tbl, i32 row, i32 col, i32 w, i32 h)
    {
    UXTableView* dtv = (UXTableView* ?)(Object*)tbl;
    dtv.nativeDrawCellIn(row, col, w, h, dtv.isRowSelected(row) ? (i32)1 : (i32)0); // its row as the model has it
    }
i32 xgIosTableRowHeight(pointer tbl, i32 row)
    {
    return ((UXTableView* ?)(Object*)tbl).nativeRowHeight(row);
    }
i32 xgIosTableLevel(pointer tbl, i32 r)
    {
    return ((UXTableView* ?)(Object*)tbl).nativeRowLevel(r);
    }
i32 xgIosTableDisclosure(pointer tbl, i32 r)
    {
    return ((UXTableView* ?)(Object*)tbl).nativeRowDisclosure(r);
    }
void xgIosTableToggle(pointer tbl, i32 r)
    {
    ((UXTableView* ?)(Object*)tbl).nativeToggleRow(r);
    if (gApp != (UXApplication*)0)
        {
        gApp.displayIfNeeded();
        }
    }
// A tap in the native table: the selection into the model, announced, then a display pass.
void xgIosTableSelectSet(pointer tbl, i32* rows, i32 n)
    {
    ((UXTableView* ?)(Object*)tbl).applyNativeSelection(rows, n);
    if (gApp != (UXApplication*)0)
        {
        gApp.displayIfNeeded();
        }
    }
// The user popped the native navigation stack (Back, edge-swipe): the model pops, and -- as after
// every native event -- the display pass runs, which is what un-hides the revealed form's controls.
void uxIosNavPopped(i32 navId)
    {
    uxNavNativePopped(navId);
    if (gApp != (UXApplication*)0)
        {
        gApp.displayIfNeeded();
        }
    }
void uxIosShellStart(void)
    {
    if (gApp != (UXApplication*)0)
        {
        gApp.startDelegate();
        }
    }
// A native value control moved: adopt the number into the peer, fire its
// action — the mac driver's xgAKValueChanged, iOS edition (the UISwitch case
// is new: its 0/1 lands in the peer UXCheckbox before the fire).
// the selection each native popup shows, plus one (0: not pushed yet)
i32 gIosPopupShown[65536];
u32 gIosSegSig[65536];   // [handle*1024 + node] -> the segments last given the native control (nativeSegsSig)
u32 gIosPopupSig[65536]; // [handle*1024 + node] -> the items last given the native popup (nativeItemsSig)
u8* gIosFieldPlace[65536]; // [handle*1024 + node] -> the placeholder last given the native field (the field's own copy)
void uxIosValueChanged(i32 handle, i32 node, i32 value)
    {
    if (handle < (i32)0 || handle >= (i32)64 || node < (i32)0 || node >= (i32)1024)
        {
        return;
        }
    UXControl* ctl = (UXControl* ?)(Object*)gIosCtlPeer[handle * (i32)1024 + node];
    if (ctl == (UXControl*)0)
        {
        return;
        }
    UXCheckbox* cb = (UXCheckbox* ?)ctl;
    if (cb != (UXCheckbox*)0)
        {
        cb.setChecked(value != (i32)0);
        }
    UXRadioButton* rb = (UXRadioButton* ?)ctl;
    if (rb != (UXRadioButton*)0 && value != (i32)0)
        {
        // exclusivity is neutral: the group clears the others, and the next display pushes that
        // back into every native radio
        if (rb.group != (UXRadioGroup*)0)
            {
            rb.group.select(rb);
            }
        else
            {
            rb.setSelected(true);
            }
        }
    UXSlider* sl = (UXSlider* ?)ctl;
    if (sl != (UXSlider*)0)
        {
        sl.applyNativeValue(value);
        }
    UXStepper* stp = (UXStepper* ?)ctl;
    if (stp != (UXStepper*)0)
        {
        stp.applyNativeValue(value);
        }
    UXPopUpButton* pu = (UXPopUpButton* ?)ctl;
    if (pu != (UXPopUpButton*)0)
        {
        pu.applyNativeSelection(value);
        }
    UXSegmentedControl* seg = (UXSegmentedControl* ?)ctl;
    if (seg != (UXSegmentedControl*)0)
        {
        seg.applyNativeSelection(value);
        }
    UXToolbar* tb = (UXToolbar* ?)ctl;
    if (tb != (UXToolbar*)0)
        {
        tb.applyNativeItemClick(value); // the value is the tapped item's tag
        }
    ctl.fire();
    if (gApp != (UXApplication*)0)
        {
        gApp.displayIfNeeded();
        if (!gApp.isRunning())
            {
            ux_ios_quit((i32)0);
            }
        }
    }
// A sandboxed WKWebView asks for a resource its page names, or reports a link the user activated: to
// the UXHTMLView parked in gIosCtlPeer when the view was made.
UXHTMLView* uxIosHtmlViewAt(i32 handle, i32 node)
    {
    if (handle < (i32)0 || handle >= (i32)64 || node < (i32)0 || node >= (i32)1024)
        {
        return (UXHTMLView*)0;
        }
    return (UXHTMLView* ?)(Object*)gIosCtlPeer[handle * (i32)1024 + node];
    }
void uxIosHtmlResource(i32 handle, i32 node, u8* url, pointer reply)
    {
    // handle 0: a print job's offscreen page (node = the job)
    UXHTMLView* v = handle != (i32)0 ? uxIosHtmlViewAt(handle, node) : (UXHTMLView*)0;
    if (v == (UXHTMLView*)0 && handle != (i32)0)
        {
        return;
        }
    UXHTMLResource* r = handle == (i32)0 ? UXPrint.resource(node, url) : v.nativeResource(url);
    if (r != (UXHTMLResource*)0 && r.bytes != (Data*)0)
        {
        ux_ios_htmlview_reply(reply, r.bytes.bytes(), (i32)r.bytes.length(), r.mimeType);
        }
    }
void uxIosPrintDone(i32 job, i32 result)
    {
    UXPrint.finished(job, result);
    }
void uxIosHtmlLink(i32 handle, i32 node, u8* url)
    {
    UXHTMLView* v = uxIosHtmlViewAt(handle, node);
    if (v != (UXHTMLView*)0)
        {
        v.nativeLinkActivated(url);
        }
    if (gApp != (UXApplication*)0)
        {
        gApp.displayIfNeeded();
        }
    }
// A UITextView: the user edited it or moved its selection, or the system asked its undo manager
// (a key, a shake, a swipe) to undo, redo or say whether it can.  All go to its UXTextView.
UXTextView* uxIosTextViewAt(i32 handle, i32 node)
    {
    if (handle < (i32)0 || handle >= (i32)64 || node < (i32)0 || node >= (i32)1024)
        {
        return (UXTextView*)0;
        }
    return (UXTextView* ?)(Object*)gIosCtlPeer[handle * (i32)1024 + node];
    }
// A hardware key on the drawn content (a drawn view holds the keyboard): to its window, as a key down.
UXEvent* gIosKeyEvent;
i32 uxIosKey(i32 handle, i32 key, i32 mods)
    {
    UXWindow* w = gApp != (UXApplication*)0 ? gApp.windowWithHandle(handle) : (UXWindow*)0;
    if (w == (UXWindow*)0)
        {
        return (i32)0;
        }
    if (gIosKeyEvent == (UXEvent*)0)
        {
        gIosKeyEvent = new UXEvent();
        }
    gIosKeyEvent.init();
    gIosKeyEvent.kind = (u8)UXEventKeyDown;
    gIosKeyEvent.key = (u16)key;
    gIosKeyEvent.modifiers = (u16)mods;
    gIosKeyEvent.handle = handle;
    gUXModifiers = (u16)mods;
    gApp.keyWindow = w;
    gApp.dispatchEvent(gIosKeyEvent);
    gApp.displayIfNeeded();
    return (i32)1;
    }
// The native view's caret tried to leave it: the toolkit's to take (a document's next block).
i32 uxIosTextViewEdge(i32 handle, i32 node, i32 edge)
    {
    UXTextView* tv = uxIosTextViewAt(handle, node);
    i32 took = tv != (UXTextView*)0 && tv.nativeEdge(edge) ? (i32)1 : (i32)0;
    if (gApp != (UXApplication*)0)
        {
        gApp.displayIfNeeded();
        }
    return took;
    }
void uxIosTextViewChanged(i32 handle, i32 node)
    {
    UXTextView* tv = uxIosTextViewAt(handle, node);
    if (tv != (UXTextView*)0)
        {
        tv.nativeDidChange();
        }
    if (gApp != (UXApplication*)0)
        {
        gApp.displayIfNeeded();
        }
    }
void uxIosTextViewSelected(i32 handle, i32 node)
    {
    UXTextView* tv = uxIosTextViewAt(handle, node);
    if (tv != (UXTextView*)0)
        {
        tv.nativeDidSelect();
        }
    }
// A tap in a read-only native text view: a link there goes to the view's delegate.
void uxIosTextViewClicked(i32 handle, i32 node, i32 byte)
    {
    UXTextView* tv = uxIosTextViewAt(handle, node);
    if (tv != (UXTextView*)0)
        {
        tv.nativeClicked(byte);
        }
    if (gApp != (UXApplication*)0)
        {
        gApp.displayIfNeeded();
        }
    }
void uxIosTextViewUndo(i32 handle, i32 node, i32 redo)
    {
    UXTextView* tv = uxIosTextViewAt(handle, node);
    if (tv != (UXTextView*)0)
        {
        if (redo != (i32)0)
            {
            tv.redo();
            }
        else
            {
            tv.undo();
            }
        }
    if (gApp != (UXApplication*)0)
        {
        gApp.displayIfNeeded();
        }
    }
i32 uxIosTextViewCan(i32 handle, i32 node, i32 redo)
    {
    UXTextView* tv = uxIosTextViewAt(handle, node);
    if (tv == (UXTextView*)0)
        {
        return (i32)0;
        }
    bool can = redo != (i32)0 ? tv.canRedo() : tv.canUndo();
    return can ? (i32)1 : (i32)0;
    }

// A native UITextField's text changed: the buffer is already synced shim-side;
// tell the neutral field so its onChange fires with the truth (mac pattern).
void uxIosFieldChanged(i32 handle, i32 node)
    {
    if (handle < (i32)0 || handle >= (i32)64 || node < (i32)0 || node >= (i32)1024)
        {
        return;
        }
    UXTextField* f = (UXTextField* ?)(Object*)gIosCtlPeer[handle * (i32)1024 + node];
    if (f == (UXTextField*)0)
        {
        return;
        }
    f.fieldDidChange();
    if (gApp != (UXApplication*)0)
        {
        gApp.displayIfNeeded();
        }
    }
// A tap into the native UITextField: the window's first responder follows.
void uxIosFieldBegan(i32 handle, i32 node)
    {
    if (handle < (i32)0 || handle >= (i32)64 || node < (i32)0 || node >= (i32)1024 || gApp == (UXApplication*)0)
        {
        return;
        }
    UXTextField* f = (UXTextField* ?)(Object*)gIosCtlPeer[handle * (i32)1024 + node];
    if (f != (UXTextField*)0)
        {
        gApp.controlTookFocus((UXView*)f);
        }
    }
// Return in a native UITextField: the field's onSubmit.  The buffer is already synced (the
// editing-changed path runs per keystroke), so this announces and nothing else.
void uxIosFieldEnded(i32 handle, i32 node)
    {
    if (handle < (i32)0 || handle >= (i32)64 || node < (i32)0 || node >= (i32)1024)
        {
        return;
        }
    UXTextField* f = (UXTextField* ?)(Object*)gIosCtlPeer[handle * (i32)1024 + node];
    if (f == (UXTextField*)0)
        {
        return;
        }
    f.fieldDidEndEditing();
    if (gApp != (UXApplication*)0)
        {
        gApp.displayIfNeeded();
        }
    }
// Up, Down, Escape or Backspace at the start in a UITextField: the field's owner first (UXTextField.setOnKey)
i32 uxIosFieldKey(i32 handle, i32 node, i32 key)
    {
    if (handle < (i32)0 || handle >= (i32)64 || node < (i32)0 || node >= (i32)1024)
        {
        return (i32)0;
        }
    UXTextField* f = (UXTextField* ?)(Object*)gIosCtlPeer[handle * (i32)1024 + node];
    if (f == (UXTextField*)0 || !f.fieldKey(key))
        {
        return (i32)0;
        }
    if (gApp != (UXApplication*)0)
        {
        gApp.displayIfNeeded();
        }
    return (i32)1;
    }
void uxIosFieldSubmitted(i32 handle, i32 node)
    {
    if (handle < (i32)0 || handle >= (i32)64 || node < (i32)0 || node >= (i32)1024)
        {
        return;
        }
    UXTextField* f = (UXTextField* ?)(Object*)gIosCtlPeer[handle * (i32)1024 + node];
    if (f == (UXTextField*)0)
        {
        return;
        }
    f.fieldReturnPressed();
    if (gApp != (UXApplication*)0)
        {
        gApp.displayIfNeeded();
        }
    }
void uxIosFireControl(i32 handle, i32 node)
    {
    if (handle < (i32)0 || handle >= (i32)64 || node < (i32)0 || node >= (i32)1024)
        {
        return;
        }
    UXControl* ctl = (UXControl* ?)(Object*)gIosCtlPeer[handle * (i32)1024 + node];
    if (ctl == (UXControl*)0)
        {
        return;
        }
    if (gIosClickEvent == (UXEvent*)0)
        {
        gIosClickEvent = new UXEvent();
        }
    gIosClickEvent.init();
    gIosClickEvent.kind = (u8)UXEventMouseDown;
    UXRect cf = ctl.absoluteFrame();
    gIosClickEvent.x = (i32)((i32)cf.x + (i32)cf.w / (i32)2);
    gIosClickEvent.y = (i32)((i32)cf.y + (i32)cf.h / (i32)2);
    gIosClickEvent.handle = handle;
    if (gEventTap != (callback void(UXEvent * e))0)
        {
        gEventTap(gIosClickEvent);
        }
    ctl.mouseDown(gIosClickEvent);
    if (gApp != (UXApplication*)0)
        {
        gApp.displayIfNeeded();
        // stop(): a TEST quits; a real app never does
        if (!gApp.isRunning())
            {
            ux_ios_quit((i32)0);
            }
        }
    }

// the drawn file panel's file operations (ux_posix_fs.h, compiled into the shim)
i32 ux_posix_listdir(u8* path, u8* out, i32 cap);
i32 ux_posix_delete(u8* path);
i32 ux_posix_rename(u8* src, u8* dst);
i32 ux_posix_copy(u8* src, u8* dst);

// A write to a save panel's staging path goes on to the document the user chose (libUXIos.m).
// The camera's frame or refusal, from the main queue but outside the run loop's own events: draw what
// it changed now (a scanner's preview).
void xgIosCameraEvent(i32 what)
    {
    ux_camera_event(what);
    if (gApp != (UXApplication*)0)
        {
        gApp.displayIfNeeded();
        }
    }

class UXIosFileSink : UXFileSink
    {
    bool written(u8* path)
        {
        return ux_ios_file_written(path) != (i32)0;
        }
    bool matches(u8* path)
        {
        return ux_ios_file_matches(path) != (i32)0;
        }
    }

void ux_ios_appearance_watch(pointer fn);
void ux_ios_keyboard_watch(pointer fn);
void ux_ios_set_keyboard_bar_height(i32 h);
void ux_ios_motion_watch(pointer fn);  // Reduce Motion changed: fn() (uxReducedMotionChanged)
i32 ux_ios_reduced_motion(void);       // UIAccessibilityIsReduceMotionEnabled
void ux_ios_set_app_appearance(i32 mode);
i32 ux_ios_appearance_is_dark(void);

i32 ux_ios_clip_set(u8* s);
u8* ux_ios_clip_text(void);
i32 ux_ios_clip_count(void);
i32 ux_ios_clip_kinds(void);       // the clipboard's kinds, UX_CLIP_* bits
i32 ux_ios_clip_read(i32 kind, u8* out, i32 cap);
i32 ux_ios_clip_write_begin(void);
void ux_ios_clip_write_add(i32 kind, u8* b, i32 n);
i32 ux_ios_clip_write_end(void);
i32 ux_ios_clip_private(i32 on);  // a store for the native fields' and text views' cut, copy, paste
void ux_ios_clip_private_set(u8* s);
u8* ux_ios_clip_private_text(void);
i32 ux_ios_clip_private_count(void);

void ux_ios_set_label_selectable(i32 handle, i32 node, i32 on);
void ux_ios_set_field_editable(i32 handle, i32 node, i32 on);
class UXIosDriver : Object<UXViewDriver>
    {

    void init(void)
        {
        }

    // ---- boot / windows ------------------------------------------------------
    // the system clipboard's plain text (UXPasteboard.general)
    bool clipboardSetText(u8* s)
        {
        return ux_ios_clip_set(s) != (i32)0;
        }
    u8* clipboardText(void)
        {
        return ux_ios_clip_text();
        }
    i32 clipboardChangeCount(void)
        {
        return ux_ios_clip_count();
        }
    // its HTML and pictures too (public.html; any image, as PNG), and a copy of several kinds
    i32 clipboardKinds(void)
        {
        return ux_ios_clip_kinds();
        }
    i32 clipboardRead(i32 kind, u8* out, i32 cap)
        {
        return ux_ios_clip_read(kind, out, cap);
        }
    bool clipboardWriteBegin(void)
        {
        return ux_ios_clip_write_begin() != (i32)0;
        }
    void clipboardWriteAdd(i32 kind, u8* bytes, i32 n)
        {
        ux_ios_clip_write_add(kind, bytes, n);
        }
    bool clipboardWriteEnd(void)
        {
        return ux_ios_clip_write_end() != (i32)0;
        }
    // a clipboard of the app's own (UXPasteboard.setGeneral): the native fields' and text views' own
    // cut, copy and paste go through the shim's store while it is on
    bool clipboardSetPrivate(bool on)
        {
        return ux_ios_clip_private(on ? (i32)1 : (i32)0) != (i32)0;
        }
    void clipboardPrivateSetText(u8* s)
        {
        ux_ios_clip_private_set(s);
        }
    u8* clipboardPrivateText(void)
        {
        return ux_ios_clip_private_text();
        }
    i32 clipboardPrivateChangeCount(void)
        {
        return ux_ios_clip_private_count();
        }
    bool appearanceIsDark(void)
        {
        return ux_ios_appearance_is_dark() != (i32)0;
        }
    // Settings > Accessibility > Motion > Reduce Motion
    bool reducedMotion(void)
        {
        return ux_ios_reduced_motion() != (i32)0;
        }
    void appearanceSet(i32 mode)
        {
        ux_ios_set_app_appearance(mode);
        }
    // the room the on-screen keyboard's scroll view leaves for a window's keyboard bar
    void setKeyboardBarHeight(i32 height)
        {
        ux_ios_set_keyboard_bar_height(height);
        }
    bool boot(i32* screenW, i32* screenH)
        {
        gUXCommandModifier = (u16)UX_MOD_CMD; // an iPad keyboard's command key is Command
        if (gIosGfx == (UXIosGraphics*)0)
            {
            gIosGfx = new UXIosGraphics();
            gUXPixelsGone = &ux_ios_pixels_gone;
            ux_ios_set_control_fire((pointer)&uxIosFireControl);
            ux_ios_set_choice_hook((pointer)&uxChoiceSheetPressed);
            ux_ios_appearance_watch((pointer)&uxAppearanceChanged); // light <-> dark
            ux_ios_motion_watch((pointer)&uxReducedMotionChanged);  // Reduce Motion on or off
            ux_ios_keyboard_watch((pointer)&uxKeyboardChanged);     // the on-screen keyboard: its height, room for it
            ux_ios_set_value_changed((pointer)&uxIosValueChanged);
            ux_ios_set_field_hooks((pointer)&uxIosFieldChanged);
            ux_ios_textview_set_hooks((pointer)&uxIosTextViewChanged, (pointer)&uxIosTextViewSelected,
                                      (pointer)&uxIosTextViewUndo, (pointer)&uxIosTextViewCan);
            ux_ios_textview_set_edge_hook((pointer)&uxIosTextViewEdge);
            ux_ios_textview_set_click_hook((pointer)&uxIosTextViewClicked);
            ux_ios_set_key_hook((pointer)&uxIosKey);
            ux_ios_htmlview_set_hooks((pointer)&uxIosHtmlResource, (pointer)&uxIosHtmlLink);
            ux_ios_set_field_submit_hooks((pointer)&uxIosFieldSubmitted);
            ux_ios_set_field_end_hooks((pointer)&uxIosFieldEnded);
            ux_ios_set_field_begin_hooks((pointer)&uxIosFieldBegan);
            ux_ios_set_field_key_hooks((pointer)&uxIosFieldKey);
            ux_ios_set_nav_popped((pointer)&uxIosNavPopped);
            ux_ios_set_touch((pointer)&uxTouch);
            ux_ios_set_scroll_content((pointer)&ux_scroll_draw); // a scroll document draws its subtree
            ux_ios_set_table_hooks((pointer)&xgIosTableRows, (pointer)&xgIosTableCell, (pointer)&xgIosTableCols,
                                   (pointer)&xgIosTableColTitle, (pointer)&xgIosTableColWidth,
                                   (pointer)&xgIosTableMulti, (pointer)&xgIosTableSelectSet);
            ux_ios_set_outline_hooks((pointer)&xgIosTableLevel, (pointer)&xgIosTableDisclosure, (pointer)&xgIosTableToggle);
            ux_ios_set_table_cell_hooks((pointer)&xgIosTableCellDrawn, (pointer)&xgIosTableDrawCell, (pointer)&xgIosTableRowHeight);
            ux_ios_set_table_refresh_hook((pointer)&xgIosTableRefresh);
            ux_ios_set_table_swipe_hooks((pointer)&xgIosSwipeCount, (pointer)&xgIosSwipeTitle, (pointer)&xgIosSwipeColor,
                                         (pointer)&xgIosSwipeStyle, (pointer)&xgIosSwipeChose);
            ux_ios_set_table_menu_hook((pointer)&xgIosTableMenu);
            ux_ios_set_sheet_hook((pointer)&xgIosSheet);
            ux_ios_set_notify_hooks((pointer)&ux_notify_permission, (pointer)&ux_notify_opened);
            ux_ios_set_notify_action_hook((pointer)&ux_notify_action);
            ux_ios_set_camera_hook((pointer)&xgIosCameraEvent);
            ux_ios_notify_boot();
            ux_ios_set_bg_hook((pointer)&ux_bg_run);
            ux_ios_set_toolbar_search_hooks((pointer)&xgIosToolbarSearchChanged, (pointer)&xgIosToolbarSearchSubmitted);
            ux_ios_set_sourcelist_hooks((pointer)&xgIosTableIsSourceList, (pointer)&xgIosTableBadge,
                                        (pointer)&xgIosTableGroup, (pointer)&xgIosTableIcon);
            ux_ios_set_menu_pick((pointer)&xgIosMenuPick);
            }
        return ux_ios_boot(screenW, screenH) != (i32)0;
        }
    // phone or tablet, by idiom
    // ---- GL ------------------------------------------------------------------
    // OpenGL ES 3, rendered OFFSCREEN (libUXIos.m): a framebuffer object at the view's pixel
    // size is the renderer's default framebuffer, presentGL reads the frame back into an image,
    // and the draw walk paints it where the view sits -- the one-surface model of AppKit, Win32
    // and Android, so a 2-D view after the GL view in the tree is drawn over it.  Where no ES 3
    // context can be made, makeGLContext returns 0 and the view is drawn by drawRect.
    i32 glKind(void)
        {
        return (i32)UX_GL_GLES3;
        }
    // No GL plane: the frame is painted in the window's own 2-D pass, ordered by tree order.
    bool compositesWithGL(void)
        {
        return false;
        }
    pointer glProc(u8* name)
        {
        return ux_ios_gl_proc(name);
        }
    pointer makeGLContext(pointer view)
        {
        UXView* v = (UXView* ?)(Object*)view;
        if (v == (UXView*)0)
            {
            return (pointer)0;
            }
        UXRect f = v.frame();
        return ux_ios_gl_make(view, (i32)f.w, (i32)f.h);
        }
    void destroyGLContext(pointer view)
        {
        ux_ios_gl_destroy(view);
        }
    void resizeGL(pointer view, i32 w, i32 h)
        {
        ux_ios_gl_resize(view, w, h);
        }
    void presentGL(pointer view)
        {
        ux_ios_gl_present(view);
        }
    // The present is a readback, never a swap: there is nothing to pace.
    void glSetSwapInterval(i32 interval)
        {
        }

    // The frame clock.  iOS owns the loop, so the driver answers true and arms its own source:
    // a repeating NSTimer on the main run loop (libUXIos ux_ios_set_turn_hook).
    bool setTurnHook(turnHook_t* fn, i32 ms)
        {
        ux_ios_set_turn_hook((pointer)fn, ms);
        return true;
        }
    // Posted work: a wake puts one block on the main dispatch queue (libUXIos ux_ios_wake_posted).
    void setPostedHook(turnHook_t* fn)
        {
        ux_ios_set_posted_hook((pointer)fn);
        }
    void wakeForPosted(void)
        {
        ux_ios_wake_posted();
        }
    // busy: an NSProcessInfo activity, as on macOS
    void setBusy(bool busy, u8* reason)
        {
        ux_ios_set_busy(busy ? (i32)1 : (i32)0, reason);
        }
    // a GL view's drawable and its last frame: the image each present reads back for the draw walk
    i32 glDrawableSize(pointer view, i32* pw, i32* ph)
        {
        return ux_ios_gl_drawable(view, pw, ph);
        }
    i32 glReadFrame(pointer view, u32* out, i32 pw, i32 ph)
        {
        return ux_ios_gl_read(view, out, pw, ph);
        }

    // the size the native label draws a text style in (UXLabel.textSize measures with it)
    // UXChoiceSheet: the action sheet (a popover at the anchor on an iPad)
    i32 choiceSheetShow(i32 handle, i32 x, i32 y, i32 w, i32 h, u8* title, u8* text, pointer titles, pointer flags, i32 n, u8* cancel)
        {
        return ux_ios_choice_show(handle, x, y, w, h, title, text, titles, flags, n, cancel);
        }
    void choiceSheetDismiss(void)
        {
        ux_ios_choice_dismiss();
        }
    i32 choiceSheetIsUp(void)
        {
        return ux_ios_choice_is_up();
        }
    i32 labelTextSize(i32 style)
        {
        return ux_ios_label_text_size(style);
        }
    i32 formFactorClass(void)
        {
        return ux_ios_form_factor();
        }
    // the screen's current shape (UIScreen's bounds follow the rotation)
    i32 orientation(void)
        {
        return ux_ios_orientation();
        }
    // the sanctioned inversion (B+A)
    bool driverOwnsRunLoop(void)
        {
        return true;
        }

    // the application's lifecycle (UXViewDriver): nothing to wire, stop or hide here
    void appAttached(pointer app)
        {
        }
    void requestStop(void)
        {
        }
    // UIKit's loop never returns: quit ends the process with rc
    void appQuit(i32 rc)
        {
        ux_ios_quit(rc);
        }
    void setHeadless(bool on)
        {
        }
    bool stopAfterMs(i32 ms)
        {
        return false;
        }
    void runLoop(void)
        {
        ux_ios_set_entry((pointer)&uxIosShellStart);
        ux_ios_shell_run(); // UIApplicationMain — never returns
        }

    i32 windowCreate(i32 x, i32 y, i32 w, i32 h)
        {
        return ux_ios_window_create(x, y, w, h);
        }
    void windowSetContent(i32 handle, pointer fn, pointer ud)
        {
        ux_ios_window_set_content(handle, fn, ud);
        }
    void windowOpen(i32 handle, i32 x, i32 y, i32 w, i32 h)
        {
        ux_ios_window_open(handle, x, y, w, h);
        }
    // UXWindow.setPrivate: the app's windows are covered while it is not in front, while any of them asks
    i32 windowSetPrivate(i32 handle, i32 on)
        {
        return ux_ios_window_set_private(handle, on);
        }
    void windowDestroy(i32 handle)
        {
        ux_ios_window_close(handle);
        }
    // sign-in through the system browser: ASWebAuthenticationSession
    i32 authStart(i32 handle, u8* url, u8* scheme, i32 ephemeral, pointer sess)
        {
        ux_ios_set_auth_hook((pointer)&ux_auth_finished);
        return ux_ios_auth_start(handle, url, scheme, ephemeral, sess);
        }
    void authCancel(pointer sess)
        {
        ux_ios_auth_cancel(sess);
        }
    // notifications: the notification centre, and the home-screen icon's badge
    i32 notifyPermission(void)
        {
        return ux_ios_notify_permission();
        }
    i32 notifyRequest(void)
        {
        return ux_ios_notify_request();
        }
    i32 notifyPost(u8* ident, u8* title, u8* body)
        {
        return ux_ios_notify_post(ident, title, body);
        }
    void notifyRemove(u8* ident)
        {
        ux_ios_notify_remove(ident);
        }
    // the camera: AVFoundation (ux_av_camera.h), loaded at run time
    i32 cameraOpen(i32 facing)
        {
        return ux_ios_camera_open(facing);
        }
    i32 cameraFrame(u8* buf, i32 cap, i32* w, i32* h)
        {
        return ux_ios_camera_frame(buf, cap, w, h);
        }
    void cameraClose(void)
        {
        ux_ios_camera_close();
        }
    i32 notifyBadge(i32 n)
        {
        return ux_ios_notify_badge(n);
        }
    i32 openFile(u8* path, u8* mime)
        {
        return ux_ios_open_file(path, mime);
        }
    i32 openURL(u8* url)
        {
        return ux_ios_open_url(url);
        }
    i32 notifySupportsActions(void)
        {
        return ux_ios_notify_supports_actions();
        }
    i32 notifyCategory(u8* ident, u8* spec)
        {
        return ux_ios_notify_category(ident, spec);
        }
    i32 notifyPostCategory(u8* ident, u8* title, u8* body, u8* category)
        {
        return ux_ios_notify_post_category(ident, title, body, category);
        }
    // background refresh
    i32 bgStart(u8* id, i32 secs, pointer peer)
        {
        return ux_ios_bg_start(id, secs, peer);
        }
    void bgDone(pointer peer, i32 ok)
        {
        ux_ios_bg_done(peer, ok);
        }
    void bgStop(u8* id)
        {
        ux_ios_bg_stop(id);
        }
    // a sheet: a page sheet over what is open, half height first for style 1
    void windowMakeSheet(i32 handle, i32 parent, i32 style)
        {
        ux_ios_window_make_sheet(handle, parent, style);
        }
    // iOS windows have no chrome title (nav bars later)
    // Accessibility: a native control's node takes its item; anything else is an element of the window.
    void accSync(i32 handle, pointer items)
        {
        Array* a = (Array*)items;
        ux_ios_acc_begin(handle);
        for (u32 i = (u32)0; i < a.count(); i = i + (u32)1)
            {
            UXAccItem* it = (UXAccItem*)a.get(i);
            if (it.hidden)
                {
                ux_ios_acc_hide(handle, it.node);
                }
            else if (it.node >= (i32)0 && ux_ios_has_control(handle, it.node) != (i32)0)
                {
                ux_ios_acc_control(handle, it.node, it.role, it.label, it.hint, it.value);
                }
            else
                {
                ux_ios_acc_element(handle, it.x, it.y, it.w, it.h, it.role, it.label != (u8*)0 ? it.label : it.text, it.hint, it.value);
                }
            }
        ux_ios_acc_end(handle);
        }
    void accAnnounce(i32 handle, u8* text)
        {
        ux_ios_acc_announce(text);
        }
    void windowSetTitle(i32 handle, u8* s)
        {
        }
    void windowSetSubtitle(i32 handle, u8* s)
        {
        }
    void windowSetInfo(i32 handle, u8* s)
        {
        }
    // No sound here: Not wired yet (AVAudioPlayer from an in-memory WAV is the counterpart).
    bool audioPlay(i16* pcm, i32 frames, i32 rate)
        {
        return false;
        }
    // iOS shows only the icon in the app bundle's asset catalog: packaging, not a call.
    bool appSetIcon(u8* data, i32 w, i32 h, i32 format)
        {
        return false;
        }
    void windowSetIcon(i32 handle, u8* slice)
        {
        }
    void windowSetModified(i32 handle, bool m)
        {
        }
    void windowOrderFront(i32 handle)
        {
        ux_ios_window_front(handle);
        }
    // UIScrollView milestone
    void windowContentSize(i32 handle, i32 w, i32 h)
        {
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
        }
    void windowContentGeometry(i32 handle, i32* w, i32* h)
        {
        ux_ios_content_geometry(handle, w, h);
        }
    // the window's container and every subview rendered by UIKit at 1x (libUXIos.m)
    i32 windowSnapshot(i32 handle, i32 x, i32 y, i32 w, i32 h, u32* out)
        {
        return ux_ios_window_snapshot(handle, x, y, w, h, out);
        }
    void windowInvalidate(i32 handle)
        {
        ux_ios_window_invalidate(handle);
        }
    void windowInvalidateRect(i32 handle, i32 x, i32 y, i32 w, i32 h)
        {
        ux_ios_window_invalidate(handle);
        }

    // ---- native panels: the system's pickers ------------------------------------
    // The system's document picker (UIDocumentPickerViewController, import mode): the device's
    // files and every file provider.  The picked document arrives as the app's own copy, so the
    // path that comes back reads with UXFileIO like any other.
    bool hasNativeFileOpen(void)
        {
        return true;
        }
    // UINavigationController: the real bar, Back button and edge-swipe (libUXIos.m)
    bool hasNativeNavigation(void)
        {
        return true;
        }
    pointer navAttach(i32 win, i32 navId, i32 x, i32 y, i32 w, i32 h)
        {
        return ux_ios_nav_attach(win, navId, x, y, w, h);
        }
    void navPush(pointer nav, u8* title, i32 animated)
        {
        ux_ios_nav_push(nav, title, animated);
        }
    void navPop(pointer nav, i32 animated)
        {
        ux_ios_nav_pop(nav, animated);
        }
    // The system's export picker, asking where the document goes (the device, any file provider).
    // The path that comes back is a staging file in the app's tmp space under the default name;
    // UXFileIO writes it as usual, and the file sink copies each write on to the chosen document.
    bool hasNativeFileSave(void)
        {
        return true;
        }
    i32 fileSave(u8* prompt, u8* startDir, u8* defaultName, u8* out, i32 outCap)
        {
        if (gUXFileSink == (UXFileSink*)0)
            {
            gUXFileSink = new UXIosFileSink();
            }
        return ux_ios_file_save(defaultName, out, outCap);
        }
    i32 fileOpen(u8* prompt, u8* startDir, u8* out, i32 outCap)
        {
        return ux_ios_file_open(out, outCap);
        }
    // UIColorPickerViewController, seeded with the colour.  It has no Cancel: closing it is the choice.
    bool hasNativeColorPicker(void)
        {
        return true;
        }
    i32 pickColor(i32 r, i32 g, i32 b, i32* outR, i32* outG, i32* outB)
        {
        return ux_ios_pick_color(r, g, b, outR, outG, outB);
        }
    // UIFontPickerViewController, faces shown: a family and its face (bold, italic).  It has no size,
    // so the size passed in comes back.
    bool hasNativeFontPicker(void)
        {
        return true;
        }
    i32 pickFont(u8* inFamily, i32 inSize, i32 inBold, i32 inItalic,
                 u8* outFamily, i32 outCap, i32* outSize, i32* outBold, i32* outItalic)
        {
        return ux_ios_pick_font(inSize, outFamily, outCap, outSize, outBold, outItalic);
        }
    i32 listDir(u8* path, u8* out, i32 outCap)
        {
        return ux_posix_listdir(path, out, outCap);
        }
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

    // ---- time / settings / measurement ---------------------------------------
    i32 nowMs(void)
        {
        return ux_ios_now_ms();
        }
    // The fine clock is the coarse one in microseconds: this backend's clock has no more
    // resolution than a millisecond, and inventing bits that are not there would make a
    // frame-time measurement look precise on a backend where it is not.
    i32 nowUs(void)
        {
        return ux_ios_now_ms() * (i32)1000;
        }
    void nowUTC(i32* out7)
        {
        ux_ios_now_utc(out7);
        }
    i32 localOffsetMinutes(void)
        {
        return ux_ios_local_offset_minutes();
        }
    bool settingGet(u8* domain, u8* key, u8* out, i32 cap)
        {
        return ux_ios_setting_get(domain, key, out, cap) != (i32)0;
        }
    bool settingSet(u8* domain, u8* key, u8* value)
        {
        return ux_ios_setting_set(domain, key, value) != (i32)0;
        }
    bool settingRemove(u8* domain, u8* key)
        {
        return ux_ios_setting_remove(domain, key) != (i32)0;
        }
    i32 textWidth(u8* s, i32 size)
        {
        return ux_ios_text_width(s, size);
        }
    i32 textWidthStyled(u8* s, u8* family, i32 size, bool bold, bool italic)
        {
        return self.textWidthWeight(s, family, size,
                                    bold ? (i32)UXWEIGHT_SEMIBOLD : (i32)UXWEIGHT_NORMAL, italic);
        }
    i32 textWidthWeight(u8* s, u8* family, i32 size, i32 weight, bool italic)
        {
        return ux_ios_text_width_weight(s, family, size, weight, italic ? (i32)1 : (i32)0);
        }
    i32 textAscent(u8* family, i32 size, i32 weight, bool italic)
        {
        return ux_ios_text_ascent(family, size, weight, italic ? (i32)1 : (i32)0);
        }
    i32 runPopupMenu(pointer peer, i32 x, i32 y)
        {
        return (i32)-1;
        }
    // font panel milestone
    i32 fontFamilyCount(void)
        {
        return (i32)0;
        }
    i32 fontFamilyName(i32 idx, u8* out, i32 cap)
        {
        return (i32)-1;
        }

    // ---- the shadow tree (the shared implementation) -------------------------
    pointer structNew(void)
        {
        IOTree* t = (IOTree*)malloc((u32)sizeof(IOTree));
        t.cap = (i32)16;
        t.count = (i32)0;
        t.win = (i32)0;
        t.nodes = (IONode*)calloc((u32)t.cap, (u32)sizeof(IONode));
        return (pointer)t;
        }
    void structFree(pointer h)
        {
        if (h == (pointer)0)
            {
            return;
            }
        IOTree* t = (IOTree*)h;
        if (t.nodes != (IONode*)0)
            {
            free((pointer)t.nodes);
            }
        free(h);
        }
    void structAdopt(pointer h, pointer t, i32 n)
        {
        }
    pointer structObjects(pointer h)
        {
        return h;
        }
    i32 structLength(pointer h)
        {
        return ((IOTree*)h).count;
        }
    void structGrow(pointer h, i32 want)
        {
        IOTree* t = (IOTree*)h;
        if (want <= t.cap)
            {
            return;
            }
        i32 cap = t.cap;
        while (cap < want)
            {
            cap = cap * (i32)2;
            }
        t.nodes = (IONode*)realloc((pointer)t.nodes, (u32)cap * (u32)sizeof(IONode));
        t.cap = cap;
        }
    i32 structAppend(pointer h, i32 kind, i32 x, i32 y, i32 w, i32 ht)
        {
        IOTree* t = (IOTree*)h;
        self.structGrow(h, t.count + (i32)1);
        i32 i = t.count;
        IONode* n = &t.nodes[i];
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
        n.spec = (pointer)0;
        n.next = (i32)-1;
        n.head = (i32)-1;
        n.tail = (i32)-1;
        n.parent = (i32)-1;
        n.peer = (pointer)0;
        n.gone = (i32)0;
        t.count = i + (i32)1;
        return i;
        }
    void structAddChild(pointer h, i32 parent, i32 child)
        {
        IONode* t = ((IOTree*)h).nodes;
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
        IONode* t = ((IOTree*)h).nodes;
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
    void structSetFrame(pointer h, i32 i, i32 x, i32 y, i32 w, i32 ht)
        {
        IONode* n = &((IOTree*)h).nodes[i];
        n.x = (i32)x;
        n.y = (i32)y;
        n.w = (i32)w;
        n.h = (i32)ht;
        IOTree* t = (IOTree*)h;
        if (t.win != (i32)0 && ux_ios_has_control(t.win, i) != (i32)0)
            {
            i32 ax = (i32)0;
            i32 ay = (i32)0;
            i32 aw = (i32)0;
            i32 ah = (i32)0;
            self.structAbsFrame(h, i, &ax, &ay, &aw, &ah);
            ux_ios_set_control_frame(t.win, i, ax, ay, aw, ah);
            }
        }
    void structFrame(pointer h, i32 i, i32* x, i32* y, i32* w, i32* ht)
        {
        IONode* n = &((IOTree*)h).nodes[i];
        x[0] = (i32)n.x;
        y[0] = (i32)n.y;
        w[0] = (i32)n.w;
        ht[0] = (i32)n.h;
        }
    void structSetHidden(pointer h, i32 i, i32 on)
        {
        ((IOTree*)h).nodes[i].hidden = (i32)on;
        self.pushHiddenSubtree(h, i);
        }

    // HIDDEN IS INHERITED — see UXAppKitDriver.effectiveHidden for the full
    // reasoning.  In short: a native control is its own platform view, so it
    // does not disappear because an ancestor did; the app-drawn walk skips a
    // hidden subtree while native controls stayed visible, and the two halves
    // of one tree disagreed about what "hidden" means.
    //
    // VERIFIED on iOS by the `ios-hidden` gate (test_hiddeninherit_ios.xc),
    // running on real UIKit in the simulator.  It shipped unverified — the
    // self-hosted compiler could not build ios-sim at the time — with a note
    // saying to port test_hiddeninherit.xc once it could.  It can, and this is
    // that port; all four native backends are now gated on this behaviour.
    // Node 0 is the root.  Walking parents must reach it; hitting -1 first
    // means this node was removed from the tree and is merely still occupying
    // its slot in the array.
    i32 isDetached(pointer h, i32 i)
        {
        IONode* t = ((IOTree*)h).nodes;
        i32 cur = i;
        i32 guard = (i32)0;
        while (guard <= (i32)256)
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
        IONode* t = ((IOTree*)h).nodes;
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
        while (cur >= (i32)0 && guard <= (i32)256)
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
    // Push the effective state to a node and everything under it, so hiding a
    // container takes effect on the next paint rather than the next realize.
    void pushHiddenSubtree(pointer h, i32 i)
        {
        IOTree* t = (IOTree*)h;
        if (i < (i32)0 || i >= t.count)
            {
            return;
            }
        if (t.win != (i32)0 && ux_ios_has_control(t.win, i) != (i32)0)
            {
            ux_ios_set_control_hidden(t.win, i, self.effectiveHidden(h, i));
            }
        i32 c = (i32)t.nodes[i].head;
        i32 guard = (i32)0;
        while (c >= (i32)0 && c < t.count && guard <= t.count)
            {
            self.pushHiddenSubtree(h, c);
            c = (i32)t.nodes[c].next;
            guard = guard + (i32)1;
            }
        }
    i32 structIsHidden(pointer h, i32 i)
        {
        return (i32)((IOTree*)h).nodes[i].hidden;
        }
    void structSetEnabled(pointer h, i32 i, i32 on)
        {
        ((IOTree*)h).nodes[i].enabled = (i32)on;
        IOTree* t = (IOTree*)h;
        if (t.win != (i32)0 && ux_ios_has_control(t.win, i) != (i32)0)
            {
            ux_ios_set_control_enabled(t.win, i, on);
            }
        }
    i32 structIsEnabled(pointer h, i32 i)
        {
        return (i32)((IOTree*)h).nodes[i].enabled;
        }
    void structSetSelected(pointer h, i32 i, i32 on)
        {
        ((IOTree*)h).nodes[i].selected = (i32)on;
        }
    i32 structIsSelected(pointer h, i32 i)
        {
        return (i32)((IOTree*)h).nodes[i].selected;
        }
    void structSetClips(pointer h, i32 i, i32 on)
        {
        ((IOTree*)h).nodes[i].clips = (i32)on;
        }
    void structSetClipShape(pointer h, i32 i, i32 radius, i32 inset)
        {
        ((IOTree*)h).nodes[i].clipR = (i32)radius;
        ((IOTree*)h).nodes[i].clipIn = (i32)inset;
        }
    void structSetSpec(pointer h, i32 i, pointer spec)
        {
        ((IOTree*)h).nodes[i].spec = spec;
        }
    void structSetPeer(pointer h, i32 i, pointer peer)
        {
        ((IOTree*)h).nodes[i].peer = peer;
        if (peer != (pointer)0)
            {
            ((IOTree*)h).nodes[i].gone = (i32)0; // put back: realizeTree makes its control again
            }
        }
    // A peer's view taken out of the window for good: the shim takes its native control down and
    // forgets it, and every table here keyed on the node lets the view's address go, so no callback
    // reaches it.  The node is not realized again until a view is its peer once more.
    i32 structNodeGone(pointer h, i32 i)
        {
        IOTree* t = (IOTree*)h;
        if (i < (i32)0 || i >= t.count || t.nodes[i].kind == (i32)UXKindGLView)
            {
            return (i32)0; // a GL view's surface is the shim's own, keyed on the view: it is kept
            }
        i32 handle = t.win;
        if (handle > (i32)0 && handle < (i32)64 && i < (i32)1024)
            {
            ux_ios_node_gone(handle, i);
            i32 k = handle * (i32)1024 + i;
            gIosCtlPeer[k] = (pointer)0;
            gIosFieldPlace[k] = (u8*)0;
            gIosPopupShown[k] = (i32)0;
            gIosPopupSig[k] = (u32)0;
            gIosSegSig[k] = (u32)0;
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
        IOTree* t = (IOTree*)h;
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
    // UIKit autoresizing masks later
    void structSetAutoresize(pointer h, i32 i, i32 mask)
        {
        }
    // ---- the native text view (UXTextView); the undo is the view's own --------------------------
    i32 htmlViewEvaluate(i32 handle, i32 node, u8* expr, u8* out, i32 cap)
        {
        return ux_ios_htmlview_eval(handle, node, expr, out, cap);
        }
    void htmlViewLoad(i32 handle, i32 node, u8* html, i32 nbytes)
        {
        if (ux_ios_htmlview_ready(handle, node) == (i32)0)
            {
            // without its content rule list a page could reach the network: its text instead
            String* t = UXHTMLView.textInstead(html);
            ux_ios_htmlview_text(handle, node, t.cString(), (i32)t.byteLength());
            return;
            }
        ux_ios_htmlview_load(handle, node, html, nbytes);
        }
    // The native UIToolbar makes its search bars itself.
    // Pull to refresh is the table's own UIRefreshControl.
    i32 tableRefreshNative(void)
        {
        return (i32)1;
        }
    void tableSetRefreshing(i32 handle, i32 node, i32 on)
        {
        ux_ios_table_set_refreshing(handle, node, on);
        }
    i32 nativeToolbarSearch(void)
        {
        return (i32)1;
        }
    void toolbarSetItemEnabled(i32 handle, i32 node, i32 tag, i32 on)
        {
        ux_ios_toolbar_set_enabled(handle, node, tag, on);
        }
    void toolbarSearchSetText(i32 handle, i32 node, i32 tag, u8* text)
        {
        ux_ios_toolbar_search_set(handle, node, tag, text);
        }
    i32 toolbarSearchFocus(i32 handle, i32 node, i32 tag)
        {
        return ux_ios_toolbar_search_focus(handle, node, tag);
        }
    i32 toolbarSearchHasFocus(i32 handle, i32 node, i32 tag)
        {
        return ux_ios_toolbar_search_has_focus(handle, node, tag);
        }
    void textViewSetAll(i32 handle, i32 node, u8* text, i32 nbytes, i32* runs, i32 nruns)
        {
        ux_ios_textview_set_all(handle, node, text, nbytes, runs, nruns);
        }
    void textViewReplace(i32 handle, i32 node, i32 start, i32 len, u8* text, i32 nbytes, i32* runs, i32 nruns,
                         i32 attrsOnly)
        {
        ux_ios_textview_replace(handle, node, start, len, text, nbytes, runs, nruns, attrsOnly);
        }
    void textViewSize(i32 handle, i32 node, i32* nbytes, i32* nruns)
        {
        ux_ios_textview_size(handle, node, nbytes, nruns);
        }
    i32 textViewRead(i32 handle, i32 node, u8* buf, i32 cap, i32* runs, i32 maxRuns)
        {
        return ux_ios_textview_read(handle, node, buf, cap, runs, maxRuns);
        }
    void textViewSelection(i32 handle, i32 node, i32* start, i32* len)
        {
        ux_ios_textview_selection(handle, node, start, len);
        }
    void textViewSetSelection(i32 handle, i32 node, i32 start, i32 len)
        {
        ux_ios_textview_set_selection(handle, node, start, len);
        }
    void textViewSetTyping(i32 handle, i32 node, i32 flags, i32 colour, i32 size)
        {
        ux_ios_textview_set_typing(handle, node, flags, colour, size);
        }
    void textFontName(i32 index, u8* name)
        {
        ux_ios_text_font_name(index, name);
        }
    i32 textFontFamilies(u8* buf, i32 cap)
        {
        return ux_ios_text_font_families(buf, cap);
        }
    void textViewFocus(i32 handle, i32 node)
        {
        ux_ios_textview_focus(handle, node);
        }
    i32 textViewHasFocus(i32 handle, i32 node)
        {
        return ux_ios_textview_has_focus(handle, node);
        }
    // A view the toolkit draws took the keyboard (a document's selected part): the drawn content holds
    // the native focus, so the hardware keys come to the toolkit.
    void viewTookFocus(i32 handle, i32 node)
        {
        ux_ios_view_took_focus(handle);
        }
    void fieldFocus(pointer ed, i32 handle, i32 node)
        {
        ux_ios_field_focus(handle, node);
        }
    void textViewSetEditable(i32 handle, i32 node, i32 on)
        {
        ux_ios_textview_set_editable(handle, node, on);
        }
    void textViewSetEmbedded(i32 handle, i32 node, i32 on)
        {
        ux_ios_textview_set_embedded(handle, node, on);
        }
    void textViewSetSpelling(i32 handle, i32 node, i32 flags)
        {
        ux_ios_textview_set_spelling(handle, node, flags);
        }
    i32 textViewSpelling(i32 handle, i32 node)
        {
        return ux_ios_textview_spelling(handle, node);
        }
    // UIKit checks spelling on the device.
    i32 spellCheckerIsLocal(void)
        {
        return (i32)1;
        }
    void textViewSetPlaceholder(i32 handle, i32 node, u8* text)
        {
        ux_ios_textview_set_placeholder(handle, node, text);
        }
    i32 textViewContentHeight(i32 handle, i32 node, i32 width)
        {
        return ux_ios_textview_content_height(handle, node, width);
        }
    i32 quietButtonNaturalWidth(u8* text)
        {
        return ux_ios_quiet_button_natural_width(text);
        }
    i32 controlNaturalWidth(i32 kind, u8* text)
        {
        return ux_ios_control_natural_width(kind, text);
        }
    void textViewSetSensitive(i32 handle, i32 node, i32 on)
        {
        ux_ios_set_sensitive(handle, node, on);
        }
    bool printHTML(i32 job, u8* doc, i32 n, u8* title, u8* pdfPath)
        {
        ux_ios_print_set_hook((pointer)&uxIosPrintDone);
        return ux_ios_print_html(job, doc, n, title, pdfPath) != (i32)0;
        }
    bool printImage(i32 job, u8* rgba, i32 w, i32 h, u8* title, u8* pdfPath)
        {
        ux_ios_print_set_hook((pointer)&uxIosPrintDone);
        return ux_ios_print_image(job, rgba, w, h, title, pdfPath) != (i32)0;
        }
    void textViewSetLook(i32 handle, i32 node, i32 background, i32 ink, i32 caret, i32 selection, i32 size,
                         i32 monospace)
        {
        ux_ios_textview_set_look(handle, node, background, ink, caret, selection, size, monospace);
        }

    bool driverAutoresizes(void)
        {
        return false;
        }
    void structSetSelectable(pointer h, i32 i, i32 on)
        {
        ((IOTree*)h).nodes[i].selectable = (i32)on;
        }
    void structSetEditable(pointer h, i32 i, i32 on)
        {
        ((IOTree*)h).nodes[i].editable = (i32)on;
        }

    void treeOffset(pointer tree, i32 obj, i32* ax, i32* ay)
        {
        ax[0] = (i32)0;
        ay[0] = (i32)0;
        }
    // Native controls are cut to the clipping views they are in (UXView.setClipsOf): the platform holds them
    // in the window, or in a native scroll view's document, where no view of ours cuts them, so a button or a
    // field in a clipping panel stood out past its edge.  The clip is the meet of the clipping views above
    // the control, up to its nearest native scroll view (which cuts and scrolls its own document); a layer mask; a control cut away whole takes no touches.
    void clipNatives(pointer tree, i32 handle)
        {
        IOTree* t = (IOTree*)tree;
        for (i32 i = (i32)0; i < t.count; i = i + (i32)1)
            {
            if (ux_ios_has_control(handle, i) == (i32)0)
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
                if ((i32)t.nodes[anc].kind == (i32)UXKindScroll && ux_ios_has_control(handle, anc) != (i32)0)
                    {
                    break;
                    }
                if (up >= (i32)0 && (i32)t.nodes[up].kind == (i32)UXKindScroll && ux_ios_has_control(handle, up) != (i32)0)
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
                ux_ios_set_control_clip(handle, i, (i32)0, (i32)0, (i32)0, (i32)0, (i32)0);
                }
            else
                {
                ux_ios_set_control_clip(handle, i, x0 - ax, y0 - ay, x1 > x0 ? x1 - x0 : (i32)0, y1 > y0 ? y1 - y0 : (i32)0, (i32)1);
                }
            }
        }
    void structAbsFrame(pointer h, i32 i, i32* x, i32* y, i32* w, i32* ht)
        {
        IONode* t = ((IOTree*)h).nodes;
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
    i32 hitOne(IONode* t, i32 i, i32 ox, i32 oy, i32 px, i32 py)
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
        return self.hitOne(((IOTree*)tree).nodes, start, (i32)0, (i32)0, x, y);
        }

    // ---- native realization --------------------------------------------------
    // Real UIKit controls overlay the shadow tree: a UIButton per XGKindButton,
    // a UILabel per Label — created once, repositioned thereafter, peers parked
    // for the fire path.  The custom-view kinds stay app-drawn through drawRect.
    // UXKindShield is a clear UIView above every control (ux_ios_make_shield), so UIKit's hit test
    // finds it first and a touch on a design surface reaches the toolkit instead of operating the
    // control under it.  It is raised again at the end of each realize.
    // The model is the truth: on every display an existing native control is set to its model's
    // value, so a change the app makes (a box checked, a radio's group moving, progress advancing)
    // shows.  Each setter leaves a control that already holds the value alone.
    void pushValue(i32 handle, i32 i, i32 kind, pointer peer)
        {
        UXLabel* lab = (UXLabel* ?)(Object*)peer;
        UXControl* actl = (UXControl* ?)(Object*)peer;
        if ((kind == (i32)UXKindLabel || kind == (i32)UXKindField) && actl != (UXControl*)0)
            {
            ux_ios_set_control_align(handle, i, actl.alignment()); // every display: an app may change it
            }
        if (kind == (i32)UXKindLabel && lab != (UXLabel*)0)
            {
            ux_ios_set_label_style(handle, i, lab.wraps ? (i32)1 : (i32)0, lab.textStyle);
            ux_ios_set_label_selectable(handle, i, lab.nativeSelectable()); // a long-press Copy menu
            }
        UXTextField* sfld = (UXTextField* ?)(Object*)peer;
        if (kind == (i32)UXKindField && sfld != (UXTextField*)0)
            {
            ux_ios_set_sensitive(handle, i, sfld.sensitive ? (i32)1 : (i32)0);
            ux_ios_set_keyboard(handle, i, sfld.digits ? (i32)1 : (i32)0);
            ux_ios_set_field_editable(handle, i, sfld.nativeEditable()); // read-only, still selectable
            // the placeholder as it is now: setPlaceholder after the field was made (each call keeps
            // a fresh copy, so a different pointer is a different prompt)
            if (sfld.place != gIosFieldPlace[handle * (i32)1024 + i])
                {
                ux_ios_set_field_placeholder(handle, i, sfld.place);
                gIosFieldPlace[handle * (i32)1024 + i] = sfld.place;
                }
            }
        // a label's or button's text as it is now: setTitle after the control was made reached only
        // the toolkit's tree, so the screen (and a snapshot) kept the first text
        UXControl* tctl = (UXControl* ?)(Object*)peer;
        if ((kind == (i32)UXKindLabel || kind == (i32)UXKindButton) && tctl != (UXControl*)0 && tctl.title != (u8*)0)
            {
            ux_ios_set_control_text(handle, i, tctl.title);
            }
        Object* o = (Object*)peer;
        if (o == (Object*)0)
            {
            return;
            }
        if (kind == (i32)UXKindCheckbox)
            {
            UXCheckbox* cb = (UXCheckbox* ?)o;
            if (cb != (UXCheckbox*)0)
                {
                ux_ios_set_switch(handle, i, cb.isChecked() ? (i32)1 : (i32)0);
                }
            }
        else if (kind == (i32)UXKindRadio)
            {
            UXRadioButton* rb = (UXRadioButton* ?)o;
            if (rb != (UXRadioButton*)0)
                {
                ux_ios_set_radio(handle, i, rb.isSelected() ? (i32)1 : (i32)0);
                }
            }
        else if (kind == (i32)UXKindSlider)
            {
            UXSlider* sl = (UXSlider* ?)o;
            if (sl != (UXSlider*)0)
                {
                ux_ios_set_slider_value(handle, i, sl.nativeValue());
                }
            }
        else if (kind == (i32)UXKindStepper)
            {
            UXStepper* st = (UXStepper* ?)o;
            if (st != (UXStepper*)0)
                {
                ux_ios_set_stepper_value(handle, i, st.nativeValue());
                }
            }
        else if (kind == (i32)UXKindProgress)
            {
            UXProgressBar* pg = (UXProgressBar* ?)o;
            if (pg != (UXProgressBar*)0)
                {
                ux_ios_set_progress(handle, i, pg.nativeFractionMille(), pg.nativeIndeterminate());
                }
            }
        else if (kind == (i32)UXKindSegmented)
            {
            UXSegmentedControl* sg = (UXSegmentedControl* ?)o;
            if (sg != (UXSegmentedControl*)0)
                {
                // segments added or relabelled since the control was made: built again
                if (sg.nativeSegsSig() != gIosSegSig[handle * (i32)1024 + i])
                    {
                    ux_ios_seg_reset(handle, i, sg.nativeSegCount());
                    for (i32 j = (i32)0; j < sg.nativeSegCount(); j = j + (i32)1)
                        {
                        ux_ios_seg_set_label(handle, i, j, sg.nativeSegLabel(j));
                        }
                    gIosSegSig[handle * (i32)1024 + i] = sg.nativeSegsSig();
                    }
                ux_ios_seg_select(handle, i, sg.nativeSelectedSeg());
                }
            }
        else if (kind == (i32)UXKindPopup)
            {
            UXPopUpButton* pb = (UXPopUpButton* ?)o;
            // items added, removed or retitled since: given again (and the selection with them)
            if (pb != (UXPopUpButton*)0 && pb.nativeItemsSig() != gIosPopupSig[handle * (i32)1024 + i])
                {
                ux_ios_popup_clear(handle, i);
                for (i32 j = (i32)0; j < pb.nativeItemCount(); j = j + (i32)1)
                    {
                    ux_ios_popup_add_item(handle, i, pb.nativeItemTitle(j));
                    }
                gIosPopupSig[handle * (i32)1024 + i] = pb.nativeItemsSig();
                gIosPopupShown[handle * (i32)1024 + i] = (i32)0;
                }
            // only when it moved: selecting rebuilds the button's menu
            if (pb != (UXPopUpButton*)0 && gIosPopupShown[handle * (i32)1024 + i] != pb.nativeSelected() + (i32)1)
                {
                ux_ios_popup_select(handle, i, pb.nativeSelected());
                gIosPopupShown[handle * (i32)1024 + i] = pb.nativeSelected() + (i32)1;
                }
            }
        }
    i32 isUnderTable(IOTree* t, i32 i)
        {
        i32 p = t.nodes[i].parent;
        while (p >= (i32)0)
            {
            if ((i32)t.nodes[p].kind == (i32)UXKindTable)
                {
                UXTableView* tv = (UXTableView* ?)(Object*)t.nodes[p].peer;
                if (tv != (UXTableView*)0)
                    {
                    return (i32)1;
                    }
                }
            p = t.nodes[p].parent;
            }
        return (i32)0;
        }
    void realizeTree(i32 handle, pointer tree)
        {
        IOTree* t = (IOTree*)tree;
        t.win = handle;
        // a window's native controls have 1024 places (UXIOS_MAXN in the shim, and the tables here are
        // handle * 1024 + node): a view past them has no control, rather than one in the next window's places
        for (i32 i = (i32)0; i < t.count && i < (i32)1024; i = i + (i32)1)
            {
            IONode* n = &t.nodes[i];
            if (n.gone != (i32)0)
                {
                continue; // taken out for good: its control is gone and stays gone
                }
            i32 ax = (i32)0;
            i32 ay = (i32)0;
            i32 aw = (i32)0;
            i32 ah = (i32)0;
            self.structAbsFrame(tree, i, &ax, &ay, &aw, &ah);
            // A native table covers its whole subtree (rows, cells, its scroller).
            if (self.isUnderTable(t, i) != (i32)0)
                {
                continue;
                }
            if (n.kind == (i32)UXKindShield)
                {
                ux_ios_make_shield(handle, ax, ay, aw, ah, self.effectiveHidden(tree, i));
                continue;
                }
            if (n.kind == (i32)UXKindScroll)
                {
                // A UIScrollView over the scroll view; its document view draws the scroll view's
                // document subtree (ux_scroll_draw), at the document's own place in the window.
                UXScrollView* sv = (UXScrollView* ?)(Object*)n.peer;
                if (sv == (UXScrollView*)0)
                    {
                    continue;
                    }
                i32 dn = sv.nativeDocNode();
                i32 dx = ax;
                i32 dy = ay;
                if (dn >= (i32)0)
                    {
                    i32 dw = (i32)0;
                    i32 dh = (i32)0;
                    self.structAbsFrame(tree, dn, &dx, &dy, &dw, &dh);
                    }
                if (ux_ios_has_control(handle, i) == (i32)0)
                    {
                    ux_ios_make_scroll(handle, i, ax, ay, aw, ah, sv.nativeContentHeight(), n.peer, dx, dy);
                    }
                else
                    {
                    ux_ios_set_control_frame(handle, i, ax, ay, aw, ah);
                    ux_ios_scroll_reload(handle, i, aw, ah, sv.nativeContentHeight(), dx, dy);
                    }
                ux_ios_scroll_style(handle, i, sv.nativeCornerRadius(), sv.nativeBorderRGB());
                ux_ios_set_control_hidden(handle, i, self.effectiveHidden(tree, i));
                continue;
                }
            if (n.kind == (i32)UXKindTable)
                {
                UXTableView* tv = (UXTableView* ?)(Object*)n.peer;
                if (tv == (UXTableView*)0)
                    {
                    continue;
                    }
                if (ux_ios_has_control(handle, i) == (i32)0)
                    {
                    // an outline is the same list, its flattened rows indented with chevrons
                    ux_ios_make_table(handle, i, ax, ay, aw, ah, n.peer, tv.nativeIsOutline());
                    }
                else
                    {
                    ux_ios_set_control_frame(handle, i, ax, ay, aw, ah);
                    ux_ios_table_reload(handle, i);
                    }
                if (tv.nativeHasRefresh() != (i32)0)
                    {
                    ux_ios_table_attach_refresh(handle, i);
                    tv.nativeAttachRefresh(handle, i);
                    }
                if (tv.nativeSelectionNeedsPush())
                    {
                    i32 rows[256];
                    i32 nsel = tv.selectedRowList(&rows[(i32)0], (i32)256);
                    ux_ios_table_select(handle, i, &rows[(i32)0], nsel);
                    tv.clearNativeSelectionPush();
                    }
                // a row scrollRowToVisible asked for
                if (tv.nativeScrollTarget() >= (i32)0)
                    {
                    ux_ios_table_scroll_to(handle, i, tv.nativeScrollTarget());
                    tv.clearNativeScroll();
                    }
                ux_ios_set_control_hidden(handle, i, self.effectiveHidden(tree, i));
                continue;
                }
            if (ux_ios_has_control(handle, i) != (i32)0)
                {
                ux_ios_set_control_frame(handle, i, ax, ay, aw, ah);
                ux_ios_set_control_hidden(handle, i, self.effectiveHidden(tree, i));
                ux_ios_set_control_enabled(handle, i, (i32)n.enabled);
                self.pushValue(handle, i, (i32)n.kind, n.peer);
                continue;
                }
            if (n.kind == (i32)UXKindButton)
                {
                u8* title = n.spec != (pointer)0 ? (u8*)n.spec : (u8*)"";
                ux_ios_make_button(handle, i, ax, ay, aw, ah, title);
                gIosCtlPeer[handle * (i32)1024 + i] = n.peer;
                UXButton* qb = (UXButton* ?)(Object*)n.peer;
                if (qb != (UXButton*)0 && qb.quiet)
                    {
                    ux_ios_button_set_quiet(handle, i, (i32)1);
                    }
                }
            else if (n.kind == (i32)UXKindLabel && n.spec != (pointer)0)
                {
                ux_ios_make_label(handle, i, ax, ay, aw, ah, (u8*)n.spec);
                UXLabel* nl = (UXLabel* ?)(Object*)n.peer;
                if (nl != (UXLabel*)0)
                    {
                    ux_ios_set_label_style(handle, i, nl.wraps ? (i32)1 : (i32)0, nl.textStyle);
                    ux_ios_set_label_selectable(handle, i, nl.nativeSelectable()); // copyable from the start
                    ux_ios_set_control_align(handle, i, nl.alignment());              // aligned from the start
                    }
                }
            else if (n.kind == (i32)UXKindHTMLView)
                {
                UXHTMLView* hv = (UXHTMLView* ?)(Object*)n.peer;
                if (hv != (UXHTMLView*)0)
                    {
                    ux_ios_make_htmlview(handle, i, ax, ay, aw, ah);
                    gIosCtlPeer[handle * (i32)1024 + i] = n.peer;
                    hv.nativeAttach(handle, i);
                    }
                }
            else if (n.kind == (i32)UXKindTextView)
                {
                UXTextView* tvp = (UXTextView* ?)(Object*)n.peer;
                if (tvp != (UXTextView*)0)
                    {
                    ux_ios_make_textview(handle, i, ax, ay, aw, ah);
                    gIosCtlPeer[handle * (i32)1024 + i] = n.peer;
                    tvp.nativeAttach(handle, i);
                    }
                }
            else if (n.kind == (i32)UXKindField)
                {
                IOField* f = (IOField*)n.spec;
                if (f != (IOField*)0)
                    {
                    ux_ios_make_field(handle, i, ax, ay, aw, ah, f.buf, f.cap, f.secure);
                    gIosCtlPeer[handle * (i32)1024 + i] = n.peer;
                    UXTextField* sf = (UXTextField* ?)(Object*)n.peer;
                    ux_ios_set_sensitive(handle, i, sf != (UXTextField*)0 && sf.sensitive ? (i32)1 : (i32)0);
                    ux_ios_set_keyboard(handle, i, sf != (UXTextField*)0 && sf.digits ? (i32)1 : (i32)0);
                    if (sf != (UXTextField*)0)
                        {
                        ux_ios_set_field_editable(handle, i, sf.nativeEditable()); // read-only from the start
                        // the placeholder given before the field existed (a form's, or the app's)
                        ux_ios_set_field_placeholder(handle, i, sf.place);
                        }
                    gIosFieldPlace[handle * (i32)1024 + i] = sf != (UXTextField*)0 ? sf.place : (u8*)0;
                    }
                }
            else if (n.kind == (i32)UXKindCheckbox)
                {
                // The platform's toggle idiom IS the switch — checked state
                // from the peer, exactly the mac driver's toggleState read.
                UXCheckbox* cb = (UXCheckbox* ?)(Object*)n.peer;
                if (cb != (UXCheckbox*)0)
                    {
                    u8* title = n.spec != (pointer)0 ? (u8*)n.spec : (u8*)"";
                    ux_ios_make_switch(handle, i, ax, ay, aw, ah, title,
                                       cb.isChecked() ? (i32)1 : (i32)0);
                    gIosCtlPeer[handle * (i32)1024 + i] = n.peer;
                    }
                }
            else if (n.kind == (i32)UXKindRadio)
                {
                UXRadioButton* rv = (UXRadioButton* ?)(Object*)n.peer;
                if (rv != (UXRadioButton*)0)
                    {
                    u8* title = n.spec != (pointer)0 ? (u8*)n.spec : (u8*)"";
                    ux_ios_make_radio(handle, i, ax, ay, aw, ah, title, rv.isSelected() ? (i32)1 : (i32)0);
                    gIosCtlPeer[handle * (i32)1024 + i] = n.peer;
                    }
                }
            else if (n.kind == (i32)UXKindSlider)
                {
                UXSlider* sv = (UXSlider* ?)(Object*)n.peer;
                if (sv != (UXSlider*)0)
                    {
                    ux_ios_make_slider(handle, i, ax, ay, aw, ah,
                                       sv.nativeMin(), sv.nativeMax(), sv.nativeValue());
                    gIosCtlPeer[handle * (i32)1024 + i] = n.peer;
                    }
                }
            else if (n.kind == (i32)UXKindStepper)
                {
                UXStepper* sv = (UXStepper* ?)(Object*)n.peer;
                if (sv != (UXStepper*)0)
                    {
                    ux_ios_make_stepper(handle, i, ax, ay, aw, ah,
                                        sv.nativeMin(), sv.nativeMax(), sv.nativeStep(),
                                        sv.nativeWraps() ? (i32)1 : (i32)0, sv.nativeValue());
                    gIosCtlPeer[handle * (i32)1024 + i] = n.peer;
                    }
                }
            else if (n.kind == (i32)UXKindProgress)
                {
                UXProgressBar* pgv = (UXProgressBar* ?)(Object*)n.peer;
                if (pgv != (UXProgressBar*)0)
                    {
                    ux_ios_make_progress(handle, i, ax, ay, aw, ah, pgv.nativeFractionMille());
                    gIosCtlPeer[handle * (i32)1024 + i] = n.peer;
                    }
                }
            else if (n.kind == (i32)UXKindToolbar)
                {
                UXToolbar* tv = (UXToolbar* ?)(Object*)n.peer;
                if (tv != (UXToolbar*)0)
                    {
                    ux_ios_make_toolbar(handle, i, ax, ay, aw, ah);
                    for (i32 j = (i32)0; j < tv.nativeItemCount(); j = j + (i32)1)
                        {
                        if (tv.nativeItemType(j) == (i32)UXTB_SEARCH)
                            {
                            ux_ios_toolbar_add_search(handle, i, tv.nativeItemTag(j), tv.nativeItemPlaceholder(j), (i32)tv.nativeItemWidth(j));
                            continue;
                            }
                        ux_ios_toolbar_add(handle, i, tv.nativeItemType(j), tv.nativeItemLabel(j), tv.nativeItemTag(j));
                        // its picture: the app's own, else the SF Symbol for its UXIcon name, else its title alone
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
                            ux_ios_toolbar_pixels(handle, i, tv.nativeItemTag(j), px, pw, ph);
                            free((pointer)px);
                            }
                        else
                            {
                            ux_ios_toolbar_symbol(handle, i, tv.nativeItemTag(j), UXIcon.sfSymbol(tv.nativeItemIcon(j)));
                            }
                        if (tv.nativeItemEnabled(j) == (i32)0)
                            {
                            ux_ios_toolbar_set_enabled(handle, i, tv.nativeItemTag(j), (i32)0); // greyed out (setItemEnabled)
                            }
                        }
                    tv.nativeAttachSearch(handle, i);
                    gIosCtlPeer[handle * (i32)1024 + i] = n.peer;
                    }
                }
            else if (n.kind == (i32)UXKindSegmented)
                {
                UXSegmentedControl* gv = (UXSegmentedControl* ?)(Object*)n.peer;
                if (gv != (UXSegmentedControl*)0)
                    {
                    ux_ios_make_segmented(handle, i, ax, ay, aw, ah, gv.nativeSegCount());
                    for (i32 j = (i32)0; j < gv.nativeSegCount(); j = j + (i32)1)
                        {
                        ux_ios_seg_set_label(handle, i, j, gv.nativeSegLabel(j));
                        }
                    ux_ios_seg_select(handle, i, gv.nativeSelectedSeg());
                    gIosSegSig[handle * (i32)1024 + i] = gv.nativeSegsSig();
                    gIosCtlPeer[handle * (i32)1024 + i] = n.peer;
                    }
                }
            else if (n.kind == (i32)UXKindPopup)
                {
                UXPopUpButton* pv = (UXPopUpButton* ?)(Object*)n.peer;
                if (pv != (UXPopUpButton*)0)
                    {
                    ux_ios_make_popup(handle, i, ax, ay, aw, ah);
                    for (i32 j = (i32)0; j < pv.nativeItemCount(); j = j + (i32)1)
                        {
                        ux_ios_popup_add_item(handle, i, pv.nativeItemTitle(j));
                        }
                    ux_ios_popup_select(handle, i, pv.nativeSelected());
                    gIosPopupSig[handle * (i32)1024 + i] = pv.nativeItemsSig();
                    // what it shows now: a slot a closed window left (its handle reused) must not
                    // pass for this popup's selection
                    gIosPopupShown[handle * (i32)1024 + i] = pv.nativeSelected() + (i32)1;
                    gIosCtlPeer[handle * (i32)1024 + i] = n.peer;
                    }
                }
            // apply the node's INITIAL state to a control created THIS pass —
            // the has-control branch above only serves later displays, so a
            // widget disabled/hidden before its first realize stayed pristine
            // (the state-pair portraits caught identical enabled/disabled
            // buttons on every single-pass backend)
            if (ux_ios_has_control(handle, i) != (i32)0)
                {
                if (n.enabled == (i32)0)
                    {
                    ux_ios_set_control_enabled(handle, i, (i32)0);
                    }
                if (self.effectiveHidden(tree, i) != (i32)0)
                    {
                    ux_ios_set_control_hidden(handle, i, (i32)1);
                    }
                }
            }
        // A native control inside a scroll view goes into that container's document, so it scrolls
        // and clips with it; so do a table and a scroll view inside another one (they own their surface,
        // but one left in the window stood still while the page scrolled by under it).  A GL view stays put.
        for (i32 i = (i32)0; i < t.count; i = i + (i32)1)
            {
            i32 kk = (i32)t.nodes[i].kind;
            if (kk == (i32)UXKindGLView || ux_ios_has_control(handle, i) == (i32)0)
                {
                continue;
                }
            i32 anc = (i32)t.nodes[i].parent;
            while (anc >= (i32)0)
                {
                if ((i32)t.nodes[anc].kind == (i32)UXKindScroll && ux_ios_has_control(handle, anc) != (i32)0)
                    {
                    i32 cx = (i32)0;
                    i32 cy = (i32)0;
                    i32 cw = (i32)0;
                    i32 chh = (i32)0;
                    self.structAbsFrame(tree, i, &cx, &cy, &cw, &chh);
                    ux_ios_reparent_to_scroll(handle, i, anc, cx, cy);
                    break;
                    }
                anc = (i32)t.nodes[anc].parent;
                }
            }
        self.clipNatives(tree, handle); // after the moves into documents
        ux_ios_raise_shield(handle); // above anything this pass created
        }

    // ---- painting ------------------------------------------------------------
    void treeSetUserDraw(pointer fn, pointer ud)
        {
        gIosUserFn = fn;
        gIosUserUd = ud;
        }
    void drawOne(IOTree* t, i32 i)
        {
        if (i < (i32)0 || t.nodes[i].hidden != (i32)0)
            {
            return;
            }
        i32 k = t.nodes[i].kind;
        // A node with a native control paints itself — never draw under it.
        bool native = t.win != (i32)0 && ux_ios_has_control(t.win, i) != (i32)0;
        // ...and a native table paints its whole subtree: its rows are the UITableView's.
        if (native && (k == (i32)UXKindTable || k == (i32)UXKindScroll))
            {
            return; // ...as a native scroll container's document paints its own (ux_scroll_draw)
            }
        if (!native)
            {
            // The GEM rule: every non-native node is app-drawn through the
            // userdraw seam — View AND the custom-drawn controls.  (Same gap,
            // same fix as the web driver; the capture pipeline found it.)
            if (gIosUserFn != (pointer)0)
                {
                // A view's drawing stays INSIDE ITS FRAME, as an NSView's does.
                i32 vx = (i32)0;
                i32 vy = (i32)0;
                i32 vw = (i32)0;
                i32 vh = (i32)0;
                self.structAbsFrame((pointer)t, i, &vx, &vy, &vw, &vh);
                ux_ios_clip(vx - gIosDrawOX, vy - gIosDrawOY, vw, vh); // in the surface's own space
                // A GL view that owns a context is painted with its last frame, never by
                // drawRect: the two are alternative renderers.
                bool gl = t.nodes[i].kind == (i32)UXKindGLView && t.nodes[i].peer != (pointer)0
                          && ux_ios_gl_paint(t.nodes[i].peer, t.win, vx, vy, vw, vh) != (i32)0;
                if (!gl)
                    {
                    UXIosUserDrawFn* f = (UXIosUserDrawFn*)gIosUserFn;
                    f((pointer)t.nodes, i, gIosUserUd);
                    }
                ux_ios_clip_end();
                }
            }
        bool clips = t.nodes[i].clips != (i32)0;
        if (clips)
            {
            i32 cx = (i32)0;
            i32 cy = (i32)0;
            i32 cw = (i32)0;
            i32 chh = (i32)0;
            self.structAbsFrame((pointer)t, i, &cx, &cy, &cw, &chh);
            i32 ci = (i32)t.nodes[i].clipIn;
            ux_ios_clip_round(cx + ci - gIosDrawOX, cy + ci - gIosDrawOY, cw - ci * (i32)2, chh - ci * (i32)2, (i32)t.nodes[i].clipR);
            }
        i32 c = t.nodes[i].head;
        while (c >= (i32)0)
            {
            self.drawOne(t, (i32)c);
            c = t.nodes[c].next;
            }
        if (clips)
            {
            ux_ios_clip_end();
            }
        }
    void treeDraw(pointer tree, i32 start, i32 clx, i32 cly, i32 clw, i32 clh)
        {
        gIosDrawTree = (IOTree*)tree;
        self.drawOne((IOTree*)tree, start);
        }
    // the view is clipped to its frame by this driver's own tree walk
    void endViewDraw(void)
        {
        }
    // ---- offscreen drawing: UXView.renderAt ----
    bool offscreenBegin(i32 w, i32 h)
        {
        if (gIosGfxOff == (UXIosGraphics*)0)
            {
            gIosGfxOff = new UXIosGraphics();
            }
        return ux_ios_offscreen_begin(w, h) != (i32)0;
        }
    UXGraphics* offscreenBind(i32 x, i32 y, i32 w, i32 h, i32 cx, i32 cy, i32 cw, i32 ch)
        {
        ux_ios_offscreen_clip(cx, cy, cw, ch);
        gIosGfxOff.bind(UXGeom.make((i32)x, (i32)y, (i32)w, (i32)h));
        return gIosGfxOff;
        }
    bool offscreenEnd(u32* out)
        {
        return ux_ios_offscreen_end(out) != (i32)0;
        }
    UXGraphics* beginViewDraw(i32 ax, i32 ay, i32 aw, i32 ah)
        {
        gIosGfx.bind(UXGeom.make((i32)(ax - gIosDrawOX), (i32)(ay - gIosDrawOY), (i32)aw, (i32)ah));
        return gIosGfx;
        }
    void setDrawOffset(i32 x, i32 y)
        {
        gIosDrawOX = x;
        gIosDrawOY = y;
        }
    // A scroll view is a UIScrollView, which owns the offset (realizeTree)
    i32 tablesNative(void)
        {
        return (i32)1;
        }
    bool scrollsNatively(void)
        {
        return true;
        }
    void nativeScrollTo(pointer h, i32 node, i32 px)
        {
        ux_ios_scroll_set(((IOTree*)h).win, node, px);
        }
    i32 nativeScrollPx(pointer h, i32 node)
        {
        return ux_ios_scroll_get(((IOTree*)h).win, node);
        }

    // ---- text editing (the shared engine; the UITextField overlay is a milestone) ----
    pointer fieldEditorNew(u8* buf, i32 cap)
        {
        IOField* f = (IOField*)malloc((u32)sizeof(IOField));
        f.buf = buf;
        f.cap = cap;
        f.valid = (u8*)0;
        f.place = (u8*)0;
        f.secure = (i32)0;
        return (pointer)f;
        }
    void fieldEditorSetValid(pointer ed, u8* valid)
        {
        ((IOField*)ed).valid = valid;
        }
    // the UITextField's selection while it is first responder (code points)
    i32 fieldGetSelection(pointer ed, i32 handle, i32 node, i32* start, i32* length)
        {
        return ux_ios_field_get_selection(handle, node, start, length);
        }
    i32 fieldSetSelection(pointer ed, i32 handle, i32 node, i32 start, i32 length)
        {
        return ux_ios_field_set_selection(handle, node, start, length);
        }
    i32 fieldSetText(pointer ed, i32 handle, i32 node, u8* text)
        {
        return ux_ios_field_set_text(handle, node, text);
        }
    i32 fieldReplaceSelection(pointer ed, i32 handle, i32 node, u8* text)
        {
        return ux_ios_field_replace_selection(handle, node, text);
        }
    void fieldEditorSetPlaceholder(pointer ed, u8* s)
        {
        ((IOField*)ed).place = s;
        }
    void fieldEditorSetSecure(pointer ed, i32 on)
        {
        ((IOField*)ed).secure = on;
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
        IOField* f = (IOField*)((IOTree*)tree).nodes[obj].spec;
        if (f == (IOField*)0)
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
            if (c <= (i32)0)
                {
                return (i32)0;
                }
            for (i32 i = c - (i32)1; i < len; i = i + (i32)1)
                {
                b[i] = b[i + (i32)1];
                }
            caret[0] = c - (i32)1;
            return (i32)1;
            }
        if (ch < (i32)32 || ch > (i32)126)
            {
            return (i32)0;
            }
        if (len + (i32)1 >= f.cap)
            {
            return (i32)0;
            }
        if (f.valid != (u8*)0)
            {
            i32 vlen = (i32)0;
            while (f.valid[vlen] != (u8)0)
                {
                vlen = vlen + (i32)1;
                }
            u8 code = c < vlen ? f.valid[c] : (u8)88;
            if (!self.validOk(code, ch))
                {
                return (i32)0;
                }
            }
        for (i32 i = len; i >= c; i = i - (i32)1)
            {
            b[i + (i32)1] = b[i];
            }
        b[c] = (u8)ch;
        caret[0] = c + (i32)1;
        return (i32)1;
        }

    // ---- menus / alerts: their milestones (UIMenu, UIAlertController) --------
    // No menu bar on iOS: the app's menus hang from the "more" button (libUXIos.m), handed over as
    // one string.  An item's ordinal is its index in its title, as on the web.
    pointer menuBuild(pointer defs, i32 n, i32 screenW)
        {
        return (pointer)UXMenuEncode.encode(defs, n);
        }
    void menuShow(pointer menu, i32 show)
        {
        ux_ios_menu_set(show != (i32)0 && menu != (pointer)0 ? (u8*)menu : (u8*)"");
        }
    // a UIMenu nests; a context menu's submenu is a sheet of its own
    bool menuSubmenus(void)
        {
        return true;
        }
    i32 menuItemOrd(pointer menu, i32 titleOrd, i32 itemObj)
        {
        return itemObj;
        }
    void menuCheck(pointer menu, i32 titleOrd, i32 itemOrd, i32 on)
        {
        ux_ios_menu_state(titleOrd, itemOrd, (i32)0, on);
        }
    void menuEnable(pointer menu, i32 titleOrd, i32 itemOrd, i32 on)
        {
        ux_ios_menu_state(titleOrd, itemOrd, (i32)1, on);
        }
    // Modal for real: UIAlertController presented un-animated, with a nested
    // CFRunLoop giving async iOS the synchronous contract (the sync-modal
    // shape the plan named).  Last-of-several = the cancel role.
    // A context menu (UXMenu.popUp): an action sheet at the point, waited for as the alert is.
    i32 menuPopUp(i32 handle, pointer titles, pointer flags, i32 n, i32 x, i32 y)
        {
        return ux_ios_menu_popup(handle, titles, flags, n, x, y);
        }
    i32 alertRun(i32 icon, u8* lines, u8* buttons, i32 defaultBtn)
        {
        return ux_ios_alert(icon, lines, buttons, defaultBtn);
        }

    // ---- events: the B + A model — input arrives via target-actions, never here.
    // nextEvent exists for run()'s shape on the OTHER backends; the ios-loop
    // milestone routes run() into the shell instead, and this stays a timeout.
    void nextEvent(i32 timeoutMs, UXEvent* ev)
        {
        ev.init();
        }
    void pumpMessages(i32 timeoutMs, UXEvent* ev)
        {
        ev.init();
        }
    i32 windowAtPoint(i32 x, i32 y)
        {
        return (i32)0;
        }
    // native controls own drag
    // the platform owns the loop: a drag arrives as touch events (UXTouch.xc)
    bool dragTrackingIsModal(void)
        {
        return false;
        }
    i32 trackDragStep(i32* x, i32* y)
        {
        return (i32)0;
        }
    i32 trackDragStepWithin(i32* x, i32* y, i32 ms)
        {
        return (i32)0; // a drag arrives as events here, not through a modal loop
        }

    i32 liveNativeCount(void)
        {
        return ux_ios_native_count();
        }
    }
