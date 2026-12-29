// test_android_clipboard.xc — UXPasteboard.general() and Android's ClipboardManager (run_android_clipboard.sh):
// the text both ways; another app's page (a ClipData with htmlText) arrives as public.html; a drawn text
// view's copy puts its text with its HTML there; another app's picture (a MediaStore item's content: URI)
// arrives as PNG; a picture is not written (clip_kinds_body.xc).
#import <Stdio.xc>
#import "UXAndroidDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
extern void ux_and_set_entry(pointer fn);
extern void ux_and_shell_run(void);
extern void ux_and_quit(i32 rc);
extern void ux_and_test_watchdog(i32 ms, i32 rc);
extern void ux_and_test_call_later(pointer fn, i32 ms);
extern void ux_and_test_clip_html(u8* html, u8* text);
extern i32 ux_and_test_clip_length(i32 kind);
extern i32 ux_and_test_clip_picture(i32 w, i32 h, u32* argb);
extern void ux_and_test_clip_cleanup(void);
i32 gCkFails = 0;
void ckOtherHTML(u8* html, u8* text)
    {
    ux_and_test_clip_html(html, text);
    }
void ckOtherPicture(i32 w, i32 h, u32* argb)
    {
    ux_and_test_clip_picture(w, h, argb); // a content: URI with an image type, as a gallery's Copy puts one
    }
i32 ckSystemLength(i32 kind)
    {
    return ux_and_test_clip_length(kind);
    }
bool ckPictures(void)
    {
    return true;
    }
// pictures are read here, not written: the body's write checks are skipped (ckWritesPictures)
bool ckWritesPictures(void)
    {
    return false;
    }
#import "clip_kinds_body.xc"
UXWindow* gWin;
void finish(void)
    {
    ux_and_quit(gCkFails == (i32)0 ? (i32)0 : (i32)1);
    }
void check(void)
    {
    UXPasteboard* pb = UXPasteboard.general();
    pb.writeText((u8*)"x9-Bridge-Password");
    callback clipText u8*(void) = &gDriver.clipboardText;
    ckk(ckSame(clipText ? clipText() : (u8*)0, (u8*)"x9-Bridge-Password"), "writeText reaches the system clipboard");
    clipKindsChecks();
    ux_and_test_clip_cleanup();
    Stdio.printf(gCkFails == (i32)0 ? "PASS: the clipboard (Android)\n" : "FAIL: %d check(s)\n", gCkFails);
    ux_and_test_call_later((pointer)&finish, (i32)300);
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
    gWin = new UXWindow();
    gWin.open((u8*)"Clipboard", UXGeom.make((i32)0, (i32)0, (i32)sw, (i32)sh), new UXView());
    app.addWindow(gWin);
    gWin.displayAll();
    ux_and_test_call_later((pointer)&check, (i32)2000); // once the window has the focus: only then does the clipboard answer
    }
void main(void)
    {
    gDriver = new UXAndroidDriver();
    ux_and_set_entry((pointer)&testBody);
    ux_and_shell_run();
    }
