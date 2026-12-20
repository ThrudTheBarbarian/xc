// UXGdiPlus.xc — antialiased vector fill and stroke for the Win32 backend, through GDI+.
//
// GDI's own Polygon/FillRect/geometric pen are hard-pixel: it has no antialiasing and no sub-pixel
// polygon fill.  GDI+ (gdiplus.dll, present on every Windows since XP and under Wine) is a vector
// rasteriser with antialiasing and fractional widths, so UXPainter's sub-pixel fills and native
// strokes go through it where it is available.  It is loaded by name at run time, like wgl and the
// gdi32 alpha-blend entry points, so a build does not depend on an import that older systems lack.
#import "UXWin32.h.xc"
#import "UXGraphics.xc"
#import "UXGeometry.xc"

// Function pointers resolved from gdiplus.dll.
pointer gGdipDll;
i32 gGdipTried;
i32 gGdipUp;
pointer gGdipToken;
pointer gGdipStartup;
pointer gGdipCreateFromHDC;
pointer gGdipDeleteGraphics;
pointer gGdipSetSmoothingMode;
pointer gGdipSetPixelOffsetMode;
pointer gGdipCreatePath;
pointer gGdipDeletePath;
pointer gGdipClosePathFigure;
pointer gGdipAddPathLine;
pointer gGdipAddPathBezier;
pointer gGdipAddPathPolygon;
pointer gGdipCreateSolidFill;
pointer gGdipDeleteBrush;
pointer gGdipFillPath;
pointer gGdipCreatePen1;
pointer gGdipDeletePen;
pointer gGdipSetPenStartCap;
pointer gGdipSetPenEndCap;
pointer gGdipSetPenLineJoin;
pointer gGdipDrawPath;

struct GdipStartupInput
    {
    u32 version;
    pointer callback;
    i32 noThread;
    i32 noCodecs;
    }

struct GdipPointF
    {
    float x;
    float y;
    }

typedef i32 GdipStartupFn(pointer* token, pointer input, pointer output);
typedef i32 GdipCreateFromHDCFn(pointer hdc, pointer* g);
typedef i32 GdipObjFn(pointer obj);
typedef i32 GdipSetModeFn(pointer g, i32 mode);
typedef i32 GdipCreatePathFn(i32 fillMode, pointer* path);
typedef i32 GdipCloseFigureFn(pointer path);
typedef i32 GdipAddPathLineFn(pointer path, float x1, float y1, float x2, float y2);
typedef i32 GdipAddPathBezierFn(pointer path, float x1, float y1, float x2, float y2,
                                float x3, float y3, float x4, float y4);
typedef i32 GdipAddPathPolygonFn(pointer path, pointer points, i32 count);
typedef i32 GdipCreateSolidFillFn(u32 argb, pointer* brush);
typedef i32 GdipFillPathFn(pointer g, pointer brush, pointer path);
typedef i32 GdipCreatePen1Fn(u32 argb, float width, i32 unit, pointer* pen);
typedef i32 GdipSetPenCapFn(pointer pen, i32 cap);
typedef i32 GdipSetPenJoinFn(pointer pen, i32 join);
typedef i32 GdipDrawPathFn(pointer g, pointer pen, pointer path);

// Resolve the flat GDI+ entry points once.  The function names are exported by gdiplus.dll itself
// (the C++ wrapper is in gdiplus.lib); GetProcAddress needs them by name.
bool gdipEnsure(void)
    {
    if (gGdipTried != (i32)0)
        {
        return gGdipUp != (i32)0;
        }
    gGdipTried = (i32)1;
    gGdipDll = LoadLibraryA((u8*)"gdiplus.dll");
    if (gGdipDll == (pointer)0)
        {
        return false;
        }
    gGdipStartup = GetProcAddress(gGdipDll, (u8*)"GdiplusStartup");
    gGdipCreateFromHDC = GetProcAddress(gGdipDll, (u8*)"GdipCreateFromHDC");
    gGdipDeleteGraphics = GetProcAddress(gGdipDll, (u8*)"GdipDeleteGraphics");
    gGdipSetSmoothingMode = GetProcAddress(gGdipDll, (u8*)"GdipSetSmoothingMode");
    gGdipSetPixelOffsetMode = GetProcAddress(gGdipDll, (u8*)"GdipSetPixelOffsetMode");
    gGdipCreatePath = GetProcAddress(gGdipDll, (u8*)"GdipCreatePath");
    gGdipDeletePath = GetProcAddress(gGdipDll, (u8*)"GdipDeletePath");
    gGdipClosePathFigure = GetProcAddress(gGdipDll, (u8*)"GdipClosePathFigure");
    gGdipAddPathLine = GetProcAddress(gGdipDll, (u8*)"GdipAddPathLine");
    gGdipAddPathBezier = GetProcAddress(gGdipDll, (u8*)"GdipAddPathBezier");
    gGdipAddPathPolygon = GetProcAddress(gGdipDll, (u8*)"GdipAddPathPolygon");
    gGdipCreateSolidFill = GetProcAddress(gGdipDll, (u8*)"GdipCreateSolidFill");
    gGdipDeleteBrush = GetProcAddress(gGdipDll, (u8*)"GdipDeleteBrush");
    gGdipFillPath = GetProcAddress(gGdipDll, (u8*)"GdipFillPath");
    gGdipCreatePen1 = GetProcAddress(gGdipDll, (u8*)"GdipCreatePen1");
    gGdipDeletePen = GetProcAddress(gGdipDll, (u8*)"GdipDeletePen");
    gGdipSetPenStartCap = GetProcAddress(gGdipDll, (u8*)"GdipSetPenStartCap");
    gGdipSetPenEndCap = GetProcAddress(gGdipDll, (u8*)"GdipSetPenEndCap");
    gGdipSetPenLineJoin = GetProcAddress(gGdipDll, (u8*)"GdipSetPenLineJoin");
    gGdipDrawPath = GetProcAddress(gGdipDll, (u8*)"GdipDrawPath");
    if (gGdipStartup == (pointer)0 || gGdipCreateFromHDC == (pointer)0
        || gGdipDeleteGraphics == (pointer)0 || gGdipSetSmoothingMode == (pointer)0
        || gGdipCreatePath == (pointer)0 || gGdipDeletePath == (pointer)0
        || gGdipClosePathFigure == (pointer)0 || gGdipAddPathLine == (pointer)0
        || gGdipAddPathBezier == (pointer)0 || gGdipAddPathPolygon == (pointer)0
        || gGdipCreateSolidFill == (pointer)0 || gGdipDeleteBrush == (pointer)0
        || gGdipFillPath == (pointer)0 || gGdipCreatePen1 == (pointer)0
        || gGdipDeletePen == (pointer)0 || gGdipSetPenStartCap == (pointer)0
        || gGdipSetPenEndCap == (pointer)0 || gGdipSetPenLineJoin == (pointer)0
        || gGdipDrawPath == (pointer)0)
        {
        return false;
        }
    GdipStartupInput si;
    si.version = (u32)1;
    si.callback = (pointer)0;
    si.noThread = (i32)0;
    si.noCodecs = (i32)0;
    pointer tok = (pointer)0;
    GdipStartupFn* st = (GdipStartupFn*)gGdipStartup;
    if (st(&tok, (pointer)&si, (pointer)0) != (i32)0)
        {
        return false;
        }
    gGdipToken = tok;
    gGdipUp = (i32)1;
    return true;
    }

// One GDI+ Graphics over `hdc`, with antialiasing and half-pixel centring (the convention the
// other backends use).  Returns null when GDI+ is not usable.
pointer gdipBegin(pointer hdc)
    {
    if (hdc == (pointer)0 || !gdipEnsure())
        {
        return (pointer)0;
        }
    pointer g = (pointer)0;
    GdipCreateFromHDCFn* mk = (GdipCreateFromHDCFn*)gGdipCreateFromHDC;
    if (mk(hdc, &g) != (i32)0 || g == (pointer)0)
        {
        return (pointer)0;
        }
    GdipSetModeFn* sm = (GdipSetModeFn*)gGdipSetSmoothingMode;
    sm(g, (i32)4); // SmoothingModeAntiAlias
    if (gGdipSetPixelOffsetMode != (pointer)0)
        {
        GdipSetModeFn* po = (GdipSetModeFn*)gGdipSetPixelOffsetMode;
        po(g, (i32)4); // PixelOffsetModeHalf
        }
    return g;
    }

void gdipEnd(pointer g)
    {
    GdipObjFn* del = (GdipObjFn*)gGdipDeleteGraphics;
    del(g);
    }

u32 gdipArgb(i32 r, i32 g, i32 b, i32 a)
    {
    return ((u32)(a & (i32)255) << (u32)24) | ((u32)(r & (i32)255) << (u32)16)
         | ((u32)(g & (i32)255) << (u32)8) | (u32)(b & (i32)255);
    }

// A filled polygon whose vertices are 1/16 px (UX_FX).  Returns false if GDI+ is unavailable or
// the shape could not be built, so the caller can fall back to whole-pixel GDI.
bool gdipFillPolygonFx(pointer hdc, i32* xy, i32 n, i32 ox, i32 oy,
                       i32 r, i32 g, i32 b, i32 a)
    {
    if (n < (i32)3)
        {
        return true;
        }
    pointer gr = gdipBegin(hdc);
    if (gr == (pointer)0)
        {
        return false;
        }
    pointer path = (pointer)0;
    GdipCreatePathFn* cp = (GdipCreatePathFn*)gGdipCreatePath;
    if (cp((i32)0, &path) != (i32)0 || path == (pointer)0)
        {
        gdipEnd(gr);
        return false;
        }
    GdipPointF* pts = (GdipPointF*)malloc((u32)n * (u32)sizeof(GdipPointF));
    if (pts == (GdipPointF*)0)
        {
        GdipObjFn* dp = (GdipObjFn*)gGdipDeletePath;
        dp(path);
        gdipEnd(gr);
        return false;
        }
    for (i32 i = (i32)0; i < n; i = i + (i32)1)
        {
        pts[i].x = (float)xy[i * (i32)2] / (float)16.0 + (float)ox;
        pts[i].y = (float)xy[i * (i32)2 + (i32)1] / (float)16.0 + (float)oy;
        }
    GdipAddPathPolygonFn* ap = (GdipAddPathPolygonFn*)gGdipAddPathPolygon;
    ap(path, (pointer)pts, n);
    free((pointer)pts);
    pointer br = (pointer)0;
    GdipCreateSolidFillFn* cf = (GdipCreateSolidFillFn*)gGdipCreateSolidFill;
    if (cf(gdipArgb(r, g, b, a), &br) != (i32)0 || br == (pointer)0)
        {
        GdipObjFn* dp = (GdipObjFn*)gGdipDeletePath;
        dp(path);
        gdipEnd(gr);
        return false;
        }
    GdipFillPathFn* fp = (GdipFillPathFn*)gGdipFillPath;
    fp(gr, br, path);
    GdipObjFn* db = (GdipObjFn*)gGdipDeleteBrush;
    db(br);
    GdipObjFn* dp = (GdipObjFn*)gGdipDeletePath;
    dp(path);
    gdipEnd(gr);
    return true;
    }

// Map a UXCAP_* to a GDI+ LineCap: NONE=flat, ROUND=round, SQUARE=square.
i32 gdipCap(i32 cap)
    {
    if (cap == (i32)1)
        {
        return (i32)2;
        }
    if (cap == (i32)2)
        {
        return (i32)1;
        }
    return (i32)0;
    }

// Map a UXJOIN_* to a GDI+ LineJoin: MITER=miter, ROUND=round, BEVEL=bevel.
i32 gdipJoin(i32 join)
    {
    if (join == (i32)1)
        {
        return (i32)2;
        }
    if (join == (i32)2)
        {
        return (i32)1;
        }
    return (i32)0;
    }

// Stroke an op run through GDI+.  Each MOVE starts a fresh GDI+ path, so subpaths cap at their own
// ends exactly as they do on the other native strokers.  Returns false if GDI+ is unavailable, in
// which case the caller draws with the old GDI geometric pen.
bool gdipStrokeOps(pointer hdc, i32* ops, i32 n, double width, i32 startCap, i32 endCap,
                   i32 join, u32 argb, i32 ox, i32 oy)
    {
    if (n <= (i32)0)
        {
        return true;
        }
    pointer gr = gdipBegin(hdc);
    if (gr == (pointer)0)
        {
        return false;
        }
    pointer pen = (pointer)0;
    GdipCreatePen1Fn* cp = (GdipCreatePen1Fn*)gGdipCreatePen1;
    if (cp(argb, (float)(width > 0.0 ? width : 1.0), (i32)2, &pen) != (i32)0 || pen == (pointer)0)
        {
        gdipEnd(gr);
        return false;
        }
    GdipSetPenCapFn* sc = (GdipSetPenCapFn*)gGdipSetPenStartCap;
    GdipSetPenCapFn* ec = (GdipSetPenCapFn*)gGdipSetPenEndCap;
    GdipSetPenJoinFn* jn = (GdipSetPenJoinFn*)gGdipSetPenLineJoin;
    sc(pen, gdipCap(startCap));
    ec(pen, gdipCap(endCap));
    jn(pen, gdipJoin(join));

    GdipCreatePathFn* mkPath = (GdipCreatePathFn*)gGdipCreatePath;
    GdipAddPathLineFn* addLine = (GdipAddPathLineFn*)gGdipAddPathLine;
    GdipAddPathBezierFn* addBez = (GdipAddPathBezierFn*)gGdipAddPathBezier;
    GdipCloseFigureFn* closeFig = (GdipCloseFigureFn*)gGdipClosePathFigure;
    GdipDrawPathFn* drawPath = (GdipDrawPathFn*)gGdipDrawPath;
    GdipObjFn* delPath = (GdipObjFn*)gGdipDeletePath;

    pointer path = (pointer)0;
    float cx = (float)0.0;
    float cy = (float)0.0;
    i32 i = (i32)0;
    while (i < n)
        {
        i32 op = ops[i];
        i = i + (i32)1;
        if (op == (i32)UXSTROKE_MOVE)
            {
            if (path != (pointer)0)
                {
                drawPath(gr, pen, path);
                delPath(path);
                path = (pointer)0;
                }
            if (i + (i32)2 > n)
                {
                break;
                }
            cx = (float)(ox + ops[i]);
            cy = (float)(oy + ops[i + (i32)1]);
            i = i + (i32)2;
            }
        else if (op == (i32)UXSTROKE_LINE)
            {
            if (i + (i32)2 > n)
                {
                break;
                }
            float ex = (float)(ox + ops[i]);
            float ey = (float)(oy + ops[i + (i32)1]);
            i = i + (i32)2;
            if (path == (pointer)0)
                {
                if (mkPath((i32)0, &path) != (i32)0 || path == (pointer)0)
                    {
                    path = (pointer)0;
                    break;
                    }
                }
            addLine(path, cx, cy, ex, ey);
            cx = ex;
            cy = ey;
            }
        else if (op == (i32)UXSTROKE_CURVE)
            {
            if (i + (i32)6 > n)
                {
                break;
                }
            float x1 = (float)(ox + ops[i]);
            float y1 = (float)(oy + ops[i + (i32)1]);
            float x2 = (float)(ox + ops[i + (i32)2]);
            float y2 = (float)(oy + ops[i + (i32)3]);
            float ex = (float)(ox + ops[i + (i32)4]);
            float ey = (float)(oy + ops[i + (i32)5]);
            i = i + (i32)6;
            if (path == (pointer)0)
                {
                if (mkPath((i32)0, &path) != (i32)0 || path == (pointer)0)
                    {
                    path = (pointer)0;
                    break;
                    }
                }
            addBez(path, cx, cy, x1, y1, x2, y2, ex, ey);
            cx = ex;
            cy = ey;
            }
        else if (op == (i32)UXSTROKE_CLOSE)
            {
            if (path != (pointer)0)
                {
                closeFig(path);
                drawPath(gr, pen, path);
                delPath(path);
                path = (pointer)0;
                }
            }
        else
            {
            break;
            }
        }
    if (path != (pointer)0)
        {
        drawPath(gr, pen, path);
        delPath(path);
        }
    GdipObjFn* dp = (GdipObjFn*)gGdipDeletePen;
    dp(pen);
    gdipEnd(gr);
    return true;
    }
