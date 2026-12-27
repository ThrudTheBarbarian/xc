// test_dirty.xc — setNeedsDisplay must repaint ONE VIEW, not the window.
//
// Two sibling views, far apart.  Mark ONE dirty.  The other's drawRect must NOT run.
// That is the whole difference between "typing a character repaints a line" and
// "typing a character repaints every view in the window and throws the pixels away".
#import <Stdio.xc>
#import "UXApplication.xc"
#import "UXGemDriver.xc"
#import "UXControl.xc"
#import "UXBoot.xc"

class Counted : UXView
    {
    u16 draws;
    i32 tag;
    void init(void)
        {
        super.init();
        draws = (u16)0;
        tag = (i32)0;
        }
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        draws = draws + (u16)1;
        g.fillRect(self.bounds(), (i32)(2 + tag));
        }
    }

    class Controller : Object<UXApplicationDelegate>
    {
    UXWindow* win;
    Counted* top;
    Counted* bottom;

    void init(void)
        {
        }

    i32 applicationDidStart(UXApplication* a)
        {
        i32 sw = a.screenWidth();
        i32 sh = a.screenHeight();

        UXView* content = new UXView();
        win = new UXWindow();
        a.addWindow(win);
        win.open("dirty", UXGeom.make((i32)2, (i32)2, (i32)(sw - (i32)4), (i32)(sh - (i32)4)), content);

        top = new Counted();
        top.tag = (i32)0;
        bottom = new Counted();
        bottom.tag = (i32)1;
        content.addSubview(top, UXGeom.make((i32)5, (i32)5, (i32)40, (i32)20));
        content.addSubview(bottom, UXGeom.make((i32)5, (i32)60, (i32)40, (i32)20));
        win.tree.finalise();
        win.displayAll(); // first paint: BOTH must draw

        u16 t0 = top.draws;
        u16 b0 = bottom.draws;
        Stdio.printf("after full repaint : top=%d bottom=%d (both should have drawn)\n",
                     (i32)t0, (i32)b0);

        // ---- now mark ONLY the top view dirty --------------------------------
        UXRect af = top.absoluteFrame();
        Stdio.printf("top.absoluteFrame() = %d,%d %dx%d  (index=%d)\n",
                     af.x, af.y, af.w, af.h, (i32)top.index);
        top.setNeedsDisplay();
        UXRect d = win.tree.dirty;
        Stdio.printf("dirty rect = %d,%d %dx%d   (top's frame, NOT the window)\n",
                     d.x, d.y, d.w, d.h);
        win.display();

        u16 t1 = top.draws;
        u16 b1 = bottom.draws;
        Stdio.printf("after 1 view dirty : top=%d (+%d) bottom=%d (+%d)\n",
                     (i32)t1, (i32)(t1 - t0), (i32)b1, (i32)(b1 - b0));

        bool onlyTop = (t1 > t0) && (b1 == b0);
        bool tight = d.w < (i32)(sw / (i32)2) && d.h < (i32)(sh / (i32)2);

        if (onlyTop && tight)
            {
            Stdio.printf("PASS: one view marked dirty repainted ONE view.\n");
            Stdio.printf("      The other's drawRect never ran, and the damage rect\n");
            Stdio.printf("      is the view's, not the window's.\n");
            }
        else
            {
            Stdio.printf("FAIL: onlyTop=%d tight=%d\n", (i32)(onlyTop ? 1 : 0), (i32)(tight ? 1 : 0));
            }
        a.stop();
        return (i32)0;
        }
    }

    void
    main(void)
    {
    // qemu has no SD card, so init started no gemd.  TEST-ONLY (UXBoot.xc).
    if (!UXBoot.ensureWindowServer())
        {
        Stdio.printf("no gemd\n");
        return;
        }

    gDriver = new UXGemDriver(); // select the GEM backend (UXApplication is neutral)
    UXApplication* app = new UXApplication();
    Controller* c = new Controller();
    app.setDelegate(c);
    app.run();
    }
