// UXCollectionView.xc — a grid of items (NSCollectionView in shape); the desktop icon view.
//
// Items of a fixed size flow left-to-right and wrap to new rows to fill the width — the layout the
// Finder desktop and any icon grid wants.  The grid arithmetic (how many columns fit, each item's
// rectangle, the total content height for scrolling) and hit-testing are pure geometry, so they are
// unit-tested without a window.  Multi-selection reuses IndexSet.  Drawing rides the UXControl seam.
#import "UXView.xc"
#import "UXString.xc" // UXStr.keep: the strings it is given are its own copies
#import "UXControl.xc"
#import "UXGraphics.xc"
#import "UXGeometry.xc"
#import "UXEvent.xc"
#import "IndexSet.xc"
#import "Array.xc"

class UXCollectionItem : Object
    {
    u8* ownLabel; // the copy of label this object keeps (freed with it)
    void dealloc(void)
        {
        UXStr.drop(ownLabel);
        }
    Object* obj;
    u8* label;
    i32 x;
    i32 y;
    i32 w;
    i32 h; // laid-out frame
    void init(void)
        {
        obj = (Object*)0;
        label = (u8*)"";
        x = (i32)0;
        y = (i32)0;
        w = (i32)0;
        h = (i32)0;
        }
    }

    class UXCollectionView : UXControl
    {
    Array<UXCollectionItem>* items;
    IndexSet* selected;
    i32 itemW;
    i32 itemH;
    i32 hGap;
    i32 vGap;
    i32 inset;
    i32 layoutCols; // columns from the last layout (for hit-testing)
    i32 contentHeight;

    void init(void)
        {
        super.init();
        items = new Array();
        selected = new IndexSet();
        itemW = (i32)64;
        itemH = (i32)64;
        hGap = (i32)16;
        vGap = (i32)16;
        inset = (i32)12;
        layoutCols = (i32)1;
        contentHeight = (i32)0;
        }
    UXKind kind(void)
        {
        return UXKindView;
        }

    // ---- model ---------------------------------------------------------------
    void addItem(Object* obj, u8* label)
        {
        UXCollectionItem* it = new UXCollectionItem();
        it.obj = obj;
        it.ownLabel = UXStr.keep(label);
        it.label = it.ownLabel;
        items.add(it);
        }
    void clear(void)
        {
        items.removeAll();
        selected.removeAllIndexes();
        }
    i32 count(void)
        {
        return (i32)items.count();
        }
    UXCollectionItem* itemAt(i32 i)
        { return (UXCollectionItem* ?)items.get((u32)i);
        }
    void setItemSize(i32 w, i32 h)
        {
        itemW = w;
        itemH = h;
        }
    void setSpacing(i32 h, i32 v)
        {
        hGap = h;
        vGap = v;
        }
    void setInset(i32 v)
        {
        inset = v;
        }

    // ---- layout --------------------------------------------------------------
    i32 columnsFor(i32 width)
        {
        i32 usable = (i32)width - (i32)inset * (i32)2;
        i32 step = (i32)itemW + (i32)hGap;
        i32 cols = step > (i32)0 ? (usable + (i32)hGap) / step : (i32)1; // n*itemW + (n-1)*hGap <= usable
        return cols < (i32)1 ? (i32)1 : cols;
        }
    void layout(i32 width)
        {
        i32 n = self.count();
        layoutCols = self.columnsFor(width);
        if (n == (i32)0)
            {
            contentHeight = (i32)0;
            return;
            }
        i32 stepX = (i32)itemW + (i32)hGap;
        i32 stepY = (i32)itemH + (i32)vGap;
        for (i32 i = (i32)0; i < n; i = i + (i32)1)
            {
            i32 r = i / layoutCols;
            i32 c = i % layoutCols;
            UXCollectionItem* it = self.itemAt(i);
            it.x = (i32)((i32)inset + c * stepX);
            it.y = (i32)((i32)inset + r * stepY);
            it.w = itemW;
            it.h = itemH;
            }
        i32 rows = (n + layoutCols - (i32)1) / layoutCols;
        contentHeight = (i32)inset * (i32)2 + rows * stepY - (i32)vGap;
        }
    i32 contentHeightFor(i32 width)
        {
        self.layout(width);
        return contentHeight;
        }

    // index of the item whose laid-out box contains (x,y), else -1 (gaps included).
    i32 itemAtPoint(i32 px, i32 py)
        {
        if (px < inset || py < inset)
            {
            return (i32)-1;
            }
        i32 stepX = (i32)itemW + (i32)hGap;
        i32 stepY = (i32)itemH + (i32)vGap;
        i32 c = ((i32)px - (i32)inset) / stepX;
        i32 r = ((i32)py - (i32)inset) / stepY;
        if (c >= layoutCols)
            {
            return (i32)-1;
            }
        i32 idx = r * layoutCols + c;
        if (idx < (i32)0 || idx >= self.count())
            {
            return (i32)-1;
            }
        UXCollectionItem* it = self.itemAt(idx);
        if (px >= it.x && px < (i32)(it.x + it.w) && py >= it.y && py < (i32)(it.y + it.h))
            {
            return idx;
            }
        return (i32)-1; // fell in the gap between items
        }

    // ---- selection (via IndexSet) -----------------------------------------
    void selectItem(i32 i)
        {
        selected.removeAllIndexes();
        selected.addIndex(i);
        }
    void addToSelection(i32 i)
        {
        selected.addIndex(i);
        }
    void toggleSelection(i32 i)
        {
        if (selected.containsIndex(i))
            {
            selected.removeIndex(i);
            }
        else
            {
            selected.addIndex(i);
            }
        }
    void deselectAll(void)
        {
        selected.removeAllIndexes();
        }
    bool isSelected(i32 i)
        {
        return selected.containsIndex(i);
        }
    i32 selectionCount(void)
        {
        return (i32)selected.count();
        }
    i32 firstSelected(void)
        {
        return selected.firstIndex();
        }

    // ---- interaction ---------------------------------------------------------
    void mouseDown(UXEvent* e)
        {
        if (!self.isEnabled())
            {
            return;
            }
        UXRect abs = self.absoluteFrame();
        i32 lx = (i32)((i32)e.x - abs.x);
        i32 ly = (i32)((i32)e.y - abs.y);
        i32 idx = self.itemAtPoint(lx, ly);
        if (idx >= (i32)0)
            {
            if ((e.modifiers & ((u16)UX_MOD_SHIFT | gUXCommandModifier)) != (u16)0)
                {
                self.toggleSelection(idx);
                }
            else
                {
                self.selectItem(idx);
                }
            self.setNeedsDisplay();
            self.fire();
            }
        else
            {
            self.deselectAll();
            self.setNeedsDisplay();
            }
        }

    // ---- drawing -------------------------------------------------------------
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        UXRect b = self.bounds();
        self.layout(b.w);
        for (i32 i = (i32)0; i < self.count(); i = i + (i32)1)
            {
            UXCollectionItem* it = self.itemAt(i);
            // only the items in the dirty rect: a long collection scrolled shows a screenful of
            // hundreds, and drawing the rest cost a whole frame per scroll step on Win32
            if (!UXGeom.intersects(UXGeom.make(it.x, it.y, it.w, it.h), dirty))
                {
                continue;
                }
            if (self.isSelected(i))
                {
                g.fillRect(UXGeom.make(it.x, it.y, it.w, it.h), (i32)250); // UX_PEN_SELECT
                }
            // Icon stand-in: a WHITE tile with a grey border, so it reads as an icon card on ANY backdrop.
            // (A flat pen-8 grey square vanished on the Win32 dialog-face window, which is the same grey.)
            i32 tx = (i32)(it.x + (i32)8);
            i32 ty = it.y;
            i32 tw = (i32)(it.w - (i32)16);
            i32 th = (i32)(it.h - (i32)16);
            g.fillRect(UXGeom.make(tx, ty, tw, th), (i32)0);                          // white tile
            g.fillRect(UXGeom.make(tx, ty, tw, (i32)1), (i32)9);                      // top edge
            g.fillRect(UXGeom.make(tx, (i32)(ty + th - (i32)1), tw, (i32)1), (i32)9); // bottom edge
            g.fillRect(UXGeom.make(tx, ty, (i32)1, th), (i32)9);                      // left edge
            g.fillRect(UXGeom.make((i32)(tx + tw - (i32)1), ty, (i32)1, th), (i32)9); // right edge
            g.drawText(it.label, it.x, (i32)(it.y + it.h - (i32)12), (i32)1, (i32)0);
            }
        }
    }
