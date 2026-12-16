// test_appkit_clip_private.xc — a private board in the clipboard's place (UXPasteboard.setGeneral) on
// AppKit: the native fields' editors and the native text view cut, copy and paste through it, as the
// Edit menu's items and the text view's Command keys reach them, and NSPasteboard's general pasteboard
// keeps what it had (run_appkit_clipboard.sh).  What the clipboard held is put back after.
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "clip_private_body.xc"
void ux_ak_set_capture(i32 on);
u8* ux_ak_clip_text(void);
void ux_ak_test_pasteboard_set(u8* s);
i32 ux_ak_test_responder_action(i32 handle, u8* sel);
i32 ux_ak_test_window_key_equivalent(i32 handle, u8* key, i32 shift);

class AKClip : ClipNative
    {
    UXWindow* w;
    void systemSet(u8* s)
        {
        ux_ak_test_pasteboard_set(s);
        }
    u8* systemText(void)
        {
        return ux_ak_clip_text();
        }
    // a field: the Edit menu's item, sent to its editor; the text view: its Command key
    bool act(UXView* v, u8* role)
        {
        if ((UXTextView* ?)(Object*)v != (UXTextView*)0)
            {
            u8* k = UXPasteboard.streq(role, (u8*)"copy") ? (u8*)"c" : UXPasteboard.streq(role, (u8*)"cut") ? (u8*)"x" : (u8*)"v";
            return ux_ak_test_window_key_equivalent(w.handle, k, (i32)0) != (i32)0;
            }
        u8* sel = UXPasteboard.streq(role, (u8*)"copy") ? (u8*)"copy:" : UXPasteboard.streq(role, (u8*)"cut") ? (u8*)"cut:" : (u8*)"paste:";
        return ux_ak_test_responder_action(w.handle, sel) != (i32)0;
        }
    }

void main(void)
    {
    ux_ak_set_capture((i32)1);
    UXAppKitDriver* d = new UXAppKitDriver();
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    d.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)d);
    gApp = app;
    u8* was = ux_ak_clip_text();
    String* keep = was != (u8*)0 ? String.withCString(was) : (String*)0;
    UXView* c = new UXView();
    UXWindow* w = new UXWindow();
    w.open((u8*)"Clipboard", UXGeom.make((i16)40, (i16)40, (i16)360, (i16)200), c);
    app.addWindow(w);
    AKClip* n = new AKClip();
    n.w = w;
    i32 fails = clipPrivateRun(w, c, n);
    ux_ak_test_pasteboard_set(keep != (String*)0 ? keep.cString() : (u8*)"");
    Stdio.printf(fails == (i32)0 ? "PASS: native text controls use a private board (AppKit)\n" : "FAIL: %d check(s)\n", fails);
    }
