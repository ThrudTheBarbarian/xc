// test_web_textview_doc.xc — a text view laid out in a document, in a real browser
// (run_web_textview_doc.sh, tools/web_textview_doc.html plays the user): its content height follows its
// text (three lines take about three times one; narrower, taller); read-only (setEditable(false)) the
// page's editor is not contenteditable, the user's typing does not go in but a selection does, and the
// app's own insertText goes in; editable again, the user's typing goes in.
#import <Stdio.xc>
#import "UXWebDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXTextView.xc"
#import "UXGeometry.xc"
UXApplication* gTheApp;
i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
bool textIs(UXTextView* tv, u8* want)
    {
    return tv.text().equals(String.withCString(want));
    }
class Steps : Object<UXTextViewDelegate>
    {
    i32 step;
    void selectionDidChange(UXTextView* tv)
        {
        Range* r = tv.selectedRange();
        Stdio.printf("SEL %d: %d %d\n", step, r.loc, r.len);
        if (step == (i32)1 && r.len == (i32)4)
            {
            // the page tried to type into the read-only editor, then selected "Read": selectable, unchanged
            tv.nativeDidChange();
            ck(textIs(tv, (u8*)"Read me."), "read-only: the user's typing does not go in");
            ck(true, "...but the user's selection does");
            tv.setSelectedRange(Range.make((i32)0, (i32)0));
            tv.insertText(String.withCString((u8*)"Please "));
            tv.nativeDidChange();
            ck(textIs(tv, (u8*)"Please Read me."), "...while the app's own insertText goes in");
            tv.setEditable(true);
            step = (i32)2;
            Stdio.printf("STEP editable\n");
            }
        }
    void textDidChange(UXTextView* tv)
        {
        Stdio.printf("TEXT %d: %s\n", step, tv.text().cString());
        if (step == (i32)2 && textIs(tv, (u8*)"Please Read me.!"))
            {
            ck(tv.isEditable(), "editable again: the user's typing goes in");
            step = (i32)3;
            Stdio.printf(gFails == (i32)0 ? "PASS: a text view in a document (web)\n" : "FAIL: %d check(s)\n", gFails);
            gTheApp.stop();
            }
        }
    }
class Starter : Object<UXApplicationDelegate>
    {
    i32 applicationDidStart(UXApplication* a)
        {
        return (i32)0;
        }
    }
void main(void)
    {
    UXWebDriver* wd = new UXWebDriver();
    gDriver = wd;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    gApp = app;
    gTheApp = app;
    UXWindow* win = new UXWindow();
    win.open((u8*)"Doc", UXGeom.make((i16)0, (i16)0, (i16)300, (i16)300), new UXView());
    app.addWindow(win);
    UXTextView* tv = new UXTextView();
    Steps* steps = new Steps();
    tv.delegate = steps;
    win.contentView.addSubview(tv, UXGeom.make((i16)10, (i16)10, (i16)280, (i16)200));
    tv.setText(String.withCString((u8*)"One line."));
    win.tree.finalise();
    win.displayAll();
    ck(tv.isNative(), "the page made an editor");
    i32 h1 = tv.contentHeight();
    tv.setText(String.withCString((u8*)"One line.\nTwo lines.\nThree lines."));
    i32 h3 = tv.contentHeight();
    Stdio.printf("  (content height: one line %d, three lines %d)\n", h1, h3);
    ck(h1 > (i32)8 && h1 < (i32)60, "one line's content height is a line's");
    ck(h3 > h1 * (i32)2 && h3 < h1 * (i32)4, "three lines take about three times as much");
    tv.setText(String.withCString((u8*)"A long sentence that wraps once the view is narrow enough to need more than one line for it."));
    i32 wide = tv.contentHeight();
    tv.setFrame(UXGeom.make((i16)10, (i16)10, (i16)100, (i16)200)); // no display: the page has not had the new frame
    i32 narrow = tv.contentHeight(); // straight away, at the frame's new width
    Stdio.printf("  (wrapped: wide %d, narrow %d)\n", wide, narrow);
    ck(narrow > wide, "narrower, the text wraps to more lines and grows taller, at once");
    tv.setFrame(UXGeom.make((i16)10, (i16)10, (i16)280, (i16)200));
    win.displayAll();
    tv.setText(String.withCString((u8*)"Read me."));
    tv.setEditable(false);
    win.displayAll();
    steps.step = (i32)1;
    Stdio.printf("STEP readonly\n");
    app.setDelegate(new Starter());
    app.run(); // until the last step stops it
    if (steps.step != (i32)3)
        {
        Stdio.printf("FAIL: stopped at step %d\n", steps.step);
        }
    }
