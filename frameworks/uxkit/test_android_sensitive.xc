// test_android_sensitive.xc — UXTextField/UXTextView.setSensitive on Android (run_android_sensitive.sh,
// an emulator or device): a sensitive field and text view take no suggestions, the visible-password
// variation, no personalised IME learning and no autofill, plain ones keep their own; sensitive
// off puts them back; wipe() empties both and zeroes the field's buffer.
#import <Stdio.xc>
#import "UXAndroidDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXTextView.xc"
extern void ux_and_set_entry(pointer fn);
extern void ux_and_shell_run(void);
extern void ux_and_quit(i32 rc);
extern void ux_and_test_watchdog(i32 ms, i32 rc);
extern void ux_and_test_call_later(pointer fn, i32 ms);
extern i32 ux_and_test_input_services(i32 handle, i32 node);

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
UXTextField* gPlain;
UXTextField* gPhrase;
UXTextField* gSecret;
UXTextView* gNotes;
UXTextView* gWords;
void finish(void)
    {
    ux_and_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }
void check(void)
    {
    i32 h = gWin.handle;
    i32 fp = ux_and_test_input_services(h, (i32)gPlain.index);
    i32 fs = ux_and_test_input_services(h, (i32)gPhrase.index);
    i32 tp = ux_and_test_input_services(h, (i32)gNotes.index);
    i32 ts = ux_and_test_input_services(h, (i32)gWords.index);
    Stdio.printf("  (services: plain field %d, sensitive field %d, plain text view %d, sensitive text view %d)\n", fp, fs, tp, ts);
    ck(fs == (i32)0 && fp > (i32)0, "a sensitive field has its text services off (a plain one keeps them)");
    ck(ts == (i32)0 && tp > (i32)0, "a sensitive text view has its text services off (a plain one keeps them)");
    i32 sc = ux_and_test_input_services(h, (i32)gSecret.index);
    ck(sc == (i32)16, "a secure field that is also sensitive keeps its password hidden, with its text services off");
    gWords.setSensitive(false);
    ck(ux_and_test_input_services(h, (i32)gWords.index) > (i32)0, "sensitive off puts them back");
    gWords.setSensitive(true);
    ck(ux_and_test_input_services(h, (i32)gWords.index) == (i32)0, "...and on again takes them away");
    gPhrase.setText((u8*)"abandon ability able");
    u8* buf = gPhrase.text();
    gPhrase.wipe();
    gWin.displayAll();
    bool zero = true;
    for (i32 i = (i32)0; i < (i32)gPhrase.cap; i = i + (i32)1)
        {
        zero = zero && buf[i] == (u8)0;
        }
    ck(zero, "wipe zeroes the field's buffer");
    gWords.setText(String.withCString("abandon ability able about above"));
    u8* hb = gWords.model._text.cString();
    gWords.wipe();
    ck(hb[0] == (u8)0 && gWords.text().byteLength() == (u32)0, "wipe empties the text view and zeroes the text it held");
    Stdio.printf(gFails == (i32)0 ? "PASS: sensitive input (Android)\n" : "FAIL: %d check(s)\n", gFails);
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
    UXView* c = new UXView();
    gWin = new UXWindow();
    gWin.open((u8*)"Restore", UXGeom.make((i16)0, (i16)0, (i16)sw, (i16)sh), c);
    app.addWindow(gWin);
    gPlain = new UXTextField();
    c.addSubview(gPlain, UXGeom.make((i16)20, (i16)80, (i16)300, (i16)36));
    gPhrase = new UXTextField();
    c.addSubview(gPhrase, UXGeom.make((i16)20, (i16)130, (i16)300, (i16)36));
    gPhrase.setSensitive(true);
    gSecret = new UXTextField();
    gSecret.setSecure(true);
    c.addSubview(gSecret, UXGeom.make((i16)340, (i16)130, (i16)300, (i16)36));
    gSecret.setSensitive(true);
    gNotes = new UXTextView();
    c.addSubview(gNotes, UXGeom.make((i16)20, (i16)180, (i16)300, (i16)100));
    gWords = new UXTextView();
    c.addSubview(gWords, UXGeom.make((i16)20, (i16)290, (i16)300, (i16)100));
    gWords.setSensitive(true);
    gWin.tree.finalise();
    gWin.displayAll();
    ux_and_test_call_later((pointer)&check, (i32)600);
    }
void main(void)
    {
    gDriver = new UXAndroidDriver();
    ux_and_set_entry((pointer)&testBody);
    ux_and_shell_run();
    }
