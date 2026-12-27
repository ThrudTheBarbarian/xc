// test_ios_choicesheet_timing.xc — UXChoiceSheet on the iOS simulator when sheets follow each other at once: a
// question asked from the answer of the one before stands and hears its own answer, another shown over the
// first answers the first -1 and stands, a tap too soon answers nothing.  Run by run_ios_choicesheet_timing.sh.
#import <Stdio.xc>
#import "UXIosDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXControl.xc"
#import "UXChoiceSheet.xc"
extern void ux_ios_set_entry(pointer fn);
extern void ux_ios_shell_run(void);
extern void ux_ios_quit(i32 code);
extern void ux_ios_test_watchdog(i32 ms, i32 rc);
extern void ux_ios_test_call_later(pointer fn, i32 ms);
extern void ux_ios_test_choice_tap(i32 i);
extern i32 ux_ios_test_choice_seen(void);
i32 gBad;
void ck(bool ok, u8* what)
    {
    Stdio.printf("%s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok) { gBad = gBad + (i32)1; }
    }
class Heard : Object
    {
    i32 calls;
    i32 last;
    void init(void) { last = (i32)-9; }
    void got(i32 c) { calls = calls + (i32)1; last = c; }
    }
UXWindow* gWin;
UXButton* gButton;
UXChoiceSheet* gS;
UXChoiceSheet* gT;
Heard* gA;
Heard* gB;
Heard* gC;
Heard* gD;
UXChoiceSheet* ask(u8* t)
    {
    UXChoiceSheet* s = UXChoiceSheet.with(t, (u8*)"This program was made by somebody whose address isn't checked. It can read what you type into it.");
    s.addChoice((u8*)"Trust", false);
    s.addChoice((u8*)"Remove", true);
    s.setCancel((u8*)"Not now");
    return s;
    }
void step6(void)
    {
    ck(gD.calls == (i32)1 && gD.last == (i32)1 && ux_ios_test_choice_seen() == (i32)0, "a question asked from the answer of the one before hears its own answer");
    Stdio.printf(gBad == (i32)0 ? "PASS: choice sheets following each other (iOS)\n" : "FAIL: %d check(s)\n", gBad);
    ux_ios_quit(gBad);
    }
void step5(void)
    {
    ck(gT.isOpen() && ux_ios_test_choice_seen() == (i32)1, "a question asked from an answer stands on the screen");
    ux_ios_test_choice_tap((i32)1);
    ux_ios_test_call_later((pointer)&step6, (i32)900);
    }
void step4(void)
    {
    ck(gB.calls == (i32)1 && gB.last == (i32)-1 && ux_ios_test_choice_seen() == (i32)1 && gT.isOpen(), "another over it: the first is answered -1, the second stands");
    gB = new Heard();
    ux_ios_test_choice_tap((i32)0);
    ux_ios_test_call_later((pointer)&step5, (i32)900);
    }
void step3(void)
    {
    ck(gA.calls == (i32)1 && gA.last == (i32)-1 && !gS.isOpen() && ux_ios_test_choice_seen() == (i32)0, "Cancel in good time: -1, once, and nothing stays");
    gB = new Heard();
    gC = new Heard();
    gD = new Heard();
    gT = ask((u8*)"The second");
    gS.showFrom(gButton, block void(i32 c) { gB.got(c); });
    gT.showFrom(gButton, block void(i32 c)
        {
        gC.got(c);
        gT.showFrom(gButton, block void(i32 d) { gD.got(d); });
        });
    gS.dismiss();
    ux_ios_test_call_later((pointer)&step4, (i32)900);
    }
void step2(void)
    {
    ck(gA.calls == (i32)0 && gS.isOpen() && ux_ios_test_choice_seen() == (i32)1, "a tap too soon answers nothing, and the sheet is there again");
    ux_ios_test_choice_tap((i32)-1);
    ux_ios_test_call_later((pointer)&step3, (i32)900);
    }
void testBody(void)
    {
    ux_ios_test_watchdog((i32)40000, (i32)9);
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
    gWin.tree.finalise();
    gWin.displayAll();
    gA = new Heard();
    gS = ask((u8*)"Run what Alice sent?");
    gS.setPressGuard((i32)1500); // a slow simulator must not make "too soon" pass by itself
    gS.showFrom(gButton, block void(i32 c) { gA.got(c); });
    ux_ios_test_choice_tap((i32)0);
    ux_ios_test_call_later((pointer)&step2, (i32)2600);
    }
void main(void)
    {
    gDriver = new UXIosDriver();
    ux_ios_set_entry((pointer)&testBody);
    ux_ios_shell_run();
    }
