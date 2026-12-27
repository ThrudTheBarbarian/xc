// UXGeometry.xc — value types.  Structs, not classes: copied, not retained.
//
// GEM's convention throughout: top-left origin, y grows DOWN, i32 pixels.  We do
// not "improve" on that — the AES stores exactly these in OBJECT.ob_x/y/w/h, and
// an impedance mismatch here would cost a conversion at every single call.

struct UXPoint
    {
    i32 x;
    i32 y;
    } struct UXSize
    {
    i32 w;
    i32 h;
    } struct UXRect
    {
    i32 x;
    i32 y;
    i32 w;
    i32 h;
    }

// The largest coordinate or size a view is given (its rectangle is i32): a quarter of the range, so
// the sum of two is still an i32.
#define UX_COORD_MAX 1073741823

    class UXGeom
    {
    // A coordinate worked out in a wider type, kept to UX_COORD_MAX rather than wrapped (a size a
    // message gives, multiplied out, can pass any range).
    static i32 coord(i64 v)
        {
        if (v > (i64)UX_COORD_MAX)
            {
            return (i32)UX_COORD_MAX;
            }
        if (v < (i64)-UX_COORD_MAX)
            {
            return (i32)-UX_COORD_MAX;
            }
        return (i32)v;
        }
    static UXRect make(i32 x, i32 y, i32 w, i32 h)
        {
        UXRect r;
        r.x = x;
        r.y = y;
        r.w = w;
        r.h = h;
        return r;
        }

    static UXRect zero(void)
        {
        return UXGeom.make((i32)0, (i32)0, (i32)0, (i32)0);
        }

    static bool isEmpty(UXRect r)
        {
        return r.w <= (i32)0 || r.h <= (i32)0;
        }

    static bool contains(UXRect r, i32 px, i32 py)
        {
        return px >= r.x && py >= r.y && px < r.x + r.w && py < r.y + r.h;
        }

    // The smallest rect containing both.  An empty operand is ignored — otherwise a
    // zero rect at the origin would drag every union back to (0,0).
    static UXRect unite(UXRect a, UXRect b)
        {
        if (UXGeom.isEmpty(a))
            {
            return b;
            }
        if (UXGeom.isEmpty(b))
            {
            return a;
            }
        i32 x0 = a.x < b.x ? a.x : b.x;
        i32 y0 = a.y < b.y ? a.y : b.y;
        i32 x1 = (a.x + a.w) > (b.x + b.w) ? (i32)(a.x + a.w) : (i32)(b.x + b.w);
        i32 y1 = (a.y + a.h) > (b.y + b.h) ? (i32)(a.y + a.h) : (i32)(b.y + b.h);
        return UXGeom.make(x0, y0, (i32)(x1 - x0), (i32)(y1 - y0));
        }

    static bool intersects(UXRect a, UXRect b)
        {
        if (a.x + a.w <= b.x || b.x + b.w <= a.x)
            {
            return false;
            }
        if (a.y + a.h <= b.y || b.y + b.h <= a.y)
            {
            return false;
            }
        return true;
        }

    static UXRect intersection(UXRect a, UXRect b)
        {
        i32 x0 = a.x > b.x ? a.x : b.x;
        i32 y0 = a.y > b.y ? a.y : b.y;
        i32 x1 = (a.x + a.w) < (b.x + b.w) ? (i32)(a.x + a.w) : (i32)(b.x + b.w);
        i32 y1 = (a.y + a.h) < (b.y + b.h) ? (i32)(a.y + a.h) : (i32)(b.y + b.h);
        if (x1 <= x0 || y1 <= y0)
            {
            return UXGeom.zero();
            }
        return UXGeom.make(x0, y0, (i32)(x1 - x0), (i32)(y1 - y0));
        }

    // The smallest rect covering both.  An empty rect is the identity, so damage
    // regions can start empty and just union into.
    static UXRect union2(UXRect a, UXRect b)
        {
        if (UXGeom.isEmpty(a))
            {
            return b;
            }
        if (UXGeom.isEmpty(b))
            {
            return a;
            }
        i32 x0 = a.x < b.x ? a.x : b.x;
        i32 y0 = a.y < b.y ? a.y : b.y;
        i32 x1 = (a.x + a.w) > (b.x + b.w) ? (i32)(a.x + a.w) : (i32)(b.x + b.w);
        i32 y1 = (a.y + a.h) > (b.y + b.h) ? (i32)(a.y + a.h) : (i32)(b.y + b.h);
        return UXGeom.make(x0, y0, (i32)(x1 - x0), (i32)(y1 - y0));
        }

    // Integer square root (floor), by Newton from a power-of-two seed.  Needed wherever a LENGTH is
    // wanted rather than a squared length — normalising a stroke direction so a cap or an arrowhead
    // can be placed at a known distance along it.  No floats: the toolkit's geometry is integer
    // throughout so every backend flattens and caps a curve to identical pixels.
    static i32 isqrt(i32 v)
        {
        if (v <= (i32)0)
            {
            return (i32)0;
            }
        i32 x = v;
        i32 y = (i32)1;
        // converges from above
        while (x > y)
            {
            x = (x + y) / (i32)2;
            y = v / x;
            }
        return x;
        }
    // Length of (dx,dy), rounded down.  The one place the toolkit needs a real distance.
    static i32 length(i32 dx, i32 dy)
        {
        return UXGeom.isqrt(dx * dx + dy * dy);
        }
    }
