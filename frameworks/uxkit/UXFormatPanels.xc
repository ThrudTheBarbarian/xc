// UXFormatPanels.xc — a Format menu's Show Fonts and Show Colours: the platform's own font and colour
// pickers (UXViewDriver.pickFont / pickColor: NSFontPanel and NSColorPanel, ChooseFont and
// ChooseColor, GTK's font and colour dialogs, the web's colour input, iOS's pickers), opened on the
// selection of the text view that has the keyboard and applied to it the way UXFormatBar's font, size
// and colour controls apply (UXTextView.setFontFamily, setFontSize, setColor, toggleBold/Italic), so
// the result is in the text's HTML (toHTML / fromHTML) like the bar's.
//
//     UXFormatPanels.addFormatItems(formatMenu);   // Show Fonts (Command-T), Show Colours (Shift-Command-C)
//
// The pickers are modal where the platform's is (the user picks, then Select or Cancel), so a panel
// shows the selection's font or colour when it opens and applies once when it closes; it does not
// follow the selection while open.  A UXDocView's text blocks are UXTextViews and take the keyboard,
// so a document's selection is reached the same way.  With no editable text view focused, or where
// the platform has no picker (Android), the commands do nothing.
#import "UXView.xc"
#import "UXTextView.xc"
#import "UXTextStyle.xc"
#import "UXMenu.xc"
#import "UXWindow.xc"
#import "UXApplication.xc"

class UXFormatPanels
    {
    // The text view the commands act on: the key window's first responder when it is an editable
    // UXTextView, else nil.
    static UXTextView* focusedText(void)
        {
        if (gApp == (UXApplication*)0 || gApp.keyWindow == (UXWindow*)0)
            {
            return (UXTextView*)0;
            }
        UXTextView* tv = (UXTextView* ?)gApp.keyWindow.firstResponder;
        if (tv == (UXTextView*)0 || tv.readOnly)
            {
            return (UXTextView*)0;
            }
        return tv;
        }

    // ---- fonts ------------------------------------------------------------------------------------
    // What the font picker opens on: the selection's family (empty: the view's own, which the picker
    // shows as the system font), size, and whether it is bold and italic.
    static UXTextStyle* fontSeed(UXTextView* tv)
        {
        return tv.selectionStyle();
        }
    // A chosen font over tv's selection: family, size (0 leaves it), bold and italic, each changed
    // only where it differs from what the selection has.
    static void applyFont(UXTextView* tv, u8* family, i32 size, bool bold, bool italic)
        {
        if (tv == (UXTextView*)0 || tv.readOnly)
            {
            return;
            }
        UXTextStyle* st = tv.selectionStyle();
        if (family != (u8*)0 && family[0] != (u8)0 && (st.font == (String*)0 || !st.font.equals(String.withCString(family))))
            {
            tv.setFontFamily(String.withCString(family));
            }
        if (size > (i32)0 && size != (i32)st.size)
            {
            tv.setFontSize(size);
            }
        if (bold != st.bold)
            {
            tv.toggleBold();
            }
        if (italic != st.italic)
            {
            tv.toggleItalic();
            }
        }
    // Open the platform's font picker on tv's selection and apply the choice.  True when a font was
    // chosen (false: cancelled, no picker, nothing editable).
    static bool showFonts(UXTextView* tv)
        {
        if (tv == (UXTextView*)0 || tv.readOnly || gDriver == (UXViewDriver*)0 || !gDriver.hasNativeFontPicker())
            {
            return false;
            }
        UXTextStyle* st = UXFormatPanels.fontSeed(tv);
        u8* fam = st.font != (String*)0 ? st.font.cString() : (u8*)"";
        u8 out[128];
        out[0] = (u8)0;
        i32 size = (i32)0;
        i32 bold = (i32)0;
        i32 italic = (i32)0;
        if (gDriver.pickFont(fam, (i32)st.size, st.bold ? (i32)1 : (i32)0, st.italic ? (i32)1 : (i32)0,
                             &out[0], (i32)128, &size, &bold, &italic) == (i32)0)
            {
            return false;
            }
        UXFormatPanels.applyFont(tv, &out[0], size, bold != (i32)0, italic != (i32)0);
        return true;
        }

    // ---- colours ----------------------------------------------------------------------------------
    // What the colour picker opens on: the selection's text colour, 0xRRGGBB (the view's ink, -1 in
    // the style, opens as black).
    static i32 colourSeed(UXTextView* tv)
        {
        i32 c = tv.selectionStyle().color;
        return c < (i32)0 ? (i32)0 : c;
        }
    static void applyColour(UXTextView* tv, i32 rgb)
        {
        if (tv == (UXTextView*)0 || tv.readOnly)
            {
            return;
            }
        tv.setColor(rgb);
        }
    // Open the platform's colour picker on tv's selection and apply the choice as its text colour.
    static bool showColours(UXTextView* tv)
        {
        if (tv == (UXTextView*)0 || tv.readOnly || gDriver == (UXViewDriver*)0 || !gDriver.hasNativeColorPicker())
            {
            return false;
            }
        i32 c = UXFormatPanels.colourSeed(tv);
        i32 r = (i32)0;
        i32 g = (i32)0;
        i32 b = (i32)0;
        if (gDriver.pickColor((c >> 16) & (i32)$FF, (c >> 8) & (i32)$FF, c & (i32)$FF, &r, &g, &b) == (i32)0)
            {
            return false;
            }
        UXFormatPanels.applyColour(tv, ((r & (i32)$FF) << 16) | ((g & (i32)$FF) << 8) | (b & (i32)$FF));
        return true;
        }

    // ---- the menu ---------------------------------------------------------------------------------
    // Show Fonts (Command-T, Ctrl+T elsewhere) and Show Colours (Shift-Command-C, Ctrl+Shift+C)
    // added to a Format menu.  They act on the focused text view when chosen, so they need no target
    // kept alive: their actions are static.
    static void addFormatItems(UXMenu* menu)
        {
        menu.addItem((u8*)"Show Fonts", &UXFormatPanels.menuShowFonts).setIdent((u8*)"format.showFonts").setShortcutMods((u16)'T', (i32)UX_MOD_COMMAND);
        menu.addItem((u8*)"Show Colours", &UXFormatPanels.menuShowColours).setIdent((u8*)"format.showColours").setShortcutMods((u16)'C', (i32)(UX_MOD_COMMAND | UX_MOD_SHIFT));
        }
    static void menuShowFonts(UXMenuItem* mi)
        {
        UXFormatPanels.showFonts(UXFormatPanels.focusedText());
        }
    static void menuShowColours(UXMenuItem* mi)
        {
        UXFormatPanels.showColours(UXFormatPanels.focusedText());
        }
    }
