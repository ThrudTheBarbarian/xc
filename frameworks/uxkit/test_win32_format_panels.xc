// test_win32_format_panels.xc — a Format menu's Show Fonts and Show Colours on Win32 (UXFormatPanels):
// modeless panels that follow the selection.  Windows has no modeless system font or colour panel
// (ChooseFont and ChooseColor are modal), so UXKit draws its own in a utility window owned by the
// document window.  The menu items open them on the focused text view's selection (a RichEdit); the
// test goes on while they are open (they are not modal); a second text view taking the keyboard and
// selecting moves both panels to it; the panels' controls, driven as a user would, change that
// selection live, natively and in its HTML; closing a panel hides it and showing it again brings the
// same window back.
#import <Stdio.xc>
#import "UXWin32Driver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXTextView.xc"
#import "UXFormatPanels.xc"
i32 gFails;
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
// The panel window is owned by the document window and is a tool window.
bool ownedToolWindow(UXWindow* panel, UXWindow* owner)
    {
    if (panel == (UXWindow*)0 || panel.handle <= (i32)0 || owner.handle <= (i32)0)
        {
        return false;
        }
    pointer hw = gW32Hwnds[panel.handle];
    pointer own = GetWindowLongPtrA(hw, (i32)-8);              // GWLP_HWNDPARENT
    u32 ex = (u32)(i64)GetWindowLongPtrA(hw, (i32)-20);        // GWL_EXSTYLE
    return own == gW32Hwnds[owner.handle] && (ex & (u32)$00000080) != (u32)0; // WS_EX_TOOLWINDOW
    }
i32 rowOf(UXFontPanel* fp, u8* family)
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

class Controller : Object<UXApplicationDelegate>
    {
    i32 applicationDidStart(UXApplication* app)
        {
        UXWindow* win = new UXWindow();
        UXView* content = new UXView();
        win.open((u8*)"Format", UXGeom.make((i16)60, (i16)60, (i16)420, (i16)260), content);
        app.addWindow(win);
        UXTextView* tv = new UXTextView();
        content.addSubview(tv, UXGeom.make((i16)10, (i16)10, (i16)390, (i16)100));
        tv.setText(String.withCString((u8*)"plain then styled"));
        UXTextView* tv2 = new UXTextView();
        content.addSubview(tv2, UXGeom.make((i16)10, (i16)130, (i16)390, (i16)100));
        tv2.setHTMLText((u8*)"<p><span style=\"font-family:'Verdana'\">second</span> view</p>");
        win.makeFirstResponder((UXResponder*)tv);
        tv.setSelectedRange(Range.make((i32)11, (i32)6));
        ck(UXFormatPanels.focusedText() == tv, "the focused text view is the one with the keyboard");
        UXMenu* m = new UXMenu();
        UXFormatPanels.addFormatItems(m);
        UXFontPanel* fp = UXFontPanel.shared();
        UXColourPanel* cp = UXColourPanel.shared();

        Stdio.printf("-- Show Fonts: a modeless panel\n");
        m.items.get((u32)0).fire();
        ck(!fp.isNative() && fp.panelWindow() != (UXWindow*)0 && fp.isOpen(), "the menu item opened UXKit's own font panel, and it is still open (not modal)");
        ck(ownedToolWindow(fp.panelWindow(), win), "...a tool window owned by the document window");
        ck(fp.targetText() == tv, "...working on the focused view's selection");

        Stdio.printf("-- Show Colours: a modeless panel\n");
        m.items.get((u32)1).fire();
        ck(!cp.isNative() && cp.panelWindow() != (UXWindow*)0 && cp.isOpen() && fp.isOpen(), "the colour panel opened beside it; both stay open");
        ck(ownedToolWindow(cp.panelWindow(), win), "...also an owned tool window");

        Stdio.printf("-- following the selection\n");
        win.makeFirstResponder((UXResponder*)tv2);
        tv2.setSelectedRange(Range.make((i32)0, (i32)6));
        ck(fp.targetText() == tv2 && cp.targetText() == tv2, "the second view taking the keyboard and selecting moves both panels to it");
        ck(fp.shownFamily() != (String*)0 && fp.shownFamily().equals(String.withCString((u8*)"Verdana")), "...and the font panel shows its selection's family");
        i32 vr = rowOf(fp, (u8*)"Verdana");
        ck(vr < (i32)0 || fp.familyList().selectedRow == vr, "...selected in the family list");

        Stdio.printf("-- the font panel's controls, live\n");
        i32 tr = rowOf(fp, (u8*)"Georgia");
        ck(tr >= (i32)0, "the family list offers Georgia");
        fp.familyList().selectRow(tr);
        fp.tableSelectionDidChange(fp.familyList(), tr);
        UXTextStyle* st = tv2.selectionStyle();
        ck(st.font != (String*)0 && st.font.equals(String.withCString((u8*)"Georgia")), "choosing a family applies it to the selection at once");
        fp.sizeControl().setText((u8*)"20");
        fp.sizeSubmitted(fp.sizeControl());
        fp.boldControl().setChecked(true);
        fp.boxChanged(fp.boldControl());
        fp.underlineControl().setChecked(true);
        fp.boxChanged(fp.underlineControl());
        st = tv2.selectionStyle();
        ck((i32)st.size == (i32)20 && st.bold && st.underline, "...then the size, Bold and Underline, each as it changes");
        ck(has(tv2.htmlText(), (u8*)"Georgia") && has(tv2.htmlText(), (u8*)"<b>"), "...in the view's HTML");
        ck(tv.selectionStyle().font == (String*)0, "the first view, which the panel left, is untouched");

        Stdio.printf("-- the colour panel's controls, live\n");
        UXColourPicker* pk = cp.pickerControl();
        pk.pickAt((i32)(9 * ((i32)UXCP_SW + (i32)2) + (i32)4), (i32)4, true); // the blue swatch
        ck(tv2.selectionStyle().color == (i32)$2980B9, "a swatch click applies its colour to the selection");
        cp.hexControl().setText((u8*)"#C86432");
        cp.hexSubmitted(cp.hexControl());
        ck(tv2.selectionStyle().color == (i32)$C86432 && cp.shownColour() == (i32)$C86432, "a hex colour typed in applies too");
        ck(has(tv2.htmlText(), (u8*)"c86432") || has(tv2.htmlText(), (u8*)"C86432") || has(tv2.htmlText(), (u8*)"200, 100, 50"), "...in the view's HTML");

        Stdio.printf("-- back to the first view, then closing\n");
        win.makeFirstResponder((UXResponder*)tv);
        tv.setSelectedRange(Range.make((i32)0, (i32)5));
        ck(fp.targetText() == tv && cp.targetText() == tv && cp.shownColour() == (i32)0, "selecting in the first view again moves the panels back (its ink: black)");
        UXWindow* fw = fp.panelWindow();
        fw.userClose();
        ck(!fp.isOpen(), "closing the font panel hides it");
        m.items.get((u32)0).fire();
        ck(fp.isOpen() && fp.panelWindow() == fw, "Show Fonts again brings the same panel back");
        ck(tv.text().equals(String.withCString((u8*)"plain then styled")) && tv2.text().equals(String.withCString((u8*)"second view")), "the texts themselves unchanged");

        fp.close();
        cp.close();
        win.close();
        Stdio.printf(gFails == (i32)0 ? "PASS: Win32 modeless format panels follow the selection and apply live\n" : "FAIL: %d check(s)\n", gFails);
        app.stop();
        return (i32)0;
        }
    }

void main(void)
    {
    gFails = (i32)0;
    UXWin32Driver* d = new UXWin32Driver();
    gDriver = d;
    UXApplication* app = new UXApplication();
    app.setDelegate(new Controller());
    app.run();
    }
