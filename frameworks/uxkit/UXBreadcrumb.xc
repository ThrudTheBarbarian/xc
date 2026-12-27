// UXBreadcrumb.xc — a path/navigation breadcrumb widget (general, not just the desktop title bar).
//
// A horizontal row of clickable SEGMENTS ("Home > Documents > Reports") separated by a glyph.  App-
// drawn (kind == UXKindView) so it is identical on GEM / Win32 / AppKit.  When the segments do not fit
// the width it ELIDES the middle — keeps the first segment and as many trailing ones as fit, with an
// ellipsis between — exactly like Finder's path bar.  A click selects a segment and fires the action;
// the app reads selection() (and tagAt) to navigate, the way a table reports its selected row.
//
// The layout (segment rectangles + elision) and hit-testing are pure geometry, so they are unit-
// testable without a window; drawing and the absolute->local click conversion ride on the usual
// UXControl seam.  Text widths are ESTIMATED (charWidth) — a real backend can refine with metrics.
#import "UXView.xc"
#import "UXString.xc" // UXStr.keep: the strings it is given are its own copies
#import "UXControl.xc"
#import "UXGraphics.xc"
#import "UXGeometry.xc"
#import "UXEvent.xc"
#import "Array.xc"

class UXBreadcrumbSegment : Object
    {
    u8* ownTitle; // the copy of title this object keeps (freed with it)
    void dealloc(void)
        {
        UXStr.drop(ownTitle);
        }
    u8* title;
    i32 tag; // app payload (e.g. a node id) reported back on click
    i32 x;
    i32 w;        // laid-out position within the widget
    bool visible; // false when elided into the ellipsis
    void init(void)
        {
        title = (u8*)"";
        tag = (i32)0;
        x = (i32)0;
        w = (i32)0;
        visible = true;
        }
    }

    class UXBreadcrumb : UXControl
    {
    u8* ownSeparator; // the copy of separator this object keeps (freed with it)
    void dealloc(void)
        {
        UXStr.drop(ownSeparator);
        }
    Array<UXBreadcrumbSegment>* segments;
    i32 charWidth; // per-character width estimate
    i32 segPad;    // horizontal padding inside a segment
    i32 sepWidth;  // width taken by the separator glyph + its spacing
    u8* separator; // the glyph drawn between segments
    i32 selectedIndex;
    // elision state (set by layout)
    bool elided;
    bool showEllipsis;
    i32 ellipsisX;
    i32 ellipsisW;

    void init(void)
        {
        super.init();
        segments = new Array();
        charWidth = (i32)7;
        segPad = (i32)6;
        sepWidth = (i32)14;
        separator = (u8*)">";
        selectedIndex = (i32)-1;
        elided = false;
        showEllipsis = false;
        ellipsisX = (i32)0;
        ellipsisW = (i32)0;
        }
    // app-drawn on every backend
    UXKind kind(void)
        {
        return UXKindView;
        }

    // ---- model ---------------------------------------------------------------
    void addSegment(u8* title, i32 tag)
        {
        UXBreadcrumbSegment* s = new UXBreadcrumbSegment();
        s.ownTitle = UXStr.keep(title);
        s.title = s.ownTitle;
        s.tag = tag;
        segments.add(s);
        self.setNeedsDisplay();
        }
    void clear(void)
        {
        segments.removeAll();
        selectedIndex = (i32)-1;
        self.setNeedsDisplay();
        }
    i32 count(void)
        {
        return (i32)segments.count();
        }
    UXBreadcrumbSegment* segAt(i32 i)
        { return (UXBreadcrumbSegment* ?)segments.get((u32)i);
        }
    u8* titleAt(i32 i)
        {
        return self.segAt(i).title;
        }
    i32 tagAt(i32 i)
        {
        return self.segAt(i).tag;
        }
    i32 selection(void)
        {
        return selectedIndex;
        }
    void setSeparator(u8* s)
        {
        // only drawRect reads it, so the previous copy can go
        u8* old = ownSeparator;
        ownSeparator = UXStr.keep(s);
        separator = ownSeparator;
        UXStr.drop(old);
        self.setNeedsDisplay();
        }
    void setCharWidth(i32 w)
        {
        charWidth = w;
        self.setNeedsDisplay();
        }

    static i32 slen(u8* s)
        {
        i32 n = (i32)0;
        while (s[n] != (u8)0)
            {
            n = n + (i32)1;
            }
        return n;
        }
    // a string's width in the control font: measured by the backend once one is up, estimated
    // from charWidth without one (the layout tests run with no window)
    i32 textW(u8* t)
        {
        if (gDriver != (UXViewDriver*)0)
            {
            return (i32)gDriver.textWidth(t, (i32)0);
            }
        return (i32)((i32)charWidth * UXBreadcrumb.slen(t));
        }
    i32 naturalWidth(UXBreadcrumbSegment* s)
        {
        return (i32)((i32)segPad * (i32)2 + (i32)self.textW(s.title));
        }
    // where a separator starts: centred between text that ends at `from` and text that starts at `to`
    i32 sepX(i32 from, i32 to)
        {
        return (i32)(from + (to - from - (i32)self.textW(separator)) / (i32)2);
        }

    // ---- layout --------------------------------------------------------------
    // Place segments within `width`.  If they all fit (or there are <=2), lay them left to right.
    // Otherwise keep the first + an ellipsis + as many TRAILING segments as fit.
    void layout(i32 width)
        {
        showEllipsis = false;
        elided = false;
        i32 n = self.count();
        if (n == (i32)0)
            {
            return;
            }
        i32 total = (i32)0;
        for (i32 i = (i32)0; i < n; i = i + (i32)1)
            {
            total = total + (i32)self.naturalWidth(self.segAt(i));
            }
        total = total + (i32)sepWidth * (n - (i32)1);

        // everything fits
        if (total <= (i32)width || n <= (i32)2)
            {
            i32 x = (i32)0;
            for (i32 i = (i32)0; i < n; i = i + (i32)1)
                {
                UXBreadcrumbSegment* s = self.segAt(i);
                s.visible = true;
                s.x = x;
                s.w = self.naturalWidth(s);
                x = (i32)(x + s.w + (i < n - (i32)1 ? sepWidth : (i32)0));
                }
            return;
            }

        // elide the middle
        elided = true;
        showEllipsis = true;
        i32 ellW = (i32)((i32)self.textW((u8*)"...") + (i32)segPad);
        for (i32 i = (i32)1; i < n; i = i + (i32)1)
            {
            self.segAt(i).visible = false;
            }

        UXBreadcrumbSegment* first = self.segAt((i32)0);
        first.visible = true;
        first.x = (i32)0;
        first.w = self.naturalWidth(first);
        ellipsisX = (i32)(first.w + sepWidth);
        ellipsisW = ellW;

        // fit trailing segments from the end into the remaining width
        i32 avail = (i32)((i32)width - first.w - (i32)sepWidth - ellW - (i32)sepWidth);
        i32 acc = (i32)0;
        i32 j = n - (i32)1;
        while (j >= (i32)1)
            {
            i32 need = (i32)((i32)self.naturalWidth(self.segAt(j)) + (j < n - (i32)1 ? (i32)sepWidth : (i32)0));
            if ((i32)acc + (i32)need > (i32)avail)
                {
                break;
                }
            acc = (i32)(acc + need);
            self.segAt(j).visible = true;
            j = j - (i32)1;
            }
        // place the visible trailing segments after the ellipsis, left to right
        i32 x = (i32)(ellipsisX + ellW + sepWidth);
        for (i32 i = j + (i32)1; i < n; i = i + (i32)1)
            {
            UXBreadcrumbSegment* s = self.segAt(i);
            s.x = x;
            s.w = self.naturalWidth(s);
            x = (i32)(x + s.w + (i < n - (i32)1 ? sepWidth : (i32)0));
            }
        }

    // index of the visible segment whose laid-out box contains local x, else -1.
    i32 segmentAtLocalX(i32 lx)
        {
        for (i32 i = (i32)0; i < self.count(); i = i + (i32)1)
            {
            UXBreadcrumbSegment* s = self.segAt(i);
            if (s.visible && lx >= s.x && lx < (i32)(s.x + s.w))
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
        i32 lx = (i32)((i32)e.x - abs.x);
        i32 idx = self.segmentAtLocalX(lx);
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
        i32 n = self.count();
        i32 ty = (i32)((b.h - (i32)12) / (i32)2); // rough vertical centring for a 12px glyph
        i32 last = n - (i32)1;
        for (i32 i = (i32)0; i < n; i = i + (i32)1)
            {
            UXBreadcrumbSegment* s = self.segAt(i);
            if (!s.visible)
                {
                continue;
                }
            // the current (last) location draws darker; ancestors are a lighter "link" grey
            i32 ink = (i == last) ? (i32)1 : (i32)9;
            g.drawText(s.title, (i32)(s.x + segPad), ty, ink, (i32)0);
            // a separator after this segment if something visible follows it
            if (i < last)
                {
                i32 end = (i32)s.x + (i32)s.w - (i32)segPad; // where this segment's text ends
                if (self.showEllipsis && i == (i32)0)
                    {
                    // "..." takes ellipsisW from ellipsisX, its text half a pad in
                    i32 ex = (i32)ellipsisX + (i32)segPad / (i32)2;
                    i32 eEnd = ex + (i32)self.textW((u8*)"...");
                    i32 next = (i32)ellipsisX + (i32)ellipsisW + (i32)sepWidth + (i32)segPad;
                    g.drawText(separator, self.sepX(end, ex), ty, (i32)9, (i32)0);
                    g.drawText((u8*)"...", (i32)ex, ty, (i32)9, (i32)0);
                    g.drawText(separator, self.sepX(eEnd, next), ty, (i32)9, (i32)0);
                    }
                else
                    {
                    UXBreadcrumbSegment* nx = self.segAt(i + (i32)1);
                    g.drawText(separator, self.sepX(end, (i32)nx.x + (i32)segPad), ty, (i32)9, (i32)0);
                    }
                }
            }
        }
    }
