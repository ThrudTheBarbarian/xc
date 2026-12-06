// test_web_htmlview.xc — UXHTMLView in a real browser's worker run loop: the view is a sandboxed
// <iframe> on the page.  tools/web_htmlview.html checks the frame (no script, the cid: image in, the
// network names blocked), clicks a link to a place in the page and then one to the outside twice, and
// the app checks only the outside clicks reached its delegate.  run_web_htmlview.sh serves a canary on port 8972
// that the page names in an image, a style sheet, a frame and a refresh, and checks it saw nothing.
#import <Stdio.xc>
#import "UXWebDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXHTMLView.xc"
#import "UXGeometry.xc"
#import "Data.xc"

UXApplication* gTheApp;
i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }

// A 1x1 PNG.
u8 gPng[67] = {0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
               0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, 0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
               0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
               0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
               0x42, 0x60, 0x82};

class Parts : Object<UXHTMLViewDelegate>
    {
    i32 asked;
    i32 links;
    void init(void)
        {
        asked = (i32)0;
        links = (i32)0;
        }
    UXHTMLResource* htmlViewResource(UXHTMLView* v, u8* url)
        {
        asked = asked + (i32)1;
        if (UXHTMLView.same(url, (u8*)"cid:logo@test"))
            {
            return UXHTMLResource.withData(Data.withBytes(&gPng[0], (u32)67), (u8*)"image/png");
            }
        return (UXHTMLResource*)0;
        }
    void htmlViewLinkActivated(UXHTMLView* v, u8* url)
        {
        links = links + (i32)1;
        Stdio.printf("LINK %s\n", url);
        ck(UXHTMLView.same(url, (u8*)"https://example.com/x?y=1"), "a clicked link reaches the delegate with its address");
        if (links == (i32)1)
            {
            ck(asked == (i32)2, "the delegate was asked for each cid: part once");
            Stdio.printf("STEP linked\n");
            }
        else
            {
            ck(links == (i32)2, "the link to a place in the page did not reach the delegate");
            Stdio.printf("STEP linked2\n");
            }
        }
    }

class Starter : Object<UXApplicationDelegate>
    {
    i32 applicationDidStart(UXApplication* a)
        {
        return (i32)0;
        }
    }

void main(void)
    {
    UXWebDriver* wd = new UXWebDriver();
    gDriver = wd;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    gApp = app;
    gTheApp = app;
    UXWindow* win = new UXWindow();
    win.open((u8*)"HTML", UXGeom.make((i16)0, (i16)0, (i16)400, (i16)300), new UXView());
    app.addWindow(win);
    UXHTMLView* hv = new UXHTMLView();
    Parts* parts = new Parts();
    hv.setDelegate(parts);
    win.contentView.addSubview(hv, UXGeom.make((i16)10, (i16)10, (i16)380, (i16)280));
    hv.setHTML((u8*)"<html><head><meta http-equiv=\"refresh\" content=\"1; url=http://127.0.0.1:8972/refresh\"><link rel=\"stylesheet\" href=\"http://127.0.0.1:8972/style.css\"><script>document.title='ran';</script><base href=\"http://127.0.0.1:8972/\"></head><body><p id=\"top\">Hello &amp; <b>world</b></p><img id=\"logo\" src=\"cid:logo@test\"><img id=\"again\" src=\"cid:logo@test\"><img id=\"missing\" src=\"cid:nope@test\"><img id=\"far\" src=\"http://127.0.0.1:8972/img.png\"><iframe src=\"http://127.0.0.1:8972/frame\"></iframe><p><a id=\"inpage\" href=\"#top\">top</a> <a id=\"out\" href=\"https://example.com/x?y=1\">a link</a></p><form action=\"http://127.0.0.1:8972/form\"><input name=\"q\"></form></body></html>");
    win.tree.finalise();
    win.displayAll();
    ck(hv.isNative(), "the page made a frame");
    Stdio.printf("STEP ready\n");
    app.setDelegate(new Starter());
    app.run();
    }
