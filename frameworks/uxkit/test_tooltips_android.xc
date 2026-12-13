// test_tooltips_android.xc — tooltips (UXView.setToolTip) on Android: a native button's tooltip, set
// before the button is in the window, read back from the Android view (View.getTooltipText); changed,
// and cleared.  Drawn views have no tooltip on Android (the drawing view is one View with one tooltip).
#import <Stdio.xc>
#import "UXAndroidDriver.xc"
#import "UXWindow.xc"
#import "UXControl.xc"

extern void ux_and_set_entry(pointer fn);
extern void ux_and_shell_run(void);
extern void ux_and_quit(i32 rc);
extern void ux_and_test_watchdog(i32 ms, i32 rc);
extern void ux_and_test_call_later(pointer fn, i32 ms);

i32 gFails;
void ck(u8* what, bool ok)
    {
    Stdio.printf(ok ? "  ok   %s\n" : "  FAIL %s\n", what);
    if (!ok)
        {
        gFails = gFails + (i32)1;
        }
    }
UXWindow* gWin;
UXButton* gBtn;
bool tipIs(u8* want)
    {
    u8 buf[256];
    i32 n = ux_and_test_control_tip(gWin.handle, (i32)gBtn.index, &buf[0], (i32)256);
    return n >= (i32)0 && UXStr.same(&buf[0], want);
    }
void finish(void)
    {
    ux_and_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }
void start(void)
    {
    ck((u8*)"the button's native view has the tooltip set before it was in the window", tipIs((u8*)"Go now"));
    gBtn.setToolTip((u8*)"Go at once");
    gWin.display();
    ck((u8*)"a changed tooltip reaches the view", tipIs((u8*)"Go at once"));
    gBtn.setToolTip((u8*)0);
    gWin.display();
    ck((u8*)"a cleared tooltip leaves the view with none", tipIs((u8*)""));
    Stdio.printf(gFails == (i32)0 ? "PASS: tooltips on Android\n" : "FAIL: %d\n", gFails);
    ux_and_test_call_later((pointer)&finish, (i32)300);
    }
void testBody(void)
    {
    gFails = (i32)0;
    ux_and_test_watchdog((i32)60000, (i32)2);
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    gWin = new UXWindow();
    UXView* root = new UXView();
    gWin.open((u8*)"tooltips", UXGeom.make((i16)0, (i16)0, (i16)sw, (i16)sh), root);
    UXApplication* app = new UXApplication();
    app.running = true;
    gApp = app;
    app.addWindow(gWin);
    gBtn = new UXButton();
    gBtn.setTitle((u8*)"Go");
    gBtn.setToolTip((u8*)"Go now");
    root.addSubview(gBtn, UXGeom.make((i16)20, (i16)80, (i16)160, (i16)48));
    gWin.displayAll();
    ux_and_test_call_later((pointer)&start, (i32)1500);
    }
void main(void)
    {
    gDriver = new UXAndroidDriver();
    ux_and_set_entry((pointer)&testBody);
    ux_and_shell_run();
    }
