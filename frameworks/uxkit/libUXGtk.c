/* libUXGtk.c — the GTK4 shim under UXGtkDriver (sibling of libUXAppKit.m /
 * libUXIos.m): the Linux-desktop backend, GTK4 per the plan (phase 1b).
 *
 * A UX window is a GtkWindow holding a GtkFixed (absolute layout, the
 * toolkit's coordinate model) with a GtkDrawingArea across it as the paint
 * seam — its draw func binds a cairo_t and calls the registered content
 * callback, which walks the neutral tree and comes back through the
 * ux_gtk_* drawing ops.  Native controls (real GtkButton/GtkCheckButton/
 * GtkEntry/GtkScale/GtkSpinButton/GtkProgressBar/GtkDropDown/GtkLabel)
 * overlay it in the fixed, keyed [handle][node]; their signals land in the
 * registered fire/value/field hooks — the notification model every native
 * backend shares.
 *
 * Headless proof rig: ux_gtk_render() runs the content callback against an
 * offscreen cairo image surface (the same drawing chain, no compositor
 * needed); ux_gtk_pixel() reads it back.  ux_gtk_test_click() emits the
 * real "clicked" signal on a native button — GTK4 removed synthetic event
 * injection, and the signal IS the button's genuine fire path.
 */
#include <gtk/gtk.h>
#include <gio/gio.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include <dlfcn.h>
#include <pthread.h>
#include "ux_posix_fs.h" // listDir / delete / rename / copy for the drawn file panel

/* A size request below -1 (-1 is "natural") trips a GTK assertion: a frame the layout made negative (a
 * field column narrower than its label) is asked for as 0 instead.  Every call below goes through it. */
static void uxgtk_size_request(GtkWidget* w, int width, int height)
    {
    (gtk_widget_set_size_request)(w, width < -1 ? 0 : width, height < -1 ? 0 : height);
    }
#define gtk_widget_set_size_request(w, a, b) uxgtk_size_request((w), (a), (b))

#define UXGTK_MAXW 64
/* The nodes of one window's tree a native widget can be made for (a designer's window runs to
 * several hundred). */
#define UXGTK_MAXN 4096
/* A (window, node) pair that names a place in the tables: every entry point that takes one checks it first, so
 * a view past a window's places (a long received page makes tens of thousands) reaches no other window's. */
#define UX_NODE_OK(h, n) ((h) >= 0 && (h) < UXGTK_MAXW && (n) >= 0 && (n) < UXGTK_MAXN)

typedef void (*ux_content_fn)(int handle, int wx, int wy, int ww, int wh, void* ud);
typedef void (*ux_fire_fn)(int handle, int node);
typedef void (*ux_value_fn)(int handle, int node, int value);
typedef void (*ux_field_fn)(int handle, int node);
typedef void (*ux_mouse_fn)(int kind, int x, int y, int handle, int extra);

static ux_fire_fn gFire;
static ux_value_fn gValue;
static ux_field_fn gField;
void ux_gtk_set_control_fire(void* fn)
    {
    gFire = (ux_fire_fn)fn;
    }
void ux_gtk_set_value_changed(void* fn)
    {
    gValue = (ux_value_fn)fn;
    }
void ux_gtk_set_field_hooks(void* fn)
    {
    gField = (ux_field_fn)fn;
    }
/* The same field's other announcement: Return.  GtkEntry's "activate" is exactly that key (and
 * nothing else), so this is the signal the neutral onSubmit rides on. */
static ux_field_fn gFieldSubmit;
void ux_gtk_set_field_submit_hooks(void* fn)
    {
    gFieldSubmit = (ux_field_fn)fn;
    }
/* Up, Down, Escape and Backspace at the start, offered to the neutral field first (UXTextField.setOnKey):
 * nonzero when its owner took the key. */
typedef int (*ux_field_key_fn)(int, int, int);
static ux_field_key_fn gFieldKey;
void ux_gtk_set_field_key_hooks(void* fn)
    {
    gFieldKey = (ux_field_key_fn)fn;
    }
/* ...and its editing ending, however the focus left (a click elsewhere, Tab): the neutral onEndEditing. */
static ux_field_fn gFieldEnded;
void ux_gtk_set_field_end_hooks(void* fn)
    {
    gFieldEnded = (ux_field_fn)fn;
    }
/* ...and the focus coming into it (a click, Tab): the window's first responder follows. */
static ux_field_fn gFieldBegan;
void ux_gtk_set_field_begin_hooks(void* fn)
    {
    gFieldBegan = (ux_field_fn)fn;
    }

/* ── pointer input ───────────────────────────────────────────────────────────
 * GTK had NO toolkit-level pointer input at all: native widgets fired their own
 * "clicked" signals, but a press on a drawing area went nowhere and
 * trackDragStep was a stub returning 0.  Everything UXKit draws and drags
 * itself was therefore dead on Linux -- a split divider, a slider thumb, a
 * scroll drag -- and it failed by doing nothing, which reads as "the toolkit
 * has no split views" rather than as a bug.
 *
 * PROPAGATION PHASE: bubble, deliberately, and it has a known consequence.
 * Events reach the target widget first, so a press on something UXKit DREW
 * (a split divider, a slider thumb, a canvas) bubbles up to this controller and
 * is delivered -- but a press on a NATIVE GtkWidget is consumed by that widget
 * and the toolkit never sees it.  Capture phase would see both, at the cost of
 * a press on a native button being delivered twice: once here (the hit-test
 * finds the control and fires its action) and once through the widget's own
 * "clicked" signal.  GTK4 removed synthetic event injection, so that
 * double-fire cannot be tested headlessly -- and an untestable change that
 * might fire every action in every GTK app twice is not one to make blind.
 *
 * What this costs today: an editor putting a transparent overlay over live
 * native controls (Rocks' canvas) intercepts presses on macOS and Windows,
 * where the overlay is a real native view, but not on GTK, where plain views
 * are drawn rather than realized.  Selecting a native control by clicking it
 * therefore does not yet work on the GTK canvas; the background, boxes and
 * everything toolkit-drawn do.  Closing that needs a driver-level "this window
 * is a design surface" seam, not a propagation phase.
 *
 * A LEGACY event controller rather than GtkGestureClick/GtkGestureDrag: the
 * gestures interpret (thresholds, claiming the sequence, denying each other),
 * and what is wanted here is exactly what AppKit and Win32 provide -- the raw
 * press, motion and release.  One controller per window, no interpretation, no
 * two gestures arguing over who owns the drag.
 */
static ux_mouse_fn gMouse;
static double gPtrX, gPtrY;
static int gBtnDown, gPtrMoved;
static int gPrimaryDown; /* the primary is held: a move is a drag, not a hover */
static int gFollowing;   /* inside ux_gtk_drag_next: a move belongs to the drag being followed */
/* The modifier keys at the latest event, as the toolkit's UX_MOD_* (UXEvent.xc): shift $03,
 * control $04, alt $08, super/meta $10.  The driver stamps them on what it dispatches. */
static int gMods;
int ux_gtk_modifiers(void)
    {
    return gMods;
    }
/* The wheel's horizontal delta for the event being dispatched, in the DOM's sense (pixels, positive
 * scrolls right): the dispatch carries the vertical one only. */
static int gWheelDX;
int ux_gtk_wheel_dx(void)
    {
    return gWheelDX;
    }
static double gPinchLast; /* a touchpad pinch's scale at its previous update (GTK's is cumulative) */
static int mods_of(GdkModifierType m)
    {
    return ((m & GDK_SHIFT_MASK) ? 0x03 : 0) | ((m & GDK_CONTROL_MASK) ? 0x04 : 0) |
           ((m & GDK_ALT_MASK) ? 0x08 : 0) | ((m & (GDK_SUPER_MASK | GDK_META_MASK)) ? 0x10 : 0);
    }
void ux_gtk_set_mouse(void* fn)
    {
    gMouse = (ux_mouse_fn)fn;
    }

static GtkWindow* gWin[UXGTK_MAXW];
static GtkFixed* gFix[UXGTK_MAXW];
static GtkWidget* gArea[UXGTK_MAXW];
static ux_content_fn gContent[UXGTK_MAXW];
static void* gContentUd[UXGTK_MAXW];
static GtkWidget* gCtl[UXGTK_MAXW][UXGTK_MAXN];
/* Native scroll containers (UXScrollView): a GtkScrolledWindow whose child is a GtkFixed DOCUMENT
 * holding a drawing area the size of the content, which paints the scroll view's document subtree,
 * and any native control inside the scroll view.  docX/docY are the document's place in the window's
 * content (the toolkit's absolute coordinates, unscrolled: the container owns the offset). */
typedef struct
    {
    GtkWidget* doc;  /* the GtkFixed in the GtkScrolledWindow */
    GtkWidget* area; /* its drawing area */
    void* sv;        /* the UXScrollView */
    int docX, docY;
    } GtkScrollRec;
static GtkScrollRec gScroll[UXGTK_MAXW][UXGTK_MAXN];
static unsigned short gInDoc[UXGTK_MAXW][UXGTK_MAXN]; /* a control moved into scroll node n's document: n + 1 */
static int scroll_doc_point(int handle, double wx, double wy, double* x, double* y);
static char* gFieldBuf[UXGTK_MAXW * UXGTK_MAXN];
static int gFieldCap[UXGTK_MAXW * UXGTK_MAXN];
static int gNextH = 1, gLive = 0;
static cairo_t* gCr; /* the cairo of the draw in flight */

/* ── boot / loop ─────────────────────────────────────────────────────────── */
/* ---- the Edit menu's roles for a native text widget --------------------------------------------------
   For a menu item nothing in the toolkit took: the focused GtkText, GtkEntry or GtkTextView in the
   active window carries the role out through its own actions (clipboard.copy, selection.select-all,
   text.undo...).  validate != 0 only asks whether one has the focus.  1 if so. */
int ux_gtk_edit_role_native(const char* role, int validate)
    {
    GListModel* tops = gtk_window_get_toplevels();
    GtkWidget* focus = NULL;
    for (guint i = 0; i < g_list_model_get_n_items(tops) && !focus; i++)
        {
        GtkWindow* w = GTK_WINDOW(g_list_model_get_item(tops, i));
        if (gtk_window_is_active(w))
            focus = gtk_root_get_focus(GTK_ROOT(w));
        g_object_unref(w);
        }
    /* a GtkEntry's focus is its GtkText child */
    if (!focus || !role || !(GTK_IS_TEXT(focus) || GTK_IS_TEXT_VIEW(focus)))
        return 0;
    if (validate)
        return 1;
    const char* act = strcmp(role, "copy") == 0 ? "clipboard.copy" : strcmp(role, "cut") == 0 ? "clipboard.cut"
                    : strcmp(role, "paste") == 0 ? "clipboard.paste" : strcmp(role, "selectAll") == 0 ? "selection.select-all"
                    : strcmp(role, "delete") == 0 ? "selection.delete" : strcmp(role, "undo") == 0 ? "text.undo"
                    : strcmp(role, "redo") == 0 ? "text.redo" : NULL;
    return act ? (gtk_widget_activate_action(focus, act, NULL) ? 1 : 0) : 0;
    }

/* ---- the clipboard (UXPasteboard.general) ----------------------------------------------------------
   The display's GdkClipboard, its text.  A clipboard another app holds is read asynchronously in GTK 4:
   the main context is turned until the text comes (or a second goes by).  The change count is the
   clipboard's "changed" signals, so another app's copy moves it too. */
static int g_clip_count = 0;
static int g_clip_watching = 0;
static char* g_clip_text = NULL;
static int g_clip_done = 0;
static void clip_changed(GdkClipboard* cb, gpointer d)
    {
    g_clip_count++;
    }
static GdkClipboard* clip_board(void)
    {
    GdkDisplay* dpy = gdk_display_get_default();
    GdkClipboard* cb = dpy ? gdk_display_get_clipboard(dpy) : NULL;
    if (cb && !g_clip_watching)
        {
        g_clip_watching = 1;
        g_signal_connect(cb, "changed", G_CALLBACK(clip_changed), NULL);
        }
    return cb;
    }
int ux_gtk_clip_set(const char* s)
    {
    GdkClipboard* cb = clip_board();
    if (!cb)
        return 0;
    gdk_clipboard_set_text(cb, s ? s : "");
    return 1;
    }
static void clip_read_done(GObject* src, GAsyncResult* res, gpointer d)
    {
    char* t = gdk_clipboard_read_text_finish(GDK_CLIPBOARD(src), res, NULL);
    free(g_clip_text);
    g_clip_text = t ? strdup(t) : NULL;
    g_free(t);
    g_clip_done = 1;
    }
const char* ux_gtk_clip_text(void)
    {
    GdkClipboard* cb = clip_board();
    if (!cb)
        return NULL;
    g_clip_done = 0;
    gdk_clipboard_read_text_async(cb, NULL, clip_read_done, NULL);
    gint64 until = g_get_monotonic_time() + G_USEC_PER_SEC;
    while (!g_clip_done && g_get_monotonic_time() < until)
        g_main_context_iteration(NULL, FALSE);
    return g_clip_done ? g_clip_text : NULL;
    }
int ux_gtk_clip_count(void)
    {
    clip_board();
    return g_clip_count;
    }

/* The clipboard's other kinds (UXPasteboard.types, dataForType, setData): 1 plain text, 2 HTML (text/html,
 * as UTF-8: a UTF-16 one, as some browsers offer, is converted), 4 a picture (any image GDK reads, saved
 * as PNG).  Reads turn the main context until they finish (two seconds at most), as the text's does, and
 * are kept until the clipboard changes. */
static GBytes* g_clip_bytes = NULL;
static int g_clip_bdone = 0;
static int g_clip_read_kind = 0;
static int g_clip_read_count = -1;
static GBytes* g_clip_read = NULL;
static void clip_turn(int* done)
    {
    gint64 until = g_get_monotonic_time() + 2 * G_USEC_PER_SEC;
    while (!*done && g_get_monotonic_time() < until)
        g_main_context_iteration(NULL, FALSE);
    }
static void clip_splice_done(GObject* src, GAsyncResult* res, gpointer d)
    {
    GOutputStream* out = G_OUTPUT_STREAM(src);
    if (g_output_stream_splice_finish(out, res, NULL) >= 0)
        g_clip_bytes = g_memory_output_stream_steal_as_bytes(G_MEMORY_OUTPUT_STREAM(out));
    g_object_unref(out);
    g_clip_bdone = 1;
    }
static void clip_stream_done(GObject* src, GAsyncResult* res, gpointer d)
    {
    GInputStream* in = gdk_clipboard_read_finish(GDK_CLIPBOARD(src), res, NULL, NULL);
    if (!in)
        {
        g_clip_bdone = 1;
        return;
        }
    GOutputStream* out = g_memory_output_stream_new_resizable();
    g_output_stream_splice_async(out, in, G_OUTPUT_STREAM_SPLICE_CLOSE_SOURCE | G_OUTPUT_STREAM_SPLICE_CLOSE_TARGET,
                                 G_PRIORITY_DEFAULT, NULL, clip_splice_done, NULL);
    g_object_unref(in);
    }
/* One MIME type's bytes, or NULL.  The caller owns the result. */
static GBytes* clip_read_mime(const char* mime)
    {
    GdkClipboard* cb = clip_board();
    if (!cb || !gdk_content_formats_contain_mime_type(gdk_clipboard_get_formats(cb), mime))
        return NULL;
    const char* mimes[] = { mime, NULL };
    g_clip_bytes = NULL;
    g_clip_bdone = 0;
    gdk_clipboard_read_async(cb, mimes, G_PRIORITY_DEFAULT, NULL, clip_stream_done, NULL);
    clip_turn(&g_clip_bdone);
    GBytes* b = g_clip_bdone ? g_clip_bytes : NULL;
    g_clip_bytes = NULL;
    return b;
    }
static GdkTexture* g_clip_tex = NULL;
static int g_clip_tdone = 0;
static void clip_texture_done(GObject* src, GAsyncResult* res, gpointer d)
    {
    g_clip_tex = gdk_clipboard_read_texture_finish(GDK_CLIPBOARD(src), res, NULL);
    g_clip_tdone = 1;
    }
static int clip_has_picture(GdkContentFormats* f)
    {
    return gdk_content_formats_contain_gtype(f, GDK_TYPE_TEXTURE) || gdk_content_formats_contain_mime_type(f, "image/png") ||
           gdk_content_formats_contain_mime_type(f, "image/jpeg") || gdk_content_formats_contain_mime_type(f, "image/tiff") ||
           gdk_content_formats_contain_mime_type(f, "image/bmp");
    }
int ux_gtk_clip_kinds(void)
    {
    GdkClipboard* cb = clip_board();
    if (!cb)
        return 0;
    GdkContentFormats* f = gdk_clipboard_get_formats(cb);
    int k = 0;
    if (gdk_content_formats_contain_gtype(f, G_TYPE_STRING) || gdk_content_formats_contain_mime_type(f, "text/plain;charset=utf-8") ||
        gdk_content_formats_contain_mime_type(f, "text/plain"))
        k |= 1;
    if (gdk_content_formats_contain_mime_type(f, "text/html"))
        k |= 2;
    if (clip_has_picture(f))
        k |= 4;
    return k;
    }
static GBytes* clip_read_kind(int kind)
    {
    if (kind == 1)
        {
        const char* t = ux_gtk_clip_text();
        return t ? g_bytes_new(t, strlen(t)) : NULL;
        }
    if (kind == 2)
        {
        GBytes* b = clip_read_mime("text/html");
        gsize n = 0;
        const unsigned char* p = b ? g_bytes_get_data(b, &n) : NULL;
        if (p && n >= 2 && ((p[0] == 0xFF && p[1] == 0xFE) || (p[0] == 0xFE && p[1] == 0xFF)))
            {
            gsize got = 0;
            char* u = g_convert((const char*)p, (gssize)n, "UTF-8", "UTF-16", NULL, &got, NULL);
            g_bytes_unref(b);
            b = u ? g_bytes_new_take(u, got) : NULL;
            }
        return b;
        }
    if (kind == 4)
        {
        GdkClipboard* cb = clip_board();
        if (!cb || !clip_has_picture(gdk_clipboard_get_formats(cb)))
            return NULL;
        g_clip_tex = NULL;
        g_clip_tdone = 0;
        gdk_clipboard_read_texture_async(cb, NULL, clip_texture_done, NULL);
        clip_turn(&g_clip_tdone);
        GdkTexture* t = g_clip_tdone ? g_clip_tex : NULL;
        g_clip_tex = NULL;
        if (!t)
            return NULL;
        GBytes* png = gdk_texture_save_to_png_bytes(t);
        g_object_unref(t);
        return png;
        }
    return NULL;
    }
int ux_gtk_clip_read(int kind, unsigned char* out, int cap)
    {
    int cc = ux_gtk_clip_count();
    if (g_clip_read_kind != kind || g_clip_read_count != cc)
        {
        if (g_clip_read)
            g_bytes_unref(g_clip_read);
        g_clip_read = clip_read_kind(kind);
        g_clip_read_kind = kind;
        g_clip_read_count = cc;
        }
    if (!g_clip_read)
        return -1;
    gsize n = 0;
    const void* p = g_bytes_get_data(g_clip_read, &n);
    if (out && cap > 0 && n > 0)
        memcpy(out, p, n < (gsize)cap ? n : (gsize)cap);
    return (int)n;
    }
/* A write of several kinds at once: one content provider offering each (a picture as a texture, which GDK
 * offers in every image format it writes, PNG among them). */
static char* g_clip_w_text = NULL;
static GBytes* g_clip_w_html = NULL;
static GBytes* g_clip_w_png = NULL;
static int g_clip_writing = 0;
int ux_gtk_clip_write_begin(void)
    {
    free(g_clip_w_text);
    g_clip_w_text = NULL;
    if (g_clip_w_html)
        g_bytes_unref(g_clip_w_html);
    if (g_clip_w_png)
        g_bytes_unref(g_clip_w_png);
    g_clip_w_html = g_clip_w_png = NULL;
    g_clip_writing = 1;
    return 1;
    }
void ux_gtk_clip_write_add(int kind, const unsigned char* b, int n)
    {
    if (!g_clip_writing || n < 0)
        return;
    if (kind == 1)
        {
        free(g_clip_w_text);
        g_clip_w_text = malloc((size_t)n + 1);
        memcpy(g_clip_w_text, b, (size_t)n);
        g_clip_w_text[n] = 0;
        }
    else if (kind == 2)
        g_clip_w_html = g_bytes_new(b, (gsize)n);
    else if (kind == 4)
        g_clip_w_png = g_bytes_new(b, (gsize)n);
    }
int ux_gtk_clip_write_end(void)
    {
    GdkClipboard* cb = clip_board();
    if (!g_clip_writing || !cb)
        return 0;
    g_clip_writing = 0;
    GdkContentProvider* parts[3];
    int np = 0;
    if (g_clip_w_png)
        {
        GdkTexture* t = gdk_texture_new_from_bytes(g_clip_w_png, NULL);
        if (t)
            {
            parts[np++] = gdk_content_provider_new_typed(GDK_TYPE_TEXTURE, t);
            g_object_unref(t);
            }
        }
    if (g_clip_w_html)
        parts[np++] = gdk_content_provider_new_for_bytes("text/html", g_clip_w_html);
    if (g_clip_w_text)
        parts[np++] = gdk_content_provider_new_typed(G_TYPE_STRING, g_clip_w_text);
    GdkContentProvider* all = gdk_content_provider_new_union(parts, (gsize)np);
    int ok = gdk_clipboard_set_content(cb, all) ? 1 : 0;
    g_object_unref(all);
    return ok;
    }
/* For tests, another app's copy: HTML with its text; a picture of w x h ARGB pixels as a texture.  And the
 * length of what the clipboard holds of a MIME type (-1 none). */
void ux_gtk_test_clip_html(const char* html, const char* text)
    {
    GdkClipboard* cb = clip_board();
    GdkContentProvider* parts[2];
    GBytes* h = g_bytes_new(html, strlen(html));
    parts[0] = gdk_content_provider_new_for_bytes("text/html", h);
    parts[1] = gdk_content_provider_new_typed(G_TYPE_STRING, text);
    GdkContentProvider* all = gdk_content_provider_new_union(parts, 2);
    gdk_clipboard_set_content(cb, all);
    g_object_unref(all);
    g_bytes_unref(h);
    }
void ux_gtk_test_clip_picture(int w, int h, const unsigned int* argb)
    {
    GBytes* b = g_bytes_new(argb, (gsize)w * (gsize)h * 4);
    GdkTexture* t = gdk_memory_texture_new(w, h, GDK_MEMORY_B8G8R8A8, b, (gsize)w * 4);
    gdk_clipboard_set_texture(clip_board(), t);
    g_object_unref(t);
    g_bytes_unref(b);
    }
int ux_gtk_test_clip_length(const char* mime)
    {
    GBytes* b = clip_read_mime(mime);
    int n = b ? (int)g_bytes_get_size(b) : -1;
    if (b)
        g_bytes_unref(b);
    return n;
    }
/* A clipboard of the app's own (UXPasteboard.setGeneral with a private board): while g_priv_on, a field's
 * GtkText and a text view's GtkTextView cut, copy and paste through g_priv_text -- their copy-clipboard,
 * cut-clipboard and paste-clipboard signals, which their keys, their context menus' clipboard actions and
 * the Edit menu's roles all emit -- and the display's clipboard is left alone.  A password is never
 * copied, and a read-only widget is not changed. */
static int g_priv_on = 0;
static char* g_priv_text = NULL;
static int g_priv_count = 0;
static void priv_keep(const char* s)
    {
    free(g_priv_text);
    g_priv_text = s ? strdup(s) : NULL;
    g_priv_count++;
    }
static void priv_text_copy(GtkText* t, gpointer cut)
    {
    if (!g_priv_on)
        return;
    g_signal_stop_emission_by_name(t, cut ? "cut-clipboard" : "copy-clipboard");
    if (!gtk_text_get_visibility(t))
        return;
    GtkEditable* e = GTK_EDITABLE(t);
    int a, b;
    if (!gtk_editable_get_selection_bounds(e, &a, &b))
        return;
    char* s = gtk_editable_get_chars(e, a, b);
    priv_keep(s);
    g_free(s);
    if (cut && gtk_editable_get_editable(e))
        gtk_editable_delete_selection(e);
    }
static void priv_text_paste(GtkText* t, gpointer d)
    {
    if (!g_priv_on)
        return;
    g_signal_stop_emission_by_name(t, "paste-clipboard");
    GtkEditable* e = GTK_EDITABLE(t);
    if (!g_priv_text || !gtk_editable_get_editable(e))
        return;
    gtk_editable_delete_selection(e);
    int pos = gtk_editable_get_position(e);
    gtk_editable_insert_text(e, g_priv_text, -1, &pos);
    gtk_editable_set_position(e, pos);
    }
static void priv_tv_copy(GtkTextView* tv, gpointer cut)
    {
    if (!g_priv_on)
        return;
    g_signal_stop_emission_by_name(tv, cut ? "cut-clipboard" : "copy-clipboard");
    GtkTextBuffer* b = gtk_text_view_get_buffer(tv);
    GtkTextIter s, e;
    if (!gtk_text_buffer_get_selection_bounds(b, &s, &e))
        return;
    char* t = gtk_text_buffer_get_text(b, &s, &e, FALSE);
    priv_keep(t);
    g_free(t);
    if (cut)
        gtk_text_buffer_delete_selection(b, TRUE, gtk_text_view_get_editable(tv));
    }
static void priv_tv_paste(GtkTextView* tv, gpointer d)
    {
    if (!g_priv_on)
        return;
    g_signal_stop_emission_by_name(tv, "paste-clipboard");
    GtkTextBuffer* b = gtk_text_view_get_buffer(tv);
    if (!g_priv_text || !gtk_text_view_get_editable(tv))
        return;
    gtk_text_buffer_begin_user_action(b);
    gtk_text_buffer_delete_selection(b, TRUE, TRUE);
    gtk_text_buffer_insert_interactive_at_cursor(b, g_priv_text, -1, TRUE);
    gtk_text_buffer_end_user_action(b);
    gtk_text_view_scroll_mark_onscreen(tv, gtk_text_buffer_get_insert(b));
    }
/* the handlers on a field's GtkText (the entry's delegate) or a text view */
static void priv_hook(GtkWidget* w)
    {
    if (GTK_IS_TEXT_VIEW(w))
        {
        g_signal_connect(w, "copy-clipboard", G_CALLBACK(priv_tv_copy), GINT_TO_POINTER(0));
        g_signal_connect(w, "cut-clipboard", G_CALLBACK(priv_tv_copy), GINT_TO_POINTER(1));
        g_signal_connect(w, "paste-clipboard", G_CALLBACK(priv_tv_paste), NULL);
        return;
        }
    GtkEditable* d = GTK_IS_EDITABLE(w) ? gtk_editable_get_delegate(GTK_EDITABLE(w)) : NULL;
    GtkWidget* t = d && GTK_IS_TEXT(d) ? GTK_WIDGET(d) : GTK_IS_TEXT(w) ? w : NULL;
    if (!t)
        return;
    g_signal_connect(t, "copy-clipboard", G_CALLBACK(priv_text_copy), GINT_TO_POINTER(0));
    g_signal_connect(t, "cut-clipboard", G_CALLBACK(priv_text_copy), GINT_TO_POINTER(1));
    g_signal_connect(t, "paste-clipboard", G_CALLBACK(priv_text_paste), NULL);
    }
int ux_gtk_clip_private(int on)
    {
    g_priv_on = on ? 1 : 0;
    priv_keep(NULL);
    return 1;
    }
void ux_gtk_clip_private_set(const char* s)
    {
    priv_keep(s ? s : "");
    }
const char* ux_gtk_clip_private_text(void)
    {
    return g_priv_text;
    }
int ux_gtk_clip_private_count(void)
    {
    return g_priv_count;
    }
/* ---- the appearance (UXApplication.isDarkAppearance) ----------------------------------------------
 * Dark where any of the desktop's signs says so: GTK_THEME naming a dark variant, GtkSettings'
 * gtk-application-prefer-dark-theme, a theme whose name says dark (Adwaita-dark), or GNOME's
 * org.gnome.desktop.interface color-scheme 'prefer-dark' (read only where that schema is installed:
 * g_settings_new aborts on a missing one).  Each is watched, and a change tells the neutral layer. */
static void (*g_appearance_fn)(void) = NULL;
static GSettings* g_iface = NULL;
static int g_iface_tried = 0;
static int has_dark(const char* s)
    {
    if (!s)
        return 0;
    for (const char* p = s; *p; p++)
        if ((p[0] | 32) == 'd' && (p[1] | 32) == 'a' && (p[2] | 32) == 'r' && (p[3] | 32) == 'k')
            return 1;
    return 0;
    }
static GSettings* gnome_iface(void)
    {
    if (!g_iface_tried)
        {
        g_iface_tried = 1;
        GSettingsSchemaSource* src = g_settings_schema_source_get_default();
        GSettingsSchema* sc = src ? g_settings_schema_source_lookup(src, "org.gnome.desktop.interface", TRUE) : NULL;
        if (sc)
            {
            if (g_settings_schema_has_key(sc, "color-scheme"))
                g_iface = g_settings_new("org.gnome.desktop.interface");
            g_settings_schema_unref(sc);
            }
        }
    return g_iface;
    }
int ux_gtk_appearance_is_dark(void)
    {
    if (has_dark(getenv("GTK_THEME")))
        return 1;
    GtkSettings* st = gtk_settings_get_default();
    if (st)
        {
        gboolean prefer = FALSE;
        char* name = NULL;
        g_object_get(st, "gtk-application-prefer-dark-theme", &prefer, "gtk-theme-name", &name, NULL);
        int dark = prefer || has_dark(name);
        g_free(name);
        if (dark)
            return 1;
        }
    GSettings* g = gnome_iface();
    if (g)
        {
        char* cs = g_settings_get_string(g, "color-scheme");
        int dark = cs && strcmp(cs, "prefer-dark") == 0;
        g_free(cs);
        if (dark)
            return 1;
        }
    return 0;
    }
static void appearance_notify(GObject* o, GParamSpec* p, gpointer d)
    {
    if (g_appearance_fn)
        g_appearance_fn();
    }
static void appearance_changed(GSettings* s, const char* key, gpointer d)
    {
    if (g_appearance_fn)
        g_appearance_fn();
    }
/* Reduce motion (UXAccessibility.prefersReducedMotion): GtkSettings' gtk-enable-animations off, which
   GNOME's "Reduce animation" and the desktops' own switches set; its notify tells the neutral layer. */
static void (*g_motion_fn)(void) = NULL;
static void motion_notify(GObject* o, GParamSpec* p, gpointer d)
    {
    if (g_motion_fn)
        g_motion_fn();
    }
int ux_gtk_reduced_motion(void)
    {
    GtkSettings* st = gtk_settings_get_default();
    if (!st)
        return 0;
    gboolean on = TRUE;
    g_object_get(st, "gtk-enable-animations", &on, NULL);
    return on ? 0 : 1;
    }
void ux_gtk_motion_watch(void* fn)
    {
    static int watching = 0;
    g_motion_fn = (void (*)(void))fn;
    if (watching)
        return;
    GtkSettings* st = gtk_settings_get_default();
    if (st)
        {
        watching = 1;
        g_signal_connect(st, "notify::gtk-enable-animations", G_CALLBACK(motion_notify), NULL);
        }
    }
/* For tests: GtkSettings' gtk-enable-animations for this process, as a desktop switch would set it. */
void ux_gtk_test_set_animations(int on)
    {
    GtkSettings* st = gtk_settings_get_default();
    if (st)
        g_object_set(st, "gtk-enable-animations", on ? TRUE : FALSE, NULL);
    }
void ux_gtk_appearance_watch(void* fn)
    {
    static int watching = 0;
    g_appearance_fn = (void (*)(void))fn;
    if (watching)
        return;
    watching = 1;
    GtkSettings* st = gtk_settings_get_default();
    if (st)
        {
        g_signal_connect(st, "notify::gtk-application-prefer-dark-theme", G_CALLBACK(appearance_notify), NULL);
        g_signal_connect(st, "notify::gtk-theme-name", G_CALLBACK(appearance_notify), NULL);
        }
    GSettings* g = gnome_iface();
    if (g)
        g_signal_connect(g, "changed::color-scheme", G_CALLBACK(appearance_changed), NULL);
    }
/* The app's own appearance (UXApplication.setAppearance): GtkSettings' prefer-dark for this process
   (0 back to the desktop's own). */
void ux_gtk_set_app_appearance(int mode)
    {
    GtkSettings* st = gtk_settings_get_default();
    if (!st)
        return;
    if (mode == 0)
        gtk_settings_reset_property(st, "gtk-application-prefer-dark-theme");
    else
        g_object_set(st, "gtk-application-prefer-dark-theme", mode == 2 ? TRUE : FALSE, NULL);
    }
/* For tests: GtkSettings' prefer-dark, as a desktop sets it (this process's settings only). */
void ux_gtk_test_set_prefer_dark(int on)
    {
    g_object_set(gtk_settings_get_default(), "gtk-application-prefer-dark-theme", on ? TRUE : FALSE, NULL);
    }
int ux_gtk_boot(int* w, int* h)
    {
    if (!gtk_init_check())
        return 0;
    GdkDisplay* d = gdk_display_get_default();
    /* The toolkit's frames are the truth: the theme's min-height floors
     * (~34px on Adwaita) silently overrule size requests, so a 28px-row UI
     * overflows.  Drop the floors app-wide — the GTK twin of the Android
     * driver's setMinHeight(0); a control still takes its full REQUESTED
     * frame, it just stops exceeding it.  The text is 13px, as on the other
     * backends (GTK's default, "Sans 10", is 13.3px). */
    GtkCssProvider* prov = gtk_css_provider_new();
    gtk_css_provider_load_from_string(prov,
                                      "window { font-size: 13px; }\n" /* the control font every backend uses */
                                      "button, entry, spinbutton, dropdown, dropdown button { min-height: 0; min-width: 0; }\n"
                                      "button { padding: 1px 8px; }\n"
                                      "entry { padding: 1px 6px; }\n"
                                      "spinbutton entry, spinbutton button { min-height: 0; padding: 0 4px; }\n"
                                      /* a check box, radio and slider fit a 20px row, centred in it */
                                      "checkbutton { padding: 0 2px; min-height: 0; }\n"
                                      "scale { padding: 0 10px; min-height: 0; }\n"
                                      /* a progress bar is as wide as its frame (Adwaita asks 150px) */
                                      "progressbar, progressbar > trough { min-width: 0; }\n"
                                      ".ux-stepper button { padding: 0 4px; min-width: 0; }\n"
                                      /* a label's text starts 3 px in, as on AppKit, Win32 and the web */
                                      "label.ux-label { padding-left: 2px; }\n");
    gtk_style_context_add_provider_for_display(d, GTK_STYLE_PROVIDER(prov),
                                               GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
    g_object_unref(prov);
    GListModel* mons = gdk_display_get_monitors(d);
    GdkMonitor* m = g_list_model_get_n_items(mons) ? g_list_model_get_item(mons, 0) : NULL;
    if (m)
        {
        GdkRectangle r;
        gdk_monitor_get_geometry(m, &r);
        *w = r.width;
        *h = r.height;
        g_object_unref(m);
        }
    else
        {
        *w = 1280;
        *h = 800;
        }
    return 1;
    }
/* a real filled disc (the app-drawn radio's ring and dot) */
void ux_gtk_circle(int cx, int cy, int r, int cr, int cg, int cb)
    {
    if (!gCr)
        return;
    cairo_set_source_rgb(gCr, cr / 255.0, cg / 255.0, cb / 255.0);
    cairo_arc(gCr, cx, cy, r, 0, 6.283185307);
    cairo_fill(gCr);
    }

/* subtree clipping for the draw walk (the scroll viewport) */
void ux_gtk_clip(int x, int y, int w, int h)
    {
    if (!gCr)
        return;
    cairo_save(gCr);
    cairo_rectangle(gCr, x, y, w, h);
    cairo_clip(gCr);
    }
void ux_gtk_clip_round(int x, int y, int w, int h, int r)
    {
    if (!gCr)
        return;
    cairo_save(gCr);
    double rr = r * 2 > w ? w / 2.0 : r * 2 > h ? h / 2.0 : r;
    if (w <= 0 || h <= 0)
        {
        cairo_rectangle(gCr, 0, 0, 0, 0);
        cairo_clip(gCr);
        return;
        }
    if (rr <= 0)
        cairo_rectangle(gCr, x, y, w, h);
    else
        {
        cairo_new_sub_path(gCr);
        cairo_arc(gCr, x + w - rr, y + rr, rr, -1.5707963268, 0);
        cairo_arc(gCr, x + w - rr, y + h - rr, rr, 0, 1.5707963268);
        cairo_arc(gCr, x + rr, y + h - rr, rr, 1.5707963268, 3.1415926536);
        cairo_arc(gCr, x + rr, y + rr, rr, 3.1415926536, 4.7123889804);
        cairo_close_path(gCr);
        }
    cairo_clip(gCr);
    }
void ux_gtk_clip_end(void)
    {
    if (gCr)
        cairo_restore(gCr);
    }

void ux_gtk_pump(void)
    {
    while (g_main_context_pending(NULL))
        g_main_context_iteration(NULL, FALSE);
    }
/* The desktop loop's blocking heart: sleep until ONE source dispatches —
 * input, a redraw, a timer.  Signals (button fires) run inline here, so by
 * the time this returns the neutral state has already advanced; the caller
 * just re-checks isRunning.  This is what makes run()'s loop idle at 0%%. */
void ux_gtk_wait_event(void)
    {
    g_main_context_iteration(NULL, TRUE);
    }
static gboolean ux_gtk_turn_timer(gpointer data)
    {
    (void)data;
    return G_SOURCE_REMOVE;
    }
/* The same wait, given a deadline.  With a frame clock the loop must come back
 * even when nothing is pending, so a one-shot timeout source is attached for
 * the deadline and the blocking wait runs as usual: it returns early when real
 * input arrives, and on the deadline when it does not.  A timeout of 0 or less
 * keeps the plain blocking wait above, so a client without a clock is
 * unchanged. */
void ux_gtk_wait_event_ms(int ms)
    {
    GMainContext* ctx = g_main_context_default();
    if (ms <= 0)
        {
        g_main_context_iteration(ctx, TRUE);
        return;
        }
    g_main_context_iteration(ctx, FALSE); // drain whatever is already ready
    if (g_main_context_pending(ctx))
        {
        return;
        }
    GSource* timer = g_timeout_source_new((guint)ms);
    g_source_set_callback(timer, ux_gtk_turn_timer, NULL, NULL);
    g_source_attach(timer, ctx);
    g_source_unref(timer); // the context holds its own reference until it fires
    g_main_context_iteration(ctx, TRUE);
    }

/* ── windows ─────────────────────────────────────────────────────────────── */
/* Surface coordinates to drawing-area ones.  A GdkEvent reports where the
 * pointer is on the SURFACE, and the toolkit's hit-test works in the content
 * view's own space; on a window with a header bar those differ by the header's
 * height, and skipping this puts every click a few tens of pixels too high. */
static void gtk_to_area(int handle, double* x, double* y)
    {
    if (!gWin[handle] || !gArea[handle])
        return;
    graphene_point_t sp = GRAPHENE_POINT_INIT((float)*x, (float)*y), lp;
    if (gtk_widget_compute_point(GTK_WIDGET(gWin[handle]), gArea[handle], &sp, &lp))
        {
        *x = lp.x;
        *y = lp.y;
        }
    }

/* What a pointer event MEANS to the toolkit, decided once for real events and for a test's injected
 * ones alike.  what: 1 press, 2 release, 3 motion, 4 scroll (px = the DOM's deltaY, positive down). */
void ux_gtk_input(int handle, int what, int button, double x, double y, int px)
    {
    if (what == 4)
        {
        if ((px != 0 || gWheelDX != 0) && gMouse)
            gMouse(11, (int)x, (int)y, handle, px); /* 11 == UXEventWheel */
        return;
        }
    if (what == 1)
        {
        /* Any button's press may be followed as a drag (trackMouse); the secondary one is also
         * how a view opens its context menu, and the middle one is its own kind. */
        gPtrX = x;
        gPtrY = y;
        gBtnDown = 1;
        gPrimaryDown = button != 3 && button != 2;
        gPtrMoved = 0;
        if (gMouse)
            gMouse(button == 3 ? 16 : button == 2 ? 18 : 1, (int)x, (int)y, handle, 0); /* right, other, down */
        return;
        }
    if (what == 3)
        {
        if ((int)x != (int)gPtrX || (int)y != (int)gPtrY)
            {
            gPtrX = x;
            gPtrY = y;
            gPtrMoved = 1;
            /* With the primary up and no drag being followed, a move is a HOVER, delivered to the
             * view under the pointer; otherwise it belongs to the drag (ux_gtk_drag_next). */
            if (!gPrimaryDown && !gFollowing && gMouse)
                gMouse(15, (int)x, (int)y, handle, 0); /* 15 == UXEventMouseMoved */
            }
        return;
        }
    gBtnDown = 0; /* the button came up */
    gPrimaryDown = 0;
    }

/* For tests: a scroll with a horizontal part, and a pinch's step, as event_cb hands them on. */
void ux_gtk_test_wheel(int handle, double x, double y, int px, int dxpx)
    {
    gWheelDX = dxpx;
    ux_gtk_input(handle, 4, 0, x, y, px);
    }
void ux_gtk_test_pinch(int handle, double x, double y, int milli)
    {
    if (gMouse)
        gMouse(19, (int)x, (int)y, handle, milli);
    }

static gboolean event_cb(GtkEventControllerLegacy* c, GdkEvent* ev, gpointer ud)
    {
    int handle = GPOINTER_TO_INT(ud);
    GdkEventType t = gdk_event_get_event_type(ev);
    double x = 0, y = 0;
    if (t != GDK_BUTTON_PRESS && t != GDK_MOTION_NOTIFY && t != GDK_BUTTON_RELEASE && t != GDK_SCROLL &&
        t != GDK_TOUCHPAD_PINCH)
        return FALSE;
    gdk_event_get_position(ev, &x, &y);
    gMods = mods_of(gdk_event_get_modifier_state(ev));
    double wx = x, wy = y;
    gtk_to_area(handle, &x, &y);
    if (t == GDK_BUTTON_PRESS || t == GDK_BUTTON_RELEASE || t == GDK_MOTION_NOTIFY)
        {
        /* over a native scroll container: its scrollbar and native controls handle their own */
        int on = scroll_doc_point(handle, wx, wy, &x, &y);
        if (on < 0 && t == GDK_BUTTON_PRESS)
            return FALSE; /* the container's scrollbar or a native control: theirs alone */
        }
    if (y < 0 && t != GDK_MOTION_NOTIFY)
        return FALSE; /* on the menu bar above the content: the bar's, not the toolkit's */
    if (t == GDK_TOUCHPAD_PINCH)
        {
        /* the change since the last update, in thousandths, as UXEventMagnify has it */
        GdkTouchpadGesturePhase ph = gdk_touchpad_event_get_gesture_phase(ev);
        double sc = gdk_touchpad_event_get_pinch_scale(ev);
        if (ph == GDK_TOUCHPAD_GESTURE_PHASE_BEGIN)
            gPinchLast = 1.0;
        else if (ph == GDK_TOUCHPAD_GESTURE_PHASE_UPDATE && gPinchLast > 0 && sc > 0)
            {
            int milli = (int)((sc / gPinchLast - 1.0) * 1000.0);
            gPinchLast = sc;
            if (milli != 0 && gMouse)
                gMouse(19, (int)x, (int)y, handle, milli); /* 19 == UXEventMagnify */
            }
        return FALSE;
        }
    if (t == GDK_SCROLL)
        {
        /* A wheel reports whole clicks (100 px each, as WebKit counts a line), a touchpad its own
         * surface pixels; GTK's sense is the DOM's, positive down. */
        double dx = 0, dy = 0;
        GdkScrollDirection d = gdk_scroll_event_get_direction(ev);
        if (d == GDK_SCROLL_UP)
            dy = -1;
        else if (d == GDK_SCROLL_DOWN)
            dy = 1;
        else if (d == GDK_SCROLL_LEFT)
            dx = -1;
        else if (d == GDK_SCROLL_RIGHT)
            dx = 1;
        else if (d == GDK_SCROLL_SMOOTH)
            gdk_scroll_event_get_deltas(ev, &dx, &dy);
        int surf = gdk_scroll_event_get_unit(ev) == GDK_SCROLL_UNIT_SURFACE;
        int px = surf ? (int)dy : (int)(dy * 100.0);
        gWheelDX = surf ? (int)dx : (int)(dx * 100.0);
        ux_gtk_input(handle, 4, 0, x, y, px);
        return FALSE;
        }
    int button = (t == GDK_MOTION_NOTIFY) ? 0 : (int)gdk_button_event_get_button(ev);
    ux_gtk_input(handle, t == GDK_BUTTON_PRESS ? 1 : t == GDK_MOTION_NOTIFY ? 3 : 2, button, x, y, 0);
    return FALSE; /* native widgets still get theirs */
    }

/* A key as the toolkit has it on every backend: GEM's (scancode << 8) | ascii, the keys with no
 * character as GEM's scan codes (UX_KEY_* in UXEvent.xc). */
static int key_code(guint kv)
    {
    switch (kv)
        {
        case GDK_KEY_Up: return 0x4800;
        case GDK_KEY_Down: return 0x5000;
        case GDK_KEY_Left: return 0x4B00;
        case GDK_KEY_Right: return 0x4D00;
        case GDK_KEY_Home: return 0x4700;
        case GDK_KEY_End: return 0x4F00;
        case GDK_KEY_Page_Up: return 0x4900;
        case GDK_KEY_Page_Down: return 0x5100;
        case GDK_KEY_F10: return 0x4400;  /* Shift-F10 opens a context menu */
        case GDK_KEY_Menu: return 0x5D00; /* the context-menu key */
        case GDK_KEY_Delete: return 0x537F;
        case GDK_KEY_BackSpace: return 0x0E08;
        case GDK_KEY_Escape: return 0x011B;
        /* Tab and Return stay GTK's: its own focus chain and default widget handle them, and the
         * toolkit acting on them too would move the focus twice (while a drawn view has the keyboard
         * they are the toolkit's: drawn_tab_cb) */
        case GDK_KEY_Return: case GDK_KEY_KP_Enter: case GDK_KEY_Tab: case GDK_KEY_ISO_Left_Tab: return 0;
        default: break;
        }
    guint32 c = gdk_keyval_to_unicode(kv);
    return c > 0 && c < 256 ? (int)c : 0;
    }
static gboolean key_pressed_cb(GtkEventControllerKey* k, guint kv, guint code, GdkModifierType m, gpointer ud)
    {
    gMods = mods_of(m);
    int c = key_code(kv);
    if (c && gMouse)
        gMouse(4, 0, 0, GPOINTER_TO_INT(ud), c); /* 4 == UXEventKeyDown */
    return FALSE;
    }
/* Tab and Return while a view the toolkit draws has the keyboard (ux_gtk_focus_drawn, no native widget
 * focused since): the toolkit's, before the window's own focus chain sees them (a part in a document
 * may take Tab, Control-Tab leaves it; Return enters a selected part) */
static unsigned char gDrawnFocus[UXGTK_MAXW];
static gboolean drawn_tab_cb(GtkEventControllerKey* k, guint kv, guint code, GdkModifierType m, gpointer ud)
    {
    (void)k;
    (void)code;
    int h = GPOINTER_TO_INT(ud);
    if (h < 0 || h >= UXGTK_MAXW || !gWin[h] || !gDrawnFocus[h])
        return FALSE;
    if (gtk_root_get_focus(GTK_ROOT(gWin[h])))
        {
        gDrawnFocus[h] = 0; /* a native widget has it again */
        return FALSE;
        }
    int c = kv == GDK_KEY_Tab || kv == GDK_KEY_ISO_Left_Tab || kv == GDK_KEY_KP_Tab ? 0x09
          : kv == GDK_KEY_Return || kv == GDK_KEY_KP_Enter ? 0x0D : 0;
    if (!c)
        return FALSE;
    gMods = mods_of(m);
    if (gMouse)
        gMouse(4, 0, 0, h, c); /* 4 == UXEventKeyDown */
    return TRUE;
    }
static void key_released_cb(GtkEventControllerKey* k, guint kv, guint code, GdkModifierType m, gpointer ud)
    {
    gMods = mods_of(m);
    int c = key_code(kv);
    if (c && gMouse)
        gMouse(17, 0, 0, GPOINTER_TO_INT(ud), c); /* 17 == UXEventKeyUp */
    }

/* One modal step of a toolkit-drawn drag: block until the pointer moves or the
 * button comes up.  BLOCKING, not polling -- a spin loop here would burn a core
 * for as long as the user holds the mouse down.  The release is itself an
 * event, so the wait always ends. */
int ux_gtk_drag_next(int* x, int* y);
/* Test: a click's release waiting to be delivered (ux_gtk_test_click_at).  A press a view follows as a
 * drag (trackMouse) loops here until the button comes up; a real release reaches that loop from GTK,
 * so the test's is handed to it the same way, from inside the loop. */
static int gTestRelease, gTestRelHandle;
static double gTestRelX, gTestRelY;
void ux_gtk_input(int handle, int what, int button, double x, double y, int px);
static void test_release_now(void)
    {
    if (gTestRelease)
        {
        gTestRelease = 0;
        ux_gtk_input(gTestRelHandle, 2, 1, gTestRelX, gTestRelY, 0);
        }
    }
static int gDragTimedOut;
static gboolean drag_timeout_cb(gpointer ud)
    {
    gDragTimedOut = 1;
    return G_SOURCE_REMOVE;
    }
/* ux_gtk_drag_next that gives up after ms with the button still held (2, x/y untouched). */
int ux_gtk_drag_next_within(int* x, int* y, int ms)
    {
    test_release_now();
    if (!gBtnDown)
        return 0;
    gDragTimedOut = 0;
    guint t = g_timeout_add((guint)(ms > 0 ? ms : 1), drag_timeout_cb, NULL);
    gFollowing = 1;
    while (gBtnDown && !gPtrMoved && !gDragTimedOut)
        g_main_context_iteration(NULL, TRUE);
    gFollowing = 0;
    if (!gDragTimedOut)
        g_source_remove(t);
    if (gBtnDown && !gPtrMoved)
        return 2;
    return ux_gtk_drag_next(x, y); /* moved or released: consumed as a plain step */
    }
int ux_gtk_drag_next(int* x, int* y)
    {
    test_release_now();
    if (!gBtnDown)
        return 0;
    /* Wait for a move that has not been reported yet -- then CONSUME the flag,
     * rather than clearing it before the wait.  Clearing first throws away any
     * motion that arrived while the caller was busy redrawing, so a drag falls
     * progressively further behind a fast pointer, and a caller that posts a
     * move and then steps blocks forever waiting for a second one. */
    gFollowing = 1;
    while (gBtnDown && !gPtrMoved)
        g_main_context_iteration(NULL, TRUE);
    gFollowing = 0;
    gPtrMoved = 0;
    if (!gBtnDown)
        return 0;
    if (x)
        *x = (int)gPtrX;
    if (y)
        *y = (int)gPtrY;
    return 1;
    }

/* The app's window under the pointer (a drag crossing from one of its windows
 * to another), with the point in its content.  GDK answers for the app's own
 * surfaces on X11 and Wayland alike; 0 over anything else. */
int ux_gtk_pointer_window(int* x, int* y)
    {
    GdkDisplay* d = gdk_display_get_default();
    GdkSeat* seat = d ? gdk_display_get_default_seat(d) : NULL;
    GdkDevice* ptr = seat ? gdk_seat_get_pointer(seat) : NULL;
    if (!ptr)
        return 0;
    double sx = 0, sy = 0;
    GdkSurface* s = gdk_device_get_surface_at_position(ptr, &sx, &sy);
    if (!s)
        return 0;
    for (int i = 1; i < UXGTK_MAXW; i++)
        {
        if (!gWin[i] || gtk_native_get_surface(GTK_NATIVE(gWin[i])) != s)
            continue;
        gtk_to_area(i, &sx, &sy);
        if (x)
            *x = (int)sx;
        if (y)
            *y = (int)sy;
        return i;
        }
    return 0;
    }

/* Test seam: a headless gate has no pointer, so it drives these directly and
 * asserts the toolkit reacted.  Same entry points the real events use. */
void ux_gtk_post_press(int handle, int x, int y)
    {
    gPtrX = x;
    gPtrY = y;
    gBtnDown = 1;
    gPtrMoved = 0;
    if (gMouse)
        gMouse(1, x, y, handle, 0);
    }
void ux_gtk_post_motion(int x, int y)
    {
    gPtrX = x;
    gPtrY = y;
    gPtrMoved = 1;
    }
void ux_gtk_post_release(void)
    {
    gBtnDown = 0;
    }

/* ── the input shield (UXKindShield) ─────────────────────────────────────────
 * A bare GtkWidget covering a region, placed LAST in the GtkFixed so it is what
 * the pointer lands on, above the native controls.
 *
 * It deliberately installs no controller of its own.  The window's legacy
 * controller is in the bubble phase, so an event that reaches an unhandled
 * widget travels up to it and is dispatched with the right coordinates -- the
 * shield only has to exist, be targetable, and be on top.  Adding a gesture
 * here would claim the sequence and stop that bubble.
 *
 * A drawing area with no draw function paints nothing, so the controls beneath
 * still show: as on every backend, what is intercepted is the INPUT, not the
 * rendering. */
static GtkWidget* gShieldW[UXGTK_MAXW];
void ux_gtk_make_shield(int handle, int x, int y, int w, int h, int hidden)
    {
    if (!gFix[handle])
        return;
    if (!gShieldW[handle])
        {
        gShieldW[handle] = gtk_drawing_area_new();
        gtk_fixed_put(gFix[handle], gShieldW[handle], x, y);
        }
    else
        {
        gtk_fixed_move(gFix[handle], gShieldW[handle], x, y);
        }
    gtk_widget_set_size_request(gShieldW[handle], w, h);
    gtk_widget_set_visible(gShieldW[handle], hidden ? FALSE : TRUE);
    }
/* Controls realized after the shield are inserted after it and would take the
 * clicks back, so it is re-raised at the end of every realize pass. */
void ux_gtk_raise_shield(int handle)
    {
    GtkWidget* s = gShieldW[handle];
    if (!s || !gFix[handle])
        return;
    GtkWidget* last = gtk_widget_get_last_child(GTK_WIDGET(gFix[handle]));
    if (last && last != s)
        gtk_widget_insert_after(s, GTK_WIDGET(gFix[handle]), last);
    }
/* The switch's ACTUAL state, read back off the widget.  A gate that only checks
 * the toolkit's own field cannot tell "we set the flag" from "the control
 * changed" -- which is precisely the bug this exists to catch: GTK's realize
 * pass pushed frame, hidden and enabled but not the toggle, so a check box
 * changed after its first realize stayed visually stale.  -1 = no such control. */
/* Text alignment on a label or entry: 0 left, 1 centre, 2 right (UX_ALIGN_*).
 * A column of "Name:" / "Size:" labels only lines its colons up when the text is
 * right aligned in boxes whose right edges agree. */
/* A label's wrapping and text style (UXLabel.setWraps / setTextStyle, UX_TEXT_*: 0 body, 1 title, 2
 * headline, 3 caption): word-wrapped to its width, or one line ending in "..."; the style as Pango
 * attributes relative to the theme's font (title 1.6x, headline bold, caption 0.82x).  Set only on a
 * change: each set re-measures the label. */
static int gLabelStyleSet[UXGTK_MAXW][UXGTK_MAXN]; /* as last set, + 1; 0 = never */
/* A label's text selectable (UXLabel.setSelectable), a field read-only (UXTextField.setEditable). */
void ux_gtk_set_label_selectable(int handle, int node, int on)
    {
    GtkWidget* c = (handle >= 0 && handle < UXGTK_MAXW && node >= 0 && node < UXGTK_MAXN) ? gCtl[handle][node] : NULL;
    if (c && GTK_IS_LABEL(c) && (gtk_label_get_selectable(GTK_LABEL(c)) ? 1 : 0) != (on ? 1 : 0))
        gtk_label_set_selectable(GTK_LABEL(c), on ? TRUE : FALSE);
    }
void ux_gtk_set_field_editable(int handle, int node, int on)
    {
    GtkWidget* c = (handle >= 0 && handle < UXGTK_MAXW && node >= 0 && node < UXGTK_MAXN) ? gCtl[handle][node] : NULL;
    if (c && GTK_IS_EDITABLE(c) && (gtk_editable_get_editable(GTK_EDITABLE(c)) ? 1 : 0) != (on ? 1 : 0))
        gtk_editable_set_editable(GTK_EDITABLE(c), on ? TRUE : FALSE);
    }
/* A field's placeholder: the entry's own dimmed prompt, shown while its text is empty. */
void ux_gtk_set_field_placeholder(int handle, int node, const char* text)
    {
    GtkWidget* c = (handle >= 0 && handle < UXGTK_MAXW && node >= 0 && node < UXGTK_MAXN) ? gCtl[handle][node] : NULL;
    if (c && g_object_class_find_property(G_OBJECT_GET_CLASS(c), "placeholder-text"))
        g_object_set(G_OBJECT(c), "placeholder-text", text && text[0] ? text : NULL, NULL);
    }
/* For tests: 1 selectable (a label), 2 editable (a field); -1 for neither there. */
int ux_gtk_test_text_flags(int handle, int node)
    {
    GtkWidget* c = (handle >= 0 && handle < UXGTK_MAXW && node >= 0 && node < UXGTK_MAXN) ? gCtl[handle][node] : NULL;
    if (c && GTK_IS_LABEL(c))
        return gtk_label_get_selectable(GTK_LABEL(c)) ? 1 : 0;
    if (c && GTK_IS_EDITABLE(c))
        return 1 | (gtk_editable_get_editable(GTK_EDITABLE(c)) ? 2 : 0);
    return -1;
    }
void ux_gtk_set_label_style(int handle, int node, int wraps, int style)
    {
    GtkWidget* c = (handle >= 0 && handle < UXGTK_MAXW && node >= 0 && node < UXGTK_MAXN) ? gCtl[handle][node] : NULL;
    if (!c || !GTK_IS_LABEL(c))
        return;
    int want = ((wraps ? 1 : 0) << 4 | (style & 15)) + 1;
    if (gLabelStyleSet[handle][node] == want)
        return;
    gLabelStyleSet[handle][node] = want;
    GtkLabel* l = GTK_LABEL(c);
    gtk_label_set_wrap(l, wraps ? TRUE : FALSE);
    if (wraps)
        gtk_label_set_wrap_mode(l, PANGO_WRAP_WORD_CHAR);
    gtk_label_set_ellipsize(l, wraps ? PANGO_ELLIPSIZE_NONE : PANGO_ELLIPSIZE_END);
    PangoAttrList* attrs = pango_attr_list_new();
    if (style == 1)
        pango_attr_list_insert(attrs, pango_attr_scale_new(1.6));
    else if (style == 3)
        pango_attr_list_insert(attrs, pango_attr_scale_new(0.82));
    if (style == 2)
        pango_attr_list_insert(attrs, pango_attr_weight_new(PANGO_WEIGHT_BOLD));
    gtk_label_set_attributes(l, attrs);
    pango_attr_list_unref(attrs);
    }
/* Read back for a gate: whether it wraps, and its Pango scale x100 (100 = the theme's size). */
int ux_gtk_label_wraps(int handle, int node)
    {
    GtkWidget* c = (handle >= 0 && handle < UXGTK_MAXW && node >= 0 && node < UXGTK_MAXN) ? gCtl[handle][node] : NULL;
    return (c && GTK_IS_LABEL(c)) ? (gtk_label_get_wrap(GTK_LABEL(c)) ? 1 : 0) : -1;
    }
int ux_gtk_label_style(int handle, int node)
    {
    return (handle >= 0 && handle < UXGTK_MAXW && node >= 0 && node < UXGTK_MAXN) ? gLabelStyleSet[handle][node] - 1 : -1;
    }
void ux_gtk_set_align(int handle, int node, int a)
    {
    GtkWidget* c = (handle >= 0 && handle < UXGTK_MAXW && node >= 0 && node < UXGTK_MAXN)
                       ? gCtl[handle][node]
                       : NULL;
    if (!c)
        return;
    /* UX_ALIGN_*: 0 left, 1 right, 2 centre -- GEM's te_just numbering. */
    float x = a == 1 ? 1.0f : a == 2 ? 0.5f
                                     : 0.0f;
    if (GTK_IS_LABEL(c))
        gtk_label_set_xalign(GTK_LABEL(c), x);
    else if (GTK_IS_ENTRY(c))
        gtk_entry_set_alignment(GTK_ENTRY(c), x);
    }
/* Read it back, so a gate can tell "we set it" from "the text moved". */
int ux_gtk_get_align(int handle, int node)
    {
    GtkWidget* c = (handle >= 0 && handle < UXGTK_MAXW && node >= 0 && node < UXGTK_MAXN)
                       ? gCtl[handle][node]
                       : NULL;
    if (!c)
        return -1;
    float x = GTK_IS_LABEL(c)   ? gtk_label_get_xalign(GTK_LABEL(c))
              : GTK_IS_ENTRY(c) ? gtk_entry_get_alignment(GTK_ENTRY(c))
                                : -1.0f;
    if (x < 0.0f)
        return -1;
    return x > 0.75f ? 1 : x > 0.25f ? 2
                                     : 0;
    }
int ux_gtk_get_check(int handle, int node)
    {
    GtkWidget* c = (handle >= 0 && handle < UXGTK_MAXW && node >= 0 && node < UXGTK_MAXN)
                       ? gCtl[handle][node]
                       : NULL;
    if (!c || !GTK_IS_CHECK_BUTTON(c))
        return -1;
    return gtk_check_button_get_active(GTK_CHECK_BUTTON(c)) ? 1 : 0;
    }
int ux_gtk_has_shield(int handle)
    {
    return gShieldW[handle] != NULL;
    }
/* Is the shield the last child, i.e. the one the pointer reaches first?  A gate
 * can assert this; GTK4 removed synthetic event injection, so the press itself
 * cannot be posted through the real hit-test the way AppKit's can. */
int ux_gtk_shield_on_top(int handle)
    {
    if (!gShieldW[handle] || !gFix[handle])
        return 0;
    return gtk_widget_get_last_child(GTK_WIDGET(gFix[handle])) == gShieldW[handle];
    }

/* ── GL surface (UXKindGLView) ───────────────────────────────────────────────
 * A real GtkGLArea, placed BELOW the cairo drawing area: the map is the bottom
 * of the stack and a 2D view painted over it lands over it, which is the
 * client's two layers.  The SURFACE is made here, with the tree; the CONTEXT is
 * made only when the app asks, so a view that never asks costs nothing.
 *
 * GTK's GL model is its own and the difference is worth a line: drawing has to
 * happen with the area's FRAMEBUFFER bound, which gtk_gl_area_make_current
 * does, and the toolkit otherwise wants it done inside the "render" signal.
 * The seam's promise is that the context is current for the APP's turn, so
 * make_current is called when the context is made and again after each swap,
 * and the render signal returns TRUE without clearing -- so GTK presents the
 * app's frame instead of wiping it first.
 *
 * The entry points are resolved at run time (dlsym, with libGL/libEGL as the
 * fallback), never linked: the renderer reaches them through ux_gtk_gl_proc and
 * this shim needs only glViewport for itself.
 */
static GtkWidget* gGlA[UXGTK_MAXW][UXGTK_MAXN];
static void* gl_entry(const char* name);

/* THE CLAMP.  The area's framebuffer is GTK's, sized at the allocation times the scale factor, and
 * GTK offers no way to cap it -- but a maximised window at 150-200% scaling on an old integrated GPU,
 * or one across two monitors, can be larger than the GPU's limit.  So when the area is over the limit
 * the renderer gets OUR framebuffer instead, at the clamped size (one factor on both sides, keeping
 * the aspect), bound by make_current with the viewport set to it; and in the render signal, where GTK
 * has bound its own framebuffer, the frame is blitted across, stretched with linear filtering.  Under
 * the limit nothing changes.  ux_gtk_gl_test_max lowers the limit for a gate. */
typedef struct { unsigned fbo, rb; int w, h; unsigned areaFbo; int cornerRGB; } GlClamp;
static GlClamp gClamp[UXGTK_MAXW][UXGTK_MAXN];
static int gGlTestMax = 0;
void ux_gtk_gl_test_max(int px)
    {
    gGlTestMax = px;
    }
typedef void (*gl_genfn)(int, unsigned*);
typedef void (*gl_bindfn)(unsigned, unsigned);
typedef void (*gl_getintfn)(unsigned, int*);
static int gl_max_px(void)
    {
    gl_getintfn gi = (gl_getintfn)gl_entry("glGetIntegerv");
    int m = 0;
    if (gi)
        {
        int v[2] = {0, 0};
        gi(0x0D33, v); /* GL_MAX_TEXTURE_SIZE */
        m = v[0];
        v[0] = 0;
        gi(0x84E8, v); /* GL_MAX_RENDERBUFFER_SIZE */
        if (v[0] > 0 && (m <= 0 || v[0] < m))
            m = v[0];
        v[0] = v[1] = 0;
        gi(0x0D3A, v); /* GL_MAX_VIEWPORT_DIMS */
        if (v[0] > 0 && (m <= 0 || v[0] < m))
            m = v[0];
        if (v[1] > 0 && (m <= 0 || v[1] < m))
            m = v[1];
        }
    if (gGlTestMax > 0 && (m <= 0 || gGlTestMax < m))
        m = gGlTestMax;
    return m;
    }
static void gl_clamp_free(GlClamp* c)
    {
    gl_genfn delFb = (gl_genfn)gl_entry("glDeleteFramebuffers");
    gl_genfn delRb = (gl_genfn)gl_entry("glDeleteRenderbuffers");
    if (c->fbo && delFb)
        delFb(1, &c->fbo);
    if (c->rb && delRb)
        delRb(1, &c->rb);
    c->fbo = c->rb = 0;
    c->w = c->h = 0;
    }
/* With the context current: make sure the renderer's framebuffer is the right one for the area's
 * size now, and bind it.  The renderer always draws into OURS, at the area's size or clamped under the
 * GPU's limit, and the render signal blits it across: GTK's own framebuffer is a texture it swaps
 * between frames, so a frame drawn straight into it was lost the next time the window repainted
 * without the app drawing again (a 2-D view's redraw, a snapshot).  Ours keeps the last frame for every
 * repaint.  Returns 1 when ours is bound; 0 (GTK's own) only without framebuffer objects. */
static int gl_clamp_bind(int handle, int node, int pw, int ph)
    {
    GlClamp* c = &gClamp[handle][node];
    gl_bindfn bindFb = (gl_bindfn)gl_entry("glBindFramebuffer");
    int m = gl_max_px();
    if (!bindFb || pw <= 0 || ph <= 0)
        {
        if (c->fbo)
            {
            gl_clamp_free(c);
            bindFb(0x8D40, c->areaFbo); /* back to GTK's own, as when the area was never clamped */
            typedef void (*vpfn)(int, int, int, int);
            vpfn vp = (vpfn)gl_entry("glViewport");
            if (vp)
                vp(0, 0, pw, ph); /* the viewport follows the drawable */
            }
        return 0;
        }
    double k = (m > 0 && (pw > m || ph > m)) ? (double)m / (pw > ph ? pw : ph) : 1.0;
    int cw = (int)(pw * k), ch = (int)(ph * k);
    if (cw < 1)
        cw = 1;
    if (ch < 1)
        ch = 1;
    if (!c->fbo || c->w != cw || c->h != ch)
        {
        gl_clamp_free(c);
        gl_genfn genFb = (gl_genfn)gl_entry("glGenFramebuffers");
        gl_genfn genRb = (gl_genfn)gl_entry("glGenRenderbuffers");
        gl_bindfn bindRb = (gl_bindfn)gl_entry("glBindRenderbuffer");
        typedef void (*storefn)(unsigned, unsigned, int, int);
        typedef void (*attachfn)(unsigned, unsigned, unsigned, unsigned);
        storefn store = (storefn)gl_entry("glRenderbufferStorage");
        attachfn attach = (attachfn)gl_entry("glFramebufferRenderbuffer");
        if (!genFb || !genRb || !bindRb || !store || !attach)
            {
            bindFb(0x8D40, c->areaFbo);
            return 0;
            }
        genRb(1, &c->rb);
        bindRb(0x8D41, c->rb);             /* GL_RENDERBUFFER */
        store(0x8D41, 0x8058, cw, ch);     /* GL_RGBA8 */
        genFb(1, &c->fbo);
        bindFb(0x8D40, c->fbo);
        attach(0x8D40, 0x8CE0, 0x8D41, c->rb); /* COLOR_ATTACHMENT0 */
        c->w = cw;
        c->h = ch;
        typedef void (*vpfn)(int, int, int, int);
        vpfn vp = (vpfn)gl_entry("glViewport");
        if (vp)
            vp(0, 0, cw, ch); /* the viewport follows the drawable */
        }
    bindFb(0x8D40, c->fbo);
    return 1;
    }

static gboolean gl_render_cb(GtkGLArea* a, GdkGLContext* ctx, gpointer ud)
    {
    (void)ctx;
    int key = GPOINTER_TO_INT(ud);
    int handle = key >> 16, node = key & 0xFFFF; /* (handle << 16) | node: node < UXGTK_MAXN */
    GlClamp* c = UX_NODE_OK(handle, node) ? &gClamp[handle][node] : NULL;
    gl_getintfn gi = (gl_getintfn)gl_entry("glGetIntegerv");
    int bound = 0;
    if (gi)
        gi(0x8CA6, &bound); /* GL_DRAW_FRAMEBUFFER_BINDING: GTK's own, bound for this signal */
    if (c)
        c->areaFbo = (unsigned)bound;
    if (c && c->fbo)
        {
        /* The app's frame is in our framebuffer: copy it over the area's (stretched, if clamped). */
        gl_bindfn bindFb = (gl_bindfn)gl_entry("glBindFramebuffer");
        typedef void (*blitfn)(int, int, int, int, int, int, int, int, unsigned, unsigned);
        blitfn blit = (blitfn)gl_entry("glBlitFramebuffer");
        int s = gtk_widget_get_scale_factor(GTK_WIDGET(a));
        int aw = gtk_widget_get_width(GTK_WIDGET(a)) * (s < 1 ? 1 : s);
        int ah = gtk_widget_get_height(GTK_WIDGET(a)) * (s < 1 ? 1 : s);
        if (bindFb && blit)
            {
            bindFb(0x8CA8, c->fbo);            /* READ */
            bindFb(0x8CA9, (unsigned)bound);   /* DRAW */
            blit(0, 0, c->w, c->h, 0, 0, aw, ah, 0x4000, 0x2601); /* COLOR, LINEAR */
            bindFb(0x8D40, (unsigned)bound);
            typedef void (*rpfn)(int, int, int, int, unsigned, unsigned, void*);
            rpfn rp = (rpfn)gl_entry("glReadPixels");
            unsigned char px[4] = {0, 0, 0, 0};
            if (rp)
                rp(aw - 2, ah - 2, 1, 1, 0x1908, 0x1401, px); /* the far corner, for a gate */
            c->cornerRGB = (px[0] << 16) | (px[1] << 8) | px[2];
            }
        }
    return TRUE; /* the app's frame is already in the FBO: no default clear */
    }
static void gl_pixel_size(int handle, int node, int* pw, int* ph);
int ux_gtk_gl_make_current(int handle, int node);
/* The drawable the renderer draws into, in pixels: our framebuffer's size (clamped under the GPU's
 * limit), or the area's when it has none yet.  1 when the area exists.
 *
 * A renderer asks this at the start of every frame, so it is where the area's context is made
 * current again, with our framebuffer bound: GTK's own renderer makes its context current when it
 * paints the window, and a frame drawn in a later turn (a timer, an app's change between events)
 * would otherwise go into GTK's context and never reach the area. */
int ux_gtk_gl_drawable(int handle, int node, int* pw, int* ph)
    {
    if (handle < 0 || handle >= UXGTK_MAXW || node < 0 || node >= UXGTK_MAXN || !gGlA[handle][node])
        return 0;
    ux_gtk_gl_make_current(handle, node);
    GlClamp* c = &gClamp[handle][node];
    if (c->fbo)
        {
        *pw = c->w;
        *ph = c->h;
        }
    else
        gl_pixel_size(handle, node, pw, ph);
    return *pw > 0 && *ph > 0 ? 1 : 0;
    }
/* The last frame, read out of our framebuffer (which keeps it), top row first, as 0xAARRGGBB. */
int ux_gtk_gl_read(int handle, int node, unsigned* out, int pw, int ph)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    if (!ux_gtk_gl_make_current(handle, node))
        return 0;
    GlClamp* c = &gClamp[handle][node];
    if (!c->fbo || c->w != pw || c->h != ph)
        return 0;
    gl_bindfn bindFb = (gl_bindfn)gl_entry("glBindFramebuffer");
    typedef void (*rpfn)(int, int, int, int, unsigned, unsigned, void*);
    rpfn rp = (rpfn)gl_entry("glReadPixels");
    if (!bindFb || !rp)
        return 0;
    unsigned char* buf = (unsigned char*)malloc((size_t)pw * ph * 4);
    if (!buf)
        return 0;
    bindFb(0x8CA8, c->fbo);                       /* READ */
    rp(0, 0, pw, ph, 0x1908, 0x1401, buf);        /* RGBA, UNSIGNED_BYTE, bottom row first */
    bindFb(0x8D40, c->fbo);
    for (int y = 0; y < ph; y++)
        {
        const unsigned char* r = buf + (size_t)(ph - 1 - y) * pw * 4;
        for (int x = 0; x < pw; x++)
            out[(size_t)y * pw + x] = ((unsigned)r[x * 4 + 3] << 24) | ((unsigned)r[x * 4] << 16) |
                                       ((unsigned)r[x * 4 + 1] << 8) | r[x * 4 + 2];
        }
    free(buf);
    return 1;
    }
/* Test only: the far corner of the area's framebuffer after the last clamped blit (0xRRGGBB). */
int ux_gtk_gl_test_corner(int handle, int node)
    {
    return (handle >= 0 && handle < UXGTK_MAXW && node >= 0 && node < UXGTK_MAXN) ? gClamp[handle][node].cornerRGB : -1;
    }

/* The GL a GtkGLArea gets here: 2 = desktop GL 3.2 or later (UX_GL_GL33), 1 = OpenGL ES 3.0
 * (UX_GL_GLES3).  Desktop GL when the display gives a 3.2 context; otherwise ES, which is all
 * the Raspberry Pi 5's V3D offers (its desktop GL stops at 3.1).  Asked once, of a throwaway
 * context, so glKind answers before any GL view exists.  No GL at all keeps the old answer. */
static int gGlKind = -1;
int ux_gtk_gl_kind(void)
    {
    if (gGlKind >= 0)
        return gGlKind;
    gGlKind = 2;
    GdkDisplay* dpy = gdk_display_get_default();
    GError* err = NULL;
    GdkGLContext* c = dpy ? gdk_display_create_gl_context(dpy, &err) : NULL;
    if (c)
        {
        gdk_gl_context_set_allowed_apis(c, GDK_GL_API_GL);
        gdk_gl_context_set_required_version(c, 3, 2);
        int maj = 0, min = 0;
        if (gdk_gl_context_realize(c, &err))
            gdk_gl_context_get_version(c, &maj, &min);
        if (gdk_gl_context_get_api(c) != GDK_GL_API_GL || maj * 10 + min < 32)
            gGlKind = 1;
        g_object_unref(c);
        }
    if (err)
        g_error_free(err);
    return gGlKind;
    }

void ux_gtk_make_gl(int handle, int node, int x, int y, int w, int h, int hidden)
    {
    if (!gFix[handle] || node < 0 || node >= UXGTK_MAXN)
        return;
    if (!gGlA[handle][node])
        {
        GtkWidget* gl = gtk_gl_area_new();
        /* Exactly the API glKind promises.  Left to choose, GTK takes OpenGL ES where it
         * prefers it (Mesa under Xvfb did), and a renderer told GL 3.3 then compiles
         * "#version 150" against a GLES context and fails -- and the other way round on the Pi. */
        if (ux_gtk_gl_kind() == 2)
            {
            gtk_gl_area_set_allowed_apis(GTK_GL_AREA(gl), GDK_GL_API_GL);
            gtk_gl_area_set_required_version(GTK_GL_AREA(gl), 3, 2);
            }
        else
            {
            gtk_gl_area_set_allowed_apis(GTK_GL_AREA(gl), GDK_GL_API_GLES);
            gtk_gl_area_set_required_version(GTK_GL_AREA(gl), 3, 0);
            }
        g_signal_connect(gl, "render", G_CALLBACK(gl_render_cb), GINT_TO_POINTER((handle << 16) | node));
        /* BELOW the cairo drawing area, so the toolkit's 2D lands over the map. */
        gtk_widget_insert_before(gl, GTK_WIDGET(gFix[handle]), gArea[handle]);
        gtk_fixed_move(gFix[handle], gl, x, y);
        gGlA[handle][node] = gl;
        }
    else
        {
        gtk_fixed_move(gFix[handle], gGlA[handle][node], x, y);
        }
    gtk_widget_set_size_request(gGlA[handle][node], w, h);
    gtk_widget_set_visible(gGlA[handle][node], hidden ? FALSE : TRUE);
    }

/* The drawable's pixel size: the widget's allocation times its scale factor.
 * The toolkit reports both, so the driver never guesses -- the GTK twin of
 * AppKit's bounds times backingScaleFactor. */
static void gl_pixel_size(int handle, int node, int* pw, int* ph)
    {
    int w = gtk_widget_get_width(gGlA[handle][node]);
    int h = gtk_widget_get_height(gGlA[handle][node]);
    int s = gtk_widget_get_scale_factor(gGlA[handle][node]);
    if (s < 1)
        s = 1;
    *pw = w * s;
    *ph = h * s;
    }

/* The context is the area's and outlives the token the driver hands the app, so
 * "release" only forgets the widget; GTK frees it with the window. */
/* Before a context is handed out: let GTK lay the GL area out, so its drawable has its size from the
 * first call -- as on the other backends, where the size is known when the context is.  GTK sizes a
 * widget only when its main loop turns, and an app that sets up (or draws headless frames) before
 * the run loop has turned would otherwise see 0x0 and draw into nothing.  Bounded: about a second. */
static gboolean ux_gtk_gl_beat(gpointer ud) { (void)ud; return G_SOURCE_CONTINUE; }
static void gl_wait_allocated(int handle, int node)
    {
    GtkWidget* a = gGlA[handle][node];
    if (!a || !gtk_widget_get_visible(a))
        return;
    if (gtk_widget_get_width(a) > 0 && gtk_widget_get_realized(a))
        return;
    guint beat = g_timeout_add(5, ux_gtk_gl_beat, NULL);
    for (int spins = 0; spins < 200 && (gtk_widget_get_width(a) <= 0 || !gtk_widget_get_realized(a)); spins++)
        g_main_context_iteration(NULL, TRUE);
    g_source_remove(beat);
    }
int ux_gtk_gl_make_current(int handle, int node)
    {
    if (handle >= 0 && handle < UXGTK_MAXW && node >= 0 && node < UXGTK_MAXN)
        gl_wait_allocated(handle, node);
    if (handle < 0 || handle >= UXGTK_MAXW || node < 0 || node >= UXGTK_MAXN || !gGlA[handle][node])
        return 0;
    if (!gtk_widget_get_realized(gGlA[handle][node]))
        return 0;
    gtk_gl_area_make_current(GTK_GL_AREA(gGlA[handle][node]));
    if (gtk_gl_area_get_error(GTK_GL_AREA(gGlA[handle][node])))
        return 0;
    int pw, ph;
    gl_pixel_size(handle, node, &pw, &ph);
    gl_clamp_bind(handle, node, pw, ph); /* the renderer draws into ours, clamped over the GPU's limit */
    return 1;
    }

/* ---- sound (UXSound.play) --------------------------------------------------------------------
 * GTK has no audio, so this is PulseAudio's simple API (PipeWire serves the same protocol), loaded at
 * run time so the shim needs neither its headers nor the library to link.  Connecting is done here,
 * synchronously, so with no sound server play() answers 0 honestly; the write and the drain run on a
 * C thread per sound -- no toolkit code on it -- so sounds overlap and the caller never blocks. */
typedef struct { int format; unsigned rate; unsigned char channels; } UXPaSpec;
typedef void* (*pa_new_fn)(const char*, const char*, int, const char*, const char*, const UXPaSpec*,
                            const void*, const void*, int*);
typedef int (*pa_io_fn)(void*, const void*, size_t, int*);
typedef int (*pa_drain_fn)(void*, int*);
typedef void (*pa_free_fn)(void*);
static pa_new_fn g_paNew;
static pa_io_fn g_paWrite;
static pa_drain_fn g_paDrain;
static pa_free_fn g_paFree;
static int g_paTried;
static volatile int g_paLive; /* sounds still playing, for a gate */
typedef struct { void* s; short* pcm; int frames; } UXPaJob;
static void* pa_play_thread(void* arg)
    {
    UXPaJob* j = (UXPaJob*)arg;
    int err = 0;
    g_paWrite(j->s, j->pcm, (size_t)j->frames * 2, &err);
    g_paDrain(j->s, &err);
    g_paFree(j->s);
    free(j->pcm);
    free(j);
    __sync_fetch_and_sub(&g_paLive, 1);
    return NULL;
    }
int ux_gtk_audio_play(const short* pcm, int frames, int rate)
    {
    if (!pcm || frames <= 0 || rate <= 0)
        return 0;
    if (!g_paTried)
        {
        g_paTried = 1;
        void* lib = dlopen("libpulse-simple.so.0", RTLD_LAZY);
        if (lib)
            {
            g_paNew = (pa_new_fn)dlsym(lib, "pa_simple_new");
            g_paWrite = (pa_io_fn)dlsym(lib, "pa_simple_write");
            g_paDrain = (pa_drain_fn)dlsym(lib, "pa_simple_drain");
            g_paFree = (pa_free_fn)dlsym(lib, "pa_simple_free");
            }
        }
    if (!g_paNew || !g_paWrite || !g_paDrain || !g_paFree)
        return 0;
    UXPaSpec spec = {3 /* PA_SAMPLE_S16LE */, (unsigned)rate, 1};
    int err = 0;
    void* s = g_paNew(NULL, "UXKit", 1 /* PA_STREAM_PLAYBACK */, NULL, "sound", &spec, NULL, NULL, &err);
    if (!s)
        return 0; /* no sound server */
    UXPaJob* j = (UXPaJob*)malloc(sizeof *j);
    j->s = s;
    j->frames = frames;
    j->pcm = (short*)malloc((size_t)frames * 2);
    memcpy(j->pcm, pcm, (size_t)frames * 2);
    __sync_fetch_and_add(&g_paLive, 1);
    pthread_t t;
    if (pthread_create(&t, NULL, pa_play_thread, j) != 0)
        {
        __sync_fetch_and_sub(&g_paLive, 1);
        g_paFree(s);
        free(j->pcm);
        free(j);
        return 0;
        }
    pthread_detach(t);
    return 1;
    }
int ux_gtk_audio_playing(void)
    {
    return g_paLive;
    }

/* A GL entry point by name.  dlsym on the process first (the workspace on
 * macOS, the framework's symbols already loaded); libGL/libEGL opened lazily as
 * the fallback, because on Linux the toolkit loads GL private to itself. */
static void* gl_entry(const char* name)
    {
    void* p = dlsym(RTLD_DEFAULT, name);
    if (p)
        return p;
    static void* lib;
    if (!lib)
        {
        lib = dlopen("libGL.so.1", RTLD_LAZY | RTLD_GLOBAL);
        if (!lib)
            lib = dlopen("libGL.so", RTLD_LAZY | RTLD_GLOBAL);
        if (!lib)
            lib = dlopen("libEGL.so.1", RTLD_LAZY | RTLD_GLOBAL);
        }
    if (lib)
        return dlsym(lib, name);
    return NULL;
    }

/* The viewport is the driver's: the drawable's size in PIXELS, set from the
 * allocation and not from anything the app could guess at. */
void ux_gtk_gl_viewport(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node)) return;
    if (!ux_gtk_gl_make_current(handle, node))
        return;
    typedef void (*vpfn)(int, int, int, int);
    vpfn vp = (vpfn)gl_entry("glViewport");
    if (!vp)
        return;
    int pw, ph;
    gl_pixel_size(handle, node, &pw, &ph);
    GlClamp* c = &gClamp[handle][node];
    if (c->fbo)
        {
        pw = c->w; /* the drawable is ours (smaller than the area when clamped) */
        ph = c->h;
        }
    if (pw < 1)
        pw = 1;
    if (ph < 1)
        ph = 1;
    vp(0, 0, pw, ph);
    }

/* The swap is the toolkit's: the frame is in the area's FBO and queue_render
 * makes GTK present it.  The context is made current again afterwards so the
 * NEXT app turn has it, which is the promise the seam makes. */
void ux_gtk_gl_present(int handle, int node)
    {
    if (handle < 0 || handle >= UXGTK_MAXW || node < 0 || node >= UXGTK_MAXN || !gGlA[handle][node])
        return;
    gtk_gl_area_queue_render(GTK_GL_AREA(gGlA[handle][node]));
    ux_gtk_gl_make_current(handle, node);
    }

/* 1 when the area reports a context error (no GL, or a failed context), 0 when
 * it is healthy, -1 when there is no surface.  A renderer that never asks does
 * not care, but the gate does. */
int ux_gtk_gl_error(int handle, int node)
    {
    if (handle < 0 || handle >= UXGTK_MAXW || node < 0 || node >= UXGTK_MAXN || !gGlA[handle][node])
        return -1;
    return gtk_gl_area_get_error(GTK_GL_AREA(gGlA[handle][node])) ? 1 : 0;
    }

void* ux_gtk_gl_proc(const char* name)
    {
    if (!name)
        return NULL;
    return gl_entry(name);
    }

void ux_gtk_gl_forget(int handle)
    {
    if (handle < 0 || handle >= UXGTK_MAXW)
        return;
    for (int n = 0; n < UXGTK_MAXN; n++)
        {
        gGlA[handle][n] = NULL;
        gClamp[handle][n].fbo = gClamp[handle][n].rb = 0; /* freed with the window's context */
        gClamp[handle][n].w = gClamp[handle][n].h = 0;
        }
    }

static void draw_cb(GtkDrawingArea* a, cairo_t* cr, int w, int h, gpointer ud)
    {
    int handle = GPOINTER_TO_INT(ud);
    if (!gContent[handle])
        return;
    gCr = cr;
    gContent[handle](handle, 0, 0, w, h, gContentUd[handle]);
    gCr = NULL;
    }
/* ── the menu bar ────────────────────────────────────────────────────────── */
/* A real GtkPopoverMenuBar over a GMenu, one bar per window, all sharing one model and one action
 * group ("ux").  Item (t, j) is the action "ux.m<t>_<j>"; a separator starts a new section, which is
 * how a GMenu draws a line.  An item starts as a plain action; the first time it is ticked it is
 * swapped for a stateful (boolean) action of the same name, which GTK's menu tracker notices and
 * draws as a check item -- so any item can be ticked later, as on GEM and AppKit.  A pick reaches the
 * toolkit as a menu-select event through the same dispatch as the mouse. */
typedef struct {
    GMenu* model; GMenu* sub[32]; GMenu* section[32]; int n;
    /* the submenus open while a title is filled (ux_gtk_menu_begin_sub): each one's menu and the
       section items go into; depth 0 is the title's own */
    GMenu* openSub[16]; GMenu* openSec[16]; int depth;
} UXGtkMenu;
/* the section an item goes into now: the innermost open submenu's, else the title's */
static GMenu* menu_cur_section(UXGtkMenu* m, int t)
    {
    return m->depth > 0 ? m->openSec[m->depth] : m->section[t];
    }
/* Menu shortcuts: the item's text ends in a tab and the GTK accelerator ("Undo\t<Control>z").  The menu
 * shows it (the item's "accel" attribute, display only), and a global-scope shortcut controller on
 * each window that carries the bar handles it.  (The window gathers global controllers into one
 * of its own, so the shortcuts appear twice among its controllers but fire once.) */
#define UX_GTK_MAXKEYS 128
static char gKeyTrigger[UX_GTK_MAXKEYS][64];
static char gKeyAction[UX_GTK_MAXKEYS][40];
static int gKeyN = 0;
static GtkEventController* gKeyCtl[UXGTK_MAXW];
static int gMenuSuspended; /* a shortcut being recorded: the windows' menu shortcut controllers are off */
static UXGtkMenu* gMenu;          /* the installed bar, or NULL */
static GSimpleActionGroup* gMenuActions;
static GtkWidget* gMenuBar[UXGTK_MAXW];
static int gMenuBarH[UXGTK_MAXW]; /* its height, which the window grew by */
static void menu_activate_cb(GSimpleAction* a, GVariant* param, gpointer ud)
    {
    (void)param;
    int tag = GPOINTER_TO_INT(ud);
    if (!g_action_get_enabled(G_ACTION(a)))
        return;
    int win = 0;
    for (int h = 1; h < UXGTK_MAXW; h++)
        if (gWin[h] && gtk_window_is_active(gWin[h]))
            win = h;
    if (gMouse)
        gMouse(7, tag / 256, tag % 256, win, 0); /* 7 == UXEventMenuSelect: title, item */
    }
void* ux_gtk_menu_new(void)
    {
    UXGtkMenu* m = (UXGtkMenu*)calloc(1, sizeof *m);
    m->model = g_menu_new();
    gKeyN = 0; /* a new bar: its own shortcuts */

    if (!gMenuActions)
        gMenuActions = g_simple_action_group_new();
    return m;
    }
int ux_gtk_menu_add_title(void* bar, const char* title)
    {
    UXGtkMenu* m = (UXGtkMenu*)bar;
    if (!m || m->n >= 32)
        return -1;
    int t = m->n++;
    m->depth = 0;
    m->sub[t] = g_menu_new();
    m->section[t] = g_menu_new();
    g_menu_append_section(m->sub[t], NULL, G_MENU_MODEL(m->section[t]));
    g_menu_append_submenu(m->model, title, G_MENU_MODEL(m->sub[t]));
    return t;
    }
void ux_gtk_menu_add_item(void* bar, int t, int j, const char* text, int checked, int disabled, int sep)
    {
    UXGtkMenu* m = (UXGtkMenu*)bar;
    if (!m || t < 0 || t >= m->n)
        return;
    if (sep)
        {
        if (m->depth > 0)
            {
            m->openSec[m->depth] = g_menu_new();
            g_menu_append_section(m->openSub[m->depth], NULL, G_MENU_MODEL(m->openSec[m->depth]));
            return;
            }
        m->section[t] = g_menu_new();
        g_menu_append_section(m->sub[t], NULL, G_MENU_MODEL(m->section[t]));
        return;
        }
    char name[32];
    snprintf(name, sizeof name, "m%d_%d", t, j);
    GSimpleAction* a = checked ? g_simple_action_new_stateful(name, NULL, g_variant_new_boolean(TRUE))
                               : g_simple_action_new(name, NULL);
    g_signal_connect(a, "activate", G_CALLBACK(menu_activate_cb), GINT_TO_POINTER(t * 256 + j));
    g_simple_action_set_enabled(a, !disabled);
    g_action_map_add_action(G_ACTION_MAP(gMenuActions), G_ACTION(a));
    g_object_unref(a);
    char detailed[40];
    snprintf(detailed, sizeof detailed, "ux.%s", name);
    const char* tab = strchr(text, '\t');
    if (!tab)
        {
        g_menu_append(menu_cur_section(m, t), text, detailed);
        return;
        }
    char label[256];
    size_t n = (size_t)(tab - text) < sizeof label - 1 ? (size_t)(tab - text) : sizeof label - 1;
    memcpy(label, text, n);
    label[n] = 0;
    char accel[64]; /* the driver hands the accelerator ready made: "<Control><Alt>u", "F5" */
    snprintf(accel, sizeof accel, "%s", tab + 1);
    GMenuItem* mi = g_menu_item_new(label, detailed);
    g_menu_item_set_attribute(mi, "accel", "s", accel);
    g_menu_append_item(menu_cur_section(m, t), mi);
    g_object_unref(mi);
    if (gKeyN < UX_GTK_MAXKEYS)
        {
        snprintf(gKeyTrigger[gKeyN], sizeof gKeyTrigger[0], "%s", accel);
        snprintf(gKeyAction[gKeyN], sizeof gKeyAction[0], "%s", detailed);
        gKeyN++;
        }
    }
/* A submenu in title t: its item (titled `text`) in the section being filled, and from here items go
 * into it until ux_gtk_menu_end_sub.  A menu model's submenu item has no action, so it cannot be greyed:
 * `disabled` is not shown. */
void ux_gtk_menu_begin_sub(void* bar, int t, const char* text, int disabled)
    {
    (void)disabled;
    UXGtkMenu* m = (UXGtkMenu*)bar;
    if (!m || t < 0 || t >= m->n || m->depth >= 15)
        return;
    GMenu* child = g_menu_new();
    GMenu* sec = g_menu_new();
    g_menu_append_section(child, NULL, G_MENU_MODEL(sec));
    g_menu_append_submenu(menu_cur_section(m, t), text, G_MENU_MODEL(child));
    m->depth++;
    m->openSub[m->depth] = child;
    m->openSec[m->depth] = sec;
    }
void ux_gtk_menu_end_sub(void* bar, int t)
    {
    (void)t;
    UXGtkMenu* m = (UXGtkMenu*)bar;
    if (m && m->depth > 0)
        m->depth--;
    }
/* For tests: where the item for (t, j) is in the installed bar: its menus' labels from the title down,
 * joined with ">" ("Message>Snooze>More"); 1 if found. */
static int menu_find_in(GMenuModel* mm, const char* action, char* path, size_t cap, size_t at)
    {
    int n = g_menu_model_get_n_items(mm);
    for (int i = 0; i < n; i++)
        {
        char* act = NULL;
        if (g_menu_model_get_item_attribute(mm, i, "action", "s", &act))
            {
            int hit = strcmp(act, action) == 0;
            g_free(act);
            if (hit)
                return 1;
            }
        GMenuModel* sec = g_menu_model_get_item_link(mm, i, G_MENU_LINK_SECTION);
        if (sec)
            {
            int hit = menu_find_in(sec, action, path, cap, at);
            g_object_unref(sec);
            if (hit)
                return 1;
            }
        GMenuModel* sub = g_menu_model_get_item_link(mm, i, G_MENU_LINK_SUBMENU);
        if (sub)
            {
            char* label = NULL;
            g_menu_model_get_item_attribute(mm, i, "label", "s", &label);
            size_t was = at;
            int w = snprintf(path + at, cap - at, "%s%s", at ? ">" : "", label ? label : "");
            g_free(label);
            int hit = menu_find_in(sub, action, path, cap, at + (size_t)(w > 0 ? w : 0));
            g_object_unref(sub);
            if (hit)
                return 1;
            path[was] = 0;
            }
        }
    return 0;
    }
int ux_gtk_menu_test_where(int t, int j, char* out, int cap)
    {
    if (cap > 0)
        out[0] = 0;
    if (!gMenu || cap <= 0)
        return 0;
    char action[40];
    snprintf(action, sizeof action, "ux.m%d_%d", t, j);
    return menu_find_in(G_MENU_MODEL(gMenu->model), action, out, (size_t)cap, 0);
    }
/* Put the bar at the top of a window: the window's child becomes a vertical box of the bar and the
 * content, and the window grows by the bar's height so the content keeps its size. */
/* The window's menu shortcuts as a controller of the current bar's (any older one replaced). */
static void menu_keys(int h)
    {
    if (gKeyCtl[h])
        {
        gtk_widget_remove_controller(GTK_WIDGET(gWin[h]), gKeyCtl[h]);
        gKeyCtl[h] = NULL;
        }
    if (gKeyN > 0)
        {
        GtkEventController* keys = gtk_shortcut_controller_new();
        gtk_shortcut_controller_set_scope(GTK_SHORTCUT_CONTROLLER(keys), GTK_SHORTCUT_SCOPE_GLOBAL);
        for (int k = 0; k < gKeyN; k++)
            gtk_shortcut_controller_add_shortcut(GTK_SHORTCUT_CONTROLLER(keys),
                gtk_shortcut_new(gtk_shortcut_trigger_parse_string(gKeyTrigger[k]),
                                 gtk_named_action_new(gKeyAction[k])));
        gtk_widget_add_controller(GTK_WIDGET(gWin[h]), keys);
        gKeyCtl[h] = keys;
        if (gMenuSuspended)
            gtk_event_controller_set_propagation_phase(keys, GTK_PHASE_NONE);
        }
    }
/* Validation (UXMenuBar.setValidator): UXKit is asked (g_menu_open_fn, -1 = every menu) before a menu
 * of the bar opens -- a press on the bar, caught before the bar handles it -- and before the window's
 * shortcut controller matches a key with Control, Alt or Super, or F10.  The actions' enabled state is
 * then current, and GTK neither shows nor fires a disabled one. */
static void (*g_menu_open_fn)(int);
void ux_gtk_set_menu_open_hook(void* fn)
    {
    g_menu_open_fn = (void (*)(int))fn;
    }
static void menu_open_press(GtkGestureClick* g, int n, double x, double y, gpointer d)
    {
    if (g_menu_open_fn)
        g_menu_open_fn(-1);
    }
static gboolean menu_open_key(GtkEventControllerKey* c, guint kv, guint code, GdkModifierType st, gpointer d)
    {
    if (g_menu_open_fn && ((st & (GDK_CONTROL_MASK | GDK_ALT_MASK | GDK_SUPER_MASK | GDK_META_MASK)) || kv == GDK_KEY_F10))
        g_menu_open_fn(-1);
    return FALSE; /* the key goes on to the shortcuts and the view */
    }
static GtkEventController* gMenuOpenKeys[UXGTK_MAXW];
/* The window's validation before its shortcuts (once per window), and the bar's before it opens. */
static void menu_watch(int h, GtkWidget* bar)
    {
    if (!gMenuOpenKeys[h])
        {
        GtkEventController* k = gtk_event_controller_key_new();
        gtk_event_controller_set_propagation_phase(k, GTK_PHASE_CAPTURE);
        g_signal_connect(k, "key-pressed", G_CALLBACK(menu_open_key), NULL);
        gtk_widget_add_controller(GTK_WIDGET(gWin[h]), k);
        gMenuOpenKeys[h] = k;
        }
    if (bar)
        {
        GtkGesture* g = gtk_gesture_click_new();
        gtk_event_controller_set_propagation_phase(GTK_EVENT_CONTROLLER(g), GTK_PHASE_CAPTURE);
        g_signal_connect(g, "pressed", G_CALLBACK(menu_open_press), NULL);
        gtk_widget_add_controller(bar, GTK_EVENT_CONTROLLER(g));
        }
    }
/* For tests: what a press on window h's bar, or a shortcut key, asks first. */
void ux_gtk_test_menu_will_open(void)
    {
    if (g_menu_open_fn)
        g_menu_open_fn(-1);
    }
static void menu_attach(int h)
    {
    if (!gMenu || !gWin[h])
        return;
    if (gMenuBar[h])
        {
        /* a bar built again (a changed shortcut): the window's bar takes the new model, actions and keys */
        gtk_popover_menu_bar_set_menu_model(GTK_POPOVER_MENU_BAR(gMenuBar[h]), G_MENU_MODEL(gMenu->model));
        gtk_widget_insert_action_group(GTK_WIDGET(gWin[h]), "ux", G_ACTION_GROUP(gMenuActions));
        menu_keys(h);
        return;
        }
    GtkWidget* bar = gtk_popover_menu_bar_new_from_model(G_MENU_MODEL(gMenu->model));
    GtkWidget* box = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
    GtkWidget* fix = GTK_WIDGET(gFix[h]);
    g_object_ref(fix);
    gtk_window_set_child(gWin[h], NULL);
    gtk_box_append(GTK_BOX(box), bar);
    gtk_box_append(GTK_BOX(box), fix);
    g_object_unref(fix);
    gtk_window_set_child(gWin[h], box);
    gtk_widget_insert_action_group(GTK_WIDGET(gWin[h]), "ux", G_ACTION_GROUP(gMenuActions));
    menu_keys(h);
    menu_watch(h, bar);

    int bh = 0;
    gtk_widget_measure(bar, GTK_ORIENTATION_VERTICAL, -1, NULL, &bh, NULL, NULL);
    int w = 0, hh = 0;
    gtk_window_get_default_size(gWin[h], &w, &hh);
    gtk_window_set_default_size(gWin[h], w, hh + bh);
    gMenuBar[h] = bar;
    gMenuBarH[h] = bh;
    }
void ux_gtk_menu_show(void* bar, int show)
    {
    if (!show || !bar)
        return;
    gMenu = (UXGtkMenu*)bar;
    for (int h = 1; h < UXGTK_MAXW; h++)
        menu_attach(h);
    }
static GSimpleAction* menu_action(int t, int j)
    {
    char name[32];
    snprintf(name, sizeof name, "m%d_%d", t, j);
    return gMenuActions ? G_SIMPLE_ACTION(g_action_map_lookup_action(G_ACTION_MAP(gMenuActions), name)) : NULL;
    }
void ux_gtk_menu_check(int t, int j, int on)
    {
    GSimpleAction* a = menu_action(t, j);
    if (!a)
        return;
    if (g_action_get_state_type(G_ACTION(a)))
        {
        g_simple_action_set_state(a, g_variant_new_boolean(on != 0));
        return;
        }
    if (!on)
        return; /* never ticked: nothing to clear */
    /* first tick: swap in a stateful action of the same name */
    gboolean enabled = g_action_get_enabled(G_ACTION(a));
    char name[32];
    snprintf(name, sizeof name, "m%d_%d", t, j);
    GSimpleAction* b = g_simple_action_new_stateful(name, NULL, g_variant_new_boolean(TRUE));
    g_signal_connect(b, "activate", G_CALLBACK(menu_activate_cb), GINT_TO_POINTER(t * 256 + j));
    g_simple_action_set_enabled(b, enabled);
    g_action_map_remove_action(G_ACTION_MAP(gMenuActions), name);
    g_action_map_add_action(G_ACTION_MAP(gMenuActions), G_ACTION(b));
    g_object_unref(b);
    }
void ux_gtk_menu_enable(int t, int j, int on)
    {
    GSimpleAction* a = menu_action(t, j);
    if (a)
        g_simple_action_set_enabled(a, on != 0);
    }
/* The menu model holding item (t, j) ("ux.m<t>_<j>"), any depth, and where in it; NULL if none.  Every
 * menu and section in the bar is a GMenu (ux_gtk_menu_add_item builds them so). */
static GMenu* menu_holder(GMenuModel* mm, const char* action, int* at)
    {
    int n = g_menu_model_get_n_items(mm);
    for (int i = 0; i < n; i++)
        {
        char* act = NULL;
        if (g_menu_model_get_item_attribute(mm, i, "action", "s", &act))
            {
            int hit = strcmp(act, action) == 0;
            g_free(act);
            if (hit)
                {
                *at = i;
                return G_IS_MENU(mm) ? G_MENU(mm) : NULL;
                }
            }
        const char* links[2] = { G_MENU_LINK_SECTION, G_MENU_LINK_SUBMENU };
        for (int k = 0; k < 2; k++)
            {
            GMenuModel* in = g_menu_model_get_item_link(mm, i, links[k]);
            if (in)
                {
                GMenu* h = menu_holder(in, action, at);
                g_object_unref(in);
                if (h)
                    return h;
                }
            }
        }
    return NULL;
    }
/* UXMenuItem.setTitle: item (t, j) takes a new label in place (a menu model's item cannot change, so it
 * is put back as a copy with the new label; the bar's popovers follow the model). */
void ux_gtk_menu_set_title(int t, int j, const char* title)
    {
    if (!gMenu || !title)
        return;
    char action[40];
    snprintf(action, sizeof action, "ux.m%d_%d", t, j);
    int at = -1;
    GMenu* h = menu_holder(G_MENU_MODEL(gMenu->model), action, &at);
    if (!h || at < 0)
        return;
    GMenuItem* mi = g_menu_item_new_from_model(G_MENU_MODEL(h), at);
    g_menu_item_set_label(mi, title);
    g_menu_remove(h, at);
    g_menu_insert_item(h, at, mi);
    g_object_unref(mi);
    }
/* For tests: item (t, j)'s label in the installed bar's model ("" if none). */
void ux_gtk_menu_test_title(int t, int j, char* out, int cap)
    {
    if (out && cap > 0)
        out[0] = 0;
    if (!gMenu || !out || cap <= 0)
        return;
    char action[40];
    snprintf(action, sizeof action, "ux.m%d_%d", t, j);
    int at = -1;
    GMenu* h = menu_holder(G_MENU_MODEL(gMenu->model), action, &at);
    char* label = NULL;
    if (h && at >= 0 && g_menu_model_get_item_attribute(G_MENU_MODEL(h), at, "label", "s", &label))
        {
        snprintf(out, (size_t)cap, "%s", label);
        g_free(label);
        }
    }
/* For a gate: activate an item the way a click on it does (through its action), and read an item's
 * state back: bit 0 enabled, bit 1 ticked, -1 no such item.  And the bar a window shows: how many
 * titles its model has (0 = no bar). */
void ux_gtk_menu_test_activate(int t, int j)
    {
    char name[32];
    snprintf(name, sizeof name, "m%d_%d", t, j);
    if (gMenuActions)
        g_action_group_activate_action(G_ACTION_GROUP(gMenuActions), name, NULL);
    }
int ux_gtk_menu_test_state(int t, int j)
    {
    GSimpleAction* a = menu_action(t, j);
    if (!a)
        return -1;
    int st = g_action_get_enabled(G_ACTION(a)) ? 1 : 0;
    GVariant* v = g_action_get_state(G_ACTION(a));
    if (v)
        {
        if (g_variant_get_boolean(v))
            st |= 2;
        g_variant_unref(v);
        }
    return st;
    }
int ux_gtk_menu_test_titles(int h)
    {
    if (h <= 0 || h >= UXGTK_MAXW || !gMenuBar[h])
        return 0;
    GMenuModel* mm = gtk_popover_menu_bar_get_menu_model(GTK_POPOVER_MENU_BAR(gMenuBar[h]));
    return mm ? g_menu_model_get_n_items(mm) : 0;
    }

/* For tests: the accelerator item (t, j) shows in the menu (its GMenu "accel" attribute), copied
 * into buf; 1 if it has one. */
int ux_gtk_menu_test_accel(int t, int j, char* buf, int cap)
    {
    buf[0] = 0;
    if (!gMenu || t < 0 || t >= gMenu->n)
        return 0;
    char want[40];
    snprintf(want, sizeof want, "ux.m%d_%d", t, j);
    GMenuModel* sub = G_MENU_MODEL(gMenu->sub[t]);
    for (int s = 0; s < g_menu_model_get_n_items(sub); s++)
        {
        GMenuModel* sec = g_menu_model_get_item_link(sub, s, G_MENU_LINK_SECTION);
        if (!sec)
            continue;
        for (int i = 0; i < g_menu_model_get_n_items(sec); i++)
            {
            char* act = NULL;
            char* acc = NULL;
            if (g_menu_model_get_item_attribute(sec, i, G_MENU_ATTRIBUTE_ACTION, "s", &act) && strcmp(act, want) == 0)
                {
                int has = g_menu_model_get_item_attribute(sec, i, "accel", "s", &acc);
                if (has)
                    snprintf(buf, cap, "%s", acc);
                g_free(act);
                g_free(acc);
                g_object_unref(sec);
                return has ? 1 : 0;
                }
            g_free(act);
            }
        g_object_unref(sec);
        }
    return 0;
    }
/* For tests: how many shortcuts window h's menu controller holds; with fire >= 0, activate that
 * one's action the way GTK does when its trigger is pressed. */
/* A shortcut being recorded (on 1): every window's menu shortcut controller stops taking keys, so a chord
 * goes on to the widget with the keyboard; 0 puts them back. */
void ux_gtk_menu_suspend(int on)
    {
    gMenuSuspended = on;
    for (int h = 1; h < UXGTK_MAXW; h++)
        if (gKeyCtl[h])
            gtk_event_controller_set_propagation_phase(gKeyCtl[h], on ? GTK_PHASE_NONE : GTK_PHASE_BUBBLE);
    }
/* For tests: whether window h's menu shortcut controller is taking keys (1), off (0), or absent (-1). */
int ux_gtk_menu_test_keys_live(int h)
    {
    if (h <= 0 || h >= UXGTK_MAXW || !gKeyCtl[h])
        return -1;
    return gtk_event_controller_get_propagation_phase(gKeyCtl[h]) != GTK_PHASE_NONE ? 1 : 0;
    }
int ux_gtk_menu_test_shortcuts(int h, int fire)
    {
    if (h <= 0 || h >= UXGTK_MAXW || !gKeyCtl[h])
        return 0;
    GListModel* sc = G_LIST_MODEL(gKeyCtl[h]);
    int n = (int)g_list_model_get_n_items(sc);
    if (fire >= 0 && fire < n)
        {
        GtkShortcut* cut = GTK_SHORTCUT(g_list_model_get_item(sc, (guint)fire));
        gtk_shortcut_action_activate(gtk_shortcut_get_action(cut), 0, GTK_WIDGET(gWin[h]), NULL);
        g_object_unref(cut);
        }
    return n;
    }

/* For tests: shortcut i of window h's menu controller as GTK parsed it (its trigger written back),
 * copied into buf; 0 when there is none or it did not parse. */
int ux_gtk_menu_test_trigger(int h, int i, char* buf, int cap)
    {
    if (h <= 0 || h >= UXGTK_MAXW || !gKeyCtl[h] || cap <= 0)
        return 0;
    buf[0] = 0;
    GListModel* sc = G_LIST_MODEL(gKeyCtl[h]);
    if (i < 0 || i >= (int)g_list_model_get_n_items(sc))
        return 0;
    GtkShortcut* cut = GTK_SHORTCUT(g_list_model_get_item(sc, (guint)i));
    GtkShortcutTrigger* tr = gtk_shortcut_get_trigger(cut);
    int ok = 0;
    if (tr && GTK_IS_KEYVAL_TRIGGER(tr))
        {
        char* str = gtk_shortcut_trigger_to_string(tr);
        snprintf(buf, (size_t)cap, "%s", str);
        g_free(str);
        ok = 1;
        }
    g_object_unref(cut);
    return ok;
    }
/* ── drags and drops between the app's own widgets ────────────────────────────
 * A row dragged out of a table or an outline carries its text as a string marked as the app's own
 * (UX_ROW_MARK first), so a drop knows it from text dragged in from elsewhere.  Each window's
 * GtkFixed takes such rows, and files, as drops; an outline's rows take rows too. */
#define UX_ROW_MARK "\x01uxkit-row\x01"
typedef void (*ux_drop_fn)(const char* text, int win, int x, int y);
static ux_drop_fn gFileDrop, gItemDrop, gItemHover;
typedef int (*tbl_drags_fn)(void*);
static tbl_drags_fn gTblDrags;
typedef const char* (*ol_dragtext_fn)(void*, void*, int);
static ol_dragtext_fn gOlDragText;
/* Files dragged over a window before the drop, (-1, -1) once they leave; and the start of a drag of a
   table's row, so the toolkit knows which row (UXTableView.noteRowDragBegan). */
typedef void (*ux_file_hover_fn)(int win, int x, int y);
static ux_file_hover_fn gFileHover = NULL;
typedef void (*ux_row_drag_began_fn)(void* peer, int row);
static ux_row_drag_began_fn gRowDragBegan = NULL;
void ux_gtk_set_drag_hooks(void* fileHover, void* rowDragBegan)
    {
    gFileHover = (ux_file_hover_fn)fileHover;
    gRowDragBegan = (ux_row_drag_began_fn)rowDragBegan;
    }
void ux_gtk_set_drop_hooks(void* file, void* item, void* hover, void* tableDrags, void* outlineDragText)
    {
    gFileDrop = (ux_drop_fn)file;
    gItemDrop = (ux_drop_fn)item;
    gItemHover = (ux_drop_fn)hover;
    gTblDrags = (tbl_drags_fn)tableDrags;
    gOlDragText = (ol_dragtext_fn)outlineDragText;
    }
/* The row text in a dragged string, or NULL if it is not one of ours. */
static const char* row_text(const char* s)
    {
    size_t m = strlen(UX_ROW_MARK);
    return (s && strncmp(s, UX_ROW_MARK, m) == 0) ? s + m : NULL;
    }
static GdkContentProvider* row_content(const char* text)
    {
    char* s = g_strconcat(UX_ROW_MARK, text, NULL);
    GdkContentProvider* p = gdk_content_provider_new_typed(G_TYPE_STRING, s);
    g_free(s);
    return p;
    }
/* A widget's point in its window's content (the GtkFixed). */
static void content_point(GtkWidget* w, int handle, double x, double y, int* ox, int* oy)
    {
    graphene_point_t in = GRAPHENE_POINT_INIT((float)x, (float)y), out;
    if (gFix[handle] && gtk_widget_compute_point(w, GTK_WIDGET(gFix[handle]), &in, &out))
        {
        *ox = (int)out.x;
        *oy = (int)out.y;
        }
    else
        {
        *ox = (int)x;
        *oy = (int)y;
        }
    }

/* A window's drops: files, and rows dragged out of the app's own tables and outlines, at the point
   in its content.  A row also reports where it is while it is dragged over, and when it leaves. */
static GdkDragAction win_drop_motion(GtkDropTarget* dt, double x, double y, gpointer h)
    {
    const GValue* v = gtk_drop_target_get_value(dt);
    if (v && G_VALUE_HOLDS_STRING(v))
        {
        const char* t = row_text(g_value_get_string(v));
        if (!t)
            return 0; /* another app's text: the widget under it (a text view) may take it */
        if (gItemHover)
            gItemHover(t, GPOINTER_TO_INT(h), (int)x, (int)y);
        }
    else if (v && G_VALUE_HOLDS(v, GDK_TYPE_FILE_LIST) && gFileHover)
        gFileHover(GPOINTER_TO_INT(h), (int)x, (int)y);
    return GDK_ACTION_COPY;
    }
static void win_drop_leave(GtkDropTarget* dt, gpointer h)
    {
    const GValue* v = gtk_drop_target_get_value(dt);
    const char* t = v && G_VALUE_HOLDS_STRING(v) ? row_text(g_value_get_string(v)) : NULL;
    if (t && gItemHover)
        gItemHover(t, GPOINTER_TO_INT(h), -1, -1);
    else if (v && G_VALUE_HOLDS(v, GDK_TYPE_FILE_LIST) && gFileHover)
        gFileHover(GPOINTER_TO_INT(h), -1, -1);
    }
static gboolean win_drop(GtkDropTarget* dt, const GValue* v, double x, double y, gpointer h)
    {
    (void)dt;
    int handle = GPOINTER_TO_INT(h);
    if (G_VALUE_HOLDS_STRING(v))
        {
        const char* t = row_text(g_value_get_string(v));
        if (!t || !gItemDrop)
            return FALSE;
        char* copy = g_strdup(t);
        if (gItemHover)
            gItemHover(copy, handle, -1, -1);
        gItemDrop(copy, handle, (int)x, (int)y);
        g_free(copy);
        return TRUE;
        }
    if (G_VALUE_HOLDS(v, GDK_TYPE_FILE_LIST) && gFileDrop)
        {
        for (GSList* l = g_value_get_boxed(v); l; l = l->next)
            {
            char* path = g_file_get_path(G_FILE(l->data));
            if (path)
                gFileDrop(path, handle, (int)x, (int)y);
            g_free(path);
            }
        return TRUE;
        }
    return FALSE;
    }
static void win_drop_target(GtkFixed* fix, int handle)
    {
    GtkDropTarget* dt = gtk_drop_target_new(G_TYPE_INVALID, GDK_ACTION_COPY);
    GType types[2] = {G_TYPE_STRING, GDK_TYPE_FILE_LIST};
    gtk_drop_target_set_gtypes(dt, types, 2);
    gtk_drop_target_set_preload(dt, TRUE);
    g_signal_connect(dt, "enter", G_CALLBACK(win_drop_motion), GINT_TO_POINTER(handle));
    g_signal_connect(dt, "motion", G_CALLBACK(win_drop_motion), GINT_TO_POINTER(handle));
    g_signal_connect(dt, "leave", G_CALLBACK(win_drop_leave), GINT_TO_POINTER(handle));
    g_signal_connect(dt, "drop", G_CALLBACK(win_drop), GINT_TO_POINTER(handle));
    /* ahead of the widgets in the window: a text view would otherwise take our rows (a string) and files
       as text of its own, where the toolkit's view under the pointer (a document) should have them */
    gtk_event_controller_set_propagation_phase(GTK_EVENT_CONTROLLER(dt), GTK_PHASE_CAPTURE);
    gtk_widget_add_controller(GTK_WIDGET(fix), GTK_EVENT_CONTROLLER(dt));
    }
/* The close box: the toolkit closes the window, not GTK, so the app hears it (UXEventClose, 8) and
 * may hide the window or refuse instead.  Handed over on the next pass of the main loop, outside GTK's
 * own signal, and GTK is told the close is handled. */
static gboolean close_later(gpointer ud)
    {
    if (gMouse)
        gMouse(8, 0, 0, GPOINTER_TO_INT(ud), 0);
    return G_SOURCE_REMOVE;
    }
/* Each window's full-screen state, as UXWindow.isFullScreen reports it: set as soon as it is asked for
   (the window system confirms later, or never under a bare X server), and kept in step with the window
   system when it does change, including when the user leaves full screen through the window system. */
static int gWinFS[UXGTK_MAXW];
/* Screensaver covers (UXScreenSaver): 1 when the window is a cover, and the display it covers. */
static int gWinCover[UXGTK_MAXW];
static int gWinCoverDisplay[UXGTK_MAXW];
static void fullscreen_notify_cb(GObject* o, GParamSpec* ps, gpointer ud)
    {
    int h = GPOINTER_TO_INT(ud);
    if (h > 0 && h < UXGTK_MAXW && gWin[h] == GTK_WINDOW(o))
        gWinFS[h] = gtk_window_is_fullscreen(GTK_WINDOW(o)) ? 1 : 0;
    }
static gboolean close_request_cb(GtkWindow* w, gpointer ud)
    {
    (void)w;
    if (!gMouse)
        return FALSE; /* no toolkit listening: GTK closes it */
    g_idle_add(close_later, ud);
    return TRUE;
    }
static void gtk_reset_slot(int handle);
/* A free handle: a closed window's slot is reused, so a long run (every sheet, popover and compose
 * window takes one) never runs out.  The search goes round from just after the last handle given, so a
 * slot freed a moment ago is the last reused: a late timer or idle for a closed window finds its slot
 * empty rather than another window in it.  0 only when every slot is open at once. */
static int gtk_free_handle(void)
    {
    for (int i = 0; i < UXGTK_MAXW - 1; i++)
        {
        int h = 1 + (gNextH - 1 + i) % (UXGTK_MAXW - 1);
        if (!gWin[h])
            {
            gNextH = h % (UXGTK_MAXW - 1) + 1;
            return h;
            }
        }
    return 0;
    }
int ux_gtk_window_create(int x, int y, int w, int h)
    {
    int hh = gtk_free_handle();
    if (hh == 0)
        {
        fprintf(stderr, "UXKit: no free window handle: %d windows are open at once\n", UXGTK_MAXW - 1);
        return 0;
        }
    gtk_reset_slot(hh); /* nothing of a previous window in this slot reaches the new one */
    GtkWindow* win = GTK_WINDOW(gtk_window_new());
    gtk_window_set_default_size(win, w, h);
    GtkFixed* fix = GTK_FIXED(gtk_fixed_new());
    gtk_window_set_child(win, GTK_WIDGET(fix));
    GtkWidget* area = gtk_drawing_area_new();
    gtk_widget_set_size_request(area, w, h);
    gtk_drawing_area_set_draw_func(GTK_DRAWING_AREA(area), draw_cb,
                                   GINT_TO_POINTER(hh), NULL);
    gtk_fixed_put(fix, area, 0, 0);
    win_drop_target(fix, hh);
    gWin[hh] = win;
    gFix[hh] = fix;
    gArea[hh] = area;
    g_signal_connect(win, "close-request", G_CALLBACK(close_request_cb), GINT_TO_POINTER(hh));
    gWinFS[hh] = 0;
    g_signal_connect(win, "notify::fullscreened", G_CALLBACK(fullscreen_notify_cb), GINT_TO_POINTER(hh));
    GtkEventController* ec = gtk_event_controller_legacy_new();
    g_signal_connect(ec, "event", G_CALLBACK(event_cb), GINT_TO_POINTER(hh));
    gtk_widget_add_controller(GTK_WIDGET(win), ec);
    /* the keys a focused native widget does not take, for the toolkit's own views */
    GtkEventController* kc = gtk_event_controller_key_new();
    g_signal_connect(kc, "key-pressed", G_CALLBACK(key_pressed_cb), GINT_TO_POINTER(hh));
    g_signal_connect(kc, "key-released", G_CALLBACK(key_released_cb), GINT_TO_POINTER(hh));
    gtk_widget_add_controller(GTK_WIDGET(win), kc);
    GtkEventController* tc = gtk_event_controller_key_new();
    gtk_event_controller_set_propagation_phase(tc, GTK_PHASE_CAPTURE);
    g_signal_connect(tc, "key-pressed", G_CALLBACK(drawn_tab_cb), GINT_TO_POINTER(hh));
    gtk_widget_add_controller(GTK_WIDGET(win), tc);
    gLive++;
    menu_attach(hh); /* a menu bar installed before this window opened */
    return hh;
    }
void ux_gtk_window_set_content(int handle, void* fn, void* ud)
    {
    gContent[handle] = (ux_content_fn)fn;
    gContentUd[handle] = ud;
    }
/* A sheet (UXWindow.openSheet): a window transient for its parent, modal (the parent takes no input
 * until it closes), gone with it, and with no maximise or minimise in its title bar -- a dialog of
 * that window, as GTK has them. */
void ux_gtk_window_make_sheet(int handle, int parent)
    {
    if (handle <= 0 || handle >= UXGTK_MAXW || parent <= 0 || parent >= UXGTK_MAXW || !gWin[handle] || !gWin[parent])
        return;
    gtk_window_set_transient_for(gWin[handle], gWin[parent]);
    gtk_window_set_modal(gWin[handle], TRUE);
    gtk_window_set_destroy_with_parent(gWin[handle], TRUE);
    }
/* A utility window (UXWindow.openUtility, the font and colour panels): transient for its owner so it
 * stays above it, gone with it, and NOT modal -- the user goes on working in the owner. */
void ux_gtk_window_make_utility(int handle, int owner)
    {
    if (handle <= 0 || handle >= UXGTK_MAXW || !gWin[handle])
        return;
    if (owner > 0 && owner < UXGTK_MAXW && gWin[owner])
        {
        gtk_window_set_transient_for(gWin[handle], gWin[owner]);
        gtk_window_set_destroy_with_parent(gWin[handle], TRUE);
        }
    gtk_window_set_modal(gWin[handle], FALSE);
    }
/* Tests: 1 when the window is transient for parent and modal. */
int ux_gtk_test_window_is_sheet_of(int handle, int parent)
    {
    if (handle <= 0 || handle >= UXGTK_MAXW || parent <= 0 || parent >= UXGTK_MAXW || !gWin[handle] || !gWin[parent])
        return 0;
    return gtk_window_get_transient_for(gWin[handle]) == gWin[parent] && gtk_window_get_modal(gWin[handle]);
    }
/* Tests: 1 when the window is a utility window of owner: transient for it, and not modal. */
int ux_gtk_test_window_is_utility_of(int handle, int owner)
    {
    if (handle <= 0 || handle >= UXGTK_MAXW || owner <= 0 || owner >= UXGTK_MAXW || !gWin[handle] || !gWin[owner])
        return 0;
    return gtk_window_get_transient_for(gWin[handle]) == gWin[owner] && !gtk_window_get_modal(gWin[handle]);
    }
void ux_gtk_window_open(int handle, int x, int y, int w, int h)
    {
    gtk_window_set_default_size(gWin[handle], w, h);
    gtk_widget_set_size_request(gArea[handle], w, h);
    gtk_window_present(gWin[handle]);
    ux_gtk_pump();
    }

/* ---- displays and the screensaver cover (UXApplication.displays, UXScreenSaver) --------------- */
/* The monitors as GDK knows them: 5 i32s each -- x, y, w, h (logical pixels, the display's own
 * coordinates) and primary (the first monitor GDK lists). */
int ux_gtk_display_list(int* out, int cap)
    {
    GdkDisplay* d = gdk_display_get_default();
    GListModel* mons = d ? gdk_display_get_monitors(d) : NULL;
    if (!mons)
        return 0;
    guint n = g_list_model_get_n_items(mons);
    for (guint i = 0; i < n && (int)i < cap && out; i++)
        {
        GdkMonitor* m = g_list_model_get_item(mons, i);
        if (!m)
            continue;
        GdkRectangle r;
        gdk_monitor_get_geometry(m, &r);
        g_object_unref(m);
        out[i * 5 + 0] = r.x;
        out[i * 5 + 1] = r.y;
        out[i * 5 + 2] = r.width;
        out[i * 5 + 3] = r.height;
        out[i * 5 + 4] = i == 0 ? 1 : 0;
        }
    return (int)n;
    }
/* A cover window: undecorated, the toolkit's drawing area filling it, no menu bar of the app on it.
 * Opened with ux_gtk_window_open_cover (fullscreen on its monitor); destroyed like any window. */
int ux_gtk_window_create_cover(int x, int y, int w, int h, int display)
    {
    int hh = gtk_free_handle();
    if (hh == 0)
        {
        fprintf(stderr, "UXKit: no free window handle: %d windows are open at once\n", UXGTK_MAXW - 1);
        return 0;
        }
    gtk_reset_slot(hh);
    GtkWindow* win = GTK_WINDOW(gtk_window_new());
    gtk_window_set_decorated(win, FALSE);
    gtk_window_set_default_size(win, w, h);
    GtkFixed* fix = GTK_FIXED(gtk_fixed_new());
    gtk_window_set_child(win, GTK_WIDGET(fix));
    GtkWidget* area = gtk_drawing_area_new();
    gtk_widget_set_size_request(area, w, h);
    gtk_drawing_area_set_draw_func(GTK_DRAWING_AREA(area), draw_cb, GINT_TO_POINTER(hh), NULL);
    gtk_fixed_put(fix, area, 0, 0);
    gWin[hh] = win;
    gFix[hh] = fix;
    gArea[hh] = area;
    g_signal_connect(win, "close-request", G_CALLBACK(close_request_cb), GINT_TO_POINTER(hh));
    gWinFS[hh] = 0;
    g_signal_connect(win, "notify::fullscreened", G_CALLBACK(fullscreen_notify_cb), GINT_TO_POINTER(hh));
    GtkEventController* ec = gtk_event_controller_legacy_new();
    g_signal_connect(ec, "event", G_CALLBACK(event_cb), GINT_TO_POINTER(hh));
    gtk_widget_add_controller(GTK_WIDGET(win), ec);
    GtkEventController* kc = gtk_event_controller_key_new();
    g_signal_connect(kc, "key-pressed", G_CALLBACK(key_pressed_cb), GINT_TO_POINTER(hh));
    g_signal_connect(kc, "key-released", G_CALLBACK(key_released_cb), GINT_TO_POINTER(hh));
    gtk_widget_add_controller(GTK_WIDGET(win), kc);
    gWinCover[hh] = 1;
    gWinCoverDisplay[hh] = display;
    gLive++;
    return hh;
    }
/* The pointer hidden on the cover: a 1x1 transparent cursor of its own, whatever cursor theme the
 * desktop has (the "none" name is not guaranteed to exist). */
static void gtk_cover_blank_cursor(GtkWidget* w)
    {
    guint32 px = 0; /* one transparent pixel, premultiplied */
    GBytes* bytes = g_bytes_new(&px, 4);
    GdkTexture* tex = gdk_memory_texture_new(1, 1, GDK_MEMORY_DEFAULT, bytes, 4);
    g_bytes_unref(bytes);
    if (!tex)
        return;
    GdkCursor* cur = gdk_cursor_new_from_texture(tex, 0, 0, NULL);
    if (cur)
        {
        gtk_widget_set_cursor(w, cur);
        g_object_unref(cur);
        }
    g_object_unref(tex);
    }
void ux_gtk_window_open_cover(int handle)
    {
    if (handle <= 0 || handle >= UXGTK_MAXW || !gWin[handle] || !gWinCover[handle])
        return;
    gtk_cover_blank_cursor(GTK_WIDGET(gWin[handle]));
    GdkDisplay* d = gdk_display_get_default();
    GListModel* mons = d ? gdk_display_get_monitors(d) : NULL;
    guint n = mons ? g_list_model_get_n_items(mons) : 0;
    GdkMonitor* m = NULL;
    if (n > 0)
        {
        int di = gWinCoverDisplay[handle] >= 0 ? gWinCoverDisplay[handle] : 0;
        m = g_list_model_get_item(mons, (guint)(di < (int)n ? di : 0));
        }
    if (m)
        {
        gtk_window_fullscreen_on_monitor(gWin[handle], m);
        g_object_unref(m);
        }
    else
        {
        gtk_window_fullscreen(gWin[handle]);
        }
    gtk_window_present(gWin[handle]);
    ux_gtk_pump();
    }
/* For tests: 1 when the handle is a cover window, 0 otherwise. */
int ux_gtk_window_test_cover(int handle)
    {
    return handle > 0 && handle < UXGTK_MAXW && gWinCover[handle] ? 1 : 0;
    }
/* ---- the system's idle time (UXViewDriver.idleSeconds) --------------------------------------- */
/* A session-bus call: seconds since the last input, or -1 when the service is absent or refuses. */
static int64_t gtk_dbus_idle(const char* name, const char* path, const char* iface, const char* method, const char* sig)
    {
    GError* err = NULL;
    GDBusConnection* bus = g_bus_get_sync(G_BUS_TYPE_SESSION, NULL, &err);
    if (!bus)
        {
        if (err)
            g_error_free(err);
        return -1;
        }
    GVariant* r = g_dbus_connection_call_sync(bus, name, path, iface, method, NULL, G_VARIANT_TYPE(sig),
                                              G_DBUS_CALL_FLAGS_NONE, 400, NULL, &err);
    g_object_unref(bus);
    if (!r)
        {
        if (err)
            g_error_free(err);
        return -1;
        }
    gint64 v = -1;
    if (sig[1] == 't')
        {
        gint64 t = 0;
        g_variant_get(r, "(t)", &t);
        v = t;
        }
    else
        {
        guint32 u = 0;
        g_variant_get(r, "(u)", &u);
        v = (gint64)u;
        }
    g_variant_unref(r);
    return v;
    }
/* XScreenSaver's idle time (the X server's own count, ms), through libX11 and libXss when DISPLAY
 * is set; -1 without them or without the extension. */
static int64_t gtk_x11_idle(void)
    {
    if (!getenv("DISPLAY"))
        return -1;
    static void* x11 = NULL;
    static void* xss = NULL;
    static int tried = 0;
    if (!tried)
        {
        tried = 1;
        x11 = dlopen("libX11.so.6", RTLD_LAZY);
        if (!x11)
            x11 = dlopen("libX11.so", RTLD_LAZY);
        xss = dlopen("libXss.so.1", RTLD_LAZY);
        if (!xss)
            xss = dlopen("libXss.so", RTLD_LAZY);
        }
    if (!x11 || !xss)
        return -1;
    typedef void* XOpenDisplayFn(const char*);
    typedef void* XDefaultRootWindowFn(void*);
    typedef int XCloseDisplayFn(void*);
    typedef int XScreenSaverQueryExtensionFn(void*, int*, int*);
    typedef void* XScreenSaverAllocInfoFn(void);
    typedef int XScreenSaverQueryInfoFn(void*, unsigned long, void*);
    XOpenDisplayFn* open = (XOpenDisplayFn*)dlsym(x11, "XOpenDisplay");
    XDefaultRootWindowFn* root = (XDefaultRootWindowFn*)dlsym(x11, "XDefaultRootWindow");
    XCloseDisplayFn* close = (XCloseDisplayFn*)dlsym(x11, "XCloseDisplay");
    XScreenSaverQueryExtensionFn* ext = (XScreenSaverQueryExtensionFn*)dlsym(xss, "XScreenSaverQueryExtension");
    XScreenSaverAllocInfoFn* alloc = (XScreenSaverAllocInfoFn*)dlsym(xss, "XScreenSaverAllocInfo");
    XScreenSaverQueryInfoFn* query = (XScreenSaverQueryInfoFn*)dlsym(xss, "XScreenSaverQueryInfo");
    if (!open || !root || !close || !ext || !alloc || !query)
        return -1;
    void* dpy = open(NULL);
    if (!dpy)
        return -1;
    int evb = 0, errb = 0;
    int64_t out = -1;
    if (ext(dpy, &evb, &errb))
        {
        /* XScreenSaverInfo: Window window (long); int state; int kind; unsigned long til_or_since;
           unsigned long idle; unsigned long eventMask -- idle is 24 bytes in on LP64, 16 on ILP32 */
        void* info = alloc();
        if (info)
            {
            if (query(dpy, (unsigned long)root(dpy), info) && info)
                {
                unsigned long idle = sizeof(long) == 8 ? *(unsigned long*)((char*)info + 24) : *(unsigned long*)((char*)info + 16);
                out = (int64_t)(idle / 1000UL);
                }
            free(info);
            }
        }
    close(dpy);
    return out;
    }
int64_t ux_gtk_idle_seconds(void)
    {
    /* the GNOME shell's idle monitor (milliseconds), then the freedesktop ScreenSaver (seconds) */
    int64_t ms = gtk_dbus_idle("org.gnome.Mutter.IdleMonitor", "/org/gnome/Mutter/IdleMonitor/Core",
                               "org.gnome.Mutter.IdleMonitor", "GetIdletime", "(t)");
    if (ms >= 0)
        return ms / 1000;
    int64_t s = gtk_dbus_idle("org.freedesktop.ScreenSaver", "/ScreenSaver", "org.freedesktop.ScreenSaver",
                              "GetSessionIdleTime", "(u)");
    if (s >= 0)
        return s;
    return gtk_x11_idle();
    }

/* ---- status items (UXStatusItem) on the Linux tray: StatusNotifierItem + DBusMenu (#2115) -------
 * GTK 4 has no tray widget: a Linux desktop's tray is the StatusNotifierItem protocol on the session
 * bus (KDE Plasma's tray, GNOME with the AppIndicator extension).  GTK is built on GIO, which libUXGtk
 * already links, so the D-Bus side is GDBus: each item exports org.kde.StatusNotifierItem at
 * /StatusNotifierItem (a second item at /StatusNotifierItem/<id>, ...) and com.canonical.dbusmenu at
 * /MenuBar (/MenuBar/<id>), and registers its object path with org.kde.StatusNotifierWatcher when a
 * watcher is on the bus: at once if there is one, and again whenever one appears (a name watch).
 * UXStatusItem pushes its menu as a flat pre-order list (ux_gtk_status_menu_tree), and the app's hooks,
 * set by UXGtkDriver through ux_gtk_set_status_hooks, fire a picked item, answer whether a primary
 * click shows the menu (ItemIsMenu: a menu and no onClick), push the menu again when the host is about
 * to show it or asks for its layout (so changes made to the menu's items in place show), and say
 * whether the host's primary click belongs to the item (Activate).  Calls arrive on the main thread:
 * GDBus dispatches them from the default main context the run loop iterates. */
#define UXGTK_MAX_TRAY 16

typedef struct UxTrayNode
    {
    int parent; /* index of the parent node in the flat list, or -1 for a top-level item */
    int flags;  /* 1 separator, 2 disabled, 4 checkable, 8 checked, 16 submenu */
    char* label;
    } UxTrayNode;

typedef struct UxTrayItem
    {
    int used;
    int shown;
    unsigned* px; /* copy of the picture: pw*ph 0xAARRGGBB words */
    int pw, ph;
    char* badge;
    char* tip;
    char* label;
    char path[48];     /* the StatusNotifierItem object path */
    char menuPath[48]; /* the DBusMenu object path */
    guint sniReg;      /* register_object ids (0: none) */
    guint menuReg;
    UxTrayNode* nodes; /* the menu as last pushed, pre-order; DBusMenu id = index + 1, root 0 */
    int nnodes;
    guint revision; /* DBusMenu revision, grows each time the layout changes */
    } UxTrayItem;

static UxTrayItem gTray[UXGTK_MAX_TRAY];
static GDBusConnection* gTrayBus = NULL;
static int gTrayBusTried = 0;
static guint gTrayWatch = 0;
static int gTrayWatcherPresent = 0;
static GDBusNodeInfo* gTraySniInfo = NULL;
static GDBusNodeInfo* gTrayMenuInfo = NULL;
static void (*gTrayClickFn)(int id, int button) = NULL;
static void (*gTrayPickFn)(int id, int index) = NULL;
static void (*gTrayAskFn)(int id) = NULL;
static int (*gTrayIsMenuFn)(int id) = NULL;
static int gTrayInRebuild = 0; /* the app is pushing its tree because we asked: no signal */

static const char* const gTraySniXml =
    "<node>"
    "<interface name='org.kde.StatusNotifierItem'>"
    "<property name='Category' type='s' access='read'/>"
    "<property name='Id' type='s' access='read'/>"
    "<property name='Title' type='s' access='read'/>"
    "<property name='Status' type='s' access='read'/>"
    "<property name='WindowId' type='i' access='read'/>"
    "<property name='IconThemePath' type='s' access='read'/>"
    "<property name='Menu' type='o' access='read'/>"
    "<property name='ItemIsMenu' type='b' access='read'/>"
    "<property name='IconName' type='s' access='read'/>"
    "<property name='IconPixmap' type='a(iiay)' access='read'/>"
    "<property name='OverlayIconName' type='s' access='read'/>"
    "<property name='OverlayIconPixmap' type='a(iiay)' access='read'/>"
    "<property name='AttentionIconName' type='s' access='read'/>"
    "<property name='AttentionIconPixmap' type='a(iiay)' access='read'/>"
    "<property name='AttentionMovieName' type='s' access='read'/>"
    "<property name='ToolTip' type='(sa(iiay)ss)' access='read'/>"
    "<method name='ContextMenu'><arg name='x' type='i' direction='in'/><arg name='y' type='i' direction='in'/></method>"
    "<method name='Activate'><arg name='x' type='i' direction='in'/><arg name='y' type='i' direction='in'/></method>"
    "<method name='SecondaryActivate'><arg name='x' type='i' direction='in'/><arg name='y' type='i' direction='in'/></method>"
    "<method name='Scroll'><arg name='delta' type='i' direction='in'/><arg name='orientation' type='s' direction='in'/></method>"
    "<signal name='NewTitle'/>"
    "<signal name='NewIcon'/>"
    "<signal name='NewAttentionIcon'/>"
    "<signal name='NewOverlayIcon'/>"
    "<signal name='NewToolTip'/>"
    "<signal name='NewStatus'><arg name='status' type='s'/></signal>"
    "</interface>"
    "</node>";

static const char* const gTrayMenuXml =
    "<node>"
    "<interface name='com.canonical.dbusmenu'>"
    "<property name='Version' type='u' access='read'/>"
    "<property name='TextDirection' type='s' access='read'/>"
    "<property name='Status' type='s' access='read'/>"
    "<property name='IconThemePath' type='as' access='read'/>"
    "<method name='GetLayout'>"
    "<arg name='parentId' type='i' direction='in'/><arg name='recursionDepth' type='i' direction='in'/>"
    "<arg name='propertyNames' type='as' direction='in'/>"
    "<arg name='revision' type='u' direction='out'/><arg name='layout' type='(ia{sv}av)' direction='out'/>"
    "</method>"
    "<method name='GetGroupProperties'>"
    "<arg name='ids' type='ai' direction='in'/><arg name='propertyNames' type='as' direction='in'/>"
    "<arg name='properties' type='a(ia{sv})' direction='out'/>"
    "</method>"
    "<method name='GetProperty'>"
    "<arg name='id' type='i' direction='in'/><arg name='name' type='s' direction='in'/>"
    "<arg name='value' type='v' direction='out'/>"
    "</method>"
    "<method name='Event'>"
    "<arg name='id' type='i' direction='in'/><arg name='eventId' type='s' direction='in'/>"
    "<arg name='data' type='v' direction='in'/><arg name='timestamp' type='u' direction='in'/>"
    "</method>"
    "<method name='EventGroup'>"
    "<arg name='events' type='a(isvu)' direction='in'/>"
    "</method>"
    "<method name='AboutToShow'>"
    "<arg name='id' type='i' direction='in'/><arg name='needUpdate' type='b' direction='out'/>"
    "</method>"
    "<method name='AboutToShowGroup'>"
    "<arg name='ids' type='ai' direction='in'/><arg name='updatesNeeded' type='ai' direction='out'/>"
    "<arg name='idErrors' type='ai' direction='out'/>"
    "</method>"
    "<signal name='ItemsPropertiesUpdated'>"
    "<arg name='updatedProps' type='a(ia{sv})'/><arg name='removedProps' type='a(ia{as})'/>"
    "</signal>"
    "<signal name='LayoutUpdated'><arg name='revision' type='u'/><arg name='parent' type='i'/></signal>"
    "<signal name='ItemActivationRequested'><arg name='id' type='i'/><arg name='timestamp' type='u'/></signal>"
    "</interface>"
    "</node>";

static UxTrayItem* tray_item(int id)
    {
    if (id <= 0 || id >= UXGTK_MAX_TRAY || !gTray[id].used)
        return NULL;
    return &gTray[id];
    }

/* The icon as a StatusNotifierItem IconPixmap: a(iiay), each pixel ARGB32 in network byte order
 * (0xAARRGGBB in memory, so the bytes go A, R, G, B). */
static GVariant* tray_pixmap_variant(const UxTrayItem* it)
    {
    GVariantBuilder b;
    g_variant_builder_init(&b, G_VARIANT_TYPE("a(iiay)"));
    if (it->px && it->pw > 0 && it->ph > 0)
        {
        gsize np = (gsize)it->pw * (gsize)it->ph;
        guint8* bytes = g_malloc(np * 4);
        for (gsize i = 0; i < np; i++)
            {
            guint32 v = it->px[i];
            bytes[4 * i + 0] = (guint8)(v >> 24);
            bytes[4 * i + 1] = (guint8)(v >> 16);
            bytes[4 * i + 2] = (guint8)(v >> 8);
            bytes[4 * i + 3] = (guint8)v;
            }
        GVariant* data = g_variant_new_from_data(G_VARIANT_TYPE("ay"), bytes, np * 4, TRUE, g_free, bytes);
        g_variant_builder_add(&b, "(ii@ay)", it->pw, it->ph, data);
        }
    return g_variant_builder_end(&b);
    }

static const char* tray_title(const UxTrayItem* it)
    {
    if (it->label && it->label[0])
        return it->label;
    if (it->tip && it->tip[0])
        return it->tip;
    if (it->badge && it->badge[0])
        return it->badge;
    return "";
    }

/* ToolTip text: the tooltip (the label where there is none), then the badge in brackets, as Windows
 * puts the count after the tooltip. */
static char* tray_tip_text(const UxTrayItem* it)
    {
    const char* base = (it->tip && it->tip[0]) ? it->tip : ((it->label && it->label[0]) ? it->label : "");
    const char* badge = (it->badge && it->badge[0]) ? it->badge : "";
    if (!badge[0])
        return g_strdup(base);
    if (!base[0])
        return g_strdup(badge);
    return g_strdup_printf("%s (%s)", base, badge);
    }

static GVariant* tray_tooltip(const UxTrayItem* it)
    {
    char* text = tray_tip_text(it);
    GVariant* tip = g_variant_new("(s@a(iiay)ss)", "", tray_pixmap_variant(it), tray_title(it), text);
    g_free(text);
    return tip;
    }

static void tray_emit(UxTrayItem* it, const char* iface, const char* name, GVariant* params)
    {
    if (!gTrayBus || !it->used)
        return;
    g_dbus_connection_emit_signal(gTrayBus, NULL, it->path, iface, name, params, NULL);
    }

/* org.freedesktop.DBus.Properties.PropertiesChanged: the changed StatusNotifierItem properties. */
static void tray_changed(UxTrayItem* it, GVariantBuilder* d)
    {
    if (!gTrayBus || !it->used)
        return;
    GVariant* params = g_variant_new("(s@a{sv}@as)", "org.kde.StatusNotifierItem", g_variant_builder_end(d),
                                     g_variant_new_strv(NULL, 0));
    g_dbus_connection_emit_signal(gTrayBus, NULL, it->path, "org.freedesktop.DBus.Properties", "PropertiesChanged", params, NULL);
    }

static void tray_emit_menu(UxTrayItem* it, const char* name, GVariant* params)
    {
    if (!gTrayBus || !it->used)
        return;
    g_dbus_connection_emit_signal(gTrayBus, NULL, it->menuPath, "com.canonical.dbusmenu", name, params, NULL);
    }

static GVariant* tray_sni_get_prop(GDBusConnection* conn, const char* sender, const char* path, const char* iface,
                                   const char* prop, GError** error, gpointer ud)
    {
    (void)conn;
    (void)sender;
    (void)path;
    (void)iface;
    (void)error;
    UxTrayItem* it = (UxTrayItem*)ud;
    int id = (int)(it - gTray);
    if (g_str_equal(prop, "Category"))
        return g_variant_new_string("ApplicationStatus");
    if (g_str_equal(prop, "Id"))
        {
        char buf[128];
        const char* base = g_get_prgname();
        if (!base || !base[0])
            base = "uxkit";
        if (id == 1)
            snprintf(buf, sizeof buf, "%s", base);
        else
            snprintf(buf, sizeof buf, "%s-%d", base, id);
        return g_variant_new_string(buf);
        }
    if (g_str_equal(prop, "Title"))
        return g_variant_new_string(tray_title(it));
    if (g_str_equal(prop, "Status"))
        return g_variant_new_string(it->shown ? "Active" : "Passive");
    if (g_str_equal(prop, "WindowId"))
        return g_variant_new_int32(0);
    if (g_str_equal(prop, "IconThemePath"))
        return g_variant_new_string("");
    if (g_str_equal(prop, "Menu"))
        return g_variant_new_object_path(it->nnodes > 0 ? it->menuPath : "/");
    if (g_str_equal(prop, "ItemIsMenu"))
        return g_variant_new_boolean(gTrayIsMenuFn ? gTrayIsMenuFn(id) != 0 : FALSE);
    if (g_str_equal(prop, "IconName") || g_str_equal(prop, "OverlayIconName") || g_str_equal(prop, "AttentionIconName")
        || g_str_equal(prop, "AttentionMovieName"))
        return g_variant_new_string("");
    if (g_str_equal(prop, "IconPixmap"))
        return tray_pixmap_variant(it);
    if (g_str_equal(prop, "OverlayIconPixmap") || g_str_equal(prop, "AttentionIconPixmap"))
        return g_variant_new_array(G_VARIANT_TYPE("(iiay)"), NULL, 0);
    if (g_str_equal(prop, "ToolTip"))
        return tray_tooltip(it);
    return NULL;
    }

static void tray_sni_call(GDBusConnection* conn, const char* sender, const char* path, const char* iface,
                          const char* method, GVariant* params, GDBusMethodInvocation* inv, gpointer ud)
    {
    (void)conn;
    (void)sender;
    (void)path;
    (void)iface;
    (void)params;
    UxTrayItem* it = (UxTrayItem*)ud;
    int id = (int)(it - gTray);
    int button = -1;
    if (g_str_equal(method, "Activate") || g_str_equal(method, "SecondaryActivate"))
        button = 0; /* the item's action: onClick, else the menu or the reopen, as a primary click */
    else if (g_str_equal(method, "ContextMenu"))
        button = 1;
    /* Scroll: nothing to scroll in a status item */
    g_dbus_method_invocation_return_value(inv, NULL); /* reply first: the handler may remove the item */
    if (button >= 0 && gTrayClickFn)
        gTrayClickFn(id, button);
    }

static const GDBusInterfaceVTable gTraySniVtable = { .method_call = tray_sni_call,
                                                     .get_property = tray_sni_get_prop,
                                                     .set_property = NULL };

/* ---- the DBusMenu side ---- */
static int tray_want(const char** names, int nnames, const char* name)
    {
    if (!names || nnames <= 0)
        return 1;
    for (int i = 0; i < nnames; i++)
        {
        if (names[i] && g_str_equal(names[i], name))
            return 1;
        }
    return 0;
    }

/* A DBusMenu label: '_' is the mnemonic marker, so a literal one is doubled. */
static char* tray_label(const char* s)
    {
    const char* p = s ? s : "";
    gsize n = 0;
    for (const char* q = p; *q; q++)
        n += (*q == '_') ? 2 : 1;
    char* out = g_malloc(n + 1);
    char* o = out;
    for (const char* q = p; *q; q++)
        {
        if (*q == '_')
            *o++ = '_';
        *o++ = *q;
        }
    *o = 0;
    return out;
    }

static void tray_menu_props(UxTrayItem* it, int idx, GVariantBuilder* b, const char** names, int nnames)
    {
    UxTrayNode* n = &it->nodes[idx];
    if (n->flags & 1)
        {
        if (tray_want(names, nnames, "type"))
            g_variant_builder_add(b, "{sv}", "type", g_variant_new_string("separator"));
        return;
        }
    if (tray_want(names, nnames, "label"))
        {
        char* lab = tray_label(n->label);
        g_variant_builder_add(b, "{sv}", "label", g_variant_new_string(lab));
        g_free(lab);
        }
    if (tray_want(names, nnames, "enabled"))
        g_variant_builder_add(b, "{sv}", "enabled", g_variant_new_boolean((n->flags & 2) == 0));
    if (tray_want(names, nnames, "visible"))
        g_variant_builder_add(b, "{sv}", "visible", g_variant_new_boolean(TRUE));
    if ((n->flags & (4 | 8)) != 0)
        {
        if (tray_want(names, nnames, "toggle-type"))
            g_variant_builder_add(b, "{sv}", "toggle-type", g_variant_new_string("checkmark"));
        if (tray_want(names, nnames, "toggle-state"))
            g_variant_builder_add(b, "{sv}", "toggle-state", g_variant_new_int32((n->flags & 8) ? 1 : 0));
        }
    if ((n->flags & 16) != 0 && tray_want(names, nnames, "children-display"))
        g_variant_builder_add(b, "{sv}", "children-display", g_variant_new_string("submenu"));
    }

static GVariant* tray_menu_node(UxTrayItem* it, int idx, int depth, const char** names, int nnames)
    {
    GVariantBuilder props;
    g_variant_builder_init(&props, G_VARIANT_TYPE("a{sv}"));
    tray_menu_props(it, idx, &props, names, nnames);
    GVariantBuilder kids;
    g_variant_builder_init(&kids, G_VARIANT_TYPE("av"));
    if (depth != 0)
        {
        int cd = depth < 0 ? -1 : depth - 1;
        for (int i = idx + 1; i < it->nnodes; i++)
            {
            if (it->nodes[i].parent == idx)
                g_variant_builder_add(&kids, "v", tray_menu_node(it, i, cd, names, nnames));
            }
        }
    return g_variant_new("(i@a{sv}@av)", idx + 1, g_variant_builder_end(&props), g_variant_builder_end(&kids));
    }

/* The layout of node parentId (0: the root) to depth: -1 all, 0 the node alone, n its children to n. */
static GVariant* tray_menu_layout(UxTrayItem* it, int parentId, int depth, const char** names, int nnames)
    {
    GVariantBuilder props;
    g_variant_builder_init(&props, G_VARIANT_TYPE("a{sv}"));
    GVariantBuilder kids;
    g_variant_builder_init(&kids, G_VARIANT_TYPE("av"));
    int pidx = parentId == 0 ? -1 : parentId - 1;
    if (pidx == -1 || (pidx >= 0 && pidx < it->nnodes))
        {
        if (depth != 0)
            {
            int cd = depth < 0 ? -1 : depth - 1;
            for (int i = 0; i < it->nnodes; i++)
                {
                if (it->nodes[i].parent == pidx)
                    g_variant_builder_add(&kids, "v", tray_menu_node(it, i, cd, names, nnames));
                }
            }
        }
    return g_variant_new("(i@a{sv}@av)", parentId, g_variant_builder_end(&props), g_variant_builder_end(&kids));
    }

static void tray_nodes_free(UxTrayItem* it)
    {
    if (it->nodes)
        {
        for (int i = 0; i < it->nnodes; i++)
            g_free(it->nodes[i].label);
        g_free(it->nodes);
        }
    it->nodes = NULL;
    it->nnodes = 0;
    }

static int tray_nodes_same(const UxTrayItem* it, const UxTrayNode* nodes, int n)
    {
    if (n != it->nnodes)
        return 0;
    for (int i = 0; i < n; i++)
        {
        const char* a = nodes[i].label ? nodes[i].label : "";
        const char* b = it->nodes[i].label ? it->nodes[i].label : "";
        if (nodes[i].parent != it->nodes[i].parent || nodes[i].flags != it->nodes[i].flags || !g_str_equal(a, b))
            return 0;
        }
    return 1;
    }

/* Ask the app to push its menu again (it may have changed in place); 1 when the tree changed. */
static int tray_menu_refresh(int id)
    {
    UxTrayItem* it = tray_item(id);
    if (!it)
        return 0;
    guint rev = it->revision;
    if (gTrayAskFn)
        {
        gTrayInRebuild = 1;
        gTrayAskFn(id);
        gTrayInRebuild = 0;
        }
    it = tray_item(id);
    return it && it->revision != rev;
    }

static void tray_menu_fire(UxTrayItem* it, int nid, const char* evId)
    {
    int id = (int)(it - gTray);
    int idx = nid - 1;
    if (!g_str_equal(evId, "clicked") || idx < 0 || idx >= it->nnodes)
        return;
    UxTrayNode* n = &it->nodes[idx];
    if ((n->flags & (1 | 2 | 16)) != 0)
        return;
    if (gTrayPickFn)
        gTrayPickFn(id, idx);
    }

static void tray_menu_call(GDBusConnection* conn, const char* sender, const char* path, const char* iface,
                           const char* method, GVariant* params, GDBusMethodInvocation* inv, gpointer ud)
    {
    (void)conn;
    (void)sender;
    (void)path;
    (void)iface;
    UxTrayItem* it = (UxTrayItem*)ud;
    int id = (int)(it - gTray);
    if (g_str_equal(method, "GetLayout"))
        {
        gint32 parentId = 0, depth = -1;
        GVariant* namesV = NULL;
        g_variant_get(params, "(ii@as)", &parentId, &depth, &namesV);
        gsize nn = namesV ? g_variant_n_children(namesV) : 0;
        const char** names = nn > 0 ? g_new0(const char*, nn + 1) : NULL;
        for (gsize i = 0; i < nn; i++)
            g_variant_get_child(namesV, i, "&s", &names[i]); /* borrowed from namesV: it lives until the end */
        tray_menu_refresh(id);
        it = tray_item(id);
        if (!it)
            {
            if (namesV)
                g_variant_unref(namesV);
            g_free(names);
            GVariantBuilder ep, ek;
            g_variant_builder_init(&ep, G_VARIANT_TYPE("a{sv}"));
            g_variant_builder_init(&ek, G_VARIANT_TYPE("av"));
            GVariant* empty = g_variant_new("(i@a{sv}@av)", (gint32)0, g_variant_builder_end(&ep), g_variant_builder_end(&ek));
            g_dbus_method_invocation_return_value(inv, g_variant_new("(u@(ia{sv}av))", (guint32)0, empty));
            return;
            }
        GVariant* layout = tray_menu_layout(it, parentId, depth, names, (int)nn);
        guint rev = it->revision;
        if (namesV)
            g_variant_unref(namesV);
        g_free(names);
        g_dbus_method_invocation_return_value(inv, g_variant_new("(u@(ia{sv}av))", rev, layout));
        return;
        }
    if (g_str_equal(method, "GetGroupProperties"))
        {
        GVariant* idsV = NULL;
        GVariant* namesV = NULL;
        g_variant_get(params, "(@ai@as)", &idsV, &namesV);
        gsize nn = namesV ? g_variant_n_children(namesV) : 0;
        const char** names = nn > 0 ? g_new0(const char*, nn + 1) : NULL;
        for (gsize i = 0; i < nn; i++)
            g_variant_get_child(namesV, i, "&s", &names[i]); /* borrowed from namesV: it lives until the end */
        tray_menu_refresh(id);
        it = tray_item(id);
        GVariantBuilder out;
        g_variant_builder_init(&out, G_VARIANT_TYPE("a(ia{sv})"));
        if (it)
            {
            gsize nids = idsV ? g_variant_n_children(idsV) : 0;
            if (nids == 0)
                {
                for (int i = 0; i < it->nnodes; i++)
                    {
                    GVariantBuilder pb;
                    g_variant_builder_init(&pb, G_VARIANT_TYPE("a{sv}"));
                    tray_menu_props(it, i, &pb, names, (int)nn);
                    g_variant_builder_add(&out, "(i@a{sv})", i + 1, g_variant_builder_end(&pb));
                    }
                }
            else
                {
                for (gsize k = 0; k < nids; k++)
                    {
                    gint32 nid = 0;
                    g_variant_get_child(idsV, k, "i", &nid);
                    if (nid == 0)
                        {
                        GVariantBuilder pb;
                        g_variant_builder_init(&pb, G_VARIANT_TYPE("a{sv}"));
                        g_variant_builder_add(&out, "(i@a{sv})", nid, g_variant_builder_end(&pb));
                        }
                    else if (nid > 0 && nid <= it->nnodes)
                        {
                        GVariantBuilder pb;
                        g_variant_builder_init(&pb, G_VARIANT_TYPE("a{sv}"));
                        tray_menu_props(it, nid - 1, &pb, names, (int)nn);
                        g_variant_builder_add(&out, "(i@a{sv})", nid, g_variant_builder_end(&pb));
                        }
                    }
                }
            }
        if (idsV)
            g_variant_unref(idsV);
        if (namesV)
            g_variant_unref(namesV);
        g_free(names);
        g_dbus_method_invocation_return_value(inv, g_variant_new("(@a(ia{sv}))", g_variant_builder_end(&out)));
        return;
        }
    if (g_str_equal(method, "GetProperty"))
        {
        gint32 nid = 0;
        const char* pname = NULL;
        g_variant_get(params, "(i&s)", &nid, &pname);
        GVariant* val = NULL;
        if (nid > 0 && nid <= it->nnodes)
            {
            GVariantBuilder pb;
            g_variant_builder_init(&pb, G_VARIANT_TYPE("a{sv}"));
            const char* one[1] = { pname };
            tray_menu_props(it, nid - 1, &pb, one, 1);
            GVariant* d = g_variant_builder_end(&pb);
            val = g_variant_lookup_value(d, pname, NULL);
            g_variant_unref(g_variant_ref_sink(d));
            }
        if (!val)
            {
            g_dbus_method_invocation_return_dbus_error(inv, "com.canonical.dbusmenu.Error", "no such property");
            return;
            }
        GVariant* boxed = g_variant_new_variant(val);
        g_dbus_method_invocation_return_value(inv, g_variant_new_tuple(&boxed, 1));
        return;
        }
    if (g_str_equal(method, "Event"))
        {
        gint32 nid = 0;
        const char* evId = NULL;
        GVariant* data = NULL;
        guint32 ts = 0;
        g_variant_get(params, "(i&svu)", &nid, &evId, &data, &ts);
        if (data)
            g_variant_unref(data);
        g_dbus_method_invocation_return_value(inv, NULL); /* reply first: the handler may remove the item */
        tray_menu_fire(it, nid, evId);
        return;
        }
    if (g_str_equal(method, "EventGroup"))
        {
        GVariant* evs = NULL;
        g_variant_get(params, "(@a(isvu))", &evs);
        g_dbus_method_invocation_return_value(inv, NULL);
        if (evs)
            {
            gsize n = g_variant_n_children(evs);
            for (gsize i = 0; i < n; i++)
                {
                GVariant* e = g_variant_get_child_value(evs, i);
                gint32 nid = 0;
                const char* evId = NULL;
                GVariant* data = NULL;
                guint32 ts = 0;
                g_variant_get(e, "(i&svu)", &nid, &evId, &data, &ts);
                if (data)
                    g_variant_unref(data);
                g_variant_unref(e);
                tray_menu_fire(it, nid, evId);
                }
            g_variant_unref(evs);
            }
        return;
        }
    if (g_str_equal(method, "AboutToShow"))
        {
        gint32 nid = 0;
        g_variant_get(params, "(i)", &nid);
        int changed = tray_menu_refresh(id);
        GVariant* r = g_variant_new_boolean(changed);
        g_dbus_method_invocation_return_value(inv, g_variant_new_tuple(&r, 1));
        return;
        }
    if (g_str_equal(method, "AboutToShowGroup"))
        {
        GVariant* idsV = NULL;
        g_variant_get(params, "(@ai)", &idsV);
        int changed = tray_menu_refresh(id);
        it = tray_item(id);
        int nn = it ? it->nnodes : 0;
        GVariantBuilder upd, errs;
        g_variant_builder_init(&upd, G_VARIANT_TYPE("ai"));
        g_variant_builder_init(&errs, G_VARIANT_TYPE("ai"));
        gsize nids = idsV ? g_variant_n_children(idsV) : 0;
        for (gsize i = 0; i < nids; i++)
            {
            gint32 nid = 0;
            g_variant_get_child(idsV, i, "i", &nid);
            if (nid == 0 || (nid > 0 && nid <= nn))
                {
                if (changed)
                    g_variant_builder_add(&upd, "i", nid);
                }
            else
                g_variant_builder_add(&errs, "i", nid);
            }
        if (idsV)
            g_variant_unref(idsV);
        g_dbus_method_invocation_return_value(inv, g_variant_new("(@ai@ai)", g_variant_builder_end(&upd),
                                                                 g_variant_builder_end(&errs)));
        return;
        }
    g_dbus_method_invocation_return_dbus_error(inv, "org.freedesktop.DBus.Error.UnknownMethod", "no such method");
    }

static GVariant* tray_menu_get_prop(GDBusConnection* conn, const char* sender, const char* path, const char* iface,
                                    const char* prop, GError** error, gpointer ud)
    {
    (void)conn;
    (void)sender;
    (void)path;
    (void)iface;
    (void)error;
    (void)ud;
    if (g_str_equal(prop, "Version"))
        return g_variant_new_uint32(3);
    if (g_str_equal(prop, "TextDirection"))
        return g_variant_new_string("ltr");
    if (g_str_equal(prop, "Status"))
        return g_variant_new_string("normal");
    if (g_str_equal(prop, "IconThemePath"))
        return g_variant_new_strv(NULL, 0);
    return NULL;
    }

static const GDBusInterfaceVTable gTrayMenuVtable = { .method_call = tray_menu_call,
                                                      .get_property = tray_menu_get_prop,
                                                      .set_property = NULL };

static void tray_register(UxTrayItem* it);

static void tray_watcher_appeared(GDBusConnection* conn, const char* name, const char* owner, gpointer ud)
    {
    (void)conn;
    (void)name;
    (void)owner;
    (void)ud;
    gTrayWatcherPresent = 1;
    for (int i = 1; i < UXGTK_MAX_TRAY; i++)
        {
        if (gTray[i].used)
            tray_register(&gTray[i]);
        }
    }

static void tray_watcher_vanished(GDBusConnection* conn, const char* name, gpointer ud)
    {
    (void)conn;
    (void)name;
    (void)ud;
    gTrayWatcherPresent = 0;
    }

static void tray_register(UxTrayItem* it)
    {
    if (!gTrayBus || !it->used)
        return;
    g_dbus_connection_call(gTrayBus, "org.kde.StatusNotifierWatcher", "/StatusNotifierWatcher", "org.kde.StatusNotifierWatcher",
                           "RegisterStatusNotifierItem", g_variant_new("(s)", it->path), NULL, G_DBUS_CALL_FLAGS_NONE, 2000, NULL,
                           NULL, NULL);
    }

/* The session bus, once; NULL where there is none (no DBUS_SESSION_BUS_ADDRESS, or it refuses). */
static GDBusConnection* tray_bus(void)
    {
    if (!gTrayBusTried)
        {
        gTrayBusTried = 1;
        GError* err = NULL;
        gTrayBus = g_bus_get_sync(G_BUS_TYPE_SESSION, NULL, &err);
        if (err)
            g_error_free(err);
        if (gTrayBus)
            {
            g_dbus_connection_set_exit_on_close(gTrayBus, FALSE);
            gTraySniInfo = g_dbus_node_info_new_for_xml(gTraySniXml, NULL);
            gTrayMenuInfo = g_dbus_node_info_new_for_xml(gTrayMenuXml, NULL);
            gTrayWatch = g_bus_watch_name_on_connection(gTrayBus, "org.kde.StatusNotifierWatcher", G_BUS_NAME_WATCHER_FLAGS_NONE,
                                                        tray_watcher_appeared, tray_watcher_vanished, NULL, NULL);
            }
        }
    return gTrayBus;
    }

void ux_gtk_set_status_hooks(void* click, void* pick, void* ask, void* ismenu)
    {
    gTrayClickFn = (void (*)(int, int))click;
    gTrayPickFn = (void (*)(int, int))pick;
    gTrayAskFn = (void (*)(int))ask;
    gTrayIsMenuFn = (int (*)(int))ismenu;
    }

int ux_gtk_status_create(void)
    {
    if (!tray_bus())
        return 0;
    for (int i = 1; i < UXGTK_MAX_TRAY; i++)
        {
        UxTrayItem* it = &gTray[i];
        if (it->used)
            continue;
        memset(it, 0, sizeof *it);
        it->used = 1;
        it->shown = 1;
        if (i == 1)
            {
            snprintf(it->path, sizeof it->path, "%s", "/StatusNotifierItem");
            snprintf(it->menuPath, sizeof it->menuPath, "%s", "/MenuBar");
            }
        else
            {
            snprintf(it->path, sizeof it->path, "/StatusNotifierItem/%d", i);
            snprintf(it->menuPath, sizeof it->menuPath, "/MenuBar/%d", i);
            }
        GError* err = NULL;
        it->sniReg = g_dbus_connection_register_object(gTrayBus, it->path, gTraySniInfo->interfaces[0], &gTraySniVtable, it, NULL, &err);
        if (!it->sniReg)
            {
            if (err)
                g_error_free(err);
            it->used = 0;
            return 0;
            }
        it->menuReg = g_dbus_connection_register_object(gTrayBus, it->menuPath, gTrayMenuInfo->interfaces[0], &gTrayMenuVtable, it, NULL, &err);
        if (!it->menuReg)
            {
            if (err)
                g_error_free(err);
            g_dbus_connection_unregister_object(gTrayBus, it->sniReg);
            it->sniReg = 0;
            it->used = 0;
            return 0;
            }
        if (gTrayWatcherPresent)
            tray_register(it);
        return i;
        }
    return 0;
    }

void ux_gtk_status_image(int id, const unsigned* px, int w, int h, int tmpl)
    {
    (void)tmpl; /* there is no template picture in StatusNotifierItem: the pixels show as given */
    UxTrayItem* it = tray_item(id);
    if (!it || !px || w <= 0 || h <= 0)
        return;
    unsigned* copy = g_malloc((gsize)w * (gsize)h * sizeof(unsigned));
    memcpy(copy, px, (gsize)w * (gsize)h * sizeof(unsigned));
    g_free(it->px);
    it->px = copy;
    it->pw = w;
    it->ph = h;
    if (gTrayBus)
        {
        GVariantBuilder d;
        g_variant_builder_init(&d, G_VARIANT_TYPE("a{sv}"));
        g_variant_builder_add(&d, "{sv}", "IconPixmap", tray_pixmap_variant(it));
        g_variant_builder_add(&d, "{sv}", "ToolTip", tray_tooltip(it));
        tray_changed(it, &d);
        tray_emit(it, "org.kde.StatusNotifierItem", "NewIcon", NULL);
        tray_emit(it, "org.kde.StatusNotifierItem", "NewToolTip", NULL);
        }
    }

/* The words (badge, tooltip, label) changed: ToolTip and Title follow, with NewToolTip and NewTitle. */
static void tray_words_changed(UxTrayItem* it, const char* oldTitle)
    {
    if (!gTrayBus)
        return;
    GVariantBuilder d;
    g_variant_builder_init(&d, G_VARIANT_TYPE("a{sv}"));
    g_variant_builder_add(&d, "{sv}", "ToolTip", tray_tooltip(it));
    g_variant_builder_add(&d, "{sv}", "Title", g_variant_new_string(tray_title(it)));
    tray_changed(it, &d);
    tray_emit(it, "org.kde.StatusNotifierItem", "NewToolTip", NULL);
    if (!g_str_equal(oldTitle ? oldTitle : "", tray_title(it)))
        tray_emit(it, "org.kde.StatusNotifierItem", "NewTitle", NULL);
    }

void ux_gtk_status_title(int id, const char* title)
    {
    UxTrayItem* it = tray_item(id);
    if (!it)
        return;
    char* copy = g_strdup(title ? title : "");
    if (it->badge && g_str_equal(it->badge, copy))
        {
        g_free(copy);
        return;
        }
    char* oldTitle = g_strdup(tray_title(it));
    g_free(it->badge);
    it->badge = copy;
    tray_words_changed(it, oldTitle);
    g_free(oldTitle);
    }

void ux_gtk_status_tooltip(int id, const char* tip)
    {
    UxTrayItem* it = tray_item(id);
    if (!it)
        return;
    char* copy = g_strdup(tip ? tip : "");
    if (it->tip && g_str_equal(it->tip, copy))
        {
        g_free(copy);
        return;
        }
    char* oldTitle = g_strdup(tray_title(it));
    g_free(it->tip);
    it->tip = copy;
    tray_words_changed(it, oldTitle);
    g_free(oldTitle);
    }

void ux_gtk_status_label(int id, const char* label)
    {
    UxTrayItem* it = tray_item(id);
    if (!it)
        return;
    char* copy = g_strdup(label ? label : "");
    if (it->label && g_str_equal(it->label, copy))
        {
        g_free(copy);
        return;
        }
    char* oldTitle = g_strdup(tray_title(it));
    g_free(it->label);
    it->label = copy;
    tray_words_changed(it, oldTitle);
    g_free(oldTitle);
    }

void ux_gtk_status_visible(int id, int on)
    {
    UxTrayItem* it = tray_item(id);
    if (!it)
        return;
    on = on != 0;
    if (it->shown == on)
        return;
    it->shown = on;
    if (gTrayBus)
        {
        GVariantBuilder d;
        g_variant_builder_init(&d, G_VARIANT_TYPE("a{sv}"));
        g_variant_builder_add(&d, "{sv}", "Status", g_variant_new_string(on ? "Active" : "Passive"));
        tray_changed(it, &d);
        tray_emit(it, "org.kde.StatusNotifierItem", "NewStatus", g_variant_new("(s)", on ? "Active" : "Passive"));
        }
    }

/* Replace the item's menu with the flat pre-order list the app pushed (DBusMenu id = index + 1). */
void ux_gtk_status_menu_tree(int id, const int* parents, const char** titles, const int* flags, int n)
    {
    UxTrayItem* it = tray_item(id);
    if (!it)
        return;
    if (n < 0)
        n = 0;
    UxTrayNode* nodes = n > 0 ? g_new0(UxTrayNode, n) : NULL;
    for (int i = 0; i < n; i++)
        {
        nodes[i].parent = parents ? parents[i] : -1;
        nodes[i].flags = flags ? flags[i] : 0;
        nodes[i].label = g_strdup((titles && titles[i]) ? titles[i] : "");
        }
    int had = it->nnodes;
    int changed = !tray_nodes_same(it, nodes, n);
    if (changed)
        {
        tray_nodes_free(it);
        it->nodes = nodes;
        it->nnodes = n;
        it->revision++;
        }
    else
        {
        for (int i = 0; i < n; i++)
            g_free(nodes[i].label);
        g_free(nodes);
        }
    if (changed && !gTrayInRebuild && gTrayBus)
        {
        if ((had == 0) != (n == 0))
            {
            GVariantBuilder d;
            g_variant_builder_init(&d, G_VARIANT_TYPE("a{sv}"));
            g_variant_builder_add(&d, "{sv}", "Menu", g_variant_new_object_path(n > 0 ? it->menuPath : "/"));
            g_variant_builder_add(&d, "{sv}", "ItemIsMenu",
                                  g_variant_new_boolean(gTrayIsMenuFn ? gTrayIsMenuFn(id) != 0 : FALSE));
            tray_changed(it, &d);
            }
        tray_emit_menu(it, "LayoutUpdated", g_variant_new("(ui)", it->revision, 0));
        }
    }

void ux_gtk_status_remove(int id)
    {
    UxTrayItem* it = tray_item(id);
    if (!it)
        return;
    if (gTrayBus)
        {
        if (it->sniReg)
            g_dbus_connection_unregister_object(gTrayBus, it->sniReg);
        if (it->menuReg)
            g_dbus_connection_unregister_object(gTrayBus, it->menuReg);
        }
    tray_nodes_free(it);
    g_free(it->px);
    g_free(it->badge);
    g_free(it->tip);
    g_free(it->label);
    memset(it, 0, sizeof *it);
    }

/* For tests: a primary or secondary click as the tray host delivers it (Activate / ContextMenu). */
int ux_gtk_test_status_click(int id, int button)
    {
    if (!tray_item(id) || !gTrayClickFn)
        return 0;
    gTrayClickFn(id, button);
    return 1;
    }

/* For tests: what the item holds: "shown|badge|tooltip|label|WxH|menu-path". 0 when there is none. */
int ux_gtk_test_status_info(int id, char* out, int cap)
    {
    UxTrayItem* it = tray_item(id);
    if (!it || cap <= 0)
        return 0;
    snprintf(out, (size_t)cap, "%d|%s|%s|%s|%dx%d|%s", it->shown ? 1 : 0, it->badge ? it->badge : "", it->tip ? it->tip : "",
             it->label ? it->label : "", it->pw, it->ph, it->nnodes > 0 ? it->menuPath : "/");
    return 1;
    }

void ux_gtk_window_set_title(int handle, const char* s)
    {
    gtk_window_set_title(gWin[handle], s);
    }
void ux_gtk_window_front(int handle)
    {
    gtk_window_present(gWin[handle]);
    }
/* UXWindow.minimize/zoom/restore: 0 normal, 1 minimised, 2 maximised.  GTK 4 can ask the window manager to
   minimise but cannot read the state back portably (minimising is the compositor's), so the state last
   asked for is kept for minimised; maximised is read from the window. */
static int gWinState[UXGTK_MAXW];
void ux_gtk_window_set_state(int handle, int state)
    {
    if (handle <= 0 || handle >= UXGTK_MAXW || !gWin[handle])
        return;
    gWinState[handle] = state;
    if (state == 1)
        gtk_window_minimize(gWin[handle]);
    else
        {
        if (state == 2)
            gtk_window_maximize(gWin[handle]);
        else
            gtk_window_unmaximize(gWin[handle]);
        gtk_window_present(gWin[handle]);
        }
    ux_gtk_pump();
    }
/* UXWindow.setFullScreen: GTK's fullscreen; whether it is (gWinFS above). */
void ux_gtk_window_set_fullscreen(int handle, int on)
    {
    if (handle <= 0 || handle >= UXGTK_MAXW || !gWin[handle])
        return;
    gWinFS[handle] = on;
    if (on)
        gtk_window_fullscreen(gWin[handle]);
    else
        gtk_window_unfullscreen(gWin[handle]);
    ux_gtk_pump();
    }
int ux_gtk_window_fullscreen(int handle)
    {
    if (handle <= 0 || handle >= UXGTK_MAXW || !gWin[handle])
        return 0;
    return gWinFS[handle];
    }
int ux_gtk_window_state(int handle)
    {
    if (handle <= 0 || handle >= UXGTK_MAXW || !gWin[handle])
        return 0;
    if (gWinState[handle] == 1)
        return 1;
    return gtk_window_is_maximized(gWin[handle]) || gWinState[handle] == 2 ? 2 : 0;
    }
/* UXWindow.hide/show: unmapped and mapped again, keeping the window and its widgets. */
void ux_gtk_window_set_visible(int handle, int on)
    {
    if (handle <= 0 || handle >= UXGTK_MAXW || !gWin[handle])
        return;
    gtk_widget_set_visible(GTK_WIDGET(gWin[handle]), on ? TRUE : FALSE);
    if (on)
        gtk_window_present(gWin[handle]);
    ux_gtk_pump();
    }
/* For tests: 1 when the window is mapped, 0 when not, -1 when there is no such window. */
int ux_gtk_test_window_visible(int handle)
    {
    if (handle <= 0 || handle >= UXGTK_MAXW || !gWin[handle])
        return -1;
    return gtk_widget_get_visible(GTK_WIDGET(gWin[handle])) ? 1 : 0;
    }
/* For tests: the close box pressed, as GTK asks the window. */
void ux_gtk_test_close_request(int handle)
    {
    if (handle <= 0 || handle >= UXGTK_MAXW || !gWin[handle])
        return;
    gboolean handled = FALSE;
    g_signal_emit_by_name(gWin[handle], "close-request", &handled);
    }
void ux_gtk_window_close(int handle)
    {
    if (!gWin[handle])
        return;
    gtk_window_destroy(gWin[handle]);
    for (int n = 0; n < UXGTK_MAXN; n++)
        {
        gCtl[handle][n] = NULL;
        gScroll[handle][n] = (GtkScrollRec){0};
        gInDoc[handle][n] = 0;
        }
    ux_gtk_gl_forget(handle);
    gWin[handle] = NULL;
    gMenuBar[handle] = NULL; /* the bar went with its window */
    gMenuBarH[handle] = 0;
    gFix[handle] = NULL;
    gArea[handle] = NULL;
    gContent[handle] = NULL;
    gtk_reset_slot(handle); /* the rest of the slot's state, so the handle can be reused */
    gLive--;
    ux_gtk_pump();
    }
void ux_gtk_window_invalidate(int handle)
    {
    if (gArea[handle])
        gtk_widget_queue_draw(gArea[handle]);
    for (int n = 0; n < UXGTK_MAXN; n++)
        if (gScroll[handle][n].area)
            gtk_widget_queue_draw(gScroll[handle][n].area); /* the scroll documents are surfaces too */
    }
void ux_gtk_content_geometry(int handle, int* w, int* h)
    {
    if (gWin[handle])
        {
        /* the window's size tracks a user's resize; the content is that less the menu bar */
        gtk_window_get_default_size(gWin[handle], w, h);
        *h = *h - gMenuBarH[handle];
        }
    else
        {
        *w = 0;
        *h = 0;
        }
    }
int ux_gtk_native_count(void)
    {
    return gLive;
    }

/* ── native controls ─────────────────────────────────────────────────────── */
static void park(int handle, int node, GtkWidget* w, int x, int y, int ww, int hh)
    {
    gtk_widget_set_size_request(w, ww, hh);
    g_object_set_data(G_OBJECT(w), "ux-handle", GINT_TO_POINTER(handle));
    g_object_set_data(G_OBJECT(w), "ux-node", GINT_TO_POINTER(node));
    gtk_fixed_put(gFix[handle], w, x, y);
    gCtl[handle][node] = w;
    }
static int hOf(GtkWidget* w)
    {
    return GPOINTER_TO_INT(g_object_get_data(G_OBJECT(w), "ux-handle"));
    }
static int nOf(GtkWidget* w)
    {
    return GPOINTER_TO_INT(g_object_get_data(G_OBJECT(w), "ux-node"));
    }

int ux_gtk_has_control(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    return gCtl[handle][node] != NULL;
    }

/* ── tooltips (UXViewDriver.toolTipsSync) ────────────────────────────────────────────────────────────
 * A window's tooltips, replaced as a set each time they change: a node with a native widget gets the
 * widget's own tooltip text; any other region is answered by query-tooltip on the window's drawing area
 * and on each native scroll view's drawing area (which paints a scrolled part of the tree over it).  The
 * pointer is taken into the window's drawing area's space, where the regions are, and the tip area set
 * to the region, so GTK asks again once the pointer leaves it. */
typedef struct { int x, y, w, h; char* t; } GtkTipRec;
static GtkTipRec* gTips[UXGTK_MAXW];
static int gTipN[UXGTK_MAXW], gTipCap[UXGTK_MAXW];
static char gTipCtl[UXGTK_MAXW][UXGTK_MAXN];
/* The words of the region at (x, y) in the window's drawing area's space, and that region; NULL = none. */
static const char* tip_at(int handle, double x, double y, GtkTipRec** rec)
    {
    for (int k = gTipN[handle] - 1; k >= 0; k--)
        {
        GtkTipRec* r = &gTips[handle][k];
        if (x >= r->x && x < r->x + r->w && y >= r->y && y < r->y + r->h)
            {
            if (rec)
                *rec = r;
            return r->t;
            }
        }
    return NULL;
    }
static gboolean on_query_tip(GtkWidget* w, int x, int y, gboolean kb, GtkTooltip* tip, gpointer ud)
    {
    int handle = GPOINTER_TO_INT(ud);
    if (kb || handle <= 0 || handle >= UXGTK_MAXW || !gArea[handle])
        return FALSE;
    graphene_point_t sp = GRAPHENE_POINT_INIT((float)x, (float)y), lp = sp;
    if (w != gArea[handle] && !gtk_widget_compute_point(w, gArea[handle], &sp, &lp))
        return FALSE;
    GtkTipRec* r = NULL;
    const char* t = tip_at(handle, lp.x, lp.y, &r);
    if (!t)
        return FALSE;
    gtk_tooltip_set_text(tip, t);
    graphene_point_t a = GRAPHENE_POINT_INIT((float)r->x, (float)r->y), b = a;
    if (w != gArea[handle])
        gtk_widget_compute_point(gArea[handle], w, &a, &b);
    GdkRectangle area = { (int)b.x, (int)b.y, r->w, r->h };
    gtk_tooltip_set_tip_area(tip, &area);
    return TRUE;
    }
static void tip_hook(int handle, GtkWidget* w)
    {
    if (!w || g_object_get_data(G_OBJECT(w), "ux-tip"))
        return;
    g_object_set_data(G_OBJECT(w), "ux-tip", GINT_TO_POINTER(1));
    gtk_widget_set_has_tooltip(w, TRUE);
    g_signal_connect(w, "query-tooltip", G_CALLBACK(on_query_tip), GINT_TO_POINTER(handle));
    }
void ux_gtk_tips_begin(int handle)
    {
    if (handle <= 0 || handle >= UXGTK_MAXW)
        return;
    for (int k = 0; k < gTipN[handle]; k++)
        free(gTips[handle][k].t);
    gTipN[handle] = 0;
    for (int i = 0; i < UXGTK_MAXN; i++)
        {
        if (gTipCtl[handle][i])
            {
            gTipCtl[handle][i] = 0;
            if (gCtl[handle][i])
                gtk_widget_set_tooltip_text(gCtl[handle][i], NULL);
            }
        if (gScroll[handle][i].area)
            tip_hook(handle, gScroll[handle][i].area);
        }
    tip_hook(handle, gArea[handle]);
    }
void ux_gtk_tip(int handle, int node, int x, int y, int w, int h, const char* text)
    {
    if (handle <= 0 || handle >= UXGTK_MAXW || !text || !*text)
        return;
    if (node >= 0 && node < UXGTK_MAXN && gCtl[handle][node])
        {
        gtk_widget_set_tooltip_text(gCtl[handle][node], text);
        gTipCtl[handle][node] = 1;
        return;
        }
    if (gTipN[handle] == gTipCap[handle])
        {
        gTipCap[handle] = gTipCap[handle] ? gTipCap[handle] * 2 : 16;
        gTips[handle] = realloc(gTips[handle], (size_t)gTipCap[handle] * sizeof(GtkTipRec));
        }
    gTips[handle][gTipN[handle]++] = (GtkTipRec){ x, y, w, h, strdup(text) };
    }
/* For tests: the regions now, one "x,y,w,h|words" per line; and what query-tooltip answers at (x, y). */
const char* ux_gtk_test_tip_rects(int handle)
    {
    static char buf[8192];
    buf[0] = 0;
    for (int k = 0; handle > 0 && handle < UXGTK_MAXW && k < gTipN[handle]; k++)
        {
        GtkTipRec* r = &gTips[handle][k];
        size_t n = strlen(buf);
        snprintf(buf + n, sizeof buf - n, "%d,%d,%d,%d|%s\n", r->x, r->y, r->w, r->h, r->t);
        }
    return buf;
    }
const char* ux_gtk_test_tip_at(int handle, int x, int y)
    {
    const char* t = handle > 0 && handle < UXGTK_MAXW ? tip_at(handle, x, y, NULL) : NULL;
    return t ? t : "";
    }
/* ...a native widget's own tooltip text, read back from the widget ("" when none). */
const char* ux_gtk_test_control_tip(int handle, int node)
    {
    if (handle <= 0 || handle >= UXGTK_MAXW || node < 0 || node >= UXGTK_MAXN || !gCtl[handle][node])
        return "";
    const char* t = gtk_widget_get_tooltip_text(gCtl[handle][node]);
    return t ? t : "";
    }

/* ── accessibility (UXView.setAccessibility*, UXWindow.syncAccessibility) ─────────────────────────
 * A native widget takes its item's label and description as accessible properties.  A drawn view or
 * a part of one is an invisible label (no pointer input) at its frame, made with the item's
 * accessible role; they are made again on every sync.  Announcements are GTK's own. */
static GPtrArray* gAccW[UXGTK_MAXW];
static char* gAccSaid;
static int gAccSaidN;
static GtkAccessibleRole gtk_acc_role(int role)
    {
    switch (role)
        {
        case 1: return GTK_ACCESSIBLE_ROLE_BUTTON;
        case 3: return GTK_ACCESSIBLE_ROLE_IMG;
        case 4: return GTK_ACCESSIBLE_ROLE_HEADING;
        case 5: return GTK_ACCESSIBLE_ROLE_ALERT;
        case 6: case 7: return GTK_ACCESSIBLE_ROLE_GROUP;
        default: return GTK_ACCESSIBLE_ROLE_LABEL;
        }
    }
void ux_gtk_acc_control(int handle, int node, const char* label, const char* hint, const char* value)
    {
    if (handle <= 0 || handle >= UXGTK_MAXW || node < 0 || node >= UXGTK_MAXN || !gCtl[handle][node])
        return;
    GtkAccessible* a = GTK_ACCESSIBLE(gCtl[handle][node]);
    if (label)
        gtk_accessible_update_property(a, GTK_ACCESSIBLE_PROPERTY_LABEL, label, -1);
    if (hint)
        gtk_accessible_update_property(a, GTK_ACCESSIBLE_PROPERTY_DESCRIPTION, hint, -1);
    if (value)
        gtk_accessible_update_property(a, GTK_ACCESSIBLE_PROPERTY_VALUE_TEXT, value, -1);
    }
void ux_gtk_acc_hide(int handle, int node)
    {
    if (handle > 0 && handle < UXGTK_MAXW && node >= 0 && node < UXGTK_MAXN && gCtl[handle][node])
        gtk_accessible_update_state(GTK_ACCESSIBLE(gCtl[handle][node]), GTK_ACCESSIBLE_STATE_HIDDEN, TRUE, -1);
    }
void ux_gtk_acc_begin(int handle)
    {
    if (handle <= 0 || handle >= UXGTK_MAXW || !gFix[handle])
        return;
    if (!gAccW[handle])
        gAccW[handle] = g_ptr_array_new();
    for (guint i = 0; i < gAccW[handle]->len; i++)
        gtk_fixed_remove(gFix[handle], GTK_WIDGET(g_ptr_array_index(gAccW[handle], i)));
    g_ptr_array_set_size(gAccW[handle], 0);
    }
void ux_gtk_acc_element(int handle, int x, int y, int w, int h, int role, const char* label, const char* hint, const char* value)
    {
    if (handle <= 0 || handle >= UXGTK_MAXW || !gFix[handle] || !gAccW[handle])
        return;
    GtkWidget* e = g_object_new(GTK_TYPE_LABEL, "accessible-role", gtk_acc_role(role), NULL);
    gtk_widget_set_opacity(e, 0.0);
    gtk_widget_set_can_target(e, FALSE);
    gtk_widget_set_size_request(e, w > 0 ? w : 1, h > 0 ? h : 1);
    GtkAccessible* a = GTK_ACCESSIBLE(e);
    if (label)
        gtk_accessible_update_property(a, GTK_ACCESSIBLE_PROPERTY_LABEL, label, -1);
    if (hint)
        gtk_accessible_update_property(a, GTK_ACCESSIBLE_PROPERTY_DESCRIPTION, hint, -1);
    if (value)
        gtk_accessible_update_property(a, GTK_ACCESSIBLE_PROPERTY_VALUE_TEXT, value, -1);
    if (role == 4)
        gtk_accessible_update_property(a, GTK_ACCESSIBLE_PROPERTY_LEVEL, 2, -1);
    g_object_set_data_full(G_OBJECT(e), "ux-acc-label", g_strdup(label ? label : ""), g_free);
    g_object_set_data(G_OBJECT(e), "ux-acc-role", GINT_TO_POINTER(role));
    gtk_fixed_put(gFix[handle], e, x, y);
    g_ptr_array_add(gAccW[handle], e);
    }
void ux_gtk_acc_end(int handle)
    {
    (void)handle;
    }
void ux_gtk_acc_announce(int handle, const char* text)
    {
    if (!text)
        return;
    g_free(gAccSaid);
    gAccSaid = g_strdup(text);
    gAccSaidN++;
    int h = handle;
    if (h <= 0 || h >= UXGTK_MAXW || !gWin[h])
        for (h = 1; h < UXGTK_MAXW && !gWin[h]; h++) {}
    if (h >= UXGTK_MAXW || !gWin[h])
        return;
    /* Only through a context that can announce: GTK calls the context's announce without checking it,
     * and the contexts other than AT-SPI's (macOS's, the test one) leave it NULL -- a crash, not a no-op.
     * Elsewhere the words are kept (above) but not spoken. */
    GtkATContext* ctx = gtk_accessible_get_at_context(GTK_ACCESSIBLE(gWin[h]));
    if (!ctx)
        return;
    int atspi = strcmp(G_OBJECT_TYPE_NAME(ctx), "GtkAtSpiContext") == 0;
    g_object_unref(ctx);
    if (atspi)
        gtk_accessible_announce(GTK_ACCESSIBLE(gWin[h]), text, GTK_ACCESSIBLE_ANNOUNCEMENT_PRIORITY_HIGH);
    }
/* Read-backs for a gate, checked against the accessible object itself (GTK's test checks): 1 when a
 * native widget's label (and description, when given) are what is expected. */
int ux_gtk_test_acc_control(int handle, int node, const char* label, const char* hint)
    {
    if (handle <= 0 || handle >= UXGTK_MAXW || node < 0 || node >= UXGTK_MAXN || !gCtl[handle][node])
        return 0;
    GtkAccessible* a = GTK_ACCESSIBLE(gCtl[handle][node]);
    char* e1 = gtk_test_accessible_check_property(a, GTK_ACCESSIBLE_PROPERTY_LABEL, label);
    char* e2 = hint ? gtk_test_accessible_check_property(a, GTK_ACCESSIBLE_PROPERTY_DESCRIPTION, hint) : NULL;
    int ok = !e1 && !e2;
    g_free(e1);
    g_free(e2);
    return ok;
    }
int ux_gtk_test_acc_count(int handle)
    {
    return handle > 0 && handle < UXGTK_MAXW && gAccW[handle] ? (int)gAccW[handle]->len : -1;
    }
/* the i-th drawn item as "role|label|x,y,w,h|ok": role the accessible role GTK reports (a heading 'h',
 * an alert 'a', a label 'l', a button 'b', a group 'g'), ok when its accessible label is its label */
int ux_gtk_test_acc_item(int handle, int i, char* out, int cap)
    {
    if (cap > 0)
        out[0] = 0;
    if (handle <= 0 || handle >= UXGTK_MAXW || !gAccW[handle] || i < 0 || i >= (int)gAccW[handle]->len)
        return 0;
    GtkWidget* e = GTK_WIDGET(g_ptr_array_index(gAccW[handle], (guint)i));
    GtkAccessibleRole r = gtk_accessible_get_accessible_role(GTK_ACCESSIBLE(e));
    char rc = r == GTK_ACCESSIBLE_ROLE_HEADING ? 'h' : r == GTK_ACCESSIBLE_ROLE_ALERT ? 'a' : r == GTK_ACCESSIBLE_ROLE_BUTTON ? 'b'
            : r == GTK_ACCESSIBLE_ROLE_GROUP ? 'g' : r == GTK_ACCESSIBLE_ROLE_LABEL ? 'l' : '?';
    const char* label = g_object_get_data(G_OBJECT(e), "ux-acc-label");
    char* err = gtk_test_accessible_check_property(GTK_ACCESSIBLE(e), GTK_ACCESSIBLE_PROPERTY_LABEL, label ? label : "");
    /* the place the fixed holds it at (its transform: the position call reads 0 before a layout) */
    float fx = 0, fy = 0;
    GskTransform* t = gtk_fixed_get_child_transform(gFix[handle], e);
    if (t)
        gsk_transform_to_translate(t, &fx, &fy);
    int w = 0, h = 0;
    gtk_widget_get_size_request(e, &w, &h);
    snprintf(out, (size_t)cap, "%c|%s|%d,%d,%d,%d|%s", rc, label ? label : "", (int)fx, (int)fy, w, h, err ? "MISMATCH" : "ok");
    g_free(err);
    return 1;
    }
int ux_gtk_test_acc_said(char* out, int cap)
    {
    if (cap > 0)
        out[0] = 0;
    if (gAccSaid)
        snprintf(out, (size_t)cap, "%s", gAccSaid);
    return gAccSaidN;
    }
void ux_gtk_set_control_frame(int handle, int node, int x, int y, int w, int h)
    {
    if (!UX_NODE_OK(handle, node)) return;
    GtkWidget* c = gCtl[handle][node];
    if (!c)
        return;
    gtk_widget_set_size_request(c, w, h);
    int sn = gInDoc[handle][node] - 1;
    if (sn >= 0 && gScroll[handle][sn].doc)
        gtk_fixed_move(GTK_FIXED(gScroll[handle][sn].doc), c, x - gScroll[handle][sn].docX, y - gScroll[handle][sn].docY);
    else
        gtk_fixed_move(gFix[handle], c, x, y);
    }
void ux_gtk_set_control_enabled(int handle, int node, int on)
    {
    if (!UX_NODE_OK(handle, node)) return;
    if (gCtl[handle][node])
        gtk_widget_set_sensitive(gCtl[handle][node], on != 0);
    }
/* A control's own hidden state (the toolkit's), and whether its clipping views cut it away whole
 * (ux_gtk_set_control_clip): shown only when neither. */
static unsigned char gHiddenAsk[UXGTK_MAXW][UXGTK_MAXN], gClipAway[UXGTK_MAXW][UXGTK_MAXN];
void ux_gtk_set_control_hidden(int handle, int node, int on)
    {
    if (!UX_NODE_OK(handle, node)) return;
    gHiddenAsk[handle][node] = on != 0;
    if (gCtl[handle][node])
        gtk_widget_set_visible(gCtl[handle][node], on == 0 && !gClipAway[handle][node]);
    }
/* The part of a control its clipping views leave (x, y, w, h in the control; on 0: all of it).  GTK cuts
 * no single widget: one cut away whole is hidden, one cut in part stays whole. */
void ux_gtk_set_control_clip(int handle, int node, int x, int y, int w, int h, int on)
    {
    if (!UX_NODE_OK(handle, node) || !gCtl[handle][node]) return;
    int away = on && (w <= 0 || h <= 0);
    if (away == gClipAway[handle][node]) return;
    gClipAway[handle][node] = (unsigned char)away;
    gtk_widget_set_visible(gCtl[handle][node], !gHiddenAsk[handle][node] && !away);
    }

/* ── native scroll containers ─────────────────────────────────────────────── */
static void (*gScrollContent)(void* sv, int docW, int docH);
void ux_gtk_set_scroll_content(void* fn)
    {
    gScrollContent = (void (*)(void*, int, int))fn;
    }
static void scroll_draw_cb(GtkDrawingArea* a, cairo_t* cr, int w, int h, gpointer ud)
    {
    (void)a;
    GtkScrollRec* r = (GtkScrollRec*)ud;
    if (!gScrollContent || !r->sv)
        return;
    cairo_t* was = gCr;
    gCr = cr;
    gScrollContent(r->sv, w, h);
    gCr = was;
    }
void ux_gtk_make_scroll(int handle, int node, int x, int y, int w, int h, int contentH, void* sv, int docX, int docY)
    {
    if (!gFix[handle] || node < 0 || node >= UXGTK_MAXN || gCtl[handle][node])
        return;
    GtkScrollRec* r = &gScroll[handle][node];
    GtkWidget* sw = gtk_scrolled_window_new();
    gtk_scrolled_window_set_policy(GTK_SCROLLED_WINDOW(sw), GTK_POLICY_NEVER, GTK_POLICY_AUTOMATIC);
    gtk_widget_set_size_request(sw, w, h);
    r->doc = gtk_fixed_new();
    r->area = gtk_drawing_area_new();
    r->sv = sv;
    r->docX = docX;
    r->docY = docY;
    gtk_widget_set_size_request(r->area, w, contentH > h ? contentH : h);
    gtk_drawing_area_set_draw_func(GTK_DRAWING_AREA(r->area), scroll_draw_cb, r, NULL);
    gtk_fixed_put(GTK_FIXED(r->doc), r->area, 0, 0);
    gtk_scrolled_window_set_child(GTK_SCROLLED_WINDOW(sw), r->doc);
    gtk_fixed_put(gFix[handle], sw, x, y);
    gCtl[handle][node] = sw;
    }
/* the page changed (its height, its place): resize the document and repaint it */
void ux_gtk_scroll_reload(int handle, int node, int w, int h, int contentH, int docX, int docY)
    {
    if (!UX_NODE_OK(handle, node)) return;
    GtkScrollRec* r = &gScroll[handle][node];
    if (!r->area)
        return;
    r->docX = docX;
    r->docY = docY;
    gtk_widget_set_size_request(r->area, w, contentH > h ? contentH : h);
    gtk_widget_queue_draw(r->area);
    }
void ux_gtk_scroll_set(int handle, int node, int px)
    {
    if (!UX_NODE_OK(handle, node)) return;
    GtkWidget* sw = gCtl[handle][node];
    if (!sw || !GTK_IS_SCROLLED_WINDOW(sw))
        return;
    GtkAdjustment* a = gtk_scrolled_window_get_vadjustment(GTK_SCROLLED_WINDOW(sw));
    double most = gtk_adjustment_get_upper(a) - gtk_adjustment_get_page_size(a);
    gtk_adjustment_set_value(a, px < 0 ? 0 : (px > most ? (most > 0 ? most : 0) : px));
    }
int ux_gtk_scroll_get(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    GtkWidget* sw = gCtl[handle][node];
    if (!sw || !GTK_IS_SCROLLED_WINDOW(sw))
        return 0;
    return (int)(gtk_adjustment_get_value(gtk_scrolled_window_get_vadjustment(GTK_SCROLLED_WINDOW(sw))) + 0.5);
    }
/* A rounded panel (UXScrollView.setCornerRadius / setBorderRGB): the container's own CSS, a radius and
 * a 1px border, and its overflow hidden, so its document and its scrollbar clip to the rounded shape.
 * radius 0 and rgb < 0 drop both. */
void ux_gtk_scroll_style(int handle, int node, int radius, int rgb)
    {
    if (!UX_NODE_OK(handle, node)) return;
    GtkWidget* sw = gCtl[handle][node];
    if (!sw || !GTK_IS_SCROLLED_WINDOW(sw))
        return;
    char cls[32], css[200];
    snprintf(cls, sizeof cls, "uxscroll-%d-%d", handle, node);
    gtk_widget_add_css_class(sw, cls);
    if (rgb >= 0)
        snprintf(css, sizeof css, ".%s { border-radius: %dpx; border: 1px solid #%06x; }", cls, radius, rgb & 0xFFFFFF);
    else
        snprintf(css, sizeof css, ".%s { border-radius: %dpx; }", cls, radius);
    GtkCssProvider* p = g_object_get_data(G_OBJECT(sw), "ux-css");
    if (!p)
        {
        p = gtk_css_provider_new();
        gtk_style_context_add_provider_for_display(gtk_widget_get_display(sw), GTK_STYLE_PROVIDER(p),
                                                   GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
        g_object_set_data_full(G_OBJECT(sw), "ux-css", p, g_object_unref);
        }
    gtk_css_provider_load_from_string(p, css);
    gtk_widget_set_overflow(sw, radius > 0 ? GTK_OVERFLOW_HIDDEN : GTK_OVERFLOW_VISIBLE);
    }
/* A native control inside a scroll view goes into its document, so it scrolls and clips with it. */
void ux_gtk_reparent_to_scroll(int handle, int node, int scrollNode, int ax, int ay)
    {
    if (!UX_NODE_OK(handle, node)) return;
    GtkWidget* c = gCtl[handle][node];
    GtkScrollRec* r = &gScroll[handle][scrollNode];
    if (!c || !r->doc)
        return;
    if (gtk_widget_get_parent(c) != r->doc)
        {
        g_object_ref(c);
        gtk_widget_unparent(c);
        gtk_fixed_put(GTK_FIXED(r->doc), c, ax - r->docX, ay - r->docY);
        g_object_unref(c);
        }
    else
        gtk_fixed_move(GTK_FIXED(r->doc), c, ax - r->docX, ay - r->docY);
    gInDoc[handle][node] = (unsigned short)(scrollNode + 1);
    }
/* Whether a point (window coordinates) is over a scroll container's DOCUMENT (1), elsewhere (0), or
 * on the container's own scrollbar or a native control in it (-1), which handle it themselves.  The
 * point is not changed: it goes on as it shows on screen, and the toolkit adds the scroll offset in
 * its own hit test (UXWindow.hitScrolled), so a real click and a synthetic one agree. */
static int scroll_doc_point(int handle, double wx, double wy, double* x, double* y)
    {
    for (int n = 0; n < UXGTK_MAXN; n++)
        {
        GtkScrollRec* r = &gScroll[handle][n];
        GtkWidget* sw = gCtl[handle][n];
        if (!r->area || !sw || !gtk_widget_get_mapped(sw))
            continue;
        graphene_point_t wp = GRAPHENE_POINT_INIT((float)wx, (float)wy), sp, dp;
        if (!gtk_widget_compute_point(GTK_WIDGET(gWin[handle]), sw, &wp, &sp))
            continue;
        if (sp.x < 0 || sp.y < 0 || sp.x >= gtk_widget_get_width(sw) || sp.y >= gtk_widget_get_height(sw))
            continue;
        GtkWidget* hit = gtk_widget_pick(sw, sp.x, sp.y, GTK_PICK_DEFAULT);
        if (hit != r->area)
            return -1; /* the scrollbar, or a native control in the document: theirs */
        (void)dp;
        return 1; /* on the document: the point stays as it shows, the toolkit adds the offset */
        }
    return 0;
    }
/* Test: a click at (x, y) of the window's content as it is on screen, taken the way a real one is
 * (to window coordinates and back, the scrollbar and native controls left to themselves). */
void ux_gtk_test_click_at(int handle, int x, int y)
    {
    if (!gWin[handle] || !gArea[handle])
        return;
    graphene_point_t ap = GRAPHENE_POINT_INIT((float)x, (float)y), wp;
    if (!gtk_widget_compute_point(gArea[handle], GTK_WIDGET(gWin[handle]), &ap, &wp))
        return;
    double tx = x, ty = y;
    if (scroll_doc_point(handle, wp.x, wp.y, &tx, &ty) < 0)
        return; /* on the container's own scrollbar */
    /* the release is pending before the press: a view that follows the press as a drag gets it
     * inside its drag loop, as a real one arrives; any other gets it straight after the press */
    gTestRelease = 1;
    gTestRelHandle = handle;
    gTestRelX = tx;
    gTestRelY = ty;
    ux_gtk_input(handle, 1, 1, tx, ty, 0);
    test_release_now();
    }
/* Test: a scroll container's document (its drawing area), to read back what it painted. */
int ux_gtk_test_scroll_native(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    return gScroll[handle][node].area && gCtl[handle][node] && GTK_IS_SCROLLED_WINDOW(gCtl[handle][node]) ? 1 : 0;
    }
int ux_gtk_test_in_scroll_doc(int handle, int node, int scrollNode)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    GtkWidget* c = gCtl[handle][node];
    return c && gScroll[handle][scrollNode].doc && gtk_widget_get_parent(c) == gScroll[handle][scrollNode].doc ? 1 : 0;
    }

static void clicked_cb(GtkButton* b, gpointer ud)
    {
    if (gFire)
        gFire(hOf(GTK_WIDGET(b)), nOf(GTK_WIDGET(b)));
    }
void ux_gtk_make_button(int handle, int node, int x, int y, int w, int h, const char* title)
    {
    if (!UX_NODE_OK(handle, node)) return;
    GtkWidget* b = gtk_button_new_with_label(title);
    g_signal_connect(b, "clicked", G_CALLBACK(clicked_cb), NULL);
    park(handle, node, b, x, y, w, h);
    }
/* UXButton.setQuiet: GTK's flat button, its words alone until the pointer is over it. */
void ux_gtk_button_set_quiet(int handle, int node, int on)
    {
    if (!UX_NODE_OK(handle, node) || !gCtl[handle][node] || !GTK_IS_BUTTON(gCtl[handle][node]))
        return;
    if (on)
        gtk_widget_add_css_class(gCtl[handle][node], "flat");
    else
        gtk_widget_remove_css_class(gCtl[handle][node], "flat");
    }
void ux_gtk_make_label(int handle, int node, int x, int y, int w, int h, const char* text)
    {
    if (!UX_NODE_OK(handle, node)) return;
    GtkWidget* l = gtk_label_new(text);
    gtk_label_set_xalign(GTK_LABEL(l), 0.0f);
    gtk_label_set_yalign(GTK_LABEL(l), 0.0f); /* the text at the top of its frame, as on every backend */
    gtk_widget_add_css_class(l, "ux-label");
    park(handle, node, l, x, y, w, h);
    gLabelStyleSet[handle][node] = 0; /* a new label: its style is set fresh */
    }

/* Set while the driver pushes a model's value into a widget: GTK emits toggled, value-changed and
 * notify::selected for a programmatic change too, which must not come back as the user's (it would
 * fire the control's action every time the app set it). */
static int gValueMute;
static void toggled_cb(GtkCheckButton* c, gpointer ud)
    {
    if (gValue && !gValueMute)
        gValue(hOf(GTK_WIDGET(c)), nOf(GTK_WIDGET(c)),
               gtk_check_button_get_active(c) ? 1 : 0);
    }
void ux_gtk_make_check(int handle, int node, int x, int y, int w, int h,
                       const char* title, int on)
    {
    GtkWidget* c = gtk_check_button_new_with_label(title);
    gtk_check_button_set_active(GTK_CHECK_BUTTON(c), on != 0);
    g_signal_connect(c, "toggled", G_CALLBACK(toggled_cb), NULL);
    park(handle, node, c, x, y, w, h);
    }
/* A radio: GTK 4 has no radio widget of its own -- a GtkCheckButton in a group IS one, drawn round.
 * Grouped with the radio at `leader`; one with no leader gets a hidden partner of its own, so a lone
 * radio still looks like a radio and not a check box. */
void ux_gtk_make_radio(int handle, int node, int x, int y, int w, int h, const char* title, int on, int leader)
    {
    GtkWidget* c = gtk_check_button_new_with_label(title);
    GtkWidget* lead = (leader >= 0 && leader < UXGTK_MAXN) ? gCtl[handle][leader] : NULL;
    if (lead && GTK_IS_CHECK_BUTTON(lead))
        gtk_check_button_set_group(GTK_CHECK_BUTTON(c), GTK_CHECK_BUTTON(lead));
    else
        {
        GtkWidget* partner = gtk_check_button_new();
        g_object_ref_sink(partner); /* never shown: only its group membership matters */
        gtk_check_button_set_group(GTK_CHECK_BUTTON(c), GTK_CHECK_BUTTON(partner));
        g_object_set_data_full(G_OBJECT(c), "ux-radio-partner", partner, g_object_unref);
        }
    gtk_check_button_set_active(GTK_CHECK_BUTTON(c), on != 0);
    g_signal_connect(c, "toggled", G_CALLBACK(toggled_cb), NULL);
    park(handle, node, c, x, y, w, h);
    }
/* For a gate: a toggle's native state -- bit 0 active, bit 1 drawn as a radio, bit 2 a check
 * button at all; and switching one on the way a click does (GTK's own set_active, so the toggled
 * signal and the group's exclusion run as for a person). */
int ux_gtk_test_toggle(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    GtkWidget* c = gCtl[handle][node];
    if (!c || !GTK_IS_CHECK_BUTTON(c))
        return 0;
    int st = 4 | (gtk_check_button_get_active(GTK_CHECK_BUTTON(c)) ? 1 : 0);
    /* what GTK draws: a grouped check button's indicator is the CSS node "radio", a lone one "check" */
    for (GtkWidget* k = gtk_widget_get_first_child(c); k; k = gtk_widget_get_next_sibling(k))
        if (strcmp(gtk_widget_get_css_name(k), "radio") == 0)
            st |= 2;
    return st;
    }
/* For a gate: is the native control at (handle, node) sensitive (enabled), as GTK sees it? */
int ux_gtk_test_sensitive(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    GtkWidget* c = gCtl[handle][node];
    return c ? (gtk_widget_is_sensitive(c) ? 1 : 0) : -1;
    }
void ux_gtk_test_activate_toggle(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node)) return;
    GtkWidget* c = gCtl[handle][node];
    if (c && GTK_IS_CHECK_BUTTON(c))
        gtk_check_button_set_active(GTK_CHECK_BUTTON(c), TRUE);
    }
void ux_gtk_set_check(int handle, int node, int on)
    {
    if (!UX_NODE_OK(handle, node)) return;
    GtkWidget* c = gCtl[handle][node];
    gValueMute = 1;
    if (GTK_IS_CHECK_BUTTON(c) && gtk_check_button_get_active(GTK_CHECK_BUTTON(c)) != (on != 0))
        gtk_check_button_set_active(GTK_CHECK_BUTTON(c), on != 0);
    gValueMute = 0;
    }

static void range_cb(GtkRange* r, gpointer ud)
    {
    if (gValue && !gValueMute)
        gValue(hOf(GTK_WIDGET(r)), nOf(GTK_WIDGET(r)),
               (int)(gtk_range_get_value(r) + 0.5));
    }
void ux_gtk_make_slider(int handle, int node, int x, int y, int w, int h,
                        int lo, int hi, int val)
    {
    GtkWidget* s = gtk_scale_new_with_range(GTK_ORIENTATION_HORIZONTAL, lo, hi, 1);
    gtk_scale_set_draw_value(GTK_SCALE(s), FALSE);
    gtk_range_set_value(GTK_RANGE(s), val);
    g_signal_connect(s, "value-changed", G_CALLBACK(range_cb), NULL);
    park(handle, node, s, x, y, w, h);
    }
void ux_gtk_set_slider_value(int handle, int node, int val)
    {
    if (!UX_NODE_OK(handle, node)) return;
    GtkWidget* c = gCtl[handle][node];
    gValueMute = 1;
    if (GTK_IS_RANGE(c) && (int)(gtk_range_get_value(GTK_RANGE(c)) + 0.5) != val)
        gtk_range_set_value(GTK_RANGE(c), val);
    gValueMute = 0;
    }

/* A stepper: a linked pair of - and + buttons, centred in its frame.  Like the other backends'
 * steppers it shows no value of its own (GtkSpinButton would add an entry, and a 33px floor); the
 * value, its range and step live on the parked box. */
typedef struct
    {
    int lo, hi, step, wraps, val;
    } UXGtkStep;
static void step_cb(GtkButton* b, gpointer box)
    {
    UXGtkStep* s = g_object_get_data(G_OBJECT(box), "ux-step");
    int v = s->val + GPOINTER_TO_INT(g_object_get_data(G_OBJECT(b), "ux-dir")) * s->step;
    if (v > s->hi)
        v = s->wraps ? s->lo : s->hi;
    if (v < s->lo)
        v = s->wraps ? s->hi : s->lo;
    if (v == s->val)
        return;
    s->val = v;
    if (gValue && !gValueMute)
        gValue(hOf(GTK_WIDGET(box)), nOf(GTK_WIDGET(box)), v);
    }
static UXGtkStep* stepOf(GtkWidget* c)
    {
    return c ? g_object_get_data(G_OBJECT(c), "ux-step") : NULL;
    }
void ux_gtk_make_stepper(int handle, int node, int x, int y, int w, int h,
                         int lo, int hi, int step, int wraps, int val)
    {
    UXGtkStep* s = g_new0(UXGtkStep, 1);
    *s = (UXGtkStep){lo, hi, step > 0 ? step : 1, wraps != 0, val};
    GtkWidget* box = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
    g_object_set_data_full(G_OBJECT(box), "ux-step", s, g_free);
    GtkWidget* pair = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
    gtk_widget_add_css_class(pair, "linked");
    gtk_widget_add_css_class(pair, "ux-stepper");
    gtk_widget_set_hexpand(pair, TRUE);
    gtk_widget_set_halign(pair, GTK_ALIGN_CENTER);
    const char* icons[2] = {"list-remove-symbolic", "list-add-symbolic"};
    for (int i = 0; i < 2; i++)
        {
        GtkWidget* b = gtk_button_new_from_icon_name(icons[i]);
        g_object_set_data(G_OBJECT(b), "ux-dir", GINT_TO_POINTER(i == 0 ? -1 : 1));
        g_signal_connect(b, "clicked", G_CALLBACK(step_cb), box);
        gtk_box_append(GTK_BOX(pair), b);
        }
    gtk_box_append(GTK_BOX(box), pair);
    park(handle, node, box, x, y, w, h);
    }
void ux_gtk_set_stepper_value(int handle, int node, int val)
    {
    if (!UX_NODE_OK(handle, node)) return;
    UXGtkStep* s = stepOf(gCtl[handle][node]);
    if (s)
        s->val = val;
    }

void ux_gtk_make_progress(int handle, int node, int x, int y, int w, int h, int mille)
    {
    if (!UX_NODE_OK(handle, node)) return;
    GtkWidget* p = gtk_progress_bar_new();
    gtk_progress_bar_set_fraction(GTK_PROGRESS_BAR(p), mille / 1000.0);
    /* the trough (Adwaita's is a 4px line) in the middle of the frame, not at its top */
    for (GtkWidget* k = gtk_widget_get_first_child(p); k; k = gtk_widget_get_next_sibling(k))
        if (strcmp(gtk_widget_get_css_name(k), "trough") == 0)
            {
            gtk_widget_set_vexpand(k, TRUE);
            gtk_widget_set_valign(k, GTK_ALIGN_CENTER);
            }
    park(handle, node, p, x, y, w, h);
    }
void ux_gtk_set_progress(int handle, int node, int mille, int indeterminate)
    {
    if (!UX_NODE_OK(handle, node)) return;
    GtkWidget* c = gCtl[handle][node];
    if (GTK_IS_PROGRESS_BAR(c))
        gtk_progress_bar_set_fraction(GTK_PROGRESS_BAR(c), mille / 1000.0);
    }

static void dropdown_cb(GObject* d, GParamSpec* ps, gpointer ud)
    {
    if (gValue && !gValueMute)
        gValue(hOf(GTK_WIDGET(d)), nOf(GTK_WIDGET(d)),
               (int)gtk_drop_down_get_selected(GTK_DROP_DOWN(d)));
    }
static GtkStringList* gPopupItems[UXGTK_MAXW * UXGTK_MAXN];
void ux_gtk_make_popup(int handle, int node, int x, int y, int w, int h)
    {
    GtkStringList* sl = gtk_string_list_new(NULL);
    gPopupItems[handle * UXGTK_MAXN + node] = sl;
    GtkWidget* d = gtk_drop_down_new(G_LIST_MODEL(sl), NULL);
    g_signal_connect(d, "notify::selected", G_CALLBACK(dropdown_cb), NULL);
    park(handle, node, d, x, y, w, h);
    }
void ux_gtk_popup_add_item(int handle, int node, const char* title)
    {
    gValueMute = 1; /* a drop-down given its first item selects it: not the user's pick */
    gtk_string_list_append(gPopupItems[handle * UXGTK_MAXN + node], title);
    gValueMute = 0;
    }
void ux_gtk_popup_clear(int handle, int node)
    {
    GtkStringList* sl = gPopupItems[handle * UXGTK_MAXN + node];
    if (sl)
        {
        gValueMute = 1;
        gtk_string_list_splice(sl, 0, g_list_model_get_n_items(G_LIST_MODEL(sl)), NULL);
        gValueMute = 0;
        }
    }
/* For tests: a native popup's item count (-1: none at the node). */
int ux_gtk_test_popup_count(int handle, int node)
    {
    GtkStringList* sl = gPopupItems[handle * UXGTK_MAXN + node];
    return gCtl[handle][node] && sl ? (int)g_list_model_get_n_items(G_LIST_MODEL(sl)) : -1;
    }
void ux_gtk_popup_select(int handle, int node, int i)
    {
    if (!UX_NODE_OK(handle, node)) return;
    GtkWidget* c = gCtl[handle][node];
    gValueMute = 1;
    if (GTK_IS_DROP_DOWN(c) && i >= 0 && (int)gtk_drop_down_get_selected(GTK_DROP_DOWN(c)) != i)
        gtk_drop_down_set_selected(GTK_DROP_DOWN(c), i);
    gValueMute = 0;
    }

/* segmented: linked GtkToggleButtons in one group — the GTK idiom for a
 * segment row (the "linked" style class fuses them visually) */
static int gSegMute;
static void seg_cb(GtkToggleButton* t, gpointer ud)
    {
    if (gSegMute || !gtk_toggle_button_get_active(t))
        return;
    GtkWidget* box = gtk_widget_get_parent(GTK_WIDGET(t));
    if (gValue)
        gValue(hOf(box), nOf(box),
               GPOINTER_TO_INT(g_object_get_data(G_OBJECT(t), "ux-seg")));
    }
// A segmented control's toggle buttons, nseg of them, into its (empty) box: one group, equal widths.
static void seg_fill(GtkWidget* box, int nseg)
    {
    GtkWidget* first = NULL;
    for (int i = 0; i < nseg; i++)
        {
        GtkWidget* t = gtk_toggle_button_new_with_label("");
        g_object_set_data(G_OBJECT(t), "ux-seg", GINT_TO_POINTER(i));
        if (!first)
            first = t;
        else
            gtk_toggle_button_set_group(GTK_TOGGLE_BUTTON(t), GTK_TOGGLE_BUTTON(first));
        gtk_widget_set_hexpand(t, TRUE);
        g_signal_connect(t, "toggled", G_CALLBACK(seg_cb), NULL);
        gtk_box_append(GTK_BOX(box), t);
        }
    }
void ux_gtk_make_segmented(int handle, int node, int x, int y, int w, int h, int nseg)
    {
    if (!UX_NODE_OK(handle, node)) return;
    GtkWidget* box = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
    gtk_widget_add_css_class(box, "linked");
    seg_fill(box, nseg);
    park(handle, node, box, x, y, w, h);
    }
// Segments added, removed or relabelled after the control was made: its buttons made again, nseg of
// them (their labels and the selection follow from the driver).
void ux_gtk_seg_reset(int handle, int node, int nseg)
    {
    if (!UX_NODE_OK(handle, node)) return;
    GtkWidget* box = gCtl[handle][node];
    if (!box || !GTK_IS_BOX(box))
        return;
    GtkWidget* c;
    while ((c = gtk_widget_get_first_child(box)) != NULL)
        gtk_box_remove(GTK_BOX(box), c);
    seg_fill(box, nseg);
    }
static GtkWidget* seg_nth(int handle, int node, int i)
    {
    GtkWidget* box = gCtl[handle][node];
    if (!box)
        return NULL;
    GtkWidget* c = gtk_widget_get_first_child(box);
    while (c && i-- > 0)
        c = gtk_widget_get_next_sibling(c);
    return c;
    }
void ux_gtk_seg_set_label(int handle, int node, int seg, const char* label)
    {
    if (!UX_NODE_OK(handle, node)) return;
    GtkWidget* t = seg_nth(handle, node, seg);
    if (t)
        gtk_button_set_label(GTK_BUTTON(t), label);
    }
void ux_gtk_seg_select(int handle, int node, int seg)
    {
    if (!UX_NODE_OK(handle, node)) return;
    GtkWidget* t = seg_nth(handle, node, seg);
    gSegMute = 1; /* programmatic selection must not fire */
    if (t)
        gtk_toggle_button_set_active(GTK_TOGGLE_BUTTON(t), TRUE);
    gSegMute = 0;
    }
/* Test: a native control's value as GTK holds it -- a check 0/1, a range's or spin button's value,
 * a progress bar in permille, a drop-down's selection (-9999: none) */
int ux_gtk_test_native_value(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    GtkWidget* c = gCtl[handle][node];
    if (GTK_IS_CHECK_BUTTON(c))
        return gtk_check_button_get_active(GTK_CHECK_BUTTON(c)) ? 1 : 0;
    if (stepOf(c))
        return stepOf(c)->val;
    if (GTK_IS_RANGE(c))
        return (int)(gtk_range_get_value(GTK_RANGE(c)) + 0.5);
    if (GTK_IS_PROGRESS_BAR(c))
        return (int)(gtk_progress_bar_get_fraction(GTK_PROGRESS_BAR(c)) * 1000.0 + 0.5);
    if (GTK_IS_DROP_DOWN(c))
        return (int)gtk_drop_down_get_selected(GTK_DROP_DOWN(c));
    return -9999;
    }
/* the tests' segment tap: the real toggled path, exactly a user's click */
void ux_gtk_test_seg_click(int handle, int node, int seg)
    {
    if (!UX_NODE_OK(handle, node)) return;
    GtkWidget* t = seg_nth(handle, node, seg);
    if (t)
        gtk_toggle_button_set_active(GTK_TOGGLE_BUTTON(t), TRUE);
    }

static int gFieldQuiet; /* the app's text going into an entry: its "changed" syncs the buffer, no report */
static void entry_cb(GtkEditable* e, gpointer ud)
    {
    GtkWidget* w = GTK_WIDGET(e);
    int handle = hOf(w), node = nOf(w);
    char* buf = gFieldBuf[handle * UXGTK_MAXN + node];
    int cap = gFieldCap[handle * UXGTK_MAXN + node];
    if (buf && cap > 0)
        {
        const char* t = gtk_editable_get_text(e);
        strncpy(buf, t ? t : "", cap - 1);
        buf[cap - 1] = 0;
        }
    if (gField && !gFieldQuiet)
        gField(handle, node);
    }
/* Return in a GtkEntry: "activate" fires for that key alone, so no movement test is needed. */
static void entry_activate_cb(GtkWidget* w, gpointer ud)
    {
    (void)ud;
    if (gFieldSubmit)
        gFieldSubmit(hOf(w), nOf(w));
    }
/* The entry (or its inner text) took the keyboard focus. */
static void entry_enter_cb(GtkEventControllerFocus* fc, gpointer ud)
    {
    GtkWidget* e = GTK_WIDGET(ud);
    if (gFieldBegan)
        gFieldBegan(hOf(e), nOf(e));
    }
/* The entry (or its inner text) gave up the keyboard focus. */
static void entry_leave_cb(GtkEventControllerFocus* fc, gpointer ud)
    {
    GtkWidget* e = GTK_WIDGET(ud);
    if (gFieldEnded)
        gFieldEnded(hOf(e), nOf(e));
    }
/* For tests: a node's widget given the keyboard focus (1 if it took it), and the main loop run. */
/* A native entry made the toolkit's first responder from code: GTK's focus too, unless it has it. */
void ux_gtk_field_focus(int handle, int node)
    {
    if (handle <= 0 || handle >= UXGTK_MAXW || node < 0 || node >= UXGTK_MAXN || !gCtl[handle][node])
        return;
    if (!gtk_widget_has_focus(gCtl[handle][node]) && !gtk_widget_is_focus(gCtl[handle][node]))
        gtk_widget_grab_focus(gCtl[handle][node]);
    }
int ux_gtk_test_focus(int handle, int node)
    {
    if (handle <= 0 || handle >= UXGTK_MAXW || node < 0 || node >= UXGTK_MAXN || !gCtl[handle][node])
        return 0;
    gboolean ok = gtk_widget_grab_focus(gCtl[handle][node]);
    for (int i = 0; i < 20; i++)
        g_main_context_iteration(NULL, FALSE);
    return ok ? 1 : 0;
    }
/* A key at the entry, before GtkEntry acts on it: Up, Down, Escape, and Backspace with the caret at the
 * start and nothing selected go to the field's owner first. */
static gboolean entry_key_cb(GtkEventControllerKey* k, guint kv, guint code, GdkModifierType mods, gpointer ud)
    {
    (void)k; (void)code;
    GtkWidget* e = GTK_WIDGET(ud);
    int fk = 0;
    if (kv == GDK_KEY_Up || kv == GDK_KEY_KP_Up)
        fk = 1;
    else if (kv == GDK_KEY_Down || kv == GDK_KEY_KP_Down)
        fk = 2;
    else if (kv == GDK_KEY_Escape)
        fk = 3;
    else if (kv == GDK_KEY_ISO_Left_Tab || (kv == GDK_KEY_Tab && (mods & GDK_SHIFT_MASK)))
        fk = 6; /* Shift-Tab, before the focus moves back */
    else if (kv == GDK_KEY_Tab || kv == GDK_KEY_KP_Tab)
        fk = 5; /* Tab, before the focus moves on */
    else if (kv == GDK_KEY_BackSpace)
        {
        int a = 0, b = 0;
        gboolean sel = gtk_editable_get_selection_bounds(GTK_EDITABLE(e), &a, &b);
        if (!sel && gtk_editable_get_position(GTK_EDITABLE(e)) == 0)
            fk = 4;
        }
    return fk && gFieldKey && gFieldKey(hOf(e), nOf(e), fk) ? TRUE : FALSE;
    }
/* For tests: a key at the field at node as GTK delivers it (keyval); 1 if the field's owner took it. */
int ux_gtk_test_field_key(int handle, int node, int kv)
    {
    if (handle <= 0 || handle >= UXGTK_MAXW || node < 0 || node >= UXGTK_MAXN || !gCtl[handle][node])
        return 0;
    return entry_key_cb(NULL, (guint)kv, 0, 0, gCtl[handle][node]) ? 1 : 0;
    }
/* A field's selection (UXTextField.selectionStart): GtkEditable counts characters, which are code
 * points, so its positions are already in UXKit's units.  It holds a selection whether or not it has the
 * keyboard. */
static GtkEditable* field_editable(int handle, int node)
    {
    if (handle <= 0 || handle >= UXGTK_MAXW || node < 0 || node >= UXGTK_MAXN || !gCtl[handle][node])
        return NULL;
    return GTK_IS_EDITABLE(gCtl[handle][node]) ? GTK_EDITABLE(gCtl[handle][node]) : NULL;
    }
int ux_gtk_field_get_selection(int handle, int node, int* start, int* length)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    GtkEditable* e = field_editable(handle, node);
    if (!e)
        return 0;
    int a = 0, b = 0;
    if (!gtk_editable_get_selection_bounds(e, &a, &b))
        a = b = gtk_editable_get_position(e);
    *start = a < b ? a : b;
    *length = a < b ? b - a : a - b;
    return 1;
    }
int ux_gtk_field_set_selection(int handle, int node, int start, int length)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    GtkEditable* e = field_editable(handle, node);
    if (!e)
        return 0;
    if (length > 0)
        gtk_editable_select_region(e, start, start + length);
    else
        gtk_editable_set_position(e, start);
    return 1;
    }
/* Typed over the selection: a delete and an insert, which GTK reports as two changes, so the change
 * handler is held for both and run once after. */
int ux_gtk_field_replace_selection(int handle, int node, const char* text)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    GtkEditable* e = field_editable(handle, node);
    if (!e)
        return 0;
    g_signal_handlers_block_by_func(e, G_CALLBACK(entry_cb), NULL);
    gtk_editable_delete_selection(e);
    int pos = gtk_editable_get_position(e);
    gtk_editable_insert_text(e, text ? text : "", -1, &pos);
    gtk_editable_set_position(e, pos);
    g_signal_handlers_unblock_by_func(e, G_CALLBACK(entry_cb), NULL);
    entry_cb(e, NULL);
    return 1;
    }
/* For tests: the caret moved one character left, as the Left key moves it. */
int ux_gtk_test_field_left(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    GtkEditable* e = field_editable(handle, node);
    if (!e)
        return 0;
    int p = gtk_editable_get_position(e);
    gtk_editable_set_position(e, p > 0 ? p - 1 : 0);
    return 1;
    }
void ux_gtk_make_field(int handle, int node, int x, int y, int w, int h,
                       char* buf, int cap, int secure)
    {
    GtkWidget* e = secure ? gtk_password_entry_new() : gtk_entry_new();
    if (buf && buf[0])
        gtk_editable_set_text(GTK_EDITABLE(e), buf);
    gFieldBuf[handle * UXGTK_MAXN + node] = buf;
    gFieldCap[handle * UXGTK_MAXN + node] = cap;
    g_signal_connect(e, "changed", G_CALLBACK(entry_cb), NULL);
    g_signal_connect(e, "activate", G_CALLBACK(entry_activate_cb), NULL);
    GtkEventController* fc = gtk_event_controller_focus_new();
    g_signal_connect(fc, "leave", G_CALLBACK(entry_leave_cb), e);
    g_signal_connect(fc, "enter", G_CALLBACK(entry_enter_cb), e);
    gtk_widget_add_controller(e, fc);
    GtkEventController* kc = gtk_event_controller_key_new();
    gtk_event_controller_set_propagation_phase(kc, GTK_PHASE_CAPTURE); // before the entry's own text widget
    g_signal_connect(kc, "key-pressed", G_CALLBACK(entry_key_cb), e);
    gtk_widget_add_controller(e, kc);
    priv_hook(e);
    park(handle, node, e, x, y, w, h);
    }
/* The app's text into the entry now (UXTextField.setText), with no change report: 1 when what it shows
 * changed, 2 when it already showed it. */
int ux_gtk_field_set_text(int handle, int node, const char* text)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    GtkEditable* e = field_editable(handle, node);
    if (!e)
        return 0;
    const char* cur = gtk_editable_get_text(e);
    if (cur && strcmp(cur, text ? text : "") == 0)
        return 2;
    /* a copy first: the text is usually the field's own buffer, which the entry's "changed" rewrites
     * while gtk_editable_set_text deletes the old text, before it inserts the new */
    char* want = g_strdup(text ? text : "");
    gFieldQuiet++;
    gtk_editable_set_text(e, want);
    gFieldQuiet--;
    g_free(want);
    return 1;
    }
void ux_gtk_update_field(int handle, int node)
    {
    GtkWidget* c = gCtl[handle][node];
    char* buf = gFieldBuf[handle * UXGTK_MAXN + node];
    if (c && GTK_IS_EDITABLE(c) && buf)
        gtk_editable_set_text(GTK_EDITABLE(c), buf);
    }

/* ── drawing ops (the cairo of the draw in flight) ───────────────────────── */
static void setRGB(int r, int g, int b)
    {
    cairo_set_source_rgb(gCr, r / 255.0, g / 255.0, b / 255.0);
    }
/* alpha is the straight 0..255 value; cairo blends every fill and stroke source-over, so a
   translucent primitive composites with what is under it.  a == 255 is the opaque case. */
static void setRGBA(int r, int g, int b, int a)
    {
    cairo_set_source_rgba(gCr, r / 255.0, g / 255.0, b / 255.0, a / 255.0);
    }
/* drawPixels: the region is converted to cairo's ARGB32 -- premultiplied, native-endian words --
 * in a surface of its own, then painted scaled (bilinear) with the overall alpha.  Converted per call
 * and region only, so an icon out of a large atlas costs only its own pixels.  `fmt` 1 is UXPIX_ARGB32
 * (0xAARRGGBB words, B,G,R,A in memory), 0 is UXPIX_RGBA (bytes R,G,B,A). */
void ux_gtk_draw_pixels(const unsigned char* data, int w, int h, int fmt, int sx, int sy, int sw, int sh,
                        int dx, int dy, int dw, int dh, int alpha)
    {
    if (!gCr || !data || alpha <= 0 || dw <= 0 || dh <= 0)
        return;
    if (sx < 0) sx = 0;
    if (sy < 0) sy = 0;
    if (sx + sw > w) sw = w - sx;
    if (sy + sh > h) sh = h - sy;
    if (sw <= 0 || sh <= 0)
        return;
    cairo_surface_t* s = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, sw, sh);
    if (cairo_surface_status(s) != CAIRO_STATUS_SUCCESS)
        return;
    cairo_surface_flush(s);
    unsigned char* out = cairo_image_surface_get_data(s);
    int stride = cairo_image_surface_get_stride(s);
    for (int y = 0; y < sh; y++)
        {
        unsigned int* row = (unsigned int*)(out + (size_t)y * stride);
        for (int x = 0; x < sw; x++)
            {
            const unsigned char* q = data + ((size_t)(sy + y) * w + (sx + x)) * 4;
            unsigned int r = fmt == 1 ? q[2] : q[0], g = q[1], b = fmt == 1 ? q[0] : q[2], a = q[3];
            row[x] = (a << 24) | (((r * a + 127) / 255) << 16) | (((g * a + 127) / 255) << 8) | ((b * a + 127) / 255);
            }
        }
    cairo_surface_mark_dirty(s);
    cairo_save(gCr);
    cairo_translate(gCr, dx, dy);
    cairo_scale(gCr, (double)dw / sw, (double)dh / sh);
    cairo_set_source_surface(gCr, s, 0, 0);
    cairo_pattern_set_filter(cairo_get_source(gCr), CAIRO_FILTER_BILINEAR);
    cairo_pattern_set_extend(cairo_get_source(gCr), CAIRO_EXTEND_PAD);
    cairo_rectangle(gCr, 0, 0, sw, sh);
    cairo_clip(gCr);
    cairo_paint_with_alpha(gCr, alpha >= 255 ? 1.0 : alpha / 255.0);
    cairo_restore(gCr);
    cairo_surface_destroy(s);
    }
/* Offscreen drawing (UXView.renderAt): gCr becomes an image surface's cairo of w x h, each view gets
 * its own clip, and the end reads it back as straight-alpha 0xAARRGGBB and puts the previous one back. */
static cairo_surface_t* gOffSurf;
static cairo_t* gOffPrev;
static int gOffW, gOffH;
int ux_gtk_offscreen_begin(int w, int h)
    {
    if (w <= 0 || h <= 0 || gOffSurf)
        return 0;
    gOffSurf = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, w, h);
    if (cairo_surface_status(gOffSurf) != CAIRO_STATUS_SUCCESS)
        {
        cairo_surface_destroy(gOffSurf);
        gOffSurf = NULL;
        return 0;
        }
    gOffPrev = gCr;
    gCr = cairo_create(gOffSurf);
    gOffW = w;
    gOffH = h;
    cairo_save(gCr);
    return 1;
    }
void ux_gtk_offscreen_clip(int x, int y, int w, int h)
    {
    if (!gOffSurf)
        return;
    cairo_restore(gCr);
    cairo_save(gCr);
    cairo_rectangle(gCr, x, y, w, h);
    cairo_clip(gCr);
    }
int ux_gtk_offscreen_end(uint32_t* out)
    {
    if (!gOffSurf)
        return 0;
    cairo_restore(gCr);
    cairo_destroy(gCr);
    gCr = gOffPrev;
    gOffPrev = NULL;
    cairo_surface_flush(gOffSurf);
    const unsigned char* data = cairo_image_surface_get_data(gOffSurf);
    int stride = cairo_image_surface_get_stride(gOffSurf);
    for (int y = 0; y < gOffH; y++)
        for (int x = 0; x < gOffW; x++)
            {
            uint32_t p = *(const uint32_t*)(data + y * stride + x * 4); /* ARGB32: premultiplied, native-endian */
            unsigned a = (p >> 24) & 255, r = (p >> 16) & 255, g = (p >> 8) & 255, b = p & 255;
            if (a && a < 255)
                {
                r = r * 255 / a;
                g = g * 255 / a;
                b = b * 255 / a;
                }
            out[y * gOffW + x] = (a << 24) | (r << 16) | (g << 8) | b;
            }
    cairo_surface_destroy(gOffSurf);
    gOffSurf = NULL;
    return 1;
    }
void ux_gtk_fill(int x, int y, int w, int h, int r, int g, int b, int a)
    {
    if (!gCr)
        return;
    setRGBA(r, g, b, a);
    cairo_rectangle(gCr, x, y, w, h);
    cairo_fill(gCr);
    }
/* CLEAR: erase the rect whatever is under it, so a compositing layer starts empty.  A source-over
   fill at alpha 0 would paint nothing instead of emptying. */
void ux_gtk_clear(int x, int y, int w, int h)
    {
    if (!gCr)
        return;
    cairo_save(gCr);
    cairo_set_operator(gCr, CAIRO_OPERATOR_CLEAR);
    cairo_rectangle(gCr, x, y, w, h);
    cairo_fill(gCr);
    cairo_restore(gCr);
    }
void ux_gtk_tri(int x0, int y0, int x1, int y1, int x2, int y2, int r, int g, int b)
    {
    if (!gCr)
        return;
    setRGB(r, g, b);
    cairo_move_to(gCr, x0, y0);
    cairo_line_to(gCr, x1, y1);
    cairo_line_to(gCr, x2, y2);
    cairo_close_path(gCr);
    cairo_fill(gCr);
    }
void ux_gtk_poly(short* xy, int n, int r, int g, int b, int a)
    {
    if (!gCr || n < 3)
        return;
    setRGBA(r, g, b, a);
    cairo_move_to(gCr, xy[0], xy[1]);
    for (int i = 1; i < n; i++)
        cairo_line_to(gCr, xy[i * 2], xy[i * 2 + 1]);
    cairo_close_path(gCr);
    cairo_fill(gCr);
    }
/* The same polygon with sub-pixel vertices, in 1/16 px, so a flattened curve keeps its precision. */
void ux_gtk_poly_fx(int* xy, int n, int r, int g, int b, int a)
    {
    if (!gCr || n < 3)
        return;
    setRGBA(r, g, b, a);
    cairo_move_to(gCr, xy[0] / 16.0, xy[1] / 16.0);
    for (int i = 1; i < n; i++)
        cairo_line_to(gCr, xy[i * 2] / 16.0, xy[i * 2 + 1] / 16.0);
    cairo_close_path(gCr);
    cairo_fill(gCr);
    }
/* The distance from the top of the line — the y a drawText is handed — down to the baseline: cairo's
 * ascent for the face and size, with 0.8 of the em as the floor for a face that reports nothing.  The
 * three entries below and ux_gtk_text_ascent all come through it, so the number a caller converts a
 * canvas baseline with cannot drift from where the shim puts the baseline.  It used to be the em size,
 * which sat GTK text a few pixels lower than every other backend's top-of-line; cairo reports an
 * ascent of 18 at size 24, and the ink lands where that says (test_gtk_real checks the row). */
static int gtk_line_ascent(cairo_t* c, const char* family, int size, int weight, int italic);
void ux_gtk_text(const char* s, int x, int y, int r, int g, int b, int a, int size)
    {
    if (!gCr)
        return;
    setRGBA(r, g, b, a);
    cairo_move_to(gCr, x, y + gtk_line_ascent(gCr, "", size, 400, 0)); /* top-left in, baseline out */
    cairo_show_text(gCr, s);
    }
void ux_gtk_text_weight(const char* s, int x, int y, const char* family, int size,
                        int weight, int italic, int r, int g, int b, int a)
    {
    if (!gCr)
        return;
    setRGBA(r, g, b, a);
    cairo_move_to(gCr, x, y + gtk_line_ascent(gCr, family, size, weight, italic));
    cairo_show_text(gCr, s);
    }
void ux_gtk_text_font(const char* s, int x, int y, int r, int g, int b,
                      const char* family, int size, int bold, int italic)
    {
    if (!gCr)
        return;
    setRGB(r, g, b);
    cairo_move_to(gCr, x, y + gtk_line_ascent(gCr, family, size, bold ? 700 : 400, italic));
    cairo_show_text(gCr, s);
    }
/* Build one op run into the cairo context and stroke it.  A dashed stroke needs nothing special here:
 * cairo restarts the dash phase at every MOVE, which is the browser rule — measured, not assumed, by
 * test_gtk_real's two-subpath dash (the two rows come back identical to the pixel with the run stroked
 * whole).  */
static void gtk_stroke_run(const int* ops, int n)
    {
    int i = 0;
    while (i < n)
        {
        int op = ops[i++];
        if (op == 0 && i + 1 < n + 1)
            {
            cairo_move_to(gCr, ops[i], ops[i + 1]);
            i += 2;
            }
        else if (op == 1 && i + 1 < n + 1)
            {
            cairo_line_to(gCr, ops[i], ops[i + 1]);
            i += 2;
            }
        else if (op == 2 && i + 5 < n + 1)
            {
            cairo_curve_to(gCr, ops[i], ops[i + 1], ops[i + 2], ops[i + 3], ops[i + 4], ops[i + 5]);
            i += 6;
            }
        else if (op == 3)
            {
            cairo_close_path(gCr);
            }
        else
            {
            break;
            }
        }
    cairo_stroke(gCr);
    }
/* Ints occupied by the op at i, or 0 if it runs off the end. */
/* The width is in device pixels and may be fractional — cairo_set_line_width is a double, so a
 * 1.536-px border is exactly that.
 * dash/ndash/phase: the on/off run in device pixels and the offset into it (ndash 0 = solid).  cairo
 * takes a negative offset the same way Canvas2D takes a negative lineDashOffset: the run starts
 * before its beginning.  */
void ux_gtk_stroke_path(int* ops, int n, double width, int startCap, int endCap, int join,
                        int* dash, int ndash, int phase, int r, int g, int b, int a)
    {
    if (!gCr || n <= 0 || width <= 0.0)
        return;
    setRGBA(r, g, b, a);
    cairo_set_line_width(gCr, width);
    /* join: 0 miter, 1 round, 2 bevel (UXJOIN_*) */
    cairo_set_line_join(gCr, join == 0   ? CAIRO_LINE_JOIN_MITER
                             : join == 2 ? CAIRO_LINE_JOIN_BEVEL
                                         : CAIRO_LINE_JOIN_ROUND);
    int cap = startCap > endCap ? startCap : endCap;
    cairo_set_line_cap(gCr, cap == 1   ? CAIRO_LINE_CAP_ROUND
                            : cap == 2 ? CAIRO_LINE_CAP_SQUARE
                                       : CAIRO_LINE_CAP_BUTT);
    int dashed = ndash > 0;
    if (dashed)
        {
        double pat[8];
        int k = ndash > 8 ? 8 : ndash;
        for (int j = 0; j < k; j++)
            {
            pat[j] = dash[j] > 0 ? (double)dash[j] : 1.0;
            }
        cairo_set_dash(gCr, pat, k, (double)phase);
        }
    else
        {
        cairo_set_dash(gCr, NULL, 0, 0.0);
        }
    gtk_stroke_run(ops, n);
    }
/* Text metrics and the drawing calls share one face, so a measure and a paint can never disagree:
 * the toy font API has two weights, so the CSS scale folds at semibold here exactly as it does in
 * ux_gtk_text_weight. */
static void gtk_set_font(cairo_t* c, const char* family, int size, int weight, int italic)
    {
    cairo_select_font_face(c, family && family[0] ? family : "sans-serif",
                           italic ? CAIRO_FONT_SLANT_ITALIC : CAIRO_FONT_SLANT_NORMAL,
                           weight >= 600 ? CAIRO_FONT_WEIGHT_BOLD : CAIRO_FONT_WEIGHT_NORMAL);
    cairo_set_font_size(c, size > 0 ? size : 13);
    }
static int gtk_line_ascent(cairo_t* c, const char* family, int size, int weight, int italic)
    {
    gtk_set_font(c, family, size, weight, italic);
    cairo_font_extents_t fe;
    cairo_font_extents(c, &fe);   /* void: an unset font reports zeros, which the floor below covers */
    if (fe.ascent <= 0)
        {
        return (int)((size > 0 ? size : 13) * 0.8);
        }
    return (int)(fe.ascent + 0.5);
    }
int ux_gtk_text_width_weight(const char* s, const char* family, int size, int weight, int italic)
    {
    static cairo_surface_t* ms;
    static cairo_t* mc;
    if (!mc)
        {
        ms = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, 1, 1);
        mc = cairo_create(ms);
        }
    gtk_set_font(mc, family, size, weight, italic);
    cairo_text_extents_t te;
    cairo_text_extents(mc, s, &te);
    return (int)(te.x_advance + 0.5);
    }
/* The FACE's ascent: how far below the top of the line the baseline sits — the same function the text
 * entries place with, so the measure answers with the distance a paint is offset by. */
int ux_gtk_text_ascent(const char* family, int size, int weight, int italic)
    {
    static cairo_surface_t* as2;
    static cairo_t* ac;
    if (!ac)
        {
        as2 = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, 1, 1);
        ac = cairo_create(as2);
        }
    return gtk_line_ascent(ac, family, size, weight, italic);
    }
int ux_gtk_text_width(const char* s, const char* family, int size, int bold, int italic)
    {
    static cairo_surface_t* ms;
    static cairo_t* mc;
    if (!mc)
        {
        ms = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, 1, 1);
        mc = cairo_create(ms);
        }
    cairo_select_font_face(mc, family && family[0] ? family : "sans-serif",
                           italic ? CAIRO_FONT_SLANT_ITALIC : CAIRO_FONT_SLANT_NORMAL,
                           bold ? CAIRO_FONT_WEIGHT_BOLD : CAIRO_FONT_WEIGHT_NORMAL);
    cairo_set_font_size(mc, size > 0 ? size : 13);
    cairo_text_extents_t te;
    cairo_text_extents(mc, s, &te);
    return (int)(te.x_advance + 0.5);
    }

/* ── time / zone (GLib owns the clock and the rules) ─────────────────────── */
int ux_gtk_now_ms(void)
    {
    return (int)((g_get_monotonic_time() / 1000) & 0x7FFFFFFF);
    }
void ux_gtk_now_utc(int* out7)
    {
    GDateTime* d = g_date_time_new_now_utc();
    out7[0] = g_date_time_get_year(d);
    out7[1] = g_date_time_get_month(d);
    out7[2] = g_date_time_get_day_of_month(d);
    out7[3] = g_date_time_get_hour(d);
    out7[4] = g_date_time_get_minute(d);
    out7[5] = g_date_time_get_second(d);
    out7[6] = g_date_time_get_microsecond(d);
    g_date_time_unref(d);
    }
int ux_gtk_local_offset_minutes(void)
    {
    GDateTime* d = g_date_time_new_now_local();
    int m = (int)(g_date_time_get_utc_offset(d) / G_TIME_SPAN_MINUTE);
    g_date_time_unref(d);
    return m;
    }

/* ── settings: one GKeyFile per domain under the user config dir ─────────── */
/* The Linux idiom without the schema ceremony: GSettings requires compiled
 * schemas installed system-side, which an app-defined, string-keyed store
 * cannot provide — a keyfile per domain in XDG config is what desktop apps
 * without schemas actually do.  UX_GTK_SETTINGS_DIR overrides the base for
 * hermetic tests. */
static char* setting_path(const char* domain)
    {
    const char* base = g_getenv("UX_GTK_SETTINGS_DIR");
    gchar* dir = (base && *base) ? g_strdup(base)
                                 : g_build_filename(g_get_user_config_dir(), "uxkit", NULL);
    g_mkdir_with_parents(dir, 0700);
    char* p = g_strdup_printf("%s/%s.conf", dir, domain);
    g_free(dir);
    return p;
    }
int ux_gtk_setting_get(const char* domain, const char* key, char* out, int cap)
    {
    char* path = setting_path(domain);
    GKeyFile* kf = g_key_file_new();
    int ok = 0;
    if (g_key_file_load_from_file(kf, path, G_KEY_FILE_NONE, NULL))
        {
        gchar* v = g_key_file_get_string(kf, "settings", key, NULL);
        if (v)
            {
            g_strlcpy(out, v, cap);
            g_free(v);
            ok = 1;
            }
        }
    g_key_file_free(kf);
    g_free(path);
    return ok;
    }
int ux_gtk_setting_set(const char* domain, const char* key, const char* value)
    {
    char* path = setting_path(domain);
    GKeyFile* kf = g_key_file_new();
    g_key_file_load_from_file(kf, path, G_KEY_FILE_KEEP_COMMENTS, NULL);
    g_key_file_set_string(kf, "settings", key, value);
    int ok = g_key_file_save_to_file(kf, path, NULL) ? 1 : 0;
    g_key_file_free(kf);
    g_free(path);
    return ok;
    }
int ux_gtk_setting_remove(const char* domain, const char* key)
    {
    char* path = setting_path(domain);
    GKeyFile* kf = g_key_file_new();
    int ok = 0;
    if (g_key_file_load_from_file(kf, path, G_KEY_FILE_KEEP_COMMENTS, NULL) && g_key_file_remove_key(kf, "settings", key, NULL))
        {
        ok = g_key_file_save_to_file(kf, path, NULL) ? 1 : 0;
        }
    g_key_file_free(kf);
    g_free(path);
    return ok;
    }

/* ── the offscreen proof rig ─────────────────────────────────────────────── */
static cairo_surface_t* gShot;
void ux_gtk_render(int handle)
    {
    int w = 0, h = 0;
    ux_gtk_content_geometry(handle, &w, &h);
    if (w <= 0 || h <= 0 || !gContent[handle])
        return;
    if (gShot)
        cairo_surface_destroy(gShot);
    gShot = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, w, h);
    cairo_t* cr = cairo_create(gShot);
    cairo_set_source_rgb(cr, 1, 1, 1);
    cairo_paint(cr);
    gCr = cr;
    gContent[handle](handle, 0, 0, w, h, gContentUd[handle]);
    gCr = NULL;
    cairo_destroy(cr);
    cairo_surface_flush(gShot);
    }
/* The capture rig: the REAL widget scene — native controls included — via
 * GtkWidgetPaintable -> GskRenderNode -> cairo.  The window must be
 * presented and allocated, so pump the loop dry first. */
static gboolean ux_gtk_heartbeat(gpointer ud)
    {
    (void)ud;
    return G_SOURCE_CONTINUE;
    }
void ux_gtk_render_scene(int handle)
    {
    if (!gWin[handle] || !gFix[handle])
        return;
    while (g_main_context_iteration(NULL, FALSE))
        {
        }
    /* the widget must be ALLOCATED or the paintable snapshots nothing — and
     * allocation rides the frame clock, which is not a "pending" source, so
     * the dry pump can miss it.  Block until the clock has ticked us a size.
     * The 5ms heartbeat keeps every blocking iteration BOUNDED: with the app
     * denied window-server frames (inactive/background), one TRUE iteration
     * with no other pending source blocks forever. */
    guint beat = g_timeout_add(5, ux_gtk_heartbeat, NULL);
    int spins = 0;
    while (gtk_widget_get_width(GTK_WIDGET(gFix[handle])) <= 0 && spins < 120)
        {
        g_main_context_iteration(NULL, TRUE);
        spins++;
        }
    int w = 0, h = 0;
    ux_gtk_content_geometry(handle, &w, &h);
    if (w <= 0 || h <= 0)
        return;
    GdkPaintable* p = gtk_widget_paintable_new(GTK_WIDGET(gFix[handle]));
    /* the paintable mirrors RENDERED frames: queue a draw and let the frame
     * clock actually paint one before asking for the node */
    gtk_widget_queue_draw(GTK_WIDGET(gFix[handle]));
    for (int i = 0; i < 30; i++)
        {
        g_main_context_iteration(NULL, TRUE);
        }
    g_source_remove(beat);
    GtkSnapshot* snap = gtk_snapshot_new();
    gdk_paintable_snapshot(p, GDK_SNAPSHOT(snap), w, h);
    GskRenderNode* node = gtk_snapshot_free_to_node(snap);
    if (gShot)
        cairo_surface_destroy(gShot);
    gShot = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, w, h);
    cairo_t* cr = cairo_create(gShot);
    cairo_set_source_rgb(cr, 1, 1, 1);
    cairo_paint(cr);
    if (node)
        {
        gsk_render_node_draw(node, cr);
        gsk_render_node_unref(node);
        }
    cairo_destroy(cr);
    cairo_surface_flush(gShot);
    g_object_unref(p);
    }
/* The window's content as it is on screen, region (x, y, w, h) of the content (below any menu
 * bar), into out as w * h opaque 0xAARRGGBB words.  The TOPLEVEL renders through its paintable --
 * its own background, every widget on it, a GtkGLArea's frame as the texture it composited -- into
 * a cairo surface shifted so the region lands at its origin.  A widget paintable shows the frames
 * rendered since it was made, one behind: so each window keeps one, and each snapshot asks for a
 * frame and waits (bounded) for the frame clock to paint it and one more.  The picture is the window
 * as it is now, at the cost of two frames. */
static GdkPaintable* gSnapP[UXGTK_MAXW];
static int gSnapPainted;
static void snap_after_paint(GdkFrameClock* fc, gpointer ud)
    {
    (void)fc;
    (void)ud;
    gSnapPainted++;
    }
static gboolean snap_give_up(gpointer ud)
    {
    *(int*)ud = 1;
    return G_SOURCE_REMOVE;
    }
int ux_gtk_window_snapshot(int handle, int x, int y, int w, int h, uint32_t* out)
    {
    if (handle <= 0 || handle >= UXGTK_MAXW || !gWin[handle] || !gFix[handle] || w <= 0 || h <= 0 || !out)
        return 0;
    GtkWidget* top = GTK_WIDGET(gWin[handle]);
    if (gtk_widget_get_width(GTK_WIDGET(gFix[handle])) <= 0)
        {
        guint beat = g_timeout_add(5, ux_gtk_heartbeat, NULL);
        for (int spins = 0; gtk_widget_get_width(GTK_WIDGET(gFix[handle])) <= 0 && spins < 120; spins++)
            g_main_context_iteration(NULL, TRUE);
        for (int i = 0; i < 10; i++)
            g_main_context_iteration(NULL, FALSE);
        g_source_remove(beat);
        }
    int tw = gtk_widget_get_width(top), th = gtk_widget_get_height(top);
    graphene_point_t o = GRAPHENE_POINT_INIT(0, 0), at;
    if (tw <= 0 || th <= 0 || !gtk_widget_compute_point(GTK_WIDGET(gFix[handle]), top, &o, &at))
        return 0;
    if (!gSnapP[handle])
        {
        gSnapP[handle] = gtk_widget_paintable_new(top);
        GdkFrameClock* fc = gtk_widget_get_frame_clock(top);
        if (fc)
            g_signal_connect(fc, "after-paint", G_CALLBACK(snap_after_paint), NULL);
        }
    /* a frame, painted now: ask for one and wait for the frame clock to paint it, until the paintable
     * has a picture (a new one needs a frame or two first) or half a second has gone */
    GdkPaintable* p = gSnapP[handle];
    GskRenderNode* node = NULL;
    int late = 0;
    guint beat = g_timeout_add(5, ux_gtk_heartbeat, NULL);
    guint limit = g_timeout_add(500, snap_give_up, &late);
    while (!node && !late)
        {
        /* two paints: the paintable answers with the frame BEFORE the one just painted, so the frame
         * asked for is the paintable's only after the next one */
        int was = gSnapPainted;
        gtk_widget_queue_draw(top);
        while (gSnapPainted < was + 1 && !late)
            g_main_context_iteration(NULL, TRUE);
        gtk_widget_queue_draw(top);
        while (gSnapPainted < was + 2 && !late)
            g_main_context_iteration(NULL, TRUE);
        GtkSnapshot* snap = gtk_snapshot_new();
        gdk_paintable_snapshot(p, GDK_SNAPSHOT(snap), tw, th);
        node = gtk_snapshot_free_to_node(snap);
        }
    if (!late)
        g_source_remove(limit);
    g_source_remove(beat);
    if (!node)
        return 0;
    cairo_surface_t* cs = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, w, h);
    cairo_t* cr = cairo_create(cs);
    cairo_set_source_rgb(cr, 1, 1, 1);
    cairo_paint(cr);
    cairo_translate(cr, -(at.x + x), -(at.y + y));
    gsk_render_node_draw(node, cr);
    gsk_render_node_unref(node);
    cairo_destroy(cr);
    cairo_surface_flush(cs);
    const unsigned char* d = cairo_image_surface_get_data(cs);
    int stride = cairo_image_surface_get_stride(cs);
    for (int j = 0; j < h; j++)
        {
        const uint32_t* row = (const uint32_t*)(d + j * stride);
        for (int i = 0; i < w; i++)
            out[j * w + i] = 0xFF000000u | (row[i] & 0x00FFFFFFu); /* opaque: painted over white */
        }
    cairo_surface_destroy(cs);
    return 1;
    }
/* ── the modal alert: GtkAlertDialog + a nested main loop ────────────────────
 * choose() is async by design; alertRun's contract is synchronous, so the
 * completion quits a nested GMainLoop — the GTK twin of NSAlert's runModal.
 * The rigs arm ux_gtk_alert_auto first: a timeout that (optionally) renders
 * the OPEN dialog into the shot surface and then cancels the choose, so the
 * gate and the portrait both run headless and deterministic. */
static GMainLoop* gAlertLoop;
static GCancellable* gAlertCancel;
static int gAlertResult; /* 0-based */
static int gAlertAutoMs;
static int gAlertAutoShot;

static void gtkRenderWidgetToShot(GtkWidget* wgt)
    {
    guint beat = g_timeout_add(5, ux_gtk_heartbeat, NULL);
    int spins = 0;
    while (gtk_widget_get_width(wgt) <= 0 && spins < 120)
        {
        g_main_context_iteration(NULL, TRUE);
        spins++;
        }
    int w = gtk_widget_get_width(wgt), h = gtk_widget_get_height(wgt);
    if (w <= 0 || h <= 0)
        {
        g_source_remove(beat);
        return;
        }
    GdkPaintable* p = gtk_widget_paintable_new(wgt);
    gtk_widget_queue_draw(wgt);
    for (int i = 0; i < 30; i++)
        g_main_context_iteration(NULL, TRUE);
    g_source_remove(beat);
    GtkSnapshot* snap = gtk_snapshot_new();
    gdk_paintable_snapshot(p, GDK_SNAPSHOT(snap), w, h);
    GskRenderNode* node = gtk_snapshot_free_to_node(snap);
    if (gShot)
        cairo_surface_destroy(gShot);
    gShot = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, w, h);
    cairo_t* cr = cairo_create(gShot);
    cairo_set_source_rgb(cr, 1, 1, 1);
    cairo_paint(cr);
    if (node)
        {
        gsk_render_node_draw(node, cr);
        gsk_render_node_unref(node);
        }
    cairo_destroy(cr);
    cairo_surface_flush(gShot);
    g_object_unref(p);
    }

static void alert_done(GObject* src, GAsyncResult* res, gpointer ud)
    {
    GError* err = NULL;
    int idx = gtk_alert_dialog_choose_finish(GTK_ALERT_DIALOG(src), res, &err);
    /* cancelled -> the cancel button */
    if (err)
        {
        idx = GPOINTER_TO_INT(ud);
        g_error_free(err);
        }
    gAlertResult = idx;
    if (gAlertLoop)
        g_main_loop_quit(gAlertLoop);
    }
static gboolean alert_auto_cb(gpointer ud)
    {
    if (gAlertAutoShot)
        {
        GListModel* tops = gtk_window_get_toplevels();
        guint n = g_list_model_get_n_items(tops);
        for (guint i = 0; i < n; i++)
            {
            GtkWindow* w = g_list_model_get_item(tops, i);
            int ours = 0;
            for (int k = 0; k < UXGTK_MAXW; k++)
                if (gWin[k] == w)
                    ours = 1;
            if (!ours)
                gtkRenderWidgetToShot(GTK_WIDGET(w)); /* the dialog */
            g_object_unref(w);
            }
        }
    if (gAlertCancel)
        g_cancellable_cancel(gAlertCancel);
    return G_SOURCE_REMOVE;
    }
void ux_gtk_alert_auto(int ms, int shot)
    {
    gAlertAutoMs = ms;
    gAlertAutoShot = shot;
    }

int ux_gtk_alert(int parentHandle, const char* lines, const char* buttons, int defBtn)
    {
    /* first pipe-separated line = message; the rest, newline-joined = detail */
    char** ls = g_strsplit(lines, "|", -1);
    char* detail = (ls[0] && ls[1]) ? g_strjoinv("\n", ls + 1) : NULL;
    char** bs = g_strsplit(buttons, "|", -1);
    int nbtn = 0;
    while (bs[nbtn])
        nbtn++;
    if (nbtn == 0)
        {
        g_strfreev(ls);
        g_strfreev(bs);
        g_free(detail);
        return 1;
        }
    GtkAlertDialog* d = gtk_alert_dialog_new("%s", ls[0] ? ls[0] : "");
    if (detail)
        gtk_alert_dialog_set_detail(d, detail);
    gtk_alert_dialog_set_buttons(d, (const char* const*)bs);
    gtk_alert_dialog_set_default_button(d, defBtn - 1);
    gtk_alert_dialog_set_cancel_button(d, nbtn - 1);
    gtk_alert_dialog_set_modal(d, TRUE);
    GtkWindow* parent = (parentHandle > 0 && parentHandle < UXGTK_MAXW) ? gWin[parentHandle] : NULL;
    gAlertResult = nbtn - 1;
    gAlertCancel = g_cancellable_new();
    if (gAlertAutoMs > 0)
        g_timeout_add(gAlertAutoMs, alert_auto_cb, NULL);
    gAlertLoop = g_main_loop_new(NULL, FALSE);
    gtk_alert_dialog_choose(d, parent, gAlertCancel, alert_done, GINT_TO_POINTER(nbtn - 1));
    g_main_loop_run(gAlertLoop);
    g_main_loop_unref(gAlertLoop);
    gAlertLoop = NULL;
    g_object_unref(gAlertCancel);
    gAlertCancel = NULL;
    g_object_unref(d);
    g_free(detail);
    g_strfreev(ls);
    g_strfreev(bs);
    gAlertAutoMs = 0;
    gAlertAutoShot = 0;
    return gAlertResult + 1; /* the neutral 1-based index */
    }

/* ── the native table: GtkColumnView ─────────────────────────────────────────
 * A UXTableView realized as a real GtkColumnView in a GtkScrolledWindow.  Like AppKit's
 * NSTableView it holds no data of its own: the model is a list of N placeholder items, and each
 * cell's text is pulled from the peer UXTableView through the hooks (the same datasource that
 * feeds the drawn table).  The user's selection goes back through the selectset hook; one the
 * app makes is pushed in with ux_gtk_table_select, muted so it is not echoed back. */
typedef int (*tbl_rows_fn)(void*);
typedef const char* (*tbl_cell_fn)(void*, int, int);
typedef int (*tbl_cols_fn)(void*);
typedef const char* (*tbl_title_fn)(void*, int);
typedef int (*tbl_width_fn)(void*, int);
typedef int (*tbl_multi_fn)(void*);
typedef void (*tbl_selset_fn)(void*, int*, int);
static tbl_rows_fn gTblRows;
static tbl_cell_fn gTblCell;
static tbl_cols_fn gTblCols;
static tbl_title_fn gTblTitle;
static tbl_width_fn gTblWidth;
static tbl_multi_fn gTblMulti;
static tbl_selset_fn gTblSelSet;
static int gTblMute;
void ux_gtk_set_table_hooks(void* rows, void* cell, void* cols, void* title, void* width, void* multi, void* selset)
    {
    gTblRows = (tbl_rows_fn)rows;
    gTblCell = (tbl_cell_fn)cell;
    gTblCols = (tbl_cols_fn)cols;
    gTblTitle = (tbl_title_fn)title;
    gTblWidth = (tbl_width_fn)width;
    gTblMulti = (tbl_multi_fn)multi;
    gTblSelSet = (tbl_selset_fn)selset;
    }
/* A table row dragged out: its first column, if the table drags its rows. */
static GdkContentProvider* tbl_drag_prepare(GtkDragSource* src, double x, double y, gpointer li)
    {
    (void)x; (void)y;
    GtkWidget* w = gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(src));
    GtkWidget* cv = g_object_get_data(G_OBJECT(w), "ux-cv");
    void* peer = cv ? g_object_get_data(G_OBJECT(cv), "ux-peer") : NULL;
    if (!peer || !gTblDrags || !gTblDrags(peer) || !gTblCell)
        return NULL;
    int row = (int)gtk_list_item_get_position(GTK_LIST_ITEM(li));
    if (gRowDragBegan)
        gRowDragBegan(peer, row);
    const char* t = gTblCell(peer, row, 0);
    return row_content(t ? t : "");
    }
static void row_drag_begin(GtkDragSource* src, GdkDrag* drag, gpointer ud)
    {
    (void)drag; (void)ud;
    GtkWidget* w = gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(src));
    GdkPaintable* p = gtk_widget_paintable_new(w);
    gtk_drag_source_set_icon(src, p, 0, 0);
    g_object_unref(p);
    }
/* Cells that draw themselves (UXTableDataSource.viewForCell / attributedValueForCell): a drawing area
   beside the cell's label, shown in its place, whose draw hands its cairo to the toolkit, which draws
   the table's own cell there; and rows of their own heights (heightOfRow). */
typedef int (*tbl_drawn_fn)(void* peer, int row, int col);
typedef void (*tbl_drawcell_fn)(void* peer, int row, int col, int w, int h);
typedef int (*tbl_rowh_fn)(void* peer, int row);
static tbl_drawn_fn gTblDrawn;
static tbl_drawcell_fn gTblDrawCell;
static tbl_rowh_fn gTblRowH;
void ux_gtk_set_table_cell_hooks(void* drawn, void* drawcell, void* height)
    {
    gTblDrawn = (tbl_drawn_fn)drawn;
    gTblDrawCell = (tbl_drawcell_fn)drawcell;
    gTblRowH = (tbl_rowh_fn)height;
    }
static void cell_draw_cb(GtkDrawingArea* a, cairo_t* cr, int w, int h, gpointer ud)
    {
    (void)ud;
    void* peer = g_object_get_data(G_OBJECT(a), "ux-peer");
    if (!peer || !gTblDrawCell)
        return;
    cairo_t* was = gCr;
    gCr = cr;
    gTblDrawCell(peer, GPOINTER_TO_INT(g_object_get_data(G_OBJECT(a), "ux-row")),
                 GPOINTER_TO_INT(g_object_get_data(G_OBJECT(a), "ux-col")), w, h);
    gCr = was;
    }
/* A secondary click on a row: the table's swipe actions as a context menu (GTK has no swipe). */
typedef int (*tbl_rclick_fn)(void* peer, int row, int x, int y);
static tbl_rclick_fn gTblRClick;
void ux_gtk_set_table_rclick_hook(void* fn)
    {
    gTblRClick = (tbl_rclick_fn)fn;
    }
static void tbl_rclick_at(GtkWidget* box, double x, double y)
    {
    GtkWidget* cv = g_object_get_data(G_OBJECT(box), "ux-cv");
    void* peer = cv ? g_object_get_data(G_OBJECT(cv), "ux-peer") : NULL;
    int handle = cv ? GPOINTER_TO_INT(g_object_get_data(G_OBJECT(cv), "ux-handle")) : 0;
    if (!peer || !gTblRClick || handle <= 0 || handle >= UXGTK_MAXW || !gFix[handle])
        return;
    graphene_point_t in = GRAPHENE_POINT_INIT((float)x, (float)y), out;
    if (!gtk_widget_compute_point(box, GTK_WIDGET(gFix[handle]), &in, &out))
        out = in;
    gTblRClick(peer, GPOINTER_TO_INT(g_object_get_data(G_OBJECT(box), "ux-row")), (int)out.x, (int)out.y);
    }
static void tbl_rclick(GtkGestureClick* g, int n, double x, double y, gpointer ud)
    {
    (void)n; (void)ud;
    tbl_rclick_at(gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(g)), x, y);
    }
/* Shift-F10 or the menu key on a table or an outline: the selected row's context menu. */
typedef int (*tbl_menukey_fn)(void* peer);
static tbl_menukey_fn gTblMenuKey;
void ux_gtk_set_table_menukey_hook(void* fn)
    {
    gTblMenuKey = (tbl_menukey_fn)fn;
    }
/* A key at a table or an outline that has the keyboard: offered to the toolkit (the app's tableKey, then
   the table's keyDown) before the column view's own handling (the arrows), in the capture phase.  Keys with
   Control, Alt or Super stay GTK's.  Taken: GTK does nothing more with it. */
typedef int (*tbl_key_fn)(void* peer, int key, int mods);
static tbl_key_fn gTblKey;
void ux_gtk_set_table_key_hook(void* fn)
    {
    gTblKey = (tbl_key_fn)fn;
    }
static gboolean tbl_menu_key(GtkEventControllerKey* k, guint kv, guint code, GdkModifierType mods, gpointer cv)
    {
    (void)k; (void)code;
    if (gTblKey)
        {
        if (mods & (GDK_CONTROL_MASK | GDK_ALT_MASK | GDK_SUPER_MASK | GDK_META_MASK))
            return FALSE;
        int c = (kv == GDK_KEY_Return || kv == GDK_KEY_KP_Enter) ? 0x0D : key_code(kv);
        void* p = cv ? g_object_get_data(G_OBJECT(cv), "ux-peer") : NULL;
        return (c && p && gTblKey(p, c, mods_of(mods))) ? TRUE : FALSE;
        }
    int menu = kv == GDK_KEY_Menu || (kv == GDK_KEY_F10 && (mods & GDK_SHIFT_MASK));
    void* peer = cv ? g_object_get_data(G_OBJECT(cv), "ux-peer") : NULL;
    return (menu && peer && gTblMenuKey && gTblMenuKey(peer)) ? TRUE : FALSE;
    }
static void tbl_add_menu_key(GtkWidget* cv)
    {
    GtkEventController* kc = gtk_event_controller_key_new();
    gtk_event_controller_set_propagation_phase(kc, GTK_PHASE_CAPTURE);
    g_signal_connect(kc, "key-pressed", G_CALLBACK(tbl_menu_key), cv);
    gtk_widget_add_controller(cv, kc);
    }
/* Scroll the table or outline at node the least that brings row into view.  GTK's own scroll_to measures
   the rows it passes and brings the row in at the view's top; for a row that was below the view, the least
   scroll has its bottom at the view's bottom, so once GTK has laid the rows out (an idle later) the
   scroller is moved up by the view less the row's height. */
typedef struct { GtkAdjustment* adj; GListModel* model; guint row; } TblScrollFix;
static gboolean tbl_scroll_fix(gpointer p)
    {
    TblScrollFix* f = (TblScrollFix*)p;
    guint n = g_list_model_get_n_items(f->model);
    double up = gtk_adjustment_get_upper(f->adj), page = gtk_adjustment_get_page_size(f->adj);
    if (n > 0 && up > 0 && page > 0)
        {
        double rh = up / (double)n, top = rh * f->row, bottom = top + rh, v = gtk_adjustment_get_value(f->adj);
        if (bottom > v + page || top < v || v > top) /* row at the top after scroll_to: lift it to the bottom */
            gtk_adjustment_set_value(f->adj, bottom - page > 0 ? bottom - page : 0);
        }
    g_object_unref(f->adj);
    g_object_unref(f->model);
    g_free(f);
    return G_SOURCE_REMOVE;
    }
void ux_gtk_table_scroll_to(int handle, int node, int row)
    {
    if (handle <= 0 || handle >= UXGTK_MAXW || node < 0 || node >= UXGTK_MAXN || !gCtl[handle][node] || row < 0)
        return;
    GtkWidget* cv = g_object_get_data(G_OBJECT(gCtl[handle][node]), "ux-view");
    if (!cv || !GTK_IS_COLUMN_VIEW(cv))
        return;
    GListModel* m = G_LIST_MODEL(gtk_column_view_get_model(GTK_COLUMN_VIEW(cv)));
    guint n = m ? g_list_model_get_n_items(m) : 0;
    GtkAdjustment* a = GTK_IS_SCROLLED_WINDOW(gCtl[handle][node]) ? gtk_scrolled_window_get_vadjustment(GTK_SCROLLED_WINDOW(gCtl[handle][node])) : NULL;
    if (!m || (guint)row >= n)
        return;
    double up = a ? gtk_adjustment_get_upper(a) : 0, page = a ? gtk_adjustment_get_page_size(a) : 0, v = a ? gtk_adjustment_get_value(a) : 0;
    double rh = (n > 0 && up > 0) ? up / (double)n : 0;
    if (rh > 0 && page > 0 && rh * row >= v && rh * (row + 1) <= v + page)
        return; /* already whole in view */
    int below = rh > 0 && rh * row >= v;
    gtk_column_view_scroll_to(GTK_COLUMN_VIEW(cv), (guint)row, NULL, GTK_LIST_SCROLL_NONE, NULL);
    if (below && a)
        {
        TblScrollFix* f = g_new0(TblScrollFix, 1);
        f->adj = g_object_ref(a);
        f->model = g_object_ref(m);
        f->row = (guint)row;
        g_idle_add(tbl_scroll_fix, f);
        }
    }
/* For tests: the table's scroller (value, page size, total height), to work out the rows in view. */
void ux_gtk_test_table_scroll(int handle, int node, int* value, int* page, int* upper)
    {
    *value = *page = *upper = -1;
    if (handle <= 0 || handle >= UXGTK_MAXW || node < 0 || node >= UXGTK_MAXN || !gCtl[handle][node])
        return;
    if (!GTK_IS_SCROLLED_WINDOW(gCtl[handle][node]))
        return;
    GtkAdjustment* a = gtk_scrolled_window_get_vadjustment(GTK_SCROLLED_WINDOW(gCtl[handle][node]));
    *value = (int)gtk_adjustment_get_value(a);
    *page = (int)gtk_adjustment_get_page_size(a);
    *upper = (int)gtk_adjustment_get_upper(a);
    }
/* For tests: a key at the table or outline at node, as GTK delivers it (keyval, modifiers); 1 if taken. */
int ux_gtk_test_table_key(int handle, int node, int kv, int shift)
    {
    if (handle <= 0 || handle >= UXGTK_MAXW || node < 0 || node >= UXGTK_MAXN || !gCtl[handle][node])
        return 0;
    GtkWidget* cv = g_object_get_data(G_OBJECT(gCtl[handle][node]), "ux-view");
    return cv && tbl_menu_key(NULL, (guint)kv, 0, shift ? GDK_SHIFT_MASK : 0, cv) ? 1 : 0;
    }
static void tbl_setup(GtkSignalListItemFactory* f, GtkListItem* item, gpointer ud)
    {
    (void)ud;
    GtkWidget* box = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
    GtkWidget* l = gtk_label_new("");
    gtk_label_set_xalign(GTK_LABEL(l), 0.0f);
    gtk_label_set_ellipsize(GTK_LABEL(l), PANGO_ELLIPSIZE_END);
    gtk_widget_set_vexpand(l, TRUE);
    GtkWidget* area = gtk_drawing_area_new();
    gtk_widget_set_hexpand(area, TRUE);
    gtk_widget_set_vexpand(area, TRUE);
    gtk_widget_set_visible(area, FALSE);
    gtk_drawing_area_set_draw_func(GTK_DRAWING_AREA(area), cell_draw_cb, NULL, NULL);
    gtk_box_append(GTK_BOX(box), l);
    gtk_box_append(GTK_BOX(box), area);
    gtk_list_item_set_child(item, box);
    g_object_set_data(G_OBJECT(box), "ux-label", l);
    g_object_set_data(G_OBJECT(box), "ux-area", area);
    g_object_set_data(G_OBJECT(box), "ux-cv", g_object_get_data(G_OBJECT(f), "ux-view"));
    g_object_set_data(G_OBJECT(l), "ux-cv", g_object_get_data(G_OBJECT(f), "ux-view"));
    GtkDragSource* ds = gtk_drag_source_new();
    gtk_drag_source_set_actions(ds, GDK_ACTION_COPY);
    g_signal_connect(ds, "prepare", G_CALLBACK(tbl_drag_prepare), item);
    g_signal_connect(ds, "drag-begin", G_CALLBACK(row_drag_begin), NULL);
    gtk_widget_add_controller(box, GTK_EVENT_CONTROLLER(ds));
    GtkGesture* rc = gtk_gesture_click_new();
    gtk_gesture_single_set_button(GTK_GESTURE_SINGLE(rc), GDK_BUTTON_SECONDARY);
    g_signal_connect(rc, "pressed", G_CALLBACK(tbl_rclick), NULL);
    gtk_widget_add_controller(box, GTK_EVENT_CONTROLLER(rc));
    }
static void tbl_bind(GtkSignalListItemFactory* f, GtkListItem* item, gpointer col)
    {
    GtkWidget* cv = g_object_get_data(G_OBJECT(f), "ux-view");
    void* peer = cv ? g_object_get_data(G_OBJECT(cv), "ux-peer") : NULL;
    int row = (int)gtk_list_item_get_position(item), c = GPOINTER_TO_INT(col);
    const char* t = (peer && gTblCell) ? gTblCell(peer, row, c) : "";
    GtkWidget* box = gtk_list_item_get_child(item);
    GtkWidget* l = g_object_get_data(G_OBJECT(box), "ux-label");
    GtkWidget* area = g_object_get_data(G_OBJECT(box), "ux-area");
    gtk_label_set_text(GTK_LABEL(l), t ? t : "");
    int drawn = peer && gTblDrawn && gTblDrawn(peer, row, c);
    gtk_widget_set_visible(l, !drawn);
    gtk_widget_set_visible(area, drawn);
    g_object_set_data(G_OBJECT(box), "ux-row", GINT_TO_POINTER(row));
    g_object_set_data(G_OBJECT(box), "ux-col", GINT_TO_POINTER(c));
    g_object_set_data(G_OBJECT(area), "ux-peer", peer);
    g_object_set_data(G_OBJECT(area), "ux-row", GINT_TO_POINTER(row));
    g_object_set_data(G_OBJECT(area), "ux-col", GINT_TO_POINTER(c));
    int h = (peer && gTblRowH) ? gTblRowH(peer, row) : 0;
    gtk_widget_set_size_request(box, -1, h > 0 ? h : -1);
    if (drawn)
        gtk_widget_queue_draw(area);
    }
static void tbl_sel_changed(GtkSelectionModel* m, guint pos, guint n, gpointer cv)
    {
    (void)pos; (void)n;
    if (gTblMute || !gTblSelSet)
        return;
    void* peer = g_object_get_data(G_OBJECT(cv), "ux-peer");
    GtkBitset* bs = gtk_selection_model_get_selection(m);
    guint64 cnt = gtk_bitset_get_size(bs);
    int* rows = g_new0(int, cnt > 0 ? cnt : 1);
    int k = 0;
    GtkBitsetIter it;
    guint v;
    for (gboolean ok = gtk_bitset_iter_init_first(&it, bs, &v); ok; ok = gtk_bitset_iter_next(&it, &v))
        rows[k++] = (int)v;
    gtk_bitset_unref(bs);
    gTblSelSet(peer, rows, k);
    g_free(rows);
    }
static GtkColumnView* tbl_view(int handle, int node)
    {
    GtkWidget* sw = gCtl[handle][node];
    return sw ? GTK_COLUMN_VIEW(g_object_get_data(G_OBJECT(sw), "ux-view")) : NULL;
    }
static void tbl_columns(GtkWidget* cv, void* peer);
/* For tests: how far a table's or outline's row cells reach past what its scroll view shows (the
   furthest right edge of any row cell, in the scroll view's coordinates, less its width; 0 or less:
   the columns fit; more: they are clipped or scroll sideways), after pending layout. */
int ux_gtk_test_table_overflow(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    GtkWidget* sw = (handle > 0 && node >= 0) ? gCtl[handle][node] : NULL;
    GtkWidget* cv = sw ? g_object_get_data(G_OBJECT(sw), "ux-view") : NULL;
    if (!cv)
        return -9999;
    for (int i = 0; i < 40; i++)
        g_main_context_iteration(NULL, FALSE);
    float right = -1;
    GPtrArray* stack = g_ptr_array_new();
    g_ptr_array_add(stack, cv);
    while (stack->len)
        {
        GtkWidget* w = g_ptr_array_remove_index(stack, stack->len - 1);
        if (g_object_get_data(G_OBJECT(w), "ux-olitem") || g_object_get_data(G_OBJECT(w), "ux-area"))
            {
            graphene_rect_t r;
            if (gtk_widget_get_mapped(w) && gtk_widget_compute_bounds(w, sw, &r) && r.origin.x + r.size.width > right)
                right = r.origin.x + r.size.width;
            }
        for (GtkWidget* c = gtk_widget_get_first_child(w); c; c = gtk_widget_get_next_sibling(c))
            g_ptr_array_add(stack, c);
        }
    g_ptr_array_free(stack, TRUE);
    if (right < 0)
        return -9998;
    return (int)(right + 0.5f) - gtk_widget_get_width(sw);
    }
/* For tests: a native table's column count (-1: no table at the node). */
static GtkColumnView* tbl_view(int handle, int node);
int ux_gtk_test_table_columns(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    GtkColumnView* cv = tbl_view(handle, node);
    return cv ? (int)g_list_model_get_n_items(gtk_column_view_get_columns(cv)) : -1;
    }
/* allowsMultipleSelection set (or cleared) since the view was made: GTK's selection is a model of its
   own kind, so the same rows go under the other kind (the selection itself starts again empty). */
static void tbl_sync_multi(GtkColumnView* cv, void* peer)
    {
    GtkSelectionModel* cur = gtk_column_view_get_model(cv);
    if (!cur || !peer)
        return;
    int want = gTblMulti ? (gTblMulti(peer) != 0) : 0;
    int is = GTK_IS_MULTI_SELECTION(cur) ? 1 : 0;
    if (want == is)
        return;
    GListModel* rows = is ? gtk_multi_selection_get_model(GTK_MULTI_SELECTION(cur)) : gtk_single_selection_get_model(GTK_SINGLE_SELECTION(cur));
    if (!rows)
        return;
    g_object_ref(rows);
    GtkSelectionModel* sel;
    if (want)
        sel = GTK_SELECTION_MODEL(gtk_multi_selection_new(rows));
    else
        {
        GtkSingleSelection* ss = gtk_single_selection_new(rows);
        gtk_single_selection_set_autoselect(ss, FALSE);
        gtk_single_selection_set_can_unselect(ss, TRUE);
        sel = GTK_SELECTION_MODEL(ss);
        }
    g_signal_connect(sel, "selection-changed", G_CALLBACK(tbl_sel_changed), cv);
    gTblMute++;
    gtk_column_view_set_model(cv, sel);
    gTblMute--;
    g_object_unref(sel);
    }
/* For tests: whether the native view lets several rows be selected (-1: none there). */
int ux_gtk_test_table_multi(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    GtkColumnView* cv = tbl_view(handle, node);
    return cv ? (GTK_IS_MULTI_SELECTION(gtk_column_view_get_model(cv)) ? 1 : 0) : -1;
    }
void ux_gtk_table_reload(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node)) return;
    GtkColumnView* cv = tbl_view(handle, node);
    if (!cv)
        return;
    void* peer = g_object_get_data(G_OBJECT(cv), "ux-peer");
    GListStore* store = g_object_get_data(G_OBJECT(cv), "ux-store");
    tbl_sync_multi(cv, peer);
    int want = gTblCols ? gTblCols(peer) : 0;
    if (want > 0 && (int)g_list_model_get_n_items(gtk_column_view_get_columns(cv)) != want)
        tbl_columns(GTK_WIDGET(cv), peer);   /* columns added since the view was made */
    int n = gTblRows ? gTblRows(peer) : 0;
    guint have = g_list_model_get_n_items(G_LIST_MODEL(store));
    /* replace every row: a changed count and changed text both rebind */
    GObject** items = g_new0(GObject*, n > 0 ? n : 1);
    for (int i = 0; i < n; i++)
        items[i] = G_OBJECT(gtk_string_object_new(""));
    gTblMute++;
    g_list_store_splice(store, 0, have, (gpointer*)items, (guint)n);
    gTblMute--;
    for (int i = 0; i < n; i++)
        g_object_unref(items[i]);
    g_free(items);
    }
/* A column view whose columns all have empty titles shows no header row.  GTK has no switch for
   it; the header is the view's child named "header". */
static void hide_untitled_header(GtkWidget* cv, void* peer, int ncols)
    {
    for (int c = 0; c < ncols; c++)
        {
        const char* ti = gTblTitle ? gTblTitle(peer, c) : "";
        if (ti && ti[0])
            return;
        }
    for (GtkWidget* k = gtk_widget_get_first_child(cv); k; k = gtk_widget_get_next_sibling(k))
        if (strcmp(gtk_widget_get_css_name(k), "header") == 0)
            gtk_widget_set_visible(k, FALSE);
    }
/* The view's columns, as the peer has them now (made again when their number changed: a form makes the
 * table before the app adds its columns, and a view with none shows no row at all). */
static void tbl_columns(GtkWidget* cv, void* peer)
    {
    GListModel* cols = gtk_column_view_get_columns(GTK_COLUMN_VIEW(cv));
    while (g_list_model_get_n_items(cols) > 0)
        {
        GtkColumnViewColumn* old = g_list_model_get_item(cols, 0);
        gtk_column_view_remove_column(GTK_COLUMN_VIEW(cv), old);
        g_object_unref(old);
        }
    int ncols = gTblCols ? gTblCols(peer) : 1;
    for (int c = 0; c < ncols; c++)
        {
        GtkListItemFactory* f = gtk_signal_list_item_factory_new();
        g_object_set_data(G_OBJECT(f), "ux-view", cv);
        g_signal_connect(f, "setup", G_CALLBACK(tbl_setup), NULL);
        g_signal_connect(f, "bind", G_CALLBACK(tbl_bind), GINT_TO_POINTER(c));
        GtkColumnViewColumn* col = gtk_column_view_column_new(gTblTitle ? gTblTitle(peer, c) : "", f);
        int cw = gTblWidth ? gTblWidth(peer, c) : 80;
        if (cw > 0)
            gtk_column_view_column_set_fixed_width(col, cw);
        gtk_column_view_column_set_resizable(col, TRUE);
        if (c == ncols - 1)
            gtk_column_view_column_set_expand(col, TRUE);
        gtk_column_view_append_column(GTK_COLUMN_VIEW(cv), col);
        g_object_unref(col);
        }
    hide_untitled_header(cv, peer, ncols);
    }
void ux_gtk_make_table(int handle, int node, int x, int y, int w, int h, void* peer)
    {
    if (!UX_NODE_OK(handle, node)) return;
    GListStore* store = g_list_store_new(GTK_TYPE_STRING_OBJECT);
    int multi = gTblMulti ? gTblMulti(peer) : 0;
    GtkSelectionModel* sel;
    if (multi)
        sel = GTK_SELECTION_MODEL(gtk_multi_selection_new(G_LIST_MODEL(store)));
    else
        {
        GtkSingleSelection* ss = gtk_single_selection_new(G_LIST_MODEL(store));
        gtk_single_selection_set_autoselect(ss, FALSE);
        gtk_single_selection_set_can_unselect(ss, TRUE);
        sel = GTK_SELECTION_MODEL(ss);
        }
    GtkWidget* cv = gtk_column_view_new(sel);
    gtk_column_view_set_show_row_separators(GTK_COLUMN_VIEW(cv), FALSE);
    g_object_set_data(G_OBJECT(cv), "ux-peer", peer);
    g_object_set_data(G_OBJECT(cv), "ux-handle", GINT_TO_POINTER(handle));
    g_object_set_data(G_OBJECT(cv), "ux-store", store);
    tbl_columns(cv, peer);
    tbl_add_menu_key(cv);
    g_signal_connect(sel, "selection-changed", G_CALLBACK(tbl_sel_changed), cv);
    GtkWidget* sw = gtk_scrolled_window_new();
    gtk_scrolled_window_set_child(GTK_SCROLLED_WINDOW(sw), cv);
    gtk_scrolled_window_set_policy(GTK_SCROLLED_WINDOW(sw), GTK_POLICY_AUTOMATIC, GTK_POLICY_AUTOMATIC);
    g_object_set_data(G_OBJECT(sw), "ux-view", cv);
    park(handle, node, sw, x, y, w, h);
    ux_gtk_table_reload(handle, node);
    }
/* The app's selection, pushed into the view (muted: it is not the user's, so not echoed back). */
void ux_gtk_table_select(int handle, int node, int* rows, int n)
    {
    if (!UX_NODE_OK(handle, node)) return;
    GtkColumnView* cv = tbl_view(handle, node);
    if (!cv)
        return;
    GtkSelectionModel* m = gtk_column_view_get_model(cv);
    gTblMute++;
    gtk_selection_model_unselect_all(m);
    for (int i = 0; i < n; i++)
        gtk_selection_model_select_item(m, (guint)rows[i], FALSE);
    gTblMute--;
    }
/* Tests: the view's row count, a bound cell's text, and a USER's selection of a row. */
int ux_gtk_test_table_rows(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    GtkColumnView* cv = tbl_view(handle, node);
    return cv ? (int)g_list_model_get_n_items(G_LIST_MODEL(gtk_column_view_get_model(cv))) : -1;
    }
int ux_gtk_test_table_selected(int handle, int node, int row)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    GtkColumnView* cv = tbl_view(handle, node);
    return cv ? gtk_selection_model_is_selected(gtk_column_view_get_model(cv), (guint)row) : -1;
    }
void ux_gtk_test_table_user_select(int handle, int node, int row)
    {
    if (!UX_NODE_OK(handle, node)) return;
    GtkColumnView* cv = tbl_view(handle, node);
    if (cv)
        gtk_selection_model_select_item(gtk_column_view_get_model(cv), (guint)row, TRUE); /* as a click does */
    }
/* The text the view's cells show for (row, col): what the bind handler would put there. */
int ux_gtk_test_table_cell_is(int handle, int node, int row, int col, const char* want)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    GtkColumnView* cv = tbl_view(handle, node);
    void* peer = cv ? g_object_get_data(G_OBJECT(cv), "ux-peer") : NULL;
    const char* t = (peer && gTblCell) ? gTblCell(peer, row, col) : NULL;
    return t && strcmp(t, want) == 0;
    }
int ux_gtk_test_table_title_is(int handle, int node, int col, const char* want)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    GtkColumnView* cv = tbl_view(handle, node);
    if (!cv)
        return 0;
    GListModel* cols = gtk_column_view_get_columns(cv);
    GtkColumnViewColumn* c = g_list_model_get_item(cols, (guint)col);
    if (!c)
        return 0;
    int same = strcmp(gtk_column_view_column_get_title(c) ? gtk_column_view_column_get_title(c) : "", want) == 0;
    g_object_unref(c);
    return same;
    }

/* ── the native outline: GtkColumnView over a GtkTreeListModel ─────────────────
 * A UXOutlineView realized as a tree: a GtkTreeListModel whose children are asked for on demand
 * through the outline hooks (the outline's own datasource, as NSOutlineView does), with a
 * GtkTreeExpander in the first column.  An expansion the user makes is reported back
 * (nativeDidExpand), which re-flattens the outline's rows into the native visible order, so the
 * selection is reported by row exactly as a table's is.  Each item is a plain GObject carrying the
 * app's own item pointer. */
typedef int (*ol_children_fn)(void*, void*);
typedef void* (*ol_child_fn)(void*, void*, int);
typedef int (*ol_expandable_fn)(void*, void*);
typedef const char* (*ol_value_fn)(void*, void*, int);
typedef void (*ol_didexpand_fn)(void*, void*, int);
typedef int (*ol_isexpanded_fn)(void*, void*);
static ol_children_fn gOlChildren;
static ol_child_fn gOlChild;
static ol_expandable_fn gOlExpandable;
static ol_value_fn gOlValue;
static ol_didexpand_fn gOlDidExpand;
static ol_isexpanded_fn gOlIsExpanded;
/* the source-list look (UXOutlineView.setSourceList): whether the outline wants it, and an item's
 * badge, heading flag and icon (a freedesktop icon name) */
typedef int (*ol_is_sl_fn)(void*);
typedef const char* (*ol_str_fn)(void*, void*);
static ol_is_sl_fn gOlIsSL;
static ol_str_fn gOlBadge, gOlIcon;
static ol_expandable_fn gOlGroup;
void ux_gtk_set_sourcelist_hooks(void* isSourceList, void* badge, void* group, void* icon)
    {
    gOlIsSL = (ol_is_sl_fn)isSourceList;
    gOlBadge = (ol_str_fn)badge;
    gOlGroup = (ol_expandable_fn)group;
    gOlIcon = (ol_str_fn)icon;
    }
void ux_gtk_set_outline_hooks(void* children, void* child, void* expandable, void* value, void* didexpand, void* isexpanded)
    {
    gOlChildren = (ol_children_fn)children;
    gOlChild = (ol_child_fn)child;
    gOlExpandable = (ol_expandable_fn)expandable;
    gOlValue = (ol_value_fn)value;
    gOlDidExpand = (ol_didexpand_fn)didexpand;
    gOlIsExpanded = (ol_isexpanded_fn)isexpanded;
    }
static GListStore* ol_children_store(void* peer, void* item)
    {
    GListStore* st = g_list_store_new(G_TYPE_OBJECT);
    int n = gOlChildren ? gOlChildren(peer, item) : 0;
    for (int i = 0; i < n; i++)
        {
        GObject* o = g_object_new(G_TYPE_OBJECT, NULL);
        g_object_set_data(o, "ux-item", gOlChild ? gOlChild(peer, item, i) : NULL);
        g_list_store_append(st, o);
        g_object_unref(o);
        }
    return st;
    }
static GListModel* ol_create(gpointer obj, gpointer peer)
    {
    void* item = g_object_get_data(G_OBJECT(obj), "ux-item");
    if (!gOlExpandable || !gOlExpandable(peer, item))
        return NULL;
    return G_LIST_MODEL(ol_children_store(peer, item));
    }
static void ol_row_expanded(GtkTreeListRow* row, GParamSpec* ps, gpointer peer)
    {
    (void)ps;
    if (gTblMute || !gOlDidExpand)
        return;
    GObject* o = gtk_tree_list_row_get_item(row);
    gOlDidExpand(peer, g_object_get_data(o, "ux-item"), gtk_tree_list_row_get_expanded(row) ? 1 : 0);
    g_object_unref(o);
    }
/* An outline row: what it carries dragged out (the app says; NULL, it does not drag), on either
   button, since a secondary-button drag is how a connection is drawn from a row.  Its drag reports
   where it began and where it ends, so a line can follow it. */
static GdkContentProvider* ol_drag_prepare(GtkDragSource* src, double x, double y, gpointer ud)
    {
    (void)ud;
    GtkWidget* w = gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(src));
    GtkWidget* cv = g_object_get_data(G_OBJECT(w), "ux-cv");
    void* peer = cv ? g_object_get_data(G_OBJECT(cv), "ux-peer") : NULL;
    void* item = g_object_get_data(G_OBJECT(w), "ux-olitem");
    const char* t = (peer && item && gOlDragText) ? gOlDragText(peer, item, 0) : NULL;
    if (!t)
        return NULL;
    int handle = GPOINTER_TO_INT(g_object_get_data(G_OBJECT(cv), "ux-handle"));
    g_object_set_data_full(G_OBJECT(src), "ux-text", g_strdup(t), g_free);
    if (gItemHover)
        {
        int px, py;
        content_point(w, handle, x, y, &px, &py);
        gItemHover(t, handle, px, py);
        }
    return row_content(t);
    }
static void ol_drag_end(GtkDragSource* src, GdkDrag* drag, gboolean del, gpointer ud)
    {
    (void)drag; (void)del; (void)ud;
    GtkWidget* w = gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(src));
    GtkWidget* cv = g_object_get_data(G_OBJECT(w), "ux-cv");
    const char* t = g_object_get_data(G_OBJECT(src), "ux-text");
    if (t && gItemHover && cv)
        gItemHover(t, GPOINTER_TO_INT(g_object_get_data(G_OBJECT(cv), "ux-handle")), -1, -1);
    }
/* A row dragged onto an outline row: a drop at that row's point, in the window's terms. */
static GdkDragAction ol_drop_motion(GtkDropTarget* dt, double x, double y, gpointer ud)
    {
    (void)ud;
    const GValue* v = gtk_drop_target_get_value(dt);
    const char* t = v && G_VALUE_HOLDS_STRING(v) ? row_text(g_value_get_string(v)) : NULL;
    GtkWidget* w = gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(dt));
    GtkWidget* cv = g_object_get_data(G_OBJECT(w), "ux-cv");
    if (t && gItemHover && cv)
        {
        int handle = GPOINTER_TO_INT(g_object_get_data(G_OBJECT(cv), "ux-handle"));
        int px, py;
        content_point(w, handle, x, y, &px, &py);
        gItemHover(t, handle, px, py);
        }
    return t || !v ? GDK_ACTION_COPY : 0;
    }
static gboolean ol_drop(GtkDropTarget* dt, const GValue* v, double x, double y, gpointer ud)
    {
    (void)dt; (void)ud;
    const char* t = G_VALUE_HOLDS_STRING(v) ? row_text(g_value_get_string(v)) : NULL;
    GtkWidget* w = gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(dt));
    GtkWidget* cv = g_object_get_data(G_OBJECT(w), "ux-cv");
    if (!t || !gItemDrop || !cv)
        return FALSE;
    int handle = GPOINTER_TO_INT(g_object_get_data(G_OBJECT(cv), "ux-handle"));
    int px, py;
    content_point(w, handle, x, y, &px, &py);
    char* copy = g_strdup(t);
    if (gItemHover)
        gItemHover(copy, handle, -1, -1);
    gItemDrop(copy, handle, px, py);
    g_free(copy);
    return TRUE;
    }
static void ol_setup(GtkSignalListItemFactory* f, GtkListItem* li, gpointer col)
    {
    GtkWidget* l = gtk_label_new("");
    gtk_label_set_xalign(GTK_LABEL(l), 0.0f);
    gtk_label_set_ellipsize(GTK_LABEL(l), PANGO_ELLIPSIZE_END);
    /* a cell that draws itself (viewForItem / attributedValueForItem): a drawing area in the label's
     * place, whose draw hands its cairo to the toolkit, as the table's cells do */
    GtkWidget* area = gtk_drawing_area_new();
    gtk_widget_set_hexpand(area, TRUE);
    gtk_widget_set_vexpand(area, TRUE);
    gtk_widget_set_visible(area, FALSE);
    gtk_drawing_area_set_draw_func(GTK_DRAWING_AREA(area), cell_draw_cb, NULL, NULL);
    GtkWidget* cell = l;
    if (GPOINTER_TO_INT(col) == 0)
        {
        /* the first column: an icon, the title and a badge (shown in the source-list look) */
        GtkWidget* box = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8);
        GtkWidget* icon = gtk_image_new();
        gtk_widget_set_visible(icon, FALSE);
        GtkWidget* badge = gtk_label_new("");
        gtk_widget_add_css_class(badge, "dim-label");
        gtk_widget_set_visible(badge, FALSE);
        gtk_widget_set_hexpand(l, TRUE);
        gtk_box_append(GTK_BOX(box), icon);
        gtk_box_append(GTK_BOX(box), l);
        gtk_box_append(GTK_BOX(box), area);
        gtk_box_append(GTK_BOX(box), badge);
        GtkWidget* ex = gtk_tree_expander_new();
        gtk_tree_expander_set_child(GTK_TREE_EXPANDER(ex), box);
        g_object_set_data(G_OBJECT(ex), "ux-label", l);
        g_object_set_data(G_OBJECT(ex), "ux-area", area);
        g_object_set_data(G_OBJECT(ex), "ux-icon", icon);
        g_object_set_data(G_OBJECT(ex), "ux-badge", badge);
        gtk_list_item_set_child(li, ex);
        cell = ex;
        }
    else
        {
        GtkWidget* box = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
        gtk_widget_set_hexpand(l, TRUE);
        gtk_box_append(GTK_BOX(box), l);
        gtk_box_append(GTK_BOX(box), area);
        g_object_set_data(G_OBJECT(box), "ux-label", l);
        g_object_set_data(G_OBJECT(box), "ux-area", area);
        gtk_list_item_set_child(li, box);
        cell = box;
        }
    g_object_set_data(G_OBJECT(cell), "ux-cv", g_object_get_data(G_OBJECT(f), "ux-view"));
    GtkDragSource* ds = gtk_drag_source_new();
    gtk_gesture_single_set_button(GTK_GESTURE_SINGLE(ds), 0); /* either button */
    gtk_drag_source_set_actions(ds, GDK_ACTION_COPY);
    g_signal_connect(ds, "prepare", G_CALLBACK(ol_drag_prepare), NULL);
    g_signal_connect(ds, "drag-begin", G_CALLBACK(row_drag_begin), NULL);
    g_signal_connect(ds, "drag-end", G_CALLBACK(ol_drag_end), NULL);
    gtk_widget_add_controller(cell, GTK_EVENT_CONTROLLER(ds));
    GtkGesture* rc = gtk_gesture_click_new(); /* the item's context menu, as a table row's */
    gtk_gesture_single_set_button(GTK_GESTURE_SINGLE(rc), GDK_BUTTON_SECONDARY);
    g_signal_connect(rc, "pressed", G_CALLBACK(tbl_rclick), NULL);
    gtk_widget_add_controller(cell, GTK_EVENT_CONTROLLER(rc));
    GtkDropTarget* dt = gtk_drop_target_new(G_TYPE_STRING, GDK_ACTION_COPY);
    gtk_drop_target_set_preload(dt, TRUE);
    g_signal_connect(dt, "motion", G_CALLBACK(ol_drop_motion), NULL);
    g_signal_connect(dt, "enter", G_CALLBACK(ol_drop_motion), NULL);
    g_signal_connect(dt, "drop", G_CALLBACK(ol_drop), NULL);
    gtk_widget_add_controller(cell, GTK_EVENT_CONTROLLER(dt));
    }
static void ol_bind(GtkSignalListItemFactory* f, GtkListItem* li, gpointer col)
    {
    GtkWidget* cv = g_object_get_data(G_OBJECT(f), "ux-view");
    void* peer = g_object_get_data(G_OBJECT(cv), "ux-peer");
    GtkTreeListRow* row = GTK_TREE_LIST_ROW(gtk_list_item_get_item(li));
    GObject* o = gtk_tree_list_row_get_item(row);
    void* item = g_object_get_data(o, "ux-item");
    g_object_unref(o);
    GtkWidget* child = gtk_list_item_get_child(li);
    GtkWidget* label = g_object_get_data(G_OBJECT(child), "ux-label");
    g_object_set_data(G_OBJECT(child), "ux-olitem", item);
    if (GPOINTER_TO_INT(col) == 0)
        {
        gtk_tree_expander_set_list_row(GTK_TREE_EXPANDER(child), row);
        label = g_object_get_data(G_OBJECT(child), "ux-label");
        int sl = gOlIsSL && gOlIsSL(peer);
        int group = sl && gOlGroup && item && gOlGroup(peer, item);
        GtkWidget* icon = g_object_get_data(G_OBJECT(child), "ux-icon");
        GtkWidget* badge = g_object_get_data(G_OBJECT(child), "ux-badge");
        const char* in = (sl && !group && gOlIcon && item) ? gOlIcon(peer, item) : NULL;
        gtk_image_set_from_icon_name(GTK_IMAGE(icon), (in && in[0]) ? in : NULL);
        gtk_widget_set_visible(icon, in && in[0]);
        const char* b = (sl && !group && gOlBadge && item) ? gOlBadge(peer, item) : NULL;
        gtk_label_set_text(GTK_LABEL(badge), (b && b[0]) ? b : "");
        gtk_widget_set_visible(badge, b && b[0]);
        if (group)
            {
            gtk_widget_add_css_class(label, "heading");
            gtk_widget_add_css_class(label, "dim-label");
            }
        else
            {
            gtk_widget_remove_css_class(label, "heading");
            gtk_widget_remove_css_class(label, "dim-label");
            }
        /* (Expansion is NOT applied here: bind runs inside the list's layout, and opening a row
         * inserts rows mid-measure -- GTK crashes on it.  ol_apply_expansion does it after a reload.) */
        if (!g_object_get_data(G_OBJECT(row), "ux-watched"))
            {
            g_object_set_data(G_OBJECT(row), "ux-watched", GINT_TO_POINTER(1));
            g_signal_connect(row, "notify::expanded", G_CALLBACK(ol_row_expanded), peer);
            }
        }
    const char* t = gOlValue ? gOlValue(peer, item, GPOINTER_TO_INT(col)) : "";
    gtk_label_set_text(GTK_LABEL(label), t ? t : "");
    /* a cell that draws itself, and the row's own height: by the row's place in the flattened list */
    int pos = (int)gtk_tree_list_row_get_position(row), c = GPOINTER_TO_INT(col);
    GtkWidget* area = g_object_get_data(G_OBJECT(child), "ux-area");
    int drawn = peer && gTblDrawn && gTblDrawn(peer, pos, c);
    gtk_widget_set_visible(label, !drawn);
    gtk_widget_set_visible(area, drawn);
    g_object_set_data(G_OBJECT(child), "ux-row", GINT_TO_POINTER(pos));
    g_object_set_data(G_OBJECT(child), "ux-col", GINT_TO_POINTER(c));
    g_object_set_data(G_OBJECT(area), "ux-peer", peer);
    g_object_set_data(G_OBJECT(area), "ux-row", GINT_TO_POINTER(pos));
    g_object_set_data(G_OBJECT(area), "ux-col", GINT_TO_POINTER(c));
    int h = (peer && gTblRowH) ? gTblRowH(peer, pos) : 0;
    gtk_widget_set_size_request(child, -1, h > 0 ? h : -1);
    if (drawn)
        gtk_widget_queue_draw(area);
    }
/* A source list's heading is never selected: the row factory marks its row unselectable. */
static void ol_row_bind(GtkSignalListItemFactory* f, GObject* r, gpointer cv)
    {
    void* peer = g_object_get_data(G_OBJECT(cv), "ux-peer");
    GtkTreeListRow* row = GTK_TREE_LIST_ROW(gtk_column_view_row_get_item(GTK_COLUMN_VIEW_ROW(r)));
    GObject* o = row ? gtk_tree_list_row_get_item(row) : NULL;
    void* item = o ? g_object_get_data(o, "ux-item") : NULL;
    if (o)
        g_object_unref(o);
    int group = gOlIsSL && gOlIsSL(peer) && gOlGroup && item && gOlGroup(peer, item);
    gtk_column_view_row_set_selectable(GTK_COLUMN_VIEW_ROW(r), !group);
    g_object_set_data(G_OBJECT(cv), group ? "ux-sl-group-unselectable" : "ux-sl-row-selectable", GINT_TO_POINTER(1));
    }
/* The sidebar look on the column view (Adwaita's navigation-sidebar), once asked for. */
static void ol_sidebar(GtkColumnView* cv, void* peer)
    {
    if (gOlIsSL && gOlIsSL(peer) && !gtk_widget_has_css_class(GTK_WIDGET(cv), "navigation-sidebar"))
        gtk_widget_add_css_class(GTK_WIDGET(cv), "navigation-sidebar");
    }
/* The model's expansion, shown: walk the visible rows and open each item the outline has open.
 * Opening one inserts its children right after it, so the same walk reaches them in turn. */
static void ol_apply_expansion(GtkColumnView* cv, void* peer)
    {
    GListModel* m = G_LIST_MODEL(gtk_column_view_get_model(cv));
    gTblMute++;
    for (guint i = 0; i < g_list_model_get_n_items(m); i++)
        {
        GtkTreeListRow* row = g_list_model_get_item(m, i);
        if (!row)
            continue;
        GObject* o = gtk_tree_list_row_get_item(row);
        void* item = g_object_get_data(o, "ux-item");
        g_object_unref(o);
        if (gOlIsExpanded && gOlIsExpanded(peer, item) && gtk_tree_list_row_is_expandable(row)
            && !gtk_tree_list_row_get_expanded(row))
            gtk_tree_list_row_set_expanded(row, TRUE);
        g_object_unref(row);
        }
    gTblMute--;
    }
void ux_gtk_outline_reload(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node)) return;
    GtkColumnView* cv = tbl_view(handle, node);
    if (!cv)
        return;
    void* peer = g_object_get_data(G_OBJECT(cv), "ux-peer");
    GListStore* root = g_object_get_data(G_OBJECT(cv), "ux-store");
    tbl_sync_multi(cv, peer);
    GListStore* fresh = ol_children_store(peer, NULL);
    guint n = g_list_model_get_n_items(G_LIST_MODEL(fresh));
    GObject** items = g_new0(GObject*, n > 0 ? n : 1);
    for (guint i = 0; i < n; i++)
        items[i] = g_list_model_get_item(G_LIST_MODEL(fresh), i);
    gTblMute++;
    g_list_store_splice(root, 0, g_list_model_get_n_items(G_LIST_MODEL(root)), (gpointer*)items, n);
    gTblMute--;
    for (guint i = 0; i < n; i++)
        g_object_unref(items[i]);
    g_free(items);
    g_object_unref(fresh);
    ol_sidebar(cv, peer);
    ol_apply_expansion(cv, peer);
    }
void ux_gtk_make_outline(int handle, int node, int x, int y, int w, int h, void* peer)
    {
    if (!UX_NODE_OK(handle, node)) return;
    GListStore* root = g_list_store_new(G_TYPE_OBJECT);
    GtkTreeListModel* tree = gtk_tree_list_model_new(G_LIST_MODEL(root), FALSE, FALSE, ol_create, peer, NULL);
    int multi = gTblMulti ? gTblMulti(peer) : 0;
    GtkSelectionModel* sel;
    if (multi)
        sel = GTK_SELECTION_MODEL(gtk_multi_selection_new(G_LIST_MODEL(tree)));
    else
        {
        GtkSingleSelection* ss = gtk_single_selection_new(G_LIST_MODEL(tree));
        gtk_single_selection_set_autoselect(ss, FALSE);
        gtk_single_selection_set_can_unselect(ss, TRUE);
        sel = GTK_SELECTION_MODEL(ss);
        }
    GtkWidget* cv = gtk_column_view_new(sel);
    gtk_column_view_set_show_row_separators(GTK_COLUMN_VIEW(cv), FALSE);
    g_object_set_data(G_OBJECT(cv), "ux-peer", peer);
    g_object_set_data(G_OBJECT(cv), "ux-handle", GINT_TO_POINTER(handle));
    g_object_set_data(G_OBJECT(cv), "ux-store", root);
    g_object_set_data(G_OBJECT(cv), "ux-handle", GINT_TO_POINTER(handle));
    tbl_add_menu_key(cv);
    int ncols = gTblCols ? gTblCols(peer) : 1;
    if (ncols < 1)
        ncols = 1;
    for (int c = 0; c < ncols; c++)
        {
        GtkListItemFactory* f = gtk_signal_list_item_factory_new();
        g_object_set_data(G_OBJECT(f), "ux-view", cv);
        g_signal_connect(f, "setup", G_CALLBACK(ol_setup), GINT_TO_POINTER(c));
        g_signal_connect(f, "bind", G_CALLBACK(ol_bind), GINT_TO_POINTER(c));
        GtkColumnViewColumn* col = gtk_column_view_column_new(gTblTitle ? gTblTitle(peer, c) : "", f);
        int cw = gTblWidth ? gTblWidth(peer, c) : 120;
        if (cw > 0)
            gtk_column_view_column_set_fixed_width(col, cw);
        gtk_column_view_column_set_resizable(col, TRUE);
        if (c == ncols - 1)
            gtk_column_view_column_set_expand(col, TRUE);
        gtk_column_view_append_column(GTK_COLUMN_VIEW(cv), col);
        g_object_unref(col);
        }
    g_signal_connect(sel, "selection-changed", G_CALLBACK(tbl_sel_changed), cv);
    hide_untitled_header(cv, peer, ncols);
    GtkListItemFactory* rf = gtk_signal_list_item_factory_new();
    g_signal_connect(rf, "bind", G_CALLBACK(ol_row_bind), cv);
    gtk_column_view_set_row_factory(GTK_COLUMN_VIEW(cv), rf);
    g_object_unref(rf);
    GtkWidget* sw = gtk_scrolled_window_new();
    gtk_scrolled_window_set_child(GTK_SCROLLED_WINDOW(sw), cv);
    gtk_scrolled_window_set_policy(GTK_SCROLLED_WINDOW(sw), GTK_POLICY_AUTOMATIC, GTK_POLICY_AUTOMATIC);
    g_object_set_data(G_OBJECT(sw), "ux-view", cv);
    park(handle, node, sw, x, y, w, h);
    ux_gtk_outline_reload(handle, node);
    }
/* Tests: a USER expanding or collapsing the row at a visible position (the expander's own call). */
void ux_gtk_test_outline_expand(int handle, int node, int row, int on)
    {
    if (!UX_NODE_OK(handle, node)) return;
    GtkColumnView* cv = tbl_view(handle, node);
    if (!cv)
        return;
    GListModel* m = G_LIST_MODEL(gtk_column_view_get_model(cv));
    GtkTreeListRow* r = g_list_model_get_item(m, (guint)row);
    if (r)
        {
        gtk_tree_list_row_set_expanded(r, on != 0);
        g_object_unref(r);
        }
    }

/* ── the native panels: file open / save, colour, font (GTK 4.10+'s dialogs) ──
 * Each is asynchronous in GTK 4; the seam is synchronous (the toolkit's file panel, alerts and
 * pickers all are), so each runs the alert's shape: start it, spin a nested main loop until its
 * finish callback, return.  Cancel (or an error) answers 0.
 *
 * Tests answer them unattended: ux_gtk_dialog_auto(ms, ...) arms a timer that finds the dialog
 * among the toplevels -- with GDK_DEBUG=no-portals the file dialog runs in-process as a
 * GtkFileChooserDialog, and the colour and font dialogs always do -- sets the given file, colour
 * or font on it and presses its OK, so the whole round trip through the real dialog is checked. */
static GMainLoop* gDlgLoop;
static int gDlgOk;
static char* gDlgPath;
static GdkRGBA gDlgRGBA;
static PangoFontDescription* gDlgFont;
static int gDlgAutoMs;
static char gDlgAutoPath[1024];
static GdkRGBA gDlgAutoRGBA;
static char gDlgAutoFont[256];
static int gDlgAutoCancel;
static int gDlgAutoSeen;
static int gDlgAutoTries; /* font-chooser ticks spent waiting for the font to take */
void ux_gtk_dialog_auto(int ms, const char* path, int r, int g, int b, const char* font, int cancel)
    {
    gDlgAutoTries = 0;
    gDlgAutoMs = ms;
    g_strlcpy(gDlgAutoPath, path ? path : "", sizeof gDlgAutoPath);
    gDlgAutoRGBA = (GdkRGBA){ r / 255.0f, g / 255.0f, b / 255.0f, 1.0f };
    g_strlcpy(gDlgAutoFont, font ? font : "", sizeof gDlgAutoFont);
    gDlgAutoCancel = cancel;
    gDlgAutoSeen = 0;
    }
int ux_gtk_dialog_auto_seen(void) { return gDlgAutoSeen; }
G_GNUC_BEGIN_IGNORE_DEPRECATIONS
static gboolean dlg_auto_cb(gpointer unused)
    {
    (void)unused;
    GListModel* tl = gtk_window_get_toplevels();
    for (guint i = 0; i < g_list_model_get_n_items(tl); i++)
        {
        GtkWindow* w = g_list_model_get_item(tl, i);
        int handled = 0;
        if (!GTK_IS_DIALOG(w))
            {
            g_object_unref(w);
            continue; /* the app's own windows */
            }
        if (GTK_IS_FILE_CHOOSER(w))
            {
            gDlgAutoSeen = 1;
            if (!gDlgAutoCancel)
                {
                GFile* f = g_file_new_for_path(gDlgAutoPath);
                if (gtk_file_chooser_get_action(GTK_FILE_CHOOSER(w)) == GTK_FILE_CHOOSER_ACTION_SAVE)
                    {
                    GFile* dir = g_file_get_parent(f);
                    char* base = g_file_get_basename(f);
                    gtk_file_chooser_set_current_folder(GTK_FILE_CHOOSER(w), dir, NULL);
                    gtk_file_chooser_set_current_name(GTK_FILE_CHOOSER(w), base);
                    g_free(base);
                    g_object_unref(dir);
                    }
                else
                    gtk_file_chooser_set_file(GTK_FILE_CHOOSER(w), f, NULL);
                g_object_unref(f);
                }
            handled = 1;
            }
        else if (GTK_IS_COLOR_CHOOSER(w))
            {
            gDlgAutoSeen = 1;
            if (!gDlgAutoCancel)
                gtk_color_chooser_set_rgba(GTK_COLOR_CHOOSER(w), &gDlgAutoRGBA);
            handled = 1;
            }
        else if (GTK_IS_FONT_CHOOSER(w))
            {
            gDlgAutoSeen = 1;
            if (!gDlgAutoCancel)
                {
                /* The chooser fills its font list on frame-clock ticks, and until then the font
                 * set here selects nothing.  Look again for a while before pressing OK; with no
                 * ticks at all (a Wayland output switched off) it never takes, and the hook then
                 * answers no font rather than hanging. */
                gtk_font_chooser_set_font(GTK_FONT_CHOOSER(w), gDlgAutoFont);
                char* held = gtk_font_chooser_get_font(GTK_FONT_CHOOSER(w));
                int took = held != NULL;
                g_free(held);
                if (!took && ++gDlgAutoTries < 20)
                    {
                    g_object_unref(w);
                    return G_SOURCE_CONTINUE;
                    }
                }
            handled = 1;
            }
        /* ONE response: a file chooser's OK is ACCEPT, the colour and font dialogs' is OK */
        if (handled && GTK_IS_DIALOG(w))
            gtk_dialog_response(GTK_DIALOG(w), gDlgAutoCancel ? GTK_RESPONSE_CANCEL
                                               : GTK_IS_FILE_CHOOSER(w) ? GTK_RESPONSE_ACCEPT : GTK_RESPONSE_OK);
        g_object_unref(w);
        if (handled)
            return G_SOURCE_REMOVE;
        }
    return G_SOURCE_CONTINUE; /* not up yet: look again */
    }
G_GNUC_END_IGNORE_DEPRECATIONS
static void dlg_arm(void)
    {
    if (gDlgAutoMs > 0)
        g_timeout_add(gDlgAutoMs, dlg_auto_cb, NULL);
    gDlgAutoMs = 0;
    }
static void dlg_run(void)
    {
    gDlgLoop = g_main_loop_new(NULL, FALSE);
    g_main_loop_run(gDlgLoop);
    g_main_loop_unref(gDlgLoop);
    gDlgLoop = NULL;
    }
static void dlg_end(void) { if (gDlgLoop) g_main_loop_quit(gDlgLoop); }
static GtkWindow* dlg_parent(void)
    {
    for (int h = 1; h < UXGTK_MAXW; h++)
        if (gWin[h])
            return gWin[h];
    return NULL;
    }
static void file_done(GObject* src, GAsyncResult* res, gpointer save)
    {
    GError* err = NULL;
    GFile* f = save ? gtk_file_dialog_save_finish(GTK_FILE_DIALOG(src), res, &err)
                    : gtk_file_dialog_open_finish(GTK_FILE_DIALOG(src), res, &err);
    if (f)
        {
        gDlgPath = g_file_get_path(f);
        gDlgOk = gDlgPath != NULL;
        g_object_unref(f);
        }
    if (err)
        g_error_free(err);
    dlg_end();
    }
static int file_dialog(const char* prompt, const char* startDir, const char* defName, char* out, int cap, int save)
    {
    GtkFileDialog* d = gtk_file_dialog_new();
    if (prompt && *prompt)
        gtk_file_dialog_set_title(d, prompt);
    gtk_file_dialog_set_modal(d, TRUE);
    if (startDir && *startDir)
        {
        GFile* dir = g_file_new_for_path(startDir);
        gtk_file_dialog_set_initial_folder(d, dir);
        g_object_unref(dir);
        }
    if (save && defName && *defName)
        gtk_file_dialog_set_initial_name(d, defName);
    gDlgOk = 0;
    gDlgPath = NULL;
    dlg_arm();
    if (save)
        gtk_file_dialog_save(d, dlg_parent(), NULL, file_done, GINT_TO_POINTER(1));
    else
        gtk_file_dialog_open(d, dlg_parent(), NULL, file_done, NULL);
    dlg_run();
    g_object_unref(d);
    int ok = 0;
    if (gDlgOk && gDlgPath && cap > 0)
        {
        g_strlcpy(out, gDlgPath, cap);
        ok = 1;
        }
    g_free(gDlgPath);
    gDlgPath = NULL;
    return ok;
    }
int ux_gtk_file_open(const char* prompt, const char* startDir, char* out, int cap)
    {
    return file_dialog(prompt, startDir, NULL, out, cap, 0);
    }
int ux_gtk_file_save(const char* prompt, const char* startDir, const char* defName, char* out, int cap)
    {
    return file_dialog(prompt, startDir, defName, out, cap, 1);
    }
static void color_done(GObject* src, GAsyncResult* res, gpointer unused)
    {
    (void)unused;
    GError* err = NULL;
    GdkRGBA* c = gtk_color_dialog_choose_rgba_finish(GTK_COLOR_DIALOG(src), res, &err);
    if (c)
        {
        gDlgRGBA = *c;
        gDlgOk = 1;
        gdk_rgba_free(c);
        }
    if (err)
        g_error_free(err);
    dlg_end();
    }
int ux_gtk_pick_color(int r, int g, int b, int* outR, int* outG, int* outB)
    {
    GtkColorDialog* d = gtk_color_dialog_new();
    gtk_color_dialog_set_modal(d, TRUE);
    gtk_color_dialog_set_with_alpha(d, FALSE);
    GdkRGBA init = { r / 255.0f, g / 255.0f, b / 255.0f, 1.0f };
    gDlgOk = 0;
    dlg_arm();
    gtk_color_dialog_choose_rgba(d, dlg_parent(), &init, NULL, color_done, NULL);
    dlg_run();
    g_object_unref(d);
    if (!gDlgOk)
        return 0;
    *outR = (int)(gDlgRGBA.red * 255.0f + 0.5f);
    *outG = (int)(gDlgRGBA.green * 255.0f + 0.5f);
    *outB = (int)(gDlgRGBA.blue * 255.0f + 0.5f);
    return 1;
    }
static void font_done(GObject* src, GAsyncResult* res, gpointer unused)
    {
    (void)unused;
    GError* err = NULL;
    PangoFontDescription* fd = gtk_font_dialog_choose_font_finish(GTK_FONT_DIALOG(src), res, &err);
    if (fd)
        {
        gDlgFont = fd;
        gDlgOk = 1;
        }
    if (err)
        g_error_free(err);
    dlg_end();
    }
int ux_gtk_pick_font(const char* inFamily, int inSize, int inBold, int inItalic,
                     char* outFamily, int cap, int* outSize, int* outBold, int* outItalic)
    {
    GtkFontDialog* d = gtk_font_dialog_new();
    gtk_font_dialog_set_modal(d, TRUE);
    PangoFontDescription* init = pango_font_description_new();
    pango_font_description_set_family(init, inFamily && *inFamily ? inFamily : "Sans");
    pango_font_description_set_size(init, (inSize > 0 ? inSize : 13) * PANGO_SCALE);
    pango_font_description_set_weight(init, inBold ? PANGO_WEIGHT_BOLD : PANGO_WEIGHT_NORMAL);
    pango_font_description_set_style(init, inItalic ? PANGO_STYLE_ITALIC : PANGO_STYLE_NORMAL);
    gDlgOk = 0;
    gDlgFont = NULL;
    dlg_arm();
    gtk_font_dialog_choose_font(d, dlg_parent(), init, NULL, font_done, NULL);
    dlg_run();
    pango_font_description_free(init);
    g_object_unref(d);
    if (!gDlgOk || !gDlgFont)
        return 0;
    const char* fam = pango_font_description_get_family(gDlgFont);
    g_strlcpy(outFamily, fam ? fam : "", cap);
    int sz = pango_font_description_get_size(gDlgFont);
    *outSize = sz > 0 ? (sz + PANGO_SCALE / 2) / PANGO_SCALE : inSize;
    *outBold = pango_font_description_get_weight(gDlgFont) >= PANGO_WEIGHT_BOLD;
    *outItalic = pango_font_description_get_style(gDlgFont) != PANGO_STYLE_NORMAL;
    pango_font_description_free(gDlgFont);
    gDlgFont = NULL;
    return 1;
    }

/* dump the last shot as a P6 PPM (the capture pipeline's sheet) */
int ux_gtk_dump_ppm(const char* path)
    {
    if (!gShot)
        return 0;
    int w = cairo_image_surface_get_width(gShot), h = cairo_image_surface_get_height(gShot);
    int stride = cairo_image_surface_get_stride(gShot);
    unsigned char* d = cairo_image_surface_get_data(gShot);
    FILE* f = fopen(path, "wb");
    if (!f)
        return 0;
    fprintf(f, "P6\n%d %d\n255\n", w, h);
    for (int y = 0; y < h; y++)
        {
        unsigned* row = (unsigned*)(d + y * stride);
        for (int x = 0; x < w; x++)
            {
            unsigned p = row[x];
            unsigned char rgb[3] = {(p >> 16) & 255, (p >> 8) & 255, p & 255};
            fwrite(rgb, 1, 3, f);
            }
        }
    fclose(f);
    return 1;
    }
/* Test rig: spin the frame clock until the window's fixed has an allocation.
 * A headless gate has no window manager driving frames, and a GtkGLArea is
 * realized -- and so can make a context -- only once the widget tree is mapped
 * AND laid out.  The fixed's own width comes from the window; its CHILDREN are
 * allocated during a paint, so one draw is queued and the clock ticked for it
 * (the same shape as ux_gtk_render_scene), which also runs the cairo content
 * callback so a GL view with no context paints its drawRect fallback. */
void ux_gtk_wait_allocated(int handle)
    {
    if (!gWin[handle] || !gFix[handle])
        return;
    guint beat = g_timeout_add(5, ux_gtk_heartbeat, NULL);
    int spins = 0;
    while (gtk_widget_get_width(GTK_WIDGET(gFix[handle])) <= 0 && spins < 120)
        {
        g_main_context_iteration(NULL, TRUE);
        spins++;
        }
    gtk_widget_queue_draw(GTK_WIDGET(gFix[handle]));
    for (int i = 0; i < 30; i++)
        g_main_context_iteration(NULL, TRUE);
    g_source_remove(beat);
    }
int ux_gtk_pixel(int x, int y)
    {
    if (!gShot)        return -1;
    int w = cairo_image_surface_get_width(gShot), h = cairo_image_surface_get_height(gShot);
    if (x < 0 || y < 0 || x >= w || y >= h)
        return -1;
    unsigned char* d = cairo_image_surface_get_data(gShot);
    unsigned* px = (unsigned*)(d + y * cairo_image_surface_get_stride(gShot)) + x;
    return (int)(*px & 0x00FFFFFF); /* ARGB32 native: rgb in the low bytes */
    }
/* Tests: the real "clicked" signal on a native button — GTK4's honest
 * stand-in for event injection; it IS the button's fire path. */
void ux_gtk_test_click(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node)) return;
    GtkWidget* c = gCtl[handle][node];
    if (GTK_IS_BUTTON(c))
        g_signal_emit_by_name(c, "clicked");
    }
/* the loop gate's rig: clicks and a watchdog as REAL GLib timer sources, so
 * they arrive through the same blocking wait the app idles in */
static gboolean click_cb(gpointer u)
    {
    long v = (long)u;
    ux_gtk_test_click((int)(v >> 16), (int)(v & 0xFFFF));
    return G_SOURCE_REMOVE;
    }
void ux_gtk_test_click_later(int handle, int node, int ms)
    {
    if (!UX_NODE_OK(handle, node)) return;
    g_timeout_add(ms, click_cb, (gpointer)(long)((handle << 16) | node));
    }
static gboolean dog_cb(gpointer u)
    {
    fprintf(stderr, "ux_gtk: watchdog fired\n");
    exit((int)(long)u);
    }
void ux_gtk_test_watchdog(int ms, int rc)
    {
    g_timeout_add(ms, dog_cb, (gpointer)(long)rc);
    }

/* The smallest the window's content may be dragged to. */
/* Resize the content to w x h (GTK 4 leaves a window's position to the desktop). */
int ux_gtk_window_set_frame(int handle, int w, int h)
    {
    if (handle <= 0 || handle >= UXGTK_MAXW || !gWin[handle] || w <= 0 || h <= 0)
        return 0;
    gtk_widget_set_size_request(gArea[handle], w, h);
    gtk_window_set_default_size(gWin[handle], w, h + gMenuBarH[handle]);
    ux_gtk_pump();
    return 1;
    }
void ux_gtk_window_set_min_size(int handle, int w, int h)
    {
    if (handle <= 0 || handle >= UXGTK_MAXW || !gWin[handle])
        return;
    gtk_widget_set_size_request(GTK_WIDGET(gWin[handle]), w, h);
    }

/* ── the item of an outline under a point ───────────────────────────────────── */
void* ux_gtk_outline_item_at(int handle, int node, int x, int y)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    if (handle < 0 || handle >= UXGTK_MAXW || !gFix[handle])
        return NULL;
    GtkColumnView* cv = tbl_view(handle, node);
    if (!cv || !gtk_widget_get_visible(gCtl[handle][node]))
        return NULL;
    GtkWidget* w = gtk_widget_pick(GTK_WIDGET(gFix[handle]), x, y, GTK_PICK_DEFAULT);
    for (; w; w = gtk_widget_get_parent(w))
        {
        if (g_object_get_data(G_OBJECT(w), "ux-cv") == (gpointer)cv)
            return g_object_get_data(G_OBJECT(w), "ux-olitem");
        if (w == GTK_WIDGET(cv))
            return NULL;
        }
    return NULL;
    }

/* ── a connection's line above everything in a window ──────────────────────────
 * A drawing area over the whole content, kept last in the GtkFixed so it is drawn above the native
 * controls, and set to take no input, so every click goes through it. */
static GtkWidget* gLineW[UXGTK_MAXW];
static double gLine[UXGTK_MAXW][8]; /* x0 y0 x1 y1, then the framed rect */
static void line_draw(GtkDrawingArea* a, cairo_t* cr, int w, int h, gpointer hp)
    {
    (void)a; (void)w; (void)h;
    double* L = gLine[GPOINTER_TO_INT(hp)];
    cairo_set_source_rgb(cr, 0.15, 0.45, 0.95);
    cairo_set_line_width(cr, 2);
    if (L[6] > 0 && L[7] > 0)
        {
        cairo_rectangle(cr, L[4] - 1, L[5] - 1, L[6] + 2, L[7] + 2);
        cairo_stroke(cr);
        }
    /* the S-curve: level out of one end and into the other */
    double dx = L[2] - L[0];
    double k = fabs(dx) / 2 > 30 ? fabs(dx) / 2 : 30;
    double dir = dx < 0 ? -1 : 1;
    cairo_move_to(cr, L[0], L[1]);
    cairo_curve_to(cr, L[0] + dir * k, L[1], L[2] - dir * k, L[3], L[2], L[3]);
    cairo_stroke(cr);
    cairo_arc(cr, L[2], L[3], 3, 0, 2 * G_PI);
    cairo_fill(cr);
    }
void ux_gtk_window_line(int handle, int on, int x0, int y0, int x1, int y1, int hx, int hy, int hw, int hh)
    {
    if (handle < 0 || handle >= UXGTK_MAXW || !gFix[handle])
        return;
    if (!gLineW[handle])
        {
        gLineW[handle] = gtk_drawing_area_new();
        gtk_widget_set_can_target(gLineW[handle], FALSE);
        gtk_drawing_area_set_draw_func(GTK_DRAWING_AREA(gLineW[handle]), line_draw, GINT_TO_POINTER(handle), NULL);
        gtk_fixed_put(gFix[handle], gLineW[handle], 0, 0);
        }
    GtkWidget* lw = gLineW[handle];
    if (!on)
        {
        gtk_widget_set_visible(lw, FALSE);
        return;
        }
    double* L = gLine[handle];
    L[0] = x0; L[1] = y0; L[2] = x1; L[3] = y1; L[4] = hx; L[5] = hy; L[6] = hw; L[7] = hh;
    GtkWidget* fix = GTK_WIDGET(gFix[handle]);
    gtk_widget_set_size_request(lw, gtk_widget_get_width(fix), gtk_widget_get_height(fix));
    GtkWidget* last = gtk_widget_get_last_child(fix);
    if (last && last != lw)
        gtk_widget_insert_after(lw, fix, last);
    gtk_widget_set_visible(lw, TRUE);
    gtk_widget_queue_draw(lw);
    }
/* For tests: whether window `handle`'s line is up, and its far end. */
int ux_gtk_test_line(int handle, int* x1, int* y1)
    {
    if (handle < 0 || handle >= UXGTK_MAXW || !gLineW[handle] || !gtk_widget_get_visible(gLineW[handle]))
        return 0;
    *x1 = (int)gLine[handle][2];
    *y1 = (int)gLine[handle][3];
    return 1;
    }

/* ── a context menu ────────────────────────────────────────────────────────────
 * A popover of flat buttons at the point, run until it closes, so the pick comes back as a value as
 * it does on AppKit.  For tests, ux_gtk_test_menu_pick makes the next one answer at once. */
static int gMenuPick, gMenuTestPick = -2;
static char gMenuTestTitles[512];
void ux_gtk_test_menu_pick(int i)
    {
    gMenuTestPick = i;
    }
const char* ux_gtk_test_menu_titles(void)
    {
    return gMenuTestTitles;
    }
static void menu_item_clicked(GtkButton* b, gpointer pop)
    {
    gMenuPick = GPOINTER_TO_INT(g_object_get_data(G_OBJECT(b), "ux-index"));
    gtk_popover_popdown(GTK_POPOVER(pop));
    }
static void menu_closed(GtkPopover* p, gpointer loop)
    {
    (void)p;
    g_main_loop_quit((GMainLoop*)loop);
    }
/* A submenu's button shows its page; a page's back button shows the page it came from. */
static void menu_page_go(GtkButton* b, gpointer stack)
    {
    const char* page = (const char*)g_object_get_data(G_OBJECT(b), "ux-page");
    if (page)
        gtk_stack_set_visible_child_name(GTK_STACK(stack), page);
    }
/* The entries [from, to) of a menu as page `name` of the stack (with a back button to `back`, titled
 * `backTitle`, when it is a submenu's), a submenu's entries as a page of their own: GTK's own way of
 * showing submenus in a popover (GtkPopoverMenu's sliding pages). */
static void menu_page(GtkWidget* stack, const char** titles, const int* flags, int from, int to, const char* name,
                      const char* back, const char* backTitle, GtkWidget* pop)
    {
    GtkWidget* box = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
    if (back)
        {
        char label[300];
        snprintf(label, sizeof label, "\u2039 %s", backTitle ? backTitle : "");
        GtkWidget* b = gtk_button_new_with_label(label);
        gtk_button_set_has_frame(GTK_BUTTON(b), FALSE);
        gtk_widget_set_halign(gtk_button_get_child(GTK_BUTTON(b)), GTK_ALIGN_START);
        g_object_set_data_full(G_OBJECT(b), "ux-page", g_strdup(back), g_free);
        g_signal_connect(b, "clicked", G_CALLBACK(menu_page_go), stack);
        gtk_box_append(GTK_BOX(box), b);
        gtk_box_append(GTK_BOX(box), gtk_separator_new(GTK_ORIENTATION_HORIZONTAL));
        }
    for (int i = from; i < to; i++)
        {
        if (flags[i] & 8)
            continue;
        if (flags[i] & 1)
            {
            gtk_box_append(GTK_BOX(box), gtk_separator_new(GTK_ORIENTATION_HORIZONTAL));
            continue;
            }
        if (flags[i] & 4)
            {
            /* the submenu's entries run to its matching end */
            int depth = 1, end = i + 1;
            while (end < to && depth > 0)
                {
                if (flags[end] & 4)
                    depth++;
                else if (flags[end] & 8)
                    depth--;
                if (depth > 0)
                    end++;
                }
            char child[32];
            snprintf(child, sizeof child, "p%d", i);
            menu_page(stack, titles, flags, i + 1, end, child, name, titles[i], pop);
            char label[300];
            snprintf(label, sizeof label, "%s \u203a", titles[i]);
            GtkWidget* b = gtk_button_new_with_label(label);
            gtk_button_set_has_frame(GTK_BUTTON(b), FALSE);
            gtk_widget_set_halign(gtk_button_get_child(GTK_BUTTON(b)), GTK_ALIGN_START);
            gtk_widget_set_sensitive(b, (flags[i] & 2) ? FALSE : TRUE);
            g_object_set_data_full(G_OBJECT(b), "ux-page", g_strdup(child), g_free);
            gtk_accessible_update_property(GTK_ACCESSIBLE(b), GTK_ACCESSIBLE_PROPERTY_HAS_POPUP, TRUE, -1);
            g_signal_connect(b, "clicked", G_CALLBACK(menu_page_go), stack);
            gtk_box_append(GTK_BOX(box), b);
            i = end; /* past its end mark */
            continue;
            }
        GtkWidget* b = gtk_button_new_with_label(titles[i]);
        gtk_button_set_has_frame(GTK_BUTTON(b), FALSE);
        gtk_widget_set_halign(gtk_button_get_child(GTK_BUTTON(b)), GTK_ALIGN_START);
        gtk_widget_set_sensitive(b, (flags[i] & 2) ? FALSE : TRUE);
        g_object_set_data(G_OBJECT(b), "ux-index", GINT_TO_POINTER(i));
        if (pop)
            g_signal_connect(b, "clicked", G_CALLBACK(menu_item_clicked), pop);
        gtk_box_append(GTK_BOX(box), b);
        }
    gtk_stack_add_named(GTK_STACK(stack), box, name);
    }
static GtkWidget* menu_pages(const char** titles, const int* flags, int n, GtkWidget* pop)
    {
    GtkWidget* stack = gtk_stack_new();
    gtk_stack_set_transition_type(GTK_STACK(stack), GTK_STACK_TRANSITION_TYPE_SLIDE_LEFT_RIGHT);
    gtk_stack_set_vhomogeneous(GTK_STACK(stack), FALSE);
    menu_page(stack, titles, flags, 0, n, "main", NULL, NULL, pop);
    gtk_stack_set_visible_child_name(GTK_STACK(stack), "main");
    return stack;
    }
/* For tests: a pop-up's pages as built (not shown): each page's name, ":", its buttons' labels joined
 * with ","; pages joined with "|". */
int ux_gtk_test_menu_pages(const char** titles, const int* flags, int n, char* out, int cap)
    {
    if (cap > 0)
        out[0] = 0;
    GtkWidget* stack = g_object_ref_sink(menu_pages(titles, flags, n, NULL));
    size_t at = 0;
    for (GtkWidget* page = gtk_widget_get_first_child(stack); page; page = gtk_widget_get_next_sibling(page))
        {
        GtkStackPage* sp = gtk_stack_get_page(GTK_STACK(stack), page);
        const char* name = sp ? gtk_stack_page_get_name(sp) : "?";
        int w = snprintf(out + at, (size_t)cap - at, "%s%s:", at ? "|" : "", name ? name : "?");
        at += w > 0 ? (size_t)w : 0;
        int first = 1;
        for (GtkWidget* c = gtk_widget_get_first_child(page); c && at < (size_t)cap; c = gtk_widget_get_next_sibling(c))
            {
            if (!GTK_IS_BUTTON(c))
                continue;
            const char* l = gtk_button_get_label(GTK_BUTTON(c));
            w = snprintf(out + at, (size_t)cap - at, "%s%s", first ? "" : ",", l ? l : "");
            at += w > 0 ? (size_t)w : 0;
            first = 0;
            }
        if (at >= (size_t)cap)
            break;
        }
    g_object_unref(stack);
    return 1;
    }
int ux_gtk_menu_popup(int handle, const char** titles, const int* flags, int n, int x, int y)
    {
    if (handle < 0 || handle >= UXGTK_MAXW || !gFix[handle] || n <= 0)
        return -1;
    if (gMenuTestPick != -2)
        {
        int at = 0;
        gMenuTestTitles[0] = 0;
        for (int i = 0; i < n && at < (int)sizeof(gMenuTestTitles) - 2; i++)
            at += snprintf(gMenuTestTitles + at, sizeof(gMenuTestTitles) - (size_t)at, "%s%s%s",
                           i ? "|" : "", (flags[i] & 1) ? "-" : (flags[i] & 8) ? "<" : titles[i], (flags[i] & 4) ? ">" : "");
        int p = gMenuTestPick;
        gMenuTestPick = -2;
        return p;
        }
    GtkWidget* pop = gtk_popover_new();
    GtkWidget* stack = menu_pages(titles, flags, n, pop);
    gtk_popover_set_child(GTK_POPOVER(pop), stack);
    gtk_popover_set_has_arrow(GTK_POPOVER(pop), FALSE);
    gtk_widget_set_parent(pop, GTK_WIDGET(gFix[handle]));
    GdkRectangle r = {x, y, 1, 1};
    gtk_popover_set_pointing_to(GTK_POPOVER(pop), &r);
    gtk_popover_set_position(GTK_POPOVER(pop), GTK_POS_BOTTOM);
    GMainLoop* loop = g_main_loop_new(NULL, FALSE);
    g_signal_connect(pop, "closed", G_CALLBACK(menu_closed), loop);
    gMenuPick = -1;
    gtk_popover_popup(GTK_POPOVER(pop));
    g_main_loop_run(loop);
    g_main_loop_unref(loop);
    gtk_widget_unparent(pop);
    return gMenuPick;
    }

/* For tests: a row dropped on window `handle` at (x, y), or dragged over it (hover; -1, -1 gone),
   delivered as a real one is. */
int ux_gtk_test_drop_item(int handle, const char* text, int x, int y)
    {
    if (handle < 0 || handle >= UXGTK_MAXW || !gFix[handle] || !gItemDrop)
        return 0;
    gItemDrop(text, handle, x, y);
    return 1;
    }
int ux_gtk_test_hover_item(int handle, const char* text, int x, int y)
    {
    if (handle < 0 || handle >= UXGTK_MAXW || !gFix[handle] || !gItemHover)
        return 0;
    gItemHover(text, handle, x, y);
    return 1;
    }
/* For tests: what a drag of `item` out of the outline at `node` carries, into buf; 1 if it drags. */
int ux_gtk_test_outline_drag(int handle, int node, void* item, char* buf, int n)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    if (n > 0)
        buf[0] = 0;
    GtkColumnView* cv = (handle >= 0 && handle < UXGTK_MAXW) ? tbl_view(handle, node) : NULL;
    void* peer = cv ? g_object_get_data(G_OBJECT(cv), "ux-peer") : NULL;
    const char* t = (peer && gOlDragText) ? gOlDragText(peer, item, 0) : NULL;
    if (!t)
        return 0;
    snprintf(buf, (size_t)n, "%s", t);
    return 1;
    }
/* For tests: what a drag of `row` out of the table at `node` carries; 1 if the table drags rows. */
int ux_gtk_test_row_drag(int handle, int node, int row, char* buf, int n)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    if (n > 0)
        buf[0] = 0;
    GtkColumnView* cv = (handle >= 0 && handle < UXGTK_MAXW) ? tbl_view(handle, node) : NULL;
    void* peer = cv ? g_object_get_data(G_OBJECT(cv), "ux-peer") : NULL;
    if (!peer || !gTblDrags || !gTblDrags(peer) || !gTblCell)
        return 0;
    const char* t = gTblCell(peer, row, 0);
    snprintf(buf, (size_t)n, "%s", t ? t : "");
    return 1;
    }
/* For tests: let GTK lay out and draw for n frames' worth of time (about 16 ms each), so widgets
   made on demand, such as a list's rows, exist. */
void ux_gtk_frames(int n)
    {
    for (int i = 0; i < n; i++)
        {
        ux_gtk_pump();
        g_usleep(16000);
        }
    ux_gtk_pump();
    }

/* The text of a button, check box, radio button or label made earlier: it may have changed since.
   An equal text is left alone, so a pass that changes nothing redraws nothing. */
void ux_gtk_set_text(int handle, int node, const char* text)
    {
    if (handle < 0 || handle >= UXGTK_MAXW || node < 0 || node >= UXGTK_MAXN || !text)
        return;
    GtkWidget* w = gCtl[handle][node];
    if (!w)
        return;
    if (GTK_IS_CHECK_BUTTON(w))
        {
        const char* now = gtk_check_button_get_label(GTK_CHECK_BUTTON(w));
        if (!now || strcmp(now, text) != 0)
            gtk_check_button_set_label(GTK_CHECK_BUTTON(w), text);
        }
    else if (GTK_IS_BUTTON(w))
        {
        const char* now = gtk_button_get_label(GTK_BUTTON(w));
        if (!now || strcmp(now, text) != 0)
            gtk_button_set_label(GTK_BUTTON(w), text);
        }
    else if (GTK_IS_LABEL(w))
        {
        if (strcmp(gtk_label_get_text(GTK_LABEL(w)), text) != 0)
            gtk_label_set_text(GTK_LABEL(w), text);
        }
    }

/* For tests: the text a native button, check box, radio button or label shows, into buf. */
int ux_gtk_test_control_text(int handle, int node, char* buf, int n)
    {
    if (n > 0)
        buf[0] = 0;
    GtkWidget* w = (handle >= 0 && handle < UXGTK_MAXW && node >= 0 && node < UXGTK_MAXN) ? gCtl[handle][node] : NULL;
    const char* t = !w ? NULL
                  : GTK_IS_CHECK_BUTTON(w) ? gtk_check_button_get_label(GTK_CHECK_BUTTON(w))
                  : GTK_IS_BUTTON(w)       ? gtk_button_get_label(GTK_BUTTON(w))
                  : GTK_IS_LABEL(w)        ? gtk_label_get_text(GTK_LABEL(w)) : NULL;
    if (!t)
        return 0;
    snprintf(buf, (size_t)n, "%s", t);
    return 1;
    }

/* ── native text view (UXTextView): a GtkTextView in a GtkScrolledWindow ─────────────────────
 * The text crosses as UTF-8 and style runs of five ints (byte start, byte length, flags, colour,
 * size; flags 1 bold, 2 italic, 4 underline, 8 monospace, the paragraph's alignment in bits 4-5).
 * Each style is a tag named for it ("ux-b", "ux-c336699", "ux-s18", "ux-a2", ...), so reading the
 * content back reads the names, never the properties.  GTK gives typed text no tags, so an insert
 * the user makes takes the style before it (or the one chosen for typing at an empty selection).
 * The buffer's own undo is off: it does not record tag changes, so UXTextView keeps the undo and
 * the undo keys are passed to it. */
#define UX_TV_RUN 5
static GtkTextView* gTv[UXGTK_MAXW][UXGTK_MAXN];
typedef void (*ux_tv_fn)(int handle, int node);
typedef void (*ux_tv_undo_fn)(int handle, int node, int redo);
static ux_tv_fn gTvChanged, gTvSelected;
static ux_tv_undo_fn gTvUndo;
static int gTvQuiet;      /* a change the toolkit pushed is not reported back to it */
static int gTvPendAt = -1, gTvPendN = 0; /* the user's insert in flight: char offset and length */
static int gTvTyping[UXGTK_MAXW][UXGTK_MAXN][4]; /* set?, flags, colour, size: the style for typing */
static int gTvLastSel[UXGTK_MAXW][UXGTK_MAXN][2];
static int gTvChangedNow; /* the buffer just changed: the cursor move that follows is the typing's */
void ux_gtk_textview_set_hooks(void* changed, void* selected, void* undo)
    {
    gTvChanged = (ux_tv_fn)changed;
    gTvSelected = (ux_tv_fn)selected;
    gTvUndo = (ux_tv_undo_fn)undo;
    }
/* What a text view's scrolled window takes round it (frame, scroller), as GTK last laid the two out, and
 * the width the measure below last gave the view itself, ahead of GTK: while the view has that width the
 * two allocations are out of step and their difference is not the edge. */
static int gTvSwEdge[UXGTK_MAXW][UXGTK_MAXN];
static int gTvForcedW[UXGTK_MAXW][UXGTK_MAXN];
static GtkTextView* tv_at(int handle, int node)
    {
    if (handle < 0 || handle >= UXGTK_MAXW || node < 0 || node >= UXGTK_MAXN)
        return NULL;
    return gTv[handle][node];
    }
static char* tv_all(GtkTextBuffer* b)
    {
    GtkTextIter s, e;
    gtk_text_buffer_get_bounds(b, &s, &e);
    return gtk_text_buffer_get_text(b, &s, &e, TRUE);
    }
/* byte offset <-> character offset, against the buffer's whole text */
static int tv_char_of(const char* t, int bytes)
    {
    int n = (int)strlen(t);
    if (bytes <= 0)
        return 0;
    if (bytes > n)
        bytes = n;
    while (bytes > 0 && ((unsigned char)t[bytes] & 0xC0) == 0x80)
        bytes--;
    return (int)g_utf8_pointer_to_offset(t, t + bytes);
    }
static int tv_byte_of(const char* t, int chars)
    {
    long n = g_utf8_strlen(t, -1);
    if (chars <= 0)
        return 0;
    if (chars >= n)
        return (int)strlen(t);
    return (int)(g_utf8_offset_to_pointer(t, chars) - t);
    }
/* More of a run's flags (UXTextView.xc): 64 strikethrough, the quote level in bits 8-10, 2048 a list item. */
#define UX_TV_STRIKE 64
#define UX_TV_LIST 2048
#define UX_TV_QUOTE_INDENT 24 /* pixels per quote level, and per indent step */
#define UX_TV_LIST_HANG 18    /* a list item's later lines, past its marker */
/* And the heading level in bits 12-13 ("ux-h<level>", which only marks it: the heading's bold and size
 * come as its own tags), the indent steps in bits 14-16 (with the quote level in one margin tag) and the
 * font index in bits 17-22 ("ux-f<index>", its family from ux_gtk_text_font_name).  A run's size word is
 * the size in bits 0-7 and the highlight above them ("ux-g<rrggbb>"; 1 is black). */
static char* gTvFont[64];
void ux_gtk_text_font_name(int index, const char* name)
    {
    if (index > 0 && index < 64 && name)
        {
        g_free(gTvFont[index]);
        gTvFont[index] = g_strdup(name);
        }
    }
static int tv_cmp_family(const void* a, const void* b)
    {
    return g_ascii_strcasecmp(pango_font_family_get_name(*(PangoFontFamily* const*)a), pango_font_family_get_name(*(PangoFontFamily* const*)b));
    }
int ux_gtk_text_font_families(char* buf, int cap)
    {
    if (!buf || cap <= 0)
        return 0;
    PangoFontMap* fm = pango_cairo_font_map_get_default();
    PangoFontFamily** fams = NULL;
    int nf = 0;
    pango_font_map_list_families(fm, &fams, &nf);
    qsort(fams, (size_t)nf, sizeof *fams, tv_cmp_family);
    int at = 0, n = 0;
    for (int i = 0; i < nf; i++)
        {
        const char* f = pango_font_family_get_name(fams[i]);
        int l = (int)strlen(f);
        if (at + l + 2 > cap)
            break;
        memcpy(buf + at, f, (size_t)l);
        at += l;
        buf[at++] = '\n';
        n++;
        }
    g_free(fams);
    buf[at] = 0;
    return n;
    }
static GtkTextTag* tv_tag(GtkTextBuffer* b, const char* name)
    {
    GtkTextTagTable* tt = gtk_text_buffer_get_tag_table(b);
    GtkTextTag* t = gtk_text_tag_table_lookup(tt, name);
    if (t)
        return t;
    t = gtk_text_buffer_create_tag(b, name, NULL);
    if (!strcmp(name, "ux-b"))
        g_object_set(t, "weight", PANGO_WEIGHT_BOLD, NULL);
    else if (!strcmp(name, "ux-i"))
        g_object_set(t, "style", PANGO_STYLE_ITALIC, NULL);
    else if (!strcmp(name, "ux-u"))
        g_object_set(t, "underline", PANGO_UNDERLINE_SINGLE, NULL);
    else if (!strcmp(name, "ux-m"))
        g_object_set(t, "family", "monospace", NULL);
    else if (!strncmp(name, "ux-c", 4))
        {
        char css[16];
        snprintf(css, sizeof css, "#%s", name + 4);
        g_object_set(t, "foreground", css, NULL);
        }
    else if (!strncmp(name, "ux-g", 4))
        {
        char css[16];
        snprintf(css, sizeof css, "#%s", name + 4);
        g_object_set(t, "background", css, NULL);
        }
    else if (!strncmp(name, "ux-f", 4))
        {
        int fi = atoi(name + 4);
        if (fi > 0 && fi < 64 && gTvFont[fi])
            g_object_set(t, "family", gTvFont[fi], NULL);
        }
    else if (!strncmp(name, "ux-s", 4))
        {
        /* a size is in the view's pixels, as on the other backends: an absolute size, which a
         * description with nothing else set applies alone */
        PangoFontDescription* d = pango_font_description_new();
        pango_font_description_set_absolute_size(d, atoi(name + 4) * PANGO_SCALE);
        g_object_set(t, "font-desc", d, NULL);
        pango_font_description_free(d);
        }
    else if (!strncmp(name, "ux-a", 4))
        {
        int a = atoi(name + 4);
        g_object_set(t, "justification", a == 1 ? GTK_JUSTIFY_RIGHT : a == 2 ? GTK_JUSTIFY_CENTER : GTK_JUSTIFY_FILL, NULL);
        }
    else if (!strcmp(name, "ux-x"))
        g_object_set(t, "strikethrough", TRUE, NULL);
    else if (!strncmp(name, "ux-q", 4))
        {
        /* "ux-q<level>", "i<steps>" after it for an indent, "l" for a list item: a quote level and an
         * indent step are each an indent; a list item's later lines hang past its marker */
        int q = atoi(name + 4);
        const char* ip = strchr(name + 4, 'i');
        int in = ip ? atoi(ip + 1) : 0;
        int list = strchr(name + 4, 'l') != NULL;
        g_object_set(t, "left-margin", (q + in) * UX_TV_QUOTE_INDENT + (list ? UX_TV_LIST_HANG : 0), "indent", list ? -UX_TV_LIST_HANG : 0, NULL);
        }
    return t;
    }
static void tv_strip_one(GtkTextTag* tag, gpointer ud)
    {
    char* name = NULL;
    g_object_get(tag, "name", &name, NULL);
    if (name && !strncmp(name, "ux-", 3))
        {
        GtkTextIter* r = (GtkTextIter*)ud;
        gtk_text_buffer_remove_tag(gtk_text_iter_get_buffer(&r[0]), tag, &r[0], &r[1]);
        }
    g_free(name);
    }
/* the style (flags, colour, size) over chars [a, b): every ux tag off, then those it names on */
static void tv_style(GtkTextBuffer* b, int a, int z, int flags, int colour, int size)
    {
    GtkTextIter r[2];
    gtk_text_buffer_get_iter_at_offset(b, &r[0], a);
    gtk_text_buffer_get_iter_at_offset(b, &r[1], z);
    gtk_text_tag_table_foreach(gtk_text_buffer_get_tag_table(b), tv_strip_one, r);
    gtk_text_buffer_get_iter_at_offset(b, &r[0], a);
    gtk_text_buffer_get_iter_at_offset(b, &r[1], z);
    char name[24];
    if (flags & 1) gtk_text_buffer_apply_tag(b, tv_tag(b, "ux-b"), &r[0], &r[1]);
    if (flags & 2) gtk_text_buffer_apply_tag(b, tv_tag(b, "ux-i"), &r[0], &r[1]);
    if (flags & 4) gtk_text_buffer_apply_tag(b, tv_tag(b, "ux-u"), &r[0], &r[1]);
    if (flags & 8) gtk_text_buffer_apply_tag(b, tv_tag(b, "ux-m"), &r[0], &r[1]);
    if (colour & 0x1000000)
        {
        snprintf(name, sizeof name, "ux-c%06x", colour & 0xFFFFFF);
        gtk_text_buffer_apply_tag(b, tv_tag(b, name), &r[0], &r[1]);
        }
    if (size & 255)
        {
        snprintf(name, sizeof name, "ux-s%d", size & 255);
        gtk_text_buffer_apply_tag(b, tv_tag(b, name), &r[0], &r[1]);
        }
    if ((size >> 8) & 0xFFFFFF)
        {
        int hv = (size >> 8) & 0xFFFFFF;
        snprintf(name, sizeof name, "ux-g%06x", hv == 1 ? 0 : hv);
        gtk_text_buffer_apply_tag(b, tv_tag(b, name), &r[0], &r[1]);
        }
    if ((flags >> 17) & 63)
        {
        snprintf(name, sizeof name, "ux-f%d", (flags >> 17) & 63);
        gtk_text_buffer_apply_tag(b, tv_tag(b, name), &r[0], &r[1]);
        }
    if ((flags >> 12) & 3)
        {
        snprintf(name, sizeof name, "ux-h%d", (flags >> 12) & 3);
        gtk_text_buffer_apply_tag(b, tv_tag(b, name), &r[0], &r[1]);
        }
    if ((flags >> 4) & 3)
        {
        snprintf(name, sizeof name, "ux-a%d", (flags >> 4) & 3);
        gtk_text_buffer_apply_tag(b, tv_tag(b, name), &r[0], &r[1]);
        }
    if (flags & UX_TV_STRIKE)
        gtk_text_buffer_apply_tag(b, tv_tag(b, "ux-x"), &r[0], &r[1]);
    if (flags & ((7 << 8) | UX_TV_LIST | (7 << 14)))
        {
        char ind[8] = "";
        if ((flags >> 14) & 7)
            snprintf(ind, sizeof ind, "i%d", (flags >> 14) & 7);
        snprintf(name, sizeof name, "ux-q%d%s%s", (flags >> 8) & 7, ind, (flags & UX_TV_LIST) ? "l" : "");
        gtk_text_buffer_apply_tag(b, tv_tag(b, name), &r[0], &r[1]);
        }
    }
/* the style at a char: from its tags' names */
static void tv_style_at(GtkTextIter* it, int* flags, int* colour, int* size)
    {
    int f = 0, c = 0, z = 0;
    GSList* tags = gtk_text_iter_get_tags(it);
    for (GSList* l = tags; l; l = l->next)
        {
        char* name = NULL;
        g_object_get(l->data, "name", &name, NULL);
        if (name && !strncmp(name, "ux-", 3))
            {
            char k = name[3];
            if (k == 'b') f |= 1;
            else if (k == 'i') f |= 2;
            else if (k == 'u') f |= 4;
            else if (k == 'm') f |= 8;
            else if (k == 'c') c = 0x1000000 | (int)strtol(name + 4, NULL, 16);
            else if (k == 's') z = (z & ~255) | (atoi(name + 4) & 255);
            else if (k == 'g')
                {
                int hv = (int)strtol(name + 4, NULL, 16);
                z = (z & 255) | ((hv ? hv : 1) << 8);
                }
            else if (k == 'f') f |= (atoi(name + 4) & 63) << 17;
            else if (k == 'h') f |= (atoi(name + 4) & 3) << 12;
            else if (k == 'a') f |= (atoi(name + 4) & 3) << 4;
            else if (k == 'x') f |= UX_TV_STRIKE;
            else if (k == 'q')
                {
                const char* ip = strchr(name + 4, 'i');
                f |= ((atoi(name + 4) & 7) << 8) | (strchr(name + 4, 'l') ? UX_TV_LIST : 0) | (ip ? (atoi(ip + 1) & 7) << 14 : 0);
                }
            }
        g_free(name);
        }
    g_slist_free(tags);
    *flags = f;
    *colour = c;
    *size = z;
    }
/* runs, relative to char offset `base` of text t, applied over the chars they cover */
static void tv_apply_runs(GtkTextBuffer* b, const char* t, int baseByte, const int* runs, int nruns)
    {
    for (int k = 0; k < nruns; k++)
        {
        int s = baseByte + runs[k * UX_TV_RUN], e = s + runs[k * UX_TV_RUN + 1];
        tv_style(b, tv_char_of(t, s), tv_char_of(t, e), runs[k * UX_TV_RUN + 2], runs[k * UX_TV_RUN + 3],
                 runs[k * UX_TV_RUN + 4]);
        }
    }
static void tv_insert_before(GtkTextBuffer* b, GtkTextIter* at, char* text, int len, gpointer ud)
    {
    (void)ud;
    if (gTvQuiet)
        return;
    gTvPendAt = gtk_text_iter_get_offset(at);
    gTvPendN = (int)g_utf8_strlen(text, len);
    }
static void tv_changed(GtkTextBuffer* b, gpointer ud)
    {
    GtkTextView* tv = GTK_TEXT_VIEW(ud);
    int h = hOf(GTK_WIDGET(tv)), n = nOf(GTK_WIDGET(tv));
    if (gTvQuiet)
        return;
    if (gTvPendAt >= 0)
        {
        /* the user's insert: the style chosen for typing, or the one before it */
        int f = 0, c = 0, z = 0;
        if (gTvTyping[h][n][0])
            {
            f = gTvTyping[h][n][1];
            c = gTvTyping[h][n][2];
            z = gTvTyping[h][n][3];
            gTvTyping[h][n][0] = 0;
            }
        else if (gTvPendAt > 0)
            {
            GtkTextIter it;
            gtk_text_buffer_get_iter_at_offset(b, &it, gTvPendAt - 1);
            tv_style_at(&it, &f, &c, &z);
            }
        else
            {
            GtkTextIter it;
            gtk_text_buffer_get_iter_at_offset(b, &it, gTvPendAt + gTvPendN);
            if (!gtk_text_iter_is_end(&it))
                tv_style_at(&it, &f, &c, &z);
            }
        int at = gTvPendAt;
        gTvPendAt = -1;
        tv_style(b, at, at + gTvPendN, f, c, z);
        }
    gTvChangedNow = 1;
    if (gTvChanged)
        gTvChanged(h, n);
    }
static void tv_selection_now(GtkTextBuffer* b, int* s8, int* l8)
    {
    GtkTextIter a, z;
    gtk_text_buffer_get_selection_bounds(b, &a, &z);
    char* t = tv_all(b);
    int x = tv_byte_of(t, gtk_text_iter_get_offset(&a)), y = tv_byte_of(t, gtk_text_iter_get_offset(&z));
    g_free(t);
    *s8 = x < y ? x : y;
    *l8 = x < y ? y - x : x - y;
    }
static void tv_mark_set(GtkTextBuffer* b, GtkTextIter* loc, GtkTextMark* mark, gpointer ud)
    {
    (void)loc;
    GtkTextView* tv = GTK_TEXT_VIEW(ud);
    if (gTvQuiet || (mark != gtk_text_buffer_get_insert(b) && mark != gtk_text_buffer_get_selection_bound(b)))
        return;
    int h = hOf(GTK_WIDGET(tv)), n = nOf(GTK_WIDGET(tv));
    int s = 0, l = 0;
    tv_selection_now(b, &s, &l);
    if (s == gTvLastSel[h][n][0] && l == gTvLastSel[h][n][1])
        return;
    gTvLastSel[h][n][0] = s;
    gTvLastSel[h][n][1] = l;
    if (gTvChangedNow)
        {
        gTvChangedNow = 0; /* the caret moving after the typing, not the user moving it */
        return;
        }
    gTvTyping[h][n][0] = 0;
    if (gTvSelected)
        gTvSelected(h, n);
    }
/* The caret trying to leave the text: an arrow at the text's edge (up on its first display line, down
 * on its last, left at its start, right at its end), Backspace at its start, Delete at its end, with
 * nothing selected.  The toolkit answers whether it took it (a document moving to the block beside
 * it); if it did, the view does nothing with the key. */
typedef int (*ux_tv_edge_fn)(int handle, int node, int edge);
static ux_tv_edge_fn gTvEdge;
void ux_gtk_textview_set_edge_hook(void* fn)
    {
    gTvEdge = (ux_tv_edge_fn)fn;
    }
static int tv_line_y(GtkTextView* tv, const GtkTextIter* it)
    {
    int y = 0, h = 0;
    gtk_text_view_get_line_yrange(tv, it, &y, &h);
    GdkRectangle r;
    gtk_text_view_get_iter_location(tv, it, &r); /* the display line within a wrapped paragraph */
    return r.y;
    }
static int tv_edge_of(GtkTextView* tv, guint keyval)
    {
    GtkTextBuffer* b = gtk_text_view_get_buffer(tv);
    GtkTextIter s, e;
    if (gtk_text_buffer_get_selection_bounds(b, &s, &e))
        return 0; /* something selected */
    GtkTextIter at, first, last;
    gtk_text_buffer_get_iter_at_mark(b, &at, gtk_text_buffer_get_insert(b));
    gtk_text_buffer_get_start_iter(b, &first);
    gtk_text_buffer_get_end_iter(b, &last);
    switch (keyval)
        {
        case GDK_KEY_Left: case GDK_KEY_KP_Left:
            return gtk_text_iter_is_start(&at) ? 3 : 0;
        case GDK_KEY_Right: case GDK_KEY_KP_Right:
            return gtk_text_iter_is_end(&at) ? 4 : 0;
        case GDK_KEY_BackSpace:
            return gtk_text_iter_is_start(&at) ? 5 : 0;
        case GDK_KEY_Delete: case GDK_KEY_KP_Delete:
            return gtk_text_iter_is_end(&at) ? 6 : 0;
        case GDK_KEY_Up: case GDK_KEY_KP_Up:
            return tv_line_y(tv, &at) == tv_line_y(tv, &first) ? 1 : 0;
        case GDK_KEY_Down: case GDK_KEY_KP_Down:
            return tv_line_y(tv, &at) == tv_line_y(tv, &last) ? 2 : 0;
        default:
            return 0;
        }
    }
/* Shift with an arrow, the selection's moving end at the text's edge (left at its start, right at its end,
 * up on its first display line, down on its last): UXTextView's extend edges 11..14, or 0. */
static int tv_extend_of(GtkTextView* tv, guint keyval)
    {
    GtkTextBuffer* b = gtk_text_view_get_buffer(tv);
    GtkTextIter s, e, first, last;
    gtk_text_buffer_get_selection_bounds(b, &s, &e); /* s .. e in order, the caret both when nothing is selected */
    gtk_text_buffer_get_start_iter(b, &first);
    gtk_text_buffer_get_end_iter(b, &last);
    switch (keyval)
        {
        case GDK_KEY_Left: case GDK_KEY_KP_Left:
            return gtk_text_iter_is_start(&s) ? 13 : 0;
        case GDK_KEY_Right: case GDK_KEY_KP_Right:
            return gtk_text_iter_is_end(&e) ? 14 : 0;
        case GDK_KEY_Up: case GDK_KEY_KP_Up:
            return tv_line_y(tv, &s) == tv_line_y(tv, &first) ? 11 : 0;
        case GDK_KEY_Down: case GDK_KEY_KP_Down:
            return tv_line_y(tv, &e) == tv_line_y(tv, &last) ? 12 : 0;
        default:
            return 0;
        }
    }
/* Control-Z, Shift-Control-Z and Control-Y go to the toolkit's undo; the view's other editing keys
 * (cut, copy, paste, select all) are its own.  Taken in the capture phase, before the window's
 * menu shortcuts. */
static gboolean tv_key(GtkEventControllerKey* k, guint keyval, guint code, GdkModifierType mods, gpointer ud)
    {
    (void)k;
    (void)code;
    GtkTextView* tv = GTK_TEXT_VIEW(ud);
    GdkModifierType m = mods & (GDK_CONTROL_MASK | GDK_SHIFT_MASK | GDK_ALT_MASK | GDK_META_MASK);
    /* Control-Tab (Shift-Control-Tab): out of the text to a document's next (previous) part, if the
     * toolkit takes it; wherever the caret is */
    if ((keyval == GDK_KEY_Tab || keyval == GDK_KEY_ISO_Left_Tab || keyval == GDK_KEY_KP_Tab) && gTvEdge &&
        (m & ~GDK_SHIFT_MASK) == GDK_CONTROL_MASK &&
        gTvEdge(hOf(GTK_WIDGET(tv)), nOf(GTK_WIDGET(tv)), (m & GDK_SHIFT_MASK) || keyval == GDK_KEY_ISO_Left_Tab ? 16 : 15))
        return TRUE;
    /* Tab and Shift-Tab: typed by the view, or the keyboard moved on, as the toolkit's text view says
     * (UXTextView.acceptsTab) */
    if ((keyval == GDK_KEY_Tab || keyval == GDK_KEY_ISO_Left_Tab || keyval == GDK_KEY_KP_Tab) && gTvEdge &&
        (m & ~GDK_SHIFT_MASK) == 0 &&
        gTvEdge(hOf(GTK_WIDGET(tv)), nOf(GTK_WIDGET(tv)), (m & GDK_SHIFT_MASK) || keyval == GDK_KEY_ISO_Left_Tab ? 21 : 20))
        return TRUE;
    if (m == 0 && gTvEdge)
        {
        int edge = tv_edge_of(tv, keyval);
        if (edge && gTvEdge(hOf(GTK_WIDGET(tv)), nOf(GTK_WIDGET(tv)), edge))
            return TRUE;
        }
    if (m == GDK_SHIFT_MASK && gTvEdge)
        {
        int edge = tv_extend_of(tv, keyval); /* the selection goes on into the next block */
        if (edge && gTvEdge(hOf(GTK_WIDGET(tv)), nOf(GTK_WIDGET(tv)), edge))
            return TRUE;
        }
    if (!(m & (GDK_CONTROL_MASK | GDK_META_MASK)) || (m & GDK_ALT_MASK))
        return FALSE;
    guint key = gdk_keyval_to_lower(keyval);
    int h = hOf(GTK_WIDGET(tv)), n = nOf(GTK_WIDGET(tv));
    if (key == GDK_KEY_z || key == GDK_KEY_y)
        {
        if (gTvUndo)
            gTvUndo(h, n, (key == GDK_KEY_y || (m & GDK_SHIFT_MASK)) ? 1 : 0);
        return TRUE;
        }
    if (m & GDK_SHIFT_MASK)
        return FALSE;
    if ((key == GDK_KEY_b || key == GDK_KEY_i || key == GDK_KEY_u) && gTvEdge) /* the toolkit toggles the style */
        return gTvEdge(h, n, key == GDK_KEY_b ? 17 : key == GDK_KEY_i ? 18 : 19) ? TRUE : FALSE;
    if (key == GDK_KEY_x)
        g_signal_emit_by_name(tv, "cut-clipboard");
    else if (key == GDK_KEY_c)
        g_signal_emit_by_name(tv, "copy-clipboard");
    else if (key == GDK_KEY_v)
        g_signal_emit_by_name(tv, "paste-clipboard");
    else if (key == GDK_KEY_a)
        g_signal_emit_by_name(tv, "select-all", TRUE);
    else
        return FALSE;
    return TRUE;
    }
/* A view the toolkit draws took the keyboard (a document's part selected): no native widget keeps the
 * focus, so the keys go to the window's key controller and on to the toolkit.  A text view taking the
 * keyboard again (ux_gtk_textview_focus) grabs it back. */
void ux_gtk_focus_drawn(int handle)
    {
    if (handle < 0 || handle >= UXGTK_MAXW || !gWin[handle])
        return;
    gtk_root_set_focus(GTK_ROOT(gWin[handle]), NULL);
    gDrawnFocus[handle] = 1;
    }
/* For tests: whether a native text view has the window's focus. */
int ux_gtk_test_focus_is_textview(int handle)
    {
    if (handle < 0 || handle >= UXGTK_MAXW || !gWin[handle])
        return -1;
    GtkWidget* f = gtk_root_get_focus(GTK_ROOT(gWin[handle]));
    return f && GTK_IS_TEXT_VIEW(f) ? 1 : 0;
    }
void ux_gtk_test_textview_edge_key(int handle, int node, int keyval);
/* For tests: a key as GTK delivers a real one: to the focused text view (its controller, then its own
 * binding), or, no text view focused, to the window's key controller, which gives it to the toolkit. */
void ux_gtk_test_window_key(int handle, int keyval)
    {
    if (handle < 0 || handle >= UXGTK_MAXW || !gWin[handle])
        return;
    GtkWidget* f = gtk_root_get_focus(GTK_ROOT(gWin[handle]));
    if (f && GTK_IS_TEXT_VIEW(f))
        {
        ux_gtk_test_textview_edge_key(hOf(f), nOf(f), keyval);
        return;
        }
    key_pressed_cb(NULL, (guint)keyval, 0, 0, GINT_TO_POINTER(handle));
    }
/* A text view whose undo is a document's shared history (on 0): the buffer's own undo stays off, even
 * when the view stops being sensitive, so its context menu offers no undo of its own.  Its undo keys
 * already go to the toolkit (tv_key). */
static int gTvToolkitUndo[UXGTK_MAXW][UXGTK_MAXN];
void ux_gtk_textview_set_native_undo(int handle, int node, int on)
    {
    if (handle < 0 || handle >= UXGTK_MAXW || node < 0 || node >= UXGTK_MAXN)
        return;
    gTvToolkitUndo[handle][node] = on ? 0 : 1;
    GtkTextView* tv = tv_at(handle, node);
    if (tv && !on)
        {
        GtkTextBuffer* b = gtk_text_view_get_buffer(tv);
        gtk_text_buffer_set_enable_undo(b, FALSE);
        /* A document's text view: the document shows one selection across several of them at once.  A
         * buffer that selects takes the primary selection, and the one that had it deselects, so these
         * buffers stay out of the primary selection (the clipboard keeps working). */
        gtk_text_buffer_remove_selection_clipboard(b, gdk_display_get_primary_clipboard(gtk_widget_get_display(GTK_WIDGET(tv))));
        }
    }
/* For tests: a key with Shift as GTK delivers a real one: to the focused text view (its controller, then
 * its own binding, extending its selection), or, no text view focused, to the window's key controller. */
void ux_gtk_test_window_key_shift(int handle, int keyval)
    {
    if (handle < 0 || handle >= UXGTK_MAXW || !gWin[handle])
        return;
    GtkWidget* f = gtk_root_get_focus(GTK_ROOT(gWin[handle]));
    if (f && GTK_IS_TEXT_VIEW(f))
        {
        GtkTextView* tv = GTK_TEXT_VIEW(f);
        if (tv_key(NULL, (guint)keyval, 0, GDK_SHIFT_MASK, tv))
            return;
        int dir = keyval == GDK_KEY_Left || keyval == GDK_KEY_Up ? -1 : 1;
        g_signal_emit_by_name(tv, "move-cursor", (keyval == GDK_KEY_Up || keyval == GDK_KEY_Down) ? GTK_MOVEMENT_DISPLAY_LINES
                              : GTK_MOVEMENT_VISUAL_POSITIONS, dir, TRUE);
        return;
        }
    key_pressed_cb(NULL, (guint)keyval, 0, GDK_SHIFT_MASK, GINT_TO_POINTER(handle));
    }
/* For tests: a key with Control (and Shift) to the window's key controller, as GTK delivers one when no
 * native widget has the focus (a document's part selected). */
void ux_gtk_test_window_key_mods(int handle, int keyval, int shift)
    {
    if (handle < 0 || handle >= UXGTK_MAXW || !gWin[handle])
        return;
    key_pressed_cb(NULL, (guint)keyval, 0, GDK_CONTROL_MASK | (shift ? GDK_SHIFT_MASK : 0), GINT_TO_POINTER(handle));
    }
/* For tests: a key with modifiers (1 Shift, 2 Control) as GTK delivers a real one: to the focused text
 * view's controller, or, no native widget focused, to the window's Tab capture, then its key controller. */
/* For tests: the main context turned for ms (a paste reads another app's clipboard asynchronously). */
void ux_gtk_test_spin(int ms)
    {
    gint64 until = g_get_monotonic_time() + (gint64)ms * 1000;
    while (g_get_monotonic_time() < until)
        g_main_context_iteration(NULL, FALSE);
    }
/* For tests: the focused widget's own clipboard action in window `handle` (clipboard.copy, .cut,
 * .paste), as its context menu or a key binding runs it; 1 if there was one to run. */
int ux_gtk_test_clip_action(int handle, const char* role)
    {
    if (handle < 0 || handle >= UXGTK_MAXW || !gWin[handle] || !role)
        return 0;
    GtkWidget* f = gtk_root_get_focus(GTK_ROOT(gWin[handle]));
    if (!f || !(GTK_IS_TEXT(f) || GTK_IS_TEXT_VIEW(f)))
        return 0;
    const char* act = strcmp(role, "copy") == 0 ? "clipboard.copy" : strcmp(role, "cut") == 0 ? "clipboard.cut" : "clipboard.paste";
    return gtk_widget_activate_action(f, act, NULL) ? 1 : 0;
    }
void ux_gtk_test_key_mods(int handle, int keyval, int mods)
    {
    if (handle < 0 || handle >= UXGTK_MAXW || !gWin[handle])
        return;
    GdkModifierType m = ((mods & 1) ? GDK_SHIFT_MASK : 0) | ((mods & 2) ? GDK_CONTROL_MASK : 0);
    GtkWidget* f = gtk_root_get_focus(GTK_ROOT(gWin[handle]));
    if (f && GTK_IS_TEXT_VIEW(f))
        {
        tv_key(NULL, (guint)keyval, 0, m, f);
        return;
        }
    if (!drawn_tab_cb(NULL, (guint)keyval, 0, m, GINT_TO_POINTER(handle)))
        key_pressed_cb(NULL, (guint)keyval, 0, m, GINT_TO_POINTER(handle));
    }
/* For tests: an edge key as a real one goes, through the view's key controller first (the toolkit may
 * take it), then, not taken, to the view's own binding for it (move-cursor, backspace, delete). */
void ux_gtk_test_textview_edge_key(int handle, int node, int keyval)
    {
    if (!UX_NODE_OK(handle, node)) return;
    GtkTextView* tv = tv_at(handle, node);
    if (!tv)
        return;
    if (tv_key(NULL, (guint)keyval, 0, 0, tv))
        return;
    switch (keyval)
        {
        case GDK_KEY_Up:
            g_signal_emit_by_name(tv, "move-cursor", GTK_MOVEMENT_DISPLAY_LINES, -1, FALSE);
            break;
        case GDK_KEY_Down:
            g_signal_emit_by_name(tv, "move-cursor", GTK_MOVEMENT_DISPLAY_LINES, 1, FALSE);
            break;
        case GDK_KEY_Left:
            g_signal_emit_by_name(tv, "move-cursor", GTK_MOVEMENT_VISUAL_POSITIONS, -1, FALSE);
            break;
        case GDK_KEY_Right:
            g_signal_emit_by_name(tv, "move-cursor", GTK_MOVEMENT_VISUAL_POSITIONS, 1, FALSE);
            break;
        case GDK_KEY_BackSpace:
            g_signal_emit_by_name(tv, "backspace");
            break;
        case GDK_KEY_Delete:
            g_signal_emit_by_name(tv, "delete-from-cursor", GTK_DELETE_CHARS, 1);
            break;
        }
    }
/* A click (press and release, nothing selected) in a text view the user cannot edit: the byte offset of
 * the character under the press, for the toolkit's links (UXTextView.nativeClicked).  The press is seen
 * by a click gesture in the capture phase, before the view's own gestures claim it; the release by a
 * legacy controller, which no claim cancels.  A drag selects, and then nothing is reported. */
typedef void (*ux_tv_click_fn)(int handle, int node, int byte);
static ux_tv_click_fn gTvClicked;
static int gTvPressChar[UXGTK_MAXW][UXGTK_MAXN];
void ux_gtk_textview_set_click_hook(void* fn)
    {
    gTvClicked = (ux_tv_click_fn)fn;
    }
/* The character offset under (x, y) of the view, or -1 off the text (past a line's end, below the last
 * line).  The character is get_iter_at_position's, as UXTextView.indexAtPoint's (ux_gtk_textview_index_at),
 * without the trailing step: the cell the point is in. */
static int tv_char_under(GtkTextView* tv, double x, double y)
    {
    int bx = 0, by = 0;
    gtk_text_view_window_to_buffer_coords(tv, GTK_TEXT_WINDOW_WIDGET, (int)x, (int)y, &bx, &by);
    GtkTextIter over;
    if (!gtk_text_view_get_iter_at_location(tv, &over, bx, by))
        return -1;
    GtkTextIter it;
    int trailing = 0;
    gtk_text_view_get_iter_at_position(tv, &it, &trailing, bx, by);
    if (gtk_text_iter_is_end(&it) || gtk_text_iter_ends_line(&it))
        return -1;
    return gtk_text_iter_get_offset(&it);
    }
static void tv_click_pressed(GtkGestureClick* g, int n, double x, double y, gpointer ud)
    {
    GtkTextView* tv = GTK_TEXT_VIEW(ud);
    int h = GPOINTER_TO_INT(g_object_get_data(G_OBJECT(tv), "ux-handle"));
    int nd = GPOINTER_TO_INT(g_object_get_data(G_OBJECT(tv), "ux-node"));
    if (!UX_NODE_OK(h, nd))
        return;
    gTvPressChar[h][nd] = (n == 1 && gTvClicked && !gtk_text_view_get_editable(tv)) ? tv_char_under(tv, x, y) : -1;
    }
static void tv_click_released(GtkTextView* tv)
    {
    int h = GPOINTER_TO_INT(g_object_get_data(G_OBJECT(tv), "ux-handle"));
    int nd = GPOINTER_TO_INT(g_object_get_data(G_OBJECT(tv), "ux-node"));
    if (!UX_NODE_OK(h, nd))
        return;
    int ci = gTvPressChar[h][nd];
    gTvPressChar[h][nd] = -1;
    GtkTextBuffer* b = gtk_text_view_get_buffer(tv);
    if (ci < 0 || !gTvClicked || gtk_text_view_get_editable(tv) || gtk_text_buffer_get_has_selection(b))
        return;
    char* t = tv_all(b);
    int byte = tv_byte_of(t, ci);
    g_free(t);
    gTvClicked(h, nd, byte);
    }
static gboolean tv_click_event(GtkEventControllerLegacy* c, GdkEvent* ev, gpointer ud)
    {
    if (gdk_event_get_event_type(ev) == GDK_BUTTON_RELEASE && gdk_button_event_get_button(ev) == 1)
        tv_click_released(GTK_TEXT_VIEW(ud));
    return FALSE;
    }
/* For tests (GTK 4 cannot make pointer events): the press handler at the character at byte `byte`, then
 * the release handler; a drag is the selection it makes, from that character 4 on.  1 if the view is there. */
int ux_gtk_test_textview_click(int handle, int node, int byte, int drag)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    GtkTextView* tv = tv_at(handle, node);
    if (!tv)
        return 0;
    GtkTextBuffer* b = gtk_text_view_get_buffer(tv);
    char* t = tv_all(b);
    int ci = tv_char_of(t, byte);
    g_free(t);
    GtkTextIter it;
    gtk_text_buffer_get_iter_at_offset(b, &it, ci);
    GdkRectangle r;
    gtk_text_view_get_iter_location(tv, &it, &r);
    int wx = 0, wy = 0;
    gtk_text_view_buffer_to_window_coords(tv, GTK_TEXT_WINDOW_WIDGET, r.x + (r.width > 1 ? r.width / 2 : 0), r.y + r.height / 2, &wx, &wy);
    gTvPressChar[handle][node] = (gTvClicked && !gtk_text_view_get_editable(tv)) ? tv_char_under(tv, wx, wy) : -1;
    if (drag)
        {
        GtkTextIter e;
        gtk_text_buffer_get_iter_at_offset(b, &e, ci + 4);
        gtk_text_buffer_select_range(b, &it, &e);
        }
    tv_click_released(tv);
    if (drag)
        gtk_text_buffer_place_cursor(b, &it);
    return 1;
    }
void ux_gtk_make_textview(int handle, int node, int x, int y, int w, int h)
    {
    if (!UX_NODE_OK(handle, node)) return;
    GtkWidget* sw = gtk_scrolled_window_new();
    gtk_scrolled_window_set_policy(GTK_SCROLLED_WINDOW(sw), GTK_POLICY_NEVER, GTK_POLICY_AUTOMATIC);
    gtk_scrolled_window_set_has_frame(GTK_SCROLLED_WINDOW(sw), TRUE);
    GtkWidget* tw = gtk_text_view_new();
    GtkTextView* tv = GTK_TEXT_VIEW(tw);
    gtk_text_view_set_wrap_mode(tv, GTK_WRAP_WORD_CHAR);
    gtk_text_view_set_left_margin(tv, 4);
    gtk_text_view_set_right_margin(tv, 4);
    gtk_text_view_set_top_margin(tv, 3);
    GtkTextBuffer* b = gtk_text_view_get_buffer(tv);
    gtk_text_buffer_set_enable_undo(b, FALSE);
    g_object_set_data(G_OBJECT(tw), "ux-handle", GINT_TO_POINTER(handle));
    g_object_set_data(G_OBJECT(tw), "ux-node", GINT_TO_POINTER(node));
    g_signal_connect(b, "insert-text", G_CALLBACK(tv_insert_before), tv);
    g_signal_connect(b, "changed", G_CALLBACK(tv_changed), tv);
    g_signal_connect(b, "mark-set", G_CALLBACK(tv_mark_set), tv);
    GtkEventController* keys = gtk_event_controller_key_new();
    gtk_event_controller_set_propagation_phase(keys, GTK_PHASE_CAPTURE);
    g_signal_connect(keys, "key-pressed", G_CALLBACK(tv_key), tv);
    gtk_widget_add_controller(tw, keys);
    GtkGesture* click = gtk_gesture_click_new();
    gtk_gesture_single_set_button(GTK_GESTURE_SINGLE(click), 1);
    gtk_event_controller_set_propagation_phase(GTK_EVENT_CONTROLLER(click), GTK_PHASE_CAPTURE);
    g_signal_connect(click, "pressed", G_CALLBACK(tv_click_pressed), tv);
    gtk_widget_add_controller(tw, GTK_EVENT_CONTROLLER(click));
    GtkEventController* rel = gtk_event_controller_legacy_new();
    gtk_event_controller_set_propagation_phase(rel, GTK_PHASE_CAPTURE);
    g_signal_connect(rel, "event", G_CALLBACK(tv_click_event), tv);
    gtk_widget_add_controller(tw, rel);
    priv_hook(tw);
    gtk_scrolled_window_set_child(GTK_SCROLLED_WINDOW(sw), tw);
    park(handle, node, sw, x, y, w, h);
    gTv[handle][node] = tv;
    gTvSwEdge[handle][node] = 0;
    gTvForcedW[handle][node] = 0;
    memset(gTvTyping[handle][node], 0, sizeof gTvTyping[handle][node]);
    gTvLastSel[handle][node][0] = gTvLastSel[handle][node][1] = 0;
    gTvPressChar[handle][node] = -1;
    }
void ux_gtk_textview_set_all(int handle, int node, const char* text, int nbytes, const int* runs, int nruns)
    {
    if (!UX_NODE_OK(handle, node)) return;
    GtkTextView* tv = tv_at(handle, node);
    if (!tv)
        return;
    GtkTextBuffer* b = gtk_text_view_get_buffer(tv);
    gTvQuiet++;
    gtk_text_buffer_set_text(b, text ? text : "", nbytes);
    char* t = tv_all(b);
    tv_apply_runs(b, t, 0, runs, nruns);
    g_free(t);
    gTvQuiet--;
    }
void ux_gtk_textview_replace(int handle, int node, int start, int len, const char* text, int nbytes,
                             const int* runs, int nruns, int attrsOnly)
    {
    GtkTextView* tv = tv_at(handle, node);
    if (!tv)
        return;
    GtkTextBuffer* b = gtk_text_view_get_buffer(tv);
    gTvQuiet++;
    char* t = tv_all(b);
    int a = tv_char_of(t, start), z = tv_char_of(t, start + len);
    g_free(t);
    if (!attrsOnly)
        {
        GtkTextIter i0, i1;
        gtk_text_buffer_get_iter_at_offset(b, &i0, a);
        gtk_text_buffer_get_iter_at_offset(b, &i1, z);
        gtk_text_buffer_delete(b, &i0, &i1);
        gtk_text_buffer_get_iter_at_offset(b, &i0, a);
        gtk_text_buffer_insert(b, &i0, text ? text : "", nbytes);
        }
    t = tv_all(b);
    int e = tv_char_of(t, start + nbytes);
    tv_style(b, a, e, 0, 0, 0);
    tv_apply_runs(b, t, start, runs, nruns);
    g_free(t);
    gTvQuiet--;
    }
/* the runs the content has, and how many bytes: one pass that writes only when buf is given */
static int tv_walk(GtkTextBuffer* b, char* buf, int cap, int* runs, int maxRuns, int* nbytes)
    {
    GtkTextIter it, end;
    gtk_text_buffer_get_bounds(b, &it, &end);
    int k = 0, at = 0;
    int pf = -1, pc = 0, pz = 0;
    while (!gtk_text_iter_equal(&it, &end))
        {
        GtkTextIter next = it;
        if (!gtk_text_iter_forward_to_tag_toggle(&next, NULL))
            next = end;
        int f, c, z;
        tv_style_at(&it, &f, &c, &z);
        char* seg = gtk_text_buffer_get_text(b, &it, &next, TRUE);
        int n = (int)strlen(seg);
        if (buf && at + n < cap)
            memcpy(buf + at, seg, (size_t)n);
        g_free(seg);
        if (k > 0 && f == pf && c == pc && z == pz)
            {
            if (runs && k - 1 < maxRuns)
                runs[(k - 1) * UX_TV_RUN + 1] += n;
            }
        else
            {
            if (runs && k < maxRuns)
                {
                runs[k * UX_TV_RUN] = at;
                runs[k * UX_TV_RUN + 1] = n;
                runs[k * UX_TV_RUN + 2] = f;
                runs[k * UX_TV_RUN + 3] = c;
                runs[k * UX_TV_RUN + 4] = z;
                }
            k++;
            pf = f;
            pc = c;
            pz = z;
            }
        at += n;
        it = next;
        }
    if (buf && cap > 0)
        buf[at < cap ? at : cap - 1] = 0;
    if (nbytes)
        *nbytes = at;
    return k;
    }
void ux_gtk_textview_size(int handle, int node, int* nbytes, int* nruns)
    {
    if (!UX_NODE_OK(handle, node)) return;
    GtkTextView* tv = tv_at(handle, node);
    *nbytes = 0;
    *nruns = 0;
    if (tv)
        *nruns = tv_walk(gtk_text_view_get_buffer(tv), NULL, 0, NULL, 0, nbytes);
    }
int ux_gtk_textview_read(int handle, int node, char* buf, int cap, int* runs, int maxRuns)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    GtkTextView* tv = tv_at(handle, node);
    if (!tv || cap <= 0)
        return 0;
    int k = tv_walk(gtk_text_view_get_buffer(tv), buf, cap, runs, maxRuns, NULL);
    return k < maxRuns ? k : maxRuns;
    }
/* The widget the toolkit frames for a text view: its scrolled window, or the text view itself. */
static GtkWidget* tv_outer(GtkTextView* tv)
    {
    GtkWidget* sw = gtk_widget_get_ancestor(GTK_WIDGET(tv), GTK_TYPE_SCROLLED_WINDOW);
    return sw ? sw : GTK_WIDGET(tv);
    }
/* The byte offset a caret takes at point (x, y) of the text view, in the toolkit's terms (UXTextView.
   indexAtPoint). */
int ux_gtk_textview_index_at(int handle, int node, int x, int y)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    GtkTextView* tv = tv_at(handle, node);
    if (!tv)
        return -1;
    graphene_point_t in = GRAPHENE_POINT_INIT((float)x, (float)y), out;
    if (!gtk_widget_compute_point(tv_outer(tv), GTK_WIDGET(tv), &in, &out))
        out = in;
    int bx = 0, by = 0;
    gtk_text_view_window_to_buffer_coords(tv, GTK_TEXT_WINDOW_WIDGET, (int)out.x, (int)out.y, &bx, &by);
    GtkTextIter it;
    int trailing = 0;
    gtk_text_view_get_iter_at_position(tv, &it, &trailing, bx, by);
    gtk_text_iter_forward_chars(&it, trailing);
    GtkTextBuffer* b = gtk_text_view_get_buffer(tv);
    char* t = tv_all(b);
    int r = tv_byte_of(t, gtk_text_iter_get_offset(&it));
    g_free(t);
    return r;
    }
/* Where a caret at byte offset index is drawn: its top-left and height (UXTextView.caretRectAt). */
int ux_gtk_textview_caret_rect(int handle, int node, int index, int* x, int* y, int* h)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    GtkTextView* tv = tv_at(handle, node);
    if (!tv)
        return 0;
    GtkTextBuffer* b = gtk_text_view_get_buffer(tv);
    char* t = tv_all(b);
    GtkTextIter it;
    gtk_text_buffer_get_iter_at_offset(b, &it, tv_char_of(t, index));
    g_free(t);
    GdkRectangle r;
    gtk_text_view_get_iter_location(tv, &it, &r);
    int wx = 0, wy = 0;
    gtk_text_view_buffer_to_window_coords(tv, GTK_TEXT_WINDOW_WIDGET, r.x, r.y, &wx, &wy);
    graphene_point_t in = GRAPHENE_POINT_INIT((float)wx, (float)wy), out;
    if (!gtk_widget_compute_point(GTK_WIDGET(tv), tv_outer(tv), &in, &out))
        out = in;
    *x = (int)out.x;
    *y = (int)out.y;
    *h = r.height > 0 ? r.height : 16;
    return 1;
    }
void ux_gtk_textview_selection(int handle, int node, int* start, int* len)
    {
    if (!UX_NODE_OK(handle, node)) return;
    GtkTextView* tv = tv_at(handle, node);
    *start = 0;
    *len = 0;
    if (tv)
        tv_selection_now(gtk_text_view_get_buffer(tv), start, len);
    }
// A find's matches (UXTextView.find) as two tags, uxfind and uxfindcur: no "ux-" prefix, so the run
// reader (tv_style_at) never takes them for a style, and GTK's undo records text, not tags.
static GtkTextTag* tv_find_tag(GtkTextBuffer* b, const char* name, const char* colour)
    {
    GtkTextTag* t = gtk_text_tag_table_lookup(gtk_text_buffer_get_tag_table(b), name);
    if (!t)
        t = gtk_text_buffer_create_tag(b, name, "background", colour, NULL);
    return t;
    }
void ux_gtk_textview_set_find_marks(int handle, int node, int* ranges, int n, int current)
    {
    if (!UX_NODE_OK(handle, node)) return;
    GtkTextView* tv = tv_at(handle, node);
    if (!tv)
        return;
    GtkTextBuffer* b = gtk_text_view_get_buffer(tv);
    GtkTextTag* all = tv_find_tag(b, "uxfind", "#ffeb5a");
    GtkTextTag* cur = tv_find_tag(b, "uxfindcur", "#ff9600");
    GtkTextIter s0, e0;
    gtk_text_buffer_get_bounds(b, &s0, &e0);
    gTvQuiet++;
    gtk_text_buffer_remove_tag(b, all, &s0, &e0);
    gtk_text_buffer_remove_tag(b, cur, &s0, &e0);
    char* t = tv_all(b);
    for (int i = 0; i < n; i++)
        {
        GtkTextIter a, z;
        gtk_text_buffer_get_iter_at_offset(b, &a, tv_char_of(t, ranges[i * 2]));
        gtk_text_buffer_get_iter_at_offset(b, &z, tv_char_of(t, ranges[i * 2] + ranges[i * 2 + 1]));
        gtk_text_buffer_apply_tag(b, i == current ? cur : all, &a, &z);
        }
    g_free(t);
    gTvQuiet--;
    }
// A find's mark at byte offset at, for a test: 2 the current match, 1 another, 0 none.
int ux_gtk_test_textview_mark_at(int handle, int node, int at)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    GtkTextView* tv = tv_at(handle, node);
    if (!tv)
        return 0;
    GtkTextBuffer* b = gtk_text_view_get_buffer(tv);
    char* t = tv_all(b);
    GtkTextIter it;
    gtk_text_buffer_get_iter_at_offset(b, &it, tv_char_of(t, at));
    g_free(t);
    GtkTextTagTable* tt = gtk_text_buffer_get_tag_table(b);
    GtkTextTag* cur = gtk_text_tag_table_lookup(tt, "uxfindcur");
    GtkTextTag* all = gtk_text_tag_table_lookup(tt, "uxfind");
    if (cur && gtk_text_iter_has_tag(&it, cur))
        return 2;
    if (all && gtk_text_iter_has_tag(&it, all))
        return 1;
    return 0;
    }
void ux_gtk_textview_set_selection(int handle, int node, int start, int len)
    {
    if (!UX_NODE_OK(handle, node)) return;
    GtkTextView* tv = tv_at(handle, node);
    if (!tv)
        return;
    GtkTextBuffer* b = gtk_text_view_get_buffer(tv);
    char* t = tv_all(b);
    GtkTextIter a, z;
    gtk_text_buffer_get_iter_at_offset(b, &a, tv_char_of(t, start));
    gtk_text_buffer_get_iter_at_offset(b, &z, tv_char_of(t, start + len));
    g_free(t);
    gTvQuiet++;
    gtk_text_buffer_select_range(b, &z, &a);
    gtk_text_view_scroll_mark_onscreen(tv, gtk_text_buffer_get_insert(b));
    gTvQuiet--;
    gTvLastSel[handle][node][0] = start;
    gTvLastSel[handle][node][1] = len;
    }
void ux_gtk_textview_set_typing(int handle, int node, int flags, int colour, int size)
    {
    if (!UX_NODE_OK(handle, node)) return;
    if (!tv_at(handle, node))
        return;
    gTvTyping[handle][node][0] = 1;
    gTvTyping[handle][node][1] = flags;
    gTvTyping[handle][node][2] = colour;
    gTvTyping[handle][node][3] = size;
    }
/* Editable or not (read-only: no caret, still selects and copies; the app's own buffer changes still go
 * in, as only the interactive inserts ask the view), and the height of its laid-out text at its width,
 * its margins included. */
/* A text view's placeholder: a dimmed label overlaid at the top of its text, shown while the buffer
 * is empty (tv_ph_sync, on every change, which runs even while a change is the toolkit's own). */
static void tv_ph_sync(GtkTextBuffer* b, gpointer ud)
    {
    GtkWidget* label = g_object_get_data(G_OBJECT(ud), "ux-placeholder");
    if (label)
        {
        const char* t = gtk_label_get_text(GTK_LABEL(label));
        gtk_widget_set_visible(label, t && t[0] && gtk_text_buffer_get_char_count(b) == 0);
        }
    }
void ux_gtk_textview_set_placeholder(int handle, int node, const char* text)
    {
    if (!UX_NODE_OK(handle, node)) return;
    GtkTextView* tv = tv_at(handle, node);
    if (!tv)
        return;
    GtkWidget* label = g_object_get_data(G_OBJECT(tv), "ux-placeholder");
    if (!label)
        {
        if (!text || !text[0])
            return;
        label = gtk_label_new("");
        gtk_widget_add_css_class(label, "dim-label");
        gtk_widget_set_can_target(label, FALSE); /* clicks reach the text */
        gtk_text_view_add_overlay(tv, label, 0, 0);
        g_object_set_data(G_OBJECT(tv), "ux-placeholder", label);
        g_signal_connect(gtk_text_view_get_buffer(tv), "changed", G_CALLBACK(tv_ph_sync), tv);
        }
    gtk_label_set_text(GTK_LABEL(label), text ? text : "");
    tv_ph_sync(gtk_text_view_get_buffer(tv), tv);
    }
/* For tests: a text view's placeholder into out; 1 while it shows (the text empty), else 0. */
int ux_gtk_test_textview_placeholder(int handle, int node, char* out, int cap)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    GtkTextView* tv = tv_at(handle, node);
    GtkWidget* label = tv ? g_object_get_data(G_OBJECT(tv), "ux-placeholder") : NULL;
    if (cap > 0)
        snprintf(out, (size_t)cap, "%s", label ? gtk_label_get_text(GTK_LABEL(label)) : "");
    return label && gtk_widget_get_visible(label) ? 1 : 0;
    }
/* For tests: at byte b of a text view's text, the paragraph's left margin and first-line indent and
 * whether the character is struck through and underlined, from its tags.  0 when there is no such view. */
int ux_gtk_test_textview_para(int handle, int node, int b, int* left, int* indent, int* strike, int* under)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    GtkTextView* tv = tv_at(handle, node);
    if (!tv)
        return 0;
    GtkTextBuffer* buf = gtk_text_view_get_buffer(tv);
    GtkTextIter s, e;
    gtk_text_buffer_get_bounds(buf, &s, &e);
    char* t = gtk_text_buffer_get_text(buf, &s, &e, FALSE);
    GtkTextIter it;
    gtk_text_buffer_get_iter_at_offset(buf, &it, tv_char_of(t, b));
    g_free(t);
    *left = 0;
    *indent = 0;
    *strike = 0;
    *under = 0;
    GSList* tags = gtk_text_iter_get_tags(&it);
    for (GSList* l = tags; l; l = l->next)
        {
        char* name = NULL;
        g_object_get(l->data, "name", &name, NULL);
        if (name && !strncmp(name, "ux-q", 4))
            g_object_get(l->data, "left-margin", left, "indent", indent, NULL);
        else if (name && !strcmp(name, "ux-x"))
            *strike = 1;
        else if (name && !strcmp(name, "ux-u"))
            *under = 1;
        g_free(name);
        }
    g_slist_free(tags);
    return 1;
    }
/* For tests: how byte b shows, from its tags' properties -- v[0] the size (0 the view's), v[1] 1 if bold,
 * v[2] the highlight (0x01RRGGBB, 0 none), v[3] the left margin, v[4] the alignment (UX_ALIGN_*) -- and
 * its family ("" for the view's). */
int ux_gtk_test_textview_look(int handle, int node, int b, int* v, char* fam, int cap)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    GtkTextView* tv = tv_at(handle, node);
    if (!tv || cap <= 0)
        return 0;
    GtkTextBuffer* buf = gtk_text_view_get_buffer(tv);
    GtkTextIter s, e;
    gtk_text_buffer_get_bounds(buf, &s, &e);
    char* t = gtk_text_buffer_get_text(buf, &s, &e, FALSE);
    GtkTextIter it;
    gtk_text_buffer_get_iter_at_offset(buf, &it, tv_char_of(t, b));
    g_free(t);
    for (int k = 0; k < 5; k++)
        v[k] = 0;
    fam[0] = 0;
    GSList* tags = gtk_text_iter_get_tags(&it);
    for (GSList* l = tags; l; l = l->next)
        {
        GtkTextTag* tag = l->data;
        gboolean set = FALSE;
        g_object_get(tag, "size-set", &set, NULL); /* a size tag's (absolute) size */
        if (set)
            {
            int z = 0;
            g_object_get(tag, "size", &z, NULL);
            v[0] = z / PANGO_SCALE;
            }
        g_object_get(tag, "weight-set", &set, NULL);
        if (set)
            {
            int w = 0;
            g_object_get(tag, "weight", &w, NULL);
            if (w >= PANGO_WEIGHT_BOLD)
                v[1] = 1;
            }
        g_object_get(tag, "background-set", &set, NULL);
        if (set)
            {
            GdkRGBA* c = NULL;
            g_object_get(tag, "background-rgba", &c, NULL);
            if (c)
                {
                v[2] = 0x1000000 | ((int)(c->red * 255 + 0.5) << 16) | ((int)(c->green * 255 + 0.5) << 8) | (int)(c->blue * 255 + 0.5);
                gdk_rgba_free(c);
                }
            }
        g_object_get(tag, "left-margin-set", &set, NULL);
        if (set)
            g_object_get(tag, "left-margin", &v[3], NULL);
        g_object_get(tag, "justification-set", &set, NULL);
        if (set)
            {
            int j = 0;
            g_object_get(tag, "justification", &j, NULL);
            v[4] = j == GTK_JUSTIFY_RIGHT ? 1 : j == GTK_JUSTIFY_CENTER ? 2 : j == GTK_JUSTIFY_FILL ? 3 : 0;
            }
        g_object_get(tag, "family-set", &set, NULL);
        if (set)
            {
            char* f = NULL;
            g_object_get(tag, "family", &f, NULL);
            if (f && strcmp(f, "monospace"))
                snprintf(fam, (size_t)cap, "%s", f);
            g_free(f);
            }
        }
    g_slist_free(tags);
    return 1;
    }
void ux_gtk_textview_set_editable(int handle, int node, int on)
    {
    if (!UX_NODE_OK(handle, node)) return;
    GtkTextView* tv = tv_at(handle, node);
    if (!tv)
        return;
    gtk_text_view_set_editable(tv, on != 0);
    gtk_text_view_set_cursor_visible(tv, on != 0);
    }
/* Embedded in a document: no frame and no scroll bars round the text, and no background of its own, so the
 * block reads as part of the page; the document sizes it to its text, so it never scrolls itself. */
void ux_gtk_textview_set_embedded(int handle, int node, int on)
    {
    if (!UX_NODE_OK(handle, node)) return;
    GtkTextView* tv = tv_at(handle, node);
    if (!tv)
        return;
    GtkWidget* sw = gtk_widget_get_ancestor(GTK_WIDGET(tv), GTK_TYPE_SCROLLED_WINDOW);
    gTvSwEdge[handle][node] = 0; /* none when embedded; measured again from the next layout otherwise */
    gTvForcedW[handle][node] = 0;
    if (sw)
        {
        gtk_scrolled_window_set_has_frame(GTK_SCROLLED_WINDOW(sw), !on);
        gtk_scrolled_window_set_policy(GTK_SCROLLED_WINDOW(sw), GTK_POLICY_NEVER, on ? GTK_POLICY_EXTERNAL : GTK_POLICY_AUTOMATIC);
        }
    if (on)
        gtk_widget_add_css_class(GTK_WIDGET(tv), "ux-embedded");
    else
        gtk_widget_remove_css_class(GTK_WIDGET(tv), "ux-embedded");
    static GtkCssProvider* css = NULL;
    if (on && !css)
        {
        css = gtk_css_provider_new();
        gtk_css_provider_load_from_string(css, "textview.ux-embedded, textview.ux-embedded > text { background: transparent; }");
        gtk_style_context_add_provider_for_display(gdk_display_get_default(), GTK_STYLE_PROVIDER(css), GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
        }
    }
/* For tests: whether the text view has a frame or a scroll bar it may show (1), or neither (0); -1 for none. */
int ux_gtk_test_textview_framed(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    GtkTextView* tv = tv_at(handle, node);
    if (!tv)
        return -1;
    GtkWidget* sw = gtk_widget_get_ancestor(GTK_WIDGET(tv), GTK_TYPE_SCROLLED_WINDOW);
    if (!sw)
        return 0;
    GtkPolicyType hp, vp;
    gtk_scrolled_window_get_policy(GTK_SCROLLED_WINDOW(sw), &hp, &vp);
    return (gtk_scrolled_window_get_has_frame(GTK_SCROLLED_WINDOW(sw)) || hp == GTK_POLICY_AUTOMATIC || hp == GTK_POLICY_ALWAYS ||
            vp == GTK_POLICY_AUTOMATIC || vp == GTK_POLICY_ALWAYS) ? 1 : 0;
    }
int ux_gtk_textview_content_height(int handle, int node, int width)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    GtkTextView* tv = tv_at(handle, node);
    if (!tv)
        return 0;
    /* at the width asked for, which GTK applies only on its next frame: the text view's own width is
     * the asked one less what its scrolled window takes around it now */
    GtkWidget* sw = gtk_widget_get_ancestor(GTK_WIDGET(tv), GTK_TYPE_SCROLLED_WINDOW);
    int w = width > 0 ? width : gtk_widget_get_width(GTK_WIDGET(tv));
    /* what the scrolled window takes round the text (its frame, a scroller beside it): never less than
     * nothing.  The text view is allocated here, ahead of the window, so on a later call it can be the
     * wider of the two; taken as it came, that negative edge widened the view by its own width at every
     * measure, and the text, laid out on one long line, measured one line tall. */
    if (sw && width > 0)
        {
        int tw = gtk_widget_get_width(GTK_WIDGET(tv)), swW = gtk_widget_get_width(sw);
        if (swW > 0 && tw > 0 && tw != gTvForcedW[handle][node])
            gTvSwEdge[handle][node] = swW > tw ? swW - tw : 0; /* both as GTK last laid them out */
        w -= gTvSwEdge[handle][node];
        }
    if (w < 1)
        w = 1;
    /* GtkTextView's measure answers from its present layout whatever width it is given, so the view
     * is given the width at once (the frame's own allocation, next, is the same width) and its
     * layout's end read: the last line's y range, and the margins.  GTK lays out (validates) only the
     * lines on screen, and an unvalidated line is 0 px tall in its sums; a view sized to its text is
     * as tall as what it has validated, so a view one line tall measured one line tall for ever.  So
     * the allocation for the measure is tall enough for every line to be on screen, then put back. */
    GtkAllocation al;
    gtk_widget_get_allocation(GTK_WIDGET(tv), &al);
    int oldH = al.height;
    if (gtk_widget_get_realized(GTK_WIDGET(tv)))
        {
        al.width = w;
        al.height = 30000;
        gtk_widget_size_allocate(GTK_WIDGET(tv), &al, -1);
        gTvForcedW[handle][node] = w;
        }
    GtkTextIter end;
    gtk_text_buffer_get_end_iter(gtk_text_view_get_buffer(tv), &end);
    int y = 0, h = 0;
    gtk_text_view_get_line_yrange(tv, &end, &y, &h);
    if (gtk_widget_get_realized(GTK_WIDGET(tv)) && oldH > 0 && oldH != al.height)
        {
        al.height = oldH;
        gtk_widget_size_allocate(GTK_WIDGET(tv), &al, -1);
        }
    return y + h + gtk_text_view_get_top_margin(tv) + gtk_text_view_get_bottom_margin(tv);
    }
/* For tests: 1 editable, plus 2 when the caret shows. */
int ux_gtk_test_textview_editable(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    GtkTextView* tv = tv_at(handle, node);
    return tv ? (gtk_text_view_get_editable(tv) ? 1 : 0) + (gtk_text_view_get_cursor_visible(tv) ? 2 : 0) : -1;
    }
void ux_gtk_textview_focus(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node)) return;
    GtkTextView* tv = tv_at(handle, node);
    if (tv)
        gtk_widget_grab_focus(GTK_WIDGET(tv));
    }
/* Whether the native text view is its window's focus widget: 1 or 0 (-1 for no such view). */
int ux_gtk_textview_has_focus(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    GtkTextView* tv = tv_at(handle, node);
    if (!tv)
        return -1;
    GtkRoot* r = gtk_widget_get_root(GTK_WIDGET(tv));
    return r && gtk_root_get_focus(r) == GTK_WIDGET(tv) ? 1 : 0;
    }
/* The look, as CSS: each text view has a class of its own ("ux-tv-<handle>-<node>") and one
 * display-wide provider holds every view's rules, rebuilt when one changes.  Text with no tag of its
 * own takes the widget's colour, size and face, so reading the tags back is not affected. */
static char* gTvCss[UXGTK_MAXW][UXGTK_MAXN];
static GtkCssProvider* gTvCssProvider;
/* Sensitive text (UXTextField/UXTextView.setSensitive): shown, but input hints that ask the input method
 * not to spellcheck, offer emoji or learn (GTK_INPUT_HINT_PRIVATE), the password purpose (the text stays
 * visible: that is the entry's visibility, not its purpose), and no undo.  GTK 4 attaches no spell
 * checker of its own. */
static unsigned char gSens[UXGTK_MAXW][UXGTK_MAXN];
void ux_gtk_set_sensitive(int handle, int node, int on)
    {
    if (handle <= 0 || handle >= UXGTK_MAXW || node < 0 || node >= UXGTK_MAXN)
        return;
    if ((gSens[handle][node] != 0) == (on != 0))
        return;
    GtkInputHints quiet = GTK_INPUT_HINT_NO_SPELLCHECK | GTK_INPUT_HINT_NO_EMOJI | GTK_INPUT_HINT_PRIVATE;
    GtkTextView* tv = tv_at(handle, node);
    if (tv)
        {
        gtk_text_view_set_input_hints(tv, on ? quiet : GTK_INPUT_HINT_NONE);
        gtk_text_view_set_input_purpose(tv, on ? GTK_INPUT_PURPOSE_PASSWORD : GTK_INPUT_PURPOSE_FREE_FORM);
        gtk_text_buffer_set_enable_undo(gtk_text_view_get_buffer(tv), !on && !gTvToolkitUndo[handle][node]);
        }
    else if (gCtl[handle][node] && GTK_IS_ENTRY(gCtl[handle][node]))
        {
        GtkEntry* e = GTK_ENTRY(gCtl[handle][node]);
        gtk_entry_set_input_hints(e, on ? quiet : GTK_INPUT_HINT_NONE);
        gtk_entry_set_input_purpose(e, on ? GTK_INPUT_PURPOSE_PASSWORD : GTK_INPUT_PURPOSE_FREE_FORM);
        gtk_entry_set_visibility(e, TRUE);   /* shown: sensitive is not secure */
        gtk_editable_set_enable_undo(GTK_EDITABLE(e), !on);
        }
    else
        return;
    gSens[handle][node] = on ? 1 : 0;
    }
/* For tests: bits -- 1 spellcheck not excluded, 2 learning not excluded (no PRIVATE hint), 4 undo on,
 * 8 not the password purpose, 16 hidden text -- 0 for a sensitive input. */
int ux_gtk_test_input_services(int handle, int node)
    {
    if (handle <= 0 || handle >= UXGTK_MAXW || node < 0 || node >= UXGTK_MAXN)
        return -1;
    GtkInputHints h;
    GtkInputPurpose p;
    gboolean undo, shown = TRUE;
    GtkTextView* tv = tv_at(handle, node);
    if (tv)
        {
        h = gtk_text_view_get_input_hints(tv);
        p = gtk_text_view_get_input_purpose(tv);
        undo = gtk_text_buffer_get_enable_undo(gtk_text_view_get_buffer(tv));
        }
    else if (gCtl[handle][node] && GTK_IS_ENTRY(gCtl[handle][node]))
        {
        GtkEntry* e = GTK_ENTRY(gCtl[handle][node]);
        h = gtk_entry_get_input_hints(e);
        p = gtk_entry_get_input_purpose(e);
        undo = gtk_editable_get_enable_undo(GTK_EDITABLE(e));
        shown = gtk_entry_get_visibility(e);
        }
    else
        return -1;
    int b = 0;
    if (!(h & GTK_INPUT_HINT_NO_SPELLCHECK)) b |= 1;
    if (!(h & GTK_INPUT_HINT_PRIVATE)) b |= 2;
    if (undo) b |= 4;
    if (p != GTK_INPUT_PURPOSE_PASSWORD) b |= 8;
    if (!shown) b |= 16;
    return b;
    }
void ux_gtk_textview_set_look(int handle, int node, int bg, int ink, int caret, int sel, int size, int mono)
    {
    if (!UX_NODE_OK(handle, node)) return;
    GtkTextView* tv = tv_at(handle, node);
    if (!tv)
        return;
    char cls[32];
    snprintf(cls, sizeof cls, "ux-tv-%d-%d", handle, node);
    gtk_widget_add_css_class(GTK_WIDGET(tv), cls);
    char rules[1024];
    int n = 0;
    n += snprintf(rules + n, sizeof rules - n, "textview.%s text {", cls);
    if (bg)
        n += snprintf(rules + n, sizeof rules - n, " background-color: #%06x;", bg & 0xFFFFFF);
    if (ink)
        n += snprintf(rules + n, sizeof rules - n, " color: #%06x;", ink & 0xFFFFFF);
    if (caret || ink)
        n += snprintf(rules + n, sizeof rules - n, " caret-color: #%06x;", (caret ? caret : ink) & 0xFFFFFF);
    if (size > 0)
        n += snprintf(rules + n, sizeof rules - n, " font-size: %dpx;", size);
    if (mono)
        n += snprintf(rules + n, sizeof rules - n, " font-family: monospace;");
    n += snprintf(rules + n, sizeof rules - n, " }\n");
    if (bg)
        n += snprintf(rules + n, sizeof rules - n, "textview.%s { background-color: #%06x; }\n", cls, bg & 0xFFFFFF);
    if (sel)
        n += snprintf(rules + n, sizeof rules - n, "textview.%s text selection { background-color: #%06x; }\n", cls,
                      sel & 0xFFFFFF);
    g_free(gTvCss[handle][node]);
    gTvCss[handle][node] = g_strdup(rules);
    GString* all = g_string_new("");
    for (int h = 0; h < UXGTK_MAXW; h++)
        for (int k = 0; k < UXGTK_MAXN; k++)
            if (gTvCss[h][k])
                g_string_append(all, gTvCss[h][k]);
    if (!gTvCssProvider)
        {
        gTvCssProvider = gtk_css_provider_new();
        gtk_style_context_add_provider_for_display(gdk_display_get_default(), GTK_STYLE_PROVIDER(gTvCssProvider),
                                                   GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
        }
#if GTK_CHECK_VERSION(4, 12, 0)
    gtk_css_provider_load_from_string(gTvCssProvider, all->str);
#else
    gtk_css_provider_load_from_data(gTvCssProvider, all->str, -1);
#endif
    g_string_free(all, TRUE);
    }
/* the rigs': text typed at the cursor as the user types it (the view reports the change) */
void ux_gtk_test_textview_type(int handle, int node, const char* text)
    {
    if (!UX_NODE_OK(handle, node)) return;
    GtkTextView* tv = tv_at(handle, node);
    if (tv)
        gtk_text_buffer_insert_interactive_at_cursor(gtk_text_view_get_buffer(tv), text, -1, gtk_text_view_get_editable(tv));
    }
/* ...and an editing key: Control (and Shift) with key, through the view's own key handler */
int ux_gtk_test_textview_key(int handle, int node, int key, int shift)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    GtkTextView* tv = tv_at(handle, node);
    if (!tv)
        return 0;
    return tv_key(NULL, (guint)key, 0, GDK_CONTROL_MASK | (shift ? GDK_SHIFT_MASK : 0), tv) ? 1 : 0;
    }

/* ── posted work (UXViewDriver.setPostedHook) ────────────────────────────────
 * Another thread posted to RunLoop.main().  A wake adds one idle source to the default main
 * context; adding it wakes the context from any thread, so the wait in ux_gtk_wait_event_ms
 * (or a nested loop's) returns and runs fn on the UI thread.  One source at a time: the flag is
 * cleared before fn runs, and the poster queues its work before it wakes. */
static void (*g_posted_fn)(void) = NULL;
static int g_posted_queued = 0;
static gboolean ux_gtk_posted(gpointer data)
    {
    (void)data;
    __atomic_store_n(&g_posted_queued, 0, __ATOMIC_SEQ_CST);
    if (g_posted_fn)
        g_posted_fn();
    return G_SOURCE_REMOVE;
    }
void ux_gtk_set_posted_hook(void* fn)
    {
    g_posted_fn = (void (*)(void))fn;
    }
void ux_gtk_wake_posted(void)
    {
    if (__atomic_exchange_n(&g_posted_queued, 1, __ATOMIC_SEQ_CST) != 0)
        return;
    g_idle_add_full(G_PRIORITY_DEFAULT, ux_gtk_posted, NULL, NULL);
    }

/* ---- UXHTMLView: a sandboxed WebKitGTK view ------------------------------------------------------
 * WebKitGTK 6 (the GTK 4 build) is opened by name on the first HTML view and its functions found with
 * dlsym, so nothing that links the shim needs it, and a system without it gets the drawn view.  Locked
 * down besides the page's own Content-Security-Policy: page script off (enable-javascript-markup; the
 * embedder's own evaluate still runs, for the tests), an ephemeral network session, a content filter
 * that blocks every load but cid: and data:, a decide-policy handler that lets only the page through
 * (a link the user clicks goes to the app instead), and every download cancelled.  And two for WebKit
 * itself, which connects to a link's server while the policy is still being decided, whatever that then
 * decides: a script of ours, in a world of its own, takes a click before a navigation begins
 * (html_clicks), and the session's network goes to a proxy that cannot be there (html_nowhere).  No
 * page is shown without the filter: its text instead (ux_gtk_htmlview_ready, ux_gtk_htmlview_text).
 * cid: resources are asked of the app through a URI scheme handler. */
typedef void (*ux_html_res_fn)(int handle, int node, const char* url, void* reply);
typedef void (*ux_html_link_fn)(int handle, int node, const char* url);
static ux_html_res_fn gHtmlResource;
static ux_html_link_fn gHtmlLink;
void ux_gtk_htmlview_set_hooks(void* resource, void* link)
    {
    gHtmlResource = (ux_html_res_fn)resource;
    gHtmlLink = (ux_html_link_fn)link;
    }
typedef struct
    {
    GBytes* data;
    char mime[128];
    } ux_html_reply;
void ux_gtk_htmlview_reply(void* reply, const unsigned char* bytes, int n, const char* mime)
    {
    ux_html_reply* r = (ux_html_reply*)reply;
    if (!r)
        return;
    if (r->data)
        g_bytes_unref(r->data);
    r->data = g_bytes_new(bytes, (gsize)(n > 0 ? n : 0));
    snprintf(r->mime, sizeof r->mime, "%s", mime && mime[0] ? mime : "application/octet-stream");
    }
/* the WebKitGTK and JavaScriptCore entry points, found by name */
static struct
    {
    int state; /* 0 untried, 1 loaded, -1 absent */
    GType (*view_type)(void);
    void* (*session_ephemeral)(void);
    void* (*get_settings)(void*);
    void (*set_js_markup)(void*, gboolean);
    void (*set_js_windows)(void*, gboolean);
    void (*set_webgl)(void*, gboolean);
    void (*set_webaudio)(void*, gboolean);
    void (*set_local_storage)(void*, gboolean);
    void (*set_page_cache)(void*, gboolean);
    void* (*get_context)(void*);
    void (*register_scheme)(void*, const char*, void (*)(void*, gpointer), gpointer, GDestroyNotify);
    const char* (*req_uri)(void*);
    void* (*req_view)(void*);
    void (*req_finish)(void*, GInputStream*, gint64, const char*);
    void (*req_finish_error)(void*, GError*);
    void* (*nav_decision_action)(void*);
    int (*nav_action_type)(void*);
    void* (*nav_action_request)(void*);
    const char* (*uri_request_uri)(void*);
    void (*decision_use)(void*);
    void (*decision_ignore)(void*);
    void (*load_html)(void*, const char*, const char*);
    gboolean (*is_loading)(void*);
    void* (*get_ucm)(void*);
    void* (*filter_store_new)(const char*);
    void (*filter_store_save)(void*, const char*, GBytes*, GCancellable*, GAsyncReadyCallback, gpointer);
    void* (*filter_store_save_finish)(void*, GAsyncResult*, GError**);
    void (*ucm_add_filter)(void*, void*);
    void (*download_cancel)(void*);
    void (*eval)(void*, const char*, gssize, const char*, const char*, GCancellable*, GAsyncReadyCallback, gpointer);
    void* (*eval_finish)(void*, GAsyncResult*, GError**);
    char* (*jsc_to_string)(void*);
    void* (*script_new_world)(const char*, int, int, const char*, const char* const*, const char* const*);
    void (*ucm_add_script)(void*, void*);
    gboolean (*ucm_register_handler)(void*, const char*, const char*);
    void* (*proxy_new)(const char*, const char* const*);           /* optional: WebKitGTK 2.40 on */
    void (*session_set_proxy)(void*, int, void*);
    } wk;
static void* gHtmlFilter; /* WebKitUserContentFilter*, once compiled */
static void* gHtmlSession;
static void* gHtmlFilterStore;
static int gHtmlFilterPending; /* a compile was asked for and has not answered */
static int gHtmlFilterAnswered;
static int gHtmlRulesOff; /* for the tests: as if the filter never compiled (ux_gtk_htmlview_test_rules_off) */
static int html_webkit(void)
    {
    if (wk.state)
        return wk.state > 0;
    void* h = dlopen("libwebkitgtk-6.0.so.4", RTLD_NOW | RTLD_GLOBAL);
    wk.state = -1;
    if (!h)
        return 0;
#define WK(f, name) *(void**)&wk.f = dlsym(h, name); if (!wk.f) return 0;
    WK(view_type, "webkit_web_view_get_type")
    WK(session_ephemeral, "webkit_network_session_new_ephemeral")
    WK(get_settings, "webkit_web_view_get_settings")
    WK(set_js_markup, "webkit_settings_set_enable_javascript_markup")
    WK(set_js_windows, "webkit_settings_set_javascript_can_open_windows_automatically")
    WK(set_webgl, "webkit_settings_set_enable_webgl")
    WK(set_webaudio, "webkit_settings_set_enable_webaudio")
    WK(set_local_storage, "webkit_settings_set_enable_html5_local_storage")
    WK(set_page_cache, "webkit_settings_set_enable_page_cache")
    WK(get_context, "webkit_web_view_get_context")
    WK(register_scheme, "webkit_web_context_register_uri_scheme")
    WK(req_uri, "webkit_uri_scheme_request_get_uri")
    WK(req_view, "webkit_uri_scheme_request_get_web_view")
    WK(req_finish, "webkit_uri_scheme_request_finish")
    WK(req_finish_error, "webkit_uri_scheme_request_finish_error")
    WK(nav_decision_action, "webkit_navigation_policy_decision_get_navigation_action")
    WK(nav_action_type, "webkit_navigation_action_get_navigation_type")
    WK(nav_action_request, "webkit_navigation_action_get_request")
    WK(uri_request_uri, "webkit_uri_request_get_uri")
    WK(decision_use, "webkit_policy_decision_use")
    WK(decision_ignore, "webkit_policy_decision_ignore")
    WK(load_html, "webkit_web_view_load_html")
    WK(is_loading, "webkit_web_view_is_loading")
    WK(get_ucm, "webkit_web_view_get_user_content_manager")
    WK(filter_store_new, "webkit_user_content_filter_store_new")
    WK(filter_store_save, "webkit_user_content_filter_store_save")
    WK(filter_store_save_finish, "webkit_user_content_filter_store_save_finish")
    WK(ucm_add_filter, "webkit_user_content_manager_add_filter")
    WK(download_cancel, "webkit_download_cancel")
    WK(eval, "webkit_web_view_evaluate_javascript")
    WK(eval_finish, "webkit_web_view_evaluate_javascript_finish")
    WK(jsc_to_string, "jsc_value_to_string")
    WK(script_new_world, "webkit_user_script_new_for_world")
    WK(ucm_add_script, "webkit_user_content_manager_add_script")
    WK(ucm_register_handler, "webkit_user_content_manager_register_script_message_handler")
#undef WK
    *(void**)&wk.proxy_new = dlsym(h, "webkit_network_proxy_settings_new");
    *(void**)&wk.session_set_proxy = dlsym(h, "webkit_network_session_set_proxy_settings");
    wk.state = 1;
    return 1;
    }
int ux_gtk_has_webkit(void)
    {
    return html_webkit();
    }
static void html_wait(int* done, int ms)
    {
    gint64 end = g_get_monotonic_time() + (gint64)ms * 1000;
    while (!*done && g_get_monotonic_time() < end)
        g_main_context_iteration(NULL, FALSE), g_usleep(2000);
    }
static void html_filter_saved(GObject* store, GAsyncResult* res, gpointer data)
    {
    (void)data;
    gHtmlFilter = wk.filter_store_save_finish(store, res, NULL);
    gHtmlFilterPending = 0;
    gHtmlFilterAnswered = 1;
    }
/* block everything, then let cid:, data: and the page itself through: one rule per scheme, since
 * WebKit's rule language has no disjunction.  The filter, or NULL: then no page is shown and none is
 * printed, for a page can connect without it (<link rel=preconnect>, which no policy in the page
 * stops).  Asked for again with every page; a compile that failed is tried again. */
static void* html_filter(void)
    {
    static int most = 5000;
    if (gHtmlRulesOff)
        return NULL;
    if (gHtmlFilter)
        return gHtmlFilter;
    if (gHtmlFilterPending)
        {
        html_wait(&gHtmlFilterAnswered, most);
        return gHtmlFilter;
        }
    static const char json[] =
        "[{\"trigger\":{\"url-filter\":\".*\"},\"action\":{\"type\":\"block\"}},"
        "{\"trigger\":{\"url-filter\":\"^cid:\"},\"action\":{\"type\":\"ignore-previous-rules\"}},"
        "{\"trigger\":{\"url-filter\":\"^data:\"},\"action\":{\"type\":\"ignore-previous-rules\"}},"
        "{\"trigger\":{\"url-filter\":\"^about:\"},\"action\":{\"type\":\"ignore-previous-rules\"}}]";
    if (!gHtmlFilterStore)
        {
        char* dir = g_build_filename(g_get_user_cache_dir(), "uxkit", "html-filter", NULL);
        gHtmlFilterStore = wk.filter_store_new(dir);
        g_free(dir);
        }
    GBytes* src = g_bytes_new_static(json, sizeof json - 1);
    gHtmlFilterPending = 1;
    gHtmlFilterAnswered = 0;
    wk.filter_store_save(gHtmlFilterStore, "ux-html-sandbox", src, NULL, html_filter_saved, NULL);
    g_bytes_unref(src);
    html_wait(&gHtmlFilterAnswered, most);
    if (!gHtmlFilter)
        most = 500; /* the wait was had: the pages after this one don't stand still as long */
    return gHtmlFilter;
    }
static void html_scheme(void* req, gpointer data)
    {
    (void)data;
    GtkWidget* v = (GtkWidget*)wk.req_view(req);
    const char* uri = wk.req_uri(req);
    ux_html_reply r;
    memset(&r, 0, sizeof r);
    if (v && uri && gHtmlResource)
        gHtmlResource(hOf(v), nOf(v), uri, &r);
    if (!r.data)
        {
        GError* e = g_error_new_literal(G_IO_ERROR, G_IO_ERROR_NOT_FOUND, "no such part");
        wk.req_finish_error(req, e);
        g_error_free(e);
        return;
        }
    gsize n = 0;
    gconstpointer p = g_bytes_get_data(r.data, &n);
    GInputStream* s = g_memory_input_stream_new_from_data(g_memdup2(p, n), (gssize)n, g_free);
    wk.req_finish(req, s, (gint64)n, r.mime);
    g_object_unref(s);
    g_bytes_unref(r.data);
    }
enum { UX_WK_DECIDE_NAVIGATION = 0, UX_WK_DECIDE_NEW_WINDOW = 1, UX_WK_DECIDE_RESPONSE = 2 };
enum { UX_WK_NAV_LINK_CLICKED = 0 };
static gboolean html_decide(GtkWidget* v, void* decision, int type, gpointer data)
    {
    (void)data;
    if (type == UX_WK_DECIDE_RESPONSE)
        {
        wk.decision_use(decision);
        return TRUE;
        }
    void* action = wk.nav_decision_action(decision);
    const char* uri = action ? wk.uri_request_uri(wk.nav_action_request(action)) : NULL;
    int link = action && wk.nav_action_type(action) == UX_WK_NAV_LINK_CLICKED;
    /* a place in the page itself (#name) scrolls */
    if (type == UX_WK_DECIDE_NAVIGATION && uri && link &&
        (strncmp(uri, "about:blank#", 12) == 0 || strncmp(uri, "about:blank%23", 14) == 0))
        {
        wk.decision_use(decision);
        return TRUE;
        }
    if (link)
        {
        wk.decision_ignore(decision);
        if (gHtmlLink && uri)
            gHtmlLink(hOf(v), nOf(v), uri);
        return TRUE;
        }
    /* only the page the toolkit loaded */
    if (type == UX_WK_DECIDE_NAVIGATION && uri && strncmp(uri, "about:", 6) == 0)
        wk.decision_use(decision);
    else
        wk.decision_ignore(decision);
    return TRUE;
    }
/* "load-changed": WEBKIT_LOAD_FINISHED (3) marks the page loaded, for the tests' waits */
static void html_load_changed(GtkWidget* v, int event, gpointer data)
    {
    (void)data;
    if (event == 3)
        g_object_set_data(G_OBJECT(v), "ux-loaded", GINT_TO_POINTER(1));
    }
static void html_download(void* session, void* download, gpointer data)
    {
    (void)session;
    (void)data;
    wk.download_cancel(download);
    }
/* A click on a link, the middle or the right button and Return go to the app, and no navigation begins; a
 * place in the page (#name) scrolls.  Of all other clicks only one that folds a <summary> does anything,
 * nor does a form that is sent or an address dropped on the page.  The script is ours, in a world of its
 * own: the page's script stays off and can't reach it.  (The same script as ux_wk_html.h's.) */
static const char html_click_js[] =
    "(function(){function f(e){var t=e.type,fold=false,p=e.composedPath();"
    "if(t!=='submit'&&t!=='dragover'&&t!=='drop')for(var i=0;i<p.length;i++){var n=p[i];if(!n.getAttribute)continue;"
    "if(n.localName==='summary')fold=t==='click';"
    "var m=n.namespaceURI==='http://www.w3.org/1998/Math/MathML';if(!m&&n.localName!=='a'&&n.localName!=='area')continue;"
    "var v=m?n.getAttribute('href'):n.href;if(v&&typeof v!=='string')v=v.animVal;if(!v)continue;"
    "if(/^(about:blank)?(#|%23)/.test(v)){if(t!=='click')e.preventDefault();return;}"
    "e.preventDefault();e.stopImmediatePropagation();"
    "webkit.messageHandlers.uxLink.postMessage(String(v).slice(0,65536));return;}"
    "if(t!=='contextmenu'&&!fold)e.preventDefault();}"
    "['click','auxclick','contextmenu','submit','dragover','drop'].forEach(function(t){addEventListener(t,f,true);});})()";
static void html_link_message(void* ucm, void* value, gpointer view)
    {
    (void)ucm;
    char* u = wk.jsc_to_string(value);
    /* whole, or not at all: a cut address is another address (the script cuts one far beyond any that opens) */
    if (u && u[0] && strlen(u) <= 65536 && gHtmlLink)
        gHtmlLink(hOf((GtkWidget*)view), nOf((GtkWidget*)view), u);
    g_free(u);
    }
static void html_clicks(GtkWidget* v)
    {
    void* ucm = wk.get_ucm(v);
    if (!wk.ucm_register_handler(ucm, "uxLink", "ux-html"))
        return;
    g_signal_connect(ucm, "script-message-received::uxLink", G_CALLBACK(html_link_message), v);
    /* WEBKIT_USER_CONTENT_INJECT_ALL_FRAMES 0, WEBKIT_USER_SCRIPT_INJECT_AT_DOCUMENT_START 0 */
    void* script = wk.script_new_world(html_click_js, 0, 0, "ux-html", NULL, NULL);
    wk.ucm_add_script(ucm, script);
    }
/* Every connection of the session goes to a proxy on this machine at port 0, where nothing can listen.
 * Where WebKitGTK has no proxy settings (before 2.40) the click script and the filter are what is left.
 * A test sets a port of its own (ux_gtk_htmlview_test_proxy, before the first view) and hears what comes. */
static char gHtmlNowhere[64] = "http://localhost:0";
void ux_gtk_htmlview_test_proxy(const char* port)
    {
    snprintf(gHtmlNowhere, sizeof gHtmlNowhere, "http://localhost:%s", port && port[0] ? port : "0");
    }
static void html_nowhere(void* session)
    {
    if (!wk.proxy_new || !wk.session_set_proxy)
        return;
    void* ps = wk.proxy_new(gHtmlNowhere, NULL);
    if (ps)
        wk.session_set_proxy(session, 2 /* WEBKIT_NETWORK_PROXY_MODE_CUSTOM */, ps);
    }
/* The sandboxed WebKitGTK view itself (the HTML view's, and a print job's): page script off, the content
 * filter, the policy guard, the click script, cid: through the scheme handler, an ephemeral session whose
 * network goes nowhere. */
static GtkWidget* html_sandboxed(void)
    {
    if (!html_webkit())
        return NULL;
    static int schemed;
    void* filter = html_filter();
    if (!gHtmlSession)
        {
        gHtmlSession = wk.session_ephemeral();
        html_nowhere(gHtmlSession);
        g_signal_connect(gHtmlSession, "download-started", G_CALLBACK(html_download), NULL);
        }
    GtkWidget* v = GTK_WIDGET(g_object_new(wk.view_type(), "network-session", gHtmlSession, NULL));
    void* st = wk.get_settings(v);
    wk.set_js_markup(st, FALSE);
    wk.set_js_windows(st, FALSE);
    wk.set_webgl(st, FALSE);
    wk.set_webaudio(st, FALSE);
    wk.set_local_storage(st, FALSE);
    wk.set_page_cache(st, FALSE);
    if (!schemed)
        {
        wk.register_scheme(wk.get_context(v), "cid", html_scheme, NULL, NULL);
        schemed = 1;
        }
    if (filter)
        {
        wk.ucm_add_filter(wk.get_ucm(v), filter);
        g_object_set_data(G_OBJECT(v), "ux-ruled", GINT_TO_POINTER(1));
        }
    html_clicks(v);
    g_signal_connect(v, "decide-policy", G_CALLBACK(html_decide), NULL);
    g_signal_connect(v, "load-changed", G_CALLBACK(html_load_changed), NULL);
    return v;
    }
void ux_gtk_make_htmlview(int handle, int node, int x, int y, int w, int h)
    {
    if (handle < 0 || handle >= UXGTK_MAXW || node < 0 || node >= UXGTK_MAXN || !gFix[handle])
        return;
    GtkWidget* v = html_sandboxed();
    if (!v)
        return;
    park(handle, node, v, x, y, w, h);
    }

/* ── printing (UXPrint) ─────────────────────────────────────────────────────────────────────────────
 * HTML in a sandboxed view of its own (cid: through the resource hook as handle 0, node = the job),
 * in a window never shown, printed with WebKit's print operation: its dialog, or with a PDF path the
 * print-to-file printer writing there, waited for.  The done hook hears 1 printed, 0 cancelled, -1
 * failed.  A drawn view prints as its picture through GtkPrintOperation. */
typedef void (*ux_print_done_fn)(int job, int result);
static ux_print_done_fn gPrintDone;
void ux_gtk_print_set_hook(void* done)
    {
    gPrintDone = (ux_print_done_fn)done;
    }
static struct
    {
    int state;
    void* (*op_new)(void*);
    void (*op_settings)(void*, GtkPrintSettings*);
    void (*op_print)(void*);
    int (*op_dialog)(void*, GtkWindow*);
    } wkp;
static int print_webkit(void)
    {
    if (wkp.state)
        return wkp.state > 0;
    wkp.state = -1;
    if (!html_webkit())
        return 0;
    void* h = dlopen("libwebkitgtk-6.0.so.4", RTLD_NOW | RTLD_GLOBAL);
    if (!h)
        return 0;
    *(void**)&wkp.op_new = dlsym(h, "webkit_print_operation_new");
    *(void**)&wkp.op_settings = dlsym(h, "webkit_print_operation_set_print_settings");
    *(void**)&wkp.op_print = dlsym(h, "webkit_print_operation_print");
    *(void**)&wkp.op_dialog = dlsym(h, "webkit_print_operation_run_dialog");
    if (!wkp.op_new || !wkp.op_settings || !wkp.op_print || !wkp.op_dialog)
        return 0;
    wkp.state = 1;
    return 1;
    }
typedef struct
    {
    int job;
    int result;   /* -2 while running */
    GtkWidget* holder;
    } ux_print_run;
static void print_finished(void* op, gpointer ud)
    {
    (void)op;
    ux_print_run* r = (ux_print_run*)ud;
    if (r->result == -2)
        r->result = 1;
    }
static void print_failed(void* op, GError* e, gpointer ud)
    {
    (void)op;
    (void)e;
    ((ux_print_run*)ud)->result = -1;
    }
static GtkPrintSettings* print_to_pdf(const char* path)
    {
    GtkPrintSettings* ps = gtk_print_settings_new();
    gtk_print_settings_set_printer(ps, "Print to File");
    gtk_print_settings_set(ps, GTK_PRINT_SETTINGS_OUTPUT_FILE_FORMAT, "pdf");
    char* uri = g_filename_to_uri(path, NULL, NULL);
    gtk_print_settings_set(ps, GTK_PRINT_SETTINGS_OUTPUT_URI, uri);
    g_free(uri);
    return ps;
    }
static void print_wait(ux_print_run* r, int seconds)
    {
    gint64 until = g_get_monotonic_time() + (gint64)seconds * 1000000;
    while (r->result == -2 && g_get_monotonic_time() < until)
        g_main_context_iteration(NULL, FALSE), g_usleep(2000);
    }
static GtkWindow* print_parent(void)
    {
    for (int h = 1; h < UXGTK_MAXW; h++)
        if (gWin[h] && gtk_widget_get_visible(GTK_WIDGET(gWin[h])))
            return gWin[h];
    return NULL;
    }
int ux_gtk_print_html(int job, const char* html, int nbytes, const char* title, const char* pdfPath)
    {
    if (!print_webkit() || !html_filter()) /* nothing is printed without the filter */
        return 0;
    GtkWidget* v = html_sandboxed();
    if (!v)
        return 0;
    g_object_set_data(G_OBJECT(v), "ux-handle", GINT_TO_POINTER(0));
    g_object_set_data(G_OBJECT(v), "ux-node", GINT_TO_POINTER(job));
    gtk_widget_set_size_request(v, 794, 1123);
    ux_print_run* r = g_new0(ux_print_run, 1);
    r->job = job;
    r->result = -2;
    /* a window never shown holds it: the print operation lays the page out (its cid: parts are already
     * inlined as data: by the driver, so nothing has to be asked for while it prints) */
    r->holder = gtk_window_new();
    gtk_window_set_child(GTK_WINDOW(r->holder), v);
    gtk_widget_realize(r->holder);
    char* s = g_strndup(html ? html : "", (gsize)(nbytes > 0 ? nbytes : 0));
    wk.load_html(v, s, "about:blank");
    g_free(s);
    gint64 until = g_get_monotonic_time() + 10 * 1000000;
    while (wk.is_loading(v) && g_get_monotonic_time() < until)
        g_main_context_iteration(NULL, FALSE), g_usleep(2000);
    void* op = wkp.op_new(v);
    g_signal_connect(op, "finished", G_CALLBACK(print_finished), r);
    g_signal_connect(op, "failed", G_CALLBACK(print_failed), r);
    int ok = 1;
    if (pdfPath)
        {
        GtkPrintSettings* ps = print_to_pdf(pdfPath);
        wkp.op_settings(op, ps);
        g_object_unref(ps);
        wkp.op_print(op);
        print_wait(r, 20);
        ok = r->result == 1;
        }
    else if (wkp.op_dialog(op, print_parent()) != 0) /* WEBKIT_PRINT_OPERATION_RESPONSE_CANCEL */
        r->result = 0;
    else
        print_wait(r, 600);
    if (gPrintDone)
        gPrintDone(job, r->result == -2 ? -1 : r->result);
    gtk_window_destroy(GTK_WINDOW(r->holder));
    g_object_unref(op);
    g_free(r);
    return ok;
    }
/* A picture (UXPrint.view), w x h RGBA, scaled to fit the page, through GtkPrintOperation. */
typedef struct { GdkTexture* tex; int w, h; } ux_print_pic;
static void print_pic_page(GtkPrintOperation* op, GtkPrintContext* ctx, int page, gpointer ud)
    {
    (void)op;
    (void)page;
    ux_print_pic* p = (ux_print_pic*)ud;
    cairo_t* cr = gtk_print_context_get_cairo_context(ctx);
    double pw = gtk_print_context_get_width(ctx), ph = gtk_print_context_get_height(ctx);
    double k = MIN(pw / p->w, ph / p->h);
    guchar* px = g_malloc((gsize)p->w * (gsize)p->h * 4);
    gdk_texture_download(p->tex, px, (gsize)p->w * 4);
    cairo_surface_t* s = cairo_image_surface_create_for_data(px, CAIRO_FORMAT_ARGB32, p->w, p->h, p->w * 4);
    cairo_scale(cr, k, k);
    cairo_set_source_surface(cr, s, 0, 0);
    cairo_paint(cr);
    cairo_surface_destroy(s);
    g_free(px);
    }
int ux_gtk_print_image(int job, const unsigned char* rgba, int w, int h, const char* title, const char* pdfPath)
    {
    if (!rgba || w <= 0 || h <= 0)
        return 0;
    GBytes* b = g_bytes_new(rgba, (gsize)w * (gsize)h * 4);
    ux_print_pic pic = { gdk_memory_texture_new(w, h, GDK_MEMORY_R8G8B8A8, b, (gsize)w * 4), w, h };
    g_bytes_unref(b);
    GtkPrintOperation* op = gtk_print_operation_new();
    gtk_print_operation_set_n_pages(op, 1);
    gtk_print_operation_set_job_name(op, title ? title : "");
    g_signal_connect(op, "draw-page", G_CALLBACK(print_pic_page), &pic);
    GtkPrintOperationResult res;
    if (pdfPath)
        {
        gtk_print_operation_set_export_filename(op, pdfPath);
        res = gtk_print_operation_run(op, GTK_PRINT_OPERATION_ACTION_EXPORT, NULL, NULL);
        }
    else
        res = gtk_print_operation_run(op, GTK_PRINT_OPERATION_ACTION_PRINT_DIALOG, print_parent(), NULL);
    int r = res == GTK_PRINT_OPERATION_RESULT_APPLY ? 1 : res == GTK_PRINT_OPERATION_RESULT_CANCEL ? 0 : -1;
    if (gPrintDone)
        gPrintDone(job, r);
    g_object_unref(op);
    g_object_unref(pic.tex);
    return pdfPath ? r == 1 : 1;
    }
/* Whether the view may show a page: it has the filter, or gets it now.  Without it: ux_gtk_htmlview_text. */
int ux_gtk_htmlview_ready(int handle, int node)
    {
    if (handle < 0 || handle >= UXGTK_MAXW || node < 0 || node >= UXGTK_MAXN || !gCtl[handle][node] || wk.state <= 0 || gHtmlRulesOff)
        return 0;
    GtkWidget* v = gCtl[handle][node];
    if (!g_object_get_data(G_OBJECT(v), "ux-ruled") && html_filter())
        {
        wk.ucm_add_filter(wk.get_ucm(v), gHtmlFilter);
        g_object_set_data(G_OBJECT(v), "ux-ruled", GINT_TO_POINTER(1));
        }
    return g_object_get_data(G_OBJECT(v), "ux-ruled") != NULL;
    }
/* For the tests: 1 makes every view behave as if the filter had not compiled, 0 undoes it. */
void ux_gtk_htmlview_test_rules_off(int off)
    {
    gHtmlRulesOff = off != 0;
    }
/* Text, shown as it is: nothing in it is markup. */
void ux_gtk_htmlview_text(int handle, int node, const char* text, int nbytes)
    {
    if (handle < 0 || handle >= UXGTK_MAXW || node < 0 || node >= UXGTK_MAXN || !gCtl[handle][node] || wk.state <= 0)
        return;
    GString* s = g_string_new("<meta name=color-scheme content=\"light dark\"><pre style=\"white-space:pre-wrap;font:14px system-ui,sans-serif\">");
    for (int i = 0; text && i < nbytes; i++)
        {
        if (text[i] == '&')
            g_string_append(s, "&amp;");
        else if (text[i] == '<')
            g_string_append(s, "&lt;");
        else
            g_string_append_c(s, text[i]);
        }
    g_string_append(s, "</pre>");
    g_object_set_data(G_OBJECT(gCtl[handle][node]), "ux-loaded", GINT_TO_POINTER(0));
    wk.load_html(gCtl[handle][node], s->str, "about:blank");
    g_string_free(s, TRUE);
    }
void ux_gtk_htmlview_load(int handle, int node, const char* html, int nbytes)
    {
    if (handle < 0 || handle >= UXGTK_MAXW || node < 0 || node >= UXGTK_MAXN || !gCtl[handle][node] || wk.state <= 0)
        return;
    if (!ux_gtk_htmlview_ready(handle, node))
        {
        ux_gtk_htmlview_text(handle, node, html, nbytes); /* the page's source, if the driver asks for the page all the same */
        return;
        }
    char* s = g_strndup(html ? html : "", (gsize)(nbytes > 0 ? nbytes : 0));
    g_object_set_data(G_OBJECT(gCtl[handle][node]), "ux-loaded", GINT_TO_POINTER(0));
    wk.load_html(gCtl[handle][node], s, "about:blank");
    g_free(s);
    }
/* For the tests: whether the content filter compiled; wait for the page, then evaluate expr through
 * the embedder (page script is off; this is the API's evaluate, which the page cannot reach) and copy
 * the result as text into out.  1, or 0 on a timeout or an error. */
int ux_gtk_htmlview_has_rules(void)
    {
    return gHtmlFilter != NULL;
    }
typedef struct
    {
    int done;
    char* out;
    int cap;
    } html_eval_wait;
static void html_evaluated(GObject* v, GAsyncResult* res, gpointer data)
    {
    html_eval_wait* w = (html_eval_wait*)data;
    GError* e = NULL;
    void* val = wk.eval_finish(v, res, &e);
    if (val)
        {
        char* s = wk.jsc_to_string(val);
        snprintf(w->out, (size_t)w->cap, "%s", s ? s : "");
        g_free(s);
        g_object_unref(val);
        w->done = 1;
        }
    else
        {
        if (e)
            g_error_free(e);
        w->done = -1;
        }
    }
int ux_gtk_htmlview_eval(int handle, int node, const char* expr, char* out, int cap)
    {
    if (cap > 0)
        out[0] = 0;
    if (handle < 0 || handle >= UXGTK_MAXW || node < 0 || node >= UXGTK_MAXN || !gCtl[handle][node] || wk.state <= 0)
        return 0;
    void* v = gCtl[handle][node];
    // the page first (up to 10 s), then the script its own 10 s: a slow load must not leave the
    // evaluation no time at all
    gint64 end = g_get_monotonic_time() + 10 * G_USEC_PER_SEC;
    while ((wk.is_loading(v) || !g_object_get_data(G_OBJECT(v), "ux-loaded")) && g_get_monotonic_time() < end)
        g_main_context_iteration(NULL, FALSE), g_usleep(2000);
    html_eval_wait w = { 0, out, cap };
    wk.eval(v, expr, -1, NULL, NULL, NULL, html_evaluated, &w);
    end = g_get_monotonic_time() + 10 * G_USEC_PER_SEC;
    while (!w.done && g_get_monotonic_time() < end)
        g_main_context_iteration(NULL, FALSE), g_usleep(2000);
    return w.done == 1;
    }
/* For the tests: activate a link the way a click does (dispatched through the embedder, which WebKit
 * treats as a link click), then let the result arrive. */
int ux_gtk_htmlview_click_link(int handle, int node, const char* selector)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    char js[512], out[16];
    snprintf(js, sizeof js, "(function(){var a=document.querySelector('%s');if(!a)return '0';a.click();return '1';})()",
             selector && selector[0] ? selector : "a");
    if (!ux_gtk_htmlview_eval(handle, node, js, out, sizeof out) || out[0] != '1')
        return 0;
    gint64 end = g_get_monotonic_time() + G_USEC_PER_SEC;
    while (g_get_monotonic_time() < end)
        g_main_context_iteration(NULL, FALSE), g_usleep(5000);
    return 1;
    }

/* Tests: a source-list row as "sidebar group selectable title|badge|image", read from the widgets
 * bound to that row's item (the view laid out first); selectable is the row widget's own flag. */
int ux_gtk_test_sourcelist_row(int handle, int node, int row, char* out, int cap)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    if (cap > 0)
        out[0] = 0;
    GtkColumnView* cv = tbl_view(handle, node);
    if (!cv)
        return 0;
    GListModel* m = G_LIST_MODEL(gtk_column_view_get_model(cv));
    GtkTreeListRow* r = g_list_model_get_item(m, (guint)row);
    if (!r)
        return 0;
    GObject* o = gtk_tree_list_row_get_item(r);
    void* item = o ? g_object_get_data(o, "ux-item") : NULL;
    if (o)
        g_object_unref(o);
    g_object_unref(r);
    GtkWidget* found = NULL;
    GPtrArray* stack = g_ptr_array_new();
    g_ptr_array_add(stack, cv);
    while (stack->len && !found)
        {
        GtkWidget* w = g_ptr_array_remove_index(stack, stack->len - 1);
        if (GTK_IS_TREE_EXPANDER(w) && g_object_get_data(G_OBJECT(w), "ux-olitem") == item)
            found = w;
        for (GtkWidget* c = gtk_widget_get_first_child(w); c; c = gtk_widget_get_next_sibling(c))
            g_ptr_array_add(stack, c);
        }
    g_ptr_array_free(stack, TRUE);
    if (!found)
        return 0;
    /* GtkColumnViewRow objects are not reachable by position, so the row factory leaves a mark on
       the view when it binds a heading's row unselectable */
    void* peer = g_object_get_data(G_OBJECT(cv), "ux-peer");
    int group = gOlIsSL && gOlIsSL(peer) && gOlGroup && item && gOlGroup(peer, item);
    int selectable = !(group && g_object_get_data(G_OBJECT(cv), "ux-sl-group-unselectable"));
    GtkWidget* l = g_object_get_data(G_OBJECT(found), "ux-label");
    GtkWidget* b = g_object_get_data(G_OBJECT(found), "ux-badge");
    GtkWidget* i = g_object_get_data(G_OBJECT(found), "ux-icon");
    snprintf(out, (size_t)cap, "%s %d %d %s|%s|%d", gtk_widget_has_css_class(GTK_WIDGET(cv), "navigation-sidebar") ? "sidebar" : "plain",
             gtk_widget_has_css_class(l, "heading") ? 1 : 0, selectable, gtk_label_get_text(GTK_LABEL(l)),
             gtk_widget_get_visible(b) ? gtk_label_get_text(GTK_LABEL(b)) : "",
             (gtk_widget_get_visible(i) && gtk_image_get_storage_type(GTK_IMAGE(i)) == GTK_IMAGE_ICON_NAME) ? 1 : 0);
    return 1;
    }

/* Tests: what a bound cell shows ("draw" when it draws itself, else its label), the height asked for
 * its row, and the colour at (x, y) of a self-drawn cell drawn into an image of its own (w x h). */
static GtkWidget* tbl_bound_cell(GtkColumnView* cv, int row, int col)
    {
    GPtrArray* stack = g_ptr_array_new();
    GtkWidget* found = NULL;
    g_ptr_array_add(stack, cv);
    while (stack->len && !found)
        {
        GtkWidget* w = g_ptr_array_remove_index(stack, stack->len - 1);
        if (g_object_get_data(G_OBJECT(w), "ux-area") && GPOINTER_TO_INT(g_object_get_data(G_OBJECT(w), "ux-row")) == row &&
            GPOINTER_TO_INT(g_object_get_data(G_OBJECT(w), "ux-col")) == col)
            found = w;
        for (GtkWidget* c = gtk_widget_get_first_child(w); c; c = gtk_widget_get_next_sibling(c))
            g_ptr_array_add(stack, c);
        }
    g_ptr_array_free(stack, TRUE);
    return found;
    }
int ux_gtk_test_table_cell(int handle, int node, int row, int col, char* out, int cap)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    if (cap > 0)
        out[0] = 0;
    GtkColumnView* cv = tbl_view(handle, node);
    GtkWidget* box = cv ? tbl_bound_cell(cv, row, col) : NULL;
    if (!box)
        return 0;
    GtkWidget* area = g_object_get_data(G_OBJECT(box), "ux-area");
    GtkWidget* l = g_object_get_data(G_OBJECT(box), "ux-label");
    snprintf(out, (size_t)cap, "%s", gtk_widget_get_visible(area) ? "draw" : gtk_label_get_text(GTK_LABEL(l)));
    return 1;
    }
int ux_gtk_test_table_row_height(int handle, int node, int row)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    GtkColumnView* cv = tbl_view(handle, node);
    GtkWidget* box = cv ? tbl_bound_cell(cv, row, 0) : NULL;
    int w = 0, h = 0;
    if (box)
        gtk_widget_get_size_request(box, &w, &h);
    return h;
    }
int ux_gtk_test_table_cell_pixel(int handle, int node, int row, int col, int w, int h, int x, int y)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    GtkColumnView* cv = tbl_view(handle, node);
    void* peer = cv ? g_object_get_data(G_OBJECT(cv), "ux-peer") : NULL;
    if (!peer || !gTblDrawCell)
        return -1;
    cairo_surface_t* sf = cairo_image_surface_create(CAIRO_FORMAT_RGB24, w, h);
    cairo_t* cr = cairo_create(sf);
    cairo_set_source_rgb(cr, 0, 0, 0);
    cairo_paint(cr);
    cairo_t* was = gCr;
    gCr = cr;
    gTblDrawCell(peer, row, col, w, h);
    gCr = was;
    cairo_destroy(cr);
    cairo_surface_flush(sf);
    unsigned char* d = cairo_image_surface_get_data(sf);
    int stride = cairo_image_surface_get_stride(sf);
    unsigned int px = *(unsigned int*)(d + y * stride + x * 4);
    cairo_surface_destroy(sf);
    return (int)(px & 0xFFFFFF);
    }

/* Tests: a secondary click on a bound row, at (5, 5) in its first cell. */
/* For tests: a secondary click on row `row` of the outline at node (its first cell bound to that row). */
int ux_gtk_test_outline_rclick(int handle, int node, int row)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    GtkColumnView* cv = tbl_view(handle, node);
    if (!cv)
        return 0;
    GPtrArray* stack = g_ptr_array_new();
    GtkWidget* found = NULL;
    g_ptr_array_add(stack, cv);
    while (stack->len && !found)
        {
        GtkWidget* w = g_ptr_array_remove_index(stack, stack->len - 1);
        if (g_object_get_data(G_OBJECT(w), "ux-cv") && g_object_get_data(G_OBJECT(w), "ux-olitem") &&
            GPOINTER_TO_INT(g_object_get_data(G_OBJECT(w), "ux-row")) == row)
            found = w;
        for (GtkWidget* c = gtk_widget_get_first_child(w); c; c = gtk_widget_get_next_sibling(c))
            g_ptr_array_add(stack, c);
        }
    g_ptr_array_free(stack, TRUE);
    if (found)
        tbl_rclick_at(found, 5, 5);
    return found ? 1 : 0;
    }
void ux_gtk_test_table_rclick(int handle, int node, int row)
    {
    if (!UX_NODE_OK(handle, node)) return;
    GtkColumnView* cv = tbl_view(handle, node);
    GtkWidget* box = cv ? tbl_bound_cell(cv, row, 0) : NULL;
    if (box)
        tbl_rclick_at(box, 5, 5);
    }

/* Sign-in through the system browser: the default handler for the URL (the desktop's browser). */
int ux_gtk_open_url(const char* url)
    {
    GError* err = NULL;
    gboolean ok = g_app_info_launch_default_for_uri(url, NULL, &err);
    if (err)
        g_error_free(err);
    return ok ? 1 : 0;
    }

/* UXWorkspace.openFile: the desktop's default app for the file's type; 0 when there is none. */
int ux_gtk_open_file(const char* path)
    {
    if (!path)
        return 0;
    GError* err = NULL;
    gchar* uri = g_filename_to_uri(path, NULL, &err);
    if (!uri)
        {
        if (err)
            g_error_free(err);
        return 0;
        }
    gboolean ok = g_app_info_launch_default_for_uri(uri, NULL, &err);
    if (err)
        g_error_free(err);
    g_free(uri);
    return ok ? 1 : 0;
    }

/* ── reusing a window's slot ──────────────────────────────────────────────────────────────────────
 * Everything kept per window handle, cleared when the window closes and again when its slot is handed
 * to a new window, so a reused handle starts as a fresh one.  The widgets and controllers went with
 * the window; what the shim allocated itself is freed here.  (Defined last: some of these tables are
 * declared further down the file than the window calls.) */
static void gtk_reset_slot(int handle)
    {
    if (handle <= 0 || handle >= UXGTK_MAXW)
        return;
    gContentUd[handle] = NULL;
    gDrawnFocus[handle] = 0;
    gShieldW[handle] = NULL;
    gKeyCtl[handle] = NULL;
    gMenuOpenKeys[handle] = NULL;
    gMenuBar[handle] = NULL;
    gMenuBarH[handle] = 0;
    gWinFS[handle] = 0;
    gWinState[handle] = 0;
    gWinCover[handle] = 0;
    gWinCoverDisplay[handle] = -1;
    for (int k = 0; k < gTipN[handle]; k++)
        free(gTips[handle][k].t);
    free(gTips[handle]);
    gTips[handle] = NULL;
    gTipN[handle] = gTipCap[handle] = 0;
    if (gAccW[handle])
        g_ptr_array_set_size(gAccW[handle], 0); /* its widgets were children of the window */
    if (gSnapP[handle])
        g_object_unref(gSnapP[handle]); /* it watched the old window */
    gSnapP[handle] = NULL;
    gLineW[handle] = NULL;
    memset(gLine[handle], 0, sizeof gLine[handle]);
    ux_gtk_gl_forget(handle);
    for (int n = 0; n < UXGTK_MAXN; n++)
        {
        gCtl[handle][n] = NULL;
        gScroll[handle][n] = (GtkScrollRec){0};
        gInDoc[handle][n] = 0;
        gLabelStyleSet[handle][n] = 0;
        gTipCtl[handle][n] = 0;
        gTv[handle][n] = NULL;
        memset(gTvTyping[handle][n], 0, sizeof gTvTyping[handle][n]);
        gTvLastSel[handle][n][0] = gTvLastSel[handle][n][1] = 0;
        gTvSwEdge[handle][n] = 0;
        gTvForcedW[handle][n] = 0;
        gTvToolkitUndo[handle][n] = 0;
        g_free(gTvCss[handle][n]);
        gTvCss[handle][n] = NULL;
        gSens[handle][n] = 0;
        }
    }

/* A widget's descendants, and itself, forget the toolkit view they were given ("ux-peer"): a table's
 * column view and its cells' drawing areas hold it raw, and GTK may unbind cells as the widget goes. */
static void gtk_forget_peer(GtkWidget* w)
    {
    if (!w)
        return;
    if (g_object_get_data(G_OBJECT(w), "ux-peer"))
        g_object_set_data(G_OBJECT(w), "ux-peer", NULL);
    for (GtkWidget* c = gtk_widget_get_first_child(w); c; c = gtk_widget_get_next_sibling(c))
        gtk_forget_peer(c);
    }
/* A node's view was taken out of its window for good (UXViewTree.unbind, through the driver's
 * structNodeGone): its native control leaves its window, and every table here that names the node
 * forgets it, so nothing reaches the toolkit's view through its old address. */
void ux_gtk_node_gone(int handle, int n)
    {
    if (handle <= 0 || handle >= UXGTK_MAXW || n < 0 || n >= UXGTK_MAXN)
        return;
    GtkWidget* c = gCtl[handle][n];
    gScroll[handle][n].sv = NULL;
    if (c)
        {
        gtk_forget_peer(c);
        GtkWidget* parent = gtk_widget_get_parent(c);
        if (parent && GTK_IS_FIXED(parent))
            gtk_fixed_remove(GTK_FIXED(parent), c);
        else if (parent)
            gtk_widget_unparent(c);
        }
    gCtl[handle][n] = NULL;
    gScroll[handle][n] = (GtkScrollRec){0};
    gInDoc[handle][n] = 0;
    gLabelStyleSet[handle][n] = 0;
    gTipCtl[handle][n] = 0;
    gHiddenAsk[handle][n] = 0;
    gClipAway[handle][n] = 0;
    gTv[handle][n] = NULL;
    memset(gTvTyping[handle][n], 0, sizeof gTvTyping[handle][n]);
    gTvLastSel[handle][n][0] = gTvLastSel[handle][n][1] = 0;
    gTvSwEdge[handle][n] = 0;
    gTvForcedW[handle][n] = 0;
    gTvToolkitUndo[handle][n] = 0;
    gTvPressChar[handle][n] = 0;
    g_free(gTvCss[handle][n]);
    gTvCss[handle][n] = NULL;
    gSens[handle][n] = 0;
    }

/* The X11 host helper (UXScreenSaverHost's xscreensaver hack, libUXX11.c): the raw Xlib side is its
 * own file, built with this one so every link of the GTK library carries it (it loads libX11 with
 * dlopen at the first call and does nothing where there is no X11). */
#include "libUXX11.c"
