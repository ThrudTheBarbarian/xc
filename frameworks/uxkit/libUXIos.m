// libUXIos.m — the UIKit shim under UXIosDriver (sibling of libUXAppKit.m).
//
// The run-loop model is the settled B + A (spikes/ios-loop): UIKit owns the
// main thread's loop — xtc's main() enters ux_ios_shell_run() (which IS
// UIApplicationMain) and the registered entry runs from didFinishLaunching.
// Everything here happens on the main thread; nothing blocks.
//
// A UX "window" is a container UIView inside the one UIWindow (iOS is a
// single-window world; the z-order is subview order).  Each holds a
// UXDrawView, whose drawRect: is the paint seam — it binds a CGContext and
// calls the registered content callback, which walks the neutral tree and
// comes back through the ux_ios_* drawing ops.  Native controls (real
// UIButton/UILabel) overlay it, keyed [handle][node] exactly as the mac shim
// keys g_ctl, and a control's target-action fires the registered
// control-fire callback with (handle, node) — a notification, not a click.
//
// Headless proof rig: ux_ios_render() renders a window's whole hierarchy
// (draw view AND native controls) into a bitmap, synchronously;
// ux_ios_pixel() reads it back — the cacheDisplayInRect analogue.
#import <UIKit/UIKit.h>
#import <objc/message.h>
#include <dlfcn.h>
#include "ux_posix_fs.h" // listDir / delete / rename / copy for the drawn file panel

#define UXIOS_MAXW 64
/* The nodes of one window's tree a native control can be made for. */
#define UXIOS_MAXN 1024
/* A (window, node) pair that names a place in the tables: every entry point that takes one checks it first, so
 * a view past a window's places (a long received page makes tens of thousands) reaches no other window's. */
/* A control's tag: its window's handle above bit 20 and its node below.  8 bits for the node sent a press on
 * view 256 + n to view n. */
#define UXI_TAG(h, n) (((NSInteger)(h) << 20) | (NSInteger)(n))
#define UXI_TAG_H(t) ((int)((t) >> 20))
#define UXI_TAG_N(t) ((int)((t) & 0xFFFFF))
#define UX_NODE_OK(h, n) ((h) >= 0 && (h) < UXIOS_MAXW && (n) >= 0 && (n) < UXIOS_MAXN)

typedef void (*ux_entry_fn)(void);
typedef void (*ux_content_fn)(int handle, int wx, int wy, int ww, int wh, void* ud);
typedef void (*ux_fire_fn)(int handle, int node);

static ux_entry_fn gEntry;
static ux_fire_fn gFire;
static UIWindow* gWindow;         // the one real UIWindow
static UIView* gSafeRoot;         // pinned to the safe area — windows live HERE
static UIView* gWin[UXIOS_MAXW];  // handle -> container view
static UIView* gDraw[UXIOS_MAXW]; // handle -> its UXDrawView
@class UXShieldView;
static UXShieldView* gShield[UXIOS_MAXW]; // handle -> its input shield, if it has one
static ux_content_fn gContent[UXIOS_MAXW];
static void* gContentUd[UXIOS_MAXW];
static UIView* gCtl[UXIOS_MAXW][UXIOS_MAXN]; // [handle][node] -> native control
/* Native scroll containers (UXScrollView): a UIScrollView whose document view, the content's height,
 * paints the scroll view's document subtree and holds any native control inside the scroll view.
 * docX/docY are the document's place in the window's content (the toolkit's coordinates, unscrolled:
 * the UIScrollView owns the offset). */
@class UXScrollDocView;
typedef struct
    {
    __unsafe_unretained UXScrollDocView* doc;
    void* sv;
    int docX, docY;
    } UXIosScrollRec;
static UXIosScrollRec gScroll[UXIOS_MAXW][UXIOS_MAXN];
static unsigned short gInDoc[UXIOS_MAXW][UXIOS_MAXN]; /* a control moved into scroll node n's document: n + 1 */
static void (*gScrollContent)(void* sv, int docW, int docH);
static int gNextH = 1;     // where the search for a free handle starts (round-robin, see below)
static int gLive = 0;     // the §10 counter (windows)
static CGContextRef gCtx; // the CGContext of the draw in flight

// ── registration (called from xtc, before/at start) ─────────────────────────
void ux_ios_set_entry(void* fn)
    {
    gEntry = (ux_entry_fn)fn;
    }
// The frame clock (everyTurn).  iOS owns the loop, so the driver answers true and arms this
// repeating timer on the main run loop instead; fn runs on the UI thread, outside any draw.
static void (*g_ios_turn_fn)(void) = NULL;
static NSTimer* g_ios_turn_timer = nil;
void ux_ios_set_turn_hook(void* fn, int ms)
    {
    if (g_ios_turn_timer != nil)
        {
        [g_ios_turn_timer invalidate];
        g_ios_turn_timer = nil;
        }
    g_ios_turn_fn = (void (*)(void))fn;
    if (g_ios_turn_fn == NULL)
        {
        return;
        }
    double secs = ms > 0 ? (double)ms / 1000.0 : (1.0 / 60.0);
    g_ios_turn_timer = [NSTimer scheduledTimerWithTimeInterval:secs
                                                       repeats:YES
                                                         block:^(NSTimer* t) {
                                                           (void)t;
                                                           if (g_ios_turn_fn)
                                                               {
                                                               g_ios_turn_fn();
                                                               }
                                                         }];
    }
void ux_ios_set_control_fire(void* fn)
    {
    gFire = (ux_fire_fn)fn;
    }
void ux_ios_quit(int rc)
    {
    dispatch_async(dispatch_get_main_queue(), ^{
      exit(rc);
    });
    }

// ── the draw view ───────────────────────────────────────────────────────────
@interface UXDrawView : UIView
@property(nonatomic) int handle;
- (BOOL)uxKeyHID:(long)code characters:(NSString*)chars modifiers:(long)mods;
@end
/* Hardware keys on the drawn content (a view the toolkit draws holds the keyboard, UXViewDriver's
 * viewTookFocus): the toolkit's key code (UXEvent's: 0x4800 up, 0x0E08 Backspace, a character...) and
 * modifiers, to its key window.  1 if the key meant something to the toolkit. */
typedef int (*ux_key_fn)(int handle, int key, int mods);
static ux_key_fn gKey;
void ux_ios_set_key_hook(void* fn)
    {
    gKey = (ux_key_fn)fn;
    }
static int ios_ux_key(long hid, NSString* chars)
    {
    switch (hid)
        {
        case 0x52: return 0x4800; /* up */
        case 0x51: return 0x5000; /* down */
        case 0x50: return 0x4B00; /* left */
        case 0x4F: return 0x4D00; /* right */
        case 0x4A: return 0x4700; /* home */
        case 0x4D: return 0x4F00; /* end */
        case 0x4B: return 0x4900; /* page up */
        case 0x4E: return 0x5100; /* page down */
        case 0x43: return 0x4400; /* F10: Shift-F10 opens a context menu */
        case 0x65: return 0x5D00; /* the application (context-menu) key */
        case 0x2A: return 0x0E08; /* backspace */
        case 0x4C: return 0x537F; /* forward delete */
        case 0x29: return 0x011B; /* escape */
        case 0x28: case 0x58: return 0x0D; /* return, keypad enter */
        case 0x2B: return 0x09;   /* tab */
        default: break;
        }
    int c = chars.length > 0 ? (int)[chars characterAtIndex:0] : 0;
    return c > 0 && c < 0xF700 ? c : 0;
    }
// Touches on the drawn content -> UXKit's mouse events (UXTouch.xc): phase 0 down, 1 move, 2 up,
// 3 cancelled; x/y in the window's content coordinates.  Native controls on top take their own.
typedef void (*ux_touch_fn)(void*, int, int, int);
static ux_touch_fn gTouch;
void ux_ios_set_touch(void* fn)
    {
    gTouch = (ux_touch_fn)fn;
    }
/* The clipboard (UXPasteboard.general): UIPasteboard's general pasteboard, its plain text. */
static char* gClipText = NULL;
int ux_ios_clip_set(const char* s)
    {
    [UIPasteboard generalPasteboard].string = [NSString stringWithUTF8String:(s ? s : "")] ?: @"";
    return 1;
    }
const char* ux_ios_clip_text(void)
    {
    NSString* t = [UIPasteboard generalPasteboard].string;
    if (!t)
        return NULL;
    free(gClipText);
    gClipText = strdup([t UTF8String] ?: "");
    return gClipText;
    }
int ux_ios_clip_count(void)
    {
    return (int)[UIPasteboard generalPasteboard].changeCount;
    }

/* The clipboard's other kinds (UXPasteboard.types, dataForType, setData): 1 plain text, 2 HTML (UTF-8),
 * 4 a picture (PNG; any image UIPasteboard has is encoded as PNG).  A read is kept until the clipboard
 * changes. */
static NSData* g_clip_read = nil;
static int g_clip_read_kind = 0;
static NSInteger g_clip_read_count = -1;
int ux_ios_clip_kinds(void)
    {
    UIPasteboard* pb = [UIPasteboard generalPasteboard];
    int k = 0;
    if (pb.hasStrings)
        k |= 1;
    if ([pb containsPasteboardTypes:@[ @"public.html" ]])
        k |= 2;
    if (pb.hasImages)
        k |= 4;
    return k;
    }
int ux_ios_clip_read(int kind, unsigned char* out, int cap)
    {
    UIPasteboard* pb = [UIPasteboard generalPasteboard];
    NSInteger cc = pb.changeCount;
    if (g_clip_read_kind != kind || g_clip_read_count != cc)
        {
        NSData* d = nil;
        if (kind == 1)
            d = [pb.string dataUsingEncoding:NSUTF8StringEncoding];
        else if (kind == 2)
            {
            id v = [pb valueForPasteboardType:@"public.html"];
            d = [v isKindOfClass:[NSString class]] ? [(NSString*)v dataUsingEncoding:NSUTF8StringEncoding]
                : [v isKindOfClass:[NSData class]] ? (NSData*)v : [pb dataForPasteboardType:@"public.html"];
            }
        else if (kind == 4)
            {
            d = [pb dataForPasteboardType:@"public.png"];
            if (!d && pb.image)
                d = UIImagePNGRepresentation(pb.image);
            }
        g_clip_read = d;
        g_clip_read_kind = kind;
        g_clip_read_count = cc;
        }
    if (!g_clip_read)
        return -1;
    int n = (int)[g_clip_read length];
    if (out && cap > 0 && n > 0)
        memcpy(out, [g_clip_read bytes], (size_t)(n < cap ? n : cap));
    return n;
    }
/* A write of several kinds at once: one pasteboard item offering each. */
static NSMutableDictionary* g_clip_write = nil;
int ux_ios_clip_write_begin(void)
    {
    g_clip_write = [NSMutableDictionary new];
    return 1;
    }
void ux_ios_clip_write_add(int kind, const unsigned char* b, int n)
    {
    if (!g_clip_write || n < 0)
        return;
    NSData* d = [NSData dataWithBytes:b length:(NSUInteger)n];
    if (kind == 1)
        g_clip_write[@"public.utf8-plain-text"] = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] ?: @"";
    else if (kind == 2)
        g_clip_write[@"public.html"] = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] ?: @"";
    else if (kind == 4)
        g_clip_write[@"public.png"] = d;
    }
int ux_ios_clip_write_end(void)
    {
    if (!g_clip_write)
        return 0;
    [UIPasteboard generalPasteboard].items = @[ g_clip_write ];
    g_clip_write = nil;
    return 1;
    }
/* For tests, another app's copy: HTML with its text; a picture of w x h ARGB pixels as an image. */
void ux_ios_test_pasteboard_html(const char* html, const char* text)
    {
    [UIPasteboard generalPasteboard].items = @[ @{ @"public.html" : [NSString stringWithUTF8String:html],
                                                   @"public.utf8-plain-text" : [NSString stringWithUTF8String:text] } ];
    }
void ux_ios_test_pasteboard_picture(int w, int h, const unsigned int* argb)
    {
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef c = CGBitmapContextCreate(NULL, (size_t)w, (size_t)h, 8, (size_t)w * 4, cs,
                                           kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    memcpy(CGBitmapContextGetData(c), argb, (size_t)w * (size_t)h * 4);
    CGImageRef im = CGBitmapContextCreateImage(c);
    [UIPasteboard generalPasteboard].image = [UIImage imageWithCGImage:im];
    CGImageRelease(im);
    CGContextRelease(c);
    CGColorSpaceRelease(cs);
    }
int ux_ios_test_pasteboard_length(const char* uti)
    {
    UIPasteboard* pb = [UIPasteboard generalPasteboard];
    NSString* t = [NSString stringWithUTF8String:uti];
    id v = [pb valueForPasteboardType:t];
    if ([v isKindOfClass:[NSString class]])
        return (int)[(NSString*)v lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
    NSData* d = [v isKindOfClass:[NSData class]] ? (NSData*)v : [pb dataForPasteboardType:t];
    return d ? (int)[d length] : -1;
    }
/* A clipboard of the app's own (UXPasteboard.setGeneral with a private board): while it is on, the native
 * fields and text views cut, copy and paste through gPrivText -- their edit menu's actions and a hardware
 * keyboard's Command keys -- and UIPasteboard's general pasteboard is left alone.  A cut and a paste go in
 * as the user's typing does (the delegate asked, the change reported); a password is never copied. */
static int gPrivOn = 0;
static NSString* gPrivText = nil;
static int gPrivCount = 0;
static char* gPrivC = NULL;
static void ios_priv_keep(NSString* t)
    {
    gPrivText = t;
    gPrivCount++;
    }
/* 1 when it was taken (the private clipboard is on), 0 for UIKit's own */
static int ios_priv_copy(UIResponder<UITextInput>* t, BOOL editable, BOOL secure, int cut)
    {
    if (!gPrivOn)
        return 0;
    UITextRange* r = t.selectedTextRange;
    if (!r || r.isEmpty || secure)
        return 1;
    ios_priv_keep([t textInRange:r] ?: @"");
    if (cut && editable)
        [t insertText:@""]; /* just the selection, as typing over it does: no smart delete of a space beside it */
    return 1;
    }
static int ios_priv_paste(UIResponder<UITextInput>* t, BOOL editable)
    {
    if (!gPrivOn)
        return 0;
    if (gPrivText && editable)
        [t insertText:gPrivText];
    return 1;
    }
/* Paste is there while the private clipboard holds text */
static int ios_priv_can(SEL a, int* ok)
    {
    if (!gPrivOn || !(a == @selector(paste:)))
        return 0;
    *ok = gPrivText != nil;
    return 1;
    }
int ux_ios_clip_private(int on)
    {
    gPrivOn = on ? 1 : 0;
    gPrivText = nil;
    gPrivCount++;
    return 1;
    }
void ux_ios_clip_private_set(const char* s)
    {
    ios_priv_keep([NSString stringWithUTF8String:(s ? s : "")] ?: @"");
    }
const char* ux_ios_clip_private_text(void)
    {
    if (!gPrivText)
        return NULL;
    free(gPrivC);
    gPrivC = strdup([gPrivText UTF8String] ?: "");
    return gPrivC;
    }
int ux_ios_clip_private_count(void)
    {
    return gPrivCount;
    }
/* The appearance (UXApplication.isDarkAppearance): the window's trait collection; a drawing view hears
 * when it changes (traitCollectionDidChange:) and tells the neutral layer. */
static void (*g_appearance_fn)(void) = NULL;
void ux_ios_appearance_watch(void* fn)
    {
    g_appearance_fn = (void (*)(void))fn;
    }
/* The on-screen keyboard.  It lies over the window's foot: the neutral layer is told how much it covers
 * (uxKeyboardChanged, for UXWindow.keyboardHeight and a keyboard bar), and the scroll view that holds the field
 * being typed in (the outermost one: a page) gets that much room at its foot, the bar's height added, so what is
 * under the keyboard can be scrolled to; the field, or a text view's caret line, is brought to where it shows.
 * Gone with the keyboard. */
static void (*g_kb_fn)(int) = NULL;
static CGRect gKbFrame;                 /* on the screen; empty: no keyboard */
static int gKbBar;                      /* the keyboard bar's height (ux_ios_set_keyboard_bar_height) */
static __weak UIScrollView* gKbPage;    /* the one that was given room */
static UIView* uxFirstResponder(UIView* v)
    {
    if (v.isFirstResponder)
        return v;
    for (UIView* s in v.subviews)
        {
        UIView* f = uxFirstResponder(s);
        if (f)
            return f;
        }
    return nil;
    }
/* How much of view v the keyboard covers from its foot, in v's points. */
static CGFloat uxKbCovers(UIView* v)
    {
    if (!v || !gWindow || CGRectIsEmpty(gKbFrame))
        return 0;
    CGRect kb = [v convertRect:[gWindow convertRect:gKbFrame fromWindow:nil] fromView:gWindow];
    CGFloat under = CGRectGetMaxY(v.bounds) - CGRectGetMinY(kb);
    return under > 0 ? under : 0;
    }
static void uxKeyboardRoom(void)
    {
    UIView* f = gWindow && !CGRectIsEmpty(gKbFrame) ? uxFirstResponder(gWindow) : nil;
    /* the toolkit's window the keyboard is over: the field's, else the safe-area container's */
    UIView* win = nil;
    for (UIView* v = f; v && !win; v = v.superview)
        for (int h = 1; h < UXIOS_MAXW && !win; h++)
            if (gWin[h] == v)
                win = v;
    if (g_kb_fn)
        g_kb_fn((int)lround(uxKbCovers(win ? win : gSafeRoot)));
    UIScrollView* page = nil;
    for (UIView* v = f.superview; v; v = v.superview)
        if ([v isMemberOfClass:UIScrollView.class])
            page = (UIScrollView*)v; /* the outermost: a page (a UITextView is a scroll view too, of its own text) */
    UIScrollView* was = gKbPage;
    if (was && was != page)
        was.contentInset = was.verticalScrollIndicatorInsets = UIEdgeInsetsZero;
    gKbPage = page;
    if (!page)
        return;
    CGFloat under = uxKbCovers(page);
    UIEdgeInsets room = UIEdgeInsetsMake(0, 0, under > 0 ? under + gKbBar : 0, 0);
    page.contentInset = page.verticalScrollIndicatorInsets = room;
    if (under <= 0)
        return;
    CGRect at = f.bounds;
    if ([f isKindOfClass:UITextView.class] && ((UITextView*)f).selectedTextRange)
        at = [(UITextView*)f caretRectForPosition:((UITextView*)f).selectedTextRange.end];
    if (CGRectIsNull(at) || CGRectIsInfinite(at))
        return;
    [page scrollRectToVisible:CGRectInset([page convertRect:at fromView:f], 0, -12) animated:NO];
    }
void ux_ios_keyboard_watch(void* fn)
    {
    static int on;
    g_kb_fn = (void (*)(int))fn;
    if (on)
        return;
    on = 1;
    NSNotificationCenter* c = NSNotificationCenter.defaultCenter;
    [c addObserverForName:UIKeyboardWillChangeFrameNotification object:nil queue:nil usingBlock:^(NSNotification* n) {
        gKbFrame = [n.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
        uxKeyboardRoom();
    }];
    [c addObserverForName:UIKeyboardWillHideNotification object:nil queue:nil usingBlock:^(NSNotification* n) {
        gKbFrame = CGRectZero;
        uxKeyboardRoom();
    }];
    for (NSString* began in @[ UITextFieldTextDidBeginEditingNotification, UITextViewTextDidBeginEditingNotification ])
        [c addObserverForName:began object:nil queue:nil usingBlock:^(NSNotification* n) { uxKeyboardRoom(); }];
    }
void ux_ios_set_keyboard_bar_height(int h)
    {
    gKbBar = h > 0 ? h : 0;
    uxKeyboardRoom();
    }
/* For tests: the keyboard said to be `high` points tall over the screen's foot (0: gone).  out, in the
 * coordinates of the toolkit window the field is in: the field that has the keyboard, its top and its end,
 * the keyboard's top; then the bottom room its page was given and the keyboard bar's height.  1 when a field
 * has it and (with a keyboard) it is in a page. */
int ux_ios_test_keyboard(int high, int* out)
    {
    UIView* v = gWindow ? uxFirstResponder(gWindow) : nil;
    if (!v)
        return 0;
    UIView* win = gSafeRoot;
    for (UIView* u = v; u; u = u.superview)
        for (int h = 1; h < UXIOS_MAXW; h++)
            if (gWin[h] == u)
                win = u;
    CGRect s = gWindow.bounds;
    CGRect kb = CGRectMake(0, s.size.height - high, s.size.width, high);
    if (high > 0)
        [NSNotificationCenter.defaultCenter postNotificationName:UIKeyboardWillChangeFrameNotification object:nil
            userInfo:@{ UIKeyboardFrameEndUserInfoKey : [NSValue valueWithCGRect:[gWindow convertRect:kb toWindow:nil]] }];
    else
        [NSNotificationCenter.defaultCenter postNotificationName:UIKeyboardWillHideNotification object:nil];
    CGRect r = [win convertRect:v.bounds fromView:v];
    out[0] = (int)lround(CGRectGetMinY(r));
    out[1] = (int)lround(CGRectGetMaxY(r));
    out[2] = (int)lround(CGRectGetMinY([win convertRect:kb fromView:gWindow]));
    out[3] = gKbPage ? (int)lround(gKbPage.contentInset.bottom) : 0;
    out[4] = gKbBar;
    return high <= 0 || gKbPage != nil;
    }
/* Reduce Motion (UXAccessibility.prefersReducedMotion): UIAccessibility's setting and its change
 * notification, which tells the neutral layer. */
static void (*g_motion_fn)(void) = NULL;
static id g_motion_obs = nil;
void ux_ios_motion_watch(void* fn)
    {
    g_motion_fn = (void (*)(void))fn;
    if (!g_motion_obs)
        g_motion_obs = [[NSNotificationCenter defaultCenter] addObserverForName:UIAccessibilityReduceMotionStatusDidChangeNotification
                                                                         object:nil
                                                                          queue:nil /* on the posting thread: the main one */
                                                                     usingBlock:^(NSNotification* n) {
                                                                       if (g_motion_fn)
                                                                           g_motion_fn();
                                                                     }];
    }
int ux_ios_reduced_motion(void)
    {
    return UIAccessibilityIsReduceMotionEnabled() ? 1 : 0;
    }
/* For tests: UIKit's Reduce Motion notification, as Settings posts it (nothing changed). */
void ux_ios_test_post_motion_change(void)
    {
    [[NSNotificationCenter defaultCenter] postNotificationName:UIAccessibilityReduceMotionStatusDidChangeNotification object:nil];
    }
int ux_ios_appearance_is_dark(void)
    {
    UITraitCollection* t = gWindow ? gWindow.traitCollection : [UIScreen mainScreen].traitCollection;
    return t.userInterfaceStyle == UIUserInterfaceStyleDark ? 1 : 0;
    }
/* The app's own appearance (UXApplication.setAppearance): the window's style, as for a test. */
void ux_ios_set_app_appearance(int mode)
    {
    gWindow.overrideUserInterfaceStyle = mode == 2 ? UIUserInterfaceStyleDark : mode == 1 ? UIUserInterfaceStyleLight : UIUserInterfaceStyleUnspecified;
    }
/* For tests: a window's ground as it shows now (its colour resolved in its own appearance), as a luma
   0..255; -1 for no window. */
int ux_ios_test_window_ground(int handle)
    {
    if (handle <= 0 || handle >= UXIOS_MAXW || !gWin[handle]) return -1;
    UIView* v = gWin[handle];
    UIColor* c = [v.backgroundColor resolvedColorWithTraitCollection:v.traitCollection];
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if (![c getRed:&r green:&g blue:&b alpha:&a]) return -1;
    return (int)((0.299 * r + 0.587 * g + 0.114 * b) * 255.0 + 0.5);
    }
/* For tests: the window's own style (0: the system's, 1: light, 2: dark); the system's is left alone. */
void ux_ios_test_set_appearance(int mode)
    {
    gWindow.overrideUserInterfaceStyle = mode == 2 ? UIUserInterfaceStyleDark : mode == 1 ? UIUserInterfaceStyleLight : UIUserInterfaceStyleUnspecified;
    }
@implementation UXDrawView
- (BOOL)canBecomeFirstResponder
    {
    return YES; /* the keyboard while a view the toolkit draws holds it */
    }
- (BOOL)uxKeyHID:(long)code characters:(NSString*)chars modifiers:(long)mods
    {
    int k = ios_ux_key(code, chars);
    if (!k || !gKey)
        return NO;
    int m = 0;
    if (@available(iOS 13.4, *))
        {
        if (mods & UIKeyModifierShift) m |= 0x03;
        if (mods & UIKeyModifierControl) m |= 0x04;
        if (mods & UIKeyModifierAlternate) m |= 0x08;
        if (mods & UIKeyModifierCommand) m |= 0x10;
        }
    return gKey(self.handle, k, m) != 0;
    }
- (void)pressesBegan:(NSSet<UIPress*>*)presses withEvent:(UIPressesEvent*)event
    {
    BOOL took = NO;
    if (@available(iOS 13.4, *))
        {
        for (UIPress* p in presses)
            if (p.key && [self uxKeyHID:(long)p.key.keyCode characters:p.key.characters modifiers:(long)p.key.modifierFlags])
                took = YES;
        }
    if (!took)
        [super pressesBegan:presses withEvent:event];
    }
- (void)traitCollectionDidChange:(UITraitCollection*)previous
    {
    [super traitCollectionDidChange:previous];
    if (g_appearance_fn && [self.traitCollection hasDifferentColorAppearanceComparedToTraitCollection:previous])
        g_appearance_fn();
    }
- (void)touchPhase:(int)phase touches:(NSSet<UITouch*>*)touches
    {
    UITouch* t = touches.anyObject;
    if (!t || !gTouch || !gContentUd[self.handle])
        return;
    CGPoint p = [t locationInView:self];
    gTouch(gContentUd[self.handle], phase, (int)p.x, (int)p.y);
    }
- (void)touchesBegan:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)e
    {
    [self touchPhase:0 touches:touches];
    }
- (void)touchesMoved:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)e
    {
    [self touchPhase:1 touches:touches];
    }
- (void)touchesEnded:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)e
    {
    [self touchPhase:2 touches:touches];
    }
- (void)touchesCancelled:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)e
    {
    [self touchPhase:3 touches:touches];
    }
- (void)drawRect:(CGRect)dirty
    {
    if (!gContent[self.handle])
        return;
    gCtx = UIGraphicsGetCurrentContext();
    CGRect b = self.bounds;
    gContent[self.handle](self.handle, 0, 0, (int)b.size.width, (int)b.size.height,
                          gContentUd[self.handle]);
    gCtx = NULL;
    }
@end

// ── target-action: a native control fired ───────────────────────────────────
@interface UXCtlTarget : NSObject
@end
static UXCtlTarget* gTarget;
@implementation UXCtlTarget
- (void)fired:(UIButton*)b
    {
    if (gFire)
        gFire(UXI_TAG_H(b.tag), UXI_TAG_N(b.tag)); // tag packs (handle, node)
    }
@end

// ── boot / windows ──────────────────────────────────────────────────────────
/* a real filled disc (the app-drawn radio's ring and dot) */
void ux_ios_circle(int cx, int cy, int r, int cr, int cg, int cb)
    {
    if (!gCtx)
        return;
    CGContextSetRGBFillColor(gCtx, cr / 255.0, cg / 255.0, cb / 255.0, 1.0);
    CGContextFillEllipseInRect(gCtx, CGRectMake(cx - r, cy - r, 2 * r, 2 * r));
    }

/* subtree clipping for the draw walk (the scroll viewport) */
void ux_ios_clip(int x, int y, int w, int h)
    {
    if (!gCtx)
        return;
    CGContextSaveGState(gCtx);
    CGContextClipToRect(gCtx, CGRectMake(x, y, w, h));
    }
void ux_ios_clip_round(int x, int y, int w, int h, int r)
    {
    if (!gCtx)
        return;
    CGContextSaveGState(gCtx);
    if (w <= 0 || h <= 0)
        {
        CGContextClipToRect(gCtx, CGRectZero);
        return;
        }
    CGFloat rr = r * 2 > w ? w / 2.0 : r * 2 > h ? h / 2.0 : r;
    if (rr <= 0)
        {
        CGContextClipToRect(gCtx, CGRectMake(x, y, w, h));
        return;
        }
    CGPathRef path = CGPathCreateWithRoundedRect(CGRectMake(x, y, w, h), rr, rr, NULL);
    CGContextAddPath(gCtx, path);
    CGContextClip(gCtx);
    CGPathRelease(path);
    }
void ux_ios_clip_end(void)
    {
    if (gCtx)
        CGContextRestoreGState(gCtx);
    }

int ux_ios_boot(int* w, int* h)
    {
    // Post-shell (the usual case: boot runs from the posted entry), the
    // USABLE screen is the safe-area container; pre-shell callers get the
    // raw screen and windows still land safely — the container clamps them.
    if (gSafeRoot && gSafeRoot.bounds.size.width > 0)
        {
        *w = (int)gSafeRoot.bounds.size.width;
        *h = (int)gSafeRoot.bounds.size.height;
        return 1;
        }
    CGRect s = UIScreen.mainScreen.bounds;
    *w = (int)s.size.width;
    *h = (int)s.size.height;
    return 1;
    }
int ux_ios_form_factor(void)
    {
    // 2 = tablet, 3 = phone — the UX_FORM_* registry's words, decided by idiom.
    return UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPad ? 2 : 3;
    }
int ux_ios_orientation(void)
    {
    CGSize s = UIScreen.mainScreen.bounds.size;
    return s.width > s.height ? 2 /* UX_ORIENT_LANDSCAPE */ : 1 /* UX_ORIENT_PORTRAIT */;
    }
static void uxIosResetSlot(int handle);
// A free handle: a closed window's slot is reused, so a long run (every sheet, popover and compose
// window takes one) never runs out.  The search goes round from just after the last handle given,
// so a slot freed a moment ago is the last to be reused: a late callback for a closed window then
// finds its slot empty rather than another window in it.  0 only when every slot is open at once.
static int uxIosFreeHandle(void)
    {
    for (int i = 0; i < UXIOS_MAXW - 1; i++)
        {
        int h = 1 + (gNextH - 1 + i) % (UXIOS_MAXW - 1);
        if (!gWin[h])
            {
            gNextH = h % (UXIOS_MAXW - 1) + 1;
            return h;
            }
        }
    return 0;
    }
/* A view's hit test that passes over a native control where its clip (ux_ios_set_control_clip, a mask
 * named "uxclip") cuts the point away: the press goes to what is under it (the drawn content, or another
 * control), as if the control ended at its clip.  A mask does not change UIKit's own hit testing. */
static UIView* uxClipHit(UIView* me, CGPoint p, UIEvent* e)
    {
    if (me.hidden || !me.userInteractionEnabled || me.alpha < 0.01 || ![me pointInside:p withEvent:e])
        return nil;
    for (UIView* sv in me.subviews.reverseObjectEnumerator)
        {
        CGPoint q = [me convertPoint:p toView:sv];
        CALayer* m = sv.layer.mask;
        if (m && [m.name isEqualToString:@"uxclip"] && !CGRectContainsPoint(m.frame, q))
            continue;
        UIView* h = [sv hitTest:q withEvent:e];
        if (h)
            return h;
        }
    return me;
    }
/* A window's content: its controls and the drawn view, hit-tested through their clips. */
@interface UXWinView : UIView
@end
@implementation UXWinView
- (UIView*)hitTest:(CGPoint)p withEvent:(UIEvent*)e
    {
    return uxClipHit(self, p, e);
    }
@end
int ux_ios_window_create(int x, int y, int w, int h)
    {
    int hh = uxIosFreeHandle();
    if (hh == 0)
        {
        NSLog(@"UXKit: no free window handle: %d windows are open at once", UXIOS_MAXW - 1);
        return 0;
        }
    uxIosResetSlot(hh); // nothing of a previous window in this slot reaches the new one
    UIView* v = [[UXWinView alloc] initWithFrame:CGRectMake(x, y, w, h)];
    v.backgroundColor = UIColor.systemBackgroundColor; /* the system's ground: dark in dark mode, and it follows a change */
    UXDrawView* d = [[UXDrawView alloc] initWithFrame:v.bounds];
    d.handle = hh;
    d.opaque = NO;
    d.contentMode = UIViewContentModeRedraw;
    [v addSubview:d];
    gWin[hh] = v;
    gDraw[hh] = d;
    gLive++;
    return hh;
    }
void ux_ios_window_set_content(int handle, void* fn, void* ud)
    {
    gContent[handle] = (ux_content_fn)fn;
    gContentUd[handle] = ud;
    }
/* A sheet (UXWindow.openSheet): the window's view in a view controller presented as a page sheet,
 * half height first (style 1, a medium detent the user pulls up to large) or full; the toolkit hears
 * its size as the sheet settles, and the user swiping it away closes the window. */
typedef void (*sheet_fn)(int handle, int what); /* what: 0 resized, 1 dismissed by the user */
static sheet_fn gSheetFn;
static int gSheetStyle[UXIOS_MAXW]; /* 0 not a sheet, else style + 1 */
static UIViewController* gSheetVC[UXIOS_MAXW];
void ux_ios_set_sheet_hook(void* fn)
    {
    gSheetFn = (sheet_fn)fn;
    }
void ux_ios_window_make_sheet(int handle, int parent, int style)
    {
    (void)parent;
    if (handle > 0 && handle < UXIOS_MAXW)
        gSheetStyle[handle] = style + 1;
    }
@interface UXSheetController : UIViewController <UIAdaptivePresentationControllerDelegate>
@property(nonatomic) int handle;
@end
@implementation UXSheetController
- (void)viewDidLayoutSubviews
    {
    [super viewDidLayoutSubviews];
    UIView* v = gWin[self.handle];
    if (!v)
        return;
    CGRect b = self.view.bounds;
    if (!CGRectEqualToRect(v.frame, b))
        {
        v.frame = b;
        gDraw[self.handle].frame = v.bounds;
        if (gSheetFn)
            gSheetFn(self.handle, 0);
        }
    }
- (void)presentationControllerDidDismiss:(UIPresentationController*)pc
    {
    gSheetVC[self.handle] = nil;
    if (gSheetFn)
        gSheetFn(self.handle, 1);
    }
@end
/* Tests: a sheet as "style detent" (style 1 full / 2 half; detent the current one, "medium" or
 * "large"), or "" when it is not presented. */
int ux_ios_test_sheet(int handle, char* out, int cap)
    {
    if (cap > 0)
        out[0] = 0;
    if (handle <= 0 || handle >= UXIOS_MAXW || !gSheetVC[handle] || !gSheetVC[handle].presentingViewController)
        return 0;
    /* (iOS 15 API, the deployment target: no availability check, which would need compiler-rt) */
    UISheetPresentationController* sp = gSheetVC[handle].sheetPresentationController;
    NSString* id = sp.selectedDetentIdentifier ?: sp.detents.firstObject.identifier;
    NSString* det = [id isEqualToString:UISheetPresentationControllerDetentIdentifierMedium] ? @"medium" : @"large";
    snprintf(out, (size_t)cap, "%d %s %d", gSheetStyle[handle], det.UTF8String, (int)gWin[handle].bounds.size.height);
    return 1;
    }
/* Tests: let the phone finish what it has begun, then how many pages are presented over the app, and in
 * *top the window in the topmost one (0: not a sheet of ours, or a closed one). */
int ux_ios_test_sheets(int* top)
    {
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.8]];
    int n = 0;
    *top = 0;
    for (UIViewController* c = gWindow.rootViewController.presentedViewController; c; c = c.presentedViewController)
        {
        n++;
        int h = [c isKindOfClass:UXSheetController.class] ? ((UXSheetController*)c).handle : 0;
        *top = h > 0 && h < UXIOS_MAXW && gSheetVC[h] == c ? h : 0;
        }
    return n;
    }
/* Tests: the user swiping the sheet away, as UIKit reports it after the gesture. */
void ux_ios_test_sheet_swipe(int handle)
    {
    UXSheetController* vc = (UXSheetController*)gSheetVC[handle];
    if (!vc)
        return;
    [vc dismissViewControllerAnimated:NO completion:nil];
    [vc presentationControllerDidDismiss:vc.presentationController];
    }
/* Present over the topmost controller; while one is still going away (a sheet closed in the same
 * turn as another opens), present once it has gone. */
static void sheetPresent(UXSheetController* vc, int tries)
    {
    if (gSheetVC[vc.handle] != vc)
        return; /* closed before it could show */
    UIViewController* top = gWindow.rootViewController;
    while (top.presentedViewController && !top.presentedViewController.isBeingDismissed)
        top = top.presentedViewController;
    if (top.presentedViewController && tries < 40)
        {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            sheetPresent(vc, tries + 1);
        });
        return;
        }
    [top presentViewController:vc animated:NO completion:nil];
    }
/* A window opened over a presented controller: its host, a view of the UIWindow's own above the
 * presentation, which passes on every touch that misses the window in it. */
@interface UXOverHost : UIView
@end
@implementation UXOverHost
- (UIView*)hitTest:(CGPoint)p withEvent:(UIEvent*)e
    {
    UIView* hit = [super hitTest:p withEvent:e];
    return hit == self ? nil : hit;
    }
@end
static UXOverHost* gOver[UXIOS_MAXW];
static int uxIosPresenting(void)
    {
    UIViewController* p = gWindow.rootViewController.presentedViewController;
    return p && !p.isBeingDismissed;
    }
static int uxIosOverLive(void)
    {
    for (int i = 1; i < UXIOS_MAXW; i++)
        if (gOver[i])
            return 1;
    return 0;
    }
/* Put a window's host above what it opened over: the topmost presentation's container (overTop) and
 * every other window's host.  UIKit adds a presentation's container to the UIWindow when the presentation
 * commits, which can be after the window opened (a sheet presented in the same turn), so the host is
 * placed again until the container is there. */
static void uxIosPlaceOver(int handle, int tries, int overTop)
    {
    UXOverHost* host = gOver[handle];
    if (!host || host.superview != gWindow)
        return;
    UIView* below = nil;
    NSUInteger at = 0;
    UIViewController* top = gWindow.rootViewController;
    while (top.presentedViewController && !top.presentedViewController.isBeingDismissed)
        top = top.presentedViewController;
    UIView* box = !overTop || top == gWindow.rootViewController ? nil : top.presentationController.containerView;
    for (UIView* c = box; c; c = c.superview)
        if (c.superview == gWindow)
            {
            below = c;
            at = [gWindow.subviews indexOfObject:c];
            break;
            }
    for (int i = 1; i < UXIOS_MAXW; i++)
        if (i != handle && gOver[i] && gOver[i].superview == gWindow)
            {
            NSUInteger k = [gWindow.subviews indexOfObject:gOver[i]];
            if (!below || k > at)
                {
                below = gOver[i];
                at = k;
                }
            }
    if (below && [gWindow.subviews indexOfObject:host] < at)
        [gWindow insertSubview:host aboveSubview:below];
    if (overTop && top != gWindow.rootViewController && (!box || !box.window) && tries < 50)
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            uxIosPlaceOver(handle, tries + 1, 1);
        });
    }
/* A sheet goes.  UIKit's dismiss asked of a controller that has presented another takes the one on top
 * away and leaves this one, empty: so the controller under it is asked, which takes this one and all
 * above it, and what lay above and is still open is presented again.  The windows that stood over all
 * of it stay over it.  A popover is not shown again (its anchor went with the page). */
static void sheetGone(UIViewController* vc, int tries)
    {
    UIViewController* under = vc.presentingViewController;
    if (!under || (vc.isBeingDismissed && !vc.presentedViewController))
        return; /* never shown, or going already with nothing on it */
    if (vc.isBeingPresented && tries < 40)
        {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            sheetGone(vc, tries + 1);
        });
        return;
        }
    if (!vc.presentedViewController)
        {
        [vc dismissViewControllerAnimated:NO completion:nil]; /* nothing on it: as before */
        return;
        }
    NSMutableArray<UIViewController*>* over = [NSMutableArray new];
    for (UIViewController* o = vc.presentedViewController; o; o = o.presentedViewController)
        [over addObject:o];
    /* the windows that stood over all of them stay over them */
    int high[UXIOS_MAXW] = {0};
    UIView* box = ((UIViewController*)over.lastObject).presentationController.containerView;
    while (box && box.superview != gWindow)
        box = box.superview;
    for (int i = 1; box && i < UXIOS_MAXW; i++)
        high[i] = gOver[i] && gOver[i].superview == gWindow
                  && [gWindow.subviews indexOfObject:gOver[i]] > [gWindow.subviews indexOfObject:box];
    NSData* above = [NSData dataWithBytes:high length:sizeof high];
    [under dismissViewControllerAnimated:NO
                              completion:^{
                                  for (UIViewController* o in over)
                                      {
                                      if ([o isKindOfClass:UXSheetController.class])
                                          sheetPresent((UXSheetController*)o, 0); /* if still open */
                                      else if (!o.popoverPresentationController)
                                          {
                                          UIViewController* top = under;
                                          while (top.presentedViewController && !top.presentedViewController.isBeingDismissed)
                                              top = top.presentedViewController;
                                          [top presentViewController:o animated:NO completion:nil];
                                          }
                                      }
                                  for (int i = 1; i < UXIOS_MAXW; i++)
                                      if (((const int*)above.bytes)[i] && gOver[i])
                                          uxIosPlaceOver(i, 0, 1);
                              }];
    }
void ux_ios_window_open(int handle, int x, int y, int w, int h)
    {
    UIView* v = gWin[handle];
    if (!v)
        return;
    if (gSheetStyle[handle])
        {
        UXSheetController* vc = [UXSheetController new];
        vc.handle = handle;
        vc.view.backgroundColor = UIColor.systemBackgroundColor;
        v.frame = vc.view.bounds;
        gDraw[handle].frame = v.bounds;
        [vc.view addSubview:v];
        vc.modalPresentationStyle = UIModalPresentationPageSheet;
        UISheetPresentationController* sp = vc.sheetPresentationController;
        if (gSheetStyle[handle] == 2)
            sp.detents = @[ UISheetPresentationControllerDetent.mediumDetent, UISheetPresentationControllerDetent.largeDetent ];
        else
            sp.detents = @[ UISheetPresentationControllerDetent.largeDetent ];
        sp.prefersGrabberVisible = gSheetStyle[handle] == 2;
        vc.presentationController.delegate = vc;
        gSheetVC[handle] = vc;
        sheetPresent(vc, 0);
        return;
        }
    v.frame = CGRectMake(x, y, w, h);
    gDraw[handle].frame = v.bounds;
    // safe-area coordinates: (0,0) is below the notch, above the home bar
    if (gWindow && (uxIosPresenting() || uxIosOverLive()))
        {
        /* A sheet (or an alert, a popover) is up, or a window already went over one: the root's
         * views lie under it, hidden and dimmed (UIKit greys every tinted control there), so this
         * window goes over it, in a host of its own pinned to the safe area like the root's. */
        UXOverHost* host = [UXOverHost new];
        host.translatesAutoresizingMaskIntoConstraints = NO;
        [gWindow addSubview:host];
        UILayoutGuide* safe = gWindow.safeAreaLayoutGuide;
        [NSLayoutConstraint activateConstraints:@[
            [host.topAnchor constraintEqualToAnchor:safe.topAnchor],
            [host.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
            [host.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
            [host.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor],
        ]];
        [host addSubview:v];
        [gWindow layoutIfNeeded];
        gOver[handle] = host;
        uxIosPlaceOver(handle, 0, 1);
        return;
        }
    [(gSafeRoot ?: gWindow.rootViewController.view) addSubview:v];
    }
void ux_ios_window_front(int handle)
    {
    UIView* v = gWin[handle];
    if (!v)
        return;
    [v.superview bringSubviewToFront:v];
    if (gOver[handle])
        uxIosPlaceOver(handle, 0, 0); // in front of the other windows, still under a sheet presented since
    }
/* UXWindow.setPrivate.  The system takes its picture of the app for recent apps after the app leaves the
 * front, so while any window asks, every window the app has (a system sheet's too) gets a cover from
 * willResignActive until didBecomeActive.  A screenshot or a recording can't be refused on iOS. */
static unsigned char gPrivate[UXIOS_MAXW];
static NSMutableArray* gPrivateCovers;
static id gPrivateLeave, gPrivateBack;
static int iosAnyPrivate(void)
    {
    for (int h = 0; h < UXIOS_MAXW; h++)
        if (gPrivate[h])
            return 1;
    return 0;
    }
static void iosPrivateCover(int on)
    {
    if (!on)
        {
        for (UIView* c in gPrivateCovers)
            [c removeFromSuperview];
        gPrivateCovers = nil;
        return;
        }
    if (gPrivateCovers || !iosAnyPrivate())
        return;
    gPrivateCovers = [NSMutableArray new];
    NSMutableArray* wins = [NSMutableArray new];
    for (UIScene* sc in [UIApplication sharedApplication].connectedScenes)
        if ([sc isKindOfClass:[UIWindowScene class]])
            [wins addObjectsFromArray:((UIWindowScene*)sc).windows];
    for (UIWindow* w in wins)
        {
        UIView* c = [[UIView alloc] initWithFrame:w.bounds];
        c.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        c.backgroundColor = [UIColor systemBackgroundColor];
        [w addSubview:c]; // last: above what is presented in it
        [gPrivateCovers addObject:c];
        }
    }
int ux_ios_window_set_private(int handle, int on)
    {
    if (handle <= 0 || handle >= UXIOS_MAXW || !gWin[handle])
        return 0;
    gPrivate[handle] = on ? 1 : 0;
    if (!gPrivateLeave)
        {
        NSNotificationCenter* nc = [NSNotificationCenter defaultCenter];
        gPrivateLeave = [nc addObserverForName:UIApplicationWillResignActiveNotification object:nil queue:nil
                                        usingBlock:^(NSNotification* n) { iosPrivateCover(1); }];
        gPrivateBack = [nc addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:nil
                                       usingBlock:^(NSNotification* n) { iosPrivateCover(0); }];
        }
    return 1;
    }
/* For tests: leaving 1 does what willResignActive does and answers how many covers there are; 0 what
 * didBecomeActive does. */
int ux_ios_test_private_cover(int leaving)
    {
    iosPrivateCover(leaving);
    return (int)gPrivateCovers.count;
    }
static void navWindowClosed(int handle);
void ux_ios_window_close(int handle)
    {
    UIView* v = gWin[handle];
    if (!v)
        return;
    gPrivate[handle] = 0;
    navWindowClosed(handle);
    UIViewController* sheet = gSheetVC[handle];
    gSheetVC[handle] = nil; /* first: sheetPresent then knows it is closed, and does not show it again */
    if (sheet)
        sheetGone(sheet, 0);
    gSheetStyle[handle] = 0;
    [v removeFromSuperview];
    [gOver[handle] removeFromSuperview];
    gOver[handle] = nil;
    for (int n = 0; n < UXIOS_MAXN; n++)
        {
        gCtl[handle][n] = nil;
        gScroll[handle][n] = (UXIosScrollRec){0};
        gInDoc[handle][n] = 0;
        }
    gWin[handle] = nil;
    gDraw[handle] = nil;
    gShield[handle] = nil;
    gContent[handle] = NULL;
    uxIosResetSlot(handle); // the rest of the slot's state, so the handle can be reused
    gLive--;
    }
// ── the input shield ────────────────────────────────────────────────────────
// A clear UIView above every control, so UIKit's hit test finds it first and a touch on a design
// surface reaches the toolkit (in the window's content coordinates, as the draw view's do) rather
// than operating the control under it.  What shows through is the real controls.
@interface UXShieldView : UIView
@property(nonatomic) int handle;
@end
static void shieldTouch(int handle, int phase, CGPoint inWindow)
    {
    if (!gTouch || !gContentUd[handle] || !gDraw[handle])
        return;
    CGPoint p = [gDraw[handle] convertPoint:inWindow fromView:gWin[handle]];
    gTouch(gContentUd[handle], phase, (int)p.x, (int)p.y);
    }
@implementation UXShieldView
- (void)phase:(int)ph touches:(NSSet<UITouch*>*)touches
    {
    UITouch* t = touches.anyObject;
    if (t)
        shieldTouch(self.handle, ph, [t locationInView:gWin[self.handle]]);
    }
- (void)touchesBegan:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)e { [self phase:0 touches:touches]; }
- (void)touchesMoved:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)e { [self phase:1 touches:touches]; }
- (void)touchesEnded:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)e { [self phase:2 touches:touches]; }
- (void)touchesCancelled:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)e { [self phase:3 touches:touches]; }
@end
void ux_ios_make_shield(int handle, int x, int y, int w, int h, int hidden)
    {
    if (!gWin[handle])
        return;
    if (!gShield[handle])
        {
        UXShieldView* s = [[UXShieldView alloc] initWithFrame:CGRectMake(x, y, w, h)];
        s.handle = handle;
        s.backgroundColor = UIColor.clearColor;
        s.opaque = NO;
        s.multipleTouchEnabled = NO;
        gShield[handle] = s;
        [gWin[handle] addSubview:s];
        }
    else
        gShield[handle].frame = CGRectMake(x, y, w, h);
    // hidden, it must stop shielding: an editor that puts its canvas away leaves nothing eating touches
    gShield[handle].hidden = hidden != 0;
    }
// Controls realized after the shield would sit above it, so it is raised at the end of each realize.
void ux_ios_raise_shield(int handle)
    {
    if (gShield[handle] && gShield[handle].superview)
        [gShield[handle].superview bringSubviewToFront:gShield[handle]];
    }
// Tests: whether UIKit's own hit test sends a touch at (x, y) of the window to the shield -- the
// routing step the shield exists for (the simulator has no touch injection) -- and, if it does,
// that touch delivered as the shield delivers it (down then up).
int ux_ios_test_shield_tap(int handle, int x, int y)
    {
    UIView* root = gWin[handle];
    if (!root || !root.window)
        return -1;
    CGPoint wp = [root convertPoint:CGPointMake(x, y) toView:root.window];
    UIView* hit = [root.window hitTest:wp withEvent:nil];
    if (hit != gShield[handle])
        return 0;
    shieldTouch(handle, 0, CGPointMake(x, y));
    shieldTouch(handle, 2, CGPointMake(x, y));
    return 1;
    }
// Tests: what UIKit's hit test finds at (x, y): 1 a UIControl, 2 the shield, 0 anything else
int ux_ios_test_hit_kind(int handle, int x, int y)
    {
    UIView* root = gWin[handle];
    if (!root || !root.window)
        return -1;
    UIView* hit = [root.window hitTest:[root convertPoint:CGPointMake(x, y) toView:root.window] withEvent:nil];
    if (hit && hit == gShield[handle])
        return 2;
    for (UIView* v = hit; v; v = v.superview)
        if ([v isKindOfClass:UIControl.class])
            return 1;
    return 0;
    }

void ux_ios_window_invalidate(int handle)
    {
    [gDraw[handle] setNeedsDisplay];
    for (int n = 0; n < UXIOS_MAXN; n++)
        if (gScroll[handle][n].doc)
            [(UIView*)gScroll[handle][n].doc setNeedsDisplay]; /* the scroll documents are surfaces too */
    }
void ux_ios_content_geometry(int handle, int* w, int* h)
    {
    UIView* v = gWin[handle];
    if (v)
        {
        *w = (int)v.bounds.size.width;
        *h = (int)v.bounds.size.height;
        }
    else
        {
        *w = 0;
        *h = 0;
        }
    }
/* The window's content as it is on screen, region (x, y, w, h) of its container view, into out as
 * w * h opaque 0xAARRGGBB words: the container and every subview -- the draw view (with the GL frame
 * painted into it), the native controls -- rendered by UIKit at 1x (the window's point size), over
 * the window's background colour. */
static void uxIosDrawWebViews(int handle, CGContextRef ctx, int x, int y);
int ux_ios_window_snapshot(int handle, int x, int y, int w, int h, uint32_t* out)
    {
    UIView* v = (handle > 0 && handle < UXIOS_MAXW) ? gWin[handle] : nil;
    if (!v || w <= 0 || h <= 0 || !out)
        return 0;
    __block int ok = 0;
    @autoreleasepool
        {
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        CGContextRef ctx = CGBitmapContextCreate(out, w, h, 8, w * 4, cs,
                                                 kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
        CGColorSpaceRelease(cs);
        if (ctx)
            {
            UIColor* bg = v.window.backgroundColor ?: (v.backgroundColor ?: UIColor.systemBackgroundColor);
            bg = [bg resolvedColorWithTraitCollection:v.traitCollection]; /* the picture in the mode the view shows */
            CGContextSetFillColorWithColor(ctx, bg.CGColor);
            CGContextFillRect(ctx, CGRectMake(0, 0, w, h));
            /* UIKit draws y-down: flip the bitmap context, then shift the region to its origin */
            CGContextTranslateCTM(ctx, 0, h);
            CGContextScaleCTM(ctx, 1, -1);
            UIGraphicsPushContext(ctx);
            ok = [v drawViewHierarchyInRect:CGRectMake(-x, -y, v.bounds.size.width, v.bounds.size.height)
                         afterScreenUpdates:YES] ? 1 : 0;
            UIGraphicsPopContext();
            if (ok)
                uxIosDrawWebViews(handle, ctx, x, y); // the pages, which the hierarchy's picture lacks
            CGContextRelease(ctx);
            for (int i = 0; i < w * h; i++)
                out[i] |= 0xFF000000u; /* opaque: painted over the background */
            }
        }
    return ok;
    }
int ux_ios_native_count(void)
    {
    return gLive;
    }

// ── native value controls: the mac shim's list, iOS idioms ──────────────────
typedef void (*ux_value_fn)(int handle, int node, int value);
static ux_value_fn gValueChanged;
void ux_ios_set_value_changed(void* fn)
    {
    gValueChanged = (ux_value_fn)fn;
    }

@interface UXValueTarget : NSObject
@end
static UXValueTarget* gValueTarget;
static UXValueTarget* valueTarget(void)
    {
    if (!gValueTarget)
        gValueTarget = [UXValueTarget new];
    return gValueTarget;
    }
@implementation UXValueTarget
- (void)changed:(UIControl*)c
    {
    if (!gValueChanged)
        return;
    int v = 0;
    if ([c isKindOfClass:UISwitch.class])
        v = ((UISwitch*)c).on ? 1 : 0;
    else if ([c isKindOfClass:UISlider.class])
        v = (int)lroundf(((UISlider*)c).value);
    else if ([c isKindOfClass:UIStepper.class])
        v = (int)lround(((UIStepper*)c).value);
    else if ([c isKindOfClass:UISegmentedControl.class])
        v = (int)((UISegmentedControl*)c).selectedSegmentIndex;
    gValueChanged(UXI_TAG_H(c.tag), UXI_TAG_N(c.tag), v);
    }
/* a radio button tapped: it asks to be the selected one (1); the toolkit's group clears the others */
- (void)tapped:(UIControl*)c
    {
    if (gValueChanged)
        gValueChanged(UXI_TAG_H(c.tag), UXI_TAG_N(c.tag), 1);
    }
@end
static void wireValue(UIControl* c, int handle, int node)
    {
    c.tag = UXI_TAG(handle, node);
    [c addTarget:valueTarget()
                  action:@selector(changed:)
        forControlEvents:UIControlEventValueChanged];
    }

// ── accessibility (UXView.setAccessibility*, UXWindow.syncAccessibility) ───────────────────────────
// A native control takes its item's label, hint, value and traits itself; a drawn view or a part of
// one is a UIAccessibilityElement of the window's container at its frame.  The container's elements:
// its native controls, then those.
static NSMutableArray* gAccEls[UXIOS_MAXW];
static NSString* gAccLastSaid;
static int gAccSaidCount;
static UIAccessibilityTraits ios_acc_traits(int role)
    {
    switch (role)
        {
        case 1: return UIAccessibilityTraitButton;
        case 2: return UIAccessibilityTraitStaticText;
        case 3: return UIAccessibilityTraitImage;
        case 4: return UIAccessibilityTraitHeader;
        case 5: return UIAccessibilityTraitStaticText | UIAccessibilityTraitUpdatesFrequently;
        default: return UIAccessibilityTraitNone;
        }
    }
void ux_ios_acc_control(int handle, int node, int role, const char* label, const char* hint, const char* value)
    {
    if (handle <= 0 || handle >= UXIOS_MAXW || node < 0 || node >= UXIOS_MAXN || !gCtl[handle][node])
        return;
    UIView* v = gCtl[handle][node];
    if (label)
        v.accessibilityLabel = [NSString stringWithUTF8String:label];
    if (hint)
        v.accessibilityHint = [NSString stringWithUTF8String:hint];
    if (value)
        v.accessibilityValue = [NSString stringWithUTF8String:value];
    if (role != 0)
        v.accessibilityTraits = ios_acc_traits(role);
    }
// Native controls left out this pass (a label that names a field): not elements and not listed in the
// container's elements.  One shown again is put back.
static unsigned char gAccHid[UXIOS_MAXW][UXIOS_MAXN];
void ux_ios_acc_hide(int handle, int node)
    {
    if (handle > 0 && handle < UXIOS_MAXW && node >= 0 && node < UXIOS_MAXN && gCtl[handle][node])
        {
        gAccHid[handle][node] = 2;
        gCtl[handle][node].isAccessibilityElement = NO;
        }
    }
void ux_ios_acc_begin(int handle)
    {
    if (handle <= 0 || handle >= UXIOS_MAXW)
        return;
    for (int n = 0; n < UXIOS_MAXN; n++)
        if (gAccHid[handle][n])
            gAccHid[handle][n] = 1;
    gAccEls[handle] = [NSMutableArray array];
    }
void ux_ios_acc_element(int handle, int x, int y, int w, int h, int role, const char* label, const char* hint, const char* value)
    {
    if (handle <= 0 || handle >= UXIOS_MAXW || !gWin[handle] || !gAccEls[handle])
        return;
    UIAccessibilityElement* e = [[UIAccessibilityElement alloc] initWithAccessibilityContainer:gWin[handle]];
    e.accessibilityFrameInContainerSpace = CGRectMake(x, y, w, h);
    e.isAccessibilityElement = YES;
    e.accessibilityLabel = label ? [NSString stringWithUTF8String:label] : nil;
    e.accessibilityHint = hint ? [NSString stringWithUTF8String:hint] : nil;
    e.accessibilityValue = value ? [NSString stringWithUTF8String:value] : nil;
    e.accessibilityTraits = ios_acc_traits(role ? role : 2);
    [gAccEls[handle] addObject:e];
    }
void ux_ios_acc_end(int handle)
    {
    if (handle <= 0 || handle >= UXIOS_MAXW || !gWin[handle] || !gAccEls[handle])
        return;
    NSMutableArray* all = [NSMutableArray array];
    for (int n = 0; n < UXIOS_MAXN; n++)
        {
        if (gAccHid[handle][n] == 1)
            {
            gAccHid[handle][n] = 0;   /* shown again */
            if (gCtl[handle][n])
                gCtl[handle][n].isAccessibilityElement = YES;
            }
        if (gCtl[handle][n] && !gCtl[handle][n].hidden && gAccHid[handle][n] != 2)
            [all addObject:gCtl[handle][n]];
        }
    [all addObjectsFromArray:gAccEls[handle]];
    gWin[handle].accessibilityElements = all;
    }
void ux_ios_acc_announce(const char* text)
    {
    if (!text)
        return;
    gAccLastSaid = [NSString stringWithUTF8String:text];
    gAccSaidCount++;
    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, gAccLastSaid);
    }
// For tests: a native control as "traits|label|hint|value|element" (element 1 when it is one); the drawn elements (how many, the i-th as
// "traits|label|value|x,y,w,h"); the announcements so far, the last one's words into out.
int ux_ios_test_acc_control(int handle, int node, char* out, int cap)
    {
    if (cap > 0)
        out[0] = 0;
    if (handle <= 0 || handle >= UXIOS_MAXW || node < 0 || node >= UXIOS_MAXN || !gCtl[handle][node])
        return 0;
    UIView* v = gCtl[handle][node];
    snprintf(out, (size_t)cap, "%llu|%s|%s|%s|%d", (unsigned long long)v.accessibilityTraits, v.accessibilityLabel.UTF8String ?: "",
             v.accessibilityHint.UTF8String ?: "", v.accessibilityValue.UTF8String ?: "", v.isAccessibilityElement ? 1 : 0);
    return 1;
    }
// ...whether a native control is listed in the container's accessibility elements (what VoiceOver walks)
int ux_ios_test_acc_listed(int handle, int node)
    {
    if (handle <= 0 || handle >= UXIOS_MAXW || node < 0 || node >= UXIOS_MAXN || !gCtl[handle][node] || !gWin[handle])
        return -1;
    return [gWin[handle].accessibilityElements containsObject:gCtl[handle][node]] ? 1 : 0;
    }
int ux_ios_test_acc_elements(int handle)
    {
    if (handle <= 0 || handle >= UXIOS_MAXW || !gWin[handle])
        return -1;
    int n = 0;
    for (id k in gWin[handle].accessibilityElements)
        if ([k isKindOfClass:[UIAccessibilityElement class]])
            n++;
    return n;
    }
int ux_ios_test_acc_element(int handle, int i, char* out, int cap)
    {
    if (cap > 0)
        out[0] = 0;
    if (handle <= 0 || handle >= UXIOS_MAXW || !gWin[handle])
        return 0;
    int n = 0;
    for (id k in gWin[handle].accessibilityElements)
        {
        if (![k isKindOfClass:[UIAccessibilityElement class]] || n++ != i)
            continue;
        UIAccessibilityElement* e = k;
        CGRect f = e.accessibilityFrameInContainerSpace;
        snprintf(out, (size_t)cap, "%llu|%s|%s|%d,%d,%d,%d", (unsigned long long)e.accessibilityTraits, e.accessibilityLabel.UTF8String ?: "",
                 e.accessibilityValue.UTF8String ?: "", (int)f.origin.x, (int)f.origin.y, (int)f.size.width, (int)f.size.height);
        return 1;
        }
    return 0;
    }
int ux_ios_test_acc_said(char* out, int cap)
    {
    if (cap > 0)
        out[0] = 0;
    if (gAccLastSaid)
        snprintf(out, (size_t)cap, "%s", gAccLastSaid.UTF8String);
    return gAccSaidCount;
    }

// ── native controls (buttons + labels tonight; the rest follow the mac list) ─
/* For a gate: tap node's native button as a person would, through its action and its tag.  0 when the node
 * has no button. */
int ux_ios_test_click(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node) || ![gCtl[handle][node] isKindOfClass:[UIButton class]])
        return 0;
    [(UIButton*)gCtl[handle][node] sendActionsForControlEvents:UIControlEventTouchUpInside];
    return 1;
    }
int ux_ios_has_control(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    return gCtl[handle][node] != nil;
    }
/* The width a native control wants for its text, as UIKit draws it (UXRsc's natural sizes): a button is
 * the same filled button make_button makes, asked for its intrinsic width.  0 for other kinds. */
int ux_ios_control_natural_width(int kind, const char* text)
    {
    if (kind != 2 /* UXKindButton */ || !text)
        return 0;
    UIButton* b = [UIButton buttonWithType:UIButtonTypeSystem];
    if (@available(iOS 15.0, *))
        {
        UIButtonConfiguration* cfg = [UIButtonConfiguration filledButtonConfiguration];
        cfg.title = [NSString stringWithUTF8String:text];
        b.configuration = cfg;
        }
    [b setTitle:[NSString stringWithUTF8String:text] forState:UIControlStateNormal];
    CGSize s = [b intrinsicContentSize];
    return (int)ceil(s.width) + 2;
    }
/* UXButton.setQuiet: the plain configuration, the button's words in the tint (accent) colour with no fill;
 * and the width a quiet button wants for its text. */
void ux_ios_button_set_quiet(int handle, int node, int on)
    {
    if (!UX_NODE_OK(handle, node) || ![gCtl[handle][node] isKindOfClass:[UIButton class]])
        return;
    UIButton* b = (UIButton*)gCtl[handle][node];
    if (@available(iOS 15.0, *))
        {
        NSString* t = b.configuration.title ?: [b titleForState:UIControlStateNormal];
        UIButtonConfiguration* cfg = on ? [UIButtonConfiguration plainButtonConfiguration] : [UIButtonConfiguration filledButtonConfiguration];
        cfg.title = t;
        b.configuration = cfg;
        }
    }
int ux_ios_quiet_button_natural_width(const char* text)
    {
    if (!text)
        return 0;
    UIButton* b = [UIButton buttonWithType:UIButtonTypeSystem];
    if (@available(iOS 15.0, *))
        {
        UIButtonConfiguration* cfg = [UIButtonConfiguration plainButtonConfiguration];
        cfg.title = [NSString stringWithUTF8String:text];
        b.configuration = cfg;
        }
    [b setTitle:[NSString stringWithUTF8String:text] forState:UIControlStateNormal];
    return (int)ceil([b intrinsicContentSize].width) + 2;
    }
/* For tests: 1 a quiet (plain) button, 0 a filled one, -1 no button. */
int ux_ios_test_button_quiet(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node) || ![gCtl[handle][node] isKindOfClass:[UIButton class]])
        return -1;
    UIButton* b = (UIButton*)gCtl[handle][node];
    if (@available(iOS 15.0, *))
        return [b.configuration.background isEqual:[UIButtonConfiguration plainButtonConfiguration].background] ? 1 : 0;
    return 0;
    }
/* For tests: a native button's frame width, and whether its title fits it on one line (the frame at
 * least the button's intrinsic width): 1 fits, 0 wraps, -1 no button. */
int ux_ios_test_button_fits(int handle, int node, int* width)
    {
    if (handle <= 0 || handle >= UXIOS_MAXW || node < 0 || node >= UXIOS_MAXN || ![gCtl[handle][node] isKindOfClass:[UIButton class]])
        return -1;
    UIButton* b = (UIButton*)gCtl[handle][node];
    if (width)
        *width = (int)b.frame.size.width;
    return b.frame.size.width + 0.5 >= [b intrinsicContentSize].width ? 1 : 0;
    }
void ux_ios_make_button(int handle, int node, int x, int y, int w, int h, const char* title)
    {
    if (!UX_NODE_OK(handle, node)) return;
    UIButton* b = [UIButton buttonWithType:UIButtonTypeSystem];
    // The FILLED configuration: still entirely native, and it looks like a
    // button rather than bare tinted text (the system default since iOS 7,
    // which reads poorly in a docs portrait and on a busy canvas alike).
    if (@available(iOS 15.0, *))
        {
        UIButtonConfiguration* cfg = [UIButtonConfiguration filledButtonConfiguration];
        cfg.title = [NSString stringWithUTF8String:title];
        b.configuration = cfg;
        }
    b.frame = CGRectMake(x, y, w, h);
    [b setTitle:[NSString stringWithUTF8String:title] forState:UIControlStateNormal];
    b.tag = UXI_TAG(handle, node);
    if (!gTarget)
        gTarget = [UXCtlTarget new];
    [b addTarget:gTarget action:@selector(fired:) forControlEvents:UIControlEventTouchUpInside];
    [gWin[handle] addSubview:b];
    gCtl[handle][node] = b;
    }
/* A label whose text can be copied (UXLabel.setSelectable): iOS has no selection in a label, so a
 * selectable one offers the platform's long-press Copy menu, which copies its whole text (as Contacts
 * copies a number).  Unselectable, it is a UILabel like any other. */
@interface UXCopyLabel : UILabel
@property(assign, nonatomic) BOOL copyable;
@property(strong, nonatomic) UILongPressGestureRecognizer* press;
@end
@implementation UXCopyLabel
- (BOOL)canBecomeFirstResponder
    {
    return self.copyable;
    }
- (BOOL)canPerformAction:(SEL)action withSender:(id)sender
    {
    return self.copyable && action == @selector(copy:);
    }
- (void)copy:(id)sender
    {
    [UIPasteboard generalPasteboard].string = self.text ?: @"";
    }
- (void)pressed:(UILongPressGestureRecognizer*)g
    {
    if (g.state != UIGestureRecognizerStateBegan || !self.copyable)
        return;
    [self becomeFirstResponder];
    UIMenuController* m = [UIMenuController sharedMenuController];
    [m showMenuFromView:self rect:self.bounds];
    }
- (void)setCopyableTo:(BOOL)on
    {
    if (self.copyable == on)
        return;
    self.copyable = on;
    self.userInteractionEnabled = on;
    if (on && !self.press)
        {
        self.press = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(pressed:)];
        [self addGestureRecognizer:self.press];
        }
    self.press.enabled = on;
    }
@end
void ux_ios_set_label_selectable(int handle, int node, int on)
    {
    if (handle <= 0 || handle >= UXIOS_MAXW || node < 0 || node >= UXIOS_MAXN)
        return;
    UIView* v = gCtl[handle][node];
    if ([v isKindOfClass:[UXCopyLabel class]])
        [(UXCopyLabel*)v setCopyableTo:(on ? YES : NO)];
    }
/* For tests: the label's Copy, as its menu item does (1 if it could copy). */
int ux_ios_test_label_copy(int handle, int node)
    {
    if (handle <= 0 || handle >= UXIOS_MAXW || node < 0 || node >= UXIOS_MAXN)
        return 0;
    UIView* v = gCtl[handle][node];
    if (![v isKindOfClass:[UXCopyLabel class]] || ![(UXCopyLabel*)v canPerformAction:@selector(copy:) withSender:nil])
        return 0;
    [(UXCopyLabel*)v copy:nil];
    return 1;
    }
void ux_ios_make_label(int handle, int node, int x, int y, int w, int h, const char* text)
    {
    if (!UX_NODE_OK(handle, node)) return;
    UILabel* l = [[UXCopyLabel alloc] initWithFrame:CGRectMake(x, y, w, h)];
    l.text = [NSString stringWithUTF8String:text];
    l.font = [UIFont systemFontOfSize:13];
    [gWin[handle] addSubview:l];
    gCtl[handle][node] = l;
    }
/* A label's or button's text as the toolkit has it now (UXControl.setTitle after the control was made),
 * set only when it differs. */
void ux_ios_set_control_text(int handle, int node, const char* text)
    {
    if (handle <= 0 || handle >= UXIOS_MAXW || node < 0 || node >= UXIOS_MAXN || !gCtl[handle][node] || !text)
        return;
    NSString* s = [NSString stringWithUTF8String:text];
    if (!s)
        return;
    UIView* v = gCtl[handle][node];
    if ([v isKindOfClass:[UILabel class]])
        {
        UILabel* l = (UILabel*)v;
        if (![l.text isEqualToString:s])
            l.text = s;
        }
    else if ([v isKindOfClass:[UIButton class]])
        {
        UIButton* b = (UIButton*)v;
        if (@available(iOS 15.0, *))
            {
            if (b.configuration && ![b.configuration.title isEqualToString:s])
                {
                UIButtonConfiguration* cfg = b.configuration;
                cfg.title = s;
                b.configuration = cfg;
                }
            }
        if (![[b titleForState:UIControlStateNormal] isEqualToString:s])
            [b setTitle:s forState:UIControlStateNormal];
        }
    }
/* For tests: a label's or button's text as UIKit has it. */
int ux_ios_test_control_text(int handle, int node, char* out, int cap)
    {
    if (cap > 0)
        out[0] = 0;
    if (handle <= 0 || handle >= UXIOS_MAXW || node < 0 || node >= UXIOS_MAXN || !gCtl[handle][node])
        return 0;
    UIView* v = gCtl[handle][node];
    NSString* s = [v isKindOfClass:[UILabel class]] ? ((UILabel*)v).text
                  : [v isKindOfClass:[UIButton class]] ? [(UIButton*)v titleForState:UIControlStateNormal] : nil;
    snprintf(out, (size_t)cap, "%s", s ? s.UTF8String : "");
    return 1;
    }
/* A label's wrapping and text style (UXLabel.setWraps / setTextStyle, UX_TEXT_*: 0 body, 1 title, 2
 * headline, 3 caption): as many lines as it needs, word-wrapped, or one cut with "..."; the system's
 * font for title, headline and caption (Dynamic Type's), and body as UXKit labels have always been.
 * Set only when changed. */
/* The point size a label draws UX_TEXT_* in (0 body, 1 title, 2 headline, 3 caption): UIKit's Title 1,
   Headline, Caption 1 and Body at the ordinary text size. */
int ux_ios_label_text_size(int style)
    {
    return style == 1 ? 28 : style == 2 ? 17 : style == 3 ? 12 : 17;
    }
/* A label's text alignment (UX_ALIGN_*: 0 left, 1 right, 2 centre). */
void ux_ios_set_control_align(int handle, int node, int a)
    {
    if (!UX_NODE_OK(handle, node)) return;
    UIView* v = gCtl[handle][node];
    NSTextAlignment na = a == 1 ? NSTextAlignmentRight : a == 2 ? NSTextAlignmentCenter : NSTextAlignmentLeft;
    if ([v isKindOfClass:[UILabel class]] && ((UILabel*)v).textAlignment != na)
        ((UILabel*)v).textAlignment = na;
    else if ([v isKindOfClass:[UITextField class]] && ((UITextField*)v).textAlignment != na)
        ((UITextField*)v).textAlignment = na;
    }
void ux_ios_set_label_style(int handle, int node, int wraps, int style)
    {
    if (!UX_NODE_OK(handle, node)) return;
    UIView* v = gCtl[handle][node];
    if (![v isKindOfClass:[UILabel class]])
        return;
    UILabel* l = (UILabel*)v;
    NSInteger lines = wraps ? 0 : 1;
    if (l.numberOfLines != lines)
        {
        l.numberOfLines = lines;
        l.lineBreakMode = wraps ? NSLineBreakByWordWrapping : NSLineBreakByTruncatingTail;
        }
    /* the sizes ux_ios_label_text_size answers, so a label is measured as it is drawn; fixed, not the
       text-size setting's (a place measured for the ordinary size would cut a larger one) */
    UIFont* f = style == 2 ? [UIFont systemFontOfSize:ux_ios_label_text_size(style) weight:UIFontWeightSemibold]
                           : [UIFont systemFontOfSize:ux_ios_label_text_size(style)];
    if (![l.font isEqual:f])
        l.font = f;
    }
/* For tests: a label's alignment as UX_ALIGN_* (-1 not a label); the width a switch's title has. */
int ux_ios_test_label_align(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node)) return -1;
    UIView* v = gCtl[handle][node];
    if (![v isKindOfClass:[UILabel class]]) return -1;
    NSTextAlignment a = ((UILabel*)v).textAlignment;
    return a == NSTextAlignmentRight ? 1 : a == NSTextAlignmentCenter ? 2 : 0;
    }
int ux_ios_test_switch_title_width(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node)) return -1;
    UIView* wrap = gCtl[handle][node];
    [wrap layoutIfNeeded];
    for (UIView* sub in wrap.subviews)
        if ([sub isKindOfClass:UILabel.class])
            return (int)sub.frame.size.width;
    return -1;
    }
int ux_ios_label_lines(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    UIView* v = gCtl[handle][node];
    return [v isKindOfClass:[UILabel class]] ? (int)((UILabel*)v).numberOfLines : -1;
    }
int ux_ios_label_font_size(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    UIView* v = gCtl[handle][node];
    return [v isKindOfClass:[UILabel class]] ? (int)(((UILabel*)v).font.pointSize + 0.5) : -1;
    }
void ux_ios_set_control_frame(int handle, int node, int x, int y, int w, int h)
    {
    if (!UX_NODE_OK(handle, node)) return;
    int sn = gInDoc[handle][node] - 1;
    if (sn >= 0 && gScroll[handle][sn].doc)
        gCtl[handle][node].frame = CGRectMake(x - gScroll[handle][sn].docX, y - gScroll[handle][sn].docY, w, h);
    else
        gCtl[handle][node].frame = CGRectMake(x, y, w, h);
    }
void ux_ios_set_control_enabled(int handle, int node, int on)
    {
    if (!UX_NODE_OK(handle, node)) return;
    UIView* c = gCtl[handle][node];
    if ([c isKindOfClass:UIControl.class])
        ((UIControl*)c).enabled = on != 0;
    }
void ux_ios_set_control_hidden(int handle, int node, int on)
    {
    if (!UX_NODE_OK(handle, node)) return;
    gCtl[handle][node].hidden = on != 0;
    }
/* The part of a control its clipping views leave (x, y, w, h in the control; on 0: all of it): a layer
 * mask, so the rest is not drawn.  One cut away whole takes no touches. */
static unsigned char gClipped[UXIOS_MAXW][UXIOS_MAXN], gClipAway[UXIOS_MAXW][UXIOS_MAXN];
void ux_ios_set_control_clip(int handle, int node, int x, int y, int w, int h, int on)
    {
    if (!UX_NODE_OK(handle, node)) return;
    UIView* v = gCtl[handle][node];
    if (!v || (!on && !gClipped[handle][node]))
        return;
    gClipped[handle][node] = on != 0;
    if (!on)
        {
        v.layer.mask = nil;
        if (gClipAway[handle][node])
            v.userInteractionEnabled = YES;
        gClipAway[handle][node] = 0;
        return;
        }
    CALayer* m = v.layer.mask ?: [CALayer layer];
    m.name = @"uxclip"; // the hit test passes over the part cut away (uxClipHit)
    m.backgroundColor = [UIColor blackColor].CGColor;
    m.frame = CGRectMake(x, y, w > 0 ? w : 0, h > 0 ? h : 0);
    v.layer.mask = m;
    int away = w <= 0 || h <= 0;
    if (away != gClipAway[handle][node])
        v.userInteractionEnabled = !away;
    gClipAway[handle][node] = (unsigned char)away;
    }
/* For tests: the node whose native control UIKit's hit test reaches at (x, y) of the window's content,
 * -1 for none (the drawn content). */
int ux_ios_test_hit(int handle, int x, int y)
    {
    if (handle <= 0 || handle >= UXIOS_MAXW || !gWin[handle]) return -1;
    UIView* h = [gWin[handle] hitTest:CGPointMake(x, y) withEvent:nil];
    for (; h && h != gWin[handle]; h = h.superview)
        for (int n = 0; n < UXIOS_MAXN; n++)
            if (gCtl[handle][n] == h)
                return n;
    return -1;
    }
/* For tests: the mask's rectangle (w -1: none). */
void ux_ios_test_control_clip(int handle, int node, int* x, int* y, int* w, int* h)
    {
    *x = *y = *h = 0;
    *w = -1;
    if (!UX_NODE_OK(handle, node) || !gCtl[handle][node].layer.mask) return;
    CGRect r = gCtl[handle][node].layer.mask.frame;
    *x = (int)r.origin.x; *y = (int)r.origin.y; *w = (int)r.size.width; *h = (int)r.size.height;
    }

// The iOS toggle idiom: a UISwitch with its label beside it, in one wrapper
// view (one gCtl slot per node, as everywhere).  The switch rides at the
// LEFT so the layout matches the app-drawn checkbox it replaces.
/* A switch with its title: the two laid out again whenever the frame changes (a checkbox made while
   hidden is made 0 wide, and its title would otherwise never show). */
@interface UXSwitchWrap : UIView
@end
@implementation UXSwitchWrap
- (void)layoutSubviews
    {
    [super layoutSubviews];
    CGSize b = self.bounds.size;
    UIView* sw = nil;
    UIView* l = nil;
    for (UIView* sub in self.subviews)
        {
        if ([sub isKindOfClass:UISwitch.class])
            sw = sub;
        else if ([sub isKindOfClass:UILabel.class])
            l = sub;
        }
    CGFloat sww = sw ? sw.frame.size.width : 0, swh = sw ? sw.frame.size.height : 0;
    if (sw)
        sw.frame = CGRectMake(0, (b.height - swh) / 2, sww, swh);
    if (l)
        l.frame = CGRectMake(sww + 8, 0, b.width - sww - 8 > 0 ? b.width - sww - 8 : 0, b.height);
    }
@end
void ux_ios_make_switch(int handle, int node, int x, int y, int w, int h,
                        const char* title, int on)
    {
    UIView* wrap = [[UXSwitchWrap alloc] initWithFrame:CGRectMake(x, y, w, h)];
    UISwitch* sw = [UISwitch new];
    sw.on = on != 0;
    CGFloat sh = sw.frame.size.height;
    sw.frame = CGRectMake(0, (h - sh) / 2, sw.frame.size.width, sh);
    wireValue(sw, handle, node);
    UILabel* l = [[UILabel alloc] initWithFrame:
                                      CGRectMake(sw.frame.size.width + 8, 0, w - sw.frame.size.width - 8, h)];
    l.text = [NSString stringWithUTF8String:title];
    l.font = [UIFont systemFontOfSize:14];
    [wrap addSubview:sw];
    [wrap addSubview:l];
    [gWin[handle] addSubview:wrap];
    gCtl[handle][node] = wrap;
    }
void ux_ios_set_switch(int handle, int node, int on)
    {
    if (!UX_NODE_OK(handle, node)) return;
    for (UIView* sub in gCtl[handle][node].subviews)
        if ([sub isKindOfClass:UISwitch.class])
            {
            ((UISwitch*)sub).on = on != 0;
            return;
            }
    }

// A radio button.  UIKit has no radio control; its idiom is a button showing the system's own
// circle symbols, empty and filled, with the title beside it (a plain-configuration UIButton).
// A tap asks the toolkit to select it; the selection is pushed back by ux_ios_set_radio.
static void radioLook(UIButton* b, int on)
    {
    /* not b.selected: a selected UIButton draws a highlighted background, which a radio has not.
     * The state is the accessibility trait VoiceOver reads, and the filled symbol in the accent. */
    UIImage* img = [UIImage systemImageNamed:on ? @"largecircle.fill.circle" : @"circle"];
    img = [img imageWithTintColor:on ? UIColor.systemBlueColor : UIColor.secondaryLabelColor
                    renderingMode:UIImageRenderingModeAlwaysOriginal];
    if (@available(iOS 15.0, *))
        {
        UIButtonConfiguration* cfg = b.configuration ?: [UIButtonConfiguration plainButtonConfiguration];
        cfg.image = img;
        b.configuration = cfg;
        }
    else
        [b setImage:img forState:UIControlStateNormal];
    b.accessibilityTraits = on ? (UIAccessibilityTraitButton | UIAccessibilityTraitSelected) : UIAccessibilityTraitButton;
    }
static int radioOn(UIButton* b)
    {
    return (b.accessibilityTraits & UIAccessibilityTraitSelected) ? 1 : 0;
    }
void ux_ios_make_radio(int handle, int node, int x, int y, int w, int h, const char* title, int on)
    {
    if (!UX_NODE_OK(handle, node)) return;
    UIButton* b = [UIButton buttonWithType:UIButtonTypeSystem];
    if (@available(iOS 15.0, *))
        {
        UIButtonConfiguration* cfg = [UIButtonConfiguration plainButtonConfiguration];
        cfg.title = [NSString stringWithUTF8String:title];
        cfg.imagePadding = 8;
        cfg.contentInsets = NSDirectionalEdgeInsetsMake(0, 0, 0, 0);
        cfg.baseForegroundColor = UIColor.labelColor;
        b.configuration = cfg;
        }
    else
        [b setTitle:[NSString stringWithUTF8String:title] forState:UIControlStateNormal];
    b.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeading;
    b.tintColor = nil;
    b.frame = CGRectMake(x, y, w, h);
    b.tag = UXI_TAG(handle, node);
    radioLook(b, on);
    [b addTarget:valueTarget() action:@selector(tapped:) forControlEvents:UIControlEventTouchUpInside];
    [gWin[handle] addSubview:b];
    gCtl[handle][node] = b;
    }
void ux_ios_set_radio(int handle, int node, int on)
    {
    if (!UX_NODE_OK(handle, node)) return;
    UIView* c = gCtl[handle][node];
    if ([c isKindOfClass:UIButton.class] && radioOn((UIButton*)c) != (on != 0))
        radioLook((UIButton*)c, on);
    }
// Tests: whether a node is a native radio button, and whether it shows as selected (-1: not one)
int ux_ios_test_radio_state(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    UIView* c = gCtl[handle][node];
    if (![c isKindOfClass:UIButton.class] || [(UIButton*)c actionsForTarget:valueTarget() forControlEvent:UIControlEventTouchUpInside].count == 0)
        return -1;
    return radioOn((UIButton*)c);
    }
// Tests: a native control's value as UIKit holds it -- a switch 0/1, a slider's or stepper's value,
// a progress view in permille, a segmented control's selected index (-9999: none)
int ux_ios_test_native_value(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    UIView* c = gCtl[handle][node];
    for (UIView* sub in c.subviews)
        if ([sub isKindOfClass:UISwitch.class])
            return ((UISwitch*)sub).on ? 1 : 0;
    if ([c isKindOfClass:UISlider.class])
        return (int)lroundf(((UISlider*)c).value);
    if ([c isKindOfClass:UIStepper.class])
        return (int)lround(((UIStepper*)c).value);
    if ([c isKindOfClass:UIProgressView.class])
        return (int)lroundf(((UIProgressView*)c).progress * 1000.0f);
    if ([c isKindOfClass:UISegmentedControl.class])
        return (int)((UISegmentedControl*)c).selectedSegmentIndex;
    return -9999;
    }

void ux_ios_make_slider(int handle, int node, int x, int y, int w, int h,
                        int lo, int hi, int val)
    {
    UISlider* s = [[UISlider alloc] initWithFrame:CGRectMake(x, y, w, h)];
    s.minimumValue = lo;
    s.maximumValue = hi;
    s.value = val;
    wireValue(s, handle, node);
    [gWin[handle] addSubview:s];
    gCtl[handle][node] = s;
    }
void ux_ios_set_slider_value(int handle, int node, int val)
    {
    if (!UX_NODE_OK(handle, node)) return;
    UIView* c = gCtl[handle][node];
    if ([c isKindOfClass:UISlider.class])
        ((UISlider*)c).value = val;
    }

void ux_ios_make_stepper(int handle, int node, int x, int y, int w, int h,
                         int lo, int hi, int step, int wraps, int val)
    {
    UIStepper* s = [UIStepper new];
    CGRect f = s.frame;
    s.frame = CGRectMake(x + (w - f.size.width) / 2, y + (h - f.size.height) / 2,
                         f.size.width, f.size.height);
    s.minimumValue = lo;
    s.maximumValue = hi;
    s.stepValue = step > 0 ? step : 1;
    s.wraps = wraps != 0;
    s.value = val;
    wireValue(s, handle, node);
    [gWin[handle] addSubview:s];
    gCtl[handle][node] = s;
    }
void ux_ios_set_stepper_value(int handle, int node, int val)
    {
    if (!UX_NODE_OK(handle, node)) return;
    UIView* c = gCtl[handle][node];
    if ([c isKindOfClass:UIStepper.class])
        ((UIStepper*)c).value = val;
    }

void ux_ios_make_progress(int handle, int node, int x, int y, int w, int h, int mille)
    {
    if (!UX_NODE_OK(handle, node)) return;
    UIProgressView* p = [[UIProgressView alloc]
        initWithProgressViewStyle:UIProgressViewStyleDefault];
    p.frame = CGRectMake(x, y + h / 2 - 2, w, 4);
    p.progress = mille / 1000.0f;
    [gWin[handle] addSubview:p];
    gCtl[handle][node] = p;
    }
void ux_ios_set_progress(int handle, int node, int mille, int indeterminate)
    {
    if (!UX_NODE_OK(handle, node)) return;
    UIView* c = gCtl[handle][node];
    if ([c isKindOfClass:UIProgressView.class])
        ((UIProgressView*)c).progress = mille / 1000.0f;
    }

void ux_ios_make_segmented(int handle, int node, int x, int y, int w, int h, int nseg)
    {
    if (!UX_NODE_OK(handle, node)) return;
    UISegmentedControl* s = [[UISegmentedControl alloc] initWithItems:@[]];
    for (int i = 0; i < nseg; i++)
        [s insertSegmentWithTitle:@"" atIndex:i animated:NO];
    s.frame = CGRectMake(x, y, w, h);
    wireValue(s, handle, node);
    [gWin[handle] addSubview:s];
    gCtl[handle][node] = s;
    }
// Segments added, removed or relabelled after the control was made: the native control gets the new
// number of segments (their labels and the selection follow from the driver).
void ux_ios_seg_reset(int handle, int node, int nseg)
    {
    if (!UX_NODE_OK(handle, node)) return;
    UIView* c = gCtl[handle][node];
    if (![c isKindOfClass:UISegmentedControl.class])
        return;
    UISegmentedControl* s = (UISegmentedControl*)c;
    [s removeAllSegments];
    for (int i = 0; i < nseg; i++)
        [s insertSegmentWithTitle:@"" atIndex:i animated:NO];
    }
void ux_ios_seg_set_label(int handle, int node, int seg, const char* label)
    {
    if (!UX_NODE_OK(handle, node)) return;
    UIView* c = gCtl[handle][node];
    if ([c isKindOfClass:UISegmentedControl.class])
        [(UISegmentedControl*)c setTitle:[NSString stringWithUTF8String:label]
                       forSegmentAtIndex:seg];
    }
void ux_ios_seg_select(int handle, int node, int seg)
    {
    if (!UX_NODE_OK(handle, node)) return;
    UIView* c = gCtl[handle][node];
    if ([c isKindOfClass:UISegmentedControl.class])
        ((UISegmentedControl*)c).selectedSegmentIndex = seg;
    }

// The scroll container: a real UIScrollView over the scroll view, which owns the offset, the pan, its
// momentum and its bounce.  Its document view draws the scroll view's document subtree (the shared
// ux_scroll_draw) and takes the touches on it, handing them to the toolkit in the window's content
// coordinates as they show; the toolkit adds the scroll offset in its own hit test.  UIKit decides between a tap and
// a pan (a pan cancels the touches, which releases the view that took them).
@interface UXScrollDocView : UIView
@property(nonatomic) int handle;
@property(nonatomic) int node;
@end
@implementation UXScrollDocView
- (UIView*)hitTest:(CGPoint)p withEvent:(UIEvent*)e
    {
    return uxClipHit(self, p, e);
    }
- (void)touchPhase:(int)phase touches:(NSSet<UITouch*>*)touches
    {
    UITouch* t = touches.anyObject;
    if (!t || !gTouch || !gContentUd[self.handle])
        return;
    /* the window's content, as it shows: the toolkit adds the scroll offset (UXWindow.hitScrolled) */
    CGPoint p = [t locationInView:gDraw[self.handle]];
    gTouch(gContentUd[self.handle], phase, (int)p.x, (int)p.y);
    }
- (void)touchesBegan:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)e
    {
    [self touchPhase:0 touches:touches];
    }
- (void)touchesMoved:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)e
    {
    [self touchPhase:1 touches:touches];
    }
- (void)touchesEnded:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)e
    {
    [self touchPhase:2 touches:touches];
    }
- (void)touchesCancelled:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)e
    {
    [self touchPhase:3 touches:touches];
    }
- (void)drawRect:(CGRect)dirty
    {
    UXIosScrollRec* r = &gScroll[self.handle][self.node];
    if (!gScrollContent || !r->sv)
        return;
    CGContextRef was = gCtx;
    gCtx = UIGraphicsGetCurrentContext();
    gScrollContent(r->sv, (int)self.bounds.size.width, (int)self.bounds.size.height);
    gCtx = was;
    }
@end
void ux_ios_set_scroll_content(void* fn)
    {
    gScrollContent = (void (*)(void*, int, int))fn;
    }
void ux_ios_make_scroll(int handle, int node, int x, int y, int w, int h, int contentH, void* sv, int docX, int docY)
    {
    if (!gWin[handle] || node < 0 || node >= UXIOS_MAXN || gCtl[handle][node])
        return;
    UIScrollView* s = [[UIScrollView alloc] initWithFrame:CGRectMake(x, y, w, h)];
    s.alwaysBounceVertical = NO;
    UXScrollDocView* doc = [[UXScrollDocView alloc] initWithFrame:CGRectMake(0, 0, w, contentH > h ? contentH : h)];
    doc.handle = handle;
    doc.node = node;
    doc.backgroundColor = UIColor.clearColor;
    doc.contentMode = UIViewContentModeRedraw;
    [s addSubview:doc];
    s.contentSize = doc.bounds.size;
    [gWin[handle] addSubview:s];
    gCtl[handle][node] = s;
    UXIosScrollRec* r = &gScroll[handle][node];
    r->doc = doc;
    r->sv = sv;
    r->docX = docX;
    r->docY = docY;
    }
void ux_ios_scroll_reload(int handle, int node, int w, int h, int contentH, int docX, int docY)
    {
    if (!UX_NODE_OK(handle, node)) return;
    UXIosScrollRec* r = &gScroll[handle][node];
    UIScrollView* s = (UIScrollView*)gCtl[handle][node];
    if (!r->doc || ![s isKindOfClass:UIScrollView.class])
        return;
    r->docX = docX;
    r->docY = docY;
    ((UIView*)r->doc).frame = CGRectMake(0, 0, w, contentH > h ? contentH : h);
    s.contentSize = ((UIView*)r->doc).bounds.size;
    [(UIView*)r->doc setNeedsDisplay];
    }
void ux_ios_scroll_set(int handle, int node, int px)
    {
    if (!UX_NODE_OK(handle, node)) return;
    UIScrollView* s = (UIScrollView*)gCtl[handle][node];
    if (![s isKindOfClass:UIScrollView.class])
        return;
    CGFloat most = s.contentSize.height - s.bounds.size.height;
    CGFloat y = px < 0 ? 0 : (px > most ? (most > 0 ? most : 0) : px);
    [s setContentOffset:CGPointMake(0, y) animated:NO];
    }
int ux_ios_scroll_get(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    UIScrollView* s = (UIScrollView*)gCtl[handle][node];
    return [s isKindOfClass:UIScrollView.class] ? (int)lround(s.contentOffset.y) : 0;
    }
/* A rounded panel: the scroll view's own layer, a radius and a 1px border, clipping its content. */
void ux_ios_scroll_style(int handle, int node, int radius, int rgb)
    {
    if (!UX_NODE_OK(handle, node)) return;
    UIScrollView* s = (UIScrollView*)gCtl[handle][node];
    if (![s isKindOfClass:UIScrollView.class])
        return;
    s.layer.cornerRadius = radius;
    s.clipsToBounds = YES;
    if (rgb >= 0)
        {
        s.layer.borderWidth = 1;
        s.layer.borderColor = [UIColor colorWithRed:((rgb >> 16) & 255) / 255.0 green:((rgb >> 8) & 255) / 255.0
                                               blue:(rgb & 255) / 255.0 alpha:1].CGColor;
        }
    else
        s.layer.borderWidth = 0;
    }
/* A native control inside a scroll view goes into its document, so it scrolls and clips with it. */
void ux_ios_reparent_to_scroll(int handle, int node, int scrollNode, int ax, int ay)
    {
    if (!UX_NODE_OK(handle, node)) return;
    UIView* c = gCtl[handle][node];
    UXIosScrollRec* r = &gScroll[handle][scrollNode];
    if (!c || !r->doc)
        return;
    CGRect f = c.frame;
    if (c.superview != (UIView*)r->doc)
        [(UIView*)r->doc addSubview:c];
    c.frame = CGRectMake(ax - r->docX, ay - r->docY, f.size.width, f.size.height);
    gInDoc[handle][node] = (unsigned short)(scrollNode + 1);
    }
/* Tests: the container is a UIScrollView; a control is in its document; a touch on the document at
 * a point of the window's content as it is on screen, entering where UIKit's touches do. */
int ux_ios_test_scroll_native(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    return gScroll[handle][node].doc && [gCtl[handle][node] isKindOfClass:UIScrollView.class] ? 1 : 0;
    }
int ux_ios_test_in_scroll_doc(int handle, int node, int scrollNode)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    UIView* c = gCtl[handle][node];
    return c && gScroll[handle][scrollNode].doc && c.superview == (UIView*)gScroll[handle][scrollNode].doc ? 1 : 0;
    }
void ux_ios_test_tap_doc(int handle, int node, int x, int y)
    {
    if (!UX_NODE_OK(handle, node)) return;
    UXIosScrollRec* r = &gScroll[handle][node];
    if (!r->doc || !gTouch || !gContentUd[handle])
        return;
    CGPoint d = [(UIView*)r->doc convertPoint:CGPointMake(x, y) fromView:gWin[handle]];
    CGPoint p = [(UIView*)r->doc convertPoint:d toView:gDraw[handle]]; /* as the document's touch does */
    for (int phase = 0; phase <= 2; phase += 2)
        gTouch(gContentUd[handle], phase, (int)p.x, (int)p.y);
    }

// The toolbar: a real UIToolbar of UIBarButtonItems.  A UXToolbar's items map one to one: a button
// (by its label), a fixed space, a FLEXIBLE space (UIKit's own), a separator (a narrow fixed space;
// a UIToolbar draws no rules).  A tap reports the item's tag through the value callback, which the
// driver hands to applyNativeItemClick.
@interface UXBarItem : UIBarButtonItem
@property(nonatomic) int uxHandle, uxNode, uxTag;
@end
@implementation UXBarItem
@end
@interface UXBarTarget : NSObject
@end
static UXBarTarget* gBarTarget;
@implementation UXBarTarget
- (void)tapped:(UXBarItem*)item
    {
    if (gValueChanged)
        gValueChanged(item.uxHandle, item.uxNode, item.uxTag);
    }
@end
void ux_ios_make_toolbar(int handle, int node, int x, int y, int w, int h)
    {
    if (!UX_NODE_OK(handle, node)) return;
    UIToolbar* t = [[UIToolbar alloc] initWithFrame:CGRectMake(x, y, w, h)];
    t.items = @[];
    [gWin[handle] addSubview:t];
    gCtl[handle][node] = t;
    }
/* type: 0 an item, 1 a fixed space, 2 a flexible space, 3 a separator (UXTB_*) */
void ux_ios_toolbar_add(int handle, int node, int type, const char* label, int tag)
    {
    if (!UX_NODE_OK(handle, node)) return;
    UIView* c = gCtl[handle][node];
    if (![c isKindOfClass:UIToolbar.class])
        return;
    if (!gBarTarget)
        gBarTarget = [UXBarTarget new];
    UIBarButtonItem* it = nil;
    if (type == 0)
        {
        UXBarItem* b = [[UXBarItem alloc] initWithTitle:@(label ? label : "") style:UIBarButtonItemStylePlain
                                                 target:gBarTarget action:@selector(tapped:)];
        b.uxHandle = handle;
        b.uxNode = node;
        b.uxTag = tag;
        it = b;
        }
    else if (type == 2)
        it = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil];
    else
        {
        it = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFixedSpace target:nil action:nil];
        it.width = type == 1 ? 12 : 4;
        }
    UIToolbar* t = (UIToolbar*)c;
    t.items = [t.items arrayByAddingObject:it];
    }
/* Grey out (on 0) or enable the bar item with this tag (UXToolbar.setItemEnabled). */
void ux_ios_toolbar_set_enabled(int handle, int node, int tag, int on)
    {
    if (!UX_NODE_OK(handle, node)) return;
    UIView* c = gCtl[handle][node];
    if (![c isKindOfClass:UIToolbar.class])
        return;
    for (UIBarButtonItem* it in ((UIToolbar*)c).items)
        if ([it isKindOfClass:UXBarItem.class] && ((UXBarItem*)it).uxTag == tag)
            it.enabled = on ? YES : NO;
    }
/* For tests: 1 if the bar item with this tag is enabled, 0 if greyed out, -1 if none. */
int ux_ios_test_toolbar_item_enabled(int handle, int node, int tag)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    UIView* c = gCtl[handle][node];
    if (![c isKindOfClass:UIToolbar.class])
        return -1;
    for (UIBarButtonItem* it in ((UIToolbar*)c).items)
        if ([it isKindOfClass:UXBarItem.class] && ((UXBarItem*)it).uxTag == tag)
            return it.enabled ? 1 : 0;
    return -1;
    }
/* A search item (UXTB_SEARCH): a UISearchBar (minimal style) as the bar item's view, its delegate
   reporting each edit and the Search key to the toolbar by tag.  Text the app sets is not reported
   (UIKit calls the delegate for the user's edits only). */
typedef void (*ux_tb_search_fn)(int handle, int node, int tag, const char* text);
typedef void (*ux_tb_submit_fn)(int handle, int node, int tag);
static ux_tb_search_fn gTbSearchChanged;
static ux_tb_submit_fn gTbSearchSubmitted;
static NSMutableDictionary* gTbSearchBars; /* "handle/tag" -> UISearchBar */
void ux_ios_set_toolbar_search_hooks(void* changed, void* submitted)
    {
    gTbSearchChanged = (ux_tb_search_fn)changed;
    gTbSearchSubmitted = (ux_tb_submit_fn)submitted;
    }
@interface UXSearchBar : UISearchBar
@property(nonatomic) int uxHandle, uxNode, uxTag;
@end
@implementation UXSearchBar
@end
@interface UXSearchTarget : NSObject <UISearchBarDelegate>
@end
static UXSearchTarget* gSearchTarget;
@implementation UXSearchTarget
- (void)searchBar:(UISearchBar*)sb textDidChange:(NSString*)text
    {
    UXSearchBar* b = (UXSearchBar*)sb;
    if (gTbSearchChanged)
        gTbSearchChanged(b.uxHandle, b.uxNode, b.uxTag, text ? text.UTF8String : "");
    }
- (void)searchBarSearchButtonClicked:(UISearchBar*)sb
    {
    UXSearchBar* b = (UXSearchBar*)sb;
    if (gTbSearchSubmitted)
        gTbSearchSubmitted(b.uxHandle, b.uxNode, b.uxTag);
    [sb resignFirstResponder];
    }
@end
void ux_ios_toolbar_add_search(int handle, int node, int tag, const char* prompt, int width)
    {
    if (!UX_NODE_OK(handle, node)) return;
    UIView* c = gCtl[handle][node];
    if (![c isKindOfClass:UIToolbar.class])
        return;
    if (!gSearchTarget)
        gSearchTarget = [UXSearchTarget new];
    UXSearchBar* sb = [[UXSearchBar alloc] initWithFrame:CGRectMake(0, 0, width > 0 ? width : 200, 36)];
    sb.searchBarStyle = UISearchBarStyleMinimal;
    sb.placeholder = @(prompt ? prompt : "");
    sb.uxHandle = handle;
    sb.uxNode = node;
    sb.uxTag = tag;
    sb.delegate = gSearchTarget;
    UIBarButtonItem* it = [[UIBarButtonItem alloc] initWithCustomView:sb];
    if (!gTbSearchBars)
        gTbSearchBars = [NSMutableDictionary dictionary];
    gTbSearchBars[[NSString stringWithFormat:@"%d/%d", handle, tag]] = sb;
    UIToolbar* t = (UIToolbar*)c;
    t.items = [t.items arrayByAddingObject:it];
    }
void ux_ios_toolbar_search_set(int handle, int node, int tag, const char* text)
    {
    if (!UX_NODE_OK(handle, node)) return;
    (void)node;
    UISearchBar* sb = gTbSearchBars[[NSString stringWithFormat:@"%d/%d", handle, tag]];
    sb.text = @(text ? text : "");
    }
/* The keyboard in a toolbar search bar (the soft keyboard up), its text selected so typing replaces it. */
int ux_ios_toolbar_search_focus(int handle, int node, int tag)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    (void)node;
    UISearchBar* sb = gTbSearchBars[[NSString stringWithFormat:@"%d/%d", handle, tag]];
    if (!sb)
        return 0;
    [sb becomeFirstResponder];
    if (@available(iOS 13.0, *))
        [sb.searchTextField selectAll:nil];
    return 1;
    }
/* tests: text typed into the search bar's own field, through its text input (the selection replaced) */
void ux_ios_test_toolbar_search_insert(int handle, int tag, const char* text)
    {
    UISearchBar* sb = gTbSearchBars[[NSString stringWithFormat:@"%d/%d", handle, tag]];
    if (!sb)
        return;
    if (@available(iOS 13.0, *))
        {
        [sb.searchTextField insertText:@(text ? text : "")];
        [sb.searchTextField sendActionsForControlEvents:UIControlEventEditingChanged];
        }
    }
int ux_ios_toolbar_search_has_focus(int handle, int node, int tag)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    (void)node;
    UISearchBar* sb = gTbSearchBars[[NSString stringWithFormat:@"%d/%d", handle, tag]];
    if (!sb)
        return 0;
    if (@available(iOS 13.0, *))
        return sb.searchTextField.isFirstResponder ? 1 : 0;
    return sb.isFirstResponder ? 1 : 0;
    }
/* tests: a search bar as "class|placeholder|text", and the user typing into it or pressing Search */
int ux_ios_test_toolbar_search(int handle, int tag, char* out, int cap)
    {
    if (cap > 0)
        out[0] = 0;
    UISearchBar* sb = gTbSearchBars[[NSString stringWithFormat:@"%d/%d", handle, tag]];
    if (!sb)
        return 0;
    snprintf(out, (size_t)cap, "%s|%s|%s", [sb.superview isKindOfClass:UIToolbar.class] || sb.window ? "UISearchBar" : "detached",
             sb.placeholder.UTF8String ?: "", sb.text.UTF8String ?: "");
    return 1;
    }
void ux_ios_test_toolbar_search_type(int handle, int tag, const char* text, int submit)
    {
    UISearchBar* sb = gTbSearchBars[[NSString stringWithFormat:@"%d/%d", handle, tag]];
    if (!sb)
        return;
    if (submit)
        {
        [sb.delegate searchBarSearchButtonClicked:sb];
        return;
        }
    sb.text = @(text ? text : "");
    [sb.delegate searchBar:sb textDidChange:sb.text];
    }
/* tests: the toolbar's items, an item's title, and a tap on it as UIKit sends one */
int ux_ios_test_toolbar_count(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    UIView* c = gCtl[handle][node];
    return [c isKindOfClass:UIToolbar.class] ? (int)((UIToolbar*)c).items.count : -1;
    }
int ux_ios_test_toolbar_title_is(int handle, int node, int i, const char* want)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    UIView* c = gCtl[handle][node];
    if (![c isKindOfClass:UIToolbar.class] || i < 0 || i >= (int)((UIToolbar*)c).items.count)
        return 0;
    NSString* t = ((UIToolbar*)c).items[i].title;
    return [t ?: @"" isEqualToString:@(want ? want : "")] ? 1 : 0;
    }
int ux_ios_test_toolbar_is_flexible(int handle, int node, int i)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    UIView* c = gCtl[handle][node];
    if (![c isKindOfClass:UIToolbar.class] || i < 0 || i >= (int)((UIToolbar*)c).items.count)
        return 0;
    UIBarButtonItem* it = ((UIToolbar*)c).items[i];
    return !it.title && !it.action && it.width == 0 ? 1 : 0;
    }
void ux_ios_test_toolbar_tap(int handle, int node, int i)
    {
    if (!UX_NODE_OK(handle, node)) return;
    UIView* c = gCtl[handle][node];
    if (![c isKindOfClass:UIToolbar.class] || i < 0 || i >= (int)((UIToolbar*)c).items.count)
        return;
    UIBarButtonItem* it = ((UIToolbar*)c).items[i];
    [[UIApplication sharedApplication] sendAction:it.action to:it.target from:it forEvent:nil];
    }

// The native text field: real UITextField, real keyboard, real selection.
// Every edit syncs the app's buffer FIRST, then reports through the field
// hook — so the neutral UXTextField's text() is already truthful when its
// onChange fires (the mac shim's contract, verbatim).
typedef void (*ux_field_fn)(int handle, int node);
static ux_field_fn gFieldChanged;
void ux_ios_set_field_hooks(void* fn)
    {
    gFieldChanged = (ux_field_fn)fn;
    }
// ...and the other announcement: Return.  UIControlEventEditingDidEndOnExit is that key alone
// (the Return/done key ending editing), so no movement test is needed.
static ux_field_fn gFieldSubmit;
void ux_ios_set_field_submit_hooks(void* fn)
    {
    gFieldSubmit = (ux_field_fn)fn;
    }
// ...and its editing ending, however (UIControlEventEditingDidEnd: another field tapped, the keyboard
// dismissed, Return too): the neutral onEndEditing.
static ux_field_fn gFieldEnded;
void ux_ios_set_field_end_hooks(void* fn)
    {
    gFieldEnded = (ux_field_fn)fn;
    }
// ...and its editing beginning (UIControlEventEditingDidBegin: a tap into it): the window's first
// responder follows.
static ux_field_fn gFieldBegan;
void ux_ios_set_field_begin_hooks(void* fn)
    {
    gFieldBegan = (ux_field_fn)fn;
    }
static char* gFieldBuf[UXIOS_MAXW * UXIOS_MAXN];
static int gFieldCap[UXIOS_MAXW * UXIOS_MAXN];
// Up, Down, Escape (a hardware keyboard) and Backspace at the start (either keyboard), offered to the
// neutral field first (UXTextField.setOnKey): nonzero when its owner took the key.
typedef int (*ux_field_key_fn)(int handle, int node, int key);
static ux_field_key_fn gFieldKey;
void ux_ios_set_field_key_hooks(void* fn)
    {
    gFieldKey = (ux_field_key_fn)fn;
    }
@interface UXNativeField : UITextField
- (BOOL)uxFieldKey:(int)k;
@end
@implementation UXNativeField
- (void)copy:(id)sender
    {
    if (!ios_priv_copy(self, self.isEnabled, self.isSecureTextEntry, 0))
        [super copy:sender];
    }
- (void)cut:(id)sender
    {
    if (!ios_priv_copy(self, self.isEnabled, self.isSecureTextEntry, 1))
        [super cut:sender];
    }
- (void)paste:(id)sender
    {
    if (!ios_priv_paste(self, self.isEnabled))
        [super paste:sender];
    }
- (BOOL)canPerformAction:(SEL)action withSender:(id)sender
    {
    int ok = 0;
    if (ios_priv_can(action, &ok))
        return ok && self.isEnabled ? YES : NO;
    return [super canPerformAction:action withSender:sender];
    }
- (BOOL)uxFieldKey:(int)k
    {
    return gFieldKey && gFieldKey(UXI_TAG_H(self.tag), UXI_TAG_N(self.tag), k) ? YES : NO;
    }
- (void)deleteBackward
    {
    UITextRange* r = self.selectedTextRange;
    if (r && r.isEmpty && [self offsetFromPosition:self.beginningOfDocument toPosition:r.start] == 0 && [self uxFieldKey:4])
        return; // the owner took it (a token removed): the field does nothing
    [super deleteBackward];
    }
- (void)pressesBegan:(NSSet<UIPress*>*)presses withEvent:(UIPressesEvent*)event
    {
    if (@available(iOS 13.4, *))
        {
        UIPress* p = presses.anyObject;
        if (presses.count == 1 && p.key && (p.key.modifierFlags & (UIKeyModifierCommand | UIKeyModifierControl | UIKeyModifierAlternate)) == 0)
            {
            long c = (long)p.key.keyCode;
            int k = c == 0x52 ? 1 : c == 0x51 ? 2 : c == 0x29 ? 3 : 0; // Up, Down, Escape
            if (c == 0x2B) // Tab, and Shift-Tab: before the focus moves
                k = (p.key.modifierFlags & UIKeyModifierShift) ? 6 : 5;
            if (k && [self uxFieldKey:k])
                return;
            }
        }
    [super pressesBegan:presses withEvent:event];
    }
@end
// For tests: a key at the field at node as the field takes it (1 Up, 2 Down, 3 Escape by its handler; 4
// Backspace through deleteBackward); 1 when the owner took it.
int ux_ios_test_field_key(int handle, int node, int k)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    UIView* v = gCtl[handle][node];
    if (![v isKindOfClass:UXNativeField.class])
        return 0;
    UXNativeField* f = (UXNativeField*)v;
    if (k == 4)
        {
        NSString* before = f.text ?: @"";
        UITextRange* r = f.selectedTextRange;
        BOOL atStart = r && r.isEmpty && [f offsetFromPosition:f.beginningOfDocument toPosition:r.start] == 0;
        [f deleteBackward];
        return atStart && [f.text ?: @"" isEqualToString:before] ? 1 : 0;
        }
    return [f uxFieldKey:k] ? 1 : 0;
    }

@interface UXFieldTarget : NSObject
@end
static UXFieldTarget* gFieldTarget;
static int gFieldQuiet; // a replace in progress: its one change is announced after
@implementation UXFieldTarget
- (void)edited:(UITextField*)tf
    {
    if (gFieldQuiet)
        return;
    int handle = UXI_TAG_H(tf.tag), node = UXI_TAG_N(tf.tag);
    char* buf = gFieldBuf[handle * UXIOS_MAXN + node];
    int cap = gFieldCap[handle * UXIOS_MAXN + node];
    if (buf && cap > 0)
        {
        const char* t = tf.text.UTF8String ?: "";
        strlcpy(buf, t, cap);
        }
    if (gFieldChanged)
        gFieldChanged(handle, node);
    }
- (void)began:(UITextField*)tf
    {
    int handle = UXI_TAG_H(tf.tag), node = UXI_TAG_N(tf.tag);
    if (gFieldBegan)
        gFieldBegan(handle, node);
    }
- (void)ended:(UITextField*)tf
    {
    int handle = UXI_TAG_H(tf.tag), node = UXI_TAG_N(tf.tag);
    if (gFieldEnded)
        gFieldEnded(handle, node);
    }
- (void)submitted:(UITextField*)tf
    {
    int handle = UXI_TAG_H(tf.tag), node = UXI_TAG_N(tf.tag);
    // The text is synced by the editing-changed path per keystroke; this is the Return alone.
    if (gFieldSubmit)
        gFieldSubmit(handle, node);
    }
@end
/* A field's selection (UXTextField.selectionStart) in code points, while it is first responder (a
 * UITextField has no selected range otherwise): its positions count UTF-16 units. */
static UXNativeField* ios_field_editing(int handle, int node)
    {
    if (handle <= 0 || handle >= UXIOS_MAXW || node < 0 || node >= UXIOS_MAXN)
        return nil;
    UIView* v = gCtl[handle][node];
    if (![v isKindOfClass:UXNativeField.class] || !v.isFirstResponder)
        return nil;
    return (UXNativeField*)v;
    }
static NSInteger ios_field_cp_of(NSString* s, NSInteger u)
    {
    NSInteger n = 0, len = (NSInteger)s.length;
    for (NSInteger i = 0; i < u && i < len; i++)
        {
        unichar c = [s characterAtIndex:(NSUInteger)i];
        if (c < 0xDC00 || c >= 0xE000)
            n++;
        }
    return n;
    }
static NSInteger ios_field_u16_of(NSString* s, NSInteger cp)
    {
    NSInteger i = 0, n = 0, len = (NSInteger)s.length;
    while (i < len && n < cp)
        {
        unichar c = [s characterAtIndex:(NSUInteger)i];
        i += (c >= 0xD800 && c < 0xDC00) ? 2 : 1;
        n++;
        }
    return i > len ? len : i;
    }
int ux_ios_field_get_selection(int handle, int node, int* start, int* length)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    UXNativeField* f = ios_field_editing(handle, node);
    UITextRange* r = f ? f.selectedTextRange : nil;
    if (!r)
        return 0;
    NSString* s = f.text ?: @"";
    NSInteger a = ios_field_cp_of(s, [f offsetFromPosition:f.beginningOfDocument toPosition:r.start]);
    *start = (int)a;
    *length = (int)(ios_field_cp_of(s, [f offsetFromPosition:f.beginningOfDocument toPosition:r.end]) - a);
    return 1;
    }
int ux_ios_field_set_selection(int handle, int node, int start, int length)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    UXNativeField* f = ios_field_editing(handle, node);
    if (!f)
        return 0;
    NSString* s = f.text ?: @"";
    UITextPosition* a = [f positionFromPosition:f.beginningOfDocument offset:ios_field_u16_of(s, start)];
    UITextPosition* b = [f positionFromPosition:f.beginningOfDocument offset:ios_field_u16_of(s, start + length)];
    if (!a || !b)
        return 0;
    f.selectedTextRange = [f textRangeFromPosition:a toPosition:b];
    return 1;
    }
/* Typed over the selection through the field's own text input (undoable), its change announced once. */
int ux_ios_field_replace_selection(int handle, int node, const char* text)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    UXNativeField* f = ios_field_editing(handle, node);
    UITextRange* r = f ? f.selectedTextRange : nil;
    if (!r)
        return 0;
    gFieldQuiet = 1;
    [f replaceRange:r withText:[NSString stringWithUTF8String:(text ? text : "")] ?: @""];
    gFieldQuiet = 0;
    [gFieldTarget edited:f];
    return 1;
    }
/* For tests: the caret one character left, where the Left key puts it. */
int ux_ios_test_field_left(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    UXNativeField* f = ios_field_editing(handle, node);
    UITextRange* r = f ? f.selectedTextRange : nil;
    if (!r)
        return 0;
    UITextPosition* p = [f positionFromPosition:r.start offset:-1] ?: f.beginningOfDocument;
    f.selectedTextRange = [f textRangeFromPosition:p toPosition:p];
    return 1;
    }
/* For tests: a node's native control's frame in its window, in points (x, y, w, h); 0 if it has none. */
int ux_ios_test_control_frame(int handle, int node, int* out)
    {
    if (handle <= 0 || handle >= UXIOS_MAXW || node < 0 || node >= UXIOS_MAXN || !gCtl[handle][node])
        return 0;
    UIView* v = gCtl[handle][node];
    CGRect r = v.window ? [v convertRect:v.bounds toView:v.window] : v.frame;
    out[0] = (int)lround(r.origin.x);
    out[1] = (int)lround(r.origin.y);
    out[2] = (int)lround(r.size.width);
    out[3] = (int)lround(r.size.height);
    return 1;
    }
/* For tests: a node's control made first responder (1 if it took it). */
/* A native field made the toolkit's first responder from code: UIKit's first responder too (the keyboard
 * up), unless it is already. */
void ux_ios_field_focus(int handle, int node)
    {
    if (handle <= 0 || handle >= UXIOS_MAXW || node < 0 || node >= UXIOS_MAXN || !gCtl[handle][node])
        return;
    UIView* v = gCtl[handle][node];
    if ([v isKindOfClass:UITextField.class] && !v.isFirstResponder)
        [v becomeFirstResponder];
    }
// Tests: whether a node's native control has the platform's keyboard focus now.
int ux_ios_test_has_focus(int handle, int node)
    {
    if (handle < 0 || handle >= UXIOS_MAXW || node < 0 || node >= UXIOS_MAXN)
        return 0;
    UIView* v = gCtl[handle][node];
    return v && v.isFirstResponder ? 1 : 0;
    }
int ux_ios_test_focus(int handle, int node)
    {
    if (handle <= 0 || handle >= UXIOS_MAXW || node < 0 || node >= UXIOS_MAXN || !gCtl[handle][node])
        return 0;
    return [gCtl[handle][node] becomeFirstResponder] ? 1 : 0;
    }
/* A read-only field (UXTextField.setEditable(false)): a delegate refuses every change while it is, and
 * an empty input view keeps the keyboard away; the text still selects, and its menu still copies. */
static unsigned char gFieldReadOnly[UXIOS_MAXW * UXIOS_MAXN];
@interface UXFieldGuard : NSObject <UITextFieldDelegate>
@end
@implementation UXFieldGuard
- (BOOL)textField:(UITextField*)tf shouldChangeCharactersInRange:(NSRange)range replacementString:(NSString*)s
    {
    int h = UXI_TAG_H(tf.tag), n = UXI_TAG_N(tf.tag);
    return !(h > 0 && h < UXIOS_MAXW && n < UXIOS_MAXN && gFieldReadOnly[h * UXIOS_MAXN + n]);
    }
@end
static UXFieldGuard* gFieldGuard;
void ux_ios_set_field_editable(int handle, int node, int on)
    {
    if (handle <= 0 || handle >= UXIOS_MAXW || node < 0 || node >= UXIOS_MAXN)
        return;
    UIView* v = gCtl[handle][node];
    if (![v isKindOfClass:UITextField.class])
        return;
    UITextField* tf = (UITextField*)v;
    unsigned char ro = on ? 0 : 1;
    if (gFieldReadOnly[handle * UXIOS_MAXN + node] == ro)
        return;
    gFieldReadOnly[handle * UXIOS_MAXN + node] = ro;
    tf.inputView = ro ? [[UIView alloc] initWithFrame:CGRectZero] : nil;
    if (tf.isFirstResponder)
        [tf reloadInputViews];
    }
/* For tests: 1 selectable (a copyable label, or any field), 2 editable (a field); -1 for neither there.
 * And whether the field takes a typed change (the delegate's answer). */
int ux_ios_test_text_flags(int handle, int node)
    {
    if (handle <= 0 || handle >= UXIOS_MAXW || node < 0 || node >= UXIOS_MAXN)
        return -1;
    UIView* v = gCtl[handle][node];
    if ([v isKindOfClass:[UXCopyLabel class]])
        return ((UXCopyLabel*)v).copyable ? 1 : 0;
    if ([v isKindOfClass:UITextField.class])
        return 1 | (gFieldReadOnly[handle * UXIOS_MAXN + node] ? 0 : 2);
    return -1;
    }
int ux_ios_test_field_takes_typing(int handle, int node)
    {
    UIView* v = (handle > 0 && handle < UXIOS_MAXW && node >= 0 && node < UXIOS_MAXN) ? gCtl[handle][node] : nil;
    if (![v isKindOfClass:UITextField.class])
        return -1;
    UITextField* tf = (UITextField*)v;
    return [tf.delegate textField:tf shouldChangeCharactersInRange:NSMakeRange(0, 0) replacementString:@"x"] ? 1 : 0;
    }
void ux_ios_make_field(int handle, int node, int x, int y, int w, int h,
                       char* buf, int cap, int secure)
    {
    UITextField* tf = [[UXNativeField alloc] initWithFrame:CGRectMake(x, y, w, h)];
    tf.borderStyle = UITextBorderStyleRoundedRect;
    tf.font = [UIFont systemFontOfSize:14];
    tf.secureTextEntry = secure != 0;
    if (buf)
        tf.text = [NSString stringWithUTF8String:buf];
    tf.tag = UXI_TAG(handle, node);
    gFieldBuf[handle * UXIOS_MAXN + node] = buf;
    gFieldCap[handle * UXIOS_MAXN + node] = cap;
    if (!gFieldTarget)
        gFieldTarget = [UXFieldTarget new];
    [tf addTarget:gFieldTarget
                  action:@selector(edited:)
        forControlEvents:UIControlEventEditingChanged];
    [tf addTarget:gFieldTarget
                  action:@selector(submitted:)
        forControlEvents:UIControlEventEditingDidEndOnExit];
    [tf addTarget:gFieldTarget action:@selector(ended:) forControlEvents:UIControlEventEditingDidEnd];
    [tf addTarget:gFieldTarget action:@selector(began:) forControlEvents:UIControlEventEditingDidBegin];
    if (!gFieldGuard)
        gFieldGuard = [UXFieldGuard new];
    tf.delegate = gFieldGuard; /* refuses changes while read-only */
    gFieldReadOnly[handle * UXIOS_MAXN + node] = 0;
    [gWin[handle] addSubview:tf];
    gCtl[handle][node] = tf;
    }
/* The app's text into the field now (UXTextField.setText); setting .text reports no edit.  1 when what it
 * shows changed, 2 when it already showed it. */
int ux_ios_field_set_text(int handle, int node, const char* text)
    {
    if (handle < 0 || handle >= UXIOS_MAXW || node < 0 || node >= UXIOS_MAXN)
        return 0;
    UIView* c = gCtl[handle][node];
    if (![c isKindOfClass:UITextField.class])
        return 0;
    NSString* want = [NSString stringWithUTF8String:text ? text : ""];
    if ([((UITextField*)c).text isEqualToString:want])
        return 2;
    ((UITextField*)c).text = want;
    return 1;
    }
void ux_ios_update_field(int handle, int node)
    {
    UIView* c = gCtl[handle][node];
    char* buf = gFieldBuf[handle * UXIOS_MAXN + node];
    if ([c isKindOfClass:UITextField.class] && buf)
        ((UITextField*)c).text = [NSString stringWithUTF8String:buf];
    }

// The popup: a UIButton whose UIMenu is the item list (the iOS pull-down
// idiom, 14+).  Each pick reports through the value seam with its index.
static NSMutableArray* gPopupItems[UXIOS_MAXW * UXIOS_MAXN];
static void popupRebuild(UIButton* b, int handle, int node, int selected)
    {
    NSMutableArray* items = gPopupItems[handle * UXIOS_MAXN + node];
    NSMutableArray* actions = [NSMutableArray array];
    for (int i = 0; i < (int)items.count; i++)
        {
        UIAction* a = [UIAction actionWithTitle:items[i]
                                          image:nil
                                     identifier:nil
                                        handler:^(UIAction* act) {
                                          if (gValueChanged)
                                              gValueChanged(handle, node, i);
                                        }];
        if (i == selected)
            a.state = UIMenuElementStateOn;
        [actions addObject:a];
        }
    /* UIKit throws when a button that selects from its menu is given an empty one: with no items (a
     * popup cleared before it is filled again) the menu is only a menu */
    BOOL any = actions.count > 0;
    if (@available(iOS 15.0, *))
        if (!any)
            b.changesSelectionAsPrimaryAction = NO;
    b.menu = [UIMenu menuWithChildren:actions];
    b.showsMenuAsPrimaryAction = YES;
    if (@available(iOS 15.0, *))
        if (any)
            b.changesSelectionAsPrimaryAction = YES;
    if (selected >= 0 && selected < (int)items.count)
        [b setTitle:items[selected] forState:UIControlStateNormal];
    }
void ux_ios_make_popup(int handle, int node, int x, int y, int w, int h)
    {
    if (!UX_NODE_OK(handle, node)) return;
    UIButton* b = [UIButton buttonWithType:UIButtonTypeSystem];
    if (@available(iOS 15.0, *))
        {
        // GRAY, not tinted: the platform's pull-down idiom is the neutral
        // capsule with tinted text — the tinted wash read as a highlighted state
        UIButtonConfiguration* cfg = [UIButtonConfiguration grayButtonConfiguration];
        // one line, its tail cut with an ellipsis where the popup is narrow: a configuration's title
        // wraps by default, a narrow popup's word for word and then letter by letter down the button
        cfg.titleLineBreakMode = NSLineBreakByTruncatingTail;
        b.configuration = cfg;
        }
    b.titleLabel.numberOfLines = 1;
    b.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    b.frame = CGRectMake(x, y, w, h);
    b.tag = UXI_TAG(handle, node);
    gPopupItems[handle * UXIOS_MAXN + node] = [NSMutableArray array];
    [gWin[handle] addSubview:b];
    gCtl[handle][node] = b;
    }
void ux_ios_popup_add_item(int handle, int node, const char* title)
    {
    [gPopupItems[handle * UXIOS_MAXN + node] addObject:[NSString stringWithUTF8String:title]];
    popupRebuild((UIButton*)gCtl[handle][node], handle, node, -1);
    }
void ux_ios_popup_clear(int handle, int node)
    {
    [gPopupItems[handle * UXIOS_MAXN + node] removeAllObjects];
    popupRebuild((UIButton*)gCtl[handle][node], handle, node, -1);
    }
/* A native field's placeholder: the grey prompt UITextField shows while its text is empty. */
void ux_ios_set_field_placeholder(int handle, int node, const char* text)
    {
    if (!UX_NODE_OK(handle, node)) return;
    UITextField* f = (UITextField*)gCtl[handle][node];
    if (!f || ![f isKindOfClass:UITextField.class])
        return;
    f.placeholder = text && text[0] ? [NSString stringWithUTF8String:text] : nil;
    }
/* For tests: the title a native popup shows ("" for none; -1: no popup at the node). */
int ux_ios_test_popup_title(int handle, int node, char* out, int cap)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    UIButton* b = (UIButton*)gCtl[handle][node];
    if (cap > 0)
        out[0] = 0;
    if (!b || ![b isKindOfClass:UIButton.class])
        return -1;
    [b layoutIfNeeded];
    NSString* t = b.titleLabel.text;
    if (@available(iOS 15.0, *))
        if (b.configuration && b.configuration.title.length > 0)
            t = b.configuration.title;
    if (t.length == 0)
        t = [b titleForState:UIControlStateNormal];
    if (t)
        snprintf(out, cap, "%s", t.UTF8String);
    return 0;
    }
/* For tests: a native text field's placeholder ("" for none; -1: no field at the node). */
int ux_ios_test_field_placeholder(int handle, int node, char* out, int cap)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    UITextField* f = (UITextField*)gCtl[handle][node];
    if (cap > 0)
        out[0] = 0;
    if (!f || ![f isKindOfClass:UITextField.class])
        return -1;
    if (f.placeholder)
        snprintf(out, cap, "%s", f.placeholder.UTF8String);
    return 0;
    }
/* For tests: a native popup's item count (-1: none at the node). */
int ux_ios_test_popup_count(int handle, int node)
    {
    NSMutableArray* items = gPopupItems[handle * UXIOS_MAXN + node];
    return gCtl[handle][node] && items ? (int)[items count] : -1;
    }
void ux_ios_popup_select(int handle, int node, int i)
    {
    if (!UX_NODE_OK(handle, node)) return;
    popupRebuild((UIButton*)gCtl[handle][node], handle, node, i);
    }

// Tests: a full native tap at window-local (x, y) — the control under the point
// fires through the REAL target-action machinery (a UIButton fires on touch-up).
void ux_ios_post_click(int handle, int x, int y)
    {
    UIView* v = gWin[handle];
    if (!v)
        return;
    for (int n = 0; n < UXIOS_MAXN; n++)
        {
        UIView* c = gCtl[handle][n];
        if (c && !c.hidden && CGRectContainsPoint(c.frame, CGPointMake(x, y)))
            {
            if ([c isKindOfClass:UIButton.class])
                [(UIButton*)c sendActionsForControlEvents:UIControlEventTouchUpInside];
            // a text field or text view takes the keyboard, as a finger's tap gives it: its delegate
            // hears it began editing, which is how a real tap reaches the toolkit
            else if ([c isKindOfClass:UITextField.class] || [c isKindOfClass:UITextView.class])
                [c becomeFirstResponder];
            return;
            }
        }
    }

// Tests: schedule a native tap through the main loop — the ios-loop gate's
// self-injection, same discipline as the spike's three timed taps.
void ux_ios_test_tap_later(int handle, int x, int y, int ms)
    {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)ms * NSEC_PER_MSEC),
                   dispatch_get_main_queue(), ^{
                     ux_ios_post_click(handle, x, y);
                   });
    }
// Tests: a watchdog so a wedged run FAILS rather than hangs.
/* Off the main thread, so a test wedged ON it (a nested run loop that never ends, a deadlock) is
 * still ended: a watchdog on the main queue would wait behind the very block that wedged. */
void ux_ios_test_watchdog(int ms, int rc)
    {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)ms * NSEC_PER_MSEC),
                   dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
                     fprintf(stderr, "watchdog: the test did not finish in %d ms\n", ms);
                     _exit(rc);
                   });
    }

// ── drawing ops (the CGContext of the draw in flight) ───────────────────────
static void setRGB(int r, int g, int b)
    {
    CGContextSetRGBFillColor(gCtx, r / 255.0, g / 255.0, b / 255.0, 1.0);
    }
/* alpha is the straight 0..255 value; CoreGraphics blends every fill and stroke source-over,
   so a translucent primitive composites with what is under it.  a == 255 is the opaque case. */
static void setRGBA(int r, int g, int b, int a)
    {
    CGContextSetRGBFillColor(gCtx, r / 255.0, g / 255.0, b / 255.0, a / 255.0);
    }
/* Offscreen drawing (UXView.renderAt): gCtx (and UIKit's current context, which its text draws into)
 * becomes a flipped bitmap context of w x h, each view gets its own clip, and the end reads it back as
 * straight-alpha 0xAARRGGBB and puts the previous one back. */
static CGContextRef gOffCtx;
static CGContextRef gOffPrev;
static int gOffW, gOffH;
int ux_ios_offscreen_begin(int w, int h)
    {
    if (w <= 0 || h <= 0 || gOffCtx)
        return 0;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    gOffCtx = CGBitmapContextCreate(NULL, w, h, 8, w * 4, cs, kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(cs);
    if (!gOffCtx)
        return 0;
    CGContextClearRect(gOffCtx, CGRectMake(0, 0, w, h));
    CGContextTranslateCTM(gOffCtx, 0, h);
    CGContextScaleCTM(gOffCtx, 1, -1);
    gOffPrev = gCtx;
    gCtx = gOffCtx;
    gOffW = w;
    gOffH = h;
    UIGraphicsPushContext(gOffCtx);
    CGContextSaveGState(gOffCtx);
    return 1;
    }
void ux_ios_offscreen_clip(int x, int y, int w, int h)
    {
    if (!gOffCtx)
        return;
    CGContextRestoreGState(gOffCtx);
    CGContextSaveGState(gOffCtx);
    CGContextClipToRect(gOffCtx, CGRectMake(x, y, w, h));
    }
int ux_ios_offscreen_end(uint32_t* out)
    {
    if (!gOffCtx)
        return 0;
    CGContextRestoreGState(gOffCtx);
    UIGraphicsPopContext();
    gCtx = gOffPrev;
    gOffPrev = NULL;
    const unsigned char* data = CGBitmapContextGetData(gOffCtx);
    size_t stride = CGBitmapContextGetBytesPerRow(gOffCtx);
    for (int y = 0; y < gOffH; y++)
        for (int x = 0; x < gOffW; x++)
            {
            uint32_t p = *(const uint32_t*)(data + y * stride + x * 4); /* BGRA in memory = premultiplied ARGB words */
            unsigned a = (p >> 24) & 255, r = (p >> 16) & 255, g = (p >> 8) & 255, b = p & 255;
            if (a && a < 255)
                {
                r = r * 255 / a;
                g = g * 255 / a;
                b = b * 255 / a;
                }
            out[y * gOffW + x] = (a << 24) | (r << 16) | (g << 8) | b;
            }
    CGContextRelease(gOffCtx);
    gOffCtx = NULL;
    return 1;
    }
void ux_ios_fill(int x, int y, int w, int h, int r, int g, int b, int a)
    {
    if (!gCtx)
        return;
    setRGBA(r, g, b, a);
    CGContextFillRect(gCtx, CGRectMake(x, y, w, h));
    }
/* drawPixels: a bitmap region drawn into the draw in flight.  As on AppKit, the bitmap is wrapped in
 * a CGImage ONCE, cached by address, size and layout (an atlas is not re-wrapped per icon), and read
 * in place; new pixels drawn from the same buffer (a camera preview) are seen by a checksum of 64
 * sampled bytes, and the entry is wrapped again.  sRGB, straight alpha, top row first. */
#define IOS_PIXCACHE 8
static struct
    {
    const void* data;
    int w, h, format;
    unsigned sum;
    CGImageRef img;
    } gPixCache[IOS_PIXCACHE];
static int gPixNext = 0;
static unsigned ios_pixels_sum(const unsigned char* p, size_t n)
    {
    unsigned s = 2166136261u ^ (unsigned)n;
    size_t step = n > 64 ? n / 64 : 1;
    for (size_t i = 0; i < n; i += step)
        s = (s ^ p[i]) * 16777619u;
    if (n > 0)
        s = (s ^ p[n - 1]) * 16777619u;
    return s;
    }
static void ios_pixels_free(void* info, const void* data, size_t size)
    {
    (void)info;
    (void)size;
    free((void*)data);
    }
/* A pixel buffer is about to be freed (gUXPixelsGone): its entries go, so a new buffer at the same
 * address is wrapped afresh rather than matched by its sampled checksum. */
void ux_ios_pixels_gone(const void* data)
    {
    for (int i = 0; i < IOS_PIXCACHE; i++)
        if (gPixCache[i].img && gPixCache[i].data == data)
            {
            CGImageRelease(gPixCache[i].img);
            gPixCache[i].img = NULL;
            gPixCache[i].data = NULL;
            }
    }
static CGImageRef ios_pixels_image(const void* data, int w, int h, int format)
    {
    unsigned sum = ios_pixels_sum((const unsigned char*)data, (size_t)w * h * 4);
    for (int i = 0; i < IOS_PIXCACHE; i++)
        if (gPixCache[i].img && gPixCache[i].data == data && gPixCache[i].w == w && gPixCache[i].h == h
            && gPixCache[i].format == format)
            {
            if (gPixCache[i].sum == sum)
                return gPixCache[i].img;
            CGImageRelease(gPixCache[i].img); /* the same buffer with new pixels: wrapped again below */
            gPixCache[i].img = NULL;
            }
    /* The CGImage owns a copy of the pixels: Core Graphics may read them after the draw call
     * returns, and the caller is free to change or free its buffer (UXImage.dealloc). */
    size_t nbytes = (size_t)w * h * 4;
    void* copy = malloc(nbytes);
    if (!copy)
        return NULL;
    memcpy(copy, data, nbytes);
    CGDataProviderRef dp = CGDataProviderCreateWithData(NULL, copy, nbytes, ios_pixels_free);
    if (!dp)
        {
        free(copy);
        return NULL;
        }
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGBitmapInfo bi = format == 1 ? (kCGImageAlphaFirst | kCGBitmapByteOrder32Little)
                                  : (kCGImageAlphaLast | kCGBitmapByteOrderDefault);
    CGImageRef img = CGImageCreate(w, h, 8, 32, (size_t)w * 4, cs, bi, dp, NULL, true, kCGRenderingIntentDefault);
    CGDataProviderRelease(dp);
    CGColorSpaceRelease(cs);
    if (!img)
        return NULL;
    int k = gPixNext;
    gPixNext = (gPixNext + 1) % IOS_PIXCACHE;
    if (gPixCache[k].img)
        CGImageRelease(gPixCache[k].img);
    gPixCache[k].data = data;
    gPixCache[k].w = w;
    gPixCache[k].h = h;
    gPixCache[k].format = format;
    gPixCache[k].sum = sum;
    gPixCache[k].img = img;
    return img;
    }
void ux_ios_draw_pixels(const void* data, int w, int h, int format, int sx, int sy, int sw, int sh,
                        int dx, int dy, int dw, int dh, int alpha)
    {
    if (!gCtx || !data || w <= 0 || h <= 0 || sw <= 0 || sh <= 0 || dw <= 0 || dh <= 0 || alpha <= 0)
        return;
    CGImageRef img = ios_pixels_image(data, w, h, format);
    if (!img)
        return;
    CGImageRef part = CGImageCreateWithImageInRect(img, CGRectMake(sx, sy, sw, sh));
    if (!part)
        return;
    CGContextSaveGState(gCtx);
    CGContextSetAlpha(gCtx, alpha >= 255 ? 1.0 : alpha / 255.0);
    CGContextSetInterpolationQuality(gCtx, kCGInterpolationHigh);
    /* UIKit's context is y-down and an image is drawn y-up: flip it about its destination. */
    CGContextTranslateCTM(gCtx, dx, dy + dh);
    CGContextScaleCTM(gCtx, 1, -1);
    CGContextDrawImage(gCtx, CGRectMake(0, 0, dw, dh), part);
    CGContextRestoreGState(gCtx);
    CGImageRelease(part);
    }
/* CLEAR: erase the rect whatever is under it, so a compositing layer starts empty.  A source-over
   fill at alpha 0 would paint nothing instead of emptying. */
void ux_ios_clear(int x, int y, int w, int h)
    {
    if (!gCtx)
        return;
    CGContextClearRect(gCtx, CGRectMake(x, y, w, h));
    }
void ux_ios_tri(int x0, int y0, int x1, int y1, int x2, int y2, int r, int g, int b)
    {
    if (!gCtx)
        return;
    setRGB(r, g, b);
    CGContextBeginPath(gCtx);
    CGContextMoveToPoint(gCtx, x0, y0);
    CGContextAddLineToPoint(gCtx, x1, y1);
    CGContextAddLineToPoint(gCtx, x2, y2);
    CGContextClosePath(gCtx);
    CGContextFillPath(gCtx);
    }
void ux_ios_poly(short* xy, int n, int r, int g, int b, int a)
    {
    if (!gCtx || n < 3)
        return;
    setRGBA(r, g, b, a);
    CGContextBeginPath(gCtx);
    CGContextMoveToPoint(gCtx, xy[0], xy[1]);
    for (int i = 1; i < n; i++)
        CGContextAddLineToPoint(gCtx, xy[i * 2], xy[i * 2 + 1]);
    CGContextClosePath(gCtx);
    CGContextFillPath(gCtx);
    }
// The same polygon with sub-pixel vertices, in 1/16 px, so a flattened curve keeps its precision.
void ux_ios_poly_fx(int* xy, int n, int r, int g, int b, int a)
    {
    if (!gCtx || n < 3)
        return;
    setRGBA(r, g, b, a);
    CGContextBeginPath(gCtx);
    CGContextMoveToPoint(gCtx, xy[0] / 16.0, xy[1] / 16.0);
    for (int i = 1; i < n; i++)
        CGContextAddLineToPoint(gCtx, xy[i * 2] / 16.0, xy[i * 2 + 1] / 16.0);
    CGContextClosePath(gCtx);
    CGContextFillPath(gCtx);
    }
static void drawString(const char* s, int x, int y, int r, int g, int b, int a, UIFont* font)
    {
    NSString* t = [NSString stringWithUTF8String:s];
    [t drawAtPoint:CGPointMake(x, y)
        withAttributes:@{NSFontAttributeName : font,
                         NSForegroundColorAttributeName :
                             [UIColor colorWithRed:r / 255.0
                                             green:g / 255.0
                                              blue:b / 255.0
                                             alpha:a / 255.0]}];
    }
void ux_ios_text(const char* s, int x, int y, int r, int g, int b, int a, int size)
    {
    if (!gCtx)
        return;
    drawString(s, x, y, r, g, b, a, [UIFont systemFontOfSize:size > 0 ? size : 13]);
    }
void ux_ios_text_font(const char* s, int x, int y, int r, int g, int b,
                      const char* family, int size, int bold, int italic)
    {
    if (!gCtx)
        return;
    CGFloat pt = size > 0 ? size : 13;
    UIFont* f = family && family[0] ? [UIFont fontWithName:[NSString stringWithUTF8String:family] size:pt] : nil;
    if (!f)
        f = bold ? [UIFont boldSystemFontOfSize:pt] : [UIFont systemFontOfSize:pt];
    drawString(s, x, y, r, g, b, 255, f);
    }
/* A font at a numeric CSS weight, through a font descriptor's weight trait so a named family is
   honoured and a family without the exact weight resolves to the nearest it has. */
static UIFont* ios_weighted_font(const char* family, CGFloat pt, int weight, int italic)
    {
    CGFloat w; /* UIFontWeight* on the CSS 100..900 scale */
    if (weight <= 100)      w = UIFontWeightThin;
    else if (weight <= 300) w = UIFontWeightLight;
    else if (weight <= 400) w = UIFontWeightRegular;
    else if (weight <= 500) w = UIFontWeightMedium;
    else if (weight <= 600) w = UIFontWeightSemibold;
    else if (weight <= 700) w = UIFontWeightBold;
    else if (weight <= 800) w = UIFontWeightHeavy;
    else                    w = UIFontWeightBlack;
    /* no family: the system font at that weight itself (a weight trait added to its descriptor is not
       always honoured), so a label is measured in the face it is drawn in */
    UIFontDescriptor* d = (family && family[0])
        ? [[UIFontDescriptor fontDescriptorWithName:[NSString stringWithUTF8String:family] size:pt]
              fontDescriptorByAddingAttributes:@{UIFontDescriptorTraitsAttribute : @{UIFontWeightTrait : @(w)}}]
        : [UIFont systemFontOfSize:pt weight:w].fontDescriptor;
    if (italic)
        d = [d fontDescriptorWithSymbolicTraits:(d.symbolicTraits | UIFontDescriptorTraitItalic)];
    UIFont* f = [UIFont fontWithDescriptor:d size:pt];
    if (!f)
        f = [UIFont systemFontOfSize:pt weight:w];
    return f;
    }
void ux_ios_text_weight(const char* s, int x, int y, const char* family, int size,
                        int weight, int italic, int r, int g, int b, int a)
    {
    if (!gCtx)
        return;
    UIFont* f = ios_weighted_font(family, (CGFloat)(size > 0 ? size : 13), weight, italic);
    drawString(s, x, y, r, g, b, a, f);
    }
/* The width is in device points and may be fractional: CGContextSetLineWidth takes a CGFloat, so a
 * 1.536-pt border is exactly that.
 * dash/ndash/phase: the on/off run in device points and the offset into it (ndash 0 = solid); a
 * negative offset starts the run before its beginning, as lineDashOffset does. */
void ux_ios_stroke_path(int* ops, int n, double width, int startCap, int endCap, int join,
                        int* dash, int ndash, int phase, int r, int g, int b, int a)
    {
    if (!gCtx || n <= 0 || width <= 0.0)
        return;
    CGContextSetRGBStrokeColor(gCtx, r / 255.0, g / 255.0, b / 255.0, a / 255.0);
    CGContextSetLineWidth(gCtx, (CGFloat)width);
    /* join: 0 miter, 1 round, 2 bevel (UXJOIN_*) */
    CGContextSetLineJoin(gCtx, join == 0 ? kCGLineJoinMiter
                             : join == 2 ? kCGLineJoinBevel : kCGLineJoinRound);
    int cap = startCap > endCap ? startCap : endCap;
    CGContextSetLineCap(gCtx, cap == 1 ? kCGLineCapRound : (cap == 2 ? kCGLineCapSquare : kCGLineCapButt));
    if (ndash > 0)
        {
        CGFloat pat[8];
        int k = ndash > 8 ? 8 : ndash;
        for (int j = 0; j < k; j++)
            pat[j] = dash[j] > 0 ? (CGFloat)dash[j] : (CGFloat)1;
        CGContextSetLineDash(gCtx, (CGFloat)phase, pat, (size_t)k);
        }
    else
        {
        CGContextSetLineDash(gCtx, 0, NULL, 0);
        }
    CGContextBeginPath(gCtx);
    int i = 0, started = 0;
    CGFloat sx = 0, sy = 0;
    while (i < n)
        {
        int op = ops[i++];
        // MOVE
        if (op == 0 && i + 1 < n + 1)
            {
            sx = ops[i];
            sy = ops[i + 1];
            i += 2;
            CGContextMoveToPoint(gCtx, sx, sy);
            started = 1;
            }
        // LINE
        else if (op == 1 && i + 1 < n + 1)
            {
            if (!started)
                {
                sx = ops[i];
                sy = ops[i + 1];
                CGContextMoveToPoint(gCtx, sx, sy);
                started = 1;
                }
            else
                CGContextAddLineToPoint(gCtx, ops[i], ops[i + 1]);
            i += 2;
            }
        // CURVE
        else if (op == 2 && i + 5 < n + 1)
            {
            CGContextAddCurveToPoint(gCtx, ops[i], ops[i + 1], ops[i + 2], ops[i + 3], ops[i + 4], ops[i + 5]);
            i += 6;
            }
        // CLOSE
        else if (op == 3)
            {
            CGContextClosePath(gCtx);
            }
        else
            break;
        }
    CGContextStrokePath(gCtx);
    }

// ── measurement / time / settings (the driver's ambient surface) ────────────
int ux_ios_text_width(const char* s, int size)
    {
    NSString* t = [NSString stringWithUTF8String:s];
    CGSize sz = [t sizeWithAttributes:@{NSFontAttributeName : [UIFont systemFontOfSize:size > 0 ? size : 13]}];
    return (int)(sz.width + 0.5);
    }
int ux_ios_text_width_font(const char* s, const char* family, int size, int bold, int italic)
    {
    CGFloat pt = size > 0 ? size : 13;
    UIFont* f = family && family[0] ? [UIFont fontWithName:[NSString stringWithUTF8String:family] size:pt] : nil;
    if (!f)
        f = bold ? [UIFont boldSystemFontOfSize:pt] : [UIFont systemFontOfSize:pt];
    NSString* t = [NSString stringWithUTF8String:s];
    return (int)([t sizeWithAttributes:@{NSFontAttributeName : f}].width + 0.5);
    }
/* The measure at a NUMERIC weight, through the same face the drawing call builds. */
int ux_ios_text_width_weight(const char* s, const char* family, int size, int weight, int italic)
    {
    UIFont* f = ios_weighted_font(family, (CGFloat)(size > 0 ? size : 13), weight, italic);
    NSString* t = [NSString stringWithUTF8String:s];
    return (int)([t sizeWithAttributes:@{NSFontAttributeName : f}].width + 0.5);
    }
/* The FACE's ascent: the distance from the top of the line to the baseline. */
int ux_ios_text_ascent(const char* family, int size, int weight, int italic)
    {
    UIFont* f = ios_weighted_font(family, (CGFloat)(size > 0 ? size : 13), weight, italic);
    return (int)ceil(f.ascender);
    }
int ux_ios_now_ms(void)
    {
    return (int)(CACurrentMediaTime() * 1000.0) & 0x7FFFFFFF;
    }
void ux_ios_now_utc(int* out7)
    {
    NSDateComponents* c = [[NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian]
        componentsInTimeZone:[NSTimeZone timeZoneWithAbbreviation:@"UTC"]
                    fromDate:[NSDate date]];
    out7[0] = (int)c.year;
    out7[1] = (int)c.month;
    out7[2] = (int)c.day;
    out7[3] = (int)c.hour;
    out7[4] = (int)c.minute;
    out7[5] = (int)c.second;
    out7[6] = (int)(c.nanosecond / 1000);
    }
int ux_ios_local_offset_minutes(void)
    {
    return (int)([NSTimeZone.localTimeZone secondsFromGMT] / 60);
    }
int ux_ios_setting_get(const char* dom, const char* key, char* out, int cap)
    {
    NSUserDefaults* d = dom && dom[0]
                            ? [[NSUserDefaults alloc] initWithSuiteName:[NSString stringWithUTF8String:dom]]
                            : NSUserDefaults.standardUserDefaults;
    NSString* v = [d stringForKey:[NSString stringWithUTF8String:key]];
    if (!v)
        return 0;
    strlcpy(out, v.UTF8String, cap);
    return 1;
    }
int ux_ios_setting_set(const char* dom, const char* key, const char* val)
    {
    NSUserDefaults* d = dom && dom[0]
                            ? [[NSUserDefaults alloc] initWithSuiteName:[NSString stringWithUTF8String:dom]]
                            : NSUserDefaults.standardUserDefaults;
    [d setObject:[NSString stringWithUTF8String:val] forKey:[NSString stringWithUTF8String:key]];
    return 1;
    }
int ux_ios_setting_remove(const char* dom, const char* key)
    {
    NSUserDefaults* d = dom && dom[0]
                            ? [[NSUserDefaults alloc] initWithSuiteName:[NSString stringWithUTF8String:dom]]
                            : NSUserDefaults.standardUserDefaults;
    [d removeObjectForKey:[NSString stringWithUTF8String:key]];
    return 1;
    }

// ── the headless readback rig (cacheDisplayInRect's iOS analogue) ───────────
static unsigned char* gPix;
static int gPixW, gPixH;
static void navRenderBars(int handle, CGContextRef ctx); // the nav section, below
void ux_ios_render(int handle)
    {
    UIView* v = gWin[handle];
    if (!v)
        return;
    int w = (int)v.bounds.size.width, h = (int)v.bounds.size.height;
    free(gPix);
    gPix = calloc(w * h * 4, 1);
    gPixW = w;
    gPixH = h;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(gPix, w, h, 8, w * 4, cs,
                                             kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(cs);
    // Flip: CGBitmapContext's origin is bottom-left; the layer renders top-down.
    CGContextTranslateCTM(ctx, 0, h);
    CGContextScaleCTM(ctx, 1, -1);
    [v setNeedsLayout];
    [v layoutIfNeeded];
    [gDraw[handle] setNeedsDisplay];
    UIGraphicsPushContext(ctx);
    [v.layer renderInContext:ctx]; // the draw view AND the native controls
    navRenderBars(handle, ctx);   // and a native navigation bar over it, which lives beside it
    UIGraphicsPopContext();
    CGContextRelease(ctx);
    }
// Render an ARBITRARY view (the alert card) into the readback buffer.
static void iosRenderViewToPix(UIView* v)
    {
    [v setNeedsLayout];
    [v layoutIfNeeded];
    int w = (int)v.bounds.size.width, h = (int)v.bounds.size.height;
    if (w <= 0 || h <= 0)
        return;
    free(gPix);
    gPix = calloc(w * h * 4, 1);
    gPixW = w;
    gPixH = h;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(gPix, w, h, 8, w * 4, cs,
                                             kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(cs);
    CGContextTranslateCTM(ctx, 0, h);
    CGContextScaleCTM(ctx, 1, -1);
    /* composite over white: the alert card's blur material is translucent */
    CGContextSetRGBFillColor(ctx, 1, 1, 1, 1);
    CGContextFillRect(ctx, CGRectMake(0, 0, w, h));
    UIGraphicsPushContext(ctx);
    [v.layer renderInContext:ctx];
    UIGraphicsPopContext();
    CGContextRelease(ctx);
    }

/* ── the modal alert: UIAlertController + a nested CFRunLoop ─────────────────
 * The sync-modal shape (the plan's promise for this driver): present the
 * controller, then spin the main run loop nested until an action fires —
 * alertRun's synchronous contract on a platform whose alerts are async by
 * design.  The rigs arm ux_ios_alert_auto first: after ~500ms the alert's
 * card is (optionally) rendered into the readback buffer, then dismissed as
 * cancel — headless gates and portraits, no human. */
static int gIosAlertResult, gIosAlertDone;
static int gIosAlertAutoMs, gIosAlertAutoShot;
void ux_ios_alert_auto(int ms, int shot)
    {
    gIosAlertAutoMs = ms;
    gIosAlertAutoShot = shot;
    }

int ux_ios_alert(int icon, const char* lines, const char* buttons, int defBtn)
    {
    NSArray* ls = [[NSString stringWithUTF8String:lines] componentsSeparatedByString:@"|"];
    NSString* title = ls.count ? ls[0] : @"";
    NSString* msg = ls.count > 1
                        ? [[ls subarrayWithRange:NSMakeRange(1, ls.count - 1)] componentsJoinedByString:@"\n"]
                        : nil;
    NSArray* bs = [[NSString stringWithUTF8String:buttons] componentsSeparatedByString:@"|"];
    if (!bs.count)
        return 1;
    UIAlertController* a = [UIAlertController alertControllerWithTitle:title
                                                               message:msg
                                                        preferredStyle:UIAlertControllerStyleAlert];
    gIosAlertResult = (int)bs.count;
    gIosAlertDone = 0;
    for (NSUInteger i = 0; i < bs.count; i++)
        {
        /* last of several = the cancel role (bold, Esc/scrim) — the platform convention */
        UIAlertActionStyle st = (bs.count > 1 && i == bs.count - 1)
                                    ? UIAlertActionStyleCancel
                                    : UIAlertActionStyleDefault;
        int idx = (int)i + 1;
        [a addAction:[UIAlertAction actionWithTitle:bs[i]
                                              style:st
                                            handler:^(UIAlertAction* act) {
                                              gIosAlertResult = idx;
                                              gIosAlertDone = 1;
                                              CFRunLoopStop(CFRunLoopGetMain());
                                            }]];
        }
    if (defBtn >= 1 && defBtn <= (int)bs.count)
        a.preferredAction = a.actions[defBtn - 1];
    [gWindow.rootViewController presentViewController:a animated:NO completion:nil];
    if (gIosAlertAutoMs > 0)
        {
        int shot = gIosAlertAutoShot;
        int cancelIdx = (int)bs.count;
        long ms = gIosAlertAutoMs;
        gIosAlertAutoMs = 0;
        gIosAlertAutoShot = 0;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)ms * NSEC_PER_MSEC),
                       dispatch_get_main_queue(), ^{
                         if (shot)
                             iosRenderViewToPix(a.view);
                         [a dismissViewControllerAnimated:NO
                                               completion:^{
                                                 gIosAlertResult = cancelIdx;
                                                 gIosAlertDone = 1;
                                                 CFRunLoopStop(CFRunLoopGetMain());
                                               }];
                       });
        }
    while (!gIosAlertDone)
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.05, false);
    return gIosAlertResult;
    }

/* ── a context menu (UXMenu.popUp): an action sheet at the point, waited for as the alert is ───────
 * n items, titles[i] with flags[i] (1 a separator, which an action sheet does not draw; 2 disabled).
 * Returns the item picked, or -1 if it was cancelled.  For tests, ux_ios_test_popup_pick makes the next
 * one answer at once (and records its titles) instead of showing. */
static int gIosMenuTestPick = -2, gIosMenuDone, gIosMenuPick;
static char gIosMenuTestTitles[512];
void ux_ios_test_popup_pick(int i)
    {
    gIosMenuTestPick = i;
    }
const char* ux_ios_test_popup_titles(void)
    {
    return gIosMenuTestTitles;
    }
static int ios_sheet(int handle, const char** titles, const int* flags, int from, int to, const char* title, int x, int y);
int ux_ios_menu_popup(int handle, const char** titles, const int* flags, int n, int x, int y)
    {
    if (n <= 0)
        return -1;
    if (gIosMenuTestPick != -2)
        {
        int at = 0;
        gIosMenuTestTitles[0] = 0;
        for (int i = 0; i < n && at < (int)sizeof(gIosMenuTestTitles) - 2; i++)
            at += snprintf(gIosMenuTestTitles + at, sizeof(gIosMenuTestTitles) - (size_t)at, "%s%s%s",
                           i ? "|" : "", (flags[i] & 1) ? "-" : (flags[i] & 8) ? "<" : titles[i], (flags[i] & 4) ? ">" : "");
        int p = gIosMenuTestPick;
        gIosMenuTestPick = -2;
        return p;
        }
    /* an action sheet does not nest: a submenu's entry ("Snooze ›") opens a sheet of its own entries */
    int from = 0, to = n;
    const char* title = NULL;
    for (;;)
        {
        int r = ios_sheet(handle, titles, flags, from, to, title, x, y);
        if (r > -2)
            return r;
        int b = -r - 2, depth = 1, end = b + 1;
        while (end < n && depth > 0)
            {
            if (flags[end] & 4)
                depth++;
            else if (flags[end] & 8)
                depth--;
            if (depth > 0)
                end++;
            }
        from = b + 1;
        to = end;
        title = titles[b];
        }
    }
/* The sheet for entries [from, to): a pick (>= 0), -1 cancelled, or -(i + 2) for submenu entry i. */
static int ios_sheet(int handle, const char** titles, const int* flags, int from, int to, const char* title, int x, int y)
    {
    UIAlertController* a = [UIAlertController alertControllerWithTitle:title ? [NSString stringWithUTF8String:title] : nil message:nil
                                                        preferredStyle:UIAlertControllerStyleActionSheet];
    gIosMenuPick = -1;
    gIosMenuDone = 0;
    for (int i = from; i < to; i++)
        {
        if (flags[i] & (1 | 8))
            continue;
        int idx = i;
        BOOL sub = (flags[i] & 4) != 0;
        NSString* label = [NSString stringWithUTF8String:titles[i] ? titles[i] : ""];
        if (sub)
            label = [label stringByAppendingString:[NSString stringWithUTF8String:" \xe2\x80\xba"]]; /* " ›", from UTF-8: no UTF-16 literal */
        UIAlertAction* act = [UIAlertAction actionWithTitle:label
                                                      style:UIAlertActionStyleDefault
                                                    handler:^(UIAlertAction* x) {
                                                      gIosMenuPick = sub ? -(idx + 2) : idx;
                                                      gIosMenuDone = 1;
                                                      CFRunLoopStop(CFRunLoopGetMain());
                                                    }];
        act.enabled = (flags[i] & 2) ? NO : YES;
        [a addAction:act];
        if (sub)
            {
            /* its entries are not this sheet's: past its end mark */
            int depth = 1;
            while (i + 1 < to && depth > 0)
                {
                i++;
                if (flags[i] & 4)
                    depth++;
                else if (flags[i] & 8)
                    depth--;
                }
            }
        }
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:^(UIAlertAction* x) {
         gIosMenuDone = 1;
         CFRunLoopStop(CFRunLoopGetMain());
       }]];
    UIView* at = (handle > 0 && handle < UXIOS_MAXW && gWin[handle]) ? gWin[handle] : gWindow.rootViewController.view;
    a.popoverPresentationController.sourceView = at; /* a popover from the point on a larger screen */
    a.popoverPresentationController.sourceRect = CGRectMake(x, y, 1, 1);
    [gWindow.rootViewController presentViewController:a animated:NO completion:nil];
    while (!gIosMenuDone)
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.05, false);
    return gIosMenuPick;
    }

/* ── UXChoiceSheet: an action sheet (a popover at the anchor on a larger screen), not modal ──────────
 * Flags per choice: 1 destructive, 2 the one shown ticked.  The answer goes to the toolkit through the
 * hook (the choice, -1 Cancel); ux_ios_choice_dismiss closes it without one. */
typedef void (*ux_choice_fn)(int chosen);
static ux_choice_fn gIosChoiceHook;
static UIAlertController* gIosChoice;
static char gIosChoiceDesc[2048];
void ux_ios_set_choice_hook(void* fn) { gIosChoiceHook = (ux_choice_fn)fn; }
static void iosChoiceAnswer(int chosen)
    {
    gIosChoice = nil;
    if (gIosChoiceHook)
        gIosChoiceHook(chosen);
    }
/* UIKit shows nothing, and says so only in the log, while another sheet is still coming or going: asked again
 * until it stands (3 s at most, then the question is answered -1: one nobody can see must not stay open). */
static int gIosChoiceGoing; /* sheets on their way out: one shown before they are gone goes with them */
static void iosChoiceClose(UIAlertController* a)
    {
    gIosChoiceGoing++;
    [a dismissViewControllerAnimated:NO completion:^{ gIosChoiceGoing--; }];
    }
static void iosChoicePresent(UIAlertController* a, int tries)
    {
    if (gIosChoice != a)
        return; /* taken back meanwhile */
    UIViewController* top = gWindow.rootViewController;
    while (top.presentedViewController && !top.presentedViewController.isBeingDismissed)
        top = top.presentedViewController;
    bool stands = a.presentingViewController && !a.isBeingDismissed;
    if (stands && tries < 60 && (gIosChoiceGoing <= 0 || tries < 20))
        return; /* it stood already when looked at again */
    if (!stands && !top.presentedViewController && (gIosChoiceGoing <= 0 || tries < 20))
        [top presentViewController:a animated:NO completion:nil];
    if (!a.presentingViewController && tries <= 0)
        {
        iosChoiceAnswer(-1);
        return;
        }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ iosChoicePresent(a, tries - 1); });
    }
int ux_ios_choice_show(int handle, int x, int y, int w, int h, const char* title, const char* text,
                       const char** titles, const int* flags, int n, const char* cancel)
    {
    if (gIosChoice)
        iosChoiceClose(gIosChoice);
    NSString* t = title && title[0] ? [NSString stringWithUTF8String:title] : nil;
    NSString* m = text && text[0] ? [NSString stringWithUTF8String:text] : nil;
    UIAlertController* a = [UIAlertController alertControllerWithTitle:t message:m preferredStyle:UIAlertControllerStyleActionSheet];
    snprintf(gIosChoiceDesc, sizeof gIosChoiceDesc, "%s|%s", title ? title : "", text ? text : "");
    for (int i = 0; i < n; i++)
        {
        int idx = i;
        NSString* label = [NSString stringWithUTF8String:titles[i] ? titles[i] : ""];
        if (flags[i] & 2)
            label = [[NSString stringWithUTF8String:"\xe2\x9c\x93 "] stringByAppendingString:label]; /* a tick */
        UIAlertAction* act = [UIAlertAction actionWithTitle:label
                                                      style:(flags[i] & 1) ? UIAlertActionStyleDestructive : UIAlertActionStyleDefault
                                                    handler:^(UIAlertAction* x) { iosChoiceAnswer(idx); }];
        [a addAction:act];
        size_t at = strlen(gIosChoiceDesc);
        snprintf(gIosChoiceDesc + at, sizeof gIosChoiceDesc - at, "|%s%s", [label UTF8String], (flags[i] & 1) ? "!" : "");
        }
    NSString* c = [NSString stringWithUTF8String:cancel && cancel[0] ? cancel : "Cancel"];
    [a addAction:[UIAlertAction actionWithTitle:c style:UIAlertActionStyleCancel handler:^(UIAlertAction* x) { iosChoiceAnswer(-1); }]];
    size_t at = strlen(gIosChoiceDesc);
    snprintf(gIosChoiceDesc + at, sizeof gIosChoiceDesc - at, "|(%s)", [c UTF8String]);
    UIView* src = (handle > 0 && handle < UXIOS_MAXW && gWin[handle]) ? gWin[handle] : gWindow.rootViewController.view;
    a.popoverPresentationController.sourceView = src;
    a.popoverPresentationController.sourceRect = CGRectMake(x, y, w > 0 ? w : 1, h > 0 ? h : 1);
    gIosChoice = a;
    iosChoicePresent(a, 60);
    return 1;
    }
void ux_ios_choice_dismiss(void)
    {
    UIAlertController* a = gIosChoice;
    gIosChoice = nil;
    if (a && a.presentingViewController)
        iosChoiceClose(a);
    }
int ux_ios_choice_is_up(void) { return gIosChoice != nil ? 1 : 0; }
/* For tests: what the sheet shows: "title|text|choice|choice!|...|(cancel)" ("!" destructive). */
const char* ux_ios_test_choice_desc(void) { return gIosChoice ? gIosChoiceDesc : ""; }
/* For tests: a tap on choice i (-1 Cancel): as UIKit does it, the sheet goes and then its handler runs. */
void ux_ios_test_choice_tap(int i)
    {
    if (gIosChoice)
        [gIosChoice dismissViewControllerAnimated:YES completion:^{ iosChoiceAnswer(i); }];
    }
/* For tests: whether a sheet of choices really stands on the screen (not only that we believe so). */
int ux_ios_test_choice_seen(void)
    {
    UIViewController* top = gWindow.rootViewController;
    while (top.presentedViewController && !top.presentedViewController.isBeingDismissed)
        top = top.presentedViewController;
    return [top isKindOfClass:[UIAlertController class]] && top.view.window != nil ? 1 : 0;
    }

// ── GL: OpenGL ES 3, rendered offscreen, painted in the window's own 2-D pass ────────────────
// The one-surface model AppKit, Win32 and Android use.  Each GL view gets an EAGLContext (ES 3) and
// a framebuffer object at the view's PIXEL size (its points times the screen scale) with depth and
// stencil, bound as the renderer's default.  presentGL reads the frame back into a CGImage and
// has the window redrawn, and the draw walk paints the image where the view sits, in tree order,
// so a 2-D view after the GL view is drawn over it.  GL's rows run bottom-up and the drawing
// contexts here are top-down: drawing the image as read flips it once more, the right way up.
// The OpenGLES framework is opened at run time (no app links it), and EAGLContext is reached
// through the runtime, so nothing here names the deprecated API at compile time.
#define UXIOS_GL_MAX 8
typedef void (*igl_gen_fn)(int, unsigned*);
typedef void (*igl_bind_fn)(unsigned, unsigned);
typedef void (*igl_rbstorage_fn)(unsigned, unsigned, int, int);
typedef void (*igl_fbrb_fn)(unsigned, unsigned, unsigned, unsigned);
typedef void (*igl_viewport_fn)(int, int, int, int);
typedef void (*igl_readpixels_fn)(int, int, int, int, unsigned, unsigned, void*);
typedef void (*igl_del_fn)(int, const unsigned*);
typedef void (*igl_getint_fn)(unsigned, int*);
static void* gGlesLib;
static Class gEAGL;
static struct
    {
    void* view;
    id ctx;
    unsigned fbo, rbColor, rbDepth;
    int pw, ph;        /* the drawable, in pixels */
    CGImageRef img;    /* the last frame */
    int win;           /* the window it was last painted in (0: not yet) */
    } gGl[UXIOS_GL_MAX];
static int gGlCount;
static int gGlTestMax; /* tests: a lower GPU limit, to exercise the clamp */
void ux_ios_test_gl_max(int max)
    {
    gGlTestMax = max;
    }
static int iglLoad(void)
    {
    if (gEAGL)
        return 1;
    if (!gGlesLib)
        gGlesLib = dlopen("/System/Library/Frameworks/OpenGLES.framework/OpenGLES", RTLD_NOW);
    if (!gGlesLib)
        return 0;
    gEAGL = NSClassFromString(@"EAGLContext");
    return gEAGL != nil;
    }
static void iglCur(int i)
    {
    ((BOOL(*)(id, SEL, id))objc_msgSend)((id)gEAGL, @selector(setCurrentContext:), gGl[i].ctx);
    }
void* ux_ios_gl_proc(const char* name)
    {
    if (!iglLoad() || !name)
        return NULL;
    return dlsym(gGlesLib, name);
    }
/* a slot back to empty, through ARC: the context is an object, so no memset over it */
static void iglClear(int i, void* view)
    {
    gGl[i].ctx = nil;
    gGl[i].view = view;
    gGl[i].fbo = gGl[i].rbColor = gGl[i].rbDepth = 0;
    gGl[i].pw = gGl[i].ph = 0;
    gGl[i].img = NULL;
    gGl[i].win = 0;
    }
static int iglFind(void* view)
    {
    for (int i = 0; i < gGlCount; i++)
        if (gGl[i].view == view)
            return i;
    return -1;
    }
/* (re)make the framebuffer at w x h pixels, clamped to the GPU's limits keeping the aspect, and
 * set the viewport to it */
static void iglFramebuffer(int i, int w, int h)
    {
    igl_getint_fn gi = (igl_getint_fn)dlsym(gGlesLib, "glGetIntegerv");
    int maxRb = 0, maxVp[2] = {0, 0};
    gi(0x84E8 /* GL_MAX_RENDERBUFFER_SIZE */, &maxRb);
    gi(0x0D3A /* GL_MAX_VIEWPORT_DIMS */, maxVp);
    int lim = maxRb > 0 ? maxRb : 4096;
    if (maxVp[0] > 0 && maxVp[0] < lim) lim = maxVp[0];
    if (maxVp[1] > 0 && maxVp[1] < lim) lim = maxVp[1];
    if (gGlTestMax > 0 && gGlTestMax < lim) lim = gGlTestMax;
    if (w > lim || h > lim)
        {
        if (w >= h) { h = (int)((long)h * lim / w); w = lim; }
        else { w = (int)((long)w * lim / h); h = lim; }
        }
    if (w < 1) w = 1;
    if (h < 1) h = 1;
    igl_gen_fn genFb = (igl_gen_fn)dlsym(gGlesLib, "glGenFramebuffers");
    igl_gen_fn genRb = (igl_gen_fn)dlsym(gGlesLib, "glGenRenderbuffers");
    igl_bind_fn bindFb = (igl_bind_fn)dlsym(gGlesLib, "glBindFramebuffer");
    igl_bind_fn bindRb = (igl_bind_fn)dlsym(gGlesLib, "glBindRenderbuffer");
    igl_rbstorage_fn st = (igl_rbstorage_fn)dlsym(gGlesLib, "glRenderbufferStorage");
    igl_fbrb_fn att = (igl_fbrb_fn)dlsym(gGlesLib, "glFramebufferRenderbuffer");
    igl_del_fn delFb = (igl_del_fn)dlsym(gGlesLib, "glDeleteFramebuffers");
    igl_del_fn delRb = (igl_del_fn)dlsym(gGlesLib, "glDeleteRenderbuffers");
    igl_viewport_fn vp = (igl_viewport_fn)dlsym(gGlesLib, "glViewport");
    if (gGl[i].fbo)
        {
        delFb(1, &gGl[i].fbo);
        delRb(1, &gGl[i].rbColor);
        delRb(1, &gGl[i].rbDepth);
        }
    genFb(1, &gGl[i].fbo);
    genRb(1, &gGl[i].rbColor);
    genRb(1, &gGl[i].rbDepth);
    bindRb(0x8D41, gGl[i].rbColor);
    st(0x8D41, 0x8058 /* GL_RGBA8 */, w, h);
    bindRb(0x8D41, gGl[i].rbDepth);
    st(0x8D41, 0x88F0 /* GL_DEPTH24_STENCIL8 */, w, h);
    bindFb(0x8D40, gGl[i].fbo);
    att(0x8D40, 0x8CE0, 0x8D41, gGl[i].rbColor);
    att(0x8D40, 0x821A, 0x8D41, gGl[i].rbDepth);
    vp(0, 0, w, h);
    gGl[i].pw = w;
    gGl[i].ph = h;
    }
void* ux_ios_gl_make(void* view, int w, int h)
    {
    if (!iglLoad())
        return NULL;
    int i = iglFind(view);
    if (i < 0)
        {
        if (gGlCount >= UXIOS_GL_MAX)
            return NULL;
        i = gGlCount++;
        iglClear(i, view);
        }
    if (!gGl[i].ctx)
        {
        gGl[i].ctx = ((id(*)(id, SEL, NSUInteger))objc_msgSend)([gEAGL alloc], @selector(initWithAPI:), 3);
        if (!gGl[i].ctx)
            return NULL;
        iglCur(i);
        CGFloat sc = UIScreen.mainScreen.scale;
        iglFramebuffer(i, (int)(w * sc + 0.5), (int)(h * sc + 0.5));
        }
    else
        iglCur(i);
    return (void*)(intptr_t)(i + 1); /* the opaque token, never the context */
    }
void ux_ios_gl_resize(void* view, int w, int h)
    {
    int i = iglFind(view);
    if (i < 0 || !gGl[i].ctx)
        return;
    iglCur(i);
    CGFloat sc = UIScreen.mainScreen.scale;
    iglFramebuffer(i, (int)(w * sc + 0.5), (int)(h * sc + 0.5));
    }
void ux_ios_gl_destroy(void* view)
    {
    int i = iglFind(view);
    if (i < 0 || !gGl[i].ctx)
        return;
    iglCur(i);
    igl_del_fn delFb = (igl_del_fn)dlsym(gGlesLib, "glDeleteFramebuffers");
    igl_del_fn delRb = (igl_del_fn)dlsym(gGlesLib, "glDeleteRenderbuffers");
    if (gGl[i].fbo)
        {
        delFb(1, &gGl[i].fbo);
        delRb(1, &gGl[i].rbColor);
        delRb(1, &gGl[i].rbDepth);
        }
    ((BOOL(*)(id, SEL, id))objc_msgSend)((id)gEAGL, @selector(setCurrentContext:), nil);
    if (gGl[i].img)
        CGImageRelease(gGl[i].img);
    iglClear(i, gGl[i].view); /* ARC releases the context, unbound first; the slot stays the view's */
    }
void ux_ios_gl_present(void* view)
    {
    int i = iglFind(view);
    if (i < 0 || !gGl[i].ctx)
        return;
    iglCur(i);
    int w = gGl[i].pw, h = gGl[i].ph;
    CFMutableDataRef data = CFDataCreateMutable(NULL, (CFIndex)w * h * 4);
    CFDataSetLength(data, (CFIndex)w * h * 4);
    ((igl_bind_fn)dlsym(gGlesLib, "glBindFramebuffer"))(0x8D40, gGl[i].fbo);
    ((igl_readpixels_fn)dlsym(gGlesLib, "glReadPixels"))(0, 0, w, h, 0x1908, 0x1401, CFDataGetMutableBytePtr(data));
    CGDataProviderRef dp = CGDataProviderCreateWithCFData(data);
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGImageRef img = CGImageCreate(w, h, 8, 32, w * 4, cs, kCGBitmapByteOrderDefault | kCGImageAlphaNoneSkipLast,
                                   dp, NULL, false, kCGRenderingIntentDefault);
    CGColorSpaceRelease(cs);
    CGDataProviderRelease(dp);
    CFRelease(data);
    if (gGl[i].img)
        CGImageRelease(gGl[i].img);
    gGl[i].img = img;
    for (int hw = 1; hw < UXIOS_MAXW; hw++)
        if (gDraw[hw] && (gGl[i].win == 0 || gGl[i].win == hw))
            [gDraw[hw] setNeedsDisplay];
    }
/* Paint a GL view's last frame where it sits, in the draw in flight.  1 if it drew. */
int ux_ios_gl_paint(void* view, int win, int x, int y, int w, int h)
    {
    int i = iglFind(view);
    if (i < 0 || !gGl[i].ctx || !gGl[i].img || !gCtx)
        return 0;
    gGl[i].win = win;
    CGContextSetInterpolationQuality(gCtx, kCGInterpolationLow);
    CGContextDrawImage(gCtx, CGRectMake(x, y, w, h), gGl[i].img);
    return 1;
    }
/* The drawable in pixels, and the last presented frame (its image, rows as GL read them: bottom
 * row first, RGBX), top row first as 0xAARRGGBB.  1 when there is one. */
int ux_ios_gl_drawable(void* view, int* pw, int* ph)
    {
    int i = iglFind(view);
    if (i < 0 || !gGl[i].ctx || gGl[i].pw <= 0 || gGl[i].ph <= 0)
        return 0;
    *pw = gGl[i].pw;
    *ph = gGl[i].ph;
    return 1;
    }
int ux_ios_gl_read(void* view, unsigned* out, int pw, int ph)
    {
    int i = iglFind(view);
    if (i < 0 || !gGl[i].img || (int)CGImageGetWidth(gGl[i].img) != pw || (int)CGImageGetHeight(gGl[i].img) != ph)
        return 0;
    CFDataRef d = CGDataProviderCopyData(CGImageGetDataProvider(gGl[i].img));
    if (!d)
        return 0;
    const unsigned char* src = CFDataGetBytePtr(d);
    size_t stride = CGImageGetBytesPerRow(gGl[i].img);
    for (int y = 0; y < ph; y++)
        {
        const unsigned char* r = src + (size_t)(ph - 1 - y) * stride;
        for (int x = 0; x < pw; x++)
            out[(size_t)y * pw + x] = 0xFF000000u | ((unsigned)r[x * 4] << 16) | ((unsigned)r[x * 4 + 1] << 8) | r[x * 4 + 2];
        }
    CFRelease(d);
    return 1;
    }
int ux_ios_test_gl_size(void* view, int* w, int* h)
    {
    int i = iglFind(view);
    if (i < 0)
        return 0;
    *w = gGl[i].pw;
    *h = gGl[i].ph;
    return 1;
    }

// ── the document picker: UIDocumentPickerViewController, modal through a nested run loop ──
// UXOpenPanel on iOS is the system's document picker, in import mode: the picked document (from
// the device or any file provider) is copied into the app's own tmp space, so the path that comes
// back reads with UXFileIO's plain fopen.  As with the alert, a nested CFRunLoop gives the async
// picker UXKit's synchronous contract.  (The string-type initializer, deprecated but current, keeps
// every app from having to link UniformTypeIdentifiers.)
@interface UXPickHost : NSObject <UIDocumentPickerDelegate>
@end
static UXPickHost* gPickHost;
static UIDocumentPickerViewController* gPicker;
static NSString* gPickedPath;
static int gPickDone;
@implementation UXPickHost
- (void)documentPicker:(UIDocumentPickerViewController*)c didPickDocumentsAtURLs:(NSArray<NSURL*>*)urls
    {
    gPickedPath = urls.count ? urls[0].path : nil;
    gPickDone = 1;
    }
- (void)documentPickerWasCancelled:(UIDocumentPickerViewController*)c
    {
    gPickedPath = nil;
    gPickDone = 1;
    }
@end
int ux_ios_file_open(char* out, int cap)
    {
    if (!gPickHost)
        gPickHost = [UXPickHost new];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    gPicker = [[UIDocumentPickerViewController alloc] initWithDocumentTypes:@[ @"public.item" ]
                                                                     inMode:UIDocumentPickerModeImport];
#pragma clang diagnostic pop
    gPicker.delegate = gPickHost;
    gPicker.allowsMultipleSelection = NO;
    gPickDone = 0;
    gPickedPath = nil;
    [gWindow.rootViewController presentViewController:gPicker animated:NO completion:nil];
    while (!gPickDone)
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.05, false);
    if (gPicker.presentingViewController)
        [gPicker dismissViewControllerAnimated:NO completion:nil];
    gPicker = nil;
    const char* u = gPickedPath.fileSystemRepresentation;
    if (!u || (int)strlen(u) + 1 > cap)
        return 0;
    memcpy(out, u, strlen(u) + 1);
    return 1;
    }
/* Tests (there is no driving another process's UI in the simulator): whether the picker is up,
 * and the picker's own delegate answers, exactly as UIKit sends them -- a pick of a file the test
 * made (UIKit hands an import-mode delegate its private copy's URL) or a cancel. */
int ux_ios_test_picker_shown(void)
    {
    return gPicker && gPicker.presentingViewController && gPicker.view.window ? 1 : 0;
    }
void ux_ios_test_picker_answer(const char* path)
    {
    if (!gPicker)
        return;
    if (path)
        [gPicker.delegate documentPicker:gPicker didPickDocumentsAtURLs:@[ [NSURL fileURLWithPath:@(path)] ]];
    else
        [gPicker.delegate documentPickerWasCancelled:gPicker];
    }

// ── the save panel: the export picker, then the bytes copied on after each write ──
// UXSavePanel on iOS asks for the destination first: the system's export picker, given a staging file
// in the app's tmp space under the default name, lets the user choose where it goes (the device, any
// file provider).  The staging path is what comes back, so UXFileIO writes it as usual; each write that
// lands is then copied on to the chosen document (ux_ios_file_written, through UXKit's file sink).
@interface UXExportHost : NSObject <UIDocumentPickerDelegate>
@end
static UXExportHost* gExportHost;
static UIDocumentPickerViewController* gExporter;
static NSMutableDictionary<NSString*, NSURL*>* gExports; // staging path -> the chosen document
static NSURL* gExportDest;
static int gExportDone;
@implementation UXExportHost
- (void)documentPicker:(UIDocumentPickerViewController*)c didPickDocumentsAtURLs:(NSArray<NSURL*>*)urls
    {
    gExportDest = urls.count ? urls[0] : nil;
    gExportDone = 1;
    }
- (void)documentPickerWasCancelled:(UIDocumentPickerViewController*)c
    {
    gExportDest = nil;
    gExportDone = 1;
    }
@end
static void uxPresentModally(UIViewController* vc, int* done);
int ux_ios_file_save(const char* defaultName, char* out, int cap)
    {
    if (!gExportHost)
        {
        gExportHost = [UXExportHost new];
        gExports = [NSMutableDictionary new];
        }
    NSString* name = defaultName && defaultName[0] ? @(defaultName) : @"untitled";
    name = [name stringByReplacingOccurrencesOfString:@"/" withString:@"_"];
    NSString* dir = [NSTemporaryDirectory() stringByAppendingPathComponent:@"saved"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    NSString* staging = [dir stringByAppendingPathComponent:name];
    if (![[NSFileManager defaultManager] fileExistsAtPath:staging])
        [[NSData data] writeToFile:staging atomically:NO];
    gExporter = [[UIDocumentPickerViewController alloc] initForExportingURLs:@[ [NSURL fileURLWithPath:staging] ]
                                                                      asCopy:YES];
    gExporter.delegate = gExportHost;
    gExportDest = nil;
    uxPresentModally(gExporter, &gExportDone);
    gExporter = nil;
    const char* u = staging.fileSystemRepresentation;
    if (!gExportDest || (int)strlen(u) + 1 > cap)
        return 0;
    gExports[staging] = gExportDest;
    memcpy(out, u, strlen(u) + 1);
    return 1;
    }
/* After a write to a staging path lands: copy it on to the document the user chose, a piece at a time
 * (a mailbox export may be gigabytes), then read the document back and compare it with the staging
 * file.  1 if it got there whole (or the path is an ordinary file of the app's), 0 if a write failed
 * halfway (disk full, the provider gone) or what came back differs. */
#define UX_SINK_PIECE (1024 * 1024)
static int gSinkSpoil; /* tests: the next copy is cut short after it is written, as a provider that lost the end */
static NSInteger uxReadFull(NSInputStream* in, uint8_t* buf, NSInteger n)
    {
    NSInteger got = 0;
    while (got < n)
        {
        NSInteger r = [in read:buf + got maxLength:(NSUInteger)(n - got)];
        if (r < 0)
            return -1;
        if (r == 0)
            break;
        got += r;
        }
    return got;
    }
static int uxSinkCompare(NSString* path, NSURL* dest)
    {
    NSInputStream* a = [NSInputStream inputStreamWithFileAtPath:path];
    NSInputStream* b = [NSInputStream inputStreamWithURL:dest];
    if (!a || !b)
        return 0;
    [a open];
    [b open];
    uint8_t* x = malloc(UX_SINK_PIECE);
    uint8_t* y = malloc(UX_SINK_PIECE);
    int same = x && y;
    while (same)
        {
        NSInteger n = uxReadFull(a, x, UX_SINK_PIECE);
        NSInteger m = uxReadFull(b, y, UX_SINK_PIECE);
        if (n < 0 || m != n || memcmp(x, y, (size_t)n) != 0)
            same = 0;
        else if (n < UX_SINK_PIECE)
            break; /* both ended here */
        }
    free(x);
    free(y);
    [a close];
    [b close];
    return same;
    }
static int uxSinkCopy(NSString* path, NSURL* dest)
    {
    NSInputStream* in = [NSInputStream inputStreamWithFileAtPath:path];
    NSOutputStream* out = [NSOutputStream outputStreamWithURL:dest append:NO];
    if (!in || !out)
        return 0;
    [in open];
    [out open];
    uint8_t* buf = malloc(UX_SINK_PIECE);
    int ok = buf != NULL && out.streamStatus != NSStreamStatusError;
    while (ok)
        {
        NSInteger n = uxReadFull(in, buf, UX_SINK_PIECE);
        if (n < 0)
            {
            ok = 0;
            break;
            }
        if (gSinkSpoil && n > 1)
            n = n / 2; /* tests: the end goes missing */
        for (NSInteger at = 0; at < n && ok;)
            {
            NSInteger w = [out write:buf + at maxLength:(NSUInteger)(n - at)];
            if (w <= 0)
                ok = 0;
            else
                at += w;
            }
        if (n < UX_SINK_PIECE || gSinkSpoil)
            break;
        }
    gSinkSpoil = 0;
    free(buf);
    [in close];
    [out close];
    return ok;
    }
int ux_ios_file_written(const char* path)
    {
    NSURL* dest = gExports[@(path)];
    if (!dest)
        return 1;
    BOOL scoped = [dest startAccessingSecurityScopedResource];
    int ok = uxSinkCopy(@(path), dest) && uxSinkCompare(@(path), dest);
    if (scoped)
        [dest stopAccessingSecurityScopedResource];
    return ok;
    }
/* Whether the chosen document still holds exactly the staging file's bytes (UXFileIO.verifySaved):
 * read back again, a piece at a time.  For a path that is no save panel's, whether the file is there. */
int ux_ios_file_matches(const char* path)
    {
    NSURL* dest = gExports[@(path)];
    if (!dest)
        return [[NSFileManager defaultManager] fileExistsAtPath:@(path)] ? 1 : 0;
    BOOL scoped = [dest startAccessingSecurityScopedResource];
    int ok = uxSinkCompare(@(path), dest);
    if (scoped)
        [dest stopAccessingSecurityScopedResource];
    return ok;
    }
void ux_ios_test_sink_spoil(void)
    {
    gSinkSpoil = 1;
    }
/* Tests: whether the export picker is up, which file it was given, and its delegate's answers as
 * UIKit sends them -- a destination chosen (a file URL the test names) or a cancel. */
int ux_ios_test_export_shown(void)
    {
    return gExporter && gExporter.presentingViewController && gExporter.view.window ? 1 : 0;
    }
void ux_ios_test_export_answer(const char* destPath)
    {
    if (!gExporter)
        return;
    if (destPath)
        [gExporter.delegate documentPicker:gExporter didPickDocumentsAtURLs:@[ [NSURL fileURLWithPath:@(destPath)] ]];
    else
        [gExporter.delegate documentPickerWasCancelled:gExporter];
    }

// ── the colour and font pickers: UIColorPickerViewController / UIFontPickerViewController ──
// Modal through a nested run loop, as the document picker.  The colour picker has no Cancel: closing
// it is the choice, so pickColor gives back whatever it holds then (the seed, if the user changed
// nothing).  The font picker chooses a family and, with faces shown, a face; it has no size, so the
// size is the one passed in.
@interface UXColorHost : NSObject <UIColorPickerViewControllerDelegate>
@end
@interface UXFontHost : NSObject <UIFontPickerViewControllerDelegate>
@end
/* A font picker whose selection a test can stand in for: the property is read-only in UIKit, and
 * the delegate reads it exactly as it does after a user's pick. */
@interface UXFontPicker : UIFontPickerViewController
@property(nonatomic, strong) UIFontDescriptor* testPick;
@end
@implementation UXFontPicker
- (UIFontDescriptor*)selectedFontDescriptor
    {
    return self.testPick ? self.testPick : [super selectedFontDescriptor];
    }
@end
static UXColorHost* gColorHost;
static UXFontHost* gFontHost;
static UIColorPickerViewController* gColorPicker;
static UXFontPicker* gFontPicker;
static UIFontDescriptor* gFontPicked;
static int gColorDone, gFontDone;
@implementation UXColorHost
- (void)colorPickerViewControllerDidFinish:(UIColorPickerViewController*)c
    {
    gColorDone = 1;
    }
@end
@implementation UXFontHost
- (void)fontPickerViewControllerDidPickFont:(UIFontPickerViewController*)c
    {
    gFontPicked = c.selectedFontDescriptor;
    gFontDone = 1;
    }
- (void)fontPickerViewControllerDidCancel:(UIFontPickerViewController*)c
    {
    gFontPicked = nil;
    gFontDone = 1;
    }
@end
static void uxPresentModally(UIViewController* vc, int* done)
    {
    *done = 0;
    [gWindow.rootViewController presentViewController:vc animated:NO completion:nil];
    while (!*done)
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.05, false);
    if (vc.presentingViewController)
        [vc dismissViewControllerAnimated:NO completion:nil];
    }
int ux_ios_pick_color(int r, int g, int b, int* outR, int* outG, int* outB)
    {
    if (!gColorHost)
        gColorHost = [UXColorHost new];
    gColorPicker = [UIColorPickerViewController new];
    gColorPicker.delegate = gColorHost;
    gColorPicker.supportsAlpha = NO;
    gColorPicker.selectedColor = [UIColor colorWithRed:r / 255.0 green:g / 255.0 blue:b / 255.0 alpha:1];
    uxPresentModally(gColorPicker, &gColorDone);
    CGFloat cr = 0, cg = 0, cb = 0, ca = 0;
    [gColorPicker.selectedColor getRed:&cr green:&cg blue:&cb alpha:&ca];
    gColorPicker = nil;
    *outR = (int)lround(fmin(fmax(cr, 0), 1) * 255);
    *outG = (int)lround(fmin(fmax(cg, 0), 1) * 255);
    *outB = (int)lround(fmin(fmax(cb, 0), 1) * 255);
    return 1;
    }
int ux_ios_pick_font(int inSize, char* outFamily, int cap, int* outSize, int* outBold, int* outItalic)
    {
    if (!gFontHost)
        gFontHost = [UXFontHost new];
    UIFontPickerViewControllerConfiguration* cfg = [UIFontPickerViewControllerConfiguration new];
    cfg.includeFaces = YES;
    gFontPicker = [[UXFontPicker alloc] initWithConfiguration:cfg];
    gFontPicker.delegate = gFontHost;
    gFontPicked = nil;
    uxPresentModally(gFontPicker, &gFontDone);
    gFontPicker = nil;
    if (!gFontPicked)
        return 0;
    UIFont* f = [UIFont fontWithDescriptor:gFontPicked size:inSize > 0 ? inSize : 12];
    const char* fam = f.familyName.UTF8String;
    if (!fam || (int)strlen(fam) + 1 > cap)
        return 0;
    memcpy(outFamily, fam, strlen(fam) + 1);
    UIFontDescriptorSymbolicTraits t = f.fontDescriptor.symbolicTraits;
    *outSize = inSize;
    *outBold = (t & UIFontDescriptorTraitBold) ? 1 : 0;
    *outItalic = (t & UIFontDescriptorTraitItalic) ? 1 : 0;
    return 1;
    }
/* Tests: whether each picker is up, and its own delegate's answers as UIKit sends them -- a colour
 * set in the picker then the picker closed; a font face picked (by PostScript name) or a cancel. */
int ux_ios_test_color_picker_shown(void)
    {
    return gColorPicker && gColorPicker.presentingViewController && gColorPicker.view.window ? 1 : 0;
    }
void ux_ios_test_color_picker_answer(int r, int g, int b)
    {
    if (!gColorPicker)
        return;
    gColorPicker.selectedColor = [UIColor colorWithRed:r / 255.0 green:g / 255.0 blue:b / 255.0 alpha:1];
    [gColorPicker.delegate colorPickerViewControllerDidFinish:gColorPicker];
    }
int ux_ios_test_font_picker_shown(void)
    {
    return gFontPicker && gFontPicker.presentingViewController && gFontPicker.view.window ? 1 : 0;
    }
void ux_ios_test_font_picker_answer(const char* postscriptName)
    {
    if (!gFontPicker)
        return;
    if (postscriptName)
        {
        gFontPicker.testPick = [UIFontDescriptor fontDescriptorWithName:@(postscriptName) size:0];
        [gFontPicker.delegate fontPickerViewControllerDidPickFont:gFontPicker];
        }
    else
        [gFontPicker.delegate fontPickerViewControllerDidCancel:gFontPicker];
    }

// Dump the last render as a PPM (the mac rig's ux_ak_dump_ppm, iOS edition) —
// the capture pipeline pulls these from the app sandbox.
int ux_ios_dump_ppm(const char* path)
    {
    if (!gPix)
        return 0;
    FILE* f = fopen(path, "wb");
    if (!f)
        return 0;
    fprintf(f, "P6\n%d %d\n255\n", gPixW, gPixH);
    for (int y = 0; y < gPixH; y++)
        for (int x = 0; x < gPixW; x++)
            {
            unsigned char* p = gPix + (y * gPixW + x) * 4;
            fwrite(p, 1, 3, f);
            }
    fclose(f);
    return 1;
    }
int ux_ios_pixel(int x, int y)
    {
    if (!gPix || x < 0 || y < 0 || x >= gPixW || y >= gPixH)
        return -1;
    unsigned char* p = gPix + (y * gPixW + x) * 4;
    return (p[0] << 16) | (p[1] << 8) | p[2];
    }

// ── the app's menus: a "more" button with a UIMenu ─────────────────────────────────────────────
// An iPhone or an iPad has no menu bar, so the app's menus (UXMenu) hang from a "⋯" button at the
// top right of the safe area, above every window: a UIMenu with a submenu per title, shown as the
// button's primary action.  The driver hands the menus over as one string (UXMenuEncode.xc); a
// pick comes back as (title, item), which the driver turns into the same UXEventMenuSelect a
// desktop's menu bar sends.  Checked and disabled states are kept here and the menu rebuilt.
typedef void (*menu_pick_fn)(int, int);
static menu_pick_fn gMenuPick;
static NSMutableArray<NSString*>* gMenuTitles;
static NSMutableArray<NSMutableArray<NSMutableDictionary*>*>* gMenuItems;
static UIButton* gMenuBtn;
void ux_ios_set_menu_pick(void* fn)
    {
    gMenuPick = (menu_pick_fn)fn;
    }
/* The entries [from, to) of title t as menu elements: a separator splits them into inline groups,
 * which UIKit draws with a divider, and a submenu's entries (up to its end mark) become a UIMenu of
 * their own.  UIKit has no disabled state for a UIMenu, so a submenu with nothing enabled shows enabled
 * and its items disabled. */
static NSArray<UIMenuElement*>* menuRange(int t, int from, int to)
    {
    NSMutableArray<UIMenuElement*>* groups = [NSMutableArray new];
    NSMutableArray<UIMenuElement*>* cur = [NSMutableArray new];
    NSArray* items = gMenuItems[t];
    for (int j = from; j < to; j++)
        {
        NSDictionary* it = items[j];
        if ([it[@"end"] boolValue])
            continue;
        if ([it[@"sep"] boolValue])
            {
            if (cur.count)
                [groups addObject:[UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:cur]];
            cur = [NSMutableArray new];
            continue;
            }
        if ([it[@"sub"] boolValue])
            {
            int depth = 1, end = j + 1;
            while (end < to && depth > 0)
                {
                if ([items[end][@"sub"] boolValue])
                    depth++;
                else if ([items[end][@"end"] boolValue])
                    depth--;
                if (depth > 0)
                    end++;
                }
            [cur addObject:[UIMenu menuWithTitle:it[@"text"] children:menuRange(t, j + 1, end)]];
            j = end;
            continue;
            }
        int tt = t, jj = j;
        /* identified "t:j": UIKit copies a menu's children, so the tests find the one shown by name */
        UIAction* a = [UIAction actionWithTitle:it[@"text"] image:nil identifier:[NSString stringWithFormat:@"%d:%d", t, j] handler:^(UIAction* x) {
            if (gMenuPick) gMenuPick(tt, jj);
        }];
        if ([it[@"checked"] boolValue]) a.state = UIMenuElementStateOn;
        if ([it[@"disabled"] boolValue]) a.attributes = UIMenuElementAttributesDisabled;
        [cur addObject:a];
        }
    if (cur.count)
        [groups addObject:[UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:cur]];
    return groups;
    }
static void menuRebuild(void)
    {
    if (!gSafeRoot)
        return;
    if (gMenuTitles.count == 0)
        {
        gMenuBtn.hidden = YES;
        return;
        }
    if (!gMenuBtn)
        {
        gMenuBtn = [UIButton buttonWithType:UIButtonTypeSystem];
        [gMenuBtn setImage:[UIImage systemImageNamed:@"ellipsis.circle"] forState:UIControlStateNormal];
        gMenuBtn.showsMenuAsPrimaryAction = YES;
        gMenuBtn.accessibilityLabel = @"Menu";
        gMenuBtn.translatesAutoresizingMaskIntoConstraints = NO;
        UIView* host = gSafeRoot.superview;
        [host addSubview:gMenuBtn];
        [NSLayoutConstraint activateConstraints:@[
            [gMenuBtn.topAnchor constraintEqualToAnchor:host.safeAreaLayoutGuide.topAnchor constant:2],
            [gMenuBtn.trailingAnchor constraintEqualToAnchor:host.safeAreaLayoutGuide.trailingAnchor constant:-8],
            [gMenuBtn.widthAnchor constraintEqualToConstant:40],
            [gMenuBtn.heightAnchor constraintEqualToConstant:40],
        ]];
        }
    gMenuBtn.hidden = NO;
    [gMenuBtn.superview bringSubviewToFront:gMenuBtn];
    NSMutableArray<UIMenuElement*>* tops = [NSMutableArray new];
    for (NSUInteger t = 0; t < gMenuTitles.count; t++)
        [tops addObject:[UIMenu menuWithTitle:gMenuTitles[t] children:menuRange((int)t, 0, (int)gMenuItems[t].count)]];
    gMenuBtn.menu = [UIMenu menuWithTitle:@"" children:tops];
    }
void ux_ios_menu_set(const char* enc)
    {
    gMenuTitles = [NSMutableArray new];
    gMenuItems = [NSMutableArray new];
    NSString* all = [NSString stringWithUTF8String:enc ? enc : ""];
    for (NSString* group in [all componentsSeparatedByString:@"\x1e"])
        {
        if (group.length == 0)
            continue;
        NSArray<NSString*>* parts = [group componentsSeparatedByString:@"\x1f"];
        [gMenuTitles addObject:parts[0]];
        NSMutableArray* items = [NSMutableArray new];
        for (NSUInteger k = 1; k < parts.count; k++)
            {
            NSString* p = parts[k];
            NSMutableDictionary* it = [NSMutableDictionary new];
            /* \x03 opens a submenu (its own item, encoded as any), \x04 ends it */
            if (p.length && [p characterAtIndex:0] == 4)
                {
                it[@"end"] = @YES;
                [items addObject:it];
                continue;
                }
            if (p.length && [p characterAtIndex:0] == 3)
                {
                it[@"sub"] = @YES;
                p = [p substringFromIndex:1];
                }
            if ([p isEqualToString:@"-"])
                it[@"sep"] = @YES;
            else if (p.length && [p characterAtIndex:0] == 1)
                { it[@"checked"] = @YES; it[@"text"] = [p substringFromIndex:1]; }
            else if (p.length && [p characterAtIndex:0] == 2)
                { it[@"disabled"] = @YES; it[@"text"] = [p substringFromIndex:1]; }
            else
                it[@"text"] = p;
            [items addObject:it];
            }
        [gMenuItems addObject:items];
        }
    menuRebuild();
    }
/* what: 0 checked, 1 enabled */
void ux_ios_menu_state(int t, int j, int what, int on)
    {
    if (t < 0 || t >= (int)gMenuItems.count || j < 0 || j >= (int)gMenuItems[t].count)
        return;
    NSMutableDictionary* it = gMenuItems[t][j];
    if (what == 0) it[@"checked"] = @(on != 0);
    else it[@"disabled"] = @(on == 0);
    menuRebuild();
    }
/* Tests: the button is up; the menu's titles; an item as the menu shows it (1 there, 2 checked,
 * 4 disabled); and a USER's pick (the action's own handler, as UIKit calls it). */
/* The action for (t, j) in the menu the button shows, and the titles of the menus holding it (its
 * title down; inline groups, the separators' sections, are not counted). */
static UIAction* menuFindIn(UIMenu* m, NSString* want, NSMutableArray<NSString*>* path)
    {
    for (UIMenuElement* e in m.children)
        {
        if ([e isKindOfClass:[UIAction class]] && [((UIAction*)e).identifier isEqualToString:want])
            return (UIAction*)e;
        if ([e isKindOfClass:[UIMenu class]])
            {
            UIMenu* sub = (UIMenu*)e;
            BOOL inl = (sub.options & UIMenuOptionsDisplayInline) != 0;
            if (!inl)
                [path addObject:sub.title];
            UIAction* a = menuFindIn(sub, want, path);
            if (a)
                return a;
            if (!inl)
                [path removeLastObject];
            }
        }
    return nil;
    }
static UIAction* menuAction(int t, int j)
    {
    return gMenuBtn.menu ? menuFindIn(gMenuBtn.menu, [NSString stringWithFormat:@"%d:%d", t, j], [NSMutableArray new]) : nil;
    }
int ux_ios_test_menu_where(int t, int j, char* out, int cap)
    {
    if (cap > 0)
        out[0] = 0;
    NSMutableArray<NSString*>* path = [NSMutableArray new];
    if (!gMenuBtn.menu || !menuFindIn(gMenuBtn.menu, [NSString stringWithFormat:@"%d:%d", t, j], path))
        return 0;
    snprintf(out, (size_t)cap, "%s", [[path componentsJoinedByString:@">"] UTF8String]);
    return 1;
    }
int ux_ios_test_menu_shown(void)
    {
    return gMenuBtn && !gMenuBtn.hidden && gMenuBtn.window ? (int)gMenuBtn.menu.children.count : 0;
    }
int ux_ios_test_menu_title_is(int t, const char* want)
    {
    if (!gMenuBtn.menu || t >= (int)gMenuBtn.menu.children.count) return 0;
    return [gMenuBtn.menu.children[t].title isEqualToString:[NSString stringWithUTF8String:want]];
    }
int ux_ios_test_menu_item(int t, int j)
    {
    UIAction* a = menuAction(t, j);
    if (!a) return 0;
    return 1 | (a.state == UIMenuElementStateOn ? 2 : 0) | ((a.attributes & UIMenuElementAttributesDisabled) ? 4 : 0);
    }
void ux_ios_test_menu_pick(int t, int j)
    {
    UIAction* a = menuAction(t, j);
    if (a && !(a.attributes & UIMenuElementAttributesDisabled) && gMenuPick)
        gMenuPick(t, j); /* exactly what the action's handler does */
    }

// ── the native table: UITableView ───────────────────────────────────────────────────────────
// A UXTableView realized as a real UITableView.  Like AppKit's NSTableView it holds no data: the
// row count and each cell's text come from the peer UXTableView through hooks (the datasource that
// feeds the drawn table).  A row is one cell with a label per UXKit column, at the columns' widths;
// the titles, if any, are the table's header view.  A selection the user taps goes back through the
// selectset hook; one the app makes is pushed in, muted so it does not echo.
typedef int (*tbl_rows_fn)(void*);
typedef const char* (*tbl_cell_fn)(void*, int, int);
typedef int (*tbl_cols_fn)(void*);
typedef const char* (*tbl_title_fn)(void*, int);
typedef int (*tbl_width_fn)(void*, int);
typedef int (*tbl_multi_fn)(void*);
typedef void (*tbl_selset_fn)(void*, int*, int);
typedef int (*tbl_rowint_fn)(void*, int);
typedef void (*tbl_toggle_fn)(void*, int);
static tbl_rowint_fn gTblLevel, gTblDisclosure;
static tbl_toggle_fn gTblToggle;
/* An OUTLINE is the same list: its flattened visible rows, each indented by its depth, with a
 * chevron for an item that can open.  A tap on the chevron opens or shuts it in the model. */
void ux_ios_set_outline_hooks(void* level, void* disclosure, void* toggle)
    {
    gTblLevel = (tbl_rowint_fn)level;
    gTblDisclosure = (tbl_rowint_fn)disclosure;
    gTblToggle = (tbl_toggle_fn)toggle;
    }
/* The source-list look (UXOutlineView.setSourceList), by row: whether the outline wants it, a row's
 * badge, whether it is a group heading, and its icon as an SF Symbol name. */
typedef int (*tbl_peerint_fn)(void*);
typedef const char* (*tbl_rowstr_fn)(void*, int);
static tbl_peerint_fn gTblIsSL;
static tbl_rowstr_fn gTblBadge, gTblIcon;
static tbl_rowint_fn gTblGroup;
void ux_ios_set_sourcelist_hooks(void* isSourceList, void* badge, void* group, void* icon)
    {
    gTblIsSL = (tbl_peerint_fn)isSourceList;
    gTblBadge = (tbl_rowstr_fn)badge;
    gTblGroup = (tbl_rowint_fn)group;
    gTblIcon = (tbl_rowstr_fn)icon;
    }
#define UX_TBL_SL_ROW_H 44
#define UX_TBL_INDENT 16
#define UX_TBL_CHEVRON 22
static tbl_rows_fn gTblRows;
static tbl_cell_fn gTblCell;
static tbl_cols_fn gTblCols;
static tbl_title_fn gTblTitle;
static tbl_width_fn gTblWidth;
static tbl_multi_fn gTblMulti;
static tbl_selset_fn gTblSelSet;
void ux_ios_set_table_hooks(void* rows, void* cell, void* cols, void* title, void* width, void* multi, void* selset)
    {
    gTblRows = (tbl_rows_fn)rows;
    gTblCell = (tbl_cell_fn)cell;
    gTblCols = (tbl_cols_fn)cols;
    gTblTitle = (tbl_title_fn)title;
    gTblWidth = (tbl_width_fn)width;
    gTblMulti = (tbl_multi_fn)multi;
    gTblSelSet = (tbl_selset_fn)selset;
    }
#define UX_TBL_ROW_H 32
/* Cells that draw themselves (UXTableDataSource.viewForCell / attributedValueForCell): a view in the
   column's place whose drawRect hands its surface to the toolkit, which draws the table's own cell
   there; and rows of their own heights (heightOfRow). */
typedef int (*tbl_drawn_fn)(void* peer, int row, int col);
typedef void (*tbl_drawcell_fn)(void* peer, int row, int col, int w, int h);
static tbl_drawn_fn gTblDrawn;
static tbl_drawcell_fn gTblDrawCell;
static tbl_rowint_fn gTblHeight;
void ux_ios_set_table_cell_hooks(void* drawn, void* drawcell, void* height)
    {
    gTblDrawn = (tbl_drawn_fn)drawn;
    gTblDrawCell = (tbl_drawcell_fn)drawcell;
    gTblHeight = (tbl_rowint_fn)height;
    }
@interface UXCellDrawView : UIView
@property(nonatomic) void* peer;
@property(nonatomic) int row, col;
@end
@implementation UXCellDrawView
- (void)drawRect:(CGRect)dirty
    {
    if (!self.peer || !gTblDrawCell)
        return;
    CGContextRef was = gCtx;
    gCtx = UIGraphicsGetCurrentContext();
    gTblDrawCell(self.peer, self.row, self.col, (int)self.bounds.size.width, (int)self.bounds.size.height);
    gCtx = was;
    }
@end
/* Pull to refresh: the table's UIRefreshControl tells the toolkit the user pulled. */
typedef void (*tbl_refresh_fn)(void* peer);
static tbl_refresh_fn gTblRefresh;
void ux_ios_set_table_refresh_hook(void* fn)
    {
    gTblRefresh = (tbl_refresh_fn)fn;
    }
/* Swipe actions (UXTableDataSource.swipeActionsForRow): how many an edge of a row has, each one's
 * title, colour and style (bit 0 destructive), and the one chosen.  The model lists them left to right. */
typedef int (*swipe_count_fn)(void* peer, int row, int leading);
typedef const char* (*swipe_title_fn)(void* peer, int row, int leading, int k);
typedef int (*swipe_int_fn)(void* peer, int row, int leading, int k);
typedef void (*swipe_chose_fn)(void* peer, int row, int leading, int k);
static swipe_count_fn gSwCount;
static swipe_title_fn gSwTitle;
static swipe_int_fn gSwColor, gSwStyle;
static swipe_chose_fn gSwChose;
void ux_ios_set_table_swipe_hooks(void* count, void* title, void* color, void* style, void* chose)
    {
    gSwCount = (swipe_count_fn)count;
    gSwTitle = (swipe_title_fn)title;
    gSwColor = (swipe_int_fn)color;
    gSwStyle = (swipe_int_fn)style;
    gSwChose = (swipe_chose_fn)chose;
    }
/* A row's context menu (UXTableView.showRowMenu): a long press on a row asks the toolkit for the row's
   menu at the press, in the window's terms; VoiceOver's "Show menu" action on a cell asks for that row's.
   The toolkit shows it (ux_ios_menu_popup). */
typedef int (*tbl_menu_fn)(void* peer, int row, int x, int y);
static tbl_menu_fn gTblMenu;
void ux_ios_set_table_menu_hook(void* fn)
    {
    gTblMenu = (tbl_menu_fn)fn;
    }
@interface UXTableHost : NSObject <UITableViewDataSource, UITableViewDelegate>
@property(nonatomic) void* peer;
@property(nonatomic) int handle;
@property(nonatomic) BOOL outline;
@property(nonatomic, weak) UITableView* table;
@end
// An SF Symbol image from a "|"-separated list, newest first (UXIcon.sfSymbol): the first symbol
// this iOS has, or nil.
static UIImage* ios_symbol_image(const char* syms)
    {
    if (!syms || !syms[0])
        return nil;
    for (NSString* one in [[NSString stringWithUTF8String:syms] componentsSeparatedByString:@"|"])
        {
        UIImage* im = [one length] ? [UIImage systemImageNamed:one] : nil;
        if (im)
            return im;
        }
    return nil;
    }
@implementation UXTableHost
/* Row r's menu at point p of the table. */
- (BOOL)menuForRow:(int)r at:(CGPoint)p
    {
    UIView* win = (self.handle > 0 && self.handle < UXIOS_MAXW) ? gWin[self.handle] : nil;
    if (!gTblMenu || !win || r < 0 || !self.table)
        return NO;
    CGPoint w = [self.table convertPoint:p toView:win];
    return gTblMenu(self.peer, r, (int)w.x, (int)w.y) ? YES : NO;
    }
- (void)menuPress:(UILongPressGestureRecognizer*)g
    {
    if (g.state != UIGestureRecognizerStateBegan)
        return;
    CGPoint p = [g locationInView:self.table];
    NSIndexPath* ip = [self.table indexPathForRowAtPoint:p];
    if (ip)
        [self menuForRow:(int)ip.row at:p];
    }
- (NSInteger)tableView:(UITableView*)tv numberOfRowsInSection:(NSInteger)section
    {
    return gTblRows ? gTblRows(self.peer) : 0;
    }
- (UITableViewCell*)tableView:(UITableView*)tv cellForRowAtIndexPath:(NSIndexPath*)ip
    {
    UITableViewCell* cell = [tv dequeueReusableCellWithIdentifier:@"ux"];
    if (!cell)
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"ux"];
    int ncols = gTblCols ? gTblCols(self.peer) : 1;
    if (ncols < 1)
        ncols = 1;
    /* an outline row: indented by its depth, a chevron in front of an item that can open */
    CGFloat x = 16;
    if (self.outline)
        {
        int level = gTblLevel ? gTblLevel(self.peer, (int)ip.row) : 0;
        int disc = gTblDisclosure ? gTblDisclosure(self.peer, (int)ip.row) : 0;
        x += level * UX_TBL_INDENT;
        UIButton* chev = (UIButton*)[cell.contentView viewWithTag:200];
        if (!chev)
            {
            chev = [UIButton buttonWithType:UIButtonTypeSystem];
            chev.tag = 200;
            [chev addTarget:self action:@selector(disclose:) forControlEvents:UIControlEventTouchUpInside];
            [cell.contentView addSubview:chev];
            }
        chev.frame = CGRectMake(x - 4, 0, UX_TBL_CHEVRON + 4,
                                (self.outline && gTblIsSL && gTblIsSL(self.peer)) ? UX_TBL_SL_ROW_H : UX_TBL_ROW_H);
        chev.hidden = (disc & 1) == 0;
        [chev setImage:[UIImage systemImageNamed:(disc & 2) ? @"chevron.down" : @"chevron.right"]
              forState:UIControlStateNormal];
        x += UX_TBL_CHEVRON;
        }
    /* the source-list look: an SF Symbol before the title (tag 300), the badge as a grey count at the
       right (tag 301), a heading small and grey and never selected */
    BOOL sl = self.outline && gTblIsSL && gTblIsSL(self.peer);
    BOOL group = sl && gTblGroup && gTblGroup(self.peer, (int)ip.row);
    UIImageView* icon = (UIImageView*)[cell.contentView viewWithTag:300];
    UILabel* badge = (UILabel*)[cell.contentView viewWithTag:301];
    if (sl && !icon)
        {
        icon = [UIImageView new];
        icon.tag = 300;
        icon.contentMode = UIViewContentModeScaleAspectFit;
        [cell.contentView addSubview:icon];
        badge = [UILabel new];
        badge.tag = 301;
        badge.textAlignment = NSTextAlignmentRight;
        badge.textColor = UIColor.secondaryLabelColor;
        badge.font = [UIFont systemFontOfSize:15];
        [cell.contentView addSubview:badge];
        }
    const char* sym = (sl && !group && gTblIcon) ? gTblIcon(self.peer, (int)ip.row) : NULL;
    UIImage* im = ios_symbol_image(sym);
    icon.hidden = im == nil;
    icon.image = im;
    CGFloat rowH = sl ? UX_TBL_SL_ROW_H : UX_TBL_ROW_H;
    if (im)
        {
        icon.frame = CGRectMake(x, (rowH - 22) / 2, 24, 22);
        x += 32;
        }
    const char* b = (sl && !group && gTblBadge) ? gTblBadge(self.peer, (int)ip.row) : NULL;
    badge.hidden = !(b && b[0]);
    badge.text = (b && b[0]) ? [NSString stringWithUTF8String:b] : @"";
    badge.frame = CGRectMake(tv.bounds.size.width - 76, 0, 60, rowH);
    cell.selectionStyle = group ? UITableViewCellSelectionStyleNone : UITableViewCellSelectionStyleDefault;
    cell.backgroundColor = sl ? UIColor.secondarySystemBackgroundColor : nil;
    /* one label per column, kept by tag 100 + column */
    for (int c = 0; c < ncols; c++)
        {
        UILabel* l = (UILabel*)[cell.contentView viewWithTag:100 + c];
        if (!l)
            {
            l = [UILabel new];
            l.tag = 100 + c;
            l.font = [UIFont systemFontOfSize:15];
            [cell.contentView addSubview:l];
            }
        int w = gTblWidth ? gTblWidth(self.peer, c) : 80;
        if (c == ncols - 1)
            w = (int)(tv.bounds.size.width - x - 8 - ((b && b[0]) ? 70 : 0));
        int th = gTblHeight ? gTblHeight(self.peer, (int)ip.row) : 0;
        if (th > 0)
            rowH = th;
        l.frame = CGRectMake(x, 0, w > 0 ? w : 40, rowH);
        /* a cell that draws itself: its view in the label's place */
        BOOL drawn = gTblDrawn && gTblDrawn(self.peer, (int)ip.row, c);
        UXCellDrawView* dv = (UXCellDrawView*)[cell.contentView viewWithTag:500 + c];
        if (drawn && !dv)
            {
            dv = [UXCellDrawView new];
            dv.tag = 500 + c;
            dv.backgroundColor = UIColor.clearColor;
            [cell.contentView addSubview:dv];
            }
        l.hidden = drawn;
        dv.hidden = !drawn;
        if (drawn)
            {
            dv.peer = self.peer;
            dv.row = (int)ip.row;
            dv.col = c;
            dv.frame = CGRectMake(x, 0, w > 0 ? w : 40, rowH);
            [dv setNeedsDisplay];
            }
        l.font = group ? [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold] : [UIFont systemFontOfSize:sl ? 17 : 15];
        l.textColor = group ? UIColor.secondaryLabelColor : UIColor.labelColor;
        const char* t = gTblCell ? gTblCell(self.peer, (int)ip.row, c) : "";
        l.text = [NSString stringWithUTF8String:t ? t : ""];
        x += w;
        }
    /* VoiceOver's "Show menu" (an action on the cell): the row's context menu, at the cell's start */
    if (gTblMenu)
        {
        __weak UXTableHost* weakSelf = self;
        int row = (int)ip.row;
        __weak UITableView* wtv = tv;
        UIAccessibilityCustomAction* act = [[UIAccessibilityCustomAction alloc]
            initWithName:@"Show menu"
           actionHandler:^BOOL(UIAccessibilityCustomAction* a) {
             CGRect r = [wtv rectForRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:0]];
             return [weakSelf menuForRow:row at:CGPointMake(CGRectGetMinX(r) + 16, CGRectGetMidY(r))];
           }];
        cell.accessibilityCustomActions = @[ act ];
        }
    return cell;
    }
- (void)disclose:(UIButton*)chev
    {
    UITableView* tv = self.table;
    NSIndexPath* ip = [tv indexPathForRowAtPoint:[chev convertPoint:CGPointMake(2, 2) toView:tv]];
    if (ip && gTblToggle)
        gTblToggle(self.peer, (int)ip.row); /* the model re-flattens; the display pass reloads */
    }
- (void)report:(UITableView*)tv
    {
    if (!gTblSelSet || tv.tag)
        return; /* tag != 0: an app push in progress, not the user's */
    NSArray<NSIndexPath*>* sel = tv.indexPathsForSelectedRows;
    int n = (int)sel.count;
    int* rows = calloc(n > 0 ? n : 1, sizeof(int));
    for (int i = 0; i < n; i++)
        rows[i] = (int)sel[i].row;
    gTblSelSet(self.peer, rows, n);
    free(rows);
    }
/* a row of its own height (heightOfRow), else the table's */
- (CGFloat)tableView:(UITableView*)tv heightForRowAtIndexPath:(NSIndexPath*)ip
    {
    int h = gTblHeight ? gTblHeight(self.peer, (int)ip.row) : 0;
    return h > 0 ? (CGFloat)h : tv.rowHeight;
    }
/* a source list's heading is never selected (a tap on its chevron opens or shuts it) */
- (NSIndexPath*)tableView:(UITableView*)tv willSelectRowAtIndexPath:(NSIndexPath*)ip
    {
    if (self.outline && gTblIsSL && gTblIsSL(self.peer) && gTblGroup && gTblGroup(self.peer, (int)ip.row))
        return nil;
    return ip;
    }
- (void)tableView:(UITableView*)tv didSelectRowAtIndexPath:(NSIndexPath*)ip
    {
    [self report:tv];
    }
- (void)tableView:(UITableView*)tv didDeselectRowAtIndexPath:(NSIndexPath*)ip
    {
    [self report:tv];
    }
/* UIKit lists an edge's actions from the edge inward: the trailing ones reversed from the model's
 * left-to-right order.  A destructive action at the edge is taken by a full swipe, as Mail's Delete. */
- (UISwipeActionsConfiguration*)swipe:(NSIndexPath*)ip leading:(int)leading
    {
    int n = (self.peer && gSwCount) ? gSwCount(self.peer, (int)ip.row, leading) : 0;
    if (n <= 0)
        return [UISwipeActionsConfiguration configurationWithActions:@[]];
    NSMutableArray* acts = [NSMutableArray array];
    void* peer = self.peer;
    int row = (int)ip.row;
    for (int i = 0; i < n; i++)
        {
        int k = leading ? i : n - 1 - i;
        int destructive = gSwStyle ? (gSwStyle(peer, row, leading, k) & 1) : 0;
        NSString* t = [NSString stringWithUTF8String:gSwTitle ? gSwTitle(peer, row, leading, k) : ""];
        UIContextualAction* a = [UIContextualAction
            contextualActionWithStyle:destructive ? UIContextualActionStyleDestructive : UIContextualActionStyleNormal
                                title:t
                              handler:^(UIContextualAction* ac, UIView* v, void (^done)(BOOL)) {
                                  if (gSwChose)
                                      gSwChose(peer, row, leading, k);
                                  done(YES);
                              }];
        int rgb = gSwColor ? gSwColor(peer, row, leading, k) : 0;
        a.backgroundColor = [UIColor colorWithRed:((rgb >> 16) & 255) / 255.0 green:((rgb >> 8) & 255) / 255.0 blue:(rgb & 255) / 255.0 alpha:1];
        [acts addObject:a];
        }
    UISwipeActionsConfiguration* c = [UISwipeActionsConfiguration configurationWithActions:acts];
    UIContextualAction* edge = acts.firstObject;
    c.performsFirstActionWithFullSwipe = edge.style == UIContextualActionStyleDestructive;
    return c;
    }
- (UISwipeActionsConfiguration*)tableView:(UITableView*)tv trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath*)ip
    {
    return [self swipe:ip leading:0];
    }
- (UISwipeActionsConfiguration*)tableView:(UITableView*)tv leadingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath*)ip
    {
    return [self swipe:ip leading:1];
    }
- (void)refreshPulled:(UIRefreshControl*)rc
    {
    if (gTblRefresh)
        gTblRefresh(self.peer);
    }
@end
static NSMutableArray* gTblHosts; /* the hosts are the tables' (weak) data sources: keep them */
static UIView* tblHeader(void* peer, CGFloat width)
    {
    int ncols = gTblCols ? gTblCols(peer) : 0;
    BOOL any = NO;
    for (int c = 0; c < ncols; c++)
        if (gTblTitle && gTblTitle(peer, c) && gTblTitle(peer, c)[0])
            any = YES;
    if (!any)
        return nil;
    UIView* h = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, 28)];
    h.backgroundColor = UIColor.secondarySystemBackgroundColor;
    CGFloat x = 16;
    for (int c = 0; c < ncols; c++)
        {
        int w = gTblWidth ? gTblWidth(peer, c) : 80;
        UILabel* l = [[UILabel alloc] initWithFrame:CGRectMake(x, 0, w, 28)];
        l.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
        l.textColor = UIColor.secondaryLabelColor;
        l.text = [NSString stringWithUTF8String:gTblTitle(peer, c) ? gTblTitle(peer, c) : ""];
        [h addSubview:l];
        x += w;
        }
    return h;
    }
void ux_ios_make_table(int handle, int node, int x, int y, int w, int h, void* peer, int outline)
    {
    if (!UX_NODE_OK(handle, node)) return;
    UITableView* tv = [[UITableView alloc] initWithFrame:CGRectMake(x, y, w, h) style:UITableViewStylePlain];
    UXTableHost* host = [UXTableHost new];
    host.peer = peer;
    host.handle = handle;
    host.outline = outline != 0;
    host.table = tv;
    UILongPressGestureRecognizer* lp = [[UILongPressGestureRecognizer alloc] initWithTarget:host action:@selector(menuPress:)];
    [tv addGestureRecognizer:lp]; /* a row's context menu */
    if (!gTblHosts)
        gTblHosts = [NSMutableArray new];
    [gTblHosts addObject:host];
    tv.dataSource = host;
    tv.delegate = host;
    tv.rowHeight = UX_TBL_ROW_H;
    tv.allowsMultipleSelection = gTblMulti ? (gTblMulti(peer) != 0) : NO;
    tv.tableHeaderView = tblHeader(peer, w);
    [gWin[handle] addSubview:tv];
    gCtl[handle][node] = tv;
    }
/* For tests: a long press on row `row` of the native table at node (its middle), as the recognizer
   reports one; and VoiceOver's "Show menu" on that row's cell.  1 if the toolkit showed a menu. */
int ux_ios_test_table_long_press(int handle, int node, int row)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    UITableView* tv = (UITableView*)gCtl[handle][node];
    if (![tv isKindOfClass:UITableView.class])
        return 0;
    UXTableHost* host = (UXTableHost*)tv.delegate;
    [tv layoutIfNeeded];
    CGRect r = [tv rectForRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:0]];
    return [host menuForRow:row at:CGPointMake(CGRectGetMidX(r), CGRectGetMidY(r))] ? 1 : 0;
    }
int ux_ios_test_table_show_menu(int handle, int node, int row)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    UITableView* tv = (UITableView*)gCtl[handle][node];
    if (![tv isKindOfClass:UITableView.class])
        return 0;
    [tv layoutIfNeeded];
    UITableViewCell* c = [tv.dataSource tableView:tv cellForRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:0]];
    UIAccessibilityCustomAction* act = c.accessibilityCustomActions.firstObject;
    return (act && [act.name isEqualToString:@"Show menu"] && act.actionHandler(act)) ? 1 : 0;
    }
/* For tests: whether the native table lets several rows be selected (-1: none there). */
int ux_ios_test_table_multi(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    UITableView* tv = (UITableView*)gCtl[handle][node];
    return [tv isKindOfClass:UITableView.class] ? (tv.allowsMultipleSelection ? 1 : 0) : -1;
    }
void ux_ios_table_reload(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node)) return;
    UITableView* tv = (UITableView*)gCtl[handle][node];
    if ([tv isKindOfClass:UITableView.class])
        {
        NSArray* keep = tv.indexPathsForSelectedRows;
        UXTableHost* host = (UXTableHost*)tv.dataSource;
        /* allowsMultipleSelection set (or cleared) since the table was made */
        BOOL multi = gTblMulti && host.peer ? (gTblMulti(host.peer) != 0) : NO;
        if (tv.allowsMultipleSelection != multi)
            tv.allowsMultipleSelection = multi;
        BOOL sl = host.outline && gTblIsSL && gTblIsSL(host.peer);
        tv.rowHeight = sl ? UX_TBL_SL_ROW_H : UX_TBL_ROW_H;
        tv.backgroundColor = sl ? UIColor.secondarySystemBackgroundColor : UIColor.systemBackgroundColor;
        if (sl)
            tv.tableHeaderView = nil;
        tv.tag = 1;
        [tv reloadData];
        for (NSIndexPath* ip in keep)
            if (ip.row < [tv numberOfRowsInSection:0])
                [tv selectRowAtIndexPath:ip animated:NO scrollPosition:UITableViewScrollPositionNone];
        tv.tag = 0;
        }
    }
/* Pull to refresh on a table: give it a UIRefreshControl (once), and start or stop its spinner. */
void ux_ios_table_attach_refresh(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node)) return;
    UITableView* tv = (UITableView*)gCtl[handle][node];
    if (![tv isKindOfClass:UITableView.class] || tv.refreshControl)
        return;
    UIRefreshControl* rc = [UIRefreshControl new];
    [rc addTarget:tv.dataSource action:@selector(refreshPulled:) forControlEvents:UIControlEventValueChanged];
    tv.refreshControl = rc;
    }
void ux_ios_table_set_refreshing(int handle, int node, int on)
    {
    if (!UX_NODE_OK(handle, node)) return;
    UITableView* tv = (UITableView*)gCtl[handle][node];
    if (![tv isKindOfClass:UITableView.class] || !tv.refreshControl)
        return;
    if (on && !tv.refreshControl.refreshing)
        [tv.refreshControl beginRefreshing];
    else if (!on && tv.refreshControl.refreshing)
        [tv.refreshControl endRefreshing];
    }
/* Tests: a row's swipe configuration as UIKit gets it, its actions' titles from the edge inward joined
 * by "|" with "!" before a destructive one and "*" after the one a full swipe takes; and choosing the
 * kth (from the edge), as a tap on it does. */
int ux_ios_test_table_swipe(int handle, int node, int row, int leading, char* out, int cap)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    if (cap > 0)
        out[0] = 0;
    UITableView* tv = (UITableView*)gCtl[handle][node];
    if (![tv isKindOfClass:UITableView.class])
        return 0;
    UXTableHost* host = (UXTableHost*)tv.dataSource;
    UISwipeActionsConfiguration* c = [host swipe:[NSIndexPath indexPathForRow:row inSection:0] leading:leading];
    NSMutableString* s = [NSMutableString string];
    for (UIContextualAction* a in c.actions)
        {
        if (s.length)
            [s appendString:@"|"];
        [s appendFormat:@"%@%@", a.style == UIContextualActionStyleDestructive ? @"!" : @"", a.title];
        if (a == c.actions.firstObject && c.performsFirstActionWithFullSwipe)
            [s appendString:@"*"];
        }
    snprintf(out, (size_t)cap, "%s", s.UTF8String);
    return (int)c.actions.count;
    }
void ux_ios_test_table_swipe_tap(int handle, int node, int row, int leading, int k)
    {
    if (!UX_NODE_OK(handle, node)) return;
    UITableView* tv = (UITableView*)gCtl[handle][node];
    if (![tv isKindOfClass:UITableView.class])
        return;
    UXTableHost* host = (UXTableHost*)tv.dataSource;
    UISwipeActionsConfiguration* c = [host swipe:[NSIndexPath indexPathForRow:row inSection:0] leading:leading];
    if (k < 0 || k >= (int)c.actions.count)
        return;
    UIContextualAction* a = c.actions[k];
    a.handler(a, tv, ^(BOOL done) { (void)done; });
    }
/* Tests: 1 when the table has a refresh control (2 while it spins), -1 with none; and a pull, sent as
 * the control's value change, as the gesture sends it. */
int ux_ios_test_table_refresh_state(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    UITableView* tv = (UITableView*)gCtl[handle][node];
    if (![tv isKindOfClass:UITableView.class] || !tv.refreshControl)
        return -1;
    return tv.refreshControl.refreshing ? 2 : 1;
    }
void ux_ios_test_table_pull(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node)) return;
    UITableView* tv = (UITableView*)gCtl[handle][node];
    if (![tv isKindOfClass:UITableView.class] || !tv.refreshControl)
        return;
    [tv.refreshControl beginRefreshing];
    [tv.refreshControl sendActionsForControlEvents:UIControlEventValueChanged];
    }
/* The app's selection, pushed in (programmatic selection never calls the delegate, and the tag
 * mutes it anyway). */
/* Scroll the native table at node the least that brings row into view. */
void ux_ios_table_scroll_to(int handle, int node, int row)
    {
    if (!UX_NODE_OK(handle, node)) return;
    UITableView* tv = (UITableView*)gCtl[handle][node];
    if (![tv isKindOfClass:UITableView.class] || row < 0 || row >= [tv numberOfRowsInSection:0])
        return;
    [tv layoutIfNeeded];
    [tv scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:0] atScrollPosition:UITableViewScrollPositionNone animated:NO];
    }
/* For tests: the rows the native table at node shows whole (first, last), or -1, -1. */
void ux_ios_test_table_visible_rows(int handle, int node, int* first, int* last)
    {
    if (!UX_NODE_OK(handle, node)) return;
    *first = -1;
    *last = -1;
    UITableView* tv = (UITableView*)gCtl[handle][node];
    if (![tv isKindOfClass:UITableView.class])
        return;
    [tv layoutIfNeeded];
    CGRect vis = CGRectMake(tv.contentOffset.x, tv.contentOffset.y + tv.adjustedContentInset.top, tv.bounds.size.width,
                            tv.bounds.size.height - tv.adjustedContentInset.top - tv.adjustedContentInset.bottom);
    for (NSIndexPath* ip in tv.indexPathsForVisibleRows)
        {
        CGRect r = [tv rectForRowAtIndexPath:ip];
        if (!CGRectContainsRect(vis, r))
            continue;
        if (*first < 0 || ip.row < *first)
            *first = (int)ip.row;
        if (ip.row > *last)
            *last = (int)ip.row;
        }
    }
void ux_ios_table_select(int handle, int node, int* rows, int n)
    {
    if (!UX_NODE_OK(handle, node)) return;
    UITableView* tv = (UITableView*)gCtl[handle][node];
    if (![tv isKindOfClass:UITableView.class])
        return;
    tv.tag = 1;
    for (NSIndexPath* ip in tv.indexPathsForSelectedRows)
        [tv deselectRowAtIndexPath:ip animated:NO];
    for (int i = 0; i < n; i++)
        if (rows[i] < [tv numberOfRowsInSection:0])
            [tv selectRowAtIndexPath:[NSIndexPath indexPathForRow:rows[i] inSection:0] animated:NO
                      scrollPosition:UITableViewScrollPositionNone];
    tv.tag = 0;
    }
/* Tests: the view's row count, whether a row is selected in it, a cell's text as the cell shows it,
 * and a USER's tap on a row (select, then the delegate, as UIKit does for a tap). */
int ux_ios_test_table_rows(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    UITableView* tv = (UITableView*)gCtl[handle][node];
    return [tv isKindOfClass:UITableView.class] ? (int)[tv numberOfRowsInSection:0] : -1;
    }
int ux_ios_test_table_selected(int handle, int node, int row)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    UITableView* tv = (UITableView*)gCtl[handle][node];
    for (NSIndexPath* ip in tv.indexPathsForSelectedRows)
        if (ip.row == row)
            return 1;
    return 0;
    }
int ux_ios_test_table_cell_is(int handle, int node, int row, int col, const char* want)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    UITableView* tv = (UITableView*)gCtl[handle][node];
    UITableViewCell* cell = [tv.dataSource tableView:tv cellForRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:0]];
    UILabel* l = (UILabel*)[cell.contentView viewWithTag:100 + col];
    return l && [l.text isEqualToString:[NSString stringWithUTF8String:want]];
    }
/* Tests: an outline row's chevron as shown (0 none, 1 closed, 2 open) and its indent (the first
 * column's x), and a USER's tap on the chevron (the button's own action, as a touch sends it). */
int ux_ios_test_table_chevron(int handle, int node, int row)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    UITableView* tv = (UITableView*)gCtl[handle][node];
    UITableViewCell* cell = [tv.dataSource tableView:tv cellForRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:0]];
    UIButton* chev = (UIButton*)[cell.contentView viewWithTag:200];
    if (!chev || chev.hidden)
        return 0;
    UIImage* down = [UIImage systemImageNamed:@"chevron.down"];
    return [[chev imageForState:UIControlStateNormal] isEqual:down] ? 2 : 1;
    }
int ux_ios_test_table_indent(int handle, int node, int row)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    UITableView* tv = (UITableView*)gCtl[handle][node];
    UITableViewCell* cell = [tv.dataSource tableView:tv cellForRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:0]];
    return (int)[cell.contentView viewWithTag:100].frame.origin.x;
    }
void ux_ios_test_table_disclose(int handle, int node, int row)
    {
    if (!UX_NODE_OK(handle, node)) return;
    UITableView* tv = (UITableView*)gCtl[handle][node];
    [tv layoutIfNeeded];
    UITableViewCell* cell = [tv cellForRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:0]];
    [(UIButton*)[cell.contentView viewWithTag:200] sendActionsForControlEvents:UIControlEventTouchUpInside];
    }
int ux_ios_test_table_shown(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    UITableView* tv = (UITableView*)gCtl[handle][node];
    if (![tv isKindOfClass:UITableView.class])
        return -1;
    /* ask the data source afresh (a cached count would hide a source that has gone away) */
    [tv reloadData];
    [tv layoutIfNeeded];
    return (int)tv.visibleCells.count;
    }
void ux_ios_test_table_tap(int handle, int node, int row)
    {
    if (!UX_NODE_OK(handle, node)) return;
    UITableView* tv = (UITableView*)gCtl[handle][node];
    NSIndexPath* ip = [NSIndexPath indexPathForRow:row inSection:0];
    if (!tv.allowsMultipleSelection)
        for (NSIndexPath* o in tv.indexPathsForSelectedRows)
            [tv deselectRowAtIndexPath:o animated:NO];
    [tv selectRowAtIndexPath:ip animated:NO scrollPosition:UITableViewScrollPositionNone];
    [tv.delegate tableView:tv didSelectRowAtIndexPath:ip];
    }

// ── native navigation: a real UINavigationController (UXNB v2 §5) ──────────────────────────────
// UXNavigationController hands its pushes and pops here, and the platform does the rest: the bar,
// the Back button (titled with the form underneath), the push animation and the interactive
// edge-swipe.  A pop the USER makes (Back, a completed swipe) is reported back through gNavPopped.
//
// HOW ONE DRAWN WINDOW LIVES IN A STACK OF VIEW CONTROLLERS.  UXKit draws a window's whole tree into
// one container view (gWin), native controls on top.  The navigation controller covers the nav's rect
// of that window; the LIVE container sits in the TOP view controller's view, offset so that it stays
// exactly where it was on screen (the view controller's view starts below the bar and clips, so the
// drawn content's bar strip is hidden under the native bar).  The forms underneath are SNAPSHOTS of
// the container taken as they were covered -- which is what an edge-swipe reveals, and what a pop
// slides back to.  When a pop completes, the live container moves into the revealed view controller
// and its snapshot is dropped once the re-revealed form has redrawn.
@interface UXNavHost : NSObject <UINavigationControllerDelegate>
@property(nonatomic, strong) UINavigationController* nav;
@property(nonatomic) int handle;   // the UXKit window
@property(nonatomic) int navId;    // the neutral controller's id
@property(nonatomic) CGRect rect;  // the nav's rect, in the window
@property(nonatomic) NSInteger known; // the depth the neutral model has
@end
typedef void (*ux_nav_popped_fn)(int);
static ux_nav_popped_fn gNavPopped;
static NSMutableArray<UXNavHost*>* gNavHosts;
#define UX_NAV_SNAP_TAG 0x5A95
void ux_ios_set_nav_popped(void* fn)
    {
    gNavPopped = (ux_nav_popped_fn)fn;
    }
static CGFloat navBarH(UXNavHost* h)
    {
    CGFloat b = h.nav.navigationBar.frame.size.height;
    return b > 0 ? b : 44;
    }
// Put the live window container into `vc`'s view, where it stays put on screen.
static void navPlaceLive(UXNavHost* h, UIViewController* vc)
    {
    UIView* v = gWin[h.handle];
    if (!v || !vc)
        return;
    CGSize ws = v.bounds.size;
    [vc.view addSubview:v];
    v.frame = CGRectMake(-h.rect.origin.x, -(h.rect.origin.y + navBarH(h)), ws.width, ws.height);
    UIView* snap = [vc.view viewWithTag:UX_NAV_SNAP_TAG];
    if (snap)
        [vc.view bringSubviewToFront:snap]; // the snapshot stays on top until the live view has redrawn
    }
static void navDropSnapLater(UIViewController* vc)
    {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 120 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
      [[vc.view viewWithTag:UX_NAV_SNAP_TAG] removeFromSuperview];
    });
    }
static UIView* navSnapshot(UXNavHost* h)
    {
    UIView* v = gWin[h.handle];
    if (!v || !v.window)
        return nil;
    UIView* s = [v snapshotViewAfterScreenUpdates:NO];
    s.tag = UX_NAV_SNAP_TAG;
    return s;
    }
@implementation UXNavHost
- (void)navigationController:(UINavigationController*)nc
       didShowViewController:(UIViewController*)vc
                    animated:(BOOL)animated
    {
    NSInteger n = (NSInteger)nc.viewControllers.count;
    if (n >= self.known)
        return; // a push, or an interactive swipe the user abandoned: nothing moved
    // The user popped (Back, or a completed swipe).  Bring the live view to the revealed form, tell
    // the model (once per level popped), and let it redraw under the snapshot.
    NSInteger levels = self.known - n;
    self.known = n;
    navPlaceLive(self, vc);
    for (NSInteger i = 0; i < levels; i++)
        if (gNavPopped)
            gNavPopped(self.navId);
    [gDraw[self.handle] setNeedsDisplay];
    navDropSnapLater(vc);
    }
@end

void* ux_ios_nav_attach(int win, int navId, int x, int y, int w, int h)
    {
    if (win <= 0 || win >= UXIOS_MAXW || !gWin[win])
        return NULL;
    if (!gNavHosts)
        gNavHosts = [NSMutableArray new];
    UXNavHost* host = [UXNavHost new];
    host.handle = win;
    host.navId = navId;
    host.rect = CGRectMake(x, y, w, h);
    host.known = 0;
    [gNavHosts addObject:host];
    void* token = (void*)(intptr_t)gNavHosts.count; // 1-based
    // Attach on the next turn: the neutral side asks from inside a draw, and the window container is
    // about to be re-parented -- not something to do to a view in the middle of drawing it.  Every
    // later push and pop is queued the same way, so they stay in order behind this.
    dispatch_async(dispatch_get_main_queue(), ^{
      UINavigationController* nav = [UINavigationController new];
      nav.delegate = host;
      nav.navigationBar.translucent = NO;
      host.nav = nav;
      UIViewController* root = gWindow.rootViewController;
      UIView* v = gWin[win];
      [root addChildViewController:nav];
      CGRect wf = v.frame; // the window, in the safe-area container
      nav.view.frame = CGRectMake(wf.origin.x + x, wf.origin.y + y, w, h);
      [v.superview insertSubview:nav.view aboveSubview:v];
      [nav didMoveToParentViewController:root];
    });
    return token;
    }
static UXNavHost* navHost(void* token)
    {
    NSInteger i = (NSInteger)(intptr_t)token - 1;
    return (gNavHosts && i >= 0 && i < (NSInteger)gNavHosts.count) ? gNavHosts[i] : nil;
    }
void ux_ios_nav_push(void* token, const char* title, int animated)
    {
    UXNavHost* h = navHost(token);
    if (!h)
        return;
    // The covered form, as it looks NOW: the model has switched forms but the window has not
    // redrawn yet (a redraw is only ever scheduled).
    UIView* snap = (animated && h.nav && h.nav.viewControllers.count > 0) ? navSnapshot(h) : nil;
    NSString* t = [NSString stringWithUTF8String:title ? title : ""];
    h.known++;
    dispatch_async(dispatch_get_main_queue(), ^{
      UIViewController* prev = h.nav.topViewController;
      if (prev && snap)
          {
          snap.frame = gWin[h.handle].frame;
          [prev.view addSubview:snap];
          }
      UIViewController* vc = [UIViewController new];
      vc.title = t;
      vc.edgesForExtendedLayout = UIRectEdgeNone;
      vc.view.clipsToBounds = YES;
      vc.view.backgroundColor = UIColor.systemBackgroundColor;
      [h.nav pushViewController:vc animated:animated && prev != nil];
      [h.nav.view layoutIfNeeded];
      navPlaceLive(h, vc);
    });
    }
void ux_ios_nav_pop(void* token, int animated)
    {
    UXNavHost* h = navHost(token);
    if (!h)
        return;
    UIView* snap = animated ? navSnapshot(h) : nil; // the departing form, before the model's redraw
    if (h.known > 1)
        h.known--; // an app pop: the delegate must not report it back
    dispatch_async(dispatch_get_main_queue(), ^{
      NSArray* vcs = h.nav.viewControllers;
      if (vcs.count < 2)
          return;
      UIViewController* top = vcs.lastObject;
      UIViewController* under = vcs[vcs.count - 2];
      if (snap)
          {
          snap.frame = gWin[h.handle].frame;
          [top.view addSubview:snap];
          }
      [[under.view viewWithTag:UX_NAV_SNAP_TAG] removeFromSuperview];
      navPlaceLive(h, under);
      [gDraw[h.handle] setNeedsDisplay];
      [h.nav popViewControllerAnimated:animated];
    });
    }
// The readback (a portrait, a pixel gate) renders the window's own view; a native navigation bar is
// not inside it -- it belongs to the navigation controller beside it -- so it is drawn on top here,
// at the nav's rect.
static void navRenderBars(int handle, CGContextRef ctx)
    {
    // A navigation controller attaches (and takes its pushes) on the next turn of the main loop; a
    // readback straight after building would beat it.  Let the queued work run first (bounded).
    for (int spin = 0; spin < 20; spin++)
        {
        BOOL pending = NO;
        for (UXNavHost* h in gNavHosts)
            if (h.handle == handle && (!h.nav || (NSInteger)h.nav.viewControllers.count < h.known))
                pending = YES;
        if (!pending)
            break;
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.05, false);
        }
    for (UXNavHost* h in gNavHosts)
        {
        if (h.handle != handle || !h.nav)
            continue;
        UINavigationBar* bar = h.nav.navigationBar;
        [h.nav.view layoutIfNeeded];
        CGContextSaveGState(ctx);
        CGContextTranslateCTM(ctx, h.rect.origin.x, h.rect.origin.y + bar.frame.origin.y);
        [bar.layer renderInContext:ctx];
        CGContextRestoreGState(ctx);
        }
    }
// A window closing takes its navigation controllers with it.
static void navWindowClosed(int handle)
    {
    for (UXNavHost* h in gNavHosts)
        if (h.handle == handle)
            {
            if (h.nav)
                {
                [h.nav willMoveToParentViewController:nil];
                [h.nav.view removeFromSuperview];
                [h.nav removeFromParentViewController];
                h.nav = nil;
                }
            h.handle = 0; // detached: a window that reuses this handle is not this host's
            }
    }

// Tests: what the stack shows, and the user's Back.
int ux_ios_test_nav_depth(void* token)
    {
    UXNavHost* h = navHost(token);
    return h && h.nav ? (int)h.nav.viewControllers.count : -1;
    }
int ux_ios_test_nav_title_is(void* token, int fromTop, const char* want)
    {
    UXNavHost* h = navHost(token);
    NSArray* vcs = h.nav.viewControllers;
    NSInteger i = (NSInteger)vcs.count - 1 - fromTop;
    if (!h || i < 0)
        return 0;
    return [((UIViewController*)vcs[i]).title isEqualToString:[NSString stringWithUTF8String:want]];
    }
int ux_ios_test_nav_live_on_top(void* token)
    {
    UXNavHost* h = navHost(token);
    return h && h.nav && gWin[h.handle].superview == h.nav.topViewController.view;
    }
int ux_ios_test_nav_swipe_enabled(void* token)
    {
    UXNavHost* h = navHost(token);
    return h && h.nav && h.nav.interactivePopGestureRecognizer != nil;
    }
void ux_ios_test_nav_user_back(void* token)
    {
    UXNavHost* h = navHost(token);
    [h.nav popViewControllerAnimated:YES]; // exactly what the bar's Back button does
    }
// Tests: is a native button with this title on screen (in the window, not hidden, nor any ancestor)?
int ux_ios_test_control_visible(int handle, const char* title)
    {
    NSString* t = [NSString stringWithUTF8String:title];
    for (int n = 0; n < UXIOS_MAXN; n++)
        {
        UIView* c = gCtl[handle][n];
        if (![c isKindOfClass:UIButton.class] || ![[(UIButton*)c titleForState:UIControlStateNormal] isEqualToString:t])
            continue;
        if (!c.window)
            return 0;
        for (UIView* v = c; v; v = v.superview)
            if (v.hidden || v.alpha == 0)
                return 0;
        return 1;
        }
    return 0;
    }
// Tests: a touch on window `handle`'s drawn content, entering where UIKit's touchesBegan/Moved/Ended
// would (the simulator has no tap injection to come in through UIKit itself).
void ux_ios_test_touch(int handle, int phase, int x, int y)
    {
    if (gTouch && gContentUd[handle])
        gTouch(gContentUd[handle], phase, x, y);
    }
typedef void (*ux_later_fn)(void);
/* A run-loop timer in the common modes, not a main-queue block: the main queue is serial, so a
 * step that runs a modal (a nested run loop: the alert, the document picker) from inside a block
 * would starve every later block -- including the one that answers the modal. */
void ux_ios_test_call_later(void* fn, int ms)
    {
    ux_later_fn f = (ux_later_fn)fn;
    CFRunLoopTimerRef t = CFRunLoopTimerCreateWithHandler(kCFAllocatorDefault,
        CFAbsoluteTimeGetCurrent() + ms / 1000.0, 0, 0, 0, ^(CFRunLoopTimerRef x) { f(); });
    CFRunLoopAddTimer(CFRunLoopGetMain(), t, kCFRunLoopCommonModes);
    CFRelease(t);
    }

// ── the shell (Option B: run()'s iOS inside) ────────────────────────────────
@interface UXIosDelegate : UIResponder <UIApplicationDelegate>
@property(nonatomic, strong) UIWindow* window;
@end
@implementation UXIosDelegate
- (BOOL)application:(UIApplication*)app didFinishLaunchingWithOptions:(NSDictionary*)opts
    {
    gWindow = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    UIViewController* vc = [UIViewController new];
    vc.view.backgroundColor = UIColor.systemBackgroundColor;
    self.window = gWindow;
    gWindow.rootViewController = vc;
    [gWindow makeKeyAndVisible];
    // Out-of-bounds areas are the PLATFORM's problem, solved by window
    // positioning: every toolkit window attaches to this container, which is
    // pinned to the safe-area guide — so a window at y=0 sits below the
    // notch, and the app never learns the word "inset".
    gSafeRoot = [UIView new];
    gSafeRoot.translatesAutoresizingMaskIntoConstraints = NO;
    [vc.view addSubview:gSafeRoot];
    UILayoutGuide* safe = vc.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [gSafeRoot.topAnchor constraintEqualToAnchor:safe.topAnchor],
        [gSafeRoot.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [gSafeRoot.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [gSafeRoot.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor],
    ]];
    [vc.view layoutIfNeeded]; // resolve bounds before the entry runs
    if (gEntry)
        gEntry(); // the neutral applicationDidStart moment
    return YES;
    }
@end

void ux_ios_shell_run(void)
    {
    char* argv[] = {(char*)"uxkit", NULL};
    @autoreleasepool
        {
        UIApplicationMain(1, argv, nil, @"UXIosDelegate");
        }
    }

// (_putc, the console primitive, comes from the arm64 rt objects that ride in
// every link — the future support/ios layer owns it; the shim never defines it.)

// ---- native text view (UXTextView): a UITextView ---------------------------------------------------
// The text crosses as UTF-8 and style runs of five ints (byte start, byte length, flags, colour,
// size; flags 1 bold, 2 italic, 4 underline, 8 monospace, the paragraph's alignment in bits 4-5),
// converted to NSString's UTF-16 here.  The view's undo is the toolkit's: the text view is given an
// undo manager that records nothing and hands undo and redo (the hardware keyboard's, a shake, the
// three-finger swipe) to UXTextView, whose undo also covers the styles it sets.
#define UX_TV_RUN 5
#define UX_TV_FONT 14.0
static UITextView* gTv[UXIOS_MAXW][UXIOS_MAXN];
// the text's length when the selection was last reported: a selection change with the length changed
// is the caret moving with an edit, not the user moving it (so a run of typing stays one undo step)
static NSUInteger gTvLen[UXIOS_MAXW][UXIOS_MAXN];
// each view's look: background, ink, caret, selection (0x01RRGGBB or 0), default size, monospace
typedef struct { int bg, ink, caret, sel, size, mono; } ios_tv_look;
static ios_tv_look gTvLook[UXIOS_MAXW][UXIOS_MAXN];
static ios_tv_look gTvLookNone;
static ios_tv_look* ios_look(UITextView* tv)
    {
    int h = (int)(tv.tag / 4096), n = (int)(tv.tag % 4096);
    return (tv && h >= 0 && h < UXIOS_MAXW && n >= 0 && n < UXIOS_MAXN) ? &gTvLook[h][n] : &gTvLookNone;
    }
static UIColor* ios_rgb(int c)
    {
    return [UIColor colorWithRed:((c >> 16) & 255) / 255.0 green:((c >> 8) & 255) / 255.0 blue:(c & 255) / 255.0 alpha:1.0];
    }
typedef void (*ux_tv_fn)(int handle, int node);
typedef void (*ux_tv_undo_fn)(int handle, int node, int what);
typedef int (*ux_tv_can_fn)(int handle, int node, int redo);
static ux_tv_fn gTvChanged, gTvSelected;
static ux_tv_undo_fn gTvUndo;
static ux_tv_can_fn gTvCan;
static int gTvQuiet;
void ux_ios_textview_set_hooks(void* changed, void* selected, void* undo, void* can)
    {
    gTvChanged = (ux_tv_fn)changed;
    gTvSelected = (ux_tv_fn)selected;
    gTvUndo = (ux_tv_undo_fn)undo;
    gTvCan = (ux_tv_can_fn)can;
    }
@interface UXTvUndo : NSUndoManager
@property (nonatomic) int uxHandle;
@property (nonatomic) int uxNode;
@end
@implementation UXTvUndo
- (instancetype)init
    {
    self = [super init];
    [self disableUndoRegistration]; // the text view's own records go nowhere
    return self;
    }
- (BOOL)canUndo { return gTvCan ? gTvCan(self.uxHandle, self.uxNode, 0) != 0 : NO; }
- (BOOL)canRedo { return gTvCan ? gTvCan(self.uxHandle, self.uxNode, 1) != 0 : NO; }
- (void)undo { if (gTvUndo) gTvUndo(self.uxHandle, self.uxNode, 0); }
- (void)redo { if (gTvUndo) gTvUndo(self.uxHandle, self.uxNode, 1); }
@end
/* The caret trying to leave the text: an arrow at the text's edge, Backspace at its start, Delete at its
 * end, nothing selected.  The toolkit answers whether it took the move (a document going to the block
 * beside it); if it did, the text view does nothing with the key. */
typedef int (*ux_tv_edge_fn)(int handle, int node, int edge);
static ux_tv_edge_fn gTvEdge;
void ux_ios_textview_set_edge_hook(void* fn)
    {
    gTvEdge = (ux_tv_edge_fn)fn;
    }
@interface UXNativeTextView : UITextView
@property (nonatomic, strong) UXTvUndo* uxUndo;
@property (nonatomic, strong) UILabel* uxPlaceholder; /* shown while the text is empty */
- (void)uxSyncPlaceholder;
- (BOOL)uxEdgeForKey:(long)code;
- (BOOL)uxPartKey:(long)code modifiers:(long)mods;
- (BOOL)uxFormatKey:(long)code modifiers:(long)mods;
- (BOOL)uxExtendForKey:(long)code;
@end
@implementation UXNativeTextView
- (void)copy:(id)sender
    {
    if (!ios_priv_copy(self, self.isEditable, self.isSecureTextEntry, 0))
        [super copy:sender];
    }
- (void)cut:(id)sender
    {
    if (!ios_priv_copy(self, self.isEditable, self.isSecureTextEntry, 1))
        [super cut:sender];
    }
- (void)paste:(id)sender
    {
    if (!ios_priv_paste(self, self.isEditable))
        [super paste:sender];
    }
- (BOOL)canPerformAction:(SEL)action withSender:(id)sender
    {
    int ok = 0;
    if (ios_priv_can(action, &ok))
        return ok && self.isEditable ? YES : NO;
    return [super canPerformAction:action withSender:sender];
    }
- (NSUndoManager*)undoManager { return self.uxUndo; }
/* The placeholder: shown while the text is empty, at the text's own inset. */
- (void)uxSyncPlaceholder
    {
    if (self.uxPlaceholder)
        self.uxPlaceholder.hidden = self.text.length > 0 || self.uxPlaceholder.text.length == 0;
    }
- (void)layoutSubviews
    {
    [super layoutSubviews];
    if (self.uxPlaceholder)
        {
        UIEdgeInsets in = self.textContainerInset;
        CGFloat pad = self.textContainer.lineFragmentPadding;
        CGFloat w = self.bounds.size.width - in.left - in.right - pad * 2;
        CGSize s = [self.uxPlaceholder sizeThatFits:CGSizeMake(w > 0 ? w : 0, CGFLOAT_MAX)];
        self.uxPlaceholder.frame = CGRectMake(in.left + pad, in.top, w > 0 ? w : 0, s.height);
        }
    }
- (void)setText:(NSString*)t
    {
    [super setText:t];
    [self uxSyncPlaceholder];
    }
- (void)setAttributedText:(NSAttributedString*)t
    {
    [super setAttributedText:t];
    [self uxSyncPlaceholder];
    }
/* the caret's line, as the y of its rectangle (a line's rectangles share it) */
- (CGFloat)uxLineYAt:(UITextPosition*)p
    {
    return CGRectGetMidY([self caretRectForPosition:p]);
    }
- (BOOL)uxReport:(int)edge
    {
    return gTvEdge && gTvEdge((int)(self.tag / 4096), (int)(self.tag % 4096), edge) != 0;
    }
/* A hardware key's HID usage: is it an edge here, and did the toolkit take it? */
- (BOOL)uxEdgeForKey:(long)code
    {
    NSRange sel = self.selectedRange;
    if (sel.length != 0 || !gTvEdge)
        return NO;
    NSUInteger n = self.textStorage.length;
    UITextPosition* caret = [self positionFromPosition:self.beginningOfDocument offset:(NSInteger)sel.location];
    int edge = 0;
    if (code == 0x50 && sel.location == 0) // left arrow
        edge = 3;
    else if (code == 0x4F && sel.location >= n) // right arrow
        edge = 4;
    else if (code == 0x2A && sel.location == 0) // backspace
        edge = 5;
    else if (code == 0x4C && sel.location >= n) // forward delete
        edge = 6;
    else if (code == 0x52 && caret && fabs([self uxLineYAt:caret] - [self uxLineYAt:self.beginningOfDocument]) < 1.0) // up arrow
        edge = 1;
    else if (code == 0x51 && caret && fabs([self uxLineYAt:caret] - [self uxLineYAt:self.endOfDocument]) < 1.0) // down arrow
        edge = 2;
    return edge ? [self uxReport:edge] : NO;
    }
/* Control-Tab (Shift-Control-Tab): out of the text to a document's next (previous) part, if the toolkit
 * takes it, else to the next view; wherever the caret is.  Tab and Shift-Tab too (UXTextView.acceptsTab). */
- (BOOL)uxPartKey:(long)code modifiers:(long)mods
    {
    if (@available(iOS 13.4, *))
        {
        if (code != 0x2B || (mods & (UIKeyModifierCommand | UIKeyModifierAlternate)))
            return NO;
        /* plain Tab and Shift-Tab: typed by the view, or the keyboard moved on (UXTextView.acceptsTab) */
        if (!(mods & UIKeyModifierControl))
            return [self uxReport:(mods & UIKeyModifierShift) ? 21 : 20];
        return [self uxReport:(mods & UIKeyModifierShift) ? 16 : 15];
        }
    return NO;
    }
/* Shift with an arrow, the selection's moving end at the text's edge (left at its start, right at its end,
 * up on its first line, down on its last): did the toolkit take it on into the next block? */
- (BOOL)uxExtendForKey:(long)code
    {
    if (!gTvEdge)
        return NO;
    NSRange sel = self.selectedRange;
    NSUInteger n = self.textStorage.length, end = sel.location + sel.length;
    int edge = 0;
    if (code == 0x50 && sel.location == 0)
        edge = 13;
    else if (code == 0x4F && end >= n)
        edge = 14;
    else if (code == 0x52 || code == 0x51)
        {
        UITextPosition* p = [self positionFromPosition:self.beginningOfDocument offset:(NSInteger)(code == 0x52 ? sel.location : end)];
        if (code == 0x52 && p && fabs([self uxLineYAt:p] - [self uxLineYAt:self.beginningOfDocument]) < 1.0)
            edge = 11;
        else if (code == 0x51 && p && fabs([self uxLineYAt:p] - [self uxLineYAt:self.endOfDocument]) < 1.0)
            edge = 12;
        }
    return edge ? [self uxReport:edge] : NO;
    }
/* Command-B, -I, -U (and the edit menu's Bold, Italic, Underline): the toolkit toggles the style over
 * the selection, if it takes them; else the text view's own. */
- (void)toggleBoldface:(id)sender
    {
    if (![self uxReport:17])
        [super toggleBoldface:sender];
    }
- (void)toggleItalics:(id)sender
    {
    if (![self uxReport:18])
        [super toggleItalics:sender];
    }
- (void)toggleUnderline:(id)sender
    {
    if (![self uxReport:19])
        [super toggleUnderline:sender];
    }
- (BOOL)uxFormatKey:(long)code modifiers:(long)mods
    {
    if (@available(iOS 13.4, *))
        {
        if ((mods & (UIKeyModifierCommand | UIKeyModifierControl | UIKeyModifierAlternate | UIKeyModifierShift)) != UIKeyModifierCommand)
            return NO;
        int edge = code == 0x05 ? 17 : code == 0x0C ? 18 : code == 0x18 ? 19 : 0; // B, I, U
        return edge ? [self uxReport:edge] : NO;
        }
    return NO;
    }
- (void)pressesBegan:(NSSet<UIPress*>*)presses withEvent:(UIPressesEvent*)event
    {
    if (@available(iOS 13.4, *))
        {
        UIPress* p = presses.anyObject;
        if (presses.count == 1 && p.key && [self uxFormatKey:(long)p.key.keyCode modifiers:(long)p.key.modifierFlags])
            return;
        if (presses.count == 1 && p.key && p.key.modifierFlags == 0 && [self uxEdgeForKey:(long)p.key.keyCode])
            return; // the toolkit took it: the text view does not move or delete
        if (presses.count == 1 && p.key && [self uxPartKey:(long)p.key.keyCode modifiers:(long)p.key.modifierFlags])
            return;
        if (presses.count == 1 && p.key && p.key.modifierFlags == UIKeyModifierShift && [self uxExtendForKey:(long)p.key.keyCode])
            return; // the selection goes on into the next block: the text view does not extend its own
        }
    [super pressesBegan:presses withEvent:event];
    }
/* the on-screen keyboard's Backspace (and a hardware one the press did not catch) */
- (void)deleteBackward
    {
    if (self.selectedRange.length == 0 && self.selectedRange.location == 0 && [self uxReport:5])
        return;
    [super deleteBackward];
    }
@end
@interface UXTvDelegate : NSObject <UITextViewDelegate>
@end
static UXTvDelegate* gTvDelegate;
@implementation UXTvDelegate
/* The user's edits (the keyboard, paste, dictation) ask first: read-only refuses them.  The app's own
 * changes write the text storage and do not come here. */
- (BOOL)textView:(UITextView*)tv shouldChangeTextInRange:(NSRange)range replacementText:(NSString*)text
    {
    return tv.isEditable;
    }
- (void)textViewDidChange:(UITextView*)tv
    {
    if ([tv isKindOfClass:[UXNativeTextView class]])
        [(UXNativeTextView*)tv uxSyncPlaceholder];
    if (!gTvQuiet && gTvChanged)
        gTvChanged((int)(tv.tag / 4096), (int)(tv.tag % 4096));
    }
- (void)textViewDidChangeSelection:(UITextView*)tv
    {
    int h = (int)(tv.tag / 4096), n = (int)(tv.tag % 4096);
    NSUInteger len = tv.textStorage.length;
    if (len != gTvLen[h][n])
        {
        gTvLen[h][n] = len;
        return;
        }
    if (!gTvQuiet && gTvSelected)
        gTvSelected(h, n);
    }
@end
/* Sensitive text (UXTextField/UXTextView.setSensitive): shown, with no autocorrection, spell checking,
 * smart substitutions, inline prediction (iOS 17) or writing tools (iOS 18), and no undo in a text view.
 * The keyboard's own learning has no switch an app can set for visible text: only secure entry stops
 * it, and that hides the text. */
static unsigned char gSens[UXIOS_MAXW][UXIOS_MAXN];
static unsigned char gKbdKind[UXIOS_MAXW][UXIOS_MAXN]; /* ux_ios_set_keyboard: 1 the number pad */
static void ios_quiet(id<UITextInputTraits> t, BOOL on)
    {
    t.autocorrectionType = on ? UITextAutocorrectionTypeNo : UITextAutocorrectionTypeDefault;
    t.spellCheckingType = on ? UITextSpellCheckingTypeNo : UITextSpellCheckingTypeDefault;
    t.smartQuotesType = on ? UITextSmartQuotesTypeNo : UITextSmartQuotesTypeDefault;
    t.smartDashesType = on ? UITextSmartDashesTypeNo : UITextSmartDashesTypeDefault;
    t.smartInsertDeleteType = on ? UITextSmartInsertDeleteTypeNo : UITextSmartInsertDeleteTypeDefault;
    t.autocapitalizationType = on ? UITextAutocapitalizationTypeNone : UITextAutocapitalizationTypeSentences;
    /* by selector, not @available: the iOS 17/18 checks would need a runtime helper xcc does not link */
    if ([(id)t respondsToSelector:@selector(setInlinePredictionType:)])
        [(id)t setInlinePredictionType:(on ? UITextInlinePredictionTypeNo : UITextInlinePredictionTypeDefault)];
    if ([(id)t respondsToSelector:@selector(setWritingToolsBehavior:)])
        [(id)t setWritingToolsBehavior:(on ? UIWritingToolsBehaviorNone : UIWritingToolsBehaviorDefault)];
    }
void ux_ios_set_sensitive(int handle, int node, int on)
    {
    if (handle <= 0 || handle >= UXIOS_MAXW || node < 0 || node >= UXIOS_MAXN)
        return;
    if ((gSens[handle][node] != 0) == (on != 0))
        return;
    gSens[handle][node] = on ? 1 : 0;
    UIView* v = gTv[handle][node] ? (UIView*)gTv[handle][node] : gCtl[handle][node];
    if (![v conformsToProtocol:@protocol(UITextInputTraits)])
        return;
    ios_quiet((id<UITextInputTraits>)v, on != 0);
    if (gKbdKind[handle][node] == 1)
        {
        /* a number pad corrects nothing, sensitive or not */
        ((id<UITextInputTraits>)v).autocorrectionType = UITextAutocorrectionTypeNo;
        ((id<UITextInputTraits>)v).spellCheckingType = UITextSpellCheckingTypeNo;
        }
    if ([v isKindOfClass:[UITextView class]])
        {
        UITextView* tv = (UITextView*)v;
        if (on)
            {
            [tv.undoManager removeAllActions];
            if (tv.undoManager.isUndoRegistrationEnabled)
                [tv.undoManager disableUndoRegistration];
            }
        else if (!tv.undoManager.isUndoRegistrationEnabled)
            [tv.undoManager enableUndoRegistration];
        }
    if ([v isFirstResponder])
        [(UIResponder*)v reloadInputViews];   /* the keyboard takes the new traits now */
    }
/* The keyboard a field asks for (UXTextField.setDigits): 1 the number pad, with no correction or spell
   checking; 0 the ordinary keyboard, its services as setSensitive left them.  A field being typed in takes
   the new keyboard at once. */
void ux_ios_set_keyboard(int handle, int node, int kind)
    {
    if (!UX_NODE_OK(handle, node) || gKbdKind[handle][node] == (unsigned char)kind)
        return;
    UIView* v = gTv[handle][node] ? (UIView*)gTv[handle][node] : gCtl[handle][node];
    if (![v conformsToProtocol:@protocol(UITextInputTraits)])
        return;
    gKbdKind[handle][node] = (unsigned char)kind;
    id<UITextInputTraits> t = (id<UITextInputTraits>)v;
    t.keyboardType = kind == 1 ? UIKeyboardTypeNumberPad : UIKeyboardTypeDefault;
    BOOL quiet = kind == 1 || gSens[handle][node] != 0;
    t.autocorrectionType = quiet ? UITextAutocorrectionTypeNo : UITextAutocorrectionTypeDefault;
    t.spellCheckingType = quiet ? UITextSpellCheckingTypeNo : UITextSpellCheckingTypeDefault;
    if ([v isFirstResponder])
        [(UIResponder*)v reloadInputViews];
    }
/* For tests: the keyboard type a field asks for (UIKeyboardType), -1 for no text input there. */
int ux_ios_test_keyboard_type(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node))
        return -1;
    UIView* v = gTv[handle][node] ? (UIView*)gTv[handle][node] : gCtl[handle][node];
    return [v conformsToProtocol:@protocol(UITextInputTraits)] ? (int)((id<UITextInputTraits>)v).keyboardType : -1;
    }
/* For tests: the services a text input has on, as bits -- 1 autocorrection, 2 spell checking,
 * 4 smart substitutions, 8 inline prediction, 16 writing tools -- 0 when all are off. */
int ux_ios_test_input_services(int handle, int node)
    {
    if (handle <= 0 || handle >= UXIOS_MAXW || node < 0 || node >= UXIOS_MAXN)
        return -1;
    UIView* v = gTv[handle][node] ? (UIView*)gTv[handle][node] : gCtl[handle][node];
    if (![v conformsToProtocol:@protocol(UITextInputTraits)])
        return -1;
    id<UITextInputTraits> t = (id<UITextInputTraits>)v;
    int b = 0;
    if (t.autocorrectionType != UITextAutocorrectionTypeNo) b |= 1;
    if (t.spellCheckingType != UITextSpellCheckingTypeNo) b |= 2;
    if (t.smartQuotesType != UITextSmartQuotesTypeNo || t.smartDashesType != UITextSmartDashesTypeNo ||
        t.smartInsertDeleteType != UITextSmartInsertDeleteTypeNo) b |= 4;
    if ([(id)t respondsToSelector:@selector(inlinePredictionType)] && [(id)t inlinePredictionType] != UITextInlinePredictionTypeNo) b |= 8;
    if ([(id)t respondsToSelector:@selector(writingToolsBehavior)] && [(id)t writingToolsBehavior] != UIWritingToolsBehaviorNone) b |= 16;
    return b;
    }
static UITextView* ios_tv(int handle, int node)
    {
    if (handle < 0 || handle >= UXIOS_MAXW || node < 0 || node >= UXIOS_MAXN)
        return nil;
    return gTv[handle][node];
    }
static NSUInteger ios_u16_of(NSString* s, int bytes)
    {
    const char* u = s.UTF8String;
    int n = (int)strlen(u);
    if (bytes <= 0)
        return 0;
    if (bytes >= n)
        return s.length;
    while (bytes > 0 && ((unsigned char)u[bytes] & 0xC0) == 0x80)
        bytes--;
    NSString* head = [[NSString alloc] initWithBytes:u length:(NSUInteger)bytes encoding:NSUTF8StringEncoding];
    return head ? head.length : 0;
    }
static int ios_u8_of(NSString* s, NSUInteger i)
    {
    if (i == 0)
        return 0;
    if (i >= s.length)
        return (int)[s lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
    NSRange cr = [s rangeOfComposedCharacterSequenceAtIndex:i];
    if (cr.location < i)
        i = cr.location;
    return (int)[[s substringToIndex:i] lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
    }
/* A tap in a text view the user cannot edit (UXTextView.nativeClicked): the byte offset of the character
 * under it, for the toolkit's links.  A tap recognizer that leaves the view its touches: a drag or a long
 * press (the view's own selection) is no tap. */
typedef void (*ux_tv_click_fn)(int handle, int node, int byte);
static ux_tv_click_fn gTvClicked = 0;
void ux_ios_textview_set_click_hook(void* fn)
    {
    gTvClicked = (ux_tv_click_fn)fn;
    }
/* The character under point p of the view (its own coordinates), or -1 off the text. */
static NSInteger ios_tv_char_at(UITextView* tv, CGPoint p)
    {
    NSLayoutManager* lm = tv.layoutManager;
    NSTextContainer* tc = tv.textContainer;
    CGPoint q = CGPointMake(p.x - tv.textContainerInset.left, p.y - tv.textContainerInset.top);
    NSUInteger gi = [lm glyphIndexForPoint:q inTextContainer:tc];
    if (gi >= [lm numberOfGlyphs])
        return -1;
    CGRect gr = [lm boundingRectForGlyphRange:NSMakeRange(gi, 1) inTextContainer:tc];
    return CGRectContainsPoint(gr, q) ? (NSInteger)[lm characterIndexForGlyphAtIndex:gi] : -1;
    }
static void ios_tv_tapped_at(UITextView* tv, CGPoint p)
    {
    if (!gTvClicked || tv.editable)
        return;
    NSInteger ci = ios_tv_char_at(tv, p);
    if (ci >= 0)
        gTvClicked((int)(tv.tag / 4096), (int)(tv.tag % 4096), ios_u8_of(tv.textStorage.string, (NSUInteger)ci));
    }
@interface UXTvTap : NSObject <UIGestureRecognizerDelegate>
@end
@implementation UXTvTap
- (void)tapped:(UITapGestureRecognizer*)g
    {
    if (g.state == UIGestureRecognizerStateEnded && [g.view isKindOfClass:[UITextView class]])
        ios_tv_tapped_at((UITextView*)g.view, [g locationInView:g.view]);
    }
- (BOOL)gestureRecognizer:(UIGestureRecognizer*)a shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer*)b
    {
    return YES; // the view's own selection and scrolling go on as before
    }
@end
static UXTvTap* gTvTap;
/* For tests: the tap handler at the character at byte `byte` (the recognizer is the platform's; a drag
 * never reaches it).  1 if the view is there. */
int ux_ios_test_textview_tap(int handle, int node, int byte)
    {
    UITextView* tv = ios_tv(handle, node);
    if (!tv)
        return 0;
    [tv layoutIfNeeded];
    NSLayoutManager* lm = tv.layoutManager;
    NSUInteger gi = [lm glyphIndexForCharacterAtIndex:ios_u16_of(tv.textStorage.string, byte)];
    CGRect gr = [lm boundingRectForGlyphRange:NSMakeRange(gi, 1) inTextContainer:tv.textContainer];
    ios_tv_tapped_at(tv, CGPointMake(CGRectGetMidX(gr) + tv.textContainerInset.left, CGRectGetMidY(gr) + tv.textContainerInset.top));
    return 1;
    }
// More of a run's flags (UXTextView.xc): 64 strikethrough, the quote level in bits 8-10, 2048 a list item.
#define UX_TV_STRIKE 64
#define UX_TV_LIST 2048
// And the heading level in bits 12-13, the indent steps in bits 14-16 and the font index in bits 17-22
// (ux_ios_text_font_name gives each index its family), kept with the quote level and list bit; a run's
// size word is the point size in bits 0-7 and the highlight (0xRRGGBB, 0 none, 1 black) above them.
#define UX_TV_PARA_FLAGS ((7 << 8) | UX_TV_LIST | (3 << 12) | (7 << 14) | (63 << 17))
#define UX_TV_QUOTE_INDENT 24 // points per quote level, and per indent step
#define UX_TV_LIST_HANG 18    // a list item's later lines, past its marker
static NSString* g_tv_font[64];
void ux_ios_text_font_name(int index, const char* name)
    {
    if (index > 0 && index < 64 && name)
        g_tv_font[index] = [NSString stringWithUTF8String:name];
    }
int ux_ios_text_font_families(char* buf, int cap)
    {
    if (!buf || cap <= 0)
        return 0;
    NSArray* fams = [UIFont.familyNames sortedArrayUsingSelector:@selector(caseInsensitiveCompare:)];
    int at = 0, n = 0;
    for (NSString* f in fams)
        {
        const char* u = [f UTF8String];
        int l = (int)strlen(u);
        if (at + l + 2 > cap)
            break;
        memcpy(buf + at, u, (size_t)l);
        at += l;
        buf[at++] = '\n';
        n++;
        }
    buf[at] = 0;
    return n;
    }
static NSDictionary* ios_tv_attrs(int flags, int colour, int sizeWord, const ios_tv_look* lk)
    {
    int size = sizeWord & 255, hi = (sizeWord >> 8) & 0xFFFFFF;
    CGFloat pt = size > 0 ? (CGFloat)size : (lk->size > 0 ? (CGFloat)lk->size : UX_TV_FONT);
    UIFont* f = ((flags & 8) || lk->mono) ? [UIFont monospacedSystemFontOfSize:pt weight:UIFontWeightRegular] : [UIFont systemFontOfSize:pt];
    int fi = (flags >> 17) & 63;
    if (fi > 0 && g_tv_font[fi] && !((flags & 8) || lk->mono))
        {
        UIFontDescriptor* fd = [UIFontDescriptor fontDescriptorWithFontAttributes:@{UIFontDescriptorFamilyAttribute : g_tv_font[fi]}];
        UIFont* ff = [UIFont fontWithDescriptor:fd size:pt];
        if (ff)
            f = ff;
        }
    UIFontDescriptorSymbolicTraits tr = 0;
    if (flags & 1)
        tr |= UIFontDescriptorTraitBold;
    if (flags & 2)
        tr |= UIFontDescriptorTraitItalic;
    if (tr)
        {
        UIFontDescriptor* d = [f.fontDescriptor fontDescriptorWithSymbolicTraits:(f.fontDescriptor.symbolicTraits | tr)];
        if (d)
            f = [UIFont fontWithDescriptor:d size:pt];
        }
    NSMutableDictionary* d = [NSMutableDictionary dictionary];
    d[NSFontAttributeName] = f;
    if (flags & 4)
        d[NSUnderlineStyleAttributeName] = @(NSUnderlineStyleSingle);
    if (flags & UX_TV_STRIKE)
        d[NSStrikethroughStyleAttributeName] = @(NSUnderlineStyleSingle);
    d[@"UXParaFlags"] = @(flags & (UX_TV_PARA_FLAGS | 8)); // the paragraph's flags, the font index and monospace, as UXKit set them
    d[NSForegroundColorAttributeName] = colour ? ios_rgb(colour) : (lk->ink ? ios_rgb(lk->ink) : UIColor.labelColor);
    if (hi)
        d[NSBackgroundColorAttributeName] = ios_rgb(hi == 1 ? 0 : hi);
    NSMutableParagraphStyle* ps = [[NSMutableParagraphStyle alloc] init];
    int al = (flags >> 4) & 3;
    ps.alignment = al == 1 ? NSTextAlignmentRight : al == 2 ? NSTextAlignmentCenter : al == 3 ? NSTextAlignmentJustified : NSTextAlignmentLeft;
    // a quote level is an indent; a list item's later lines hang past its marker
    CGFloat in = (CGFloat)((((flags >> 8) & 7) + ((flags >> 14) & 7)) * UX_TV_QUOTE_INDENT);
    ps.firstLineHeadIndent = in;
    ps.headIndent = in + ((flags & UX_TV_LIST) ? UX_TV_LIST_HANG : 0);
    d[NSParagraphStyleAttributeName] = ps;
    return d;
    }
static NSAttributedString* ios_tv_build(const char* text, int nbytes, const int* runs, int nruns, const ios_tv_look* lk)
    {
    NSMutableAttributedString* out = [[NSMutableAttributedString alloc] init];
    int at = 0;
    for (int k = 0; k <= nruns; k++)
        {
        int s = k < nruns ? runs[k * UX_TV_RUN] : nbytes;
        int l = k < nruns ? runs[k * UX_TV_RUN + 1] : 0;
        if (s > at)
            {
            NSString* g = [[NSString alloc] initWithBytes:text + at length:(NSUInteger)(s - at) encoding:NSUTF8StringEncoding];
            if (g)
                [out appendAttributedString:[[NSAttributedString alloc] initWithString:g attributes:ios_tv_attrs(0, 0, 0, lk)]];
            at = s;
            }
        if (k == nruns || l <= 0 || s < at || s + l > nbytes)
            continue;
        NSString* p = [[NSString alloc] initWithBytes:text + s length:(NSUInteger)l encoding:NSUTF8StringEncoding];
        if (p)
            [out appendAttributedString:[[NSAttributedString alloc] initWithString:p
                                                                       attributes:ios_tv_attrs(runs[k * UX_TV_RUN + 2],
                                                                                               runs[k * UX_TV_RUN + 3],
                                                                                               runs[k * UX_TV_RUN + 4], lk)]];
        at = s + l;
        }
    return out;
    }
void ux_ios_make_textview(int handle, int node, int x, int y, int w, int h)
    {
    if (!gWin[handle] || node < 0 || node >= UXIOS_MAXN)
        return;
    UXNativeTextView* tv = [[UXNativeTextView alloc] initWithFrame:CGRectMake(x, y, w, h)];
    tv.uxUndo = [UXTvUndo new];
    tv.uxUndo.uxHandle = handle;
    tv.uxUndo.uxNode = node;
    tv.tag = handle * 4096 + node;
    tv.editable = YES;
    tv.selectable = YES;
    tv.font = [UIFont systemFontOfSize:UX_TV_FONT];
    tv.layer.borderWidth = 1.0;
    tv.layer.borderColor = UIColor.separatorColor.CGColor;
    tv.layer.cornerRadius = 5.0;
    gTvLook[handle][node] = gTvLookNone;
    tv.typingAttributes = ios_tv_attrs(0, 0, 0, &gTvLookNone);
    if (!gTvDelegate)
        gTvDelegate = [UXTvDelegate new];
    tv.delegate = gTvDelegate;
    if (!gTvTap)
        gTvTap = [UXTvTap new];
    UITapGestureRecognizer* tap = [[UITapGestureRecognizer alloc] initWithTarget:gTvTap action:@selector(tapped:)];
    tap.cancelsTouchesInView = NO;
    tap.delegate = gTvTap;
    [tv addGestureRecognizer:tap];
    [gWin[handle] addSubview:tv];
    gCtl[handle][node] = tv;
    gTv[handle][node] = tv;
    }
void ux_ios_textview_set_all(int handle, int node, const char* text, int nbytes, const int* runs, int nruns)
    {
    if (!UX_NODE_OK(handle, node)) return;
    UITextView* tv = ios_tv(handle, node);
    if (!tv)
        return;
    gTvQuiet++;
    tv.attributedText = ios_tv_build(text ? text : "", nbytes, runs, nruns, ios_look(tv));
    gTvLen[handle][node] = tv.textStorage.length;
    gTvQuiet--;
    }
void ux_ios_textview_replace(int handle, int node, int start, int len, const char* text, int nbytes,
                             const int* runs, int nruns, int attrsOnly)
    {
    UITextView* tv = ios_tv(handle, node);
    if (!tv)
        return;
    NSTextStorage* ts = tv.textStorage;
    NSString* s = ts.string;
    NSUInteger a = ios_u16_of(s, start), b = ios_u16_of(s, start + len);
    NSRange r = NSMakeRange(a, b - a);
    NSAttributedString* rep = ios_tv_build(text ? text : "", nbytes, runs, nruns, ios_look(tv));
    if (attrsOnly && rep.length != r.length)
        return;
    NSRange keep = tv.selectedRange;
    gTvQuiet++;
    [ts beginEditing];
    if (attrsOnly)
        [rep enumerateAttributesInRange:NSMakeRange(0, rep.length) options:0
                             usingBlock:^(NSDictionary* at, NSRange rr, BOOL* stop) {
                               [ts setAttributes:at range:NSMakeRange(r.location + rr.location, rr.length)];
                             }];
    else
        [ts replaceCharactersInRange:r withAttributedString:rep];
    [ts endEditing];
    if (attrsOnly)
        tv.selectedRange = keep;
    gTvLen[handle][node] = ts.length;
    gTvQuiet--;
    }
void ux_ios_textview_size(int handle, int node, int* nbytes, int* nruns)
    {
    if (!UX_NODE_OK(handle, node)) return;
    UITextView* tv = ios_tv(handle, node);
    *nbytes = 0;
    *nruns = 0;
    if (!tv)
        return;
    NSTextStorage* ts = tv.textStorage;
    *nbytes = (int)[ts.string lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
    __block int n = 0;
    [ts enumerateAttributesInRange:NSMakeRange(0, ts.length) options:0
                        usingBlock:^(NSDictionary* at, NSRange rr, BOOL* stop) { n++; }];
    *nruns = n;
    }
int ux_ios_textview_read(int handle, int node, char* buf, int cap, int* runs, int maxRuns)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    UITextView* tv = ios_tv(handle, node);
    if (!tv || cap <= 0)
        return 0;
    NSTextStorage* ts = tv.textStorage;
    NSString* s = ts.string;
    const char* u = s.UTF8String;
    int n = (int)strlen(u);
    if (n > cap - 1)
        n = cap - 1;
    memcpy(buf, u, (size_t)n);
    buf[n] = 0;
    __block int k = 0;
    const ios_tv_look* lk = ios_look(tv);
    int defSize = lk->size > 0 ? lk->size : (int)UX_TV_FONT;
    [ts enumerateAttributesInRange:NSMakeRange(0, ts.length) options:0
                        usingBlock:^(NSDictionary* at, NSRange rr, BOOL* stop) {
                          if (k >= maxRuns)
                              {
                              *stop = YES;
                              return;
                              }
                          int fl = 0, col = 0, sz = 0;
                          UIFont* f = at[NSFontAttributeName];
                          if (f)
                              {
                              UIFontDescriptorSymbolicTraits tr = f.fontDescriptor.symbolicTraits;
                              if (tr & UIFontDescriptorTraitBold)
                                  fl |= 1;
                              if (tr & UIFontDescriptorTraitItalic)
                                  fl |= 2;
                              if ((tr & UIFontDescriptorTraitMonoSpace) && !lk->mono)
                                  fl |= 8;
                              if ((int)(f.pointSize + 0.5) != defSize)
                                  sz = (int)(f.pointSize + 0.5);
                              }
                          NSNumber* ul = at[NSUnderlineStyleAttributeName];
                          if (ul && ul.integerValue != 0)
                              fl |= 4;
                          NSNumber* sk = at[NSStrikethroughStyleAttributeName];
                          if (sk && sk.integerValue != 0)
                              fl |= UX_TV_STRIKE;
                          NSNumber* pf = at[@"UXParaFlags"];
                          if (pf) // UXKit's own record: monospace by it, not by a family's fixed pitch
                              fl = (fl & ~8) | (pf.intValue & (UX_TV_PARA_FLAGS | 8));
                          else if (f && (fl & 8) == 0)
                              {
                              // typed text (UIKit leaves UXKit's record out of the typing attributes):
                              // the family's index from its name
                              for (int fi = 1; fi < 64; fi++)
                                  if (g_tv_font[fi] && [g_tv_font[fi] isEqualToString:f.familyName])
                                      {
                                      fl |= fi << 17;
                                      break;
                                      }
                              }
                          else if (f && (fl & 8))
                              {
                              for (int fi = 1; fi < 64; fi++)
                                  if (g_tv_font[fi] && [g_tv_font[fi] isEqualToString:f.familyName])
                                      {
                                      fl = (fl & ~8) | (fi << 17); // a fixed-pitch family, not monospace
                                      break;
                                      }
                              }
                          NSParagraphStyle* ps = at[NSParagraphStyleAttributeName];
                          if (ps)
                              {
                              NSTextAlignment a = ps.alignment;
                              fl |= (a == NSTextAlignmentRight ? 1 : a == NSTextAlignmentCenter ? 2
                                                                 : a == NSTextAlignmentJustified ? 3 : 0) << 4;
                              }
                          UIColor* c = at[NSForegroundColorAttributeName];
                          CGFloat r = 0, g = 0, b = 0, al = 0;
                          if (c && ![c isEqual:UIColor.labelColor] && [c getRed:&r green:&g blue:&b alpha:&al])
                              col = 0x01000000 | ((int)(r * 255 + 0.5) << 16) | ((int)(g * 255 + 0.5) << 8) | (int)(b * 255 + 0.5);
                          if (col && col == lk->ink)
                              col = 0; // the view's ink: no colour of its own
                          UIColor* hc = at[NSBackgroundColorAttributeName];
                          CGFloat hr = 0, hg = 0, hb = 0, ha = 0;
                          if (hc && [hc getRed:&hr green:&hg blue:&hb alpha:&ha])
                              {
                              int hv = ((int)(hr * 255 + 0.5) << 16) | ((int)(hg * 255 + 0.5) << 8) | (int)(hb * 255 + 0.5);
                              sz |= (hv ? hv : 1) << 8;
                              }
                          int b0 = ios_u8_of(s, rr.location), b1 = ios_u8_of(s, rr.location + rr.length);
                          runs[k * UX_TV_RUN] = b0;
                          runs[k * UX_TV_RUN + 1] = b1 - b0;
                          runs[k * UX_TV_RUN + 2] = fl;
                          runs[k * UX_TV_RUN + 3] = col;
                          runs[k * UX_TV_RUN + 4] = sz;
                          k++;
                        }];
    return k;
    }
void ux_ios_textview_selection(int handle, int node, int* start, int* len)
    {
    if (!UX_NODE_OK(handle, node)) return;
    UITextView* tv = ios_tv(handle, node);
    *start = 0;
    *len = 0;
    if (!tv)
        return;
    NSString* s = tv.textStorage.string;
    NSRange r = tv.selectedRange;
    int b0 = ios_u8_of(s, r.location), b1 = ios_u8_of(s, r.location + r.length);
    *start = b0;
    *len = b1 - b0;
    }
void ux_ios_textview_set_selection(int handle, int node, int start, int len)
    {
    if (!UX_NODE_OK(handle, node)) return;
    UITextView* tv = ios_tv(handle, node);
    if (!tv)
        return;
    NSString* s = tv.textStorage.string;
    NSUInteger a = ios_u16_of(s, start), b = ios_u16_of(s, start + len);
    gTvQuiet++;
    tv.selectedRange = NSMakeRange(a, b - a);
    [tv scrollRangeToVisible:NSMakeRange(a, b - a)];
    gTvQuiet--;
    }
void ux_ios_textview_set_typing(int handle, int node, int flags, int colour, int size)
    {
    if (!UX_NODE_OK(handle, node)) return;
    UITextView* tv = ios_tv(handle, node);
    if (tv)
        tv.typingAttributes = ios_tv_attrs(flags, colour, size, ios_look(tv));
    }
// The look.  A UITextView draws its caret and its selection in one tint, so the caret's colour (or
// else the selection's) is that tint.
void ux_ios_textview_set_look(int handle, int node, int bg, int ink, int caret, int sel, int size, int mono)
    {
    if (!UX_NODE_OK(handle, node)) return;
    UITextView* tv = ios_tv(handle, node);
    if (!tv)
        return;
    ios_tv_look* lk = &gTvLook[handle][node];
    lk->bg = bg;
    lk->ink = ink;
    lk->caret = caret;
    lk->sel = sel;
    lk->size = size;
    lk->mono = mono;
    tv.backgroundColor = bg ? ios_rgb(bg) : UIColor.systemBackgroundColor;
    int tint = caret ? caret : sel;
    tv.tintColor = tint ? ios_rgb(tint) : nil;
    tv.typingAttributes = ios_tv_attrs(0, 0, 0, lk);
    }
/* Editable or not (read-only: it still selects and copies), and the height of its laid-out text at a
 * width, the container's insets included.  The app's own changes (set_all, replace) write the text storage
 * directly, so read-only does not refuse them. */
void ux_ios_textview_set_placeholder(int handle, int node, const char* text)
    {
    if (!UX_NODE_OK(handle, node)) return;
    UITextView* tv = ios_tv(handle, node);
    if (![tv isKindOfClass:[UXNativeTextView class]])
        return;
    UXNativeTextView* ntv = (UXNativeTextView*)tv;
    if (!ntv.uxPlaceholder)
        {
        if (!text || !text[0])
            return;
        UILabel* l = [[UILabel alloc] initWithFrame:CGRectZero];
        l.textColor = [UIColor placeholderTextColor];
        l.numberOfLines = 0;
        l.userInteractionEnabled = NO;
        ntv.uxPlaceholder = l;
        [ntv addSubview:l];
        }
    /* no text style: a font with one hyphenates a long word at a line's end (an address, a link) */
    ntv.uxPlaceholder.font = ntv.font ?: [UIFont systemFontOfSize:17];
    ntv.uxPlaceholder.text = text ? [NSString stringWithUTF8String:text] : @"";
    [ntv uxSyncPlaceholder];
    [ntv setNeedsLayout];
    }
/* For tests: a text view's placeholder into out; 1 while it shows (the text empty), else 0. */
int ux_ios_test_textview_placeholder(int handle, int node, char* out, int cap)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    UITextView* tv = ios_tv(handle, node);
    UILabel* l = [tv isKindOfClass:[UXNativeTextView class]] ? ((UXNativeTextView*)tv).uxPlaceholder : nil;
    if (cap > 0)
        snprintf(out, (size_t)cap, "%s", l.text ? [l.text UTF8String] : "");
    return l && !l.hidden ? 1 : 0;
    }
/* Embedded in a document: no border, no scrolling of its own, no background; the document sizes it to its
 * text and scrolls it. */
void ux_ios_textview_set_embedded(int handle, int node, int on)
    {
    if (!UX_NODE_OK(handle, node)) return;
    UITextView* tv = ios_tv(handle, node);
    if (!tv)
        return;
    tv.scrollEnabled = !on;
    tv.showsVerticalScrollIndicator = !on;
    tv.layer.borderWidth = on ? 0.0 : 1.0;
    tv.layer.cornerRadius = on ? 0.0 : 5.0;
    tv.backgroundColor = on ? UIColor.clearColor : UIColor.systemBackgroundColor;
    }
/* Misspellings marked as the user types (bit 0): UIKit's own checker on the text view; it checks no
   grammar.  ux_ios_textview_spelling reads it back. */
void ux_ios_textview_set_spelling(int handle, int node, int flags)
    {
    if (!UX_NODE_OK(handle, node)) return;
    UITextView* tv = ios_tv(handle, node);
    if (!tv)
        return;
    UITextSpellCheckingType want = (flags & 1) ? UITextSpellCheckingTypeYes : UITextSpellCheckingTypeNo;
    if (tv.spellCheckingType != want)
        {
        tv.spellCheckingType = want;
        if (tv.isFirstResponder)
            [tv reloadInputViews];
        }
    }
int ux_ios_textview_spelling(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    UITextView* tv = ios_tv(handle, node);
    if (!tv)
        return -1;
    return tv.spellCheckingType == UITextSpellCheckingTypeNo ? 0 : 1;
    }
/* For tests: whether the text view has a border or scrolls itself (1), or neither (0); -1 for none. */
int ux_ios_test_textview_framed(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    UITextView* tv = ios_tv(handle, node);
    if (!tv)
        return -1;
    return (tv.layer.borderWidth > 0.0 || tv.scrollEnabled) ? 1 : 0;
    }
void ux_ios_textview_set_editable(int handle, int node, int on)
    {
    if (!UX_NODE_OK(handle, node)) return;
    UITextView* tv = ios_tv(handle, node);
    if (tv)
        {
        tv.editable = (on != 0);
        tv.selectable = YES;
        }
    }
int ux_ios_textview_content_height(int handle, int node, int width)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    UITextView* tv = ios_tv(handle, node);
    if (!tv)
        return 0;
    /* at the width asked for, which the toolkit may not have given the view yet: sizeThatFits measures at
     * any width without changing the view's own */
    CGFloat w = width > 0 ? (CGFloat)width : tv.bounds.size.width;
    if (w <= 0)
        return 0;
    return (int)ceil([tv sizeThatFits:CGSizeMake(w, CGFLOAT_MAX)].height);
    }
/* For tests: 1 if the native view takes the user's edits, plus 2 if it selects; -1 for no view. */
int ux_ios_test_textview_editable(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    UITextView* tv = ios_tv(handle, node);
    return tv ? (tv.editable ? 1 : 0) + (tv.selectable ? 2 : 0) : -1;
    }
void ux_ios_textview_focus(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node)) return;
    UITextView* tv = ios_tv(handle, node);
    if (tv)
        [tv becomeFirstResponder];
    }
/* Whether the native text view is first responder: 1 or 0 (-1 for no such view). */
int ux_ios_textview_has_focus(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    UITextView* tv = ios_tv(handle, node);
    if (!tv)
        return -1;
    return [tv isFirstResponder] ? 1 : 0;
    }
/* A view the toolkit draws took the keyboard: the window's drawn content becomes first responder (the
 * text view that had it lets go, and the on-screen keyboard goes), so hardware keys reach the toolkit. */
void ux_ios_view_took_focus(int handle)
    {
    if (handle >= 0 && handle < UXIOS_MAXW && gDraw[handle])
        [gDraw[handle] becomeFirstResponder];
    }
/* the rigs': a hardware key press as UIKit routes it, to whichever view is first responder -- the
 * drawn content (its key to the toolkit) or a text view (its edges, then its own caret move) */
void ux_ios_test_press(int handle, int code)
    {
    if (handle < 0 || handle >= UXIOS_MAXW)
        return;
    if (gDraw[handle] && gDraw[handle].isFirstResponder)
        {
        [(UXDrawView*)gDraw[handle] uxKeyHID:code characters:@"" modifiers:0];
        return;
        }
    for (int n = 0; n < UXIOS_MAXN; n++)
        if (gTv[handle][n] && gTv[handle][n].isFirstResponder)
            {
            void ux_ios_test_textview_key(int, int, int);
            ux_ios_test_textview_key(handle, n, code);
            return;
            }
    }
/* the rigs': Shift with a key, as a hardware keyboard sends it to whichever view is first responder -- a
 * text view (its extend edge first, then its own selection) or the drawn content (to the toolkit) */
void ux_ios_test_press_shift(int handle, int code)
    {
    if (handle < 0 || handle >= UXIOS_MAXW)
        return;
    long mods = 0;
    if (@available(iOS 13.4, *))
        mods = UIKeyModifierShift;
    if (gDraw[handle] && gDraw[handle].isFirstResponder)
        {
        [(UXDrawView*)gDraw[handle] uxKeyHID:code characters:@"" modifiers:mods];
        return;
        }
    for (int n = 0; n < UXIOS_MAXN; n++)
        if (gTv[handle][n] && gTv[handle][n].isFirstResponder && [gTv[handle][n] isKindOfClass:[UXNativeTextView class]])
            {
            UXNativeTextView* t = (UXNativeTextView*)gTv[handle][n];
            if ([t uxExtendForKey:code])
                return;
            NSRange s = t.selectedRange;
            if (code == 0x4F && s.location + s.length < t.textStorage.length)
                t.selectedRange = NSMakeRange(s.location, s.length + 1);
            return;
            }
    }
/* the rigs': a character key (no modifiers) as a hardware keyboard sends it to the drawn content */
void ux_ios_test_press_chars(int handle, int code, const char* chars)
    {
    if (handle < 0 || handle >= UXIOS_MAXW || !gDraw[handle] || !gDraw[handle].isFirstResponder)
        return;
    [(UXDrawView*)gDraw[handle] uxKeyHID:code characters:[NSString stringWithUTF8String:chars] modifiers:0];
    }
/* the rigs': a key with Command (and Shift) as a hardware keyboard sends it to the drawn content while it
 * holds the keyboard -- Command-Z on a selected part */
void ux_ios_test_press_command(int handle, int code, const char* chars, int shift)
    {
    if (handle < 0 || handle >= UXIOS_MAXW || !gDraw[handle] || !gDraw[handle].isFirstResponder)
        return;
    long mods = 0;
    if (@available(iOS 13.4, *))
        mods = UIKeyModifierCommand | (shift ? UIKeyModifierShift : 0);
    [(UXDrawView*)gDraw[handle] uxKeyHID:code characters:[NSString stringWithUTF8String:chars] modifiers:mods];
    }
/* the rigs': a hardware key with modifiers (1 Shift, 2 Control), as UIKit routes it to the first
 * responder: the drawn content's key to the toolkit, or a text view's Control-Tab */
/* For tests: the main run loop turned for ms (what an action posted is delivered). */
void ux_ios_test_spin(int ms)
    {
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:ms / 1000.0]];
    }
/* For tests: an edit action (copy:, cut:, paste:) sent to the first responder, as the edit menu sends it;
 * 1 if one took it. */
int ux_ios_test_responder_action(const char* sel)
    {
    return [[UIApplication sharedApplication] sendAction:sel_registerName(sel) to:nil from:nil forEvent:nil] ? 1 : 0;
    }
void ux_ios_test_press_mods(int handle, int code, int mods)
    {
    if (handle < 0 || handle >= UXIOS_MAXW)
        return;
    long m = 0;
    if (@available(iOS 13.4, *))
        m = ((mods & 1) ? UIKeyModifierShift : 0) | ((mods & 2) ? UIKeyModifierControl : 0) | ((mods & 4) ? UIKeyModifierCommand : 0);
    if (gDraw[handle] && gDraw[handle].isFirstResponder)
        {
        [(UXDrawView*)gDraw[handle] uxKeyHID:code characters:@"" modifiers:m];
        return;
        }
    for (int n = 0; n < UXIOS_MAXN; n++)
        if (gTv[handle][n] && gTv[handle][n].isFirstResponder && [gTv[handle][n] isKindOfClass:[UXNativeTextView class]])
            {
            if (![(UXNativeTextView*)gTv[handle][n] uxFormatKey:code modifiers:m])
                [(UXNativeTextView*)gTv[handle][n] uxPartKey:code modifiers:m];
            return;
            }
    }
/* For tests: the edit menu's (and an iPad's Command-key) Bold (0), Italic (1), Underline (2) sent to a
 * text view, as UIKit sends them. */
void ux_ios_test_textview_toggle(int handle, int node, int which)
    {
    if (handle < 0 || handle >= UXIOS_MAXW || node < 0 || node >= UXIOS_MAXN || !gTv[handle][node])
        return;
    UITextView* tv = (UITextView*)gTv[handle][node];
    if (which == 0)
        [tv toggleBoldface:nil];
    else if (which == 1)
        [tv toggleItalics:nil];
    else
        [tv toggleUnderline:nil];
    }
/* For tests: at byte b of a text view's text, the paragraph's first-line and later-line indents, and
 * whether the character is struck through and underlined.  0 when there is no such view or byte. */
int ux_ios_test_textview_para(int handle, int node, int b, int* first, int* head, int* strike, int* under)
    {
    if (handle < 0 || handle >= UXIOS_MAXW || node < 0 || node >= UXIOS_MAXN || !gTv[handle][node])
        return 0;
    UITextView* tv = (UITextView*)gTv[handle][node];
    NSString* s = tv.textStorage.string;
    NSData* u8 = [s dataUsingEncoding:NSUTF8StringEncoding];
    if (b < 0 || b >= (int)u8.length)
        return 0;
    const unsigned char* ub = (const unsigned char*)u8.bytes;
    while (b > 0 && (ub[b] & 0xC0) == 0x80) // inside a character: from its start
        b--;
    NSString* pre = [[NSString alloc] initWithBytes:u8.bytes length:(NSUInteger)b encoding:NSUTF8StringEncoding];
    NSDictionary* at = [tv.textStorage attributesAtIndex:pre.length effectiveRange:NULL];
    NSParagraphStyle* ps = at[NSParagraphStyleAttributeName];
    *first = ps ? (int)ps.firstLineHeadIndent : 0;
    *head = ps ? (int)ps.headIndent : 0;
    NSNumber* st = at[NSStrikethroughStyleAttributeName];
    *strike = st && st.integerValue != 0;
    NSNumber* ul = at[NSUnderlineStyleAttributeName];
    *under = ul && ul.integerValue != 0;
    return 1;
    }
/* For tests: how byte b shows -- v[0] the point size, v[1] 1 if bold, v[2] the highlight (0x01RRGGBB, 0
 * none), v[3] the first line's indent, v[4] the alignment (UX_ALIGN_*) -- and its font's family. */
int ux_ios_test_textview_look(int handle, int node, int b, int* v, char* fam, int cap)
    {
    if (handle < 0 || handle >= UXIOS_MAXW || node < 0 || node >= UXIOS_MAXN || !gTv[handle][node] || cap <= 0)
        return 0;
    UITextView* tv = (UITextView*)gTv[handle][node];
    NSString* s = tv.textStorage.string;
    NSData* u8 = [s dataUsingEncoding:NSUTF8StringEncoding];
    if (b < 0 || b >= (int)u8.length)
        return 0;
    const unsigned char* ub = (const unsigned char*)u8.bytes;
    while (b > 0 && (ub[b] & 0xC0) == 0x80)
        b--;
    NSString* pre = [[NSString alloc] initWithBytes:u8.bytes length:(NSUInteger)b encoding:NSUTF8StringEncoding];
    NSDictionary* at = [tv.textStorage attributesAtIndex:pre.length effectiveRange:NULL];
    UIFont* f = at[NSFontAttributeName];
    v[0] = f ? (int)(f.pointSize + 0.5) : 0;
    v[1] = f && (f.fontDescriptor.symbolicTraits & UIFontDescriptorTraitBold) ? 1 : 0;
    UIColor* hc = at[NSBackgroundColorAttributeName];
    CGFloat r = 0, g = 0, bl = 0, al = 0;
    v[2] = hc && [hc getRed:&r green:&g blue:&bl alpha:&al]
               ? 0x1000000 | ((int)(r * 255 + 0.5) << 16) | ((int)(g * 255 + 0.5) << 8) | (int)(bl * 255 + 0.5)
               : 0;
    NSParagraphStyle* ps = at[NSParagraphStyleAttributeName];
    v[3] = ps ? (int)ps.firstLineHeadIndent : 0;
    NSTextAlignment a = ps ? ps.alignment : NSTextAlignmentLeft;
    v[4] = a == NSTextAlignmentRight ? 1 : a == NSTextAlignmentCenter ? 2 : a == NSTextAlignmentJustified ? 3 : 0;
    snprintf(fam, (size_t)cap, "%s", f ? f.familyName.UTF8String : "");
    return 1;
    }
/* the rigs': Undo (redo: Redo) as UIKit sends it -- a Command-Z, a shake, the three-finger swipe -- to the
 * text view's undo manager, if that manager says it can.  1 if it could. */
int ux_ios_test_textview_undo_manager(int handle, int node, int redo)
    {
    if (handle < 0 || handle >= UXIOS_MAXW || node < 0 || node >= UXIOS_MAXN || !gTv[handle][node])
        return 0;
    NSUndoManager* um = gTv[handle][node].undoManager;
    if (!um || (redo ? ![um canRedo] : ![um canUndo]))
        return 0;
    if (redo)
        [um redo];
    else
        [um undo];
    return 1;
    }
/* the rigs': whether the window's drawn content holds the keyboard (2), a text view does (1), or neither */
int ux_ios_test_keyboard_holder(int handle)
    {
    if (handle < 0 || handle >= UXIOS_MAXW)
        return 0;
    if (gDraw[handle] && gDraw[handle].isFirstResponder)
        return 2;
    for (int n = 0; n < UXIOS_MAXN; n++)
        if (gTv[handle][n] && gTv[handle][n].isFirstResponder)
            return 1;
    return 0;
    }
/* the rigs': an edge key as a hardware key press reaches the view (its HID usage: 0x52 up, 0x51 down,
 * 0x50 left, 0x4F right, 0x4C forward delete), or Backspace as the keyboard sends it (deleteBackward);
 * a key the toolkit did not take goes on to the view as UIKit would move the caret or delete. */
void ux_ios_test_textview_key(int handle, int node, int code)
    {
    if (!UX_NODE_OK(handle, node)) return;
    UITextView* tv = ios_tv(handle, node);
    if (![tv isKindOfClass:[UXNativeTextView class]])
        return;
    UXNativeTextView* t = (UXNativeTextView*)tv;
    if (code == 0x2A)
        {
        [t deleteBackward];
        return;
        }
    if ([t uxEdgeForKey:code])
        return;
    NSRange s = t.selectedRange;
    NSUInteger n = t.textStorage.length;
    if (code == 0x50 && s.location > 0)
        t.selectedRange = NSMakeRange(s.location - 1, 0);
    else if (code == 0x4F && s.location < n)
        t.selectedRange = NSMakeRange(s.location + 1, 0);
    }
/* the rigs': text inserted at the selection as the keyboard inserts it (the view reports it) */
void ux_ios_test_textview_type(int handle, int node, const char* text)
    {
    if (!UX_NODE_OK(handle, node)) return;
    UITextView* tv = ios_tv(handle, node);
    if (!tv)
        return;
    NSString* t = [NSString stringWithUTF8String:text];
    // the keyboard asks the delegate before it inserts
    if ([tv.delegate respondsToSelector:@selector(textView:shouldChangeTextInRange:replacementText:)] &&
        ![tv.delegate textView:tv shouldChangeTextInRange:tv.selectedRange replacementText:t])
        return;
    [tv insertText:t];
    }
/* ...and the undo the system's gestures and keys reach: the text view's undo manager */
int ux_ios_test_textview_undo(int handle, int node, int redo)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    UITextView* tv = ios_tv(handle, node);
    NSUndoManager* um = tv.undoManager;
    if (!um)
        return 0;
    if (redo ? !um.canRedo : !um.canUndo)
        return 0;
    redo ? [um redo] : [um undo];
    return 1;
    }

// A toolbar item's picture, after it is added: an SF Symbol by name, or the app's own (w x h pixels of
// 0xAARRGGBB, top row first).  With a picture the item shows it in place of its title.
static UXBarItem* ios_bar_item(int handle, int node, int tag)
    {
    UIView* c = gCtl[handle][node];
    if (![c isKindOfClass:UIToolbar.class])
        return nil;
    for (UIBarButtonItem* it in ((UIToolbar*)c).items)
        if ([it isKindOfClass:UXBarItem.class] && ((UXBarItem*)it).uxTag == tag)
            return (UXBarItem*)it;
    return nil;
    }
void ux_ios_toolbar_symbol(int handle, int node, int tag, const char* sym)
    {
    if (!UX_NODE_OK(handle, node)) return;
    UXBarItem* it = ios_bar_item(handle, node, tag);
    if (!it || !sym || !sym[0])
        return;
    UIImage* img = ios_symbol_image(sym);
    if (img)
        it.image = img;
    }
void ux_ios_toolbar_pixels(int handle, int node, int tag, const unsigned int* argb, int w, int h)
    {
    if (!UX_NODE_OK(handle, node)) return;
    UXBarItem* it = ios_bar_item(handle, node, tag);
    if (!it || !argb || w <= 0 || h <= 0)
        return;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, w, h, 8, w * 4, cs,
                                             kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    unsigned int* px = (unsigned int*)CGBitmapContextGetData(ctx);
    for (int i = 0; i < w * h; i++)
        {
        unsigned int v = argb[i], a = v >> 24;
        px[i] = (a << 24) | ((((v >> 16) & 255) * a / 255) << 16) | ((((v >> 8) & 255) * a / 255) << 8) | ((v & 255) * a / 255);
        }
    CGImageRef ci = CGBitmapContextCreateImage(ctx);
    it.image = [UIImage imageWithCGImage:ci scale:(CGFloat)w / 22.0 orientation:UIImageOrientationUp];
    CGImageRelease(ci);
    CGContextRelease(ctx);
    CGColorSpaceRelease(cs);
    }
/* tests: whether the toolbar item with this tag shows a picture */
int ux_ios_test_toolbar_has_image(int handle, int node, int tag)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    UXBarItem* it = ios_bar_item(handle, node, tag);
    return it && it.image ? 1 : 0;
    }

// Posted work (UXViewDriver.setPostedHook): another thread posted to RunLoop.main().  A wake puts
// one block on the main dispatch queue; it runs fn on the UI thread, outside any draw.  One block
// at a time: the flag is cleared before fn runs, and the poster queues its work before it wakes.
static void (*g_ios_posted_fn)(void) = NULL;
static int g_ios_posted_queued = 0;
void ux_ios_set_posted_hook(void* fn)
    {
    g_ios_posted_fn = (void (*)(void))fn;
    }
void ux_ios_wake_posted(void)
    {
    if (__atomic_exchange_n(&g_ios_posted_queued, 1, __ATOMIC_SEQ_CST) != 0)
        return;
    dispatch_async(dispatch_get_main_queue(), ^{
        __atomic_store_n(&g_ios_posted_queued, 0, __ATOMIC_SEQ_CST);
        if (g_ios_posted_fn)
            g_ios_posted_fn();
    });
    }

// Busy (UXApplication.beginBusy): an NSProcessInfo activity while the app works for the user, as on
// macOS.  One is open at a time: begun on the first beginBusy, ended on the last endBusy.
static id g_ios_busy_activity = nil; // ARC-strong
void ux_ios_set_busy(int on, const char* reason)
    {
    if (on && !g_ios_busy_activity)
        {
        NSString* why = reason ? [NSString stringWithUTF8String:reason] : @"Working";
        g_ios_busy_activity = [[NSProcessInfo processInfo]
            beginActivityWithOptions:NSActivityUserInitiatedAllowingIdleSystemSleep reason:why];
        }
    else if (!on && g_ios_busy_activity)
        {
        [[NSProcessInfo processInfo] endActivity:g_ios_busy_activity];
        g_ios_busy_activity = nil;
        }
    }

// ---- UXHTMLView: a sandboxed WKWebView (shared with the AppKit shim) ------------------------------
#define UX_WK_FN(name) ux_ios_##name
#define UX_WK_MAXW UXIOS_MAXW
#define UX_WK_MAXN UXIOS_MAXN
#define UX_WK_PARENT(h) gWin[h]
#define UX_WK_CTL(h, n) gCtl[h][n]
#define UX_WK_MAC 0
#include "ux_wk_html.h"
/* A snapshot and the window's web views: drawViewHierarchyInRect does not have a web view's page
 * (WebKit draws it in another process, and a page set in the same turn is not even loaded), so each
 * visible web view's page is waited for -- at most two seconds in all -- taken with WebKit's own
 * snapshot, and drawn over its frame.  ctx is flipped to UIKit's y-down; (x, y) the region's origin
 * in the window. */
static void uxIosDrawWebViews(int handle, CGContextRef ctx, int x, int y)
    {
    Class wk = NSClassFromString(@"WKWebView");
    UIView* win = gWin[handle];
    if (!wk || !win)
        return;
    NSDate* limit = [NSDate dateWithTimeIntervalSinceNow:2.0];
    for (int n = 0; n < UXIOS_MAXN; n++)
        {
        UIView* c = gCtl[handle][n];
        if (!c || ![c isKindOfClass:wk] || c.hidden || c.bounds.size.width <= 0 || c.bounds.size.height <= 0)
            continue;
        BOOL shown = YES;
        for (UIView* a = c; a && a != win; a = a.superview)
            if (a.hidden)
                shown = NO;
        if (!shown)
            continue;
        WKWebView* wv = (WKWebView*)c;
        while (wv.isLoading && [limit timeIntervalSinceNow] > 0)
            [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
        __block UIImage* pic = nil;
        __block int done = 0;
        WKSnapshotConfiguration* cfg = [NSClassFromString(@"WKSnapshotConfiguration") new];
        cfg.afterScreenUpdates = YES;
        [wv takeSnapshotWithConfiguration:cfg completionHandler:^(UIImage* img, NSError* err) {
            pic = img;
            done = 1;
        }];
        while (!done && [limit timeIntervalSinceNow] > 0)
            [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
        if (!pic)
            continue;
        CGRect r = [c convertRect:c.bounds toView:win];
        r.origin.x -= x;
        r.origin.y -= y;
        UIGraphicsPushContext(ctx);
        [pic drawInRect:r];
        UIGraphicsPopContext();
        }
    }

/* ── printing (UXPrint) ─────────────────────────────────────────────────────────────────────────────
 * HTML in an offscreen sandboxed web view (the HTML view's: cid: through the resource hook as handle 0,
 * node = the job), printed with UIPrintInteractionController and the web view's print formatter; a drawn
 * view as its picture.  With a PDF path nothing is shown: a print page renderer draws the pages into
 * a PDF context, written there before the call returns. */
typedef void (*ux_print_done_fn)(int job, int result);
static ux_print_done_fn gPrintDone = 0;
static NSMutableArray* gPrintKeep = nil;
void ux_ios_print_set_hook(void* done)
    {
    gPrintDone = (ux_print_done_fn)done;
    }
static int ios_print_pdf(UIPrintFormatter* fmt, const char* path)
    {
    UIPrintPageRenderer* r = [UIPrintPageRenderer new];
    [r addPrintFormatter:fmt startingAtPageAtIndex:0];
    CGRect paper = CGRectMake(0, 0, 612, 792);
    CGRect printable = CGRectInset(paper, 36, 36);
    [r setValue:[NSValue valueWithCGRect:paper] forKey:@"paperRect"];
    [r setValue:[NSValue valueWithCGRect:printable] forKey:@"printableRect"];
    NSMutableData* d = [NSMutableData data];
    UIGraphicsBeginPDFContextToData(d, paper, nil);
    [r prepareForDrawingPages:NSMakeRange(0, (NSUInteger)[r numberOfPages])];
    NSInteger n = [r numberOfPages];
    for (NSInteger i = 0; i < n; i++)
        {
        UIGraphicsBeginPDFPage();
        [r drawPageAtIndex:i inRect:UIGraphicsGetPDFContextBounds()];
        }
    UIGraphicsEndPDFContext();
    return n > 0 && [d writeToFile:[NSString stringWithUTF8String:path] atomically:YES] ? 1 : 0;
    }
static void ios_print_show(int job, id item, UIPrintFormatter* fmt, const char* title, id keep)
    {
    UIPrintInteractionController* pc = [UIPrintInteractionController sharedPrintController];
    UIPrintInfo* info = [UIPrintInfo printInfo];
    info.outputType = UIPrintInfoOutputGeneral;
    info.jobName = title ? [NSString stringWithUTF8String:title] : @"";
    pc.printInfo = info;
    pc.printFormatter = fmt;
    if (item)
        pc.printingItem = item;
    if (!gPrintKeep)
        gPrintKeep = [NSMutableArray new];
    if (keep)
        [gPrintKeep addObject:keep];
    [pc presentAnimated:YES completionHandler:^(UIPrintInteractionController* c, BOOL completed, NSError* err) {
      (void)c;
      if (keep)
          [gPrintKeep removeObject:keep];
      if (gPrintDone)
          gPrintDone(job, err ? -1 : (completed ? 1 : 0));
    }];
    }
int ux_ios_print_html(int job, const char* html, int nbytes, const char* title, const char* pdfPath)
    {
    WKWebView* wv = ux_wk_sandboxed(0, job, CGRectMake(0, 0, 612, 792));
    if (!wv)
        return 0;
    NSString* s = [[NSString alloc] initWithBytes:html length:(NSUInteger)(nbytes > 0 ? nbytes : 0) encoding:NSUTF8StringEncoding];
    [wv loadHTMLString:(s ? s : @"") baseURL:nil];
    NSDate* limit = [NSDate dateWithTimeIntervalSinceNow:10.0];
    while ([wv isLoading] && [limit timeIntervalSinceNow] > 0)
        [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    UIViewPrintFormatter* fmt = [wv viewPrintFormatter];
    if (pdfPath)
        {
        int ok = ios_print_pdf(fmt, pdfPath);
        if (gPrintDone)
            gPrintDone(job, ok ? 1 : -1);
        return ok;
        }
    ios_print_show(job, nil, fmt, title, wv);
    return 1;
    }
int ux_ios_print_image(int job, const unsigned char* rgba, int w, int h, const char* title, const char* pdfPath)
    {
    if (!rgba || w <= 0 || h <= 0)
        return 0;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef cg = CGBitmapContextCreate(NULL, (size_t)w, (size_t)h, 8, (size_t)w * 4, cs, kCGImageAlphaPremultipliedLast);
    memcpy(CGBitmapContextGetData(cg), rgba, (size_t)w * (size_t)h * 4);
    CGImageRef ci = CGBitmapContextCreateImage(cg);
    UIImage* img = [UIImage imageWithCGImage:ci];
    CGImageRelease(ci);
    CGContextRelease(cg);
    CGColorSpaceRelease(cs);
    if (pdfPath)
        {
        NSMutableData* d = [NSMutableData data];
        CGRect paper = CGRectMake(0, 0, 612, 792);
        UIGraphicsBeginPDFContextToData(d, paper, nil);
        UIGraphicsBeginPDFPage();
        CGFloat k = MIN((612 - 72) / (CGFloat)w, (792 - 72) / (CGFloat)h);
        [img drawInRect:CGRectMake(36, 36, w * k, h * k)];
        UIGraphicsEndPDFContext();
        int ok = [d writeToFile:[NSString stringWithUTF8String:pdfPath] atomically:YES] ? 1 : 0;
        if (gPrintDone)
            gPrintDone(job, ok ? 1 : -1);
        return ok;
        }
    ios_print_show(job, img, nil, title, nil);
    return 1;
    }
/* For tests: a PDF's page count, and its text into out (PDFKit, loaded by name). */
int ux_ios_test_pdf_text(const char* path, char* out, int cap)
    {
    if (cap > 0)
        out[0] = 0;
    dlopen("/System/Library/Frameworks/PDFKit.framework/PDFKit", RTLD_NOW);
    Class pdf = NSClassFromString(@"PDFDocument");
    if (!pdf || !path)
        return -1;
    id doc = [[pdf alloc] initWithURL:[NSURL fileURLWithPath:[NSString stringWithUTF8String:path]]];
    if (!doc)
        return -1;
    NSString* t = [doc valueForKey:@"string"];
    snprintf(out, (size_t)cap, "%s", t ? [t UTF8String] : "");
    return [[doc valueForKey:@"pageCount"] intValue];
    }
/* Tests: a source-list row as "group selectable title|badge|image" (or "" for no table). */
int ux_ios_test_sourcelist_row(int handle, int node, int row, char* out, int cap)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    if (cap > 0)
        out[0] = 0;
    UITableView* tv = (UITableView*)gCtl[handle][node];
    if (![tv isKindOfClass:UITableView.class] || row < 0 || row >= [tv numberOfRowsInSection:0])
        return 0;
    NSIndexPath* ip = [NSIndexPath indexPathForRow:row inSection:0];
    UITableViewCell* cell = [tv.dataSource tableView:tv cellForRowAtIndexPath:ip];
    BOOL selectable = [(id<UITableViewDelegate>)tv.delegate tableView:tv willSelectRowAtIndexPath:ip] != nil;
    UILabel* l = (UILabel*)[cell.contentView viewWithTag:100];
    UILabel* b = (UILabel*)[cell.contentView viewWithTag:301];
    UIImageView* iv = (UIImageView*)[cell.contentView viewWithTag:300];
    BOOL group = l.font.pointSize < 14;
    snprintf(out, (size_t)cap, "%d %d %s|%s|%d", group ? 1 : 0, selectable ? 1 : 0, l.text ? l.text.UTF8String : "",
             (b && !b.hidden && b.text) ? b.text.UTF8String : "", (iv && !iv.hidden && iv.image) ? 1 : 0);
    return 1;
    }

/* Tests: what a cell shows ("draw" for a self-drawn column, else its text), a row's height, and the
   pixel at (x, y) of a self-drawn column, rendered on its own. */
int ux_ios_test_table_cell(int handle, int node, int row, int col, char* out, int cap)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    if (cap > 0)
        out[0] = 0;
    UITableView* tv = (UITableView*)gCtl[handle][node];
    if (![tv isKindOfClass:UITableView.class])
        return 0;
    UITableViewCell* cell = [tv.dataSource tableView:tv cellForRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:0]];
    UIView* dv = [cell.contentView viewWithTag:500 + col];
    UILabel* l = (UILabel*)[cell.contentView viewWithTag:100 + col];
    if (dv && !dv.hidden)
        snprintf(out, (size_t)cap, "draw");
    else
        snprintf(out, (size_t)cap, "%s", l.text ? l.text.UTF8String : "");
    return 1;
    }
int ux_ios_test_table_row_height(int handle, int node, int row)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    UITableView* tv = (UITableView*)gCtl[handle][node];
    if (![tv isKindOfClass:UITableView.class])
        return -1;
    return (int)[(id<UITableViewDelegate>)tv.delegate tableView:tv heightForRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:0]];
    }
int ux_ios_test_table_cell_pixel(int handle, int node, int row, int col, int x, int y)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    UITableView* tv = (UITableView*)gCtl[handle][node];
    if (![tv isKindOfClass:UITableView.class])
        return -1;
    UITableViewCell* cell = [tv.dataSource tableView:tv cellForRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:0]];
    UIView* dv = [cell.contentView viewWithTag:500 + col];
    if (!dv || dv.hidden || dv.bounds.size.width < 1)
        return -1;
    /* the view's own drawRect, into a bitmap of its size (an offscreen layer renders nothing yet) */
    int bw = (int)dv.bounds.size.width, bh = (int)dv.bounds.size.height;
    if (x < 0 || y < 0 || x >= bw || y >= bh)
        return -1;
    unsigned char* buf = calloc((size_t)bw * bh * 4, 1);
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef c = CGBitmapContextCreate(buf, bw, bh, 8, bw * 4, cs, kCGImageAlphaPremultipliedLast);
    CGContextTranslateCTM(c, 0, bh); /* UIKit's top-left origin */
    CGContextScaleCTM(c, 1, -1);
    UIGraphicsPushContext(c);
    [dv drawRect:dv.bounds];
    UIGraphicsPopContext();
    unsigned char* p = buf + ((size_t)y * bw + x) * 4;
    unsigned char px[3] = { p[0], p[1], p[2] };
    CGContextRelease(c);
    CGColorSpaceRelease(cs);
    free(buf);
    return (px[0] << 16) | (px[1] << 8) | px[2];
    }

/* ── signing in through the system browser (UXAuthSession) ─────────────────────────────────────────
 * ASWebAuthenticationSession, looked up at run time (the framework is loaded on first use, so no app
 * has to link it): the provider's page in the user's browser, the redirect to the callback scheme
 * handed back.  One at a time, as the system allows. */
#include <dlfcn.h>
#import <objc/message.h>
#import <AuthenticationServices/AuthenticationServices.h> /* declarations only: the class is looked up by name */
typedef void (*ux_auth_done_fn)(void* sess, const char* url, int status);
static ux_auth_done_fn g_auth_done;
static id g_auth;                 /* the running ASWebAuthenticationSession */
static void* g_auth_sess;         /* its UXAuthSession */
static void (^g_auth_handler)(NSURL*, NSError*);
static int g_auth_test;           /* tests: make the session, do not show it */
static NSString* g_auth_url;      /* what it was started with, for the tests */
static NSString* g_auth_scheme;
void ux_ios_set_auth_hook(void* fn) { g_auth_done = (ux_auth_done_fn)fn; }
void ux_ios_set_auth_test(int on) { g_auth_test = on; }
@interface UXAuthAnchor : NSObject
@end
@implementation UXAuthAnchor
- (UIWindow*)presentationAnchorForWebAuthenticationSession:(id)session
    {
    return gWindow;
    }
@end
static UXAuthAnchor* g_auth_anchor;
int ux_ios_auth_start(int handle, const char* url, const char* scheme, int ephemeral, void* sess)
    {
    if (g_auth)
        return 0; /* one at a time */
    dlopen("/System/Library/Frameworks/AuthenticationServices.framework/AuthenticationServices", RTLD_LAZY);
    Class cls = NSClassFromString(@"ASWebAuthenticationSession");
    NSURL* u = [NSURL URLWithString:[NSString stringWithUTF8String:url ?: ""]];
    if (!cls || !u)
        return 0;
    g_auth_sess = sess;
    g_auth_handler = ^(NSURL* cb, NSError* err) {
        void* s = g_auth_sess;
        g_auth = nil;
        g_auth_sess = NULL;
        /* ASWebAuthenticationSessionErrorCodeCanceledLogin is 1 */
        int st = cb ? 1 : (err && err.code == 1 ? 2 : 4);
        if (g_auth_done && s)
            g_auth_done(s, cb ? cb.absoluteString.UTF8String : NULL, st);
    };
    void (^h)(NSURL*, NSError*) = g_auth_handler;
    id a = [[cls alloc] initWithURL:u callbackURLScheme:[NSString stringWithUTF8String:scheme ?: ""] completionHandler:^(NSURL* cb, NSError* err) {
        dispatch_async(dispatch_get_main_queue(), ^{ h(cb, err); });
    }];
    if (!a)
        return 0;
    if (!g_auth_anchor)
        g_auth_anchor = [UXAuthAnchor new];
    (void)handle;
    [a setValue:g_auth_anchor forKey:@"presentationContextProvider"];
    [a setValue:@(ephemeral != 0) forKey:@"prefersEphemeralWebBrowserSession"];
    g_auth = a;
    g_auth_url = [NSString stringWithUTF8String:url ?: ""];
    g_auth_scheme = [NSString stringWithUTF8String:scheme ?: ""];
    if (g_auth_test)
        return 1;
    if (![[a valueForKey:@"canStart"] boolValue] || !((BOOL (*)(id, SEL))objc_msgSend)(a, @selector(start)))
        {
        g_auth = nil;
        g_auth_sess = NULL;
        return 0;
        }
    return 1;
    }
void ux_ios_auth_cancel(void* sess)
    {
    if (g_auth && g_auth_sess == sess)
        {
        ((void (*)(id, SEL))objc_msgSend)(g_auth, @selector(cancel));
        if (g_auth_handler)
            g_auth_handler(nil, [NSError errorWithDomain:@"UXAuth" code:1 userInfo:nil]);
        }
    }
/* Tests: the running session's request as "url|scheme|ephemeral" ("" for none); and ending it as the
 * browser would, coming back to url (NULL: the user cancelled). */
int ux_ios_test_auth(char* out, int cap)
    {
    if (cap > 0)
        out[0] = 0;
    if (!g_auth)
        return 0;
    snprintf(out, (size_t)cap, "%s|%s|%d", g_auth_url.UTF8String, g_auth_scheme.UTF8String,
             [[g_auth valueForKey:@"prefersEphemeralWebBrowserSession"] boolValue] ? 1 : 0);
    return 1;
    }
void ux_ios_test_auth_return(const char* url)
    {
    if (!g_auth_handler || !g_auth)
        return;
    g_auth_handler(url ? [NSURL URLWithString:[NSString stringWithUTF8String:url ?: ""]] : nil, url ? nil : [NSError errorWithDomain:@"UXAuth" code:1 userInfo:nil]);
    }

/* ── notifications and the icon badge (UXNotifier) ───────────────────────────────────────────────────
 * UNUserNotificationCenter, looked up by name with the framework loaded on first use (no app links it). */
#import <UserNotifications/UserNotifications.h> /* declarations only */
static NSString* ios_nsu(const char* s) { return [NSString stringWithUTF8String:s ? s : ""]; }
typedef void (*ux_notify_answer_fn)(int state);
typedef void (*ux_notify_opened_fn)(const char* ident);
static ux_notify_answer_fn g_notify_answer;
static ux_notify_opened_fn g_notify_opened;
typedef void (*ux_notify_action_fn)(const char* ident, const char* action, const char* text);
static ux_notify_action_fn g_notify_action;
void ux_ios_set_notify_action_hook(void* fn) { g_notify_action = (ux_notify_action_fn)fn; }
/* A response, from the delegate or a test: the default action is a plain open, a dismissal is nothing,
 * anything else is one of the app's buttons (with the text typed, for a text action). */
static void ux_ios_notify_respond(NSString* ident, NSString* action, NSString* text)
    {
    if (!ident)
        return;
    if (!action || [action isEqualToString:@"com.apple.UNNotificationDefaultActionIdentifier"])
        {
        if (g_notify_opened)
            g_notify_opened(ident.UTF8String);
        }
    else if (![action isEqualToString:@"com.apple.UNNotificationDismissActionIdentifier"] && g_notify_action)
        g_notify_action(ident.UTF8String, action.UTF8String, text ? text.UTF8String : "");
    }
void ux_ios_set_notify_hooks(void* answer, void* opened)
    {
    g_notify_answer = (ux_notify_answer_fn)answer;
    g_notify_opened = (ux_notify_opened_fn)opened;
    }
@interface UXNotifyDelegate : NSObject <UNUserNotificationCenterDelegate>
@end
@implementation UXNotifyDelegate
/* shown while the app is in front too: the user still sees new mail arrive */
- (void)userNotificationCenter:(UNUserNotificationCenter*)c willPresentNotification:(UNNotification*)n
         withCompletionHandler:(void (^)(UNNotificationPresentationOptions))done
    {
    done(UNNotificationPresentationOptionBanner | UNNotificationPresentationOptionList | UNNotificationPresentationOptionSound | UNNotificationPresentationOptionBadge);
    }
- (void)userNotificationCenter:(UNUserNotificationCenter*)c didReceiveNotificationResponse:(UNNotificationResponse*)r
         withCompletionHandler:(void (^)(void))done
    {
    NSString* text = [r respondsToSelector:@selector(userText)] ? [(id)r userText] : nil;
    ux_ios_notify_respond(r.notification.request.identifier, r.actionIdentifier, text);
    done();
    }
@end
static UXNotifyDelegate* g_notify_delegate;
static id ios_notify_center(void)
    {
    if (![[NSBundle mainBundle] bundleIdentifier])
        return nil;
    dlopen("/System/Library/Frameworks/UserNotifications.framework/UserNotifications", RTLD_LAZY);
    Class cls = NSClassFromString(@"UNUserNotificationCenter");
    id c = cls ? [cls currentNotificationCenter] : nil;
    if (c && !g_notify_delegate)
        {
        g_notify_delegate = [UXNotifyDelegate new];
        [c setDelegate:g_notify_delegate];
        }
    return c;
    }
/* 0 not asked, 1 granted, 2 denied, 3 unavailable */
/* At boot: an app bundle's notification delegate in place before launch ends, so an app started by a
 * tap on its notification hears which. */
void ux_ios_notify_boot(void)
    {
    (void)ios_notify_center();
    }
int ux_ios_notify_permission(void)
    {
    id c = ios_notify_center();
    if (!c)
        return 3;
    __block int st = 0;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    [c getNotificationSettingsWithCompletionHandler:^(UNNotificationSettings* s) {
        st = s.authorizationStatus == UNAuthorizationStatusNotDetermined ? 0
           : (s.authorizationStatus == UNAuthorizationStatusDenied ? 2 : 1);
        dispatch_semaphore_signal(sem);
    }];
    if (dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC)) != 0)
        return 0;
    return st;
    }
int ux_ios_notify_request(void)
    {
    id c = ios_notify_center();
    if (!c)
        return 0;
    [c requestAuthorizationWithOptions:(UNAuthorizationOptionAlert | UNAuthorizationOptionBadge | UNAuthorizationOptionSound)
                     completionHandler:^(BOOL granted, NSError* err) {
                         dispatch_async(dispatch_get_main_queue(), ^{
                             if (g_notify_answer)
                                 g_notify_answer(granted ? 1 : 2);
                         });
                     }];
    return 1;
    }
int ux_ios_notify_post(const char* ident, const char* title, const char* body)
    {
    id c = ios_notify_center();
    if (!c || ux_ios_notify_permission() != 1)
        return 0;
    UNMutableNotificationContent* n = [NSClassFromString(@"UNMutableNotificationContent") new];
    n.title = [NSString stringWithUTF8String:title ? title : ""];
    n.body = [NSString stringWithUTF8String:body ? body : ""];
    n.sound = [NSClassFromString(@"UNNotificationSound") defaultSound];
    UNNotificationRequest* r = [NSClassFromString(@"UNNotificationRequest") requestWithIdentifier:[NSString stringWithUTF8String:ident] content:n trigger:nil];
    [c addNotificationRequest:r withCompletionHandler:nil];
    return 1;
    }
/* Buttons (UXNotifier.registerCategory): each category built as the system's, kept by id, and the whole
 * set handed to the centre (setNotificationCategories replaces it).  The spec: actions split by 0x1E,
 * fields by 0x1F (id, title, options, button, placeholder); options 1 destructive, 2 foreground, 4 text. */
static NSMutableDictionary* g_notify_cats;
int ux_ios_notify_supports_actions(void)
    {
    return ios_notify_center() != nil;
    }
int ux_ios_notify_category(const char* ident, const char* spec)
    {
    dlopen("/System/Library/Frameworks/UserNotifications.framework/UserNotifications", RTLD_LAZY);
    Class actCls = NSClassFromString(@"UNNotificationAction"), textCls = NSClassFromString(@"UNTextInputNotificationAction"),
          catCls = NSClassFromString(@"UNNotificationCategory");
    if (!actCls || !textCls || !catCls || !ident)
        return 0;
    NSMutableArray* acts = [NSMutableArray array];
    NSString* all = spec ? [NSString stringWithUTF8String:spec] : @"";
    for (NSString* one in [all componentsSeparatedByString:@"\x1e"])
        {
        NSArray* f = [one componentsSeparatedByString:@"\x1f"];
        if (f.count < 5 || [f[0] length] == 0)
            continue;
        int opt = [f[2] intValue];
        UNNotificationActionOptions o = 0;
        if (opt & 1)
            o |= UNNotificationActionOptionDestructive;
        if (opt & 2)
            o |= UNNotificationActionOptionForeground;
        id a = (opt & 4) ? [textCls actionWithIdentifier:f[0] title:f[1] options:o textInputButtonTitle:f[3] textInputPlaceholder:f[4]]
                         : [actCls actionWithIdentifier:f[0] title:f[1] options:o];
        if (a)
            [acts addObject:a];
        }
    id cat = [catCls categoryWithIdentifier:[NSString stringWithUTF8String:ident] actions:acts intentIdentifiers:@[] options:0];
    if (!cat)
        return 0;
    if (!g_notify_cats)
        g_notify_cats = [NSMutableDictionary dictionary];
    g_notify_cats[[NSString stringWithUTF8String:ident]] = cat;
    id c = ios_notify_center();
    if (!c)
        return 0;
    [c setNotificationCategories:[NSSet setWithArray:g_notify_cats.allValues]];
    return 1;
    }
int ux_ios_notify_post_category(const char* ident, const char* title, const char* body, const char* category)
    {
    id c = ios_notify_center();
    if (!c || ux_ios_notify_permission() != 1)
        return 0;
    UNMutableNotificationContent* n = [NSClassFromString(@"UNMutableNotificationContent") new];
    n.title = ios_nsu(title ? title : "");
    n.body = ios_nsu(body ? body : "");
    n.sound = [NSClassFromString(@"UNNotificationSound") defaultSound];
    if (category && category[0])
        n.categoryIdentifier = [NSString stringWithUTF8String:category];
    UNNotificationRequest* r = [NSClassFromString(@"UNNotificationRequest") requestWithIdentifier:ios_nsu(ident) content:n trigger:nil];
    [c addNotificationRequest:r withCompletionHandler:nil];
    return 1;
    }
/* Tests: a registered category as the system object has it ("id|title|options|button|placeholder"
 * per action, split by ';'; -1 when none); a response to a notification, as the delegate hears it. */
int ux_ios_test_notify_category(const char* ident, char* out, int cap)
    {
    if (cap > 0)
        out[0] = 0;
    id cat = g_notify_cats ? g_notify_cats[[NSString stringWithUTF8String:ident]] : nil;
    if (!cat)
        return -1;
    NSMutableArray* parts = [NSMutableArray array];
    Class textCls = NSClassFromString(@"UNTextInputNotificationAction");
    for (id a in [cat actions])
        {
        BOOL isText = textCls && [a isKindOfClass:textCls];
        NSUInteger o = [(UNNotificationAction*)a options];
        int opt = ((o & UNNotificationActionOptionDestructive) ? 1 : 0) | ((o & UNNotificationActionOptionForeground) ? 2 : 0) | (isText ? 4 : 0);
        [parts addObject:[NSString stringWithFormat:@"%@|%@|%d|%@|%@", [a identifier], [a title], opt,
                                                    isText ? [a textInputButtonTitle] : @"", isText ? [a textInputPlaceholder] : @""]];
        }
    snprintf(out, (size_t)cap, "%s", [[parts componentsJoinedByString:@";"] UTF8String]);
    return (int)parts.count;
    }
/* Tests: whether the notification centre itself has a category with this id, and its action count
 * (-1: no centre; 0: not there). */
int ux_ios_test_notify_center_category(const char* ident)
    {
    id c = ios_notify_center();
    if (!c)
        return -1;
    __block int n = 0;
    NSString* key = [NSString stringWithUTF8String:ident];
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    [c getNotificationCategoriesWithCompletionHandler:^(NSSet* cats) {
        for (id cat in cats)
            if ([[cat identifier] isEqualToString:key])
                n = (int)[[cat actions] count];
        dispatch_semaphore_signal(sem);
    }];
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC));
    return n;
    }
void ux_ios_test_notify_respond(const char* ident, const char* action, const char* text)
    {
    ux_ios_notify_respond(ident ? [NSString stringWithUTF8String:ident] : nil, action ? [NSString stringWithUTF8String:action] : nil,
                       text ? [NSString stringWithUTF8String:text] : nil);
    }
void ux_ios_notify_remove(const char* ident)
    {
    id c = ios_notify_center();
    if (!c)
        return;
    [c removeDeliveredNotificationsWithIdentifiers:@[ [NSString stringWithUTF8String:ident] ]];
    [c removePendingNotificationRequestsWithIdentifiers:@[ [NSString stringWithUTF8String:ident] ]];
    }
/* UXWorkspace.openFile: iOS has no default app, so the "Open in" menu offers the apps that take the
 * file; 0 when none does.  The controller is kept until the next call (it must outlive the menu). */
static UIDocumentInteractionController* gOpenDoc;
int gOpenDocShown; /* tests: the menu was presented */
int ux_ios_open_file(const char* path, const char* mime)
    {
    (void)mime;
    if (!path || !gWindow) return 0;
    NSURL* url = [NSURL fileURLWithPath:[NSString stringWithUTF8String:path]];
    if (!url) return 0;
    if (gOpenDoc) [gOpenDoc dismissMenuAnimated:NO];
    gOpenDoc = [UIDocumentInteractionController interactionControllerWithURL:url];
    UIViewController* top = gWindow.rootViewController;
    while (top.presentedViewController && !top.presentedViewController.isBeingDismissed)
        top = top.presentedViewController;
    UIView* v = top.view ?: gWindow;
    CGRect r = CGRectMake(CGRectGetMidX(v.bounds), CGRectGetMidY(v.bounds), 1, 1);
    BOOL ok = [gOpenDoc presentOpenInMenuFromRect:r inView:v animated:YES];
    if (ok) gOpenDocShown++;
    return ok ? 1 : 0;
    }
int ux_ios_test_open_doc_shown(void) { return gOpenDocShown; }
/* UXWorkspace.openURL: an http/https address in UIApplication's browser (0 when no app opens it). */
int ux_ios_open_url(const char* url)
    {
    if (!url || !url[0] || !gWindow) return 0;
    NSURL* u = [NSURL URLWithString:[NSString stringWithUTF8String:url]];
    if (!u || !u.scheme) return 0;
    UIApplication* app = [UIApplication sharedApplication];
    if (![app canOpenURL:u]) return 0;
    [app openURL:u options:@{} completionHandler:nil];
    return 1;
    }
/* The home-screen icon's badge: the number, or none for 0. */
int ux_ios_notify_badge(int n)
    {
    id c = ios_notify_center();
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wunguarded-availability-new" /* guarded by respondsToSelector */
    if (c && [c respondsToSelector:@selector(setBadgeCount:withCompletionHandler:)])
        [c setBadgeCount:n withCompletionHandler:nil];
#pragma clang diagnostic pop
    else
        UIApplication.sharedApplication.applicationIconBadgeNumber = n;
    return 1;
    }
/* Tests: the user opening a notification, as its delegate hears it. */
/* Tests: whether a notification with this ident is in the notification centre (delivered and not
 * dismissed): 1 yes, 0 no, -1 no centre. */
int ux_ios_test_notify_delivered(const char* ident)
    {
    id c = ios_notify_center();
    if (!c)
        return -1;
    __block int found = 0;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    NSString* key = [NSString stringWithUTF8String:ident];
    [c getDeliveredNotificationsWithCompletionHandler:^(NSArray<UNNotification*>* ns) {
        for (UNNotification* n in ns)
            if ([n.request.identifier isEqualToString:key])
                found = 1;
        dispatch_semaphore_signal(sem);
    }];
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC));
    return found;
    }
void ux_ios_test_notify_open(const char* ident)
    {
    if (g_notify_opened)
        g_notify_opened(ident);
    }

/* ── background refresh (UXBackgroundRefresh): BGTaskScheduler ─────────────────────────────────────────
 * Looked up by name with the framework loaded on first use.  The identifier must be in the app's
 * Info.plist (BGTaskSchedulerPermittedIdentifiers) and registered while the app launches; each run asks
 * for the next. */
#import <BackgroundTasks/BackgroundTasks.h> /* declarations only */
typedef void (*ux_bg_run_fn)(void* peer);
static ux_bg_run_fn gBgRun;
static NSMutableDictionary* gBgTask;   /* peer -> the running BGTask */
static NSMutableDictionary* gBgEvery;  /* identifier -> seconds */
static NSMutableSet* gBgRegistered;
static int gBgLastError; /* the last submit's error: 0 none, else BGTaskSchedulerErrorCode + 1 */
void ux_ios_set_bg_hook(void* fn) { gBgRun = (ux_bg_run_fn)fn; }
static id iosBgScheduler(void)
    {
    dlopen("/System/Library/Frameworks/BackgroundTasks.framework/BackgroundTasks", RTLD_LAZY);
    Class c = NSClassFromString(@"BGTaskScheduler");
    return c ? [c sharedScheduler] : nil;
    }
static BOOL iosBgSubmit(NSString* ident)
    {
    id s = iosBgScheduler();
    Class rc = NSClassFromString(@"BGAppRefreshTaskRequest");
    if (!s || !rc)
        return NO;
    BGAppRefreshTaskRequest* r = [[rc alloc] initWithIdentifier:ident];
    r.earliestBeginDate = [NSDate dateWithTimeIntervalSinceNow:[gBgEvery[ident] doubleValue]];
    NSError* err = nil;
    BOOL ok = [s submitTaskRequest:r error:&err];
    gBgLastError = ok ? 0 : (int)err.code + 1; /* 0 none; else BGTaskSchedulerErrorCode + 1 */
    return ok;
    }
int ux_ios_bg_start(const char* ident, int secs, void* peer)
    {
    id s = iosBgScheduler();
    if (!s)
        return 0;
    if (!gBgTask)
        {
        gBgTask = [NSMutableDictionary dictionary];
        gBgEvery = [NSMutableDictionary dictionary];
        gBgRegistered = [NSMutableSet set];
        }
    NSString* key = [NSString stringWithUTF8String:ident];
    gBgEvery[key] = @(secs > 0 ? secs : 900);
    if (![gBgRegistered containsObject:key])
        {
        NSNumber* pk = @((uintptr_t)peer);
        BOOL ok = [s registerForTaskWithIdentifier:key usingQueue:nil launchHandler:^(BGTask* t) {
            iosBgSubmit(key); /* the next one */
            dispatch_async(dispatch_get_main_queue(), ^{
                gBgTask[pk] = t;
                __weak BGTask* wt = t; /* the task holds the handler: no cycle back to it */
                t.expirationHandler = ^{ [wt setTaskCompletedWithSuccess:NO]; };
                if (gBgRun)
                    gBgRun(peer);
            });
        }];
        if (!ok)
            return 0;
        [gBgRegistered addObject:key];
        }
    return iosBgSubmit(key) ? 1 : 0;
    }
void ux_ios_bg_done(void* peer, int ok)
    {
    NSNumber* pk = @((uintptr_t)peer);
    BGTask* t = gBgTask[pk];
    [gBgTask removeObjectForKey:pk];
    [t setTaskCompletedWithSuccess:ok != 0];
    }
void ux_ios_bg_stop(const char* ident)
    {
    [iosBgScheduler() cancelTaskRequestWithIdentifier:[NSString stringWithUTF8String:ident]];
    }
/* Tests: the last submit's error (0 none, 2 unavailable -- as in the simulator, 3 too many, 4 not
 * permitted by the Info.plist). */
int ux_ios_test_bg_error(void) { return gBgLastError; }
/* Tests: whether a refresh request is pending for the identifier. */
int ux_ios_test_bg_pending(const char* ident)
    {
    id s = iosBgScheduler();
    if (!s)
        return -1;
    __block int found = 0;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    NSString* key = [NSString stringWithUTF8String:ident];
    [s getPendingTaskRequestsWithCompletionHandler:^(NSArray<BGTaskRequest*>* rs) {
        for (BGTaskRequest* r in rs)
            if ([r.identifier isEqualToString:key])
                found = 1;
        dispatch_semaphore_signal(sem);
    }];
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC));
    return found;
    }

/* ---- the camera (UXCamera): AVFoundation, in ux_av_camera.h --------------------------------- */
#include "ux_av_camera.h"
void ux_ios_set_camera_hook(void* fn)
    {
    g_av_cam_event = (ux_av_camera_event_fn)fn;
    }
int ux_ios_camera_open(int facing)
    {
    return ux_av_camera_open(facing);
    }
int ux_ios_camera_frame(unsigned char* buf, int cap, int* w, int* h)
    {
    return ux_av_camera_frame(buf, cap, w, h);
    }
void ux_ios_camera_close(void)
    {
    ux_av_camera_close();
    }
/* A test: whether the camera is open. */
int ux_ios_test_camera_open(void)
    {
    return g_av_cam_session != nil;
    }

// ── reusing a window's slot ─────────────────────────────────────────────────────
// Everything kept per window handle, cleared when the window closes and again when its slot is handed
// to a new window, so a reused handle starts as a fresh one.  (Defined last: some of these tables are
// declared further down the file than the window calls.)
static void uxIosResetSlot(int handle)
    {
    if (handle <= 0 || handle >= UXIOS_MAXW)
        return;
    gContentUd[handle] = NULL;
    gSheetStyle[handle] = 0;
    gOver[handle] = nil;
    gSheetVC[handle] = nil;
    gAccEls[handle] = nil;
    for (int n = 0; n < UXIOS_MAXN; n++)
        {
        gCtl[handle][n] = nil;
        gScroll[handle][n] = (UXIosScrollRec){0};
        gInDoc[handle][n] = 0;
        gAccHid[handle][n] = 0;
        gTv[handle][n] = nil;
        gTvLen[handle][n] = 0;
        gTvLook[handle][n] = (ios_tv_look){0};
        gSens[handle][n] = 0;
        int k = handle * UXIOS_MAXN + n;
        gFieldBuf[k] = NULL; // the toolkit's buffer, not ours: forgotten, never freed
        gFieldCap[k] = 0;
        gFieldReadOnly[k] = 0;
        gPopupItems[k] = nil;
        }
    if (gTbSearchBars)
        {
        NSString* prefix = [NSString stringWithFormat:@"%d/", handle];
        for (NSString* key in gTbSearchBars.allKeys)
            if ([key hasPrefix:prefix])
                [gTbSearchBars removeObjectForKey:key];
        }
    }

/* For tests: how UIKit draws a window's control: "en=E tam=T tint=R,G,B key=K scene=S presented=P
 * over=O" -- enabled, the control's effective tint adjustment (0 automatic, 1 normal, 2 dimmed), its
 * tint colour as 0..255, the UIWindow key, a scene, a controller presented over the root, and how
 * many sibling windows' views lie above this window's. */
int ux_ios_test_control_tint(int handle, int node, char* out, int cap)
    {
    if (cap > 0)
        out[0] = 0;
    if (handle <= 0 || handle >= UXIOS_MAXW || node < 0 || node >= UXIOS_MAXN || !gCtl[handle][node])
        return 0;
    UIView* c = gCtl[handle][node];
    CGFloat r = 0, g = 0, b = 0, a = 0;
    [c.tintColor getRed:&r green:&g blue:&b alpha:&a];
    UIView* v = gWin[handle];
    NSUInteger at = [v.superview.subviews indexOfObject:v];
    int over = v.superview ? (int)(v.superview.subviews.count - 1 - at) : -1;
    snprintf(out, (size_t)cap, "en=%d tam=%d tint=%d,%d,%d key=%d scene=%d presented=%d over=%d win=%d",
             [c isKindOfClass:UIControl.class] ? (int)((UIControl*)c).enabled : -1, (int)c.tintAdjustmentMode,
             (int)(r * 255 + 0.5), (int)(g * 255 + 0.5), (int)(b * 255 + 0.5), (int)gWindow.isKeyWindow,
             gWindow.windowScene != nil, gWindow.rootViewController.presentedViewController != nil, over,
             c.window == gWindow);
    return 1;
    }

/* A node's view was taken out of its window for good (UXViewTree.unbind, through the driver's
 * structNodeGone): its native control goes, and every table here that names the node forgets it, so
 * nothing reaches the toolkit's view through its old address -- a table's host and a scroll view's
 * record hold it raw.  The control itself is let go on the next turn of the run loop, not now: this may
 * run inside the control's own action or delegate call. */
void ux_ios_node_gone(int handle, int n)
    {
    if (handle <= 0 || handle >= UXIOS_MAXW || n < 0 || n >= UXIOS_MAXN)
        return;
    UIView* c = gCtl[handle][n];
    if (c)
        {
        if ([c isKindOfClass:[UITableView class]])
            {
            UITableView* tv = (UITableView*)c;
            id host = tv.delegate;
            tv.dataSource = nil;
            tv.delegate = nil;
            if ([host isKindOfClass:[UXTableHost class]])
                {
                ((UXTableHost*)host).peer = NULL;
                [gTblHosts removeObject:host]; /* kept there for the table's life (its dataSource is weak) */
                }
            }
        [c endEditing:YES];
        [c removeFromSuperview];
        UIView* keep = c;
        UITextView* tvk = gTv[handle][n];
        dispatch_async(dispatch_get_main_queue(), ^{
            (void)keep;
            (void)tvk;
        });
        }
    gCtl[handle][n] = nil;
    gScroll[handle][n] = (UXIosScrollRec){0};
    gInDoc[handle][n] = 0;
    gAccHid[handle][n] = 0;
    gClipped[handle][n] = 0;
    gClipAway[handle][n] = 0;
    gTv[handle][n] = nil;
    gTvLen[handle][n] = 0;
    gTvLook[handle][n] = (ios_tv_look){0};
    gSens[handle][n] = 0;
    gKbdKind[handle][n] = 0;
    int k = handle * UXIOS_MAXN + n;
    gFieldBuf[k] = NULL; // the toolkit's buffer, not ours: forgotten, never freed
    gFieldCap[k] = 0;
    gFieldReadOnly[k] = 0;
    gPopupItems[k] = nil;
    }
