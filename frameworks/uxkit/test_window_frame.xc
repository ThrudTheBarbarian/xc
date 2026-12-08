// test_window_frame.xc — UXWindow.setFrame: an open window moved and resized from code.  The
// content is laid out for the new size (a view kept to the right edge moves with it), and on
// AppKit the native window has the new content size and top-left.  Built per backend:
// -D FRAME_APPKIT (run_appkit_window_frame.sh), -D FRAME_WIN32 (run_win32_window_frame.sh, Wine),
// -D FRAME_GTK (UX_LINUX_XCFLAGS="-D FRAME_GTK" sh run_gtk_linux.sh test_window_frame).
#import <Stdio.xc>
#import "UXApplication.xc"
#import "UXWindow.xc"
#if FRAME_APPKIT
#import "UXAppKitDriver.xc"
void ux_ak_set_capture(i32 on);
i32 ux_ak_test_window_frame(i32 handle, i32* x, i32* y, i32* w, i32* h);
#endif
#if FRAME_WIN32
#import "UXWin32Driver.xc"
#endif
#if FRAME_GTK
#import "UXGtkDriver.xc"
#endif

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
void main(void)
    {
#if FRAME_APPKIT
    ux_ak_set_capture((i32)1);
    UXAppKitDriver* d = new UXAppKitDriver();
#endif
#if FRAME_WIN32
    UXWin32Driver* d = new UXWin32Driver();
#endif
#if FRAME_GTK
    UXGtkDriver* d = new UXGtkDriver();
#endif
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    if (!d.boot(&sw, &sh))
        {
        Stdio.printf("SKIP: no display\n");
        return;
        }
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)d);
    gApp = app;
    UXView* root = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Setup", UXGeom.make((i16)60, (i16)80, (i16)400, (i16)300), root);
    app.addWindow(win);
    UXView* corner = new UXView();
    root.addSubview(corner, UXGeom.make((i16)360, (i16)260, (i16)30, (i16)30));
    corner.setAutoresizeMask((i32)UX_ANCHOR_RIGHT | (i32)UX_ANCHOR_BOTTOM);
    win.displayAll();
    ck(win.setFrame((i32)120, (i32)100, (i32)700, (i32)500), "setFrame is taken");
    win.displayAll();
    UXRect rf = root.frame();
    UXRect cf = corner.frame();
    Stdio.printf("  (content %dx%d, corner at %d,%d)\n", (i32)rf.w, (i32)rf.h, (i32)cf.x, (i32)cf.y);
    ck((i32)rf.w == (i32)700 && (i32)rf.h >= (i32)500, "the content is laid out at the new size");
    ck((i32)cf.x == (i32)660 && (i32)cf.y == (i32)460, "a view kept to the bottom-right corner moves with it");
#if FRAME_APPKIT
    i32 x = (i32)0;
    i32 y = (i32)0;
    i32 w = (i32)0;
    i32 h = (i32)0;
    ux_ak_test_window_frame(win.handle, &x, &y, &w, &h);
    Stdio.printf("  (native: %d,%d %dx%d)\n", x, y, w, h);
    ck(w == (i32)700 && h == (i32)500, "the native window's content is 700 x 500");
    ck(x == (i32)120 && y == (i32)100, "...with its top-left at 120, 100");
#endif
    if (gFails == (i32)0)
        {
        Stdio.printf("PASS: UXWindow.setFrame\n");
        }
    else
        {
        Stdio.printf("FAIL: %d check(s)\n", gFails);
        }
    }
