// test_appkit_label_style.xc — UXLabel.setWraps and setTextStyle on AppKit's native labels (capture
// mode: real NSTextFields, no window shown): a wrapping label word-wraps (its line break mode reads
// back), a plain one still cuts with "..."; the title style's font is the system's Title 1, larger
// than the body's, the caption's smaller; and a picture of them for a person to look at.
#import <Stdio.xc>
#import "Files.xc"
#import "PlatformCore.xc"
#import "UXAppKitDriver.xc"
#import "UXWindow.xc"
#import "UXPng.xc"

extern void ux_ak_set_capture(i32 on);
extern i32 ux_ak_label_wraps(i32 handle, i32 node);
extern i32 ux_ak_label_font_size(i32 handle, i32 node);

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
UXLabel* label(UXView* content, u8* text, i32 x, i32 y, i32 w, i32 h)
    {
    UXLabel* l = new UXLabel();
    l.setTitle(text);
    content.addSubview(l, UXGeom.make((i16)x, (i16)y, (i16)w, (i16)h));
    return l;
    }
void main(void)
    {
    ux_ak_set_capture((i32)1);
    gDriver = new UXAppKitDriver();
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    if (!gDriver.boot(&sw, &sh))
        {
        Stdio.printf("SKIP: no AppKit\n");
        return;
        }
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"labels", UXGeom.make((i16)0, (i16)60, (i16)360, (i16)260), content);
    UXLabel* title = label(content, (u8*)"Your recovery phrase", (i32)16, (i32)12, (i32)328, (i32)30);
    title.setTextStyle((i32)UX_TEXT_TITLE);
    UXLabel* body = label(content, (u8*)"Body text", (i32)16, (i32)48, (i32)328, (i32)18);
    UXLabel* wrap = label(content, (u8*)"These words are the master key to your encrypted mail. With them you can get all of it back on a new device.", (i32)16, (i32)72, (i32)200, (i32)80);
    wrap.setWraps(true);
    UXLabel* cut = label(content, (u8*)"These words are the master key to your encrypted mail.", (i32)16, (i32)160, (i32)200, (i32)18);
    UXLabel* cap = label(content, (u8*)"Caption", (i32)16, (i32)190, (i32)200, (i32)16);
    cap.setTextStyle((i32)UX_TEXT_CAPTION);
    UXLabel* head = label(content, (u8*)"Headline", (i32)16, (i32)212, (i32)200, (i32)18);
    head.setTextStyle((i32)UX_TEXT_HEADLINE);
    win.tree.finalise();
    win.displayAll();
    gDriver.windowInvalidate(win.handle);
    i32 h = win.handle;
    i32 nTitle = (i32)title.index;
    i32 nBody = (i32)body.index;
    ck(ux_ak_label_wraps(h, (i32)wrap.index) == (i32)1, "a wrapping label word-wraps");
    ck(ux_ak_label_wraps(h, (i32)cut.index) == (i32)0, "a plain one still cuts with ...");
    i32 ft = ux_ak_label_font_size(h, nTitle);
    i32 fb = ux_ak_label_font_size(h, nBody);
    i32 fc = ux_ak_label_font_size(h, (i32)cap.index);
    Stdio.printf("  (title %d pt, body %d pt, caption %d pt)\n", ft, fb, fc);
    ck(ft > fb && fb > fc && fc > (i32)0, "title larger than body, body larger than caption");
    String* shot = Platform.env(String.withCString("UX_LABEL_SHOT"));
    if (shot.byteLength() > (u32)0)
        {
        UXImage* img = win.snapshot((UXRect*)0);
        if (img != (UXImage*)0)
            {
            Files.writeData(shot, UXPng.encode(img));
            }
        }
    if (gFails == (i32)0)
        {
        Stdio.printf("PASS: label wrapping and text styles (AppKit)\n");
        }
    else
        {
        Stdio.printf("FAIL: %d check(s)\n", gFails);
        }
    }
