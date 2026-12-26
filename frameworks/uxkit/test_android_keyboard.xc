// test_android_keyboard.xc — the on-screen keyboard on Android (run_android_keyboard.sh, the emulator):
// UXTextField.setDigits asks for the number pad (TYPE_CLASS_PHONE), before and after the field is shown;
// with the platform's keyboard up over a field low in a scroll view, the field is brought above the keyboard
// and the keyboard bar, UXWindow.keyboardHeight says how much is covered, the bar sits on the keyboard, and
// UXKeyboardDidChangeNotification is posted; with the keyboard gone, all of it goes back.
#import <Stdio.xc>
#import "UXAndroidDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXScrollView.xc"
extern void ux_and_set_entry(pointer fn);
extern void ux_and_shell_run(void);
extern void ux_and_quit(i32 rc);
extern void ux_and_test_watchdog(i32 ms, i32 rc);
extern void ux_and_test_call_later(pointer fn, i32 ms);
extern i32 ux_and_test_input_type(i32 handle, i32 node);
extern void ux_and_test_show_ime(i32 handle, i32 node);
extern void ux_and_test_hide_ime(void);
extern i32 ux_and_test_keyboard(u8* out, i32 cap);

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
class Heard : Object
    {
    void keyboard(Notification* n)
        {
        gHeard = gHeard + (i32)1;
        }
    }
i32 gHeard;
Heard* gHeardBy;
UXWindow* gWin;
UXScrollView* gSv;
UXTextField* gCode;
UXTextField* gName;
UXTextField* gLow;
UXView* gBar;
// "a b c d e" -> five numbers
i32 numbers(u8* s, i32* v, i32 n)
    {
    i32 k = (i32)0;
    i32 i = (i32)0;
    while (k < n && s[i] != (u8)0)
        {
        i32 x = (i32)0;
        bool neg = s[i] == (u8)'-';
        if (neg)
            {
            i = i + (i32)1;
            }
        while (s[i] >= (u8)'0' && s[i] <= (u8)'9')
            {
            x = x * (i32)10 + (i32)(s[i] - (u8)'0');
            i = i + (i32)1;
            }
        v[k] = neg ? -x : x;
        k = k + (i32)1;
        while (s[i] == (u8)' ')
            {
            i = i + (i32)1;
            }
        }
    return k;
    }
void finish(void)
    {
    ux_and_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }
void gone(void)
    {
    i32 ch = (i32)gWin.contentView.bounds().h;
    ck(gWin.keyboardHeight() == (i32)0, "the keyboard gone: nothing covered");
    ck((i32)gBar.frame().y == ch - (i32)BAR_H, "...the bar back at the foot");
    u8 t[96];
    i32 v[5];
    ux_and_test_keyboard(&t[0], (i32)96);
    ck(numbers(&t[0], &v[0], (i32)5) == (i32)5 && v[3] == (i32)0, "...and no room kept in the page");
    Stdio.printf(gFails == (i32)0 ? "PASS: the on-screen keyboard (Android)\n" : "FAIL: %d check(s)\n", gFails);
    ux_and_test_call_later((pointer)&finish, (i32)300);
    }
void up(void)
    {
    u8 t[96];
    i32 v[5];
    i32 ch = (i32)gWin.contentView.bounds().h;
    bool got = ux_and_test_keyboard(&t[0], (i32)96) != (i32)0 && numbers(&t[0], &v[0], (i32)5) == (i32)5;
    Stdio.printf("  (field/keyboard/room/density: %s; window keyboard height %d, bar at %d of %d)\n", &t[0], gWin.keyboardHeight(), (i32)gBar.frame().y, ch);
    ck(got, "a field has the keyboard");
    ck(gWin.keyboardHeight() > (i32)100, "the window knows how much the keyboard covers");
    ck(gHeard > (i32)0, "UXKeyboardDidChangeNotification is posted");
    ck((i32)gBar.frame().y == ch - (i32)BAR_H - gWin.keyboardHeight(), "the bar sits on the keyboard");
    i32 barPx = (i32)BAR_H * v[4] / (i32)100;
    ck(got && v[3] >= barPx, "the page has room for the keyboard and the bar");
    ck(got && v[1] <= v[2] - barPx + (i32)2, "the field is brought above the bar and the keyboard");
    ux_and_test_hide_ime();
    ux_and_test_call_later((pointer)&gone, (i32)1500);
    }
void check(void)
    {
    i32 h = gWin.handle;
    ck((ux_and_test_input_type(h, (i32)gCode.index) & (i32)15) == (i32)3, "setDigits before the field is shown: the number pad (phone class)");
    ck((ux_and_test_input_type(h, (i32)gName.index) & (i32)15) == (i32)1, "a plain field keeps the text keyboard");
    gName.setDigits(true);
    gWin.displayAll();
    ck((ux_and_test_input_type(h, (i32)gName.index) & (i32)15) == (i32)3, "setDigits after it is shown: the number pad");
    gName.setDigits(false);
    gWin.displayAll();
    ck((ux_and_test_input_type(h, (i32)gName.index) & (i32)15) == (i32)1, "...and off again: the text keyboard");
    ux_and_test_show_ime(h, (i32)gLow.index);
    ux_and_test_call_later((pointer)&up, (i32)2500);
    }
void testBody(void)
    {
    ux_and_test_watchdog((i32)40000, (i32)2);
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
    page.addSubview(gCode, UXGeom.make((i16)20, (i16)40, (i16)200, (i16)48));
    gName = new UXTextField();
    page.addSubview(gName, UXGeom.make((i16)20, (i16)100, (i16)200, (i16)48));
    gLow = new UXTextField();
    page.addSubview(gLow, UXGeom.make((i16)20, (i16)(sh - (i32)BAR_H - (i32)80), (i16)200, (i16)48)); // under the keyboard
    gSv.setDocumentHeight(sh * (i32)2);
    gWin.tree.finalise();
    gWin.displayAll();
    gBar = new UXView();
    gBar.setFrame(UXGeom.make((i16)0, (i16)0, (i16)sw, (i16)BAR_H));
    gWin.setKeyboardBar(gBar);
    gWin.displayAll();
    ux_and_test_call_later((pointer)&check, (i32)800);
    }
void main(void)
    {
    gDriver = new UXAndroidDriver();
    ux_and_set_entry((pointer)&testBody);
    ux_and_shell_run();
    }
