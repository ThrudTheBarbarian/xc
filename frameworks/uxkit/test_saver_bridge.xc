// test_saver_bridge.xc — the app side of the macOS .saver bridge (UXScreenSaverHost.bridge): a
// headless app that serves a probe view to the .saver view over loopback (run_saver.sh).  The
// harness (test_saver_view.m) starts this program, loads the .saver bundle built by
// tools/build_saver.sh, and checks the frames its view receives.  The ident is argv[1] (default
// "uxtest").  macOS only; elsewhere it does nothing and passes.
//
// The probe view: green ground; red 8x8 top-left, blue 8x8 bottom-right, magenta centre half;
// a 4-pixel black bar that moves along the right half on every draw (frames differ).
#import <Stdio.xc>
#if OS_macos
#import "UXPlatform.xc"
#import "UXApplication.xc"
#import "UXView.xc"
#import "UXGeometry.xc"
#import "UXGraphics.xc"
#import "UXScreenSaver.xc"
#import "RunLoop.xc"

i32 gDraws;
i32 gLastW;
i32 gLastH;
u8* gIdent;
void fflush(pointer f);

class BridgeProbeView : UXView
    {
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        UXRect b = self.bounds();
        i32 w = b.w;
        i32 h = b.h;
        if (w != gLastW || h != gLastH)
            {
            gLastW = w;
            gLastH = h;
            Stdio.printf("SIZE %d %d\n", w, h);
            fflush((pointer)0);
            }
        g.fillRectRGB(b, (i32)10, (i32)200, (i32)30);
        g.fillRectRGB(UXGeom.make((i32)0, (i32)0, (i32)8, (i32)8), (i32)250, (i32)10, (i32)10);
        g.fillRectRGB(UXGeom.make(w - (i32)8, h - (i32)8, (i32)8, (i32)8), (i32)10, (i32)20, (i32)250);
        g.fillRectRGB(UXGeom.make(w / (i32)4, h / (i32)4, w / (i32)2, h / (i32)2), (i32)250, (i32)10, (i32)200);
        i32 span = w / (i32)2 - (i32)16;
        if (span < (i32)1)
            {
            span = (i32)1;
            }
        i32 bx = w / (i32)2 + (gDraws * (i32)7) % span;
        g.fillRectRGB(UXGeom.make(bx, (i32)0, (i32)4, h), (i32)0, (i32)0, (i32)0);
        gDraws = gDraws + (i32)1;
        }
    }

class BridgeAppDelegate : Object<UXApplicationDelegate>
    {
    UXScreenSaverHost* host;

    i32 applicationDidStart(UXApplication* app)
        {
        host = UXScreenSaverHost.bridge(gIdent);
        if (host == (UXScreenSaverHost*)0)
            {
            Stdio.printf("FAIL: saver bridge app: bridge() answered 0\n");
            return (i32)1;
            }
        host.setContentView(block make UXView* (i32 display) { return new BridgeProbeView(); });
        if (!host.start())
            {
            Stdio.printf("FAIL: saver bridge app: start() failed\n");
            return (i32)1;
            }
        UXScreenSaverHost* me = host;
        RunLoop.main().after((u32)60000, block void(void) { me.stop(); app.stop(); });
        return (i32)0;
        }
    }

i32 main(i32 argc, u8** argv)
    {
    if (argc >= (i32)2 && argv[1] != (u8*)0 && argv[1][0] != (u8)0)
        {
        gIdent = argv[1];
        }
    else
        {
        gIdent = (u8*)"uxtest";
        }
    UXApplication* app = new UXApplication();
    app.setHeadless(true);
    app.setDelegate(new BridgeAppDelegate());
    i32 rc = app.run();
    if (rc != (i32)0)
        {
        Stdio.printf("FAIL: saver bridge app: run returned %d\n", rc);
        return (i32)1;
        }
    if (gDraws <= (i32)0)
        {
        Stdio.printf("FAIL: saver bridge app: the view was never rendered\n");
        return (i32)1;
        }
    Stdio.printf("PASS: saver bridge app (%d draws)\n", gDraws);
    return (i32)0;
    }
#else
i32 main(i32 argc, u8** argv)
    {
    (void)argc;
    (void)argv;
    Stdio.printf("PASS: saver bridge app (macOS only, skipped)\n");
    return (i32)0;
    }
#endif
