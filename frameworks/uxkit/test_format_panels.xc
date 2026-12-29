// test_format_panels.xc — a Format menu's Show Fonts and Show Colours (UXFormatPanels.xc), headless:
// what the pickers open on, a chosen font and colour applied to a drawn text view's selection and to
// a document's text block (in their HTML), the menu items and their shortcuts, and nothing done with
// no text view or no picker.  The real pickers answering are in test_win32_format_panels.xc.
#import <Stdio.xc>
#import "UXFormatPanels.xc"
#import "UXTextView.xc"
#import "UXDocView.xc"
#import "UXParts.xc"
#import "UXMenu.xc"
#import "NotificationCenter.xc"
i32 gFails = 0;
// Counts UXTextSelectionDidChangeNotification and keeps the last one's owner and range.
class SelSpy : Object
    {
    i32 count;
    Object* owner;
    i32 loc;
    i32 len;
    void heard(Notification* n)
        {
        count = count + (i32)1;
        owner = n.object;
        loc = ((Number*)n.userInfo.get(String.withCString((u8*)"location"))).asI32();
        len = ((Number*)n.userInfo.get(String.withCString((u8*)"length"))).asI32();
        }
    }
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? "ok  " : "FAIL", what);
    if (!ok)
        {
        gFails = gFails + (i32)1;
        }
    }
bool has(String* s, u8* sub)
    {
    return s != (String*)0 && s.contains(String.withCString(sub));
    }
void main(void)
    {
    Stdio.printf("-- a text view's selection\n");
    UXTextView* tv = new UXTextView();
    tv.setText(String.withCString((u8*)"plain then styled"));
    tv.setSelectedRange(Range.make((i32)11, (i32)6));
    UXTextStyle* seed = UXFormatPanels.fontSeed(tv);
    ck(seed.font == (String*)0 && !seed.bold && !seed.italic, "the font picker opens on the view's own font, not bold or italic");
    ck(UXFormatPanels.colourSeed(tv) == (i32)0, "the colour picker opens on black for the view's ink");
    UXFormatPanels.applyFont(tv, (u8*)"Georgia", (i32)18, true, false);
    UXTextStyle* st = tv.selectionStyle();
    ck(st.font != (String*)0 && st.font.equals(String.withCString((u8*)"Georgia")) && (i32)st.size == (i32)18 && st.bold && !st.italic,
       "a chosen font: family, size and bold over the selection");
    ck(has(tv.htmlText(), (u8*)"Georgia") && has(tv.htmlText(), (u8*)"<b>"), "...in the view's HTML");
    ck(UXFormatPanels.fontSeed(tv).font.equals(String.withCString((u8*)"Georgia")), "the font picker opens on it next time");
    UXFormatPanels.applyFont(tv, (u8*)"Georgia", (i32)18, true, false);
    ck(tv.selectionStyle().bold, "the same font again leaves bold on (a toggle only where it differs)");
    UXFormatPanels.applyColour(tv, (i32)$C86432);
    ck(tv.selectionStyle().color == (i32)$C86432 && UXFormatPanels.colourSeed(tv) == (i32)$C86432, "a chosen colour over the selection, and the picker opens on it");
    ck(has(tv.htmlText(), (u8*)"c86432") || has(tv.htmlText(), (u8*)"C86432") || has(tv.htmlText(), (u8*)"200, 100, 50"), "...in the view's HTML");
    UXTextView* back = new UXTextView();
    back.setHTMLText(tv.htmlText().cString());
    back.setSelectedRange(Range.make((i32)11, (i32)6));
    ck(back.selectionStyle().font != (String*)0 && back.selectionStyle().font.equals(String.withCString((u8*)"Georgia")) && back.selectionStyle().color == (i32)$C86432,
       "...and read back from the HTML");
    ck(tv.text().equals(String.withCString((u8*)"plain then styled")), "the text itself unchanged");

    Stdio.printf("-- a document's text block\n");
    UXDocView* dv = new UXDocView();
    dv.setDoc(UXDoc.fromHTML((u8*)"<p>Dear Alice, the figures</p>", (UXHTMLViewDelegate*)0), true);
    UXTextView* blk = (UXTextView*)0;
    for (u32 i = (u32)0; i < dv.blockViews.count(); i = i + (u32)1)
        {
        UXTextView* t = (UXTextView* ?)dv.blockViews.get(i);
        if (t != (UXTextView*)0 && blk == (UXTextView*)0)
            {
            blk = t;
            }
        }
    ck(blk != (UXTextView*)0, "the document has a text block");
    if (blk != (UXTextView*)0)
        {
        blk.setSelectedRange(Range.make((i32)5, (i32)5));
        UXFormatPanels.applyFont(blk, (u8*)"Courier New", (i32)0, false, true);
        UXFormatPanels.applyColour(blk, (i32)$0066CC);
        String* html = dv.doc().toHTML();
        ck(has(html, (u8*)"Courier New") && has(html, (u8*)"<i>"), "a chosen font over a document's selection, in the document's HTML");
        ck(has(html, (u8*)"0066cc") || has(html, (u8*)"0066CC") || has(html, (u8*)"0, 102, 204"), "...and a chosen colour");
        }

    Stdio.printf("-- the Format menu\n");
    // the code's own shortcuts: UXKit's built-in per-platform preset has its own (Ctrl+D on Windows;
    // none on the web, where the browser keeps them) — test_shortcuts checks those
    UXShortcuts.setBuiltinPresets(false);
    UXMenu* m = new UXMenu();
    UXFormatPanels.addFormatItems(m);
    ck(m.items.count() == (u32)2, "two items: Show Fonts, Show Colours");
    UXMenuItem* f = m.items.get((u32)0);
    UXMenuItem* c = m.items.get((u32)1);
    ck(f.shortcutKeyFor(true) == (u8)'T' && f.shortcutModsFor(true) == (i32)UX_MOD_COMMAND, "Show Fonts: Command-T");
    ck(c.shortcutKeyFor(true) == (u8)'C' && c.shortcutModsFor(true) == (i32)(UX_MOD_COMMAND | UX_MOD_SHIFT), "Show Colours: Shift-Command-C");
    ck(f.shortcutKeyFor(false) == (u8)'T' && f.shortcutModsFor(false) == (i32)UX_MOD_CONTROL, "...Ctrl+T elsewhere");
    ck(c.shortcutKeyFor(false) == (u8)'C' && c.shortcutModsFor(false) == (i32)(UX_MOD_CONTROL | UX_MOD_SHIFT), "...Ctrl+Shift+C elsewhere");
    UXShortcuts.setBuiltinPresets(true);

    Stdio.printf("-- nothing to act on\n");
    ck(UXFormatPanels.focusedText() == (UXTextView*)0, "no window: no focused text view");
    ck(!UXFormatPanels.showFonts((UXTextView*)0) && !UXFormatPanels.showColours((UXTextView*)0), "no text view: the commands do nothing");
    f.fire();
    c.fire();
    ck(true, "choosing the menu items with nothing focused does no harm");
    UXTextView* ro = new UXTextView();
    ro.setText(String.withCString((u8*)"read only"));
    ro.readOnly = true;
    ro.setSelectedRange(Range.make((i32)0, (i32)4));
    UXFormatPanels.applyFont(ro, (u8*)"Georgia", (i32)20, true, true);
    UXFormatPanels.applyColour(ro, (i32)$FF0000);
    ck(ro.selectionStyle().font == (String*)0 && !ro.selectionStyle().bold && ro.selectionStyle().color == (i32)-1, "a read-only view is left alone");

    Stdio.printf("-- following the selection (modeless panels)\n");
    SelSpy* spy = new SelSpy();
    NotificationCenter.shared().addObserver(spy, &spy.heard, String.withCString(UXTextSelectionDidChangeNotification), (Object*)0);
    UXTextView* a = new UXTextView();
    a.setText(String.withCString((u8*)"first view text"));
    UXTextView* b = new UXTextView();
    b.setHTMLText((u8*)"<p><span style=\"font-family:'Verdana'\">second</span> view</p>");
    i32 before = spy.count;
    a.setSelectedRange(Range.make((i32)6, (i32)4));
    ck(spy.count > before && spy.owner == (Object*)a && spy.loc == (i32)6 && spy.len == (i32)4,
       "a text view's selection change posts UXTextSelectionDidChangeNotification with its owner and range");
    before = spy.count;
    b.becomeFirstResponder();
    ck(spy.count > before && spy.owner == (Object*)b, "...and so does taking the keyboard");
    UXFontPanel* fp = UXFontPanel.shared();
    UXColourPanel* cp = UXColourPanel.shared();
    fp.setFollowing(true);
    cp.setFollowing(true);
    a.setSelectedRange(Range.make((i32)0, (i32)5));
    ck(fp.targetText() == a && cp.targetText() == a, "an open panel takes the view whose selection moved");
    b.setSelectedRange(Range.make((i32)0, (i32)6));
    ck(fp.targetText() == b && fp.shownFamily() != (String*)0 && fp.shownFamily().equals(String.withCString((u8*)"Verdana")),
       "...rebinds to another view and shows its selection's font");
    fp.choose((u8*)"Georgia", (i32)20, true, false, true);
    UXTextStyle* bs = b.selectionStyle();
    ck(bs.font != (String*)0 && bs.font.equals(String.withCString((u8*)"Georgia")) && (i32)bs.size == (i32)20 && bs.bold && bs.underline,
       "a change in the font panel applies live to the new owner's selection (family, size, bold, underline)");
    ck(a.selectionStyle().font == (String*)0, "...and not to the view it left");
    cp.choose((i32)$336699);
    ck(b.selectionStyle().color == (i32)$336699 && cp.shownColour() == (i32)$336699, "a change in the colour panel applies live too");
    UXTextView* round = new UXTextView();
    round.setHTMLText(b.htmlText().cString());
    round.setSelectedRange(Range.make((i32)0, (i32)6));
    ck(round.selectionStyle().font != (String*)0 && round.selectionStyle().font.equals(String.withCString((u8*)"Georgia")) && round.selectionStyle().color == (i32)$336699,
       "...round-tripping through toHTML and fromHTML");
    a.readOnly = true;
    a.setSelectedRange(Range.make((i32)1, (i32)3));
    ck(fp.targetText() != a && fp.targetText() == round, "a read-only view's selection does not take the panel");
    ck(UXFormatPanels.hexText((i32)$0A1B2C).equals(String.withCString((u8*)"#0A1B2C")) && UXFormatPanels.parseNumber((u8*)"1f", (i32)16) == (i32)31 && UXFormatPanels.parseNumber((u8*)"18pt", (i32)10) == (i32)18,
       "the colour panel's hex text and the size and hex parsing");
    fp.setFollowing(false);
    cp.setFollowing(false);

    Stdio.printf(gFails == (i32)0 ? "PASS: format panels\n" : "FAIL: %d check(s)\n", gFails);
    }
