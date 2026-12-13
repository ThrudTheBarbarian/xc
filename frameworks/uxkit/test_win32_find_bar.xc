// test_win32_find_bar.xc — UXFindBar on Win32 with keys through the real queue: a click in its native
// field, the letters typed into it (each WM_CHAR to the EDIT, as a keystroke reaches it), Return,
// Shift-Return (the keyboard state set with Shift held) and Escape; the bar finds in a native text
// view below it.  Run under Wine (run_win32_find_bar.sh).
#import <Stdio.xc>
#import "UXWin32Driver.xc"
#import "UXWin32.h.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXTextView.xc"
#import "UXFindBar.xc"

i32 SetKeyboardState(u8* keys);

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + (i32)1;
        }
    }

class Delegate : Object<UXApplicationDelegate>
    {
    UXWin32Driver* drv;
    UXApplication* app;
    // everything in the queue taken and dispatched (a message a thread posts itself does not end a
    // timed wait, so take them while there are any)
    void drain(void)
        {
        UXEvent* ev = new UXEvent();
        MSG peek;
        for (i32 n = (i32)0; n < (i32)200 && PeekMessageA((pointer)&peek, (pointer)0, (u32)0, (u32)0, (u32)0) != (i32)0; n = n + (i32)1)
            {
            drv.nextEvent((i32)0, ev);
            app.dispatchEvent(ev);
            }
        }
    void shift(bool held)
        {
        u8 keys[256];
        for (i32 k = (i32)0; k < (i32)256; k = k + (i32)1)
            {
            keys[k] = (u8)0;
            }
        if (held)
            {
            keys[(i32)$10] = (u8)$80;
            }
        SetKeyboardState(&keys[(i32)0]);
        }
    i32 applicationDidStart(UXApplication* a)
        {
        app = a;
        UXWindow* win = new UXWindow();
        UXView* content = new UXView();
        win.open((u8*)"Find", UXGeom.make((i16)80, (i16)80, (i16)380, (i16)260), content);
        UXFindBar* bar = new UXFindBar();
        content.addSubview(bar, UXGeom.make((i16)0, (i16)0, (i16)380, (i16)UX_BAR_HEIGHT));
        UXTextView* tv = new UXTextView();
        content.addSubview(tv, UXGeom.make((i16)0, (i16)30, (i16)380, (i16)200));
        tv.setText(String.withCString((u8*)"one two one three One"));
        bar.attachTo((UXFindable*)tv);
        app.addWindow(win);
        app.displayIfNeeded(); // the native EDIT and RichEdit made now, so the test can aim at them
        pointer hwnd = drv.windowNative(win.handle);
        pointer edit = FindWindowExA(hwnd, (pointer)0, (pointer)"EDIT", (pointer)0);
        ck(edit != (pointer)0, "the bar's field is a native EDIT");
        if (edit == (pointer)0)
            {
            return (i32)0;
            }
        // a click in the field, then "one" typed into it
        u32 lp = ((u32)12 << (u32)16) | (u32)20;
        PostMessageA(hwnd, (u32)WM_LBUTTONDOWN, (pointer)0, (pointer)lp);
        PostMessageA(hwnd, (u32)WM_LBUTTONUP, (pointer)0, (pointer)lp);
        self.drain();
        PostMessageA(edit, (u32)WM_CHAR, (pointer)(i32)'o', (pointer)1);
        PostMessageA(edit, (u32)WM_CHAR, (pointer)(i32)'n', (pointer)1);
        PostMessageA(edit, (u32)WM_CHAR, (pointer)(i32)'e', (pointer)1);
        self.drain();
        Stdio.printf("    (field '%s', count '%s', selection %d+%d)\n", bar.field.text(), bar.countText().cString(), tv.selectedRange().loc,
                     tv.selectedRange().len);
        ck(UXStr.same(bar.field.text(), (u8*)"one") && bar.countText().equals(String.withCString((u8*)"1 of 3")), "typed \"one\": found as it goes, 1 of 3");
        ck(tv.selectedRange().loc == (i32)0 && tv.selectedRange().len == (i32)3, "...the first selected in the native text view");
        // Return: the next
        PostMessageA(edit, (u32)WM_KEYDOWN, (pointer)VK_RETURN, (pointer)1);
        self.drain();
        ck(bar.countText().equals(String.withCString((u8*)"2 of 3")) && tv.selectedRange().loc == (i32)8, "Return: the next, 2 of 3 (byte 8 selected)");
        // Shift-Return: the previous
        self.shift(true);
        PostMessageA(edit, (u32)WM_KEYDOWN, (pointer)VK_RETURN, (pointer)1);
        self.drain();
        self.shift(false);
        ck(bar.countText().equals(String.withCString((u8*)"1 of 3")) && tv.selectedRange().loc == (i32)0, "Shift-Return: the previous, 1 of 3");
        // Escape: hidden, the find cleared
        PostMessageA(edit, (u32)WM_KEYDOWN, (pointer)$1B, (pointer)1);
        self.drain();
        ck(bar.isHidden() && tv.matchCount() == (i32)0, "Escape: the bar hidden and the find cleared");
        Stdio.printf(gFails == (i32)0 ? "PASS: the find bar on Win32\n" : "FAIL: the find bar on Win32 (%d)\n", gFails);
        PostQuitMessage((i32)0);
        return (i32)0;
        }
    }

void main(void)
    {
    UXWin32Driver* d = new UXWin32Driver();
    gDriver = d;
    Delegate* del = new Delegate();
    del.drv = d;
    UXApplication* app = new UXApplication();
    app.setDelegate(del);
    app.run();
    }
