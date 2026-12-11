// test_gtk_textview_doc.xc — a text view laid out in a document (run_gtk_linux.sh test_gtk_textview_doc): its
// content height follows its text (a line more, a taller height; narrower, more lines) so a document
// can size it to fit; and read-only (setEditable(false)) the GtkTextView refuses the user's typing but
// still selects, while the app's own insertText goes in; editable again, the user's typing goes in.
#import <Stdio.xc>
#import "UXGtkDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXTextView.xc"
extern void ux_gtk_test_textview_type(i32 handle, i32 node, u8* text);
extern void ux_gtk_pump();
extern i32 ux_gtk_test_textview_editable(i32 handle, i32 node);
i32 usleep(u32 us);
// a few frames: GTK sizes a widget on its next frame, not when it is asked to
void settle(void)
    {
    for (i32 i = (i32)0; i < (i32)10; i = i + (i32)1)
        {
        ux_gtk_pump();
        usleep((u32)20000);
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
    UXGtkDriver* d = new UXGtkDriver();
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    if (!d.boot(&sw, &sh))
        {
        Stdio.printf("SKIP: no display\n");
        return;
        }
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
    settle();
    ck(tv.isNative(), "the backend made an GtkTextView");
    i32 h1 = tv.contentHeight();
    tv.setText(String.withCString((u8*)"One line.\nTwo lines.\nThree lines."));
    settle();
    i32 h3 = tv.contentHeight();
    Stdio.printf("  (content height: one line %d, three lines %d)\n", h1, h3);
    ck(h1 > (i32)8 && h1 < (i32)60, "one line's content height is a line's");
    ck(h3 > h1 * (i32)2 && h3 < h1 * (i32)4, "three lines take about three times as much");
    tv.setText(String.withCString((u8*)"A long sentence that wraps once the view is narrow enough to need more than one line for it."));
    settle();
    i32 wide = tv.contentHeight();
    tv.setFrame(UXGeom.make((i16)10, (i16)10, (i16)120, (i16)300));
    win.displayAll();
    i32 narrow = tv.contentHeight(); // straight away: no frame has applied the new width yet
    settle();
    i32 later = tv.contentHeight();
    Stdio.printf("  (wrapped: wide %d, narrow %d at once, %d after its frames)\n", wide, narrow, later);
    ck(later == narrow, "...the same height the view settles to");
    ck(narrow > wide, "narrower, the text wraps to more lines and grows taller, at once");

    tv.setText(String.withCString((u8*)"Read me."));
    tv.setEditable(false);
    settle();
    Stdio.printf("  (native: %d)\n", ux_gtk_test_textview_editable(win.handle, (i32)tv.index));
    ck(!tv.isEditable() && ux_gtk_test_textview_editable(win.handle, (i32)tv.index) == (i32)0, "read-only: the GtkTextView is not editable, and shows no caret");
    tv.setSelectedRange(Range.make((i32)0, (i32)0));
    ux_gtk_test_textview_type(win.handle, (i32)tv.index, (u8*)"XX");
    settle();
    tv.nativeDidChange();
    ck(tv.text().equals(String.withCString((u8*)"Read me.")), "...and refuses the user's typing");
    tv.insertText(String.withCString((u8*)"Please "));
    settle();
    ck(tv.text().equals(String.withCString((u8*)"Please Read me.")), "...while the app's own insertText goes in");
    tv.setEditable(true);
    settle();
    ux_gtk_test_textview_type(win.handle, (i32)tv.index, (u8*)"!");
    settle();
    tv.nativeDidChange();
    ck(tv.isEditable() && ux_gtk_test_textview_editable(win.handle, (i32)tv.index) == (i32)3 && tv.text().byteLength() == (u32)16,
       "editable again: the user's typing goes in");

    // the drawn view (no native one): its own layout's height, and its own refusal
    UXTextView* drawn = new UXTextView();
    drawn.setText(String.withCString((u8*)"a\nb\nc"));
    i32 dh = drawn.contentHeight();
    drawn.setEditable(false);
    drawn.typeText(String.withCString((u8*)"zz"));
    ck(dh > (i32)20 && drawn.text().equals(String.withCString((u8*)"a\nb\nc")), "drawn: its lines' height, and read-only it takes no typing");
    Stdio.printf(gFails == (i32)0 ? "PASS: a text view in a document (GTK)\n" : "FAIL: %d check(s)\n", gFails);
    }
