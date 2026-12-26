// test_ios_keyboard.xc — the on-screen keyboard on iOS (run_ios_keyboard.sh, the simulator):
// UXTextField.setDigits asks for the number pad, before and after the field is shown; a field low in a
// scroll view that the keyboard would cover is brought above it, its page given the keyboard's height and
// the keyboard bar's as room at its foot; UXWindow.keyboardHeight and the keyboard bar follow the keyboard,
// and all of it goes back when the keyboard goes.  The keyboard is said to come by its notification
// (ux_ios_test_keyboard), as UIKit sends it.
#import <Stdio.xc>
#import "UXIosDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXScrollView.xc"
extern void ux_ios_set_entry(pointer fn);
extern void ux_ios_shell_run(void);
extern void ux_ios_quit(i32 rc);
extern void ux_ios_test_watchdog(i32 ms, i32 rc);
extern void ux_ios_test_call_later(pointer fn, i32 ms);
extern i32 ux_ios_test_keyboard_type(i32 handle, i32 node);
extern i32 ux_ios_test_keyboard(i32 high, i32* out);
extern void ux_ios_field_focus(i32 handle, i32 node);

#define KB_NUMBER_PAD 4 // UIKeyboardTypeNumberPad
#define KB_HIGH 320
#define BAR_H 44

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
UXWindow* gWin;
UXScrollView* gSv;
UXTextField* gCode;
UXTextField* gName;
UXTextField* gLow;
UXView* gBar;
i32 gHeard;
void finish(void)
    {
    ux_ios_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }
void focused(void)
    {
    i32 h = gWin.handle;
    i32 out[5];
    i32 ch = (i32)gWin.contentView.bounds().h;
    ck(ux_ios_test_keyboard((i32)KB_HIGH, &out[0]) == (i32)1, "the keyboard comes over a field in a page");
    i32 barTop = (i32)gBar.frame().y;
    i32 seen = (i32)gSv.frame().y + (i32)gSv.frame().h - out[3]; // the page's visible foot
    Stdio.printf("  (field %d..%d, keyboard top %d, window keyboard height %d, bar %d..%d, page room %d: seen to %d)\n",
                 out[0], out[1], out[2], gWin.keyboardHeight(), barTop, barTop + (i32)BAR_H, out[3], seen);
    ck(gWin.keyboardHeight() == ch - out[2], "the window knows how much the keyboard covers");
    ck(gHeard > (i32)0, "UXKeyboardDidChangeNotification is posted");
    ck(barTop == ch - (i32)BAR_H - gWin.keyboardHeight(), "the bar sits on the keyboard");
    ck(out[4] == (i32)BAR_H && seen == barTop, "the page has room for the keyboard and the bar: it is seen down to the bar");
    ck(out[1] <= barTop, "the field is brought above the bar and the keyboard");
    ux_ios_test_keyboard((i32)0, &out[0]);
    ck(gWin.keyboardHeight() == (i32)0 && out[3] == (i32)0, "the keyboard gone: no room kept, nothing covered");
    ck((i32)gBar.frame().y == ch - (i32)BAR_H, "...and the bar back at the foot");
    Stdio.printf(gFails == (i32)0 ? "PASS: the on-screen keyboard (iOS)\n" : "FAIL: %d check(s)\n", gFails);
    ux_ios_test_call_later((pointer)&finish, (i32)300);
    }
void check(void)
    {
    i32 h = gWin.handle;
    ck(ux_ios_test_keyboard_type(h, (i32)gCode.index) == (i32)KB_NUMBER_PAD, "setDigits before the field is shown: the number pad");
    ck(ux_ios_test_keyboard_type(h, (i32)gName.index) == (i32)0, "a plain field keeps the ordinary keyboard");
    gName.setDigits(true);
    gWin.displayAll();
    ck(ux_ios_test_keyboard_type(h, (i32)gName.index) == (i32)KB_NUMBER_PAD, "setDigits after it is shown: the number pad");
    gName.setDigits(false);
    gWin.displayAll();
    ck(ux_ios_test_keyboard_type(h, (i32)gName.index) == (i32)0, "...and off again: the ordinary keyboard");
    ux_ios_field_focus(h, (i32)gLow.index);
    ux_ios_test_call_later((pointer)&focused, (i32)400);
    }
class Heard : Object
    {
    void keyboard(Notification* n)
        {
        gHeard = gHeard + (i32)1;
        }
    }
Heard* gHeardBy;
void testBody(void)
    {
    ux_ios_test_watchdog((i32)30000, (i32)2);
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.running = true;
    gApp = app;
    gHeardBy = new Heard(); // kept: the centre holds its observers weakly
    NotificationCenter.shared().addObserver((Object*)gHeardBy, &gHeardBy.keyboard, String.withCString(UXKeyboardDidChangeNotification), (Object*)0);
    UXView* c = new UXView();
    gWin = new UXWindow();
    gWin.open((u8*)"Keyboard", UXGeom.make((i16)0, (i16)0, (i16)sw, (i16)sh), c);
    app.addWindow(gWin);
    gSv = new UXScrollView();
    c.addSubview(gSv, UXGeom.make((i16)0, (i16)0, (i16)sw, (i16)(sh - (i32)BAR_H)));
    UXView* page = new UXView();
    gSv.document().addSubview(page, UXGeom.make((i16)0, (i16)0, (i16)sw, (i16)(sh * (i32)2)));
    gCode = new UXTextField();
    gCode.setDigits(true);
    page.addSubview(gCode, UXGeom.make((i16)20, (i16)40, (i16)200, (i16)36));
    gName = new UXTextField();
    page.addSubview(gName, UXGeom.make((i16)20, (i16)90, (i16)200, (i16)36));
    gLow = new UXTextField();
    page.addSubview(gLow, UXGeom.make((i16)20, (i16)(sh - (i32)BAR_H - (i32)80), (i16)200, (i16)36)); // under the keyboard
    gSv.setDocumentHeight(sh * (i32)2);
    gWin.tree.finalise();
    gWin.displayAll();
    gBar = new UXView();
    gBar.setFrame(UXGeom.make((i16)0, (i16)0, (i16)sw, (i16)BAR_H));
    gWin.setKeyboardBar(gBar);
    gWin.displayAll();
    ux_ios_test_call_later((pointer)&check, (i32)600);
    }
void main(void)
    {
    gDriver = new UXIosDriver();
    ux_ios_set_entry((pointer)&testBody);
    ux_ios_shell_run();
    }
