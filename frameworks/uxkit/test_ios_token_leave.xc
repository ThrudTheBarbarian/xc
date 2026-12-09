// test_ios_token_leave.xc — a token field's typed text becomes a token when the focus leaves it, on iOS
// (run_ios_token_leave.sh, the simulator): UIControlEventEditingDidEnd ends its editing.
#import <Stdio.xc>
#import "UXIosDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXControl.xc"
#import "UXTokenField.xc"
extern i32 ux_ios_test_focus(i32 handle, i32 node);
extern void ux_ios_set_entry(pointer fn);
extern void ux_ios_shell_run(void);
extern void ux_ios_quit(i32 rc);
extern void ux_ios_test_watchdog(i32 ms, i32 rc);
extern void ux_ios_test_call_later(pointer fn, i32 ms);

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
UXTokenField* gTo;
UXTextField* gSubject;
void finish(void)
    {
    ux_ios_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }
void checks(void)
    {
    i32 h = gWin.handle;
    i32 f1 = ux_ios_test_focus(h, (i32)gTo.entry.index);
    gTo.setEntry((u8*)"bob@example.net");
    i32 f2 = ux_ios_test_focus(h, (i32)gSubject.index);
    Stdio.printf("  (focus taken: %d then %d; %d token(s), typed \"%s\")\n", f1, f2, gTo.tokenCount(), gTo.typedText());
    ck((u8*)"the focus leaving a token field makes what was typed a token", gTo.tokenCount() == (i32)1 && gTo.typedText()[0] == (u8)0);
    Stdio.printf(gFails == (i32)0 ? "PASS: a token field commits on leaving (iOS)\n" : "FAIL: %d\n", gFails);
    ux_ios_test_call_later((pointer)&finish, (i32)300);
    }
void testBody(void)
    {
    gFails = (i32)0;
    ux_ios_test_watchdog((i32)30000, (i32)2);
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.running = true;
    gApp = app;
    gWin = new UXWindow();
    UXView* root = new UXView();
    gWin.open((u8*)"compose", UXGeom.make((i16)0, (i16)0, (i16)sw, (i16)sh), root);
    app.addWindow(gWin);
    gTo = new UXTokenField();
    root.addSubview(gTo, UXGeom.make((i16)20, (i16)80, (i16)((i32)sw - (i32)40), (i16)30));
    gSubject = new UXTextField();
    root.addSubview(gSubject, UXGeom.make((i16)20, (i16)130, (i16)((i32)sw - (i32)40), (i16)30));
    gWin.displayAll();
    ux_ios_test_call_later((pointer)&checks, (i32)800);
    }
void main(void)
    {
    gDriver = new UXIosDriver();
    ux_ios_set_entry((pointer)&testBody);
    ux_ios_shell_run();
    }
