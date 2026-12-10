// test_android_rotate.xc — a real rotation and a real night-mode switch on Android, with the activity
// kept (the manifest's configChanges, #1264): run_android_rotate.sh turns the emulator and switches
// night mode while this runs.  The full-screen window follows each new screen (UXWindowDidResize) and
// the appearance is told (UXAppearanceDidChange), and the program is never started again.
#import <Stdio.xc>
#import "UXAndroidDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
extern void ux_and_set_entry(pointer fn);
extern void ux_and_shell_run(void);
extern void ux_and_quit(i32 rc);
extern void ux_and_test_watchdog(i32 ms, i32 rc);
extern void ux_and_test_call_later(pointer fn, i32 ms);

class Watch : Object
    {
    i32 resizes;
    i32 firstW;
    i32 firstH;
    i32 lastW;
    i32 lastH;
    i32 looks;
    i32 darkSeen;
    i32 lightSeen;
    void resized(Notification* n)
        {
        Number* nw = (Number* ?)n.userInfo.get(String.withCString((u8*)"width"));
        Number* nh = (Number* ?)n.userInfo.get(String.withCString((u8*)"height"));
        lastW = (i32)nw.asI64();
        lastH = (i32)nh.asI64();
        if (resizes == (i32)0)
            {
            firstW = lastW;
            firstH = lastH;
            }
        resizes = resizes + (i32)1;
        Stdio.printf("  (resize %d: %d x %d)\n", resizes, lastW, lastH);
        }
    void look(Notification* n)
        {
        Number* d = (Number* ?)n.userInfo.get(String.withCString((u8*)"dark"));
        bool dark = d != (Number*)0 && d.asBool();
        looks = looks + (i32)1;
        if (dark)
            {
            darkSeen = darkSeen + (i32)1;
            }
        else
            {
            lightSeen = lightSeen + (i32)1;
            }
        Stdio.printf("  (appearance %d: %s)\n", looks, dark ? (u8*)"dark" : (u8*)"light");
        }
    }
Watch* gW;
UXWindow* gWin;
i32 gStartW;
i32 gStartH;
void verdict(void)
    {
    i32 fails = (i32)0;
    // turned: landscape (wider than tall; its usable area is not the portrait one swapped, the system
    // bars sit elsewhere), then back to the size it started at
    bool turned = gW.resizes >= (i32)2 && gW.firstW > gW.firstH && gStartW < gStartH && gW.lastW == gStartW && gW.lastH == gStartH;
    Stdio.printf("  %s turned and back: the window followed (%d resizes: %d x %d, then %d x %d)\n", turned ? (u8*)"ok  " : (u8*)"FAIL",
                 gW.resizes, gW.firstW, gW.firstH, gW.lastW, gW.lastH);
    fails = fails + (turned ? (i32)0 : (i32)1);
    bool looked = gW.darkSeen >= (i32)1 && gW.lightSeen >= (i32)1 && !gApp.isDarkAppearance();
    Stdio.printf("  %s night mode on and off: told dark, then light\n", looked ? (u8*)"ok  " : (u8*)"FAIL");
    fails = fails + (looked ? (i32)0 : (i32)1);
    Stdio.printf(fails == (i32)0 ? "PASS: rotation and night mode reach the running app\n" : "FAIL: %d\n", fails);
    ux_and_quit(fails == (i32)0 ? (i32)0 : (i32)1);
    }
void testBody(void)
    {
    Stdio.printf("== rotate test: start\n"); // printed once a run; twice means the activity was made again
    ux_and_test_watchdog((i32)60000, (i32)2);
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    gStartW = sw;
    gStartH = sh;
    UXApplication* app = new UXApplication();
    app.running = true;
    gApp = app;
    gWin = new UXWindow();
    gWin.open((u8*)"rotate", UXGeom.make((i16)0, (i16)0, (i16)sw, (i16)sh), new UXView());
    app.addWindow(gWin);
    gWin.displayAll();
    Stdio.printf("  (start: %d x %d, %s)\n", sw, sh, app.isDarkAppearance() ? (u8*)"dark" : (u8*)"light");
    gW = new Watch();
    NotificationCenter.shared().addObserver((Object*)gW, &gW.resized, String.withCString(UXWindowDidResizeNotification), (Object*)0);
    NotificationCenter.shared().addObserver((Object*)gW, &gW.look, String.withCString(UXAppearanceDidChangeNotification), (Object*)0);
    Stdio.printf("== rotate test: ready\n");
    ux_and_test_call_later((pointer)&verdict, (i32)30000);
    }
void main(void)
    {
    gDriver = new UXAndroidDriver();
    ux_and_set_entry((pointer)&testBody);
    ux_and_shell_run();
    }
