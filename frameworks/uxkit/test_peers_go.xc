// test_peers_go.xc — views GEM keeps as their nodes' peers (text views, tables, controls, scroll views) are
// freed once taken out of the window (peers_go_body.xc), on host GEM.  Run by run_gem_tests.sh.
#import <Stdio.xc>
#import "UXApplication.xc"
#import "UXGemDriver.xc"
#import "UXTextView.xc"
#import "UXTableView.xc"
#import "UXScrollView.xc"
#import "UXBoot.xc"

i32 peersClick(i32 handle, i32 node) { return (i32)0; }
i32 peersNative(i32 handle, i32 node) { return (i32)-1; }
void peersRun(void) { }
#define PEERS_BACKEND "GEM"
#import "peers_go_body.xc"

class PeersStart : Object<UXApplicationDelegate>
    {
    i32 applicationDidStart(UXApplication* a)
        {
        peersGoBody();
        a.stop();
        return (i32)0;
        }
    }

void main(void)
    {
    if (!UXBoot.ensureWindowServer())
        {
        Stdio.printf("no gemd\n");
        return;
        }
    gDriver = new UXGemDriver();
    UXApplication* app = new UXApplication();
    PeersStart* start = new PeersStart();
    app.setDelegate(start);
    app.run();
    }
