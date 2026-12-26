// test_win32_textlinks.xc — links in a read-only RichEdit (textlinks_body.xc): the press, a move when
// it drags, and the release go to the RichEdit as the button's own messages.
#import "UXWin32Driver.xc"
#import "textlinks_body.xc"

i32 w32Click(i32 h, i32 n, i32 byte, i32 drag)
    {
    W32TextView* r = W32TextView.at(h, n);
    if (r == (W32TextView*)0)
        {
        return (i32)0;
        }
    i32 x = (i32)0;
    i32 y = (i32)0;
    i32 lh = (i32)0;
    r.caretRectBytes(byte, &x, &y, &lh);
    x = x + (i32)2;
    y = y + lh / (i32)2;
    i32 ux = drag != (i32)0 ? x + (i32)80 : x;
    SendMessageA(r.hwnd, (u32)$0201, (pointer)(i64)1, (pointer)(i64)((y << (i32)16) | (x & (i32)$FFFF))); // WM_LBUTTONDOWN, MK_LBUTTON
    if (drag != (i32)0)
        {
        SendMessageA(r.hwnd, (u32)$0200, (pointer)(i64)1, (pointer)(i64)((y << (i32)16) | (ux & (i32)$FFFF))); // WM_MOUSEMOVE
        }
    SendMessageA(r.hwnd, (u32)$0202, (pointer)(i64)0, (pointer)(i64)((y << (i32)16) | (ux & (i32)$FFFF))); // WM_LBUTTONUP
    return (i32)1;
    }

void main(void)
    {
    UXWin32Driver* d = new UXWin32Driver();
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    d.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    gApp = app;
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Links", UXGeom.make((i16)40, (i16)40, (i16)400, (i16)160), content);
    app.addWindow(win);
    UXTextView* tv = tlMake(content);
    win.tree.finalise();
    win.displayAll();
    i32 f = tlRun(win, tv, &w32Click, (tlPump_t*)0);
    Stdio.printf(f == (i32)0 ? "PASS: links in a read-only text view (Win32)\n" : "FAIL: %d check(s)\n", f);
    }
