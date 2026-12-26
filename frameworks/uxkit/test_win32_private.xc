// test_win32_private.xc — UXWindow.setPrivate on Windows: the window's display affinity is set to
// WDA_EXCLUDEFROMCAPTURE (or WDA_MONITOR on an older Windows) and back to none.  Run by
// run_win32_private.sh, under Wine or on Windows.
#import <Stdio.xc>
#import "UXWin32Driver.xc"
#import "UXWindow.xc"

i32 gFails = 0;
void ck(u8* what, bool ok)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + (i32)1;
        }
    }

void main(void)
    {
    UXWin32Driver* d = new UXWin32Driver();
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    if (!gDriver.boot(&sw, &sh))
        {
        Stdio.printf("FAIL: boot\n");
        return;
        }
    UXWindow* win = new UXWindow();
    ck((u8*)"setPrivate before the window opens: the platform will do it", win.setPrivate(true));
    win.open((u8*)"private", UXGeom.make((i16)60, (i16)60, (i16)300, (i16)200), new UXView());
    win.tree.finalise();
    win.displayAll();
    bool done = win.setPrivate(true); // the platform's own answer, now that there is a window
    i32 a = d.windowTestPrivate(win.handle);
    Stdio.printf("  (setPrivate %d, display affinity %d)\n", done ? (i32)1 : (i32)0, a);
    if (done)
        {
        ck((u8*)"...once open it is kept out of captures", a == (i32)$11 || a == (i32)1);
        }
    else
        {
        ck((u8*)"...this Windows has no display affinity (Wine): it says so, and nothing changed", a == (i32)0);
        }
    ck((u8*)"setPrivate(false) answers true", win.setPrivate(false));
    ck((u8*)"...and the affinity is none again", d.windowTestPrivate(win.handle) == (i32)0);
    win.close();
    Stdio.printf(gFails == (i32)0 ? "PASS: private windows (Win32)\n" : "FAIL: %d check(s)\n", gFails);
    }
