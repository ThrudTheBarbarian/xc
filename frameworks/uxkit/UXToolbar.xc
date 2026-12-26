// UXToolbar.xc — a toolbar of items (NSToolbar in shape): icons + text, flexible spaces, overflow.
//
// Items lay out left-to-right.  FLEXIBLE-SPACE items absorb the leftover width (so a button group can
// be pushed to the right, or centred between two flexible spaces).  When the fixed items exceed the
// width, the trailing ones spill into an OVERFLOW set (a real toolbar shows them under a chevron).
// The layout and hit-testing are pure geometry — unit-tested without a window; drawing rides the
// UXControl seam.
//
// setInline(true) makes it a bar inside a view rather than the window's toolbar: UXKit draws it on
// every backend, with UXFormatBar's look (UX_BAR_HEIGHT high, flat buttons that light under the
// pointer and darken when pressed, a hairline for a separator), so the two sit together.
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
#import "UXMenu.xc"           // the More... menu
#import "UXKeyValueStore.xc"  // an arrangement the user made, saved under its autosave name
#import "UXBarButton.xc"      // the inline style: UXFormatBar's buttons

#define UXTB_ITEM 0
#define UXTB_SPACE 1 // a fixed gap
#define UXTB_FLEX 2  // a flexible gap that absorbs leftover width
#define UXTB_SEP 3   // a separator line
#define UXTB_SEARCH 4 // a search field (addSearchField)
#define UXTB_MORE_TAG -2 // the "More..." item (setShowsMoreItem): its click shows the items not on the bar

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
    // ---- customisation: the items the user may place, the default arrangement, where it is saved ----
    Array<UXToolbarItem>* allowed; // what may be on the bar (allowItem, allowSearchField)
    u8* ownDefaults;               // the default arrangement, identifiers separated by commas
    u8* ownAutosave;               // the key the user's arrangement is saved under, or 0
    UXKeyValueStore* store;        // where it is saved (setAutosaveStore), or nil for the standard store
    bool showsMore;                // a trailing "More..." item lists the allowed items not on the bar
    i32 generation;                // bumped when the items change after the bar was first built
    i32 lastTag;                   // the tag of the item last clicked, or chosen from More...
    bool skipFire;                 // the native More... click: the driver's fire that follows is not an action
    UXToolbarSheet* openSheet;     // the drawn customisation sheet while it is open (held here: see runCustomizationSheet)
    bool inlineStyle;              // a bar inside a view, drawn as UXFormatBar is (setInline)
    bool inlineBand;               // ...over the format bar's band (setDrawsBand)
    i32 pressedIndex;              // inline: the item under a press, or -1
    i32 hoveredIndex;              // inline: the item under the pointer, or -1
    Array<String>* tipIdents;      // setItemToolTip: the items' identifiers...
    Array<String>* tipTexts;       // ...and their tooltips, kept by identifier through every rearrangement
    bool nativeShown;              // a backend built a native toolbar from this one (nativeItemCount)
    Array<String>* disabledTags;   // setItemEnabled: the tags of the items that can't be used now, kept
                                   // by tag through every rearrangement, overflow and native rebuild

    void shortcutsChanged(Notification* note)
        {
        self.toolTipsChanged();
        }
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
        allowed = new Array();
        showsMore = false;
        generation = (i32)0;
        lastTag = (i32)-1;
        inlineStyle = false;
        inlineBand = true;
        // an item's tooltip may name a shortcut, which the user can change (UXShortcuts)
        NotificationCenter.shared().addObserver((Object*)self, &self.shortcutsChanged,
                                                String.withCString(UXShortcutsDidChangeNotification), (Object*)0);
        pressedIndex = (i32)-1;
        hoveredIndex = (i32)-1;
        openSheet = (UXToolbarSheet*)0;
        tipIdents = new Array();
        tipTexts = new Array();
        nativeShown = false;
        gUXToolbarSavedShown = &UXToolbar.savedShownOf; // the window asks for the saved visibility
        gUXToolbarSaveShown = &UXToolbar.saveShownOf;
        disabledTags = new Array();
        }
    void dealloc(void)
        {
        UXStr.drop(ownDefaults);
        UXStr.drop(ownAutosave);
        }

    // ---- customisation (NSToolbar's "Customize Toolbar..." in shape) ---------------------------
    // The app says which items may be on the bar and which are, by default; the user rearranges them
    // (runCustomization, or the bar's context menu), and the arrangement is saved under the autosave
    // name and restored on launch.  "space", "flex" and "sep" are always allowed (a fixed gap, a
    // flexible gap, a separator).  An item's action is the toolbar's; clickedTag() says which.
    void allowItem(u8* ident, u8* label, u8* icon, i32 tag, i16 width)
        {
        UXToolbarItem* it = new UXToolbarItem();
        it.type = (i32)UXTB_ITEM;
        it.ownIdent = UXStr.keep(ident);
        it.ident = it.ownIdent;
        it.ownLabel = UXStr.keep(label);
        it.label = it.ownLabel;
        it.ownIcon = UXStr.keep(icon != (u8*)0 ? icon : (u8*)"");
        it.icon = it.ownIcon;
        it.tag = tag;
        it.natWidth = width;
        allowed.add(it);
        }
    void allowSearchField(u8* ident, u8* label, u8* placeholder, i32 tag, i16 width)
        {
        UXToolbarItem* it = new UXToolbarItem();
        it.type = (i32)UXTB_SEARCH;
        it.ownIdent = UXStr.keep(ident);
        it.ident = it.ownIdent;
        it.ownLabel = UXStr.keep(label);
        it.label = it.ownLabel;
        it.ownPlaceholder = UXStr.keep(placeholder);
        it.placeholder = it.ownPlaceholder;
        it.tag = tag;
        it.natWidth = width;
        allowed.add(it);
        }
    // The default arrangement, identifiers separated by commas ("new,open,flex,search"); the bar
    // takes it now unless an arrangement was saved under the autosave name.
    void setDefaultItems(u8* idents)
        {
        UXStr.drop(ownDefaults);
        ownDefaults = UXStr.keep(idents != (u8*)0 ? idents : (u8*)"");
        u8* saved = self.savedArrangement();
        self.arrange(saved != (u8*)0 ? saved : ownDefaults);
        }
    u8* defaultItems(void)
        {
        return ownDefaults != (u8*)0 ? ownDefaults : (u8*)"";
        }
    // Save the user's arrangement under this key (UXKeyValueStore) and restore it now if one was.
    void setAutosaveName(u8* key)
        {
        UXStr.drop(ownAutosave);
        ownAutosave = key != (u8*)0 ? UXStr.keep(key) : (u8*)0;
        u8* saved = self.savedArrangement();
        if (saved != (u8*)0)
            {
            self.arrange(saved);
            }
        }
    // The store the arrangement is saved in: UXKeyValueStore.standard() unless the app gives its own
    // domain's (UXKeyValueStore.forDomain("myapp")), which keeps its key apart from other programs'.
    void setAutosaveStore(UXKeyValueStore* s)
        {
        store = s;
        u8* saved = self.savedArrangement();
        if (saved != (u8*)0)
            {
            self.arrange(saved);
            }
        }
    // Whether the toolbar was last shown (1) or hidden (0), saved under the autosave name with the
    // arrangement; -1 when nothing is saved.  UXWindow.setToolbarVisible saves it, and applies it when
    // the window first draws the toolbar.
    i32 savedShown(void)
        {
        if (ownAutosave == (u8*)0)
            {
            return (i32)-1;
            }
        u8* k = UXStr.append(UXStr.append((u8*)"UXToolbar.", ownAutosave), (u8*)".shown");
        UXKeyValueStore* st = self.autosaveStore();
        if (!st.hasKey(k))
            {
            return (i32)-1;
            }
        return st.boolFor(k) ? (i32)1 : (i32)0;
        }
    void saveShown(bool on)
        {
        if (ownAutosave != (u8*)0)
            {
            self.autosaveStore().setBool(UXStr.append(UXStr.append((u8*)"UXToolbar.", ownAutosave), (u8*)".shown"), on);
            }
        }
    static i32 savedShownOf(UXView* tb)
        {
        UXToolbar* t = (UXToolbar* ?)tb;
        return t != (UXToolbar*)0 ? t.savedShown() : (i32)-1;
        }
    static void saveShownOf(UXView* tb, bool on)
        {
        UXToolbar* t = (UXToolbar* ?)tb;
        if (t != (UXToolbar*)0)
            {
            t.saveShown(on);
            }
        }
    UXKeyValueStore* autosaveStore(void)
        {
        return store != (UXKeyValueStore*)0 ? store : UXKeyValueStore.standard();
        }
    u8* savedArrangement(void)
        {
        if (ownAutosave == (u8*)0)
            {
            return (u8*)0;
            }
        u8* v = self.autosaveStore().stringFor(UXStr.append((u8*)"UXToolbar.", ownAutosave));
        return v != (u8*)0 && v[0] != (u8)0 ? v : (u8*)0;
        }
    // The arrangement now, identifiers separated by commas.
    u8* itemIdentifiers(void)
        {
        u8* out = (u8*)"";
        for (i32 i = (i32)0; i < self.count(); i = i + (i32)1)
            {
            UXToolbarItem* it = self.itemAt(i);
            if (it.tag == (i32)UXTB_MORE_TAG && it.type == (i32)UXTB_ITEM)
                {
                continue;
                }
            u8* id = it.type == (i32)UXTB_FLEX ? (u8*)"flex" : (it.type == (i32)UXTB_SPACE ? (u8*)"space" : (it.type == (i32)UXTB_SEP ? (u8*)"sep" : it.ident));
            out = out[0] == (u8)0 ? UXStr.dup(id) : UXStr.append(UXStr.append(out, (u8*)","), id);
            }
        return out;
        }
    // The user's arrangement (the customisation sheet's result): identifiers separated by commas.
    // Unknown identifiers are left out, an item is on the bar once.  Saved under the autosave name.
    void setItemIdentifiers(u8* idents)
        {
        self.arrange(idents);
        if (ownAutosave != (u8*)0)
            {
            self.autosaveStore().setString(UXStr.append((u8*)"UXToolbar.", ownAutosave), self.itemIdentifiers());
            }
        }
    // Back to the default arrangement (and that saved).
    void resetToDefaults(void)
        {
        self.setItemIdentifiers(self.defaultItems());
        }
    UXToolbarItem* allowedItem(u8* ident)
        {
        for (u32 i = (u32)0; i < allowed.count(); i = i + (u32)1)
            {
            UXToolbarItem* it = (UXToolbarItem*)allowed.get(i);
            if (UXStr.same(it.ident, ident))
                {
                return it;
                }
            }
        return (UXToolbarItem*)0;
        }
    UXToolbarItem* allowedAt(i32 i)
        {
        return (UXToolbarItem* ?)allowed.get((u32)i);
        }
    i32 allowedCount(void)
        {
        return (i32)allowed.count();
        }
    bool onBar(u8* ident)
        {
        for (i32 i = (i32)0; i < self.count(); i = i + (i32)1)
            {
            UXToolbarItem* it = self.itemAt(i);
            if ((it.type == (i32)UXTB_ITEM || it.type == (i32)UXTB_SEARCH) && it.tag != (i32)UXTB_MORE_TAG && UXStr.same(it.ident, ident))
                {
                return true;
                }
            }
        return false;
        }
    // The allowed items not on the bar now, in the order allowed: what More... lists.
    Array<UXToolbarItem>* missingItems(void)
        {
        Array<UXToolbarItem>* out = new Array();
        for (u32 i = (u32)0; i < allowed.count(); i = i + (u32)1)
            {
            UXToolbarItem* it = (UXToolbarItem*)allowed.get(i);
            if (it.type == (i32)UXTB_ITEM && !self.onBar(it.ident))
                {
                out.add(it);
                }
            }
        return out;
        }
    // n bytes of s from a, as a string of its own
    static u8* part(u8* s, i32 a, i32 n)
        {
        u8* out = (u8*)malloc((u32)(n + (i32)1));
        for (i32 k = (i32)0; k < n; k = k + (i32)1)
            {
            out[k] = s[a + k];
            }
        out[n] = (u8)0;
        return out;
        }
    // Rebuild the bar from identifiers: allowed items (each once) and the standard gaps.
    void arrange(u8* idents)
        {
        items.removeAll();
        selectedIndex = (i32)-1;
        u8* s = idents != (u8*)0 ? idents : (u8*)"";
        i32 i = (i32)0;
        while (true)
            {
            i32 j = i;
            while (s[j] != (u8)0 && s[j] != (u8)44)
                {
                j = j + (i32)1;
                }
            u8* id = UXToolbar.part(s, i, j - i);
            if (UXStr.same(id, (u8*)"flex"))
                {
                self.addFlexibleSpace();
                }
            else if (UXStr.same(id, (u8*)"space"))
                {
                self.addSpace();
                }
            else if (UXStr.same(id, (u8*)"sep"))
                {
                self.addSeparator();
                }
            else if (id[0] != (u8)0 && !self.onBar(id))
                {
                UXToolbarItem* a = self.allowedItem(id);
                if (a != (UXToolbarItem*)0)
                    {
                    if (a.type == (i32)UXTB_SEARCH)
                        {
                        self.addSearchField(a.ident, a.placeholder, a.tag, a.natWidth);
                        }
                    else
                        {
                        self.addItem(a.ident, a.label, a.tag, a.natWidth);
                        if (a.icon != (u8*)0 && a.icon[0] != (u8)0)
                            {
                            self.setItemIcon(a.tag, a.icon);
                            }
                        if (a.image != (UXImage*)0)
                            {
                            self.setItemImage(a.tag, a.image);
                            }
                        }
                    }
                }
            free((pointer)id);
            if (s[j] == (u8)0)
                {
                break;
                }
            i = j + (i32)1;
            }
        if (showsMore)
            {
            self.addItem((u8*)"more", (u8*)"More…", (i32)UXTB_MORE_TAG, (i16)56);
            }
        generation = generation + (i32)1;
        self.ensureSearchFields();
        self.setNeedsDisplay();
        }
    // A trailing "More..." item whose click lists the allowed items not on the bar (moreMenu).
    void setShowsMoreItem(bool on)
        {
        showsMore = on;
        self.arrange(self.itemIdentifiers());
        }
    // The More... menu: the allowed items not on the bar, by name; choosing one fires the toolbar's
    // action as a click on it would (clickedTag() is its tag), then "Customize Toolbar...".
    UXMenu* moreMenu(void)
        {
        UXMenu* m = new UXMenu();
        Array<UXToolbarItem>* miss = self.missingItems();
        for (u32 i = (u32)0; i < miss.count(); i = i + (u32)1)
            {
            UXToolbarItem* it = (UXToolbarItem*)miss.get(i);
            UXMenuItem* mi = m.addItem(it.label, &self.morePicked);
            mi.setName(it.ident); // which allowed item it is
            mi.setIdent(String.withFormat("toolbar.more.%s", it.ident).cString());
            mi.enabled = self.isItemEnabled(it.tag); // greyed out there too
            }
        if (miss.count() > (u32)0)
            {
            m.addSeparator();
            }
        m.addItem((u8*)"Customize Toolbar…", &self.customizePicked).setIdent((u8*)"toolbar.customize");
        return m;
        }
    void morePicked(UXMenuItem* mi)
        {
        UXToolbarItem* a = self.allowedItem(mi.name);
        if (a == (UXToolbarItem*)0 || !self.isItemEnabled(a.tag))
            {
            return;
            }
        lastTag = a.tag;
        selectedIndex = (i32)-1;
        self.fire();
        }
    void customizePicked(UXMenuItem* mi)
        {
        self.runCustomization(); // the toolbar keeps the sheet it opens (openSheet) until it closes
        }
    void fire(void)
        {
        if (skipFire)
            {
            skipFire = false;
            return;
            }
        super.fire();
        }
    // Let the user rearrange the bar: the platform's own sheet where the toolbar is native and the
    // backend has one (AppKit's NSToolbar), else a UXKit-drawn sheet of the allowed items and the bar,
    // dragged between.  Either way the result lands in setItemIdentifiers (and is saved).  Returns the
    // drawn sheet, or nil when the platform's own one opened (or there is no window to open one in).
    UXToolbarSheet* runCustomization(void)
        {
        callback f i32(i32 handle, i32 node) = &gDriver.toolbarRunCustomization;
        if (f) // (a callback is never an operand of && here: wasm32 misreads one, #1123)
            {
            if (searchWin >= (i32)0 && f(searchWin, searchNode) != (i32)0)
                {
                return (UXToolbarSheet*)0;
                }
            }
        return self.runCustomizationSheet();
        }
    // The drawn sheet, on every backend (where the app wants the same sheet everywhere, AppKit too).
    // The toolbar holds it while it is open, so a caller may drop the result: its buttons' actions are
    // bound to the sheet, which must outlive the call that opened it.  One at a time: opening again
    // closes the one already open.
    UXToolbarSheet* runCustomizationSheet(void)
        {
        if (openSheet != (UXToolbarSheet*)0)
            {
            openSheet.close();
            }
        UXToolbarSheet* sh = new UXToolbarSheet();
        openSheet = sh;
        sh.openFor(self);
        return sh;
        }
    // The drawn sheet now open, or nil.
    UXToolbarSheet* customizationSheet(void)
        {
        return openSheet;
        }
    void sheetClosed(UXToolbarSheet* sh)
        {
        if (openSheet == sh)
            {
            openSheet = (UXToolbarSheet*)0;
            }
        }
    // The tag of the item last clicked on the bar, or chosen from More... (-1 before any).
    i32 clickedTag(void)
        {
        return lastTag;
        }
    // The default set item by item, for a native toolbar's palette: each item's tag and type (UXTB_*).
    i32 nativeDefaultCount(void)
        {
        if (allowed.count() == (u32)0)
            {
            return (i32)0;
            }
        return (i32)UXToolbarSheetView.split(self.defaultItems()).count();
        }
    i32 nativeDefaultType(i32 i)
        {
        u8* id = ((String*)UXToolbarSheetView.split(self.defaultItems()).get((u32)i)).cString();
        if (UXStr.same(id, (u8*)"flex"))
            {
            return (i32)UXTB_FLEX;
            }
        if (UXStr.same(id, (u8*)"space"))
            {
            return (i32)UXTB_SPACE;
            }
        if (UXStr.same(id, (u8*)"sep"))
            {
            return (i32)UXTB_SEP;
            }
        UXToolbarItem* a = self.allowedItem(id);
        return a != (UXToolbarItem*)0 ? a.type : (i32)UXTB_SEP;
        }
    i32 nativeDefaultTag(i32 i)
        {
        UXToolbarItem* a = self.allowedItem(((String*)UXToolbarSheetView.split(self.defaultItems()).get((u32)i)).cString());
        return a != (UXToolbarItem*)0 ? a.tag : (i32)-1;
        }
    // A native toolbar the user rearranged: "t5" (an item's tag), "s6" (a search item's), "flex",
    // "space", separated by commas.  Taken (and saved) only by a toolbar with an allowed set.
    void nativeArranged(u8* items)
        {
        if (allowed.count() == (u32)0)
            {
            return;
            }
        Array<String>* parts = UXToolbarSheetView.split(items);
        Array<String>* ids = new Array();
        for (u32 i = (u32)0; i < parts.count(); i = i + (u32)1)
            {
            u8* p = ((String*)parts.get(i)).cString();
            if (UXStr.same(p, (u8*)"flex") || UXStr.same(p, (u8*)"space"))
                {
                ids.add(String.withCString(p));
                continue;
                }
            i32 tag = UXStr.toInt(p + 1);
            for (u32 k = (u32)0; k < allowed.count(); k = k + (u32)1)
                {
                UXToolbarItem* a = (UXToolbarItem*)allowed.get(k);
                if (a.tag == tag)
                    {
                    ids.add(String.withCString(a.ident));
                    }
                }
            }
        self.setItemIdentifiers(UXToolbarSheetView.join(ids));
        }
    // Bumped each time the bar's items are rearranged, so a native toolbar knows to rebuild itself.
    i32 nativeGeneration(void)
        {
        return generation;
        }
    // The items act as tabs (a settings window's panes): the one clicked is selected and shown so, and
    // the toolbar's action fires with it as before.  On AppKit the native toolbar draws the selection.
    void setSelectable(bool on)
        {
        selectable = on;
        self.setNeedsDisplay();
        }
    // A bar inside a view, not the window's toolbar: UXKit draws it on every backend, as UXFormatBar
    // is.  Give it a frame UX_BAR_HEIGHT high (inlineWidth() is what its items need).  An item with an
    // icon or an image is a UX_BAR_BUTTON-wide button showing the picture alone (its label is what a
    // screen reader says); one without shows its label.  A separator is a hairline in a UX_BAR_GAP
    // gap, and a search field is the toolkit's own text field.  Set it before the toolbar is added to
    // a view.
    void setInline(bool on)
        {
        inlineStyle = on;
        inset = on ? (i16)0 : (i16)8;
        spacing = on ? (i16)0 : (i16)6;
        self.setNeedsDisplay();
        }
    bool isInline(void)
        {
        return inlineStyle;
        }
    // An inline toolbar draws the format bar's band behind its items (true, the default), or nothing,
    // so the view beneath shows through.
    void setDrawsBand(bool on)
        {
        inlineBand = on;
        self.setNeedsDisplay();
        }
    // ---- tooltips -------------------------------------------------------------------------------------
    // The tooltip for the item with this identifier (an allowed item's, or one added with addItem), kept
    // by identifier so it follows the item through customisation and rearranging; nil clears it.  An item
    // without one says its label when the label is not shown (an inline bar's picture-only button, or a
    // native toolbar's item with a picture, which the platform may show alone); the More... item says
    // "More items, and Customize Toolbar..." unless given its own ("more").
    // ---- per-item enabling -----------------------------------------------------------------------
    // Grey out one item while it can't be used (no message shown, say): it draws dimmed, takes no click
    // or hover, shows dimmed in the More... menu, and its tooltip still shows.  Kept by tag, so it
    // survives customisation, rearranging, overflow and every rebuild of a native toolbar; natively it
    // is the platform's own disabled item (NSToolbarItem.enabled, TB_ENABLEBUTTON, UIBarButtonItem,
    // MenuItem).  The whole bar's setEnabled still disables every item.
    void setItemEnabled(i32 tag, bool on)
        {
        if (self.isItemEnabled(tag) == on)
            {
            return;
            }
        String* k = String.withFormat("%d", tag);
        if (on)
            {
            for (u32 i = (u32)0; i < disabledTags.count(); i = i + (u32)1)
                {
                if (disabledTags.get(i).equals(k))
                    {
                    disabledTags.removeAt(i);
                    break;
                    }
                }
            }
        else
            {
            disabledTags.add(k);
            }
        if (!on)
            {
            if (pressedIndex >= (i32)0 && pressedIndex < self.count() && self.itemAt(pressedIndex).tag == tag)
                {
                pressedIndex = (i32)-1;
                }
            if (hoveredIndex >= (i32)0 && hoveredIndex < self.count() && self.itemAt(hoveredIndex).tag == tag)
                {
                hoveredIndex = (i32)-1;
                }
            }
        callback f void(i32 handle, i32 node, i32 tag, i32 on) = &gDriver.toolbarSetItemEnabled;
        if (f) // (a callback is never an operand of && here: wasm32 misreads one, #1123)
            {
            if (owner != (UXViewTree*)0 && owner.winHandle != (i32)0)
                {
                f(owner.winHandle, (i32)index, tag, on ? (i32)1 : (i32)0);
                }
            }
        self.setNeedsDisplay();
        }
    // Whether the item with this tag can be used (true unless setItemEnabled turned it off).
    bool isItemEnabled(i32 tag)
        {
        String* k = String.withFormat("%d", tag);
        for (u32 i = (u32)0; i < disabledTags.count(); i = i + (u32)1)
            {
            if (disabledTags.get(i).equals(k))
                {
                return false;
                }
            }
        return true;
        }
    // The same by the item's identifier (allowItem, addItem): the tag of the item, on the bar or
    // allowed, with that identifier.  False when no item has it.
    bool setItemEnabledIdent(u8* ident, bool on)
        {
        i32 tag = self.tagOfIdent(ident);
        if (tag == (i32)UXTB_MORE_TAG)
            {
            return false;
            }
        self.setItemEnabled(tag, on);
        return true;
        }
    bool isItemEnabledIdent(u8* ident)
        {
        i32 tag = self.tagOfIdent(ident);
        return tag == (i32)UXTB_MORE_TAG || self.isItemEnabled(tag);
        }
    i32 tagOfIdent(u8* ident)
        {
        if (ident == (u8*)0)
            {
            return (i32)UXTB_MORE_TAG;
            }
        for (i32 i = (i32)0; i < self.count(); i = i + (i32)1)
            {
            UXToolbarItem* it = self.itemAt(i);
            if ((it.type == (i32)UXTB_ITEM || it.type == (i32)UXTB_SEARCH) && it.tag != (i32)UXTB_MORE_TAG && UXStr.same(it.ident, ident))
                {
                return it.tag;
                }
            }
        UXToolbarItem* a = self.allowedItem(ident);
        return a != (UXToolbarItem*)0 ? a.tag : (i32)UXTB_MORE_TAG;
        }
    // A click can reach this item: the bar and the item are both enabled (More... always can).
    bool itemUsable(UXToolbarItem* it)
        {
        return self.isEnabled() && (it.tag == (i32)UXTB_MORE_TAG || self.isItemEnabled(it.tag));
        }
    // For a native toolbar: whether item i is enabled (1) or greyed out (0).
    i32 nativeItemEnabled(i32 i)
        {
        UXToolbarItem* it = self.itemAt(i);
        return it.tag == (i32)UXTB_MORE_TAG || self.isItemEnabled(it.tag) ? (i32)1 : (i32)0;
        }
    void setItemToolTip(u8* ident, u8* text)
        {
        if (ident == (u8*)0)
            {
            return;
            }
        String* id = String.withCString(ident);
        for (u32 i = (u32)0; i < tipIdents.count(); i = i + (u32)1)
            {
            if (tipIdents.get(i).equals(id))
                {
                tipIdents.removeAt(i);
                tipTexts.removeAt(i);
                break;
                }
            }
        if (text != (u8*)0 && text[0] != (u8)0)
            {
            tipIdents.add(id);
            tipTexts.add(String.withCString(text));
            }
        gUXToolTipsUsed = true;
        self.toolTipsChanged();
        generation = generation + (i32)1; // a native toolbar is built again, with its items' new tips
        }
    // The tooltip the app gave the item with this identifier, or nil.
    u8* itemToolTip(u8* ident)
        {
        String* id = String.withCString(ident != (u8*)0 ? ident : (u8*)"");
        for (u32 i = (u32)0; i < tipIdents.count(); i = i + (u32)1)
            {
            if (tipIdents.get(i).equals(id))
                {
                return tipTexts.get(i).cString();
                }
            }
        return (u8*)0;
        }
    // What an item says when the pointer rests on it: its own tooltip, else (More...) the standard words,
    // else its label when the label is not shown.  `native`: as a native toolbar shows it.
    u8* tipFor(UXToolbarItem* it, bool native)
        {
        if (it.type != (i32)UXTB_ITEM && it.type != (i32)UXTB_SEARCH)
            {
            return (u8*)0;
            }
        u8* own = self.itemToolTip(it.ident);
        if (own != (u8*)0)
            {
            return own;
            }
        if (it.tag == (i32)UXTB_MORE_TAG)
            {
            return (u8*)"More items, and Customize Toolbar…";
            }
        bool pic = it.image != (UXImage*)0 || UXIcon.isKnown(it.icon);
        bool hidden = pic && (native || inlineStyle);
        return hidden && it.label != (u8*)0 && it.label[0] != (u8)0 ? it.label : (u8*)0;
        }
    // A drawn bar's regions: one per visible item that says something, laid out at the bar's width now
    // (so they follow a resize, an overflow and a rearrangement).  A native toolbar has none: its items
    // carry their own tooltips (nativeItemToolTip).
    void toolTipRegions(Array* out)
        {
        super.toolTipRegions(out);
        if (nativeShown)
            {
            return;
            }
        UXRect b = self.bounds();
        self.layout(b.w);
        for (i32 i = (i32)0; i < self.count(); i = i + (i32)1)
            {
            UXToolbarItem* it = self.itemAt(i);
            u8* t = it.visible ? self.tipFor(it, false) : (u8*)0;
            if (t != (u8*)0 && it.w > (i16)0)
                {
                out.add(UXToolTipRegion.make((i32)it.x, (i32)0, (i32)it.w, (i32)b.h, t));
                }
            }
        }

    // The width an item takes: the app's own, or for an inline bar the format bar's sizes.
    i16 itemWidth(UXToolbarItem* it)
        {
        if (!inlineStyle || it.type == (i32)UXTB_SEARCH || it.type == (i32)UXTB_SPACE)
            {
            return it.natWidth;
            }
        if (it.type == (i32)UXTB_FLEX)
            {
            return (i16)0;
            }
        if (it.type == (i32)UXTB_SEP)
            {
            return (i16)UX_BAR_GAP;
            }
        if (it.image != (UXImage*)0 || UXIcon.isKnown(it.icon))
            {
            return (i16)UX_BAR_BUTTON;
            }
        return (i16)(UXToolbar.labelWidth(it.label) + (i32)16);
        }
    static i32 labelWidth(u8* label)
        {
        return gDriver != (UXViewDriver*)0 ? gDriver.textWidthStyled(label, (u8*)"", (i32)13, false, false) : UXToolbar.tbSlen(label) * (i32)7;
        }
    // What an inline bar's items need, end to end (flexible spaces take none).
    i32 inlineWidth(void)
        {
        i32 w = (i32)inset * (i32)2;
        for (i32 i = (i32)0; i < self.count(); i = i + (i32)1)
            {
            w = w + (i32)self.itemWidth(self.itemAt(i)) + (i < self.count() - (i32)1 ? (i32)spacing : (i32)0);
            }
        return w;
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
        return inlineStyle ? UXKindView : UXKindToolbar; // inline: a view UXKit draws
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
        gUXToolTipsUsed = true; // its items say what they are (More..., a picture-only item's label)
        }

    // ---- native-control bridge (the driver builds an NSToolbar from these) ---------------------
    i32 nativeItemCount(void)
        {
        nativeShown = true; // a backend is building its own toolbar from this one: its items carry the tips
        return self.count();
        }
    // the item's tooltip (setItemToolTip; the label of a picture-only item; More...'s words), or null
    u8* nativeItemToolTip(i32 i)
        {
        return self.tipFor(self.itemAt(i), true);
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
        if (tag == (i32)UXTB_MORE_TAG)
            {
            skipFire = true; // the driver fires next: More... shows its menu instead
            self.showMoreMenu((i32)0, (i32)self.bounds().h);
            return;
            }
        if (!self.isItemEnabled(tag))
            {
            skipFire = true; // a greyed-out item: the driver's fire that follows is not an action
            return;
            }
        lastTag = tag;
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
        if (inlineStyle)
            {
            return false; // an inline bar hosts the toolkit's field: it is not the window's toolbar
            }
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
        { return (UXToolbarItem* ?)items.get((u32)i);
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
                fixedTotal = fixedTotal + (i32)self.itemWidth(it);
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
            i16 w = it.type == (i32)UXTB_FLEX ? (i16)flexEach : self.itemWidth(it);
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
            UXToolbarItem* hit = self.itemAt(idx);
            if (hit.tag == (i32)UXTB_MORE_TAG)
                {
                self.showMoreMenu((i32)hit.x, (i32)self.bounds().h);
                return;
                }
            if (!self.itemUsable(hit))
                {
                return; // greyed out: takes no click
                }
            if (inlineStyle)
                {
                pressedIndex = idx; // acts on the release, over the same item, as a button does
                self.setNeedsDisplay();
                // On the desktops the driver follows the press modally: the release reaches mouseUp only
                // through trackMouse (on the touch backends it arrives as an event, and this returns at once).
                self.trackMouse(e);
                return;
                }
            selectedIndex = idx;
            lastTag = hit.tag;
            self.setNeedsDisplay();
            self.fire();
            }
        }
    void mouseUp(UXEvent* e)
        {
        if (!inlineStyle)
            {
            super.mouseUp(e);
            return;
            }
        i32 was = pressedIndex;
        pressedIndex = (i32)-1;
        self.setNeedsDisplay();
        UXRect abs = self.absoluteFrame();
        if (was < (i32)0 || self.itemAtLocalX((i16)((i32)e.x - (i32)abs.x)) != was || !self.itemUsable(self.itemAt(was)))
            {
            return; // released elsewhere (or the item was greyed out meanwhile): nothing
            }
        if (selectable)
            {
            selectedIndex = was;
            }
        lastTag = self.itemAt(was).tag;
        self.fire();
        }
    // Inline: the item under the pointer is lit.
    void mouseMoved(UXEvent* e)
        {
        if (!inlineStyle)
            {
            super.mouseMoved(e);
            return;
            }
        UXRect abs = self.absoluteFrame();
        i32 i = self.isEnabled() ? self.itemAtLocalX((i16)((i32)e.x - (i32)abs.x)) : (i32)-1;
        if (i >= (i32)0 && !self.itemUsable(self.itemAt(i)))
            {
            i = (i32)-1; // a greyed-out item isn't lit
            }
        if (i != hoveredIndex)
            {
            hoveredIndex = i;
            self.setNeedsDisplay();
            }
        }
    void mouseExited(UXEvent* e)
        {
        if (hoveredIndex != (i32)-1)
            {
            hoveredIndex = (i32)-1;
            self.setNeedsDisplay();
            }
        }
    // Inline, each item is a button for a screen reader, named by its label.
    void accessibilityItems(Array* out)
        {
        if (!inlineStyle)
            {
            super.accessibilityItems(out);
            return;
            }
        UXRect a = self.absoluteFrame();
        for (i32 i = (i32)0; i < self.count(); i = i + (i32)1)
            {
            UXToolbarItem* it = self.itemAt(i);
            if (it.visible && it.type == (i32)UXTB_ITEM)
                {
                UXAccItem* acc = UXAccItem.make((i32)UX_ROLE_BUTTON, it.label, (i32)a.x + (i32)it.x, (i32)a.y, (i32)it.w, (i32)a.h);
                if (selectable)
                    {
                    acc.value = i == selectedIndex ? (u8*)"on" : (u8*)"off";
                    }
                if (!self.itemUsable(it))
                    {
                    acc.hint = (u8*)"unavailable";
                    }
                out.add(acc);
                }
            }
        }
    // The secondary click: "Customize Toolbar..." (and the items not on the bar), as AppKit's own.
    void rightMouseDown(UXEvent* e)
        {
        if (allowed.count() == (u32)0)
            {
            super.rightMouseDown(e);
            return;
            }
        UXRect abs = self.absoluteFrame();
        self.showMoreMenu((i32)e.x - (i32)abs.x, (i32)e.y - (i32)abs.y);
        }
    // The More... menu at a point in the toolbar.
    void showMoreMenu(i32 x, i32 y)
        {
        if (owner == (UXViewTree*)0 || owner.winHandle == (i32)0)
            {
            return;
            }
        UXRect abs = self.absoluteFrame();
        self.moreMenu().popUp(owner.winHandle, (i32)abs.x + x, (i32)abs.y + y);
        }

    // ---- drawing -------------------------------------------------------------
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        UXRect b = self.bounds();
        self.layout(b.w);
        self.placeSearchFields(b.w);
        if (inlineStyle)
            {
            self.drawInline(g, b);
            return;
            }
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
                bool usable = self.itemUsable(it);
                i32 ink = usable ? (i32)1 : (i32)9; // a greyed-out item: grey ink
                i32 lw = UXToolbar.tbSlen(it.label) * (i32)6;
                i16 gx = tall ? (i16)(it.x + (i16)(((i32)it.w - (i32)16) / (i32)2)) : (i16)(it.x + (i16)6);
                i16 gy = tall ? (i16)6 : (i16)(((i32)b.h - (i32)16) / (i32)2);
                if (it.image != (UXImage*)0)
                    {
                    it.image.drawIn(g, UXGeom.make((i16)0, (i16)0, (i16)it.image.width(), (i16)it.image.height()),
                                    UXGeom.make(gx, gy, (i16)16, (i16)16), usable ? (i32)255 : (i32)96);
                    }
                else if (hasPic)
                    {
                    UXIcon.draw(g, it.icon, (i32)gx, (i32)gy, ink);
                    }
                if (tall && hasPic)
                    {
                    // icon above text: the label centred beneath
                    i16 lx = (i16)(it.x + (i16)(((i32)it.w - lw) / (i32)2));
                    if (lx < (i16)(it.x + (i16)2))
                        {
                        lx = (i16)(it.x + (i16)2);
                        }
                    g.drawText(it.label, lx, (i16)(b.h - (i16)16), ink, (i32)0);
                    }
                else if (tall)
                    {
                    // no picture: the label alone, centred in the button
                    i16 lx = (i16)(it.x + (i16)(((i32)it.w - lw) / (i32)2));
                    g.drawText(it.label, lx < (i16)(it.x + (i16)2) ? (i16)(it.x + (i16)2) : lx, midY, ink, (i32)0);
                    }
                else
                    {
                    g.drawText(it.label, (i16)(it.x + (i16)(hasPic ? 26 : 6)), midY, ink, (i32)0);
                    }
                }
            }
        }
    // The inline style: UXFormatBar's band, faces, hairlines and ink (UXBarButton).
    void drawInline(UXGraphics* g, UXRect b)
        {
        if (inlineBand)
            {
            UXBarButton.drawBand(g, b);
            }
        i32 h = (i32)b.h;
        for (i32 i = (i32)0; i < self.count(); i = i + (i32)1)
            {
            UXToolbarItem* it = self.itemAt(i);
            if (!it.visible)
                {
                continue;
                }
            if (it.type == (i32)UXTB_SEP)
                {
                UXBarButton.drawDivider(g, (i32)it.x + (i32)it.w / (i32)2, h);
                continue;
                }
            if (it.type != (i32)UXTB_ITEM)
                {
                continue;
                }
            bool usable = self.itemUsable(it);
            i32 ink = UXBarButton.inkColor(usable); // a greyed-out item: the format bar's disabled ink
            UXBarButton.drawFace(g, (i32)it.x, (i32)it.w, h, selectable && i == selectedIndex, usable && i == pressedIndex, usable && i == hoveredIndex);
            i32 gx = (i32)it.x + ((i32)it.w - (i32)16) / (i32)2;
            i32 gy = (h - (i32)16) / (i32)2;
            if (it.image != (UXImage*)0)
                {
                it.image.drawIn(g, UXGeom.make((i16)0, (i16)0, (i16)it.image.width(), (i16)it.image.height()),
                                UXGeom.make((i16)gx, (i16)gy, (i16)16, (i16)16), usable ? (i32)255 : (i32)96);
                }
            else if (!UXIcon.drawRGB(g, it.icon, gx, gy, ink))
                {
                // no picture: the label, centred, in the format bar's type
                i32 tx = (i32)it.x + ((i32)it.w - UXToolbar.labelWidth(it.label)) / (i32)2;
                g.drawTextFontRGBA(it.label, (i16)tx, (i16)((h - (i32)13) / (i32)2 - (i32)1), (u8*)"", (i32)13, (i32)UXWEIGHT_NORMAL, false,
                                   (ink >> (i32)16) & (i32)255, (ink >> (i32)8) & (i32)255, ink & (i32)255, (i32)255);
                }
            }
        }
    }

// ---- the drawn customisation sheet ---------------------------------------------------------------
// A window with the allowed items in a grid (and the standard gaps), the bar as it stands beneath, and
// "Reset to Defaults" / "Done".  Drag an item from the grid onto the bar to add it, along the bar to
// move it, off the bar to remove it.  Each drop goes straight to the toolbar (setItemIdentifiers), so
// the bar changes as the user works, as AppKit's does.
#define UXTBS_CELLW 84
#define UXTBS_CELLH 56
#define UXTBS_COLS 6
#define UXTBS_PAD 12
#define UXTBS_BARH 52
#define UXTBS_GAPW 28

class UXToolbarSheetView : UXView
    {
    weak : UXToolbar* bar; // the toolbar holds the sheet that holds this view
    Array<String>* palette; // identifiers: the allowed items, then space, flex, sep
    String* dragIdent;      // what is being dragged, or nil
    i32 dragFrom;           // its index on the bar, or -1 from the grid
    i32 dragX;
    i32 dragY;              // the pointer, in the view
    i32 dropAt;             // where it would land on the bar, or -1 (off the bar)
    void init(void)
        {
        super.init();
        palette = new Array();
        dragIdent = (String*)0;
        dragFrom = (i32)-1;
        dropAt = (i32)-1;
        }
    void setBar(UXToolbar* t)
        {
        bar = t;
        palette.removeAll();
        for (i32 i = (i32)0; i < t.allowedCount(); i = i + (i32)1)
            {
            palette.add(String.withCString(t.allowedAt(i).ident));
            }
        palette.add(String.withCString((u8*)"space"));
        palette.add(String.withCString((u8*)"flex"));
        palette.add(String.withCString((u8*)"sep"));
        }
    i32 rows(void)
        {
        return ((i32)palette.count() + (i32)UXTBS_COLS - (i32)1) / (i32)UXTBS_COLS;
        }
    // Where the grid, the bar and the buttons sit
    i32 barTop(void)
        {
        return (i32)UXTBS_PAD + (i32)20 + self.rows() * (i32)UXTBS_CELLH + (i32)24;
        }
    UXRect cellRect(i32 i)
        {
        i32 c = i % (i32)UXTBS_COLS;
        i32 r = i / (i32)UXTBS_COLS;
        return UXGeom.make((i16)((i32)UXTBS_PAD + c * (i32)UXTBS_CELLW), (i16)((i32)UXTBS_PAD + (i32)20 + r * (i32)UXTBS_CELLH),
                           (i16)((i32)UXTBS_CELLW - (i32)4), (i16)((i32)UXTBS_CELLH - (i32)4));
        }
    static i32 identWidth(u8* id)
        {
        if (UXStr.same(id, (u8*)"space") || UXStr.same(id, (u8*)"flex") || UXStr.same(id, (u8*)"sep"))
            {
            return (i32)UXTBS_GAPW;
            }
        return (i32)UXTBS_CELLW - (i32)4;
        }
    // The bar's identifiers as they stand
    Array<String>* current(void)
        {
        return UXToolbarSheetView.split(bar.itemIdentifiers());
        }
    static Array<String>* split(u8* s)
        {
        Array<String>* out = new Array();
        i32 i = (i32)0;
        while (s[i] != (u8)0)
            {
            i32 j = i;
            while (s[j] != (u8)0 && s[j] != (u8)44)
                {
                j = j + (i32)1;
                }
            u8* id = UXToolbar.part(s, i, j - i);
            if (id[0] != (u8)0)
                {
                out.add(String.withCString(id));
                }
            free((pointer)id);
            i = s[j] == (u8)0 ? j : j + (i32)1;
            }
        return out;
        }
    static u8* join(Array<String>* a)
        {
        u8* out = (u8*)"";
        for (u32 i = (u32)0; i < a.count(); i = i + (u32)1)
            {
            u8* id = ((String*)a.get(i)).cString();
            out = i == (u32)0 ? UXStr.dup(id) : UXStr.append(UXStr.append(out, (u8*)","), id);
            }
        return out;
        }
    // The x of each item on the drawn bar, and which one a point is over
    i32 barItemX(Array<String>* cur, i32 k)
        {
        i32 x = (i32)UXTBS_PAD + (i32)4;
        for (i32 i = (i32)0; i < k; i = i + (i32)1)
            {
            x = x + UXToolbarSheetView.identWidth(((String*)cur.get((u32)i)).cString()) + (i32)4;
            }
        return x;
        }
    bool inBar(i32 x, i32 y)
        {
        i32 t = self.barTop();
        return y >= t && y < t + (i32)UXTBS_BARH && x >= (i32)UXTBS_PAD && x < (i32)self.bounds().w - (i32)UXTBS_PAD;
        }
    i32 barItemAt(i32 x, i32 y)
        {
        if (!self.inBar(x, y))
            {
            return (i32)-1;
            }
        Array<String>* cur = self.current();
        for (i32 i = (i32)0; i < (i32)cur.count(); i = i + (i32)1)
            {
            i32 ix = self.barItemX(cur, i);
            if (x >= ix && x < ix + UXToolbarSheetView.identWidth(((String*)cur.get((u32)i)).cString()))
                {
                return i;
                }
            }
        return (i32)-1;
        }
    // The slot a drop at x lands in: before the first item whose middle is right of x
    i32 slotAt(Array<String>* cur, i32 x)
        {
        for (i32 i = (i32)0; i < (i32)cur.count(); i = i + (i32)1)
            {
            i32 ix = self.barItemX(cur, i);
            if (x < ix + UXToolbarSheetView.identWidth(((String*)cur.get((u32)i)).cString()) / (i32)2)
                {
                return i;
                }
            }
        return (i32)cur.count();
        }
    i32 paletteAt(i32 x, i32 y)
        {
        for (i32 i = (i32)0; i < (i32)palette.count(); i = i + (i32)1)
            {
            UXRect r = self.cellRect(i);
            if (x >= (i32)r.x && x < (i32)r.x + (i32)r.w && y >= (i32)r.y && y < (i32)r.y + (i32)r.h)
                {
                return i;
                }
            }
        return (i32)-1;
        }
    // ---- the drag (window coordinates in, view coordinates kept) ----
    void mouseDown(UXEvent* e)
        {
        UXRect a = self.absoluteFrame();
        i32 x = (i32)e.x - (i32)a.x;
        i32 y = (i32)e.y - (i32)a.y;
        dragIdent = (String*)0;
        dragFrom = self.barItemAt(x, y);
        if (dragFrom >= (i32)0)
            {
            dragIdent = (String*)self.current().get((u32)dragFrom);
            }
        else
            {
            i32 p = self.paletteAt(x, y);
            if (p >= (i32)0)
                {
                dragIdent = (String*)palette.get((u32)p);
                }
            }
        if (dragIdent == (String*)0)
            {
            return;
            }
        dragX = x;
        dragY = y;
        dropAt = (i32)-1;
        self.setNeedsDisplay();
        self.trackMouse(e);
        }
    void mouseDragged(UXEvent* e)
        {
        if (dragIdent == (String*)0)
            {
            return;
            }
        UXRect a = self.absoluteFrame();
        dragX = (i32)e.x - (i32)a.x;
        dragY = (i32)e.y - (i32)a.y;
        dropAt = self.inBar(dragX, dragY) ? self.slotAt(self.current(), dragX) : (i32)-1;
        self.setNeedsDisplay();
        }
    void mouseUp(UXEvent* e)
        {
        if (dragIdent == (String*)0)
            {
            return;
            }
        self.mouseDragged(e);
        self.drop(dragIdent.cString(), dragFrom, dropAt);
        dragIdent = (String*)0;
        dropAt = (i32)-1;
        self.setNeedsDisplay();
        }
    // A drop: ident from the bar's index `from` (-1 from the grid) to slot `at` (-1: off the bar).
    void drop(u8* ident, i32 from, i32 at)
        {
        Array<String>* cur = self.current();
        bool gap = UXStr.same(ident, (u8*)"space") || UXStr.same(ident, (u8*)"flex") || UXStr.same(ident, (u8*)"sep");
        if (from < (i32)0 && at >= (i32)0 && !gap)
            {
            // from the grid an item already on the bar moves (it is on the bar once)
            for (i32 i = (i32)0; i < (i32)cur.count(); i = i + (i32)1)
                {
                if (UXStr.same(((String*)cur.get((u32)i)).cString(), ident))
                    {
                    from = i;
                    }
                }
            }
        Array<String>* out = new Array();
        i32 put = at;
        for (i32 i = (i32)0; i < (i32)cur.count(); i = i + (i32)1)
            {
            if (i == from)
                {
                if (at > from)
                    {
                    put = put - (i32)1;
                    }
                continue;
                }
            out.add(cur.get((u32)i));
            }
        if (at >= (i32)0)
            {
            Array<String>* fin = new Array();
            for (i32 i = (i32)0; i <= (i32)out.count(); i = i + (i32)1)
                {
                if (i == put)
                    {
                    fin.add(String.withCString(ident));
                    }
                if (i < (i32)out.count())
                    {
                    fin.add(out.get((u32)i));
                    }
                }
            out = fin;
            }
        else if (from < (i32)0)
            {
            return; // from the grid to nowhere: nothing changes
            }
        bar.setItemIdentifiers(UXToolbarSheetView.join(out));
        }
    // ---- drawing ----
    u8* labelOf(u8* id)
        {
        if (UXStr.same(id, (u8*)"space"))
            {
            return (u8*)"Space";
            }
        if (UXStr.same(id, (u8*)"flex"))
            {
            return (u8*)"Flexible Space";
            }
        if (UXStr.same(id, (u8*)"sep"))
            {
            return (u8*)"Separator";
            }
        UXToolbarItem* it = bar.allowedItem(id);
        return it != (UXToolbarItem*)0 ? it.label : id;
        }
    void drawCell(UXGraphics* g, UXRect r, u8* id, bool lit)
        {
        g.fillRect(r, lit ? (i32)250 : (i32)0);
        g.fillRect(UXGeom.make(r.x, r.y, r.w, (i16)1), (i32)9);
        g.fillRect(UXGeom.make(r.x, (i16)(r.y + r.h - (i16)1), r.w, (i16)1), (i32)9);
        g.fillRect(UXGeom.make(r.x, r.y, (i16)1, r.h), (i32)9);
        g.fillRect(UXGeom.make((i16)(r.x + r.w - (i16)1), r.y, (i16)1, r.h), (i32)9);
        UXToolbarItem* it = bar.allowedItem(id);
        bool gapCell = it == (UXToolbarItem*)0;
        if (it != (UXToolbarItem*)0 && it.image != (UXImage*)0)
            {
            it.image.drawIn(g, UXGeom.make((i16)0, (i16)0, (i16)it.image.width(), (i16)it.image.height()),
                            UXGeom.make((i16)(r.x + (r.w - (i16)16) / (i16)2), (i16)(r.y + (i16)6), (i16)16, (i16)16), (i32)255);
            }
        else if (it != (UXToolbarItem*)0 && UXIcon.isKnown(it.icon))
            {
            UXIcon.draw(g, it.icon, (i32)(r.x + (r.w - (i16)16) / (i16)2), (i32)(r.y + (i16)6), (i32)1);
            }
        if (r.w > (i16)UXTBS_GAPW)
            {
            u8* l = self.labelOf(id);
            i32 lw = UXToolbar.tbSlen(l) * (i32)6;
            i32 lx = (i32)r.x + ((i32)r.w - lw) / (i32)2;
            g.drawText(l, (i16)(lx < (i32)r.x + (i32)2 ? (i32)r.x + (i32)2 : lx), (i16)(r.y + r.h - (i16)16), (i32)1, (i32)0);
            }
        else if (gapCell && UXStr.same(id, (u8*)"sep"))
            {
            g.fillRect(UXGeom.make((i16)(r.x + r.w / (i16)2), (i16)(r.y + (i16)6), (i16)1, (i16)(r.h - (i16)12)), (i32)9);
            }
        }
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        UXRect b = self.bounds();
        g.fillRect(UXGeom.make((i16)0, (i16)0, b.w, b.h), (i32)8);
        g.drawText((u8*)"Drag items onto the toolbar, along it to move them, or off it to remove them.", (i16)UXTBS_PAD, (i16)UXTBS_PAD, (i32)1, (i32)0);
        for (i32 i = (i32)0; i < (i32)palette.count(); i = i + (i32)1)
            {
            UXRect r = self.cellRect(i);
            u8* id = ((String*)palette.get((u32)i)).cString();
            if (UXToolbarSheetView.identWidth(id) == (i32)UXTBS_GAPW)
                {
                // a gap's cell names it under its small picture
                self.drawCell(g, UXGeom.make(r.x, r.y, r.w, r.h), id, false);
                }
            else
                {
                self.drawCell(g, r, id, bar.onBar(id));
                }
            }
        i32 t = self.barTop();
        g.drawText((u8*)"The toolbar:", (i16)UXTBS_PAD, (i16)(t - (i32)18), (i32)1, (i32)0);
        g.fillRect(UXGeom.make((i16)UXTBS_PAD, (i16)t, (i16)((i32)b.w - (i32)2 * (i32)UXTBS_PAD), (i16)UXTBS_BARH), (i32)0);
        Array<String>* cur = self.current();
        for (i32 i = (i32)0; i < (i32)cur.count(); i = i + (i32)1)
            {
            u8* id = ((String*)cur.get((u32)i)).cString();
            i32 x = self.barItemX(cur, i);
            self.drawCell(g, UXGeom.make((i16)x, (i16)(t + (i32)2), (i16)UXToolbarSheetView.identWidth(id), (i16)((i32)UXTBS_BARH - (i32)4)), id, i == dragFrom && dragIdent != (String*)0);
            }
        if (dragIdent != (String*)0 && dropAt >= (i32)0)
            {
            // where it would land: a mark between items
            i32 mx = self.barItemX(cur, dropAt) - (i32)3;
            g.fillRect(UXGeom.make((i16)mx, (i16)(t + (i32)2), (i16)2, (i16)((i32)UXTBS_BARH - (i32)4)), (i32)2);
            }
        if (dragIdent != (String*)0)
            {
            // the item under the pointer
            u8* id = dragIdent.cString();
            i32 w = UXToolbarSheetView.identWidth(id);
            self.drawCell(g, UXGeom.make((i16)(dragX - w / (i32)2), (i16)(dragY - (i32)UXTBS_CELLH / (i32)2), (i16)w, (i16)((i32)UXTBS_CELLH - (i32)4)), id, true);
            }
        }
    }

// The sheet's window: the view above, then "Reset to Defaults" and "Done".
class UXToolbarSheet : Object
    {
    weak : UXToolbar* bar; // the toolbar holds the sheet while it is open
    UXWindow* win;
    UXToolbarSheetView* view;
    UXButton* resetButton;
    UXButton* doneButton;
    void openFor(UXToolbar* t)
        {
        bar = t;
        view = new UXToolbarSheetView();
        view.setBar(t);
        i32 w = (i32)2 * (i32)UXTBS_PAD + (i32)UXTBS_COLS * (i32)UXTBS_CELLW;
        i32 h = view.barTop() + (i32)UXTBS_BARH + (i32)52;
        UXView* canvas = new UXView();
        win = new UXWindow();
        // a sheet on the toolbar's window where it has one (attached on macOS, owned elsewhere)
        UXWindow* parent = t.window();
        if (parent != (UXWindow*)0)
            {
            win.openSheet((u8*)"Customize Toolbar", UXGeom.make((i16)160, (i16)120, (i16)w, (i16)h), canvas, parent, (i32)UX_SHEET_FULL);
            }
        else
            {
            win.open((u8*)"Customize Toolbar", UXGeom.make((i16)160, (i16)120, (i16)w, (i16)h), canvas);
            }
        if (gApp != (UXApplication*)0)
            {
            gApp.addWindow(win);
            }
        canvas.addSubview(view, UXGeom.make((i16)0, (i16)0, (i16)w, (i16)(h - (i32)44)));
        resetButton = new UXButton();
        resetButton.setTitle((u8*)"Reset to Defaults");
        resetButton.setAction(&self.onReset);
        canvas.addSubview(resetButton, UXGeom.make((i16)UXTBS_PAD, (i16)(h - (i32)38), (i16)140, (i16)26));
        doneButton = new UXButton();
        doneButton.setTitle((u8*)"Done");
        doneButton.setAction(&self.onDone);
        canvas.addSubview(doneButton, UXGeom.make((i16)(w - (i32)UXTBS_PAD - (i32)90), (i16)(h - (i32)38), (i16)90, (i16)26));
        win.show();
        }
    void onReset(UXControl* c)
        {
        bar.resetToDefaults();
        view.setNeedsDisplay();
        }
    void onDone(UXControl* c)
        {
        self.close();
        }
    void close(void)
        {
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
        if (bar != (UXToolbar*)0)
            {
            bar.sheetClosed(self); // last: the toolbar may hold the only reference
            }
        }
    // The drawn sheet's view, for a test that drags in it.
    UXToolbarSheetView* sheetView(void)
        {
        return view;
        }
    UXWindow* window(void)
        {
        return win;
        }
    }
