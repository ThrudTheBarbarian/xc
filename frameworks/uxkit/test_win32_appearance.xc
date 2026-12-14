// test_win32_appearance.xc — UXApplication.isDarkAppearance and UXAppearanceDidChangeNotification on
// Win32 (run_win32_appearance.sh): AppsUseLightTheme is set in the registry, and the window is told as
// Windows tells it (WM_SETTINGCHANGE, "ImmersiveColorSet").  The value is put back as it was.
#import <Stdio.xc>
#import "UXWin32Driver.xc"
#import "UXWin32.h.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
i32 RegSetKeyValueA(pointer hkey, u8* subKey, u8* value, u32 type, pointer data, u32 size);
i32 RegDeleteKeyValueA(pointer hkey, u8* subKey, u8* value);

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
        Number* d = n.userInfo != (Map*)0 ? (Number* ?)n.userInfo.get(String.withCString((u8*)"dark")) : (Number*)0;
        lastDark = d != (Number*)0 && d.asBool();
        }
    }
pointer hkcu(void)
    {
    return (pointer)(i64)(i32)$80000001;
    }
void setLight(u32 v)
    {
    RegSetKeyValueA(hkcu(), (u8*)"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize", (u8*)"AppsUseLightTheme",
                    (u32)4, (pointer)&v, (u32)4); // REG_DWORD
    }
#import "motion_body.xc"
i32 gMotionWin;
void w32MotionSignal(void)
    {
    // what Windows sends every top-level window when "Animation effects" is switched
    SendMessageA(gW32Hwnds[gMotionWin], (u32)WM_SETTINGCHANGE, (pointer)(i64)SPI_GETCLIENTAREAANIMATION, (pointer)0);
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
    UXWindow* w = new UXWindow();
    w.open((u8*)"Look", UXGeom.make((i16)40, (i16)40, (i16)200, (i16)100), new UXView());
    app.addWindow(w);
    w.displayAll();
    // what was there, to put back
    u32 was = (u32)0;
    u32 size = (u32)4;
    bool had = RegGetValueA(hkcu(), (u8*)"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize", (u8*)"AppsUseLightTheme",
                            (u32)RRF_RT_REG_DWORD, (pointer)0, (pointer)&was, (pointer)&size) == (i32)0;
    Stdio.printf("  (AppsUseLightTheme %s %d)\n", had ? (u8*)"was" : (u8*)"was not set,", (i32)was);
    setLight((u32)1);
    ck(!app.isDarkAppearance(), "AppsUseLightTheme 1: light");
    Watcher* wt = new Watcher();
    NotificationCenter.shared().addObserver((Object*)wt, &wt.changed, String.withCString(UXAppearanceDidChangeNotification), (Object*)0);
    setLight((u32)0);
    SendMessageA(gW32Hwnds[w.handle], (u32)WM_SETTINGCHANGE, (pointer)0, (pointer)"ImmersiveColorSet");
    ck(app.isDarkAppearance() && wt.heard == (i32)1 && wt.lastDark, "0, and the window told: dark, and the notification says so");
    SendMessageA(gW32Hwnds[w.handle], (u32)WM_SETTINGCHANGE, (pointer)0, (pointer)"Environment");
    ck(wt.heard == (i32)1, "another setting changing tells no one");
    setLight((u32)1);
    SendMessageA(gW32Hwnds[w.handle], (u32)WM_SETTINGCHANGE, (pointer)0, (pointer)"ImmersiveColorSet");
    ck(!app.isDarkAppearance() && wt.heard == (i32)2 && !wt.lastDark, "back to 1: light again");
    // the app's own choice: dark with the system light (setLight(1) above), and back
    app.setAppearance((i32)2);
    ck(app.isDarkAppearance() && wt.heard == (i32)3 && wt.lastDark, "setAppearance(2) with the system light: the app is dark, and told");
    app.setAppearance((i32)0);
    ck(!app.isDarkAppearance() && wt.heard == (i32)4, "setAppearance(0): the system's light again");
    if (had)
        {
        setLight(was);
        }
    else
        {
        RegDeleteKeyValueA(hkcu(), (u8*)"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize", (u8*)"AppsUseLightTheme");
        }
    // reduce motion: SPI_GETCLIENTAREAANIMATION, never changed here; its WM_SETTINGCHANGE reaches the app
    i32 anim = (i32)1;
    i32 got = SystemParametersInfoW((u32)SPI_GETCLIENTAREAANIMATION, (u32)0, (pointer)&anim, (u32)0);
    Stdio.printf("  (SPI_GETCLIENTAREAANIMATION: call %d, animations %d)\n", got, anim);
    gMotionWin = w.handle;
    gFails = gFails + motionChecks(got != (i32)0 ? (anim == (i32)0 ? (i32)1 : (i32)0) : (i32)-1, &w32MotionSignal);
    Stdio.printf(gFails == (i32)0 ? "PASS: the appearance (Win32)\n" : "FAIL: %d check(s)\n", gFails);
    }
