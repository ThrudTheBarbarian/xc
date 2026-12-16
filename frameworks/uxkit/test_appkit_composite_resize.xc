// test_appkit_composite_resize.xc — composite_resize_body.xc's checks on AppKit
// (run_composite_resize.sh), and a narrow window's search field: attached at a design width, then
// made to fit between margins of 8, its drawn border ends 8 points short of the window's edge in the
// snapshot.
#import "UXAppKitDriver.xc"
#import "composite_resize_body.xc"
#import "UXImage.xc"
void ux_ak_set_capture(i32 on);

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
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Resize", UXGeom.make((i16)40, (i16)40, (i16)620, (i16)400), content);
    app.addWindow(win);
    runResizeChecks(win, content);

    // a narrow window: the search field drawn after it was narrowed
    UXView* c2 = new UXView();
    UXWindow* w2 = new UXWindow();
    w2.open((u8*)"Narrow", UXGeom.make((i16)700, (i16)40, (i16)390, (i16)120), c2);
    app.addWindow(w2);
    UXSearchField* sf = new UXSearchField();
    c2.addSubview(sf, UXGeom.make((i16)8, (i16)8, (i16)684, (i16)28));
    sf.setFrame(UXGeom.make((i16)8, (i16)8, (i16)374, (i16)28));
    w2.displayAll();
    app.displayIfNeeded();
    UXImage* img = w2.snapshot((UXRect*)0);
    if (img != (UXImage*)0)
        {
        i32 scale = img.width() / (i32)390;
        if (scale < (i32)1)
            {
            scale = (i32)1;
            }
        i32 y = ((i32)8 + (i32)14) * scale;
        i32 last = (i32)-1;
        for (i32 x = (i32)0; x < img.width(); x = x + (i32)1)
            {
            UXColor* p = img.pixelAt(x, y);
            if (p != (UXColor*)0 && p.r < (i32)225 && p.g < (i32)225 && p.b < (i32)230)
                {
                last = x;
                }
            }
        i32 lastPt = (last + (i32)1) / scale;
        Stdio.printf("  narrow window: snapshot %d px (x%d), the border's last ink at %d pt (want 382)\n", img.width(), scale, lastPt);
        resizeCk(lastPt >= (i32)381 && lastPt <= (i32)383, "narrow window: the search field's border ends 8 points short of the edge");
        }
    else
        {
        resizeCk(false, "narrow window: a snapshot");
        }
    Stdio.printf(gResizeFails == (i32)0 ? "PASS: composites follow their size (AppKit)\n" : "FAIL: %d check(s)\n", gResizeFails);
    }
