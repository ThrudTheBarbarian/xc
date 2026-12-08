// test_android_label_style.xc — UXLabel.setWraps and setTextStyle on Android's TextViews (the
// emulator): a wrapping label shows as many lines as it needs, a plain one one line ending "...";
// title 22sp, body 14sp, caption 12sp (Material's type scale).
#import <Stdio.xc>
#import "UXAndroidDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"

extern void ux_and_set_entry(pointer fn);
extern void ux_and_shell_run(void);
extern void ux_and_quit(i32 rc);
extern void ux_and_test_watchdog(i32 ms, i32 rc);
extern void ux_and_test_call_later(pointer fn, i32 ms);
extern i32 ux_and_label_max_lines(i32 handle, i32 node);
extern i32 ux_and_label_text_sp(i32 handle, i32 node);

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
    ux_and_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }
void check(void)
    {
    i32 h = gWin.handle;
    i32 wl = ux_and_label_max_lines(h, (i32)gWrap.index);
    i32 bl = ux_and_label_max_lines(h, (i32)gBody.index);
    Stdio.printf("  (wrapping max lines %d, plain %d)\n", wl, bl);
    ck(wl > (i32)1, "a wrapping label shows as many lines as it needs");
    ck(bl == (i32)1, "a plain one one line");
    i32 ft = ux_and_label_text_sp(h, (i32)gTitle.index);
    i32 fb = ux_and_label_text_sp(h, (i32)gBody.index);
    i32 fc = ux_and_label_text_sp(h, (i32)gCap.index);
    Stdio.printf("  (title %d sp, body %d sp, caption %d sp)\n", ft, fb, fc);
    ck(ft == (i32)22 && fb == (i32)14 && fc == (i32)12, "title 22sp, body 14sp, caption 12sp");
    if (gFails == (i32)0)
        {
        Stdio.printf("PASS: label wrapping and text styles (Android)\n");
        }
    else
        {
        Stdio.printf("FAIL: %d check(s)\n", gFails);
        }
    ux_and_test_call_later((pointer)&finish, (i32)300);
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
    ux_and_test_watchdog((i32)30000, (i32)2);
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
    ux_and_test_call_later((pointer)&check, (i32)800);
    }
void main(void)
    {
    gDriver = new UXAndroidDriver();
    ux_and_set_entry((pointer)&testBody);
    ux_and_shell_run();
    }
