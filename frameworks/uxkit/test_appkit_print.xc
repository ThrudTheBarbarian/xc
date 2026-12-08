// test_appkit_print.xc — UXPrint on AppKit, through the system's print operation saving PDFs (no
// dialog): an HTML page prints with its text, its cid: image asked of the provider, and nothing fetched
// (a remote image and style sheet name a canary port that must stay silent); a drawn view prints as
// one page; each job reports printed.
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXPrint.xc"
#import "Files.xc"
void ux_ak_set_capture(i32 on);
i32 ux_ak_test_pdf_text(u8* path, u8* out, i32 cap);
u8* getenv(u8* name);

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
    ux_ak_set_capture((i32)1);
    UXAppKitDriver* d = new UXAppKitDriver();
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    d.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)d);
    gApp = app;
    u8* dir = getenv((u8*)"UX_PRINT_DIR");
    if (dir == (u8*)0)
        {
        dir = (u8*)"/tmp";
        }
    Parts* parts = new Parts();
    u8* pdf = UXStr.append(dir, (u8*)"/message.pdf");
    u8* page = (u8*)"<html><head><link rel=\"stylesheet\" href=\"http://127.0.0.1:8975/style.css\"></head><body><h1>Quarterly report</h1><p>Hello from the reader.</p><img src=\"cid:logo@test\"><img src=\"http://127.0.0.1:8975/track.png\"></body></html>";
    ck(UXPrint.htmlToPDF(page, pdf, parts), "an HTML page prints (to a PDF, no dialog)");
    u8 out[2048];
    i32 pages = ux_ak_test_pdf_text(pdf, &out[0], (i32)2048);
    Stdio.printf("  (%d page(s); text: %s)\n", pages, &out[0]);
    ck(pages >= (i32)1 && has(&out[0], (u8*)"Quarterly report") && has(&out[0], (u8*)"Hello from the reader"), "...with its text");
    ck(parts.asked >= (i32)1, "...its cid: image asked of the provider");
    // the whole path with a done callback: the job reports printed
    u8* pdf2 = UXStr.append(dir, (u8*)"/again.pdf");
    ck(UXPrint.htmlTo(page, (u8*)"Again", parts, &parts.done, pdf2) && parts.printed == (i32)1, "a job reports printed to its done callback");

    // a drawn view, as its window shows it
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Codes", UXGeom.make((i16)40, (i16)40, (i16)300, (i16)200), content);
    app.addWindow(win);
    Sheet* sheet = new Sheet();
    content.addSubview(sheet, UXGeom.make((i16)10, (i16)10, (i16)280, (i16)180));
    win.displayAll();
    u8* vpdf = UXStr.append(dir, (u8*)"/codes.pdf");
    ck(UXPrint.viewToPDF(sheet, vpdf), "a drawn view prints (to a PDF)");
    i32 vpages = ux_ak_test_pdf_text(vpdf, &out[0], (i32)2048);
    ck(vpages == (i32)1, "...as one page");
    Stdio.printf(gFails == (i32)0 ? "PASS: printing (AppKit)\n" : "FAIL: %d check(s)\n", gFails);
    }
