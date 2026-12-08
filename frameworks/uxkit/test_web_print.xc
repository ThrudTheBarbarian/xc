// test_web_print.xc — UXPrint on the web (run_web_print.sh, headless Chrome, the worker run loop): the
// page goes into a sandboxed frame of its own (no script, the print dialog allowed), its cid: image from
// the provider, and the frame's print() is called once it has loaded; the job's end comes back (ring 28)
// to the done callback.  tools/web_print.html checks the frame; a canary port must hear nothing.
#import <Stdio.xc>
#import "UXWebDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXPrint.xc"

u8 gPng[67] = {0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
               0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, 0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
               0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
               0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
               0x42, 0x60, 0x82};

UXApplication* gTheApp;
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
        Stdio.printf("STEP printed\n");
        if (result == (i32)1 && asked >= (i32)1)
            {
            Stdio.printf("PASS: printing on the web (done %d, cid: asked %d)\n", result, asked);
            }
        else
            {
            Stdio.printf("FAIL: done %d, cid: asked %d\n", result, asked);
            }
        }
    }
class Starter : Object<UXApplicationDelegate>
    {
    i32 applicationDidStart(UXApplication* a)
        {
        return (i32)0;
        }
    }
Parts* gParts;
void main(void)
    {
    UXWebDriver* wd = new UXWebDriver();
    gDriver = wd;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    gApp = app;
    gTheApp = app;
    UXWindow* win = new UXWindow();
    win.open((u8*)"Print", UXGeom.make((i16)0, (i16)0, (i16)400, (i16)300), new UXView());
    app.addWindow(win);
    win.displayAll();
    gParts = new Parts();
    u8* page = (u8*)"<html><head><link rel=\"stylesheet\" href=\"http://127.0.0.1:8974/style.css\"></head><body><h1>Quarterly report</h1><p>Hello from the reader.</p><img id=\"logo\" src=\"cid:logo@test\"><img src=\"http://127.0.0.1:8974/track.png\"></body></html>";
    if (!UXPrint.html(page, (u8*)"Quarterly report", gParts, &gParts.done))
        {
        Stdio.printf("FAIL: UXPrint.html refused\n");
        }
    app.setDelegate(new Starter());
    app.run();
    }
