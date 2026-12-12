// UXMap.xc — an offline tile map: the camera, the Web Mercator projection, the tiles the app supplies,
// the markers and shapes drawn over them, hit testing, and drawing into any UXGraphics.  UXMapView puts
// one on screen; this half has no view, so it is tested headless.
//
//     UXMap* m = new UXMap();
//     m.source = (UXMapTileSource*)myTiles;      // tiles from a file or a folder the app manages
//     m.setCenter(51.5074, -0.1278, 10.0);
//     m.addMarker((u8*)"home", 51.5074, -0.1278, (u8*)"Home");
//
// TILES are the standard 256-pixel z/x/y squares of the Web Mercator ("slippy map") scheme, x to the
// east and y to the south.  The app supplies them; nothing here opens a network connection.  A tile
// asked for and not supplied at once is pending until the app delivers it (deliverTileImage or
// deliverTileData) or says there is none (tileMissing); while a tile is pending, a cached tile from a
// lower zoom level that covers it is drawn scaled in its place.  Decoded tiles are kept in a cache of
// cacheLimit tiles, the least recently drawn going first.
//
// THE CAMERA is a centre and a zoom.  The zoom may be fractional: the tiles of the nearest whole level
// are drawn scaled.  Positions are kept in world units (0..1 across and down the whole world), so the
// projection runs once per coordinate and drawing is arithmetic.
#import <Math.xc>
#import "MonotonicClock.xc"
#import "UXGraphics.xc"
#import "UXPainter.xc"
#import "UXShapePath.xc"
#import "UXImage.xc"
#import "UXPng.xc"
#import "UXJpeg.xc"
#import "UXString.xc"
#import "UXTextLayout.xc"

#define UX_MAP_TILE 256
#define UX_MAP_ZOOM_TOP 22              // the highest zoom level a map can be set to
#define UX_MAP_FALLBACK 4               // how many levels up to look for a tile to stand in

// Where a map's tiles come from.  An app supplies a tile either at once (an image, or PNG or JPEG
// bytes) or later, through UXMap.deliverTileImage / deliverTileData; returning nil from both says
// "later".  Calls come on the main thread; deliveries must too.
protocol UXMapTileSource
    {
    optional UXImage* mapTileImage(UXMap * m, i32 z, i32 x, i32 y);
    optional Data* mapTileData(UXMap * m, i32 z, i32 x, i32 y);
    }

class UXMapTile : Object
    {
    i32 z;
    i32 x;
    i32 y;
    UXImage* image; // nil while pending, or when there is none
    bool missing;   // the app said there is no such tile
    u64 used;       // when it was last drawn (the cache's clock)
    }

// A point on the map: a pin (or the app's picture) and an optional label.
class UXMapMarker : Object
    {
    u8* ident;
    u8* label;
    double lat;
    double lon;
    double wx; // the position in world units
    double wy;
    UXImage* image; // nil: the default pin
    void dealloc(void)
        {
        if (ident != (u8*)0)
            {
            free((pointer)ident);
            }
        if (label != (u8*)0)
            {
            free((pointer)label);
            }
        }
    void setLabel(u8* s)
        {
        u8* old = label;
        label = s != (u8*)0 ? UXStr.dup(s) : (u8*)0;
        if (old != (u8*)0)
            {
            free((pointer)old);
            }
        }
    void setImage(UXImage* img)
        {
        image = img;
        }
    }

// A line through points, or a closed area, in latitude and longitude.
class UXMapShape : Object
    {
    u8* ident;
    bool closed;   // a polygon: filled and outlined; else a polyline: stroked
    i32 stroke;    // 0xAARRGGBB, 0 = none
    double width;  // the stroke's width in points
    i32 fill;      // 0xAARRGGBB, 0 = none (a polygon's)
    Array* points; // UXMapPoint
    void init(void)
        {
        points = new Array();
        stroke = UXPainter.rgba((i32)30, (i32)100, (i32)220, (i32)255);
        width = 3.0;
        fill = (i32)0;
        }
    void dealloc(void)
        {
        if (ident != (u8*)0)
            {
            free((pointer)ident);
            }
        }
    void addPoint(double lat, double lon)
        {
        UXMapPoint* p = new UXMapPoint();
        p.lat = lat;
        p.lon = lon;
        p.wx = UXMap.worldX(lon);
        p.wy = UXMap.worldY(lat);
        points.add((Object*)p);
        }
    i32 pointCount(void)
        {
        return (i32)points.count();
        }
    void setStroke(i32 r, i32 g, i32 b, i32 a, double w)
        {
        stroke = a > (i32)0 ? UXPainter.rgba(r, g, b, a) : (i32)0;
        width = w;
        }
    void setFill(i32 r, i32 g, i32 b, i32 a)
        {
        fill = a > (i32)0 ? UXPainter.rgba(r, g, b, a) : (i32)0;
        }
    }

class UXMapPoint : Object
    {
    double lat;
    double lon;
    double wx;
    double wy;
    }

class UXMap : Object
    {
    UXMapTileSource* source;
    double cx; // the centre, in world units
    double cy;
    double zoom;
    double minZoom;
    double maxZoom;
    bool bounded; // the centre stays inside [bx0,bx1] x [by0,by1] (world units)
    double bx0;
    double by0;
    double bx1;
    double by1;
    i32 width; // the size it is drawn at, in points
    i32 height;
    Array* tiles; // UXMapTile
    u32 cacheLimit;
    u64 clock;
    Array* markers; // UXMapMarker
    Array* shapes;  // UXMapShape
    u8* attribution;
    i32 background;                    // 0xAARRGGBB behind the tiles
    callback onChange void(UXMap* m);  // the camera moved or a tile arrived: draw again
    void init(void)
        {
        cx = 0.5;
        cy = 0.5;
        zoom = 0.0;
        minZoom = 0.0;
        maxZoom = 19.0;
        tiles = new Array();
        cacheLimit = (u32)256;
        markers = new Array();
        shapes = new Array();
        background = UXPainter.rgb((i32)224, (i32)224, (i32)220);
        width = (i32)256;
        height = (i32)256;
        }
    void dealloc(void)
        {
        if (attribution != (u8*)0)
            {
            free((pointer)attribution);
            }
        }

    // ---- the projection (Web Mercator), in world units 0..1 ---------------------------------------
    // Pi, computed: a long floating literal can lose its double precision where the compiler folds it.
    static double pi(void)
        {
        return 4.0 * Math.atan((double)1.0); // a double argument: an unsuffixed literal would pick the float atan
        }
    // Where Web Mercator's square ends, north and south (85.0511...): the latitude of its top edge.
    static double maxLatitude(void)
        {
        return UXMap.latOf(0.0);
        }
    static double worldX(double lon)
        {
        return (lon + 180.0) / 360.0;
        }
    static double worldY(double lat)
        {
        double top = UXMap.maxLatitude();
        double la = lat > top ? top : (lat < -top ? -top : lat);
        double pi = UXMap.pi();
        double r = la * pi / 180.0;
        return 0.5 - Math.ln(Math.tan(pi / 4.0 + r / 2.0)) / (2.0 * pi);
        }
    static double lonOf(double wx)
        {
        return wx * 360.0 - 180.0;
        }
    static double latOf(double wy)
        {
        double pi = UXMap.pi();
        double n = pi * (1.0 - 2.0 * wy);
        double sinh = (Math.exp(n) - Math.exp(-n)) / 2.0;
        return Math.atan(sinh) * 180.0 / pi;
        }
    // The tile at zoom level z that holds a point.
    static void tileAt(double lat, double lon, i32 z, i32* x, i32* y)
        {
        i32 n = (i32)1 << z;
        i32 tx = UXMap.ifloor(UXMap.worldX(lon) * (double)n);
        i32 ty = UXMap.ifloor(UXMap.worldY(lat) * (double)n);
        *x = tx < (i32)0 ? (i32)0 : (tx >= n ? n - (i32)1 : tx);
        *y = ty < (i32)0 ? (i32)0 : (ty >= n ? n - (i32)1 : ty);
        }
    static bool same(u8* a, u8* b)
        {
        if (a == (u8*)0 || b == (u8*)0)
            {
            return a == b;
            }
        i32 i = (i32)0;
        while (a[i] != (u8)0 && a[i] == b[i])
            {
            i = i + (i32)1;
            }
        return a[i] == b[i];
        }
    static i32 ifloor(double v)
        {
        i32 i = (i32)v;
        return (double)i > v ? i - (i32)1 : i;
        }
    static i32 iround(double v)
        {
        return UXMap.ifloor(v + 0.5);
        }
    // 2 to the power z, exactly for a whole z.
    static double pow2(double z)
        {
        i32 zi = UXMap.ifloor(z);
        double f = z - (double)zi;
        double s = (double)((i64)1 << (i64)(zi < (i32)0 ? (i32)0 : zi));
        if (zi < (i32)0)
            {
            s = 1.0 / (double)((i64)1 << (i64)(-zi));
            }
        return f == 0.0 ? s : s * Math.pow((double)2.0, f);
        }

    // ---- the camera --------------------------------------------------------------------------------
    // How many points the whole world spans at the current zoom.
    double scale(void)
        {
        return (double)UX_MAP_TILE * UXMap.pow2(zoom);
        }
    // The whole zoom level whose tiles are drawn: the nearest to the zoom, within the limits.
    i32 tileLevel(void)
        {
        i32 z = UXMap.iround(zoom);
        i32 top = UXMap.ifloor(maxZoom);
        z = z > top ? top : z;
        return z < (i32)0 ? (i32)0 : z;
        }
    void setSize(i32 w, i32 h)
        {
        width = w;
        height = h;
        }
    void setCenter(double lat, double lon, double z)
        {
        cx = UXMap.worldX(lon);
        cy = UXMap.worldY(lat);
        zoom = z;
        self.clampCamera();
        self.changed();
        }
    double centerLatitude(void)
        {
        return UXMap.latOf(cy);
        }
    double centerLongitude(void)
        {
        return UXMap.lonOf(cx);
        }
    double zoomLevel(void)
        {
        return zoom;
        }
    void setZoomLimits(double lo, double hi)
        {
        minZoom = lo < 0.0 ? 0.0 : lo;
        maxZoom = hi > (double)UX_MAP_ZOOM_TOP ? (double)UX_MAP_ZOOM_TOP : hi;
        if (maxZoom < minZoom)
            {
            maxZoom = minZoom;
            }
        self.clampCamera();
        self.changed();
        }
    // Keep the centre within a box (degrees); clearBounds lets it go anywhere again.
    void setBounds(double south, double west, double north, double east)
        {
        bounded = true;
        bx0 = UXMap.worldX(west);
        bx1 = UXMap.worldX(east);
        by0 = UXMap.worldY(north);
        by1 = UXMap.worldY(south);
        self.clampCamera();
        self.changed();
        }
    void clearBounds(void)
        {
        bounded = false;
        }
    void clampCamera(void)
        {
        zoom = zoom < minZoom ? minZoom : (zoom > maxZoom ? maxZoom : zoom);
        double x0 = bounded ? bx0 : 0.0;
        double x1 = bounded ? bx1 : 1.0;
        double y0 = bounded ? by0 : 0.0;
        double y1 = bounded ? by1 : 1.0;
        cx = cx < x0 ? x0 : (cx > x1 ? x1 : cx);
        cy = cy < y0 ? y0 : (cy > y1 ? y1 : cy);
        }
    // A point in the view (from its top left) for a coordinate, and back.
    void pointFor(double lat, double lon, double* x, double* y)
        {
        double s = self.scale();
        *x = (UXMap.worldX(lon) - cx) * s + (double)width / 2.0;
        *y = (UXMap.worldY(lat) - cy) * s + (double)height / 2.0;
        }
    void coordinateAt(double x, double y, double* lat, double* lon)
        {
        double s = self.scale();
        *lon = UXMap.lonOf(cx + (x - (double)width / 2.0) / s);
        *lat = UXMap.latOf(cy + (y - (double)height / 2.0) / s);
        }
    // Move the map with a drag: dx, dy in points (right and down move the map right and down).
    void panBy(double dx, double dy)
        {
        double s = self.scale();
        cx = cx - dx / s;
        cy = cy - dy / s;
        self.clampCamera();
        self.changed();
        }
    // Zoom by dz levels, keeping the place under (ax, ay) where it is.
    void zoomBy(double dz, double ax, double ay)
        {
        double s = self.scale();
        double wx = cx + (ax - (double)width / 2.0) / s;
        double wy = cy + (ay - (double)height / 2.0) / s;
        zoom = zoom + dz;
        zoom = zoom < minZoom ? minZoom : (zoom > maxZoom ? maxZoom : zoom);
        double s2 = self.scale();
        cx = wx - (ax - (double)width / 2.0) / s2;
        cy = wy - (ay - (double)height / 2.0) / s2;
        self.clampCamera();
        self.changed();
        }
    void changed(void)
        {
        if (onChange)
            {
            onChange(self);
            }
        }

    // ---- tiles -------------------------------------------------------------------------------------
    UXMapTile* findTile(i32 z, i32 x, i32 y)
        {
        for (u32 i = (u32)0; i < tiles.count(); i = i + (u32)1)
            {
            UXMapTile* t = (UXMapTile* ?)tiles.get(i);
            if (t.z == z && t.x == x && t.y == y)
                {
                return t;
                }
            }
        return (UXMapTile*)0;
        }
    // The tile to draw at z/x/y: from the cache, or asked of the source (once, until it is delivered).
    UXMapTile* tile(i32 z, i32 x, i32 y)
        {
        clock = clock + (u64)1;
        UXMapTile* t = self.findTile(z, x, y);
        if (t != (UXMapTile*)0)
            {
            t.used = clock;
            return t;
            }
        t = new UXMapTile();
        t.z = z;
        t.x = x;
        t.y = y;
        t.used = clock;
        tiles.add((Object*)t);
        if (source != (UXMapTileSource*)0)
            {
            callback fi UXImage*(UXMap* m, i32 z, i32 x, i32 y) = &source.mapTileImage;
            if (fi)
                {
                t.image = fi(self, z, x, y);
                }
            if (t.image == (UXImage*)0)
                {
                callback fd Data*(UXMap* m, i32 z, i32 x, i32 y) = &source.mapTileData;
                if (fd)
                    {
                    t.image = UXMap.decode(fd(self, z, x, y));
                    }
                }
            }
        self.evict();
        return t;
        }
    // PNG or JPEG bytes, by their signature; nil for anything else.
    static UXImage* decode(Data* d)
        {
        if (d == (Data*)0 || d.length() < (u32)4)
            {
            return (UXImage*)0;
            }
        u8* b = d.bytes();
        if (b[0] == (u8)$89 && b[1] == (u8)$50)
            {
            return UXPng.decode(b, (i32)d.length());
            }
        if (b[0] == (u8)$FF && b[1] == (u8)$D8)
            {
            return UXJpeg.decode(b, (i32)d.length());
            }
        return (UXImage*)0;
        }
    // A tile the source could not give at once.
    void deliverTileImage(i32 z, i32 x, i32 y, UXImage* img)
        {
        UXMapTile* t = self.findTile(z, x, y);
        if (t == (UXMapTile*)0)
            {
            clock = clock + (u64)1;
            t = new UXMapTile();
            t.z = z;
            t.x = x;
            t.y = y;
            t.used = clock;
            tiles.add((Object*)t);
            }
        t.image = img;
        t.missing = img == (UXImage*)0;
        self.evict();
        self.changed();
        }
    void deliverTileData(i32 z, i32 x, i32 y, Data* d)
        {
        self.deliverTileImage(z, x, y, UXMap.decode(d));
        }
    void tileMissing(i32 z, i32 x, i32 y)
        {
        self.deliverTileImage(z, x, y, (UXImage*)0);
        }
    // Forget every tile (the source has changed): each is asked for again as it is drawn.
    void reloadTiles(void)
        {
        tiles.removeAll();
        self.changed();
        }
    u32 cachedTileCount(void)
        {
        return tiles.count();
        }
    void setCacheLimit(u32 n)
        {
        cacheLimit = n < (u32)1 ? (u32)1 : n;
        self.evict();
        }
    void evict(void)
        {
        while (tiles.count() > cacheLimit)
            {
            u32 oldest = (u32)0;
            u64 best = (u64)$FFFFFFFFFFFFFFFF;
            for (u32 i = (u32)0; i < tiles.count(); i = i + (u32)1)
                {
                UXMapTile* t = (UXMapTile* ?)tiles.get(i);
                if (t.used < best)
                    {
                    best = t.used;
                    oldest = i;
                    }
                }
            tiles.removeAt(oldest);
            }
        }

    // ---- annotations -------------------------------------------------------------------------------
    UXMapMarker* addMarker(u8* ident, double lat, double lon, u8* label)
        {
        UXMapMarker* m = new UXMapMarker();
        m.ident = UXStr.dup(ident != (u8*)0 ? ident : (u8*)"");
        m.setLabel(label);
        m.lat = lat;
        m.lon = lon;
        m.wx = UXMap.worldX(lon);
        m.wy = UXMap.worldY(lat);
        markers.add((Object*)m);
        self.changed();
        return m;
        }
    UXMapShape* addPolyline(u8* ident)
        {
        UXMapShape* s = new UXMapShape();
        s.ident = UXStr.dup(ident != (u8*)0 ? ident : (u8*)"");
        shapes.add((Object*)s);
        self.changed();
        return s;
        }
    UXMapShape* addPolygon(u8* ident)
        {
        UXMapShape* s = self.addPolyline(ident);
        s.closed = true;
        s.setStroke((i32)30, (i32)100, (i32)220, (i32)255, 2.0);
        s.setFill((i32)30, (i32)100, (i32)220, (i32)64);
        return s;
        }
    UXMapMarker* marker(u8* ident)
        {
        for (u32 i = (u32)0; i < markers.count(); i = i + (u32)1)
            {
            UXMapMarker* m = (UXMapMarker* ?)markers.get(i);
            if (UXMap.same(m.ident, ident))
                {
                return m;
                }
            }
        return (UXMapMarker*)0;
        }
    // Take away the marker or shape with this id.
    void removeAnnotation(u8* ident)
        {
        for (u32 i = (u32)0; i < markers.count(); i = i + (u32)1)
            {
            if (UXMap.same(((UXMapMarker* ?)markers.get(i)).ident, ident))
                {
                markers.removeAt(i);
                self.changed();
                return;
                }
            }
        for (u32 j = (u32)0; j < shapes.count(); j = j + (u32)1)
            {
            if (UXMap.same(((UXMapShape* ?)shapes.get(j)).ident, ident))
                {
                shapes.removeAt(j);
                self.changed();
                return;
                }
            }
        }
    void removeAllAnnotations(void)
        {
        markers.removeAll();
        shapes.removeAll();
        self.changed();
        }
    void setAttribution(u8* s)
        {
        u8* old = attribution;
        attribution = s != (u8*)0 ? UXStr.dup(s) : (u8*)0;
        if (old != (u8*)0)
            {
            free((pointer)old);
            }
        self.changed();
        }

    // ---- hit testing -------------------------------------------------------------------------------
    // The id of the marker or shape under a point in the view, or nil: markers first (the last added
    // on top), then lines within a few points of the stroke, then areas.
    u8* idAt(double x, double y)
        {
        double s = self.scale();
        for (i32 i = (i32)markers.count() - (i32)1; i >= (i32)0; i = i - (i32)1)
            {
            UXMapMarker* m = (UXMapMarker* ?)markers.get((u32)i);
            double px = (m.wx - cx) * s + (double)width / 2.0;
            double py = (m.wy - cy) * s + (double)height / 2.0;
            double hw = m.image != (UXImage*)0 ? (double)m.image.w / 2.0 : 9.0;
            double hh = m.image != (UXImage*)0 ? (double)m.image.h : 26.0;
            if (x >= px - hw && x <= px + hw && y >= py - hh && y <= py)
                {
                return m.ident;
                }
            }
        for (i32 j = (i32)shapes.count() - (i32)1; j >= (i32)0; j = j - (i32)1)
            {
            UXMapShape* sh = (UXMapShape* ?)shapes.get((u32)j);
            if (self.nearShape(sh, x, y, s))
                {
                return sh.ident;
                }
            }
        return (u8*)0;
        }
    bool nearShape(UXMapShape* sh, double x, double y, double s)
        {
        i32 n = sh.pointCount();
        double tol = sh.width / 2.0 + 4.0;
        bool inside = false;
        for (i32 i = (i32)0; i < n; i = i + (i32)1)
            {
            if (!sh.closed && i == n - (i32)1)
                {
                break;
                }
            UXMapPoint* a = (UXMapPoint* ?)sh.points.get((u32)i);
            UXMapPoint* b = (UXMapPoint* ?)sh.points.get((u32)((i + (i32)1) % n));
            double ax = (a.wx - cx) * s + (double)width / 2.0;
            double ay = (a.wy - cy) * s + (double)height / 2.0;
            double bx = (b.wx - cx) * s + (double)width / 2.0;
            double by = (b.wy - cy) * s + (double)height / 2.0;
            if (UXMap.segmentDistance(x, y, ax, ay, bx, by) <= tol)
                {
                return true;
                }
            // even-odd crossing, for an area
            if ((ay > y) != (by > y) && x < (bx - ax) * (y - ay) / (by - ay) + ax)
                {
                inside = !inside;
                }
            }
        return sh.closed && inside;
        }
    static double segmentDistance(double px, double py, double ax, double ay, double bx, double by)
        {
        double dx = bx - ax;
        double dy = by - ay;
        double len2 = dx * dx + dy * dy;
        double t = len2 > 0.0 ? ((px - ax) * dx + (py - ay) * dy) / len2 : 0.0;
        t = t < 0.0 ? 0.0 : (t > 1.0 ? 1.0 : t);
        double qx = ax + t * dx - px;
        double qy = ay + t * dy - py;
        return Math.sqrt(qx * qx + qy * qy);
        }

    // ---- drawing -----------------------------------------------------------------------------------
    // Everything, into g, for a view w by h points: the background, the tiles, the shapes, the markers
    // and the attribution.
    void draw(UXGraphics* g, i32 w, i32 h)
        {
        width = w;
        height = h;
        g.fillRectRGB(UXGeom.make((i16)0, (i16)0, (i16)w, (i16)h), (background >> (i32)16) & (i32)255,
                      (background >> (i32)8) & (i32)255, background & (i32)255);
        self.drawTiles(g);
        for (u32 i = (u32)0; i < shapes.count(); i = i + (u32)1)
            {
            self.drawShape(g, (UXMapShape* ?)shapes.get(i));
            }
        for (u32 j = (u32)0; j < markers.count(); j = j + (u32)1)
            {
            self.drawMarker(g, (UXMapMarker* ?)markers.get(j));
            }
        self.drawAttribution(g);
        }
    void drawTiles(UXGraphics* g)
        {
        i32 z = self.tileLevel();
        i32 n = (i32)1 << z;
        double s = self.scale();
        double tp = s / (double)n; // a tile's size on the screen
        double ox = cx * s - (double)width / 2.0;
        double oy = cy * s - (double)height / 2.0;
        i32 i0 = UXMap.ifloor(ox / tp);
        i32 j0 = UXMap.ifloor(oy / tp);
        i32 i1 = UXMap.ifloor((ox + (double)width) / tp);
        i32 j1 = UXMap.ifloor((oy + (double)height) / tp);
        i0 = i0 < (i32)0 ? (i32)0 : i0;
        j0 = j0 < (i32)0 ? (i32)0 : j0;
        i1 = i1 >= n ? n - (i32)1 : i1;
        j1 = j1 >= n ? n - (i32)1 : j1;
        for (i32 j = j0; j <= j1; j = j + (i32)1)
            {
            for (i32 i = i0; i <= i1; i = i + (i32)1)
                {
                // whole-point edges from the tile grid, so neighbours meet with no gap or overlap
                i32 dx = UXMap.iround((double)i * tp - ox);
                i32 dy = UXMap.iround((double)j * tp - oy);
                i32 dw = UXMap.iround((double)(i + (i32)1) * tp - ox) - dx;
                i32 dh = UXMap.iround((double)(j + (i32)1) * tp - oy) - dy;
                UXMapTile* t = self.tile(z, i, j);
                if (t.image != (UXImage*)0)
                    {
                    self.blit(g, t.image, (i32)0, (i32)0, t.image.w, t.image.h, dx, dy, dw, dh);
                    }
                else
                    {
                    self.drawFallback(g, z, i, j, dx, dy, dw, dh);
                    }
                }
            }
        }
    // A cached tile from a lower level that covers z/i/j, the right part of it scaled up.
    void drawFallback(UXGraphics* g, i32 z, i32 i, i32 j, i32 dx, i32 dy, i32 dw, i32 dh)
        {
        for (i32 k = (i32)1; k <= (i32)UX_MAP_FALLBACK && z - k >= (i32)0; k = k + (i32)1)
            {
            UXMapTile* p = self.findTile(z - k, i >> k, j >> k);
            if (p != (UXMapTile*)0 && p.image != (UXImage*)0)
                {
                i32 part = p.image.w >> k;
                i32 sx = (i & (((i32)1 << k) - (i32)1)) * part;
                i32 sy = (j & (((i32)1 << k) - (i32)1)) * (p.image.h >> k);
                if (part > (i32)0)
                    {
                    self.blit(g, p.image, sx, sy, part, p.image.h >> k, dx, dy, dw, dh);
                    }
                return;
                }
            }
        }
    // A region of an image into a rect, clipped to the view (so a backend that does not clip to its
    // view draws the same).
    void blit(UXGraphics* g, UXImage* img, i32 sx, i32 sy, i32 sw, i32 sh, i32 dx, i32 dy, i32 dw, i32 dh)
        {
        if (dw <= (i32)0 || dh <= (i32)0 || sw <= (i32)0 || sh <= (i32)0)
            {
            return;
            }
        i32 x0 = dx < (i32)0 ? (i32)0 : dx;
        i32 y0 = dy < (i32)0 ? (i32)0 : dy;
        i32 x1 = dx + dw > width ? width : dx + dw;
        i32 y1 = dy + dh > height ? height : dy + dh;
        if (x1 <= x0 || y1 <= y0)
            {
            return;
            }
        // the source region that lands on the clipped rect
        i32 cs0 = sx + ((x0 - dx) * sw) / dw;
        i32 cs1 = sx + ((x1 - dx) * sw + dw - (i32)1) / dw;
        i32 ct0 = sy + ((y0 - dy) * sh) / dh;
        i32 ct1 = sy + ((y1 - dy) * sh + dh - (i32)1) / dh;
        img.drawIn(g, UXGeom.make((i16)cs0, (i16)ct0, (i16)(cs1 - cs0), (i16)(ct1 - ct0)),
                   UXGeom.make((i16)x0, (i16)y0, (i16)(x1 - x0), (i16)(y1 - y0)), (i32)255);
        }
    static i16 clampPt(double v)
        {
        i32 i = UXMap.iround(v);
        return (i16)(i > (i32)30000 ? (i32)30000 : (i < (i32)-30000 ? (i32)-30000 : i));
        }
    void drawShape(UXGraphics* g, UXMapShape* sh)
        {
        i32 n = sh.pointCount();
        if (n < (i32)2)
            {
            return;
            }
        double s = self.scale();
        UXShapePath* p = new UXShapePath();
        for (i32 i = (i32)0; i < n; i = i + (i32)1)
            {
            UXMapPoint* q = (UXMapPoint* ?)sh.points.get((u32)i);
            i16 x = UXMap.clampPt((q.wx - cx) * s + (double)width / 2.0);
            i16 y = UXMap.clampPt((q.wy - cy) * s + (double)height / 2.0);
            if (i == (i32)0)
                {
                p.moveTo(x, y);
                }
            else
                {
                p.lineTo(x, y);
                }
            }
        if (sh.closed)
            {
            p.close();
            if (sh.fill != (i32)0 && n >= (i32)3)
                {
                UXPainter.fillShape(g, p, sh.fill);
                }
            }
        if (sh.stroke != (i32)0 && sh.width > 0.0)
            {
            UXPainter.strokePath(g, p, sh.width, sh.stroke);
            }
        }
    void drawMarker(UXGraphics* g, UXMapMarker* m)
        {
        double s = self.scale();
        i32 px = UXMap.iround((m.wx - cx) * s + (double)width / 2.0);
        i32 py = UXMap.iround((m.wy - cy) * s + (double)height / 2.0);
        if (px < (i32)-64 || py < (i32)-64 || px > width + (i32)64 || py > height + (i32)64)
            {
            return;
            }
        if (m.image != (UXImage*)0)
            {
            self.blit(g, m.image, (i32)0, (i32)0, m.image.w, m.image.h, px - m.image.w / (i32)2, py - m.image.h,
                      m.image.w, m.image.h);
            }
        else
            {
            UXMap.drawPin(g, px, py);
            }
        if (m.label != (u8*)0 && m.label[0] != (u8)0)
            {
            g.drawTextRGBA(m.label, (i16)(px + (i32)11), (i16)(py - (i32)22), (i32)20, (i32)20, (i32)20, (i32)255,
                           (i32)12);
            }
        }
    // The default pin: a red head on a point, its tip at (x, y).
    static void drawPin(UXGraphics* g, i32 x, i32 y)
        {
        i16 xy[24];
        xy[0] = (i16)x;
        xy[1] = (i16)y;
        xy[2] = (i16)(x - (i32)6);
        xy[3] = (i16)(y - (i32)14);
        xy[4] = (i16)(x + (i32)6);
        xy[5] = (i16)(y - (i32)14);
        g.fillPolygonRGB(&xy[(i32)0], (i32)3, (i32)210, (i32)50, (i32)40);
        UXMap.disc(g, x, y - (i32)17, (i32)8, (i32)210, (i32)50, (i32)40);
        UXMap.disc(g, x, y - (i32)17, (i32)3, (i32)255, (i32)255, (i32)255);
        }
    // A disc as a twelve-sided polygon (the same points on every backend).
    static void disc(UXGraphics* g, i32 x, i32 y, i32 r, i32 red, i32 green, i32 blue)
        {
        // cos and sin of 0, 30, ... 330 degrees, in thousandths
        i32 c[12];
        c[0] = (i32)1000; c[1] = (i32)866; c[2] = (i32)500; c[3] = (i32)0; c[4] = (i32)-500; c[5] = (i32)-866;
        c[6] = (i32)-1000; c[7] = (i32)-866; c[8] = (i32)-500; c[9] = (i32)0; c[10] = (i32)500; c[11] = (i32)866;
        i16 xy[24];
        for (i32 k = (i32)0; k < (i32)12; k = k + (i32)1)
            {
            i32 sn = c[(k + (i32)9) % (i32)12]; // sin(a) = cos(a - 90)
            xy[k * (i32)2] = (i16)(x + (c[k] * r + (c[k] >= (i32)0 ? (i32)500 : (i32)-500)) / (i32)1000);
            xy[k * (i32)2 + (i32)1] = (i16)(y + (sn * r + (sn >= (i32)0 ? (i32)500 : (i32)-500)) / (i32)1000);
            }
        g.fillPolygonRGB(&xy[(i32)0], (i32)12, red, green, blue);
        }
    void drawAttribution(UXGraphics* g)
        {
        if (attribution == (u8*)0 || attribution[0] == (u8)0)
            {
            return;
            }
        i32 n = (i32)0;
        while (attribution[n] != (u8)0)
            {
            n = n + (i32)1;
            }
        i32 tw = UXTextLayout.spanWidth(attribution, (i32)0, n, (i32)11);
        i32 bw = tw + (i32)8;
        g.fillRectRGBA(UXGeom.make((i16)(width - bw), (i16)(height - (i32)16), (i16)bw, (i16)16), (i32)255, (i32)255,
                       (i32)255, (i32)200);
        g.drawTextRGBA(attribution, (i16)(width - bw + (i32)4), (i16)(height - (i32)14), (i32)40, (i32)40, (i32)40,
                       (i32)255, (i32)11);
        }

    // ---- for a screen reader -----------------------------------------------------------------------
    // "51.5074 N, 0.1278 W, zoom 10"
    u8* describe(void)
        {
        u8* la = UXMap.degrees(self.centerLatitude(), (u8*)"N", (u8*)"S");
        u8* lo = UXMap.degrees(self.centerLongitude(), (u8*)"E", (u8*)"W");
        u8* zs = UXStr.fromInt(UXMap.iround(zoom));
        u8* a = UXStr.append(la, (u8*)", ");
        u8* b = UXStr.append(a, lo);
        u8* c = UXStr.append(b, (u8*)", zoom ");
        u8* d = UXStr.append(c, zs);
        free((pointer)la);
        free((pointer)lo);
        free((pointer)zs);
        free((pointer)a);
        free((pointer)b);
        free((pointer)c);
        return d;
        }
    // A coordinate to four decimal places with its hemisphere: "0.1278 W".
    static u8* degrees(double v, u8* pos, u8* neg)
        {
        double a = v < 0.0 ? -v : v;
        i64 t = (i64)(a * 10000.0 + 0.5);
        u8* whole = UXStr.fromInt((i32)(t / (i64)10000));
        i32 f = (i32)(t % (i64)10000);
        u8 frac[6];
        frac[0] = (u8)'.';
        frac[1] = (u8)((i32)'0' + f / (i32)1000);
        frac[2] = (u8)((i32)'0' + (f / (i32)100) % (i32)10);
        frac[3] = (u8)((i32)'0' + (f / (i32)10) % (i32)10);
        frac[4] = (u8)((i32)'0' + f % (i32)10);
        frac[5] = (u8)0;
        u8* x = UXStr.append(whole, &frac[(i32)0]);
        u8* y = UXStr.append(x, (u8*)" ");
        u8* r = UXStr.append(y, v < 0.0 ? neg : pos);
        free((pointer)whole);
        free((pointer)x);
        free((pointer)y);
        return r;
        }
    }
