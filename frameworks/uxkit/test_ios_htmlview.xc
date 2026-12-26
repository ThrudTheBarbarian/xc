// test_ios_htmlview.xc — UXHTMLView on iOS: the page's text for the drawn view, then the sandboxed
// WKWebView: the page shows, its script does not run, a cid: image comes from the delegate, a link
// the user clicks goes to the delegate and is not followed, and nothing the page names on the network
// is reached, a preconnect and a clicked link included, and without the content rule list the page
// is shown as text (run_ios_htmlview.sh listens at UX_HTML_NET and checks no connection comes).
#import <Stdio.xc>
#import "UXIosDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXHTMLView.xc"
#import "UXGeometry.xc"
#import "UXString.xc"
#import "Data.xc"

extern i32 ux_ios_htmlview_has_rules(void);
extern i32 ux_ios_htmlview_eval(i32 handle, i32 node, u8* expr, u8* out, i32 cap);
extern i32 ux_ios_htmlview_click_link(i32 handle, i32 node, u8* selector);
extern void ux_ios_htmlview_test_rules_off(i32 off);
extern u8* getenv(u8* name);
extern void ux_ios_set_entry(pointer fn);
extern void ux_ios_shell_run(void);
extern void ux_ios_quit(i32 rc);
extern void ux_ios_test_watchdog(i32 ms, i32 rc);
extern void ux_ios_test_call_later(pointer fn, i32 ms);

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
bool streq(u8* a, u8* b)
    {
    i32 i = (i32)0;
    while (a[i] != (u8)0 && a[i] == b[i])
        {
        i = i + (i32)1;
        }
    return a[i] == b[i];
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
    u8 lastLink[256];
    void init(void)
        {
        asked = (i32)0;
        links = (i32)0;
        lastLink[0] = (u8)0;
        }
    UXHTMLResource* htmlViewResource(UXHTMLView* v, u8* url)
        {
        asked = asked + (i32)1;
        if (streq(url, (u8*)"cid:logo@test"))
            {
            return UXHTMLResource.withData(Data.withBytes(&gPng[0], (u32)67), (u8*)"image/png");
            }
        return (UXHTMLResource*)0;
        }
    void htmlViewLinkActivated(UXHTMLView* v, u8* url)
        {
        links = links + (i32)1;
        i32 i = (i32)0;
        while (url[i] != (u8)0 && i < (i32)255)
            {
            lastLink[i] = url[i];
            i = i + (i32)1;
            }
        lastLink[i] = (u8)0;
        }
    }

UXWindow* gWin;
UXHTMLView* gHv;
Parts* gParts;
u8* gNet;

void finish(void)
    {
    ux_ios_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }

void nativeChecks(void)
    {
    UXWindow* win = gWin;
    UXHTMLView* hv = gHv;
    Parts* parts = gParts;
    ck(hv.isNative(), "native: the backend made a web view");
    ck((i32)hv.kind() == (i32)UXKindHTMLView, "native: the node is an HTML view");
    ck(ux_ios_htmlview_has_rules() != (i32)0, "native: the content rule list blocking all but cid: and data: is installed");
    i32 h = win.handle;
    i32 n = (i32)hv.index;
    u8 out[512];
    ck(ux_ios_htmlview_eval(h, n, (u8*)"document.body.innerText", &out[0], (i32)512) != (i32)0 && has(&out[0], (u8*)"Hello & world"),
       "native: the page shows");
    String* seen = hv.evaluate((u8*)"document.body.innerText");
    ck(seen != (String*)0 && has(seen.cString(), (u8*)"Hello & world"), "UXHTMLView.evaluate reads the page, as text, with no backend call");
    ux_ios_htmlview_eval(h, n, (u8*)"document.title", &out[0], (i32)512);
    ck(!streq(&out[0], (u8*)"ran"), "native: the page's script does not run");
    ux_ios_htmlview_eval(h, n, (u8*)"String(document.getElementById('logo').naturalWidth)", &out[0], (i32)512);
    ck(streq(&out[0], (u8*)"1"), "native: a cid: image comes from the delegate");
    ux_ios_htmlview_eval(h, n, (u8*)"String(document.getElementById('missing').naturalWidth)", &out[0], (i32)512);
    ck(streq(&out[0], (u8*)"0"), "native: a cid: the delegate does not have fails");
    ux_ios_htmlview_eval(h, n, (u8*)"String(document.getElementById('far').naturalWidth)", &out[0], (i32)512);
    ck(streq(&out[0], (u8*)"0"), "native: a network image does not load");
    ck(parts.asked >= (i32)2, "native: the delegate was asked for the cid: parts");

    ux_ios_htmlview_click_link(h, n, (u8*)"#out");
    ck(parts.links == (i32)1 && streq(&parts.lastLink[0], (u8*)"https://example.com/x?y=1"), "native: a clicked link goes to the delegate");
    ux_ios_htmlview_eval(h, n, (u8*)"location.href", &out[0], (i32)512);
    ck(streq(&out[0], (u8*)"about:blank"), "native: the link is not followed");
    ux_ios_htmlview_click_link(h, n, (u8*)"#inpage");
    ck(parts.links == (i32)1, "native: a link to a place in the page stays in the page");
    if (parts.links != (i32)1)
        {
        Stdio.printf("  (links %d, last %s)\n", parts.links, &parts.lastLink[0]);
        }

    // the two ways a page reached a server while every load was blocked: WebKit connecting to a clicked
    // link's server while the hook was still being asked, and <link rel=preconnect>, which no policy
    // stops.  The runner's listener must see no connection from this page either.
    u8* lp = UXStr.append(UXStr.append(UXStr.append(UXStr.append(UXStr.append(UXStr.append(UXStr.append(
        (u8*)"<html><head><link rel=\"preconnect\" href=\"", gNet), (u8*)"\"><link rel=\"dns-prefetch\" href=\""), gNet),
        (u8*)"\"><LINK rel=\"prefetch\" href=\""), gNet), (u8*)"prefetch\"></head><body><p>Links</p><a id=\"net\" href=\""),
        UXStr.append(gNet, (u8*)"clicked\">a link to the listener</a></body></html>"));
    hv.setHTML(lp);
    ux_ios_htmlview_eval(h, n, (u8*)"String(document.querySelectorAll('link').length)", &out[0], (i32)512);
    ck(streq(&out[0], (u8*)"0"), "links: a page has no <link> left, in any case");
    i32 linksBefore = parts.links;
    ux_ios_htmlview_click_link(h, n, (u8*)"#net");
    ck(parts.links == linksBefore + (i32)1 && has(&parts.lastLink[0], (u8*)"clicked"), "links: a clicked link to a server goes to the delegate");
    ux_ios_htmlview_eval(h, n, (u8*)"location.href", &out[0], (i32)512);
    ck(streq(&out[0], (u8*)"about:blank"), "links: ...and is not followed");

    // without the content rule list no page is shown: its text, under the app's note
    ux_ios_htmlview_test_rules_off((i32)1);
    UXHTMLView.setTextNote((u8*)"Shown as text.");
    hv.setHTML((u8*)"<p>Plain <b>words</b></p><img src=\"cid:logo@test\">");
    ux_ios_htmlview_eval(h, n, (u8*)"String(document.querySelectorAll('pre').length)+'|'+String(document.querySelectorAll('img,b').length)+'|'+document.body.innerText",
                       &out[0], (i32)512);
    ck(UXHTMLView.starts(&out[0], (u8*)"1|0|") && has(&out[0], (u8*)"Shown as text.") && has(&out[0], (u8*)"Plain words"),
       "rules: without the list the page's text is shown, as text, under the note");
    ux_ios_htmlview_test_rules_off((i32)0);
    gUXHTMLTextNote = (String*)0;

    // a second page replaces the first
    hv.setHTML((u8*)"<p>Second</p>");
    ux_ios_htmlview_eval(h, n, (u8*)"document.body.innerText", &out[0], (i32)512);
    ck(has(&out[0], (u8*)"Second") && !has(&out[0], (u8*)"Hello"), "native: setHTML replaces the page");

    Stdio.printf(gFails == (i32)0 ? "PASS: UXHTMLView on iOS\n" : "FAIL: %d check(s)\n", gFails);
    ux_ios_test_call_later((pointer)&finish, (i32)300);
    }

void testBody(void)
    {
    ux_ios_test_watchdog((i32)60000, (i32)2);
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.running = true;
    gApp = app;

    u8* net = getenv((u8*)"UX_HTML_NET"); // a server whose log must stay empty, e.g. http://host:port/
    if (net == (u8*)0)
        {
        net = (u8*)"http://127.0.0.1:9/";
        }
    gNet = net;

    // ---- the page's text, for a backend with no web view ----
    gHv = new UXHTMLView();
    gParts = new Parts();
    UXHTMLView* hv = gHv;
    Parts* parts = gParts;
    hv.setDelegate(parts);
    u8* page = UXStr.append(UXStr.append(UXStr.append(UXStr.append(UXStr.append(UXStr.append(UXStr.append(UXStr.append(
        (u8*)"<html><head><meta http-equiv=\"refresh\" content=\"0; url=", net), (u8*)"refresh\"><link rel=\"stylesheet\" href=\""), net),
        (u8*)"style.css\"><script>document.title='ran';</script></head><body><p>Hello &amp; <b>world</b></p><img id=\"logo\" src=\"cid:logo@test\"><img id=\"missing\" src=\"cid:nope@test\"><img id=\"far\" src=\""), net),
        (u8*)"img.png\"><iframe src=\""), net), (u8*)"frame\"></iframe><p id=\"top\"><a id=\"out\" href=\"https://example.com/x?y=1\">a link</a> <a id=\"inpage\" href=\"#top\">top</a></p></body></html>");
    hv.setHTML(page);
    ck(has(hv.text(), (u8*)"Hello & world"), "text: the drawn view's text has the body");
    ck(!has(hv.text(), (u8*)"document.title"), "text: script bodies are dropped");
    ck(UXHTMLView.starts(hv.documentBytes(), (u8*)"<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'"),
       "text: the page starts with the policy");

    UXView* content = new UXView();
    gWin = new UXWindow();
    UXWindow* win = gWin;
    win.open((u8*)"HTML", UXGeom.make((i16)0, (i16)0, (i16)sw, (i16)sh), content);
    app.addWindow(win);
    content.addSubview(hv, UXGeom.make((i16)10, (i16)60, (i16)360, (i16)500));
    win.tree.finalise();
    win.displayAll();
    ux_ios_test_call_later((pointer)&nativeChecks, (i32)800);
    }

void main(void)
    {
    gDriver = new UXIosDriver();
    ux_ios_set_entry((pointer)&testBody);
    ux_ios_shell_run();
    }
