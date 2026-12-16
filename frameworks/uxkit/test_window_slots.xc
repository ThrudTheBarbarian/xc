// test_window_slots.xc — window handles are reused (run_window_slots.sh, and run_gtk_linux.sh
// test_window_slots): 200 windows opened and closed one after another (more than a backend's handle
// table holds), then one more, which must be given a valid handle, draw, and carry nothing of the
// windows that had its handle before: its size is its own, and where the backend can read them back, its
// title has no earlier subtitle or modified mark.
#import <Stdio.xc>
#if OS_windows
#import "UXWin32Driver.xc"
#elif ARCH_wasm32
#import "UXWebDriver.xc"
#elif OS_ios
#import "UXIosDriver.xc"
#elif OS_linux
#import "UXGtkDriver.xc"
#else
#import "UXAppKitDriver.xc"
#endif
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXControl.xc"
#if OS_windows || ARCH_wasm32
#elif OS_ios
extern void ux_ios_set_entry(pointer fn);
extern void ux_ios_shell_run(void);
extern void ux_ios_quit(i32 rc);
extern void ux_ios_test_watchdog(i32 ms, i32 rc);
extern void ux_ios_test_call_later(pointer fn, i32 ms);
#elif OS_linux
extern void ux_gtk_pump();
#else
extern void ux_ak_set_capture(i32 on);
extern i32 ux_ak_window_modified(i32 handle);
extern i32 ux_ak_window_subtitle(i32 handle, u8* out, i32 cap);
#endif

i32 gFails;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + (i32)1;
        }
    }
// a view the toolkit draws: a dark block
class Ink : UXView
    {
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        g.fillRectRGB(self.bounds(), (i32)20, (i32)20, (i32)20);
        }
    }
// dark pixels (text, or the block) in a rect of the snapshot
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

#if OS_ios
void finish(void)
    {
    ux_ios_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }
#endif
void body(void)
    {
    gFails = (i32)0;
#if OS_windows
    UXWin32Driver* d = new UXWin32Driver();
#elif ARCH_wasm32
    UXWebDriver* d = new UXWebDriver();
#elif OS_ios
    ux_ios_test_watchdog((i32)60000, (i32)2);
    UXIosDriver* d = (UXIosDriver*)gDriver;
#elif OS_linux
    UXGtkDriver* d = new UXGtkDriver();
#else
    ux_ak_set_capture((i32)1);
    UXAppKitDriver* d = new UXAppKitDriver();
#endif
    gDriver = (UXViewDriver*)d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    d.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)d);
    gApp = app;
    app.running = true;

    // a window that stays open throughout, so a slot is in use while the others turn over
    UXWindow* keep = new UXWindow();
    keep.open((u8*)"Keep", UXGeom.make((i16)10, (i16)10, (i16)200, (i16)150), new UXView());
    app.addWindow(keep);

    i32 opened = (i32)0;
    i32 maxH = (i32)0;
    for (i32 i = (i32)0; i < (i32)200; i = i + (i32)1)
        {
        UXView* c = new UXView();
        UXWindow* w = new UXWindow();
        w.open((u8*)"Old", UXGeom.make((i16)40, (i16)40, (i16)(300 + i % 7), (i16)(200 + i % 5)), c);
        app.addWindow(w);
        if (w.handle > (i32)0)
            {
            opened = opened + (i32)1;
            }
        maxH = w.handle > maxH ? w.handle : maxH;
        w.setSubtitle((u8*)"stale");
        w.setModified(true);
        UXButton* b = new UXButton();
        b.setTitle((u8*)"Old");
        c.addSubview(b, UXGeom.make((i16)20, (i16)20, (i16)120, (i16)28));
        w.displayAll();
        app.closeWindow(w);
#if OS_linux
        ux_gtk_pump();
#endif
        }
    Stdio.printf("  (%d of 200 opened; the highest handle given %d)\n", opened, maxH);
    ck(opened == (i32)200, "all 200 windows were given a handle");

    UXView* c2 = new UXView();
    UXWindow* last = new UXWindow();
    last.open((u8*)"Last", UXGeom.make((i16)60, (i16)60, (i16)333, (i16)222), c2);
    app.addWindow(last);
    UXLabel* label = new UXLabel();
    label.setText((u8*)"Fresh window");
    c2.addSubview(label, UXGeom.make((i16)20, (i16)20, (i16)200, (i16)24));
    c2.addSubview(new Ink(), UXGeom.make((i16)20, (i16)60, (i16)100, (i16)40));
    last.displayAll();
#if OS_linux
    for (i32 k = (i32)0; k < (i32)5; k = k + (i32)1)
        {
        ux_gtk_pump();
        }
#endif
    i32 h = last.handle;
    Stdio.printf("  (the one after: handle %d)\n", h);
    ck(h > (i32)0 && h < (i32)64, "the window after them has a valid handle");
    i32 cw = (i32)0;
    i32 ch = (i32)0;
    gDriver.windowContentGeometry(h, &cw, &ch);
    Stdio.printf("  (its content %dx%d)\n", cw, ch);
    ck(cw == (i32)333 && ch == (i32)222, "its size is its own");
    UXImage* img = last.snapshot((UXRect*)0);
    i32 dl = dark(img, (i32)20, (i32)20, (i32)200, (i32)24);
    i32 di = dark(img, (i32)20, (i32)60, (i32)100, (i32)40);
    Stdio.printf("  (dark pixels: the label %d, the block %d of 4000)\n", dl, di);
    ck(di > (i32)3800, "it draws: the block it was given"); // iOS's scaled snapshot softens its edge
#if !ARCH_wasm32
    ck(dl > (i32)20, "...and its label's text (the web rig draws no text)");
#endif
#if OS_windows
    u8 t[64];
    i32 tn = GetWindowTextA(gW32Hwnds[h], (pointer)&t[0], (i32)64);
    Stdio.printf("  (title \"%s\")\n", tn > (i32)0 ? &t[0] : (u8*)"");
    ck(tn == (i32)4 && t[0] == (u8)76 && t[3] == (u8)116, "its title is its own: no earlier modified mark or subtitle");
#elif OS_linux || OS_ios || ARCH_wasm32
#else
    u8 sub[64];
    ux_ak_window_subtitle(h, &sub[0], (i32)64);
    ck(ux_ak_window_modified(h) == (i32)0, "it is not marked modified");
    ck(sub[0] == (u8)0, "it has no earlier subtitle");
#endif
    ck(keep.handle > (i32)0 && keep.handle != h, "the window kept open keeps its handle");
    Stdio.printf(gFails == (i32)0 ? "PASS: window handles are reused\n" : "FAIL: %d check(s)\n", gFails);
#if OS_ios
    ux_ios_test_call_later((pointer)&finish, (i32)300);
#endif
    }
void main(void)
    {
#if OS_ios
    gDriver = new UXIosDriver();
    ux_ios_set_entry((pointer)&body);
    ux_ios_shell_run();
#else
    body();
#endif
    }
