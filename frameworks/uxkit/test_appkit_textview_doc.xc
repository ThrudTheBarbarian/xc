// test_appkit_textview_doc.xc — a text view laid out in a document (run_appkit_textview_doc.sh): its
// content height follows its text (a line more, a taller height; narrower, more lines) so a document
// can size it to fit; and read-only (setEditable(false)) the NSTextView refuses the user's typing but
// still selects, while the app's own insertText goes in; editable again, the user's typing goes in.
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXTextView.xc"
void ux_ak_set_capture(i32 on);
extern void ux_ak_test_textview_type(i32 handle, i32 node, u8* text);
extern void ux_ak_test_runloop();
extern i32 ux_ak_test_textview_editable(i32 handle, i32 node);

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
    ux_ak_set_capture((i32)1);
    UXAppKitDriver* d = new UXAppKitDriver();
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
    ck(tv.isNative(), "the backend made an NSTextView");
    i32 h1 = tv.contentHeight();
    tv.setText(String.withCString((u8*)"One line.\nTwo lines.\nThree lines."));
    ux_ak_test_runloop();
    i32 h3 = tv.contentHeight();
    Stdio.printf("  (content height: one line %d, three lines %d)\n", h1, h3);
    ck(h1 > (i32)8 && h1 < (i32)60, "one line's content height is a line's");
    ck(h3 > h1 * (i32)2 && h3 < h1 * (i32)4, "three lines take about three times as much");
    tv.setText(String.withCString((u8*)"A long sentence that wraps once the view is narrow enough to need more than one line for it."));
    ux_ak_test_runloop();
    i32 wide = tv.contentHeight();
    tv.setFrame(UXGeom.make((i16)10, (i16)10, (i16)120, (i16)300));
    win.displayAll();
    ux_ak_test_runloop();
    i32 narrow = tv.contentHeight();
    Stdio.printf("  (wrapped: wide %d, narrow %d)\n", wide, narrow);
    ck(narrow > wide, "narrower, the text wraps to more lines and grows taller");

    tv.setText(String.withCString((u8*)"Read me."));
    tv.setEditable(false);
    ux_ak_test_runloop();
    Stdio.printf("  (native: %d)\n", ux_ak_test_textview_editable(win.handle, (i32)tv.index));
    ck(!tv.isEditable() && ux_ak_test_textview_editable(win.handle, (i32)tv.index) == (i32)2, "read-only: the NSTextView is not editable, still selectable");
    tv.setSelectedRange(Range.make((i32)0, (i32)0));
    ux_ak_test_textview_type(win.handle, (i32)tv.index, (u8*)"XX");
    ux_ak_test_runloop();
    tv.nativeDidChange();
    ck(tv.text().equals(String.withCString((u8*)"Read me.")), "...and refuses the user's typing");
    tv.insertText(String.withCString((u8*)"Please "));
    ux_ak_test_runloop();
    ck(tv.text().equals(String.withCString((u8*)"Please Read me.")), "...while the app's own insertText goes in");
    tv.setEditable(true);
    ux_ak_test_runloop();
    ux_ak_test_textview_type(win.handle, (i32)tv.index, (u8*)"!");
    ux_ak_test_runloop();
    tv.nativeDidChange();
    ck(tv.isEditable() && ux_ak_test_textview_editable(win.handle, (i32)tv.index) == (i32)3 && tv.text().byteLength() == (u32)16,
       "editable again: the user's typing goes in");

    // the drawn view (no native one): its own layout's height, and its own refusal
    UXTextView* drawn = new UXTextView();
    drawn.setText(String.withCString((u8*)"a\nb\nc"));
    i32 dh = drawn.contentHeight();
    drawn.setEditable(false);
    drawn.typeText(String.withCString((u8*)"zz"));
    ck(dh > (i32)20 && drawn.text().equals(String.withCString((u8*)"a\nb\nc")), "drawn: its lines' height, and read-only it takes no typing");
    Stdio.printf(gFails == (i32)0 ? "PASS: a text view in a document (AppKit)\n" : "FAIL: %d check(s)\n", gFails);
    }
