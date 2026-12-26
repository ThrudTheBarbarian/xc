// UXCocoaGraphics.xc — the AppKit/Cocoa realization of UXGraphics (sibling of UXGdiGraphics).
//
// The same four primitives every drawRect calls, over the current NSGraphicsContext instead of a
// GDI DC.  Bounds-relative coordinates in; the bound origin makes them absolute.  The view is
// FLIPPED (see libUXAppKit.m), so y grows down exactly as on GEM/Win32.
#import "UXGeometry.xc"
#import "UXGraphics.xc"
#import "UXViewDriver.xc" // uxIsDarkAppearance: the pens in the dark appearance

// The shim's drawing ops (act on the NSGraphicsContext set by the draw in flight).  The colour is
// RGBA; alpha is the usual 0..255 straight value.
void ux_ak_fill(i32 x, i32 y, i32 w, i32 h, i32 r, i32 g, i32 b, i32 a);
void ux_ak_clear(i32 x, i32 y, i32 w, i32 h);
void ux_ak_pixels_gone(u8* data); // forget what was made of a buffer about to be freed
void ux_ak_draw_pixels(u8* data, i32 w, i32 h, i32 format, i32 sx, i32 sy, i32 sw, i32 sh,
                       i32 dx, i32 dy, i32 dw, i32 dh, i32 alpha); // a bitmap region, scaled // erase the rect to transparent (compositing Clear)
void ux_ak_text(u8* s, i32 x, i32 y, i32 r, i32 g, i32 b, i32 a, i32 size);
void ux_ak_text_font(u8* s, i32 x, i32 y, i32 r, i32 g, i32 b, u8* family, i32 size, i32 bold, i32 italic);
void ux_ak_text_weight(u8* s, i32 x, i32 y, u8* family, i32 size, i32 weight, i32 italic,
                       i32 r, i32 g, i32 b, i32 a);
i32 ux_ak_now_ms(void);
i32 ux_ak_now_us(void);
void ux_ak_now_utc(i32* out7);
i32 ux_ak_local_offset_minutes(void); // the host's current UTC offset (DST applied)               // wall clock, UTC civil components, for UXDate                     // the toolkit's clock (event recorder, animation)
// Persistent settings, in NSUserDefaults — a named suite per domain, the standard suite for the
// shared one.  1 = found/done, 0 = no value.
i32 ux_ak_setting_get(u8* domain, u8* key, u8* out, i32 cap);
i32 ux_ak_setting_set(u8* domain, u8* key, u8* value);
i32 ux_ak_setting_remove(u8* domain, u8* key);
i32 ux_ak_text_width(u8* s, i32 size);                                        // measurement for line breaking (UXTextLayout)
i32 ux_ak_text_width_font(u8* s, u8* family, i32 size, i32 bold, i32 italic); // ...styled
i32 ux_ak_text_width_weight(u8* s, u8* family, i32 size, i32 weight, i32 italic); // ...at a numeric weight
i32 ux_ak_text_ascent(u8* family, i32 size, i32 weight, i32 italic); // top of the line -> baseline
void ux_ak_tri(i32 x0, i32 y0, i32 x1, i32 y1, i32 x2, i32 y2, i32 r, i32 g, i32 b);
void ux_ak_poly(i16* xy, i32 n, i32 r, i32 g, i32 b, i32 a); // the general filled polygon
void ux_ak_poly_fx(i32* xy, i32 n, i32 r, i32 g, i32 b, i32 a); // the same, vertices in 1/16 px
// Native stroking: Cocoa draws the curve itself, sub-pixel, with its own joins and caps, and dashes
// it too — `dash`/`ndash`/`phase` is the run in device points (ndash 0 = solid).
void ux_ak_stroke_path(i32* ops, i32 n, double width, i32 startCap, i32 endCap, i32 join,
                       i32* dash, i32 ndash, i32 phase, i32 r, i32 g, i32 b, i32 a);

class UXCocoaGraphics : Object<UXGraphics>
    {
    UXRect origin;

    void init(void)
        {
        origin = UXGeom.zero();
        }
    // per-paint, from the driver
    void bind(UXRect abs)
        {
        origin = abs;
        }
    bool hasThemeArt(void)
        {
        return false;
        }
    // CoreGraphics and NSColor blend: a fill or stroke at alpha 200 blends with what is under it.
    bool blendsAlpha(void)
        {
        return true;
        }

    // A VDI pen index -> RGB (mirror of UXGdiGraphics.penColor).  Enough for the toolkit's palette.
    // The pens are the system's colours to the views that draw themselves (a field's white, ink's black,
    // the face's grey, the selection), so in the dark appearance they are the dark ones; a colour given
    // as RGB stays as given.
    void penRGB(i32 pen, i32* r, i32* g, i32* b)
        {
        if (uxIsDarkAppearance() && (pen == (i32)0 || pen == (i32)1 || pen == (i32)8 || pen == (i32)9 || pen == (i32)250))
            {
            i32 v = pen == (i32)0 ? (i32)30 : pen == (i32)1 ? (i32)229 : pen == (i32)8 ? (i32)58 : (i32)142; // field, ink, face, grey
            r[0] = pen == (i32)250 ? (i32)0 : v;
            g[0] = pen == (i32)250 ? (i32)88 : v;
            b[0] = pen == (i32)250 ? (i32)208 : (pen == (i32)8 ? (i32)60 : v); // selection #0058D0
            return;
            }
        // white (VDI pen 0)
        if (pen == (i32)0)
            {
            r[0] = (i32)255;
            g[0] = (i32)255;
            b[0] = (i32)255;
            return;
            }
        // red
        if (pen == (i32)2)
            {
            r[0] = (i32)255;
            g[0] = (i32)0;
            b[0] = (i32)0;
            return;
            }
        // light grey
        if (pen == (i32)8)
            {
            r[0] = (i32)192;
            g[0] = (i32)192;
            b[0] = (i32)192;
            return;
            }
        // grey
        if (pen == (i32)9)
            {
            r[0] = (i32)128;
            g[0] = (i32)128;
            b[0] = (i32)128;
            return;
            }
        // selection blue (was black!)
        if (pen == (i32)250)
            {
            r[0] = (i32)179;
            g[0] = (i32)215;
            b[0] = (i32)255;
            return;
            }
        r[0] = (i32)0;
        g[0] = (i32)0;
        b[0] = (i32)0; // black (pen 1, …)
        }

    void fillRect(UXRect r, i32 pen)
        {
        i32 cr = (i32)0;
        i32 cg = (i32)0;
        i32 cb = (i32)0;
        self.penRGB(pen, &cr, &cg, &cb);
        ux_ak_fill((i32)(origin.x + r.x), (i32)(origin.y + r.y), (i32)r.w, (i32)r.h, cr, cg, cb, (i32)255);
        }

    void drawRect(UXRect r, i32 lineWidth, i32 pen)
        {
        uxGfxDrawRect(self, r, lineWidth, false, pen, 0, 0, 0);
        }
    void drawRectRGB(UXRect r, i32 lineWidth, i32 red, i32 green, i32 blue)
        {
        uxGfxDrawRect(self, r, lineWidth, true, 0, red, green, blue);
        }
    void fillRectRGB(UXRect r, i32 red, i32 green, i32 blue)
        {
        self.fillRectRGBA(r, red, green, blue, (i32)255);
        }
    void fillRectRGBA(UXRect r, i32 red, i32 green, i32 blue, i32 alpha)
        {
        ux_ak_fill((i32)(origin.x + r.x), (i32)(origin.y + r.y), (i32)r.w, (i32)r.h,
                   red, green, blue, alpha);
        }
    void drawPixels(u8* data, i32 w, i32 h, i32 format, UXRect src, UXRect dst, i32 alpha)
        {
        ux_ak_draw_pixels(data, w, h, format, (i32)src.x, (i32)src.y, (i32)src.w, (i32)src.h,
                          (i32)(origin.x + dst.x), (i32)(origin.y + dst.y), (i32)dst.w, (i32)dst.h, alpha);
        }
    // A real erase: NSCompositingOperationClear takes the rect back to transparent regardless of what
    // is under it, which is what a layer over a map needs at the top of every frame.
    void clearRect(UXRect r)
        {
        ux_ak_clear((i32)(origin.x + r.x), (i32)(origin.y + r.y), (i32)r.w, (i32)r.h);
        }

    // No native 9-slice in the minimal driver — a filled grey box stands in for themed widget art.
    void drawTheme(u8* slice, UXRect r)
        {
        self.fillRect(r, (i32)8);
        }

    void drawText(u8* s, i16 x, i16 y, i32 pen, i32 size)
        {
        i32 cr = (i32)0;
        i32 cg = (i32)0;
        i32 cb = (i32)0;
        self.penRGB(pen, &cr, &cg, &cb);
        ux_ak_text(s, (i32)(origin.x + x), (i32)(origin.y + y), cr, cg, cb, (i32)255, size);
        }
    void drawTextRGBA(u8* s, i16 x, i16 y, i32 red, i32 green, i32 blue, i32 alpha, i32 size)
        {
        ux_ak_text(s, (i32)(origin.x + x), (i32)(origin.y + y), red, green, blue, alpha, size);
        }
    void drawTextFont(u8* s, i16 x, i16 y, i32 pen, u8* family, i32 size, bool bold, bool italic)
        {
        i32 cr = (i32)0;
        i32 cg = (i32)0;
        i32 cb = (i32)0;
        self.penRGB(pen, &cr, &cg, &cb);
        ux_ak_text_font(s, (i32)(origin.x + x), (i32)(origin.y + y), cr, cg, cb,
                        family, size, bold ? (i32)1 : (i32)0, italic ? (i32)1 : (i32)0);
        }
    void drawTextFontRGBA(u8* s, i16 x, i16 y, u8* family, i32 size, i32 weight, bool italic,
                          i32 red, i32 green, i32 blue, i32 alpha)
        {
        ux_ak_text_weight(s, (i32)(origin.x + x), (i32)(origin.y + y), family, size, weight,
                          italic ? (i32)1 : (i32)0, red, green, blue, alpha);
        }

    void fillTriangle(i16 x0, i16 y0, i16 x1, i16 y1, i16 x2, i16 y2, i32 pen)
        {
        i32 cr = (i32)0;
        i32 cg = (i32)0;
        i32 cb = (i32)0;
        self.penRGB(pen, &cr, &cg, &cb);
        ux_ak_tri((i32)(origin.x + x0), (i32)(origin.y + y0),
                  (i32)(origin.x + x1), (i32)(origin.y + y1),
                  (i32)(origin.x + x2), (i32)(origin.y + y2), cr, cg, cb);
        }
    // The general filled polygon.  The bound origin makes the points absolute on the way through,
    // exactly as fillTriangle does; 128 matches libGEM's v_fillarea ceiling so a shape that draws on
    // one backend draws on all three.
    void fillPolygon(i16* xy, i32 n, i32 pen)
        {
        i32 cr = (i32)0;
        i32 cg = (i32)0;
        i32 cb = (i32)0;
        self.penRGB(pen, &cr, &cg, &cb);
        self.polyRGBA(xy, n, cr, cg, cb, (i32)255);
        }
    void fillPolygonRGB(i16* xy, i32 n, i32 red, i32 green, i32 blue)
        {
        self.polyRGBA(xy, n, red, green, blue, (i32)255);
        }
    void fillPolygonRGBA(i16* xy, i32 n, i32 red, i32 green, i32 blue, i32 alpha)
        {
        self.polyRGBA(xy, n, red, green, blue, alpha);
        }
    // Sub-pixel vertices (1/16 px): NSBezierPath takes CGFloat points, so they reach CoreGraphics as
    // they are and its antialiasing does the rest.  The origin shift is applied in the same units.
    void fillPolygonFxRGBA(i32* xy, i32 n, i32 red, i32 green, i32 blue, i32 alpha)
        {
        if (n < (i32)3)
            {
            return;
            }
        i32 ox = (i32)origin.x * (i32)16;
        i32 oy = (i32)origin.y * (i32)16;
        for (i32 i = (i32)0; i < n; i = i + (i32)1)
            {
            xy[i * (i32)2] = xy[i * (i32)2] + ox;
            xy[i * (i32)2 + (i32)1] = xy[i * (i32)2 + (i32)1] + oy;
            }
        ux_ak_poly_fx(xy, n, red, green, blue, alpha);
        for (i32 i = (i32)0; i < n; i = i + (i32)1) // leave the caller's points as they were
            {
            xy[i * (i32)2] = xy[i * (i32)2] - ox;
            xy[i * (i32)2 + (i32)1] = xy[i * (i32)2 + (i32)1] - oy;
            }
        }
    void polyRGBA(i16* xy, i32 n, i32 r, i32 g, i32 b, i32 a)
        {
        if (n < (i32)3)
            {
            return;
            }
        if (n > (i32)128)
            {
            n = (i32)128;
            }
        i16 pts[256];
        for (i32 i = (i32)0; i < n; i = i + (i32)1)
            {
            pts[i * (i32)2] = (i16)(origin.x + xy[i * (i32)2]);
            pts[i * (i32)2 + (i32)1] = (i16)(origin.y + xy[i * (i32)2 + (i32)1]);
            }
        ux_ak_poly(&pts[(i32)0], n, r, g, b, a);
        }

    // Cocoa strokes paths itself — that is why this backend answers true.  The op run's coordinates
    // are view-relative, so the bound origin is added on the way through (in place: the caller's
    // buffer is scratch that UXPainter refills for every stroke).
    bool strokesNatively(void)
        {
        return true;
        }
    // NSBezierPath has setLineDash:count:phase:, which is a run in device points and a phase into it.
    bool dashesNatively(void)
        {
        return true;
        }
    void strokeNative(i32* ops, i32 n, double width, i32 startCap, i32 endCap, i32 join,
                      i32* dash, i32 ndash, i32 phase, i32 pen)
        {
        i32 cr = (i32)0;
        i32 cg = (i32)0;
        i32 cb = (i32)0;
        self.penRGB(pen, &cr, &cg, &cb);
        self.strokeNativeRGBA(ops, n, width, startCap, endCap, join, dash, ndash, phase,
                              cr, cg, cb, (i32)255);
        }
    void strokeNativeRGB(i32* ops, i32 n, double width, i32 startCap, i32 endCap, i32 join,
                         i32* dash, i32 ndash, i32 phase, i32 red, i32 green, i32 blue)
        {
        self.strokeNativeRGBA(ops, n, width, startCap, endCap, join, dash, ndash, phase,
                              red, green, blue, (i32)255);
        }
    void strokeNativeRGBA(i32* ops, i32 n, double width, i32 startCap, i32 endCap, i32 join,
                          i32* dash, i32 ndash, i32 phase, i32 red, i32 green, i32 blue, i32 alpha)
        {
        self.offsetOps(ops, n, (i32)origin.x, (i32)origin.y);
        ux_ak_stroke_path(ops, n, width, startCap, endCap, join, dash, ndash, phase,
                          red, green, blue, alpha);
        self.offsetOps(ops, n, -(i32)origin.x, -(i32)origin.y); // leave the caller's run as it was
        }
    // Shift every coordinate in an op run.  The opcodes say how many follow, so this cannot walk off.
    void offsetOps(i32* ops, i32 n, i32 dx, i32 dy)
        {
        i32 i = (i32)0;
        while (i < n)
            {
            i32 op = ops[i];
            i = i + (i32)1;
            i32 pairs = op == (i32)UXSTROKE_CURVE ? (i32)3 : (op == (i32)UXSTROKE_CLOSE ? (i32)0 : (i32)1);
            for (i32 k = (i32)0; k < pairs && i + (i32)1 < n + (i32)1; k = k + (i32)1)
                {
                ops[i] = ops[i] + dx;
                ops[i + (i32)1] = ops[i + (i32)1] + dy;
                i = i + (i32)2;
                }
            }
        }

    // Crude stand-ins — AppKit check/radio are NATIVE controls, so these only run in headless tests.
    void fillCircle(i16 cx, i16 cy, i16 r, i32 pen)
        {
        self.fillRect(UXGeom.make((i16)(cx - r), (i16)(cy - r), (i16)(r + r), (i16)(r + r)), pen);
        }
    void drawLine(i16 x0, i16 y0, i16 x1, i16 y1, i32 pen)
        {
        self.fillTriangle(x0, y0, x1, y1, x1, (i16)(y1 + (i16)2), pen);
        }
    }
