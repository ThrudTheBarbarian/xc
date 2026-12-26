// test_ios_textlinks.xc — links in a read-only UITextView (textlinks_body.xc).  The press goes to the
// shim's tap handler at the character (the tap recognizer is the platform's: a drag never reaches it,
// so the drag check stands for that).
#import "UXIosDriver.xc"
#import "textlinks_body.xc"

extern i32 ux_ios_test_textview_tap(i32 handle, i32 node, i32 byte);
extern void ux_ios_set_entry(pointer fn);
extern void ux_ios_shell_run(void);
extern void ux_ios_quit(i32 rc);
extern void ux_ios_test_watchdog(i32 ms, i32 rc);
extern void ux_ios_test_call_later(pointer fn, i32 ms);

UXWindow* gWin;
UXTextView* gTv;
i32 iosClick(i32 h, i32 n, i32 byte, i32 drag)
    {
    if (drag != (i32)0)
        {
        return (i32)1; // a drag is no tap: the recognizer does not fire
        }
    return ux_ios_test_textview_tap(h, n, byte);
    }
void finish(void)
    {
    ux_ios_quit(gTLFails == (i32)0 ? (i32)0 : (i32)1);
    }
void checks(void)
    {
    i32 f = tlRun(gWin, gTv, &iosClick, (tlPump_t*)0);
    Stdio.printf(f == (i32)0 ? "PASS: links in a read-only text view (iOS)\n" : "FAIL: %d check(s)\n", f);
    ux_ios_test_call_later((pointer)&finish, (i32)300);
    }
void testBody(void)
    {
    ux_ios_test_watchdog((i32)30000, (i32)2);
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.running = true;
    gApp = app;
    UXView* content = new UXView();
    gWin = new UXWindow();
    gWin.open((u8*)"Links", UXGeom.make((i16)0, (i16)0, (i16)sw, (i16)sh), content);
    app.addWindow(gWin);
    gTv = tlMake(content);
    gWin.tree.finalise();
    gWin.displayAll();
    ux_ios_test_call_later((pointer)&checks, (i32)800);
    }
void main(void)
    {
    gDriver = new UXIosDriver();
    ux_ios_set_entry((pointer)&testBody);
    ux_ios_shell_run();
    }
