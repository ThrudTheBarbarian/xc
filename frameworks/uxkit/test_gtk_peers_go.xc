// test_gtk_peers_go.xc — native views taken out of a window are freed, on GTK (peers_go_body.xc): each
// control's widget leaves its window, and a press where a removed button was reaches nothing.  Run by
// run_gtk_linux.sh test_gtk_peers_go under Xvfb.
#import <Stdio.xc>
#import "UXGtkDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXControl.xc"
#import "UXTextView.xc"
#import "UXTableView.xc"
#import "UXScrollView.xc"

extern void ux_gtk_test_click(i32 handle, i32 node);
extern void ux_gtk_pump(void);
i32 peersClick(i32 handle, i32 node)
    {
    if (ux_gtk_has_control(handle, node) == (i32)0)
        {
        return (i32)0;
        }
    ux_gtk_test_click(handle, node);
    return (i32)1;
    }
i32 peersNative(i32 handle, i32 node) { return ux_gtk_has_control(handle, node); }
void peersRun(void) { ux_gtk_pump(); }
#define PEERS_BACKEND "GTK"
#import "peers_go_body.xc"

void main(void)
    {
    gDriver = new UXGtkDriver();
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    if (!gDriver.boot(&sw, &sh))
        {
        Stdio.printf("SKIP: no display for gtk_init\n");
        return;
        }
    peersGoBody();
    }
