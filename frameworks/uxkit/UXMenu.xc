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
#import "Array.xc"

class UXMenuItem : Object
    {
    u8* ownTitle; // the copy of title this object keeps (freed with it)
    u8* ownName; // the copy of name this object keeps (freed with it)
    u8* ownRole; // the copy of role this object keeps (freed with it)
    void dealloc(void)
        {
        UXStr.drop(ownTitle);
        UXStr.drop(ownName);
        UXStr.drop(ownRole);
        }
    u8* title;
    u8* name;      // the action this item carries, by name (the loader's; "" = none)
    bool isSeparator;
    bool enabled;
    bool checked;
    u8 key;        // the shortcut's key, an uppercase letter or a punctuation mark; 0 = none
    bool keyShift; // the shortcut also needs Shift
    callback action void(UXMenuItem* sender); // a menu never owns its controller
    u8* role;      // the platform's own item this one is ("quit", "copy"...; "" = none): see setRole

    void init(void)
        {
        title = "";
        name = (u8*)"";
        isSeparator = false;
        enabled = true;
        checked = false;
        key = (u8)0;
        keyShift = false;
        action = (callback void(UXMenuItem * sender))0;
        role = (u8*)"";
        }

    // Makes this the platform's own item of a kind, where the platform has one (AppKit): the
    // application menu's "about", "hide", "hideOthers", "showAll" and "quit"; the Window menu's
    // "minimize", "zoom" and "front" (Bring All to Front); the Edit menu's "undo", "redo", "cut",
    // "copy", "paste" and "selectAll", which go to whatever has the focus (a text field, a text view).
    // There the system carries the item out, and the item's action is not called; an item with no
    // shortcut gets the standard one (Command-Q for quit, Command-C for copy...).  Elsewhere the item is
    // an ordinary one and its action fires.  Returns the item.
    UXMenuItem* setRole(u8* r)
        {
        ownRole = UXStr.keep(r); // the previous copy is not freed: a menu built from it may hold it
        role = r != (u8*)0 ? ownRole : (u8*)"";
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
        key = k >= (u8)'a' && k <= (u8)'z' ? (u8)(k - (u8)32) : k;
        keyShift = shift;
        return self;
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
        if (action)
            {
            action(self);
            }
        }

    // The string GEM wants, with its marker byte:
    //   "-"        a separator
    //   \x01 s     pre-ticked
    //   \x02 s     greyed + non-selectable
    //   s \t [+] k  a shortcut, after the title (see setShortcut)
    u8* encoded(void)
        {
        if (isSeparator)
            {
            return "-";
            }
        if (enabled && !checked && key == (u8)0)
            {
            return title;
            }
        u16 n = (u16)0;
        while (title[n] != (u8)0)
            {
            n = n + (u16)1;
            }
        u8* b = (u8*)malloc((u32)n + (u32)6);
        u16 at = (u16)0;
        if (!enabled || checked)
            {
            b[0] = checked ? (u8)1 : (u8)2; // MENU_CHECK / MENU_DISABLE
            at = (u16)1;
            }
        for (u16 i = (u16)0; i < n; i++)
            {
            b[at] = title[i];
            at = at + (u16)1;
            }
        // the shortcut: a tab, "+" for Shift, then the key (UXMenuKey reads it back)
        if (key != (u8)0)
            {
            b[at] = (u8)9;
            at = at + (u16)1;
            if (keyShift)
                {
                b[at] = (u8)'+';
                at = at + (u16)1;
                }
            b[at] = key;
            at = at + (u16)1;
            }
        b[at] = (u8)0;
        return b;
        }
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

    void init(void)
        {
        title = "";
        items = new Array();
        role = (u8*)"";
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
        i32 n = (i32)items.count();
        if (n == (i32)0)
            {
            return false;
            }
        if (!f)
            {
            return self.popUpLater(window, x, y);
            }
        pointer tbuf = malloc((u32)n * (u32)sizeof(pointer)); // char*[]: pointer-width
        u8** titles = (u8**)tbuf;
        i32* flags = new i32[(u32)n];
        for (i32 i = (i32)0; i < n; i = i + (i32)1)
            {
            UXMenuItem* it = (UXMenuItem* ?)items.get((u32)i);
            titles[i] = it.title;
            flags[i] = (it.isSeparator ? (i32)1 : (i32)0) | (it.enabled ? (i32)0 : (i32)2);
            }
        i32 pick = f(window, tbuf, (pointer)flags, n, x, y);
        free(tbuf);
        if (pick < (i32)0 || pick >= n)
            {
            return false;
            }
        UXMenuItem* chosen = (UXMenuItem* ?)items.get((u32)pick);
        if (chosen.isSeparator || !chosen.enabled)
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
        i32 n = (i32)items.count();
        if (!g || n == (i32)0)
            {
            return false;
            }
        pointer tbuf = malloc((u32)n * (u32)sizeof(pointer));
        u8** titles = (u8**)tbuf;
        i32* flags = new i32[(u32)n];
        for (i32 i = (i32)0; i < n; i = i + (i32)1)
            {
            UXMenuItem* it = (UXMenuItem* ?)items.get((u32)i);
            titles[i] = it.title;
            flags[i] = (it.isSeparator ? (i32)1 : (i32)0) | (it.enabled ? (i32)0 : (i32)2);
            }
        gUXMenuShown = self;
        g(window, tbuf, (pointer)flags, n, x, y);
        free(tbuf);
        return true;
        }
    // The pick of the menu shown last with popUpLater: fire it (-1: dismissed).
    void picked(i32 pick)
        {
        if (pick < (i32)0 || pick >= (i32)items.count())
            {
            return;
            }
        UXMenuItem* chosen = (UXMenuItem* ?)items.get((u32)pick);
        if (!chosen.isSeparator && chosen.enabled)
            {
            chosen.fire();
            }
        }
    }
// The menu a driver is showing for a pick that comes later (UXMenu.popUpLater), and the driver's way back.
UXMenu* gUXMenuShown;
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

    void init(void)
        {
        menus = new Array();
        tree = (pointer)0;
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
        u16 n = menus.count();
        if (n == (u16)0)
            {
            return;
            }

        // UXMenuDef[] = { const char *title; const char **items; int nitems } — neutral, and
        // laid out to match GEM's menu_def so the GEM driver reads it directly.
        pointer defs = malloc((u32)n * (u32)sizeof(UXMenuDef));
        UXMenuDef* d = (UXMenuDef*)defs;

        for (u16 i = (u16)0; i < n; i++)
            {
            UXMenu* m = (UXMenu* ?)menus.get(i);
            u16 ni = m.items.count();
            pointer strs = malloc((u32)ni * (u32)sizeof(pointer)); // char*[] — pointer-width, NOT 4
                                                                   // (a 4 here is a 2x heap overflow
                                                                   // on 64-bit: corrupts adjacent heap)
            u8** sv = (u8**)strs;
            for (u16 j = (u16)0; j < ni; j++)
                {
                UXMenuItem* it = (UXMenuItem* ?)m.items.get(j);
                sv[j] = it.encoded();
                }
            d[i].title = m.title;
            d[i].items = (u8**)strs;
            d[i].nitems = (i32)ni;
            }

        tree = gDriver.menuBuild((pointer)defs, (i32)n, screenW);
        // the roles, where the backend has the platform's own items (before the bar is shown: AppKit
        // adds its standard Edit menu then, unless the app made one)
        callback role void(pointer menu, i32 titleOrd, i32 itemOrd, u8* role) = &gDriver.menuRole;
        if (role)
            {
            for (u16 i = (u16)0; i < n; i++)
                {
                UXMenu* m = (UXMenu* ?)menus.get(i);
                if (m.role[0] != (u8)0 && role)
                    {
                    role(tree, (i32)i, (i32)-1, m.role);
                    }
                for (u16 j = (u16)0; j < m.items.count(); j++)
                    {
                    UXMenuItem* it = (UXMenuItem* ?)m.items.get(j);
                    if (it.role[0] != (u8)0 && !it.isSeparator && role)
                        {
                        role(tree, (i32)i, (i32)j, it.role);
                        }
                    }
                }
            }
        gDriver.menuShow(tree, (i32)1);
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

        UXMenu* m = (UXMenu* ?)menus.get((u16)t);
        if (i >= (i32)m.items.count())
            {
            return;
            }
        UXMenuItem* it = (UXMenuItem* ?)m.items.get((u16)i);
        it.fire();
        }

    // A key press, offered to the menus before the key window gets it: true if it was an item's
    // shortcut, which then fired.  The command key (gUXCommandModifier: Command on Apple's
    // platforms, Control elsewhere) is in ev.modifiers, and the key may arrive as a control code
    // (Control-Z is $1A); Shift is in ev.modifiers.  A backend whose native menus handle their
    // shortcuts (AppKit, GTK, the web page) consumes the key before it gets here.
    bool performShortcut(UXEvent* ev)
        {
        u8 c = (u8)((i32)ev.key & (i32)UX_KEY_ASCII);
        if ((ev.modifiers & gUXCommandModifier) == (u16)0)
            {
            return false;
            }
        if (c >= (u8)1 && c <= (u8)26)
            {
            c = (u8)(c + (u8)64);
            }
        else if (c >= (u8)'a' && c <= (u8)'z')
            {
            c = (u8)(c - (u8)32);
            }
        bool shift = ((i32)ev.modifiers & (i32)UX_MOD_SHIFT) != (i32)0;
        for (u16 m = (u16)0; m < menus.count(); m++)
            {
            UXMenu* mn = (UXMenu* ?)menus.get(m);
            for (u16 i = (u16)0; i < mn.items.count(); i++)
                {
                UXMenuItem* it = (UXMenuItem* ?)mn.items.get(i);
                if (it.key != (u8)0 && it.key == c && it.keyShift == shift && !it.isSeparator && uxIsEditRole(it.role))
                    {
                    // an Edit shortcut: to whatever has the keyboard; untaken, the key goes on to it as a
                    // key (a native field copies, a view's keyDown sees it), never to both
                    if (gUXEditRoleFn && gUXEditRoleFn(it.role, true))
                        {
                        return true;
                        }
                    if (it.action && it.enabled)
                        {
                        it.action(it);
                        return true;
                        }
                    return false;
                    }
                if (it.key != (u8)0 && it.key == c && it.keyShift == shift && it.enabled && !it.isSeparator)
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
        for (u16 m = (u16)0; m < menus.count(); m++)
            {
            UXMenu* mn = (UXMenu* ?)menus.get(m);
            for (u16 i = (u16)0; i < mn.items.count(); i++)
                {
                UXMenuItem* it = (UXMenuItem* ?)mn.items.get(i);
                if (!it.isSeparator && uxIsEditRole(it.role) && !it.action)
                    {
                    bool on = gUXEditRoleFn(it.role, false);
                    if (on != it.enabled)
                        {
                        self.setEnabled(m, i, on);
                        }
                    }
                }
            }
        }

    // Reflect model state back into the live menu.  GEM redraws.
    void setChecked(u16 mi, u16 ii, bool on)
        {
        UXMenu* m = (UXMenu* ?)menus.get(mi);
        UXMenuItem* it = (UXMenuItem* ?)m.items.get(ii);
        it.checked = on;
        gDriver.menuCheck(tree, (i32)mi, (i32)ii, on ? (i32)1 : (i32)0);
        }
    void setEnabled(u16 mi, u16 ii, bool on)
        {
        UXMenu* m = (UXMenu* ?)menus.get(mi);
        UXMenuItem* it = (UXMenuItem* ?)m.items.get(ii);
        it.enabled = on;
        gDriver.menuEnable(tree, (i32)mi, (i32)ii, on ? (i32)1 : (i32)0);
        }
    }
