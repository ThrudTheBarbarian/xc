// test_gtk_submenu.xc — submenus on GTK (UXMenu.addSubmenu): Message ▸ Snooze ▸ (with a second level,
// More ▸) and Remind Me ▸ in a real GtkPopoverMenuBar over a GMenu, and a context menu's popover
// pages.  Checked through the platform's own objects: each item's action sits in the right submenus of
// the model; picks (through the actions, the path a click takes) fire a nested item, a second-level one
// and the item after the submenus (the ordinals line up); a submenu item's shortcut fires it; enabling
// and checking reach a nested item; the context menu's popover holds a page per submenu, with a way in
// and a way back, and its pick (the test's answer) fires the nested item.
#import <Stdio.xc>
#import "UXGtkDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXMenu.xc"
#import "UXGeometry.xc"

extern void ux_gtk_menu_test_activate(i32 t, i32 j);
extern i32 ux_gtk_menu_test_state(i32 t, i32 j);
extern i32 ux_gtk_menu_test_where(i32 t, i32 j, u8* out, i32 cap);
extern i32 ux_gtk_menu_test_shortcuts(i32 h, i32 fire);
extern void ux_gtk_wait_allocated(i32 handle);
extern void ux_gtk_test_menu_pick(i32 i);
extern u8* ux_gtk_test_menu_titles(void);
extern i32 ux_gtk_test_menu_pages(pointer titles, pointer flags, i32 n, u8* out, i32 cap);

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
// the menus an item is in, from its title down
bool inMenus(i32 t, i32 j, u8* want)
    {
    u8 path[128];
    i32 found = ux_gtk_menu_test_where(t, j, &path[0], (i32)128);
    Stdio.printf("    (item %d: in %s)\n", j, &path[0]);
    return found == (i32)1 && same(&path[0], want);
    }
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
        }
    }
void main(void)
    {
    UXGtkDriver* d = new UXGtkDriver();
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    if (!gDriver.boot(&sw, &sh))
        {
        Stdio.printf("SKIP: no display for gtk_init\n");
        return;
        }
    UXApplication* app = new UXApplication();
    gApp = app;
    UXWindow* win = new UXWindow();
    win.open((u8*)"Submenus", UXGeom.make((i16)80, (i16)80, (i16)300, (i16)200), new UXView());
    app.addWindow(win);
    Ctl* c = new Ctl();
    UXMenuBar* bar = new UXMenuBar();
    UXMenu* message = bar.addMenu((u8*)"Message");
    message.addItem((u8*)"Mark Read", &c.fired);                                 // 0
    UXMenu* snooze = message.addSubmenu((u8*)"Snooze");                          // 1
    snooze.addItem((u8*)"Later Today", &c.fired).setShortcut((u8)'L', false);    // 2
    snooze.addItem((u8*)"Tomorrow Morning", &c.fired);                           // 3
    UXMenuItem* weekend = snooze.addItem((u8*)"the Weekend", &c.fired);          // 4
    weekend.enabled = false;
    snooze.addSeparator();                                                       // 5
    UXMenu* more = snooze.addSubmenu((u8*)"More");                               // 6
    UXMenuItem* custom = more.addItem((u8*)"Custom", &c.fired);                  // 7, end 8
    snooze.addItem((u8*)"Next Week", &c.fired);                                  // 9, end 10
    UXMenu* remind = message.addSubmenu((u8*)"Remind Me");                       // 11
    remind.addItem((u8*)"3 Days", &c.fired);                                     // 12
    remind.addItem((u8*)"a Week", &c.fired);                                     // 13, end 14
    message.addItem((u8*)"Archive", &c.fired);                                   // 15
    app.setMenuBar(bar);
    win.displayAll();
    ux_gtk_wait_allocated(win.handle);
    ck((u8*)"Mark Read and Archive are in Message itself", inMenus((i32)0, (i32)0, (u8*)"Message") && inMenus((i32)0, (i32)15, (u8*)"Message"));
    ck((u8*)"Later Today and Next Week are in Message > Snooze", inMenus((i32)0, (i32)2, (u8*)"Message>Snooze") && inMenus((i32)0, (i32)9, (u8*)"Message>Snooze"));
    ck((u8*)"Custom is in Message > Snooze > More (two levels)", inMenus((i32)0, (i32)7, (u8*)"Message>Snooze>More"));
    ck((u8*)"a Week is in Message > Remind Me", inMenus((i32)0, (i32)13, (u8*)"Message>Remind Me"));
    ck((u8*)"the Weekend is disabled", ux_gtk_menu_test_state((i32)0, (i32)4) == (i32)0);
    ux_gtk_menu_test_activate((i32)0, (i32)9);
    ux_gtk_menu_test_activate((i32)0, (i32)7);
    ux_gtk_menu_test_activate((i32)0, (i32)15);
    ux_gtk_menu_test_activate((i32)0, (i32)4); // disabled: nothing
    ux_gtk_menu_test_shortcuts(win.handle, (i32)0); // the first (and only) shortcut: Later Today
    Stdio.printf("    (fired: %s)\n", &gFired[0]);
    ck((u8*)"picks fire Next Week, Custom, Archive; the shortcut Later Today; the Weekend nothing",
       same(&gFired[0], (u8*)"Next Week|Custom|Archive|Later Today"));
    bar.setItemEnabled(weekend, true);
    bar.setItemChecked(custom, true);
    ck((u8*)"the Weekend enabled; Custom ticked", ux_gtk_menu_test_state((i32)0, (i32)4) == (i32)1 && ux_gtk_menu_test_state((i32)0, (i32)7) == (i32)3);
    // a context menu: its popover's pages as built, then a pick through the test's answer
    pointer tbuf = malloc((u32)6 * (u32)sizeof(pointer));
    u8** ts = (u8**)tbuf;
    i32 fs[6];
    ts[0] = (u8*)"Flag"; fs[0] = (i32)0;
    ts[1] = (u8*)"Remind Me"; fs[1] = (i32)4;
    ts[2] = (u8*)"Tomorrow"; fs[2] = (i32)0;
    ts[3] = (u8*)"in 3 Days"; fs[3] = (i32)0;
    ts[4] = (u8*)""; fs[4] = (i32)8;
    ts[5] = (u8*)"Delete"; fs[5] = (i32)0;
    u8 pages[512];
    ux_gtk_test_menu_pages(tbuf, (pointer)&fs[0], (i32)6, &pages[0], (i32)512);
    Stdio.printf("    (pages: %s)\n", &pages[0]);
    ck((u8*)"the popover has a page per menu: main (Flag, Remind Me \u203a, Delete) and Remind Me's (back, Tomorrow, in 3 Days)",
       same(&pages[0], (u8*)"p1:\u2039 Remind Me,Tomorrow,in 3 Days|main:Flag,Remind Me \u203a,Delete"));
    free(tbuf);
    UXMenu* ctx = new UXMenu();
    ctx.addItem((u8*)"Flag", &c.fired);
    UXMenu* later = ctx.addSubmenu((u8*)"Remind Me");
    later.addItem((u8*)"Tomorrow", &c.fired);
    later.addItem((u8*)"in 3 Days", &c.fired);
    ctx.addItem((u8*)"Delete", &c.fired);
    gFiredLen = (i32)0;
    gFired[0] = (u8)0;
    ux_gtk_test_menu_pick((i32)3);
    ck((u8*)"a context menu's nested item picked", ctx.popUp(win.handle, (i32)20, (i32)20) && same(&gFired[0], (u8*)"in 3 Days"));
    Stdio.printf("    (given: %s)\n", ux_gtk_test_menu_titles());
    ck((u8*)"...given as Flag|Remind Me>|Tomorrow|in 3 Days|<|Delete", same(ux_gtk_test_menu_titles(), (u8*)"Flag|Remind Me>|Tomorrow|in 3 Days|<|Delete"));
    Stdio.printf(gFails == (i32)0 ? "PASS: submenus (GTK)\n" : "FAIL: %d check(s)\n", gFails);
    }
