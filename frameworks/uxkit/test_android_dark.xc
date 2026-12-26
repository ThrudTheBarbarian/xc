// test_android_dark.xc — on the Android emulator: a window's ground follows night mode, at once and
// when the mode changes while the app runs (run_android_dark.sh switches it), and the toolkit hears of
// the change (isDarkAppearance).  Run by run_android_dark.sh.
#import <Stdio.xc>
#import "UXAndroidDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"

extern void ux_and_set_entry(pointer fn);
extern void ux_and_shell_run(void);
extern void ux_and_quit(i32 code);
extern void ux_and_test_watchdog(i32 ms, i32 rc);
extern void ux_and_test_call_later(pointer fn, i32 ms);
extern i32 ux_and_test_window_ground(i32 handle);

i32 gFails = 0;
void ck(u8* what, bool ok)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + (i32)1;
        }
    }
UXWindow* gWin;
void finish(void)
    {
    ux_and_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }
void late(void)
    {
    i32 g = ux_and_test_window_ground(gWin.handle);
    Stdio.printf("  (after the switch to night: ground %d, dark %d)\n", g, gApp.isDarkAppearance() ? (i32)1 : (i32)0);
    ck((u8*)"night mode switched on while it runs: the window's ground turns dark", g >= (i32)0 && g < (i32)40);
    ck((u8*)"...and the toolkit says dark", gApp.isDarkAppearance());
    Stdio.printf(gFails == (i32)0 ? "PASS: windows follow night mode (Android)\n" : "FAIL: %d check(s)\n", gFails);
    ux_and_test_call_later((pointer)&finish, (i32)300);
    }
void early(void)
    {
    i32 g = ux_and_test_window_ground(gWin.handle);
    Stdio.printf("  (at start, day: ground %d)\n", g);
    ck((u8*)"in day mode a window's ground is light", g > (i32)220);
    Stdio.printf("READY-FOR-NIGHT\n");
    ux_and_test_call_later((pointer)&late, (i32)7000);
    }
void testBody(void)
    {
    ux_and_test_watchdog((i32)30000, (i32)2);
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.running = true;
    gApp = app;
    gWin = new UXWindow();
    gWin.open((u8*)"dark", UXGeom.make(0, 0, sw, sh), new UXView());
    app.addWindow(gWin);
    gWin.tree.finalise();
    gWin.displayAll();
    ux_and_test_call_later((pointer)&early, (i32)800);
    }
void main(void)
    {
    gDriver = new UXAndroidDriver();
    ux_and_set_entry((pointer)&testBody);
    ux_and_shell_run();
    }
