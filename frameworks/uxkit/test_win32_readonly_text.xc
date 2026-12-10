// test_appkit_readonly_text.xc — UXLabel.setSelectable and UXTextField.setEditable on Win32
// (run_win32_readonly_text.sh; a static label has no selection there): set after the controls exist, the native NSTextFields follow; a
// read-only field still selects.
#import <Stdio.xc>
#import "UXWin32Driver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXControl.xc"
// a field's native flags as the AppKit test reads them: 1 selectable (always, for an EDIT), 2 editable
i32 w32Flags(i32 h, i32 node)
    {
    W32Tree* t = (W32Tree*)gW32TreeOf[h];
    pointer c = t.nodes[node].ctrl;
    return (i32)1 | (((u64)GetWindowLongPtrA(c, (i32)GWL_STYLE) & (u64)ES_READONLY) != (u64)0 ? (i32)0 : (i32)2);
    }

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
    UXWin32Driver* d = new UXWin32Driver();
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
    ck(w32Flags(h, (i32)f.index) == (i32)3, "a field, as made: editable and selectable");
    pw.setSelectable(true);
    f.setEditable(false);
    w.displayAll();
    ck(w32Flags(h, (i32)f.index) == (i32)1, "setEditable(false): read-only, still selectable");
    f.setEditable(true);
    w.displayAll();
    ck(w32Flags(h, (i32)f.index) == (i32)3 && f.isEditable(), "...and editable again");
    Stdio.printf(gFails == (i32)0 ? "PASS: selectable labels, read-only fields (Win32)\n" : "FAIL: %d check(s)\n", gFails);
    }
