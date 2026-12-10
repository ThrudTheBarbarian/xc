// test_appkit_readonly_text.xc — UXLabel.setSelectable and UXTextField.setEditable on AppKit
// (run_appkit_readonly_text.sh): set after the controls exist, the native NSTextFields follow; a
// read-only field still selects.
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXControl.xc"
void ux_ak_set_capture(i32 on);
i32 ux_ak_test_text_flags(i32 handle, i32 node);

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
void main(void)
    {
    ux_ak_set_capture((i32)1);
    UXAppKitDriver* d = new UXAppKitDriver();
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    d.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)d);
    gApp = app;
    UXView* c = new UXView();
    UXWindow* w = new UXWindow();
    w.open((u8*)"Bridge", UXGeom.make((i16)40, (i16)40, (i16)360, (i16)120), c);
    app.addWindow(w);
    UXLabel* pw = new UXLabel();
    pw.setText((u8*)"x9-Bridge-Password");
    c.addSubview(pw, UXGeom.make((i16)10, (i16)10, (i16)300, (i16)20));
    UXTextField* f = new UXTextField();
    c.addSubview(f, UXGeom.make((i16)10, (i16)50, (i16)300, (i16)24));
    w.displayAll();
    i32 h = w.handle;
    ck(ux_ak_test_text_flags(h, (i32)pw.index) == (i32)0, "a label, as made: not selectable");
    ck(ux_ak_test_text_flags(h, (i32)f.index) == (i32)3, "a field, as made: editable and selectable");
    pw.setSelectable(true);
    f.setEditable(false);
    w.displayAll();
    ck(ux_ak_test_text_flags(h, (i32)pw.index) == (i32)1, "setSelectable(true) after it was made: its text can be selected and copied");
    ck(ux_ak_test_text_flags(h, (i32)f.index) == (i32)1, "setEditable(false): read-only, still selectable");
    f.setEditable(true);
    w.displayAll();
    ck(ux_ak_test_text_flags(h, (i32)f.index) == (i32)3 && f.isEditable(), "...and editable again");
    Stdio.printf(gFails == (i32)0 ? "PASS: selectable labels, read-only fields (AppKit)\n" : "FAIL: %d check(s)\n", gFails);
    }
