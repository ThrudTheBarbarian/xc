// test_shortcuts.xc — the layered keyboard shortcuts (UXShortcuts), neutrally: how a command is named
// (UXMenuItem.identifier and its fallbacks), the order the layers are asked in (the user's, the
// application's preset, the code's own, the built-in mapping), saving the user's choices, the change
// notification with the old and new shortcuts, the chords an application cannot or should not take, and
// the format bar's tooltip and the text view's Bold key following a changed shortcut.  No driver, so it
// runs on every target.
#import <Stdio.xc>
#import "UXMenu.xc"
#import "UXEvent.xc"
#import "UXShortcuts.xc"
#import "UXKeyValueStore.xc"
#import "UXFormatBar.xc"
#import "UXTextView.xc"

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

class Watcher : Object
    {
    i32 count;
    String* ident;
    i32 oldKey;
    i32 oldMods;
    i32 newKey;
    i32 newMods;
    String* newText;
    void heard(Notification* n)
        {
        count = count + (i32)1;
        ident = (String* ?)n.userInfo.get(String.withCString((u8*)"ident"));
        oldKey = ((Number* ?)n.userInfo.get(String.withCString((u8*)"oldKey"))).asI32();
        oldMods = ((Number* ?)n.userInfo.get(String.withCString((u8*)"oldMods"))).asI32();
        newKey = ((Number* ?)n.userInfo.get(String.withCString((u8*)"newKey"))).asI32();
        newMods = ((Number* ?)n.userInfo.get(String.withCString((u8*)"newMods"))).asI32();
        newText = (String* ?)n.userInfo.get(String.withCString((u8*)"newText"));
        }
    }

UXEvent* keyEv(u16 key, u16 mods)
    {
    UXEvent* e = new UXEvent();
    e.kind = (u8)UXEventKeyDown;
    e.key = key;
    e.modifiers = mods;
    return e;
    }

void main(void)
    {
    // ---- names ----------------------------------------------------------------------------------------
    Stdio.printf("-- naming a command (identifier)\n");
    UXMenuBar* bar = new UXMenuBar();
    UXMenu* view = bar.addMenu((u8*)"View");
    UXMenuItem* named = view.addItem((u8*)"Hide Sidebar", (callback void(UXMenuItem * sender))0).setIdent((u8*)"view.hideSidebar");
    UXMenuItem* copy = view.addItem((u8*)"Copy", (callback void(UXMenuItem * sender))0).setRole((u8*)"copy");
    UXMenuItem* quit = view.addItem((u8*)"Quit", (callback void(UXMenuItem * sender))0).setRole((u8*)"quit");
    UXMenuItem* byName = view.addItem((u8*)"Archive", (callback void(UXMenuItem * sender))0);
    byName.setName((u8*)"archive");
    UXMenu* sub = view.addSubmenu((u8*)"Zoom");
    UXMenuItem* bare = sub.addItem((u8*)"Actual Size", (callback void(UXMenuItem * sender))0);
    ck(streq(named.identifier(), (u8*)"view.hideSidebar"), "its ident");
    ck(streq(copy.identifier(), (u8*)"edit.copy") && streq(quit.identifier(), (u8*)"app.quit"), "a platform item's: edit.copy, app.quit");
    ck(streq(byName.identifier(), (u8*)"archive"), "else its action name");
    ck(streq(bare.identifier(), (u8*)""), "an item in no bar yet with none of these: none");
    view.assignPaths(view.title);
    ck(streq(bare.identifier(), (u8*)"View/Zoom/Actual Size"), "in a bar: its menu path, a submenu's under its title");
    ck(UXShortcuts.unnamed().count() == (u32)1 && streq(((String* ?)UXShortcuts.unnamed().get((u32)0)).cString(), (u8*)"View/Zoom/Actual Size"),
       "...and the path is noted as a missing ident, once");
    bare.identifier();
    ck(UXShortcuts.unnamed().count() == (u32)1, "...not again");

    // ---- layers ------------------------------------------------------------------------------------
    Stdio.printf("-- the layers, on Apple's platforms\n");
    UXShortcuts.setFamily((u8*)"apple");
    UXKeyValueStore* store = UXKeyValueStore.forDomain((u8*)"test.shortcuts");
    store.removeKey((u8*)"keys.apple");
    store.removeKey((u8*)"keys.windows");
    UXShortcuts.setAutosave((u8*)"keys", store);
    named.setShortcutMods((u16)'S', (i32)(UX_MOD_CONTROL | UX_MOD_COMMAND)); // Mail's Hide Sidebar
    ck(named.shortcutKeyFor(true) == (u8)'S' && named.shortcutModsFor(true) == (i32)(UX_MOD_CTRL | UX_MOD_CMD), "the code's own: Control-Command-S");
    ck(named.shortcutKeyFor(false) == (u8)'S' && named.shortcutModsFor(false) == (i32)(UX_MOD_CTRL | UX_MOD_SHIFT), "...elsewhere the built-in mapping: Ctrl+Shift+S");
    UXShortcutTable* preset = new UXShortcutTable();
    preset.set((u8*)"view.hideSidebar", (u8)'B', (i32)(UX_MOD_CMD | UX_MOD_ALT));
    UXShortcuts.setActivePreset(preset);
    ck(named.shortcutKeyFor(true) == (u8)'B' && named.shortcutModsFor(true) == (i32)(UX_MOD_CMD | UX_MOD_ALT), "the application's preset over it: Option-Command-B");
    ck(named.shortcutKeyFor(false) == (u8)'S', "...but only for this platform family: elsewhere still the code's");
    Watcher* w = new Watcher();
    NotificationCenter.shared().addObserver((Object*)w, &w.heard, String.withCString(UXShortcutsDidChangeNotification), (Object*)0);
    UXShortcuts.setOverride((u8*)"view.hideSidebar", (u16)'H', (i32)(UX_MOD_CMD | UX_MOD_SHIFT));
    ck(named.shortcutKeyFor(true) == (u8)'H' && named.shortcutModsFor(true) == (i32)(UX_MOD_CMD | UX_MOD_SHIFT), "the user's over both: Shift-Command-H");
    ck(w.count == (i32)1 && streq(w.ident.cString(), (u8*)"view.hideSidebar"), "the change is posted, naming the command");
    ck(w.oldKey == (i32)'B' && w.oldMods == (i32)(UX_MOD_CMD | UX_MOD_ALT) && w.newKey == (i32)'H' && w.newMods == (i32)(UX_MOD_CMD | UX_MOD_SHIFT),
       "...with the old shortcut (the preset's) and the new");
    ck(streq(w.newText.cString(), (u8*)"⇧⌘H"), "...and the new as people read it");
    u8 ok = (u8)0;
    i32 om = (i32)0;
    ck(UXShortcuts.overrideOf((u8*)"view.hideSidebar", &ok, &om) && ok == (u8)'H', "overrideOf reads it back");
    // the encoding a driver reads carries it
    u8* enc = named.encoded();
    ck(UXMenuKey.keyFor(enc, true) == (u8)'H' && UXMenuKey.modsFor(enc, true) == (i32)(UX_MOD_CMD | UX_MOD_SHIFT), "the item's encoding (what a driver builds from) has it");
    UXShortcuts.setOverride((u8*)"view.hideSidebar", (u16)0, (i32)0);
    ck(named.shortcutKeyFor(true) == (u8)0 && w.count == (i32)2 && w.newKey == (i32)0, "the user's choice of no shortcut at all wins too");
    UXEvent* hit = keyEv((u16)'S', (u16)(UX_MOD_CTRL | UX_MOD_CMD));
    ck(!bar.performShortcut(hit), "...so the code's own chord no longer fires it");

    Stdio.printf("-- saving the user's choices\n");
    UXShortcuts.setOverride((u8*)"view.hideSidebar", (u16)'J', (i32)UX_MOD_CMD);
    ck(store.stringFor((u8*)"keys.apple") != (u8*)0, "saved under the key, for this family");
    gUXScUser = (UXShortcutTable*)0; // as on the next launch
    UXShortcuts.setAutosave((u8*)"keys", store);
    ck(named.shortcutKeyFor(true) == (u8)'J', "read back on the next launch");
    UXShortcuts.setActivePreset((UXShortcutTable*)0); // a preset is the running family's own
    UXShortcuts.setFamily((u8*)"windows");
    ck(named.shortcutKeyFor(false) == (u8)'S' && named.shortcutModsFor(false) == (i32)(UX_MOD_CTRL | UX_MOD_SHIFT),
       "another family has its own: none chosen there, so the code's (Ctrl+Shift+S)");
    UXShortcuts.setOverride((u8*)"view.hideSidebar", (u16)'K', (i32)(UX_MOD_CTRL | UX_MOD_ALT));
    u8* enc2 = named.encoded();
    ck(UXMenuKey.keyFor(enc2, false) == (u8)'K' && UXMenuKey.modsFor(enc2, false) == (i32)(UX_MOD_CTRL | UX_MOD_ALT),
       "a choice made off Apple's platforms is what the encoding gives there");
    UXShortcuts.setFamily((u8*)"apple");
    UXShortcuts.setActivePreset(preset);
    ck(named.shortcutKeyFor(true) == (u8)'J', "...and the Mac's choice is untouched");
    UXShortcuts.clearOverride((u8*)"view.hideSidebar");
    ck(named.shortcutKeyFor(true) == (u8)'B', "clearOverride: back to the preset");
    UXShortcuts.setActivePreset((UXShortcutTable*)0);
    ck(named.shortcutKeyFor(true) == (u8)'S', "no preset: back to the code's");
    UXShortcuts.setOverride((u8*)"edit.copy", (u16)'C', (i32)(UX_MOD_CMD | UX_MOD_ALT));
    UXShortcuts.clearAllOverrides();
    ck(UXShortcuts.user().count() == (u32)0 && store.stringFor((u8*)"keys.apple") == (u8*)0, "clearAllOverrides: none left, nothing saved");

    // ---- reserved chords -----------------------------------------------------------------------------
    Stdio.printf("-- chords an application cannot or should not take\n");
    u8* why = (u8*)0;
    ck(UXShortcuts.reserved((u8)'W', (i32)UX_MOD_CTRL, (u8*)"web", &why) == (i32)UX_SC_REFUSE && streq(why, (u8*)"the browser keeps this one"),
       "the web: Ctrl+W is the browser's");
    ck(UXShortcuts.reserved((u8)'T', (i32)(UX_MOD_CMD | UX_MOD_SHIFT), (u8*)"web", &why) == (i32)UX_SC_REFUSE, "...Shift-Command-T");
    ck(UXShortcuts.reserved((u8)UX_MK_TAB, (i32)UX_MOD_CTRL, (u8*)"web", &why) == (i32)UX_SC_REFUSE, "...Ctrl+Tab");
    ck(UXShortcuts.reserved((u8)'N', (i32)UX_MOD_CMD, (u8*)"web", &why) == (i32)UX_SC_REFUSE, "...Command-N");
    ck(UXShortcuts.reserved((u8)'Q', (i32)UX_MOD_CMD, (u8*)"web", &why) == (i32)UX_SC_REFUSE, "...Command-Q");
    ck(UXShortcuts.reserved((u8)'W', (i32)UX_MOD_CMD, (u8*)"apple", &why) == (i32)UX_SC_FREE, "an application's own: Command-W is free");
    ck(UXShortcuts.reserved((u8)UX_MK_SPACE, (i32)UX_MOD_CTRL, (u8*)"windows", &why) == (i32)UX_SC_WARN, "Ctrl+Space: an input method's, a warning");
    ck(UXShortcuts.reserved((u8)UX_MK_SPACE, (i32)UX_MOD_CMD, (u8*)"apple", &why) == (i32)UX_SC_WARN, "Command-Space: the system's, a warning");
    ck(UXShortcuts.reserved((u8)UX_MK_SPACE, (i32)(UX_MOD_CTRL | UX_MOD_SHIFT), (u8*)"linux", &why) == (i32)UX_SC_WARN, "Ctrl+Shift+Space on Linux: a warning");
    ck(UXShortcuts.reserved((u8)UX_MK_SPACE, (i32)(UX_MOD_CTRL | UX_MOD_SHIFT), (u8*)"windows", &why) == (i32)UX_SC_FREE, "...not on Windows");
    ck(UXShortcuts.reserved((u8)UX_MK_TAB, (i32)UX_MOD_CMD, (u8*)"apple", &why) == (i32)UX_SC_REFUSE, "Command-Tab: the system's");
    ck(UXShortcuts.reserved((u8)UX_MK_F1 + (u8)3, (i32)UX_MOD_ALT, (u8*)"windows", &why) == (i32)UX_SC_REFUSE, "Alt+F4: the system's");
    ck(UXShortcuts.reserved((u8)'U', (i32)(UX_MOD_CTRL | UX_MOD_ALT), (u8*)"windows", &why) == (i32)UX_SC_WARN, "Ctrl+Alt+U: the AltGr hazard, a warning");
    UXShortcuts.setFamily((u8*)"web");
    i32 lv = UXShortcuts.setOverride((u8*)"view.hideSidebar", (u16)'W', (i32)UX_MOD_CTRL);
    ck(lv == (i32)UX_SC_REFUSE && UXShortcuts.reservedFor((u8*)"view.hideSidebar", &why) == (i32)UX_SC_REFUSE,
       "an override onto a reserved chord is flagged (setOverride, reservedFor)");
    UXShortcuts.clearAllOverrides();
    UXShortcuts.setFamily((u8*)"apple");

    // ---- the format bar and the text view --------------------------------------------------------
    Stdio.printf("-- Bold's shortcut, changed\n");
    gUXCommandModifier = (u16)UX_MOD_CMD;
    UXFormatBar* fb = new UXFormatBar();
    UXFormatButton* boldBtn = (UXFormatButton*)0;
    for (u32 i = (u32)0; i < fb.buttons.count(); i = i + (u32)1)
        {
        UXFormatButton* b = (UXFormatButton*)fb.buttons.get(i);
        if (b.command == (i32)UX_FMT_CMD_BOLD)
            {
            boldBtn = b;
            }
        }
    ck(boldBtn != (UXFormatButton*)0 && streq(fb.tipOf(boldBtn), (u8*)"Bold (⌘B)"), "the format bar's Bold says Bold (⌘B)");
    UXShortcuts.setOverride((u8*)"format.bold", (u16)'B', (i32)(UX_MOD_CMD | UX_MOD_SHIFT));
    ck(boldBtn != (UXFormatButton*)0 && streq(fb.tipOf(boldBtn), (u8*)"Bold (⇧⌘B)"), "...and Bold (⇧⌘B) once the shortcut is changed");
    ck(UXTextView.styleKeyOf(keyEv((u16)'B', (u16)(UX_MOD_CMD | UX_MOD_SHIFT)), (i32)'b') == (i32)1, "the text view's Bold key follows: Shift-Command-B");
    ck(UXTextView.styleKeyOf(keyEv((u16)'B', (u16)UX_MOD_CMD), (i32)'b') == (i32)0, "...and Command-B is no longer Bold");
    UXShortcuts.clearAllOverrides();
    ck(boldBtn != (UXFormatButton*)0 && streq(fb.tipOf(boldBtn), (u8*)"Bold (⌘B)"), "cleared: Bold (⌘B) again");
    ck(UXTextView.styleKeyOf(keyEv((u16)'I', (u16)UX_MOD_CMD), (i32)'i') == (i32)2, "Command-I is still Italic");

    Stdio.printf(gFails == (i32)0 ? "PASS: layered shortcuts\n" : "FAIL: %d check(s)\n", gFails);
    }
