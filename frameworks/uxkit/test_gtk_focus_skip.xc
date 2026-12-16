// test_gtk_focus_skip.xc -- Tab and Shift-Tab pass over hidden and disabled views, and a text view is a
// stop, on GTK (run_focus_skip.sh).  The checks are focus_skip_body.xc's; then the GTK text view's own
// Tab key, as GTK delivers it to the view's key controller.
#import <Stdio.xc>
#import "UXGtkDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXControl.xc"
#import "UXTextView.xc"
#import "focus_skip_body.xc"
extern void ux_gtk_test_key_mods(i32 handle, i32 keyval, i32 mods);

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
    UXView* c = new UXView();
    UXWindow* w = new UXWindow();
    w.open((u8*)"Compose", UXGeom.make((i16)40, (i16)40, (i16)360, (i16)300), c);
    app.addWindow(w);
    focusSkipRun(w, c, new FocusSkip());
    UXView* c2 = new UXView();
    UXWindow* w2 = new UXWindow();
    w2.open((u8*)"Body", UXGeom.make((i16)60, (i16)60, (i16)360, (i16)200), c2);
    app.addWindow(w2);
    FocusText* x = new FocusText();
    focusTextRun(w2, c2, x);

    Stdio.printf("the GTK text view's own Tab key\n");
    x.tv.setAcceptsTab(true);
    w2.makeFirstResponder((UXResponder*)x.tv);
    i32 before = (i32)x.tv.text().byteLength();
    ux_gtk_test_key_mods(w2.handle, (i32)$FF09, (i32)0); // GDK_KEY_Tab, to the focused view's controller
    fsCk(w2.firstResponder == (UXResponder*)x.tv, "Tab: left to the view to type, the keyboard stays");
    ux_gtk_test_key_mods(w2.handle, (i32)$FE20, (i32)1); // GDK_KEY_ISO_Left_Tab with Shift
    fsCk(w2.firstResponder == (UXResponder*)x.fa, "Shift-Tab: back to the field before");
    x.tv.setAcceptsTab(false);
    w2.makeFirstResponder((UXResponder*)x.tv);
    ux_gtk_test_key_mods(w2.handle, (i32)$FF09, (i32)0);
    fsCk(w2.firstResponder == (UXResponder*)x.fb && (i32)x.tv.text().byteLength() == before,
         "setAcceptsTab(false), Tab: on to the field after, nothing typed");
    x.tv.setAcceptsTab(true);
    w2.makeFirstResponder((UXResponder*)x.tv);
    ux_gtk_test_key_mods(w2.handle, (i32)$FF09, (i32)2); // Control-Tab
    fsCk(w2.firstResponder == (UXResponder*)x.fb, "Control-Tab: on to the field after");
    Stdio.printf(gFsFails == (i32)0 ? "PASS: Tab passes over hidden and disabled views (GTK)\n" : "FAIL: %d check(s)\n", gFsFails);
    }
