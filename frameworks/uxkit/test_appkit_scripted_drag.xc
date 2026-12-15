// test_appkit_scripted_drag.xc — whole drags from presses a test makes up, on AppKit
// (run_scripted_drag.sh, through ux_mac_run): scripted_drag_body.xc in a live window, from the run loop.
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "scripted_drag_body.xc"

i32 gTurnSD;
void stepSD(void)
    {
    gTurnSD = gTurnSD + (i32)1;
    if (gTurnSD == (i32)4)
        {
        i32 fails = scriptedDragChecks(gApp, true);
        Stdio.printf(fails == (i32)0 ? "PASS: whole drags from made-up presses (AppKit)\n" : "FAIL: %d check(s)\n", fails);
        gApp.everyTurn((turnHook_t*)0, (i32)0);
        gApp.stop();
        }
    }

class DelegateSD : Object<UXApplicationDelegate>
    {
    i32 applicationDidStart(UXApplication* app)
        {
        app.everyTurn(&stepSD, (i32)16);
        return (i32)0;
        }
    }

void main(void)
    {
    UXAppKitDriver* d = new UXAppKitDriver();
    gDriver = d;
    d.setInteractive(true);
    UXApplication* app = new UXApplication();
    d.attachApp(app);
    gApp = app;
    app.setDelegate(new DelegateSD());
    app.run();
    }
