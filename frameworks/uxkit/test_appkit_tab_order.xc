// test_appkit_tab_order.xc — Tab and Shift-Tab between text fields on AppKit (run_appkit_tab_order.sh): the
// window's key-view loop runs through its native controls in reading order, skipping hidden ones, and a
// sensitive field (its own field editor) passes the focus on like any other.
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXControl.xc"
i32 ux_ak_test_field_focus(i32 handle, i32 node);
i32 ux_ak_test_tab(i32 handle, i32 shift);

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
    w.open((u8*)"Check the phrase", UXGeom.make((i16)60, (i16)60, (i16)380, (i16)220), c);
    app.addWindow(w);
    // added out of reading order: the loop follows where they are, not the order they were made
    UXTextField* third = new UXTextField();
    c.addSubview(third, UXGeom.make((i16)20, (i16)140, (i16)300, (i16)24));
    UXTextField* first = new UXTextField();
    c.addSubview(first, UXGeom.make((i16)20, (i16)20, (i16)300, (i16)24));
    UXTextField* second = new UXTextField();
    second.setSensitive(true);
    c.addSubview(second, UXGeom.make((i16)20, (i16)60, (i16)300, (i16)24));
    UXTextField* hidden = new UXTextField();
    c.addSubview(hidden, UXGeom.make((i16)20, (i16)100, (i16)300, (i16)24));
    hidden.setHidden(true);
    w.displayAll();
    i32 h = w.handle;
    ck(ux_ak_test_field_focus(h, (i32)first.index) != (i32)0, "the first field takes the keys");
    i32 a = ux_ak_test_tab(h, (i32)0);
    i32 b = ux_ak_test_tab(h, (i32)0);
    Stdio.printf("  (nodes: first %d, sensitive %d, hidden %d, third %d; Tab went to %d, then %d)\n", (i32)first.index, (i32)second.index, (i32)hidden.index, (i32)third.index, a, b);
    ck(a == (i32)second.index, "Tab moves to the next field below, a sensitive one");
    ck(b == (i32)third.index, "...from which Tab moves on, past the hidden field");
    ck(ux_ak_test_tab(h, (i32)1) == (i32)second.index, "Shift-Tab moves back");
    ux_ak_test_tab(h, (i32)0);
    ck(ux_ak_test_tab(h, (i32)0) == (i32)first.index, "Tab from the last field comes round to the first");
    Stdio.printf(gFails == (i32)0 ? "PASS: Tab order (AppKit)\n" : "FAIL: %d check(s)\n", gFails);
    }
