// test_web_clip_private.xc -- a private board in the clipboard's place (UXPasteboard.setGeneral) in a
// real browser (run_web_clip_private.sh, headless Chrome, the worker run loop): the page's <input> over
// a field and the text view's editor cut, copy and paste through it on the user's copy, cut and paste
// events, and the browser's clipboard keeps what it had.  The browser's clipboard is the page's stand-in
// for it (ux_web_test_clip): a page reads the real one only asynchronously, with leave.  The checks are
// clip_private_body.xc's.
#import <Stdio.xc>
#import "UXWebDriver.xc"
#import "clip_private_body.xc"
extern i32 ux_web_test_clip(i32 op, u8* s, u8* out, i32 cap);

class WebClip : ClipNative
    {
    UXWebDriver* d;
    UXApplication* app;
    u8 buf[512];
    void systemSet(u8* s)
        {
        ux_web_test_clip((i32)3, s, (u8*)0, (i32)0);
        }
    u8* systemText(void)
        {
        return ux_web_test_clip((i32)4, (u8*)0, &buf[0], (i32)512) >= (i32)0 ? &buf[0] : (u8*)0;
        }
    bool act(UXView* v, u8* role)
        {
        i32 op = UXPasteboard.streq(role, (u8*)"copy") ? (i32)0 : UXPasteboard.streq(role, (u8*)"cut") ? (i32)1 : (i32)2;
        return ux_web_test_clip(op, (u8*)0, (u8*)0, (i32)0) == (i32)1;
        }
    // the page's notices (the input's text, a copy into the app's clipboard) through the ring
    void settle()
        {
        UXEvent* ev = new UXEvent();
        for (i32 i = (i32)0; i < (i32)10; i = i + (i32)1)
            {
            d.nextEvent((i32)20, ev);
            app.dispatchEvent(ev);
            }
        }
    }

void main(void)
    {
    UXWebDriver* d = new UXWebDriver();
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    d.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)d);
    gApp = app;
    UXView* c = new UXView();
    UXWindow* w = new UXWindow();
    w.open((u8*)"Clipboard", UXGeom.make((i16)0, (i16)0, (i16)340, (i16)180), c);
    app.addWindow(w);
    WebClip* n = new WebClip();
    n.d = d;
    n.app = app;
    i32 fails = clipPrivateRun(w, c, n);
    Stdio.printf(fails == (i32)0 ? "PASS: native text controls use a private board (web)\n" : "FAIL: %d check(s)\n", fails);
    }
