// UXToolbar.xc — a toolbar of items (NSToolbar in shape): icons + text, flexible spaces, overflow.
//
// Items lay out left-to-right.  FLEXIBLE-SPACE items absorb the leftover width (so a button group can
// be pushed to the right, or centred between two flexible spaces).  When the fixed items exceed the
// width, the trailing ones spill into an OVERFLOW set (a real toolbar shows them under a chevron).
// The layout and hit-testing are pure geometry — unit-tested without a window; drawing rides the
// UXControl seam.
#import "UXView.xc"
#import "UXControl.xc"
#import "UXGraphics.xc"
#import "UXGeometry.xc"
#import "UXEvent.xc"
#import "Array.xc"
#import "UXIcon.xc"
#import "UXImage.xc"
#import "UXString.xc"
#import "UXViewDriver.xc"
#import "UXApplication.xc" // gApp: the window a hosted search field takes the keyboard in

#define UXTB_ITEM 0
#define UXTB_SPACE 1 // a fixed gap
#define UXTB_FLEX 2  // a flexible gap that absorbs leftover width
#define UXTB_SEP 3   // a separator line
#define UXTB_SEARCH 4 // a search field (addSearchField)

class UXToolbarItem : Object
    {
    u8* ownIdent; // the copy of ident this object keeps (freed with it)
    u8* ownLabel; // the copy of label this object keeps (freed with it)
    u8* ownIcon; // the copy of icon this object keeps (freed with it)
    u8* ownPlaceholder; // the copy of placeholder this object keeps (freed with it)
    void dealloc(void)
        {
        UXStr.drop(ownIdent);
        UXStr.drop(ownLabel);
        UXStr.drop(ownIcon);
        UXStr.drop(ownPlaceholder);
        }
    i32 type;
    u8* ident;
    u8* label;
    u8* icon;       // a UXIcon name, or "" for none
    UXImage* image; // the app's own picture, which wins over the icon
    i32 tag;
    i16 natWidth; // natural (fixed) width
    i16 x;
    i16 w;        // laid-out
    bool visible; // false when it overflows
    u8* placeholder;    // a search field's prompt
    UXTextField* field; // a search field the toolbar hosts (where the backend has no native one)
    u8* text;           // a native search field's text, as last reported
    void init(void)
        {
        placeholder = (u8*)"";
        field = (UXTextField*)0;
        text = (u8*)"";
        type = (i32)UXTB_ITEM;
        ident = (u8*)"";
        label = (u8*)"";
        icon = (u8*)"";
        image = (UXImage*)0;
        tag = (i32)0;
        natWidth = (i16)48;
        x = (i16)0;
        w = (i16)0;
        visible = true;
        }
    }

    class UXToolbar : UXControl
    {
    Array<UXToolbarItem>* items;
    i16 inset;
    i16 spacing;
    i16 fixedSpaceWidth;
    i32 selectedIndex;
    i32 overflowCount; // how many items overflowed at the last layout
    callback onSearchChange void(UXToolbar* sender, i32 tag); // a search field's text changed
    callback onSearchSubmit void(UXToolbar* sender, i32 tag); // Return in a search field
    i32 searchWin;  // where the driver's native toolbar lives, for setSearchText
    i32 searchNode;
    bool selectable;      // the items are tabs: one is selected, and stays so (setSelectable)
    bool preferenceStyle; // a settings window's row of panes: icons over labels, centred (setPreferenceStyle)

    void init(void)
        {
        super.init();
        items = new Array();
        inset = (i16)8;
        spacing = (i16)6;
        fixedSpaceWidth = (i16)16;
        selectedIndex = (i32)-1;
        overflowCount = (i32)0;
        onSearchChange = (callback void(UXToolbar * sender, i32 tag))0;
        onSearchSubmit = (callback void(UXToolbar * sender, i32 tag))0;
        searchWin = (i32)-1;
        searchNode = (i32)-1;
        selectable = false;
        preferenceStyle = false;
        }
    // The items act as tabs (a settings window's panes): the one clicked is selected and shown so, and
    // the toolbar's action fires with it as before.  On AppKit the native toolbar draws the selection.
    void setSelectable(bool on)
        {
        selectable = on;
        self.setNeedsDisplay();
        }
    // A settings window's toolbar: icons over labels, centred, the platform's own preference look (on
    // AppKit NSWindowToolbarStylePreference; set it before the window is first shown).
    void setPreferenceStyle(bool on)
        {
        preferenceStyle = on;
        self.setNeedsDisplay();
        }
    // Select the item with this tag (a selectable toolbar's pane), without firing the action.
    void setSelectedItem(i32 tag)
        {
        for (i32 i = (i32)0; i < self.count(); i = i + (i32)1)
            {
            if (self.itemAt(i).tag == tag)
                {
                selectedIndex = i;
                self.setNeedsDisplay();
                return;
                }
            }
        }
    // The selected item's tag, or -1.
    i32 selectedItem(void)
        {
        return selectedIndex >= (i32)0 && selectedIndex < self.count() ? self.itemAt(selectedIndex).tag : (i32)-1;
        }
    i32 nativeSelectable(void)
        {
        return selectable ? (i32)1 : (i32)0;
        }
    i32 nativePreference(void)
        {
        return preferenceStyle ? (i32)1 : (i32)0;
        }
    i32 nativeSelectedTag(void)
        {
        return selectable ? self.selectedItem() : (i32)-1;
        }
    // native NSToolbar (window chrome); drawRect is the GEM/Win32 fallback
    UXKind kind(void)
        {
        return UXKindToolbar;
        }
    static i32 tbSlen(u8* s)
        {
        i32 n = (i32)0;
        while (s[n] != (u8)0)
            {
            n = n + (i32)1;
            }
        return n;
        }

    void attachTo(UXViewTree* t, UXRect frame)
        {
        super.attachTo(t, frame);
        t.setPeerOf(index, (pointer)self);
        self.ensureSearchFields();
        }

    // ---- native-control bridge (the driver builds an NSToolbar from these) ---------------------
    i32 nativeItemCount(void)
        {
        return self.count();
        }
    // UXTB_ITEM / SPACE / FLEX / SEP
    i32 nativeItemType(i32 i)
        {
        return self.itemAt(i).type;
        }
    u8* nativeItemLabel(i32 i)
        {
        return self.itemAt(i).label;
        }
    // Win32 maps this to a standard toolbar icon
    u8* nativeItemIdent(i32 i)
        {
        return self.itemAt(i).ident;
        }
    i32 nativeItemTag(i32 i)
        {
        return self.itemAt(i).tag;
        }
    // the item's UXIcon name ("" for none), which the driver maps to the platform's own icon
    u8* nativeItemIcon(i32 i)
        {
        return self.itemAt(i).icon;
        }
    // the item's own picture, or null
    UXImage* nativeItemImage(i32 i)
        {
        return self.itemAt(i).image;
        }
    // a search field's prompt
    u8* nativeItemPlaceholder(i32 i)
        {
        return self.itemAt(i).placeholder;
        }
    i16 nativeItemWidth(i32 i)
        {
        return self.itemAt(i).natWidth;
        }
    // The driver's native toolbar holds the search fields, at this window and node.
    void nativeAttachSearch(i32 handle, i32 node)
        {
        searchWin = handle;
        searchNode = node;
        }
    // The user edited a native search field, or pressed Return in it.
    void nativeSearchChanged(i32 tag, u8* t)
        {
        UXToolbarItem* it = self.searchItem(tag);
        if (it == (UXToolbarItem*)0)
            {
            return;
            }
        it.text = UXStr.dup(t != (u8*)0 ? t : (u8*)"");
        if (onSearchChange != (callback void(UXToolbar * sender, i32 tag))0)
            {
            onSearchChange(self, tag);
            }
        }
    void nativeSearchSubmitted(i32 tag)
        {
        if (self.searchItem(tag) != (UXToolbarItem*)0 && onSearchSubmit != (callback void(UXToolbar * sender, i32 tag))0)
            {
            onSearchSubmit(self, tag);
            }
        }
    // A native toolbar item with this tag was clicked: record it as the selection (the driver fires).
    void applyNativeItemClick(i32 tag)
        {
        for (i32 i = (i32)0; i < self.count(); i = i + (i32)1)
            {
            if (self.itemAt(i).tag == tag)
                {
                selectedIndex = i;
                return;
                }
            }
        }

    // ---- model ---------------------------------------------------------------
    void addItem(u8* ident, u8* label, i32 tag, i16 width)
        {
        UXToolbarItem* it = new UXToolbarItem();
        it.type = (i32)UXTB_ITEM;
        it.ownIdent = UXStr.keep(ident);
        it.ident = it.ownIdent;
        it.ownLabel = UXStr.keep(label);
        it.label = it.ownLabel;
        it.tag = tag;
        it.natWidth = width;
        items.add(it);
        }
    // The icon for the item with this tag: a UXIcon name ("new", "delete", "play", ...), shown as
    // the platform's own icon for it.  An item with no icon shows its label alone.
    void setItemIcon(i32 tag, u8* name)
        {
        for (i32 i = (i32)0; i < self.count(); i = i + (i32)1)
            {
            if (self.itemAt(i).tag == tag)
                {
                UXToolbarItem* ti = self.itemAt(i);
                ti.ownIcon = UXStr.keep(name); // the previous copy is not freed: a native item may hold it
                ti.icon = ti.ownIcon;
                }
            }
        self.setNeedsDisplay();
        }
    // A picture of the app's own for the item with this tag; it wins over a UXIcon name.
    void setItemImage(i32 tag, UXImage* img)
        {
        for (i32 i = (i32)0; i < self.count(); i = i + (i32)1)
            {
            if (self.itemAt(i).tag == tag)
                {
                self.itemAt(i).image = img;
                }
            }
        self.setNeedsDisplay();
        }
    // A search field (NSSearchToolbarItem in shape): the platform's own search control in the
    // toolbar where there is one, else a text field the toolbar hosts.  Its text is searchText(tag);
    // setOnSearchChange hears each edit and setOnSearchSubmit hears Return.
    void addSearchField(u8* ident, u8* placeholder, i32 tag, i16 width)
        {
        UXToolbarItem* it = new UXToolbarItem();
        it.type = (i32)UXTB_SEARCH;
        it.ownIdent = UXStr.keep(ident);
        it.ident = it.ownIdent;
        it.ownPlaceholder = UXStr.keep(placeholder);
        it.placeholder = placeholder != (u8*)0 ? it.ownPlaceholder : (u8*)"";
        it.tag = tag;
        it.natWidth = width;
        items.add(it);
        self.ensureSearchFields();
        }
    void setOnSearchChange(callback c void(UXToolbar* sender, i32 tag))
        {
        onSearchChange = c;
        }
    void setOnSearchSubmit(callback c void(UXToolbar* sender, i32 tag))
        {
        onSearchSubmit = c;
        }
    UXToolbarItem* searchItem(i32 tag)
        {
        for (i32 i = (i32)0; i < self.count(); i = i + (i32)1)
            {
            UXToolbarItem* it = self.itemAt(i);
            if (it.type == (i32)UXTB_SEARCH && it.tag == tag)
                {
                return it;
                }
            }
        return (UXToolbarItem*)0;
        }
    u8* searchText(i32 tag)
        {
        UXToolbarItem* it = self.searchItem(tag);
        if (it == (UXToolbarItem*)0)
            {
            return (u8*)"";
            }
        return it.field != (UXTextField*)0 ? it.field.text() : it.text;
        }
    void setSearchText(i32 tag, u8* t)
        {
        UXToolbarItem* it = self.searchItem(tag);
        if (it == (UXToolbarItem*)0)
            {
            return;
            }
        u8* v = t != (u8*)0 ? t : (u8*)"";
        if (it.field != (UXTextField*)0)
            {
            it.field.setText(v);
            return;
            }
        it.text = UXStr.dup(v);
        callback f void(i32 handle, i32 node, i32 tag, u8 * text) = &gDriver.toolbarSearchSetText;
        if (f) // (nested: a callback is never an operand of && here, wasm32 misreads one, #1123)
            {
            if (searchWin >= (i32)0)
                {
                f(searchWin, searchNode, tag, v);
                }
            }
        }
    // Put the keyboard in the search field with this tag, its text selected so typing replaces it, as
    // Command-F and "/" do in a mail app: the platform's own search control where the toolbar has one,
    // else the field the toolbar hosts.  True if a field took the keyboard.
    bool focusSearchField(i32 tag)
        {
        UXToolbarItem* it = self.searchItem(tag);
        if (it == (UXToolbarItem*)0)
            {
            return false;
            }
        if (it.field != (UXTextField*)0)
            {
            UXWindow* w = self.window();
            if (w == (UXWindow*)0 || it.field.isHidden())
                {
                return false;
                }
            if (!w.isVisible())
                {
                w.show();
                }
            w.makeFirstResponder((UXResponder*)it.field);
            it.field.setSelection((i32)0, (i32)$7FFFFFFF);
            return w.firstResponder == (UXResponder*)it.field;
            }
        callback f i32(i32 handle, i32 node, i32 tag) = &gDriver.toolbarSearchFocus;
        if (!f) // (a callback is never an operand of && here: wasm32 misreads one, #1123)
            {
            return false;
            }
        if (searchWin < (i32)0)
            {
            return false;
            }
        return f(searchWin, searchNode, tag) != (i32)0;
        }
    // Whether the search field with this tag has the keyboard.
    bool searchFieldHasFocus(i32 tag)
        {
        UXToolbarItem* it = self.searchItem(tag);
        if (it == (UXToolbarItem*)0)
            {
            return false;
            }
        if (it.field != (UXTextField*)0)
            {
            UXWindow* w = self.window();
            return w != (UXWindow*)0 && w.firstResponder == (UXResponder*)it.field;
            }
        callback f i32(i32 handle, i32 node, i32 tag) = &gDriver.toolbarSearchHasFocus;
        if (!f) // (as above)
            {
            return false;
            }
        if (searchWin < (i32)0)
            {
            return false;
            }
        return f(searchWin, searchNode, tag) != (i32)0;
        }
    UXWindow* window(void)
        {
        if (owner == (UXViewTree*)0 || owner.winHandle == (i32)0 || gApp == (UXApplication*)0)
            {
            return (UXWindow*)0;
            }
        return gApp.windowWithHandle(owner.winHandle);
        }
    // Where the backend has no native search control, each search item hosts a UXTextField; it can
    // only be added once the toolbar is in a tree.
    bool searchIsNative(void)
        {
        callback f i32(void) = &gDriver.nativeToolbarSearch;
        if (!f) // (a callback is never an operand of && here: wasm32 misreads one, #1123)
            {
            return false;
            }
        return f() != (i32)0;
        }
    void ensureSearchFields(void)
        {
        if (owner == (UXViewTree*)0 || self.searchIsNative())
            {
            return;
            }
        for (i32 i = (i32)0; i < self.count(); i = i + (i32)1)
            {
            UXToolbarItem* it = self.itemAt(i);
            if (it.type == (i32)UXTB_SEARCH && it.field == (UXTextField*)0)
                {
                UXTextField* f = new UXTextField();
                f.setPlaceholder(it.placeholder);
                f.setText(it.text);
                f.setOnChange(&self.hostedChanged);
                f.setOnSubmit(&self.hostedSubmitted);
                it.field = f;
                self.addSubview(f, UXGeom.make((i16)0, (i16)4, it.natWidth, (i16)22));
                }
            }
        self.placeSearchFields(self.bounds().w);
        }
    void hostedChanged(UXTextField* f)
        {
        i32 tag = self.tagOfField(f);
        if (tag != (i32)-1 && onSearchChange != (callback void(UXToolbar * sender, i32 tag))0)
            {
            onSearchChange(self, tag);
            }
        }
    void hostedSubmitted(UXTextField* f)
        {
        i32 tag = self.tagOfField(f);
        if (tag != (i32)-1 && onSearchSubmit != (callback void(UXToolbar * sender, i32 tag))0)
            {
            onSearchSubmit(self, tag);
            }
        }
    i32 tagOfField(UXTextField* f)
        {
        for (i32 i = (i32)0; i < self.count(); i = i + (i32)1)
            {
            if (self.itemAt(i).field == f)
                {
                return self.itemAt(i).tag;
                }
            }
        return (i32)-1;
        }
    // The hosted fields follow the layout: placed over their items, hidden when they overflow.
    void placeSearchFields(i16 width)
        {
        if (owner == (UXViewTree*)0 || width <= (i16)0)
            {
            return;
            }
        self.layout(width);
        i16 h = self.bounds().h;
        for (i32 i = (i32)0; i < self.count(); i = i + (i32)1)
            {
            UXToolbarItem* it = self.itemAt(i);
            if (it.field != (UXTextField*)0)
                {
                i16 fh = (i16)22;
                owner.setFrameOf(it.field.index, UXGeom.make(it.x, (i16)(((i32)h - (i32)fh) / (i32)2), it.w, fh));
                it.field.setHidden(!it.visible);
                }
            }
        }
    void addFlexibleSpace(void)
        {
        UXToolbarItem* it = new UXToolbarItem();
        it.type = (i32)UXTB_FLEX;
        it.natWidth = (i16)0;
        items.add(it);
        }
    void addSpace(void)
        {
        UXToolbarItem* it = new UXToolbarItem();
        it.type = (i32)UXTB_SPACE;
        it.natWidth = fixedSpaceWidth;
        items.add(it);
        }
    void addSeparator(void)
        {
        UXToolbarItem* it = new UXToolbarItem();
        it.type = (i32)UXTB_SEP;
        it.natWidth = (i16)2;
        items.add(it);
        }
    void clear(void)
        {
        items.removeAll();
        selectedIndex = (i32)-1;
        }
    i32 count(void)
        {
        return (i32)items.count();
        }
    UXToolbarItem* itemAt(i32 i)
        { return (UXToolbarItem* ?)items.get((u16)i);
        }
    i32 selection(void)
        {
        return selectedIndex;
        }
    i32 overflow(void)
        {
        return overflowCount;
        }

    // ---- layout --------------------------------------------------------------
    void layout(i16 width)
        {
        i32 n = self.count();
        overflowCount = (i32)0;
        if (n == (i32)0)
            {
            return;
            }

        // pass 1: total fixed width (everything except flexible spaces) + flexible count + gaps
        i32 fixedTotal = (i32)0;
        i32 flexCount = (i32)0;
        i32 gaps = (i32)0;
        for (i32 i = (i32)0; i < n; i = i + (i32)1)
            {
            UXToolbarItem* it = self.itemAt(i);
            if (it.type == (i32)UXTB_FLEX)
                {
                flexCount = flexCount + (i32)1;
                }
            else
                {
                fixedTotal = fixedTotal + (i32)it.natWidth;
                }
            if (i < n - (i32)1)
                {
                gaps = gaps + (i32)spacing;
                }
            }
        i32 avail = (i32)width - (i32)inset * (i32)2;
        i32 flexTotal = avail - fixedTotal - gaps;
        if (flexTotal < (i32)0)
            {
            flexTotal = (i32)0;
            }
        i32 flexEach = flexCount > (i32)0 ? flexTotal / flexCount : (i32)0;

        // pass 2: place, marking anything that runs past the right edge as overflow
        i16 x = inset;
        i32 limit = (i32)width - (i32)inset;
        for (i32 i = (i32)0; i < n; i = i + (i32)1)
            {
            UXToolbarItem* it = self.itemAt(i);
            i16 w = it.type == (i32)UXTB_FLEX ? (i16)flexEach : it.natWidth;
            // no flex to absorb: it overflows
            if (flexCount == (i32)0 && (i32)x + (i32)w > limit)
                {
                it.visible = false;
                overflowCount = overflowCount + (i32)1;
                continue;
                }
            it.visible = true;
            it.x = x;
            it.w = w;
            x = (i16)(x + w + spacing);
            }
        }

    // index of the visible, clickable item (not a space/separator) at local x, else -1.
    i32 itemAtLocalX(i16 lx)
        {
        for (i32 i = (i32)0; i < self.count(); i = i + (i32)1)
            {
            UXToolbarItem* it = self.itemAt(i);
            if (it.visible && it.type == (i32)UXTB_ITEM && lx >= it.x && lx < (i16)(it.x + it.w))
                {
                return i;
                }
            }
        return (i32)-1;
        }

    // ---- interaction ---------------------------------------------------------
    void mouseDown(UXEvent* e)
        {
        if (!self.isEnabled())
            {
            return;
            }
        UXRect abs = self.absoluteFrame();
        i16 lx = (i16)((i32)e.x - abs.x);
        i32 idx = self.itemAtLocalX(lx);
        if (idx >= (i32)0)
            {
            selectedIndex = idx;
            self.setNeedsDisplay();
            self.fire();
            }
        }

    // ---- drawing -------------------------------------------------------------
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        UXRect b = self.bounds();
        self.layout(b.w);
        self.placeSearchFields(b.w);
        g.fillRect(UXGeom.make((i16)0, (i16)0, b.w, b.h), (i32)8); // toolbar face
        i16 midY = (i16)((b.h - (i16)12) / (i16)2);
        for (i32 i = (i32)0; i < self.count(); i = i + (i32)1)
            {
            UXToolbarItem* it = self.itemAt(i);
            if (!it.visible)
                {
                continue;
                }
            if (it.type == (i32)UXTB_SEP)
                {
                g.fillRect(UXGeom.make((i16)(it.x), (i16)4, (i16)1, (i16)(b.h - (i16)8)), (i32)9);
                }
            else if (it.type == (i32)UXTB_ITEM)
                {
                // a raised face per item, so the fallback reads as buttons
                g.fillRect(UXGeom.make(it.x, (i16)2, it.w, (i16)(b.h - (i16)4)),
                           i == selectedIndex ? (i32)250 : (i32)0);
                g.fillRect(UXGeom.make(it.x, (i16)2, it.w, (i16)1), (i32)9);
                g.fillRect(UXGeom.make(it.x, (i16)(b.h - (i16)3), it.w, (i16)1), (i32)9);
                g.fillRect(UXGeom.make(it.x, (i16)2, (i16)1, (i16)(b.h - (i16)4)), (i32)9);
                g.fillRect(UXGeom.make((i16)(it.x + it.w - (i16)1), (i16)2, (i16)1, (i16)(b.h - (i16)4)), (i32)9);
                // the picture: the app's image, else the UXIcon glyph, else none (a text button)
                bool tall = (i32)b.h >= (i32)40;
                bool hasPic = it.image != (UXImage*)0 || UXIcon.isKnown(it.icon);
                i32 lw = UXToolbar.tbSlen(it.label) * (i32)6;
                i16 gx = tall ? (i16)(it.x + (i16)(((i32)it.w - (i32)16) / (i32)2)) : (i16)(it.x + (i16)6);
                i16 gy = tall ? (i16)6 : (i16)(((i32)b.h - (i32)16) / (i32)2);
                if (it.image != (UXImage*)0)
                    {
                    it.image.drawIn(g, UXGeom.make((i16)0, (i16)0, (i16)it.image.width(), (i16)it.image.height()),
                                    UXGeom.make(gx, gy, (i16)16, (i16)16), (i32)255);
                    }
                else if (hasPic)
                    {
                    UXIcon.draw(g, it.icon, (i32)gx, (i32)gy, (i32)1);
                    }
                if (tall && hasPic)
                    {
                    // icon above text: the label centred beneath
                    i16 lx = (i16)(it.x + (i16)(((i32)it.w - lw) / (i32)2));
                    if (lx < (i16)(it.x + (i16)2))
                        {
                        lx = (i16)(it.x + (i16)2);
                        }
                    g.drawText(it.label, lx, (i16)(b.h - (i16)16), (i32)1, (i32)0);
                    }
                else if (tall)
                    {
                    // no picture: the label alone, centred in the button
                    i16 lx = (i16)(it.x + (i16)(((i32)it.w - lw) / (i32)2));
                    g.drawText(it.label, lx < (i16)(it.x + (i16)2) ? (i16)(it.x + (i16)2) : lx, midY, (i32)1, (i32)0);
                    }
                else
                    {
                    g.drawText(it.label, (i16)(it.x + (i16)(hasPic ? 26 : 6)), midY, (i32)1, (i32)0);
                    }
                }
            }
        }
    }
