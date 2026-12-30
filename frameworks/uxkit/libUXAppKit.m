// libUXAppKit.m — the ObjC/AppKit shim behind UXAppKitDriver.  Compiled with ARC (-fobjc-arc).
//
// It owns every NSRect / ObjC boundary so xtc drives AppKit with primitive signatures only.  The
// UXDrawView subclass is FLIPPED (top-left origin, y down) so the toolkit's coordinates map straight
// through, and its drawRect: is a C trampoline that calls back into the neutral window-draw callback.
//
// Two run modes:
//   * HEADLESS (tests, g_interactive=0): no window shown; paint into an offscreen bitmap via
//     cacheDisplayInRect (with pixel readback); events are synthesized and pulled with a hand pump.
//   * INTERACTIVE (the demo, g_interactive=1): windows are shown and [NSApp run] OWNS the loop.  The
//     content view forwards mouseDown:/keyDown: to the toolkit via a dispatch callback (g_dispatch).
//
// Memory: ARC.  This shim previously did manual MRC and hit a cascade of over-release / premature-
// drain crashes under [NSApp run] (window ordering, _openWindows, the alert window) — ARC gets the
// retain/release/autorelease right so those don't happen.  Objects that CROSS to xtc as `void*`
// (the menu tree) use __bridge / __bridge_retained to hand ARC ownership across the boundary.
#import <Cocoa/Cocoa.h>
#import <CoreGraphics/CoreGraphics.h> // CGDisplayHideCursor/ShowCursor (the cover hides the pointer)
#import <QuartzCore/QuartzCore.h> // CADisplayLink, for the turn
#include <mach/mach.h>
#include <sys/time.h>
#include <sys/socket.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <sys/stat.h>
#include <unistd.h>
#include <fcntl.h>
#include <errno.h>
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include <dlfcn.h>
#include <OpenGL/gl.h>
#include <OpenGL/OpenGL.h>      // CGL: CGLTexImageIOSurface2D, for the offscreen GL surface
#include <IOSurface/IOSurface.h> // the texture the GL renders into, drawn by the toolkit
#include "ux_posix_fs.h" // listDir / delete / rename / copy for the drawn file panel
#import <objc/runtime.h>

#define UX_MAXW 64
/* The toolkit's bytes as an NSString: UTF-8, or Latin-1 when they are not UTF-8 (a GEM resource's
 * strings are Latin-1), or "" for none.  AppKit raises on a nil string, so no conversion may
 * return one. */
static NSString* ak_ns(const char* s)
    {
    if (!s)
        return @"";
    NSString* u = [NSString stringWithUTF8String:s];
    if (u)
        return u;
    u = [NSString stringWithCString:s encoding:NSISOLatin1StringEncoding];
    return u ? u : @"";
    }
/* The nodes of one window's tree a native control can be made for.  A designer's window (Rocks:
 * outline, canvas, inspector, library) runs to several hundred. */
#define UX_MAXN 4096
/* A (window, node) pair that names a place in the tables: every entry point that takes one checks it first, so
 * a view past a window's places (a long received page makes tens of thousands) reaches no other window's. */
/* A control's tag (a table view's identifier): its window's handle above bit 16 and its node below.  handle * 1000
 * + node read node 1,000 and on as another window's. */
#define AK_TAG(h, n) (((h) << 16) | (n))
#define AK_TAG_H(t) ((t) >> 16)
#define AK_TAG_N(t) ((t) & 0xFFFF)
#define UX_NODE_OK(h, n) ((h) >= 0 && (h) < UX_MAXW && (n) >= 0 && (n) < UX_MAXN)

typedef void (*ux_content_fn)(int handle, int wx, int wy, int ww, int wh, void* ud);
typedef void (*ux_dispatch_fn)(int kind, int x, int y, int key);

static NSWindow* g_win[UX_MAXW];        // ARC-strong: assignment retains, = nil releases
static NSView* g_view[UX_MAXW];         // the drawing/content view (NSScrollView's document view)
static NSView* g_ctl[UX_MAXW][UX_MAXN]; // ARC-strong; [handle][node] -> native control (or nil)
static NSScrollView* g_scroll[UX_MAXW]; // interactive: wraps g_view for native scrolling
static int g_winReqX[UX_MAXW];          // requested top-left (neutral top-left-origin coords)
static int g_winReqY[UX_MAXW];
static ux_content_fn g_contentFn[UX_MAXW];
static void* g_contentUd[UX_MAXW]; // an xtc object (not ObjC) — no bridging
static int g_native = 0;
static Class g_drawViewClass = 0;
static NSBitmapImageRep* g_lastRep = 0;
/* The rep the LAST GL grab wrote, so a harness can ask what the picture holds instead
 * of trusting that the call returned.  A dump that is one flat colour is a blank dump,
 * which is the failure a spike of this kind produces. */
static NSBitmapImageRep* g_lastGrab = 0;
static int g_interactive = 0;
static int g_quit = 0;
static id g_winDelegate = 0;
static id g_menuTarget = 0;
static ux_dispatch_fn g_dispatch = 0;
/* A file dropped on a window: its path, the window, and the point in the window's content. */
typedef void (*ux_file_drop_fn)(const char* path, int win, int x, int y);
static ux_file_drop_fn g_fileDrop = 0;
/* A row dragged out of one of the app's tables, dropped on a window: its text, the window, the point. */
static ux_file_drop_fn g_itemDrop = 0;
/* The pasteboard type a table row travels as: private to the app. */
#define AK_ROW_TYPE @"org.xc.uxkit.row"
void ux_ak_set_item_drop(void* fn)
    {
    g_itemDrop = (ux_file_drop_fn)fn;
    }

void ux_ak_stop(void); // fwd

// ---- the content view: paint seam + (interactive) a real responder --------------------------
static void ak_drawRect(__unsafe_unretained id self, SEL _cmd, NSRect dirty)
    {
    for (int h = 1; h < UX_MAXW; h++)
        {
        if (g_view[h] == (NSView*)self)
            {
            if (g_contentFn[h])
                {
                NSRect b = [(NSView*)self bounds];
                g_contentFn[h](h, 0, 0, (int)b.size.width, (int)b.size.height, g_contentUd[h]);
                }
            return;
            }
        }
    }
static BOOL ak_isFlipped(__unsafe_unretained id self, SEL _cmd)
    {
    return YES;
    }
/* The drawn content is not in the window's key-view loop: Tab moves between the native controls (the
 * drawn view, the whole window's size, would come first and keep it).  A click still makes it the first
 * responder, for the drawn controls' keys. */
static BOOL ak_notKeyView(__unsafe_unretained id self, SEL _cmd)
    {
    return NO;
    }
static BOOL ak_acceptsFirstResponder(__unsafe_unretained id self, SEL _cmd)
    {
    return YES;
    }
/* An event's point for the toolkit: the content view's coordinates, as it shows on screen.  Over a
 * native scroll view's document, the toolkit adds the scroll offset in its own hit test
 * (UXWindow.hitScrolled), so a real click and a synthetic one agree. */
static NSPoint ak_tree_point(NSView* content, NSEvent* ev, int handle)
    {
    (void)handle;
    return [content convertPoint:[ev locationInWindow] fromView:nil];
    }
/* The modifier keys of the event being handled, as the toolkit's UX_MOD_* (UXEvent.xc): shift $03, control $04,
 * option $08, command $10.  The driver stamps them on every event it hands the toolkit, the press
 * and each step of a drag alike. */
static int g_evMods; /* the modifiers of the event being handled (or of the latest drag step) */
static int g_akTestPress; /* a press injected by ux_ak_test_input is held while its mouseDown runs */
static int ak_mods_of(NSEvent* ev)
    {
    NSEventModifierFlags f = ev ? [ev modifierFlags] : [NSEvent modifierFlags];
    int m = 0;
    if (f & NSEventModifierFlagShift)
        m |= 0x03;
    if (f & NSEventModifierFlagControl)
        m |= 0x04;
    if (f & NSEventModifierFlagOption)
        m |= 0x08;
    if (f & NSEventModifierFlagCommand)
        m |= 0x10;
    return m;
    }
int ux_ak_modifiers(void)
    {
    return g_evMods;
    }
/* The wheel's horizontal delta, in the DOM's sense (pixels, positive scrolls right), for the event
 * being dispatched: the dispatch word has room for the vertical one only. */
static int g_evDX;
int ux_ak_wheel_dx(void)
    {
    return g_evDX;
    }
static int ak_wheel_dx(NSEvent* ev)
    {
    double dx = [ev scrollingDeltaX];
    return -([ev hasPreciseScrollingDeltas] ? (int)dx : (int)(dx * 100.0)); /* AppKit counts left as positive */
    }
/* A pinch's change in scale, in thousandths, clamped to the dispatch word's 16 bits. */
static int ak_magnify_milli(NSEvent* ev)
    {
    double m = [ev magnification] * 1000.0;
    return m > 32000 ? 32000 : m < -32000 ? -32000 : (int)m;
    }
/* A key as the toolkit has it on every backend: GEM's (scancode << 8) | ascii.  AppKit hands the
 * keys with no character as private-use function-key characters (NSUpArrowFunctionKey...), which
 * become GEM's scan codes here (UX_KEY_* in UXEvent.xc). */
static int g_menu_suspended = 0; /* a shortcut is being recorded: views keep key equivalents from the menu */
static int ak_key_code(NSEvent* ev)
    {
    NSString* ch = [ev charactersIgnoringModifiers];
    NSString* typed = [ev characters];
    int c = [ch length] > 0 ? (int)[ch characterAtIndex:0] : 0;
    if (g_menu_suspended)
        {
        /* a chord being recorded is its key, not what Option makes it type (Option-K types the
         * ring), and the function keys are GEM's scan codes as the toolkit's F-keys are */
        if (c >= NSF1FunctionKey && c <= NSF10FunctionKey)
            return (0x3B + c - NSF1FunctionKey) << 8;
        if (c == NSF11FunctionKey || c == NSF12FunctionKey)
            return (0x85 + c - NSF11FunctionKey) << 8;
        if (c >= 0x20 && c < 0x7F)
            return c;
        }
    switch (c)
        {
        case NSUpArrowFunctionKey: return 0x4800;
        case NSDownArrowFunctionKey: return 0x5000;
        case NSLeftArrowFunctionKey: return 0x4B00;
        case NSRightArrowFunctionKey: return 0x4D00;
        case NSHomeFunctionKey: return 0x4700;
        case NSEndFunctionKey: return 0x4F00;
        case NSPageUpFunctionKey: return 0x4900;
        case NSPageDownFunctionKey: return 0x5100;
        case NSF10FunctionKey: return 0x4400;      /* F10: Shift-F10 opens a context menu */
        case NSMenuFunctionKey: return 0x5D00;     /* the context-menu key, where a keyboard has one */
        case NSDeleteFunctionKey: return 0x537F;   /* forward delete */
        case 0x7F: return 0x0E08;                  /* the delete key above return: backspace */
        case 0x1B: return 0x011B;                  /* escape */
        case 0x03: return 0x0D;                    /* enter on the keypad */
        default: break;
        }
    /* a typed character: what the keys produce (option-e is a dead key, so characters may be
     * empty); with Control held, the letter itself, as Control-letter is matched by letter */
    int t = [typed length] > 0 ? (int)[typed characterAtIndex:0] : c;
    return t < 0xF700 ? t : 0;
    }
static void ak_mouseDown(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id ev)
    {
    if (!g_dispatch)
        return;
    g_evMods = ak_mods_of((NSEvent*)ev);
    int h = 0;
    for (int i = 1; i < UX_MAXW; i++)
        {
        if (g_view[i] == (NSView*)self)
            {
            h = i;
            break;
            }
        }
    NSPoint p = ak_tree_point((NSView*)self, (NSEvent*)ev, h);
    // A Control-click is the secondary button on macOS (the browser fires `contextmenu` for it), so
    // deliver it as UXEventRightMouseDown (16) -- a trackpad player has no other way to a menu.
    g_dispatch((([(NSEvent*)ev modifierFlags] & NSEventModifierFlagControl) != 0) ? 16 : 1,
               (int)p.x, (int)p.y, h); // route to the window that got the event, not always #1
    }
static void ak_keyDown(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id ev)
    {
    if (!g_dispatch)
        return;
    g_evMods = ak_mods_of((NSEvent*)ev);
    g_dispatch(4, 0, 0, ak_key_code((NSEvent*)ev));
    }
static void ak_keyUp(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id ev)
    {
    if (!g_dispatch)
        return;
    g_evMods = ak_mods_of((NSEvent*)ev);
    g_dispatch(17, 0, 0, ak_key_code((NSEvent*)ev)); // 17 = UXEventKeyUp
    }
/* The window a view belongs to, or 0 — the dispatch tags the event with it so the toolkit routes
 * to the window that got it rather than always to #1. */
static int ak_win_of(NSView* v)
    {
    for (int i = 1; i < UX_MAXW; i++)
        if (g_view[i] == v)
            return i;
    return 0;
    }
/* Pointer movement, the secondary button and the wheel go through the SAME dispatch as the press,
 * in the view's own (document) coordinates, so the toolkit hit-tests the point and routes it as it
 * would a click.  mouseMoved: only fires if the view has a tracking area with NSTrackingMouseMoved
 * (see ak_updateTrackingAreas).
 *
 * The dispatch word carries ONE extra value beside the point, and the wheel needs two — the window
 * it happened over, and how many notches.  So the wheel packs both into that word: the window in
 * the high bits, the (signed) notch count in the low byte.  The driver unpacks it; it is a private
 * encoding between this shim and xgAKDispatch, not part of the seam. */
#define AK_WHEEL_PACK(win, px) (((win) << 16) | ((px) & 0xFFFF))
static void ak_mouseMoved(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id ev)
    {
    if (!g_dispatch)
        return;
    g_evMods = ak_mods_of((NSEvent*)ev);
    NSPoint p = ak_tree_point((NSView*)self, (NSEvent*)ev, ak_win_of((NSView*)self));
    g_dispatch(15, (int)p.x, (int)p.y, ak_win_of((NSView*)self)); // 15 = UXEventMouseMoved
    }
static void ak_rightMouseDown(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id ev)
    {
    if (!g_dispatch)
        return;
    g_evMods = ak_mods_of((NSEvent*)ev);
    NSPoint p = ak_tree_point((NSView*)self, (NSEvent*)ev, ak_win_of((NSView*)self));
    g_dispatch(16, (int)p.x, (int)p.y, ak_win_of((NSView*)self)); // 16 = UXEventRightMouseDown
    }
/* The middle button (AppKit's buttonNumber 2, or any past it), as its own kind like the right one:
 * a 3-D view orbits on it.  Its drag is followed by ux_ak_drag_next, as any button's is. */
static void ak_otherMouseDown(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id ev)
    {
    if (!g_dispatch)
        return;
    g_evMods = ak_mods_of((NSEvent*)ev);
    NSPoint p = ak_tree_point((NSView*)self, (NSEvent*)ev, ak_win_of((NSView*)self));
    g_dispatch(18, (int)p.x, (int)p.y, ak_win_of((NSView*)self)); // 18 = UXEventOtherMouseDown
    }
static void ak_scrollWheel(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id ev)
    {
    if (!g_dispatch)
        return;
    g_evMods = ak_mods_of((NSEvent*)ev);
    NSPoint p = [(NSView*)self convertPoint:[(NSEvent*)ev locationInWindow] fromView:nil];
    /* PIXELS, the browser's contract.  A precise device (trackpad / Magic Mouse) reports pixels
     * already; a line-based wheel reports LINES, and one line steps 100px the way WebKit and Chrome
     * do, so a click zooms the map the ~17% the web client does rather than the ~1.6% a 10px notch
     * gave.  Passing the delta unrounded, as the browser does. */
    double dy = [(NSEvent*)ev scrollingDeltaY];
    int px = [(NSEvent*)ev hasPreciseScrollingDeltas] ? (int)dy : (int)(dy * 100.0);
    g_evDX = ak_wheel_dx((NSEvent*)ev);
    g_dispatch(11, (int)p.x, (int)p.y, AK_WHEEL_PACK(ak_win_of((NSView*)self), px)); // 11 = UXEventWheel
    }
static void ak_magnify(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id ev)
    {
    if (!g_dispatch)
        return;
    g_evMods = ak_mods_of((NSEvent*)ev);
    NSPoint p = [(NSView*)self convertPoint:[(NSEvent*)ev locationInWindow] fromView:nil];
    g_dispatch(19, (int)p.x, (int)p.y, AK_WHEEL_PACK(ak_win_of((NSView*)self), ak_magnify_milli((NSEvent*)ev))); // 19 = UXEventMagnify
    }
/* A tracking area is what makes AppKit send mouseMoved: — without one the message is never
 * delivered, which is why the toolkit heard clicks and nothing else.  The rect is NSZeroRect with
 * NSTrackingInVisibleRect, so it always covers the view without being repositioned. */
static void ak_updateTrackingAreas(__unsafe_unretained id self, SEL _cmd)
    {
    for (NSTrackingArea* ta in [(NSView*)self trackingAreas])
        [(NSView*)self removeTrackingArea:ta];
    NSTrackingAreaOptions opt = NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited
        | NSTrackingActiveInKeyWindow | NSTrackingActiveInActiveApp | NSTrackingInVisibleRect;
    NSTrackingArea* ta = [[NSTrackingArea alloc] initWithRect:NSZeroRect options:opt
                                                       owner:self userInfo:nil];
    [(NSView*)self addTrackingArea:ta];
    }

/* Files dragged from the Finder: a window's content view takes them, and each dropped file's path
 * goes to the toolkit (ux_ak_set_file_drop).  Controls in the window are its subviews and do not
 * register, so a drop over one reaches the content view. */
static NSArray* ak_drop_urls(id info)
    {
    NSPasteboard* pb = [info draggingPasteboard];
    return [pb readObjectsForClasses:@[ [NSURL class] ]
                             options:@{ NSPasteboardURLReadingFileURLsOnlyKey : @YES }];
    }
static NSString* ak_drop_row(id info)
    {
    return [[info draggingPasteboard] stringForType:AK_ROW_TYPE];
    }
/* A row being dragged over a window: where it is now, or (-1, -1) once it has left. */
static ux_file_drop_fn g_itemHover = 0;
void ux_ak_set_item_hover(void* fn)
    {
    g_itemHover = (ux_file_drop_fn)fn;
    }
static void ak_hover(id self, id info, BOOL gone)
    {
    NSString* row = ak_drop_row(info);
    if (!row || !g_itemHover)
        return;
    NSPoint p = [(NSView*)self convertPoint:[info draggingLocation] fromView:nil];
    g_itemHover([row UTF8String], ak_win_of((NSView*)self), gone ? -1 : (int)p.x, gone ? -1 : (int)p.y);
    }
/* Files being dragged over a window, before the drop: where they are now, or (-1, -1) once they
 * have left (ux_ak_set_file_hover), so a view can show where they would land. */
typedef void (*ux_file_hover_fn)(int win, int x, int y);
static ux_file_hover_fn g_fileHover = 0;
void ux_ak_set_file_hover(void* fn)
    {
    g_fileHover = (ux_file_hover_fn)fn;
    }
static void ak_file_hover(id self, id info, BOOL gone)
    {
    if (!g_fileHover || [ak_drop_urls(info) count] == 0)
        return;
    NSPoint p = [(NSView*)self convertPoint:[info draggingLocation] fromView:nil];
    g_fileHover(ak_win_of((NSView*)self), gone ? -1 : (int)p.x, gone ? -1 : (int)p.y);
    }
static NSUInteger ak_draggingUpdated(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id info)
    {
    if (g_itemDrop && ak_drop_row(info))
        {
        ak_hover(self, info, NO);
        return NSDragOperationCopy;
        }
    if (g_fileDrop && [ak_drop_urls(info) count] > 0)
        {
        ak_file_hover(self, info, NO);
        return NSDragOperationCopy;
        }
    return NSDragOperationNone;
    }
static void ak_draggingExited(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id info)
    {
    if (info)
        {
        ak_hover(self, info, YES);
        ak_file_hover(self, info, YES);
        }
    }
static NSUInteger ak_draggingEntered(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id info)
    {
    return ak_draggingUpdated(self, _cmd, info);
    }
static int ak_win_of(NSView* v);
/* Deliver dropped files to the toolkit: what performDragOperation: does, and what a test calls. */
static int ak_deliver_files(NSView* v, NSArray* urls, NSPoint p)
    {
    if (!g_fileDrop || [urls count] == 0)
        return 0;
    int h = ak_win_of(v);
    for (NSURL* u in urls)
        if ([u isFileURL])
            g_fileDrop([[u path] fileSystemRepresentation], h, (int)p.x, (int)p.y);
    return 1;
    }
static BOOL ak_performDragOperation(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id info)
    {
    NSPoint p = [(NSView*)self convertPoint:[info draggingLocation] fromView:nil];
    NSString* row = ak_drop_row(info);
    if (row && g_itemDrop)
        {
        ak_hover(self, info, YES); /* the preview goes: the drop places the real thing */
        g_itemDrop([row UTF8String], ak_win_of((NSView*)self), (int)p.x, (int)p.y);
        return YES;
        }
    return ak_deliver_files((NSView*)self, ak_drop_urls(info), p) ? YES : NO;
    }
void ux_ak_set_file_drop(void* fn)
    {
    g_fileDrop = (ux_file_drop_fn)fn;
    }

/* ── drawn views in the key-view loop ──────────────────────────────────────────
 * A view the toolkit draws that takes the keyboard (UXView.acceptsFirstResponder) has no NSView of its
 * own, so AppKit's Tab loop -- worked out from where the native controls are -- passed it by.  Each such
 * view gets an invisible focus proxy over its frame: AppKit puts the proxy in the loop by position, a
 * Tab onto it makes the view the toolkit's first responder (and draws the system's focus ring round
 * it), the keys it takes go to the toolkit as the content view's do, and Tab moves on through the loop.
 * Clicks pass through it to the content view underneath. */
static void (*g_focus_fn)(int handle, int node) = NULL;
/* Whether the drawn view behind a proxy can take the keyboard now (enabled, not hidden, no hidden view
 * above it): the toolkit's own answer, so AppKit's Tab loop and the toolkit's agree. */
static int (*g_can_focus_fn)(int handle, int node) = NULL;
static void ak_keyDown(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id ev);
static void ak_keyUp(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id ev);
@interface AKFocusProxy : NSView
@property(assign, nonatomic) int handle;
@property(assign, nonatomic) int node;
@property(assign, nonatomic) BOOL takesTab; /* its view handles Tab itself (a part in a document) */
@end
@implementation AKFocusProxy
- (BOOL)isFlipped
    {
    return YES;
    }
- (BOOL)acceptsFirstResponder
    {
    return YES;
    }
- (BOOL)canBecomeKeyView
    {
    /* The toolkit's answer when it gives one: a proxy is not inside the NSViews of the drawn views
     * above its view, so hiding one of those hides nothing here by itself. */
    if (g_can_focus_fn)
        return g_can_focus_fn(self.handle, self.node) != 0;
    return ![self isHiddenOrHasHiddenAncestor];
    }
- (BOOL)becomeFirstResponder
    {
    if (g_focus_fn)
        g_focus_fn(self.handle, self.node);
    [self setKeyboardFocusRingNeedsDisplayInRect:[self bounds]];
    return YES;
    }
- (BOOL)resignFirstResponder
    {
    [self setKeyboardFocusRingNeedsDisplayInRect:[self bounds]];
    return YES;
    }
- (NSView*)hitTest:(NSPoint)p
    {
    return nil; /* a click is the content view's */
    }
- (void)drawFocusRingMask
    {
    NSRectFill([self bounds]);
    }
- (NSRect)focusRingMaskBounds
    {
    return [self bounds];
    }
- (void)keyDown:(NSEvent*)ev
    {
    unsigned short code = [ev keyCode];
    /* Tab: on through AppKit's loop (Shift for back) -- unless the view takes Tab itself, or Control is
     * held (a document's way out of a part): then the toolkit's */
    if (code == 48 && !self.takesTab && !([ev modifierFlags] & NSEventModifierFlagControl))
        {
        if ([ev modifierFlags] & NSEventModifierFlagShift)
            [[self window] selectPreviousKeyView:self];
        else
            [[self window] selectNextKeyView:self];
        return;
        }
    ak_keyDown(self, _cmd, ev);
    }
- (void)keyUp:(NSEvent*)ev
    {
    ak_keyUp(self, _cmd, ev);
    }
@end
static AKFocusProxy* g_proxy[UX_MAXW][UX_MAXN];
void ux_ak_set_focus_hook(void* fn)
    {
    g_focus_fn = (void (*)(int, int))fn;
    }
void ux_ak_set_can_focus_hook(void* fn)
    {
    g_can_focus_fn = (int (*)(int, int))fn;
    }
/* A drawn view's proxy, at its frame (made the first time), shown or hidden as the view is. */
void ux_ak_focus_proxy_tab(int handle, int node, int takesTab)
    {
    if (handle > 0 && handle < UX_MAXW && node >= 0 && node < UX_MAXN && g_proxy[handle][node])
        g_proxy[handle][node].takesTab = takesTab ? YES : NO;
    }
static NSRect ak_doc_frame(NSScrollView* sv, NSView* content, int ax, int ay, int aw, int ah);
/* scrollNode is the nearest realized scroll view the drawn view is inside, or -1.  Inside one, the proxy
 * goes in that scroll's DOCUMENT view, as a native control does (ux_ak_reparent_to_scroll): AppKit
 * draws the focus ring round the proxy, clipped by the views it is in, so in the content view the ring
 * went on past the scroll view's edge (over the controls below) and stayed put when the document
 * scrolled. */
void ux_ak_focus_proxy(int handle, int node, int scrollNode, int x, int y, int w, int h, int hidden)
    {
    if (handle <= 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN || !g_view[handle])
        return;
    NSView* home = g_view[handle];
    NSRect f = NSMakeRect(x, y, w, h);
    NSScrollView* sv = scrollNode >= 0 && scrollNode < UX_MAXN ? (NSScrollView*)g_ctl[handle][scrollNode] : nil;
    if ([sv isKindOfClass:[NSScrollView class]] && [sv documentView])
        {
        home = [sv documentView];
        f = ak_doc_frame(sv, g_view[handle], x, y, w, h);
        }
    AKFocusProxy* p = g_proxy[handle][node];
    if (!p)
        {
        p = [[AKFocusProxy alloc] initWithFrame:f];
        p.handle = handle;
        p.node = node;
        [p setFocusRingType:NSFocusRingTypeDefault];
        [home addSubview:p];
        g_proxy[handle][node] = p;
        }
    else
        {
        if ([p superview] != home)
            {
            /* moved (its scroll view realized after it): keep AppKit's focus on it */
            BOOL focused = g_win[handle] && [g_win[handle] firstResponder] == p;
            [p removeFromSuperview];
            [home addSubview:p];
            if (focused)
                [g_win[handle] makeFirstResponder:p];
            }
        if (!NSEqualRects([p frame], f))
            [p setFrame:f];
        }
    if ([p isHidden] != (hidden ? YES : NO))
        [p setHidden:(hidden ? YES : NO)];
    }
/* A drawn view, or a view above it, was hidden or shown: its proxy follows (no proxy: nothing). */
void ux_ak_focus_proxy_hidden(int handle, int node, int hidden)
    {
    if (handle <= 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN)
        return;
    AKFocusProxy* p = g_proxy[handle][node];
    if (!p || [p isHidden] == (hidden ? YES : NO))
        return;
    if (hidden && [p window] && [[p window] firstResponder] == p)
        [[p window] makeFirstResponder:nil];
    [p setHidden:(hidden ? YES : NO)];
    }
/* The toolkit made the view its first responder (a click on it): AppKit's focus follows, so the next
 * Tab goes on from there. */
void ux_ak_focus_view(int handle, int node)
    {
    if (handle <= 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN || !g_win[handle])
        return;
    AKFocusProxy* p = g_proxy[handle][node];
    if (p && [g_win[handle] firstResponder] != p)
        [g_win[handle] makeFirstResponder:p];
    }
/* For tests: the part of a drawn view's focus proxy that its enclosing views let show (where AppKit can
 * draw its focus ring), in the content view's coordinates (top-left origin).  0 = no proxy. */
int ux_ak_test_focus_proxy_visible(int handle, int node, int* x, int* y, int* w, int* h)
    {
    if (handle <= 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN || !g_proxy[handle][node] || !g_view[handle])
        return 0;
    AKFocusProxy* p = g_proxy[handle][node];
    NSView* content = g_view[handle];
    NSRect r = [content convertRect:[p visibleRect] fromView:p];
    *x = (int)lround(r.origin.x);
    *y = [content isFlipped] ? (int)lround(r.origin.y) : (int)lround([content bounds].size.height - r.origin.y - r.size.height);
    *w = (int)lround(r.size.width);
    *h = (int)lround(r.size.height);
    return 1;
    }
/* For tests: the app active and the window key, as the user's window is, so AppKit draws focus rings
 * (it draws them in the key window only).  An app started from a shell is often not let become active.
 * 1 = key. */
int ux_ak_test_make_key(int handle)
    {
    if (handle <= 0 || handle >= UX_MAXW || !g_win[handle])
        return 0;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    [NSApp activateIgnoringOtherApps:YES];
#pragma clang diagnostic pop
    [g_win[handle] makeKeyAndOrderFront:nil];
    for (int i = 0; i < 20 && ![g_win[handle] isKeyWindow]; i++)
        [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    return [g_win[handle] isKeyWindow] ? 1 : 0;
    }
/* The proxies of a window whose tree is gone (a closed window), dropped. */
void ux_ak_focus_proxies_drop(int handle);
void ux_ak_focus_proxies_drop(int handle)
    {
    if (handle <= 0 || handle >= UX_MAXW)
        return;
    for (int n = 0; n < UX_MAXN; n++)
        if (g_proxy[handle][n])
            {
            [g_proxy[handle][n] removeFromSuperview];
            g_proxy[handle][n] = nil;
            }
    }
/* ── the Edit menu for drawn views ─────────────────────────────────────────────
 * The Edit menu's items have no target, so they go to AppKit's first responder.  When a drawn view has
 * the keyboard that is its focus proxy, or the content view: those answer cut:, copy:, paste:,
 * selectAll:, delete:, undo: and redo: by offering the role to the toolkit's responder chain (the
 * focused view up through the window and the application).  Untaken, undo and redo go on up AppKit's
 * chain (the window's undo manager, which the toolkit's own undo works through); copy, cut, paste and
 * Select All reach the view as the key they are, as they would with no menu.  Command-C, X, V and A
 * typed with a drawn view focused are offered the same way before the menu sees them (views get key
 * equivalents first), so the view never gets one twice. */
static int (*g_edit_fn)(int handle, const char* role, int perform) = NULL;
static const char* ak_edit_role_of(SEL a)
    {
    if (a == @selector(copy:)) return "copy";
    if (a == @selector(cut:)) return "cut";
    if (a == @selector(paste:)) return "paste";
    if (a == @selector(selectAll:)) return "selectAll";
    if (a == @selector(delete:)) return "delete";
    if (a == sel_registerName("undo:")) return "undo";
    if (a == sel_registerName("redo:")) return "redo";
    return NULL;
    }
static int ak_edit_handle(id self)
    {
    if ([self isKindOfClass:[AKFocusProxy class]])
        return ((AKFocusProxy*)self).handle;
    return ak_win_of((NSView*)self);
    }
static BOOL ak_edit_is_undo(const char* role)
    {
    return role && (strcmp(role, "undo") == 0 || strcmp(role, "redo") == 0);
    }
/* The role's key, as the view would have had it with no menu: Command and the letter. */
static void ak_edit_as_key(id self, const char* role)
    {
    unichar ch = strcmp(role, "copy") == 0 ? 'c' : strcmp(role, "cut") == 0 ? 'x' : strcmp(role, "paste") == 0 ? 'v' : strcmp(role, "selectAll") == 0 ? 'a' : 0;
    if (!ch)
        return;
    NSWindow* w = [(NSView*)self window];
    NSString* c = [NSString stringWithCharacters:&ch length:1];
    unsigned short code = ch == 'c' ? 8 : ch == 'x' ? 7 : ch == 'v' ? 9 : 0;
    NSEvent* e = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:NSEventModifierFlagCommand
                                 timestamp:0 windowNumber:[w windowNumber] context:nil characters:c charactersIgnoringModifiers:c
                                 isARepeat:NO keyCode:code];
    ak_keyDown(self, @selector(keyDown:), e);
    }
static void ak_edit_action(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id sender)
    {
    const char* role = ak_edit_role_of(_cmd);
    if (!role)
        return;
    if (g_edit_fn && g_edit_fn(ak_edit_handle(self), role, 1))
        return;
    if (ak_edit_is_undo(role))
        {
        [[(NSResponder*)self nextResponder] tryToPerform:_cmd with:sender];
        return;
        }
    ak_edit_as_key(self, role);
    }
static BOOL ak_edit_validate(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id item)
    {
    SEL a = [item action];
    const char* role = ak_edit_role_of(a);
    if (!role)
        return YES;
    if (g_edit_fn && g_edit_fn(ak_edit_handle(self), role, 0))
        return YES;
    if (ak_edit_is_undo(role))
        {
        /* the next responder that does undo (the window, through its undo manager) decides */
        for (NSResponder* r = [(NSResponder*)self nextResponder]; r; r = [r nextResponder])
            if ([r respondsToSelector:a])
                return [r respondsToSelector:@selector(validateMenuItem:)] ? [(id)r validateMenuItem:item] : YES;
        }
    return NO;
    }
static BOOL ak_edit_key_equivalent(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained NSEvent* ev)
    {
    BOOL (*up)(id, SEL, NSEvent*) = (BOOL (*)(id, SEL, NSEvent*))class_getMethodImplementation([NSView class], _cmd);
    NSView* v = (NSView*)self;
    NSEventModifierFlags f = [ev modifierFlags] & NSEventModifierFlagDeviceIndependentFlagsMask;
    if (g_menu_suspended && [[v window] firstResponder] == v)
        {
        /* a shortcut being recorded (UXShortcuts.setRecording): the chord is the view's key, and the
         * main menu, offered key equivalents after the window, never sees it */
        ak_keyDown(self, @selector(keyDown:), ev);
        return YES;
        }
    if (!g_edit_fn || [[v window] firstResponder] != v || !(f & NSEventModifierFlagCommand) ||
        (f & (NSEventModifierFlagControl | NSEventModifierFlagOption)))
        return up(self, _cmd, ev);
    NSString* k = [[ev charactersIgnoringModifiers] lowercaseString];
    const char* role = NULL;
    BOOL shift = (f & NSEventModifierFlagShift) != 0;
    if ([k isEqualToString:@"c"] && !shift) role = "copy";
    else if ([k isEqualToString:@"x"] && !shift) role = "cut";
    else if ([k isEqualToString:@"v"] && !shift) role = "paste";
    else if ([k isEqualToString:@"a"] && !shift) role = "selectAll";
    else if ([k isEqualToString:@"z"]) role = shift ? "redo" : "undo";
    if (!role)
        return up(self, _cmd, ev);
    if (g_edit_fn && g_edit_fn(ak_edit_handle(self), role, 1))
        return YES;
    if (ak_edit_is_undo(role))
        return up(self, _cmd, ev); /* on to the menu: the window's undo */
    ak_keyDown(self, @selector(keyDown:), ev); /* the view's own key, once */
    return YES;
    }
static Class ak_view_class(void);
void ux_ak_set_edit_hook(void* fn)
    {
    g_edit_fn = (int (*)(int, const char*, int))fn;
    Class cs[2] = { [AKFocusProxy class], ak_view_class() };
    const char* acts[7] = { "cut:", "copy:", "paste:", "selectAll:", "delete:", "undo:", "redo:" };
    for (int i = 0; i < 2; i++)
        {
        for (int j = 0; j < 7; j++)
            class_addMethod(cs[i], sel_registerName(acts[j]), (IMP)ak_edit_action, "v@:@");
        class_addMethod(cs[i], @selector(validateMenuItem:), (IMP)ak_edit_validate, "c@:@");
        class_addMethod(cs[i], @selector(performKeyEquivalent:), (IMP)ak_edit_key_equivalent, "c@:@");
        }
    }
/* For tests: the main menu item titled `title`, validated as AppKit would before showing it (1 enabled). */
int ux_ak_test_menu_validate(const char* title)
    {
    NSString* t = ak_ns(title);
    NSMenu* bar = [NSApp mainMenu];
    for (NSInteger i = 0; i < [bar numberOfItems]; i++)
        {
        NSMenu* m = [[bar itemAtIndex:i] submenu];
        for (NSMenuItem* it in [m itemArray])
            if ([[it title] isEqualToString:t])
                {
                if ([[m delegate] respondsToSelector:@selector(menuNeedsUpdate:)])
                    [[m delegate] menuNeedsUpdate:m]; /* as AppKit sends it when tracking starts */
                [m update];
                return [it isEnabled] ? 1 : 0;
                }
        }
    return -1;
    }
/* For tests: Command (and Shift) with a key, as NSApp offers a key equivalent: to the window's views
 * first, then the main menu.  1 if one took it. */
int ux_ak_test_window_key_equivalent(int handle, const char* key, int shift)
    {
    if (handle <= 0 || handle >= UX_MAXW || !g_win[handle] || !key)
        return 0;
    NSString* k = ak_ns(key);
    NSEventModifierFlags f = NSEventModifierFlagCommand | (shift ? NSEventModifierFlagShift : 0);
    NSEvent* e = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:f timestamp:0
                              windowNumber:[g_win[handle] windowNumber] context:nil characters:k charactersIgnoringModifiers:k
                                 isARepeat:NO keyCode:0];
    if ([g_win[handle] performKeyEquivalent:e])
        return 1;
    return [[NSApp mainMenu] performKeyEquivalent:e] ? 1 : 0;
    }
/* For tests: the main menu's item titled `title` chosen, as a click on it would with window `handle` key
 * (1 if it was found).  A window in capture mode is never key, so the action is sent where AppKit would
 * send it for a key window: the first responder up its chain that answers it. */
int ux_ak_test_menu_choose_in(int handle, const char* title)
    {
    NSString* t = ak_ns(title);
    NSMenu* bar = [NSApp mainMenu];
    if (handle <= 0 || handle >= UX_MAXW || !g_win[handle])
        return 0;
    for (NSInteger i = 0; i < [bar numberOfItems]; i++)
        for (NSMenuItem* it in [[[bar itemAtIndex:i] submenu] itemArray])
            if ([[it title] isEqualToString:t])
                {
                id tgt = [it target];
                for (NSResponder* r = [g_win[handle] firstResponder]; !tgt && r; r = [r nextResponder])
                    if ([r respondsToSelector:[it action]])
                        tgt = r;
                return tgt ? ([NSApp sendAction:[it action] to:tgt from:it] ? 1 : 0) : 0;
                }
    return 0;
    }
int ux_ak_test_menu_choose(const char* title)
    {
    NSString* t = ak_ns(title);
    NSMenu* bar = [NSApp mainMenu];
    for (NSInteger i = 0; i < [bar numberOfItems]; i++)
        {
        NSMenu* m = [[bar itemAtIndex:i] submenu];
        for (NSInteger j = 0; j < [m numberOfItems]; j++)
            if ([[[m itemAtIndex:j] title] isEqualToString:t])
                {
                [m performActionForItemAtIndex:j];
                return 1;
                }
        }
    return 0;
    }
/* The window's content and a scroll document: a hit test that passes over a native control where its clip
 * (ux_ak_set_control_clip, a layer mask named "uxclip") cuts the point away, so the press goes to what
 * is under it (another control, or this view: the toolkit's drawing), as if the control ended at its clip.
 * A layer mask does not change AppKit's own hit testing.  p is in the superview's coordinates. */
static NSView* ak_clip_hitTest(NSView* self, SEL _cmd, NSPoint p)
    {
    if ([self isHidden])
        return nil;
    NSPoint here = [self convertPoint:p fromView:[self superview]];
    if (!NSPointInRect(here, [self bounds]))
        return nil;
    for (NSView* sv in [[self subviews] reverseObjectEnumerator])
        {
        CALayer* m = [sv wantsLayer] ? sv.layer.mask : nil;
        if (m && [m.name isEqualToString:@"uxclip"])
            {
            NSPoint q = [sv convertPoint:here fromView:self];
            if (!NSPointInRect(q, NSRectFromCGRect(m.frame)))
                continue;
            }
        NSView* h = [sv hitTest:here];
        if (h)
            return h;
        }
    return self;
    }
static Class ak_view_class(void)
    {
    if (g_drawViewClass)
        return g_drawViewClass;
    Class c = objc_allocateClassPair([NSView class], "UXDrawView", 0);
    class_addMethod(c, sel_registerName("drawRect:"), (IMP)ak_drawRect,
                    "v@:{CGRect={CGPoint=dd}{CGSize=dd}}");
    class_addMethod(c, sel_registerName("isFlipped"), (IMP)ak_isFlipped, "B@:");
    class_addMethod(c, sel_registerName("acceptsFirstResponder"), (IMP)ak_acceptsFirstResponder, "B@:");
    class_addMethod(c, sel_registerName("canBecomeKeyView"), (IMP)ak_notKeyView, "B@:");
    class_addMethod(c, sel_registerName("mouseDown:"), (IMP)ak_mouseDown, "v@:@");
    class_addMethod(c, sel_registerName("keyDown:"), (IMP)ak_keyDown, "v@:@");
    class_addMethod(c, sel_registerName("keyUp:"), (IMP)ak_keyUp, "v@:@");
    class_addMethod(c, sel_registerName("mouseMoved:"), (IMP)ak_mouseMoved, "v@:@");
    class_addMethod(c, sel_registerName("rightMouseDown:"), (IMP)ak_rightMouseDown, "v@:@");
    class_addMethod(c, sel_registerName("otherMouseDown:"), (IMP)ak_otherMouseDown, "v@:@");
    class_addMethod(c, sel_registerName("scrollWheel:"), (IMP)ak_scrollWheel, "v@:@");
    class_addMethod(c, sel_registerName("magnifyWithEvent:"), (IMP)ak_magnify, "v@:@");
    class_addMethod(c, sel_registerName("updateTrackingAreas"), (IMP)ak_updateTrackingAreas, "v@:");
    class_addMethod(c, sel_registerName("draggingEntered:"), (IMP)ak_draggingEntered, "Q@:@");
    class_addMethod(c, sel_registerName("performDragOperation:"), (IMP)ak_performDragOperation, "B@:@");
    class_addMethod(c, sel_registerName("draggingUpdated:"), (IMP)ak_draggingUpdated, "Q@:@");
    class_addMethod(c, sel_registerName("draggingExited:"), (IMP)ak_draggingExited, "v@:@");
    class_addMethod(c, sel_registerName("hitTest:"), (IMP)ak_clip_hitTest, "@@:{CGPoint=dd}");
    objc_registerClassPair(c);
    g_drawViewClass = c;
    return c;
    }

/* ── the input shield ────────────────────────────────────────────────────────
 * A bare NSView that covers a region and forwards every press to the toolkit.
 *
 * Controls are flat children of the window's ONE content view, so a toolkit
 * view "on top" is only on top in the SHADOW tree -- AppKit still routes a
 * click to the NSButton under the pointer and the toolkit never sees it.  This
 * is a real NSView, ordered above its siblings, so AppKit's own hit-test finds
 * it first; it then hands the press to the same dispatch the content view uses,
 * in the CONTENT VIEW's coordinates, so everything downstream is unchanged.
 *
 * Transparent and non-opaque: what shows through is the real controls, drawn by
 * AppKit.  That is the point -- a design surface wants the genuine article on
 * screen and only the INPUT intercepted.
 */
static NSView* g_shield[UX_MAXW];
static Class g_shieldClass;
static void ak_shieldMouseDown(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id ev)
    {
    if (!g_dispatch)
        return;
    g_evMods = ak_mods_of((NSEvent*)ev);
    int h = 0;
    for (int i = 1; i < UX_MAXW; i++)
        {
        if (g_shield[i] == (NSView*)self)
            {
            h = i;
            break;
            }
        }
    if (!h || !g_view[h])
        return;
    /* The content view's coordinates, not the shield's: the toolkit hit-tests
     * the whole window tree, and a point in shield-local space would be short
     * by the shield's own origin. */
    NSPoint p = [g_view[h] convertPoint:[(NSEvent*)ev locationInWindow] fromView:nil];
    g_dispatch((([(NSEvent*)ev modifierFlags] & NSEventModifierFlagControl) != 0) ? 16 : 1, (int)p.x, (int)p.y, h);
    }
/* A click into an INACTIVE window is normally swallowed to activate it, and the
 * press never reaches the view -- which is why the shield was found by
 * AppKit's hit-test and still heard nothing.  A design surface wants the
 * opposite: clicking into an editor window that is not frontmost should select
 * what you clicked, not cost you a click.  (Interface Builder behaves this way,
 * and so does every drawing tool.) */
static BOOL ak_acceptsFirstMouse(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id ev)
    {
    return YES;
    }
static Class ak_shield_class(void)
    {
    if (g_shieldClass)
        return g_shieldClass;
    Class c = objc_allocateClassPair([NSView class], "UXShield", 0);
    class_addMethod(c, sel_registerName("isFlipped"), (IMP)ak_isFlipped, "B@:");
    class_addMethod(c, sel_registerName("acceptsFirstMouse:"), (IMP)ak_acceptsFirstMouse, "B@:@");
    class_addMethod(c, sel_registerName("mouseDown:"), (IMP)ak_shieldMouseDown, "v@:@");
    objc_registerClassPair(c);
    g_shieldClass = c;
    return c;
    }
void ux_ak_make_shield(int handle, int x, int y, int w, int h, int hidden)
    {
    NSView* content = g_view[handle];
    if (!content)
        return;
    if (!g_shield[handle])
        {
        NSView* s = [[ak_shield_class() alloc] initWithFrame:NSMakeRect(x, y, w, h)];
        g_shield[handle] = s;
        [content addSubview:s positioned:NSWindowAbove relativeTo:nil];
        }
    else
        {
        [g_shield[handle] setFrame:NSMakeRect(x, y, w, h)];
        }
    /* A hidden shield must stop shielding, or an editor that puts its canvas
     * away leaves an invisible surface eating clicks over whatever replaced it. */
    [g_shield[handle] setHidden:hidden ? YES : NO];
    }
/* Controls realized AFTER the shield would sit above it, so the shield is
 * re-raised at the end of every realize pass.  Cheap, and the alternative is a
 * shield that works until the next widget appears. */
void ux_ak_raise_shield(int handle)
    {
    NSView* content = g_view[handle];
    NSView* s = g_shield[handle];
    if (!content || !s)
        return;
    if ([[content subviews] lastObject] == s)
        return; /* already on top */
    [s removeFromSuperview];
    [content addSubview:s positioned:NSWindowAbove relativeTo:nil];
    }
int ux_ak_has_shield(int handle)
    {
    return g_shield[handle] != nil;
    }

/* ── the GL surface ──────────────────────────────────────────────────────────
 * The drawable a GL view renders into: the one native view the toolkit makes for
 * a view it does not paint itself.
 *
 * It is a plain NSView, and its NSOpenGLContext is never attached to it: no
 * setView:, and no NSOpenGLView.  The context renders into the offscreen surface
 * (below), and the window's one 2-D pass draws that surface as an image in tree
 * order, so a sibling that paints 2D lands OVER the map with neither side asking.
 * The DRIVER owns the present: presentGL resolves a frame, and nothing else draws
 * one.
 *
 * Do not restore setView:.  The one-surface decision (2026-10-01) removed it, and
 * macOS 15.8.2 broke it: a context attached to a view gets no default framebuffer
 * there (GL_FRAMEBUFFER_UNDEFINED), while offscreen framebuffers still work.
 *
 * It takes presses, like the shield, and for the same reason: a real NSView under
 * the pointer is where AppKit routes a click, and the map needs those clicks.
 * They are converted into the CONTENT view's coordinates, the space the toolkit
 * hit-tests in.
 *
 * Keyed by the NEUTRAL view pointer, because that is the only name the two sides
 * share -- the driver is handed a view and nothing else.  A handful per app, so
 * parallel arrays and a linear scan, like the shield. */
#define UX_AK_MAXGL 8
static void* g_glPeer[UX_AK_MAXGL];              // the neutral view (xtc object), the key
static NSView* g_glView[UX_AK_MAXGL];            // ARC-strong: assignment retains, = nil releases
static NSOpenGLContext* g_glCtx[UX_AK_MAXGL];    // ARC-strong
static NSOpenGLPixelFormat* g_glPf[UX_AK_MAXGL]; // ARC-strong: the context is made from it on request
static int g_glWin[UX_AK_MAXGL];
/* THE OFFSCREEN SURFACE (the one-surface decision, 2026-10-01).  The GL never draws to the
 * window.  It renders into a 4x multisampled framebuffer of its own, which presentGL resolves into
 * an IOSurface-backed texture; the toolkit then DRAWS that surface as an image in the window's one
 * 2-D pass, in tree order, with the ink and the panels painted over it like anything else.  There
 * is no GL plane for the compositor to order, tile or leave stale -- the shaded-rectangle reports
 * were exactly that -- and the map and the 2-D layer cannot disagree about a frame. */
static IOSurfaceRef g_glSurf[UX_AK_MAXGL]; // the resolved frame, read by the 2-D blit
static unsigned g_glTex[UX_AK_MAXGL];      // a GL_TEXTURE_RECTANGLE over g_glSurf
static unsigned g_glFbo[UX_AK_MAXGL];      // resolve target: g_glTex
static unsigned g_glMsFbo[UX_AK_MAXGL];    // render target: 4x MSAA (0 = render into g_glFbo)
static unsigned g_glMsRb[UX_AK_MAXGL];
static int g_glW[UX_AK_MAXGL];             // pixels
static int g_glH[UX_AK_MAXGL];
static int g_glCount = 0;
static Class g_glClass = 0;
static int g_glSwapInterval = 1; // 1 = the swap waits for the display; see ux_ak_gl_vsync

static int ak_gl_find(void* peer)
    {
    for (int i = 0; i < g_glCount; i++)
        {
        if (g_glPeer[i] == peer)
            return i;
        }
    return -1;
    }

static int ak_gl_win_of(NSView* v)
    {
    for (int i = 0; i < g_glCount; i++)
        if (g_glView[i] == v)
            return g_glWin[i];
    return 0;
    }
static void ak_glMouseDown(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id ev)
    {
    if (!g_dispatch)
        return;
    g_evMods = ak_mods_of((NSEvent*)ev);
    int h = ak_gl_win_of((NSView*)self);
    if (!h || !g_view[h])
        return;
    NSPoint p = [g_view[h] convertPoint:[(NSEvent*)ev locationInWindow] fromView:nil];
    g_dispatch((([(NSEvent*)ev modifierFlags] & NSEventModifierFlagControl) != 0) ? 16 : 1, (int)p.x, (int)p.y, h);
    }
/* The map's own surface hears move / right-click / wheel too, in the same coordinates the press
 * uses, so hit-testing the point lands on the GL view like any other. */
static void ak_glMouseMoved(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id ev)
    {
    if (!g_dispatch)
        return;
    g_evMods = ak_mods_of((NSEvent*)ev);
    int h = ak_gl_win_of((NSView*)self);
    if (!h || !g_view[h])
        return;
    NSPoint p = [g_view[h] convertPoint:[(NSEvent*)ev locationInWindow] fromView:nil];
    g_dispatch(15, (int)p.x, (int)p.y, h);
    }
static void ak_glRightMouseDown(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id ev)
    {
    if (!g_dispatch)
        return;
    g_evMods = ak_mods_of((NSEvent*)ev);
    int h = ak_gl_win_of((NSView*)self);
    if (!h || !g_view[h])
        return;
    NSPoint p = [g_view[h] convertPoint:[(NSEvent*)ev locationInWindow] fromView:nil];
    g_dispatch(16, (int)p.x, (int)p.y, h);
    }
static void ak_glOtherMouseDown(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id ev)
    {
    if (!g_dispatch)
        return;
    g_evMods = ak_mods_of((NSEvent*)ev);
    int h = ak_gl_win_of((NSView*)self);
    if (!h || !g_view[h])
        return;
    NSPoint p = [g_view[h] convertPoint:[(NSEvent*)ev locationInWindow] fromView:nil];
    g_dispatch(18, (int)p.x, (int)p.y, h);
    }
static void ak_glScrollWheel(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id ev)
    {
    if (!g_dispatch)
        return;
    g_evMods = ak_mods_of((NSEvent*)ev);
    int h = ak_gl_win_of((NSView*)self);
    if (!h || !g_view[h])
        return;
    NSPoint p = [g_view[h] convertPoint:[(NSEvent*)ev locationInWindow] fromView:nil];
    double dy = [(NSEvent*)ev scrollingDeltaY];
    int px = [(NSEvent*)ev hasPreciseScrollingDeltas] ? (int)dy : (int)(dy * 100.0);
    g_evDX = ak_wheel_dx((NSEvent*)ev);
    g_dispatch(11, (int)p.x, (int)p.y, AK_WHEEL_PACK(h, px));
    }
static void ak_glMagnify(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id ev)
    {
    if (!g_dispatch)
        return;
    g_evMods = ak_mods_of((NSEvent*)ev);
    int h = ak_gl_win_of((NSView*)self);
    if (!h || !g_view[h])
        return;
    NSPoint p = [g_view[h] convertPoint:[(NSEvent*)ev locationInWindow] fromView:nil];
    g_dispatch(19, (int)p.x, (int)p.y, AK_WHEEL_PACK(h, ak_magnify_milli((NSEvent*)ev)));
    }

static Class ak_gl_class(void)
    {
    if (g_glClass)
        return g_glClass;
    Class c = objc_allocateClassPair([NSView class], "UXGLSurface", 0);
    class_addMethod(c, sel_registerName("isFlipped"), (IMP)ak_isFlipped, "B@:");
    class_addMethod(c, sel_registerName("acceptsFirstMouse:"), (IMP)ak_acceptsFirstMouse, "B@:@");
    class_addMethod(c, sel_registerName("mouseDown:"), (IMP)ak_glMouseDown, "v@:@");
    class_addMethod(c, sel_registerName("mouseMoved:"), (IMP)ak_glMouseMoved, "v@:@");
    class_addMethod(c, sel_registerName("rightMouseDown:"), (IMP)ak_glRightMouseDown, "v@:@");
    class_addMethod(c, sel_registerName("otherMouseDown:"), (IMP)ak_glOtherMouseDown, "v@:@");
    class_addMethod(c, sel_registerName("scrollWheel:"), (IMP)ak_glScrollWheel, "v@:@");
    class_addMethod(c, sel_registerName("magnifyWithEvent:"), (IMP)ak_glMagnify, "v@:@");
    class_addMethod(c, sel_registerName("updateTrackingAreas"), (IMP)ak_updateTrackingAreas, "v@:");
    objc_registerClassPair(c);
    g_glClass = c;
    return c;
    }

/* Which GL, the answer a renderer loads its entry points from.  These mirror the
 * UX_GL_* values in UXViewDriver.xc and are ABI.  macOS offers a 3.2 or a 4.1
 * CORE profile and both are the same call set, so the answer is GL33: a version
 * number would be a second, redundant answer that another backend could not give. */
int ux_ak_gl_kind(void)
    {
    return 2; /* UX_GL_GL33 */
    }

/* An entry point by name, for the renderer.  On Apple the framework's symbols are in the
 * process already -- the link line is the loader -- so this is a lookup among the loaded
 * images and not a library the driver has to open.  It is here rather than in the renderer
 * because "how" is a property of the platform, and the renderer is the file that must not
 * know which platform it is on. */
void* ux_ak_gl_proc(const char* name)
    {
    if (!name)
        return 0;
    return dlsym(RTLD_DEFAULT, name);
    }

/* Make (or move) the SURFACE.  No context here: a view that never asks for one
 * costs nothing, which is what keeps a software-only run of a GL app identical to
 * a plain one.
 *
 * A HEADLESS GL CLIENT REACHES THIS ONLY VIA ux_ak_set_capture(1): realizeTree
 * builds no native view at all in a plain non-interactive run, so without the
 * capture switch there is no surface for ux_ak_gl_make to bind and a GL view
 * fails as if the backend had no GL.  Capture mode realises WITHOUT showing,
 * which is what a headless GL client wants and what the portrait pipeline uses
 * it for; set it before boot. */
void ux_ak_gl_place(int handle, void* peer, int x, int y, int w, int h, int hidden)
    {
    NSView* content = g_view[handle];
    if (!content || !peer)
        return;
    int i = ak_gl_find(peer);
    if (i >= 0)
        {
        [g_glView[i] setFrame:NSMakeRect(x, y, w, h)];
        [g_glView[i] setHidden:hidden ? YES : NO];
        return;
        }
    if (hidden)
        return; /* nothing to hide yet, and the surface is made on demand */
    if (g_glCount >= UX_AK_MAXGL)
        return;
    /* A 4x multisample buffer, so hexagon edges antialias the way the browser's
     * context does (client/gl.js asks for `antialias: true`).  The whole of the
     * residual difference between the two frames was a faint honeycomb where
     * hexagons meet, and this is it.  A pixel format that cannot give sample
     * buffers falls back to none rather than failing -- the surface matters more
     * than its edges. */
    NSOpenGLPixelFormatAttribute attrs[] =
        {
        NSOpenGLPFAOpenGLProfile, NSOpenGLProfileVersion3_2Core,
        NSOpenGLPFAColorSize, 24,
        NSOpenGLPFAAlphaSize, 8,
        NSOpenGLPFADoubleBuffer,
        NSOpenGLPFAAccelerated,
        NSOpenGLPFASampleBuffers, 1,
        NSOpenGLPFASamples, 4,
        0
        };
    NSOpenGLPixelFormat* pf = [[NSOpenGLPixelFormat alloc] initWithAttributes:attrs];
    if (!pf)
        {
        NSOpenGLPixelFormatAttribute plain[] =
            {
            NSOpenGLPFAOpenGLProfile, NSOpenGLProfileVersion3_2Core,
            NSOpenGLPFAColorSize, 24,
            NSOpenGLPFAAlphaSize, 8,
            NSOpenGLPFADoubleBuffer,
            NSOpenGLPFAAccelerated,
            0
            };
        pf = [[NSOpenGLPixelFormat alloc] initWithAttributes:plain];
        }
    if (!pf)
        return;
    NSView* v = [[ak_gl_class() alloc] initWithFrame:NSMakeRect(x, y, w, h)];
    [v setWantsBestResolutionOpenGLSurface:YES];
    /* This view DRAWS NOTHING: the frame is rendered offscreen and painted by the toolkit in its 2-D
     * pass (the offscreen surface, above).  It is here for the input -- presses, hover, the wheel and
     * the right button on the map arrive on it -- and as the frame the driver sizes the surface to. */
    g_glPeer[g_glCount] = peer;
    g_glView[g_glCount] = v;
    g_glCtx[g_glCount] = nil;
    g_glPf[g_glCount] = pf;
    g_glWin[g_glCount] = handle;
    g_glCount = g_glCount + 1;
    /* BELOW every sibling: the map is the bottom of the stack, and a 2D view
     * painted over it has to land over it. */
    [content addSubview:v positioned:NSWindowBelow relativeTo:nil];
    }

/* The VIEWPORT is the driver's.  It is the drawable's size in PIXELS, and the
 * driver is the only side that knows it -- the view's frame is in points and the
 * two differ by the backing scale.  Set when the context is made and reset when
 * the surface is resized, both times in the same turn as the drawable itself, so a
 * renderer never has to set it and never has to ask what it is. */
static void ak_gl_viewport(int i)
    {
    // The drawable's own size: what ak_gl_size_px chose, the GPU's limit applied.
    glViewport(0, 0, g_glW[i] > 0 ? g_glW[i] : 1, g_glH[i] > 0 ? g_glH[i] : 1);
    }

/* Bind a context to the surface.  The token returned is an opaque handle and NOT
 * the NSOpenGLContext: the renderer hands it straight back and never reads
 * through it, and a small integer cannot be dereferenced by accident.  The
 * context is left CURRENT on the calling thread, which is the contract the seam
 * states -- a renderer that is handed a context it must make current itself would
 * have to know it is on AppKit. */
/* IOSurface, reached at RUN TIME.  Linking it would add -framework IOSurface to every build of this
 * shim -- the toolkit's gates and every client's -- for four calls; dlsym keeps the link line exactly
 * what it was.  The keys are the strings the kIOSurface* constants hold. */
static struct
    {
    int tried;
    IOSurfaceRef (*create)(CFDictionaryRef);
    void* (*base)(IOSurfaceRef);
    size_t (*rowBytes)(IOSurfaceRef);
    size_t (*width)(IOSurfaceRef);
    size_t (*height)(IOSurfaceRef);
    size_t (*allocSize)(IOSurfaceRef);
    kern_return_t (*lock)(IOSurfaceRef, uint32_t, uint32_t*);
    kern_return_t (*unlock)(IOSurfaceRef, uint32_t, uint32_t*);
    } g_ios;
static int ak_ios_load(void)
    {
    if (g_ios.tried)
        return g_ios.create != NULL;
    g_ios.tried = 1;
    void* h = dlopen("/System/Library/Frameworks/IOSurface.framework/IOSurface", RTLD_LAZY);
    if (!h)
        return 0;
    g_ios.create = dlsym(h, "IOSurfaceCreate");
    g_ios.base = dlsym(h, "IOSurfaceGetBaseAddress");
    g_ios.rowBytes = dlsym(h, "IOSurfaceGetBytesPerRow");
    g_ios.width = dlsym(h, "IOSurfaceGetWidth");
    g_ios.height = dlsym(h, "IOSurfaceGetHeight");
    g_ios.allocSize = dlsym(h, "IOSurfaceGetAllocSize");
    g_ios.lock = dlsym(h, "IOSurfaceLock");
    g_ios.unlock = dlsym(h, "IOSurfaceUnlock");
    if (!g_ios.base || !g_ios.rowBytes || !g_ios.width || !g_ios.height || !g_ios.allocSize
        || !g_ios.lock || !g_ios.unlock)
        g_ios.create = NULL;
    return g_ios.create != NULL;
    }
/* ---- the offscreen surface (one-surface decision) -------------------------------------------- */
static void ak_gl_free_offscreen(int i)
    {
    if (g_glMsFbo[i])
        {
        glDeleteFramebuffers(1, &g_glMsFbo[i]);
        g_glMsFbo[i] = 0;
        }
    if (g_glMsRb[i])
        {
        glDeleteRenderbuffers(1, &g_glMsRb[i]);
        g_glMsRb[i] = 0;
        }
    if (g_glFbo[i])
        {
        glDeleteFramebuffers(1, &g_glFbo[i]);
        g_glFbo[i] = 0;
        }
    if (g_glTex[i])
        {
        glDeleteTextures(1, &g_glTex[i]);
        g_glTex[i] = 0;
        }
    if (g_glSurf[i])
        {
        CFRelease(g_glSurf[i]);
        g_glSurf[i] = NULL;
        }
    g_glW[i] = 0;
    g_glH[i] = 0;
    }
/* The framebuffer the renderer draws into: the multisampled one when there is one. */
static unsigned ak_gl_target(int i)
    {
    return g_glMsFbo[i] ? g_glMsFbo[i] : g_glFbo[i];
    }
/* Make (or remake at `w`x`h` PIXELS) the offscreen surface, and leave the render target bound, so
 * the renderer's default framebuffer IS it and it never has to know.
 *
 * The resolve texture is a RECTANGLE texture because that is the only target an IOSurface binds to
 * (CGLTexImageIOSurface2D answers kCGLBadValue for GL_TEXTURE_2D), and the IOSurface is the point:
 * the 2-D blit reads that same memory, so a frame reaches the window with no glReadPixels copy. */
static int ak_gl_alloc_offscreen(int i, int w, int h)
    {
    if (w <= 0 || h <= 0)
        return 0;
    if (g_glFbo[i] && g_glW[i] == w && g_glH[i] == h)
        {
        glBindFramebuffer(GL_FRAMEBUFFER, ak_gl_target(i));
        return 1;
        }
    ak_gl_free_offscreen(i);
    if (!ak_ios_load())
        {
        fprintf(stderr, "gl: IOSurface is not available\n");
        return 0;
        }
    NSDictionary* props = @{ @"IOSurfaceWidth" : @(w), @"IOSurfaceHeight" : @(h),
                             @"IOSurfaceBytesPerElement" : @(4),
                             @"IOSurfacePixelFormat" : @((unsigned)'BGRA') };
    IOSurfaceRef surf = g_ios.create((__bridge CFDictionaryRef)props);
    if (!surf)
        {
        fprintf(stderr, "gl: IOSurfaceCreate %dx%d failed\n", w, h);
        return 0;
        }
    GLuint tex = 0;
    glGenTextures(1, &tex);
    glBindTexture(GL_TEXTURE_RECTANGLE_ARB, tex);
    CGLError ce = CGLTexImageIOSurface2D(CGLGetCurrentContext(), GL_TEXTURE_RECTANGLE_ARB, GL_RGBA,
                                         w, h, GL_BGRA, GL_UNSIGNED_INT_8_8_8_8_REV, surf, 0);
    glBindTexture(GL_TEXTURE_RECTANGLE_ARB, 0);
    if (ce != kCGLNoError)
        {
        fprintf(stderr, "gl: CGLTexImageIOSurface2D failed (%d)\n", (int)ce);
        glDeleteTextures(1, &tex);
        CFRelease(surf);
        return 0;
        }
    GLuint fbo = 0;
    glGenFramebuffers(1, &fbo);
    glBindFramebuffer(GL_FRAMEBUFFER, fbo);
    glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_RECTANGLE_ARB, tex, 0);
    if (glCheckFramebufferStatus(GL_FRAMEBUFFER) != GL_FRAMEBUFFER_COMPLETE)
        {
        fprintf(stderr, "gl: resolve framebuffer incomplete\n");
        glBindFramebuffer(GL_FRAMEBUFFER, 0);
        glDeleteFramebuffers(1, &fbo);
        glDeleteTextures(1, &tex);
        CFRelease(surf);
        return 0;
        }
    g_glSurf[i] = surf;
    g_glTex[i] = tex;
    g_glFbo[i] = fbo;
    g_glW[i] = w;
    g_glH[i] = h;
    /* The RENDER target is 4x multisampled, so hexagon edges antialias as the window drawable's
     * did (and as the browser's context does).  A context that cannot is not a failure: the
     * renderer draws straight into the resolve framebuffer and the edges are aliased. */
    GLint maxs = 0;
    glGetIntegerv(GL_MAX_SAMPLES, &maxs);
    if (maxs >= 2)
        {
        GLuint rb = 0;
        GLuint ms = 0;
        glGenRenderbuffers(1, &rb);
        glBindRenderbuffer(GL_RENDERBUFFER, rb);
        glRenderbufferStorageMultisample(GL_RENDERBUFFER, maxs >= 4 ? 4 : maxs, GL_RGBA8, w, h);
        glBindRenderbuffer(GL_RENDERBUFFER, 0);
        glGenFramebuffers(1, &ms);
        glBindFramebuffer(GL_FRAMEBUFFER, ms);
        glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_RENDERBUFFER, rb);
        if (glCheckFramebufferStatus(GL_FRAMEBUFFER) == GL_FRAMEBUFFER_COMPLETE)
            {
            g_glMsRb[i] = rb;
            g_glMsFbo[i] = ms;
            }
        else
            {
            glDeleteFramebuffers(1, &ms);
            glDeleteRenderbuffers(1, &rb);
            }
        }
    glBindFramebuffer(GL_FRAMEBUFFER, ak_gl_target(i));
    return 1;
    }
/* The largest surface this context can render: a texture (the resolve target), a renderbuffer (the
 * multisampled one) and a viewport must all hold it.  0 = no context current.  A test can lower it
 * (ux_ak_gl_test_max) to exercise the clamp on a GPU whose real limit is far above any window. */
static int g_glTestMax = 0;
static int ak_gl_max_px(void)
    {
    if (!CGLGetCurrentContext())
        return 0;
    GLint tex = 0, rb = 0, vp[2] = {0, 0};
    glGetIntegerv(GL_MAX_TEXTURE_SIZE, &tex);
    glGetIntegerv(GL_MAX_RENDERBUFFER_SIZE, &rb);
    glGetIntegerv(GL_MAX_VIEWPORT_DIMS, vp);
    int m = tex;
    if (rb > 0 && rb < m)
        m = rb;
    if (vp[0] > 0 && vp[0] < m)
        m = vp[0];
    if (vp[1] > 0 && vp[1] < m)
        m = vp[1];
    if (g_glTestMax > 0 && (m <= 0 || g_glTestMax < m))
        m = g_glTestMax;
    return m;
    }
void ux_ak_gl_test_max(int px)
    {
    g_glTestMax = px;
    }
/* Test only: clear a GL view's drawable to one colour (0xRRGGBB), the frame a renderer would draw. */
void ux_ak_gl_test_fill(void* peer, int rgb)
    {
    int i = ak_gl_find(peer);
    if (i < 0 || !g_glCtx[i])
        return;
    [g_glCtx[i] makeCurrentContext];
    glBindFramebuffer(GL_FRAMEBUFFER, ak_gl_target(i));
    glClearColor(((rgb >> 16) & 255) / 255.0f, ((rgb >> 8) & 255) / 255.0f, (rgb & 255) / 255.0f, 1.0f);
    glClear(GL_COLOR_BUFFER_BIT);
    }
/* The drawable's size in PIXELS: the view's points at the backing scale, then -- if that is more than
 * the GPU can hold (a maximised window on a 5K display is ~5120 wide; an old integrated GPU stops at
 * 4096) -- scaled down by one factor on both sides, so the aspect is kept.  The 2-D pass draws the
 * frame into the view's rectangle in points, so a smaller surface is simply stretched to fit: softer,
 * never cropped, and the renderer is none the wiser (it reads no size; the viewport follows this). */
static void ak_gl_size_px(int i, int* pw, int* ph)
    {
    NSRect b = [g_glView[i] bounds];
    float scale = [[g_glView[i] window] backingScaleFactor];
    if (scale <= 0)
        scale = 1;
    double w = b.size.width * scale;
    double h = b.size.height * scale;
    int m = ak_gl_max_px();
    if (m > 0 && (w > m || h > m))
        {
        double k = (w > h ? m / w : m / h);
        w = w * k;
        h = h * k;
        }
    *pw = (int)w;
    *ph = (int)h;
    if (*pw < 1)
        *pw = 1;
    if (*ph < 1)
        *ph = 1;
    }

void* ux_ak_gl_make(void* peer)
    {
    int i = ak_gl_find(peer);
    if (i < 0)
        return 0;
    if (!g_glCtx[i])
        {
        NSOpenGLContext* c = [[NSOpenGLContext alloc] initWithFormat:g_glPf[i] shareContext:nil];
        if (!c)
            return 0;
        /* NO setView: -- the context never draws to the window; see the offscreen surface. */
        g_glCtx[i] = c;
        }
    [g_glCtx[i] makeCurrentContext];
    int pw = 0;
    int ph = 0;
    ak_gl_size_px(i, &pw, &ph);
    if (!ak_gl_alloc_offscreen(i, pw, ph))
        return 0;
    ak_gl_viewport(i);
    return (void*)(long)(i + 1);
    }

void ux_ak_gl_resize(void* peer, int w, int h)
    {
    int i = ak_gl_find(peer);
    if (i < 0)
        return;
    NSRect f = [g_glView[i] frame];
    [g_glView[i] setFrame:NSMakeRect(f.origin.x, f.origin.y, w, h)];
    if (g_glCtx[i])
        {
        [g_glCtx[i] makeCurrentContext];
        int pw = 0;
        int ph = 0;
        ak_gl_size_px(i, &pw, &ph);
        ak_gl_alloc_offscreen(i, pw, ph);
        ak_gl_viewport(i);
        }
    }

/* The frame is finished.  There is no swap: the multisampled target is resolved into the
 * IOSurface, the GPU is waited for (the 2-D blit reads that memory on the CPU), and the part of the
 * window the GL view covers is marked dirty, so the toolkit draws the new frame in its next 2-D
 * pass -- the one present the driver owns, at most once a turn. */
void ux_ak_gl_present(void* peer)
    {
    int i = ak_gl_find(peer);
    if (i < 0 || !g_glCtx[i] || !g_glFbo[i])
        return;
    [g_glCtx[i] makeCurrentContext];
    if (g_glMsFbo[i])
        {
        glBindFramebuffer(GL_READ_FRAMEBUFFER, g_glMsFbo[i]);
        glBindFramebuffer(GL_DRAW_FRAMEBUFFER, g_glFbo[i]);
        glBlitFramebuffer(0, 0, g_glW[i], g_glH[i], 0, 0, g_glW[i], g_glH[i], GL_COLOR_BUFFER_BIT,
                          GL_NEAREST);
        }
    glBindFramebuffer(GL_FRAMEBUFFER, ak_gl_target(i)); // the renderer's again, for the next frame
    glFinish();
    /* The drawable follows the BACKING SCALE.  A window dragged from a 1x display to a 2x one keeps
     * its size in points and doubles in pixels, and nothing resizes it, so the frame would go on
     * rendering at half resolution.  Checked once a frame: the NEXT frame renders at the new size
     * (this one is already drawn), at the cost of one empty frame when the scale changes. */
    int pw = 0;
    int ph = 0;
    ak_gl_size_px(i, &pw, &ph);
    if (pw > 0 && ph > 0 && (pw != g_glW[i] || ph != g_glH[i]))
        {
        ak_gl_alloc_offscreen(i, pw, ph);
        ak_gl_viewport(i);
        }
    NSView* dv = g_glWin[i] > 0 ? g_view[g_glWin[i]] : nil;
    if (dv && ![g_glView[i] isHidden])
        [dv setNeedsDisplayInRect:[g_glView[i] frame]];
    }

/* Draw a GL view's last presented frame into the CURRENT 2-D context at (x,y,w,h), the toolkit's
 * coordinates.  1 when it drew; 0 when there is no frame (no GL on this run, or no context yet), so
 * the caller falls back to the view's drawRect.
 *
 * No flip: the surface's rows are GL's, bottom-up, and the toolkit's context is FLIPPED (y down), so
 * an image drawn straight into it lands the right way up -- the two inversions cancel.  Opaque on
 * purpose (the alpha is skipped), as the window drawable was: the map is the bottom of the stack. */
int ux_ak_gl_draw_view(void* peer, int x, int y, int w, int h)
    {
    int i = ak_gl_find(peer);
    if (i < 0 || !g_glSurf[i] || w <= 0 || h <= 0)
        return 0;
    CGContextRef ctx = [[NSGraphicsContext currentContext] CGContext];
    if (!ctx)
        return 0;
    IOSurfaceRef s = g_glSurf[i];
    g_ios.lock(s, 1u /* kIOSurfaceLockReadOnly */, NULL);
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGDataProviderRef dp = CGDataProviderCreateWithData(NULL, g_ios.base(s),
                                                        g_ios.allocSize(s), NULL);
    CGImageRef img = CGImageCreate(g_ios.width(s), g_ios.height(s), 8, 32,
                                   g_ios.rowBytes(s), cs,
                                   kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Little, dp, NULL,
                                   false, kCGRenderingIntentDefault);
    if (img)
        CGContextDrawImage(ctx, CGRectMake(x, y, w, h), img);
    CGImageRelease(img);
    CGDataProviderRelease(dp);
    CGColorSpaceRelease(cs);
    g_ios.unlock(s, 1u /* kIOSurfaceLockReadOnly */, NULL);
    return img ? 1 : 0;
    }

/* How hard the swap blocks.  A map app wants 1; a frame-time measurement wants 0,
 * because with a blocking swap the number is the refresh rate.  Applied to the
 * surfaces that already exist and to any made later, so the order of the two calls
 * does not matter. */
void ux_ak_gl_vsync(int interval)
    {
    g_glSwapInterval = interval;
    GLint v = (GLint)(interval > 0 ? 1 : 0);
    for (int i = 0; i < g_glCount; i++)
        {
        if (g_glCtx[i])
            [g_glCtx[i] setValues:&v forParameter:NSOpenGLCPSwapInterval];
        }
    }

/* The last PRESENTED frame, as a PNG.  The resolved surface is exactly what the toolkit draws in
 * the window, so this is the picture of "what the map was" -- and the window grab beside it shows
 * that it reached the window, with the 2-D layer over it.  Rows are flipped to top-down, because
 * the whole point is that somebody LOOKS at it. */
int ux_ak_gl_grab(void* peer, const char* path)
    {
    int i = ak_gl_find(peer);
    if (i < 0 || !g_glSurf[i])
        return 0;
    IOSurfaceRef s = g_glSurf[i];
    int pw = (int)g_ios.width(s);
    int ph = (int)g_ios.height(s);
    size_t stride = g_ios.rowBytes(s);
    NSBitmapImageRep* rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
        pixelsWide:pw pixelsHigh:ph bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES
        isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:pw * 4 bitsPerPixel:32];
    if (!rep || ![rep bitmapData])
        return 0;
    unsigned char* dst = [rep bitmapData];
    g_ios.lock(s, 1u /* kIOSurfaceLockReadOnly */, NULL);
    const unsigned char* src = (const unsigned char*)g_ios.base(s);
    for (int y = 0; y < ph; y++)
        {
        const unsigned char* r = src + (size_t)(ph - 1 - y) * stride; // bottom-up -> top-down
        unsigned char* d = dst + (size_t)y * pw * 4;
        for (int x = 0; x < pw; x++)
            {
            d[x * 4 + 0] = r[x * 4 + 2]; // BGRA -> RGBA
            d[x * 4 + 1] = r[x * 4 + 1];
            d[x * 4 + 2] = r[x * 4 + 0];
            d[x * 4 + 3] = 255;
            }
        }
    g_ios.unlock(s, 1u /* kIOSurfaceLockReadOnly */, NULL);
    NSData* png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    int ok = png && [png writeToFile:ak_ns(path) atomically:YES];
    if (ok)
        g_lastGrab = rep;
    return ok ? 1 : 0;
    }

/* The colour at (x,y) of the last grab, as 0xRRGGBB, or -1 off the picture.  A gate that has to
 * say WHICH thing is on top at a point -- the ink, or the map under it -- needs a colour, not a
 * count of marks. */
int ux_ak_gl_grab_pixel(int x, int y)
    {
    if (!g_lastGrab || x < 0 || y < 0 || x >= [g_lastGrab pixelsWide] || y >= [g_lastGrab pixelsHigh])
        return -1;
    NSColor* c = [[g_lastGrab colorAtX:x y:y] colorUsingColorSpace:[NSColorSpace deviceRGBColorSpace]];
    int r = (int)([c redComponent] * 255.0 + 0.5);
    int g = (int)([c greenComponent] * 255.0 + 0.5);
    int b = (int)([c blueComponent] * 255.0 + 0.5);
    return (r << 16) | (g << 8) | b;
    }

/* How many pixels in the last GL grab differ from its top-left pixel, sampling every
 * 2nd pixel.  A blank dump reads 0; a map or a line of text reads many.  Distinct-colour
 * counting is not enough here: a thin line of text on white is dozens of greys but a
 * 16-pixel stride can walk straight between the glyph strokes and find none. */
int ux_ak_gl_grab_marks(void)
    {
    if (!g_lastGrab)
        return 0;
    NSInteger pw = [g_lastGrab pixelsWide];
    NSInteger ph = [g_lastGrab pixelsHigh];
    if (pw <= 0 || ph <= 0)
        return 0;
    NSColor* bg = [g_lastGrab colorAtX:0 y:0];
    int br = (int)([bg redComponent] * 255.0 + 0.5);
    int bgc = (int)([bg greenComponent] * 255.0 + 0.5);
    int bb = (int)([bg blueComponent] * 255.0 + 0.5);
    int marks = 0;
    for (NSInteger y = 0; y < ph; y += 2)
        {
        for (NSInteger x = 0; x < pw; x += 2)
            {
            NSColor* c = [g_lastGrab colorAtX:x y:y];
            if (!c)
                continue;
            int R = (int)([c redComponent] * 255.0 + 0.5);
            int G = (int)([c greenComponent] * 255.0 + 0.5);
            int B = (int)([c blueComponent] * 255.0 + 0.5);
            if (R != br || G != bgc || B != bb)
                marks = marks + 1;
            }
        }
    return marks;
    }

/* The drawable's size in pixels and the view's size in points, so a harness can
 * STATE the ratio it measured at instead of assuming one.  Fills out4 with
 * { pointW, pointH, pixelW, pixelH } and returns 1. */
/* How many samples the context's framebuffer actually carries.  4 when the multisample
 * pixel format was accepted, 0 when it fell back to none; asking the GL itself is the only
 * way to know which, since initWithAttributes: succeeds for either. */
int ux_ak_gl_samples(void* peer)
    {
    int i = ak_gl_find(peer);
    if (i < 0 || !g_glCtx[i])
        return 0;
    NSOpenGLContext* prev = [NSOpenGLContext currentContext];
    [g_glCtx[i] makeCurrentContext];
    GLint s = 0;
    glGetIntegerv(GL_SAMPLES, &s);
    if (prev)
        [prev makeCurrentContext];
    else
        [NSOpenGLContext clearCurrentContext];
    return (int)s;
    }

/* The offscreen surface's size in PIXELS, as it is now -- what the renderer is drawing into.  A test
 * compares it with ux_ak_gl_backing to see that the drawable followed the backing scale. */
int ux_ak_gl_surface_size(void* peer, int* out2)
    {
    int i = ak_gl_find(peer);
    if (i < 0 || !g_glFbo[i])
        return 0;
    out2[0] = g_glW[i];
    out2[1] = g_glH[i];
    return 1;
    }
/* Move a window onto the first screen whose backing scale is `scale` (2 = a Retina display), so a
 * gate can exercise a change of backing scale on a machine that has both.  0 = no such screen. */
int ux_ak_window_to_scale(int handle, int scale)
    {
    NSWindow* w = (handle > 0 && handle < UX_MAXW) ? g_win[handle] : nil;
    if (!w)
        return 0;
    for (NSScreen* sc in [NSScreen screens])
        {
        if ((int)[sc backingScaleFactor] == scale)
            {
            NSRect vf = [sc visibleFrame];
            [w setFrameTopLeftPoint:NSMakePoint(vf.origin.x + 40, vf.origin.y + vf.size.height - 40)];
            return 1;
            }
        }
    return 0;
    }

/* The last frame, out of the IOSurface the view renders into (which keeps it), top row first, as
 * 0xAARRGGBB -- ux_ak_gl_grab's read, into memory instead of a PNG file. */
int ux_ak_gl_read(void* peer, unsigned* out, int pw, int ph)
    {
    int i = ak_gl_find(peer);
    if (i < 0 || !g_glSurf[i])
        return 0;
    IOSurfaceRef s = g_glSurf[i];
    if ((int)g_ios.width(s) != pw || (int)g_ios.height(s) != ph)
        return 0;
    size_t stride = g_ios.rowBytes(s);
    g_ios.lock(s, 1u /* kIOSurfaceLockReadOnly */, NULL);
    const unsigned char* src = (const unsigned char*)g_ios.base(s);
    for (int y = 0; y < ph; y++)
        {
        const unsigned char* r = src + (size_t)(ph - 1 - y) * stride; /* bottom-up -> top-down */
        for (int x = 0; x < pw; x++)
            out[(size_t)y * pw + x] = ((unsigned)r[x * 4 + 3] << 24) | ((unsigned)r[x * 4 + 2] << 16) |
                                       ((unsigned)r[x * 4 + 1] << 8) | r[x * 4 + 0]; /* BGRA */
        }
    g_ios.unlock(s, 1u, NULL);
    return 1;
    }
int ux_ak_gl_backing(void* peer, int* out4)
    {
    int i = ak_gl_find(peer);
    if (i < 0 || !g_glView[i])
        return 0;
    NSRect b = [g_glView[i] bounds];
    float scale = [[g_glView[i] window] backingScaleFactor];
    if (scale <= 0)
        scale = 1;
    out4[0] = (int)b.size.width;
    out4[1] = (int)b.size.height;
    out4[2] = (int)(b.size.width * scale);
    out4[3] = (int)(b.size.height * scale);
    return 1;
    }

/* Draw the view that holds the tree -- the UXDrawView, which is where the GL surface
 * and the native label overlays live -- into a PNG.  `peer` is the same token the GL
 * calls take -- the neutral view, not the surface.
 *
 * The sibling of ux_ak_gl_grab and NOT a replacement for it: the front-buffer read
 * shows what the SURFACE got, and this shows what the toolkit's own view tree holds --
 * the 2D views, their text and their order.  The GL surface draws its software fallback
 * here (drawRect), because a composited surface is not part of the bitmap AppKit
 * renders, so this picture shows the overlay and not the map.  Two dumps on purpose:
 * which of the two holds what is the answer to where the drawing went.
 *
 * The window's own background is not painted by the toolkit, so the bitmap is filled
 * white first; without it the labels draw dark-on-black and the dump reads as empty. */
int ux_ak_gl_grab_window(void* peer, const char* path)
    {
    int i = ak_gl_find(peer);
    if (i < 0 || !g_glView[i])
        return 0;
    /* The WINDOW'S content view, so the picture holds everything: the toolkit's draw view (inside an
     * NSScrollView) AND any overlay surface, which lives on the content view ABOVE the scroll clip.
     * Grabbing only the draw view would miss the surface. */
    NSView* content = [g_glView[i] window] != nil ? [[g_glView[i] window] contentView] : [g_glView[i] superview];
    if (!content)
        return 0;
    NSRect b = [content bounds];
    int w = (int)b.size.width;
    int h = (int)b.size.height;
    if (w <= 0 || h <= 0)
        return 0;
    /* A window has a background the toolkit does not paint, so the bitmap starts as
     * the window's own colour.  Without this the labels draw dark-on-black and the
     * dump looks empty when it is not. */
    NSBitmapImageRep* rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
        pixelsWide:w pixelsHigh:h bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES
        isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:w * 4 bitsPerPixel:32];
    if (!rep)
        return 0;
    NSGraphicsContext* gctx = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    if (!gctx)
        return 0;
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:gctx];
    [[NSColor whiteColor] set];
    NSRectFill(b);
    /* displayRectIgnoringOpacity:inContext: draws the view and every subview into our
     * bitmap regardless of the backing.  The GL surface draws its FALLBACK here (an
     * empty drawRect in the harness), never its composited contents, which is the
     * point of taking both pictures. */
    [content displayRectIgnoringOpacity:b inContext:gctx];
    [NSGraphicsContext restoreGraphicsState];
    g_lastGrab = rep;
    NSData* png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    return (png && [png writeToFile:ak_ns(path) atomically:YES]) ? 1 : 0;
    }

/* The environment, for a harness that takes an input path (the real atlas) without a
 * path living in the source.  Returns "" for an unset name, never NULL. */
const char* ux_ak_env(const char* name)
    {
    const char* v = getenv(name);
    return v ? v : "";
    }

/* A file's size in bytes, or -1.  Paired with ux_ak_read_file so the caller allocates
 * (in xc's heap) and the shim only fills it, which keeps one allocator. */
int ux_ak_file_size(const char* path)
    {
    FILE* f = fopen(path, "rb");
    if (!f)
        return -1;
    if (fseek(f, 0, SEEK_END) != 0)
        {
        fclose(f);
        return -1;
        }
    long n = ftell(f);
    fclose(f);
    return (int)n;
    }

int ux_ak_read_file(const char* path, unsigned char* buf, int cap)
    {
    FILE* f = fopen(path, "rb");
    if (!f)
        return -1;
    size_t n = fread(buf, 1, (size_t)cap, f);
    fclose(f);
    return (int)n;
    }

void ux_ak_gl_destroy(void* peer)
    {
    int i = ak_gl_find(peer);
    if (i < 0)
        return;
    if (g_glCtx[i])
        {
        /* Current on the calling thread, per the contract: clearDrawable on a
         * context that is not current is how a GL client crashes on window close. */
        [g_glCtx[i] makeCurrentContext];
        ak_gl_free_offscreen(i); // the FBO, its texture and the IOSurface go with the context
        [g_glCtx[i] clearDrawable];
        [NSOpenGLContext clearCurrentContext];
        g_glCtx[i] = nil;
        }
    [g_glView[i] removeFromSuperview];
    /* Cleared IN PLACE and not compacted: the index is what an outstanding token
     * means, so shuffling entries down would silently point a live token at
     * somebody else's surface. */
    g_glPeer[i] = 0;
    g_glView[i] = nil;
    g_glPf[i] = nil;
    g_glWin[i] = 0;
    }

/* Every surface a window made goes with that window.  Called from the close path
 * BEFORE the window is dropped, so a context still has a drawable to be cleared
 * from. */
void ux_ak_gl_close(int handle)
    {
    for (int i = 0; i < g_glCount; i++)
        {
        if (g_glWin[i] == handle && g_glPeer[i] != 0)
            ux_ak_gl_destroy(g_glPeer[i]);
        }
    }

static int ak_handle_of_window(NSWindow* w);
/* The close box (or Cmd-W): the toolkit closes the window, not AppKit, so the app hears it and quits
 * only as it chooses (UXApplication.closeWindow: the last window, unless setQuitsWhenLastWindowCloses
 * says otherwise).  The close is handed over on the next pass of the run loop, outside AppKit's own
 * close handling, and AppKit is told no. */
static BOOL ak_windowShouldClose(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id sender)
    {
    int handle = ak_handle_of_window((NSWindow*)sender);
    if (handle <= 0 || !g_dispatch)
        return YES;
    dispatch_async(dispatch_get_main_queue(), ^{
      if (g_dispatch)
          g_dispatch(8, handle, 0, 0); /* UXEventClose, x = the window */
    });
    return NO;
    }
/* A window AppKit closes past the toolkit (one the toolkit did not make, or a close it did not see):
 * still the end of the app, as before. */
static void ak_windowWillClose(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id note)
    {
    g_quit = 1;
    ux_ak_stop();
    }
// Forward a resize into the toolkit (kind 9), tagged with the window handle, so the neutral layer
// reflows the tree + repositions native controls + notifies the app.  The new size is read back
// through ux_ak_content_geometry.  Deferred to the next run-loop cycle: at end-of-live-resize this is
// already the normal loop, so the reflow (which runs auto-layout via NSButton fittingSize, and the
// toolkit's own retain/weak bookkeeping) never executes inside AppKit's live-resize nested loop —
// doing so crashes deep in CoreGraphics / CoreAutoLayout.
static int ak_handle_of_window(NSWindow* w)
    {
    if (!w)
        return 0;
    for (int i = 1; i < UX_MAXW; i++)
        {
        if (g_win[i] == w)
            return i;
        }
    return 0;
    }
static void ak_schedule_resize(NSWindow* win)
    {
    if (!g_dispatch || !win)
        return;
    int handle = ak_handle_of_window(win);
    if (!handle)
        return;
    dispatch_async(dispatch_get_main_queue(), ^{
      if (g_win[handle] != win)
          return; // window went away meanwhile
      if (g_dispatch)
          g_dispatch(9, handle, 0, 0);
    });
    }
// A programmatic resize is reflowed on the next run-loop cycle.  A LIVE drag is reflowed as it
// happens, here, the way a Cocoa app lays out in windowDidResize: the toolkit and the app see the new
// content size at every step of the drag and the window repaints at that size, rather than showing
// white until the mouse comes up.  (Deferring it to the end of the drag dated from an old compiler's
// heap corruption, which crashed in CG and auto-layout here; the live-resize gate runs this path
// under guard malloc.)  windowDidEndLiveResize still sends the final size.
static void ak_windowDidResize(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id note)
    {
    NSWindow* win = [(NSNotification*)note object];
    if ([win inLiveResize])
        {
        int handle = ak_handle_of_window(win);
        if (g_dispatch && handle)
            g_dispatch(9, handle, 0, 0);
        return;
        }
    ak_schedule_resize(win);
    }
static void ak_windowDidEndLiveResize(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id note)
    {
    ak_schedule_resize([(NSNotification*)note object]);
    }
/* Sensitive text (UXTextField/UXTextView.setSensitive): shown, but none of the platform's text
 * services -- spelling, grammar, correction, completion, substitutions, link and data detection,
 * inline prediction (macOS 14), writing tools (macOS 15) -- and no undo of it.  A field is edited in
 * a field editor of its own, configured once, which the window's delegate hands out for sensitive
 * fields only (the shared one would carry the settings into every other field). */
static void ak_text_quiet(NSTextView* tv, BOOL on)
    {
    [tv setContinuousSpellCheckingEnabled:!on];
    [tv setGrammarCheckingEnabled:NO];
    [tv setAutomaticSpellingCorrectionEnabled:(on ? NO : [NSSpellChecker isAutomaticSpellingCorrectionEnabled])];
    [tv setAutomaticTextCompletionEnabled:(on ? NO : [NSSpellChecker isAutomaticTextCompletionEnabled])];
    [tv setAutomaticQuoteSubstitutionEnabled:(on ? NO : [NSSpellChecker isAutomaticQuoteSubstitutionEnabled])];
    [tv setAutomaticDashSubstitutionEnabled:(on ? NO : [NSSpellChecker isAutomaticDashSubstitutionEnabled])];
    [tv setAutomaticTextReplacementEnabled:(on ? NO : [NSSpellChecker isAutomaticTextReplacementEnabled])];
    [tv setAutomaticLinkDetectionEnabled:NO];
    [tv setAutomaticDataDetectionEnabled:NO];
    [tv setAllowsUndo:!on];
    if (on)
        [[tv undoManager] removeAllActionsWithTarget:[tv textStorage]];
    if (@available(macOS 14.0, *))
        [tv setInlinePredictionType:(on ? NSTextInputTraitTypeNo : NSTextInputTraitTypeDefault)];
    if (@available(macOS 15.0, *))
        [tv setWritingToolsBehavior:(on ? NSWritingToolsBehaviorNone : NSWritingToolsBehaviorDefault)];
    }
static NSHashTable* g_sensFields;   /* the sensitive NSTextFields (weak) */
static NSTextView* g_quietEditor;   /* their field editor */
static id ak_windowWillReturnFieldEditor(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id win, __unsafe_unretained id client)
    {
    if (!client || ![g_sensFields containsObject:client])
        return nil;   /* the window's own */
    if (!g_quietEditor)
        {
        g_quietEditor = [[NSTextView alloc] initWithFrame:NSZeroRect];
        [g_quietEditor setFieldEditor:YES];
        ak_text_quiet(g_quietEditor, YES);
        }
    return g_quietEditor;
    }
static id ak_win_delegate(void)
    {
    if (g_winDelegate)
        return g_winDelegate;
    Class c = objc_allocateClassPair([NSObject class], "UXWinDelegate", 0);
    class_addMethod(c, sel_registerName("windowWillReturnFieldEditor:toObject:"), (IMP)ak_windowWillReturnFieldEditor, "@@:@@");
    class_addMethod(c, sel_registerName("windowWillClose:"), (IMP)ak_windowWillClose, "v@:@");
    class_addMethod(c, sel_registerName("windowShouldClose:"), (IMP)ak_windowShouldClose, "B@:@");
    class_addMethod(c, sel_registerName("windowDidResize:"), (IMP)ak_windowDidResize, "v@:@");
    class_addMethod(c, sel_registerName("windowDidEndLiveResize:"), (IMP)ak_windowDidEndLiveResize, "v@:@");
    objc_registerClassPair(c);
    g_winDelegate = [[c alloc] init];
    return g_winDelegate;
    }

// The NSApplication delegate.  The toolkit decides whether the last window's going ends the app
// (UXApplication.setQuitsWhenLastWindowCloses), so AppKit never does; a click on the Dock icon is told
// to the app (UXApplicationShouldReopenNotification), which may show its main window again.
static id g_appDelegate = 0;
static void (*g_reopen_fn)(int visible) = NULL;
void ux_ak_set_reopen_hook(void* fn)
    {
    g_reopen_fn = (void (*)(int))fn;
    }
static BOOL ak_shouldTerminateAfterLastWindow(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id app)
    {
    return NO;
    }
static BOOL ak_shouldHandleReopen(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id app, BOOL visible)
    {
    if (g_reopen_fn)
        g_reopen_fn(visible ? 1 : 0);
    return YES;
    }
/* May the app end?  AppKit asks before it quits the app for the user (the Dock, Quit, Command-Q) or
 * for the session ending (log out, restart, shut down: the quit Apple event carries a 'why?'
 * attribute then).  The toolkit asks the app's delegate (uxAskQuit: 0 now, 1 cancel, 2 later); a
 * later answer is given by ux_ak_quit_reply.  No hook (a program that never set one): quit. */
static int (*g_quitask_fn)(int reason) = NULL;
void ux_ak_set_quit_hook(void* fn)
    {
    g_quitask_fn = (int (*)(int))fn;
    }
static int ak_quit_reason(void)
    {
    NSAppleEventDescriptor* ev = [[NSAppleEventManager sharedAppleEventManager] currentAppleEvent];
    if (ev && [ev eventClass] == kCoreEventClass && [ev eventID] == kAEQuitApplication)
        {
        NSAppleEventDescriptor* why = [ev attributeDescriptorForKeyword:'why?'];
        if (why && [why enumCodeValue] != 0)
            return 2; /* UX_QUIT_REASON_SESSION */
        }
    return 1; /* UX_QUIT_REASON_USER */
    }
static int g_quitReasonForTest = 0; /* tests: the reason to report in place of the Apple event's */
static NSUInteger ak_shouldTerminate(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id app)
    {
    if (!g_quitask_fn)
        return NSTerminateNow;
    int reason = g_quitReasonForTest ? g_quitReasonForTest : ak_quit_reason();
    int ans = g_quitask_fn(reason);
    return ans == 1 ? NSTerminateCancel : ans == 2 ? NSTerminateLater : NSTerminateNow;
    }
/* The answer to a NSTerminateLater (UXApplication.replyToQuit): yes ends the app, no keeps it. */
void ux_ak_quit_reply(int ok)
    {
    [NSApp replyToApplicationShouldTerminate:ok ? YES : NO];
    }
/* For tests: AppKit's question, as it asks the delegate (0 now, 1 cancel, 2 later). */
int ux_ak_test_should_terminate(int reason)
    {
    g_quitReasonForTest = reason;
    NSUInteger r = ak_shouldTerminate(nil, NULL, NSApp);
    g_quitReasonForTest = 0;
    return r == NSTerminateCancel ? 1 : r == NSTerminateLater ? 2 : 0;
    }
/* For tests: the Dock icon clicked, as AppKit asks the delegate. */
int ux_ak_test_reopen(int visible)
    {
    return ak_shouldHandleReopen(nil, NULL, NSApp, visible ? YES : NO) ? 1 : 0;
    }
/* For tests: a window's close box, as AppKit asks the delegate (1: AppKit may close it itself). */
int ux_ak_test_should_close(int handle)
    {
    if (handle <= 0 || handle >= UX_MAXW || !g_win[handle])
        return -1;
    return ak_windowShouldClose(nil, NULL, g_win[handle]) ? 1 : 0;
    }
static id ak_app_delegate(void)
    {
    if (g_appDelegate)
        return g_appDelegate;
    Class c = objc_allocateClassPair([NSObject class], "UXAppDelegate", 0);
    class_addMethod(c, sel_registerName("applicationShouldTerminateAfterLastWindowClosed:"),
                    (IMP)ak_shouldTerminateAfterLastWindow, "B@:@");
    class_addMethod(c, sel_registerName("applicationShouldHandleReopen:hasVisibleWindows:"), (IMP)ak_shouldHandleReopen, "B@:@B");
    class_addMethod(c, sel_registerName("applicationShouldTerminate:"), (IMP)ak_shouldTerminate, "Q@:@");
    objc_registerClassPair(c);
    g_appDelegate = [[c alloc] init];
    return g_appDelegate;
    }

static void ak_menu_action(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id sender)
    {
    int tag = (int)[(NSMenuItem*)sender tag];
    if (g_dispatch)
        g_dispatch(7, tag / 256, tag % 256, 0);
    }
static id ak_menu_target(void)
    {
    if (g_menuTarget)
        return g_menuTarget;
    Class c = objc_allocateClassPair([NSObject class], "UXMenuTarget", 0);
    class_addMethod(c, sel_registerName("xgMenu:"), (IMP)ak_menu_action, "v@:@");
    objc_registerClassPair(c);
    g_menuTarget = [[c alloc] init];
    return g_menuTarget;
    }

// ---- mode + the interactive loop ------------------------------------------------------------
void ux_ak_set_dispatch(void* fn)
    {
    g_dispatch = (ux_dispatch_fn)fn;
    }
int ux_ak_interactive(void)
    {
    return g_interactive;
    }
// Capture mode: headless (no window ever shown), but realizeTree builds the
// REAL NSControls anyway — cacheDisplayInRect renders an unshown hierarchy,
// controls included, which is what the portrait pipeline wants.  A separate
// switch because the headless TESTS assert the app-drawn fallback art.
static int g_capture = 0;
int ux_ak_capture(void)
    {
    return g_capture;
    }
/* Portraits (the docs' widget pictures, tools/capture): on a Retina screen the 1x headless frame
 * loses AppKit's half-point hairlines (a text field's bezel), so a portrait renders at the screen's
 * scale and is scaled down smoothly, as the screen shows it.  The gates keep the exact 1x frame. */
static int g_portrait = 0;
static NSBitmapImageRep* akPortraitRep(NSView* v, NSRect b);
void ux_ak_set_portrait(int on)
    {
    g_portrait = on;
    }
void ux_ak_set_capture(int on)
    {
    g_capture = on;
    }
void ux_ak_set_interactive(int on)
    {
    [NSApplication sharedApplication];
    g_interactive = on;
    if (on)
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
    }
void ux_ak_run(void)
    {
    [NSApp activateIgnoringOtherApps:YES];
    [NSApp run];
    }
// the close box was hit -> the neutral loop should end
int ux_ak_quit(void)
    {
    return g_quit;
    }
void ux_ak_stop(void)
    {
    [NSApp stop:nil];
    NSEvent* e = [NSEvent otherEventWithType:NSEventTypeApplicationDefined
                                    location:NSMakePoint(0, 0)
                               modifierFlags:0
                                   timestamp:0
                                windowNumber:0
                                     context:nil
                                     subtype:0
                                       data1:0
                                       data2:0];
    [NSApp postEvent:e atStart:YES];
    }
/* Auto-quit for the interactive demos: after `ms`, behave exactly as if the
 * close box had been hit -- set the quit flag and break [NSApp run] -- so a demo
 * can be run unattended (a CI sweep, a quick smoke check) without hanging.
 *
 * Deliberately NOT [NSApp terminate:], which ux_ak_quit_after_ms below does:
 * terminate kills the process where it stands, so the demo never returns
 * through its own shutdown, prints nothing on the way out, and any teardown
 * accounting (the memgate's native-object count) is skipped.  A demo that exits
 * differently when unattended is a demo that proves less than it appears to. */
void ux_ak_close_after_ms(int ms)
    {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)ms * 1000000),
                   dispatch_get_main_queue(), ^{
                     /* Dispatch a CLOSE (kind 8), do not merely stop [NSApp run].  Stopping
         * AppKit's loop leaves the NEUTRAL layer still running, so
         * UXApplication.run simply re-enters it and the demo hangs -- which it
         * did, intermittently, depending on whether a stray event happened to
         * arrive first.  Routing it as a close is what makes this identical to
         * the close box: the app stops, the loop unwinds for good. */
                     g_quit = 1;
                     if (g_dispatch)
                         g_dispatch(8, 0, 0, 0); /* UXEventClose, no window */
                     ux_ak_stop();
                   });
    }
void ux_ak_quit_after_ms(int ms)
    {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)ms * 1000000),
                   dispatch_get_main_queue(), ^{
                     [NSApp terminate:nil];
                   });
    }

/* The frame clock (UXViewDriver.setTurnHook).  An app asks to be called once per turn, and
 * INTERACTIVE AppKit is the case where the app cannot do the calling itself: [NSApp run]
 * owns the thread inside nextEvent, so nothing above the driver ever gets a turn unless the
 * driver provides one.  The turn is a repeating timer on the MAIN QUEUE -- the same
 * machinery ux_ak_close_after_ms uses, on the same thread the neutral loop would have used,
 * which is what makes the callback serialised with every other callback (no lock, no
 * queue) and OUTSIDE any draw (a timer fires between run-loop passes, never inside
 * drawRect).  fn == NULL, or a non-interactive run where the neutral loop does the calling,
 * clears it.  ms 0 means "every turn the loop has", which for a timer is the display rate. */
static void (*g_turn_fn)(void) = NULL;
static NSTimer* g_turn_timer = nil;
static id g_turn_link = nil; // a CADisplayLink (macOS 14 and later)
/* A display link stops while the display sleeps, or while the window is wholly covered, and the turn
 * is the app's whole clock -- its network polling and its logic, not only its frames.  So a timer at
 * the turn's own rate runs beside the link and calls the turn itself whenever the link has been quiet
 * for three of those intervals; while the link ticks it does nothing. */
static NSTimer* g_turn_backup = nil;
static CFAbsoluteTime g_link_last = 0;

/* The turn, paced by the DISPLAY.  An NSTimer fires when the run loop gets round to it, so the app's
 * frames landed 10-19 ms apart on a 60 Hz screen; a display link fires once per refresh of the
 * screen the window is on, and follows it to another screen at that one's rate.  It calls back on the
 * main run loop, and is added in the COMMON modes, so a live resize, a scroller drag and a menu do not
 * stop it (they run the loop in NSEventTrackingRunLoopMode).  It is used for a turn of 30 a second or
 * more (ms 0..33, held to at most 1000/ms a second); a slower turn keeps the timer, as does headless
 * running and a system before macOS 14. */
@interface UXTurnTarget : NSObject
@end
@implementation UXTurnTarget
- (void)tick:(id)link
    {
    (void)link;
    g_link_last = CFAbsoluteTimeGetCurrent();
    if (g_turn_fn)
        g_turn_fn();
    }
@end
static UXTurnTarget* g_turn_target = nil;
static int ak_turn_link(int ms)
    {
    if (ms > 33)
        return 0;
    NSView* v = nil;
    for (int h = 1; h < UX_MAXW && !v; h++)
        v = g_win[h] ? [g_win[h] contentView] : nil;
    if (@available(macOS 14.0, *))
        {
        if (!g_turn_target)
            g_turn_target = [UXTurnTarget new];
        CADisplayLink* l = v ? [v displayLinkWithTarget:g_turn_target selector:@selector(tick:)]
                             : [[NSScreen mainScreen] displayLinkWithTarget:g_turn_target selector:@selector(tick:)];
        if (!l)
            return 0;
        if (ms > 0)
            {
            float most = 1000.0f / (float)ms;
            CAFrameRateRange r = { 1.0f, most, most };
            l.preferredFrameRateRange = r;
            }
        [l addToRunLoop:[NSRunLoop currentRunLoop] forMode:NSRunLoopCommonModes];
        g_turn_link = l;
        return 1;
        }
    return 0;
    }
/* Test: the refresh rate of the screen the first window is on (60 where it cannot be read). */
int ux_ak_test_screen_hz(void)
    {
    NSScreen* sc = nil;
    for (int h = 1; h < UX_MAXW && !sc; h++)
        sc = g_win[h] ? [g_win[h] screen] : nil;
    if (!sc)
        sc = [NSScreen mainScreen];
    if (@available(macOS 12.0, *))
        return sc ? (int)sc.maximumFramesPerSecond : 60;
    return 60;
    }
/* Test: pause (1) or resume (0) the turn's display link, as a sleeping display or a covered window
 * stops it. */
void ux_ak_test_pause_turn_link(int on)
    {
    if (g_turn_link)
        ((CADisplayLink*)g_turn_link).paused = on ? YES : NO;
    }
/* Test: 1 when the turn is paced by the display link, 0 by the timer, -1 when there is none. */
int ux_ak_turn_paced_by_display(void)
    {
    return g_turn_link ? 1 : (g_turn_timer ? 0 : -1);
    }

void ux_ak_set_turn_hook(void* fn, int ms)
    {
    if (g_turn_timer != nil)
        {
        [g_turn_timer invalidate];
        g_turn_timer = nil;
        }
    if (g_turn_link != nil)
        {
        [(CADisplayLink*)g_turn_link invalidate];
        g_turn_link = nil;
        }
    if (g_turn_backup != nil)
        {
        [g_turn_backup invalidate];
        g_turn_backup = nil;
        }
    g_turn_fn = (void (*)(void))fn;
    if (g_turn_fn == NULL || !g_interactive)
        {
        return;
        }
    double secs = ms > 0 ? (double)ms / 1000.0 : (1.0 / 60.0);
    if (ak_turn_link(ms))
        {
        g_link_last = CFAbsoluteTimeGetCurrent();
        g_turn_backup = [NSTimer timerWithTimeInterval:secs
                                               repeats:YES
                                                 block:^(NSTimer* t) {
                                                   (void)t;
                                                   if (g_turn_fn && CFAbsoluteTimeGetCurrent() - g_link_last > 3.0 * secs)
                                                       g_turn_fn();
                                                 }];
        [[NSRunLoop currentRunLoop] addTimer:g_turn_backup forMode:NSRunLoopCommonModes];
        return;
        }
    // In the COMMON modes, not just the default one: a live resize, a scroller drag and a menu
    // tracking all run the loop in NSEventTrackingRunLoopMode, and a default-mode timer does not fire
    // there -- the app's turn (its redraw, its geometry check) stopped for the whole drag.
    g_turn_timer = [NSTimer timerWithTimeInterval:secs
                                          repeats:YES
                                            block:^(NSTimer* t) {
                                              (void)t;
                                              if (g_turn_fn)
                                                  {
                                                  g_turn_fn();
                                                  }
                                            }];
    [[NSRunLoop currentRunLoop] addTimer:g_turn_timer forMode:NSRunLoopCommonModes];
    }

/* ---- the live-resize probe (test only) ------------------------------------------------------
 * A real drag needs a hand on the mouse, but an ANIMATED resize is a live resize to AppKit
 * (inLiveResize is YES at every step, windowDidResize fires per step), and running the loop in
 * NSEventTrackingRunLoopMode is what the drag's tracking does between steps.  Off the current
 * callout (so the turn timer is free to fire): resize the content to w x h, animated, then run the
 * loop in the tracking mode for ms, then set done. */
static int g_liveProbeDone = 0;
void ux_ak_test_live_resize(int handle, int w, int h, int ms)
    {
    g_liveProbeDone = 0;
    dispatch_async(dispatch_get_main_queue(), ^{
      NSWindow* win = g_win[handle];
      if (win)
          {
          NSRect fr = [win frameRectForContentRect:NSMakeRect(0, 0, w, h)];
          NSRect cur = [win frame];
          fr.origin = NSMakePoint(cur.origin.x, NSMaxY(cur) - fr.size.height); // keep the top edge
          [win setFrame:fr display:YES animate:YES];
          NSDate* end = [NSDate dateWithTimeIntervalSinceNow:ms / 1000.0];
          while ([end timeIntervalSinceNow] > 0)
              [[NSRunLoop currentRunLoop] runMode:NSEventTrackingRunLoopMode beforeDate:end];
          }
      g_liveProbeDone = 1;
    });
    }
int ux_ak_test_live_done(void)
    {
    return g_liveProbeDone;
    }
int ux_ak_in_live_resize(int handle)
    {
    NSWindow* win = g_win[handle];
    return win && [win inLiveResize] ? 1 : 0;
    }

static void ak_default_menu(void);
/* The first web view's data store asks LaunchServices, once per process and on the main thread,
 * which applications open an https URL (WebKit's isFullWebBrowserOrRunningTest), and that can stall
 * in LaunchServices' sandbox check (#1571).  The same question, asked at launch on a background
 * queue, warms that path: on an M3 Max the first store took 1.3-1.5 ms on the main thread without
 * it and 0.6-0.7 ms with it (0.6-1.2 ms against 1.3-6.5 ms at load 70).  No main-thread time, and
 * no WebKit: an app that never shows a web view pays only the background query. */
static void ak_warm_launch_services(void)
    {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSWorkspace* ws = [NSWorkspace sharedWorkspace];
        if (![ws respondsToSelector:@selector(URLsForApplicationsToOpenURL:)])
            return;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            @autoreleasepool
                {
                (void)[ws URLsForApplicationsToOpenURL:[NSURL URLWithString:@"https://example.invalid/"]];
                }
        });
    });
    }
void ux_ak_boot(void)
    {
    [NSApplication sharedApplication];
    // finishLaunching BEFORE any window is created — in BOTH modes.  It is internally guarded to run
    // once (so [NSApp run] won't redo it), and it sets up NSApp's _openWindows table; creating the
    // main window before it corrupts that table -> the intermittent _openWindows hang/crash on the
    // next window added (e.g. an alert).  (The activation crash I once blamed on a double call was
    // actually the local autoreleasepool, since removed.)
    [NSApp finishLaunching];
    if (g_interactive)
        [NSApp setDelegate:ak_app_delegate()]; // quit when the last window closes
    if ([[NSApp mainMenu] numberOfItems] == 0)
        ak_default_menu(); // until the app sets its own (ux_ak_menu_set_main keeps an Edit menu in it)
    ak_view_class();
    ak_warm_launch_services();
    }

// ---- windows --------------------------------------------------------------------------------
/* The primary screen's top, in AppKit's bottom-left screen coordinates: the neutral y of 0 (a window's
 * place is given top-down across the whole desktop, from the screen with the menu bar). */
static CGFloat ak_primary_top(void)
    {
    NSScreen* s = [[NSScreen screens] firstObject];
    return s ? NSMaxY([s frame]) : 0;
    }
int ux_ak_window_create(int x, int y, int w, int h)
    {
    int handle = 0;
    for (int i = 1; i < UX_MAXW; i++)
        {
        if (g_win[i] == nil)
            {
            handle = i;
            break;
            }
        }
    if (!handle)
        return 0;
    NSWindow* win = [[NSWindow alloc]
        initWithContentRect:NSMakeRect(x, y, w, h)
                  styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable |
                             NSWindowStyleMaskResizable)
                    backing:NSBackingStoreBuffered
                      defer:NO];
    [win setReleasedWhenClosed:NO]; // ARC (g_win) owns the lifetime, not the close machinery
    /* the green button and View > Enter Full Screen take it into a full-screen space of its own */
    [win setCollectionBehavior:([win collectionBehavior] | NSWindowCollectionBehaviorFullScreenPrimary)];
    /* Tab and Shift-Tab move through the window's native controls in reading order (top to bottom, left
       to right; hidden ones skipped; buttons too when the system's Full Keyboard Access is on): AppKit
       works the loop out from where they are, again as they move. */
    [win setAutorecalculatesKeyViewLoop:YES];
    NSView* v = [[ak_view_class() alloc] initWithFrame:NSMakeRect(0, 0, w, h)];
    [v registerForDraggedTypes:@[ NSPasteboardTypeFileURL, AK_ROW_TYPE ]];
    // wrap in a real NSScrollView for native scrolling
    if (g_interactive)
        {
        NSScrollView* sv = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, w, h)];
        [sv setHasVerticalScroller:YES];
        [sv setHasHorizontalScroller:YES];
        [sv setAutohidesScrollers:YES];               // no bars until content exceeds the window
        [sv setScrollerStyle:NSScrollerStyleOverlay]; // float over content (no inset -> no feedback)
        [sv setBorderType:NSNoBorder];
        [sv setDrawsBackground:NO];
        [sv setDocumentView:v]; // v is the document view; NSScrollView clips + scrolls it
        // Fill the clip view and track it via AUTORESIZING, so AppKit tiles the document view during a
        // live window resize.  Hand-resizing it inside the resize transaction corrupts CoreGraphics'
        // display list (a crash in CA::Layer display).  A scrolling window drops this in content_size.
        [v setAutoresizingMask:(NSViewWidthSizable | NSViewHeightSizable)];
        [win setContentView:sv];
        g_scroll[handle] = sv;
        }
    else
        {
        [win setContentView:v]; // headless: draw straight into v (offscreen), no scrolling
        }
    g_win[handle] = win;
    g_view[handle] = v;
    g_winReqX[handle] = x;
    g_winReqY[handle] = y; // remember the requested top-left for window_open
    g_native++;
    return handle;
    }
void ux_ak_window_set_content(int handle, void* fn, void* ud)
    {
    g_contentFn[handle] = (ux_content_fn)fn;
    g_contentUd[handle] = ud;
    }
// The window's current top-left in neutral (top-left-origin) screen coords — for verifying placement.
void ux_ak_window_topleft(int handle, int* x, int* y)
    {
    *x = -1;
    *y = -1;
    if (handle < 0 || handle >= UX_MAXW)
        return;
    NSWindow* win = g_win[handle];
    if (!win)
        return;
    NSScreen* scr = [win screen] ? [win screen] : [NSScreen mainScreen];
    if (!scr)
        return;
    NSRect f = [win frame];
    CGFloat top = scr.frame.origin.y + scr.frame.size.height;
    *x = (int)f.origin.x;
    *y = (int)(top - (f.origin.y + f.size.height));
    }
/* A sheet: the window opens attached to its parent's title bar, and closes off it. */
static int g_sheetParent[UX_MAXW];
/* Popovers (UXWindow.openPopover): the window's content shown in a transient NSPopover pointing at a rect
 * in the parent's content.  AppKit closes it on a click outside or Esc; the delegate then reports the
 * window closed (the hook: a UXEventClose for its handle).  A close from code closes it quietly. */
static NSPopover* g_pop[UX_MAXW];
static NSView* g_popContent[UX_MAXW]; /* the window's content, hosted in its popover */
static int g_popParent[UX_MAXW];
static NSRect g_popAnchor[UX_MAXW];
static int g_popEdge[UX_MAXW];
static void (*g_popClosed)(int handle);
static id g_popDelegate;
void ux_ak_set_popover_hook(void* fn)
    {
    g_popClosed = (void (*)(int))fn;
    }
void ux_ak_window_make_popover(int handle, int parent, int x, int y, int w, int h, int edge)
    {
    if (handle <= 0 || handle >= UX_MAXW || parent <= 0 || parent >= UX_MAXW)
        return;
    g_popParent[handle] = parent;
    g_popAnchor[handle] = NSMakeRect(x, y, w > 0 ? w : 1, h > 0 ? h : 1);
    g_popEdge[handle] = edge;
    }
static void ak_popoverDidClose(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id note)
    {
    NSPopover* p = [(NSNotification*)note object];
    for (int i = 1; i < UX_MAXW; i++)
        if (g_pop[i] == p)
            {
            g_pop[i] = nil; /* the user's close: the toolkit closes the window */
            if (g_popClosed)
                g_popClosed(i);
            return;
            }
    }
static id ak_pop_delegate(void)
    {
    if (g_popDelegate)
        return g_popDelegate;
    Class c = objc_allocateClassPair([NSObject class], "UXPopoverDelegate", 0);
    class_addMethod(c, sel_registerName("popoverDidClose:"), (IMP)ak_popoverDidClose, "v@:@");
    objc_registerClassPair(c);
    g_popDelegate = [[c alloc] init];
    return g_popDelegate;
    }
/* the window's content into a popover over its parent (from ux_ak_window_open) */
static BOOL ak_open_popover(int handle)
    {
    int p = g_popParent[handle];
    /* an offscreen render (capture) shows nothing on screen: the content stays in its window */
    if (g_capture || !p || !g_win[p] || !g_view[p] || !g_win[handle])
        return NO;
    NSView* content = [g_win[handle] contentView];
    NSSize size = [content frame].size;
    [g_win[handle] setContentView:[[NSView alloc] initWithFrame:NSMakeRect(0, 0, size.width, size.height)]];
    NSViewController* vc = [[NSViewController alloc] init];
    [vc setView:content];
    NSPopover* pop = [[NSPopover alloc] init];
    [pop setContentViewController:vc];
    [pop setContentSize:size];
    [pop setBehavior:NSPopoverBehaviorTransient];
    [pop setAnimates:NO];
    [pop setDelegate:ak_pop_delegate()];
    g_pop[handle] = pop;
    g_popContent[handle] = content;
    /* the parent's view is flipped (top-down), so its MaxY edge is the one at the bottom on screen */
    int e = g_popEdge[handle];
    NSRectEdge edge = e == 1 ? NSRectEdgeMinY : e == 2 ? NSRectEdgeMinX : e == 3 ? NSRectEdgeMaxX : NSRectEdgeMaxY;
    [pop showRelativeToRect:g_popAnchor[handle] ofView:g_view[p] preferredEdge:edge];
    [[content window] makeFirstResponder:g_view[handle]];
    return YES;
    }
/* For tests: whether a window's popover shows (0: none), and a close as the user's (outside click, Esc). */
int ux_ak_test_popover_shown(int handle)
    {
    return handle > 0 && handle < UX_MAXW && g_pop[handle] && [g_pop[handle] isShown] ? 1 : 0;
    }
void ux_ak_test_popover_dismiss(int handle)
    {
    if (handle > 0 && handle < UX_MAXW && g_pop[handle])
        [g_pop[handle] performClose:nil];
    }
/* For tests: the popover's frame on screen and its anchor's, top-down (0 when not shown). */
int ux_ak_test_popover_frames(int handle, int* px, int* py, int* ax, int* ay)
    {
    if (handle <= 0 || handle >= UX_MAXW || !g_pop[handle] || ![g_pop[handle] isShown])
        return 0;
    NSWindow* pw = [[[g_pop[handle] contentViewController] view] window];
    int p = g_popParent[handle];
    NSRect a = [g_view[p] convertRect:g_popAnchor[handle] toView:nil];
    a = [g_win[p] convertRectToScreen:a];
    NSScreen* scr = [g_win[p] screen] ? [g_win[p] screen] : [NSScreen mainScreen];
    CGFloat top = scr.frame.origin.y + scr.frame.size.height;
    *px = (int)pw.frame.origin.x;
    *py = (int)(top - (pw.frame.origin.y + pw.frame.size.height));
    *ax = (int)a.origin.x;
    *ay = (int)(top - (a.origin.y + a.size.height));
    return 1;
    }
void ux_ak_window_make_sheet(int handle, int parent)
    {
    if (handle > 0 && handle < UX_MAXW && parent > 0 && parent < UX_MAXW)
        g_sheetParent[handle] = parent;
    }
/* Tests: the window a sheet is attached to, as AppKit has it (0 for none). */
/* For tests: a window's content size and its top-left in neutral (top-down) screen coords. */
int ux_ak_test_window_frame(int handle, int* x, int* y, int* w, int* h)
    {
    if (handle <= 0 || handle >= UX_MAXW || !g_win[handle])
        return 0;
    NSWindow* win = g_win[handle];
    NSRect cr = [win contentRectForFrameRect:[win frame]];
    NSScreen* scr = [win screen] ? [win screen] : [NSScreen mainScreen];
    CGFloat top = scr ? scr.frame.origin.y + scr.frame.size.height : NSMaxY([win frame]);
    *x = (int)NSMinX([win frame]);
    *y = (int)(top - NSMaxY([win frame]));
    *w = (int)NSWidth(cr);
    *h = (int)NSHeight(cr);
    return 1;
    }
int ux_ak_test_window_sheet_parent(int handle)
    {
    if (handle <= 0 || handle >= UX_MAXW || !g_win[handle])
        return 0;
    NSWindow* p = [g_win[handle] sheetParent];
    for (int i = 1; i < UX_MAXW; i++)
        if (p && g_win[i] == p)
            return i;
    return 0;
    }
int ux_ak_test_window_has_sheet(int handle)
    {
    return handle > 0 && handle < UX_MAXW && g_win[handle] && [g_win[handle] attachedSheet] ? 1 : 0;
    }
void ux_ak_window_open(int handle)
    {
    if (!g_interactive)
        return;
    NSWindow* win = g_win[handle];
    if (!win)
        return;
    [win setDelegate:ak_win_delegate()];
    int sp = g_sheetParent[handle];
    if (sp && g_win[sp])
        {
        [g_win[sp] beginSheet:win completionHandler:nil];
        [win makeFirstResponder:g_view[handle]];
        return;
        }
    if (g_popParent[handle] && ak_open_popover(handle))
        return;
    // Honour the requested position instead of centring every window.  Neutral coords are top-left
    // origin (like GEM/Win32) on the whole desktop: x as AppKit's, y down from the primary screen's top
    // (AppKit's are bottom-left), so a window can be put on any display.
    [win setFrameTopLeftPoint:NSMakePoint(g_winReqX[handle], ak_primary_top() - g_winReqY[handle])];
    [win makeKeyAndOrderFront:nil];
    [win makeFirstResponder:g_view[handle]];
    }
// ---- screensaver cover (UXScreenSaver) ------------------------------------------------------
/* A borderless window that CAN become key and is never constrained to the screen: at
 * NSScreenSaverWindowLevel (1000) it sits above the menu bar and the Dock, one per display. */
@interface AKCoverWindow : NSWindow
@end
@implementation AKCoverWindow
- (BOOL)canBecomeKeyWindow { return YES; }
- (BOOL)canBecomeMainWindow { return YES; }
- (NSRect)constrainFrameRect:(NSRect)rect toScreen:(NSScreen*)screen { (void)screen; return rect; }
@end
static int g_cover[UX_MAXW];          /* 1: a cover window */
static int g_coverDisplay[UX_MAXW];   /* the display it covers (index into [NSScreen screens]) */
static int g_coverHid[UX_MAXW];       /* the pointer was hidden for this cover window */
static int g_coverCount = 0;          /* cover windows open (interactive) */
static id g_coverMonitor = nil;       /* the local key monitor while a cover is up */
/* While a cover is up, keys go to it BEFORE the main menu's key equivalents (Command-Q, Command-W):
 * the monitor takes each key down, hands it to the toolkit as a KeyDown (the cover's input filter
 * dismisses it) and swallows it. */
static void ak_cover_monitor_sync(void)
    {
    if (g_coverCount > 0 && !g_coverMonitor)
        {
        g_coverMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown
                                                               handler:^NSEvent*(NSEvent* ev) {
            if (g_coverCount > 0 && g_dispatch)
                {
                g_evMods = ak_mods_of(ev);
                g_dispatch(4, 0, 0, ak_key_code(ev));
                return nil;
                }
            return ev;
        }];
        }
    else if (g_coverCount <= 0 && g_coverMonitor)
        {
        [NSEvent removeMonitor:g_coverMonitor];
        g_coverMonitor = nil;
        }
    }
static NSScreen* ak_cover_screen(int display)
    {
    NSArray<NSScreen*>* ss = [NSScreen screens];
    if (display >= 0 && display < (int)[ss count])
        return [ss objectAtIndex:(NSUInteger)display];
    return [NSScreen mainScreen];
    }
static CGDirectDisplayID ak_screen_display(NSScreen* scr)
    {
    NSNumber* num = scr ? [[scr deviceDescription] objectForKey:@"NSScreenNumber"] : nil;
    return num ? (CGDirectDisplayID)[num unsignedIntValue] : kCGDirectMainDisplay;
    }
/* The displays, for UXApplication.displays: 5 i32s each — x, y, w, h in the toolkit's top-left
 * coordinates (y down from the primary screen's top) and primary (1 for the screen with the menu bar). */
int ux_ak_display_list(int* out, int cap)
    {
    NSArray<NSScreen*>* ss = [NSScreen screens];
    if (!ss)
        return 0;
    CGFloat top = ak_primary_top();
    int n = (int)[ss count];
    for (int i = 0; i < n && i < cap && out; i++)
        {
        NSRect f = [[ss objectAtIndex:(NSUInteger)i] frame];
        out[i * 5 + 0] = (int)f.origin.x;
        out[i * 5 + 1] = (int)(top - NSMaxY(f));
        out[i * 5 + 2] = (int)f.size.width;
        out[i * 5 + 3] = (int)f.size.height;
        out[i * 5 + 4] = i == 0 ? 1 : 0;
        }
    return n;
    }
int ux_ak_window_create_cover(int x, int y, int w, int h, int display)
    {
    int handle = 0;
    for (int i = 1; i < UX_MAXW; i++)
        {
        if (g_win[i] == nil)
            {
            handle = i;
            break;
            }
        }
    if (!handle)
        return 0;
    NSScreen* scr = ak_cover_screen(display);
    NSRect f = scr ? [scr frame] : NSMakeRect(x, ak_primary_top() - y - h, w, h);
    AKCoverWindow* win = [[AKCoverWindow alloc] initWithContentRect:f
                                                          styleMask:NSWindowStyleMaskBorderless
                                                            backing:NSBackingStoreBuffered
                                                              defer:NO];
    [win setReleasedWhenClosed:NO];
    [win setLevel:NSScreenSaverWindowLevel];
    [win setCollectionBehavior:(NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary |
                                NSWindowCollectionBehaviorStationary)];
    [win setHasShadow:NO];
    [win setBackgroundColor:[NSColor blackColor]];
    [win setAcceptsMouseMovedEvents:YES];
    NSView* v = [[ak_view_class() alloc] initWithFrame:NSMakeRect(0, 0, f.size.width, f.size.height)];
    [v setAutoresizingMask:(NSViewWidthSizable | NSViewHeightSizable)];
    [win setContentView:v];
    g_win[handle] = win;
    g_view[handle] = v;
    g_winReqX[handle] = x;
    g_winReqY[handle] = y;
    g_cover[handle] = 1;
    g_coverDisplay[handle] = display;
    g_coverHid[handle] = 0;
    g_native++;
    return handle;
    }
void ux_ak_window_open_cover(int handle)
    {
    if (handle <= 0 || handle >= UX_MAXW || !g_win[handle] || !g_cover[handle])
        return;
    if (!g_interactive)
        return;
    NSWindow* win = g_win[handle];
    NSScreen* scr = ak_cover_screen(g_coverDisplay[handle]);
    if (scr)
        [win setFrame:[scr frame] display:YES];
    [win makeFirstResponder:g_view[handle]];
    [NSApp activateIgnoringOtherApps:YES];
    [win makeKeyAndOrderFront:nil];
    [win orderFrontRegardless];
    if (scr)
        {
        CGDisplayHideCursor(ak_screen_display(scr));
        g_coverHid[handle] = 1;
        }
    g_coverCount++;
    ak_cover_monitor_sync();
    }
/* For tests: 1 when the handle is a cover window, 0 otherwise. */
int ux_ak_window_test_cover(int handle)
    {
    return handle > 0 && handle < UX_MAXW && g_cover[handle] ? 1 : 0;
    }
/* The system's idle time in seconds (no input on the session: the combined state counts every
 * event in the user's session, focused or not), or -1 if CoreGraphics cannot say. */
int64_t ux_ak_idle_seconds(void)
    {
    CFTimeInterval s = CGEventSourceSecondsSinceLastEventType(kCGEventSourceStateCombinedSessionState, kCGAnyInputEventType);
    if (s < 0)
        return -1;
    return (int64_t)s;
    }
// ---- the macOS .saver bridge (UXScreenSaverHost.bridge) ------------------------------------------
/* The system's screen saver is its own sandboxed process (legacyScreenSaver) loading the .saver
 * bundle we build with tools/build_saver.sh: a ScreenSaverView (UXSaverView.m) that cannot run the
 * app's code or talk XPC to it (only the network client/server entitlements are granted, which
 * allow loopback TCP).  So the running app serves its content view to that view over a loopback
 * socket: the view asks for a frame at its pixel size ("UXS1", width, height: three little-endian
 * 32-bit words) and the app answers with "UXF1", width, height and width*height RGBA bytes (row 0
 * the top; 0x0 for black).  The socket listens on 127.0.0.1 on an ephemeral port advertised in
 * ~/Library/Application Support/UXKit/ScreenSaver/<ident>.bridge ("127.0.0.1:<port>\n", readable by
 * the sandboxed view, which may read any file); the view retries while no app serves.  All calls
 * are on the main thread. */
static int g_bridgeListen = -1;         /* the listening socket, or -1 */
static int g_bridgeClient = -1;         /* the connected view, or -1 */
static char g_bridgePath[1100];         /* the advertisement file, "" when not listening */
static unsigned char g_bridgeReq[12];   /* request bytes received so far */
static int g_bridgeReqLen = 0;
static int ak_bridge_sendall(int fd, const void* buf, size_t n)
    {
    const unsigned char* p = (const unsigned char*)buf;
    while (n > 0)
        {
        ssize_t k = send(fd, p, n, 0);
        if (k < 0 && errno == EINTR)
            continue;
        if (k <= 0)
            return 0;
        p += k;
        n -= (size_t)k;
        }
    return 1;
    }
static void ak_bridge_drop_client(void)
    {
    if (g_bridgeClient >= 0)
        close(g_bridgeClient);
    g_bridgeClient = -1;
    g_bridgeReqLen = 0;
    }
static int ak_mkdir_p(const char* path)
    {
    char tmp[1100];
    snprintf(tmp, sizeof tmp, "%s", path);
    size_t n = strlen(tmp);
    while (n > 1 && tmp[n - 1] == '/')
        tmp[--n] = 0;
    for (char* p = tmp + 1; *p; p++)
        {
        if (*p == '/')
            {
            *p = 0;
            int ok = mkdir(tmp, 0755) == 0 || errno == EEXIST;
            *p = '/';
            if (!ok)
                return 0;
            }
        }
    return mkdir(tmp, 0755) == 0 || errno == EEXIST;
    }
void ux_ak_bridge_close(void);
/* Start serving ident's content: listen on a loopback port and write the bridge file.  1 ok, 0 no. */
int ux_ak_bridge_open(const char* ident)
    {
    if (g_bridgeListen >= 0 || g_bridgeClient >= 0)
        ux_ak_bridge_close();
    if (!ident || !ident[0] || strchr(ident, '/') || strstr(ident, ".."))
        return 0;
    const char* home = getenv("HOME");
    if (!home || !home[0])
        return 0;
    char dir[1024];
    snprintf(dir, sizeof dir, "%s/Library/Application Support/UXKit/ScreenSaver", home);
    if (!ak_mkdir_p(dir))
        return 0;
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0)
        return 0;
    int one = 1;
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, sizeof one);
    struct sockaddr_in a;
    memset(&a, 0, sizeof a);
    a.sin_family = AF_INET;
    a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    a.sin_port = 0;
    if (bind(fd, (struct sockaddr*)&a, sizeof a) != 0 || listen(fd, 4) != 0)
        {
        close(fd);
        return 0;
        }
    socklen_t alen = sizeof a;
    if (getsockname(fd, (struct sockaddr*)&a, &alen) != 0)
        {
        close(fd);
        return 0;
        }
    int port = ntohs(a.sin_port);
    fcntl(fd, F_SETFL, fcntl(fd, F_GETFL, 0) | O_NONBLOCK);
    char path[1100], tmp[1200];
    snprintf(path, sizeof path, "%s/%s.bridge", dir, ident);
    snprintf(tmp, sizeof tmp, "%s.tmp.%d", path, (int)getpid());
    FILE* f = fopen(tmp, "w");
    if (!f)
        {
        close(fd);
        return 0;
        }
    fprintf(f, "127.0.0.1:%d\n", port);
    fclose(f);
    if (rename(tmp, path) != 0)
        {
        unlink(tmp);
        close(fd);
        return 0;
        }
    snprintf(g_bridgePath, sizeof g_bridgePath, "%s", path);
    g_bridgeListen = fd;
    g_bridgeClient = -1;
    g_bridgeReqLen = 0;
    return 1;
    }
/* Stop serving: close the sockets and remove the bridge file. */
void ux_ak_bridge_close(void)
    {
    ak_bridge_drop_client();
    if (g_bridgeListen >= 0)
        close(g_bridgeListen);
    g_bridgeListen = -1;
    if (g_bridgePath[0])
        unlink(g_bridgePath);
    g_bridgePath[0] = 0;
    }
/* The bridge file's path while serving, else "". */
const char* ux_ak_bridge_path(void)
    {
    return g_bridgePath;
    }
/* Accept the view if it is connecting and collect its request: 1 and the size it asked for when a
 * complete "UXS1" request is in (consumed), 0 when there is none yet, -1 when not listening.  Never
 * blocks. */
int ux_ak_bridge_poll(int* w, int* h)
    {
    if (g_bridgeListen < 0)
        return -1;
    int c;
    while ((c = accept(g_bridgeListen, NULL, NULL)) >= 0)
        {
        if (g_bridgeClient >= 0)
            close(g_bridgeClient); /* a reconnecting view replaces the old one */
        int one = 1;
        setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof one);
        struct timeval tv;
        tv.tv_sec = 1;
        tv.tv_usec = 0;
        setsockopt(c, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof tv);
        g_bridgeClient = c;
        g_bridgeReqLen = 0;
        break; /* one view at a time; the rest wait in the backlog */
        }
    if (g_bridgeClient < 0)
        return 0;
    while (g_bridgeReqLen < 12)
        {
        ssize_t k = recv(g_bridgeClient, g_bridgeReq + g_bridgeReqLen, (size_t)(12 - g_bridgeReqLen), MSG_DONTWAIT);
        if (k > 0)
            {
            g_bridgeReqLen += (int)k;
            continue;
            }
        if (k == 0)
            {
            ak_bridge_drop_client();
            return 0;
            }
        if (errno == EINTR)
            continue;
        if (errno == EAGAIN || errno == EWOULDBLOCK)
            return 0;
        ak_bridge_drop_client();
        return 0;
        }
    if (memcmp(g_bridgeReq, "UXS1", 4) != 0)
        {
        ak_bridge_drop_client();
        return 0;
        }
    unsigned ww = (unsigned)g_bridgeReq[4] | ((unsigned)g_bridgeReq[5] << 8) | ((unsigned)g_bridgeReq[6] << 16) | ((unsigned)g_bridgeReq[7] << 24);
    unsigned hh = (unsigned)g_bridgeReq[8] | ((unsigned)g_bridgeReq[9] << 8) | ((unsigned)g_bridgeReq[10] << 16) | ((unsigned)g_bridgeReq[11] << 24);
    g_bridgeReqLen = 0;
    if (ww > 16384 || hh > 16384)
        return 0;
    *w = (int)ww;
    *h = (int)hh;
    return 1;
    }
/* Answer the view's request with px (0x00RRGGBB words, row 0 the top), or with black when px is NULL
 * or w/h are not positive.  1 sent, 0 no view or the send failed (the view is dropped then). */
int ux_ak_bridge_frame(const unsigned* px, int w, int h)
    {
    if (g_bridgeClient < 0)
        return 0;
    unsigned char* out;
    int use = px != NULL && w > 0 && h > 0;
    size_t np = use ? (size_t)w * (size_t)h : 0;
    if (np > (size_t)16384 * (size_t)16384)
        use = 0;
    if (!use)
        {
        w = 0;
        h = 0;
        }
    size_t n = 12 + np * 4;
    out = (unsigned char*)malloc(n);
    if (!out)
        return 0;
    memcpy(out, "UXF1", 4);
    out[4] = (unsigned char)(w & 255);
    out[5] = (unsigned char)((w >> 8) & 255);
    out[6] = (unsigned char)((w >> 16) & 255);
    out[7] = (unsigned char)((w >> 24) & 255);
    out[8] = (unsigned char)(h & 255);
    out[9] = (unsigned char)((h >> 8) & 255);
    out[10] = (unsigned char)((h >> 16) & 255);
    out[11] = (unsigned char)((h >> 24) & 255);
    unsigned char* q = out + 12;
    for (size_t i = 0; i < np; i++)
        {
        unsigned v = px[i];
        q[0] = (unsigned char)((v >> 16) & 255);
        q[1] = (unsigned char)((v >> 8) & 255);
        q[2] = (unsigned char)(v & 255);
        q[3] = (unsigned char)((v >> 24) & 255);
        q += 4;
        }
    int ok = ak_bridge_sendall(g_bridgeClient, out, n);
    free(out);
    if (!ok)
        {
        ak_bridge_drop_client();
        return 0;
        }
    return 1;
    }
// Raise an already-open window to the front and make it key (a Windows-menu pick).
/* UXWindow.hide/show: off the screen and back, keeping the window and all it holds.  Recorded too, so
 * a test in capture mode (where no window is ever on the screen) can read what the app asked for. */
static unsigned char g_winHidden[UX_MAXW];
void ux_ak_window_set_visible(int handle, int on)
    {
    if (handle <= 0 || handle >= UX_MAXW || !g_win[handle])
        return;
    g_winHidden[handle] = on ? 0 : 1;
    if (!g_interactive)
        return;
    if (on)
        [g_win[handle] makeKeyAndOrderFront:nil];
    else
        [g_win[handle] orderOut:nil];
    }
/* For tests: 1 when the window is on the screen (in capture mode: not hidden by the app), 0 when not,
 * -1 when there is no such window. */
int ux_ak_test_window_visible(int handle)
    {
    if (handle <= 0 || handle >= UX_MAXW || !g_win[handle])
        return -1;
    if (!g_interactive)
        return g_winHidden[handle] ? 0 : 1;
    return [g_win[handle] isVisible] ? 1 : 0;
    }
/* UXWindow.minimize/zoom/restore: 0 normal, 1 minimised (miniaturised), 2 zoomed.  In capture mode there
   is no real window to change, so the state asked for is kept and read back as it was set. */
static int g_winState[UX_MAXW];
void ux_ak_window_set_state(int handle, int state)
    {
    if (handle <= 0 || handle >= UX_MAXW || !g_win[handle])
        return;
    g_winState[handle] = state;
    if (!g_interactive)
        return;
    NSWindow* win = g_win[handle];
    if (state == 1)
        {
        [win miniaturize:nil];
        return;
        }
    if ([win isMiniaturized])
        [win deminiaturize:nil];
    if ((state == 2) != (BOOL)[win isZoomed])
        [win zoom:nil];
    }
int ux_ak_window_state(int handle)
    {
    if (handle <= 0 || handle >= UX_MAXW || !g_win[handle])
        return 0;
    if (!g_interactive)
        return g_winState[handle];
    NSWindow* win = g_win[handle];
    if ([win isMiniaturized])
        return 1;
    return [win isZoomed] ? 2 : 0;
    }
/* UXWindow.setFullScreen: macOS's own full-screen space (toggleFullScreen:, animated, so the state reads
   true once the window is there); in capture mode, with no real window, the state asked for is kept. */
static int g_winFS[UX_MAXW];
void ux_ak_window_set_fullscreen(int handle, int on)
    {
    if (handle <= 0 || handle >= UX_MAXW || !g_win[handle])
        return;
    g_winFS[handle] = on;
    if (!g_interactive)
        return;
    NSWindow* win = g_win[handle];
    [win setCollectionBehavior:([win collectionBehavior] | NSWindowCollectionBehaviorFullScreenPrimary)];
    BOOL is = ([win styleMask] & NSWindowStyleMaskFullScreen) != 0;
    if (is != (on ? YES : NO))
        [win toggleFullScreen:nil];
    }
int ux_ak_window_fullscreen(int handle)
    {
    if (handle <= 0 || handle >= UX_MAXW || !g_win[handle])
        return 0;
    if (!g_interactive)
        return g_winFS[handle];
    return ([g_win[handle] styleMask] & NSWindowStyleMaskFullScreen) != 0 ? 1 : 0;
    }
/* UXWindow.setToolbarVisible: the window's NSToolbar shown or hidden (1 when it has one, 0: none, so the
   toolbar is a view in the content); and whether it shows (-1: no NSToolbar).  AppKit on its own keeps the
   content's size and shrinks or grows the window by the toolbar; Mail keeps the window where it is and
   lets the content take the toolbar's room, so the frame is put back after. */
int ux_ak_window_set_toolbar_visible(int handle, int on)
    {
    if (handle <= 0 || handle >= UX_MAXW || !g_win[handle] || ![g_win[handle] toolbar])
        return 0;
    NSWindow* win = g_win[handle];
    if ([[win toolbar] isVisible] == (on ? YES : NO))
        return 1;
    NSRect f = [win frame];
    [[win toolbar] setVisible:(on ? YES : NO)];
    if (!([win styleMask] & NSWindowStyleMaskFullScreen))
        [win setFrame:f display:YES];
    return 1;
    }
int ux_ak_window_toolbar_visible(int handle)
    {
    if (handle <= 0 || handle >= UX_MAXW || !g_win[handle] || ![g_win[handle] toolbar])
        return -1;
    return [[g_win[handle] toolbar] isVisible] ? 1 : 0;
    }
/* UXWindow.setPrivate: left out of screenshots and shared screens (NSWindowSharingNone), or in them as
 * any window (NSWindowSharingReadOnly, the default).  1: done.  A window that has been on screen while
 * left out stays left out (macOS 15 keeps NSWindowSharingNone however it is set afterwards, shown or
 * hidden): read back, so that case answers 0. */
int ux_ak_window_set_private(int handle, int on)
    {
    if (handle <= 0 || handle >= UX_MAXW || !g_win[handle])
        return 0;
    NSWindowSharingType want = on ? NSWindowSharingNone : NSWindowSharingReadOnly;
    [g_win[handle] setSharingType:want];
    return [g_win[handle] sharingType] == want ? 1 : 0;
    }
/* For tests: 1 left out of pictures, 0 in them, -1 no window. */
int ux_ak_window_test_private(int handle)
    {
    if (handle <= 0 || handle >= UX_MAXW || !g_win[handle])
        return -1;
    return [g_win[handle] sharingType] == NSWindowSharingNone ? 1 : 0;
    }
void ux_ak_window_front(int handle)
    {
    if (!g_interactive)
        return;
    NSWindow* win = g_win[handle];
    if (!win)
        return;
    [NSApp activateIgnoringOtherApps:YES];
    [win makeKeyAndOrderFront:nil];
    }
static void ak_forget_controls(int handle);
void ux_ak_window_close(int handle)
    {
    if (!g_win[handle])
        return;
    ux_ak_focus_proxies_drop(handle); /* its drawn views' focus proxies go with it */
    /* Before the window goes: a live context needs a drawable to be cleared from,
     * and after this line there is not one. */
    ux_ak_gl_close(handle);
    if (g_pop[handle])
        {
        NSPopover* p = g_pop[handle];
        g_pop[handle] = nil; /* closed from code: quietly, no close reported back */
        [p close];
        }
    g_popContent[handle] = nil;
    g_popParent[handle] = 0;
    int sp = g_sheetParent[handle];
    g_sheetParent[handle] = 0;
    if (sp && g_win[sp] && [g_win[handle] sheetParent] == g_win[sp])
        [g_win[sp] endSheet:g_win[handle]];
    if (g_cover[handle])
        {
        if (g_coverHid[handle])
            {
            CGDisplayShowCursor(ak_screen_display(ak_cover_screen(g_coverDisplay[handle])));
            g_coverHid[handle] = 0;
            }
        g_cover[handle] = 0;
        if (g_coverCount > 0)
            g_coverCount--;
        ak_cover_monitor_sync();
        }
    /* the toolkit's own close (a sheet done, a window the app closes): not the user's close box, which
       the delegate's windowWillClose: takes as the app quitting -- the toolkit decides that itself */
    [g_win[handle] setDelegate:nil];
    [g_win[handle] close];
    g_win[handle] = nil;
    g_view[handle] = nil;
    g_scroll[handle] = nil; // ARC releases
    g_shield[handle] = nil;
    g_contentFn[handle] = 0;
    g_contentUd[handle] = 0;
    ak_forget_controls(handle);
    g_native--;
    }
void ux_ak_window_set_title(int handle, const char* s)
    {
    if (!g_win[handle])
        return;
    [g_win[handle] setTitle:ak_ns(s)];
    }
// Window chrome the toolkit has had since the GEM backend and AppKit never implemented.  A window
// that reports itself modified draws a dot in its close button here, exactly as GEM draws WT_MODIFIED
// in the title bar; a subtitle is the smaller second line macOS 11 added.  respondsToSelector rather
// than a version check, so an older system simply keeps the plain title.
void ux_ak_window_set_subtitle(int handle, const char* s)
    {
    if (!g_win[handle])
        return;
    if ([g_win[handle] respondsToSelector:@selector(setSubtitle:)])
        [g_win[handle] setSubtitle:ak_ns(s ? s : "")];
    }
void ux_ak_window_set_modified(int handle, int on)
    {
    if (!g_win[handle])
        return;
    [g_win[handle] setDocumentEdited:on ? YES : NO];
    }
// Read-back, so a test can assert the WINDOW changed rather than that the call returned.
int ux_ak_window_modified(int handle)
    {
    return g_win[handle] ? ([g_win[handle] isDocumentEdited] ? 1 : 0) : 0;
    }
int ux_ak_window_subtitle(int handle, char* out, int cap)
    {
    if (out && cap > 0)
        out[0] = 0;
    if (!g_win[handle] || !out || cap <= 0)
        return 0;
    if (![g_win[handle] respondsToSelector:@selector(subtitle)])
        return 0;
    NSString* t = [g_win[handle] subtitle];
    if (!t)
        return 0;
    snprintf(out, (size_t)cap, "%s", [t UTF8String]);
    return 1;
    }

// The title-bar icon.  A GEM window carries an icon SLICE that the AES draws (WF_ICON — the "proxy /
// document icon"); macOS has no window-title image at all, but it has the PROXY ICON: the icon of the
// document a window stands for, shown at the left of the title and driven by a file URL.  So a name
// that is a path IS that document, and a bare theme slice name has no Cocoa counterpart — it is
// cleared rather than guessed at, since a made-up URL would show a bogus generic document.
void ux_ak_window_set_icon(int handle, const char* s)
    {
    if (!g_win[handle])
        return;
    if (!s || !s[0] || !strchr(s, '/'))
        {
        [g_win[handle] setRepresentedURL:nil];
        return;
        }
    [g_win[handle] setRepresentedURL:[NSURL fileURLWithPath:ak_ns(s)]];
    }
/* Sound: signed 16-bit mono PCM wrapped as an in-memory WAV and played by NSSound, which mixes
 * overlapping sounds itself.  Each NSSound is kept until it has finished (pruned on the next play),
 * because one released mid-play stops.  1 when it started. */
static NSMutableArray* g_sounds;
int ux_ak_audio_play(const short* pcm, int frames, int rate)
    {
    if (!pcm || frames <= 0 || rate <= 0)
        return 0;
    if (!g_sounds)
        g_sounds = [NSMutableArray array];
    for (NSInteger k = (NSInteger)[g_sounds count] - 1; k >= 0; k--)
        if (![(NSSound*)g_sounds[(NSUInteger)k] isPlaying])
            [g_sounds removeObjectAtIndex:(NSUInteger)k];
    uint32_t dataBytes = (uint32_t)frames * 2;
    NSMutableData* wav = [NSMutableData dataWithLength:44 + dataBytes];
    unsigned char* h = (unsigned char*)[wav mutableBytes];
    #define PUT32(o, v) do { uint32_t _v = (uint32_t)(v); h[o] = _v & 255; h[o+1] = (_v >> 8) & 255; h[o+2] = (_v >> 16) & 255; h[o+3] = (_v >> 24) & 255; } while (0)
    #define PUT16(o, v) do { uint32_t _v = (uint32_t)(v); h[o] = _v & 255; h[o+1] = (_v >> 8) & 255; } while (0)
    memcpy(h, "RIFF", 4); PUT32(4, 36 + dataBytes); memcpy(h + 8, "WAVEfmt ", 8);
    PUT32(16, 16); PUT16(20, 1); PUT16(22, 1); PUT32(24, rate); PUT32(28, rate * 2); PUT16(32, 2); PUT16(34, 16);
    memcpy(h + 36, "data", 4); PUT32(40, dataBytes);
    #undef PUT32
    #undef PUT16
    for (int i = 0; i < frames; i++)
        {
        uint16_t v = (uint16_t)pcm[i];
        h[44 + i * 2] = v & 255;
        h[45 + i * 2] = (v >> 8) & 255;
        }
    NSSound* snd = [[NSSound alloc] initWithData:wav];
    if (!snd || ![snd play])
        return 0;
    [g_sounds addObject:snd];
    return 1;
    }
/* For a gate: run the run loop for ms (NSSound reports its state there, and a headless test has no
 * loop of its own). */
void ux_ak_run_for(int ms)
    {
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:ms / 1000.0]];
    }
/* For a gate: the process's physical footprint in KB (what Activity Monitor and time -l report). */
int ux_ak_test_footprint_kb(void)
    {
    task_vm_info_data_t info;
    mach_msg_type_number_t n = TASK_VM_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &n) != KERN_SUCCESS)
        return -1;
    return (int)(info.phys_footprint / 1024);
    }
/* For a gate: how many sounds are playing now. */
int ux_ak_audio_playing(void)
    {
    int n = 0;
    for (NSSound* s in g_sounds)
        if ([s isPlaying])
            n++;
    return n;
    }
/* The APPLICATION's icon while it runs: the Dock tile (and the app switcher).  The pixels (fmt 0 =
 * RGBA bytes, 1 = 0xAARRGGBB words; straight alpha, top-down) are copied into a non-premultiplied
 * bitmap rep, so the caller's buffer may change afterwards.  1 when set. */
int ux_ak_app_set_icon(const unsigned char* data, int w, int h, int fmt)
    {
    if (!data || w <= 0 || h <= 0)
        return 0;
    NSBitmapImageRep* rep = [[NSBitmapImageRep alloc]
        initWithBitmapDataPlanes:NULL pixelsWide:w pixelsHigh:h bitsPerSample:8 samplesPerPixel:4
        hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace
        bitmapFormat:NSBitmapFormatAlphaNonpremultiplied bytesPerRow:w * 4 bitsPerPixel:32];
    if (!rep)
        return 0;
    unsigned char* out = [rep bitmapData];
    for (int i = 0; i < w * h; i++)
        {
        const unsigned char* q = data + (size_t)i * 4;
        out[i * 4 + 0] = fmt == 1 ? q[2] : q[0];
        out[i * 4 + 1] = q[1];
        out[i * 4 + 2] = fmt == 1 ? q[0] : q[2];
        out[i * 4 + 3] = q[3];
        }
    NSImage* img = [[NSImage alloc] initWithSize:NSMakeSize(w, h)];
    [img addRepresentation:rep];
    [NSApplication sharedApplication]; /* NSApp may not exist yet in a headless run */
    [NSApp setApplicationIconImage:img];
    return [NSApp applicationIconImage] != nil ? 1 : 0;
    }
/* Read-back for a gate: the running icon's pixel size, and its colour (0xRRGGBB) at (x,y) from the
 * top-left, out of the image AppKit now holds.  -1 = no icon set. */
int ux_ak_app_icon_pixel(int x, int y, int* outW, int* outH)
    {
    /* Whatever image AppKit now holds, rendered at its own size into a known RGBA bitmap: the read
     * does not depend on how AppKit stores it. */
    NSImage* img = [NSApp applicationIconImage];
    if (!img)
        return -1;
    int w = (int)lround([img size].width), h = (int)lround([img size].height);
    if (outW)
        *outW = w;
    if (outH)
        *outH = h;
    if (w <= 0 || h <= 0 || x < 0 || y < 0 || x >= w || y >= h)
        return -1;
    NSRect r = NSMakeRect(0, 0, w, h);
    CGImageRef cg = [img CGImageForProposedRect:&r context:nil hints:nil];
    if (!cg)
        return -1;
    unsigned char* px = calloc((size_t)w * h, 4);
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef c = CGBitmapContextCreate(px, w, h, 8, w * 4, cs, kCGImageAlphaPremultipliedLast);
    CGContextDrawImage(c, CGRectMake(0, 0, w, h), cg); /* row 0 of px is the TOP row */
    CGContextRelease(c);
    CGColorSpaceRelease(cs);
    unsigned char* q = px + ((size_t)y * w + x) * 4;
    int rgb = (q[0] << 16) | (q[1] << 8) | q[2];
    free(px);
    return rgb;
    }
/* The window's content as it is on screen, region (x, y, w, h) in the toolkit's (top-left) content
 * coordinates, into out as w * h opaque 0xAARRGGBB words.  The content view renders itself and every
 * subview into a bitmap of w x h POINTS (1x: a movie of the window is its point size, whatever the
 * screen's scale): the draw view's 2-D pass with the GL frame painted into it, the native controls
 * and scroll views, any overlay.  The window's own background, which the toolkit does not paint, is
 * filled in first, as it shows on screen.  Headless or interactive alike: both have the views. */
static NSArray* ak_web_snapshots(NSView* root);
static void ak_draw_web_snapshots(NSView* root, NSArray* shots);
int ux_ak_window_snapshot(int handle, int x, int y, int w, int h, uint32_t* out)
    {
    if (handle <= 0 || handle >= UX_MAXW || !g_view[handle] || w <= 0 || h <= 0 || !out)
        return 0;
    NSWindow* win = g_win[handle];
    /* a popover's content is hosted in the popover, not in its window */
    NSView* v = g_popContent[handle] ? g_popContent[handle] : win ? [win contentView] : g_view[handle];
    if (!v)
        return 0;
    int ok = 0;
    @autoreleasepool
        {
        NSRect b = [v bounds];
        /* the region in the view's own coordinates: a non-flipped view counts y from the bottom */
        NSRect r = NSMakeRect(b.origin.x + x, [v isFlipped] ? b.origin.y + y : b.origin.y + b.size.height - y - h, w, h);
        /* a web view draws out of process, which displayRect does not reach: its own snapshot,
           taken before drawing (it waits on the run loop), goes over it afterwards */
        NSArray* webShots = ak_web_snapshots(v);
        NSBitmapImageRep* rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
            pixelsWide:w pixelsHigh:h bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES
            isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:w * 4 bitsPerPixel:32];
        NSGraphicsContext* gctx = rep ? [NSGraphicsContext graphicsContextWithBitmapImageRep:rep] : nil;
        if (gctx)
            {
            [rep setSize:NSMakeSize(w, h)];
            [NSGraphicsContext saveGraphicsState];
            [NSGraphicsContext setCurrentContext:gctx];
            /* dynamic colours (the window's background, a control's text) resolve against the current
               drawing appearance, which outside a real draw is not the window's: draw under the window's
               own, so a capture shows the appearance the window has now (light or dark) */
            NSAppearance* look = win ? [win effectiveAppearance] : [NSApp effectiveAppearance];
            [look performAsCurrentDrawingAppearance:^{
              NSColor* bg = win ? [win backgroundColor] : [NSColor windowBackgroundColor];
              [[bg colorUsingColorSpace:[NSColorSpace deviceRGBColorSpace]] set];
              NSRectFill(NSMakeRect(0, 0, w, h));
              /* shift the view so the region lands at the bitmap's origin */
              CGContextTranslateCTM([gctx CGContext], -(r.origin.x - b.origin.x), -(r.origin.y - b.origin.y));
              [v displayRectIgnoringOpacity:r inContext:gctx];
            }];
            ak_draw_web_snapshots(v, webShots);
            [NSGraphicsContext restoreGraphicsState];
            const unsigned char* p = [rep bitmapData];
            long row = (long)[rep bytesPerRow];
            for (int j = 0; j < h; j++)
                for (int i = 0; i < w; i++)
                    {
                    const unsigned char* q = p + j * row + i * 4;
                    out[j * w + i] = 0xFF000000u | ((uint32_t)q[0] << 16) | ((uint32_t)q[1] << 8) | q[2];
                    }
            ok = 1;
            }
        }
    return ok;
    }
// Read-back, so a test can assert the WINDOW shows it rather than that the call returned.
int ux_ak_window_icon(int handle, char* out, int cap)
    {
    if (out && cap > 0)
        out[0] = 0;
    if (!g_win[handle] || !out || cap <= 0)
        return 0;
    NSURL* u = [g_win[handle] representedURL];
    if (!u)
        return 0;
    NSString* p = [u path];
    if (!p)
        return 0;
    snprintf(out, (size_t)cap, "%s", [p UTF8String]);
    return 1;
    }

/* A view drawn into a bitmap under its own appearance: dynamic colours (the window's background, a
 * label's text) resolve against the current drawing appearance, which outside a real draw is not the
 * view's, so without this a capture after a switch to dark shows light colours. */
static void ak_cache_display(NSView* v, NSRect r, NSBitmapImageRep* rep)
    {
    [[v effectiveAppearance] performAsCurrentDrawingAppearance:^{
      [v cacheDisplayInRect:r toBitmapImageRep:rep];
    }];
    }

void ux_ak_window_invalidate(int handle)
    {
    NSView* v = g_view[handle];
    if (!v)
        return;
    if (g_interactive)
        {
        [v setNeedsDisplay:YES];
        return;
        }
    /* Headless, every invalidate renders the window into a NEW window-sized bitmap, which AppKit
     * hands back autoreleased.  A headless app never drains an autorelease pool of its own, so
     * without this one each frame's bitmap stayed alive: one whole frame leaked per present (the
     * client measured 4.26 MB a frame at 1280x832 and 227 GB over a session).  The one kept for
     * read-back is held by g_lastRep, a strong reference, and survives the pool. */
    @autoreleasepool
        {
        NSRect b = [v bounds];
        if (g_portrait)
            {
            NSBitmapImageRep* pr = akPortraitRep(v, b);
            if (pr)
                g_lastRep = pr;
            return;
            }
        NSBitmapImageRep* rep = [v bitmapImageRepForCachingDisplayInRect:b];
        /* AppKit sizes that bitmap for the main screen, 2 pixels a point on a Retina one.  Reads
         * are in points, so a headless frame is painted at 1x whatever the Mac's display. */
        if (rep && [rep pixelsWide] != (NSInteger)b.size.width)
            {
            rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
                pixelsWide:(NSInteger)b.size.width pixelsHigh:(NSInteger)b.size.height
                bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
                colorSpaceName:[rep colorSpaceName] bytesPerRow:0 bitsPerPixel:0];
            [rep setSize:b.size];
            }
        if (rep)
            {
            ak_cache_display(v, b, rep);
            g_lastRep = rep;
            }
        }
    }
int ux_ak_native_count(void)
    {
    return g_native;
    }

// Scrolling (interactive): report the content extent -> the document view grows to it, and
// NSScrollView shows native scrollers + scrolls it.  The toolkit does NOT shift the tree
// (windowScrollY returns 0), so there is no double offset — NSScrollView owns the scroll.
void ux_ak_content_size(int handle, int w, int h)
    {
    if (handle < 0 || handle >= UX_MAXW)
        return;
    NSView* v = g_view[handle];
    if (!v || !g_scroll[handle])
        return;
    // A scrolling window: the document view IS the content extent (fixed height -> vertical scroll),
    // and only its WIDTH follows the clip view (so the content spans the window, no needless
    // horizontal bar).  Autoresizing does the width tracking; nothing hand-resizes it during a drag.
    [v setFrame:NSMakeRect(0, 0, w, h)];
    [v setAutoresizingMask:NSViewWidthSizable];
    }
// programmatic scroll (flipped: top-left)
void ux_ak_set_scroll(int handle, int x, int y)
    {
    NSView* v = g_view[handle];
    if (v && g_scroll[handle])
        [v scrollPoint:NSMakePoint(x, y)];
    }
// The window's current content-area size (grows/shrinks as the user drags the frame).
void ux_ak_content_geometry(int handle, int* w, int* h)
    {
    NSWindow* win = g_win[handle];
    NSRect b = g_popContent[handle] ? [g_popContent[handle] bounds] : win ? [[win contentView] bounds] : NSZeroRect;
    if (w)
        *w = (int)b.size.width;
    if (h)
        *h = (int)b.size.height;
    }

// ---- drawing vocabulary (current NSGraphicsContext) -----------------------------------------
/* Offscreen drawing (UXView.renderAt): the current context becomes a flipped bitmap context of w x h,
 * so everything the 2-D shim draws (fills, text, pictures) lands in it; each view gets its own clip; the
 * end reads it back as straight-alpha 0xAARRGGBB and puts the previous context back.  Drawn under the
 * app's appearance, so the system colours resolve as the window's do. */
static NSBitmapImageRep* g_offRep = nil;
static NSGraphicsContext* g_offCtx = nil;
static NSGraphicsContext* g_offPrev = nil;
static NSAppearance* g_offPrevLook = nil;
static int g_offW = 0, g_offH = 0;
int ux_ak_offscreen_begin(int w, int h)
    {
    if (w <= 0 || h <= 0 || g_offRep)
        return 0;
    g_offRep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:w pixelsHigh:h bitsPerSample:8
                                                  samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace
                                                      bytesPerRow:w * 4 bitsPerPixel:32];
    if (!g_offRep)
        return 0;
    memset([g_offRep bitmapData], 0, (size_t)w * (size_t)h * 4);
    NSGraphicsContext* base = [NSGraphicsContext graphicsContextWithBitmapImageRep:g_offRep];
    CGContextRef cg = [base CGContext];
    CGContextTranslateCTM(cg, 0, h);
    CGContextScaleCTM(cg, 1, -1);
    g_offCtx = [NSGraphicsContext graphicsContextWithCGContext:cg flipped:YES];
    g_offPrev = [NSGraphicsContext currentContext];
    g_offW = w;
    g_offH = h;
    [NSGraphicsContext setCurrentContext:g_offCtx];
    [g_offCtx saveGraphicsState];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    g_offPrevLook = [NSAppearance currentAppearance];
    [NSAppearance setCurrentAppearance:[NSApp effectiveAppearance]];
#pragma clang diagnostic pop
    return 1;
    }
void ux_ak_offscreen_clip(int x, int y, int w, int h)
    {
    if (!g_offCtx)
        return;
    [g_offCtx restoreGraphicsState];
    [g_offCtx saveGraphicsState];
    NSRectClip(NSMakeRect(x, y, w, h));
    }
int ux_ak_offscreen_end(uint32_t* out)
    {
    if (!g_offRep)
        return 0;
    [g_offCtx restoreGraphicsState];
    [g_offCtx flushGraphics];
    [NSGraphicsContext setCurrentContext:g_offPrev];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    [NSAppearance setCurrentAppearance:g_offPrevLook];
#pragma clang diagnostic pop
    const unsigned char* p = [g_offRep bitmapData];
    NSInteger stride = [g_offRep bytesPerRow];
    for (int y = 0; y < g_offH; y++)
        for (int x = 0; x < g_offW; x++)
            {
            const unsigned char* q = p + y * stride + x * 4; /* RGBA, premultiplied */
            unsigned a = q[3], r = q[0], g = q[1], b = q[2];
            if (a && a < 255)
                {
                r = r * 255 / a;
                g = g * 255 / a;
                b = b * 255 / a;
                }
            out[y * g_offW + x] = (a << 24) | (r << 16) | (g << 8) | b;
            }
    g_offRep = nil;
    g_offCtx = nil;
    g_offPrev = nil;
    g_offPrevLook = nil;
    return 1;
    }
void ux_ak_fill(int x, int y, int w, int h, int r, int g, int b, int a)
    {
    [[NSColor colorWithRed:r / 255.0 green:g / 255.0 blue:b / 255.0 alpha:a / 255.0] setFill];
    /* SOURCE OVER, not NSRectFill: NSRectFill composites with COPY, which writes the fill
     * colour straight in -- so a translucent rectangle came out solid.  Blending is the
     * point of the alpha, and for an opaque colour source-over is the same pixels. */
    NSRectFillUsingOperation(NSMakeRect(x, y, w, h), NSCompositingOperationSourceOver);
    }
/* A bitmap region drawn into the current 2-D context: drawPixels.  The bitmap is wrapped in a
 * CGImage ONCE and kept, keyed by its address, size and layout -- the map's atlas is 28 MB and a
 * panel draws ~80 icons from it every frame, so wrapping it per call would be the whole cost.  The
 * CGImage holds its own copy, made once per wrap, so the caller may free its buffer at any time (it
 * says so first, through ux_ak_pixels_gone).  A caller may draw new pixels from the same
 * buffer (a camera preview), so each entry keeps a checksum of 64 sampled bytes and is wrapped again
 * when they differ, as the browser's cache does.  Eight entries, least recently made replaced: a
 * client draws from a few sheets, not many. */
#define AK_PIXCACHE 8
static struct
    {
    const void* data;
    int w, h, format;
    unsigned sum;
    CGImageRef img;
    } g_pixCache[AK_PIXCACHE];
static int g_pixNext = 0;
static unsigned ak_pixels_sum(const unsigned char* p, size_t n)
    {
    unsigned s = 2166136261u ^ (unsigned)n;
    size_t step = n > 64 ? n / 64 : 1;
    for (size_t i = 0; i < n; i += step)
        s = (s ^ p[i]) * 16777619u;
    if (n > 0)
        s = (s ^ p[n - 1]) * 16777619u;
    return s;
    }
static void ak_pixels_free(void* info, const void* data, size_t size)
    {
    (void)info;
    (void)size;
    free((void*)data);
    }
/* A pixel buffer is about to be freed (gUXPixelsGone): its entries go, so a new buffer at the same
 * address is wrapped afresh rather than matched by its sampled checksum. */
void ux_ak_pixels_gone(const void* data)
    {
    for (int i = 0; i < AK_PIXCACHE; i++)
        if (g_pixCache[i].img && g_pixCache[i].data == data)
            {
            CGImageRelease(g_pixCache[i].img);
            g_pixCache[i].img = NULL;
            g_pixCache[i].data = NULL;
            }
    }
static CGImageRef ak_pixels_image(const void* data, int w, int h, int format)
    {
    unsigned sum = ak_pixels_sum((const unsigned char*)data, (size_t)w * h * 4);
    for (int i = 0; i < AK_PIXCACHE; i++)
        if (g_pixCache[i].img && g_pixCache[i].data == data && g_pixCache[i].w == w
            && g_pixCache[i].h == h && g_pixCache[i].format == format)
            {
            if (g_pixCache[i].sum == sum)
                return g_pixCache[i].img;
            /* the same buffer with new pixels: let this entry go and wrap it again below */
            CGImageRelease(g_pixCache[i].img);
            g_pixCache[i].img = NULL;
            }
    /* The CGImage owns a copy of the pixels: Core Graphics may read them after the draw call
     * returns, and the caller is free to change or free its buffer (UXImage.dealloc). */
    size_t nbytes = (size_t)w * h * 4;
    void* copy = malloc(nbytes);
    if (!copy)
        return NULL;
    memcpy(copy, data, nbytes);
    CGDataProviderRef dp = CGDataProviderCreateWithData(NULL, copy, nbytes, ak_pixels_free);
    if (!dp)
        {
        free(copy);
        return NULL;
        }
    /* sRGB, the space a PNG and the browser's canvas are in: tagged "device RGB" the pixels are
     * converted through the display's profile and a pure red comes out (244,45,26). */
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    /* Straight alpha in both layouts: R,G,B,A bytes, or 0xAARRGGBB words in native (little-endian)
     * order, which is B,G,R,A in memory. */
    CGBitmapInfo bi = format == 1 ? (kCGImageAlphaFirst | kCGBitmapByteOrder32Little)
                                  : (kCGImageAlphaLast | kCGBitmapByteOrderDefault);
    CGImageRef img = CGImageCreate(w, h, 8, 32, (size_t)w * 4, cs, bi, dp, NULL, true,
                                   kCGRenderingIntentDefault);
    CGDataProviderRelease(dp);
    CGColorSpaceRelease(cs);
    if (!img)
        return NULL;
    int k = g_pixNext;
    g_pixNext = (g_pixNext + 1) % AK_PIXCACHE;
    if (g_pixCache[k].img)
        CGImageRelease(g_pixCache[k].img);
    g_pixCache[k].data = data;
    g_pixCache[k].w = w;
    g_pixCache[k].h = h;
    g_pixCache[k].format = format;
    g_pixCache[k].sum = sum;
    g_pixCache[k].img = img;
    return img;
    }
void ux_ak_draw_pixels(const void* data, int w, int h, int format, int sx, int sy, int sw, int sh,
                       int dx, int dy, int dw, int dh, int alpha)
    {
    CGContextRef c = [[NSGraphicsContext currentContext] CGContext];
    if (!c || !data || w <= 0 || h <= 0 || sw <= 0 || sh <= 0 || dw <= 0 || dh <= 0 || alpha <= 0)
        return;
    CGImageRef img = ak_pixels_image(data, w, h, format);
    if (!img)
        return;
    /* The region, in the bitmap's own pixels, top row first: CGImageCreateWithImageInRect measures
     * from the image's first row, which is the bitmap's top. */
    CGImageRef part = CGImageCreateWithImageInRect(img, CGRectMake(sx, sy, sw, sh));
    if (!part)
        return;
    CGContextSaveGState(c);
    CGContextSetAlpha(c, alpha >= 255 ? 1.0 : alpha / 255.0);
    CGContextSetInterpolationQuality(c, kCGInterpolationHigh);
    /* The toolkit's context is flipped (y down) and an image is drawn y-up, so it is flipped about
     * its destination or it lands upside down. */
    CGContextTranslateCTM(c, dx, dy + dh);
    CGContextScaleCTM(c, 1, -1);
    CGContextDrawImage(c, CGRectMake(0, 0, dw, dh), part);
    CGContextRestoreGState(c);
    CGImageRelease(part);
    }

/* A view's drawing stays inside its frame, as an NSView's does: the walk clips to the view's rect
 * around its drawRect (and around a clipping view's whole subtree), and pops it after. */
void ux_ak_clip_push(int x, int y, int w, int h)
    {
    CGContextRef c = [[NSGraphicsContext currentContext] CGContext];
    if (!c)
        return;
    CGContextSaveGState(c);
    CGContextClipToRect(c, CGRectMake(x, y, w, h));
    }
void ux_ak_clip_round(int x, int y, int w, int h, int r)
    {
    CGContextRef c = [[NSGraphicsContext currentContext] CGContext];
    if (!c)
        return;
    CGContextSaveGState(c);
    if (w <= 0 || h <= 0)
        {
        CGContextClipToRect(c, CGRectZero);
        return;
        }
    CGFloat rr = r * 2 > w ? w / 2.0 : r * 2 > h ? h / 2.0 : r;
    if (rr <= 0)
        {
        CGContextClipToRect(c, CGRectMake(x, y, w, h));
        return;
        }
    CGPathRef path = CGPathCreateWithRoundedRect(CGRectMake(x, y, w, h), rr, rr, NULL);
    CGContextAddPath(c, path);
    CGContextClip(c);
    CGPathRelease(path);
    }
void ux_ak_clip_pop(void)
    {
    CGContextRef c = [[NSGraphicsContext currentContext] CGContext];
    if (c)
        CGContextRestoreGState(c);
    }

/* A transparency layer: everything drawn until the matching end goes into a buffer that starts
 * EMPTY, and is composited over what was already drawn when it ends.  A clear inside it erases the
 * layer's own pixels only.  It is how a view that asked for its own surface keeps that meaning in
 * the one 2-D surface, with no native layer. */
void ux_ak_layer_begin(int x, int y, int w, int h)
    {
    CGContextRef c = [[NSGraphicsContext currentContext] CGContext];
    if (!c)
        return;
    CGContextSaveGState(c);
    CGContextBeginTransparencyLayerWithRect(c, CGRectMake(x, y, w, h), NULL);
    }
void ux_ak_layer_end(void)
    {
    CGContextRef c = [[NSGraphicsContext currentContext] CGContext];
    if (!c)
        return;
    CGContextEndTransparencyLayer(c);
    CGContextRestoreGState(c);
    }
void ux_ak_clear(int x, int y, int w, int h)
    {
    /* CLEAR, not a fill: it takes the rect back to transparent whatever is under it, so a layer that
     * composites over a map starts empty each frame.  A source-over fill at alpha 0 (the obvious
     * stand-in) would paint nothing at all and leave last frame's ink in place. */
    NSRectFillUsingOperation(NSMakeRect(x, y, w, h), NSCompositingOperationClear);
    }
void ux_ak_text(const char* s, int x, int y, int r, int g, int b, int a, int size)
    {
    NSFont* f = [NSFont systemFontOfSize:(size > 0 ? size : 12)];
    NSDictionary* attr = @{NSForegroundColorAttributeName :
                            [NSColor colorWithRed:r / 255.0
                                            green:g / 255.0
                                             blue:b / 255.0
                                            alpha:a / 255.0],
                        NSFontAttributeName : f};
    [ak_ns(s) drawAtPoint:NSMakePoint(x, y) withAttributes:attr];
    }
// How wide a string renders in the UI font — what the toolkit breaks lines with.  Rounded UP: a
// fractional width that rounds down puts a line one pixel over the measure and it wraps short.
int ux_ak_text_width(const char* s, int size)
    {
    NSFont* f = [NSFont systemFontOfSize:(size > 0 ? size : 12)];
    NSDictionary* a = @{NSFontAttributeName : f};
    NSSize sz = [ak_ns(s) sizeWithAttributes:a];
    return (int)ceil(sz.width);
    }
// The offset in force right now, in minutes east of UTC — tm_gmtoff has DST already applied.
int ux_ak_local_offset_minutes(void)
    {
    time_t t = time(NULL);
    struct tm l;
    localtime_r(&t, &l);
    return (int)(l.tm_gmtoff / 60);
    }
// The wall clock as UTC civil components: y, mo, d, h, mi, s, us.
void ux_ak_now_utc(int* out7)
    {
    struct timeval tv;
    gettimeofday(&tv, NULL);
    time_t secs = (time_t)tv.tv_sec;
    struct tm g;
    gmtime_r(&secs, &g);
    out7[0] = g.tm_year + 1900;
    out7[1] = g.tm_mon + 1;
    out7[2] = g.tm_mday;
    out7[3] = g.tm_hour;
    out7[4] = g.tm_min;
    out7[5] = g.tm_sec;
    out7[6] = (int)tv.tv_usec;
    }
// ── persistent settings ──────────────────────────────────────────────────────────────────────
// NSUserDefaults, which is what UXKeyValueStore was modelled on in the first place — so on macOS
// the toolkit's settings are just defaults, visible to `defaults read` like any other app's.  A
// named DOMAIN becomes a suite; the shared domain is the standard suite.  Everything is stored as
// a string: the toolkit owns the type, and a suite is not the place to argue about it.
static NSUserDefaults* ux_ak_defaults(const char* domain)
    {
    if (!domain || !*domain)
        return [NSUserDefaults standardUserDefaults];
    NSUserDefaults* d = [[NSUserDefaults alloc] initWithSuiteName:@(domain)];
    return d ?: [NSUserDefaults standardUserDefaults];
    }
int ux_ak_setting_get(const char* domain, const char* key, char* out, int cap)
    {
    if (out && cap > 0)
        out[0] = 0;
    if (!key || !out || cap <= 0)
        return 0;
    NSString* v = [ux_ak_defaults(domain) stringForKey:@(key)];
    if (!v)
        return 0;
    snprintf(out, (size_t)cap, "%s", [v UTF8String]);
    return 1;
    }
int ux_ak_setting_set(const char* domain, const char* key, const char* value)
    {
    if (!key || !value)
        return 0;
    NSUserDefaults* d = ux_ak_defaults(domain);
    [d setObject:@(value) forKey:@(key)];
    [d synchronize]; // a test (or a crash) must not lose the write to the flush timer
    return 1;
    }
int ux_ak_setting_remove(const char* domain, const char* key)
    {
    if (!key)
        return 0;
    NSUserDefaults* d = ux_ak_defaults(domain);
    [d removeObjectForKey:@(key)];
    [d synchronize];
    return 1;
    }

// Milliseconds since first call — a monotonic base, so the toolkit only ever sees differences.
int ux_ak_now_ms(void)
    {
    static double base = 0;
    double now = [[NSProcessInfo processInfo] systemUptime];
    if (base == 0)
        base = now;
    return (int)((now - base) * 1000.0);
    }
/* The same clock at full resolution.  systemUptime is a double, so the microseconds
 * were always there -- nowMs was simply throwing them away, and a frame is usually
 * under a millisecond. */
int ux_ak_now_us(void)
    {
    static double base = 0;
    double now = [[NSProcessInfo processInfo] systemUptime];
    if (base == 0)
        base = now;
    return (int)((now - base) * 1000000.0);
    }
// Styled measurement — the counterpart of ux_ak_text_font, and it must agree with it.
int ux_ak_text_width_font(const char* s, const char* family, int size, int bold, int italic)
    {
    CGFloat sz = size > 0 ? size : 12;
    NSFont* f = family && *family ? [NSFont fontWithName:ak_ns(family) size:sz] : nil;
    if (!f)
        f = [NSFont systemFontOfSize:sz];
    NSFontManager* fm = [NSFontManager sharedFontManager];
    if (bold)
        f = [fm convertFont:f toHaveTrait:NSBoldFontMask];
    if (italic)
        f = [fm convertFont:f toHaveTrait:NSItalicFontMask];
    NSSize z = [ak_ns(s) sizeWithAttributes:@{NSFontAttributeName : f}];
    return (int)ceil(z.width);
    }
// Styled text: a named family + bold/italic (the toolkit font-chooser preview).
void ux_ak_text_font(const char* s, int x, int y, int r, int g, int b,
                     const char* family, int size, int bold, int italic)
    {
    CGFloat sz = size > 0 ? size : 12;
    NSFont* f = [NSFont fontWithName:ak_ns(family) size:sz];
    if (!f)
        f = [NSFont systemFontOfSize:sz];
    NSFontManager* fm = [NSFontManager sharedFontManager];
    if (bold)
        f = [fm convertFont:f toHaveTrait:NSBoldFontMask];
    if (italic)
        f = [fm convertFont:f toHaveTrait:NSItalicFontMask];
    NSDictionary* a = @{NSForegroundColorAttributeName :
                            [NSColor colorWithRed:r / 255.0
                                            green:g / 255.0
                                             blue:b / 255.0
                                            alpha:1.0],
                        NSFontAttributeName : f};
    [ak_ns(s) drawAtPoint:NSMakePoint(x, y) withAttributes:a];
    }

/* A font at a WEIGHT, not just bold: the CSS 100..900 scale mapped onto AppKit's NSFontWeight*,
   applied through a font descriptor so a named family is honoured and a family without the exact
   weight resolves to the nearest it has (the whole point -- the map's 600 is a semibold, and a bool
   `bold` cannot say it).  Italic is a trait conversion on top, as in ux_ak_text_font. */
static NSFont* ak_weighted_font(const char* family, CGFloat sz, int weight, int italic)
    {
    CGFloat w;
    if (weight <= 100)      w = -0.80;  /* thin */
    else if (weight <= 300) w = -0.40;  /* light */
    else if (weight <= 400) w = 0.00;   /* regular */
    else if (weight <= 500) w = 0.23;   /* medium */
    else if (weight <= 600) w = 0.30;   /* semibold */
    else if (weight <= 700) w = 0.40;   /* bold */
    else if (weight <= 800) w = 0.56;   /* heavy */
    else                    w = 0.62;   /* black */
    // No family: the system font at that weight.  A descriptor with only a weight trait resolves to
    // Helvetica, never bold, which is not the face the labels are drawn in (5 to 12 % narrower).
    NSFont* f = nil;
    if (family && *family)
        {
        NSDictionary* attrs = @{NSFontFamilyAttribute : ak_ns(family), NSFontTraitsAttribute : @{NSFontWeightTrait : @(w)}};
        f = [NSFont fontWithDescriptor:[NSFontDescriptor fontDescriptorWithFontAttributes:attrs] size:sz];
        }
    if (!f)
        f = [NSFont systemFontOfSize:sz weight:w];
    if (italic)
        f = [[NSFontManager sharedFontManager] convertFont:f toHaveTrait:NSItalicFontMask];
    return f;
    }

// The measure at a NUMERIC weight — the counterpart of ux_ak_text_weight below, through the SAME
// ak_weighted_font, so a string is measured in the face it will be drawn in.
int ux_ak_text_width_weight(const char* s, const char* family, int size, int weight, int italic)
    {
    NSFont* f = ak_weighted_font(family, (CGFloat)(size > 0 ? size : 12), weight, italic);
    NSSize z = [ak_ns(s) sizeWithAttributes:@{NSFontAttributeName : f}];
    return (int)ceil(z.width);
    }
// The FACE's ascent: the distance from the top of the line to the baseline, which is where
// NSBezierPath/NSAttributedString put a drawAtPoint in this flipped context.  Rounded UP for the same
// reason a width is: a caller converting a baseline into the seam's y must not land inside the glyphs.
int ux_ak_text_ascent(const char* family, int size, int weight, int italic)
    {
    NSFont* f = ak_weighted_font(family, (CGFloat)(size > 0 ? size : 12), weight, italic);
    return (int)ceil([f ascender]);
    }

void ux_ak_text_weight(const char* s, int x, int y, const char* family, int size,
                       int weight, int italic, int r, int g, int b, int a)
    {
    NSFont* f = ak_weighted_font(family, (CGFloat)(size > 0 ? size : 12), weight, italic);
    NSDictionary* at = @{NSForegroundColorAttributeName :
                             [NSColor colorWithRed:r / 255.0
                                             green:g / 255.0
                                              blue:b / 255.0
                                             alpha:a / 255.0],
                         NSFontAttributeName : f};
    [ak_ns(s) drawAtPoint:NSMakePoint(x, y) withAttributes:at];
    }
// A filled polygon from a flat x,y,x,y... array — the general form of ux_ak_tri, and what the
// neutral painter hands down for stroke quads, joins, caps and gradient bands alike.
void ux_ak_poly(const short* xy, int n, int r, int g, int b, int a)
    {
    if (n < 3)
        return;
    [[NSColor colorWithRed:r / 255.0 green:g / 255.0 blue:b / 255.0 alpha:a / 255.0] setFill];
    NSBezierPath* p = [NSBezierPath bezierPath];
    [p moveToPoint:NSMakePoint(xy[0], xy[1])];
    for (int i = 1; i < n; i++)
        [p lineToPoint:NSMakePoint(xy[i * 2], xy[i * 2 + 1])];
    [p closePath];
    [p fill];
    }
// The same polygon with sub-pixel vertices, in 1/16 px, so a flattened curve keeps its precision.
void ux_ak_poly_fx(const int* xy, int n, int r, int g, int b, int a)
    {
    if (n < 3)
        return;
    [[NSColor colorWithRed:r / 255.0 green:g / 255.0 blue:b / 255.0 alpha:a / 255.0] setFill];
    NSBezierPath* p = [NSBezierPath bezierPath];
    [p moveToPoint:NSMakePoint(xy[0] / 16.0, xy[1] / 16.0)];
    for (int i = 1; i < n; i++)
        [p lineToPoint:NSMakePoint(xy[i * 2] / 16.0, xy[i * 2 + 1] / 16.0)];
    [p closePath];
    [p fill];
    }
// Stroke a path NATIVELY: build an NSBezierPath from the op run and let Cocoa stroke it.  This is
// the whole point of the native path — Cocoa draws the CURVE, not a polyline approximation of it, at
// sub-pixel precision with its own joins, so the silhouette is a true offset of the bezier instead of
// an offset of a polyline whose vertices were rounded to whole pixels.
//   caps: 0 = butt, 1 = round, 2 = square (UXCAP_*); an arrowhead is drawn as a polygon, not here.
// NSBezierPath has ONE line cap for the whole path, so when the two ends differ the rounder of the
// two wins and the other end is covered by whatever shape the painter puts there.
//   dash/ndash/phase: the on/off run in device POINTS and how far into it the stroke starts (ndash 0
// = solid).  The phase may be negative, which starts the run before its beginning: exactly what
// lineDashOffset does, and what a crawling border is.
//   width: device points, and may be FRACTIONAL — setLineWidth: takes a CGFloat, so a 1.536-pt border
// is exactly that.
void ux_ak_stroke_path(const int* ops, int n, double width, int startCap, int endCap, int join,
                       const int* dash, int ndash, int phase, int r, int g, int b, int a)
    {
    if (n <= 0)
        return;
    NSBezierPath* p = [NSBezierPath bezierPath];
    int i = 0;
    BOOL started = NO;
    while (i < n)
        {
        int op = ops[i++];
        // MOVE
        if (op == 0)
            {
            if (i + 2 > n)
                break;
            [p moveToPoint:NSMakePoint(ops[i], ops[i + 1])];
            i += 2;
            started = YES;
            }
        // LINE
        else if (op == 1)
            {
            if (i + 2 > n)
                break;
            if (!started)
                {
                [p moveToPoint:NSMakePoint(ops[i], ops[i + 1])];
                started = YES;
                }
            else
                {
                [p lineToPoint:NSMakePoint(ops[i], ops[i + 1])];
                }
            i += 2;
            }
        // CURVE
        else if (op == 2)
            {
            if (i + 6 > n)
                break;
            if (!started)
                {
                [p moveToPoint:NSMakePoint(ops[i + 4], ops[i + 5])];
                started = YES;
                }
            else
                {
                [p curveToPoint:NSMakePoint(ops[i + 4], ops[i + 5])
                    controlPoint1:NSMakePoint(ops[i], ops[i + 1])
                    controlPoint2:NSMakePoint(ops[i + 2], ops[i + 3])];
                }
            i += 6;
            }
        // CLOSE
        else if (op == 3)
            {
            if (started)
                [p closePath];
            }
        else
            break;
        }
    [p setLineWidth:(CGFloat)width];
    int cap = startCap > endCap ? startCap : endCap;
    [p setLineCapStyle:(cap == 1 ? NSLineCapStyleRound
                                 : (cap == 2 ? NSLineCapStyleSquare : NSLineCapStyleButt))];
    // join: 0 miter, 1 round, 2 bevel (UXJOIN_*).
    [p setLineJoinStyle:(join == 0 ? NSLineJoinStyleMiter
                                   : (join == 2 ? NSLineJoinStyleBevel : NSLineJoinStyleRound))];
    // The dash run.  NSBezierPath takes it in the same units as the line width (points), and it
    // restarts the run at each subpath — which is the rule the seam promises, so nothing has to be
    // split here.  A zero or negative entry is lifted to 1, as a dasher with a zero-length run either
    // stalls or is undefined.
    if (ndash > 0)
        {
        CGFloat pat[8];
        int k = ndash > 8 ? 8 : ndash;
        for (int j = 0; j < k; j++)
            pat[j] = dash[j] > 0 ? (CGFloat)dash[j] : (CGFloat)1;
        [p setLineDash:pat count:(NSInteger)k phase:(CGFloat)phase];
        }
    else
        {
        [p setLineDash:NULL count:0 phase:(CGFloat)0];
        }
    [[NSColor colorWithRed:r / 255.0 green:g / 255.0 blue:b / 255.0 alpha:a / 255.0] setStroke];
    [p stroke];
    }

void ux_ak_tri(int x0, int y0, int x1, int y1, int x2, int y2, int r, int g, int b)
    {
    [[NSColor colorWithRed:r / 255.0 green:g / 255.0 blue:b / 255.0 alpha:1.0] setFill];
    NSBezierPath* p = [NSBezierPath bezierPath];
    [p moveToPoint:NSMakePoint(x0, y0)];
    [p lineToPoint:NSMakePoint(x1, y1)];
    [p lineToPoint:NSMakePoint(x2, y2)];
    [p closePath];
    [p fill];
    }

// ---- headless event pump (tests only) -------------------------------------------------------
void ux_ak_post_quit(void)
    {
    g_quit = 1;
    }
// Which window a pulled mouse event was addressed to.  The INTERACTIVE path gets this for free (the
// content view that got the press hands its own handle to the dispatch callback); the headless pump
// has it too — the NSEvent says which window it is — so record it here rather than let the driver
// fall back to "window 1" and route a second window's clicks into the first.
static int g_lastMouseWin = 0;
int ux_ak_last_mouse_win(void)
    {
    return g_lastMouseWin;
    }
// The app's window under a screen point (a drag crossing from one of its windows to another), with the
// point in that window's content view.  The window server's answer first; failing that (a window not
// ordered on screen, as in capture mode) the visible windows, front to back, whose frame holds it.
static int akWindowAtScreen(NSPoint sp, int* x, int* y)
    {
    int h = 0;
    NSInteger wn = [NSWindow windowNumberAtPoint:sp belowWindowWithWindowNumber:0];
    for (int i = 1; i < UX_MAXW && wn > 0; i++)
        if (g_win[i] && [g_win[i] windowNumber] == wn)
            {
            h = i;
            break;
            }
    if (!h)
        for (NSWindow* w in [NSApp orderedWindows])
            {
            if (![w isVisible] || !NSPointInRect(sp, [w frame]))
                continue;
            for (int i = 1; i < UX_MAXW; i++)
                if (g_win[i] == w)
                    {
                    h = i;
                    break;
                    }
            if (h)
                break;
            }
    if (!h)
        return 0;
    NSWindow* w = g_win[h];
    NSView* v = g_view[h] ? g_view[h] : [w contentView];
    NSPoint wp = [w convertPointFromScreen:sp];
    NSPoint p = [v convertPoint:wp fromView:nil];
    if (x)
        *x = (int)p.x;
    if (y)
        *y = (int)p.y;
    return h;
    }
int ux_ak_pointer_window(int* x, int* y)
    {
    return akWindowAtScreen([NSEvent mouseLocation], x, y);
    }
// Tests: the pointer to (x, y) in window handle's content view.
int ux_ak_test_warp_pointer(int handle, int x, int y)
    {
    if (handle <= 0 || handle >= UX_MAXW || !g_win[handle])
        return 0;
    NSWindow* w = g_win[handle];
    NSView* v = g_view[handle] ? g_view[handle] : [w contentView];
    NSPoint sp = [w convertPointToScreen:[v convertPoint:NSMakePoint(x, y) toView:nil]];
    // CoreGraphics' global space has its origin at the top left of the main screen
    CGFloat mainH = NSMaxY([[[NSScreen screens] firstObject] frame]);
    CGWarpMouseCursorPosition(CGPointMake(sp.x, mainH - sp.y));
    CGAssociateMouseAndMouseCursorPosition(true);
    return 1;
    }
// Tests: which of the app's windows holds the content point (x, y) of window handle, found by screen
// position as a drag finds it (no pointer moved).
int ux_ak_test_window_at(int handle, int x, int y, int* ox, int* oy)
    {
    if (handle <= 0 || handle >= UX_MAXW || !g_win[handle])
        return 0;
    NSWindow* w = g_win[handle];
    NSView* v = g_view[handle] ? g_view[handle] : [w contentView];
    NSPoint sp = [w convertPointToScreen:[v convertPoint:NSMakePoint(x, y) toView:nil]];
    return akWindowAtScreen(sp, ox, oy);
    }
// Headless: drive a resize through the neutral path (nextEvent returns kind 9) without a live drag.
static int g_pendingResize = 0; // count of pending synthetic resizes
static int g_pendingResizeHandle = 0;
void ux_ak_post_resize(int handle, int w, int h)
    {
    NSWindow* win = g_win[handle];
    if (win)
        [win setContentSize:NSMakeSize(w, h)]; // autoresizing re-tiles the document view
    g_pendingResizeHandle = handle;
    g_pendingResize++;
    }
void ux_ak_post_click(int handle, int tx, int ty)
    {
    NSWindow* win = g_win[handle];
    NSView* v = g_view[handle];
    if (!win || !v)
        return;
    NSPoint wp = [v convertPoint:NSMakePoint(tx, ty) toView:nil];
    // A full down+up click: a native NSButton fires on the release, not the press.
    for (NSEventType et = NSEventTypeLeftMouseDown;; et = NSEventTypeLeftMouseUp)
        {
        NSEvent* e = [NSEvent mouseEventWithType:et
                                        location:wp
                                   modifierFlags:0
                                       timestamp:0
                                    windowNumber:[win windowNumber]
                                         context:nil
                                     eventNumber:0
                                      clickCount:1
                                        pressure:1.0];
        [NSApp postEvent:e atStart:NO];
        if (et == NSEventTypeLeftMouseUp)
            break;
        }
    }
void ux_ak_post_key(int ch)
    {
    NSString* s = [NSString stringWithFormat:@"%C", (unichar)ch];
    NSEvent* e = [NSEvent keyEventWithType:NSEventTypeKeyDown
                                  location:NSMakePoint(0, 0)
                             modifierFlags:0
                                 timestamp:0
                              windowNumber:0
                                   context:nil
                                characters:s
               charactersIgnoringModifiers:s
                                 isARepeat:NO
                                   keyCode:0];
    [NSApp postEvent:e atStart:NO];
    }
int ux_ak_next_event(int timeoutMs, int* kind, int* x, int* y, int* key)
    {
    /* The headless pump runs once a turn and nothing else drains a pool here: anything AppKit
     * autoreleases during the turn is released at the end of this one. */
    @autoreleasepool
        {
        *kind = 0;
        *x = 0;
        *y = 0;
        *key = 0;
        // headless resize
        if (g_pendingResize > 0)
            {
            g_pendingResize--;
            *kind = 9;
            *x = g_pendingResizeHandle;
            return 9;
            }
        // A frame clock turns this poll into the clock's own period: the deadline IS the wait, so a
        // headless turn comes round when the app asked rather than on the toolkit's default poll.  The
        // extra run-loop pass below stays with the default poll only -- with a deadline it would put
        // its own wait in FRONT of the deadline and make a turn cost twice what was asked for.
        double secs = 0.05;
        if (timeoutMs > 0)
            {
            secs = (double)timeoutMs / 1000.0;
            }
        else
            {
            [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode
                                     beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
            }
        NSEvent* e = [NSApp nextEventMatchingMask:NSEventMaskAny
                                        untilDate:[NSDate dateWithTimeIntervalSinceNow:secs]
                                           inMode:NSDefaultRunLoopMode
                                          dequeue:YES];
        if (!e)
            {
            *kind = g_quit ? 8 : 0;
            return *kind;
            }
        NSEventType t = [e type];
        if (t == NSEventTypeLeftMouseDown)
            {
            NSView* v = [[e window] contentView];
            NSPoint p = v ? [v convertPoint:[e locationInWindow] fromView:nil] : [e locationInWindow];
            g_lastMouseWin = ak_handle_of_window([e window]);
            *kind = 1;
            *x = (int)p.x;
            *y = (int)p.y;
            }
        else if (t == NSEventTypeKeyDown)
            {
            NSString* chars = [e characters];
            *kind = 4;
            *key = ([chars length] > 0 ? (int)[chars characterAtIndex:0] : 0);
            }
        else
            {
            [NSApp sendEvent:e];
            *kind = 0;
            }
        return *kind;
        }
    }

// ---- menus (NSMenu).  The menu tree crosses to xtc as void*, so ARC ownership is bridged: the
// bar is __bridge_retained out (xtc holds a +1; menus live for the app), submenus are borrowed. ---
/* Validation (UXMenuBar.setValidator): UXKit is asked (g_menu_open_fn: a title's ordinal, -1 every menu)
 * as a menu of the bar opens -- its delegate's menuNeedsUpdate:, which AppKit sends as tracking starts --
 * and before the bar matches a key equivalent (AKMenuBar's performKeyEquivalent:), so the items' enabled
 * state is the application's answer now when they are shown or fired. */
static void (*g_menu_open_fn)(int);
static char g_menu_title_key;
void ux_ak_set_menu_open_hook(void* fn)
    {
    g_menu_open_fn = (void (*)(int))fn;
    }
@interface AKMenuOpenDelegate : NSObject <NSMenuDelegate>
@end
@implementation AKMenuOpenDelegate
- (void)menuNeedsUpdate:(NSMenu*)menu
    {
    NSNumber* t = objc_getAssociatedObject(menu, &g_menu_title_key);
    if (g_menu_open_fn && t)
        g_menu_open_fn([t intValue]);
    }
@end
static AKMenuOpenDelegate* g_menu_open_delegate; /* an NSMenu holds its delegate weakly */
/* Menu `m` (a title's, or a submenu of it) asks for title `t` as it opens. */
void ux_ak_menu_watch(void* m, int t)
    {
    if (!g_menu_open_delegate)
        g_menu_open_delegate = [[AKMenuOpenDelegate alloc] init];
    NSMenu* menu = (__bridge NSMenu*)m;
    objc_setAssociatedObject(menu, &g_menu_title_key, @(t), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [menu setDelegate:g_menu_open_delegate];
    }
@interface AKMenuBar : NSMenu
@end
@implementation AKMenuBar
- (BOOL)performKeyEquivalent:(NSEvent*)event
    {
    if (g_menu_open_fn && ([event modifierFlags] & (NSEventModifierFlagCommand | NSEventModifierFlagControl | NSEventModifierFlagOption)))
        g_menu_open_fn(-1);
    return [super performKeyEquivalent:event];
    }
@end
void* ux_ak_menu_new(void)
    {
    return (__bridge_retained void*)[[AKMenuBar alloc] initWithTitle:@""];
    }
void* ux_ak_menu_add_title(void* bar, const char* title)
    {
    NSMenu* b = (__bridge NSMenu*)bar;
    NSString* t = ak_ns(title);
    NSMenuItem* it = [[NSMenuItem alloc] initWithTitle:t action:NULL keyEquivalent:@""];
    NSMenu* sub = [[NSMenu alloc] initWithTitle:t];
    [sub setAutoenablesItems:NO];
    [it setSubmenu:sub];        // item retains sub
    [b addItem:it];             // bar retains it
    return (__bridge void*)sub; // borrowed (owned by the item chain, which the bar keeps alive)
    }
/* A submenu's item in menu `sub`: its tag (so it can be enabled), and its own menu, returned borrowed
 * as ux_ak_menu_add_title's is. */
void* ux_ak_menu_add_submenu(void* sub, const char* title, int tag, int disabled)
    {
    NSMenu* s = (__bridge NSMenu*)sub;
    NSString* t = ak_ns(title);
    NSMenuItem* it = [[NSMenuItem alloc] initWithTitle:t action:NULL keyEquivalent:@""];
    NSMenu* child = [[NSMenu alloc] initWithTitle:t];
    [child setAutoenablesItems:NO];
    [it setTag:tag];
    [it setSubmenu:child];
    [it setEnabled:(disabled ? NO : YES)];
    [s addItem:it];
    return (__bridge void*)child;
    }
void ux_ak_menu_add_item(void* sub, const char* text, int tag, int checked, int disabled, int sep)
    {
    NSMenu* s = (__bridge NSMenu*)sub;
    if (sep)
        {
        [s addItem:[NSMenuItem separatorItem]];
        return;
        }
    NSMenuItem* it = [[NSMenuItem alloc]
        initWithTitle:ak_ns(text)
               action:sel_registerName("xgMenu:")
        keyEquivalent:@""];
    [it setTag:tag];
    [it setTarget:ak_menu_target()];
    [it setState:(checked ? NSControlStateValueOn : NSControlStateValueOff)];
    [it setEnabled:(disabled ? NO : YES)];
    [s addItem:it];
    }
/* A menu item's shortcut: Command (and Shift) with `key`, an uppercase letter or a mark.  AppKit
 * matches it before the window's keyDown:, so the toolkit never sees the key as typing. */
void ux_ak_menu_item_key(void* sub, int tag, int key, int shift)
    {
    NSMenuItem* it = [(__bridge NSMenu*)sub itemWithTag:tag];
    if (!it || key <= 0)
        return;
    /* lower case for Command alone; with Shift, the upper-case letter, which is what the event's
     * charactersIgnoringModifiers holds (it keeps Shift) */
    unichar c = (unichar)((!shift && key >= 'A' && key <= 'Z') ? key + 32 : key);
    [it setKeyEquivalent:[NSString stringWithCharacters:&c length:1]];
    [it setKeyEquivalentModifierMask:NSEventModifierFlagCommand | (shift ? NSEventModifierFlagShift : 0)];
    }
/* The key equivalent for a shortcut's key byte (UXMenuKey: a character, or a UX_MK_* key). */
static unichar ak_menu_key_char(int key)
    {
    switch (key)
        {
        case 0x08: return NSDeleteCharacter; /* the Delete key (⌫) types 0x7F, and the menu matches characters */
        case 0x09: return NSTabCharacter;
        case 0x0D: return NSCarriageReturnCharacter;
        case 0x1B: return 0x1B;
        case 0x7F: return NSDeleteFunctionKey;
        case 0x80: return NSUpArrowFunctionKey;
        case 0x81: return NSDownArrowFunctionKey;
        case 0x82: return NSLeftArrowFunctionKey;
        case 0x83: return NSRightArrowFunctionKey;
        case 0x84: return NSHomeFunctionKey;
        case 0x85: return NSEndFunctionKey;
        case 0x86: return NSPageUpFunctionKey;
        case 0x87: return NSPageDownFunctionKey;
        default: break;
        }
    if (key >= 0x90 && key < 0x90 + 12)
        return (unichar)(NSF1FunctionKey + (key - 0x90));
    return (unichar)key;
    }
/* A menu item's shortcut with any modifiers: mods are the toolkit's (UX_MOD_SHIFT $03, _CTRL $04,
 * _ALT $08, _CMD $10), the keys exactly as given.  A letter is the lower-case key equivalent unless
 * Shift is the only other key with Command (as ux_ak_menu_item_key), which AppKit matches either way. */
void ux_ak_menu_item_keymods(void* sub, int tag, int key, int mods)
    {
    NSMenuItem* it = [(__bridge NSMenu*)sub itemWithTag:tag];
    if (!it || key <= 0)
        return;
    int shift = (mods & 0x03) != 0;
    unichar c = ak_menu_key_char(key);
    if (key >= 'A' && key <= 'Z' && !(shift && !(mods & 0x0C)))
        c = (unichar)(key + 32);
    [it setKeyEquivalent:[NSString stringWithCharacters:&c length:1]];
    NSEventModifierFlags f = 0;
    if (mods & 0x10) f |= NSEventModifierFlagCommand;
    if (mods & 0x04) f |= NSEventModifierFlagControl;
    if (mods & 0x08) f |= NSEventModifierFlagOption;
    if (shift) f |= NSEventModifierFlagShift;
    [it setKeyEquivalentModifierMask:f];
    }
/* For tests: the shortcut of the main menu's item titled `title` (any depth): its key equivalent's
 * first character, and its modifier mask as the toolkit's bits ($03 Shift, $04 Control, $08 Option,
 * $10 Command) in *mods.  0 when there is no such item or it has no shortcut. */
static NSMenuItem* ak_find_item(NSMenu* m, NSString* t)
    {
    for (NSMenuItem* it in [m itemArray])
        {
        if ([[it title] isEqualToString:t])
            return it;
        if ([it submenu])
            {
            NSMenuItem* f = ak_find_item([it submenu], t);
            if (f)
                return f;
            }
        }
    return nil;
    }
int ux_ak_test_menu_item_key(const char* title, int* mods)
    {
    NSMenuItem* it = ak_find_item([NSApp mainMenu], ak_ns(title));
    *mods = 0;
    if (!it || [[it keyEquivalent] length] == 0)
        return 0;
    NSEventModifierFlags f = [it keyEquivalentModifierMask];
    *mods = ((f & NSEventModifierFlagShift) ? 0x03 : 0) | ((f & NSEventModifierFlagControl) ? 0x04 : 0) |
            ((f & NSEventModifierFlagOption) ? 0x08 : 0) | ((f & NSEventModifierFlagCommand) ? 0x10 : 0);
    return (int)[[it keyEquivalent] characterAtIndex:0];
    }
/* For tests: a key press with any modifiers offered to the main menu (performKeyEquivalent:), as a
 * real one arrives: `chars` what it types, `bare` the key without modifiers but Shift, `code` its
 * virtual key code.  1 if a menu item took it. */
int ux_ak_test_menu_press_mods(int chars, int bare, int code, int mods)
    {
    unichar c1 = (unichar)chars, c2 = (unichar)bare;
    NSEventModifierFlags f = ((mods & 0x03) ? NSEventModifierFlagShift : 0) | ((mods & 0x04) ? NSEventModifierFlagControl : 0) |
                             ((mods & 0x08) ? NSEventModifierFlagOption : 0) | ((mods & 0x10) ? NSEventModifierFlagCommand : 0);
    NSEvent* e = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:f
                                 timestamp:0 windowNumber:0 context:nil
                                characters:[NSString stringWithCharacters:&c1 length:1]
               charactersIgnoringModifiers:[NSString stringWithCharacters:&c2 length:1]
                                 isARepeat:NO keyCode:(unsigned short)code];
    return [[NSApp mainMenu] performKeyEquivalent:e] ? 1 : 0;
    }
/* For tests: files dropped on window `handle` at (x, y), delivered as a real drop is. */
int ux_ak_test_drop_file(int handle, const char* path, int x, int y)
    {
    if (handle <= 0 || handle >= UX_MAXW || !g_view[handle])
        return 0;
    NSURL* u = [NSURL fileURLWithPath:ak_ns(path)];
    return ak_deliver_files(g_view[handle], @[ u ], NSMakePoint(x, y));
    }
/* For tests: a left button release posted to the event queue after ms, as the system would post the
 * user's, so a drag being followed (ux_ak_drag_next) ends.  The block runs on the main queue, which
 * the tracking run loop mode serves. */
/* For tests: fn called after ms on the main queue, inside whatever loop is running ([NSApp run]). */
void ux_ak_test_after(int ms, void* fn)
    {
    void (*f)(void) = (void (*)(void))fn;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)ms * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
      if (f)
          f();
    });
    }
void ux_ak_test_release_after(int handle, int ms)
    {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)ms * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
      NSWindow* w = (handle > 0 && handle < UX_MAXW) ? g_win[handle] : nil;
      NSEvent* e = [NSEvent mouseEventWithType:NSEventTypeLeftMouseUp location:NSMakePoint(10, 10) modifierFlags:0
                                     timestamp:0 windowNumber:[w windowNumber] context:nil eventNumber:0
                                    clickCount:1 pressure:0];
      [NSApp postEvent:e atStart:NO];
    });
    }
/* For tests: an input event built as AppKit builds one and handed to window handle's content view,
 * as AppKit would hand it.  kind is the toolkit's (1 press, 16 right press, 18 middle press, 11 wheel
 * with ch the pixel delta, 4 key down, 17 key up with ch the character or an NS*FunctionKey); mods
 * are UX_MOD_* bits.  1 if the view took it. */
int ux_ak_test_input(int handle, int kind, int x, int y, int mods, int ch)
    {
    if (handle <= 0 || handle >= UX_MAXW || !g_view[handle])
        return 0;
    NSView* v = g_view[handle];
    NSEventModifierFlags f = ((mods & 0x03) ? NSEventModifierFlagShift : 0) | ((mods & 0x04) ? NSEventModifierFlagControl : 0) |
                             ((mods & 0x08) ? NSEventModifierFlagOption : 0) | ((mods & 0x10) ? NSEventModifierFlagCommand : 0);
    NSPoint w = [v convertPoint:NSMakePoint(x, y) toView:nil];
    NSInteger wn = [[v window] windowNumber];
    if (kind == 4 || kind == 17)
        {
        unichar c = (unichar)ch;
        NSString* str = [NSString stringWithCharacters:&c length:1];
        NSEvent* e = [NSEvent keyEventWithType:(kind == 4 ? NSEventTypeKeyDown : NSEventTypeKeyUp) location:NSZeroPoint
                                 modifierFlags:f timestamp:0 windowNumber:wn context:nil characters:str
                   charactersIgnoringModifiers:str isARepeat:NO keyCode:0];
        if (kind == 4)
            [v keyDown:e];
        else
            [v keyUp:e];
        return 1;
        }
    if (kind == 11)
        {
        /* a pixel scroll: ch = the vertical delta, x/y packed as the point; the horizontal delta
         * rides in the modifiers' high bits (mods >> 8, signed byte times 4) */
        int dx = (signed char)((mods >> 8) & 0xFF) * 4;
        CGEventRef cg = CGEventCreateScrollWheelEvent(NULL, kCGScrollEventUnitPixel, 2, (int32_t)ch, (int32_t)dx);
        /* An event made this way belongs to no window, so AppKit reports its screen point as its
         * locationInWindow: place it where that reads as w.  (CG's origin is the top left.) */
        CGFloat top = NSMaxY([[[NSScreen screens] firstObject] frame]);
        CGEventSetLocation(cg, CGPointMake(w.x, top - w.y));
        NSEvent* e = [NSEvent eventWithCGEvent:cg];
        CFRelease(cg);
        [v scrollWheel:e];
        return 1;
        }
    if (kind == 19)
        {
        /* AppKit has no public way to build a magnify event: this is the dispatch ak_magnify makes */
        if (!g_dispatch)
            return 0;
        g_evMods = 0;
        g_dispatch(19, x, y, AK_WHEEL_PACK(handle, ch));
        return 1;
        }
    NSEventType t = kind == 16 ? NSEventTypeRightMouseDown : kind == 18 ? NSEventTypeOtherMouseDown : NSEventTypeLeftMouseDown;
    NSEvent* e = [NSEvent mouseEventWithType:t location:w modifierFlags:f timestamp:0 windowNumber:wn
                                     context:nil eventNumber:0 clickCount:1 pressure:1];
    if (kind == 16)
        [v rightMouseDown:e];
    else if (kind == 18)
        [v otherMouseDown:e];
    else
        {
        /* no physical button is down: a drag that follows this press waits on the release the test
         * posts, as one following a person's press does */
        g_akTestPress = 1;
        [v mouseDown:e];
        g_akTestPress = 0;
        }
    return 1;
    }
/* For tests: a key press offered to the main menu the way AppKit offers one before keyDown:
 * (performKeyEquivalent:).  1 if a menu item took it. */
int ux_ak_test_menu_press(int key, int cmd, int shift)
    {
    unichar lower = (unichar)((key >= 'A' && key <= 'Z') ? key + 32 : key);
    unichar typed = shift ? (unichar)key : lower;
    NSEventModifierFlags f = (cmd ? NSEventModifierFlagCommand : 0) | (shift ? NSEventModifierFlagShift : 0);
    NSEvent* e = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:f
                                 timestamp:0 windowNumber:0 context:nil
                                characters:[NSString stringWithCharacters:&typed length:1]
               charactersIgnoringModifiers:[NSString stringWithCharacters:&typed length:1] /* keeps Shift, as a real one does */
                                 isARepeat:NO keyCode:0];
    return [[NSApp mainMenu] performKeyEquivalent:e] ? 1 : 0;
    }
/* The standard Edit menu: its items go down the responder chain (no target), so a text field's field
 * editor, a text view and anything else that answers cut:/copy:/paste: takes them.  AppKit sends Cmd-X,
 * C, V, A, Z and Shift-Cmd-Z to a text field only through the main menu's items, so without one a field
 * cannot paste. */
static NSMenuItem* ak_edit_menu(void)
    {
    NSMenuItem* top = [[NSMenuItem alloc] initWithTitle:@"Edit" action:NULL keyEquivalent:@""];
    NSMenu* m = [[NSMenu alloc] initWithTitle:@"Edit"];
    [m addItemWithTitle:@"Undo" action:sel_registerName("undo:") keyEquivalent:@"z"];
    NSMenuItem* redo = [m addItemWithTitle:@"Redo" action:sel_registerName("redo:") keyEquivalent:@"z"];
    [redo setKeyEquivalentModifierMask:(NSEventModifierFlagCommand | NSEventModifierFlagShift)];
    [m addItem:[NSMenuItem separatorItem]];
    [m addItemWithTitle:@"Cut" action:@selector(cut:) keyEquivalent:@"x"];
    [m addItemWithTitle:@"Copy" action:@selector(copy:) keyEquivalent:@"c"];
    [m addItemWithTitle:@"Paste" action:@selector(paste:) keyEquivalent:@"v"];
    [m addItemWithTitle:@"Select All" action:@selector(selectAll:) keyEquivalent:@"a"];
    [top setSubmenu:m];
    return top;
    }
/* Whether a menu bar has an Edit menu of its own: one titled so, or any item that pastes. */
static BOOL ak_has_edit(NSMenu* bar)
    {
    for (NSMenuItem* top in [bar itemArray])
        {
        if ([[top title] isEqualToString:@"Edit"])
            return YES;
        for (NSMenuItem* it in [[top submenu] itemArray])
            if ([it action] == @selector(paste:))
                return YES;
        }
    return NO;
    }
/* The menu bar an app that sets none gets: the application menu (Hide, Quit) and the Edit menu. */
static void ak_default_menu(void)
    {
    NSMenu* bar = [[NSMenu alloc] initWithTitle:@""];
    NSMenuItem* appItem = [[NSMenuItem alloc] initWithTitle:@"" action:NULL keyEquivalent:@""];
    NSMenu* app = [[NSMenu alloc] initWithTitle:@""];
    NSString* name = [[NSProcessInfo processInfo] processName];
    [app addItemWithTitle:[@"Hide " stringByAppendingString:name] action:@selector(hide:) keyEquivalent:@"h"];
    [app addItem:[NSMenuItem separatorItem]];
    [app addItemWithTitle:[@"Quit " stringByAppendingString:name] action:@selector(terminate:) keyEquivalent:@"q"];
    [appItem setSubmenu:app];
    [bar addItem:appItem];
    [bar addItem:ak_edit_menu()];
    [NSApp setMainMenu:bar];
    }
void ux_ak_menu_set_main(void* bar)
    {
    NSMenu* b = (__bridge NSMenu*)bar;
    /* an app's own menu bar with no Edit menu gets the standard one: after its File menu, as a Mac
     * app's goes, else after its first (the application menu) */
    if (b && !ak_has_edit(b))
        {
        NSInteger at = [b numberOfItems] > 0 ? 1 : 0;
        for (NSInteger i = 1; i < [b numberOfItems]; i++)
            if ([[[b itemAtIndex:i] title] isEqualToString:@"File"])
                {
                at = i + 1;
                break;
                }
        [b insertItem:ak_edit_menu() atIndex:at];
        }
    [NSApp setMainMenu:b];
    }
/* The item tagged `tag` in a menu, its submenus included (to any depth). */
static NSMenuItem* ak_find_tag_in(NSMenu* m, int tag)
    {
    for (NSMenuItem* it in [m itemArray])
        {
        if ([it tag] == tag && ![it isSeparatorItem])
            return it;
        if ([it submenu])
            {
            NSMenuItem* found = ak_find_tag_in([it submenu], tag);
            if (found)
                return found;
            }
        }
    return nil;
    }
static NSMenuItem* ak_find_tag(NSMenu* bar, int tag)
    {
    for (NSMenuItem* top in [bar itemArray])
        {
        NSMenu* sub = [top submenu];
        if (sub)
            {
            NSMenuItem* it = ak_find_tag_in(sub, tag);
            if (it)
                return it;
            }
        }
    return nil;
    }
/* For tests: the main menu's item titled `title`, in any menu or submenu; and where its top menu is. */
static NSMenuItem* ak_find_title_in(NSMenu* m, NSString* t)
    {
    for (NSMenuItem* it in [m itemArray])
        {
        if ([[it title] isEqualToString:t])
            return it;
        if ([it submenu])
            {
            NSMenuItem* found = ak_find_title_in([it submenu], t);
            if (found)
                return found;
            }
        }
    return nil;
    }
/* For tests: the item titled `title` in the main menu, at any depth: 0 none, 1 an item, 2 a submenu's
 * item; +4 if it is enabled; +8 if it is checked; its menu's title (the submenu it is in) into out. */
int ux_ak_test_menu_item_state(const char* title, char* out, int cap)
    {
    if (out && cap > 0)
        out[0] = 0;
    NSMenuItem* it = nil;
    for (NSMenuItem* top in [[NSApp mainMenu] itemArray])
        if ((it = ak_find_title_in([top submenu], ak_ns(title))))
            break;
    if (!it)
        return 0;
    if (out && cap > 0)
        snprintf(out, (size_t)cap, "%s", [[[it menu] title] UTF8String]);
    return ([it submenu] ? 2 : 1) | ([it isEnabled] ? 4 : 0) | ([it state] == NSControlStateValueOn ? 8 : 0);
    }
/* For tests: the item titled `title` picked, as a click on it does (at any depth). 1 if it was there,
 * enabled and picked. */
int ux_ak_test_menubar_pick(const char* title)
    {
    NSMenuItem* it = nil;
    for (NSMenuItem* top in [[NSApp mainMenu] itemArray])
        if ((it = ak_find_title_in([top submenu], ak_ns(title))))
            break;
    if (!it || ![it isEnabled] || [it submenu])
        return 0;
    NSMenu* m = [it menu];
    [m performActionForItemAtIndex:[m indexOfItem:it]];
    return 1;
    }
/* UXMenuItem.setRole / UXMenu.setRole: an item (by tag) made the system's own -- its action the
 * standard one, sent down the responder chain (or to NSApp), and the standard shortcut when it has
 * none -- or a menu (tag -1, by its place) made the Window or Help menu. */
void ux_ak_menu_role(void* bar, int titleOrd, int tag, const char* role)
    {
    NSMenu* b = (__bridge NSMenu*)bar;
    NSString* r = ak_ns(role);
    if (tag < 0)
        {
        if (titleOrd < 0 || titleOrd >= [b numberOfItems])
            return;
        NSMenu* sub = [[b itemAtIndex:titleOrd] submenu];
        if ([r isEqualToString:@"windows"])
            [NSApp setWindowsMenu:sub];
        else if ([r isEqualToString:@"help"])
            [NSApp setHelpMenu:sub];
        return;
        }
    NSMenuItem* it = ak_find_tag(b, tag);
    if (!it)
        return;
    static const struct { const char* role; const char* sel; const char* key; NSEventModifierFlags mods; } roles[] = {
        { "about", "orderFrontStandardAboutPanel:", "", 0 },
        { "hide", "hide:", "h", NSEventModifierFlagCommand },
        { "hideOthers", "hideOtherApplications:", "h", NSEventModifierFlagCommand | NSEventModifierFlagOption },
        { "showAll", "unhideAllApplications:", "", 0 },
        { "quit", "terminate:", "q", NSEventModifierFlagCommand },
        { "minimize", "performMiniaturize:", "m", NSEventModifierFlagCommand },
        { "zoom", "performZoom:", "", 0 },
        { "front", "arrangeInFront:", "", 0 },
        { "fullscreen", "toggleFullScreen:", "f", NSEventModifierFlagCommand | NSEventModifierFlagControl },
        { "toggleToolbar", "toggleToolbarShown:", "t", NSEventModifierFlagCommand | NSEventModifierFlagOption },
        { "undo", "undo:", "z", NSEventModifierFlagCommand },
        { "redo", "redo:", "z", NSEventModifierFlagCommand | NSEventModifierFlagShift },
        { "cut", "cut:", "x", NSEventModifierFlagCommand },
        { "copy", "copy:", "c", NSEventModifierFlagCommand },
        { "paste", "paste:", "v", NSEventModifierFlagCommand },
        { "selectAll", "selectAll:", "a", NSEventModifierFlagCommand },
    };
    for (size_t i = 0; i < sizeof roles / sizeof roles[0]; i++)
        {
        if (![r isEqualToString:@(roles[i].role)])
            continue;
        [it setTarget:nil]; /* the responder chain: the focused field, the window, NSApp */
        [it setAction:sel_registerName(roles[i].sel)];
        if ([[it keyEquivalent] length] == 0 && roles[i].key[0])
            {
            [it setKeyEquivalent:@(roles[i].key)];
            [it setKeyEquivalentModifierMask:roles[i].mods];
            }
        return;
        }
    }
/* For tests: the action of the main menu's item titled `title` ("" when there is none), and where
 * its top menu is in the bar (-1). */
int ux_ak_test_menu_action(const char* title, char* out, int cap)
    {
    if (out && cap > 0)
        out[0] = 0;
    NSString* t = ak_ns(title);
    NSMenu* bar = [NSApp mainMenu];
    for (NSInteger i = 0; i < [bar numberOfItems]; i++)
        for (NSMenuItem* it in [[[bar itemAtIndex:i] submenu] itemArray])
            if ([[it title] isEqualToString:t])
                {
                if (out && cap > 0)
                    snprintf(out, (size_t)cap, "%s", [it action] ? sel_getName([it action]) : "");
                return (int)i;
                }
    return -1;
    }
/* For tests: the main menu's top-level titles, joined with commas. */
void ux_ak_test_menubar_titles(char* out, int cap)
    {
    NSMutableArray* a = [NSMutableArray array];
    for (NSMenuItem* top in [[NSApp mainMenu] itemArray])
        [a addObject:[top title]];
    snprintf(out, (size_t)cap, "%s", [[a componentsJoinedByString:@","] UTF8String]);
    }
/* For tests: whether NSApp's Window menu is the menu bar's menu at `titleOrd`. */
int ux_ak_test_windows_menu(int titleOrd)
    {
    NSMenu* bar = [NSApp mainMenu];
    return titleOrd >= 0 && titleOrd < [bar numberOfItems] && [NSApp windowsMenu] == [[bar itemAtIndex:titleOrd] submenu];
    }
/* A built bar's item (any depth) takes a new shortcut, in place; key 0 clears it. */
/* A shortcut being recorded (on 1): the views with the keyboard take every key equivalent, which then
 * never reaches the main menu.  The method is put on the view classes here too, as the Edit hook does,
 * so it is there whether or not that hook was set. */
void ux_ak_menu_suspend(int on)
    {
    g_menu_suspended = on;
    Class cs[2] = { [AKFocusProxy class], ak_view_class() };
    for (int i = 0; i < 2; i++)
        class_addMethod(cs[i], @selector(performKeyEquivalent:), (IMP)ak_edit_key_equivalent, "c@:@");
    }
/* For tests: a key press with modifiers (UX_MOD_*, $01|$02 Shift, $04 Control, $08 Option, $10 Command) offered
 * as NSApp offers a key equivalent: to window `handle`'s views first, then the main menu.  1 the window
 * took it, 2 the menu did, 0 neither. */
int ux_ak_test_window_key_mods(int handle, int chars, int bare, int code, int mods)
    {
    if (handle <= 0 || handle >= UX_MAXW || !g_win[handle])
        return 0;
    NSEventModifierFlags f = 0;
    if (mods & 3) f |= NSEventModifierFlagShift;
    if (mods & 4) f |= NSEventModifierFlagControl;
    if (mods & 8) f |= NSEventModifierFlagOption;
    if (mods & 16) f |= NSEventModifierFlagCommand;
    unichar c = (unichar)chars, b = (unichar)bare;
    NSEvent* e = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:f timestamp:0
                              windowNumber:[g_win[handle] windowNumber] context:nil
                                characters:[NSString stringWithCharacters:&c length:1]
               charactersIgnoringModifiers:[NSString stringWithCharacters:&b length:1]
                                 isARepeat:NO keyCode:(unsigned short)code];
    if ([g_win[handle] performKeyEquivalent:e])
        return 1;
    return [[NSApp mainMenu] performKeyEquivalent:e] ? 2 : 0;
    }
void ux_ak_menu_set_keymods(void* bar, int tag, int key, int mods)
    {
    NSMenuItem* it = ak_find_tag((__bridge NSMenu*)bar, tag);
    if (!it)
        return;
    if (key <= 0)
        {
        [it setKeyEquivalent:@""];
        [it setKeyEquivalentModifierMask:0];
        return;
        }
    int shift = (mods & 0x03) != 0;
    unichar c = ak_menu_key_char(key);
    if (key >= 'A' && key <= 'Z' && !(shift && !(mods & 0x0C)))
        c = (unichar)(key + 32);
    [it setKeyEquivalent:[NSString stringWithCharacters:&c length:1]];
    NSEventModifierFlags f = 0;
    if (mods & 0x10) f |= NSEventModifierFlagCommand;
    if (mods & 0x04) f |= NSEventModifierFlagControl;
    if (mods & 0x08) f |= NSEventModifierFlagOption;
    if (shift) f |= NSEventModifierFlagShift;
    [it setKeyEquivalentModifierMask:f];
    }
void ux_ak_menu_check(void* bar, int tag, int on)
    {
    NSMenuItem* it = ak_find_tag((__bridge NSMenu*)bar, tag);
    if (it)
        [it setState:(on ? NSControlStateValueOn : NSControlStateValueOff)];
    }
void ux_ak_menu_enable(void* bar, int tag, int on)
    {
    NSMenuItem* it = ak_find_tag((__bridge NSMenu*)bar, tag);
    if (it)
        [it setEnabled:(on ? YES : NO)];
    }
/* A built bar's item retitled in place (UXMenuItem.setTitle, pushed as its menu opens). */
void ux_ak_menu_set_title(void* bar, int tag, const char* title)
    {
    NSMenuItem* it = ak_find_tag((__bridge NSMenu*)bar, tag);
    if (it && title)
        [it setTitle:ak_ns(title)];
    }
/* For tests: the title of the main menu's item with this tag ("" when there is none). */
void ux_ak_test_menu_title(void* bar, int tag, char* out, int cap)
    {
    if (out && cap > 0)
        out[0] = 0;
    NSMenuItem* it = ak_find_tag((__bridge NSMenu*)bar, tag);
    if (it && out && cap > 0)
        snprintf(out, (size_t)cap, "%s", [[it title] UTF8String]);
    }

// ---- a modal alert (NSAlert) ----------------------------------------------------------------
int ux_ak_alert(int icon, const char* lines, const char* buttons, int defaultBtn)
    {
    NSAlert* a = [[NSAlert alloc] init];
    [a setAlertStyle:(icon >= 3 ? NSAlertStyleCritical : NSAlertStyleInformational)];
    NSArray* ls = [ak_ns(lines) componentsSeparatedByString:@"|"];
    [a setMessageText:[ls count] > 0 ? ls[0] : @""];
    if ([ls count] > 1)
        {
        NSRange r = NSMakeRange(1, [ls count] - 1);
        [a setInformativeText:[[ls subarrayWithRange:r] componentsJoinedByString:@"\n"]];
        }
    NSArray* bs = [ak_ns(buttons) componentsSeparatedByString:@"|"];
    for (NSString* b in bs)
        [a addButtonWithTitle:b];
    return (int)([a runModal] - NSAlertFirstButtonReturn) + 1;
    }

// A native NSOpenPanel.  Writes the chosen path (UTF-8) into out and returns 1; returns 0 on Cancel.
int ux_ak_open_panel(const char* prompt, const char* startDir, char* out, int outCap)
    {
    if (!g_interactive)
        return 0;
    NSOpenPanel* p = [NSOpenPanel openPanel];
    [p setCanChooseFiles:YES];
    [p setCanChooseDirectories:NO];
    [p setAllowsMultipleSelection:NO];
    if (prompt && *prompt)
        [p setPrompt:ak_ns(prompt)];
    if (startDir && *startDir)
        [p setDirectoryURL:[NSURL fileURLWithPath:ak_ns(startDir)]];
    if ([p runModal] != NSModalResponseOK)
        return 0;
    NSString* path = [[p URL] path];
    if (!path)
        return 0;
    strncpy(out, [path UTF8String], outCap - 1);
    out[outCap - 1] = 0;
    return 1;
    }

// NSSavePanel: the name field starts as defaultName, and the panel itself asks before replacing.
int ux_ak_save_panel(const char* prompt, const char* startDir, const char* defaultName, char* out, int outCap)
    {
    if (!g_interactive)
        return 0;
    NSSavePanel* p = [NSSavePanel savePanel];
    [p setCanCreateDirectories:YES];
    if (prompt && *prompt)
        [p setMessage:ak_ns(prompt)];
    if (startDir && *startDir)
        [p setDirectoryURL:[NSURL fileURLWithPath:ak_ns(startDir)]];
    if (defaultName && *defaultName)
        [p setNameFieldStringValue:ak_ns(defaultName)];
    if ([p runModal] != NSModalResponseOK)
        return 0;
    NSString* path = [[p URL] path];
    if (!path)
        return 0;
    strncpy(out, [path UTF8String], outCap - 1);
    out[outCap - 1] = 0;
    return 1;
    }

// ---- a native colour picker (NSColorPanel, run modally) -------------------------------------
// NSColorPanel is a shared, non-modal panel, so give it an accessory view with OK/Cancel and run a
// modal session around it; the buttons end the session.  Returns 1 + the chosen sRGB, or 0 on Cancel.
@interface UXColorDone : NSObject
- (void)ok:(id)sender;
- (void)cancel:(id)sender;
@end
@implementation UXColorDone
- (void)ok:(id)sender
    {
    [NSApp stopModalWithCode:1];
    }
- (void)cancel:(id)sender
    {
    [NSApp stopModalWithCode:0];
    }
@end

int ux_ak_color_panel(int r, int g, int b, int* outR, int* outG, int* outB)
    {
    if (!g_interactive)
        return 0;
    NSColorPanel* cp = [NSColorPanel sharedColorPanel];
    [cp setShowsAlpha:NO];
    [cp setColor:[NSColor colorWithSRGBRed:r / 255.0 green:g / 255.0 blue:b / 255.0 alpha:1.0]];

    UXColorDone* done = [[UXColorDone alloc] init];
    NSView* acc = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 240, 40)];
    NSButton* cancel = [[NSButton alloc] initWithFrame:NSMakeRect(20, 6, 100, 30)];
    [cancel setTitle:@"Cancel"];
    [cancel setBezelStyle:NSBezelStyleRounded];
    [cancel setTarget:done];
    [cancel setAction:@selector(cancel:)];
    NSButton* ok = [[NSButton alloc] initWithFrame:NSMakeRect(128, 6, 100, 30)];
    [ok setTitle:@"Select"];
    [ok setBezelStyle:NSBezelStyleRounded];
    [ok setKeyEquivalent:@"\r"];
    [ok setTarget:done];
    [ok setAction:@selector(ok:)];
    [acc addSubview:cancel];
    [acc addSubview:ok];
    [cp setAccessoryView:acc];
    [cp makeKeyAndOrderFront:nil];

    NSInteger rc = [NSApp runModalForWindow:cp];
    [cp setAccessoryView:nil];
    [cp orderOut:nil];
    if (rc != 1)
        return 0;
    NSColor* c = [[cp color] colorUsingColorSpace:[NSColorSpace sRGBColorSpace]];
    *outR = (int)([c redComponent] * 255.0 + 0.5);
    *outG = (int)([c greenComponent] * 255.0 + 0.5);
    *outB = (int)([c blueComponent] * 255.0 + 0.5);
    return 1;
    }

// ---- a native font picker (NSFontPanel, run modally) ----------------------------------------
// Like the colour panel: run the shared font panel modally with an OK/Cancel accessory.  The panel drives
// NSFontManager via changeFont:, so we accumulate the selection into `font` and read it back on OK.
@interface UXFontDone : NSObject
@property(strong) NSFont* font;
@property NSInteger code;
- (void)changeFont:(id)sender;
- (void)ok:(id)sender;
- (void)cancel:(id)sender;
@end
@implementation UXFontDone
// panel change -> new font
- (void)changeFont:(id)sender
    {
    self.font = [sender convertFont:self.font];
    }
- (void)ok:(id)sender
    {
    self.code = 1;
    [NSApp stopModal];
    }
- (void)cancel:(id)sender
    {
    self.code = 0;
    [NSApp stopModal];
    }
@end

int ux_ak_font_panel(const char* inFamily, int inSize, int inBold, int inItalic,
                     char* outFamily, int outCap, int* outSize, int* outBold, int* outItalic)
    {
    if (!g_interactive)
        return 0;
    NSFontManager* fm = [NSFontManager sharedFontManager];
    CGFloat sz = inSize > 0 ? inSize : 12;
    NSFont* init = [NSFont fontWithName:ak_ns(inFamily) size:sz];
    if (!init)
        init = [NSFont systemFontOfSize:sz];
    NSFontTraitMask tr = 0;
    if (inBold)
        tr |= NSBoldFontMask;
    if (inItalic)
        tr |= NSItalicFontMask;
    if (tr)
        init = [fm convertFont:init toHaveTrait:tr];

    UXFontDone* done = [[UXFontDone alloc] init];
    done.font = init;
    done.code = 0;
    [fm setAction:@selector(changeFont:)];
    [fm setTarget:done]; // route the panel's changeFont: to us
    [fm setSelectedFont:init isMultiple:NO];

    NSFontPanel* fp = [fm fontPanel:YES];
    NSView* acc = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 240, 40)];
    NSButton* cancel = [[NSButton alloc] initWithFrame:NSMakeRect(20, 6, 100, 30)];
    [cancel setTitle:@"Cancel"];
    [cancel setBezelStyle:NSBezelStyleRounded];
    [cancel setTarget:done];
    [cancel setAction:@selector(cancel:)];
    NSButton* ok = [[NSButton alloc] initWithFrame:NSMakeRect(128, 6, 100, 30)];
    [ok setTitle:@"Select"];
    [ok setBezelStyle:NSBezelStyleRounded];
    [ok setKeyEquivalent:@"\r"];
    [ok setTarget:done];
    [ok setAction:@selector(ok:)];
    [acc addSubview:cancel];
    [acc addSubview:ok];
    [fp setAccessoryView:acc];
    [fp makeKeyAndOrderFront:nil];

    NSInteger rc = [NSApp runModalForWindow:fp];
    [fp setAccessoryView:nil];
    [fp orderOut:nil];
    [fm setTarget:nil];
    if (rc != 1)
        return 0;

    NSFont* chosen = done.font ? done.font : init;
    const char* fam = [[chosen familyName] UTF8String];
    strncpy(outFamily, fam, outCap - 1);
    outFamily[outCap - 1] = 0;
    *outSize = (int)([chosen pointSize] + 0.5);
    NSFontTraitMask ct = [fm traitsOfFont:chosen];
    *outBold = (ct & NSBoldFontMask) ? 1 : 0;
    *outItalic = (ct & NSItalicFontMask) ? 1 : 0;
    return 1;
    }

// ---- modeless font and colour panels that follow the selection -----------------------------
// The shared NSFontPanel and NSColorPanel, left open: each change the user makes goes straight to
// UXKit (chose), which applies it to the selection; UXKit moves the panel to the selection's font or
// colour as the selection moves (ux_ak_font_panel_set / ux_ak_color_panel_set).
typedef void (*ux_font_chose_fn)(const char* family, int size, int bold, int italic, int underline);
typedef void (*ux_color_chose_fn)(int rgb);

static NSFont* ak_panel_font(const char* family, int size, int bold, int italic)
    {
    CGFloat sz = size > 0 ? size : 13;
    NSFont* f = (family && family[0]) ? [NSFont fontWithName:ak_ns(family) size:sz] : nil;
    if (!f && family && family[0])
        f = [[NSFontManager sharedFontManager] fontWithFamily:ak_ns(family) traits:0 weight:5 size:sz];
    if (!f)
        f = [NSFont systemFontOfSize:sz];
    NSFontTraitMask tr = 0;
    if (bold)
        tr |= NSBoldFontMask;
    if (italic)
        tr |= NSItalicFontMask;
    if (tr)
        f = [[NSFontManager sharedFontManager] convertFont:f toHaveTrait:tr];
    return f;
    }

@interface UXFontFollow : NSObject
@property(strong) NSFont* font;
@property int underline;
@property void* chose;
@end
@implementation UXFontFollow
- (void)tell
    {
    if (!self.chose || !self.font)
        return;
    NSFontTraitMask t = [[NSFontManager sharedFontManager] traitsOfFont:self.font];
    ((ux_font_chose_fn)self.chose)([[self.font familyName] UTF8String], (int)([self.font pointSize] + 0.5),
                                   (t & NSBoldFontMask) ? 1 : 0, (t & NSItalicFontMask) ? 1 : 0, self.underline);
    }
// the panel's family, face and size
- (void)changeFont:(id)sender
    {
    self.font = [sender convertFont:self.font];
    [self tell];
    }
// the panel's underline (and other text attributes)
- (void)changeAttributes:(id)sender
    {
    NSDictionary* was = @{NSUnderlineStyleAttributeName : @(self.underline ? NSUnderlineStyleSingle : 0)};
    NSDictionary* now = [sender convertAttributes:was];
    self.underline = [now[NSUnderlineStyleAttributeName] integerValue] != 0 ? 1 : 0;
    [self tell];
    }
- (NSFontPanelModeMask)validModesForFontPanel:(NSFontPanel*)panel
    {
    return NSFontPanelModeMaskFace | NSFontPanelModeMaskSize | NSFontPanelModeMaskCollection | NSFontPanelModeMaskUnderlineEffect;
    }
@end

@interface UXColorFollow : NSObject
@property void* chose;
- (void)colorChanged:(id)sender;
@end
@implementation UXColorFollow
- (void)colorChanged:(id)sender
    {
    if (!self.chose)
        return;
    NSColor* c = [[(NSColorPanel*)sender color] colorUsingColorSpace:[NSColorSpace sRGBColorSpace]];
    if (!c)
        return;
    int r = (int)([c redComponent] * 255.0 + 0.5), g = (int)([c greenComponent] * 255.0 + 0.5), b = (int)([c blueComponent] * 255.0 + 0.5);
    ((ux_color_chose_fn)self.chose)((r << 16) | (g << 8) | b);
    }
@end

static UXFontFollow* g_fontFollow;   // the panels' targets are weak: kept here
static UXColorFollow* g_colorFollow;

int ux_ak_font_panel_show(const char* family, int size, int bold, int italic, void* chose)
    {
    if (!g_fontFollow)
        g_fontFollow = [[UXFontFollow alloc] init];
    g_fontFollow.chose = chose;
    g_fontFollow.font = ak_panel_font(family, size, bold, italic);
    NSFontManager* fm = [NSFontManager sharedFontManager];
    [fm setTarget:g_fontFollow];
    [fm setAction:@selector(changeFont:)];
    [fm setSelectedFont:g_fontFollow.font isMultiple:NO];
    NSFontPanel* fp = [fm fontPanel:YES];
    [fp setAccessoryView:nil];
    [fp orderFront:nil];
    return 1;
    }
void ux_ak_font_panel_set(const char* family, int size, int bold, int italic)
    {
    if (!g_fontFollow)
        return;
    g_fontFollow.font = ak_panel_font(family, size, bold, italic);
    [[NSFontManager sharedFontManager] setSelectedFont:g_fontFollow.font isMultiple:NO];
    }
int ux_ak_font_panel_visible(void)
    {
    NSFontPanel* fp = [[NSFontManager sharedFontManager] fontPanel:NO];
    return (fp && [fp isVisible]) ? 1 : 0;
    }
// For tests: a change made through the font manager, as the panel makes one -- the family and size
// set, then bold or italic added through addFontTrait:, which sends changeFont: to the panel's target.
void ux_ak_test_font_panel_pick(const char* family, int size, int bold, int italic)
    {
    if (!g_fontFollow)
        return;
    NSFontManager* fm = [NSFontManager sharedFontManager];
    g_fontFollow.font = ak_panel_font(family, size, 0, 0);
    [fm setSelectedFont:g_fontFollow.font isMultiple:NO];
    [g_fontFollow tell];
    NSMenuItem* trait = [[NSMenuItem alloc] initWithTitle:@"" action:nil keyEquivalent:@""];
    if (bold)
        {
        [trait setTag:NSBoldFontMask];
        [fm addFontTrait:trait];
        }
    if (italic)
        {
        [trait setTag:NSItalicFontMask];
        [fm addFontTrait:trait];
        }
    }

int ux_ak_color_panel_show(int rgb, void* chose)
    {
    if (!g_colorFollow)
        g_colorFollow = [[UXColorFollow alloc] init];
    g_colorFollow.chose = chose;
    NSColorPanel* cp = [NSColorPanel sharedColorPanel];
    [cp setAccessoryView:nil];
    [cp setTarget:nil];
    [cp setColor:[NSColor colorWithSRGBRed:((rgb >> 16) & 255) / 255.0 green:((rgb >> 8) & 255) / 255.0 blue:(rgb & 255) / 255.0 alpha:1]];
    [cp setTarget:g_colorFollow];
    [cp setAction:@selector(colorChanged:)];
    [cp setContinuous:YES];
    [cp orderFront:nil];
    return 1;
    }
void ux_ak_color_panel_set(int rgb)
    {
    if (![NSColorPanel sharedColorPanelExists])
        return;
    NSColorPanel* cp = [NSColorPanel sharedColorPanel];
    [cp setTarget:nil]; // showing the selection's colour is not a change to apply
    [cp setColor:[NSColor colorWithSRGBRed:((rgb >> 16) & 255) / 255.0 green:((rgb >> 8) & 255) / 255.0 blue:(rgb & 255) / 255.0 alpha:1]];
    [cp setTarget:g_colorFollow];
    }
int ux_ak_color_panel_visible(void)
    {
    return ([NSColorPanel sharedColorPanelExists] && [[NSColorPanel sharedColorPanel] isVisible]) ? 1 : 0;
    }
// For tests: the panel's colour changed and its action sent to its target, as a user's change is.
void ux_ak_test_color_panel_pick(int rgb)
    {
    NSColorPanel* cp = [NSColorPanel sharedColorPanel];
    [cp setTarget:nil];
    [cp setColor:[NSColor colorWithSRGBRed:((rgb >> 16) & 255) / 255.0 green:((rgb >> 8) & 255) / 255.0 blue:(rgb & 255) / 255.0 alpha:1]];
    [cp setTarget:g_colorFollow];
    [NSApp sendAction:@selector(colorChanged:) to:g_colorFollow from:cp]; // the panel's own target/action
    }

// ---- native controls (option A: real AppKit widgets overlaying the shadow tree) -------------
// Interactive mode replaces drawn button/field imitations with real NSButton/NSTextField subviews
// for genuine native look + feel.  A control's click/edit routes back into the toolkit (a button
// forwards a synthetic click at its centre, so the shadow node's UXControl fires unchanged), so app
// source is untouched.  Keyed by (window handle, tree node index).
static id g_button_target = 0;
typedef void (*ux_ctlfire_fn)(int handle, int node);
static ux_ctlfire_fn g_control_fire = 0;
void ux_ak_set_control_fire(void* fn)
    {
    g_control_fire = (ux_ctlfire_fn)fn;
    }

// A value-carrying variant, for controls whose "action" reports a NUMBER (slider/stepper/popup/
// segmented): (handle, node, integerValue).  Live, not deferred — a slider drag needs each step.
typedef void (*ux_valuechanged_fn)(int handle, int node, int value);
static ux_valuechanged_fn g_value_changed = 0;
static id g_value_target = 0;
void ux_ak_set_value_changed(void* fn)
    {
    g_value_changed = (ux_valuechanged_fn)fn;
    }
static void ak_value_action(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id sender)
    {
    int tag = (int)[(NSControl*)sender tag];
    int v; // "value" means index for a popup/segmented
    if ([sender isKindOfClass:[NSPopUpButton class]])
        v = (int)[(NSPopUpButton*)sender indexOfSelectedItem];
    else if ([sender isKindOfClass:[NSSegmentedControl class]])
        v = (int)[(NSSegmentedControl*)sender selectedSegment];
    else
        v = (int)[(NSControl*)sender integerValue];
    if (g_value_changed)
        g_value_changed(AK_TAG_H(tag), AK_TAG_N(tag), v);
    }
static id ak_value_target(void)
    {
    if (g_value_target)
        return g_value_target;
    Class c = objc_allocateClassPair([NSObject class], "UXValueTarget", 0);
    class_addMethod(c, sel_registerName("xgVal:"), (IMP)ak_value_action, "v@:@");
    objc_registerClassPair(c);
    g_value_target = [[c alloc] init];
    return g_value_target;
    }
static void ak_place_centred(NSView* v, int x, int y, int w, int h);
// A native NSSlider bound to the peer UXSlider by (handle,node) tag.
void ux_ak_make_slider(int handle, int node, int x, int y, int w, int h, int lo, int hi, int val)
    {
    NSView* content = g_view[handle];
    if (!content || node < 0 || node >= UX_MAXN)
        return;
    NSSlider* s = [[NSSlider alloc] initWithFrame:NSMakeRect(x, y, w, h)];
    [s setMinValue:lo];
    [s setMaxValue:hi];
    [s setIntegerValue:val];
    [s setContinuous:YES]; // fire during the drag, not only on release
    ak_place_centred(s, x, y, w, h);
    [s setTag:(AK_TAG(handle, node))];
    [s setTarget:ak_value_target()];
    [s setAction:sel_registerName("xgVal:")];
    [content addSubview:s];
    g_ctl[handle][node] = s;
    }
void ux_ak_set_slider_value(int handle, int node, int val)
    {
    if (handle < 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN)
        return;
    id c = g_ctl[handle][node];
    if ([c isKindOfClass:[NSSlider class]])
        {
        [(NSSlider*)c setIntegerValue:val];
        }
    }
// A native NSPopUpButton bound to the peer UXPopUpButton.
void ux_ak_make_popup(int handle, int node, int x, int y, int w, int h)
    {
    NSView* content = g_view[handle];
    if (!content || node < 0 || node >= UX_MAXN)
        return;
    NSPopUpButton* p = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(x, y, w, h) pullsDown:NO];
    ak_place_centred(p, x, y, w, h);
    [p setTag:(AK_TAG(handle, node))];
    [p setTarget:ak_value_target()];
    [p setAction:sel_registerName("xgVal:")];
    [content addSubview:p];
    g_ctl[handle][node] = p;
    }
void ux_ak_popup_add_item(int handle, int node, const char* title)
    {
    if (handle < 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN)
        return;
    id c = g_ctl[handle][node];
    if ([c isKindOfClass:[NSPopUpButton class]])
        {
        [(NSPopUpButton*)c addItemWithTitle:ak_ns((title ? title : ""))];
        }
    }
void ux_ak_popup_clear(int handle, int node)
    {
    if (handle < 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN)
        return;
    id c = g_ctl[handle][node];
    if ([c isKindOfClass:[NSPopUpButton class]])
        [(NSPopUpButton*)c removeAllItems];
    }
/* For tests: a native popup's item count (-1: none at the node). */
int ux_ak_popup_item_count(int handle, int node)
    {
    if (handle < 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN)
        return -1;
    id c = g_ctl[handle][node];
    return [c isKindOfClass:[NSPopUpButton class]] ? (int)[(NSPopUpButton*)c numberOfItems] : -1;
    }
void ux_ak_popup_select(int handle, int node, int i)
    {
    if (handle < 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN)
        return;
    id c = g_ctl[handle][node];
    if ([c isKindOfClass:[NSPopUpButton class]] && i >= 0)
        {
        [(NSPopUpButton*)c selectItemAtIndex:i];
        }
    }
// A native NSStepper.
void ux_ak_make_stepper(int handle, int node, int x, int y, int w, int h, int lo, int hi, int step, int wraps, int val)
    {
    NSView* content = g_view[handle];
    if (!content || node < 0 || node >= UX_MAXN)
        return;
    NSStepper* s = [[NSStepper alloc] initWithFrame:NSMakeRect(x, y, w, h)];
    [s setMinValue:lo];
    [s setMaxValue:hi];
    [s setIncrement:step];
    [s setValueWraps:(wraps ? YES : NO)];
    [s setIntegerValue:val];
    [s setTag:(AK_TAG(handle, node))];
    [s setTarget:ak_value_target()];
    [s setAction:sel_registerName("xgVal:")];
    [content addSubview:s];
    g_ctl[handle][node] = s;
    }
void ux_ak_set_stepper_value(int handle, int node, int val)
    {
    if (handle < 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN)
        return;
    id c = g_ctl[handle][node];
    if ([c isKindOfClass:[NSStepper class]])
        {
        [(NSStepper*)c setIntegerValue:val];
        }
    }
// A native NSSegmentedControl.
void ux_ak_make_segmented(int handle, int node, int x, int y, int w, int h, int nseg)
    {
    NSView* content = g_view[handle];
    if (!content || node < 0 || node >= UX_MAXN)
        return;
    NSSegmentedControl* sc = [[NSSegmentedControl alloc] initWithFrame:NSMakeRect(x, y, w, h)];
    [sc setSegmentCount:nseg];
    ak_place_centred(sc, x, y, w, h);
    [sc setTag:(AK_TAG(handle, node))];
    [sc setTarget:ak_value_target()];
    [sc setAction:sel_registerName("xgVal:")];
    [content addSubview:sc];
    g_ctl[handle][node] = sc;
    }
// Segments added, removed or relabelled after the control was made: the native control gets the new
// number of segments (their labels and the selection follow from the driver).
// Tests: how many segments a node's native segmented control has (-1: none there).
int ux_ak_test_seg_count(int handle, int node)
    {
    if (handle < 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN)
        return -1;
    id c = g_ctl[handle][node];
    return [c isKindOfClass:[NSSegmentedControl class]] ? (int)[(NSSegmentedControl*)c segmentCount] : -1;
    }
void ux_ak_seg_reset(int handle, int node, int nseg)
    {
    if (handle < 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN)
        return;
    id c = g_ctl[handle][node];
    if ([c isKindOfClass:[NSSegmentedControl class]])
        {
        [(NSSegmentedControl*)c setSegmentCount:nseg];
        }
    }
void ux_ak_seg_set_label(int handle, int node, int seg, const char* label)
    {
    if (handle < 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN)
        return;
    id c = g_ctl[handle][node];
    if ([c isKindOfClass:[NSSegmentedControl class]] && seg >= 0)
        {
        [(NSSegmentedControl*)c setLabel:ak_ns((label ? label : "")) forSegment:seg];
        }
    }
void ux_ak_seg_select(int handle, int node, int seg)
    {
    if (handle < 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN)
        return;
    id c = g_ctl[handle][node];
    if ([c isKindOfClass:[NSSegmentedControl class]] && seg >= 0)
        {
        [(NSSegmentedControl*)c setSelectedSegment:seg];
        }
    }
// A native NSProgressIndicator (output only).
void ux_ak_make_progress(int handle, int node, int x, int y, int w, int h)
    {
    NSView* content = g_view[handle];
    if (!content || node < 0 || node >= UX_MAXN)
        return;
    NSProgressIndicator* p = [[NSProgressIndicator alloc] initWithFrame:NSMakeRect(x, y, w, h)];
    [p setStyle:NSProgressIndicatorStyleBar];
    [p setIndeterminate:NO];
    [p setMinValue:0];
    [p setMaxValue:1000];
    [content addSubview:p];
    g_ctl[handle][node] = p;
    }
void ux_ak_set_progress(int handle, int node, int mille, int indeterminate)
    {
    if (handle < 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN)
        return;
    id c = g_ctl[handle][node];
    if (![c isKindOfClass:[NSProgressIndicator class]])
        return;
    NSProgressIndicator* p = (NSProgressIndicator*)c;
    if (indeterminate)
        {
        [p setIndeterminate:YES];
        [p startAnimation:nil];
        }
    else
        {
        [p setIndeterminate:NO];
        [p setDoubleValue:mille];
        // Force an immediate redraw.  setDoubleValue only marks the bar needsDisplay, and during a
        // native NSSlider's modal drag the runloop is busy tracking the mouse — so the bar's redraw is
        // coalesced and doesn't land until the drag pauses ("drag, wait, it jumps").  [display] draws now.
        [p display];
        }
    }

static void ak_button_action(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id sender)
    {
    // Fire the control's neutral action DIRECTLY (by its (handle,node) tag), not via a synthetic
    // click at the frame centre — the hit-test round-trip was unreliable (Clear never fired, and a
    // checkbox snapped back because its toggle was lost).  Still DEFERRED to the next run-loop cycle:
    // the action may open a modal, and running that nested in AppKit's sendAction: stack corrupts
    // window teardown (a UAF in _openWindows); at the top of the loop it behaves like a normal modal.
    int tag = (int)[(NSButton*)sender tag];
    int handle = AK_TAG_H(tag), node = AK_TAG_N(tag);
    dispatch_async(dispatch_get_main_queue(), ^{
      if (g_control_fire)
          g_control_fire(handle, node);
    });
    }
static id ak_button_target(void)
    {
    if (g_button_target)
        return g_button_target;
    Class c = objc_allocateClassPair([NSObject class], "UXButtonTarget", 0);
    class_addMethod(c, sel_registerName("xgBtn:"), (IMP)ak_button_action, "v@:@");
    objc_registerClassPair(c);
    g_button_target = [[c alloc] init];
    return g_button_target;
    }

/* ── accessibility (UXView.setAccessibility*, UXWindow.syncAccessibility) ───────────────────────────
 * A native control takes its item's label, help, value and role itself.  A drawn view, or a part of
 * one, is an NSAccessibilityElement child of the window's content view at its frame; on every sync
 * the content view's children are its native subviews and these elements. */
static NSMutableArray* g_accEls[UX_MAXW];  /* the elements being built, then shown */
static NSString* g_accLastSaid;
static int g_accSaidCount;
static NSString* ak_acc_role(int role, int drawnWithLabel)
    {
    switch (role)
        {
        case 1: return NSAccessibilityButtonRole;
        case 2: return NSAccessibilityStaticTextRole;
        case 3: return NSAccessibilityImageRole;
        case 4: return @"AXHeading";
        case 5: case 6: case 7: return NSAccessibilityGroupRole;
        default: return drawnWithLabel ? NSAccessibilityStaticTextRole : nil;
        }
    }
static NSString* ak_acc_str(const char* s)
    {
    return s ? ak_ns(s) : nil;
    }
void ux_ak_acc_control(int handle, int node, int role, const char* label, const char* hint, const char* value, const char* roleDesc)
    {
    if (handle <= 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN || !g_ctl[handle][node])
        return;
    NSView* v = g_ctl[handle][node];
    if (label)
        [v setAccessibilityLabel:ak_ns(label)];
    if (hint)
        [v setAccessibilityHelp:ak_ns(hint)];
    if (value)
        [v setAccessibilityValue:ak_ns(value)];
    NSString* r = ak_acc_role(role, 0);
    if (r)
        [v setAccessibilityRole:r];
    if (roleDesc)
        [v setAccessibilityRoleDescription:ak_ns(roleDesc)];
    else if (role == 5)
        [v setAccessibilityRoleDescription:@"alert"];
    }
/* Native controls left out this pass (a label that names a field): not elements, and not listed among
 * the content view's children.  One shown again is put back. */
static unsigned char g_accHid[UX_MAXW][UX_MAXN];
void ux_ak_acc_hide(int handle, int node)
    {
    if (handle > 0 && handle < UX_MAXW && node >= 0 && node < UX_MAXN && g_ctl[handle][node])
        {
        g_accHid[handle][node] = 2;
        [g_ctl[handle][node] setAccessibilityElement:NO];
        }
    }
void ux_ak_acc_begin(int handle)
    {
    if (handle <= 0 || handle >= UX_MAXW)
        return;
    for (int n = 0; n < UX_MAXN; n++)
        if (g_accHid[handle][n])
            g_accHid[handle][n] = 1; /* hidden last pass: kept out only if hidden again */
    g_accEls[handle] = [NSMutableArray array];
    }
/* A drawn part of the app's own (a token, a shape): a screen reader's "press" is a click at its centre
 * and its "show menu" a secondary click there, through the same dispatch as the pointer's, so the
 * view acts on them as it would on the pointer. */
@interface AKPartElement : NSAccessibilityElement
@property(assign, nonatomic) int handle;
@property(assign, nonatomic) int cx;
@property(assign, nonatomic) int cy;
@end
@implementation AKPartElement
- (BOOL)accessibilityPerformPress
    {
    if (!g_dispatch)
        return NO;
    g_evMods = 0;
    g_dispatch(1, self.cx, self.cy, self.handle);
    return YES;
    }
- (BOOL)accessibilityPerformShowMenu
    {
    if (!g_dispatch)
        return NO;
    g_evMods = 0;
    g_dispatch(16, self.cx, self.cy, self.handle); // 16 = UXEventRightMouseDown
    return YES;
    }
@end
/* For tests: a screen reader's press (show 0) or show-menu (show 1) on the drawn part containing
 * (x, y) in window content; 0 when there is none. */
int ux_ak_test_acc_part_action(int handle, int x, int y, int show)
    {
    if (handle <= 0 || handle >= UX_MAXW)
        return 0;
    NSArray* kids = g_accEls[handle]; /* the elements the last pass made */
    for (id k in kids)
        {
        if (![k isKindOfClass:[AKPartElement class]])
            continue;
        AKPartElement* p = (AKPartElement*)k;
        if (abs(p.cx - x) <= 2 && abs(p.cy - y) <= 2)
            return (show ? [p accessibilityPerformShowMenu] : [p accessibilityPerformPress]) ? 1 : 0;
        }
    return 0;
    }
void ux_ak_acc_element(int handle, int x, int y, int w, int h, int role, const char* label, const char* hint, const char* value,
                       const char* roleDesc)
    {
    if (handle <= 0 || handle >= UX_MAXW || !g_view[handle] || !g_accEls[handle])
        return;
    NSView* host = g_view[handle];
    NSAccessibilityElement* e;
    if (role == 7) /* UX_ROLE_CUSTOM: a drawn part, pressed and given a menu as the pointer would */
        {
        AKPartElement* pe = [[AKPartElement alloc] init];
        pe.handle = handle;
        pe.cx = x + w / 2;
        pe.cy = y + h / 2;
        e = pe;
        }
    else
        e = [[NSAccessibilityElement alloc] init];
    [e setAccessibilityParent:host];
    /* the toolkit's frames are top-down; the element's is in the host's own space */
    CGFloat fy = [host isFlipped] ? y : NSHeight([host bounds]) - y - h;
    [e setAccessibilityFrameInParentSpace:NSMakeRect(x, fy, w, h)];
    NSString* r = ak_acc_role(role, label != NULL);
    [e setAccessibilityRole:(r ? r : NSAccessibilityGroupRole)];
    [e setAccessibilityLabel:ak_acc_str(label)];
    [e setAccessibilityHelp:ak_acc_str(hint)];
    /* static text is read from its value: the label stands in when there is none */
    [e setAccessibilityValue:(value ? ak_ns(value) : ([r isEqualToString:NSAccessibilityStaticTextRole] || [r isEqualToString:@"AXHeading"] ? ak_acc_str(label) : nil))];
    if (roleDesc)
        [e setAccessibilityRoleDescription:ak_ns(roleDesc)];
    else if (role == 5)
        [e setAccessibilityRoleDescription:@"alert"];
    [e setAccessibilityElement:YES];
    [g_accEls[handle] addObject:e];
    }
void ux_ak_acc_end(int handle)
    {
    if (handle <= 0 || handle >= UX_MAXW || !g_view[handle] || !g_accEls[handle])
        return;
    NSView* host = g_view[handle];
    NSMutableSet* out = [NSMutableSet set];
    for (int n = 0; n < UX_MAXN; n++)
        {
        if (g_accHid[handle][n] == 2 && g_ctl[handle][n])
            [out addObject:g_ctl[handle][n]];
        else if (g_accHid[handle][n] == 1)
            {
            g_accHid[handle][n] = 0;   /* shown again */
            if (g_ctl[handle][n])
                [g_ctl[handle][n] setAccessibilityElement:YES];
            }
        }
    NSMutableArray* kids = [NSMutableArray array];
    for (NSView* sv in [host subviews])
        if (![out containsObject:sv])
            [kids addObject:sv];
    [kids addObjectsFromArray:g_accEls[handle]];
    [host setAccessibilityChildren:kids];
    }
void ux_ak_acc_announce(int handle, const char* text)
    {
    if (!text)
        return;
    g_accLastSaid = ak_ns(text);
    g_accSaidCount++;
    id target = (handle > 0 && handle < UX_MAXW && g_win[handle]) ? (id)g_win[handle] : (id)NSApp;
    NSAccessibilityPostNotificationWithUserInfo(target, NSAccessibilityAnnouncementRequestedNotification,
                                                @{ NSAccessibilityAnnouncementKey : g_accLastSaid,
                                                   NSAccessibilityPriorityKey : @(NSAccessibilityPriorityHigh) });
    }
/* For tests: a native control's accessibility as "role|label|help|value|roleDescription|element",
 * element 1 when it is an accessibility element, 0 when it is left out. */
int ux_ak_test_acc_control(int handle, int node, char* out, int cap)
    {
    if (cap > 0)
        out[0] = 0;
    if (handle <= 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN || !g_ctl[handle][node])
        return 0;
    NSView* v = g_ctl[handle][node];
    NSString* s = [NSString stringWithFormat:@"%@|%@|%@|%@|%@|%d", [v accessibilityRole] ?: @"", [v accessibilityLabel] ?: @"",
                                             [v accessibilityHelp] ?: @"", [v accessibilityValue] ?: @"", [v accessibilityRoleDescription] ?: @"",
                                             [v isAccessibilityElement] ? 1 : 0];
    snprintf(out, (size_t)cap, "%s", [s UTF8String]);
    return 1;
    }
/* ...whether a native control is among the content view's accessibility children (what VoiceOver walks) */
int ux_ak_test_acc_listed(int handle, int node)
    {
    if (handle <= 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN || !g_ctl[handle][node] || !g_view[handle])
        return -1;
    return [[g_view[handle] accessibilityChildren] containsObject:g_ctl[handle][node]] ? 1 : 0;
    }
/* ...the window's drawn elements, as the content view lists them: how many, and the i-th as
 * "role|label|value|x,y,w,h" (the frame top-down, in the content view). */
int ux_ak_test_acc_elements(int handle)
    {
    if (handle <= 0 || handle >= UX_MAXW || !g_view[handle])
        return -1;
    int n = 0;
    for (id k in [g_view[handle] accessibilityChildren])
        if ([k isKindOfClass:[NSAccessibilityElement class]])
            n++;
    return n;
    }
int ux_ak_test_acc_element(int handle, int i, char* out, int cap)
    {
    if (cap > 0)
        out[0] = 0;
    if (handle <= 0 || handle >= UX_MAXW || !g_view[handle])
        return 0;
    NSView* host = g_view[handle];
    int n = 0;
    for (id k in [host accessibilityChildren])
        {
        if (![k isKindOfClass:[NSAccessibilityElement class]])
            continue;
        if (n++ != i)
            continue;
        NSAccessibilityElement* e = k;
        NSRect f = [e accessibilityFrameInParentSpace];
        CGFloat ty = [host isFlipped] ? f.origin.y : NSHeight([host bounds]) - f.origin.y - f.size.height;
        NSString* s = [NSString stringWithFormat:@"%@|%@|%@|%d,%d,%d,%d", [e accessibilityRole] ?: @"", [e accessibilityLabel] ?: @"",
                                                 [e accessibilityValue] ?: @"", (int)f.origin.x, (int)ty, (int)f.size.width, (int)f.size.height];
        snprintf(out, (size_t)cap, "%s", [s UTF8String]);
        return 1;
        }
    return 0;
    }
/* ...and the announcements: how many so far, the last one's words into out. */
int ux_ak_test_acc_said(char* out, int cap)
    {
    if (cap > 0)
        out[0] = 0;
    if (g_accLastSaid)
        snprintf(out, (size_t)cap, "%s", [g_accLastSaid UTF8String]);
    return g_accSaidCount;
    }
int ux_ak_has_control(int handle, int node)
    {
    return (node >= 0 && node < UX_MAXN && g_ctl[handle][node] != nil) ? 1 : 0;
    }
/* For a gate: press node's native button as a person would, through its action and its tag (run the loop
 * after, ux_ak_run_for: the action fires from the next turn).  0 when the node has no button. */
int ux_ak_test_click(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node) || ![g_ctl[handle][node] isKindOfClass:[NSButton class]])
        return 0;
    [(NSButton*)g_ctl[handle][node] performClick:nil];
    return 1;
    }
// How many native subview controls exist for a window (g_ctl slots) — for verifying realization.
int ux_ak_control_count(int handle)
    {
    if (handle < 0 || handle >= UX_MAXW)
        return 0;
    int n = 0;
    for (int i = 0; i < UX_MAXN; i++)
        {
        if (g_ctl[handle][i])
            n++;
        }
    return n;
    }

// A native NSTextField syncs with the toolkit's field buffer: native edits are written back (so
// field.text() works), and setText from the app is pushed to the field (so e.g. Clear Field shows).
static id g_field_delegate = 0;
static char* g_field_buf[UX_MAXW][UX_MAXN]; // raw ptr to the toolkit's field buffer (not ObjC)
static int g_field_cap[UX_MAXW][UX_MAXN];
static void (*g_field_changed)(int, int) = 0; // -> the neutral field's onChange (handle, node)
void ux_ak_set_field_hooks(void* changed)
    {
    g_field_changed = (void (*)(int, int))changed;
    }
// The same delegate's other half: Return.  controlTextDidEndEditing fires for every way a field
// can lose the focus, so the movement in the notification's userInfo is what says whether the key
// was Return; anything else (a Tab, a click elsewhere, the window closing) is not a submit.
static void (*g_field_submit)(int, int) = 0; // -> the neutral field's onSubmit (handle, node)
static void (*g_field_ended)(int, int, int, int) = 0; // -> the neutral field's onEndEditing (handle, node, press x, y)
void ux_ak_set_field_submit_hooks(void* submitted)
    {
    g_field_submit = (void (*)(int, int))submitted;
    }
void ux_ak_set_field_end_hooks(void* ended)
    {
    g_field_ended = (void (*)(int, int, int, int))ended;
    }
/* A click or Tab into a neutral field: the window's first responder follows (handle, node). */
static void (*g_field_began)(int, int) = 0;
void ux_ak_set_field_begin_hooks(void* began)
    {
    g_field_began = (void (*)(int, int))began;
    }
@interface UXAKField : NSTextField
@end
@implementation UXAKField
- (BOOL)becomeFirstResponder
    {
    BOOL ok = [super becomeFirstResponder];
    if (ok && g_field_began)
        g_field_began(AK_TAG_H((int)[self tag]), AK_TAG_N((int)[self tag]));
    return ok;
    }
@end
@interface UXAKSecureField : NSSecureTextField
@end
@implementation UXAKSecureField
- (BOOL)becomeFirstResponder
    {
    BOOL ok = [super becomeFirstResponder];
    if (ok && g_field_began)
        g_field_began(AK_TAG_H((int)[self tag]), AK_TAG_N((int)[self tag]));
    return ok;
    }
@end
/* Up, Down, Escape and Backspace at the start, offered to the neutral field before the text system acts
 * on them (UXTextField.setOnKey): 1 when its owner took the key. */
static int (*g_field_key)(int, int, int) = 0; // (handle, node, UX_FIELD_KEY_*)
void ux_ak_set_field_key_hooks(void* key)
    {
    g_field_key = (int (*)(int, int, int))key;
    }
static BOOL ak_field_command(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained NSControl* c,
                             __unsafe_unretained NSTextView* tv, SEL cmd)
    {
    if (!g_field_key)
        return NO;
    int k = 0;
    if (cmd == @selector(moveUp:))
        k = 1;
    else if (cmd == @selector(moveDown:))
        k = 2;
    else if (cmd == @selector(cancelOperation:))
        k = 3;
    else if (cmd == @selector(deleteBackward:) && [tv selectedRange].location == 0 && [tv selectedRange].length == 0)
        k = 4;
    else if (cmd == @selector(insertTab:))
        k = 5;
    else if (cmd == @selector(insertBacktab:))
        k = 6;
    else if (cmd == @selector(insertNewline:))
        k = 7;
    if (!k)
        return NO;
    int tag = (int)[c tag];
    return g_field_key(AK_TAG_H(tag), AK_TAG_N(tag), k) ? YES : NO;
    }
/* A field's selection in code points (UXTextField.selectionStart), while it is being edited: the field
 * editor's range counts UTF-16 units, so a surrogate pair is one code point.  0 when the field is not
 * being edited (UXKit keeps the selection then). */
static NSUInteger ak_field_cp_of(NSString* s, NSUInteger u)
    {
    NSUInteger n = 0, len = [s length];
    for (NSUInteger i = 0; i < u && i < len; i++)
        {
        unichar c = [s characterAtIndex:i];
        if (c < 0xDC00 || c >= 0xE000)
            n++;
        }
    return n;
    }
static NSUInteger ak_field_u16_of(NSString* s, NSUInteger cp)
    {
    NSUInteger i = 0, n = 0, len = [s length];
    while (i < len && n < cp)
        {
        unichar c = [s characterAtIndex:i];
        i += (c >= 0xD800 && c < 0xDC00) ? 2 : 1;
        n++;
        }
    return i > len ? len : i;
    }
static NSTextView* ak_field_editing(int handle, int node)
    {
    if (handle <= 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN)
        return nil;
    NSTextField* tf = (NSTextField*)g_ctl[handle][node];
    if (![tf isKindOfClass:[NSTextField class]])
        return nil;
    NSText* ed = [tf currentEditor];
    return [ed isKindOfClass:[NSTextView class]] ? (NSTextView*)ed : nil;
    }
int ux_ak_field_get_selection(int handle, int node, int* start, int* length)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    NSTextView* ed = ak_field_editing(handle, node);
    if (!ed)
        return 0;
    NSRange r = [ed selectedRange];
    NSString* s = [ed string];
    NSUInteger a = ak_field_cp_of(s, r.location);
    *start = (int)a;
    *length = (int)(ak_field_cp_of(s, r.location + r.length) - a);
    return 1;
    }
int ux_ak_field_set_selection(int handle, int node, int start, int length)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    NSTextView* ed = ak_field_editing(handle, node);
    if (!ed)
        return 0;
    NSString* s = [ed string];
    NSUInteger a = ak_field_u16_of(s, (NSUInteger)start), b = ak_field_u16_of(s, (NSUInteger)(start + length));
    [ed setSelectedRange:NSMakeRange(a, b - a)];
    return 1;
    }
/* Typed over the selection as the user types: undoable, and the field's one change notice follows. */
int ux_ak_field_replace_selection(int handle, int node, const char* text)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    NSTextView* ed = ak_field_editing(handle, node);
    if (!ed)
        return 0;
    [ed insertText:ak_ns(text ? text : "") replacementRange:[ed selectedRange]];
    return 1;
    }
/* The app's text into the field now (UXTextField.setText).  While the field is being edited its field
 * editor holds the text the user sees and later commits, so the text goes there; a setStringValue alone
 * would leave the editor showing, and then committing, the old text.  No change notice: the editor's
 * setString is not a user edit.  1 when what the field shows changed, 2 when it already showed it. */
int ux_ak_field_set_text(int handle, int node, const char* text)
    {
    if (handle <= 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN)
        return 0;
    NSTextField* tf = (NSTextField*)g_ctl[handle][node];
    if (![tf isKindOfClass:[NSTextField class]])
        return 0;
    NSString* want = ak_ns(text ? text : "");
    NSTextView* ed = ak_field_editing(handle, node);
    if (ed)
        {
        if ([[ed string] isEqualToString:want])
            return 2;
        [ed setString:want];
        return 1;
        }
    if ([[tf stringValue] isEqualToString:want])
        return 2;
    [tf setStringValue:want];
    return 1;
    }
/* For tests: the text the field's editor holds while the field is being edited (the text on screen). */
int ux_ak_test_field_editor_text(int handle, int node, char* out, int cap)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    if (cap > 0)
        out[0] = 0;
    NSTextView* ed = ak_field_editing(handle, node);
    if (!ed)
        return 0;
    snprintf(out, (size_t)cap, "%s", [[ed string] UTF8String]);
    return 1;
    }
/* For tests: a command performed by the field's editor as a key does (moveLeft:, moveRight:), the user's
 * caret moving; 1 when the field is being edited. */
int ux_ak_test_field_editor_command(int handle, int node, const char* sel)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    NSTextView* ed = ak_field_editing(handle, node);
    if (!ed || !sel)
        return 0;
    [ed doCommandBySelector:sel_registerName(sel)];
    return 1;
    }
/* For tests: a command as the field's editor sends it (moveDown:, cancelOperation:, deleteBackward:),
 * offered to the field's delegate first, as a key does; 1 when the delegate took it. */
int ux_ak_test_field_command(int handle, int node, const char* sel)
    {
    if (node < 0 || node >= UX_MAXN)
        return 0;
    NSTextField* tf = (NSTextField*)g_ctl[handle][node];
    if (!tf || !sel)
        return 0;
    NSTextView* ed = (NSTextView*)[[tf window] fieldEditor:YES forObject:tf];
    if (!ed)
        ed = [[NSTextView alloc] init];
    return [(id)[tf delegate] control:tf textView:ed doCommandBySelector:sel_registerName(sel)] ? 1 : 0;
    }
static void ak_field_changed(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id note)
    {
    NSTextField* tf = [(NSNotification*)note object];
    int tag = (int)[tf tag], handle = AK_TAG_H(tag), node = AK_TAG_N(tag);
    char* buf = g_field_buf[handle][node];
    int cap = g_field_cap[handle][node];
    if (!buf || cap <= 0)
        return;
    const char* s = [[tf stringValue] UTF8String];
    if (!s)
        s = "";
    int i = 0;
    while (s[i] && i < cap - 1)
        {
        buf[i] = s[i];
        i++;
        }
    buf[i] = 0;
    if (g_field_changed)
        g_field_changed(handle, node); // fire the neutral field's onChange
    }
// Return, as opposed to any other way a field gives up the focus.  AppKit reports the movement
// that ended editing in the notification's userInfo (the key is the literal string, the value the
// movement); a Return is NSTextMovementReturn, and a Tab, a click elsewhere or the window closing
// is not a submit.
static void ak_field_end_editing(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id note)
    {
    NSNumber* mv = [(NSNotification*)note userInfo][@"NSTextMovement"];
    NSTextField* tf = [(NSNotification*)note object];
    int tag = (int)[tf tag], handle = AK_TAG_H(tag), node = AK_TAG_N(tag);
    if (mv && [mv integerValue] == NSTextMovementReturn && g_field_submit)
        g_field_submit(handle, node); // fire the neutral field's onSubmit
    if (g_field_ended)
        {
        /* ...and, for every movement, its onEndEditing, with the press that ended it (if one did) in the
           window's content: a press on a token field's completion list chooses, it does not commit */
        int px = -1, py = -1;
        NSEvent* e = [NSApp currentEvent];
        if (e && ([e type] == NSEventTypeLeftMouseDown || [e type] == NSEventTypeRightMouseDown) && [e window] == g_win[handle] && g_view[handle])
            {
            NSPoint p = [g_view[handle] convertPoint:[e locationInWindow] fromView:nil];
            px = (int)p.x;
            py = (int)p.y;
            }
        g_field_ended(handle, node, px, py);
        }
    }
/* The rigs' editing-end: post the notification the text system posts, carrying the movement it
 * would carry.  This is how the GATE reaches the delegate path at all -- a posted key event is
 * dequeued by the driver before AppKit can route it to the field, so the neutral key path is what
 * a posted Return exercises, and this is the other one.  movement is an NSTextMovement:
 * NSTextMovementReturn (0x10) is a submit, NSTextMovementTab (0x11) and the rest are not. */
void ux_ak_test_end_editing(int handle, int node, int movement)
    {
    if (node < 0 || node >= UX_MAXN)
        return;
    NSTextField* tf = (NSTextField*)g_ctl[handle][node];
    if (!tf)
        return;
    [[NSNotificationCenter defaultCenter]
        postNotificationName:NSControlTextDidEndEditingNotification
                      object:tf
                    userInfo:@{@"NSTextMovement" : @(movement)}];
    }
static id ak_field_delegate(void)
    {
    if (g_field_delegate)
        return g_field_delegate;
    Class c = objc_allocateClassPair([NSObject class], "UXFieldDelegate", 0);
    class_addMethod(c, sel_registerName("controlTextDidChange:"), (IMP)ak_field_changed, "v@:@");
    class_addMethod(c, sel_registerName("controlTextDidEndEditing:"), (IMP)ak_field_end_editing, "v@:@");
    class_addMethod(c, sel_registerName("control:textView:doCommandBySelector:"), (IMP)ak_field_command, "c@:@@:");
    objc_registerClassPair(c);
    g_field_delegate = [[c alloc] init];
    return g_field_delegate;
    }
void ux_ak_make_field(int handle, int node, int x, int y, int w, int h, char* buf, int cap, int secure)
    {
    NSView* content = g_view[handle];
    if (!content || node < 0 || node >= UX_MAXN)
        return;
    NSTextField* tf = secure ? [[UXAKSecureField alloc] initWithFrame:NSMakeRect(x, y, w, h)]
                             : [[UXAKField alloc] initWithFrame:NSMakeRect(x, y, w, h)];
    [tf setStringValue:(buf ? ak_ns(buf) : @"")];
    [tf setEditable:YES];
    [tf setSelectable:YES];
    [tf setBezeled:YES];
    [tf setBezelStyle:NSTextFieldSquareBezel];
    [tf setTag:(AK_TAG(handle, node))];
    [tf setDelegate:ak_field_delegate()];
    [content addSubview:tf];
    g_ctl[handle][node] = tf;
    g_field_buf[handle][node] = buf;
    g_field_cap[handle][node] = cap;
    }

void ux_ak_set_field_placeholder(int handle, int node, char* text)
    {
    if (node < 0 || node >= UX_MAXN)
        return;
    NSView* v = g_ctl[handle][node];
    if (!v || ![v isKindOfClass:[NSTextField class]])
        return;
    [(NSTextField*)v setPlaceholderString:(text ? ak_ns(text) : @"")];
    }
// Push the buffer into the field IF it differs (so app setText propagates, but a normal repaint
// during editing — where buffer == field — leaves the caret alone).
void ux_ak_update_field(int handle, int node)
    {
    if (node < 0 || node >= UX_MAXN)
        return;
    NSTextField* tf = (NSTextField*)g_ctl[handle][node];
    char* buf = g_field_buf[handle][node];
    if (!tf || !buf)
        return;
    NSString* want = ak_ns(buf);
    if (![[tf stringValue] isEqualToString:want])
        [tf setStringValue:want];
    }
// A native label: a non-editable, borderless, transparent NSTextField (system font).
void ux_ak_make_label(int handle, int node, int x, int y, int w, int h, const char* text)
    {
    NSView* content = g_view[handle];
    if (!content || node < 0 || node >= UX_MAXN)
        return;
    NSTextField* tf = [NSTextField labelWithString:ak_ns(text)];
    [tf setFrame:NSMakeRect(x, y, w, h)];
    [tf setLineBreakMode:NSLineBreakByTruncatingTail]; // too narrow -> "…", not a hard clip
    [content addSubview:tf];
    g_ctl[handle][node] = tf;
    }
void ux_ak_set_label_text(int handle, int node, const char* text)
    {
    if (node < 0 || node >= UX_MAXN)
        return;
    NSView* v = g_ctl[handle][node];
    if (!v)
        return;
    NSString* want = ak_ns(text);
    if ([v isKindOfClass:[NSButton class]]) /* a button, check box or radio: its title */
        {
        NSButton* b = (NSButton*)v;
        if (![[b title] isEqualToString:want])
            [b setTitle:want];
        return;
        }
    NSTextField* tf = (NSTextField*)v;
    if ([tf isKindOfClass:[NSTextField class]] && ![[tf stringValue] isEqualToString:want])
        [tf setStringValue:want];
    }
// A rounded push button, a popup, a segmented control and a slider have a fixed native height; a
// taller app frame would not grow the bezel, it would sit at the top.  Keep the app's x/width and
// centre the bezel (the alignment rect, without the shadow and focus ring) vertically in the frame.
static void ak_place_centred(NSView* v, int x, int y, int w, int h)
    {
    CGFloat ih = [v intrinsicContentSize].height;
    if (ih <= 0 || ih >= h)
        {
        [v setFrame:NSMakeRect(x, y, w, h)];
        return;
        }
    NSEdgeInsets in = [v alignmentRectInsets];
    CGFloat top = y + floor((h - ih) / 2.0); // the content view is flipped: the top inset is above
    [v setFrame:NSMakeRect(x, top - in.top, w, ih + in.top + in.bottom)];
    }
static BOOL ak_is_centred(NSView* v)
    {
    return [v isKindOfClass:[NSButton class]] || [v isKindOfClass:[NSSegmentedControl class]] ||
           [v isKindOfClass:[NSSlider class]];
    }
/* The part of a control its clipping views leave (x, y, w, h in the control; on 0: all of it): a layer
 * mask on the layer-backed control, so the rest is not drawn.  One cut away whole is hidden from the
 * pointer too (its hit test). */
static unsigned char g_clipped[UX_MAXW][UX_MAXN];
void ux_ak_set_control_clip(int handle, int node, int x, int y, int w, int h, int on)
    {
    if (!UX_NODE_OK(handle, node)) return;
    NSView* v = g_ctl[handle][node];
    if (!v || (!on && !g_clipped[handle][node]))
        return;
    g_clipped[handle][node] = on != 0;
    if (!on)
        {
        v.layer.mask = nil;
        return;
        }
    [v setWantsLayer:YES];
    /* by name: a class reference would make every program that links this shim link QuartzCore too
       (AppKit has it loaded already) */
    CALayer* m = v.layer.mask ?: [NSClassFromString(@"CALayer") layer];
    m.name = @"uxclip"; // the content's hit test passes over the part cut away (ak_clip_hitTest)
    m.backgroundColor = [NSColor blackColor].CGColor;
    /* the control's layer is not flipped: its y counts from the bottom */
    CGFloat H = v.bounds.size.height;
    m.frame = v.isFlipped ? CGRectMake(x, y, w > 0 ? w : 0, h > 0 ? h : 0)
                          : CGRectMake(x, H - y - (h > 0 ? h : 0), w > 0 ? w : 0, h > 0 ? h : 0);
    v.layer.mask = m;
    }
/* For tests: the mask's rectangle (w -1: none), in the layer's coordinates. */
void ux_ak_test_control_clip(int handle, int node, int* x, int* y, int* w, int* h)
    {
    *x = *y = *h = 0;
    *w = -1;
    if (!UX_NODE_OK(handle, node) || !g_ctl[handle][node].layer.mask) return;
    CGRect r = g_ctl[handle][node].layer.mask.frame;
    *x = (int)r.origin.x; *y = (int)r.origin.y; *w = (int)r.size.width; *h = (int)r.size.height;
    }
/* UXButton.setQuiet: a borderless button, its words in the accent colour. */
void ux_ak_button_set_quiet(int handle, int node, int on)
    {
    if (!UX_NODE_OK(handle, node) || ![g_ctl[handle][node] isKindOfClass:[NSButton class]])
        return;
    NSButton* b = (NSButton*)g_ctl[handle][node];
    [b setBordered:(on ? NO : YES)];
    if (@available(macOS 10.14, *))
        [b setContentTintColor:(on ? [NSColor controlAccentColor] : nil)];
    }
/* For tests: 1 quiet (no border), 0 bordered, -1 no button. */
int ux_ak_test_button_quiet(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node) || ![g_ctl[handle][node] isKindOfClass:[NSButton class]])
        return -1;
    return [(NSButton*)g_ctl[handle][node] isBordered] ? 0 : 1;
    }
void ux_ak_make_button(int handle, int node, int x, int y, int w, int h, const char* title)
    {
    NSView* content = g_view[handle];
    if (!content || node < 0 || node >= UX_MAXN)
        return;
    NSButton* b = [[NSButton alloc] initWithFrame:NSMakeRect(x, y, w, h)];
    [b setTitle:ak_ns(title)];
    [b setBezelStyle:NSBezelStyleRounded]; // the standard rounded push button
    [b setTag:(AK_TAG(handle, node))];     // so ak_button_action fires the right node
    [b setTarget:ak_button_target()];
    [b setAction:sel_registerName("xgBtn:")];
    ak_place_centred(b, x, y, w, h); // native height, centred in the app's frame
    [content addSubview:b];
    g_ctl[handle][node] = b;
    }
// A native check box (NSButtonTypeSwitch) or radio button (NSButtonTypeRadio).  Clicking toggles the
// native state AND fires the same xgBtn: target -> a synthetic click -> the neutral widget toggles;
// realizeTree then pushes the model state back with ux_ak_set_control_check.  So the app's
// UXCheckbox/UXRadioGroup stays authoritative and the control shows the OS look.
// flags: bit0 = checked, bit1 = isRadio.  Packed into ONE arg so the call stays at 8 parameters —
// a 9th would be stack-passed on arm64, which xtc currently mis-marshals, so
// `isRadio` arrived as garbage and the check box was built as a radio.
void ux_ak_make_check(int handle, int node, int x, int y, int w, int h,
                      const char* title, int flags)
    {
    int checked = flags & 1, isRadio = (flags >> 1) & 1;
    NSView* content = g_view[handle];
    if (!content || node < 0 || node >= UX_MAXN)
        return;
    NSString* t = ak_ns((title ? title : ""));
    id tgt = ak_button_target();
    SEL sel = sel_registerName("xgBtn:");
    // The factory methods set the right button type + bezel (a square check box / a round radio).
    NSButton* b = isRadio ? [NSButton radioButtonWithTitle:t target:tgt action:sel]
                          : [NSButton checkboxWithTitle:t target:tgt action:sel];
    ak_place_centred(b, x, y, w, h);
    [b setState:(checked ? NSControlStateValueOn : NSControlStateValueOff)];
    [b setTag:(AK_TAG(handle, node))];
    [content addSubview:b];
    g_ctl[handle][node] = b;
    }
// Text alignment on a label or field: 0 left, 1 centre, 2 right.  A column of
// "Name:" / "Size:" labels only lines its colons up when the text is right
// aligned in boxes whose right edges agree.
void ux_ak_set_control_align(int handle, int node, int a)
    {
    if (handle < 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN)
        return;
    NSView* v = g_ctl[handle][node];
    if (![v respondsToSelector:@selector(setAlignment:)])
        return;
    /* UX_ALIGN_*: 0 left, 1 right, 2 centre -- GEM's te_just numbering. */
    NSTextAlignment na = a == 1   ? NSTextAlignmentRight
                         : a == 2 ? NSTextAlignmentCenter
                                  : NSTextAlignmentLeft;
    [(NSTextField*)v setAlignment:na];
    }
/* A label's wrapping and text style (UXLabel.setWraps / setTextStyle): word-wrapped to its width on
 * as many lines as it has, or one line cut with "..."; the system's font for the style (UX_TEXT_*: 0
 * body, 1 title, 2 headline, 3 caption).  Set only when changed: a font set every pass would relayout
 * the label every pass. */
/* A label's text selectable (UXLabel.setSelectable), and a field read-only (UXTextField.setEditable):
 * pushed on every display, as the style is. */
void ux_ak_set_label_selectable(int handle, int node, int on)
    {
    if (handle < 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN || ![g_ctl[handle][node] isKindOfClass:[NSTextField class]])
        return;
    NSTextField* tf = (NSTextField*)g_ctl[handle][node];
    if ([tf isSelectable] != (on ? YES : NO))
        [tf setSelectable:(on ? YES : NO)];
    }
void ux_ak_set_field_editable(int handle, int node, int on)
    {
    if (handle < 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN || ![g_ctl[handle][node] isKindOfClass:[NSTextField class]])
        return;
    NSTextField* tf = (NSTextField*)g_ctl[handle][node];
    if ([tf isEditable] != (on ? YES : NO))
        {
        [tf setEditable:(on ? YES : NO)];
        [tf setSelectable:YES]; /* read-only still selects and copies */
        }
    }
/* For tests: a label's or field's native flags: 1 selectable, 2 editable (-1 for no text field there). */
int ux_ak_test_text_flags(int handle, int node)
    {
    if (handle < 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN || ![g_ctl[handle][node] isKindOfClass:[NSTextField class]])
        return -1;
    NSTextField* tf = (NSTextField*)g_ctl[handle][node];
    return ([tf isSelectable] ? 1 : 0) | ([tf isEditable] ? 2 : 0);
    }
void ux_ak_set_label_style(int handle, int node, int wraps, int style)
    {
    if (handle < 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN)
        return;
    NSView* v = g_ctl[handle][node];
    if (![v isKindOfClass:[NSTextField class]] || [v isKindOfClass:[NSSecureTextField class]])
        return;
    NSTextField* tf = (NSTextField*)v;
    if (tf.isEditable)
        return;
    NSLineBreakMode want = wraps ? NSLineBreakByWordWrapping : NSLineBreakByTruncatingTail;
    if (tf.lineBreakMode != want)
        {
        tf.lineBreakMode = want;
        tf.maximumNumberOfLines = wraps ? 0 : 1;
        [tf.cell setWraps:(wraps ? YES : NO)];
        [tf.cell setScrollable:(wraps ? NO : YES)];
        tf.preferredMaxLayoutWidth = wraps ? tf.frame.size.width : 0;
        }
    NSFontTextStyle ts = style == 1   ? NSFontTextStyleTitle1
                         : style == 2 ? NSFontTextStyleHeadline
                         : style == 3 ? NSFontTextStyleCaption1
                                      : NSFontTextStyleBody;
    NSFont* f = [NSFont preferredFontForTextStyle:ts options:@{}];
    if (f && ![tf.font isEqual:f])
        tf.font = f;
    }
// Read them back for a gate: wraps (the line break mode), and the font's point size.
int ux_ak_label_wraps(int handle, int node)
    {
    if (handle < 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN)
        return -1;
    NSView* v = g_ctl[handle][node];
    if (![v isKindOfClass:[NSTextField class]])
        return -1;
    return ((NSTextField*)v).lineBreakMode == NSLineBreakByWordWrapping ? 1 : 0;
    }
int ux_ak_label_font_size(int handle, int node)
    {
    if (handle < 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN)
        return -1;
    NSView* v = g_ctl[handle][node];
    if (![v isKindOfClass:[NSTextField class]])
        return -1;
    return (int)(((NSTextField*)v).font.pointSize + 0.5);
    }
// Read it back, so a gate can tell "the flag was set" from "the text moved".
int ux_ak_control_align(int handle, int node)
    {
    if (handle < 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN)
        return -1;
    NSView* v = g_ctl[handle][node];
    if (![v respondsToSelector:@selector(alignment)])
        return -1;
    NSTextAlignment na = [(NSTextField*)v alignment];
    return na == NSTextAlignmentRight ? 1 : na == NSTextAlignmentCenter ? 2
                                                                        : 0;
    }
void ux_ak_set_control_check(int handle, int node, int on)
    {
    if (node < 0 || node >= UX_MAXN)
        return;
    NSButton* b = (NSButton*)g_ctl[handle][node];
    if ([b isKindOfClass:[NSButton class]])
        [b setState:(on ? NSControlStateValueOn : NSControlStateValueOff)];
    }
/* For tests: a native control's intrinsic width (what AppKit needs to draw it whole), or -1. */
int ux_ak_test_control_intrinsic_width(int handle, int node)
    {
    if (handle < 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN || !g_ctl[handle][node])
        return -1;
    return (int)ceil([g_ctl[handle][node] intrinsicContentSize].width);
    }
void ux_ak_set_control_frame(int handle, int node, int x, int y, int w, int h)
    {
    if (node < 0 || node >= UX_MAXN)
        return;
    NSView* v = g_ctl[handle][node];
    if (!v)
        return;
    if (ak_is_centred(v))
        ak_place_centred(v, x, y, w, h);
    else
        [v setFrame:NSMakeRect(x, y, w, h)];
    }
/* For a control AppKit autoresizes (it has a mask): its frame pushed only when the toolkit's frame for
 * it changed since the last push -- code moved it (a JSON form laid out again, a row shown) -- so
 * AppKit's own autoresizing, which leaves the toolkit's frame alone, is not undone every pass.  The
 * frame it was made with counts as the first push. */
static int g_ctlPushed[UX_MAXW][UX_MAXN][4];
static unsigned char g_ctlPushedSet[UX_MAXW][UX_MAXN];
void ux_ak_note_control_frame(int handle, int node, int x, int y, int w, int h)
    {
    if (handle < 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN)
        return;
    g_ctlPushed[handle][node][0] = x;
    g_ctlPushed[handle][node][1] = y;
    g_ctlPushed[handle][node][2] = w;
    g_ctlPushed[handle][node][3] = h;
    g_ctlPushedSet[handle][node] = 1;
    }
void ux_ak_set_control_frame_if_moved(int handle, int node, int x, int y, int w, int h)
    {
    if (handle < 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN)
        return;
    int* p = g_ctlPushed[handle][node];
    if (g_ctlPushedSet[handle][node] && p[0] == x && p[1] == y && p[2] == w && p[3] == h)
        return;
    ux_ak_note_control_frame(handle, node, x, y, w, h);
    ux_ak_set_control_frame(handle, node, x, y, w, h);
    }
void ux_ak_set_control_enabled(int handle, int node, int on)
    {
    if (node < 0 || node >= UX_MAXN)
        return;
    NSView* v = g_ctl[handle][node];
    if ([v isKindOfClass:[NSControl class]])
        [(NSControl*)v setEnabled:(on ? YES : NO)];
    }
// Read the control's ACTUAL enabled state back.  A test that only checks the
// toolkit's shadow flag cannot tell "we set the flag" from "the control
// changed" — which is exactly the bug this exists to catch.  -1 = no control.
int ux_ak_control_enabled(int handle, int node)
    {
    if (handle < 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN)
        return -1;
    NSView* v = g_ctl[handle][node];
    if (!v)
        return -1;
    if (![v respondsToSelector:@selector(isEnabled)])
        return -1;
    return [(NSControl*)v isEnabled] ? 1 : 0;
    }
// The toggle's ACTUAL on/off state, for the same reason as ux_ak_control_enabled:
// a checkbox or radio whose peer field says "selected" while the NSButton on
// screen still says "off" is precisely the bug a shadow-only assertion misses.
// -1 = no control, or one that does not have a state.
int ux_ak_control_check(int handle, int node)
    {
    if (handle < 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN)
        return -1;
    NSView* v = g_ctl[handle][node];
    if (![v isKindOfClass:[NSButton class]])
        return -1;
    return [(NSButton*)v state] == NSControlStateValueOn ? 1 : 0;
    }
// The control's ACTUAL frame, for the same reason as ux_ak_control_enabled:
// a gate must be able to tell "the shadow tree was updated" from "the control
// moved".  Returns 0 when there is no control.  Coordinates are the shim's
// own (top-left origin), matching what set_control_frame was handed.
/* For tests: a native control's frame as it is on screen, in the window content view's coordinates
 * (top-left origin), whatever view it lives in now (a scroll document, scrolled or not).  0 = none. */
int ux_ak_test_control_window_frame(int handle, int node, int* x, int* y, int* w, int* h)
    {
    if (handle < 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN)
        return 0;
    NSView* v = g_ctl[handle][node];
    NSView* content = g_view[handle];
    if (!v || !content || ![v superview])
        return 0;
    NSRect r = [content convertRect:[v frame] fromView:[v superview]];
    *x = (int)r.origin.x;
    *y = [content isFlipped] ? (int)r.origin.y : (int)([content bounds].size.height - r.origin.y - r.size.height);
    *w = (int)r.size.width;
    *h = (int)r.size.height;
    return 1;
    }
/* For tests: the window's content as the WINDOW SERVER shows it, after a real display -- not a
 * re-render of the view tree (cacheDisplayInRect), which clips in its own way.  out is w x h ARGB
 * pixels at one per point, from the content view's top-left.  CGWindowListCreateImage is looked up
 * at run time (the newest SDKs hide its declaration); a program may read its own windows.  1 = read. */
int ux_ak_test_live_pixels(int handle, uint32_t* out, int w, int h)
    {
    if (handle < 0 || handle >= UX_MAXW || !g_win[handle] || !g_view[handle] || !out || w <= 0 || h <= 0)
        return 0;
    NSWindow* win = g_win[handle];
    [win display];
    /* let the window server composite the new backing store */
    NSDate* until = [NSDate dateWithTimeIntervalSinceNow:0.3];
    while ([until timeIntervalSinceNow] > 0)
        [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:until];
    typedef CGImageRef (*grab_fn)(CGRect, uint32_t, uint32_t, uint32_t);
    grab_fn grab = (grab_fn)dlsym(RTLD_DEFAULT, "CGWindowListCreateImage");
    if (!grab)
        return 0;
    NSView* content = [win contentView];
    NSRect r = [win convertRectToScreen:[content convertRect:[content bounds] toView:nil]];
    CGFloat top = [[[NSScreen screens] firstObject] frame].size.height;
    CGRect cr = CGRectMake(r.origin.x, top - r.origin.y - r.size.height, r.size.width, r.size.height);
    CGImageRef img = grab(cr, 8 /* kCGWindowListOptionIncludingWindow */, (uint32_t)[win windowNumber],
                          1 | 16 /* kCGWindowImageBoundsIgnoreFraming | kCGWindowImageNominalResolution */);
    if (!img)
        return 0;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef c = CGBitmapContextCreate(out, (size_t)w, (size_t)h, 8, (size_t)w * 4, cs,
                                           kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Host);
    CGColorSpaceRelease(cs);
    if (!c)
        {
        CGImageRelease(img);
        return 0;
        }
    CGContextSetInterpolationQuality(c, kCGInterpolationNone);
    CGContextDrawImage(c, CGRectMake(0, h - r.size.height, r.size.width, r.size.height), img);
    CGContextRelease(c);
    CGImageRelease(img);
    return 1;
    }
int ux_ak_control_frame(int handle, int node, int* x, int* y, int* w, int* h)
    {
    if (handle < 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN)
        return 0;
    NSView* v = g_ctl[handle][node];
    if (!v)
        return 0;
    NSRect f = [v frame];
    NSView* host = [v superview];
    /* y as AppKit counts it, from the bottom-left (the demos and tests read it so) */
    CGFloat top = host ? [host bounds].size.height - f.origin.y - f.size.height : f.origin.y;
    if (x)
        *x = (int)f.origin.x;
    if (y)
        *y = (int)top;
    if (w)
        *w = (int)f.size.width;
    if (h)
        *h = (int)f.size.height;
    return 1;
    }
void ux_ak_set_control_hidden(int handle, int node, int on)
    {
    if (node < 0 || node >= UX_MAXN)
        return;
    NSView* v = g_ctl[handle][node];
    if (v)
        {
        /* Hiding an overlay leaves its region to the view BELOW: mark that area dirty so the map
         * under a just-hidden menu is recomposited (a stale dark panel is the client's report).
         * Showing marks the view itself. */
        if (on)
            {
            NSView* par = [v superview];
            if (par)
                {
                [par setNeedsDisplayInRect:[v frame]];
                }
            }
        [v setHidden:(on ? YES : NO)];
        if (!on)
            {
            [v setNeedsDisplay:YES];
            }
        }
    }
// Springs & struts (UX_ANCHOR_* | UX_FLEX_*, see UXViewDriver.xt) -> NSView autoresizing mask, so
// AppKit tracks the control LIVE during a window drag.  A spring is a FLEXIBLE margin: to pin to an
// edge, the OPPOSITE margin springs.  The document view is FLIPPED (y down), so top is the min-Y
// edge and bottom the max-Y edge.  Default (0) -> NSViewNotSizable = pinned top-left, fixed size.
enum
    {
    UX_A_LEFT = 1,
    UX_A_RIGHT = 2,
    UX_A_TOP = 4,
    UX_A_BOTTOM = 8,
    UX_F_WIDTH = 16,
    UX_F_HEIGHT = 32
    };
void ux_ak_set_control_autoresize(int handle, int node, int mask)
    {
    if (node < 0 || node >= UX_MAXN)
        return;
    NSView* v = g_ctl[handle][node];
    if (!v)
        return;
    NSAutoresizingMaskOptions m = NSViewNotSizable;
    if (mask & UX_F_WIDTH)
        m |= NSViewWidthSizable;
    if (mask & UX_F_HEIGHT)
        m |= NSViewHeightSizable;
    if ((mask & UX_A_RIGHT) && !(mask & UX_A_LEFT))
        m |= NSViewMinXMargin; // pin right: left springs
    if ((mask & UX_A_LEFT) && (mask & UX_A_RIGHT))
        m |= NSViewWidthSizable; // both -> stretch width
    if ((mask & UX_A_BOTTOM) && !(mask & UX_A_TOP))
        m |= NSViewMinYMargin; // pin bottom (flipped)
    if ((mask & UX_A_TOP) && (mask & UX_A_BOTTOM))
        m |= NSViewHeightSizable; // both -> stretch height
    [v setAutoresizingMask:m];
    }

// ---- native NSTableView (a list/table overlaying the peer UXTableView) -----------------------
// The NSTableView pulls its data through hooks the driver registers, each taking the peer
// UXTableView pointer: so the SAME neutral datasource that materialises the GEM row/cell subtree
// feeds the native table, and a row click routes back to UXTableView.selectRow (the app's
// tableSelectionDidChange fires unchanged).
typedef int (*ux_tbl_rows_fn)(void* peer);
typedef const char* (*ux_tbl_cell_fn)(void* peer, int row, int col);
typedef int (*ux_tbl_cols_fn)(void* peer);
typedef const char* (*ux_tbl_title_fn)(void* peer, int col);
typedef int (*ux_tbl_width_fn)(void* peer, int col);
typedef int (*ux_tbl_multi_fn)(void* peer);
typedef void (*ux_tbl_selset_fn)(void* peer, int* rows, int n);
static ux_tbl_rows_fn g_tbl_rows = 0;
static ux_tbl_cell_fn g_tbl_cell = 0;
static ux_tbl_cols_fn g_tbl_cols = 0;
static ux_tbl_title_fn g_tbl_title = 0;
static ux_tbl_width_fn g_tbl_width = 0;
static ux_tbl_multi_fn g_tbl_multi = 0;
static ux_tbl_multi_fn g_tbl_drags = 0; /* whether a table's rows can be dragged out */
void ux_ak_set_table_drag_hook(void* fn)
    {
    g_tbl_drags = (ux_tbl_multi_fn)fn;
    }
/* A drag of a table's row begins: the toolkit learns which row, so a drop in the app gets the row's
 * own types (UXTableView.noteRowDragBegan), not only the text the pasteboard carries. */
typedef void (*ux_row_drag_began_fn)(void* peer, int row);
static ux_row_drag_began_fn g_row_drag_began = 0;
void ux_ak_set_row_drag_began(void* fn)
    {
    g_row_drag_began = (ux_row_drag_began_fn)fn;
    }
static ux_tbl_selset_fn g_tbl_selset = 0;
void ux_ak_set_table_hooks(void* rows, void* cell, void* cols, void* title, void* width,
                           void* multi, void* selset)
    {
    g_tbl_rows = (ux_tbl_rows_fn)rows;
    g_tbl_cell = (ux_tbl_cell_fn)cell;
    g_tbl_cols = (ux_tbl_cols_fn)cols;
    g_tbl_title = (ux_tbl_title_fn)title;
    g_tbl_width = (ux_tbl_width_fn)width;
    g_tbl_multi = (ux_tbl_multi_fn)multi;
    g_tbl_selset = (ux_tbl_selset_fn)selset;
    }

static int g_tbl_reloading = 0; // guard: a reload's selection-restore must not read back as a click

/* Cells that draw themselves (UXTableDataSource.viewForCell / attributedValueForCell): a flipped view
   whose drawRect hands its surface to the toolkit, which draws the table's own cell there; and rows
   of their own heights (heightOfRow). */
typedef int (*ux_tbl_drawn_fn)(void* peer, int row, int col);
typedef void (*ux_tbl_drawcell_fn)(void* peer, int row, int col, int w, int h, int state);
typedef int (*ux_tbl_height_fn)(void* peer, int row);
static ux_tbl_drawn_fn g_tbl_drawn = 0;
static ux_tbl_drawcell_fn g_tbl_drawcell = 0;
static ux_tbl_height_fn g_tbl_height = 0;
typedef const char* (*ux_tbl_acc_fn)(void* peer, int row, int col);
static ux_tbl_acc_fn g_tbl_acc = 0;
void ux_ak_set_table_acc_hook(void* fn)
    {
    g_tbl_acc = (ux_tbl_acc_fn)fn;
    }
void ux_ak_set_table_cell_hooks(void* drawn, void* drawcell, void* height)
    {
    g_tbl_drawn = (ux_tbl_drawn_fn)drawn;
    g_tbl_drawcell = (ux_tbl_drawcell_fn)drawcell;
    g_tbl_height = (ux_tbl_height_fn)height;
    }
@interface UXCellDrawView : NSView
@property(assign, nonatomic) void* peer;
@property(assign, nonatomic) int row;
@property(assign, nonatomic) int col;
@end
@implementation UXCellDrawView
- (BOOL)isFlipped
    {
    return YES;
    }
/* The row this cell is drawn in, as AppKit shows it: 1 selected, 2 the strong (emphasised) highlight
 * of the key window's focused list, where the cell's own text goes white. */
- (int)rowState
    {
    for (NSView* v = [self superview]; v; v = [v superview])
        if ([v isKindOfClass:[NSTableRowView class]])
            {
            NSTableRowView* rv = (NSTableRowView*)v;
            return ([rv isSelected] ? 1 : 0) | ([rv isSelected] && [rv isEmphasized] ? 2 : 0);
            }
    return 0;
    }
- (void)drawRect:(NSRect)dirty
    {
    if (self.peer && g_tbl_drawcell)
        g_tbl_drawcell(self.peer, self.row, self.col, (int)[self bounds].size.width, (int)[self bounds].size.height, [self rowState]);
    }
/* AppKit tells a row's cell views when the row's selection or its emphasis changes, as it redraws the
 * row: the cell's own view is drawn again then, in the same pass, so its selected look comes with the
 * native highlight rather than after the app hears of the selection. */
- (void)setBackgroundStyle:(NSBackgroundStyle)style
    {
    [self setNeedsDisplay:YES];
    }
@end

/* Swipe actions (UXTableDataSource.swipeActionsForRow): how many an edge of a row has, each one's
 * title, colour and style (bit 0 destructive), and the one chosen; the model lists them left to right. */
typedef int (*ux_sw_count_fn)(void* peer, int row, int leading);
typedef const char* (*ux_sw_title_fn)(void* peer, int row, int leading, int k);
typedef int (*ux_sw_int_fn)(void* peer, int row, int leading, int k);
typedef void (*ux_sw_chose_fn)(void* peer, int row, int leading, int k);
static ux_sw_count_fn g_sw_count;
static ux_sw_title_fn g_sw_title;
static ux_sw_int_fn g_sw_color, g_sw_style;
static ux_sw_chose_fn g_sw_chose;
void ux_ak_set_table_swipe_hooks(void* count, void* title, void* color, void* style, void* chose)
    {
    g_sw_count = (ux_sw_count_fn)count;
    g_sw_title = (ux_sw_title_fn)title;
    g_sw_color = (ux_sw_int_fn)color;
    g_sw_style = (ux_sw_int_fn)style;
    g_sw_chose = (ux_sw_chose_fn)chose;
    }
static NSMutableArray* g_sw_last; /* the handlers of the actions built last, in their order (for the tests) */
@interface UXTableSource : NSObject <NSTableViewDataSource, NSTableViewDelegate>
@property(assign, nonatomic) void* peer; // the UXTableView (raw xtc pointer, not ARC-managed)
@property(assign, nonatomic) BOOL stubColumn; // made before the peer had columns: one 80 px stand-in
@end
@implementation UXTableSource
- (NSInteger)numberOfRowsInTableView:(NSTableView*)tv
    {
    return (self.peer && g_tbl_rows) ? g_tbl_rows(self.peer) : 0;
    }
/* A row dragged out: its first column, as the app's private row type. */
- (id<NSPasteboardWriting>)tableView:(NSTableView*)tv pasteboardWriterForRow:(NSInteger)row
    {
    if (!self.peer || !g_tbl_drags || !g_tbl_drags(self.peer) || !g_tbl_cell)
        return nil;
    if (g_row_drag_began)
        g_row_drag_began(self.peer, (int)row);
    NSPasteboardItem* it = [[NSPasteboardItem alloc] init];
    [it setString:ak_ns(g_tbl_cell(self.peer, (int)row, 0)) forType:AK_ROW_TYPE];
    return it;
    }
/* A trackpad swipe on a row: AppKit lists an edge's actions from the edge inward, so the trailing
 * ones reversed from the model's left-to-right order. */
- (NSArray<NSTableViewRowAction*>*)tableView:(NSTableView*)tv rowActionsForRow:(NSInteger)row edge:(NSTableRowActionEdge)edge
    {
    int leading = edge == NSTableRowActionEdgeLeading;
    int n = (self.peer && g_sw_count) ? g_sw_count(self.peer, (int)row, leading) : 0;
    NSMutableArray* acts = [NSMutableArray array];
    g_sw_last = [NSMutableArray array];
    void* peer = self.peer;
    for (int i = 0; i < n; i++)
        {
        int k = leading ? i : n - 1 - i;
        int r = (int)row;
        int destructive = g_sw_style ? (g_sw_style(peer, r, leading, k) & 1) : 0;
        void (^h)(NSTableViewRowAction*, NSInteger) = ^(NSTableViewRowAction* a, NSInteger rr) {
            (void)a; (void)rr;
            if (g_sw_chose)
                g_sw_chose(peer, r, leading, k);
            [tv setRowActionsVisible:NO];
        };
        NSTableViewRowAction* a = [NSTableViewRowAction
            rowActionWithStyle:destructive ? NSTableViewRowActionStyleDestructive : NSTableViewRowActionStyleRegular
                         title:ak_ns(g_sw_title ? g_sw_title(peer, r, leading, k) : "")
                       handler:h];
        int rgb = g_sw_color ? g_sw_color(peer, r, leading, k) : 0;
        a.backgroundColor = [NSColor colorWithSRGBRed:((rgb >> 16) & 255) / 255.0 green:((rgb >> 8) & 255) / 255.0 blue:(rgb & 255) / 255.0 alpha:1];
        [acts addObject:a];
        [g_sw_last addObject:h];
        }
    return acts;
    }
- (CGFloat)tableView:(NSTableView*)tv heightOfRow:(NSInteger)row
    {
    int h = (self.peer && g_tbl_height) ? g_tbl_height(self.peer, (int)row) : 0;
    return h > 0 ? (CGFloat)h : [tv rowHeight];
    }
- (NSView*)tableView:(NSTableView*)tv viewForTableColumn:(NSTableColumn*)col row:(NSInteger)row
    {
    int dc = col.identifier ? [col.identifier intValue] : 0;
    if (self.peer && g_tbl_drawn && g_tbl_drawn(self.peer, (int)row, dc))
        {
        UXCellDrawView* d = [tv makeViewWithIdentifier:@"xgdraw" owner:self];
        if (!d)
            {
            d = [[UXCellDrawView alloc] initWithFrame:NSZeroRect];
            d.identifier = @"xgdraw";
            }
        d.peer = self.peer;
        d.row = (int)row;
        d.col = dc;
        /* read as its cell view's words (UXView accessibility), not as a nameless picture */
        const char* words = g_tbl_acc ? g_tbl_acc(self.peer, (int)row, dc) : NULL;
        [d setAccessibilityElement:(words != NULL)];
        [d setAccessibilityRole:NSAccessibilityStaticTextRole];
        [d setAccessibilityLabel:(words ? ak_ns(words) : nil)];
        [d setAccessibilityValue:(words ? ak_ns(words) : nil)];
        [d setNeedsDisplay:YES];
        return d;
        }
    // An NSTableCellView holding an NSTextField pinned to the row's vertical centre.  A bare
    // NSTextField as the cell view top-aligns its text in a tall row; the centreY constraint is the
    // reliable native way to keep it centred at any row height.
    NSTableCellView* cv = [tv makeViewWithIdentifier:@"xgcell" owner:self];
    if (!cv)
        {
        cv = [[NSTableCellView alloc] initWithFrame:NSZeroRect];
        cv.identifier = @"xgcell";
        NSTextField* tf = [[NSTextField alloc] initWithFrame:NSZeroRect];
        tf.bordered = NO;
        tf.editable = NO;
        tf.selectable = NO;
        tf.drawsBackground = NO;
        tf.backgroundColor = [NSColor clearColor];
        tf.usesSingleLineMode = YES;
        tf.lineBreakMode = NSLineBreakByTruncatingTail;
        tf.font = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
        tf.translatesAutoresizingMaskIntoConstraints = NO;
        [cv addSubview:tf];
        cv.textField = tf;
        [NSLayoutConstraint activateConstraints:@[
            [tf.leadingAnchor constraintEqualToAnchor:cv.leadingAnchor
                                             constant:2],
            [tf.trailingAnchor constraintEqualToAnchor:cv.trailingAnchor
                                              constant:-2],
            [tf.centerYAnchor constraintEqualToAnchor:cv.centerYAnchor],
        ]];
        }
    int c = col.identifier ? [col.identifier intValue] : 0;
    const char* s = (self.peer && g_tbl_cell) ? g_tbl_cell(self.peer, (int)row, c) : "";
    cv.textField.stringValue = s ? ak_ns(s) : @"";
    return cv;
    }
- (void)tableViewSelectionDidChange:(NSNotification*)note
    {
    if (g_tbl_reloading)
        return; // our own selection-restore after reloadData, not a click
    NSTableView* tv = [note object];
    if (!self.peer || !g_tbl_selset)
        return;
    NSIndexSet* sel = [tv selectedRowIndexes];
    int n = (int)[sel count];
    int stackrows[64];
    int* rows = (n <= 64) ? stackrows : (int*)malloc(sizeof(int) * (n ? n : 1));
    __block int k = 0;
    [sel enumerateIndexesUsingBlock:^(NSUInteger idx, BOOL* stop) {
      rows[k++] = (int)idx;
    }];
    g_tbl_selset(self.peer, rows, n); // the whole selected set, ascending
    if (rows != stackrows)
        free(rows);
    }
@end

static UXTableSource* g_tbl_src[UX_MAXW][UX_MAXN]; // ARC-strong: one datasource per table node

/* Whether every column of a table has an empty title: such a table shows no header row. */
static int ak_untitled(void* peer, int ncols)
    {
    for (int c = 0; c < ncols; c++)
        {
        const char* ti = (peer && g_tbl_title) ? g_tbl_title(peer, c) : "";
        if (ti && ti[0])
            return 0;
        }
    return 1;
    }
/* A table or outline follows its scroll view's visible width both ways.  The clip view widens its
 * document when it grows, but never narrows it, so the columns kept their first width when the view
 * shrank and the rows were clipped instead of truncated.  On every change of the visible width the
 * table is set to that width and its columns refit as its autoresizing style says: the last column
 * takes up the change for one column (or a sidebar), every column shares it otherwise.  A column is
 * never made narrower than its minimum, so a table whose columns can't all fit still scrolls sideways. */
@interface UXTableWidthFollower : NSObject
@property (weak) NSScrollView* scroll;
@end
@implementation UXTableWidthFollower
- (void)visibleWidthChanged:(NSNotification*)n
    {
    NSScrollView* sv = self.scroll;
    if (!sv || ![[sv documentView] isKindOfClass:[NSTableView class]])
        return;
    NSTableView* tv = (NSTableView*)[sv documentView];
    CGFloat vw = NSWidth([[sv contentView] bounds]);
    if (vw <= 0)
        return;
    NSSize sz = [tv frame].size;
    if (sz.width != vw)
        [tv setFrameSize:NSMakeSize(vw, sz.height)];
    if ([[tv tableColumns] count] == 1 || [tv columnAutoresizingStyle] == NSTableViewLastColumnOnlyAutoresizingStyle)
        [tv sizeLastColumnToFit];
    else if ([tv columnAutoresizingStyle] != NSTableViewNoColumnAutoresizing)
        [tv sizeToFit];
    }
@end
static char g_ak_width_follower_key;
static void ak_table_follow_width(NSScrollView* sv)
    {
    UXTableWidthFollower* f = [[UXTableWidthFollower alloc] init];
    f.scroll = sv;
    NSClipView* cv = [sv contentView];
    [cv setPostsFrameChangedNotifications:YES];
    [[NSNotificationCenter defaultCenter] addObserver:f selector:@selector(visibleWidthChanged:)
                                                 name:NSViewFrameDidChangeNotification object:cv];
    objc_setAssociatedObject(sv, &g_ak_width_follower_key, f, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
/* A table of one column: the column is the visible width and follows it as the table resizes (the
 * model lays a single column's cells out the same way), rather than the width it was added with. */
static void ak_single_column_fits(NSScrollView* sv, NSTableView* tv)
    {
    if ([[tv tableColumns] count] != 1)
        return;
    NSTableColumn* tc = [[tv tableColumns] firstObject];
    [tv setColumnAutoresizingStyle:NSTableViewLastColumnOnlyAutoresizingStyle];
    [tc setResizingMask:NSTableColumnAutoresizingMask];
    CGFloat vw = NSWidth([[sv contentView] bounds]);
    [tc setMinWidth:20];
    [tc setWidth:vw > 20 ? vw - [tv intercellSpacing].width : 20];
    [tv sizeLastColumnToFit];
    }
/* A table's (or an outline's) stripes on every other row, on or off (UXTableView.setAlternatingRows). */
void ux_ak_table_set_alternating(int handle, int node, int on)
    {
    if (handle <= 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN || ![g_ctl[handle][node] isKindOfClass:[NSScrollView class]])
        return;
    id tv = [(NSScrollView*)g_ctl[handle][node] documentView];
    /* a sidebar (source list) never stripes, as the platform's never do */
    if ([tv isKindOfClass:[NSTableView class]] && [(NSTableView*)tv selectionHighlightStyle] == NSTableViewSelectionHighlightStyleSourceList)
        on = 0;
    if ([tv isKindOfClass:[NSTableView class]] && [(NSTableView*)tv usesAlternatingRowBackgroundColors] != (on ? YES : NO))
        [(NSTableView*)tv setUsesAlternatingRowBackgroundColors:(on ? YES : NO)];
    }
/* For tests: the row the native table or outline shows selected (-1: none, -2: no table there). */
int ux_ak_test_table_selected(int handle, int node)
    {
    if (handle <= 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN || ![g_ctl[handle][node] isKindOfClass:[NSScrollView class]])
        return -2;
    id tv = [(NSScrollView*)g_ctl[handle][node] documentView];
    return [tv isKindOfClass:[NSTableView class]] ? (int)[(NSTableView*)tv selectedRow] : -2;
    }
/* For tests: whether the native table or outline lets several rows be selected (-1: none there). */
int ux_ak_test_table_multi(int handle, int node)
    {
    if (handle <= 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN || ![g_ctl[handle][node] isKindOfClass:[NSScrollView class]])
        return -1;
    id tv = [(NSScrollView*)g_ctl[handle][node] documentView];
    return [tv isKindOfClass:[NSTableView class]] ? ([(NSTableView*)tv allowsMultipleSelection] ? 1 : 0) : -1;
    }
/* For tests: select a row natively (as a click does, so the app hears it), and return the state the
 * row's drawn cell at col was last drawn with (see UXTableView.drawingRowSelected), -1 for none. */
int ux_ak_test_select_native(int handle, int node, int row)
    {
    if (handle <= 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN || ![g_ctl[handle][node] isKindOfClass:[NSScrollView class]])
        return -1;
    NSTableView* tv = (NSTableView*)[(NSScrollView*)g_ctl[handle][node] documentView];
    [tv selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row] byExtendingSelection:NO];
    return 1;
    }
/* For tests: the native row view's state for row (1 selected, 2 emphasised), as a drawn cell gets it. */
int ux_ak_test_row_state(int handle, int node, int row)
    {
    if (handle <= 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN || ![g_ctl[handle][node] isKindOfClass:[NSScrollView class]])
        return -1;
    NSTableView* tv = (NSTableView*)[(NSScrollView*)g_ctl[handle][node] documentView];
    NSTableRowView* rv = [tv rowViewAtRow:row makeIfNecessary:NO];
    if (!rv)
        return -1;
    return ([rv isSelected] ? 1 : 0) | ([rv isSelected] && [rv isEmphasized] ? 2 : 0);
    }
/* For tests: whether a table draws stripes (-1: no table there). */
int ux_ak_test_table_alternating(int handle, int node)
    {
    if (handle <= 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN || ![g_ctl[handle][node] isKindOfClass:[NSScrollView class]])
        return -1;
    id tv = [(NSScrollView*)g_ctl[handle][node] documentView];
    return [tv isKindOfClass:[NSTableView class]] ? ([(NSTableView*)tv usesAlternatingRowBackgroundColors] ? 1 : 0) : -1;
    }
/* A row's context menu: a secondary (or Control-) click on a row asks the toolkit for the row's menu at
   the click, in the window content's terms; Shift-F10, the menu key and the accessibility "show menu"
   action ask for the selected row's.  The toolkit shows the menu itself (ux_ak_menu_popup). */
typedef int (*ux_tbl_menu_fn)(void* peer, int row, int x, int y);
typedef int (*ux_tbl_menukey_fn)(void* peer);
static ux_tbl_menu_fn g_tbl_menu = 0;
static ux_tbl_menukey_fn g_tbl_menukey = 0;
void ux_ak_set_table_menu_hooks(void* menu, void* key)
    {
    g_tbl_menu = (ux_tbl_menu_fn)menu;
    g_tbl_menukey = (ux_tbl_menukey_fn)key;
    }
@protocol UXPeerSource
- (void*)peer;
@end
static void* ak_table_peer(NSTableView* tv)
    {
    id s = [tv dataSource];
    return [s respondsToSelector:@selector(peer)] ? [(id<UXPeerSource>)s peer] : NULL;
    }
static BOOL g_tblMenuTaken = NO; /* for tests: whether the last secondary click showed the toolkit's menu */
static BOOL ak_table_menu_at(NSTableView* tv, NSPoint inWindow)
    {
    g_tblMenuTaken = NO;
    void* peer = ak_table_peer(tv);
    int handle = ak_handle_of_window([tv window]);
    if (!peer || !g_tbl_menu || handle <= 0 || handle >= UX_MAXW || !g_view[handle])
        return NO;
    NSInteger row = [tv rowAtPoint:[tv convertPoint:inWindow fromView:nil]];
    if (row < 0)
        return NO;
    NSPoint c = [g_view[handle] convertPoint:inWindow fromView:nil];
    g_tblMenuTaken = g_tbl_menu(peer, (int)row, (int)c.x, (int)c.y) ? YES : NO;
    return g_tblMenuTaken;
    }
/* A key at a native table or outline that has the keyboard: offered to the toolkit (the app's tableKey,
   then the table's keyDown) before the control's own handling (arrows, type-select).  Keys with Command
   stay the menu's and the control's.  Answers whether the toolkit took it. */
typedef int (*ux_tbl_key_fn)(void* peer, int key, int mods);
static ux_tbl_key_fn g_tbl_key = 0;
void ux_ak_set_table_key_hook(void* fn)
    {
    g_tbl_key = (ux_tbl_key_fn)fn;
    }
static BOOL ak_table_key(NSTableView* tv, NSEvent* e)
    {
    if (!g_tbl_key || ([e modifierFlags] & NSEventModifierFlagCommand))
        return NO;
    void* peer = ak_table_peer(tv);
    int k = ak_key_code(e);
    return (peer && k && g_tbl_key(peer, k, ak_mods_of(e))) ? YES : NO;
    }
static BOOL ak_table_menu_key(NSTableView* tv, NSEvent* e)
    {
    NSString* ch = [e charactersIgnoringModifiers];
    unichar c = [ch length] > 0 ? [ch characterAtIndex:0] : 0;
    BOOL shift = ([e modifierFlags] & NSEventModifierFlagShift) != 0;
    if (!((c == NSF10FunctionKey && shift) || c == NSMenuFunctionKey))
        return NO;
    void* peer = ak_table_peer(tv);
    return (peer && g_tbl_menukey && g_tbl_menukey(peer)) ? YES : NO;
    }
/* The native table: an NSTableView whose rows have the toolkit's context menus. */
@interface UXNativeTable : NSTableView
@end
@implementation UXNativeTable
- (NSMenu*)menuForEvent:(NSEvent*)e
    {
    if (ak_table_menu_at(self, [e locationInWindow]))
        return nil;
    return [super menuForEvent:e];
    }
- (void)keyDown:(NSEvent*)e
    {
    if (g_tbl_key ? ak_table_key(self, e) : ak_table_menu_key(self, e))
        return;
    [super keyDown:e];
    }
- (BOOL)accessibilityPerformShowMenu
    {
    void* peer = ak_table_peer(self);
    return (peer && g_tbl_menukey && g_tbl_menukey(peer)) ? YES : NO;
    }
@end
void ux_ak_make_table(int handle, int node, int x, int y, int w, int h, void* peer)
    {
    NSView* content = g_view[handle];
    if (!content || node < 0 || node >= UX_MAXN)
        return;
    NSScrollView* sv = [[NSScrollView alloc] initWithFrame:NSMakeRect(x, y, w, h)];
    [sv setHasVerticalScroller:YES];
    [sv setBorderType:NSBezelBorder];
    NSTableView* tv = [[UXNativeTable alloc] initWithFrame:[[sv contentView] bounds]];
    [tv setUsesAlternatingRowBackgroundColors:YES];
    [tv setColumnAutoresizingStyle:NSTableViewUniformColumnAutoresizingStyle];
    [tv setAllowsMultipleSelection:((peer && g_tbl_multi && g_tbl_multi(peer)) ? YES : NO)];
    int ncols = (peer && g_tbl_cols) ? g_tbl_cols(peer) : 0;
    BOOL stub = ncols <= 0;
    if (ncols <= 0)
        ncols = 1;
    for (int c = 0; c < ncols; c++)
        {
        NSTableColumn* tc = [[NSTableColumn alloc] initWithIdentifier:[NSString stringWithFormat:@"%d", c]];
        const char* ti = (peer && g_tbl_title) ? g_tbl_title(peer, c) : "";
        [[tc headerCell] setStringValue:(ti ? ak_ns(ti) : @"")];
        int cw = (peer && g_tbl_width) ? g_tbl_width(peer, c) : 80;
        [tc setWidth:(cw > 0 ? cw : 80)];
        [tv addTableColumn:tc];
        }
    if (ak_untitled(peer, ncols))
        [tv setHeaderView:nil]; /* no titles: no header row */
    ak_single_column_fits(sv, tv);
    UXTableSource* src = [[UXTableSource alloc] init];
    src.peer = peer;
    src.stubColumn = stub;
    [tv setDraggingSourceOperationMask:NSDragOperationCopy forLocal:YES];
    [tv setDraggingSourceOperationMask:NSDragOperationNone forLocal:NO];
    [tv setDataSource:src];
    [tv setDelegate:src];
    [sv setDocumentView:tv];
    ak_table_follow_width(sv);
    [content addSubview:sv];
    g_ctl[handle][node] = sv;      // the scroll view is the positioned/hidden widget
    g_tbl_src[handle][node] = src; // keep the datasource alive
    g_tbl_reloading = 1; /* as for an outline: being made is not the user's deselection */
    [tv reloadData];
    g_tbl_reloading = 0;
    }
void ux_ak_table_reload(int handle, int node)
    {
    if (node < 0 || node >= UX_MAXN)
        return;
    NSScrollView* sv = (NSScrollView*)g_ctl[handle][node];
    if (![sv isKindOfClass:[NSScrollView class]])
        return;
    NSTableView* tv = (NSTableView*)[sv documentView];
    // columns added after the table was made: rebuild them from the peer.  Also when the count
    // happens to match the stand-in column a table made with none gets (a form makes the table,
    // then the app adds its one column): the stand-in's 80 px is not the width the app gave.
    UXTableSource* src = g_tbl_src[handle][node];
    void* peer = src ? src.peer : NULL;
    /* allowsMultipleSelection set (or cleared) since the table was made */
    if (peer && g_tbl_multi && [tv allowsMultipleSelection] != (g_tbl_multi(peer) ? YES : NO))
        [tv setAllowsMultipleSelection:(g_tbl_multi(peer) ? YES : NO)];
    int want = (peer && g_tbl_cols) ? g_tbl_cols(peer) : 0;
    if (want > 0 && (want != (int)[[tv tableColumns] count] || src.stubColumn))
        {
        src.stubColumn = NO;
        while ([[tv tableColumns] count])
            [tv removeTableColumn:[[tv tableColumns] lastObject]];
        for (int c = 0; c < want; c++)
            {
            NSTableColumn* tc = [[NSTableColumn alloc] initWithIdentifier:[NSString stringWithFormat:@"%d", c]];
            const char* ti = g_tbl_title ? g_tbl_title(peer, c) : "";
            [[tc headerCell] setStringValue:(ti ? ak_ns(ti) : @"")];
            int cw = g_tbl_width ? g_tbl_width(peer, c) : 80;
            [tc setWidth:(cw > 0 ? cw : 80)];
            [tv addTableColumn:tc];
            }
        if (ak_untitled(peer, want))
            [tv setHeaderView:nil];
        ak_single_column_fits(sv, tv);
        }
    // reloadData clears the selection; a repaint must not lose it (the app repaints on every row
    // click, to update its own views).  Save + restore the FULL set (multi-select), guarded so the
    // restore is not read back as a fresh click that would re-fire the delegate and repaint again.
    NSIndexSet* sel = [tv selectedRowIndexes];
    NSInteger nrows = [tv numberOfRows];
    NSMutableIndexSet* keep = [NSMutableIndexSet indexSet];
    [sel enumerateIndexesUsingBlock:^(NSUInteger idx, BOOL* stop) {
      if ((NSInteger)idx < nrows)
          [keep addIndex:idx];
    }];
    g_tbl_reloading = 1;
    [tv reloadData];
    if ([keep count])
        [tv selectRowIndexes:keep byExtendingSelection:NO];
    g_tbl_reloading = 0;
    }

// Put a selection INTO the table (replay, or app code).  g_tbl_reloading is the same guard the
// reload above uses: without it selectRowIndexes comes straight back through
// tableViewSelectionDidChange as "the user clicked", and the model we are copying FROM is rewritten
// underneath us mid-push.
/* Scroll the native table or outline at node the least that brings row into view. */
void ux_ak_table_scroll_to_row(int handle, int node, int row)
    {
    if (handle <= 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN)
        return;
    NSScrollView* sv = (NSScrollView*)g_ctl[handle][node];
    if (![sv isKindOfClass:[NSScrollView class]])
        return;
    NSTableView* tv = (NSTableView*)[sv documentView];
    if (tv && row >= 0 && row < [tv numberOfRows])
        [tv scrollRowToVisible:row];
    }
/* For tests: the rows the native table at node shows whole (first, last), or -1, -1. */
void ux_ak_test_table_visible_rows(int handle, int node, int* first, int* last)
    {
    *first = -1;
    *last = -1;
    if (handle <= 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN)
        return;
    NSScrollView* sv = (NSScrollView*)g_ctl[handle][node];
    if (![sv isKindOfClass:[NSScrollView class]])
        return;
    NSTableView* tv = (NSTableView*)[sv documentView];
    if (!tv)
        return;
    NSRect vis = [tv visibleRect];
    NSRange r = [tv rowsInRect:vis];
    if (r.length == 0)
        return;
    int f = (int)r.location, l = (int)(r.location + r.length - 1);
    if (!NSContainsRect(vis, [tv rectOfRow:f]))
        f++;
    if (!NSContainsRect(vis, [tv rectOfRow:l]))
        l--;
    *first = f;
    *last = l;
    }
/* For tests: the row the native table at node has selected (-1 none). */
int ux_ak_test_table_selected_row(int handle, int node)
    {
    if (handle <= 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN)
        return -1;
    NSScrollView* sv = (NSScrollView*)g_ctl[handle][node];
    if (![sv isKindOfClass:[NSScrollView class]])
        return -1;
    NSTableView* tv = (NSTableView*)[sv documentView];
    return tv ? (int)[tv selectedRow] : -1;
    }
void ux_ak_table_select(int handle, int node, int* rows, int n)
    {
    if (node < 0 || node >= UX_MAXN)
        return;
    NSScrollView* sv = (NSScrollView*)g_ctl[handle][node]; // the table rides in a scroll view
    if (![sv isKindOfClass:[NSScrollView class]])
        return;
    NSTableView* tv = (NSTableView*)[sv documentView];
    if (!tv)
        return;
    NSMutableIndexSet* set = [NSMutableIndexSet indexSet];
    for (int i = 0; i < n; i++)
        if (rows[i] >= 0 && rows[i] < [tv numberOfRows])
            [set addIndex:(NSUInteger)rows[i]];
    g_tbl_reloading = 1;
    if ([set count])
        [tv selectRowIndexes:set byExtendingSelection:NO];
    else
        [tv deselectAll:nil];
    g_tbl_reloading = 0;
    }

// ---- native NSOutlineView (a TREE overlaying the peer UXOutlineView) --------------------------
// Item-based, like an outline datasource: the control asks for the children/value of an ITEM, which
// is the app's node.  A node is a raw xtc pointer, not an ObjC object, so it is boxed in an NSValue
// for the control to hold (NSValue equality is pointer equality, which is exactly the item identity
// NSOutlineView needs for its expansion state).  Columns/selection reuse the table hooks.
typedef int (*ux_ol_children_fn)(void* peer, void* item);
typedef void* (*ux_ol_child_fn)(void* peer, void* item, int i);
typedef int (*ux_ol_expandable_fn)(void* peer, void* item);
typedef const char* (*ux_ol_value_fn)(void* peer, void* item, int col);
typedef void (*ux_ol_didexpand_fn)(void* peer, void* item, int on);
static ux_ol_children_fn g_ol_children = 0;
static ux_ol_child_fn g_ol_child = 0;
static ux_ol_expandable_fn g_ol_expandable = 0;
static ux_ol_value_fn g_ol_value = 0;
static ux_ol_didexpand_fn g_ol_didexpand = 0;
static ux_ol_value_fn g_ol_dragtext = 0; /* what a dragged row carries, or NULL: it does not drag */
void ux_ak_set_outline_drag_hook(void* fn)
    {
    g_ol_dragtext = (ux_ol_value_fn)fn;
    }
void ux_ak_set_outline_hooks(void* children, void* child, void* expandable, void* value, void* didexpand)
    {
    g_ol_children = (ux_ol_children_fn)children;
    g_ol_child = (ux_ol_child_fn)child;
    g_ol_expandable = (ux_ol_expandable_fn)expandable;
    g_ol_value = (ux_ol_value_fn)value;
    g_ol_didexpand = (ux_ol_didexpand_fn)didexpand;
    }

@interface UXOutlineSource : NSObject <NSOutlineViewDataSource, NSOutlineViewDelegate, NSDraggingSource>
@property(assign, nonatomic) void* peer;
@property(assign, nonatomic) int handle; // the window, for drop points in its content's terms
@property(strong, nonatomic) NSString* dragText; // what the row being dragged carries
@end
/* An NSOutlineView that also starts a row's drag on the secondary button, as the primary one does:
   a right-drag (or control-drag) is how a connection is drawn from a row.  A right-click that does
   not move is the ordinary one. */
@interface UXNativeOutline : NSOutlineView
@end
@implementation UXNativeOutline
- (NSMenu*)menuForEvent:(NSEvent*)e
    {
    if (ak_table_menu_at(self, [e locationInWindow]))
        return nil;
    return [super menuForEvent:e];
    }
- (void)keyDown:(NSEvent*)e
    {
    if (g_tbl_key ? ak_table_key(self, e) : ak_table_menu_key(self, e))
        return;
    [super keyDown:e];
    }
- (BOOL)accessibilityPerformShowMenu
    {
    void* peer = ak_table_peer(self);
    return (peer && g_tbl_menukey && g_tbl_menukey(peer)) ? YES : NO;
    }
- (void)rightMouseDown:(NSEvent*)e
    {
    NSPoint p = [self convertPoint:[e locationInWindow] fromView:nil];
    NSInteger row = [self rowAtPoint:p];
    id item = row >= 0 ? [self itemAtRow:row] : nil;
    UXOutlineSource* src = (UXOutlineSource*)[self dataSource];
    id<NSPasteboardWriting> w = item ? [src outlineView:self pasteboardWriterForItem:item] : nil;
    if (!w)
        {
        [super rightMouseDown:e];
        return;
        }
    for (;;)
        {
        NSEvent* n = [[self window] nextEventMatchingMask:(NSEventMaskRightMouseDragged | NSEventMaskRightMouseUp)];
        if ([n type] == NSEventTypeRightMouseUp)
            {
            [super rightMouseDown:e];
            return;
            }
        NSPoint q = [self convertPoint:[n locationInWindow] fromView:nil];
        if ((q.x - p.x) * (q.x - p.x) + (q.y - p.y) * (q.y - p.y) > 9)
            {
            NSRect r = [self rectOfRow:row];
            NSDraggingItem* di = [[NSDraggingItem alloc] initWithPasteboardWriter:w];
            NSBitmapImageRep* rep = [self bitmapImageRepForCachingDisplayInRect:r];
            ak_cache_display(self, r, rep);
            NSImage* im = [[NSImage alloc] initWithSize:r.size];
            [im addRepresentation:rep];
            [di setDraggingFrame:r contents:im];
            [self beginDraggingSessionWithItems:@[ di ] event:n source:src];
            return;
            }
        }
    }
@end
@implementation UXOutlineSource
/* The window content's point for a screen point. */
- (NSPoint)contentPoint:(NSPoint)screen
    {
    NSView* content = (self.handle > 0 && self.handle < UX_MAXW) ? g_view[self.handle] : nil;
    if (!content)
        return NSMakePoint(-1, -1);
    NSPoint wp = [[content window] convertPointFromScreen:screen];
    return [content convertPoint:wp fromView:nil];
    }
/* A row's drag begins: the app hears where, so a line can start at the row. */
- (void)began:(NSPoint)screen
    {
    if (!self.dragText || !g_itemHover)
        return;
    NSPoint p = [self contentPoint:screen];
    g_itemHover([self.dragText UTF8String], self.handle, (int)p.x, (int)p.y);
    }
- (void)ended
    {
    if (self.dragText && g_itemHover)
        g_itemHover([self.dragText UTF8String], self.handle, -1, -1);
    self.dragText = nil;
    }
- (void)outlineView:(NSOutlineView*)ov draggingSession:(NSDraggingSession*)s willBeginAtPoint:(NSPoint)p forItems:(NSArray*)items
    {
    [self began:p];
    }
- (void)outlineView:(NSOutlineView*)ov draggingSession:(NSDraggingSession*)s endedAtPoint:(NSPoint)p operation:(NSDragOperation)op
    {
    [self ended];
    }
/* As the source of a right-drag's session (UXNativeOutline). */
- (NSDragOperation)draggingSession:(NSDraggingSession*)s sourceOperationMaskForDraggingContext:(NSDraggingContext)c
    {
    return c == NSDraggingContextWithinApplication ? NSDragOperationCopy : NSDragOperationNone;
    }
- (void)draggingSession:(NSDraggingSession*)s willBeginAtPoint:(NSPoint)p
    {
    [self began:p];
    }
- (void)draggingSession:(NSDraggingSession*)s endedAtPoint:(NSPoint)p operation:(NSDragOperation)op
    {
    [self ended];
    }
/* A row dragged out: what the app says it carries, as the app's private row type. */
- (id<NSPasteboardWriting>)outlineView:(NSOutlineView*)ov pasteboardWriterForItem:(id)item
    {
    void* it = item ? [(NSValue*)item pointerValue] : NULL;
    const char* t = (self.peer && g_ol_dragtext && it) ? g_ol_dragtext(self.peer, it, 0) : NULL;
    if (!t)
        return nil;
    NSPasteboardItem* pb = [[NSPasteboardItem alloc] init];
    self.dragText = ak_ns(t);
    [pb setString:self.dragText forType:AK_ROW_TYPE];
    return pb;
    }
/* A row dragged over another: it is dropped ON that row (the row is highlighted), not between rows.
   The app hears it as a drop on the window at the row's point. */
- (NSDragOperation)outlineView:(NSOutlineView*)ov validateDrop:(id<NSDraggingInfo>)info
                  proposedItem:(id)item proposedChildIndex:(NSInteger)index
    {
    if (![[info draggingPasteboard] stringForType:AK_ROW_TYPE] || !g_itemDrop)
        return NSDragOperationNone;
    NSInteger row = [ov rowAtPoint:[ov convertPoint:[info draggingLocation] fromView:nil]];
    id target = row >= 0 ? [ov itemAtRow:row] : nil;
    if (!target)
        return NSDragOperationNone;
    [ov setDropItem:target dropChildIndex:NSOutlineViewDropOnItemIndex];
    if (g_itemHover)
        {
        NSPoint p = [self contentPoint:[[ov window] convertPointToScreen:[info draggingLocation]]];
        g_itemHover([[[info draggingPasteboard] stringForType:AK_ROW_TYPE] UTF8String], self.handle, (int)p.x, (int)p.y);
        }
    return NSDragOperationCopy;
    }
- (BOOL)outlineView:(NSOutlineView*)ov acceptDrop:(id<NSDraggingInfo>)info item:(id)item childIndex:(NSInteger)index
    {
    NSString* t = [[info draggingPasteboard] stringForType:AK_ROW_TYPE];
    NSView* content = (self.handle > 0 && self.handle < UX_MAXW) ? g_view[self.handle] : nil;
    if (!t || !g_itemDrop || !content)
        return NO;
    NSPoint p = [content convertPoint:[info draggingLocation] fromView:nil];
    if (g_itemHover)
        g_itemHover([t UTF8String], self.handle, -1, -1);
    g_itemDrop([t UTF8String], self.handle, (int)p.x, (int)p.y);
    return YES;
    }
- (NSInteger)outlineView:(NSOutlineView*)ov numberOfChildrenOfItem:(id)item
    {
    void* it = item ? [(NSValue*)item pointerValue] : NULL;
    return (self.peer && g_ol_children) ? g_ol_children(self.peer, it) : 0;
    }
- (id)outlineView:(NSOutlineView*)ov child:(NSInteger)i ofItem:(id)item
    {
    void* it = item ? [(NSValue*)item pointerValue] : NULL;
    void* c = (self.peer && g_ol_child) ? g_ol_child(self.peer, it, (int)i) : NULL;
    return c ? [NSValue valueWithPointer:c] : nil;
    }
- (BOOL)outlineView:(NSOutlineView*)ov isItemExpandable:(id)item
    {
    void* it = item ? [(NSValue*)item pointerValue] : NULL;
    return (self.peer && g_ol_expandable && it && g_ol_expandable(self.peer, it)) ? YES : NO;
    }
- (id)outlineView:(NSOutlineView*)ov objectValueForTableColumn:(NSTableColumn*)col byItem:(id)item
    {
    void* it = item ? [(NSValue*)item pointerValue] : NULL;
    int c = col.identifier ? [col.identifier intValue] : 0;
    const char* s = (self.peer && g_ol_value && it) ? g_ol_value(self.peer, it, c) : "";
    return s ? ak_ns(s) : @"";
    }
/* Cell views (UXOutlineDataSource.viewForItem / attributedValueForItem) and rows of their own heights
 * (heightOfItem), as the table has them: a cell with a view or styled text is a self-drawn view the
 * toolkit draws the outline's own cell into, the rest a label; the outline is view-based for that. */
- (NSView*)outlineView:(NSOutlineView*)ov viewForTableColumn:(NSTableColumn*)col item:(id)item
    {
    int c = col.identifier ? [col.identifier intValue] : 0;
    int row = (int)[ov rowForItem:item];
    if (self.peer && g_tbl_drawn && row >= 0 && g_tbl_drawn(self.peer, row, c))
        {
        UXCellDrawView* d = [ov makeViewWithIdentifier:@"xgdraw" owner:self];
        if (!d)
            {
            d = [[UXCellDrawView alloc] initWithFrame:NSZeroRect];
            d.identifier = @"xgdraw";
            }
        d.peer = self.peer;
        d.row = row;
        d.col = c;
        [d setNeedsDisplay:YES];
        return d;
        }
    NSTableCellView* cv = [ov makeViewWithIdentifier:@"xgolcell" owner:self];
    if (!cv)
        {
        cv = [[NSTableCellView alloc] initWithFrame:NSZeroRect];
        cv.identifier = @"xgolcell";
        NSTextField* tf = [NSTextField labelWithString:@""];
        tf.lineBreakMode = NSLineBreakByTruncatingTail;
        tf.translatesAutoresizingMaskIntoConstraints = NO;
        [cv addSubview:tf];
        cv.textField = tf;
        [NSLayoutConstraint activateConstraints:@[
            [tf.leadingAnchor constraintEqualToAnchor:cv.leadingAnchor constant:2],
            [tf.trailingAnchor constraintEqualToAnchor:cv.trailingAnchor constant:-2],
            [tf.centerYAnchor constraintEqualToAnchor:cv.centerYAnchor],
        ]];
        }
    cv.textField.stringValue = [self outlineView:ov objectValueForTableColumn:col byItem:item];
    return cv;
    }
- (CGFloat)outlineView:(NSOutlineView*)ov heightOfRowByItem:(id)item
    {
    int row = (int)[ov rowForItem:item];
    int h = (self.peer && g_tbl_height && row >= 0) ? g_tbl_height(self.peer, row) : 0;
    return h > 0 ? (CGFloat)h : [ov rowHeight];
    }
// The native control owns the expand/collapse UX; mirror it into the neutral outline so its flattened
// row list (which native selection is reported against) stays in step.
- (void)outlineViewItemDidExpand:(NSNotification*)note
    {
    id item = [note.userInfo objectForKey:@"NSObject"];
    if (self.peer && g_ol_didexpand && item)
        g_ol_didexpand(self.peer, [(NSValue*)item pointerValue], 1);
    }
- (void)outlineViewItemDidCollapse:(NSNotification*)note
    {
    id item = [note.userInfo objectForKey:@"NSObject"];
    if (self.peer && g_ol_didexpand && item)
        g_ol_didexpand(self.peer, [(NSValue*)item pointerValue], 0);
    }
- (void)outlineViewSelectionDidChange:(NSNotification*)note
    {
    if (g_tbl_reloading)
        return;
    NSOutlineView* ov = [note object];
    if (!self.peer || !g_tbl_selset)
        return;
    NSIndexSet* sel = [ov selectedRowIndexes];
    int n = (int)[sel count];
    int stackrows[64];
    int* rows = (n <= 64) ? stackrows : (int*)malloc(sizeof(int) * (n ? n : 1));
    __block int k = 0;
    [sel enumerateIndexesUsingBlock:^(NSUInteger idx, BOOL* stop) {
      rows[k++] = (int)idx;
    }];
    g_tbl_selset(self.peer, rows, n);
    if (rows != stackrows)
        free(rows);
    }
@end

/* The source-list look (UXOutlineView.setSourceList): the platform's sidebar style, view-based rows
   with an SF Symbol in front of the title and the badge (an unread count) as a grey number at the
   right, as Mail shows it; group headings are the outline's own group rows, never selected.  Only a
   source list gets this delegate: an outline turns view-based when its delegate answers
   viewForTableColumn, and every other outline stays as it was. */
typedef const char* (*ux_ol_str_fn)(void* peer, void* item);
typedef int (*ux_ol_flag_fn)(void* peer, void* item);
typedef int (*ux_ol_is_sl_fn)(void* peer);
static ux_ol_is_sl_fn g_ol_is_sl = 0;
static ux_ol_str_fn g_ol_badge = 0;
static ux_ol_flag_fn g_ol_group = 0;
static ux_ol_str_fn g_ol_icon = 0;
static ux_ol_flag_fn g_ol_isexp = 0; /* whether the model has an item open */
void ux_ak_set_outline_expanded_hook(void* fn)
    {
    g_ol_isexp = (ux_ol_flag_fn)fn;
    }
void ux_ak_set_sourcelist_hooks(void* isSourceList, void* badge, void* group, void* icon)
    {
    g_ol_is_sl = (ux_ol_is_sl_fn)isSourceList;
    g_ol_badge = (ux_ol_str_fn)badge;
    g_ol_group = (ux_ol_flag_fn)group;
    g_ol_icon = (ux_ol_str_fn)icon;
    }
/* A sidebar row's label and icon: on screen they draw under the sidebar's vibrant appearance and the
 * window server blends them over its material; a capture has no compositing, and the blend drawn
 * into a bitmap comes out dim (dark grey text on a dark sidebar).  In a capture they draw under the
 * plain appearance of the same kind instead (dark for vibrant dark, light for vibrant light). */
static void ak_draw_plain(NSView* v, void (^draw)(void))
    {
    NSAppearanceName n = [[v effectiveAppearance] bestMatchFromAppearancesWithNames:@[
        NSAppearanceNameVibrantDark, NSAppearanceNameVibrantLight, NSAppearanceNameDarkAqua, NSAppearanceNameAqua ]];
    BOOL vibrant = [n isEqualToString:NSAppearanceNameVibrantDark] || [n isEqualToString:NSAppearanceNameVibrantLight];
    if (!g_capture || !vibrant)
        {
        draw();
        return;
        }
    NSAppearance* plain = [NSAppearance appearanceNamed:([n isEqualToString:NSAppearanceNameVibrantDark] ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua)];
    [plain performAsCurrentDrawingAppearance:draw];
    }
@interface UXSLLabel : NSTextField
@end
@implementation UXSLLabel
- (void)drawRect:(NSRect)r
    {
    NSAppearanceName n = [[self effectiveAppearance] bestMatchFromAppearancesWithNames:@[
        NSAppearanceNameVibrantDark, NSAppearanceNameVibrantLight, NSAppearanceNameDarkAqua, NSAppearanceNameAqua ]];
    BOOL vibrant = [n isEqualToString:NSAppearanceNameVibrantDark] || [n isEqualToString:NSAppearanceNameVibrantLight];
    if (!g_capture || !vibrant)
        {
        [super drawRect:r];
        return;
        }
    /* the cell draws by the view's own (vibrant) appearance whatever is current: draw the words here,
       in the text colour as the plain appearance of the same kind has it */
    NSAppearance* plain = [NSAppearance appearanceNamed:([n isEqualToString:NSAppearanceNameVibrantDark] ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua)];
    __block NSColor* ink = nil;
    [plain performAsCurrentDrawingAppearance:^{
      ink = [[self textColor] colorUsingColorSpace:[NSColorSpace sRGBColorSpace]];
    }];
    NSMutableParagraphStyle* ps = [[NSMutableParagraphStyle alloc] init];
    [ps setLineBreakMode:NSLineBreakByTruncatingTail];
    [ps setAlignment:[self alignment]];
    NSDictionary* at = @{ NSFontAttributeName : [self font] ?: [NSFont systemFontOfSize:13],
                          NSForegroundColorAttributeName : ink ?: [NSColor labelColor],
                          NSParagraphStyleAttributeName : ps };
    NSRect tr = [[self cell] titleRectForBounds:[self bounds]];
    [[self stringValue] drawWithRect:tr options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingTruncatesLastVisibleLine attributes:at];
    }
- (BOOL)allowsVibrancy
    {
    return g_capture ? NO : [super allowsVibrancy];
    }
@end
@interface UXSLImage : NSImageView
@end
@implementation UXSLImage
- (void)drawRect:(NSRect)r
    {
    ak_draw_plain(self, ^{ [super drawRect:r]; });
    }
- (BOOL)allowsVibrancy
    {
    return g_capture ? NO : [super allowsVibrancy];
    }
@end
@interface UXSourceListSource : UXOutlineSource
@end
// An SF Symbol image from a "|"-separated list, newest first (UXIcon.sfSymbol): the first symbol
// this macOS has, or nil.
static NSImage* ak_symbol_image(const char* syms)
    {
    if (!syms || !syms[0])
        return nil;
    if (@available(macOS 11.0, *))
        {
        for (NSString* one in [ak_ns(syms) componentsSeparatedByString:@"|"])
            {
            NSImage* im = [one length] ? [NSImage imageWithSystemSymbolName:one accessibilityDescription:nil] : nil;
            if (im)
                return im;
            }
        }
    return nil;
    }
@implementation UXSourceListSource
- (BOOL)isGroup:(id)item
    {
    void* it = item ? [(NSValue*)item pointerValue] : NULL;
    return (self.peer && g_ol_group && it && g_ol_group(self.peer, it)) ? YES : NO;
    }
- (BOOL)outlineView:(NSOutlineView*)ov isGroupItem:(id)item
    {
    return [self isGroup:item];
    }
- (BOOL)outlineView:(NSOutlineView*)ov shouldSelectItem:(id)item
    {
    return ![self isGroup:item];
    }
- (NSView*)outlineView:(NSOutlineView*)ov viewForTableColumn:(NSTableColumn*)col item:(id)item
    {
    void* it = item ? [(NSValue*)item pointerValue] : NULL;
    int c = col.identifier ? [col.identifier intValue] : 0;
    const char* title = (self.peer && g_ol_value && it) ? g_ol_value(self.peer, it, c) : "";
    BOOL group = [self isGroup:item];
    NSString* ident = group ? @"UXSLGroup" : @"UXSLCell";
    NSTableCellView* v = [ov makeViewWithIdentifier:ident owner:self];
    if (!v)
        {
        v = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, col.width, [ov rowHeight])];
        [v setIdentifier:ident];
        NSTextField* tf = [UXSLLabel labelWithString:@""];
        [tf setLineBreakMode:NSLineBreakByTruncatingTail];
        [tf setTranslatesAutoresizingMaskIntoConstraints:NO];
        [v addSubview:tf];
        [v setTextField:tf];
        if (!group)
            {
            NSImageView* iv = [[UXSLImage alloc] initWithFrame:NSZeroRect];
            [iv setTranslatesAutoresizingMaskIntoConstraints:NO];
            [v addSubview:iv];
            [v setImageView:iv];
            NSTextField* badge = [NSTextField labelWithString:@""];
            [badge setIdentifier:@"UXSLBadge"];
            [badge setTextColor:[NSColor secondaryLabelColor]];
            [badge setAlignment:NSTextAlignmentRight];
            [badge setTranslatesAutoresizingMaskIntoConstraints:NO];
            [badge setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
            [v addSubview:badge];
            [NSLayoutConstraint activateConstraints:@[
                [iv.leadingAnchor constraintEqualToAnchor:v.leadingAnchor constant:2],
                [iv.centerYAnchor constraintEqualToAnchor:v.centerYAnchor],
                [iv.widthAnchor constraintEqualToConstant:18],
                [tf.leadingAnchor constraintEqualToAnchor:iv.trailingAnchor constant:5],
                [tf.centerYAnchor constraintEqualToAnchor:v.centerYAnchor],
                [badge.leadingAnchor constraintGreaterThanOrEqualToAnchor:tf.trailingAnchor constant:4],
                [badge.trailingAnchor constraintEqualToAnchor:v.trailingAnchor constant:-6],
                [badge.centerYAnchor constraintEqualToAnchor:v.centerYAnchor],
            ]];
            }
        else
            {
            /* A heading spans the row: its width is the row's, never its words' as measured once in
               some font, so it is cut short only where the row ends (rock 53).  It does not push the
               row wider either. */
            [tf setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
            [NSLayoutConstraint activateConstraints:@[
                [tf.leadingAnchor constraintEqualToAnchor:v.leadingAnchor constant:2],
                [tf.trailingAnchor constraintEqualToAnchor:v.trailingAnchor constant:-2],
                [tf.centerYAnchor constraintEqualToAnchor:v.centerYAnchor],
            ]];
            }
        }
    if (group)
        {
        /* Every heading in the sidebar's own heading style, set here rather than left to AppKit, which
           gives it to some group rows and not others (a second heading drew in the item font). */
        [[v textField] setFont:[NSFont systemFontOfSize:[NSFont smallSystemFontSize] weight:NSFontWeightSemibold]];
        [[v textField] setTextColor:[NSColor secondaryLabelColor]];
        }
    [[v textField] setStringValue:title ? ak_ns(title) : @""];
    if (!group)
        {
        const char* sym = (self.peer && g_ol_icon && it) ? g_ol_icon(self.peer, it) : NULL;
        NSImage* im = nil;
        if (sym && sym[0])
            {
            im = ak_symbol_image(sym);
            }
        [[v imageView] setImage:im];
        [[v imageView] setHidden:(im == nil)];
        const char* b = (self.peer && g_ol_badge && it) ? g_ol_badge(self.peer, it) : NULL;
        for (NSView* sub in [v subviews])
            if ([[sub identifier] isEqualToString:@"UXSLBadge"])
                [(NSTextField*)sub setStringValue:(b && b[0]) ? ak_ns(b) : @""];
        }
    return v;
    }
@end
/* The platform's sidebar on an outline: its own background, selection and group rows, no header or
   border, one column the sidebar's width (so a badge sits at its right edge). */
static void ak_outline_sidebar(NSScrollView* sv, NSOutlineView* ov)
    {
    if (@available(macOS 11.0, *))
        [ov setStyle:NSTableViewStyleSourceList];
    [ov setSelectionHighlightStyle:NSTableViewSelectionHighlightStyleSourceList];
    [ov setUsesAlternatingRowBackgroundColors:NO]; /* a sidebar never stripes */
    [ov setHeaderView:nil];
    [ov setRowHeight:24];
    [ov setIndentationPerLevel:12];
    NSTableColumn* first = [ov outlineTableColumn];
    [first setWidth:[[sv contentView] bounds].size.width];
    [first setResizingMask:NSTableColumnAutoresizingMask];
    [ov setColumnAutoresizingStyle:NSTableViewLastColumnOnlyAutoresizingStyle];
    [sv setBorderType:NSNoBorder];
    [sv setDrawsBackground:NO];
    }
/* Open, in the native outline, every item the model has open (rows grow as items open, so the walk
   reads the count each time). */
static void ak_outline_expand_model(NSOutlineView* ov, void* peer)
    {
    if (!peer || !g_ol_isexp)
        return;
    for (NSInteger r = 0; r < [ov numberOfRows]; r++)
        {
        id item = [ov itemAtRow:r];
        void* it = item ? [(NSValue*)item pointerValue] : NULL;
        if (it && [ov isExpandable:item] && ![ov isItemExpanded:item] && g_ol_isexp(peer, it))
            [ov expandItem:item];
        }
    }

static UXOutlineSource* g_ol_src[UX_MAXW][UX_MAXN];

// ---- native NSToolbar (window chrome, with the customization sheet + icon/text modes) ----------
/* A search item (UXTB_SEARCH) is an NSSearchToolbarItem (macOS 11; before that an NSSearchField in a
   plain item), its field delegated here: each edit and Return go to the toolbar's hooks by tag. */
typedef void (*ux_tb_search_fn)(int handle, int node, int tag, const char* text);
typedef void (*ux_tb_submit_fn)(int handle, int node, int tag);
static ux_tb_search_fn g_tb_search_changed = 0;
static ux_tb_submit_fn g_tb_search_submitted = 0;
static NSMutableDictionary* g_tb_search_fields; /* "handle/tag" -> NSSearchField */
void ux_ak_set_toolbar_search_hooks(void* changed, void* submitted)
    {
    g_tb_search_changed = (ux_tb_search_fn)changed;
    g_tb_search_submitted = (ux_tb_submit_fn)submitted;
    }
/* The user rearranged the bar (the customization palette, or a Cmd-drag): its items, in order, as
   "t5" (an item's tag), "s6" (a search item's), "flex" and "space", separated by commas. */
typedef void (*ux_tb_changed_fn)(int handle, int node, const char* items);
static ux_tb_changed_fn g_tb_changed = 0;
void ux_ak_set_toolbar_changed_hook(void* changed)
    {
    g_tb_changed = (ux_tb_changed_fn)changed;
    }
@interface UXToolbarDelegate : NSObject <NSToolbarDelegate, NSSearchFieldDelegate>
@property(assign, nonatomic) int handle;
@property(assign, nonatomic) int node;
@property(strong, nonatomic) NSMutableArray* order;       // NSToolbarItemIdentifiers, default order
@property(strong, nonatomic) NSMutableDictionary* labels; // ident -> NSString
@property(strong, nonatomic) NSMutableDictionary* tagmap; // ident -> NSNumber
@property(strong, nonatomic) NSMutableDictionary* icons;  // ident -> NSImage (an SF Symbol or the app's)
@property(strong, nonatomic) NSMutableDictionary* tips;   // ident -> NSString, the item's tooltip
@property(strong, nonatomic) NSMutableDictionary* widths; // a search item's ident -> NSNumber
@property(assign, nonatomic) BOOL selectable;             // the items are tabs (UXToolbar.setSelectable)
@property(strong, nonatomic) NSMutableArray* allowed;      // items the palette offers that are not on the bar
@property(strong, nonatomic) NSMutableArray* defaults;     // the app's default set (the palette's "default set")
@property(assign, nonatomic) BOOL reportQueued;            // a change report is on its way to the model
@end
/* UXToolbar.setItemEnabled: the greyed-out items, "handle/tag", applied to every NSToolbarItem made
   for them (the bar, a rebuild, the customization palette) and to the live ones when it changes. */
static NSMutableSet* g_tb_disabled;
static void ak_tb_apply_enabled(int handle, NSToolbarItem* it)
    {
    BOOL on = !(g_tb_disabled && [g_tb_disabled containsObject:[NSString stringWithFormat:@"%d/%ld", handle, (long)[it tag]]]);
    [it setAutovalidates:NO]; /* or AppKit enables it again on its own */
    [it setEnabled:on];
    if ([[it view] isKindOfClass:[NSControl class]])
        [(NSControl*)[it view] setEnabled:on];
    }
@implementation UXToolbarDelegate
/* The bar is built from the model's arrangement (order); the palette's default set is the app's
   default set, where it gave one (UXToolbar.setDefaultItems). */
- (NSArray*)toolbarDefaultItemIdentifiers:(NSToolbar*)tb
    {
    if ([self.defaults count] && [tb customizationPaletteIsRunning])
        return self.defaults;
    return self.order;
    }
/* The palette (or a Cmd-drag) added or removed an item: tell the model the new arrangement, once the
   change has landed. */
- (void)toolbarWillAddItem:(NSNotification*)note
    {
    [self queueReport:[note object]];
    }
- (void)toolbarDidRemoveItem:(NSNotification*)note
    {
    [self queueReport:[note object]];
    }
- (void)queueReport:(NSToolbar*)tb
    {
    if (self.reportQueued || ![self.allowed count] && ![self.defaults count])
        return;
    self.reportQueued = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        self.reportQueued = NO;
        [self reportItems:tb];
    });
    }
- (void)reportItems:(NSToolbar*)tb
    {
    NSMutableArray* parts = [NSMutableArray array];
    for (NSToolbarItem* it in [tb items])
        {
        NSString* ident = [it itemIdentifier];
        if ([ident isEqualToString:NSToolbarFlexibleSpaceItemIdentifier])
            [parts addObject:@"flex"];
        else if ([ident isEqualToString:NSToolbarSpaceItemIdentifier])
            [parts addObject:@"space"];
        else if (self.tagmap[ident])
            [parts addObject:[NSString stringWithFormat:@"%@%d", [ident hasPrefix:@"xgtbs_"] ? @"s" : @"t", [self.tagmap[ident] intValue]]];
        }
    if (g_tb_changed)
        g_tb_changed(self.handle, self.node, [[parts componentsJoinedByString:@","] UTF8String]);
    }
/* A selectable toolbar's items are its panes: every plain item can be the selected one. */
- (NSArray*)toolbarSelectableItemIdentifiers:(NSToolbar*)tb
    {
    if (!self.selectable)
        return @[];
    NSMutableArray* a = [NSMutableArray array];
    for (NSString* ident in self.order)
        if (self.tagmap[ident] && ![ident hasPrefix:@"xgtbs_"])
            [a addObject:ident];
    return a;
    }
- (NSArray*)toolbarAllowedItemIdentifiers:(NSToolbar*)tb
    {
    NSMutableArray* a = [self.order mutableCopy];
    for (NSString* ident in self.allowed)
        if (![a containsObject:ident])
            [a addObject:ident];
    if (![a containsObject:NSToolbarFlexibleSpaceItemIdentifier])
        [a addObject:NSToolbarFlexibleSpaceItemIdentifier];
    if (![a containsObject:NSToolbarSpaceItemIdentifier])
        [a addObject:NSToolbarSpaceItemIdentifier];
    return a;
    }
- (NSToolbarItem*)toolbar:(NSToolbar*)tb itemForItemIdentifier:(NSString*)ident willBeInsertedIntoToolbar:(BOOL)flag
    {
    if ([ident hasPrefix:@"xgtbs_"])
        {
        int tag = [self.tagmap[ident] intValue];
        NSString* prompt = self.labels[ident] ?: @"";
        NSSearchField* sf = nil;
        NSToolbarItem* item = nil;
        if (@available(macOS 11.0, *))
            {
            NSSearchToolbarItem* si = [[NSSearchToolbarItem alloc] initWithItemIdentifier:ident];
            sf = [si searchField];
            CGFloat w = [self.widths[ident] doubleValue];
            if (w > 0)
                [si setPreferredWidthForSearchField:w];
            item = si;
            }
        else
            {
            item = [[NSToolbarItem alloc] initWithItemIdentifier:ident];
            sf = [[NSSearchField alloc] initWithFrame:NSMakeRect(0, 0, [self.widths[ident] doubleValue] ?: 180, 22)];
            [item setView:sf];
            }
        [[sf cell] setPlaceholderString:prompt];
        [sf setTag:tag];
        [sf setDelegate:self];
        [item setLabel:prompt];
        [item setPaletteLabel:prompt];
        [item setTag:tag];
        if (!g_tb_search_fields)
            g_tb_search_fields = [NSMutableDictionary dictionary];
        g_tb_search_fields[[NSString stringWithFormat:@"%d/%d", self.handle, tag]] = sf;
        ak_tb_apply_enabled(self.handle, item);
        return item;
        }
    NSToolbarItem* it = [[NSToolbarItem alloc] initWithItemIdentifier:ident];
    NSString* label = self.labels[ident] ?: ident;
    [it setLabel:label];
    [it setPaletteLabel:label];
    NSImage* img = self.icons[ident];
    if (!img)
        {
        // no icon: a text button, not an empty or a generic picture
        NSButton* b = [NSButton buttonWithTitle:label target:self action:@selector(xgToolbarButton:)];
        [b setBezelStyle:NSBezelStyleTexturedRounded];
        [b setTag:[self.tagmap[ident] intValue]];
        [it setView:b];
        [it setLabel:@""]; // the button says it; the customization palette keeps the name
        [it setTag:[self.tagmap[ident] intValue]];
        [b setToolTip:self.tips[ident]];
        [it setToolTip:self.tips[ident]];
        ak_tb_apply_enabled(self.handle, it);
        return it;
        }
    [it setToolTip:self.tips[ident]];
    [it setImage:img];
    [it setTarget:self];
    [it setAction:@selector(xgToolbarClicked:)];
    [it setTag:[self.tagmap[ident] intValue]];
    ak_tb_apply_enabled(self.handle, it);
    return it;
    }
- (void)controlTextDidChange:(NSNotification*)note
    {
    NSSearchField* sf = [note object];
    if ([sf isKindOfClass:[NSSearchField class]] && g_tb_search_changed)
        g_tb_search_changed(self.handle, self.node, (int)[sf tag], [[sf stringValue] UTF8String]);
    }
- (BOOL)control:(NSControl*)c textView:(NSTextView*)tv doCommandBySelector:(SEL)cmd
    {
    if (cmd == @selector(insertNewline:) && [c isKindOfClass:[NSSearchField class]] && g_tb_search_submitted)
        {
        g_tb_search_submitted(self.handle, self.node, (int)[c tag]);
        return YES;
        }
    return NO;
    }
- (void)xgToolbarClicked:(NSToolbarItem*)sender
    {
    if (g_value_changed)
        g_value_changed(self.handle, self.node, (int)[sender tag]);
    }
- (void)xgToolbarButton:(NSButton*)sender
    {
    if (g_value_changed)
        g_value_changed(self.handle, self.node, (int)[sender tag]);
    }
@end
static id g_tb_delegate[UX_MAXW];        // keep each window's delegate alive
static int g_tb_build_selectable, g_tb_build_preference;
static NSMutableArray* g_tb_build_order; // scratch during begin/add/install
static NSMutableArray *g_tb_build_allowed, *g_tb_build_defaults;
static NSMutableDictionary *g_tb_build_labels, *g_tb_build_tags, *g_tb_build_icons, *g_tb_build_widths, *g_tb_build_tips;

void ux_ak_toolbar_begin(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node)) return;
    (void)handle;
    (void)node;
    g_tb_build_order = [NSMutableArray array];
    g_tb_build_allowed = [NSMutableArray array];
    g_tb_build_defaults = [NSMutableArray array];
    g_tb_build_labels = [NSMutableDictionary dictionary];
    g_tb_build_tags = [NSMutableDictionary dictionary];
    g_tb_build_icons = [NSMutableDictionary dictionary];
    g_tb_build_tips = [NSMutableDictionary dictionary];
    g_tb_build_widths = [NSMutableDictionary dictionary];
    g_tb_build_selectable = 0;
    g_tb_build_preference = 0;
    }
/* While the toolbar is built: its items are tabs (selectable), and it is a settings window's (preference). */
void ux_ak_toolbar_options(int selectable, int preference)
    {
    g_tb_build_selectable = selectable;
    g_tb_build_preference = preference;
    }
/* A selectable toolbar's selected item, by tag (none for -1), as the model has it. */
void ux_ak_toolbar_select(int handle, int tag)
    {
    if (handle <= 0 || handle >= UX_MAXW || !g_win[handle])
        return;
    UXToolbarDelegate* d = g_tb_delegate[handle];
    NSToolbar* tb = [g_win[handle] toolbar];
    if (!d || !tb || !d.selectable)
        return;
    NSString* want = nil;
    for (NSString* ident in d.tagmap)
        if ([d.tagmap[ident] intValue] == tag && ![ident hasPrefix:@"xgtbs_"])
            want = ident;
    if (want ? ![want isEqualToString:[tb selectedItemIdentifier] ?: @""] : [tb selectedItemIdentifier] != nil)
        [tb setSelectedItemIdentifier:want];
    }
/* For tests: a click on the native toolbar's item with this tag, as AppKit delivers one (a selectable
   toolbar selects it first). */
int ux_ak_test_toolbar_click(int handle, int tag)
    {
    if (handle <= 0 || handle >= UX_MAXW || !g_win[handle])
        return 0;
    UXToolbarDelegate* d = g_tb_delegate[handle];
    NSToolbar* tb = [g_win[handle] toolbar];
    if (!d || !tb)
        return 0;
    for (NSToolbarItem* it in [tb items])
        if ([it tag] == tag && d.tagmap[[it itemIdentifier]])
            {
            if (d.selectable)
                [tb setSelectedItemIdentifier:[it itemIdentifier]];
            [d xgToolbarClicked:it];
            return 1;
            }
    return 0;
    }
/* For tests: the native toolbar's selected item's tag (-1 none), and whether it has the preference style
   (in *pref). */
int ux_ak_test_toolbar_selected(int handle, int* pref)
    {
    *pref = 0;
    if (handle <= 0 || handle >= UX_MAXW || !g_win[handle] || ![g_win[handle] toolbar])
        return -2;
    if (@available(macOS 11.0, *))
        *pref = [g_win[handle] toolbarStyle] == NSWindowToolbarStylePreference ? 1 : 0;
    UXToolbarDelegate* d = g_tb_delegate[handle];
    NSString* sel = [[g_win[handle] toolbar] selectedItemIdentifier];
    return sel && d.tagmap[sel] ? [d.tagmap[sel] intValue] : -1;
    }
/* A search item, while the toolbar is built: its prompt and its field's width. */
void ux_ak_toolbar_add_search(int handle, int node, int tag, const char* prompt, int width)
    {
    if (!UX_NODE_OK(handle, node)) return;
    (void)handle;
    (void)node;
    NSString* ident = [NSString stringWithFormat:@"xgtbs_%d", tag];
    g_tb_build_labels[ident] = ak_ns(prompt ? prompt : "");
    g_tb_build_tags[ident] = @(tag);
    g_tb_build_widths[ident] = @(width);
    [g_tb_build_order addObject:ident];
    }
/* The app sets a search field's text (not reported back as an edit). */
void ux_ak_toolbar_search_set(int handle, int node, int tag, const char* text)
    {
    if (!UX_NODE_OK(handle, node)) return;
    (void)node;
    NSSearchField* sf = g_tb_search_fields[[NSString stringWithFormat:@"%d/%d", handle, tag]];
    [sf setStringValue:ak_ns(text ? text : "")];
    }
/* A native text field made the toolkit's first responder from code: AppKit's first responder too, unless
 * its field editor already is (a click into it got there first, and moving it again would select all). */
void ux_ak_field_focus(int handle, int node)
    {
    if (handle <= 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN)
        return;
    NSTextField* tf = (NSTextField*)g_ctl[handle][node];
    if (![tf isKindOfClass:[NSTextField class]])
        return;
    NSWindow* w = [tf window] ?: g_win[handle];
    if (!w || ([tf currentEditor] && [w firstResponder] == [tf currentEditor]))
        return;
    [w makeFirstResponder:tf];
    }
/* The keyboard in a toolbar search field, as Command-F does: its window made key, the search item's
 * own interaction begun (macOS 11, which expands a collapsed field), else the field made first
 * responder; its text selected, so typing replaces it. */
int ux_ak_toolbar_search_focus(int handle, int node, int tag)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    (void)node;
    NSSearchField* sf = g_tb_search_fields[[NSString stringWithFormat:@"%d/%d", handle, tag]];
    if (!sf)
        return 0;
    NSWindow* w = [sf window] ?: g_win[handle];
    if (w && ![w isKeyWindow])
        [w makeKeyAndOrderFront:nil];
    if (@available(macOS 11.0, *))
        {
        for (NSToolbarItem* it in [[w toolbar] items])
            if ([it isKindOfClass:[NSSearchToolbarItem class]] && [(NSSearchToolbarItem*)it searchField] == sf)
                [(NSSearchToolbarItem*)it beginSearchInteraction];
        }
    if (!w || [w firstResponder] != [sf currentEditor] || ![sf currentEditor])
        [w makeFirstResponder:sf];
    [sf selectText:nil];
    return 1;
    }
int ux_ak_toolbar_search_has_focus(int handle, int node, int tag)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    (void)node;
    NSSearchField* sf = g_tb_search_fields[[NSString stringWithFormat:@"%d/%d", handle, tag]];
    NSText* ed = sf ? [sf currentEditor] : nil;
    return ed && [[sf window] firstResponder] == ed ? 1 : 0;
    }
void ux_ak_toolbar_add(int handle, int node, int tag, const char* label, int type)
    {
    if (!UX_NODE_OK(handle, node)) return;
    (void)handle;
    (void)node;
    NSString* ident;
    if (type == 2)
        ident = NSToolbarFlexibleSpaceItemIdentifier; // UXTB_FLEX
    else if (type == 1)
        ident = NSToolbarSpaceItemIdentifier; // UXTB_SPACE
    else if (type == 3)
        return; // UXTB_SEP: NSToolbar has no separator item
    // UXTB_ITEM
    else
        {
        ident = [NSString stringWithFormat:@"xgtb_%d", tag];
        g_tb_build_labels[ident] = ak_ns((label ? label : ""));
        g_tb_build_tags[ident] = @(tag);
        }
    [g_tb_build_order addObject:ident];
    }
/* While the toolbar is built: an item the user may place that is not on the bar now (the palette
   offers it), and the app's default set, one item at a time (type as UXTB_*: 1 space, 2 flex, 4 a
   search item, 0 an item; a separator has no NSToolbar item). */
void ux_ak_toolbar_allow(int tag, const char* label, int search, int width)
    {
    NSString* ident = [NSString stringWithFormat:search ? @"xgtbs_%d" : @"xgtb_%d", tag];
    g_tb_build_labels[ident] = ak_ns(label ? label : "");
    g_tb_build_tags[ident] = @(tag);
    if (search)
        g_tb_build_widths[ident] = @(width);
    [g_tb_build_allowed addObject:ident];
    }
void ux_ak_toolbar_default(int tag, int type)
    {
    if (type == 3)
        return;
    NSString* ident = type == 2 ? NSToolbarFlexibleSpaceItemIdentifier : type == 1 ? NSToolbarSpaceItemIdentifier
                    : [NSString stringWithFormat:type == 4 ? @"xgtbs_%d" : @"xgtb_%d", tag];
    [g_tb_build_defaults addObject:ident];
    }
/* Open the toolbar's customization palette (UXToolbar.runCustomization); 1 when it opened. */
int ux_ak_toolbar_run_customization(int handle)
    {
    if (handle <= 0 || handle >= UX_MAXW || !g_win[handle])
        return 0;
    NSToolbar* tb = [g_win[handle] toolbar];
    if (!tb || ![tb allowsUserCustomization])
        return 0;
    [tb runCustomizationPalette:nil];
    return 1;
    }
/* For tests: whether the palette is up; the palette's default set and the bar's items as reported
   (into buf); a change as the palette makes one (remove the item at index rm, then insert the item
   with tag ins at index at; -1 skips either); and close the palette. */
int ux_ak_test_toolbar_palette(int handle, int op, int rm, int ins, int at, char* buf, int cap)
    {
    if (handle <= 0 || handle >= UX_MAXW || !g_win[handle])
        return -1;
    NSToolbar* tb = [g_win[handle] toolbar];
    UXToolbarDelegate* d = g_tb_delegate[handle];
    if (!tb || !d)
        return -1;
    if (op == 0)
        return [tb customizationPaletteIsRunning] ? 1 : 0;
    if (op == 1 || op == 2)
        {
        NSArray* ids = op == 1 ? [d toolbarDefaultItemIdentifiers:tb] : [[tb items] valueForKey:@"itemIdentifier"];
        NSMutableArray* parts = [NSMutableArray array];
        for (NSString* ident in ids)
            {
            if ([ident isEqualToString:NSToolbarFlexibleSpaceItemIdentifier])
                [parts addObject:@"flex"];
            else if ([ident isEqualToString:NSToolbarSpaceItemIdentifier])
                [parts addObject:@"space"];
            else if (d.tagmap[ident])
                [parts addObject:[NSString stringWithFormat:@"%@%d", [ident hasPrefix:@"xgtbs_"] ? @"s" : @"t", [d.tagmap[ident] intValue]]];
            }
        snprintf(buf, (size_t)cap, "%s", [[parts componentsJoinedByString:@","] UTF8String]);
        return (int)[parts count];
        }
    if (op == 3)
        {
        if (rm >= 0 && rm < (int)[[tb items] count])
            [tb removeItemAtIndex:rm];
        if (ins != -1)
            [tb insertItemWithItemIdentifier:[NSString stringWithFormat:@"xgtb_%d", ins] atIndex:at];
        return (int)[[tb items] count];
        }
    if (op == 5)
        {
        /* let the queued change report reach the model */
        [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
        return 1;
        }
    if (op == 4)
        {
        NSWindow* sheet = [g_win[handle] attachedSheet];
        if (sheet)
            [g_win[handle] endSheet:sheet];
        return sheet ? 1 : 0;
        }
    return -1;
    }
// The icon of the item with this tag, while the toolbar is built: an SF Symbol by name, or the
// app's own picture (w x h pixels of 0xAARRGGBB, top row first).
/* The tooltip of the item with this tag being built (UXToolbar.nativeItemToolTip). */
void ux_ak_toolbar_tip(int tag, const char* tip)
    {
    if (tip && tip[0])
        g_tb_build_tips[[NSString stringWithFormat:@"xgtb_%d", tag]] = ak_ns(tip);
    }
/* Grey out (on 0) or enable the toolbar item with this tag in window handle's toolbar: remembered for
   the items made later (a rebuild, the palette), and applied now to the ones on the bar. */
void ux_ak_toolbar_set_enabled(int handle, int tag, int on)
    {
    if (handle <= 0 || handle >= UX_MAXW)
        return;
    if (!g_tb_disabled)
        g_tb_disabled = [NSMutableSet set];
    NSString* k = [NSString stringWithFormat:@"%d/%d", handle, tag];
    if (on)
        [g_tb_disabled removeObject:k];
    else
        [g_tb_disabled addObject:k];
    for (NSToolbarItem* it in [[g_win[handle] toolbar] items])
        {
        if ([it tag] == tag)
            ak_tb_apply_enabled(handle, it);
        }
    }
/* For tests: 1 if the native toolbar item with this tag is enabled, 0 if greyed out, -1 if no item. */
int ux_ak_test_toolbar_item_enabled(int handle, int tag)
    {
    if (handle <= 0 || handle >= UX_MAXW)
        return -1;
    for (NSToolbarItem* it in [[g_win[handle] toolbar] items])
        {
        if ([it tag] == tag)
            {
            BOOL on = [it isEnabled];
            if ([[it view] isKindOfClass:[NSControl class]])
                on = on && [(NSControl*)[it view] isEnabled];
            return on ? 1 : 0;
            }
        }
    return -1;
    }
/* For tests: the tooltip of the native toolbar item with this tag in window handle's toolbar ("" none, 0 no item). */
int ux_ak_test_toolbar_item_tip(int handle, int tag, char* buf, int cap)
    {
    if (handle <= 0 || handle >= UX_MAXW || cap <= 0)
        return 0;
    NSToolbar* tb = [g_win[handle] toolbar];
    for (NSToolbarItem* it in [tb items])
        {
        if ([it tag] == tag)
            {
            NSString* t = [it toolTip] ?: ([[it view] respondsToSelector:@selector(toolTip)] ? [[it view] toolTip] : nil);
            snprintf(buf, (size_t)cap, "%s", t ? [t UTF8String] : "");
            return 1;
            }
        }
    return 0;
    }
void ux_ak_toolbar_symbol(int tag, const char* sym)
    {
    if (!sym || !sym[0])
        return;
    NSImage* img = ak_symbol_image(sym);
    if (img)
        g_tb_build_icons[[NSString stringWithFormat:@"xgtb_%d", tag]] = img;
    }
void ux_ak_toolbar_pixels(int tag, const unsigned int* argb, int w, int h)
    {
    if (!argb || w <= 0 || h <= 0)
        return;
    NSBitmapImageRep* rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:w pixelsHigh:h
        bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace
        bytesPerRow:w * 4 bitsPerPixel:32];
    unsigned char* px = [rep bitmapData];
    for (int i = 0; i < w * h; i++)
        {
        unsigned int v = argb[i];
        px[i * 4] = (v >> 16) & 255;
        px[i * 4 + 1] = (v >> 8) & 255;
        px[i * 4 + 2] = v & 255;
        px[i * 4 + 3] = (v >> 24) & 255;
        }
    NSImage* img = [[NSImage alloc] initWithSize:NSMakeSize(w, h)];
    [img addRepresentation:rep];
    g_tb_build_icons[[NSString stringWithFormat:@"xgtb_%d", tag]] = img;
    }
void ux_ak_toolbar_install(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node)) return;
    if (handle < 0 || handle >= UX_MAXW)
        return;
    NSWindow* win = g_win[handle];
    if (!win)
        return;
    UXToolbarDelegate* d = [[UXToolbarDelegate alloc] init];
    d.handle = handle;
    d.node = node;
    d.order = g_tb_build_order;
    d.labels = g_tb_build_labels;
    d.tagmap = g_tb_build_tags;
    d.icons = g_tb_build_icons;
    d.tips = g_tb_build_tips;
    d.widths = g_tb_build_widths;
    d.selectable = g_tb_build_selectable ? YES : NO;
    d.allowed = g_tb_build_allowed;
    d.defaults = g_tb_build_defaults;
    /* a toolbar made again (the app rearranged it) gets an identifier of its own: toolbars that share
       one share their items, and the new one would take the old arrangement */
    static int g_tb_builds = 0;
    NSString* tbid = g_tb_builds++ == 0 ? [NSString stringWithFormat:@"ux_%d_%d", handle, node]
                                        : [NSString stringWithFormat:@"ux_%d_%d_%d", handle, node, g_tb_builds];
    NSToolbar* tb = [[NSToolbar alloc] initWithIdentifier:tbid];
    [tb setDelegate:d];
    /* a settings window's panes are not the user's to rearrange; a working toolbar is */
    [tb setAllowsUserCustomization:(g_tb_build_preference ? NO : YES)]; // right-click -> Customize Toolbar + icon/text modes
    [tb setDisplayMode:NSToolbarDisplayModeIconAndLabel];
    if (g_tb_build_preference)
        {
        if (@available(macOS 11.0, *))
            [win setToolbarStyle:NSWindowToolbarStylePreference];
        }
    [win setToolbar:tb];
    g_tb_delegate[handle] = d; // retain past this call
    }

// Test hook (bug 020 regression guard): programmatically expand row 0's item — exercises the SAME path a
// triangle click drives (outlineViewItemDidExpand: -> didexpand hook + redraw), without AppKit's
// mouse-tracking loop that synthetic postEvent can't satisfy.  Returns the new visible row count.
int ux_ak_dbg_expand_row0(int handle)
    {
    if (handle < 0 || handle >= UX_MAXW)
        return -1;
    for (int n = 0; n < UX_MAXN; n++)
        {
        id ctl = g_ctl[handle][n];
        if ([ctl isKindOfClass:[NSScrollView class]] && [[(NSScrollView*)ctl documentView] isKindOfClass:[NSOutlineView class]])
            {
            NSOutlineView* ov = (NSOutlineView*)[(NSScrollView*)ctl documentView];
            id item = [ov itemAtRow:0];
            [ov expandItem:item];
            return (int)[ov numberOfRows];
            }
        }
    return -1;
    }
void ux_ak_make_outline(int handle, int node, int x, int y, int w, int h, void* peer)
    {
    NSView* content = g_view[handle];
    if (!content || node < 0 || node >= UX_MAXN)
        return;
    NSScrollView* sv = [[NSScrollView alloc] initWithFrame:NSMakeRect(x, y, w, h)];
    [sv setHasVerticalScroller:YES];
    [sv setBorderType:NSBezelBorder];
    NSOutlineView* ov = [[UXNativeOutline alloc] initWithFrame:[[sv contentView] bounds]];
    [ov setAllowsMultipleSelection:((peer && g_tbl_multi && g_tbl_multi(peer)) ? YES : NO)];
    int ncols = (peer && g_tbl_cols) ? g_tbl_cols(peer) : 0;
    if (ncols <= 0)
        ncols = 1;
    NSTableColumn* first = nil;
    for (int c = 0; c < ncols; c++)
        {
        NSTableColumn* tc = [[NSTableColumn alloc] initWithIdentifier:[NSString stringWithFormat:@"%d", c]];
        const char* ti = (peer && g_tbl_title) ? g_tbl_title(peer, c) : "";
        [[tc headerCell] setStringValue:(ti ? ak_ns(ti) : @"")];
        int cw = (peer && g_tbl_width) ? g_tbl_width(peer, c) : 120;
        [tc setWidth:(cw > 0 ? cw : 120)];
        [ov addTableColumn:tc];
        if (c == 0)
            first = tc;
        }
    [ov setOutlineTableColumn:first]; // the column that carries the disclosure triangles + indent
    if (ak_untitled(peer, ncols))
        [ov setHeaderView:nil]; /* no titles: no header row */
    BOOL sourceList = (peer && g_ol_is_sl && g_ol_is_sl(peer)) ? YES : NO;
    UXOutlineSource* src = sourceList ? [[UXSourceListSource alloc] init] : [[UXOutlineSource alloc] init];
    src.peer = peer;
    src.handle = handle;
    if (sourceList)
        ak_outline_sidebar(sv, ov);
    [ov setDraggingSourceOperationMask:NSDragOperationCopy forLocal:YES];
    [ov setDraggingSourceOperationMask:NSDragOperationNone forLocal:NO];
    [ov registerForDraggedTypes:@[ AK_ROW_TYPE ]];
    [ov setDataSource:src];
    [ov setDelegate:src];
    [sv setDocumentView:ov];
    ak_table_follow_width(sv);
    [content addSubview:sv];
    g_ctl[handle][node] = sv;
    g_ol_src[handle][node] = src;
    /* filled under the reload guard: an outline made empty reports "nothing selected", which must not
       read back as the user's click and clear a selection the app has made (it is pushed in next) */
    g_tbl_reloading = 1;
    [ov reloadData];
    ak_outline_expand_model(ov, peer);
    g_tbl_reloading = 0;
    }
void ux_ak_outline_reload(int handle, int node)
    {
    if (node < 0 || node >= UX_MAXN)
        return;
    NSScrollView* sv = (NSScrollView*)g_ctl[handle][node];
    if (![sv isKindOfClass:[NSScrollView class]])
        return;
    NSOutlineView* ov = (NSOutlineView*)[sv documentView];
    UXOutlineSource* src = g_ol_src[handle][node];
    void* peer = src ? src.peer : NULL;
    /* allowsMultipleSelection set (or cleared) since the outline was made */
    if (peer && g_tbl_multi && [ov allowsMultipleSelection] != (g_tbl_multi(peer) ? YES : NO))
        [ov setAllowsMultipleSelection:(g_tbl_multi(peer) ? YES : NO)];
    /* the source-list look asked for after the outline was made: the sidebar delegate and style */
    if (src && peer && g_ol_is_sl && g_ol_is_sl(peer) && ![src isKindOfClass:[UXSourceListSource class]])
        {
        UXSourceListSource* sl = [[UXSourceListSource alloc] init];
        sl.peer = peer;
        sl.handle = src.handle;
        [ov setDataSource:sl];
        [ov setDelegate:sl];
        g_ol_src[handle][node] = sl;
        ak_outline_sidebar(sv, ov);
        }
    /* reloadData clears the selection, and the driver reloads on every display (an app that redraws
       every second while it syncs): keep the rows selected, under the guard, so the empty selection in
       between is neither seen nor read back into the model as the user's */
    NSIndexSet* keep = [[ov selectedRowIndexes] copy];
    g_tbl_reloading = 1;
    [ov reloadData];
    ak_outline_expand_model(ov, peer);
    NSMutableIndexSet* back = [NSMutableIndexSet indexSet];
    [keep enumerateIndexesUsingBlock:^(NSUInteger idx, BOOL* stop) {
      if ((NSInteger)idx < [ov numberOfRows])
          [back addIndex:idx];
    }];
    if ([back count])
        [ov selectRowIndexes:back byExtendingSelection:NO];
    g_tbl_reloading = 0;
    }

// ---- native NSScrollView (a generic scroller over a peer UXScrollView) ------------------------
// Its document view is a flipped NSView whose drawRect calls back to draw the peer's SUBTREE — the
// neutral side sets the draw offset to the document's absolute position first, so the subtree lands at
// this surface's 0,0.  NSScrollView owns the scroll offset + scroller + wheel; the neutral bar is off.
static void (*g_scroll_content)(void* sv, int docW, int docH) = 0;
void ux_ak_set_scroll_content(void* fn)
    {
    g_scroll_content = (void (*)(void*, int, int))fn;
    }

/* The scroll view a document view draws is kept with the document view itself: no table that fills up, and
 * nothing that outlives its window. */
static const char g_scrolldoc_sv = 0;

static void ak_scrolldoc_drawRect(__unsafe_unretained id self, SEL _cmd, NSRect dirty)
    {
    void* sv = [(NSValue*)objc_getAssociatedObject(self, &g_scrolldoc_sv) pointerValue];
    if (sv && g_scroll_content)
        {
        NSRect b = [(NSView*)self bounds];
        g_scroll_content(sv, (int)b.size.width, (int)b.size.height);
        }
    }
static Class ak_scrolldoc_class(void)
    {
    static Class c = nil;
    if (c)
        return c;
    c = objc_allocateClassPair([NSView class], "UXScrollDoc", 0);
    class_addMethod(c, sel_registerName("hitTest:"), (IMP)ak_clip_hitTest, "@@:{CGPoint=dd}");
    class_addMethod(c, sel_registerName("drawRect:"), (IMP)ak_scrolldoc_drawRect,
                    "v@:{CGRect={CGPoint=dd}{CGSize=dd}}");
    class_addMethod(c, sel_registerName("isFlipped"), (IMP)ak_isFlipped, "B@:");
    objc_registerClassPair(c);
    return c;
    }

void ux_ak_make_scroll(int handle, int node, int x, int y, int w, int h, int contentH, void* sv)
    {
    NSView* content = g_view[handle];
    if (!content || node < 0 || node >= UX_MAXN)
        return;
    NSScrollView* nsv = [[NSScrollView alloc] initWithFrame:NSMakeRect(x, y, w, h)];
    [nsv setHasVerticalScroller:YES];
    /* Hide the bar when the whole page fits, the way the browser's `overflow: auto` does -- a
     * panel whose content is shorter than it should not wear a scrollbar. */
    [nsv setAutohidesScrollers:YES];
    [nsv setBorderType:NSBezelBorder];
    NSSize cs = [nsv contentSize];
    int dh = contentH > (int)cs.height ? contentH : (int)cs.height;
    NSView* doc = [[ak_scrolldoc_class() alloc] initWithFrame:NSMakeRect(0, 0, cs.width, dh)];
    objc_setAssociatedObject(doc, &g_scrolldoc_sv, [NSValue valueWithPointer:sv], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [nsv setDocumentView:doc];
    [content addSubview:nsv];
    g_ctl[handle][node] = nsv;
    [doc setNeedsDisplay:YES];
    }
// Drive the NSScrollView from the toolkit: scroll the clip view, then tell the scroll view so the
// scroller knob follows.  The document view is FLIPPED, so px is measured from the top like every
// other coordinate the toolkit deals in — no flip arithmetic here.  Clamped to the document, because
// scrollToPoint: will happily leave the view showing blank space past the end.
void ux_ak_scroll_set(int handle, int node, int px)
    {
    if (node < 0 || node >= UX_MAXN)
        return;
    NSScrollView* nsv = (NSScrollView*)g_ctl[handle][node];
    if (![nsv isKindOfClass:[NSScrollView class]])
        return;
    NSClipView* clip = [nsv contentView];
    CGFloat maxY = [[nsv documentView] frame].size.height - [clip bounds].size.height;
    if (maxY < 0)
        maxY = 0;
    CGFloat y = px < 0 ? 0 : (px > maxY ? maxY : px);
    [clip scrollToPoint:NSMakePoint([clip bounds].origin.x, y)];
    [nsv reflectScrolledClipView:clip];
    }
int ux_ak_scroll_get(int handle, int node)
    {
    if (node < 0 || node >= UX_MAXN)
        return 0;
    NSScrollView* nsv = (NSScrollView*)g_ctl[handle][node];
    if (![nsv isKindOfClass:[NSScrollView class]])
        return 0;
    return (int)[[nsv contentView] bounds].origin.y;
    }

/* Re-parent a native control into the DOCUMENT view of the scroll view it sits inside, so it
 * scrolls and clips with the scroll instead of staying put over it.  The control was created as a
 * flat child of the content view with an absolute (content-view) frame; `ax,ay` is that absolute
 * origin, converted here into the document view's coordinates (the clip offset, the bezel and the
 * flip are all the shim's to get right).  setFrame 0 leaves the frame alone, for a control AppKit
 * tracks natively (an autoresize mask) -- re-setting it every pass would fight the live track.
 * A control already in the right document view is left where it is. */
/* A view's frame in scroll view sv's DOCUMENT, from its place ax,ay (content-view coordinates) in the
 * toolkit's tree.  That place never includes the native scroll; converting it through the document as
 * it is scrolled now would pin the view to the screen.  So the scroll is taken back out: the frame is
 * where the view sits in the document, scrolled or not, and the document carries it with the scroll. */
static NSRect ak_doc_frame(NSScrollView* sv, NSView* content, int ax, int ay, int aw, int ah)
    {
    NSView* doc = [sv documentView];
    NSPoint p = [content convertPoint:NSMakePoint(ax, ay) toView:doc];
    NSClipView* clip = [sv contentView];
    NSRect cb = [clip bounds];
    p.x -= cb.origin.x;
    if ([doc isFlipped])
        p.y -= cb.origin.y;
    else
        p.y += (NSHeight([doc frame]) - NSHeight(cb)) - cb.origin.y; /* scrolled to the top: no change */
    return NSMakeRect(p.x, p.y, aw, ah);
    }
static int g_akReparentN = 0; // how many controls this pass has moved (ux_ak_reparent_count)
void ux_ak_reparent_to_scroll(int handle, int node, int scrollNode, int ax, int ay, int aw, int ah, int setFrame)
    {
    if (!UX_NODE_OK(handle, node)) return;
    NSView* ctl = g_ctl[handle][node];
    NSScrollView* sv = (NSScrollView*)g_ctl[handle][scrollNode];
    NSView* content = g_view[handle];
    if (!ctl || !sv || !content || ![sv isKindOfClass:[NSScrollView class]])
        return;
    NSView* doc = [sv documentView];
    if (!doc)
        return;
    if ([ctl superview] != doc)
        {
        [ctl removeFromSuperview];
        [doc addSubview:ctl];
        g_akReparentN = g_akReparentN + 1;
        }
    if (setFrame)
        [ctl setFrame:ak_doc_frame(sv, content, ax, ay, aw, ah)];
    }
/* How many controls the re-parent pass has moved into a scroll document, cumulatively -- a gate
 * asserts it went up, which is the one thing a picture cannot show. */
int ux_ak_reparent_count(void)
    {
    return g_akReparentN;
    }

/* A rounded panel.  The scroll view becomes layer-backed so its layer can clip to the rounding
 * (content AND scroller), with an optional 1px edge that follows it; the scroller is inset by the
 * radius top and bottom so its track runs between the corners rather than into them.  A radius of
 * 0 with no edge restores the plain bezelled scroll view.  Applied on every realise, so a change of
 * radius or colour takes effect at the next display. */
void ux_ak_scroll_style(int handle, int node, int radius, int rgb)
    {
    if (node < 0 || node >= UX_MAXN)
        return;
    NSScrollView* nsv = (NSScrollView*)g_ctl[handle][node];
    if (![nsv isKindOfClass:[NSScrollView class]])
        return;
    if (radius <= 0 && rgb < 0)
        {
        if ([nsv wantsLayer])
            {
            nsv.layer.cornerRadius = 0;
            nsv.layer.borderWidth = 0;
            [nsv setScrollerInsets:NSEdgeInsetsMake(0, 0, 0, 0)];
            [nsv setBorderType:NSBezelBorder];
            }
        return;
        }
    [nsv setBorderType:NSNoBorder]; /* the bezel is square; the layer draws the edge instead */
    [nsv setWantsLayer:YES];
    nsv.layer.cornerRadius = radius;
    nsv.layer.masksToBounds = YES;
    if (rgb >= 0)
        {
        nsv.layer.borderWidth = 1;
        nsv.layer.borderColor = [[NSColor colorWithRed:((rgb >> 16) & 255) / 255.0
                                                 green:((rgb >> 8) & 255) / 255.0
                                                  blue:(rgb & 255) / 255.0
                                                 alpha:1.0] CGColor];
        }
    else
        {
        nsv.layer.borderWidth = 0;
        }
    [nsv setScrollerInsets:NSEdgeInsetsMake(radius, 0, radius, 0)];
    }
/* For a gate: the radius and edge width a native scroll view actually carries, or -1 for none. */
int ux_ak_scroll_corner(int handle, int node)
    {
    if (node < 0 || node >= UX_MAXN)
        return -1;
    NSScrollView* nsv = (NSScrollView*)g_ctl[handle][node];
    if (![nsv isKindOfClass:[NSScrollView class]] || ![nsv wantsLayer])
        return -1;
    return (int)nsv.layer.cornerRadius * 100 + (int)nsv.layer.borderWidth;
    }

void ux_ak_scroll_reload(int handle, int node, int contentH)
    {
    if (node < 0 || node >= UX_MAXN)
        return;
    NSScrollView* nsv = (NSScrollView*)g_ctl[handle][node];
    if (![nsv isKindOfClass:[NSScrollView class]])
        return;
    NSView* doc = [nsv documentView];
    NSRect f = [doc frame];
    NSSize cs = [nsv contentSize];
    f.size.width = cs.width;
    f.size.height = contentH > (int)cs.height ? contentH : (int)cs.height;
    [doc setFrame:f];
    [doc setNeedsDisplay:YES];
    }

// One modal drag-track step (a split-view divider, etc.): pull the next left-mouse dragged/up event.
// Returns window-local (g_view) coords + 1 while dragging, 0 once released.
int ux_ak_drag_next_within(int* x, int* y, int ms);
int ux_ak_drag_next(int* x, int* y)
    {
    return ux_ak_drag_next_within(x, y, 0);
    }
/* ms > 0: give up after that long with nothing (2: the press still held, x/y untouched). */
int ux_ak_drag_next_within(int* x, int* y, int ms)
    {
    /* any button: a drag that began with the secondary one (a connection drawn by right-drag)
     * is followed the same way, and its release ends it */
    NSDate* until = ms > 0 ? [NSDate dateWithTimeIntervalSinceNow:ms / 1000.0] : [NSDate distantFuture];
    /* No button held: take a drag or release already queued (a real click's, or a posted one's), but do
     * not wait for one that will never come -- a press the app made up (a test's or a tour's
     * dispatchMouse) ends here, as Win32's and GTK's do, instead of blocking the run loop. */
    int held = [NSEvent pressedMouseButtons] != 0 || g_akTestPress;
    if (!held)
        until = [NSDate distantPast];
    NSEvent* e = [NSApp nextEventMatchingMask:(NSEventMaskLeftMouseDragged | NSEventMaskLeftMouseUp |
                                               NSEventMaskRightMouseDragged | NSEventMaskRightMouseUp |
                                               NSEventMaskOtherMouseDragged | NSEventMaskOtherMouseUp)
                                    untilDate:until
                                       inMode:NSEventTrackingRunLoopMode
                                      dequeue:YES];
    if (!e && ms > 0 && held)
        return 2;
    if (e)
        g_evMods = ak_mods_of(e);
    if (!e || [e type] == NSEventTypeLeftMouseUp || [e type] == NSEventTypeRightMouseUp || [e type] == NSEventTypeOtherMouseUp)
        return 0;
    NSWindow* w = [e window];
    int h = 0;
    for (int i = 1; i < UX_MAXW; i++)
        {
        if (g_win[i] == w)
            {
            h = i;
            break;
            }
        }
    NSView* v = (h && g_view[h]) ? g_view[h] : [w contentView];
    NSPoint p = [v convertPoint:[e locationInWindow] fromView:nil];
    if (x)
        *x = (int)p.x;
    if (y)
        *y = (int)p.y;
    return 1;
    }

// Dump the last headless render as a PPM.  A test can assert single pixels through ux_ak_pixel, but
// a DRAWING defect — a seam between two abutting polygons, a silhouette that wobbles by a pixel — is
// not a pixel, it is a shape, and the only honest way to check it is to look at the whole thing.
static int akWriteRepPPM(NSBitmapImageRep* rep, const char* path)
    {
    if (!rep)
        return 0;
    int w = (int)[rep pixelsWide], h = (int)[rep pixelsHigh];
    FILE* f = fopen(path, "wb");
    if (!f)
        return 0;
    fprintf(f, "P6\n%d %d\n255\n", w, h);
    for (int y = 0; y < h; y++)
        for (int x = 0; x < w; x++)
            {
            NSColor* c = [[rep colorAtX:x y:y] colorUsingColorSpace:[NSColorSpace deviceRGBColorSpace]];
            // composite over white: an unpainted (transparent) ground must read
            // as paper, not black — the capture legs' shared convention
            CGFloat a = [c alphaComponent];
            unsigned char px[3] = {(unsigned char)(([c redComponent] * a + (1 - a)) * 255),
                                   (unsigned char)(([c greenComponent] * a + (1 - a)) * 255),
                                   (unsigned char)(([c blueComponent] * a + (1 - a)) * 255)};
            fwrite(px, 1, 3, f);
            }
    fclose(f);
    return 1;
    }
int ux_ak_dump_ppm(const char* path)
    {
    return akWriteRepPPM(g_lastRep, path);
    }

/* A view at one pixel a point: rendered at the screen's scale (2 on a Retina Mac, where a 1x
 * render loses AppKit's half-point hairlines) and scaled down smoothly, as the screen shows it. */
static NSBitmapImageRep* akPortraitRep(NSView* v, NSRect b)
    {
    NSBitmapImageRep* hi = [v bitmapImageRepForCachingDisplayInRect:b];
    if (!hi)
        return nil;
    ak_cache_display(v, b, hi);
    if ([hi pixelsWide] == (NSInteger)b.size.width)
        return hi;
    NSBitmapImageRep* rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
        pixelsWide:(NSInteger)b.size.width pixelsHigh:(NSInteger)b.size.height
        bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
        colorSpaceName:[hi colorSpaceName] bytesPerRow:0 bitsPerPixel:0];
    [rep setSize:b.size];
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext* gc = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    [NSGraphicsContext setCurrentContext:gc];
    [gc setImageInterpolation:NSImageInterpolationHigh];
    [hi drawInRect:NSMakeRect(0, 0, b.size.width, b.size.height) fromRect:NSZeroRect
         operation:NSCompositingOperationCopy fraction:1.0 respectFlipped:NO hints:nil];
    [NSGraphicsContext restoreGraphicsState];
    return rep;
    }

/* ---- portrait rigs (capture only) -----------------------------------------------------------
 * The alert portrait builds the SAME NSAlert ux_ak_alert builds, lays it out
 * without running it, and dumps the panel's content view.  The toolbar
 * portrait attaches a real NSToolbar to a window and dumps the THEME FRAME
 * (contentView.superview) — the view that owns titlebar + toolbar chrome —
 * so the portrait is the genuine article without a shown window. */
int ux_ak_alert_dump(int icon, const char* lines, const char* buttons, const char* path)
    {
    NSAlert* a = [[NSAlert alloc] init];
    [a setAlertStyle:(icon >= 3 ? NSAlertStyleCritical : NSAlertStyleInformational)];
    NSArray* ls = [ak_ns(lines) componentsSeparatedByString:@"|"];
    [a setMessageText:[ls count] > 0 ? ls[0] : @""];
    if ([ls count] > 1)
        {
        NSRange r = NSMakeRange(1, [ls count] - 1);
        [a setInformativeText:[[ls subarrayWithRange:r] componentsJoinedByString:@"\n"]];
        }
    NSArray* bs = [ak_ns(buttons) componentsSeparatedByString:@"|"];
    for (NSString* b in bs)
        [a addButtonWithTitle:b];
    [a layout];
    NSWindow* w = [a window];
    [w layoutIfNeeded];
    NSView* v = [w contentView];
    NSRect b = [v bounds];
    NSBitmapImageRep* rep = akPortraitRep(v, b);
    if (!rep)
        return 0;
    return akWriteRepPPM(rep, path);
    }

@interface UXCapToolbarDelegate : NSObject <NSToolbarDelegate>
@end
@implementation UXCapToolbarDelegate
- (NSArray<NSToolbarItemIdentifier>*)toolbarAllowedItemIdentifiers:(NSToolbar*)tb
    {
    return @[ @"new", @"open", NSToolbarFlexibleSpaceItemIdentifier, @"find" ];
    }
- (NSArray<NSToolbarItemIdentifier>*)toolbarDefaultItemIdentifiers:(NSToolbar*)tb
    {
    return @[ @"new", @"open", NSToolbarFlexibleSpaceItemIdentifier, @"find" ];
    }
- (NSToolbarItem*)toolbar:(NSToolbar*)tb itemForItemIdentifier:(NSToolbarItemIdentifier)ident
    willBeInsertedIntoToolbar:(BOOL)flag
    {
    NSToolbarItem* it = [[NSToolbarItem alloc] initWithItemIdentifier:ident];
    NSString *label = ident, *sym = @"doc";
    if ([ident isEqualToString:@"new"])
        {
        label = @"New";
        sym = @"doc.badge.plus";
        }
    if ([ident isEqualToString:@"open"])
        {
        label = @"Open";
        sym = @"folder";
        }
    if ([ident isEqualToString:@"find"])
        {
        label = @"Find";
        sym = @"magnifyingglass";
        }
    [it setLabel:label];
    [it setImage:[NSImage imageWithSystemSymbolName:sym accessibilityDescription:label]];
    return it;
    }
@end
static UXCapToolbarDelegate* g_capTbDelegate;
int ux_ak_toolbar_dump(int w, int h, const char* path)
    {
    NSWindow* win = [[NSWindow alloc]
        initWithContentRect:NSMakeRect(0, 0, w, h)
                  styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                             NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable)
                    backing:NSBackingStoreBuffered
                      defer:NO];
    [win setTitle:@"Rocks"];
    [win setReleasedWhenClosed:NO];
    NSToolbar* tb = [[NSToolbar alloc] initWithIdentifier:@"ux-cap"];
    g_capTbDelegate = [UXCapToolbarDelegate new];
    [tb setDelegate:g_capTbDelegate];
    [tb setDisplayMode:NSToolbarDisplayModeIconAndLabel];
    [win setToolbar:tb];
    [win layoutIfNeeded];
    NSView* frame = [[win contentView] superview]; // the theme frame: titlebar + toolbar + content
    NSRect b = [frame bounds];
    NSBitmapImageRep* rep = akPortraitRep(frame, b);
    if (!rep)
        return 0;
    return akWriteRepPPM(rep, path);
    }

// ---- pixel readback (headless test verification) --------------------------------------------
int ux_ak_pixel(int handle, int x, int y)
    {
    if (!g_lastRep)
        return -1;
    NSColor* c = [g_lastRep colorAtX:x y:y];
    int R = (int)([c redComponent] * 255 + 0.5);
    int G = (int)([c greenComponent] * 255 + 0.5);
    int B = (int)([c blueComponent] * 255 + 0.5);
    return (R << 16) | (G << 8) | B;
    }
// The alpha at a pixel, on its own.  ux_ak_pixel drops it (a cleared pixel and a black one both read
// as 0,0,0 through the components), so a test that has to tell "emptied" from "painted black" asks
// this instead.
int ux_ak_pixel_alpha(int handle, int x, int y)
    {
    if (!g_lastRep)
        return -1;
    NSColor* c = [g_lastRep colorAtX:x y:y];
    return (int)([c alphaComponent] * 255 + 0.5);
    }

/* For tests: the node whose native control a click at (x, y) in window `handle` reaches, by AppKit's
 * own hit test, or -1 (none: the content view, a shield, or nothing). */
int ux_ak_test_hit(int handle, int x, int y)
    {
    if (handle <= 0 || handle >= UX_MAXW || !g_view[handle])
        return -1;
    NSView* content = [g_win[handle] contentView];
    NSPoint p = [g_view[handle] convertPoint:NSMakePoint(x, y) toView:content];
    NSView* hit = [content hitTest:[content convertPoint:p toView:[content superview]]];
    for (NSView* v = hit; v; v = [v superview])
        for (int n = 0; n < UX_MAXN; n++)
            if (g_ctl[handle][n] == v)
                return n;
    return -1;
    }

/* Move and resize as ux_ak_window_set_frame does, animated (a settings window growing or shrinking to a
 * pane, as Mail's does): the frame AppKit gets is the one whose content is w x h with its top-left at
 * (x, y), and it slides there. */
int ux_ak_window_set_frame(int handle, int x, int y, int w, int h);
int ux_ak_window_set_frame_animated(int handle, int x, int y, int w, int h)
    {
    if (handle <= 0 || handle >= UX_MAXW || !g_win[handle] || w <= 0 || h <= 0)
        return 0;
    if (g_popContent[handle])
        return ux_ak_window_set_frame(handle, x, y, w, h); /* a popover: just its size */
    NSWindow* win = g_win[handle];
    NSRect content = [win contentRectForFrameRect:[win frame]];
    NSRect want = [win frameRectForContentRect:NSMakeRect(content.origin.x, content.origin.y, w, h)];
    want.origin.x = x;
    want.origin.y = ak_primary_top() - y - want.size.height;
    [win setFrame:want display:YES animate:YES];
    g_winReqX[handle] = x;
    g_winReqY[handle] = y;
    return 1;
    }
/* Where an open window is, in the neutral desktop coordinates open and set_frame take: (x, y) its
 * frame's top-left, y down from the primary screen's top; w x h its content.  0 for none. */
int ux_ak_window_get_frame(int handle, int* x, int* y, int* w, int* h)
    {
    if (handle <= 0 || handle >= UX_MAXW || !g_win[handle])
        return 0;
    NSWindow* win = g_win[handle];
    NSRect f = [win frame];
    NSRect c = [win contentRectForFrameRect:f];
    *x = (int)NSMinX(f);
    *y = (int)(ak_primary_top() - NSMaxY(f));
    *w = (int)NSWidth(c);
    *h = (int)NSHeight(c);
    return 1;
    }
/* The smallest the window's content may be dragged to. */
/* Move and resize: (x, y) the top-left in neutral (top-down) screen coords, w x h the content. */
int ux_ak_window_set_frame(int handle, int x, int y, int w, int h)
    {
    if (handle <= 0 || handle >= UX_MAXW || !g_win[handle] || w <= 0 || h <= 0)
        return 0;
    NSWindow* win = g_win[handle];
    if (g_popContent[handle])
        {
        /* a popover: its size (it stays pointing at its anchor; x, y are not its to take) */
        [g_popContent[handle] setFrameSize:NSMakeSize(w, h)];
        if (g_pop[handle])
            [g_pop[handle] setContentSize:NSMakeSize(w, h)];
        return 1;
        }
    [win setContentSize:NSMakeSize(w, h)];
    [win setFrameTopLeftPoint:NSMakePoint(x, ak_primary_top() - y)];
    g_winReqX[handle] = x;
    g_winReqY[handle] = y;
    return 1;
    }
void ux_ak_window_set_min_size(int handle, int w, int h)
    {
    if (handle <= 0 || handle >= UX_MAXW || !g_win[handle])
        return;
    [g_win[handle] setContentMinSize:NSMakeSize(w, h)];
    }

/* For tests: a table row dropped on window `handle` at (x, y), delivered as a real drop is. */
int ux_ak_test_drop_item(int handle, const char* text, int x, int y)
    {
    if (handle <= 0 || handle >= UX_MAXW || !g_view[handle] || !g_itemDrop)
        return 0;
    g_itemDrop(text, handle, x, y);
    return 1;
    }

/* For tests: what a drag of `row` out of the table at `node` carries, into buf (empty if the table
   does not drag its rows), and whether window `handle` takes that as a drop.  1 = both. */
int ux_ak_test_row_drag(int handle, int node, int row, char* buf, int n)
    {
    if (n > 0)
        buf[0] = 0;
    if (handle <= 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN)
        return 0;
    NSScrollView* sv = (NSScrollView*)g_ctl[handle][node];
    if (![sv isKindOfClass:[NSScrollView class]])
        return 0;
    NSTableView* tv = (NSTableView*)[sv documentView];
    id<NSPasteboardWriting> w = [[tv dataSource] tableView:tv pasteboardWriterForRow:row];
    if (!w)
        return 0;
    NSString* t = [(NSPasteboardItem*)w stringForType:AK_ROW_TYPE];
    if (t && n > 0)
        snprintf(buf, (size_t)n, "%s", [t UTF8String]);
    return (t && [[g_view[handle] registeredDraggedTypes] containsObject:AK_ROW_TYPE]) ? 1 : 0;
    }

/* ---- context menus ------------------------------------------------------------------------- */
/* A pop-up NSMenu, modal: popUpMenuPositioningItem returns once the menu closes, and the item's
   action has recorded which it was.  For tests, ux_ak_test_menu_pick makes the next pop-up answer
   that index at once (and keep its titles to read back) instead of showing anything. */
@interface UXPopTarget : NSObject
@property(assign, nonatomic) int picked;
- (void)pick:(id)sender;
@end
@implementation UXPopTarget
- (void)pick:(id)sender
    {
    self.picked = (int)[(NSMenuItem*)sender tag];
    }
@end
static int g_menuTestPick = -2; /* -2: show the menu; otherwise the answer */
static char g_menuTestTitles[512];
void ux_ak_test_menu_pick(int i)
    {
    g_menuTestPick = i;
    }
/* For tests: the table (or outline) at node, as the scroll view's document. */
static NSTableView* ak_test_table(int handle, int node)
    {
    if (handle <= 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN || ![g_ctl[handle][node] isKindOfClass:[NSScrollView class]])
        return nil;
    id tv = [(NSScrollView*)g_ctl[handle][node] documentView];
    return [tv isKindOfClass:[NSTableView class]] ? (NSTableView*)tv : nil;
    }
/* For tests: a secondary click on row `row` of the native table at node, as AppKit asks for its menu; 1 if
   the toolkit took it. */
int ux_ak_test_table_menu_click(int handle, int node, int row)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    NSTableView* tv = ak_test_table(handle, node);
    if (!tv || row < 0 || row >= [tv numberOfRows])
        return 0;
    [tv layoutSubtreeIfNeeded];
    NSRect r = [tv rectOfRow:row];
    NSPoint inWin = [tv convertPoint:NSMakePoint(NSMidX(r), NSMidY(r)) toView:nil];
    NSEvent* e = [NSEvent mouseEventWithType:NSEventTypeRightMouseDown location:inWin modifierFlags:0 timestamp:0
                                windowNumber:[[tv window] windowNumber] context:nil eventNumber:0 clickCount:1 pressure:1];
    [tv menuForEvent:e];
    return g_tblMenuTaken ? 1 : 0;
    }
/* For tests: a key at the native table at node (keyCode, the character, NSEvent modifier flags). */
void ux_ak_test_table_key(int handle, int node, int keyCode, int ch, int shift)
    {
    if (!UX_NODE_OK(handle, node)) return;
    NSTableView* tv = ak_test_table(handle, node);
    if (!tv)
        return;
    unichar u = (unichar)ch;
    NSString* s = [NSString stringWithCharacters:&u length:1];
    NSEvent* e = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:(shift ? NSEventModifierFlagShift : 0)
                                 timestamp:0 windowNumber:[[tv window] windowNumber] context:nil characters:s
                charactersIgnoringModifiers:s isARepeat:NO keyCode:(unsigned short)keyCode];
    [tv keyDown:e];
    }
/* For tests: the accessibility "show menu" action on the native table at node. */
int ux_ak_test_table_show_menu(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    NSTableView* tv = ak_test_table(handle, node);
    return tv && [tv accessibilityPerformShowMenu] ? 1 : 0;
    }
const char* ux_ak_test_menu_titles(void)
    {
    return g_menuTestTitles;
    }
int ux_ak_menu_popup(int handle, const char** titles, const int* flags, int n, int x, int y)
    {
    if (handle <= 0 || handle >= UX_MAXW || !g_view[handle] || n <= 0)
        return -1;
    if (g_menuTestPick != -2)
        {
        int at = 0;
        g_menuTestTitles[0] = 0;
        for (int i = 0; i < n && at < (int)sizeof(g_menuTestTitles) - 2; i++)
            at += snprintf(g_menuTestTitles + at, sizeof(g_menuTestTitles) - (size_t)at, "%s%s%s",
                           i ? "|" : "", (flags[i] & 1) ? "-" : (flags[i] & 8) ? "<" : titles[i], (flags[i] & 4) ? ">" : "");
        int p = g_menuTestPick;
        g_menuTestPick = -2;
        return p;
        }
    NSMenu* top = [[NSMenu alloc] initWithTitle:@""];
    [top setAutoenablesItems:NO];
    NSMutableArray* open = [NSMutableArray arrayWithObject:top]; /* the menu being filled, innermost last */
    UXPopTarget* t = [[UXPopTarget alloc] init];
    t.picked = -1;
    for (int i = 0; i < n; i++)
        {
        NSMenu* m = [open lastObject];
        if (flags[i] & 8)
            {
            if ([open count] > 1)
                [open removeLastObject];
            continue;
            }
        if (flags[i] & 1)
            {
            [m addItem:[NSMenuItem separatorItem]];
            continue;
            }
        if (flags[i] & 4)
            {
            NSMenuItem* it = [[NSMenuItem alloc] initWithTitle:ak_ns(titles[i]) action:NULL keyEquivalent:@""];
            NSMenu* child = [[NSMenu alloc] initWithTitle:ak_ns(titles[i])];
            [child setAutoenablesItems:NO];
            [it setSubmenu:child];
            [it setEnabled:(flags[i] & 2) ? NO : YES];
            [m addItem:it];
            [open addObject:child];
            continue;
            }
        NSMenuItem* it = [[NSMenuItem alloc] initWithTitle:ak_ns(titles[i]) action:@selector(pick:) keyEquivalent:@""];
        [it setTarget:t];
        [it setTag:i];
        [it setEnabled:(flags[i] & 2) ? NO : YES];
        [m addItem:it];
        }
    [top popUpMenuPositioningItem:nil atLocation:NSMakePoint(x, y) inView:g_view[handle]];
    return t.picked;
    }

/* For tests: a row dragged over window `handle` at (x, y), or gone with (-1, -1). */
int ux_ak_test_hover_item(int handle, const char* text, int x, int y)
    {
    if (handle <= 0 || handle >= UX_MAXW || !g_view[handle] || !g_itemHover)
        return 0;
    g_itemHover(text, handle, x, y);
    return 1;
    }

/* The item of the outline at `node` under window point (x, y) of window `handle`, or NULL. */
void* ux_ak_outline_item_at(int handle, int node, int x, int y)
    {
    if (handle <= 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN || !g_view[handle])
        return NULL;
    NSScrollView* sv = (NSScrollView*)g_ctl[handle][node];
    if (![sv isKindOfClass:[NSScrollView class]] || [sv isHidden])
        return NULL;
    NSOutlineView* ov = (NSOutlineView*)[sv documentView];
    if (![ov isKindOfClass:[NSOutlineView class]])
        return NULL;
    NSPoint p = [ov convertPoint:NSMakePoint(x, y) fromView:g_view[handle]];
    if (!NSPointInRect(p, [ov bounds]) || !NSPointInRect([sv convertPoint:NSMakePoint(x, y) fromView:g_view[handle]], [sv bounds]))
        return NULL;
    NSInteger row = [ov rowAtPoint:p];
    id it = row >= 0 ? [ov itemAtRow:row] : nil;
    return it ? [(NSValue*)it pointerValue] : NULL;
    }
/* For tests: what a drag of `item` out of the outline at `node` carries, into buf; 1 if it drags and
   the outline takes such a row as a drop. */
/* Tests: close, then open, the item at a row in the native outline, as the user's clicks on its
 * disclosure do. */
void ux_ak_test_outline_native_expand(int handle, int node, int row)
    {
    if (!UX_NODE_OK(handle, node)) return;
    NSScrollView* sv = (NSScrollView*)g_ctl[handle][node];
    if (![sv isKindOfClass:[NSScrollView class]] || ![[sv documentView] isKindOfClass:[NSOutlineView class]])
        return;
    NSOutlineView* ov = (NSOutlineView*)[sv documentView];
    id item = [ov itemAtRow:row];
    [ov collapseItem:item]; /* from closed, whatever the native tree had */
    [ov expandItem:item];
    }
int ux_ak_test_outline_drag(int handle, int node, void* item, char* buf, int n)
    {
    if (n > 0)
        buf[0] = 0;
    if (handle <= 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN)
        return 0;
    NSScrollView* sv = (NSScrollView*)g_ctl[handle][node];
    if (![sv isKindOfClass:[NSScrollView class]])
        return 0;
    NSOutlineView* ov = (NSOutlineView*)[sv documentView];
    id<NSPasteboardWriting> w = [(UXOutlineSource*)[ov dataSource] outlineView:ov pasteboardWriterForItem:[NSValue valueWithPointer:item]];
    if (!w)
        return 0;
    NSString* t = [(NSPasteboardItem*)w stringForType:AK_ROW_TYPE];
    if (t && n > 0)
        snprintf(buf, (size_t)n, "%s", [t UTF8String]);
    return (t && [[ov registeredDraggedTypes] containsObject:AK_ROW_TYPE]) ? 1 : 0;
    }

/* ---- a connection's line above everything in a window -------------------------------------- */
/* Native controls sit above whatever a window's content draws, so a line drawn there passes under
   them.  This one is drawn in a clear child window laid over the content, which takes no clicks. */
@interface UXLineView : NSView
@property(assign, nonatomic) NSPoint a;
@property(assign, nonatomic) NSPoint b;
@property(assign, nonatomic) NSRect hot;
@end
@implementation UXLineView
- (BOOL)isFlipped
    {
    return YES;
    }
- (void)drawRect:(NSRect)dirty
    {
    [[NSColor clearColor] set];
    NSRectFill(dirty);
    NSColor* c = [NSColor colorWithCalibratedRed:0.15 green:0.45 blue:0.95 alpha:1.0];
    [c set];
    if (self.hot.size.width > 0 && self.hot.size.height > 0)
        {
        NSBezierPath* f = [NSBezierPath bezierPathWithRect:NSInsetRect(self.hot, -1, -1)];
        [f setLineWidth:2];
        [f stroke];
        }
    /* the S-curve a connection is drawn with: it leaves one end and meets the other level, the
       control points pulled out sideways by half the distance across (and at least 30 points) */
    CGFloat dx = self.b.x - self.a.x;
    CGFloat k = fabs(dx) / 2 > 30 ? fabs(dx) / 2 : 30;
    CGFloat dir = dx < 0 ? -1 : 1;
    NSBezierPath* l = [NSBezierPath bezierPath];
    [l moveToPoint:self.a];
    [l curveToPoint:self.b controlPoint1:NSMakePoint(self.a.x + dir * k, self.a.y)
                         controlPoint2:NSMakePoint(self.b.x - dir * k, self.b.y)];
    [l setLineWidth:2];
    [l stroke];
    NSRect dot = NSMakeRect(self.b.x - 3, self.b.y - 3, 6, 6);
    [[NSBezierPath bezierPathWithOvalInRect:dot] fill];
    }
@end
static NSWindow* g_lineWin[UX_MAXW];
void ux_ak_window_line(int handle, int on, int x0, int y0, int x1, int y1, int hx, int hy, int hw, int hh)
    {
    if (handle <= 0 || handle >= UX_MAXW || !g_view[handle])
        return;
    NSView* content = g_view[handle];
    NSWindow* parent = [content window];
    if (!on)
        {
        if (g_lineWin[handle])
            {
            [parent removeChildWindow:g_lineWin[handle]];
            [g_lineWin[handle] orderOut:nil];
            }
        return;
        }
    NSRect sr = [parent convertRectToScreen:[content convertRect:[content bounds] toView:nil]];
    if (!g_lineWin[handle])
        {
        NSWindow* w = [[NSWindow alloc] initWithContentRect:sr styleMask:NSWindowStyleMaskBorderless
                                                     backing:NSBackingStoreBuffered defer:NO];
        [w setOpaque:NO];
        [w setBackgroundColor:[NSColor clearColor]];
        [w setIgnoresMouseEvents:YES];
        [w setHasShadow:NO];
        [w setReleasedWhenClosed:NO];
        [w setContentView:[[UXLineView alloc] initWithFrame:NSMakeRect(0, 0, sr.size.width, sr.size.height)]];
        g_lineWin[handle] = w;
        }
    NSWindow* w = g_lineWin[handle];
    if (!NSEqualRects([w frame], sr))
        [w setFrame:sr display:NO];
    if ([w parentWindow] != parent)
        [parent addChildWindow:w ordered:NSWindowAbove];
    UXLineView* lv = (UXLineView*)[w contentView];
    [lv setFrame:NSMakeRect(0, 0, sr.size.width, sr.size.height)];
    lv.a = NSMakePoint(x0, y0);
    lv.b = NSMakePoint(x1, y1);
    lv.hot = NSMakeRect(hx, hy, hw, hh);
    [lv setNeedsDisplay:YES];
    [w orderFront:nil];
    [lv displayIfNeeded];
    }
/* For tests: whether window `handle`'s line is up, and its far end. */
int ux_ak_test_line(int handle, int* x1, int* y1)
    {
    if (handle <= 0 || handle >= UX_MAXW || !g_lineWin[handle] || ![g_lineWin[handle] isVisible])
        return 0;
    UXLineView* lv = (UXLineView*)[g_lineWin[handle] contentView];
    *x1 = (int)lv.b.x;
    *y1 = (int)lv.b.y;
    return 1;
    }

/* For tests: the text a native button, check box, radio button or label shows, into buf. */
int ux_ak_test_control_text(int handle, int node, char* buf, int n)
    {
    if (n > 0)
        buf[0] = 0;
    if (handle <= 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN || !g_ctl[handle][node])
        return 0;
    NSView* v = g_ctl[handle][node];
    NSString* s = [v isKindOfClass:[NSButton class]] ? [(NSButton*)v title]
                : [v isKindOfClass:[NSTextField class]] ? [(NSTextField*)v stringValue] : nil;
    if (!s)
        return 0;
    snprintf(buf, (size_t)n, "%s", [s UTF8String]);
    return 1;
    }

// ---- native text view (UXTextView): an NSTextView in an NSScrollView ------------------------------
// The text crosses the seam as UTF-8 bytes plus style runs, five ints each: byte start, byte length,
// flags, colour, size.  Flags: 1 bold, 2 italic, 4 underline, 8 monospace, and the paragraph's
// alignment in bits 4-5 (UX_ALIGN_*: 0 left, 1 right, 2 centre, 3 justified).  Colour is 0 for the
// default ink or 0x01RRGGBB; size 0 is the default.  Offsets are UTF-8 bytes on this side too: the
// conversion to NSString's UTF-16 units happens here and nowhere else.  Edits the toolkit makes go
// through shouldChangeTextInRange/didChangeText, so the text view's own undo records them.
#define UX_TV_RUN 5
#define UX_TV_FONT 13.0
static NSTextView* g_tv[UX_MAXW][UX_MAXN];
// each view's look: background, ink, caret, selection (0x01RRGGBB or 0), default size, monospace
typedef struct { int bg, ink, caret, sel, size, mono; } ak_tv_look;
static ak_tv_look g_tv_look[UX_MAXW][UX_MAXN];
static ak_tv_look g_tv_look_none;
static ak_tv_look* ak_look(NSTextView* tv)
    {
    int tag = [[tv identifier] intValue], h = AK_TAG_H(tag), n = AK_TAG_N(tag);
    return (tv && h >= 0 && h < UX_MAXW && n >= 0 && n < UX_MAXN) ? &g_tv_look[h][n] : &g_tv_look_none;
    }
static NSColor* ak_rgb(int c)
    {
    return [NSColor colorWithSRGBRed:((c >> 16) & 255) / 255.0 green:((c >> 8) & 255) / 255.0 blue:(c & 255) / 255.0 alpha:1.0];
    }
// The selection in the look's colour whether or not the view has the focus: NSTextView applies its
// selected-text attributes only while it does, and draws an unfocused selection in the system's grey.
@interface UXTvLayout : NSLayoutManager
@property (nonatomic) int uxSel;
@end
@implementation UXTvLayout
- (void)fillBackgroundRectArray:(const NSRect*)rects count:(NSUInteger)n forCharacterRange:(NSRange)r color:(NSColor*)c
    {
    if (self.uxSel && ([c isEqual:[NSColor unemphasizedSelectedTextBackgroundColor]] ||
                       [c isEqual:[NSColor selectedTextBackgroundColor]] ||
                       [c isEqual:[NSColor unemphasizedSelectedContentBackgroundColor]] ||
                       [c isEqual:[NSColor selectedContentBackgroundColor]]))
        {
        c = ak_rgb(self.uxSel);
        [c setFill]; // the colour argument is already the fill when this is called; it has to be changed too
        }
    [super fillBackgroundRectArray:rects count:n forCharacterRange:r color:c];
    }
@end
typedef void (*ux_tv_fn)(int handle, int node);
static ux_tv_fn g_tv_changed = 0;
static ux_tv_fn g_tv_selected = 0;
static int g_tv_quiet = 0; // a change the toolkit pushed is not reported back to it
static id g_tv_delegate = 0;
void ux_ak_textview_set_hooks(void* changed, void* selected)
    {
    g_tv_changed = (ux_tv_fn)changed;
    g_tv_selected = (ux_tv_fn)selected;
    }
static int ak_tv_tag(NSTextView* tv)
    {
    return [[tv identifier] intValue];
    }
/* A text view's placeholder: kept on the view, drawn by its drawRect: while its text is empty. */
static char g_ak_tv_placeholder_key;
static NSString* ak_tv_placeholder(id tv)
    {
    return tv ? objc_getAssociatedObject(tv, &g_ak_tv_placeholder_key) : nil;
    }
static void ak_tv_did_change(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id note)
    {
    NSTextView* changed = (NSTextView*)[(NSNotification*)note object];
    if ([ak_tv_placeholder(changed) length] > 0)
        [changed setNeedsDisplay:YES]; /* the placeholder comes or goes with the whole text, not one glyph */
    int tag = ak_tv_tag([(NSNotification*)note object]);
    if (!g_tv_quiet && g_tv_changed)
        g_tv_changed(AK_TAG_H(tag), AK_TAG_N(tag));
    }
static void ak_tv_did_select(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id note)
    {
    int tag = ak_tv_tag([(NSNotification*)note object]);
    if (!g_tv_quiet && g_tv_selected)
        g_tv_selected(AK_TAG_H(tag), AK_TAG_N(tag));
    }
/* The caret trying to leave the text: an arrow at the text's edge, Backspace at its start, Delete at its
 * end, with nothing selected.  The toolkit answers whether it took the move (a document moving to the
 * block beside it); if not, the text view does what it would. */
typedef int (*ux_tv_edge_fn)(int handle, int node, int edge);
static ux_tv_edge_fn g_tv_edge = 0;
/* The modifiers of the key a text view is interpreting now: Control-Tab and Shift-Control-Tab both come
 * to its delegate as selectNextKeyView:, and only the key says which way. */
static NSEventModifierFlags g_tv_key_mods = 0;
void ux_ak_textview_set_edge_hook(void* fn)
    {
    g_tv_edge = (ux_tv_edge_fn)fn;
    }
static NSUInteger ak_tv_line_of(NSTextView* tv, NSUInteger charIndex)
    {
    NSLayoutManager* lm = [tv layoutManager];
    NSUInteger n = [[tv textStorage] length];
    if (n == 0)
        return 0;
    NSUInteger ci = charIndex >= n ? n - 1 : charIndex;
    NSUInteger gi = [lm glyphIndexForCharacterAtIndex:ci];
    NSRect r = [lm lineFragmentRectForGlyphAtIndex:gi effectiveRange:NULL];
    /* past a final line break the caret is on a line of its own, below the last fragment */
    if (charIndex >= n && [[[tv textStorage] string] characterAtIndex:n - 1] == '\n')
        return (NSUInteger)(r.origin.y + r.size.height) + 1;
    return (NSUInteger)r.origin.y;
    }
static BOOL ak_tv_do_command(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id tvObj, SEL cmd)
    {
    NSTextView* tv = (NSTextView*)tvObj;
    if (!g_tv_edge)
        return NO;
    /* Tab and Shift-Tab, whatever is selected: the view types a tab, or the toolkit moves the keyboard on
     * (UXTextView.acceptsTab); Control-Tab (AppKit's selectNextKeyView: in a text view) out of it */
    if (cmd == @selector(insertTab:) || cmd == @selector(insertBacktab:) || cmd == @selector(selectNextKeyView:) ||
        cmd == @selector(selectPreviousKeyView:))
        {
        int edge = cmd == @selector(insertTab:) ? 20 : cmd == @selector(insertBacktab:) ? 21
                 : (cmd == @selector(selectPreviousKeyView:) || (g_tv_key_mods & NSEventModifierFlagShift)) ? 16 : 15;
        int tg = ak_tv_tag(tv);
        return g_tv_edge(AK_TAG_H(tg), AK_TAG_N(tg), edge) ? YES : NO;
        }
    NSUInteger at = [tv selectedRange].location, n = [[tv textStorage] length];
    NSUInteger end = at + [tv selectedRange].length;
    int edge = 0;
    /* Shift with an arrow, the selection's moving end at the text's edge: extend into the next block */
    if (cmd == @selector(moveLeftAndModifySelection:) && at == 0)
        edge = 13;
    else if (cmd == @selector(moveRightAndModifySelection:) && end >= n)
        edge = 14;
    else if (cmd == @selector(moveUpAndModifySelection:) && ak_tv_line_of(tv, at) == ak_tv_line_of(tv, 0))
        edge = 11;
    else if (cmd == @selector(moveDownAndModifySelection:) && ak_tv_line_of(tv, end) == ak_tv_line_of(tv, n))
        edge = 12;
    if (edge)
        {
        int tg = ak_tv_tag(tv);
        return g_tv_edge(AK_TAG_H(tg), AK_TAG_N(tg), edge) ? YES : NO;
        }
    if ([tv selectedRange].length != 0)
        return NO;
    if (cmd == @selector(moveLeft:) && at == 0)
        edge = 3;
    else if (cmd == @selector(moveRight:) && at >= n)
        edge = 4;
    else if (cmd == @selector(deleteBackward:) && at == 0)
        edge = 5;
    else if (cmd == @selector(deleteForward:) && at >= n)
        edge = 6;
    else if (cmd == @selector(moveUp:) && ak_tv_line_of(tv, at) == ak_tv_line_of(tv, 0))
        edge = 1;
    else if (cmd == @selector(moveDown:) && ak_tv_line_of(tv, at) == ak_tv_line_of(tv, n))
        edge = 2;
    if (!edge)
        return NO;
    int tag = ak_tv_tag(tv);
    return g_tv_edge(AK_TAG_H(tag), AK_TAG_N(tag), edge) ? YES : NO;
    }
/* A text view whose undo is the toolkit's (a document's shared history): its undo manager -- the one the
 * Edit menu and Command-Z reach through the first responder, and ask before enabling their items -- hands
 * undo, redo and the two questions to the toolkit.  What the text view records in it (its typing, grouped
 * and coalesced as it does in any undo manager) is kept to one level and never used: the toolkit records
 * the typing itself.  The view's undo stays allowed: a text view that does not allow undo reports no undo
 * manager, and the menu would never reach this one. */
@interface AKToolkitUndo : NSUndoManager
@property(assign, nonatomic) int handle;
@property(assign, nonatomic) int node;
@end
@implementation AKToolkitUndo
- (BOOL)canUndo
    {
    return g_tv_edge && g_tv_edge(self.handle, self.node, 9) ? YES : NO;
    }
- (BOOL)canRedo
    {
    return g_tv_edge && g_tv_edge(self.handle, self.node, 10) ? YES : NO;
    }
- (void)undo
    {
    if (g_tv_edge)
        g_tv_edge(self.handle, self.node, 7);
    }
- (void)redo
    {
    if (g_tv_edge)
        g_tv_edge(self.handle, self.node, 8);
    }
- (NSString*)undoMenuItemTitle
    {
    return @"Undo";
    }
- (NSString*)redoMenuItemTitle
    {
    return @"Redo";
    }
@end
static AKToolkitUndo* g_tv_undo[UX_MAXW][UX_MAXN];
static id ak_tv_undo_manager(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id tvObj)
    {
    int tag = ak_tv_tag((NSTextView*)tvObj);
    int h = AK_TAG_H(tag), n = AK_TAG_N(tag);
    if (h > 0 && h < UX_MAXW && n >= 0 && n < UX_MAXN && g_tv_undo[h][n])
        return g_tv_undo[h][n];
    return [[(NSTextView*)tvObj window] undoManager];
    }
static id ak_tv_delegate(void)
    {
    if (g_tv_delegate)
        return g_tv_delegate;
    Class c = objc_allocateClassPair([NSObject class], "UXTextViewDelegate", 0);
    class_addMethod(c, sel_registerName("textDidChange:"), (IMP)ak_tv_did_change, "v@:@");
    class_addMethod(c, sel_registerName("textViewDidChangeSelection:"), (IMP)ak_tv_did_select, "v@:@");
    class_addMethod(c, sel_registerName("textView:doCommandBySelector:"), (IMP)ak_tv_do_command, "B@:@:");
    class_addMethod(c, sel_registerName("undoManagerForTextView:"), (IMP)ak_tv_undo_manager, "@@:@");
    objc_registerClassPair(c);
    g_tv_delegate = [[c alloc] init];
    return g_tv_delegate;
    }
static NSTextView* ak_tv(int handle, int node)
    {
    if (handle < 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN)
        return nil;
    return g_tv[handle][node];
    }
// A UTF-8 byte offset into s as a UTF-16 index, backed off to the start of a character.
static NSUInteger ak_u16_of(NSString* s, int bytes)
    {
    const char* u = [s UTF8String];
    int n = (int)strlen(u);
    if (bytes <= 0)
        return 0;
    if (bytes >= n)
        return [s length];
    while (bytes > 0 && ((unsigned char)u[bytes] & 0xC0) == 0x80)
        bytes--;
    NSString* head = [[NSString alloc] initWithBytes:u length:(NSUInteger)bytes encoding:NSUTF8StringEncoding];
    return head ? [head length] : 0;
    }
// A UTF-16 index into s as a UTF-8 byte offset (an index inside a surrogate pair counts its start).
static int ak_u8_of(NSString* s, NSUInteger i)
    {
    if (i == 0)
        return 0;
    if (i >= [s length])
        return (int)[s lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
    NSRange cr = [s rangeOfComposedCharacterSequenceAtIndex:i];
    if (cr.location < i)
        i = cr.location;
    return (int)[[s substringToIndex:i] lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
    }
// More of a run's flags (UXTextView.xc): 64 strikethrough, the quote level in bits 8-10, 2048 a list
// item.  UXKit's own record (UXStyleFlags) keeps these with bold, italic, underline and monospace.
#define UX_TV_STRIKE 64
#define UX_TV_LIST 2048
// And the heading level in bits 12-13, the indent steps in bits 14-16 and the font index in bits 17-22
// (ux_ak_text_font_name gives each index its family); a run's size word is the point size in bits 0-7
// and the highlight (0xRRGGBB, 0 none, 1 black) above them.
#define UX_TV_NEW_BITS ((3 << 12) | (7 << 14) | (63 << 17))
#define UX_TV_OWN_FLAGS (15 | UX_TV_STRIKE | (7 << 8) | UX_TV_LIST | UX_TV_NEW_BITS)
#define UX_TV_QUOTE_INDENT 24 // points per quote level, and per indent step
#define UX_TV_LIST_HANG 18    // a list item's later lines, past its marker
static NSString* g_tv_font[64];
void ux_ak_text_font_name(int index, const char* name)
    {
    if (index > 0 && index < 64 && name)
        g_tv_font[index] = [NSString stringWithUTF8String:name];
    }
// The families installed, newline-separated into buf; the count.
int ux_ak_text_font_families(char* buf, int cap)
    {
    if (!buf || cap <= 0)
        return 0;
    NSArray* fams = [[[NSFontManager sharedFontManager] availableFontFamilies] sortedArrayUsingSelector:@selector(caseInsensitiveCompare:)];
    int at = 0, n = 0;
    for (NSString* f in fams)
        {
        if ([f hasPrefix:@"."])
            continue; // the system's private faces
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
static NSDictionary* ak_tv_attrs(int flags, int colour, int sizeWord, const ak_tv_look* lk)
    {
    int size = sizeWord & 255, hi = (sizeWord >> 8) & 0xFFFFFF;
    CGFloat pt = size > 0 ? (CGFloat)size : (lk->size > 0 ? (CGFloat)lk->size : UX_TV_FONT);
    NSFont* f = ((flags & 8) || lk->mono) ? [NSFont monospacedSystemFontOfSize:pt weight:NSFontWeightRegular] : [NSFont systemFontOfSize:pt];
    int fi = (flags >> 17) & 63;
    if (fi > 0 && g_tv_font[fi] && !((flags & 8) || lk->mono))
        {
        NSFont* ff = [[NSFontManager sharedFontManager] fontWithFamily:g_tv_font[fi] traits:0 weight:5 size:pt];
        if (ff)
            f = ff;
        }
    NSFontManager* fm = [NSFontManager sharedFontManager];
    if (flags & 1)
        f = [fm convertFont:f toHaveTrait:NSBoldFontMask];
    if (flags & 2)
        f = [fm convertFont:f toHaveTrait:NSItalicFontMask];
    NSMutableDictionary* d = [NSMutableDictionary dictionary];
    d[NSFontAttributeName] = f;
    // the style flags as UXKit set them: AppKit swaps the font of a character it has no glyph for (an
    // emoji's), and the swapped font has lost the bold or italic that reading it back would find
    d[@"UXStyleFlags"] = @(flags & UX_TV_OWN_FLAGS);
    if (flags & 4)
        d[NSUnderlineStyleAttributeName] = @(NSUnderlineStyleSingle);
    if (flags & UX_TV_STRIKE)
        d[NSStrikethroughStyleAttributeName] = @(NSUnderlineStyleSingle);
    d[NSForegroundColorAttributeName] = colour ? ak_rgb(colour) : (lk->ink ? ak_rgb(lk->ink) : [NSColor textColor]);
    if (hi)
        d[NSBackgroundColorAttributeName] = ak_rgb(hi == 1 ? 0 : hi);
    NSMutableParagraphStyle* ps = [[NSMutableParagraphStyle alloc] init];
    int al = (flags >> 4) & 3;
    [ps setAlignment:(al == 1 ? NSTextAlignmentRight : al == 2 ? NSTextAlignmentCenter
                                                     : al == 3 ? NSTextAlignmentJustified : NSTextAlignmentLeft)];
    // a quote level is an indent; a list item's later lines hang past its marker
    CGFloat in = (CGFloat)((((flags >> 8) & 7) + ((flags >> 14) & 7)) * UX_TV_QUOTE_INDENT);
    [ps setFirstLineHeadIndent:in];
    [ps setHeadIndent:in + ((flags & UX_TV_LIST) ? UX_TV_LIST_HANG : 0)];
    d[NSParagraphStyleAttributeName] = ps;
    return d;
    }
// UTF-8 text and its runs (offsets relative to the text) as an attributed string.  Bytes no run
// covers get the default style.
static NSAttributedString* ak_tv_build(const char* text, int nbytes, const int* runs, int nruns, const ak_tv_look* lk)
    {
    NSMutableAttributedString* out = [[NSMutableAttributedString alloc] init];
    int at = 0;
    for (int k = 0; k <= nruns; k++)
        {
        int s = k < nruns ? runs[k * UX_TV_RUN] : nbytes;
        int l = k < nruns ? runs[k * UX_TV_RUN + 1] : 0;
        if (s > at) // a gap: default style
            {
            NSString* g = [[NSString alloc] initWithBytes:text + at length:(NSUInteger)(s - at) encoding:NSUTF8StringEncoding];
            if (g)
                [out appendAttributedString:[[NSAttributedString alloc] initWithString:g attributes:ak_tv_attrs(0, 0, 0, lk)]];
            at = s;
            }
        if (k == nruns || l <= 0 || s < at || s + l > nbytes)
            continue;
        NSString* p = [[NSString alloc] initWithBytes:text + s length:(NSUInteger)l encoding:NSUTF8StringEncoding];
        if (p)
            [out appendAttributedString:[[NSAttributedString alloc] initWithString:p
                                                                       attributes:ak_tv_attrs(runs[k * UX_TV_RUN + 2],
                                                                                              runs[k * UX_TV_RUN + 3],
                                                                                              runs[k * UX_TV_RUN + 4], lk)]];
        at = s + l;
        }
    return out;
    }
// The editing shortcuts, taken by the text view while it has the focus.  AppKit offers a key
// equivalent to the key window's views before the menu bar, so these work whatever menus the app
// has (UXKit's menu items go to the toolkit, not the first responder).
static BOOL ak_tv_key_equivalent(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained NSEvent* e)
    {
    NSTextView* tv = (NSTextView*)self;
    if ([[tv window] firstResponder] != tv)
        return NO;
    NSEventModifierFlags f = [e modifierFlags] & NSEventModifierFlagDeviceIndependentFlagsMask;
    if (!(f & NSEventModifierFlagCommand) || (f & (NSEventModifierFlagControl | NSEventModifierFlagOption)))
        return NO;
    BOOL shift = (f & NSEventModifierFlagShift) != 0;
    NSString* k = [[e charactersIgnoringModifiers] lowercaseString];
    if ([k isEqualToString:@"z"])
        {
        NSUndoManager* um = [tv undoManager];
        if (shift ? [um canRedo] : [um canUndo])
            {
            shift ? [um redo] : [um undo];
            int tag = ak_tv_tag(tv); // an undo does not post textDidChange
            if (!g_tv_quiet && g_tv_changed)
                g_tv_changed(AK_TAG_H(tag), AK_TAG_N(tag));
            }
        return YES;
        }
    if (shift)
        return NO;
    if (g_tv_edge && ([k isEqualToString:@"b"] || [k isEqualToString:@"i"] || [k isEqualToString:@"u"]))
        {
        int tag = ak_tv_tag(tv); // Command-B, -I, -U: the toolkit toggles the style over the selection
        int edge = [k isEqualToString:@"b"] ? 17 : [k isEqualToString:@"i"] ? 18 : 19;
        return g_tv_edge(AK_TAG_H(tag), AK_TAG_N(tag), edge) ? YES : NO;
        }
    if ([k isEqualToString:@"x"])
        [tv cut:nil];
    else if ([k isEqualToString:@"c"])
        [tv copy:nil];
    else if ([k isEqualToString:@"v"])
        [tv paste:nil];
    else if ([k isEqualToString:@"a"])
        [tv selectAll:nil];
    else
        return NO;
    return YES;
    }
static void ak_tv_keydown(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained NSEvent* ev)
    {
    g_tv_key_mods = [ev modifierFlags];
    void (*super_keydown)(id, SEL, NSEvent*) = (void (*)(id, SEL, NSEvent*))class_getMethodImplementation([NSTextView class], @selector(keyDown:));
    super_keydown(self, _cmd, ev);
    g_tv_key_mods = 0;
    }
static void ak_tv_draw(__unsafe_unretained id self, SEL _cmd, NSRect dirty)
    {
    void (*super_draw)(id, SEL, NSRect) = (void (*)(id, SEL, NSRect))class_getMethodImplementation([NSTextView class], @selector(drawRect:));
    super_draw(self, _cmd, dirty);
    NSTextView* tv = (NSTextView*)self;
    NSString* ph = ak_tv_placeholder(tv);
    if ([ph length] == 0 || [[tv string] length] != 0)
        return;
    NSFont* f = [tv font] ?: [NSFont systemFontOfSize:0];
    NSDictionary* a = @{ NSFontAttributeName : f, NSForegroundColorAttributeName : [NSColor placeholderTextColor] };
    NSPoint o = [tv textContainerOrigin];
    CGFloat pad = [[tv textContainer] lineFragmentPadding];
    [ph drawAtPoint:NSMakePoint(o.x + pad, o.y) withAttributes:a];
    }
/* A click (press and release, no drag) in a text view the user cannot edit: the byte offset of the
 * character under the press, for the toolkit's links (UXTextView.nativeClicked).  NSTextView follows
 * the press inside mouseDown:, so after it a selection means a drag or a double click. */
typedef void (*ux_tv_click_fn)(int handle, int node, int byte);
static ux_tv_click_fn g_tv_clicked = 0;
void ux_ak_textview_set_click_hook(void* fn)
    {
    g_tv_clicked = (ux_tv_click_fn)fn;
    }
static void ak_tv_mousedown(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained NSEvent* ev)
    {
    NSTextView* tv = (NSTextView*)self;
    NSInteger ci = -1;
    if (g_tv_clicked && ![tv isEditable] && [ev clickCount] == 1 && [ev type] == NSEventTypeLeftMouseDown)
        {
        NSPoint p = [tv convertPoint:[ev locationInWindow] fromView:nil];
        NSPoint o = [tv textContainerOrigin];
        NSLayoutManager* lm = [tv layoutManager];
        NSTextContainer* tc = [tv textContainer];
        NSPoint q = NSMakePoint(p.x - o.x, p.y - o.y);
        NSUInteger gi = [lm glyphIndexForPoint:q inTextContainer:tc];
        NSRect gr = [lm boundingRectForGlyphRange:NSMakeRange(gi, 1) inTextContainer:tc];
        if (gi < [lm numberOfGlyphs] && NSPointInRect(q, gr))
            ci = (NSInteger)[lm characterIndexForGlyphAtIndex:gi];
        }
    void (*super_down)(id, SEL, NSEvent*) = (void (*)(id, SEL, NSEvent*))class_getMethodImplementation([NSTextView class], @selector(mouseDown:));
    super_down(self, _cmd, ev);
    if (ci >= 0 && g_tv_clicked && [tv selectedRange].length == 0)
        {
        int tag = ak_tv_tag(tv);
        g_tv_clicked(AK_TAG_H(tag), AK_TAG_N(tag), ak_u8_of([[tv textStorage] string], (NSUInteger)ci));
        }
    }
/* For tests: a press on the character at byte `byte` of a text view, let go there (drag 0) or after a
 * move 80 points to the right (drag 1), through the view's own mouseDown: and its tracking.  1 if sent. */
int ux_ak_test_textview_click(int handle, int node, int byte, int drag)
    {
    NSTextView* tv = ak_tv(handle, node);
    NSWindow* w = [tv window];
    if (!tv || !w)
        return 0;
    NSString* s = [[tv textStorage] string];
    NSUInteger ci = ak_u16_of(s, byte);
    NSLayoutManager* lm = [tv layoutManager];
    NSUInteger gi = [lm glyphIndexForCharacterAtIndex:ci];
    NSRect gr = [lm boundingRectForGlyphRange:NSMakeRange(gi, 1) inTextContainer:[tv textContainer]];
    NSPoint o = [tv textContainerOrigin];
    NSPoint p = [tv convertPoint:NSMakePoint(NSMidX(gr) + o.x, NSMidY(gr) + o.y) toView:nil];
    NSPoint q = drag ? NSMakePoint(p.x + 80, p.y) : p;
    NSInteger wn = [w windowNumber];
    NSTimeInterval t = [[NSProcessInfo processInfo] systemUptime];
    NSEvent* down = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDown location:p modifierFlags:0 timestamp:t
                                   windowNumber:wn context:nil eventNumber:0 clickCount:1 pressure:1];
    if (drag)
        [NSApp postEvent:[NSEvent mouseEventWithType:NSEventTypeLeftMouseDragged location:q modifierFlags:0 timestamp:t + 0.05
                                         windowNumber:wn context:nil eventNumber:0 clickCount:1 pressure:1] atStart:NO];
    [NSApp postEvent:[NSEvent mouseEventWithType:NSEventTypeLeftMouseUp location:q modifierFlags:0 timestamp:t + 0.1
                                    windowNumber:wn context:nil eventNumber:0 clickCount:1 pressure:0] atStart:NO];
    [tv mouseDown:down];
    return 1;
    }
static Class ak_tv_class(void)
    {
    static Class c = 0;
    if (c)
        return c;
    c = objc_allocateClassPair([NSTextView class], "UXNativeTextView", 0);
    class_addMethod(c, sel_registerName("performKeyEquivalent:"), (IMP)ak_tv_key_equivalent, "c@:@");
    class_addMethod(c, sel_registerName("keyDown:"), (IMP)ak_tv_keydown, "v@:@");
    class_addMethod(c, sel_registerName("drawRect:"), (IMP)ak_tv_draw, "v@:{CGRect={CGPoint=dd}{CGSize=dd}}");
    class_addMethod(c, sel_registerName("mouseDown:"), (IMP)ak_tv_mousedown, "v@:@");
    objc_registerClassPair(c);
    return c;
    }
void ux_ak_make_textview(int handle, int node, int x, int y, int w, int h)
    {
    NSView* content = g_view[handle];
    if (!content || node < 0 || node >= UX_MAXN)
        return;
    NSScrollView* sv = [[NSScrollView alloc] initWithFrame:NSMakeRect(x, y, w, h)];
    [sv setHasVerticalScroller:YES];
    [sv setBorderType:NSBezelBorder];
    NSSize cs = [sv contentSize];
    NSTextView* tv = [[ak_tv_class() alloc] initWithFrame:NSMakeRect(0, 0, cs.width, cs.height)];
    [tv setRichText:YES];
    [tv setAllowsUndo:YES];
    [tv setEditable:YES];
    [tv setSelectable:YES];
    [tv setImportsGraphics:NO];
    [tv setUsesFontPanel:NO];
    [tv setAutomaticQuoteSubstitutionEnabled:NO];
    [tv setAutomaticDashSubstitutionEnabled:NO];
    [tv setAutomaticTextReplacementEnabled:NO];
    [tv setVerticallyResizable:YES];
    [tv setHorizontallyResizable:NO];
    [tv setAutoresizingMask:NSViewWidthSizable];
    [[tv textContainer] setWidthTracksTextView:YES];
    [[tv textContainer] replaceLayoutManager:[UXTvLayout new]];
    g_tv_look[handle][node] = g_tv_look_none;
    [tv setTypingAttributes:ak_tv_attrs(0, 0, 0, &g_tv_look_none)];
    [tv setIdentifier:[NSString stringWithFormat:@"%d", AK_TAG(handle, node)]];
    [tv setDelegate:ak_tv_delegate()];
    [sv setDocumentView:tv];
    [content addSubview:sv];
    g_ctl[handle][node] = sv;
    g_tv[handle][node] = tv;
    }
// The whole content, replaced without an undo step (the app setting a document, not an edit).
void ux_ak_textview_set_all(int handle, int node, const char* text, int nbytes, const int* runs, int nruns)
    {
    if (!UX_NODE_OK(handle, node)) return;
    NSTextView* tv = ak_tv(handle, node);
    if (!tv)
        return;
    g_tv_quiet++;
    [[tv textStorage] setAttributedString:ak_tv_build(text ? text : "", nbytes, runs, nruns, ak_look(tv))];
    [[tv undoManager] removeAllActionsWithTarget:[tv textStorage]];
    g_tv_quiet--;
    }
// Bytes [start, start+len) replaced by text with its runs, as an edit (undoable).  attrsOnly: the
// text is the same and only its style changes.
void ux_ak_textview_replace(int handle, int node, int start, int len, const char* text, int nbytes,
                            const int* runs, int nruns, int attrsOnly)
    {
    NSTextView* tv = ak_tv(handle, node);
    if (!tv)
        return;
    NSString* s = [[tv textStorage] string];
    NSUInteger a = ak_u16_of(s, start), b = ak_u16_of(s, start + len);
    NSRange r = NSMakeRange(a, b - a);
    NSAttributedString* rep = ak_tv_build(text ? text : "", nbytes, runs, nruns, ak_look(tv));
    if (attrsOnly && [rep length] != r.length)
        return;
    g_tv_quiet++;
    BOOL wasEditable = [tv isEditable]; // read-only refuses the user's edits, not the app's own
    if (!wasEditable)
        [tv setEditable:YES];
    if ([tv shouldChangeTextInRange:r replacementString:(attrsOnly ? nil : [rep string])])
        {
        NSTextStorage* ts = [tv textStorage];
        [ts beginEditing];
        if (attrsOnly)
            {
            [rep enumerateAttributesInRange:NSMakeRange(0, [rep length]) options:0
                                 usingBlock:^(NSDictionary* at, NSRange rr, BOOL* stop) {
                                   [ts setAttributes:at range:NSMakeRange(r.location + rr.location, rr.length)];
                                 }];
            }
        else
            {
            [ts replaceCharactersInRange:r withAttributedString:rep];
            }
        [ts endEditing];
        [tv didChangeText];
        }
    if (!wasEditable)
        [tv setEditable:NO];
    g_tv_quiet--;
    }
// The content's size: its UTF-8 bytes and its style runs.
void ux_ak_textview_size(int handle, int node, int* nbytes, int* nruns)
    {
    if (!UX_NODE_OK(handle, node)) return;
    NSTextView* tv = ak_tv(handle, node);
    nbytes[0] = 0;
    nruns[0] = 0;
    if (!tv)
        return;
    NSTextStorage* ts = [tv textStorage];
    nbytes[0] = (int)[[ts string] lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
    __block int n = 0;
    [ts enumerateAttributesInRange:NSMakeRange(0, [ts length]) options:0
                        usingBlock:^(NSDictionary* at, NSRange rr, BOOL* stop) { n++; }];
    nruns[0] = n;
    }
// The content into buf (cap bytes, NUL-terminated) and up to maxRuns runs; returns the runs written.
int ux_ak_textview_read(int handle, int node, char* buf, int cap, int* runs, int maxRuns)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    NSTextView* tv = ak_tv(handle, node);
    if (!tv || cap <= 0)
        return 0;
    NSTextStorage* ts = [tv textStorage];
    NSString* s = [ts string];
    const char* u = [s UTF8String];
    int n = (int)strlen(u);
    if (n > cap - 1)
        n = cap - 1;
    memcpy(buf, u, (size_t)n);
    buf[n] = 0;
    __block int k = 0;
    NSFontManager* fm = [NSFontManager sharedFontManager];
    const ak_tv_look* lk = ak_look(tv);
    int defSize = lk->size > 0 ? lk->size : (int)UX_TV_FONT;
    NSColor* inkC = lk->ink ? [ak_rgb(lk->ink) colorUsingColorSpace:[NSColorSpace sRGBColorSpace]] : nil;
    [ts enumerateAttributesInRange:NSMakeRange(0, [ts length]) options:0
                        usingBlock:^(NSDictionary* at, NSRange rr, BOOL* stop) {
                          if (k >= maxRuns)
                              {
                              *stop = YES;
                              return;
                              }
                          int fl = 0, col = 0, sz = 0;
                          NSFont* f = at[NSFontAttributeName];
                          if (f)
                              {
                              NSFontTraitMask tr = [fm traitsOfFont:f];
                              if (tr & NSBoldFontMask)
                                  fl |= 1;
                              if (tr & NSItalicFontMask)
                                  fl |= 2;
                              if ([f isFixedPitch] && !lk->mono)
                                  fl |= 8;
                              if ((int)([f pointSize] + 0.5) != defSize)
                                  sz = (int)([f pointSize] + 0.5);
                              }
                          NSNumber* ul = at[NSUnderlineStyleAttributeName];
                          if (ul && [ul integerValue] != 0)
                              fl |= 4;
                          NSNumber* st = at[NSStrikethroughStyleAttributeName];
                          if (st && [st integerValue] != 0)
                              fl |= UX_TV_STRIKE;
                          NSNumber* own = at[@"UXStyleFlags"];
                          if (own) // UXKit's own record wins over what the (possibly swapped) font says
                              fl = (fl & ~UX_TV_OWN_FLAGS) | ([own intValue] & UX_TV_OWN_FLAGS);
                          NSParagraphStyle* ps = at[NSParagraphStyleAttributeName];
                          if (ps)
                              {
                              NSTextAlignment a = [ps alignment];
                              fl |= (a == NSTextAlignmentRight ? 1 : a == NSTextAlignmentCenter ? 2
                                                                 : a == NSTextAlignmentJustified ? 3 : 0) << 4;
                              }
                          NSColor* c = [at[NSForegroundColorAttributeName] colorUsingColorSpace:[NSColorSpace sRGBColorSpace]];
                          if (c && inkC && fabs([c redComponent] - [inkC redComponent]) < 0.002 &&
                              fabs([c greenComponent] - [inkC greenComponent]) < 0.002 && fabs([c blueComponent] - [inkC blueComponent]) < 0.002)
                              c = nil; // the view's ink: no colour of its own
                          if (c && ![at[NSForegroundColorAttributeName] isEqual:[NSColor textColor]])
                              col = 0x01000000 | ((int)([c redComponent] * 255 + 0.5) << 16) |
                                    ((int)([c greenComponent] * 255 + 0.5) << 8) | (int)([c blueComponent] * 255 + 0.5);
                          NSColor* hc = [at[NSBackgroundColorAttributeName] colorUsingColorSpace:[NSColorSpace sRGBColorSpace]];
                          if (hc)
                              {
                              int hv = ((int)([hc redComponent] * 255 + 0.5) << 16) | ((int)([hc greenComponent] * 255 + 0.5) << 8) |
                                       (int)([hc blueComponent] * 255 + 0.5);
                              sz |= (hv ? hv : 1) << 8;
                              }
                          int b0 = ak_u8_of(s, rr.location), b1 = ak_u8_of(s, rr.location + rr.length);
                          runs[k * UX_TV_RUN] = b0;
                          runs[k * UX_TV_RUN + 1] = b1 - b0;
                          runs[k * UX_TV_RUN + 2] = fl;
                          runs[k * UX_TV_RUN + 3] = col;
                          runs[k * UX_TV_RUN + 4] = sz;
                          k++;
                        }];
    return k;
    }
void ux_ak_textview_selection(int handle, int node, int* start, int* len)
    {
    if (!UX_NODE_OK(handle, node)) return;
    NSTextView* tv = ak_tv(handle, node);
    start[0] = 0;
    len[0] = 0;
    if (!tv)
        return;
    NSString* s = [[tv textStorage] string];
    NSRange r = [tv selectedRange];
    int b0 = ak_u8_of(s, r.location), b1 = ak_u8_of(s, r.location + r.length);
    start[0] = b0;
    len[0] = b1 - b0;
    }
// A find's matches (UXTextView.find), shown as temporary attributes on the layout manager: drawn
// behind the text but never part of its storage, its undo or what is read back.  n 0 clears them.
void ux_ak_textview_set_find_marks(int handle, int node, int* ranges, int n, int current)
    {
    if (!UX_NODE_OK(handle, node)) return;
    NSTextView* tv = ak_tv(handle, node);
    if (!tv)
        return;
    NSLayoutManager* lm = [tv layoutManager];
    NSString* s = [[tv textStorage] string];
    NSRange all = NSMakeRange(0, [s length]);
    [lm removeTemporaryAttribute:NSBackgroundColorAttributeName forCharacterRange:all];
    for (int i = 0; i < n; i++)
        {
        NSUInteger a = ak_u16_of(s, ranges[i * 2]), b = ak_u16_of(s, ranges[i * 2] + ranges[i * 2 + 1]);
        if (b > a && b <= [s length])
            {
            NSColor* c = i == current ? [NSColor colorWithSRGBRed:1.0 green:0.59 blue:0.0 alpha:1.0]
                                      : [NSColor colorWithSRGBRed:1.0 green:0.92 blue:0.35 alpha:1.0];
            [lm addTemporaryAttribute:NSBackgroundColorAttributeName value:c forCharacterRange:NSMakeRange(a, b - a)];
            }
        }
    }
// The temporary background colour at byte offset at (a test reads a find's marks back): 0xRRGGBB, -1 none.
int ux_ak_test_textview_mark_at(int handle, int node, int at)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    NSTextView* tv = ak_tv(handle, node);
    if (!tv)
        return -1;
    NSString* s = [[tv textStorage] string];
    NSUInteger a = ak_u16_of(s, at);
    if (a >= [s length])
        return -1;
    NSColor* c = [[tv layoutManager] temporaryAttribute:NSBackgroundColorAttributeName atCharacterIndex:a effectiveRange:NULL];
    if (!c)
        return -1;
    NSColor* r = [c colorUsingColorSpace:[NSColorSpace sRGBColorSpace]];
    return ((int)lround([r redComponent] * 255) << 16) | ((int)lround([r greenComponent] * 255) << 8) | (int)lround([r blueComponent] * 255);
    }
void ux_ak_textview_set_selection(int handle, int node, int start, int len)
    {
    if (!UX_NODE_OK(handle, node)) return;
    NSTextView* tv = ak_tv(handle, node);
    if (!tv)
        return;
    NSString* s = [[tv textStorage] string];
    NSUInteger a = ak_u16_of(s, start), b = ak_u16_of(s, start + len);
    g_tv_quiet++;
    [tv setSelectedRange:NSMakeRange(a, b - a)];
    [tv scrollRangeToVisible:NSMakeRange(a, b - a)];
    g_tv_quiet--;
    }
// what: 0 undo, 1 redo, 2 can undo?, 3 can redo?
int ux_ak_textview_undo(int handle, int node, int what)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    NSTextView* tv = ak_tv(handle, node);
    NSUndoManager* um = tv ? [tv undoManager] : nil;
    if (!um)
        return 0;
    if (what == 2)
        return [um canUndo] ? 1 : 0;
    if (what == 3)
        return [um canRedo] ? 1 : 0;
    if (what == 0 && [um canUndo])
        [um undo];
    else if (what == 1 && [um canRedo])
        [um redo];
    return 1;
    }
// The style new typing gets (the run flags of the caret's position, as the toolkit decided them).
void ux_ak_textview_set_typing(int handle, int node, int flags, int colour, int size)
    {
    if (!UX_NODE_OK(handle, node)) return;
    NSTextView* tv = ak_tv(handle, node);
    if (tv)
        [tv setTypingAttributes:ak_tv_attrs(flags, colour, size, ak_look(tv))];
    }
void ux_ak_set_field_sensitive(int handle, int node, int on)
    {
    if (handle <= 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN || ![g_ctl[handle][node] isKindOfClass:[NSTextField class]])
        return;
    NSTextField* tf = (NSTextField*)g_ctl[handle][node];
    if (!g_sensFields)
        g_sensFields = [NSHashTable weakObjectsHashTable];
    BOOL was = [g_sensFields containsObject:tf];
    if ((on != 0) == was)
        return;
    if (on)
        [g_sensFields addObject:tf];
    else
        [g_sensFields removeObject:tf];
    [tf setAutomaticTextCompletionEnabled:!on];   /* the rest is its field editor's (above) */
    }
void ux_ak_textview_sensitive(int handle, int node, int on)
    {
    if (!UX_NODE_OK(handle, node)) return;
    NSTextView* tv = ak_tv(handle, node);
    if (tv)
        ak_text_quiet(tv, on != 0);
    }
/* For tests: the text services an editor has on, as bits -- 1 spelling, 2 correction, 4 completion,
 * 8 undo, 16 writing tools (macOS 15), 32 substitutions, 64 link/data detection -- 0 when all are off.
 * For a field, its editor as AppKit hands it out (the window's fieldEditor:forObject:). */
static int ak_text_services(NSTextView* tv)
    {
    if (!tv)
        return -1;
    int b = 0;
    if ([tv isContinuousSpellCheckingEnabled]) b |= 1;
    if ([tv isAutomaticSpellingCorrectionEnabled]) b |= 2;
    if ([tv isAutomaticTextCompletionEnabled]) b |= 4;
    if ([tv allowsUndo]) b |= 8;
    if (@available(macOS 15.0, *))
        if ([tv writingToolsBehavior] != NSWritingToolsBehaviorNone) b |= 16;
    if ([tv isAutomaticQuoteSubstitutionEnabled] || [tv isAutomaticDashSubstitutionEnabled] || [tv isAutomaticTextReplacementEnabled]) b |= 32;
    if ([tv isAutomaticLinkDetectionEnabled] || [tv isAutomaticDataDetectionEnabled]) b |= 64;
    return b;
    }
/* For tests: a native field's text as it shows. */
/* For tests: a native field made its window's first responder (its field editor takes the keys). */
/* For tests: which node has AppKit's focus -- a native field (its editor) or a drawn view's proxy; -1
 * for neither. */
int ux_ak_test_focus_node(int handle)
    {
    if (handle <= 0 || handle >= UX_MAXW || !g_win[handle])
        return -1;
    NSResponder* r = [g_win[handle] firstResponder];
    if ([r isKindOfClass:[AKFocusProxy class]])
        return ((AKFocusProxy*)r).node;
    for (int n = 0; n < UX_MAXN; n++)
        {
        NSView* c = g_ctl[handle][n];
        if ([c isKindOfClass:[NSTextField class]] && [(NSTextField*)c currentEditor] && r == [(NSTextField*)c currentEditor])
            return n;
        }
    return -1;
    }
/* For tests: Tab or Shift-Tab from whatever has the focus, as AppKit moves it. */
void ux_ak_test_key_tab(int handle, int shift)
    {
    if (handle <= 0 || handle >= UX_MAXW || !g_win[handle])
        return;
    NSResponder* r = [g_win[handle] firstResponder];
    if ([r isKindOfClass:[AKFocusProxy class]])
        {
        if (shift)
            [g_win[handle] selectPreviousKeyView:r];
        else
            [g_win[handle] selectNextKeyView:r];
        return;
        }
    [r doCommandBySelector:(shift ? @selector(insertBacktab:) : @selector(insertTab:))];
    }
/* For tests: Tab (or Shift-Tab) as the focused field's editor takes it, and which native field then
 * has the focus (its node, -1 for none). */
int ux_ak_test_tab(int handle, int shift)
    {
    if (handle <= 0 || handle >= UX_MAXW || !g_win[handle])
        return -1;
    NSResponder* r = [g_win[handle] firstResponder];
    [r doCommandBySelector:(shift ? @selector(insertBacktab:) : @selector(insertTab:))];
    for (int n = 0; n < UX_MAXN; n++)
        {
        NSView* c = g_ctl[handle][n];
        if ([c isKindOfClass:[NSTextField class]] && [(NSTextField*)c currentEditor] &&
            [g_win[handle] firstResponder] == [(NSTextField*)c currentEditor])
            return n;
        }
    return -1;
    }
int ux_ak_test_field_focus(int handle, int node)
    {
    if (handle <= 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN || ![g_ctl[handle][node] isKindOfClass:[NSTextField class]])
        return 0;
    NSWindow* w = [g_ctl[handle][node] window];
    BOOL ok = [w makeFirstResponder:g_ctl[handle][node]];
    return ok ? 1 : 0;
    }
/* For tests: the main menu's item for a key (Cmd, and Shift if asked) found and its action sent as AppKit
 * would, to the first responder of the key window, or of the window `handle` when none is key (an app
 * started over ssh is never made active).  1 if an item has the key and something took its action. */
static NSMenuItem* ak_item_for_key(NSMenu* m, NSString* key, NSEventModifierFlags mods)
    {
    for (NSMenuItem* it in [m itemArray])
        {
        if ([it submenu])
            {
            NSMenuItem* f = ak_item_for_key([it submenu], key, mods);
            if (f)
                return f;
            }
        else if ([[it keyEquivalent] isEqualToString:key] &&
                 ([it keyEquivalentModifierMask] & (NSEventModifierFlagCommand | NSEventModifierFlagShift)) == mods)
            return it;
        }
    return nil;
    }
int ux_ak_test_menu_send(int handle, int key, int shift)
    {
    /* a key press is an event of its own: the run loop turns between them, which closes the undo group
       the last one opened (an undo inside the same turn finds it still open and undoes nothing) */
    [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
    unichar k = (unichar)((key >= 'A' && key <= 'Z') ? key + 32 : key);
    NSMenuItem* it = ak_item_for_key([NSApp mainMenu], [NSString stringWithCharacters:&k length:1],
                                     NSEventModifierFlagCommand | (shift ? NSEventModifierFlagShift : 0));
    if (!it || ![it action])
        return 0;
    id to = [it target];
    if (!to)
        {
        /* the responder chain, as AppKit walks it: the first responder up to the window, then its
           delegate, then the application */
        NSWindow* w = [NSApp keyWindow] ? [NSApp keyWindow] : (handle > 0 && handle < UX_MAXW ? g_win[handle] : nil);
        for (NSResponder* r = [w firstResponder]; r && !to; r = [r nextResponder])
            if ([r respondsToSelector:[it action]])
                to = r;
        if (!to && [[w delegate] respondsToSelector:[it action]])
            to = [w delegate];
        if (!to && [NSApp respondsToSelector:[it action]])
            to = NSApp;
        if (!to)
            return 0;
        }
    return [NSApp sendAction:[it action] to:to from:it] ? 1 : 0;
    }
/* For tests: an action (copy:, cut:, paste:) sent to window `handle`'s first responder, as an Edit menu
 * item sends it; 1 if it was taken. */
int ux_ak_test_responder_action(int handle, const char* sel)
    {
    if (handle <= 0 || handle >= UX_MAXW || !g_win[handle] || !sel)
        return 0;
    NSResponder* r = [g_win[handle] firstResponder];
    SEL s = sel_registerName(sel);
    if (!r || ![r respondsToSelector:s])
        return 0;
    return [NSApp sendAction:s to:r from:nil] ? 1 : 0;
    }
/* For tests, another app's copy: HTML with its plain text; a picture of w x h ARGB pixels as a TIFF (as
 * Preview and most apps copy one). */
void ux_ak_test_pasteboard_html(const char* html, const char* text)
    {
    NSPasteboard* pb = [NSPasteboard generalPasteboard];
    [pb clearContents];
    [pb setString:ak_ns(html) forType:NSPasteboardTypeHTML];
    [pb setString:ak_ns(text) forType:NSPasteboardTypeString];
    }
void ux_ak_test_pasteboard_picture(int w, int h, const unsigned int* argb)
    {
    NSBitmapImageRep* r = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:w pixelsHigh:h bitsPerSample:8
                                                             samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace
                                                                 bytesPerRow:w * 4 bitsPerPixel:32];
    unsigned char* p = [r bitmapData];
    for (int i = 0; i < w * h; i++)
        {
        p[i * 4] = (argb[i] >> 16) & 255;
        p[i * 4 + 1] = (argb[i] >> 8) & 255;
        p[i * 4 + 2] = argb[i] & 255;
        p[i * 4 + 3] = (argb[i] >> 24) & 255;
        }
    NSPasteboard* pb = [NSPasteboard generalPasteboard];
    [pb clearContents];
    [pb setData:[r TIFFRepresentation] forType:NSPasteboardTypeTIFF];
    }
/* For tests: the length of what the general pasteboard holds as type (a UTI), -1 for none. */
int ux_ak_test_pasteboard_length(const char* uti)
    {
    NSData* d = [[NSPasteboard generalPasteboard] dataForType:ak_ns(uti)];
    return d ? (int)[d length] : -1;
    }
/* For tests: the general pasteboard's text set. */
void ux_ak_test_pasteboard_set(const char* s)
    {
    NSPasteboard* pb = [NSPasteboard generalPasteboard];
    [pb clearContents];
    [pb setString:ak_ns(s) forType:NSPasteboardTypeString];
    }
int ux_ak_test_field_text(int handle, int node, char* out, int cap)
    {
    if (cap > 0)
        out[0] = 0;
    if (handle <= 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN || ![g_ctl[handle][node] isKindOfClass:[NSTextField class]])
        return 0;
    snprintf(out, (size_t)cap, "%s", [[(NSTextField*)g_ctl[handle][node] stringValue] UTF8String]);
    return 1;
    }
int ux_ak_test_textview_services(int handle, int node)
    {
    return ak_text_services(ak_tv(handle, node));
    }
int ux_ak_test_field_services(int handle, int node)
    {
    if (handle <= 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN || ![g_ctl[handle][node] isKindOfClass:[NSTextField class]] || !g_win[handle])
        return -1;
    NSText* fe = [g_win[handle] fieldEditor:YES forObject:g_ctl[handle][node]];
    return [fe isKindOfClass:[NSTextView class]] ? ak_text_services((NSTextView*)fe) : -1;
    }
/* A text view embedded in a document: its scroll view has no border, no scrollers and no background,
 * and the text view draws none, so the block reads as part of the page and never scrolls itself. */
static unsigned char g_tv_embedded[UX_MAXW][UX_MAXN];
static void ak_tv_apply_embedded(NSTextView* tv, int on)
    {
    NSScrollView* sv = [tv enclosingScrollView];
    if (on)
        {
        [sv setBorderType:NSNoBorder];
        [sv setHasVerticalScroller:NO];
        [sv setHasHorizontalScroller:NO];
        [sv setDrawsBackground:NO];
        [sv setVerticalScrollElasticity:NSScrollElasticityNone];
        [tv setDrawsBackground:NO];
        /* a text block in a document leaves dropped files to the document (UXDocView's drop): it no
           longer takes a drag of files as its own attachments */
        NSMutableArray* types = [[tv registeredDraggedTypes] mutableCopy];
        [types removeObject:NSPasteboardTypeFileURL];
        [types removeObject:@"NSFilenamesPboardType"];
        [types removeObject:@"Apple URL pasteboard type"];
        [types removeObject:NSPasteboardTypeURL];
        [tv unregisterDraggedTypes];
        [tv registerForDraggedTypes:types];
        }
    else
        {
        [sv setBorderType:NSBezelBorder];
        [sv setHasVerticalScroller:YES];
        [sv setDrawsBackground:YES];
        [sv setVerticalScrollElasticity:NSScrollElasticityAutomatic];
        [tv setDrawsBackground:YES];
        [tv updateDragTypeRegistration]; /* its own drag types back */
        }
    }
void ux_ak_textview_set_embedded(int handle, int node, int on)
    {
    NSTextView* tv = ak_tv(handle, node);
    if (!tv || handle < 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN)
        return;
    g_tv_embedded[handle][node] = on ? 1 : 0;
    ak_tv_apply_embedded(tv, on);
    }
/* The view the toolkit frames for a text view (its scroll view, or the text view itself), and a point
 * in it given top-left down (the toolkit's way) as a point in the text view. */
static NSPoint ak_tv_point(NSTextView* tv, int x, int y)
    {
    NSView* outer = [tv enclosingScrollView] ? (NSView*)[tv enclosingScrollView] : (NSView*)tv;
    NSPoint p = [outer isFlipped] ? NSMakePoint(x, y) : NSMakePoint(x, [outer bounds].size.height - y);
    return [tv convertPoint:p fromView:outer];
    }
static NSPoint ak_tv_point_out(NSTextView* tv, NSPoint p)
    {
    NSView* outer = [tv enclosingScrollView] ? (NSView*)[tv enclosingScrollView] : (NSView*)tv;
    NSPoint q = [outer convertPoint:p fromView:tv];
    if (![outer isFlipped])
        q.y = [outer bounds].size.height - q.y;
    return q;
    }
/* The byte offset a caret would take at a point of the text view (UXTextView.indexAtPoint). */
int ux_ak_textview_index_at(int handle, int node, int x, int y)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    NSTextView* tv = ak_tv(handle, node);
    if (!tv)
        return -1;
    NSUInteger ci = [tv characterIndexForInsertionAtPoint:ak_tv_point(tv, x, y)];
    NSString* s = [[tv textStorage] string];
    if (ci > [s length])
        ci = [s length];
    return ak_u8_of(s, ci);
    }
/* Where a caret at byte offset index is drawn (UXTextView.caretRectAt): its top-left and height, in
 * the toolkit's coordinates of the view. */
int ux_ak_textview_caret_rect(int handle, int node, int index, int* x, int* y, int* h)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    NSTextView* tv = ak_tv(handle, node);
    if (!tv)
        return 0;
    NSLayoutManager* lm = [tv layoutManager];
    NSTextContainer* tc = [tv textContainer];
    NSString* s = [[tv textStorage] string];
    NSUInteger ci = ak_u16_of(s, index);
    NSPoint org = [tv textContainerOrigin];
    NSRect r;
    if ([s length] == 0)
        {
        r = [lm extraLineFragmentRect];
        if (NSIsEmptyRect(r))
            r = NSMakeRect(0, 0, 1, [[tv font] ascender] - [[tv font] descender] + [[tv font] leading]);
        r.size.width = 0;
        }
    else if (ci >= [s length])
        {
        NSRect extra = [lm extraLineFragmentRect];
        if (!NSIsEmptyRect(extra))
            r = NSMakeRect(extra.origin.x, extra.origin.y, 0, extra.size.height);
        else
            {
            NSRange g = [lm glyphRangeForCharacterRange:NSMakeRange([s length] - 1, 1) actualCharacterRange:NULL];
            NSRect b = [lm boundingRectForGlyphRange:g inTextContainer:tc];
            r = NSMakeRect(NSMaxX(b), b.origin.y, 0, b.size.height);
            }
        }
    else
        {
        NSRange g = [lm glyphRangeForCharacterRange:NSMakeRange(ci, 1) actualCharacterRange:NULL];
        NSRect b = [lm boundingRectForGlyphRange:g inTextContainer:tc];
        r = NSMakeRect(b.origin.x, b.origin.y, 0, b.size.height);
        }
    NSPoint top = ak_tv_point_out(tv, NSMakePoint(r.origin.x + org.x, r.origin.y + org.y));
    NSPoint bot = ak_tv_point_out(tv, NSMakePoint(r.origin.x + org.x, NSMaxY(r) + org.y));
    x[0] = (int)lround(top.x);
    y[0] = (int)lround(top.y < bot.y ? top.y : bot.y);
    h[0] = (int)lround(fabs(bot.y - top.y));
    return 1;
    }
/* Whether the text view would take a drag of files itself (a test reads this: a document's embedded
 * text blocks leave files to the document). */
int ux_ak_test_textview_takes_files(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    NSTextView* tv = ak_tv(handle, node);
    if (!tv)
        return -1;
    NSArray* t = [tv registeredDraggedTypes];
    return ([t containsObject:NSPasteboardTypeFileURL] || [t containsObject:@"NSFilenamesPboardType"]) ? 1 : 0;
    }
/* Spelling (bit 0: misspellings marked as the user types) and grammar (bit 1) in the text view.  The
   marks are the layout manager's temporary attributes, never in the text storage.  Automatic correction
   is a separate setting and is left as the user has it. */
void ux_ak_textview_set_spelling(int handle, int node, int flags)
    {
    if (!UX_NODE_OK(handle, node)) return;
    NSTextView* tv = ak_tv(handle, node);
    if (!tv)
        return;
    BOOL typing = (flags & 1) != 0;
    [tv setContinuousSpellCheckingEnabled:typing];
    [tv setGrammarCheckingEnabled:(typing && (flags & 2) != 0)];
    if (!typing)
        {
        NSLayoutManager* lm = [tv layoutManager];
        NSUInteger len = [[tv textStorage] length];
        if (lm && len > 0)
            [lm removeTemporaryAttribute:NSSpellingStateAttributeName forCharacterRange:NSMakeRange(0, len)];
        }
    }
int ux_ak_textview_spelling(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    NSTextView* tv = ak_tv(handle, node);
    if (!tv)
        return -1;
    return ([tv isContinuousSpellCheckingEnabled] ? 1 : 0) | ([tv isGrammarCheckingEnabled] ? 2 : 0);
    }
/* 1: mark every misspelling now (the count marked); 2: the spelling panel (1 once shown); 3: select the
   next misspelling after the selection (1 if one was found). */
int ux_ak_textview_spell_command(int handle, int node, int cmd)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    NSTextView* tv = ak_tv(handle, node);
    if (!tv)
        return -1;
    NSSpellChecker* sc = [NSSpellChecker sharedSpellChecker];
    NSString* s = [[tv textStorage] string];
    if (cmd == 1)
        {
        NSLayoutManager* lm = [tv layoutManager];
        NSInteger tag = [tv spellCheckerDocumentTag];
        NSUInteger at = 0, len = [s length];
        int n = 0;
        while (at < len)
            {
            NSRange r = [sc checkSpellingOfString:s startingAt:(NSInteger)at language:nil wrap:NO
                                  inSpellDocumentWithTag:tag wordCount:NULL];
            if (r.location == NSNotFound || r.length == 0)
                break;
            [lm addTemporaryAttribute:NSSpellingStateAttributeName value:@(NSSpellingStateSpellingFlag) forCharacterRange:r];
            n++;
            at = r.location + r.length;
            }
        return n;
        }
    if (cmd == 2)
        {
        [tv showGuessPanel:nil];
        return [[sc spellingPanel] isVisible] ? 1 : 0;
        }
    if (cmd == 3)
        {
        NSRange was = [tv selectedRange];
        [tv checkSpelling:nil];
        NSRange now = [tv selectedRange];
        return (now.location != was.location || now.length != was.length) && now.length > 0 ? 1 : 0;
        }
    return -1;
    }
/* For tests: how many ranges of the text carry the spelling marks (the layout manager's temporary
   attribute); -1 for no such view. */
int ux_ak_test_textview_spell_marks(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    NSTextView* tv = ak_tv(handle, node);
    if (!tv)
        return -1;
    NSLayoutManager* lm = [tv layoutManager];
    NSUInteger at = 0, len = [[tv textStorage] length];
    int n = 0;
    while (at < len)
        {
        NSRange eff;
        id v = [lm temporaryAttribute:NSSpellingStateAttributeName atCharacterIndex:at effectiveRange:&eff];
        if (v && [v integerValue] != 0)
            n++;
        at = eff.location + eff.length > at ? eff.location + eff.length : at + 1;
        }
    return n;
    }
/* For tests: whether the text view has a border or a scroller round it (1), or neither (0); -1 for none. */
int ux_ak_test_textview_framed(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    NSTextView* tv = ak_tv(handle, node);
    if (!tv)
        return -1;
    NSScrollView* sv = [tv enclosingScrollView];
    if (!sv)
        return 0;
    return ([sv borderType] != NSNoBorder || [sv hasVerticalScroller] || [sv hasHorizontalScroller]) ? 1 : 0;
    }
/* For tests: how far the text can scroll inside its own view, in points (0 when its frame holds it all). */
int ux_ak_test_textview_scroll_range(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    NSTextView* tv = ak_tv(handle, node);
    NSScrollView* sv = tv ? [tv enclosingScrollView] : nil;
    if (!tv || !sv)
        return -1;
    [[tv layoutManager] ensureLayoutForTextContainer:[tv textContainer]];
    CGFloat docH = NSHeight([tv frame]);
    CGFloat visH = [sv contentSize].height;
    return docH > visH ? (int)ceil(docH - visH) : 0;
    }
void ux_ak_textview_set_look(int handle, int node, int bg, int ink, int caret, int sel, int size, int mono)
    {
    if (!UX_NODE_OK(handle, node)) return;
    NSTextView* tv = ak_tv(handle, node);
    if (!tv)
        return;
    ak_tv_look* lk = &g_tv_look[handle][node];
    lk->bg = bg;
    lk->ink = ink;
    lk->caret = caret;
    lk->sel = sel;
    lk->size = size;
    lk->mono = mono;
    NSColor* back = bg ? ak_rgb(bg) : [NSColor textBackgroundColor];
    [tv setBackgroundColor:back];
    [tv setDrawsBackground:YES];
    // the scroll view the text sits in: on a background of the app's, no bezel and an overlay scroller,
    // so no light frame or scroller track shows round a dark view; the system's again otherwise
    NSScrollView* sv = [tv enclosingScrollView];
    [sv setBackgroundColor:back];
    [sv setDrawsBackground:YES];
    [sv setBorderType:(bg ? NSNoBorder : NSBezelBorder)];
    [sv setScrollerStyle:(bg ? NSScrollerStyleOverlay : [NSScroller preferredScrollerStyle])];
    [[sv verticalScroller] setKnobStyle:(bg ? NSScrollerKnobStyleLight : NSScrollerKnobStyleDefault)];
    if (handle >= 0 && handle < UX_MAXW && node >= 0 && node < UX_MAXN && g_tv_embedded[handle][node])
        {
        ak_tv_apply_embedded(tv, 1); // a look keeps an embedded view plain
        if (bg)
            [tv setDrawsBackground:YES], [tv setBackgroundColor:back];
        }
    [tv setInsertionPointColor:(caret ? ak_rgb(caret) : (ink ? ak_rgb(ink) : [NSColor textColor]))];
    [tv setSelectedTextAttributes:@{ NSBackgroundColorAttributeName : (sel ? ak_rgb(sel) : [NSColor selectedTextBackgroundColor]) }];
    UXTvLayout* lm = (UXTvLayout*)[tv layoutManager];
    if ([lm isKindOfClass:[UXTvLayout class]])
        lm.uxSel = sel;
    [tv setNeedsDisplay:YES];
    [tv setTypingAttributes:ak_tv_attrs(0, 0, 0, lk)];
    }
/* Editable or not (read-only: it still selects and copies), and the height of its laid-out text at its
 * width, the container's insets included. */
void ux_ak_textview_set_placeholder(int handle, int node, const char* text)
    {
    if (!UX_NODE_OK(handle, node)) return;
    NSTextView* tv = ak_tv(handle, node);
    if (!tv)
        return;
    NSString* s = (text && text[0]) ? ak_ns(text) : nil;
    objc_setAssociatedObject(tv, &g_ak_tv_placeholder_key, s, OBJC_ASSOCIATION_COPY_NONATOMIC);
    [tv setNeedsDisplay:YES];
    }
/* For tests: a text view's placeholder into out; 1 while it shows (the text empty), else 0. */
/* For tests: the title a native popup shows ("" for none; -1: no popup at the node). */
int ux_ak_test_popup_title(int handle, int node, char* out, int cap)
    {
    if (cap > 0)
        out[0] = 0;
    if (node < 0 || node >= UX_MAXN)
        return -1;
    NSView* v = g_ctl[handle][node];
    if (!v || ![v isKindOfClass:[NSPopUpButton class]])
        return -1;
    NSString* t = [(NSPopUpButton*)v titleOfSelectedItem];
    if (t)
        snprintf(out, cap, "%s", t.UTF8String);
    return 0;
    }
/* For tests: a native field's placeholder ("" for none; -1: no field at the node). */
int ux_ak_test_field_placeholder(int handle, int node, char* out, int cap)
    {
    if (cap > 0)
        out[0] = 0;
    if (node < 0 || node >= UX_MAXN)
        return -1;
    NSView* v = g_ctl[handle][node];
    if (!v || ![v isKindOfClass:[NSTextField class]])
        return -1;
    NSString* t = [(NSTextField*)v placeholderString];
    if (t)
        snprintf(out, cap, "%s", t.UTF8String);
    return 0;
    }
int ux_ak_test_textview_placeholder(int handle, int node, char* out, int cap)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    NSTextView* tv = ak_tv(handle, node);
    NSString* ph = ak_tv_placeholder(tv);
    if (cap > 0)
        snprintf(out, (size_t)cap, "%s", ph ? [ph UTF8String] : "");
    return ([ph length] > 0 && [[tv string] length] == 0) ? 1 : 0;
    }
void ux_ak_textview_set_editable(int handle, int node, int on)
    {
    if (!UX_NODE_OK(handle, node)) return;
    NSTextView* tv = ak_tv(handle, node);
    if (tv)
        {
        [tv setEditable:(on != 0)];
        [tv setSelectable:YES];
        }
    }
int ux_ak_textview_content_height(int handle, int node, int width)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    NSTextView* tv = ak_tv(handle, node);
    if (!tv || ![tv layoutManager] || ![tv textContainer])
        return 0;
    /* at the width asked for: the text view's own width is the scroll view's content width, the frame
     * less any scroller and border, which is the asked width less what the scroll view takes now */
    NSScrollView* sv = [tv enclosingScrollView];
    CGFloat w = width > 0 ? (CGFloat)width : [tv frame].size.width;
    if (sv)
        w -= [sv frame].size.width - [sv contentSize].width;
    if (w < 1)
        w = 1;
    if (fabs([tv frame].size.width - w) > 0.5)
        [tv setFrameSize:NSMakeSize(w, [tv frame].size.height)];
    [[tv layoutManager] ensureLayoutForTextContainer:[tv textContainer]];
    NSRect used = [[tv layoutManager] usedRectForTextContainer:[tv textContainer]];
    /* ...and the frame that shows it all: the scroll view's border takes its height off the content too
     * (a bezel's 2 px a side), which left a bordered view sized to the text 4 px short, with a scroller */
    CGFloat edge = sv ? [sv frame].size.height - [sv contentSize].height : 0;
    if (edge < 0)
        edge = 0;
    return (int)ceil(used.size.height + [tv textContainerInset].height * 2 + edge);
    }
/* For tests: a command as the text view's key bindings send it (moveUp:, deleteBackward:, ...): to its
 * delegate first, as a key press does, then to the view if the delegate did not take it. */
void ux_ak_test_textview_command(int handle, int node, const char* sel)
    {
    if (!UX_NODE_OK(handle, node)) return;
    NSTextView* tv = ak_tv(handle, node);
    if (!tv)
        return;
    SEL s = sel_registerName(sel);
    if (![(id)[tv delegate] textView:tv doCommandBySelector:s])
        [tv doCommandBySelector:s];
    }
/* The native view's own undo on, or off with the toolkit's in its place (see AKToolkitUndo). */
void ux_ak_textview_set_native_undo(int handle, int node, int on)
    {
    NSTextView* tv = ak_tv(handle, node);
    if (!tv || handle <= 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN)
        return;
    if (on)
        {
        g_tv_undo[handle][node] = nil;
        return;
        }
    if (!g_tv_undo[handle][node])
        {
        AKToolkitUndo* u = [[AKToolkitUndo alloc] init];
        u.handle = handle;
        u.node = node;
        [u setLevelsOfUndo:1]; /* what the text view records here is never used: keep at most one level */
        g_tv_undo[handle][node] = u;
        }
    [[[tv window] undoManager] removeAllActionsWithTarget:[tv textStorage]];
    [tv setAllowsUndo:YES]; /* so it reports its undo manager, now the toolkit's */
    }
/* For tests: the Edit menu's Undo (redo: Redo) as AppKit sends it, to the first responder's undo manager,
 * if that manager says it can.  1 if it could. */
int ux_ak_test_textview_menu_undo(int handle, int node, int redo)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    NSTextView* tv = ak_tv(handle, node);
    NSUndoManager* um = tv ? [tv undoManager] : nil;
    if (!um)
        return 0;
    if (redo ? ![um canRedo] : ![um canUndo])
        return 0;
    if (redo)
        [um redo];
    else
        [um undo];
    return 1;
    }
/* For tests: a key as the window delivers it to its first responder (a text view interprets it into its
 * commands, a focus proxy hands it on): keyCode, the character, and 1 Shift, 2 Control, 4 Command. */
void ux_ak_test_responder_key(int handle, int keyCode, int ch, int mods)
    {
    if (handle <= 0 || handle >= UX_MAXW || !g_win[handle])
        return;
    NSWindow* w = g_win[handle];
    unichar c = (unichar)ch;
    NSEventModifierFlags f = ((mods & 1) ? NSEventModifierFlagShift : 0) | ((mods & 2) ? NSEventModifierFlagControl : 0)
                             | ((mods & 4) ? NSEventModifierFlagCommand : 0);
    NSEvent* e = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:f
                                 timestamp:0 windowNumber:[w windowNumber] context:nil
                                characters:[NSString stringWithCharacters:&c length:1]
               charactersIgnoringModifiers:[NSString stringWithCharacters:&c length:1]
                                 isARepeat:NO keyCode:(unsigned short)keyCode];
    [[w firstResponder] keyDown:e];
    }
/* For tests: whether the native view takes the user's edits. */
int ux_ak_test_textview_editable(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    NSTextView* tv = ak_tv(handle, node);
    return tv ? ([tv isEditable] ? 1 : 0) + ([tv isSelectable] ? 2 : 0) : -1;
    }
void ux_ak_textview_focus(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node)) return;
    NSTextView* tv = ak_tv(handle, node);
    if (tv)
        [[tv window] makeFirstResponder:tv];
    }
/* Whether the native text view has the window's keyboard: 1 or 0 (-1 for no such view). */
int ux_ak_textview_has_focus(int handle, int node)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    NSTextView* tv = ak_tv(handle, node);
    if (!tv)
        return -1;
    return [[tv window] firstResponder] == tv ? 1 : 0;
    }
/* The rigs': text typed into a native text view as the user would type it (so the view reports the
 * change), and one turn of the run loop, which closes the undo group the edits so far are in. */
void ux_ak_test_textview_type(int handle, int node, const char* text)
    {
    if (!UX_NODE_OK(handle, node)) return;
    NSTextView* tv = ak_tv(handle, node);
    if (tv)
        [tv insertText:ak_ns(text) replacementRange:[tv selectedRange]];
    }
void ux_ak_test_runloop(void)
    {
    [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
    }
/* For tests: Command (and Shift) with `key` offered to the text view's window, as AppKit offers a
 * key equivalent to the window's views before the menu bar.  1 if a view took it. */
int ux_ak_test_textview_key(int handle, int node, int key, int shift)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    NSTextView* tv = ak_tv(handle, node);
    if (!tv)
        return 0;
    [[tv window] makeFirstResponder:tv];
    unichar c = (unichar)key;
    NSEventModifierFlags f = NSEventModifierFlagCommand | (shift ? NSEventModifierFlagShift : 0);
    NSEvent* e = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:f
                                 timestamp:0 windowNumber:[[tv window] windowNumber] context:nil
                                characters:[NSString stringWithCharacters:&c length:1]
               charactersIgnoringModifiers:[NSString stringWithCharacters:&c length:1]
                                 isARepeat:NO keyCode:0];
    return [[tv window] performKeyEquivalent:e] ? 1 : 0;
    }
/* For tests: at byte b of a text view's text, the paragraph's first-line and later-line indents, and
 * whether the character is struck through and underlined.  0 when there is no such view or byte. */
int ux_ak_test_textview_para(int handle, int node, int b, int* first, int* head, int* strike, int* under)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    NSTextView* tv = ak_tv(handle, node);
    if (!tv)
        return 0;
    NSString* s = [[tv textStorage] string];
    NSData* u8 = [s dataUsingEncoding:NSUTF8StringEncoding];
    if (b < 0 || b >= (int)[u8 length])
        return 0;
    const unsigned char* ub = (const unsigned char*)[u8 bytes];
    while (b > 0 && (ub[b] & 0xC0) == 0x80) // inside a character: from its start
        b--;
    NSString* pre = [[NSString alloc] initWithBytes:[u8 bytes] length:(NSUInteger)b encoding:NSUTF8StringEncoding];
    NSUInteger i = [pre length];
    NSDictionary* at = [[tv textStorage] attributesAtIndex:i effectiveRange:NULL];
    NSParagraphStyle* ps = at[NSParagraphStyleAttributeName];
    *first = ps ? (int)[ps firstLineHeadIndent] : 0;
    *head = ps ? (int)[ps headIndent] : 0;
    NSNumber* st = at[NSStrikethroughStyleAttributeName];
    *strike = st && [st integerValue] != 0;
    NSNumber* ul = at[NSUnderlineStyleAttributeName];
    *under = ul && [ul integerValue] != 0;
    return 1;
    }
/* For tests: how byte b shows -- v[0] the point size, v[1] 1 if bold, v[2] the highlight (0x01RRGGBB, 0
 * none), v[3] the first line's indent, v[4] the alignment (UX_ALIGN_*) -- and its font's family. */
int ux_ak_test_textview_look(int handle, int node, int b, int* v, char* fam, int cap)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    NSTextView* tv = ak_tv(handle, node);
    if (!tv || cap <= 0)
        return 0;
    NSString* s = [[tv textStorage] string];
    NSData* u8 = [s dataUsingEncoding:NSUTF8StringEncoding];
    if (b < 0 || b >= (int)[u8 length])
        return 0;
    const unsigned char* ub = (const unsigned char*)[u8 bytes];
    while (b > 0 && (ub[b] & 0xC0) == 0x80)
        b--;
    NSString* pre = [[NSString alloc] initWithBytes:[u8 bytes] length:(NSUInteger)b encoding:NSUTF8StringEncoding];
    NSDictionary* at = [[tv textStorage] attributesAtIndex:[pre length] effectiveRange:NULL];
    NSFont* f = at[NSFontAttributeName];
    v[0] = f ? (int)([f pointSize] + 0.5) : 0;
    v[1] = f && ([[NSFontManager sharedFontManager] traitsOfFont:f] & NSBoldFontMask) ? 1 : 0;
    NSColor* hc = [at[NSBackgroundColorAttributeName] colorUsingColorSpace:[NSColorSpace sRGBColorSpace]];
    v[2] = hc ? 0x1000000 | ((int)([hc redComponent] * 255 + 0.5) << 16) | ((int)([hc greenComponent] * 255 + 0.5) << 8) |
                    (int)([hc blueComponent] * 255 + 0.5)
              : 0;
    NSParagraphStyle* ps = at[NSParagraphStyleAttributeName];
    v[3] = ps ? (int)[ps firstLineHeadIndent] : 0;
    NSTextAlignment a = ps ? [ps alignment] : NSTextAlignmentLeft;
    v[4] = a == NSTextAlignmentRight ? 1 : a == NSTextAlignmentCenter ? 2 : a == NSTextAlignmentJustified ? 3 : 0;
    snprintf(fam, (size_t)cap, "%s", f ? [[f familyName] UTF8String] : "");
    return 1;
    }
/* For tests: the whole of window `handle` -- title bar, toolbar and content -- into a PPM. */
/* For tests: a native control's frame, in its window's content coordinates (top-left origin). */
int ux_ak_test_control_frame(int handle, int node, int* x, int* y, int* w, int* h)
    {
    if (handle <= 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN || !g_ctl[handle][node] || !g_view[handle])
        return 0;
    NSView* v = g_ctl[handle][node];
    NSRect r = [[v superview] convertRect:[v frame] toView:g_view[handle]];
    if (![g_view[handle] isFlipped])
        r.origin.y = NSHeight([g_view[handle] bounds]) - NSMaxY(r);
    *x = (int)NSMinX(r);
    *y = (int)NSMinY(r);
    *w = (int)NSWidth(r);
    *h = (int)NSHeight(r);
    return 1;
    }
int ux_ak_test_frame_dump(int handle, const char* path)
    {
    if (handle < 0 || handle >= UX_MAXW || !g_win[handle])
        return 0;
    [g_win[handle] layoutIfNeeded];
    NSView* frame = [[g_win[handle] contentView] superview];
    NSRect b = [frame bounds];
    NSBitmapImageRep* rep = [frame bitmapImageRepForCachingDisplayInRect:b];
    if (!rep)
        return 0;
    ak_cache_display(frame, b, rep);
    return akWriteRepPPM(rep, path);
    }
/* For tests: a window that is never shown, as handle `handle`, so the native toolbar path
 * (ux_ak_toolbar_begin/add/symbol/install) can be built on it and dumped with ux_ak_test_frame_dump. */
int ux_ak_test_hidden_window(int handle, int w, int h)
    {
    if (handle <= 0 || handle >= UX_MAXW)
        return 0;
    NSWindow* win = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, w, h)
                                                styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                                           NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable)
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
    [win setReleasedWhenClosed:NO];
    [win setTitle:@"Rocks"];
    g_win[handle] = win;
    g_view[handle] = [win contentView];
    return 1;
    }

/* ── posted work (UXViewDriver.setPostedHook) ────────────────────────────────
 * Another thread posted to RunLoop.main().  A wake puts one block on the main dispatch queue,
 * which [NSApp run], the headless nextEventMatchingMask and every modal loop serve; the block
 * runs fn on the main thread, between run-loop passes, so outside any drawRect.  One block at a
 * time: the flag is cleared before fn runs, and the poster queues its work before it wakes. */
static void (*g_posted_fn)(void) = NULL;
static int g_posted_queued = 0;
void ux_ak_set_posted_hook(void* fn)
    {
    g_posted_fn = (void (*)(void))fn;
    }
void ux_ak_wake_posted(void)
    {
    if (__atomic_exchange_n(&g_posted_queued, 1, __ATOMIC_SEQ_CST) != 0)
        return;
    dispatch_async(dispatch_get_main_queue(), ^{
        __atomic_store_n(&g_posted_queued, 0, __ATOMIC_SEQ_CST);
        if (g_posted_fn)
            g_posted_fn();
    });
    }

/* ── the appearance (UXApplication.isDarkAppearance) ─────────────────────────
 * NSApp's effectiveAppearance, which follows System Settings (or an appearance the app sets); KVO
 * tells the neutral layer each time it changes, on the main thread, where AppKit changes it. */
static void (*g_appearance_fn)(void) = NULL;
@interface AKAppearanceWatch : NSObject
@end
@implementation AKAppearanceWatch
- (void)observeValueForKeyPath:(NSString*)keyPath ofObject:(id)object change:(NSDictionary*)change context:(void*)context
    {
    if (g_appearance_fn)
        g_appearance_fn();
    }
@end
static AKAppearanceWatch* g_appearance_watch = nil; // ARC-strong, for the app's life
void ux_ak_appearance_watch(void* fn)
    {
    g_appearance_fn = (void (*)(void))fn;
    if (!g_appearance_watch)
        {
        g_appearance_watch = [[AKAppearanceWatch alloc] init];
        [NSApp addObserver:g_appearance_watch forKeyPath:@"effectiveAppearance" options:0 context:NULL];
        }
    }
/* Reduce Motion (UXAccessibility.prefersReducedMotion): NSWorkspace's display option, and its
 * change notification on the workspace's own centre, which tells the neutral layer. */
static void (*g_motion_fn)(void) = NULL;
static id g_motion_obs = nil; // ARC-strong, for the app's life
void ux_ak_motion_watch(void* fn)
    {
    g_motion_fn = (void (*)(void))fn;
    if (!g_motion_obs)
        g_motion_obs = [[[NSWorkspace sharedWorkspace] notificationCenter] addObserverForName:NSWorkspaceAccessibilityDisplayOptionsDidChangeNotification
                                                                                     object:nil
                                                                                      queue:nil /* on the posting thread: the main one */
                                                                                 usingBlock:^(NSNotification* n) {
                                                                                   if (g_motion_fn)
                                                                                       g_motion_fn();
                                                                                 }];
    }
int ux_ak_reduced_motion(void)
    {
    return [[NSWorkspace sharedWorkspace] accessibilityDisplayShouldReduceMotion] ? 1 : 0;
    }
/* For tests: the workspace's display-options notification, as System Settings posts it (nothing changed). */
void ux_ak_test_post_motion_change(void)
    {
    [[[NSWorkspace sharedWorkspace] notificationCenter] postNotificationName:NSWorkspaceAccessibilityDisplayOptionsDidChangeNotification object:nil];
    }
int ux_ak_appearance_is_dark(void)
    {
    NSAppearanceName n = [[NSApp effectiveAppearance] bestMatchFromAppearancesWithNames:@[ NSAppearanceNameAqua, NSAppearanceNameDarkAqua ]];
    return [n isEqualToString:NSAppearanceNameDarkAqua] ? 1 : 0;
    }
/* The app's own appearance (UXApplication.setAppearance: 0 the system's, 1 light, 2 dark), as
 * NSApp.appearance; the system's setting is left alone.  KVO then tells the neutral layer. */
void ux_ak_set_app_appearance(int mode)
    {
    NSApp.appearance = mode == 0 ? nil : [NSAppearance appearanceNamed:(mode == 2 ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua)];
    }
/* For tests: the same, without the neutral layer's choice. */
void ux_ak_test_set_appearance(int mode)
    {
    ux_ak_set_app_appearance(mode);
    }

/* ── the clipboard (UXPasteboard.general) ────────────────────────────────────
 * NSPasteboard's general pasteboard, its plain text: a copy reaches other apps, a paste reads theirs. */
static char* g_clip_text = NULL;
int ux_ak_clip_set(const char* s)
    {
    NSPasteboard* pb = [NSPasteboard generalPasteboard];
    [pb clearContents];
    return [pb setString:ak_ns(s ? s : "") forType:NSPasteboardTypeString] ? 1 : 0;
    }
const char* ux_ak_clip_text(void)
    {
    NSString* t = [[NSPasteboard generalPasteboard] stringForType:NSPasteboardTypeString];
    if (!t)
        return NULL;
    free(g_clip_text);
    g_clip_text = strdup([t UTF8String] ?: "");
    return g_clip_text;
    }
int ux_ak_clip_count(void)
    {
    return (int)[[NSPasteboard generalPasteboard] changeCount];
    }

/* The clipboard's other kinds (UXPasteboard.types, dataForType, setData): 1 plain text, 2 HTML (UTF-8),
 * 4 a picture (PNG; a TIFF, as many apps copy one, is converted).  A read is kept until the clipboard
 * changes, so asking again with room for it all costs nothing. */
static NSData* g_clip_read = nil;
static int g_clip_read_kind = 0;
static NSInteger g_clip_read_count = -1;
static NSData* ak_clip_png(NSPasteboard* pb)
    {
    NSData* d = [pb dataForType:NSPasteboardTypePNG];
    if (d)
        return d;
    NSData* t = [pb dataForType:NSPasteboardTypeTIFF];
    NSBitmapImageRep* r = t ? [NSBitmapImageRep imageRepWithData:t] : nil;
    return r ? [r representationUsingType:NSBitmapImageFileTypePNG properties:@{}] : nil;
    }
int ux_ak_clip_kinds(void)
    {
    NSArray* t = [[NSPasteboard generalPasteboard] types];
    int k = 0;
    if ([t containsObject:NSPasteboardTypeString])
        k |= 1;
    if ([t containsObject:NSPasteboardTypeHTML])
        k |= 2;
    if ([t containsObject:NSPasteboardTypePNG] || [t containsObject:NSPasteboardTypeTIFF])
        k |= 4;
    return k;
    }
int ux_ak_clip_read(int kind, unsigned char* out, int cap)
    {
    NSPasteboard* pb = [NSPasteboard generalPasteboard];
    NSInteger cc = [pb changeCount];
    if (g_clip_read_kind != kind || g_clip_read_count != cc)
        {
        NSData* d = nil;
        if (kind == 1)
            d = [[pb stringForType:NSPasteboardTypeString] dataUsingEncoding:NSUTF8StringEncoding];
        else if (kind == 2)
            d = [[pb stringForType:NSPasteboardTypeHTML] dataUsingEncoding:NSUTF8StringEncoding];
        else if (kind == 4)
            d = ak_clip_png(pb);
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
/* A write of several kinds at once: one pasteboard item offering each, so another app takes the richest. */
static NSMutableDictionary* g_clip_write = nil;
int ux_ak_clip_write_begin(void)
    {
    g_clip_write = [NSMutableDictionary new];
    return 1;
    }
void ux_ak_clip_write_add(int kind, const unsigned char* b, int n)
    {
    NSString* type = kind == 1 ? NSPasteboardTypeString : kind == 2 ? NSPasteboardTypeHTML : kind == 4 ? NSPasteboardTypePNG : nil;
    if (type && g_clip_write && n >= 0)
        g_clip_write[type] = [NSData dataWithBytes:b length:(NSUInteger)n];
    }
int ux_ak_clip_write_end(void)
    {
    if (!g_clip_write)
        return 0;
    NSPasteboardItem* it = [[NSPasteboardItem alloc] init];
    for (NSString* type in g_clip_write)
        [it setData:g_clip_write[type] forType:type];
    g_clip_write = nil;
    NSPasteboard* pb = [NSPasteboard generalPasteboard];
    [pb clearContents];
    return [pb writeObjects:@[ it ]] ? 1 : 0;
    }

/* A clipboard of the app's own (UXPasteboard.setGeneral with a private board): while it is on, every
 * NSTextView -- a native text view, a field's editor -- cuts, copies and pastes through a private
 * NSPasteboard, and the system's general pasteboard is left alone.  NSTextView's own methods are
 * replaced the first time it goes on, and do just what they did while it is off.  A subclass with a
 * copy: of its own (a secure field's editor, which copies nothing) keeps it. */
static NSPasteboard* g_privPb = nil;
static char* g_priv_text = NULL;
static IMP g_tv_copy, g_tv_cut, g_tv_paste, g_tv_paste_plain, g_tv_paste_rich, g_tv_validate_ui, g_tv_validate_menu;
static BOOL ak_priv_copy(NSTextView* tv)
    {
    NSRange r = [tv selectedRange];
    if (r.length == 0 || ![tv isSelectable])
        return NO;
    if ([tv isFieldEditor] && [(id)[tv delegate] isKindOfClass:[NSSecureTextField class]])
        return NO; /* a password is not copied */
    return [tv writeSelectionToPasteboard:g_privPb types:[tv writablePasteboardTypes]];
    }
static void ak_tv_copy(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id sender)
    {
    if (!g_privPb)
        {
        ((void (*)(id, SEL, id))g_tv_copy)(self, _cmd, sender);
        return;
        }
    ak_priv_copy((NSTextView*)self);
    }
static void ak_tv_cut(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id sender)
    {
    if (!g_privPb)
        {
        ((void (*)(id, SEL, id))g_tv_cut)(self, _cmd, sender);
        return;
        }
    NSTextView* tv = (NSTextView*)self;
    if ([tv isEditable] && ak_priv_copy(tv))
        [tv delete:sender]; /* the selection goes, as an undoable change the delegate is asked about */
    }
static void ak_priv_paste(NSTextView* tv, NSString* type)
    {
    if (![tv isEditable])
        return;
    if (type)
        [tv readSelectionFromPasteboard:g_privPb type:type];
    else
        [tv readSelectionFromPasteboard:g_privPb];
    }
static void ak_tv_paste(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id sender)
    {
    if (!g_privPb)
        ((void (*)(id, SEL, id))g_tv_paste)(self, _cmd, sender);
    else
        ak_priv_paste((NSTextView*)self, nil);
    }
static void ak_tv_paste_plain(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id sender)
    {
    if (!g_privPb)
        ((void (*)(id, SEL, id))g_tv_paste_plain)(self, _cmd, sender);
    else if ([g_privPb stringForType:NSPasteboardTypeString])
        ak_priv_paste((NSTextView*)self, NSPasteboardTypeString);
    }
static void ak_tv_paste_rich(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id sender)
    {
    if (!g_privPb)
        ((void (*)(id, SEL, id))g_tv_paste_rich)(self, _cmd, sender);
    else
        ak_priv_paste((NSTextView*)self, nil);
    }
/* Paste and its kin are there while the private pasteboard holds something the view reads; the rest
 * as AppKit says. */
static int ak_priv_paste_item(NSTextView* tv, SEL a)
    {
    if (!g_privPb || !(a == @selector(paste:) || a == @selector(pasteAsPlainText:) || a == @selector(pasteAsRichText:)))
        return -1;
    if (![tv isEditable])
        return 0;
    return [g_privPb availableTypeFromArray:[tv readablePasteboardTypes]] != nil ? 1 : 0;
    }
static BOOL ak_tv_validate_ui(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id item)
    {
    int v = ak_priv_paste_item((NSTextView*)self, [item action]);
    if (v >= 0)
        return v ? YES : NO;
    return ((BOOL (*)(id, SEL, id))g_tv_validate_ui)(self, _cmd, item);
    }
static BOOL ak_tv_validate_menu(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id item)
    {
    int v = ak_priv_paste_item((NSTextView*)self, [item action]);
    if (v >= 0)
        return v ? YES : NO;
    return ((BOOL (*)(id, SEL, id))g_tv_validate_menu)(self, _cmd, item);
    }
static void ak_tv_replace(SEL sel, IMP imp, IMP* old, const char* types)
    {
    Class c = [NSTextView class];
    *old = class_getMethodImplementation(c, sel); /* NSTextView's own, or what it inherits */
    class_replaceMethod(c, sel, imp, types);
    }
int ux_ak_clip_private(int on)
    {
    static int replaced = 0;
    if (on && !replaced)
        {
        replaced = 1;
        ak_tv_replace(@selector(copy:), (IMP)ak_tv_copy, &g_tv_copy, "v@:@");
        ak_tv_replace(@selector(cut:), (IMP)ak_tv_cut, &g_tv_cut, "v@:@");
        ak_tv_replace(@selector(paste:), (IMP)ak_tv_paste, &g_tv_paste, "v@:@");
        ak_tv_replace(@selector(pasteAsPlainText:), (IMP)ak_tv_paste_plain, &g_tv_paste_plain, "v@:@");
        ak_tv_replace(@selector(pasteAsRichText:), (IMP)ak_tv_paste_rich, &g_tv_paste_rich, "v@:@");
        ak_tv_replace(@selector(validateUserInterfaceItem:), (IMP)ak_tv_validate_ui, &g_tv_validate_ui, "c@:@");
        ak_tv_replace(@selector(validateMenuItem:), (IMP)ak_tv_validate_menu, &g_tv_validate_menu, "c@:@");
        }
    if (g_privPb)
        {
        [g_privPb releaseGlobally];
        g_privPb = nil;
        }
    if (on)
        g_privPb = [NSPasteboard pasteboardWithUniqueName]; /* starts empty */
    return 1;
    }
void ux_ak_clip_private_set(const char* s)
    {
    if (!g_privPb)
        return;
    [g_privPb clearContents];
    [g_privPb setString:ak_ns(s ? s : "") forType:NSPasteboardTypeString];
    }
const char* ux_ak_clip_private_text(void)
    {
    NSString* t = g_privPb ? [g_privPb stringForType:NSPasteboardTypeString] : nil;
    if (!t)
        return NULL;
    free(g_priv_text);
    g_priv_text = strdup([t UTF8String] ?: "");
    return g_priv_text;
    }
int ux_ak_clip_private_count(void)
    {
    return g_privPb ? (int)[g_privPb changeCount] : 0;
    }

/* ── busy (UXApplication.beginBusy) ──────────────────────────────────────────
 * An NSProcessInfo activity while the app works for the user: App Nap leaves it alone however its
 * windows are placed, and the system may still sleep when idle.  Begun on the first beginBusy and
 * ended on the last endBusy, so one is open at a time. */
static id g_busy_activity = nil; // ARC-strong
void ux_ak_set_busy(int on, const char* reason)
    {
    if (on && !g_busy_activity)
        {
        NSString* why = reason ? [NSString stringWithUTF8String:reason] : @"Working";
        g_busy_activity = [[NSProcessInfo processInfo]
            beginActivityWithOptions:NSActivityUserInitiatedAllowingIdleSystemSleep reason:why];
        }
    else if (!on && g_busy_activity)
        {
        [[NSProcessInfo processInfo] endActivity:g_busy_activity];
        g_busy_activity = nil;
        }
    }
int ux_ak_test_busy(void) // tests: 1 while an activity is open
    {
    return g_busy_activity != nil;
    }

/* Test seam: post one mouse event at window-local (tx, ty) -- 1 press, 2 release, 3 drag -- so a
 * headless gate can feed a drag to code that follows it with ux_ak_drag_next. */
void ux_ak_post_mouse(int handle, int kind, int tx, int ty)
    {
    NSWindow* win = g_win[handle];
    NSView* v = g_view[handle];
    if (!win || !v)
        return;
    NSEventType et = kind == 1 ? NSEventTypeLeftMouseDown : kind == 2 ? NSEventTypeLeftMouseUp : NSEventTypeLeftMouseDragged;
    NSEvent* e = [NSEvent mouseEventWithType:et
                                    location:[v convertPoint:NSMakePoint(tx, ty) toView:nil]
                               modifierFlags:0
                                   timestamp:0
                                windowNumber:[win windowNumber]
                                     context:nil
                                 eventNumber:0
                                  clickCount:1
                                    pressure:1.0];
    [NSApp postEvent:e atStart:NO];
    }

// ---- UXHTMLView: a sandboxed WKWebView (shared with the iOS shim) ---------------------------------
#define UX_WK_FN(name) ux_ak_##name
#define UX_WK_MAXW UX_MAXW
#define UX_WK_MAXN UX_MAXN
#define UX_WK_PARENT(h) g_view[h]
#define UX_WK_CTL(h, n) g_ctl[h][n]
#define UX_WK_MAC 1
#include "ux_wk_html.h"

/* ── printing (UXPrint) ─────────────────────────────────────────────────────────────────────────────
 * HTML is laid out in an offscreen sandboxed web view (the HTML view's: nothing loads but cid: and data:,
 * cid: parts asked of the job's provider through the resource hook as handle 0, node = the job), then
 * printed with the system's print operation: the standard panel, Save as PDF and all.  A drawn view is
 * printed as the picture the window shows of it.  With a PDF path nothing is shown: the job is saved
 * there and finishes before the call returns.  The done hook hears 1 printed, 0 cancelled, -1 failed. */
typedef void (*ux_print_done_fn)(int job, int result);
static ux_print_done_fn g_print_done = 0;
void ux_ak_print_set_hook(void* done)
    {
    g_print_done = (ux_print_done_fn)done;
    }
@interface UXPrintRunner : NSObject
@property int job;
@property int finished;
@property(strong) id keep;       /* the web view or image view being printed */
@property(strong) NSWindow* holder;
- (void)printOperationDidRun:(NSPrintOperation*)op success:(BOOL)ok contextInfo:(void*)ctx;
@end
static NSMutableArray* g_printRunners = nil;
@implementation UXPrintRunner
- (void)printOperationDidRun:(NSPrintOperation*)op success:(BOOL)ok contextInfo:(void*)ctx
    {
    (void)op;
    (void)ctx;
    self.finished = 1;
    if (g_print_done)
        g_print_done(self.job, ok ? 1 : 0);
    [self.holder orderOut:nil];
    [g_printRunners removeObject:self];
    }
@end
static NSPrintInfo* ak_print_info(const char* pdfPath)
    {
    NSPrintInfo* pi = [[NSPrintInfo sharedPrintInfo] copy];
    [pi setHorizontalPagination:NSPrintingPaginationModeFit];
    [pi setVerticalPagination:NSPrintingPaginationModeAutomatic];
    [pi setVerticallyCentered:NO];
    if (pdfPath)
        {
        [pi setJobDisposition:NSPrintSaveJob];
        [[pi dictionary] setObject:[NSURL fileURLWithPath:ak_ns(pdfPath)] forKey:NSPrintJobSavingURL];
        }
    return pi;
    }
/* Run op: with no PDF path, the panel as a sheet on the front window (or alone); with one, silently,
 * waiting for it.  The runner reports the outcome. */
static int ak_print_run(NSPrintOperation* op, UXPrintRunner* r, const char* title, const char* pdfPath)
    {
    [op setJobTitle:(title ? ak_ns(title) : @"")];
    [op setShowsPrintPanel:(pdfPath == NULL)];
    [op setShowsProgressPanel:(pdfPath == NULL)];
    if (!g_printRunners)
        g_printRunners = [NSMutableArray new];
    [g_printRunners addObject:r];
    NSWindow* parent = pdfPath ? nil : ([NSApp keyWindow] ?: [NSApp mainWindow]);
    [op runOperationModalForWindow:(parent ?: r.holder) delegate:r didRunSelector:@selector(printOperationDidRun:success:contextInfo:)
                       contextInfo:NULL];
    if (pdfPath)
        {
        NSDate* limit = [NSDate dateWithTimeIntervalSinceNow:20.0];
        while (!r.finished && [limit timeIntervalSinceNow] > 0)
            [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
        }
    return 1;
    }
static UXPrintRunner* ak_print_runner(int job, id view, NSRect frame)
    {
    UXPrintRunner* r = [UXPrintRunner new];
    r.job = job;
    r.keep = view;
    r.holder = [[NSWindow alloc] initWithContentRect:NSMakeRect(-20000, -20000, NSWidth(frame), NSHeight(frame))
                                           styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    [r.holder setReleasedWhenClosed:NO];
    [[r.holder contentView] addSubview:view];
    return r;
    }
int ux_ak_print_html(int job, const char* html, int nbytes, const char* title, const char* pdfPath)
    {
    NSRect page = NSMakeRect(0, 0, 612, 792);
    WKWebView* wv = ux_wk_sandboxed(0, job, page);
    if (!wv)
        return 0;
    UXPrintRunner* r = ak_print_runner(job, wv, page);
    NSString* s = [[NSString alloc] initWithBytes:html length:(NSUInteger)(nbytes > 0 ? nbytes : 0) encoding:NSUTF8StringEncoding];
    [wv loadHTMLString:(s ? s : @"") baseURL:nil];
    NSDate* limit = [NSDate dateWithTimeIntervalSinceNow:10.0];
    while ([wv isLoading] && [limit timeIntervalSinceNow] > 0)
        [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    NSPrintInfo* pi = ak_print_info(pdfPath);
    NSPrintOperation* op = [wv printOperationWithPrintInfo:pi];
    if (!op)
        return 0;
    [[op view] setFrame:NSMakeRect(0, 0, [pi paperSize].width, [pi paperSize].height)];
    return ak_print_run(op, r, title, pdfPath);
    }
/* A picture (UXPrint.view: the view as the window draws it), w x h RGBA, scaled to fit the page. */
int ux_ak_print_image(int job, const unsigned char* rgba, int w, int h, const char* title, const char* pdfPath)
    {
    if (!rgba || w <= 0 || h <= 0)
        return 0;
    NSBitmapImageRep* rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:w pixelsHigh:h bitsPerSample:8
                                                               samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace
                                                                   bytesPerRow:w * 4 bitsPerPixel:32];
    memcpy([rep bitmapData], rgba, (size_t)w * (size_t)h * 4);
    NSImage* img = [[NSImage alloc] initWithSize:NSMakeSize(w, h)];
    [img addRepresentation:rep];
    NSImageView* iv = [[NSImageView alloc] initWithFrame:NSMakeRect(0, 0, w, h)];
    [iv setImage:img];
    [iv setImageScaling:NSImageScaleProportionallyUpOrDown];
    UXPrintRunner* r = ak_print_runner(job, iv, NSMakeRect(0, 0, w, h));
    NSPrintInfo* pi = ak_print_info(pdfPath);
    [pi setVerticalPagination:NSPrintingPaginationModeFit];
    NSPrintOperation* op = [NSPrintOperation printOperationWithView:iv printInfo:pi];
    return ak_print_run(op, r, title, pdfPath);
    }
/* For tests: a PDF's page count, and its text into out (PDFKit, loaded by name). */
int ux_ak_test_pdf_text(const char* path, char* out, int cap)
    {
    if (cap > 0)
        out[0] = 0;
    dlopen("/System/Library/Frameworks/PDFKit.framework/PDFKit", RTLD_NOW);
    Class pdf = NSClassFromString(@"PDFDocument");
    if (!pdf || !path)
        return -1;
    id doc = [[pdf alloc] initWithURL:[NSURL fileURLWithPath:ak_ns(path)]];
    if (!doc)
        return -1;
    NSString* t = [doc performSelector:@selector(string)];
    snprintf(out, (size_t)cap, "%s", t ? [t UTF8String] : "");
    return (int)(NSInteger)[doc performSelector:@selector(pageCount)];
    }

/* For tests: the name of the font the first page's first character is set in. */
int ux_ak_test_pdf_font(const char* path, char* out, int cap)
    {
    if (cap > 0)
        out[0] = 0;
    dlopen("/System/Library/Frameworks/PDFKit.framework/PDFKit", RTLD_NOW);
    Class pdf = NSClassFromString(@"PDFDocument");
    if (!pdf || !path)
        return 0;
    id doc = [[pdf alloc] initWithURL:[NSURL fileURLWithPath:ak_ns(path)]];
    if (!doc || (NSInteger)[doc performSelector:@selector(pageCount)] < 1)
        return 0;
    id page = [doc performSelector:@selector(pageAtIndex:) withObject:(id)0];
    NSAttributedString* as = page ? [page performSelector:@selector(attributedString)] : nil;
    if (!as || [as length] == 0)
        return 0;
    NSFont* f = [as attribute:NSFontAttributeName atIndex:0 effectiveRange:NULL];
    snprintf(out, (size_t)cap, "%s", f ? [[f fontName] UTF8String] : "");
    return f ? 1 : 0;
    }
/* For UXWindow.snapshot: each visible WKWebView under root with its own snapshot (WKWebView draws in
 * the web content process, so cacheDisplay/displayRect leave it blank), as {view, image} pairs.  Waits
 * on the run loop for each, up to two seconds; a web view that gives nothing is left out. */
static void ak_collect_web_views(NSView* v, NSMutableArray* out)
    {
    if ([v isHidden])
        return;
    static Class wk = nil;
    if (!wk)
        wk = NSClassFromString(@"WKWebView"); /* looked up: the shim does not link WebKit */
    if (wk && [v isKindOfClass:wk])
        {
        [out addObject:v];
        return;
        }
    for (NSView* c in [v subviews])
        ak_collect_web_views(c, out);
    }
static NSArray* ak_web_snapshots(NSView* root)
    {
    NSMutableArray* views = [NSMutableArray array];
    ak_collect_web_views(root, views);
    NSMutableArray* shots = [NSMutableArray array];
    for (WKWebView* wv in views) /* typed for the selector only; found through NSClassFromString */
        {
        if (NSWidth([wv bounds]) < 1 || NSHeight([wv bounds]) < 1)
            continue;
        /* a page set just before the capture is still loading: wait for it (a blank page otherwise) */
        NSDate* loaded = [NSDate dateWithTimeIntervalSinceNow:2.0];
        while ([wv isLoading] && [loaded timeIntervalSinceNow] > 0)
            [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
        __block NSImage* img = nil;
        __block BOOL done = NO;
        [wv takeSnapshotWithConfiguration:nil completionHandler:^(NSImage* i, NSError* e) {
          (void)e;
          img = i;
          done = YES;
        }];
        NSDate* until = [NSDate dateWithTimeIntervalSinceNow:2.0];
        while (!done && [until timeIntervalSinceNow] > 0)
            [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
        if (img)
            [shots addObject:@[ wv, img ]];
        }
    return shots;
    }
/* Draw them into the current context, which is root's own (non-flipped) coordinates. */
static void ak_draw_web_snapshots(NSView* root, NSArray* shots)
    {
    for (NSArray* pair in shots)
        {
        NSView* wv = pair[0];
        NSImage* img = pair[1];
        NSRect r = [root convertRect:[wv bounds] fromView:wv];
        if ([root isFlipped])
            r.origin.y = NSHeight([root bounds]) - r.origin.y - r.size.height;
        [img drawInRect:r fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0];
        }
    }

// For the tests: a native source list's row as "style group selectable title|badge|image", or "" when
// the node is not a native outline.
int ux_ak_test_sourcelist_row(int handle, int node, int row, char* out, int cap)
    {
    if (cap > 0)
        out[0] = 0;
    if (handle < 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN)
        return 0;
    NSScrollView* sv = (NSScrollView*)g_ctl[handle][node];
    if (![sv isKindOfClass:[NSScrollView class]] || ![[sv documentView] isKindOfClass:[NSOutlineView class]])
        return 0;
    NSOutlineView* ov = (NSOutlineView*)[sv documentView];
    if (row < 0 || row >= [ov numberOfRows])
        return 0;
    id item = [ov itemAtRow:row];
    id<NSOutlineViewDelegate> d = [ov delegate];
    BOOL group = [d respondsToSelector:@selector(outlineView:isGroupItem:)] && [d outlineView:ov isGroupItem:item];
    BOOL selectable = ![d respondsToSelector:@selector(outlineView:shouldSelectItem:)] || [d outlineView:ov shouldSelectItem:item];
    int style = 0;
    if (@available(macOS 11.0, *))
        style = [ov style] == NSTableViewStyleSourceList ? 1 : 0;
    NSTableCellView* v = [ov viewAtColumn:0 row:row makeIfNecessary:YES];
    NSString* badge = @"";
    for (NSView* sub in [v subviews])
        if ([[sub identifier] isEqualToString:@"UXSLBadge"])
            badge = [(NSTextField*)sub stringValue];
    snprintf(out, (size_t)cap, "%s %d %d %s|%s|%d", style ? "sourcelist" : "plain", group ? 1 : 0, selectable ? 1 : 0,
             v ? [[[v textField] stringValue] UTF8String] : "-", [badge UTF8String], ([v imageView] && [[v imageView] image]) ? 1 : 0);
    return 1;
    }

// For the tests: a native source list's row label as "fieldWidth cellWidth textWidth columnWidth
// fontSize" (points, rounded): how wide the label is, the cell it sits in, the width its text needs,
// the column, and the label's font size; "" when the node is not a native outline.  The row is laid out first, as on screen.
int ux_ak_test_sourcelist_label(int handle, int node, int row, char* out, int cap)
    {
    if (cap > 0)
        out[0] = 0;
    if (handle < 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN)
        return 0;
    NSScrollView* sv = (NSScrollView*)g_ctl[handle][node];
    if (![sv isKindOfClass:[NSScrollView class]] || ![[sv documentView] isKindOfClass:[NSOutlineView class]])
        return 0;
    NSOutlineView* ov = (NSOutlineView*)[sv documentView];
    if (row < 0 || row >= [ov numberOfRows])
        return 0;
    NSTableCellView* v = [ov viewAtColumn:0 row:row makeIfNecessary:YES];
    NSTextField* tf = [v textField];
    if (!v || !tf)
        return 0;
    [[v superview] layoutSubtreeIfNeeded];
    [v layoutSubtreeIfNeeded];
    NSSize need = [[tf cell] cellSizeForBounds:NSMakeRect(0, 0, 10000, NSHeight([tf bounds]))];
    snprintf(out, (size_t)cap, "%d %d %d %d %d", (int)lround(NSWidth([tf frame])), (int)lround(NSWidth([v frame])),
             (int)ceil(need.width), (int)lround([[ov outlineTableColumn] width]), (int)lround([[tf font] pointSize]));
    return 1;
    }

// For the tests: a toolbar search field as "class|prompt|text" ("" when there is none), and the user
// typing into it (an edit, as the field reports one) or pressing Return.
int ux_ak_test_toolbar_search(int handle, int tag, char* out, int cap)
    {
    if (cap > 0)
        out[0] = 0;
    NSSearchField* sf = g_tb_search_fields[[NSString stringWithFormat:@"%d/%d", handle, tag]];
    if (!sf)
        return 0;
    NSString* holder = @"none";
    NSToolbar* tb = [[sf window] toolbar] ?: [g_win[handle] toolbar];
    for (NSToolbarItem* it in [tb items])
        if ([it tag] == tag && [[it itemIdentifier] hasPrefix:@"xgtbs_"])
            holder = NSStringFromClass([it class]);
    snprintf(out, (size_t)cap, "%s|%s|%s", [holder UTF8String], [[[sf cell] placeholderString] UTF8String] ?: "",
             [[sf stringValue] UTF8String]);
    return 1;
    }
void ux_ak_test_toolbar_search_type(int handle, int tag, const char* text, int submit)
    {
    NSSearchField* sf = g_tb_search_fields[[NSString stringWithFormat:@"%d/%d", handle, tag]];
    if (!sf)
        return;
    id<NSSearchFieldDelegate> d = (id<NSSearchFieldDelegate>)[sf delegate];
    if (submit)
        {
        [d control:sf textView:[[NSTextView alloc] init] doCommandBySelector:@selector(insertNewline:)];
        return;
        }
    [sf setStringValue:ak_ns(text ? text : "")];
    [d controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:sf]];
    }

// For the tests: a row's swipe actions as the table's delegate gives them to AppKit, titles from the
// edge inward joined by "|", "!" before a destructive one; and choosing the kth, as a click on it does.
int ux_ak_test_table_swipe(int handle, int node, int row, int leading, char* out, int cap)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    if (cap > 0)
        out[0] = 0;
    NSScrollView* sv = (NSScrollView*)g_ctl[handle][node];
    if (![sv isKindOfClass:[NSScrollView class]] || ![[sv documentView] isKindOfClass:[NSTableView class]])
        return -1;
    NSTableView* tv = (NSTableView*)[sv documentView];
    if (![tv.delegate respondsToSelector:@selector(tableView:rowActionsForRow:edge:)])
        return -1;
    NSArray* acts = [tv.delegate tableView:tv rowActionsForRow:row edge:leading ? NSTableRowActionEdgeLeading : NSTableRowActionEdgeTrailing];
    NSMutableString* s = [NSMutableString string];
    for (NSTableViewRowAction* a in acts)
        {
        if (s.length)
            [s appendString:@"|"];
        [s appendFormat:@"%@%@", a.style == NSTableViewRowActionStyleDestructive ? @"!" : @"", a.title];
        }
    snprintf(out, (size_t)cap, "%s", s.UTF8String);
    return (int)acts.count;
    }
void ux_ak_test_table_swipe_click(int handle, int node, int row, int leading, int k)
    {
    if (!UX_NODE_OK(handle, node)) return;
    char tmp[256];
    int n = ux_ak_test_table_swipe(handle, node, row, leading, tmp, (int)sizeof tmp);
    if (k < 0 || k >= n || k >= (int)g_sw_last.count)
        return;
    NSTableView* tv = (NSTableView*)[(NSScrollView*)g_ctl[handle][node] documentView];
    NSArray* acts = [tv.delegate tableView:tv rowActionsForRow:row edge:leading ? NSTableRowActionEdgeLeading : NSTableRowActionEdgeTrailing];
    void (^h)(NSTableViewRowAction*, NSInteger) = g_sw_last[k];
    h(acts[k], row);
    }

// For the tests: what a native table shows for a cell ("draw" for a self-drawn cell, else its text),
// a row's height, and the pixel at (x, y) of a cell's view drawn into a bitmap of its own.
int ux_ak_test_table_cell(int handle, int node, int row, int col, char* out, int cap)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    if (cap > 0)
        out[0] = 0;
    NSScrollView* sv = (NSScrollView*)g_ctl[handle][node];
    if (![sv isKindOfClass:[NSScrollView class]] || ![[sv documentView] isKindOfClass:[NSTableView class]])
        return 0;
    NSTableView* tv = (NSTableView*)[sv documentView];
    NSView* v = [tv viewAtColumn:col row:row makeIfNecessary:YES];
    if ([v isKindOfClass:[UXCellDrawView class]])
        snprintf(out, (size_t)cap, "draw");
    else if ([v isKindOfClass:[NSTableCellView class]])
        snprintf(out, (size_t)cap, "%s", [[[(NSTableCellView*)v textField] stringValue] UTF8String]);
    return 1;
    }
/* A native column's width, -1 when there is no such column. */
int ux_ak_test_table_col_width(int handle, int node, int col)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    NSScrollView* sv = (NSScrollView*)g_ctl[handle][node];
    if (![sv isKindOfClass:[NSScrollView class]] || ![[sv documentView] isKindOfClass:[NSTableView class]])
        return -1;
    NSTableView* tv = (NSTableView*)[sv documentView];
    if (col < 0 || col >= (int)[[tv tableColumns] count])
        return -1;
    return (int)[[[tv tableColumns] objectAtIndex:(NSUInteger)col] width];
    }
/* For tests: what a native table's cell is read as (its accessibility label), "" for none. */
int ux_ak_test_table_cell_acc(int handle, int node, int row, int col, char* out, int cap)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    if (cap > 0)
        out[0] = 0;
    NSScrollView* sv = (NSScrollView*)g_ctl[handle][node];
    if (![sv isKindOfClass:[NSScrollView class]] || ![[sv documentView] isKindOfClass:[NSTableView class]])
        return 0;
    NSView* v = [(NSTableView*)[sv documentView] viewAtColumn:col row:row makeIfNecessary:YES];
    NSString* l = [v accessibilityLabel];
    if (!l && [v isKindOfClass:[NSTableCellView class]])
        l = [[(NSTableCellView*)v textField] stringValue];
    snprintf(out, (size_t)cap, "%s", l ? [l UTF8String] : "");
    return 1;
    }
int ux_ak_test_table_row_height(int handle, int node, int row)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    NSScrollView* sv = (NSScrollView*)g_ctl[handle][node];
    if (![sv isKindOfClass:[NSScrollView class]])
        return -1;
    NSTableView* tv = (NSTableView*)[sv documentView];
    return (int)NSHeight([tv rectOfRow:row]);
    }
int ux_ak_test_table_cell_pixel(int handle, int node, int row, int col, int x, int y)
    {
    if (!UX_NODE_OK(handle, node)) return 0;
    NSScrollView* sv = (NSScrollView*)g_ctl[handle][node];
    if (![sv isKindOfClass:[NSScrollView class]])
        return -1;
    NSTableView* tv = (NSTableView*)[sv documentView];
    NSView* v = [tv viewAtColumn:col row:row makeIfNecessary:YES];
    if (!v || NSWidth([v bounds]) < 1 || NSHeight([v bounds]) < 1)
        return -1;
    NSBitmapImageRep* rep = [v bitmapImageRepForCachingDisplayInRect:[v bounds]];
    [v cacheDisplayInRect:[v bounds] toBitmapImageRep:rep];
    /* (x, y) are points; a Retina bitmap has more pixels than points */
    double scale = (double)[rep pixelsWide] / NSWidth([v bounds]);
    NSColor* c = [[rep colorAtX:(NSInteger)(x * scale) y:(NSInteger)(y * scale)] colorUsingColorSpace:[NSColorSpace sRGBColorSpace]];
    return ((int)([c redComponent] * 255 + 0.5) << 16) | ((int)([c greenComponent] * 255 + 0.5) << 8) | (int)([c blueComponent] * 255 + 0.5);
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
void ux_ak_set_auth_hook(void* fn) { g_auth_done = (ux_auth_done_fn)fn; }
void ux_ak_set_auth_test(int on) { g_auth_test = on; }
@interface UXAuthAnchor : NSObject
@property(nonatomic, weak) NSWindow* win;
@end
@implementation UXAuthAnchor
- (NSWindow*)presentationAnchorForWebAuthenticationSession:(id)session
    {
    return self.win ?: [NSApp keyWindow] ?: [[NSWindow alloc] init];
    }
@end
static UXAuthAnchor* g_auth_anchor;
int ux_ak_auth_start(int handle, const char* url, const char* scheme, int ephemeral, void* sess)
    {
    if (g_auth)
        return 0; /* one at a time */
    dlopen("/System/Library/Frameworks/AuthenticationServices.framework/AuthenticationServices", RTLD_LAZY);
    Class cls = NSClassFromString(@"ASWebAuthenticationSession");
    NSURL* u = [NSURL URLWithString:ak_ns(url)];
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
    id a = [[cls alloc] initWithURL:u callbackURLScheme:ak_ns(scheme) completionHandler:^(NSURL* cb, NSError* err) {
        dispatch_async(dispatch_get_main_queue(), ^{ h(cb, err); });
    }];
    if (!a)
        return 0;
    if (!g_auth_anchor)
        g_auth_anchor = [UXAuthAnchor new];
    g_auth_anchor.win = (handle > 0 && handle < UX_MAXW) ? g_win[handle] : nil;
    [a setValue:g_auth_anchor forKey:@"presentationContextProvider"];
    [a setValue:@(ephemeral != 0) forKey:@"prefersEphemeralWebBrowserSession"];
    g_auth = a;
    g_auth_url = ak_ns(url);
    g_auth_scheme = ak_ns(scheme);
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
void ux_ak_auth_cancel(void* sess)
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
int ux_ak_test_auth(char* out, int cap)
    {
    if (cap > 0)
        out[0] = 0;
    if (!g_auth)
        return 0;
    snprintf(out, (size_t)cap, "%s|%s|%d", g_auth_url.UTF8String, g_auth_scheme.UTF8String,
             [[g_auth valueForKey:@"prefersEphemeralWebBrowserSession"] boolValue] ? 1 : 0);
    return 1;
    }
void ux_ak_test_auth_return(const char* url)
    {
    if (!g_auth_handler || !g_auth)
        return;
    g_auth_handler(url ? [NSURL URLWithString:ak_ns(url)] : nil, url ? nil : [NSError errorWithDomain:@"UXAuth" code:1 userInfo:nil]);
    }

/* ── notifications and the Dock badge (UXNotifier) ───────────────────────────────────────────────────
 * UNUserNotificationCenter, looked up by name with the framework loaded on first use (no app links it).
 * It needs the app to be a bundle with an identifier: a bare executable has no notifications (the
 * permission reads unavailable), though its Dock tile still takes a badge. */
#import <UserNotifications/UserNotifications.h> /* declarations only */
typedef void (*ux_notify_answer_fn)(int state);
typedef void (*ux_notify_opened_fn)(const char* ident);
static ux_notify_answer_fn g_notify_answer;
static ux_notify_opened_fn g_notify_opened;
typedef void (*ux_notify_action_fn)(const char* ident, const char* action, const char* text);
static ux_notify_action_fn g_notify_action;
void ux_ak_set_notify_action_hook(void* fn) { g_notify_action = (ux_notify_action_fn)fn; }
/* A response, from the delegate or a test: the default action is a plain open, a dismissal is nothing,
 * anything else is one of the app's buttons (with the text typed, for a text action). */
static void ux_ak_notify_respond(NSString* ident, NSString* action, NSString* text)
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
void ux_ak_set_notify_hooks(void* answer, void* opened)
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
    done(UNNotificationPresentationOptionBanner | UNNotificationPresentationOptionList | UNNotificationPresentationOptionSound);
    }
- (void)userNotificationCenter:(UNUserNotificationCenter*)c didReceiveNotificationResponse:(UNNotificationResponse*)r
         withCompletionHandler:(void (^)(void))done
    {
    NSString* text = [r respondsToSelector:@selector(userText)] ? [(id)r userText] : nil;
    ux_ak_notify_respond(r.notification.request.identifier, r.actionIdentifier, text);
    done();
    }
@end
static UXNotifyDelegate* g_notify_delegate;
static id ak_notify_center(void)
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
void ux_ak_notify_boot(void)
    {
    (void)ak_notify_center();
    }
int ux_ak_notify_permission(void)
    {
    id c = ak_notify_center();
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
int ux_ak_notify_request(void)
    {
    id c = ak_notify_center();
    if (!c)
        return 0;
    [c requestAuthorizationWithOptions:(UNAuthorizationOptionAlert | UNAuthorizationOptionBadge | UNAuthorizationOptionSound)
                     completionHandler:^(BOOL granted, NSError* err) {
                         if (err && getenv("UX_NOTIFY_DEBUG"))
                             fprintf(stderr, "notify request: %s\n", err.description.UTF8String);
                         dispatch_async(dispatch_get_main_queue(), ^{
                             if (g_notify_answer)
                                 g_notify_answer(granted ? 1 : 2);
                         });
                     }];
    return 1;
    }
int ux_ak_notify_post(const char* ident, const char* title, const char* body)
    {
    id c = ak_notify_center();
    if (!c || ux_ak_notify_permission() != 1)
        return 0;
    UNMutableNotificationContent* n = [NSClassFromString(@"UNMutableNotificationContent") new];
    n.title = ak_ns(title ? title : "");
    n.body = ak_ns(body ? body : "");
    n.sound = [NSClassFromString(@"UNNotificationSound") defaultSound];
    UNNotificationRequest* r = [NSClassFromString(@"UNNotificationRequest") requestWithIdentifier:ak_ns(ident) content:n trigger:nil];
    [c addNotificationRequest:r withCompletionHandler:nil];
    return 1;
    }
/* Buttons (UXNotifier.registerCategory): each category built as the system's, kept by id, and the whole
 * set handed to the centre (setNotificationCategories replaces it).  The spec: actions split by 0x1E,
 * fields by 0x1F (id, title, options, button, placeholder); options 1 destructive, 2 foreground, 4 text. */
static NSMutableDictionary* g_notify_cats;
int ux_ak_notify_supports_actions(void)
    {
    return ak_notify_center() != nil;
    }
int ux_ak_notify_category(const char* ident, const char* spec)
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
    id c = ak_notify_center();
    if (!c)
        return 0;
    [c setNotificationCategories:[NSSet setWithArray:g_notify_cats.allValues]];
    return 1;
    }
int ux_ak_notify_post_category(const char* ident, const char* title, const char* body, const char* category)
    {
    id c = ak_notify_center();
    if (!c || ux_ak_notify_permission() != 1)
        return 0;
    UNMutableNotificationContent* n = [NSClassFromString(@"UNMutableNotificationContent") new];
    n.title = ak_ns(title ? title : "");
    n.body = ak_ns(body ? body : "");
    n.sound = [NSClassFromString(@"UNNotificationSound") defaultSound];
    if (category && category[0])
        n.categoryIdentifier = [NSString stringWithUTF8String:category];
    UNNotificationRequest* r = [NSClassFromString(@"UNNotificationRequest") requestWithIdentifier:ak_ns(ident) content:n trigger:nil];
    [c addNotificationRequest:r withCompletionHandler:nil];
    return 1;
    }
/* Tests: a registered category as the system object has it ("id|title|options|button|placeholder"
 * per action, split by ';'; -1 when none); a response to a notification, as the delegate hears it. */
int ux_ak_test_notify_category(const char* ident, char* out, int cap)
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
int ux_ak_test_notify_center_category(const char* ident)
    {
    id c = ak_notify_center();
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
void ux_ak_test_notify_respond(const char* ident, const char* action, const char* text)
    {
    ux_ak_notify_respond(ident ? [NSString stringWithUTF8String:ident] : nil, action ? [NSString stringWithUTF8String:action] : nil,
                       text ? [NSString stringWithUTF8String:text] : nil);
    }
void ux_ak_notify_remove(const char* ident)
    {
    id c = ak_notify_center();
    if (!c)
        return;
    [c removeDeliveredNotificationsWithIdentifiers:@[ ak_ns(ident) ]];
    [c removePendingNotificationRequestsWithIdentifiers:@[ ak_ns(ident) ]];
    }
/* The Dock tile's badge: the number, or none for 0. */
/* UXWorkspace.openFile: the default app for the file's type opens it; 0 when there is none. */
int ux_ak_open_file(const char* path)
    {
    if (!path) return 0;
    NSURL* url = [NSURL fileURLWithPath:[NSString stringWithUTF8String:path]];
    NSWorkspace* ws = [NSWorkspace sharedWorkspace];
    if (!url || ![ws URLForApplicationToOpenURL:url]) return 0;
    return [ws openURL:url] ? 1 : 0;
    }
/* UXWorkspace.openURL: an http/https address in the user's default browser (0 when no browser opens it). */
int ux_ak_open_url(const char* url)
    {
    if (!url || !url[0]) return 0;
    NSString* s = [NSString stringWithUTF8String:url];
    NSURL* u = s ? [NSURL URLWithString:s] : nil;
    if (!u || !u.scheme) return 0;
    return [[NSWorkspace sharedWorkspace] openURL:u] ? 1 : 0;
    }
/* Tests: the pid of the default app for path's type if it is running (0 if not, -1 if there is none);
 * and quitting one app by its pid (only what the test itself started). */
int ux_ak_test_default_app_pid(const char* path)
    {
    NSURL* app = [[NSWorkspace sharedWorkspace] URLForApplicationToOpenURL:[NSURL fileURLWithPath:[NSString stringWithUTF8String:path]]];
    if (!app) return -1;
    NSString* bid = [[NSBundle bundleWithURL:app] bundleIdentifier];
    for (NSRunningApplication* r in [NSRunningApplication runningApplicationsWithBundleIdentifier:bid])
        return (int)r.processIdentifier;
    return 0;
    }
int ux_ak_test_quit_pid(int pid)
    {
    NSRunningApplication* r = [NSRunningApplication runningApplicationWithProcessIdentifier:(pid_t)pid];
    return r ? ([r terminate] ? 1 : 0) : 0;
    }
int ux_ak_notify_badge(int n)
    {
    [NSApplication sharedApplication];
    [[NSApp dockTile] setBadgeLabel:n > 0 ? [NSString stringWithFormat:@"%d", n] : nil];
    return 1;
    }
/* Tests: the Dock tile's badge ("" for none); the user opening a notification, as its delegate hears it. */
int ux_ak_test_badge(char* out, int cap)
    {
    NSString* b = [[NSApp dockTile] badgeLabel];
    snprintf(out, (size_t)cap, "%s", b ? b.UTF8String : "");
    return b != nil;
    }
/* Tests: whether a notification with this ident is in the notification centre (delivered and not
 * dismissed): 1 yes, 0 no, -1 no centre. */
int ux_ak_test_notify_delivered(const char* ident)
    {
    id c = ak_notify_center();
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
void ux_ak_test_notify_open(const char* ident)
    {
    if (g_notify_opened)
        g_notify_opened(ident);
    }

/* ── background refresh (UXBackgroundRefresh): NSBackgroundActivityScheduler ───────────────────────── */
typedef void (*ux_bg_run_fn)(void* peer);
static ux_bg_run_fn g_bg_run;
static NSMutableDictionary* g_bg_sched;  /* identifier -> scheduler */
static NSMutableDictionary* g_bg_done;   /* peer (as a number) -> the run's completion */
void ux_ak_set_bg_hook(void* fn) { g_bg_run = (ux_bg_run_fn)fn; }
int ux_ak_bg_start(const char* ident, int secs, void* peer)
    {
    if (!g_bg_sched)
        {
        g_bg_sched = [NSMutableDictionary dictionary];
        g_bg_done = [NSMutableDictionary dictionary];
        }
    NSString* key = ak_ns(ident);
    [g_bg_sched[key] invalidate];
    NSBackgroundActivityScheduler* s = [[NSBackgroundActivityScheduler alloc] initWithIdentifier:key];
    s.repeats = YES;
    s.interval = secs > 0 ? secs : 60;
    s.tolerance = s.interval / 2;
    s.qualityOfService = NSQualityOfServiceUtility;
    NSNumber* pk = @((uintptr_t)peer);
    [s scheduleWithBlock:^(NSBackgroundActivityCompletionHandler done) {
        dispatch_async(dispatch_get_main_queue(), ^{
            g_bg_done[pk] = done;
            if (g_bg_run)
                g_bg_run(peer);
        });
    }];
    g_bg_sched[key] = s;
    return 1;
    }
void ux_ak_bg_done(void* peer, int ok)
    {
    NSNumber* pk = @((uintptr_t)peer);
    NSBackgroundActivityCompletionHandler done = g_bg_done[pk];
    [g_bg_done removeObjectForKey:pk];
    if (done)
        done(NSBackgroundActivityResultFinished);
    }
void ux_ak_bg_stop(const char* ident)
    {
    NSString* key = ak_ns(ident);
    [g_bg_sched[key] invalidate];
    [g_bg_sched removeObjectForKey:key];
    }

/* A closed window's native controls, forgotten: the next window given its handle makes its own.  Left
 * in place, a control the old window had at a node stood in for the new window's (it was "already
 * made"), so the new one never showed its view there, while its text and frame went to the old one. */
static void ak_forget_tips(int handle);
static void ak_forget_controls(int handle)
    {
    if (handle <= 0 || handle >= UX_MAXW)
        return;
    for (int n = 0; n < UX_MAXN; n++)
        {
        g_ctl[handle][n] = nil;
        g_tbl_src[handle][n] = nil;
        g_ol_src[handle][n] = nil;
        g_tv[handle][n] = nil;
        g_field_buf[handle][n] = 0;
        g_field_cap[handle][n] = 0;
        g_accHid[handle][n] = 0;
        g_ctlPushedSet[handle][n] = 0;
        }
    memset(g_tv_look[handle], 0, sizeof(g_tv_look[handle]));
    memset(g_ctlPushed[handle], 0, sizeof(g_ctlPushed[handle]));
    /* and the window's own state, which a reused handle must not inherit: in capture mode the hidden,
       zoomed and full-screen flags are what the tests read back */
    g_winHidden[handle] = 0;
    g_winState[handle] = 0;
    g_winFS[handle] = 0;
    g_accEls[handle] = nil;
    g_tb_delegate[handle] = nil;
    if (g_lineWin[handle])
        [g_lineWin[handle] orderOut:nil]; /* a connection's line over the closed window */
    g_lineWin[handle] = nil;
    ak_forget_tips(handle);
    }
/* ---- the camera (UXCamera): AVFoundation, in ux_av_camera.h --------------------------------- */
#include "ux_av_camera.h"
void ux_ak_set_camera_hook(void* fn)
    {
    g_av_cam_event = (ux_av_camera_event_fn)fn;
    }
int ux_ak_camera_open(int facing)
    {
    return ux_av_camera_open(facing);
    }
int ux_ak_camera_frame(unsigned char* buf, int cap, int* w, int* h)
    {
    return ux_av_camera_frame(buf, cap, w, h);
    }
void ux_ak_camera_close(void)
    {
    ux_av_camera_close();
    }
/* A test: whether the camera is open. */
int ux_ak_test_camera_open(void)
    {
    return g_av_cam_session != nil;
    }

/* ---- status items (UXStatusItem): NSStatusItem in the menu bar ------------------------------------
 * An item's button sends its action on a left or right mouse-up; the toolkit is told which
 * (ux_status_clicked through the hook) and shows the menu itself, at the button, when it wants one. */
#define UX_AK_MAX_STATUS 16
static NSStatusItem* g_status[UX_AK_MAX_STATUS];
static int g_statusTemplate[UX_AK_MAX_STATUS];
static void (*g_statusHook)(int id, int button) = 0;
void ux_ak_set_status_hook(void* fn)
    {
    g_statusHook = (void (*)(int, int))fn;
    }
@interface UXStatusTarget : NSObject
@property(assign, nonatomic) int ident;
- (void)clicked:(id)sender;
@end
@implementation UXStatusTarget
- (void)clicked:(id)sender
    {
    NSEvent* e = [NSApp currentEvent];
    int secondary = e && ([e type] == NSEventTypeRightMouseUp || ([e modifierFlags] & NSEventModifierFlagControl)) ? 1 : 0;
    if (g_statusHook)
        g_statusHook(self.ident, secondary);
    }
@end
static UXStatusTarget* g_statusTarget[UX_AK_MAX_STATUS];
static NSStatusItem* ak_status(int id)
    {
    return id > 0 && id < UX_AK_MAX_STATUS ? g_status[id] : nil;
    }
int ux_ak_status_create(void)
    {
    for (int i = 1; i < UX_AK_MAX_STATUS; i++)
        {
        if (g_status[i])
            continue;
        NSStatusItem* s = [[NSStatusBar systemStatusBar] statusItemWithLength:NSVariableStatusItemLength];
        if (!s)
            return 0;
        UXStatusTarget* t = [UXStatusTarget new];
        t.ident = i;
        NSStatusBarButton* b = [s button];
        [b setTarget:t];
        [b setAction:@selector(clicked:)];
        [b sendActionOn:NSEventMaskLeftMouseUp | NSEventMaskRightMouseUp];
        [b setImagePosition:NSImageLeft];
        g_status[i] = s;
        g_statusTarget[i] = t;
        g_statusTemplate[i] = 0;
        return i;
        }
    return 0;
    }
/* w*h 0xAARRGGBB pixels; shown at up to 18 points high (the menu bar's), keeping the aspect */
void ux_ak_status_image(int id, const uint32_t* px, int w, int h, int tmpl)
    {
    NSStatusItem* s = ak_status(id);
    if (!s || !px || w <= 0 || h <= 0)
        return;
    NSBitmapImageRep* rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:w pixelsHigh:h bitsPerSample:8
                                                               samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace
                                                                  bitmapFormat:NSBitmapFormatAlphaNonpremultiplied bytesPerRow:w * 4 bitsPerPixel:32];
    unsigned char* d = [rep bitmapData];
    for (int k = 0; k < w * h; k++)
        {
        uint32_t p = px[k];
        d[k * 4] = (unsigned char)(p >> 16);
        d[k * 4 + 1] = (unsigned char)(p >> 8);
        d[k * 4 + 2] = (unsigned char)p;
        d[k * 4 + 3] = (unsigned char)(p >> 24);
        }
    CGFloat ph = h > 18 ? 18 : h;
    NSImage* im = [[NSImage alloc] initWithSize:NSMakeSize(w * ph / h, ph)];
    [im addRepresentation:rep];
    [im setTemplate:tmpl ? YES : NO];
    [[s button] setImage:im];
    g_statusTemplate[id] = tmpl ? 1 : 0;
    }
void ux_ak_status_title(int id, const char* t)
    {
    NSStatusItem* s = ak_status(id);
    if (s)
        [[s button] setTitle:ak_ns(t ? t : "")];
    }
/* ---- tooltips (UXViewDriver.toolTipsSync) -------------------------------------------------------------
 * A window's tooltips, replaced as a set each time they change: a node with a native control gets the
 * control's own toolTip; any other region becomes a tooltip rect of the view that is on top at its
 * centre (the drawing view, or a scroll view's document view that draws a scrolled part of the tree),
 * shown by AppKit after its own delay.  addToolTipRect does not retain its owner, so the strings are
 * kept here until the next set replaces them. */
static NSMutableArray* g_tipStrs[UX_MAXW];  // the words of the current rects, kept alive
static NSMutableArray* g_tipViews[UX_MAXW]; // the views given rects, to clear next time
static char g_tipCtl[UX_MAXW][UX_MAXN];     // nodes whose control was given a toolTip
static NSMutableArray* g_tipRec[UX_MAXW];   // for tests: "x,y,w,h|words" of each rect, in window coordinates
static void ak_forget_tips(int handle) /* a closed window's tooltips (ak_forget_controls) */
    {
    g_tipStrs[handle] = nil;
    g_tipViews[handle] = nil;
    g_tipRec[handle] = nil;
    memset(g_tipCtl[handle], 0, sizeof(g_tipCtl[handle]));
    }
void ux_ak_tips_begin(int handle)
    {
    if (handle <= 0 || handle >= UX_MAXW)
        return;
    for (NSView* v in g_tipViews[handle])
        [v removeAllToolTips];
    g_tipViews[handle] = [NSMutableArray array];
    g_tipStrs[handle] = [NSMutableArray array];
    g_tipRec[handle] = [NSMutableArray array];
    for (int i = 0; i < UX_MAXN; i++)
        {
        if (g_tipCtl[handle][i])
            {
            g_tipCtl[handle][i] = 0;
            if (g_ctl[handle][i])
                [g_ctl[handle][i] setToolTip:nil];
            }
        }
    }
void ux_ak_tip(int handle, int node, int x, int y, int w, int h, const char* text)
    {
    if (handle <= 0 || handle >= UX_MAXW || !text || !*text)
        return;
    NSString* words = ak_ns(text);
    if (node >= 0 && node < UX_MAXN && g_ctl[handle][node])
        {
        [g_ctl[handle][node] setToolTip:words];
        g_tipCtl[handle][node] = 1;
        return;
        }
    NSView* content = g_view[handle];
    if (!content)
        return;
    BOOL flip = [content isFlipped];
    CGFloat H = [content bounds].size.height;
    NSRect r = NSMakeRect(x, flip ? y : H - y - h, w, h);
    NSPoint mid = NSMakePoint(NSMidX(r), NSMidY(r));
    NSView* on = [content superview] ? [content hitTest:[content convertPoint:mid toView:[content superview]]] : content;
    if (!on || [on isKindOfClass:[NSControl class]] || ![on isDescendantOf:content])
        on = content;
    NSRect inOn = [on convertRect:r fromView:content];
    [on addToolTipRect:inOn owner:words userData:NULL];
    [g_tipStrs[handle] addObject:words];
    if (![g_tipViews[handle] containsObject:on])
        [g_tipViews[handle] addObject:on];
    [g_tipRec[handle] addObject:[NSString stringWithFormat:@"%d,%d,%d,%d|%@", x, y, w, h, words]];
    }
/* For tests: the tooltip rects now, one "x,y,w,h|words" per line, into buf; the count. */
int ux_ak_test_tip_rects(int handle, char* buf, int cap)
    {
    if (handle <= 0 || handle >= UX_MAXW || cap <= 0)
        return 0;
    NSString* all = g_tipRec[handle] ? [g_tipRec[handle] componentsJoinedByString:@"\n"] : @"";
    snprintf(buf, (size_t)cap, "%s", [all UTF8String]);
    return (int)[g_tipRec[handle] count];
    }
/* For tests: a control's own toolTip, read back from the control ("" when none, 0 when no control). */
int ux_ak_test_control_tip(int handle, int node, char* buf, int cap)
    {
    if (handle <= 0 || handle >= UX_MAXW || node < 0 || node >= UX_MAXN || !g_ctl[handle][node] || cap <= 0)
        return 0;
    NSString* t = [g_ctl[handle][node] toolTip];
    snprintf(buf, (size_t)cap, "%s", t ? [t UTF8String] : "");
    return 1;
    }

void ux_ak_status_tooltip(int id, const char* t)
    {
    NSStatusItem* s = ak_status(id);
    if (s)
        [[s button] setToolTip:(t && *t) ? ak_ns(t) : nil];
    }
void ux_ak_status_acc_label(int id, const char* t)
    {
    NSStatusItem* s = ak_status(id);
    if (s)
        [[s button] setAccessibilityLabel:(t && *t) ? ak_ns(t) : nil];
    }
void ux_ak_status_visible(int id, int on)
    {
    NSStatusItem* s = ak_status(id);
    if (s)
        [s setVisible:on ? YES : NO];
    }
void ux_ak_status_remove(int id)
    {
    NSStatusItem* s = ak_status(id);
    if (!s)
        return;
    [[NSStatusBar systemStatusBar] removeStatusItem:s];
    g_status[id] = nil;
    g_statusTarget[id] = nil;
    }
/* The menu under the item's button; the pick, or -1.  ux_ak_test_menu_pick answers it in tests. */
int ux_ak_status_menu(int id, const char** titles, const int* flags, int n)
    {
    NSStatusItem* s = ak_status(id);
    if (!s || n <= 0)
        return -1;
    if (g_menuTestPick != -2)
        {
        int at = 0;
        g_menuTestTitles[0] = 0;
        for (int i = 0; i < n && at < (int)sizeof(g_menuTestTitles) - 2; i++)
            at += snprintf(g_menuTestTitles + at, sizeof(g_menuTestTitles) - (size_t)at, "%s%s", i ? "|" : "",
                           (flags[i] & 1) ? "-" : titles[i]);
        int p = g_menuTestPick;
        g_menuTestPick = -2;
        return p;
        }
    NSMenu* m = [[NSMenu alloc] initWithTitle:@""];
    [m setAutoenablesItems:NO];
    UXPopTarget* t = [[UXPopTarget alloc] init];
    t.picked = -1;
    for (int i = 0; i < n; i++)
        {
        if (flags[i] & 1)
            {
            [m addItem:[NSMenuItem separatorItem]];
            continue;
            }
        NSMenuItem* it = [[NSMenuItem alloc] initWithTitle:ak_ns(titles[i]) action:@selector(pick:) keyEquivalent:@""];
        [it setTarget:t];
        [it setTag:i];
        [it setEnabled:(flags[i] & 2) ? NO : YES];
        [m addItem:it];
        }
    NSStatusBarButton* b = [s button];
    [m popUpMenuPositioningItem:nil atLocation:NSMakePoint(0, [b bounds].size.height + 5) inView:b];
    return t.picked;
    }
/* For tests: the item clicked (0 primary, 1 secondary), as its button's action tells the toolkit. */
void ux_ak_test_status_click(int id, int button)
    {
    if (g_statusHook && ak_status(id))
        g_statusHook(id, button);
    }
/* For tests: what the item shows, "visible|title|tooltip|label|WxH|template". 0 when there is none. */
int ux_ak_test_status_info(int id, char* out, int cap)
    {
    NSStatusItem* s = ak_status(id);
    if (!s || cap <= 0)
        return 0;
    NSStatusBarButton* b = [s button];
    NSImage* im = [b image];
    snprintf(out, (size_t)cap, "%d|%s|%s|%s|%dx%d|%d", [s isVisible] ? 1 : 0, [[b title] UTF8String] ?: "",
             [[b toolTip] UTF8String] ?: "", [[b accessibilityLabel] UTF8String] ?: "", im ? (int)[im size].width : 0,
             im ? (int)[im size].height : 0, im && [im isTemplate] ? 1 : 0);
    return 1;
    }

/* ---- opening at login (UXLoginItem): SMAppService, macOS 13 and later ------------------------------
 * The main app's own service, so it needs an app bundle: a program run on its own reports -1. */
static id ak_login_service(void)
    {
    if (![[NSBundle mainBundle] bundleIdentifier])
        return nil;
    dlopen("/System/Library/Frameworks/ServiceManagement.framework/ServiceManagement", RTLD_NOW);
    Class c = NSClassFromString(@"SMAppService");
    if (!c)
        return nil;
    return ((id (*)(id, SEL))objc_msgSend)(c, sel_registerName("mainAppService"));
    }
int ux_ak_login_state(void)
    {
    id svc = ak_login_service();
    if (!svc)
        return -1;
    long st = ((long (*)(id, SEL))objc_msgSend)(svc, sel_registerName("status"));
    return st == 1 ? 1 : 0; /* SMAppServiceStatusEnabled */
    }
int ux_ak_login_set(int on)
    {
    id svc = ak_login_service();
    if (!svc)
        return 0;
    NSError* err = nil;
    BOOL ok = ((BOOL (*)(id, SEL, NSError**))objc_msgSend)(svc, sel_registerName(on ? "registerAndReturnError:" : "unregisterAndReturnError:"), &err);
    return ok ? 1 : 0;
    }

/* A node's view was taken out of its window for good (UXViewTree.unbind, through the driver's
 * structNodeGone): its native control goes, and every table here that names the node forgets it, so
 * nothing reaches the toolkit's view through its old address -- a table's datasource holds it raw.  The
 * control itself is let go on the next turn of the run loop, not now: this may run inside the control's
 * own action or delegate call, which AppKit does not expect to outlive its receiver. */
void ux_ak_node_gone(int handle, int n)
    {
    if (handle <= 0 || handle >= UX_MAXW || n < 0 || n >= UX_MAXN)
        return;
    if (g_tbl_src[handle][n])
        g_tbl_src[handle][n].peer = NULL;
    if (g_ol_src[handle][n])
        g_ol_src[handle][n].peer = NULL;
    NSView* c = g_ctl[handle][n];
    if (c)
        {
        NSWindow* w = c.window;
        NSResponder* fr = w.firstResponder;
        if (w && [fr isKindOfClass:[NSView class]] && [(NSView*)fr isDescendantOf:c])
            [w makeFirstResponder:nil];
        if ([c isKindOfClass:[NSScrollView class]])
            {
            id doc = ((NSScrollView*)c).documentView;
            if ([doc isKindOfClass:[NSTableView class]]) /* an outline view is one too */
                {
                ((NSTableView*)doc).dataSource = nil;
                ((NSTableView*)doc).delegate = nil;
                }
            }
        [c removeFromSuperview];
        NSView* keep = c;
        id src = g_tbl_src[handle][n] ? (id)g_tbl_src[handle][n] : (id)g_ol_src[handle][n];
        NSTextView* tv = g_tv[handle][n];
        dispatch_async(dispatch_get_main_queue(), ^{
            (void)keep;
            (void)src;
            (void)tv;
        });
        }
    AKFocusProxy* p = g_proxy[handle][n];
    if (p)
        [p removeFromSuperview];
    g_proxy[handle][n] = nil;
    g_ctl[handle][n] = nil;
    g_tbl_src[handle][n] = nil;
    g_ol_src[handle][n] = nil;
    g_tv[handle][n] = nil;
    g_tv_undo[handle][n] = nil;
    g_tv_embedded[handle][n] = 0;
    memset(&g_tv_look[handle][n], 0, sizeof(g_tv_look[handle][n]));
    g_field_buf[handle][n] = 0;
    g_field_cap[handle][n] = 0;
    g_accHid[handle][n] = 0;
    g_clipped[handle][n] = 0;
    g_ctlPushedSet[handle][n] = 0;
    memset(g_ctlPushed[handle][n], 0, sizeof(g_ctlPushed[handle][n]));
    g_tipCtl[handle][n] = 0;
    }
