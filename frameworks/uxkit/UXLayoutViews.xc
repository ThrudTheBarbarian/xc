// UXLayoutViews.xc — layout containers: views that draw nothing and hold their children in place.
// UXStack lays a row or a column, and is a live container in code and in rsc documents too: it lays out
// again when it is resized or a view in it is added, removed, hidden or shown.  UXFormGrid (label and
// field rows) and UXGrid (cells in N columns) are a JSON form's (UXRSC-JSON.md §3.3), arranged by
// UXRscLayout when the form loads; a form's UXStack is arranged there too, by the same arithmetic
// (UXStackArrange).
#import "UXView.xc"
#import "UXStackArrange.xc"

// One view in a stack, with the size it asks for.
class UXStackItem : Object
    {
    UXView* view;
    i32 w;        // its size along a row and across a column; and
    i32 h;        // its size along a column and across a row (a column asks a view that wraps instead)
    bool grows;   // takes the room left over, with distribution fill
    }

// A row or a column of views.  Each arranged view keeps the size it was added with (or set with
// setPreferredSize), and the stack places them: spacing apart, inside its insets, aligned across the
// stack and distributed along it (UXStackArrange says how).  A hidden view takes no room.  In a column,
// a view whose height depends on its width (preferredHeightFor: wrapped text) is as tall as it asks at
// the width it gets.  The stack lays out again when its frame changes and when a view is added,
// removed, hidden or shown; nested stacks follow their parents.  An arranged view's own autoresizing
// mask is cleared: the stack decides its frame.
class UXStack : UXView
    {
    i32 axis;          // UX_STACK_ROW or UX_STACK_COLUMN
    i32 spacing;
    i32 insetTop;
    i32 insetLeft;
    i32 insetBottom;
    i32 insetRight;
    i32 alignment;     // UX_STACK_ALIGN_*: fill (the default), start, centre, end
    i32 distribution;  // UX_STACK_DIST_*: natural (the default), equal, fill, spaced
    Array<UXStackItem>* items;
    void init(void)
        {
        super.init();
        axis = (i32)UX_STACK_COLUMN;
        spacing = (i32)8;
        alignment = (i32)UX_STACK_ALIGN_FILL;
        distribution = (i32)UX_STACK_DIST_NATURAL;
        items = new Array();
        }
    static UXStack* row(i32 spacing)
        {
        UXStack* s = new UXStack();
        s.axis = (i32)UX_STACK_ROW;
        s.spacing = spacing;
        return s;
        }
    static UXStack* column(i32 spacing)
        {
        UXStack* s = new UXStack();
        s.axis = (i32)UX_STACK_COLUMN;
        s.spacing = spacing;
        return s;
        }

    // ---- the arrangement -----------------------------------------------------------------------
    void setAxis(i32 a)
        {
        axis = a;
        self.relayout();
        }
    void setSpacing(i32 s)
        {
        spacing = s;
        self.relayout();
        }
    void setInsets(i32 top, i32 left, i32 bottom, i32 right)
        {
        insetTop = top;
        insetLeft = left;
        insetBottom = bottom;
        insetRight = right;
        self.relayout();
        }
    // The same inset on every side.
    void setPadding(i32 p)
        {
        self.setInsets(p, p, p, p);
        }
    void setAlignment(i32 a)
        {
        alignment = a;
        self.relayout();
        }
    void setDistribution(i32 d)
        {
        distribution = d;
        self.relayout();
        }

    // ---- arranged views ------------------------------------------------------------------------
    // Add v at the end, asking for w x h.  The stack must already be in a view tree (as for
    // addSubview).
    void addArrangedSubview(UXView* v, i32 w, i32 h)
        {
        self.insertArrangedSubview(v, w, h, (i32)items.count());
        }
    // Add v at position `at` (0 first; past the end appends).
    void insertArrangedSubview(UXView* v, i32 w, i32 h, i32 at)
        {
        if (v == (UXView*)0)
            {
            return;
            }
        self.addSubview(v, UXGeom.make((i16)0, (i16)0, (i16)w, (i16)h));
        self.arrangeAt(v, w, h, at);
        }
    // Arrange a view that is already a subview (a loaded document's), asking for its present size.
    void adoptArrangedSubview(UXView* v)
        {
        if (v == (UXView*)0 || v.superview != (UXView*)self)
            {
            return;
            }
        UXRect f = v.frame();
        self.arrangeAt(v, (i32)f.w, (i32)f.h, (i32)items.count());
        }
    void arrangeAt(UXView* v, i32 w, i32 h, i32 at)
        {
        if (self.itemIndex(v) >= (i32)0)
            {
            return;
            }
        UXStackItem* it = new UXStackItem();
        it.view = v;
        it.w = w;
        it.h = h;
        v.setAutoresizeMask((i32)0);
        if (at < (i32)0 || at >= (i32)items.count())
            {
            items.add(it);
            }
        else
            {
            items.insert((u32)at, it);
            }
        self.relayout();
        }
    // Stop arranging v.  It stays a subview, where it is; remove it from the stack with
    // removeFromSuperview as well to take it away.
    void removeArrangedSubview(UXView* v)
        {
        i32 k = self.itemIndex(v);
        if (k < (i32)0)
            {
            return;
            }
        items.removeAt((u32)k);
        self.relayout();
        }
    i32 arrangedCount(void)
        {
        return (i32)items.count();
        }
    UXView* arrangedAt(i32 i)
        {
        if (i < (i32)0 || i >= (i32)items.count())
            {
            return (UXView*)0;
            }
        return ((UXStackItem* ?)items.get((u32)i)).view;
        }
    // The size an arranged view asks for.
    void setPreferredSize(UXView* v, i32 w, i32 h)
        {
        i32 k = self.itemIndex(v);
        if (k < (i32)0)
            {
            return;
            }
        UXStackItem* it = (UXStackItem* ?)items.get((u32)k);
        it.w = w;
        it.h = h;
        self.relayout();
        }
    // With distribution fill, the views marked to grow share the room left over (else the last
    // view takes it).
    void setGrows(UXView* v, bool g)
        {
        i32 k = self.itemIndex(v);
        if (k < (i32)0)
            {
            return;
            }
        ((UXStackItem* ?)items.get((u32)k)).grows = g;
        self.relayout();
        }
    i32 itemIndex(UXView* v)
        {
        for (u32 i = (u32)0; i < items.count(); i = i + (u32)1)
            {
            if (((UXStackItem* ?)items.get(i)).view == v)
                {
                return (i32)i;
                }
            }
        return (i32)-1;
        }

    // ---- laying out ----------------------------------------------------------------------------
    void setFrame(UXRect f)
        {
        super.setFrame(f);
        self.relayout();
        }
    // A resize from the window (the springs-and-struts pass): the stack places its views itself.
    void resizeSubviews(i32 oldW, i32 oldH, i32 newW, i32 newH)
        {
        self.relayout();
        }
    void subviewDidChangeHidden(UXView* v)
        {
        if (self.itemIndex(v) >= (i32)0)
            {
            self.relayout();
            }
        }
    // Place the arranged views for the stack's present frame.
    void relayout(void)
        {
        if (owner == (UXViewTree*)0 || items == (Array<UXStackItem>*)0)
            {
            return;
            }
        Array<UXStackItem>* shown = new Array();
        for (u32 i = (u32)0; i < items.count(); i = i + (u32)1)
            {
            UXStackItem* it = (UXStackItem* ?)items.get(i);
            if (!it.view.isHidden())
                {
                shown.add(it);
                }
            }
        i32 n = (i32)shown.count();
        if (n == (i32)0)
            {
            return;
            }
        if (n > (i32)256)
            {
            n = (i32)256;
            }
        UXRect sf = self.frame();
        bool isRow = axis == (i32)UX_STACK_ROW;
        i32 across = isRow ? (i32)sf.h - insetTop - insetBottom : (i32)sf.w - insetLeft - insetRight;
        i32 mainSz[256];
        i32 crossSz[256];
        i32 grows[256];
        i32 fx[256];
        i32 fy[256];
        i32 fw[256];
        i32 fh[256];
        for (i32 i = (i32)0; i < n; i = i + (i32)1)
            {
            UXStackItem* it = (UXStackItem* ?)shown.get((u32)i);
            mainSz[i] = isRow ? it.w : it.h;
            crossSz[i] = isRow ? it.h : it.w;
            if (!isRow)
                {
                // a view that wraps: as tall as it asks at the width it gets
                i32 wrapH = it.view.preferredHeightFor(alignment == (i32)UX_STACK_ALIGN_FILL ? across : it.w);
                if (wrapH > (i32)0)
                    {
                    mainSz[i] = wrapH;
                    }
                }
            grows[i] = it.grows ? (i32)1 : (i32)0;
            }
        UXStackArrange.arrange(isRow, spacing, insetTop, insetLeft, insetBottom, insetRight, alignment, distribution,
                               (i32)sf.w, (i32)sf.h, n, &mainSz[0], &crossSz[0], &grows[0], &fx[0], &fy[0], &fw[0], &fh[0]);
        for (i32 i = (i32)0; i < n; i = i + (i32)1)
            {
            UXView* v = ((UXStackItem* ?)shown.get((u32)i)).view;
            UXRect old = v.frame();
            if ((i32)old.x == fx[i] && (i32)old.y == fy[i] && (i32)old.w == fw[i] && (i32)old.h == fh[i])
                {
                continue;
                }
            v.setFrame(UXGeom.make((i16)fx[i], (i16)fy[i], (i16)fw[i], (i16)fh[i]));
            // a view that is not a stack moves its own subviews by their masks, as a resize would
            if ((UXStack* ?)(Object*)v == (UXStack*)0 && ((i32)old.w != fw[i] || (i32)old.h != fh[i]))
                {
                v.resizeSubviews((i32)old.w, (i32)old.h, fw[i], fh[i]);
                }
            }
        self.setNeedsDisplay();
        }
    }

class UXFormGrid : UXView
    {
    }

class UXGrid : UXView
    {
    }

