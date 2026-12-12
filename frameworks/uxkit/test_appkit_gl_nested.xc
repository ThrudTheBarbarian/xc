// test_appkit_gl_nested.xc — a GL view drawn where its box is, inside a container that draws on a
// surface of its own (run_appkit_gl_nested.sh).  A UXModelView inserted as a UXDocView part, and one
// at an offset in a plain window: each window's snapshot shows the view's background exactly inside
// its box's corners and the model at its centre, with GL drawing it and with the software picture.
#import <Stdio.xc>
#import "UXPlatform.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXDocView.xc"
#import "UXModelView.xc"
#import "UXScrollView.xc"

#define BG 0xFFE02020 // the model view's background: a red no other pixel here has

i32 gFails;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + (i32)1;
        }
    }

class ModelKind : Object<UXPartKind>
    {
    u8* partType(void)
        {
        return (u8*)"model/stl";
        }
    u8* partName(void)
        {
        return (u8*)"Model";
        }
    UXView* makePartView(Data* source, bool editable)
        {
        UXModelView* mv = new UXModelView();
        mv.setBackgroundColour((u32)BG);
        mv.setMesh(UXMesh.box(0.0, 0.0, 0.0, 40.0, 12.5, 8.0, (u8*)"bracket.stl"));
        return mv;
        }
    i32 partHeight(Data* source, i32 width)
        {
        return width * (i32)2 / (i32)3;
        }
    }

// a drawn view: a blue strip, to see how far the drawn content moves when the document scrolls
class Strip : UXView
    {
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        g.fillRectRGB(self.bounds(), (i32)20, (i32)40, (i32)230);
        }
    }
bool isBlue(u32 p)
    {
    return (i32)(p & (u32)255) > (i32)180 && (i32)((p >> (u32)16) & (u32)255) < (i32)80;
    }
// the last row, down column x, where the strip is (its bottom edge: its top is clipped once scrolled)
i32 stripBottom(UXWindow* win, i32 x)
    {
    UXImage* img = win.snapshot((UXRect*)0);
    i32 last = (i32)-1;
    for (i32 yy = (i32)0; img != (UXImage*)0 && yy < img.h; yy = yy + (i32)1)
        {
        if (isBlue(img.pixelRaw(x, yy)))
            {
            last = yy;
            }
        }
    return last;
    }
bool isBg(u32 p)
    {
    i32 r = (i32)((p >> (u32)16) & (u32)255);
    i32 g = (i32)((p >> (u32)8) & (u32)255);
    i32 b = (i32)(p & (u32)255);
    return r > (i32)180 && g < (i32)80 && b < (i32)80;
    }

// the view's box in its window's snapshot: its background just inside each corner, and not at its
// centre (the model is there)
void checkBox(UXWindow* win, UXView* v, i32 scrolled, u8* what)
    {
    UXImage* img = win.snapshot((UXRect*)0);
    UXRect f = v.absoluteFrame();
    // where the platform's own scroll view owns the offset, the toolkit's frames do not move with it
    if (gDriver.scrollsNatively())
        {
        f.y = (i16)((i32)f.y - scrolled);
        }
    i32 x0 = (i32)f.x + (i32)3;
    i32 y0 = (i32)f.y + (i32)3;
    i32 x1 = (i32)f.x + (i32)f.w - (i32)4;
    i32 y1 = (i32)f.y + (i32)f.h - (i32)4;
    if (img == (UXImage*)0)
        {
        ck(false, what);
        return;
        }
    u32 tl = img.pixelRaw(x0, y0);
    u32 tr = img.pixelRaw(x1, y0);
    u32 bl = img.pixelRaw(x0, y1);
    u32 br = img.pixelRaw(x1, y1);
    u32 mid = img.pixelRaw((i32)f.x + (i32)f.w / (i32)2, (i32)f.y + (i32)f.h / (i32)2);
    // and just outside the box, above-left: not the background
    u32 out = (i32)f.x > (i32)4 && (i32)f.y > (i32)4 ? img.pixelRaw((i32)f.x - (i32)3, (i32)f.y - (i32)3) : (u32)0;
    Stdio.printf("  (%s: box %d,%d %dx%d in a %dx%d snapshot; corners %08x %08x %08x %08x, centre %08x, outside %08x)\n", what,
                 (i32)f.x, (i32)f.y, (i32)f.w, (i32)f.h, img.w, img.h, tl, tr, bl, br, mid, out);
    ck(isBg(tl) && isBg(tr) && isBg(bl) && isBg(br) && !isBg(mid) && !isBg(out), what);
    }

// Scrolled: the picture's bottom edge exactly on the moved box's bottom, its bottom corners the
// background, the model at its centre.  (Its top edge is not checked: the text block above it is a
// native text view, which in a capture-mode run does not follow the native scroll and covers it.)
void checkScrolled(UXWindow* win, UXView* v, i32 scrolled, u8* what)
    {
    UXImage* img = win.snapshot((UXRect*)0);
    UXRect f = v.absoluteFrame();
    if (gDriver.scrollsNatively())
        {
        f.y = (i16)((i32)f.y - scrolled);
        }
    i32 x0 = (i32)f.x + (i32)3;
    i32 x1 = (i32)f.x + (i32)f.w - (i32)4;
    i32 yb = (i32)f.y + (i32)f.h - (i32)1;
    if (img == (UXImage*)0)
        {
        ck(false, what);
        return;
        }
    i32 last = (i32)-1;
    for (i32 yy = (i32)0; yy < img.h; yy = yy + (i32)1)
        {
        if (isBg(img.pixelRaw(x0, yy)))
            {
            last = yy;
            }
        }
    u32 bl = img.pixelRaw(x0, yb - (i32)3);
    u32 br = img.pixelRaw(x1, yb - (i32)3);
    u32 mid = img.pixelRaw((i32)f.x + (i32)f.w / (i32)2, (i32)f.y + (i32)f.h / (i32)2);
    Stdio.printf("  (%s: box %d,%d %dx%d; its background's last row %d (the box's %d); bottom corners %08x %08x, centre %08x)\n", what,
                 (i32)f.x, (i32)f.y, (i32)f.w, (i32)f.h, last, yb, bl, br, mid);
    ck(last >= yb - (i32)1 && last <= yb + (i32)1 && isBg(bl) && isBg(br) && !isBg(mid), what);
    }

UXApplication* gApp5;
UXWindow* gDocWin;
UXWindow* gPlainWin;
UXDocView* gDv;
UXWindow* gScrollWin;
UXScrollView* gSv;
UXDocView* gDv2;
UXModelView* gPlain;
i32 gTurn;
void finish(void);
UXModelView* partOf(UXDocView* dv)
    {
    for (u32 i = (u32)0; i < dv.doc().count(); i = i + (u32)1)
        {
        UXModelView* mv = (UXModelView* ?)dv.viewOfBlock(i);
        if (mv != (UXModelView*)0)
            {
            return mv;
            }
        }
    return (UXModelView*)0;
    }
UXModelView* partView(void)
    {
    return partOf(gDv);
    }
void turn(void)
    {
    if (gTurn >= (i32)100)
        {
        return;
        }
    gTurn = gTurn + (i32)1;
    UXModelView* mv = partView();
    UXModelView* mv2 = partOf(gDv2);
    bool gl = mv != (UXModelView*)0 && mv.drawsWithGL() && mv2 != (UXModelView*)0 && mv2.drawsWithGL();
    if (gTurn == (i32)10 || (gl && gTurn >= (i32)4))
        {
        gTurn = (i32)100;
        finish();
        gApp5.stop();
        }
    }
class Delegate : Object<UXApplicationDelegate>
    {
    i32 applicationDidStart(UXApplication* app)
        {
        UXParts.add((UXPartKind*)new ModelKind());
        // a document at an offset, some text, then a model part inserted at the caret
        gDocWin = new UXWindow();
        UXView* canvas = new UXView();
        gDocWin.open((u8*)"doc", UXGeom.make((i16)40, (i16)40, (i16)560, (i16)700), canvas);
        app.addWindow(gDocWin);
        gDv = new UXDocView();
        canvas.addSubview(gDv, UXGeom.make((i16)30, (i16)40, (i16)480, (i16)600));
        gDv.setDoc(UXDoc.fromHTML((u8*)"<p>Before the model, a line of text.</p><p>And a second paragraph above it.</p>", (UXHTMLViewDelegate*)0), true);
        gDocWin.tree.finalise();
        gDocWin.displayAll();
        UXTextView* t1 = (UXTextView* ?)gDv.viewOfBlock((u32)1);
        if (t1 != (UXTextView*)0)
            {
            t1.focusAt(true);
            }
        gDv.insertPartAtCaret((u8*)"model/stl");
        gDocWin.tree.finalise();
        gDocWin.displayAll();
        // and a model view at an offset in a plain window
        gPlainWin = new UXWindow();
        UXView* c2 = new UXView();
        gPlainWin.open((u8*)"plain", UXGeom.make((i16)640, (i16)40, (i16)360, (i16)300), c2);
        app.addWindow(gPlainWin);
        gPlain = new UXModelView();
        gPlain.setBackgroundColour((u32)BG);
        gPlain.setMesh(UXMesh.box(0.0, 0.0, 0.0, 40.0, 12.5, 8.0, (u8*)"bracket.stl"));
        c2.addSubview(gPlain, UXGeom.make((i16)50, (i16)60, (i16)240, (i16)180));
        gPlainWin.displayAll();
        // a document in a scroll view, as a compose window has it: the part is drawn on the scroll
        // view's document surface, which has an origin of its own
        gScrollWin = new UXWindow();
        UXView* c3 = new UXView();
        gScrollWin.open((u8*)"scrolled", UXGeom.make((i16)40, (i16)80, (i16)560, (i16)700), c3);
        app.addWindow(gScrollWin);
        gSv = new UXScrollView();
        c3.addSubview(gSv, UXGeom.make((i16)17, (i16)150, (i16)500, (i16)500));
        gSv.document().addSubview(new Strip(), UXGeom.make((i16)0, (i16)0, (i16)480, (i16)40));
        gDv2 = new UXDocView();
        gSv.document().addSubview(gDv2, UXGeom.make((i16)0, (i16)40, (i16)480, (i16)860));
        gSv.setDocumentHeight((i32)900);
        gDv2.setDoc(UXDoc.fromHTML((u8*)"<p>Compose: the text before the model.</p><p>A second line before it.</p>", (UXHTMLViewDelegate*)0), true);
        gScrollWin.tree.finalise();
        gScrollWin.displayAll();
        UXTextView* s1 = (UXTextView* ?)gDv2.viewOfBlock((u32)1);
        if (s1 != (UXTextView*)0)
            {
            s1.focusAt(true);
            }
        gDv2.insertPartAtCaret((u8*)"model/stl");
        gScrollWin.tree.finalise();
        gScrollWin.displayAll();
        app.everyTurn(&turn, (i32)30);
        return (i32)0;
        }
    }
void finish(void)
    {
    UXModelView* mv = partView();
    ck(mv != (UXModelView*)0, "the model part is in the document, with its live view");
    if (mv == (UXModelView*)0)
        {
        Stdio.printf("FAIL: %d check(s)\n", gFails);
        return;
        }
    Stdio.printf("  (GL kind %d; the part draws with GL %d, the plain view %d)\n", mv.glKind(), mv.drawsWithGL() ? 1 : 0, gPlain.drawsWithGL() ? 1 : 0);
    gDocWin.displayAll();
    gPlainWin.displayAll();
    checkBox(gDocWin, mv, (i32)0, (u8*)"a model part in a document: drawn exactly in its box");
    checkBox(gPlainWin, gPlain, (i32)0, (u8*)"a model view at an offset in a plain window: drawn exactly in its box");
    UXModelView* mv2 = partOf(gDv2);
    ck(mv2 != (UXModelView*)0, "the model part is in the scrolled document too");
    if (mv2 != (UXModelView*)0)
        {
        Stdio.printf("  (the scrolled document's part draws with GL %d)\n", mv2.drawsWithGL() ? 1 : 0);
        gScrollWin.displayAll();
        checkBox(gScrollWin, mv2, (i32)0, (u8*)"a model part in a document in a scroll view: drawn exactly in its box");
        // scrolled: the part moves with the drawn content around it, as far as that content moves
        i32 s0 = stripBottom(gScrollWin, (i32)100);
        gSv.scrollTo((i32)30);
        gScrollWin.displayAll();
        i32 s1 = stripBottom(gScrollWin, (i32)100);
        Stdio.printf("  (the scroll offset is %d; the drawn strip's bottom went from y %d to %d)\n", gSv.scrollOffset, s0, s1);
        ck(s0 > (i32)0 && s1 >= (i32)0 && s1 < s0, "the scroll view scrolled its drawn content");
        checkScrolled(gScrollWin, mv2, s0 - s1, (u8*)"...and the part, scrolled, moves with that content");
        }
    if (gFails == (i32)0)
        {
        Stdio.printf("PASS: GL views where their boxes are (%s)\n", UXPlatform.name());
        }
    else
        {
        Stdio.printf("FAIL: %d check(s)\n", gFails);
        }
    }
void main(void)
    {
    gFails = (i32)0;
    UXApplication* app = new UXApplication();
    gApp5 = app;
    app.setHeadless(true);
    app.setDelegate(new Delegate());
    app.run();
    if (gTurn < (i32)100)
        {
        Stdio.printf("FAIL: the frame clock never came round\n");
        }
    }
