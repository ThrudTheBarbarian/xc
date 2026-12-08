// test_win32_label_style.xc — UXLabel.setWraps and setTextStyle where Win32 draws labels itself (GDI,
// run under Wine by run_win32_label_style.sh): a wrapping label puts ink on several line bands, a
// plain one on one; a title's ink is taller than body's.  A picture of them for a person to look at.
#import <Stdio.xc>
#import "Files.xc"
#import "PlatformCore.xc"
#import "UXWin32Driver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXPng.xc"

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
    c.addSubview(l, UXGeom.make((i16)10, (i16)y, (i16)200, (i16)h));
    return l;
    }
// The rows in [y0, y1) of the picture that have dark pixels (ink) in x [0, 220).
i32 inkRows(UXImage* img, i32 y0, i32 y1)
    {
    i32 n = (i32)0;
    for (i32 y = y0; y < y1 && y < img.h; y = y + (i32)1)
        {
        bool ink = false;
        for (i32 x = (i32)0; x < (i32)220 && x < img.w && !ink; x = x + (i32)1)
            {
            u32 p = img.pixelRaw(x, y);
            i32 g = (i32)((p >> (u32)8) & (u32)255);
            ink = g < (i32)110;
            }
        if (ink)
            {
            n = n + (i32)1;
            }
        }
    return n;
    }
void main(void)
    {
    UXWin32Driver* d = new UXWin32Driver();
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    if (!d.boot(&sw, &sh))
        {
        Stdio.printf("SKIP: no Windows\n");
        return;
        }
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)d);
    gApp = app;
    UXView* c = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Labels", UXGeom.make((i16)40, (i16)40, (i16)320, (i16)300), c);
    app.addWindow(win);
    UXLabel* title = label(c, (u8*)"Recovery", (i32)10, (i32)36);
    title.setTextStyle((i32)UX_TEXT_TITLE);
    label(c, (u8*)"Body text", (i32)56, (i32)20);
    UXLabel* wrap = label(c, (u8*)"These words are the master key to your encrypted mail. With them you can get all of it back.", (i32)86, (i32)110);
    wrap.setWraps(true);
    label(c, (u8*)"These words are the master key to your encrypted mail.", (i32)206, (i32)20);
    win.displayAll();
    d.pumpMessages((i32)200, new UXEvent());
    UXImage* img = win.snapshot((UXRect*)0);
    if (img == (UXImage*)0)
        {
        Stdio.printf("FAIL: no snapshot\n");
        return;
        }
    String* shot = Platform.env(String.withCString("UX_LABEL_SHOT"));
    if (shot.byteLength() > (u32)0)
        {
        Files.writeData(shot, UXPng.encode(img));
        }
    i32 titleInk = inkRows(img, (i32)10, (i32)46);
    i32 bodyInk = inkRows(img, (i32)56, (i32)76);
    i32 wrapInk = inkRows(img, (i32)86, (i32)196);
    i32 plainInk = inkRows(img, (i32)206, (i32)226);
    Stdio.printf("  (ink rows: title %d, body %d, wrapped %d, plain %d)\n", titleInk, bodyInk, wrapInk, plainInk);
    ck(titleInk > bodyInk, "a title's text is taller than body's");
    ck(wrapInk >= plainInk * (i32)2 + (i32)4, "a wrapping label draws several lines, a plain one one");
    if (gFails == (i32)0)
        {
        Stdio.printf("PASS: label wrapping and text styles (Win32)\n");
        }
    else
        {
        Stdio.printf("FAIL: %d check(s)\n", gFails);
        }
    }
