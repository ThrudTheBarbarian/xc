// test_format_bar.xc — rich text's formatting: strikethrough, links, lists, quote levels, font family
// and size, text colour and highlight, alignment, headings and indents on a text view, their HTML both
// ways, list markers kept right as the user types, and UXFormatBar following the
// selection and acting on it.  Headless: the view draws itself (no driver); the native views are each
// backend's own test (test_<backend>_format_bar).
#import <Stdio.xc>
#import "UXFormatBar.xc"

i32 gFails;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + (i32)1;
        }
    }
bool has(String* s, u8* w)
    {
    return s.contains(String.withCString(w));
    }
bool textIs(UXTextView* tv, u8* want)
    {
    return tv.text().equals(String.withCString(want));
    }
class LinkAsker : Object<UXFormatBarDelegate>
    {
    i32 asked;
    String* shown;
    String* answer;
    void formatBarWantsLink(UXFormatBar* bar, String* current, callback done void(String* url))
        {
        asked = asked + (i32)1;
        shown = current;
        done(answer);
        }
    }
// the key a user presses with the command key (Control here, with no driver)
UXEvent* cmdKey(u8 letter)
    {
    UXEvent* e = new UXEvent();
    e.key = (u16)letter;
    e.modifiers = gUXCommandModifier;
    return e;
    }
UXEvent* key(u16 k)
    {
    UXEvent* e = new UXEvent();
    e.key = k;
    return e;
    }

void main(void)
    {
    gFails = (i32)0;
    UXTextView* tv = new UXTextView();

    // ---- strikethrough ----
    tv.setText(String.withCString((u8*)"keep this gone"));
    tv.setSelectedRange(Range.make((i32)10, (i32)4));
    tv.toggleStrikethrough();
    ck(tv.selectionStyle().strike, "strikethrough over the selection");
    ck(has(tv.htmlText(), (u8*)"<s>gone</s>"), "...written as <s>");
    tv.toggleStrikethrough();
    ck(!tv.selectionStyle().strike, "...and off again");

    // ---- links ----
    tv.setText(String.withCString((u8*)"see the site now"));
    tv.setSelectedRange(Range.make((i32)8, (i32)4));
    tv.setLink(String.withCString((u8*)"https://example.org/a?b=1&c=2"));
    ck(tv.linkAt((i32)8) != (String*)0 && tv.linkAt((i32)8).equals(String.withCString((u8*)"https://example.org/a?b=1&c=2")) && tv.linkAt((i32)7) == (String*)0,
       "a link over the selection, on those bytes only");
    String* lh = tv.htmlText();
    ck(has(lh, (u8*)"<a href=\"https://example.org/a?b=1&amp;c=2\">site</a>"), "...written as <a href>, its & escaped");
    tv.setSelectedRange(Range.make((i32)10, (i32)0));
    Range* lr = tv.linkRange((i32)10);
    ck(lr != (Range*)0 && lr.loc == (i32)8 && lr.len == (i32)4 && tv.selectionLink() != (String*)0, "the caret inside it: the link's extent and address");
    tv.setLink((String*)0);
    ck(tv.linkAt((i32)8) == (String*)0, "nil with the caret in a link takes it off");
    tv.setText(String.withCString((u8*)"go "));
    tv.setSelectedRange(Range.make((i32)3, (i32)0));
    tv.setLink(String.withCString((u8*)"https://x.example"));
    ck(textIs(tv, (u8*)"go https://x.example") && tv.linkAt((i32)3) != (String*)0, "with nothing selected and no link there, the address goes in, linked");

    // ---- HTML in: links, strikethrough, quotes, lists ----
    tv.setHTMLText((u8*)"<div>Hi <a href='https://e.example/x'>there</a> <del>old</del></div><blockquote type=\"cite\"><div>quoted</div><blockquote><div>deeper</div></blockquote></blockquote><ul><li>one</li><li>two</li></ul><ol><li>first</li><li>second</li></ol>");
    String* t = tv.text();
    ck(t.equals(String.withCString((u8*)"Hi there old\nquoted\ndeeper\n\u2022 one\n\u2022 two\n1. first\n2. second")),
       "HTML in: the items get their markers, numbered in an <ol>");
    Stdio.printf("    (text: %s)\n", t.cString());
    AttributedString* m = tv.attributedText();
    ck(UXTextStyle.at(m, (i32)3).link != (String*)0 && UXTextStyle.at(m, (i32)9).strike, "...a link and a <del>");
    ck(UXTextStyle.at(m, (i32)13).quote == (i32)1 && UXTextStyle.at(m, (i32)20).quote == (i32)2 && UXTextStyle.at(m, (i32)27).quote == (i32)0,
       "...quote depths 1 and 2, and none after");
    ck(UXTextStyle.at(m, (i32)27).list == (i32)UX_LIST_BULLET && UXTextStyle.at(m, (i32)(27 + 18)).list == (i32)UX_LIST_NUMBER, "...bulleted and numbered items");
    // and out again: the same structure
    String* out = tv.htmlText();
    Stdio.printf("    (html: %s)\n", out.cString());
    ck(has(out, (u8*)"<blockquote type=\"cite\">") && has(out, (u8*)"<ul>\n<li>one</li>\n<li>two</li>\n</ul>") &&
       has(out, (u8*)"<ol>\n<li>first</li>\n<li>second</li>\n</ol>") && has(out, (u8*)"<s>old</s>") && has(out, (u8*)"href=\"https://e.example/x\""),
       "HTML out: blockquotes, <ul> and <ol> without the markers, <s>, <a href>");
    UXTextView* back = new UXTextView();
    back.setHTMLText(out.cString());
    ck(back.text().equals(t) && back.htmlText().equals(out), "...and in again: the same text, the same HTML");

    // ---- lists by command ----
    tv.setText(String.withCString((u8*)"apples\npears\nplums"));
    tv.setSelectedRange(Range.make((i32)2, (i32)10)); // the first two paragraphs
    tv.toggleList((i32)UX_LIST_BULLET);
    ck(textIs(tv, (u8*)"\u2022 apples\n\u2022 pears\nplums") && tv.listKind() == (i32)UX_LIST_BULLET, "bullets on the paragraphs the selection touches");
    tv.setSelectedRange(Range.make((i32)6, (i32)0));
    tv.toggleList((i32)UX_LIST_BULLET);
    ck(textIs(tv, (u8*)"apples\n\u2022 pears\nplums") && tv.listKind() == (i32)UX_LIST_NONE, "...the same button on an item: that item stops being one");
    tv.undo();
    ck(textIs(tv, (u8*)"\u2022 apples\n\u2022 pears\nplums"), "...one undo step");
    tv.setText(String.withCString((u8*)"a\nb\nc"));
    tv.setSelectedRange(Range.make((i32)0, (i32)5));
    tv.toggleList((i32)UX_LIST_NUMBER);
    ck(textIs(tv, (u8*)"1. a\n2. b\n3. c"), "numbers, counting up");
    // Return at the end of item 2: a new item, numbered, and the one after it numbered again
    tv.setSelectedRange(Range.make((i32)9, (i32)0));
    tv.insertText(String.withCString((u8*)"\n"));
    ck(textIs(tv, (u8*)"1. a\n2. b\n3. \n4. c"), "Return in an item: a new item after it, and the rest numbered again");
    Range* cr = tv.selectedRange();
    ck(cr.loc == (i32)13 && cr.len == (i32)0, "...the caret after the new item's marker");
    tv.insertText(String.withCString((u8*)"\n"));
    ck(textIs(tv, (u8*)"1. a\n2. b\n\n1. c") && tv.selectedRange().loc == (i32)10 && UXTextStyle.at(tv.attributedText(), (i32)10).list == (i32)UX_LIST_NONE,
       "Return in an empty item: the list ends there, the caret on the empty line (the items after it a new list)");
    // typing in an item, and deleting its marker
    tv.setText(String.withCString((u8*)"x\ny"));
    tv.setSelectedRange(Range.make((i32)0, (i32)3));
    tv.toggleList((i32)UX_LIST_BULLET);
    tv.setSelectedRange(Range.make((i32)0, (i32)4)); // the first item's marker
    tv.insertText(String.withCString((u8*)""));
    ck(textIs(tv, (u8*)"x\n\u2022 y") && UXTextStyle.at(tv.attributedText(), (i32)0).list == (i32)UX_LIST_NONE,
       "its marker deleted: the paragraph stops being an item");

    // ---- quote levels ----
    tv.setText(String.withCString((u8*)"said\nreply"));
    tv.setSelectedRange(Range.make((i32)1, (i32)0));
    tv.increaseQuoteLevel();
    tv.increaseQuoteLevel();
    ck(tv.quoteLevel() == (i32)2 && UXTextStyle.at(tv.attributedText(), (i32)7).quote == (i32)0, "two levels in, the paragraph only");
    ck(has(tv.htmlText(), (u8*)"<blockquote type=\"cite\">\n<blockquote type=\"cite\">\n<div>said</div>"), "...two blockquotes");
    tv.decreaseQuoteLevel();
    ck(tv.quoteLevel() == (i32)1, "...and one back out");

    // ---- the rest of the set: each set, written, read back the same ----
    tv.setText(String.withCString((u8*)"Title\nsome body text here\nlast"));
    tv.setSelectedRange(Range.make((i32)1, (i32)0));
    tv.setHeading((i32)2);
    ck(tv.headingLevel() == (i32)2 && UXTextStyle.at(tv.attributedText(), (i32)7).heading == (i32)0, "heading 2 on the caret's paragraph only");
    String* hh = tv.htmlText();
    ck(has(hh, (u8*)"<h2>Title</h2>"), "...written as <h2>");
    tv.setSelectedRange(Range.make((i32)11, (i32)4)); // "body"
    tv.setFontFamily(String.withCString((u8*)"Georgia"));
    tv.setFontSize((i32)18);
    tv.setColor((i32)$D0021B);
    tv.setHighlight((i32)$FFF176);
    UXTextStyle* bs = tv.selectionStyle();
    ck(bs.font != (String*)0 && bs.font.equals(String.withCString((u8*)"Georgia")) && bs.size == (i16)18 && bs.color == (i32)$D0021B &&
       bs.background == (i32)$FFF176, "font family, size, colour and highlight over the selection");
    ck(UXTextStyle.at(tv.attributedText(), (i32)10).font == (String*)0, "...on those bytes only");
    hh = tv.htmlText();
    Stdio.printf("    (html: %s)\n", hh.cString());
    ck(has(hh, (u8*)"<span style=\"color:#d0021b;font-size:18px;font-family:'Georgia';background-color:#fff176\">body</span>"),
       "...written as one <span>: color, font-size, font-family and background-color");
    tv.setSelectedRange(Range.make((i32)8, (i32)0));
    tv.setAlignment((i32)UX_ALIGN_JUSTIFY);
    tv.indent();
    tv.indent();
    ck(tv.alignmentOfSelection() == (i32)UX_ALIGN_JUSTIFY && tv.indentLevel() == (i32)2 && tv.quoteLevel() == (i32)0,
       "justified and indented two steps, no quote");
    tv.outdent();
    ck(tv.indentLevel() == (i32)1, "...one step back out");
    tv.setSelectedRange(Range.make((i32)28, (i32)0));
    tv.setAlignment((i32)UX_ALIGN_CENTER);
    hh = tv.htmlText();
    ck(has(hh, (u8*)"<div style=\"text-align:justify;margin-left:40px\">some ") && has(hh, (u8*)"<div style=\"text-align:center\">last</div>") &&
       !has(hh, (u8*)"blockquote"), "...written as text-align and margin-left, not a blockquote");
    UXTextView* rt = new UXTextView();
    rt.setHTMLText(hh.cString());
    AttributedString* rm = rt.attributedText();
    UXTextStyle* r0 = UXTextStyle.at(rm, (i32)0);
    UXTextStyle* r1 = UXTextStyle.at(rm, (i32)12);
    UXTextStyle* r2 = UXTextStyle.at(rm, (i32)8);
    ck(rt.text().equals(tv.text()) && r0.heading == (i32)2 && !r0.bold, "HTML in: the heading again (not bold of its own)");
    ck(r1.font != (String*)0 && r1.font.equals(String.withCString((u8*)"Georgia")) && r1.size == (i16)18 && r1.color == (i32)$D0021B &&
       r1.background == (i32)$FFF176, "...the family, size, colour and highlight");
    ck(r2.alignment == (i32)UX_ALIGN_JUSTIFY && r2.indent == (i32)1 && r2.quote == (i32)0 &&
       UXTextStyle.at(rm, (i32)28).alignment == (i32)UX_ALIGN_CENTER, "...the alignments and the indent");
    ck(rt.htmlText().equals(hh), "...and out again: the same HTML");
    // other mail's markup for the same
    rt.setHTMLText((u8*)"<h1 style=\"text-align:right\">Big</h1><p style=\"margin-left: 2em\"><font face=\"Verdana\">v</font> <span style=\"background: #ff0\">y</span></p><h5>small</h5>");
    rm = rt.attributedText();
    ck(UXTextStyle.at(rm, (i32)0).heading == (i32)1 && UXTextStyle.at(rm, (i32)0).alignment == (i32)UX_ALIGN_RIGHT, "<h1 style=text-align>: a right-aligned heading 1");
    ck(UXTextStyle.at(rm, (i32)4).indent == (i32)1 && UXTextStyle.at(rm, (i32)4).font != (String*)0 &&
       UXTextStyle.at(rm, (i32)4).font.equals(String.withCString((u8*)"Verdana")) && UXTextStyle.at(rm, (i32)6).background == (i32)$FFFF00,
       "...margin-left in ems an indent, <font face>, a background shorthand");
    ck(UXTextStyle.at(rm, (i32)8).heading == (i32)0 && UXTextStyle.at(rm, (i32)8).bold, "...an <h5> bold body text");
    tv.undo();
    ck(tv.alignmentOfSelection() == (i32)UX_ALIGN_LEFT, "each an undoable step");

    // ---- keys in the drawn view ----
    tv.setText(String.withCString((u8*)"press"));
    tv.setSelectedRange(Range.make((i32)0, (i32)5));
    tv.keyDown(cmdKey((u8)98));
    ck(tv.selectionStyle().bold, "Control-B: bold");
    tv.keyDown(cmdKey((u8)105));
    tv.keyDown(cmdKey((u8)117));
    ck(tv.selectionStyle().italic && tv.selectionStyle().underline, "Control-I and -U");

    // ---- the bar ----
    UXFormatBar* bar = new UXFormatBar();
    LinkAsker* asker = new LinkAsker();
    bar.delegate = (UXFormatBarDelegate*)asker;
    tv.setText(String.withCString((u8*)"plain bold"));
    bar.setTarget(tv);
    tv.setSelectedRange(Range.make((i32)6, (i32)4));
    bar.perform((i32)UX_FMT_CMD_BOLD);
    ck(tv.selectionStyle().bold && bar.isOn((i32)UX_FMT_CMD_BOLD), "the bar's Bold: the selection bold, and the button down");
    tv.setSelectedRange(Range.make((i32)0, (i32)5));
    ck(!bar.isOn((i32)UX_FMT_CMD_BOLD), "...the selection moves to plain text: the button up");
    tv.setSelectedRange(Range.make((i32)7, (i32)0));
    ck(bar.isOn((i32)UX_FMT_CMD_BOLD), "...the caret in the bold word: down again");
    bar.perform((i32)UX_FMT_CMD_BULLETS);
    ck(bar.isOn((i32)UX_FMT_CMD_BULLETS) && tv.listKind() == (i32)UX_LIST_BULLET, "Bulleted list: the paragraph an item, the button down");
    ck(!bar.isEnabled((i32)UX_FMT_CMD_QUOTE_LESS) && bar.isEnabled((i32)UX_FMT_CMD_QUOTE_MORE), "quote: out disabled at depth 0, in enabled");
    bar.perform((i32)UX_FMT_CMD_QUOTE_MORE);
    ck(tv.quoteLevel() == (i32)1 && bar.isEnabled((i32)UX_FMT_CMD_QUOTE_LESS), "...one level in, and out enabled");
    tv.setSelectedRange(Range.make((i32)4, (i32)5));
    asker.answer = String.withCString((u8*)"https://a.example");
    bar.perform((i32)UX_FMT_CMD_LINK);
    ck(asker.asked == (i32)1 && asker.shown == (String*)0 && tv.linkAt((i32)5) != (String*)0 && bar.isOn((i32)UX_FMT_CMD_LINK),
       "Link: the delegate asked (no link yet), the address set, the button down");
    tv.setSelectedRange(Range.make((i32)6, (i32)0));
    asker.answer = (String*)0;
    bar.perform((i32)UX_FMT_CMD_LINK);
    ck(asker.shown != (String*)0 && tv.linkAt((i32)5) == (String*)0, "...again with the caret in it: shown the address, nil takes it off");
    // the pop-ups and the paragraph buttons follow the selection too
    tv.readOnly = false;
    tv.setHTMLText((u8*)"<h3>Head</h3><div style=\"text-align:right;margin-left:40px\">plain <span style=\"font-family:'Georgia';font-size:20px;color:#123456;background-color:#FFF176\">fancy</span></div>");
    bar.refresh();
    tv.setSelectedRange(Range.make((i32)1, (i32)0));
    ck(bar.popupFor((i32)UX_FMT_CMD_HEADING).selectedTag() == (i32)3 && bar.isOn((i32)UX_FMT_CMD_ALIGN_LEFT) &&
       !bar.isEnabled((i32)UX_FMT_CMD_INDENT_LESS), "in the heading: Heading 3, left-aligned, no indent to take out");
    tv.setSelectedRange(Range.make((i32)12, (i32)2));
    UXPopUpButton* fp = bar.popupFor((i32)UX_FMT_CMD_FONT);
    UXPopUpButton* cp = bar.popupFor((i32)UX_FMT_CMD_COLOR);
    Stdio.printf("    (font %s, size %s, colour %s, highlight %s)\n", fp.selectedTitle(), bar.popupFor((i32)UX_FMT_CMD_SIZE).selectedTitle(),
                 cp.selectedTitle(), bar.popupFor((i32)UX_FMT_CMD_HIGHLIGHT).selectedTitle());
    ck(UXStr.same(fp.selectedTitle(), (u8*)"Georgia") && bar.popupFor((i32)UX_FMT_CMD_SIZE).selectedTag() == (i32)20 &&
       cp.selectedTag() == (i32)$123456 && UXStr.same(cp.selectedTitle(), (u8*)"#123456") &&
       bar.popupFor((i32)UX_FMT_CMD_HIGHLIGHT).selectedTag() == (i32)$FFF176 && bar.popupFor((i32)UX_FMT_CMD_HEADING).selectedTag() == (i32)0,
       "in \"fancy\": its family, size, colour (one no swatch has, added) and highlight; body text");
    ck(bar.isOn((i32)UX_FMT_CMD_ALIGN_RIGHT) && !bar.isOn((i32)UX_FMT_CMD_ALIGN_LEFT) && bar.isEnabled((i32)UX_FMT_CMD_INDENT_LESS),
       "...right-aligned, and an indent to take out");
    tv.setSelectedRange(Range.make((i32)6, (i32)5)); // "plain"
    ck(fp.selectedTag() == (i32)0 && bar.popupFor((i32)UX_FMT_CMD_SIZE).selectedTag() == (i32)0 && cp.selectedTag() == (i32)-1,
       "in \"plain\": Default, Default, Automatic");
    bar.chooseFont(String.withCString((u8*)"Courier New"));
    bar.chooseSize((i32)24);
    bar.chooseColor((i32)$1565C0);
    bar.chooseHighlight((i32)$C5E1A5);
    bar.perform((i32)UX_FMT_CMD_ALIGN_CENTER);
    bar.perform((i32)UX_FMT_CMD_INDENT_MORE);
    bar.chooseHeading((i32)1);
    UXTextStyle* ps = tv.selectionStyle();
    ck(ps.font != (String*)0 && ps.font.equals(String.withCString((u8*)"Courier New")) && ps.size == (i16)24 && ps.color == (i32)$1565C0 &&
       ps.background == (i32)$C5E1A5, "the bar's font, size, colour and highlight: on the selection");
    ck(tv.alignmentOfSelection() == (i32)UX_ALIGN_CENTER && tv.indentLevel() == (i32)2 && tv.headingLevel() == (i32)1 &&
       bar.isOn((i32)UX_FMT_CMD_ALIGN_CENTER) && bar.popupFor((i32)UX_FMT_CMD_HEADING).selectedTag() == (i32)1 &&
       UXStr.same(fp.selectedTitle(), (u8*)"Courier New") && bar.popupFor((i32)UX_FMT_CMD_SIZE).selectedTag() == (i32)24,
       "...centred, one step further in, heading 1; the controls show it");
    Array<String>* mine = new Array();
    mine.add(String.withCString((u8*)"Georgia"));
    mine.add(String.withCString((u8*)"Menlo"));
    bar.setFontFamilies(mine);
    fp = bar.popupFor((i32)UX_FMT_CMD_FONT);
    ck(fp.count() == (i32)4 && UXStr.same(fp.titleAt((i32)1), (u8*)"Georgia") && UXStr.same(fp.selectedTitle(), (u8*)"Courier New"),
       "the app's own fonts: Default and its two, and the selection's family added to show it");
    ck(UXFormatBar.buttonsNamed((u8*)"font size colour highlight align heading indent") ==
       (i32)(UX_FMT_FONT | UX_FMT_SIZE | UX_FMT_COLOR | UX_FMT_HIGHLIGHT | UX_FMT_ALIGN | UX_FMT_HEADING | UX_FMT_INDENT), "the new controls by name");
    tv.readOnly = true;
    bar.setButtons((i32)(UX_FMT_BOLD | UX_FMT_ITALIC));
    ck(bar.buttonFor((i32)UX_FMT_CMD_UNDERLINE) == (UXFormatButton*)0 && bar.buttonFor((i32)UX_FMT_CMD_ITALIC) != (UXFormatButton*)0 &&
       bar.preferredWidth() == (i32)(2 * UX_FMT_BUTTON), "the app's choice of buttons, and the width they take");
    Array* acc = new Array();
    bar.accessibilityItems(acc);
    UXAccItem* a0 = (UXAccItem* ?)acc.get((u32)0);
    ck(acc.count() == (u16)2 && a0.role == (i32)UX_ROLE_BUTTON && UXStr.same(a0.label, (u8*)"Bold") && a0.value != (u8*)0,
       "for a screen reader: each button named, and whether it is on");
    tv.readOnly = true;
    bar.refresh();
    ck(!bar.isEnabled((i32)UX_FMT_CMD_BOLD), "a read-only text view: the buttons disabled");

    Stdio.printf(gFails == (i32)0 ? "PASS: rich-text formatting and UXFormatBar\n" : "FAIL: %d check(s)\n", gFails);
    }
