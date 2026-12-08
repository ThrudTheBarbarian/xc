// test_ios_qrscan.xc — UXQRScanner on iOS (run_ios_qrscan.sh).  The simulator has no camera, so this is
// the path every app must handle: the scanner starts, hears UX_CAMERA_UNAVAILABLE (without asking the
// user: there is nothing to ask about), and is stopped.  On a device the camera opens as on macOS.
#import <Stdio.xc>
#import "UXIosDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXQRScanner.xc"

extern void ux_ios_set_entry(pointer fn);
extern void ux_ios_shell_run(void);
extern void ux_ios_quit(i32 rc);
extern void ux_ios_test_watchdog(i32 ms, i32 rc);
extern void ux_ios_test_call_later(pointer fn, i32 ms);
extern i32 ux_ios_test_camera_open(void);

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
void finish(void)
    {
    ux_ios_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }
class Ctl : Object
    {
    void scanned(UXQRScanner* s, Data* payload)
        {
        ck(false, "no code is read (the simulator has no camera)");
        }
    void noCamera(UXQRScanner* s, i32 why)
        {
        Stdio.printf("  (camera: %d)\n", why);
        ck(why == (i32)UX_CAMERA_UNAVAILABLE, "no camera reads UX_CAMERA_UNAVAILABLE");
        ck(!s.isRunning(), "the scanner is stopped");
        ck(ux_ios_test_camera_open() == (i32)0, "the camera is not open");
        if (gFails == (i32)0)
            {
            Stdio.printf("PASS: QR scanning without a camera (iOS)\n");
            }
        else
            {
            Stdio.printf("FAIL: %d check(s)\n", gFails);
            }
        ux_ios_test_call_later((pointer)&finish, (i32)300);
        }
    }
Ctl* gCtl;
void testBody(void)
    {
    ux_ios_test_watchdog((i32)30000, (i32)2);
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.running = true;
    gApp = app;
    gCtl = new Ctl();
    UXQRScanner* s = new UXQRScanner();
    s.setOnScan(&gCtl.scanned);
    s.setOnError(&gCtl.noCamera);
    UXWindow* win = new UXWindow();
    win.open((u8*)"Pair", UXGeom.make((i16)0, (i16)0, (i16)sw, (i16)sh), s);
    app.addWindow(win);
    ck(s.start(), "the camera is asked for");
    }
void main(void)
    {
    gDriver = new UXIosDriver();
    ux_ios_set_entry((pointer)&testBody);
    ux_ios_shell_run();
    }
