// test_gtk_menu.xc — the menu bar on GTK: a real GtkPopoverMenuBar over a GMenu, one action per item.
// Checked through the platform's own objects: the window shows a bar with the model's titles; an
// item picked (activated through its action, the path a click takes) fires the item's action in the
// toolkit; a pre-ticked item is ticked; setChecked ticks an item that was never ticked and setEnabled
// greys one so a pick no longer fires; a window opened afterwards has the bar too; and the content
// keeps the size it was opened at.
#import <Stdio.xc>
pointer memcpy(pointer dst, pointer src, u64 n); // until the compiler declares it for every style (#1526)
#import "UXGtkDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXMenu.xc"
#import "UXShortcutEditor.xc"
#import "UXGeometry.xc"

extern void ux_gtk_menu_test_activate(i32 t, i32 j);
extern i32 ux_gtk_menu_test_state(i32 t, i32 j);
extern i32 ux_gtk_menu_test_titles(i32 h);
extern void ux_gtk_wait_allocated(i32 handle);
extern i32 ux_gtk_menu_test_accel(i32 t, i32 j, u8* buf, i32 cap);
extern i32 ux_gtk_menu_test_shortcuts(i32 h, i32 fire);
extern i32 ux_gtk_menu_test_trigger(i32 h, i32 i, u8* buf, i32 cap);
extern i32 ux_gtk_menu_test_keys_live(i32 h);
extern void ux_gtk_test_menu_will_open();
bool gHaveMessage; // what the validator answers for Raw Source (UXMenuBar.setValidator)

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
i32 gGrid;
i32 gUndo;
i32 gRedo;
// does s contain sub?
bool hasIn(u8* s, u8* sub)
    {
    for (i32 i = (i32)0; s[i] != (u8)0; i = i + (i32)1)
        {
        i32 j = (i32)0;
        while (sub[j] != (u8)0 && s[i + j] == sub[j])
            {
            j = j + (i32)1;
            }
        if (sub[j] == (u8)0)
            {
            return true;
            }
        }
    return false;
    }
bool streq(u8* a, u8* b)
    {
    i32 i = (i32)0;
    while (a[i] != (u8)0 && a[i] == b[i])
        {
        i = i + (i32)1;
        }
    return a[i] == b[i];
    }
class Ctl : Object
    {
    void onNew(UXMenuItem* s) { gNew = gNew + (i32)1; }
    void onQuit(UXMenuItem* s) { gQuit = gQuit + (i32)1; }
    void onGrid(UXMenuItem* s) { gGrid = gGrid + (i32)1; }
    void onUndo(UXMenuItem* s) { gUndo = gUndo + (i32)1; }
    void onRedo(UXMenuItem* s) { gRedo = gRedo + (i32)1; }
    // the application's validator: Raw Source only while a message is shown; every other item as set
    bool validate(UXMenuItem* it)
        {
        if (streq(it.identifier(), (u8*)"mail.rawSource"))
            {
            return gHaveMessage;
            }
        return it.enabled;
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
    gApp = app; // what run() sets; this test dispatches without running the loop
    UXWindow* win = new UXWindow();
    win.open((u8*)"Menus", UXGeom.make((i16)80, (i16)80, (i16)240, (i16)140), new UXView());
    app.addWindow(win);
    Ctl* c = new Ctl();
    UXMenuBar* bar = new UXMenuBar();
    UXMenu* file = bar.addMenu((u8*)"File");
    file.addItem((u8*)"New", &c.onNew);
    file.addSeparator();
    file.addItem((u8*)"Quit", &c.onQuit);
    UXMenu* view = bar.addMenu((u8*)"View");
    UXMenuItem* grid = view.addItem((u8*)"Grid", &c.onGrid);
    grid.checked = true;
    view.addItem((u8*)"Rulers", &c.onGrid);
    UXMenu* edit = bar.addMenu((u8*)"Edit");
    edit.addItem((u8*)"Undo", &c.onUndo).setShortcut((u8)'Z', false);
    edit.addItem((u8*)"Redo", &c.onRedo).setShortcut((u8)'Z', true);
    // Option, Control and a key without a character (setShortcutMods), read as off Apple's platforms
    UXMenu* mb = bar.addMenu((u8*)"Mailbox");
    mb.addItem((u8*)"Raw Source", &c.onNew).setIdent((u8*)"mail.rawSource").setShortcutMods((u16)'U', (i32)(UX_MOD_OPTION | UX_MOD_COMMAND));
    mb.addItem((u8*)"Previous Mailbox", &c.onNew).setShortcutMods((u16)'[', (i32)(UX_MOD_CONTROL | UX_MOD_COMMAND));
    mb.addItem((u8*)"Delete", &c.onNew).setShortcutMods((u16)UX_KEY_BACKSPACE, (i32)UX_MOD_COMMAND);
    app.setMenuBar(bar);
    win.displayAll();
    ux_gtk_wait_allocated(win.handle);

    ck(ux_gtk_menu_test_titles(win.handle) == (i32)4, "the window shows a menu bar with the four titles", ux_gtk_menu_test_titles(win.handle));
    u8 acc[64];
    ck(ux_gtk_menu_test_accel((i32)2, (i32)0, &acc[(i32)0], (i32)32) == (i32)1 && streq(&acc[(i32)0], (u8*)"<Control>z"),
       "Edit > Undo shows <Control>z", (i32)acc[(i32)0]);
    ck(ux_gtk_menu_test_accel((i32)2, (i32)1, &acc[(i32)0], (i32)32) == (i32)1 && streq(&acc[(i32)0], (u8*)"<Control><Shift>z"),
       "Edit > Redo shows <Control><Shift>z", (i32)acc[(i32)0]);
    ck(ux_gtk_menu_test_accel((i32)0, (i32)0, &acc[(i32)0], (i32)32) == (i32)0, "File > New has none", (i32)0);
    ck(ux_gtk_menu_test_accel((i32)3, (i32)0, &acc[(i32)0], (i32)64) == (i32)1 && streq(&acc[(i32)0], (u8*)"<Control><Alt>u"),
       "Mailbox > Raw Source (Option-Command-U) shows <Control><Alt>u", (i32)acc[(i32)0]);
    ck(ux_gtk_menu_test_accel((i32)3, (i32)1, &acc[(i32)0], (i32)64) == (i32)1 && streq(&acc[(i32)0], (u8*)"<Control><Shift>bracketleft"),
       "Mailbox > Previous Mailbox (Control-Command-[) shows <Control><Shift>bracketleft", (i32)acc[(i32)0]);
    ck(ux_gtk_menu_test_accel((i32)3, (i32)2, &acc[(i32)0], (i32)64) == (i32)1 && streq(&acc[(i32)0], (u8*)"<Control>BackSpace"),
       "Mailbox > Delete (Command-Backspace) shows <Control>BackSpace", (i32)acc[(i32)0]);
    ck(ux_gtk_menu_test_shortcuts(win.handle, (i32)-1) == (i32)5, "the window holds all five shortcuts", ux_gtk_menu_test_shortcuts(win.handle, (i32)-1));
    ck(ux_gtk_menu_test_trigger(win.handle, (i32)2, &acc[(i32)0], (i32)64) == (i32)1 && hasIn(&acc[(i32)0], (u8*)"<Control>") &&
       hasIn(&acc[(i32)0], (u8*)"<Alt>") && !hasIn(&acc[(i32)0], (u8*)"<Shift>") && hasIn(&acc[(i32)0], (u8*)">u"),
       "GTK parses <Control><Alt>u into a key trigger", (i32)acc[(i32)0]);
    ck(ux_gtk_menu_test_trigger(win.handle, (i32)3, &acc[(i32)0], (i32)64) == (i32)1 && hasIn(&acc[(i32)0], (u8*)"<Control>") &&
       hasIn(&acc[(i32)0], (u8*)"<Shift>") && hasIn(&acc[(i32)0], (u8*)"bracketleft"),
       "...and <Control><Shift>bracketleft", (i32)acc[(i32)0]);
    Stdio.printf("    (trigger 3: %s)\n", &acc[(i32)0]);
    ck(ux_gtk_menu_test_trigger(win.handle, (i32)4, &acc[(i32)0], (i32)64) == (i32)1 && hasIn(&acc[(i32)0], (u8*)"<Control>") &&
       hasIn(&acc[(i32)0], (u8*)"BackSpace"),
       "...and <Control>BackSpace", (i32)acc[(i32)0]);
    // the user gives Raw Source another shortcut while the app runs (UXShortcuts): the bar takes it
    UXShortcuts.setOverride((u8*)"mail.rawSource", (u16)'R', (i32)(UX_MOD_CTRL | UX_MOD_SHIFT));
    ck(ux_gtk_menu_test_accel((i32)3, (i32)0, &acc[(i32)0], (i32)64) == (i32)1 && streq(&acc[(i32)0], (u8*)"<Control><Shift>r"),
       "changed: Raw Source shows <Control><Shift>r", (i32)acc[(i32)0]);
    ck(ux_gtk_menu_test_trigger(win.handle, (i32)2, &acc[(i32)0], (i32)64) == (i32)1 && hasIn(&acc[(i32)0], (u8*)"<Control>") &&
       hasIn(&acc[(i32)0], (u8*)"<Shift>") && !hasIn(&acc[(i32)0], (u8*)"<Alt>") && hasIn(&acc[(i32)0], (u8*)">r"),
       "changed: the window's key trigger is <Control><Shift>r", (i32)acc[(i32)0]);

    ck(ux_gtk_menu_test_shortcuts(win.handle, (i32)-1) == (i32)5 && ux_gtk_menu_test_titles(win.handle) == (i32)4,
       "changed: still five shortcuts and four titles", ux_gtk_menu_test_shortcuts(win.handle, (i32)-1));
    UXShortcuts.clearOverride((u8*)"mail.rawSource");
    ck(ux_gtk_menu_test_accel((i32)3, (i32)0, &acc[(i32)0], (i32)64) == (i32)1 && streq(&acc[(i32)0], (u8*)"<Control><Alt>u"),
       "cleared: Raw Source shows <Control><Alt>u again", (i32)acc[(i32)0]);
    // a named preset made active while the app runs: the bar takes it, and back with none
    UXShortcutTable* pt = new UXShortcutTable();
    pt.set((u8*)"mail.rawSource", (u8)'W', (i32)(UX_MOD_CTRL | UX_MOD_SHIFT));
    UXShortcuts.registerPreset((u8*)"Test preset", UXShortcuts.family(), pt);
    UXShortcuts.setActivePresetNamed((u8*)"Test preset");
    ck(ux_gtk_menu_test_accel((i32)3, (i32)0, &acc[(i32)0], (i32)64) == (i32)1 && streq(&acc[(i32)0], (u8*)"<Control><Shift>w"),
       "preset: Raw Source shows <Control><Shift>w", (i32)acc[(i32)0]);
    UXShortcuts.setActivePresetNamed((u8*)0);
    ck(ux_gtk_menu_test_accel((i32)3, (i32)0, &acc[(i32)0], (i32)64) == (i32)1 && streq(&acc[(i32)0], (u8*)"<Control><Alt>u"),
       "no preset: Raw Source shows <Control><Alt>u", (i32)acc[(i32)0]);
    // the shortcut editor (UXShortcutEditor): while it records, the windows' menu shortcut controllers
    // take no keys; the chord it is given becomes Raw Source's, and the bar takes it
    UXShortcutEditor* ed = UXShortcutEditor.runWith(bar, (UXWindow*)0);
    UXShortcutEditorView* lv = ed.listView();
    lv.select(ed.listModel().indexOf((u8*)"mail.rawSource"));
    ck(ux_gtk_menu_test_keys_live(win.handle) == (i32)1, "editor: before recording, the window's menu shortcuts take keys", ux_gtk_menu_test_keys_live(win.handle));
    lv.startRecording();
    ck(ux_gtk_menu_test_keys_live(win.handle) == (i32)0 && ux_gtk_menu_test_keys_live(ed.window().handle) != (i32)1,
       "editor: while recording, no window's menu shortcuts take keys", ux_gtk_menu_test_keys_live(win.handle));
    UXEvent* kev = new UXEvent();
    kev.kind = (u8)UXEventKeyDown;
    kev.key = (u16)'k';
    kev.modifiers = (u16)(UX_MOD_CTRL | UX_MOD_SHIFT);
    lv.keyDown(kev);
    ck(!lv.recording && ux_gtk_menu_test_keys_live(win.handle) == (i32)1, "editor: a chord recorded, the menu shortcuts take keys again", ux_gtk_menu_test_keys_live(win.handle));
    ck(ux_gtk_menu_test_accel((i32)3, (i32)0, &acc[(i32)0], (i32)64) == (i32)1 && streq(&acc[(i32)0], (u8*)"<Control><Shift>k"),
       "editor: Raw Source shows <Control><Shift>k", (i32)acc[(i32)0]);
    ed.listModel().resetAll();
    ed.close();
    ck(ux_gtk_menu_test_accel((i32)3, (i32)0, &acc[(i32)0], (i32)64) == (i32)1 && streq(&acc[(i32)0], (u8*)"<Control><Alt>u"),
       "editor: Reset All and closed, Raw Source shows <Control><Alt>u", (i32)acc[(i32)0]);
    ck(ux_gtk_menu_test_titles(win.handle) == (i32)4, "editor: the window keeps its bar after the editor closes", ux_gtk_menu_test_titles(win.handle));
    ux_gtk_menu_test_shortcuts(win.handle, (i32)1);
    ck(gRedo == (i32)1 && gUndo == (i32)0, "the Redo shortcut fires Redo", gRedo * (i32)10 + gUndo);
    ux_gtk_menu_test_activate((i32)0, (i32)0);
    ck(gNew == (i32)1, "picking File > New fires its action", gNew);
    ux_gtk_menu_test_activate((i32)0, (i32)2);
    ck(gQuit == (i32)1 && gNew == (i32)1, "File > Quit (after the separator) fires its own", gQuit);
    ck(ux_gtk_menu_test_state((i32)1, (i32)0) == (i32)3, "View > Grid starts ticked", ux_gtk_menu_test_state((i32)1, (i32)0));
    ck(ux_gtk_menu_test_state((i32)1, (i32)1) == (i32)1, "View > Rulers starts unticked", ux_gtk_menu_test_state((i32)1, (i32)1));
    bar.setChecked((u16)1, (u16)1, true);
    ck(ux_gtk_menu_test_state((i32)1, (i32)1) == (i32)3, "setChecked ticks an item that was never ticked", ux_gtk_menu_test_state((i32)1, (i32)1));
    bar.setChecked((u16)1, (u16)0, false);
    ck(ux_gtk_menu_test_state((i32)1, (i32)0) == (i32)1, "...and clears a ticked one", ux_gtk_menu_test_state((i32)1, (i32)0));
    bar.setEnabled((u16)0, (u16)0, false);
    ck(ux_gtk_menu_test_state((i32)0, (i32)0) == (i32)0, "setEnabled greys File > New", ux_gtk_menu_test_state((i32)0, (i32)0));
    ux_gtk_menu_test_activate((i32)0, (i32)0);
    ck(gNew == (i32)1, "...and a pick of it no longer fires", gNew);
    // validation (UXMenuBar.setValidator): asked before a menu of the bar opens and before a shortcut
    // is matched (a press on the bar, or a Control, Alt or Super key: ux_gtk_test_menu_will_open)
    gHaveMessage = false;
    bar.setValidator(&c.validate);
    ux_gtk_test_menu_will_open();
    ck(ux_gtk_menu_test_state((i32)3, (i32)0) == (i32)0, "validator: no message, Raw Source's action is disabled", ux_gtk_menu_test_state((i32)3, (i32)0));
    ck(ux_gtk_menu_test_state((i32)0, (i32)0) == (i32)0, "...an item it leaves alone keeps its state (File > New still greyed)", ux_gtk_menu_test_state((i32)0, (i32)0));
    i32 nb = gNew;
    ux_gtk_menu_test_activate((i32)3, (i32)0);
    ck(gNew == nb, "...and a pick of it does not fire", gNew - nb);
    gHaveMessage = true;
    ux_gtk_test_menu_will_open();
    ck(ux_gtk_menu_test_state((i32)3, (i32)0) == (i32)1, "with a message, Raw Source's action is enabled", ux_gtk_menu_test_state((i32)3, (i32)0));
    ux_gtk_menu_test_activate((i32)3, (i32)0);
    ck(gNew == nb + (i32)1, "...and a pick of it fires once", gNew - nb);
    i32 cw = (i32)0;
    i32 chh = (i32)0;
    gDriver.windowContentGeometry(win.handle, &cw, &chh);
    ck(cw == (i32)240 && chh == (i32)140, "the content keeps its size under the bar", cw * (i32)1000 + chh);
    UXWindow* late = new UXWindow();
    late.open((u8*)"Later", UXGeom.make((i16)360, (i16)80, (i16)200, (i16)100), new UXView());
    app.addWindow(late);
    late.displayAll();
    ck(ux_gtk_menu_test_titles(late.handle) == (i32)4, "a window opened afterwards has the bar too", ux_gtk_menu_test_titles(late.handle));
    if (gFails == (i32)0)
        {
        Stdio.printf("PASS: GTK menus -- a native menu bar, picks, ticks, greying, every window\n");
        }
    else
        {
        Stdio.printf("FAIL: %d\n", gFails);
        }
    }
