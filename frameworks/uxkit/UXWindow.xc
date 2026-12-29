// UXWindow.xc — one AES window handle, one view tree.
//
// GEM draws the frame (title, closer, mover — all themed, none of it our problem).
// We supply the content, and the content is an OBJECT tree, so objc_draw walks it
// and every stock widget in it draws itself.
//
// The AES calls back through a bare C function pointer with a void* — xtc has no
// closures, so the UXWindow rides in that void*.  Proven in spikes/trampoline.xc.

#import "UXGeometry.xc"
#import "UXResponder.xc"
#import "UXView.xc"
#import "UXControl.xc"
#import "UXViewTree.xc"
#import "UXGraphics.xc"
#import "UXEvent.xc"
#import "UXViewDriver.xc"
#import "NotificationCenter.xc" // UXReducedMotionDidChangeNotification (UXAccessibility)
#import "UXImage.xc"     // snapshot's picture
#if !(ARCH_6502 || ARCH_m68k || ARCH_wasm32 || ARCH_armv7)
#define UX_WINDOW_HOLD 1
#import "RunLoop.xc" // a long press on a touch backend: a timer on the main loop
#endif
// Posted by UXWindow.close before the window goes (the object is the window).
#define UXWindowWillCloseNotification "UXWindowWillCloseNotification"
#define UX_TOUCH_HOLD_SLOP 10 // how far a finger may wander and still be holding, in pixels

// Posted (object = the UXWindow; userInfo "width" and "height", Numbers, the new content size) when
// the user resizes a window, for observers that are not the app delegate, which also gets
// windowDidResize directly.
#define UXWindowDidResizeNotification (u8*)"UXWindowDidResize"
// Posted by the application when the system's appearance changes between light and dark; its object is
// the application, its userInfo { "dark": true/false }.  Every window is redrawn after it.
#define UXAppearanceDidChangeNotification (u8*)"UXAppearanceDidChange"
// Posted (by UXAccessibility) when the system's reduce-motion setting changes; the info's "reduced" is
// the new answer.  See UXAccessibility.prefersReducedMotion.
#define UXReducedMotionDidChangeNotification (u8*)"UXReducedMotionDidChange"
// Posted by the application when its icon is clicked while it runs (the Dock's, on macOS): userInfo
// { "hasVisibleWindows": true/false }.  An app whose windows are all closed shows its main one again.
#define UXApplicationShouldReopenNotification (u8*)"UXApplicationShouldReopen"
// Posted by the application when the on-screen keyboard comes, goes or changes its height: its object is
// the application, its userInfo { "height": the height it covers from the windows' foot, 0 when gone }.
// UXWindow.keyboardHeight answers the same at any time.
#define UXKeyboardDidChangeNotification (u8*)"UXKeyboardDidChange"

// Diagnostics: how many objects the AES VISITED (called us for), vs how many we
// actually drew.  The gap is the cost of the tree walk itself — GEM's draw_rec
// recurses every node regardless of the damage rect, and we can only decline to
// DRAW, not decline to be visited.  See test_scale.xc.
u32 gUserDrawVisits;
u32 gUserDrawDraws;

// ---- THE SEAM ---------------------------------------------------------------
// The AES invokes this for every G_USERDEF inside objc_draw.  It is drawRect.
i32 ux_userdraw(pointer tree, i32 obj, pointer ud)
    {
    gUserDrawVisits = gUserDrawVisits + (u32)1;
    UXWindow* w = (UXWindow*)ud; // the window, straight from the AES
    if (w == (UXWindow*)0)
        {
        return (i32)0;
        }

    UXViewTree* vt = w.tree;
    UXView* v = (UXView* ?)vt.viewAt((u32)obj);
    if (v == (UXView*)0)
        {
        return (i32)0;
        }

    // A view that OWNS A GL CONTEXT is rendered by GL, not by us: the two are alternative
    // renderers and never both.  Note the question is ownership and not kind — a backend
    // with no GL leaves the context null, so the same view draws its software fallback
    // through drawRect and has a picture on every backend, which is what makes a GL client
    // testable on a box with no display.
    if (v.ownsGL())
        {
        return (i32)0;
        }

    UXRect abs = vt.absoluteFrame((u32)obj);

    // The VDI would clip our drawing anyway — but it cannot stop us DOING it.  A view
    // outside the damage rect is skipped before drawRect runs at all, which is the
    // difference between "one line of text repaints one line" and "one line of text
    // runs every drawRect in the window and throws the pixels away".
    if (w.hasDamage && !UXGeom.intersects(abs, w.damage))
        {
        return (i32)0;
        }

    gUserDrawDraws = gUserDrawDraws + (u32)1;
    UXGraphics* g = gDriver.beginViewDraw((i32)abs.x, (i32)abs.y, (i32)abs.w, (i32)abs.h);

    // Virtual dispatch into app code, from inside the backend's own traversal.
    v.drawRect(g, ux_view_dirty(abs));
    gDriver.endViewDraw();
    return (i32)0;
    }

// The window's content callback: hand our tree to the AES.
void ux_window_draw(i32 handle, i32 wx, i32 wy, i32 ww, i32 wh, pointer ud)
    {
    UXWindow* w = (UXWindow*)ud;
    if (w == (UXWindow*)0)
        {
        return;
        }
    w.layoutFor(wx, wy, ww, wh);

    // The AES hands us the WORK AREA.  If we started this repaint we know something
    // narrower — the damage rect — so hand THAT to objc_draw as the clip.  (The VDI's
    // clip stack intersects, so we can only ever narrow, never widen: safe either way.)
    i32 cx = wx;
    i32 cy = wy;
    i32 cw = ww;
    i32 ch = wh;
    if (w.hasDamage)
        {
        cx = (i32)w.damage.x;
        cy = (i32)w.damage.y;
        cw = (i32)w.damage.w;
        ch = (i32)w.damage.h;
        }

    // Point the seam at THIS window for the duration of the walk.
    gDriver.treeSetUserDraw((pointer)&ux_userdraw, (pointer)w);
    gDriver.treeDraw((pointer)w.tree.objects(), (i32)0, cx, cy, cw, ch);
    }

#define UX_SHEET_FULL 0
#define UX_SHEET_HALF 1
// the side of its anchor a popover opens on, where it fits (UXWindow.openPopover)
#define UX_EDGE_BOTTOM 0
#define UX_EDGE_TOP 1
#define UX_EDGE_LEFT 2
#define UX_EDGE_RIGHT 3

// A UXToolbar's saved visibility (its autosave), for UXWindow.setToolbarVisible: set by UXToolbar, which
// UXWindow cannot import (UXToolbar imports the application, which imports the window).  Saved: -1 none
// saved, 0 hidden, 1 shown.
callback gUXToolbarSavedShown i32(UXView* tb);
callback gUXToolbarSaveShown void(UXView* tb, bool on);
class UXWindow : UXResponder
    {
    i32 handle;
    UXViewTree* tree;
    UXView* contentView;
    UXView* keyboardBar; // setKeyboardBar: at the content's foot, above the on-screen keyboard while it is up
    weak : UXResponder* firstResponder;
    // The button Return fires (an app-declared role, not a position — §5).  weak, for the
    // same reason action targets are: the window must not own a control in its own tree.
    weak : UXControl* defaultButton;
    weak : UXView* hoverView; // the view the last pointer move was over: told mouseExited when it changes
    // A hand-built content view fills the window.  A tree loaded from a .rsc has
    // its OWN size — the designer chose it — so we position it but never resize it.
    bool resizesContent;
    // The view that took the last press, while it is held: where drags and the release go.  On the
    // desktop a view tracks its own drag modally (trackDragStep) and this is never consulted; on a
    // touch backend the drag arrives as events and is routed here.  Strong, and cleared on release.
    UXView* mouseGrab;
    weak : UXView* dropView; // the view a drag over the window is over now (it said it would take it)
    // The offset the grabbed press was taken with (hitScrolled): its drags and release get it too.
    i32 grabDX;
    i32 grabDY;
    // A long press on a touch backend (the desktops follow a held press in trackMouse): the press
    // being timed, where it went down, and a serial a move or the release bumps to call it off.
    i32 holdSerial;
    i32 holdX;
    i32 holdY;

    // The damage rect for the repaint currently in flight, if WE started it.  The
    // AES's content callback is handed the WORK AREA, not the damage — so the window
    // parks the rect here for the duration of its own wind_redraw_area().
    //
    // When the AES redraws us for its OWN reasons (first paint, resize) this is false
    // and we draw everything, which is correct: we were not told what changed.
    UXRect damage;
    bool hasDamage;

    // The content extent, as last reported to the AES.  0 = "never reported", which is
    // also "does not scroll" — the AES draws no bar and scroll_y stays 0.
    i32 contentW;
    i32 contentH;

    // The root's work-area size at the last layout, so springs & struts can compute the delta on the
    // backends where the NEUTRAL layer lays out (GEM/Win32).  0 = not laid out yet.
    i32 prevW;
    i32 prevH;

    // A sheet: the window it is on (weak: the parent owns its own life), its style, and who hears it close.
    weak : UXWindow* sheetParent;
    i32 sheetStyle;
    bool isPopover;              // opened by openPopover (a sheet where the driver has no popover)
    callback onSheetClose void(UXWindow* sheet);
    // Closing by its user (the close box, Cmd-W): asked first, when set; false keeps the window open.
    callback onShouldClose bool(UXWindow* w);
    bool hidesOnClose;           // the user's close hides the window instead (setHidesOnClose)
    bool hiddenByApp;            // hide() ran and show() has not
    i32 askedState;              // minimize/zoom/restore: 0 normal, 1 minimised, 2 zoomed (for a backend without the hooks)
    bool askedFullScreen;        // setFullScreen's last ask (for a backend without the hooks)
    bool askedPrivate;           // setPrivate: kept out of pictures of the screen
    i32 toolbarFreed;            // the height a hidden content toolbar gave the views below it (0: none given)
    bool toolbarRestored;        // a toolbar's saved visibility has been applied
    // A screensaver cover window (openCover, UXScreenSaver): above the menu bar, borderless, not one of
    // the app's own windows.
    bool cover;
    // A window embedded in a window another process owns (openEmbedded, the Windows .scr /p preview):
    // a child of that window, refitted to its client area by syncEmbedded.
    bool embedded;
    // Every input event that would reach this window is offered here first; true consumes it (setInputFilter).
    callback inputFilter bool(UXEvent* e);

    void init(void)
        {
        super.init();
        handle = (i32)0;
        tree = new UXViewTree();
        tree.displayPass = &self.display; // a snapshot through the tree runs this window's pending pass
        contentView = (UXView*)0;
        keyboardBar = (UXView*)0;
        firstResponder = (UXResponder*)0;
        defaultButton = (UXControl*)0;
        resizesContent = true;
        sheetParent = (UXWindow*)0;
        sheetStyle = (i32)0;
        isPopover = false;
        onSheetClose = (callback void(UXWindow * sheet))0;
        mouseGrab = (UXView*)0;
        dropView = (UXView*)0;
        damage = UXGeom.zero();
        hasDamage = false;
        contentW = (i32)0;
        contentH = (i32)0;
        prevW = (i32)0;
        prevH = (i32)0;
        cover = false;
        embedded = false;
        inputFilter = (callback bool(UXEvent * e))0;
        }

    // The content view is the tree's ROOT object — a G_BOX, so GEM paints the
    // window's background for us.
    void open(u8* title, UXRect f, UXView* content)
        {
        self.openCore(title, f, content, (pointer)0);
        }
    // Open owned by a foreign window handle (Windows .scr /c:<hwnd>, UXScreenSaverHost): the window stays
    // above the owner, and the owner (a control panel's window, say) is disabled — it takes no input until
    // this window closes.  false — and nothing opened — where the backend has no owner hook.
    bool openOwned(u8* title, UXRect f, UXView* content, pointer owner)
        {
        callback so void(i32 handle, pointer o) = &gDriver.windowSetOwner;
        if (!so)
            {
            return false;
            }
        self.openCore(title, f, content, owner);
        return true;
        }
    void openCore(u8* title, UXRect f, UXView* content, pointer owner)
        {
        contentView = content;
        content.attachTo(tree, UXGeom.make((i32)0, (i32)0, f.w, f.h));
        content.setNextResponder(self); // the chain ends at the window
        // The size the content is laid out for.  The first draw reflows it if the window's work
        // area turns out different -- AppKit's grows by the toolbar it moves into the title bar --
        // which it would not do if the first draw were taken as the starting size.
        prevW = f.w;
        prevH = f.h;

        handle = gDriver.windowCreate((i32)f.x, (i32)f.y, (i32)f.w, (i32)f.h);
        tree.winHandle = handle; // so the tree can realize native objects on its own
        self.setTitle(title);
        gDriver.windowSetContent(handle, (pointer)&ux_window_draw, (pointer)self);
        if (owner != (pointer)0)
            {
            callback so void(i32 h, pointer o) = &gDriver.windowSetOwner;
            if (so)
                {
                so(handle, owner);
                }
            }
        self.applyPrivate(); // asked for before the window opened: nothing shows before it holds
        gDriver.windowOpen(handle, (i32)f.x, (i32)f.y, (i32)f.w, (i32)f.h);
        tree.finalise();
        self.displayAll(); // first paint: everything
        }

    // Open embedded as a CHILD of a window another process owns (the Windows .scr /p preview): the
    // window fills the parent's client area, is shown with it and goes when it goes.  false — and
    // nothing opened — where the backend has no embedded child windows.  Call syncEmbedded on a timer
    // to follow the parent's resizes and learn when it is gone.
    bool openEmbedded(pointer parent, UXView* content)
        {
        callback mk i32(pointer par, i32 x, i32 y, i32 w, i32 h) = &gDriver.windowCreateEmbedded;
        if (!mk)
            {
            return false;
            }
        if (content == (UXView*)0 || parent == (pointer)0)
            {
            return false;
            }
        i32 hd = mk(parent, (i32)0, (i32)0, (i32)0, (i32)0);
        if (hd == (i32)0)
            {
            return false;
            }
        handle = hd;
        embedded = true;
        i32 w = (i32)0;
        i32 h = (i32)0;
        gDriver.windowContentGeometry(handle, &w, &h);
        if (w <= (i32)0 || h <= (i32)0)
            {
            w = (i32)320;
            h = (i32)240;
            }
        contentView = content;
        content.attachTo(tree, UXGeom.make((i32)0, (i32)0, w, h));
        content.setNextResponder(self);
        prevW = w;
        prevH = h;
        tree.winHandle = handle;
        gDriver.windowSetContent(handle, (pointer)&ux_window_draw, (pointer)self);
        gDriver.windowOpen(handle, (i32)0, (i32)0, w, h);
        tree.finalise();
        self.displayAll();
        return true;
        }
    // Whether this is an embedded window (openEmbedded).
    bool isEmbeddedWindow(void)
        {
        return embedded;
        }
    // Re-fit an embedded window to its parent's client area.  Answers false once the parent (or the
    // window) is gone: the host ends then.
    bool syncEmbedded(void)
        {
        callback f i32(i32 h) = &gDriver.windowEmbeddedSync;
        if (!f || handle == (i32)0)
            {
            return false;
            }
        return f(handle) != (i32)0;
        }

    // Open as a screensaver cover on display `display` (an index into UXApplication.displays()): a
    // borderless window covering that display's frame (x, y, w, h in the same screen coordinates) above
    // the menu bar, Dock or taskbar, taking the keyboard and the pointer, with content filling it.
    // false — and nothing opened — where the backend cannot make a cover window (the web, iOS, Android,
    // GEM).  UXScreenSaver opens these; close() destroys one.  A cover window is not one of the app's
    // own windows: closing every ordinary window still ends the app.
    bool openCover(i32 x, i32 y, i32 w, i32 h, i32 display, UXView* content)
        {
        callback mk i32(i32 px, i32 py, i32 pw, i32 ph, i32 d) = &gDriver.windowCreateCover;
        callback op void(i32 handle) = &gDriver.windowOpenCover;
        if (!mk)
            {
            return false;
            }
        if (!op || content == (UXView*)0)
            {
            return false;
            }
        i32 hd = mk(x, y, w, h, display);
        if (hd == (i32)0)
            {
            return false;
            }
        handle = hd;
        cover = true;
        contentView = content;
        content.attachTo(tree, UXGeom.make((i32)0, (i32)0, w, h));
        content.setNextResponder(self); // the chain ends at the window
        prevW = w;
        prevH = h;
        tree.winHandle = handle;
        gDriver.windowSetContent(handle, (pointer)&ux_window_draw, (pointer)self);
        op(handle);
        tree.finalise();
        self.displayAll(); // first paint: everything
        return true;
        }
    // Whether this is a cover window (openCover, UXScreenSaver).
    bool isCoverWindow(void)
        {
        return cover;
        }

    // Offer every input event that would reach this window to a filter first: true consumes it — the
    // window, its views and the menu bar's shortcuts never see it.  The cover uses it to take all
    // input while it is up.  For a key down the filter runs BEFORE the menu shortcuts, so Command-Q
    // or Control-Q dismisses the cover instead of quitting the app.  Clear it with 0.
    void setInputFilter(callback f bool(UXEvent* e))
        {
        inputFilter = f;
        }
    // Hand one event to the filter: true if it took it (false when there is no filter).
    bool inputFiltered(UXEvent* e)
        {
        callback f bool(UXEvent* ev) = inputFilter;
        if (f != (callback bool(UXEvent * ev))0)
            {
            return f(e);
            }
        return false;
        }

    // Open as a sheet on parent: a compose sheet on a phone, a dialog that belongs to one window on the
    // desktop.  style UX_SHEET_FULL or UX_SHEET_HALF (iOS: half the screen first, the user pulls it
    // up; elsewhere the same as full).  On macOS it is attached to the parent's title bar; on iOS it
    // slides up over the parent and the user can swipe it away; on Windows and Linux it is a window
    // owned by the parent, which takes no input until the sheet closes.  f gives its size (its
    // place, where the platform does not choose it).  Close it with close(), or app.closeWindow.
    void openSheet(u8* title, UXRect f, UXView* content, UXWindow* parent, i32 style)
        {
        sheetParent = parent;
        sheetStyle = style;
        contentView = content;
        content.attachTo(tree, UXGeom.make((i32)0, (i32)0, f.w, f.h));
        content.setNextResponder(self);
        prevW = f.w;
        prevH = f.h;
        handle = gDriver.windowCreate((i32)f.x, (i32)f.y, (i32)f.w, (i32)f.h);
        tree.winHandle = handle;
        self.setTitle(title);
        gDriver.windowSetContent(handle, (pointer)&ux_window_draw, (pointer)self);
        callback mk void(i32 h, i32 p, i32 st) = &gDriver.windowMakeSheet;
        if (mk != (callback void(i32 h, i32 p, i32 st))0 && parent != (UXWindow*)0 && parent.handle != (i32)0) // (a callback is never an operand of && here: wasm32 misreads one, #1123)
            {
            mk(handle, parent.handle, style);
            }
        self.applyPrivate(); // asked for before the window opened: nothing shows before it holds
        gDriver.windowOpen(handle, (i32)f.x, (i32)f.y, (i32)f.w, (i32)f.h);
        tree.finalise();
        self.displayAll();
        }
    // Open as a popover on parent: a small bubble pointing at `anchor` (a rect in parent's content, the
    // control or line it explains), holding content (a view tree, a small form), on the side `edge` asks
    // where it fits (UX_EDGE_BOTTOM, _TOP, _LEFT, _RIGHT).  A click outside it or Esc closes it, as close()
    // does; setOnSheetClose hears either.  macOS: an NSPopover.  Where a driver has no popover, a sheet
    // (half height on iOS, which the user swipes away; a sheet from the bottom on Android; an owned window
    // on Windows and Linux).  f gives its size.
    void openPopover(UXRect f, UXView* content, UXWindow* parent, UXRect anchor, i32 edge)
        {
        sheetParent = parent;
        sheetStyle = (i32)UX_SHEET_HALF;
        isPopover = true;
        contentView = content;
        content.attachTo(tree, UXGeom.make((i32)0, (i32)0, f.w, f.h));
        content.setNextResponder(self);
        prevW = f.w;
        prevH = f.h;
        handle = gDriver.windowCreate((i32)f.x, (i32)f.y, (i32)f.w, (i32)f.h);
        tree.winHandle = handle;
        gDriver.windowSetContent(handle, (pointer)&ux_window_draw, (pointer)self);
        callback pop void(i32 h, i32 p, i32 x, i32 y, i32 w, i32 hh, i32 e) = &gDriver.windowMakePopover;
        callback mk void(i32 h, i32 p, i32 st) = &gDriver.windowMakeSheet;
        if (parent != (UXWindow*)0 && parent.handle != (i32)0)
            {
            if (pop != (callback void(i32 h, i32 p, i32 x, i32 y, i32 w, i32 hh, i32 e))0)
                {
                pop(handle, parent.handle, (i32)anchor.x, (i32)anchor.y, (i32)anchor.w, (i32)anchor.h, edge);
                }
            else if (mk != (callback void(i32 h, i32 p, i32 st))0)
                {
                mk(handle, parent.handle, (i32)UX_SHEET_HALF);
                }
            }
        self.applyPrivate(); // asked for before the window opened: nothing shows before it holds
        gDriver.windowOpen(handle, (i32)f.x, (i32)f.y, (i32)f.w, (i32)f.h);
        tree.finalise();
        self.displayAll();
        }
    // Open as a utility window: a small floating panel (the font and colour panels) that stays above
    // owner's windows and is not modal -- the user goes on working in the document while it is open.
    // An owned tool window on Windows, transient for owner on Linux; where the driver has no utility
    // windows, an ordinary one.  owner may be nil.
    void openUtility(u8* title, UXRect f, UXView* content, UXWindow* owner)
        {
        contentView = content;
        content.attachTo(tree, UXGeom.make((i32)0, (i32)0, f.w, f.h));
        content.setNextResponder(self);
        prevW = f.w;
        prevH = f.h;
        handle = gDriver.windowCreate((i32)f.x, (i32)f.y, (i32)f.w, (i32)f.h);
        tree.winHandle = handle;
        self.setTitle(title);
        gDriver.windowSetContent(handle, (pointer)&ux_window_draw, (pointer)self);
        callback mk void(i32 h, i32 o) = &gDriver.windowMakeUtility;
        if (mk)
            {
            mk(handle, owner != (UXWindow*)0 ? owner.handle : (i32)0);
            }
        self.applyPrivate(); // asked for before the window opened: nothing shows before it holds
        gDriver.windowOpen(handle, (i32)f.x, (i32)f.y, (i32)f.w, (i32)f.h);
        tree.finalise();
        self.displayAll();
        }
    bool isSheet(void)
        {
        return sheetParent != (UXWindow*)0;
        }
    // Hear the sheet close, by close() or by the user (iOS's swipe down): read its fields there.
    void setOnSheetClose(callback c void(UXWindow* sheet))
        {
        onSheetClose = c;
        }

    // Open a window whose content came out of a .rsc.  The resource's OBJECT tree
    // IS the view tree — nothing is converted.
    void openWithTree(u8* title, UXRect f, UXViewTree* vt)
        {
        tree = vt;
        tree.displayPass = &self.display;                 // as init does for its own tree
        resizesContent = false;                           // the resource decided its own size
        contentView = (UXView* ?)vt.viewAt((u32)0);       // the resource's root
        if (contentView != (UXView*)0)
            {
            contentView.setNextResponder(self);
            }

        handle = gDriver.windowCreate((i32)f.x, (i32)f.y, (i32)f.w, (i32)f.h);
        tree.winHandle = handle;
        self.setTitle(title);
        gDriver.windowSetContent(handle, (pointer)&ux_window_draw, (pointer)self);
        self.applyPrivate(); // asked for before the window opened: nothing shows before it holds
        gDriver.windowOpen(handle, (i32)f.x, (i32)f.y, (i32)f.w, (i32)f.h);
        self.displayAll(); // first paint: everything
        }

    // The window's content as it is on screen, as an image: the views, the native controls and any
    // GL frame, composited.  r is a region in content coordinates (clipped to the content), or null
    // for the whole content.  Null if the window is not open, the region is empty, or the backend
    // cannot read it.
    UXImage* snapshot(UXRect* r)
        {
        if (handle == (i32)0)
            {
            return (UXImage*)0;
            }
        // what the run loop has yet to do, first: a pop-up filled since the last pass has its items
        // pushed to the native control and the changed area drawn, so the picture matches the screen
        self.display();
        i32 cw = (i32)0;
        i32 ch = (i32)0;
        gDriver.windowContentGeometry(handle, &cw, &ch);
        i32 x = (i32)0;
        i32 y = (i32)0;
        i32 x1 = cw;
        i32 y1 = ch;
        if (r != (UXRect*)0)
            {
            x = (i32)r.x > (i32)0 ? (i32)r.x : (i32)0;
            y = (i32)r.y > (i32)0 ? (i32)r.y : (i32)0;
            x1 = (i32)r.x + (i32)r.w < cw ? (i32)r.x + (i32)r.w : cw;
            y1 = (i32)r.y + (i32)r.h < ch ? (i32)r.y + (i32)r.h : ch;
            }
        if (x1 <= x || y1 <= y)
            {
            return (UXImage*)0;
            }
        UXImage* im = UXImage.make(x1 - x, y1 - y);
        if (im == (UXImage*)0)
            {
            return (UXImage*)0;
            }
        if (gDriver.windowSnapshot(handle, x, y, x1 - x, y1 - y, im.px) == (i32)0)
            {
            return (UXImage*)0;
            }
        return im;
        }

    // ---- chrome: DECLARATIVE (§11) ------------------------------------------
    // A client cannot draw in gemd's chrome, so chrome is a MODEL the native frame renders.
    // These are neutral now — the driver knows they are WF_* fields with a hi/lo pack, and
    // app code says setTitle("Rocks") and never sees it.
    void setTitle(u8* s)
        {
        gDriver.windowSetTitle(handle, s);
        }
    // a path, a second line
    void setSubtitle(u8* s)
        {
        gDriver.windowSetSubtitle(handle, s);
        }
    // the footer text
    void setInfo(u8* s)
        {
        gDriver.windowSetInfo(handle, s);
        }
    // a theme slice name
    void setIcon(u8* slice)
        {
        gDriver.windowSetIcon(handle, slice);
        }
    void setModified(bool m)
        {
        gDriver.windowSetModified(handle, m);
        }

    // Find a view by its object index — how an app reaches a control the rsc made.
    // Rocks' symbolic export means this reads as views[MAIN_OK], not views[3].
    UXView* viewAt(u32 i)
        { return (UXView* ?)tree.viewAt(i);
        }

    // The AES gives us the work area on every draw; the root tracks it, so the
    // whole tree moves with the window for free (children are parent-relative).
    //
    // AND SO DOES SCROLLING.  The scrollbar is CHROME: gemd draws it, runs the thumb
    // drag, the arrow step, the track page and the mouse wheel, shrinks the work area
    // when the bar appears, and clamps the offset.  Our entire share of "scrolling" is
    // to subtract that offset here — the root moves, and every child is parent-relative,
    // so the whole tree scrolls.
    //
    // objc_find walks the SAME tree with the SAME root, so HIT-TESTING SCROLLS FOR FREE.
    // There is no "add scroll_y back into the click" anywhere in Xtg, because there is
    // nothing to add it back to: the objects really are where the click says they are.
    //
    // wind_scroll_y is 0 for a window that never reported a content size, so a
    // non-scrolling window pays one syscall-free read and behaves exactly as before.
    void layoutFor(i32 wx, i32 wy, i32 ww, i32 wh)
        {
        UXRect f = tree.frameOf((u32)0);
        i32 nx = (i32)(wx - gDriver.windowScrollX(handle));
        i32 ny = (i32)(wy - gDriver.windowScrollY(handle));
        i32 nw = f.w;
        i32 nh = f.h;
        if (resizesContent)
            {
            // Width always follows the work area — which the AES has ALREADY narrowed by
            // the bar's width, so the content reflows into the narrower span with no help
            // from us.  Height is the CONTENT's, not the window's: a tree squashed to the
            // visible height would have nothing to scroll to.
            nw = (i32)ww;
            nh = contentH > (i32)0 ? contentH : (i32)wh;
            }
        tree.setFrameOf((u32)0, UXGeom.make(nx, ny, nw, nh));

        // Springs & struts.  Where the neutral layer owns layout (GEM/Win32) this reflows everything.
        // On AppKit the native NSView masks already track the CONTROLS — but nothing tracks a
        // custom-drawn view, which has no NSView, so its frame stayed at its birth size for ever and
        // anything laying itself out from bounds() (wrapped text) never re-flowed.  So the walk runs
        // on every backend now; resizeSubviews is what declines to touch natively-tracked controls,
        // so the two still never both write the same frame.
        if (contentView != (UXView*)0)
            {
            if (prevW > (i32)0 && (nw != prevW || nh != prevH))
                {
                contentView.resizeSubviews((i32)prevW, (i32)prevH, (i32)nw, (i32)nh);
                }
            prevW = nw;
            prevH = nh;
            }
        }

    // ---- scrolling ------------------------------------------------------------
    // Report how big the content really is.  That is the ONLY thing the AES needs in
    // order to run a scrollbar for us: when contentH exceeds the work area it draws a
    // themed bar in the right border, shrinks the work area, and starts routing wheel
    // and thumb events to itself.  We draw no bar, track no thumb, and handle no wheel.
    //
    // Sent ONLY on change: apps report their size from inside the draw callback, and an
    // unconditional send would put a wire message on every single paint.
    // Where the window is on the screen, as open() and setFrame take it: (x, y) its top-left, w x h its
    // content.  On macOS y counts down from the top of the screen with the menu bar, across every
    // display.  false where the platform does not say (iOS, Android, GTK).
    bool screenFrame(i32* x, i32* y, i32* w, i32* h)
        {
        callback f bool(i32 handle, i32* x, i32* y, i32* w, i32* h) = &gDriver.windowGetFrame;
        if (!f || handle == (i32)0)
            {
            return false;
            }
        return f(handle, x, y, w, h);
        }
    // Open w x h over `parent`: centred across it and a third of the way down (on its display, so a
    // compose window follows its mail window to a second screen).  Where the parent's place is not
    // known (or there is no parent), at (80, 80) as before.
    void openOver(u8* title, i32 w, i32 h, UXView* content, UXWindow* parent)
        {
        i32 x = (i32)80;
        i32 y = (i32)80;
        i32 px = (i32)0;
        i32 py = (i32)0;
        i32 pw = (i32)0;
        i32 ph = (i32)0;
        if (parent != (UXWindow*)0 && parent.handle != (i32)0 && parent.screenFrame(&px, &py, &pw, &ph))
            {
            x = px + (pw - w) / (i32)2;
            y = py + (ph > h ? (ph - h) / (i32)3 : (i32)0);
            }
        self.open(title, UXGeom.make((i32)x, (i32)y, (i32)w, (i32)h), content);
        }
    // Move and resize the window: (x, y) its top-left on the screen, w x h its content, as open()
    // takes them.  The content is laid out again for the new size.  false where the platform places
    // windows itself (iOS, Android, the web page); GTK 4 resizes but leaves the place to the desktop.
    // setFrame, the window sliding to its new frame where the platform animates a resize (AppKit: a
    // settings window growing to a taller pane, as Mail's does); elsewhere it is setFrame.  The content
    // is laid out for the new size at once, so the new pane is in place as the window grows.
    bool setFrameAnimated(i32 x, i32 y, i32 w, i32 h)
        {
        callback f bool(i32 handle, i32 x, i32 y, i32 w, i32 h) = &gDriver.windowSetFrameAnimated;
        if (!f || handle == (i32)0)
            {
            return self.setFrame(x, y, w, h);
            }
        if (!f(handle, x, y, w, h))
            {
            return false;
            }
        self.layoutFor((i32)0, (i32)0, w, h);
        self.displayAll();
        return true;
        }
    bool setFrame(i32 x, i32 y, i32 w, i32 h)
        {
        callback f bool(i32 handle, i32 x, i32 y, i32 w, i32 h) = &gDriver.windowSetFrame;
        if (!f || handle == (i32)0) // (a callback is never an operand of && / || in a call here, #1123)
            {
            return false;
            }
        if (!f(handle, x, y, w, h))
            {
            return false;
            }
        // laid out now, so code after the call sees the new frames; the next draw lays it out again
        // from the work area the platform really gave (less a toolbar in the title bar, say)
        self.layoutFor((i32)0, (i32)0, w, h);
        self.displayAll();
        return true;
        }
    // The smallest its user may make the window's content, where the backend lets one be set.
    void setMinimumSize(i32 w, i32 h)
        {
        callback f void(i32 handle, i32 w, i32 h) = &gDriver.windowSetMinSize;
        if (f)
            {
            f(handle, w, h);
            }
        }
    // A line from (x0, y0) to (x1, y1) of the content, drawn above everything in the window, native
    // controls included, with `hot` framed: a drag's guide, such as a connection being drawn.
    // Returns false where the backend cannot (the app then draws its own, under native controls).
    bool showLine(i32 x0, i32 y0, i32 x1, i32 y1, UXRect hot)
        {
        callback f void(i32 handle, i32 on, i32 x0, i32 y0, i32 x1, i32 y1, i32 hx, i32 hy, i32 hw, i32 hh) = &gDriver.windowLine;
        if (!f)
            {
            return false;
            }
        f(handle, (i32)1, x0, y0, x1, y1, (i32)hot.x, (i32)hot.y, (i32)hot.w, (i32)hot.h);
        return true;
        }
    void hideLine(void)
        {
        callback f void(i32 handle, i32 on, i32 x0, i32 y0, i32 x1, i32 y1, i32 hx, i32 hy, i32 hw, i32 hh) = &gDriver.windowLine;
        if (f)
            {
            f(handle, (i32)0, (i32)0, (i32)0, (i32)0, (i32)0, (i32)0, (i32)0, (i32)0, (i32)0);
            }
        }
    // Whether a toolbar is drawn in the window's chrome, so the content need leave it no room.
    static bool toolbarInChrome(void)
        {
        callback f bool(void) = &gDriver.toolbarInChrome;
        return f ? f() : false;
        }

    // A bar of the app's own (a row of formatting buttons while a message is written): kept at the foot of
    // the content, across its width at the bar's own height, and raised onto the on-screen keyboard while
    // one is up, so it sits on top of it.  Set it after the window is open; nil takes it away.  The bar
    // stands over the content's foot: the app leaves room for it.  Where there is no on-screen keyboard
    // it stays at the foot.
    void setKeyboardBar(UXView* bar)
        {
        if (keyboardBar != (UXView*)0 && keyboardBar != bar)
            {
            keyboardBar.removeFromSuperview();
            }
        keyboardBar = bar;
        if (bar == (UXView*)0)
            {
            callback hf void(i32 h) = &gDriver.setKeyboardBarHeight;
            if (hf)
                {
                hf((i32)0);
                }
            }
        self.placeKeyboardBar();
        }
    // How much of the window the on-screen keyboard covers from its foot, 0 while there is none (a phone's
    // or a tablet's; UXKeyboardDidChangeNotification says when it changes).
    i32 keyboardHeight(void)
        {
        return gUXKeyboardHeight;
        }
    // The keyboard bar at the foot of the content, or on the keyboard (the application calls it when the
    // keyboard or the window's size changes).
    void placeKeyboardBar(void)
        {
        if (keyboardBar == (UXView*)0 || contentView == (UXView*)0 || contentView.owner == (UXViewTree*)0)
            {
            return;
            }
        UXRect c = contentView.bounds();
        i32 bh = (i32)keyboardBar.frame().h;
        i32 y = (i32)c.h - bh - gUXKeyboardHeight;
        y = y < (i32)0 ? (i32)0 : y;
        UXRect at = UXGeom.make((i32)0, (i32)y, c.w, (i32)bh);
        if (keyboardBar.superview != contentView)
            {
            if (keyboardBar.superview != (UXView*)0)
                {
                keyboardBar.removeFromSuperview();
                }
            contentView.addSubview(keyboardBar, at);
            }
        else
            {
            keyboardBar.setFrame(at);
            }
        contentView.setNeedsDisplay();
        callback hf void(i32 h) = &gDriver.setKeyboardBarHeight;
        if (hf)
            {
            hf(bh); // the room above the keyboard the backend's scroll views leave for it
            }
        }

    void setContentSize(i32 w, i32 h)
        {
        if (w == contentW && h == contentH)
            {
            return;
            }
        contentW = w;
        contentH = h;
        gDriver.windowContentSize(handle, (i32)w, (i32)h);
        }

    i32 scrollX(void)
        {
        return (i32)gDriver.windowScrollX(handle);
        }
    i32 scrollY(void)
        {
        return (i32)gDriver.windowScrollY(handle);
        }

    // A REQUEST, not a command — the AES clamps it to [0, content - work] and the truth
    // is whatever scrollY() says afterwards, exactly as a rect is clamped (§11).
    void scrollTo(i32 x, i32 y)
        {
        gDriver.windowSetScroll(handle, (i32)x, (i32)y);
        }

    // Repaint ONLY WHAT CHANGED.  Nothing dirty -> nothing to do; this is called for
    // every window on every pass of the run loop, so a clean window must be free.
    void display(void)
        {
        // a closed window (handle 0) has nothing to show: views the app still holds and changes after
        // closing it (a popover's labels) must not be realized into window 0
        if (!tree.isDirty() || handle == (i32)0)
            {
            return;
            }
        UXRect d = tree.takeDirty();
        damage = d;
        hasDamage = true;                            // ux_window_draw reads it back
        tree.passed();                               // the places freed before this pass may be used again
        gDriver.realizeTree(handle, tree.objects()); // sync native control widgets (AppKit) — e.g.
                                                     // a setText from a menu action reaches the field
        self.syncAccessibility();
        self.syncToolTips();
        gDriver.windowInvalidateRect(handle, (i32)d.x, (i32)d.y, (i32)d.w, (i32)d.h);
        hasDamage = false;
        }

    // Repaint everything: first paint, and a WM_REDRAW the AES asked for (where we
    // were not told what changed, so we must assume all of it).
    void displayAll(void)
        {
        if (handle == (i32)0)
            {
            return; // closed: nothing to show (see display)
            }
        tree.takeDirty();                            // subsumed by a full repaint
        tree.passed();                               // the places freed before this pass may be used again
        gDriver.realizeTree(handle, tree.objects()); // sync any native control widgets (AppKit)
        if (!toolbarRestored)
            {
            self.restoreToolbarVisible(); // a toolbar's saved visibility, once it exists (AppKit's after realizeTree)
            }
        self.syncAccessibility();
        self.syncToolTips();
        gDriver.windowInvalidate(handle);
        }

    // ---- tooltips -----------------------------------------------------------------------------------
    String* tipsSent; // what the backend was last given (each region's node, rectangle and words)
    // After each display pass: the tooltip regions to the backend, when they changed.  Free where the
    // backend has no tooltips, and where no view ever asked for one.
    void syncToolTips(void)
        {
        callback sync void(i32 handle, pointer regions) = &gDriver.toolTipsSync;
        if (!sync || !gUXToolTipsUsed || contentView == (UXView*)0 || handle == (i32)0)
            {
            return;
            }
        Array* out = self.toolTipRegions();
        String* sig = String.withCString((u8*)"");
        for (u32 i = (u32)0; i < out.count(); i = i + (u32)1)
            {
            UXToolTipRegion* r = (UXToolTipRegion*)out.get(i);
            sig = String.withFormat("%s%d %d %d %d %d %s\n", sig.cString(), r.node, r.x, r.y, r.w, r.h, r.text);
            }
        if (tipsSent != (String*)0 && tipsSent.equals(sig))
            {
            return;
            }
        tipsSent = sig;
        sync(handle, (pointer)out);
        }
    // The window's tooltip regions now, in window coordinates, each clipped to the views it sits in.
    Array* toolTipRegions(void)
        {
        Array* out = new Array();
        if (contentView != (UXView*)0)
            {
            self.tipCollect(contentView, out, UXGeom.make((i32)0, (i32)0, (i32)32767, (i32)32767), (i32)0);
            }
        return out;
        }
    // v's regions and its subviews', inside clip; dy is how far native scroll views above v have
    // scrolled their documents (the tree does not move a natively scrolled document).
    void tipCollect(UXView* v, Array* out, UXRect clip, i32 dy)
        {
        if (v.isHidden())
            {
            return;
            }
        UXRect f = v.absoluteFrame();
        f.y = (i32)((i32)f.y - dy);
        UXRect c = UXGeom.intersection(clip, f);
        if (UXGeom.isEmpty(c))
            {
            return;
            }
        Array* mine = new Array();
        v.toolTipRegions(mine);
        for (u32 i = (u32)0; i < mine.count(); i = i + (u32)1)
            {
            UXToolTipRegion* r = (UXToolTipRegion*)mine.get(i);
            UXRect at = UXGeom.intersection(c, UXGeom.make((i32)((i32)f.x + r.x), (i32)((i32)f.y + r.y), (i32)r.w, (i32)r.h));
            if (!UXGeom.isEmpty(at) && r.text != (u8*)0 && r.text[0] != (u8)0)
                {
                UXToolTipRegion* w = UXToolTipRegion.make((i32)at.x, (i32)at.y, (i32)at.w, (i32)at.h, r.text);
                w.node = (i32)v.index;
                out.add(w);
                }
            }
        i32 sdy = dy + v.hitScrollOffset();
        for (u32 i = (u32)0; i < v.subviews.count(); i = i + (u32)1)
            {
            self.tipCollect((UXView*)v.subviews.get(i), out, c, sdy);
            }
        }

    // ---- accessibility ------------------------------------------------------------------------------
    bool accAll; // this pass collects every control (UXViewDriver.accWantsAll)
    // After each display pass: the readable items to the backend, and a live region whose words
    // changed (or that has just appeared) read out.  Free where the backend has no accessibility.
    void syncAccessibility(void)
        {
        callback sync void(i32 handle, pointer items) = &gDriver.accSync;
        callback say void(i32 handle, u8* text) = &gDriver.accAnnounce;
        if ((!sync && !say) || contentView == (UXView*)0 || handle == (i32)0)
            {
            return;
            }
        Array* items = new Array();
        callback all bool(void) = &gDriver.accWantsAll;
        accAll = false;
        if (all)
            {
            accAll = all();
            }
        self.accCollect(contentView, items, sync ? true : false);
        if (sync)
            {
            sync(handle, (pointer)items);
            }
        }
    void accCollect(UXView* v, Array* items, bool collect)
        {
        if (v.isHidden() || v.accHidden)
            {
            self.accForget(v); // shown again later, a live region is read out again
            if (collect && v.accHidden && !v.isHidden())
                {
                // left out of the accessibility tree: a native control of its own must be told
                UXAccItem* hid = UXAccItem.make((i32)UX_ROLE_AUTO, (u8*)0, (i32)0, (i32)0, (i32)0, (i32)0);
                hid.node = (i32)v.index;
                hid.hidden = true;
                items.add(hid);
                }
            return;
            }
        i32 vk = (i32)v.kind();
        bool control = vk == (i32)UXKindButton || vk == (i32)UXKindLabel || vk == (i32)UXKindField || vk == (i32)UXKindCheckbox ||
                       vk == (i32)UXKindRadio || vk == (i32)UXKindPopup;
        u8* titled = v.accTitledBy != (UXView*)0 && v.accLabel == (u8*)0 ? v.accTitledBy.accessibilityText() : (u8*)0;
        if (collect && (v.accLabel != (u8*)0 || titled != (u8*)0 || v.accRole != (i32)UX_ROLE_AUTO || v.accHint != (u8*)0 ||
                        v.accValue != (u8*)0 || (accAll && control && v.accessibilityText() != (u8*)0)))
            {
            UXRect f = v.absoluteFrame();
            UXAccItem* it = UXAccItem.make(v.accRole, v.accLabel != (u8*)0 ? v.accLabel : titled, (i32)f.x, (i32)f.y, (i32)f.w, (i32)f.h);
            it.node = (i32)v.index;
            it.hint = v.accHint;
            it.value = v.accValue;
            it.roleDescription = v.accRoleDesc;
            it.text = v.accessibilityText();
            it.kind = vk;
            items.add(it);
            }
        if (collect)
            {
            v.accessibilityItems(items);
            }
        if (v.isAccessibilityLive())
            {
            u8* words = v.accessibilityText();
            u8* said = UXWindow.accJoin(words, v.accValue);
            if (said != (u8*)0 && (v.accSpoken == (u8*)0 || !UXStr.same(said, v.accSpoken)))
                {
                v.accSpoken = UXView.accCopy(v.accSpoken, said);
                callback say void(i32 handle, u8* text) = &gDriver.accAnnounce;
                if (say)
                    {
                    say(handle, said);
                    }
                }
            free((pointer)said);
            }
        if (v.accessibilityOwnsChildren())
            {
            return;
            }
        for (u32 i = (u32)0; i < v.subviews.count(); i = i + (u32)1)
            {
            self.accCollect((UXView*)v.subviews.get(i), items, collect);
            }
        }
    void accForget(UXView* v)
        {
        if (v.accSpoken != (u8*)0)
            {
            v.accSpoken = UXView.accCopy(v.accSpoken, (u8*)0);
            }
        for (u32 i = (u32)0; i < v.subviews.count(); i = i + (u32)1)
            {
            self.accForget((UXView*)v.subviews.get(i));
            }
        }
    // "label, value" (either may be missing): a new string, or 0 for none; the caller frees it
    static u8* accJoin(u8* a, u8* b)
        {
        bool ha = a != (u8*)0 && a[0] != (u8)0;
        bool hb = b != (u8*)0 && b[0] != (u8)0;
        if (!ha && !hb)
            {
            return (u8*)0;
            }
        if (!hb)
            {
            return UXStr.dup(a);
            }
        if (!ha)
            {
            return UXStr.dup(b);
            }
        u8* ab = UXStr.append(a, (u8*)", ");
        u8* out = UXStr.append(ab, b);
        free((pointer)ab);
        return out;
        }


    // Raise this window to the front and give it focus (a Windows-menu pick).
    void orderFront(void)
        {
        if (handle != (i32)0)
            {
            gDriver.windowOrderFront(handle);
            }
        }
    // ---- minimising and zooming ----------------------------------------------
    // Into the Dock or taskbar (miniaturised on macOS, minimised on Windows and Linux).  On the web, iOS
    // and Android, where a window is the app's page or screen, these only record the state, which
    // isMinimized and isZoomed then report.
    void minimize(void)
        {
        self.setWindowState((i32)1);
        }
    // Zoom (maximise) the window, or put a zoomed one back to its size: the window's zoom box.
    void zoom(void)
        {
        self.setWindowState(self.isZoomed() ? (i32)0 : (i32)2);
        }
    // Back to its ordinary size and on the screen, from minimised or zoomed.
    void restore(void)
        {
        self.setWindowState((i32)0);
        }
    bool isMinimized(void)
        {
        return self.windowState() == (i32)1;
        }
    bool isZoomed(void)
        {
        return self.windowState() == (i32)2;
        }
    void setWindowState(i32 state)
        {
        if (handle == (i32)0)
            {
            return;
            }
        askedState = state;
        callback f void(i32 h, i32 st) = &gDriver.windowSetState;
        if (f)
            {
            f(handle, state);
            }
        }
    i32 windowState(void)
        {
        if (handle == (i32)0)
            {
            return (i32)0;
            }
        callback f i32(i32 h) = &gDriver.windowState;
        if (f)
            {
            return f(handle);
            }
        return askedState;
        }
    // ---- full screen ------------------------------------------------------------
    // The window takes the whole screen: macOS's own full-screen space, a borderless window the size of its
    // monitor on Windows, GTK's fullscreen, the page's full screen on the web (where a browser allows it
    // only from a click's or key's handler, as a menu item's is).  On iOS and Android, and anywhere
    // without full screen (canFullScreen), it only records the state, which isFullScreen reports.
    // Keep the window out of pictures of the screen: screenshots, the system's pictures of recent apps,
    // and screens that are shared or recorded (a page showing a recovery phrase or a key).  On macOS it is
    // left out of screenshots and shared screens (NSWindow.sharingType); on Windows out of both
    // (SetWindowDisplayAffinity, black where Windows is older than 10 version 2004); on Android the app
    // takes no screenshots and shows nothing in recent apps or on a shared screen while such a window is
    // open (FLAG_SECURE); on iOS the window is covered while the app is not in front, which is when the
    // system takes its picture (a screenshot or a recording can't be refused there).  GTK and the web
    // have nothing for it.  Answers whether the platform does it; may be called before the window opens.
    // On macOS a window that has been on screen while private stays private until it closes: making it
    // public again then answers false, and isPrivate stays true.
    bool setPrivate(bool on)
        {
        callback f i32(i32 h, i32 o) = &gDriver.windowSetPrivate;
        if (!f)
            {
            askedPrivate = on;
            return false;
            }
        if (handle == (i32)0)
            {
            askedPrivate = on;
            return true; // applied when it opens
            }
        bool done = f(handle, on ? (i32)1 : (i32)0) != (i32)0;
        if (done)
            {
            askedPrivate = on;
            }
        return done; // false, still private: macOS keeps a window out of pictures once it was shown so
        }
    bool isPrivate(void)
        {
        return askedPrivate;
        }
    void applyPrivate(void)
        {
        callback f i32(i32 h, i32 o) = &gDriver.windowSetPrivate;
        if (askedPrivate && f)
            {
            f(handle, (i32)1);
            }
        }

    void setFullScreen(bool on)
        {
        if (handle == (i32)0)
            {
            return;
            }
        askedFullScreen = on;
        callback f void(i32 h, i32 o) = &gDriver.windowSetFullScreen;
        if (f)
            {
            f(handle, on ? (i32)1 : (i32)0);
            }
        }
    void toggleFullScreen(void)
        {
        self.setFullScreen(!self.isFullScreen());
        }
    bool isFullScreen(void)
        {
        if (handle == (i32)0)
            {
            return false;
            }
        callback f i32(i32 h) = &gDriver.windowFullScreen;
        if (f)
            {
            return f(handle) != (i32)0;
            }
        return askedFullScreen;
        }
    // Whether this platform has full screen at all (the "fullscreen" menu role is dimmed where not).
    static bool canFullScreen(void)
        {
        callback f void(i32 h, i32 o) = &gDriver.windowSetFullScreen;
        return f ? true : false;
        }

    // ---- the toolbar shown or hidden ----------------------------------------------------
    // The window's toolbar: the first UXToolbar in its content that is window chrome (not an inline
    // bar), or nil.
    UXView* toolbarView(void)
        {
        return contentView != (UXView*)0 ? UXWindow.findToolbar(contentView) : (UXView*)0;
        }
    static UXView* findToolbar(UXView* v)
        {
        if (v.kind() == UXKindToolbar)
            {
            return v;
            }
        if (v.subviews != (Array*)0)
            {
            for (u32 i = (u32)0; i < v.subviews.count(); i = i + (u32)1)
                {
                UXView* f = UXWindow.findToolbar((UXView*)v.subviews.get(i));
                if (f != (UXView*)0)
                    {
                    return f;
                    }
                }
            }
        return (UXView*)0;
        }
    // Show or hide the window's toolbar (View > Show Toolbar / Hide Toolbar).  macOS's toolbar is in the
    // title bar, which shows or hides it; elsewhere the toolbar is a view in the content, which is
    // hidden, and the views below it move up into its room (those that stretch with the window grow by
    // it), and back when it shows.  With the toolbar's autosave name set, the choice is saved there too.
    void setToolbarVisible(bool on)
        {
        UXView* tb = self.toolbarView();
        callback c i32(i32 h, i32 o) = &gDriver.windowSetToolbarVisible;
        bool chrome = c && handle != (i32)0 && c(handle, on ? (i32)1 : (i32)0) != (i32)0;
        if (!chrome && tb != (UXView*)0 && tb.isHidden() == on)
            {
            UXView* sup = tb.superview;
            UXRect tf = tb.frame();
            i32 room = on ? toolbarFreed : (i32)tf.h;
            tb.setHidden(!on);
            if (sup != (UXView*)0 && sup.subviews != (Array*)0 && room > (i32)0)
                {
                i32 edge = (i32)tf.y + (i32)tf.h; // what was below the toolbar
                i32 d = on ? room : -room;
                for (u32 i = (u32)0; i < sup.subviews.count(); i = i + (u32)1)
                    {
                    UXView* v = (UXView*)sup.subviews.get(i);
                    if (v == tb)
                        {
                        continue;
                        }
                    UXRect f = v.frame();
                    if ((i32)f.y < (on ? edge - room : edge)) // (shown again: they were moved up by room)
                        {
                        continue; // beside or above the toolbar
                        }
                    bool grows = (v.autoresizeMask & (i32)UX_FLEX_HEIGHT) != (i32)0;
                    f.y = (i32)((i32)f.y + d);
                    if (grows)
                        {
                        f.h = (i32)((i32)f.h - d);
                        }
                    v.setFrame(f);
                    }
                }
            toolbarFreed = on ? (i32)0 : room;
            if (contentView != (UXView*)0)
                {
                contentView.setNeedsDisplay();
                }
            }
        if (tb != (UXView*)0 && gUXToolbarSaveShown)
            {
            gUXToolbarSaveShown(tb, on);
            }
        }
    bool isToolbarVisible(void)
        {
        callback c i32(i32 h) = &gDriver.windowToolbarVisible;
        if (c && handle != (i32)0)
            {
            i32 v = c(handle);
            if (v >= (i32)0)
                {
                return v != (i32)0;
                }
            }
        UXView* tb = self.toolbarView();
        return tb != (UXView*)0 && !tb.isHidden();
        }
    // Whether the window has a toolbar to show or hide (the "toggleToolbar" menu role is dimmed when not).
    bool hasToolbar(void)
        {
        callback c i32(i32 h) = &gDriver.windowToolbarVisible;
        if (c && handle != (i32)0 && c(handle) >= (i32)0)
            {
            return true;
            }
        return self.toolbarView() != (UXView*)0;
        }
    // The toolbar's saved visibility (its autosave), applied once, when the window first draws it.
    void restoreToolbarVisible(void)
        {
        if (toolbarRestored || !gUXToolbarSavedShown)
            {
            return;
            }
        UXView* tb = self.toolbarView();
        if (tb == (UXView*)0)
            {
            return;
            }
        toolbarRestored = true;
        i32 saved = gUXToolbarSavedShown(tb);
        if (saved == (i32)0)
            {
            self.setToolbarVisible(false);
            }
        }

    // false once close() ran (native window destroyed).  A hidden window is still open.
    bool isOpen(void)
        {
        return handle != (i32)0;
        }

    // ---- hiding --------------------------------------------------------------
    // A window that hides when its user closes it keeps everything it holds: its views, their state
    // and the first responder.  The app shows it again with show() (from the Dock, a status item or
    // a menu) and closes it for good with close().  An app that keeps running with no window open
    // (UXApplication.setQuitsWhenLastWindowCloses(false)) hides its main window this way.
    void setHidesOnClose(bool on)
        {
        hidesOnClose = on;
        }
    bool hidesWhenClosed(void)
        {
        return hidesOnClose;
        }
    // Off the screen, with everything kept.  A hidden window still counts as open: hiding never ends
    // the app.  On iOS and Android, where a window is the app's screen, it only records the state.
    void hide(void)
        {
        if (handle == (i32)0 || hiddenByApp)
            {
            return;
            }
        hiddenByApp = true;
        callback f void(i32 h, bool on) = &gDriver.windowSetVisible;
        if (f)
            {
            f(handle, false);
            }
        }
    // Back where it was, at its size, with its views and first responder, in front and key.
    void show(void)
        {
        if (handle == (i32)0)
            {
            return;
            }
        bool was = hiddenByApp;
        hiddenByApp = false;
        callback f void(i32 h, bool on) = &gDriver.windowSetVisible;
        if (was && f)
            {
            f(handle, true);
            }
        gDriver.windowOrderFront(handle);
        self.displayAll();
        }
    bool isVisible(void)
        {
        return handle != (i32)0 && !hiddenByApp;
        }
    // The user asked to close it (the close box, Cmd-W): ask onShouldClose, then hide or close.
    // Returns true when the window was closed for good.
    bool userClose(void)
        {
        if (onShouldClose && !onShouldClose(self))
            {
            return false;
            }
        if (hidesOnClose)
            {
            self.hide();
            return false;
            }
        return true;
        }

    // ---- teardown ------------------------------------------------------------
    // Release the native window through the driver (on GEM: wind_close drops the window +
    // surface, wind_delete frees the handle slot, and the native-object counter drops).
    // UXWindow owns the "is it still open?" question — handle is zeroed after destroy, so a
    // second close (or dealloc after an explicit close) no-ops.
    void close(void)
        {
        if (handle == (i32)0)
            {
            return;
            }
        // what belongs to the window hears first, while it is still there (a choice sheet at one of its views)
        NotificationCenter.shared().post(String.withCString(UXWindowWillCloseNotification), (Object*)self);
        gDriver.windowDestroy(handle);
        handle = (i32)0;
        tree.winHandle = (i32)0; // the surface a GL view realized is gone with the window
        if (sheetParent != (UXWindow*)0)
            {
            if (onSheetClose)
                {
                onSheetClose(self);
                }
            }
        }

    // A window dropped without an explicit close must still release its native object — the
    // front object owning a native one is exactly the leak §10's gate guards against.  Just
    // close(): xtc's dealloc is non-re-entrant (the runtime bumps the refcount to a sentinel
    // for the duration of dealloc — COMPILER-THREAD.md #3, Task #622), so a self-dispatch here
    // whose callee makes an opaque call can't cycle the count to 0 and re-enter.
    void dealloc(void)
        {
        self.close();
        }

    // ---- the first responder -------------------------------------------------
    // The window owns it, not the view — a view must not know what a window is (that
    // import would be a cycle), and "who has the keyboard" is a per-window fact.
    //
    // The old responder may REFUSE to resign (a field with invalid contents), in which
    // case focus does not move.  That is the whole reason resignFirstResponder returns
    // a bool rather than being a notification.
    bool makeFirstResponder(UXResponder* r)
        {
        // a composite given the keyboard passes it to its editing part (keyFocusTarget)
        UXView* rv = (UXView* ?)(Object*)r;
        if (rv != (UXView*)0)
            {
            UXView* kt = rv.keyFocusTarget();
            if (kt != (UXView*)0 && kt != rv && kt.canBecomeKeyView())
                {
                r = (UXResponder*)kt;
                }
            }
        if (firstResponder == r)
            {
            return true;
            }
        UXResponder* was = firstResponder;
        if (firstResponder != (UXResponder*)0)
            {
            if (!firstResponder.resignFirstResponder())
                {
                return false;
                }
            }
        firstResponder = r;
        bool took = true;
        if (gUXEditStateFn)
            {
            gUXEditStateFn(); // the Edit items follow what has the keyboard
            }
        if (r != (UXResponder*)0)
            {
            took = r.becomeFirstResponder();
            // a drawn view that took the keyboard: the platform's own focus follows (AppKit's Tab loop); a
            // native view has given it to its own control already (becomeFirstResponder)
            UXView* fv = (UXView* ?)(Object*)r;
            if (took && fv != (UXView*)0 && fv.owner == tree && handle != (i32)0 && gDriver != (UXViewDriver*)0 &&
                !fv.keyboardIsNative())
                {
                callback f void(i32 handle, i32 node) = &gDriver.viewTookFocus;
                if (f)
                    {
                    f(handle, (i32)fv.index);
                    }
                }
            }
        self.keyboardMoved(was, r);
        return took;
        }

    // The platform moved its own keyboard focus onto v's control (a click or Tab into a native text
    // field): the first responder follows, so the window and the views above it know where the keys
    // are.  The platform has already ended the old field's editing, so a native field is not told to
    // resign again; a drawn view that had the keyboard is.  Nothing refuses: the platform has moved.
    void platformFocused(UXView* v)
        {
        if (v == (UXView*)0 || firstResponder == (UXResponder*)v || v.owner != tree)
            {
            return;
            }
        UXResponder* was = firstResponder;
        UXTextField* wf = (UXTextField* ?)(Object*)was;
        if (was != (UXResponder*)0 && (wf == (UXTextField*)0 || wf.editor == (pointer)0))
            {
            was.resignFirstResponder();
            }
        firstResponder = (UXResponder*)v;
        if (gUXEditStateFn)
            {
            gUXEditStateFn();
            }
        self.keyboardMoved(was, (UXResponder*)v);
        }

    // The first responder went from was to now: each view holding either (the responder itself and
    // its superviews) hears keyboardMovedWithin once, those holding only the old one first.
    void keyboardMoved(UXResponder* was, UXResponder* now)
        {
        UXView* nv = (UXView* ?)(Object*)now;
        for (UXView* a = (UXView* ?)(Object*)was; a != (UXView*)0; a = a.superview)
            {
            if (!UXWindow.viewHolds(a, nv))
                {
                a.keyboardMovedWithin(now);
                }
            }
        for (UXView* a = nv; a != (UXView*)0; a = a.superview)
            {
            a.keyboardMovedWithin(now);
            }
        }
    // a is v or one of its superviews
    static bool viewHolds(UXView* a, UXView* v)
        {
        for (UXView* p = v; p != (UXView*)0; p = p.superview)
            {
            if (p == a)
                {
                return true;
                }
            }
        return false;
        }

    // An Edit menu command offered to this window's chain: its first responder up, then the window and
    // the application (perform it, or only ask whether it would be taken).
    bool editRole(u8* role, bool perform)
        {
        return UXResponder.editRoleFrom(firstResponder != (UXResponder*)0 ? firstResponder : (UXResponder*)self, role, perform);
        }

    // ---- keyboard navigation (§5) --------------------------------------------
    // The default button is app-declared (a ROLE, not a position) — Return fires it.
    void setDefaultButton(UXControl* b)
        {
        defaultButton = b;
        }

    // Move focus to the next focusable view, wrapping; reversed for Shift-Tab.  Tree
    // order IS tab order: the app builds the tree in the order it wants traversed, and
    // canBecomeKeyView() decides who is a stop: a field is, a label is not, and neither is a
    // field that is disabled, hidden, or inside a hidden view.  When none is, focus stays.
    void moveFocus(bool forward)
        {
        // the views in tree order: the content view's subviews, each followed by its own, as they are now
        // (a view removed from the window is not among them, though its slot in the tree's table stays)
        Array* order = new Array();
        if (contentView != (UXView*)0 && (contentView.subviews.count() > (u16)0 || tree.length() <= (u32)1))
            {
            UXWindow.keyOrder(contentView, order);
            }
        else
            {
            // a tree from a resource, whose views are bound to its objects without superviews: its
            // objects' order, which is its tree order
            for (u32 i = (u32)0; i < tree.length(); i = i + (u32)1)
                {
                Object* o = tree.viewAt(i);
                if (o != (Object*)0)
                    {
                    order.add(o);
                    }
                }
            }
        u32 n = order.count();
        if (n == (u32)0)
            {
            return;
            }
        i32 cur = (i32)-1;
        if (firstResponder != (UXResponder*)0)
            {
            for (u32 i = (u32)0; i < n; i = i + (u32)1)
                {
                if ((Object*)firstResponder == order.get(i))
                    {
                    cur = (i32)i;
                    break;
                    }
                }
            }
        // the keyboard in a view no longer in the window: on from where that view's slot was
        if (cur < (i32)0)
            {
            UXView* gone = (UXView* ?)(Object*)firstResponder;
            if (gone != (UXView*)0 && gone.owner == tree)
                {
                for (u32 i = (u32)0; i < n; i = i + (u32)1)
                    {
                    if (((UXView*)order.get(i)).index > gone.index)
                        {
                        cur = forward ? (i32)i - (i32)1 : (i32)i;
                        break;
                        }
                    }
                if (cur < (i32)0)
                    {
                    cur = forward ? (i32)n - (i32)1 : (i32)n;
                    }
                }
            }
        i32 step = forward ? (i32)1 : (i32)-1;
        i32 idx = cur;
        for (u32 k = (u32)0; k < n; k = k + (u32)1)
            {
            idx = idx + step;
            if (idx < (i32)0)
                {
                idx = (i32)n - (i32)1;
                }
            if (idx >= (i32)n)
                {
                idx = (i32)0;
                }
            UXView* v = (UXView* ?)order.get((u32)idx);
            if (v != (UXView*)0 && v.canBecomeKeyView())
                {
                self.makeFirstResponder(v);
                return;
                }
            }
        }

    // Tab from v, which has the platform's keyboard though the window may not have heard (a native text
    // view clicked into): the window's first responder is v first, then the keyboard moves on.
    void moveFocusFrom(UXView* v, bool forward)
        {
        if (v != (UXView*)0 && v.owner == tree && firstResponder != (UXResponder*)v)
            {
            self.platformFocused(v);
            }
        self.moveFocus(forward);
        }

    // A view in this window was hidden or disabled.  If the keyboard was in it, or in a view under
    // it, the keyboard moves on to the next view that can take it, as Tab would, or to none when no
    // view can, so typing never goes into a field the user cannot see or use.
    void keyViewGone(UXView* v)
        {
        UXView* fr = (UXView* ?)(Object*)firstResponder;
        if (v == (UXView*)0 || fr == (UXView*)0 || !UXWindow.viewHolds(v, fr) || fr.canBecomeKeyView())
            {
            return;
            }
        self.moveFocus(true);
        if (firstResponder == (UXResponder*)fr)
            {
            self.makeFirstResponder((UXResponder*)0);
            }
        }

    // v and the views under it, in tree order (depth first), onto out.
    static void keyOrder(UXView* v, Array* out)
        {
        out.add((Object*)v);
        for (u32 i = (u32)0; i < v.subviews.count(); i = i + (u32)1)
            {
            UXView* s = (UXView* ?)v.subviews.get(i);
            if (s != (UXView*)0)
                {
                UXWindow.keyOrder(s, out);
                }
            }
        }

    // Keys that climbed the chain unconsumed land here: Tab traverses focus, Return fires
    // the default button, everything else climbs on to the application.
    void keyDown(UXEvent* e)
        {
        u16 ch = e.key & (u16)UX_KEY_ASCII;
        if (ch == (u16)UX_KEY_TAB)
            {
            self.moveFocus((e.modifiers & (u16)UX_MOD_SHIFT) == (u16)0);
            return;
            }
        if (ch == (u16)UX_KEY_RETURN && defaultButton != (UXControl*)0)
            {
            defaultButton.fire();
            return;
            }
        super.keyDown(e);
        }

    // A key arrived for this window.  The input filter first (setInputFilter), then the first
    // responder gets first refusal; if there is none, or it does not consume it, the chain carries it
    // up to the window and then the application.
    void dispatchKey(UXEvent* e)
        {
        if (self.inputFiltered(e))
            {
            return;
            }
        self.routeKey(e);
        }
    // The key's way through the window, after the input filter: UXApplication.dispatchEvent offers a
    // key down to the filter (and the menu shortcuts) itself and then calls this.
    void routeKey(UXEvent* e)
        {
        if (firstResponder != (UXResponder*)0)
            {
            if (!firstResponder.keyPreview(e))
                {
                firstResponder.keyDown(e);
                }
            return;
            }
        self.keyDown(e);
        }
    void dispatchKeyUp(UXEvent* e)
        {
        if (self.inputFiltered(e))
            {
            return;
            }
        if (firstResponder != (UXResponder*)0)
            {
            firstResponder.keyUp(e);
            return;
            }
        self.keyUp(e);
        }

    // A click landed in this window: let the AES find what was hit, then send it
    // into the responder chain.
    // The view under the event's point, which is in the window's content as it shows on screen.
    // Where the point is over a scroll view whose NATIVE container owns the offset (hitScrollOffset),
    // the document under it has not moved in the tree, so the document is hit-tested again at the
    // point plus the offset, and the event is given those coordinates -- for each such scroll view
    // the point is in, outermost first.  So a view in a scrolled document sees the same point on
    // every backend, drawn or native, from a real event or a synthetic one.
    i32 hitScrolled(UXEvent* e)
        {
        i32 start = (i32)0;
        i32 hit = tree.hitTest(e.x, e.y);
        for (i32 depth = (i32)0; depth < (i32)8 && hit >= (i32)0; depth = depth + (i32)1)
            {
            // the outermost scroll view between the hit and where this pass started
            UXView* outer = (UXView*)0;
            UXView* v = (UXView* ?)tree.viewAt((u32)hit);
            while (v != (UXView*)0 && (i32)v.index != start)
                {
                if (v.hitScrollDoc() >= (i32)0)
                    {
                    outer = v;
                    }
                v = v.superview;
                }
            if (outer == (UXView*)0)
                {
                return hit;
                }
            i32 off = outer.hitScrollOffset();
            if (!outer.hitScrollContains(e.x, e.y))
                {
                return hit; // on the scroll view but not its document (its bar, its header)
                }
            if (off == (i32)0)
                {
                start = outer.hitScrollDoc(); // not scrolled: look further in, from its document
                continue;
                }
            // treeHitTest measures from the start node's parent, as if that sat at the origin
            UXView* dv = (UXView* ?)tree.viewAt((u32)outer.hitScrollDoc());
            UXRect pa = dv != (UXView*)0 && dv.superview != (UXView*)0 ? dv.superview.absoluteFrame() : UXGeom.zero();
            i32 again = gDriver.treeHitTest(tree.objects(), outer.hitScrollDoc(), (i32)e.x - (i32)pa.x, (i32)e.y + off - (i32)pa.y);
            e.y = (i32)((i32)e.y + off);
            start = outer.hitScrollDoc();
            if (again < (i32)0)
                {
                return hit;
                }
            hit = again;
            }
        return hit;
        }

    // ---- drops ---------------------------------------------------------------------------------------
    // The view that would take a drag at window point (x, y): the view under it, or the nearest view
    // holding it that answers dropUpdated with an operation.  Its point in its own coordinates in lx, ly,
    // the operation (masked to what the drag allows) in op.  0 when no view would take it.
    UXView* dropTargetAt(UXDragSession* s, i32 x, i32 y, i32* lx, i32* ly, i32* op)
        {
        op[0] = (i32)UX_DRAG_NONE;
        UXEvent* e = new UXEvent();
        e.x = (i32)x;
        e.y = (i32)y;
        i32 hit = self.hitScrolled(e);
        UXView* v = hit >= (i32)0 ? (UXView* ?)tree.viewAt((u32)hit) : (UXView*)0;
        while (v != (UXView*)0)
            {
            UXRect af = v.absoluteFrame();
            i32 px = (i32)e.x - (i32)af.x;
            i32 py = (i32)e.y - (i32)af.y;
            i32 o = v.dropUpdated(s, px, py) & s.allowedOps;
            if (o != (i32)UX_DRAG_NONE)
                {
                lx[0] = px;
                ly[0] = py;
                op[0] = o;
                return v;
                }
            v = v.superview;
            }
        return (UXView*)0;
        }
    // A drag is over the window at (x, y) of its content: the operation the view under it would do, or
    // UX_DRAG_NONE when no view would take it (the application's own handlers may).  The view it was
    // over before is told it left.
    i32 dragOver(UXDragSession* s, i32 x, i32 y)
        {
        s.windowX = x;
        s.windowY = y;
        i32 lx = (i32)0;
        i32 ly = (i32)0;
        i32 op = (i32)UX_DRAG_NONE;
        UXView* v = self.dropTargetAt(s, x, y, &lx, &ly, &op);
        if (dropView != (UXView*)0 && dropView != v)
            {
            dropView.dropExited(s);
            }
        dropView = v;
        s.operation = op;
        return op;
        }
    // The drag left the window, or was let go somewhere else.
    void dragLeft(UXDragSession* s)
        {
        if (dropView != (UXView*)0)
            {
            dropView.dropExited(s);
            }
        dropView = (UXView*)0;
        }
    // The drag was let go at (x, y): delivered to the view that would take it there.  Whether one did.
    bool dragDrop(UXDragSession* s, i32 x, i32 y)
        {
        s.windowX = x;
        s.windowY = y;
        i32 lx = (i32)0;
        i32 ly = (i32)0;
        i32 op = (i32)UX_DRAG_NONE;
        UXView* v = self.dropTargetAt(s, x, y, &lx, &ly, &op);
        if (dropView != (UXView*)0 && dropView != v)
            {
            dropView.dropExited(s);
            }
        dropView = (UXView*)0;
        if (v == (UXView*)0)
            {
            return false;
            }
        s.operation = op;
        bool took = v.dropPerform(s, lx, ly);
        v.dropExited(s); // whatever it showed while the drag was over it goes
        return took;
        }

    // ---- testing: a press that is followed as a person's would be ----
    // A press made with dispatchMouse has no pointer behind it, so a view that follows it (trackMouse,
    // a row drag, beginDrag or dragFromPress, a slider or a split divider) sees it let go at once.  For a
    // test that wants the whole drag, script the pointer's path first, then make the press:
    //
    //     win.scriptDragTo(120, 40);        // moves, in this window's content coordinates
    //     win.scriptDragTo(180, 60);
    //     win.scriptDragHold();             // optional: held still past the view's holdDelay
    //     win.scriptDragRelease(200, 64);   // moves there (if it is not there already) and lets go
    //     win.dispatchMouse(press);         // the press, and the drag it starts, run to the release
    //
    // The view gets mouseDown, then mouseDragged for each move (and mouseHeld for a hold), then mouseUp,
    // all inside dispatchMouse, as on a desktop.  Do not follow it with dispatchMouseUp: the release is
    // part of the path.  The path lasts for one press: dispatchMouse clears whatever is left of it.
    // On the touch backends, where a drag arrives as events, send dispatchMouseDragged and
    // dispatchMouseUp instead.
    void scriptDragTo(i32 x, i32 y)
        {
        uxScriptAdd((u8)UX_SCRIPT_MOVE, x, y);
        }
    void scriptDragHold(void)
        {
        uxScriptAdd((u8)UX_SCRIPT_HOLD, (i32)0, (i32)0);
        }
    // Let go at (x, y).  If the path has moved, the pointer moves to (x, y) first unless its last move was
    // there already, so the view sees it arrive (a desktop reports the release where the pointer last
    // moved to).  A path with no moves (a press held still, say) lets go where it was pressed.
    void scriptDragRelease(i32 x, i32 y)
        {
        i32 last = gUXScriptCount - (i32)1;
        while (last >= (i32)0 && gUXScriptKind[last] != (u8)UX_SCRIPT_MOVE)
            {
            last = last - (i32)1;
            }
        if (last >= (i32)0 && (gUXScriptX[last] != x || gUXScriptY[last] != y))
            {
            uxScriptAdd((u8)UX_SCRIPT_MOVE, x, y);
            }
        uxScriptAdd((u8)UX_SCRIPT_RELEASE, x, y);
        }
    // The modifier keys held through the scripted path (UX_MOD_*), as gUXModifiers reports them at each step.
    void scriptDragModifiers(u16 mods)
        {
        gUXScriptMods = mods;
        }
    // The whole thing in one call: the press, then `steps` moves in a straight line to (toX, toY), let
    // go there.
    void dispatchDrag(UXEvent* press, i32 toX, i32 toY, i32 steps)
        {
        i32 n = steps > (i32)0 ? steps : (i32)1;
        for (i32 i = (i32)1; i <= n; i = i + (i32)1)
            {
            self.scriptDragTo((i32)press.x + (toX - (i32)press.x) * i / n, (i32)press.y + (toY - (i32)press.y) * i / n);
            }
        self.scriptDragRelease(toX, toY);
        self.dispatchMouse(press);
        }

    void dispatchMouse(UXEvent* e)
        {
        if (self.inputFiltered(e))
            {
            return;
            }
        self.pressAt(e);
        uxScriptClear(); // a scripted path lasts for one press
        }
    void pressAt(UXEvent* e)
        {
        i32 y0 = (i32)e.y;
        i32 x0 = (i32)e.x;
        i32 hit = self.hitScrolled(e);
        if (hit < (i32)0)
            {
            return;
            }
        Object* o = tree.viewAt((u32)hit);
        UXView* v = (UXView* ?)o;
        if (v == (UXView*)0)
            {
            return;
            }

        // Clicking something that wants the keyboard gives it the keyboard.  The WINDOW
        // does this, not the view, so UXView stays ignorant of windows.  A composite's own drawn
        // area hands the press's keyboard to its editing part (keyFocusTargetAt).
        UXRect va = v.absoluteFrame();
        UXView* kt = v.keyFocusTargetAt((i32)e.x - (i32)va.x, (i32)e.y - (i32)va.y);
        if (kt != (UXView*)0 && kt.canBecomeKeyView())
            {
            self.makeFirstResponder(kt);
            }

        mouseGrab = v;
        grabDX = (i32)e.x - x0;
        grabDY = (i32)e.y - y0;
        tree.pressX = (i32)e.x;
        tree.pressY = (i32)e.y;
        gUXDragDX = grabDX; // a modal drag (trackDragStep) inside mouseDown is measured the same way
        gUXDragDY = grabDY;
        gUXPressLive = true;
        v.mouseDown(e); // climbs the chain if unhandled
        gUXPressLive = false;
        gUXDragDX = (i32)0;
        gUXDragDY = (i32)0;
        self.timeHold(v, e);
        }
    // A touch backend delivers a press's moves and release as events, so a long press is timed here:
    // a view that asks for one (holdDelay) gets mouseHeld once the finger has stayed within a few
    // pixels for that long, still down.  The desktops time it in trackMouse.
    void timeHold(UXView* v, UXEvent* e)
        {
        holdSerial = holdSerial + (i32)1;
#if UX_WINDOW_HOLD
        if (gDriver == (UXViewDriver*)0 || gDriver.dragTrackingIsModal() || mouseGrab != v)
            {
            return;
            }
        i32 delay = v.holdDelay();
        if (delay <= (i32)0)
            {
            return;
            }
        holdX = (i32)e.x;
        holdY = (i32)e.y;
        i32 serial = holdSerial;
        i32 handle = e.handle;
        UXWindow* me = self;
        RunLoop.main().after((u32)delay, block void(void) { me.holdFired(serial, handle); });
#endif
        }
    void holdFired(i32 serial, i32 handle)
        {
        if (serial != holdSerial || mouseGrab == (UXView*)0)
            {
            return; // it moved, or it was let go
            }
        holdSerial = holdSerial + (i32)1; // once a press
        UXEvent* h = new UXEvent();
        h.kind = (u8)UXEventMouseDragged;
        h.handle = handle;
        h.x = (i32)holdX;
        h.y = (i32)holdY;
        mouseGrab.mouseHeld(h);
        }

    // A held press moving, and its release (touch backends): to the view that took the press, not
    // to whatever is under the finger now -- a drag that leaves its view still belongs to it.
    void dispatchMouseDragged(UXEvent* e)
        {
        if (self.inputFiltered(e))
            {
            return;
            }
        if (mouseGrab != (UXView*)0)
            {
            e.x = (i32)((i32)e.x + grabDX);
            e.y = (i32)((i32)e.y + grabDY);
            i32 dx = (i32)e.x - holdX;
            i32 dy = (i32)e.y - holdY;
            if (dx > (i32)UX_TOUCH_HOLD_SLOP || -dx > (i32)UX_TOUCH_HOLD_SLOP || dy > (i32)UX_TOUCH_HOLD_SLOP || -dy > (i32)UX_TOUCH_HOLD_SLOP)
                {
                holdSerial = holdSerial + (i32)1; // it moved: not a long press
                }
            mouseGrab.mouseDragged(e);
            }
        }
    void dispatchMouseUp(UXEvent* e)
        {
        if (self.inputFiltered(e))
            {
            return;
            }
        UXView* g = mouseGrab;
        mouseGrab = (UXView*)0;
        holdSerial = holdSerial + (i32)1; // let go: no long press
        if (g != (UXView*)0)
            {
            e.x = (i32)((i32)e.x + grabDX);
            e.y = (i32)((i32)e.y + grabDY);
            g.mouseUp(e);
            }
        grabDX = (i32)0;
        grabDY = (i32)0;
        }

    // A wheel notch over the window: hit-test the point and hand it to that view; it climbs the
    // responder chain to the first thing that scrolls (a table).  No focus needed — the wheel acts
    // on what the pointer is over, which is exactly what gemd forwarded (the window under the cursor).
    void dispatchWheel(UXEvent* e)
        {
        if (self.inputFiltered(e))
            {
            return;
            }
        i32 hit = self.hitScrolled(e);
        if (hit < (i32)0)
            {
            return;
            }
        UXView* v = (UXView* ?)tree.viewAt((u32)hit);
        if (v == (UXView*)0)
            {
            return;
            }
        v.scrollWheel(e);
        }
    // A pinch: to the view under the pointer, like the wheel.
    void dispatchMagnify(UXEvent* e)
        {
        if (self.inputFiltered(e))
            {
            return;
            }
        i32 hit = self.hitScrolled(e);
        if (hit < (i32)0)
            {
            return;
            }
        UXView* v = (UXView* ?)tree.viewAt((u32)hit);
        if (v != (UXView*)0)
            {
            v.magnify(e);
            }
        }
    // Pointer movement: hit-test the point and hand it to that view, exactly as the wheel does —
    // hover acts on what the pointer is OVER, and no focus changes.
    void dispatchMouseMoved(UXEvent* e)
        {
        if (self.inputFiltered(e))
            {
            return;
            }
        i32 hit = self.hitScrolled(e);
        UXView* v = hit >= (i32)0 ? (UXView* ?)tree.viewAt((u32)hit) : (UXView*)0;
        if (hoverView != (UXView*)0 && hoverView != v)
            {
            UXView* was = hoverView;
            hoverView = (UXView*)0;
            was.mouseExited(e);
            }
        if (v == (UXView*)0)
            {
            return;
            }
        hoverView = v;
        v.mouseMoved(e);
        }
    // The secondary button: like a click, it gives the window the keyboard and acts on what is
    // under the pointer.
    // The right and the middle button: the view under the point gets rightMouseDown / otherMouseDown,
    // and may follow the drag with trackMouse, measured as a left press's is.
    void dispatchRightMouse(UXEvent* e)
        {
        self.dispatchOtherPress(e, true);
        }
    void dispatchOtherMouse(UXEvent* e)
        {
        self.dispatchOtherPress(e, false);
        }
    void dispatchOtherPress(UXEvent* e, bool right)
        {
        if (self.inputFiltered(e))
            {
            return;
            }
        i32 x0 = (i32)e.x;
        i32 y0 = (i32)e.y;
        i32 hit = self.hitScrolled(e);
        if (hit < (i32)0)
            {
            return;
            }
        UXView* v = (UXView* ?)tree.viewAt((u32)hit);
        if (v == (UXView*)0)
            {
            return;
            }
        gUXDragDX = (i32)e.x - x0;
        gUXDragDY = (i32)e.y - y0;
        gUXPressLive = true;
        if (right)
            {
            v.rightMouseDown(e);
            }
        else
            {
            v.otherMouseDown(e);
            }
        gUXPressLive = false;
        gUXDragDX = (i32)0;
        gUXDragDY = (i32)0;
        }
    }

// Read words out now, as the platform's screen reader does for an announcement ("Message sent").
class UXAccessibility
    {
    static void announce(u8* text)
        {
        callback say void(i32 handle, u8* text) = &gDriver.accAnnounce;
        if (say && text != (u8*)0)
            {
            say((i32)0, text);
            }
        }
    // Whether the system asks apps to keep motion to a minimum: macOS's and iOS's Reduce Motion,
    // Windows' "Show animations" off, GTK's animations off, the browser's prefers-reduced-motion,
    // Android's animator duration scale 0.  false where the platform has no such setting.  A view
    // that animates on its own shows a still picture instead when it is true, and listens for
    // UXReducedMotionDidChangeNotification to follow a change.  Cheap: the answer is kept between
    // changes.
    static bool prefersReducedMotion(void)
        {
        if (!gUXMotionKnown && (gDriver != (UXViewDriver*)0 || gUXMotionOverride != (i32)0))
            {
            gUXMotion = uxAskReducedMotion();
            gUXMotionKnown = true;
            }
        return gUXMotion;
        }
    // The app's (or a test's or offscreen tour's) own answer, in place of the system's: 0 the
    // system's (the default), 1 motion allowed, 2 reduced.  The notification is posted if the answer
    // changes.
    static void setReducedMotionOverride(i32 mode)
        {
        gUXMotionOverride = mode == (i32)1 || mode == (i32)2 ? mode : (i32)0;
        UXAccessibility.reducedMotionChanged();
        }
    static i32 reducedMotionOverride(void)
        {
        return gUXMotionOverride;
        }
    // The setting may have changed (a driver's signal, or an override): asked again, and when the
    // answer is new, UXReducedMotionDidChangeNotification is posted with "reduced" in its info.
    static void reducedMotionChanged(void)
        {
        bool now = uxAskReducedMotion();
        if (gUXMotionKnown && now == gUXMotion)
            {
            return;
            }
        gUXMotion = now;
        gUXMotionKnown = true;
        Map* info = new Map();
        info.set(String.withCString((u8*)"reduced"), Number.withBool(now));
        NotificationCenter.shared().post(String.withCString(UXReducedMotionDidChangeNotification), (Object*)0, info);
        }
    }
// The hook a driver's uxReducedMotionChanged reaches (UXApplication sets it as it starts).
void uxReducedMotionRecheck(void)
    {
    UXAccessibility.reducedMotionChanged();
    }
