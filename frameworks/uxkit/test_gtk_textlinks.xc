// test_gtk_textlinks.xc — links in a read-only GtkTextView (textlinks_body.xc).  GTK 4 cannot make
// pointer events, so the press goes to the shim's press and release handlers at the character; a drag
// is the selection it makes.
#import "UXGtkDriver.xc"
#import "textlinks_body.xc"

extern i32 ux_gtk_test_textview_click(i32 handle, i32 node, i32 byte, i32 drag);

void gkPump()
    {
    for (i32 i = (i32)0; i < (i32)20; i = i + (i32)1)
        {
        ux_gtk_pump();
        }
    }
i32 gkClick(i32 h, i32 n, i32 byte, i32 drag)
    {
    return ux_gtk_test_textview_click(h, n, byte, drag);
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
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Links", UXGeom.make((i16)0, (i16)0, (i16)400, (i16)160), content);
    app.addWindow(win);
    UXTextView* tv = tlMake(content);
    win.tree.finalise();
    win.displayAll();
    i32 f = tlRun(win, tv, &gkClick, &gkPump);
    Stdio.printf(f == (i32)0 ? "PASS: links in a read-only text view (GTK)\n" : "FAIL: %d check(s)\n", f);
    }
