// test_android_qrscan.xc — UXQRScanner on the Android emulator (run_android_qrscan.sh): CAMERA declared
// (--uses-permission) and granted by the gate, as a user's Allow would; the emulator's back camera looks
// into its virtual scene.  The scanner opens the camera, frames come (turned upright) and are shown,
// stop() closes the camera; a code in view would be read and its 64 bytes checked.  Built with -D UX_QR_EXPECT_DENIED (the gate refuses the permission) the error callback
// hears UX_CAMERA_DENIED.
#import <Stdio.xc>
#import "UXAndroidDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXQRScanner.xc"

extern void ux_and_set_entry(pointer fn);
extern void ux_and_shell_run(void);
extern void ux_and_quit(i32 rc);
extern void ux_and_test_watchdog(i32 ms, i32 rc);
extern void ux_and_test_call_later(pointer fn, i32 ms);
extern i32 ux_and_test_camera_open(void);

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
u8 gWant[64];
bool gExpectDenied;
UXQRScanner* gScan;
void finish(void)
    {
    ux_and_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }
void verdict(void)
    {
    ck(ux_and_test_camera_open() == (i32)0, "the camera is closed afterwards");
    if (gFails == (i32)0)
        {
        Stdio.printf("PASS: QR scanning (Android)\n");
        }
    else
        {
        Stdio.printf("FAIL: %d check(s)\n", gFails);
        }
    ux_and_test_call_later((pointer)&finish, (i32)300);
    }
// The emulator's virtual camera looks into its room, not at a code, so this checks the camera itself: real
// frames come, upright for a portrait screen, the preview takes them, and stop() closes the camera.
// (A code in view is read and checked in scanned; the decoding itself is run_qrdecode.sh's and the
// browser gate's.)
void progress(void)
    {
    if (!gScan.isRunning())
        {
        return; // a code was read, or the camera refused: those paths give the verdict
        }
    Stdio.printf("  (frames read so far: %d, %dx%d)\n", gScan.framesRead(), gScan.cam.width, gScan.cam.height);
    ck(gScan.framesRead() >= (i32)10, "frames come from the camera");
    ck(gScan.cam.width > (i32)0 && gScan.cam.height > gScan.cam.width, "each frame is upright for a portrait screen (taller than wide)");
    i32 sum = (i32)0;
    i32 n = gScan.cam.width * gScan.cam.height;
    for (i32 i = (i32)0; i < n; i = i + (i32)97)
        {
        sum = sum + (i32)gScan.cam.pixels[i * (i32)4 + (i32)1];
        }
    ck(n > (i32)0 && sum / (n / (i32)97 + (i32)1) > (i32)10, "the frames are a picture, not black");
    gScan.stop();
    ck(!gScan.isRunning(), "stop() ends the scanning");
    ux_and_test_call_later((pointer)&verdict, (i32)800);
    }
class Ctl : Object
    {
    void scanned(UXQRScanner* s, Data* payload)
        {
        Stdio.printf("  (read after %d frames)\n", s.framesRead());
        ck(!gExpectDenied, "a code is read (the camera was allowed)");
        bool same = payload.length() == (u32)64;
        u8* b = payload.bytes();
        for (i32 i = (i32)0; i < (i32)64 && same; i = i + (i32)1)
            {
            same = b[i] == gWant[i];
            }
        ck(same, "the payload is the 64 bytes in the code, exactly");
        ck(!s.isRunning(), "the scanner stopped after one code");
        ux_and_test_call_later((pointer)&verdict, (i32)500);
        }
    void noCamera(UXQRScanner* s, i32 why)
        {
        Stdio.printf("  (camera refused: %d)\n", why);
        ck(gExpectDenied, "the camera refused only when the gate refuses it");
        ck(why == (i32)UX_CAMERA_DENIED, "a refused camera reads UX_CAMERA_DENIED");
        ux_and_test_call_later((pointer)&verdict, (i32)500);
        }
    }
Ctl* gCtl;
void testBody(void)
    {
    ux_and_test_watchdog((i32)60000, (i32)2);
    for (i32 i = (i32)0; i < (i32)64; i = i + (i32)1)
        {
        gWant[i] = (u8)((i * (i32)37 + (i32)11) & (i32)255);
        }
#ifdef UX_QR_EXPECT_DENIED
    gExpectDenied = true;
#else
    gExpectDenied = false;
#endif
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.running = true;
    gApp = app;
    gCtl = new Ctl();
    gScan = new UXQRScanner();
    gScan.setOnScan(&gCtl.scanned);
    gScan.setOnError(&gCtl.noCamera);
    UXWindow* win = new UXWindow();
    win.open((u8*)"Pair", UXGeom.make((i16)0, (i16)0, (i16)sw, (i16)sh), gScan);
    app.addWindow(win);
    ck(gScan.start(), "the camera is starting");
    ux_and_test_call_later((pointer)&progress, (i32)5000);
    }
void main(void)
    {
    gDriver = new UXAndroidDriver();
    ux_and_set_entry((pointer)&testBody);
    ux_and_shell_run();
    }
