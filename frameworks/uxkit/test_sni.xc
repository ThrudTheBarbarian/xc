// test_sni.xc — UXStatusItem on the Linux tray (run_gtk_tray.sh): a StatusNotifierItem
// (org.kde.StatusNotifierItem) and its menu (com.canonical.dbusmenu) on a private session bus, with
// tools/fake_tray.py as the watcher and tray host.  The host checks the item's properties and picture,
// reads the menu's layout, clicks its items (Event), fires the item (Activate, SecondaryActivate), has
// the app hide, show and redraw it, and watches the signals; the app fires its actions and prints
// what they did.  Both sides print PASS when everything they saw was right.
#import <Stdio.xc>
#import "UXGtkDriver.xc"
#import "UXApplication.xc"
#import "UXStatusItem.xc"
#import "UXImage.xc"
#import "UXMenu.xc"
#import "RunLoop.xc"
#import <PlatformCore.xc>

i32 gFails;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + (i32)1;
        }
    }

class Picks : Object
    {
    UXStatusItem* s;
    UXMenu* m;
    UXMenuItem* showCount;
    UXMenuItem* quitItem;
    UXImage* im2;
    UXApplication* app;
    i32 opens;
    i32 details;
    i32 locked;
    i32 clicks;
    i32 arms;
    i32 quits;
    // Open: the tooltip and count change (signals), and the Quit item's title changes in place (only the
    // host asking for the menu again can see that).
    void openIt(UXMenuItem* it)
        {
        opens = opens + (i32)1;
        s.setToolTip((u8*)"opened once");
        s.setCount((i32)4);
        quitItem.title = (u8*)"Quit Now";
        }
    // Show Count: a checked toggle, turned off; the menu is pushed again (LayoutUpdated).
    void toggleIt(UXMenuItem* it)
        {
        showCount.checked = !showCount.checked;
        s.setMenu(m);
        }
    void detailsIt(UXMenuItem* it)
        {
        details = details + (i32)1;
        s.setToolTip((u8*)"details");
        }
    void lockedIt(UXMenuItem* it)
        {
        locked = locked + (i32)1;
        s.setToolTip((u8*)"locked");
        }
    // Arm Click: onClick set, so a primary click is the item's own from now on (ItemIsMenu false).
    void armIt(UXMenuItem* it)
        {
        arms = arms + (i32)1;
        s.onClick = &self.clicked;
        }
    void hideIt(UXMenuItem* it)
        {
        s.hide();
        }
    void showIt(UXMenuItem* it)
        {
        s.show();
        }
    void swapIt(UXMenuItem* it)
        {
        s.setImage(im2, false);
        }
    void clicked(UXStatusItem* st)
        {
        clicks = clicks + (i32)1;
        s.setBadge((u8*)0);
        s.setToolTip(clicks == (i32)1 ? (u8*)"clicked 1" : (u8*)"clicked 2");
        }
    void quitIt(UXMenuItem* it)
        {
        quits = quits + (i32)1;
        s.remove();
        Stdio.printf("-- the app's side\n");
        ck(opens == (i32)1 && details == (i32)1 && locked == (i32)0 && clicks == (i32)2 && arms == (i32)1 && quits == (i32)1,
           "the actions fired as the host chose: Open, Details, Arm Click, Quit, two clicks; not Locked");
        Stdio.printf(gFails == (i32)0 ? "PASS: tray app\n" : "FAIL: %d check(s)\n", gFails);
        if (app != (UXApplication*)0)
            {
            app.quit((i32)0);
            }
        }
    }

class Tray : Object<UXApplicationDelegate>
    {
    Picks* pick;
    i32 applicationDidStart(UXApplication* a)
        {
        UXStatusItem* item = UXStatusItem.make();
        if (item.ident <= (i32)0)
            {
            Stdio.printf("FAIL: no tray item (no session bus)\n");
            a.quit((i32)1);
            return (i32)0;
            }
        UXImage* im = UXImage.make((i32)16, (i32)16);
        UXImage* im2 = UXImage.make((i32)16, (i32)16);
        for (i32 i = (i32)0; i < (i32)256; i = i + (i32)1)
            {
            im.px[i] = (u32)$FF204080;
            im2.px[i] = (u32)$FF112233;
            }
        item.setImage(im, false);
        item.setCount((i32)3);
        item.setToolTip((u8*)"3 unread");
        item.setAccessibilityLabel((u8*)"Mail");
        pick = new Picks();
        pick.s = item;
        pick.im2 = im2;
        pick.app = a;
        UXMenu* m = new UXMenu();
        m.addItem((u8*)"Open", &pick.openIt);
        m.addSeparator();
        UXMenuItem* sc = m.addItem((u8*)"Show Count", &pick.toggleIt);
        sc.checked = true;
        UXMenu* sub = m.addSubmenu((u8*)"More");
        sub.addItem((u8*)"Details", &pick.detailsIt);
        sub.addSeparator();
        UXMenuItem* lk = sub.addItem((u8*)"Locked", &pick.lockedIt);
        lk.enabled = false;
        m.addItem((u8*)"Arm Click", &pick.armIt);
        m.addItem((u8*)"Hide", &pick.hideIt);
        m.addItem((u8*)"Show", &pick.showIt);
        m.addItem((u8*)"New Icon", &pick.swapIt);
        pick.showCount = sc;
        pick.quitItem = m.addItem((u8*)"Quit", &pick.quitIt);
        pick.m = m;
        item.setMenu(m);
        a.setQuitsWhenLastWindowCloses(false);
        Tray* me = self;
        RunLoop.main().after((u32)30000, block void(void) {
            Stdio.printf("FAIL: the tray app timed out waiting for the host\n");
            if (me.pick != (Picks*)0 && me.pick.app != (UXApplication*)0)
                {
                me.pick.app.quit((i32)1);
                }
        });
        return (i32)0;
        }
    }

void main(void)
    {
    gFails = (i32)0;
    gDriver = new UXGtkDriver();
    UXApplication* app = new UXApplication();
    app.setDriver(gDriver);
    gApp = app;
    app.delegate = (UXApplicationDelegate*)new Tray();
    app.run();
    }
