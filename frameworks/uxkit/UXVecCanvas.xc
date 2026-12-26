// UXVecCanvas.xc — a drawing kept as filled polygons and text, in fixed point (1/16 px), that draws the
// same on every backend: through UXGraphics on the screen, as an SVG, and into a UXImage by a small
// integer rasterizer of its own (4x4 samples a pixel), so an image of it is the same bytes on every
// target.  UXStaffView and UXChessBoardView build one and hand it on.
//
// Every polygon is one contour, filled in order (the painter's way): a hollow shape is a dark shape with
// a light one over it.  Text uses the backend's own font on the screen and in an SVG, and a built-in
// 5x7 face in an image, so an image's bytes do not depend on fonts.
#import "UXView.xc"
#import "UXImage.xc"
#import "UXString.xc"

#define UXV 16 // fixed-point units a pixel

u8 gUXVecFont[665] = {0, 0, 0, 0, 0, 0, 0, 4, 4, 4, 4, 4, 0, 4, 10, 10, 0, 0, 0, 0, 0, 10, 10, 31, 10, 31, 10, 10, 31, 17, 17, 17, 17, 17, 31, 31, 17, 17, 17, 17, 17, 31, 12, 18, 20, 8, 21, 18, 13, 4, 4, 8, 0, 0, 0, 0, 2, 4, 8, 8, 8, 4, 2, 8, 4, 2, 2, 2, 4, 8, 0, 4, 21, 14, 21, 4, 0, 0, 4, 4, 31, 4, 4, 0, 0, 0, 0, 0, 12, 4, 8, 0, 0, 0, 31, 0, 0, 0, 0, 0, 0, 0, 0, 12, 12, 1, 2, 2, 4, 8, 8, 16, 14, 17, 19, 21, 25, 17, 14, 4, 12, 4, 4, 4, 4, 14, 14, 17, 1, 2, 4, 8, 31, 30, 1, 1, 14, 1, 1, 30, 2, 6, 10, 18, 31, 2, 2, 31, 16, 30, 1, 1, 17, 14, 6, 8, 16, 30, 17, 17, 14, 31, 1, 2, 4, 8, 8, 8, 14, 17, 17, 14, 17, 17, 14, 14, 17, 17, 15, 1, 2, 12, 0, 12, 12, 0, 12, 12, 0, 0, 12, 12, 0, 12, 4, 8, 31, 17, 17, 17, 17, 17, 31, 0, 0, 31, 0, 31, 0, 0, 31, 17, 17, 17, 17, 17, 31, 14, 17, 1, 2, 4, 0, 4, 31, 17, 17, 17, 17, 17, 31, 14, 17, 17, 31, 17, 17, 17, 30, 17, 17, 30, 17, 17, 30, 14, 17, 16, 16, 16, 17, 14, 28, 18, 17, 17, 17, 18, 28, 31, 16, 16, 30, 16, 16, 31, 31, 16, 16, 30, 16, 16, 16, 14, 17, 16, 23, 17, 17, 15, 17, 17, 17, 31, 17, 17, 17, 14, 4, 4, 4, 4, 4, 14, 7, 2, 2, 2, 2, 18, 12, 17, 18, 20, 24, 20, 18, 17, 16, 16, 16, 16, 16, 16, 31, 17, 27, 21, 21, 17, 17, 17, 17, 17, 25, 21, 19, 17, 17, 14, 17, 17, 17, 17, 17, 14, 30, 17, 17, 30, 16, 16, 16, 14, 17, 17, 17, 21, 18, 13, 30, 17, 17, 30, 20, 18, 17, 15, 16, 16, 14, 1, 1, 30, 31, 4, 4, 4, 4, 4, 4, 17, 17, 17, 17, 17, 17, 14, 17, 17, 17, 17, 17, 10, 4, 17, 17, 17, 21, 21, 21, 10, 17, 17, 10, 4, 10, 17, 17, 17, 17, 17, 10, 4, 4, 4, 31, 1, 2, 4, 8, 16, 31, 31, 17, 17, 17, 17, 17, 31, 31, 17, 17, 17, 17, 17, 31, 31, 17, 17, 17, 17, 17, 31, 31, 17, 17, 17, 17, 17, 31, 0, 0, 0, 0, 0, 0, 31, 31, 17, 17, 17, 17, 17, 31, 0, 0, 14, 1, 15, 17, 15, 16, 16, 22, 25, 17, 17, 30, 0, 0, 14, 16, 16, 17, 14, 1, 1, 13, 19, 17, 17, 15, 0, 0, 14, 17, 31, 16, 14, 6, 9, 8, 28, 8, 8, 8, 0, 15, 17, 17, 15, 1, 14, 16, 16, 22, 25, 17, 17, 17, 4, 0, 12, 4, 4, 4, 14, 2, 0, 6, 2, 2, 18, 12, 16, 16, 18, 20, 24, 20, 18, 12, 4, 4, 4, 4, 4, 14, 0, 0, 26, 21, 21, 17, 17, 0, 0, 22, 25, 17, 17, 17, 0, 0, 14, 17, 17, 17, 14, 0, 0, 30, 17, 30, 16, 16, 0, 0, 13, 19, 15, 1, 1, 0, 0, 22, 25, 16, 16, 16, 0, 0, 14, 16, 14, 1, 30, 8, 8, 28, 8, 8, 9, 6, 0, 0, 17, 17, 17, 19, 13, 0, 0, 17, 17, 17, 10, 4, 0, 0, 17, 17, 21, 21, 10, 0, 0, 17, 10, 4, 10, 17, 0, 0, 17, 17, 15, 1, 14, 0, 0, 31, 2, 4, 8, 31, 31, 17, 17, 17, 17, 17, 31, 31, 17, 17, 17, 17, 17, 31, 31, 17, 17, 17, 17, 17, 31, 31, 17, 17, 17, 17, 17, 31};
i32 gUXVecSin[64] = {0, 6424, 12785, 19024, 25080, 30893, 36410, 41576, 46341, 50660, 54491, 57798, 60547, 62714, 64277, 65220, 65536, 65220, 64277, 62714, 60547, 57798, 54491, 50660, 46341, 41576, 36410, 30893, 25080, 19024, 12785, 6424, 0, -6424, -12785, -19024, -25080, -30893, -36410, -41576, -46341, -50660, -54491, -57798, -60547, -62714, -64277, -65220, -65536, -65220, -64277, -62714, -60547, -57798, -54491, -50660, -46341, -41576, -36410, -30893, -25080, -19024, -12785, -6424};

// A growable list of i32 (a polygon's x,y pairs).
class UXVecInts : Object
    {
    i32* v;
    i32 n;
    i32 cap;
    void add(i32 x)
        {
        if (n == cap)
            {
            cap = cap == 0 ? 32 : cap * 2;
            v = (i32*)realloc((pointer)v, (u32)cap * (u32)4);
            }
        v[n] = x;
        n = n + 1;
        }
    void addPoint(i32 x, i32 y)
        {
        self.add(x);
        self.add(y);
        }
    i32 at(i32 i)
        {
        return v[i];
        }
    i32 points(void)
        {
        return n / 2;
        }
    void dealloc(void)
        {
        if (v != (i32*)0)
            {
            free((pointer)v);
            }
        }
    }

// One thing drawn: a polygon (kind 0) or a line of text (kind 1).
class UXVecShape : Object
    {
    i32 kind;
    UXVecInts* pts;
    u32 colour; // 0xAARRGGBB
    u8* text;   // kind 1: its own copy
    i32 x;      // kind 1: fixed point; the text's top, and its left, centre or right by anchor
    i32 y;
    i32 size;   // kind 1: pixels
    i32 anchor; // 0 left, 1 centre, 2 right
    bool bold;
    void dealloc(void)
        {
        if (text != (u8*)0)
            {
            free((pointer)text);
            }
        }
    }

class UXVecCanvas : Object
    {
    Array* shapes;
    i32 width;  // pixels
    i32 height;
    u32 background;
    void init(void)
        {
        shapes = new Array();
        background = 0xFFFFFFFF;
        }
    static UXVecCanvas* make(i32 w, i32 h)
        {
        UXVecCanvas* c = new UXVecCanvas();
        c.width = w;
        c.height = h;
        return c;
        }
    i32 count(void)
        {
        return (i32)shapes.count();
        }
    UXVecShape* shapeAt(i32 i)
        {
        return (UXVecShape*)shapes.get((u32)i);
        }

    // ---- building (all coordinates fixed point) ----
    void fillPolygon(UXVecInts* p, u32 c)
        {
        if (p == (UXVecInts*)0 || p.points() < 3)
            {
            return;
            }
        UXVecShape* s = new UXVecShape();
        s.pts = p;
        s.colour = c;
        shapes.add(s);
        }
    void rect(i32 x, i32 y, i32 w, i32 h, u32 c)
        {
        if (w <= 0 || h <= 0)
            {
            return;
            }
        UXVecInts* p = new UXVecInts();
        p.addPoint(x, y);
        p.addPoint(x + w, y);
        p.addPoint(x + w, y + h);
        p.addPoint(x, y + h);
        self.fillPolygon(p, c);
        }
    static i32 sinAt(i32 k)
        {
        return gUXVecSin[k & 63];
        }
    static i32 cosAt(i32 k)
        {
        return gUXVecSin[(k + 16) & 63];
        }
    // An ellipse of radii rx, ry about (cx, cy), turned by rot 64ths of a turn (clockwise on screen).
    void ellipse(i32 cx, i32 cy, i32 rx, i32 ry, i32 rot, u32 c)
        {
        UXVecInts* p = new UXVecInts();
        i32 cr = UXVecCanvas.cosAt(rot);
        i32 sr = UXVecCanvas.sinAt(rot);
        for (i32 k = 0; k < 64; k = k + 2)
            {
            i64 ex = (i64)rx * (i64)UXVecCanvas.cosAt(k) / (i64)65536;
            i64 ey = (i64)ry * (i64)UXVecCanvas.sinAt(k) / (i64)65536;
            i32 px = cx + (i32)((ex * (i64)cr - ey * (i64)sr) / (i64)65536);
            i32 py = cy + (i32)((ex * (i64)sr + ey * (i64)cr) / (i64)65536);
            p.addPoint(px, py);
            }
        self.fillPolygon(p, c);
        }
    void disc(i32 cx, i32 cy, i32 r, u32 c)
        {
        self.ellipse(cx, cy, r, r, 0, c);
        }
    // A straight stroke w wide, square-ended.
    void line(i32 x0, i32 y0, i32 x1, i32 y1, i32 w, u32 c)
        {
        i64 dx = (i64)(x1 - x0);
        i64 dy = (i64)(y1 - y0);
        i64 len = UXVecCanvas.isqrt(dx * dx + dy * dy);
        if (len == (i64)0)
            {
            return;
            }
        i32 nx = (i32)(-dy * (i64)w / ((i64)2 * len));
        i32 ny = (i32)(dx * (i64)w / ((i64)2 * len));
        UXVecInts* p = new UXVecInts();
        p.addPoint(x0 + nx, y0 + ny);
        p.addPoint(x1 + nx, y1 + ny);
        p.addPoint(x1 - nx, y1 - ny);
        p.addPoint(x0 - nx, y0 - ny);
        self.fillPolygon(p, c);
        }
    // A polyline (or closed polygon) stroked w wide, its joins rounded.
    void stroke(UXVecInts* pts, i32 w, bool closed, u32 c)
        {
        i32 n = pts.points();
        for (i32 i = 0; i + 1 < n; i = i + 1)
            {
            self.line(pts.at(i * 2), pts.at(i * 2 + 1), pts.at(i * 2 + 2), pts.at(i * 2 + 3), w, c);
            }
        if (closed && n > 2)
            {
            self.line(pts.at(n * 2 - 2), pts.at(n * 2 - 1), pts.at(0), pts.at(1), w, c);
            }
        i32 from = closed ? 0 : 1;
        i32 to = closed ? n : n - 1;
        for (i32 j = from; j < to; j = j + 1)
            {
            self.disc(pts.at(j * 2), pts.at(j * 2 + 1), w / 2, c);
            }
        }
    // A cubic from (x0,y0) to (x3,y3), appended to out as 12 points (its start is not repeated).
    static void cubic(UXVecInts* out, i32 x0, i32 y0, i32 x1, i32 y1, i32 x2, i32 y2, i32 x3, i32 y3)
        {
        for (i32 i = 1; i <= 12; i = i + 1)
            {
            i64 t = (i64)i;
            i64 u = (i64)(12 - i);
            i64 a = u * u * u;
            i64 b = (i64)3 * u * u * t;
            i64 cc = (i64)3 * u * t * t;
            i64 d = t * t * t;
            out.addPoint((i32)(((i64)x0 * a + (i64)x1 * b + (i64)x2 * cc + (i64)x3 * d) / (i64)1728),
                         (i32)(((i64)y0 * a + (i64)y1 * b + (i64)y2 * cc + (i64)y3 * d) / (i64)1728));
            }
        }
    static i64 isqrt(i64 v)
        {
        if (v <= (i64)0)
            {
            return (i64)0;
            }
        i64 r = v;
        i64 y = (r + (i64)1) / (i64)2;
        while (y < r)
            {
            r = y;
            y = (r + v / r) / (i64)2;
            }
        return r;
        }
    // Text: its top at y; x is its left, centre or right by anchor (0, 1, 2).  size in pixels.
    void text(u8* s, i32 x, i32 y, i32 size, i32 anchor, bool bold, u32 c)
        {
        if (s == (u8*)0 || s[0] == (u8)0)
            {
            return;
            }
        UXVecShape* t = new UXVecShape();
        t.kind = 1;
        t.text = UXStr.dup(s);
        t.x = x;
        t.y = y;
        t.size = size;
        t.anchor = anchor;
        t.bold = bold;
        t.colour = c;
        shapes.add(t);
        }
    // The built-in face's width for s at size, in fixed point (6 columns a letter, 8 rows to the size).
    static i32 textWidth(u8* s, i32 size)
        {
        i32 n = 0;
        while (s[n] != (u8)0)
            {
            n = n + 1;
            }
        return n * 6 * size * UXV / 8 - size * UXV / 8;
        }

    // ---- the screen ----
    static i16 px(i32 v)
        {
        return (i16)((v + 8) >> 4);
        }
    void draw(UXGraphics* g, i32 ox, i32 oy)
        {
        g.fillRectRGB(UXGeom.make((i16)ox, (i16)oy, (i16)width, (i16)height), (i32)((background >> 16) & 255),
                      (i32)((background >> 8) & 255), (i32)(background & 255));
        for (i32 i = 0; i < self.count(); i = i + 1)
            {
            UXVecShape* s = self.shapeAt(i);
            i32 r = (i32)((s.colour >> 16) & 255);
            i32 gg = (i32)((s.colour >> 8) & 255);
            i32 b = (i32)(s.colour & 255);
            i32 a = (i32)((s.colour >> 24) & 255);
            if (s.kind == 0)
                {
                i32 n = s.pts.points();
                i16* xy = (i16*)malloc((u32)n * (u32)4);
                for (i32 k = 0; k < n; k = k + 1)
                    {
                    xy[k * 2] = (i16)(ox + (i32)UXVecCanvas.px(s.pts.at(k * 2)));
                    xy[k * 2 + 1] = (i16)(oy + (i32)UXVecCanvas.px(s.pts.at(k * 2 + 1)));
                    }
                if (a >= 255)
                    {
                    g.fillPolygonRGB(xy, n, r, gg, b);
                    }
                else
                    {
                    g.fillPolygonRGBA(xy, n, r, gg, b, a);
                    }
                free((pointer)xy);
                }
            else
                {
                i32 w = gDriver != (UXViewDriver*)0 ? gDriver.textWidthStyled(s.text, (u8*)0, s.size, s.bold, false) * UXV
                                                     : UXVecCanvas.textWidth(s.text, s.size);
                i32 left = s.anchor == 1 ? s.x - w / 2 : s.anchor == 2 ? s.x - w : s.x;
                g.drawTextFontRGBA(s.text, (i16)(ox + (i32)UXVecCanvas.px(left)), (i16)(oy + (i32)UXVecCanvas.px(s.y)), (u8*)0, s.size,
                                   s.bold ? 700 : 400, false, r, gg, b, a);
                }
            }
        }

    // ---- SVG ----
    static void fx(String* out, i32 v)
        {
        if (v < 0)
            {
            out.appendCString((u8*)"-");
            v = -v;
            }
        out.appendFormat("%d", v / UXV);
        i32 f = v % UXV;
        if (f != 0)
            {
            out.appendFormat(".%04d", f * 625);
            }
        }
    static void hex(String* out, u32 c)
        {
        out.appendFormat("#%02x%02x%02x", (i32)((c >> 16) & 255), (i32)((c >> 8) & 255), (i32)(c & 255));
        }
    static void escaped(String* out, u8* s)
        {
        for (i32 i = 0; s[i] != (u8)0; i = i + 1)
            {
            u8 ch = s[i];
            if (ch == (u8)60)
                {
                out.appendCString((u8*)"&lt;");
                }
            else if (ch == (u8)62)
                {
                out.appendCString((u8*)"&gt;");
                }
            else if (ch == (u8)38)
                {
                out.appendCString((u8*)"&amp;");
                }
            else if (ch == (u8)34)
                {
                out.appendCString((u8*)"&quot;");
                }
            else
                {
                out.appendBytes(&s[i], (u32)1);
                }
            }
        }
    String* toSVG(void)
        {
        String* out = String.withCString((u8*)"");
        out.appendFormat("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"%d\" height=\"%d\" viewBox=\"0 0 %d %d\">\n", width, height, width,
                         height);
        out.appendFormat("<rect width=\"%d\" height=\"%d\" fill=\"", width, height);
        UXVecCanvas.hex(out, background);
        out.appendCString((u8*)"\"/>\n");
        for (i32 i = 0; i < self.count(); i = i + 1)
            {
            UXVecShape* s = self.shapeAt(i);
            i32 a = (i32)((s.colour >> 24) & 255);
            if (s.kind == 0)
                {
                out.appendCString((u8*)"<path d=\"M");
                for (i32 k = 0; k < s.pts.points(); k = k + 1)
                    {
                    out.appendCString(k == 0 ? (u8*)"" : (u8*)" L");
                    UXVecCanvas.fx(out, s.pts.at(k * 2));
                    out.appendCString((u8*)" ");
                    UXVecCanvas.fx(out, s.pts.at(k * 2 + 1));
                    }
                out.appendCString((u8*)"Z\" fill=\"");
                }
            else
                {
                out.appendCString((u8*)"<text x=\"");
                UXVecCanvas.fx(out, s.x);
                out.appendCString((u8*)"\" y=\"");
                UXVecCanvas.fx(out, s.y + s.size * UXV * 7 / 8);
                out.appendFormat("\" font-family=\"sans-serif\" font-size=\"%d\"", s.size);
                out.appendCString(s.anchor == 1 ? (u8*)" text-anchor=\"middle\"" : s.anchor == 2 ? (u8*)" text-anchor=\"end\"" : (u8*)"");
                out.appendCString(s.bold ? (u8*)" font-weight=\"bold\"" : (u8*)"");
                out.appendCString((u8*)" fill=\"");
                }
            UXVecCanvas.hex(out, s.colour);
            if (a < 255)
                {
                out.appendFormat("\" fill-opacity=\"%d.%03d", a / 255, (a % 255) * 1000 / 255);
                }
            if (s.kind == 0)
                {
                out.appendCString((u8*)"\"/>\n");
                }
            else
                {
                out.appendCString((u8*)"\">");
                UXVecCanvas.escaped(out, s.text);
                out.appendCString((u8*)"</text>\n");
                }
            }
        out.appendCString((u8*)"</svg>\n");
        return out;
        }

    // ---- an image: the canvas rasterized, 4x4 samples a pixel, integers only ----
    UXImage* toImage(void)
        {
        UXImage* im = UXImage.make(width, height);
        if (im == (UXImage*)0)
            {
            return (UXImage*)0;
            }
        u32 bg = background | 0xFF000000;
        for (i32 i = 0; i < width * height; i = i + 1)
            {
            im.px[i] = bg;
            }
        for (i32 j = 0; j < self.count(); j = j + 1)
            {
            UXVecShape* s = self.shapeAt(j);
            if (s.kind == 0)
                {
                UXVecCanvas.fill(im, s.pts, s.colour);
                }
            else
                {
                UXVecCanvas.bitmapText(im, s);
                }
            }
        return im;
        }
    static void bitmapText(UXImage* im, UXVecShape* s)
        {
        i32 cell = s.size * UXV / 8; // one font pixel
        i32 w = UXVecCanvas.textWidth(s.text, s.size);
        i32 left = s.anchor == 1 ? s.x - w / 2 : s.anchor == 2 ? s.x - w : s.x;
        for (i32 i = 0; s.text[i] != (u8)0; i = i + 1)
            {
            i32 ch = (i32)s.text[i];
            if (ch < 32 || ch > 126)
                {
                ch = 63;
                }
            for (i32 row = 0; row < 7; row = row + 1)
                {
                i32 bits = (i32)gUXVecFont[(ch - 32) * 7 + row];
                for (i32 col = 0; col < 5; col = col + 1)
                    {
                    if ((bits & (16 >> col)) != 0)
                        {
                        i32 x0 = left + (i * 6 + col) * cell;
                        i32 y0 = s.y + row * cell;
                        UXVecInts* p = new UXVecInts();
                        i32 wd = s.bold ? cell + cell / 2 : cell;
                        p.addPoint(x0, y0);
                        p.addPoint(x0 + wd, y0);
                        p.addPoint(x0 + wd, y0 + cell);
                        p.addPoint(x0, y0 + cell);
                        UXVecCanvas.fill(im, p, s.colour);
                        }
                    }
                }
            }
        }
    // One polygon, even-odd, its coverage counted at 16 sample points a pixel and blended over.
    static void fill(UXImage* im, UXVecInts* p, u32 colour)
        {
        i32 n = p.points();
        i32 minx = p.at(0);
        i32 maxx = minx;
        i32 miny = p.at(1);
        i32 maxy = miny;
        for (i32 k = 1; k < n; k = k + 1)
            {
            i32 x = p.at(k * 2);
            i32 y = p.at(k * 2 + 1);
            minx = x < minx ? x : minx;
            maxx = x > maxx ? x : maxx;
            miny = y < miny ? y : miny;
            maxy = y > maxy ? y : maxy;
            }
        i32 px0 = minx >> 4;
        i32 px1 = (maxx >> 4) + 1;
        i32 py0 = miny >> 4;
        i32 py1 = (maxy >> 4) + 1;
        px0 = px0 < 0 ? 0 : px0;
        py0 = py0 < 0 ? 0 : py0;
        px1 = px1 > im.w ? im.w : px1;
        py1 = py1 > im.h ? im.h : py1;
        if (px0 >= px1 || py0 >= py1)
            {
            return;
            }
        i32 bw = px1 - px0;
        i32* cov = (i32*)malloc((u32)bw * (u32)4);
        i32* xs = (i32*)malloc((u32)n * (u32)4);
        u32 ca = (colour >> 24) & 255;
        for (i32 py = py0; py < py1; py = py + 1)
            {
            for (i32 c = 0; c < bw; c = c + 1)
                {
                cov[c] = 0;
                }
            bool any = false;
            for (i32 sub = 0; sub < 4; sub = sub + 1)
                {
                i32 ys = py * UXV + sub * 4 + 2;
                i32 m = 0;
                for (i32 e = 0; e < n; e = e + 1)
                    {
                    i32 xa = p.at(e * 2);
                    i32 ya = p.at(e * 2 + 1);
                    i32 eb = e + 1 == n ? 0 : e + 1;
                    i32 xb = p.at(eb * 2);
                    i32 yb = p.at(eb * 2 + 1);
                    if (ya == yb)
                        {
                        continue;
                        }
                    i32 lo = ya < yb ? ya : yb;
                    i32 hi = ya < yb ? yb : ya;
                    if (ys < lo || ys >= hi)
                        {
                        continue;
                        }
                    xs[m] = xa + (i32)((i64)(ys - ya) * (i64)(xb - xa) / (i64)(yb - ya));
                    m = m + 1;
                    }
                for (i32 a = 1; a < m; a = a + 1)
                    {
                    i32 v = xs[a];
                    i32 b = a - 1;
                    while (b >= 0 && xs[b] > v)
                        {
                        xs[b + 1] = xs[b];
                        b = b - 1;
                        }
                    xs[b + 1] = v;
                    }
                for (i32 q = 0; q + 1 < m; q = q + 2)
                    {
                    // samples at x*4+2 (fixed) inside [xs[q], xs[q+1])
                    i32 s0 = (xs[q] - 2 + 3) >> 2;
                    i32 s1 = (xs[q + 1] - 2 + 3) >> 2;
                    for (i32 sx = s0; sx < s1; sx = sx + 1)
                        {
                        i32 col = (sx >> 2) - px0;
                        if (col >= 0 && col < bw)
                            {
                            cov[col] = cov[col] + 1;
                            any = true;
                            }
                        }
                    }
                }
            if (!any)
                {
                continue;
                }
            for (i32 c2 = 0; c2 < bw; c2 = c2 + 1)
                {
                if (cov[c2] == 0)
                    {
                    continue;
                    }
                u32 a8 = ca * (u32)cov[c2] / (u32)16;
                i32 at = py * im.w + px0 + c2;
                u32 d = im.px[at];
                u32 r = (((colour >> 16) & 255) * a8 + ((d >> 16) & 255) * ((u32)255 - a8) + (u32)127) / (u32)255;
                u32 g = (((colour >> 8) & 255) * a8 + ((d >> 8) & 255) * ((u32)255 - a8) + (u32)127) / (u32)255;
                u32 b2 = ((colour & 255) * a8 + (d & 255) * ((u32)255 - a8) + (u32)127) / (u32)255;
                im.px[at] = 0xFF000000 | (r << 16) | (g << 8) | b2;
                }
            }
        free((pointer)cov);
        free((pointer)xs);
        }
    // FNV-1a over an image's pixels: one number that changes when any pixel does.
    static u32 hashImage(UXImage* im)
        {
        u32 h = 2166136261;
        for (i32 i = 0; i < im.w * im.h; i = i + 1)
            {
            u32 v = im.px[i];
            for (i32 k = 0; k < 4; k = k + 1)
                {
                h = (h ^ ((v >> (u32)(k * 8)) & 255)) * 16777619;
                }
            }
        return h;
        }
    static u32 hashString(String* s)
        {
        u32 h = 2166136261;
        u8* b = s.cString();
        for (u32 i = 0; i < s.byteLength(); i = i + 1)
            {
            h = (h ^ (u32)b[i]) * 16777619;
            }
        return h;
        }
    }
