// test_gtk_real.xc — the REAL neutral UXKit layer running native on GTK4
// (UXGtkDriver): the Linux-desktop backend's bring-up gate, sibling of
// test_ios_real.xc.  Same two proofs: the custom view painting through
// drawRect -> UXCairoGraphics (verified by the offscreen cairo readback),
// and a REAL GtkButton fired through its own "clicked" signal into the
// neutral action via fire-by-peer.  Plus the §10 memgate.  Runs wherever
// gtk_init succeeds (a GdkMacosDisplay here; X11/Wayland on Linux).
//
//   Build+run:  sh run_gtk_real.sh
#import <Stdio.xc>
#import "UXGtkDriver.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXControl.xc"
#import "UXGeometry.xc"
#import "UXGraphics.xc"
#import "UXShapePath.xc"
#import "UXPainter.xc"
#import "UXEvent.xc"

// The two rows the dash gate compares (see Canvas.drawRect): same call, same run, same phase.
#define DASH_YA 66
#define DASH_YB 78
// A third row, for the other half of the client's question: a run SHORTER than the stroke's width
// ([2,2] at width 6) — a dash still, on every backend whose dasher is a real stroker.
#define DASH_YC 72
// And a row for the ASCENT: cap-height glyphs and no descender, so the last inked row is the baseline
// the metric names (see main).
#define METRIC_Y 125

// The rig surface (libUXGtk.c), not part of the driver.
extern void ux_gtk_render(i32 handle);
extern i32 ux_gtk_pixel(i32 x, i32 y);
extern void ux_gtk_test_click(i32 handle, i32 node);

i32 gCanvasDrew;
i32 gViewClicked;
i32 gButtonFired;

class Canvas : UXView
    {
    void init(void)
        {
        super.init();
        }
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        g.fillRect(UXGeom.make((i32)10, (i32)10, (i32)50, (i32)30), (i32)8);
        g.drawText((u8*)"UXKit on GTK", (i32)14, (i32)46, (i32)1, (i32)0);
        // TWO subpaths and a dash run in ONE stroke call, at a known phase, so the cairo dasher can be
        // asked the same question the AppKit one was: does the phase restart at the move?  An 85-px
        // subpath with a 16-px run puts 85 % 16 = 5 px between the two rules, so they cannot agree.
        i32 pat[2];
        pat[0] = (i32)8;
        pat[1] = (i32)8;
        UXShapePath* dash = new UXShapePath();
        dash.moveTo((i32)10, (i32)DASH_YA);
        dash.lineTo((i32)95, (i32)DASH_YA);
        dash.moveTo((i32)10, (i32)DASH_YB);
        dash.lineTo((i32)95, (i32)DASH_YB);
        dash.setDash(&pat[0], (i32)2, (i32)0);
        UXPainter.strokePath(g, dash, (i32)6, UXPainter.rgb((i32)0, (i32)0, (i32)0));

        i32 fine[2];
        fine[0] = (i32)2;
        fine[1] = (i32)2;
        UXShapePath* shortDash = new UXShapePath();
        shortDash.moveTo((i32)10, (i32)DASH_YC);
        shortDash.lineTo((i32)95, (i32)DASH_YC);
        shortDash.setDash(&fine[0], (i32)2, (i32)0);
        UXPainter.strokePath(g, shortDash, (i32)6, UXPainter.rgb((i32)0, (i32)0, (i32)0));

        g.drawTextFontRGBA((u8*)"HHHH", (i32)10, (i32)METRIC_Y, (u8*)"", (i32)24,
                           (i32)UXWEIGHT_NORMAL, false, (i32)0, (i32)0, (i32)0, (i32)255);
        gCanvasDrew = gCanvasDrew + (i32)1;
        Stdio.printf("canvas.drawRect fill=10,10,50,30\n");
        }
    bool acceptsFirstResponder(void)
        {
        return true;
        }
    void mouseDown(UXEvent* e)
        {
        gViewClicked = gViewClicked + (i32)1;
        Stdio.printf("view-mouseDown=%d,%d\n", (i32)e.x, (i32)e.y);
        }
    }

    class Controller : Object
    {
    void onButton(UXControl* c)
        {
        gButtonFired = gButtonFired + (i32)1;
        Stdio.printf("button-fired (real clicked signal)\n");
        }
    }

    bool
    isGrey(i32 px)
    {
    i32 r = (px >> (i32)16) & (i32)255;
    i32 g = (px >> (i32)8) & (i32)255;
    i32 b = px & (i32)255;
    return r > (i32)150 && r < (i32)220 && g > (i32)150 && g < (i32)220 && b > (i32)150 && b < (i32)220;
    }

// Is this pixel part of the black dash?  Sampled mid-line and mid-run, so it is a decision and not an
// antialiased edge.
bool
inkPx(i32 px)
    {
    i32 r = (px >> (i32)16) & (i32)255;
    i32 g = (px >> (i32)8) & (i32)255;
    i32 b = px & (i32)255;
    return (r * (i32)30 + g * (i32)59 + b * (i32)11) / (i32)100 < (i32)128;
    }

void main(void)
    {
    gCanvasDrew = (i32)0;
    gViewClicked = (i32)0;
    gButtonFired = (i32)0;
    gDriver = new UXGtkDriver(); // the ONE GTK-aware line
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    if (!gDriver.boot(&sw, &sh))
        {
        Stdio.printf("SKIP: no display for gtk_init\n");
        return;
        }
    Stdio.printf("boot ok screen=%dx%d formFactor=%d\n", (i32)sw, (i32)sh, (i32)gDriver.formFactorClass());

    UXWindow* win = new UXWindow();
    Canvas* canvas = new Canvas();
    Controller* ctl = new Controller();
    UXButton* button = new UXButton();
    button.setTitle((u8*)"OK");
    button.setAction(&ctl.onButton);
    win.open((u8*)"UXKit on GTK", UXGeom.make((i32)80, (i32)80, (i32)220, (i32)170), canvas);
    canvas.addSubview(button, UXGeom.make((i32)8, (i32)90, (i32)80, (i32)32));
    win.displayAll(); // realizeTree: the REAL GtkButton

    ux_gtk_render((i32)1);
    i32 pCanvas = ux_gtk_pixel((i32)30, (i32)20);
    Stdio.printf("window=%d pixel canvas(30,20)=%d\n", (i32)gDriver.liveNativeCount(), pCanvas);

    UXEvent* ev = new UXEvent();
    ev.kind = (u8)UXEventMouseDown;
    ev.x = (i32)30;
    ev.y = (i32)20;
    win.dispatchMouse(ev);
    ux_gtk_test_click((i32)1, (i32)button.index); // the REAL clicked signal

    win.close();
    i32 after = gDriver.liveNativeCount();
    Stdio.printf("native-after-close=%d\n", (i32)after);

    // THE DASH.  Same stroke call, same run, same phase, two subpaths — so the second row must repeat
    // the first pixel for pixel if the phase restarts at the move, and cannot if cairo carries it on.
    bool dashOn = inkPx(ux_gtk_pixel((i32)14, (i32)DASH_YA));
    bool dashOff = inkPx(ux_gtk_pixel((i32)22, (i32)DASH_YA));
    i32 d = (i32)0;
    for (i32 x = (i32)10; x <= (i32)95; x = x + (i32)1)
        {
        if (inkPx(ux_gtk_pixel(x, (i32)DASH_YA)) != inkPx(ux_gtk_pixel(x, (i32)DASH_YB)))
            {
            d = d + (i32)1;
            }
        }
    Stdio.printf("dash a(14)=%d a(22)=%d  rows differ at %d px\n",
                 (i32)(dashOn ? (i32)1 : (i32)0), (i32)(dashOff ? (i32)1 : (i32)0), (i32)d);
    // The short run: [2,2] at width 6 must still alternate — a 4-px period over 30 px is about 15
    // flips, so ten is a floor that a solid line (0) or a one-off artefact cannot reach.
    i32 flips = (i32)0;
    i32 last = -(i32)1;
    for (i32 x = (i32)10; x <= (i32)40; x = x + (i32)1)
        {
        i32 cur = inkPx(ux_gtk_pixel(x, (i32)DASH_YC)) ? (i32)1 : (i32)0;
        if (last >= (i32)0 && cur != last)
            {
            flips = flips + (i32)1;
            }
        last = cur;
        }
    Stdio.printf("short run [2,2] at width 6: %d flips over 30 px\n", (i32)flips);
    bool dashOk = dashOn && !dashOff && d == (i32)0 && flips >= (i32)10;

    // THE TEXT METRICS: the measure at a numeric weight, and the face's ascent — the number a caller
    // with a canvas BASELINE converts into this seam's top-of-line y with.  Both go through this
    // backend's own font stack, so this is that backend answering, not a shared table.
    i32 mw400 = gDriver.textWidthWeight((u8*)"Hamburgefonstiv", (u8*)"", (i32)24, (i32)UXWEIGHT_NORMAL, false);
    i32 mw600 = gDriver.textWidthWeight((u8*)"Hamburgefonstiv", (u8*)"", (i32)24, (i32)UXWEIGHT_SEMIBOLD, false);
    i32 asc = gDriver.textAscent((u8*)"", (i32)24, (i32)UXWEIGHT_NORMAL, false);
    Stdio.printf("metrics width400=%d width600=%d ascent=%d\n", (i32)mw400, (i32)mw600, (i32)asc);
    // ...and the ascent is checked against pixels, not asserted: row METRIC_Y is cap-height glyphs
    // with no descender, so the last inked row IS the baseline the metric names.
    i32 firstInk = -(i32)1;
    i32 lastInk = -(i32)1;
    for (i32 y = METRIC_Y - (i32)4; y <= METRIC_Y + (i32)40; y = y + (i32)1)
        {
        for (i32 x = (i32)10; x <= (i32)80; x = x + (i32)1)
            {
            if (inkPx(ux_gtk_pixel(x, y)))
                {
                if (firstInk < (i32)0)
                    {
                    firstInk = y;
                    }
                lastInk = y;
                }
            }
        }
    Stdio.printf("ascent row ink y=%d..%d, baseline from the metric=%d\n",
                 (i32)firstInk, (i32)lastInk, (i32)(METRIC_Y + asc));
    bool metricsOk = mw400 > (i32)0 && mw600 >= mw400 && asc > (i32)8 && asc < (i32)40
                     && firstInk >= METRIC_Y && lastInk >= METRIC_Y + asc - (i32)2
                     && lastInk <= METRIC_Y + asc - (i32)1;

    bool pass = gCanvasDrew >= (i32)1 && isGrey(pCanvas) && gViewClicked >= (i32)1 && gButtonFired == (i32)1 && after == (i32)0 && dashOk && metricsOk;
    Stdio.printf(pass ? "PASS: the neutral UXKit layer runs native on GTK (paint+pixels+native action+memgate+dash+metrics)\n"
                      : "FAIL: 1\n");
    }
