// test_win32_focus_skip.xc -- Tab and Shift-Tab pass over hidden and disabled views, on Win32
// (run_focus_skip.sh, under Wine).  The checks are focus_skip_body.xc's, the same on every backend.
#import <Stdio.xc>
#import "UXWin32Driver.xc"
#import "UXWin32.h.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXControl.xc"
#import "UXTextView.xc"
#import "focus_skip_body.xc"

// a Tab key down posted to hwnd, and the queue run until it is handled
void pressTab(UXWin32Driver* d, UXApplication* app, pointer hwnd)
    {
    PostMessageA(hwnd, (u32)WM_KEYDOWN, (pointer)9, (pointer)1);
    UXEvent* ev = new UXEvent();
    for (i32 i = (i32)0; i < (i32)12; i = i + (i32)1)
        {
        d.nextEvent((i32)20, ev);
        app.dispatchEvent(ev);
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
    w.open((u8*)"Compose", UXGeom.make((i16)40, (i16)40, (i16)360, (i16)300), c);
    app.addWindow(w);
    i32 fails = focusSkipRun(w, c, new FocusSkip());
    UXView* c2 = new UXView();
    UXWindow* w2 = new UXWindow();
    w2.open((u8*)"Body", UXGeom.make((i16)60, (i16)60, (i16)360, (i16)200), c2);
    app.addWindow(w2);
    FocusText* x = new FocusText();
    fails = focusTextRun(w2, c2, x);

    // the RichEdit's own Tab key, through the queue as the keyboard sends it
    Stdio.printf("the native text view's own Tab key\n");
    W32TextView* r = W32TextView.at(w2.handle, (i32)x.tv.index);
    fsCk(r != (W32TextView*)0 && r.hwnd != (pointer)0, "the text view is a RichEdit");
    if (r != (W32TextView*)0)
        {
        x.tv.setText(String.withCString((u8*)""));
        w2.makeFirstResponder((UXResponder*)x.tv);
        pressTab(d, app, r.hwnd);
        fsCk(x.at((UXResponder*)x.tv) && x.tv.text().byteLength() == (u32)1 && x.tv.text().cString()[0] == (u8)9,
             "Tab: a tab typed in the text, the keyboard stays");
        x.tv.setAcceptsTab(false);
        pressTab(d, app, r.hwnd);
        fsCk(x.at((UXResponder*)x.fb) && x.tv.text().byteLength() == (u32)1, "setAcceptsTab(false), Tab: on to the field after, nothing typed");
        }
    fails = gFsFails;
    Stdio.printf(fails == (i32)0 ? "PASS: Tab passes over hidden and disabled views (Win32)\n" : "FAIL: %d check(s)\n", fails);
    }
