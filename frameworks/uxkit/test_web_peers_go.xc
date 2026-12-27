// test_web_peers_go.xc — views the web backend keeps as their nodes' peers (text views with an editor on
// the page, tables, controls, scroll views) are freed once taken out of the window (peers_go_body.xc),
// under node with the recording rig.  Run by run_peers_go.sh.
#import <Stdio.xc>
#import "UXWebDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXControl.xc"
#import "UXTextView.xc"
#import "UXTableView.xc"
#import "UXScrollView.xc"

i32 peersClick(i32 handle, i32 node) { return (i32)0; }
i32 peersNative(i32 handle, i32 node) { return (i32)-1; }
void peersRun(void) { }
#define PEERS_BACKEND "the web"
#import "peers_go_body.xc"

void main(void)
    {
    gDriver = new UXWebDriver();
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    peersGoBody();
    }
