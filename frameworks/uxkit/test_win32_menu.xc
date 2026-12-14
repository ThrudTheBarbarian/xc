// test_win32_menu.xc — menus on the Win32 backend.
//
// The neutral menu MODEL is app-level (one UXMenuBar); the Win32 driver realizes it as a
// per-window HMENU on every window.  A menu pick fires WM_COMMAND(id); the driver decodes it
// to a neutral UXEventMenuSelect, and UXApplication routes it to the bound method — exactly the
// GEM path (test_menu.xc), which turns an MN_SELECTED into the same call.  Xtg wrote no menu
// drawing, tracking or hit-testing on either backend.
//
//   Build+run:  sh run_win32_menu.sh   (xtc -A win64 -> .exe, run under Wine; needs wine)
#import <Stdio.xc>
#import "UXShortcutEditor.xc"
#import "UXWin32Driver.xc"
#import "UXWin32.h.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXMenu.xc"
#import "UXGeometry.xc"

pointer GetMenu(pointer hwnd);
i32 GetMenuStringA(pointer menu, u32 id, u8* buf, i32 cap, u32 flags);
u32 GetMenuState(pointer menu, u32 id, u32 flags);
pointer SendMessageA(pointer hwnd, u32 msg, pointer wp, pointer lp);
bool gHaveMessage; // what the validator answers for Flag (UXMenuBar.setValidator)
// whether command `id` shows enabled (1) or greyed (0) in window `hwnd`'s menu
i32 menuOn(pointer hwnd, u32 id)
    {
    return (GetMenuState(GetMenu(hwnd), id, (u32)0) & (u32)3) == (u32)0 ? (i32)1 : (i32)0; // MF_GRAYED 1 | MF_DISABLED 2
    }
i32 SetKeyboardState(u8* keys);

// Keys held (VK_CONTROL $11, VK_MENU $12, VK_SHIFT $10), then key `vk` pressed through the real queue:
// the driver's accelerator table turns it into the item's WM_COMMAND, which comes back as a menu
// selection.  The item's ordinal in title `t`, or -1 when no item was chosen.
i32 pressKey(UXWin32Driver* drv, pointer hwnd, bool ctrl, bool alt, bool shift, u32 vk, i32 t)
    {
    u8 keys[256];
    for (i32 k = (i32)0; k < (i32)256; k = k + (i32)1)
        {
        keys[k] = (u8)0;
        }
    if (ctrl)
        {
        keys[(i32)$11] = (u8)$80;
        }
    if (alt)
        {
        keys[(i32)$12] = (u8)$80;
        }
    if (shift)
        {
        keys[(i32)$10] = (u8)$80;
        }
    SetKeyboardState(&keys[(i32)0]);
    PostMessageA(hwnd, alt ? (u32)$0104 : (u32)WM_KEYDOWN, (pointer)vk, (pointer)1); // WM_SYSKEYDOWN with Alt
    i32 got = (i32)-1;
    UXEvent* ev = new UXEvent();
    // everything now in the queue, the key and what it makes (a message a thread posts itself does
    // not end a timed wait, so take them while there are any)
    MSG peek;
    for (i32 n = (i32)0; n < (i32)20 && PeekMessageA((pointer)&peek, (pointer)0, (u32)0, (u32)0, (u32)0) != (i32)0; n = n + (i32)1)
        {
        drv.nextEvent((i32)0, ev);
        if (ev.kind == (u8)UXEventMenuSelect && ev.a == t + (i32)2)
            {
            got = ev.b;
            }
        }
    for (i32 k = (i32)0; k < (i32)256; k = k + (i32)1)
        {
        keys[k] = (u8)0;
        }
    SetKeyboardState(&keys[(i32)0]);
    return got;
    }
// The same press while the shortcut editor records: a menu shortcut would come back as a selection, the
// editor's key as a key press, which goes to the editor's list.  The item chosen, or -1.
i32 pressKeyRec(UXWin32Driver* drv, pointer hwnd, bool ctrl, bool alt, bool shift, u32 vk, i32 t, UXShortcutEditorView* v)
    {
    u8 keys[256];
    for (i32 k = (i32)0; k < (i32)256; k = k + (i32)1)
        {
        keys[k] = (u8)0;
        }
    if (ctrl)
        {
        keys[(i32)$11] = (u8)$80;
        }
    if (alt)
        {
        keys[(i32)$12] = (u8)$80;
        }
    if (shift)
        {
        keys[(i32)$10] = (u8)$80;
        }
    SetKeyboardState(&keys[(i32)0]);
    // Windows sends a chord with Control as WM_KEYDOWN, Alt and all; only Alt without Control is a
    // WM_SYSKEYDOWN (a menu's access key)
    PostMessageA(hwnd, alt && !ctrl ? (u32)$0104 : (u32)WM_KEYDOWN, (pointer)vk, (pointer)1);
    i32 got = (i32)-1;
    UXEvent* ev = new UXEvent();
    MSG peek;
    for (i32 n = (i32)0; n < (i32)20 && PeekMessageA((pointer)&peek, (pointer)0, (u32)0, (u32)0, (u32)0) != (i32)0; n = n + (i32)1)
        {
        drv.nextEvent((i32)0, ev);
        if (ev.kind == (u8)UXEventMenuSelect && ev.a == t + (i32)2)
            {
            got = ev.b;
            }
        if (ev.kind == (u8)UXEventKeyDown && v.recording)
            {
            v.keyDown(ev);
            }
        }
    for (i32 k = (i32)0; k < (i32)256; k = k + (i32)1)
        {
        keys[k] = (u8)0;
        }
    SetKeyboardState(&keys[(i32)0]);
    return got;
    }
// the accelerator table's entry for command `id`: its flags * 65536 + its virtual key; -1 for none
i32 accelOf(i32 id)
    {
    u8 buf[1536];
    i32 n = CopyAcceleratorTableA(gW32Accel, (pointer)&buf[(i32)0], (i32)256);
    for (i32 i = (i32)0; i < n; i = i + (i32)1)
        {
        i32 o = i * (i32)6;
        i32 cmd = (i32)buf[o + (i32)4] | ((i32)buf[o + (i32)5] << (i32)8);
        if (cmd == id)
            {
            return (i32)buf[o] * (i32)65536 + ((i32)buf[o + (i32)2] | ((i32)buf[o + (i32)3] << (i32)8));
            }
        }
    return (i32)-1;
    }

class Controller : Object<UXApplicationDelegate>
    {
    UXWin32Driver* drv;
    i32 fired; // last item fired (1=New 2=Open 3=Quit 4=Cut), 0 none
    i32 cuts;
    i32 flags;
    void onFlag(UXMenuItem* s)
        {
        flags = flags + (i32)1;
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
    void setDriver(UXWin32Driver* d)
        {
        drv = d;
        }

    void onNew(UXMenuItem* s)
        {
        fired = (i32)1;
        Stdio.printf("action: New\n");
        }
    void onOpen(UXMenuItem* s)
        {
        fired = (i32)2;
        Stdio.printf("action: Open\n");
        }
    void onQuit(UXMenuItem* s)
        {
        fired = (i32)3;
        Stdio.printf("action: Quit\n");
        }
    void onCut(UXMenuItem* s)
        {
        fired = (i32)4;
        cuts = cuts + (i32)1;
        Stdio.printf("action: Cut\n");
        }

    i32 applicationDidStart(UXApplication* app)
        {
        UXWindow* win = new UXWindow();
        UXView* content = new UXView();
        win.open((u8*)"Menus", UXGeom.make((i16)80, (i16)80, (i16)220, (i16)120), content);
        app.addWindow(win);

        UXMenuBar* bar = new UXMenuBar();
        UXMenu* file = bar.addMenu((u8*)"File");
        file.addItem((u8*)"New", &self.onNew);
        file.addItem((u8*)"Open", &self.onOpen);
        file.addSeparator();
        file.addItem((u8*)"Quit", &self.onQuit);
        UXMenu* edit = bar.addMenu((u8*)"Edit");
        edit.addItem((u8*)"Cut", &self.onCut).setShortcut((u8)'X', false);
        UXMenu* mb = bar.addMenu((u8*)"Mailbox");
        mb.addItem((u8*)"Raw Source", &self.onNew).setIdent((u8*)"mail.rawSource").setShortcutMods((u16)'U', (i32)(UX_MOD_OPTION | UX_MOD_COMMAND));
        mb.addItem((u8*)"Previous Mailbox", &self.onNew).setShortcutMods((u16)'[', (i32)(UX_MOD_CONTROL | UX_MOD_COMMAND));
        mb.addItem((u8*)"Delete", &self.onNew).setShortcutMods((u16)UX_KEY_BACKSPACE, (i32)UX_MOD_COMMAND);
        mb.addItem((u8*)"Mac Only", &self.onNew).setShortcutMods((u16)'J', (i32)(UX_MOD_OPTION | UX_MOD_COMMAND)).setShortcutElsewhere((u16)0, (i32)0);
        mb.addItem((u8*)"Get Mail", &self.onNew).setShortcutMods((u16)UX_KEY_F5, (i32)0);
        // an item the application validates (UXMenuBar.setValidator): Message > Flag, command 769, Ctrl+G
        UXMenu* msgm = bar.addMenu((u8*)"Message");
        msgm.addItem((u8*)"Flag", &self.onFlag).setIdent((u8*)"msg.flag").setShortcutMods((u16)'G', (i32)UX_MOD_COMMAND);
        app.setMenuBar(bar); // menuBuild + menuShow -> a per-window HMENU
        Stdio.printf("menu installed: %s\n", bar.tree != (pointer)0 ? "yes" : "no");
        {
        pointer mh = drv.windowNative(win.handle);
        u8 lab[64];
        GetMenuStringA(GetMenu(mh), (u32)513, &lab[(i32)0], (i32)64, (u32)0);
        Stdio.printf("raw source shows: %s\n", &lab[(i32)0]);
        GetMenuStringA(GetMenu(mh), (u32)514, &lab[(i32)0], (i32)64, (u32)0);
        Stdio.printf("previous mailbox shows: %s\n", &lab[(i32)0]);
        GetMenuStringA(GetMenu(mh), (u32)515, &lab[(i32)0], (i32)64, (u32)0);
        Stdio.printf("delete shows: %s\n", &lab[(i32)0]);
        GetMenuStringA(GetMenu(mh), (u32)516, &lab[(i32)0], (i32)64, (u32)0);
        Stdio.printf("mac only shows: %s\n", &lab[(i32)0]);
        // the accelerator table: FVIRTKEY 1, FSHIFT 4, FCONTROL 8, FALT 16
        Stdio.printf("accelerators: raw source %d/%d, previous %d/%d, delete %d/%d, mac only %d, get mail %d/%d\n",
                     accelOf((i32)513) / (i32)65536, accelOf((i32)513) % (i32)65536, accelOf((i32)514) / (i32)65536,
                     accelOf((i32)514) % (i32)65536, accelOf((i32)515) / (i32)65536, accelOf((i32)515) % (i32)65536,
                     accelOf((i32)516), accelOf((i32)517) / (i32)65536, accelOf((i32)517) % (i32)65536);
        Stdio.printf("ctrl+alt+U chooses item %d (Raw Source 0)\n", pressKey(drv, mh, true, true, false, (u32)$55, (i32)2));
        Stdio.printf("ctrl+shift+[ chooses item %d (Previous Mailbox 1)\n", pressKey(drv, mh, true, false, true, (u32)$DB, (i32)2));
        Stdio.printf("ctrl+backspace chooses item %d (Delete 2)\n", pressKey(drv, mh, true, false, false, (u32)$08, (i32)2));
        Stdio.printf("ctrl+[ alone chooses item %d (none -1)\n", pressKey(drv, mh, true, false, false, (u32)$DB, (i32)2));
        Stdio.printf("ctrl+alt+J chooses item %d (none -1: Mac only)\n", pressKey(drv, mh, true, true, false, (u32)$4A, (i32)2));
        Stdio.printf("F5 chooses item %d (Get Mail 4)\n", pressKey(drv, mh, false, false, false, (u32)$74, (i32)2));
        // the user gives Raw Source another shortcut while the app runs (UXShortcuts): label and table follow
        UXShortcuts.setOverride((u8*)"mail.rawSource", (u16)'R', (i32)(UX_MOD_CTRL | UX_MOD_SHIFT));
        GetMenuStringA(GetMenu(mh), (u32)513, &lab[(i32)0], (i32)64, (u32)0);
        Stdio.printf("changed: raw source shows: %s\n", &lab[(i32)0]);
        Stdio.printf("changed: accelerator %d/%d\n", accelOf((i32)513) / (i32)65536, accelOf((i32)513) % (i32)65536);
        Stdio.printf("changed: ctrl+shift+R chooses item %d (Raw Source 0)\n", pressKey(drv, mh, true, false, true, (u32)$52, (i32)2));
        Stdio.printf("changed: ctrl+alt+U chooses item %d (none -1)\n", pressKey(drv, mh, true, true, false, (u32)$55, (i32)2));
        Stdio.printf("changed: F5 still chooses item %d (Get Mail 4)\n", pressKey(drv, mh, false, false, false, (u32)$74, (i32)2));
        UXShortcuts.clearOverride((u8*)"mail.rawSource");
        GetMenuStringA(GetMenu(mh), (u32)513, &lab[(i32)0], (i32)64, (u32)0);
        Stdio.printf("cleared: raw source shows: %s\n", &lab[(i32)0]);
        // a named preset made active while the app runs: label and table follow, and back with none
        UXShortcutTable* pt = new UXShortcutTable();
        pt.set((u8*)"mail.rawSource", (u8)'W', (i32)(UX_MOD_CTRL | UX_MOD_SHIFT));
        UXShortcuts.registerPreset((u8*)"Test preset", UXShortcuts.family(), pt);
        UXShortcuts.setActivePresetNamed((u8*)"Test preset");
        GetMenuStringA(GetMenu(mh), (u32)513, &lab[(i32)0], (i32)64, (u32)0);
        Stdio.printf("preset: raw source shows: %s\n", &lab[(i32)0]);
        Stdio.printf("preset: ctrl+shift+W chooses item %d (Raw Source 0)\n", pressKey(drv, mh, true, false, true, (u32)$57, (i32)2));
        UXShortcuts.setActivePresetNamed((u8*)0);
        GetMenuStringA(GetMenu(mh), (u32)513, &lab[(i32)0], (i32)64, (u32)0);
        Stdio.printf("no preset: raw source shows: %s\n", &lab[(i32)0]);
        // the shortcut editor (UXShortcutEditor): Raw Source recorded as Ctrl+Shift+K through the real queue;
        // while it records the accelerator table is left out, so the chord is the editor's key
        UXShortcutEditor* ed = UXShortcutEditor.runWith(bar, (UXWindow*)0);
        UXShortcutEditorView* lv = ed.listView();
        lv.select(ed.listModel().indexOf((u8*)"mail.rawSource"));
        lv.startRecording();
        pointer eh = drv.windowNative(ed.window().handle);
        Stdio.printf("editor: recording, ctrl+alt+U chooses item %d (none -1: the editor's key)\n", pressKeyRec(drv, eh, true, true, false, (u32)$55, (i32)2, lv));
        Stdio.printf("editor: still recording %d (0: a chord Raw Source already has, taken again)\n", lv.recording ? (i32)1 : (i32)0);
        lv.startRecording();
        Stdio.printf("editor: recording, ctrl+shift+K chooses item %d (none -1)\n", pressKeyRec(drv, eh, true, false, true, (u32)$4B, (i32)2, lv));
        GetMenuStringA(GetMenu(mh), (u32)513, &lab[(i32)0], (i32)64, (u32)0);
        Stdio.printf("editor: raw source shows: %s\n", &lab[(i32)0]);
        Stdio.printf("editor: accelerator %d/%d\n", accelOf((i32)513) / (i32)65536, accelOf((i32)513) % (i32)65536);
        u8 ok = (u8)0;
        i32 om = (i32)0;
        Stdio.printf("editor: the user's choice kept %d\n", UXShortcuts.overrideOf((u8*)"mail.rawSource", &ok, &om) && ok == (u8)'K' ? (i32)1 : (i32)0);
        Stdio.printf("editor: done recording, ctrl+shift+K chooses item %d (Raw Source 0)\n", pressKey(drv, mh, true, false, true, (u32)$4B, (i32)2));
        lv.startRecording();
        Stdio.printf("editor: recording, F7 chooses item %d (none -1)\n", pressKeyRec(drv, eh, false, false, false, (u32)$76, (i32)2, lv));
        Stdio.printf("editor: F7 recorded, accelerator %d/%d\n", accelOf((i32)513) / (i32)65536, accelOf((i32)513) % (i32)65536);
        ed.listModel().resetAll();
        // the presets pop-up: "No Preset" and the one registered above; choosing it changes the bar
        Stdio.printf("editor: preset pop-up has %d items (2)\n", ed.presetMenu() != (UXPopUpButton*)0 ? ed.presetMenu().count() : (i32)0);
        ed.choosePreset((i32)1);
        GetMenuStringA(GetMenu(mh), (u32)513, &lab[(i32)0], (i32)64, (u32)0);
        Stdio.printf("editor: Test preset chosen, raw source shows: %s\n", &lab[(i32)0]);
        ed.choosePreset((i32)0);
        GetMenuStringA(GetMenu(mh), (u32)513, &lab[(i32)0], (i32)64, (u32)0);
        Stdio.printf("editor: No Preset chosen, raw source shows: %s\n", &lab[(i32)0]);
        ed.close();
        GetMenuStringA(GetMenu(mh), (u32)513, &lab[(i32)0], (i32)64, (u32)0);
        Stdio.printf("editor: closed and reset, raw source shows: %s\n", &lab[(i32)0]);
        }

        // validation: Windows sends WM_INITMENU as the bar opens, and before an accelerator fires
        {
        pointer vh = drv.windowNative(win.handle);
        gHaveMessage = false;
        bar.setValidator(&self.validate);
        SendMessageA(vh, (u32)WM_INITMENU, GetMenu(vh), (pointer)0);
        i32 on0 = menuOn(vh, (u32)769);
        i32 g0 = pressKey(drv, vh, true, false, false, (u32)'G', (i32)3);
        if (g0 >= (i32)0)
            {
            bar.handleSelection((i32)5, g0); // as the run loop would: title 3 is object 5
            }
        i32 n0 = flags;
        gHaveMessage = true;
        i32 g1 = pressKey(drv, vh, true, false, false, (u32)'G', (i32)3);
        if (g1 >= (i32)0)
            {
            bar.handleSelection((i32)5, g1);
            }
        i32 on1 = menuOn(vh, (u32)769);
        Stdio.printf("validator: no message, Flag shows enabled %d, Ctrl+G fires it %d time(s); with one, Ctrl+G fires it %d, shows enabled %d\n",
                     on0, n0, flags - n0, on1);
        }

        // The OS delivers two menu picks, then a quit.  ids encode (title,item)+1:
        // File>Open = (0,1) -> 2 ; Edit>Cut = (1,0) -> 257.  They travel the real queue.
        pointer hwnd = drv.windowNative(win.handle);
        // the shortcut is spelled out after a tab, which Windows right-aligns
        u8 txt[64];
        GetMenuStringA(GetMenu(hwnd), (u32)257, &txt[(i32)0], (i32)64, (u32)0);
        bool shows = txt[0] == (u8)'C' && txt[3] == (u8)9 && txt[4] == (u8)'C' && txt[8] == (u8)'+' && txt[9] == (u8)'X' && txt[10] == (u8)0;
        Stdio.printf("cut shows its shortcut: %d\n", shows ? (i32)1 : (i32)0);
        PostMessageA(hwnd, (u32)WM_COMMAND, (pointer)2, (pointer)0);   // File > Open
        PostMessageA(hwnd, (u32)WM_COMMAND, (pointer)257, (pointer)0); // Edit > Cut
        // Ctrl+X typed: Control held, and the control code $18 the keyboard makes of it
        u8 keys[256];
        for (i32 k = (i32)0; k < (i32)256; k = k + (i32)1)
            {
            keys[k] = (u8)0;
            }
        keys[(i32)$11] = (u8)$80; // VK_CONTROL down
        SetKeyboardState(&keys[(i32)0]);
        PostMessageA(hwnd, (u32)WM_CHAR, (pointer)$18, (pointer)0);
        PostQuitMessage((i32)0);
        return (i32)0;
        }
    }

    void
    main(void)
    {
    UXWin32Driver* d = new UXWin32Driver();
    gDriver = d;
    Controller* c = new Controller();
    c.setDriver(d);
    UXApplication* app = new UXApplication();
    app.setDelegate(c);
    app.run();
    Stdio.printf("last-fired=%d cuts=%d\n", c.fired, c.cuts); // expect 4 (Cut, the last pick), twice
    if (c.fired == (i32)4 && c.cuts == (i32)2)
        {
        Stdio.printf("PASS: WM_COMMAND -> neutral MenuSelect -> bound method; Ctrl+X fires its item\n");
        }
    else
        {
        Stdio.printf("FAIL\n");
        }
    }
