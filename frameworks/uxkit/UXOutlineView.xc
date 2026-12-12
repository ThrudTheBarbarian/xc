// UXOutlineView.xc — a table whose rows have a hierarchy.
//
// It is an UXTableView, so everything the table already earned comes along unchanged:
// rows and cells are real GEM objects, GEM draws the cell text, objc_find hit-tests,
// the responder chain routes a cell click to its row, the AES runs the scrollbar, and
// OF_CLIPCHILDREN prunes the rows you cannot see.
//
// What an outline ADDS is exactly three things:
//
//   1. a datasource that speaks in ITEMS AND CHILDREN rather than rows and columns
//   2. a FLATTENING pass — the expanded tree becomes the list of visible rows
//   3. an indent, and a disclosure triangle that toggles a row open or shut
//
// The flattening is the whole idea. An outline view is not a tree widget; it is a table
// whose row list is DERIVED from a tree. Expanding a node re-derives the list. So there
// is no second drawing path, no second hit-test, and no second scrolling model — an
// outline row is a table row, and everything downstream of that already works.
//
// LIFETIME: as with UXTableView, valueForItem's string goes straight into ob_spec and is
// NOT copied. It must outlive the row.

#import "UXGem.xc"
#import "UXTableView.xc"
#import "UXIcon.xc"
#import "UXPainter.xc"
#import "UXTextLayout.xc"

// The datasource speaks in ITEMS. `item` is nil for the root, so one method serves both
// "what are the top-level rows?" and "what are this node's children?".
protocol UXOutlineDataSource
    {
    i32 numberOfChildren(UXOutlineView * o, Object * item);
    Object* childOfItem(UXOutlineView * o, Object * item, i32 i);
    bool isExpandable(UXOutlineView * o, Object * item);
    u8* valueForItem(UXOutlineView * o, Object * item, i32 col);
    // What a row carries when it is dragged out, onto one of the app's windows or another row
    // (UXApplication.setItemDropHandler); 0 for a row that is not dragged.  Where the backend
    // supports it (AppKit).
    optional u8* dragTextForItem(UXOutlineView * o, Object * item);
    // The source-list look (setSourceList): a row's badge, such as an unread count, shown at its
    // right (0 or "" for none); whether a row is a group heading ("Favourites", an account), drawn
    // small and bold, never selected; and the name of the UXIcon in front of its title (0 for none).
    optional u8* badgeForItem(UXOutlineView * o, Object * item);
    optional bool isGroupItem(UXOutlineView * o, Object * item);
    optional u8* iconForItem(UXOutlineView * o, Object * item);
    // As a table's: an item's own row height, a view for its cell (reuse: the cell's last view, or 0),
    // styled text for its cell.
    optional i16 heightOfItem(UXOutlineView * o, Object * item);
    optional UXView* viewForItem(UXOutlineView * o, Object * item, i32 col, UXView * reuse);
    optional AttributedString* attributedValueForItem(UXOutlineView * o, Object * item, i32 col);
    // An item's context menu, as a table's menuForRow: on a secondary click (a long press), or from the
    // keyboard for the selected item.  0 for none.
    optional UXMenu* menuForItem(UXOutlineView * o, Object * item);
    // A key while the outline has the keyboard, as UXTableDelegate.tableKey: true when the app took it.
    optional bool outlineKey(UXOutlineView * o, UXEvent * e);
    }

#define UX_INDENT 12 // px per level
#define UX_TRI 8     // the disclosure triangle's box
#define UX_SL_ROW 24     // a source list's row height
#define UX_SL_ICON 20    // the room an icon takes in front of a title
#define UX_SL_BADGE 11   // a badge's text size

// One visible line: the item, how deep it sits, and whether it is open.
class UXOutlineNode : Object
    {
    Object* item;
    i32 level;
    bool expandable;
    bool expanded;
    void init(void)
        {
        item = (Object*)0;
        level = (i32)0;
        expandable = false;
        expanded = false;
        }
    // Factory: keeps the `new` out of flatten()'s loop (the compiler warns on new-in-a-loop even though
    // the node is kept by the `nodes` array).
    static UXOutlineNode* make(Object* it, i32 lv, bool exp, bool open)
        {
        UXOutlineNode* n = new UXOutlineNode();
        n.item = it;
        n.level = lv;
        n.expandable = exp;
        n.expanded = open;
        return n;
        }
    }

    // A row that draws a disclosure triangle, and toggles when you hit it.
    class UXOutlineRow : UXTableRow
    {
    weak : UXOutlineView* outline;
    void init(void)
        {
        super.init();
        outline = (UXOutlineView*)0;
        }

    void drawRect(UXGraphics* g, UXRect dirty)
        {
        if (outline != (UXOutlineView*)0 && outline.sourceList)
            {
            self.drawSourceList(g);
            return;
            }
        super.drawRect(g, dirty); // the selected-row background
        if (outline == (UXOutlineView*)0)
            {
            return;
            }

        UXOutlineNode* n = outline.nodeAt(row);
        if (n == (UXOutlineNode*)0)
            {
            return;
            }
        if (!n.expandable)
            {
            return;
            }

        // The triangle sits in the indent gutter this row's level bought it.
        i16 h = self.bounds().h;
        i16 x = (i16)((i32)n.level * (i32)UX_INDENT + (i32)2);
        i16 y = (i16)((i32)h / (i32)2 - (i32)UX_TRI / (i32)2);

        // ▼
        if (n.expanded)
            {
            g.fillTriangle(x, y,
                           (i16)(x + UX_TRI), y,
                           (i16)(x + UX_TRI / 2), (i16)(y + UX_TRI), (i32)1);
            }
        // ▶
        else
            {
            g.fillTriangle(x, y,
                           (i16)(x + UX_TRI), (i16)(y + UX_TRI / 2),
                           x, (i16)(y + UX_TRI), (i32)1);
            }
        }

    // The source-list look: the sidebar's tint, a rounded selection, a chevron, the icon, the badge.
    // The title is the cell's (configureRow places it after the icon and styles a group heading).
    void drawSourceList(UXGraphics* g)
        {
        UXRect b = self.bounds();
        g.fillRectRGB(b, (i32)236, (i32)236, (i32)238);
        UXOutlineNode* n = outline.nodeAt(row);
        if (n == (UXOutlineNode*)0)
            {
            return;
            }
        bool group = outline.isGroupRow(row);
        if (!group && table != (UXTableView*)0 && table.isRowSelected(row))
            {
            UXPainter.fillRoundRectRGB(g, UXGeom.make((i16)4, (i16)1, (i16)(b.w - (i16)8), (i16)(b.h - (i16)2)), (i32)6,
                                       (i32)205, (i32)205, (i32)210);
            }
        i32 x = n.level * (i32)UX_INDENT + (i32)6;
        i32 cy = (i32)b.h / (i32)2;
        if (n.expandable)
            {
            // a chevron, pointing down when open
            if (n.expanded)
                {
                UXIcon.ln(g, x, cy - (i32)2, x + (i32)4, cy + (i32)2, (i32)8);
                UXIcon.ln(g, x + (i32)4, cy + (i32)2, x + (i32)8, cy - (i32)2, (i32)8);
                }
            else
                {
                UXIcon.ln(g, x + (i32)2, cy - (i32)4, x + (i32)6, cy, (i32)8);
                UXIcon.ln(g, x + (i32)6, cy, x + (i32)2, cy + (i32)4, (i32)8);
                }
            }
        x = x + (i32)UX_TRI + (i32)4;
        u8* icon = outline.rowIcon(row);
        if (!group && icon != (u8*)0)
            {
            UXIcon.draw(g, icon, x, cy - (i32)8, (i32)1);
            }
        u8* badge = outline.rowBadge(row);
        if (badge != (u8*)0)
            {
            i32 tw = UXTextLayout.spanWidth(badge, (i32)0, UXTextLayout.slen(badge), (i32)UX_SL_BADGE);
            i32 bw = tw + (i32)12;
            if (bw < (i32)20)
                {
                bw = (i32)20;
                }
            i32 bx = (i32)b.w - bw - (i32)10;
            UXPainter.fillRoundRectRGB(g, UXGeom.make((i16)bx, (i16)(cy - (i32)8), (i16)bw, (i16)16), (i32)8,
                                       (i32)196, (i32)196, (i32)200);
            g.drawTextFontRGBA(badge, (i16)(bx + (bw - tw) / (i32)2), (i16)(cy - (i32)7), (u8*)0, (i32)UX_SL_BADGE,
                               (i32)600, false, (i32)70, (i32)70, (i32)76, (i32)255);
            }
        }

    // A click in the triangle's gutter toggles; anywhere else selects, as a table row does.
    //
    // The click arrives here even when it landed on a CELL, because a cell does not handle
    // mouseDown — so `e.x` may be inside a child, and the test has to be against the row's
    // own absolute frame rather than against whatever got hit.
    void mouseDown(UXEvent* e)
        {
        // a source list's group heading is never selected: a click opens or closes it
        if (outline != (UXOutlineView*)0 && outline.sourceList && outline.isGroupRow(row))
            {
            UXOutlineNode* gn = outline.nodeAt(row);
            if (gn != (UXOutlineNode*)0 && gn.expandable)
                {
                outline.toggleRow(row);
                }
            return;
            }
        if (outline != (UXOutlineView*)0)
            {
            UXOutlineNode* n = outline.nodeAt(row);
            if (n != (UXOutlineNode*)0 && n.expandable)
                {
                UXRect f = self.absoluteFrame();
                i16 gx = (i16)(f.x + (i16)((i32)n.level * (i32)UX_INDENT));
                if (e.x >= gx && e.x < (i16)(gx + (i16)(UX_TRI + (i16)4)))
                    {
                    outline.toggleRow(row);
                    return; // the toggle CONSUMES the click
                    }
                }
            }
        super.mouseDown(e); // otherwise: select, exactly as a table row
        }
    }

    class UXOutlineView : UXTableView
    {
    weak : UXOutlineDataSource* outlineSource;
    Array<UXOutlineNode>* nodes; // UXOutlineNode, one per VISIBLE line
    Array* expandedItems;        // items the user has opened — survives a re-flatten
    bool sourceList;             // the sidebar look (setSourceList)

    void init(void)
        {
        super.init();
        sourceList = false;
        outlineSource = (UXOutlineDataSource*)0;
        nodes = new Array();
        expandedItems = new Array();
        }

    // The source-list look, as a mail client's or a file browser's sidebar: no grid or header, a
    // tinted background, taller rows, a rounded selection, group headings, icons and badges (from
    // the data source's optional badgeForItem / isGroupItem / iconForItem).  A native outline takes
    // the platform's own sidebar style where there is one.
    void setSourceList(bool on)
        {
        sourceList = on;
        self.setShowsHeader(!on);
        if (on)
            {
            self.setRowHeight((i16)UX_SL_ROW);
            }
        self.loadIfShown();
        }
    // The app's own key hook: the source's outlineKey, then the table delegate's tableKey.
    bool appTakesKey(UXEvent* e)
        {
        if (outlineSource != (UXOutlineDataSource*)0)
            {
            callback f bool(UXOutlineView * o, UXEvent * e) = &outlineSource.outlineKey;
            if (f && f(self, e))
                {
                return true;
                }
            }
        return super.appTakesKey(e);
        }
    // Scroll the least that brings item's row into view (its parents must be expanded); false when the
    // item has no visible row.
    bool scrollItemToVisible(Object* item)
        {
        i32 r = self.rowForItem((pointer)item);
        if (r < (i32)0)
            {
            return false;
            }
        self.scrollRowToVisible(r);
        return true;
        }
    // A row's context menu: its item's (menuForItem).
    UXMenu* rowMenu(i32 r)
        {
        UXOutlineNode* n = self.nodeAt(r);
        if (n == (UXOutlineNode*)0 || outlineSource == (UXOutlineDataSource*)0)
            {
            return (UXMenu*)0;
            }
        callback f UXMenu*(UXOutlineView * o, Object * item) = &outlineSource.menuForItem;
        if (!f)
            {
            return (UXMenu*)0;
            }
        return f(self, n.item);
        }
    u8* rowBadge(i32 r)
        {
        UXOutlineNode* n = self.nodeAt(r);
        if (n == (UXOutlineNode*)0 || outlineSource == (UXOutlineDataSource*)0)
            {
            return (u8*)0;
            }
        callback f u8*(UXOutlineView * o, Object * item) = &outlineSource.badgeForItem;
        if (!f)
            {
            return (u8*)0;
            }
        u8* b = f(self, n.item);
        return b != (u8*)0 && b[0] != (u8)0 ? b : (u8*)0;
        }
    bool isGroupRow(i32 r)
        {
        UXOutlineNode* n = self.nodeAt(r);
        if (n == (UXOutlineNode*)0 || outlineSource == (UXOutlineDataSource*)0)
            {
            return false;
            }
        callback f bool(UXOutlineView * o, Object * item) = &outlineSource.isGroupItem;
        return f ? f(self, n.item) : false;
        }
    u8* rowIcon(i32 r)
        {
        UXOutlineNode* n = self.nodeAt(r);
        if (n == (UXOutlineNode*)0 || outlineSource == (UXOutlineDataSource*)0)
            {
            return (u8*)0;
            }
        callback f u8*(UXOutlineView * o, Object * item) = &outlineSource.iconForItem;
        return f ? f(self, n.item) : (u8*)0;
        }
    // ---- per-row heights, views and styled text, from the items --------------------------------
    i32 heightFor(i32 r)
        {
        UXOutlineNode* n = self.nodeAt(r);
        callback f i16(UXOutlineView * o, Object * item) = &outlineSource.heightOfItem;
        if (outlineSource == (UXOutlineDataSource*)0 || !f || n == (UXOutlineNode*)0)
            {
            return (i32)rowHeight;
            }
        return (i32)f(self, n.item);
        }
    bool variableHeights(void)
        {
        callback f i16(UXOutlineView * o, Object * item) = &outlineSource.heightOfItem;
        if (!f) // (a callback is never an operand of && here: wasm32 misreads one, #1123)
            {
            return false;
            }
        return outlineSource != (UXOutlineDataSource*)0;
        }
    UXView* cellViewFor(i32 r, i32 c, UXView* reuse)
        {
        UXOutlineNode* n = self.nodeAt(r);
        callback f UXView*(UXOutlineView * o, Object * item, i32 col, UXView * reuse) = &outlineSource.viewForItem;
        if (outlineSource == (UXOutlineDataSource*)0 || !f || n == (UXOutlineNode*)0)
            {
            return (UXView*)0;
            }
        return f(self, n.item, c, reuse);
        }
    AttributedString* cellRichFor(i32 r, i32 c)
        {
        UXOutlineNode* n = self.nodeAt(r);
        callback f AttributedString*(UXOutlineView * o, Object * item, i32 col) = &outlineSource.attributedValueForItem;
        if (outlineSource == (UXOutlineDataSource*)0 || !f || n == (UXOutlineNode*)0)
            {
            return (AttributedString*)0;
            }
        return f(self, n.item, c);
        }
    // For a native outline: the same, by item.
    u8* nativeItemBadge(pointer item)
        {
        callback f u8*(UXOutlineView * o, Object * item) = &outlineSource.badgeForItem;
        if (outlineSource == (UXOutlineDataSource*)0 || !f || item == (pointer)0)
            {
            return (u8*)0;
            }
        u8* b = f(self, (Object*)item);
        return b != (u8*)0 && b[0] != (u8)0 ? b : (u8*)0;
        }
    i32 nativeItemIsGroup(pointer item)
        {
        callback f bool(UXOutlineView * o, Object * item) = &outlineSource.isGroupItem;
        if (!f || outlineSource == (UXOutlineDataSource*)0 || item == (pointer)0) // (a callback is never an operand of && here: wasm32 misreads one, #1123)
            {
            return (i32)0;
            }
        return f(self, (Object*)item) ? (i32)1 : (i32)0;
        }
    u8* nativeItemIcon(pointer item)
        {
        callback f u8*(UXOutlineView * o, Object * item) = &outlineSource.iconForItem;
        if (!f || outlineSource == (UXOutlineDataSource*)0 || item == (pointer)0) // (a callback is never an operand of && here: wasm32 misreads one, #1123)
            {
            return (u8*)0;
            }
        return f(self, (Object*)item);
        }
    i32 nativeIsSourceList(void)
        {
        return sourceList ? (i32)1 : (i32)0;
        }

    void setOutlineSource(UXOutlineDataSource* d)
        {
        outlineSource = d;
        self.loadIfShown();
        }
    bool hasSource(void)
        {
        return outlineSource != (UXOutlineDataSource*)0;
        }

    // Native tables (win32 SysListView32 / AppKit NSTableView) pull rows from these, not the subtree.
    // Feed them the flattened item list, so a native backend shows the visible tree as a flat list
    // (no triangles/indent — a proper native tree control, SysTreeView32 / NSOutlineView, is the next
    // step).  nativeRowCount -> countRows() re-flattens; the driver reads text right after.
    u8* nativeCellText(i32 row, i32 col)
        {
        UXOutlineNode* n = self.nodeAt(row);
        if (n == (UXOutlineNode*)0 || outlineSource == (UXOutlineDataSource*)0)
            {
            return (u8*)"";
            }
        return outlineSource.valueForItem(self, n.item, col);
        }

    // ---- native TREE bridge (win32 SysTreeView32 / AppKit NSOutlineView) ------
    // The native control is item-based, exactly like the datasource — so it asks these, passing an
    // opaque item pointer (the app's node, boxed by the shim) back down.  item == 0 is the root.
    i32 nativeIsOutline(void)
        {
        return (i32)1;
        }
    i32 nativeChildren(pointer item)
        {
        return outlineSource == (UXOutlineDataSource*)0 ? (i32)0
                                                        : outlineSource.numberOfChildren(self, (Object*)item);
        }
    pointer nativeChild(pointer item, i32 i)
        {
        return outlineSource == (UXOutlineDataSource*)0 ? (pointer)0
                                                        : (pointer)outlineSource.childOfItem(self, (Object*)item, i);
        }
    i32 nativeExpandable(pointer item)
        {
        return (outlineSource != (UXOutlineDataSource*)0 && outlineSource.isExpandable(self, (Object*)item))
                   ? (i32)1
                   : (i32)0;
        }
    u8* nativeItemValue(pointer item, i32 col)
        {
        return outlineSource == (UXOutlineDataSource*)0 ? (u8*)""
                                                        : outlineSource.valueForItem(self, (Object*)item, col);
        }
    // The native control expanded/collapsed an item: record it AND re-flatten, so the neutral row
    // list matches the native visible order (native selection is reported by row, mapped through it).
    void nativeDidExpand(pointer item, i32 on)
        {
        // the native tree opening what the model already has open (as it is made, it opens the model's
        // open items) changes nothing: re-flattening then would throw away a selection the app made
        if (self.isExpanded((Object*)item) == (on != (i32)0))
            {
            return;
            }
        self.setExpanded((Object*)item, on != (i32)0);
        // The rows changed under the native tree: rebuild the shadow rows now (a cell's view and a
        // row's height are asked of them, and the native tree asks for the new rows straight away),
        // and the scroll height with them.  The native tree reloads on the next display, open as the
        // user left it.
        self.reloadData();
        }
    u8* nativeDragText(pointer item)
        {
        if (outlineSource == (UXOutlineDataSource*)0)
            {
            return (u8*)0;
            }
        callback f u8*(UXOutlineView * o, Object * item) = &outlineSource.dragTextForItem;
        if (!f)
            {
            return (u8*)0;
            }
        return f(self, (Object*)item);
        }
    // The item under point (x, y) of the window's content, or 0: what a drag let go there is over.
    // A native outline is asked; one the toolkit draws answers from its own rows.
    Object* itemAtWindowPoint(i32 x, i32 y)
        {
        if (owner == (UXViewTree*)0)
            {
            return (Object*)0;
            }
        callback f pointer(i32 handle, i32 node, i32 x, i32 y) = &gDriver.outlineItemAt;
        if (f)
            {
            return (Object*)f(owner.winHandle, (i32)index, x, y);
            }
        UXRect a = self.absoluteFrame();
        if (x < (i32)a.x || x >= (i32)a.x + (i32)a.w || y < (i32)a.y || y >= (i32)a.y + (i32)a.h || owner.hiddenOf(index))
            {
            return (Object*)0;
            }
        UXOutlineNode* n = self.nodeAt(self.rowAtWindowY((i16)y));
        return n != (UXOutlineNode*)0 ? n.item : (Object*)0;
        }
    // A drawn row's drag carries what the source says, and reports where it began.
    u8* rowDragText(i32 row)
        {
        UXOutlineNode* n = self.nodeAt(row);
        return n != (UXOutlineNode*)0 ? self.nativeDragText((pointer)n.item) : (u8*)0;
        }
    bool reportsDragStart(void)
        {
        return true;
        }
    i32 nativeIsItemExpanded(pointer item)
        {
        return self.isExpanded((Object*)item) ? (i32)1 : (i32)0;
        }
    // Win32's TreeView reports selection by item (its lParam); map it back to the flattened row so the
    // same applyNativeSelection the list uses fires the delegate unchanged.  -1 if not visible.
    i32 rowForItem(pointer item)
        {
        for (u16 i = (u16)0; i < nodes.count(); i = i + (u16)1)
            {
            if ((pointer)((UXOutlineNode* ?)nodes.get(i)).item == item)
                {
                return (i32)i;
                }
            }
        return (i32)-1;
        }

    UXOutlineNode* nodeAt(i32 r)
        {
        if (r < (i32)0 || r >= (i32)nodes.count())
            {
            return (UXOutlineNode*)0;
            }
        return (UXOutlineNode* ?)nodes.get((u16)r);
        }

    i32 visibleCount(void)
        {
        return (i32)nodes.count();
        }

    // Expansion is remembered against the ITEM, not against a row index — a row index is
    // meaningless the moment anything above it opens or shuts.
    bool isExpanded(Object* item)
        {
        for (u16 i = (u16)0; i < expandedItems.count(); i++)
            {
            if (expandedItems.get(i) == item)
                {
                return true;
                }
            }
        return false;
        }

    void setExpanded(Object* item, bool open)
        {
        for (u16 i = (u16)0; i < expandedItems.count(); i++)
            {
            if (expandedItems.get(i) == item)
                {
                if (!open)
                    {
                    expandedItems.removeAt(i);
                    }
                return; // already in the right state
                }
            }
        if (open)
            {
            expandedItems.add(item);
            }
        }

    // THE FLATTENING.  Walk the item tree, and emit a line for every item whose ancestors
    // are all open.  This is the only place the hierarchy exists; everything downstream
    // sees a flat list of rows, which is precisely why it all still works.
    void flatten(Object* item, i32 level)
        {
        i32 n = outlineSource.numberOfChildren(self, item);
        for (i32 i = (i32)0; i < n; i++)
            {
            Object* child = outlineSource.childOfItem(self, item, i);

            bool exp = outlineSource.isExpandable(self, child);
            UXOutlineNode* node = UXOutlineNode.make(child, level, exp, exp && self.isExpanded(child));
            nodes.add(node);

            // depth-first
            if (node.expanded)
                {
                self.flatten(child, level + (i32)1);
                }
            }
        }

    // ---- the three hooks.  Everything else is UXTableView's, unchanged. --------

    // Re-derive the visible line list from the item tree.  This is where the hierarchy
    // lives, and it is the ONLY place it lives.
    i32 countRows(void)
        {
        if (outlineSource == (UXOutlineDataSource*)0)
            {
            return (i32)0;
            }

        // removeAll(), not `nodes = new Array()`: reloading a table should not churn the heap.
        nodes.removeAll();
        self.flatten((Object*)0, (i32)0); // nil item = the root
        return (i32)nodes.count();
        }

    UXTableRow* newRow(void)
        {
        UXOutlineRow* r = new UXOutlineRow();
        r.outline = self;
        return r;
        }

    // Like the table's, but the first column is pushed right by this row's depth, leaving
    // the gutter the disclosure triangle draws into.
    void configureRow(UXTableRow* rv, i32 r)
        {
        UXOutlineNode* node = self.nodeAt(r);
        if (node == (UXOutlineNode*)0)
            {
            return;
            }

        i32 ncols = (i32)columns.count();
        i16 cx = (i16)0;
        for (i32 c = (i32)0; c < ncols; c++)
            {
            UXTableColumn* col = (UXTableColumn* ?)columns.get((u16)c);
            i16 ind = (i32)c == (i32)0
                          ? (i16)((i32)node.level * (i32)UX_INDENT + (i32)UX_TRI + (i32)4)
                          : (i16)0;
            if (sourceList && (i32)c == (i32)0)
                {
                // after the chevron and the icon, short of the badge
                bool grp = self.isGroupRow(r);
                ind = (i16)((i32)node.level * (i32)UX_INDENT + (i32)UX_TRI + (i32)10 +
                            (!grp && self.rowIcon(r) != (u8*)0 ? (i32)UX_SL_ICON : (i32)0));
                UXTableCell* gc = (UXTableCell* ?)rv.subviews.get((u16)c);
                gc.style = grp ? (i32)UX_CELL_GROUP : (i32)UX_CELL_PLAIN;
                }

            UXTableCell* cell = (UXTableCell* ?)rv.subviews.get((u16)c);
            owner.setFrameOf(cell.index, UXGeom.make((i16)(cx + ind), (i16)0,
                                                     (i16)(col.width - ind), (i16)self.rowHeightAt(r)));
            cell.text = outlineSource.valueForItem(self, node.item, c); // custom-drawn cell (not spec)
            self.configureCellContent(cell, r, c);
            cx = (i16)(cx + col.width);
            }
        }

    // ---- the mobile native list (UITableView / ListView): flattened rows, indented ----
    i32 nativeRowLevel(i32 r)
        {
        UXOutlineNode* n = self.nodeAt(r);
        return n == (UXOutlineNode*)0 ? (i32)0 : n.level;
        }
    i32 nativeRowDisclosure(i32 r)
        {
        UXOutlineNode* n = self.nodeAt(r);
        if (n == (UXOutlineNode*)0 || !n.expandable)
            {
            return (i32)0;
            }
        return n.expanded ? (i32)3 : (i32)1;
        }
    // The disclosure control was tapped: open or shut the item (the selection, by row, is the
    // table's; it is left alone, as the drawn outline's triangle leaves it).
    void nativeToggleRow(i32 r)
        {
        self.toggleRow(r);
        }

    void toggleRow(i32 r)
        {
        UXOutlineNode* n = self.nodeAt(r);
        if (n == (UXOutlineNode*)0 || !n.expandable)
            {
            return;
            }
        self.setExpanded(n.item, !n.expanded);
        self.reloadData(); // re-derive: the visible rows have changed
        }
    }
