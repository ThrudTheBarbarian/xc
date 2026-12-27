// test_ios_peers_go.xc — native views taken out of a window are freed, on iOS (peers_go_body.xc): each
// control's UIView goes, and a press where a removed button was reaches nothing.  Run by
// run_ios_peers_go.sh in the simulator.
#import <Stdio.xc>
#import "UXIosDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXControl.xc"
#import "UXTextView.xc"
#import "UXTableView.xc"
#import "UXScrollView.xc"

extern void ux_ios_set_entry(pointer fn);
extern void ux_ios_shell_run(void);
extern void ux_ios_quit(i32 code);
extern i32 ux_ios_test_click(i32 handle, i32 node);

i32 peersClick(i32 handle, i32 node) { return ux_ios_test_click(handle, node); }
i32 peersNative(i32 handle, i32 node) { return ux_ios_has_control(handle, node); }
void peersRun(void) { }
#define PEERS_BACKEND "iOS"
#import "peers_go_body.xc"

void testBody(void)
    {
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    if (!gDriver.boot(&sw, &sh))
        {
        Stdio.printf("FAIL: boot\n");
        ux_ios_quit((i32)1);
        return;
        }
    i32 fails = peersGoBody();
    ux_ios_quit(fails == (i32)0 ? (i32)0 : (i32)1);
    }

void main(void)
    {
    gDriver = new UXIosDriver();
    ux_ios_set_entry((pointer)&testBody);
    ux_ios_shell_run(); // UIApplicationMain — never returns
    }
