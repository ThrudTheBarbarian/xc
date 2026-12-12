// test_window_hide.xc — a window that hides when its user closes it (run_window_hide.sh, and
// run_gtk_linux.sh test_window_hide): setHidesOnClose, the onShouldClose question, hide() and show().
// An app that keeps running with no window open hides its main window this way, keeping all it holds.
//
// The close box is pressed two ways: as the app hears it (a UXEventClose for the window), and through the
// backend's own close (AppKit's windowShouldClose, a WM_CLOSE posted to the Win32 window, GTK's
// close-request).  Native visibility is read back through each backend's test hook.
#import <Stdio.xc>
#if OS_windows
#import "UXWin32Driver.xc"
#elif OS_linux
#import "UXGtkDriver.xc"
#else
#import "UXAppKitDriver.xc"
#endif
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXControl.xc"
#if OS_windows
#elif OS_linux
extern i32 ux_gtk_test_window_visible(i32 handle);
extern void ux_gtk_test_close_request(i32 handle);
extern void ux_gtk_pump();
#else
extern void ux_ak_set_capture(i32 on);
extern i32 ux_ak_test_window_visible(i32 handle);
extern i32 ux_ak_test_should_close(i32 handle);
extern void ux_ak_run_for(i32 ms);
#endif

i32 gFails;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + (i32)1;
        }
    }

// 1 on the screen, 0 not, -1 no native window
i32 nativeVisible(UXWindow* w)
    {
#if OS_windows
    if (w.handle == (i32)0 || gW32Hwnds[w.handle] == (pointer)0)
        {
        return (i32)-1;
        }
    return (i32)(IsWindowVisible(gW32Hwnds[w.handle]) != (i32)0 ? 1 : 0);
#elif OS_linux
    return ux_gtk_test_window_visible(w.handle);
#else
    return ux_ak_test_window_visible(w.handle);
#endif
    }

// The close box as the app hears it.
void closeEvent(UXApplication* app, UXWindow* w)
    {
    UXEvent* ev = new UXEvent();
    ev.kind = (u8)UXEventClose;
    ev.handle = w.handle;
    app.dispatchEvent(ev);
    }

// The close box through the backend's own close.
void closeNatively(UXApplication* app, UXWindow* w)
    {
#if OS_windows
    PostMessageA(gW32Hwnds[w.handle], (u32)WM_CLOSE, (pointer)0, (pointer)0);
    UXEvent* ev = new UXEvent();
    for (i32 i = (i32)0; i < (i32)20; i = i + (i32)1)
        {
        ev.init();
        gDriver.nextEvent((i32)10, ev);
        if (ev.kind == (u8)UXEventClose)
            {
            app.dispatchEvent(ev);
            return;
            }
        }
    ck(false, "the WM_CLOSE came back as a close for the window");
#elif OS_linux
    ux_gtk_test_close_request(w.handle);
    for (i32 i = (i32)0; i < (i32)5; i = i + (i32)1)
        {
        ux_gtk_pump();
        }
#else
    ck(ux_ak_test_should_close(w.handle) == (i32)0, "AppKit is told not to close the window itself");
    ux_ak_run_for((i32)50); // the toolkit takes the close on the next pass of the loop
#endif
    }

class Refuser : Object
    {
    i32 asked;
    bool answer;
    bool shouldClose(UXWindow* w)
        {
        asked = asked + (i32)1;
        return answer;
        }
    }

void main(void)
    {
    gFails = (i32)0;
#if OS_windows
    UXWin32Driver* d = new UXWin32Driver();
#elif OS_linux
    UXGtkDriver* d = new UXGtkDriver();
#else
    ux_ak_set_capture((i32)1);
    UXAppKitDriver* d = new UXAppKitDriver();
#endif
    gDriver = (UXViewDriver*)d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    d.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)d);
    gApp = app;
#if !OS_windows && !OS_linux
    d.attachApp(app);
#endif
    app.running = true;

    Stdio.printf("-- the main window hides when closed\n");
    UXView* content = new UXView();
    UXWindow* main = new UXWindow();
    main.open((u8*)"Mail", UXGeom.make((i16)60, (i16)60, (i16)400, (i16)300), content);
    app.addWindow(main);
    UXTextField* field = new UXTextField();
    content.addSubview(field, UXGeom.make((i16)20, (i16)20, (i16)200, (i16)24));
    main.tree.finalise();
    main.displayAll();
    main.makeFirstResponder((UXResponder*)field);
    i32 x0 = (i32)0;
    i32 y0 = (i32)0;
    i32 w0 = (i32)0;
    i32 h0 = (i32)0;
    bool framed = main.screenFrame(&x0, &y0, &w0, &h0);
    ck(main.isVisible() && nativeVisible(main) == (i32)1, "open: on the screen");
    main.setHidesOnClose(true);
    closeEvent(app, main);
    ck(main.isOpen() && !main.isVisible(), "the close box: still open, not visible");
    ck(nativeVisible(main) == (i32)0, "...its native window kept, off the screen");
    ck(app.windows.count() == (u16)1 && app.isRunning(), "...still the app's window, and the app goes on (it quits with its last window, and this one is hidden, not closed)");
    ck(field.superview == content && content.subviews.count() == (u32)1 && main.firstResponder == (UXResponder*)field,
       "...its views and first responder kept");

    main.show();
    ck(main.isVisible() && nativeVisible(main) == (i32)1, "show(): back on the screen");
    i32 x1 = (i32)0;
    i32 y1 = (i32)0;
    i32 w1 = (i32)0;
    i32 h1 = (i32)0;
    if (framed && main.screenFrame(&x1, &y1, &w1, &h1))
        {
        Stdio.printf("  (frame before %d,%d %dx%d, after %d,%d %dx%d)\n", x0, y0, w0, h0, x1, y1, w1, h1);
        ck(x1 == x0 && y1 == y0 && w1 == w0 && h1 == h0, "...where it was, at its size");
        }
    ck(main.firstResponder == (UXResponder*)field, "...with its first responder");

    Stdio.printf("-- through the backend's own close\n");
    closeNatively(app, main);
    ck(main.isOpen() && !main.isVisible() && nativeVisible(main) == (i32)0 && app.isRunning(), "hidden, the app going on");
    main.show();
    ck(main.isVisible() && nativeVisible(main) == (i32)1, "and shown again");

    Stdio.printf("-- a window that asks first\n");
    UXWindow* other = new UXWindow();
    other.open((u8*)"Compose", UXGeom.make((i16)120, (i16)120, (i16)300, (i16)200), new UXView());
    app.addWindow(other);
    Refuser* r = new Refuser();
    other.onShouldClose = &r.shouldClose;
    r.answer = false;
    closeEvent(app, other);
    ck(r.asked == (i32)1 && other.isOpen() && other.isVisible() && app.windows.count() == (u16)2, "onShouldClose says no: the window stays, on the screen");
    r.answer = true;
    closeEvent(app, other);
    ck(r.asked == (i32)2 && !other.isOpen() && app.windows.count() == (u16)1, "...says yes: closed for good");

    Stdio.printf("-- hide() and close()\n");
    main.hide();
    ck(!main.isVisible() && main.isOpen() && app.isRunning(), "hide() from code: the only window off the screen, the app going on");
    main.show();
    app.closeWindow(main);
    ck(!main.isOpen() && !app.isRunning(), "closing it for good (from code) ends the app, as before");

    Stdio.printf(gFails == (i32)0 ? "PASS: windows that hide\n" : "FAIL: %d check(s)\n", gFails);
    }
