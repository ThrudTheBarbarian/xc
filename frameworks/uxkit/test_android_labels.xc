// test_android_labels.xc — on the Android emulator: a label's alignment reaches the TextView (at once
// and when it changes), and a label is drawn at the size UXLabel.textSize measures it with.  Run by
// run_android_labels.sh.
#import <Stdio.xc>
#import "UXAndroidDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXControl.xc"

extern void ux_and_set_entry(pointer fn);
extern void ux_and_shell_run(void);
extern void ux_and_quit(i32 code);
extern void ux_and_test_watchdog(i32 ms, i32 rc);
extern void ux_and_test_call_later(pointer fn, i32 ms);
extern i32 ux_and_test_label_align(i32 handle, i32 node);
extern i32 ux_and_test_label_size_dp(i32 handle, i32 node);

i32 gFails = 0;
void ck(u8* what, bool ok)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + (i32)1;
        }
    }

UXWindow* gWin;
UXLabel* gCentre;
UXLabel* gRight;
UXLabel* gBody;
UXLabel* gHead;

void finish(void)
    {
    ux_and_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }
void checks(void)
    {
    i32 h = gWin.handle;
    ck((u8*)"a centred label is centred in the TextView", ux_and_test_label_align(h, (i32)gCentre.index) == (i32)UX_ALIGN_CENTER);
    ck((u8*)"a right-aligned one is right-aligned", ux_and_test_label_align(h, (i32)gRight.index) == (i32)UX_ALIGN_RIGHT);
    gCentre.setAlignment((i32)UX_ALIGN_LEFT);
    gWin.displayAll();
    ck((u8*)"...and a change reaches it", ux_and_test_label_align(h, (i32)gCentre.index) == (i32)UX_ALIGN_LEFT);
    i32 body = ux_and_test_label_size_dp(h, (i32)gBody.index);
    i32 head = ux_and_test_label_size_dp(h, (i32)gHead.index);
    Stdio.printf("  (body drawn %d, measured %d; headline drawn %d, measured %d)\n", body, UXLabel.textSize((i32)UX_TEXT_BODY, true),
                 head, UXLabel.textSize((i32)UX_TEXT_HEADLINE, true));
    ck((u8*)"a body label is drawn at the size it is measured at", body == UXLabel.textSize((i32)UX_TEXT_BODY, true));
    ck((u8*)"...and a headline", head == UXLabel.textSize((i32)UX_TEXT_HEADLINE, true));
    Stdio.printf(gFails == (i32)0 ? "PASS: labels on Android: alignment, sizes as measured\n" : "FAIL: %d check(s)\n", gFails);
    ux_and_test_call_later((pointer)&finish, (i32)300);
    }
void testBody(void)
    {
    ux_and_test_watchdog((i32)30000, (i32)2);
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.running = true;
    gApp = app;
    UXView* content = new UXView();
    gWin = new UXWindow();
    gWin.open((u8*)"labels", UXGeom.make(0, 0, sw, sh), content);
    app.addWindow(gWin);
    gCentre = new UXLabel();
    gCentre.setText((u8*)"Centred");
    gCentre.setAlignment((i32)UX_ALIGN_CENTER);
    content.addSubview(gCentre, UXGeom.make(20, 60, 300, 30));
    gRight = new UXLabel();
    gRight.setText((u8*)"Right");
    gRight.setAlignment((i32)UX_ALIGN_RIGHT);
    content.addSubview(gRight, UXGeom.make(20, 100, 300, 30));
    gBody = new UXLabel();
    gBody.setText((u8*)"Body text");
    content.addSubview(gBody, UXGeom.make(20, 140, 300, 30));
    gHead = new UXLabel();
    gHead.setText((u8*)"A headline");
    gHead.setTextStyle((i32)UX_TEXT_HEADLINE);
    content.addSubview(gHead, UXGeom.make(20, 180, 300, 30));
    gWin.tree.finalise();
    gWin.displayAll();
    ux_and_test_call_later((pointer)&checks, (i32)800);
    }
void main(void)
    {
    gDriver = new UXAndroidDriver();
    ux_and_set_entry((pointer)&testBody);
    ux_and_shell_run();
    }
