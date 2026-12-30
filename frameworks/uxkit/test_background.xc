// test_background.xc — an app that keeps working with no window open (run_background.sh, and
// run_gtk_linux.sh test_background): its status item (a macOS menu-bar extra, a Windows tray icon), opening
// at login, and the run loop going on after the last window closes, until a click on the status item
// brings a window back.
//
// AppKit runs the checks that need no run loop (its loop never returns; test_appkit_close_quit covers
// the app going on with no window).  Win32 and GTK run everything inside the app's own run loop.
#import <Stdio.xc>
#if OS_windows
#import "UXWin32Driver.xc"
#elif OS_linux
#import "UXGtkDriver.xc"
#else
#import "UXAppKitDriver.xc"
#endif
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXStatusItem.xc"
#import "UXLoginItem.xc"
#import "RunLoop.xc"
#import "Files.xc"
#if OS_linux
#import "Directory.xc"
#endif
#import <PlatformCore.xc>
#if !OS_windows && !OS_linux
extern void ux_ak_set_capture(i32 on);
extern void ux_ak_test_status_click(i32 id, i32 button);
extern i32 ux_ak_test_status_info(i32 id, u8* out, i32 cap);
extern void ux_ak_test_menu_pick(i32 i);
extern u8* ux_ak_test_menu_titles();
#endif
#if OS_linux
i32 setenv(u8* name, u8* value, i32 overwrite);
i32 getpid(void);
extern i32 ux_gtk_test_status_click(i32 id, i32 button);
extern i32 ux_gtk_test_status_info(i32 id, u8* out, i32 cap);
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
bool same(u8* a, u8* b)
    {
    return a != (u8*)0 && b != (u8*)0 && String.withCString(a).equals(String.withCString(b));
    }
bool has(u8* a, u8* b)
    {
    return a != (u8*)0 && b != (u8*)0 && String.withCString(a).contains(String.withCString(b));
    }

class Picks : Object
    {
    i32 opens;
    i32 quits;
    i32 clicks;
    void open(UXMenuItem* it)
        {
        opens = opens + (i32)1;
        }
    void quit(UXMenuItem* it)
        {
        quits = quits + (i32)1;
        }
    void clicked(UXStatusItem* s)
        {
        clicks = clicks + (i32)1;
        }
    }

// The next pop-up menu's answer, as a test gives it (-2: show it), and its titles as shown.
void menuAnswer(i32 pick)
    {
#if OS_windows
    gW32MenuTestPick = pick;
#elif OS_linux
#else
    ux_ak_test_menu_pick(pick);
#endif
    }
u8* menuTitles(void)
    {
#if OS_windows
    return &gW32MenuTestTitles[0];
#elif OS_linux
    return (u8*)"";
#else
    return ux_ak_test_menu_titles();
#endif
    }
// A click on the item, as the platform delivers it: 0 the primary button, 1 the secondary.
void click(UXStatusItem* s, i32 button)
    {
#if OS_windows
    SendMessageA(gW32TrayWin, (u32)UX_W32_WM_TRAY, (pointer)(i64)s.ident, (pointer)(i64)(button == (i32)0 ? (i32)WM_LBUTTONUP : (i32)WM_RBUTTONUP));
#elif OS_linux
    ux_gtk_test_status_click(s.ident, button);
#else
    ux_ak_test_status_click(s.ident, button);
#endif
    }

void testStatusItem(void)
    {
    Stdio.printf("-- the status item\n");
    ck(UXStatusItem.supported(), "status items here");
    UXStatusItem* s = UXStatusItem.make();
#if OS_linux
    String* busAddr = Platform.env(String.withCString((u8*)"DBUS_SESSION_BUS_ADDRESS"));
    if (busAddr == (String*)0 || busAddr.byteLength() == (u32)0)
        {
        s.setCount((i32)3);
        s.setToolTip((u8*)"3 unread");
        s.remove();
        ck(s.ident == (i32)0 && !s.isShown(), "no session bus: an item takes every call and does nothing");
        return;
        }
#endif
    ck(s.ident > (i32)0 && s.isShown(), "an item made: it has an id, and shows");
    UXImage* im = UXImage.make((i32)16, (i32)16);
    for (i32 y = (i32)3; y < (i32)13; y = y + (i32)1)
        {
        for (i32 x = (i32)3; x < (i32)13; x = x + (i32)1)
            {
            im.px[y * (i32)16 + x] = (u32)$FF000000;
            }
        }
    s.setImage(im, true);
    s.setCount((i32)3);
    s.setToolTip((u8*)"3 unread");
    s.setAccessibilityLabel((u8*)"Mail");
    ck(same(s.badge(), (u8*)"3"), "setCount(3): the badge is \"3\"");
#if OS_windows
    Stdio.printf("  (NOTIFYICONDATAA %d bytes; Shell_NotifyIconA said %d; tooltip \"%s\")\n", (i32)sizeof(W32NotifyIconData), gW32TrayLastOk,
                 &gW32TrayLastTip[0]);
    ck((i32)sizeof(W32NotifyIconData) == (i32)528, "NOTIFYICONDATAA laid out as 64-bit Windows has it (528 bytes)");
    ck(gW32TrayLastOk == (i32)1, "the shell took the icon (Shell_NotifyIconA)");
    ck(gW32TrayIcon[s.ident] != (pointer)0, "...with its picture as an icon");
    ck(same(&gW32TrayLastTip[0], (u8*)"3 unread (3)"), "...the tooltip, then the badge in brackets");
#elif OS_linux
    u8 info[512];
    ux_gtk_test_status_info(s.ident, &info[0], (i32)512);
    Stdio.printf("  (item: %s)\n", &info[0]);
    ck(same(&info[0], (u8*)"1|3|3 unread|Mail|16x16|/"), "StatusNotifierItem: shown, \"3\" badge, tooltip, label, 16x16 picture, no menu yet");
#else
    u8 info[512];
    ux_ak_test_status_info(s.ident, &info[0], (i32)512);
    Stdio.printf("  (item: %s)\n", &info[0]);
    ck(same(&info[0], (u8*)"1|3|3 unread|Mail|16x16|1"), "NSStatusItem: shown, \"3\" beside a 16x16 template picture, its tooltip and label");
#endif
    Picks* p = new Picks();
    UXMenu* m = new UXMenu();
    m.addItem((u8*)"Open", &p.open);
    m.addSeparator();
    m.addItem((u8*)"Quit", &p.quit);
    s.setMenu(m);
#if OS_linux
    ux_gtk_test_status_info(s.ident, &info[0], (i32)512);
    ck(same(&info[0], (u8*)"1|3|3 unread|Mail|16x16|/MenuBar"), "setMenu(): the DBusMenu object path, /MenuBar");
    s.onClick = &p.clicked;
    click(s, (i32)0);
    ck(p.clicks == (i32)1, "with onClick: a primary click calls it");
#else
    menuAnswer((i32)0);
    click(s, (i32)0);
    ck(p.opens == (i32)1 && same(menuTitles(), (u8*)"Open|-|Quit"), "a primary click, no onClick: the menu shows, and \"Open\" picked fires");
    menuAnswer((i32)2);
    click(s, (i32)1);
    ck(p.quits == (i32)1, "a secondary click: the menu, and \"Quit\" fires");
    s.onClick = &p.clicked;
    menuAnswer((i32)0);
    click(s, (i32)0);
    ck(p.clicks == (i32)1 && p.opens == (i32)1, "with onClick: a primary click calls it, and no menu shows");
    menuAnswer((i32)-2);
#endif
    s.hide();
#if OS_windows
    ck(gW32TrayHidden[s.ident] && gW32TrayLastOk == (i32)1, "hide(): the icon hidden (NIS_HIDDEN)");
    // Explorer restarted: the taskbar broadcasts TaskbarCreated and has no icons, so each is added again.
    // The restarted shell's empty tray is the icon deleted from it first.
    w32TrayNotify(s.ident, (u32)2); // NIM_DELETE
    i32 readd0 = gW32TrayReadded;
    gW32TrayLastOk = (i32)-1;
    SendMessageA(gW32TrayWin, gW32TaskbarCreated, (pointer)0, (pointer)0);
    ck(gW32TaskbarCreated != (u32)0 && gW32TrayReadded == readd0 + (i32)1 && gW32TrayLastOk == (i32)1 && gW32TrayAdded[s.ident],
       "TaskbarCreated (Explorer restarted): the icon is added to the new taskbar again");
#elif OS_linux
    ux_gtk_test_status_info(s.ident, &info[0], (i32)512);
    ck(info[0] == (u8)'0', "hide(): the item not shown (Status Passive)");
#else
    ux_ak_test_status_info(s.ident, &info[0], (i32)512);
    ck(info[0] == (u8)'0', "hide(): the item not visible");
#endif
    s.show();
    s.setCount((i32)0);
    ck(s.badge() == (u8*)0 && s.isShown(), "show(), setCount(0): shown again, no badge");
    i32 was = s.ident;
    s.remove();
    ck(s.ident == (i32)0 && !s.isShown(), "remove(): gone");
#if OS_windows
    ck(!gW32TrayUsed[was], "...and its tray slot freed");
#elif OS_linux
    ck(ux_gtk_test_status_info(was, &info[0], (i32)512) == (i32)0, "...and its objects taken off the bus");
#else
    ck(ux_ak_test_status_info(was, &info[0], (i32)512) == (i32)0, "...and out of the menu bar");
#endif
    }

void testLoginItem(void)
    {
    Stdio.printf("-- opening at login\n");
#if OS_linux
    // a config directory of our own, so the user's autostart entries are never touched
    String* dir = String.withCString((u8*)"/tmp/uxkit-login-").appending(String.withCString(UXStr.fromInt(getpid())));
    setenv((u8*)"XDG_CONFIG_HOME", dir.cString(), (i32)1);
#endif
    UXLoginItem.setIdentifier((u8*)"uxkit login test");
    ck(same(UXLoginItem.identifier(), (u8*)"uxkit-login-test"), "an identifier keeps letters, digits, '.', '-' and '_' (spaces become '-')");
    String* exp = Platform.env(String.withCString((u8*)"UXBG_LOGIN"));
    bool expectLogin = exp != (String*)0 && exp.equals(String.withCString((u8*)"1"));
    ck(UXLoginItem.launchedAtLogin() == expectLogin,
       expectLogin ? (u8*)"started with --login: a login launch" : (u8*)"started without --login: not a login launch");
#if !OS_windows && !OS_linux
    ck(!UXLoginItem.supported() && !UXLoginItem.setEnabled(true), "macOS, a program on its own (no bundle): not supported, and setEnabled says so");
#else
    ck(UXLoginItem.supported(), "supported here");
    UXLoginItem.setEnabled(false);
    ck(!UXLoginItem.isEnabled(), "off to begin with");
    ck(UXLoginItem.setEnabled(true) && UXLoginItem.isEnabled(), "setEnabled(true): it opens at login now");
#if OS_linux
    String* f = dir.appending(String.withCString((u8*)"/autostart/uxkit-login-test.desktop"));
    String* text = Files.readText(f);
    Stdio.printf("  (%s)\n", text != (String*)0 ? text.cString() : (u8*)"no entry");
    ck(text != (String*)0 && has(text.cString(), (u8*)"[Desktop Entry]") && has(text.cString(), (u8*)"Exec=\"/")
       && has(text.cString(), (u8*)"\" --login"), "...as an XDG autostart entry starting the program with --login");
#elif OS_windows
    pointer h = w32RunKey((u32)$20019);
    u8 val[1024];
    u32 len = (u32)1023;
    W32RegQueryValueFn* q = (W32RegQueryValueFn*)w32Advapi((u8*)"RegQueryValueExA");
    i32 qr = h != (pointer)0 && q != (W32RegQueryValueFn*)0 ? q(h, (u8*)"uxkit-login-test", (pointer)0, (pointer)0, (pointer)&val[0], (pointer)&len) : (i32)-1;
    val[qr == (i32)0 && len < (u32)1024 ? len : (u32)0] = (u8)0;
    Stdio.printf("  (Run value: %s)\n", &val[0]);
    ck(qr == (i32)0 && val[0] == (u8)'"' && has(&val[0], (u8*)".exe\" --login"), "...as the Run key's value: the program, quoted, then --login");
#endif
    ck(UXLoginItem.setEnabled(false) && !UXLoginItem.isEnabled(), "setEnabled(false): not any more");
#if OS_linux
    ck(!Files.exists(f), "...the entry gone");
    Directory.remove(dir);
#endif
#endif
    }

class Watch : Object
    {
    i32 reopens;
    UXApplication* app;
    void reopen(Notification* n)
        {
        reopens = reopens + (i32)1;
        if (app != (UXApplication*)0)
            {
            UXWindow* w = new UXWindow();
            w.open((u8*)"Inbox", UXGeom.make((i32)40, (i32)40, (i32)300, (i32)200), new UXView());
            app.addWindow(w); // the app shows its window again
            }
        }
    }

#if OS_windows || OS_linux
// Win32 and GTK: everything inside the app's own run loop, and the run loop with no window.
class Background : Object<UXApplicationDelegate>
    {
    UXApplication* app;
    Watch* wt;
    i32 ticks;
    i32 posted;
    UXStatusItem* way;
    i32 applicationDidStart(UXApplication* a)
        {
        app = a;
        UXWindow* w = new UXWindow();
        w.open((u8*)"Inbox", UXGeom.make((i32)40, (i32)40, (i32)300, (i32)200), new UXView());
        a.addWindow(w);
        testStatusItem();
        testLoginItem();
        Stdio.printf("-- no window open\n");
        wt = new Watch();
        wt.app = a;
        NotificationCenter.shared().addObserver((Object*)wt, &wt.reopen, String.withCString(UXApplicationShouldReopenNotification), (Object*)0);
        way = UXStatusItem.make(); // the way back: neither a menu nor onClick
        a.setQuitsWhenLastWindowCloses(false);
        a.closeWindow(w);
        ck(a.windows.count() == (u16)0 && a.isRunning(), "the last window closed: the app goes on");
        Background* me = self;
        RunLoop.main().after((u32)100, block void(void) {
            me.ticks = me.ticks + (i32)1;
            RunLoop.main().post(block void(void) { me.posted = me.posted + (i32)1; });
        });
        RunLoop.main().after((u32)250, block void(void) { me.ticks = me.ticks + (i32)1; });
        RunLoop.main().after((u32)600, block void(void) { me.later(); });
        RunLoop.main().after((u32)5000, block void(void) {
            ck(false, "the run loop got to the end (timed out)");
            me.app.stop();
        });
        return (i32)0;
        }
    void later(void)
        {
        ck(ticks == (i32)2 && posted == (i32)1, "with no window: timers fire, and work posted to the main loop runs");
        ck(app.windows.count() == (u16)0 && app.isRunning(), "...and the app is still running");
        if (way.ident > (i32)0)
            {
            click(way, (i32)0);
            ck(wt.reopens == (i32)1, "a click on the status item (no menu, no onClick): the app is told, as by the Dock icon");
            way.remove();
            }
        else
            {
            uxAppReopened((i32)0); // GTK: no status item; the app's own way back says the same
            ck(wt.reopens == (i32)1, "the app told to show itself (UXApplicationShouldReopenNotification)");
            }
        ck(app.windows.count() == (u16)1, "...and its window is back");
        Stdio.printf(gFails == (i32)0 ? "PASS: running in the background\n" : "FAIL: %d check(s)\n", gFails);
        app.quit((i32)0);
        }
    }
#endif

void main(void)
    {
    gFails = (i32)0;
#if OS_windows || OS_linux
#if OS_windows
    gDriver = new UXWin32Driver();
#else
    gDriver = new UXGtkDriver();
#endif
    UXApplication* app = new UXApplication();
    app.setDriver(gDriver);
    gApp = app;
    app.delegate = (UXApplicationDelegate*)new Background();
    app.run();
#else
    ux_ak_set_capture((i32)1);
    UXAppKitDriver* d = new UXAppKitDriver();
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    d.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)d);
    gApp = app;
    d.attachApp(app);
    app.running = true;
    testStatusItem();
    testLoginItem();
    Stdio.printf("-- the way back\n");
    Watch* wt = new Watch();
    NotificationCenter.shared().addObserver((Object*)wt, &wt.reopen, String.withCString(UXApplicationShouldReopenNotification), (Object*)0);
    UXStatusItem* way = UXStatusItem.make();
    ux_ak_test_status_click(way.ident, (i32)0);
    ck(wt.reopens == (i32)1, "a click on the status item (no menu, no onClick): the app is told, as by the Dock icon");
    way.remove();
    Stdio.printf(gFails == (i32)0 ? "PASS: running in the background\n" : "FAIL: %d check(s)\n", gFails);
#endif
    }
