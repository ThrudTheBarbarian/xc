// test_gtk_clip_private.xc -- a private board in the clipboard's place (UXPasteboard.setGeneral) on GTK
// (run_clip_private.sh): the fields' GtkText and the text view's GtkTextView cut, copy and paste through
// it -- a field by its own clipboard actions (its context menu's), the text view by its Control keys --
// and the display's clipboard keeps what it had.  The checks are clip_private_body.xc's.
#import <Stdio.xc>
#import "UXGtkDriver.xc"
#import "clip_private_body.xc"
extern void ux_gtk_test_key_mods(i32 handle, i32 keyval, i32 mods);
extern i32 ux_gtk_test_clip_action(i32 handle, u8* role);
extern void ux_gtk_test_spin(i32 ms);

class GtkClip : ClipNative
    {
    UXGtkDriver* d;
    UXWindow* w;
    void systemSet(u8* s)
        {
        d.clipboardSetText(s);
        }
    u8* systemText(void)
        {
        return d.clipboardText();
        }
    bool act(UXView* v, u8* role)
        {
        if ((UXTextView* ?)(Object*)v != (UXTextView*)0)
            {
            i32 k = UXPasteboard.streq(role, (u8*)"copy") ? (i32)'c' : UXPasteboard.streq(role, (u8*)"cut") ? (i32)'x' : (i32)'v';
            ux_gtk_test_key_mods(w.handle, k, (i32)2); // Control, to the view's key controller
            return true;
            }
        return ux_gtk_test_clip_action(w.handle, role) != (i32)0;
        }
    // a paste of the display's clipboard is read asynchronously: the main loop turned until it is in
    void settle()
        {
        ux_gtk_test_spin((i32)300);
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
    UXView* c = new UXView();
    UXWindow* w = new UXWindow();
    w.open((u8*)"Clipboard", UXGeom.make((i16)40, (i16)40, (i16)360, (i16)200), c);
    app.addWindow(w);
    u8* was = d.clipboardText();
    String* keep = was != (u8*)0 ? String.withCString(was) : (String*)0;
    GtkClip* n = new GtkClip();
    n.d = d;
    n.w = w;
    i32 fails = clipPrivateRun(w, c, n);
    d.clipboardSetText(keep != (String*)0 ? keep.cString() : (u8*)"");
    Stdio.printf(fails == (i32)0 ? "PASS: native text controls use a private board (GTK)\n" : "FAIL: %d check(s)\n", fails);
    }
