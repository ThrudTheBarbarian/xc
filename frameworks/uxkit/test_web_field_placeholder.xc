// test_web_field_placeholder.xc -- a field's placeholder on the page's <input> while the field is edited
// (run_web_field_placeholder.sh, headless Chrome, the worker run loop).  The app focuses an empty field
// with a placeholder, changes the placeholder while it is edited, then focuses an empty secure field;
// it prints a STEP line before each pause, and the page (tools/web_field_placeholder.html) checks its
// <input> then, and reports.
#import <Stdio.xc>
#import "UXWebDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXControl.xc"

void settle(UXWebDriver* d, UXApplication* app)
    {
    UXEvent* ev = new UXEvent();
    for (i32 i = (i32)0; i < (i32)40; i = i + (i32)1)
        {
        d.nextEvent((i32)25, ev);
        app.dispatchEvent(ev);
        }
    }

void main(void)
    {
    UXWebDriver* d = new UXWebDriver();
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    d.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)d);
    gApp = app;
    UXView* c = new UXView();
    UXWindow* w = new UXWindow();
    w.open((u8*)"Placeholder", UXGeom.make((i16)0, (i16)0, (i16)340, (i16)120), c);
    app.addWindow(w);
    UXTextField* fa = new UXTextField();
    fa.setPlaceholder((u8*)"Search Settings");
    c.addSubview(fa, UXGeom.make((i16)10, (i16)10, (i16)240, (i16)22));
    UXTextField* fs = new UXTextField();
    fs.setSecure(true);
    fs.setPlaceholder((u8*)"Password");
    c.addSubview(fs, UXGeom.make((i16)10, (i16)40, (i16)240, (i16)22));
    w.displayAll();
    settle(d, app);

    w.makeFirstResponder((UXResponder*)fa);
    settle(d, app);
    Stdio.printf("STEP1\n");
    settle(d, app);

    fa.setPlaceholder((u8*)"Find a setting");
    settle(d, app);
    Stdio.printf("STEP2\n");
    settle(d, app);

    w.makeFirstResponder((UXResponder*)fs);
    settle(d, app);
    Stdio.printf("STEP3\n");
    settle(d, app);
    Stdio.printf("DONE\n");
    settle(d, app);
    }
