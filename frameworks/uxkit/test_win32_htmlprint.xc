// test_win32_htmlprint.xc — UXPrint.html on Win32 (run_win32_htmlprint.sh, real Windows: WebView2): a page
// saved as a PDF with no dialog (PrintToPdf) holds pages and its cid: image was asked of the provider;
// the print dialog, cancelled as a user would, reports cancelled; and a page sent to a printer that is not
// there reports failed (WebView2's Print reached the printer lookup).  Where there is no WebView2 (Wine)
// UXPrint.html says it cannot print.
#import <Stdio.xc>
#import "UXWin32Driver.xc"
#import "UXWin32.h.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXPrint.xc"
#import "Files.xc"
typedef u32 TmpPathFn(u32 n, u8* buf);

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
i32 gSeen;
pointer userAtDialog(pointer hwnd, u32 msg, pointer wp, pointer lp)
    {
    if (msg == (u32)$0110) // WM_INITDIALOG: the user presses Cancel
        {
        gSeen = gSeen + (i32)1;
        PostMessageA(hwnd, (u32)$0111, (pointer)(i32)2, (pointer)0);
        }
    return (pointer)0;
    }
// the job's end, pumping the message loop (WebView2 answers through it), up to 40 s
bool waitFor(Outcome* o)
    {
    for (i32 t = (i32)0; t < (i32)400 && o.heard == (i32)0; t = t + (i32)1)
        {
        w2Pump((i32)100);
        }
    return o.heard != (i32)0;
    }
void main(void)
    {
    UXWin32Driver* d = new UXWin32Driver();
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    d.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)d);
    gApp = app;
    UXWindow* w = new UXWindow();
    w.open((u8*)"Print", UXGeom.make((i16)40, (i16)40, (i16)320, (i16)240), new UXView());
    app.addWindow(w);
    w.displayAll();
    u8* html = (u8*)"<html><body><h1>Quarterly report</h1><p>Figures attached.</p><img src=\"cid:logo@test\" width=\"40\"></body></html>";
    Parts* parts = new Parts();
    if (w2Available() == (i32)0)
        {
        ck(!UXPrint.html(html, (u8*)"Report", (UXHTMLViewDelegate*)parts, (callback void(i32 result))0), "no WebView2 here: UXPrint.html says it cannot print");
        Stdio.printf(gFails == (i32)0 ? "PASS: printing a page (Win32; no WebView2)\n" : "FAIL: %d check(s)\n", gFails);
        return;
        }
    u8 tmp[260];
    TmpPathFn* tp = (TmpPathFn*)GetProcAddress(LoadLibraryA("kernel32.dll"), (u8*)"GetTempPathA");
    tp((u32)200, &tmp[0]);
    String* pdf = String.withCString(&tmp[0]).appending(String.withCString((u8*)"uxprint_page.pdf"));
    DeleteFileA((pointer)pdf.cString());

    Outcome* o = new Outcome();
    ck(UXPrint.htmlTo(html, (u8*)"Report", (UXHTMLViewDelegate*)parts, &o.printed, pdf.cString()), "htmlToPDF: started");
    bool came = waitFor(o);
    Stdio.printf("  (PDF: result %d; %d page(s); the provider asked %d time(s))\n", o.result, pdfPages(pdf.cString()), parts.asked);
    ck(came && o.result == (i32)1, "...the job reports printed");
    ck(pdfPages(pdf.cString()) >= (i32)1, "...and the file is a PDF with a page");
    ck(parts.asked >= (i32)1, "...its cid: image was asked of the provider");

    Outcome* o2 = new Outcome();
    gW32TestDialogHook = (pointer)&userAtDialog;
    UXPrint.html(html, (u8*)"Report", (UXHTMLViewDelegate*)parts, &o2.printed);
    gW32TestDialogHook = (pointer)0;
    ck(gSeen == (i32)1 && o2.heard == (i32)1 && o2.result == (i32)0, "the print dialog, cancelled: the job reports cancelled");

    Outcome* o3 = new Outcome();
    gW32TestPrinter = (u8*)"UXKit printer that is not there";
    UXPrint.html(html, (u8*)"Report", (UXHTMLViewDelegate*)parts, &o3.printed);
    gW32TestPrinter = (u8*)0;
    came = waitFor(o3);
    Stdio.printf("  (to a missing printer: result %d)\n", o3.result);
    ck(came && o3.result == (i32)-1, "to a printer that is not there: the job reports failed");
    w2Pump((i32)300); // the print views' teardown
    DeleteFileA((pointer)pdf.cString());
    Stdio.printf(gFails == (i32)0 ? "PASS: printing a page (Win32)\n" : "FAIL: %d check(s)\n", gFails);
    }
