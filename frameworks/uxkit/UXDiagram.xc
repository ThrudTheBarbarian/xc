// UXDiagram.xc — a diagram as a model: shapes with text, connectors between them, and everything
// about them that is arithmetic (fitting text to a box, arrowheads, hit testing, building one from a
// UXGraphLayout or a UXSequenceLayout, writing it as SVG).  UXDiagramView draws it.
//
//     UXDiagram* d = new UXDiagram();
//     d.addShape((u8*)"kiln", UX_DIAGRAM_ROUNDED, 0, 0, 0, 0, (u8*)"Kiln 2");
//     d.addShape((u8*)"silo", UX_DIAGRAM_CYLINDER, 0, 0, 0, 0, (u8*)"Silo A");
//     d.addConnector((u8*)"feed", (u8*)"silo", (u8*)"kiln");
//     d.sizeShapesForText(160);                 // each box as big as its words, up to 160 wide
//     d.layoutAsGraph(UX_GRAPH_LEFT_RIGHT, UX_DIAGRAM_CURVED);
//
// Nothing here knows what a diagram is about: every shape and connector carries the app's own id,
// and the app's words.  Coordinates are whole pixels at zoom 1; the view scales them.
#import <Math.xc>
#import "Array.xc"
#import "UXGraphLayout.xc"
#import "UXSequenceLayout.xc"
#import "UXViewDriver.xc" // gDriver.textWidth, when there is a driver to measure with

#define UX_DIAGRAM_RECT 0
#define UX_DIAGRAM_ROUNDED 1
#define UX_DIAGRAM_ELLIPSE 2
#define UX_DIAGRAM_DIAMOND 3
#define UX_DIAGRAM_PARALLELOGRAM 4
#define UX_DIAGRAM_CYLINDER 5
#define UX_DIAGRAM_NOTE 6
#define UX_DIAGRAM_TEXT 7  // words only: no outline, no fill
#define UX_DIAGRAM_FRAME 8 // an outline with its label in a tab at the top left (a fragment, a group)

#define UX_DIAGRAM_STRAIGHT 0 // points: a polyline
#define UX_DIAGRAM_ORTHO 1    // points: a polyline of horizontal and vertical segments
#define UX_DIAGRAM_CURVED 2   // points: a cubic Bézier spline, p0 c1 c2 p1 c1 c2 p2 … (3k+1 points)

#define UX_DIAGRAM_HEAD_NONE 0
#define UX_DIAGRAM_HEAD_OPEN 1    // two strokes, a V
#define UX_DIAGRAM_HEAD_FILLED 2  // a filled triangle
#define UX_DIAGRAM_HEAD_DIAMOND 3 // a filled diamond
#define UX_DIAGRAM_HEAD_CIRCLE 4  // a filled disc

#define UX_DIAGRAM_NONE -1      // a colour: nothing (no fill)
#define UX_DIAGRAM_HIT_NONE 0
#define UX_DIAGRAM_HIT_SHAPE 1
#define UX_DIAGRAM_HIT_CONNECTOR 2

class UXDiagramShape : Object
    {
    String* ident;
    i32 kind;       // UX_DIAGRAM_RECT …
    i32 x;
    i32 y;
    i32 w;
    i32 h;
    String* text;   // the words in it ("\n" breaks a line)
    i32 fill;       // 0xRRGGBB, or UX_DIAGRAM_NONE
    i32 stroke;     // 0xRRGGBB, or UX_DIAGRAM_NONE
    i32 strokeWidth;
    i32 dashOn;     // 0: solid
    i32 dashOff;
    i32 textColour;
    i32 fontSize;   // the largest the text is set at
    i32 minFontSize; // the smallest it shrinks to before it is cut short
    i32 padding;    // between the outline and the text
    void init(void)
        {
        ident = String.withCString((u8*)"");
        text = String.withCString((u8*)"");
        kind = UX_DIAGRAM_RECT;
        fill = $FFFFFF;
        stroke = $333333;
        strokeWidth = 1;
        textColour = $111111;
        fontSize = 13;
        minFontSize = 8;
        padding = 6;
        }
    bool contains(i32 px, i32 py)
        {
        if (px < x || py < y || px > x + w || py > y + h)
            {
            return false;
            }
        i32 cx2 = x * 2 + w;
        i32 cy2 = y * 2 + h;
        if (kind == UX_DIAGRAM_ELLIPSE)
            {
            // ((2px - cx2)/w)^2 + ((2py - cy2)/h)^2 <= 1, in integers
            i64 dx = (i64)(px * 2 - cx2) * (i64)h;
            i64 dy = (i64)(py * 2 - cy2) * (i64)w;
            return dx * dx + dy * dy <= (i64)w * (i64)w * (i64)h * (i64)h;
            }
        if (kind == UX_DIAGRAM_DIAMOND)
            {
            i64 dx = (i64)(px * 2 - cx2);
            i64 dy = (i64)(py * 2 - cy2);
            if (dx < (i64)0)
                {
                dx = -dx;
                }
            if (dy < (i64)0)
                {
                dy = -dy;
                }
            return dx * (i64)h + dy * (i64)w <= (i64)w * (i64)h;
            }
        if (kind == UX_DIAGRAM_PARALLELOGRAM)
            {
            // left edge from (x+s, y) to (x, y+h); right edge from (x+w, y) to (x+w-s, y+h)
            i32 s = UXDiagram.skewOf(w, h);
            i64 rel = (i64)(py - y);
            i64 leftX = (i64)(x + s) * (i64)h - (i64)s * rel;
            i64 rightX = (i64)(x + w) * (i64)h - (i64)s * rel;
            i64 p = (i64)px * (i64)h;
            return p >= leftX && p <= rightX;
            }
        return true;
        }
    }

class UXDiagramConnector : Object
    {
    String* ident;
    String* from;       // a shape's id, or empty
    String* to;
    i32 route;          // UX_DIAGRAM_STRAIGHT, _ORTHO or _CURVED: how `points` is read
    UXGraphInts* points;
    i32 headStart;      // UX_DIAGRAM_HEAD_*
    i32 headEnd;
    String* label;
    i32 labelX;         // the label's top-left; -1: at the middle of the route
    i32 labelY;
    i32 stroke;
    i32 strokeWidth;
    i32 dashOn;
    i32 dashOff;
    i32 textColour;
    i32 fontSize;
    void init(void)
        {
        ident = String.withCString((u8*)"");
        from = String.withCString((u8*)"");
        to = String.withCString((u8*)"");
        label = String.withCString((u8*)"");
        points = new UXGraphInts();
        route = UX_DIAGRAM_STRAIGHT;
        headEnd = UX_DIAGRAM_HEAD_FILLED;
        labelX = -1;
        labelY = -1;
        stroke = $333333;
        strokeWidth = 1;
        textColour = $111111;
        fontSize = 12;
        }
    i32 pointCount(void)
        {
        return points.n / 2;
        }
    // The route as a polyline (a curve flattened into 16 steps a span), for hit testing and labels.
    UXGraphInts* polyline(void)
        {
        if (route != UX_DIAGRAM_CURVED || points.n < 8)
            {
            return points;
            }
        UXGraphInts* out = new UXGraphInts();
        out.add(points.get(0));
        out.add(points.get(1));
        i32 spans = (points.n / 2 - 1) / 3;
        for (i32 s = 0; s < spans; s = s + 1)
            {
            i32 b = s * 6;
            double x0 = (double)points.get(b);
            double y0 = (double)points.get(b + 1);
            double x1 = (double)points.get(b + 2);
            double y1 = (double)points.get(b + 3);
            double x2 = (double)points.get(b + 4);
            double y2 = (double)points.get(b + 5);
            double x3 = (double)points.get(b + 6);
            double y3 = (double)points.get(b + 7);
            for (i32 k = 1; k <= 16; k = k + 1)
                {
                double t = (double)k / 16.0;
                double u = 1.0 - t;
                double a = u * u * u;
                double bb = 3.0 * u * u * t;
                double c = 3.0 * u * t * t;
                double dd = t * t * t;
                out.add(UXDiagram.roundD(a * x0 + bb * x1 + c * x2 + dd * x3));
                out.add(UXDiagram.roundD(a * y0 + bb * y1 + c * y2 + dd * y3));
                }
            }
        return out;
        }
    }

// Words set in a box: the size they came out at, the lines, and the first line's top.
class UXDiagramFit : Object
    {
    i32 size;
    i32 lineHeight;
    Array* lines;     // String
    bool truncated;   // the words did not all fit even at the smallest size
    void init(void)
        {
        lines = new Array();
        }
    String* line(i32 i)
        {
        return (String* ?)lines.get((u32)i);
        }
    i32 count(void)
        {
        return (i32)lines.count();
        }
    }

class UXDiagram : Object
    {
    Array* shapes;      // UXDiagramShape, drawn in order (the last on top)
    Array* connectors;  // UXDiagramConnector, drawn under the shapes
    // How wide a string is at a size.  Unset: the driver's own measure where there is a driver, else
    // a fixed estimate (the same on every target, so a headless layout is reproducible).
    callback measure i32(u8* s, i32 size);
    void init(void)
        {
        shapes = new Array();
        connectors = new Array();
        }

    // ---- building --------------------------------------------------------------------------------
    UXDiagramShape* addShape(u8* ident, i32 kind, i32 x, i32 y, i32 w, i32 h, u8* text)
        {
        UXDiagramShape* s = new UXDiagramShape();
        s.ident = String.withCString(ident != (u8*)0 ? ident : (u8*)"");
        s.kind = kind;
        s.x = x;
        s.y = y;
        s.w = w;
        s.h = h;
        s.text = String.withCString(text != (u8*)0 ? text : (u8*)"");
        if (kind == UX_DIAGRAM_TEXT)
            {
            s.fill = UX_DIAGRAM_NONE;
            s.stroke = UX_DIAGRAM_NONE;
            }
        if (kind == UX_DIAGRAM_FRAME)
            {
            s.fill = UX_DIAGRAM_NONE;
            }
        if (kind == UX_DIAGRAM_NOTE)
            {
            s.fill = $FFF8C4;
            }
        shapes.add(s);
        return s;
        }
    UXDiagramConnector* addConnector(u8* ident, u8* from, u8* to)
        {
        UXDiagramConnector* c = new UXDiagramConnector();
        c.ident = String.withCString(ident != (u8*)0 ? ident : (u8*)"");
        c.from = String.withCString(from != (u8*)0 ? from : (u8*)"");
        c.to = String.withCString(to != (u8*)0 ? to : (u8*)"");
        connectors.add(c);
        return c;
        }
    i32 shapeCount(void)
        {
        return (i32)shapes.count();
        }
    i32 connectorCount(void)
        {
        return (i32)connectors.count();
        }
    UXDiagramShape* shapeAt(i32 i)
        {
        return (UXDiagramShape* ?)shapes.get((u32)i);
        }
    UXDiagramConnector* connectorAt(i32 i)
        {
        return (UXDiagramConnector* ?)connectors.get((u32)i);
        }
    UXDiagramShape* shape(u8* ident)
        {
        for (i32 i = 0; i < self.shapeCount(); i = i + 1)
            {
            UXDiagramShape* s = self.shapeAt(i);
            if (UXDiagram.same(s.ident, ident))
                {
                return s;
                }
            }
        return (UXDiagramShape*)0;
        }
    UXDiagramConnector* connector(u8* ident)
        {
        for (i32 i = 0; i < self.connectorCount(); i = i + 1)
            {
            UXDiagramConnector* c = self.connectorAt(i);
            if (UXDiagram.same(c.ident, ident))
                {
                return c;
                }
            }
        return (UXDiagramConnector*)0;
        }
    // The words of the shape or connector with this id (a layout gives only ids: the app names them).
    bool setText(u8* ident, u8* text)
        {
        UXDiagramShape* s = self.shape(ident);
        if (s != (UXDiagramShape*)0)
            {
            s.text = String.withCString(text != (u8*)0 ? text : (u8*)"");
            return true;
            }
        UXDiagramConnector* c = self.connector(ident);
        if (c != (UXDiagramConnector*)0)
            {
            c.label = String.withCString(text != (u8*)0 ? text : (u8*)"");
            return true;
            }
        return false;
        }
    static bool same(String* a, u8* b)
        {
        return a != (String*)0 && b != (u8*)0 && a.equals(String.withCString(b));
        }

    // ---- text ------------------------------------------------------------------------------------
    i32 textWidth(u8* s, i32 size)
        {
        if (s == (u8*)0 || s[0] == (u8)0)
            {
            return 0;
            }
        if (measure)
            {
            return measure(s, size);
            }
        if (gDriver != (UXViewDriver*)0)
            {
            return gDriver.textWidth(s, size);
            }
        return UXDiagram.estimateWidth(s, size);
        }
    // A fixed estimate: 0.55 em a character (UTF-8 characters, not bytes), the same on every target.
    static i32 estimateWidth(u8* s, i32 size)
        {
        i32 chars = 0;
        for (i32 i = 0; s[i] != (u8)0; i = i + 1)
            {
            if ((s[i] & (u8)$C0) != (u8)$80)
                {
                chars = chars + 1;
                }
            }
        return (chars * size * 55 + 99) / 100;
        }
    static i32 lineHeightFor(i32 size)
        {
        return (size * 5 + 3) / 4; // 1.25 em
        }
    // Set `text` in a box of w by h (padding already taken off): the largest size from maxSize down to
    // minSize at which every word fits on wrapped lines; at minSize, as many lines as fit, the last cut
    // short with an ellipsis.
    UXDiagramFit* fitText(String* text, i32 w, i32 h, i32 maxSize, i32 minSize)
        {
        if (minSize < 1)
            {
            minSize = 1;
            }
        if (maxSize < minSize)
            {
            maxSize = minSize;
            }
        for (i32 size = maxSize; size >= minSize; size = size - 1)
            {
            UXDiagramFit* f = self.wrap(text, w, size);
            if (f != (UXDiagramFit*)0 && f.count() * f.lineHeight <= h)
                {
                return f;
                }
            }
        // the smallest size: words kept whole (one too wide is cut short), as many lines as fit, the
        // last ending with "…" when lines were left out
        UXDiagramFit* f = self.wrapLoose(text, w, minSize);
        for (i32 i = 0; i < f.count(); i = i + 1)
            {
            String* l = f.line(i);
            if (self.textWidth(l.cString(), minSize) > w)
                {
                f.lines.removeAt((u32)i);
                f.lines.insert((u32)i, (Object*)self.ellipsized(l, w, minSize, false));
                f.truncated = true;
                }
            }
        i32 keep = f.lineHeight > 0 ? h / f.lineHeight : 0;
        if (keep < 1)
            {
            keep = 1;
            }
        if (f.count() > keep)
            {
            Array* kept = new Array();
            for (i32 i = 0; i < keep; i = i + 1)
                {
                kept.add((Object*)f.line(i));
                }
            f.lines = kept;
            f.truncated = true;
            String* last = f.line(keep - 1);
            f.lines.removeAt((u32)(keep - 1));
            f.lines.add((Object*)self.ellipsized(last, w, minSize, true));
            }
        return f;
        }
    // Greedy wrap at spaces (and "\n"); nil when a single word is wider than w at this size.
    UXDiagramFit* wrap(String* text, i32 w, i32 size)
        {
        UXDiagramFit* f = new UXDiagramFit();
        f.size = size;
        f.lineHeight = UXDiagram.lineHeightFor(size);
        u8* s = text != (String*)0 ? text.cString() : (u8*)"";
        u32 n = text != (String*)0 ? text.byteLength() : (u32)0;
        String* line = String.withCString((u8*)"");
        u32 i = (u32)0;
        while (i <= n)
            {
            if (i == n || s[i] == (u8)10)
                {
                f.lines.add((Object*)line);
                line = String.withCString((u8*)"");
                i = i + (u32)1;
                continue;
                }
            if (s[i] == (u8)32)
                {
                i = i + (u32)1;
                continue;
                }
            u32 j = i;
            while (j < n && s[j] != (u8)32 && s[j] != (u8)10)
                {
                j = j + (u32)1;
                }
            String* word = String.withBytes(s + i, j - i);
            if (self.textWidth(word.cString(), size) > w)
                {
                return (UXDiagramFit*)0;
                }
            String* tryLine = line.byteLength() == (u32)0 ? word : line.appending(String.withCString((u8*)" ")).appending(word);
            if (line.byteLength() > (u32)0 && self.textWidth(tryLine.cString(), size) > w)
                {
                f.lines.add((Object*)line);
                line = word;
                }
            else
                {
                line = tryLine;
                }
            i = j;
            }
        return f;
        }
    // As wrap, but a word wider than w stays whole on a line of its own (fitText then cuts it short).
    UXDiagramFit* wrapLoose(String* text, i32 w, i32 size)
        {
        UXDiagramFit* f = new UXDiagramFit();
        f.size = size;
        f.lineHeight = UXDiagram.lineHeightFor(size);
        u8* s = text != (String*)0 ? text.cString() : (u8*)"";
        u32 n = text != (String*)0 ? text.byteLength() : (u32)0;
        String* line = String.withCString((u8*)"");
        u32 i = (u32)0;
        while (i <= n)
            {
            if (i == n || s[i] == (u8)10)
                {
                f.lines.add((Object*)line);
                line = String.withCString((u8*)"");
                i = i + (u32)1;
                continue;
                }
            if (s[i] == (u8)32)
                {
                i = i + (u32)1;
                continue;
                }
            u32 j = i;
            while (j < n && s[j] != (u8)32 && s[j] != (u8)10)
                {
                j = j + (u32)1;
                }
            String* word = String.withBytes(s + i, j - i);
            String* tryLine = line.byteLength() == (u32)0 ? word : line.appending(String.withCString((u8*)" ")).appending(word);
            if (line.byteLength() > (u32)0 && self.textWidth(tryLine.cString(), size) > w)
                {
                f.lines.add((Object*)line);
                line = word;
                }
            else
                {
                line = tryLine;
                }
            i = j;
            }
        return f;
        }
    // The line cut back (between characters) until it and "…" fit in w; `always` adds the ellipsis
    // even when the line fits as it is (it stands for the lines left out after it).
    String* ellipsized(String* line, i32 w, i32 size, bool always)
        {
        String* ell = String.withCString((u8*)"\u2026");
        if (!always && self.textWidth(line.cString(), size) <= w)
            {
            return line;
            }
        u8* s = line.cString();
        u32 n = line.byteLength();
        while (true)
            {
            String* t = String.withBytes(s, n).trimmed().appending(ell);
            if (n == (u32)0 || self.textWidth(t.cString(), size) <= w)
                {
                return t;
                }
            n = n - (u32)1;
            while (n > (u32)0 && (s[n] & (u8)$C0) == (u8)$80)
                {
                n = n - (u32)1;
                }
            }
        return ell;
        }
    // The box a shape's words need, wrapped at most maxWidth wide, at the shape's own size and padding
    // (and the room its outline takes: a diamond's text sits in its middle half, an ellipse's inner box).
    void sizeForText(UXDiagramShape* s, i32 maxWidth)
        {
        i32 pad = s.padding;
        i32 inner = maxWidth - pad * 2;
        UXDiagramFit* f = self.wrapLoose(s.text, inner, s.fontSize);
        i32 tw = 0;
        for (i32 i = 0; i < f.count(); i = i + 1)
            {
            i32 lw = self.textWidth(f.line(i).cString(), s.fontSize);
            if (lw > tw)
                {
                tw = lw;
                }
            }
        tw = tw < inner ? tw : inner; // a word wider than that is cut short in the box
        i32 th = f.count() * f.lineHeight;
        i32 w = tw + pad * 2;
        i32 h = th + pad * 2;
        if (s.kind == UX_DIAGRAM_DIAMOND)
            {
            w = tw * 2 + pad * 2;
            h = th * 2 + pad * 2;
            }
        else if (s.kind == UX_DIAGRAM_ELLIPSE)
            {
            w = (tw * 142 + 99) / 100 + pad * 2; // the inscribed box of an ellipse is 1/√2 of it
            h = (th * 142 + 99) / 100 + pad * 2;
            }
        else if (s.kind == UX_DIAGRAM_PARALLELOGRAM)
            {
            w = tw + pad * 2 + UXDiagram.skewOf(tw, h) * 2;
            }
        else if (s.kind == UX_DIAGRAM_CYLINDER)
            {
            h = th + pad * 2 + UXDiagram.capOf(w, th) * 2;
            }
        else if (s.kind == UX_DIAGRAM_NOTE)
            {
            w = tw + pad * 2 + 10;
            }
        s.w = w > 24 ? w : 24;
        s.h = h > 16 ? h : 16;
        }
    void sizeShapesForText(i32 maxWidth)
        {
        for (i32 i = 0; i < self.shapeCount(); i = i + 1)
            {
            self.sizeForText(self.shapeAt(i), maxWidth);
            }
        }
    // Where a shape's words go: its box less padding and what its outline takes.
    static UXRect textBox(UXDiagramShape* s)
        {
        i32 pad = s.padding;
        i32 x = s.x + pad;
        i32 y = s.y + pad;
        i32 w = s.w - pad * 2;
        i32 h = s.h - pad * 2;
        if (s.kind == UX_DIAGRAM_DIAMOND)
            {
            x = s.x + s.w / 4 + pad / 2;
            y = s.y + s.h / 4 + pad / 2;
            w = s.w / 2 - pad;
            h = s.h / 2 - pad;
            }
        else if (s.kind == UX_DIAGRAM_ELLIPSE)
            {
            i32 ix = (s.w * 15) / 100;
            i32 iy = (s.h * 15) / 100;
            x = s.x + ix + pad / 2;
            y = s.y + iy + pad / 2;
            w = s.w - ix * 2 - pad;
            h = s.h - iy * 2 - pad;
            }
        else if (s.kind == UX_DIAGRAM_PARALLELOGRAM)
            {
            i32 k = UXDiagram.skewOf(s.w, s.h);
            x = x + k;
            w = w - k * 2;
            }
        else if (s.kind == UX_DIAGRAM_CYLINDER)
            {
            i32 c = UXDiagram.capOf(s.w, s.h);
            y = y + c * 2;
            h = h - c * 2;
            }
        else if (s.kind == UX_DIAGRAM_NOTE)
            {
            w = w - 10;
            }
        else if (s.kind == UX_DIAGRAM_FRAME)
            {
            h = UXDiagram.lineHeightFor(s.fontSize);
            }
        return UXGeom.make((i16)x, (i16)y, (i16)(w > 1 ? w : 1), (i16)(h > 1 ? h : 1));
        }
    UXDiagramFit* fitShape(UXDiagramShape* s)
        {
        UXRect b = UXDiagram.textBox(s);
        return self.fitText(s.text, (i32)b.w, (i32)b.h, s.fontSize, s.minFontSize);
        }
    static i32 skewOf(i32 w, i32 h)
        {
        i32 k = h / 4;
        return k < w / 4 ? k : w / 4;
        }
    static i32 capOf(i32 w, i32 h)
        {
        i32 c = w / 10;
        if (c < 3)
            {
            c = 3;
            }
        return c < h / 4 ? c : h / 4;
        }

    // ---- geometry --------------------------------------------------------------------------------
    static i32 roundD(double v)
        {
        return v >= 0.0 ? (i32)(v + 0.5) : -(i32)(0.5 - v);
        }
    // An arrowhead at the tip (px, py), coming from (qx, qy): its outline as x, y pairs (a filled
    // triangle: 3 points; a diamond: 4; an open V: 3, drawn as two strokes through the middle one; a
    // disc: 1 point, its centre, and then its radius as the x of a second).  `len` is how far it
    // reaches back along the line; the line itself should stop at back(), so it does not show through.
    static UXGraphInts* arrowHead(i32 kind, i32 px, i32 py, i32 qx, i32 qy, i32 len)
        {
        UXGraphInts* out = new UXGraphInts();
        double dx = (double)(px - qx);
        double dy = (double)(py - qy);
        double d = Math.sqrt(dx * dx + dy * dy);
        if (kind == UX_DIAGRAM_HEAD_NONE || d < 0.5)
            {
            return out;
            }
        double ux = dx / d;
        double uy = dy / d;
        double nx = -uy;
        double ny = ux;
        double L = (double)len;
        double half = (double)((len * 9 + 10) / 20); // a whole number: both sides round alike
        if (kind == UX_DIAGRAM_HEAD_FILLED || kind == UX_DIAGRAM_HEAD_OPEN)
            {
            out.add(UXDiagram.roundD((double)px - ux * L + nx * half));
            out.add(UXDiagram.roundD((double)py - uy * L + ny * half));
            out.add(px);
            out.add(py);
            out.add(UXDiagram.roundD((double)px - ux * L - nx * half));
            out.add(UXDiagram.roundD((double)py - uy * L - ny * half));
            }
        else if (kind == UX_DIAGRAM_HEAD_DIAMOND)
            {
            double hw = L * 0.3;
            out.add(px);
            out.add(py);
            out.add(UXDiagram.roundD((double)px - ux * L * 0.5 + nx * hw));
            out.add(UXDiagram.roundD((double)py - uy * L * 0.5 + ny * hw));
            out.add(UXDiagram.roundD((double)px - ux * L));
            out.add(UXDiagram.roundD((double)py - uy * L));
            out.add(UXDiagram.roundD((double)px - ux * L * 0.5 - nx * hw));
            out.add(UXDiagram.roundD((double)py - uy * L * 0.5 - ny * hw));
            }
        else if (kind == UX_DIAGRAM_HEAD_CIRCLE)
            {
            double r = L * 0.35;
            out.add(UXDiagram.roundD((double)px - ux * r));
            out.add(UXDiagram.roundD((double)py - uy * r));
            out.add(UXDiagram.roundD(r));
            out.add(0);
            }
        return out;
        }
    // How far back from the tip the line stops for a head of this kind (an open V lets it run on).
    static i32 headBack(i32 kind, i32 len)
        {
        if (kind == UX_DIAGRAM_HEAD_FILLED || kind == UX_DIAGRAM_HEAD_DIAMOND)
            {
            return kind == UX_DIAGRAM_HEAD_DIAMOND ? len : (len * 8) / 10;
            }
        if (kind == UX_DIAGRAM_HEAD_CIRCLE)
            {
            return (len * 7) / 10;
            }
        return 0;
        }
    static i32 headLength(i32 strokeWidth)
        {
        return 10 + strokeWidth * 2;
        }
    // The point where the line from a shape's centre towards (tx, ty) leaves its outline.
    static void boundaryToward(UXDiagramShape* s, i32 tx, i32 ty, i32* ox, i32* oy)
        {
        double cx = (double)s.x + (double)s.w / 2.0;
        double cy = (double)s.y + (double)s.h / 2.0;
        double dx = (double)tx - cx;
        double dy = (double)ty - cy;
        double hw = (double)s.w / 2.0;
        double hh = (double)s.h / 2.0;
        if ((dx < 0.0 ? -dx : dx) < 0.001 && (dy < 0.0 ? -dy : dy) < 0.001)
            {
            *ox = UXDiagram.roundD(cx);
            *oy = UXDiagram.roundD(cy);
            return;
            }
        double t = 1.0;
        if (s.kind == UX_DIAGRAM_ELLIPSE)
            {
            t = 1.0 / Math.sqrt((dx * dx) / (hw * hw) + (dy * dy) / (hh * hh));
            }
        else if (s.kind == UX_DIAGRAM_DIAMOND)
            {
            t = 1.0 / ((dx < 0.0 ? -dx : dx) / hw + (dy < 0.0 ? -dy : dy) / hh);
            }
        else
            {
            double tx2 = (dx < 0.0 ? -dx : dx) > 0.0001 ? hw / (dx < 0.0 ? -dx : dx) : 1.0e9;
            double ty2 = (dy < 0.0 ? -dy : dy) > 0.0001 ? hh / (dy < 0.0 ? -dy : dy) : 1.0e9;
            t = tx2 < ty2 ? tx2 : ty2;
            }
        *ox = UXDiagram.roundD(cx + dx * t);
        *oy = UXDiagram.roundD(cy + dy * t);
        }
    // A straight route between the two shapes' outlines, along the line between their centres.
    void connectStraight(UXDiagramConnector* c)
        {
        UXDiagramShape* a = self.shape(c.from.cString());
        UXDiagramShape* b = self.shape(c.to.cString());
        if (a == (UXDiagramShape*)0 || b == (UXDiagramShape*)0)
            {
            return;
            }
        i32 ax = 0;
        i32 ay = 0;
        i32 bx = 0;
        i32 by = 0;
        UXDiagram.boundaryToward(a, b.x + b.w / 2, b.y + b.h / 2, &ax, &ay);
        UXDiagram.boundaryToward(b, a.x + a.w / 2, a.y + a.h / 2, &bx, &by);
        c.route = UX_DIAGRAM_STRAIGHT;
        c.points = new UXGraphInts();
        c.points.add(ax);
        c.points.add(ay);
        c.points.add(bx);
        c.points.add(by);
        }
    // A connector's label: where it was put, else centred on the middle of its route.
    void labelOrigin(UXDiagramConnector* c, i32* lx, i32* ly)
        {
        if (c.labelX >= 0 && c.labelY >= 0)
            {
            *lx = c.labelX;
            *ly = c.labelY;
            return;
            }
        UXGraphInts* p = c.polyline();
        i32 mx = 0;
        i32 my = 0;
        UXDiagram.midpoint(p, &mx, &my);
        i32 w = self.textWidth(c.label.cString(), c.fontSize);
        *lx = mx - w / 2;
        *ly = my - UXDiagram.lineHeightFor(c.fontSize) - 2;
        }
    // The point halfway along a polyline, by length.
    static void midpoint(UXGraphInts* p, i32* mx, i32* my)
        {
        i32 n = p.n / 2;
        if (n == 0)
            {
            *mx = 0;
            *my = 0;
            return;
            }
        double total = 0.0;
        for (i32 i = 1; i < n; i = i + 1)
            {
            total = total + UXDiagram.dist(p.get(i * 2 - 2), p.get(i * 2 - 1), p.get(i * 2), p.get(i * 2 + 1));
            }
        double want = total / 2.0;
        for (i32 i = 1; i < n; i = i + 1)
            {
            double seg = UXDiagram.dist(p.get(i * 2 - 2), p.get(i * 2 - 1), p.get(i * 2), p.get(i * 2 + 1));
            if (want <= seg && seg > 0.0)
                {
                double t = want / seg;
                *mx = UXDiagram.roundD((double)p.get(i * 2 - 2) + (double)(p.get(i * 2) - p.get(i * 2 - 2)) * t);
                *my = UXDiagram.roundD((double)p.get(i * 2 - 1) + (double)(p.get(i * 2 + 1) - p.get(i * 2 - 1)) * t);
                return;
                }
            want = want - seg;
            }
        *mx = p.get(n * 2 - 2);
        *my = p.get(n * 2 - 1);
        }
    static double dist(i32 x0, i32 y0, i32 x1, i32 y1)
        {
        double dx = (double)(x1 - x0);
        double dy = (double)(y1 - y0);
        return Math.sqrt(dx * dx + dy * dy);
        }
    // The distance from (px, py) to the segment, squared, in pixels.
    static double segDist2(i32 px, i32 py, i32 x0, i32 y0, i32 x1, i32 y1)
        {
        double vx = (double)(x1 - x0);
        double vy = (double)(y1 - y0);
        double wx = (double)(px - x0);
        double wy = (double)(py - y0);
        double l2 = vx * vx + vy * vy;
        double t = l2 > 0.0 ? (wx * vx + wy * vy) / l2 : 0.0;
        t = t < 0.0 ? 0.0 : (t > 1.0 ? 1.0 : t);
        double dx = wx - vx * t;
        double dy = wy - vy * t;
        return dx * dx + dy * dy;
        }

    // ---- hit testing -----------------------------------------------------------------------------
    // What is at (x, y), in diagram coordinates: the topmost shape whose outline holds it, else the
    // nearest connector within `tolerance` pixels.  Returns UX_DIAGRAM_HIT_* and the index in *index.
    i32 hitTest(i32 x, i32 y, i32 tolerance, i32* index)
        {
        for (i32 i = self.shapeCount() - 1; i >= 0; i = i - 1)
            {
            UXDiagramShape* s = self.shapeAt(i);
            if (s.kind == UX_DIAGRAM_FRAME)
                {
                continue; // a frame is hit on its outline, below
                }
            if (s.contains(x, y))
                {
                *index = i;
                return UX_DIAGRAM_HIT_SHAPE;
                }
            }
        double best = (double)(tolerance * tolerance) + 0.01;
        i32 found = -1;
        for (i32 i = 0; i < self.connectorCount(); i = i + 1)
            {
            UXGraphInts* p = self.connectorAt(i).polyline();
            for (i32 k = 1; k < p.n / 2; k = k + 1)
                {
                double d2 = UXDiagram.segDist2(x, y, p.get(k * 2 - 2), p.get(k * 2 - 1), p.get(k * 2), p.get(k * 2 + 1));
                if (d2 < best)
                    {
                    best = d2;
                    found = i;
                    }
                }
            }
        if (found >= 0)
            {
            *index = found;
            return UX_DIAGRAM_HIT_CONNECTOR;
            }
        for (i32 i = self.shapeCount() - 1; i >= 0; i = i - 1)
            {
            UXDiagramShape* s = self.shapeAt(i);
            if (s.kind != UX_DIAGRAM_FRAME)
                {
                continue;
                }
            bool inOuter = x >= s.x - tolerance && x <= s.x + s.w + tolerance && y >= s.y - tolerance && y <= s.y + s.h + tolerance;
            bool inInner = x > s.x + tolerance && x < s.x + s.w - tolerance && y > s.y + tolerance && y < s.y + s.h - tolerance;
            UXRect tab = UXDiagram.textBox(s);
            bool inTab = x >= s.x && y >= s.y && x <= (i32)tab.x + self.textWidth(s.text.cString(), s.fontSize) + s.padding && y <= (i32)tab.y + (i32)tab.h;
            if ((inOuter && !inInner) || inTab)
                {
                *index = i;
                return UX_DIAGRAM_HIT_SHAPE;
                }
            }
        *index = -1;
        return UX_DIAGRAM_HIT_NONE;
        }
    // The id of what is at (x, y), or nil.
    String* idAt(i32 x, i32 y, i32 tolerance)
        {
        i32 i = -1;
        i32 kind = self.hitTest(x, y, tolerance, &i);
        if (kind == UX_DIAGRAM_HIT_SHAPE)
            {
            return self.shapeAt(i).ident;
            }
        if (kind == UX_DIAGRAM_HIT_CONNECTOR)
            {
            return self.connectorAt(i).ident;
            }
        return (String*)0;
        }

    // ---- bounds ----------------------------------------------------------------------------------
    UXRect bounds(void)
        {
        i32 x0 = 0;
        i32 y0 = 0;
        i32 x1 = 0;
        i32 y1 = 0;
        bool any = false;
        for (i32 i = 0; i < self.shapeCount(); i = i + 1)
            {
            UXDiagramShape* s = self.shapeAt(i);
            UXDiagram.grow(&any, &x0, &y0, &x1, &y1, s.x, s.y);
            UXDiagram.grow(&any, &x0, &y0, &x1, &y1, s.x + s.w, s.y + s.h);
            }
        for (i32 i = 0; i < self.connectorCount(); i = i + 1)
            {
            UXDiagramConnector* c = self.connectorAt(i);
            for (i32 k = 0; k < c.points.n / 2; k = k + 1)
                {
                UXDiagram.grow(&any, &x0, &y0, &x1, &y1, c.points.get(k * 2), c.points.get(k * 2 + 1));
                }
            if (c.label.byteLength() > (u32)0)
                {
                i32 lx = 0;
                i32 ly = 0;
                self.labelOrigin(c, &lx, &ly);
                UXDiagram.grow(&any, &x0, &y0, &x1, &y1, lx, ly);
                UXDiagram.grow(&any, &x0, &y0, &x1, &y1, lx + self.textWidth(c.label.cString(), c.fontSize), ly + UXDiagram.lineHeightFor(c.fontSize));
                }
            }
        return UXGeom.make((i16)x0, (i16)y0, (i16)(x1 - x0), (i16)(y1 - y0));
        }
    static void grow(bool* any, i32* x0, i32* y0, i32* x1, i32* y1, i32 x, i32 y)
        {
        if (!*any)
            {
            *x0 = x;
            *y0 = y;
            *x1 = x;
            *y1 = y;
            *any = true;
            return;
            }
        *x0 = x < *x0 ? x : *x0;
        *y0 = y < *y0 ? y : *y0;
        *x1 = x > *x1 ? x : *x1;
        *y1 = y > *y1 ? y : *y1;
        }
    // Move everything so the bounds start at (margin, margin).
    void normalise(i32 margin)
        {
        UXRect b = self.bounds();
        i32 dx = margin - (i32)b.x;
        i32 dy = margin - (i32)b.y;
        for (i32 i = 0; i < self.shapeCount(); i = i + 1)
            {
            UXDiagramShape* s = self.shapeAt(i);
            s.x = s.x + dx;
            s.y = s.y + dy;
            }
        for (i32 i = 0; i < self.connectorCount(); i = i + 1)
            {
            UXDiagramConnector* c = self.connectorAt(i);
            for (i32 k = 0; k < c.points.n / 2; k = k + 1)
                {
                c.points.set(k * 2, c.points.get(k * 2) + dx);
                c.points.set(k * 2 + 1, c.points.get(k * 2 + 1) + dy);
                }
            if (c.labelX >= 0 && c.labelY >= 0)
                {
                c.labelX = c.labelX + dx;
                c.labelY = c.labelY + dy;
                }
            }
        }

    // ---- from a layout ---------------------------------------------------------------------------
    // Lay the shapes and connectors out as a layered graph (UXGraphLayout), each shape at its own size,
    // the connectors routed as `route`.  Connectors whose ends are not shapes keep their own points.
    UXGraphLayout* layoutAsGraph(i32 direction, i32 route)
        {
        UXGraphLayout* L = new UXGraphLayout();
        L.direction = direction;
        for (i32 i = 0; i < self.shapeCount(); i = i + 1)
            {
            UXDiagramShape* s = self.shapeAt(i);
            L.addNode(s.ident.cString(), s.w, s.h);
            }
        for (i32 i = 0; i < self.connectorCount(); i = i + 1)
            {
            UXDiagramConnector* c = self.connectorAt(i);
            i32 a = self.shapeIndex(c.from);
            i32 b = self.shapeIndex(c.to);
            if (a < 0 || b < 0)
                {
                continue;
                }
            i32 e = L.addEdge(c.ident.cString(), a, b);
            if (c.label.byteLength() > (u32)0)
                {
                L.setEdgeLabel(e, self.textWidth(c.label.cString(), c.fontSize), UXDiagram.lineHeightFor(c.fontSize));
                }
            }
        L.layout();
        self.applyGraphLayout(L, route);
        return L;
        }
    i32 shapeIndex(String* ident)
        {
        for (i32 i = 0; i < self.shapeCount(); i = i + 1)
            {
            if (self.shapeAt(i).ident.equals(ident))
                {
                return i;
                }
            }
        return -1;
        }
    // Take positions and routes from a layout the app ran: nodes and edges are matched by id; a node
    // with no shape becomes a rectangle, an edge with no connector becomes one.
    void applyGraphLayout(UXGraphLayout* L, i32 route)
        {
        for (i32 i = 0; i < (i32)L.nodes.count(); i = i + 1)
            {
            UXGraphNode* n = L.node(i);
            UXDiagramShape* s = self.shape(n.ident.cString());
            if (s == (UXDiagramShape*)0)
                {
                s = self.addShape(n.ident.cString(), UX_DIAGRAM_RECT, 0, 0, n.w, n.h, n.ident.cString());
                }
            s.x = n.x;
            s.y = n.y;
            s.w = n.w;
            s.h = n.h;
            }
        for (i32 i = 0; i < (i32)L.edges.count(); i = i + 1)
            {
            UXGraphEdge* e = L.edge(i);
            UXDiagramConnector* c = self.connector(e.ident.cString());
            if (c == (UXDiagramConnector*)0)
                {
                c = self.addConnector(e.ident.cString(), L.node(e.from).ident.cString(), L.node(e.to).ident.cString());
                }
            c.route = route;
            UXGraphInts* src = route == UX_DIAGRAM_CURVED ? e.curve : (route == UX_DIAGRAM_ORTHO ? e.ortho : e.points);
            c.points = new UXGraphInts();
            for (i32 k = 0; k < src.n; k = k + 1)
                {
                c.points.add(src.get(k));
                }
            if (e.labelW > 0)
                {
                c.labelX = e.labelX;
                c.labelY = e.labelY;
                }
            }
        }
    // A sequence diagram from its layout: a box per participant with its lifeline (dashed), an
    // activation bar per activation, an arrow per message (a loop for a self-message), a frame per
    // fragment.  Every element's id is the layout's; its words start as the id (setText renames).
    static UXDiagram* fromSequenceLayout(UXSequenceLayout* S)
        {
        UXDiagram* d = new UXDiagram();
        for (i32 i = 0; i < (i32)S.fragments.count(); i = i + 1)
            {
            UXSeqFragment* f = S.fragment(i);
            UXDiagramShape* s = d.addShape(f.ident.cString(), UX_DIAGRAM_FRAME, f.x, f.y, f.w, f.h, f.ident.cString());
            s.stroke = $777777;
            }
        for (i32 i = 0; i < (i32)S.participants.count(); i = i + 1)
            {
            UXSeqParticipant* p = S.participant(i);
            d.addShape(p.ident.cString(), UX_DIAGRAM_RECT, p.x, p.y, p.w, p.h, p.ident.cString());
            String* life = p.ident.appending(String.withCString((u8*)"#life"));
            UXDiagramConnector* c = d.addConnector(life.cString(), (u8*)"", (u8*)"");
            c.headEnd = UX_DIAGRAM_HEAD_NONE;
            c.dashOn = 4;
            c.dashOff = 4;
            c.stroke = $888888;
            c.points.add(p.lifeX);
            c.points.add(p.lifeTop);
            c.points.add(p.lifeX);
            c.points.add(p.lifeBottom);
            }
        for (i32 i = 0; i < (i32)S.activations.count(); i = i + 1)
            {
            UXSeqActivation* a = S.activation(i);
            String* id = S.participant(a.participant).ident.appending(String.withCString((u8*)"#act")).appending(String.withI64((i64)i));
            UXDiagramShape* s = d.addShape(id.cString(), UX_DIAGRAM_RECT, a.x, a.y, a.w, a.h, (u8*)"");
            s.fill = $E8E8E8;
            s.padding = 0;
            }
        for (i32 i = 0; i < (i32)S.messages.count(); i = i + 1)
            {
            UXSeqMessage* m = S.message(i);
            UXDiagramConnector* c = d.addConnector(m.ident.cString(), S.participant(m.from).ident.cString(), S.participant(m.to).ident.cString());
            c.label = String.withString(m.ident);
            for (i32 k = 0; k < m.points.n; k = k + 1)
                {
                c.points.add(m.points.get(k));
                }
            if (m.labelW > 0 || m.labelH > 0)
                {
                c.labelX = m.labelX;
                c.labelY = m.labelY;
                }
            }
        return d;
        }

    // ---- SVG -------------------------------------------------------------------------------------
    // The diagram as an SVG document: the same shapes, routes, heads and words, as text (the words
    // stay words), in fonts that print as themselves.  PDF export prints this through UXPrint.
    String* toSVG(void)
        {
        UXRect b = self.bounds();
        i32 m = 8;
        String* o = String.withCString((u8*)"<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"");
        UXDiagram.num(o, (i32)b.w + m * 2);
        o.appendCString((u8*)"\" height=\"");
        UXDiagram.num(o, (i32)b.h + m * 2);
        o.appendCString((u8*)"\" viewBox=\"");
        UXDiagram.num(o, (i32)b.x - m);
        o.appendCString((u8*)" ");
        UXDiagram.num(o, (i32)b.y - m);
        o.appendCString((u8*)" ");
        UXDiagram.num(o, (i32)b.w + m * 2);
        o.appendCString((u8*)" ");
        UXDiagram.num(o, (i32)b.h + m * 2);
        o.appendCString((u8*)"\" font-family=\"'Helvetica Neue',Helvetica,'Segoe UI',Roboto,'Noto Sans',Arial,sans-serif\">\n");
        for (i32 i = 0; i < self.connectorCount(); i = i + 1)
            {
            self.connectorSVG(o, self.connectorAt(i));
            }
        for (i32 i = 0; i < self.shapeCount(); i = i + 1)
            {
            self.shapeSVG(o, self.shapeAt(i));
            }
        o.appendCString((u8*)"</svg>\n");
        return o;
        }
    static void num(String* o, i32 v)
        {
        o.append(String.withI64((i64)v));
        }
    static void colour(String* o, i32 c)
        {
        if (c == UX_DIAGRAM_NONE)
            {
            o.appendCString((u8*)"none");
            return;
            }
        u8* hex = (u8*)"0123456789abcdef";
        u8 buf[8];
        buf[0] = (u8)35;
        for (i32 k = 0; k < 6; k = k + 1)
            {
            buf[k + 1] = hex[(c >> (20 - k * 4)) & 15];
            }
        buf[7] = (u8)0;
        o.appendCString(&buf[0]);
        }
    static void escaped(String* o, String* s)
        {
        u8* p = s.cString();
        for (u32 i = (u32)0; i < s.byteLength(); i = i + (u32)1)
            {
            u8 ch = p[i];
            if (ch == (u8)38)
                {
                o.appendCString((u8*)"&amp;");
                }
            else if (ch == (u8)60)
                {
                o.appendCString((u8*)"&lt;");
                }
            else if (ch == (u8)62)
                {
                o.appendCString((u8*)"&gt;");
                }
            else if (ch == (u8)34)
                {
                o.appendCString((u8*)"&quot;");
                }
            else
                {
                o.appendBytes(&p[i], (u32)1);
                }
            }
        }
    static void paint(String* o, i32 fill, i32 stroke, i32 width, i32 dashOn, i32 dashOff)
        {
        o.appendCString((u8*)" fill=\"");
        UXDiagram.colour(o, fill);
        o.appendCString((u8*)"\" stroke=\"");
        UXDiagram.colour(o, stroke);
        o.appendCString((u8*)"\" stroke-width=\"");
        UXDiagram.num(o, width);
        o.appendCString((u8*)"\"");
        if (dashOn > 0)
            {
            o.appendCString((u8*)" stroke-dasharray=\"");
            UXDiagram.num(o, dashOn);
            o.appendCString((u8*)" ");
            UXDiagram.num(o, dashOff > 0 ? dashOff : dashOn);
            o.appendCString((u8*)"\"");
            }
        }
    static void pts(String* o, UXGraphInts* p)
        {
        for (i32 k = 0; k < p.n / 2; k = k + 1)
            {
            if (k > 0)
                {
                o.appendCString((u8*)" ");
                }
            UXDiagram.num(o, p.get(k * 2));
            o.appendCString((u8*)",");
            UXDiagram.num(o, p.get(k * 2 + 1));
            }
        }
    void shapeSVG(String* o, UXDiagramShape* s)
        {
        o.appendCString((u8*)"<g id=\"");
        UXDiagram.escaped(o, s.ident);
        o.appendCString((u8*)"\">");
        UXGraphInts* outline = UXDiagram.outline(s);
        if (s.kind == UX_DIAGRAM_ELLIPSE)
            {
            o.appendCString((u8*)"<ellipse cx=\"");
            UXDiagram.num(o, s.x + s.w / 2);
            o.appendCString((u8*)"\" cy=\"");
            UXDiagram.num(o, s.y + s.h / 2);
            o.appendCString((u8*)"\" rx=\"");
            UXDiagram.num(o, s.w / 2);
            o.appendCString((u8*)"\" ry=\"");
            UXDiagram.num(o, s.h / 2);
            o.appendCString((u8*)"\"");
            UXDiagram.paint(o, s.fill, s.stroke, s.strokeWidth, s.dashOn, s.dashOff);
            o.appendCString((u8*)"/>");
            }
        else if (s.kind == UX_DIAGRAM_ROUNDED)
            {
            o.appendCString((u8*)"<rect x=\"");
            UXDiagram.num(o, s.x);
            o.appendCString((u8*)"\" y=\"");
            UXDiagram.num(o, s.y);
            o.appendCString((u8*)"\" width=\"");
            UXDiagram.num(o, s.w);
            o.appendCString((u8*)"\" height=\"");
            UXDiagram.num(o, s.h);
            o.appendCString((u8*)"\" rx=\"");
            UXDiagram.num(o, UXDiagram.radiusOf(s));
            o.appendCString((u8*)"\"");
            UXDiagram.paint(o, s.fill, s.stroke, s.strokeWidth, s.dashOn, s.dashOff);
            o.appendCString((u8*)"/>");
            }
        else if (s.kind == UX_DIAGRAM_CYLINDER)
            {
            i32 c = UXDiagram.capOf(s.w, s.h);
            o.appendCString((u8*)"<path d=\"M");
            UXDiagram.num(o, s.x);
            o.appendCString((u8*)",");
            UXDiagram.num(o, s.y + c);
            o.appendCString((u8*)" L");
            UXDiagram.num(o, s.x);
            o.appendCString((u8*)",");
            UXDiagram.num(o, s.y + s.h - c);
            o.appendCString((u8*)" A");
            UXDiagram.num(o, s.w / 2);
            o.appendCString((u8*)",");
            UXDiagram.num(o, c);
            o.appendCString((u8*)" 0 0 0 ");
            UXDiagram.num(o, s.x + s.w);
            o.appendCString((u8*)",");
            UXDiagram.num(o, s.y + s.h - c);
            o.appendCString((u8*)" L");
            UXDiagram.num(o, s.x + s.w);
            o.appendCString((u8*)",");
            UXDiagram.num(o, s.y + c);
            o.appendCString((u8*)" A");
            UXDiagram.num(o, s.w / 2);
            o.appendCString((u8*)",");
            UXDiagram.num(o, c);
            o.appendCString((u8*)" 0 0 0 ");
            UXDiagram.num(o, s.x);
            o.appendCString((u8*)",");
            UXDiagram.num(o, s.y + c);
            o.appendCString((u8*)" Z\"");
            UXDiagram.paint(o, s.fill, s.stroke, s.strokeWidth, s.dashOn, s.dashOff);
            o.appendCString((u8*)"/><ellipse cx=\"");
            UXDiagram.num(o, s.x + s.w / 2);
            o.appendCString((u8*)"\" cy=\"");
            UXDiagram.num(o, s.y + c);
            o.appendCString((u8*)"\" rx=\"");
            UXDiagram.num(o, s.w / 2);
            o.appendCString((u8*)"\" ry=\"");
            UXDiagram.num(o, c);
            o.appendCString((u8*)"\"");
            UXDiagram.paint(o, s.fill, s.stroke, s.strokeWidth, s.dashOn, s.dashOff);
            o.appendCString((u8*)"/>");
            }
        else if (outline.n > 0)
            {
            o.appendCString((u8*)"<polygon points=\"");
            UXDiagram.pts(o, outline);
            o.appendCString((u8*)"\"");
            UXDiagram.paint(o, s.fill, s.stroke, s.strokeWidth, s.dashOn, s.dashOff);
            o.appendCString((u8*)"/>");
            if (s.kind == UX_DIAGRAM_NOTE)
                {
                o.appendCString((u8*)"<polyline points=\"");
                UXDiagram.pts(o, UXDiagram.noteFold(s));
                o.appendCString((u8*)"\" fill=\"none\" stroke=\"");
                UXDiagram.colour(o, s.stroke);
                o.appendCString((u8*)"\"/>");
                }
            if (s.kind == UX_DIAGRAM_FRAME && s.text.byteLength() > (u32)0)
                {
                o.appendCString((u8*)"<polygon points=\"");
                UXDiagram.pts(o, self.frameTab(s));
                o.appendCString((u8*)"\" fill=\"#ffffff\" stroke=\"");
                UXDiagram.colour(o, s.stroke);
                o.appendCString((u8*)"\"/>");
                }
            }
        self.textSVG(o, s);
        o.appendCString((u8*)"</g>\n");
        }
    void textSVG(String* o, UXDiagramShape* s)
        {
        if (s.text.byteLength() == (u32)0)
            {
            return;
            }
        UXRect b = UXDiagram.textBox(s);
        UXDiagramFit* f = self.fitShape(s);
        i32 top = (i32)b.y + ((i32)b.h - f.count() * f.lineHeight) / 2;
        bool left = s.kind == UX_DIAGRAM_FRAME;
        if (left)
            {
            top = (i32)b.y;
            }
        for (i32 i = 0; i < f.count(); i = i + 1)
            {
            o.appendCString((u8*)"<text x=\"");
            UXDiagram.num(o, left ? (i32)b.x : (i32)b.x + (i32)b.w / 2);
            o.appendCString((u8*)"\" y=\"");
            UXDiagram.num(o, top + i * f.lineHeight + (f.size * 9) / 10);
            o.appendCString((u8*)"\" font-size=\"");
            UXDiagram.num(o, f.size);
            o.appendCString(left ? (u8*)"\"" : (u8*)"\" text-anchor=\"middle\"");
            o.appendCString((u8*)" fill=\"");
            UXDiagram.colour(o, s.textColour);
            o.appendCString((u8*)"\">");
            UXDiagram.escaped(o, f.line(i));
            o.appendCString((u8*)"</text>");
            }
        }
    void connectorSVG(String* o, UXDiagramConnector* c)
        {
        if (c.points.n < 4)
            {
            return;
            }
        o.appendCString((u8*)"<g id=\"");
        UXDiagram.escaped(o, c.ident);
        o.appendCString((u8*)"\">");
        UXGraphInts* p = self.trimmedRoute(c);
        if (c.route == UX_DIAGRAM_CURVED && p.n >= 8)
            {
            o.appendCString((u8*)"<path d=\"M");
            UXDiagram.num(o, p.get(0));
            o.appendCString((u8*)",");
            UXDiagram.num(o, p.get(1));
            for (i32 k = 1; k + 2 < p.n / 2; k = k + 3)
                {
                o.appendCString((u8*)" C");
                for (i32 j = 0; j < 3; j = j + 1)
                    {
                    if (j > 0)
                        {
                        o.appendCString((u8*)" ");
                        }
                    UXDiagram.num(o, p.get((k + j) * 2));
                    o.appendCString((u8*)",");
                    UXDiagram.num(o, p.get((k + j) * 2 + 1));
                    }
                }
            o.appendCString((u8*)"\"");
            }
        else
            {
            o.appendCString((u8*)"<polyline points=\"");
            UXDiagram.pts(o, p);
            o.appendCString((u8*)"\"");
            }
        UXDiagram.paint(o, UX_DIAGRAM_NONE, c.stroke, c.strokeWidth, c.dashOn, c.dashOff);
        o.appendCString((u8*)"/>");
        self.headSVG(o, c, true);
        self.headSVG(o, c, false);
        if (c.label.byteLength() > (u32)0)
            {
            i32 lx = 0;
            i32 ly = 0;
            self.labelOrigin(c, &lx, &ly);
            o.appendCString((u8*)"<text x=\"");
            UXDiagram.num(o, lx);
            o.appendCString((u8*)"\" y=\"");
            UXDiagram.num(o, ly + (c.fontSize * 9) / 10);
            o.appendCString((u8*)"\" font-size=\"");
            UXDiagram.num(o, c.fontSize);
            o.appendCString((u8*)"\" fill=\"");
            UXDiagram.colour(o, c.textColour);
            o.appendCString((u8*)"\">");
            UXDiagram.escaped(o, c.label);
            o.appendCString((u8*)"</text>");
            }
        o.appendCString((u8*)"</g>\n");
        }
    void headSVG(String* o, UXDiagramConnector* c, bool atStart)
        {
        i32 kind = atStart ? c.headStart : c.headEnd;
        UXGraphInts* h = self.headOf(c, atStart);
        if (h.n == 0)
            {
            return;
            }
        if (kind == UX_DIAGRAM_HEAD_CIRCLE)
            {
            o.appendCString((u8*)"<circle cx=\"");
            UXDiagram.num(o, h.get(0));
            o.appendCString((u8*)"\" cy=\"");
            UXDiagram.num(o, h.get(1));
            o.appendCString((u8*)"\" r=\"");
            UXDiagram.num(o, h.get(2));
            o.appendCString((u8*)"\" fill=\"");
            UXDiagram.colour(o, c.stroke);
            o.appendCString((u8*)"\"/>");
            return;
            }
        if (kind == UX_DIAGRAM_HEAD_OPEN)
            {
            o.appendCString((u8*)"<polyline points=\"");
            UXDiagram.pts(o, h);
            o.appendCString((u8*)"\" fill=\"none\" stroke=\"");
            UXDiagram.colour(o, c.stroke);
            o.appendCString((u8*)"\" stroke-width=\"");
            UXDiagram.num(o, c.strokeWidth);
            o.appendCString((u8*)"\"/>");
            return;
            }
        o.appendCString((u8*)"<polygon points=\"");
        UXDiagram.pts(o, h);
        o.appendCString((u8*)"\" fill=\"");
        UXDiagram.colour(o, c.stroke);
        o.appendCString((u8*)"\"/>");
        }

    // ---- outlines and heads, shared by the view and the SVG ----------------------------------------
    static i32 radiusOf(UXDiagramShape* s)
        {
        i32 r = 8;
        r = r < s.w / 4 ? r : s.w / 4;
        return r < s.h / 4 ? r : s.h / 4;
        }
    // A polygon shape's corners (rectangle, diamond, parallelogram, note, frame, text); empty for the
    // curved ones (ellipse, rounded, cylinder), which the view draws as paths.
    static UXGraphInts* outline(UXDiagramShape* s)
        {
        UXGraphInts* p = new UXGraphInts();
        i32 x = s.x;
        i32 y = s.y;
        i32 w = s.w;
        i32 h = s.h;
        if (s.kind == UX_DIAGRAM_DIAMOND)
            {
            p.add(x + w / 2); p.add(y);
            p.add(x + w); p.add(y + h / 2);
            p.add(x + w / 2); p.add(y + h);
            p.add(x); p.add(y + h / 2);
            }
        else if (s.kind == UX_DIAGRAM_PARALLELOGRAM)
            {
            i32 k = UXDiagram.skewOf(w, h);
            p.add(x + k); p.add(y);
            p.add(x + w); p.add(y);
            p.add(x + w - k); p.add(y + h);
            p.add(x); p.add(y + h);
            }
        else if (s.kind == UX_DIAGRAM_NOTE)
            {
            i32 f = UXDiagram.foldOf(s);
            p.add(x); p.add(y);
            p.add(x + w - f); p.add(y);
            p.add(x + w); p.add(y + f);
            p.add(x + w); p.add(y + h);
            p.add(x); p.add(y + h);
            }
        else if (s.kind == UX_DIAGRAM_RECT || s.kind == UX_DIAGRAM_FRAME || s.kind == UX_DIAGRAM_TEXT)
            {
            p.add(x); p.add(y);
            p.add(x + w); p.add(y);
            p.add(x + w); p.add(y + h);
            p.add(x); p.add(y + h);
            }
        return p;
        }
    static i32 foldOf(UXDiagramShape* s)
        {
        i32 f = 10;
        f = f < s.w / 3 ? f : s.w / 3;
        return f < s.h / 3 ? f : s.h / 3;
        }
    static UXGraphInts* noteFold(UXDiagramShape* s)
        {
        i32 f = UXDiagram.foldOf(s);
        UXGraphInts* p = new UXGraphInts();
        p.add(s.x + s.w - f); p.add(s.y);
        p.add(s.x + s.w - f); p.add(s.y + f);
        p.add(s.x + s.w); p.add(s.y + f);
        return p;
        }
    // A frame's label tab: a pentagon at the top left, wide enough for its words.
    UXGraphInts* frameTab(UXDiagramShape* s)
        {
        i32 tw = self.textWidth(s.text.cString(), s.fontSize) + s.padding * 2;
        i32 th = UXDiagram.lineHeightFor(s.fontSize) + s.padding;
        UXGraphInts* p = new UXGraphInts();
        p.add(s.x); p.add(s.y);
        p.add(s.x + tw + 6); p.add(s.y);
        p.add(s.x + tw + 6); p.add(s.y + th - 6);
        p.add(s.x + tw); p.add(s.y + th);
        p.add(s.x); p.add(s.y + th);
        return p;
        }
    // A connector's head at one end, from its route's last (or first) leg.
    UXGraphInts* headOf(UXDiagramConnector* c, bool atStart)
        {
        i32 kind = atStart ? c.headStart : c.headEnd;
        UXGraphInts* p = c.points;
        i32 n = p.n / 2;
        if (kind == UX_DIAGRAM_HEAD_NONE || n < 2)
            {
            return new UXGraphInts();
            }
        i32 len = UXDiagram.headLength(c.strokeWidth);
        if (atStart)
            {
            return UXDiagram.arrowHead(kind, p.get(0), p.get(1), p.get(2), p.get(3), len);
            }
        return UXDiagram.arrowHead(kind, p.get(n * 2 - 2), p.get(n * 2 - 1), p.get(n * 2 - 4), p.get(n * 2 - 3), len);
        }
    // The route with its ends pulled back under its heads, so a line does not show through a filled one.
    UXGraphInts* trimmedRoute(UXDiagramConnector* c)
        {
        UXGraphInts* p = new UXGraphInts();
        for (i32 k = 0; k < c.points.n; k = k + 1)
            {
            p.add(c.points.get(k));
            }
        i32 n = p.n / 2;
        if (n < 2)
            {
            return p;
            }
        i32 len = UXDiagram.headLength(c.strokeWidth);
        UXDiagram.pullBack(p, 0, 1, UXDiagram.headBack(c.headStart, len));
        UXDiagram.pullBack(p, n - 1, n - 2, UXDiagram.headBack(c.headEnd, len));
        return p;
        }
    static void pullBack(UXGraphInts* p, i32 end, i32 toward, i32 by)
        {
        if (by <= 0)
            {
            return;
            }
        double ex = (double)p.get(end * 2);
        double ey = (double)p.get(end * 2 + 1);
        double dx = (double)p.get(toward * 2) - ex;
        double dy = (double)p.get(toward * 2 + 1) - ey;
        double d = Math.sqrt(dx * dx + dy * dy);
        if (d < 0.5)
            {
            return;
            }
        double t = (double)by / d;
        if (t > 1.0)
            {
            t = 1.0;
            }
        p.set(end * 2, UXDiagram.roundD(ex + dx * t));
        p.set(end * 2 + 1, UXDiagram.roundD(ey + dy * t));
        }
    // Words for a screen reader: a shape's text (empty for a shape with none: a bar, a decoration,
    // which is not read; an id is the app's, not words), a connector's "A to B" (and its label).
    String* accessibilityWords(i32 hitKind, i32 i)
        {
        if (hitKind == UX_DIAGRAM_HIT_SHAPE)
            {
            return self.shapeAt(i).text;
            }
        UXDiagramConnector* c = self.connectorAt(i);
        String* a = self.nameOf(c.from);
        String* b = self.nameOf(c.to);
        String* w = a.appending(String.withCString((u8*)" to ")).appending(b);
        if (c.label.byteLength() > (u32)0)
            {
            w = w.appending(String.withCString((u8*)", ")).appending(c.label);
            }
        return w;
        }
    String* nameOf(String* shapeId)
        {
        UXDiagramShape* s = self.shape(shapeId.cString());
        if (s == (UXDiagramShape*)0)
            {
            return shapeId;
            }
        return s.text.byteLength() > (u32)0 ? s.text : s.ident;
        }
    }
