// test_gtk_print.xc — UXPrint on GTK 4 (run_gtk_linux.sh test_gtk_print, Xvfb): an HTML page through
// WebKitGTK's print operation and a drawn view through GtkPrintOperation, each saved as a PDF (no
// dialog); the page's cid: image is asked of the provider and the job reports printed.  No pdftotext on
// the host: the PDFs are checked by header and page objects.  Skips where
// WebKitGTK is not installed.
#import <Stdio.xc>
#import "UXGtkDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXPrint.xc"
#import "Files.xc"
extern i32 ux_gtk_has_webkit(void);

u8 gPng[67] = {0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
               0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, 0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
               0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
               0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
               0x42, 0x60, 0x82};

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
bool has(u8* s, u8* sub)
    {
    for (i32 i = (i32)0; s[i] != (u8)0; i = i + (i32)1)
        {
        i32 j = (i32)0;
        while (sub[j] != (u8)0 && s[i + j] == sub[j])
            {
            j = j + (i32)1;
            }
        if (sub[j] == (u8)0)
            {
            return true;
            }
        }
    return false;
    }
// A PDF file's pages ("/Type /Page" objects, not "/Pages"), or -1 when it is not a PDF
i32 pdfPages(u8* path)
    {
    Data* d = Files.readData(String.withCString(path));
    if (d == (Data*)0 || d.length() < (u32)8)
        {
        return (i32)-1;
        }
    u8* b = d.bytes();
    if (b[0] != (u8)37 || b[1] != (u8)80 || b[2] != (u8)68 || b[3] != (u8)70)
        {
        return (i32)-1;
        }
    i32 n = (i32)0;
    u8* key = (u8*)"/Type /Page";
    for (u32 i = (u32)0; i + (u32)12 < d.length(); i = i + (u32)1)
        {
        u32 j = (u32)0;
        while (j < (u32)11 && b[i + j] == key[j])
            {
            j = j + (u32)1;
            }
        if (j == (u32)11 && b[i + (u32)11] != (u8)115)
            {
            n = n + (i32)1;
            }
        }
    return n;
    }
class Parts : Object<UXHTMLViewDelegate>
    {
    i32 asked;
    i32 printed;
    UXHTMLResource* htmlViewResource(UXHTMLView* v, u8* url)
        {
        asked = asked + (i32)1;
        if (has(url, (u8*)"cid:logo@test"))
            {
            return UXHTMLResource.withData(Data.withBytes(&gPng[0], (u32)67), (u8*)"image/png");
            }
        return (UXHTMLResource*)0;
        }
    void done(i32 result)
        {
        printed = printed + (result == (i32)1 ? (i32)1 : (i32)100);
        }
    }
class Sheet : UXView
    {
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        g.fillRectRGB(self.bounds(), (i32)255, (i32)255, (i32)255);
        g.fillRectRGB(UXGeom.make((i16)20, (i16)20, (i16)100, (i16)40), (i32)0, (i32)90, (i32)200);
        }
    }
void main(void)
    {
    UXGtkDriver* d = new UXGtkDriver();
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    if (!d.boot(&sw, &sh))
        {
        Stdio.printf("SKIP: no display\n");
        return;
        }
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)d);
    gApp = app;
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Codes", UXGeom.make((i16)40, (i16)40, (i16)300, (i16)200), content);
    app.addWindow(win);
    Sheet* sheet = new Sheet();
    content.addSubview(sheet, UXGeom.make((i16)10, (i16)10, (i16)280, (i16)180));
    win.displayAll();
    Parts* parts = new Parts();
    if (ux_gtk_has_webkit() == (i32)0)
        {
        Stdio.printf("  (no WebKitGTK here: the HTML part is skipped)\n");
        }
    else
        {
        u8* page = (u8*)"<html><body><h1>Quarterly report</h1><p>Hello from the reader.</p><img src=\"cid:logo@test\"></body></html>";
        u8* pdf = (u8*)"/tmp/ux-print-message.pdf";
        Files.writeText(String.withCString(pdf), String.withCString("x")); // a job that writes nothing fails the header check
        ck(UXPrint.htmlTo(page, (u8*)"Message", parts, &parts.done, pdf), "an HTML page prints (to a PDF, no dialog)");
        i32 pages = pdfPages(pdf);
        Stdio.printf("  (%d page(s))\n", pages);
        ck(pages >= (i32)1, "...a PDF of its page(s)");
        ck(parts.asked >= (i32)1, "...its cid: image asked of the provider");
        ck(parts.printed == (i32)1, "...and the job reports printed");
        }
    u8* vpdf = (u8*)"/tmp/ux-print-codes.pdf";
    Files.writeText(String.withCString(vpdf), String.withCString("x"));
    bool vok = UXPrint.viewToPDF(sheet, vpdf);
    i32 vpages = pdfPages(vpdf);
    Stdio.printf("  (view: printed %d, %d page(s))\n", vok ? 1 : 0, vpages);
    // cairo's PDF writer packs its page objects into compressed object streams, out of a byte search's
    // reach: a real PDF of some size is what is checked here (the HTML page's writer leaves them visible)
    Data* vd = Files.readData(String.withCString(vpdf));
    ck(vok && vpages >= (i32)0 && vd != (Data*)0 && vd.length() > (u32)500, "a drawn view prints (a PDF)");
    Stdio.printf(gFails == (i32)0 ? "PASS: printing (GTK)\n" : "FAIL: %d check(s)\n", gFails);
    }
