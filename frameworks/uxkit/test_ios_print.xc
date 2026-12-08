// test_ios_print.xc — UXPrint on iOS (run_ios_print.sh, the simulator), saving PDFs (no dialog): an HTML
// page prints with its text and its cid: image asked of the provider, the job reports printed, and a
// drawn view prints as one page.
#import <Stdio.xc>
#import "UXIosDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXPrint.xc"
extern void ux_ios_set_entry(pointer fn);
extern void ux_ios_shell_run(void);
extern void ux_ios_quit(i32 rc);
extern void ux_ios_test_watchdog(i32 ms, i32 rc);
extern void ux_ios_test_call_later(pointer fn, i32 ms);
extern i32 ux_ios_test_pdf_text(u8* path, u8* out, i32 cap);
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
UXWindow* gWin;
Sheet* gSheet;
Parts* gParts;
void finish(void)
    {
    ux_ios_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }
void check(void)
    {
    u8* dir = getenv((u8*)"TMPDIR");
    u8* pdf = UXStr.append(dir, (u8*)"/message.pdf");
    u8* page = (u8*)"<html><body><h1>Quarterly report</h1><p>Hello from the reader.</p><img src=\"cid:logo@test\"></body></html>";
    ck(UXPrint.htmlTo(page, (u8*)"Message", gParts, &gParts.done, pdf), "an HTML page prints (to a PDF, no dialog)");
    u8 out[2048];
    i32 pages = ux_ios_test_pdf_text(pdf, &out[0], (i32)2048);
    Stdio.printf("  (%d page(s); text: %s)\n", pages, &out[0]);
    ck(pages >= (i32)1 && has(&out[0], (u8*)"Quarterly report") && has(&out[0], (u8*)"Hello from the reader"), "...with its text");
    ck(gParts.asked >= (i32)1, "...its cid: image asked of the provider");
    ck(gParts.printed == (i32)1, "...and the job reports printed");
    u8* vpdf = UXStr.append(dir, (u8*)"/codes.pdf");
    ck(UXPrint.viewToPDF(gSheet, vpdf) && ux_ios_test_pdf_text(vpdf, &out[0], (i32)2048) == (i32)1, "a drawn view prints as one page");
    Stdio.printf(gFails == (i32)0 ? "PASS: printing (iOS)\n" : "FAIL: %d check(s)\n", gFails);
    ux_ios_test_call_later((pointer)&finish, (i32)300);
    }
void testBody(void)
    {
    ux_ios_test_watchdog((i32)40000, (i32)2);
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.running = true;
    gApp = app;
    gParts = new Parts();
    UXView* c = new UXView();
    gWin = new UXWindow();
    gWin.open((u8*)"Codes", UXGeom.make((i16)0, (i16)0, (i16)sw, (i16)sh), c);
    app.addWindow(gWin);
    gSheet = new Sheet();
    c.addSubview(gSheet, UXGeom.make((i16)20, (i16)80, (i16)280, (i16)180));
    gWin.displayAll();
    ux_ios_test_call_later((pointer)&check, (i32)600);
    }
void main(void)
    {
    gDriver = new UXIosDriver();
    ux_ios_set_entry((pointer)&testBody);
    ux_ios_shell_run();
    }
