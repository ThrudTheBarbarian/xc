// test_android_peers_go.xc — native views taken out of a window are freed, on Android (peers_go_body.xc):
// each control's View leaves the hierarchy, and a press where a removed button was reaches nothing.  Run
// by run_android_peers_go.sh on the emulator.
#import <Stdio.xc>
#import "UXAndroidDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXControl.xc"
#import "UXTextView.xc"
#import "UXTableView.xc"
#import "UXScrollView.xc"

extern void ux_and_set_entry(pointer fn);
extern void ux_and_shell_run(void);
extern void ux_and_quit(i32 rc);
extern void ux_and_test_watchdog(i32 ms, i32 rc);
extern void ux_and_test_click(i32 handle, i32 node);

i32 peersClick(i32 handle, i32 node)
    {
    if (ux_and_has_control(handle, node) == (i32)0)
        {
        return (i32)0;
        }
    ux_and_test_click(handle, node);
    return (i32)1;
    }
i32 peersNative(i32 handle, i32 node) { return ux_and_has_control(handle, node); }
void peersRun(void) { }
#define PEERS_BACKEND "Android"
#import "peers_go_body.xc"

void testBody(void)
    {
    ux_and_test_watchdog((i32)120000, (i32)2);
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    i32 fails = peersGoBody();
    ux_and_quit(fails == (i32)0 ? (i32)0 : (i32)1);
    }
void main(void)
    {
    gDriver = new UXAndroidDriver();
    ux_and_set_entry((pointer)&testBody);
    ux_and_shell_run();
    }
