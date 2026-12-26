// test_appkit_htmlview.xc — UXHTMLView on AppKit: the page's text for the drawn view, then the
// sandboxed WKWebView: the page shows, its script does not run, a cid: image comes from the delegate,
// a link the user clicks goes to the delegate and is not followed, and nothing the page names on the
// network is reached, a preconnect and a clicked link included, and without the content rule list the page
// is shown as text (run_appkit_htmlview.sh listens at UX_HTML_NET and checks no connection comes).
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXHTMLView.xc"
#import "UXGeometry.xc"
#import "UXString.xc"
#import "Data.xc"

extern i32 ux_ak_htmlview_has_rules(void);
extern i32 ux_ak_htmlview_eval(i32 handle, i32 node, u8* expr, u8* out, i32 cap);
extern i32 ux_ak_htmlview_click_link(i32 handle, i32 node, u8* selector);
extern void ux_ak_htmlview_test_rules_off(i32 off);
extern u8* getenv(u8* name);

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

void main(void)
    {
    ux_ak_set_capture((i32)1);
    UXAppKitDriver* d = new UXAppKitDriver();
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    d.boot(&sw, &sh);

    u8* net = getenv((u8*)"UX_HTML_NET"); // a server whose log must stay empty, e.g. http://host:port/
    if (net == (u8*)0)
        {
        net = (u8*)"http://127.0.0.1:9/";
        }

    // ---- the page's text, for a backend with no web view ----
    UXHTMLView* hv = new UXHTMLView();
    Parts* parts = new Parts();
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

    // ---- the native view ----
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"HTML", UXGeom.make((i16)0, (i16)0, (i16)500, (i16)400), content);
    content.addSubview(hv, UXGeom.make((i16)10, (i16)10, (i16)480, (i16)380));
    win.tree.finalise();
    win.displayAll();
    ck(hv.isNative(), "native: the backend made a web view");
    ck((i32)hv.kind() == (i32)UXKindHTMLView, "native: the node is an HTML view");
    ck(ux_ak_htmlview_has_rules() != (i32)0, "native: the content rule list blocking all but cid: and data: is installed");
    i32 h = win.handle;
    i32 n = (i32)hv.index;
    u8 out[512];
    ck(ux_ak_htmlview_eval(h, n, (u8*)"document.body.innerText", &out[0], (i32)512) != (i32)0 && has(&out[0], (u8*)"Hello & world"),
       "native: the page shows");
    String* seen = hv.evaluate((u8*)"document.body.innerText");
    ck(seen != (String*)0 && has(seen.cString(), (u8*)"Hello & world"), "UXHTMLView.evaluate reads the page, as text, with no backend call");
    ux_ak_htmlview_eval(h, n, (u8*)"document.title", &out[0], (i32)512);
    ck(!streq(&out[0], (u8*)"ran"), "native: the page's script does not run");
    ux_ak_htmlview_eval(h, n, (u8*)"String(document.getElementById('logo').naturalWidth)", &out[0], (i32)512);
    ck(streq(&out[0], (u8*)"1"), "native: a cid: image comes from the delegate");
    ux_ak_htmlview_eval(h, n, (u8*)"String(document.getElementById('missing').naturalWidth)", &out[0], (i32)512);
    ck(streq(&out[0], (u8*)"0"), "native: a cid: the delegate does not have fails");
    ux_ak_htmlview_eval(h, n, (u8*)"String(document.getElementById('far').naturalWidth)", &out[0], (i32)512);
    ck(streq(&out[0], (u8*)"0"), "native: a network image does not load");
    ck(parts.asked >= (i32)2, "native: the delegate was asked for the cid: parts");

    ux_ak_htmlview_click_link(h, n, (u8*)"#out");
    ck(parts.links == (i32)1 && streq(&parts.lastLink[0], (u8*)"https://example.com/x?y=1"), "native: a clicked link goes to the delegate");
    ux_ak_htmlview_eval(h, n, (u8*)"location.href", &out[0], (i32)512);
    ck(streq(&out[0], (u8*)"about:blank"), "native: the link is not followed");
    ux_ak_htmlview_click_link(h, n, (u8*)"#inpage");
    ck(parts.links == (i32)1, "native: a link to a place in the page stays in the page");
    if (parts.links != (i32)1)
        {
        Stdio.printf("  (links %d, last %s)\n", parts.links, &parts.lastLink[0]);
        }

    // the two ways a page reached a server while every load was blocked: WebKit connecting to a clicked
    // link's server while the hook was still being asked, and <link rel=preconnect>, which no policy
    // stops.  The runner's listener must see no connection from this page either.
    u8* lp = UXStr.append(UXStr.append(UXStr.append(UXStr.append(UXStr.append(UXStr.append(UXStr.append(
        (u8*)"<html><head><link rel=\"preconnect\" href=\"", net), (u8*)"\"><link rel=\"dns-prefetch\" href=\""), net),
        (u8*)"\"><LINK rel=\"prefetch\" href=\""), net), (u8*)"prefetch\"></head><body><p>Links</p><a id=\"net\" href=\""),
        UXStr.append(net, (u8*)"clicked\">a link to the listener</a></body></html>"));
    hv.setHTML(lp);
    ux_ak_htmlview_eval(h, n, (u8*)"String(document.querySelectorAll('link').length)", &out[0], (i32)512);
    ck(streq(&out[0], (u8*)"0"), "links: a page has no <link> left, in any case");
    i32 linksBefore = parts.links;
    ux_ak_htmlview_click_link(h, n, (u8*)"#net");
    ck(parts.links == linksBefore + (i32)1 && has(&parts.lastLink[0], (u8*)"clicked"), "links: a clicked link to a server goes to the delegate");
    ux_ak_htmlview_eval(h, n, (u8*)"location.href", &out[0], (i32)512);
    ck(streq(&out[0], (u8*)"about:blank"), "links: ...and is not followed");

    // without the content rule list no page is shown: its text, under the app's note
    ux_ak_htmlview_test_rules_off((i32)1);
    UXHTMLView.setTextNote((u8*)"Shown as text.");
    hv.setHTML((u8*)"<p>Plain <b>words</b></p><img src=\"cid:logo@test\">");
    ux_ak_htmlview_eval(h, n, (u8*)"String(document.querySelectorAll('pre').length)+'|'+String(document.querySelectorAll('img,b').length)+'|'+document.body.innerText",
                       &out[0], (i32)512);
    ck(UXHTMLView.starts(&out[0], (u8*)"1|0|") && has(&out[0], (u8*)"Shown as text.") && has(&out[0], (u8*)"Plain words"),
       "rules: without the list the page's text is shown, as text, under the note");
    ux_ak_htmlview_test_rules_off((i32)0);
    gUXHTMLTextNote = (String*)0;

    // a second page replaces the first
    hv.setHTML((u8*)"<p>Second</p>");
    ux_ak_htmlview_eval(h, n, (u8*)"document.body.innerText", &out[0], (i32)512);
    ck(has(&out[0], (u8*)"Second") && !has(&out[0], (u8*)"Hello"), "native: setHTML replaces the page");

    // a window snapshot shows the page (the web view draws out of process; the snapshot composites it),
    // even one set just before the capture, still loading
    // (a page of twelve lines, so its ink reaches far below the one line of the page before it)
    hv.setHTML((u8*)"<p>1</p><p>2</p><p>3</p><p>4</p><p>5</p><p>6</p><p>7</p><p>8</p><p>9</p><p>10</p><p>11</p><p>Twelve</p>");
    UXImage* shot = win.snapshot((UXRect*)0);
    i32 ink = (i32)0;
    for (i32 y = (i32)200; shot != (UXImage*)0 && y < (i32)380 && y < shot.h; y = y + (i32)1)
        {
        for (i32 x = (i32)10; x < (i32)200 && x < shot.w; x = x + (i32)1)
            {
            u32 p = shot.pixelRaw(x, y);
            if (((p >> (u32)8) & (u32)255) < (u32)100 && (p & (u32)255) < (u32)100)
                {
                ink = ink + (i32)1;
                }
            }
        }
    Stdio.printf("  (snapshot: %d dark pixels where the new page's later lines are)\n", ink);
    ck(ink > (i32)20, "native: a window snapshot shows the web view's page, a page still loading included");

    // finding text (UXFindable): marks in the page, the current one stronger and scrolled to, all gone after
    Stdio.printf("-- finding text in the page\n");
    String* fp = String.withCString((u8*)"<p>A needle near the top.</p>");
    for (i32 k = (i32)0; k < (i32)60; k = k + (i32)1)
        {
        fp.append(String.withCString((u8*)"<p>filler line</p>"));
        }
    fp.append(String.withCString((u8*)"<p>NEEDLE and <b>needle</b> far down.</p>"));
    hv.setHTML(fp.cString());
    String* before = hv.evaluate((u8*)"document.body.innerText");
    UXFindable* hf = (UXFindable*)hv;
    ck(hf.find((u8*)"needle", true, false) == (i32)3 && hf.currentMatch() == (i32)1, "find: 3 matches in any case, the first current");
    String* marks = hv.evaluate((u8*)"String(document.querySelectorAll('mark[data-uxf]').length)");
    ck(marks != (String*)0 && marks.equals(String.withCString((u8*)"3")), "...each marked in the page");
    String* cur = hv.evaluate((u8*)"(function(){var m=document.querySelectorAll('mark[data-uxf]');return m[0].style.backgroundColor+'|'+m[1].style.backgroundColor;})()");
    ck(cur != (String*)0 && cur.hasPrefix(String.withCString((u8*)"rgb(255, 150, 0)|")) && !cur.hasSuffix(String.withCString((u8*)"rgb(255, 150, 0)")),
       "...the current one stronger");
    hf.findNext();
    String* sy = hv.evaluate((u8*)"String(Math.round(window.scrollY))");
    ck(hf.currentMatch() == (i32)2 && sy != (String*)0 && !sy.equals(String.withCString((u8*)"0")), "next: the second, scrolled to (far down)");
    ck(hf.matchCount() == (i32)3 && hf.findNext() == (i32)3 && hf.findNext() == (i32)1, "next twice: the third, then round to the first");
    ck(hf.find((u8*)"needle", true, true) == (i32)2, "match case: 2");
    hf.clearFind();
    String* after = hv.evaluate((u8*)"document.body.innerText");
    String* left = hv.evaluate((u8*)"String(document.querySelectorAll('mark[data-uxf]').length)");
    ck(left != (String*)0 && left.equals(String.withCString((u8*)"0")) && after != (String*)0 && before != (String*)0 && after.equals(before),
       "clearFind: no marks left, the page's text as it was");

    if (gFails == (i32)0)
        {
        Stdio.printf("PASS: UXHTMLView on AppKit\n");
        }
    else
        {
        Stdio.printf("FAIL: %d check(s)\n", gFails);
        }
    }
