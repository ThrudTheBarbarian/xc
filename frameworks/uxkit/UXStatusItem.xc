// UXStatusItem.xc — the app's item in the system's own corner: a menu-bar extra on macOS (NSStatusItem),
// a tray icon on Windows (Shell_NotifyIcon), and on the Linux desktop a StatusNotifierItem with its
// menu over DBusMenu on the session bus (KDE Plasma's tray, GNOME with the AppIndicator extension).  It
// is how an app that keeps running with no window open (UXApplication.setQuitsWhenLastWindowCloses(false))
// stays within reach: a picture, a count beside it, a tooltip, and a menu or a click.
//
//     UXStatusItem* s = UXStatusItem.make();
//     s.setImage(icon, true);                  // a template on macOS: drawn in the menu bar's colour
//     s.setCount(3);                           // "3" beside it (0 clears it)
//     s.setToolTip((u8*)"3 unread");
//     s.setMenu(menu);                         // shown on a click
//
// A secondary click (right-click, or Control-click on macOS) always shows the menu.  A primary click
// calls onClick if the app set one, else shows the menu; with neither, it tells the app as the Dock
// icon does (UXApplicationShouldReopenNotification), so the app shows its window again.
//
// On the Linux desktop the tray host draws the menu itself, from the item's DBusMenu: the item tells
// its driver whether a primary click is the menu's (a menu and no onClick; the host's ItemIsMenu) and
// pushes the menu as a flat list whenever it is set or the host asks for it again (it may have changed
// in place), and fires the item the host reports picked.  The count has no badge of its own there: it
// follows the tooltip in brackets, as on Windows, and the Title is the accessibility label (else the
// tooltip, else the count).
//
// Where the platform has no such corner (iOS, Android, the web), supported() is false, make() still
// returns an item, and every call on it does nothing.  On a Linux desktop with no session bus for the
// item to reach, supported() is true (the platform has the tray) but make() returns an item with no
// id, and every call on it does nothing.
#import "UXViewDriver.xc"
#import "UXImage.xc"
#import "UXMenu.xc"
#import "UXString.xc" // UXStr.keep / drop: the item's own copies of its words
#import "UXApplication.xc" // gApp: whether a window shows, for the reopen

Array* gUXStatusItems; // the live items, for the driver's clicks

class UXStatusItem : Object
    {
    i32 ident; // the driver's id; 0: none on this platform
    UXMenu* menu;
    callback onClick void(UXStatusItem* s);
    u8* ownBadge;
    u8* ownTip;
    u8* ownLabel;
    bool shown;

    // Whether this platform has status items.
    static bool supported(void)
        {
        callback f i32(void) = &gDriver.statusItemCreate;
        if (!f) // (a callback is never an operand of && here: wasm32 misreads one, #1123)
            {
            return false;
            }
        return gDriver != (UXViewDriver*)0;
        }
    // A new item, shown, with nothing in it yet.
    static UXStatusItem* make(void)
        {
        UXStatusItem* s = new UXStatusItem();
        s.shown = true;
        if (gDriver == (UXViewDriver*)0)
            {
            return s;
            }
        callback f i32(void) = &gDriver.statusItemCreate;
        if (f)
            {
            s.ident = f();
            }
        if (s.ident > (i32)0)
            {
            if (gUXStatusItems == (Array*)0)
                {
                gUXStatusItems = new Array();
                }
            gUXStatusItems.add(s);
            gUXStatusClickHook = &UXStatusItem.dispatch;
            gUXStatusMenuAskHook = &UXStatusItem.menuAsked;
            gUXStatusMenuPickHook = &UXStatusItem.menuPicked;
            gUXStatusIsMenuHook = &UXStatusItem.isMenu;
            }
        return s;
        }
    void dealloc(void)
        {
        UXStr.drop(ownBadge);
        UXStr.drop(ownTip);
        UXStr.drop(ownLabel);
        }

    // The picture: about 16 by 16 on macOS (18 at most), 16 by 16 on Windows (32 on a scaled display).
    // template: a shape in black and alpha that macOS draws in the menu bar's own colour, light or dark.
    void setImage(UXImage* im, bool template)
        {
        if (ident <= (i32)0 || im == (UXImage*)0 || im.px == (u32*)0)
            {
            return;
            }
        callback f void(i32 id, u32* px, i32 w, i32 h, i32 t) = &gDriver.statusItemImage;
        if (f)
            {
            f(ident, im.px, im.w, im.h, template ? (i32)1 : (i32)0);
            }
        }
    // Words beside the picture (macOS) or after the tooltip (Windows): a count, a state.  nil clears it.
    void setBadge(u8* text)
        {
        u8* old = ownBadge;
        ownBadge = UXStr.keep(text);
        if (ident > (i32)0)
            {
            callback f void(i32 id, u8* t) = &gDriver.statusItemTitle;
            if (f)
                {
                f(ident, ownBadge != (u8*)0 ? ownBadge : (u8*)"");
                }
            }
        UXStr.drop(old);
        }
    // A count as the badge; 0 clears it.
    void setCount(i32 n)
        {
        if (n <= (i32)0)
            {
            self.setBadge((u8*)0);
            return;
            }
        u8* s = UXStr.fromInt(n);
        self.setBadge(s); // its own copy
        UXStr.drop(s);
        }
    u8* badge(void)
        {
        return ownBadge;
        }
    void setToolTip(u8* tip)
        {
        u8* old = ownTip;
        ownTip = UXStr.keep(tip);
        if (ident > (i32)0)
            {
            callback f void(i32 id, u8* t) = &gDriver.statusItemToolTip;
            if (f)
                {
                f(ident, ownTip != (u8*)0 ? ownTip : (u8*)"");
                }
            }
        UXStr.drop(old);
        }
    // What a screen reader says for the item (on Windows, the tooltip when there is none).
    void setAccessibilityLabel(u8* label)
        {
        u8* old = ownLabel;
        ownLabel = UXStr.keep(label);
        if (ident > (i32)0)
            {
            callback f void(i32 id, u8* t) = &gDriver.statusItemAccessibilityLabel;
            if (f)
                {
                f(ident, ownLabel != (u8*)0 ? ownLabel : (u8*)"");
                }
            }
        UXStr.drop(old);
        }
    // The menu a click shows (see the top of this file for which click).  nil: none.
    void setMenu(UXMenu* m)
        {
        menu = m;
        if (ident > (i32)0)
            {
            self.pushMenu();
            }
        }
    // Push the menu as it is now to a driver whose tray draws it itself (Linux: DBusMenu): the items in
    // pre-order, each with its parent's index (-1: top level) and its flags (see statusItemMenuTree).
    void pushMenu(void)
        {
        callback f void(i32 id, pointer parents, pointer titles, pointer flags, i32 n) = &gDriver.statusItemMenuTree;
        if (!f)
            {
            return;
            }
        i32 n = (i32)0;
        if (menu != (UXMenu*)0)
            {
            n = self.countItems(menu.items);
            }
        if (n <= (i32)0)
            {
            f(ident, (pointer)0, (pointer)0, (pointer)0, (i32)0);
            return;
            }
        i32* parents = (i32*)malloc((u32)n * (u32)4);
        i32* flags = (i32*)malloc((u32)n * (u32)4);
        pointer tbuf = malloc((u32)n * (u32)sizeof(pointer)); // char*[]: pointer-width
        u8** titles = (u8**)tbuf;
        self.fillItems(menu.items, (i32)-1, (i32)0, parents, titles, flags);
        f(ident, (pointer)parents, (pointer)titles, (pointer)flags, n);
        free(parents);
        free(flags);
        free(tbuf);
        }
    i32 countItems(Array* items)
        {
        i32 n = (i32)items.count();
        i32 total = n;
        for (i32 i = (i32)0; i < n; i = i + (i32)1)
            {
            UXMenuItem* it = (UXMenuItem* ?)items.get((u32)i);
            if (it.sub != (UXMenu*)0)
                {
                total = total + self.countItems(it.sub.items);
                }
            }
        return total;
        }
    i32 fillItems(Array* items, i32 parent, i32 at, i32* parents, u8** titles, i32* flags)
        {
        i32 n = (i32)items.count();
        for (i32 i = (i32)0; i < n; i = i + (i32)1)
            {
            UXMenuItem* it = (UXMenuItem* ?)items.get((u32)i);
            i32 idx = at;
            i32 fl = (i32)0;
            parents[at] = parent;
            titles[at] = it.title != (u8*)0 ? it.title : (u8*)"";
            if (it.isSeparator)
                {
                fl = (i32)1;
                }
            else if (it.sub != (UXMenu*)0)
                {
                fl = (i32)16;
                if (!it.enabled || !it.sub.anyEnabled())
                    {
                    fl = fl | (i32)2;
                    }
                }
            else
                {
                if (!it.enabled)
                    {
                    fl = fl | (i32)2;
                    }
                if (it.checked)
                    {
                    fl = fl | (i32)(4 | 8);
                    }
                }
            flags[at] = fl;
            at = at + (i32)1;
            if (it.sub != (UXMenu*)0)
                {
                at = self.fillItems(it.sub.items, idx, at, parents, titles, flags);
                }
            }
        return at;
        }
    static UXStatusItem* byId(i32 id)
        {
        if (gUXStatusItems == (Array*)0)
            {
            return (UXStatusItem*)0;
            }
        for (u32 i = (u32)0; i < gUXStatusItems.count(); i = i + (u32)1)
            {
            UXStatusItem* s = (UXStatusItem* ?)gUXStatusItems.get(i);
            if (s != (UXStatusItem*)0 && s.ident == id)
                {
                return s;
                }
            }
        return (UXStatusItem*)0;
        }
    // The driver asks for the menu again (the Linux tray's host is about to show it, or reads its layout):
    // push it as the UXMenu is now, so changes made to its items in place show.
    static void menuAsked(i32 id)
        {
        UXStatusItem* s = UXStatusItem.byId(id);
        if (s != (UXStatusItem*)0)
            {
            s.pushMenu();
            }
        }
    // The host picked the menu item at `index` in the flat list last pushed: fire it.
    static void menuPicked(i32 id, i32 index)
        {
        UXStatusItem* s = UXStatusItem.byId(id);
        if (s == (UXStatusItem*)0 || s.menu == (UXMenu*)0 || index < (i32)0)
            {
            return;
            }
        i32 at = (i32)0;
        UXMenuItem* it = UXStatusItem.itemAt(s.menu.items, &at, index);
        if (it == (UXMenuItem*)0 || it.isSeparator || it.sub != (UXMenu*)0 || !it.enabled)
            {
            return;
            }
        it.fire();
        }
    static UXMenuItem* itemAt(Array* items, i32* at, i32 target)
        {
        i32 n = (i32)items.count();
        for (i32 i = (i32)0; i < n; i = i + (i32)1)
            {
            UXMenuItem* it = (UXMenuItem* ?)items.get((u32)i);
            i32 idx = *at;
            *at = *at + (i32)1;
            if (idx == target)
                {
                return it;
                }
            if (it.sub != (UXMenu*)0)
                {
                UXMenuItem* r = UXStatusItem.itemAt(it.sub.items, at, target);
                if (r != (UXMenuItem*)0)
                    {
                    return r;
                    }
                }
            }
        return (UXMenuItem*)0;
        }
    // Whether a primary click shows the menu itself (the Linux tray's ItemIsMenu): a menu, and no onClick.
    static i32 isMenu(i32 id)
        {
        UXStatusItem* s = UXStatusItem.byId(id);
        if (s == (UXStatusItem*)0 || s.onClick)
            {
            return (i32)0;
            }
        if (s.menu == (UXMenu*)0 || s.menu.items.count() == (u32)0)
            {
            return (i32)0;
            }
        return (i32)1;
        }
    void show(void)
        {
        self.setShown(true);
        }
    void hide(void)
        {
        self.setShown(false);
        }
    bool isShown(void)
        {
        return shown && ident > (i32)0;
        }
    void setShown(bool on)
        {
        shown = on;
        if (ident > (i32)0)
            {
            callback f void(i32 id, i32 v) = &gDriver.statusItemVisible;
            if (f)
                {
                f(ident, on ? (i32)1 : (i32)0);
                }
            }
        }
    // Take the item away for good.
    void remove(void)
        {
        if (ident <= (i32)0)
            {
            return;
            }
        callback f void(i32 id) = &gDriver.statusItemRemove;
        if (f)
            {
            f(ident);
            }
        if (gUXStatusItems != (Array*)0)
            {
            for (u32 i = (u32)0; i < gUXStatusItems.count(); i = i + (u32)1)
                {
                if ((UXStatusItem* ?)gUXStatusItems.get(i) == self)
                    {
                    gUXStatusItems.removeAt(i);
                    break;
                    }
                }
            }
        ident = (i32)0;
        shown = false;
        }

    // Show the menu at the item; true when an item was picked (and fired).
    bool showMenu(void)
        {
        if (ident <= (i32)0 || menu == (UXMenu*)0)
            {
            return false;
            }
        callback f i32(i32 id, pointer titles, pointer flags, i32 n) = &gDriver.statusItemMenu;
        if (!f)
            {
            return false;
            }
        i32 n = (i32)menu.items.count();
        if (n == (i32)0)
            {
            return false;
            }
        pointer tbuf = malloc((u32)n * (u32)sizeof(pointer)); // char*[]: pointer-width
        u8** titles = (u8**)tbuf;
        i32* flags = new i32[(u32)n];
        for (i32 i = (i32)0; i < n; i = i + (i32)1)
            {
            UXMenuItem* it = (UXMenuItem* ?)menu.items.get((u32)i);
            titles[i] = it.title != (u8*)0 ? it.title : (u8*)"";
            flags[i] = (it.isSeparator ? (i32)1 : (i32)0) | (it.enabled ? (i32)0 : (i32)2);
            }
        i32 pick = f(ident, tbuf, (pointer)flags, n);
        free(tbuf);
        if (pick < (i32)0 || pick >= n)
            {
            return false;
            }
        UXMenuItem* chosen = (UXMenuItem* ?)menu.items.get((u32)pick);
        if (chosen.isSeparator || !chosen.enabled)
            {
            return false;
            }
        chosen.fire();
        return true;
        }
    // A click on the item: 0 the primary button, 1 the secondary.
    void clicked(i32 button)
        {
        if (button != (i32)0 && menu != (UXMenu*)0)
            {
            self.showMenu();
            return;
            }
        if (onClick)
            {
            onClick(self);
            return;
            }
        if (menu != (UXMenu*)0)
            {
            self.showMenu();
            return;
            }
        // neither: the app's window back, as the Dock icon asks for it
        bool visible = gApp != (UXApplication*)0 && gApp.windows != (Array<UXWindow>*)0 && gApp.windows.count() > (u16)0;
        uxAppReopened(visible ? (i32)1 : (i32)0);
        }
    // The driver's click, to the item with that id.
    static void dispatch(i32 id, i32 button)
        {
        if (gUXStatusItems == (Array*)0)
            {
            return;
            }
        for (u32 i = (u32)0; i < gUXStatusItems.count(); i = i + (u32)1)
            {
            UXStatusItem* s = (UXStatusItem* ?)gUXStatusItems.get(i);
            if (s != (UXStatusItem*)0 && s.ident == id)
                {
                s.clicked(button);
                return;
                }
            }
        }
    }
