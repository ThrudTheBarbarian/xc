// test_appkit_token_press.xc — token_press_body.xc's checks on AppKit (run_token_press.sh), in windows
// as narrow as a phone's, so the To line's text field wraps below its tokens as it does there.
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXControl.xc"
#import "UXTokenField.xc"
#import "UXSearchField.xc"
#import "UXLayoutViews.xc"
#import "UXEvent.xc"
#import "UXGeometry.xc"
void ux_ak_set_capture(i32 on);
i32 ux_ak_test_focus_node(i32 handle);

#import "token_press_body.xc"

// A step asked for runs after one ordinary pass of the run loop.
void tpLater(i32 step, i32 ms)
    {
    gTpNext = step;
    }
bool tpNativeFocus(UXWindow* w, UXView* v)
    {
    return ux_ak_test_focus_node(w.handle) == (i32)v.index;
    }
void tpQuit(i32 rc)
    {
    }

void main(void)
    {
    ux_ak_set_capture((i32)1);
    UXAppKitDriver* d = new UXAppKitDriver();
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    d.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)d);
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
