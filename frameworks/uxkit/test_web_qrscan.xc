// test_web_qrscan.xc — UXQRScanner in a real browser (run_web_qrscan.sh: headless Chrome, the worker run
// loop, a fake camera playing a clip of a QR code that holds 64 binary bytes, the camera allowed as a
// user's Allow would).  The scanner opens the camera, shows its frames, reads the code, hands back the
// 64 bytes exactly, and stops.  With UX_QR_EXPECT_DENIED (the profile refuses the camera) the error
// callback hears UX_CAMERA_DENIED instead.
#import <Stdio.xc>
#import "UXWebDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXQRScanner.xc"

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
void verdict(void)
    {
    if (gFails == (i32)0)
        {
        Stdio.printf("PASS: QR scanning in a browser\n");
        }
    else
        {
        Stdio.printf("FAIL: %d check(s)\n", gFails);
        }
    }
// the payload the clip shows (tools/qr/qr_y4m.xc makes it the same way)
u8 gWant[64];
class Ctl : Object
    {
    bool expectDenied;
    void scanned(UXQRScanner* s, Data* payload)
        {
        ck(!expectDenied, "a code is read (the camera was allowed)");
        ck(s.framesRead() > (i32)0, "frames came from the camera");
        bool same = payload.length() == (u32)64;
        u8* b = payload.bytes();
        for (i32 i = (i32)0; i < (i32)64 && same; i = i + (i32)1)
            {
            same = b[i] == gWant[i];
            }
        ck(same, "the payload is the 64 bytes in the code, exactly");
        ck(!s.isRunning(), "the scanner stopped after one code");
        verdict();
        }
    void noCamera(UXQRScanner* s, i32 why)
        {
        Stdio.printf("  (camera refused: %d)\n", why);
        ck(expectDenied, "the camera refused only when the run refuses it");
        ck(why == (i32)UX_CAMERA_DENIED, "a refused camera reads UX_CAMERA_DENIED");
        ck(!s.isRunning(), "the scanner is stopped");
        verdict();
        }
    }
class Starter : Object<UXApplicationDelegate>
    {
    i32 applicationDidStart(UXApplication* a)
        {
        return (i32)0;
        }
    }
Ctl* gCtl;
void main(void)
    {
    for (i32 i = (i32)0; i < (i32)64; i = i + (i32)1)
        {
        gWant[i] = (u8)((i * (i32)37 + (i32)11) & (i32)255);
        }
    UXWebDriver* wd = new UXWebDriver();
    gDriver = wd;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    gApp = app;
    gCtl = new Ctl();
    gCtl.expectDenied = Platform.env(String.withCString((u8*)"UX_QR_EXPECT_DENIED")).byteLength() > (u32)0;
    UXQRScanner* s = new UXQRScanner();
    s.setOnScan(&gCtl.scanned);
    s.setOnError(&gCtl.noCamera);
    UXWindow* win = new UXWindow();
    win.open((u8*)"Pair", UXGeom.make((i16)0, (i16)0, (i16)400, (i16)300), s);
    app.addWindow(win);
    ck(s.start(), "the camera is starting");
    app.setDelegate(new Starter());
    app.run();
    }
