// test_gtk_clipboard.xc — UXPasteboard.general() is the system clipboard on GTK (run_gtk_linux.sh test_gtk_clipboard): its text goes
// to the system's clipboard and comes back from it, and the change count moves.
#import <Stdio.xc>
#import "UXGtkDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXPasteboard.xc"
i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
bool same(u8* a, u8* b)
    {
    return a != (u8*)0 && b != (u8*)0 && String.withCString(a).equals(String.withCString(b));
    }
void main(void)
    {
    UXGtkDriver* d = new UXGtkDriver();
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    d.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)d);
    gApp = app;
    UXWindow* w = new UXWindow();   // the clipboard's owner, where the platform wants one
    w.open((u8*)"Bridge", UXGeom.make((i16)40, (i16)40, (i16)200, (i16)100), new UXView());
    app.addWindow(w);
    w.displayAll();
    UXPasteboard* pb = UXPasteboard.general();
    i32 c0 = pb.currentChangeCount();
    pb.writeText((u8*)"x9-Bridge-Password");
    ck(same(d.clipboardText(), (u8*)"x9-Bridge-Password"), "writeText reaches the system clipboard");
    ck(pb.currentChangeCount() != c0, "...and the clipboard's change count moves");
    d.clipboardSetText((u8*)"copied elsewhere");
    ck(same(pb.text(), (u8*)"copied elsewhere"), "what the system clipboard holds is read back");
    Stdio.printf(gFails == (i32)0 ? "PASS: the clipboard (GTK)\n" : "FAIL: %d check(s)\n", gFails);
    }
