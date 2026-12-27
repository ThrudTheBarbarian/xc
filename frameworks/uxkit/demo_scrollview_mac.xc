// demo_scrollview_mac.xc — the standalone UXScrollView on AppKit: a tall column of custom-drawn cards
// in a short viewport, mapped to a native NSScrollView.  Same content as demo_scrollview (GEM).
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXGraphics.xc"
#import "UXScrollView.xc"
#import "UXString.xc"
#import "demo_autoquit.xc"

#define SV_CARDS 20
#define SV_CARDH 34

class Card : UXView
    {
    i32 n;
    void init(void)
        {
        super.init();
        n = (i32)0;
        }
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        UXRect b = self.bounds();
        g.fillRect(UXGeom.make((i32)2, (i32)2, (i32)(b.w - (i32)4), (i32)(b.h - (i32)4)),
                   (n & (i32)1) == (i32)0 ? (i32)0 : (i32)8);
        u8* label = UXStr.append((u8*)"card ", UXStr.fromInt(n));
        g.drawText(label, (i32)10, (i32)((b.h - (i32)16) / (i32)2), (i32)1, (i32)16);
        }
    } class SvCanvas : UXView
    {
    void init(void)
        {
        super.init();
        }
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        g.fillRect(dirty, (i32)8);
        }
    }

    class SvKit : Object<UXApplicationDelegate>
    {
    UXApplication* app;
    UXWindow* win;
    UXScrollView* scroll;

    i32 applicationDidStart(UXApplication* a)
        {
        app = a;
        SvCanvas* canvas = new SvCanvas();
        win = new UXWindow();
        win.open((u8*)"Scroll View", UXGeom.make((i32)90, (i32)70, (i32)240, (i32)220), canvas);
        a.addWindow(win);

        scroll = new UXScrollView();
        canvas.addSubview(scroll, UXGeom.make((i32)10, (i32)10, (i32)220, (i32)200));
        scroll.setAutoresizeMask((i32)UX_FLEX_WIDTH | (i32)UX_FLEX_HEIGHT);
        scroll.setLineHeight((i32)SV_CARDH);

        UXView* doc = scroll.document();
        for (i32 i = (i32)0; i < (i32)SV_CARDS; i = i + (i32)1)
            {
            Card* c = new Card();
            c.n = i;
            doc.addSubview(c, UXGeom.make((i32)0, (i32)(i * (i32)SV_CARDH), (i32)218, (i32)SV_CARDH));
            }
        scroll.setDocumentHeight((i32)SV_CARDS * (i32)SV_CARDH);

        win.tree.finalise();
        win.displayAll();
        Stdio.printf("demo_scrollview_mac up\n");
        return (i32)0;
        }
    }

    void
    main(void)
    {
    UXAppKitDriver* d = new UXAppKitDriver();
    gDriver = d;
    d.setInteractive(true);
    SvKit* kit = new SvKit();
    UXApplication* app = new UXApplication();
    d.attachApp(app);
    app.setDelegate(kit);
    uxAutoQuit(); // close by itself unless UX_AUTOQUIT says to wait
    app.run();
    }
