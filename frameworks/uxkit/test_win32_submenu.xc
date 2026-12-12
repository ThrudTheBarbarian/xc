// test_win32_submenu.xc — submenus on Win32, under Wine (UXMenu.addSubmenu): Message ▸ Snooze ▸ (with a
// second level, More ▸) and Remind Me ▸ in the menu bar, and a context menu with a submenu.  Checked
// natively: the popup HMENUs nest, each item where it belongs; picks (WM_COMMAND on the real queue) fire
// a nested item, a second-level one and the item after the submenus (the ids line up); Ctrl+L, a
// submenu item's shortcut, fires it; enabling and checking reach a nested item; a submenu whose items
// are all disabled shows its own item greyed; a context menu nests, and its pick fires.
#import <Stdio.xc>
#import "UXWin32Driver.xc"
#import "UXWin32.h.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXMenu.xc"
#import "UXGeometry.xc"

pointer GetMenu(pointer hwnd);
pointer GetSubMenu(pointer menu, i32 pos);
i32 GetMenuStringA(pointer menu, u32 id, u8* buf, i32 cap, u32 flags);
u32 GetMenuState(pointer menu, u32 id, u32 flags);
i32 DestroyMenu(pointer menu);
i32 SetKeyboardState(u8* keys);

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
// the title at position `pos` of `menu` is `want`
bool titled(pointer menu, i32 pos, u8* want)
    {
    u8 txt[64];
    txt[0] = (u8)0;
    GetMenuStringA(menu, (u32)pos, &txt[0], (i32)64, (u32)MF_BYPOSITION);
    // the shortcut after a tab is not the title
    for (i32 i = (i32)0; txt[i] != (u8)0; i = i + (i32)1)
        {
        if (txt[i] == (u8)9)
            {
            txt[i] = (u8)0;
            }
        }
    return same(&txt[0], want);
    }
class Controller : Object<UXApplicationDelegate>
    {
    UXWin32Driver* drv;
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
    i32 applicationDidStart(UXApplication* app)
        {
        UXWindow* win = new UXWindow();
        UXView* content = new UXView();
        win.open((u8*)"Submenus", UXGeom.make((i16)80, (i16)80, (i16)300, (i16)200), content);
        app.addWindow(win);
        UXMenuBar* bar = new UXMenuBar();
        UXMenu* message = bar.addMenu((u8*)"Message");
        message.addItem((u8*)"Mark Read", &self.fired);                      // 0
        UXMenu* snooze = message.addSubmenu((u8*)"Snooze");                   // 1
        snooze.addItem((u8*)"Later Today", &self.fired).setShortcut((u8)'L', false); // 2
        snooze.addItem((u8*)"Tomorrow Morning", &self.fired);                 // 3
        UXMenuItem* weekend = snooze.addItem((u8*)"the Weekend", &self.fired); // 4
        weekend.enabled = false;
        snooze.addSeparator();                                                // 5
        UXMenu* more = snooze.addSubmenu((u8*)"More");                        // 6
        UXMenuItem* custom = more.addItem((u8*)"Custom", &self.fired);        // 7, end 8
        snooze.addItem((u8*)"Next Week", &self.fired);                        // 9, end 10
        UXMenu* remind = message.addSubmenu((u8*)"Remind Me");                // 11
        UXMenuItem* threeDays = remind.addItem((u8*)"3 Days", &self.fired);   // 12
        UXMenuItem* aWeek = remind.addItem((u8*)"a Week", &self.fired);       // 13, end 14
        message.addItem((u8*)"Archive", &self.fired);                         // 15
        app.setMenuBar(bar);
        pointer hwnd = drv.windowNative(win.handle);
        pointer barMenu = GetMenu(hwnd);
        pointer msg = GetSubMenu(barMenu, (i32)0);
        pointer sz = GetSubMenu(msg, (i32)1);
        pointer mo = sz != (pointer)0 ? GetSubMenu(sz, (i32)4) : (pointer)0;
        pointer rm = GetSubMenu(msg, (i32)2);
        ck((u8*)"Message holds Mark Read, Snooze, Remind Me, Archive", GetMenuItemCount(msg) == (i32)4 && titled(msg, (i32)0, (u8*)"Mark Read")
           && titled(msg, (i32)1, (u8*)"Snooze") && titled(msg, (i32)2, (u8*)"Remind Me") && titled(msg, (i32)3, (u8*)"Archive"));
        ck((u8*)"Snooze is a popup of six (a separator among them), its fifth More", sz != (pointer)0 && GetMenuItemCount(sz) == (i32)6
           && titled(sz, (i32)0, (u8*)"Later Today") && titled(sz, (i32)4, (u8*)"More") && titled(sz, (i32)5, (u8*)"Next Week"));
        ck((u8*)"More (a second level) holds Custom; Remind Me holds 3 Days and a Week", mo != (pointer)0 && titled(mo, (i32)0, (u8*)"Custom")
           && rm != (pointer)0 && GetMenuItemCount(rm) == (i32)2 && titled(rm, (i32)1, (u8*)"a Week"));
        ck((u8*)"the Weekend is greyed", (GetMenuState(barMenu, (u32)5, (u32)MF_BYCOMMAND) & (u32)1) != (u32)0);
        // enabling and checking reach a nested item
        bar.setItemEnabled(weekend, true);
        bar.setItemChecked(custom, true);
        ck((u8*)"the Weekend enabled; Custom checked", (GetMenuState(barMenu, (u32)5, (u32)MF_BYCOMMAND) & (u32)1) == (u32)0
           && (GetMenuState(barMenu, (u32)8, (u32)MF_BYCOMMAND) & (u32)8) != (u32)0);
        // nothing enabled in Remind Me: its own item greyed (by its place)
        bar.setItemEnabled(threeDays, false);
        bar.setItemEnabled(aWeek, false);
        ck((u8*)"Remind Me greyed while none of its items is enabled", (GetMenuState(msg, (u32)2, (u32)MF_BYPOSITION) & (u32)1) != (u32)0);
        bar.setItemEnabled(aWeek, true);
        ck((u8*)"...and enabled again with one", (GetMenuState(msg, (u32)2, (u32)MF_BYPOSITION) & (u32)1) == (u32)0);
        // a context menu: the nested popup as built, and a pick through the test's answer
        UXMenu* ctx = new UXMenu();
        ctx.addItem((u8*)"Flag", &self.fired);
        UXMenu* later = ctx.addSubmenu((u8*)"Remind Me");
        later.addItem((u8*)"Tomorrow", &self.fired);
        later.addItem((u8*)"in 3 Days", &self.fired);
        ctx.addItem((u8*)"Delete", &self.fired);
        u8* ts[6];
        i32 fs[6];
        ts[0] = (u8*)"Flag"; fs[0] = (i32)0;
        ts[1] = (u8*)"Remind Me"; fs[1] = (i32)4;
        ts[2] = (u8*)"Tomorrow"; fs[2] = (i32)0;
        ts[3] = (u8*)"in 3 Days"; fs[3] = (i32)0;
        ts[4] = (u8*)""; fs[4] = (i32)8;
        ts[5] = (u8*)"Delete"; fs[5] = (i32)0;
        pointer pm = w32PopupMenu(&ts[0], &fs[0], (i32)6);
        pointer psub = GetSubMenu(pm, (i32)1);
        ck((u8*)"a context menu's popup nests: Flag, Remind Me (Tomorrow, in 3 Days), Delete", GetMenuItemCount(pm) == (i32)3
           && psub != (pointer)0 && GetMenuItemCount(psub) == (i32)2 && titled(psub, (i32)1, (u8*)"in 3 Days") && titled(pm, (i32)2, (u8*)"Delete"));
        DestroyMenu(pm);
        gW32MenuTestPick = (i32)3;
        gW32MenuTestTitles[0] = (u8)0;
        ck((u8*)"its nested item picked", ctx.popUp(win.handle, (i32)20, (i32)20));
        Stdio.printf("    (context menu given: %s)\n", &gW32MenuTestTitles[0]);
        ck((u8*)"...given as Flag|Remind Me>|Tomorrow|in 3 Days|<|Delete", same(&gW32MenuTestTitles[0], (u8*)"Flag|Remind Me>|Tomorrow|in 3 Days|<|Delete"));
        // picks on the real queue: Next Week (id 10), Custom (8, a second level), Archive (16, after the
        // submenus), then Ctrl+L
        PostMessageA(hwnd, (u32)WM_COMMAND, (pointer)10, (pointer)0);
        PostMessageA(hwnd, (u32)WM_COMMAND, (pointer)8, (pointer)0);
        PostMessageA(hwnd, (u32)WM_COMMAND, (pointer)16, (pointer)0);
        u8 keys[256];
        for (i32 k = (i32)0; k < (i32)256; k = k + (i32)1)
            {
            keys[k] = (u8)0;
            }
        keys[(i32)$11] = (u8)$80; // VK_CONTROL down
        SetKeyboardState(&keys[(i32)0]);
        PostMessageA(hwnd, (u32)WM_CHAR, (pointer)$0C, (pointer)0); // Ctrl+L
        PostQuitMessage((i32)0);
        return (i32)0;
        }
    }
void main(void)
    {
    UXWin32Driver* d = new UXWin32Driver();
    gDriver = d;
    Controller* c = new Controller();
    c.drv = d;
    gFiredLen = (i32)0;
    gFired[0] = (u8)0;
    UXApplication* app = new UXApplication();
    app.setDelegate(c);
    app.run();
    Stdio.printf("    (fired: %s)\n", &gFired[0]);
    ck((u8*)"fired: in 3 Days, then Next Week, Custom, Archive, Later Today (Ctrl+L)",
       same(&gFired[0], (u8*)"in 3 Days|Next Week|Custom|Archive|Later Today"));
    Stdio.printf(gFails == (i32)0 ? "PASS: submenus (Win32)\n" : "FAIL: %d check(s)\n", gFails);
    }
