// test_appkit_menu.xc — menu construction, headless, to isolate the menu path.
#import <Stdio.xc>
pointer memcpy(pointer dst, pointer src, u64 n); // until the compiler declares it for every style (#1526)
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXMenu.xc"
#import "UXShortcutEditor.xc"
#import "UXGeometry.xc"

i32 gFired;
i32 gUndo;
i32 gRedo;
bool gKeysOk;
i32 gRaw;
i32 gPrev;
i32 gDel;
i32 gFlag;
bool gHaveMessage; // what the validator answers for Flag (UXMenuBar.setValidator)
i32 ux_ak_test_menu_press(i32 key, i32 cmd, i32 shift);
i32 ux_ak_test_menu_item_key(u8* title, i32* mods);
i32 ux_ak_test_menu_press_mods(i32 chars, i32 bare, i32 code, i32 mods);
i32 ux_ak_test_window_key_mods(i32 handle, i32 chars, i32 bare, i32 code, i32 mods);
i32 ux_ak_test_menu_validate(u8* title);
// an item's native key equivalent and modifier mask, against what it should be
bool keyIs(u8* title, i32 key, i32 mods)
    {
    i32 m = (i32)0;
    i32 k = ux_ak_test_menu_item_key(title, &m);
    bool ok = k == key && m == mods;
    Stdio.printf("  %s %s: key %d mods %d (want %d %d)\n", ok ? "ok  " : "FAIL", title, k, m, key, mods);
    return ok;
    }
class Controller : Object<UXApplicationDelegate>
    {
    void onItem(UXMenuItem* s)
        {
        gFired = gFired + (i32)1;
        }
    void onUndo(UXMenuItem* s)
        {
        gUndo = gUndo + (i32)1;
        }
    void onRedo(UXMenuItem* s)
        {
        gRedo = gRedo + (i32)1;
        }
    void onRaw(UXMenuItem* s)
        {
        gRaw = gRaw + (i32)1;
        }
    void onPrev(UXMenuItem* s)
        {
        gPrev = gPrev + (i32)1;
        }
    void onDel(UXMenuItem* s)
        {
        gDel = gDel + (i32)1;
        }
    void onFlag(UXMenuItem* s)
        {
        gFlag = gFlag + (i32)1;
        }
    // the application's validator: Flag only while a message is shown; every other item as set
    bool validate(UXMenuItem* it)
        {
        u8* id = it.identifier();
        if (id[0] == (u8)'m' && id[1] == (u8)'s' && id[2] == (u8)'g')
            {
            return gHaveMessage;
            }
        return it.enabled;
        }
    i32 applicationDidStart(UXApplication* app)
        {
        UXWindow* win = new UXWindow();
        UXView* content = new UXView();
        win.open((u8*)"Menus", UXGeom.make((i16)80, (i16)80, (i16)220, (i16)120), content);
        app.addWindow(win);
        Stdio.printf("window ok\n");
        UXMenuBar* bar = new UXMenuBar();
        UXMenu* file = bar.addMenu((u8*)"File");
        file.addItem((u8*)"New", &self.onItem);
        file.addSeparator();
        file.addItem((u8*)"Quit", &self.onItem);
        UXMenu* edit = bar.addMenu((u8*)"Edit");
        edit.addItem((u8*)"Undo", &self.onUndo).setShortcut((u8)'Z', false);
        edit.addItem((u8*)"Redo", &self.onRedo).setShortcut((u8)'Z', true);
        // Mail's own: Option, Control and keys without a character (setShortcutMods)
        UXMenu* mb = bar.addMenu((u8*)"Mailbox");
        mb.addItem((u8*)"Raw Source", &self.onRaw).setShortcutMods((u16)'U', (i32)(UX_MOD_OPTION | UX_MOD_COMMAND));
        mb.addItem((u8*)"Hide Sidebar", &self.onItem).setShortcutMods((u16)'S', (i32)(UX_MOD_CONTROL | UX_MOD_COMMAND));
        mb.addItem((u8*)"Erase Junk", &self.onItem).setShortcutMods((u16)'J', (i32)(UX_MOD_OPTION | UX_MOD_COMMAND));
        mb.addItem((u8*)"Apply Rules", &self.onItem).setShortcutMods((u16)'L', (i32)(UX_MOD_OPTION | UX_MOD_COMMAND));
        mb.addItem((u8*)"Previous Mailbox", &self.onPrev).setShortcutMods((u16)'[', (i32)(UX_MOD_CONTROL | UX_MOD_COMMAND));
        mb.addItem((u8*)"Next Mailbox", &self.onItem).setShortcutMods((u16)']', (i32)(UX_MOD_CONTROL | UX_MOD_COMMAND));
        mb.addItem((u8*)"Activity", &self.onItem).setShortcutMods((u16)'0', (i32)(UX_MOD_OPTION | UX_MOD_COMMAND));
        mb.addItem((u8*)"Archive", &self.onItem).setShortcutMods((u16)'A', (i32)(UX_MOD_CONTROL | UX_MOD_COMMAND));
        mb.addItem((u8*)"Delete", &self.onDel).setShortcutMods((u16)UX_KEY_BACKSPACE, (i32)UX_MOD_COMMAND);
        mb.addItem((u8*)"Get Mail", &self.onItem).setShortcutMods((u16)UX_KEY_F5, (i32)(UX_MOD_SHIFT | UX_MOD_COMMAND));
        // a command the user gives another shortcut while the app runs (UXShortcuts)
        mb.addItem((u8*)"Reply All", &self.onItem).setIdent((u8*)"mail.replyAll").setShortcutMods((u16)'R', (i32)(UX_MOD_SHIFT | UX_MOD_COMMAND));
        // an item the application validates (UXMenuBar.setValidator)
        mb.addItem((u8*)"Flag", &self.onFlag).setIdent((u8*)"msg.flag").setShortcutMods((u16)'G', (i32)(UX_MOD_OPTION | UX_MOD_COMMAND));
        Stdio.printf("menu model built\n");
        app.setMenuBar(bar);
        Stdio.printf("menu installed (menuBuild ran)\n");
        // the native key equivalents: AppKit matches them itself
        i32 a = ux_ak_test_menu_press((i32)'Z', (i32)1, (i32)0);
        i32 b = ux_ak_test_menu_press((i32)'Z', (i32)1, (i32)1);
        i32 c = ux_ak_test_menu_press((i32)'Z', (i32)0, (i32)0);
        Stdio.printf("cmd-Z taken=%d; shift-cmd-Z taken=%d; plain Z taken=%d (expect 1 1 0)\n", a, b, c);
        gKeysOk = a == (i32)1 && b == (i32)1 && c == (i32)0;
        Stdio.printf("-- Option, Control and keys without a character: the native key equivalents\n");
        bool k1 = keyIs((u8*)"Raw Source", (i32)'u', (i32)(UX_MOD_ALT | UX_MOD_CMD));
        bool k2 = keyIs((u8*)"Hide Sidebar", (i32)'s', (i32)(UX_MOD_CTRL | UX_MOD_CMD));
        bool k3 = keyIs((u8*)"Erase Junk", (i32)'j', (i32)(UX_MOD_ALT | UX_MOD_CMD));
        bool k4 = keyIs((u8*)"Apply Rules", (i32)'l', (i32)(UX_MOD_ALT | UX_MOD_CMD));
        bool k5 = keyIs((u8*)"Previous Mailbox", (i32)'[', (i32)(UX_MOD_CTRL | UX_MOD_CMD));
        bool k6 = keyIs((u8*)"Next Mailbox", (i32)']', (i32)(UX_MOD_CTRL | UX_MOD_CMD));
        bool k7 = keyIs((u8*)"Activity", (i32)'0', (i32)(UX_MOD_ALT | UX_MOD_CMD));
        bool k8 = keyIs((u8*)"Archive", (i32)'a', (i32)(UX_MOD_CTRL | UX_MOD_CMD));
        bool k9 = keyIs((u8*)"Delete", (i32)$7F, (i32)UX_MOD_CMD); // NSDeleteCharacter: what the Delete key types
        bool k10 = keyIs((u8*)"Get Mail", (i32)$F708, (i32)(UX_MOD_SHIFT | UX_MOD_CMD)); // NSF5FunctionKey
        Stdio.printf("-- real key presses: Option-Command-U, Control-Command-[, Command-Delete\n");
        // Option-U types a dead key (the umlaut); the menu matches the key without its modifiers
        i32 p1 = ux_ak_test_menu_press_mods((i32)$A8, (i32)'u', (i32)32, (i32)(UX_MOD_ALT | UX_MOD_CMD));
        i32 p2 = ux_ak_test_menu_press_mods((i32)$1B, (i32)'[', (i32)33, (i32)(UX_MOD_CTRL | UX_MOD_CMD));
        i32 p3 = ux_ak_test_menu_press_mods((i32)$7F, (i32)$7F, (i32)51, (i32)UX_MOD_CMD);
        i32 p4 = ux_ak_test_menu_press_mods((i32)'u', (i32)'u', (i32)32, (i32)UX_MOD_CMD); // Command-U alone: not it
        Stdio.printf("  taken: opt-cmd-U %d, ctrl-cmd-[ %d, cmd-Delete %d, cmd-U %d (expect 1 1 1 0)\n", p1, p2, p3, p4);
        gKeysOk = gKeysOk && k1 && k2 && k3 && k4 && k5 && k6 && k7 && k8 && k9 && k10 &&
                  p1 == (i32)1 && p2 == (i32)1 && p3 == (i32)1 && p4 == (i32)0;
        Stdio.printf("-- a shortcut changed while the app runs (UXShortcuts.setOverride)\n");
        bool s1 = keyIs((u8*)"Reply All", (i32)'R', (i32)(UX_MOD_SHIFT | UX_MOD_CMD));
        UXShortcuts.setOverride((u8*)"mail.replyAll", (u16)'R', (i32)(UX_MOD_ALT | UX_MOD_CMD));
        bool s2 = keyIs((u8*)"Reply All", (i32)'r', (i32)(UX_MOD_ALT | UX_MOD_CMD));
        i32 q1 = ux_ak_test_menu_press_mods((i32)$AE, (i32)'r', (i32)15, (i32)(UX_MOD_ALT | UX_MOD_CMD)); // Option-R types the registered sign
        i32 q2 = ux_ak_test_menu_press_mods((i32)'R', (i32)'r', (i32)15, (i32)(UX_MOD_SHIFT | UX_MOD_CMD));
        Stdio.printf("  taken: opt-cmd-R %d, shift-cmd-R %d (expect 1 0)\n", q1, q2);
        UXShortcuts.clearOverride((u8*)"mail.replyAll");
        bool s3 = keyIs((u8*)"Reply All", (i32)'R', (i32)(UX_MOD_SHIFT | UX_MOD_CMD));
        gKeysOk = gKeysOk && s1 && s2 && s3 && q1 == (i32)1 && q2 == (i32)0;
        Stdio.printf("-- a named preset made active while the app runs (UXShortcuts.setActivePresetNamed)\n");
        UXShortcutTable* pt = new UXShortcutTable();
        pt.set((u8*)"mail.replyAll", (u8)'P', (i32)(UX_MOD_CTRL | UX_MOD_CMD));
        UXShortcuts.registerPreset((u8*)"Test preset", UXShortcuts.family(), pt);
        UXShortcuts.setActivePresetNamed((u8*)"Test preset");
        bool t1 = keyIs((u8*)"Reply All", (i32)'p', (i32)(UX_MOD_CTRL | UX_MOD_CMD));
        i32 r1 = ux_ak_test_menu_press_mods((i32)$10, (i32)'p', (i32)35, (i32)(UX_MOD_CTRL | UX_MOD_CMD));
        i32 r2 = ux_ak_test_menu_press_mods((i32)'R', (i32)'r', (i32)15, (i32)(UX_MOD_SHIFT | UX_MOD_CMD));
        Stdio.printf("  preset: ctrl-cmd-P %d, shift-cmd-R %d (expect 1 0)\n", r1, r2);
        UXShortcuts.setActivePresetNamed((u8*)0);
        bool t2 = keyIs((u8*)"Reply All", (i32)'R', (i32)(UX_MOD_SHIFT | UX_MOD_CMD));
        Stdio.printf("  preset key read back %d, none again %d (expect 1 1)\n", t1 ? (i32)1 : (i32)0, t2 ? (i32)1 : (i32)0);
        gKeysOk = gKeysOk && t1 && t2 && r1 == (i32)1 && r2 == (i32)0;
        Stdio.printf("-- validation (UXMenuBar.setValidator): Flag only while a message is shown\n");
        gHaveMessage = false;
        bar.setValidator(&self.validate);
        i32 v0 = ux_ak_test_menu_validate((u8*)"Flag"); // as AppKit validates the menu before showing it
        // Option-G types the copyright sign.  AppKit validates the item before matching it, and consumes the
        // key of a disabled one without sending its action, so the press counts as taken but fires nothing:
        // that it did not fire is checked after the run loop (flag=1, the second press's)
        ux_ak_test_menu_press_mods((i32)$A9, (i32)'g', (i32)5, (i32)(UX_MOD_ALT | UX_MOD_CMD));
        gHaveMessage = true;
        i32 f1 = ux_ak_test_menu_press_mods((i32)$A9, (i32)'g', (i32)5, (i32)(UX_MOD_ALT | UX_MOD_CMD));
        i32 v1 = ux_ak_test_menu_validate((u8*)"Flag");
        Stdio.printf("  no message: Flag enabled %d (0); with one: opt-cmd-G taken %d (1), enabled %d (1)\n", v0, f1, v1);
        gKeysOk = gKeysOk && v0 == (i32)0 && f1 == (i32)1 && v1 == (i32)1;
        Stdio.printf("-- the shortcut editor (UXShortcutEditor): Reply All recorded as Option-Command-K\n");
        UXShortcutEditor* ed = UXShortcutEditor.runWith(bar, (UXWindow*)0);
        UXShortcutEditorView* lv = ed.listView();
        lv.select(ed.listModel().indexOf((u8*)"mail.replyAll"));
        lv.takeKeyboard();
        lv.startRecording();
        // offered as NSApp offers a key equivalent: the editor window's views first, then the main menu
        i32 e1 = ux_ak_test_window_key_mods(ed.window().handle, (i32)$2DA, (i32)'k', (i32)40, (i32)(UX_MOD_ALT | UX_MOD_CMD)); // Option-K types the ring
        bool e2 = keyIs((u8*)"Reply All", (i32)'k', (i32)(UX_MOD_ALT | UX_MOD_CMD));
        u8 ok = (u8)0;
        i32 om = (i32)0;
        bool e3 = UXShortcuts.overrideOf((u8*)"mail.replyAll", &ok, &om) && ok == (u8)'K';
        i32 e4 = ux_ak_test_window_key_mods(win.handle, (i32)$2DA, (i32)'k', (i32)40, (i32)(UX_MOD_ALT | UX_MOD_CMD));
        Stdio.printf("  while recording the editor took it %d (1), the item's key equivalent is opt-cmd-K %d, the user's choice %d; afterwards the menu takes it %d (2), recording %d\n",
                     e1, e2 ? (i32)1 : (i32)0, e3 ? (i32)1 : (i32)0, e4, lv.recording ? (i32)1 : (i32)0);
        ed.listModel().resetAll();
        ed.close();
        bool e5 = keyIs((u8*)"Reply All", (i32)'R', (i32)(UX_MOD_SHIFT | UX_MOD_CMD));
        Stdio.printf("  reset and closed: Reply All shift-cmd-R again %d\n", e5 ? (i32)1 : (i32)0);
        gKeysOk = gKeysOk && e1 == (i32)1 && e2 && e3 && e4 == (i32)2 && !lv.recording && e5;
        ux_ak_post_quit();
        return (i32)0;
        }
    } void main(void)
    {
    gFired = (i32)0;
    Controller* c = new Controller();
    UXApplication* app = new UXApplication();
    app.setDriver(new UXAppKitDriver());
    app.setHeadless(true);
    app.setDelegate(c);
    app.run();
    // the picks arrive as menu events, handled by the run loop before it quit
    Stdio.printf("undo=%d redo=%d (expect 1 1)\n", gUndo, gRedo);
    Stdio.printf("raw source=%d previous mailbox=%d delete=%d flag=%d (expect 1 1 1 1: Flag fired by the allowed press only)\n", gRaw, gPrev, gDel, gFlag);
    gKeysOk = gKeysOk && gUndo == (i32)1 && gRedo == (i32)1 && gRaw == (i32)1 && gPrev == (i32)1 && gDel == (i32)1 && gFlag == (i32)1;
    if (gKeysOk)
        {
        Stdio.printf("PASS: menu built headless; its shortcuts are native key equivalents\n");
        }
    else
        {
        Stdio.printf("FAIL: menu shortcuts\n");
        }
    }
