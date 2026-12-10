// test_web_readonly_field.xc — a read-only field where UXKit draws it (the web driver's own editor,
// under the node rig; run_web_readonly_field.sh): typing and Backspace change nothing, and editable
// again it takes them.
#import <Stdio.xc>
#import "UXWebDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXControl.xc"
#import "UXEvent.xc"
i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
void key(UXTextField* f, u16 k)
    {
    UXEvent* e = new UXEvent();
    e.kind = (u8)UXEventKeyDown;
    e.key = k;
    f.keyDown(e);
    }
void main(void)
    {
    UXWebDriver* wd = new UXWebDriver();
    gDriver = wd;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    if (!gDriver.boot(&sw, &sh))
        {
        Stdio.printf("FAIL: boot\n");
        return;
        }
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)wd);
    gApp = app;
    UXView* c = new UXView();
    UXWindow* w = new UXWindow();
    w.open((u8*)"Bridge", UXGeom.make((i16)40, (i16)40, (i16)300, (i16)100), c);
    app.addWindow(w);
    UXTextField* f = new UXTextField();
    c.addSubview(f, UXGeom.make((i16)10, (i16)10, (i16)260, (i16)24));
    w.displayAll();
    f.setText((u8*)"x9pw");
    f.setEditable(false);
    key(f, (u16)'a');
    key(f, (u16)8);
    ck(String.withCString(f.text()).equals(String.withCString((u8*)"x9pw")), "read-only: typing and Backspace change nothing");
    f.setText((u8*)"set by the app");
    ck(String.withCString(f.text()).equals(String.withCString((u8*)"set by the app")), "...and the app's setText still sets it");
    f.setEditable(true);
    key(f, (u16)'!');
    Stdio.printf("  (editable again, after a key: \"%s\")\n", f.text());
    ck(!String.withCString(f.text()).equals(String.withCString((u8*)"set by the app")), "editable again: typing changes it");
    Stdio.printf(gFails == (i32)0 ? "PASS: a read-only field, drawn (web)\n" : "FAIL: %d check(s)\n", gFails);
    }
