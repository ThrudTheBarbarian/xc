// test_appkit_quit.xc — UXApplication.quit(rc) on AppKit (run_appkit_quit.sh): the loop stops and run()
// returns rc, which main returns as the process's exit code.
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
class Starter : Object<UXApplicationDelegate>
    {
    i32 applicationDidStart(UXApplication* app)
        {
        UXView* content = new UXView();
        UXWindow* win = new UXWindow();
        win.open((u8*)"Quit", UXGeom.make((i16)80, (i16)80, (i16)200, (i16)100), content);
        app.addWindow(win);
        app.quit((i32)7);
        return (i32)0;
        }
    }
i32 main(void)
    {
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)new UXAppKitDriver());
    app.setHeadless(true);
    app.setDelegate(new Starter());
    i32 rc = app.run();
    Stdio.printf(rc == (i32)7 ? "PASS: quit(7) ends the run with 7 (AppKit)\n" : "FAIL: run returned %d\n", rc);
    return rc;
    }
