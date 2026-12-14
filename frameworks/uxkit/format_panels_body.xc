// format_panels_body.xc -- the Format menu's Show Fonts and Show Colours (UXFormatPanels), the same checks
// on every backend whose panels UXKit draws itself (Win32, GTK, the web): the panels are modeless, in a
// utility window of the document window; they follow the selection across two text views; their
// controls, driven as a user would, change that selection live, natively and in its HTML; closing a
// panel hides it and showing it again brings the same window back.  Each backend passes its own test
// of "a utility window of its owner".  #import after the driver, UXApplication, UXWindow, UXTextView
// and UXFormatPanels.
i32 gFpFails;
void fpCk(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? "ok  " : "FAIL", what);
    if (!ok)
        {
        gFpFails = gFpFails + (i32)1;
        }
    }
bool fpHas(String* s, u8* sub)
    {
    return s != (String*)0 && s.contains(String.withCString(sub));
    }
i32 fpRowOf(UXFontPanel* fp, u8* family)
    {
    UXTableView* l = fp.familyList();
    for (i32 r = (i32)0; r < fp.numberOfRows(l); r = r + (i32)1)
        {
        if (UXStr.same(fp.valueForCell(l, r, (i32)0), family))
            {
            return r;
            }
        }
    return (i32)-1;
    }
// The checks, in win (an open document window with an empty content view); the number that failed.
i32 formatPanelsChecks(UXWindow* win, callback utilityOf bool(UXWindow* panel, UXWindow* owner))
    {
    gFpFails = (i32)0;
    UXView* content = win.contentView;
    UXTextView* tv = new UXTextView();
    content.addSubview(tv, UXGeom.make((i16)10, (i16)10, (i16)390, (i16)100));
    tv.setText(String.withCString((u8*)"plain then styled"));
    UXTextView* tv2 = new UXTextView();
    content.addSubview(tv2, UXGeom.make((i16)10, (i16)130, (i16)390, (i16)100));
    tv2.setHTMLText((u8*)"<p><span style=\"font-family:'Verdana'\">second</span> view</p>");
    win.tree.finalise(); // the views' native editors, where the backend makes them at display
    win.displayAll();
    fpCk(tv.isNative() && tv2.isNative(), "both text views have their native editors");
    win.makeFirstResponder((UXResponder*)tv);
    tv.setSelectedRange(Range.make((i32)11, (i32)6));
    fpCk(UXFormatPanels.focusedText() == tv, "the focused text view is the one with the keyboard");
    UXMenu* m = new UXMenu();
    UXFormatPanels.addFormatItems(m);
    UXFontPanel* fp = UXFontPanel.shared();
    UXColourPanel* cp = UXColourPanel.shared();

    Stdio.printf("-- Show Fonts: a modeless panel\n");
    m.items.get((u32)0).fire();
    fpCk(!fp.isNative() && fp.panelWindow() != (UXWindow*)0 && fp.isOpen(), "the menu item opened UXKit's own font panel, and it is still open (not modal)");
    fpCk(utilityOf(fp.panelWindow(), win), "...a utility window of the document window (above it, not modal)");
    fpCk(fp.targetText() == tv, "...working on the focused view's selection");

    Stdio.printf("-- Show Colours: a modeless panel\n");
    m.items.get((u32)1).fire();
    fpCk(!cp.isNative() && cp.panelWindow() != (UXWindow*)0 && cp.isOpen() && fp.isOpen(), "the colour panel opened beside it; both stay open");
    fpCk(utilityOf(cp.panelWindow(), win), "...also a utility window of the document window");

    Stdio.printf("-- following the selection\n");
    win.makeFirstResponder((UXResponder*)tv2);
    tv2.setSelectedRange(Range.make((i32)0, (i32)6));
    fpCk(fp.targetText() == tv2 && cp.targetText() == tv2, "the second view taking the keyboard and selecting moves both panels to it");
    fpCk(fp.shownFamily() != (String*)0 && fp.shownFamily().equals(String.withCString((u8*)"Verdana")), "...and the font panel shows its selection's family");
    i32 vr = fpRowOf(fp, (u8*)"Verdana");
    fpCk(vr < (i32)0 || fp.familyList().selectedRow == vr, "...selected in the family list");

    Stdio.printf("-- the font panel's controls, live\n");
    i32 tr = fpRowOf(fp, (u8*)"Georgia");
    fpCk(tr >= (i32)0, "the family list offers Georgia");
    fp.familyList().selectRow(tr);
    fp.tableSelectionDidChange(fp.familyList(), tr);
    UXTextStyle* st = tv2.selectionStyle();
    fpCk(st.font != (String*)0 && st.font.equals(String.withCString((u8*)"Georgia")), "choosing a family applies it to the selection at once");
    fp.sizeControl().setText((u8*)"20");
    fp.sizeSubmitted(fp.sizeControl());
    fp.boldControl().setChecked(true);
    fp.boxChanged(fp.boldControl());
    fp.underlineControl().setChecked(true);
    fp.boxChanged(fp.underlineControl());
    st = tv2.selectionStyle();
    fpCk((i32)st.size == (i32)20 && st.bold && st.underline, "...then the size, Bold and Underline, each as it changes");
    fpCk(fpHas(tv2.htmlText(), (u8*)"Georgia") && fpHas(tv2.htmlText(), (u8*)"<b>"), "...in the view's HTML");
    fpCk(tv.selectionStyle().font == (String*)0, "the first view, which the panel left, is untouched");

    Stdio.printf("-- the colour panel's controls, live\n");
    UXColourPicker* pk = cp.pickerControl();
    pk.pickAt((i32)(9 * ((i32)UXCP_SW + (i32)2) + (i32)4), (i32)4, true); // the blue swatch
    fpCk(tv2.selectionStyle().color == (i32)$2980B9, "a swatch click applies its colour to the selection");
    cp.hexControl().setText((u8*)"#C86432");
    cp.hexSubmitted(cp.hexControl());
    fpCk(tv2.selectionStyle().color == (i32)$C86432 && cp.shownColour() == (i32)$C86432, "a hex colour typed in applies too");
    fpCk(fpHas(tv2.htmlText(), (u8*)"c86432") || fpHas(tv2.htmlText(), (u8*)"C86432") || fpHas(tv2.htmlText(), (u8*)"200, 100, 50"), "...in the view's HTML");

    Stdio.printf("-- back to the first view, then closing\n");
    win.makeFirstResponder((UXResponder*)tv);
    tv.setSelectedRange(Range.make((i32)0, (i32)5));
    fpCk(fp.targetText() == tv && cp.targetText() == tv && cp.shownColour() == (i32)0, "selecting in the first view again moves the panels back (its ink: black)");
    UXWindow* fw = fp.panelWindow();
    fw.userClose();
    fpCk(!fp.isOpen(), "closing the font panel hides it");
    m.items.get((u32)0).fire();
    fpCk(fp.isOpen() && fp.panelWindow() == fw, "Show Fonts again brings the same panel back");
    fpCk(tv.text().equals(String.withCString((u8*)"plain then styled")) && tv2.text().equals(String.withCString((u8*)"second view")), "the texts themselves unchanged");

    fp.close();
    cp.close();
    return gFpFails;
    }
