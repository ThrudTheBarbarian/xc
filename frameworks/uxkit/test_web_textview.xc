// test_web_textview.xc — UXTextView in a real browser (the web-textview gate): its editor is a
// contenteditable the page puts over the view.  tools/web_textview.html plays the user, and this
// side answers each of its steps:
//   1. the content set here is on the page, "world" bold;
//   2. the user types " 👋" at the end: the view hears it and its text is read back from the page;
//   3. the user selects "hello": the view hears it and makes it italic, which the page shows;
//   4. the user presses the undo key: the italic goes, on the page and in the view;
//   5. the user presses it again: the typing goes too, as one step;
//   6. the user presses Tab: a tab is typed (acceptsTab, the default); with setAcceptsTab(false) Tab
//      moves the keyboard on to the next text view, where the user's typing then goes.
#import <Stdio.xc>
#import "UXWebDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXTextView.xc"
#import "UXSpelling.xc"
#import "UXText.xc"
#import "UXGeometry.xc"
#import "format_checks.xc"

extern i32 ux_tv_test_look(i32 win, i32 node, i32 b, i32* v, u8* fam, i32 cap);
extern i32 ux_tv_test_type(i32 win, i32 node, u8* text);

UXApplication* gTheApp;
UXWindow* gWebWin;
// the full rich-text set, looked at in the page's editor (computed styles); typing as the user types
class WebProbe : FormatProbe
    {
    i32 look(UXTextView* tv, i32 b, i32* v, u8* fam, i32 cap)
        {
        return ux_tv_test_look(gWebWin.handle, (i32)tv.index, b, v, fam, cap);
        }
    void type(UXTextView* tv, u8* text)
        {
        ux_tv_test_type(gWebWin.handle, (i32)tv.index, text);
        tv.nativeDidChange(); // (the page's own notice comes through the ring later)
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
bool streq(u8* a, u8* b)
    {
    i32 i = (i32)0;
    while (a[i] != (u8)0 && a[i] == b[i])
        {
        i = i + (i32)1;
        }
    return a[i] == b[i];
    }
bool textIs(UXTextView* tv, u8* want)
    {
    String* t = tv.text();
    return streq(t.cString(), want);
    }

class Steps : Object<UXTextViewDelegate>
    {
    i32 step;
    UXTextView* first; // the text view the steps are about
    UXTextView* next;  // the one after it, where Tab moves the keyboard
    void init(void)
        {
        step = (i32)0;
        }
    void textDidChange(UXTextView* tv)
        {
        String* t = tv.text();
        Stdio.printf("TEXT %d: %s\n", step, t.cString());
        if (step == (i32)7 && tv == first && t.contains(String.withCString((u8*)"\t")))
            {
            ck(gWebWin.firstResponder == (UXResponder*)first, "Tab in the editor: a tab typed (acceptsTab), the keyboard stays");
            first.setAcceptsTab(false);
            step = (i32)8;
            Stdio.printf("STEP tab-out\n");
            return;
            }
        if (step == (i32)8)
            {
            // the page pressed Tab, then typed "x" where the keyboard was
            ck(tv == next && textIs(next, (u8*)"x") && gWebWin.firstResponder == (UXResponder*)next,
               "setAcceptsTab(false), Tab: the keyboard went on to the next text view, and the typing with it");
            ck(!first.text().contains(String.withCString((u8*)"x")), "...nothing typed in the first");
            step = (i32)9;
            Stdio.printf(gFails == (i32)0 ? "PASS: UXTextView in a browser\n" : "FAIL: %d check(s)\n", gFails);
            gTheApp.stop();
            return;
            }
        if (step == (i32)0 && textIs(tv, (u8*)"hello world \U0001F44B"))
            {
            ck(UXTextStyle.at(tv.attributedText(), (i32)6).bold, "the bold survives typing after it");
            ck(!UXTextStyle.at(tv.attributedText(), (i32)0).bold, "...and stays where it was");
            step = (i32)1;
            Stdio.printf("STEP typed\n");
            }
        else if (step == (i32)2 && textIs(tv, (u8*)"hello world \U0001F44B") &&
                 !UXTextStyle.at(tv.attributedText(), (i32)0).italic)
            {
            step = (i32)3;
            Stdio.printf("STEP undone-italic\n");
            }
        else if (step == (i32)3 && textIs(tv, (u8*)"hello world"))
            {
            ck(UXTextStyle.at(tv.attributedText(), (i32)6).bold, "undo keeps the bold that was set");
            step = (i32)4;
            Stdio.printf("STEP undone-typing\n"); // the page checks, then moves the caret: on to formatting
            }
        else if (step == (i32)5 && UXTextStyle.at(tv.attributedText(), (i32)9).bold)
            {
            AttributedString* fa = tv.attributedText();
            ck(!UXTextStyle.at(fa, (i32)5).bold && UXTextStyle.at(fa, (i32)12).bold, "Command-B in the editor: the selection bold, nothing else");
            String* fh = tv.htmlText();
            Stdio.printf("    (html: %s)\n", fh.cString());
            ck(fh.contains(String.withCString((u8*)"<blockquote type=\"cite\">")) && fh.contains(String.withCString((u8*)"<li><b>item</b></li>")) &&
               fh.contains(String.withCString((u8*)"<s>gone</s>")) && fh.contains(String.withCString((u8*)"<a href=\"https://e.example\">site</a>")),
               "...read back from the page: the quote, the item, the strikethrough and the link all still there");
            step = (i32)6;
            // the full set: headings, fonts, sizes, colours, highlights, alignment, indents
            gFails = gFails + FormatChecks.run(gWebWin.contentView, tv, new WebProbe(), (i32)200);
            // spelling: the browser's checker may send the text to a server, so the web never spell
            // checks: spellcheck is written false whatever the app asks, and never in the HTML
            Stdio.printf("-- spelling\n");
            String* sh0 = tv.htmlText();
            ck(UXSpelling.isOnDeviceOnly() && tv.isSpellChecking() && tv.nativeSpelling() == (i32)0,
               "spelling: on the device only by default, so a fresh editor's spellcheck reads false");
            tv.setSpellChecking(true);
            ck(tv.nativeSpelling() == (i32)0, "spelling: ...still false when setSpellChecking(true) is asked");
            UXSpelling.setOnDeviceOnly(false);
            tv.setSpellChecking(true);
            ck(tv.nativeSpelling() == (i32)0 && !UXSpelling.isAvailable(),
               "spelling: setOnDeviceOnly(false) does not open the browser's checker: spellcheck still false, not available");
            ck(UXText.contains(UXSpelling.unavailableReason(), (u8*)"browser"), "spelling: the reason names the browser");
            UXMenu* sm = new UXMenu();
            UXSpelling* sc = UXSpelling.addSpellingItems(sm, (UXView*)tv);
            ck(!sc.typingItem.enabled && !sc.grammarItem.enabled && !sc.typingItem.checked,
               "spelling: the menu's toggles dimmed and unmarked");
            ck(tv.htmlText().equals(sh0) && !sh0.contains(String.withCString((u8*)"spellcheck")),
               "spelling: the HTML unchanged and without the attribute");
            UXSpelling.setOnDeviceOnly(true);
            // Tab: typed here by default, then (setAcceptsTab(false)) on to the next view
            gWebWin.makeFirstResponder((UXResponder*)tv);
            step = (i32)7;
            Stdio.printf("STEP tab\n");
            }
        }
    void selectionDidChange(UXTextView* tv)
        {
        Range* r = tv.selectedRange();
        Stdio.printf("SEL %d: %d %d\n", step, r.loc, r.len);
        if (step == (i32)4)
            {
            // formatting: a quote, a list item, strikethrough and a link, and "item" selected for the
            // page's Command-B
            step = (i32)5;
            tv.setHTMLText((u8*)"<blockquote><div>said</div></blockquote><ul><li>item</li></ul><div><s>gone</s> <a href=\"https://e.example\">site</a></div>");
            tv.setSelectedRange(Range.make((i32)9, (i32)4)); // "said\n" then the bullet and its space: "item"
            Stdio.printf("STEP fmt\n");
            return;
            }
        if (step == (i32)1 && r.loc == (i32)0 && r.len == (i32)5)
            {
            tv.toggleItalic();
            ck(UXTextStyle.at(tv.attributedText(), (i32)2).italic, "italic over the user's selection");
            step = (i32)2;
            Stdio.printf("STEP italic\n");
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
    gWebWin = win;
    win.open((u8*)"Text", UXGeom.make((i16)0, (i16)0, (i16)300, (i16)260), new UXView());
    app.addWindow(win);
    UXTextView* tv = new UXTextView();
    Steps* steps = new Steps();
    tv.delegate = steps;
    steps.first = tv;
    win.contentView.addSubview(tv, UXGeom.make((i16)10, (i16)10, (i16)280, (i16)140));
    AttributedString* as = AttributedString.withString(String.withCString((u8*)"hello world"));
    UXTextStyle.setBold(as, true, (i32)6, (i32)5);
    tv.setAttributedText(as);
    // a sensitive one beside it (the page checks it takes no spellcheck, correction or suggestions)
    UXTextView* words = new UXTextView();
    win.contentView.addSubview(words, UXGeom.make((i16)10, (i16)160, (i16)280, (i16)80));
    words.setSensitive(true);
    words.setPlaceholder((u8*)"Add a note"); // the page checks it shows while the view is empty
    words.delegate = steps;
    steps.next = words;
    win.tree.finalise();
    win.displayAll();
    ck(tv.isNative(), "the page made an editor");
    tv.nativeDidChange(); // read it back from the page
    ck(textIs(tv, (u8*)"hello world") && UXTextStyle.at(tv.attributedText(), (i32)7).bold,
       "the page has the content, with its runs");
    tv.setBackgroundColor((i32)0x202428); // the page checks the editor takes the look
    tv.setInk((i32)0xE8E8E8);
    Stdio.printf("STEP ready\n");
    app.setDelegate(new Starter());
    app.run(); // until the last step stops it
    if (steps.step != (i32)9)
        {
        Stdio.printf("FAIL: stopped at step %d\n", steps.step);
        }
    }
