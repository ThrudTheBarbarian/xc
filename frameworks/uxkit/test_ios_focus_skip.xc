// test_ios_focus_skip.xc -- Tab and Shift-Tab pass over hidden and disabled views, and a text view is a
// stop, on iOS (run_focus_skip.sh, in the simulator).  The checks are focus_skip_body.xc's; then the
// UITextView's own Tab key, as a hardware keyboard sends it.
#import <Stdio.xc>
#import "UXIosDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXControl.xc"
#import "UXTextView.xc"
#import "focus_skip_body.xc"
extern void ux_ios_test_press_mods(i32 handle, i32 code, i32 mods);
extern void ux_ios_set_entry(pointer fn);
extern void ux_ios_shell_run(void);
extern void ux_ios_quit(i32 rc);
extern void ux_ios_test_watchdog(i32 ms, i32 rc);
extern void ux_ios_test_call_later(pointer fn, i32 ms);

UXWindow* gWin;
UXView* gC;
UXView* gC2;

void finish(void)
    {
    ux_ios_quit(gFsFails == (i32)0 ? (i32)0 : (i32)1);
    }
void checks(void)
    {
    UXWindow* w = gWin;
    focusSkipRun(w, gC, new FocusSkip());
    FocusText* x = new FocusText();
    focusTextRun(w, gC2, x);
    Stdio.printf("the UITextView's own Tab key (a hardware keyboard's)\n");
    i32 h = w.handle;
    x.tv.setAcceptsTab(true);
    w.makeFirstResponder((UXResponder*)x.tv);
    ux_ios_test_press_mods(h, (i32)$2B, (i32)0); // Tab
    fsCk(w.firstResponder == (UXResponder*)x.tv, "Tab: left to the view to type, the keyboard stays");
    ux_ios_test_press_mods(h, (i32)$2B, (i32)1); // Shift-Tab
    fsCk(w.firstResponder == (UXResponder*)x.fa, "Shift-Tab: back to the field before");
    x.tv.setAcceptsTab(false);
    w.makeFirstResponder((UXResponder*)x.tv);
    ux_ios_test_press_mods(h, (i32)$2B, (i32)0);
    fsCk(w.firstResponder == (UXResponder*)x.fb, "setAcceptsTab(false), Tab: on to the field after");
    x.tv.setAcceptsTab(true);
    w.makeFirstResponder((UXResponder*)x.tv);
    ux_ios_test_press_mods(h, (i32)$2B, (i32)2); // Control-Tab
    fsCk(w.firstResponder == (UXResponder*)x.fb, "Control-Tab: on to the field after");
    Stdio.printf(gFsFails == (i32)0 ? "PASS: Tab passes over hidden and disabled views (iOS)\n" : "FAIL: %d check(s)\n", gFsFails);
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
    gC = new UXView();
    gWin = new UXWindow();
    gWin.open((u8*)"Compose", UXGeom.make((i16)0, (i16)0, (i16)sw, (i16)sh), gC);
    app.addWindow(gWin);
    // the text view's form, after the first form in the tree (so Tab between them does not cross)
    gC2 = new UXView();
    gC.addSubview(gC2, UXGeom.make((i16)0, (i16)280, (i16)360, (i16)200));
    gWin.displayAll();
    ux_ios_test_call_later((pointer)&checks, (i32)800);
    }

void main(void)
    {
    gDriver = new UXIosDriver();
    ux_ios_set_entry((pointer)&testBody);
    ux_ios_shell_run();
    }
