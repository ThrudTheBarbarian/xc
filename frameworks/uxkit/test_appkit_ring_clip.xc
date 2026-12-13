// test_appkit_ring_clip.xc -- in a REAL window on AppKit, a drawn view inside a scrolled UXScrollView
// document stays inside the scroll view, with the part straddling the scroll view's bottom edge:
//   - a UXDocView's selected-part ring shows above the edge and not over the button below it (the window
//     server's pixels, ux_ak_test_live_pixels, after a real display);
//   - a part that takes the keyboard (a sheet) keeps the focus ring AppKit draws round it inside the
//     scroll view too, and the ring moves with the document: where its focus view lets it show, and the
//     ring's pixels when the window is key.
// Set up as e3mail's compose window has it: the scroll view hidden at first, shown when a part goes in,
// the document view added then and fitted to the scroll view's width, its height handed to the scroll
// view.  Run by run_appkit_ring_clip.sh (ux_mac_run); UX_RING_CLIP_CAPTURE=1 runs it in capture mode,
// reading the snapshot instead.
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXDocView.xc"
#import "UXScrollView.xc"
#import "UXControl.xc"

extern void ux_ak_set_capture(i32 on);
extern i32 ux_ak_test_live_pixels(i32 handle, u32* out, i32 w, i32 h);
extern i32 ux_ak_test_make_key(i32 handle);
extern i32 ux_ak_test_focus_proxy_visible(i32 handle, i32 node, i32* x, i32* y, i32* w, i32* h);
u8* getenv(u8* name);

i32 gFails;
bool gCapture;
void ck(bool ok, u8* what)
    {
    Stdio.printf(ok ? "  ok   %s\n" : "  FAIL %s\n", what);
    if (!ok)
        {
        gFails = gFails + (i32)1;
        }
    }

// a part made as a spreadsheet part is: native controls along its top (a label, a field, two pop-ups)
// over a drawn grid, here solid green so its pixels and the ring's blue are told apart
class GreenGrid : UXView
    {
    void drawRect(UXGraphics* g, UXRect d)
        {
        g.fillRectRGB(self.bounds(), (i32)40, (i32)170, (i32)60);
        }
    }
class GreenView : UXView
    {
    bool laid;
    GreenGrid* grid;
    bool acceptsFirstResponder(void)
        {
        return true; // a sheet takes the keyboard: the system's focus ring goes round it
        }
    void setFrame(UXRect f)
        {
        super.setFrame(f);
        if (!laid)
            {
            laid = true;
            UXLabel* where = new UXLabel();
            where.setText((u8*)"B5");
            UXTextField* bar = new UXTextField();
            UXPopUpButton* formats = new UXPopUpButton();
            formats.addItem((u8*)"General", (i32)0);
            UXPopUpButton* charts = new UXPopUpButton();
            charts.addItem((u8*)"Chart", (i32)0);
            grid = new GreenGrid();
            self.addSubview(where, UXGeom.make((i16)0, (i16)4, (i16)36, (i16)22));
            self.addSubview(bar, UXGeom.make((i16)40, (i16)2, (i16)((i32)f.w - (i32)170), (i16)26));
            self.addSubview(formats, UXGeom.make((i16)((i32)f.w - (i32)124), (i16)2, (i16)60, (i16)26));
            self.addSubview(charts, UXGeom.make((i16)((i32)f.w - (i32)60), (i16)2, (i16)60, (i16)26));
            self.addSubview(grid, UXGeom.make((i16)0, (i16)30, f.w, (i16)((i32)f.h - (i32)30)));
            return;
            }
        grid.setFrame(UXGeom.make((i16)0, (i16)30, f.w, (i16)((i32)f.h - (i32)30)));
        }
    }
class GreenKind : Object<UXPartKind>
    {
    u8* partType(void)
        {
        return (u8*)"application/vnd.test.green";
        }
    u8* partName(void)
        {
        return (u8*)"Green";
        }
    UXView* makePartView(Data* source, bool editable)
        {
        return new GreenView();
        }
    i32 partHeight(Data* source, i32 width)
        {
        return (i32)160;
        }
    }

// the ring's blue (10,132,255), allowing for blending and the display's colour profile
bool ringBlue(u32 p)
    {
    i32 r = (i32)((p >> (u32)16) & (u32)255);
    i32 g = (i32)((p >> (u32)8) & (u32)255);
    i32 b = (i32)(p & (u32)255);
    return r < (i32)90 && g > (i32)90 && g < (i32)185 && b > (i32)200;
    }
bool partGreen(u32 p)
    {
    i32 r = (i32)((p >> (u32)16) & (u32)255);
    i32 g = (i32)((p >> (u32)8) & (u32)255);
    i32 b = (i32)(p & (u32)255);
    return r < (i32)110 && g > (i32)130 && b < (i32)120;
    }

// a pixel changed (by more than the display's dithering)
bool differs(u32 a, u32 b)
    {
    for (u32 sh = (u32)0; sh < (u32)24; sh = sh + (u32)8)
        {
        i32 d = (i32)((a >> sh) & (u32)255) - (i32)((b >> sh) & (u32)255);
        if (d > (i32)24 || d < (i32)-24)
            {
            return true;
            }
        }
    return false;
    }

#define W ((i32)380)
#define H ((i32)480)
#define SV_Y ((i32)150) // the scroll view: 10,150 360x200
#define SV_B ((i32)350)
#define BTN_Y ((i32)362) // the button below it

// The window's pixels: the window server's in a real window, the snapshot in capture mode.
u32* pixels(UXWindow* win)
    {
    u32* px = (u32*)calloc((u64)(W * H), (u64)4);
    if (gCapture)
        {
        UXImage* img = win.snapshot((UXRect*)0);
        if (img == (UXImage*)0)
            {
            return (u32*)0;
            }
        for (i32 y = (i32)0; y < H; y = y + (i32)1)
            {
            for (i32 x = (i32)0; x < W; x = x + (i32)1)
                {
                px[y * W + x] = img.pixelRaw(x, y);
                }
            }
        return px;
        }
    if (ux_ak_test_live_pixels(win.handle, px, W, H) == (i32)0)
        {
        return (u32*)0;
        }
    return px;
    }

// e3mail's refresh (ComposeController._followDoc): the document fitted to the scroll view's width
void follow(UXScrollView* sv, UXDocView* dv)
    {
    dv.setFrame(UXGeom.make((i16)4, (i16)4, (i16)((i32)sv.frame().w - (i32)24), dv.frame().h));
    dv.relayout();
    sv.setDocumentHeight((i32)dv.frame().h + (i32)8);
    }

class Ctl : Object<UXApplicationDelegate>
    {
    i32 applicationDidStart(UXApplication* a)
        {
        UXParts.add((UXPartKind*)new GreenKind());
        UXView* content = new UXView();
        UXWindow* win = new UXWindow();
        a.addWindow(win);
        win.open((u8*)"RingClip", UXGeom.make((i16)60, (i16)60, (i16)W, (i16)H), content);
        UXScrollView* sv = new UXScrollView();
        content.addSubview(sv, UXGeom.make((i16)10, (i16)SV_Y, (i16)360, (i16)(SV_B - SV_Y)));
        sv.setHidden(true); // shown once the message has a part
        UXButton* send = new UXButton();
        send.setTitle((u8*)"Send");
        content.addSubview(send, UXGeom.make((i16)10, (i16)BTN_Y, (i16)360, (i16)60));
        win.tree.finalise();
        win.displayAll();

        // a part goes in: the scroll view is shown and the document view added to it
        sv.setHidden(false);
        UXDocView* dv = new UXDocView();
        sv.document().addSubview(dv, UXGeom.make((i16)4, (i16)4, (i16)400, (i16)100));
        dv.setDoc(UXDoc.fromHTML((u8*)"<p>e3test1 wrote:</p><p>A first paragraph of the reply, long enough to wrap onto a second line at this width, and a third.</p><p>A short line.</p><p>One more paragraph before the part, which wraps too, so the part sits low.</p>",
                                 (UXHTMLViewDelegate*)0), true);
        follow(sv, dv);
        win.tree.finalise();
        win.displayAll();
        UXTextView* last = (UXTextView* ?)dv.viewOfBlock(dv.doc().count() - (u32)1);
        if (last != (UXTextView*)0)
            {
            last.focusAt(true);
            }
        dv.insertPartAtCaret((u8*)"application/vnd.test.green");
        follow(sv, dv);
        win.displayAll();
        follow(sv, dv);
        win.displayAll();

        i32 j = (i32)-1;
        for (u32 i = (u32)0; i < dv.doc().count(); i = i + (u32)1)
            {
            if ((GreenView* ?)dv.viewOfBlock(i) != (GreenView*)0)
                {
                j = (i32)i;
                }
            }
        ck(j >= (i32)0, "the part is in the document");
        if (j < (i32)0)
            {
            a.stop();
            return (i32)0;
            }
        UXRect pf = dv.viewOfBlock((u32)j).frame();
        // scrolled so the part straddles the scroll view's bottom edge
        i32 want = (i32)4 + (i32)pf.y + (i32)pf.h / (i32)2 - (i32)(SV_B - SV_Y);
        sv.scrollTo(want > (i32)0 ? want : (i32)0);
        dv.selectPart(j);
        follow(sv, dv);
        win.displayAll();
        win.displayAll();
        i32 off = sv.scrollPx();
        i32 top = SV_Y + (i32)4 + (i32)pf.y - off; // the part's top in the window
        Stdio.printf("  (part at document y %d, h %d; scrolled %d: its top at window y %d, the scroll view's bottom at %d)\n",
                     (i32)4 + (i32)pf.y, (i32)pf.h, off, top, SV_B);
        u32* px = pixels(win);
        ck(px != (u32*)0, "the window's pixels were read");
        if (px == (u32*)0)
            {
            a.stop();
            return (i32)0;
            }
        i32 inside = (i32)0;
        i32 green = (i32)0;
        i32 below = (i32)0;
        i32 greenBelow = (i32)0;
        for (i32 x = (i32)20; x < (i32)340; x = x + (i32)1)
            {
            for (i32 y = top - (i32)5; y <= top - (i32)1; y = y + (i32)1) // the ring's top edge, just above the part
                {
                if (y > SV_Y && y < SV_B && ringBlue(px[y * W + x]))
                    {
                    inside = inside + (i32)1;
                    }
                }
            if (top + (i32)40 < SV_B && partGreen(px[(top + (i32)40) * W + x]))
                {
                green = green + (i32)1;
                }
            for (i32 y = SV_B + (i32)1; y < BTN_Y + (i32)30; y = y + (i32)1) // below the scroll view, over the button
                {
                if (ringBlue(px[y * W + x]))
                    {
                    below = below + (i32)1;
                    }
                if (partGreen(px[y * W + x]))
                    {
                    greenBelow = greenBelow + (i32)1;
                    }
                }
            }
        Stdio.printf("  (ring pixels: %d along its top inside the scroll view, %d below the scroll view; part pixels: %d inside, %d below)\n",
                     inside, below, green, greenBelow);
        ck(top > SV_Y && top + (i32)pf.h > SV_B + (i32)6, "the selected part runs past the scroll view's bottom edge");
        ck(green > (i32)200, "the part shows inside the scroll view");
        ck(inside > (i32)200, "...with its ring");
        ck(greenBelow == (i32)0, "none of the part shows below the scroll view's edge");
        ck(below == (i32)0, "...and none of its ring");

        // The part takes the keyboard, as a sheet does when it is clicked or tabbed into.  AppKit draws
        // the system's focus ring round the view that holds its focus, clipped by the views that view
        // is in: so where that view lets it show is where the ring can be, and it has to stay inside
        // the scroll view and move with the document.  (An app run from a shell is not let become
        // active, so the window is often not key and AppKit draws no ring to read; when it is key, the
        // ring's own pixels are checked too.)
        dv.selectPart((i32)-1);
        bool key = !gCapture && ux_ak_test_make_key(win.handle) != (i32)0;
        win.displayAll();
        u32* before = key ? pixels(win) : (u32*)0;
        dv.enterPart(j);
        win.displayAll();
        win.displayAll();
        if (!gCapture)
            {
            i32 node = (i32)dv.viewOfBlock((u32)j).index;
            i32 vx = (i32)0;
            i32 vy = (i32)0;
            i32 vw = (i32)0;
            i32 vh = (i32)0;
            bool has = ux_ak_test_focus_proxy_visible(win.handle, node, &vx, &vy, &vw, &vh) != (i32)0;
            Stdio.printf("  (focused: where its focus ring can show, %d,%d %dx%d -- the part from window y %d to %d)\n", vx, vy, vw, vh, top,
                         top + (i32)pf.h);
            ck(has && vy == top && vh > (i32)0, "the focused part's focus ring can show inside the scroll view");
            ck(has && vy + vh <= SV_B, "...and stops at the scroll view's bottom edge");
            sv.scrollTo((i32)40);
            win.displayAll();
            win.displayAll();
            i32 s2 = sv.scrollPx();
            has = ux_ak_test_focus_proxy_visible(win.handle, node, &vx, &vy, &vw, &vh) != (i32)0;
            Stdio.printf("  (scrolled %d: %d,%d %dx%d)\n", s2, vx, vy, vw, vh);
            ck(has && s2 > (i32)0 && vy == top - s2 && vy + vh <= SV_B, "...and moves with the document when it scrolls");
            sv.scrollTo((i32)0);
            win.displayAll();
            win.displayAll();
            }
        if (key)
            {
            u32* after = pixels(win);
            i32 ringIn = (i32)0;
            i32 changedBelow = (i32)0;
            for (i32 x = (i32)0; before != (u32*)0 && after != (u32*)0 && x < W; x = x + (i32)1)
                {
                for (i32 y = top - (i32)6; y < top; y = y + (i32)1)
                    {
                    if (y > SV_Y && y < SV_B && differs(before[y * W + x], after[y * W + x]))
                        {
                        ringIn = ringIn + (i32)1;
                        }
                    }
                for (i32 y = SV_B + (i32)1; y < BTN_Y + (i32)30; y = y + (i32)1)
                    {
                    if (differs(before[y * W + x], after[y * W + x]))
                        {
                        changedBelow = changedBelow + (i32)1;
                        }
                    }
                }
            Stdio.printf("  (the window is key: %d pixels of the focus ring along the part's top, %d changed below the scroll view)\n", ringIn,
                         changedBelow);
            ck(ringIn > (i32)200, "the focus ring shows inside the scroll view");
            ck(changedBelow == (i32)0, "...and none of it below the scroll view's edge");
            }
        else if (!gCapture)
            {
            Stdio.printf("  (the window is not key, so AppKit draws no focus ring to read)\n");
            }
        free((pointer)px);
        a.stop();
        return (i32)0;
        }
    }

void main(void)
    {
    gFails = (i32)0;
    u8* cap = getenv((u8*)"UX_RING_CLIP_CAPTURE");
    gCapture = cap != (u8*)0 && cap[0] == (u8)49;
    if (gCapture)
        {
        ux_ak_set_capture((i32)1);
        }
    UXAppKitDriver* d = new UXAppKitDriver();
    gDriver = d;
    if (!gCapture)
        {
        d.setInteractive(true);
        }
    UXApplication* app = new UXApplication();
    d.attachApp(app);
    app.setDelegate(new Ctl());
    app.run();
    if (gFails == (i32)0)
        {
        Stdio.printf("PASS: a drawn view in a scrolled document stays in the scroll view (%s)\n", gCapture ? (u8*)"capture" : (u8*)"window");
        }
    else
        {
        Stdio.printf("FAIL: %d check(s) (%s)\n", gFails, gCapture ? (u8*)"capture" : (u8*)"window");
        }
    }
