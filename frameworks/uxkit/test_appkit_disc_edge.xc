// test_appkit_disc_edge.xc: a small filled disc is round, not a polygon (AppKit, drawn into an image).
//
// A 20px disc built from Beziers (as UXDiagramView.ellipseInto builds one), and the same disc as a
// 40-point polygon in 1/16 px, are drawn black on white with UXPainter and rendered with renderAt.
// Along 120 rays from the centre the edge is found where the antialiased darkness crosses one half
// (bilinear between pixel centres), and its furthest distance from the true radius must be at most
// half a pixel.  Before sub-pixel fills, the flattened outline was rounded to whole pixels on its
// way to the backend and the disc came out as a visible dozen-sided shape.
#import <Stdio.xc>
#import <Math.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXPainter.xc"

i32 gFails;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + (i32)1;
        }
    }
void discInto(UXShapePath* p, i32 x, i32 y, i32 w, i32 h)
    {
    i32 rx = w / 2;
    i32 ry = h / 2;
    i32 cx = x + rx;
    i32 cy = y + ry;
    i32 kx = (rx * 552) / 1000;
    i32 ky = (ry * 552) / 1000;
    p.moveTo((i16)(cx + rx), (i16)cy);
    p.curveTo((i16)(cx + rx), (i16)(cy + ky), (i16)(cx + kx), (i16)(cy + ry), (i16)cx, (i16)(cy + ry));
    p.curveTo((i16)(cx - kx), (i16)(cy + ry), (i16)(cx - rx), (i16)(cy + ky), (i16)(cx - rx), (i16)cy);
    p.curveTo((i16)(cx - rx), (i16)(cy - ky), (i16)(cx - kx), (i16)(cy - ry), (i16)cx, (i16)(cy - ry));
    p.curveTo((i16)(cx + kx), (i16)(cy - ry), (i16)(cx + rx), (i16)(cy - ky), (i16)(cx + rx), (i16)cy);
    p.close();
    }
// A black disc, centre (20,20), radius 10, on white: from curves, or as a 40-gon in 1/16 px.
class Disc : UXView
    {
    bool polygon;
    bool exact;
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        g.fillRectRGB(self.bounds(), (i32)255, (i32)255, (i32)255);
        if (exact)
            {
            UXPainter.fillEllipseFx(g, 20.0, 20.0, 10.0, 10.0, (i32)0, (i32)0, (i32)0, (i32)255);
            }
        else if (polygon)
            {
            i32 gon[80];
            for (i32 k = (i32)0; k < (i32)40; k = k + (i32)1)
                {
                double t = 6.283185307179586 * (double)k / 40.0;
                gon[k * (i32)2] = (i32)((20.0 + 10.0 * Math.cos(t)) * 16.0 + 0.5);
                gon[k * (i32)2 + (i32)1] = (i32)((20.0 + 10.0 * Math.sin(t)) * 16.0 + 0.5);
                }
            UXPainter.fillPolygonFx(g, &gon[(i32)0], (i32)40, (i32)0, (i32)0, (i32)0, (i32)255);
            }
        else
            {
            UXShapePath* p = new UXShapePath();
            discInto(p, (i32)10, (i32)10, (i32)20, (i32)20);
            UXPainter.fillShapeRGB(g, p, (i32)0, (i32)0, (i32)0);
            }
        }
    }
// Darkness 0..1 of the pixel whose centre is (i+0.5, j+0.5); outside the picture is white.
double dark(UXImage* im, i32 i, i32 j)
    {
    if (i < (i32)0 || j < (i32)0 || i >= im.w || j >= im.h)
        {
        return 0.0;
        }
    u32 px = im.px[j * im.w + i];
    double r = (double)((px >> (u32)16) & (u32)255);
    return 1.0 - r / 255.0;
    }
// Bilinear darkness at a point, between pixel centres.
double darkAt(UXImage* im, double x, double y)
    {
    double fx = x - 0.5;
    double fy = y - 0.5;
    i32 i = (i32)Math.floor(fx);
    i32 j = (i32)Math.floor(fy);
    double tx = fx - (double)i;
    double ty = fy - (double)j;
    double a = dark(im, i, j) * (1.0 - tx) + dark(im, i + (i32)1, j) * tx;
    double b = dark(im, i, j + (i32)1) * (1.0 - tx) + dark(im, i + (i32)1, j + (i32)1) * tx;
    return a * (1.0 - ty) + b * ty;
    }
// The furthest the half-darkness edge sits from radius 10, over 120 rays from (20,20).
double edgeError(UXImage* im)
    {
    double worst = 0.0;
    for (i32 k = (i32)0; k < (i32)120; k = k + (i32)1)
        {
        double t = 6.283185307179586 * (double)k / 120.0;
        double c = Math.cos(t);
        double s = Math.sin(t);
        double edge = 0.0;
        double prev = darkAt(im, 20.0 + 6.0 * c, 20.0 + 6.0 * s);
        for (i32 q = (i32)1; q <= (i32)160; q = q + (i32)1)
            {
            double rr = 6.0 + (double)q * 0.05;
            double d = darkAt(im, 20.0 + rr * c, 20.0 + rr * s);
            if (prev >= 0.5 && d < 0.5)
                {
                edge = rr - 0.05 + 0.05 * (prev - 0.5) / (prev - d);
                break;
                }
            prev = d;
            }
        double e = edge - 10.0;
        e = e < 0.0 ? -e : e;
        worst = e > worst ? e : worst;
        }
    return worst;
    }

void main(void)
    {
    gFails = (i32)0;
    ux_ak_set_capture((i32)1);
    gDriver = new UXAppKitDriver();
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.setDriver(gDriver);
    app.running = true;
    gApp = app;
    Stdio.printf("-- a small filled disc is round (AppKit)\n");
    Disc* curves = new Disc();
    UXImage* a = curves.renderAt((i32)40, (i32)40);
    ck(a != (UXImage*)0 && a.w == (i32)40, "the curve-built disc renders at 40x40");
    if (a != (UXImage*)0)
        {
        double e = edgeError(a);
        Stdio.printf("     curve-built 20px disc: edge furthest %d/1000 px from the circle\n", (i16)(e * 1000.0));
        ck(e <= 0.5, "...its edge within half a pixel of the true circle all round");
        }
    Disc* gon = new Disc();
    gon.polygon = true;
    UXImage* b = gon.renderAt((i32)40, (i32)40);
    if (b != (UXImage*)0)
        {
        double e = edgeError(b);
        Stdio.printf("     40-point disc in 1/16 px: edge furthest %d/1000 px from the circle\n", (i16)(e * 1000.0));
        ck(e <= 0.5, "...a 40-point polygon disc too");
        }
    Disc* ex = new Disc();
    ex.exact = true;
    UXImage* c = ex.renderAt((i32)40, (i32)40);
    if (c != (UXImage*)0)
        {
        double e = edgeError(c);
        Stdio.printf("     fillEllipseFx 20px disc: edge furthest %d/1000 px from the circle\n", (i16)(e * 1000.0));
        ck(e <= 0.25, "...UXPainter.fillEllipseFx: within a quarter pixel");
        }
    Stdio.printf(gFails == (i32)0 ? "PASS: small filled discs are round\n" : "FAIL: %d check(s)\n", (i16)gFails);
    }
