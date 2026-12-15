// test_web_scripted_drag.xc — whole drags from presses a test makes up, in headless Chrome
// (run_web_scripted_drag.sh, tools/web_scripted_drag.html): scripted_drag_body.xc on the worker run loop.
// The web's drag step waits for the pointer, so a press with no scripted path is not tried here.
#import <Stdio.xc>
#import "UXWebDriver.xc"
#import "UXApplication.xc"
#import "scripted_drag_body.xc"

i32 gTurnWSD;
void stepWSD(void)
    {
    gTurnWSD = gTurnWSD + (i32)1;
    if (gTurnWSD == (i32)3)
        {
        i32 fails = scriptedDragChecks(gApp, false);
        Stdio.printf(fails == (i32)0 ? "PASS: whole drags from made-up presses (web)\n" : "FAIL: %d check(s)\n", fails);
        gApp.everyTurn((turnHook_t*)0, (i32)0);
        }
    }

class StarterWSD : Object<UXApplicationDelegate>
    {
    i32 applicationDidStart(UXApplication* a)
        {
        return (i32)0;
        }
    }

void main(void)
    {
    UXWebDriver* wd = new UXWebDriver();
    gDriver = wd;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    gApp = app;
    app.everyTurn(&stepWSD, (i32)50);
    app.setDelegate(new StarterWSD());
    app.run();
    }
