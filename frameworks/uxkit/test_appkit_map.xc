// test_appkit_map.xc — UXMapView on AppKit (run_appkit_map.sh): the tiles and a pin drawn by the
// window (its snapshot), a drag pans, a tap reaches the delegate with the marker under it, the wheel
// with Command and + zoom about the pointer, a pinch zooms, the arrow keys pan, a double-click zooms
// in, and a screen reader gets the centre and zoom and the marker by its label.
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXMapView.xc"
void ux_ak_set_capture(i32 on);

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
u32 colourOf(i32 z, i32 x, i32 y)
    {
    i32 r = ((x * (i32)97 + z * (i32)31) % (i32)200) + (i32)40;
    i32 g = ((y * (i32)61 + z * (i32)17) % (i32)200) + (i32)40;
    i32 b = (((x + y) * (i32)43 + z * (i32)7) % (i32)200) + (i32)40;
    return (u32)$FF000000 | ((u32)r << (u32)16) | ((u32)g << (u32)8) | (u32)b;
    }
class Solid : Object<UXMapTileSource>
    {
    UXImage* mapTileImage(UXMap* m, i32 z, i32 x, i32 y)
        {
        UXImage* im = UXImage.make((i32)256, (i32)256);
        u32 c = colourOf(z, x, y);
        for (i32 i = (i32)0; i < (i32)256 * (i32)256; i = i + (i32)1)
            {
            im.px[i] = c;
            }
        return im;
        }
    }
class Hears : Object<UXMapViewDelegate>
    {
    i32 taps;
    i32 moves;
    u8* lastId;
    void mapTapped(UXMapView* v, u8* ident, double lat, double lon)
        {
        taps = taps + (i32)1;
        lastId = ident;
        }
    void mapMoved(UXMapView* v)
        {
        moves = moves + (i32)1;
        }
    }
// a channel within 6 of what it should be (a window's colour handling may round)
bool like(u32 p, u32 want)
    {
    for (u32 s = (u32)0; s < (u32)24; s = s + (u32)8)
        {
        i32 a = (i32)((p >> s) & (u32)255);
        i32 b = (i32)((want >> s) & (u32)255);
        if (a - b > (i32)6 || b - a > (i32)6)
            {
            return false;
            }
        }
    return true;
    }
UXEvent* ev(i32 x, i32 y)
    {
    UXEvent* e = new UXEvent();
    e.x = (i16)x;
    e.y = (i16)y;
    return e;
    }

void main(void)
    {
    ux_ak_set_capture((i32)1);
    UXAppKitDriver* d = new UXAppKitDriver();
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    d.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)d);
    gApp = app;
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Map", UXGeom.make((i16)40, (i16)40, (i16)532, (i16)532), content);
    app.addWindow(win);
    UXMapView* mv = new UXMapView();
    content.addSubview(mv, UXGeom.make((i16)10, (i16)10, (i16)512, (i16)512));
    Hears* h = new Hears();
    mv.delegate = (UXMapViewDelegate*)h;
    mv.map.source = (UXMapTileSource*)new Solid();
    mv.map.setCenter(0.0, 0.0, 1.0);
    mv.map.addMarker((u8*)"null", 0.0, 0.0, (u8*)"Null Island");
    win.tree.finalise();
    win.displayAll();
    gDriver.windowInvalidate(win.handle);
    UXImage* img = win.snapshot((UXRect*)0);
    ck(img != (UXImage*)0 && like(img.pixelRaw((i32)110, (i32)110), colourOf((i32)1, (i32)0, (i32)0))
       && like(img.pixelRaw((i32)420, (i32)420), colourOf((i32)1, (i32)1, (i32)1)),
       "the window draws the tiles, each in its place");
    ck(img != (UXImage*)0 && like(img.pixelRaw((i32)266, (i32)243), (u32)$FFD23228), "...and the pin over them");
    // a tap on the pin's head (window 266,249 is the view's 256,239)
    mv.mouseDown(ev((i32)266, (i32)243));
    mv.mouseUp(ev((i32)266, (i32)243));
    ck(h.taps == (i32)1 && UXMap.same(h.lastId, (u8*)"null"), "a tap on the pin reaches the delegate with its id");
    // a drag: 40 to the right, 20 down
    i32 moves = h.moves;
    mv.mouseDown(ev((i32)100, (i32)100));
    mv.mouseDragged(ev((i32)120, (i32)110));
    mv.mouseDragged(ev((i32)140, (i32)120));
    mv.mouseUp(ev((i32)140, (i32)120));
    double px = 0.0;
    double py = 0.0;
    mv.map.pointFor(0.0, 0.0, &px, &py);
    ck(near(px, 296.0, 1e-6) && near(py, 276.0, 1e-6) && h.moves > moves && h.taps == (i32)1,
       "a drag pans the map by the pointer's movement, and is not a tap");
    // Command and the wheel zoom about the pointer
    double lat = 0.0;
    double lon = 0.0;
    mv.map.coordinateAt(200.0, 150.0, &lat, &lon);
    UXEvent* w = ev((i32)210, (i32)160);
    w.modifiers = (u16)UX_MOD_CMD;
    w.b = (i32)-400; // up a notch's worth: in
    mv.scrollWheel(w);
    mv.map.pointFor(lat, lon, &px, &py);
    ck(near(mv.map.zoomLevel(), 2.0, 1e-9) && near(px, 200.0, 1e-6) && near(py, 150.0, 1e-6),
       "Command and the wheel zoom about the pointer");
    UXEvent* k = new UXEvent();
    k.key = (u16)'+';
    mv.keyDown(k);
    ck(near(mv.map.zoomLevel(), 3.0, 1e-9), "+ zooms in a level");
    UXEvent* p = ev((i32)266, (i32)266);
    p.a = (i32)-500; // pinch to half the scale
    mv.magnify(p);
    ck(near(mv.map.zoomLevel(), 2.0, 1e-9), "a pinch zooms by its scale (half: a level out)");
    double cx = mv.map.cx;
    UXEvent* left = new UXEvent();
    left.key = (u16)UX_KEY_LEFT;
    mv.keyDown(left);
    ck(mv.map.cx < cx && near((cx - mv.map.cx) * mv.map.scale(), (double)UX_MAP_KEY_STEP, 1e-6),
       "the left arrow moves the view west by its step");
    // a double-click zooms in a level about it
    double z0 = mv.map.zoomLevel();
    mv.mouseDown(ev((i32)300, (i32)300));
    mv.mouseUp(ev((i32)300, (i32)300));
    mv.mouseDown(ev((i32)301, (i32)300));
    ck(near(mv.map.zoomLevel(), z0 + 1.0, 1e-9), "a double-click zooms in a level");
    u8* value = mv.accValue;
    Stdio.printf("  (value: %s)\n", value);
    ck(value != (u8*)0 && UXMap.same(value, mv.map.describe()), "a screen reader gets the centre and zoom as the value");
    mv.map.setCenter(0.0, 0.0, 1.0);
    Array* items = new Array();
    mv.accessibilityItems(items);
    UXAccItem* it = items.count() == (u32)1 ? (UXAccItem* ?)items.get((u32)0) : (UXAccItem*)0;
    ck(it != (UXAccItem*)0 && UXMap.same(it.label, (u8*)"Null Island"), "...and the marker by its label");
    Stdio.printf(gFails == (i32)0 ? "PASS: map view (AppKit)\n" : "FAIL: %d check(s)\n", gFails);
    }
