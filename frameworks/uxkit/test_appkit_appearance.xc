// test_appkit_appearance.xc — UXApplication.isDarkAppearance and UXAppearanceDidChangeNotification on
// AppKit (run_appkit_appearance.sh).  The test switches only its own app's appearance (NSApp.appearance),
// never the system's.
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
void ux_ak_set_capture(i32 on);
void ux_ak_test_set_appearance(i32 mode);
i32 ux_ak_appearance_is_dark(void);
i32 ux_ak_window_snapshot(i32 handle, i32 x, i32 y, i32 w, i32 h, u32* out);
#import "UXCocoaGraphics.xc"
#import "motion_body.xc"
void ux_ak_test_post_motion_change(void);
u8* getenv(u8* name);
void akMotionSignal(void)
    {
    ux_ak_test_post_motion_change();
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
class Watcher : Object
    {
    i32 heard;
    bool lastDark;
    void changed(Notification* n)
        {
        heard = heard + (i32)1;
        Map* info = n.userInfo;
        Number* d = info != (Map*)0 ? (Number* ?)info.get(String.withCString((u8*)"dark")) : (Number*)0;
        lastDark = d != (Number*)0 && d.asBool();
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
    UXWindow* w = new UXWindow();
    w.open((u8*)"Look", UXGeom.make((i16)40, (i16)40, (i16)200, (i16)100), new UXView());
    app.addWindow(w);
    w.displayAll();
    Watcher* wt = new Watcher();
    NotificationCenter.shared().addObserver((Object*)wt, &wt.changed, String.withCString(UXAppearanceDidChangeNotification), (Object*)0);
    Stdio.printf("  (the system's appearance: %s)\n", app.isDarkAppearance() ? (u8*)"dark" : (u8*)"light");
    ux_ak_test_set_appearance((i32)2);
    ck(app.isDarkAppearance(), "dark: isDarkAppearance says so");
    ck(wt.heard >= (i32)1 && wt.lastDark, "...and the notification came, with dark: true");
    i32 before = wt.heard;
    ux_ak_test_set_appearance((i32)2);
    ck(wt.heard == before, "setting the same appearance again tells no one");
    ux_ak_test_set_appearance((i32)1);
    ck(!app.isDarkAppearance() && wt.heard == before + (i32)1 && !wt.lastDark, "light: isDarkAppearance is false, and the notification says dark: false");
    // after the window exists: a capture shows the window's background in the appearance it has now
    // (it showed the light grey, so native labels' light text sat on light grey)
    u32* px = (u32*)malloc((u32)(200 * 100 * 4));
    ux_ak_test_set_appearance((i32)2);
    w.displayAll();
    ux_ak_window_snapshot(w.handle, (i32)0, (i32)0, (i32)200, (i32)100, px);
    u32 face = px[50 * 200 + 100] & (u32)$FFFFFF;
    Stdio.printf("  (the face captured dark: %06x)\n", (i32)face);
    ck(((face >> (u32)16) & (u32)255) < (u32)90, "a capture after switching to dark shows the dark window background");
    ux_ak_test_set_appearance((i32)1);
    w.displayAll();
    ux_ak_window_snapshot(w.handle, (i32)0, (i32)0, (i32)200, (i32)100, px);
    face = px[50 * 200 + 100] & (u32)$FFFFFF;
    ck(((face >> (u32)16) & (u32)255) > (u32)200, "...and back to light, the light one");
    // the system pens a drawn view uses follow too: the face (8) is a dark grey, ink (1) light
    UXCocoaGraphics* cg = new UXCocoaGraphics();
    i32 r = (i32)0;
    i32 gg = (i32)0;
    i32 bb = (i32)0;
    cg.penRGB((i32)8, &r, &gg, &bb);
    ck(r == (i32)192, "light: pen 8 is the light face grey");
    ux_ak_test_set_appearance((i32)2);
    cg.penRGB((i32)8, &r, &gg, &bb);
    i32 ir = (i32)0;
    cg.penRGB((i32)1, &ir, &gg, &bb);
    ck(r < (i32)80 && ir > (i32)200, "dark: pen 8 a dark grey, pen 1 (ink) light");
    ux_ak_test_set_appearance((i32)0);
    // the app's own choice (a Settings pane): its drawn views and AppKit's controls follow, and it is told
    ux_ak_test_set_appearance((i32)0);
    app.setAppearance((i32)0);
    i32 heard0 = wt.heard;
    bool sysDark = app.isDarkAppearance();
    app.setAppearance(sysDark ? (i32)1 : (i32)2);
    ck(app.appearance() == (sysDark ? (i32)1 : (i32)2) && app.isDarkAppearance() == !sysDark && (ux_ak_appearance_is_dark() != (i32)0) == !sysDark,
       "setAppearance: the app shows the other look, and AppKit's own appearance follows");
    ck(wt.heard == heard0 + (i32)1 && wt.lastDark == !sysDark, "...and the change is told");
    app.setAppearance((i32)0);
    ck(app.appearance() == (i32)0 && app.isDarkAppearance() == sysDark && wt.heard == heard0 + (i32)2, "setAppearance(0): back to the system's, and told");
    // reduce motion: the run script reads the setting with defaults (MOTION_EXPECT), never changing it
    u8* ex = getenv((u8*)"MOTION_EXPECT");
    i32 expect = ex == (u8*)0 ? (i32)-1 : ex[0] == (u8)'1' ? (i32)1 : ex[0] == (u8)'0' ? (i32)0 : (i32)-1;
    gFails = gFails + motionChecks(expect, &akMotionSignal);
    Stdio.printf(gFails == (i32)0 ? "PASS: the appearance (AppKit)\n" : "FAIL: %d check(s)\n", gFails);
    }
