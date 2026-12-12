// test_appkit_submenu.xc — submenus on AppKit (UXMenu.addSubmenu), headless: Message ▸ Snooze ▸ (with
// a second level, More ▸) and Remind Me ▸ in the menu bar, and a context menu with a submenu.  Checked:
// each item in its own NSMenu, nested; picks by title fire the right item, an item after the submenus
// included (the ordinals line up); a submenu item's key equivalent fires from the menu bar; enabling
// and checking reach a nested item; a submenu with nothing enabled shows its item disabled; the
// context menu nests and its pick fires.
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXMenu.xc"
#import "UXGeometry.xc"

i32 ux_ak_test_menu_item_state(u8* title, u8* out, i32 cap);
i32 ux_ak_test_menubar_pick(u8* title);
i32 ux_ak_test_menu_press(i32 key, i32 cmd, i32 shift);
void ux_ak_test_menu_pick(i32 i);
u8* ux_ak_test_menu_titles(void);

i32 gFails;
u8 gFired[512];
i32 gFiredLen;
void ck(u8* what, bool ok)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + (i32)1;
        }
    }
bool same(u8* a, u8* b)
    {
    i32 i = (i32)0;
    while (a[i] != (u8)0 && a[i] == b[i])
        {
        i = i + (i32)1;
        }
    return a[i] == b[i];
    }
// an item's state natively, and the menu it is in
bool state(u8* title, i32 want, u8* inMenu)
    {
    u8 menu[128];
    i32 s = ux_ak_test_menu_item_state(title, &menu[0], (i32)128);
    Stdio.printf("    (%s: state %d in %s)\n", title, s, &menu[0]);
    return s == want && same(&menu[0], inMenu);
    }
class Controller : Object<UXApplicationDelegate>
    {
    UXMenuItem* weekend;
    UXMenuItem* custom;
    UXMenuItem* threeDays;
    UXMenuItem* aWeek;
    void fired(UXMenuItem* s)
        {
        // the titles fired, in order, "|" between
        i32 i = (i32)0;
        if (gFiredLen > (i32)0 && gFiredLen < (i32)500)
            {
            gFired[gFiredLen] = (u8)'|';
            gFiredLen = gFiredLen + (i32)1;
            }
        while (s.title[i] != (u8)0 && gFiredLen < (i32)500)
            {
            gFired[gFiredLen] = s.title[i];
            gFiredLen = gFiredLen + (i32)1;
            i = i + (i32)1;
            }
        gFired[gFiredLen] = (u8)0;
        }
    i32 applicationDidStart(UXApplication* app)
        {
        UXWindow* win = new UXWindow();
        UXView* content = new UXView();
        win.open((u8*)"Submenus", UXGeom.make((i16)80, (i16)80, (i16)300, (i16)200), content);
        app.addWindow(win);
        UXMenuBar* bar = new UXMenuBar();
        UXMenu* message = bar.addMenu((u8*)"Message");
        message.addItem((u8*)"Mark Read", &self.fired);
        UXMenu* snooze = message.addSubmenu((u8*)"Snooze");
        snooze.addItem((u8*)"Later Today", &self.fired).setShortcut((u8)'L', true);
        snooze.addItem((u8*)"Tomorrow Morning", &self.fired);
        weekend = snooze.addItem((u8*)"the Weekend", &self.fired);
        weekend.enabled = false;
        snooze.addSeparator();
        UXMenu* more = snooze.addSubmenu((u8*)"More");
        custom = more.addItem((u8*)"Custom", &self.fired);
        snooze.addItem((u8*)"Next Week", &self.fired);
        UXMenu* remind = message.addSubmenu((u8*)"Remind Me");
        threeDays = remind.addItem((u8*)"3 Days", &self.fired);
        aWeek = remind.addItem((u8*)"a Week", &self.fired);
        message.addItem((u8*)"Archive", &self.fired);
        app.setMenuBar(bar);
        // nested natively, each item in its own menu
        ck((u8*)"Snooze is a submenu's item in Message, enabled", state((u8*)"Snooze", (i32)6, (u8*)"Message"));
        ck((u8*)"Later Today is in Snooze", state((u8*)"Later Today", (i32)5, (u8*)"Snooze"));
        ck((u8*)"More is a submenu's item in Snooze; Custom is in More (two levels)",
           state((u8*)"More", (i32)6, (u8*)"Snooze") && state((u8*)"Custom", (i32)5, (u8*)"More"));
        ck((u8*)"the Weekend is disabled", state((u8*)"the Weekend", (i32)1, (u8*)"Snooze"));
        ck((u8*)"3 Days is in Remind Me; Archive is back in Message",
           state((u8*)"3 Days", (i32)5, (u8*)"Remind Me") && state((u8*)"Archive", (i32)5, (u8*)"Message"));
        // picks: a nested item, a second-level one, the item after the submenus; a disabled one does nothing
        ck((u8*)"picking Next Week, Custom and Archive", ux_ak_test_menubar_pick((u8*)"Next Week") == (i32)1
           && ux_ak_test_menubar_pick((u8*)"Custom") == (i32)1 && ux_ak_test_menubar_pick((u8*)"Archive") == (i32)1);
        ck((u8*)"the Weekend cannot be picked", ux_ak_test_menubar_pick((u8*)"the Weekend") == (i32)0);
        // a submenu item's key equivalent, from the menu bar
        ck((u8*)"Shift-Command-L is taken by the menu bar", ux_ak_test_menu_press((i32)'L', (i32)1, (i32)1) == (i32)1);
        // enabling and checking reach a nested item
        bar.setItemEnabled(weekend, true);
        bar.setItemChecked(custom, true);
        ck((u8*)"the Weekend enabled; Custom checked", state((u8*)"the Weekend", (i32)5, (u8*)"Snooze")
           && state((u8*)"Custom", (i32)13, (u8*)"More"));
        // nothing enabled in Remind Me: its item disabled; one back: enabled
        bar.setItemEnabled(threeDays, false);
        bar.setItemEnabled(aWeek, false);
        ck((u8*)"Remind Me disabled while none of its items is", state((u8*)"Remind Me", (i32)2, (u8*)"Message"));
        bar.setItemEnabled(aWeek, true);
        ck((u8*)"...and enabled again with one", state((u8*)"Remind Me", (i32)6, (u8*)"Message"));
        // a context menu with a submenu: nested, and its pick fires (the test answers with an ordinal)
        UXMenu* ctx = new UXMenu();
        ctx.addItem((u8*)"Flag", &self.fired);
        UXMenu* later = ctx.addSubmenu((u8*)"Remind Me");
        later.addItem((u8*)"Tomorrow", &self.fired);
        later.addItem((u8*)"in 3 Days", &self.fired);
        ctx.addItem((u8*)"Delete", &self.fired);
        ux_ak_test_menu_pick((i32)3); // Flag, Remind Me, Tomorrow, in 3 Days, end, Delete
        ck((u8*)"a context menu's nested item picked", ctx.popUp(win.handle, (i32)20, (i32)20));
        u8* tt = ux_ak_test_menu_titles();
        Stdio.printf("    (context menu as built: %s)\n", tt);
        ck((u8*)"...its entries nested: Flag|Remind Me>|Tomorrow|in 3 Days|<|Delete", same(tt, (u8*)"Flag|Remind Me>|Tomorrow|in 3 Days|<|Delete"));
        ux_ak_post_quit();
        return (i32)0;
        }
    }
void main(void)
    {
    gFiredLen = (i32)0;
    gFired[0] = (u8)0;
    Controller* c = new Controller();
    UXApplication* app = new UXApplication();
    app.setDriver(new UXAppKitDriver());
    app.setHeadless(true);
    app.setDelegate(c);
    app.run();
    // every pick arrives as an event the run loop handles before it quits, in the order made: the
    // menu bar's, the key's, then the context menu's
    Stdio.printf("    (fired: %s)\n", &gFired[0]);
    ck((u8*)"fired: Next Week, Custom, Archive, Later Today (the key), then in 3 Days (the context menu's pick, posted to the run loop)",
       same(&gFired[0], (u8*)"Next Week|Custom|Archive|Later Today|in 3 Days"));
    Stdio.printf(gFails == (i32)0 ? "PASS: submenus (AppKit)\n" : "FAIL: %d check(s)\n", gFails);
    }
