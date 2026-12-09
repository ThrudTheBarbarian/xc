// test_appkit_window_reuse.xc — a window opened after another closed is given its handle; its native
// controls are its own, run_appkit_window_reuse.sh: the first window had a text view and a button where
// the second has a label and a button, and the second's are made, placed and drawn (the closed
// window's controls once stood in for them, and the second window showed nothing there).
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXControl.xc"
#import "UXTextView.xc"
void ux_ak_set_capture(i32 on);
i32 ux_ak_control_frame(i32 handle, i32 node, i32* x, i32* y, i32* w, i32* h); // y from the bottom-left

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
// dark pixels (text) in a window rect of the snapshot
i32 dark(UXImage* img, i32 x, i32 y, i32 w, i32 h)
    {
    i32 n = (i32)0;
    for (i32 yy = y; img != (UXImage*)0 && yy < y + h && yy < img.h; yy = yy + (i32)1)
        {
        for (i32 xx = x; xx < x + w && xx < img.w; xx = xx + (i32)1)
            {
            if (((img.pixelRaw(xx, yy) >> (u32)8) & (u32)255) < (u32)90)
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
    // the first window: a text view, then a button
    UXView* c1 = new UXView();
    UXWindow* w1 = new UXWindow();
    w1.open((u8*)"First", UXGeom.make((i16)40, (i16)40, (i16)400, (i16)300), c1);
    app.addWindow(w1);
    UXTextView* tv = new UXTextView();
    c1.addSubview(tv, UXGeom.make((i16)20, (i16)20, (i16)360, (i16)200));
    UXButton* b1 = new UXButton();
    b1.setTitle((u8*)"Old");
    c1.addSubview(b1, UXGeom.make((i16)20, (i16)240, (i16)120, (i16)28));
    w1.displayAll();
    i32 h1 = w1.handle;
    app.closeWindow(w1);
    // the second, in its place: a label, then a button, at the same nodes
    UXView* c2 = new UXView();
    UXWindow* w2 = new UXWindow();
    w2.open((u8*)"Second", UXGeom.make((i16)60, (i16)60, (i16)400, (i16)300), c2);
    app.addWindow(w2);
    UXLabel* name = new UXLabel();
    name.setText((u8*)"Bob");
    c2.addSubview(name, UXGeom.make((i16)20, (i16)20, (i16)200, (i16)24));
    UXButton* b2 = new UXButton();
    b2.setTitle((u8*)"Scan their code");
    c2.addSubview(b2, UXGeom.make((i16)20, (i16)60, (i16)200, (i16)28));
    w2.displayAll();
    i32 h2 = w2.handle;
    Stdio.printf("  (handles: first %d, second %d; nodes: text view %d, label %d; buttons %d, %d)\n", h1, h2, (i32)tv.index, (i32)name.index, (i32)b1.index, (i32)b2.index);
    ck(h2 == h1, "the second window is given the closed one's handle");
    i32 x = (i32)0;
    i32 y = (i32)0;
    i32 w = (i32)0;
    i32 hh = (i32)0;
    ux_ak_control_frame(h2, (i32)name.index, &x, &y, &w, &hh);
    Stdio.printf("  (label: native %d,%d %dx%d)\n", x, (i32)300 - y - hh, w, hh);
    ck(x == (i32)20 && (i32)300 - y - hh == (i32)20 && w == (i32)200, "the label's native control is the second window's, where it was put");
    UXImage* img = w2.snapshot((UXRect*)0);
    i32 dl = dark(img, (i32)20, (i32)20, (i32)200, (i32)24);
    i32 db = dark(img, (i32)20, (i32)60, (i32)200, (i32)28);
    Stdio.printf("  (dark pixels: label %d, button %d)\n", dl, db);
    ck(dl > (i32)20, "the snapshot draws the label");
    ck(db > (i32)20, "...and the button");
    Stdio.printf(gFails == (i32)0 ? "PASS: a window in a closed one's place (AppKit)\n" : "FAIL: %d check(s)\n", gFails);
    }
