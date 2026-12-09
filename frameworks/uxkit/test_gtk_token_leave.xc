// test_gtk_token_leave.xc — a token field's typed text becomes a token when the focus leaves it, on GTK
// (run_gtk_linux.sh test_gtk_token_leave): the entry's focus controller reports the leave.
#import <Stdio.xc>
#import "UXGtkDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXControl.xc"
#import "UXTokenField.xc"
extern i32 ux_gtk_test_focus(i32 handle, i32 node);
extern void ux_gtk_wait_allocated(i32 handle);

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
    UXGtkDriver* d = new UXGtkDriver();
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    if (!d.boot(&sw, &sh))
        {
        Stdio.printf("SKIP: no display\n");
        return;
        }
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)d);
    gApp = app;
    UXView* root = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"New Message", UXGeom.make((i16)40, (i16)40, (i16)420, (i16)200), root);
    app.addWindow(win);
    UXTokenField* to = new UXTokenField();
    root.addSubview(to, UXGeom.make((i16)20, (i16)20, (i16)380, (i16)26));
    UXTextField* subject = new UXTextField();
    root.addSubview(subject, UXGeom.make((i16)20, (i16)70, (i16)380, (i16)24));
    win.displayAll();
    ux_gtk_wait_allocated(win.handle);
    i32 h = win.handle;
    i32 f1 = ux_gtk_test_focus(h, (i32)to.entry.index);
    to.setEntry((u8*)"bob@example.net");
    i32 f2 = ux_gtk_test_focus(h, (i32)subject.index);
    Stdio.printf("  (focus taken: %d then %d; %d token(s), typed \"%s\")\n", f1, f2, to.tokenCount(), to.typedText());
    ck(to.tokenCount() == (i32)1 && to.typedText()[0] == (u8)0, "the focus leaving a token field makes what was typed a token");
    Stdio.printf(gFails == (i32)0 ? "PASS: a token field commits on leaving (GTK)\n" : "FAIL: %d check(s)\n", gFails);
    }
