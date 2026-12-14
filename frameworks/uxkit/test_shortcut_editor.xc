// test_shortcut_editor.xc — the keyboard shortcuts editor (UXShortcutEditor), neutrally: the list built
// from a menu bar and the registered commands, the search, recording a chord (taken, warned, refused, a
// character with no modifier, a chord another item has: swap, take or cancel), Backspace and Escape while
// recording, Reset and Reset All, no menu taking a key while a chord is recorded, and where
// "Keyboard Shortcuts…" goes.  No driver and no window, so it runs on every target.
#import <Stdio.xc>
#import "UXMenu.xc"
#import "UXEvent.xc"
#import "UXShortcuts.xc"
#import "UXShortcutEditor.xc"

i32 gFails;
void ck(bool ok, u8* what)
    {
    Stdio.printf(ok ? "  ok   %s\n" : "  FAIL %s\n", what);
    if (!ok)
        {
        gFails = gFails + (i32)1;
        }
    }
bool streq(u8* a, u8* b)
    {
    if (a == (u8*)0 || b == (u8*)0)
        {
        return a == b;
        }
    i32 i = (i32)0;
    while (a[i] != (u8)0 && a[i] == b[i])
        {
        i = i + (i32)1;
        }
    return a[i] == b[i];
    }
i32 gFired;
void fired(UXMenuItem* s)
    {
    gFired = gFired + (i32)1;
    }
// a key press: `key` a character (upper-case letter) or a UX_KEY_* code
UXEvent* keyEv(u16 key, u16 mods)
    {
    UXEvent* e = new UXEvent();
    e.kind = (u8)UXEventKeyDown;
    e.key = key;
    e.modifiers = mods;
    return e;
    }
// the chord a row has now, as an event carries it
bool chordIs(UXShortcutEditorModel* m, u8* ident, u8 key, i32 mods)
    {
    UXShortcutRow* r = m.rowFor(ident);
    if (r == (UXShortcutRow*)0)
        {
        return false;
        }
    u8 k = (u8)0;
    i32 got = m.chordOf(r, &k);
    return k == key && got == mods;
    }

UXMenuBar* makeBar(void)
    {
    UXMenuBar* bar = new UXMenuBar();
    UXMenu* app = bar.addMenu((u8*)"Mail");
    app.addItem((u8*)"About Mail", (callback void(UXMenuItem * sender))0).setRole((u8*)"about");
    app.addItem((u8*)"Settings…", (callback void(UXMenuItem * sender))0).setRole((u8*)"preferences");
    app.addSeparator();
    app.addItem((u8*)"Quit Mail", (callback void(UXMenuItem * sender))0).setRole((u8*)"quit");
    UXMenu* edit = bar.addMenu((u8*)"Edit");
    edit.addItem((u8*)"Copy", (callback void(UXMenuItem * sender))0).setRole((u8*)"copy");
    edit.addItem((u8*)"Paste", (callback void(UXMenuItem * sender))0).setRole((u8*)"paste");
    UXMenu* msg = bar.addMenu((u8*)"Message");
    msg.addItem((u8*)"Reply All", &fired).setIdent((u8*)"mail.replyAll").setShortcutMods((u16)'R', (i32)(UX_MOD_SHIFT | UX_MOD_COMMAND));
    msg.addItem((u8*)"Forward", &fired).setIdent((u8*)"mail.forward").setShortcutMods((u16)'F', (i32)(UX_MOD_SHIFT | UX_MOD_COMMAND));
    msg.addSeparator();
    UXMenu* move = msg.addSubmenu((u8*)"Move To");
    move.addItem((u8*)"Archive", &fired).setIdent((u8*)"mail.archive").setShortcutMods((u16)'A', (i32)(UX_MOD_CONTROL | UX_MOD_COMMAND));
    return bar;
    }

void main(void)
    {
    gUXCommandModifier = (u16)UX_MOD_CMD;
    UXShortcuts.setFamily((u8*)"apple");
    UXShortcuts.registerCommand((u8*)"format.bold", (u16)'B', (i32)UX_MOD_COMMAND);

    Stdio.printf("-- the list: every command of the menus, then the registered ones\n");
    UXMenuBar* bar = makeBar();
    UXShortcutEditorModel* m = new UXShortcutEditorModel();
    m.build(bar);
    // About, Settings, Quit, Copy, Paste, Reply All, Forward, Archive, format.bold
    ck(m.count() == (u32)9, "nine commands: separators and the submenu's own item left out");
    ck(m.rowFor((u8*)"mail.archive") != (UXShortcutRow*)0 && streq(m.rowFor((u8*)"mail.archive").title.cString(), (u8*)"Message › Move To › Archive"),
       "an item in a submenu is listed by its path");
    ck(m.rowFor((u8*)"edit.copy") != (UXShortcutRow*)0 && m.rowFor((u8*)"app.quit") != (UXShortcutRow*)0, "platform items by their role idents");
    ck(m.rowFor((u8*)"format.bold") != (UXShortcutRow*)0 && m.rowFor((u8*)"format.bold").item == (UXMenuItem*)0,
       "a registered command with no item is listed too");
    ck(streq(m.textOf(m.rowFor((u8*)"mail.replyAll")), (u8*)"⇧⌘R"), "Reply All shows ⇧⌘R");

    Stdio.printf("-- the search\n");
    m.filter((u8*)"reply");
    ck(m.count() == (u32)1 && streq(m.at((i32)0).ident.cString(), (u8*)"mail.replyAll"), "\"reply\" leaves Reply All");
    m.filter((u8*)"MOVE");
    ck(m.count() == (u32)1 && streq(m.at((i32)0).ident.cString(), (u8*)"mail.archive"), "\"MOVE\" finds Archive by its menu, either case");
    m.filter((u8*)"⌃⌘");
    ck(m.count() == (u32)1 && streq(m.at((i32)0).ident.cString(), (u8*)"mail.archive"), "the shortcut's own text is searched (⌃⌘)");
    m.filter((u8*)"");
    ck(m.count() == (u32)9, "an empty search shows them all again");

    Stdio.printf("-- recording\n");
    UXShortcutRow* reply = m.rowFor((u8*)"mail.replyAll");
    ck(m.record(reply, (u8)'Y', (i32)(UX_MOD_CMD | UX_MOD_ALT)) == (i32)UX_SCE_SET && chordIs(m, (u8*)"mail.replyAll", (u8)'Y', (i32)(UX_MOD_CMD | UX_MOD_ALT)),
       "a free chord is taken: Reply All is ⌥⌘Y");
    u8 ok = (u8)0;
    i32 om = (i32)0;
    ck(UXShortcuts.overrideOf((u8*)"mail.replyAll", &ok, &om) && ok == (u8)'Y', "...as the user's choice (UXShortcuts)");
    ck(m.changed(reply), "...and the row says the user changed it");
    ck(m.record(reply, (u8)'K', (i32)0) == (i32)UX_SCE_NEEDSMOD && chordIs(m, (u8*)"mail.replyAll", (u8)'Y', (i32)(UX_MOD_CMD | UX_MOD_ALT)),
       "a letter alone is typing: not taken");
    ck(m.record(reply, (u8)UX_MK_F1 + (u8)4, (i32)0) == (i32)UX_SCE_SET, "...but a function key alone is: F5");
    ck(m.record(reply, (u8)UX_MK_TAB, (i32)UX_MOD_CMD) == (i32)UX_SCE_REFUSED && m.why != (u8*)0 && chordIs(m, (u8*)"mail.replyAll", (u8)UX_MK_F1 + (u8)4, (i32)0),
       "Command-Tab is the system's: refused, with the reason, and F5 kept");
    ck(m.record(reply, (u8)UX_MK_SPACE, (i32)UX_MOD_CMD) == (i32)UX_SCE_WARNED && m.why != (u8*)0, "Command-Space is taken, with a warning");

    Stdio.printf("-- a chord another item has\n");
    UXShortcutRow* fwd = m.rowFor((u8*)"mail.forward");
    m.record(reply, (u8)'R', (i32)(UX_MOD_SHIFT | UX_MOD_CMD)); // back to ⇧⌘R
    ck(m.record(reply, (u8)'F', (i32)(UX_MOD_SHIFT | UX_MOD_CMD)) == (i32)UX_SCE_CONFLICT && m.conflictRow == fwd && m.hasConflict(),
       "⇧⌘F is Forward's: a conflict, nothing changed yet");
    ck(chordIs(m, (u8*)"mail.replyAll", (u8)'R', (i32)(UX_MOD_SHIFT | UX_MOD_CMD)) && chordIs(m, (u8*)"mail.forward", (u8)'F', (i32)(UX_MOD_SHIFT | UX_MOD_CMD)),
       "...both keep theirs while it waits");
    m.cancelConflict();
    ck(!m.hasConflict() && chordIs(m, (u8*)"mail.replyAll", (u8)'R', (i32)(UX_MOD_SHIFT | UX_MOD_CMD)), "Cancel: nothing changes");
    m.record(reply, (u8)'F', (i32)(UX_MOD_SHIFT | UX_MOD_CMD));
    ck(m.resolveConflict(true) == (i32)UX_SCE_SET && chordIs(m, (u8*)"mail.replyAll", (u8)'F', (i32)(UX_MOD_SHIFT | UX_MOD_CMD)) &&
       chordIs(m, (u8*)"mail.forward", (u8)'R', (i32)(UX_MOD_SHIFT | UX_MOD_CMD)), "Swap: Reply All ⇧⌘F, Forward ⇧⌘R");
    m.record(reply, (u8)'R', (i32)(UX_MOD_SHIFT | UX_MOD_CMD));
    ck(m.resolveConflict(false) == (i32)UX_SCE_SET && chordIs(m, (u8*)"mail.replyAll", (u8)'R', (i32)(UX_MOD_SHIFT | UX_MOD_CMD)) &&
       chordIs(m, (u8*)"mail.forward", (u8)0, (i32)0), "Take it: Reply All ⇧⌘R, Forward left with none");

    Stdio.printf("-- Reset, Reset All\n");
    m.reset(fwd);
    ck(chordIs(m, (u8*)"mail.forward", (u8)'F', (i32)(UX_MOD_SHIFT | UX_MOD_CMD)) && !m.changed(fwd), "Reset: Forward is ⇧⌘F again");
    m.clear(m.rowFor((u8*)"format.bold"));
    ck(chordIs(m, (u8*)"format.bold", (u8)0, (i32)0), "a registered command's shortcut taken away");
    m.resetAll();
    ck(chordIs(m, (u8*)"format.bold", (u8)'B', (i32)UX_MOD_CMD) && chordIs(m, (u8*)"mail.replyAll", (u8)'R', (i32)(UX_MOD_SHIFT | UX_MOD_CMD)),
       "Reset All: every one back to the application's");

    Stdio.printf("-- presets and the files' spelling\n");
    m.filter((u8*)"Shift+R");
    ck(m.count() == (u32)1 && streq(m.at((i32)0).ident.cString(), (u8*)"mail.replyAll"), "\"Shift+R\" finds Reply All by its spelling in files (Cmd+Shift+R)");
    m.filter((u8*)"");
    UXShortcutTable* pt = new UXShortcutTable();
    pt.set((u8*)"mail.forward", (u8)'J', (i32)(UX_MOD_CTRL | UX_MOD_CMD));
    UXShortcuts.registerPreset((u8*)"Test preset", (u8*)"apple", pt);
    ck(UXShortcuts.setActivePresetNamed((u8*)"Test preset") && streq(m.textOf(fwd), (u8*)"\u2303\u2318J"), "an active preset shows in the list: Forward ⌃⌘J");
    m.record(fwd, (u8)'L', (i32)(UX_MOD_CMD | UX_MOD_ALT));
    ck(streq(m.textOf(fwd), (u8*)"\u2325\u2318L"), "...and the user's own choice comes before it");
    m.resetAll();
    UXShortcuts.setActivePresetNamed((u8*)0);
    ck(streq(m.textOf(fwd), (u8*)"\u21e7\u2318F"), "no preset and reset: Forward ⇧⌘F again");

    Stdio.printf("-- the view's keys while recording; no menu takes them\n");
    UXShortcutEditorView* v = new UXShortcutEditorView();
    v.model = m;
    v.select(m.indexOf((u8*)"mail.archive"));
    UXEvent* ctrlCmdA = keyEv((u16)'A' | (u16)$1E00, (u16)(UX_MOD_CTRL | UX_MOD_CMD));
    gFired = (i32)0;
    ck(bar.performShortcut(ctrlCmdA) && gFired == (i32)1, "before recording, ⌃⌘A fires Archive");
    v.keyDown(keyEv((u16)UX_KEY_RETURN, (u16)0));
    ck(v.recording && UXShortcuts.recording(), "Return starts recording");
    gFired = (i32)0;
    ck(!bar.performShortcut(ctrlCmdA) && gFired == (i32)0, "while recording, no menu takes ⌃⌘A");
    v.keyDown(keyEv((u16)'K' | (u16)$2500, (u16)(UX_MOD_CMD | UX_MOD_ALT)));
    ck(!v.recording && !UXShortcuts.recording() && chordIs(m, (u8*)"mail.archive", (u8)'K', (i32)(UX_MOD_CMD | UX_MOD_ALT)),
       "⌥⌘K pressed: Archive takes it, recording ends");
    gFired = (i32)0;
    ck(bar.performShortcut(keyEv((u16)'K' | (u16)$2500, (u16)(UX_MOD_CMD | UX_MOD_ALT))) && gFired == (i32)1, "...and ⌥⌘K now fires Archive");
    v.keyDown(keyEv((u16)UX_KEY_RETURN, (u16)0));
    v.keyDown(keyEv((u16)'Q', (u16)0));
    ck(v.recording && v.msgLevel == (i32)2, "a letter alone while recording: said why, still recording");
    v.keyDown(keyEv((u16)UX_KEY_ESCAPE, (u16)0));
    ck(!v.recording && chordIs(m, (u8*)"mail.archive", (u8)'K', (i32)(UX_MOD_CMD | UX_MOD_ALT)), "Escape: left as it was");
    v.keyDown(keyEv((u16)UX_KEY_RETURN, (u16)0));
    v.keyDown(keyEv((u16)UX_KEY_BACKSPACE, (u16)0));
    ck(!v.recording && chordIs(m, (u8*)"mail.archive", (u8)0, (i32)0), "Backspace: no shortcut");
    v.keyDown(keyEv((u16)UX_KEY_DOWN, (u16)0));
    ck(v.sel == m.indexOf((u8*)"mail.archive") + (i32)1, "Down moves the selection");
    m.resetAll();

    Stdio.printf("-- a browser keeps its own\n");
    UXShortcuts.setFamily((u8*)"web");
    gUXCommandModifier = (u16)UX_MOD_CTRL;
    m.build(bar);
    ck(m.record(m.rowFor((u8*)"mail.replyAll"), (u8)'W', (i32)UX_MOD_CTRL) == (i32)UX_SCE_REFUSED && m.why != (u8*)0 &&
       streq(m.why, (u8*)"the browser keeps this one"), "on the web, Ctrl-W is refused: the browser keeps this one");
    ck(m.record(m.rowFor((u8*)"mail.replyAll"), (u8)'T', (i32)(UX_MOD_CTRL | UX_MOD_SHIFT)) == (i32)UX_SCE_REFUSED, "...and Ctrl-Shift-T");
    UXShortcuts.setFamily((u8*)"windows");
    m.build(bar);
    ck(m.record(m.rowFor((u8*)"mail.replyAll"), (u8)'E', (i32)(UX_MOD_CTRL | UX_MOD_ALT)) == (i32)UX_SCE_WARNED, "on Windows, Ctrl-Alt-E is taken with the AltGr warning");
    m.resetAll();

    Stdio.printf("-- where Keyboard Shortcuts… goes\n");
    UXShortcuts.setFamily((u8*)"apple");
    gUXCommandModifier = (u16)UX_MOD_CMD;
    UXMenuBar* b1 = makeBar();
    UXMenuItem* it1 = UXShortcutEditor.addEditorItem(b1);
    UXMenu* app = (UXMenu* ?)b1.menus.get((u32)0);
    ck(app.items.get((u32)2) == it1 && streq(it1.identifier(), (u8*)"app.keyboardShortcuts"), "Apple's: in the application menu, after Settings, as app.keyboardShortcuts");
    UXMenuBar* b2 = new UXMenuBar();
    UXMenu* a2 = b2.addMenu((u8*)"Mail");
    a2.addItem((u8*)"About Mail", (callback void(UXMenuItem * sender))0).setRole((u8*)"about");
    a2.addSeparator();
    a2.addItem((u8*)"Quit Mail", (callback void(UXMenuItem * sender))0).setRole((u8*)"quit");
    UXMenuItem* it2 = UXShortcutEditor.addEditorItem(b2);
    ck(a2.items.get((u32)1) == it2 && ((UXMenuItem* ?)a2.items.get((u32)2)).isSeparator, "...with no Settings: before the separator above Quit");
    UXShortcuts.setFamily((u8*)"windows");
    gUXCommandModifier = (u16)UX_MOD_CTRL;
    UXMenuBar* b3 = makeBar();
    UXMenuItem* it3 = UXShortcutEditor.addEditorItem(b3);
    UXMenu* e3 = (UXMenu* ?)b3.menus.get((u32)1);
    ck(e3.items.get(e3.items.count() - (u32)1) == it3 && ((UXMenuItem* ?)e3.items.get(e3.items.count() - (u32)2)).isSeparator,
       "elsewhere: at the end of the Edit menu, after a separator");

    Stdio.printf(gFails == (i32)0 ? "PASS: shortcut editor\n" : "FAIL: %d check(s)\n", gFails);
    }
