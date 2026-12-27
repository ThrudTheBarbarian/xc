/* libUXAndroid.c — the Android shim under UXAndroidDriver: the seventh
 * backend, and the production half of what spikes/android-bridge proved.
 *
 * TWO LIBS, ONE APK — the load-time architecture this whole file rests on:
 * the manifest's android.app.lib_name points HERE, so the framework's
 * NativeActivity dlopens this shim and calls OUR onCreate.  We stash the
 * activity and VM (which the compiler's glue receives and discards), load
 * the bridge dex through the app's class loader (finding #2 of the spike:
 * FindClass from a native frame sees only the system loader), promote
 * ourselves to the global symbol group, dlopen the pure-xcc app lib
 * (libxtapp.so, `xcc -A android --emit-apk`'s payload — its undefined
 * ux_and_* imports bind against us right here), and then DELEGATE to that
 * lib's own exported ANativeActivity_onCreate: the compiler's glue runs
 * exactly as shipped — stdout piped to logcat tag `xcapp`, xt_main spawned
 * on a detached thread.  Nothing in the compiler changes.
 *
 * Threading: onCreate and every widget callback run on the UI thread;
 * xt_main runs on the glue's detached thread.  The driver's runLoop()
 * therefore posts the app's start onto the UI thread through the dex's
 * UXRun and parks xt_main's thread forever — so boot(), window building,
 * drawing, and firing all happen UI-side, the discipline iOS enforces
 * implicitly.  Widgets are pure JNI name-lookup over classic
 * android.widget; absolute layout is FrameLayout + setTranslationX/Y;
 * custom views are the dex's UXDrawView, whose onDraw funnels its Canvas
 * here.  The offscreen proof rig renders the content walk into a
 * Bitmap-backed Canvas and reads pixels — the renderInContext analogue.
 */
#include <jni.h>
#include <dirent.h>
#include <android/log.h>
#include <android/api-level.h>
#include <stdint.h>
#include <stdlib.h>
#include <android/native_activity.h>
#include <dlfcn.h>
#include <unistd.h>
#include <string.h>
#include <time.h>
#include <stdio.h>
#include "ux_posix_fs.h" // listDir / delete / rename / copy for the drawn file panel

#define LOG(...) __android_log_print(ANDROID_LOG_INFO, "uxkit", __VA_ARGS__)
#define UXA_MAXW 16
/* The nodes of one window's tree a native widget can be made for. */
#define UXA_MAXN 1024
/* A (window, node) pair that names a place in the tables: every entry point that takes one checks it first, so
 * a view past a window's places (a long received page makes tens of thousands) reaches no other window's. */
#define UX_NODE_OK(h, n) ((h) >= 0 && (h) < UXA_MAXW && (n) >= 0 && (n) < UXA_MAXN)
/* A native view's id, which the bridge hands back with each event: its window's handle above bit 20 (the ids
 * of the alert, the toolbar's Up and the like stay below 0x100000, where no window's are) and its node below.
 * 8 bits for the node took a press on view 256 + n for one on view n. */
#define UXA_ID(h, n) (((h) << 20) | (n))
#define UXA_ID_H(id) ((id) >> 20)
#define UXA_ID_N(id) ((id) & 0xFFFFF)
#define UXA_STEP_UP 0x10000   /* the stepper's halves: above every node, below the handle */
#define UXA_STEP_DOWN 0x20000

typedef void (*ux_entry_fn)(void);
typedef void (*ux_content_fn)(int handle, int wx, int wy, int ww, int wh, void *ud);
typedef void (*ux_fire_fn)(int handle, int node);
typedef void (*ux_value_fn)(int handle, int node, int value);

static JavaVM        *gVm;
static jobject        gActivity;          /* global ref */
static ux_entry_fn    gEntry;
static ux_fire_fn     gFire;
static ux_value_fn    gValueChanged;      /* value controls: a later slice */
static ux_fire_fn     gFieldChanged;      /* the field overlay: a later slice */
static ux_fire_fn     gFieldSubmit;       /* the same field's Return (onEditorAction) */

static jclass gBridgeCls, gRunCls, gDrawCls;          /* global refs, dex classes  */
static jclass gFieldEditCls;                       /* UXField: a field's EditText (dex) */
static jmethodID gFieldEditInit;
static jclass gBtnCls, gLabelCls, gFrameCls, gViewCls, gCanvasCls, gPaintCls,
    gBitmapCls, gPathCls, gDashCls,
    gCheckCls, gRadioCls, gCompoundCls, gSeekCls, gProgCls, gSpinCls, gEditCls, gAdapterCls, gLinearCls;
static jmethodID gRadioSetChecked;
static jmethodID gBtnInit, gBtnSetText, gLabelInit, gLabelSetText, gFrameInit,
    gAddView, gSetContentView, gSetTransX, gSetTransY, gPerformClick,
    gSetOnClick, gSetEnabled, gSetVisibility, gInvalidate, gRemoveView,
    gBridgeInit, gRunInit, gDrawInit,
    gCheckInit, gCheckSetText, gSetChecked, gIsChecked,
    gSeekInit, gSeekSetMin, gSeekSetMax, gSeekSetProgress, gSeekListen,
    gProgInit, gProgSetMax, gProgSetProgress, gProgSetIndet,
    gSpinInit, gSpinSetAdapter, gSpinSetSel, gSpinListen,
    gAdapterInit, gAdapterAdd, gAdapterClear, gAdapterCount,
    gEditInit, gEditSetText, gEditGetText, gEditWatch, gEditSetInputType,
    gCanvasDrawRect, gCanvasDrawText, gCanvasDrawPath, gCanvasInitBmp,
    gPaintInit, gPaintSetColor, gPaintSetTextSize, gPaintSetStyle,
    gPaintSetStrokeWidth, gPaintSetStrokeCap, gPaintSetStrokeJoin, gPaintSetTypeface, gPaintMeasure,
    gPaintSetPathEffect, gDashInit, gPaintMetricsInt,
    gTypefaceCreate,
    gPathInit, gPathMoveTo, gPathLineTo, gPathCubicTo, gPathClose,
    gBmpCreate, gBmpGetPixel;
static jobject gPaint;                    /* the one Paint, global ref */
static jobject gStyleFill, gStyleStroke;  /* Paint.Style values, global refs */
static jobject gCapButt, gCapRound, gCapSquare;   /* Paint.Cap values */
static jobject gJoinMiter, gJoinRound, gJoinBevel; /* Paint.Join values */
static jobject gDuffClear;                         /* PorterDuff.Mode.CLEAR */
static jclass gTypefaceCls;                        /* android.graphics.Typeface */
static jclass gMetricsIntCls;                      /* android.graphics.Paint$FontMetricsInt */
static jfieldID gMetricsAscent;                    /* ...its `ascent` field */

static JNIEnv *envNow(void) {
    JNIEnv *env = NULL;
    (*gVm)->GetEnv(gVm, (void **)&env, JNI_VERSION_1_6);
    if (!env) (*gVm)->AttachCurrentThread(gVm, &env, NULL);
    return env;
}
static int check(JNIEnv *env, const char *what) {
    if ((*env)->ExceptionCheck(env)) {
        LOG("EXC at %s", what);
        (*env)->ExceptionDescribe(env);
        (*env)->ExceptionClear(env);
        return 0;
    }
    return 1;
}

/* windows: child FrameLayouts inside one root FrameLayout (content view) */
static jobject gRoot;                     /* global ref */
static jobject gWinV[UXA_MAXW];           /* global refs, per-window FrameLayout */
int ux_and_appearance_is_dark(void);
/* A window's ground: the light palette's white, or the dark one's, as the night mode says (the same
   colours as the bridge's UXBridge.ground).  Set again when the mode changes (onConfigChanged). */
static jint and_ground(void) { return ux_and_appearance_is_dark() ? (jint)0xFF121212 : (jint)0xFFFFFFFF; }
static int apiLevel(void);
/* The status bar's icons, dark on the light palette and light on the dark one (API 30+). */
static void and_status_icons(JNIEnv *env) {
    if (apiLevel() < 30 || !gActivity) return;
    jclass aC = (*env)->GetObjectClass(env, gActivity);
    jobject w = (*env)->CallObjectMethod(env, gActivity, (*env)->GetMethodID(env, aC, "getWindow", "()Landroid/view/Window;"));
    jclass wC = (*env)->GetObjectClass(env, w);
    jobject ic = (*env)->CallObjectMethod(env, w, (*env)->GetMethodID(env, wC, "getInsetsController", "()Landroid/view/WindowInsetsController;"));
    if (ic) {
        jclass icC = (*env)->GetObjectClass(env, ic);
        (*env)->CallVoidMethod(env, ic, (*env)->GetMethodID(env, icC, "setSystemBarsAppearance", "(II)V"),
                               (jint)(ux_and_appearance_is_dark() ? 0 : 8), (jint)8); /* APPEARANCE_LIGHT_STATUS_BARS */
    }
    check(env, "status bar icons");
}
static jobject gCtl[UXA_MAXW][UXA_MAXN];        /* global refs, per-node widget */
static jobject gAccDraw[UXA_MAXW];        /* global refs, the window's draw view (its accessibility items; the camera view repaints it) */
/* Native scroll containers (UXScrollView): a ScrollView over a FrameLayout document whose draw view
 * (a UXDrawView with id UXA_ID(handle, node)) paints the scroll view's document subtree.  docX/docY
 * are the document's place in the window's content, in dp (the toolkit's coordinates, unscrolled:
 * the ScrollView owns the offset). */
typedef struct { jobject draw; void *sv; int docX, docY; } UXAndScrollRec;
static UXAndScrollRec gScroll[UXA_MAXW][UXA_MAXN];
static unsigned short gInDoc[UXA_MAXW][UXA_MAXN]; /* a control moved into scroll node n's document: n + 1 */
static void (*gScrollContent)(void *sv, int docW, int docH);
void ux_and_set_scroll_content(void *fn) { gScrollContent = (void (*)(void *, int, int))fn; }
static ux_content_fn gContent[UXA_MAXW];
static void         *gContentUd[UXA_MAXW];
static int gWinW[UXA_MAXW], gWinH[UXA_MAXW];
static int gNextH = 1, gLive = 0;
static int gScreenW, gScreenH;          /* in NEUTRAL units (px / density) */
/* Neutral units are density-independent (the other backends' point space);
 * every JNI boundary scales by the display density — view sizes and
 * translations out, pixel probes in — and the draw seam pre-scales its
 * Canvas so app-drawn art rides along.  PX() is that boundary. */
static float gDensity = 1.0f;
#define PX(v) ((int)((v) * gDensity + 0.5f))
static char *gFieldBuf[UXA_MAXW][UXA_MAXN];     /* EditText overlays sync into these */
static int   gFieldCap[UXA_MAXW][UXA_MAXN];
static int   gFieldMute;                  /* programmatic setText must not re-fire */
static jobject gSpinAdapter[UXA_MAXW][UXA_MAXN];   /* global refs, per-popup adapter */
static jclass gTableCls;                     /* UXTable (the bridge dex): the native table */
static jclass gMenuCls;                      /* UXMenuButton: the app's menus from an overflow button */
static jclass gPickerCls;                    /* UXBridge$Picker: the system document picker */
static char gPicked[1024];                   /* the picked document's path, "" if cancelled */
static int gPickDone, gPickNesting;
static jobject gMenuBtn;                     /* global ref, made with the first window */
typedef void (*menu_pick_fn)(int, int);
static menu_pick_fn gMenuPick;
static void *gTblPeer[UXA_MAXW][UXA_MAXN];         /* the peer UXTableView, by the table's id */
typedef int (*tbl_rows_fn)(void *);
typedef const char *(*tbl_cell_fn)(void *, int, int);
typedef int (*tbl_cols_fn)(void *);
typedef const char *(*tbl_title_fn)(void *, int);
typedef int (*tbl_width_fn)(void *, int);
typedef int (*tbl_multi_fn)(void *);
typedef void (*tbl_selset_fn)(void *, int *, int);
typedef int (*tbl_rowint_fn)(void *, int);
typedef void (*tbl_toggle_fn)(void *, int);
static tbl_rowint_fn gTblLevel, gTblDisclosure;
/* the source-list look, by row: whether the outline wants it, a row's badge, heading flag and icon
 * (as an android.R.drawable name) */
typedef int (*tbl_peerint_fn)(void *);
typedef const char *(*tbl_rowstr_fn)(void *, int);
static tbl_peerint_fn gTblIsSL;
static tbl_rowstr_fn gTblBadge, gTblIcon;
static tbl_rowint_fn gTblGroup;
static tbl_toggle_fn gTblToggle;
static tbl_rows_fn gTblRows;
static tbl_cell_fn gTblCell;
static tbl_cols_fn gTblCols;
static tbl_title_fn gTblTitle;
static tbl_width_fn gTblWidth;
static tbl_multi_fn gTblMulti;
static tbl_selset_fn gTblSelSet;

void ux_and_set_entry(void *fn)         { gEntry = (ux_entry_fn)fn; }
void ux_and_set_control_fire(void *fn)  { gFire = (ux_fire_fn)fn; }
void ux_and_set_value_changed(void *fn) { gValueChanged = (ux_value_fn)fn; }
void ux_and_set_field_hooks(void *fn)   { gFieldChanged = (ux_fire_fn)fn; }
void ux_and_set_field_submit_hooks(void *fn) { gFieldSubmit = (ux_fire_fn)fn; }

/* ── the natives the dex classes funnel into ────────────────────────────── */
static void alertFinish(JNIEnv *env, int neutralIdx);   /* the modal alert, below */
static void alertAuto(JNIEnv *env, int shot);
#define UXA_ALERT_ID 0x7F7F
static int gAlertCancelIdx;
#define UXA_CHOICE_ID 0x7F7E                             /* UXChoiceSheet's dialog (below) */
static void choiceAnswer(JNIEnv *env, int chosen, int closeIt);
static void navUserBack(JNIEnv *env, int navId);       /* the navigation bar, below */
#define UXA_NAV_ID_BASE 0x7E000                          /* a toolbar's Up: base + navId */
static void n_fire(JNIEnv *env, jclass c, jint id) {
    (void)c;
    if (id == UXA_ALERT_ID) { alertFinish(env, gAlertCancelIdx); return; }   /* dialog cancelled */
    if (id == UXA_CHOICE_ID) { choiceAnswer(env, -1, 0); return; }          /* back, a tap outside */
    if (id >= UXA_NAV_ID_BASE && id < UXA_NAV_ID_BASE + 0x1000) { navUserBack(env, id - UXA_NAV_ID_BASE); return; }
    (void)env;
    if (gFire) gFire(UXA_ID_H(id), UXA_ID_N(id));
}
static void n_value(JNIEnv *env, jclass c, jint id, jint value) {
    (void)c;
    if (id == UXA_CHOICE_ID) { choiceAnswer(env, value >= 0 ? value : -1, 1); return; }   /* a row, or Cancel (-2) */
    if (id == UXA_ALERT_ID) {
        /* which: -1 positive, -2 negative, -3 neutral -> the neutral 1-based index */
        int idx = gAlertCancelIdx;
        if (value == -1) idx = 1;
        else if (value == -3) idx = 2;                       /* only exists at 3 buttons */
        else if (value == -2) idx = gAlertCancelIdx;         /* negative IS the cancel role */
        alertFinish(env, idx);
        return;
    }
    (void)env;
    if (gValueChanged) gValueChanged(UXA_ID_H(id), UXA_ID_N(id), value);
}
/* a toolbar search field: its edits and Return, by the toolbar's id and the item's tag */
typedef void (*tb_search_fn)(int handle, int node, int tag, const char *text);
typedef void (*tb_submit_fn)(int handle, int node, int tag);
static tb_search_fn gTbSearchChanged;
static tb_submit_fn gTbSearchSubmitted;
void ux_and_set_toolbar_search_hooks(void *changed, void *submitted) {
    gTbSearchChanged = (tb_search_fn)changed;
    gTbSearchSubmitted = (tb_submit_fn)submitted;
}
static void n_search_text(JNIEnv *env, jclass c, jint id, jint tag, jstring s) {
    (void)c;
    const char *u = s ? (*env)->GetStringUTFChars(env, s, NULL) : NULL;
    if (gTbSearchChanged) gTbSearchChanged(UXA_ID_H(id), UXA_ID_N(id), tag, u ? u : "");
    if (u) (*env)->ReleaseStringUTFChars(env, s, u);
}
static void n_search_submit(JNIEnv *env, jclass c, jint id, jint tag) {
    (void)env; (void)c;
    if (gTbSearchSubmitted) gTbSearchSubmitted(UXA_ID_H(id), UXA_ID_N(id), tag);
}
static void n_submit(JNIEnv *env, jclass c, jint id) {
    (void)env; (void)c;
    if (gFieldSubmit) gFieldSubmit(UXA_ID_H(id), UXA_ID_N(id));
}
/* Up, Down, Escape and Backspace at the start (the bridge's onKey), offered to the neutral field first
 * (UXTextField.setOnKey): nonzero when its owner took the key. */
typedef int (*ux_field_key_fn)(int handle, int node, int key);
static ux_field_key_fn gFieldKey;
void ux_and_set_field_key_hooks(void *fn) { gFieldKey = (ux_field_key_fn)fn; }
static jboolean n_key(JNIEnv *env, jclass c, jint id, jint key) {
    (void)env; (void)c;
    return gFieldKey && gFieldKey(UXA_ID_H(id), UXA_ID_N(id), key) ? JNI_TRUE : JNI_FALSE;
}
static ux_fire_fn gFieldEnded;   /* the same field's editing ending, however (onFocusChange) */
void ux_and_set_field_end_hooks(void *fn) { gFieldEnded = (ux_fire_fn)fn; }
static void n_ended(JNIEnv *env, jclass c, jint id) {
    (void)env; (void)c;
    if (gFieldEnded) gFieldEnded(UXA_ID_H(id), UXA_ID_N(id));
}
static ux_fire_fn gFieldBegan;   /* the same field taking the focus (onFocusChange) */
void ux_and_set_field_begin_hooks(void *fn) { gFieldBegan = (ux_fire_fn)fn; }
static void n_began(JNIEnv *env, jclass c, jint id) {
    (void)env; (void)c;
    if (gFieldBegan) gFieldBegan(UXA_ID_H(id), UXA_ID_N(id));
}
static void n_text(JNIEnv *env, jclass c, jint id, jstring s) {
    (void)c;
    int handle = UXA_ID_H(id), node = UXA_ID_N(id);
    if (gFieldMute || handle < 0 || handle >= UXA_MAXW || node < 0 || node >= UXA_MAXN) return;
    char *buf = gFieldBuf[handle][node];
    if (!buf) return;
    /* the shared field rule: the buffer is synced shim-side FIRST, then the
     * neutral field hears about it (fieldDidChange fires with the truth) */
    const char *u = (*env)->GetStringUTFChars(env, s, NULL);
    int cap = gFieldCap[handle][node];
    strncpy(buf, u, cap - 1);
    buf[cap - 1] = 0;
    (*env)->ReleaseStringUTFChars(env, s, u);
    if (gFieldChanged) gFieldChanged(handle, node);
}
void ux_and_test_click(int handle, int node);
/* the frame clock (everyTurn): a self-reposting Handler message on the UI
 * thread.  n_run re-arms it after each call; clearing the hook stops it. */
static void (*gTurnFn)(void);
static void (*gLater[16])(void);          /* tests: steps run later through the real loop */
static int gTurnMs;
static int gTurnArmed;
static void uxTurnArm(void);
static void (*gPostedFn)(void);          /* posted work (setPostedHook) */
static int gPostedQueued;
static void n_run(JNIEnv *env, jclass c, jint id) {
    (void)env; (void)c;
    if (id == 0) { if (gEntry) gEntry(); return; }         /* id 0 = the app's start */
    if (id == 0x200000) {                                  /* posted work, after a wake */
        __atomic_store_n(&gPostedQueued, 0, __ATOMIC_SEQ_CST);
        if (gPostedFn) gPostedFn();
        return;
    }
    if (id == 0x80000) {                                   /* the app's frame clock */
        if (gTurnFn) { void (*f)(void) = gTurnFn; f(); uxTurnArm(); }
        return;
    }
    if (id & 0x100000) { void (*f)(void) = gLater[id & 0xF]; if (f) f(); return; } /* a test's step */
    if (id & 0x10000) { ux_and_test_click((id >> 10) & 0xF, id & 0x3FF); return; }
    if (id & 0x40000) { alertAuto(env, id & 1); return; }  /* the alert rig's auto-cancel */
    if (id & 0x20000) {                                    /* the loop gate's watchdog */
        LOG("watchdog fired");
        fflush(NULL); usleep(200000);
        _exit(id & 0xFF);
    }
}
static jobject gDrawCanvas;               /* the Canvas of the draw in flight */
static jmethodID gCanvasScale, gCanvasSave, gCanvasRestore, gCanvasClipRect, gCanvasDrawColor;
static int gInsetsKnown;                  /* shared with queryInsets below */
static void queryInsets(JNIEnv *env);
static void applyInsets(JNIEnv *env);
/* the native table's data, from the peer UXTableView (UXTable's natives) */
static void *tblPeer(jint id) {
    int h = UXA_ID_H(id), n = UXA_ID_N(id);
    return (h > 0 && h < UXA_MAXW && n >= 0 && n < UXA_MAXN) ? gTblPeer[h][n] : NULL;
}
static jint n_tbl_rows(JNIEnv *env, jclass c, jint id) {
    (void)env; (void)c;
    void *p = tblPeer(id);
    return p && gTblRows ? gTblRows(p) : 0;
}
static jstring n_tbl_cell(JNIEnv *env, jclass c, jint id, jint r, jint col) {
    (void)c;
    void *p = tblPeer(id);
    const char *t = p && gTblCell ? gTblCell(p, r, col) : "";
    return (*env)->NewStringUTF(env, t ? t : "");
}
static jint n_tbl_cols(JNIEnv *env, jclass c, jint id) {
    (void)env; (void)c;
    void *p = tblPeer(id);
    return p && gTblCols ? gTblCols(p) : 0;
}
static jstring n_tbl_title(JNIEnv *env, jclass c, jint id, jint col) {
    (void)c;
    void *p = tblPeer(id);
    const char *t = p && gTblTitle ? gTblTitle(p, col) : "";
    return (*env)->NewStringUTF(env, t ? t : "");
}
static jint n_tbl_width(JNIEnv *env, jclass c, jint id, jint col) {
    (void)env; (void)c;
    void *p = tblPeer(id);
    return p && gTblWidth ? gTblWidth(p, col) : 80;
}
static jint n_tbl_sourcelist(JNIEnv *env, jclass c, jint id) {
    (void)env; (void)c;
    void *p = tblPeer(id);
    return p && gTblIsSL ? gTblIsSL(p) : 0;
}
static jstring n_tbl_badge(JNIEnv *env, jclass c, jint id, jint r) {
    (void)c;
    void *p = tblPeer(id);
    const char *t = p && gTblBadge ? gTblBadge(p, r) : NULL;
    return (*env)->NewStringUTF(env, t ? t : "");
}
static jint n_tbl_group(JNIEnv *env, jclass c, jint id, jint r) {
    (void)env; (void)c;
    void *p = tblPeer(id);
    return p && gTblGroup ? gTblGroup(p, r) : 0;
}
static jstring n_tbl_icon(JNIEnv *env, jclass c, jint id, jint r) {
    (void)c;
    void *p = tblPeer(id);
    const char *t = p && gTblIcon ? gTblIcon(p, r) : NULL;
    return (*env)->NewStringUTF(env, t ? t : "");
}
/* cells that draw themselves and rows of their own heights (the table's cell hooks) */
typedef int (*tbl_drawn_fn)(void *peer, int row, int col);
typedef void (*tbl_drawcell_fn)(void *peer, int row, int col, int w, int h);
static tbl_drawn_fn gTblDrawn;
static tbl_drawcell_fn gTblDrawCell;
static tbl_rowint_fn gTblRowH;
void ux_and_set_table_cell_hooks(void *drawn, void *drawcell, void *height) {
    gTblDrawn = (tbl_drawn_fn)drawn;
    gTblDrawCell = (tbl_drawcell_fn)drawcell;
    gTblRowH = (tbl_rowint_fn)height;
}
static jint n_tbl_cell_drawn(JNIEnv *env, jclass c, jint id, jint r, jint col) {
    (void)env; (void)c;
    void *p = tblPeer(id);
    return p && gTblDrawn ? gTblDrawn(p, r, col) : 0;
}
static void n_tbl_cell_draw(JNIEnv *env, jclass c, jint id, jint r, jint col, jobject canvas, jint w, jint h) {
    (void)c;
    void *p = tblPeer(id);
    if (!p || !gTblDrawCell) return;
    /* the view is density-scaled: work in neutral units, as the content walk does */
    if (gCanvasScale)
        (*env)->CallVoidMethod(env, canvas, gCanvasScale, (jfloat)gDensity, (jfloat)gDensity);
    jobject was = gDrawCanvas;
    gDrawCanvas = canvas;
    gTblDrawCell(p, r, col, (int)(w / gDensity + 0.5f), (int)(h / gDensity + 0.5f));
    gDrawCanvas = was;
}
static jobject tableAt(int handle, int node);
/* notifications (UXNotifier): the permission's answer and a notification opened, back to the toolkit */
typedef void (*notify_answer_fn)(int state);
typedef void (*notify_opened_fn)(const char *ident);
static notify_answer_fn gNotifyAnswer;
static notify_opened_fn gNotifyOpened;
void ux_and_set_notify_hooks(void *answer, void *opened) {
    gNotifyAnswer = (notify_answer_fn)answer;
    gNotifyOpened = (notify_opened_fn)opened;
}
static void n_notify_answer(JNIEnv *env, jclass c, jint state) {
    (void)env; (void)c;
    if (gNotifyAnswer) gNotifyAnswer(state);
}
typedef void (*notify_action_fn)(const char *ident, const char *action, const char *text);
static notify_action_fn gNotifyAction;
void ux_and_set_notify_action_hook(void *fn) { gNotifyAction = (notify_action_fn)fn; }
static void n_notify_action(JNIEnv *env, jclass c, jstring ident, jstring action, jstring text) {
    (void)c;
    const char *i = (*env)->GetStringUTFChars(env, ident, NULL), *a = (*env)->GetStringUTFChars(env, action, NULL),
               *t = (*env)->GetStringUTFChars(env, text, NULL);
    if (gNotifyAction && i && a) gNotifyAction(i, a, t ? t : "");
    (*env)->ReleaseStringUTFChars(env, ident, i);
    (*env)->ReleaseStringUTFChars(env, action, a);
    (*env)->ReleaseStringUTFChars(env, text, t);
}
static void n_notify_opened(JNIEnv *env, jclass c, jstring ident) {
    (void)c;
    const char *u = (*env)->GetStringUTFChars(env, ident, NULL);
    if (gNotifyOpened && u) gNotifyOpened(u);
    (*env)->ReleaseStringUTFChars(env, ident, u);
}
/* ── the network (NetworkMonitor): UXBridge.netWatch, each path through nativeNetPath ── */
typedef void (*ux_net_path_fn)(int satisfied, int expensive, int constrained, int interfaces, int first);
static ux_net_path_fn gNetPath;
void ux_and_net_set_hook(void *fn) { gNetPath = (ux_net_path_fn)fn; }
static void n_net_path(JNIEnv *env, jclass c, jint s, jint e, jint k, jint ifs, jint first) {
    (void)env; (void)c;
    if (gNetPath) gNetPath(s, e, k, ifs, first);
}
/* Watch the default network (on 1) or stop (0).  0 where it cannot (no ACCESS_NETWORK_STATE). */
int ux_and_net_watch(int on) {
    JNIEnv *env = envNow();
    jmethodID m = (*env)->GetStaticMethodID(env, gBridgeCls, "netWatch", "(Landroid/app/Activity;I)I");
    if (!check(env, "netWatch") || !m) return 0;
    jint r = (*env)->CallStaticIntMethod(env, gBridgeCls, m, gActivity, (jint)on);
    if (!check(env, "netWatch")) r = 0;
    return r;
}
/* UXWorkspace.openFile: UXBridge.openFile (a view intent, the file shared through UXFileProvider).
 * 0 when no app takes the type or the APK declares no provider. */
int ux_and_open_file(const char *path, const char *mime) {
    JNIEnv *env = envNow();
    jmethodID m = (*env)->GetStaticMethodID(env, gBridgeCls, "openFile",
                                            "(Landroid/app/Activity;Ljava/lang/String;Ljava/lang/String;)I");
    if (!check(env, "openFile") || !m || !path) return 0;
    jstring p = (*env)->NewStringUTF(env, path), t = (*env)->NewStringUTF(env, mime ? mime : "application/octet-stream");
    jint r = (*env)->CallStaticIntMethod(env, gBridgeCls, m, gActivity, p, t);
    if (!check(env, "openFile")) r = 0;
    (*env)->DeleteLocalRef(env, p);
    (*env)->DeleteLocalRef(env, t);
    return r;
}
/* ── printing (UXPrint): UXBridge.printImage / printHtml, the end through nativePrintDone ── */
typedef void (*ux_print_done_fn)(int job, int result);
static ux_print_done_fn gPrintDone;
void ux_and_print_set_hook(void *fn) { gPrintDone = (ux_print_done_fn)fn; }
static void n_print_done(JNIEnv *env, jclass c, jint job, jint result) {
    (void)env; (void)c;
    if (gPrintDone) gPrintDone(job, result);
}
/* A picture, w x h RGBA: the print dialog, or the PDF at pdfPath (non-0) with none.  0 where it cannot. */
int ux_and_print_image(int job, const unsigned char *rgba, int w, int h, const char *title, const char *pdfPath) {
    JNIEnv *env = envNow();
    jmethodID m = (*env)->GetStaticMethodID(env, gBridgeCls, "printImage",
                                            "(Landroid/app/Activity;I[BIILjava/lang/String;Ljava/lang/String;)I");
    if (!check(env, "printImage") || !m || !rgba || w <= 0 || h <= 0) return 0;
    jbyteArray px = (*env)->NewByteArray(env, w * h * 4);
    (*env)->SetByteArrayRegion(env, px, 0, w * h * 4, (const jbyte *)rgba);
    jstring t = (*env)->NewStringUTF(env, title ? title : ""), p = pdfPath ? (*env)->NewStringUTF(env, pdfPath) : NULL;
    jint r = (*env)->CallStaticIntMethod(env, gBridgeCls, m, gActivity, (jint)job, px, (jint)w, (jint)h, t, p);
    if (!check(env, "printImage")) r = 0;
    (*env)->DeleteLocalRef(env, px);
    (*env)->DeleteLocalRef(env, t);
    if (p) (*env)->DeleteLocalRef(env, p);
    return r;
}
/* A page (its cid: parts already data: addresses), the same two ways. */
int ux_and_print_html(int job, const char *html, int n, const char *title, const char *pdfPath) {
    JNIEnv *env = envNow();
    jmethodID m = (*env)->GetStaticMethodID(env, gBridgeCls, "printHtml",
                                            "(Landroid/app/Activity;I[BLjava/lang/String;Ljava/lang/String;)I");
    if (!check(env, "printHtml") || !m || !html) return 0;
    jbyteArray b = (*env)->NewByteArray(env, n > 0 ? n : 0);
    if (n > 0) (*env)->SetByteArrayRegion(env, b, 0, n, (const jbyte *)html);
    jstring t = (*env)->NewStringUTF(env, title ? title : ""), p = pdfPath ? (*env)->NewStringUTF(env, pdfPath) : NULL;
    jint r = (*env)->CallStaticIntMethod(env, gBridgeCls, m, gActivity, (jint)job, b, t, p);
    if (!check(env, "printHtml")) r = 0;
    (*env)->DeleteLocalRef(env, b);
    (*env)->DeleteLocalRef(env, t);
    if (p) (*env)->DeleteLocalRef(env, p);
    return r;
}
/* For the tests: the dark pixels on a PDF's first page, rendered small (-1: it does not open). */
int ux_and_test_pdf_ink(const char *path) {
    JNIEnv *env = envNow();
    jmethodID m = (*env)->GetStaticMethodID(env, gBridgeCls, "testPdfInk", "(Ljava/lang/String;)I");
    if (!check(env, "testPdfInk") || !m) return -1;
    jstring p = (*env)->NewStringUTF(env, path);
    jint r = (*env)->CallStaticIntMethod(env, gBridgeCls, m, p);
    if (!check(env, "testPdfInk")) r = -1;
    (*env)->DeleteLocalRef(env, p);
    return r;
}
static jint notifyCallI(const char *name, const char *sig, const char *a, const char *b, const char *c3) {
    JNIEnv *env = envNow();
    jmethodID m = (*env)->GetStaticMethodID(env, gBridgeCls, name, sig);
    if (!check(env, name) || !m) return 0;
    jstring ja = a ? (*env)->NewStringUTF(env, a) : NULL, jb = b ? (*env)->NewStringUTF(env, b) : NULL, jc = c3 ? (*env)->NewStringUTF(env, c3) : NULL;
    jint r = 0;
    if (!a) r = (*env)->CallStaticIntMethod(env, gBridgeCls, m, gActivity);
    else if (!b) r = (*env)->CallStaticIntMethod(env, gBridgeCls, m, gActivity, ja);
    else r = (*env)->CallStaticIntMethod(env, gBridgeCls, m, gActivity, ja, jb, jc);
    if (!check(env, name)) r = 0;
    if (ja) (*env)->DeleteLocalRef(env, ja);
    if (jb) (*env)->DeleteLocalRef(env, jb);
    if (jc) (*env)->DeleteLocalRef(env, jc);
    return r;
}
int ux_and_notify_permission(void) { return notifyCallI("notifyPermission", "(Landroid/app/Activity;)I", NULL, NULL, NULL); }
int ux_and_notify_request(void) { return notifyCallI("notifyRequest", "(Landroid/app/Activity;)I", NULL, NULL, NULL); }
int ux_and_notify_post(const char *ident, const char *title, const char *body) {
    return notifyCallI("notifyPost", "(Landroid/app/Activity;Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;)I", ident, title ? title : "", body ? body : "");
}
int ux_and_notify_supports_actions(void) { return notifyCallI("notifySupportsActions", "(Landroid/app/Activity;)I", NULL, NULL, NULL); }
int ux_and_notify_category(const char *ident, const char *spec) {
    JNIEnv *env = envNow();
    jmethodID m = (*env)->GetStaticMethodID(env, gBridgeCls, "notifyCategory", "(Landroid/app/Activity;Ljava/lang/String;Ljava/lang/String;)I");
    if (!check(env, "notifyCategory") || !m) return 0;
    jstring a = (*env)->NewStringUTF(env, ident ? ident : ""), b = (*env)->NewStringUTF(env, spec ? spec : "");
    jint r = (*env)->CallStaticIntMethod(env, gBridgeCls, m, gActivity, a, b);
    if (!check(env, "notifyCategory")) r = 0;
    (*env)->DeleteLocalRef(env, a);
    (*env)->DeleteLocalRef(env, b);
    return r;
}
int ux_and_notify_post_category(const char *ident, const char *title, const char *body, const char *category) {
    JNIEnv *env = envNow();
    jmethodID m = (*env)->GetStaticMethodID(env, gBridgeCls, "notifyPostCategory",
                                            "(Landroid/app/Activity;Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;)I");
    if (!check(env, "notifyPostCategory") || !m) return 0;
    jstring a = (*env)->NewStringUTF(env, ident ? ident : ""), b = (*env)->NewStringUTF(env, title ? title : ""),
            d = (*env)->NewStringUTF(env, body ? body : ""), e = (*env)->NewStringUTF(env, category ? category : "");
    jint r = (*env)->CallStaticIntMethod(env, gBridgeCls, m, gActivity, a, b, d, e);
    if (!check(env, "notifyPostCategory")) r = 0;
    (*env)->DeleteLocalRef(env, a);
    (*env)->DeleteLocalRef(env, b);
    (*env)->DeleteLocalRef(env, d);
    (*env)->DeleteLocalRef(env, e);
    return r;
}
/* tests: a showing notification's buttons ("title" or "title>label", split by ';'); pressing button k */
int ux_and_test_notify_buttons(const char *ident, char *out, int cap) {
    if (cap > 0) out[0] = 0;
    JNIEnv *env = envNow();
    jmethodID m = (*env)->GetStaticMethodID(env, gBridgeCls, "notifyButtons", "(Landroid/app/Activity;Ljava/lang/String;)Ljava/lang/String;");
    jstring j = (*env)->NewStringUTF(env, ident);
    jstring s = (jstring)(*env)->CallStaticObjectMethod(env, gBridgeCls, m, gActivity, j);
    (*env)->DeleteLocalRef(env, j);
    if (!check(env, "notifyButtons") || !s) return 0;
    const char *u = (*env)->GetStringUTFChars(env, s, NULL);
    snprintf(out, (size_t)cap, "%s", u ? u : "");
    (*env)->ReleaseStringUTFChars(env, s, u);
    return out[0] != 0;
}
int ux_and_test_notify_press(const char *ident, int k, const char *text) {
    JNIEnv *env = envNow();
    jmethodID m = (*env)->GetStaticMethodID(env, gBridgeCls, "notifyTestPress", "(Landroid/app/Activity;Ljava/lang/String;ILjava/lang/String;)I");
    jstring j = (*env)->NewStringUTF(env, ident), t = text ? (*env)->NewStringUTF(env, text) : NULL;
    jint r = (*env)->CallStaticIntMethod(env, gBridgeCls, m, gActivity, j, (jint)k, t);
    if (!check(env, "notifyTestPress")) r = 0;
    (*env)->DeleteLocalRef(env, j);
    if (t) (*env)->DeleteLocalRef(env, t);
    return r;
}
void ux_and_notify_remove(const char *ident) {
    JNIEnv *env = envNow();
    jmethodID m = (*env)->GetStaticMethodID(env, gBridgeCls, "notifyRemove", "(Landroid/app/Activity;Ljava/lang/String;)V");
    jstring j = (*env)->NewStringUTF(env, ident);
    (*env)->CallStaticVoidMethod(env, gBridgeCls, m, gActivity, j);
    check(env, "notifyRemove");
    (*env)->DeleteLocalRef(env, j);
}
/* the camera (UXCamera): Camera2 in the bridge; each frame or refusal comes back as an event */
typedef void (*camera_event_fn)(int what);
static camera_event_fn gCameraEvent;
void ux_and_set_camera_hook(void *ev) { gCameraEvent = (camera_event_fn)ev; }
static void n_camera_event(JNIEnv *env, jclass c, jint what) {
    (void)env; (void)c;
    if (gCameraEvent) gCameraEvent(what);
}
int ux_and_camera_open(int facing) {
    JNIEnv *env = envNow();
    jmethodID m = (*env)->GetStaticMethodID(env, gBridgeCls, "cameraOpen", "(Landroid/app/Activity;I)I");
    if (!check(env, "cameraOpen") || !m) return 0;
    jint r = (*env)->CallStaticIntMethod(env, gBridgeCls, m, gActivity, (jint)facing);
    return check(env, "cameraOpen") ? r : 0;
}
/* The newest frame as RGBA into buf (at most cap bytes), its size; its byte count, 0 for none new. */
int ux_and_camera_frame(unsigned char *buf, int cap, int *w, int *h) {
    JNIEnv *env = envNow();
    jmethodID m = (*env)->GetStaticMethodID(env, gBridgeCls, "cameraTake", "()[B");
    if (!check(env, "cameraTake") || !m) return 0;
    jbyteArray a = (jbyteArray)(*env)->CallStaticObjectMethod(env, gBridgeCls, m);
    if (!check(env, "cameraTake") || !a) return 0;
    jsize len = (*env)->GetArrayLength(env, a);
    int n = 0;
    if (len > 8) {
        unsigned char hd[8];
        (*env)->GetByteArrayRegion(env, a, 0, 8, (jbyte *)hd);
        int fw = hd[0] | (hd[1] << 8), fh = hd[4] | (hd[5] << 8);
        if (fw * fh * 4 == len - 8 && len - 8 <= cap) {
            (*env)->GetByteArrayRegion(env, a, 8, len - 8, (jbyte *)buf);
            *w = fw; *h = fh;
            n = len - 8;
        }
    }
    (*env)->DeleteLocalRef(env, a);
    return n;
}
void ux_and_camera_close(void) {
    JNIEnv *env = envNow();
    jmethodID m = (*env)->GetStaticMethodID(env, gBridgeCls, "cameraClose", "()V");
    if (!check(env, "cameraClose") || !m) return;
    (*env)->CallStaticVoidMethod(env, gBridgeCls, m);
    check(env, "cameraClose");
}
int ux_and_test_camera_open(void) {
    JNIEnv *env = envNow();
    jmethodID m = (*env)->GetStaticMethodID(env, gBridgeCls, "cameraIsOpen", "()I");
    if (!check(env, "cameraIsOpen") || !m) return 0;
    jint r = (*env)->CallStaticIntMethod(env, gBridgeCls, m);
    return check(env, "cameraIsOpen") ? r : 0;
}
/* Tests: a notification showing as "title|body" ("" for none); the user opening one. */
int ux_and_test_notify_showing(const char *ident, char *out, int cap) {
    if (cap > 0) out[0] = 0;
    JNIEnv *env = envNow();
    jmethodID m = (*env)->GetStaticMethodID(env, gBridgeCls, "notifyShowing", "(Landroid/app/Activity;Ljava/lang/String;)Ljava/lang/String;");
    jstring j = (*env)->NewStringUTF(env, ident);
    jstring s = (jstring)(*env)->CallStaticObjectMethod(env, gBridgeCls, m, gActivity, j);
    (*env)->DeleteLocalRef(env, j);
    if (!check(env, "notifyShowing") || !s) return 0;
    const char *u = (*env)->GetStringUTFChars(env, s, NULL);
    snprintf(out, (size_t)cap, "%s", u ? u : "");
    (*env)->ReleaseStringUTFChars(env, s, u);
    return out[0] != 0;
}
void ux_and_test_notify_resume(void) {
    JNIEnv *env = envNow();
    jmethodID m = (*env)->GetStaticMethodID(env, gBridgeCls, "notifyTestResume", "(Landroid/app/Activity;)V");
    (*env)->CallStaticVoidMethod(env, gBridgeCls, m, gActivity);
    check(env, "notifyTestResume");
}
void ux_and_test_notify_open(const char *ident) {
    JNIEnv *env = envNow();
    jmethodID m = (*env)->GetStaticMethodID(env, gBridgeCls, "notifyTestOpen", "(Landroid/app/Activity;Ljava/lang/String;)V");
    jstring j = (*env)->NewStringUTF(env, ident);
    (*env)->CallStaticVoidMethod(env, gBridgeCls, m, gActivity, j);
    check(env, "notifyTestOpen");
    (*env)->DeleteLocalRef(env, j);
}
/* swipe actions: how many an edge of a row has, each one's title and colour, and the one chosen */
typedef int (*sw_count_fn)(void *peer, int row, int leading);
typedef const char *(*sw_title_fn)(void *peer, int row, int leading, int k);
typedef int (*sw_int_fn)(void *peer, int row, int leading, int k);
typedef void (*sw_chose_fn)(void *peer, int row, int leading, int k);
static sw_count_fn gSwCount;
static sw_title_fn gSwTitle;
static sw_int_fn gSwColor;
static sw_chose_fn gSwChose;
void ux_and_set_table_swipe_hooks(void *count, void *title, void *color, void *style, void *chose) {
    (void)style;
    gSwCount = (sw_count_fn)count; gSwTitle = (sw_title_fn)title; gSwColor = (sw_int_fn)color; gSwChose = (sw_chose_fn)chose;
}
static jint n_sw_count(JNIEnv *env, jclass c, jint id, jint r, jint lead) {
    (void)env; (void)c;
    void *p = tblPeer(id);
    return p && gSwCount ? gSwCount(p, r, lead) : 0;
}
static jstring n_sw_title(JNIEnv *env, jclass c, jint id, jint r, jint lead, jint k) {
    (void)c;
    void *p = tblPeer(id);
    const char *t = p && gSwTitle ? gSwTitle(p, r, lead, k) : "";
    return (*env)->NewStringUTF(env, t ? t : "");
}
static jint n_sw_color(JNIEnv *env, jclass c, jint id, jint r, jint lead, jint k) {
    (void)env; (void)c;
    void *p = tblPeer(id);
    return p && gSwColor ? gSwColor(p, r, lead, k) : 0;
}
static void n_sw_chose(JNIEnv *env, jclass c, jint id, jint r, jint lead, jint k) {
    (void)env; (void)c;
    void *p = tblPeer(id);
    if (p && gSwChose) gSwChose(p, r, lead, k);
}
/* Tests: a sideways drag on a row, the actions then showing ("a|b", "" for none), and a tap on one. */
void ux_and_test_table_swipe(int handle, int node, int row, int dir) {
    if (!UX_NODE_OK(handle, node)) return;
    jobject t = tableAt(handle, node);
    if (!t) return;
    JNIEnv *env = envNow();
    (*env)->CallVoidMethod(env, t, (*env)->GetMethodID(env, gTableCls, "testSwipe", "(II)V"), row, dir);
    check(env, "testSwipe");
}
int ux_and_test_table_swipe_showing(int handle, int node, char *out, int cap) {
    if (!UX_NODE_OK(handle, node)) return 0;
    if (cap > 0) out[0] = 0;
    jobject t = tableAt(handle, node);
    if (!t) return 0;
    JNIEnv *env = envNow();
    jstring s = (jstring)(*env)->CallObjectMethod(env, t, (*env)->GetMethodID(env, gTableCls, "swipeShowing", "()Ljava/lang/String;"));
    if (!check(env, "swipeShowing") || !s) return 0;
    const char *u = (*env)->GetStringUTFChars(env, s, NULL);
    snprintf(out, (size_t)cap, "%s", u ? u : "");
    (*env)->ReleaseStringUTFChars(env, s, u);
    return out[0] != 0;
}
void ux_and_test_table_swipe_tap(int handle, int node, int k) {
    if (!UX_NODE_OK(handle, node)) return;
    jobject t = tableAt(handle, node);
    if (!t) return;
    JNIEnv *env = envNow();
    (*env)->CallVoidMethod(env, t, (*env)->GetMethodID(env, gTableCls, "testSwipeTap", "(I)V"), k);
    check(env, "testSwipeTap");
}
/* A row's context menu (UXTableView.showRowMenu): a long press on a row, or Shift-F10 / the menu key on
   the list, asks the toolkit for the row's (the selected row's) menu.  The toolkit shows it through
   ux_and_menu_popup, where the pick comes later (nativeContextPick, -1 when closed without one). */
typedef int (*tbl_menu_fn)(void *peer, int row, int x, int y);
typedef int (*tbl_menukey_fn)(void *peer);
typedef void (*ctx_pick_fn)(int pick);
static tbl_menu_fn gTblMenu;
static tbl_menukey_fn gTblMenuKey;
static ctx_pick_fn gCtxPick;
/* A hardware key at a native list that has the focus: to the toolkit (the app's tableKey, then the
   table's keyDown); 1 when taken, and the list does nothing more with it. */
typedef int (*tbl_key_fn)(void *peer, int key, int mods);
static tbl_key_fn gTblKey;
void ux_and_set_table_key_hook(void *fn) { gTblKey = (tbl_key_fn)fn; }
static int and_ux_key(int code, int meta, int uni, int *mods);
static jint n_tbl_key(JNIEnv *env, jclass c, jint id, jint code, jint meta, jint uni) {
    (void)env; (void)c;
    void *p = tblPeer(id);
    int m = 0;
    int k = and_ux_key(code, meta, uni, &m);
    return p && k && gTblKey ? gTblKey(p, k, m) : 0;
}
void ux_and_set_table_menu_hooks(void *menu, void *key, void *pick) {
    gTblMenu = (tbl_menu_fn)menu;
    gTblMenuKey = (tbl_menukey_fn)key;
    gCtxPick = (ctx_pick_fn)pick;
}
static jint n_tbl_rowmenu(JNIEnv *env, jclass c, jint id, jint row, jint x, jint y) {
    (void)env; (void)c;
    void *p = tblPeer(id);
    return p && gTblMenu ? gTblMenu(p, row, x, y) : 0;
}
static jint n_tbl_menukey(JNIEnv *env, jclass c, jint id) {
    (void)env; (void)c;
    void *p = tblPeer(id);
    return p && gTblMenuKey ? gTblMenuKey(p) : 0;
}
static void n_ctx_pick(JNIEnv *env, jclass c, jint pick) {
    (void)env; (void)c;
    if (gCtxPick) gCtxPick(pick);
}
/* the menu: n items, titles[i] with flags[i] (1 a separator, 2 disabled), at (x, y) in window handle */
void ux_and_menu_popup(int handle, const char **titles, const int *flags, int n, int x, int y) {
    if (handle <= 0 || handle >= UXA_MAXW || !gWinV[handle] || n <= 0) return;
    JNIEnv *env = envNow();
    jobjectArray ts = (*env)->NewObjectArray(env, n, (*env)->FindClass(env, "java/lang/String"), NULL);
    jintArray fs = (*env)->NewIntArray(env, n);
    jint fl[256];
    for (int i = 0; i < n && i < 256; i++) {
        jstring t = (*env)->NewStringUTF(env, titles[i] ? titles[i] : "");
        (*env)->SetObjectArrayElement(env, ts, i, t);
        (*env)->DeleteLocalRef(env, t);
        fl[i] = flags[i];
    }
    (*env)->SetIntArrayRegion(env, fs, 0, n < 256 ? n : 256, fl);
    jmethodID m = (*env)->GetStaticMethodID(env, gTableCls, "contextMenu",
                                            "(Landroid/content/Context;Landroid/view/ViewGroup;[Ljava/lang/String;[III)V");
    (*env)->CallStaticVoidMethod(env, gTableCls, m, gActivity, gWinV[handle], ts, fs, PX(x), PX(y));
    check(env, "contextMenu");
}
/* Tests: a long press on visible row `row`; the next menu answered at once with `pick` (-2: shown);
   the titles it would have shown ("a|-|b"). */
int ux_and_test_table_long_press(int handle, int node, int row) {
    if (!UX_NODE_OK(handle, node)) return 0;
    jobject t = tableAt(handle, node);
    if (!t) return 0;
    JNIEnv *env = envNow();
    jint r = (*env)->CallIntMethod(env, t, (*env)->GetMethodID(env, gTableCls, "testLongPress", "(I)I"), row);
    return check(env, "testLongPress") ? (int)r : 0;
}
void ux_and_test_popup_pick(int pick) {
    JNIEnv *env = envNow();
    (*env)->SetStaticIntField(env, gTableCls, (*env)->GetStaticFieldID(env, gTableCls, "testPick", "I"), pick);
    check(env, "testPick");
}
int ux_and_test_popup_titles(char *out, int cap) {
    if (cap > 0) out[0] = 0;
    JNIEnv *env = envNow();
    jstring s = (jstring)(*env)->GetStaticObjectField(env, gTableCls, (*env)->GetStaticFieldID(env, gTableCls, "testTitles", "Ljava/lang/String;"));
    if (!check(env, "testTitles") || !s) return 0;
    const char *u = (*env)->GetStringUTFChars(env, s, NULL);
    snprintf(out, (size_t)cap, "%s", u ? u : "");
    (*env)->ReleaseStringUTFChars(env, s, u);
    return out[0] != 0;
}
/* pull to refresh: the list tells the toolkit the user pulled */
typedef void (*tbl_refresh_fn)(void *peer);
static tbl_refresh_fn gTblRefresh;
void ux_and_set_table_refresh_hook(void *fn) { gTblRefresh = (tbl_refresh_fn)fn; }
static void n_tbl_refresh(JNIEnv *env, jclass c, jint id) {
    (void)env; (void)c;
    void *p = tblPeer(id);
    if (p && gTblRefresh) gTblRefresh(p);
}
static jint n_tbl_row_height(JNIEnv *env, jclass c, jint id, jint r) {
    (void)env; (void)c;
    void *p = tblPeer(id);
    return p && gTblRowH ? gTblRowH(p, r) : 0;
}
static jint n_tbl_level(JNIEnv *env, jclass c, jint id, jint r) {
    (void)env; (void)c;
    void *p = tblPeer(id);
    return p && gTblLevel ? gTblLevel(p, r) : 0;
}
static jint n_tbl_disclosure(JNIEnv *env, jclass c, jint id, jint r) {
    (void)env; (void)c;
    void *p = tblPeer(id);
    return p && gTblDisclosure ? gTblDisclosure(p, r) : 0;
}
static void n_tbl_toggle(JNIEnv *env, jclass c, jint id, jint r) {
    (void)env; (void)c;
    void *p = tblPeer(id);
    if (p && gTblToggle) gTblToggle(p, r);
}
static void n_tbl_select(JNIEnv *env, jclass c, jint id, jintArray rows) {
    (void)c;
    void *p = tblPeer(id);
    if (!p || !gTblSelSet) return;
    jsize n = (*env)->GetArrayLength(env, rows);
    jint *e = (*env)->GetIntArrayElements(env, rows, NULL);
    int buf[256];
    int k = n < 256 ? (int)n : 256;
    for (int i = 0; i < k; i++) buf[i] = e[i];
    (*env)->ReleaseIntArrayElements(env, rows, e, JNI_ABORT);
    gTblSelSet(p, buf, k);
}
/* the picker's answer: the copied document's path (null if cancelled), then unwind the nested loop */
static void n_picked(JNIEnv *env, jclass c, jstring path) {
    (void)c;
    gPicked[0] = 0;
    if (path) {
        const char *u = (*env)->GetStringUTFChars(env, path, NULL);
        snprintf(gPicked, sizeof gPicked, "%s", u);
        (*env)->ReleaseStringUTFChars(env, path, u);
    }
    gPickDone = 1;
    if (gPickNesting) (*env)->ThrowNew(env, (*env)->FindClass(env, "java/lang/RuntimeException"), "ux-pick-unwind");
}
static void n_menu_pick(JNIEnv *env, jclass c, jint t, jint j) {
    (void)env; (void)c;
    if (gMenuPick) gMenuPick(t, j);
}
static void n_draw(JNIEnv *env, jclass c, jint id, jobject canvas, jint w, jint h) {
    (void)c;
    int handle = UXA_ID_H(id);
    int node = UXA_ID_N(id);
    if (node > 0) { /* a scroll container's document: the scroll view's subtree, in dp */
        if (handle < 0 || handle >= UXA_MAXW || node >= UXA_MAXN || !gScroll[handle][node].sv || !gScrollContent) return;
        if (gCanvasScale)
            (*env)->CallVoidMethod(env, canvas, gCanvasScale, (jfloat)gDensity, (jfloat)gDensity);
        jobject was = gDrawCanvas;
        gDrawCanvas = canvas;
        gScrollContent(gScroll[handle][node].sv, (int)(w / gDensity + 0.5f), (int)(h / gDensity + 0.5f));
        gDrawCanvas = was;
        return;
    }
    if (handle < 0 || handle >= UXA_MAXW || !gContent[handle]) return;
    /* the decor is certainly attached by the first draw: if boot ran too
     * early to see the insets, learn and apply them now */
    if (!gInsetsKnown) { queryInsets(env); applyInsets(env); }
    /* the view is density-scaled; pre-scale the canvas so the content walk
     * (and every draw op under it) works in neutral units */
    if (gCanvasScale)
        (*env)->CallVoidMethod(env, canvas, gCanvasScale, (jfloat)gDensity, (jfloat)gDensity);
    gDrawCanvas = canvas;
    gContent[handle](handle, 0, 0, gWinW[handle], gWinH[handle], gContentUd[handle]);
    gDrawCanvas = NULL;
}

/* Touches on the drawn content -> UXKit's mouse events (UXTouch.xc): phase 0 down, 1 move, 2 up,
 * 3 cancelled, in neutral units (dp).  MotionEvent actions: 0 DOWN, 1 UP, 2 MOVE, 3 CANCEL. */
typedef void (*ux_touch_fn)(void *, int, int, int);
static ux_touch_fn gTouch;
/* The input shield: a UXDrawView (id UXA_ID(handle, UXA_SHIELD), which draws nothing) placed above
 * every control, so Android delivers a touch on a design surface to it -- and so to the toolkit, in
 * the window's content coordinates -- rather than to the control under it. */
#define UXA_SHIELD 0xFFFF /* past every node (UXA_MAXN) */
static int gShieldX[UXA_MAXW], gShieldY[UXA_MAXW], gShieldNode[UXA_MAXW];
void ux_and_set_touch(void *fn) { gTouch = (ux_touch_fn)fn; }
/* Hardware keys on the drawn content (a view the toolkit draws holds the keyboard): the toolkit's key
 * code (UXEvent's) and modifiers, to the window; 1 if it meant something there. */
typedef int (*ux_key_fn)(int handle, int key, int mods);
static ux_key_fn gKey;
void ux_and_set_key_hook(void *fn) { gKey = (ux_key_fn)fn; }
/* An Android key (code, meta state, its character) as the toolkit's key code and modifiers; 0 for none. */
static int and_ux_key(int code, int meta, int uni, int *mods) {
    int k = 0;
    switch (code) {
    case 19: k = 0x4800; break;   /* DPAD_UP */
    case 20: k = 0x5000; break;   /* DPAD_DOWN */
    case 21: k = 0x4B00; break;   /* DPAD_LEFT */
    case 22: k = 0x4D00; break;   /* DPAD_RIGHT */
    case 122: k = 0x4700; break;  /* MOVE_HOME */
    case 123: k = 0x4F00; break;  /* MOVE_END */
    case 92: k = 0x4900; break;   /* PAGE_UP */
    case 93: k = 0x5100; break;   /* PAGE_DOWN */
    case 140: k = 0x4400; break;  /* F10: Shift-F10 opens a context menu */
    case 82: k = 0x5D00; break;   /* MENU */
    case 67: k = 0x0E08; break;   /* DEL: Backspace */
    case 112: k = 0x537F; break;  /* FORWARD_DEL */
    case 111: k = 0x011B; break;  /* ESCAPE */
    case 66: case 160: k = 0x0D; break; /* ENTER, NUMPAD_ENTER */
    case 61: k = 0x09; break;     /* TAB */
    default: k = uni > 0 && uni < 0xF700 ? uni : 0; break;
    }
    if (!k && code >= 29 && code <= 54) /* a letter with Control held has no character: the letter itself */
        k = 'a' + (code - 29);
    int m = 0;
    if (meta & 0x1) m |= 0x03;     /* META_SHIFT_ON */
    if (meta & 0x1000) m |= 0x04;  /* META_CTRL_ON */
    if (meta & 0x2) m |= 0x08;     /* META_ALT_ON */
    if (meta & 0x10000) m |= 0x10; /* META_META_ON */
    *mods = m;
    return k;
}
static jint n_draw_key(JNIEnv *env, jclass c, jint id, jint code, jint meta, jint uni) {
    (void)env; (void)c;
    int m = 0;
    int k = and_ux_key(code, meta, uni, &m);
    return k && gKey ? gKey(UXA_ID_H(id), k, m) : 0;
}
/* A view the toolkit draws took the keyboard: the window's drawn content takes the focus. */
void ux_and_view_took_focus(int handle) {
    JNIEnv *env = envNow();
    if (handle < 0 || handle >= UXA_MAXW || !gAccDraw[handle]) return;
    (*env)->CallVoidMethod(env, gAccDraw[handle], (*env)->GetMethodID(env, gDrawCls, "takeFocus", "()V"));
    check(env, "view_took_focus");
}
/* For tests: whether the drawn content holds the focus; a hardware key as Android routes it. */
int ux_and_test_draw_focused(int handle) {
    JNIEnv *env = envNow();
    if (handle < 0 || handle >= UXA_MAXW || !gAccDraw[handle]) return -1;
    return (*env)->CallIntMethod(env, gAccDraw[handle], (*env)->GetMethodID(env, gDrawCls, "testFocused", "()I"));
}
void ux_and_test_press_meta(int handle, int code, int meta) {
    JNIEnv *env = envNow();
    if (handle < 0 || handle >= UXA_MAXW || !gAccDraw[handle]) return;
    (*env)->CallVoidMethod(env, gAccDraw[handle], (*env)->GetMethodID(env, gDrawCls, "testPressMeta", "(II)V"), (jint)code, (jint)meta);
    check(env, "test_press_meta");
}
void ux_and_test_press(int handle, int code) {
    JNIEnv *env = envNow();
    if (handle < 0 || handle >= UXA_MAXW || !gAccDraw[handle]) return;
    (*env)->CallVoidMethod(env, gAccDraw[handle], (*env)->GetMethodID(env, gDrawCls, "testPress", "(I)V"), (jint)code);
    check(env, "test_press");
}
static void n_touch(JNIEnv *env, jclass c, jint id, jint action, jfloat x, jfloat y) {
    (void)c;
    int handle = UXA_ID_H(id);
    if (handle < 0 || handle >= UXA_MAXW || !gTouch || !gContentUd[handle]) return;
    int phase = action == 0 ? 0 : action == 2 ? 1 : action == 1 ? 2 : action == 3 ? 3 : -1;
    if (phase < 0) return;
    int node = UXA_ID_N(id), ox = 0, oy = 0;
    if (node == UXA_SHIELD) { /* the input shield: its own place in the window */
        ox = gShieldX[handle];
        oy = gShieldY[handle];
    } else if (node > 0 && node < UXA_MAXN && gCtl[handle][node]) {
        /* on a scroll document: the window's content as it shows -- the document's place, less how
         * far the ScrollView has scrolled it; the toolkit adds the offset in its own hit test */
        jclass vc = (*env)->FindClass(env, "android/view/View");
        jint sy = (*env)->CallIntMethod(env, gCtl[handle][node], (*env)->GetMethodID(env, vc, "getScrollY", "()I"));
        (*env)->DeleteLocalRef(env, vc);
        ox = gScroll[handle][node].docX;
        oy = gScroll[handle][node].docY - (int)(sy / gDensity + 0.5f);
    }
    gTouch(gContentUd[handle], phase, ox + (int)(x / gDensity + 0.5f), oy + (int)(y / gDensity + 0.5f)); /* nearest dp */
}

/* ── UI-thread posting (Handler on the main looper + the dex's UXRun) ───── */
static jobject gHandler;                  /* global ref */
static jmethodID gPost, gPostDelayed;
static void postRun(JNIEnv *env, int id) {
    jobject r = (*env)->NewObject(env, gRunCls, gRunInit, id);
    (*env)->CallBooleanMethod(env, gHandler, gPost, r);
    (*env)->DeleteLocalRef(env, r);
}
static void postRunDelayed(JNIEnv *env, int id, int ms) {
    jobject r = (*env)->NewObject(env, gRunCls, gRunInit, id);
    (*env)->CallBooleanMethod(env, gHandler, gPostDelayed, r, (jlong)ms);
    (*env)->DeleteLocalRef(env, r);
}
/* Posted work: another thread posted to RunLoop.main().  A wake posts one
 * message (n_run id 0x200000) to the main looper's Handler, which runs the
 * hook on the UI thread.  One at a time: the flag is cleared before the hook
 * runs, and the poster queues its work before it wakes.  A worker thread the
 * VM does not know is attached for the call and detached again: one that
 * exits attached aborts the process. */
void ux_and_set_posted_hook(void *fn) { gPostedFn = (void (*)(void))fn; }
void ux_and_wake_posted(void) {
    if (!gHandler || __atomic_exchange_n(&gPostedQueued, 1, __ATOMIC_SEQ_CST) != 0) return;
    JNIEnv *env = NULL;
    int attached = 0;
    if ((*gVm)->GetEnv(gVm, (void **)&env, JNI_VERSION_1_6) != JNI_OK) {
        if ((*gVm)->AttachCurrentThread(gVm, &env, NULL) != JNI_OK) {
            __atomic_store_n(&gPostedQueued, 0, __ATOMIC_SEQ_CST);
            return;
        }
        attached = 1;
    }
    postRun(env, 0x200000);
    if (attached) (*gVm)->DetachCurrentThread(gVm);
}
/* the loop gate's rig: clicks and a watchdog as REAL Handler timers, so
 * they arrive through the platform's own loop (n_run decodes the ids) */
void ux_and_test_click_later(int handle, int node, int ms) {
    if (!UX_NODE_OK(handle, node)) return;
    postRunDelayed(envNow(), 0x10000 | (handle << 10) | node, ms); /* handle < 16, node < 1024 */
}
void ux_and_test_call_later(void *fn, int ms) {
    static int slot;
    slot = (slot + 1) & 0xF;
    gLater[slot] = (void (*)(void))fn;
    postRunDelayed(envNow(), 0x100000 | slot, ms);
}
/* Tests: is a native button with this title on screen (attached and shown, ancestors included)? */
int ux_and_test_control_visible(int handle, const char *title) {
    JNIEnv *env = envNow();
    for (int n = 0; n < UXA_MAXN; n++) {
        jobject c = gCtl[handle][n];
        if (!c || !(*env)->IsInstanceOf(env, c, gBtnCls)) continue;
        jclass tvC = (*env)->FindClass(env, "android/widget/TextView");
        jmethodID getText = (*env)->GetMethodID(env, tvC, "getText", "()Ljava/lang/CharSequence;");
        jobject cs = (*env)->CallObjectMethod(env, c, getText);
        jclass oC = (*env)->FindClass(env, "java/lang/Object");
        jmethodID toS = (*env)->GetMethodID(env, oC, "toString", "()Ljava/lang/String;");
        jstring js = (jstring)(*env)->CallObjectMethod(env, cs, toS);
        const char *got = (*env)->GetStringUTFChars(env, js, NULL);
        int same = strcmp(got, title) == 0;
        (*env)->ReleaseStringUTFChars(env, js, got);
        if (!same) continue;
        jclass vC = (*env)->FindClass(env, "android/view/View");
        jmethodID shown = (*env)->GetMethodID(env, vC, "isShown", "()Z");
        return (*env)->CallBooleanMethod(env, c, shown) ? 1 : 0;
    }
    return 0;
}
/* Tests: a touch on window `handle` through ANDROID'S OWN dispatch -- a MotionEvent handed to the
 * window's FrameLayout, which offers it to the native widgets on top first and the UXDrawView last,
 * exactly as a finger would.  phase 0 down, 1 move, 2 up; x/y in the window's neutral units. */
static long gTouchDown;
void ux_and_test_touch(int handle, int phase, int x, int y) {
    JNIEnv *env = envNow();
    jclass meC = (*env)->FindClass(env, "android/view/MotionEvent");
    jmethodID obtain = (*env)->GetStaticMethodID(env, meC, "obtain", "(JJIFFI)Landroid/view/MotionEvent;");
    jclass sc = (*env)->FindClass(env, "android/os/SystemClock");
    jlong now = (*env)->CallStaticLongMethod(env, sc, (*env)->GetStaticMethodID(env, sc, "uptimeMillis", "()J"));
    if (phase == 0) gTouchDown = (long)now;
    int action = phase == 0 ? 0 : phase == 1 ? 2 : 1;
    jobject ev = (*env)->CallStaticObjectMethod(env, meC, obtain, (jlong)gTouchDown, now, action,
                                                (jfloat)PX(x), (jfloat)PX(y), 0);
    jclass vC = (*env)->FindClass(env, "android/view/View");
    (*env)->CallBooleanMethod(env, gWinV[handle], (*env)->GetMethodID(env, vC, "dispatchTouchEvent", "(Landroid/view/MotionEvent;)Z"), ev);
    (*env)->CallVoidMethod(env, ev, (*env)->GetMethodID(env, meC, "recycle", "()V"));
    check(env, "test touch");
}
/* Tests: does the native field at (handle, node) mask its text (a password transformation)? */
int ux_and_test_field_masked(int handle, int node) {
    if (!UX_NODE_OK(handle, node)) return 0;
    JNIEnv *env = envNow();
    jobject ed = gCtl[handle][node];
    if (!ed) return -1;
    jclass tvC = (*env)->FindClass(env, "android/widget/TextView");
    jobject tm = (*env)->CallObjectMethod(env, ed, (*env)->GetMethodID(env, tvC, "getTransformationMethod", "()Landroid/text/method/TransformationMethod;"));
    jclass pwC = (*env)->FindClass(env, "android/text/method/PasswordTransformationMethod");
    int masked = tm && (*env)->IsInstanceOf(env, tm, pwC);
    check(env, "field masked");
    return masked;
}
void ux_and_test_watchdog(int ms, int rc) {
    postRunDelayed(envNow(), 0x20000 | (rc & 0xFF), ms);
}
static void uxTurnArm(void) {
    if (!gTurnFn) { gTurnArmed = 0; return; }
    postRunDelayed(envNow(), 0x80000, gTurnMs > 0 ? gTurnMs : 16);
}
/* Install (or clear) the app's frame clock.  Android's loop belongs to the
 * platform, so the driver answers setTurnHook with true and arms this Handler
 * instead: fn runs on the UI thread, outside any draw, once per post. */
void ux_and_set_turn_hook(void *fn, int ms) {
    gTurnFn = (void (*)(void))fn;
    gTurnMs = ms;
    if (gTurnFn) { if (!gTurnArmed) { gTurnArmed = 1; uxTurnArm(); } }
    else { gTurnArmed = 0; }
}

/* ── boot: cache the widget world (UI thread, from the posted entry) ────── */
static jclass gref(JNIEnv *env, const char *name) {
    jclass c = (*env)->FindClass(env, name);
    if (!c) { check(env, name); return NULL; }
    return (jclass)(*env)->NewGlobalRef(env, c);
}
static jobject enumVal(JNIEnv *env, const char *cls, const char *name) {
    jclass c = (*env)->FindClass(env, cls);
    char sig[128];
    snprintf(sig, sizeof sig, "L%s;", cls);
    jfieldID f = (*env)->GetStaticFieldID(env, c, name, sig);
    return (*env)->NewGlobalRef(env, (*env)->GetStaticObjectField(env, c, f));
}
/* Out-of-bounds areas (status bar, display cutout, gesture bar) are the
 * PLATFORM's problem, solved by window positioning: the root gets padded by
 * the system-window insets at attach, so a toolkit window at y=0 sits below
 * the cutout and the app never learns the word "inset". */
static int gInsetL, gInsetT, gInsetR, gInsetB;   /* raw px */
static int apiLevel(void);
static void queryInsets(JNIEnv *env) {
    jclass actC = (*env)->GetObjectClass(env, gActivity);
    jmethodID getWin = (*env)->GetMethodID(env, actC, "getWindow", "()Landroid/view/Window;");
    jobject win = (*env)->CallObjectMethod(env, gActivity, getWin);
    if (!win) return;
    jclass winC = (*env)->GetObjectClass(env, win);
    jmethodID getDecor = (*env)->GetMethodID(env, winC, "getDecorView", "()Landroid/view/View;");
    jobject decor = (*env)->CallObjectMethod(env, win, getDecor);
    if (!decor) return;
    jmethodID getIns = (*env)->GetMethodID(env, gViewCls, "getRootWindowInsets",
                                           "()Landroid/view/WindowInsets;");
    jobject ins = (*env)->CallObjectMethod(env, decor, getIns);
    if (!ins && apiLevel() >= 30) {
        /* not attached yet: the window manager knows the insets anyway (API 30+) */
        check(env, "insets");
        jmethodID getWm = (*env)->GetMethodID(env, actC, "getWindowManager", "()Landroid/view/WindowManager;");
        jobject wm = (*env)->CallObjectMethod(env, gActivity, getWm);
        jclass wmC = (*env)->FindClass(env, "android/view/WindowManager");
        jobject wmx = (*env)->CallObjectMethod(env, wm, (*env)->GetMethodID(env, wmC, "getCurrentWindowMetrics",
                                               "()Landroid/view/WindowMetrics;"));
        jclass wmxC = (*env)->FindClass(env, "android/view/WindowMetrics");
        ins = wmx ? (*env)->CallObjectMethod(env, wmx, (*env)->GetMethodID(env, wmxC, "getWindowInsets",
                                             "()Landroid/view/WindowInsets;")) : NULL;
        check(env, "window metrics insets");
    }
    if (!ins) { check(env, "insets"); return; }      /* pre-attach: try again at first draw */
    gInsetsKnown = 1;
    jclass insC = (*env)->GetObjectClass(env, ins);
    gInsetL = (*env)->CallIntMethod(env, ins, (*env)->GetMethodID(env, insC, "getSystemWindowInsetLeft", "()I"));
    gInsetT = (*env)->CallIntMethod(env, ins, (*env)->GetMethodID(env, insC, "getSystemWindowInsetTop", "()I"));
    gInsetR = (*env)->CallIntMethod(env, ins, (*env)->GetMethodID(env, insC, "getSystemWindowInsetRight", "()I"));
    gInsetB = (*env)->CallIntMethod(env, ins, (*env)->GetMethodID(env, insC, "getSystemWindowInsetBottom", "()I"));
    check(env, "queryInsets");
}
/* pad the attached root and shrink the reported usable screen — the late
 * half of the safe-area work, for when boot ran before the decor attached */
static void applyInsets(JNIEnv *env) {
    if (!gInsetsKnown || !gRoot) return;
    jmethodID setPad = (*env)->GetMethodID(env, gViewCls, "setPadding", "(IIII)V");
    (*env)->CallVoidMethod(env, gRoot, setPad, gInsetL, gInsetT, gInsetR, gInsetB);
    gScreenW = gScreenW - (int)((gInsetL + gInsetR) / gDensity);
    gScreenH = gScreenH - (int)((gInsetT + gInsetB) / gDensity);
    check(env, "applyInsets");
}
int ux_and_boot(int *w, int *h) {
    JNIEnv *env = envNow();
    gBtnCls    = gref(env, "android/widget/Button");
    gLabelCls  = gref(env, "android/widget/TextView");
    gFrameCls  = gref(env, "android/widget/FrameLayout");
    gViewCls   = gref(env, "android/view/View");
    gCanvasCls = gref(env, "android/graphics/Canvas");
    gPaintCls  = gref(env, "android/graphics/Paint");
    gBitmapCls = gref(env, "android/graphics/Bitmap");
    gPathCls   = gref(env, "android/graphics/Path");
    gDashCls   = gref(env, "android/graphics/DashPathEffect");
    gCheckCls  = gref(env, "android/widget/CheckBox");
    gRadioCls  = gref(env, "android/widget/RadioButton");
    gCompoundCls = gref(env, "android/widget/CompoundButton");
    gSeekCls   = gref(env, "android/widget/SeekBar");
    gProgCls   = gref(env, "android/widget/ProgressBar");
    gSpinCls   = gref(env, "android/widget/Spinner");
    gEditCls   = gref(env, "android/widget/EditText");
    gAdapterCls= gref(env, "android/widget/ArrayAdapter");
    gLinearCls = gref(env, "android/widget/LinearLayout");
    if (!gBtnCls || !gLabelCls || !gFrameCls || !gViewCls || !gCanvasCls
        || !gPaintCls || !gBitmapCls || !gPathCls || !gCheckCls || !gRadioCls || !gCompoundCls || !gSeekCls
        || !gProgCls || !gSpinCls || !gEditCls || !gAdapterCls || !gLinearCls) {
        LOG("boot: widget classes missing"); return 0;
    }
    gBtnInit      = (*env)->GetMethodID(env, gBtnCls, "<init>", "(Landroid/content/Context;)V");
    gBtnSetText   = (*env)->GetMethodID(env, gBtnCls, "setText", "(Ljava/lang/CharSequence;)V");
    gLabelInit    = (*env)->GetMethodID(env, gLabelCls, "<init>", "(Landroid/content/Context;)V");
    gLabelSetText = (*env)->GetMethodID(env, gLabelCls, "setText", "(Ljava/lang/CharSequence;)V");
    gFrameInit    = (*env)->GetMethodID(env, gFrameCls, "<init>", "(Landroid/content/Context;)V");
    gAddView      = (*env)->GetMethodID(env, gFrameCls, "addView", "(Landroid/view/View;II)V");
    gRemoveView   = (*env)->GetMethodID(env, gFrameCls, "removeView", "(Landroid/view/View;)V");
    gSetTransX    = (*env)->GetMethodID(env, gViewCls, "setTranslationX", "(F)V");
    gSetTransY    = (*env)->GetMethodID(env, gViewCls, "setTranslationY", "(F)V");
    gPerformClick = (*env)->GetMethodID(env, gViewCls, "performClick", "()Z");
    gSetEnabled   = (*env)->GetMethodID(env, gViewCls, "setEnabled", "(Z)V");
    gSetVisibility= (*env)->GetMethodID(env, gViewCls, "setVisibility", "(I)V");
    gInvalidate   = (*env)->GetMethodID(env, gViewCls, "invalidate", "()V");
    gSetOnClick   = (*env)->GetMethodID(env, gViewCls, "setOnClickListener",
                                        "(Landroid/view/View$OnClickListener;)V");
    jclass actCls = (*env)->GetObjectClass(env, gActivity);
    gSetContentView = (*env)->GetMethodID(env, actCls, "setContentView", "(Landroid/view/View;)V");
    gBridgeInit = (*env)->GetMethodID(env, gBridgeCls, "<init>", "(I)V");
    gDrawInit   = (*env)->GetMethodID(env, gDrawCls, "<init>", "(Landroid/content/Context;I)V");
    /* the value controls */
    gCheckInit    = (*env)->GetMethodID(env, gCheckCls, "<init>", "(Landroid/content/Context;)V");
    gCheckSetText = (*env)->GetMethodID(env, gCheckCls, "setText", "(Ljava/lang/CharSequence;)V");
    gSetChecked   = (*env)->GetMethodID(env, gCheckCls, "setChecked", "(Z)V");
    gIsChecked    = (*env)->GetMethodID(env, gCheckCls, "isChecked", "()Z");
    gRadioSetChecked = (*env)->GetMethodID(env, gRadioCls, "setChecked", "(Z)V");
    gSeekInit     = (*env)->GetMethodID(env, gSeekCls, "<init>", "(Landroid/content/Context;)V");
    gSeekSetMin   = (*env)->GetMethodID(env, gSeekCls, "setMin", "(I)V");
    gSeekSetMax   = (*env)->GetMethodID(env, gSeekCls, "setMax", "(I)V");
    gSeekSetProgress = (*env)->GetMethodID(env, gSeekCls, "setProgress", "(I)V");
    gSeekListen   = (*env)->GetMethodID(env, gSeekCls, "setOnSeekBarChangeListener",
                                        "(Landroid/widget/SeekBar$OnSeekBarChangeListener;)V");
    /* horizontal ProgressBar: the three-arg ctor with the platform style attr */
    gProgInit     = (*env)->GetMethodID(env, gProgCls, "<init>",
                                        "(Landroid/content/Context;Landroid/util/AttributeSet;I)V");
    gProgSetMax   = (*env)->GetMethodID(env, gProgCls, "setMax", "(I)V");
    gProgSetProgress = (*env)->GetMethodID(env, gProgCls, "setProgress", "(I)V");
    gProgSetIndet = (*env)->GetMethodID(env, gProgCls, "setIndeterminate", "(Z)V");
    gSpinInit     = (*env)->GetMethodID(env, gSpinCls, "<init>", "(Landroid/content/Context;)V");
    gSpinSetAdapter = (*env)->GetMethodID(env, gSpinCls, "setAdapter",
                                          "(Landroid/widget/SpinnerAdapter;)V");
    gSpinSetSel   = (*env)->GetMethodID(env, gSpinCls, "setSelection", "(I)V");
    gSpinListen   = (*env)->GetMethodID(env, gSpinCls, "setOnItemSelectedListener",
                                        "(Landroid/widget/AdapterView$OnItemSelectedListener;)V");
    gAdapterInit  = (*env)->GetMethodID(env, gAdapterCls, "<init>", "(Landroid/content/Context;I)V");
    gAdapterAdd   = (*env)->GetMethodID(env, gAdapterCls, "add", "(Ljava/lang/Object;)V");
    gAdapterClear = (*env)->GetMethodID(env, gAdapterCls, "clear", "()V");
    gAdapterCount = (*env)->GetMethodID(env, gAdapterCls, "getCount", "()I");
    gEditInit     = (*env)->GetMethodID(env, gEditCls, "<init>", "(Landroid/content/Context;)V");
    gEditSetText  = (*env)->GetMethodID(env, gEditCls, "setText", "(Ljava/lang/CharSequence;)V");
    gEditGetText  = (*env)->GetMethodID(env, gEditCls, "getText", "()Landroid/text/Editable;");
    gEditWatch    = (*env)->GetMethodID(env, gEditCls, "addTextChangedListener",
                                        "(Landroid/text/TextWatcher;)V");
    gEditSetInputType = (*env)->GetMethodID(env, gEditCls, "setInputType", "(I)V");
    /* drawing */
    gCanvasDrawRect = (*env)->GetMethodID(env, gCanvasCls, "drawRect",
                                          "(FFFFLandroid/graphics/Paint;)V");
    gCanvasDrawText = (*env)->GetMethodID(env, gCanvasCls, "drawText",
                                          "(Ljava/lang/String;FFLandroid/graphics/Paint;)V");
    gCanvasDrawPath = (*env)->GetMethodID(env, gCanvasCls, "drawPath",
                                          "(Landroid/graphics/Path;Landroid/graphics/Paint;)V");
    gCanvasInitBmp  = (*env)->GetMethodID(env, gCanvasCls, "<init>", "(Landroid/graphics/Bitmap;)V");
    gCanvasScale    = (*env)->GetMethodID(env, gCanvasCls, "scale", "(FF)V");
    gCanvasSave     = (*env)->GetMethodID(env, gCanvasCls, "save", "()I");
    gCanvasRestore  = (*env)->GetMethodID(env, gCanvasCls, "restore", "()V");
    gCanvasClipRect = (*env)->GetMethodID(env, gCanvasCls, "clipRect", "(FFFF)Z");
    gPaintInit        = (*env)->GetMethodID(env, gPaintCls, "<init>", "()V");
    gPaintSetColor    = (*env)->GetMethodID(env, gPaintCls, "setColor", "(I)V");
    gPaintSetTextSize = (*env)->GetMethodID(env, gPaintCls, "setTextSize", "(F)V");
    gPaintSetStyle    = (*env)->GetMethodID(env, gPaintCls, "setStyle",
                                            "(Landroid/graphics/Paint$Style;)V");
    gPaintSetStrokeWidth = (*env)->GetMethodID(env, gPaintCls, "setStrokeWidth", "(F)V");
    gPaintSetStrokeCap   = (*env)->GetMethodID(env, gPaintCls, "setStrokeCap",
                                               "(Landroid/graphics/Paint$Cap;)V");
    gPaintSetStrokeJoin  = (*env)->GetMethodID(env, gPaintCls, "setStrokeJoin",
                                               "(Landroid/graphics/Paint$Join;)V");
    /* setTypeface returns the PREVIOUS typeface, not void. */
    gPaintSetTypeface    = (*env)->GetMethodID(env, gPaintCls, "setTypeface",
                                               "(Landroid/graphics/Typeface;)Landroid/graphics/Typeface;");
    jclass tfCls = gref(env, "android/graphics/Typeface");
    gTypefaceCls  = tfCls;
    gTypefaceCreate = tfCls ? (*env)->GetStaticMethodID(env, tfCls, "create",
                                              "(Ljava/lang/String;I)Landroid/graphics/Typeface;") : 0;
    gPaintMeasure = (*env)->GetMethodID(env, gPaintCls, "measureText", "(Ljava/lang/String;)F");
    /* FontMetricsInt: the FACE's ascent (above the baseline, reported negative), which is the
       distance from the top of a line to its baseline. */
    gPaintMetricsInt = (*env)->GetMethodID(env, gPaintCls, "getFontMetricsInt",
                                           "()Landroid/graphics/Paint$FontMetricsInt;");
    gMetricsIntCls = gref(env, "android/graphics/Paint$FontMetricsInt");
    gMetricsAscent = gMetricsIntCls
        ? (*env)->GetFieldID(env, gMetricsIntCls, "ascent", "I") : 0;
    /* Canvas has no clearRect.  gCanvasSave/gCanvasClipRect/gCanvasRestore already exist for the
       offscreen rig, so a clear is save, clip to the rect, drawColor(0, Mode.CLEAR), restore.
       Only the drawColor id and the PorterDuff Mode are new. */
    gCanvasDrawColor   = (*env)->GetMethodID(env, gCanvasCls, "drawColor",
                                             "(ILandroid/graphics/PorterDuff$Mode;)V");
    gPathInit    = (*env)->GetMethodID(env, gPathCls, "<init>", "()V");
    gPathMoveTo  = (*env)->GetMethodID(env, gPathCls, "moveTo", "(FF)V");
    gPathLineTo  = (*env)->GetMethodID(env, gPathCls, "lineTo", "(FF)V");
    gPathCubicTo = (*env)->GetMethodID(env, gPathCls, "cubicTo", "(FFFFFF)V");
    gPathClose   = (*env)->GetMethodID(env, gPathCls, "close", "()V");
    /* The dash: DashPathEffect(float[] intervals, float phase) set on the Paint.  setPathEffect
       returns the PREVIOUS effect, the way setTypeface returns the previous face. */
    gDashInit = gDashCls
              ? (*env)->GetMethodID(env, gDashCls, "<init>", "([FF)V") : 0;
    gPaintSetPathEffect = (*env)->GetMethodID(env, gPaintCls, "setPathEffect",
                                              "(Landroid/graphics/PathEffect;)Landroid/graphics/PathEffect;");
    gBmpCreate = (*env)->GetStaticMethodID(env, gBitmapCls, "createBitmap",
                    "(IILandroid/graphics/Bitmap$Config;)Landroid/graphics/Bitmap;");
    gBmpGetPixel = (*env)->GetMethodID(env, gBitmapCls, "getPixel", "(II)I");
    if (!check(env, "method ids")) return 0;

    jobject p = (*env)->NewObject(env, gPaintCls, gPaintInit);
    gPaint = (*env)->NewGlobalRef(env, p);
    gStyleFill   = enumVal(env, "android/graphics/Paint$Style", "FILL");
    gStyleStroke = enumVal(env, "android/graphics/Paint$Style", "STROKE");
    gCapButt     = enumVal(env, "android/graphics/Paint$Cap", "BUTT");
    gCapRound    = enumVal(env, "android/graphics/Paint$Cap", "ROUND");
    gCapSquare   = enumVal(env, "android/graphics/Paint$Cap", "SQUARE");
    gJoinMiter   = enumVal(env, "android/graphics/Paint$Join", "MITER");
    gJoinRound   = enumVal(env, "android/graphics/Paint$Join", "ROUND");
    gJoinBevel   = enumVal(env, "android/graphics/Paint$Join", "BEVEL");
    gDuffClear   = enumVal(env, "android/graphics/PorterDuff$Mode", "CLEAR");
    if (!check(env, "paint")) return 0;

    /* the root FrameLayout is the content view; windows nest in it.  View
     * CONSTRUCTION is thread-free; only setContentView touches the attached
     * hierarchy, so it waits for the first window_create (always UI-side —
     * boot() itself may run on xt_main's detached thread under run()). */
    jobject root = (*env)->NewObject(env, gFrameCls, gFrameInit, gActivity);
    gRoot = (*env)->NewGlobalRef(env, root);
    if (!check(env, "root")) return 0;

    /* screen size via Resources.getDisplayMetrics() */
    jclass ctxCls = (*env)->GetObjectClass(env, gActivity);
    jmethodID getRes = (*env)->GetMethodID(env, ctxCls, "getResources",
                                           "()Landroid/content/res/Resources;");
    jobject res = (*env)->CallObjectMethod(env, gActivity, getRes);
    jclass resCls = (*env)->GetObjectClass(env, res);
    jmethodID getDm = (*env)->GetMethodID(env, resCls, "getDisplayMetrics",
                                          "()Landroid/util/DisplayMetrics;");
    jobject dm = (*env)->CallObjectMethod(env, res, getDm);
    jclass dmCls = (*env)->GetObjectClass(env, dm);
    gDensity = (*env)->GetFloatField(env, dm, (*env)->GetFieldID(env, dmCls, "density", "F"));
    if (gDensity <= 0) gDensity = 1.0f;
    queryInsets(env);
    /* the USABLE screen, in neutral units: raw pixels minus the out-of-bounds
     * areas, over density */
    gScreenW = (int)(((*env)->GetIntField(env, dm, (*env)->GetFieldID(env, dmCls, "widthPixels", "I"))
                      - gInsetL - gInsetR) / gDensity);
    gScreenH = (int)(((*env)->GetIntField(env, dm, (*env)->GetFieldID(env, dmCls, "heightPixels", "I"))
                      - gInsetT - gInsetB) / gDensity);
    *w = gScreenW; *h = gScreenH;
    return check(env, "metrics");
}
/* The usable screen now (after a rotation, say), in neutral units: as boot measures it. */
static void screenNow(JNIEnv *env, int *w, int *h) {
    jclass ctxCls = (*env)->GetObjectClass(env, gActivity);
    jobject res = (*env)->CallObjectMethod(env, gActivity, (*env)->GetMethodID(env, ctxCls, "getResources", "()Landroid/content/res/Resources;"));
    jclass resCls = (*env)->GetObjectClass(env, res);
    jobject dm = (*env)->CallObjectMethod(env, res, (*env)->GetMethodID(env, resCls, "getDisplayMetrics", "()Landroid/util/DisplayMetrics;"));
    jclass dmCls = (*env)->GetObjectClass(env, dm);
    queryInsets(env);
    *w = (int)(((*env)->GetIntField(env, dm, (*env)->GetFieldID(env, dmCls, "widthPixels", "I")) - gInsetL - gInsetR) / gDensity);
    *h = (int)(((*env)->GetIntField(env, dm, (*env)->GetFieldID(env, dmCls, "heightPixels", "I")) - gInsetT - gInsetB) / gDensity);
    (*env)->DeleteLocalRef(env, dm);
    (*env)->DeleteLocalRef(env, res);
    check(env, "screen now");
}
/* A view's layout size, in pixels. */
static void resizeView(JNIEnv *env, jobject v, int pw, int ph) {
    if (!v) return;
    jclass vc = (*env)->GetObjectClass(env, v);
    jobject lp = (*env)->CallObjectMethod(env, v, (*env)->GetMethodID(env, vc, "getLayoutParams", "()Landroid/view/ViewGroup$LayoutParams;"));
    if (!lp) return;
    jclass lc = (*env)->GetObjectClass(env, lp);
    (*env)->SetIntField(env, lp, (*env)->GetFieldID(env, lc, "width", "I"), pw);
    (*env)->SetIntField(env, lp, (*env)->GetFieldID(env, lc, "height", "I"), ph);
    (*env)->CallVoidMethod(env, v, (*env)->GetMethodID(env, vc, "setLayoutParams", "(Landroid/view/ViewGroup$LayoutParams;)V"), lp);
    (*env)->DeleteLocalRef(env, lp);
    check(env, "resize view");
}
static void screenChanged(JNIEnv *env, int nw, int nh);

int ux_and_form_factor(void) {
    /* the platform's own idiom: smallest width in dp, tablet at 600 */
    int sw = gScreenW < gScreenH ? gScreenW : gScreenH;
    return sw >= 600 ? 2 /* UX_FORM_TABLET */ : 3 /* UX_FORM_PHONE */;
}

int ux_and_orientation(void) {
    return gScreenW > gScreenH ? 2 /* UX_ORIENT_LANDSCAPE */ : 1 /* UX_ORIENT_PORTRAIT */;
}

/* ── native navigation: a Toolbar, and the system Back (UXNB v2 §5) ─────────
 * UXNavigationController hands its pushes and pops here.  Android's own vocabulary for them is the
 * top app bar -- an android.widget.Toolbar with the form's title and, when there is somewhere to go
 * back to, the theme's Up arrow -- and the system Back (button or gesture).  Both Up and Back pop;
 * that pop is the USER's and is reported to the neutral side through gNavPopped, never as an app
 * event.  Back is caught with an OnBackInvokedCallback (UXBack, API 33+) registered only while the
 * stack is deeper than one, so Back at the root still leaves the app.  (API 26-32 is a gap: Back
 * there leaves the app at any depth.)  The toolbar sits over the nav's bar strip; the forms below
 * are UXKit's own drawing, as everywhere else on this backend. */
#define UXA_NAV_MAX 16
#define UXA_NAV_DEPTH 32
typedef void (*ux_nav_popped_fn)(int);
static ux_nav_popped_fn gNavPopped;
void ux_and_set_nav_popped(void *fn) { gNavPopped = (ux_nav_popped_fn)fn; }
static struct {
    int used, handle, navId, depth;
    jobject toolbar, back;          /* global refs; back = the UXBack, while registered */
    char *titles[UXA_NAV_DEPTH];
} gNav[UXA_NAV_MAX];
static jclass gBackCls;
static void n_back(JNIEnv *env, jclass c, jint id) { (void)c; navUserBack(env, id); }
static jclass loadAppClass(JNIEnv *env, const char *name);
static int apiLevel(void) { return android_get_device_api_level(); }

/* Title, Up arrow and the Back registration, from the depth. */
static void navSync(JNIEnv *env, int i) {
    jclass tbC = (*env)->GetObjectClass(env, gNav[i].toolbar);
    jmethodID setTitle = (*env)->GetMethodID(env, tbC, "setTitle", "(Ljava/lang/CharSequence;)V");
    const char *t = gNav[i].depth > 0 ? gNav[i].titles[gNav[i].depth - 1] : "";
    (*env)->CallVoidMethod(env, gNav[i].toolbar, setTitle, (*env)->NewStringUTF(env, t));
    jmethodID setIcon = (*env)->GetMethodID(env, tbC, "setNavigationIcon", "(Landroid/graphics/drawable/Drawable;)V");
    jobject icon = NULL;
    if (gNav[i].depth > 1) {
        /* the theme's own Up arrow: ?android:attr/homeAsUpIndicator */
        jclass ctxC = (*env)->GetObjectClass(env, gActivity);
        jmethodID getTheme = (*env)->GetMethodID(env, ctxC, "getTheme", "()Landroid/content/res/Resources$Theme;");
        jobject theme = (*env)->CallObjectMethod(env, gActivity, getTheme);
        jclass thC = (*env)->GetObjectClass(env, theme);
        jmethodID osa = (*env)->GetMethodID(env, thC, "obtainStyledAttributes", "([I)Landroid/content/res/TypedArray;");
        jintArray attrs = (*env)->NewIntArray(env, 1);
        jint up = 0x0101030b; /* android.R.attr.homeAsUpIndicator */
        (*env)->SetIntArrayRegion(env, attrs, 0, 1, &up);
        jobject ta = (*env)->CallObjectMethod(env, theme, osa, attrs);
        jclass taC = (*env)->GetObjectClass(env, ta);
        jmethodID getD = (*env)->GetMethodID(env, taC, "getDrawable", "(I)Landroid/graphics/drawable/Drawable;");
        icon = (*env)->CallObjectMethod(env, ta, getD, 0);
        jmethodID recycle = (*env)->GetMethodID(env, taC, "recycle", "()V");
        (*env)->CallVoidMethod(env, ta, recycle);
    }
    if (icon) {
        /* the theme's arrow is drawn for ITS bar (white on the dark default); this bar is UXKit's
         * light one, so tint it to the title's colour */
        jclass dC = (*env)->FindClass(env, "android/graphics/drawable/Drawable");
        jmethodID mut = (*env)->GetMethodID(env, dC, "mutate", "()Landroid/graphics/drawable/Drawable;");
        icon = (*env)->CallObjectMethod(env, icon, mut);
        (*env)->CallVoidMethod(env, icon, (*env)->GetMethodID(env, dC, "setTint", "(I)V"), (jint)0xFF1C1B1F);
    }
    (*env)->CallVoidMethod(env, gNav[i].toolbar, setIcon, icon);
    if (gNav[i].depth > 1) {
        jmethodID setNavClick = (*env)->GetMethodID(env, tbC, "setNavigationOnClickListener", "(Landroid/view/View$OnClickListener;)V");
        jobject br = (*env)->NewObject(env, gBridgeCls, gBridgeInit, UXA_NAV_ID_BASE + gNav[i].navId);
        (*env)->CallVoidMethod(env, gNav[i].toolbar, setNavClick, br);
    }
    /* Back: registered while there is something to pop */
    if (apiLevel() >= 33 && gBackCls) {
        jclass actC = (*env)->GetObjectClass(env, gActivity);
        jmethodID getD = (*env)->GetMethodID(env, actC, "getOnBackInvokedDispatcher", "()Landroid/window/OnBackInvokedDispatcher;");
        jobject disp = (*env)->CallObjectMethod(env, gActivity, getD);
        jclass dC = (*env)->FindClass(env, "android/window/OnBackInvokedDispatcher");
        if (gNav[i].depth > 1 && !gNav[i].back) {
            jmethodID init = (*env)->GetMethodID(env, gBackCls, "<init>", "(I)V");
            jobject cb = (*env)->NewObject(env, gBackCls, init, gNav[i].navId);
            jmethodID reg = (*env)->GetMethodID(env, dC, "registerOnBackInvokedCallback", "(ILandroid/window/OnBackInvokedCallback;)V");
            (*env)->CallVoidMethod(env, disp, reg, 0 /* PRIORITY_DEFAULT */, cb);
            gNav[i].back = (*env)->NewGlobalRef(env, cb);
        } else if (gNav[i].depth <= 1 && gNav[i].back) {
            jmethodID unreg = (*env)->GetMethodID(env, dC, "unregisterOnBackInvokedCallback", "(Landroid/window/OnBackInvokedCallback;)V");
            (*env)->CallVoidMethod(env, disp, unreg, gNav[i].back);
            (*env)->DeleteGlobalRef(env, gNav[i].back);
            gNav[i].back = NULL;
        }
    }
    check(env, "nav sync");
}
static int navIndex(void *token) {
    int i = (int)(intptr_t)token - 1;
    return (i >= 0 && i < UXA_NAV_MAX && gNav[i].used) ? i : -1;
}
void *ux_and_nav_attach(int win, int navId, int x, int y, int w, int h) {
    if (win <= 0 || win >= UXA_MAXW || !gWinV[win]) return NULL;
    JNIEnv *env = envNow();
    int i = 0;
    while (i < UXA_NAV_MAX && gNav[i].used) i++;
    if (i == UXA_NAV_MAX) return NULL;
    if (!gBackCls && apiLevel() >= 33) {
        gBackCls = loadAppClass(env, "UXBack");
        if (gBackCls) {
            static const JNINativeMethod nbk[] = { { "nativeBack", "(I)V", (void *)n_back } };
            (*env)->RegisterNatives(env, gBackCls, nbk, 1);
            check(env, "UXBack natives");
        }
    }
    jclass tbC = (*env)->FindClass(env, "android/widget/Toolbar");
    jmethodID init = (*env)->GetMethodID(env, tbC, "<init>", "(Landroid/content/Context;)V");
    jobject tb = (*env)->NewObject(env, tbC, init, gActivity);
    jmethodID minH = (*env)->GetMethodID(env, tbC, "setMinimumHeight", "(I)V");
    (*env)->CallVoidMethod(env, tb, minH, 0);
    jmethodID ttc = (*env)->GetMethodID(env, tbC, "setTitleTextColor", "(I)V");
    (*env)->CallVoidMethod(env, tb, ttc, (jint)0xFF1C1B1F);
    jmethodID bg = (*env)->GetMethodID(env, tbC, "setBackgroundColor", "(I)V");
    (*env)->CallVoidMethod(env, tb, bg, (jint)0xFFF2F2F2);
    jmethodID elev = (*env)->GetMethodID(env, tbC, "setElevation", "(F)V");
    (*env)->CallVoidMethod(env, tb, elev, (jfloat)PX(4));
    (void)h;
    int bar = 44; /* UXMetrics.navBarHeightFor(a device): the strip the drawn bar would have used */
    (*env)->CallVoidMethod(env, gWinV[win], gAddView, tb, PX(w), PX(bar));
    (*env)->CallVoidMethod(env, tb, gSetTransX, (jfloat)PX(x));
    (*env)->CallVoidMethod(env, tb, gSetTransY, (jfloat)PX(y));
    memset(&gNav[i], 0, sizeof gNav[i]);
    gNav[i].used = 1;
    gNav[i].handle = win;
    gNav[i].navId = navId;
    gNav[i].toolbar = (*env)->NewGlobalRef(env, tb);
    check(env, "nav attach");
    return (void *)(intptr_t)(i + 1);
}
void ux_and_nav_push(void *token, const char *title, int animated) {
    (void)animated;
    int i = navIndex(token);
    if (i < 0 || gNav[i].depth >= UXA_NAV_DEPTH) return;
    gNav[i].titles[gNav[i].depth++] = strdup(title ? title : "");
    navSync(envNow(), i);
}
static void navDrop(int i) {
    if (gNav[i].depth <= 1) return;
    free(gNav[i].titles[--gNav[i].depth]);
    gNav[i].titles[gNav[i].depth] = NULL;
}
void ux_and_nav_pop(void *token, int animated) {
    (void)animated;
    int i = navIndex(token);
    if (i < 0) return;
    navDrop(i);
    navSync(envNow(), i);
}
/* Up or Back: the user's pop.  The bar follows, then the model is told. */
static void navUserBack(JNIEnv *env, int navId) {
    for (int i = 0; i < UXA_NAV_MAX; i++) {
        if (!gNav[i].used || gNav[i].navId != navId || gNav[i].depth <= 1) continue;
        navDrop(i);
        navSync(env, i);
        if (gNavPopped) gNavPopped(navId);
        return;
    }
}
/* Tests: the bar's title and Up arrow, and a press of Back / Up. */
int ux_and_test_nav_title_is(void *token, const char *want) {
    int i = navIndex(token);
    if (i < 0) return 0;
    JNIEnv *env = envNow();
    jclass tbC = (*env)->GetObjectClass(env, gNav[i].toolbar);
    jmethodID getT = (*env)->GetMethodID(env, tbC, "getTitle", "()Ljava/lang/CharSequence;");
    jobject cs = (*env)->CallObjectMethod(env, gNav[i].toolbar, getT);
    jclass csC = (*env)->FindClass(env, "java/lang/Object");
    jmethodID toS = (*env)->GetMethodID(env, csC, "toString", "()Ljava/lang/String;");
    jstring js = cs ? (jstring)(*env)->CallObjectMethod(env, cs, toS) : NULL;
    const char *got = js ? (*env)->GetStringUTFChars(env, js, NULL) : "";
    int same = strcmp(got, want) == 0;
    if (js) (*env)->ReleaseStringUTFChars(env, js, got);
    return same;
}
int ux_and_test_nav_has_up(void *token) {
    int i = navIndex(token);
    if (i < 0) return 0;
    JNIEnv *env = envNow();
    jclass tbC = (*env)->GetObjectClass(env, gNav[i].toolbar);
    jmethodID getI = (*env)->GetMethodID(env, tbC, "getNavigationIcon", "()Landroid/graphics/drawable/Drawable;");
    return (*env)->CallObjectMethod(env, gNav[i].toolbar, getI) != NULL;
}
int ux_and_test_nav_back_registered(void *token) {
    int i = navIndex(token);
    return i >= 0 && gNav[i].back != NULL;
}
void ux_and_test_nav_press_up(void *token) {
    int i = navIndex(token);
    if (i >= 0) navUserBack(envNow(), gNav[i].navId);
}
/* Tests: the system Back, as the platform delivers it -- the registered callback's onBackInvoked. */
void ux_and_test_nav_system_back(void *token) {
    int i = navIndex(token);
    if (i < 0 || !gNav[i].back) return;
    JNIEnv *env = envNow();
    jmethodID ob = (*env)->GetMethodID(env, gBackCls, "onBackInvoked", "()V");
    (*env)->CallVoidMethod(env, gNav[i].back, ob);
}

/* ── windows ────────────────────────────────────────────────────────────── */
static int gRootAttached;
static void and_reset_slot(JNIEnv *env, int handle);
/* A free handle: a closed window's slot is reused, so a long run (every sheet, popover and compose
 * window takes one) never runs out.  The search goes round from just after the last handle given, so a
 * slot freed a moment ago is the last reused: a late callback for a closed window finds its slot empty
 * rather than another window in it.  0 only when every slot is open at once. */
static int and_free_handle(void) {
    for (int i = 0; i < UXA_MAXW - 1; i++) {
        int h = 1 + (gNextH - 1 + i) % (UXA_MAXW - 1);
        if (!gWinV[h]) { gNextH = h % (UXA_MAXW - 1) + 1; return h; }
    }
    return 0;
}
int ux_and_window_create(int x, int y, int w, int h) {
    int hh = and_free_handle();
    if (hh == 0) {
        __android_log_print(ANDROID_LOG_ERROR, "uxkit", "no free window handle: %d windows are open at once", UXA_MAXW - 1);
        return 0;
    }
    JNIEnv *env = envNow();
    if (!gRootAttached) {
        /* the safe-area shift: windows at y=0 land below the cutout */
        jmethodID setPad = (*env)->GetMethodID(env, gViewCls, "setPadding", "(IIII)V");
        (*env)->CallVoidMethod(env, gRoot, setPad, gInsetL, gInsetT, gInsetR, gInsetB);
        (*env)->CallVoidMethod(env, gActivity, gSetContentView, gRoot);
        if (!check(env, "setContentView(root)")) return 0;
        /* the theme's action bar: UXKit owns the chrome (a window's title is not an app bar) */
        jclass aC = (*env)->GetObjectClass(env, gActivity);
        jmethodID getAB = (*env)->GetMethodID(env, aC, "getActionBar", "()Landroid/app/ActionBar;");
        jobject ab = (*env)->CallObjectMethod(env, gActivity, getAB);
        if (ab) {
            jclass abC = (*env)->GetObjectClass(env, ab);
            (*env)->CallVoidMethod(env, ab, (*env)->GetMethodID(env, abC, "hide", "()V"));
        }
        check(env, "hide action bar");
        /* the status bar's icons: dark on the light palette, light on the dark one (API 30+) */
        and_status_icons(env);
        gRootAttached = 1;
    }
    and_reset_slot(env, hh); /* nothing of a previous window in this slot reaches the new one */
    jobject win = (*env)->NewObject(env, gFrameCls, gFrameInit, gActivity);
    /* a window has the system's ground, as on iOS: white, or dark in night mode (left transparent,
     * the theme's grey showed through every view that does not fill itself) */
    (*env)->CallVoidMethod(env, win, (*env)->GetMethodID(env, gViewCls, "setBackgroundColor", "(I)V"),
                           and_ground());
    (*env)->CallVoidMethod(env, gRoot, gAddView, win, PX(w), PX(h));
    /* the menu button stays above every window */
    if (gMenuBtn) (*env)->CallVoidMethod(env, gMenuBtn, (*env)->GetMethodID(env, gViewCls, "bringToFront", "()V"));
    (*env)->CallVoidMethod(env, win, gSetTransX, (jfloat)PX(x));
    (*env)->CallVoidMethod(env, win, gSetTransY, (jfloat)PX(y));
    gWinV[hh] = (*env)->NewGlobalRef(env, win);
    gWinW[hh] = w; gWinH[hh] = h;
    /* the paint seam: a UXDrawView across the window (id UXA_ID(handle, 0)) */
    jobject area = (*env)->NewObject(env, gDrawCls, gDrawInit, gActivity, UXA_ID(hh, 0));
    (*env)->CallVoidMethod(env, gWinV[hh], gAddView, area, PX(w), PX(h));
    gAccDraw[hh] = (*env)->NewGlobalRef(env, area);
    check(env, "window_create");
    gLive++;
    return hh;
}
void ux_and_window_set_content(int handle, void *fn, void *ud) {
    gContent[handle] = (ux_content_fn)fn; gContentUd[handle] = ud;
}
/* A sheet (UXWindow.openSheet): across the bottom of the screen, half its height (style 1) or all but
 * a strip at the top, over a scrim; the toolkit hears the size, and a tap on the scrim is the close. */
typedef void (*sheet_fn)(int handle, int what); /* what: 0 resized, 1 dismissed by the user */
static sheet_fn gSheetFn;
static int gSheetStyle[UXA_MAXW]; /* 0 not a sheet, else style + 1 */
static jobject gSheetScrim[UXA_MAXW];
void ux_and_set_sheet_hook(void *fn) { gSheetFn = (sheet_fn)fn; }
void ux_and_window_make_sheet(int handle, int parent, int style) {
    (void)parent;
    if (handle > 0 && handle < UXA_MAXW) gSheetStyle[handle] = style + 1;
}
/* The on-screen keyboard (UXBridge.watchIme): how much of the window's foot it covers, px, to the toolkit in
 * its units (uxKeyboardChanged); UXBridge gives the scroll view around the focused field room for it. */
static void (*g_kb_fn)(int) = NULL;
void ux_and_field_focus(int handle, int node);
static void n_ime(JNIEnv *env, jclass c, jint px) {
    (void)env; (void)c;
    if (g_kb_fn) g_kb_fn((int)(px / gDensity + 0.5f));
}
void ux_and_keyboard_watch(void *fn) {
    JNIEnv *env = envNow();
    g_kb_fn = (void (*)(int))fn;
    jmethodID m = (*env)->GetStaticMethodID(env, gBridgeCls, "watchIme", "(Landroid/app/Activity;)V");
    if (m) (*env)->CallStaticVoidMethod(env, gBridgeCls, m, gActivity);
    check(env, "keyboard_watch");
}
/* The room the keyboard's scroll view leaves above it for a window's keyboard bar (UXWindow.setKeyboardBar), dp. */
void ux_and_set_keyboard_bar_height(int dp) {
    JNIEnv *env = envNow();
    jmethodID m = (*env)->GetStaticMethodID(env, gBridgeCls, "imeSetBar", "(Landroid/app/Activity;I)V");
    if (m) (*env)->CallStaticVoidMethod(env, gBridgeCls, m, gActivity, (jint)(dp * gDensity + 0.5f));
    check(env, "keyboard_bar");
}
/* Tests: show the on-screen keyboard for a field (it takes the focus first), and read where things are as
 * "fieldTop fieldEnd keyboardTop pageRoom" in px in the window ("" without a focused view). */
void ux_and_test_show_ime(int handle, int node) {
    if (handle <= 0 || handle >= UXA_MAXW || node < 0 || node >= UXA_MAXN || !gCtl[handle][node]) return;
    ux_and_field_focus(handle, node);
    JNIEnv *env = envNow();
    jclass ctxC = (*env)->FindClass(env, "android/content/Context");
    jobject imm = (*env)->CallObjectMethod(env, gActivity, (*env)->GetMethodID(env, ctxC, "getSystemService", "(Ljava/lang/String;)Ljava/lang/Object;"),
                                           (*env)->NewStringUTF(env, "input_method"));
    jclass immC = (*env)->FindClass(env, "android/view/inputmethod/InputMethodManager");
    if (imm) (*env)->CallBooleanMethod(env, imm, (*env)->GetMethodID(env, immC, "showSoftInput", "(Landroid/view/View;I)Z"), gCtl[handle][node], (jint)0);
    check(env, "show_ime");
}
void ux_and_test_hide_ime(void) {
    JNIEnv *env = envNow();
    jclass ctxC = (*env)->FindClass(env, "android/content/Context");
    jobject imm = (*env)->CallObjectMethod(env, gActivity, (*env)->GetMethodID(env, ctxC, "getSystemService", "(Ljava/lang/String;)Ljava/lang/Object;"),
                                           (*env)->NewStringUTF(env, "input_method"));
    jclass immC = (*env)->FindClass(env, "android/view/inputmethod/InputMethodManager");
    jclass actC = (*env)->GetObjectClass(env, gActivity);
    jobject win = (*env)->CallObjectMethod(env, gActivity, (*env)->GetMethodID(env, actC, "getWindow", "()Landroid/view/Window;"));
    jobject decor = win ? (*env)->CallObjectMethod(env, win, (*env)->GetMethodID(env, (*env)->GetObjectClass(env, win), "getDecorView", "()Landroid/view/View;")) : NULL;
    jobject tok = decor ? (*env)->CallObjectMethod(env, decor, (*env)->GetMethodID(env, gViewCls, "getWindowToken", "()Landroid/os/IBinder;")) : NULL;
    if (imm && tok) (*env)->CallBooleanMethod(env, imm, (*env)->GetMethodID(env, immC, "hideSoftInputFromWindow", "(Landroid/os/IBinder;I)Z"), tok, (jint)0);
    check(env, "hide_ime");
}
int ux_and_test_keyboard(char *out, int cap) {
    if (cap > 0) out[0] = 0;
    JNIEnv *env = envNow();
    jmethodID m = (*env)->GetStaticMethodID(env, gBridgeCls, "imeTest", "(Landroid/app/Activity;)Ljava/lang/String;");
    jstring js = m ? (jstring)(*env)->CallStaticObjectMethod(env, gBridgeCls, m, gActivity) : NULL;
    if (!js) { check(env, "test_keyboard"); return 0; }
    const char *c = (*env)->GetStringUTFChars(env, js, NULL);
    snprintf(out, (size_t)cap, "%s", c ? c : "");
    if (c) (*env)->ReleaseStringUTFChars(env, js, c);
    check(env, "test_keyboard");
    return out[0] != 0;
}
static void n_sheet_dismiss(JNIEnv *env, jclass c, jint handle) {
    (void)env; (void)c;
    if (gSheetFn && handle > 0 && handle < UXA_MAXW && gWinV[handle]) gSheetFn(handle, 1);
}
/* Tests: a sheet as "style w h y" in dp (y its top), or 0 when the window is not one; and a tap on its scrim. */
int ux_and_test_sheet(int handle, char *out, int cap) {
    if (cap > 0) out[0] = 0;
    if (handle <= 0 || handle >= UXA_MAXW || !gWinV[handle] || !gSheetScrim[handle]) return 0;
    JNIEnv *env = envNow();
    jfloat ty = (*env)->CallFloatMethod(env, gWinV[handle], (*env)->GetMethodID(env, gViewCls, "getTranslationY", "()F"));
    snprintf(out, (size_t)cap, "%d %d %d %d", gSheetStyle[handle], gWinW[handle], gWinH[handle], (int)(ty / gDensity + 0.5f));
    return 1;
}
void ux_and_test_sheet_tap_scrim(int handle) {
    if (handle <= 0 || handle >= UXA_MAXW || !gSheetScrim[handle]) return;
    JNIEnv *env = envNow();
    jmethodID m = (*env)->GetStaticMethodID(env, gBridgeCls, "tapScrim", "(Landroid/view/View;)V");
    (*env)->CallStaticVoidMethod(env, gBridgeCls, m, gSheetScrim[handle]);
    check(env, "tapScrim");
}
/* The usable screen changed size (a rotation, a fold, multi-window) without the activity being made
 * again (the manifest says it handles those itself): each window that filled the old screen fills
 * the new one, and the app is told as for a sheet (UXEventResize: it lays its views out again). */
static void screenChanged(JNIEnv *env, int nw, int nh) {
    int ow = gScreenW, oh = gScreenH;
    if (nw <= 0 || nh <= 0 || (nw == ow && nh == oh)) return;
    gScreenW = nw;
    gScreenH = nh;
    /* the insets move with a rotation (the cutout to a side): the root's padding follows them (the
       sizes above are already less the insets: screenNow measures them so) */
    if (gInsetsKnown && gRoot)
        (*env)->CallVoidMethod(env, gRoot, (*env)->GetMethodID(env, gViewCls, "setPadding", "(IIII)V"), gInsetL, gInsetT, gInsetR, gInsetB);
    for (int h = 1; h < UXA_MAXW; h++) {
        if (!gWinV[h] || gSheetStyle[h] || gWinW[h] != ow || gWinH[h] != oh) continue;
        resizeView(env, gWinV[h], PX(nw), PX(nh));
        resizeView(env, gAccDraw[h], PX(nw), PX(nh));
        gWinW[h] = nw;
        gWinH[h] = nh;
        if (gSheetFn) gSheetFn(h, 0);
    }
}
/* For tests: the screen as if it were now w x h (a rotation without the metrics changing). */
void ux_and_test_screen_changed(int w, int h) { screenChanged(envNow(), w, h); }
void ux_and_window_open(int handle, int x, int y, int w, int h) {
    JNIEnv *env = envNow();
    if (gSheetStyle[handle] && !gSheetScrim[handle]) {
        int sw = gScreenW, sh = gSheetStyle[handle] == 2 ? gScreenH / 2 : gScreenH - 24;
        jmethodID m = (*env)->GetStaticMethodID(env, gBridgeCls, "sheet",
            "(Landroid/view/ViewGroup;Landroid/view/View;IIIIF)Landroid/view/View;");
        jobject scrim = (*env)->CallStaticObjectMethod(env, gBridgeCls, m, gRoot, gWinV[handle], handle,
                                                       PX(sw), PX(sh), PX(gScreenH - sh), (jfloat)gDensity);
        if (!check(env, "sheet") || !scrim) return;
        gSheetScrim[handle] = (*env)->NewGlobalRef(env, scrim);
        gWinW[handle] = sw; gWinH[handle] = sh;
        if (gSheetFn) gSheetFn(handle, 0);
        return;
    }
    gWinW[handle] = w; gWinH[handle] = h;
    (*env)->CallVoidMethod(env, gWinV[handle], gSetTransX, (jfloat)PX(x));
    (*env)->CallVoidMethod(env, gWinV[handle], gSetTransY, (jfloat)PX(y));
}
void ux_and_window_front(int handle) {
    JNIEnv *env = envNow();
    if (!gWinV[handle]) return;
    jmethodID bringToFront = (*env)->GetMethodID(env, gViewCls, "bringToFront", "()V");
    (*env)->CallVoidMethod(env, gWinV[handle], bringToFront);
}
/* UXWindow.setPrivate: the activity is one Android window for all of ours, so FLAG_SECURE (no screenshots,
 * nothing in recent apps or on a shared screen) is set while any of ours asks for it, cleared when the last
 * one stops asking or closes. */
static unsigned char gPrivate[UXA_MAXW];
static void and_apply_secure(JNIEnv *env) {
    int any = 0;
    for (int h = 0; h < UXA_MAXW; h++) if (gPrivate[h]) any = 1;
    if (!gActivity) return;
    jclass ac = (*env)->GetObjectClass(env, gActivity);
    jobject w = (*env)->CallObjectMethod(env, gActivity, (*env)->GetMethodID(env, ac, "getWindow", "()Landroid/view/Window;"));
    if (w) {
        jclass wc = (*env)->GetObjectClass(env, w);
        (*env)->CallVoidMethod(env, w, (*env)->GetMethodID(env, wc, any ? "addFlags" : "clearFlags", "(I)V"), (jint)0x2000 /* FLAG_SECURE */);
        (*env)->DeleteLocalRef(env, w);
    }
    check(env, "set_private");
}
int ux_and_window_set_private(int handle, int on) {
    if (handle <= 0 || handle >= UXA_MAXW || !gWinV[handle]) return 0;
    gPrivate[handle] = on ? 1 : 0;
    and_apply_secure(envNow());
    return 1;
}
/* For tests: whether the activity's window has FLAG_SECURE now. */
int ux_and_test_window_secure(void) {
    JNIEnv *env = envNow();
    if (!gActivity) return -1;
    jclass ac = (*env)->GetObjectClass(env, gActivity);
    jobject w = (*env)->CallObjectMethod(env, gActivity, (*env)->GetMethodID(env, ac, "getWindow", "()Landroid/view/Window;"));
    if (!w) return -1;
    jclass wc = (*env)->GetObjectClass(env, w);
    jobject lp = (*env)->CallObjectMethod(env, w, (*env)->GetMethodID(env, wc, "getAttributes", "()Landroid/view/WindowManager$LayoutParams;"));
    jint fl = (*env)->GetIntField(env, lp, (*env)->GetFieldID(env, (*env)->GetObjectClass(env, lp), "flags", "I"));
    (*env)->DeleteLocalRef(env, lp);
    (*env)->DeleteLocalRef(env, w);
    return (fl & 0x2000) ? 1 : 0;
}
void ux_and_window_close(int handle) {
    JNIEnv *env = envNow();
    if (!gWinV[handle]) return;
    if (gPrivate[handle]) { gPrivate[handle] = 0; and_apply_secure(env); }
    if (gSheetScrim[handle]) {
        (*env)->CallVoidMethod(env, gRoot, gRemoveView, gSheetScrim[handle]);
        (*env)->DeleteGlobalRef(env, gSheetScrim[handle]);
        gSheetScrim[handle] = NULL;
    }
    gSheetStyle[handle] = 0;
    (*env)->CallVoidMethod(env, gRoot, gRemoveView, gWinV[handle]);
    (*env)->DeleteGlobalRef(env, gWinV[handle]);
    gWinV[handle] = NULL; gContent[handle] = NULL;
    if (gAccDraw[handle]) { (*env)->DeleteGlobalRef(env, gAccDraw[handle]); gAccDraw[handle] = NULL; }
    for (int n = 0; n < UXA_MAXN; n++) {
        if (gCtl[handle][n]) { (*env)->DeleteGlobalRef(env, gCtl[handle][n]); gCtl[handle][n] = NULL; }
        if (gScroll[handle][n].draw) (*env)->DeleteGlobalRef(env, gScroll[handle][n].draw);
        gScroll[handle][n] = (UXAndScrollRec){0};
        gInDoc[handle][n] = 0;
        if (gSpinAdapter[handle][n]) { (*env)->DeleteGlobalRef(env, gSpinAdapter[handle][n]); gSpinAdapter[handle][n] = NULL; }
        gFieldBuf[handle][n] = NULL;
    }
    gShieldNode[handle] = 0;
    and_reset_slot(env, handle); /* the rest of the slot's state, so the handle can be reused */
    gLive--;
    check(env, "window_close");
}
void ux_and_window_invalidate(int handle) {
    JNIEnv *env = envNow();
    if (gWinV[handle]) (*env)->CallVoidMethod(env, gWinV[handle], gInvalidate);
    if (gAccDraw[handle]) (*env)->CallVoidMethod(env, gAccDraw[handle], gInvalidate);
    for (int n = 1; n < UXA_MAXN; n++) /* the scroll documents are surfaces too */
        if (gScroll[handle][n].draw) (*env)->CallVoidMethod(env, gScroll[handle][n].draw, gInvalidate);
}
void ux_and_content_geometry(int handle, int *w, int *h) { *w = gWinW[handle]; *h = gWinH[handle]; }
/* The window's content as it is on screen, region (x, y, w, h) in dp, into out as w * h opaque
 * 0xAARRGGBB words: UXBridge.snapshot draws the window's FrameLayout, every view on it, into a bitmap
 * at one pixel a dp, laying it out first at the window's size if it has had no layout pass yet. */
int ux_and_window_snapshot(int handle, int x, int y, int w, int h, uint32_t *out) {
    if (handle <= 0 || handle >= UXA_MAXW || !gWinV[handle] || w <= 0 || h <= 0 || !out) return 0;
    JNIEnv *env = envNow();
    jmethodID m = (*env)->GetStaticMethodID(env, gBridgeCls, "snapshot", "(Landroid/view/View;IIIIFII)[I");
    if (!check(env, "snapshot method") || !m) return 0;
    jintArray px = (jintArray)(*env)->CallStaticObjectMethod(env, gBridgeCls, m, gWinV[handle], x, y, w, h, (jfloat)gDensity,
        (jint)(gWinW[handle] * gDensity + 0.5f), (jint)(gWinH[handle] * gDensity + 0.5f));
    if (!check(env, "snapshot") || !px) return 0;
    (*env)->GetIntArrayRegion(env, px, 0, w * h, (jint *)out);
    (*env)->DeleteLocalRef(env, px);
    for (int i = 0; i < w * h; i++) out[i] |= 0xFF000000u;
    return 1;
}
int ux_and_native_count(void) { return gLive; }

/* ── native controls (button + label this slice; the set grows) ─────────── */
/* A label's or button's text (both TextViews), set only when it differs: setText relays the view out. */
void ux_and_set_control_text(int handle, int node, const char *text) {
    if (handle <= 0 || handle >= UXA_MAXW || node < 0 || node >= UXA_MAXN || !gCtl[handle][node] || !text) return;
    JNIEnv *env = envNow();
    jobject v = gCtl[handle][node];
    if (!(*env)->IsInstanceOf(env, v, gLabelCls)) return;
    jclass tvC = gLabelCls;
    jobject cs = (*env)->CallObjectMethod(env, v, (*env)->GetMethodID(env, tvC, "getText", "()Ljava/lang/CharSequence;"));
    int same = 0;
    if (cs) {
        jclass oC = (*env)->FindClass(env, "java/lang/Object");
        jstring js = (jstring)(*env)->CallObjectMethod(env, cs, (*env)->GetMethodID(env, oC, "toString", "()Ljava/lang/String;"));
        if (js) {
            const char *c = (*env)->GetStringUTFChars(env, js, NULL);
            same = c && strcmp(c, text) == 0;
            if (c) (*env)->ReleaseStringUTFChars(env, js, c);
            (*env)->DeleteLocalRef(env, js);
        }
        (*env)->DeleteLocalRef(env, oC);
        (*env)->DeleteLocalRef(env, cs);
    }
    if (!same) {
        jstring s = (*env)->NewStringUTF(env, text);
        (*env)->CallVoidMethod(env, v, gLabelSetText, s);
        (*env)->DeleteLocalRef(env, s);
    }
    check(env, "set_control_text");
}
/* The user's preferred languages, most preferred first, as comma-separated BCP 47 tags
   (LocaleList.getDefault().toLanguageTags()); its length, 0 when Android says nothing. */
int ux_and_languages(char *out, int cap) {
    if (!out || cap <= 0) return 0;
    out[0] = 0;
    JNIEnv *env = envNow();
    jclass ll = (*env)->FindClass(env, "android/os/LocaleList");
    if (!ll) { (*env)->ExceptionClear(env); return 0; }
    jobject list = (*env)->CallStaticObjectMethod(env, ll, (*env)->GetStaticMethodID(env, ll, "getDefault", "()Landroid/os/LocaleList;"));
    int n = 0;
    if (list) {
        jstring js = (jstring)(*env)->CallObjectMethod(env, list, (*env)->GetMethodID(env, ll, "toLanguageTags", "()Ljava/lang/String;"));
        if (js) {
            const char *c = (*env)->GetStringUTFChars(env, js, NULL);
            if (c) { snprintf(out, (size_t)cap, "%s", c); n = (int)strlen(out); (*env)->ReleaseStringUTFChars(env, js, c); }
            (*env)->DeleteLocalRef(env, js);
        }
        (*env)->DeleteLocalRef(env, list);
    }
    (*env)->DeleteLocalRef(env, ll);
    check(env, "languages");
    return n;
}
/* For tests: a label's or button's text as Android has it (its length; -1: no TextView there). */
int ux_and_test_control_text(int handle, int node, char *out, int cap) {
    if (out && cap > 0) out[0] = 0;
    if (handle <= 0 || handle >= UXA_MAXW || node < 0 || node >= UXA_MAXN || !gCtl[handle][node] || !out || cap <= 0) return -1;
    JNIEnv *env = envNow();
    jobject v = gCtl[handle][node];
    if (!(*env)->IsInstanceOf(env, v, gLabelCls)) return -1;
    jobject cs = (*env)->CallObjectMethod(env, v, (*env)->GetMethodID(env, gLabelCls, "getText", "()Ljava/lang/CharSequence;"));
    if (!cs) return 0;
    jclass oC = (*env)->FindClass(env, "java/lang/Object");
    jstring js = (jstring)(*env)->CallObjectMethod(env, cs, (*env)->GetMethodID(env, oC, "toString", "()Ljava/lang/String;"));
    int n = 0;
    if (js) {
        const char *c = (*env)->GetStringUTFChars(env, js, NULL);
        if (c) { snprintf(out, (size_t)cap, "%s", c); n = (int)strlen(out); (*env)->ReleaseStringUTFChars(env, js, c); }
        (*env)->DeleteLocalRef(env, js);
    }
    (*env)->DeleteLocalRef(env, oC);
    (*env)->DeleteLocalRef(env, cs);
    return n;
}
int ux_and_has_control(int handle, int node) {
    return handle > 0 && handle < UXA_MAXW && node >= 0 && node < UXA_MAXN
        && gCtl[handle][node] != NULL;
}
static void place(JNIEnv *env, int handle, int node, jobject v, int x, int y, int w, int h) {
    if (handle <= 0 || handle >= UXA_MAXW || !gWinV[handle]) return; /* no window (a closed one): nowhere to put it */
    (*env)->CallVoidMethod(env, gWinV[handle], gAddView, v, PX(w), PX(h));
    (*env)->CallVoidMethod(env, v, gSetTransX, (jfloat)PX(x));
    (*env)->CallVoidMethod(env, v, gSetTransY, (jfloat)PX(y));
    gCtl[handle][node] = (*env)->NewGlobalRef(env, v);
}
void ux_and_make_button(int handle, int node, int x, int y, int w, int h, const char *title) {
    if (!UX_NODE_OK(handle, node)) return;
    JNIEnv *env = envNow();
    jobject b = (*env)->NewObject(env, gBtnCls, gBtnInit, gActivity);
    (*env)->CallVoidMethod(env, b, gBtnSetText, (*env)->NewStringUTF(env, title));
    /* the platform's 48dp minimum fights the toolkit's cell heights: drop
     * the minimums and padding so the EXACT frame wins (text stays centred) */
    jmethodID minH = (*env)->GetMethodID(env, gBtnCls, "setMinHeight", "(I)V");
    jmethodID minMH = (*env)->GetMethodID(env, gBtnCls, "setMinimumHeight", "(I)V");
    jmethodID pad = (*env)->GetMethodID(env, gBtnCls, "setPadding", "(IIII)V");
    (*env)->CallVoidMethod(env, b, minH, 0);
    (*env)->CallVoidMethod(env, b, minMH, 0);
    (*env)->CallVoidMethod(env, b, pad, 0, 0, 0, 0);
    jobject br = (*env)->NewObject(env, gBridgeCls, gBridgeInit, UXA_ID(handle, node));
    (*env)->CallVoidMethod(env, b, gSetOnClick, br);
    place(env, handle, node, b, x, y, w, h);
    check(env, "make_button");
}
/* UXButton.setQuiet: a text button (Material's borderless one): no background, its words in the theme's
 * accent colour, as they are written (not capitals). */
void ux_and_button_set_quiet(int handle, int node, int on) {
    if (!UX_NODE_OK(handle, node) || !gCtl[handle][node] || !on) return;
    JNIEnv *env = envNow();
    jobject b = gCtl[handle][node];
    jclass vC = (*env)->FindClass(env, "android/view/View");
    jclass tvC = (*env)->FindClass(env, "android/widget/TextView");
    (*env)->CallVoidMethod(env, b, (*env)->GetMethodID(env, vC, "setBackground", "(Landroid/graphics/drawable/Drawable;)V"), (jobject)NULL);
    (*env)->CallVoidMethod(env, b, (*env)->GetMethodID(env, tvC, "setAllCaps", "(Z)V"), (jboolean)0);
    jclass tvalC = (*env)->FindClass(env, "android/util/TypedValue");
    jobject tv = (*env)->NewObject(env, tvalC, (*env)->GetMethodID(env, tvalC, "<init>", "()V"));
    jclass ctxC = (*env)->FindClass(env, "android/content/Context");
    jobject theme = (*env)->CallObjectMethod(env, gActivity, (*env)->GetMethodID(env, ctxC, "getTheme", "()Landroid/content/res/Resources$Theme;"));
    jclass thC = (*env)->GetObjectClass(env, theme);
    jboolean got = (*env)->CallBooleanMethod(env, theme, (*env)->GetMethodID(env, thC, "resolveAttribute", "(ILandroid/util/TypedValue;Z)Z"),
                                             (jint)0x01010435 /* android.R.attr.colorAccent */, tv, (jboolean)1);
    if (got) {
        jint c = (*env)->GetIntField(env, tv, (*env)->GetFieldID(env, tvalC, "data", "I"));
        (*env)->CallVoidMethod(env, b, (*env)->GetMethodID(env, tvC, "setTextColor", "(I)V"), c);
    }
    check(env, "button_set_quiet");
}
/* For tests: 1 a quiet button (no background), 0 a filled one, -1 no button. */
int ux_and_test_button_quiet(int handle, int node) {
    if (!UX_NODE_OK(handle, node) || !gCtl[handle][node]) return -1;
    JNIEnv *env = envNow();
    jclass vC = (*env)->FindClass(env, "android/view/View");
    jobject bg = (*env)->CallObjectMethod(env, gCtl[handle][node], (*env)->GetMethodID(env, vC, "getBackground", "()Landroid/graphics/drawable/Drawable;"));
    return bg ? 0 : 1;
}
/* ── the app's menus: UXMenuButton, an overflow button at the top right ── */
void ux_and_set_menu_pick(void *fn) { gMenuPick = (menu_pick_fn)fn; }
/* the button rides on the root, above every window, at the top right of the safe area */
static void menuButtonEnsure(JNIEnv *env) {
    if (gMenuBtn || !gRoot) return;
    jobject b = (*env)->NewObject(env, gMenuCls, (*env)->GetMethodID(env, gMenuCls, "<init>",
                                  "(Landroid/content/Context;)V"), gActivity);
    if (!check(env, "menu button") || !b) return;
    jclass flpC = (*env)->FindClass(env, "android/widget/FrameLayout$LayoutParams");
    jobject lp = (*env)->NewObject(env, flpC, (*env)->GetMethodID(env, flpC, "<init>", "(III)V"),
                                   PX(48), PX(48), 0x30 | 0x05 /* Gravity.TOP | RIGHT */);
    jmethodID addV = (*env)->GetMethodID(env, (*env)->FindClass(env, "android/view/ViewGroup"),
                                         "addView", "(Landroid/view/View;Landroid/view/ViewGroup$LayoutParams;)V");
    (*env)->CallVoidMethod(env, gRoot, addV, b, lp);
    gMenuBtn = (*env)->NewGlobalRef(env, b);
    check(env, "menu button add");
}
void ux_and_menu_set(const char *enc) {
    JNIEnv *env = envNow();
    menuButtonEnsure(env);
    if (!gMenuBtn) return;
    (*env)->CallVoidMethod(env, gMenuBtn, (*env)->GetMethodID(env, gMenuCls, "set", "(Ljava/lang/String;)V"),
                           (*env)->NewStringUTF(env, enc ? enc : ""));
    jmethodID bring = (*env)->GetMethodID(env, gViewCls, "bringToFront", "()V");
    (*env)->CallVoidMethod(env, gMenuBtn, bring);
    check(env, "menu set");
}
void ux_and_menu_state(int t, int j, int what, int on) {
    if (!gMenuBtn) return;
    JNIEnv *env = envNow();
    (*env)->CallVoidMethod(env, gMenuBtn, (*env)->GetMethodID(env, gMenuCls, "state", "(IIIZ)V"), t, j, what, (jboolean)(on != 0));
    check(env, "menu state");
}
/* tests: the titles the button carries, a title's text, an item's state (1 there, 2 checked, 4 disabled) */
int ux_and_test_menu_shown(void) {
    if (!gMenuBtn) return 0;
    JNIEnv *env = envNow();
    return (*env)->CallIntMethod(env, gMenuBtn, (*env)->GetMethodID(env, gMenuCls, "titleCount", "()I"));
}
int ux_and_test_menu_title_is(int t, const char *want) {
    if (!gMenuBtn) return 0;
    JNIEnv *env = envNow();
    jstring s = (*env)->CallObjectMethod(env, gMenuBtn, (*env)->GetMethodID(env, gMenuCls, "title", "(I)Ljava/lang/String;"), t);
    const char *u = (*env)->GetStringUTFChars(env, s, NULL);
    int ok = strcmp(u, want) == 0;
    (*env)->ReleaseStringUTFChars(env, s, u);
    return ok;
}
int ux_and_test_menu_item(int t, int j) {
    if (!gMenuBtn) return 0;
    JNIEnv *env = envNow();
    return (*env)->CallIntMethod(env, gMenuBtn, (*env)->GetMethodID(env, gMenuCls, "item", "(II)I"), t, j);
}

/* tests: where item j of title t is ("Message>Snooze>More"), into out; 1 if it is there */
int ux_and_test_menu_where(int t, int j, char *out, int cap) {
    if (cap > 0) out[0] = 0;
    if (!gMenuBtn) return 0;
    JNIEnv *env = envNow();
    jstring s = (*env)->CallObjectMethod(env, gMenuBtn, (*env)->GetMethodID(env, gMenuCls, "where", "(II)Ljava/lang/String;"), t, j);
    const char *u = (*env)->GetStringUTFChars(env, s, NULL);
    snprintf(out, (size_t)cap, "%s", u);
    int ok = u[0] != 0;
    (*env)->ReleaseStringUTFChars(env, s, u);
    return ok;
}
/* tests: open the submenu whose entry is item j of title t, as its pick does; its entry count, or -1 */
int ux_and_test_menu_open_sub(int t, int j) {
    if (!gMenuBtn) return -1;
    JNIEnv *env = envNow();
    int n = (*env)->CallIntMethod(env, gMenuBtn, (*env)->GetMethodID(env, gMenuCls, "openSub", "(II)I"), t, j);
    check(env, "menu open sub");
    return n;
}
/* tests: dismiss the menu the button shows */
void ux_and_test_menu_dismiss(void) {
    if (!gMenuBtn) return;
    JNIEnv *env = envNow();
    jfieldID f = (*env)->GetFieldID(env, gMenuCls, "shown", "Landroid/widget/PopupMenu;");
    jobject pm = (*env)->GetObjectField(env, gMenuBtn, f);
    if (pm) {
        jclass pc = (*env)->GetObjectClass(env, pm);
        (*env)->CallVoidMethod(env, pm, (*env)->GetMethodID(env, pc, "dismiss", "()V"));
        check(env, "menu dismiss");
    }
}

/* ── the native table: UXTable (a ListView under a header of titles) ─── */
void ux_and_set_table_hooks(void *rows, void *cell, void *cols, void *title, void *width,
                            void *multi, void *selset) {
    gTblRows = (tbl_rows_fn)rows;
    gTblCell = (tbl_cell_fn)cell;
    gTblCols = (tbl_cols_fn)cols;
    gTblTitle = (tbl_title_fn)title;
    gTblWidth = (tbl_width_fn)width;
    gTblMulti = (tbl_multi_fn)multi;
    gTblSelSet = (tbl_selset_fn)selset;
}
void ux_and_set_outline_hooks(void *level, void *disclosure, void *toggle) {
    gTblLevel = (tbl_rowint_fn)level;
    gTblDisclosure = (tbl_rowint_fn)disclosure;
    gTblToggle = (tbl_toggle_fn)toggle;
}
void ux_and_set_sourcelist_hooks(void *isSourceList, void *badge, void *group, void *icon) {
    gTblIsSL = (tbl_peerint_fn)isSourceList;
    gTblBadge = (tbl_rowstr_fn)badge;
    gTblGroup = (tbl_rowint_fn)group;
    gTblIcon = (tbl_rowstr_fn)icon;
}
/* For the tests: a cell as "draw" or its text, a row's height (dp), a self-drawn cell's pixel. */
int ux_and_test_table_cell(int handle, int node, int row, int col, char *out, int cap) {
    if (cap > 0) out[0] = 0;
    if (handle <= 0 || handle >= UXA_MAXW || node < 0 || node >= UXA_MAXN || !gCtl[handle][node]) return 0;
    JNIEnv *env = envNow();
    jmethodID m = (*env)->GetMethodID(env, gTableCls, "cellShows", "(II)Ljava/lang/String;");
    jstring s = (jstring)(*env)->CallObjectMethod(env, gCtl[handle][node], m, row, col);
    if (!check(env, "cellShows") || !s) return 0;
    const char *u = (*env)->GetStringUTFChars(env, s, NULL);
    snprintf(out, (size_t)cap, "%s", u ? u : "");
    (*env)->ReleaseStringUTFChars(env, s, u);
    return 1;
}
int ux_and_test_table_row_height(int handle, int node, int row) {
    if (handle <= 0 || handle >= UXA_MAXW || node < 0 || node >= UXA_MAXN || !gCtl[handle][node]) return -1;
    JNIEnv *env = envNow();
    jmethodID m = (*env)->GetMethodID(env, gTableCls, "rowHeightDp", "(I)I");
    jint h = (*env)->CallIntMethod(env, gCtl[handle][node], m, row);
    return check(env, "rowHeightDp") ? h : -1;
}
int ux_and_test_table_cell_pixel(int handle, int node, int row, int col, int x, int y) {
    if (handle <= 0 || handle >= UXA_MAXW || node < 0 || node >= UXA_MAXN || !gCtl[handle][node]) return -1;
    JNIEnv *env = envNow();
    jmethodID m = (*env)->GetMethodID(env, gTableCls, "cellPixel", "(IIII)I");
    jint px = (*env)->CallIntMethod(env, gCtl[handle][node], m, row, col, x, y);
    return check(env, "cellPixel") ? px : -1;
}
/* For the tests: a source-list row as "group selectable title|badge|image". */
int ux_and_test_sourcelist_row(int handle, int node, int row, char *out, int cap) {
    if (cap > 0) out[0] = 0;
    if (handle <= 0 || handle >= UXA_MAXW || node < 0 || node >= UXA_MAXN || !gCtl[handle][node]) return 0;
    JNIEnv *env = envNow();
    jmethodID m = (*env)->GetMethodID(env, gTableCls, "sourceListRow", "(I)Ljava/lang/String;");
    if (!check(env, "sourceListRow") || !m) return 0;
    jstring s = (jstring)(*env)->CallObjectMethod(env, gCtl[handle][node], m, row);
    if (!check(env, "sourceListRow call") || !s) return 0;
    const char *u = (*env)->GetStringUTFChars(env, s, NULL);
    snprintf(out, (size_t)cap, "%s", u ? u : "");
    (*env)->ReleaseStringUTFChars(env, s, u);
    return 1;
}
void ux_and_make_table(int handle, int node, int x, int y, int w, int h, void *peer, int outline) {
    if (handle <= 0 || handle >= UXA_MAXW || node < 0 || node >= UXA_MAXN) return;
    JNIEnv *env = envNow();
    gTblPeer[handle][node] = peer;
    jmethodID init = (*env)->GetMethodID(env, gTableCls, "<init>", "(Landroid/content/Context;IZZ)V");
    jobject t = (*env)->NewObject(env, gTableCls, init, gActivity, UXA_ID(handle, node),
                                  (jboolean)(gTblMulti && gTblMulti(peer) != 0), (jboolean)(outline != 0));
    if (!check(env, "make_table") || !t) return;
    place(env, handle, node, t, x, y, w, h);
}
static jobject tableAt(int handle, int node) {
    return ux_and_has_control(handle, node) && gTblPeer[handle][node] ? gCtl[handle][node] : NULL;
}
/* Pull to refresh on a table: turn the gesture on, start or stop the spinner; for the tests, its
 * state (-1 none, 1 idle, 2 spinning) and a pull. */
void ux_and_table_attach_refresh(int handle, int node) {
    if (!UX_NODE_OK(handle, node)) return;
    jobject t = tableAt(handle, node);
    if (!t) return;
    JNIEnv *env = envNow();
    (*env)->CallVoidMethod(env, t, (*env)->GetMethodID(env, gTableCls, "setRefreshEnabled", "(Z)V"), (jboolean)1);
    check(env, "setRefreshEnabled");
}
void ux_and_table_set_refreshing(int handle, int node, int on) {
    if (!UX_NODE_OK(handle, node)) return;
    jobject t = tableAt(handle, node);
    if (!t) return;
    JNIEnv *env = envNow();
    (*env)->CallVoidMethod(env, t, (*env)->GetMethodID(env, gTableCls, "setRefreshing", "(Z)V"), (jboolean)(on != 0));
    check(env, "setRefreshing");
}
int ux_and_test_table_refresh_state(int handle, int node) {
    if (!UX_NODE_OK(handle, node)) return 0;
    jobject t = tableAt(handle, node);
    if (!t) return -1;
    JNIEnv *env = envNow();
    jint r = (*env)->CallIntMethod(env, t, (*env)->GetMethodID(env, gTableCls, "refreshState", "()I"));
    return check(env, "refreshState") ? r : -1;
}
void ux_and_test_table_pull(int handle, int node) {
    if (!UX_NODE_OK(handle, node)) return;
    jobject t = tableAt(handle, node);
    if (!t) return;
    JNIEnv *env = envNow();
    (*env)->CallVoidMethod(env, t, (*env)->GetMethodID(env, gTableCls, "testPull", "()V"));
    check(env, "testPull");
}
/* The table's ListView, whose choice mode is the native "multiple" (UXTable.list). */
static jobject tableList(JNIEnv *env, jobject t) {
    jfieldID f = (*env)->GetFieldID(env, gTableCls, "list", "Landroid/widget/ListView;");
    if (!f) { (*env)->ExceptionClear(env); return NULL; }
    return (*env)->GetObjectField(env, t, f);
}
void ux_and_table_reload(int handle, int node) {
    if (!UX_NODE_OK(handle, node)) return;
    jobject t = tableAt(handle, node);
    if (!t) return;
    JNIEnv *env = envNow();
    /* allowsMultipleSelection set (or cleared) since the table was made: the list's choice mode */
    jobject list = tableList(env, t);
    if (list) {
        jclass lc = (*env)->GetObjectClass(env, list);
        jint want = (gTblMulti && gTblMulti(gTblPeer[handle][node]) != 0) ? 2 : 1; /* CHOICE_MODE_MULTIPLE, _SINGLE */
        jint have = (*env)->CallIntMethod(env, list, (*env)->GetMethodID(env, lc, "getChoiceMode", "()I"));
        if (have != want)
            (*env)->CallVoidMethod(env, list, (*env)->GetMethodID(env, lc, "setChoiceMode", "(I)V"), want);
        (*env)->DeleteLocalRef(env, lc);
        (*env)->DeleteLocalRef(env, list);
        check(env, "table_multi");
    }
    (*env)->CallVoidMethod(env, t, (*env)->GetMethodID(env, gTableCls, "reload", "()V"));
    check(env, "table_reload");
}
/* For tests: whether the native table lets several rows be selected (-1: none there). */
int ux_and_test_table_multi(int handle, int node) {
    if (!UX_NODE_OK(handle, node)) return 0;
    jobject t = tableAt(handle, node);
    if (!t) return -1;
    JNIEnv *env = envNow();
    jobject list = tableList(env, t);
    if (!list) return -1;
    jclass lc = (*env)->GetObjectClass(env, list);
    jint m = (*env)->CallIntMethod(env, list, (*env)->GetMethodID(env, lc, "getChoiceMode", "()I"));
    (*env)->DeleteLocalRef(env, lc);
    (*env)->DeleteLocalRef(env, list);
    check(env, "test_table_multi");
    return m == 2 ? 1 : 0;
}
void ux_and_table_scroll_to(int handle, int node, int row) {
    if (!UX_NODE_OK(handle, node)) return;
    jobject t = tableAt(handle, node);
    if (!t) return;
    JNIEnv *env = envNow();
    (*env)->CallVoidMethod(env, t, (*env)->GetMethodID(env, gTableCls, "scrollToRow", "(I)V"), (jint)row);
    check(env, "table_scroll_to");
}
/* tests: the rows shown whole (first, last); a key at the list as a hardware keyboard delivers it; the
   list's own checked row */
void ux_and_test_table_visible_rows(int handle, int node, int *first, int *last) {
    if (!UX_NODE_OK(handle, node)) return;
    *first = *last = -1;
    jobject t = tableAt(handle, node);
    if (!t) return;
    JNIEnv *env = envNow();
    jint v = (*env)->CallIntMethod(env, t, (*env)->GetMethodID(env, gTableCls, "testVisibleRows", "()I"));
    if (!check(env, "testVisibleRows") || v < 0) return;
    *first = (int)(v >> 16);
    *last = (int)(v & 0xFFFF);
}
int ux_and_test_table_key(int handle, int node, int code, int meta) {
    if (!UX_NODE_OK(handle, node)) return 0;
    jobject t = tableAt(handle, node);
    if (!t) return 0;
    JNIEnv *env = envNow();
    jint r = (*env)->CallIntMethod(env, t, (*env)->GetMethodID(env, gTableCls, "testTableKey", "(II)I"), (jint)code, (jint)meta);
    return check(env, "testTableKey") ? (int)r : 0;
}
int ux_and_test_table_checked(int handle, int node) {
    if (!UX_NODE_OK(handle, node)) return 0;
    jobject t = tableAt(handle, node);
    if (!t) return -2;
    JNIEnv *env = envNow();
    jint r = (*env)->CallIntMethod(env, t, (*env)->GetMethodID(env, gTableCls, "testCheckedRow", "()I"));
    return check(env, "testCheckedRow") ? (int)r : -2;
}
void ux_and_table_select(int handle, int node, int *rows, int n) {
    if (!UX_NODE_OK(handle, node)) return;
    jobject t = tableAt(handle, node);
    if (!t) return;
    JNIEnv *env = envNow();
    jintArray a = (*env)->NewIntArray(env, n);
    (*env)->SetIntArrayRegion(env, a, 0, n, (const jint *)rows);
    (*env)->CallVoidMethod(env, t, (*env)->GetMethodID(env, gTableCls, "select", "([I)V"), a);
    (*env)->DeleteLocalRef(env, a);
    check(env, "table_select");
}
/* tests: the list's row count, a row's checked state, a cell's text as its view shows it, a tap */
int ux_and_test_table_rows(int handle, int node) {
    if (!UX_NODE_OK(handle, node)) return 0;
    jobject t = tableAt(handle, node);
    if (!t) return -1;
    JNIEnv *env = envNow();
    return (*env)->CallIntMethod(env, t, (*env)->GetMethodID(env, gTableCls, "rowCount", "()I"));
}
int ux_and_test_table_selected(int handle, int node, int row) {
    if (!UX_NODE_OK(handle, node)) return 0;
    jobject t = tableAt(handle, node);
    if (!t) return 0;
    JNIEnv *env = envNow();
    return (*env)->CallBooleanMethod(env, t, (*env)->GetMethodID(env, gTableCls, "isSelected", "(I)Z"), row) ? 1 : 0;
}
int ux_and_test_table_cell_is(int handle, int node, int row, int col, const char *want) {
    if (!UX_NODE_OK(handle, node)) return 0;
    jobject t = tableAt(handle, node);
    if (!t) return 0;
    JNIEnv *env = envNow();
    jstring s = (*env)->CallObjectMethod(env, t, (*env)->GetMethodID(env, gTableCls, "cellText",
                                         "(II)Ljava/lang/String;"), row, col);
    if (!s) return 0;
    const char *u = (*env)->GetStringUTFChars(env, s, NULL);
    int ok = strcmp(u, want) == 0;
    (*env)->ReleaseStringUTFChars(env, s, u);
    return ok;
}
int ux_and_test_table_shown(int handle, int node) {
    if (!UX_NODE_OK(handle, node)) return 0;
    jobject t = tableAt(handle, node);
    if (!t) return -1;
    JNIEnv *env = envNow();
    return (*env)->CallIntMethod(env, t, (*env)->GetMethodID(env, gTableCls, "shownRows", "()I"));
}
void ux_and_test_table_row_at(int handle, int node, int row, int *x, int *y) {
    if (!UX_NODE_OK(handle, node)) return;
    jobject t = tableAt(handle, node);
    *x = *y = -1;
    if (!t) return;
    JNIEnv *env = envNow();
    *x = (*env)->CallIntMethod(env, t, (*env)->GetMethodID(env, gTableCls, "rowScreenX", "(I)I"), row);
    *y = (*env)->CallIntMethod(env, t, (*env)->GetMethodID(env, gTableCls, "rowScreenY", "(I)I"), row);
    check(env, "table_row_at");
}
/* tests: an outline row's arrow (0 none, 1 closed, 2 open), its indent in dp, where its arrow is */
int ux_and_test_table_chevron(int handle, int node, int row) {
    if (!UX_NODE_OK(handle, node)) return 0;
    jobject t = tableAt(handle, node);
    if (!t) return -1;
    JNIEnv *env = envNow();
    jstring s = (*env)->CallObjectMethod(env, t, (*env)->GetMethodID(env, gTableCls, "arrowText", "(I)Ljava/lang/String;"), row);
    const char *u = (*env)->GetStringUTFChars(env, s, NULL);
    int r = u[0] == 0 ? 0 : (strcmp(u, "\xE2\x96\xBE") == 0 ? 2 : 1);
    (*env)->ReleaseStringUTFChars(env, s, u);
    return r;
}
int ux_and_test_table_indent(int handle, int node, int row) {
    if (!UX_NODE_OK(handle, node)) return 0;
    jobject t = tableAt(handle, node);
    if (!t) return -1;
    JNIEnv *env = envNow();
    return (*env)->CallIntMethod(env, t, (*env)->GetMethodID(env, gTableCls, "indentDp", "(I)I"), row);
}
void ux_and_test_table_arrow_at(int handle, int node, int row, int *x, int *y) {
    if (!UX_NODE_OK(handle, node)) return;
    jobject t = tableAt(handle, node);
    *x = *y = -1;
    if (!t) return;
    JNIEnv *env = envNow();
    *x = (*env)->CallIntMethod(env, t, (*env)->GetMethodID(env, gTableCls, "arrowScreenX", "(I)I"), row);
    *y = (*env)->CallIntMethod(env, t, (*env)->GetMethodID(env, gTableCls, "arrowScreenY", "(I)I"), row);
    check(env, "table_arrow_at");
}
void ux_and_test_table_tap(int handle, int node, int row) {
    if (!UX_NODE_OK(handle, node)) return;
    jobject t = tableAt(handle, node);
    if (!t) return;
    JNIEnv *env = envNow();
    (*env)->CallVoidMethod(env, t, (*env)->GetMethodID(env, gTableCls, "tap", "(I)V"), row);
    check(env, "table_tap");
}
static int gLabelStyleSet[UXA_MAXW][UXA_MAXN]; /* a label's style as last set, + 1 (0 = never): set only on a change */
void ux_and_make_label(int handle, int node, int x, int y, int w, int h, const char *text) {
    if (!UX_NODE_OK(handle, node)) return;
    JNIEnv *env = envNow();
    jobject l = (*env)->NewObject(env, gLabelCls, gLabelInit, gActivity);
    (*env)->CallVoidMethod(env, l, gLabelSetText, (*env)->NewStringUTF(env, text));
    /* a bare TextView takes the theme's secondary (grey) text colour, which reads as disabled; a
     * label is the primary on-surface colour, as the bridge's other text */
    (*env)->CallVoidMethod(env, l, (*env)->GetMethodID(env, gLabelCls, "setTextColor", "(I)V"), (jint)0xFF1C1B1F);
    place(env, handle, node, l, x, y, w, h);
    check(env, "make_label");
    if (handle >= 0 && handle < UXA_MAXW && node >= 0 && node < UXA_MAXN) gLabelStyleSet[handle][node] = 0;
}
/* A label's wrapping and text style (UXLabel.setWraps / setTextStyle, UX_TEXT_*: 0 body, 1 title,
 * 2 headline, 3 caption): word-wrapped on as many lines as it needs, or one line ending "..."; the
 * Material type scale's size (title 22sp, headline 16sp bold, body 14sp, caption 12sp). */
/* ── accessibility (UXView.setAccessibility*, UXWindow.syncAccessibility) ─────────────────────────
 * A native widget takes its item's label (its content description), hint and role (UXBridge
 * .accControl); the drawn items of a pass go to the window's draw view in one call, as its virtual
 * views (UXDrawView.accSet).  Frames are dp here, px there. */
#define UXA_ACC_MAX 256
static int gAccN;
static int gAccRect[UXA_ACC_MAX * 5];
static char *gAccText[UXA_ACC_MAX * 4];
static char *acc_dup(const char *s) { return s ? strdup(s) : NULL; }
static jstring acc_js(JNIEnv *env, const char *s) { return s ? (*env)->NewStringUTF(env, s) : NULL; }
void ux_and_acc_control(int handle, int node, int role, const char *label, const char *hint, const char *value) {
    (void)value;
    if (handle < 0 || handle >= UXA_MAXW || node < 0 || node >= UXA_MAXN || !gCtl[handle][node]) return;
    JNIEnv *env = envNow();
    jmethodID m = (*env)->GetStaticMethodID(env, gBridgeCls, "accControl", "(Landroid/view/View;Ljava/lang/String;Ljava/lang/String;I)V");
    jstring jl = acc_js(env, label), jh = acc_js(env, hint);
    (*env)->CallStaticVoidMethod(env, gBridgeCls, m, gCtl[handle][node], jl, jh, (jint)role);
    if (jl) (*env)->DeleteLocalRef(env, jl);
    if (jh) (*env)->DeleteLocalRef(env, jh);
    check(env, "acc_control");
}
/* ── tooltips (UXViewDriver.toolTipsSync) ─────────────────────────────────────────────────────────────
 * A node with a native view gets the view's own tooltip text (View.setTooltipText, shown on a mouse
 * hover or a long press); replaced as a set each time the window's tooltips change.  Drawn views get
 * none here: the drawing view is one View, with one tooltip. */
static char gTipCtl[UXA_MAXW][UXA_MAXN];
static void tip_set(JNIEnv *env, jobject v, const char *text) {
    jclass vc = (*env)->FindClass(env, "android/view/View");
    jstring js = text ? (*env)->NewStringUTF(env, text) : NULL;
    (*env)->CallVoidMethod(env, v, (*env)->GetMethodID(env, vc, "setTooltipText", "(Ljava/lang/CharSequence;)V"), js);
    if (js) (*env)->DeleteLocalRef(env, js);
    (*env)->DeleteLocalRef(env, vc);
    check(env, "tooltip");
}
void ux_and_tips_begin(int handle) {
    if (handle <= 0 || handle >= UXA_MAXW) return;
    JNIEnv *env = envNow();
    for (int i = 0; i < UXA_MAXN; i++) {
        if (gTipCtl[handle][i]) {
            gTipCtl[handle][i] = 0;
            if (gCtl[handle][i]) tip_set(env, gCtl[handle][i], NULL);
        }
    }
}
void ux_and_tip(int handle, int node, const char *text) {
    if (handle <= 0 || handle >= UXA_MAXW || node < 0 || node >= UXA_MAXN || !gCtl[handle][node] || !text || !*text) return;
    tip_set(envNow(), gCtl[handle][node], text);
    gTipCtl[handle][node] = 1;
}
/* For tests: a native view's own tooltip text, read back from the view ("" when none, -1 no view). */
int ux_and_test_control_tip(int handle, int node, char *out, int cap) {
    if (out && cap > 0) out[0] = 0;
    if (handle <= 0 || handle >= UXA_MAXW || node < 0 || node >= UXA_MAXN || !gCtl[handle][node] || !out || cap <= 0) return -1;
    JNIEnv *env = envNow();
    jclass vc = (*env)->FindClass(env, "android/view/View");
    jobject cs = (*env)->CallObjectMethod(env, gCtl[handle][node], (*env)->GetMethodID(env, vc, "getTooltipText", "()Ljava/lang/CharSequence;"));
    int n = 0;
    if (cs) {
        jclass oC = (*env)->FindClass(env, "java/lang/Object");
        jstring js = (jstring)(*env)->CallObjectMethod(env, cs, (*env)->GetMethodID(env, oC, "toString", "()Ljava/lang/String;"));
        if (js) {
            const char *c = (*env)->GetStringUTFChars(env, js, NULL);
            if (c) { snprintf(out, (size_t)cap, "%s", c); n = (int)strlen(out); (*env)->ReleaseStringUTFChars(env, js, c); }
            (*env)->DeleteLocalRef(env, js);
        }
        (*env)->DeleteLocalRef(env, oC);
        (*env)->DeleteLocalRef(env, cs);
    }
    (*env)->DeleteLocalRef(env, vc);
    return n;
}
void ux_and_acc_hide(int handle, int node) {
    if (handle < 0 || handle >= UXA_MAXW || node < 0 || node >= UXA_MAXN || !gCtl[handle][node]) return;
    JNIEnv *env = envNow();
    jclass vc = (*env)->FindClass(env, "android/view/View");
    (*env)->CallVoidMethod(env, gCtl[handle][node], (*env)->GetMethodID(env, vc, "setImportantForAccessibility", "(I)V"),
                           (jint)2 /* IMPORTANT_FOR_ACCESSIBILITY_NO */);
    check(env, "acc_hide");
}
void ux_and_acc_begin(int handle) {
    (void)handle;
    for (int i = 0; i < gAccN * 4; i++) { free(gAccText[i]); gAccText[i] = NULL; }
    gAccN = 0;
}
void ux_and_acc_element(int handle, int x, int y, int w, int h, int role, const char *label, const char *hint, const char *value,
                        const char *roleDesc) {
    (void)handle;
    if (gAccN >= UXA_ACC_MAX) return;
    int *r = &gAccRect[gAccN * 5];
    r[0] = PX(x); r[1] = PX(y); r[2] = PX(w); r[3] = PX(h); r[4] = role;
    char **t = &gAccText[gAccN * 4];
    t[0] = acc_dup(label); t[1] = acc_dup(hint); t[2] = acc_dup(value); t[3] = acc_dup(roleDesc);
    gAccN++;
}
void ux_and_acc_end(int handle) {
    if (handle < 0 || handle >= UXA_MAXW || !gAccDraw[handle]) return;
    JNIEnv *env = envNow();
    jintArray rects = (*env)->NewIntArray(env, gAccN * 5);
    (*env)->SetIntArrayRegion(env, rects, 0, gAccN * 5, gAccRect);
    jclass sc = (*env)->FindClass(env, "java/lang/String");
    jobjectArray texts = (*env)->NewObjectArray(env, gAccN * 4, sc, NULL);
    for (int i = 0; i < gAccN * 4; i++) {
        if (!gAccText[i]) continue;
        jstring s = (*env)->NewStringUTF(env, gAccText[i]);
        (*env)->SetObjectArrayElement(env, texts, i, s);
        (*env)->DeleteLocalRef(env, s);
    }
    jmethodID m = (*env)->GetMethodID(env, gDrawCls, "accSet", "([I[Ljava/lang/String;)V");
    (*env)->CallVoidMethod(env, gAccDraw[handle], m, rects, texts);
    (*env)->DeleteLocalRef(env, rects);
    (*env)->DeleteLocalRef(env, texts);
    check(env, "acc_end");
}
void ux_and_acc_announce(int handle, const char *text) {
    if (!text) return;
    int h = handle;
    if (h <= 0 || h >= UXA_MAXW || !gAccDraw[h])
        for (h = 1; h < UXA_MAXW && !gAccDraw[h]; h++) {}
    JNIEnv *env = envNow();
    jmethodID m = (*env)->GetStaticMethodID(env, gBridgeCls, "accAnnounce", "(Landroid/view/View;Ljava/lang/String;)V");
    jstring jt = (*env)->NewStringUTF(env, text);
    (*env)->CallStaticVoidMethod(env, gBridgeCls, m, h < UXA_MAXW ? gAccDraw[h] : NULL, jt);
    (*env)->DeleteLocalRef(env, jt);
    check(env, "acc_announce");
}
/* Read-backs for a gate, as the platform builds the nodes a screen reader is given. */
static int acc_out(JNIEnv *env, jstring s, char *out, int cap) {
    if (cap > 0) out[0] = 0;
    if (!s) return 0;
    const char *c = (*env)->GetStringUTFChars(env, s, NULL);
    snprintf(out, (size_t)cap, "%s", c);
    (*env)->ReleaseStringUTFChars(env, s, c);
    (*env)->DeleteLocalRef(env, s);
    return 1;
}
int ux_and_test_acc_control(int handle, int node, char *out, int cap) {
    if (handle < 0 || handle >= UXA_MAXW || node < 0 || node >= UXA_MAXN || !gCtl[handle][node]) { if (cap > 0) out[0] = 0; return 0; }
    JNIEnv *env = envNow();
    jmethodID m = (*env)->GetStaticMethodID(env, gBridgeCls, "accDescribe", "(Landroid/view/View;)Ljava/lang/String;");
    return acc_out(env, (jstring)(*env)->CallStaticObjectMethod(env, gBridgeCls, m, gCtl[handle][node]), out, cap);
}
int ux_and_test_acc_count(int handle) {
    if (handle < 0 || handle >= UXA_MAXW || !gAccDraw[handle]) return -1;
    JNIEnv *env = envNow();
    jmethodID m = (*env)->GetStaticMethodID(env, gBridgeCls, "accCount", "(Landroid/view/View;)I");
    return (*env)->CallStaticIntMethod(env, gBridgeCls, m, gAccDraw[handle]);
}
int ux_and_test_acc_item(int handle, int k, char *out, int cap) {
    if (handle < 0 || handle >= UXA_MAXW || !gAccDraw[handle]) { if (cap > 0) out[0] = 0; return 0; }
    JNIEnv *env = envNow();
    jmethodID m = (*env)->GetStaticMethodID(env, gBridgeCls, "accItem", "(Landroid/view/View;I)Ljava/lang/String;");
    return acc_out(env, (jstring)(*env)->CallStaticObjectMethod(env, gBridgeCls, m, gAccDraw[handle], (jint)k), out, cap);
}
int ux_and_test_acc_said(char *out, int cap) {
    JNIEnv *env = envNow();
    jmethodID ml = (*env)->GetStaticMethodID(env, gBridgeCls, "accLast", "()Ljava/lang/String;");
    acc_out(env, (jstring)(*env)->CallStaticObjectMethod(env, gBridgeCls, ml), out, cap);
    jmethodID mc = (*env)->GetStaticMethodID(env, gBridgeCls, "accSaid", "()I");
    return (*env)->CallStaticIntMethod(env, gBridgeCls, mc);
}
/* A label's text selectable (UXLabel.setSelectable): TextView.setTextIsSelectable.  A field read-only
   (UXTextField.setEditable(false)): its key listener taken away (and kept, to give back), so it selects
   and copies but takes no typing. */
static jobject gFieldKeys[UXA_MAXW][UXA_MAXN]; /* a read-only field's own key listener, global refs */
void ux_and_set_label_selectable(int handle, int node, int on) {
    if (handle <= 0 || handle >= UXA_MAXW || node < 0 || node >= UXA_MAXN || !gCtl[handle][node]) return;
    JNIEnv *env = envNow();
    jobject v = gCtl[handle][node];
    if (!(*env)->IsInstanceOf(env, v, gLabelCls)) return;
    jboolean is = (*env)->CallBooleanMethod(env, v, (*env)->GetMethodID(env, gLabelCls, "isTextSelectable", "()Z"));
    if ((is ? 1 : 0) != (on ? 1 : 0))
        (*env)->CallVoidMethod(env, v, (*env)->GetMethodID(env, gLabelCls, "setTextIsSelectable", "(Z)V"), (jboolean)(on ? 1 : 0));
    check(env, "label_selectable");
}
void ux_and_set_field_editable(int handle, int node, int on) {
    if (handle <= 0 || handle >= UXA_MAXW || node < 0 || node >= UXA_MAXN || !gCtl[handle][node]) return;
    JNIEnv *env = envNow();
    jobject v = gCtl[handle][node];
    if (!(*env)->IsInstanceOf(env, v, gEditCls)) return;
    jmethodID getK = (*env)->GetMethodID(env, gLabelCls, "getKeyListener", "()Landroid/text/method/KeyListener;");
    jmethodID setK = (*env)->GetMethodID(env, gLabelCls, "setKeyListener", "(Landroid/text/method/KeyListener;)V");
    if (!on && !gFieldKeys[handle][node]) {
        jobject k = (*env)->CallObjectMethod(env, v, getK);
        if (k) { gFieldKeys[handle][node] = (*env)->NewGlobalRef(env, k); (*env)->DeleteLocalRef(env, k); }
        (*env)->CallVoidMethod(env, v, setK, (jobject)NULL);
        (*env)->CallVoidMethod(env, v, (*env)->GetMethodID(env, gLabelCls, "setTextIsSelectable", "(Z)V"), (jboolean)1);
    } else if (on && gFieldKeys[handle][node]) {
        (*env)->CallVoidMethod(env, v, setK, gFieldKeys[handle][node]);
        (*env)->DeleteGlobalRef(env, gFieldKeys[handle][node]);
        gFieldKeys[handle][node] = NULL;
    }
    check(env, "field_editable");
}
/* A field's selection (UXTextField.selectionStart) in code points: an EditText counts UTF-16 units, so
 * positions go through its text's code points.  It holds a selection whether or not it has the focus. */
static jobject and_field(JNIEnv *env, int handle, int node) {
    if (handle <= 0 || handle >= UXA_MAXW || node < 0 || node >= UXA_MAXN || !gCtl[handle][node]) return NULL;
    jobject v = gCtl[handle][node];
    return (*env)->IsInstanceOf(env, v, gEditCls) ? v : NULL;
}
static jstring and_field_text(JNIEnv *env, jobject v) {
    jobject cs = (*env)->CallObjectMethod(env, v, (*env)->GetMethodID(env, gLabelCls, "getText", "()Ljava/lang/CharSequence;"));
    jclass oc = (*env)->FindClass(env, "java/lang/Object");
    jstring s = (jstring)(*env)->CallObjectMethod(env, cs, (*env)->GetMethodID(env, oc, "toString", "()Ljava/lang/String;"));
    (*env)->DeleteLocalRef(env, cs);
    (*env)->DeleteLocalRef(env, oc);
    return s;
}
static jint and_cp_of(JNIEnv *env, jstring s, jint u) {
    jclass sc = (*env)->FindClass(env, "java/lang/String");
    jint len = (*env)->CallIntMethod(env, s, (*env)->GetMethodID(env, sc, "length", "()I"));
    jint r = (*env)->CallIntMethod(env, s, (*env)->GetMethodID(env, sc, "codePointCount", "(II)I"), 0, u < 0 ? 0 : (u > len ? len : u));
    (*env)->DeleteLocalRef(env, sc);
    return r;
}
static jint and_u16_of(JNIEnv *env, jstring s, jint cp) {
    jclass sc = (*env)->FindClass(env, "java/lang/String");
    jint len = (*env)->CallIntMethod(env, s, (*env)->GetMethodID(env, sc, "length", "()I"));
    jint total = (*env)->CallIntMethod(env, s, (*env)->GetMethodID(env, sc, "codePointCount", "(II)I"), 0, len);
    jint r = cp >= total ? len : (*env)->CallIntMethod(env, s, (*env)->GetMethodID(env, sc, "offsetByCodePoints", "(II)I"), 0, cp < 0 ? 0 : cp);
    (*env)->DeleteLocalRef(env, sc);
    return r;
}
int ux_and_field_get_selection(int handle, int node, int *start, int *length) {
    if (!UX_NODE_OK(handle, node)) return 0;
    JNIEnv *env = envNow();
    jobject v = and_field(env, handle, node);
    if (!v) return 0;
    jint a = (*env)->CallIntMethod(env, v, (*env)->GetMethodID(env, gLabelCls, "getSelectionStart", "()I"));
    jint b = (*env)->CallIntMethod(env, v, (*env)->GetMethodID(env, gLabelCls, "getSelectionEnd", "()I"));
    if (a < 0) a = b = 0;
    if (b < a) { jint t = a; a = b; b = t; }
    jstring s = and_field_text(env, v);
    jint ca = and_cp_of(env, s, a);
    *start = (int)ca;
    *length = (int)(and_cp_of(env, s, b) - ca);
    (*env)->DeleteLocalRef(env, s);
    return check(env, "field_get_selection") ? 1 : 0;
}
int ux_and_field_set_selection(int handle, int node, int start, int length) {
    if (!UX_NODE_OK(handle, node)) return 0;
    JNIEnv *env = envNow();
    jobject v = and_field(env, handle, node);
    if (!v) return 0;
    jstring s = and_field_text(env, v);
    jint a = and_u16_of(env, s, start), b = and_u16_of(env, s, start + length);
    (*env)->DeleteLocalRef(env, s);
    (*env)->CallVoidMethod(env, v, (*env)->GetMethodID(env, gEditCls, "setSelection", "(II)V"), a, b);
    return check(env, "field_set_selection") ? 1 : 0;
}
/* Typed over the selection: Editable.replace, which the field's TextWatcher hears once (the buffer
 * synced and onChange fired there), and the caret after what went in. */
int ux_and_field_replace_selection(int handle, int node, const char *text) {
    if (!UX_NODE_OK(handle, node)) return 0;
    JNIEnv *env = envNow();
    jobject v = and_field(env, handle, node);
    if (!v) return 0;
    jint a = (*env)->CallIntMethod(env, v, (*env)->GetMethodID(env, gLabelCls, "getSelectionStart", "()I"));
    jint b = (*env)->CallIntMethod(env, v, (*env)->GetMethodID(env, gLabelCls, "getSelectionEnd", "()I"));
    if (a < 0) { jstring s = and_field_text(env, v); jclass sc = (*env)->FindClass(env, "java/lang/String");
                 a = b = (*env)->CallIntMethod(env, s, (*env)->GetMethodID(env, sc, "length", "()I"));
                 (*env)->DeleteLocalRef(env, sc); (*env)->DeleteLocalRef(env, s); }
    if (b < a) { jint t = a; a = b; b = t; }
    jobject ed = (*env)->CallObjectMethod(env, v, (*env)->GetMethodID(env, gEditCls, "getText", "()Landroid/text/Editable;"));
    jstring t = (*env)->NewStringUTF(env, text ? text : "");
    jclass ec = (*env)->FindClass(env, "android/text/Editable");
    jobject r = (*env)->CallObjectMethod(env, ed, (*env)->GetMethodID(env, ec, "replace", "(IILjava/lang/CharSequence;)Landroid/text/Editable;"), a, b, t);
    jint tl = (*env)->GetStringLength(env, t);
    (*env)->CallVoidMethod(env, v, (*env)->GetMethodID(env, gEditCls, "setSelection", "(I)V"), a + tl);
    if (r) (*env)->DeleteLocalRef(env, r);
    (*env)->DeleteLocalRef(env, ec);
    (*env)->DeleteLocalRef(env, t);
    (*env)->DeleteLocalRef(env, ed);
    return check(env, "field_replace_selection") ? 1 : 0;
}
/* For tests: 1 selectable, 2 editable (a field with its key listener); -1 for no text view there. */
int ux_and_test_text_flags(int handle, int node) {
    if (handle <= 0 || handle >= UXA_MAXW || node < 0 || node >= UXA_MAXN || !gCtl[handle][node]) return -1;
    JNIEnv *env = envNow();
    jobject v = gCtl[handle][node];
    if (!(*env)->IsInstanceOf(env, v, gLabelCls)) return -1;
    int sel = (*env)->CallBooleanMethod(env, v, (*env)->GetMethodID(env, gLabelCls, "isTextSelectable", "()Z")) ? 1 : 0;
    int ed = 0;
    if ((*env)->IsInstanceOf(env, v, gEditCls)) {
        jobject k = (*env)->CallObjectMethod(env, v, (*env)->GetMethodID(env, gLabelCls, "getKeyListener", "()Landroid/text/method/KeyListener;"));
        ed = k ? 2 : 0;
        if (k) (*env)->DeleteLocalRef(env, k);
        sel = 1; /* a field selects either way */
    }
    check(env, "test_text_flags");
    return sel | ed;
}
/* The size a label draws UX_TEXT_* in (0 body, 1 title, 2 headline, 3 caption), in dp: fixed, so a
   label is measured as it is drawn (UXLabel.textSize asks through labelTextSize), as on iOS. */
int ux_and_label_text_size(int style) {
    return style == 1 ? 22 : style == 2 ? 16 : style == 3 ? 12 : 14;
}
/* A label's or field's text alignment (UX_ALIGN_*: 0 left, 1 right, 2 centre), its vertical gravity kept. */
void ux_and_set_control_align(int handle, int node, int a) {
    if (handle < 0 || handle >= UXA_MAXW || node < 0 || node >= UXA_MAXN || !gCtl[handle][node]) return;
    JNIEnv *env = envNow();
    jobject v = gCtl[handle][node];
    jclass tv = (*env)->FindClass(env, "android/widget/TextView");
    if (!(*env)->IsInstanceOf(env, v, tv)) return;
    jint g = (*env)->CallIntMethod(env, v, (*env)->GetMethodID(env, tv, "getGravity", "()I"));
    jint h = a == 1 ? 0x05 /* RIGHT */ : a == 2 ? 0x01 /* CENTER_HORIZONTAL */ : 0x03 /* LEFT */;
    jint ng = (g & ~0x00800007) | h; /* HORIZONTAL_GRAVITY_MASK with RELATIVE_LAYOUT_DIRECTION */
    if (ng != g)
        (*env)->CallVoidMethod(env, v, (*env)->GetMethodID(env, tv, "setGravity", "(I)V"), ng);
    check(env, "set_control_align");
}
void ux_and_set_label_style(int handle, int node, int wraps, int style) {
    if (handle < 0 || handle >= UXA_MAXW || node < 0 || node >= UXA_MAXN || !gCtl[handle][node]) return;
    int want = ((wraps ? 1 : 0) << 4 | (style & 15)) + 1;
    if (gLabelStyleSet[handle][node] == want) return;
    gLabelStyleSet[handle][node] = want;
    JNIEnv *env = envNow();
    jobject l = gCtl[handle][node];
    if (!(*env)->IsInstanceOf(env, l, gLabelCls)) return;
    jclass tv = (*env)->FindClass(env, "android/widget/TextView");
    (*env)->CallVoidMethod(env, l, (*env)->GetMethodID(env, tv, "setSingleLine", "(Z)V"), (jboolean)(wraps ? 0 : 1));
    if (!wraps) {
        jclass ta = (*env)->FindClass(env, "android/text/TextUtils$TruncateAt");
        jobject end = (*env)->GetStaticObjectField(env, ta, (*env)->GetStaticFieldID(env, ta, "END", "Landroid/text/TextUtils$TruncateAt;"));
        (*env)->CallVoidMethod(env, l, (*env)->GetMethodID(env, tv, "setEllipsize", "(Landroid/text/TextUtils$TruncateAt;)V"), end);
    }
    (*env)->CallVoidMethod(env, l, (*env)->GetMethodID(env, tv, "setTextSize", "(IF)V"), (jint)1 /* COMPLEX_UNIT_DIP */,
                           (jfloat)ux_and_label_text_size(style));
    (*env)->CallVoidMethod(env, l, (*env)->GetMethodID(env, tv, "setTypeface", "(Landroid/graphics/Typeface;I)V"), (jobject)NULL,
                           (jint)(style == 2 ? 1 /* BOLD */ : 0));
    check(env, "set_label_style");
}
/* For tests: a label's horizontal alignment as UX_ALIGN_*, and its text size in dp. */
int ux_and_test_label_align(int handle, int node) {
    if (handle < 0 || handle >= UXA_MAXW || node < 0 || node >= UXA_MAXN || !gCtl[handle][node]) return -1;
    JNIEnv *env = envNow();
    jclass tv = (*env)->FindClass(env, "android/widget/TextView");
    jint g = (*env)->CallIntMethod(env, gCtl[handle][node], (*env)->GetMethodID(env, tv, "getGravity", "()I")) & 0x07;
    return g == 0x05 ? 1 : g == 0x01 ? 2 : 0;
}
int ux_and_test_label_size_dp(int handle, int node) {
    if (handle < 0 || handle >= UXA_MAXW || node < 0 || node >= UXA_MAXN || !gCtl[handle][node]) return -1;
    JNIEnv *env = envNow();
    jobject v = gCtl[handle][node];
    jclass tv = (*env)->FindClass(env, "android/widget/TextView");
    jfloat px = (*env)->CallFloatMethod(env, v, (*env)->GetMethodID(env, tv, "getTextSize", "()F"));
    jclass vc = (*env)->FindClass(env, "android/view/View");
    jobject res = (*env)->CallObjectMethod(env, v, (*env)->GetMethodID(env, vc, "getResources", "()Landroid/content/res/Resources;"));
    jclass rc = (*env)->GetObjectClass(env, res);
    jobject dm = (*env)->CallObjectMethod(env, res, (*env)->GetMethodID(env, rc, "getDisplayMetrics", "()Landroid/util/DisplayMetrics;"));
    jfloat d = (*env)->GetFloatField(env, dm, (*env)->GetFieldID(env, (*env)->GetObjectClass(env, dm), "density", "F"));
    check(env, "test_label_size");
    return d > 0 ? (int)(px / d + 0.5f) : -1;
}
/* For tests: a window's ground now, as a luma 0..255 (-1 no window). */
int ux_and_test_window_ground(int handle) {
    if (handle <= 0 || handle >= UXA_MAXW || !gWinV[handle]) return -1;
    JNIEnv *env = envNow();
    jmethodID m = (*env)->GetStaticMethodID(env, gBridgeCls, "testGround", "(Landroid/view/View;)I");
    jint c = m ? (*env)->CallStaticIntMethod(env, gBridgeCls, m, gWinV[handle]) : 0;
    check(env, "test_window_ground");
    int r = (c >> 16) & 255, g = (c >> 8) & 255, b = c & 255;
    return (int)(0.299 * r + 0.587 * g + 0.114 * b + 0.5);
}
/* ── UXChoiceSheet: a list of choices at the foot of the screen (an AlertDialog with its rows, Cancel,
 * gravity BOTTOM), not modal.  The title and the text head it in two lines; a destructive choice is in
 * the error red; the selected one, when there is one, shows its radio ticked.  The answer goes to the
 * toolkit through the hook (the choice, -1 Cancel / back / outside); ux_and_choice_dismiss closes it. */
typedef void (*ux_choice_fn)(int chosen);
static ux_choice_fn gChoiceHook;
static jobject gChoiceDialog;
static char gChoiceDesc[2048];
void ux_and_set_choice_hook(void *fn) { gChoiceHook = (ux_choice_fn)fn; }
static void choiceClose(JNIEnv *env) {
    if (!gChoiceDialog) return;
    jobject d = gChoiceDialog;
    gChoiceDialog = NULL;
    jclass dc = (*env)->FindClass(env, "android/app/Dialog");
    (*env)->CallVoidMethod(env, d, (*env)->GetMethodID(env, dc, "dismiss", "()V"));
    (*env)->DeleteGlobalRef(env, d);
    check(env, "choice_close");
}
static void choiceAnswer(JNIEnv *env, int chosen, int closeIt) {
    if (!gChoiceDialog) return;           /* answered already, or closed by the program */
    if (closeIt) choiceClose(env);        /* a row of a single-choice list does not close it */
    else { (*env)->DeleteGlobalRef(env, gChoiceDialog); gChoiceDialog = NULL; }
    if (gChoiceHook) gChoiceHook(chosen);
}
int ux_and_choice_show(int handle, int x, int y, int w, int h, const char *title, const char *text,
                       const char **titles, const int *flags, int n, const char *cancel) {
    (void)handle; (void)x; (void)y; (void)w; (void)h;
    JNIEnv *env = envNow();
    if (!env || !gActivity) return 0;
    choiceClose(env);
    jclass bldCls = (*env)->FindClass(env, "android/app/AlertDialog$Builder");
    jobject bld = (*env)->NewObject(env, bldCls, (*env)->GetMethodID(env, bldCls, "<init>", "(Landroid/content/Context;)V"), gActivity);
    jobject br = (*env)->NewObject(env, gBridgeCls, gBridgeInit, UXA_CHOICE_ID);
    /* the head: the title (bold) and the text, as a view of its own (a message would hide the rows) */
    snprintf(gChoiceDesc, sizeof gChoiceDesc, "%s|%s", title ? title : "", text ? text : "");
    if ((title && title[0]) || (text && text[0])) {
        jclass tvc = (*env)->FindClass(env, "android/widget/TextView");
        jobject tv = (*env)->NewObject(env, tvc, (*env)->GetMethodID(env, tvc, "<init>", "(Landroid/content/Context;)V"), gActivity);
        /* the whole head, sized to it: a fixed buffer could cut a character in two (NewStringUTF then fails) */
        size_t tl = title ? strlen(title) : 0, xl = text ? strlen(text) : 0;
        char* head = (char*)malloc(tl + xl + 2);
        if (!head) return 0;
        snprintf(head, tl + xl + 2, "%s%s%s", title ? title : "", (tl && xl) ? "\n" : "", text ? text : "");
        jstring jh = (*env)->NewStringUTF(env, head);
        free(head);
        (*env)->CallVoidMethod(env, tv, (*env)->GetMethodID(env, tvc, "setText", "(Ljava/lang/CharSequence;)V"), jh);
        /* two lines of title and the text (240 characters a line before it is cut) wrapped to the width */
        (*env)->CallVoidMethod(env, tv, (*env)->GetMethodID(env, tvc, "setMaxLines", "(I)V"), (jint)12);
        jclass ttc = (*env)->FindClass(env, "android/text/TextUtils$TruncateAt");
        jobject end = (*env)->GetStaticObjectField(env, ttc, (*env)->GetStaticFieldID(env, ttc, "END", "Landroid/text/TextUtils$TruncateAt;"));
        (*env)->CallVoidMethod(env, tv, (*env)->GetMethodID(env, tvc, "setEllipsize", "(Landroid/text/TextUtils$TruncateAt;)V"), end);
        jclass vc = (*env)->FindClass(env, "android/view/View");
        (*env)->CallVoidMethod(env, tv, (*env)->GetMethodID(env, vc, "setPadding", "(IIII)V"), (jint)56, (jint)40, (jint)56, (jint)16);
        (*env)->CallVoidMethod(env, tv, (*env)->GetMethodID(env, tvc, "setTextSize", "(IF)V"), (jint)1, (jfloat)15.0f);
        (*env)->CallObjectMethod(env, bld, (*env)->GetMethodID(env, bldCls, "setCustomTitle", "(Landroid/view/View;)Landroid/app/AlertDialog$Builder;"), tv);
    }
    /* the rows: plain text (setText takes no markup), a destructive one in red */
    jclass csc = (*env)->FindClass(env, "java/lang/CharSequence");
    jobjectArray items = (*env)->NewObjectArray(env, n, csc, NULL);
    jclass ssc = (*env)->FindClass(env, "android/text/SpannableString");
    jmethodID ssInit = (*env)->GetMethodID(env, ssc, "<init>", "(Ljava/lang/CharSequence;)V");
    jmethodID setSpan = (*env)->GetMethodID(env, ssc, "setSpan", "(Ljava/lang/Object;III)V");
    jclass fcs = (*env)->FindClass(env, "android/text/style/ForegroundColorSpan");
    jmethodID fcsInit = (*env)->GetMethodID(env, fcs, "<init>", "(I)V");
    int selected = -1;
    for (int i = 0; i < n; i++) {
        const char *t = titles[i] ? titles[i] : "";
        jstring js = (*env)->NewStringUTF(env, t);
        jobject row = js;
        if (flags[i] & 1) {
            row = (*env)->NewObject(env, ssc, ssInit, js);
            jobject span = (*env)->NewObject(env, fcs, fcsInit, (jint)0xFFB3261E); /* Material's error red */
            (*env)->CallVoidMethod(env, row, setSpan, span, (jint)0, (jint)(*env)->GetStringLength(env, js), (jint)33);
        }
        if (flags[i] & 2) selected = i;
        (*env)->SetObjectArrayElement(env, items, i, row);
        size_t at = strlen(gChoiceDesc);
        snprintf(gChoiceDesc + at, sizeof gChoiceDesc - at, "|%s%s%s", (flags[i] & 2) ? "*" : "", t, (flags[i] & 1) ? "!" : "");
    }
    jclass dil = (*env)->FindClass(env, "android/content/DialogInterface$OnClickListener");
    (void)dil;
    if (selected >= 0)
        (*env)->CallObjectMethod(env, bld, (*env)->GetMethodID(env, bldCls, "setSingleChoiceItems",
            "([Ljava/lang/CharSequence;ILandroid/content/DialogInterface$OnClickListener;)Landroid/app/AlertDialog$Builder;"), items, (jint)selected, br);
    else
        (*env)->CallObjectMethod(env, bld, (*env)->GetMethodID(env, bldCls, "setItems",
            "([Ljava/lang/CharSequence;Landroid/content/DialogInterface$OnClickListener;)Landroid/app/AlertDialog$Builder;"), items, br);
    const char *c = cancel && cancel[0] ? cancel : "Cancel";
    jstring jc = (*env)->NewStringUTF(env, c);
    (*env)->CallObjectMethod(env, bld, (*env)->GetMethodID(env, bldCls, "setNegativeButton",
        "(Ljava/lang/CharSequence;Landroid/content/DialogInterface$OnClickListener;)Landroid/app/AlertDialog$Builder;"), jc, br);
    (*env)->CallObjectMethod(env, bld, (*env)->GetMethodID(env, bldCls, "setOnCancelListener",
        "(Landroid/content/DialogInterface$OnCancelListener;)Landroid/app/AlertDialog$Builder;"), br);
    size_t at = strlen(gChoiceDesc);
    snprintf(gChoiceDesc + at, sizeof gChoiceDesc - at, "|(%s)", c);
    jobject dlg = (*env)->CallObjectMethod(env, bld, (*env)->GetMethodID(env, bldCls, "create", "()Landroid/app/AlertDialog;"));
    jclass dc = (*env)->FindClass(env, "android/app/Dialog");
    jobject win = (*env)->CallObjectMethod(env, dlg, (*env)->GetMethodID(env, dc, "getWindow", "()Landroid/view/Window;"));
    if (win) {
        jclass wc = (*env)->FindClass(env, "android/view/Window");
        (*env)->CallVoidMethod(env, win, (*env)->GetMethodID(env, wc, "setGravity", "(I)V"), (jint)0x50 /* BOTTOM */);
    }
    (*env)->CallVoidMethod(env, dlg, (*env)->GetMethodID(env, dc, "show", "()V"));
    if (!check(env, "choice_show")) return 0; /* check: 1 when no exception was raised */
    gChoiceDialog = (*env)->NewGlobalRef(env, dlg);
    return 1;
}
void ux_and_choice_dismiss(void) { JNIEnv *env = envNow(); if (env) choiceClose(env); }
int ux_and_choice_is_up(void) { return gChoiceDialog ? 1 : 0; }
/* For tests: whether a sheet of choices really stands on the screen (Dialog.isShowing), not only that we
 * believe so; the counterpart of ux_ios_test_choice_seen. */
int ux_and_test_choice_seen(void) {
    if (!gChoiceDialog) return 0;
    JNIEnv *env = envNow();
    jclass dc = (*env)->FindClass(env, "android/app/Dialog");
    jboolean up = (*env)->CallBooleanMethod(env, gChoiceDialog, (*env)->GetMethodID(env, dc, "isShowing", "()Z"));
    check(env, "test_choice_seen");
    return up ? 1 : 0;
}
/* For tests: what the sheet shows: "title|text|*selected|choice!|...|(cancel)" ("!" destructive). */
const char *ux_and_test_choice_desc(void) { return gChoiceDialog ? gChoiceDesc : ""; }
/* For tests: press row i (or Cancel at -1) of the shown sheet, as a tap on it does. */
void ux_and_test_choice_press(int i) {
    JNIEnv *env = envNow();
    if (!env || !gChoiceDialog) return;
    jclass dc = (*env)->FindClass(env, "android/app/AlertDialog");
    if (i < 0) {
        jobject b = (*env)->CallObjectMethod(env, gChoiceDialog, (*env)->GetMethodID(env, dc, "getButton", "(I)Landroid/widget/Button;"), (jint)-2);
        jclass vc = (*env)->FindClass(env, "android/view/View");
        if (b) (*env)->CallBooleanMethod(env, b, (*env)->GetMethodID(env, vc, "performClick", "()Z"));
    } else {
        jobject lv = (*env)->CallObjectMethod(env, gChoiceDialog, (*env)->GetMethodID(env, dc, "getListView", "()Landroid/widget/ListView;"));
        jclass avc = (*env)->FindClass(env, "android/widget/AdapterView");
        if (lv) (*env)->CallBooleanMethod(env, lv, (*env)->GetMethodID(env, avc, "performItemClick", "(Landroid/view/View;IJ)Z"), (jobject)NULL, (jint)i, (jlong)i);
    }
    check(env, "test_choice_press");
}
/* Read back for a gate: the most lines it shows (1 single-line), and its text size in sp. */
int ux_and_label_max_lines(int handle, int node) {
    if (handle < 0 || handle >= UXA_MAXW || node < 0 || node >= UXA_MAXN || !gCtl[handle][node]) return -1;
    JNIEnv *env = envNow();
    jclass tv = (*env)->FindClass(env, "android/widget/TextView");
    jint n = (*env)->CallIntMethod(env, gCtl[handle][node], (*env)->GetMethodID(env, tv, "getMaxLines", "()I"));
    check(env, "label_max_lines");
    return n;
}
int ux_and_label_text_sp(int handle, int node) {
    if (handle < 0 || handle >= UXA_MAXW || node < 0 || node >= UXA_MAXN || !gCtl[handle][node]) return -1;
    JNIEnv *env = envNow();
    jclass tv = (*env)->FindClass(env, "android/widget/TextView");
    jfloat px = (*env)->CallFloatMethod(env, gCtl[handle][node], (*env)->GetMethodID(env, tv, "getTextSize", "()F"));
    check(env, "label_text_sp");
    return (int)(px / gDensity + 0.5f);
}
static jobject bridge(JNIEnv *env, int handle, int node) {
    return (*env)->NewObject(env, gBridgeCls, gBridgeInit, UXA_ID(handle, node));
}
void ux_and_make_checkbox(int handle, int node, int x, int y, int w, int h,
                          const char *title, int on) {
    JNIEnv *env = envNow();
    jobject cb = (*env)->NewObject(env, gCheckCls, gCheckInit, gActivity);
    (*env)->CallVoidMethod(env, cb, gCheckSetText, (*env)->NewStringUTF(env, title));
    (*env)->CallVoidMethod(env, cb, gSetChecked, (jboolean)(on != 0));
    (*env)->CallVoidMethod(env, cb, gSetOnClick, bridge(env, handle, node));
    place(env, handle, node, cb, x, y, w, h);
    check(env, "make_checkbox");
}
/* a REAL RadioButton — exclusivity stays NEUTRAL (UXRadioGroup), so no
 * RadioGroup container: the model pushes selection back via set_checkbox */
void ux_and_make_radio(int handle, int node, int x, int y, int w, int h,
                       const char *title, int on) {
    JNIEnv *env = envNow();
    jmethodID init = (*env)->GetMethodID(env, gRadioCls, "<init>", "(Landroid/content/Context;)V");
    jmethodID setText = (*env)->GetMethodID(env, gRadioCls, "setText", "(Ljava/lang/CharSequence;)V");
    jobject rb = (*env)->NewObject(env, gRadioCls, init, gActivity);
    (*env)->CallVoidMethod(env, rb, setText, (*env)->NewStringUTF(env, title));
    (*env)->CallVoidMethod(env, rb, gRadioSetChecked, (jboolean)(on != 0));
    (*env)->CallVoidMethod(env, rb, gSetOnClick, bridge(env, handle, node));
    place(env, handle, node, rb, x, y, w, h);
    check(env, "make_radio");
}
/* shared by checkbox AND radio: pick the id by the instance's class */
void ux_and_set_checkbox(int handle, int node, int on) {
    if (!UX_NODE_OK(handle, node)) return;
    JNIEnv *env = envNow();
    jobject c = gCtl[handle][node];
    if (!c) return;
    jmethodID m = (*env)->IsInstanceOf(env, c, gRadioCls) ? gRadioSetChecked : gSetChecked;
    (*env)->CallVoidMethod(env, c, m, (jboolean)(on != 0));
}
void ux_and_make_slider(int handle, int node, int x, int y, int w, int h,
                        int lo, int hi, int val) {
    JNIEnv *env = envNow();
    jobject s = (*env)->NewObject(env, gSeekCls, gSeekInit, gActivity);
    (*env)->CallVoidMethod(env, s, gSeekSetMin, lo);
    (*env)->CallVoidMethod(env, s, gSeekSetMax, hi);
    (*env)->CallVoidMethod(env, s, gSeekSetProgress, val);
    (*env)->CallVoidMethod(env, s, gSeekListen, bridge(env, handle, node));
    place(env, handle, node, s, x, y, w, h);
    check(env, "make_slider");
}
void ux_and_set_slider_value(int handle, int node, int val) {
    if (!UX_NODE_OK(handle, node)) return;
    JNIEnv *env = envNow();
    if (gCtl[handle][node])
        (*env)->CallVoidMethod(env, gCtl[handle][node], gSeekSetProgress, val);
}
void ux_and_make_progress(int handle, int node, int x, int y, int w, int h, int mille) {
    if (!UX_NODE_OK(handle, node)) return;
    JNIEnv *env = envNow();
    /* android.R.attr.progressBarStyleHorizontal — a platform constant */
    jobject p = (*env)->NewObject(env, gProgCls, gProgInit, gActivity, NULL, 0x01010078);
    (*env)->CallVoidMethod(env, p, gProgSetMax, 1000);
    (*env)->CallVoidMethod(env, p, gProgSetProgress, mille);
    place(env, handle, node, p, x, y, w, h);
    check(env, "make_progress");
}
void ux_and_set_progress(int handle, int node, int mille, int indeterminate) {
    if (!UX_NODE_OK(handle, node)) return;
    JNIEnv *env = envNow();
    jobject p = gCtl[handle][node];
    if (!p) return;
    (*env)->CallVoidMethod(env, p, gProgSetIndet, (jboolean)(indeterminate != 0));
    if (!indeterminate) (*env)->CallVoidMethod(env, p, gProgSetProgress, mille);
}
void ux_and_make_popup(int handle, int node, int x, int y, int w, int h) {
    if (!UX_NODE_OK(handle, node)) return;
    JNIEnv *env = envNow();
    jobject sp = (*env)->NewObject(env, gSpinCls, gSpinInit, gActivity);
    /* android.R.layout.simple_spinner_item — a platform constant */
    jobject ad = (*env)->NewObject(env, gAdapterCls, gAdapterInit, gActivity, 0x01090008);
    (*env)->CallVoidMethod(env, sp, gSpinSetAdapter, ad);
    gSpinAdapter[handle][node] = (*env)->NewGlobalRef(env, ad);
    (*env)->DeleteLocalRef(env, ad);
    place(env, handle, node, sp, x, y, w, h);
    check(env, "make_popup");
}
void ux_and_popup_add_item(int handle, int node, const char *title) {
    if (!UX_NODE_OK(handle, node)) return;
    JNIEnv *env = envNow();
    if (gSpinAdapter[handle][node])
        (*env)->CallVoidMethod(env, gSpinAdapter[handle][node], gAdapterAdd,
                               (*env)->NewStringUTF(env, title));
}
void ux_and_popup_clear(int handle, int node) {
    if (!UX_NODE_OK(handle, node)) return;
    JNIEnv *env = envNow();
    if (gSpinAdapter[handle][node])
        (*env)->CallVoidMethod(env, gSpinAdapter[handle][node], gAdapterClear);
}
/* For tests: a native popup's item count (-1: none at the node). */
int ux_and_test_popup_count(int handle, int node) {
    if (!UX_NODE_OK(handle, node)) return 0;
    JNIEnv *env = envNow();
    if (!gCtl[handle][node] || !gSpinAdapter[handle][node]) return -1;
    return (*env)->CallIntMethod(env, gSpinAdapter[handle][node], gAdapterCount);
}
void ux_and_popup_select(int handle, int node, int i) {
    if (!UX_NODE_OK(handle, node)) return;
    JNIEnv *env = envNow();
    jobject sp = gCtl[handle][node];
    if (!sp) return;
    (*env)->CallVoidMethod(env, sp, gSpinSetSel, i);
    /* the listener attaches AFTER the initial selection so it reports only
     * user picks (Spinner fires onItemSelected for programmatic ones too) */
    (*env)->CallVoidMethod(env, sp, gSpinListen, bridge(env, handle, node));
}
void ux_and_make_field(int handle, int node, int x, int y, int w, int h,
                       char *buf, int cap, int secure) {
    JNIEnv *env = envNow();
    /* UXField, the bridge's EditText: its Cut, Copy and Paste follow the app's own clipboard (setGeneral) */
    jobject ed = gFieldEditInit ? (*env)->NewObject(env, gFieldEditCls, gFieldEditInit, gActivity)
                                : (*env)->NewObject(env, gEditCls, gEditInit, gActivity);
    /* the platform's minimums and padding push the text past a toolkit-sized
     * frame (descenders clipped against the underline): drop the floors and
     * centre vertically, as the button does */
    jmethodID minH = (*env)->GetMethodID(env, gEditCls, "setMinHeight", "(I)V");
    jmethodID minMH = (*env)->GetMethodID(env, gEditCls, "setMinimumHeight", "(I)V");
    jmethodID pad = (*env)->GetMethodID(env, gEditCls, "setPadding", "(IIII)V");
    jmethodID grav = (*env)->GetMethodID(env, gEditCls, "setGravity", "(I)V");
    (*env)->CallVoidMethod(env, ed, minH, 0);
    (*env)->CallVoidMethod(env, ed, minMH, 0);
    (*env)->CallVoidMethod(env, ed, pad, PX(2), 0, PX(2), 0);
    (*env)->CallVoidMethod(env, ed, grav, 16);            /* CENTER_VERTICAL */
    gFieldBuf[handle][node] = buf;
    gFieldCap[handle][node] = cap;
    gFieldMute = 1;
    (*env)->CallVoidMethod(env, ed, gEditSetText, (*env)->NewStringUTF(env, buf));
    gFieldMute = 0;
    (*env)->CallVoidMethod(env, ed, gEditWatch, bridge(env, handle, node));
    /* the focus leaving it ends its editing (the bridge's onFocusChange) */
    (*env)->CallVoidMethod(env, ed, (*env)->GetMethodID(env, gViewCls, "setOnFocusChangeListener",
                           "(Landroid/view/View$OnFocusChangeListener;)V"), bridge(env, handle, node));
    /* ONE line, and the keyboard's Return becomes the IME's done action rather than a newline
     * in the buffer -- which is also what makes the editor-action listener below fire. */
    jmethodID single = (*env)->GetMethodID(env, gEditCls, "setSingleLine", "(Z)V");
    if (single) (*env)->CallVoidMethod(env, ed, single, (jboolean)1);
    /* A secure field's input type goes on AFTER setSingleLine: setSingleLine installs its own
     * transformation and so threw away the password one -- the field showed its text in plain
     * view.  Password input is single-line by itself, so this order keeps both. */
    if (secure)   /* TYPE_CLASS_TEXT | TYPE_TEXT_VARIATION_PASSWORD */
        (*env)->CallVoidMethod(env, ed, gEditSetInputType, 0x81);
    jmethodID onAct = (*env)->GetMethodID(env, gEditCls, "setOnEditorActionListener",
                                          "(Landroid/widget/TextView$OnEditorActionListener;)V");
    if (onAct) (*env)->CallVoidMethod(env, ed, onAct, bridge(env, handle, node));
    /* Up, Down, Escape and Backspace at the start: the field's owner first (the bridge's onKey) */
    (*env)->CallVoidMethod(env, ed, (*env)->GetMethodID(env, gViewCls, "setOnKeyListener",
                           "(Landroid/view/View$OnKeyListener;)V"), bridge(env, handle, node));
    place(env, handle, node, ed, x, y, w, h);
    check(env, "make_field");
}
/* For tests: a node's view given the focus (1 if it took it). */
/* A native EditText made the toolkit's first responder from code: the platform's focus too, unless it has it. */
void ux_and_field_focus(int handle, int node) {
    if (handle <= 0 || handle >= UXA_MAXW || node < 0 || node >= UXA_MAXN || !gCtl[handle][node]) return;
    JNIEnv *env = envNow();
    jobject v = gCtl[handle][node];
    jboolean has = (*env)->CallBooleanMethod(env, v, (*env)->GetMethodID(env, gViewCls, "isFocused", "()Z"));
    if (!has) {
        (*env)->CallVoidMethod(env, v, (*env)->GetMethodID(env, gViewCls, "setFocusableInTouchMode", "(Z)V"), (jboolean)1);
        (*env)->CallBooleanMethod(env, v, (*env)->GetMethodID(env, gViewCls, "requestFocus", "()Z"));
    }
    check(env, "field_focus");
}
int ux_and_test_focus(int handle, int node) {
    if (handle <= 0 || handle >= UXA_MAXW || node < 0 || node >= UXA_MAXN || !gCtl[handle][node]) return 0;
    JNIEnv *env = envNow();
    jobject v = gCtl[handle][node];
    (*env)->CallVoidMethod(env, v, (*env)->GetMethodID(env, gViewCls, "setFocusableInTouchMode", "(Z)V"), (jboolean)1);
    jboolean ok = (*env)->CallBooleanMethod(env, v, (*env)->GetMethodID(env, gViewCls, "requestFocus", "()Z"));
    check(env, "test_focus");
    return ok ? 1 : 0;
}
/* For tests: a key pressed and released at the field's own EditText (not wherever the focus is), as a
 * hardware keyboard's key reaches it; the selection's start after, in code points (-1 for no field). */
int ux_and_test_field_key(int handle, int node, int code) {
    if (!UX_NODE_OK(handle, node)) return 0;
    JNIEnv *env = envNow();
    jobject v = and_field(env, handle, node);
    if (!v) return -1;
    /* a test body runs straight through on the UI thread, so the field may not have been laid out yet,
     * and an EditText moves its caret by its layout: lay it out where it is first, as a frame would */
    jobject lay = (*env)->CallObjectMethod(env, v, (*env)->GetMethodID(env, gLabelCls, "getLayout", "()Landroid/text/Layout;"));
    if (!lay) {
        jint l = (*env)->CallIntMethod(env, v, (*env)->GetMethodID(env, gViewCls, "getLeft", "()I"));
        jint t = (*env)->CallIntMethod(env, v, (*env)->GetMethodID(env, gViewCls, "getTop", "()I"));
        jint w = (*env)->CallIntMethod(env, v, (*env)->GetMethodID(env, gViewCls, "getWidth", "()I"));
        jint h = (*env)->CallIntMethod(env, v, (*env)->GetMethodID(env, gViewCls, "getHeight", "()I"));
        if (w <= 0) w = 600;
        if (h <= 0) h = 120;
        jint exactly = 0x40000000; /* View.MeasureSpec.EXACTLY */
        (*env)->CallVoidMethod(env, v, (*env)->GetMethodID(env, gViewCls, "measure", "(II)V"), exactly | w, exactly | h);
        (*env)->CallVoidMethod(env, v, (*env)->GetMethodID(env, gViewCls, "layout", "(IIII)V"), l, t, l + w, t + h);
    } else {
        (*env)->DeleteLocalRef(env, lay);
    }
    jclass kc = (*env)->FindClass(env, "android/view/KeyEvent");
    jmethodID mk = (*env)->GetMethodID(env, kc, "<init>", "(II)V");
    jmethodID disp = (*env)->GetMethodID(env, gViewCls, "dispatchKeyEvent", "(Landroid/view/KeyEvent;)Z");
    jobject down = (*env)->NewObject(env, kc, mk, (jint)0, (jint)code);
    jobject up = (*env)->NewObject(env, kc, mk, (jint)1, (jint)code);
    (*env)->CallBooleanMethod(env, v, disp, down);
    (*env)->CallBooleanMethod(env, v, disp, up);
    (*env)->DeleteLocalRef(env, down);
    (*env)->DeleteLocalRef(env, up);
    (*env)->DeleteLocalRef(env, kc);
    check(env, "test_field_key");
    int s = 0, l = 0;
    return ux_and_field_get_selection(handle, node, &s, &l) ? s : -1;
}
/* The app's text into the EditText now (UXTextField.setText), its watcher muted: 1 when what it shows
 * changed, 2 when it already showed it. */
int ux_and_field_set_text(int handle, int node, const char* text) {
    if (handle < 0 || handle >= UXA_MAXW || node < 0 || node >= UXA_MAXN) return 0;
    JNIEnv *env = envNow();
    jobject ed = gCtl[handle][node];
    if (!ed) return 0;
    const char *want = text ? text : "";
    jobject cur = (*env)->CallObjectMethod(env, ed, gEditGetText);
    if (cur) {
        jclass oC = (*env)->FindClass(env, "java/lang/Object");
        jstring js = (jstring)(*env)->CallObjectMethod(env, cur, (*env)->GetMethodID(env, oC, "toString", "()Ljava/lang/String;"));
        const char *cs = js ? (*env)->GetStringUTFChars(env, js, NULL) : NULL;
        int same = cs && strcmp(cs, want) == 0;
        if (cs) (*env)->ReleaseStringUTFChars(env, js, cs);
        if (js) (*env)->DeleteLocalRef(env, js);
        (*env)->DeleteLocalRef(env, oC);
        (*env)->DeleteLocalRef(env, cur);
        if (same) return 2;
    }
    gFieldMute = 1;
    (*env)->CallVoidMethod(env, ed, gEditSetText, (*env)->NewStringUTF(env, want));
    gFieldMute = 0;
    return 1;
}
void ux_and_update_field(int handle, int node) {
    if (!UX_NODE_OK(handle, node)) return;
    JNIEnv *env = envNow();
    jobject ed = gCtl[handle][node];
    char *buf = gFieldBuf[handle][node];
    if (!ed || !buf) return;
    gFieldMute = 1;
    (*env)->CallVoidMethod(env, ed, gEditSetText, (*env)->NewStringUTF(env, buf));
    gFieldMute = 0;
}
/* Android has no platform stepper; the Material idiom is a -/+ button pair.
 * Two REAL Buttons in a horizontal LinearLayout; each click reports through
 * the bridge with the direction folded into the id above the node (UXA_STEP_UP,
 * UXA_STEP_DOWN), which the driver takes off again (uxAndFireControl).  The
 * driver decodes and steps the peer — the value lives neutral-side, shown
 * by whatever field the app pairs the stepper with (the mac arrangement). */
static jobject stepHalf(JNIEnv *env, const char *label, int id) {
    jobject b = (*env)->NewObject(env, gBtnCls, gBtnInit, gActivity);
    (*env)->CallVoidMethod(env, b, gBtnSetText, (*env)->NewStringUTF(env, label));
    jmethodID minH = (*env)->GetMethodID(env, gBtnCls, "setMinHeight", "(I)V");
    jmethodID minMH = (*env)->GetMethodID(env, gBtnCls, "setMinimumHeight", "(I)V");
    jmethodID minW = (*env)->GetMethodID(env, gBtnCls, "setMinWidth", "(I)V");
    jmethodID minMW = (*env)->GetMethodID(env, gBtnCls, "setMinimumWidth", "(I)V");
    jmethodID pad = (*env)->GetMethodID(env, gBtnCls, "setPadding", "(IIII)V");
    (*env)->CallVoidMethod(env, b, minH, 0);  (*env)->CallVoidMethod(env, b, minMH, 0);
    (*env)->CallVoidMethod(env, b, minW, 0);  (*env)->CallVoidMethod(env, b, minMW, 0);
    (*env)->CallVoidMethod(env, b, pad, 0, 0, 0, 0);
    jobject br = (*env)->NewObject(env, gBridgeCls, gBridgeInit, id);
    (*env)->CallVoidMethod(env, b, gSetOnClick, br);
    return b;
}
void ux_and_make_stepper(int handle, int node, int x, int y, int w, int h) {
    if (!UX_NODE_OK(handle, node)) return;
    JNIEnv *env = envNow();
    jmethodID linInit = (*env)->GetMethodID(env, gLinearCls, "<init>", "(Landroid/content/Context;)V");
    jmethodID setOrient = (*env)->GetMethodID(env, gLinearCls, "setOrientation", "(I)V");
    jmethodID addV = (*env)->GetMethodID(env, gLinearCls, "addView", "(Landroid/view/View;II)V");
    jobject box = (*env)->NewObject(env, gLinearCls, linInit, gActivity);
    (*env)->CallVoidMethod(env, box, setOrient, 0);   /* horizontal */
    int half = PX(w) / 2;
    (*env)->CallVoidMethod(env, box, addV, stepHalf(env, "\xe2\x88\x92", UXA_ID(handle, node | UXA_STEP_DOWN)), half, PX(h));
    (*env)->CallVoidMethod(env, box, addV, stepHalf(env, "+",              UXA_ID(handle, node | UXA_STEP_UP)), half, PX(h));
    place(env, handle, node, box, x, y, w, h);
    check(env, "make_stepper");
}

/* ── the scroll container: a real ScrollView (UXBridge.scroller) ── */
static jmethodID bridgeStatic(JNIEnv *env, const char *name, const char *sig) {
    return (*env)->GetStaticMethodID(env, gBridgeCls, name, sig);
}
void ux_and_make_scroll(int handle, int node, int x, int y, int w, int h, int contentH, void *sv, int docX, int docY) {
    JNIEnv *env = envNow();
    if (handle <= 0 || handle >= UXA_MAXW || node <= 0 || node >= UXA_MAXN || gCtl[handle][node] || !gWinV[handle]) return;
    jobject draw = (*env)->NewObject(env, gDrawCls, gDrawInit, gActivity, UXA_ID(handle, node));
    jobject s = (*env)->CallStaticObjectMethod(env, gBridgeCls, bridgeStatic(env, "scroller",
                    "(Landroid/app/Activity;Landroid/view/View;III)Landroid/view/View;"), gActivity, draw, PX(w), PX(h), PX(contentH));
    if (!check(env, "make_scroll") || !s) return;
    UXAndScrollRec *r = &gScroll[handle][node];
    r->draw = (*env)->NewGlobalRef(env, draw);
    r->sv = sv;
    r->docX = docX;
    r->docY = docY;
    place(env, handle, node, s, x, y, w, h);
    check(env, "place scroll");
}
void ux_and_scroll_reload(int handle, int node, int w, int h, int contentH, int docX, int docY) {
    JNIEnv *env = envNow();
    if (node <= 0 || node >= UXA_MAXN || !gCtl[handle][node] || !gScroll[handle][node].draw) return;
    gScroll[handle][node].docX = docX;
    gScroll[handle][node].docY = docY;
    (*env)->CallStaticVoidMethod(env, gBridgeCls, bridgeStatic(env, "scrollerReload", "(Landroid/view/View;III)V"),
                                 gCtl[handle][node], PX(w), PX(h), PX(contentH));
    check(env, "scroll reload");
}
void ux_and_scroll_set(int handle, int node, int px) {
    JNIEnv *env = envNow();
    if (node <= 0 || node >= UXA_MAXN || !gScroll[handle][node].draw) return;
    (*env)->CallStaticVoidMethod(env, gBridgeCls, bridgeStatic(env, "scrollerSet", "(Landroid/view/View;I)V"), gCtl[handle][node], PX(px));
    check(env, "scroll set");
}
int ux_and_scroll_get(int handle, int node) {
    JNIEnv *env = envNow();
    if (node <= 0 || node >= UXA_MAXN || !gScroll[handle][node].draw) return 0;
    jint px = (*env)->CallStaticIntMethod(env, gBridgeCls, bridgeStatic(env, "scrollerGet", "(Landroid/view/View;)I"), gCtl[handle][node]);
    return (int)(px / gDensity + 0.5f);
}
void ux_and_scroll_style(int handle, int node, int radius, int rgb) {
    JNIEnv *env = envNow();
    if (node <= 0 || node >= UXA_MAXN || !gScroll[handle][node].draw) return;
    (*env)->CallStaticVoidMethod(env, gBridgeCls, bridgeStatic(env, "scrollerStyle", "(Landroid/view/View;FIF)V"),
                                 gCtl[handle][node], (jfloat)(radius * gDensity), rgb, (jfloat)gDensity);
    check(env, "scroll style");
}
/* A native control inside a scroll view goes into its document, so it scrolls and clips with it. */
void ux_and_reparent_to_scroll(int handle, int node, int scrollNode, int ax, int ay, int aw, int ah) {
    JNIEnv *env = envNow();
    if (node >= UXA_MAXN || scrollNode <= 0 || scrollNode >= UXA_MAXN || !gCtl[handle][node] || !gScroll[handle][scrollNode].draw) return;
    UXAndScrollRec *r = &gScroll[handle][scrollNode];
    (*env)->CallStaticVoidMethod(env, gBridgeCls, bridgeStatic(env, "scrollerAdopt", "(Landroid/view/View;Landroid/view/View;IIII)V"),
                                 gCtl[handle][scrollNode], gCtl[handle][node], PX(ax - r->docX), PX(ay - r->docY), PX(aw), PX(ah));
    /* a list or a scroll view in the document scrolls itself first, then hands the rest to the page */
    jclass vC = (*env)->FindClass(env, "android/view/View");
    (*env)->CallVoidMethod(env, gCtl[handle][node], (*env)->GetMethodID(env, vC, "setNestedScrollingEnabled", "(Z)V"), (jboolean)1);
    check(env, "scroll adopt");
    gInDoc[handle][node] = (unsigned short)(scrollNode + 1);
}
/* Tests: the container is a ScrollView; a control is in its document; and where a point of the
 * document (in the toolkit's coordinates) is on the screen now, in pixels, for a real tap there. */
int ux_and_test_scroll_native(int handle, int node) {
    return node > 0 && node < UXA_MAXN && gScroll[handle][node].draw && gCtl[handle][node] ? 1 : 0;
}
int ux_and_test_in_scroll_doc(int handle, int node, int scrollNode) {
    JNIEnv *env = envNow();
    if (node >= UXA_MAXN || scrollNode <= 0 || scrollNode >= UXA_MAXN || !gCtl[handle][node] || !gScroll[handle][scrollNode].draw) return 0;
    return (*env)->CallStaticBooleanMethod(env, gBridgeCls, bridgeStatic(env, "scrollerHolds", "(Landroid/view/View;Landroid/view/View;)Z"),
                                           gCtl[handle][scrollNode], gCtl[handle][node]) ? 1 : 0;
}
void ux_and_test_doc_screen(int handle, int node, int x, int y, int *sx, int *sy) {
    JNIEnv *env = envNow();
    *sx = *sy = -1;
    if (node <= 0 || node >= UXA_MAXN || !gScroll[handle][node].draw) return;
    jintArray a = (*env)->NewIntArray(env, 2);
    jclass vc = (*env)->FindClass(env, "android/view/View");
    (*env)->CallVoidMethod(env, gScroll[handle][node].draw, (*env)->GetMethodID(env, vc, "getLocationOnScreen", "([I)V"), a);
    jint v[2];
    (*env)->GetIntArrayRegion(env, a, 0, 2, v);
    (*env)->DeleteLocalRef(env, a);
    UXAndScrollRec *r = &gScroll[handle][node];
    *sx = v[0] + PX(x - r->docX);
    *sy = v[1] + PX(y - r->docY);
}

/* ── the toolbar: a real android.widget.Toolbar (UXBridge.toolbar) ── */
void ux_and_make_toolbar(int handle, int node, int x, int y, int w, int h) {
    if (!UX_NODE_OK(handle, node)) return;
    JNIEnv *env = envNow();
    jmethodID mk = (*env)->GetStaticMethodID(env, gBridgeCls, "toolbar", "(Landroid/app/Activity;I)Landroid/view/View;");
    if (!check(env, "toolbar method") || !mk) return;
    jobject t = (*env)->CallStaticObjectMethod(env, gBridgeCls, mk, gActivity, UXA_ID(handle, node));
    if (!check(env, "make_toolbar") || !t) return;
    place(env, handle, node, t, x, y, w, h);
    check(env, "place toolbar");
}
/* type: UXTB_ITEM (0) is added; spaces, flexible spaces and separators have no counterpart */
void ux_and_toolbar_add(int handle, int node, int type, const char *label, int tag) {
    if (!UX_NODE_OK(handle, node)) return;
    JNIEnv *env = envNow();
    if (!gCtl[handle][node] || type != 0) return;
    jmethodID m = (*env)->GetStaticMethodID(env, gBridgeCls, "toolbarAdd", "(Landroid/view/View;Ljava/lang/String;I)V");
    jstring s = (*env)->NewStringUTF(env, label ? label : "");
    (*env)->CallStaticVoidMethod(env, gBridgeCls, m, gCtl[handle][node], s, tag);
    (*env)->DeleteLocalRef(env, s);
    check(env, "toolbar add");
}
/* Grey out (on 0) or enable the toolbar item with this tag (UXToolbar.setItemEnabled). */
void ux_and_toolbar_set_enabled(int handle, int node, int tag, int on) {
    if (!UX_NODE_OK(handle, node)) return;
    JNIEnv *env = envNow();
    if (!gCtl[handle][node]) return;
    jmethodID m = (*env)->GetStaticMethodID(env, gBridgeCls, "toolbarSetEnabled", "(Landroid/view/View;IZ)V");
    (*env)->CallStaticVoidMethod(env, gBridgeCls, m, gCtl[handle][node], tag, on ? JNI_TRUE : JNI_FALSE);
    check(env, "toolbar set enabled");
}
/* For tests: 1 if the toolbar item with this tag is enabled, 0 if greyed out, -1 if none. */
int ux_and_test_toolbar_item_enabled(int handle, int node, int tag) {
    if (!UX_NODE_OK(handle, node)) return 0;
    JNIEnv *env = envNow();
    if (!gCtl[handle][node]) return -1;
    jmethodID m = (*env)->GetStaticMethodID(env, gBridgeCls, "toolbarIsEnabled", "(Landroid/view/View;I)I");
    int r = (*env)->CallStaticIntMethod(env, gBridgeCls, m, gCtl[handle][node], tag);
    check(env, "toolbar is enabled");
    return r;
}
/* A search item: a SearchView in the toolbar's menu (the bridge's toolbarAddSearch). */
void ux_and_toolbar_add_search(int handle, int node, int tag, const char *hint, int width) {
    if (!UX_NODE_OK(handle, node)) return;
    JNIEnv *env = envNow();
    if (!gCtl[handle][node]) return;
    jmethodID m = (*env)->GetStaticMethodID(env, gBridgeCls, "toolbarAddSearch", "(Landroid/view/View;ILjava/lang/String;II)V");
    jstring s = (*env)->NewStringUTF(env, hint ? hint : "");
    (*env)->CallStaticVoidMethod(env, gBridgeCls, m, gCtl[handle][node], UXA_ID(handle, node), s, tag, PX(width));
    (*env)->DeleteLocalRef(env, s);
    check(env, "toolbar add search");
}
void ux_and_toolbar_search_set(int handle, int node, int tag, const char *text) {
    if (!UX_NODE_OK(handle, node)) return;
    JNIEnv *env = envNow();
    jmethodID m = (*env)->GetStaticMethodID(env, gBridgeCls, "toolbarSearchSet", "(IILjava/lang/String;)V");
    jstring s = (*env)->NewStringUTF(env, text ? text : "");
    (*env)->CallStaticVoidMethod(env, gBridgeCls, m, UXA_ID(handle, node), tag, s);
    (*env)->DeleteLocalRef(env, s);
    check(env, "toolbar search set");
}
/* The keyboard in a toolbar SearchView (opened if iconified), its query selected so typing replaces it. */
int ux_and_toolbar_search_focus(int handle, int node, int tag) {
    if (!UX_NODE_OK(handle, node)) return 0;
    JNIEnv *env = envNow();
    jmethodID m = (*env)->GetStaticMethodID(env, gBridgeCls, "toolbarSearchFocus", "(II)Z");
    jboolean r = (*env)->CallStaticBooleanMethod(env, gBridgeCls, m, UXA_ID(handle, node), tag);
    if (!check(env, "toolbar search focus")) return 0;
    return r ? 1 : 0;
}
int ux_and_toolbar_search_has_focus(int handle, int node, int tag) {
    if (!UX_NODE_OK(handle, node)) return 0;
    JNIEnv *env = envNow();
    jmethodID m = (*env)->GetStaticMethodID(env, gBridgeCls, "toolbarSearchHasFocus", "(II)Z");
    jboolean r = (*env)->CallStaticBooleanMethod(env, gBridgeCls, m, UXA_ID(handle, node), tag);
    if (!check(env, "toolbar search has focus")) return 0;
    return r ? 1 : 0;
}
/* For the tests: text typed into the search field, replacing its selection as a key does. */
void ux_and_test_toolbar_search_insert(int handle, int node, int tag, const char *text) {
    if (!UX_NODE_OK(handle, node)) return;
    JNIEnv *env = envNow();
    jmethodID m = (*env)->GetStaticMethodID(env, gBridgeCls, "toolbarSearchInsert", "(IILjava/lang/String;)V");
    jstring s = (*env)->NewStringUTF(env, text ? text : "");
    (*env)->CallStaticVoidMethod(env, gBridgeCls, m, UXA_ID(handle, node), tag, s);
    (*env)->DeleteLocalRef(env, s);
    check(env, "toolbar search insert");
}
/* For the tests: a search field as "SearchView|hint|query", and the user typing or pressing Return. */
int ux_and_test_toolbar_search(int handle, int node, int tag, char *out, int cap) {
    if (!UX_NODE_OK(handle, node)) return 0;
    JNIEnv *env = envNow();
    if (cap > 0) out[0] = 0;
    jmethodID m = (*env)->GetStaticMethodID(env, gBridgeCls, "toolbarSearchInfo", "(II)Ljava/lang/String;");
    jstring s = (jstring)(*env)->CallStaticObjectMethod(env, gBridgeCls, m, UXA_ID(handle, node), tag);
    if (!check(env, "toolbar search info") || !s) return 0;
    const char *u = (*env)->GetStringUTFChars(env, s, NULL);
    snprintf(out, (size_t)cap, "%s", u ? u : "");
    (*env)->ReleaseStringUTFChars(env, s, u);
    return out[0] != 0;
}
void ux_and_test_toolbar_search_type(int handle, int node, int tag, const char *text, int submit) {
    if (!UX_NODE_OK(handle, node)) return;
    JNIEnv *env = envNow();
    jmethodID m = (*env)->GetStaticMethodID(env, gBridgeCls, "toolbarSearchType", "(IILjava/lang/String;Z)V");
    jstring s = (*env)->NewStringUTF(env, text ? text : "");
    (*env)->CallStaticVoidMethod(env, gBridgeCls, m, UXA_ID(handle, node), tag, s, (jboolean)(submit != 0));
    (*env)->DeleteLocalRef(env, s);
    check(env, "toolbar search type");
}
/* A toolbar item's picture, after it is added: an Android system drawable by name (a field of
 * android.R.drawable), or the app's own (w x h pixels of 0xAARRGGBB).  The item is a MenuItem of the
 * Toolbar's menu, found by its tag. */
static jobject andToolbarItem(JNIEnv *env, int handle, int node, int tag) {
    if (!gCtl[handle][node]) return NULL;
    jclass tbC = (*env)->FindClass(env, "android/widget/Toolbar");
    jobject menu = (*env)->CallObjectMethod(env, gCtl[handle][node],
                                            (*env)->GetMethodID(env, tbC, "getMenu", "()Landroid/view/Menu;"));
    if (!menu) return NULL;
    jclass mC = (*env)->FindClass(env, "android/view/Menu");
    return (*env)->CallObjectMethod(env, menu, (*env)->GetMethodID(env, mC, "findItem", "(I)Landroid/view/MenuItem;"), tag);
}
void ux_and_toolbar_icon(int handle, int node, int tag, const char *drawable) {
    if (!UX_NODE_OK(handle, node)) return;
    JNIEnv *env = envNow();
    if (!drawable || !drawable[0]) return;
    jobject it = andToolbarItem(env, handle, node, tag);
    jclass rC = (*env)->FindClass(env, "android/R$drawable");
    jfieldID f = rC ? (*env)->GetStaticFieldID(env, rC, drawable, "I") : NULL;
    if (!it || !f) { (*env)->ExceptionClear(env); return; }
    jint id = (*env)->GetStaticIntField(env, rC, f);
    jclass miC = (*env)->FindClass(env, "android/view/MenuItem");
    (*env)->CallObjectMethod(env, it, (*env)->GetMethodID(env, miC, "setIcon", "(I)Landroid/view/MenuItem;"), id);
    check(env, "toolbar icon");
}
void ux_and_toolbar_pixels(int handle, int node, int tag, const unsigned int *argb, int w, int h) {
    if (!UX_NODE_OK(handle, node)) return;
    JNIEnv *env = envNow();
    jobject it = andToolbarItem(env, handle, node, tag);
    if (!it || !argb || w <= 0 || h <= 0) return;
    jintArray px = (*env)->NewIntArray(env, w * h);
    (*env)->SetIntArrayRegion(env, px, 0, w * h, (const jint *)argb);
    jclass cfgC = (*env)->FindClass(env, "android/graphics/Bitmap$Config");
    jobject argb8888 = (*env)->GetStaticObjectField(env, cfgC,
                           (*env)->GetStaticFieldID(env, cfgC, "ARGB_8888", "Landroid/graphics/Bitmap$Config;"));
    jclass bmC = (*env)->FindClass(env, "android/graphics/Bitmap");
    jobject bm = (*env)->CallStaticObjectMethod(env, bmC, (*env)->GetStaticMethodID(env, bmC, "createBitmap",
                     "([IIILandroid/graphics/Bitmap$Config;)Landroid/graphics/Bitmap;"), px, w, h, argb8888);
    jclass actC = (*env)->GetObjectClass(env, gActivity);
    jobject res = (*env)->CallObjectMethod(env, gActivity,
                      (*env)->GetMethodID(env, actC, "getResources", "()Landroid/content/res/Resources;"));
    jclass bdC = (*env)->FindClass(env, "android/graphics/drawable/BitmapDrawable");
    jobject bd = (*env)->NewObject(env, bdC, (*env)->GetMethodID(env, bdC, "<init>",
                     "(Landroid/content/res/Resources;Landroid/graphics/Bitmap;)V"), res, bm);
    jclass miC = (*env)->FindClass(env, "android/view/MenuItem");
    (*env)->CallObjectMethod(env, it, (*env)->GetMethodID(env, miC, "setIcon",
                             "(Landroid/graphics/drawable/Drawable;)Landroid/view/MenuItem;"), bd);
    check(env, "toolbar pixels");
}
/* tests: whether the toolbar item with this tag shows a picture */
int ux_and_test_toolbar_has_icon(int handle, int node, int tag) {
    if (!UX_NODE_OK(handle, node)) return 0;
    JNIEnv *env = envNow();
    jobject it = andToolbarItem(env, handle, node, tag);
    if (!it) return 0;
    jclass miC = (*env)->FindClass(env, "android/view/MenuItem");
    jobject d = (*env)->CallObjectMethod(env, it, (*env)->GetMethodID(env, miC, "getIcon", "()Landroid/graphics/drawable/Drawable;"));
    return d ? 1 : 0;
}
int ux_and_test_toolbar_count(int handle, int node) {
    if (!UX_NODE_OK(handle, node)) return 0;
    JNIEnv *env = envNow();
    if (!gCtl[handle][node]) return -1;
    jmethodID m = (*env)->GetStaticMethodID(env, gBridgeCls, "toolbarCount", "(Landroid/view/View;)I");
    return (*env)->CallStaticIntMethod(env, gBridgeCls, m, gCtl[handle][node]);
}
int ux_and_test_toolbar_title_is(int handle, int node, int i, const char *want) {
    if (!UX_NODE_OK(handle, node)) return 0;
    JNIEnv *env = envNow();
    if (!gCtl[handle][node]) return 0;
    jmethodID m = (*env)->GetStaticMethodID(env, gBridgeCls, "toolbarTitle", "(Landroid/view/View;I)Ljava/lang/String;");
    jstring t = (jstring)(*env)->CallStaticObjectMethod(env, gBridgeCls, m, gCtl[handle][node], i);
    const char *u = t ? (*env)->GetStringUTFChars(env, t, NULL) : "";
    int same = strcmp(u, want ? want : "") == 0;
    if (t) (*env)->ReleaseStringUTFChars(env, t, u);
    return same;
}

/* ── the segmented control: native ToggleButtons in a row (UXBridge.segmented) ── */
void ux_and_make_segmented(int handle, int node, int x, int y, int w, int h, int nseg, int multi) {
    if (!UX_NODE_OK(handle, node)) return;
    JNIEnv *env = envNow();
    jmethodID mk = (*env)->GetStaticMethodID(env, gBridgeCls, "segmented", "(Landroid/app/Activity;IIIIZ)Landroid/view/View;");
    if (!check(env, "segmented method") || !mk) return;
    jobject box = (*env)->CallStaticObjectMethod(env, gBridgeCls, mk, gActivity, UXA_ID(handle, node), nseg, PX(w), PX(h),
                                                 (jboolean)(multi != 0));
    if (!check(env, "make_segmented") || !box) return;
    place(env, handle, node, box, x, y, w, h);
    check(env, "place segmented");
}
/* Segments added, removed or relabelled after the control was made: the control made again with nseg
 * segments, in place (their labels and the selection follow from the driver). */
void ux_and_seg_reset(int handle, int node, int x, int y, int w, int h, int nseg, int multi) {
    if (!UX_NODE_OK(handle, node)) return;
    JNIEnv *env = envNow();
    if (handle <= 0 || handle >= UXA_MAXW || !gCtl[handle][node] || !gWinV[handle]) return;
    (*env)->CallVoidMethod(env, gWinV[handle], gRemoveView, gCtl[handle][node]);
    (*env)->DeleteGlobalRef(env, gCtl[handle][node]);
    gCtl[handle][node] = NULL;
    check(env, "seg reset");
    ux_and_make_segmented(handle, node, x, y, w, h, nseg, multi);
}
void ux_and_seg_set_label(int handle, int node, int seg, const char *label) {
    if (!UX_NODE_OK(handle, node)) return;
    JNIEnv *env = envNow();
    if (!gCtl[handle][node]) return;
    jmethodID m = (*env)->GetStaticMethodID(env, gBridgeCls, "segLabel", "(Landroid/view/View;ILjava/lang/String;)V");
    jstring s = (*env)->NewStringUTF(env, label ? label : "");
    (*env)->CallStaticVoidMethod(env, gBridgeCls, m, gCtl[handle][node], seg, s);
    (*env)->DeleteLocalRef(env, s);
    check(env, "seg label");
}
/* one segment's state, from the model */
void ux_and_seg_set(int handle, int node, int seg, int on) {
    if (!UX_NODE_OK(handle, node)) return;
    JNIEnv *env = envNow();
    if (!gCtl[handle][node]) return;
    jmethodID m = (*env)->GetStaticMethodID(env, gBridgeCls, "segSet", "(Landroid/view/View;IZ)V");
    (*env)->CallStaticVoidMethod(env, gBridgeCls, m, gCtl[handle][node], seg, (jboolean)(on != 0));
    check(env, "seg set");
}
/* tests: the native control's segments, checked segment, a label, and a segment's screen centre */
int ux_and_test_seg_count(int handle, int node) {
    if (!UX_NODE_OK(handle, node)) return 0;
    JNIEnv *env = envNow();
    if (!gCtl[handle][node]) return -1;
    jmethodID m = (*env)->GetStaticMethodID(env, gBridgeCls, "segCount", "(Landroid/view/View;)I");
    return (*env)->CallStaticIntMethod(env, gBridgeCls, m, gCtl[handle][node]);
}
/* Test: a native control's value as Android holds it -- a toggle 0/1, a SeekBar's or ProgressBar's
 * progress, a Spinner's selected position (-9999: none).  A SeekBar is a ProgressBar, so it is
 * asked first only for clarity. */
int ux_and_test_native_value(int handle, int node) {
    if (!UX_NODE_OK(handle, node)) return 0;
    JNIEnv *env = envNow();
    jobject c = gCtl[handle][node];
    if (!c) return -9999;
    if ((*env)->IsInstanceOf(env, c, gCompoundCls))
        return (*env)->CallBooleanMethod(env, c, (*env)->GetMethodID(env, gCompoundCls, "isChecked", "()Z")) ? 1 : 0;
    if ((*env)->IsInstanceOf(env, c, gProgCls))
        return (*env)->CallIntMethod(env, c, (*env)->GetMethodID(env, gProgCls, "getProgress", "()I"));
    if ((*env)->IsInstanceOf(env, c, gSpinCls)) {
        jclass av = (*env)->FindClass(env, "android/widget/AdapterView");
        int pos = (*env)->CallIntMethod(env, c, (*env)->GetMethodID(env, av, "getSelectedItemPosition", "()I"));
        (*env)->DeleteLocalRef(env, av);
        return pos;
    }
    return -9999;
}
int ux_and_test_seg_selected(int handle, int node) {
    if (!UX_NODE_OK(handle, node)) return 0;
    JNIEnv *env = envNow();
    if (!gCtl[handle][node]) return -2;
    jmethodID m = (*env)->GetStaticMethodID(env, gBridgeCls, "segSelected", "(Landroid/view/View;)I");
    return (*env)->CallStaticIntMethod(env, gBridgeCls, m, gCtl[handle][node]);
}
int ux_and_test_seg_text_is(int handle, int node, int seg, const char *want) {
    if (!UX_NODE_OK(handle, node)) return 0;
    JNIEnv *env = envNow();
    if (!gCtl[handle][node]) return 0;
    jmethodID m = (*env)->GetStaticMethodID(env, gBridgeCls, "segText", "(Landroid/view/View;I)Ljava/lang/String;");
    jstring t = (jstring)(*env)->CallStaticObjectMethod(env, gBridgeCls, m, gCtl[handle][node], seg);
    const char *u = t ? (*env)->GetStringUTFChars(env, t, NULL) : "";
    int same = strcmp(u, want ? want : "") == 0;
    if (t) (*env)->ReleaseStringUTFChars(env, t, u);
    return same;
}
void ux_and_test_seg_centre(int handle, int node, int seg, int *x, int *y) {
    if (!UX_NODE_OK(handle, node)) return;
    JNIEnv *env = envNow();
    *x = *y = -1;
    if (!gCtl[handle][node]) return;
    jmethodID m = (*env)->GetStaticMethodID(env, gBridgeCls, "segCentre", "(Landroid/view/View;I)[I");
    jintArray a = (jintArray)(*env)->CallStaticObjectMethod(env, gBridgeCls, m, gCtl[handle][node], seg);
    if (!a) return;
    jint v[2];
    (*env)->GetIntArrayRegion(env, a, 0, 2, v);
    *x = v[0];
    *y = v[1];
}

/* the rigs' value pokes: set natively AND report as the platform would */
void ux_and_test_set_slider(int handle, int node, int val) {
    if (!UX_NODE_OK(handle, node)) return;
    ux_and_set_slider_value(handle, node, val);
    if (gValueChanged) gValueChanged(handle, node, val);
}
void ux_and_set_control_frame(int handle, int node, int x, int y, int w, int h);
void ux_and_set_control_hidden(int handle, int node, int on);
/* The part of a control its clipping views leave (x, y, w, h in the control, toolkit units; on 0: all of
 * it): View.setClipBounds, so the rest is not drawn.  One cut away whole takes no touches. */
static unsigned char gClipped[UXA_MAXW][UXA_MAXN], gClipAway[UXA_MAXW][UXA_MAXN];
static jclass loadAppClass(JNIEnv *env, const char *name);
static jclass gClipTouchCls;
void ux_and_set_control_clip(int handle, int node, int x, int y, int w, int h, int on) {
    if (!UX_NODE_OK(handle, node) || !gCtl[handle][node] || (!on && !gClipped[handle][node])) return;
    JNIEnv *env = envNow();
    gClipped[handle][node] = on != 0;
    jclass vC = (*env)->FindClass(env, "android/view/View");
    jobject r = NULL;
    if (on) {
        jclass rC = (*env)->FindClass(env, "android/graphics/Rect");
        r = (*env)->NewObject(env, rC, (*env)->GetMethodID(env, rC, "<init>", "(IIII)V"),
                              PX(x), PX(y), PX(x + (w > 0 ? w : 0)), PX(y + (h > 0 ? h : 0)));
    }
    (*env)->CallVoidMethod(env, gCtl[handle][node], (*env)->GetMethodID(env, vC, "setClipBounds", "(Landroid/graphics/Rect;)V"), r);
    /* a press in the part cut away goes to what is under it, not to the control (UXClipTouch) */
    if (!gClipTouchCls) gClipTouchCls = loadAppClass(env, "UXClipTouch");
    if (gClipTouchCls)
        (*env)->CallStaticVoidMethod(env, gClipTouchCls, (*env)->GetStaticMethodID(env, gClipTouchCls, "set", "(Landroid/view/View;Z)V"),
                                     gCtl[handle][node], (jboolean)(on != 0));
    int away = on && (w <= 0 || h <= 0);
    if (away != gClipAway[handle][node]) {
        gClipAway[handle][node] = (unsigned char)away;
        (*env)->CallVoidMethod(env, gCtl[handle][node], (*env)->GetMethodID(env, vC, "setClickable", "(Z)V"), (jboolean)!away);
    }
    if (r) (*env)->DeleteLocalRef(env, r);
    check(env, "set_control_clip");
}
/* For tests: a press and its release at (x, y) of a window's content (toolkit units), through the
 * activity's root view as a finger's would come: what takes it is what the platform's touch dispatch
 * (and UXClipTouch) gives it to. */
void ux_and_test_tap_at(int handle, int x, int y) {
    if (handle <= 0 || handle >= UXA_MAXW || !gWinV[handle] || !gRoot) return;
    JNIEnv *env = envNow();
    jclass vC = (*env)->FindClass(env, "android/view/View");
    jmethodID loc = (*env)->GetMethodID(env, vC, "getLocationOnScreen", "([I)V");
    jintArray a = (*env)->NewIntArray(env, 2), b = (*env)->NewIntArray(env, 2);
    (*env)->CallVoidMethod(env, gWinV[handle], loc, a);
    (*env)->CallVoidMethod(env, gRoot, loc, b);
    jint wa[2], rb[2];
    (*env)->GetIntArrayRegion(env, a, 0, 2, wa);
    (*env)->GetIntArrayRegion(env, b, 0, 2, rb);
    (*env)->DeleteLocalRef(env, a); (*env)->DeleteLocalRef(env, b);
    float fx = (float)(wa[0] - rb[0] + PX(x)), fy = (float)(wa[1] - rb[1] + PX(y));
    jclass meC = (*env)->FindClass(env, "android/view/MotionEvent");
    jmethodID obtain = (*env)->GetStaticMethodID(env, meC, "obtain", "(JJIFFI)Landroid/view/MotionEvent;");
    jmethodID recycle = (*env)->GetMethodID(env, meC, "recycle", "()V");
    jclass sc = (*env)->FindClass(env, "android/os/SystemClock");
    jlong t = (*env)->CallStaticLongMethod(env, sc, (*env)->GetStaticMethodID(env, sc, "uptimeMillis", "()J"));
    jmethodID disp = (*env)->GetMethodID(env, vC, "dispatchTouchEvent", "(Landroid/view/MotionEvent;)Z");
    for (int k = 0; k < 2; k++) {
        jobject ev = (*env)->CallStaticObjectMethod(env, meC, obtain, t, t + k * 50, (jint)(k == 0 ? 0 /* DOWN */ : 1 /* UP */), fx, fy, (jint)0);
        (*env)->CallBooleanMethod(env, gRoot, disp, ev);
        (*env)->CallVoidMethod(env, ev, recycle);
        (*env)->DeleteLocalRef(env, ev);
    }
    check(env, "test_press");
}
/* For tests: the clip's rectangle in pixels (w -1: none). */
void ux_and_test_control_clip(int handle, int node, int *x, int *y, int *w, int *h) {
    *x = *y = *h = 0; *w = -1;
    if (!UX_NODE_OK(handle, node) || !gCtl[handle][node]) return;
    JNIEnv *env = envNow();
    jclass vC = (*env)->FindClass(env, "android/view/View");
    jobject r = (*env)->CallObjectMethod(env, gCtl[handle][node], (*env)->GetMethodID(env, vC, "getClipBounds", "()Landroid/graphics/Rect;"));
    if (!r) return;
    jclass rC = (*env)->GetObjectClass(env, r);
    jint l = (*env)->GetIntField(env, r, (*env)->GetFieldID(env, rC, "left", "I")), t = (*env)->GetIntField(env, r, (*env)->GetFieldID(env, rC, "top", "I"));
    jint rr = (*env)->GetIntField(env, r, (*env)->GetFieldID(env, rC, "right", "I")), b = (*env)->GetIntField(env, r, (*env)->GetFieldID(env, rC, "bottom", "I"));
    *x = l; *y = t; *w = rr - l; *h = b - t;
    (*env)->DeleteLocalRef(env, r);
}
void ux_and_make_shield(int handle, int node, int x, int y, int w, int h, int hidden) {
    JNIEnv *env = envNow();
    if (!gWinV[handle] || node < 0 || node >= UXA_MAXN) return;
    if (!gCtl[handle][node]) {
        jobject v = (*env)->NewObject(env, gDrawCls, gDrawInit, gActivity, UXA_ID(handle, UXA_SHIELD));
        place(env, handle, node, v, x, y, w, h);
        /* Above every control in Z, not only in child order: Android dispatches a touch to the
         * highest-Z child first, and a Material Button carries elevation, so a later sibling at Z 0
         * would still lose the touch to it. */
        (*env)->CallVoidMethod(env, v, (*env)->GetMethodID(env, gViewCls, "setTranslationZ", "(F)V"), (jfloat)PX(1000));
        gShieldNode[handle] = node + 1;
        check(env, "make_shield");
    } else {
        ux_and_set_control_frame(handle, node, x, y, w, h);
        jobject lp = (*env)->CallObjectMethod(env, gCtl[handle][node],
            (*env)->GetMethodID(env, gViewCls, "getLayoutParams", "()Landroid/view/ViewGroup$LayoutParams;"));
        if (lp) {
            jclass lc = (*env)->GetObjectClass(env, lp);
            (*env)->SetIntField(env, lp, (*env)->GetFieldID(env, lc, "width", "I"), PX(w));
            (*env)->SetIntField(env, lp, (*env)->GetFieldID(env, lc, "height", "I"), PX(h));
            (*env)->CallVoidMethod(env, gCtl[handle][node], (*env)->GetMethodID(env, gViewCls, "requestLayout", "()V"));
        }
    }
    gShieldX[handle] = x;
    gShieldY[handle] = y;
    /* hidden, it must stop shielding (GONE takes no touches) */
    ux_and_set_control_hidden(handle, node, hidden);
}
/* controls realized after the shield would be above it: raised at the end of each realize */
void ux_and_raise_shield(int handle) {
    JNIEnv *env = envNow();
    int node = gShieldNode[handle] - 1;
    if (node >= 0 && gCtl[handle][node])
        (*env)->CallVoidMethod(env, gCtl[handle][node], (*env)->GetMethodID(env, gViewCls, "bringToFront", "()V"));
}
/* Test: the screen point at the centre of a node's native view (for an adb input tap) */
void ux_and_test_node_centre(int handle, int node, int *x, int *y) {
    if (!UX_NODE_OK(handle, node)) return;
    JNIEnv *env = envNow();
    *x = *y = -1;
    jobject c = gCtl[handle][node];
    if (!c) return;
    jintArray a = (*env)->NewIntArray(env, 2);
    (*env)->CallVoidMethod(env, c, (*env)->GetMethodID(env, gViewCls, "getLocationOnScreen", "([I)V"), a);
    jint v[2];
    (*env)->GetIntArrayRegion(env, a, 0, 2, v);
    *x = v[0] + (*env)->CallIntMethod(env, c, (*env)->GetMethodID(env, gViewCls, "getWidth", "()I")) / 2;
    *y = v[1] + (*env)->CallIntMethod(env, c, (*env)->GetMethodID(env, gViewCls, "getHeight", "()I")) / 2;
    (*env)->DeleteLocalRef(env, a);
}
void ux_and_set_control_frame(int handle, int node, int x, int y, int w, int h) {
    if (!UX_NODE_OK(handle, node)) return;
    JNIEnv *env = envNow();
    jobject c = gCtl[handle][node];
    if (!c) return;
    int sn = gInDoc[handle][node] - 1;
    if (sn >= 0) { x -= gScroll[handle][sn].docX; y -= gScroll[handle][sn].docY; } /* in its document */
    (*env)->CallVoidMethod(env, c, gSetTransX, (jfloat)PX(x));
    (*env)->CallVoidMethod(env, c, gSetTransY, (jfloat)PX(y));
    /* and its size: a control made at one size (a text view made 0 x 0 before its form was laid out,
       a button retitled wider) kept that size, as only its position moved.  Set only when it
       changed, as a new size relays the view out. */
    jobject lp = (*env)->CallObjectMethod(env, c,
        (*env)->GetMethodID(env, gViewCls, "getLayoutParams", "()Landroid/view/ViewGroup$LayoutParams;"));
    if (lp) {
        jclass lc = (*env)->GetObjectClass(env, lp);
        jfieldID fw = (*env)->GetFieldID(env, lc, "width", "I");
        jfieldID fh = (*env)->GetFieldID(env, lc, "height", "I");
        int pw = PX(w), ph = PX(h);
        if (pw >= 0 && ph >= 0 && ((*env)->GetIntField(env, lp, fw) != pw || (*env)->GetIntField(env, lp, fh) != ph)) {
            (*env)->SetIntField(env, lp, fw, pw);
            (*env)->SetIntField(env, lp, fh, ph);
            (*env)->CallVoidMethod(env, c, (*env)->GetMethodID(env, gViewCls, "setLayoutParams",
                                   "(Landroid/view/ViewGroup$LayoutParams;)V"), lp);
        }
        (*env)->DeleteLocalRef(env, lc);
        (*env)->DeleteLocalRef(env, lp);
    }
    check(env, "set_control_frame");
}
/* For tests: a native control's laid-out size in dp (its layout params; 0: no control there). */
int ux_and_test_control_size(int handle, int node, int *w, int *h) {
    *w = 0; *h = 0;
    if (handle <= 0 || handle >= UXA_MAXW || node < 0 || node >= UXA_MAXN || !gCtl[handle][node]) return 0;
    JNIEnv *env = envNow();
    jobject lp = (*env)->CallObjectMethod(env, gCtl[handle][node],
        (*env)->GetMethodID(env, gViewCls, "getLayoutParams", "()Landroid/view/ViewGroup$LayoutParams;"));
    if (!lp) return 0;
    jclass lc = (*env)->GetObjectClass(env, lp);
    *w = (int)((*env)->GetIntField(env, lp, (*env)->GetFieldID(env, lc, "width", "I")) / gDensity + 0.5f);
    *h = (int)((*env)->GetIntField(env, lp, (*env)->GetFieldID(env, lc, "height", "I")) / gDensity + 0.5f);
    (*env)->DeleteLocalRef(env, lc);
    (*env)->DeleteLocalRef(env, lp);
    return 1;
}
void ux_and_set_control_enabled(int handle, int node, int on) {
    if (!UX_NODE_OK(handle, node)) return;
    JNIEnv *env = envNow();
    if (gCtl[handle][node])
        (*env)->CallVoidMethod(env, gCtl[handle][node], gSetEnabled, (jboolean)(on != 0));
}
void ux_and_set_control_hidden(int handle, int node, int on) {
    if (!UX_NODE_OK(handle, node)) return;
    JNIEnv *env = envNow();
    if (gCtl[handle][node])
        (*env)->CallVoidMethod(env, gCtl[handle][node], gSetVisibility, on ? 8 : 0); /* GONE/VISIBLE */
}
void ux_and_test_click(int handle, int node) {
    if (!UX_NODE_OK(handle, node)) return;
    JNIEnv *env = envNow();
    if (gCtl[handle][node]) (*env)->CallBooleanMethod(env, gCtl[handle][node], gPerformClick);
}

/* ── drawing ops (the Canvas of the draw in flight) ─────────────────────── */
/* alpha is the straight 0..255 value; Canvas blends every fill and stroke source-over, so a
   translucent primitive composites with what is under it.  a == 255 is the opaque case. */
static void paintColor(JNIEnv *env, int r, int g, int b, int a) {
    (*env)->CallVoidMethod(env, gPaint, gPaintSetColor,
                           (jint)(((unsigned)a << 24) | ((unsigned)r << 16) | ((unsigned)g << 8) | (unsigned)b));
}
/* Offscreen drawing (UXView.renderAt): gDrawCanvas becomes a Canvas on an ARGB_8888 Bitmap of w x h
 * (UXKit's units, unscaled), each view gets its own clip, and the end reads it back (getPixels gives
 * straight-alpha ARGB ints) and puts the previous canvas back. */
static jobject gOffBmp, gOffCanvas, gOffPrevCanvas;
static int gOffW, gOffH;
int ux_and_offscreen_begin(int w, int h) {
    JNIEnv *env = envNow();
    if (w <= 0 || h <= 0 || gOffBmp || !env) return 0;
    jclass cfgCls = (*env)->FindClass(env, "android/graphics/Bitmap$Config");
    jobject cfg = (*env)->GetStaticObjectField(env, cfgCls,
                      (*env)->GetStaticFieldID(env, cfgCls, "ARGB_8888", "Landroid/graphics/Bitmap$Config;"));
    jobject bmp = (*env)->CallStaticObjectMethod(env, gBitmapCls, gBmpCreate, w, h, cfg);
    if (!bmp || !check(env, "offscreen bitmap")) return 0;
    jobject canvas = (*env)->NewObject(env, gCanvasCls, gCanvasInitBmp, bmp);
    gOffBmp = (*env)->NewGlobalRef(env, bmp);
    gOffCanvas = (*env)->NewGlobalRef(env, canvas);
    (*env)->DeleteLocalRef(env, canvas);
    (*env)->DeleteLocalRef(env, bmp);
    gOffPrevCanvas = gDrawCanvas;
    gDrawCanvas = gOffCanvas;
    gOffW = w;
    gOffH = h;
    (*env)->CallIntMethod(env, gOffCanvas, gCanvasSave);
    return 1;
}
void ux_and_offscreen_clip(int x, int y, int w, int h) {
    JNIEnv *env = envNow();
    if (!gOffCanvas) return;
    (*env)->CallVoidMethod(env, gOffCanvas, gCanvasRestore);
    (*env)->CallIntMethod(env, gOffCanvas, gCanvasSave);
    (*env)->CallBooleanMethod(env, gOffCanvas, gCanvasClipRect, (jfloat)x, (jfloat)y, (jfloat)(x + w), (jfloat)(y + h));
}
int ux_and_offscreen_end(uint32_t *out) {
    JNIEnv *env = envNow();
    if (!gOffBmp) return 0;
    (*env)->CallVoidMethod(env, gOffCanvas, gCanvasRestore);
    gDrawCanvas = gOffPrevCanvas;
    gOffPrevCanvas = NULL;
    jintArray px = (*env)->NewIntArray(env, gOffW * gOffH);
    jclass bmC = (*env)->GetObjectClass(env, gOffBmp);
    jmethodID getPixels = (*env)->GetMethodID(env, bmC, "getPixels", "([IIIIIII)V");
    (*env)->CallVoidMethod(env, gOffBmp, getPixels, px, 0, gOffW, 0, 0, gOffW, gOffH);
    (*env)->GetIntArrayRegion(env, px, 0, gOffW * gOffH, (jint *)out);
    (*env)->DeleteLocalRef(env, px);
    jmethodID recycle = (*env)->GetMethodID(env, bmC, "recycle", "()V");
    (*env)->CallVoidMethod(env, gOffBmp, recycle);
    (*env)->DeleteGlobalRef(env, gOffCanvas);
    (*env)->DeleteGlobalRef(env, gOffBmp);
    gOffCanvas = NULL;
    gOffBmp = NULL;
    return check(env, "offscreen end") ? 1 : 0;
}
void ux_and_fill(int x, int y, int w, int h, int r, int g, int b, int a) {
    if (!gDrawCanvas) return;
    JNIEnv *env = envNow();
    paintColor(env, r, g, b, a);
    (*env)->CallVoidMethod(env, gPaint, gPaintSetStyle, gStyleFill);
    (*env)->CallVoidMethod(env, gDrawCanvas, gCanvasDrawRect,
                           (jfloat)x, (jfloat)y, (jfloat)(x + w), (jfloat)(y + h), gPaint);
}
/* drawPixels: the region becomes an int[] of ARGB colours -- Android's ARGB_8888 colour ints are
 * straight 0xAARRGGBB, which is a UXImage's word exactly -- then a Bitmap, drawn into the destination
 * RectF with a filtering Paint that carries the overall alpha.  Region only, per call.  The JNI ids
 * are resolved on first use; a local frame scopes the per-call references, so a panel drawing eighty
 * icons a frame cannot run the local reference table out. */
static jmethodID gBmpFromColors, gBmpRecycle, gCanvasDrawBitmap, gRectFInit, gPaintSetAlpha, gPaintSetFilter;
static jclass gRectFCls;
static jobject gBmpCfg8888, gPixPaint; /* global refs */
void ux_and_draw_pixels(const unsigned char* data, int w, int h, int fmt, int sx, int sy, int sw, int sh,
                        int dx, int dy, int dw, int dh, int alpha) {
    if (!gDrawCanvas || !data || alpha <= 0 || dw <= 0 || dh <= 0) return;
    if (sx < 0) sx = 0;
    if (sy < 0) sy = 0;
    if (sx + sw > w) sw = w - sx;
    if (sy + sh > h) sh = h - sy;
    if (sw <= 0 || sh <= 0) return;
    JNIEnv *env = envNow();
    if (!gCanvasDrawBitmap) {
        gBmpFromColors = (*env)->GetStaticMethodID(env, gBitmapCls, "createBitmap",
                             "([IIILandroid/graphics/Bitmap$Config;)Landroid/graphics/Bitmap;");
        gBmpRecycle = (*env)->GetMethodID(env, gBitmapCls, "recycle", "()V");
        gCanvasDrawBitmap = (*env)->GetMethodID(env, gCanvasCls, "drawBitmap",
                             "(Landroid/graphics/Bitmap;Landroid/graphics/Rect;Landroid/graphics/RectF;Landroid/graphics/Paint;)V");
        gRectFCls = gref(env, "android/graphics/RectF");
        gRectFInit = gRectFCls ? (*env)->GetMethodID(env, gRectFCls, "<init>", "(FFFF)V") : 0;
        gPaintSetAlpha = (*env)->GetMethodID(env, gPaintCls, "setAlpha", "(I)V");
        gPaintSetFilter = (*env)->GetMethodID(env, gPaintCls, "setFilterBitmap", "(Z)V");
        jclass cfgCls = (*env)->FindClass(env, "android/graphics/Bitmap$Config");
        jfieldID f8888 = (*env)->GetStaticFieldID(env, cfgCls, "ARGB_8888", "Landroid/graphics/Bitmap$Config;");
        gBmpCfg8888 = (*env)->NewGlobalRef(env, (*env)->GetStaticObjectField(env, cfgCls, f8888));
        gPixPaint = (*env)->NewGlobalRef(env, (*env)->NewObject(env, gPaintCls, gPaintInit));
        (*env)->CallVoidMethod(env, gPixPaint, gPaintSetFilter, (jboolean)1);
        if (!check(env, "drawPixels ids") || !gRectFInit) { gCanvasDrawBitmap = 0; return; }
    }
    if ((*env)->PushLocalFrame(env, 8) != 0) return;
    jintArray colors = (*env)->NewIntArray(env, sw * sh);
    jint* c = colors ? (*env)->GetIntArrayElements(env, colors, NULL) : NULL;
    if (c) {
        for (int y = 0; y < sh; y++)
            for (int x = 0; x < sw; x++) {
                const unsigned char* q = data + ((size_t)(sy + y) * w + (sx + x)) * 4;
                unsigned r = fmt == 1 ? q[2] : q[0], g = q[1], b = fmt == 1 ? q[0] : q[2], a = q[3];
                c[y * sw + x] = (jint)((a << 24) | (r << 16) | (g << 8) | b);
            }
        (*env)->ReleaseIntArrayElements(env, colors, c, 0);
        jobject bmp = (*env)->CallStaticObjectMethod(env, gBitmapCls, gBmpFromColors, colors, sw, sh, gBmpCfg8888);
        jobject dst = (*env)->NewObject(env, gRectFCls, gRectFInit,
                                        (jfloat)dx, (jfloat)dy, (jfloat)(dx + dw), (jfloat)(dy + dh));
        (*env)->CallVoidMethod(env, gPixPaint, gPaintSetAlpha, (jint)(alpha > 255 ? 255 : alpha));
        if (bmp && dst) {
            (*env)->CallVoidMethod(env, gDrawCanvas, gCanvasDrawBitmap, bmp, (jobject)NULL, dst, gPixPaint);
            (*env)->CallVoidMethod(env, bmp, gBmpRecycle);
        }
    }
    check(env, "drawPixels");
    (*env)->PopLocalFrame(env, NULL);
}
/* Canvas has no clearRect: save the clip, clip to the rect, drawColor(0, Mode.CLEAR) to punch it
   back to transparent, restore.  A source-over fill at alpha 0 would paint nothing instead. */
void ux_and_clear(int x, int y, int w, int h) {
    if (!gDrawCanvas) return;
    JNIEnv *env = envNow();
    (*env)->CallIntMethod(env, gDrawCanvas, gCanvasSave);
    (*env)->CallBooleanMethod(env, gDrawCanvas, gCanvasClipRect,
                              (jfloat)x, (jfloat)y, (jfloat)(x + w), (jfloat)(y + h));
    (*env)->CallVoidMethod(env, gDrawCanvas, gCanvasDrawColor, (jint)0, gDuffClear);
    (*env)->CallVoidMethod(env, gDrawCanvas, gCanvasRestore);
}
/* The seam's y is the top of the line; Canvas.drawText wants the baseline.  The step between them is
   the FACE's ascent, read off the Paint that is about to draw (FontMetricsInt reports it above the
   baseline as a negative number), with the em size as the floor when the field is unavailable.
   ux_and_text_ascent calls this same function, so a paint and a measure cannot disagree — the em size
   it used to be put Android text a couple of pixels low, and test_android_real's ink row checks it. */
static int and_line_ascent(JNIEnv *env, int px) {
    if (gPaintMetricsInt && gMetricsAscent) {
        jobject m = (*env)->CallObjectMethod(env, gPaint, gPaintMetricsInt);
        if (m) {
            jint a = (*env)->GetIntField(env, m, gMetricsAscent);
            (*env)->DeleteLocalRef(env, m);
            if (a < 0) return (int)(-a);
        }
    }
    return px;
}
void ux_and_text(const char *s, int x, int y, int r, int g, int b, int a, int size) {
    if (!gDrawCanvas) return;
    JNIEnv *env = envNow();
    int px = size > 0 ? size : 14;
    paintColor(env, r, g, b, a);
    (*env)->CallVoidMethod(env, gPaint, gPaintSetStyle, gStyleFill);
    (*env)->CallVoidMethod(env, gPaint, gPaintSetTextSize, (jfloat)px);
    jstring js = (*env)->NewStringUTF(env, s);
    /* the seam's y is text TOP; Canvas.drawText wants the baseline */
    (*env)->CallVoidMethod(env, gDrawCanvas, gCanvasDrawText, js,
                           (jfloat)x, (jfloat)(y + and_line_ascent(env, px)), gPaint);
    (*env)->DeleteLocalRef(env, js);
}
/* A family at a numeric CSS weight.  Typeface.create(String, int) takes a STYLE, not a weight, so
   the CSS scale folds at semibold into bold — the nearest a Typeface can name below API 28, which
   is this shim's floor. */
void ux_and_text_weight(const char *s, int x, int y, const char *family, int size,
                        int weight, int italic, int r, int g, int b, int a) {
    if (!gDrawCanvas) return;
    JNIEnv *env = envNow();
    int px = size > 0 ? size : 14;
    paintColor(env, r, g, b, a);
    (*env)->CallVoidMethod(env, gPaint, gPaintSetStyle, gStyleFill);
    (*env)->CallVoidMethod(env, gPaint, gPaintSetTextSize, (jfloat)px);
    if (gTypefaceCreate) {
        int bold = weight >= 600;
        int style = (bold ? 1 : 0) | (italic ? 2 : 0);   /* BOLD | ITALIC */
        jstring jf = (*env)->NewStringUTF(env, family ? family : "");
        jobject tf = (*env)->CallStaticObjectMethod(env, gTypefaceCls, gTypefaceCreate, jf, (jint)style);
        if (tf) {
            /* setTypeface returns the previous face: called as what it is (a debuggable app's
               CheckJNI aborts on a CallVoidMethod of it), and the face it hands back let go */
            jobject old = (*env)->CallObjectMethod(env, gPaint, gPaintSetTypeface, tf);
            if (old) (*env)->DeleteLocalRef(env, old);
            (*env)->DeleteLocalRef(env, tf);
        }
        (*env)->DeleteLocalRef(env, jf);
    }
    jstring js = (*env)->NewStringUTF(env, s);
    (*env)->CallVoidMethod(env, gDrawCanvas, gCanvasDrawText, js,
                           (jfloat)x, (jfloat)(y + and_line_ascent(env, px)), gPaint);
    (*env)->DeleteLocalRef(env, js);
}
void ux_and_tri(int x0, int y0, int x1, int y1, int x2, int y2, int r, int g, int b) {
    if (!gDrawCanvas) return;
    JNIEnv *env = envNow();
    jobject path = (*env)->NewObject(env, gPathCls, gPathInit);
    (*env)->CallVoidMethod(env, path, gPathMoveTo, (jfloat)x0, (jfloat)y0);
    (*env)->CallVoidMethod(env, path, gPathLineTo, (jfloat)x1, (jfloat)y1);
    (*env)->CallVoidMethod(env, path, gPathLineTo, (jfloat)x2, (jfloat)y2);
    (*env)->CallVoidMethod(env, path, gPathClose);
    paintColor(env, r, g, b, 255);
    (*env)->CallVoidMethod(env, gPaint, gPaintSetStyle, gStyleFill);
    (*env)->CallVoidMethod(env, gDrawCanvas, gCanvasDrawPath, path, gPaint);
    (*env)->DeleteLocalRef(env, path);
}
void ux_and_poly(short *xy, int n, int r, int g, int b, int a) {
    if (!gDrawCanvas || n < 3) return;
    JNIEnv *env = envNow();
    jobject path = (*env)->NewObject(env, gPathCls, gPathInit);
    (*env)->CallVoidMethod(env, path, gPathMoveTo, (jfloat)xy[0], (jfloat)xy[1]);
    for (int i = 1; i < n; i++)
        (*env)->CallVoidMethod(env, path, gPathLineTo, (jfloat)xy[i * 2], (jfloat)xy[i * 2 + 1]);
    (*env)->CallVoidMethod(env, path, gPathClose);
    paintColor(env, r, g, b, a);
    (*env)->CallVoidMethod(env, gPaint, gPaintSetStyle, gStyleFill);
    (*env)->CallVoidMethod(env, gDrawCanvas, gCanvasDrawPath, path, gPaint);
    (*env)->DeleteLocalRef(env, path);
}
/* ops encoding: UXSTROKE_MOVE x y | LINE x y | CURVE c1..c2..xy | CLOSE.  One op run = one Path; a
   dash needs the run split at each MOVE (see ux_and_stroke_path), so the building is its own call. */
static void and_stroke_run(JNIEnv *env, const int *ops, int n) {
    jobject path = (*env)->NewObject(env, gPathCls, gPathInit);
    int i = 0;
    while (i < n) {
        int op = ops[i++];
        if (op == 0) {                         /* MOVE */
            (*env)->CallVoidMethod(env, path, gPathMoveTo, (jfloat)ops[i], (jfloat)ops[i + 1]); i += 2;
        } else if (op == 1) {                  /* LINE */
            (*env)->CallVoidMethod(env, path, gPathLineTo, (jfloat)ops[i], (jfloat)ops[i + 1]); i += 2;
        } else if (op == 2) {                  /* CURVE */
            (*env)->CallVoidMethod(env, path, gPathCubicTo,
                (jfloat)ops[i],     (jfloat)ops[i + 1], (jfloat)ops[i + 2],
                (jfloat)ops[i + 3], (jfloat)ops[i + 4], (jfloat)ops[i + 5]); i += 6;
        } else if (op == 3) {                  /* CLOSE */
            (*env)->CallVoidMethod(env, path, gPathClose);
        } else break;
    }
    (*env)->CallVoidMethod(env, gDrawCanvas, gCanvasDrawPath, path, gPaint);
    (*env)->DeleteLocalRef(env, path);
}
/* The width is in device pixels and may be fractional: Paint.setStrokeWidth takes a float, so a
 * 1.536-px border is exactly that.
 * dash/ndash/phase: the on/off run in device pixels and the offset into it (ndash 0 = solid). */
void ux_and_stroke_path(int *ops, int n, double width, int startCap, int endCap, int join,
                        int *dash, int ndash, int phase, int r, int g, int b, int a) {
    if (!gDrawCanvas) return;
    JNIEnv *env = envNow();
    paintColor(env, r, g, b, a);
    (*env)->CallVoidMethod(env, gPaint, gPaintSetStyle, gStyleStroke);
    (*env)->CallVoidMethod(env, gPaint, gPaintSetStrokeWidth, (jfloat)(width > 0.0 ? width : 1.0));
    /* one Cap per Paint: round if either end asks, square above butt */
    jobject cap = (startCap == 1 || endCap == 1) ? gCapRound
                : (startCap == 2 || endCap == 2) ? gCapSquare : gCapButt;
    (*env)->CallVoidMethod(env, gPaint, gPaintSetStrokeCap, cap);
    /* join: 0 miter, 1 round, 2 bevel (UXJOIN_*) */
    jobject jn = join == 0 ? gJoinMiter : (join == 2 ? gJoinBevel : gJoinRound);
    (*env)->CallVoidMethod(env, gPaint, gPaintSetStrokeJoin, jn);

    int dashed = ndash > 0 && gDashInit;
    if (dashed) {
        jfloat pat[8];
        int k = ndash > 8 ? 8 : ndash;
        for (int j = 0; j < k; j++) pat[j] = dash[j] > 0 ? (jfloat)dash[j] : 1.0f;
        jfloatArray arr = (*env)->NewFloatArray(env, k);
        (*env)->SetFloatArrayRegion(env, arr, 0, k, pat);
        jobject eff = (*env)->NewObject(env, gDashCls, gDashInit, arr, (jfloat)phase);
        (*env)->CallObjectMethod(env, gPaint, gPaintSetPathEffect, eff);
        (*env)->DeleteLocalRef(env, arr);
        if (eff) (*env)->DeleteLocalRef(env, eff);
    } else {
        (*env)->CallObjectMethod(env, gPaint, gPaintSetPathEffect, (jobject)0);
    }

    /* Skia's DashPathEffect restarts the phase at every contour, the browser's rule — measured, not
       assumed, by test_android_real's two-subpath dash: with the run stroked whole the two rows come
       back identical to the pixel (and the AppKit and cairo dashers answer the same way). */
    and_stroke_run(env, ops, n);
    (*env)->CallVoidMethod(env, gPaint, gPaintSetStyle, gStyleFill);
    if (dashed) (*env)->CallObjectMethod(env, gPaint, gPaintSetPathEffect, (jobject)0);
}
/* subtree clipping for the draw walk (neutral coords — the canvas is pre-scaled) */
void ux_and_clip(int x, int y, int w, int h) {
    if (!gDrawCanvas) return;
    JNIEnv *env = envNow();
    (*env)->CallIntMethod(env, gDrawCanvas, gCanvasSave);
    (*env)->CallBooleanMethod(env, gDrawCanvas, gCanvasClipRect,
                              (jfloat)x, (jfloat)y, (jfloat)(x + w), (jfloat)(y + h));
}
/* A rounded clip: Path.addRoundRect(RectF, rx, ry, Direction.CW) + Canvas.clipPath.  The ids are
 * resolved on first use.  ux_and_clip_end pops it. */
static jmethodID gPathAddRoundRect, gCanvasClipPath, gRectFInit2;
static jclass gRectFCls2;
static jobject gDirCW;
void ux_and_clip_round(int x, int y, int w, int h, int r) {
    if (!gDrawCanvas) return;
    if (r <= 0) { ux_and_clip(x, y, w, h); return; }
    JNIEnv *env = envNow();
    if (!gCanvasClipPath) {
        gRectFCls2 = gref(env, "android/graphics/RectF");
        gRectFInit2 = gRectFCls2 ? (*env)->GetMethodID(env, gRectFCls2, "<init>", "(FFFF)V") : 0;
        gPathAddRoundRect = (*env)->GetMethodID(env, gPathCls, "addRoundRect",
                               "(Landroid/graphics/RectF;FFLandroid/graphics/Path$Direction;)V");
        gCanvasClipPath = (*env)->GetMethodID(env, gCanvasCls, "clipPath", "(Landroid/graphics/Path;)Z");
        jobject cw = enumVal(env, "android/graphics/Path$Direction", "CW");
        gDirCW = cw ? (*env)->NewGlobalRef(env, cw) : 0;
        if (!check(env, "clip round ids") || !gRectFInit2 || !gDirCW) { gCanvasClipPath = 0; ux_and_clip(x, y, w, h); return; }
    }
    float rr = r * 2 > w ? w / 2.0f : r * 2 > h ? h / 2.0f : (float)r;
    (*env)->CallIntMethod(env, gDrawCanvas, gCanvasSave);
    if ((*env)->PushLocalFrame(env, 4) != 0) return;
    jobject rect = (*env)->NewObject(env, gRectFCls2, gRectFInit2, (jfloat)x, (jfloat)y, (jfloat)(x + w), (jfloat)(y + h));
    jobject path = (*env)->NewObject(env, gPathCls, gPathInit);
    (*env)->CallVoidMethod(env, path, gPathAddRoundRect, rect, (jfloat)rr, (jfloat)rr, gDirCW);
    (*env)->CallBooleanMethod(env, gDrawCanvas, gCanvasClipPath, path);
    check(env, "clip round");
    (*env)->PopLocalFrame(env, NULL);
}
void ux_and_clip_end(void) {
    if (!gDrawCanvas) return;
    JNIEnv *env = envNow();
    (*env)->CallVoidMethod(env, gDrawCanvas, gCanvasRestore);
}

int ux_and_text_width(const char *s, int size) {
    JNIEnv *env = envNow();
    if (!gPaint) return (int)strlen(s) * (size > 0 ? size : 14) / 2;
    (*env)->CallVoidMethod(env, gPaint, gPaintSetTextSize, (jfloat)(size > 0 ? size : 14));
    jstring js = (*env)->NewStringUTF(env, s);
    jfloat w = (*env)->CallFloatMethod(env, gPaint, gPaintMeasure, js);
    (*env)->DeleteLocalRef(env, js);
    return (int)(w + 0.5f);
}
int ux_and_text_width_font(const char *s, const char *family, int size, int bold, int italic) {
    (void)family; (void)bold; (void)italic;   /* Typeface: a later slice */
    return ux_and_text_width(s, size);
}
int ux_and_text_width_weight(const char *s, const char *family, int size, int weight, int italic) {
    (void)family; (void)weight; (void)italic; /* one face until the Typeface slice lands */
    return ux_and_text_width(s, size);
}
/* The FACE's ascent: the same function the two text entries place with, so this answers with the
   distance a paint is offset by.  It is the face's own metric, so a family or weight the caller names
   would move it once the Typeface slice pins the face on the Paint. */
int ux_and_text_ascent(const char *family, int size, int weight, int italic) {
    (void)family; (void)weight; (void)italic;
    JNIEnv *env = envNow();
    if (!gPaint) return (int)((size > 0 ? size : 14) * 0.8);
    (*env)->CallVoidMethod(env, gPaint, gPaintSetTextSize, (jfloat)(size > 0 ? size : 14));
    return and_line_ascent(env, size > 0 ? size : 14);
}

/* ── the offscreen proof rig (Bitmap-backed Canvas, getPixel) ───────────── */
static jobject gShotBmp;                  /* global ref */
void ux_and_render(int handle) {
    JNIEnv *env = envNow();
    int w = PX(gWinW[handle]), h = PX(gWinH[handle]);
    if (w <= 0 || h <= 0 || !gContent[handle]) return;
    jclass cfgCls = (*env)->FindClass(env, "android/graphics/Bitmap$Config");
    jfieldID f8888 = (*env)->GetStaticFieldID(env, cfgCls, "ARGB_8888",
                                              "Landroid/graphics/Bitmap$Config;");
    jobject cfg = (*env)->GetStaticObjectField(env, cfgCls, f8888);
    jobject bmp = (*env)->CallStaticObjectMethod(env, gBitmapCls, gBmpCreate, w, h, cfg);
    if (gShotBmp) (*env)->DeleteGlobalRef(env, gShotBmp);
    gShotBmp = (*env)->NewGlobalRef(env, bmp);
    jobject canvas = (*env)->NewObject(env, gCanvasCls, gCanvasInitBmp, bmp);
    /* white ground, then the REAL view hierarchy — native overlays included
     * (the renderInContext analogue).  Just-created views have no layout
     * pass behind them yet, so run one by hand before drawing. */
    jmethodID white = (*env)->GetMethodID(env, gCanvasCls, "drawColor", "(I)V");
    (*env)->CallVoidMethod(env, canvas, white, and_ground());
    jmethodID measure = (*env)->GetMethodID(env, gViewCls, "measure", "(II)V");
    jmethodID layout  = (*env)->GetMethodID(env, gViewCls, "layout", "(IIII)V");
    jmethodID draw    = (*env)->GetMethodID(env, gViewCls, "draw", "(Landroid/graphics/Canvas;)V");
    (*env)->CallVoidMethod(env, gWinV[handle], measure,
                           (jint)(0x40000000 | w), (jint)(0x40000000 | h));  /* MeasureSpec.EXACTLY */
    (*env)->CallVoidMethod(env, gWinV[handle], layout, 0, 0, w, h);
    /* Material toggles animate between drawable states; a one-shot draw
     * catches frame ZERO of the uncheck->check animation and renders a
     * checked box unchecked.  Jump every drawable to its settled state. */
    jmethodID jump = (*env)->GetMethodID(env, gViewCls, "jumpDrawablesToCurrentState", "()V");
    (*env)->CallVoidMethod(env, gWinV[handle], jump);
    (*env)->CallVoidMethod(env, gWinV[handle], draw, canvas);
    (*env)->DeleteLocalRef(env, canvas);
    (*env)->DeleteLocalRef(env, bmp);
    check(env, "render");
}
int ux_and_pixel(int x, int y) {
    JNIEnv *env = envNow();
    if (!gShotBmp) return -1;
    /* neutral coords in; sample the density-scaled shot at the cell centre */
    jint px = (*env)->CallIntMethod(env, gShotBmp, gBmpGetPixel,
                                    (jint)(x * gDensity + gDensity * 0.5f),
                                    (jint)(y * gDensity + gDensity * 0.5f));
    return (int)(px & 0x00FFFFFF);
}
/* dump the last render as a P6 PPM under the app's files dir (the capture
 * pipeline's sheet; adb run-as pulls it — the APK is debuggable there) */
int ux_and_dump_ppm(const char *name) {
    JNIEnv *env = envNow();
    if (!gShotBmp) return 0;
    jclass bc = (*env)->GetObjectClass(env, gShotBmp);
    jmethodID getW = (*env)->GetMethodID(env, bc, "getWidth", "()I");
    jmethodID getH = (*env)->GetMethodID(env, bc, "getHeight", "()I");
    jmethodID getPx = (*env)->GetMethodID(env, bc, "getPixels", "([IIIIIII)V");
    int w = (*env)->CallIntMethod(env, gShotBmp, getW);
    int h = (*env)->CallIntMethod(env, gShotBmp, getH);
    jintArray arr = (*env)->NewIntArray(env, w * h);
    (*env)->CallVoidMethod(env, gShotBmp, getPx, arr, 0, w, 0, 0, w, h);
    jint *px = (*env)->GetIntArrayElements(env, arr, NULL);

    jclass ctx = (*env)->GetObjectClass(env, gActivity);
    jmethodID getFiles = (*env)->GetMethodID(env, ctx, "getFilesDir", "()Ljava/io/File;");
    jobject dirF = (*env)->CallObjectMethod(env, gActivity, getFiles);
    jclass fileCls = (*env)->GetObjectClass(env, dirF);
    jmethodID absPath = (*env)->GetMethodID(env, fileCls, "getAbsolutePath", "()Ljava/lang/String;");
    jstring jdir = (jstring)(*env)->CallObjectMethod(env, dirF, absPath);
    const char *dir = (*env)->GetStringUTFChars(env, jdir, NULL);
    char path[512];
    snprintf(path, sizeof path, "%s/%s", dir, name);
    (*env)->ReleaseStringUTFChars(env, jdir, dir);

    FILE *f = fopen(path, "wb");
    if (!f) { (*env)->ReleaseIntArrayElements(env, arr, px, JNI_ABORT); return 0; }
    fprintf(f, "P6\n%d %d\n255\n", w, h);
    for (int i = 0; i < w * h; i++) {
        unsigned p = (unsigned)px[i];
        unsigned char rgb[3] = { (p >> 16) & 255, (p >> 8) & 255, p & 255 };
        fwrite(rgb, 1, 3, f);
    }
    fclose(f);
    (*env)->ReleaseIntArrayElements(env, arr, px, JNI_ABORT);
    LOG("sheet -> %s", path);
    return check(env, "dump_ppm");
}

/* ── time (pure libc — safe on any thread, no JNI) ──────────────────────── */
int ux_and_now_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (int)(ts.tv_sec * 1000 + ts.tv_nsec / 1000000);
}
void ux_and_now_utc(int *out7) {
    struct timespec ts;
    clock_gettime(CLOCK_REALTIME, &ts);
    struct tm tm;
    gmtime_r(&ts.tv_sec, &tm);
    out7[0] = tm.tm_year + 1900; out7[1] = tm.tm_mon + 1; out7[2] = tm.tm_mday;
    out7[3] = tm.tm_hour; out7[4] = tm.tm_min; out7[5] = tm.tm_sec;
    out7[6] = (int)(ts.tv_nsec / 1000000);
}
int ux_and_local_offset_minutes(void) {
    time_t t = time(NULL);
    struct tm loc;
    localtime_r(&t, &loc);
    return (int)(loc.tm_gmtoff / 60);
}

/* ── settings: REAL SharedPreferences, one file per domain ──────────────── */
/* The platform's own store (thread-safe, so callable from any thread — the
 * settings seam needs no boot() and no UI hop).  Method ids cached lazily:
 * settings can be asked for before boot's cache pass runs. */
static jmethodID gGetPrefs, gPrefContains, gPrefGetString, gPrefEdit,
    gEditPut, gEditRemove, gEditCommit;
static jobject prefsFor(JNIEnv *env, const char *domain) {
    if (!gGetPrefs) {
        jclass actC = (*env)->GetObjectClass(env, gActivity);
        gGetPrefs = (*env)->GetMethodID(env, actC, "getSharedPreferences",
                        "(Ljava/lang/String;I)Landroid/content/SharedPreferences;");
        jclass prefC = (*env)->FindClass(env, "android/content/SharedPreferences");
        gPrefContains  = (*env)->GetMethodID(env, prefC, "contains", "(Ljava/lang/String;)Z");
        gPrefGetString = (*env)->GetMethodID(env, prefC, "getString",
                        "(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;");
        gPrefEdit = (*env)->GetMethodID(env, prefC, "edit",
                        "()Landroid/content/SharedPreferences$Editor;");
        jclass edC = (*env)->FindClass(env, "android/content/SharedPreferences$Editor");
        gEditPut = (*env)->GetMethodID(env, edC, "putString",
                        "(Ljava/lang/String;Ljava/lang/String;)Landroid/content/SharedPreferences$Editor;");
        gEditRemove = (*env)->GetMethodID(env, edC, "remove",
                        "(Ljava/lang/String;)Landroid/content/SharedPreferences$Editor;");
        gEditCommit = (*env)->GetMethodID(env, edC, "commit", "()Z");
        if (!check(env, "prefs ids")) return NULL;
    }
    jstring d = (*env)->NewStringUTF(env, domain);
    jobject p = (*env)->CallObjectMethod(env, gActivity, gGetPrefs, d, 0 /* MODE_PRIVATE */);
    (*env)->DeleteLocalRef(env, d);
    return p;
}
int ux_and_setting_get(const char *domain, const char *key, char *out, int cap) {
    JNIEnv *env = envNow();
    jobject p = prefsFor(env, domain);
    if (!p) return 0;
    jstring k = (*env)->NewStringUTF(env, key);
    int ok = 0;
    if ((*env)->CallBooleanMethod(env, p, gPrefContains, k)) {
        jstring def = (*env)->NewStringUTF(env, "");
        jstring v = (jstring)(*env)->CallObjectMethod(env, p, gPrefGetString, k, def);
        if (v) {
            const char *u = (*env)->GetStringUTFChars(env, v, NULL);
            strncpy(out, u, cap - 1);
            out[cap - 1] = 0;
            (*env)->ReleaseStringUTFChars(env, v, u);
            ok = 1;
        }
    }
    (*env)->DeleteLocalRef(env, k);
    (*env)->DeleteLocalRef(env, p);
    return check(env, "setting_get") ? ok : 0;
}
int ux_and_setting_set(const char *domain, const char *key, const char *value) {
    JNIEnv *env = envNow();
    jobject p = prefsFor(env, domain);
    if (!p) return 0;
    jobject ed = (*env)->CallObjectMethod(env, p, gPrefEdit);
    (*env)->CallObjectMethod(env, ed, gEditPut,
        (*env)->NewStringUTF(env, key), (*env)->NewStringUTF(env, value));
    int ok = (*env)->CallBooleanMethod(env, ed, gEditCommit) ? 1 : 0;
    (*env)->DeleteLocalRef(env, ed);
    (*env)->DeleteLocalRef(env, p);
    return check(env, "setting_set") ? ok : 0;
}
int ux_and_setting_remove(const char *domain, const char *key) {
    JNIEnv *env = envNow();
    jobject p = prefsFor(env, domain);
    if (!p) return 0;
    jstring k = (*env)->NewStringUTF(env, key);
    int had = (*env)->CallBooleanMethod(env, p, gPrefContains, k) ? 1 : 0;
    if (had) {
        jobject ed = (*env)->CallObjectMethod(env, p, gPrefEdit);
        (*env)->CallObjectMethod(env, ed, gEditRemove, k);
        (*env)->CallBooleanMethod(env, ed, gEditCommit);
        (*env)->DeleteLocalRef(env, ed);
    }
    (*env)->DeleteLocalRef(env, k);
    (*env)->DeleteLocalRef(env, p);
    return check(env, "setting_remove") ? had : 0;
}

/* ── the modal alert: AlertDialog + a nested Looper.loop() ──────────────────
 * alertRun's synchronous contract on a platform whose dialogs are async:
 * show the dialog, then nest Looper.loop().  A button (or cancel) lands in
 * the UXBridge listener -> n_value/n_fire intercept -> alertFinish, which
 * records the result and THROWS a marker exception to unwind the nested
 * loop; ux_and_alert clears it at the JNI boundary — the classic Android
 * sync-dialog shape, kept entirely inside the shim.  The rigs arm
 * ux_and_alert_auto: a Handler timer (n_run id 0x40000) that optionally
 * renders the OPEN dialog into the shot bitmap, then cancels it. */
static jobject gAlertDialog;             /* global ref while modal */
static int gAlertResult, gAlertDone, gAlertNesting;
static int gAlertAutoMs, gAlertAutoShot;
void ux_and_alert_auto(int ms, int shot) { gAlertAutoMs = ms; gAlertAutoShot = shot; }

static void alertFinish(JNIEnv *env, int neutralIdx) {
    if (gAlertDone) return;
    gAlertResult = neutralIdx; gAlertDone = 1;
    if (gAlertNesting) {
        jclass ex = (*env)->FindClass(env, "java/lang/RuntimeException");
        (*env)->ThrowNew(env, ex, "ux-alert-unwind");
    }
}

/* render an arbitrary (laid-out, shown) view into the shot bitmap */
static void andRenderViewToShot(JNIEnv *env, jobject view) {
    jclass vc = (*env)->GetObjectClass(env, view);
    jmethodID getW = (*env)->GetMethodID(env, vc, "getWidth", "()I");
    jmethodID getH = (*env)->GetMethodID(env, vc, "getHeight", "()I");
    int w = (*env)->CallIntMethod(env, view, getW);
    int h = (*env)->CallIntMethod(env, view, getH);
    if (w <= 0 || h <= 0) return;
    jclass cfgCls = (*env)->FindClass(env, "android/graphics/Bitmap$Config");
    jfieldID f8888 = (*env)->GetStaticFieldID(env, cfgCls, "ARGB_8888",
                                              "Landroid/graphics/Bitmap$Config;");
    jobject cfg = (*env)->GetStaticObjectField(env, cfgCls, f8888);
    jobject bmp = (*env)->CallStaticObjectMethod(env, gBitmapCls, gBmpCreate, w, h, cfg);
    if (gShotBmp) (*env)->DeleteGlobalRef(env, gShotBmp);
    gShotBmp = (*env)->NewGlobalRef(env, bmp);
    jobject canvas = (*env)->NewObject(env, gCanvasCls, gCanvasInitBmp, bmp);
    jmethodID white = (*env)->GetMethodID(env, gCanvasCls, "drawColor", "(I)V");
    (*env)->CallVoidMethod(env, canvas, white, and_ground());
    jmethodID jump = (*env)->GetMethodID(env, gViewCls, "jumpDrawablesToCurrentState", "()V");
    (*env)->CallVoidMethod(env, view, jump);
    jmethodID draw = (*env)->GetMethodID(env, gViewCls, "draw", "(Landroid/graphics/Canvas;)V");
    (*env)->CallVoidMethod(env, view, draw, canvas);
    (*env)->DeleteLocalRef(env, canvas);
    (*env)->DeleteLocalRef(env, bmp);
    check(env, "alert-shot");
}

static void alertAuto(JNIEnv *env, int shot) {
    if (!gAlertDialog) return;
    if (shot) {
        jclass dc = (*env)->GetObjectClass(env, gAlertDialog);
        jmethodID getWin = (*env)->GetMethodID(env, dc, "getWindow", "()Landroid/view/Window;");
        jobject win = (*env)->CallObjectMethod(env, gAlertDialog, getWin);
        if (win) {
            jclass wc = (*env)->GetObjectClass(env, win);
            jmethodID getDecor = (*env)->GetMethodID(env, wc, "getDecorView", "()Landroid/view/View;");
            jobject decor = (*env)->CallObjectMethod(env, win, getDecor);
            if (decor) andRenderViewToShot(env, decor);
        }
    }
    jclass dc = (*env)->GetObjectClass(env, gAlertDialog);
    jmethodID cancel = (*env)->GetMethodID(env, dc, "cancel", "()V");
    (*env)->CallVoidMethod(env, gAlertDialog, cancel);
    /* the cancel listener fires inside that call: alertFinish has thrown the
     * unwind — leave it pending, Looper.loop() carries it out */
}

int ux_and_alert(int icon, const char *lines, const char *buttons, int defBtn) {
    JNIEnv *env = envNow();
    /* split "a|b|c" (worst case 8 each, in place on copies) */
    char lbuf[512], bbuf[256];
    snprintf(lbuf, sizeof lbuf, "%s", lines);
    snprintf(bbuf, sizeof bbuf, "%s", buttons);
    char *ls[8]; int nl = 0;
    for (char *t = strtok(lbuf, "|"); t && nl < 8; t = strtok(NULL, "|")) ls[nl++] = t;
    char *bs[8]; int nb = 0;
    for (char *t = strtok(bbuf, "|"); t && nb < 8; t = strtok(NULL, "|")) bs[nb++] = t;
    if (!nb) return 1;
    /* the message body: the lines past the first, newline-joined */
    char body[512]; body[0] = 0;
    for (int i = 1; i < nl; i++) {
        if (i > 1) strlcat(body, "\n", sizeof body);
        strlcat(body, ls[i], sizeof body);
    }

    jclass bldCls = (*env)->FindClass(env, "android/app/AlertDialog$Builder");
    jmethodID bInit = (*env)->GetMethodID(env, bldCls, "<init>", "(Landroid/content/Context;)V");
    jmethodID bTitle = (*env)->GetMethodID(env, bldCls, "setTitle",
        "(Ljava/lang/CharSequence;)Landroid/app/AlertDialog$Builder;");
    jmethodID bMsg = (*env)->GetMethodID(env, bldCls, "setMessage",
        "(Ljava/lang/CharSequence;)Landroid/app/AlertDialog$Builder;");
    jmethodID bPos = (*env)->GetMethodID(env, bldCls, "setPositiveButton",
        "(Ljava/lang/CharSequence;Landroid/content/DialogInterface$OnClickListener;)Landroid/app/AlertDialog$Builder;");
    jmethodID bNeg = (*env)->GetMethodID(env, bldCls, "setNegativeButton",
        "(Ljava/lang/CharSequence;Landroid/content/DialogInterface$OnClickListener;)Landroid/app/AlertDialog$Builder;");
    jmethodID bNeu = (*env)->GetMethodID(env, bldCls, "setNeutralButton",
        "(Ljava/lang/CharSequence;Landroid/content/DialogInterface$OnClickListener;)Landroid/app/AlertDialog$Builder;");
    jmethodID bCan = (*env)->GetMethodID(env, bldCls, "setOnCancelListener",
        "(Landroid/content/DialogInterface$OnCancelListener;)Landroid/app/AlertDialog$Builder;");
    jmethodID bCreate = (*env)->GetMethodID(env, bldCls, "create", "()Landroid/app/AlertDialog;");

    jobject bld = (*env)->NewObject(env, bldCls, bInit, gActivity);
    jobject br  = (*env)->NewObject(env, gBridgeCls, gBridgeInit, UXA_ALERT_ID);
    jstring jt  = (*env)->NewStringUTF(env, nl ? ls[0] : "");
    (*env)->CallObjectMethod(env, bld, bTitle, jt);
    if (body[0]) {
        jstring jm = (*env)->NewStringUTF(env, body);
        (*env)->CallObjectMethod(env, bld, bMsg, jm);
        (*env)->DeleteLocalRef(env, jm);
    }
    /* the mapping: positive = button 1; at 3, neutral = 2; negative = last
     * (the cancel role — Android's own convention) */
    gAlertCancelIdx = nb;
    jstring jb0 = (*env)->NewStringUTF(env, bs[0]);
    (*env)->CallObjectMethod(env, bld, bPos, jb0, br);
    (*env)->DeleteLocalRef(env, jb0);
    if (nb == 2) {
        jstring jb1 = (*env)->NewStringUTF(env, bs[1]);
        (*env)->CallObjectMethod(env, bld, bNeg, jb1, br);
        (*env)->DeleteLocalRef(env, jb1);
    } else if (nb >= 3) {
        jstring jb1 = (*env)->NewStringUTF(env, bs[1]);
        jstring jb2 = (*env)->NewStringUTF(env, bs[2]);
        (*env)->CallObjectMethod(env, bld, bNeu, jb1, br);
        (*env)->CallObjectMethod(env, bld, bNeg, jb2, br);
        (*env)->DeleteLocalRef(env, jb1);
        (*env)->DeleteLocalRef(env, jb2);
    }
    (*env)->CallObjectMethod(env, bld, bCan, br);
    jobject dlg = (*env)->CallObjectMethod(env, bld, bCreate);
    gAlertDialog = (*env)->NewGlobalRef(env, dlg);
    jclass dc = (*env)->GetObjectClass(env, dlg);
    jmethodID show = (*env)->GetMethodID(env, dc, "show", "()V");
    gAlertResult = nb; gAlertDone = 0;
    (*env)->CallVoidMethod(env, gAlertDialog, show);
    if (gAlertAutoMs > 0) {
        postRunDelayed(env, 0x40000 | (gAlertAutoShot ? 1 : 0), gAlertAutoMs);
        gAlertAutoMs = 0; gAlertAutoShot = 0;
    }
    /* nest the platform's own loop until a listener unwinds it */
    jclass looperCls = (*env)->FindClass(env, "android/os/Looper");
    jmethodID loop = (*env)->GetStaticMethodID(env, looperCls, "loop", "()V");
    gAlertNesting = 1;
    while (!gAlertDone) {
        (*env)->CallStaticVoidMethod(env, looperCls, loop);
        if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);   /* the unwind marker */
    }
    gAlertNesting = 0;
    (*env)->DeleteGlobalRef(env, gAlertDialog); gAlertDialog = NULL;
    (*env)->DeleteLocalRef(env, dlg);
    (*env)->DeleteLocalRef(env, bld);
    (*env)->DeleteLocalRef(env, br);
    (*env)->DeleteLocalRef(env, jt);
    return gAlertResult;
}

/* ── GL: GLES 3, rendered offscreen, painted in the window's own 2-D pass ──
 * The one-surface model AppKit and Win32 use.  Each GL view gets an EGL ES3 context (on a 1x1
 * pbuffer: it never draws to a window) and a framebuffer object at the view's PIXEL size, bound as
 * the renderer's default, so the renderer does not know.  presentGL reads the frame back into a
 * Bitmap and invalidates the window; the draw walk paints that bitmap where the view sits, in tree
 * order, so a 2-D view after the GL view in the tree is drawn OVER it.  EGL and GLES are opened at
 * run time, so no app's link line changes. */
#define UXA_GL_MAX 8
typedef void *(*egl_getdisplay_fn)(void *);
typedef unsigned (*egl_initialize_fn)(void *, int *, int *);
typedef unsigned (*egl_chooseconfig_fn)(void *, const int *, void **, int, int *);
typedef void *(*egl_createpbuffer_fn)(void *, void *, const int *);
typedef void *(*egl_createcontext_fn)(void *, void *, void *, const int *);
typedef unsigned (*egl_makecurrent_fn)(void *, void *, void *, void *);
typedef unsigned (*egl_destroycontext_fn)(void *, void *);
typedef void *(*egl_getproc_fn)(const char *);
typedef void (*gl_gen_fn)(int, unsigned *);
typedef void (*gl_bind_fn)(unsigned, unsigned);
typedef void (*gl_rbstorage_fn)(unsigned, unsigned, int, int);
typedef void (*gl_fbrb_fn)(unsigned, unsigned, unsigned, unsigned);
typedef void (*gl_viewport_fn)(int, int, int, int);
typedef void (*gl_readpixels_fn)(int, int, int, int, unsigned, unsigned, void *);
typedef void (*gl_del_fn)(int, const unsigned *);
typedef void (*gl_finish_fn)(void);
static void *gEglLib, *gGlesLib, *gEglDpy, *gEglCfg, *gEglPb;
static egl_makecurrent_fn gEglMakeCur;
static egl_getproc_fn gEglGetProc;
static struct {
    void *view, *ctx;
    unsigned fbo, rbColor, rbDepth;
    int pw, ph;             /* the drawable, in pixels */
    unsigned char *px;      /* the last frame, top-down RGBA */
    jobject bmp;            /* global ref: that frame as a Bitmap */
    int win;                /* the window it was last painted in (0: not yet) */
} gGl[UXA_GL_MAX];
static int gGlCount;
static int gGlTestMax;      /* tests: a lower GPU limit, to exercise the clamp */
void ux_and_test_gl_max(int max) { gGlTestMax = max; }
static int glLoad(void) {
    if (gEglDpy) return 1;
    if (!gEglLib) gEglLib = dlopen("libEGL.so", RTLD_NOW);
    if (!gGlesLib) gGlesLib = dlopen("libGLESv3.so", RTLD_NOW);
    if (!gEglLib || !gGlesLib) return 0;
    egl_getdisplay_fn gd = (egl_getdisplay_fn)dlsym(gEglLib, "eglGetDisplay");
    egl_initialize_fn in = (egl_initialize_fn)dlsym(gEglLib, "eglInitialize");
    egl_chooseconfig_fn cc = (egl_chooseconfig_fn)dlsym(gEglLib, "eglChooseConfig");
    egl_createpbuffer_fn cp = (egl_createpbuffer_fn)dlsym(gEglLib, "eglCreatePbufferSurface");
    gEglMakeCur = (egl_makecurrent_fn)dlsym(gEglLib, "eglMakeCurrent");
    gEglGetProc = (egl_getproc_fn)dlsym(gEglLib, "eglGetProcAddress");
    if (!gd || !in || !cc || !cp || !gEglMakeCur) return 0;
    void *dpy = gd(0 /* EGL_DEFAULT_DISPLAY */);
    int maj = 0, min = 0;
    if (!dpy || !in(dpy, &maj, &min)) return 0;
    const int attrs[] = { 0x3040 /* EGL_RENDERABLE_TYPE */, 0x40 /* EGL_OPENGL_ES3_BIT */,
                          0x3033 /* EGL_SURFACE_TYPE */, 0x0001 /* EGL_PBUFFER_BIT */,
                          0x3024, 8, 0x3023, 8, 0x3022, 8, 0x3021, 8 /* R G B A */,
                          0x3038 /* EGL_NONE */ };
    void *cfg = NULL;
    int n = 0;
    if (!cc(dpy, attrs, &cfg, 1, &n) || n < 1) return 0;
    const int pb[] = { 0x3057, 1, 0x3056, 1, 0x3038 }; /* EGL_WIDTH 1, EGL_HEIGHT 1 */
    gEglPb = cp(dpy, cfg, pb);
    if (!gEglPb) return 0;
    gEglCfg = cfg;
    gEglDpy = dpy;
    return 1;
}
/* An entry point by name: the GLES library's own symbols first.  eglGetProcAddress answers for
 * extensions only -- for an unknown core-looking name it may hand back a stub, and a renderer
 * must get 0 for a name that is not there. */
void *ux_and_gl_proc(const char *name) {
    if (!glLoad() || !name) return NULL;
    void *p = dlsym(gGlesLib, name);
    if (!p) p = dlsym(gEglLib, name);
    if (!p && gEglGetProc) {
        size_t n = strlen(name);
        const char *suf[] = { "EXT", "OES", "KHR", "NV", "ANDROID", "ARM", "QCOM", "IMG" };
        for (unsigned k = 0; k < sizeof suf / sizeof suf[0]; k++) {
            size_t m = strlen(suf[k]);
            if (n > m && strcmp(name + n - m, suf[k]) == 0) { p = gEglGetProc(name); break; }
        }
    }
    return p;
}
static int glFind(void *view) {
    for (int i = 0; i < gGlCount; i++) if (gGl[i].view == view) return i;
    return -1;
}
static void glCur(int i) { gEglMakeCur(gEglDpy, gEglPb, gEglPb, gGl[i].ctx); }
/* (re)make the framebuffer at w x h pixels and set the viewport to it.  The drawable never exceeds
 * what the GPU can hold (the renderbuffer and viewport limits): over it, both sides shrink by one
 * factor, keeping the aspect, and the paint stretches the frame back over the view. */
static void glFramebuffer(int i, int w, int h) {
    typedef void (*gl_getint_fn)(unsigned, int *);
    gl_getint_fn gi = (gl_getint_fn)dlsym(gGlesLib, "glGetIntegerv");
    int maxRb = 0, maxVp[2] = { 0, 0 };
    gi(0x84E8 /* GL_MAX_RENDERBUFFER_SIZE */, &maxRb);
    gi(0x0D3A /* GL_MAX_VIEWPORT_DIMS */, maxVp);
    int lim = maxRb > 0 ? maxRb : 4096;
    if (maxVp[0] > 0 && maxVp[0] < lim) lim = maxVp[0];
    if (maxVp[1] > 0 && maxVp[1] < lim) lim = maxVp[1];
    if (gGlTestMax > 0 && gGlTestMax < lim) lim = gGlTestMax;
    if (w > lim || h > lim) {
        if (w >= h) { h = (int)((long)h * lim / w); w = lim; }
        else { w = (int)((long)w * lim / h); h = lim; }
    }
    if (w < 1) w = 1;
    if (h < 1) h = 1;
    gl_gen_fn genFb = (gl_gen_fn)dlsym(gGlesLib, "glGenFramebuffers");
    gl_gen_fn genRb = (gl_gen_fn)dlsym(gGlesLib, "glGenRenderbuffers");
    gl_bind_fn bindFb = (gl_bind_fn)dlsym(gGlesLib, "glBindFramebuffer");
    gl_bind_fn bindRb = (gl_bind_fn)dlsym(gGlesLib, "glBindRenderbuffer");
    gl_rbstorage_fn st = (gl_rbstorage_fn)dlsym(gGlesLib, "glRenderbufferStorage");
    gl_fbrb_fn att = (gl_fbrb_fn)dlsym(gGlesLib, "glFramebufferRenderbuffer");
    gl_del_fn delFb = (gl_del_fn)dlsym(gGlesLib, "glDeleteFramebuffers");
    gl_del_fn delRb = (gl_del_fn)dlsym(gGlesLib, "glDeleteRenderbuffers");
    gl_viewport_fn vp = (gl_viewport_fn)dlsym(gGlesLib, "glViewport");
    if (gGl[i].fbo) {
        delFb(1, &gGl[i].fbo);
        delRb(1, &gGl[i].rbColor);
        delRb(1, &gGl[i].rbDepth);
    }
    genFb(1, &gGl[i].fbo);
    genRb(1, &gGl[i].rbColor);
    genRb(1, &gGl[i].rbDepth);
    bindRb(0x8D41 /* GL_RENDERBUFFER */, gGl[i].rbColor);
    st(0x8D41, 0x8058 /* GL_RGBA8 */, w, h);
    bindRb(0x8D41, gGl[i].rbDepth);
    st(0x8D41, 0x88F0 /* GL_DEPTH24_STENCIL8 */, w, h);
    bindFb(0x8D40 /* GL_FRAMEBUFFER */, gGl[i].fbo);
    att(0x8D40, 0x8CE0 /* COLOR_ATTACHMENT0 */, 0x8D41, gGl[i].rbColor);
    att(0x8D40, 0x821A /* DEPTH_STENCIL_ATTACHMENT */, 0x8D41, gGl[i].rbDepth);
    vp(0, 0, w, h);
    gGl[i].pw = w;
    gGl[i].ph = h;
    free(gGl[i].px);
    gGl[i].px = calloc((size_t)w * h, 4);
}
/* bind a context to a view whose size is w x h (neutral units); 0 if there is no GL */
void *ux_and_gl_make(void *view, int w, int h) {
    if (!glLoad()) return NULL;
    int i = glFind(view);
    if (i < 0) {
        if (gGlCount >= UXA_GL_MAX) return NULL;
        i = gGlCount++;
        memset(&gGl[i], 0, sizeof gGl[i]);
        gGl[i].view = view;
    }
    if (!gGl[i].ctx) {
        egl_createcontext_fn cc = (egl_createcontext_fn)dlsym(gEglLib, "eglCreateContext");
        const int ca[] = { 0x3098 /* EGL_CONTEXT_CLIENT_VERSION */, 3, 0x3038 };
        gGl[i].ctx = cc ? cc(gEglDpy, gEglCfg, NULL, ca) : NULL;
        if (!gGl[i].ctx) return NULL;
        glCur(i);
        glFramebuffer(i, PX(w), PX(h));
    } else {
        glCur(i);
    }
    return (void *)(intptr_t)(i + 1); /* the opaque token, never the context */
}
void ux_and_gl_resize(void *view, int w, int h) {
    int i = glFind(view);
    if (i < 0 || !gGl[i].ctx) return;
    glCur(i);
    glFramebuffer(i, PX(w), PX(h)); /* the clamp may change the drawable even at the same size */
}
void ux_and_gl_destroy(void *view) {
    int i = glFind(view);
    if (i < 0 || !gGl[i].ctx) return;
    JNIEnv *env = envNow();
    glCur(i);
    gl_del_fn delFb = (gl_del_fn)dlsym(gGlesLib, "glDeleteFramebuffers");
    gl_del_fn delRb = (gl_del_fn)dlsym(gGlesLib, "glDeleteRenderbuffers");
    if (gGl[i].fbo) { delFb(1, &gGl[i].fbo); delRb(1, &gGl[i].rbColor); delRb(1, &gGl[i].rbDepth); }
    gEglMakeCur(gEglDpy, NULL, NULL, NULL); /* unbind first: a context deleted while current leaks */
    egl_destroycontext_fn dc = (egl_destroycontext_fn)dlsym(gEglLib, "eglDestroyContext");
    if (dc) dc(gEglDpy, gGl[i].ctx);
    free(gGl[i].px);
    if (gGl[i].bmp) (*env)->DeleteGlobalRef(env, gGl[i].bmp);
    memset(&gGl[i], 0, sizeof gGl[i]);
    gGl[i].view = view; /* the slot stays the view's: a remake reuses it */
}
/* The frame is finished: read it back (GL rows are bottom-up), into the view's Bitmap, and have
 * its window repainted, where the draw walk paints it. */
void ux_and_gl_present(void *view) {
    int i = glFind(view);
    if (i < 0 || !gGl[i].ctx) return;
    JNIEnv *env = envNow();
    glCur(i);
    gl_bind_fn bindFb = (gl_bind_fn)dlsym(gGlesLib, "glBindFramebuffer");
    gl_readpixels_fn rp = (gl_readpixels_fn)dlsym(gGlesLib, "glReadPixels");
    int w = gGl[i].pw, h = gGl[i].ph;
    unsigned char *tmp = malloc((size_t)w * h * 4);
    if (!tmp) return;
    bindFb(0x8D40, gGl[i].fbo);
    rp(0, 0, w, h, 0x1908 /* GL_RGBA */, 0x1401 /* UNSIGNED_BYTE */, tmp);
    for (int y = 0; y < h; y++)
        memcpy(gGl[i].px + (size_t)y * w * 4, tmp + (size_t)(h - 1 - y) * w * 4, (size_t)w * 4);
    free(tmp);
    /* the Bitmap at the drawable's size; ARGB_8888 is RGBA in memory, as the read gave */
    jclass bc = gBitmapCls;
    if (gGl[i].bmp) {
        int bw = (*env)->CallIntMethod(env, gGl[i].bmp, (*env)->GetMethodID(env, bc, "getWidth", "()I"));
        int bh = (*env)->CallIntMethod(env, gGl[i].bmp, (*env)->GetMethodID(env, bc, "getHeight", "()I"));
        if (bw != w || bh != h) { (*env)->DeleteGlobalRef(env, gGl[i].bmp); gGl[i].bmp = NULL; }
    }
    if (!gGl[i].bmp) {
        jclass cfgCls = (*env)->FindClass(env, "android/graphics/Bitmap$Config");
        jobject cfg = (*env)->GetStaticObjectField(env, cfgCls, (*env)->GetStaticFieldID(env, cfgCls, "ARGB_8888",
                                                   "Landroid/graphics/Bitmap$Config;"));
        jobject b = (*env)->CallStaticObjectMethod(env, bc, gBmpCreate, w, h, cfg);
        gGl[i].bmp = (*env)->NewGlobalRef(env, b);
        (*env)->DeleteLocalRef(env, b);
    }
    jobject buf = (*env)->NewDirectByteBuffer(env, gGl[i].px, (jlong)w * h * 4);
    (*env)->CallVoidMethod(env, gGl[i].bmp, (*env)->GetMethodID(env, bc, "copyPixelsFromBuffer", "(Ljava/nio/Buffer;)V"), buf);
    (*env)->DeleteLocalRef(env, buf);
    check(env, "gl present");
    if (gGl[i].win > 0) ux_and_window_invalidate(gGl[i].win);
    else for (int hw = 1; hw < gNextH; hw++) if (gWinV[hw]) ux_and_window_invalidate(hw);
}
/* Paint a GL view's last frame where it sits (neutral units, in the draw in flight).  1 if it drew. */
/* The drawable in pixels, and the last presented frame (px, top-down RGBA) as 0xAARRGGBB words.
 * The frame is there once a present has made the Bitmap. */
int ux_and_gl_drawable(void *view, int *pw, int *ph) {
    int i = glFind(view);
    if (i < 0 || !gGl[i].ctx || gGl[i].pw <= 0 || gGl[i].ph <= 0) return 0;
    *pw = gGl[i].pw;
    *ph = gGl[i].ph;
    return 1;
}
int ux_and_gl_read(void *view, unsigned *out, int pw, int ph) {
    int i = glFind(view);
    if (i < 0 || !gGl[i].px || !gGl[i].bmp || gGl[i].pw != pw || gGl[i].ph != ph) return 0;
    for (int k = 0; k < pw * ph; k++) {
        const unsigned char *q = gGl[i].px + (size_t)k * 4;
        out[k] = ((unsigned)q[3] << 24) | ((unsigned)q[0] << 16) | ((unsigned)q[1] << 8) | q[2];
    }
    return 1;
}
int ux_and_gl_paint(void *view, int win, int x, int y, int w, int h) {
    int i = glFind(view);
    if (i < 0 || !gGl[i].ctx || !gGl[i].bmp || !gDrawCanvas) return 0;
    JNIEnv *env = envNow();
    gGl[i].win = win;
    jclass rc = (*env)->FindClass(env, "android/graphics/RectF");
    jobject dst = (*env)->NewObject(env, rc, (*env)->GetMethodID(env, rc, "<init>", "(FFFF)V"),
                                    (jfloat)x, (jfloat)y, (jfloat)(x + w), (jfloat)(y + h));
    (*env)->CallVoidMethod(env, gDrawCanvas, (*env)->GetMethodID(env, gCanvasCls, "drawBitmap",
                           "(Landroid/graphics/Bitmap;Landroid/graphics/Rect;Landroid/graphics/RectF;Landroid/graphics/Paint;)V"),
                           gGl[i].bmp, NULL, dst, NULL);
    (*env)->DeleteLocalRef(env, dst);
    check(env, "gl paint");
    return 1;
}
/* tests: the drawable's size in pixels */
int ux_and_test_gl_size(void *view, int *w, int *h) {
    int i = glFind(view);
    if (i < 0) return 0;
    *w = gGl[i].pw;
    *h = gGl[i].ph;
    return 1;
}

/* ── the document picker: UXPicker + a nested Looper.loop(), as the alert ── */
int ux_and_file_open(char *out, int cap) {
    JNIEnv *env = envNow();
    gPickDone = 0;
    gPicked[0] = 0;
    (*env)->CallStaticVoidMethod(env, gPickerCls, (*env)->GetStaticMethodID(env, gPickerCls, "open",
                                 "(Landroid/app/Activity;)V"), gActivity);
    if (!check(env, "picker open")) return 0;
    jclass looperCls = (*env)->FindClass(env, "android/os/Looper");
    jmethodID loop = (*env)->GetStaticMethodID(env, looperCls, "loop", "()V");
    gPickNesting = 1;
    while (!gPickDone) {
        (*env)->CallStaticVoidMethod(env, looperCls, loop);
        if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);   /* the unwind marker */
    }
    gPickNesting = 0;
    if (!gPicked[0] || (int)strlen(gPicked) + 1 > cap) return 0;
    memcpy(out, gPicked, strlen(gPicked) + 1);
    return 1;
}

/* ── the save panel: ACTION_CREATE_DOCUMENT, then each write copied on (UXPicker.export) ── */
int ux_and_file_save(const char *defaultName, char *out, int cap) {
    JNIEnv *env = envNow();
    gPickDone = 0;
    gPicked[0] = 0;
    jstring name = (*env)->NewStringUTF(env, defaultName && defaultName[0] ? defaultName : "untitled");
    (*env)->CallStaticVoidMethod(env, gPickerCls, (*env)->GetStaticMethodID(env, gPickerCls, "create",
                                 "(Landroid/app/Activity;Ljava/lang/String;)V"), gActivity, name);
    (*env)->DeleteLocalRef(env, name);
    if (!check(env, "picker create")) return 0;
    jclass looperCls = (*env)->FindClass(env, "android/os/Looper");
    jmethodID loop = (*env)->GetStaticMethodID(env, looperCls, "loop", "()V");
    gPickNesting = 1;
    while (!gPickDone) {
        (*env)->CallStaticVoidMethod(env, looperCls, loop);
        if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);   /* the unwind marker */
    }
    gPickNesting = 0;
    if (!gPicked[0] || (int)strlen(gPicked) + 1 > cap) return 0;
    memcpy(out, gPicked, strlen(gPicked) + 1);
    return 1;
}
/* after a write of a save panel's staging file lands: 1 if it reached its document whole -- copied a
 * piece at a time and read back the same -- (or has none) */
int ux_and_file_written(const char *path) {
    JNIEnv *env = envNow();
    jstring p = (*env)->NewStringUTF(env, path);
    jboolean ok = (*env)->CallStaticBooleanMethod(env, gPickerCls, (*env)->GetStaticMethodID(env, gPickerCls,
                                 "export", "(Landroid/app/Activity;Ljava/lang/String;)Z"), gActivity, p);
    (*env)->DeleteLocalRef(env, p);
    if (!check(env, "picker export")) return 0;
    return ok ? 1 : 0;
}
/* whether the chosen document still holds exactly the staging file's bytes (UXFileIO.verifySaved) */
int ux_and_file_matches(const char *path) {
    JNIEnv *env = envNow();
    jstring p = (*env)->NewStringUTF(env, path);
    jboolean ok = (*env)->CallStaticBooleanMethod(env, gPickerCls, (*env)->GetStaticMethodID(env, gPickerCls,
                                 "matches", "(Landroid/app/Activity;Ljava/lang/String;)Z"), gActivity, p);
    (*env)->DeleteLocalRef(env, p);
    if (!check(env, "picker matches")) return 0;
    return ok ? 1 : 0;
}
/* tests: the next copy to a chosen document loses its end */
void ux_and_test_sink_spoil(void) {
    JNIEnv *env = envNow();
    (*env)->SetStaticBooleanField(env, gPickerCls, (*env)->GetStaticFieldID(env, gPickerCls, "spoil", "Z"), JNI_TRUE);
    check(env, "sink spoil");
}

/* ── the shell ──────────────────────────────────────────────────────────── */
/* runLoop(): post the app's start (UXRun id 0) to the UI thread, then park —
 * the platform owns the loop; xt_main's thread never comes back, by design. */
void ux_and_shell_run(void) {
    JNIEnv *env = envNow();
    postRun(env, 0);
    for (;;) pause();
}
void ux_and_quit(int rc) {
    LOG("quit rc=%d", rc);
    fflush(NULL);
    usleep(200000);                       /* let the glue's log pump drain */
    _exit(rc);
}

/* ── the sandboxed HTML view (UXHTMLView): UXHtmlView, a locked-down WebView (the bridge dex) ──
 * The page's cid: parts are handed over before the page (htmlview_begin, htmlview_part) and served
 * from memory on the Java side; a tapped link comes back through nativeHtmlLink.  The id is
 * handle * 4096 + node. */
typedef void (*ux_html_link_fn)(int handle, int node, const char *url);
static ux_html_link_fn gHtmlLink;
static jclass gHtmlCls;
static jmethodID gHtmlInit, gHtmlClear, gHtmlPart, gHtmlLoad, gHtmlLoaded, gHtmlPixel, gHtmlTap;
static jobject gHtml[UXA_MAXW][UXA_MAXN];
void ux_and_htmlview_set_hooks(void *link) { gHtmlLink = (ux_html_link_fn)link; }
static void n_html_link(JNIEnv *env, jclass c, jint id, jbyteArray url) {
    (void)c;
    jsize n = (*env)->GetArrayLength(env, url);
    char buf[2048];
    if (n > (jsize)sizeof buf - 1) n = (jsize)sizeof buf - 1;
    (*env)->GetByteArrayRegion(env, url, 0, n, (jbyte *)buf);
    buf[n] = 0;
    if (gHtmlLink) gHtmlLink(id / 4096, id % 4096, buf);
}
static void htmlClassReady(JNIEnv *env) {
    static const JNINativeMethod nt[] = { { "nativeHtmlLink", "(I[B)V", (void *)n_html_link } };
    (*env)->RegisterNatives(env, gHtmlCls, nt, 1);
    gHtmlInit = (*env)->GetMethodID(env, gHtmlCls, "<init>", "(Landroid/content/Context;I)V");
    gHtmlClear = (*env)->GetMethodID(env, gHtmlCls, "clearParts", "()V");
    gHtmlPart = (*env)->GetMethodID(env, gHtmlCls, "addPart", "([B[B[B)V");
    gHtmlLoad = (*env)->GetMethodID(env, gHtmlCls, "load", "([B)V");
    gHtmlLoaded = (*env)->GetMethodID(env, gHtmlCls, "testLoaded", "()I");
    gHtmlPixel = (*env)->GetMethodID(env, gHtmlCls, "testPixel", "(II)I");
    gHtmlTap = (*env)->GetMethodID(env, gHtmlCls, "testTap", "(II)V");
    check(env, "UXHtmlView");
}
static jobject htmlAt(int handle, int node) {
    if (handle < 0 || handle >= UXA_MAXW || node < 0 || node >= UXA_MAXN) return NULL;
    return gHtml[handle][node];
}
static jbyteArray htmlBytes(JNIEnv *env, const void *p, int n) {
    jbyteArray a = (*env)->NewByteArray(env, n > 0 ? n : 0);
    if (n > 0) (*env)->SetByteArrayRegion(env, a, 0, n, (const jbyte *)p);
    return a;
}
void ux_and_make_htmlview(int handle, int node, int x, int y, int w, int h) {
    if (!UX_NODE_OK(handle, node)) return;
    JNIEnv *env = envNow();
    if (!gHtmlCls || !gHtmlInit) return;
    jobject v = (*env)->NewObject(env, gHtmlCls, gHtmlInit, gActivity, handle * 4096 + node);
    if (!check(env, "make_htmlview") || !v) return;
    place(env, handle, node, v, x, y, w, h);
    gHtml[handle][node] = gCtl[handle][node];
}
void ux_and_htmlview_begin(int handle, int node) {
    if (!UX_NODE_OK(handle, node)) return;
    JNIEnv *env = envNow();
    jobject v = htmlAt(handle, node);
    if (!v) return;
    (*env)->CallVoidMethod(env, v, gHtmlClear);
    check(env, "htmlview_begin");
}
void ux_and_htmlview_part(int handle, int node, const char *url, const unsigned char *bytes, int n, const char *mime) {
    if (!UX_NODE_OK(handle, node)) return;
    JNIEnv *env = envNow();
    jobject v = htmlAt(handle, node);
    if (!v) return;
    jbyteArray u = htmlBytes(env, url, (int)strlen(url)), m = htmlBytes(env, mime, (int)strlen(mime)), b = htmlBytes(env, bytes, n);
    (*env)->CallVoidMethod(env, v, gHtmlPart, u, m, b);
    (*env)->DeleteLocalRef(env, u);
    (*env)->DeleteLocalRef(env, m);
    (*env)->DeleteLocalRef(env, b);
    check(env, "htmlview_part");
}
void ux_and_htmlview_load(int handle, int node, const char *html, int nbytes) {
    if (!UX_NODE_OK(handle, node)) return;
    JNIEnv *env = envNow();
    jobject v = htmlAt(handle, node);
    if (!v) return;
    jbyteArray a = htmlBytes(env, html, nbytes);
    (*env)->CallVoidMethod(env, v, gHtmlLoad, a);
    (*env)->DeleteLocalRef(env, a);
    check(env, "htmlview_load");
}
/* For the tests: whether the page has loaded; the colour at (x, y) in the view's toolkit units; a real
 * tap there. */
int ux_and_test_htmlview_loaded(int handle, int node) {
    if (!UX_NODE_OK(handle, node)) return 0;
    JNIEnv *env = envNow();
    jobject v = htmlAt(handle, node);
    return v ? (*env)->CallIntMethod(env, v, gHtmlLoaded) : 0;
}
int ux_and_test_htmlview_pixel(int handle, int node, int x, int y) {
    if (!UX_NODE_OK(handle, node)) return 0;
    JNIEnv *env = envNow();
    jobject v = htmlAt(handle, node);
    int c = v ? (*env)->CallIntMethod(env, v, gHtmlPixel, (jint)PX(x), (jint)PX(y)) : 0;
    check(env, "test_htmlview_pixel");
    return c;
}
void ux_and_test_htmlview_tap(int handle, int node, int x, int y) {
    if (!UX_NODE_OK(handle, node)) return;
    JNIEnv *env = envNow();
    jobject v = htmlAt(handle, node);
    if (!v) return;
    (*env)->CallVoidMethod(env, v, gHtmlTap, (jint)PX(x), (jint)PX(y));
    check(env, "test_htmlview_tap");
}
/* ── the native text view (UXTextView): UXTextEdit, a multi-line EditText of spans (the bridge dex) ──
 * The content crosses as UTF-8 byte arrays (not JNI's modified UTF-8) and style runs of five ints; the
 * spans are the Java side's.  The id is handle * 4096 + node.  The undo is the toolkit's. */
typedef void (*ux_tv_fn)(int handle, int node);
typedef void (*ux_tv_undo_fn)(int handle, int node, int redo);
static ux_tv_fn gTvChanged, gTvSelected;
static ux_tv_undo_fn gTvUndo;
/* the caret trying to leave the text (UXTextView's edges): the toolkit answers whether it took it */
typedef int (*ux_tv_edge_fn)(int handle, int node, int edge);
static ux_tv_edge_fn gTvEdge;
void ux_and_textview_set_edge_hook(void *fn) { gTvEdge = (ux_tv_edge_fn)fn; }
static jclass gTextEditCls;
static jmethodID gTvInit, gTvSetAll, gTvReplace, gTvBytes, gTvRuns, gTvSel, gTvSetSel, gTvTyping, gTvType, gTvFocus;
static jmethodID gTvReadOnly, gTvHeight, gTvEditable, gTvKey, gTvPara, gTvFontName, gTvLook, gTvEmbedded, gTvFramed;
static jmethodID gTvSpelling, gTvSpellState, gTvTestTap;
static jobject gTv[UXA_MAXW][UXA_MAXN];
void ux_and_textview_set_hooks(void *changed, void *selected, void *undo) {
    gTvChanged = (ux_tv_fn)changed;
    gTvSelected = (ux_tv_fn)selected;
    gTvUndo = (ux_tv_undo_fn)undo;
}
/* a tap in a read-only text view: the byte offset of the character under it (UXTextView.nativeClicked) */
typedef void (*ux_tv_click_fn)(int handle, int node, int byte);
static ux_tv_click_fn gTvClicked;
void ux_and_textview_set_click_hook(void *fn) { gTvClicked = (ux_tv_click_fn)fn; }
static void n_tv_clicked(JNIEnv *env, jclass c, jint id, jint b) { (void)env; (void)c; if (gTvClicked) gTvClicked(id / 4096, id % 4096, b); }
static void n_tv_changed(JNIEnv *env, jclass c, jint id) { (void)env; (void)c; if (gTvChanged) gTvChanged(id / 4096, id % 4096); }
static void n_tv_selected(JNIEnv *env, jclass c, jint id) { (void)env; (void)c; if (gTvSelected) gTvSelected(id / 4096, id % 4096); }
static void n_tv_undo(JNIEnv *env, jclass c, jint id, jint redo) { (void)env; (void)c; if (gTvUndo) gTvUndo(id / 4096, id % 4096, redo); }
static jint n_tv_edge(JNIEnv *env, jclass c, jint id, jint edge) { (void)env; (void)c; return gTvEdge ? gTvEdge(id / 4096, id % 4096, edge) : 0; }
static void tvClassReady(JNIEnv *env) {
    static const JNINativeMethod nt[] = {
        { "nativeTvChanged", "(I)V", (void *)n_tv_changed },
        { "nativeTvSelected", "(I)V", (void *)n_tv_selected },
        { "nativeTvUndo", "(II)V", (void *)n_tv_undo },
        { "nativeTvEdge", "(II)I", (void *)n_tv_edge },
        { "nativeTvClicked", "(II)V", (void *)n_tv_clicked },
    };
    (*env)->RegisterNatives(env, gTextEditCls, nt, (jint)(sizeof nt / sizeof nt[0]));
    gTvInit = (*env)->GetMethodID(env, gTextEditCls, "<init>", "(Landroid/content/Context;I)V");
    gTvSetAll = (*env)->GetMethodID(env, gTextEditCls, "setAll", "([B[I)V");
    gTvReplace = (*env)->GetMethodID(env, gTextEditCls, "replace", "(II[B[IZ)V");
    gTvBytes = (*env)->GetMethodID(env, gTextEditCls, "textBytes", "()[B");
    gTvRuns = (*env)->GetMethodID(env, gTextEditCls, "runs", "()[I");
    gTvSel = (*env)->GetMethodID(env, gTextEditCls, "selectionBytes", "()[I");
    gTvSetSel = (*env)->GetMethodID(env, gTextEditCls, "setSelectionBytes", "(II)V");
    gTvTyping = (*env)->GetMethodID(env, gTextEditCls, "setTyping", "(III)V");
    gTvType = (*env)->GetMethodID(env, gTextEditCls, "testType", "([B)V");
    gTvFocus = (*env)->GetMethodID(env, gTextEditCls, "requestFocus", "()Z");
    gTvReadOnly = (*env)->GetMethodID(env, gTextEditCls, "setReadOnly", "(Z)V");
    gTvEmbedded = (*env)->GetMethodID(env, gTextEditCls, "setEmbedded", "(Z)V");
    gTvSpelling = (*env)->GetMethodID(env, gTextEditCls, "setSpelling", "(Z)V");
    gTvSpellState = (*env)->GetMethodID(env, gTextEditCls, "spelling", "()I");
    gTvFramed = (*env)->GetMethodID(env, gTextEditCls, "testFramed", "()I");
    gTvHeight = (*env)->GetMethodID(env, gTextEditCls, "contentHeight", "(I)I");
    gTvEditable = (*env)->GetMethodID(env, gTextEditCls, "testEditable", "()I");
    gTvPara = (*env)->GetMethodID(env, gTextEditCls, "testPara", "(I)I");
    gTvKey = (*env)->GetMethodID(env, gTextEditCls, "testKey", "(I)V");
    gTvTestTap = (*env)->GetMethodID(env, gTextEditCls, "testTap", "(IZ)V");
    gTvFontName = (*env)->GetStaticMethodID(env, gTextEditCls, "setFontName", "(ILjava/lang/String;)V");
    gTvLook = (*env)->GetMethodID(env, gTextEditCls, "testLook", "(I[I)Ljava/lang/String;");
    check(env, "UXTextEdit");
}
static jobject tvAt(int handle, int node) {
    if (handle < 0 || handle >= UXA_MAXW || node < 0 || node >= UXA_MAXN) return NULL;
    return gTv[handle][node];
}
static jbyteArray tvBytesOf(JNIEnv *env, const char *text, int n) {
    jbyteArray a = (*env)->NewByteArray(env, n);
    if (n > 0) (*env)->SetByteArrayRegion(env, a, 0, n, (const jbyte *)text);
    return a;
}
static jintArray tvIntsOf(JNIEnv *env, const int *v, int n) {
    jintArray a = (*env)->NewIntArray(env, n);
    if (n > 0) (*env)->SetIntArrayRegion(env, a, 0, n, (const jint *)v);
    return a;
}
/* For tests: a tap at the character at byte `b` of a text view (drag: a move first), through its own
 * touch handling.  1 if the view is there. */
int ux_and_test_textview_tap(int handle, int node, int b, int drag) {
    if (!UX_NODE_OK(handle, node)) return 0;
    JNIEnv *env = envNow();
    jobject ed = tvAt(handle, node);
    if (!ed || !gTvTestTap) return 0;
    (*env)->CallVoidMethod(env, ed, gTvTestTap, (jint)b, (jboolean)(drag != 0));
    check(env, "textview_test_tap");
    return 1;
}
void ux_and_make_textview(int handle, int node, int x, int y, int w, int h) {
    if (!UX_NODE_OK(handle, node)) return;
    JNIEnv *env = envNow();
    if (!gTextEditCls || !gTvInit) return;
    jobject ed = (*env)->NewObject(env, gTextEditCls, gTvInit, gActivity, handle * 4096 + node);
    if (!check(env, "make_textview") || !ed) return;
    place(env, handle, node, ed, x, y, w, h);
    gTv[handle][node] = gCtl[handle][node];
}
void ux_and_textview_set_all(int handle, int node, const char *text, int nbytes, const int *runs, int nruns) {
    if (!UX_NODE_OK(handle, node)) return;
    JNIEnv *env = envNow();
    jobject ed = tvAt(handle, node);
    if (!ed) return;
    (*env)->CallVoidMethod(env, ed, gTvSetAll, tvBytesOf(env, text, nbytes), tvIntsOf(env, runs, nruns * 5));
    check(env, "textview_set_all");
}
void ux_and_textview_replace(int handle, int node, int start, int len, const char *text, int nbytes,
                             const int *runs, int nruns, int attrsOnly) {
    JNIEnv *env = envNow();
    jobject ed = tvAt(handle, node);
    if (!ed) return;
    (*env)->CallVoidMethod(env, ed, gTvReplace, start, len, tvBytesOf(env, text, nbytes), tvIntsOf(env, runs, nruns * 5),
                           (jboolean)(attrsOnly != 0));
    check(env, "textview_replace");
}
void ux_and_textview_size(int handle, int node, int *nbytes, int *nruns) {
    if (!UX_NODE_OK(handle, node)) return;
    JNIEnv *env = envNow();
    jobject ed = tvAt(handle, node);
    *nbytes = 0;
    *nruns = 0;
    if (!ed) return;
    jbyteArray b = (jbyteArray)(*env)->CallObjectMethod(env, ed, gTvBytes);
    jintArray r = (jintArray)(*env)->CallObjectMethod(env, ed, gTvRuns);
    if (b) *nbytes = (*env)->GetArrayLength(env, b);
    if (r) *nruns = (*env)->GetArrayLength(env, r) / 5;
    check(env, "textview_size");
}
int ux_and_textview_read(int handle, int node, char *buf, int cap, int *runs, int maxRuns) {
    if (!UX_NODE_OK(handle, node)) return 0;
    JNIEnv *env = envNow();
    jobject ed = tvAt(handle, node);
    if (!ed || cap <= 0) return 0;
    jbyteArray b = (jbyteArray)(*env)->CallObjectMethod(env, ed, gTvBytes);
    jintArray r = (jintArray)(*env)->CallObjectMethod(env, ed, gTvRuns);
    int n = b ? (*env)->GetArrayLength(env, b) : 0;
    if (n > cap - 1) n = cap - 1;
    if (n > 0) (*env)->GetByteArrayRegion(env, b, 0, n, (jbyte *)buf);
    buf[n] = 0;
    int k = r ? (*env)->GetArrayLength(env, r) / 5 : 0;
    if (k > maxRuns) k = maxRuns;
    if (k > 0) (*env)->GetIntArrayRegion(env, r, 0, k * 5, (jint *)runs);
    check(env, "textview_read");
    return k;
}
void ux_and_textview_selection(int handle, int node, int *start, int *len) {
    if (!UX_NODE_OK(handle, node)) return;
    JNIEnv *env = envNow();
    jobject ed = tvAt(handle, node);
    *start = 0;
    *len = 0;
    if (!ed) return;
    jintArray r = (jintArray)(*env)->CallObjectMethod(env, ed, gTvSel);
    jint v[2] = { 0, 0 };
    if (r) (*env)->GetIntArrayRegion(env, r, 0, 2, v);
    *start = v[0];
    *len = v[1];
    check(env, "textview_selection");
}
void ux_and_textview_set_selection(int handle, int node, int start, int len) {
    if (!UX_NODE_OK(handle, node)) return;
    JNIEnv *env = envNow();
    jobject ed = tvAt(handle, node);
    if (!ed) return;
    (*env)->CallVoidMethod(env, ed, gTvSetSel, start, len);
    check(env, "textview_set_selection");
}
void ux_and_textview_set_typing(int handle, int node, int flags, int colour, int size) {
    if (!UX_NODE_OK(handle, node)) return;
    JNIEnv *env = envNow();
    jobject ed = tvAt(handle, node);
    if (!ed) return;
    (*env)->CallVoidMethod(env, ed, gTvTyping, flags, colour, size);
}
/* Editable or not (read-only still selects), and its laid-out text's height in toolkit units. */
void ux_and_textview_set_editable(int handle, int node, int on) {
    if (!UX_NODE_OK(handle, node)) return;
    JNIEnv *env = envNow();
    jobject ed = tvAt(handle, node);
    if (!ed || !gTvReadOnly) return;
    (*env)->CallVoidMethod(env, ed, gTvReadOnly, (jboolean)(on ? JNI_FALSE : JNI_TRUE));
    check(env, "textview_set_editable");
}
void ux_and_textview_set_embedded(int handle, int node, int on) {
    if (!UX_NODE_OK(handle, node)) return;
    JNIEnv *env = envNow();
    jobject ed = tvAt(handle, node);
    if (!ed || !gTvEmbedded) return;
    (*env)->CallVoidMethod(env, ed, gTvEmbedded, (jboolean)(on ? JNI_TRUE : JNI_FALSE));
    check(env, "textview_set_embedded");
}
void ux_and_textview_set_spelling(int handle, int node, int flags) {
    if (!UX_NODE_OK(handle, node)) return;
    JNIEnv *env = envNow();
    jobject ed = tvAt(handle, node);
    if (!ed || !gTvSpelling) return;
    (*env)->CallVoidMethod(env, ed, gTvSpelling, (jboolean)((flags & 1) ? JNI_TRUE : JNI_FALSE));
    check(env, "textview_set_spelling");
}
int ux_and_textview_spelling(int handle, int node) {
    if (!UX_NODE_OK(handle, node)) return 0;
    JNIEnv *env = envNow();
    jobject ed = tvAt(handle, node);
    if (!ed || !gTvSpellState) return -1;
    int r = (*env)->CallIntMethod(env, ed, gTvSpellState);
    check(env, "textview_spelling");
    return r;
}
int ux_and_test_textview_framed(int handle, int node) {
    if (!UX_NODE_OK(handle, node)) return 0;
    JNIEnv *env = envNow();
    jobject ed = tvAt(handle, node);
    if (!ed || !gTvFramed) return -1;
    int r = (*env)->CallIntMethod(env, ed, gTvFramed);
    check(env, "test_textview_framed");
    return r;
}
int ux_and_textview_content_height(int handle, int node, int width) {
    if (!UX_NODE_OK(handle, node)) return 0;
    JNIEnv *env = envNow();
    jobject ed = tvAt(handle, node);
    if (!ed || !gTvHeight) return 0;
    jint px = (*env)->CallIntMethod(env, ed, gTvHeight, (jint)(width > 0 ? PX(width) : 0));
    if (!check(env, "textview_content_height")) return 0;
    return (int)(px / gDensity + 0.5f);
}
/* A field's placeholder: the EditText's hint, shown while its text is empty. */
void ux_and_set_field_placeholder(int handle, int node, const char* text) {
    if (handle <= 0 || handle >= UXA_MAXW || node < 0 || node >= UXA_MAXN || !gCtl[handle][node]) return;
    JNIEnv *env = envNow();
    jobject v = gCtl[handle][node];
    if (!(*env)->IsInstanceOf(env, v, gEditCls)) return;
    jmethodID m = (*env)->GetMethodID(env, gLabelCls, "setHint", "(Ljava/lang/CharSequence;)V");
    jstring s = (text && text[0]) ? (*env)->NewStringUTF(env, text) : NULL;
    if (m) (*env)->CallVoidMethod(env, v, m, s);
    if (s) (*env)->DeleteLocalRef(env, s);
    check(env, "set_field_placeholder");
}
/* A text view's placeholder: EditText's own hint, shown while its text is empty. */
void ux_and_textview_set_placeholder(int handle, int node, const char* text) {
    if (!UX_NODE_OK(handle, node)) return;
    JNIEnv *env = envNow();
    jobject ed = tvAt(handle, node);
    if (!ed) return;
    jclass c = (*env)->GetObjectClass(env, ed);
    jmethodID m = (*env)->GetMethodID(env, c, "setHint", "(Ljava/lang/CharSequence;)V");
    jstring s = (text && text[0]) ? (*env)->NewStringUTF(env, text) : NULL;
    if (m) (*env)->CallVoidMethod(env, ed, m, s);
    if (s) (*env)->DeleteLocalRef(env, s);
    (*env)->DeleteLocalRef(env, c);
    check(env, "textview_set_placeholder");
}
/* For tests: the hint into out; 1 while it shows (a hint, and the text empty), else 0. */
int ux_and_test_textview_placeholder(int handle, int node, char* out, int cap) {
    if (!UX_NODE_OK(handle, node)) return 0;
    JNIEnv *env = envNow();
    jobject ed = tvAt(handle, node);
    if (cap > 0) out[0] = 0;
    if (!ed) return 0;
    jclass c = (*env)->GetObjectClass(env, ed);
    jmethodID gh = (*env)->GetMethodID(env, c, "getHint", "()Ljava/lang/CharSequence;");
    jmethodID gt = (*env)->GetMethodID(env, c, "length", "()I");
    jclass cs = (*env)->FindClass(env, "java/lang/Object");
    jmethodID ts = (*env)->GetMethodID(env, cs, "toString", "()Ljava/lang/String;");
    jobject h = gh ? (*env)->CallObjectMethod(env, ed, gh) : NULL;
    int shows = 0;
    if (h) {
        jstring hs = (jstring)(*env)->CallObjectMethod(env, h, ts);
        const char* u = hs ? (*env)->GetStringUTFChars(env, hs, NULL) : NULL;
        if (u && cap > 0) snprintf(out, (size_t)cap, "%s", u);
        if (u) (*env)->ReleaseStringUTFChars(env, hs, u);
        int len = gt ? (*env)->CallIntMethod(env, ed, gt) : 1;
        shows = (u && out[0] && len == 0) ? 1 : 0;
        if (hs) (*env)->DeleteLocalRef(env, hs);
        (*env)->DeleteLocalRef(env, h);
    }
    (*env)->DeleteLocalRef(env, cs);
    (*env)->DeleteLocalRef(env, c);
    check(env, "test_textview_placeholder");
    return shows;
}
/* For tests: at byte b, the paragraph's first-line and later-line leading margins (dp), and whether the
 * character is struck through and underlined.  0 when there is no such view or byte. */
int ux_and_test_textview_para(int handle, int node, int b, int* first, int* rest, int* strike, int* under) {
    if (!UX_NODE_OK(handle, node)) return 0;
    JNIEnv *env = envNow();
    jobject ed = tvAt(handle, node);
    if (!ed || !gTvPara) return 0;
    int v = (*env)->CallIntMethod(env, ed, gTvPara, (jint)b);
    if (v < 0) return 0;
    *first = v & 0xFFF;
    *rest = (v >> 12) & 0xFFF;
    *strike = (v >> 24) & 1;
    *under = (v >> 25) & 1;
    return 1;
}
/* A run's font family by index (bits 17-22 of its flags), before any run uses it. */
void ux_and_text_font_name(int index, const char *name) {
    JNIEnv *env = envNow();
    if (!env || !gTextEditCls || !gTvFontName || !name) return;
    jstring s = (*env)->NewStringUTF(env, name);
    (*env)->CallStaticVoidMethod(env, gTextEditCls, gTvFontName, (jint)index, s);
    (*env)->DeleteLocalRef(env, s);
    check(env, "text_font_name");
}
/* For tests: how byte b shows -- v[0] size (dp), v[1] bold, v[2] highlight (0x01RRGGBB or 0), v[3] the
 * first-line margin (dp), v[4] the alignment -- and its font family into fam ("" for the view's). */
int ux_and_test_textview_look(int handle, int node, int b, int *v, char *fam, int cap) {
    if (!UX_NODE_OK(handle, node)) return 0;
    JNIEnv *env = envNow();
    jobject ed = tvAt(handle, node);
    if (!ed || !gTvLook || cap <= 0) return 0;
    jintArray a = (*env)->NewIntArray(env, 5);
    jstring f = (jstring)(*env)->CallObjectMethod(env, ed, gTvLook, (jint)b, a);
    check(env, "test_textview_look");
    if (!f) { (*env)->DeleteLocalRef(env, a); return 0; }
    (*env)->GetIntArrayRegion(env, a, 0, 5, (jint *)v);
    const char *u = (*env)->GetStringUTFChars(env, f, NULL);
    snprintf(fam, (size_t)cap, "%s", u ? u : "");
    if (u) (*env)->ReleaseStringUTFChars(env, f, u);
    (*env)->DeleteLocalRef(env, f);
    (*env)->DeleteLocalRef(env, a);
    return 1;
}
int ux_and_test_textview_editable(int handle, int node) {
    if (!UX_NODE_OK(handle, node)) return 0;
    JNIEnv *env = envNow();
    jobject ed = tvAt(handle, node);
    return ed && gTvEditable ? (*env)->CallIntMethod(env, ed, gTvEditable) : -1;
}
void ux_and_textview_focus(int handle, int node) {
    if (!UX_NODE_OK(handle, node)) return;
    JNIEnv *env = envNow();
    jobject ed = tvAt(handle, node);
    if (ed) (*env)->CallBooleanMethod(env, ed, gTvFocus);
}
/* Whether the native text view has the focus: 1 or 0 (-1 for no such view). */
int ux_and_textview_has_focus(int handle, int node) {
    if (!UX_NODE_OK(handle, node)) return 0;
    JNIEnv *env = envNow();
    jobject ed = tvAt(handle, node);
    if (!ed) return -1;
    return (*env)->CallBooleanMethod(env, ed, (*env)->GetMethodID(env, gViewCls, "hasFocus", "()Z")) ? 1 : 0;
}
/* The look, through EditText's own calls.  Spans carry only the styles a run has of its own, so text
 * with none takes these and reads back as plain.  A caret colour needs API 29 (setTextCursorDrawable). */
/* Sensitive text (UXTextField/UXTextView.setSensitive): no suggestions, the visible-password variation
 * (the keyboard offers no completions and learns nothing, the text still shows), no personalised IME
 * learning, and out of autofill.  A field that hides its text (a secure field's password variation)
 * keeps its input type and only gains NO_SUGGESTIONS: the visible variation would show the password.
 * The input type it had is kept, for sensitive off. */
static int hidesText(jint t) {
    jint cls = t & 0xF, var = t & 0xFF0;
    /* TYPE_CLASS_TEXT with VARIATION_PASSWORD 0x80 or VARIATION_WEB_PASSWORD 0xE0;
     * TYPE_CLASS_NUMBER with NUMBER_VARIATION_PASSWORD 0x10 */
    return (cls == 0x1 && (var == 0x80 || var == 0xE0)) || (cls == 0x2 && var == 0x10);
}
static unsigned char gSensOn[UXA_MAXW][UXA_MAXN];
static int gSensType[UXA_MAXW][UXA_MAXN];
/* The keyboard a field asks for (ux_and_set_keyboard): 1 the number pad.  gKbdType: the input type to go
 * back to without it. */
static unsigned char gKbdKind[UXA_MAXW][UXA_MAXN];
static int gKbdType[UXA_MAXW][UXA_MAXN];
void ux_and_set_sensitive(int handle, int node, int on) {
    if (handle < 0 || handle >= UXA_MAXW || node < 0 || node >= UXA_MAXN || !gCtl[handle][node]) return;
    if ((gSensOn[handle][node] != 0) == (on != 0)) return;
    JNIEnv *env = envNow();
    jobject v = gCtl[handle][node];
    jclass tvC = (*env)->FindClass(env, "android/widget/TextView");
    if (!(*env)->IsInstanceOf(env, v, tvC)) return;
    jclass vC = (*env)->FindClass(env, "android/view/View");
    jmethodID getT = (*env)->GetMethodID(env, tvC, "getInputType", "()I");
    jmethodID setT = (*env)->GetMethodID(env, tvC, "setInputType", "(I)V");
    jmethodID getO = (*env)->GetMethodID(env, tvC, "getImeOptions", "()I");
    jmethodID setO = (*env)->GetMethodID(env, tvC, "setImeOptions", "(I)V");
    jint t = (*env)->CallIntMethod(env, v, getT), o = (*env)->CallIntMethod(env, v, getO);
    if (on) {
        gSensType[handle][node] = t;
        /* TYPE_CLASS_TEXT, keep MULTI_LINE; NO_SUGGESTIONS 0x80000; VARIATION_VISIBLE_PASSWORD 0x90.  A number
         * pad (ux_and_set_keyboard) keeps its type: it suggests nothing. */
        jint nt = gKbdKind[handle][node] ? t : hidesText(t) ? (t | 0x80000) : (0x1 | (t & 0x20000) | 0x80000 | 0x90);
        (*env)->CallVoidMethod(env, v, setT, nt);
        (*env)->CallVoidMethod(env, v, setO, (jint)(o | 0x1000000 /* IME_FLAG_NO_PERSONALIZED_LEARNING */));
    } else {
        if (gKbdKind[handle][node])
            gKbdType[handle][node] = gSensType[handle][node]; /* the number pad stays; this is what follows it */
        else
            (*env)->CallVoidMethod(env, v, setT, (jint)gSensType[handle][node]);
        (*env)->CallVoidMethod(env, v, setO, (jint)(o & ~0x1000000));
    }
    (*env)->CallVoidMethod(env, v, (*env)->GetMethodID(env, vC, "setImportantForAutofill", "(I)V"), (jint)(on ? 2 /* NO */ : 0 /* AUTO */));
    gSensOn[handle][node] = on ? 1 : 0;
    check(env, "set_sensitive");
}
/* The keyboard a field asks for (UXTextField.setDigits): 1 the number pad (TYPE_CLASS_PHONE, which takes
 * the spaces and dashes a code may have; a password field's NUMBER_VARIATION_PASSWORD), 0 the input type it
 * had.  A field being typed in takes it at once. */
void ux_and_set_keyboard(int handle, int node, int kind) {
    if (handle < 0 || handle >= UXA_MAXW || node < 0 || node >= UXA_MAXN || !gCtl[handle][node]) return;
    if (gKbdKind[handle][node] == (unsigned char)kind) return;
    JNIEnv *env = envNow();
    jobject v = gCtl[handle][node];
    jclass tvC = (*env)->FindClass(env, "android/widget/TextView");
    if (!(*env)->IsInstanceOf(env, v, tvC)) return;
    jmethodID getT = (*env)->GetMethodID(env, tvC, "getInputType", "()I");
    jmethodID setT = (*env)->GetMethodID(env, tvC, "setInputType", "(I)V");
    jint t = (*env)->CallIntMethod(env, v, getT);
    if (kind == 1) {
        gKbdType[handle][node] = t;
        (*env)->CallVoidMethod(env, v, setT, (jint)(hidesText(t) ? (0x2 | 0x10) : 0x3));
    } else {
        (*env)->CallVoidMethod(env, v, setT, (jint)gKbdType[handle][node]);
    }
    gKbdKind[handle][node] = (unsigned char)kind;
    check(env, "set_keyboard");
}
/* For tests: the field's input type (EditText.getInputType), -1 for none. */
int ux_and_test_input_type(int handle, int node) {
    if (handle < 0 || handle >= UXA_MAXW || node < 0 || node >= UXA_MAXN || !gCtl[handle][node]) return -1;
    JNIEnv *env = envNow();
    jclass tvC = (*env)->FindClass(env, "android/widget/TextView");
    if (!(*env)->IsInstanceOf(env, gCtl[handle][node], tvC)) return -1;
    return (int)(*env)->CallIntMethod(env, gCtl[handle][node], (*env)->GetMethodID(env, tvC, "getInputType", "()I"));
}
/* For tests: bits -- 1 suggestions on (no NO_SUGGESTIONS flag), 2 personalised learning on, 4 autofill
 * not excluded, 8 neither the visible-password variation nor one that hides the text -- 0 when all are
 * off; 16 the text is hidden (a password variation). */
int ux_and_test_input_services(int handle, int node) {
    if (handle < 0 || handle >= UXA_MAXW || node < 0 || node >= UXA_MAXN || !gCtl[handle][node]) return -1;
    JNIEnv *env = envNow();
    jobject v = gCtl[handle][node];
    jclass tvC = (*env)->FindClass(env, "android/widget/TextView");
    jclass vC = (*env)->FindClass(env, "android/view/View");
    jint t = (*env)->CallIntMethod(env, v, (*env)->GetMethodID(env, tvC, "getInputType", "()I"));
    jint o = (*env)->CallIntMethod(env, v, (*env)->GetMethodID(env, tvC, "getImeOptions", "()I"));
    jint af = (*env)->CallIntMethod(env, v, (*env)->GetMethodID(env, vC, "getImportantForAutofill", "()I"));
    int b = 0;
    if (!(t & 0x80000)) b |= 1;
    if (!(o & 0x1000000)) b |= 2;
    if (af != 2) b |= 4;
    if ((t & 0xFF0) != 0x90 && !hidesText(t)) b |= 8;
    if (hidesText(t)) b |= 16;
    return b;
}
void ux_and_textview_set_look(int handle, int node, int bg, int ink, int caret, int sel, int size, int mono) {
    if (!UX_NODE_OK(handle, node)) return;
    JNIEnv *env = envNow();
    jobject ed = tvAt(handle, node);
    if (!ed) return;
    jclass tvC = (*env)->FindClass(env, "android/widget/TextView");
    jclass vC = (*env)->FindClass(env, "android/view/View");
    if (bg) (*env)->CallVoidMethod(env, ed, (*env)->GetMethodID(env, vC, "setBackgroundColor", "(I)V"), (jint)(0xFF000000 | (bg & 0xFFFFFF)));
    (*env)->CallVoidMethod(env, ed, (*env)->GetMethodID(env, tvC, "setTextColor", "(I)V"),
                           (jint)(ink ? (0xFF000000 | (ink & 0xFFFFFF)) : 0xFF1C1B1F));
    if (sel) (*env)->CallVoidMethod(env, ed, (*env)->GetMethodID(env, tvC, "setHighlightColor", "(I)V"), (jint)(0xFF000000 | (sel & 0xFFFFFF)));
    (*env)->CallVoidMethod(env, ed, (*env)->GetMethodID(env, tvC, "setTextSize", "(IF)V"), 1 /* COMPLEX_UNIT_DIP */,
                           (jfloat)(size > 0 ? size : 14));
    jclass tfC = (*env)->FindClass(env, "android/graphics/Typeface");
    jfieldID face = (*env)->GetStaticFieldID(env, tfC, mono ? "MONOSPACE" : "DEFAULT", "Landroid/graphics/Typeface;");
    (*env)->CallVoidMethod(env, ed, (*env)->GetMethodID(env, tvC, "setTypeface", "(Landroid/graphics/Typeface;)V"),
                           (*env)->GetStaticObjectField(env, tfC, face));
    int cc = caret ? caret : ink;
    jmethodID cur = (*env)->GetMethodID(env, tvC, "setTextCursorDrawable", "(Landroid/graphics/drawable/Drawable;)V");
    if (!cur) (*env)->ExceptionClear(env);
    if (cur && cc) {
        jclass gdC = (*env)->FindClass(env, "android/graphics/drawable/GradientDrawable");
        jobject gd = (*env)->NewObject(env, gdC, (*env)->GetMethodID(env, gdC, "<init>", "()V"));
        (*env)->CallVoidMethod(env, gd, (*env)->GetMethodID(env, gdC, "setColor", "(I)V"), (jint)(0xFF000000 | (cc & 0xFFFFFF)));
        (*env)->CallVoidMethod(env, gd, (*env)->GetMethodID(env, gdC, "setSize", "(II)V"), PX(2), PX(20));
        (*env)->CallVoidMethod(env, ed, cur, gd);
    }
    check(env, "textview_set_look");
}
/* the rigs': text typed at the caret, as the keyboard commits it (the view reports the change) */
/* For tests: a key as it reaches the view (an Android key code: an arrow or Delete as a hardware key, DEL
 * as the soft keyboard's Backspace). */
void ux_and_test_textview_key(int handle, int node, int code) {
    if (!UX_NODE_OK(handle, node)) return;
    JNIEnv *env = envNow();
    jobject ed = tvAt(handle, node);
    if (!ed || !gTvKey) return;
    (*env)->CallVoidMethod(env, ed, gTvKey, (jint)code);
    check(env, "test_textview_key");
}
void ux_and_test_textview_type(int handle, int node, const char *text) {
    if (!UX_NODE_OK(handle, node)) return;
    JNIEnv *env = envNow();
    jobject ed = tvAt(handle, node);
    if (!ed) return;
    (*env)->CallVoidMethod(env, ed, gTvType, tvBytesOf(env, text, (int)strlen(text)));
    check(env, "test_textview_type");
}

/* ── onCreate: ours by lib_name; delegates to the app lib's (the glue) ──── */
typedef void (*onCreate_fn)(ANativeActivity *, void *, size_t);

/* A class from the bridge dex, through the APP's class loader (FindClass from a native thread
 * only sees the system loader). */
static jclass loadAppClass(JNIEnv *env, const char *name) {
    jclass actC = (*env)->GetObjectClass(env, gActivity);
    jmethodID getCl = (*env)->GetMethodID(env, actC, "getClassLoader", "()Ljava/lang/ClassLoader;");
    jobject loader = (*env)->CallObjectMethod(env, gActivity, getCl);
    jclass clCls = (*env)->GetObjectClass(env, loader);
    jmethodID loadClass = (*env)->GetMethodID(env, clCls, "loadClass", "(Ljava/lang/String;)Ljava/lang/Class;");
    jobject k = (*env)->CallObjectMethod(env, loader, loadClass, (*env)->NewStringUTF(env, name));
    if (!check(env, "loadAppClass") || !k) return NULL;
    return (jclass)(*env)->NewGlobalRef(env, k);
}

/* ── a clipboard of the app's own (UXPasteboard.setGeneral with a private board) ──
 * While it is on, a field's and a text view's Cut, Copy and Paste go through the bridge's privClip
 * (UXBridge.clipItem), and the system clipboard is left alone. */
static char *g_priv_text = NULL;
int ux_and_clip_private(int on) {
    JNIEnv *env = envNow();
    if (!gBridgeCls) return 0;
    jmethodID m = (*env)->GetStaticMethodID(env, gBridgeCls, "clipPrivate", "(Z)V");
    if (!m) { check(env, "clipPrivate"); return 0; }
    (*env)->CallStaticVoidMethod(env, gBridgeCls, m, on ? JNI_TRUE : JNI_FALSE);
    return check(env, "clip_private");
}
void ux_and_clip_private_set(const char *s) {
    JNIEnv *env = envNow();
    if (!gBridgeCls) return;
    jmethodID m = (*env)->GetStaticMethodID(env, gBridgeCls, "clipPrivateSet", "(Ljava/lang/String;)V");
    if (!m) { check(env, "clipPrivateSet"); return; }
    jstring js = (*env)->NewStringUTF(env, s ? s : "");
    (*env)->CallStaticVoidMethod(env, gBridgeCls, m, js);
    (*env)->DeleteLocalRef(env, js);
    check(env, "clip_private_set");
}
const char *ux_and_clip_private_text(void) {
    JNIEnv *env = envNow();
    if (!gBridgeCls) return NULL;
    jfieldID f = (*env)->GetStaticFieldID(env, gBridgeCls, "privClip", "Ljava/lang/String;");
    if (!f) { check(env, "privClip"); return NULL; }
    jstring js = (jstring)(*env)->GetStaticObjectField(env, gBridgeCls, f);
    if (!js) return NULL;
    const char *c = (*env)->GetStringUTFChars(env, js, NULL);
    free(g_priv_text);
    g_priv_text = strdup(c ? c : "");
    if (c) (*env)->ReleaseStringUTFChars(env, js, c);
    (*env)->DeleteLocalRef(env, js);
    return g_priv_text;
}
/* For tests: a text menu item (0 copy, 1 cut, 2 paste) on the view with the focus, as its menu or a
 * Control key gives it (TextView.onTextContextMenuItem); 1 if a text view took it. */
int ux_and_test_text_item(int which) {
    JNIEnv *env = envNow();
    if (!gActivity) return 0;
    jclass ac = (*env)->GetObjectClass(env, gActivity);
    jobject v = (*env)->CallObjectMethod(env, gActivity, (*env)->GetMethodID(env, ac, "getCurrentFocus", "()Landroid/view/View;"));
    (*env)->DeleteLocalRef(env, ac);
    if (!check(env, "getCurrentFocus") || !v) return 0;
    int took = 0;
    if ((*env)->IsInstanceOf(env, v, gEditCls)) {
        jint id = which == 0 ? 0x01020021 : which == 1 ? 0x01020020 : 0x01020022; /* android.R.id.copy, cut, paste */
        jclass vc = (*env)->GetObjectClass(env, v);
        took = (*env)->CallBooleanMethod(env, v, (*env)->GetMethodID(env, vc, "onTextContextMenuItem", "(I)Z"), id) ? 1 : 0;
        (*env)->DeleteLocalRef(env, vc);
        check(env, "onTextContextMenuItem");
    }
    (*env)->DeleteLocalRef(env, v);
    return took;
}
int ux_and_clip_private_count(void) {
    JNIEnv *env = envNow();
    if (!gBridgeCls) return 0;
    jfieldID f = (*env)->GetStaticFieldID(env, gBridgeCls, "privClipCount", "I");
    if (!f) { check(env, "privClipCount"); return 0; }
    return (int)(*env)->GetStaticIntField(env, gBridgeCls, f);
}
/* ── the clipboard (UXPasteboard.general) ─────────────────────────────────────
 * ClipboardManager's primary clip, as plain text.  Android has no change count: it moves with each
 * copy made here and each time the text read back differs from the last. */
static char *g_clip_text = NULL;
static int g_clip_count = 0;
static jobject clipManager(JNIEnv *env) {
    if (!gActivity) return NULL;
    jclass ctx = (*env)->FindClass(env, "android/content/Context");
    jstring svc = (*env)->NewStringUTF(env, "clipboard");
    jobject cm = (*env)->CallObjectMethod(env, gActivity, (*env)->GetMethodID(env, ctx, "getSystemService", "(Ljava/lang/String;)Ljava/lang/Object;"), svc);
    (*env)->DeleteLocalRef(env, svc);
    (*env)->DeleteLocalRef(env, ctx);
    return cm;
}
int ux_and_clip_set(const char *s) {
    JNIEnv *env = envNow();
    jobject cm = clipManager(env);
    if (!cm) return 0;
    jclass cd = (*env)->FindClass(env, "android/content/ClipData");
    jstring label = (*env)->NewStringUTF(env, "text");
    jstring text = (*env)->NewStringUTF(env, s ? s : "");
    jobject clip = (*env)->CallStaticObjectMethod(env, cd, (*env)->GetStaticMethodID(env, cd, "newPlainText",
        "(Ljava/lang/CharSequence;Ljava/lang/CharSequence;)Landroid/content/ClipData;"), label, text);
    jclass cmc = (*env)->GetObjectClass(env, cm);
    if (clip) (*env)->CallVoidMethod(env, cm, (*env)->GetMethodID(env, cmc, "setPrimaryClip", "(Landroid/content/ClipData;)V"), clip);
    free(g_clip_text);
    g_clip_text = strdup(s ? s : "");
    g_clip_count++;
    (*env)->DeleteLocalRef(env, cmc);
    if (clip) (*env)->DeleteLocalRef(env, clip);
    (*env)->DeleteLocalRef(env, text);
    (*env)->DeleteLocalRef(env, label);
    (*env)->DeleteLocalRef(env, cd);
    (*env)->DeleteLocalRef(env, cm);
    return check(env, "clip_set");
}
const char *ux_and_clip_text(void) {
    JNIEnv *env = envNow();
    jobject cm = clipManager(env);
    if (!cm) return NULL;
    jclass cmc = (*env)->GetObjectClass(env, cm);
    jobject clip = (*env)->CallObjectMethod(env, cm, (*env)->GetMethodID(env, cmc, "getPrimaryClip", "()Landroid/content/ClipData;"));
    const char *out = NULL;
    if (clip) {
        jclass cd = (*env)->GetObjectClass(env, clip);
        jint n = (*env)->CallIntMethod(env, clip, (*env)->GetMethodID(env, cd, "getItemCount", "()I"));
        if (n > 0) {
            jobject item = (*env)->CallObjectMethod(env, clip, (*env)->GetMethodID(env, cd, "getItemAt", "(I)Landroid/content/ClipData$Item;"), 0);
            jclass ic = (*env)->GetObjectClass(env, item);
            jobject cs = (*env)->CallObjectMethod(env, item, (*env)->GetMethodID(env, ic, "coerceToText", "(Landroid/content/Context;)Ljava/lang/CharSequence;"), gActivity);
            if (cs) {
                jclass oc = (*env)->FindClass(env, "java/lang/Object");
                jstring js = (jstring)(*env)->CallObjectMethod(env, cs, (*env)->GetMethodID(env, oc, "toString", "()Ljava/lang/String;"));
                const char *c = js ? (*env)->GetStringUTFChars(env, js, NULL) : NULL;
                if (c) {
                    if (!g_clip_text || strcmp(g_clip_text, c) != 0) { free(g_clip_text); g_clip_text = strdup(c); g_clip_count++; }
                    out = g_clip_text;
                    (*env)->ReleaseStringUTFChars(env, js, c);
                }
                if (js) (*env)->DeleteLocalRef(env, js);
                (*env)->DeleteLocalRef(env, oc);
                (*env)->DeleteLocalRef(env, cs);
            }
            (*env)->DeleteLocalRef(env, ic);
            (*env)->DeleteLocalRef(env, item);
        }
        (*env)->DeleteLocalRef(env, cd);
        (*env)->DeleteLocalRef(env, clip);
    }
    (*env)->DeleteLocalRef(env, cmc);
    (*env)->DeleteLocalRef(env, cm);
    check(env, "clip_text");
    return out;
}
int ux_and_clip_count(void) { return g_clip_count; }
/* The clipboard's other kinds (UXPasteboard.types, dataForType, setData): 1 plain text, 2 HTML (a ClipData
 * item's htmlText, as UTF-8), 4 a picture, read only: the clip's item URI opened through the
 * ContentResolver while the clip is current, decoded with BitmapFactory and given as PNG.  A picture is
 * not written: offering one would need a provider in the app (UXFileProvider) that the app may leave out. */
static jobject clipItem0(JNIEnv *env, jobject cm, jobject *clipOut) {
    jclass cmc = (*env)->GetObjectClass(env, cm);
    jobject clip = (*env)->CallObjectMethod(env, cm, (*env)->GetMethodID(env, cmc, "getPrimaryClip", "()Landroid/content/ClipData;"));
    (*env)->DeleteLocalRef(env, cmc);
    *clipOut = clip;
    if (!clip) return NULL;
    jclass cd = (*env)->GetObjectClass(env, clip);
    jint n = (*env)->CallIntMethod(env, clip, (*env)->GetMethodID(env, cd, "getItemCount", "()I"));
    jobject item = n > 0 ? (*env)->CallObjectMethod(env, clip, (*env)->GetMethodID(env, cd, "getItemAt", "(I)Landroid/content/ClipData$Item;"), 0) : NULL;
    (*env)->DeleteLocalRef(env, cd);
    return item;
}
static char *g_clip_html = NULL;
/* the first item's HTML, kept until the next call; NULL for none */
static const char *clipHtml(void) {
    JNIEnv *env = envNow();
    jobject cm = clipManager(env);
    if (!cm) return NULL;
    jobject clip = NULL;
    jobject item = clipItem0(env, cm, &clip);
    const char *out = NULL;
    if (item) {
        jclass ic = (*env)->GetObjectClass(env, item);
        jstring js = (jstring)(*env)->CallObjectMethod(env, item, (*env)->GetMethodID(env, ic, "getHtmlText", "()Ljava/lang/String;"));
        const char *c = js ? (*env)->GetStringUTFChars(env, js, NULL) : NULL;
        if (c) {
            free(g_clip_html);
            g_clip_html = strdup(c);
            out = g_clip_html;
            (*env)->ReleaseStringUTFChars(env, js, c);
        }
        if (js) (*env)->DeleteLocalRef(env, js);
        (*env)->DeleteLocalRef(env, ic);
        (*env)->DeleteLocalRef(env, item);
    }
    if (clip) (*env)->DeleteLocalRef(env, clip);
    (*env)->DeleteLocalRef(env, cm);
    check(env, "clip_html");
    return out;
}
/* whether the primary clip offers a picture (its description has an image/ MIME type) */
static int clipHasPicture(void) {
    JNIEnv *env = envNow();
    jobject cm = clipManager(env);
    if (!cm) return 0;
    jclass cmc = (*env)->GetObjectClass(env, cm);
    jobject desc = (*env)->CallObjectMethod(env, cm, (*env)->GetMethodID(env, cmc, "getPrimaryClipDescription", "()Landroid/content/ClipDescription;"));
    int has = 0;
    if (desc && check(env, "clip desc")) {
        jclass dc = (*env)->GetObjectClass(env, desc);
        jstring any = (*env)->NewStringUTF(env, "image/*");
        has = (*env)->CallBooleanMethod(env, desc, (*env)->GetMethodID(env, dc, "hasMimeType", "(Ljava/lang/String;)Z"), any) ? 1 : 0;
        (*env)->DeleteLocalRef(env, any);
        (*env)->DeleteLocalRef(env, dc);
        (*env)->DeleteLocalRef(env, desc);
    }
    (*env)->DeleteLocalRef(env, cmc);
    (*env)->DeleteLocalRef(env, cm);
    check(env, "clip has picture");
    return has;
}
/* the first item's picture as PNG, kept until the next call (its length in *n); NULL for none */
static unsigned char *g_clip_png = NULL;
static unsigned char *clipPicture(int *n) {
    *n = 0;
    if (!clipHasPicture()) return NULL;
    JNIEnv *env = envNow();
    jobject cm = clipManager(env);
    if (!cm) return NULL;
    jobject clip = NULL;
    jobject item = clipItem0(env, cm, &clip);
    unsigned char *out = NULL;
    jobject uri = NULL, cr = NULL, in = NULL, bm = NULL, bos = NULL;
    jbyteArray arr = NULL;
    if (item) {
        jclass ic = (*env)->GetObjectClass(env, item);
        uri = (*env)->CallObjectMethod(env, item, (*env)->GetMethodID(env, ic, "getUri", "()Landroid/net/Uri;"));
        (*env)->DeleteLocalRef(env, ic);
    }
    if (uri && check(env, "clip uri")) {
        jclass ctx = (*env)->FindClass(env, "android/content/Context");
        cr = (*env)->CallObjectMethod(env, gActivity, (*env)->GetMethodID(env, ctx, "getContentResolver", "()Landroid/content/ContentResolver;"));
        (*env)->DeleteLocalRef(env, ctx);
        jclass crc = cr ? (*env)->GetObjectClass(env, cr) : NULL;
        in = crc ? (*env)->CallObjectMethod(env, cr, (*env)->GetMethodID(env, crc, "openInputStream", "(Landroid/net/Uri;)Ljava/io/InputStream;"), uri) : NULL;
        if (crc) (*env)->DeleteLocalRef(env, crc);
        if (!check(env, "clip open")) in = NULL; /* a provider that refuses (no grant any more) */
    }
    if (in) {
        jclass bf = (*env)->FindClass(env, "android/graphics/BitmapFactory");
        bm = (*env)->CallStaticObjectMethod(env, bf, (*env)->GetStaticMethodID(env, bf, "decodeStream",
                 "(Ljava/io/InputStream;)Landroid/graphics/Bitmap;"), in);
        (*env)->DeleteLocalRef(env, bf);
        check(env, "clip decode");
        jclass isc = (*env)->GetObjectClass(env, in);
        (*env)->CallVoidMethod(env, in, (*env)->GetMethodID(env, isc, "close", "()V"));
        (*env)->DeleteLocalRef(env, isc);
        check(env, "clip close");
    }
    if (bm) {
        jclass bosc = (*env)->FindClass(env, "java/io/ByteArrayOutputStream");
        bos = (*env)->NewObject(env, bosc, (*env)->GetMethodID(env, bosc, "<init>", "()V"));
        jclass fmt = (*env)->FindClass(env, "android/graphics/Bitmap$CompressFormat");
        jobject png = (*env)->GetStaticObjectField(env, fmt, (*env)->GetStaticFieldID(env, fmt, "PNG", "Landroid/graphics/Bitmap$CompressFormat;"));
        jclass bmc = (*env)->GetObjectClass(env, bm);
        jboolean ok = (*env)->CallBooleanMethod(env, bm, (*env)->GetMethodID(env, bmc, "compress",
                          "(Landroid/graphics/Bitmap$CompressFormat;ILjava/io/OutputStream;)Z"), png, 100, bos);
        if (ok && check(env, "clip compress"))
            arr = (jbyteArray)(*env)->CallObjectMethod(env, bos, (*env)->GetMethodID(env, bosc, "toByteArray", "()[B"));
        (*env)->DeleteLocalRef(env, bmc);
        (*env)->DeleteLocalRef(env, png);
        (*env)->DeleteLocalRef(env, fmt);
        (*env)->DeleteLocalRef(env, bosc);
    }
    if (arr && check(env, "clip bytes")) {
        jsize len = (*env)->GetArrayLength(env, arr);
        free(g_clip_png);
        g_clip_png = malloc(len > 0 ? (size_t)len : 1);
        (*env)->GetByteArrayRegion(env, arr, 0, len, (jbyte *)g_clip_png);
        *n = (int)len;
        out = g_clip_png;
    }
    jobject refs[] = { arr, bos, bm, in, cr, uri, item, clip, cm };
    for (int i = 0; i < 9; i++) if (refs[i]) (*env)->DeleteLocalRef(env, refs[i]);
    check(env, "clip picture");
    return out;
}
int ux_and_clip_kinds(void) {
    int k = 0;
    if (ux_and_clip_text()) k |= 1;
    if (clipHtml()) k |= 2;
    if (clipHasPicture()) k |= 4;
    return k;
}
int ux_and_clip_read(int kind, unsigned char *out, int cap) {
    if (kind == 4) {
        int n = 0;
        unsigned char *p = clipPicture(&n);
        if (!p) return -1;
        if (out && cap > 0 && n > 0) memcpy(out, p, (size_t)(n < cap ? n : cap));
        return n;
    }
    const char *s = kind == 1 ? ux_and_clip_text() : kind == 2 ? clipHtml() : NULL;
    if (!s) return -1;
    int n = (int)strlen(s);
    if (out && cap > 0 && n > 0) memcpy(out, s, (size_t)(n < cap ? n : cap));
    return n;
}
static char *g_clip_w_text = NULL, *g_clip_w_html = NULL;
static int g_clip_writing = 0;
int ux_and_clip_write_begin(void) {
    free(g_clip_w_text); free(g_clip_w_html);
    g_clip_w_text = g_clip_w_html = NULL;
    g_clip_writing = 1;
    return 1;
}
void ux_and_clip_write_add(int kind, const unsigned char *b, int n) {
    if (!g_clip_writing || n < 0 || (kind != 1 && kind != 2)) return;
    char *c = malloc((size_t)n + 1);
    memcpy(c, b, (size_t)n);
    c[n] = 0;
    if (kind == 1) { free(g_clip_w_text); g_clip_w_text = c; }
    else { free(g_clip_w_html); g_clip_w_html = c; }
}
/* one ClipData: HTML with its text (newHtmlText), or the text alone */
static int clipSetHtml(const char *text, const char *html) {
    JNIEnv *env = envNow();
    jobject cm = clipManager(env);
    if (!cm) return 0;
    jclass cd = (*env)->FindClass(env, "android/content/ClipData");
    jstring label = (*env)->NewStringUTF(env, "text");
    jstring jt = (*env)->NewStringUTF(env, text ? text : "");
    jstring jh = html ? (*env)->NewStringUTF(env, html) : NULL;
    jobject clip = jh
        ? (*env)->CallStaticObjectMethod(env, cd, (*env)->GetStaticMethodID(env, cd, "newHtmlText",
              "(Ljava/lang/CharSequence;Ljava/lang/CharSequence;Ljava/lang/String;)Landroid/content/ClipData;"), label, jt, jh)
        : (*env)->CallStaticObjectMethod(env, cd, (*env)->GetStaticMethodID(env, cd, "newPlainText",
              "(Ljava/lang/CharSequence;Ljava/lang/CharSequence;)Landroid/content/ClipData;"), label, jt);
    jclass cmc = (*env)->GetObjectClass(env, cm);
    if (clip) (*env)->CallVoidMethod(env, cm, (*env)->GetMethodID(env, cmc, "setPrimaryClip", "(Landroid/content/ClipData;)V"), clip);
    free(g_clip_text);
    g_clip_text = strdup(text ? text : "");
    g_clip_count++;
    (*env)->DeleteLocalRef(env, cmc);
    if (clip) (*env)->DeleteLocalRef(env, clip);
    if (jh) (*env)->DeleteLocalRef(env, jh);
    (*env)->DeleteLocalRef(env, jt);
    (*env)->DeleteLocalRef(env, label);
    (*env)->DeleteLocalRef(env, cd);
    (*env)->DeleteLocalRef(env, cm);
    return check(env, "clip_set_html");
}
int ux_and_clip_write_end(void) {
    if (!g_clip_writing) return 0;
    g_clip_writing = 0;
    if (!g_clip_w_text && !g_clip_w_html) return 1; /* a picture alone: not carried here */
    return clipSetHtml(g_clip_w_text, g_clip_w_html);
}
/* For tests, another app's copy of a page; and the length of what the clipboard holds of a kind (-1 none). */
void ux_and_test_clip_html(const char *html, const char *text) { clipSetHtml(text, html); }
/* For tests, another app's copy of a picture: w x h ARGB pixels written as a PNG into MediaStore (an item the
 * media provider holds, which an app may add without a permission from Android 10 on), and its content:
 * URI put on the clipboard with an image MIME type, as a gallery's Copy does.  The item is deleted again by
 * ux_and_test_clip_cleanup. */
static jobject g_test_pic_uri = NULL; /* global ref */
int ux_and_test_clip_picture(int w, int h, const unsigned int *argb) {
    JNIEnv *env = envNow();
    jobject cm = clipManager(env);
    if (!cm || w <= 0 || h <= 0) return 0;
    jclass bmc = (*env)->FindClass(env, "android/graphics/Bitmap");
    jclass cfg = (*env)->FindClass(env, "android/graphics/Bitmap$Config");
    jobject argb8 = (*env)->GetStaticObjectField(env, cfg, (*env)->GetStaticFieldID(env, cfg, "ARGB_8888", "Landroid/graphics/Bitmap$Config;"));
    jintArray px = (*env)->NewIntArray(env, w * h);
    (*env)->SetIntArrayRegion(env, px, 0, w * h, (const jint *)argb);
    jobject bm = (*env)->CallStaticObjectMethod(env, bmc, (*env)->GetStaticMethodID(env, bmc, "createBitmap",
                     "([IIILandroid/graphics/Bitmap$Config;)Landroid/graphics/Bitmap;"), px, w, h, argb8);
    jclass ctx = (*env)->FindClass(env, "android/content/Context");
    jobject cr = (*env)->CallObjectMethod(env, gActivity, (*env)->GetMethodID(env, ctx, "getContentResolver", "()Landroid/content/ContentResolver;"));
    jclass crc = (*env)->GetObjectClass(env, cr);
    jclass cvc = (*env)->FindClass(env, "android/content/ContentValues");
    jobject cv = (*env)->NewObject(env, cvc, (*env)->GetMethodID(env, cvc, "<init>", "()V"));
    jmethodID put = (*env)->GetMethodID(env, cvc, "put", "(Ljava/lang/String;Ljava/lang/String;)V");
    (*env)->CallVoidMethod(env, cv, put, (*env)->NewStringUTF(env, "_display_name"), (*env)->NewStringUTF(env, "uxclip-test.png"));
    (*env)->CallVoidMethod(env, cv, put, (*env)->NewStringUTF(env, "mime_type"), (*env)->NewStringUTF(env, "image/png"));
    jclass media = (*env)->FindClass(env, "android/provider/MediaStore$Images$Media");
    jobject where = (*env)->GetStaticObjectField(env, media, (*env)->GetStaticFieldID(env, media, "EXTERNAL_CONTENT_URI", "Landroid/net/Uri;"));
    jobject uri = (*env)->CallObjectMethod(env, cr, (*env)->GetMethodID(env, crc, "insert",
                      "(Landroid/net/Uri;Landroid/content/ContentValues;)Landroid/net/Uri;"), where, cv);
    if (!check(env, "test clip insert") || !uri) return 0;
    jobject os = (*env)->CallObjectMethod(env, cr, (*env)->GetMethodID(env, crc, "openOutputStream", "(Landroid/net/Uri;)Ljava/io/OutputStream;"), uri);
    if (!check(env, "test clip output") || !os) return 0;
    jclass fmt = (*env)->FindClass(env, "android/graphics/Bitmap$CompressFormat");
    jobject png = (*env)->GetStaticObjectField(env, fmt, (*env)->GetStaticFieldID(env, fmt, "PNG", "Landroid/graphics/Bitmap$CompressFormat;"));
    (*env)->CallBooleanMethod(env, bm, (*env)->GetMethodID(env, bmc, "compress", "(Landroid/graphics/Bitmap$CompressFormat;ILjava/io/OutputStream;)Z"), png, 100, os);
    jclass osc = (*env)->GetObjectClass(env, os);
    (*env)->CallVoidMethod(env, os, (*env)->GetMethodID(env, osc, "close", "()V"));
    if (!check(env, "test clip write")) return 0;
    if (g_test_pic_uri) (*env)->DeleteGlobalRef(env, g_test_pic_uri);
    g_test_pic_uri = (*env)->NewGlobalRef(env, uri);
    jclass dc = (*env)->FindClass(env, "android/content/ClipDescription");
    jclass sc = (*env)->FindClass(env, "java/lang/String");
    jobjectArray mimes = (*env)->NewObjectArray(env, 1, sc, (*env)->NewStringUTF(env, "image/png"));
    jobject desc = (*env)->NewObject(env, dc, (*env)->GetMethodID(env, dc, "<init>", "(Ljava/lang/CharSequence;[Ljava/lang/String;)V"),
                                     (*env)->NewStringUTF(env, "picture"), mimes);
    jclass itc = (*env)->FindClass(env, "android/content/ClipData$Item");
    jobject item = (*env)->NewObject(env, itc, (*env)->GetMethodID(env, itc, "<init>", "(Landroid/net/Uri;)V"), uri);
    jclass cd = (*env)->FindClass(env, "android/content/ClipData");
    jobject clip = (*env)->NewObject(env, cd, (*env)->GetMethodID(env, cd, "<init>", "(Landroid/content/ClipDescription;Landroid/content/ClipData$Item;)V"), desc, item);
    jclass cmc = (*env)->GetObjectClass(env, cm);
    (*env)->CallVoidMethod(env, cm, (*env)->GetMethodID(env, cmc, "setPrimaryClip", "(Landroid/content/ClipData;)V"), clip);
    g_clip_count++;
    return check(env, "test clip picture");
}
/* the MediaStore item the picture test added, deleted */
void ux_and_test_clip_cleanup(void) {
    JNIEnv *env = envNow();
    if (!g_test_pic_uri || !gActivity) return;
    jclass ctx = (*env)->FindClass(env, "android/content/Context");
    jobject cr = (*env)->CallObjectMethod(env, gActivity, (*env)->GetMethodID(env, ctx, "getContentResolver", "()Landroid/content/ContentResolver;"));
    jclass crc = (*env)->GetObjectClass(env, cr);
    (*env)->CallIntMethod(env, cr, (*env)->GetMethodID(env, crc, "delete", "(Landroid/net/Uri;Ljava/lang/String;[Ljava/lang/String;)I"),
                          g_test_pic_uri, NULL, NULL);
    (*env)->DeleteGlobalRef(env, g_test_pic_uri);
    g_test_pic_uri = NULL;
    check(env, "test clip cleanup");
}
int ux_and_test_clip_length(int kind) {
    if (kind == 4) { int n = 0; return clipPicture(&n) ? n : -1; }
    const char *s = kind == 1 ? ux_and_clip_text() : kind == 2 ? clipHtml() : NULL;
    return s ? (int)strlen(s) : -1;
}
/* ── the appearance (UXApplication.isDarkAppearance) ──────────────────────────
 * The activity's configuration: night mode (uiMode's UI_MODE_NIGHT_YES).  A change reaches
 * onConfigurationChanged when the manifest says the activity handles uiMode itself; the glue's own
 * handler runs first, then the neutral layer is told. */
static void (*g_appearance_fn)(void) = NULL;
static void (*g_glueConfigChanged)(ANativeActivity*) = NULL;
/* Reduce motion (UXAccessibility.prefersReducedMotion): Settings.Global's animator_duration_scale 0
 * (Developer options' "Animator duration scale: off", and Accessibility's "Remove animations").  The
 * setting changes outside the app, so it is asked again whenever the activity resumes or its
 * configuration changes, and the neutral layer posts only a real change. */
static void (*g_motion_fn)(void) = NULL;
static void (*g_glueResume)(ANativeActivity*) = NULL;
void ux_and_motion_watch(void *fn) { g_motion_fn = (void (*)(void))fn; }
void ux_and_appearance_watch(void *fn) { g_appearance_fn = (void (*)(void))fn; }
int ux_and_reduced_motion(void) {
    if (!gActivity) return 0;
    JNIEnv *env = envNow();
    int reduced = 0;
    jclass ctx = (*env)->FindClass(env, "android/content/Context");
    jclass glob = (*env)->FindClass(env, "android/provider/Settings$Global");
    if (ctx && glob) {
        jobject cr = (*env)->CallObjectMethod(env, gActivity, (*env)->GetMethodID(env, ctx, "getContentResolver", "()Landroid/content/ContentResolver;"));
        jmethodID getF = (*env)->GetStaticMethodID(env, glob, "getFloat", "(Landroid/content/ContentResolver;Ljava/lang/String;F)F");
        if (cr && getF) {
            jstring key = (*env)->NewStringUTF(env, "animator_duration_scale");
            jfloat scale = (*env)->CallStaticFloatMethod(env, glob, getF, cr, key, (jfloat)1.0f);
            reduced = scale == 0.0f;
            (*env)->DeleteLocalRef(env, key);
        }
        if (cr) (*env)->DeleteLocalRef(env, cr);
    }
    if (ctx) (*env)->DeleteLocalRef(env, ctx);
    if (glob) (*env)->DeleteLocalRef(env, glob);
    check(env, "reduced_motion");
    return reduced;
}
static void onResumed(ANativeActivity *activity) {
    if (g_glueResume) g_glueResume(activity);
    if (g_motion_fn) g_motion_fn();
}
int ux_and_appearance_is_dark(void) {
    if (!gActivity) return 0;
    JNIEnv *env = envNow();
    jclass ctx = (*env)->FindClass(env, "android/content/Context");
    jclass resC = (*env)->FindClass(env, "android/content/res/Resources");
    jclass cfgC = (*env)->FindClass(env, "android/content/res/Configuration");
    int dark = 0;
    if (ctx && resC && cfgC) {
        jobject res = (*env)->CallObjectMethod(env, gActivity, (*env)->GetMethodID(env, ctx, "getResources", "()Landroid/content/res/Resources;"));
        jobject cfg = res ? (*env)->CallObjectMethod(env, res, (*env)->GetMethodID(env, resC, "getConfiguration", "()Landroid/content/res/Configuration;")) : NULL;
        if (cfg) {
            jint mode = (*env)->GetIntField(env, cfg, (*env)->GetFieldID(env, cfgC, "uiMode", "I"));
            dark = (mode & 0x30) == 0x20; /* UI_MODE_NIGHT_MASK, UI_MODE_NIGHT_YES */
            (*env)->DeleteLocalRef(env, cfg);
        }
        if (res) (*env)->DeleteLocalRef(env, res);
    }
    if (ctx) (*env)->DeleteLocalRef(env, ctx);
    if (resC) (*env)->DeleteLocalRef(env, resC);
    if (cfgC) (*env)->DeleteLocalRef(env, cfgC);
    check(env, "appearance");
    return dark;
}
/* The app's own appearance (UXApplication.setAppearance): UiModeManager.setApplicationNightMode,
   Android 12 (API 31) on: MODE_NIGHT_AUTO 0, _NO 1, _YES 2, the same numbers.  Android then changes
   the configuration (onConfigurationChanged).  Earlier Androids keep the system's look natively. */
void ux_and_set_app_appearance(int mode) {
    if (!gActivity || apiLevel() < 31) return;
    JNIEnv *env = envNow();
    jclass ctx = (*env)->FindClass(env, "android/content/Context");
    jstring svc = (*env)->NewStringUTF(env, "uimode");
    jobject um = (*env)->CallObjectMethod(env, gActivity, (*env)->GetMethodID(env, ctx, "getSystemService", "(Ljava/lang/String;)Ljava/lang/Object;"), svc);
    if (um) {
        jclass umc = (*env)->GetObjectClass(env, um);
        (*env)->CallVoidMethod(env, um, (*env)->GetMethodID(env, umc, "setApplicationNightMode", "(I)V"), (jint)mode);
        (*env)->DeleteLocalRef(env, umc);
        (*env)->DeleteLocalRef(env, um);
    }
    (*env)->DeleteLocalRef(env, svc);
    (*env)->DeleteLocalRef(env, ctx);
    check(env, "set_app_appearance");
}
static void onConfigChanged(ANativeActivity *activity) {
    if (g_glueConfigChanged) g_glueConfigChanged(activity);
    /* a change of night mode: every window's ground and the status bar's icons follow (the bridge's own
       views follow in their onConfigurationChanged) */
    if (gRootAttached) {
        JNIEnv *env = envNow();
        jmethodID rg = (*env)->GetStaticMethodID(env, gBridgeCls, "reground", "(Landroid/view/View;)V");
        for (int i = 1; rg && i < UXA_MAXW; i++)
            if (gWinV[i]) (*env)->CallStaticVoidMethod(env, gBridgeCls, rg, gWinV[i]);
        and_status_icons(env);
        check(env, "reground");
    }
    /* a rotation (or any size change) reaches here, not a new activity, once the manifest lists it:
     * the windows follow the new screen */
    if (gRootAttached) {
        JNIEnv *env = envNow();
        int w = 0, h = 0;
        screenNow(env, &w, &h);
        screenChanged(env, w, h);
    }
    if (g_appearance_fn) g_appearance_fn();
    if (g_motion_fn) g_motion_fn();
}
JNIEXPORT void ANativeActivity_onCreate(ANativeActivity *activity,
                                        void *saved, size_t savedSize) {
    JNIEnv *env = activity->env;
    gVm = activity->vm;
    gActivity = (*env)->NewGlobalRef(env, activity->clazz);

    /* GIVE THE WINDOW BACK TO THE VIEWS.  NativeActivity.onCreate takes the window's surface
     * (takeSurface) and its input queue (takeInputQueue) for native code, then calls us.  This
     * backend draws with real Android views instead -- a UXDrawView per window and native widget
     * overlays -- so with the surface taken nothing was ever composited (the screen stayed black),
     * and with the input queue taken every key and touch went to a queue nothing reads: real taps
     * never reached a widget, and the system Back never reached an OnBackInvokedCallback.  The
     * gates did not notice because they inject clicks and read state programmatically.  Handing
     * both back (null) here, still inside onCreate and before the decor is attached, makes it an
     * ordinary view-based window; the format goes back to RGBA_8888 from NativeActivity's RGB_565. */
    {
        jclass aC = (*env)->GetObjectClass(env, gActivity);
        jmethodID getWin = (*env)->GetMethodID(env, aC, "getWindow", "()Landroid/view/Window;");
        jobject w = (*env)->CallObjectMethod(env, gActivity, getWin);
        jclass wC = (*env)->FindClass(env, "android/view/Window");
        jmethodID takeS = (*env)->GetMethodID(env, wC, "takeSurface", "(Landroid/view/SurfaceHolder$Callback2;)V");
        jmethodID takeQ = (*env)->GetMethodID(env, wC, "takeInputQueue", "(Landroid/view/InputQueue$Callback;)V");
        jmethodID fmt = (*env)->GetMethodID(env, wC, "setFormat", "(I)V");
        (*env)->CallVoidMethod(env, w, takeS, NULL);
        (*env)->CallVoidMethod(env, w, takeQ, NULL);
        (*env)->CallVoidMethod(env, w, fmt, 1 /* PixelFormat.RGBA_8888 */);
        check(env, "untake surface/input");
    }

    /* the bridge dex, via the APP loader (the spike's finding #2) */
    jclass actC = (*env)->GetObjectClass(env, gActivity);
    jmethodID getCl = (*env)->GetMethodID(env, actC, "getClassLoader",
                                          "()Ljava/lang/ClassLoader;");
    jobject loader = (*env)->CallObjectMethod(env, gActivity, getCl);
    jclass clCls = (*env)->GetObjectClass(env, loader);
    jmethodID loadClass = (*env)->GetMethodID(env, clCls, "loadClass",
                                              "(Ljava/lang/String;)Ljava/lang/Class;");
    #define LOADC(var, name) \
        var = (jclass)(*env)->NewGlobalRef(env, (*env)->CallObjectMethod(env, loader, \
                  loadClass, (*env)->NewStringUTF(env, name))); \
        if (!check(env, "loadClass " name) || !var) { LOG("FAIL: no %s", name); return; }
    LOADC(gBridgeCls, "UXBridge")
    LOADC(gRunCls, "UXRun")
    LOADC(gDrawCls, "UXDrawView")
    LOADC(gTableCls, "UXTable")
    LOADC(gMenuCls, "UXMenuButton")
    LOADC(gPickerCls, "UXBridge$Picker")
    LOADC(gTextEditCls, "UXTextEdit")
    LOADC(gFieldEditCls, "UXField")
    gFieldEditInit = (*env)->GetMethodID(env, gFieldEditCls, "<init>", "(Landroid/content/Context;)V");
    if (!check(env, "UXField <init>"))
        gFieldEditInit = 0;
    tvClassReady(env);
    LOADC(gHtmlCls, "UXHtmlView")
    htmlClassReady(env);

    static const JNINativeMethod nb[] = {
        { "nativeFire", "(I)V", (void *)n_fire },
        { "nativeValue", "(II)V", (void *)n_value },
        { "nativeText", "(ILjava/lang/String;)V", (void *)n_text },
        { "nativeSubmit", "(I)V", (void *)n_submit },
        { "nativeEnded", "(I)V", (void *)n_ended },
        { "nativeBegan", "(I)V", (void *)n_began },
        { "nativeKey", "(II)Z", (void *)n_key },
        { "nativeSearchText", "(IILjava/lang/String;)V", (void *)n_search_text },
        { "nativeSearchSubmit", "(II)V", (void *)n_search_submit },
        { "nativeSheetDismiss", "(I)V", (void *)n_sheet_dismiss },
        { "nativeIme", "(I)V", (void *)n_ime },
        { "nativeNotifyAnswer", "(I)V", (void *)n_notify_answer },
        { "nativeNotifyOpened", "(Ljava/lang/String;)V", (void *)n_notify_opened },
        { "nativeNotifyAction", "(Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;)V", (void *)n_notify_action },
        { "nativeCameraEvent", "(I)V", (void *)n_camera_event },
        { "nativePrintDone", "(II)V", (void *)n_print_done },
        { "nativeNetPath", "(IIIII)V", (void *)n_net_path },
    };
    static const JNINativeMethod nr[] = { { "nativeRun", "(I)V", (void *)n_run } };
    static const JNINativeMethod nd[] = { { "nativeDraw", "(ILandroid/graphics/Canvas;II)V", (void *)n_draw },
                                          { "nativeTouch", "(IIFF)V", (void *)n_touch },
                                          { "nativeKey", "(IIII)I", (void *)n_draw_key } };
    (*env)->RegisterNatives(env, gBridgeCls, nb, (jint)(sizeof nb / sizeof nb[0]));
    (*env)->RegisterNatives(env, gRunCls, nr, 1);
    (*env)->RegisterNatives(env, gDrawCls, nd, (jint)(sizeof nd / sizeof nd[0]));
    static const JNINativeMethod nt[] = {
        { "nativeRows", "(I)I", (void *)n_tbl_rows },
        { "nativeCell", "(III)Ljava/lang/String;", (void *)n_tbl_cell },
        { "nativeCols", "(I)I", (void *)n_tbl_cols },
        { "nativeTitle", "(II)Ljava/lang/String;", (void *)n_tbl_title },
        { "nativeColWidth", "(II)I", (void *)n_tbl_width },
        { "nativeSelect", "(I[I)V", (void *)n_tbl_select },
        { "nativeRowMenu", "(IIII)I", (void *)n_tbl_rowmenu },
        { "nativeMenuKey", "(I)I", (void *)n_tbl_menukey },
        { "nativeTableKey", "(IIII)I", (void *)n_tbl_key },
        { "nativeContextPick", "(I)V", (void *)n_ctx_pick },
        { "nativeLevel", "(II)I", (void *)n_tbl_level },
        { "nativeDisclosure", "(II)I", (void *)n_tbl_disclosure },
        { "nativeToggle", "(II)V", (void *)n_tbl_toggle },
        { "nativeSourceList", "(I)I", (void *)n_tbl_sourcelist },
        { "nativeBadge", "(II)Ljava/lang/String;", (void *)n_tbl_badge },
        { "nativeGroup", "(II)I", (void *)n_tbl_group },
        { "nativeIcon", "(II)Ljava/lang/String;", (void *)n_tbl_icon },
        { "nativeCellDrawn", "(III)I", (void *)n_tbl_cell_drawn },
        { "nativeCellDraw", "(IIILandroid/graphics/Canvas;II)V", (void *)n_tbl_cell_draw },
        { "nativeRowHeight", "(II)I", (void *)n_tbl_row_height },
        { "nativeRefresh", "(I)V", (void *)n_tbl_refresh },
        { "nativeSwipeCount", "(III)I", (void *)n_sw_count },
        { "nativeSwipeTitle", "(IIII)Ljava/lang/String;", (void *)n_sw_title },
        { "nativeSwipeColor", "(IIII)I", (void *)n_sw_color },
        { "nativeSwipeChose", "(IIII)V", (void *)n_sw_chose },
    };
    (*env)->RegisterNatives(env, gTableCls, nt, (jint)(sizeof nt / sizeof nt[0]));
    static const JNINativeMethod nm[] = { { "nativeMenuPick", "(II)V", (void *)n_menu_pick } };
    (*env)->RegisterNatives(env, gMenuCls, nm, 1);
    static const JNINativeMethod np[] = { { "nativePicked", "(Ljava/lang/String;)V", (void *)n_picked } };
    (*env)->RegisterNatives(env, gPickerCls, np, 1);
    gRunInit = (*env)->GetMethodID(env, gRunCls, "<init>", "(I)V");
    if (!check(env, "RegisterNatives")) return;

    /* a Handler on the main looper, for runLoop()'s post */
    jclass looperCls = (*env)->FindClass(env, "android/os/Looper");
    jmethodID getMain = (*env)->GetStaticMethodID(env, looperCls, "getMainLooper",
                                                  "()Landroid/os/Looper;");
    jobject mainLooper = (*env)->CallStaticObjectMethod(env, looperCls, getMain);
    jclass handlerCls = (*env)->FindClass(env, "android/os/Handler");
    jmethodID hInit = (*env)->GetMethodID(env, handlerCls, "<init>", "(Landroid/os/Looper;)V");
    jobject h = (*env)->NewObject(env, handlerCls, hInit, mainLooper);
    gHandler = (*env)->NewGlobalRef(env, h);
    gPost = (*env)->GetMethodID(env, handlerCls, "post", "(Ljava/lang/Runnable;)Z");
    gPostDelayed = (*env)->GetMethodID(env, handlerCls, "postDelayed", "(Ljava/lang/Runnable;J)Z");
    if (!check(env, "Handler")) return;

    /* promote this lib to the global group so the app lib's undefined
     * ux_and_* imports can bind against it, then load + delegate */
    if (!dlopen("libUXAndroid.so", RTLD_NOW | RTLD_GLOBAL))
        LOG("self-promote failed: %s", dlerror());
    /* The app lib: libxtapp.so where a script packed it under that name; else the one the manifest names
     * (org.compile_xc.app_lib, which xcc's --emit-apk writes); else whichever library in
     * the app's own native-library folder has the glue (xcc's --emit-apk packs lib<-o stem>.so, which
     * need not match the package: --bundle-id net.e3mail.android packs libe3mail.so); else, for an APK
     * that keeps its libraries inside it, lib<name>.so for the package's last part (org.compile_xc.<name>).
     * A library is the app's only if it has the glue: a name that happens to be a system library's
     * (libandroid.so) is passed over. */
    char appLib[300] = "libxtapp.so";
    onCreate_fn glue = NULL;
    void *app = dlopen(appLib, RTLD_NOW);
    if (app) glue = (onCreate_fn)dlsym(app, "ANativeActivity_onCreate");
    if (!glue) {
        /* the name xcc's --emit-apk writes: <meta-data android:name="org.compile_xc.app_lib"
           android:value="<stem>"/> in <application> */
        jclass ac = (*env)->GetObjectClass(env, activity->clazz);
        jobject pm = (*env)->CallObjectMethod(env, activity->clazz,
            (*env)->GetMethodID(env, ac, "getPackageManager", "()Landroid/content/pm/PackageManager;"));
        jstring pk = (jstring)(*env)->CallObjectMethod(env, activity->clazz,
            (*env)->GetMethodID(env, ac, "getPackageName", "()Ljava/lang/String;"));
        jobject ai = pm && pk ? (*env)->CallObjectMethod(env, pm, (*env)->GetMethodID(env, (*env)->GetObjectClass(env, pm),
            "getApplicationInfo", "(Ljava/lang/String;I)Landroid/content/pm/ApplicationInfo;"), pk, (jint)128) : NULL; /* GET_META_DATA */
        (*env)->ExceptionClear(env);
        jobject md = ai ? (*env)->GetObjectField(env, ai, (*env)->GetFieldID(env, (*env)->GetObjectClass(env, ai),
            "metaData", "Landroid/os/Bundle;")) : NULL;
        jstring jn = md ? (jstring)(*env)->CallObjectMethod(env, md, (*env)->GetMethodID(env, (*env)->GetObjectClass(env, md),
            "getString", "(Ljava/lang/String;)Ljava/lang/String;"), (*env)->NewStringUTF(env, "org.compile_xc.app_lib")) : NULL;
        (*env)->ExceptionClear(env);
        const char *nm = jn ? (*env)->GetStringUTFChars(env, jn, NULL) : NULL;
        if (nm && nm[0]) {
            snprintf(appLib, sizeof appLib, "lib%s.so", nm);
            app = dlopen(appLib, RTLD_NOW);
            if (app) glue = (onCreate_fn)dlsym(app, "ANativeActivity_onCreate");
        }
        if (nm) (*env)->ReleaseStringUTFChars(env, jn, nm);
    }
    if (!glue) {
        jclass ac = (*env)->GetObjectClass(env, activity->clazz);
        jobject ai = (*env)->CallObjectMethod(env, activity->clazz,
            (*env)->GetMethodID(env, ac, "getApplicationInfo", "()Landroid/content/pm/ApplicationInfo;"));
        jstring jd = ai ? (jstring)(*env)->GetObjectField(env, ai, (*env)->GetFieldID(env,
            (*env)->GetObjectClass(env, ai), "nativeLibraryDir", "Ljava/lang/String;")) : NULL;
        const char *dir = jd ? (*env)->GetStringUTFChars(env, jd, NULL) : NULL;
        DIR *d = dir ? opendir(dir) : NULL;
        struct dirent *e;
        while (d && !glue && (e = readdir(d)) != NULL) {
            size_t n = strlen(e->d_name);
            if (n < 7 || strncmp(e->d_name, "lib", 3) != 0 || strcmp(e->d_name + n - 3, ".so") != 0 ||
                strcmp(e->d_name, "libUXAndroid.so") == 0)
                continue;
            snprintf(appLib, sizeof appLib, "%s/%s", dir, e->d_name);
            app = dlopen(appLib, RTLD_NOW);
            if (app) glue = (onCreate_fn)dlsym(app, "ANativeActivity_onCreate");
        }
        if (d) closedir(d);
        if (dir) (*env)->ReleaseStringUTFChars(env, jd, dir);
        (*env)->ExceptionClear(env);
    }
    if (!glue) {
        jclass ac = (*env)->GetObjectClass(env, activity->clazz);
        jstring pk = (jstring)(*env)->CallObjectMethod(env, activity->clazz,
            (*env)->GetMethodID(env, ac, "getPackageName", "()Ljava/lang/String;"));
        const char *pkg = pk ? (*env)->GetStringUTFChars(env, pk, NULL) : NULL;
        const char *stem = pkg ? strrchr(pkg, '.') : NULL;
        snprintf(appLib, sizeof appLib, "lib%s.so", stem ? stem + 1 : (pkg ? pkg : "xtapp"));
        if (pkg) (*env)->ReleaseStringUTFChars(env, pk, pkg);
        app = dlopen(appLib, RTLD_NOW);
        if (app) glue = (onCreate_fn)dlsym(app, "ANativeActivity_onCreate");
    }
    if (!glue) { LOG("FAIL: no app library with the glue (last tried %s: %s)", appLib, app ? "no onCreate" : dlerror()); return; }
    LOG("uxkit: shell up; delegating to the app lib's glue");
    glue(activity, saved, savedSize);     /* the glue spawns xt_main, pipes logcat */
    /* after the glue's callbacks are in: hear configuration changes (night mode) too */
    g_glueConfigChanged = activity->callbacks->onConfigurationChanged;
    activity->callbacks->onConfigurationChanged = onConfigChanged;
    g_glueResume = activity->callbacks->onResume;
    activity->callbacks->onResume = onResumed;
}

/* ── reusing a window's slot ───────────────────────────────────────────────────────────────────────
 * Everything kept per window handle, cleared when the window closes and again when its slot is handed
 * to a new window, so a reused handle starts as a fresh one: global references the shim made are
 * deleted, the rest zeroed.  (Defined last: some of these tables are declared further down the file
 * than the window calls.) */
static void and_reset_slot(JNIEnv *env, int handle) {
    if (handle <= 0 || handle >= UXA_MAXW) return;
    gContentUd[handle] = NULL;
    gWinW[handle] = gWinH[handle] = 0;
    gShieldX[handle] = gShieldY[handle] = gShieldNode[handle] = 0;
    gSheetStyle[handle] = 0;
    for (int n = 0; n < UXA_MAXN; n++) {
        if (gFieldKeys[handle][n]) { (*env)->DeleteGlobalRef(env, gFieldKeys[handle][n]); gFieldKeys[handle][n] = NULL; }
        gHtml[handle][n] = NULL; /* these two share gCtl's reference, deleted with it */
        gTv[handle][n] = NULL;
        gFieldBuf[handle][n] = NULL; /* the toolkit's buffer, not ours */
        gFieldCap[handle][n] = 0;
        gTblPeer[handle][n] = NULL;
        gLabelStyleSet[handle][n] = 0;
        gTipCtl[handle][n] = 0;
        gSensOn[handle][n] = 0;
        gSensType[handle][n] = 0;
    }
}

/* A node's view was taken out of its window for good (UXViewTree.unbind, through the driver's
 * structNodeGone): its native widget leaves the view hierarchy, its global references go, and every
 * table here that names the node forgets it, so nothing reaches the toolkit's view through its old
 * address -- a table and a scroll view are held raw here, and their callbacks find them by the node. */
void ux_and_node_gone(int handle, int n) {
    if (handle <= 0 || handle >= UXA_MAXW || n < 0 || n >= UXA_MAXN) return;
    JNIEnv *env = envNow();
    gTblPeer[handle][n] = NULL;
    gScroll[handle][n].sv = NULL;
    jobject c = gCtl[handle][n];
    if (c) {
        jclass vc = (*env)->FindClass(env, "android/view/View");
        jclass gc = (*env)->FindClass(env, "android/view/ViewGroup");
        (*env)->CallVoidMethod(env, c, (*env)->GetMethodID(env, vc, "clearFocus", "()V"));
        jobject parent = (*env)->CallObjectMethod(env, c, (*env)->GetMethodID(env, vc, "getParent", "()Landroid/view/ViewParent;"));
        if (parent && (*env)->IsInstanceOf(env, parent, gc))
            (*env)->CallVoidMethod(env, parent, (*env)->GetMethodID(env, gc, "removeView", "(Landroid/view/View;)V"), c);
        if (parent) (*env)->DeleteLocalRef(env, parent);
        (*env)->DeleteLocalRef(env, vc);
        (*env)->DeleteLocalRef(env, gc);
        (*env)->DeleteGlobalRef(env, c);
        gCtl[handle][n] = NULL;
    }
    if (gScroll[handle][n].draw) (*env)->DeleteGlobalRef(env, gScroll[handle][n].draw);
    gScroll[handle][n] = (UXAndScrollRec){0};
    gInDoc[handle][n] = 0;
    if (gSpinAdapter[handle][n]) { (*env)->DeleteGlobalRef(env, gSpinAdapter[handle][n]); gSpinAdapter[handle][n] = NULL; }
    if (gFieldKeys[handle][n]) { (*env)->DeleteGlobalRef(env, gFieldKeys[handle][n]); gFieldKeys[handle][n] = NULL; }
    gHtml[handle][n] = NULL; /* these two shared gCtl's reference, deleted with it */
    gTv[handle][n] = NULL;
    gFieldBuf[handle][n] = NULL; /* the toolkit's buffer, not ours */
    gFieldCap[handle][n] = 0;
    gLabelStyleSet[handle][n] = 0;
    gTipCtl[handle][n] = 0;
    gClipped[handle][n] = 0;
    gClipAway[handle][n] = 0;
    gSensOn[handle][n] = 0;
    gSensType[handle][n] = 0;
    gKbdKind[handle][n] = 0;
    gKbdType[handle][n] = 0;
    check(env, "node_gone");
}
