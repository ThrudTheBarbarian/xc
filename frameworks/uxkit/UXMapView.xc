// UXMapView.xc — an offline tile map on the screen: a drawn view over a UXMap (the camera, the tiles
// the app supplies, the markers and shapes).  It draws the same on every backend, through UXGraphics.
//
//     UXMapView* mv = new UXMapView();
//     content.addSubview(mv, UXGeom.make(0, 0, 600, 400));
//     mv.map.source = (UXMapTileSource*)myTiles;
//     mv.map.setCenter(51.5074, -0.1278, 10.0);
//     mv.delegate = (UXMapViewDelegate*)self;    // taps and long presses, with the id under them
//
// Pan by dragging, with the arrow keys, or by scrolling (two fingers on a trackpad).  Zoom with the
// wheel while Command (Control elsewhere) is held, by pinching, with + and -, or by double-clicking
// (double-tapping), always about the pointer.  A screen reader hears the centre and zoom, and each
// marker on the screen as an element of its own.
#import "UXView.xc"
#import "UXEvent.xc"
#import "UXMap.xc"

#define UX_MAP_KEY_STEP 64      // points the arrow keys move the map
#define UX_MAP_DOUBLE_MS 400    // the most time between the clicks of a double-click
#define UX_MAP_HOLD_MS 500      // how long a press stays still to be a long press

protocol UXMapViewDelegate
    {
    // A tap or click that did not move: the marker or shape under it (its id, or nil) and where it was.
    optional void mapTapped(UXMapView * v, u8* ident, double lat, double lon);
    // A press held still: the same.
    optional void mapLongPressed(UXMapView * v, u8* ident, double lat, double lon);
    // The camera moved (a pan or a zoom, by the user or by code).
    optional void mapMoved(UXMapView * v);
    }

class UXMapView : UXView
    {
    UXMap* map;
    weak : UXMapViewDelegate* delegate;
    i32 downX;
    i32 downY;
    i32 lastX;
    i32 lastY;
    bool moved;
    bool held;
    i64 lastClick;
    i32 lastClickX;
    i32 lastClickY;
    void init(void)
        {
        super.init();
        map = new UXMap();
        map.onChange = &self.mapChanged;
        self.setAccessibilityLabel((u8*)"Map");
        }
    void setFrame(UXRect f)
        {
        super.setFrame(f);
        map.setSize((i32)f.w, (i32)f.h);
        }
    void mapChanged(UXMap* m)
        {
        u8* d = map.describe();
        self.setAccessibilityValue(d);
        free((pointer)d);
        self.setNeedsDisplay();
        if (delegate != (UXMapViewDelegate*)0)
            {
            callback f void(UXMapView* v) = &delegate.mapMoved;
            if (f)
                {
                f(self);
                }
            }
        }
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        UXRect b = self.bounds();
        map.draw(g, (i32)b.w, (i32)b.h);
        }
    bool acceptsFirstResponder(void)
        {
        return true;
        }

    // ---- the pointer -------------------------------------------------------------------------------
    i32 localX(UXEvent* e)
        {
        return (i32)e.x - (i32)self.absoluteFrame().x;
        }
    i32 localY(UXEvent* e)
        {
        return (i32)e.y - (i32)self.absoluteFrame().y;
        }
    void mouseDown(UXEvent* e)
        {
        i32 x = self.localX(e);
        i32 y = self.localY(e);
        i64 now = MonotonicClock.monotonicNanos();
        i32 ddx = x - lastClickX;
        i32 ddy = y - lastClickY;
        if (lastClick != (i64)0 && now - lastClick < (i64)UX_MAP_DOUBLE_MS * (i64)1000000 && ddx * ddx + ddy * ddy <= (i32)64)
            {
            lastClick = (i64)0; // a double-click: zoom in a level about it
            map.zoomBy(1.0, (double)x, (double)y);
            return;
            }
        lastClick = now;
        lastClickX = x;
        lastClickY = y;
        downX = x;
        downY = y;
        lastX = x;
        lastY = y;
        moved = false;
        held = false;
        self.trackMouse(e);
        }
    void mouseDragged(UXEvent* e)
        {
        i32 x = self.localX(e);
        i32 y = self.localY(e);
        i32 dx = x - downX;
        i32 dy = y - downY;
        if (!moved && dx * dx + dy * dy > (i32)16)
            {
            moved = true;
            lastClick = (i64)0;
            }
        if (moved && !held)
            {
            map.panBy((double)(x - lastX), (double)(y - lastY));
            }
        lastX = x;
        lastY = y;
        }
    void mouseUp(UXEvent* e)
        {
        if (moved || held)
            {
            return;
            }
        self.report(false, self.localX(e), self.localY(e));
        }
    i32 holdDelay(void)
        {
        return (i32)UX_MAP_HOLD_MS;
        }
    void mouseHeld(UXEvent* e)
        {
        if (moved)
            {
            return;
            }
        held = true;
        lastClick = (i64)0;
        self.report(true, downX, downY);
        }
    void report(bool longPress, i32 x, i32 y)
        {
        if (delegate == (UXMapViewDelegate*)0)
            {
            return;
            }
        double lat = 0.0;
        double lon = 0.0;
        map.coordinateAt((double)x, (double)y, &lat, &lon);
        u8* ident = map.idAt((double)x, (double)y);
        if (longPress)
            {
            callback f void(UXMapView* v, u8* i, double la, double lo) = &delegate.mapLongPressed;
            if (f)
                {
                f(self, ident, lat, lon);
                }
            }
        else
            {
            callback f void(UXMapView* v, u8* i, double la, double lo) = &delegate.mapTapped;
            if (f)
                {
                f(self, ident, lat, lon);
                }
            }
        }
    // Scrolling pans; with Command or Control held it zooms about the pointer.
    void scrollWheel(UXEvent* e)
        {
        if (((u16)e.modifiers & (u16)(UX_MOD_CMD | UX_MOD_CTRL)) != (u16)0)
            {
            map.zoomBy(-(double)e.b / 400.0, (double)self.localX(e), (double)self.localY(e));
            return;
            }
        map.panBy(-(double)e.dx, -(double)e.b);
        }
    // A pinch: e.a is the change in scale, in thousandths.
    void magnify(UXEvent* e)
        {
        double f = 1.0 + (double)e.a / 1000.0;
        if (f <= 0.0)
            {
            return;
            }
        map.zoomBy(Math.ln(f) / Math.ln((double)2.0), (double)self.localX(e), (double)self.localY(e));
        }
    void keyDown(UXEvent* e)
        {
        u16 k = e.key;
        u16 ch = k & (u16)UX_KEY_ASCII;
        UXRect b = self.bounds();
        double hx = (double)b.w / 2.0;
        double hy = (double)b.h / 2.0;
        if (k == (u16)UX_KEY_LEFT)
            {
            map.panBy((double)UX_MAP_KEY_STEP, 0.0);
            }
        else if (k == (u16)UX_KEY_RIGHT)
            {
            map.panBy(-(double)UX_MAP_KEY_STEP, 0.0);
            }
        else if (k == (u16)UX_KEY_UP)
            {
            map.panBy(0.0, (double)UX_MAP_KEY_STEP);
            }
        else if (k == (u16)UX_KEY_DOWN)
            {
            map.panBy(0.0, -(double)UX_MAP_KEY_STEP);
            }
        else if (ch == (u16)'+' || ch == (u16)'=')
            {
            map.zoomBy(1.0, hx, hy);
            }
        else if (ch == (u16)'-' || ch == (u16)'_')
            {
            map.zoomBy(-1.0, hx, hy);
            }
        else
            {
            super.keyDown(e);
            }
        }

    // ---- for a screen reader -----------------------------------------------------------------------
    // Each marker on the screen, by its label (or its id).
    void accessibilityItems(Array* out)
        {
        UXRect a = self.absoluteFrame();
        double s = map.scale();
        for (u32 i = (u32)0; i < map.markers.count(); i = i + (u32)1)
            {
            UXMapMarker* m = (UXMapMarker* ?)map.markers.get(i);
            i32 px = UXMap.iround((m.wx - map.cx) * s + (double)map.width / 2.0);
            i32 py = UXMap.iround((m.wy - map.cy) * s + (double)map.height / 2.0);
            if (px < (i32)0 || py < (i32)0 || px > map.width || py > map.height)
                {
                continue;
                }
            u8* words = m.label != (u8*)0 && m.label[0] != (u8)0 ? m.label : m.ident;
            UXAccItem* it = UXAccItem.withWords((i32)UX_ROLE_CUSTOM, UXStr.dup(words), (i32)a.x + px - (i32)9,
                                                (i32)a.y + py - (i32)26, (i32)18, (i32)26);
            it.roleDescription = (u8*)"map marker";
            out.add((Object*)it);
            }
        }
    }
