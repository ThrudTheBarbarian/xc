// format_checks.xc — the checks every backend's text-view test runs on the full rich-text set in its
// native view: a heading, a font family, a size, a text colour, a highlight, alignment and an indent,
// each shown natively, read back after the user types, written to HTML and read from it again, and a
// UXFormatBar (its pop-ups the platform's) following the selection and setting each one.
//
// A test subclasses FormatProbe with its backend's look (how a byte shows in the native view) and
// typing, and adds FormatChecks.run's failures to its own.
#import <Stdio.xc>
#import "UXFormatBar.xc"

class FormatProbe : Object
    {
    // How byte b shows: v[0] its size, v[1] 1 if bold, v[2] the highlight (0x01RRGGBB, 0 none), v[3]
    // the paragraph's first-line indent, v[4] the alignment (UX_ALIGN_*); its family into fam ("" for
    // the view's).  0 if it cannot tell.
    i32 look(UXTextView* tv, i32 b, i32* v, u8* fam, i32 cap)
        {
        return (i32)0;
        }
    // The user types text at the selection, in the native view.
    void type(UXTextView* tv, u8* text)
        {
        }
    // After a change made from code: whatever the backend needs before its view is looked at.
    void settle(UXTextView* tv)
        {
        }
    }

class FormatChecks : Object
    {
    i32 fails;
    void ck(bool ok, u8* what)
        {
        Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
        if (!ok)
            {
            fails = fails + (i32)1;
            }
        }
    static bool has(String* s, u8* w)
        {
        return s.contains(String.withCString(w));
        }
    static bool same(u8* a, u8* b)
        {
        i32 i = (i32)0;
        while (a[i] != (u8)0 && a[i] == b[i])
            {
            i = i + (i32)1;
            }
        return a[i] == b[i];
        }
    // The checks, on a native text view in a window whose content is parent; the failures.
    static i32 run(UXView* parent, UXTextView* tv, FormatProbe* p, i32 barY)
        {
        FormatChecks* c = new FormatChecks();
        c.fails = (i32)0;
        c.checks(parent, tv, p, barY);
        return c.fails;
        }
    void checks(UXView* parent, UXTextView* tv, FormatProbe* p, i32 barY)
        {
        i32 v[5];
        u8 fam[64];
        // "Head\n" 0-4, "a fancy b\n" 5-14 ("fancy" 7-11), "just" 15-18
        tv.setHTMLText((u8*)"<h1>Head</h1><div style=\"text-align:center;margin-left:40px\">a <span style=\"font-family:'Georgia';font-size:20px;color:#123456;background-color:#fff176\">fancy</span> b</div><div style=\"text-align:justify\">just</div>");
        p.settle(tv);
        bool got = p.look(tv, (i32)1, &v[0], &fam[0], (i32)64) != (i32)0;
        Stdio.printf("    (heading: size %d bold %d)\n", v[0], v[1]);
        ck(got && v[0] == UXTextStyle.headingSize((i32)1, (i32)UX_TV_SIZE) && v[1] == (i32)1, "native: a heading 1, bold and larger");
        got = p.look(tv, (i32)8, &v[0], &fam[0], (i32)64) != (i32)0;
        Stdio.printf("    (fancy: family %s size %d highlight %x indent %d align %d)\n", &fam[0], v[0], v[2], v[3], v[4]);
        ck(got && FormatChecks.same(&fam[0], (u8*)"Georgia") && v[0] == (i32)20 && v[2] == (i32)$1FFF176,
           "native: a font family, a size and a highlight");
        ck(got && v[3] == (i32)24 && v[4] == (i32)UX_ALIGN_CENTER, "native: the paragraph centred and indented one step");
        got = p.look(tv, (i32)16, &v[0], &fam[0], (i32)64) != (i32)0;
        ck(got && v[4] == (i32)UX_ALIGN_JUSTIFY && v[3] == (i32)0 && v[2] == (i32)0, "native: a justified paragraph, not indented");

        // the user types in it: read back, every attribute still there
        tv.setSelectedRange(Range.make((i32)12, (i32)0));
        p.type(tv, (u8*)"X");
        String* h = tv.htmlText();
        Stdio.printf("    (html after typing: %s)\n", h.cString());
        ck(FormatChecks.has(h, (u8*)"<h1>Head</h1>") && FormatChecks.has(h, (u8*)"<div style=\"text-align:center;margin-left:40px\">a ") &&
           FormatChecks.has(h, (u8*)"<span style=\"color:#123456;font-size:20px;font-family:'Georgia';background-color:#fff176\">fancyX</span>") &&
           FormatChecks.has(h, (u8*)"<div style=\"text-align:justify\">just</div>"),
           "after typing natively: the heading, alignments, indent, family, size, colour and highlight all read back");
        UXTextView* back = new UXTextView();
        back.setHTMLText(h.cString());
        ck(back.htmlText().equals(h) && back.text().equals(tv.text()), "...and that HTML read in again: the same text, the same HTML");

        // a bar on it: its pop-ups the platform's, following the selection
        UXFormatBar* bar = new UXFormatBar();
        parent.addSubview(bar, UXGeom.make((i16)0, (i16)barY, (i16)bar.preferredWidth(), (i16)UX_FMT_HEIGHT));
        bar.setTarget(tv);
        tv.setSelectedRange(Range.make((i32)8, (i32)2));
        bar.refresh();
        ck(FormatChecks.same(bar.popupFor((i32)UX_FMT_CMD_FONT).selectedTitle(), (u8*)"Georgia") &&
           bar.popupFor((i32)UX_FMT_CMD_SIZE).selectedTag() == (i32)20 && bar.popupFor((i32)UX_FMT_CMD_COLOR).selectedTag() == (i32)$123456 &&
           bar.popupFor((i32)UX_FMT_CMD_HIGHLIGHT).selectedTag() == (i32)$FFF176 && bar.isOn((i32)UX_FMT_CMD_ALIGN_CENTER) &&
           bar.isEnabled((i32)UX_FMT_CMD_INDENT_LESS) && bar.popupFor((i32)UX_FMT_CMD_HEADING).selectedTag() == (i32)0,
           "the bar in \"fancy\": its family, size, colour and highlight, centred, an indent to take out, body text");
        tv.setSelectedRange(Range.make((i32)1, (i32)0));
        bar.refresh();
        ck(bar.popupFor((i32)UX_FMT_CMD_HEADING).selectedTag() == (i32)1 && bar.isOn((i32)UX_FMT_CMD_ALIGN_LEFT) &&
           !bar.isEnabled((i32)UX_FMT_CMD_INDENT_LESS), "...in the heading: Heading 1, left, no indent");

        // and setting each from the bar, shown natively
        i32 j = (i32)16; // "just", after the X typed
        tv.setSelectedRange(Range.make(j, (i32)4));
        bar.chooseFont(String.withCString((u8*)"Courier New"));
        bar.chooseSize((i32)24);
        bar.chooseColor((i32)$1565C0);
        bar.chooseHighlight((i32)$C5E1A5);
        bar.perform((i32)UX_FMT_CMD_INDENT_MORE);
        bar.perform((i32)UX_FMT_CMD_ALIGN_RIGHT);
        bar.chooseHeading((i32)2);
        p.settle(tv);
        got = p.look(tv, j + (i32)1, &v[0], &fam[0], (i32)64) != (i32)0;
        Stdio.printf("    (set from the bar: family %s size %d bold %d highlight %x indent %d align %d)\n", &fam[0], v[0], v[1], v[2], v[3], v[4]);
        ck(got && FormatChecks.same(&fam[0], (u8*)"Courier New") && v[0] == (i32)24 && v[2] == (i32)$1C5E1A5 && v[1] == (i32)1,
           "from the bar, natively: the family, the size, the highlight, and a heading's bold");
        ck(got && v[3] == (i32)24 && v[4] == (i32)UX_ALIGN_RIGHT, "...the paragraph right-aligned and indented");
        h = tv.htmlText();
        Stdio.printf("    (html: %s)\n", h.cString());
        ck(FormatChecks.has(h, (u8*)"<h2 style=\"text-align:right;margin-left:40px\"><span style=\"color:#1565c0;font-size:24px;font-family:'Courier New';background-color:#c5e1a5\">just</span></h2>"),
           "...written as an <h2> with its alignment and indent, the run's span");
        ck(FormatChecks.same(bar.popupFor((i32)UX_FMT_CMD_FONT).selectedTitle(), (u8*)"Courier New") &&
           bar.popupFor((i32)UX_FMT_CMD_HEADING).selectedTag() == (i32)2 && bar.isOn((i32)UX_FMT_CMD_ALIGN_RIGHT),
           "...and the bar shows it");
        back.setHTMLText(h.cString());
        ck(back.htmlText().equals(h), "...read in again: the same HTML");
        bar.removeFromSuperview();
        }
    }
