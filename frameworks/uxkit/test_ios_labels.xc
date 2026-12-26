// test_ios_labels.xc — on the iOS simulator: a label's alignment reaches the UILabel, a checkbox made
// while hidden shows its title once shown, and a label is drawn at the size UXLabel.textSize measures it
// with.  Run by run_ios_labels.sh.
#import <Stdio.xc>
#import "UXIosDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXControl.xc"

extern void ux_ios_set_entry(pointer fn);
extern void ux_ios_shell_run(void);
extern void ux_ios_quit(i32 code);
extern void ux_ios_test_watchdog(i32 ms, i32 rc);
extern void ux_ios_test_call_later(pointer fn, i32 ms);
extern i32 ux_ios_test_label_align(i32 handle, i32 node);
extern i32 ux_ios_test_switch_title_width(i32 handle, i32 node);
extern i32 ux_ios_label_font_size(i32 handle, i32 node);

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
UXCheckbox* gBox;

void late(void)
    {
    i32 h = gWin.handle;
    i32 tw = ux_ios_test_switch_title_width(h, (i32)gBox.index);
    Stdio.printf("  (the checkbox's title is %d wide once shown)\n", tw);
    ck((u8*)"a checkbox made while hidden shows its title once shown", tw > (i32)100);
    Stdio.printf(gFails == (i32)0 ? "PASS: labels on iOS: alignment, a late checkbox title, sizes as measured\n" : "FAIL: %d check(s)\n", gFails);
    ux_ios_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }
void checks(void)
    {
    i32 h = gWin.handle;
    ck((u8*)"a centred label is centred in the UILabel", ux_ios_test_label_align(h, (i32)gCentre.index) == (i32)UX_ALIGN_CENTER);
    ck((u8*)"a right-aligned one is right-aligned", ux_ios_test_label_align(h, (i32)gRight.index) == (i32)UX_ALIGN_RIGHT);
    gCentre.setAlignment((i32)UX_ALIGN_LEFT);
    gWin.displayAll();
    ck((u8*)"...and a change reaches it", ux_ios_test_label_align(h, (i32)gCentre.index) == (i32)UX_ALIGN_LEFT);
    i32 body = ux_ios_label_font_size(h, (i32)gBody.index);
    i32 head = ux_ios_label_font_size(h, (i32)gHead.index);
    Stdio.printf("  (body drawn %d, measured %d; headline drawn %d, measured %d)\n", body, UXLabel.textSize((i32)UX_TEXT_BODY, true),
                 head, UXLabel.textSize((i32)UX_TEXT_HEADLINE, true));
    ck((u8*)"a body label is drawn at the size it is measured at", body == UXLabel.textSize((i32)UX_TEXT_BODY, true));
    ck((u8*)"...and a headline", head == UXLabel.textSize((i32)UX_TEXT_HEADLINE, true));
    gBox.setHidden(false);
    gWin.displayAll();
    ux_ios_test_call_later((pointer)&late, (i32)300);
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
    gWin.open((u8*)"labels", UXGeom.make(0, 0, sw, sh), content);
    app.addWindow(gWin);
    gCentre = new UXLabel();
    gCentre.setText((u8*)"Centred");
    gCentre.setAlignment((i32)UX_ALIGN_CENTER);
    content.addSubview(gCentre, UXGeom.make(20, 60, 300, 24));
    gRight = new UXLabel();
    gRight.setText((u8*)"Right");
    gRight.setAlignment((i32)UX_ALIGN_RIGHT);
    content.addSubview(gRight, UXGeom.make(20, 90, 300, 24));
    gBody = new UXLabel();
    gBody.setText((u8*)"Body text");
    content.addSubview(gBody, UXGeom.make(20, 120, 300, 24));
    gHead = new UXLabel();
    gHead.setText((u8*)"A headline");
    gHead.setTextStyle((i32)UX_TEXT_HEADLINE);
    content.addSubview(gHead, UXGeom.make(20, 150, 300, 24));
    // a checkbox hidden when the form opens: made 0 wide by the platform's first pass
    gBox = new UXCheckbox();
    gBox.setTitle((u8*)"Remember this device");
    gBox.setHidden(true);
    content.addSubview(gBox, UXGeom.make(20, 190, 300, 32));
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
