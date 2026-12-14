// test_toolbar_inline.xc — an inline UXToolbar (setInline) beside a UXFormatBar in a window: it is a
// view UXKit draws, not the window's toolbar; the pointer lights an item and the light goes out when
// the pointer moves on to the format bar (which lights its own button); a press darkens an item and the
// release over it fires the action; and its pictures (renderAt) show the format bar's band, the hover
// and pressed faces in the format bar's colours, and the icons in the format bar's ink.  With
// setDrawsBand(false) the band is gone.
//
// Views need a driver to live in a view tree: the AppKit driver in capture mode (no window shown) on
// macOS, the Win32 driver under Wine on win64, the GTK driver under Xvfb on Linux and the web driver
// under node on wasm32 (run_toolbar_inline.sh).  With UX_SHOT=<dir> it writes the pictures there.
#import <Stdio.xc>
#if ARCH_wasm32
#else
pointer memcpy(pointer dst, pointer src, u64 n); // until the compiler declares it for every build style (#1526)
#endif
#if OS_windows
#import "UXWin32Driver.xc"
#elif ARCH_wasm32
#import "UXWebDriver.xc"
#elif OS_linux
#import "UXGtkDriver.xc"
#else
#import "UXAppKitDriver.xc"
#endif
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXToolbar.xc"
#import "UXFormatBar.xc"
#import "UXPng.xc"
#import "Files.xc"
#import "PlatformCore.xc"

i32 gFails;
i32 gFired;
void ck(bool ok, u8* what)
    {
    Stdio.printf(ok ? "  ok   %s\n" : "  FAIL %s\n", what);
    if (!ok)
        {
        gFails = gFails + (i32)1;
        }
    }

class Clicks : Object
    {
    void clicked(UXControl* c)
        {
        gFired = gFired + (i32)1;
        }
    }

// a pixel's colour, 0xRRGGBB, or -1 outside the picture
i32 rgb(UXImage* im, i32 x, i32 y)
    {
    if (im == (UXImage*)0 || x < (i32)0 || y < (i32)0 || x >= im.w || y >= im.h)
        {
        return (i32)-1;
        }
    return (i32)(im.px[y * im.w + x] & (u32)0xFFFFFF);
    }
bool near(i32 got, i32 want)
    {
    if (got < (i32)0)
        {
        return false;
        }
    for (i32 s = (i32)0; s <= (i32)16; s = s + (i32)8)
        {
        i32 a = (got >> s) & (i32)255;
        i32 b = (want >> s) & (i32)255;
        if ((a > b ? a - b : b - a) > (i32)10)
            {
            return false;
            }
        }
    return true;
    }
// how many pixels in a box are the ink, or near it
i32 inkIn(UXImage* im, i32 x0, i32 y0, i32 w, i32 h, i32 ink)
    {
    i32 n = (i32)0;
    for (i32 y = y0; y < y0 + h; y = y + (i32)1)
        {
        for (i32 x = x0; x < x0 + w; x = x + (i32)1)
            {
            if (near(rgb(im, x, y), ink))
                {
                n = n + (i32)1;
                }
            }
        }
    return n;
    }
void shot(UXImage* im, u8* name)
    {
    String* dir = Platform.env(String.withCString("UX_SHOT"));
    if (dir.byteLength() == (u32)0 || im == (UXImage*)0)
        {
        return;
        }
    String* path = String.withString(dir);
    path.appendCString((u8*)"/");
    path.appendCString(name);
    Files.writeData(path, UXPng.encode(im));
    Stdio.printf("  (wrote %s)\n", path.cString());
    }
UXEvent* at(i32 kind, UXWindow* win, i32 x, i32 y)
    {
    UXEvent* e = new UXEvent();
    e.kind = (u8)kind;
    e.handle = win.handle;
    e.x = (i16)x;
    e.y = (i16)y;
    return e;
    }

void body(void)
    {
    gFails = (i32)0;
    gFired = (i32)0;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.setDriver(gDriver);
    app.running = true;
    gApp = app;
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Inline toolbar", UXGeom.make((i16)0, (i16)0, (i16)560, (i16)120), content);
    app.addWindow(win);

    UXFormatBar* fb = new UXFormatBar();
    fb.setButtons((i32)(UX_FMT_BOLD | UX_FMT_ITALIC | UX_FMT_UNDERLINE));
    i32 fw = fb.preferredWidth();
    content.addSubview(fb, UXGeom.make((i16)0, (i16)10, (i16)fw, (i16)UX_FMT_HEIGHT));
    UXTextView* text = new UXTextView();
    content.addSubview(text, UXGeom.make((i16)0, (i16)50, (i16)300, (i16)60));
    fb.setTarget(text); // a bar with no text view has its buttons off

    UXToolbar* tb = new UXToolbar();
    tb.setInline(true);
    tb.addItem((u8*)"delete", (u8*)"Delete", (i32)1, (i16)60);
    tb.setItemIcon((i32)1, (u8*)"delete");
    tb.addItem((u8*)"archive", (u8*)"Archive", (i32)2, (i16)60);
    tb.setItemIcon((i32)2, (u8*)"archive");
    tb.addSeparator();
    tb.addItem((u8*)"flag", (u8*)"Flag", (i32)3, (i16)60);
    tb.setItemIcon((i32)3, (u8*)"flag");
    tb.addItem((u8*)"later", (u8*)"Later", (i32)4, (i16)60); // no icon: its label
    Clicks* clicks = new Clicks();
    tb.setAction(&clicks.clicked);
    i32 tx = fw + (i32)UX_BAR_GAP;
    i32 tw = tb.inlineWidth();
    content.addSubview(tb, UXGeom.make((i16)tx, (i16)10, (i16)tw, (i16)UX_BAR_HEIGHT));
    win.tree.finalise();
    win.displayAll();

    Stdio.printf("-- a view UXKit draws, the format bar's size\n");
    ck((i32)tb.kind() == (i32)UXKindView, "an inline toolbar is a drawn view, not the window's toolbar");
    ck((i32)tb.frame().h == (i32)UX_FMT_HEIGHT, "...as high as the format bar");
    ck((i32)tb.itemAt((i32)0).w == (i32)UX_FMT_BUTTON, "...its icon buttons as wide as the format bar's");

    Stdio.printf("-- the pointer, through the window\n");
    i32 y = (i32)10 + (i32)UX_BAR_HEIGHT / (i32)2;
    i32 archiveX = tx + (i32)tb.itemAt((i32)1).x + (i32)10;
    win.dispatchMouseMoved(at((i32)UXEventMouseMoved, win, archiveX, y));
    ck(tb.hoveredIndex == (i32)1, "the pointer over Archive lights it");
    UXImage* lit = tb.renderAt(tw, (i32)UX_BAR_HEIGHT);
    shot(lit, (u8*)"toolbar_inline_hover.png");
    win.dispatchMouseMoved(at((i32)UXEventMouseMoved, win, (i32)fb.buttonFor((i32)UX_FMT_CMD_BOLD).x + (i32)10, y));
    ck(tb.hoveredIndex == (i32)-1, "moving on to the format bar puts the toolbar's light out");
    ck(fb.hovered == (i32)0, "...and lights the format bar's Bold");
    win.dispatchMouseMoved(at((i32)UXEventMouseMoved, win, (i32)450, (i32)90));
    ck(fb.hovered == (i32)-1, "moving off the bars puts that out too");

    // Held by hand: the toolbar's own mouseDown and mouseUp.  A press that does not come through the
    // window is not followed by the driver (trackMouse returns at once), so the pressed state can be seen.
    Stdio.printf("-- a press and its release, held by hand\n");
    tb.mouseDown(at((i32)UXEventMouseDown, win, archiveX, y));
    ck(tb.pressedIndex == (i32)1 && gFired == (i32)0, "a press darkens Archive and does not act yet");
    UXImage* down = tb.renderAt(tw, (i32)UX_BAR_HEIGHT);
    tb.mouseUp(at((i32)UXEventMouseUp, win, archiveX, y));
    ck(gFired == (i32)1 && tb.clickedTag() == (i32)2, "the release over it fires the action, with Archive's tag");
    tb.mouseDown(at((i32)UXEventMouseDown, win, archiveX, y));
    tb.mouseUp(at((i32)UXEventMouseUp, win, tx + (i32)tb.itemAt((i32)0).x + (i32)10, y));
    ck(gFired == (i32)1, "released over another item: nothing");
    // Through the window: on the desktops the driver follows the press to its release inside mouseDown
    // (trackMouse), on the touch backends the release arrives as the next event.  Either way, one click.
    Stdio.printf("-- a click, through the window\n");
#if ARCH_wasm32
    // node has no blocking ring for the web driver to follow a press on (the browser's worker does):
    // run_web_toolbar_live.sh clicks the toolbar in headless Chrome with real events instead
    Stdio.printf("  (skipped under node: see run_web_toolbar_live.sh)\n");
#else
    i32 firstX = tx + (i32)tb.itemAt((i32)0).x + (i32)10;
    win.dispatchMouse(at((i32)UXEventMouseDown, win, firstX, y));
    win.dispatchMouseUp(at((i32)UXEventMouseUp, win, firstX, y));
    ck(gFired == (i32)2 && tb.clickedTag() == tb.itemAt((i32)0).tag, "a press and release on the first item fire it once, with its tag");
    ck(tb.pressedIndex == (i32)-1, "...and leave nothing pressed");
#endif

    Stdio.printf("-- the pictures\n");
    win.dispatchMouseMoved(at((i32)UXEventMouseMoved, win, (i32)450, (i32)90));
    UXImage* plain = tb.renderAt(tw, (i32)UX_BAR_HEIGHT);
    UXImage* fpic = fb.renderAt(fw, (i32)UX_FMT_HEIGHT);
    shot(plain, (u8*)"toolbar_inline.png");
    shot(fpic, (u8*)"format_bar.png");
    i32 band = UXBarButton.bandColor();
    i32 ink = UXBarButton.inkColor(true);
    UXToolbarItem* arc = tb.itemAt((i32)1);
    UXToolbarItem* sep = tb.itemAt((i32)2);
    ck(plain != (UXImage*)0 && near(rgb(plain, (i32)arc.x + (i32)2, (i32)3), band), "the toolbar shows the format bar's band");
    ck(fpic != (UXImage*)0 && near(rgb(fpic, fw - (i32)2, (i32)3), band), "...as the format bar does");
    ck(near(rgb(lit, (i32)arc.x + (i32)2, (i32)3), UXBarButton.hoverColor()), "the lit item shows the hover face");
    ck(near(rgb(down, (i32)arc.x + (i32)2, (i32)3), UXBarButton.downColor()), "the pressed item shows the pressed face");
    ck(near(rgb(plain, (i32)sep.x + (i32)sep.w / (i32)2, (i32)UX_BAR_HEIGHT / (i32)2), UXBarButton.lineColor()), "the separator is the format bar's hairline");
    ck(inkIn(plain, (i32)tb.itemAt((i32)0).x, (i32)0, (i32)UX_BAR_BUTTON, (i32)UX_BAR_HEIGHT, ink) >= (i32)10, "the icons are in the format bar's ink");
    // greyed out (setItemEnabled): Archive is not lit, not pressed, fires nothing, and is drawn dimmed
    Stdio.printf("-- an item greyed out\n");
    tb.setItemEnabled((i32)2, false);
    i32 firedBefore = gFired;
    win.dispatchMouseMoved(at((i32)UXEventMouseMoved, win, archiveX, y));
    ck(tb.hoveredIndex == (i32)-1, "the pointer over a greyed-out item doesn't light it");
    tb.mouseDown(at((i32)UXEventMouseDown, win, archiveX, y));
    tb.mouseUp(at((i32)UXEventMouseUp, win, archiveX, y));
    ck(tb.pressedIndex == (i32)-1 && gFired == firedBefore, "...a press and release on it fire nothing");
    win.dispatchMouseMoved(at((i32)UXEventMouseMoved, win, (i32)450, (i32)90));
    UXImage* grey = tb.renderAt(tw, (i32)UX_BAR_HEIGHT);
    shot(grey, (u8*)"toolbar_inline_disabled.png");
    i32 dim = UXBarButton.inkColor(false);
    ck(inkIn(grey, (i32)arc.x, (i32)0, (i32)UX_BAR_BUTTON, (i32)UX_BAR_HEIGHT, ink) < (i32)3 &&
       inkIn(grey, (i32)arc.x, (i32)0, (i32)UX_BAR_BUTTON, (i32)UX_BAR_HEIGHT, dim) >= (i32)10,
       "...and its icon is drawn in the disabled ink");
    ck(inkIn(grey, (i32)tb.itemAt((i32)0).x, (i32)0, (i32)UX_BAR_BUTTON, (i32)UX_BAR_HEIGHT, ink) >= (i32)10, "...the other items keep the normal ink");
    tb.setItemEnabled((i32)2, true);
    win.dispatchMouseMoved(at((i32)UXEventMouseMoved, win, archiveX, y));
    ck(tb.hoveredIndex == (i32)1, "enabled again: the pointer lights it");
    win.dispatchMouseMoved(at((i32)UXEventMouseMoved, win, (i32)450, (i32)90));

    tb.setDrawsBand(false);
    UXImage* bare = tb.renderAt(tw, (i32)UX_BAR_HEIGHT);
    shot(bare, (u8*)"toolbar_inline_noband.png");
    ck(bare != (UXImage*)0 && !near(rgb(bare, (i32)arc.x + (i32)2, (i32)3), band), "setDrawsBand(false): no band");

    Stdio.printf(gFails == (i32)0 ? "PASS: inline toolbar\n" : "FAIL: %d check(s)\n", gFails);
    }
void main(void)
    {
#if OS_windows
    gDriver = new UXWin32Driver();
#elif ARCH_wasm32
    gDriver = new UXWebDriver();
#elif OS_linux
    gDriver = new UXGtkDriver();
#else
    ux_ak_set_capture((i32)1);
    gDriver = new UXAppKitDriver();
#endif
    body();
    }
