// UXStatusItem.xc — the app's item in the system's own corner: a menu-bar extra on macOS (NSStatusItem)
// and a tray icon on Windows (Shell_NotifyIcon).  It is how an app that keeps running with no window
// open (UXApplication.setQuitsWhenLastWindowCloses(false)) stays within reach: a picture, a count beside
// it, a tooltip, and a menu or a click.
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
// Where the platform has no such corner (iOS, Android, the web, and GTK: GTK 4 has no tray, and a
// StatusNotifierItem's menu needs the DBusMenu protocol besides) supported() is false, make() still
// returns an item, and every call on it does nothing.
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
