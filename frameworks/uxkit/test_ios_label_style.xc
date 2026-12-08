// test_ios_label_style.xc — UXLabel.setWraps and setTextStyle on iOS's UILabels (the simulator): a
// wrapping label has as many lines as it needs (numberOfLines 0), a plain one one; a title is the
// system's Title 1, larger than body, which is larger than a caption.
#import <Stdio.xc>
#import "UXIosDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"

extern void ux_ios_set_entry(pointer fn);
extern void ux_ios_shell_run(void);
extern void ux_ios_quit(i32 rc);
extern void ux_ios_test_watchdog(i32 ms, i32 rc);
extern void ux_ios_test_call_later(pointer fn, i32 ms);
extern i32 ux_ios_label_lines(i32 handle, i32 node);
extern i32 ux_ios_label_font_size(i32 handle, i32 node);

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
UXWindow* gWin;
UXLabel* gTitle;
UXLabel* gBody;
UXLabel* gWrap;
UXLabel* gCap;
void finish(void)
    {
    ux_ios_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }
void check(void)
    {
    i32 h = gWin.handle;
    ck(ux_ios_label_lines(h, (i32)gWrap.index) == (i32)0, "a wrapping label takes as many lines as it needs");
    ck(ux_ios_label_lines(h, (i32)gBody.index) == (i32)1, "a plain one one line");
    i32 ft = ux_ios_label_font_size(h, (i32)gTitle.index);
    i32 fb = ux_ios_label_font_size(h, (i32)gBody.index);
    i32 fc = ux_ios_label_font_size(h, (i32)gCap.index);
    Stdio.printf("  (title %d pt, body %d pt, caption %d pt)\n", ft, fb, fc);
    ck(ft > fb && fb > fc && fc > (i32)0, "title larger than body, body larger than caption");
    if (gFails == (i32)0)
        {
        Stdio.printf("PASS: label wrapping and text styles (iOS)\n");
        }
    else
        {
        Stdio.printf("FAIL: %d check(s)\n", gFails);
        }
    ux_ios_test_call_later((pointer)&finish, (i32)300);
    }
UXLabel* label(UXView* c, u8* text, i32 y, i32 h)
    {
    UXLabel* l = new UXLabel();
    l.setTitle(text);
    c.addSubview(l, UXGeom.make((i16)16, (i16)y, (i16)200, (i16)h));
    return l;
    }
void testBody(void)
    {
    ux_ios_test_watchdog((i32)30000, (i32)2);
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.running = true;
    gApp = app;
    UXView* c = new UXView();
    gWin = new UXWindow();
    gWin.open((u8*)"Labels", UXGeom.make((i16)0, (i16)0, (i16)sw, (i16)sh), c);
    app.addWindow(gWin);
    gTitle = label(c, (u8*)"Your recovery phrase", (i32)60, (i32)36);
    gTitle.setTextStyle((i32)UX_TEXT_TITLE);
    gBody = label(c, (u8*)"Body text", (i32)100, (i32)20);
    gWrap = label(c, (u8*)"These words are the master key to your encrypted mail. With them you can get all of it back.", (i32)130, (i32)100);
    gWrap.setWraps(true);
    gCap = label(c, (u8*)"Caption", (i32)240, (i32)16);
    gCap.setTextStyle((i32)UX_TEXT_CAPTION);
    gWin.displayAll();
    ux_ios_test_call_later((pointer)&check, (i32)600);
    }
void main(void)
    {
    gDriver = new UXIosDriver();
    ux_ios_set_entry((pointer)&testBody);
    ux_ios_shell_run();
    }
