// test_appkit_window_place.xc — where a window is, on AppKit (run_appkit_window_place.sh): screenFrame reads
// back what open and setFrame put (x, y top-down from the primary screen's top, w x h the content), and
// openOver puts a window centred over its parent, a third of the way down.
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
void ux_ak_set_capture(i32 on);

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
    UXWindow* mail = new UXWindow();
    mail.open((u8*)"Inbox", UXGeom.make((i16)100, (i16)120, (i16)600, (i16)400), new UXView());
    app.addWindow(mail);
    mail.displayAll();
    i32 x = (i32)0;
    i32 y = (i32)0;
    i32 w = (i32)0;
    i32 h = (i32)0;
    bool got = mail.screenFrame(&x, &y, &w, &h);
    Stdio.printf("  (opened at 100,120 600x400: reads %d,%d %dx%d)\n", x, y, w, h);
    ck(got && x == (i32)100 && y == (i32)120 && w == (i32)600 && h == (i32)400, "screenFrame reads back where open put it");
    mail.setFrame((i32)300, (i32)200, (i32)640, (i32)420);
    mail.screenFrame(&x, &y, &w, &h);
    ck(x == (i32)300 && y == (i32)200 && w == (i32)640 && h == (i32)420, "...and where setFrame moved it");
    UXWindow* compose = new UXWindow();
    compose.openOver((u8*)"New Message", (i32)400, (i32)240, new UXView(), mail);
    app.addWindow(compose);
    compose.displayAll();
    i32 cx = (i32)0;
    i32 cy = (i32)0;
    i32 cw = (i32)0;
    i32 chh = (i32)0;
    compose.screenFrame(&cx, &cy, &cw, &chh);
    Stdio.printf("  (opened over it: %d,%d %dx%d)\n", cx, cy, cw, chh);
    ck(cx == (i32)300 + (i32)120 && cy == (i32)200 + (i32)60 && cw == (i32)400 && chh == (i32)240,
       "openOver: centred across its parent, a third of the way down");
    UXWindow* lone = new UXWindow();
    lone.openOver((u8*)"Settings", (i32)300, (i32)200, new UXView(), (UXWindow*)0);
    app.addWindow(lone);
    lone.screenFrame(&cx, &cy, &cw, &chh);
    ck(cx == (i32)80 && cy == (i32)80, "...and with no parent, at (80, 80)");
    Stdio.printf(gFails == (i32)0 ? "PASS: window places (AppKit)\n" : "FAIL: %d check(s)\n", gFails);
    }
