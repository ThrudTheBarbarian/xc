// test_win32_vector_aa.xc — sub-pixel fills and strokes antialias on Win32 through GDI+, read back
// as pixels.  A disc, a segment and a native-stroked diagonal drawn through UXPainter must have
// partially covered edge pixels (neither ink nor background), while their middles stay solid ink.
// Wine's built-in gdiplus does not antialias, so there the geometry is checked and the antialias
// checks are reported as skipped; on real Windows (UX_WIN_HOST) they are required.
// Build+run: sh run_win32_vector_aa.sh.
#import <Stdio.xc>
#import "UXWin32Driver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXGeometry.xc"
#import "UXGraphics.xc"
#import "UXPainter.xc"
#import "UXShapePath.xc"

class Board : UXView
    {
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        g.fillRectRGB(self.bounds(), (i32)255, (i32)255, (i32)255);
        // A 20px disc centred on a half-pixel: the top and left edges cross pixels part way.
        UXPainter.fillEllipseFx(g, 30.5, 30.5, 10.0, 10.0, (i32)0, (i32)0, (i32)0, (i32)255);
        // A 3px horizontal line at a fractional y: the rows above and below are partly covered.
        UXPainter.fillSegmentFx(g, 55.0, 20.25, 85.0, 20.25, 3.0, (i32)0, (i32)0, (i32)0, (i32)255);
        // A native-stroked 3px diagonal with a fractional width.
        UXShapePath* p = new UXShapePath();
        p.moveTo((i16)55, (i16)45);
        p.lineTo((i16)85, (i16)60);
        p.setStartCap((i32)UXCAP_NONE);
        p.setEndCap((i32)UXCAP_NONE);
        UXPainter.strokePath(g, p, 3.0, UXPainter.rgb((i32)0, (i32)0, (i32)0));
        }
    }

i32 gFails = 0;
pointer gDc;
i32 lum(i32 x, i32 y)
    {
    u32 c = GetPixel(gDc, x, y);
    i32 r = (i32)(c & (u32)255);
    i32 g = (i32)((c >> (u32)8) & (u32)255);
    i32 b = (i32)((c >> (u32)16) & (u32)255);
    return (r + g + b) / (i32)3;
    }
void ck(u8* what, bool ok, i32 v)
    {
    Stdio.printf("  %s %s (%d)\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what, v);
    if (!ok)
        {
        gFails = gFails + (i32)1;
        }
    }
bool isWine(void)
    {
    pointer m = LoadLibraryA((u8*)"ntdll.dll");
    return m != (pointer)0 && GetProcAddress(m, (u8*)"wine_get_version") != (pointer)0;
    }

class Delegate : Object<UXApplicationDelegate>
    {
    i32 applicationDidStart(UXApplication* app)
        {
        Board* board = new Board();
        UXWindow* win = new UXWindow();
        win.open((u8*)"Vector", UXGeom.make((i16)40, (i16)40, (i16)140, (i16)90), board);
        app.addWindow(win);
        win.displayAll();
        pointer hw = gW32Hwnds[win.handle];
        UpdateWindow(hw);
        gDc = GetDC(hw);
        bool wine = isWine();
        ck("GDI+ is loaded for Win32 vectors", gGdipUp != (i32)0, gGdipUp);
        ck("disc centre is ink", lum((i32)30, (i32)30) <= (i32)20, lum((i32)30, (i32)30));
        ck("outside the disc is background", lum((i32)30, (i32)15) >= (i32)245, lum((i32)30, (i32)15));
        ck("line interior is ink", lum((i32)70, (i32)20) <= (i32)20, lum((i32)70, (i32)20));
        ck("below the line is background", lum((i32)70, (i32)24) >= (i32)245, lum((i32)70, (i32)24));
        ck("stroke interior is ink", lum((i32)70, (i32)52) <= (i32)60, lum((i32)70, (i32)52));
        if (wine)
            {
            Stdio.printf("  note Wine's gdiplus does not antialias; edge checks skipped\n");
            }
        else
            {
            i32 de = lum((i32)30, (i32)20);
            ck("disc edge has a partial pixel", de > (i32)20 && de < (i32)235, de);
            i32 le = lum((i32)70, (i32)18);
            ck("line edge has a partial pixel", le > (i32)20 && le < (i32)235, le);
            bool anyPartial = false;
            for (i32 y = (i32)45; y < (i32)60; y = y + (i32)1)
                {
                i32 v = lum((i32)69, y);
                if (v > (i32)20 && v < (i32)235)
                    {
                    anyPartial = true;
                    }
                }
            ck("stroked diagonal has an antialiased edge pixel", anyPartial, anyPartial ? (i32)1 : (i32)0);
            }
        ReleaseDC(hw, gDc);
        if (gFails == (i32)0)
            {
            Stdio.printf("PASS: UXPainter discs, segments and strokes on Win32\n");
            }
        else
            {
            Stdio.printf("FAIL: %d\n", gFails);
            }
        app.stop();
        return (i32)0;
        }
    }

void main(void)
    {
    gDriver = new UXWin32Driver();
    UXApplication* app = new UXApplication();
    app.setDelegate(new Delegate());
    app.run();
    }
