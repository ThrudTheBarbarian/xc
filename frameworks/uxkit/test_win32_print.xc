// test_win32_print.xc — UXPrint.view on Win32 (run_win32_print.sh): a drawn view saved as a PDF with
// no dialog (the toolkit writes it: one page, its picture); the print dialog, cancelled as a user would,
// reports cancelled; and on real Windows the picture printed through GDI to the "Microsoft Print to PDF"
// printer, into a file, which then holds one page.  Under Wine (no printer) the dialog reports a failure
// and the printer step is skipped.
#import <Stdio.xc>
#import "UXWin32Driver.xc"
#import "UXWin32.h.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXPrint.xc"
#import "Files.xc"
typedef u32 TmpPathFn(u32 n, u8* buf);
typedef i32 DelFileFn(u8* path);
DelFileFn* gDel;
void rmFile(String* p)
    {
    if (gDel == (DelFileFn*)0)
        {
        gDel = (DelFileFn*)GetProcAddress(LoadLibraryA("kernel32.dll"), (u8*)"DeleteFileA");
        }
    gDel(p.cString());
    }

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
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
class Card : UXView
    {
    void drawRect(UXGraphics* g, UXRect d)
        {
        g.fillRectRGB(self.bounds(), (i32)30, (i32)90, (i32)200);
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
// the file a spooled job writes, once it is there and has stopped growing (up to 30 s)
i32 waitPages(u8* path)
    {
    u32 last = (u32)0;
    for (i32 t = (i32)0; t < (i32)60; t = t + (i32)1)
        {
        Data* d = Files.readData(String.withCString(path));
        u32 n = d != (Data*)0 ? d.length() : (u32)0;
        if (n > (u32)0 && n == last)
            {
            return pdfPages(path);
            }
        last = n;
        Sleep((u32)500);
        }
    return (i32)-1;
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
    UXView* c = new UXView();
    UXWindow* w = new UXWindow();
    w.open((u8*)"Print", UXGeom.make((i16)40, (i16)40, (i16)320, (i16)240), c);
    app.addWindow(w);
    Card* card = new Card();
    c.addSubview(card, UXGeom.make((i16)20, (i16)20, (i16)200, (i16)120));
    w.displayAll();
    pointer nt = GetModuleHandleA((pointer)"ntdll.dll");
    bool wine = nt != (pointer)0 && GetProcAddress(nt, (u8*)"wine_get_version") != (pointer)0;
    u8 tmp[260];
    TmpPathFn* tp = (TmpPathFn*)GetProcAddress(LoadLibraryA("kernel32.dll"), (u8*)"GetTempPathA");
    tp((u32)200, &tmp[0]);
    String* dir = String.withCString(&tmp[0]);
    Stdio.printf("  (%s; temp %s)\n", wine ? (u8*)"Wine" : (u8*)"Windows", &tmp[0]);

    String* pdf = dir.appending(String.withCString((u8*)"uxprint_view.pdf"));
    ck(UXPrint.viewToPDF(card, pdf.cString()), "viewToPDF: written");
    ck(pdfPages(pdf.cString()) == (i32)1, "...a PDF of one page");
    Data* bytes = Files.readData(pdf);
    ck(bytes != (Data*)0 && bytes.length() > (u32)200, "...holding the picture");

    Outcome* o = new Outcome();
    gW32TestDialogHook = (pointer)&userAtDialog;
    bool started = UXPrint.view(card, (u8*)"Card", &o.printed);
    gW32TestDialogHook = (pointer)0;
    Stdio.printf("  (dialog shown %d time(s); result %d)\n", gSeen, o.result);
    if (wine && gSeen == (i32)0)
        {
        ck(started && o.heard == (i32)1 && o.result == (i32)-1, "the print dialog with no printer installed: the job reports failed");
        }
    else
        {
        ck(started && gSeen == (i32)1 && o.heard == (i32)1 && o.result == (i32)0, "the print dialog, cancelled: the job reports cancelled");
        }

    // through GDI to a real printer driver: Windows' PDF printer, into a file
    String* out = dir.appending(String.withCString((u8*)"uxprint_gdi.pdf"));
    rmFile(out);
    gW32TestPrinter = (u8*)"Microsoft Print to PDF";
    gW32TestPrintOutput = out.cString();
    Outcome* o2 = new Outcome();
    UXPrint.view(card, (u8*)"Card", &o2.printed);
    gW32TestPrinter = (u8*)0;
    if (wine)
        {
        Stdio.printf("  skip printed through GDI to the PDF printer (Wine has none)\n");
        }
    else
        {
        ck(o2.heard == (i32)1 && o2.result == (i32)1, "printed through GDI to Windows' PDF printer: the job reports printed");
        ck(waitPages(out.cString()) == (i32)1, "...and its file is a PDF of one page");
        }
    rmFile(pdf);
    rmFile(out);
    Stdio.printf(gFails == (i32)0 ? "PASS: printing a view (Win32)\n" : "FAIL: %d check(s)\n", gFails);
    }
