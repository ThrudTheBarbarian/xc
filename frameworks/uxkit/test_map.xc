// test_map.xc — UXMap headless (run_map.sh): the Web Mercator projection against known tiles, the
// camera (zoom about a point keeps it still, pan, limits, bounds), the tile cache (least recently
// drawn goes first), tiles supplied at once, as PNG bytes, later, or not at all (a parent tile stands
// in), hit testing of markers, lines and areas, the screen reader's words, and a drawing of a 2 x 2
// grid of tiles with a pin and a line into an image whose pixels hash the same on every target.
#import <Stdio.xc>
#import "UXMap.xc"
#import "UXPngEncode.xc"

i32 gFails;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + (i32)1;
        }
    }
bool near(double a, double b, double tol)
    {
    double d = a - b;
    return d <= tol && d >= -tol;
    }
bool same(u8* a, u8* b)
    {
    return UXMap.same(a, b);
    }
i64 micro(double v)
    {
    return (i64)(v * 1000000.0 + (v < 0.0 ? -0.5 : 0.5));
    }

// ---- a UXGraphics that draws into an image, with integer and exactly-rounded arithmetic only, so
// the same calls give the same pixels on every target.  Text is not drawn (no fonts here).
class ImgG : Object<UXGraphics>
    {
    UXImage* img;
    static ImgG* make(i32 w, i32 h)
        {
        ImgG* g = new ImgG();
        g.img = UXImage.make(w, h);
        return g;
        }
    void put(i32 x, i32 y, i32 r, i32 gr, i32 b, i32 a)
        {
        if (x < (i32)0 || y < (i32)0 || x >= img.w || y >= img.h || a <= (i32)0)
            {
            return;
            }
        if (a >= (i32)255)
            {
            img.px[y * img.w + x] = (u32)$FF000000 | ((u32)r << (u32)16) | ((u32)gr << (u32)8) | (u32)b;
            return;
            }
        u32 d = img.px[y * img.w + x];
        i32 dr = (i32)((d >> (u32)16) & (u32)255);
        i32 dg = (i32)((d >> (u32)8) & (u32)255);
        i32 db = (i32)(d & (u32)255);
        i32 orr = (r * a + dr * ((i32)255 - a) + (i32)127) / (i32)255;
        i32 og = (gr * a + dg * ((i32)255 - a) + (i32)127) / (i32)255;
        i32 ob = (b * a + db * ((i32)255 - a) + (i32)127) / (i32)255;
        img.px[y * img.w + x] = (u32)$FF000000 | ((u32)orr << (u32)16) | ((u32)og << (u32)8) | (u32)ob;
        }
    void fillRectRGBA(UXRect r, i32 red, i32 green, i32 blue, i32 alpha)
        {
        for (i32 y = (i32)r.y; y < (i32)r.y + (i32)r.h; y = y + (i32)1)
            {
            for (i32 x = (i32)r.x; x < (i32)r.x + (i32)r.w; x = x + (i32)1)
                {
                self.put(x, y, red, green, blue, alpha);
                }
            }
        }
    void fillRect(UXRect r, i32 pen)
        {
        self.fillRectRGBA(r, (i32)128, (i32)128, (i32)128, (i32)255);
        }
    void fillRectRGB(UXRect r, i32 red, i32 green, i32 blue)
        {
        self.fillRectRGBA(r, red, green, blue, (i32)255);
        }
    void drawRect(UXRect r, i32 lineWidth, i32 pen)
        {
        uxGfxDrawRect((UXGraphics*)self, r, lineWidth, false, pen, (i32)0, (i32)0, (i32)0);
        }
    void drawRectRGB(UXRect r, i32 lineWidth, i32 red, i32 green, i32 blue)
        {
        uxGfxDrawRect((UXGraphics*)self, r, lineWidth, true, (i32)0, red, green, blue);
        }
    void clearRect(UXRect r)
        {
        for (i32 y = (i32)r.y; y < (i32)r.y + (i32)r.h; y = y + (i32)1)
            {
            for (i32 x = (i32)r.x; x < (i32)r.x + (i32)r.w; x = x + (i32)1)
                {
                if (x >= (i32)0 && y >= (i32)0 && x < img.w && y < img.h)
                    {
                    img.px[y * img.w + x] = (u32)0;
                    }
                }
            }
        }
    // nearest neighbour, the source pixel under each destination pixel's centre
    void drawPixels(u8* data, i32 w, i32 h, i32 format, UXRect src, UXRect dst, i32 alpha)
        {
        u32* p = (u32*)data;
        for (i32 y = (i32)0; y < (i32)dst.h; y = y + (i32)1)
            {
            i32 sy = (i32)src.y + ((y * (i32)2 + (i32)1) * (i32)src.h) / ((i32)2 * (i32)dst.h);
            for (i32 x = (i32)0; x < (i32)dst.w; x = x + (i32)1)
                {
                i32 sx = (i32)src.x + ((x * (i32)2 + (i32)1) * (i32)src.w) / ((i32)2 * (i32)dst.w);
                if (sx < (i32)0 || sy < (i32)0 || sx >= w || sy >= h)
                    {
                    continue;
                    }
                u32 v = format == (i32)UXPIX_ARGB32 ? p[sy * w + sx]
                                                     : ((u32)data[(sy * w + sx) * (i32)4 + (i32)3] << (u32)24)
                                                           | ((u32)data[(sy * w + sx) * (i32)4] << (u32)16)
                                                           | ((u32)data[(sy * w + sx) * (i32)4 + (i32)1] << (u32)8)
                                                           | (u32)data[(sy * w + sx) * (i32)4 + (i32)2];
                i32 a = ((i32)(v >> (u32)24) * alpha + (i32)127) / (i32)255;
                self.put((i32)dst.x + x, (i32)dst.y + y, (i32)((v >> (u32)16) & (u32)255), (i32)((v >> (u32)8) & (u32)255),
                         (i32)(v & (u32)255), a);
                }
            }
        }
    void drawTheme(u8* slice, UXRect r)
        {
        }
    void drawText(u8* s, i16 x, i16 y, i32 pen, i32 size)
        {
        }
    void drawTextRGBA(u8* s, i16 x, i16 y, i32 red, i32 green, i32 blue, i32 alpha, i32 size)
        {
        }
    void drawTextFont(u8* s, i16 x, i16 y, i32 pen, u8* family, i32 size, bool bold, bool italic)
        {
        }
    void drawTextFontRGBA(u8* s, i16 x, i16 y, u8* family, i32 size, i32 weight, bool italic, i32 red, i32 green,
                          i32 blue, i32 alpha)
        {
        }
    void fillTriangle(i16 x0, i16 y0, i16 x1, i16 y1, i16 x2, i16 y2, i32 pen)
        {
        i16 xy[6];
        xy[0] = x0;
        xy[1] = y0;
        xy[2] = x1;
        xy[3] = y1;
        xy[4] = x2;
        xy[5] = y2;
        self.fillPolygonRGBA(&xy[(i32)0], (i32)3, (i32)128, (i32)128, (i32)128, (i32)255);
        }
    void fillCircle(i16 cx, i16 cy, i16 r, i32 pen)
        {
        }
    bool hasThemeArt(void)
        {
        return false;
        }
    void drawLine(i16 x0, i16 y0, i16 x1, i16 y1, i32 pen)
        {
        }
    void fillPolygon(i16* xy, i32 n, i32 pen)
        {
        self.fillPolygonRGBA(xy, n, (i32)128, (i32)128, (i32)128, (i32)255);
        }
    void fillPolygonRGB(i16* xy, i32 n, i32 red, i32 green, i32 blue)
        {
        self.fillPolygonRGBA(xy, n, red, green, blue, (i32)255);
        }
    // even-odd, sampled at pixel centres; the crossings are exact rationals, compared in doubles
    // (sums and products of small integers, so the same on every target)
    void fillPolygonRGBA(i16* xy, i32 n, i32 red, i32 green, i32 blue, i32 alpha)
        {
        if (n < (i32)3)
            {
            return;
            }
        i32 miny = (i32)xy[1];
        i32 maxy = miny;
        for (i32 k = (i32)1; k < n; k = k + (i32)1)
            {
            i32 yy = (i32)xy[k * (i32)2 + (i32)1];
            miny = yy < miny ? yy : miny;
            maxy = yy > maxy ? yy : maxy;
            }
        double xs[64];
        for (i32 y = miny; y < maxy; y = y + (i32)1)
            {
            double yc = (double)y + 0.5;
            i32 m = (i32)0;
            for (i32 k = (i32)0; k < n && m < (i32)64; k = k + (i32)1)
                {
                i32 k2 = (k + (i32)1) % n;
                double ax = (double)xy[k * (i32)2];
                double ay = (double)xy[k * (i32)2 + (i32)1];
                double bx = (double)xy[k2 * (i32)2];
                double by = (double)xy[k2 * (i32)2 + (i32)1];
                if ((ay <= yc) != (by <= yc))
                    {
                    xs[m] = ax + (yc - ay) * (bx - ax) / (by - ay);
                    m = m + (i32)1;
                    }
                }
            for (i32 a = (i32)1; a < m; a = a + (i32)1) // sort the crossings
                {
                double v = xs[a];
                i32 b = a - (i32)1;
                while (b >= (i32)0 && xs[b] > v)
                    {
                    xs[b + (i32)1] = xs[b];
                    b = b - (i32)1;
                    }
                xs[b + (i32)1] = v;
                }
            for (i32 p = (i32)0; p + (i32)1 < m; p = p + (i32)2)
                {
                for (i32 x = UXMap.ifloor(xs[p] + 0.5); (double)x + 0.5 < xs[p + (i32)1]; x = x + (i32)1)
                    {
                    if ((double)x + 0.5 >= xs[p])
                        {
                        self.put(x, y, red, green, blue, alpha);
                        }
                    }
                }
            }
        }
    bool blendsAlpha(void)
        {
        return true;
        }
    bool strokesNatively(void)
        {
        return false;
        }
    bool dashesNatively(void)
        {
        return false;
        }
    void strokeNative(i32* ops, i32 n, double width, i32 startCap, i32 endCap, i32 join, i32* dash, i32 ndash, i32 phase,
                      i32 pen)
        {
        }
    void strokeNativeRGB(i32* ops, i32 n, double width, i32 startCap, i32 endCap, i32 join, i32* dash, i32 ndash,
                         i32 phase, i32 red, i32 green, i32 blue)
        {
        }
    void strokeNativeRGBA(i32* ops, i32 n, double width, i32 startCap, i32 endCap, i32 join, i32* dash, i32 ndash,
                          i32 phase, i32 red, i32 green, i32 blue, i32 alpha)
        {
        }
    u32 hash(void)
        {
        u32 h = (u32)2166136261;
        for (i32 i = (i32)0; i < img.w * img.h; i = i + (i32)1)
            {
            u32 v = img.px[i];
            for (i32 b = (i32)0; b < (i32)4; b = b + (i32)1)
                {
                h = (h ^ ((v >> (u32)(b * (i32)8)) & (u32)255)) * (u32)16777619;
                }
            }
        return h;
        }
    u32 at(i32 x, i32 y)
        {
        return img.px[y * img.w + x] & (u32)$FFFFFF;
        }
    }

// ---- tile sources --------------------------------------------------------------------------------
// Solid tiles, a colour per z/x/y, with x + 2y + 1 blocks across the top as its digit; a tile at a
// level in `later` is not given at once.
class Solid : Object<UXMapTileSource>
    {
    i32 asked;
    i32 later; // -1: every level at once
    UXImage* mapTileImage(UXMap* m, i32 z, i32 x, i32 y)
        {
        asked = asked + (i32)1;
        if (z == later)
            {
            return (UXImage*)0;
            }
        return Solid.make(z, x, y);
        }
    static u32 colourOf(i32 z, i32 x, i32 y)
        {
        i32 r = ((x * (i32)97 + z * (i32)31) % (i32)200) + (i32)40;
        i32 g = ((y * (i32)61 + z * (i32)17) % (i32)200) + (i32)40;
        i32 b = (((x + y) * (i32)43 + z * (i32)7) % (i32)200) + (i32)40;
        return (u32)$FF000000 | ((u32)r << (u32)16) | ((u32)g << (u32)8) | (u32)b;
        }
    static UXImage* make(i32 z, i32 x, i32 y)
        {
        UXImage* im = UXImage.make((i32)256, (i32)256);
        u32 c = Solid.colourOf(z, x, y);
        for (i32 i = (i32)0; i < (i32)256 * (i32)256; i = i + (i32)1)
            {
            im.px[i] = c;
            }
        i32 digit = x + (i32)2 * y + (i32)1;
        for (i32 d = (i32)0; d < digit; d = d + (i32)1)
            {
            for (i32 yy = (i32)8; yy < (i32)24; yy = yy + (i32)1)
                {
                for (i32 xx = (i32)8 + d * (i32)12; xx < (i32)16 + d * (i32)12; xx = xx + (i32)1)
                    {
                    im.px[yy * (i32)256 + xx] = (u32)$FF101010;
                    }
                }
            }
        return im;
        }
    }
// Tiles as PNG bytes.
class Bytes : Object<UXMapTileSource>
    {
    Data* mapTileData(UXMap* m, i32 z, i32 x, i32 y)
        {
        return UXPngEncode.encode(Solid.make(z, x, y));
        }
    }

void testProjection(void)
    {
    Stdio.printf("-- the projection\n");
    ck(near(UXMap.worldX(0.0), 0.5, 1e-12) && near(UXMap.worldY(0.0), 0.5, 1e-12), "0, 0 is the middle of the world");
    ck(near(UXMap.worldX(-180.0), 0.0, 1e-12) && near(UXMap.worldX(180.0), 1.0, 1e-12), "the antimeridian is its edges");
    ck(near(UXMap.worldY(UXMap.maxLatitude()), 0.0, 1e-9) && near(UXMap.worldY(-UXMap.maxLatitude()), 1.0, 1e-9),
       "85.0511 N and S are its top and bottom");
    i32 x = (i32)0;
    i32 y = (i32)0;
    UXMap.tileAt(51.5074, -0.1278, (i32)10, &x, &y);
    Stdio.printf("DUMP tile z10 %d %d\n", x, y);
    ck(x == (i32)511 && y == (i32)340, "51.5074 N, 0.1278 W is tile 10/511/340");
    UXMap.tileAt(-33.8688, 151.2093, (i32)12, &x, &y);
    Stdio.printf("DUMP tile z12 %d %d\n", x, y);
    ck(x == (i32)3768 && y == (i32)2457, "33.8688 S, 151.2093 E is tile 12/3768/2457");
    ck(near(UXMap.latOf(UXMap.worldY(45.0)), 45.0, 1e-9) && near(UXMap.lonOf(UXMap.worldX(-73.25)), -73.25, 1e-9),
       "a coordinate goes to world units and back");
    Stdio.printf("DUMP world %lld %lld\n", micro(UXMap.worldY(45.0) * 1000.0), micro(UXMap.worldX(-73.25) * 1000.0));
    }

void testCamera(void)
    {
    Stdio.printf("-- the camera\n");
    UXMap* m = new UXMap();
    m.setSize((i32)400, (i32)300);
    m.setCenter(0.0, 0.0, 3.0);
    double lat = 0.0;
    double lon = 0.0;
    m.coordinateAt(100.0, 80.0, &lat, &lon);
    m.zoomBy(1.5, 100.0, 80.0);
    double px = 0.0;
    double py = 0.0;
    m.pointFor(lat, lon, &px, &py);
    ck(near(px, 100.0, 1e-6) && near(py, 80.0, 1e-6) && near(m.zoomLevel(), 4.5, 1e-12),
       "zooming about a point keeps that point where it was");
    m.setCenter(10.0, 20.0, 4.0);
    m.panBy(10.0, -6.0);
    m.pointFor(10.0, 20.0, &px, &py);
    ck(near(px, 210.0, 1e-6) && near(py, 144.0, 1e-6), "a pan moves the map by its points");
    m.setZoomLimits(2.0, 5.0);
    m.zoomBy(10.0, 200.0, 150.0);
    ck(near(m.zoomLevel(), 5.0, 1e-12), "the zoom stops at its upper limit");
    m.zoomBy(-10.0, 200.0, 150.0);
    ck(near(m.zoomLevel(), 2.0, 1e-12), "...and its lower one");
    m.setBounds(40.0, -10.0, 60.0, 30.0);
    m.setCenter(0.0, 100.0, 3.0);
    double south = 40.0; // through variables: a folded constant expression of literals loses precision
    double east = 30.0;
    ck(near(m.centerLatitude(), south, 1e-9) && near(m.centerLongitude(), east, 1e-9),
       "the centre stays inside the bounds (here, on their south-east corner)");
    m.clearBounds();
    m.setZoomLimits(0.0, 19.0);
    m.setCenter(51.5074, -0.1278, 10.0);
    u8* d = m.describe();
    Stdio.printf("  (%s)\n", d);
    ck(same(d, (u8*)"51.5074 N, 0.1278 W, zoom 10"), "a screen reader hears the centre and zoom");
    free((pointer)d);
    }

void testCache(void)
    {
    Stdio.printf("-- the tile cache\n");
    UXMap* m = new UXMap();
    Solid* src = new Solid();
    src.later = (i32)-1;
    m.source = (UXMapTileSource*)src;
    m.setCacheLimit((u32)4);
    m.tile((i32)3, (i32)0, (i32)0);
    m.tile((i32)3, (i32)1, (i32)0);
    m.tile((i32)3, (i32)2, (i32)0);
    m.tile((i32)3, (i32)3, (i32)0);
    m.tile((i32)3, (i32)0, (i32)0); // drawn again: now the most recent
    m.tile((i32)3, (i32)4, (i32)0); // one too many: 1/0 goes
    ck(m.cachedTileCount() == (u32)4 && m.findTile((i32)3, (i32)1, (i32)0) == (UXMapTile*)0
       && m.findTile((i32)3, (i32)0, (i32)0) != (UXMapTile*)0,
       "the cache keeps its limit, and the least recently drawn tile goes first");
    i32 asked = src.asked;
    m.tile((i32)3, (i32)0, (i32)0);
    ck(src.asked == asked, "a cached tile is not asked for again");
    }

void testPending(void)
    {
    Stdio.printf("-- tiles later, and a parent standing in\n");
    UXMap* m = new UXMap();
    Solid* src = new Solid();
    src.later = (i32)1; // level 1 comes later
    m.source = (UXMapTileSource*)src;
    m.setSize((i32)512, (i32)512);
    m.setCenter(0.0, 0.0, 0.0);
    ImgG* g0 = ImgG.make((i32)512, (i32)512);
    m.draw((UXGraphics*)g0, (i32)512, (i32)512); // level 0's one tile, now cached
    m.setCenter(0.0, 0.0, 1.0);
    ImgG* g = ImgG.make((i32)512, (i32)512);
    m.draw((UXGraphics*)g, (i32)512, (i32)512);
    UXMapTile* t = m.findTile((i32)1, (i32)1, (i32)1);
    ck(t != (UXMapTile*)0 && t.image == (UXImage*)0 && !t.missing, "a tile not given at once is pending");
    ck(g.at((i32)300, (i32)300) == (Solid.colourOf((i32)0, (i32)0, (i32)0) & (u32)$FFFFFF),
       "...and level 0's tile, its quarter scaled up, stands in for it");
    i32 changes = (i32)0;
    m.deliverTileImage((i32)1, (i32)1, (i32)1, Solid.make((i32)1, (i32)1, (i32)1));
    g = ImgG.make((i32)512, (i32)512);
    m.draw((UXGraphics*)g, (i32)512, (i32)512);
    ck(g.at((i32)300, (i32)300) == (Solid.colourOf((i32)1, (i32)1, (i32)1) & (u32)$FFFFFF), "a delivered tile is drawn");
    m.tileMissing((i32)1, (i32)0, (i32)1);
    t = m.findTile((i32)1, (i32)0, (i32)1);
    ck(t != (UXMapTile*)0 && t.missing, "a tile the app has not got is marked missing");
    UXMap* b = new UXMap();
    b.source = (UXMapTileSource*)new Bytes();
    UXMapTile* bt = b.tile((i32)2, (i32)1, (i32)3);
    ck(bt.image != (UXImage*)0 && (bt.image.px[(i32)200 * (i32)256 + (i32)200] & (u32)$FFFFFF)
                                      == (Solid.colourOf((i32)2, (i32)1, (i32)3) & (u32)$FFFFFF),
       "a tile given as PNG bytes is decoded");
    }

void testHits(void)
    {
    Stdio.printf("-- hit testing\n");
    UXMap* m = new UXMap();
    m.setSize((i32)512, (i32)512);
    m.setCenter(0.0, 0.0, 1.0);
    m.addMarker((u8*)"pin", 0.0, 0.0, (u8*)"Null Island");
    UXMapShape* line = m.addPolyline((u8*)"route");
    line.addPoint(0.0, -90.0);
    line.addPoint(0.0, -10.0);
    UXMapShape* area = m.addPolygon((u8*)"field");
    area.addPoint(40.0, 20.0);
    area.addPoint(40.0, 80.0);
    area.addPoint(10.0, 80.0);
    area.addPoint(10.0, 20.0);
    ck(same(m.idAt(256.0, 245.0), (u8*)"pin"), "the pin is hit on its head");
    double x = 0.0;
    double y = 0.0;
    m.pointFor(0.0, -50.0, &x, &y);
    ck(same(m.idAt(x, y + 3.0), (u8*)"route"), "a line is hit within a few points of its stroke");
    m.pointFor(25.0, 50.0, &x, &y);
    ck(same(m.idAt(x, y), (u8*)"field"), "an area is hit inside it");
    ck(m.idAt(20.0, 480.0) == (u8*)0, "nothing is hit where there is nothing");
    m.removeAnnotation((u8*)"pin");
    ck(!same(m.idAt(256.0, 245.0), (u8*)"pin") && m.markers.count() == (u32)0, "a removed marker is gone");
    }

void testRender(void)
    {
    Stdio.printf("-- drawing\n");
    UXMap* m = new UXMap();
    Solid* src = new Solid();
    src.later = (i32)-1;
    m.source = (UXMapTileSource*)src;
    m.setSize((i32)512, (i32)512);
    m.setCenter(0.0, 0.0, 1.0);
    m.addMarker((u8*)"pin", 0.0, 0.0, (u8*)"Null Island");
    UXMapShape* line = m.addPolyline((u8*)"route");
    line.addPoint(40.0, -90.0);
    line.addPoint(-40.0, 90.0);
    line.setStroke((i32)0, (i32)90, (i32)255, (i32)255, 4.0);
    ImgG* g = ImgG.make((i32)512, (i32)512);
    m.draw((UXGraphics*)g, (i32)512, (i32)512);
    ck(g.at((i32)100, (i32)200) == (Solid.colourOf((i32)1, (i32)0, (i32)0) & (u32)$FFFFFF)
       && g.at((i32)400, (i32)200) == (Solid.colourOf((i32)1, (i32)1, (i32)0) & (u32)$FFFFFF)
       && g.at((i32)100, (i32)400) == (Solid.colourOf((i32)1, (i32)0, (i32)1) & (u32)$FFFFFF)
       && g.at((i32)480, (i32)480) == (Solid.colourOf((i32)1, (i32)1, (i32)1) & (u32)$FFFFFF),
       "the four tiles of level 1 fill the view, each in its place");
    ck(g.at((i32)268, (i32)268) == (u32)$101010 && g.at((i32)268 + (i32)12 * (i32)3, (i32)268) == (u32)$101010,
       "tile 1/1/1 shows its digit (four blocks) in its own top left");
    ck(g.at((i32)256, (i32)233) == (u32)$D23228, "the pin's head is drawn above its point");
    double ax = 0.0;
    double ay = 0.0;
    double bx = 0.0;
    double by = 0.0;
    m.pointFor(40.0, -90.0, &ax, &ay);
    m.pointFor(-40.0, 90.0, &bx, &by);
    i32 qx = UXMap.iround((ax * 3.0 + bx) / 4.0);
    i32 qy = UXMap.iround((ay * 3.0 + by) / 4.0);
    ck(g.at(qx, qy) == (u32)$005AFF, "the line is stroked a quarter of the way along");
    Stdio.printf("DUMP render %u\n", g.hash());
    }

void main(void)
    {
    gFails = (i32)0;
    testProjection();
    testCamera();
    testCache();
    testPending();
    testHits();
    testRender();
    Stdio.printf(gFails == (i32)0 ? "PASS: map\n" : "FAIL: %d check(s)\n", gFails);
    }
