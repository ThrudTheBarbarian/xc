// test_submenu_native.xc — submenus on the mobile platforms (UXMenu.addSubmenu): Message ▸ Snooze ▸
// (with More ▸ inside) and Remind Me ▸ in the menus hanging from the "more" button — UIMenu children on
// iOS (ios-submenu), PopupMenus on Android (android-submenu, -D TABLE_ANDROID; Android menus nest one
// level, so a submenu below a title opens a menu of its own) — and a context menu with a submenu.
// Checked: where each item sits, a disabled item staying disabled, state changes reaching the nested
// items, picks firing (on Android a REAL one: the gate taps the button, Message, Snooze ›, then Next
// Week, through uiautomator), and the context menu's nesting and nested pick.
#import <Stdio.xc>
#if TABLE_ANDROID
#import "UXAndroidDriver.xc"
#else
#import "UXIosDriver.xc"
#endif
#import "UXWindow.xc"
#import "UXMenu.xc"

i32 gFails;
#if TABLE_ANDROID
extern i32 ux_and_test_menu_item(i32 t, i32 j);
extern i32 ux_and_test_menu_where(i32 t, i32 j, u8* out, i32 cap);
extern void ux_and_test_popup_pick(i32 pick);
extern i32 ux_and_test_popup_titles(u8* out, i32 cap);
extern void ux_and_quit(i32 rc);
extern void ux_and_test_watchdog(i32 ms, i32 rc);
extern void ux_and_test_call_later(pointer fn, i32 ms);
i32 mItem(i32 t, i32 j) { return ux_and_test_menu_item(t, j); }
i32 mWhere(i32 t, i32 j, u8* out) { return ux_and_test_menu_where(t, j, out, (i32)128); }
void tWatchdog(void) { ux_and_test_watchdog((i32)30000, (i32)2); }
void tLater(pointer fn, i32 ms) { ux_and_test_call_later(fn, ms); }
void tQuit(i32 rc) { ux_and_quit(rc); }
#else
extern i32 ux_ios_test_menu_item(i32 t, i32 j);
extern i32 ux_ios_test_menu_where(i32 t, i32 j, u8* out, i32 cap);
extern void ux_ios_test_menu_pick(i32 t, i32 j);
extern void ux_ios_test_popup_pick(i32 i);
extern u8* ux_ios_test_popup_titles(void);
extern void ux_ios_quit(i32 rc);
extern void ux_ios_test_watchdog(i32 ms, i32 rc);
extern void ux_ios_test_call_later(pointer fn, i32 ms);
i32 mItem(i32 t, i32 j) { return ux_ios_test_menu_item(t, j); }
i32 mWhere(i32 t, i32 j, u8* out) { return ux_ios_test_menu_where(t, j, out, (i32)128); }
void tWatchdog(void) { ux_ios_test_watchdog((i32)30000, (i32)2); }
void tLater(pointer fn, i32 ms) { ux_ios_test_call_later(fn, ms); }
void tQuit(i32 rc) { ux_ios_quit(rc); }
#endif
void finish(void)
    {
    tQuit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }
void ck(u8* what, bool ok)
    {
    Stdio.printf(ok ? (u8*)"  ok   %s\n" : (u8*)"  FAIL %s\n", what);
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
void verdict(void)
    {
    Stdio.printf(gFails == (i32)0 ? "PASS: submenus are the platform's own -- nesting, state, picks\n" : "FAIL: %d\n", gFails);
    tLater((pointer)&finish, (i32)2500);
    }

u8 gFired[512];
i32 gFiredLen;
class Ctl : Object
    {
    void fired(UXMenuItem* s)
        {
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
        Stdio.printf("menu: %s fired\n", s.title);
        }
    }
Ctl* gCtl;
UXMenuBar* gBar;
UXWindow* gWin;
UXMenu* gCtx;
u8 gPath[128];

#if TABLE_ANDROID
void afterContext(void)
    {
    ux_and_test_popup_titles(&gPath[0], (i32)128);
    ck((u8*)"the context menu holds Remind Me > (Tomorrow, in 3 Days)", same(&gPath[0], (u8*)"Flag|Remind Me>|Tomorrow|in 3 Days|<|Delete"));
    ck((u8*)"...and its nested pick fired in 3 Days", same(&gFired[0], (u8*)"Next Week|in 3 Days"));
    verdict();
    }
void afterRealTaps(void)
    {
    ck((u8*)"REAL taps on the button, Message, Snooze, then Next Week fire Next Week", same(&gFired[0], (u8*)"Next Week"));
    ux_and_test_popup_pick((i32)3);
    gCtx.popUp(gWin.handle, (i32)40, (i32)40);
    tLater((pointer)&afterContext, (i32)1500);
    }
#endif

void testBody(void)
    {
    gFails = (i32)0;
    gFiredLen = (i32)0;
    gFired[0] = (u8)0;
    tWatchdog();
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    if (!gDriver.boot(&sw, &sh))
        {
        Stdio.printf("FAIL: boot\n");
        tQuit((i32)1);
        return;
        }
    gWin = new UXWindow();
    gWin.open((u8*)"submenus", UXGeom.make((i16)0, (i16)0, (i16)sw, (i16)sh), new UXView());
    UXApplication* app = new UXApplication();
    app.running = true;
    gApp = app;
    app.addWindow(gWin);
    gCtl = new Ctl();
    gBar = new UXMenuBar();
    // flat ordinals: 0 Mark Read, 1 Snooze >, 2 Later Today, 3 Tomorrow Morning, 4 the Weekend, 5 -,
    // 6 More >, 7 Custom, 8 <, 9 Next Week, 10 <, 11 Remind Me >, 12 3 Days, 13 a Week, 14 <, 15 Archive
    UXMenu* message = gBar.addMenu((u8*)"Message");
    message.addItem((u8*)"Mark Read", &gCtl.fired);
    UXMenu* snooze = message.addSubmenu((u8*)"Snooze");
    snooze.addItem((u8*)"Later Today", &gCtl.fired);
    snooze.addItem((u8*)"Tomorrow Morning", &gCtl.fired);
    UXMenuItem* weekend = snooze.addItem((u8*)"the Weekend", &gCtl.fired);
    weekend.enabled = false;
    snooze.addSeparator();
    UXMenu* more = snooze.addSubmenu((u8*)"More");
    UXMenuItem* custom = more.addItem((u8*)"Custom", &gCtl.fired);
    snooze.addItem((u8*)"Next Week", &gCtl.fired);
    UXMenu* remind = message.addSubmenu((u8*)"Remind Me");
    UXMenuItem* threeDays = remind.addItem((u8*)"3 Days", &gCtl.fired);
    UXMenuItem* aWeek = remind.addItem((u8*)"a Week", &gCtl.fired);
    message.addItem((u8*)"Archive", &gCtl.fired);
    app.setMenuBar(gBar);
    gCtx = new UXMenu();
    gCtx.addItem((u8*)"Flag", &gCtl.fired);
    UXMenu* later = gCtx.addSubmenu((u8*)"Remind Me");
    later.addItem((u8*)"Tomorrow", &gCtl.fired);
    later.addItem((u8*)"in 3 Days", &gCtl.fired);
    gCtx.addItem((u8*)"Delete", &gCtl.fired);
    gWin.displayAll();

    ck((u8*)"Custom sits in Message > Snooze > More", mWhere((i32)0, (i32)7, &gPath[0]) != (i32)0 && same(&gPath[0], (u8*)"Message>Snooze>More"));
    ck((u8*)"...Next Week in Message > Snooze", mWhere((i32)0, (i32)9, &gPath[0]) != (i32)0 && same(&gPath[0], (u8*)"Message>Snooze"));
    ck((u8*)"...a Week in Message > Remind Me", mWhere((i32)0, (i32)13, &gPath[0]) != (i32)0 && same(&gPath[0], (u8*)"Message>Remind Me"));
    ck((u8*)"...Archive after the submenus, in Message", mWhere((i32)0, (i32)15, &gPath[0]) != (i32)0 && same(&gPath[0], (u8*)"Message"));
    ck((u8*)"the Weekend shows disabled", mItem((i32)0, (i32)4) == (i32)5);
    gBar.setItemChecked(custom, true);
    ck((u8*)"a check reaches the second-level item", mItem((i32)0, (i32)7) == (i32)3);
    gBar.setItemEnabled(threeDays, false);
    gBar.setItemEnabled(aWeek, false);
    ck((u8*)"disabling Remind Me's items reaches them", mItem((i32)0, (i32)12) == (i32)5 && mItem((i32)0, (i32)13) == (i32)5);
#if TABLE_ANDROID
    ck((u8*)"...and Remind Me itself shows disabled", (mItem((i32)0, (i32)11) & (i32)12) == (i32)12);
    gBar.setItemEnabled(aWeek, true);
    ck((u8*)"...enabling one enables it again", (mItem((i32)0, (i32)11) & (i32)4) == (i32)0);
    Stdio.printf("MENUREADY\n");
    tLater((pointer)&afterRealTaps, (i32)16000);
#else
    ux_ios_test_menu_pick((i32)0, (i32)9);
    ux_ios_test_menu_pick((i32)0, (i32)7);
    ux_ios_test_menu_pick((i32)0, (i32)4);
    ux_ios_test_menu_pick((i32)0, (i32)15);
    ck((u8*)"picks fire Next Week, Custom (a second level) and Archive; the Weekend does not", same(&gFired[0], (u8*)"Next Week|Custom|Archive"));
    gFiredLen = (i32)0;
    gFired[0] = (u8)0;
    ux_ios_test_popup_pick((i32)3);
    gCtx.popUp(gWin.handle, (i32)40, (i32)40);
    ck((u8*)"the context menu holds Remind Me > (Tomorrow, in 3 Days)", same(ux_ios_test_popup_titles(), (u8*)"Flag|Remind Me>|Tomorrow|in 3 Days|<|Delete"));
    ck((u8*)"...and its nested pick fired in 3 Days", same(&gFired[0], (u8*)"in 3 Days"));
    verdict();
#endif
    }

void main(void)
    {
#if TABLE_ANDROID
    gDriver = new UXAndroidDriver();
    ux_and_set_entry((pointer)&testBody);
    ux_and_shell_run();
#else
    gDriver = new UXIosDriver();
    ux_ios_set_entry((pointer)&testBody);
    ux_ios_shell_run();
#endif
    }
