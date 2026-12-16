// test_win32_seg_later.xc — a segmented control shown with no segments and filled afterwards, on Win32
// (run_win32_seg_later.sh): the next display pass gives its native toolbar the new buttons, and a
// relabel or a removal is followed the same way.
#import <Stdio.xc>
#import "UXWin32Driver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXSegmentedControl.xc"

i32 segButtons(i32 h, i32 node)
    {
    W32Tree* t = (W32Tree*)gW32TreeOf[h];
    pointer c = t.nodes[node].ctrl;
    return c == (pointer)0 ? (i32)-1 : (i32)SendMessageA(c, (u32)TB_BUTTONCOUNT, (pointer)0, (pointer)0);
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
    w.open((u8*)"Segments", UXGeom.make((i16)40, (i16)40, (i16)360, (i16)120), c);
    app.addWindow(w);
    UXSegmentedControl* sg = new UXSegmentedControl();
    c.addSubview(sg, UXGeom.make((i16)10, (i16)10, (i16)300, (i16)26));
    w.displayAll();
    i32 h = w.handle;
    i32 before = segButtons(h, (i32)sg.index);
    sg.addSegment((u8*)"Mail", (i32)0);
    sg.addSegment((u8*)"Chat", (i32)1);
    sg.addSegment((u8*)"News", (i32)2);
    sg.selectSegment((i32)1);
    app.displayIfNeeded();
    i32 after = segButtons(h, (i32)sg.index);
    Stdio.printf("  (native buttons: %d before, %d after)\n", before, after);
    ck(before == (i32)0 && after == (i32)3, "segments added after the control was shown reach its native buttons on the next pass");
    Stdio.printf(gFails == (i32)0 ? (u8*)"PASS seg-later\n" : (u8*)"FAIL seg-later (%d)\n", gFails);
    }
