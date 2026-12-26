// test_win32_htmlview.xc — UXHTMLView on Windows: a sandboxed WebView2, started without the loader
// DLL, run in the desktop session (tools/win_desktop_run.sh).  The page is read back and its links
// clicked through the host's ExecuteScript (page script is off; the host's runs, and returns JSON).
// run_win32_htmlview.sh serves a canary on the Mac, named here through the generated htmlnet.h.xc,
// which the page names in an image, a style sheet, a frame and a refresh, and checks its log stays
// empty.
#import <Stdio.xc>
#import "UXWin32Driver.xc"
#import "UXWin32.h.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXHTMLView.xc"
#import "UXGeometry.xc"
#import "UXString.xc"
#import "Data.xc"
#import "htmlnet.h.xc" // #define UX_HTML_HOSTPORT "host:port" (no // in a #define: it starts a comment)


i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
bool has(u8* s, u8* p)
    {
    i32 i = (i32)0;
    while (s[i] != (u8)0)
        {
        if (UXHTMLView.starts(&s[i], p))
            {
            return true;
            }
        i = i + (i32)1;
        }
    return false;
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
    bool rightLink;
    bool clicked; // the last link was the one to the listener (…/clicked)
    void init(void)
        {
        clicked = false;
        asked = (i32)0;
        links = (i32)0;
        rightLink = false;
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
        rightLink = UXHTMLView.same(url, (u8*)"https://example.com/x?y=1");
        clicked = has(url, (u8*)"clicked");
        Stdio.printf("  (link %s)\n", url);
        }
    }

Parts* gParts;
UXHTMLView* gHv;

// A click on the element with this id, dispatched through the host's ExecuteScript, which WebView2
// counts as the user's (IsUserInitiated): the same path a real click takes.  Real mouse input would
// need the Windows desktop unlocked, which a test run cannot count on.
void clickOn(i32 id, u8* name)
    {
    u8 out[64];
    w2Eval(id, UXStr.append(UXStr.append((u8*)"document.getElementById('", name), (u8*)"').click(); 1"), &out[0], (i32)64);
    w2Pump((i32)1000);
    }

class Delegate : Object<UXApplicationDelegate>
    {
    UXWin32Driver* drv;
    i32 applicationDidStart(UXApplication* app)
        {
        u8* net = UXStr.append(UXStr.append((u8*)"http://", (u8*)UX_HTML_HOSTPORT), (u8*)"/");
        gHv = new UXHTMLView();
        gParts = new Parts();
        gHv.setDelegate(gParts);
        u8* page = UXStr.append(UXStr.append(UXStr.append(UXStr.append(UXStr.append(UXStr.append(UXStr.append(UXStr.append(
            (u8*)"<html><head><meta http-equiv=\"refresh\" content=\"2; url=", net), (u8*)"refresh\"><link rel=\"stylesheet\" href=\""), net),
            (u8*)"style.css\"><script>document.title='ran';</script></head><body><p id=\"top\">Hello &amp; <b>world</b></p><img id=\"logo\" src=\"cid:logo@test\"><img id=\"missing\" src=\"cid:nope@test\"><img id=\"far\" src=\""), net),
            (u8*)"img.png\"><iframe src=\""), net), (u8*)"frame\"></iframe><p><a id=\"out\" href=\"https://example.com/x?y=1\" style=\"font-size:40px\">a link</a></p><p><a id=\"inpage\" href=\"#top\" style=\"font-size:40px\">top</a></p></body></html>");
        gHv.setHTML(page);
        ck(drv.htmlViewAvailable() != (i32)0, "the WebView2 runtime is found from the registry");
        ck((i32)gHv.kind() == (i32)UXKindHTMLView, "the node is an HTML view");
        UXView* content = new UXView();
        UXWindow* win = new UXWindow();
        win.open((u8*)"HTML", UXGeom.make((i16)60, (i16)60, (i16)500, (i16)420), content);
        app.addWindow(win);
        content.addSubview(gHv, UXGeom.make((i16)10, (i16)10, (i16)480, (i16)400));
        win.tree.finalise();
        win.displayAll();
        pointer top = drv.windowNative(win.handle);
        SetForegroundWindow(top);
        i32 id = win.handle * (i32)4096 + (i32)gHv.index;
        for (i32 t = (i32)0; t < (i32)300 && w2Ready(id) == (i32)0; t = t + (i32)1)
            {
            w2Pump((i32)50);
            }
        ck(w2Ready(id) != (i32)0, "the environment and the controller come up");
        u8 out[512];
        ck(w2Eval(id, (u8*)"document.body.innerText", &out[0], (i32)512) != (i32)0 && has(&out[0], (u8*)"Hello & world"), "the page shows");
        w2Eval(id, (u8*)"document.title", &out[0], (i32)512);
        ck(!has(&out[0], (u8*)"ran"), "the page's script does not run");
        w2Eval(id, (u8*)"document.getElementById('logo').naturalWidth", &out[0], (i32)512);
        ck(UXHTMLView.same(&out[0], (u8*)"1"), "a cid: image comes from the delegate");
        w2Eval(id, (u8*)"document.getElementById('missing').naturalWidth", &out[0], (i32)512);
        ck(UXHTMLView.same(&out[0], (u8*)"0"), "a cid: the delegate does not have fails");
        w2Eval(id, (u8*)"document.getElementById('far').naturalWidth", &out[0], (i32)512);
        ck(UXHTMLView.same(&out[0], (u8*)"0"), "a network image does not load");
        ck(gParts.asked == (i32)2, "the delegate was asked for each cid: part once");

        clickOn(id, (u8*)"out");
        ck(gParts.links == (i32)1 && gParts.rightLink, "a clicked link goes to the delegate with its address");
        w2Eval(id, (u8*)"document.getElementById('out') ? 1 : 0", &out[0], (i32)512);
        ck(UXHTMLView.same(&out[0], (u8*)"1"), "the clicked link is not followed");
        clickOn(id, (u8*)"inpage");
        ck(gParts.links == (i32)1, "a link to a place in the page does not reach the delegate");
        w2Eval(id, (u8*)"location.hash", &out[0], (i32)512);
        ck(has(&out[0], (u8*)"#top"), "a link to a place in the page scrolls to it");

        // the two ways a page reached a server while every load was answered here: a browser connecting
        // to a clicked link's server while the app was still being asked, and <link rel=preconnect>, which
        // no policy stops.  The runner's listener must see no connection from this page either.
        u8* lp = UXStr.append(UXStr.append(UXStr.append(UXStr.append(UXStr.append(UXStr.append(UXStr.append(
            (u8*)"<html><head><link rel=\"preconnect\" href=\"", net), (u8*)"\"><link rel=\"dns-prefetch\" href=\""), net),
            (u8*)"\"><LINK rel=\"prefetch\" href=\""), net), (u8*)"prefetch\"></head><body><p>Links</p><a id=\"net\" style=\"font-size:40px\" href=\""),
            UXStr.append(net, (u8*)"clicked\">a link to the listener</a></body></html>"));
        gHv.setHTML(lp);
        w2Pump((i32)800);
        w2Eval(id, (u8*)"String(document.querySelectorAll('link').length)", &out[0], (i32)512);
        ck(has(&out[0], (u8*)"0"), "links: a page has no <link> left, in any case");
        i32 linksBefore = gParts.links;
        clickOn(id, (u8*)"net");
        ck(gParts.links == linksBefore + (i32)1 && gParts.clicked, "links: a clicked link to a server goes to the delegate");
        w2Eval(id, (u8*)"document.getElementById('net') ? 1 : 0", &out[0], (i32)512);
        ck(UXHTMLView.same(&out[0], (u8*)"1"), "links: ...and is not followed");

        gHv.setHTML((u8*)"<p>Second</p>");
        w2Pump((i32)500);
        w2Eval(id, (u8*)"document.body.innerText", &out[0], (i32)512);
        ck(has(&out[0], (u8*)"Second") && !has(&out[0], (u8*)"Hello"), "setHTML replaces the page");
        Stdio.printf(gFails == (i32)0 ? "PASS: UXHTMLView on Windows\n" : "FAIL: %d check(s)\n", gFails);
        PostQuitMessage((i32)0);
        return (i32)0;
        }
    }
void main(void)
    {
    UXWin32Driver* d = new UXWin32Driver();
    gDriver = d;
    Delegate* del = new Delegate();
    del.drv = d;
    UXApplication* app = new UXApplication();
    app.setDelegate(del);
    app.run();
    }
