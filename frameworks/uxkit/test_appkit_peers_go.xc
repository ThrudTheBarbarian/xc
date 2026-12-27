// test_appkit_peers_go.xc — native views taken out of a window are freed, on AppKit (peers_go_body.xc):
// each control's NSView goes, and a press where a removed button was reaches nothing.  Run by
// run_peers_go.sh (capture mode: the controls are made, the window is not shown).
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXControl.xc"
#import "UXTextView.xc"
#import "UXTableView.xc"
#import "UXScrollView.xc"

i32 ux_ak_test_click(i32 handle, i32 node);
void ux_ak_run_for(i32 ms);
i32 peersClick(i32 handle, i32 node) { return ux_ak_test_click(handle, node); }
i32 peersNative(i32 handle, i32 node) { return ux_ak_has_control(handle, node); }
void peersRun(void) { ux_ak_run_for((i32)50); }
#define PEERS_BACKEND "AppKit"
#import "peers_go_body.xc"

void main(void)
    {
    ux_ak_set_capture((i32)1); // realize the native controls without showing the window
    gDriver = new UXAppKitDriver();
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    if (!gDriver.boot(&sw, &sh))
        {
        Stdio.printf("FAIL: boot\n");
        return;
        }
    // native presses reach the toolkit only through an attached app (the control-fire hook)
    UXApplication* app = new UXApplication();
    app.running = true;
    gApp = app;
    ((UXAppKitDriver*)gDriver).attachApp(app);
    peersGoBody();
    }
