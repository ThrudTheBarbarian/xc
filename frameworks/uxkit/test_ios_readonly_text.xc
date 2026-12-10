// test_ios_readonly_text.xc — UXLabel.setSelectable and UXTextField.setEditable on iOS
// (run_ios_readonly_text.sh): a selectable label's long-press Copy puts its text on the clipboard, and a
// read-only field refuses typing (its text still selects); both set after the controls exist.
#import <Stdio.xc>
#import "UXIosDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXControl.xc"
#import "UXPasteboard.xc"
extern void ux_ios_set_entry(pointer fn);
extern void ux_ios_shell_run(void);
extern void ux_ios_quit(i32 rc);
extern void ux_ios_test_watchdog(i32 ms, i32 rc);
extern void ux_ios_test_call_later(pointer fn, i32 ms);
extern i32 ux_ios_test_text_flags(i32 handle, i32 node);
extern i32 ux_ios_test_field_takes_typing(i32 handle, i32 node);
extern i32 ux_ios_test_label_copy(i32 handle, i32 node);

i32 gFails = 0;
UXWindow* gWin;
UXLabel* gPw;
UXTextField* gField;
UXLabel* gEarly;
UXTextField* gEarlyField;
void ck(u8* what, bool ok)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
void checks(void)
    {
    i32 h = gWin.handle;
    ck((u8*)"flagged before the first display: the label offers Copy, the field refuses typing",
       ux_ios_test_text_flags(h, (i32)gEarly.index) == (i32)1 && ux_ios_test_field_takes_typing(h, (i32)gEarlyField.index) == (i32)0);
    ck((u8*)"a label, as made: no Copy", ux_ios_test_text_flags(h, (i32)gPw.index) == (i32)0 && ux_ios_test_label_copy(h, (i32)gPw.index) == (i32)0);
    ck((u8*)"a field, as made: takes typing", ux_ios_test_text_flags(h, (i32)gField.index) == (i32)3 && ux_ios_test_field_takes_typing(h, (i32)gField.index) == (i32)1);
    gPw.setSelectable(true);
    gField.setEditable(false);
    gWin.displayAll();
    ck((u8*)"setSelectable(true) after it was made: the label offers Copy", ux_ios_test_text_flags(h, (i32)gPw.index) == (i32)1);
    ck((u8*)"...and its Copy puts the text on the clipboard",
       ux_ios_test_label_copy(h, (i32)gPw.index) == (i32)1 && String.withCString(UXPasteboard.general().text()).equals(String.withCString((u8*)"x9-Bridge-Password")));
    ck((u8*)"setEditable(false): the field refuses typing", ux_ios_test_text_flags(h, (i32)gField.index) == (i32)1 && ux_ios_test_field_takes_typing(h, (i32)gField.index) == (i32)0);
    gField.setEditable(true);
    gWin.displayAll();
    ck((u8*)"...and takes it again when editable", ux_ios_test_field_takes_typing(h, (i32)gField.index) == (i32)1);
    Stdio.printf(gFails == (i32)0 ? "PASS: selectable labels, read-only fields (iOS)\n" : "FAIL: %d\n", gFails);
    ux_ios_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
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
    UXView* root = new UXView();
    gWin = new UXWindow();
    gWin.open((u8*)"bridge", UXGeom.make((i16)0, (i16)0, (i16)sw, (i16)sh), root);
    app.addWindow(gWin);
    gPw = new UXLabel();
    gPw.setText((u8*)"x9-Bridge-Password");
    root.addSubview(gPw, UXGeom.make((i16)20, (i16)100, (i16)300, (i16)24));
    gField = new UXTextField();
    gField.setText((u8*)"imap.example.com");
    root.addSubview(gField, UXGeom.make((i16)20, (i16)140, (i16)300, (i16)36));
    gEarly = new UXLabel();
    gEarly.setText((u8*)"early");
    gEarly.setSelectable(true);
    root.addSubview(gEarly, UXGeom.make((i16)20, (i16)200, (i16)300, (i16)24));
    gEarlyField = new UXTextField();
    gEarlyField.setEditable(false);
    root.addSubview(gEarlyField, UXGeom.make((i16)20, (i16)240, (i16)300, (i16)36));
    gWin.displayAll();
    ux_ios_test_call_later((pointer)&checks, (i32)600);
    }
void main(void)
    {
    gDriver = new UXIosDriver();
    ux_ios_set_entry((pointer)&testBody);
    ux_ios_shell_run();
    }
