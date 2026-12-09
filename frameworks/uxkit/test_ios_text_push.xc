// test_ios_text_push.xc — on iOS, a label's or button's title set after its first display reaches the
// UILabel / UIButton on the next display, with no run-loop turn in between (a tour taking snapshots
// synchronously saw the first text).  run_ios_text_push.sh, the simulator.
#import <Stdio.xc>
#import "UXIosDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
extern void ux_ios_set_entry(pointer fn);
extern void ux_ios_shell_run(void);
extern void ux_ios_quit(i32 rc);
extern void ux_ios_test_watchdog(i32 ms, i32 rc);
extern void ux_ios_test_call_later(pointer fn, i32 ms);
extern i32 ux_ios_test_control_text(i32 handle, i32 node, u8* out, i32 cap);

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
bool same(u8* a, u8* b)
    {
    i32 i = (i32)0;
    while (a[i] != (u8)0 && a[i] == b[i])
        {
        i = i + (i32)1;
        }
    return a[i] == b[i];
    }
UXWindow* gWin;
UXLabel* gSubject;
UXButton* gReply;
void finish(void)
    {
    ux_ios_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }
void check(void)
    {
    i32 h = gWin.handle;
    u8 out[128];
    ux_ios_test_control_text(h, (i32)gSubject.index, &out[0], (i32)128);
    ck(same(&out[0], (u8*)"Loading…"), "the label shows its first text");
    // the app's delegate fills the reader in, synchronously, and displays: no run-loop turn
    gSubject.setTitle((u8*)"The quarterly report");
    gReply.setTitle((u8*)"Reply All");
    gWin.displayAll();
    ux_ios_test_control_text(h, (i32)gSubject.index, &out[0], (i32)128);
    Stdio.printf("  (label now: %s)\n", &out[0]);
    ck(same(&out[0], (u8*)"The quarterly report"), "a label's new title is on the UILabel after the next display");
    ux_ios_test_control_text(h, (i32)gReply.index, &out[0], (i32)128);
    ck(same(&out[0], (u8*)"Reply All"), "...and a button's on the UIButton");
    Stdio.printf(gFails == (i32)0 ? "PASS: text pushed (iOS)\n" : "FAIL: %d check(s)\n", gFails);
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
    UXView* c = new UXView();
    gWin = new UXWindow();
    gWin.open((u8*)"Reader", UXGeom.make((i16)0, (i16)0, (i16)sw, (i16)sh), c);
    app.addWindow(gWin);
    gSubject = new UXLabel();
    gSubject.setTitle((u8*)"Loading…");
    c.addSubview(gSubject, UXGeom.make((i16)20, (i16)80, (i16)300, (i16)24));
    gReply = new UXButton();
    gReply.setTitle((u8*)"Reply");
    c.addSubview(gReply, UXGeom.make((i16)20, (i16)120, (i16)140, (i16)36));
    gWin.displayAll();
    ux_ios_test_call_later((pointer)&check, (i32)600);
    }
void main(void)
    {
    gDriver = new UXIosDriver();
    ux_ios_set_entry((pointer)&testBody);
    ux_ios_shell_run();
    }
