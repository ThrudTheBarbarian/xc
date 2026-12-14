// UXShortcuts.xc — which keyboard shortcut each command has, in layers the user and the app can change.
//
// A command is named by a stable identifier (UXMenuItem.setIdent, or registerCommand for one with no
// menu item, such as the format bar's Bold).  Its shortcut is found in layers, the first that has it
// winning:
//   1. the user's own choice (setOverride), saved per application and per platform family;
//   2. the application's preset for this platform family (setActivePreset);
//   3. the shortcut the code gave it (setShortcutMods, setShortcutElsewhere, registerCommand);
//   4. the built-in mapping off Apple's platforms (UXMenuKey.resolveMods), for (3) given the Mac's way.
// One resolver (resolve) answers for menus, key presses and anything that shows a shortcut, so they
// always agree.  A change posts UXShortcutsDidChangeNotification, whose info holds "ident" and the old
// and new key and modifiers ("oldKey", "oldMods", "newKey", "newMods") and their text ("oldText",
// "newText"); menus and tooltips that show the shortcut refresh on it.
//
// A layer's shortcut is a key (a UXMenuKey byte: an upper-case letter, a mark, a UX_MK_* key; 0 for no
// shortcut at all) and the modifier keys as an event carries them on that platform family (UX_MOD_SHIFT,
// _CTRL, _ALT, _CMD), so what the user recorded on Windows is what Windows gets.
//
// Some chords are never the application's to take: the browser keeps Control-W, -T, -N; an input method
// switches on Control-Space.  reserved() names them, so an editor can refuse or warn, and reservedFor()
// says whether a command's shortcut is one.

#import "UXViewDriver.xc" // UXMenuKey, UX_MK_*
#import "UXEvent.xc"      // UX_MOD_*, gUXCommandModifier
#import "UXKeyValueStore.xc"
#import "UXString.xc"
#import "NotificationCenter.xc"
#import <PlatformCore.xc> // Platform.env
#import <Stdio.xc>        // Stdio.error, for UX_DEBUG
#import "Array.xc"

#define UXShortcutsDidChangeNotification (u8*)"UXShortcutsDidChange"

// what reserved() says of a chord
#define UX_SC_FREE 0   // the application may use it
#define UX_SC_WARN 1   // it may, but something else often wants it (an input method, AltGr)
#define UX_SC_REFUSE 2 // the platform or the browser keeps it: the application never sees it

// One command's shortcut in a layer.
class UXShortcutEntry : Object
    {
    String* ident;
    u8 key;   // 0: no shortcut
    i32 mods; // UX_MOD_* as an event carries them on the layer's platform family
    }

// A layer: command identifier -> shortcut.
class UXShortcutTable : Object
    {
    Array<UXShortcutEntry>* entries;
    void init(void)
        {
        entries = new Array();
        }
    u32 count(void)
        {
        return entries.count();
        }
    UXShortcutEntry* at(u32 i)
        {
        return (UXShortcutEntry* ?)entries.get(i);
        }
    UXShortcutEntry* find(u8* ident)
        {
        if (ident == (u8*)0)
            {
            return (UXShortcutEntry*)0;
            }
        for (u32 i = (u32)0; i < entries.count(); i = i + (u32)1)
            {
            UXShortcutEntry* e = (UXShortcutEntry* ?)entries.get(i);
            if (UXStr.same(e.ident.cString(), ident))
                {
                return e;
                }
            }
        return (UXShortcutEntry*)0;
        }
    // The command's shortcut in this layer: `key` 0 means it has none (not "not in the layer").
    void set(u8* ident, u8 key, i32 mods)
        {
        UXShortcutEntry* e = self.find(ident);
        if (e == (UXShortcutEntry*)0)
            {
            e = new UXShortcutEntry();
            e.ident = String.withCString(ident);
            entries.add(e);
            }
        e.key = key;
        e.mods = key != (u8)0 ? mods : (i32)0;
        }
    bool remove(u8* ident)
        {
        for (u32 i = (u32)0; i < entries.count(); i = i + (u32)1)
            {
            UXShortcutEntry* e = (UXShortcutEntry* ?)entries.get(i);
            if (UXStr.same(e.ident.cString(), ident))
                {
                entries.removeAt(i);
                return true;
                }
            }
        return false;
        }
    // As saved: one line per command, "ident<TAB>key<TAB>mods", the numbers in decimal.
    String* serialise(void)
        {
        String* s = String.withCString((u8*)"");
        for (u32 i = (u32)0; i < entries.count(); i = i + (u32)1)
            {
            UXShortcutEntry* e = (UXShortcutEntry* ?)entries.get(i);
            s = String.withFormat("%s%s\t%d\t%d\n", s.cString(), e.ident.cString(), (i32)e.key, e.mods);
            }
        return s;
        }
    static UXShortcutTable* parse(u8* s)
        {
        UXShortcutTable* t = new UXShortcutTable();
        if (s == (u8*)0)
            {
            return t;
            }
        i32 i = (i32)0;
        while (s[i] != (u8)0)
            {
            i32 start = i;
            i32 tab1 = (i32)-1;
            i32 tab2 = (i32)-1;
            while (s[i] != (u8)0 && s[i] != (u8)10)
                {
                if (s[i] == (u8)9)
                    {
                    if (tab1 < (i32)0)
                        {
                        tab1 = i;
                        }
                    else if (tab2 < (i32)0)
                        {
                        tab2 = i;
                        }
                    }
                i = i + (i32)1;
                }
            if (tab1 > start && tab2 > tab1)
                {
                String* id = String.withBytes(&s[start], (u32)(tab1 - start));
                i32 k = UXShortcutTable.decimal(s, tab1 + (i32)1, tab2);
                i32 m = UXShortcutTable.decimal(s, tab2 + (i32)1, i);
                t.set(id.cString(), (u8)k, m);
                }
            if (s[i] == (u8)10)
                {
                i = i + (i32)1;
                }
            }
        return t;
        }
    static i32 decimal(u8* s, i32 from, i32 to)
        {
        i32 v = (i32)0;
        for (i32 i = from; i < to; i = i + (i32)1)
            {
            if (s[i] >= (u8)'0' && s[i] <= (u8)'9')
                {
                v = v * (i32)10 + (i32)(s[i] - (u8)'0');
                }
            }
        return v;
        }
    }

UXShortcutTable* gUXScUser;     // layer 1, the user's (this platform family's)
UXShortcutTable* gUXScPreset;   // layer 2, the application's preset for this family, or 0
UXShortcutTable* gUXScCommands; // registerCommand's shortcuts, as the Mac names them (layer 3)
UXKeyValueStore* gUXScStore;    // where layer 1 is saved (setAutosave), or 0
u8* gUXScKey;                   // ...under this key, with ".<family>" after it
u8* gUXScFamily;                // setFamily's, or 0: worked out (family)
Array<String>* gUXScUnnamed;    // the menu paths that stood in for a missing ident (warned once each)

class UXShortcuts
    {
    // ---- the platform family ------------------------------------------------------------------------
    // "apple", "windows", "linux" or "web": what a user's choices are saved for, and what the reserved
    // chords are checked against.  The web is its own family on every system (the browser keeps keys).
    static u8* family(void)
        {
        if (gUXScFamily != (u8*)0)
            {
            return gUXScFamily;
            }
#if ARCH_wasm32
        return (u8*)"web";
#else
        if (gUXCommandModifier == (u16)UX_MOD_CMD)
            {
            return (u8*)"apple";
            }
#if OS_windows
        return (u8*)"windows";
#else
        return (u8*)"linux";
#endif
#endif
        }
    // For tests: the family to act as (0: work it out again).  The user's layer is read again for it.
    static void setFamily(u8* f)
        {
        gUXScFamily = f != (u8*)0 ? UXStr.dup(f) : (u8*)0;
        UXShortcuts.load();
        }
    // Whether shortcuts here are read the Mac's way (Command the command key): on Apple's platforms, and
    // in a browser on a Mac.  The user's and the preset's layers apply to that side of an item's shortcut.
    static bool appleSide(void)
        {
        u8* f = UXShortcuts.family();
        if (UXStr.same(f, (u8*)"apple"))
            {
            return true;
            }
        return UXStr.same(f, (u8*)"web") && gUXCommandModifier == (u16)UX_MOD_CMD;
        }

    // ---- saving the user's layer ----------------------------------------------------------------------
    // Where the user's shortcuts are kept: `store` under `key` (one entry per platform family, so a
    // choice made on Windows is not imposed on a Mac).  As UXToolbar does, give the application's own
    // domain: UXShortcuts.setAutosave((u8*)"shortcuts", UXKeyValueStore.forDomain((u8*)"e3mail")).  The
    // saved choices are read at once.
    static void setAutosave(u8* key, UXKeyValueStore* store)
        {
        gUXScKey = key != (u8*)0 ? UXStr.dup(key) : (u8*)0;
        gUXScStore = store;
        UXShortcuts.load();
        }
    static String* storeKey(void)
        {
        return String.withFormat("%s.%s", gUXScKey, UXShortcuts.family());
        }
    static void load(void)
        {
        if (gUXScStore != (UXKeyValueStore*)0 && gUXScKey != (u8*)0)
            {
            String* k = UXShortcuts.storeKey();
            gUXScUser = UXShortcutTable.parse(gUXScStore.stringFor(k.cString()));
            }
        else
            {
            gUXScUser = new UXShortcutTable();
            }
        }
    static void save(void)
        {
        if (gUXScStore == (UXKeyValueStore*)0 || gUXScKey == (u8*)0)
            {
            return;
            }
        String* k = UXShortcuts.storeKey();
        if (UXShortcuts.user().count() == (u32)0)
            {
            gUXScStore.removeKey(k.cString());
            }
        else
            {
            String* v = UXShortcuts.user().serialise();
            gUXScStore.setString(k.cString(), v.cString());
            }
        }
    // A browser is on a Mac or not, so the web's layers keep the command key as Command (UX_MOD_CMD)
    // whichever key the browser has for it, and read it back for the side asked for (forSide).
    static i32 toStored(i32 mods)
        {
        if (!UXStr.same(UXShortcuts.family(), (u8*)"web") || (mods & (i32)gUXCommandModifier) == (i32)0)
            {
            return mods;
            }
        return (mods & ~(i32)gUXCommandModifier) | (i32)UX_MOD_CMD;
        }
    // A layer's modifiers read for Apple's side or the other (the web's command key as Control there).
    static i32 forSide(i32 mods, bool apple)
        {
        if (apple || !UXStr.same(UXShortcuts.family(), (u8*)"web") || (mods & (i32)UX_MOD_CMD) == (i32)0)
            {
            return mods;
            }
        return (mods & ~(i32)UX_MOD_CMD) | (i32)UX_MOD_CTRL;
        }
    static UXShortcutTable* user(void)
        {
        if (gUXScUser == (UXShortcutTable*)0)
            {
            gUXScUser = new UXShortcutTable();
            }
        return gUXScUser;
        }

    // ---- the user's layer -------------------------------------------------------------------------------
    // The user's shortcut for a command on this platform family: `key` a character or a UX_KEY_* key (as
    // UXMenuItem.setShortcutMods takes; 0 for no shortcut at all), `mods` UX_MOD_* as this platform's
    // keyboard has them (UX_MOD_CTRL is Control here, UX_MOD_CMD Command on Apple's).  Saved, and the
    // change posted.  Returns what reserved() says of the chord (UX_SC_*): it is set either way.
    static i32 setOverride(u8* ident, u16 key, i32 mods)
        {
        u8 k = UXMenuKey.fromKeyCode(key);
        u8 ok = (u8)0;
        i32 om = UXShortcuts.resolveIdent(ident, &ok);
        UXShortcuts.user().set(ident, k, UXShortcuts.toStored(mods));
        UXShortcuts.save();
        u8 nk = (u8)0;
        i32 nm = UXShortcuts.resolveIdent(ident, &nk);
        UXShortcuts.changed(ident, ok, om, nk, nm);
        u8* why = (u8*)0;
        return UXShortcuts.reserved(k, mods, UXShortcuts.family(), &why);
        }
    // Back to what the preset or the code gives it.
    static void clearOverride(u8* ident)
        {
        u8 ok = (u8)0;
        i32 om = UXShortcuts.resolveIdent(ident, &ok);
        if (!UXShortcuts.user().remove(ident))
            {
            return;
            }
        UXShortcuts.save();
        u8 nk = (u8)0;
        i32 nm = UXShortcuts.resolveIdent(ident, &nk);
        UXShortcuts.changed(ident, ok, om, nk, nm);
        }
    // Every one of the user's choices dropped.
    static void clearAllOverrides(void)
        {
        if (UXShortcuts.user().count() == (u32)0)
            {
            return;
            }
        gUXScUser = new UXShortcutTable();
        UXShortcuts.save();
        UXShortcuts.changed((u8*)"", (u8)0, (i32)0, (u8)0, (i32)0);
        }
    // Whether the user chose a shortcut for the command, and which (key 0: none at all).
    static bool overrideOf(u8* ident, u8* key, i32* mods)
        {
        UXShortcutEntry* e = UXShortcuts.user().find(ident);
        if (e == (UXShortcutEntry*)0)
            {
            return false;
            }
        *key = e.key;
        *mods = e.mods;
        return true;
        }

    // ---- the application's preset -------------------------------------------------------------------
    // The application's shortcuts for this platform family, between the user's and the code's (0: none).
    static void setActivePreset(UXShortcutTable* t)
        {
        gUXScPreset = t;
        UXShortcuts.changed((u8*)"", (u8)0, (i32)0, (u8)0, (i32)0);
        }

    // ---- commands with no menu item ----------------------------------------------------------------------
    // A command reached by a key but not from a menu (the format bar's Bold): its shortcut as the Mac
    // names it (UX_MOD_COMMAND...), resolved like an item's.
    static void registerCommand(u8* ident, u16 key, i32 macMods)
        {
        if (gUXScCommands == (UXShortcutTable*)0)
            {
            gUXScCommands = new UXShortcutTable();
            }
        if (gUXScCommands.find(ident) == (UXShortcutEntry*)0)
            {
            gUXScCommands.set(ident, UXMenuKey.fromKeyCode(key), macMods);
            }
        }

    // ---- the resolver -----------------------------------------------------------------------------
    // A command's shortcut on Apple's platforms (`apple`) or elsewhere: its key in *outKey (0: none) and
    // its modifier keys as the result.  The user's and the preset's layers apply where `apple` is this
    // platform's side (appleSide); the code's own shortcut (macKey...otherMods, as UXMenuItem keeps it) and the
    // built-in mapping otherwise.
    static i32 resolve(u8* ident, u8 macKey, i32 macMods, bool other, u8 otherKey, i32 otherMods, bool apple, u8* outKey)
        {
        if (ident != (u8*)0 && ident[0] != (u8)0 && (apple == UXShortcuts.appleSide() || UXStr.same(UXShortcuts.family(), (u8*)"web")))
            {
            UXShortcutEntry* e = UXShortcuts.user().find(ident);
            if (e == (UXShortcutEntry*)0 && gUXScPreset != (UXShortcutTable*)0)
                {
                e = gUXScPreset.find(ident);
                }
            if (e != (UXShortcutEntry*)0)
                {
                *outKey = e.key;
                return e.key != (u8)0 ? UXShortcuts.forSide(e.mods, apple) : (i32)0;
                }
            }
        *outKey = UXMenuKey.resolveKey(macKey, macMods, other, otherKey, otherMods, apple);
        return *outKey != (u8)0 ? UXMenuKey.resolveMods(macKey, macMods, other, otherKey, otherMods, apple) : (i32)0;
        }
    // A registered command's shortcut on this platform (registerCommand).
    static i32 resolveIdent(u8* ident, u8* outKey)
        {
        UXShortcutEntry* c = gUXScCommands != (UXShortcutTable*)0 ? gUXScCommands.find(ident) : (UXShortcutEntry*)0;
        u8 mk = c != (UXShortcutEntry*)0 ? c.key : (u8)0;
        i32 mm = c != (UXShortcutEntry*)0 ? c.mods : (i32)0;
        return UXShortcuts.resolve(ident, mk, mm, false, (u8)0, (i32)0, UXShortcuts.appleSide(), outKey);
        }
    // A command's shortcut as the platform writes it for people ("⌘B", "Ctrl+B"), or 0 for none.
    static u8* textOf(u8* ident)
        {
        u8 k = (u8)0;
        i32 m = UXShortcuts.resolveIdent(ident, &k);
        return UXMenuKey.shortcutText(k, m, UXShortcuts.appleSide());
        }

    // ---- chords the application cannot or should not take -------------------------------------------
    // What a family does with a chord (UX_SC_*), and why in *why ("the browser keeps this one").  `mods`
    // as an event carries them.  The browser's own: Control/Command with W, T, N, Shift-T, Tab and
    // Shift-Tab, and Command-Q, never reach a page.  Input methods switch on Control-Space (Command-Space
    // is Spotlight or the input source on Apple's; Control-Shift-Space on some Linux input methods).  The
    // system's: Command-Tab, Alt-Tab, Alt-F4.  And Control-Alt with a letter is AltGr on many keyboards
    // off Apple's platforms, so it can stop a character being typed.
    static i32 reserved(u8 key, i32 mods, u8* fam, u8** why)
        {
        *why = (u8*)0;
        if (key == (u8)0)
            {
            return (i32)UX_SC_FREE;
            }
        bool shift = (mods & (i32)UX_MOD_SHIFT) != (i32)0;
        bool ctrl = (mods & (i32)UX_MOD_CTRL) != (i32)0;
        bool alt = (mods & (i32)UX_MOD_ALT) != (i32)0;
        bool cmd = (mods & (i32)UX_MOD_CMD) != (i32)0;
        bool web = UXStr.same(fam, (u8*)"web");
        bool apple = UXStr.same(fam, (u8*)"apple");
        bool cmdKey = ctrl || cmd; // the browser's command key is either, by system
        if (web && cmdKey && !alt)
            {
            if (!shift && (key == (u8)'W' || key == (u8)'T' || key == (u8)'N'))
                {
                *why = (u8*)"the browser keeps this one";
                return (i32)UX_SC_REFUSE;
                }
            if (shift && key == (u8)'T')
                {
                *why = (u8*)"the browser keeps this one";
                return (i32)UX_SC_REFUSE;
                }
            if (key == (u8)UX_MK_TAB)
                {
                *why = (u8*)"the browser keeps this one";
                return (i32)UX_SC_REFUSE;
                }
            if (cmd && !shift && key == (u8)'Q')
                {
                *why = (u8*)"the browser keeps this one";
                return (i32)UX_SC_REFUSE;
                }
            }
        if (key == (u8)UX_MK_SPACE)
            {
            if (ctrl && !cmd && !alt && !shift)
                {
                *why = (u8*)"an input method may switch on it";
                return (i32)UX_SC_WARN;
                }
            if (cmd && !ctrl && !alt && !shift && (apple || web))
                {
                *why = (u8*)"the system uses it (Spotlight, the input source)";
                return (i32)UX_SC_WARN;
                }
            if (ctrl && shift && !cmd && !alt && UXStr.same(fam, (u8*)"linux"))
                {
                *why = (u8*)"an input method may switch on it";
                return (i32)UX_SC_WARN;
                }
            }
        if (key == (u8)UX_MK_TAB && ((apple && cmd && !ctrl) || (!apple && alt && !ctrl)))
            {
            *why = (u8*)"the system switches applications with it";
            return (i32)UX_SC_REFUSE;
            }
        if (!apple && alt && !ctrl && !shift && key == (u8)UX_MK_F1 + (u8)3) // Alt-F4
            {
            *why = (u8*)"the system closes the window with it";
            return (i32)UX_SC_REFUSE;
            }
        if (!apple && !web && ctrl && alt && ((key >= (u8)'A' && key <= (u8)'Z') || (key >= (u8)'0' && key <= (u8)'9')))
            {
            *why = (u8*)"Control-Alt is AltGr on many keyboards, which types characters with it";
            return (i32)UX_SC_WARN;
            }
        return (i32)UX_SC_FREE;
        }
    // What reserved() says of the shortcut the user's or the preset's layer gives a command here (UX_SC_FREE
    // when neither does), with the reason in *why.
    static i32 reservedFor(u8* ident, u8** why)
        {
        *why = (u8*)0;
        UXShortcutEntry* e = UXShortcuts.user().find(ident);
        if (e == (UXShortcutEntry*)0 && gUXScPreset != (UXShortcutTable*)0)
            {
            e = gUXScPreset.find(ident);
            }
        if (e == (UXShortcutEntry*)0)
            {
            return (i32)UX_SC_FREE;
            }
        return UXShortcuts.reserved(e.key, e.mods, UXShortcuts.family(), why);
        }

    // ---- a command with no ident -----------------------------------------------------------------------
    // An item that names no ident stands in for one with its menu path ("Format/Show Fonts"), which breaks
    // when the title is renamed or translated: said once per path, on the error stream when UX_DEBUG is
    // set, and kept for unnamed().
    static void warnUnnamed(u8* path)
        {
        if (gUXScUnnamed == (Array<String>*)0)
            {
            gUXScUnnamed = new Array();
            }
        for (u32 i = (u32)0; i < gUXScUnnamed.count(); i = i + (u32)1)
            {
            if (UXStr.same(((String* ?)gUXScUnnamed.get(i)).cString(), path))
                {
                return;
                }
            }
        gUXScUnnamed.add(String.withCString(path));
        String* dbg = Platform.env(String.withCString((u8*)"UX_DEBUG"));
        if (dbg != (String*)0 && dbg.byteLength() > (u32)0)
            {
            Stdio.error(String.withFormat("UXKit: menu item \"%s\" has no ident; shortcuts for it won't survive a rename or translation\n", path));
            }
        }
    // The menu paths that stood in for a missing ident so far.
    static Array<String>* unnamed(void)
        {
        if (gUXScUnnamed == (Array<String>*)0)
            {
            gUXScUnnamed = new Array();
            }
        return gUXScUnnamed;
        }

    // ---- telling ------------------------------------------------------------------------------------------
    // `ident` "" when many changed at once (a preset, every choice dropped).
    static void changed(u8* ident, u8 oldKey, i32 oldMods, u8 newKey, i32 newMods)
        {
        if (ident[0] != (u8)0 && oldKey == newKey && oldMods == newMods)
            {
            return;
            }
        bool apple = UXShortcuts.appleSide();
        Map* info = new Map();
        info.set(String.withCString((u8*)"ident"), String.withCString(ident));
        info.set(String.withCString((u8*)"oldKey"), Number.with((i32)oldKey));
        info.set(String.withCString((u8*)"oldMods"), Number.with(oldMods));
        info.set(String.withCString((u8*)"newKey"), Number.with((i32)newKey));
        info.set(String.withCString((u8*)"newMods"), Number.with(newMods));
        u8* ot = UXMenuKey.shortcutText(oldKey, oldMods, apple);
        u8* nt = UXMenuKey.shortcutText(newKey, newMods, apple);
        info.set(String.withCString((u8*)"oldText"), String.withCString(ot != (u8*)0 ? ot : (u8*)""));
        info.set(String.withCString((u8*)"newText"), String.withCString(nt != (u8*)0 ? nt : (u8*)""));
        NotificationCenter.shared().post(String.withCString(UXShortcutsDidChangeNotification), (Object*)0, info);
        }
    }
