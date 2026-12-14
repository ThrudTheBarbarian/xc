// UXShortcutsJSON.xc — shortcut sets as JSON: an application's presets read from a file, and the user's
// own set exported and imported (to move it to another machine, or to share it).  Its own file, so an
// application that never reads or writes one does not carry a JSON reader for its menus.
//
//     { "version": 1, "name": "Windows standard", "platform": "windows",
//       "shortcuts": { "edit.findNext": "F3", "view.hideSidebar": "Ctrl+Shift+S", "mail.erase": null } }
//
// A shortcut is written as UXShortcuts.chordText writes it and parseChord reads it: modifiers then the key,
// joined by '+' (Cmd, Ctrl, Alt or Opt, Shift; a letter, a mark, F1-F12, Backspace, Del, Enter, Esc, Tab,
// Space, Up, Down, Left, Right, Home, End, PgUp, PgDn); null is "no shortcut".  "platform" is the family
// it was made for (apple, windows, linux, web); on the web, Cmd is the browser's command key.
#import "UXShortcuts.xc"
#import "JSON.xc"

// What parseJSON or importJSON made of a JSON shortcut set.
class UXShortcutImport : Object
    {
    bool ok;                  // false: not a shortcut set at all (error says why)
    String* error;
    Array<String>* warnings;  // each thing passed over or worth a look, as a sentence
    String* name;             // the set's "name", or 0
    String* family;           // its "platform", or 0
    UXShortcutTable* table;   // the shortcuts read (the ones that could be)
    void init(void)
        {
        warnings = new Array();
        table = new UXShortcutTable();
        }
    void warn(String* w)
        {
        warnings.add(w);
        }
    }

class UXShortcutsJSON
    {
    // A JSON shortcut set read: { "version": 1, "name": ..., "platform": ..., "shortcuts": { ident:
    // "Ctrl+Shift+S" or null } }.  `ok` false when it is not one at all; a shortcut that cannot be read
    // is passed over with a warning.  Nothing is changed (registerPreset or importJSON use the result).
    static UXShortcutImport* parseJSON(Data* d)
        {
        UXShortcutImport* r = new UXShortcutImport();
        Object* v = (Object*)0;
        try
            {
            v = JSON.parseData(d);
            }
        catch (JSONError e)
            {
            r.error = String.withFormat("not JSON: %s", e.message().cString());
            return r;
            }
        Map* top = (Map* ?)v;
        if (top == (Map*)0)
            {
            r.error = String.withCString((u8*)"not a shortcut set: the JSON is not an object");
            return r;
            }
        Number* ver = (Number* ?)top.get(String.withCString((u8*)"version"));
        if (ver != (Number*)0 && ver.asI64() > (i64)1)
            {
            r.warn(String.withFormat("made for a later version (%d); read as version 1", ver.asI32()));
            }
        r.name = (String* ?)top.get(String.withCString((u8*)"name"));
        r.family = (String* ?)top.get(String.withCString((u8*)"platform"));
        Map* sc = (Map* ?)top.get(String.withCString((u8*)"shortcuts"));
        if (sc == (Map*)0)
            {
            r.error = String.withCString((u8*)"not a shortcut set: no \"shortcuts\" object");
            return r;
            }
        Array* keys = sc.allKeys();
        for (u32 i = (u32)0; i < keys.count(); i = i + (u32)1)
            {
            String* id = (String* ?)keys.get(i);
            Object* val = sc.get(id);
            String* text = (String* ?)val;
            if (text == (String*)0)
                {
                if (val == (Object*)0 || (Null* ?)val != (Null*)0)
                    {
                    r.table.set(id.cString(), (u8)0, (i32)0); // null: no shortcut
                    }
                else
                    {
                    r.warn(String.withFormat("%s: not a shortcut (write it as text, or null)", id.cString()));
                    }
                continue;
                }
            u8 k = (u8)0;
            i32 m = (i32)0;
            if (!UXShortcuts.parseChord(text.cString(), &k, &m))
                {
                r.warn(String.withFormat("%s: \"%s\" is not a shortcut", id.cString(), text.cString()));
                continue;
                }
            r.table.set(id.cString(), k, m);
            }
        r.ok = true;
        return r;
        }
    // Register a JSON preset (parseJSON) under its own "name" and "platform"; the result says what was
    // read, and `ok` false (nothing registered) when it is not a set or names no name or platform.
    static UXShortcutImport* registerPresetJSON(Data* d)
        {
        UXShortcutImport* r = UXShortcutsJSON.parseJSON(d);
        if (!r.ok)
            {
            return r;
            }
        if (r.name == (String*)0 || r.family == (String*)0)
            {
            r.ok = false;
            r.error = String.withCString((u8*)"a preset needs a \"name\" and a \"platform\"");
            return r;
            }
        UXShortcuts.registerPreset(r.name.cString(), r.family.cString(), r.table);
        return r;
        }
    // The user's shortcuts replaced by a JSON set (an exportJSON from here or elsewhere), saved, and the
    // change posted.  Warnings for a set made for another platform family, for commands this application
    // does not have (they are kept, so the set survives a later version that has them), and for chords
    // reserved() refuses or warns about.  Nothing changes when `ok` is false.
    static UXShortcutImport* importJSON(Data* d)
        {
        UXShortcutImport* r = UXShortcutsJSON.parseJSON(d);
        if (!r.ok)
            {
            return r;
            }
        u8* fam = UXShortcuts.family();
        if (r.family != (String*)0 && !UXStr.same(r.family.cString(), fam))
            {
            r.warn(String.withFormat("made for %s, read here (%s)", r.family.cString(), fam));
            }
        for (u32 i = (u32)0; i < r.table.count(); i = i + (u32)1)
            {
            UXShortcutEntry* e = r.table.at(i);
            if (gUXScKnown != (Array<String>*)0 && !UXShortcuts.knows(e.ident.cString()))
                {
                r.warn(String.withFormat("%s: this application has no such command (kept for one that does)", e.ident.cString()));
                }
            u8* why = (u8*)0;
            i32 rv = UXShortcuts.reserved(e.key, e.mods, fam, &why);
            if (rv != (i32)UX_SC_FREE)
                {
                String* t = UXShortcuts.chordText(e.key, e.mods);
                r.warn(String.withFormat("%s: %s %s: %s", e.ident.cString(), t.cString(), rv == (i32)UX_SC_REFUSE ? (u8*)"will not work" : (u8*)"may not work", why));
                }
            }
        gUXScUser = r.table;
        UXShortcuts.save();
        UXShortcuts.changed((u8*)"", (u8)0, (i32)0, (u8)0, (i32)0);
        return r;
        }
    // The user's shortcuts as JSON (importJSON reads it back); with `everything`, every command this
    // application has, as it resolves here, so a preset can be made from it.
    static String* exportJSON(bool everything)
        {
        Map* sc = new Map();
        if (everything && gUXScKnown != (Array<String>*)0)
            {
            for (u32 i = (u32)0; i < gUXScKnown.count(); i = i + (u32)1)
                {
                String* id = (String* ?)gUXScKnown.get(i);
                UXShortcutEntry* e = UXShortcuts.layerEntry(id.cString());
                u8 k = (u8)0;
                i32 m = (i32)0;
                if (e != (UXShortcutEntry*)0)
                    {
                    k = e.key;
                    m = e.mods;
                    }
                else
                    {
                    m = UXShortcuts.resolveIdent(id.cString(), &k);
                    }
                String* t = UXShortcuts.chordText(k, m);
                sc.set(id, t != (String*)0 ? (Object*)t : (Object*)Null.null());
                }
            }
        UXShortcutTable* u = UXShortcuts.user();
        for (u32 i = (u32)0; i < u.count(); i = i + (u32)1)
            {
            UXShortcutEntry* e = u.at(i);
            String* t = UXShortcuts.chordText(e.key, e.mods);
            sc.set(e.ident, t != (String*)0 ? (Object*)t : (Object*)Null.null());
            }
        Map* top = new Map();
        top.set(String.withCString((u8*)"version"), Number.with((i32)1));
        top.set(String.withCString((u8*)"platform"), String.withCString(UXShortcuts.family()));
        if (gUXScPresetName != (String*)0)
            {
            top.set(String.withCString((u8*)"preset"), gUXScPresetName);
            }
        top.set(String.withCString((u8*)"shortcuts"), sc);
        String* out = (String*)0;
        try
            {
            out = JSON.stringifyPretty(top);
            }
        catch (JSONError e)
            {
            out = String.withCString((u8*)"{}");
            }
        return out;
        }
    }
