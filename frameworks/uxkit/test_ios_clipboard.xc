// test_ios_clipboard.xc — UXPasteboard.general() and UIPasteboard's HTML and pictures (run_ios_clipboard.sh):
// another app's page and picture arrive as public.html and public.png, a drawn text view's copy puts its
// text and its HTML on the clipboard, and a picture of the app's own goes there as PNG.
#import <Stdio.xc>
#import "UXIosDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
extern void ux_ios_set_entry(pointer fn);
extern void ux_ios_shell_run(void);
extern void ux_ios_quit(i32 rc);
extern void ux_ios_test_watchdog(i32 ms, i32 rc);
extern void ux_ios_test_pasteboard_html(u8* html, u8* text);
extern void ux_ios_test_pasteboard_picture(i32 w, i32 h, u32* argb);
extern i32 ux_ios_test_pasteboard_length(u8* uti);
i32 gCkFails = 0;
void ckOtherHTML(u8* html, u8* text)
    {
    ux_ios_test_pasteboard_html(html, text);
    }
void ckOtherPicture(i32 w, i32 h, u32* argb)
    {
    ux_ios_test_pasteboard_picture(w, h, argb); // a UIImage, as Photos and Safari copy one
    }
i32 ckSystemLength(i32 kind)
    {
    return ux_ios_test_pasteboard_length(kind == (i32)UX_CLIP_TEXT ? (u8*)"public.utf8-plain-text" : (kind == (i32)UX_CLIP_HTML ? (u8*)"public.html" : (u8*)"public.png"));
    }
bool ckPictures(void)
    {
    return true;
    }
bool ckWritesPictures(void)
    {
    return true;
    }
#import "clip_kinds_body.xc"

void testBody(void)
    {
    ux_ios_test_watchdog((i32)30000, (i32)2);
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.running = true;
    gApp = app;
    clipKindsChecks();
    Stdio.printf(gCkFails == (i32)0 ? "PASS: the clipboard's HTML and pictures (iOS)\n" : "FAIL: %d check(s)\n", gCkFails);
    ux_ios_quit(gCkFails == (i32)0 ? (i32)0 : (i32)1);
    }
void main(void)
    {
    gDriver = new UXIosDriver();
    ux_ios_set_entry((pointer)&testBody);
    ux_ios_shell_run();
    }
