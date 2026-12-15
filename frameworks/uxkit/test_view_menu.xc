// test_view_menu.xc -- one main for every desktop backend (run_view_menu.sh): a View menu's window
// state.  UXWindow's full screen (setFullScreen, toggleFullScreen, isFullScreen) and its toolbar shown
// or hidden (setToolbarVisible, isToolbarVisible), with the content taking the toolbar's room where the
// toolbar is a view in it; the "fullscreen" and "toggleToolbar" menu roles carried out by UXKit for an
// item with no action of its own and retitled with the state as the menu opens (Enter / Exit Full
// Screen, Hide / Show Toolbar; macOS's own items retitle themselves); and a validator retitling an
// item (Mute / Unmute) into the live native menu.  The checks are spread over run-loop turns, so a
// window that animates into full screen has had time to.  On the web (the node rig) the steps run
// straight through.
#import <Stdio.xc>
#import "UXPlatform.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXMenu.xc"
#import "UXToolbar.xc"
#import "UXShortcuts.xc"
#import "UXGeometry.xc"
#import "UXGraphics.xc"
#if ARCH_wasm32
extern i32 ux_test_menu_title(i32 t, i32 j, u8* buf, i32 cap);
#endif

class Pane : UXView
    {
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        g.fillRectRGB(self.bounds(), (i32)200, (i32)200, (i32)210);
        }
    }

UXApplication* gApp;
UXWindow* gW;
UXMenuBar* gBar;
UXToolbar* gTb;
Pane* gBody;
UXMenuItem* gFull;
UXMenuItem* gToolbarItem;
UXMenuItem* gMute;
bool gMuted;
UXRect gBody0;
UXRect gBodyHidden;
i32 gWinTop0;
bool gApple;
i32 gFails;
i32 gTurn;
i32 gStep;

void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? "ok  " : "FAIL", what);
    if (!ok)
        {
        gFails = gFails + (i32)1;
        }
    }
bool startsWith(u8* s, u8* p)
    {
    i32 i = (i32)0;
    while (p[i] != (u8)0)
        {
        if (s[i] != p[i])
            {
            return false;
            }
        i = i + (i32)1;
        }
    return true;
    }
// Where an item is in the bar: its menu's ordinal and its place in that menu's flattened items.
i32 gT;
i32 gJ;
void place(UXMenuItem* it)
    {
    gT = (i32)-1;
    gJ = (i32)-1;
    for (u32 m = (u32)0; m < gBar.menus.count(); m = m + (u32)1)
        {
        UXMenu* mn = (UXMenu*)gBar.menus.get(m);
        if (mn.flatItems == (Array<UXMenuItem>*)0)
            {
            continue;
            }
        for (u32 j = (u32)0; j < mn.flatItems.count(); j = j + (u32)1)
            {
            if ((UXMenuItem*)mn.flatItems.get(j) == it)
                {
                gT = (i32)m;
                gJ = (i32)j;
                }
            }
        }
    }
// The item's title as the live native menu shows it (Win32's label carries its shortcut after a tab).
u8* nativeTitle(UXMenuItem* it)
    {
    place(it);
#if UX_PLATFORM_WIN32
    return ((UXWin32Driver*)(Object*)gDriver).testMenuTitle(gBar.tree, gT, gJ);
#elif UX_PLATFORM_GTK
    return ((UXGtkDriver*)(Object*)gDriver).testMenuTitle(gBar.tree, gT, gJ);
#elif UX_PLATFORM_APPKIT
    return ((UXAppKitDriver*)(Object*)gDriver).testMenuTitle(gBar.tree, gT, gJ);
#elif ARCH_wasm32
    u8* buf = (u8*)malloc((u32)256);
    buf[0] = (u8)0;
    ux_test_menu_title(gT, gJ, buf, (i32)256);
    return buf;
#else
    return it.title;
#endif
    }
// The window's top edge on the screen, or -1 where the backend does not say.
i32 nativeTop(void)
    {
    callback f bool(i32 h, i32* x, i32* y, i32* w, i32* hh) = &gDriver.windowGetFrame;
    i32 x = (i32)0;
    i32 y = (i32)0;
    i32 w = (i32)0;
    i32 h = (i32)0;
    if (f && f(gW.handle, &x, &y, &w, &h))
        {
        return y;
        }
    return (i32)-1;
    }
bool validate(UXMenuItem* it)
    {
    if (it == gMute)
        {
        it.setTitle(gMuted ? (u8*)"Unmute" : (u8*)"Mute");
        }
    return it.enabled;
    }
void opens(void)
    {
    gBar.validateMenu((i32)-1); // what a menu's opening asks for, on every backend
    }

void turn(void)
    {
    gTurn = gTurn + (i32)1;
    if (gTurn % (i32)15 != (i32)0) // about 1.5 s a step: full screen animates on macOS
        {
        return;
        }
    gStep = gStep + (i32)1;
    if (gStep == (i32)1)
        {
        Stdio.printf("-- UXWindow: full screen\n");
        ck(UXWindow.canFullScreen(), "this platform has full screen");
        ck(!gW.isFullScreen(), "a new window is not full screen");
        gW.setFullScreen(true);
        }
    else if (gStep == (i32)2)
        {
        ck(gW.isFullScreen(), "setFullScreen(true): isFullScreen");
        gW.toggleFullScreen();
        }
    else if (gStep == (i32)3)
        {
        ck(!gW.isFullScreen(), "toggleFullScreen(): out of full screen again");
        Stdio.printf("-- the \"fullscreen\" role, with no action of its own\n");
        gApp.setKeyWindow(gW);
        opens();
        if (!gApple)
            {
            ck(UXStr.same(gFull.title, (u8*)"Enter Full Screen") && gFull.enabled, "as the menu opens: \"Enter Full Screen\", enabled");
            ck(startsWith(nativeTitle(gFull), (u8*)"Enter Full Screen"), "...in the live native menu too");
            }
        gFull.fire();
        }
    else if (gStep == (i32)4)
        {
        ck(gW.isFullScreen(), "the item takes the key window into full screen");
        opens();
        if (!gApple)
            {
            ck(UXStr.same(gFull.title, (u8*)"Exit Full Screen"), "as the menu opens again: \"Exit Full Screen\"");
            ck(startsWith(nativeTitle(gFull), (u8*)"Exit Full Screen"), "...in the live native menu too");
            }
        gFull.fire();
        }
    else if (gStep == (i32)5)
        {
        ck(!gW.isFullScreen(), "the item again: out of full screen");
        Stdio.printf("-- UXWindow: the toolbar shown or hidden\n");
        gBody0 = gBody.frame();
        gWinTop0 = nativeTop();
        ck(gW.hasToolbar() && gW.isToolbarVisible(), "the window has a toolbar, shown");
        gW.setToolbarVisible(false);
        }
    else if (gStep == (i32)6)
        {
        ck(!gW.isToolbarVisible(), "setToolbarVisible(false): isToolbarVisible is false");
        UXRect b = gBody.frame();
        if (UXWindow.toolbarInChrome() && gW.isToolbarVisible() == false && !gTb.isHidden())
            {
            ck(b.y == gBody0.y && (i32)b.h > (i32)gBody0.h, "the toolbar is in the title bar: the content takes its room, its top where it was");
            ck(gWinTop0 < (i32)0 || nativeTop() == gWinTop0, "...and the window stays where it is");
            }
        else
            {
            ck(gTb.isHidden(), "the toolbar view is hidden");
            ck((i32)b.y == (i32)gBody0.y - (i32)gTb.frame().h, "the content below moves up into its room");
            }
        gBodyHidden = b;
        gW.setToolbarVisible(true);
        }
    else if (gStep == (i32)7)
        {
        UXRect b = gBody.frame();
        ck(gW.isToolbarVisible(), "setToolbarVisible(true): shown again");
        // the window's own layout may have run in between (Win32's menu bar takes room after open), so the
        // two frames are compared with each other: the same bottom edge, the height apart by the toolbar's
        if (UXWindow.toolbarInChrome() && !gTb.isHidden())
            {
            // in the title bar: the window kept its frame, so the content grew at its bottom while the
            // toolbar was hidden and now has its first frame again
            ck(b.y == gBody0.y && b.h == gBody0.h && (i32)gBodyHidden.h > (i32)b.h,
               "...and the content back where it was: it had grown by the toolbar's height while it was hidden");
            }
        else
            {
            ck(b.y == gBody0.y && (i32)b.y + (i32)b.h == (i32)gBodyHidden.y + (i32)gBodyHidden.h && (i32)gBodyHidden.h == (i32)b.h + (i32)gTb.frame().h,
               "...and the content back where it was: it had grown by the toolbar's height while it was hidden");
            }
        Stdio.printf("-- the \"toggleToolbar\" role\n");
        opens();
        if (!gApple)
            {
            ck(UXStr.same(gToolbarItem.title, (u8*)"Hide Toolbar"), "as the menu opens: \"Hide Toolbar\"");
            }
        gToolbarItem.fire();
        }
    else if (gStep == (i32)8)
        {
        ck(!gW.isToolbarVisible(), "the item hides the key window's toolbar");
        opens();
        if (!gApple)
            {
            ck(UXStr.same(gToolbarItem.title, (u8*)"Show Toolbar"), "as the menu opens again: \"Show Toolbar\"");
            ck(startsWith(nativeTitle(gToolbarItem), (u8*)"Show Toolbar"), "...in the live native menu too");
            }
        gToolbarItem.fire();
        }
    else if (gStep == (i32)9)
        {
        ck(gW.isToolbarVisible(), "the item again shows it");
        Stdio.printf("-- a validator retitles an item\n");
        opens();
        ck(UXStr.same(gMute.title, (u8*)"Mute") && startsWith(nativeTitle(gMute), (u8*)"Mute"), "\"Mute\" while not muted");
        gMuted = true;
        opens();
        ck(UXStr.same(gMute.title, (u8*)"Unmute"), "muted: the validator retitles it \"Unmute\" as the menu opens");
        ck(startsWith(nativeTitle(gMute), (u8*)"Unmute"), "...and the live native menu shows \"Unmute\"");
        gMuted = false;
        opens();
        ck(startsWith(nativeTitle(gMute), (u8*)"Mute"), "back to \"Mute\"");
        Stdio.printf(gFails == (i32)0 ? "PASS: view menu (full screen, toolbar, retitling) on %s\n" : "FAIL: %d view-menu check(s) on %s\n", UXPlatform.name(), gFails);
        gApp.stop();
        }
    }

class Delegate : Object<UXApplicationDelegate>
    {
    i32 applicationDidStart(UXApplication* app)
        {
        gApple = UXStr.same(UXShortcuts.family(), (u8*)"apple");
        UXView* root = new UXView();
        gW = new UXWindow();
        gW.open((u8*)"view menu", UXGeom.make((i16)80, (i16)80, (i16)420, (i16)300), root);
        app.addWindow(gW);
        gTb = new UXToolbar();
        gTb.addItem((u8*)"one", (u8*)"One", (i32)1, (i16)60);
        gTb.addItem((u8*)"two", (u8*)"Two", (i32)2, (i16)60);
        root.addSubview(gTb, UXGeom.make((i16)0, (i16)0, (i16)420, (i16)36));
        gTb.setAutoresizeMask((i32)UX_FLEX_WIDTH);
        gBody = new Pane();
        root.addSubview(gBody, UXGeom.make((i16)0, (i16)36, (i16)420, (i16)264));
        gBody.setAutoresizeMask((i32)UX_FLEX_WIDTH | (i32)UX_FLEX_HEIGHT);
        gW.displayAll();
        gBar = new UXMenuBar();
        UXMenu* view = gBar.addMenu((u8*)"View");
        gToolbarItem = view.addItem((u8*)"Hide Toolbar", (callback void(UXMenuItem * sender))0).setRole((u8*)"toggleToolbar");
        gFull = view.addItem((u8*)"Enter Full Screen", (callback void(UXMenuItem * sender))0).setRole((u8*)"fullscreen");
        gMute = view.addItem((u8*)"Mute", (callback void(UXMenuItem * sender))0);
        gMute.setIdent((u8*)"message.mute");
        gBar.setValidator(&validate);
        app.setMenuBar(gBar);
        app.everyTurn(&turn, (i32)100);
        return (i32)0;
        }
    }
void main(void)
    {
    UXApplication* app = new UXApplication();
    gApp = app;
#if ARCH_wasm32
    Delegate* d = new Delegate();
    d.applicationDidStart(app);
    while (gStep < (i32)9)
        {
        gTurn = gTurn + (i32)14;
        turn();
        }
#else
    app.setDelegate(new Delegate());
    app.run();
#endif
    }
