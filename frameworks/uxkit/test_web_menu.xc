// test_web_menu.xc — the menu bar on the web: a DOM bar on the page.  Under the node rig, what the
// page is handed (titles, items, separators, ticks, greying, text) and the state changes that
// follow it are checked, and a pick arriving through the ring (type 9) fires the item.  In real
// headless Chrome (run_web_menu.sh) the page builds the bar and a script clicks through it.
#import <Stdio.xc>
#import "UXWebDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXMenu.xc"
#import "UXShortcutEditor.xc"
#import "UXGeometry.xc"

extern i32 ux_test_menu(i32 t, i32 j);
extern i32 ux_test_menu_text(i32 t, i32 j, u8* out, i32 cap);
extern void ux_test_menu_done(void);
i32 gFails = 0;
void ck(bool ok, u8* what, i32 v)
    {
    Stdio.printf("  %s %s (%d)\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what, v);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
i32 gNew;
i32 gQuit;
i32 gRaw;
bool gHaveMessage; // what the validator answers for Raw Source (UXMenuBar.setValidator)
class Ctl : Object
    {
    void onNew(UXMenuItem* s) { gNew = gNew + (i32)1; }
    void onQuit(UXMenuItem* s) { gQuit = gQuit + (i32)1; }
    void onOther(UXMenuItem* s) { }
    void onRaw(UXMenuItem* s) { gRaw = gRaw + (i32)1; }
    // the application's validator: Raw Source only while a message is shown; every other item as set
    bool validate(UXMenuItem* it)
        {
        u8* id = it.identifier();
        if (id[0] == (u8)'m' && id[5] == (u8)'r' && id[6] == (u8)'a' && id[7] == (u8)'w')
            {
            return gHaveMessage;
            }
        return it.enabled;
        }
    }
bool sameText(i32 t, i32 j, u8* want)
    {
    u8 buf[64];
    ux_test_menu_text(t, j, &buf[(i32)0], (i32)64);
    i32 i = (i32)0;
    while (want[i] != (u8)0 && buf[i] == want[i])
        {
        i = i + (i32)1;
        }
    return want[i] == (u8)0 && buf[i] == (u8)0;
    }
void main(void)
    {
    UXWebDriver* wd = new UXWebDriver();
    gDriver = wd;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    gApp = app;
    UXWindow* win = new UXWindow();
    win.open((u8*)"Menus", UXGeom.make((i16)0, (i16)0, (i16)240, (i16)140), new UXView());
    app.addWindow(win);
    Ctl* c = new Ctl();
    UXMenuBar* bar = new UXMenuBar();
    UXMenu* file = bar.addMenu((u8*)"File");
    file.addItem((u8*)"New \"draft\"", &c.onNew);
    file.addSeparator();
    file.addItem((u8*)"Quit", &c.onQuit);
    UXMenu* view = bar.addMenu((u8*)"View");
    UXMenuItem* grid = view.addItem((u8*)"Grid", &c.onOther);
    grid.checked = true;
    UXMenuItem* off = view.addItem((u8*)"Rulers", &c.onOther);
    off.enabled = false;
    UXMenu* edit = bar.addMenu((u8*)"Edit");
    edit.addItem((u8*)"Undo", &c.onOther).setShortcut((u8)'Z', false);
    edit.addItem((u8*)"Redo", &c.onOther).setShortcut((u8)'Z', true);
    // Option, Control and a key without a character (setShortcutMods): the page reads them per platform
    UXMenu* mb = bar.addMenu((u8*)"Mailbox");
    mb.addItem((u8*)"Raw Source", &c.onRaw).setIdent((u8*)"mail.rawSource").setShortcutMods((u16)'U', (i32)(UX_MOD_OPTION | UX_MOD_COMMAND));
    mb.addItem((u8*)"Previous Mailbox", &c.onOther).setShortcutMods((u16)'[', (i32)(UX_MOD_CONTROL | UX_MOD_COMMAND));
    mb.addItem((u8*)"Delete", &c.onOther).setShortcutMods((u16)UX_KEY_BACKSPACE, (i32)UX_MOD_COMMAND);
    mb.addItem((u8*)"Reply All", &c.onOther).setIdent((u8*)"mail.replyAll").setShortcutMods((u16)'R', (i32)(UX_MOD_SHIFT | UX_MOD_COMMAND));
    app.setMenuBar(bar);
    // the user gives Reply All another shortcut while the app runs (UXShortcuts): the page's bar takes it
    UXShortcuts.setOverride((u8*)"mail.replyAll", (u16)'Y',
                            UXShortcuts.appleSide() ? (i32)(UX_MOD_CMD | UX_MOD_ALT) : (i32)(UX_MOD_CTRL | UX_MOD_ALT));
    if (ux_test_menu((i32)-1, (i32)0) >= (i32)0)
        {
        // the node rig: what the page was handed
        ck(ux_test_menu((i32)-1, (i32)0) == (i32)4, "the page gets four titles", ux_test_menu((i32)-1, (i32)0));
        ck(ux_test_menu((i32)3, (i32)-1) == (i32)4, "...the bar built again for the changed shortcut has Mailbox's four", ux_test_menu((i32)3, (i32)-1));
        ck(sameText((i32)2, (i32)0, (u8*)"Undo"), "a shortcut is not part of the item's text", (i32)0);
        ck(sameText((i32)0, (i32)-1, (u8*)"File") && sameText((i32)1, (i32)-1, (u8*)"View"), "titled File and View", (i32)0);
        ck(ux_test_menu((i32)0, (i32)-1) == (i32)3, "File has three entries", ux_test_menu((i32)0, (i32)-1));
        ck(sameText((i32)0, (i32)0, (u8*)"New \"draft\""), "an item's text survives JSON (quotes escaped)", (i32)0);
        ck(ux_test_menu((i32)0, (i32)1) == (i32)4, "the second is a separator", ux_test_menu((i32)0, (i32)1));
        ck(ux_test_menu((i32)1, (i32)0) == (i32)3, "View > Grid is ticked", ux_test_menu((i32)1, (i32)0));
        ck(ux_test_menu((i32)1, (i32)1) == (i32)0, "View > Rulers is greyed", ux_test_menu((i32)1, (i32)1));
        bar.setChecked((u16)1, (u16)0, false);
        bar.setEnabled((u16)1, (u16)1, true);
        ck(ux_test_menu((i32)1, (i32)0) == (i32)1 && ux_test_menu((i32)1, (i32)1) == (i32)1,
           "setChecked and setEnabled reach the page", ux_test_menu((i32)1, (i32)0) * (i32)10 + ux_test_menu((i32)1, (i32)1));
        // a pick, as the page pushes it into the ring
        i32 r[8];
        UXEvent* ev = new UXEvent();
        r[0] = (i32)9;
        r[1] = (i32)0;
        r[2] = (i32)2;
        r[3] = (i32)0;
        wd.decodeRing(&r[(i32)0], ev);
        app.dispatchEvent(ev);
        ck(gQuit == (i32)1 && gNew == (i32)0, "a pick through the ring (type 9: File, item 2) fires Quit", gQuit);
        // validation (UXMenuBar.setValidator): the page says a menu opened (ring type 42), and a pick of an
        // item the validator refuses does not fire, though the page sends it
        gHaveMessage = false;
        bar.setValidator(&c.validate);
        r[0] = (i32)42;
        r[1] = (i32)3;
        r[2] = (i32)0;
        wd.decodeRing(&r[(i32)0], ev);
        ck(ev.kind == (u8)UXEventNone, "a menu opening (type 42) is no event of its own", (i32)ev.kind);
        ck(ux_test_menu((i32)3, (i32)0) == (i32)0, "...and Mailbox > Raw Source is greyed as it opens (no message)", ux_test_menu((i32)3, (i32)0));
        r[0] = (i32)9;
        r[1] = (i32)3;
        r[2] = (i32)0;
        wd.decodeRing(&r[(i32)0], ev);
        app.dispatchEvent(ev);
        ck(gRaw == (i32)0, "...a pick of it (its shortcut, say) does not fire it", gRaw);
        gHaveMessage = true;
        r[0] = (i32)42;
        r[1] = (i32)3;
        wd.decodeRing(&r[(i32)0], ev);
        ck(ux_test_menu((i32)3, (i32)0) == (i32)1, "with a message, Raw Source is enabled as Mailbox opens", ux_test_menu((i32)3, (i32)0));
        r[0] = (i32)9;
        r[1] = (i32)3;
        r[2] = (i32)0;
        wd.decodeRing(&r[(i32)0], ev);
        app.dispatchEvent(ev);
        ck(gRaw == (i32)1, "...and a pick of it fires once", gRaw);
        }
    // the shortcut editor (UXShortcutEditor): Reply All recorded as Control-Alt-K (Option-Command-K in a
    // browser on a Mac), then given its Y back for the page's own checks, and left recording, so the page
    // is asked to keep its menus off the keys (ux_menu_suspend)
    UXShortcutEditor* ed = UXShortcutEditor.runWith(bar, (UXWindow*)0);
    UXShortcutEditorView* lv = ed.listView();
    lv.select(ed.listModel().indexOf((u8*)"mail.replyAll"));
    lv.startRecording();
    UXEvent* kev = new UXEvent();
    kev.kind = (u8)UXEventKeyDown;
    kev.key = (u16)'k';
    kev.modifiers = UXShortcuts.appleSide() ? (u16)(UX_MOD_CMD | UX_MOD_ALT) : (u16)(UX_MOD_CTRL | UX_MOD_ALT);
    lv.keyDown(kev);
    u8 rk = (u8)0;
    i32 rm = (i32)0;
    ck(!lv.recording && UXShortcuts.overrideOf((u8*)"mail.replyAll", &rk, &rm) && rk == (u8)'K', "editor: Reply All recorded as K", (i32)rk);
    UXShortcuts.setOverride((u8*)"mail.replyAll", (u16)'Y',
                            UXShortcuts.appleSide() ? (i32)(UX_MOD_CMD | UX_MOD_ALT) : (i32)(UX_MOD_CTRL | UX_MOD_ALT));
    lv.startRecording();
    ck(UXShortcuts.recording(), "editor: recording again, for the page's check", (i32)0);
    if (ux_test_menu((i32)-1, (i32)0) >= (i32)0)
        {
        Stdio.printf(gFails == 0 ? "PASS: web menus (node rig) -- the page gets the bar, its state, and picks come back\n" : "FAIL: %d\n", gFails);
        }
    ux_test_menu_done();
    }
