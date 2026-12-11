// test_android_textview_doc.xc — a text view laid out in a document, on Android
// (run_android_textview_doc.sh): its content height follows its text (a line more, taller; narrower,
// more lines) so a document can size it to fit; read-only (setEditable(false)) the EditText offers the
// keyboard no input connection and refuses typing while the app's own insertText goes in; editable
// again, typing goes in.  The steps wait for Android's layout passes between them.
#import <Stdio.xc>
#import "UXAndroidDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXTextView.xc"
extern void ux_and_test_textview_type(i32 handle, i32 node, u8* text);
extern i32 ux_and_test_textview_editable(i32 handle, i32 node);
extern void ux_and_set_entry(pointer fn);
extern void ux_and_shell_run(void);
extern void ux_and_quit(i32 rc);
extern void ux_and_test_watchdog(i32 ms, i32 rc);
extern void ux_and_test_call_later(pointer fn, i32 ms);

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
UXWindow* gWin;
UXTextView* gTv;
i32 gH1;
i32 gH3;
i32 gWide;
void step5(void)
    {
    gTv.nativeDidChange();
    Stdio.printf("  (after typing: %s)\n", gTv.text().cString());
    ck(gTv.isEditable() && ux_and_test_textview_editable(gWin.handle, (i32)gTv.index) == (i32)1 && gTv.text().byteLength() == (u32)16,
       "editable again: typing goes in");
    Stdio.printf(gFails == (i32)0 ? "PASS: a text view in a document (Android)\n" : "FAIL: %d check(s)\n", gFails);
    ux_and_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }
void step4(void)
    {
    gTv.setSelectedRange(Range.make((i32)0, (i32)0));
    ux_and_test_textview_type(gWin.handle, (i32)gTv.index, (u8*)"XX");
    gTv.nativeDidChange();
    ck(!gTv.isEditable() && ux_and_test_textview_editable(gWin.handle, (i32)gTv.index) == (i32)0 && gTv.text().equals(String.withCString((u8*)"Read me.")),
       "read-only: no input connection, the typing is refused");
    gTv.insertText(String.withCString((u8*)"Please "));
    gTv.nativeDidChange();
    ck(gTv.text().equals(String.withCString((u8*)"Please Read me.")), "...while the app's own insertText goes in");
    gTv.setEditable(true);
    gTv.setSelectedRange(Range.make((i32)7, (i32)0));
    ux_and_test_textview_type(gWin.handle, (i32)gTv.index, (u8*)"!");
    ux_and_test_call_later((pointer)&step5, (i32)500);
    }
void step3(void)
    {
    gTv.setText(String.withCString((u8*)"Read me."));
    gTv.setEditable(false);
    ux_and_test_call_later((pointer)&step4, (i32)500);
    }
void step2(void)
    {
    gH3 = gTv.contentHeight();
    Stdio.printf("  (content height: one line %d, three lines %d)\n", gH1, gH3);
    ck(gH1 > (i32)8 && gH1 < (i32)80, "one line's content height is about a line's");
    ck(gH3 > gH1 + (i32)20 && gH3 < gH1 * (i32)4, "three lines take about two lines more");
    gTv.setText(String.withCString((u8*)"A long sentence that wraps once the view is narrow enough to need more than one line for it."));
    ux_and_test_call_later((pointer)&step2b, (i32)500);
    }
void step2b(void)
    {
    gWide = gTv.contentHeight();
    gTv.setFrame(UXGeom.make((i16)10, (i16)10, (i16)120, (i16)300)); // measured at once: no display pass between
    i32 narrow = gTv.contentHeight();
    Stdio.printf("  (wrapped: wide %d, narrow %d)\n", gWide, narrow);
    ck(narrow > gWide, "narrower, the text wraps to more lines and grows taller (asked straight after the frame changes)");
    ux_and_test_call_later((pointer)&step3, (i32)300);
    }
void step1(void)
    {
    ck(gTv.isNative(), "the backend made an EditText");
    gH1 = gTv.contentHeight();
    gTv.setText(String.withCString((u8*)"One line.\nTwo lines.\nThree lines."));
    ux_and_test_call_later((pointer)&step2, (i32)500);
    }
void testBody(void)
    {
    ux_and_test_watchdog((i32)30000, (i32)2);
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
    content.addSubview(gTv, UXGeom.make((i16)10, (i16)10, (i16)300, (i16)300));
    gTv.setText(String.withCString((u8*)"One line."));
    gWin.tree.finalise();
    gWin.displayAll();
    ux_and_test_call_later((pointer)&step1, (i32)700);
    }
void main(void)
    {
    gDriver = new UXAndroidDriver();
    ux_and_set_entry((pointer)&testBody);
    ux_and_shell_run();
    }
