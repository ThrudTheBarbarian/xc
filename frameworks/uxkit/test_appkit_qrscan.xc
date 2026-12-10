// test_appkit_qrscan.xc — UXQRScanner on macOS (run_appkit_qrscan.sh: an app bundle with
// NSCameraUsageDescription on the GUI Mac; a person allows the camera the first time).  On a Mac with no
// camera the camera checks are skipped, and said to be; a camera that is refused still fails.  The camera opens, real frames come and are shown, stop() closes it.  A QR code held up to the
// camera is read and its payload printed; with UX_QR_HOLD it scans until one is.
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXQRScanner.xc"

extern i32 ux_ak_test_camera_open(void);

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
UXApplication* gA;
UXQRScanner* gScan;
bool gDone;
void verdict(void)
    {
    if (gDone)
        {
        return;
        }
    gDone = true;
    gA.everyTurn((turnHook_t*)0, (i32)0);
    ck(ux_ak_test_camera_open() == (i32)0, "the camera is closed afterwards");
    if (gFails == (i32)0)
        {
        Stdio.printf("PASS: QR scanning (AppKit)\n");
        }
    else
        {
        Stdio.printf("FAIL: %d check(s)\n", gFails);
        }
    gA.stop();
    }
i32 gTurns = 0;
// Every 100 ms: once 30 frames came (or ten minutes passed) check them and stop.
void tick(void)
    {
    gTurns = gTurns + (i32)1;
    if (gDone || !gScan.isRunning())
        {
        return;
        }
    // UX_QR_HOLD: keep scanning until a person holds a code up (ten minutes at most)
    bool hold = Platform.env(String.withCString((u8*)"UX_QR_HOLD")).byteLength() > (u32)0;
    if ((hold || gScan.framesRead() < (i32)30) && gTurns < (i32)5800)
        {
        return;
        }
    gA.everyTurn((turnHook_t*)0, (i32)0);
    Stdio.printf("  (frames read: %d, %dx%d, after %d ticks)\n", gScan.framesRead(), gScan.cam.width, gScan.cam.height, gTurns);
    ck(gScan.framesRead() >= (i32)30, "frames come from the camera");
    i32 sum = (i32)0;
    i32 n = gScan.cam.width * gScan.cam.height;
    for (i32 i = (i32)0; i < n; i = i + (i32)97)
        {
        sum = sum + (i32)gScan.cam.pixels[i * (i32)4 + (i32)1];
        }
    ck(n > (i32)0 && sum / (n / (i32)97 + (i32)1) > (i32)5, "the frames are a picture, not black");
    gScan.stop();
    ck(!gScan.isRunning(), "stop() ends the scanning");
    verdict();
    }
class Starter : Object<UXApplicationDelegate>
    {
    void scanned(UXQRScanner* s, Data* payload)
        {
        Stdio.printf("  (a code was read after %d frames: %d bytes)\n", s.framesRead(), (i32)payload.length());
        // as text when it is (a URL, a word), else in hex
        u8* b = payload.bytes();
        bool text = true;
        for (u32 i = (u32)0; i < payload.length(); i = i + (u32)1)
            {
            text = text && b[i] >= (u8)32 && b[i] < (u8)127;
            }
        Stdio.printf("  (payload: ");
        for (u32 i = (u32)0; i < payload.length() && i < (u32)200; i = i + (u32)1)
            {
            if (text)
                {
                Stdio.printf("%c", (i32)b[i]);
                }
            else
                {
                Stdio.printf("%02x", (i32)b[i]);
                }
            }
        Stdio.printf(")\n");
        ck(!s.isRunning(), "the scanner stopped after one code");
        verdict();
        }
    void noCamera(UXQRScanner* s, i32 why)
        {
        Stdio.printf("  (camera refused: %d)\n", why);
        // a Mac with no camera at all (the gate's host may have none) cannot show the camera opening:
        // that is the machine, not UXKit, so the camera checks are skipped and said to be; a camera
        // that is there but refused is still a failure (its permission is not set up)
        if (why == (i32)UX_CAMERA_UNAVAILABLE)
            {
            Stdio.printf("  skip the camera opens, frames come (no camera on this Mac)\n");
            }
        else
            {
            ck(false, "the camera opens (allowed, and there is one)");
            }
        verdict();
        }
    i32 applicationDidStart(UXApplication* app)
        {
        gA = app;
        gScan = new UXQRScanner();
        gScan.setOnScan(&self.scanned);
        gScan.setOnError(&self.noCamera);
        UXWindow* win = new UXWindow();
        win.open((u8*)"UXKit Camera Test", UXGeom.make((i16)60, (i16)60, (i16)480, (i16)360), gScan);
        app.addWindow(win);
        ck(gScan.start(), "the camera is starting");
        // the rest on the app's tick (the first time, frames come after the person allows the camera)
        gA.everyTurn(&tick, (i32)100);
        return (i32)0;
        }
    }
void main(void)
    {
    UXAppKitDriver* d = new UXAppKitDriver();
    gDriver = d;
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)d);
    app.setDelegate(new Starter());
    app.run();
    }
