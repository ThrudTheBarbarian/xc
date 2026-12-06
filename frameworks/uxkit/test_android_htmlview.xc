// test_android_htmlview.xc — UXHTMLView on Android: a locked-down WebView.  Page JavaScript is off, so
// the page cannot be read back through script; the checks read its pixels and tap it for real.  The
// page is fixed blocks (CSS px, which are the toolkit's units at a device-width viewport): a red band,
// the cid: image (green), a network image, a yellow link out and a cyan link to a place far down the
// page.  Its script would turn the body blue.  run_android_htmlview.sh serves a canary on this Mac,
// forwarded to the emulator's own 127.0.0.1:8974 (adb reverse), that the page names in an image, a
// style sheet, a frame and a refresh, and checks it saw nothing.
#import <Stdio.xc>
#import "UXAndroidDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXHTMLView.xc"
#import "UXGeometry.xc"
#import "Data.xc"

extern void ux_and_set_entry(pointer fn);
extern void ux_and_shell_run(void);
extern void ux_and_quit(i32 rc);
extern void ux_and_test_watchdog(i32 ms, i32 rc);
extern void ux_and_test_call_later(pointer fn, i32 ms);
extern i32 ux_and_test_htmlview_loaded(i32 handle, i32 node);
extern i32 ux_and_test_htmlview_pixel(i32 handle, i32 node, i32 x, i32 y);
extern void ux_and_test_htmlview_tap(i32 handle, i32 node, i32 x, i32 y);

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }

// A 1x1 green PNG.
u8 gPng[69] = {0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
               0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, 0x08, 0x02, 0x00, 0x00, 0x00, 0x90, 0x77, 0x53,
               0xDE, 0x00, 0x00, 0x00, 0x0C, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x60, 0xF8, 0xCF, 0x00,
               0x00, 0x02, 0x02, 0x01, 0x00, 0x7B, 0x09, 0x81, 0x78, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E,
               0x44, 0xAE, 0x42, 0x60, 0x82};

class Parts : Object<UXHTMLViewDelegate>
    {
    i32 asked;
    i32 links;
    bool rightLink;
    void init(void)
        {
        asked = (i32)0;
        links = (i32)0;
        rightLink = false;
        }
    UXHTMLResource* htmlViewResource(UXHTMLView* v, u8* url)
        {
        asked = asked + (i32)1;
        if (UXHTMLView.same(url, (u8*)"cid:logo@test"))
            {
            return UXHTMLResource.withData(Data.withBytes(&gPng[0], (u32)69), (u8*)"image/png");
            }
        return (UXHTMLResource*)0;
        }
    void htmlViewLinkActivated(UXHTMLView* v, u8* url)
        {
        links = links + (i32)1;
        rightLink = UXHTMLView.same(url, (u8*)"https://example.com/x?y=1");
        Stdio.printf("  (link %s)\n", url);
        }
    }

UXWindow* gWin;
UXHTMLView* gHv;
Parts* gParts;
i32 gWaits = 0;

// The colour at (x, y) is near rgb (each channel within 24).
bool near(i32 x, i32 y, i32 rgb)
    {
    i32 c = ux_and_test_htmlview_pixel(gWin.handle, (i32)gHv.index, x, y);
    for (i32 sh = (i32)0; sh <= (i32)16; sh = sh + (i32)8)
        {
        i32 d = ((c >> sh) & (i32)255) - ((rgb >> sh) & (i32)255);
        if (d > (i32)24 || d < (i32)-24)
            {
            Stdio.printf("  (pixel %d,%d is %06x, not %06x)\n", x, y, c & (i32)0xFFFFFF, rgb);
            return false;
            }
        }
    return true;
    }

void finish(void)
    {
    ux_and_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }
void afterSecond(void)
    {
    if (ux_and_test_htmlview_loaded(gWin.handle, (i32)gHv.index) == (i32)0 && gWaits < (i32)40)
        {
        gWaits = gWaits + (i32)1;
        ux_and_test_call_later((pointer)&afterSecond, (i32)250);
        return;
        }
    ux_and_test_call_later((pointer)&afterSecondDrawn, (i32)500);
    }
void afterSecondDrawn(void)
    {
    ck(near((i32)20, (i32)20, (i32)0xFF00FF), "native: setHTML replaces the page");
    Stdio.printf(gFails == (i32)0 ? "PASS: UXHTMLView on Android\n" : "FAIL: %d check(s)\n", gFails);
    ux_and_test_call_later((pointer)&finish, (i32)300);
    }
void afterInPage(void)
    {
    ck(gParts.links == (i32)1, "native: a link to a place in the page does not reach the delegate");
    ck(!near((i32)20, (i32)20, (i32)0xFF0000), "native: a link to a place in the page scrolls to it");
    gWaits = (i32)0;
    gHv.setHTML((u8*)"<html><body style=\"margin:0;background:#ff00ff\"><p>Second</p></body></html>");
    ux_and_test_call_later((pointer)&afterSecond, (i32)300);
    }
void afterOut(void)
    {
    ck(gParts.links == (i32)1 && gParts.rightLink, "native: a tapped link goes to the delegate with its address");
    ck(near((i32)20, (i32)20, (i32)0xFF0000), "native: the tapped link is not followed");
    ux_and_test_htmlview_tap(gWin.handle, (i32)gHv.index, (i32)60, (i32)210);
    ux_and_test_call_later((pointer)&afterInPage, (i32)1200);
    }
void pageChecks(void)
    {
    ck(near((i32)20, (i32)20, (i32)0xFF0000), "native: the page shows");
    ck(near((i32)30, (i32)60, (i32)0x00FF00), "native: a cid: image comes from the delegate");
    ck(near((i32)300, (i32)60, (i32)0xFFFFFF), "native: the page's script does not run");
    ck(near((i32)30, (i32)100, (i32)0xFFFFFF), "native: a network image does not load");
    ck(gParts.asked == (i32)2, "native: the delegate was asked for each cid: part once");
    ux_and_test_htmlview_tap(gWin.handle, (i32)gHv.index, (i32)60, (i32)150);
    ux_and_test_call_later((pointer)&afterOut, (i32)1200);
    }
void nativeChecks(void)
    {
    if (gWaits == (i32)0)
        {
        ck(gHv.isNative(), "native: the backend made a web view");
        ck((i32)gHv.kind() == (i32)UXKindHTMLView, "native: the node is an HTML view");
        }
    if (ux_and_test_htmlview_loaded(gWin.handle, (i32)gHv.index) == (i32)0 && gWaits < (i32)40)
        {
        gWaits = gWaits + (i32)1;
        ux_and_test_call_later((pointer)&nativeChecks, (i32)250);
        return;
        }
    ck(ux_and_test_htmlview_loaded(gWin.handle, (i32)gHv.index) != (i32)0, "native: the page loads");
    ux_and_test_call_later((pointer)&pageChecks, (i32)800);
    }

void testBody(void)
    {
    ux_and_test_watchdog((i32)45000, (i32)2);
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.running = true;
    gApp = app;
    gHv = new UXHTMLView();
    gParts = new Parts();
    gHv.setDelegate(gParts);
    gHv.setHTML((u8*)"<html><head><meta name=\"viewport\" content=\"width=device-width, initial-scale=1\"><meta http-equiv=\"refresh\" content=\"2; url=http://127.0.0.1:8974/refresh\"><link rel=\"stylesheet\" href=\"http://127.0.0.1:8974/style.css\"><script>document.body.style.background='#0000ff';</script></head><body style=\"margin:0;background:#ffffff\"><div style=\"height:40px;background:#ff0000\"></div><img src=\"cid:logo@test\" style=\"display:block;width:60px;height:40px\"><img src=\"cid:nope@test\" style=\"display:none\"><img src=\"http://127.0.0.1:8974/img.png\" style=\"display:block;width:60px;height:40px\"><a href=\"https://example.com/x?y=1\" style=\"display:block;height:60px;background:#ffff00\">out</a><a href=\"#bottom\" style=\"display:block;height:60px;background:#00ffff\">down</a><iframe src=\"http://127.0.0.1:8974/frame\" style=\"width:10px;height:10px\"></iframe><div style=\"height:3000px\"></div><p id=\"bottom\">bottom</p></body></html>");
    UXView* content = new UXView();
    gWin = new UXWindow();
    UXWindow* win = gWin;
    win.open((u8*)"HTML", UXGeom.make((i16)0, (i16)0, (i16)sw, (i16)sh), content);
    app.addWindow(win);
    content.addSubview(gHv, UXGeom.make((i16)0, (i16)60, (i16)sw, (i16)(sh - (i16)80)));
    win.tree.finalise();
    win.displayAll();
    ux_and_test_call_later((pointer)&nativeChecks, (i32)1500);
    }

void main(void)
    {
    gDriver = new UXAndroidDriver();
    ux_and_set_entry((pointer)&testBody);
    ux_and_shell_run();
    }
