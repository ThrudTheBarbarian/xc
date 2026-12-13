// test_render_at.xc — UXView.renderAt: a view drawn at a size into an image, independent of any window.
// Detached, hidden, half out of the window, and a document part scrolled out of sight all come out
// whole, and a shown view comes out as the window shows it.  One file for every backend: run by
// run_render_at.sh (AppKit, Win32, the web), run_gtk_linux.sh test_render_at, run_ios_render_at.sh and
// run_android_render_at.sh.
#import <Stdio.xc>
#if OS_windows
#import "UXWin32Driver.xc"
#elif OS_android
#import "UXAndroidDriver.xc"
extern void ux_and_set_entry(pointer fn);
extern void ux_and_shell_run(void);
extern void ux_and_quit(i32 rc);
#elif OS_ios
#import "UXIosDriver.xc"
extern void ux_ios_set_entry(pointer fn);
extern void ux_ios_shell_run(void);
extern void ux_ios_quit(i32 rc);
#elif ARCH_wasm32
#import "UXWebDriver.xc"
#elif OS_linux
#import "UXGtkDriver.xc"
#else
#import "UXAppKitDriver.xc"
#endif
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXDocView.xc"
#import "UXPng.xc"

i32 gFails;
bool gTextPixels = true; // whether this backend's window pixels show text (the node rig's do not)
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + (i32)1;
        }
    }
bool has(u8* s, u8* sub)
    {
    for (i32 i = (i32)0; s[i] != (u8)0; i = i + (i32)1)
        {
        i32 j = (i32)0;
        while (sub[j] != (u8)0 && s[i + j] == sub[j])
            {
            j = j + (i32)1;
            }
        if (sub[j] == (u8)0)
            {
            return true;
            }
        }
    return false;
    }

// a drawn view: red all over, a blue square at (5,5), black words at (24,6)
class Swatch : UXView
    {
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        g.fillRectRGB(self.bounds(), (i32)220, (i32)0, (i32)0);
        g.fillRectRGB(UXGeom.make((i16)5, (i16)5, (i16)10, (i16)10), (i32)0, (i32)0, (i32)220);
        g.drawTextRGBA((u8*)"Hi", (i16)24, (i16)6, (i32)0, (i32)0, (i32)0, (i32)255, (i32)14);
        }
    }
// a drawn child: yellow
class Chip : UXView
    {
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        g.fillRectRGB(self.bounds(), (i32)240, (i32)220, (i32)0);
        }
    }
// a part kind whose live view is a Swatch
class SwatchKind : Object<UXPartKind>
    {
    u8* partType(void)
        {
        return (u8*)"application/vnd.test.swatch";
        }
    u8* partName(void)
        {
        return (u8*)"Swatch";
        }
    UXView* makePartView(Data* source, bool editable)
        {
        return new Swatch();
        }
    }
class Store : Object<UXHTMLViewDelegate>
    {
    UXHTMLResource* htmlViewResource(UXHTMLView* v, u8* url)
        {
        UXHTMLResource* r = new UXHTMLResource();
        r.mimeType = (u8*)"application/vnd.test.swatch";
        r.bytes = Data.withBytes((u8*)"swatch", (u32)6);
        return r;
        }
    }

// a pixel's channels near what it should be
bool near(UXImage* im, i32 x, i32 y, i32 r, i32 g, i32 b)
    {
    if (im == (UXImage*)0 || x < (i32)0 || y < (i32)0 || x >= im.w || y >= im.h)
        {
        return false;
        }
    u32 p = im.px[y * im.w + x];
    i32 pr = (i32)((p >> (u32)16) & (u32)255);
    i32 pg = (i32)((p >> (u32)8) & (u32)255);
    i32 pb = (i32)(p & (u32)255);
    i32 dr = pr > r ? pr - r : r - pr;
    i32 dg = pg > g ? pg - g : g - pg;
    i32 db = pb > b ? pb - b : b - pb;
    return dr <= (i32)12 && dg <= (i32)12 && db <= (i32)12;
    }
// how many pixels in a box are dark (the words)
i32 darkIn(UXImage* im, i32 x0, i32 y0, i32 w, i32 h)
    {
    i32 n = (i32)0;
    for (i32 y = y0; y < y0 + h && y < im.h; y = y + (i32)1)
        {
        for (i32 x = x0; x < x0 + w && x < im.w; x = x + (i32)1)
            {
            u32 p = im.px[y * im.w + x];
            if (((p >> (u32)16) & (u32)255) < (u32)90 && ((p >> (u32)8) & (u32)255) < (u32)90 && (p & (u32)255) < (u32)90)
                {
                n = n + (i32)1;
                }
            }
        }
    return n;
    }
void says(u8* what, UXImage* im)
    {
    if (im == (UXImage*)0)
        {
        Stdio.printf("  (%s: no picture)\n", what);
        return;
        }
    Stdio.printf("  (%s: %dx%d, at 2,2 %x, at 8,8 %x, at 50,50 %x)\n", what, im.w, im.h, im.px[2 * im.w + 2], im.px[8 * im.w + 8],
                 im.w > (i32)50 && im.h > (i32)50 ? im.px[50 * im.w + 50] : (u32)0);
    }

void body(void)
    {
    gFails = (i32)0;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.setDriver(gDriver);
    app.running = true;
    gApp = app;
    UXParts.add((UXPartKind*)new SwatchKind());
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Render", UXGeom.make((i16)0, (i16)0, (i16)460, (i16)300), content);
    app.addWindow(win);

    Stdio.printf("-- shown: as the window shows it\n");
    Swatch* shown = new Swatch();
    content.addSubview(shown, UXGeom.make((i16)200, (i16)20, (i16)80, (i16)60));
    Chip* chip3 = new Chip();
    shown.addSubview(chip3, UXGeom.make((i16)40, (i16)40, (i16)20, (i16)20));
    win.tree.finalise();
    win.displayAll();
    UXImage* d = shown.renderAt((i32)80, (i32)60);
    UXImage* snap = UXImage.make((i32)80, (i32)60);
    UXRect af = shown.absoluteFrame();
    i32 got = gDriver.windowSnapshot(win.handle, (i32)af.x, (i32)af.y, (i32)80, (i32)60, snap.px);
    says((u8*)"rendered", d);
    says((u8*)"window", got != (i32)0 ? snap : (UXImage*)0);
    if (got != (i32)0)
        {
        bool alike = true;
        i32 xs[4];
        i32 ys[4];
        xs[0] = (i32)2; ys[0] = (i32)2; xs[1] = (i32)8; ys[1] = (i32)8; xs[2] = (i32)50; ys[2] = (i32)50; xs[3] = (i32)70; ys[3] = (i32)30;
        for (i32 k = (i32)0; k < (i32)4; k = k + (i32)1)
            {
            u32 p = snap.px[ys[k] * (i32)80 + xs[k]];
            if (!near(d, xs[k], ys[k], (i32)((p >> (u32)16) & (u32)255), (i32)((p >> (u32)8) & (u32)255), (i32)(p & (u32)255)))
                {
                alike = false;
                }
            }
        ck(alike, "a shown view's picture matches the window's pixels (fill, square, child)");
        gTextPixels = darkIn(snap, (i32)22, (i32)2, (i32)30, (i32)20) > (i32)5; // the rig under node draws no glyphs
        ck(!gTextPixels || darkIn(d, (i32)22, (i32)2, (i32)30, (i32)20) > (i32)5, "...its words too, where the window shows them");
        }
    else
        {
        Stdio.printf("  (no window snapshot here: the comparison is skipped)\n");
        }

    Stdio.printf("-- a view in no window\n");
    Swatch* loose = new Swatch();
    UXImage* a = loose.renderAt((i32)80, (i32)60);
    says((u8*)"detached", a);
    ck(a != (UXImage*)0 && a.w == (i32)80 && a.h == (i32)60, "renderAt(80, 60) on a view in no window: an 80x60 picture");
    ck(near(a, (i32)2, (i32)2, (i32)220, (i32)0, (i32)0) && near(a, (i32)8, (i32)8, (i32)0, (i32)0, (i32)220), "...its fill and its square");
    ck(loose.owner == (UXViewTree*)0, "...and it is in no tree after");

    Stdio.printf("-- a hidden view, with a drawn child\n");
    Swatch* hid = new Swatch();
    content.addSubview(hid, UXGeom.make((i16)10, (i16)10, (i16)80, (i16)60));
    Chip* chip = new Chip();
    hid.addSubview(chip, UXGeom.make((i16)40, (i16)40, (i16)20, (i16)20));
    hid.setHidden(true);
    win.tree.finalise();
    win.displayAll();
    UXImage* b = hid.renderAt((i32)80, (i32)60);
    says((u8*)"hidden", b);
    ck(near(b, (i32)2, (i32)2, (i32)220, (i32)0, (i32)0) && near(b, (i32)8, (i32)8, (i32)0, (i32)0, (i32)220), "a hidden view's picture: its fill and its square");
    ck(near(b, (i32)50, (i32)50, (i32)240, (i32)220, (i32)0), "...and its drawn child, where it sits");
    ck(!gTextPixels || darkIn(b, (i32)22, (i32)2, (i32)30, (i32)20) > (i32)5, "...and its words");
    ck(hid.isHidden(), "...and it stays hidden");
    UXImage* big = hid.renderAt((i32)120, (i32)90);
    ck(big != (UXImage*)0 && big.w == (i32)120 && near(big, (i32)110, (i32)80, (i32)220, (i32)0, (i32)0), "at another size: laid out at that size (its fill reaches 110,80)");
    ck((i32)hid.frame().w == (i32)80 && (i32)hid.frame().h == (i32)60, "...and its frame put back");

    Stdio.printf("-- half out of the window\n");
    Swatch* edge = new Swatch();
    content.addSubview(edge, UXGeom.make((i16)420, (i16)100, (i16)80, (i16)60)); // 40 of its 80 past the edge
    Chip* chip2 = new Chip();
    edge.addSubview(chip2, UXGeom.make((i16)40, (i16)40, (i16)20, (i16)20));
    win.tree.finalise();
    win.displayAll();
    UXImage* c = edge.renderAt((i32)80, (i32)60);
    says((u8*)"half out", c);
    ck(near(c, (i32)2, (i32)2, (i32)220, (i32)0, (i32)0) && near(c, (i32)50, (i32)50, (i32)240, (i32)220, (i32)0) && near(c, (i32)75, (i32)5, (i32)220, (i32)0, (i32)0),
       "a view half out of the window: whole, its far side too");

    Stdio.printf("-- a document part scrolled out of sight\n");
    UXDocView* dv = new UXDocView();
    content.addSubview(dv, UXGeom.make((i16)0, (i16)240, (i16)460, (i16)60)); // its part lands below the window
    dv.setDoc(UXDoc.fromHTML((u8*)"<p>Text above the part, then more.</p><p>Another line.</p><img src=\"cid:s.pic@x\" width=\"200\" height=\"100\" alt=\"Swatch\" data-e3-part=\"cid:s@x\" data-e3-type=\"application/vnd.test.swatch\">",
                             (UXHTMLViewDelegate*)new Store()), false);
    win.tree.finalise();
    win.displayAll();
    UXDoc* doc = dv.doc();
    u32 pi = (u32)0;
    for (u32 i = (u32)0; i < doc.count(); i = i + (u32)1)
        {
        if (doc.blockAt(i).part != (UXDocPart*)0)
            {
            pi = i;
            }
        }
    UXView* pv = dv.viewOfBlock(pi);
    UXRect pf = pv != (UXView*)0 ? pv.absoluteFrame() : UXGeom.make((i16)0, (i16)0, (i16)0, (i16)0);
    Stdio.printf("  (part block %d of %d, its view at %d,%d %dx%d; the window is 460x300)\n", (i32)pi, (i32)doc.count(), (i32)pf.x, (i32)pf.y, (i32)pf.w, (i32)pf.h);
    ck(pv != (UXView*)0 && (i32)pf.y + (i32)pf.h > (i32)300, "the part's view lies (at least partly) below the window");
    doc.preparePreviews();
    UXDocPart* part = doc.blockAt(pi).part;
    UXImage* pic = part != (UXDocPart*)0 && part.preview != (Data*)0 ? UXPng.decode(part.preview.bytes(), (i32)part.preview.length()) : (UXImage*)0;
    says((u8*)"preview", pic);
    ck(pic != (UXImage*)0 && near(pic, (i32)2, (i32)2, (i32)220, (i32)0, (i32)0) && near(pic, pic.w - (i32)3, pic.h - (i32)3, (i32)220, (i32)0, (i32)0),
       "preparePreviews with the part out of sight: the whole picture, corner to corner");

    Stdio.printf(gFails == (i32)0 ? "PASS: render at\n" : "FAIL: %d check(s)\n", gFails);
#if OS_android
    ux_and_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
#elif OS_ios
    ux_ios_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
#endif
    }

void main(void)
    {
#if OS_windows
    gDriver = new UXWin32Driver();
#elif OS_android
    gDriver = new UXAndroidDriver();
    ux_and_set_entry((pointer)&body);
    ux_and_shell_run();
    return;
#elif OS_ios
    gDriver = new UXIosDriver();
    ux_ios_set_entry((pointer)&body);
    ux_ios_shell_run();
    return;
#elif ARCH_wasm32
    gDriver = new UXWebDriver();
#elif OS_linux
    gDriver = new UXGtkDriver();
#else
    ux_ak_set_capture((i32)1);
    gDriver = new UXAppKitDriver();
#endif
    body();
    }
