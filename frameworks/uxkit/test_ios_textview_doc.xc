// test_ios_textview_doc.xc — a text view laid out in a document, on iOS in the simulator
// (run_ios_textview_doc.sh): its content height follows its text (a line more, a taller height;
// narrower, more lines) so a document can size it to fit; read-only (setEditable(false)) the UITextView
// is not editable but still selects, the keyboard's typing does not go in, and the app's own insertText
// does; editable again, the keyboard's typing goes in.
#import <Stdio.xc>
#import "UXIosDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXTextView.xc"
extern void ux_ios_test_textview_type(i32 handle, i32 node, u8* text);
extern i32 ux_ios_test_textview_editable(i32 handle, i32 node);
extern void ux_ios_set_entry(pointer fn);
extern void ux_ios_shell_run(void);
extern void ux_ios_quit(i32 rc);
extern void ux_ios_test_watchdog(i32 ms, i32 rc);
extern void ux_ios_test_call_later(pointer fn, i32 ms);

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
UXTextView* gTv;
UXWindow* gWin;
i32 gH1;
i32 gH3;
i32 gWide;
void finish(void)
    {
    UXTextView* tv = gTv;
    i32 h = gWin.handle;
    i32 n = (i32)tv.index;

    tv.setText(String.withCString((u8*)"Read me."));
    tv.setEditable(false);
    Stdio.printf("  (native: %d)\n", ux_ios_test_textview_editable(h, n));
    ck(!tv.isEditable() && ux_ios_test_textview_editable(h, n) == (i32)2, "read-only: the UITextView is not editable, still selectable");
    tv.setSelectedRange(Range.make((i32)0, (i32)0));
    ux_ios_test_textview_type(h, n, (u8*)"XX");
    tv.nativeDidChange();
    Stdio.printf("  (after the keyboard typed: \"%s\")\n", tv.text().cString());
    ck(tv.text().equals(String.withCString((u8*)"Read me.")), "...and the keyboard's typing does not go in");
    tv.insertText(String.withCString((u8*)"Please "));
    ck(tv.text().equals(String.withCString((u8*)"Please Read me.")), "...while the app's own insertText does");
    tv.setEditable(true);
    ux_ios_test_textview_type(h, n, (u8*)"!");
    tv.nativeDidChange();
    ck(tv.isEditable() && ux_ios_test_textview_editable(h, n) == (i32)3 && tv.text().byteLength() == (u32)16,
       "editable again: the keyboard's typing goes in");
    Stdio.printf(gFails == (i32)0 ? "PASS: a text view in a document (iOS)\n" : "FAIL: %d check(s)\n", gFails);
    ux_ios_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }
// narrower, measured straight after setFrame: no display pass or run-loop turn has given the
// UITextView its new width yet, so the height must be the one at the width asked for
void narrowed(void)
    {
    gTv.setFrame(UXGeom.make((i16)10, (i16)40, (i16)120, (i16)300));
    i32 narrow = gTv.contentHeight();
    Stdio.printf("  (wrapped: wide %d, narrow %d, straight after setFrame)\n", gWide, narrow);
    ck(narrow > gWide * (i32)3 / (i32)2, "narrower, measured straight after setFrame: the text wraps to more lines and grows taller");
    gWin.displayAll();
    ux_ios_test_call_later((pointer)&finish, (i32)300);
    }
void heights(void)
    {
    UXTextView* tv = gTv;
    ck(tv.isNative(), "the backend made a UITextView");
    gH1 = tv.contentHeight();
    tv.setText(String.withCString((u8*)"One line.\nTwo lines.\nThree lines."));
    gH3 = tv.contentHeight();
    Stdio.printf("  (content height: one line %d, three lines %d)\n", gH1, gH3);
    ck(gH1 > (i32)8 && gH1 < (i32)70, "one line's content height is a line's (and its insets)");
    ck(gH3 > gH1 + (i32)20 && gH3 < gH1 * (i32)4, "three lines take two lines more");
    tv.setText(String.withCString((u8*)"A long sentence that wraps once the view is narrow enough to need more than one line for it."));
    gWide = tv.contentHeight();
    ux_ios_test_call_later((pointer)&narrowed, (i32)100);
    }
void testBody(void)
    {
    ux_ios_test_watchdog((i32)30000, (i32)2);
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.running = true;
    gApp = app;
    UXView* content = new UXView();
    gWin = new UXWindow();
    gWin.open((u8*)"Doc", UXGeom.make((i16)0, (i16)0, (i16)sw, (i16)sh), content);
    app.addWindow(gWin);
    gTv = new UXTextView();
    content.addSubview(gTv, UXGeom.make((i16)10, (i16)40, (i16)300, (i16)300));
    gTv.setText(String.withCString((u8*)"One line."));
    gWin.tree.finalise();
    gWin.displayAll();
    ux_ios_test_call_later((pointer)&heights, (i32)800);
    }
void main(void)
    {
    gDriver = new UXIosDriver();
    ux_ios_set_entry((pointer)&testBody);
    ux_ios_shell_run();
    }
