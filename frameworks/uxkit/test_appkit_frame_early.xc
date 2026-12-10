// test_appkit_frame_early.xc — setFrame straight after open (a window that sizes itself to its content
// on its first refresh) holds on screen, in [NSApp run] (run_appkit_frame_early.sh).
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
void ux_ak_test_after(i32 ms, pointer fn);
i32 ux_ak_window_get_frame(i32 handle, i32* x, i32* y, i32* w, i32* h);

i32 gFails = 0;
UXWindow* gSheet;
UXWindow* gMain;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
void lookAnimated(void);
void look(void)
    {
    i32 x = (i32)0;
    i32 y = (i32)0;
    i32 w = (i32)0;
    i32 h = (i32)0;
    ux_ak_window_get_frame(gSheet.handle, &x, &y, &w, &h);
    Stdio.printf("  (half a second later, AppKit has it at %d,%d %d x %d)\n", x, y, w, h);
    ck(w == (i32)420 && h == (i32)360, "setFrame straight after open: the window keeps the new size");
    ck(x == (i32)150 && y == (i32)140, "...and the new place");
    // a pane change in a settings window: the window slides to the new height, its top staying put
    gSheet.setFrameAnimated((i32)150, (i32)140, (i32)420, (i32)200);
    ux_ak_test_after((i32)800, (pointer)&lookAnimated);
    }
void lookAnimated(void)
    {
    i32 x = (i32)0;
    i32 y = (i32)0;
    i32 w = (i32)0;
    i32 h = (i32)0;
    ux_ak_window_get_frame(gSheet.handle, &x, &y, &w, &h);
    Stdio.printf("  (after setFrameAnimated: %d,%d %d x %d)\n", x, y, w, h);
    ck(x == (i32)150 && y == (i32)140 && w == (i32)420 && h == (i32)200, "setFrameAnimated: the window ends at the new frame, its top where it was");
    Stdio.printf(gFails == (i32)0 ? "PASS: setFrame straight after open, and animated (AppKit)\n" : "FAIL: %d check(s)\n", gFails);
    gApp.quit((i32)0);
    }
class Starter : Object<UXApplicationDelegate>
    {
    i32 applicationDidStart(UXApplication* app)
        {
        gMain = new UXWindow();
        gMain.open((u8*)"Mail", UXGeom.make((i16)60, (i16)60, (i16)600, (i16)400), new UXView());
        app.addWindow(gMain);
        gMain.displayAll();
        gSheet = new UXWindow();
        gSheet.openOver((u8*)"Contact", (i32)300, (i32)200, new UXView(), gMain);
        app.addWindow(gSheet);
        // its first refresh: it measures its content and takes that size (and a place)
        gSheet.setFrame((i32)150, (i32)140, (i32)420, (i32)360);
        ux_ak_test_after((i32)500, (pointer)&look);
        return (i32)0;
        }
    }
void main(void)
    {
    UXAppKitDriver* d = new UXAppKitDriver();
    gDriver = d;
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)d);
    Starter* s = new Starter();
    app.setDelegate(s);
    app.run();
    }
