// test_win32_clip_private.xc -- a private board in the clipboard's place (UXPasteboard.setGeneral) on
// Win32 (run_clip_private.sh, under Wine): the fields' EDITs and the text view's RichEdit cut, copy and
// paste through it on their own Control-C, -X and -V, and the system clipboard keeps what it had.  The
// checks are clip_private_body.xc's, the same on every backend.
#import <Stdio.xc>
#import "UXWin32Driver.xc"
#import "UXWin32.h.xc"
#import "clip_private_body.xc"
i32 GetKeyboardState(pointer state);
i32 SetKeyboardState(pointer state);

class W32Clip : ClipNative
    {
    UXWin32Driver* d;
    UXApplication* app;
    UXWindow* w;
    void systemSet(u8* s)
        {
        d.clipboardSetText(s);
        }
    u8* systemText(void)
        {
        return d.clipboardText();
        }
    // the native control's own Control key, as the keyboard sends it: the thread's key state with
    // Control down, the key posted, the loop turned (each event dispatched as the run loop does)
    bool act(UXView* v, u8* role)
        {
        pointer h = (pointer)0;
        UXTextView* tv = (UXTextView* ?)(Object*)v;
        if (tv != (UXTextView*)0)
            {
            W32TextView* r = W32TextView.at(tv.nativeWin, tv.nativeNode);
            h = r != (W32TextView*)0 ? r.hwnd : (pointer)0;
            }
        else
            {
            UXTextField* f = (UXTextField* ?)(Object*)v;
            W32Field* wf = f != (UXTextField*)0 ? (W32Field*)f.editor : (W32Field*)0;
            h = wf != (W32Field*)0 ? wf.ctl : (pointer)0;
            }
        if (h == (pointer)0)
            {
            return false;
            }
        u32 vk = UXPasteboard.streq(role, (u8*)"copy") ? (u32)'C' : UXPasteboard.streq(role, (u8*)"cut") ? (u32)'X' : (u32)'V';
        u8 ks[256];
        u8 was[256];
        GetKeyboardState((pointer)&ks[0]);
        for (i32 i = (i32)0; i < (i32)256; i = i + (i32)1)
            {
            was[i] = ks[i];
            }
        ks[$11] = (u8)$80; // VK_CONTROL
        SetKeyboardState((pointer)&ks[0]);
        PostMessageA(h, (u32)WM_KEYDOWN, (pointer)(i64)vk, (pointer)1);
        PostMessageA(h, (u32)$0101, (pointer)(i64)vk, (pointer)(i64)$C0000001); // WM_KEYUP
        MSG pm;
        for (i32 k = (i32)0; k < (i32)200 && PeekMessageA((pointer)&pm, (pointer)0, (u32)0, (u32)0, (u32)0) != (i32)0; k = k + (i32)1)
            {
            UXEvent* e = new UXEvent();
            d.nextEvent((i32)0, e);
            app.dispatchEvent(e);
            }
        SetKeyboardState((pointer)&was[0]);
        return true;
        }
    }

void main(void)
    {
    UXWin32Driver* d = new UXWin32Driver();
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    d.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)d);
    gApp = app;
    UXView* c = new UXView();
    UXWindow* w = new UXWindow();
    w.open((u8*)"Clipboard", UXGeom.make((i16)40, (i16)40, (i16)360, (i16)200), c);
    app.addWindow(w);
    u8* was = d.clipboardText();
    String* keep = was != (u8*)0 ? String.withCString(was) : (String*)0;
    W32Clip* n = new W32Clip();
    n.d = d;
    n.app = app;
    n.w = w;
    i32 fails = clipPrivateRun(w, c, n);
    d.clipboardSetText(keep != (String*)0 ? keep.cString() : (u8*)"");
    Stdio.printf(fails == (i32)0 ? "PASS: native text controls use a private board (Win32)\n" : "FAIL: %d check(s)\n", fails);
    }
