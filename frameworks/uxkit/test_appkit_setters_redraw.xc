// test_appkit_setters_redraw.xc — setters_redraw_body.xc's checks on AppKit (run_setters_redraw.sh), and
// the case that found it: a native popup shown empty and filled afterwards shows its items and title
// after one ordinary pass of the run loop (UXApplication.displayIfNeeded), with no display call of the
// app's own.
#import "UXAppKitDriver.xc"
#import "setters_redraw_body.xc"
void ux_ak_set_capture(i32 on);
i32 ux_ak_test_seg_count(i32 handle, i32 node);
#import "UXEvent.xc"

// dark pixels (the title) inside the popup at (20, 20, 200 x 26), in the window's snapshot
i32 darkIn(UXWindow* w)
    {
    UXImage* img = w.snapshot((UXRect*)0);
    i32 n = (i32)0;
    for (i32 y = (i32)20; img != (UXImage*)0 && y < (i32)46; y = y + (i32)1)
        {
        for (i32 x = (i32)24; x < (i32)170; x = x + (i32)1)
            {
            if (((img.pixelRaw(x, y) >> (u32)8) & (u32)255) < (u32)90)
                {
                n = n + (i32)1;
                }
            }
        }
    return n;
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
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Setters", UXGeom.make((i16)40, (i16)40, (i16)360, (i16)320), content);
    app.addWindow(win);
    runSetterChecks(win, content);

    // the native case: shown with no items, filled afterwards, and only the run loop's own repaint
    UXView* c2 = new UXView();
    UXWindow* w2 = new UXWindow();
    w2.open((u8*)"Popup", UXGeom.make((i16)420, (i16)40, (i16)300, (i16)120), c2);
    app.addWindow(w2);
    UXPopUpButton* p = new UXPopUpButton();
    c2.addSubview(p, UXGeom.make((i16)20, (i16)20, (i16)200, (i16)26));
    w2.displayAll();
    app.displayIfNeeded();
    i32 before = ux_ak_popup_item_count(w2.handle, (i32)p.index);
    p.addItem((u8*)"General", (i32)1);
    p.addItem((u8*)"Accounts", (i32)2);
    p.addItem((u8*)"Rules", (i32)3);
    p.selectByTag((i32)2);
    app.displayIfNeeded(); // one pass of the run loop: no displayAll
    i32 n = ux_ak_popup_item_count(w2.handle, (i32)p.index);
    i32 dk = darkIn(w2);
    Stdio.printf("  (native items: %d before, %d after; title pixels %d)\n", before, n, dk);
    setterCk(before == (i32)0 && n == (i32)3, "a native popup filled after it was shown gets its items on the next pass");
    setterCk(dk > (i32)20, "...and shows its selected title");

    // filled and photographed in one turn: the snapshot runs the pending pass first
    p.removeAllItems();
    app.displayIfNeeded();
    i32 dkEmpty = darkIn(w2);
    p.addItem((u8*)"General", (i32)1);
    p.selectByTag((i32)1);
    i32 dkNow = darkIn(w2); // no pass of the run loop between
    Stdio.printf("  (title pixels: emptied %d, filled and photographed in the same turn %d)\n", dkEmpty, dkNow);
    setterCk(dkEmpty < (i32)5 && dkNow > (i32)20, "a popup filled and photographed in the same turn has its title in the snapshot");

    // a segmented control shown with no segments and filled afterwards gets them natively
    UXView* c3 = new UXView();
    UXWindow* w3 = new UXWindow();
    w3.open((u8*)"Segments", UXGeom.make((i16)420, (i16)200, (i16)300, (i16)160), c3);
    app.addWindow(w3);
    UXSegmentedControl* sg = new UXSegmentedControl();
    c3.addSubview(sg, UXGeom.make((i16)20, (i16)20, (i16)220, (i16)26));
    UXTextField* tf = new UXTextField();
    c3.addSubview(tf, UXGeom.make((i16)20, (i16)70, (i16)220, (i16)24));
    w3.displayAll();
    app.displayIfNeeded();
    i32 segBefore = ux_ak_test_seg_count(w3.handle, (i32)sg.index);
    sg.addSegment((u8*)"Mail", (i32)0);
    sg.addSegment((u8*)"Chat", (i32)1);
    sg.selectSegment((i32)1);
    app.displayIfNeeded();
    i32 segAfter = ux_ak_test_seg_count(w3.handle, (i32)sg.index);
    Stdio.printf("  (native segments: %d before, %d after)\n", segBefore, segAfter);
    setterCk(segBefore == (i32)0 && segAfter == (i32)2, "a segmented control filled after it was shown gets its segments natively");

    // a press through the toolkit on a native field (a test's or a replay's) makes it the first responder
    UXEvent* ev = new UXEvent();
    ev.kind = (u8)UXEventMouseDown;
    ev.x = (i16)40;
    ev.y = (i16)80;
    w3.dispatchMouse(ev);
    ev.kind = (u8)UXEventMouseUp;
    w3.dispatchMouseUp(ev);
    app.displayIfNeeded();
    setterCk(w3.firstResponder == (UXResponder*)tf, "a press through the toolkit on a native field makes it the first responder");
    Stdio.printf(gSetterFails == (i32)0 ? "PASS: control setters mark for display (AppKit)\n" : "FAIL: %d check(s)\n", gSetterFails);
    }
