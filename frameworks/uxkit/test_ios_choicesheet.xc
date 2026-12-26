// test_ios_choicesheet.xc — UXChoiceSheet on the iOS simulator: an action sheet with the title, the text,
// the choices (a destructive one, a ticked one) and Cancel; a press too soon is not taken; a choice
// answers its index once and the sheet goes; dismiss() answers -1 and closes it; closing the anchor's
// window answers -1.  Run by run_ios_choicesheet.sh.
#import <Stdio.xc>
#import "UXIosDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXControl.xc"
#import "UXChoiceSheet.xc"
#import "MonotonicClock.xc"

extern void ux_ios_set_entry(pointer fn);
extern void ux_ios_shell_run(void);
extern void ux_ios_quit(i32 code);
extern void ux_ios_test_watchdog(i32 ms, i32 rc);
extern void ux_ios_test_call_later(pointer fn, i32 ms);
extern u8* ux_ios_test_choice_desc(void);
extern i32 ux_ios_choice_is_up(void);

i32 gFails = 0;
void ck(u8* what, bool ok)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + (i32)1;
        }
    }
class Answers : Object
    {
    i32 calls;
    i32 last;
    void got(i32 c)
        {
        calls = calls + (i32)1;
        last = c;
        }
    }

UXWindow* gWin;
UXWindow* gWin2;
UXButton* gButton;
UXButton* gButton2;
UXChoiceSheet* gSheet;
i64 gShownNs;
Answers* gA;
Answers* gB;
Answers* gC;

void step4(void)
    {
    ck((u8*)"closing the anchor's window answers -1, once", gC.calls == (i32)1 && gC.last == (i32)-1 && !gSheet.isOpen() && ux_ios_choice_is_up() == (i32)0);
    Stdio.printf(gFails == (i32)0 ? "PASS: UXChoiceSheet on iOS\n" : "FAIL: %d check(s)\n", gFails);
    ux_ios_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }
void step3(void)
    {
    ck((u8*)"dismiss() answers -1, once, and the sheet goes", gB.calls == (i32)1 && gB.last == (i32)-1 && ux_ios_choice_is_up() == (i32)0);
    // a sheet at a view of a second window, which closes
    gC = new Answers();
    UXChoiceSheet* s3 = UXChoiceSheet.with((u8*)"Leave?", (u8*)0);
    s3.addChoice((u8*)"Leave", true);
    gSheet = s3;
    s3.showFrom(gButton2, block void(i32 c) { gC.got(c); });
    gWin2.close();
    ux_ios_test_call_later((pointer)&step4, (i32)500);
    }
void step2(void)
    {
    ck((u8*)"a choice answers its index, once, and the sheet goes", gA.calls == (i32)1 && gA.last == (i32)1 && !gSheet.isOpen() && ux_ios_choice_is_up() == (i32)0);
    gB = new Answers();
    gSheet.showFrom(gButton, block void(i32 c) { gB.got(c); });
    gSheet.dismiss();
    ux_ios_test_call_later((pointer)&step3, (i32)500);
    }
void step1(void)
    {
    u8* d = ux_ios_test_choice_desc();
    Stdio.printf("  (the sheet: %s)\n", d);
    ck((u8*)"the sheet shows the title, the text, a destructive choice, a ticked one and Cancel",
       UXStr.same(d, (u8*)"Delete the draft?|It has not been sent.|Delete!|\u2713 Keep editing|Save as draft|(Not now)"));
    gSheet.pressChoice((i32)1);
    ux_ios_test_call_later((pointer)&step2, (i32)500);
    }
void step0(void)
    {
    i64 since = (MonotonicClock.monotonicNanos() - gShownNs) / (i64)1000000;
    if (since < (i64)250)
        {
        gSheet.pressChoice((i32)0); // at once: not taken
        ck((u8*)"a press at once is not taken; the sheet stays", gSheet.isOpen() && ux_ios_choice_is_up() == (i32)1 && gA.calls == (i32)0);
        }
    else
        {
        Stdio.printf("  (the simulator took %d ms to get here: the early press is not tried)\n", (i32)since);
        }
    ux_ios_test_call_later((pointer)&step1, (i32)500);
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
    gWin.open((u8*)"choices", UXGeom.make(0, 0, sw, sh), content);
    app.addWindow(gWin);
    gButton = new UXButton();
    gButton.setTitle((u8*)"More");
    content.addSubview(gButton, UXGeom.make(20, 80, 120, 40));
    UXView* content2 = new UXView();
    gWin2 = new UXWindow();
    gWin2.open((u8*)"second", UXGeom.make(0, 0, sw, sh / 2), content2);
    app.addWindow(gWin2);
    gButton2 = new UXButton();
    gButton2.setTitle((u8*)"Leave");
    content2.addSubview(gButton2, UXGeom.make(20, 80, 120, 40));
    gWin.tree.finalise();
    gWin.displayAll();
    gWin2.tree.finalise();
    gWin2.displayAll();
    gSheet = UXChoiceSheet.with((u8*)"Delete the draft?", (u8*)"It has not been sent.");
    gSheet.addChoice((u8*)"Delete", true);
    gSheet.addChoice((u8*)"Keep editing", false);
    gSheet.addChoice((u8*)"Save as draft", false);
    gSheet.setSelected((i32)1);
    gSheet.setCancel((u8*)"Not now");
    gA = new Answers();
    gShownNs = MonotonicClock.monotonicNanos();
    gSheet.showFrom(gButton, block void(i32 c) { gA.got(c); });
    ux_ios_test_call_later((pointer)&step0, (i32)50);
    }
void main(void)
    {
    gDriver = new UXIosDriver();
    ux_ios_set_entry((pointer)&testBody);
    ux_ios_shell_run();
    }
