// test_ios_token_press.xc — a press on a composite control's own drawn area gives the keyboard to its
// editing part.  A compose window's To line is a UXTokenField holding two tokens, in a form grid, in a
// second window opened in the same turn as another second window closed.  A press near its right edge
// at mid-height (past the tokens) makes the token field's text field the first responder, and its
// native field has the keyboard; a press on a token still selects the token.  A search field pressed on
// its magnifier gives its text field the keyboard too, and makeFirstResponder on a composite sends the
// keyboard to its editing part.
// run_ios_token_press.sh builds, installs and runs it in the simulator.
#import <Stdio.xc>
#import "UXIosDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXControl.xc"
#import "UXTokenField.xc"
#import "UXSearchField.xc"
#import "UXLayoutViews.xc"
#import "UXEvent.xc"
#import "UXGeometry.xc"

extern void ux_ios_set_entry(pointer fn);
extern void ux_ios_shell_run(void);
extern void ux_ios_quit(i32 rc);
extern void ux_ios_test_watchdog(i32 ms, i32 rc);
extern void ux_ios_test_call_later(pointer fn, i32 ms);
extern i32 ux_ios_test_has_focus(i32 handle, i32 node);

#import "token_press_body.xc"

// The checks call these between steps: the iOS timer and the native keyboard.
void tpStepLater(void)
    {
    tpStep();
    }
void tpLater(i32 step, i32 ms)
    {
    gTpNext = step;
    ux_ios_test_call_later((pointer)&tpStepLater, ms);
    }
bool tpNativeFocus(UXWindow* w, UXView* v)
    {
    return ux_ios_test_has_focus(w.handle, (i32)v.index) != (i32)0;
    }
void tpQuit(i32 rc)
    {
    ux_ios_quit(rc);
    }


void testBody(void)
    {
    ux_ios_test_watchdog((i32)60000, (i32)2);
    gDriver.boot(&gSw, &gSh);
    UXApplication* app = new UXApplication();
    app.running = true;
    gApp = app;
    tpStart();
    }

void main(void)
    {
    gDriver = new UXIosDriver();
    ux_ios_set_entry((pointer)&testBody);
    ux_ios_shell_run();
    }
