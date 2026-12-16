// test_web_token_press.xc — token_press_body.xc's checks on the web driver under the node rig
// (run_token_press.sh), in windows as narrow as a phone's, so the To line wraps as it does there.
#import <Stdio.xc>
#import "UXWebDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXControl.xc"
#import "UXTokenField.xc"
#import "UXSearchField.xc"
#import "UXLayoutViews.xc"
#import "UXEvent.xc"
#import "UXGeometry.xc"

#import "token_press_body.xc"

// A step asked for runs after one ordinary pass of the run loop.
void tpLater(i32 step, i32 ms)
    {
    gTpNext = step;
    }
bool tpNativeFocus(UXWindow* w, UXView* v)
    {
    return true; // the node rig has no page focus to read back
    }
void tpQuit(i32 rc)
    {
    }

void main(void)
    {
    UXWebDriver* d = new UXWebDriver();
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    gApp = app;
    gSw = (i32)393;
    gSh = (i32)600;
    tpStart();
    i32 guard = (i32)0;
    while (gTpNext != (i32)0 && guard < (i32)20)
        {
        app.displayIfNeeded();
        tpStep();
        guard = guard + (i32)1;
        }
    }
