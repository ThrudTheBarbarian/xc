// UXScrollView.xc — a generic vertical scroller: a clipped viewport over a taller DOCUMENT view, with
// an optional pinned header strip and a scrollbar (track + up/down arrows + a draggable thumb).
//
// This is the reusable machinery that UXTableView (and, next, UXOutlineView) sits on: put a tall view
// in the document, tell the scroller how tall it is, and it clips + scrolls it — wheel, arrows, paging,
// thumb-drag, all live.  GEM draws the bar itself; win32/AppKit overlay a native table over the whole
// thing and never draw this subtree (their draw walk bails at UXKindTable), so the custom bar is the
// GEM box path's business only.
//
// The document is MOVED, not re-laid-out: scrolling sets the document view's y to -scrollOffset and the
// clip view cuts it to the viewport, so a client's content keeps fixed coordinates and objc_find still
// hit-tests it where it's drawn (the same trick UXWindow uses for whole-window scroll).
#import "UXView.xc"
#import "UXEvent.xc"
#import "UXGraphics.xc"
#import "UXShapePath.xc"
#import "UXPainter.xc"   // a rounded panel's edge
#import "UXApplication.xc" // gApp — to repaint mid thumb-drag (the run loop is parked then)

// The scrollbar widget.  Generic: it reads its geometry from an UXScrollView and drives it.
class UXScrollbar : UXView
    {
    weak : UXScrollView* scroll;
    // Where the backend draws the bar itself (GEM's G_SCROLL), its geometry: the arrow caps' heights
    // and the shortest thumb, with the thumb sized and placed in permille as the backend does, so a
    // press acts on the part drawn under it.  -1: the toolkit's own square caps and 20px thumb.
    i32 capTop;
    i32 capBottom;
    i32 minThumb;
    void init(void)
        {
        super.init();
        scroll = (UXScrollView*)0;
        capTop = (i32)-1;
        capBottom = (i32)-1;
        minThumb = (i32)20;
        }
    UXKind kind(void)
        {
        return UXKindView;
        }
    // the driver reads the bar's state off its peer (GEM draws it from that)
    void attachTo(UXViewTree* t, UXRect frame)
        {
        super.attachTo(t, frame);
        t.setPeerOf(index, (pointer)self);
        }
    void setNativeGeometry(i32 top, i32 bottom, i32 shortest)
        {
        capTop = top;
        capBottom = bottom;
        minThumb = shortest;
        }
    bool drawnNatively(void)
        {
        return capTop >= (i32)0;
        }
    // how much of the document shows, and how far it is scrolled, in permille (1..1000, 0..1000)
    i32 pagePermille(void)
        {
        i32 content = scroll.contentPx();
        i32 p = content > (i32)0 ? (i32)self.bounds().h * (i32)1000 / content : (i32)1000;
        return p < (i32)1 ? (i32)1 : (p > (i32)1000 ? (i32)1000 : p);
        }
    i32 valuePermille(void)
        {
        i32 mo = scroll.maxScroll();
        return mo > (i32)0 ? scroll.scrollPx() * (i32)1000 / mo : (i32)0;
        }

    // Arrow boxes at each end (square, or the backend's caps); the thumb rides the track between them.
    i16 arrowH(void)
        {
        return capTop >= (i32)0 ? (i16)capTop : self.bounds().w;
        }
    i16 arrowBottomH(void)
        {
        return capBottom >= (i32)0 ? (i16)capBottom : self.bounds().w;
        }
    i32 trackTop(void)
        {
        return (i32)self.arrowH();
        }
    i32 trackH(void)
        {
        return (i32)self.bounds().h - (i32)self.arrowH() - (i32)self.arrowBottomH();
        }
    i32 thumbH(void)
        {
        i32 content = scroll.contentPx();
        i32 view = (i32)self.bounds().h;
        i32 tr = self.trackH();
        if (content <= (i32)0 || tr <= (i32)0)
            {
            return tr;
            }
        i32 th = self.drawnNatively() ? tr * self.pagePermille() / (i32)1000 : tr * view / content;
        if (th < minThumb)
            {
            th = minThumb;
            }
        if (th > tr)
            {
            th = tr;
            }
        return th;
        }
    i32 thumbY(void)
        {
        i32 mo = scroll.maxScroll();
        i32 span = self.trackH() - self.thumbH();
        if (self.drawnNatively())
            {
            return self.trackTop() + span * self.valuePermille() / (i32)1000;
            }
        return self.trackTop() + (mo > (i32)0 ? span * scroll.scrollPx() / mo : (i32)0);
        }

    void drawRect(UXGraphics* g, UXRect dirty)
        {
        if (scroll == (UXScrollView*)0)
            {
            return;
            }
        UXRect b = self.bounds();
        i16 aw = self.arrowH();
        g.fillRect(b, (i32)9);                           // mid-grey track
        g.drawLine((i16)0, (i16)0, (i16)0, b.h, (i32)1); // rule on the left edge
        i16 cx = (i16)(b.w / (i16)2);
        g.fillTriangle(cx, (i16)4, (i16)(cx - (i16)4), (i16)(aw - (i16)5),
                       (i16)(cx + (i16)4), (i16)(aw - (i16)5), (i32)1); // up arrow
        i16 dtop = (i16)((i32)b.h - (i32)aw);
        g.fillTriangle(cx, (i16)((i32)b.h - (i32)5), (i16)(cx - (i16)4), (i16)((i32)dtop + (i32)4),
                       (i16)(cx + (i16)4), (i16)((i32)dtop + (i32)4), (i32)1); // down arrow
        g.drawLine((i16)0, aw, b.w, aw, (i32)1);
        g.drawLine((i16)0, dtop, b.w, dtop, (i32)1);
        // fits: no thumb
        if (scroll.contentPx() <= (i32)b.h || self.trackH() <= (i32)0)
            {
            return;
            }
        i32 ty = self.thumbY();
        i32 th = self.thumbH();
        UXRect thumb = UXGeom.make((i16)2, (i16)ty, (i16)(b.w - (i16)3), (i16)th);
        g.fillRect(thumb, (i32)8); // lighter raised thumb
        g.drawLine((i16)2, (i16)ty, (i16)(b.w - (i16)1), (i16)ty, (i32)1);
        g.drawLine((i16)2, (i16)((i32)ty + th - (i32)1), (i16)(b.w - (i16)1), (i16)((i32)ty + th - (i32)1), (i32)1);
        g.drawLine((i16)2, (i16)ty, (i16)2, (i16)((i32)ty + th - (i32)1), (i32)1);
        g.drawLine((i16)(b.w - (i16)1), (i16)ty, (i16)(b.w - (i16)1), (i16)((i32)ty + th - (i32)1), (i32)1);
        }

    void mouseDown(UXEvent* e)
        {
        if (scroll == (UXScrollView*)0)
            {
            return;
            }
        UXRect b = self.bounds();
        i16 aw = self.arrowH();
        i32 localY = (i32)e.y - (i32)self.absoluteFrame().y;
        // up arrow
        if (localY < (i32)aw)
            {
            scroll.scrollByLines((i32)-1);
            return;
            }
        // down arrow
        if (localY >= (i32)b.h - (i32)self.arrowBottomH())
            {
            scroll.scrollByLines((i32)1);
            return;
            }
        i32 ty = self.thumbY();
        i32 th = self.thumbH();
        // track above -> page up
        if (localY < ty)
            {
            scroll.scrollPage((i32)-1);
            return;
            }
        // track below -> page down
        if (localY >= ty + th)
            {
            scroll.scrollPage((i32)1);
            return;
            }
        self.dragThumb((i32)(localY - ty)); // on the thumb -> drag
        }

    // Drag the thumb: keep the grab point under the pointer, mapping the thumb's track position back to
    // a scroll offset each step (live — the run loop is parked in trackDragStep).
    void dragThumb(i32 grabDY)
        {
        i32 barAbsY = (i32)self.absoluteFrame().y;
        i32 th = self.thumbH();
        i32 span = self.trackH() - th;
        i32 mo = scroll.maxScroll();
        i32 x = (i32)0;
        i32 y = (i32)0;
        while (gDriver.trackDragStep(&x, &y) != (i32)0)
            {
            i32 top = (y - barAbsY) - self.trackTop() - grabDY;
            i32 off = span > (i32)0 ? mo * top / span : (i32)0;
            scroll.scrollTo(off);
            if (gApp != (UXApplication*)0)
                {
                gApp.displayIfNeeded();
                }
            }
        }
    }

// The document's y where the toolkit moves it itself: view geometry is 16-bit, so an offset past
// 32767 px stops there rather than wrapping.  (Native containers keep the full offset.)
i16 ux_scroll_y(i32 off)
    {
    return off > (i32)32767 ? (i16)-32767 : (i16)(-off);
    }

    class UXScrollView : UXView
    {
    UXView* clip;              // the clipped viewport
    UXView* doc;               // the document, moved by -scrollOffset inside the clip
    UXScrollbar* vbar;         // the vertical bar (right edge; hidden when the document fits)
    weak : UXView* headerView; // an optional strip pinned above the viewport (a table's column header)
    i32 scrollOffset;          // px scrolled down (0 = top); 32-bit: a long table passes 32767 px
    i16 sbWidth;               // bar column width
    i16 headerH;               // pinned header height (0 = none)
    i16 lineHeight;            // arrow/wheel step
    i32 docHeight;             // the document's content height
    i16 cornerRadius;          // a rounded panel's radius (0 = square)
    // A document drawn in parts (a table's rows): it stays at the viewport's top and size, and its owner
    // places what shows, whenever the offset or the size changed.  So no position in it passes 16 bits.
    callback onMoved void(void);
    i32 borderRGB;             // a 1px edge colour as 0xRRGGBB, or -1 for none
    // Touch panning (touch backends): where the finger went down, and the offset then.
    bool panning;
    i32 panStartY;
    i32 panStartOff;

    void init(void)
        {
        super.init();
        panning = false;
        panStartY = (i32)0;
        panStartOff = (i32)0;
        clip = (UXView*)0;
        doc = (UXView*)0;
        vbar = (UXScrollbar*)0;
        headerView = (UXView*)0;
        scrollOffset = (i32)0;
        sbWidth = (i16)14;
        headerH = (i16)0;
        onMoved = (callback void(void))0;
        lineHeight = (i16)16;
        docHeight = (i32)0;
        cornerRadius = (i16)0;
        borderRGB = (i32)-1;
        }
    // UXKindScroll: GEM draws the custom bar + clips the document itself (falls through to G_USERDEF,
    // like a plain view); win32/AppKit map it to a native scroll container overlaying this subtree.
    UXKind kind(void)
        {
        return UXKindScroll;
        }

    // Build the viewport + document + bar as soon as we're in the tree (owner/index are live here).
    void attachTo(UXViewTree* t, UXRect frame)
        {
        super.attachTo(t, frame);
        t.setPeerOf(index, (pointer)self); // a native scroll container reads content height off this
        clip = new UXView();
        self.addSubview(clip, UXGeom.make((i16)0, (i16)0, frame.w, frame.h));
        owner.setClipsOf(clip.index, true);
        clip.setAutoresizeMask((i32)UX_FLEX_WIDTH | (i32)UX_FLEX_HEIGHT);
        doc = new UXView();
        clip.addSubview(doc, UXGeom.make((i16)0, (i16)0, frame.w, frame.h));
        vbar = new UXScrollbar();
        vbar.scroll = self;
        self.addSubview(vbar, UXGeom.make((i16)((i32)frame.w - (i32)sbWidth), (i16)0, sbWidth, frame.h));
        vbar.setAutoresizeMask((i32)UX_ANCHOR_RIGHT | (i32)UX_FLEX_HEIGHT);
        if (cornerRadius > (i16)0 || borderRGB >= (i32)0)
            {
            self.applyShape();
            }
        }

    // A new frame sizes the viewport, the bar and the document to it at once.
    void setFrame(UXRect f)
        {
        super.setFrame(f);
        self.relayout();
        }

    // ---- client surface -------------------------------------------------------
    // put your content in here
    UXView* document(void)
        {
        return doc;
        }
    void setLineHeight(i16 h)
        {
        lineHeight = h;
        }
    void setHeaderView(UXView* hv, i16 h)
        {
        headerView = hv;
        headerH = h;
        self.relayout();
        }
    // A rounded panel: the scroll view clips its content, and its scroller, to a rounded rect of
    // this radius, as a browser panel with `border-radius` and `overflow: auto` does.  The scroller
    // runs inside the rounding, between the corners.  A model value the native container reads when
    // the tree next realises; a backend that draws its own scroll view does not round it yet.
    void setCornerRadius(i32 r)
        {
        cornerRadius = (i16)(r < (i32)0 ? (i32)0 : r);
        self.applyShape();
        }
    i32 nativeCornerRadius(void)
        {
        return (i32)cornerRadius;
        }
    // A 1px edge in this colour, following the rounding.  clearBorder() removes it.
    void setBorderRGB(i32 r, i32 g, i32 b)
        {
        borderRGB = ((r & (i32)255) << (i32)16) | ((g & (i32)255) << (i32)8) | (b & (i32)255);
        self.applyShape();
        }
    void clearBorder(void)
        {
        borderRGB = (i32)-1;
        self.applyShape();
        }
    // Where the TOOLKIT draws the scroll view (every backend but AppKit and Win32, whose scroll view is
    // a native container and is rounded there): the edge is 1px inside the frame, the content and the
    // bar are clipped to the rounded shape inside the edge, and the bar is inset between the corners.
    i32 edgePx(void)
        {
        return (!gDriver.scrollsNatively() && borderRGB >= (i32)0) ? (i32)1 : (i32)0;
        }
    void applyShape(void)
        {
        if (owner != (UXViewTree*)0 && !gDriver.scrollsNatively())
            {
            i32 b = self.edgePx();
            i32 r = (i32)cornerRadius - b;
            owner.setClipsOf(index, cornerRadius > (i16)0 || b > (i32)0);
            owner.setClipShapeOf(index, r > (i32)0 ? r : (i32)0, b);
            self.relayout();
            }
        self.setNeedsDisplay();
        }
    // The edge, drawn under the content (which is clipped inside it): a rounded stroke of width 2 along
    // the frame's edge, whose outer half the view's own clip cuts away -- one crisp pixel inside.
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        if (borderRGB < (i32)0 || gDriver.scrollsNatively())
            {
            return;
            }
        UXRect bb = self.bounds();
        UXShapePath* p = UXShapePath.roundRect((i16)0, (i16)0, bb.w, bb.h, (i32)cornerRadius);
        UXPainter.strokePath(g, p, 2.0, UXPainter.rgb((borderRGB >> (i32)16) & (i32)255,
                                                       (borderRGB >> (i32)8) & (i32)255, borderRGB & (i32)255));
        }
    i32 nativeBorderRGB(void)
        {
        return borderRGB;
        }

    // Set how tall the scrolling content is.  A MODEL value: the neutral docHeight is what maxScroll()
    // reads and is honest immediately, but a native container (AppKit's clip view, the win32 scrollbar)
    // only picks up the new page when the tree next REALISES, inside a window display.  So set the
    // height and then DISPLAY in the same turn; a scroll attempted between the two clamps against the
    // page as it was, and a clamp looks like a successful scroll, which is the failure to watch for.
    void setDocumentHeight(i32 h)
        {
        docHeight = h;
        if (doc != (UXView*)0)
            {
            UXRect f = doc.frame();
            owner.setFrameOf(doc.index, UXGeom.make(f.x, f.y, f.w, (i16)h));
            }
        self.relayout();
        }

    // ---- scroll geometry ------------------------------------------------------
    i32 contentPx(void)
        {
        return docHeight;
        }
    i32 viewportPx(void)
        {
        return clip != (UXView*)0 ? (i32)clip.frame().h : (i32)self.frame().h - (i32)headerH;
        }
    // Where the view actually sits.  On a native backend the CONTAINER is the truth — the user can
    // drag its scroller without the toolkit hearing about it — so ask it rather than report the last
    // value we asked for.
    i32 scrollPx(void)
        {
        if (gDriver != (UXViewDriver*)0 && gDriver.scrollsNatively())
            {
            return gDriver.nativeScrollPx(owner.objects(), (i32)self.index);
            }
        return scrollOffset;
        }
    i32 maxScroll(void)
        {
        i32 m = docHeight - self.viewportPx();
        return m > (i32)0 ? m : (i32)0;
        }
    bool needsBar(void)
        {
        return docHeight > self.viewportPx();
        }

    // Size the viewport (narrower when a bar shows), place the header + bar, clamp + move the document.
    void relayout(void)
        {
        if (clip == (UXView*)0)
            {
            return;
            }
        UXRect f = self.frame();
        bool bar = self.needsBar();
        // A rounded panel the toolkit draws: the content sits inside the 1px edge, and the bar between
        // the corners so its ends are not cut off by the rounding.
        i32 e = self.edgePx();
        i32 ri = gDriver.scrollsNatively() ? (i32)0 : ((i32)cornerRadius > e ? (i32)cornerRadius : e);
        i32 iw = (i32)f.w - e * (i32)2;
        i16 vw = bar ? (i16)(iw - (i32)sbWidth) : (i16)iw;
        i16 vh = (i16)((i32)f.h - (i32)headerH);
        owner.setFrameOf(clip.index, UXGeom.make((i16)e, (i16)((i32)headerH + e), vw, (i16)((i32)vh - e * (i32)2)));
        owner.setFrameOf(vbar.index, UXGeom.make((i16)((i32)f.w - (i32)sbWidth - e), (i16)((i32)headerH + ri), sbWidth,
                                                 (i16)((i32)vh - ri * (i32)2)));
        owner.setHiddenOf(vbar.index, !bar);
        i32 mo = self.maxScroll();
        if (scrollOffset > mo)
            {
            scrollOffset = mo;
            }
        // Only shift the document where the TOOLKIT owns the offset.  A native container scrolls its
        // own document view, so shifting this one too would move the content twice.
        i16 docY = gDriver.scrollsNatively() ? (i16)0 : ux_scroll_y(scrollOffset);
        if (self.inParts())
            {
            owner.setFrameOf(doc.index, UXGeom.make((i16)0, (i16)0, vw, clip.frame().h));
            if (onMoved)
                {
                onMoved();
                }
            return;
            }
        owner.setFrameOf(doc.index, UXGeom.make((i16)0, docY, vw, (i16)docHeight));
        }
    // Only where the toolkit owns the offset: a native container scrolls its own document.
    bool inParts(void)
        {
        if (gDriver == (UXViewDriver*)0 || gDriver.scrollsNatively())
            {
            return false;
            }
        if (onMoved) // a callback is never an operand of && (wasm32 misreads one, #1123)
            {
            return true;
            }
        return false;
        }

    // ---- native bridge (win32/AppKit map to a real scroll container over this subtree) --------
    i32 nativeContentHeight(void)
        {
        return docHeight;
        }
    // the window's hit test (UXView): a native container's offset, its document, and whether a point is
    // over its viewport
    i32 hitScrollOffset(void)
        {
        return gDriver != (UXViewDriver*)0 && gDriver.scrollsNatively() ? self.scrollPx() : (i32)0;
        }
    i32 hitScrollDoc(void)
        {
        return doc != (UXView*)0 ? (i32)doc.index : (i32)-1;
        }
    bool hitScrollContains(i16 x, i16 y)
        {
        return UXGeom.contains(clip != (UXView*)0 ? clip.absoluteFrame() : self.absoluteFrame(), x, y);
        }
    i32 nativeDocNode(void)
        {
        return doc != (UXView*)0 ? (i32)doc.index : (i32)-1;
        }

    // `off` is 32-bit: a 16-bit maximum wrapped negative past 32767 px (about 1,800 table rows), and
    // every scroll of such a view clamped to the top.
    void scrollTo(i32 off)
        {
        i32 mo = self.maxScroll();
        if (off < (i32)0)
            {
            off = (i32)0;
            }
        if (off > mo)
            {
            off = mo;
            }
        if (off == scrollOffset)
            {
            return;
            }
        scrollOffset = off;
        // Where a NATIVE container owns the offset (Win32/AppKit), drive it and leave the document
        // node at 0 — moving it as well would double-scroll.  This used to return early instead, so
        // scrolling from code did nothing at all on those two backends: no reveal-a-row, no restoring
        // a saved position, and a recorded scroll that replayed as silence.
        if (gDriver.scrollsNatively())
            {
            gDriver.nativeScrollTo(owner.objects(), (i32)self.index, (i32)off);
            }
        else
            {
            if (self.inParts())
                {
                if (onMoved)
                    {
                    onMoved();
                    }
                }
            else
                {
                owner.setFrameOf(doc.index, UXGeom.make((i16)0, ux_scroll_y(off), doc.frame().w, (i16)docHeight));
                }
            clip.setNeedsDisplay();
            if (vbar != (UXScrollbar*)0)
                {
                vbar.setNeedsDisplay();
                }
            }
        // Tell the tap where we ended up.  A drag is modal and emits nothing, so this is the only
        // trace a recorder can keep of a scroll — and it is enough to put the view back.  Suppressed
        // during a replay: the replayed event is what moved us, and re-announcing it would append to
        // a recording that is being played, not made.
        if (gEventTap != (callback void(UXEvent * e))0 && !gInputReplay)
            {
            UXEvent* ev = new UXEvent();
            ev.kind = (u8)UXEventScrolled;
            ev.a = (i32)self.index;
            ev.b = off;
            gEventTap(ev);
            }
        }
    void scrollByLines(i32 lines)
        {
        self.scrollTo(scrollOffset + lines * (i32)lineHeight);
        }
    void scrollPage(i32 dir)
        {
        i32 page = self.viewportPx() - (i32)lineHeight;
        if (page < (i32)lineHeight)
            {
            page = (i32)lineHeight;
            }
        self.scrollTo(scrollOffset + dir * page);
        }
    // A wheel that climbed the responder chain to here (gemd: notches > 0 = wheel up = toward the top).
    void scrollWheel(UXEvent* e)
        {
        self.scrollByLines((i32)0 - (i32)e.a * (i32)3);
        }

    // TOUCH PANNING, on the touch backends: the content follows the finger.  A press that reached
    // here (on the background, or climbed from content that did not want it) starts a pan; a drag
    // that climbed from the view that took the press -- a table row, a label -- moves the content by
    // how far the finger has gone.  With a mouse (modal drag backends) a press here climbs on as
    // before, and scrolling is the bar's and the wheel's.
    void mouseDown(UXEvent* e)
        {
        if (gDriver != (UXViewDriver*)0 && !gDriver.dragTrackingIsModal())
            {
            self.beginPan((i32)e.y);
            return;
            }
        super.mouseDown(e);
        }
    void beginPan(i32 y)
        {
        panning = true;
        panStartY = y;
        panStartOff = scrollOffset;
        }
    void mouseDragged(UXEvent* e)
        {
        if (gDriver == (UXViewDriver*)0 || gDriver.dragTrackingIsModal())
            {
            super.mouseDragged(e);
            return;
            }
        if (!panning)
            {
            // the press went to content (a row); the drag is ours, measured from where it went down
            self.beginPan(owner != (UXViewTree*)0 ? owner.pressY : (i32)e.y);
            }
        self.scrollTo(panStartOff - ((i32)e.y - panStartY));
        }
    void mouseUp(UXEvent* e)
        {
        if (panning)
            {
            panning = false;
            return;
            }
        super.mouseUp(e);
        }
    }

    // ---- native sub-surface draw (AppKit) ---------------------------------------------------------
    // The native scroll container (NSScrollView) draws the scroll view's DOCUMENT subtree into its own
    // document view, which is a second surface at its own origin.  So draw the subtree with the driver's
    // draw-offset set to the document node's absolute position: every view then lands at doc-local coords,
    // and the native container owns the scroll offset.  (Only AppKit calls this; GEM/win32 draw inline.)
    // The walk itself is ux_draw_node_surface (UXView.xc), shared with every self-surface view: the
    // document and a view that paints in its own surface differ only in which node they name.
void ux_scroll_draw(pointer sp, i32 docW, i32 docH)
    {
    UXScrollView* sv = (UXScrollView*)sp;
    if (sv == (UXScrollView*)0)
        {
        return;
        }
    i32 docNode = sv.nativeDocNode();
    if (docNode < (i32)0)
        {
        return;
        }
    ux_draw_node_surface(sv.document().owner, docNode, docW, docH);
    }
