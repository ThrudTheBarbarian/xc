// test_win32_textview_doc.xc — a text view laid out in a document, on Win32 (run_win32_textview_doc.sh):
// its content height follows its text (a line more, a taller height; narrower, more lines -- asked
// straight after the frame changes, before any display pass) so a
// document can size it to fit; read-only (setEditable(false)) the RichEdit refuses the user's typing
// (WM_CHAR, as a key press makes it) while the app's own insertText goes in; editable again, typing goes in.
#import <Stdio.xc>
#import "UXWin32Driver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXTextView.xc"

void w32Type(i32 handle, i32 node, u8* text)
    {
    W32TextView* r = W32TextView.at(handle, node);
    for (i32 i = (i32)0; r != (W32TextView*)0 && text[i] != (u8)0; i = i + (i32)1)
        {
        SendMessageA(r.hwnd, (u32)$0102, (pointer)(u32)text[i], (pointer)0); // WM_CHAR
        }
    }
i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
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
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Doc", UXGeom.make((i16)0, (i16)0, (i16)400, (i16)400), content);
    app.addWindow(win);
    UXTextView* tv = new UXTextView();
    content.addSubview(tv, UXGeom.make((i16)10, (i16)10, (i16)380, (i16)300));
    tv.setText(String.withCString((u8*)"One line."));
    win.tree.finalise();
    win.displayAll();
    ck(tv.isNative(), "the backend made a RichEdit");
    i32 h1 = tv.contentHeight();
    tv.setText(String.withCString((u8*)"One line.\nTwo lines.\nThree lines."));
    i32 h3 = tv.contentHeight();
    Stdio.printf("  (content height: one line %d, three lines %d)\n", h1, h3);
    ck(h1 > (i32)8 && h1 < (i32)60, "one line's content height is about a line's");
    ck(h3 > h1 + (i32)20 && h3 < h1 * (i32)4, "three lines take about two lines more");
    tv.setText(String.withCString((u8*)"A long sentence that wraps once the view is narrow enough to need more than one line for it."));
    i32 wide = tv.contentHeight();
    tv.setFrame(UXGeom.make((i16)10, (i16)10, (i16)120, (i16)300)); // measured at once: no display pass between
    i32 narrow = tv.contentHeight();
    Stdio.printf("  (wrapped: wide %d, narrow %d)\n", wide, narrow);
    ck(narrow > wide, "narrower, the text wraps to more lines and grows taller");

    tv.setText(String.withCString((u8*)"Read me."));
    tv.setEditable(false);
    tv.setSelectedRange(Range.make((i32)0, (i32)0));
    w32Type(win.handle, (i32)tv.index, (u8*)"XX");
    tv.nativeDidChange();
    ck(!tv.isEditable() && tv.text().equals(String.withCString((u8*)"Read me.")), "read-only: the RichEdit refuses the user's typing");
    tv.insertText(String.withCString((u8*)"Please "));
    tv.nativeDidChange();
    ck(tv.text().equals(String.withCString((u8*)"Please Read me.")), "...while the app's own insertText goes in");
    tv.setEditable(true);
    w32Type(win.handle, (i32)tv.index, (u8*)"!");
    tv.nativeDidChange();
    Stdio.printf("  (after typing: %s)\n", tv.text().cString());
    ck(tv.isEditable() && tv.text().byteLength() == (u32)16, "editable again: the user's typing goes in");
    Stdio.printf(gFails == (i32)0 ? "PASS: a text view in a document (Win32)\n" : "FAIL: %d check(s)\n", gFails);
    }
