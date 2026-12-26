// UXDiagramView.xc — a UXDiagram drawn, zoomed and panned, with a selection.
//
// A drawn view: every shape, route, head and word goes through UXGraphics (UXPainter's convex
// pieces and the backend's text), so a diagram is the same picture on AppKit, Win32, GTK, iOS,
// Android and the web.
//
//     UXDiagramView* v = new UXDiagramView();
//     v.setDiagram(d);
//     v.delegate = (UXDiagramViewDelegate*)self;   // selection, double-click, context menu
//     v.zoomToFit();
//
// Zoom: a pinch, Command (or Control) and the wheel, the + and - keys, 0 to fit.  Pan: the wheel,
// a drag on empty space, the arrow keys.  A click selects the shape or connector under it (a ring
// shows it), a double-click and a secondary click go to the delegate with the element's id.
// Export: toSVG() everywhere; toPNG() as the view draws it now; toPDF(path) through UXPrint where
// the backend prints HTML to a file (AppKit, GTK).
#import "UXView.xc"
#import "UXApplication.xc" // gApp: the window, to take the keyboard on a click
#import "UXString.xc"      // UXStr.dup, for the accessibility items
#import "UXPainter.xc"
#import "UXShapePath.xc"
#import "UXPngEncode.xc"
#import "UXPrint.xc"
#import "UXDiagram.xc"
#import "MonotonicClock.xc"

protocol UXDiagramViewDelegate
    {
    // The selection moved: the id of the shape or connector now selected, or nil for none.
    optional void diagramSelectionChanged(UXDiagramView* v, String* ident);
    optional void diagramDoubleClicked(UXDiagramView* v, String* ident);
    // A secondary click (or a long press) on an element (nil: on empty space), at (x, y) in the
    // window: the app shows its menu there.
    optional void diagramContextMenu(UXDiagramView* v, String* ident, i32 x, i32 y);
    }

class UXDiagramView : UXView
    {
    UXDiagram* diagram;
    UXDiagramViewDelegate* delegate;
    i32 zoom;        // per mille: 1000 is 1:1
    i32 minZoom;
    i32 maxZoom;
    i32 panX;        // the diagram point at the view's top left
    i32 panY;
    i32 selKind;     // UX_DIAGRAM_HIT_*
    i32 selIndex;
    i32 background;  // 0xRRGGBB
    i32 ringColour;
    // a press: where, on what, and when (a second within 400 ms on the same element is a double-click)
    bool pressing;
    bool panning;
    i32 pressX;
    i32 pressY;
    i32 pressPanX;
    i32 pressPanY;
    i32 lastKind;
    i32 lastIndex;
    i64 lastPress;
    void init(void)
        {
        super.init();
        diagram = new UXDiagram();
        zoom = 1000;
        minZoom = 100;
        maxZoom = 8000;
        selKind = UX_DIAGRAM_HIT_NONE;
        selIndex = -1;
        background = $FFFFFF;
        ringColour = $2F7DF6;
        lastKind = UX_DIAGRAM_HIT_NONE;
        lastIndex = -1;
        self.setAccessibilityLabel((u8*)"Diagram");
        }
    bool acceptsFirstResponder(void)
        {
        return true;
        }
    void setDiagram(UXDiagram* d)
        {
        diagram = d != (UXDiagram*)0 ? d : new UXDiagram();
        selKind = UX_DIAGRAM_HIT_NONE;
        selIndex = -1;
        self.setNeedsDisplay();
        }

    // ---- coordinates -----------------------------------------------------------------------------
    i32 toViewX(i32 dx)
        {
        return UXDiagramView.scale(dx - panX, zoom);
        }
    i32 toViewY(i32 dy)
        {
        return UXDiagramView.scale(dy - panY, zoom);
        }
    i32 toDiagramX(i32 vx)
        {
        return panX + UXDiagramView.unscale(vx, zoom);
        }
    i32 toDiagramY(i32 vy)
        {
        return panY + UXDiagramView.unscale(vy, zoom);
        }
    static i32 scale(i32 v, i32 z)
        {
        i64 p = (i64)v * (i64)z;
        return p >= (i64)0 ? (i32)((p + (i64)500) / (i64)1000) : -(i32)(((i64)500 - p) / (i64)1000);
        }
    static i32 unscale(i32 v, i32 z)
        {
        i64 p = (i64)v * (i64)1000;
        i64 zz = (i64)(z > 0 ? z : 1);
        return p >= (i64)0 ? (i32)((p + zz / (i64)2) / zz) : -(i32)((zz / (i64)2 - p) / zz);
        }

    // ---- zoom and pan ------------------------------------------------------------------------------
    // Zoom to z (per mille), keeping the diagram point under (vx, vy) in the view where it is.
    void zoomAt(i32 z, i32 vx, i32 vy)
        {
        z = z < minZoom ? minZoom : (z > maxZoom ? maxZoom : z);
        i32 dx = self.toDiagramX(vx);
        i32 dy = self.toDiagramY(vy);
        zoom = z;
        panX = dx - UXDiagramView.unscale(vx, zoom);
        panY = dy - UXDiagramView.unscale(vy, zoom);
        self.setNeedsDisplay();
        }
    void setZoom(i32 z)
        {
        UXRect b = self.bounds();
        self.zoomAt(z, (i32)b.w / 2, (i32)b.h / 2);
        }
    void panBy(i32 viewDx, i32 viewDy)
        {
        panX = panX + UXDiagramView.unscale(viewDx, zoom);
        panY = panY + UXDiagramView.unscale(viewDy, zoom);
        self.setNeedsDisplay();
        }
    // The whole diagram in the view, centred, with a margin; never above 1:1.
    void zoomToFit(void)
        {
        UXRect v = self.bounds();
        UXRect b = diagram.bounds();
        i32 m = 16;
        i32 vw = (i32)v.w - m * 2;
        i32 vh = (i32)v.h - m * 2;
        if ((i32)b.w <= 0 || (i32)b.h <= 0 || vw <= 0 || vh <= 0)
            {
            zoom = 1000;
            panX = (i32)b.x - m;
            panY = (i32)b.y - m;
            self.setNeedsDisplay();
            return;
            }
        i32 zx = (i32)(((i64)vw * (i64)1000) / (i64)b.w);
        i32 zy = (i32)(((i64)vh * (i64)1000) / (i64)b.h);
        i32 z = zx < zy ? zx : zy;
        z = z > 1000 ? 1000 : z;
        zoom = z < minZoom ? minZoom : z;
        panX = (i32)b.x + (i32)b.w / 2 - UXDiagramView.unscale((i32)v.w / 2, zoom);
        panY = (i32)b.y + (i32)b.h / 2 - UXDiagramView.unscale((i32)v.h / 2, zoom);
        self.setNeedsDisplay();
        }

    // ---- selection ---------------------------------------------------------------------------------
    String* selectedId(void)
        {
        if (selKind == UX_DIAGRAM_HIT_SHAPE)
            {
            return diagram.shapeAt(selIndex).ident;
            }
        if (selKind == UX_DIAGRAM_HIT_CONNECTOR)
            {
            return diagram.connectorAt(selIndex).ident;
            }
        return (String*)0;
        }
    // Select the element with this id (nil: none); the delegate hears of it.
    void select(u8* ident)
        {
        i32 kind = UX_DIAGRAM_HIT_NONE;
        i32 index = -1;
        if (ident != (u8*)0)
            {
            for (i32 i = 0; i < diagram.shapeCount(); i = i + 1)
                {
                if (UXDiagram.same(diagram.shapeAt(i).ident, ident))
                    {
                    kind = UX_DIAGRAM_HIT_SHAPE;
                    index = i;
                    }
                }
            for (i32 i = 0; kind == UX_DIAGRAM_HIT_NONE && i < diagram.connectorCount(); i = i + 1)
                {
                if (UXDiagram.same(diagram.connectorAt(i).ident, ident))
                    {
                    kind = UX_DIAGRAM_HIT_CONNECTOR;
                    index = i;
                    }
                }
            }
        self.setSelection(kind, index);
        }
    void setSelection(i32 kind, i32 index)
        {
        if (kind == selKind && index == selIndex)
            {
            return;
            }
        selKind = kind;
        selIndex = index;
        self.setNeedsDisplay();
        if (delegate != (UXDiagramViewDelegate*)0)
            {
            callback f void(UXDiagramView* v, String* ident) = &delegate.diagramSelectionChanged;
            if (f)
                {
                f(self, self.selectedId());
                }
            }
        }
    // What is under (vx, vy) in the view: UX_DIAGRAM_HIT_* and its index.
    i32 hitAt(i32 vx, i32 vy, i32* index)
        {
        i32 tol = UXDiagramView.unscale(5, zoom);
        return diagram.hitTest(self.toDiagramX(vx), self.toDiagramY(vy), tol < 2 ? 2 : tol, index);
        }
    String* idAtView(i32 vx, i32 vy)
        {
        i32 i = -1;
        i32 kind = self.hitAt(vx, vy, &i);
        return kind == UX_DIAGRAM_HIT_SHAPE ? diagram.shapeAt(i).ident : (kind == UX_DIAGRAM_HIT_CONNECTOR ? diagram.connectorAt(i).ident : (String*)0);
        }

    // ---- events ------------------------------------------------------------------------------------
    i32 localXOf(UXEvent* e)
        {
        return (i32)e.x - (i32)self.absoluteFrame().x;
        }
    i32 localYOf(UXEvent* e)
        {
        return (i32)e.y - (i32)self.absoluteFrame().y;
        }
    void mouseDown(UXEvent* e)
        {
        if (owner != (UXViewTree*)0 && owner.winHandle != 0 && gApp != (UXApplication*)0)
            {
            UXWindow* w = gApp.windowWithHandle(owner.winHandle);
            if (w != (UXWindow*)0 && w.firstResponder != (UXResponder*)self)
                {
                w.makeFirstResponder((UXResponder*)self);
                }
            }
        i32 vx = self.localXOf(e);
        i32 vy = self.localYOf(e);
        i32 i = -1;
        i32 kind = self.hitAt(vx, vy, &i);
        i64 now = MonotonicClock.monotonicNanos();
        bool twice = kind != UX_DIAGRAM_HIT_NONE && kind == lastKind && i == lastIndex && now - lastPress < (i64)400000000;
        lastKind = kind;
        lastIndex = i;
        lastPress = now;
        self.setSelection(kind, i);
        if (twice && delegate != (UXDiagramViewDelegate*)0)
            {
            callback f void(UXDiagramView* v, String* ident) = &delegate.diagramDoubleClicked;
            if (f)
                {
                f(self, self.selectedId());
                }
            lastPress = (i64)0;
            }
        pressing = true;
        panning = kind == UX_DIAGRAM_HIT_NONE;
        pressX = vx;
        pressY = vy;
        pressPanX = panX;
        pressPanY = panY;
        }
    void mouseDragged(UXEvent* e)
        {
        if (!pressing || !panning)
            {
            return;
            }
        panX = pressPanX - UXDiagramView.unscale(self.localXOf(e) - pressX, zoom);
        panY = pressPanY - UXDiagramView.unscale(self.localYOf(e) - pressY, zoom);
        self.setNeedsDisplay();
        }
    void mouseUp(UXEvent* e)
        {
        pressing = false;
        panning = false;
        }
    void rightMouseDown(UXEvent* e)
        {
        i32 vx = self.localXOf(e);
        i32 vy = self.localYOf(e);
        i32 i = -1;
        i32 kind = self.hitAt(vx, vy, &i);
        if (kind != UX_DIAGRAM_HIT_NONE)
            {
            self.setSelection(kind, i);
            }
        self.contextMenuAt((i32)e.x, (i32)e.y);
        }
    void contextMenuAt(i32 wx, i32 wy)
        {
        if (delegate == (UXDiagramViewDelegate*)0)
            {
            return;
            }
        callback f void(UXDiagramView* v, String* ident, i32 x, i32 y) = &delegate.diagramContextMenu;
        if (f)
            {
            f(self, self.selectedId(), wx, wy);
            }
        }
    void scrollWheel(UXEvent* e)
        {
        bool zoomKey = ((u16)e.modifiers & (u16)(UX_MOD_CMD | UX_MOD_CTRL)) != (u16)0;
        if (zoomKey)
            {
            // a wheel click (100) is 10%
            i32 z = zoom - (zoom * e.b) / 1000;
            self.zoomAt(z, self.localXOf(e), self.localYOf(e));
            return;
            }
        self.panBy(e.dx, e.b);
        }
    void magnify(UXEvent* e)
        {
        self.zoomAt(zoom + (zoom * e.a) / 1000, self.localXOf(e), self.localYOf(e));
        }
    void keyDown(UXEvent* e)
        {
        u16 k = e.key;
        u16 ch = k & (u16)UX_KEY_ASCII;
        UXRect b = self.bounds();
        if (ch == (u16)43 || ch == (u16)61) // + or =
            {
            self.setZoom((zoom * 5) / 4);
            return;
            }
        if (ch == (u16)45) // -
            {
            self.setZoom((zoom * 4) / 5);
            return;
            }
        if (ch == (u16)48) // 0
            {
            self.zoomToFit();
            return;
            }
        if (k == (u16)UX_KEY_LEFT || k == (u16)UX_KEY_RIGHT || k == (u16)UX_KEY_UP || k == (u16)UX_KEY_DOWN)
            {
            i32 step = (i32)b.w / 10 > 8 ? (i32)b.w / 10 : 8;
            i32 sx = k == (u16)UX_KEY_LEFT ? -step : (k == (u16)UX_KEY_RIGHT ? step : 0);
            i32 sy = k == (u16)UX_KEY_UP ? -step : (k == (u16)UX_KEY_DOWN ? step : 0);
            self.panBy(sx, sy);
            return;
            }
        if (ch == (u16)27) // Escape: nothing selected
            {
            self.setSelection(UX_DIAGRAM_HIT_NONE, -1);
            return;
            }
        super.keyDown(e);
        }

    // ---- drawing -----------------------------------------------------------------------------------
    static i32 rgbOf(i32 c)
        {
        return UXPainter.rgb((c >> 16) & 255, (c >> 8) & 255, c & 255);
        }
    i32 penWidth(i32 w)
        {
        i32 p = UXDiagramView.scale(w, zoom);
        return p < 1 ? 1 : p;
        }
    // A polygon in diagram coordinates as a path in view coordinates.
    UXShapePath* pathOf(UXGraphInts* pts, bool closed)
        {
        UXShapePath* p = new UXShapePath();
        for (i32 k = 0; k < pts.n / 2; k = k + 1)
            {
            i16 x = (i16)self.toViewX(pts.get(k * 2));
            i16 y = (i16)self.toViewY(pts.get(k * 2 + 1));
            if (k == 0)
                {
                p.moveTo(x, y);
                }
            else
                {
                p.lineTo(x, y);
                }
            }
        if (closed)
            {
            p.close();
            }
        return p;
        }
    // An ellipse in the view's box (x, y, w, h) as four cubic arcs.
    static void ellipseInto(UXShapePath* p, i32 x, i32 y, i32 w, i32 h)
        {
        i32 rx = w / 2;
        i32 ry = h / 2;
        i32 cx = x + rx;
        i32 cy = y + ry;
        // The Bezier circle constant 0.5523, ROUNDED to a whole pixel (a path's coordinates are whole
        // pixels): truncating it left a radius-5 disc 0.4px out of round where rounding leaves 0.13.
        i32 kx = (rx * 552 + 500) / 1000;
        i32 ky = (ry * 552 + 500) / 1000;
        p.moveTo((i16)(cx + rx), (i16)cy);
        p.curveTo((i16)(cx + rx), (i16)(cy + ky), (i16)(cx + kx), (i16)(cy + ry), (i16)cx, (i16)(cy + ry));
        p.curveTo((i16)(cx - kx), (i16)(cy + ry), (i16)(cx - rx), (i16)(cy + ky), (i16)(cx - rx), (i16)cy);
        p.curveTo((i16)(cx - rx), (i16)(cy - ky), (i16)(cx - kx), (i16)(cy - ry), (i16)cx, (i16)(cy - ry));
        p.curveTo((i16)(cx + kx), (i16)(cy - ry), (i16)(cx + rx), (i16)(cy - ky), (i16)(cx + rx), (i16)cy);
        p.close();
        }
    UXShapePath* shapePath(UXDiagramShape* s)
        {
        i32 x = self.toViewX(s.x);
        i32 y = self.toViewY(s.y);
        i32 w = UXDiagramView.scale(s.w, zoom);
        i32 h = UXDiagramView.scale(s.h, zoom);
        UXShapePath* p = new UXShapePath();
        if (s.kind == UX_DIAGRAM_ELLIPSE)
            {
            UXDiagramView.ellipseInto(p, x, y, w, h);
            return p;
            }
        if (s.kind == UX_DIAGRAM_ROUNDED)
            {
            i32 r = UXDiagramView.scale(UXDiagram.radiusOf(s), zoom);
            i32 k = (r * 448) / 1000; // 1 - 0.552
            p.moveTo((i16)(x + r), (i16)y);
            p.lineTo((i16)(x + w - r), (i16)y);
            p.curveTo((i16)(x + w - k), (i16)y, (i16)(x + w), (i16)(y + k), (i16)(x + w), (i16)(y + r));
            p.lineTo((i16)(x + w), (i16)(y + h - r));
            p.curveTo((i16)(x + w), (i16)(y + h - k), (i16)(x + w - k), (i16)(y + h), (i16)(x + w - r), (i16)(y + h));
            p.lineTo((i16)(x + r), (i16)(y + h));
            p.curveTo((i16)(x + k), (i16)(y + h), (i16)x, (i16)(y + h - k), (i16)x, (i16)(y + h - r));
            p.lineTo((i16)x, (i16)(y + r));
            p.curveTo((i16)x, (i16)(y + k), (i16)(x + k), (i16)y, (i16)(x + r), (i16)y);
            p.close();
            return p;
            }
        if (s.kind == UX_DIAGRAM_CYLINDER)
            {
            i32 c = UXDiagramView.scale(UXDiagram.capOf(s.w, s.h), zoom);
            i32 rx = w / 2;
            i32 kx = (rx * 552) / 1000;
            i32 kc = (c * 552) / 1000;
            i32 cx = x + rx;
            // the body: down the left, round the bottom, up the right, round the back of the top
            p.moveTo((i16)x, (i16)(y + c));
            p.lineTo((i16)x, (i16)(y + h - c));
            p.curveTo((i16)x, (i16)(y + h - c + kc), (i16)(cx - kx), (i16)(y + h), (i16)cx, (i16)(y + h));
            p.curveTo((i16)(cx + kx), (i16)(y + h), (i16)(x + w), (i16)(y + h - c + kc), (i16)(x + w), (i16)(y + h - c));
            p.lineTo((i16)(x + w), (i16)(y + c));
            p.curveTo((i16)(x + w), (i16)(y + c - kc), (i16)(cx + kx), (i16)y, (i16)cx, (i16)y);
            p.curveTo((i16)(cx - kx), (i16)y, (i16)x, (i16)(y + c - kc), (i16)x, (i16)(y + c));
            p.close();
            return p;
            }
        return self.pathOf(UXDiagram.outline(s), true);
        }
    void strokeWith(UXGraphics* g, UXShapePath* p, i32 colour, i32 width, i32 dashOn, i32 dashOff)
        {
        if (colour == UX_DIAGRAM_NONE)
            {
            return;
            }
        if (dashOn > 0)
            {
            i32 pat[2];
            pat[0] = self.penWidth(dashOn);
            pat[1] = self.penWidth(dashOff > 0 ? dashOff : dashOn);
            p.setDash(&pat[0], 2, 0);
            }
        UXPainter.strokePath(g, p, (double)self.penWidth(width), UXDiagramView.rgbOf(colour));
        }
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        UXRect b = self.bounds();
        g.fillRectRGB(b, (background >> 16) & 255, (background >> 8) & 255, background & 255);
        for (i32 i = 0; i < diagram.connectorCount(); i = i + 1)
            {
            self.drawConnector(g, diagram.connectorAt(i), selKind == UX_DIAGRAM_HIT_CONNECTOR && selIndex == i);
            }
        for (i32 i = 0; i < diagram.shapeCount(); i = i + 1)
            {
            self.drawShape(g, diagram.shapeAt(i), selKind == UX_DIAGRAM_HIT_SHAPE && selIndex == i);
            }
        }
    void drawShape(UXGraphics* g, UXDiagramShape* s, bool selected)
        {
        if (s.kind != UX_DIAGRAM_TEXT)
            {
            UXShapePath* p = self.shapePath(s);
            if (s.fill != UX_DIAGRAM_NONE)
                {
                UXPainter.fillShape(g, p, UXDiagramView.rgbOf(s.fill));
                }
            self.strokeWith(g, p, s.stroke, s.strokeWidth, s.dashOn, s.dashOff);
            if (s.kind == UX_DIAGRAM_CYLINDER && s.stroke != UX_DIAGRAM_NONE)
                {
                // the front of the top rim
                i32 x = self.toViewX(s.x);
                i32 y = self.toViewY(s.y);
                i32 w = UXDiagramView.scale(s.w, zoom);
                i32 c = UXDiagramView.scale(UXDiagram.capOf(s.w, s.h), zoom);
                UXShapePath* rim = new UXShapePath();
                i32 rx = w / 2;
                i32 kx = (rx * 552) / 1000;
                i32 kc = (c * 552) / 1000;
                rim.moveTo((i16)x, (i16)(y + c));
                rim.curveTo((i16)x, (i16)(y + c + kc), (i16)(x + rx - kx), (i16)(y + c * 2), (i16)(x + rx), (i16)(y + c * 2));
                rim.curveTo((i16)(x + rx + kx), (i16)(y + c * 2), (i16)(x + w), (i16)(y + c + kc), (i16)(x + w), (i16)(y + c));
                self.strokeWith(g, rim, s.stroke, s.strokeWidth, 0, 0);
                }
            if (s.kind == UX_DIAGRAM_NOTE && s.stroke != UX_DIAGRAM_NONE)
                {
                self.strokeWith(g, self.pathOf(UXDiagram.noteFold(s), false), s.stroke, s.strokeWidth, 0, 0);
                }
            if (s.kind == UX_DIAGRAM_FRAME && s.text.byteLength() > (u32)0)
                {
                UXShapePath* tab = self.pathOf(diagram.frameTab(s), true);
                UXPainter.fillShape(g, tab, UXDiagramView.rgbOf(background));
                self.strokeWith(g, tab, s.stroke == UX_DIAGRAM_NONE ? $333333 : s.stroke, s.strokeWidth, 0, 0);
                }
            }
        self.drawWords(g, s);
        if (selected)
            {
            UXRect r = UXGeom.make((i16)(self.toViewX(s.x) - 3), (i16)(self.toViewY(s.y) - 3),
                                   (i16)(UXDiagramView.scale(s.w, zoom) + 6), (i16)(UXDiagramView.scale(s.h, zoom) + 6));
            g.drawRectRGB(r, 2, (ringColour >> 16) & 255, (ringColour >> 8) & 255, ringColour & 255);
            }
        }
    void drawWords(UXGraphics* g, UXDiagramShape* s)
        {
        if (s.text.byteLength() == (u32)0)
            {
            return;
            }
        UXRect tb = UXDiagram.textBox(s);
        UXDiagramFit* f = diagram.fitShape(s);
        i32 size = UXDiagramView.scale(f.size, zoom);
        if (size < 2)
            {
            return; // too small to read: leave the box empty rather than draw a smudge
            }
        bool left = s.kind == UX_DIAGRAM_FRAME;
        i32 top = left ? (i32)tb.y : (i32)tb.y + ((i32)tb.h - f.count() * f.lineHeight) / 2;
        i32 cr = (s.textColour >> 16) & 255;
        i32 cg = (s.textColour >> 8) & 255;
        i32 cb = s.textColour & 255;
        for (i32 i = 0; i < f.count(); i = i + 1)
            {
            String* line = f.line(i);
            i32 lw = diagram.textWidth(line.cString(), f.size);
            i32 dx = left ? (i32)tb.x : (i32)tb.x + ((i32)tb.w - lw) / 2;
            i32 dy = top + i * f.lineHeight;
            g.drawTextRGBA(line.cString(), (i16)self.toViewX(dx), (i16)self.toViewY(dy), cr, cg, cb, 255, size);
            }
        }
    void drawConnector(UXGraphics* g, UXDiagramConnector* c, bool selected)
        {
        if (c.points.n < 4)
            {
            return;
            }
        UXGraphInts* route = diagram.trimmedRoute(c);
        UXShapePath* p = new UXShapePath();
        if (c.route == UX_DIAGRAM_CURVED && route.n >= 8)
            {
            p.moveTo((i16)self.toViewX(route.get(0)), (i16)self.toViewY(route.get(1)));
            for (i32 k = 1; k + 2 < route.n / 2; k = k + 3)
                {
                p.curveTo((i16)self.toViewX(route.get(k * 2)), (i16)self.toViewY(route.get(k * 2 + 1)),
                          (i16)self.toViewX(route.get(k * 2 + 2)), (i16)self.toViewY(route.get(k * 2 + 3)),
                          (i16)self.toViewX(route.get(k * 2 + 4)), (i16)self.toViewY(route.get(k * 2 + 5)));
                }
            }
        else
            {
            p = self.pathOf(route, false);
            }
        i32 colour = selected ? ringColour : c.stroke;
        self.strokeWith(g, p, colour, selected ? c.strokeWidth + 1 : c.strokeWidth, c.dashOn, c.dashOff);
        self.drawHead(g, c, true, colour);
        self.drawHead(g, c, false, colour);
        if (c.label.byteLength() > (u32)0)
            {
            i32 lx = 0;
            i32 ly = 0;
            diagram.labelOrigin(c, &lx, &ly);
            i32 size = UXDiagramView.scale(c.fontSize, zoom);
            if (size >= 2)
                {
                i32 lw = UXDiagramView.scale(diagram.textWidth(c.label.cString(), c.fontSize), zoom);
                i32 lh = UXDiagramView.scale(UXDiagram.lineHeightFor(c.fontSize), zoom);
                g.fillRectRGB(UXGeom.make((i16)(self.toViewX(lx) - 2), (i16)self.toViewY(ly), (i16)(lw + 4), (i16)lh),
                              (background >> 16) & 255, (background >> 8) & 255, background & 255);
                g.drawTextRGBA(c.label.cString(), (i16)self.toViewX(lx), (i16)self.toViewY(ly), (c.textColour >> 16) & 255,
                               (c.textColour >> 8) & 255, c.textColour & 255, 255, size);
                }
            }
        }
    void drawHead(UXGraphics* g, UXDiagramConnector* c, bool atStart, i32 colour)
        {
        i32 kind = atStart ? c.headStart : c.headEnd;
        UXGraphInts* h = diagram.headOf(c, atStart);
        if (h.n == 0)
            {
            return;
            }
        if (kind == UX_DIAGRAM_HEAD_CIRCLE)
            {
            i32 cx = self.toViewX(h.get(0));
            i32 cy = self.toViewY(h.get(1));
            i32 r = UXDiagramView.scale(h.get(2), zoom);
            UXShapePath* p = new UXShapePath();
            UXDiagramView.ellipseInto(p, cx - r, cy - r, r * 2, r * 2);
            UXPainter.fillShape(g, p, UXDiagramView.rgbOf(colour));
            return;
            }
        UXShapePath* p = self.pathOf(h, kind != UX_DIAGRAM_HEAD_OPEN);
        if (kind == UX_DIAGRAM_HEAD_OPEN)
            {
            self.strokeWith(g, p, colour, c.strokeWidth, 0, 0);
            return;
            }
        UXPainter.fillShape(g, p, UXDiagramView.rgbOf(colour));
        }

    // ---- accessibility -----------------------------------------------------------------------------
    void accessibilityItems(Array* out)
        {
        UXRect a = self.absoluteFrame();
        for (i32 i = 0; i < diagram.shapeCount(); i = i + 1)
            {
            UXDiagramShape* s = diagram.shapeAt(i);
            String* w = diagram.accessibilityWords(UX_DIAGRAM_HIT_SHAPE, i);
            if (w.byteLength() == (u32)0)
                {
                continue;
                }
            out.add(UXAccItem.withWords(UX_ROLE_CUSTOM, UXStr.dup(w.cString()), (i32)a.x + self.toViewX(s.x), (i32)a.y + self.toViewY(s.y),
                                        UXDiagramView.scale(s.w, zoom), UXDiagramView.scale(s.h, zoom)));
            }
        for (i32 i = 0; i < diagram.connectorCount(); i = i + 1)
            {
            UXDiagramConnector* c = diagram.connectorAt(i);
            if (c.from.byteLength() == (u32)0 || c.to.byteLength() == (u32)0)
                {
                continue; // a lifeline or a free line: no ends to name
                }
            i32 mx = 0;
            i32 my = 0;
            UXDiagram.midpoint(c.polyline(), &mx, &my);
            out.add(UXAccItem.withWords(UX_ROLE_CUSTOM, UXStr.dup(diagram.accessibilityWords(UX_DIAGRAM_HIT_CONNECTOR, i).cString()),
                                        (i32)a.x + self.toViewX(mx) - 4, (i32)a.y + self.toViewY(my) - 4, 8, 8));
            }
        }

    // ---- export ------------------------------------------------------------------------------------
    String* toSVG(void)
        {
        return diagram.toSVG();
        }
    // The view as it is drawn now (its zoom and pan), from the window; nil off screen.
    UXImage* snapshot(void)
        {
        if (owner == (UXViewTree*)0 || owner.winHandle == 0 || gDriver == (UXViewDriver*)0)
            {
            return (UXImage*)0;
            }
        UXRect r = self.absoluteFrame();
        UXImage* im = UXImage.make((i32)r.w, (i32)r.h);
        if (im == (UXImage*)0)
            {
            return (UXImage*)0;
            }
        owner.flush(); // the pending display pass first: the picture shows what the screen will
        if (gDriver.windowSnapshot(owner.winHandle, (i32)r.x, (i32)r.y, (i32)r.w, (i32)r.h, im.px) == 0)
            {
            return (UXImage*)0;
            }
        return im;
        }
    Data* toPNG(void)
        {
        UXImage* im = self.snapshot();
        return im != (UXImage*)0 ? UXPngEncode.encode(im) : (Data*)0;
        }
    // The diagram as a PDF at `path`: its SVG, printed (vector, the words as text) where the backend
    // prints HTML to a file (UXPrint): AppKit, GTK.  False elsewhere: on the web the browser's own print
    // dialog saves PDFs (print the SVG there), and Win32 has no HTML-to-PDF path.
    bool toPDF(u8* path)
        {
#if ARCH_wasm32
        return false;
#endif
        String* html = String.withCString((u8*)"<!DOCTYPE html><html><head><meta charset=\"utf-8\"><style>html,body{margin:0}</style></head><body>");
        html.append(diagram.toSVG());
        html.appendCString((u8*)"</body></html>");
        return UXPrint.htmlToPDF(html.cString(), path, (UXHTMLViewDelegate*)0);
        }
    }
