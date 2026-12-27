// demo_scrollview.xc — a STANDALONE UXScrollView (not inside a table): a tall column of custom-drawn
// cards in a short viewport, so the scroll view clips + scrolls arbitrary content.  On GEM it draws its
// own bar + wheel/drag; on win32/mac (once wired) it maps to a native scroll container.
#import <Stdio.xc>
#import "UXGemDriver.xc"
#import "UXBoot.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXGraphics.xc"
#import "UXScrollView.xc"
#import "UXString.xc"

pointer fopen(u8* path, u8* mode);
i32 fputs(u8* s, pointer f);
i32 fclose(pointer f);

#define SV_CARDS 20
#define SV_CARDH 34

// One card: a filled rounded-ish box with its index, so the scroll position is obvious at a glance.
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
                   (n & (i32)1) == (i32)0 ? (i32)0 : (i32)8); // alternate white / light grey
        u8* label = UXStr.append((u8*)"card ", UXStr.fromInt(n));
        g.drawText(label, (i32)10, (i32)((b.h - (i32)16) / (i32)2), (i32)1, (i32)16);
        }
    }

    class SvCanvas : UXView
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
        scroll.setDocumentHeight((i32)SV_CARDS * (i32)SV_CARDH); // taller than the ~200px viewport -> bar

        win.tree.finalise();
        win.displayAll();

        // Wheel down over the scroll view so the dump shows it scrolled (GEM path).
        pointer sf = fopen((u8*)"/tmp/hostgem_script.txt", (u8*)"w");
        if (sf != (pointer)0)
            {
            fputs(UXStr.append(UXStr.append((u8*)"WHEEL ", UXStr.fromInt(win.handle)), (u8*)" 100 100 -3\n"), sf);
            fputs((u8*)"DELAY 400\n", sf);
            fclose(sf);
            }
        Stdio.printf("demo_scrollview up\n");
        return (i32)0;
        }
    }

    void
    main(void)
    {
    if (!UXBoot.ensureWindowServer())
        {
        Stdio.printf("no gemd\n");
        return;
        }
    gDriver = new UXGemDriver();
    SvKit* kit = new SvKit();
    UXApplication* app = new UXApplication();
    app.setDelegate(kit);
    app.run();
    Stdio.printf("demo_scrollview exited\n");
    }
