// UXMenu.xc — menus.
//
// A menu is a MODEL, not a widget.  GEM's menu_build assembles the OBJECT tree (a bar
// of G_TITLEs plus a dropdown G_BOX of G_STRINGs per title), menu_bar draws it, and the
// bar click is intercepted INSIDE evnt_multi — so the pull-down tracking, the hover
// highlight, the hit-test and the redraw are all GEM's.  The app simply receives an
// MN_SELECTED message.
//
// So UXMenu contains no drawing, no tracking and no hit-testing.  It describes what the
// menu IS, hands that to GEM, and turns the resulting message back into a bound method
// call.  Same bargain as UXButton (no drawing) and UXTextField (no text editing).

#import "UXControl.xc"
#import "UXString.xc" // UXStr.keep: the strings it is given are its own copies
#import "UXViewDriver.xc"
#import "UXShortcuts.xc" // the layered shortcuts (UXShortcuts.resolve)
#import "NotificationCenter.xc"
#import "Array.xc"

class UXMenuItem : Object
    {
    u8* ownTitle; // the copy of title this object keeps (freed with it)
    u8* ownName; // the copy of name this object keeps (freed with it)
    u8* ownRole; // the copy of role this object keeps (freed with it)
    u8* ownIdent; // the copy of ident this object keeps (freed with it)
    void dealloc(void)
        {
        UXStr.drop(ownTitle);
        UXStr.drop(ownName);
        UXStr.drop(ownRole);
        UXStr.drop(ownIdent);
        }
    u8* title;
    u8* ident;     // the command's stable name (setIdent; "" = none: identifier works one out)
    String* pathIdent; // the menu path standing in for a missing ident (UXMenu.assignPaths), or 0
    String* roleId;    // the name a platform item's shortcut is kept under ("edit.copy"; setRole), or 0
    u8* name;      // the action this item carries, by name (the loader's; "" = none)
    bool isSeparator;
    bool enabled;
    bool checked;
    u8 key;        // the shortcut's key, an uppercase letter, a mark or a UX_MK_* key; 0 = none
    bool keyShift; // the shortcut also needs Shift
    i32 keyMods;   // its modifier keys as the Mac names them (UX_MOD_COMMAND, _CONTROL, _OPTION, _SHIFT)
    bool otherSet; // it has a shortcut of its own off Apple's platforms (setShortcutElsewhere)...
    u8 otherKey;   // ...this key (0: none there)
    i32 otherMods; // ...with these (UX_MOD_CONTROL, _OPTION as Alt, _SHIFT)
    callback action void(UXMenuItem* sender); // a menu never owns its controller
    u8* role;      // the platform's own item this one is ("quit", "copy"...; "" = none): see setRole
    UXMenu* sub;   // the menu this item opens (addSubmenu), or 0
    bool endMark;  // the end of a submenu, in a flattened menu (UXMenu.flatten); never in items
    bool titleDirty; // setTitle changed the title since the live menu last had it

    void init(void)
        {
        title = "";
        name = (u8*)"";
        isSeparator = false;
        enabled = true;
        checked = false;
        key = (u8)0;
        keyShift = false;
        keyMods = (i32)0;
        otherSet = false;
        otherKey = (u8)0;
        otherMods = (i32)0;
        action = (callback void(UXMenuItem * sender))0;
        role = (u8*)"";
        sub = (UXMenu*)0;
        endMark = false;
        ident = (u8*)"";
        pathIdent = (String*)0;
        roleId = (String*)0;
        }

    // The command's stable name, which its shortcut is kept under (UXShortcuts): a dotted name that
    // stays the same when the title is renamed or translated ("view.hideSidebar", "mail.rawSource").
    // Returns the item.
    UXMenuItem* setIdent(u8* i)
        {
        ownIdent = UXStr.keep(i); // the previous copy is not freed: a caller may still hold identifier()
        ident = i != (u8*)0 ? ownIdent : (u8*)"";
        UXShortcuts.noteIdent(ident);
        return self;
        }
    // The name its shortcut is kept under: its ident; else, for a platform item (setRole), "edit.copy",
    // "app.quit", "window.minimize" and so on; else its action name; else its menu path ("Format/Show
    // Fonts"), which breaks on a rename or a translation and is warned about (UXShortcuts.warnUnnamed).
    // "" for a separator, or an item in no menu yet with none of these.
    u8* identifier(void)
        {
        if (ident[0] != (u8)0)
            {
            return ident;
            }
        if (role[0] != (u8)0)
            {
            if (roleId == (String*)0)
                {
                roleId = UXMenuItem.roleIdent(role);
                }
            return roleId.cString();
            }
        if (name[0] != (u8)0)
            {
            return name;
            }
        if (pathIdent != (String*)0 && !isSeparator)
            {
            UXShortcuts.warnUnnamed(pathIdent.cString());
            return pathIdent.cString();
            }
        return (u8*)"";
        }
    static String* roleIdent(u8* r)
        {
        if (uxIsEditRole(r))
            {
            return String.withFormat("edit.%s", r);
            }
        if (UXStr.same(r, (u8*)"minimize") || UXStr.same(r, (u8*)"zoom") || UXStr.same(r, (u8*)"front"))
            {
            return String.withFormat("window.%s", r);
            }
        if (UXStr.same(r, (u8*)"fullscreen") || UXStr.same(r, (u8*)"toggleToolbar"))
            {
            return String.withFormat("view.%s", r);
            }
        return String.withFormat("app.%s", r);
        }

    // The menu this item opens, or 0 for an ordinary item.
    UXMenu* submenu(void)
        {
        return sub;
        }

    // A new title (Mute / Unmute, Hide Toolbar / Show Toolbar).  Called from a validator, the menu shows
    // it as it opens; called at any other time, it is shown the next time the menu opens.  A context
    // menu takes it as it pops up.  Returns the item.
    UXMenuItem* setTitle(u8* t)
        {
        if (t == (u8*)0 || UXStr.same(t, title))
            {
            return self;
            }
        ownTitle = UXStr.keep(t); // the previous copy is not freed: a built menu may still hold it
        title = ownTitle;
        titleDirty = true;
        return self;
        }
    // Makes this the platform's own item of a kind, where the platform has one (AppKit): the
    // application menu's "about", "hide", "hideOthers", "showAll" and "quit"; the Window menu's
    // "minimize", "zoom" and "front" (Bring All to Front); the View menu's "fullscreen" (Enter / Exit Full
    // Screen) and "toggleToolbar" (Hide / Show Toolbar), which macOS retitles with the state; the Edit
    // menu's "undo", "redo", "cut",
    // "copy", "paste" and "selectAll", which go to whatever has the focus (a text field, a text view).
    // There the system carries the item out, and the item's action is not called; an item with no
    // shortcut gets the standard one (Command-Q for quit, Command-C for copy...).  Elsewhere the item is
    // an ordinary one and its action fires; with no action, UXKit carries out the Edit roles (to what has
    // the keyboard) and the window roles itself: "minimize" and "zoom" on the key window, "front" and
    // "showAll" bring every window back and forward, "hide" minimises them all, "fullscreen" and
    // "toggleToolbar" act on the key window and are retitled with its state as the menu opens (dimmed
    // where there is no full screen, or no toolbar).  "hideOthers" is dimmed off macOS, which alone can
    // hide the other apps.  Returns the item.
    UXMenuItem* setRole(u8* r)
        {
        ownRole = UXStr.keep(r); // the previous copy is not freed: a menu built from it may hold it
        role = r != (u8*)0 ? ownRole : (u8*)"";
        roleId = (String*)0; // worked out again (identifier)
        return self;
        }

    // The action this item carries, by name: a menu item loaded from a document holds the name its
    // controller wires (a menu item is not a control, so the wiring is the controller's own).
    void setName(u8* n)
        {
        ownName = UXStr.keep(n); // the previous copy is not freed: a caller may still hold actionName()
        name = n != (u8*)0 ? ownName : (u8*)"";
        }
    u8* actionName(void)
        {
        return name;
        }

    // A keyboard shortcut: the platform's command key (Command on macOS and iOS, Control
    // elsewhere) with `k`, and Shift as well when `shift`.  A letter is given in upper case.
    // Returns the item, so a menu can be written item.setShortcut(...) in one line.
    UXMenuItem* setShortcut(u8 k, bool shift)
        {
        return self.setShortcutMods((u16)k, (i32)UX_MOD_COMMAND | (shift ? (i32)UX_MOD_SHIFT : (i32)0));
        }
    // A keyboard shortcut with any modifier keys, named as macOS names them: UX_MOD_COMMAND (the
    // platform's command key: Command on macOS and iOS, Control elsewhere), UX_MOD_CONTROL, UX_MOD_OPTION
    // (Alt elsewhere) and UX_MOD_SHIFT, combined with |.  `k` is a character (a letter in either case, a
    // digit, a mark such as [ or ]) or a key without one: UX_KEY_BACKSPACE, _DELETE, _RETURN, _ESCAPE,
    // _TAB, _SPACE, the arrows, _HOME, _END, _PAGEUP, _PAGEDOWN, _F1 to _F12.  Off Apple's platforms the
    // Mac's Control, which has no key of its own there, becomes Shift, else Alt (see
    // UXMenuKey.resolveMods); setShortcutElsewhere gives that shortcut explicitly.  0 clears it.
    //     item.setShortcutMods((u16)'U', (i32)(UX_MOD_OPTION | UX_MOD_COMMAND)); // Option-Command-U
    UXMenuItem* setShortcutMods(u16 k, i32 mods)
        {
        key = UXMenuKey.fromKeyCode(k);
        keyMods = key != (u8)0 ? mods : (i32)0;
        keyShift = (keyMods & (i32)UX_MOD_SHIFT) != (i32)0;
        return self;
        }
    // The shortcut off Apple's platforms, in place of the one setShortcutMods derives there: `mods` are
    // UX_MOD_CONTROL, UX_MOD_OPTION (Alt) and UX_MOD_SHIFT as those keyboards have them.  A key of 0
    // gives the item no shortcut there.
    UXMenuItem* setShortcutElsewhere(u16 k, i32 mods)
        {
        otherSet = true;
        otherKey = UXMenuKey.fromKeyCode(k);
        otherMods = otherKey != (u8)0 ? mods : (i32)0;
        return self;
        }
    // The shortcut's key and modifier keys (UX_MOD_*, as an event carries them) where `apple` (Command is
    // the command key) or elsewhere; key 0 when it has none there.
    // The user's and the application's choices (UXShortcuts) come first where `apple` is this platform's.
    u8 shortcutKeyFor(bool apple)
        {
        u8 k = (u8)0;
        UXShortcuts.resolve(self.identifier(), key, keyMods, otherSet, otherKey, otherMods, apple, &k);
        return k;
        }
    i32 shortcutModsFor(bool apple)
        {
        u8 k = (u8)0;
        return UXShortcuts.resolve(self.identifier(), key, keyMods, otherSet, otherKey, otherMods, apple, &k);
        }
    // The shortcut the user's or the application's layer gives it on this platform, if one does
    // (*k 0: none at all there).
    bool layered(u8* k, i32* m)
        {
        u8* id = self.identifier();
        if (id[0] == (u8)0)
            {
            return false;
            }
        UXShortcutEntry* e = UXShortcuts.layerEntry(id);
        if (e == (UXShortcutEntry*)0)
            {
            return false;
            }
        *k = e.key;
        *m = e.mods;
        return true;
        }

    void setAction(callback a void(UXMenuItem* sender))
        {
        action = a;
        }
    // An Edit item ("copy", "paste"...) goes first to whatever has the keyboard (performEditRole, up
    // the responder chain); its own action only if none takes it, and else to a native field's own copy
    // or paste where the backend can do that (editRoleNative).
    void fire(void)
        {
        if (uxIsEditRole(role))
            {
            if (gUXEditRoleFn && gUXEditRoleFn(role, true))
                {
                return;
                }
            if (!action && gDriver != (UXViewDriver*)0)
                {
                callback n i32(u8* r) = &gDriver.editRoleNative;
                if (n)
                    {
                    n(role);
                    }
                return;
                }
            }
        // A window role ("minimize", "zoom", "front", "hide", "showAll") with no action of its own: UXKit
        // carries it out on the app's windows, on a backend whose menu does not do it natively (on macOS
        // the platform's own item does, and this is not reached).  An action of the app's own wins.
        if (!action && uxIsWindowRole(role) && gUXWindowRoleFn)
            {
            gUXWindowRoleFn(role);
            return;
            }
        if (action)
            {
            action(self);
            }
        }

    // The string GEM wants, with its marker byte:
    //   "-"        a separator
    //   \x01 s     pre-ticked
    //   \x02 s     greyed + non-selectable
    //   s \t [!^~+] k [\x1F [^~+] k]  a shortcut, after the title (see UXMenuKey)
    //   \x03 s    a submenu opens: s (its title, encoded as an item's) and the entries up to its \x04
    //   \x04      the submenu ends
    // A backend without submenus (menuSubmenus) gets a disabled header and a separator in their place
    // (encodedFlat), at the same ordinals.
    u8* encoded(void)
        {
        if (isSeparator)
            {
            return "-";
            }
        if (endMark)
            {
            return (u8*)"\x04";
            }
        if (sub != (UXMenu*)0)
            {
            return UXStr.append((u8*)"\x03", self.encodedLeaf(enabled && sub.anyEnabled()));
            }
        return self.encodedLeaf(enabled);
        }
    // The same where the backend has no submenus: the submenu's title as a disabled header, its end as a
    // separator, so its items are listed under it and the ordinals are the same.
    u8* encodedFlat(void)
        {
        if (endMark)
            {
            return "-";
            }
        if (sub != (UXMenu*)0)
            {
            return UXStr.append((u8*)"\x02", title);
            }
        return self.encoded();
        }
    u8* encodedLeaf(bool on)
        {
        // the shortcut as the layers have it: a user's or a preset's choice stands in for the code's on
        // this platform's side of the encoding (the Mac's where this is Apple's, the other otherwise)
        u8 ek = key;
        i32 ekm = keyMods;
        bool eos = otherSet;
        u8 eok = otherKey;
        i32 eom = otherMods;
        u8 lk = (u8)0;
        i32 lm = (i32)0;
        if (self.layered(&lk, &lm))
            {
            bool web = UXStr.same(UXShortcuts.family(), (u8*)"web"); // the page reads either side, as its browser is
            if (UXShortcuts.appleSide() || web)
                {
                ek = lk;
                ekm = UXShortcuts.forSide(lm, true);
                }
            if (!UXShortcuts.appleSide() || web)
                {
                eos = true;
                eok = lk;
                eom = UXShortcuts.forSide(lm, false);
                }
            }
        if (on && !checked && ek == (u8)0 && !eos)
            {
            return title;
            }
        u32 n = (u32)0;
        while (title[n] != (u8)0)
            {
            n = n + (u32)1;
            }
        u8* b = (u8*)malloc((u32)n + (u32)16);
        u32 at = (u32)0;
        if (!on || checked)
            {
            b[0] = checked ? (u8)1 : (u8)2; // MENU_CHECK / MENU_DISABLE
            at = (u32)1;
            }
        for (u32 i = (u32)0; i < n; i++)
            {
            b[at] = title[i];
            at = at + (u32)1;
            }
        // the shortcut: a tab, the Mac's markers and key, then any shortcut of its own elsewhere
        // (UXMenuKey reads it back)
        if (ek != (u8)0 || eos)
            {
            b[at] = (u8)9;
            at = at + (u32)1;
            if (ek != (u8)0)
                {
                at = self.putMarks(b, at, ekm, true);
                b[at] = ek;
                at = at + (u32)1;
                }
            if (eos)
                {
                b[at] = (u8)UX_MK_OTHER;
                at = at + (u32)1;
                if (eok != (u8)0)
                    {
                    at = self.putMarks(b, at, eom, false);
                    b[at] = eok;
                    at = at + (u32)1;
                    }
                }
            }
        b[at] = (u8)0;
        return b;
        }
    u32 putMarks(u8* b, u32 at, i32 mods, bool mac)
        {
        if (mac && (mods & (i32)UX_MOD_COMMAND) == (i32)0)
            {
            b[at] = (u8)'!';
            at = at + (u32)1;
            }
        if ((mods & (i32)UX_MOD_CONTROL) != (i32)0 || (!mac && (mods & (i32)UX_MOD_COMMAND) != (i32)0))
            {
            b[at] = (u8)'^';
            at = at + (u32)1;
            }
        if ((mods & (i32)UX_MOD_OPTION) != (i32)0)
            {
            b[at] = (u8)'~';
            at = at + (u32)1;
            }
        if ((mods & (i32)UX_MOD_SHIFT) != (i32)0)
            {
            b[at] = (u8)'+';
            at = at + (u32)1;
            }
        return at;
        }
    }

// ---- validation: whether an item can be used now, asked when it matters -----------------------------
// The application's answer for any menu item (UXMenuBar.setValidator): asked as a menu opens, for each
// of its items, and before an item's shortcut or a pick fires it.  Context menus ask it too, unless
// they have a validator of their own (UXMenu.setValidator).
callback gUXMenuValidator bool(UXMenuItem* item);
// Set by UXApplication: a stateful window role ("fullscreen", "toggleToolbar") on an item with no action of
// its own, off macOS (whose own items retitle and validate themselves): 1 usable, 0 dimmed (no full screen
// here, no toolbar in the key window), -1 not such a role; *title gets its title for the state now.
callback gUXWindowRoleStateFn i32(u8* role, u8** title);
// Whether `it` can be used now.  An Edit item (an Edit role and no action of its own) is the responder
// chain's (UXMenuBar.validateEditItems, or the platform's own menus), so its state is left as it is;
// any other item is the validator's (`v`, else the application's), and with neither it keeps the
// state set on it (setItemEnabled).
bool uxMenuItemUsable(UXMenuItem* it, callback v bool(UXMenuItem* item))
    {
    if (it == (UXMenuItem*)0 || it.isSeparator || it.endMark)
        {
        return false;
        }
    if (uxIsEditRole(it.role) && !it.action)
        {
        return it.enabled;
        }
    if (!it.action && gUXWindowRoleStateFn && !UXStr.same(UXShortcuts.family(), (u8*)"apple"))
        {
        u8* t = (u8*)0;
        i32 st = gUXWindowRoleStateFn(it.role, &t);
        if (st >= (i32)0)
            {
            if (t != (u8*)0)
                {
                it.setTitle(t); // Enter / Exit Full Screen, Hide / Show Toolbar
                }
            return st != (i32)0;
            }
        }
    if (v)
        {
        return v(it);
        }
    if (gUXMenuValidator)
        {
        return gUXMenuValidator(it);
        }
    return it.enabled;
    }

    class UXMenu : Object
    {
    u8* ownTitle; // the copy of title this object keeps (freed with it)
    u8* ownRole; // the copy of role this object keeps (freed with it)
    void dealloc(void)
        {
        UXStr.drop(ownTitle);
        UXStr.drop(ownRole);
        }
    u8* title;
    Array<UXMenuItem>* items;
    u8* role; // "windows" or "help" (see setRole); "" = none
    Array<UXMenuItem>* flatItems; // what the backend was last given (flatten): ordinals index it
    callback validator bool(UXMenuItem* item); // this context menu's own (setValidator); 0 = the bar's
    // A pop-up whose pick comes later (popUpLater) closed with nothing picked; 0 = nobody asks.
    callback dismissed void(UXMenu* menu);

    void init(void)
        {
        title = "";
        items = new Array();
        role = (u8*)"";
        flatItems = (Array<UXMenuItem>*)0;
        validator = (callback bool(UXMenuItem * item))0;
        dismissed = (callback void(UXMenu * menu))0;
        }

    // A context menu's own answer for whether each item can be used, asked just before it is shown
    // (popUp); without one it asks the application's (UXMenuBar.setValidator).
    void setValidator(callback v bool(UXMenuItem* item))
        {
        validator = v;
        }
    // Every item, a submenu's included, enabled as its validator says now (uxMenuItemUsable).
    void validateItems(void)
        {
        self.validateWith(validator);
        }
    // The same with `v` as the validator, unless a submenu has one of its own.
    void validateWith(callback v bool(UXMenuItem* item))
        {
        for (u32 i = (u32)0; i < items.count(); i = i + (u32)1)
            {
            UXMenuItem* it = (UXMenuItem* ?)items.get(i);
            if (it.isSeparator)
                {
                continue;
                }
            if (it.sub != (UXMenu*)0)
                {
                if (it.sub.validator)
                    {
                    it.sub.validateWith(it.sub.validator);
                    }
                else
                    {
                    it.sub.validateWith(v);
                    }
                continue;
                }
            it.enabled = uxMenuItemUsable(it, v);
            }
        }

    // A submenu: an item titled `t` that opens the menu returned, to which its items are added as to any
    // menu (and submenus, to any depth).  The parent item shows disabled while none of the submenu's
    // items is enabled.
    UXMenu* addSubmenu(u8* t)
        {
        UXMenuItem* it = new UXMenuItem();
        it.ownTitle = UXStr.keep(t);
        it.title = it.ownTitle;
        UXMenu* m = new UXMenu();
        m.ownTitle = UXStr.keep(t);
        m.title = m.ownTitle;
        it.sub = m;
        items.add(it);
        return m;
        }
    // Whether any item, in this menu or a submenu of it, can be picked.
    bool anyEnabled(void)
        {
        for (u32 i = (u32)0; i < items.count(); i = i + (u32)1)
            {
            UXMenuItem* it = (UXMenuItem* ?)items.get(i);
            if (it.isSeparator || !it.enabled)
                {
                continue;
                }
            if (it.sub == (UXMenu*)0 || it.sub.anyEnabled())
                {
                return true;
                }
            }
        return false;
        }
    // The menu as the backends are given it: each item in order, a submenu's item followed by its own
    // entries (flattened the same way) and an end mark.  An ordinal a backend reports indexes this.
    Array<UXMenuItem>* flatten(void)
        {
        Array<UXMenuItem>* out = new Array();
        self.flattenInto(out);
        flatItems = out;
        return out;
        }
    void flattenInto(Array<UXMenuItem>* out)
        {
        for (u32 i = (u32)0; i < items.count(); i = i + (u32)1)
            {
            UXMenuItem* it = (UXMenuItem* ?)items.get(i);
            out.add(it);
            if (it.sub != (UXMenu*)0)
                {
                it.sub.flattenInto(out);
                UXMenuItem* end = new UXMenuItem();
                end.endMark = true;
                out.add(end);
                }
            }
        }
    // The item at ordinal `ord` of what the backend was last given, or 0.
    UXMenuItem* flatAt(i32 ord)
        {
        if (flatItems == (Array<UXMenuItem>*)0 || ord < (i32)0 || ord >= (i32)flatItems.count())
            {
            return (UXMenuItem*)0;
            }
        return (UXMenuItem* ?)flatItems.get((u32)ord);
        }
    // The ordinal of `it` in what the backend was last given, or -1.
    i32 flatIndexOf(UXMenuItem* it)
        {
        if (flatItems == (Array<UXMenuItem>*)0)
            {
            return (i32)-1;
            }
        for (u32 i = (u32)0; i < flatItems.count(); i = i + (u32)1)
            {
            if ((UXMenuItem* ?)flatItems.get(i) == it)
                {
                return (i32)i;
                }
            }
        return (i32)-1;
        }
    // Whether the backend shows submenus (else a submenu is listed in line under a header).
    // Each item with no name of its own gets its menu path ("Format/Show Fonts") to stand in for one
    // (UXMenuItem.identifier); a submenu's under its own title.
    void assignPaths(u8* prefix)
        {
        for (u32 i = (u32)0; i < items.count(); i = i + (u32)1)
            {
            UXMenuItem* it = (UXMenuItem* ?)items.get(i);
            if (it.isSeparator)
                {
                continue;
                }
            String* p = prefix != (u8*)0 && prefix[0] != (u8)0 ? String.withFormat("%s/%s", prefix, it.title) : String.withCString(it.title);
            if (it.sub != (UXMenu*)0)
                {
                it.sub.assignPaths(p.cString());
                }
            else
                {
                it.pathIdent = p;
                if (it.ident[0] != (u8)0 || it.role[0] != (u8)0 || it.name[0] != (u8)0)
                    {
                    UXShortcuts.noteIdent(it.identifier()); // the commands the application has (importJSON)
                    }
                }
            }
        }
    static bool backendHasSubmenus(void)
        {
        if (gDriver == (UXViewDriver*)0)
            {
            return false;
            }
        callback f bool() = &gDriver.menuSubmenus;
        return f && f();
        }
    // The flags a pop-up is given for an entry: 1 a separator, 2 disabled, 4 a submenu opens (its title),
    // 8 a submenu ends; without submenus, a disabled header and a separator.
    static i32 popFlags(UXMenuItem* it, bool nested)
        {
        if (it.endMark)
            {
            return nested ? (i32)8 : (i32)1;
            }
        if (it.sub != (UXMenu*)0)
            {
            bool on = it.enabled && it.sub.anyEnabled();
            return nested ? ((i32)4 | (on ? (i32)0 : (i32)2)) : (i32)2;
            }
        return (it.isSeparator ? (i32)1 : (i32)0) | (it.enabled ? (i32)0 : (i32)2);
        }

    // Makes this menu the platform's Window menu ("windows": AppKit lists the open windows in it)
    // or its Help menu ("help": AppKit adds the help search).  Elsewhere nothing changes.
    void setRole(u8* r)
        {
        ownRole = UXStr.keep(r); // the previous copy is not freed: a menu built from it may hold it
        role = r != (u8*)0 ? ownRole : (u8*)"";
        }

    // The item carrying action `name`, or 0.
    UXMenuItem* itemNamed(u8* n)
        {
        if (n == (u8*)0)
            {
            return (UXMenuItem*)0;
            }
        for (u32 i = (u32)0; i < items.count(); i = i + (u32)1)
            {
            UXMenuItem* it = (UXMenuItem* ?)items.get(i);
            if (UXMenu.same(it.name, n))
                {
                return it;
                }
            if (it.sub != (UXMenu*)0)
                {
                UXMenuItem* found = it.sub.itemNamed(n);
                if (found != (UXMenuItem*)0)
                    {
                    return found;
                    }
                }
            }
        return (UXMenuItem*)0;
        }
    static bool same(u8* a, u8* b)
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

    UXMenuItem* addItem(u8* t, callback a void(UXMenuItem* sender))
        {
        UXMenuItem* it = new UXMenuItem();
        it.ownTitle = UXStr.keep(t);
        it.title = it.ownTitle;
        it.setAction(a);
        items.add(it);
        return it;
        }
    void addSeparator(void)
        {
        UXMenuItem* it = new UXMenuItem();
        it.isSeparator = true;
        items.add(it);
        }

    // Show the menu at point (x, y) of window `window`'s content, as a context menu, and fire the
    // item picked.  Returns false if nothing was picked, or the backend has no pop-up menus.  Where the
    // platform cannot wait for the pick (iOS, Android, the web) the menu is shown, true is returned, and
    // the item fires when it is picked.
    bool popUp(i32 window, i32 x, i32 y)
        {
        callback f i32(i32 handle, pointer titles, pointer flags, i32 n, i32 x, i32 y) = &gDriver.menuPopUp;
        if (items.count() == (u32)0)
            {
            return false;
            }
        if (!f)
            {
            return self.popUpLater(window, x, y);
            }
        self.validateItems(); // what can be used now, as it opens
        Array<UXMenuItem>* flat = self.flatten();
        i32 n = (i32)flat.count();
        bool nested = UXMenu.backendHasSubmenus();
        pointer tbuf = malloc((u32)n * (u32)sizeof(pointer)); // char*[]: pointer-width
        u8** titles = (u8**)tbuf;
        i32* flags = new i32[(u32)n];
        for (i32 i = (i32)0; i < n; i = i + (i32)1)
            {
            UXMenuItem* it = (UXMenuItem* ?)flat.get((u32)i);
            titles[i] = it.endMark ? (u8*)"" : it.title;
            flags[i] = UXMenu.popFlags(it, nested);
            }
        i32 pick = f(window, tbuf, (pointer)flags, n, x, y);
        free(tbuf);
        UXMenuItem* chosen = self.flatAt(pick);
        if (chosen == (UXMenuItem*)0 || chosen.isSeparator || chosen.endMark || chosen.sub != (UXMenu*)0 || !chosen.enabled)
            {
            return false;
            }
        chosen.fire();
        return true;
        }
    // The menu shown where the pick comes later (menuPopUpAsync); it waits in gUXMenuShown until then.
    bool popUpLater(i32 window, i32 x, i32 y)
        {
        callback g void(i32 handle, pointer titles, pointer flags, i32 n, i32 x, i32 y) = &gDriver.menuPopUpAsync;
        if (!g || items.count() == (u32)0)
            {
            return false;
            }
        self.validateItems();
        Array<UXMenuItem>* flat = self.flatten();
        i32 n = (i32)flat.count();
        bool nested = UXMenu.backendHasSubmenus();
        pointer tbuf = malloc((u32)n * (u32)sizeof(pointer));
        u8** titles = (u8**)tbuf;
        i32* flags = new i32[(u32)n];
        for (i32 i = (i32)0; i < n; i = i + (i32)1)
            {
            UXMenuItem* it = (UXMenuItem* ?)flat.get((u32)i);
            titles[i] = it.endMark ? (u8*)"" : it.title;
            flags[i] = UXMenu.popFlags(it, nested);
            }
        gUXMenuShown = self;
        g(window, tbuf, (pointer)flags, n, x, y);
        free(tbuf);
        return true;
        }
    // The pick of the menu shown last with popUpLater: fire it (-1: dismissed).
    void picked(i32 pick)
        {
        UXMenuItem* chosen = self.flatAt(pick);
        if (chosen != (UXMenuItem*)0 && !chosen.isSeparator && !chosen.endMark && chosen.sub == (UXMenu*)0 && chosen.enabled)
            {
            chosen.fire();
            }
        else if (dismissed)
            {
            dismissed(self);
            }
        }
    }
// The menu a driver is showing for a pick that comes later (UXMenu.popUpLater), and the driver's way back.
UXMenu* gUXMenuShown;
// The bar installed last (UXMenuBar.install), and the drivers' way to it: a menu of it is about to open
// (`t` its title's ordinal; -1 any, as before a shortcut is matched), so its items are validated first.
UXMenuBar* gUXMenuBarShown;
void uxMenuWillOpen(i32 t)
    {
    if (gUXMenuBarShown != (UXMenuBar*)0)
        {
        gUXMenuBarShown.validateMenu(t);
        }
    }
void uxMenuPicked(i32 pick)
    {
    UXMenu* m = gUXMenuShown;
    gUXMenuShown = (UXMenu*)0;
    if (m != (UXMenu*)0)
        {
        m.picked(pick);
        }
    }

    class UXMenuBar : Object
    {
    Array<UXMenu>* menus;
    pointer tree; // the OBJECT tree menu_build gave us; GEM owns its contents
    i32 installedW; // install's screen width, for building it again
    bool watching;  // it follows UXShortcutsDidChangeNotification

    void init(void)
        {
        menus = new Array();
        tree = (pointer)0;
        installedW = (i32)0;
        watching = false;
        }

    // The application's answer for whether an item can be used now, instead of pushing setItemEnabled
    // whenever its state changes.  It is asked as a menu opens, for each of its items (a submenu's
    // included), and again just before a pick or a shortcut fires an item: a no makes the item show
    // disabled and keeps it from firing.  It recognises an item by its identifier() (setIdent); for an
    // item it does not decide, return item.enabled, the state set on it.  Context menus ask it too
    // unless they have their own (UXMenu.setValidator).  Edit items with no action of their own are the
    // responder chain's, not the validator's.  Never asked per frame: only as menus open and items fire.
    void setValidator(callback v bool(UXMenuItem* item))
        {
        gUXMenuValidator = v;
        }

    // The items of menu `t` (-1: every menu) enabled as the validator says now, the live menus updated
    // where that changes anything; a submenu's item shows disabled while none of its items is enabled.
    // The drivers call it (uxMenuWillOpen) as a menu opens and before a shortcut is matched.
    void validateMenu(i32 t)
        {
        if (tree == (pointer)0)
            {
            return;
            }
        for (u32 m = (u32)0; m < menus.count(); m = m + (u32)1)
            {
            if (t >= (i32)0 && (i32)m != t)
                {
                continue;
                }
            UXMenu* mn = (UXMenu* ?)menus.get(m);
            if (mn.flatItems == (Array<UXMenuItem>*)0)
                {
                continue;
                }
            bool changed = false;
            for (u32 j = (u32)0; j < mn.flatItems.count(); j = j + (u32)1)
                {
                UXMenuItem* it = (UXMenuItem* ?)mn.flatItems.get(j);
                if (it.isSeparator || it.endMark || it.sub != (UXMenu*)0)
                    {
                    continue;
                    }
                bool on = uxMenuItemUsable(it, (callback bool(UXMenuItem * item))0);
                if (on != it.enabled)
                    {
                    it.enabled = on;
                    gDriver.menuEnable(tree, (i32)m, (i32)j, on ? (i32)1 : (i32)0);
                    changed = true;
                    }
                if (it.titleDirty)
                    {
                    self.pushTitle(it, (i32)m, (i32)j);
                    }
                }
            if (changed)
                {
                for (u32 j = (u32)0; j < mn.flatItems.count(); j = j + (u32)1)
                    {
                    UXMenuItem* p = (UXMenuItem* ?)mn.flatItems.get(j);
                    if (p.sub != (UXMenu*)0)
                        {
                        gDriver.menuEnable(tree, (i32)m, (i32)j, p.enabled && p.sub.anyEnabled() ? (i32)1 : (i32)0);
                        }
                    }
                }
            }
        }
    // A title set since the bar was built (UXMenuItem.setTitle) into the live menu.
    void pushTitle(UXMenuItem* it, i32 m, i32 j)
        {
        callback f void(pointer menu, i32 t, i32 o, u8* title) = &gDriver.menuSetTitle;
        if (f && tree != (pointer)0)
            {
            f(tree, m, j, it.title);
            }
        it.titleDirty = false;
        }
    // Whether `it` can be used now: asked of the validator just before it fires, its live menu item
    // updated if the answer changed.
    bool usableNow(UXMenuItem* it)
        {
        bool on = uxMenuItemUsable(it, (callback bool(UXMenuItem * item))0);
        if (on != it.enabled)
            {
            if (tree != (pointer)0)
                {
                self.setItemEnabled(it, on);
                }
            else
                {
                it.enabled = on; // not installed: the model only
                }
            }
        return on;
        }

    UXMenu* addMenu(u8* title)
        {
        UXMenu* m = new UXMenu();
        m.ownTitle = UXStr.keep(title);
        m.title = m.ownTitle;
        menus.add(m);
        return m;
        }

    // The item carrying action `name`, wherever it is in the bar, or 0.
    UXMenuItem* itemNamed(u8* name)
        {
        for (u32 i = (u32)0; i < menus.count(); i = i + (u32)1)
            {
            UXMenuItem* it = ((UXMenu* ?)menus.get(i)).itemNamed(name);
            if (it != (UXMenuItem*)0)
                {
                return it;
                }
            }
        return (UXMenuItem*)0;
        }

    // Hand the model to GEM and show the bar.  From here on the bar is GEM's problem.
    void install(i32 screenW)
        {
        u32 n = menus.count();
        if (n == (u32)0)
            {
            return;
            }

        // UXMenuDef[] = { const char *title; const char **items; int nitems } — neutral, and
        // laid out to match GEM's menu_def so the GEM driver reads it directly.
        pointer defs = malloc((u32)n * (u32)sizeof(UXMenuDef));
        UXMenuDef* d = (UXMenuDef*)defs;

        bool nested = UXMenu.backendHasSubmenus();
        installedW = screenW;
        if (!watching)
            {
            watching = true; // a changed shortcut reaches the menus at once (shortcutsChanged)
            NotificationCenter.shared().addObserver((Object*)self, &self.shortcutsChanged,
                                                    String.withCString(UXShortcutsDidChangeNotification), (Object*)0);
            }
        for (u32 i = (u32)0; i < n; i++)
            {
            UXMenu* m = (UXMenu* ?)menus.get(i);
            m.assignPaths(m.title);
            Array<UXMenuItem>* flat = m.flatten(); // a submenu's entries in line, between its markers
            u32 ni = flat.count();
            pointer strs = malloc((u32)ni * (u32)sizeof(pointer)); // char*[] — pointer-width, NOT 4
                                                                   // (a 4 here is a 2x heap overflow
                                                                   // on 64-bit: corrupts adjacent heap)
            u8** sv = (u8**)strs;
            for (u32 j = (u32)0; j < ni; j++)
                {
                UXMenuItem* it = (UXMenuItem* ?)flat.get(j);
                sv[j] = nested ? it.encoded() : it.encodedFlat();
                }
            d[i].title = m.title;
            d[i].items = (u8**)strs;
            d[i].nitems = (i32)ni;
            }

        tree = gDriver.menuBuild((pointer)defs, (i32)n, screenW);
        gUXMenuBarShown = self; // the drivers' validation reaches this bar (uxMenuWillOpen)
        // the roles, where the backend has the platform's own items (before the bar is shown: AppKit
        // adds its standard Edit menu then, unless the app made one)
        callback role void(pointer menu, i32 titleOrd, i32 itemOrd, u8* role) = &gDriver.menuRole;
        if (role)
            {
            for (u32 i = (u32)0; i < n; i++)
                {
                UXMenu* m = (UXMenu* ?)menus.get(i);
                if (m.role[0] != (u8)0 && role)
                    {
                    role(tree, (i32)i, (i32)-1, m.role);
                    }
                for (u32 j = (u32)0; j < m.flatItems.count(); j++)
                    {
                    UXMenuItem* it = (UXMenuItem* ?)m.flatItems.get(j);
                    if (it.role[0] != (u8)0 && !it.isSeparator && !it.endMark && role)
                        {
                        role(tree, (i32)i, (i32)j, it.role);
                        }
                    }
                }
            }
        gDriver.menuShow(tree, (i32)1);
        }

    // A shortcut changed (UXShortcuts): each item it names takes it in place where the backend can
    // (menuSetShortcut), else the bar is built again.  An ident of "" means any may have changed.
    void shortcutsChanged(Notification* note)
        {
        if (tree == (pointer)0)
            {
            return;
            }
        u8* id = (u8*)"";
        Map* info = note.userInfo;
        if (info != (Map*)0)
            {
            String* s = (String* ?)info.get(String.withCString((u8*)"ident"));
            if (s != (String*)0)
                {
                id = s.cString();
                }
            }
        callback set void(pointer menu, i32 titleOrd, i32 itemOrd, u8* encoded) = &gDriver.menuSetShortcut;
        if (!set)
            {
            self.install(installedW);
            return;
            }
        bool nested = UXMenu.backendHasSubmenus();
        for (u32 t = (u32)0; t < menus.count(); t = t + (u32)1)
            {
            UXMenu* m = (UXMenu* ?)menus.get(t);
            if (m.flatItems == (Array<UXMenuItem>*)0)
                {
                continue;
                }
            for (u32 j = (u32)0; j < m.flatItems.count(); j = j + (u32)1)
                {
                UXMenuItem* it = (UXMenuItem* ?)m.flatItems.get(j);
                if (it.isSeparator || it.endMark || it.sub != (UXMenu*)0)
                    {
                    continue;
                    }
                if (id[0] == (u8)0 || UXStr.same(it.identifier(), id))
                    {
                    set(tree, (i32)t, (i32)j, nested ? it.encoded() : it.encodedFlat());
                    }
                }
            }
        }

    // MN_SELECTED: msg[3] = title OBJECT index, msg[4] = item OBJECT index.
    // Decode as the header says: title ordinal = msg[3]-2, and GEM turns the item
    // object index into an ordinal for us.  Separators never fire.
    void handleSelection(i32 titleObj, i32 itemObj)
        {
        i32 t = titleObj - (i32)2;
        if (t < (i32)0 || t >= (i32)menus.count())
            {
            return;
            }
        i32 i = gDriver.menuItemOrd(tree, t, itemObj);
        if (i < (i32)0)
            {
            return;
            }

        UXMenu* m = (UXMenu* ?)menus.get((u32)t);
        UXMenuItem* it = m.flatAt(i);
        if (it == (UXMenuItem*)0 || it.isSeparator || it.endMark || it.sub != (UXMenu*)0)
            {
            return;
            }
        if (!self.usableNow(it))
            {
            return; // the validator says no now (a native menu or shortcut may have shown it enabled)
            }
        it.fire();
        }

    // A key press, offered to the menus before the key window gets it: true if it was an item's
    // shortcut, which then fired.  The item's shortcut is read for this platform (gUXCommandModifier:
    // Command on Apple's platforms, Control elsewhere; UXMenuItem.shortcutKeyFor), and the press must
    // hold exactly its modifier keys.  A Control-letter may arrive as a control code (Control-Z is $1A;
    // UXMenuKey.fromEvent).  A backend whose native menus handle their shortcuts (AppKit, GTK, the web
    // page, Win32's accelerators) consumes the key before it gets here.
    bool performShortcut(UXEvent* ev)
        {
        if (UXShortcuts.recording())
            {
            return false; // a shortcut being recorded (UXShortcutEditor): the key is the editor's
            }
        bool apple = gUXCommandModifier == (u16)UX_MOD_CMD;
        u8 c = UXMenuKey.fromEvent(ev.key);
        if (c == (u8)0)
            {
            return false;
            }
        i32 held = (((i32)ev.modifiers & (i32)UX_MOD_SHIFT) != (i32)0 ? (i32)UX_MOD_SHIFT : (i32)0) |
                   ((i32)ev.modifiers & ((i32)UX_MOD_CTRL | (i32)UX_MOD_ALT | (i32)UX_MOD_CMD));
        if ((held & ((i32)UX_MOD_CTRL | (i32)UX_MOD_ALT | (i32)UX_MOD_CMD)) == (i32)0 && c >= (u8)$20 && c < (u8)$7F)
            {
            return false; // a character typed with at most Shift is typing, never a shortcut
            }
        for (u32 m = (u32)0; m < menus.count(); m++)
            {
            UXMenu* mn = (UXMenu* ?)menus.get(m);
            Array<UXMenuItem>* flat = mn.flatItems != (Array<UXMenuItem>*)0 ? mn.flatItems : mn.flatten();
            for (u32 i = (u32)0; i < flat.count(); i++)
                {
                UXMenuItem* it = (UXMenuItem* ?)flat.get(i);
                if (it.endMark || it.sub != (UXMenu*)0)
                    {
                    continue;
                    }
                bool hit = it.shortcutKeyFor(apple) == c && c != (u8)0 && it.shortcutModsFor(apple) == held;
                if (hit && !it.isSeparator && uxIsEditRole(it.role))
                    {
                    // an Edit shortcut: to whatever has the keyboard; untaken, the key goes on to it as a
                    // key (a native field copies, a view's keyDown sees it), never to both
                    if (gUXEditRoleFn && gUXEditRoleFn(it.role, true))
                        {
                        return true;
                        }
                    if (it.action && self.usableNow(it))
                        {
                        it.action(it);
                        return true;
                        }
                    return false;
                    }
                if (hit && !it.isSeparator && self.usableNow(it))
                    {
                    it.fire();
                    return true;
                    }
                }
            }
        return false;
        }

    // The Edit items (an Edit role and no action of their own) enabled as the key window's chain says
    // (validateEditRole): called whenever what has the keyboard changes.  A backend whose native menus
    // validate their own (AppKit) skips it.
    void validateEditItems(void)
        {
        if (!gUXEditRoleFn)
            {
            return;
            }
        for (u32 m = (u32)0; m < menus.count(); m++)
            {
            UXMenu* mn = (UXMenu* ?)menus.get(m);
            if (mn.flatItems == (Array<UXMenuItem>*)0)
                {
                continue;
                }
            for (u32 i = (u32)0; i < mn.flatItems.count(); i++)
                {
                UXMenuItem* it = (UXMenuItem* ?)mn.flatItems.get(i);
                // "hideOthers" hides the other apps, which only macOS can do: dimmed elsewhere, unless the
                // app gave it an action of its own.
                if (!it.isSeparator && !it.endMark && it.sub == (UXMenu*)0 && !it.action && it.enabled
                    && UXStr.same(it.role, (u8*)"hideOthers") && !UXStr.same(UXShortcuts.family(), (u8*)"apple"))
                    {
                    it.enabled = false;
                    gDriver.menuEnable(tree, (i32)m, (i32)i, (i32)0);
                    continue;
                    }
                if (!it.isSeparator && !it.endMark && it.sub == (UXMenu*)0 && uxIsEditRole(it.role) && !it.action)
                    {
                    bool on = it.enabled;
                    if (gUXEditRoleFn)
                        {
                        on = gUXEditRoleFn(it.role, false);
                        }
                    if (on != it.enabled)
                        {
                        it.enabled = on;
                        gDriver.menuEnable(tree, (i32)m, (i32)i, on ? (i32)1 : (i32)0);
                        }
                    }
                }
            }
        }

    // Reflect model state back into the live menu.  GEM redraws.  `ii` is the item's index in menu
    // `mi`'s own items; an item in a submenu is reached with setItemChecked and setItemEnabled.
    void setChecked(u16 mi, u16 ii, bool on)
        {
        UXMenu* m = (UXMenu* ?)menus.get(mi);
        self.setItemChecked((UXMenuItem* ?)m.items.get(ii), on);
        }
    void setEnabled(u16 mi, u16 ii, bool on)
        {
        UXMenu* m = (UXMenu* ?)menus.get(mi);
        self.setItemEnabled((UXMenuItem* ?)m.items.get(ii), on);
        }
    // The same for any item in the bar, a submenu's included.  A submenu's own item shows disabled while
    // none of its items is enabled, so its state is pushed again too.
    void setItemChecked(UXMenuItem* it, bool on)
        {
        if (it == (UXMenuItem*)0)
            {
            return;
            }
        it.checked = on;
        i32 t = (i32)0;
        i32 o = self.ordinalOf(it, &t);
        if (o >= (i32)0)
            {
            gDriver.menuCheck(tree, t, o, on ? (i32)1 : (i32)0);
            }
        }
    void setItemEnabled(UXMenuItem* it, bool on)
        {
        if (it == (UXMenuItem*)0)
            {
            return;
            }
        it.enabled = on;
        i32 t = (i32)0;
        i32 o = self.ordinalOf(it, &t);
        if (o < (i32)0)
            {
            return;
            }
        gDriver.menuEnable(tree, t, o, on ? (i32)1 : (i32)0);
        // the submenus holding it: each one's item is enabled while any of its own items is
        UXMenu* top = (UXMenu* ?)menus.get((u32)t);
        for (u32 j = (u32)0; j < top.flatItems.count(); j = j + (u32)1)
            {
            UXMenuItem* p = (UXMenuItem* ?)top.flatItems.get(j);
            if (p.sub != (UXMenu*)0)
                {
                gDriver.menuEnable(tree, t, (i32)j, p.enabled && p.sub.anyEnabled() ? (i32)1 : (i32)0);
                }
            }
        }
    // Where `it` is in what the backend was given: its menu's ordinal in *title, its own as the result
    // (-1 if it is not in the bar).
    i32 ordinalOf(UXMenuItem* it, i32* title)
        {
        for (u32 i = (u32)0; i < menus.count(); i = i + (u32)1)
            {
            i32 o = ((UXMenu* ?)menus.get(i)).flatIndexOf(it);
            if (o >= (i32)0)
                {
                *title = (i32)i;
                return o;
                }
            }
        return (i32)-1;
        }
    }
