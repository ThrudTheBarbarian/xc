// UXShortcutEditor.xc — the user's own keyboard shortcuts, changed in a window UXKit draws the same way on
// every platform.
//
// The window lists the application's menu items (and the commands it registered with no item, such as
// the format bar's Bold) with the shortcut each has now, and a search field above narrows the list.  A
// click on an item, or Return on the selected one, records: the next chord pressed becomes its shortcut,
// Escape leaves it as it was, and Backspace (or Delete) takes its shortcut away.  A chord the platform or
// the browser keeps (UXShortcuts.reserved) is refused and said why; one something else often wants (an
// input method, AltGr) is taken with a warning; one another item already has is offered to swap the two
// or to take it from the other.  Reset gives the selected item back what the application gives it, Reset
// All does so for every item.  Every change goes through UXShortcuts (setOverrideKey, clearOverride,
// clearAllOverrides), so it is saved, posted and reaches the menus as any other change does.  Where the
// application registered presets for this platform (UXShortcuts.registerPreset), a pop-up beside the
// search chooses the active one.
//
//     UXShortcutEditor.addEditorItem(menuBar);   // "Keyboard Shortcuts…" in UXKit's place for it
//     UXShortcutEditor.run();                    // or open the window directly
//
// While a chord is being recorded no menu takes it (UXShortcuts.setRecording), so a chord a menu already
// has can be recorded too.  A key the system itself never gives an application (Command-Tab, Alt-Tab, a
// browser's Control-W) cannot be recorded, as it never arrives.

#import "UXShortcuts.xc"
#import "UXMenu.xc"
#import "UXView.xc"
#import "UXWindow.xc"
#import "UXControl.xc"
#import "UXPopUpButton.xc"
#import "UXApplication.xc"
#import "UXGraphics.xc"
#import "UXGeometry.xc"
#import "UXString.xc"
#import "NotificationCenter.xc"
#import "Array.xc"

// what recording a chord came to (UXShortcutEditorModel.record)
#define UX_SCE_SET 0       // the item has it
#define UX_SCE_WARNED 1    // the item has it, with a warning (why)
#define UX_SCE_REFUSED 2   // not taken: the platform or the browser keeps it (why)
#define UX_SCE_CONFLICT 3  // not taken yet: another item has it (conflictRow); swap, take or cancel
#define UX_SCE_NEEDSMOD 4  // not taken: a character alone is typing, not a shortcut
#define UX_SCE_CANCELLED 5 // nothing changed

#define UXSCE_ROWH 22 // a row's height in the list
#define UXSCE_PAD 8
#define UXSCE_MSGH 26 // the message line under the list
#define UXSCE_KEYW 150 // the shortcut column, at the list's right

// One command in the list.
class UXShortcutRow : Object
    {
    String* ident;   // what UXShortcuts keeps its shortcut under
    String* title;   // its place in the menus, "Edit › Copy" (or the ident, for a command with no item)
    UXMenuItem* item; // its menu item, or 0 for a registered command
    }

// The list and what can be done to it, with no window: the editor's view draws it, a test drives it.
class UXShortcutEditorModel : Object
    {
    Array<UXShortcutRow>* rows;  // every command
    Array<UXShortcutRow>* shown; // those the search leaves
    UXShortcutRow* pendRow;      // a chord another item has, waiting for swap, take or cancel
    UXShortcutRow* pendOther;    // ...the item that has it
    u8 pendKey;
    i32 pendMods;
    i32 pendVerdict;             // what reserved() said of the pending chord
    u8* pendWhy;
    u8* why;                     // the reason with the last result (record), or 0
    UXShortcutRow* conflictRow;  // the other item, with UX_SCE_CONFLICT

    void init(void)
        {
        rows = new Array();
        shown = new Array();
        }

    // ---- building the list ----------------------------------------------------------------------------
    // Every item of the bar's menus that runs a command (not a separator, not a submenu's own item), in
    // menu order, then the registered commands no item carries.
    void build(UXMenuBar* mb)
        {
        rows = new Array();
        if (mb != (UXMenuBar*)0)
            {
            for (u32 i = (u32)0; i < mb.menus.count(); i = i + (u32)1)
                {
                UXMenu* m = (UXMenu* ?)mb.menus.get(i);
                m.assignPaths(m.title); // the path idents, for items that name none
                self.addMenu(m, m.title);
                }
            }
        if (gUXScCommands != (UXShortcutTable*)0)
            {
            for (u32 i = (u32)0; i < gUXScCommands.count(); i = i + (u32)1)
                {
                UXShortcutEntry* e = gUXScCommands.at(i);
                if (self.rowFor(e.ident.cString()) == (UXShortcutRow*)0)
                    {
                    UXShortcutRow* r = new UXShortcutRow();
                    r.ident = e.ident;
                    r.title = e.ident;
                    rows.add(r);
                    }
                }
            }
        self.filter((u8*)"");
        }
    void addMenu(UXMenu* m, u8* prefix)
        {
        for (u32 i = (u32)0; i < m.items.count(); i = i + (u32)1)
            {
            UXMenuItem* it = (UXMenuItem* ?)m.items.get(i);
            if (it.isSeparator)
                {
                continue;
                }
            String* path = String.withFormat("%s › %s", prefix, it.title);
            if (it.sub != (UXMenu*)0)
                {
                self.addMenu(it.sub, path.cString());
                continue;
                }
            u8* id = it.identifier();
            if (id[0] == (u8)0 || self.rowFor(id) != (UXShortcutRow*)0)
                {
                continue;
                }
            UXShortcutRow* r = new UXShortcutRow();
            r.ident = String.withCString(id);
            r.title = path;
            r.item = it;
            rows.add(r);
            }
        }
    UXShortcutRow* rowFor(u8* ident)
        {
        for (u32 i = (u32)0; i < rows.count(); i = i + (u32)1)
            {
            UXShortcutRow* r = (UXShortcutRow* ?)rows.get(i);
            if (UXStr.same(r.ident.cString(), ident))
                {
                return r;
                }
            }
        return (UXShortcutRow*)0;
        }
    u32 count(void)
        {
        return shown.count();
        }
    UXShortcutRow* at(i32 i)
        {
        if (i < (i32)0 || i >= (i32)shown.count())
            {
            return (UXShortcutRow*)0;
            }
        return (UXShortcutRow* ?)shown.get((u32)i);
        }
    // The index of the row for `ident` among those shown, or -1.
    i32 indexOf(u8* ident)
        {
        for (u32 i = (u32)0; i < shown.count(); i = i + (u32)1)
            {
            if (UXStr.same(((UXShortcutRow* ?)shown.get(i)).ident.cString(), ident))
                {
                return (i32)i;
                }
            }
        return (i32)-1;
        }

    // ---- searching ----------------------------------------------------------------------------------------
    // The rows whose title or shortcut holds `q` (letters in either case); "" shows them all.
    void filter(u8* q)
        {
        shown = new Array();
        for (u32 i = (u32)0; i < rows.count(); i = i + (u32)1)
            {
            UXShortcutRow* r = (UXShortcutRow* ?)rows.get(i);
            if (q == (u8*)0 || q[0] == (u8)0 || UXShortcutEditorModel.holds(r.title.cString(), q) ||
                UXShortcutEditorModel.holds(self.textOf(r), q) || UXShortcutEditorModel.holds(self.chordTextOf(r), q))
                {
                shown.add(r);
                }
            }
        }
    static u8 lower(u8 c)
        {
        return c >= (u8)'A' && c <= (u8)'Z' ? c + (u8)32 : c;
        }
    static bool holds(u8* s, u8* q)
        {
        if (s == (u8*)0)
            {
            return false;
            }
        for (i32 i = (i32)0; s[i] != (u8)0; i = i + (i32)1)
            {
            i32 j = (i32)0;
            while (q[j] != (u8)0 && s[i + j] != (u8)0 && UXShortcutEditorModel.lower(s[i + j]) == UXShortcutEditorModel.lower(q[j]))
                {
                j = j + (i32)1;
                }
            if (q[j] == (u8)0)
                {
                return true;
                }
            }
        return false;
        }

    // ---- a row's shortcut ---------------------------------------------------------------------------
    // Its key in *k (0: none) and its modifier keys as an event carries them on this platform.
    i32 chordOf(UXShortcutRow* r, u8* k)
        {
        bool apple = UXShortcuts.appleSide();
        if (r.item != (UXMenuItem*)0)
            {
            *k = r.item.shortcutKeyFor(apple);
            return *k != (u8)0 ? r.item.shortcutModsFor(apple) : (i32)0;
            }
        return UXShortcuts.resolveIdent(r.ident.cString(), k);
        }
    // As people read it here ("⌘B", "Ctrl+B"), or "" for none.
    u8* textOf(UXShortcutRow* r)
        {
        u8 k = (u8)0;
        i32 m = self.chordOf(r, &k);
        if (k == (u8)0)
            {
            return (u8*)"";
            }
        u8* t = UXMenuKey.shortcutText(k, m, UXShortcuts.appleSide());
        return t != (u8*)0 ? t : (u8*)"";
        }
    // As files write it ("Cmd+Shift+R", UXShortcuts.chordText): searched too, so "Shift+R" finds it.
    u8* chordTextOf(UXShortcutRow* r)
        {
        u8 k = (u8)0;
        i32 m = self.chordOf(r, &k);
        String* t = UXShortcuts.chordText(k, m);
        return t != (String*)0 ? t.cString() : (u8*)"";
        }
    // The other row whose shortcut is (k, mods) here, or 0.
    UXShortcutRow* holderOf(u8 k, i32 mods, UXShortcutRow* except)
        {
        for (u32 i = (u32)0; i < rows.count(); i = i + (u32)1)
            {
            UXShortcutRow* r = (UXShortcutRow* ?)rows.get(i);
            if (r == except)
                {
                continue;
                }
            u8 rk = (u8)0;
            i32 rm = self.chordOf(r, &rk);
            if (rk == k && rm == mods)
                {
                return r;
                }
            }
        return (UXShortcutRow*)0;
        }

    // ---- recording ----------------------------------------------------------------------------------
    // The modifier keys of an event as a shortcut holds them: Shift as UX_MOD_SHIFT (either side), and
    // Control, Option/Alt and Command as they are.
    static i32 held(u16 modifiers)
        {
        return (((i32)modifiers & (i32)UX_MOD_SHIFT) != (i32)0 ? (i32)UX_MOD_SHIFT : (i32)0) |
               ((i32)modifiers & ((i32)UX_MOD_CTRL | (i32)UX_MOD_ALT | (i32)UX_MOD_CMD));
        }
    // The chord (key k, a UXMenuKey byte as UXMenuKey.fromEvent gives it; `mods` as held() gives them)
    // for row r.  The result is UX_SCE_*, with the reason in `why`; with UX_SCE_CONFLICT, conflictRow has
    // it and nothing changes until resolveConflict or cancelConflict.
    i32 record(UXShortcutRow* r, u8 k, i32 mods)
        {
        why = (u8*)0;
        conflictRow = (UXShortcutRow*)0;
        if (r == (UXShortcutRow*)0 || k == (u8)0)
            {
            return (i32)UX_SCE_CANCELLED;
            }
        bool fkey = k >= (u8)UX_MK_F1 && k < (u8)((i32)UX_MK_F1 + (i32)12);
        if ((mods & ((i32)UX_MOD_CTRL | (i32)UX_MOD_ALT | (i32)UX_MOD_CMD)) == (i32)0 && !fkey)
            {
            why = UXShortcuts.appleSide() ? (u8*)"a shortcut needs Command, Control or Option with the key"
                                          : (u8*)"a shortcut needs Ctrl or Alt with the key";
            return (i32)UX_SCE_NEEDSMOD;
            }
        u8* w = (u8*)0;
        i32 v = UXShortcuts.reserved(k, mods, UXShortcuts.family(), &w);
        if (v == (i32)UX_SC_REFUSE)
            {
            why = w;
            return (i32)UX_SCE_REFUSED;
            }
        UXShortcutRow* other = self.holderOf(k, mods, r);
        if (other != (UXShortcutRow*)0)
            {
            pendRow = r;
            pendOther = other;
            pendKey = k;
            pendMods = mods;
            pendVerdict = v;
            pendWhy = w;
            conflictRow = other;
            why = (u8*)"another item has this shortcut";
            return (i32)UX_SCE_CONFLICT;
            }
        UXShortcuts.setOverrideKey(r.ident.cString(), k, mods);
        why = w;
        return v == (i32)UX_SC_WARN ? (i32)UX_SCE_WARNED : (i32)UX_SCE_SET;
        }
    bool hasConflict(void)
        {
        return pendRow != (UXShortcutRow*)0;
        }
    // The pending chord taken: with `swap` the other item gets this one's old shortcut, else it is left
    // with none.  UX_SCE_SET or UX_SCE_WARNED (why).
    i32 resolveConflict(bool swap)
        {
        if (pendRow == (UXShortcutRow*)0)
            {
            return (i32)UX_SCE_CANCELLED;
            }
        u8 ok = (u8)0;
        i32 om = self.chordOf(pendRow, &ok);
        if (swap)
            {
            UXShortcuts.setOverrideKey(pendOther.ident.cString(), ok, om);
            }
        else
            {
            UXShortcuts.setOverrideKey(pendOther.ident.cString(), (u8)0, (i32)0);
            }
        UXShortcuts.setOverrideKey(pendRow.ident.cString(), pendKey, pendMods);
        i32 v = pendVerdict;
        why = pendWhy;
        self.cancelConflict();
        return v == (i32)UX_SC_WARN ? (i32)UX_SCE_WARNED : (i32)UX_SCE_SET;
        }
    void cancelConflict(void)
        {
        pendRow = (UXShortcutRow*)0;
        pendOther = (UXShortcutRow*)0;
        conflictRow = (UXShortcutRow*)0;
        }
    // No shortcut at all for the row (the user's choice: kept until reset).
    void clear(UXShortcutRow* r)
        {
        if (r != (UXShortcutRow*)0)
            {
            UXShortcuts.setOverrideKey(r.ident.cString(), (u8)0, (i32)0);
            }
        }
    // Back to what the application gives it (its preset, or its code).
    void reset(UXShortcutRow* r)
        {
        if (r != (UXShortcutRow*)0)
            {
            UXShortcuts.clearOverride(r.ident.cString());
            }
        }
    void resetAll(void)
        {
        UXShortcuts.clearAllOverrides();
        }
    // Whether the user changed the row's shortcut (Reset would undo it).
    bool changed(UXShortcutRow* r)
        {
        u8 k = (u8)0;
        i32 m = (i32)0;
        return r != (UXShortcutRow*)0 && UXShortcuts.overrideOf(r.ident.cString(), &k, &m);
        }
    }

// The list: drawn rows, a selection, recording, and the line that says what happened.
class UXShortcutEditorView : UXView
    {
    UXShortcutEditorModel* model;
    weak : UXShortcutEditor* editor; // the editor holds the view
    i32 sel;        // the selected row among those shown, or -1
    i32 top;        // the first row drawn
    bool recording; // the selected row takes the next chord
    u8* msg;        // what the last change came to, or 0
    i32 msgLevel;   // 0 said, 1 warned, 2 refused

    void init(void)
        {
        super.init();
        sel = (i32)-1;
        top = (i32)0;
        }
    bool acceptsFirstResponder(void)
        {
        return true;
        }
    i32 visibleRows(void)
        {
        i32 n = ((i32)self.bounds().h - (i32)UXSCE_MSGH) / (i32)UXSCE_ROWH;
        return n > (i32)1 ? n : (i32)1;
        }
    void select(i32 i)
        {
        if (model.count() == (u32)0)
            {
            sel = (i32)-1;
            self.setNeedsDisplay();
            return;
            }
        if (i < (i32)0)
            {
            i = (i32)0;
            }
        if (i >= (i32)model.count())
            {
            i = (i32)model.count() - (i32)1;
            }
        sel = i;
        if (sel < top)
            {
            top = sel;
            }
        if (sel >= top + self.visibleRows())
            {
            top = sel - self.visibleRows() + (i32)1;
            }
        self.setNeedsDisplay();
        }
    UXShortcutRow* selected(void)
        {
        return model.at(sel);
        }
    void say(u8* s, i32 level)
        {
        msg = s != (u8*)0 ? UXStr.dup(s) : (u8*)0;
        msgLevel = level;
        self.setNeedsDisplay();
        }
    // The search changed what is shown: keep the selected command selected if it is still there.
    void reshown(String* was)
        {
        i32 i = was != (String*)0 ? model.indexOf(was.cString()) : (i32)-1;
        top = (i32)0;
        self.select(i >= (i32)0 ? i : (i32)0);
        }
    void takeKeyboard(void)
        {
        if (owner == (UXViewTree*)0 || owner.winHandle == (i32)0 || gApp == (UXApplication*)0)
            {
            return;
            }
        UXWindow* w = gApp.windowWithHandle(owner.winHandle);
        if (w == (UXWindow*)0)
            {
            return;
            }
        // the keys the editor records come to it whichever window the platform last made key
        gApp.setKeyWindow(w);
        if (w.firstResponder != (UXResponder*)self)
            {
            w.makeFirstResponder((UXResponder*)self);
            }
        }

    // ---- recording ------------------------------------------------------------------------------
    void startRecording(void)
        {
        if (self.selected() == (UXShortcutRow*)0)
            {
            return;
            }
        recording = true;
        UXShortcuts.setRecording(true);
        self.say(UXShortcuts.appleSide() ? (u8*)"Press the new shortcut. Esc leaves it as it was; Delete takes it away."
                                         : (u8*)"Press the new shortcut. Esc leaves it as it was; Backspace takes it away.", (i32)0);
        }
    void stopRecording(void)
        {
        if (recording)
            {
            recording = false;
            UXShortcuts.setRecording(false);
            }
        self.setNeedsDisplay();
        }
    // A chord pressed while recording, as the editor's key handling reads it.  Answers true if the key
    // was the recording's (every key is, while recording).
    bool recordKey(u16 key, u16 modifiers)
        {
        if (!recording)
            {
            return false;
            }
        i32 held = UXShortcutEditorModel.held(modifiers);
        UXShortcutRow* r = self.selected();
        if ((key == (u16)UX_KEY_ESCAPE) && held == (i32)0)
            {
            self.stopRecording();
            self.say((u8*)"", (i32)0);
            return true;
            }
        if ((key == (u16)UX_KEY_BACKSPACE || key == (u16)UX_KEY_DELETE) && held == (i32)0)
            {
            model.clear(r);
            self.stopRecording();
            self.say(String.withFormat("%s has no shortcut now.", r.title.cString()).cString(), (i32)0);
            return true;
            }
        u8 k = UXMenuKey.fromEvent(key);
        if (k == (u8)0)
            {
            return true; // a modifier key alone: still waiting for the chord
            }
        i32 res = model.record(r, k, held);
        if (res == (i32)UX_SCE_NEEDSMOD || res == (i32)UX_SCE_REFUSED)
            {
            self.say(String.withFormat("Not taken: %s.", model.why).cString(), (i32)2); // still recording
            return true;
            }
        self.stopRecording();
        if (res == (i32)UX_SCE_CONFLICT)
            {
            self.say(String.withFormat("%s already has %s. Swap them, or take it from %s?", model.conflictRow.title.cString(),
                                       UXMenuKey.shortcutText(k, held, UXShortcuts.appleSide()), model.conflictRow.title.cString()).cString(), (i32)1);
            if (editor != (UXShortcutEditor*)0)
                {
                editor.showConflict(true);
                }
            return true;
            }
        self.sayResult(res);
        return true;
        }
    void sayResult(i32 res)
        {
        UXShortcutRow* r = self.selected();
        u8* t = r != (UXShortcutRow*)0 ? model.textOf(r) : (u8*)"";
        if (res == (i32)UX_SCE_WARNED)
            {
            self.say(String.withFormat("%s is %s now. Note: %s.", r.title.cString(), t, model.why).cString(), (i32)1);
            }
        else if (r != (UXShortcutRow*)0)
            {
            self.say(String.withFormat("%s is %s now.", r.title.cString(), t).cString(), (i32)0);
            }
        }

    // ---- keys and the pointer -----------------------------------------------------------------------
    void keyDown(UXEvent* e)
        {
        if (self.recordKey(e.key, e.modifiers))
            {
            return;
            }
        if (e.key == (u16)UX_KEY_UP)
            {
            self.select(sel - (i32)1);
            return;
            }
        if (e.key == (u16)UX_KEY_DOWN)
            {
            self.select(sel + (i32)1);
            return;
            }
        if ((e.key & (u16)UX_KEY_ASCII) == (u16)UX_KEY_RETURN && UXShortcutEditorModel.held(e.modifiers) == (i32)0)
            {
            self.startRecording();
            return;
            }
        if (e.key == (u16)UX_KEY_ESCAPE && editor != (UXShortcutEditor*)0)
            {
            editor.close();
            return;
            }
        super.keyDown(e);
        }
    void mouseDown(UXEvent* e)
        {
        UXRect a = self.absoluteFrame();
        i32 y = (i32)e.y - (i32)a.y;
        i32 i = top + y / (i32)UXSCE_ROWH;
        if (y < (i32)0 || y >= self.visibleRows() * (i32)UXSCE_ROWH || i >= (i32)model.count())
            {
            return;
            }
        self.stopRecording();
        if (editor != (UXShortcutEditor*)0)
            {
            editor.showConflict(false);
            }
        model.cancelConflict();
        self.select(i);
        self.takeKeyboard();
        self.startRecording();
        }

    // ---- drawing ------------------------------------------------------------------------------------
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        UXRect b = self.bounds();
        i32 listH = self.visibleRows() * (i32)UXSCE_ROWH;
        g.fillRect(UXGeom.make((i16)0, (i16)0, b.w, (i16)listH), (i32)0);
        i32 keyX = (i32)b.w - (i32)UXSCE_KEYW;
        for (i32 n = (i32)0; n < self.visibleRows(); n = n + (i32)1)
            {
            i32 i = top + n;
            UXShortcutRow* r = model.at(i);
            if (r == (UXShortcutRow*)0)
                {
                break;
                }
            i32 y = n * (i32)UXSCE_ROWH;
            if (i == sel)
                {
                g.fillRect(UXGeom.make((i16)0, (i16)y, b.w, (i16)UXSCE_ROWH), (i32)250);
                }
            g.drawText(r.title.cString(), (i16)UXSCE_PAD, (i16)(y + (i32)4), (i32)1, (i32)0);
            if (i == sel && recording)
                {
                g.drawText((u8*)"Press keys…", (i16)keyX, (i16)(y + (i32)4), (i32)1, (i32)0);
                }
            else
                {
                u8* t = model.textOf(r);
                g.drawText(t, (i16)keyX, (i16)(y + (i32)4), (i32)1, (i32)0);
                if (model.changed(r))
                    {
                    g.fillCircle((i16)(keyX - (i32)8), (i16)(y + (i32)UXSCE_ROWH / (i32)2), (i16)3, (i32)9); // changed by the user
                    }
                }
            }
        g.fillRect(UXGeom.make((i16)0, (i16)listH, b.w, (i16)1), (i32)9);
        g.fillRect(UXGeom.make((i16)0, (i16)(listH + (i32)1), b.w, (i16)((i32)b.h - listH - (i32)1)), (i32)8);
        if (msg != (u8*)0 && msg[0] != (u8)0)
            {
            i32 my = listH + (i32)6;
            if (msgLevel == (i32)2)
                {
                g.drawTextRGBA(msg, (i16)UXSCE_PAD, (i16)my, (i32)192, (i32)32, (i32)32, (i32)255, (i32)0);
                }
            else if (msgLevel == (i32)1)
                {
                g.drawTextRGBA(msg, (i16)UXSCE_PAD, (i16)my, (i32)160, (i32)96, (i32)0, (i32)255, (i32)0);
                }
            else
                {
                g.drawText(msg, (i16)UXSCE_PAD, (i16)my, (i32)1, (i32)0);
                }
            }
        }
    // Each row a screen reader can land on: "Edit › Copy, ⌘C".
    void accessibilityItems(Array* out)
        {
        UXRect a = self.absoluteFrame();
        for (i32 n = (i32)0; n < self.visibleRows(); n = n + (i32)1)
            {
            UXShortcutRow* r = model.at(top + n);
            if (r == (UXShortcutRow*)0)
                {
                break;
                }
            u8* t = model.textOf(r);
            String* words = t[0] != (u8)0 ? String.withFormat("%s, %s", r.title.cString(), t)
                                          : String.withFormat("%s, no shortcut", r.title.cString());
            out.add(UXAccItem.withWords((i32)UX_ROLE_BUTTON, UXStr.dup(words.cString()), (i32)a.x, (i32)a.y + n * (i32)UXSCE_ROWH,
                                        (i32)a.w, (i32)UXSCE_ROWH));
            }
        }
    }

UXShortcutEditor* gUXShortcutEditor; // the one open editor (it holds itself here until it closes)

// The editor's window: the search field, the list, and its buttons.
class UXShortcutEditor : Object
    {
    UXMenuBar* bar;
    UXShortcutEditorModel* model;
    UXWindow* win;
    UXTextField* search;
    UXPopUpButton* presetPopUp; // the presets registered for this platform, or 0 when there are none
    Array<String>* presets;     // ...their names, in the pop-up's order after "No Preset"
    UXShortcutEditorView* view;
    UXButton* resetButton;
    UXButton* resetAllButton;
    UXButton* swapButton;
    UXButton* takeButton;
    UXButton* cancelButton;
    UXButton* doneButton;

    // ---- opening ------------------------------------------------------------------------------------
    // The editor for the application's menu bar (UXApplication.setMenuBar), in a window of its own; if
    // one is open already it is brought to the front.
    static UXShortcutEditor* run(void)
        {
        return UXShortcutEditor.runWith(gApp != (UXApplication*)0 ? gApp.menuBar : (UXMenuBar*)0, (UXWindow*)0);
        }
    // The same, as a sheet on `parent` (attached on Apple's platforms, owned elsewhere).
    static UXShortcutEditor* runFor(UXWindow* parent)
        {
        return UXShortcutEditor.runWith(gApp != (UXApplication*)0 ? gApp.menuBar : (UXMenuBar*)0, parent);
        }
    // The editor for menu bar `mb` (0: only the registered commands).
    static UXShortcutEditor* runWith(UXMenuBar* mb, UXWindow* parent)
        {
        if (gUXShortcutEditor != (UXShortcutEditor*)0)
            {
            if (gUXShortcutEditor.win != (UXWindow*)0)
                {
                gUXShortcutEditor.win.show();
                }
            return gUXShortcutEditor;
            }
        UXShortcutEditor* e = new UXShortcutEditor();
        gUXShortcutEditor = e;
        e.open(mb, parent);
        return e;
        }
    // The editor that is open, or 0.
    static UXShortcutEditor* current(void)
        {
        return gUXShortcutEditor;
        }

    void open(UXMenuBar* mb, UXWindow* parent)
        {
        bar = mb;
        model = new UXShortcutEditorModel();
        model.build(mb);
        i32 w = (i32)560;
        i32 h = (i32)440;
        UXView* canvas = new UXView();
        win = new UXWindow();
        if (parent != (UXWindow*)0)
            {
            win.openSheet((u8*)"Keyboard Shortcuts", UXGeom.make((i16)140, (i16)100, (i16)w, (i16)h), canvas, parent, (i32)UX_SHEET_FULL);
            }
        else
            {
            win.open((u8*)"Keyboard Shortcuts", UXGeom.make((i16)140, (i16)100, (i16)w, (i16)h), canvas);
            }
        if (gApp != (UXApplication*)0)
            {
            gApp.addWindow(win);
            }
        presets = UXShortcuts.presetNames((u8*)0);
        i32 searchW = w - (i32)2 * (i32)UXSCE_PAD;
        if (presets.count() > (u32)0)
            {
            searchW = searchW - (i32)190;
            }
        search = new UXTextField();
        search.setPlaceholder((u8*)"Search");
        search.onChange = &self.searched;
        search.setAccessibilityLabel((u8*)"Search the shortcuts");
        canvas.addSubview(search, UXGeom.make((i16)UXSCE_PAD, (i16)UXSCE_PAD, (i16)searchW, (i16)24));
        if (presets.count() > (u32)0)
            {
            presetPopUp = new UXPopUpButton();
            presetPopUp.addItem((u8*)"No Preset", (i32)-1);
            i32 active = (i32)0;
            u8* an = UXShortcuts.activePresetName();
            for (u32 i = (u32)0; i < presets.count(); i = i + (u32)1)
                {
                u8* nm = ((String* ?)presets.get(i)).cString();
                presetPopUp.addItem(nm, (i32)i);
                if (an != (u8*)0 && UXStr.same(an, nm))
                    {
                    active = (i32)i + (i32)1;
                    }
                }
            presetPopUp.selectItem(active);
            presetPopUp.setAction(&self.presetPicked);
            presetPopUp.setAccessibilityLabel((u8*)"Preset");
            canvas.addSubview(presetPopUp, UXGeom.make((i16)(w - (i32)UXSCE_PAD - (i32)180), (i16)UXSCE_PAD, (i16)180, (i16)24));
            }
        view = new UXShortcutEditorView();
        view.model = model;
        view.editor = self;
        view.setAccessibilityLabel((u8*)"Keyboard shortcuts");
        i32 listTop = (i32)40;
        i32 listH = h - listTop - (i32)44;
        canvas.addSubview(view, UXGeom.make((i16)0, (i16)listTop, (i16)w, (i16)listH));
        i32 by = h - (i32)36;
        resetButton = self.button(canvas, (u8*)"Reset", UXSCE_PAD, by, (i32)80, &self.onReset);
        resetAllButton = self.button(canvas, (u8*)"Reset All", (i32)UXSCE_PAD + (i32)88, by, (i32)90, &self.onResetAll);
        swapButton = self.button(canvas, (u8*)"Swap", (i32)200, by, (i32)70, &self.onSwap);
        takeButton = self.button(canvas, (u8*)"Take It", (i32)276, by, (i32)76, &self.onTake);
        cancelButton = self.button(canvas, (u8*)"Cancel", (i32)358, by, (i32)76, &self.onCancel);
        doneButton = self.button(canvas, (u8*)"Done", w - (i32)UXSCE_PAD - (i32)90, by, (i32)90, &self.onDone);
        self.showConflict(false);
        NotificationCenter.shared().addObserver((Object*)self, &self.shortcutsChanged,
                                                String.withCString(UXShortcutsDidChangeNotification), (Object*)0);
        view.select((i32)0);
        win.show();
        view.takeKeyboard();
        }
    UXButton* button(UXView* canvas, u8* title, i32 x, i32 y, i32 w, callback a void(UXControl* c))
        {
        UXButton* b = new UXButton();
        b.setTitle(title);
        b.setAction(a);
        canvas.addSubview(b, UXGeom.make((i16)x, (i16)y, (i16)w, (i16)26));
        return b;
        }
    void showConflict(bool on)
        {
        swapButton.setHidden(!on);
        takeButton.setHidden(!on);
        cancelButton.setHidden(!on);
        }

    // ---- what the controls do -----------------------------------------------------------------------
    void searched(UXTextField* f)
        {
        UXShortcutRow* r = view.selected();
        String* was = r != (UXShortcutRow*)0 ? r.ident : (String*)0;
        view.stopRecording();
        model.filter(f.text());
        view.reshown(was);
        }
    void presetPicked(UXControl* c)
        {
        self.choosePreset(presetPopUp.selectedIndex());
        }
    // The pop-up's item `i` made the active preset: 0 "No Preset", then the registered ones in order.
    void choosePreset(i32 i)
        {
        view.stopRecording();
        if (presetPopUp != (UXPopUpButton*)0)
            {
            presetPopUp.selectItem(i);
            }
        if (i <= (i32)0 || presets == (Array<String>*)0 || i > (i32)presets.count())
            {
            UXShortcuts.setActivePresetNamed((u8*)0);
            view.say((u8*)"No preset: the application's own shortcuts.", (i32)0);
            return;
            }
        u8* nm = ((String* ?)presets.get((u32)(i - (i32)1))).cString();
        UXShortcuts.setActivePresetNamed(nm);
        view.say(String.withFormat("The %s preset. Your own changes still come first.", nm).cString(), (i32)0);
        }
    void onReset(UXControl* c)
        {
        view.stopRecording();
        UXShortcutRow* r = view.selected();
        model.reset(r);
        if (r != (UXShortcutRow*)0)
            {
            view.say(String.withFormat("%s is back to %s.", r.title.cString(),
                                       model.textOf(r)[0] != (u8)0 ? model.textOf(r) : (u8*)"no shortcut").cString(), (i32)0);
            }
        }
    void onResetAll(UXControl* c)
        {
        view.stopRecording();
        model.resetAll();
        view.say((u8*)"Every shortcut is back to the application's.", (i32)0);
        }
    void onSwap(UXControl* c)
        {
        view.sayResult(model.resolveConflict(true));
        self.showConflict(false);
        }
    void onTake(UXControl* c)
        {
        view.sayResult(model.resolveConflict(false));
        self.showConflict(false);
        }
    void onCancel(UXControl* c)
        {
        model.cancelConflict();
        self.showConflict(false);
        view.say((u8*)"", (i32)0);
        }
    void onDone(UXControl* c)
        {
        self.close();
        }
    void shortcutsChanged(Notification* note)
        {
        view.setNeedsDisplay();
        }
    void close(void)
        {
        view.stopRecording();
        NotificationCenter.shared().removeObserver((Object*)self);
        if (win != (UXWindow*)0)
            {
            if (gApp != (UXApplication*)0)
                {
                gApp.closeWindow(win);
                }
            else
                {
                win.close();
                }
            win = (UXWindow*)0;
            }
        if (gUXShortcutEditor == self)
            {
            gUXShortcutEditor = (UXShortcutEditor*)0; // last: this may be the only reference
            }
        }

    // ---- for a test ----------------------------------------------------------------------------------
    UXShortcutEditorView* listView(void)
        {
        return view;
        }
    UXShortcutEditorModel* listModel(void)
        {
        return model;
        }
    UXWindow* window(void)
        {
        return win;
        }
    UXTextField* searchField(void)
        {
        return search;
        }
    UXPopUpButton* presetMenu(void)
        {
        return presetPopUp;
        }

    // ---- the menu item ---------------------------------------------------------------------------------
    // "Keyboard Shortcuts…" (ident "app.keyboardShortcuts") added in UXKit's place for it, before the bar is
    // installed (UXApplication.setMenuBar): on Apple's platforms in the application menu, after Settings
    // (or Preferences) or else before Quit; elsewhere at the end of the Edit menu.  The item is returned,
    // so an application that wants it elsewhere can move it.
    static UXMenuItem* addEditorItem(UXMenuBar* mb)
        {
        UXMenuItem* it = new UXMenuItem();
        it.ownTitle = UXStr.keep((u8*)"Keyboard Shortcuts…");
        it.title = it.ownTitle;
        it.setAction(&UXShortcutEditor.onMenuItem);
        it.setIdent((u8*)"app.keyboardShortcuts");
        if (mb == (UXMenuBar*)0 || mb.menus.count() == (u32)0)
            {
            return it;
            }
        if (UXShortcuts.appleSide())
            {
            for (u32 i = (u32)0; i < mb.menus.count(); i = i + (u32)1)
                {
                UXMenu* m = (UXMenu* ?)mb.menus.get(i);
                i32 at = UXShortcutEditor.indexOfRole(m, (u8*)"preferences");
                if (at >= (i32)0)
                    {
                    m.items.insert((u32)(at + (i32)1), it);
                    return it;
                    }
                }
            for (u32 i = (u32)0; i < mb.menus.count(); i = i + (u32)1)
                {
                UXMenu* m = (UXMenu* ?)mb.menus.get(i);
                i32 at = UXShortcutEditor.indexOfRole(m, (u8*)"quit");
                if (at >= (i32)0)
                    {
                    // before the separator that sets Quit apart, where there is one
                    if (at > (i32)0 && ((UXMenuItem* ?)m.items.get((u32)(at - (i32)1))).isSeparator)
                        {
                        at = at - (i32)1;
                        }
                    m.items.insert((u32)at, it);
                    return it;
                    }
                }
            UXMenu* first = (UXMenu* ?)mb.menus.get((u32)0);
            first.items.add(it);
            return it;
            }
        UXMenu* edit = (UXMenu*)0;
        for (u32 i = (u32)0; i < mb.menus.count() && edit == (UXMenu*)0; i = i + (u32)1)
            {
            UXMenu* m = (UXMenu* ?)mb.menus.get(i);
            for (u32 j = (u32)0; j < m.items.count(); j = j + (u32)1)
                {
                if (uxIsEditRole(((UXMenuItem* ?)m.items.get(j)).role))
                    {
                    edit = m;
                    break;
                    }
                }
            }
        if (edit == (UXMenu*)0)
            {
            edit = (UXMenu* ?)mb.menus.get(mb.menus.count() - (u32)1);
            }
        if (edit.items.count() > (u32)0 && !((UXMenuItem* ?)edit.items.get(edit.items.count() - (u32)1)).isSeparator)
            {
            edit.addSeparator();
            }
        edit.items.add(it);
        return it;
        }
    static i32 indexOfRole(UXMenu* m, u8* role)
        {
        for (u32 j = (u32)0; j < m.items.count(); j = j + (u32)1)
            {
            if (UXStr.same(((UXMenuItem* ?)m.items.get(j)).role, role))
                {
                return (i32)j;
                }
            }
        return (i32)-1;
        }
    static void onMenuItem(UXMenuItem* sender)
        {
        UXShortcutEditor.run();
        }
    }
