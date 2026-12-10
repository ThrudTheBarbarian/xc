// test_android_print.xc — UXPrint on Android (run_android_print.sh, the emulator): a drawn view and an HTML
// page each saved as a PDF with no dialog (PdfDocument; the page's cid: image asked of the provider), and
// each through the system print dialog, which the runner dismisses with Back as a user would: the jobs
// report cancelled.
#import <Stdio.xc>
#import "UXAndroidDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXPrint.xc"
#import "Files.xc"
extern void ux_and_shell_run(void);
extern void ux_and_set_entry(pointer fn);
extern void ux_and_test_call_later(pointer fn, i32 ms);
extern void ux_and_test_watchdog(i32 ms, i32 rc);
extern void ux_and_quit(i32 rc);
extern i32 ux_and_test_pdf_ink(u8* path);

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

class Outcome : Object
    {
    i32 heard;
    i32 result;
    void printed(i32 r)
        {
        heard = heard + (i32)1;
        result = r;
        }
    }
class Card : UXView
    {
    void drawRect(UXGraphics* g, UXRect d)
        {
        g.fillRectRGB(self.bounds(), (i32)30, (i32)90, (i32)200);
        }
    }
u8* gHtml = (u8*)"<html><body><h1>Quarterly report</h1><p>Figures attached.</p><img src=\"cid:logo@test\" width=\"40\"></body></html>";
Card* gCard;
Parts* gParts;
Outcome* gViewPdf;
Outcome* gPagePdf;
Outcome* gViewDlg;
Outcome* gPageDlg;
void step2(void) // the page through the dialog (the runner presses Back after a few seconds)
    {
    Stdio.printf("== print test: page dialog\n");
    gPageDlg = new Outcome();
    ck(UXPrint.html(gHtml, (u8*)"Report", (UXHTMLViewDelegate*)gParts, &gPageDlg.printed), "UXPrint.html: the print dialog opens");
    }
void step1(void) // the view through the dialog
    {
    Stdio.printf("== print test: view dialog\n");
    gViewDlg = new Outcome();
    ck(UXPrint.view(gCard, (u8*)"Card", &gViewDlg.printed), "UXPrint.view: the print dialog opens");
    }
void verdict(void)
    {
    i32 viewInk = ux_and_test_pdf_ink((u8*)"/data/data/org.compile_xc.uxprint/files/view.pdf");
    i32 pageInk = ux_and_test_pdf_ink((u8*)"/data/data/org.compile_xc.uxprint/files/page.pdf");
    Stdio.printf("  (ink on the first page: view %d, page %d dark pixels of 127200)\n", viewInk, pageInk);
    Stdio.printf("  (view PDF %d page(s); page PDF result %d, %d page(s), provider asked %d; dialogs %d / %d)\n",
                 pdfPages((u8*)"/data/data/org.compile_xc.uxprint/files/view.pdf"), gPagePdf.result, pdfPages((u8*)"/data/data/org.compile_xc.uxprint/files/page.pdf"), gParts.asked,
                 gViewDlg != (Outcome*)0 ? gViewDlg.result : (i32)-9, gPageDlg != (Outcome*)0 ? gPageDlg.result : (i32)-9);
    ck(gViewPdf.heard == (i32)1 && gViewPdf.result == (i32)1 && pdfPages((u8*)"/data/data/org.compile_xc.uxprint/files/view.pdf") == (i32)1, "viewToPDF: a PDF of one page");
    ck(gPagePdf.heard == (i32)1 && gPagePdf.result == (i32)1 && pdfPages((u8*)"/data/data/org.compile_xc.uxprint/files/page.pdf") >= (i32)1, "htmlToPDF: a PDF with a page");
    ck(gParts.asked >= (i32)1, "...its cid: image was asked of the provider");
    ck(viewInk > (i32)500, "...the view's PDF shows the view (rendered back, its page is inked)");
    ck(pageInk > (i32)50, "...the page's PDF shows the page (rendered back, its text is inked)");
    ck(gViewDlg != (Outcome*)0 && gViewDlg.heard == (i32)1 && gViewDlg.result == (i32)0, "the view's print dialog, dismissed: the job reports cancelled");
    ck(gPageDlg != (Outcome*)0 && gPageDlg.heard == (i32)1 && gPageDlg.result == (i32)0, "the page's print dialog, dismissed: the job reports cancelled");
    Stdio.printf(gFails == (i32)0 ? "PASS: printing (Android)\n" : "FAIL: %d check(s)\n", gFails);
    ux_and_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }
void testBody(void)
    {
    ux_and_test_watchdog((i32)90000, (i32)2);
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.running = true;
    gApp = app;
    UXView* c = new UXView();
    UXWindow* w = new UXWindow();
    w.open((u8*)"print", UXGeom.make((i16)0, (i16)0, (i16)sw, (i16)sh), c);
    app.addWindow(w);
    gCard = new Card();
    c.addSubview(gCard, UXGeom.make((i16)20, (i16)40, (i16)200, (i16)120));
    w.displayAll();
    Files.createDirectory(String.withCString((u8*)"/data/data/org.compile_xc.uxprint/files"));
    gParts = new Parts();
    gViewPdf = new Outcome();
    gPagePdf = new Outcome();
    ck(UXPrint.viewTo(gCard, (u8*)"Card", &gViewPdf.printed, (u8*)"/data/data/org.compile_xc.uxprint/files/view.pdf"), "viewToPDF: started");
    ck(UXPrint.htmlTo(gHtml, (u8*)"Report", (UXHTMLViewDelegate*)gParts, &gPagePdf.printed, (u8*)"/data/data/org.compile_xc.uxprint/files/page.pdf"), "htmlToPDF: started");
    Stdio.printf("== print test: ready\n");
    ux_and_test_call_later((pointer)&step1, (i32)6000);
    ux_and_test_call_later((pointer)&step2, (i32)20000);
    ux_and_test_call_later((pointer)&verdict, (i32)36000);
    }
void main(void)
    {
    gDriver = new UXAndroidDriver();
    ux_and_set_entry((pointer)&testBody);
    ux_and_shell_run();
    }
