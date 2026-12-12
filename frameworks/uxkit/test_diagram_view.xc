// test_diagram_view.xc — UXDiagramView in a real window: what it draws (read back through
// UXWindow.snapshot at points that must be a shape's fill, a connector's stroke, the background, or
// words), the same with -D DG_APPKIT, DG_WIN32, DG_GTK or DG_WEB (run_*_diagram.sh); then zoom, pan,
// hits, a click, a double-click and a secondary click to the delegate, keys, the accessibility
// items, and the exports (PNG decoded back, SVG, and PDF where the backend prints HTML).
//
// Points, not a whole reference image: the backends antialias edges and set words in their own
// fonts, so a picture is compared where it must be one colour (well inside a fill, on a 3 px line),
// within a tolerance, and words are counted as dark pixels where they must be.
#import <Stdio.xc>
#if DG_APPKIT
#import "UXAppKitDriver.xc"
extern i32 ux_ak_test_pdf_text(u8* path, u8* out, i32 cap);
#endif
#if DG_WIN32
#import "UXWin32Driver.xc"
#endif
#if DG_GTK
#import "UXGtkDriver.xc"
extern void ux_gtk_pump();
void ux_gtk_wait_allocated(i32 handle);
#endif
#if DG_WEB
#import "UXWebDriver.xc"
#endif
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXPng.xc"
#import "UXDiagramView.xc"
#import "UXRsc.xc"

u8* getenv(u8* name);
i32 gFails;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
bool has(String* s, u8* part)
    {
    u8* h = s.cString();
    i32 n = 0;
    while (part[n] != (u8)0)
        {
        n = n + 1;
        }
    for (i32 i = 0; h[i] != (u8)0; i = i + 1)
        {
        i32 k = 0;
        while (k < n && h[i + k] == part[k])
            {
            k = k + 1;
            }
        if (k == n)
            {
            return true;
            }
        }
    return false;
    }
bool hasC(u8* h, u8* part)
    {
    return has(String.withCString(h), part);
    }

class Hears : Object<UXDiagramViewDelegate>
    {
    i32 selections;
    i32 doubles;
    i32 menus;
    String* last;
    void diagramSelectionChanged(UXDiagramView* v, String* ident)
        {
        selections = selections + 1;
        last = ident;
        }
    void diagramDoubleClicked(UXDiagramView* v, String* ident)
        {
        doubles = doubles + 1;
        last = ident;
        }
    void diagramContextMenu(UXDiagramView* v, String* ident, i32 x, i32 y)
        {
        menus = menus + 1;
        last = ident;
        }
    }

UXWindow* gWin;
UXDiagramView* gView;
Hears* gHears;

void settle(void)
    {
    gWin.tree.finalise();
    gWin.displayAll();
#if DG_GTK
    ux_gtk_wait_allocated(gWin.handle);
    for (i32 i = 0; i < 10; i = i + 1)
        {
        ux_gtk_pump();
        }
#endif
    gWin.displayAll();
    }
// The colour at (x, y) in the view (view coordinates), as 0xRRGGBB.
u32 at(UXImage* im, i32 x, i32 y)
    {
    UXRect a = gView.absoluteFrame();
    return im.pixelRaw((i32)a.x + x, (i32)a.y + y) & (u32)$FFFFFF;
    }
bool near(u32 got, i32 want, i32 tol)
    {
    i32 dr = (i32)((got >> (u32)16) & (u32)255) - ((want >> 16) & 255);
    i32 dg = (i32)((got >> (u32)8) & (u32)255) - ((want >> 8) & 255);
    i32 db = (i32)(got & (u32)255) - (want & 255);
    return dr <= tol && dr >= -tol && dg <= tol && dg >= -tol && db <= tol && db >= -tol;
    }
i32 darkIn(UXImage* im, i32 x, i32 y, i32 w, i32 h)
    {
    i32 n = 0;
    for (i32 yy = y; yy < y + h; yy = yy + 1)
        {
        for (i32 xx = x; xx < x + w; xx = xx + 1)
            {
            u32 p = at(im, xx, yy);
            i32 lum = (i32)((p >> (u32)16) & (u32)255) + (i32)((p >> (u32)8) & (u32)255) + (i32)(p & (u32)255);
            if (lum < 240)
                {
                n = n + 1;
                }
            }
        }
    return n;
    }
UXEvent* press(i32 vx, i32 vy, u8 kind)
    {
    UXRect a = gView.absoluteFrame();
    UXEvent* e = new UXEvent();
    e.kind = kind;
    e.x = (i16)((i32)a.x + vx);
    e.y = (i16)((i32)a.y + vy);
    e.handle = gWin.handle;
    return e;
    }

void checks(void)
    {
    gHears = new Hears();
    UXView* content = new UXView();
    gWin = new UXWindow();
    gWin.open((u8*)"Diagram", UXGeom.make((i16)60, (i16)60, (i16)460, (i16)360), content);
    gApp.addWindow(gWin);
    gView = new UXDiagramView();
    content.addSubview(gView, UXGeom.make((i16)10, (i16)10, (i16)420, (i16)320));
    gView.delegate = (UXDiagramViewDelegate*)gHears;
    UXDiagram* d = new UXDiagram();
    UXDiagramShape* kiln = d.addShape((u8*)"kiln", UX_DIAGRAM_RECT, 20, 20, 140, 70, (u8*)"Kiln");
    kiln.fill = $D03030;
    kiln.textColour = $000000;
    UXDiagramShape* silo = d.addShape((u8*)"silo", UX_DIAGRAM_ELLIPSE, 240, 20, 140, 70, (u8*)"Silo");
    silo.fill = $3050D0;
    UXDiagramShape* gate = d.addShape((u8*)"gate", UX_DIAGRAM_DIAMOND, 240, 180, 140, 90, (u8*)"");
    gate.fill = $30A050;
    UXDiagramConnector* c = d.addConnector((u8*)"feed", (u8*)"kiln", (u8*)"silo");
    d.connectStraight(c);
    c.stroke = $202020;
    c.strokeWidth = 3;
    c.headEnd = UX_DIAGRAM_HEAD_FILLED;
    UXDiagramConnector* low = d.addConnector((u8*)"drop", (u8*)"", (u8*)"");
    low.points.add(30); low.points.add(250); low.points.add(200); low.points.add(250);
    low.stroke = $E08000;
    low.strokeWidth = 3;
    low.headEnd = UX_DIAGRAM_HEAD_NONE;
    gView.setDiagram(d);
    settle();

    // ---- what it draws -------------------------------------------------------------------------
    UXImage* im = gWin.snapshot((UXRect*)0);
    ck(im != (UXImage*)0, "the window snapshots");
    if (im == (UXImage*)0)
        {
        return;
        }
    Stdio.printf("  (kiln fill %06x, silo fill %06x, gate %06x, line %06x, background %06x)\n", at(im, 30, 30), at(im, 270, 55), at(im, 310, 225), at(im, 115, 250), at(im, 210, 150));
    ck(near(at(im, 30, 30), $D03030, 40) && near(at(im, 150, 80), $D03030, 40), "a rectangle's fill, inside its corners");
    ck(near(at(im, 270, 55), $3050D0, 40) && !near(at(im, 243, 23), $3050D0, 40), "an ellipse's fill inside it (beside its words), not at its box's corner");
    ck(near(at(im, 310, 225), $30A050, 40) && !near(at(im, 245, 185), $30A050, 40), "a diamond's fill at its middle, not at its box's corner");
    ck(near(at(im, 115, 250), $E08000, 50), "a 3 px line drawn along its route");
    ck(near(at(im, 210, 150), $FFFFFF, 10), "the background where nothing is");
    ck(darkIn(im, 60, 40, 60, 30) > 15, "the shape's words are drawn in it");
    // the arrowhead: filled up to the tip, on the ellipse's left point
    ck(!near(at(im, 236, 55), $FFFFFF, 60), "the connector's filled head reaches the ellipse");

    // ---- zoom, pan, mapping --------------------------------------------------------------------
    ck(gView.toViewX(50) == 50 && gView.toDiagramY(25) == 25, "at 1:1 with no pan, view and diagram agree");
    gView.zoomAt(2000, 0, 0);
    ck(gView.toViewX(50) == 100 && gView.toDiagramX(100) == 50, "zoom 2x at the origin: twice as far");
    settle();
    UXImage* z = gWin.snapshot((UXRect*)0);
    ck(z != (UXImage*)0 && near(at(z, 290, 150), $D03030, 40), "...and drawn twice as large (the kiln reaches 290, 150)");
    i32 before = gView.toDiagramX(200);
    gView.zoomAt(3000, 200, 100);
    ck(gView.toDiagramX(200) == before, "zooming keeps the point under the pointer still");
    gView.zoomToFit();
    UXRect b = d.bounds();
    ck(gView.toViewX((i32)b.x) >= 0 && gView.toViewX((i32)b.x + (i32)b.w) <= 420 && gView.toViewY((i32)b.y + (i32)b.h) <= 320 && gView.zoom <= 1000,
       "zoom to fit: all of it in the view, never above 1:1");
    gView.setZoom(1000);
    gView.panX = 0;
    gView.panY = 0;
    gView.panBy(40, 0);
    ck(gView.toDiagramX(0) == 40, "pan: the view moves over the diagram");
    gView.panBy(-40, 0);

    // ---- hits, clicks, keys --------------------------------------------------------------------
    i32 i = -1;
    ck(gView.hitAt(310, 55, &i) == UX_DIAGRAM_HIT_SHAPE && i == 1, "a hit in the view finds the shape under it");
    gView.mouseDown(press(310, 55, (u8)UXEventMouseDown));
    gView.mouseUp(press(310, 55, (u8)UXEventMouseUp));
    ck(gHears.selections == 1 && gHears.last != (String*)0 && gHears.last.equals(String.withCString((u8*)"silo")), "a click selects the shape and tells the delegate its id");
    gView.mouseDown(press(310, 55, (u8)UXEventMouseDown));
    gView.mouseUp(press(310, 55, (u8)UXEventMouseUp));
    ck(gHears.doubles == 1, "a second click on it at once: a double-click to the delegate");
    gView.mouseDown(press(115, 251, (u8)UXEventMouseDown));
    ck(gView.selectedId() != (String*)0 && gView.selectedId().equals(String.withCString((u8*)"drop")), "a click on a line selects the connector");
    gView.rightMouseDown(press(80, 50, (u8)UXEventRightMouseDown));
    ck(gHears.menus == 1 && gHears.last.equals(String.withCString((u8*)"kiln")), "a secondary click: selects, and the delegate's context menu with the id");
    gView.mouseDown(press(210, 150, (u8)UXEventMouseDown));
    ck(gView.selectedId() == (String*)0, "a click on empty space: nothing selected");
    gView.mouseDragged(press(180, 150, (u8)UXEventMouseDragged));
    ck(gView.panX == 30, "...and a drag from there pans");
    gView.mouseUp(press(180, 150, (u8)UXEventMouseUp));
    gView.panX = 0;
    UXEvent* k = new UXEvent();
    k.kind = (u8)UXEventKeyDown;
    k.key = (u16)43;
    gView.keyDown(k);
    ck(gView.zoom == 1250, "+ zooms in by a quarter");
    k.key = (u16)48;
    gView.keyDown(k);
    ck(gView.zoom <= 1000, "0 fits it");

    // ---- accessibility ---------------------------------------------------------------------------
    Array* items = new Array();
    gView.accessibilityItems(items);
    bool saysKiln = false;
    bool saysLink = false;
    for (u32 j = (u32)0; j < items.count(); j = j + (u32)1)
        {
        UXAccItem* it = (UXAccItem*)items.get(j);
        saysKiln = saysKiln || hasC(it.label, (u8*)"Kiln");
        saysLink = saysLink || hasC(it.label, (u8*)"Kiln to Silo");
        }
    ck(items.count() == (u32)3 && saysKiln && saysLink, "accessibility: each worded shape an element, a connector read as \"Kiln to Silo\"");

    ck((UXDiagramView* ?)UXRsc.make((u8*)"UXDiagramView") != (UXDiagramView*)0, "rsc: a form can place a UXDiagramView");

    // ---- export ----------------------------------------------------------------------------------
    gView.setZoom(1000);
    gView.panX = 0;
    gView.panY = 0;
    settle();
    Data* png = gView.toPNG();
    UXImage* back = png != (Data*)0 ? UXPng.decode(png.bytes(), (i32)png.length()) : (UXImage*)0;
    ck(back != (UXImage*)0 && back.w == 420 && back.h == 320 && near(back.pixelRaw(30, 30) & (u32)$FFFFFF, $D03030, 40),
       "PNG: the view as drawn, decoded back the same size and colours");
    String* svg = gView.toSVG();
    ck(has(svg, (u8*)">Kiln</text>") && has(svg, (u8*)">Silo</text>") && has(svg, (u8*)"<g id=\"feed\">"), "SVG: the words as text, every element under its id");
#if DG_WEB
    Stdio.printf("  (PDF: none on the web; the browser's own print dialog saves PDFs)\n");
#else
    u8* dir = getenv((u8*)"UX_PRINT_DIR");
    u8* path = UXStr.append(dir != (u8*)0 ? dir : (u8*)"/tmp", (u8*)"/uxdiagram.pdf");
    bool pdf = gView.toPDF(path);
    Stdio.printf("  (PDF through this backend's HTML printing: %s)\n", pdf ? (u8*)"made" : (u8*)"not available");
#if DG_APPKIT
    u8 txt[1024];
    i32 pages = ux_ak_test_pdf_text(path, &txt[0], (i32)1024);
    ck(pdf && pages >= 1 && hasC(&txt[0], (u8*)"Kiln") && hasC(&txt[0], (u8*)"Silo"), "PDF: one page, the words as text");
#endif
#endif
    }

void verdict(void)
    {
    Stdio.printf(gFails == 0 ? "PASS: UXDiagramView -- drawn, zoomed, panned, hit, clicked, read out, exported\n" : "FAIL: %d check(s)\n", gFails);
    }

class Delegate : Object<UXApplicationDelegate>
    {
    i32 applicationDidStart(UXApplication* app)
        {
        checks();
        verdict();
        app.stop();
        return 0;
        }
    }
void main(void)
    {
    gFails = 0;
#if DG_APPKIT
    UXAppKitDriver* d = new UXAppKitDriver();
    d.setInteractive(false);
#endif
#if DG_WIN32
    UXWin32Driver* d = new UXWin32Driver();
#endif
#if DG_GTK
    UXGtkDriver* d = new UXGtkDriver();
#endif
#if DG_WEB
    UXWebDriver* d = new UXWebDriver();
#endif
    gDriver = d;
    UXApplication* app = new UXApplication();
#if DG_APPKIT
    d.attachApp(app);
#else
    app.setDriver((UXViewDriver*)d);
#endif
    gApp = app;
    app.setDelegate(new Delegate());
    app.run();
    }
