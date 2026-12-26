// test_web_textlinks.xc — links in a read-only editor on the page (textlinks_body.xc), in the worker run
// loop: the page presses the character through the editor's own pointer listeners (ux_tv_test_click),
// and the click comes back through the ring.
#import "UXWebDriver.xc"
#import "textlinks_body.xc"

extern i32 ux_tv_test_click(i32 win, i32 node, i32 at, i32 drag);

i32 webClick(i32 h, i32 n, i32 byte, i32 drag)
    {
    return ux_tv_test_click(h, n, byte, drag);
    }
// what the page sent back runs: the ring's events, a few turns
void webPump()
    {
    UXEvent* e = new UXEvent();
    for (i32 i = (i32)0; i < (i32)5; i = i + (i32)1)
        {
        gDriver.nextEvent((i32)30, e);
        }
    }

class Ctl : Object<UXApplicationDelegate>
    {
    i32 applicationDidStart(UXApplication* app)
        {
        UXView* content = new UXView();
        UXWindow* win = new UXWindow();
        win.open((u8*)"Links", UXGeom.make((i16)0, (i16)0, (i16)400, (i16)160), content);
        app.addWindow(win);
        UXTextView* tv = tlMake(content);
        win.tree.finalise();
        win.displayAll();
        i32 f = tlRun(win, tv, &webClick, &webPump);
        Stdio.printf(f == (i32)0 ? "PASS: links in a read-only text view (web)\n" : "FAIL: %d check(s)\n", f);
        app.stop();
        return (i32)0;
        }
    }

void main(void)
    {
    UXApplication* app = new UXApplication();
    app.setDriver(new UXWebDriver());
    app.setDelegate(new Ctl());
    app.run();
    }
