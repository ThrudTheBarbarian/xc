// test_appkit_textview.xc — UXTextView: the model on its own (before the native view exists), then
// the native NSTextView: content in and out as attributed runs, the selection, bold/italic/underline
// and alignment on the selection, typing, emoji, and undo and redo.
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXTextView.xc"
#import "UXGeometry.xc"
#import "format_checks.xc"
#import "UXHTMLText.xc"
extern i32 ux_ak_test_textview_spell_marks(i32 handle, i32 node);

extern void ux_ak_test_textview_type(i32 handle, i32 node, u8* text);
extern i32 ux_ak_test_textview_placeholder(i32 handle, i32 node, u8* out, i32 cap);
extern void ux_ak_test_runloop();
extern i32 ux_ak_test_textview_key(i32 handle, i32 node, i32 key, i32 shift);
extern i32 ux_ak_test_textview_para(i32 handle, i32 node, i32 b, i32* first, i32* head, i32* strike, i32* under);
extern i32 ux_ak_test_textview_look(i32 handle, i32 node, i32 b, i32* v, u8* fam, i32 cap);

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
void eqi(i32 got, i32 want, u8* what)
    {
    Stdio.printf("  %s %s = %d (want %d)\n", got == want ? (u8*)"ok  " : (u8*)"FAIL", what, got, want);
    if (got != want)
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
bool boldAt(UXTextView* tv, i32 i)
    {
    return UXTextStyle.at(tv.attributedText(), i).bold;
    }

// the full rich-text set, looked at in the NSTextView
class AKProbe : FormatProbe
    {
    i32 handle;
    i32 look(UXTextView* tv, i32 b, i32* v, u8* fam, i32 cap)
        {
        return ux_ak_test_textview_look(handle, (i32)tv.index, b, v, fam, cap);
        }
    void type(UXTextView* tv, u8* text)
        {
        ux_ak_test_textview_type(handle, (i32)tv.index, text);
        }
    }

class Watcher : Object<UXTextViewDelegate>
    {
    i32 changes;
    i32 selections;
    void init(void)
        {
        changes = (i32)0;
        selections = (i32)0;
        }
    void textDidChange(UXTextView* tv)
        {
        changes = changes + (i32)1;
        }
    void selectionDidChange(UXTextView* tv)
        {
        selections = selections + (i32)1;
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

    // ---- the model, before there is a native view ----
    UXTextView* tv = new UXTextView();
    Watcher* w = new Watcher();
    tv.delegate = w;
    tv.setText(String.withCString((u8*)"hello world"));
    ck(!tv.isNative(), "model: no native view yet");
    tv.setSelectedRange(Range.make((i32)0, (i32)5));
    tv.toggleBold();
    ck(boldAt(tv, (i32)0) && boldAt(tv, (i32)4) && !boldAt(tv, (i32)5), "model: bold over the selection only");
    tv.toggleBold();
    ck(!boldAt(tv, (i32)0), "model: toggling an all-bold selection turns it off");
    tv.undo();
    ck(boldAt(tv, (i32)0), "model: undo brings the bold back");
    tv.redo();
    ck(!boldAt(tv, (i32)0), "model: redo takes it away again");
    tv.setSelectedRange(Range.make((i32)11, (i32)0));
    tv.insertText(String.withCString((u8*)"!"));
    ck(textIs(tv, (u8*)"hello world!"), "model: typing at the caret");
    eqi(tv.selectedRange().loc, (i32)12, "model: the caret moves past what was typed");
    ck(w.changes >= (i32)4, "model: the delegate hears each change");

    // ---- the native view ----
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Text", UXGeom.make((i16)0, (i16)0, (i16)400, (i16)300), content);
    content.addSubview(tv, UXGeom.make((i16)10, (i16)10, (i16)380, (i16)280));
    win.tree.finalise();
    win.displayAll();
    ck(tv.isNative(), "native: the backend made an NSTextView");
    eqi((i32)tv.kind(), (i32)UXKindTextView, "native: the node is a text view");
    tv.nativeDidChange(); // read the content back from the NSTextView
    ck(textIs(tv, (u8*)"hello world!"), "native: it shows the model's text");

    tv.setSelectedRange(Range.make((i32)6, (i32)5));
    Range* sel = tv.selectedRange();
    eqi(sel.loc, (i32)6, "native: the selection is set");
    eqi(sel.len, (i32)5, "native: ...over five bytes");
    tv.toggleBold();
    ux_ak_test_runloop();
    ck(boldAt(tv, (i32)6) && boldAt(tv, (i32)10) && !boldAt(tv, (i32)5) && !boldAt(tv, (i32)11),
       "native: bold reads back from the NSTextView over the selection only");
    tv.toggleItalic();
    ux_ak_test_runloop();
    tv.toggleUnderline();
    ux_ak_test_runloop();
    UXTextStyle* st = UXTextStyle.at(tv.attributedText(), (i32)8);
    ck(st.bold && st.italic && st.underline, "native: bold, italic and underline together");
    tv.undo();
    st = UXTextStyle.at(tv.attributedText(), (i32)8);
    ck(st.bold && st.italic && !st.underline, "native: undo takes off the last (underline)");
    tv.redo();
    st = UXTextStyle.at(tv.attributedText(), (i32)8);
    ck(st.underline, "native: redo puts it back");

    tv.setSelectedRange(Range.make((i32)0, (i32)0));
    tv.setAlignment((i32)UX_ALIGN_CENTER);
    ux_ak_test_runloop();
    eqi(UXTextStyle.at(tv.attributedText(), (i32)3).alignment, (i32)UX_ALIGN_CENTER,
        "native: alignment covers the paragraph the caret is in");

    // An emoji is four UTF-8 bytes (two UTF-16 units on the native side).
    tv.setSelectedRange(Range.make((i32)12, (i32)0));
    tv.insertText(String.withCString((u8*)" \U0001F44B"));
    ux_ak_test_runloop();
    eqi(tv.length(), (i32)17, "native: an emoji counts four bytes");
    eqi(tv.selectedRange().loc, (i32)17, "native: the caret is after the emoji, in bytes");
    tv.setSelectedRange(Range.make((i32)13, (i32)4));
    tv.toggleBold();
    ux_ak_test_runloop();
    ck(boldAt(tv, (i32)13), "native: an emoji can be styled");

    i32 before = w.changes;
    tv.setSelectedRange(Range.make((i32)0, (i32)0));
    ux_ak_test_textview_type(win.handle, (i32)tv.index, (u8*)"Oh, ");
    ux_ak_test_runloop();
    ck(w.changes > before, "native: the user's typing reaches the delegate");
    String* all = tv.text();
    ck(streq(all.cString(), (u8*)"Oh, hello world! \U0001F44B"), "native: ...and the model");
    ck(boldAt(tv, (i32)10), "native: styles survive typing before them");
    tv.undo();
    ck(textIs(tv, (u8*)"hello world! \U0001F44B"), "native: undo takes the typing back out");

    // The editing shortcuts reach the focused view whatever the menus are.  (Not cut, copy and
    // paste: they would replace what is on the clipboard of whoever runs this.)
    ux_ak_test_runloop();
    eqi(ux_ak_test_textview_key(win.handle, (i32)tv.index, (i32)97, (i32)0), (i32)1, "keys: Command-A is taken");
    eqi(tv.selectedRange().len, tv.length(), "keys: ...and selects everything");
    tv.setSelectedRange(Range.make((i32)0, (i32)0));
    ux_ak_test_textview_type(win.handle, (i32)tv.index, (u8*)"Ah ");
    ux_ak_test_runloop();
    ux_ak_test_textview_key(win.handle, (i32)tv.index, (i32)122, (i32)0);
    ck(textIs(tv, (u8*)"hello world! \U0001F44B"), "keys: Command-Z undoes the typing");
    ux_ak_test_textview_key(win.handle, (i32)tv.index, (i32)122, (i32)1);
    ck(textIs(tv, (u8*)"Ah hello world! \U0001F44B"), "keys: Shift-Command-Z redoes it");

    // The look: text with no colour or size of its own takes the view's ink and default size, and
    // reads back as having none; a colour of its own stays.
    tv.setBackgroundColor((i32)0x202428);
    tv.setInk((i32)0xE8E8E8);
    tv.setCaretColor((i32)0xFFCC00);
    tv.setSelectionColor((i32)0x3A5A8A);
    tv.setDefaultFontSize((i32)18);
    AttributedString* lk = AttributedString.withString(String.withCString((u8*)"ink red"));
    UXTextStyle.setColor(lk, (i32)0xC03020, (i32)4, (i32)3);
    tv.setAttributedText(lk);
    tv.nativeDidChange();
    UXTextStyle* s0 = UXTextStyle.at(tv.attributedText(), (i32)0);
    UXTextStyle* s5 = UXTextStyle.at(tv.attributedText(), (i32)5);
    ck(s0.color == (i32)-1 && s0.size == (i16)0, "look: text in the ink and default size reads back as plain");
    eqi(s5.color, (i32)0xC03020, "look: a colour of its own stays");
    tv.setMonospace(true);
    tv.nativeDidChange();
    ck(!UXTextStyle.at(tv.attributedText(), (i32)0).monospace, "look: a monospace default is not read back as a style");
    tv.setMonospace(false);
    tv.setInk((i32)-1);
    tv.setBackgroundColor((i32)-1);
    tv.setDefaultFontSize((i32)0);

    // Content set by the app replaces everything and is not an undo step.
    AttributedString* as = AttributedString.withString(String.withCString((u8*)"plain bold"));
    UXTextStyle.setBold(as, true, (i32)6, (i32)4);
    tv.setAttributedText(as);
    ck(textIs(tv, (u8*)"plain bold") && boldAt(tv, (i32)6) && !boldAt(tv, (i32)0),
       "native: setAttributedText round-trips its runs");

    // ---- a placeholder while the text is empty, and the counts ----
    u8 phbuf[32];
    phbuf[0] = (u8)'A'; phbuf[1] = (u8)'d'; phbuf[2] = (u8)'d'; phbuf[3] = (u8)' '; phbuf[4] = (u8)'a'; phbuf[5] = (u8)' ';
    phbuf[6] = (u8)'n'; phbuf[7] = (u8)'o'; phbuf[8] = (u8)'t'; phbuf[9] = (u8)'e'; phbuf[10] = (u8)0;
    tv.setText(String.withCString((u8*)""));
    tv.setPlaceholder(&phbuf[0]);
    phbuf[0] = (u8)'X';
    u8 ph[64];
    i32 shows = ux_ak_test_textview_placeholder(win.handle, (i32)tv.index, &ph[0], (i32)64);
    ck(streq(tv.placeholderText(), (u8*)"Add a note") && streq(&ph[0], (u8*)"Add a note") && shows == (i32)1 && tv.showsPlaceholder(),
       "placeholder: copied, given to the NSTextView, shown while the text is empty");
    UXLabel* count = new UXLabel();
    tv.setCountLabel(count, true);
    ck(tv.wordCount() == (i32)0 && streq(count.title, (u8*)"0 words"), "the count label: 0 words while empty");
    ux_ak_test_textview_type(win.handle, (i32)tv.index, (u8*)"Bob kept  the keys");
    ck(ux_ak_test_textview_placeholder(win.handle, (i32)tv.index, &ph[0], (i32)64) == (i32)0 && !tv.showsPlaceholder(),
       "...typing hides it");
    ck(tv.wordCount() == (i32)4 && tv.characterCount() == (i32)18 && streq(count.title, (u8*)"4 words"),
       "4 words, 18 characters, and the count label follows the typing");
    tv.setText(String.withCString((u8*)""));
    ck(ux_ak_test_textview_placeholder(win.handle, (i32)tv.index, &ph[0], (i32)64) == (i32)1, "emptied, it shows again");
    tv.setPlaceholder((u8*)0);
    ck(tv.placeholderText() == (u8*)0 && ux_ak_test_textview_placeholder(win.handle, (i32)tv.index, &ph[0], (i32)64) == (i32)0,
       "nil takes it away");
    ck(UXTextView.wordsIn((u8*)" one\ttwo\nthree  ") == (i32)3 && UXTextView.charactersIn((u8*)"caf\u00e9") == (i32)4,
       "words split at spaces, tabs and line breaks; a UTF-8 sequence is one character");

    // ---- formatting: quotes, lists, strikethrough and links in the native view ----
    tv.setHTMLText((u8*)"<blockquote><div>said</div></blockquote><ul><li>item</li></ul><div><s>gone</s> <a href=\"https://e.example\">site</a></div>");
    i32 f1 = (i32)0;
    i32 h1 = (i32)0;
    i32 sk = (i32)0;
    i32 ul = (i32)0;
    ux_ak_test_textview_para(win.handle, (i32)tv.index, (i32)1, &f1, &h1, &sk, &ul);
    ck(f1 == (i32)24 && h1 == (i32)24, "native: a quoted paragraph indented one level");
    ux_ak_test_textview_para(win.handle, (i32)tv.index, (i32)6, &f1, &h1, &sk, &ul);
    ck(f1 == (i32)0 && h1 == (i32)18, "...a list item's later lines hang past its marker");
    i32 gone = (i32)5 + (i32)9; // "said\n" then the item's "\u2022 item\n" (4 + 5 bytes)
    ux_ak_test_textview_para(win.handle, (i32)tv.index, gone, &f1, &h1, &sk, &ul);
    ck(sk == (i32)1, "...strikethrough");
    ux_ak_test_textview_para(win.handle, (i32)tv.index, gone + (i32)5, &f1, &h1, &sk, &ul);
    ck(ul == (i32)1 && sk == (i32)0, "...a link shown underlined");
    // the user types in the native view: the link, the quote and the list survive the read-back
    ux_ak_test_textview_type(win.handle, (i32)tv.index, (u8*)"");
    tv.setSelectedRange(Range.make(tv.length(), (i32)0));
    ux_ak_test_textview_type(win.handle, (i32)tv.index, (u8*)"!");
    String* h = tv.htmlText();
    Stdio.printf("    (html after typing: %s)\n", h.cString());
    ck(h.contains(String.withCString((u8*)"<blockquote type=\"cite\">")) && h.contains(String.withCString((u8*)"<ul>\n<li>item</li>")) &&
       h.contains(String.withCString((u8*)"<s>gone</s>")) && h.contains(String.withCString((u8*)"<a href=\"https://e.example\">site</a>!")),
       "after typing natively: the quote, the item, the strikethrough and the link all still there");
    // quote level and a list by command, then Command-B through the native view's key path
    tv.setText(String.withCString((u8*)"one\ntwo"));
    tv.setSelectedRange(Range.make((i32)0, (i32)7));
    tv.toggleList((i32)UX_LIST_NUMBER);
    ck(tv.text().equals(String.withCString((u8*)"1. one\n2. two")), "native: a numbered list by command");
    tv.setSelectedRange(Range.make((i32)0, (i32)0));
    tv.increaseQuoteLevel();
    ux_ak_test_textview_para(win.handle, (i32)tv.index, (i32)0, &f1, &h1, &sk, &ul);
    ck(f1 == (i32)24 && h1 == (i32)(24 + 18), "...the first item quoted: indented, its later lines hanging past the marker");
    tv.setSelectedRange(Range.make((i32)3, (i32)3));
    ux_ak_test_textview_key(win.handle, (i32)tv.index, (i32)98, (i32)0); // Command-B
    ck(boldAt(tv, (i32)3) && !boldAt(tv, (i32)0), "Command-B in the NSTextView: the selection bold");
    ux_ak_test_textview_key(win.handle, (i32)tv.index, (i32)105, (i32)0);
    ux_ak_test_textview_key(win.handle, (i32)tv.index, (i32)117, (i32)0);
    UXTextStyle* ks = UXTextStyle.at(tv.attributedText(), (i32)3);
    ck(ks.italic && ks.underline, "...Command-I and Command-U");

    // ---- the full set: headings, fonts, sizes, colours, highlights, alignment, indents ----
    AKProbe* probe = new AKProbe();
    probe.handle = win.handle;
    gFails = gFails + FormatChecks.run(content, tv, probe, (i32)270);

    // ---- spelling and grammar ----
    Stdio.printf("-- spelling and grammar\n");
    tv.setText(String.withCString((u8*)"Teh quikc brown fox jumpd over the lazy dog."));
    String* html0 = UXHTMLText.fromAttributed(tv.attributedText(), (i32)0);
    eqi(tv.nativeSpelling(), (i32)UX_SPELL_TYPING, "spelling: the NSTextView checks spelling as the user types, by default");
    tv.setGrammarChecking(true);
    eqi(tv.nativeSpelling(), (i32)(UX_SPELL_TYPING | UX_SPELL_GRAMMAR), "spelling: grammar on, the NSTextView checks both");
    tv.undo(); // what is to undo before the checking, taken back: the text is the misspelled line again
    tv.setText(String.withCString((u8*)"Teh quikc brown fox jumpd over the lazy dog."));
    bool undoBefore = tv.canUndo();
    String* undoTextBefore = tv.text();
    i32 marked = tv.checkSpellingNow();
    ck(marked >= (i32)2, "spelling: Check Document Now marks the misspelled words (Teh, quikc, jumpd)");
    ck(ux_ak_test_textview_spell_marks(win.handle, (i32)tv.index) >= (i32)2, "spelling: ...shown as the layout's marks");
    ck(tv.text().equals(String.withCString((u8*)"Teh quikc brown fox jumpd over the lazy dog.")) &&
       UXHTMLText.fromAttributed(tv.attributedText(), (i32)0).equals(html0),
       "spelling: the text and its HTML are unchanged by the checking");
    ck(tv.canUndo() == undoBefore, "spelling: ...and the undo history is as it was");
    if (undoBefore)
        {
        tv.undo();
        ck(!tv.text().equals(undoTextBefore), "spelling: ...an undo still takes back the last edit, not the checking");
        tv.redo();
        }
    tv.setSelectedRange(Range.make((i32)0, (i32)0));
    ck(tv.selectNextMisspelling() && tv.selectedRange().len > (i32)0, "spelling: the next misspelling selected");
    tv.setEditable(false);
    eqi(tv.nativeSpelling(), (i32)0, "spelling: read-only, the NSTextView checks nothing");
    tv.setEditable(true);
    tv.setSpellChecking(false);
    eqi(tv.nativeSpelling(), (i32)0, "spelling: setSpellChecking(false): off natively");
    eqi(ux_ak_test_textview_spell_marks(win.handle, (i32)tv.index), (i32)0, "spelling: ...and its marks are gone");
    tv.setSpellChecking(true);
    tv.setGrammarChecking(false);
    eqi(tv.nativeSpelling(), (i32)UX_SPELL_TYPING, "spelling: back on, grammar off");

    if (gFails == (i32)0)
        {
        Stdio.printf("PASS: UXTextView on AppKit\n");
        }
    else
        {
        Stdio.printf("FAIL: %d check(s)\n", gFails);
        }
    }
