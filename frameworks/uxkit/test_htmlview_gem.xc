// test_htmlview_gem.xc — UXHTMLView where the backend has no web view (GEM here; Windows without
// WebView2 and Linux without WebKitGTK the same): the page goes into a read-only UXTextView, so its
// text is broken to the width, scrolls, keeps its styles, and a click on a link goes to the
// delegate, not followed.
#import <Stdio.xc>
#import "UXApplication.xc"
#import "UXGemDriver.xc"
#import "UXHTMLView.xc"
#import "UXBoot.xc"

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }

class Links : Object<UXHTMLViewDelegate>
    {
    i32 count;
    bool right;
    void htmlViewLinkActivated(UXHTMLView* v, u8* url)
        {
        count = count + (i32)1;
        right = UXStr.same(url, (u8*)"https://example.com/a");
        }
    }

class Controller : Object<UXApplicationDelegate>
    {
    UXWindow* win;
    UXHTMLView* hv;
    Links* links;

    // A press followed to its release, as a person's (UXWindow.scriptDragTo): with drag, it moves away first.
    void click(i32 x, i32 y, bool drag)
        {
        if (drag)
            {
            win.scriptDragTo(x + (i32)60, y + (i32)20);
            win.scriptDragRelease(x + (i32)120, y + (i32)40);
            }
        else
            {
            win.scriptDragRelease(x, y);
            }
        UXEvent* e = new UXEvent();
        e.kind = (u8)UXEventMouseDown;
        e.x = (i16)x;
        e.y = (i16)y;
        win.dispatchMouse(e);
        }

    i32 applicationDidStart(UXApplication* a)
        {
        i32 sw = a.screenWidth();
        i32 sh = a.screenHeight();
        UXView* content = new UXView();
        win = new UXWindow();
        a.addWindow(win);
        win.open("html", UXGeom.make((i16)2, (i16)2, (i16)(sw - (i32)4), (i16)(sh - (i32)4)), content);
        hv = new UXHTMLView();
        links = new Links();
        hv.setDelegate(links);
        String* page = String.withCString((u8*)"<p><a href=\"https://example.com/a\">Link</a> and <b>bold</b> words that run on well past the width of the view, so that the text has to be broken into lines.</p>");
        for (i32 i = (i32)0; i < (i32)60; i = i + (i32)1)
            {
            page.appendCString((u8*)"<p>Another paragraph to make the page taller than the view.</p>");
            }
        hv.setHTML(page.cString());
        content.addSubview(hv, UXGeom.make((i16)8, (i16)8, (i16)240, (i16)160));
        win.tree.finalise();
        win.displayAll();
        ck((i32)hv.kind() == (i32)UXKindView, "GEM has no web view: the page is drawn");
        UXTextView* tv = hv.drawn;
        ck(tv != (UXTextView*)0, "the page is shown in a text view");
        if (tv == (UXTextView*)0)
            {
            Stdio.printf("FAIL: %d check(s)\n", gFails);
            a.stop();
            return (i32)0;
            }
        ck(tv.frame().w == (i16)240 && tv.frame().h == (i16)160, "...filling the HTML view");
        ck(UXStr.same(tv.text().cString(), UXHTMLText.plainText(UXHTMLText.toAttributed(page.cString())).cString()), "...with the page's text");
        ck(UXTextStyle.at(tv.attributedText(), (i32)9).bold, "...and its styles");
        ck(tv.drawnLines().count() > (u32)61, "the first paragraph is broken into lines at the view's width");
        ck(tv.contentHeight() > (i32)160, "the page is taller than the view: it scrolls");

        UXRect f = tv.absoluteFrame();
        self.click((i32)f.x + (i32)UX_TV_PAD + (i32)4, (i32)f.y + (i32)UX_TV_PAD + (i32)4, true);
        ck(links.count == (i32)0, "a drag from the link selects, it does not activate it");
        self.click((i32)f.x + (i32)UX_TV_PAD + (i32)4, (i32)f.y + (i32)UX_TV_PAD + (i32)4, false);
        ck(links.count == (i32)1 && links.right, "a click on the link goes to the delegate with its address");
        self.click((i32)f.x + (i32)UX_TV_PAD + (i32)150, (i32)f.y + (i32)UX_TV_PAD + (i32)4, false);
        ck(links.count == (i32)1, "a click on plain text does not");

        hv.setHTML((u8*)"<p>Second</p>");
        ck(UXStr.same(tv.text().cString(), (u8*)"Second"), "setHTML replaces the page in the same text view");
        win.displayAll();

        Stdio.printf(gFails == (i32)0 ? "PASS: UXHTMLView without a web view\n" : "FAIL: %d check(s)\n", gFails);
        a.stop();
        return (i32)0;
        }
    }

void main(void)
    {
    if (!UXBoot.ensureWindowServer())
        {
        Stdio.printf("no gemd\n");
        return;
        }
    gDriver = new UXGemDriver();
    UXApplication* app = new UXApplication();
    Controller* c = new Controller();
    app.setDelegate(c);
    app.run();
    }
