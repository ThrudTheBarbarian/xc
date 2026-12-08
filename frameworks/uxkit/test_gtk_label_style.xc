// test_gtk_label_style.xc — UXLabel.setWraps and setTextStyle on GTK 4's GtkLabels (run_gtk_linux.sh
// test_gtk_label_style, on a Linux host under Xvfb): a wrapping label wraps, a plain one does not
// (it ends in "..."); each label carries the style it was given.
#import <Stdio.xc>
#import "UXGtkDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"

extern i32 ux_gtk_label_wraps(i32 handle, i32 node);
extern i32 ux_gtk_label_style(i32 handle, i32 node);

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
UXLabel* label(UXView* c, u8* text, i32 y, i32 h)
    {
    UXLabel* l = new UXLabel();
    l.setTitle(text);
    c.addSubview(l, UXGeom.make((i16)16, (i16)y, (i16)200, (i16)h));
    return l;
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
    UXWindow* win = new UXWindow();
    win.open((u8*)"Labels", UXGeom.make((i16)40, (i16)40, (i16)320, (i16)300), c);
    app.addWindow(win);
    UXLabel* title = label(c, (u8*)"Your recovery phrase", (i32)10, (i32)36);
    title.setTextStyle((i32)UX_TEXT_TITLE);
    UXLabel* body = label(c, (u8*)"These words are the master key to your encrypted mail.", (i32)50, (i32)20);
    UXLabel* wrap = label(c, (u8*)"These words are the master key to your encrypted mail. With them you can get all of it back.", (i32)80, (i32)100);
    wrap.setWraps(true);
    UXLabel* head = label(c, (u8*)"Headline", (i32)190, (i32)20);
    head.setTextStyle((i32)UX_TEXT_HEADLINE);
    UXLabel* cap = label(c, (u8*)"Caption", (i32)220, (i32)16);
    cap.setTextStyle((i32)UX_TEXT_CAPTION);
    win.displayAll();
    i32 h = win.handle;
    ck(ux_gtk_label_wraps(h, (i32)wrap.index) == (i32)1, "a wrapping label wraps");
    ck(ux_gtk_label_wraps(h, (i32)body.index) == (i32)0, "a plain one does not");
    ck(ux_gtk_label_style(h, (i32)title.index) == (i32)UX_TEXT_TITLE && ux_gtk_label_style(h, (i32)head.index) == (i32)UX_TEXT_HEADLINE &&
           ux_gtk_label_style(h, (i32)cap.index) == (i32)UX_TEXT_CAPTION && ux_gtk_label_style(h, (i32)wrap.index) == ((i32)16 | (i32)UX_TEXT_BODY),
       "each label carries its style (and wrapping)");
    // a change after realize is pushed on the next pass
    body.setTextStyle((i32)UX_TEXT_CAPTION);
    win.displayAll();
    ck(ux_gtk_label_style(h, (i32)body.index) == (i32)UX_TEXT_CAPTION, "a style changed after realize is pushed");
    if (gFails == (i32)0)
        {
        Stdio.printf("PASS: label wrapping and text styles (GTK)\n");
        }
    else
        {
        Stdio.printf("FAIL: %d check(s)\n", gFails);
        }
    }
