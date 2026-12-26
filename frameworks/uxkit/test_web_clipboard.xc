// test_web_clipboard.xc -- UXPasteboard.general() on the web, in a real browser (run_web_clipboard.sh,
// headless Chrome, the worker run loop): a drawn text view's copy reaches the page as one copy of its
// text and its HTML (one ClipboardItem), and a picture written with setData goes with it as PNG.  The
// page keeps the last such copy for the test (ux_web_test_clip ops 5 and 6): the browser's clipboard
// itself needs a person's permission.  A browser reads the clipboard only asynchronously, so the
// general pasteboard reads back what the app wrote.
#import <Stdio.xc>
#import "UXWebDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXPasteboard.xc"
#import "UXTextView.xc"
#import "UXPngEncode.xc"
extern i32 ux_web_test_clip(i32 op, u8* s, u8* out, i32 cap);

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
bool has(u8* s, i32 from, i32 n, u8* p)
    {
    i32 m = (i32)UXStr.len(p);
    for (i32 i = from; i + m <= n; i = i + (i32)1)
        {
        i32 j = (i32)0;
        while (j < m && s[i + j] == p[j])
            {
            j = j + (i32)1;
            }
        if (j == m)
            {
            return true;
            }
        }
    return false;
    }

void main(void)
    {
    UXWebDriver* d = new UXWebDriver();
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    d.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)d);
    gApp = app;
    UXWindow* w = new UXWindow();
    w.open((u8*)"Clipboard", UXGeom.make((i16)0, (i16)0, (i16)340, (i16)180), new UXView());
    app.addWindow(w);

    UXTextView* src = new UXTextView();
    src.setText(String.withCString((u8*)"plain bold"));
    src.setSelectedRange(Range.make((i32)6, (i32)4));
    src.toggleBold();
    src.setSelectedRange(Range.make((i32)0, (i32)10));
    UXEvent* key = new UXEvent();
    key.key = (u16)'c';
    key.modifiers = gUXCommandModifier;
    src.keyDown(key);
    u8 buf[2048];
    i32 n = ux_web_test_clip((i32)5, (u8*)0, &buf[0], (i32)2048);
    i32 nul = (i32)0;
    while (nul < n && buf[nul] != (u8)0)
        {
        nul = nul + (i32)1;
        }
    Stdio.printf("  (the page got %d bytes: text %d, HTML %d)\n", n, nul, n - nul - (i32)1);
    ck(n > (i32)0 && nul == (i32)10 && has(&buf[0], (i32)0, nul, (u8*)"plain bold"), "a drawn text view's copy reaches the page with its text");
    ck(nul < n && has(&buf[0], nul + (i32)1, n, (u8*)"bold"), "...and its HTML, in the same copy");
    UXPasteboard* g = UXPasteboard.general();
    ck(g.hasType((u8*)UX_PB_HTML) && g.stringForType((u8*)UX_PB_HTML) != (u8*)0, "the general pasteboard reads back the HTML the app wrote");

    UXImage* im = UXImage.make((i32)3, (i32)1);
    im.px[0] = (u32)$FF112233;
    im.px[1] = (u32)$FF445566;
    im.px[2] = (u32)$FF778899;
    Data* png = UXPngEncode.encode(im);
    g.clearContents();
    g.writeText((u8*)"a picture");
    g.setData(png, (u8*)UX_PB_PNG);
    ck(ux_web_test_clip((i32)6, (u8*)0, (u8*)0, (i32)0) == (i32)png.length(), "setData's PNG reaches the page, beside the text");
    Data* back = g.dataForType((u8*)UX_PB_PNG);
    ck(back != (Data*)0 && back.length() == png.length(), "...and reads back from the general pasteboard");
    Array<String>* ts = g.types();
    ck(ts.count() == (u32)2, "types lists what the app wrote (text, picture)");
    Stdio.printf(gFails == (i32)0 ? "PASS: the clipboard's kinds (web)\n" : "FAIL: %d check(s)\n", gFails);
    }
