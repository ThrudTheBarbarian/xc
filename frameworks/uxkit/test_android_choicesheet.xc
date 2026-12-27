// test_android_choicesheet.xc — UXChoiceSheet on the Android emulator: a list at the foot of the screen
// with the title and text, the choices (a destructive one, a ticked one) and Cancel; a row tapped too soon
// is not taken; a row tapped later answers its index once (through the dialog's own click); Cancel
// answers -1; dismiss() answers -1 and closes it.  Run by run_android_choicesheet.sh.
#import <Stdio.xc>
#import "UXAndroidDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXControl.xc"
#import "UXChoiceSheet.xc"
#import "MonotonicClock.xc"

extern void ux_and_set_entry(pointer fn);
extern void ux_and_shell_run(void);
extern void ux_and_quit(i32 code);
extern void ux_and_test_watchdog(i32 ms, i32 rc);
extern void ux_and_test_call_later(pointer fn, i32 ms);
extern u8* ux_and_test_choice_desc(void);
extern void ux_and_test_choice_press(i32 i);
extern i32 ux_and_test_choice_seen(void);
extern i32 ux_and_choice_is_up(void);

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
UXButton* gButton;
UXChoiceSheet* gSheet;
i64 gShownNs;
Answers* gA;
Answers* gB;
Answers* gC;

void finish(void)
    {
    ux_and_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }
void step4(void)
    {
    ck((u8*)"dismiss() answers -1, once, and the list goes", gC.calls == (i32)1 && gC.last == (i32)-1 && ux_and_choice_is_up() == (i32)0);
    ck((u8*)"...and nothing stands on the screen", ux_and_test_choice_seen() == (i32)0);
    Stdio.printf(gFails == (i32)0 ? "PASS: UXChoiceSheet on Android\n" : "FAIL: %d check(s)\n", gFails);
    ux_and_test_call_later((pointer)&finish, (i32)300);
    }
void step3(void)
    {
    ck((u8*)"Cancel answers -1, once", gB.calls == (i32)1 && gB.last == (i32)-1 && ux_and_choice_is_up() == (i32)0);
    gC = new Answers();
    gSheet.showFrom(gButton, block void(i32 c) { gC.got(c); });
    gSheet.dismiss();
    ux_and_test_call_later((pointer)&step4, (i32)500);
    }
void step2b(void)
    {
    ux_and_test_choice_press((i32)-1); // the Cancel button
    ux_and_test_call_later((pointer)&step3, (i32)500);
    }
void step2(void)
    {
    ck((u8*)"a row tapped later answers its index, once, and the list goes", gA.calls == (i32)1 && gA.last == (i32)2 && !gSheet.isOpen() && ux_and_choice_is_up() == (i32)0);
    gB = new Answers();
    gSheet.showFrom(gButton, block void(i32 c) { gB.got(c); });
    ux_and_test_call_later((pointer)&step2b, (i32)600);
    }
void step1(void)
    {
    ux_and_test_choice_press((i32)2);
    ux_and_test_call_later((pointer)&step2, (i32)500);
    }
void step0(void)
    {
    u8* d = ux_and_test_choice_desc();
    Stdio.printf("  (the list: %s)\n", d);
    ck((u8*)"the list really stands on the screen", ux_and_test_choice_seen() == (i32)1);
    ck((u8*)"the list shows the title, the text, a destructive choice, a ticked one and Cancel",
       UXStr.same(d, (u8*)"Delete the draft?|It has not been sent.|Delete!|*Keep editing|Save as draft|(Not now)"));
    i64 since = (MonotonicClock.monotonicNanos() - gShownNs) / (i64)1000000;
    if (since < (i64)250)
        {
        ux_and_test_choice_press((i32)0); // too soon: not taken (the list closed itself, so it is shown again)
        ck((u8*)"a row tapped at once is not taken", gSheet.isOpen() && gA.calls == (i32)0 && ux_and_choice_is_up() == (i32)1);
        }
    else
        {
        Stdio.printf("  (the emulator took %d ms to get here: the early tap is not tried)\n", (i32)since);
        }
    ux_and_test_call_later((pointer)&step1, (i32)600);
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
    gWin.open((u8*)"choices", UXGeom.make(0, 0, sw, sh), content);
    app.addWindow(gWin);
    gButton = new UXButton();
    gButton.setTitle((u8*)"More");
    content.addSubview(gButton, UXGeom.make(20, 80, 160, 48));
    gWin.tree.finalise();
    gWin.displayAll();
    gSheet = UXChoiceSheet.with((u8*)"Delete the draft?", (u8*)"It has not been sent.");
    gSheet.addChoice((u8*)"Delete", true);
    gSheet.addChoice((u8*)"Keep editing", false);
    gSheet.addChoice((u8*)"Save as draft", false);
    gSheet.setSelected((i32)1);
    gSheet.setCancel((u8*)"Not now");
    gA = new Answers();
    gShownNs = MonotonicClock.monotonicNanos();
    gSheet.showFrom(gButton, block void(i32 c) { gA.got(c); });
    ux_and_test_call_later((pointer)&step0, (i32)60);
    }
void main(void)
    {
    gDriver = new UXAndroidDriver();
    ux_and_set_entry((pointer)&testBody);
    ux_and_shell_run();
    }
