// test_appkit_format_panels.xc — Show Fonts and Show Colours on AppKit (UXFormatPanels): the shared
// NSFontPanel and NSColorPanel, modeless, following the selection.  In a real window with two text
// views: the menu items open the panels and the test goes on while they are on screen (they are not
// modal); the second view taking the keyboard and selecting moves both panels to it; a change made
// through the panels' own routes (the font manager's addFontTrait: sending changeFont: to the panel's
// target, the colour panel's action) applies to that selection live, and is in its HTML.  Run by
// run_appkit_format_panels.sh through ux_mac_run.
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXTextView.xc"
#import "UXFormatPanels.xc"
i32 gFails;
// The driver's panel queries and test hooks are optional on UXViewDriver
// (#1758): each is called through its bound method, and an absent one is -1
// or nothing.
i32 driverFontPanelVisible(void)
{
    callback f i32(void) = &gDriver.fontPanelVisible;
    if (!f)
        return (i32)-1;
    return f();
}
i32 driverColorPanelVisible(void)
{
    callback f i32(void) = &gDriver.colorPanelVisible;
    if (!f)
        return (i32)-1;
    return f();
}
void driverFontPick(u8* family, i32 size, i32 bold, i32 italic)
{
    callback f void(u8* fa, i32 sz, i32 b, i32 it) = &gDriver.testFontPanelPick;
    if (f)
        f(family, size, bold, italic);
}
void driverColorPick(i32 rgb)
{
    callback f void(i32 c) = &gDriver.testColorPanelPick;
    if (f)
        f(rgb);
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
        win.tree.finalise();
        win.displayAll();
        win.makeFirstResponder((UXResponder*)tv);
        tv.setSelectedRange(Range.make((i32)11, (i32)6));
        UXMenu* m = new UXMenu();
        UXFormatPanels.addFormatItems(m);
        UXFontPanel* fp = UXFontPanel.shared();
        UXColourPanel* cp = UXColourPanel.shared();

        Stdio.printf("-- the shared panels, modeless\n");
        m.items.get((u32)0).fire();
        m.items.get((u32)1).fire();
        ck(fp.isNative() && cp.isNative(), "Show Fonts and Show Colours open AppKit's own panels");
        ck(driverFontPanelVisible() == (i32)1 && driverColorPanelVisible() == (i32)1, "both are on screen, and the test goes on with them open (not modal)");
        ck(fp.targetText() == tv && cp.targetText() == tv, "...working on the focused view's selection");

        Stdio.printf("-- following the selection\n");
        win.makeFirstResponder((UXResponder*)tv2);
        tv2.setSelectedRange(Range.make((i32)0, (i32)6));
        ck(fp.targetText() == tv2 && cp.targetText() == tv2, "the second view taking the keyboard and selecting moves both panels to it");
        ck(fp.shownFamily() != (String*)0 && fp.shownFamily().equals(String.withCString((u8*)"Verdana")), "...the font panel is set to its selection's family");

        Stdio.printf("-- changes through the panels, live\n");
        driverFontPick((u8*)"Georgia", (i32)20, (i32)1, (i32)0);
        UXTextStyle* st = tv2.selectionStyle();
        Stdio.printf("  (now %s %d bold %d)\n", st.font != (String*)0 ? st.font.cString() : (u8*)"-", (i32)st.size, st.bold ? 1 : 0);
        ck(st.font != (String*)0 && st.font.equals(String.withCString((u8*)"Georgia")) && (i32)st.size == (i32)20, "a font panel change applies the family and size to the selection");
        ck(st.bold, "...and bold, sent through the font manager's changeFont: to the panel's target");
        driverColorPick((i32)$C86432);
        ck(tv2.selectionStyle().color == (i32)$C86432, "a colour panel change applies through its target and action");
        ck(has(tv2.htmlText(), (u8*)"Georgia") && (has(tv2.htmlText(), (u8*)"c86432") || has(tv2.htmlText(), (u8*)"C86432") || has(tv2.htmlText(), (u8*)"200, 100, 50")),
           "...both in the view's HTML");
        ck(tv.selectionStyle().font == (String*)0, "the first view is untouched");

        Stdio.printf("-- back to the first view\n");
        win.makeFirstResponder((UXResponder*)tv);
        tv.setSelectedRange(Range.make((i32)0, (i32)5));
        ck(fp.targetText() == tv && cp.shownColour() == (i32)0, "selecting in the first view moves the panels back (its ink: black)");
        driverColorPick((i32)$2980B9);
        ck(tv.selectionStyle().color == (i32)$2980B9 && tv2.selectionStyle().color == (i32)$C86432, "...and changes now go to it, not the second view");

        win.close();
        Stdio.printf(gFails == (i32)0 ? "PASS: AppKit modeless format panels follow the selection and apply live\n" : "FAIL: %d check(s)\n", gFails);
        app.stop();
        return (i32)0;
        }
    }
void main(void)
    {
    gFails = (i32)0;
    gDriver = new UXAppKitDriver();
    UXApplication* app = new UXApplication();
    app.setDelegate(new Controller());
    app.run();
    }
