// UXFormatPanels.xc — a Format menu's Show Fonts and Show Colours: modeless font and colour panels
// that follow the user's selection.  A panel stays open while the user works in the document; it shows
// the font or colour of whatever text the user selects, in any text view or document text block, and a
// change in the panel applies at once to that selection, the way UXFormatBar's font, size and colour
// controls apply (UXTextView.setFontFamily, setFontSize, setColor, toggleBold/Italic/Underline), so the
// result is in the text's HTML (toHTML / fromHTML) like the bar's.
//
//     UXFormatPanels.addFormatItems(formatMenu);   // Show Fonts (Command-T), Show Colours (Shift-Command-C)
//
// Following the selection: every text view posts UXTextSelectionDidChangeNotification when its
// selection changes or it takes the keyboard; an open panel takes the editable view it names as the
// text it works on and shows its selection's font or colour.
//
// The panels are the platform's own shared floating ones where it has them (macOS: NSFontPanel and
// NSColorPanel, through UXViewDriver.fontPanelShow / colorPanelShow); elsewhere UXKit draws its own in
// a small utility window (UXWindow.openUtility) above the document: a font panel with the families, a
// size, Bold, Italic and Underline and a preview; a colour panel with swatches, a saturation and
// brightness square, a hue strip and a hex field.  Closing a drawn panel hides it, so it opens again
// where the user left it.
#import "UXView.xc"
#import "UXTextView.xc"
#import "UXTextStyle.xc"
#import "UXMenu.xc"
#import "UXWindow.xc"
#import "UXApplication.xc"
#import "UXControl.xc"
#import "UXTableView.xc"
#import "NotificationCenter.xc"
#import "UXFormatBar.xc" // the standard font list
#import "UXLibc.xc"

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
        UXFormatPanels.applyFontStyle(tv, family, size, bold, italic, tv != (UXTextView*)0 && tv.selectionStyle().underline);
        }
    // The same with underline as well.
    static void applyFontStyle(UXTextView* tv, u8* family, i32 size, bool bold, bool italic, bool underline)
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
        if (underline != st.underline)
            {
            tv.toggleUnderline();
            }
        }
    // Open the font panel on tv's selection (nil: whatever text the user selects next), or bring it to
    // the front if it is open.  It stays open, following the selection.  False with no driver.
    static bool showFonts(UXTextView* tv)
        {
        return UXFontPanel.shared().show(tv);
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
    // Open the colour panel on tv's selection, or bring it to the front: modeless, like showFonts.
    static bool showColours(UXTextView* tv)
        {
        return UXColourPanel.shared().show(tv);
        }

    // "#RRGGBB" for a colour.
    static String* hexText(i32 rgb)
        {
        u8 d[16];
        u8* digits = (u8*)"0123456789ABCDEF";
        d[0] = (u8)'#';
        for (i32 i = (i32)0; i < (i32)6; i = i + (i32)1)
            {
            d[1 + i] = digits[(rgb >> ((i32)20 - (i32)4 * i)) & (i32)$F];
            }
        d[7] = (u8)0;
        return String.withCString(&d[0]);
        }
    // The leading number in s, in base 10 or 16 (0 when there is none).
    static i32 parseNumber(u8* s, i32 base)
        {
        i32 v = (i32)0;
        if (s == (u8*)0)
            {
            return v;
            }
        for (i32 i = (i32)0; s[i] != (u8)0; i = i + (i32)1)
            {
            u8 c = s[i];
            i32 d = (i32)-1;
            if (c >= (u8)'0' && c <= (u8)'9') { d = (i32)c - (i32)'0'; }
            else if (base == (i32)16 && c >= (u8)'a' && c <= (u8)'f') { d = (i32)c - (i32)'a' + (i32)10; }
            else if (base == (i32)16 && c >= (u8)'A' && c <= (u8)'F') { d = (i32)c - (i32)'A' + (i32)10; }
            if (d < (i32)0)
                {
                break;
                }
            v = v * base + d;
            }
        return v;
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

// ---- the font panel ------------------------------------------------------------------------------
UXFontPanel* gUXFontPanel;
void uxFontPanelChose(u8* family, i32 size, i32 bold, i32 italic, i32 underline)
    {
    if (gUXFontPanel != (UXFontPanel*)0)
        {
        gUXFontPanel.choose(family, size, bold != (i32)0, italic != (i32)0, underline != (i32)0);
        }
    }

// The one font panel: the text it works on (the selection the user last made in an editable text view)
// and the font it shows.  Native where the driver has a shared font panel, drawn otherwise.
class UXFontPanel : Object<UXTableDataSource, UXTableDelegate>
    {
    weak : UXTextView* target;
    bool listening;
    bool following;       // setFollowing: follows the selection with no panel shown (tests)
    bool native;
    String* family;       // what the panel shows: nil for the view's own font
    i32 size;
    bool bold;
    bool italic;
    bool underline;
    bool reflecting;      // showing a selection's font: the controls' actions do not apply it back
    UXWindow* win;        // the drawn panel
    UXTableView* list;
    Array<String>* families;
    UXTextField* sizeField;
    UXCheckbox* boldBox;
    UXCheckbox* italicBox;
    UXCheckbox* underlineBox;
    UXFontPreview* preview;

    static UXFontPanel* shared(void)
        {
        if (gUXFontPanel == (UXFontPanel*)0)
            {
            gUXFontPanel = new UXFontPanel();
            gUXFontPanel.size = (i32)13;
            }
        return gUXFontPanel;
        }
    // The text the panel works on now (nil before the user has selected any).
    UXTextView* targetText(void)
        {
        return target;
        }
    bool isNative(void)
        {
        return native;
        }
    // For tests: follow the selection and apply changes without showing any panel (no driver needed).
    void setFollowing(bool on)
        {
        following = on;
        self.listen();
        }
    void listen(void)
        {
        if (!listening)
            {
            NotificationCenter.shared().addObserver(self, &self.selectionMoved, String.withCString(UXTextSelectionDidChangeNotification), (Object*)0);
            listening = true;
            }
        }
    bool isOpen(void)
        {
        if (following)
            {
            return true;
            }
        if (native)
            {
            callback v i32() = &gDriver.fontPanelVisible;
            return v ? v() != (i32)0 : true;
            }
        return win != (UXWindow*)0 && win.isVisible();
        }
    bool show(UXTextView* tv)
        {
        if (gDriver == (UXViewDriver*)0)
            {
            return false;
            }
        self.listen();
        if (tv != (UXTextView*)0 && !tv.readOnly)
            {
            target = tv;
            }
        self.takeSelection();
        callback ns i32(u8* f, i32 s, i32 b, i32 i, pointer c) = &gDriver.fontPanelShow;
        if (ns)
            {
            if (ns(self.familyText(), size, bold ? (i32)1 : (i32)0, italic ? (i32)1 : (i32)0, (pointer)&uxFontPanelChose) != (i32)0)
                {
                native = true;
                return true;
                }
            }
        native = false;
        if (win == (UXWindow*)0)
            {
            self.build();
            }
        else
            {
            win.show();
            }
        self.reflect();
        return true;
        }
    void close(void)
        {
        if (win != (UXWindow*)0)
            {
            win.hide();
            }
        }
    u8* familyText(void)
        {
        return family != (String*)0 ? family.cString() : (u8*)"";
        }
    // The target's selection's font into the panel's values.
    void takeSelection(void)
        {
        if (target == (UXTextView*)0)
            {
            return;
            }
        UXTextStyle* st = target.selectionStyle();
        family = st.font;
        size = (i32)st.size > (i32)0 ? (i32)st.size : (i32)13;
        bold = st.bold;
        italic = st.italic;
        underline = st.underline;
        }
    // Another text view's selection (or this one's, moved): follow it while open.
    void selectionMoved(Notification* note)
        {
        UXTextView* tv = (UXTextView* ?)note.object;
        if (tv == (UXTextView*)0 || tv.readOnly || !self.isOpen())
            {
            return;
            }
        target = tv;
        self.takeSelection();
        self.reflect();
        }
    // Show the values: in the native panel, or in the drawn one's controls.
    void reflect(void)
        {
        if (native)
            {
            callback set void(u8* f, i32 s, i32 b, i32 i) = &gDriver.fontPanelSet;
            if (set)
                {
                set(self.familyText(), size, bold ? (i32)1 : (i32)0, italic ? (i32)1 : (i32)0);
                }
            return;
            }
        if (win == (UXWindow*)0)
            {
            return;
            }
        reflecting = true;
        i32 row = (i32)-1;
        for (u32 i = (u32)0; family != (String*)0 && i < families.count(); i = i + (u32)1)
            {
            if (families.get(i).equals(family))
                {
                row = (i32)i;
                }
            }
        list.selectRow(row);
        sizeField.setText(String.withFormat("%d", size).cString());
        boldBox.setChecked(bold);
        italicBox.setChecked(italic);
        underlineBox.setChecked(underline);
        preview.setFont(family, size, bold, italic, underline);
        reflecting = false;
        }
    // The user changed the panel (natively, or a drawn control): apply it to the selection, live.
    void choose(u8* fam, i32 sz, bool b, bool i, bool u)
        {
        family = fam != (u8*)0 && fam[0] != (u8)0 ? String.withCString(fam) : family;
        size = sz > (i32)0 ? sz : size;
        bold = b;
        italic = i;
        underline = u;
        if (target != (UXTextView*)0 && !target.readOnly)
            {
            UXFormatPanels.applyFontStyle(target, fam, sz, b, i, u);
            }
        if (!native && win != (UXWindow*)0)
            {
            preview.setFont(family, size, bold, italic, underline);
            }
        }
    void applyControls(void)
        {
        if (reflecting)
            {
            return;
            }
        i32 sz = UXFormatPanels.parseNumber(sizeField.text(), (i32)10);
        self.choose(self.familyText(), sz > (i32)0 ? sz : size, boldBox.isChecked(), italicBox.isChecked(), underlineBox.isChecked());
        }
    // ---- the drawn panel ----
    void build(void)
        {
        families = UXFormatBar.standardFonts();
        i32 w = (i32)300;
        i32 h = (i32)330;
        UXView* canvas = new UXView();
        win = new UXWindow();
        UXWindow* owner = gApp != (UXApplication*)0 ? gApp.keyWindow : (UXWindow*)0;
        win.openUtility((u8*)"Fonts", UXGeom.make((i16)60, (i16)60, (i16)w, (i16)h), canvas, owner);
        win.setHidesOnClose(true);
        if (gApp != (UXApplication*)0)
            {
            gApp.addWindow(win);
            }
        list = new UXTableView();
        list.addColumn((u8*)"Family", (i16)(w - (i32)24));
        list.setDataSource((UXTableDataSource*)self);
        list.setDelegate((UXTableDelegate*)self);
        canvas.addSubview(list, UXGeom.make((i16)8, (i16)8, (i16)(w - (i32)16), (i16)170));
        UXLabel* sl = new UXLabel();
        sl.setText((u8*)"Size");
        canvas.addSubview(sl, UXGeom.make((i16)8, (i16)190, (i16)40, (i16)22));
        sizeField = new UXTextField();
        sizeField.setOnSubmit(&self.sizeSubmitted);
        sizeField.setOnEndEditing(&self.sizeSubmitted);
        canvas.addSubview(sizeField, UXGeom.make((i16)52, (i16)188, (i16)60, (i16)24));
        boldBox = new UXCheckbox();
        boldBox.setTitle((u8*)"Bold");
        boldBox.setAction(&self.boxChanged);
        canvas.addSubview(boldBox, UXGeom.make((i16)8, (i16)220, (i16)90, (i16)22));
        italicBox = new UXCheckbox();
        italicBox.setTitle((u8*)"Italic");
        italicBox.setAction(&self.boxChanged);
        canvas.addSubview(italicBox, UXGeom.make((i16)100, (i16)220, (i16)90, (i16)22));
        underlineBox = new UXCheckbox();
        underlineBox.setTitle((u8*)"Underline");
        underlineBox.setAction(&self.boxChanged);
        canvas.addSubview(underlineBox, UXGeom.make((i16)192, (i16)220, (i16)100, (i16)22));
        preview = new UXFontPreview();
        canvas.addSubview(preview, UXGeom.make((i16)8, (i16)252, (i16)(w - (i32)16), (i16)(h - (i32)260)));
        list.reloadData();
        win.show();
        }
    void sizeSubmitted(UXTextField* f)
        {
        self.applyControls();
        }
    void boxChanged(UXControl* c)
        {
        self.applyControls();
        }
    i32 numberOfRows(UXTableView* t)
        {
        return families != (Array<String>*)0 ? (i32)families.count() : (i32)0;
        }
    u8* valueForCell(UXTableView* t, i32 row, i32 col)
        {
        return families.get((u32)row).cString();
        }
    void tableSelectionDidChange(UXTableView* t, i32 row)
        {
        if (reflecting || row < (i32)0 || row >= (i32)families.count())
            {
            return;
            }
        family = families.get((u32)row);
        self.applyControls();
        }
    // For tests and the drawn panel's own use: the controls, so a test can drive them as a user would.
    UXWindow* panelWindow(void)
        {
        return win;
        }
    UXTableView* familyList(void)
        {
        return list;
        }
    UXTextField* sizeControl(void)
        {
        return sizeField;
        }
    UXCheckbox* boldControl(void)
        {
        return boldBox;
        }
    UXCheckbox* italicControl(void)
        {
        return italicBox;
        }
    UXCheckbox* underlineControl(void)
        {
        return underlineBox;
        }
    i32 shownSize(void)
        {
        return size;
        }
    String* shownFamily(void)
        {
        return family;
        }
    bool shownBold(void)
        {
        return bold;
        }
    }

// The drawn font panel's sample line in the chosen font.
class UXFontPreview : UXView
    {
    String* family;
    i32 size;
    bool bold;
    bool italic;
    bool underline;
    void setFont(String* f, i32 s, bool b, bool i, bool u)
        {
        family = f;
        size = s;
        bold = b;
        italic = i;
        underline = u;
        self.setNeedsDisplay();
        }
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        UXRect r = self.bounds();
        g.fillRectRGB(UXGeom.make((i16)0, (i16)0, r.w, r.h), (i32)255, (i32)255, (i32)255);
        i32 sz = size > (i32)0 ? (size > (i32)40 ? (i32)40 : size) : (i32)13;
        u8* fam = family != (String*)0 ? family.cString() : (u8*)"";
        g.drawTextFont((u8*)"The quick brown fox", (i16)6, (i16)6, (i32)1, fam, sz, bold, italic);
        if (underline)
            {
            g.fillRectRGB(UXGeom.make((i16)6, (i16)((i32)8 + sz), (i16)((i32)r.w - (i32)12), (i16)1), (i32)0, (i32)0, (i32)0);
            }
        }
    }

// ---- the colour panel ----------------------------------------------------------------------------
UXColourPanel* gUXColourPanel;
void uxColourPanelChose(i32 rgb)
    {
    if (gUXColourPanel != (UXColourPanel*)0)
        {
        gUXColourPanel.choose(rgb);
        }
    }

// The one colour panel: like UXFontPanel, for the selection's text colour.
class UXColourPanel : Object
    {
    weak : UXTextView* target;
    bool listening;
    bool following;       // setFollowing: follows the selection with no panel shown (tests)
    bool native;
    i32 colour;           // 0xRRGGBB shown
    bool reflecting;
    UXWindow* win;
    UXColourPicker* picker;
    UXTextField* hexField;

    static UXColourPanel* shared(void)
        {
        if (gUXColourPanel == (UXColourPanel*)0)
            {
            gUXColourPanel = new UXColourPanel();
            }
        return gUXColourPanel;
        }
    UXTextView* targetText(void)
        {
        return target;
        }
    bool isNative(void)
        {
        return native;
        }
    i32 shownColour(void)
        {
        return colour;
        }
    // For tests: follow the selection and apply changes without showing any panel (no driver needed).
    void setFollowing(bool on)
        {
        following = on;
        self.listen();
        }
    void listen(void)
        {
        if (!listening)
            {
            NotificationCenter.shared().addObserver(self, &self.selectionMoved, String.withCString(UXTextSelectionDidChangeNotification), (Object*)0);
            listening = true;
            }
        }
    bool isOpen(void)
        {
        if (following)
            {
            return true;
            }
        if (native)
            {
            callback v i32() = &gDriver.colorPanelVisible;
            return v ? v() != (i32)0 : true;
            }
        return win != (UXWindow*)0 && win.isVisible();
        }
    bool show(UXTextView* tv)
        {
        if (gDriver == (UXViewDriver*)0)
            {
            return false;
            }
        self.listen();
        if (tv != (UXTextView*)0 && !tv.readOnly)
            {
            target = tv;
            }
        self.takeSelection();
        callback ns i32(i32 c, pointer ch) = &gDriver.colorPanelShow;
        if (ns)
            {
            if (ns(colour, (pointer)&uxColourPanelChose) != (i32)0)
                {
                native = true;
                return true;
                }
            }
        native = false;
        if (win == (UXWindow*)0)
            {
            self.build();
            }
        else
            {
            win.show();
            }
        self.reflect();
        return true;
        }
    void close(void)
        {
        if (win != (UXWindow*)0)
            {
            win.hide();
            }
        }
    void takeSelection(void)
        {
        if (target != (UXTextView*)0)
            {
            colour = UXFormatPanels.colourSeed(target);
            }
        }
    void selectionMoved(Notification* note)
        {
        UXTextView* tv = (UXTextView* ?)note.object;
        if (tv == (UXTextView*)0 || tv.readOnly || !self.isOpen())
            {
            return;
            }
        target = tv;
        self.takeSelection();
        self.reflect();
        }
    void reflect(void)
        {
        if (native)
            {
            callback set void(i32 c) = &gDriver.colorPanelSet;
            if (set)
                {
                set(colour);
                }
            return;
            }
        if (win == (UXWindow*)0)
            {
            return;
            }
        reflecting = true;
        picker.setColour(colour);
        hexField.setText(UXFormatPanels.hexText(colour).cString());
        reflecting = false;
        }
    void choose(i32 rgb)
        {
        colour = rgb & (i32)$FFFFFF;
        if (target != (UXTextView*)0 && !target.readOnly)
            {
            UXFormatPanels.applyColour(target, colour);
            }
        if (!native && win != (UXWindow*)0 && !reflecting)
            {
            reflecting = true;
            hexField.setText(UXFormatPanels.hexText(colour).cString());
            reflecting = false;
            }
        }
    void build(void)
        {
        i32 w = (i32)260;
        i32 h = (i32)300;
        UXView* canvas = new UXView();
        win = new UXWindow();
        UXWindow* owner = gApp != (UXApplication*)0 ? gApp.keyWindow : (UXWindow*)0;
        win.openUtility((u8*)"Colours", UXGeom.make((i16)380, (i16)60, (i16)w, (i16)h), canvas, owner);
        win.setHidesOnClose(true);
        if (gApp != (UXApplication*)0)
            {
            gApp.addWindow(win);
            }
        picker = new UXColourPicker();
        picker.panel = self;
        canvas.addSubview(picker, UXGeom.make((i16)8, (i16)8, (i16)(w - (i32)16), (i16)(h - (i32)52)));
        UXLabel* hl = new UXLabel();
        hl.setText((u8*)"Hex");
        canvas.addSubview(hl, UXGeom.make((i16)8, (i16)(h - (i32)36), (i16)36, (i16)22));
        hexField = new UXTextField();
        hexField.setOnSubmit(&self.hexSubmitted);
        hexField.setOnEndEditing(&self.hexSubmitted);
        canvas.addSubview(hexField, UXGeom.make((i16)48, (i16)(h - (i32)38), (i16)100, (i16)24));
        win.show();
        }
    void hexSubmitted(UXTextField* f)
        {
        if (reflecting)
            {
            return;
            }
        u8* t = f.text();
        if (t == (u8*)0)
            {
            return;
            }
        if (t[0] == (u8)'#')
            {
            t = t + 1;
            }
        i32 v = UXFormatPanels.parseNumber(t, (i32)16);
        self.choose(v);
        picker.setColour(colour);
        }
    UXWindow* panelWindow(void)
        {
        return win;
        }
    UXColourPicker* pickerControl(void)
        {
        return picker;
        }
    UXTextField* hexControl(void)
        {
        return hexField;
        }
    }

// The drawn colour panel's picker: a row of swatches, a saturation (across) and brightness (down)
// square for the current hue, and a hue strip below.  A click or drag picks; each change applies live.
#define UXCP_SW 18      // swatch size
#define UXCP_HUEH 16    // hue strip height
class UXColourPicker : UXView
    {
    weak : UXColourPanel* panel;
    float hue;          // 0..360
    float sat;          // 0..1
    float val;          // 0..1
    i32 dragPart;       // 0 none, 1 the square, 2 the hue strip

    static i32 swatch(i32 i)
        {
        i32 sw[12];
        sw[0] = (i32)$000000; sw[1] = (i32)$555555; sw[2] = (i32)$AAAAAA; sw[3] = (i32)$FFFFFF;
        sw[4] = (i32)$C0392B; sw[5] = (i32)$E67E22; sw[6] = (i32)$F1C40F; sw[7] = (i32)$27AE60;
        sw[8] = (i32)$16A085; sw[9] = (i32)$2980B9; sw[10] = (i32)$8E44AD; sw[11] = (i32)$D35400;
        return sw[i];
        }
    static i32 hsvToRgb(float h, float s, float v)
        {
        float c = v * s;
        float hp = h / (float)60.0;
        i32 hi = (i32)hp;
        float f = hp - (float)hi;
        float x = c * ((hi % (i32)2) == (i32)0 ? f : (float)1.0 - f);
        float r = (float)0.0;
        float g = (float)0.0;
        float b = (float)0.0;
        if (hi == (i32)0) { r = c; g = x; }
        else if (hi == (i32)1) { r = x; g = c; }
        else if (hi == (i32)2) { g = c; b = x; }
        else if (hi == (i32)3) { g = x; b = c; }
        else if (hi == (i32)4) { r = x; b = c; }
        else { r = c; b = x; }
        float m = v - c;
        i32 R = (i32)((r + m) * (float)255.0 + (float)0.5);
        i32 G = (i32)((g + m) * (float)255.0 + (float)0.5);
        i32 B = (i32)((b + m) * (float)255.0 + (float)0.5);
        return (R << 16) | (G << 8) | B;
        }
    void setColour(i32 rgb)
        {
        float r = (float)((rgb >> 16) & (i32)$FF) / (float)255.0;
        float g = (float)((rgb >> 8) & (i32)$FF) / (float)255.0;
        float b = (float)(rgb & (i32)$FF) / (float)255.0;
        float mx = r > g ? (r > b ? r : b) : (g > b ? g : b);
        float mn = r < g ? (r < b ? r : b) : (g < b ? g : b);
        float d = mx - mn;
        val = mx;
        sat = mx > (float)0.0 ? d / mx : (float)0.0;
        if (d > (float)0.0)
            {
            float h = (float)0.0;
            if (mx == r) { h = (g - b) / d; }
            else if (mx == g) { h = (float)2.0 + (b - r) / d; }
            else { h = (float)4.0 + (r - g) / d; }
            h = h * (float)60.0;
            if (h < (float)0.0) { h = h + (float)360.0; }
            hue = h;
            }
        self.setNeedsDisplay();
        }
    i32 colour(void)
        {
        return UXColourPicker.hsvToRgb(hue >= (float)360.0 ? (float)0.0 : hue, sat, val);
        }
    UXRect squareRect(void)
        {
        UXRect b = self.bounds();
        i32 top = (i32)UXCP_SW + (i32)8;
        return UXGeom.make((i16)0, (i16)top, b.w, (i16)((i32)b.h - top - (i32)UXCP_HUEH - (i32)8));
        }
    UXRect hueRect(void)
        {
        UXRect b = self.bounds();
        return UXGeom.make((i16)0, (i16)((i32)b.h - (i32)UXCP_HUEH), b.w, (i16)UXCP_HUEH);
        }
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        UXRect b = self.bounds();
        g.fillRectRGB(UXGeom.make((i16)0, (i16)0, b.w, b.h), (i32)236, (i32)236, (i32)236);
        for (i32 i = (i32)0; i < (i32)12; i = i + (i32)1)
            {
            i32 c = UXColourPicker.swatch(i);
            g.fillRectRGB(UXGeom.make((i16)(i * ((i32)UXCP_SW + (i32)2)), (i16)0, (i16)UXCP_SW, (i16)UXCP_SW),
                          (c >> 16) & (i32)$FF, (c >> 8) & (i32)$FF, c & (i32)$FF);
            }
        UXRect sq = self.squareRect();
        i32 step = (i32)4;
        for (i32 y = (i32)0; y < (i32)sq.h; y = y + step)
            {
            for (i32 x = (i32)0; x < (i32)sq.w; x = x + step)
                {
                i32 c = UXColourPicker.hsvToRgb(hue >= (float)360.0 ? (float)0.0 : hue, (float)x / (float)sq.w, (float)1.0 - (float)y / (float)sq.h);
                g.fillRectRGB(UXGeom.make((i16)x, (i16)((i32)sq.y + y), (i16)step, (i16)step), (c >> 16) & (i32)$FF, (c >> 8) & (i32)$FF, c & (i32)$FF);
                }
            }
        UXRect hr = self.hueRect();
        for (i32 x = (i32)0; x < (i32)hr.w; x = x + (i32)2)
            {
            i32 c = UXColourPicker.hsvToRgb((float)x * (float)359.0 / (float)hr.w, (float)1.0, (float)1.0);
            g.fillRectRGB(UXGeom.make((i16)x, hr.y, (i16)2, hr.h), (c >> 16) & (i32)$FF, (c >> 8) & (i32)$FF, c & (i32)$FF);
            }
        // markers: the current saturation/brightness, and hue
        i32 mx = (i32)(sat * (float)sq.w);
        i32 my = (i32)sq.y + (i32)(((float)1.0 - val) * (float)sq.h);
        g.fillRectRGB(UXGeom.make((i16)(mx - (i32)3), (i16)(my - (i32)3), (i16)7, (i16)7), (i32)255, (i32)255, (i32)255);
        g.fillRectRGB(UXGeom.make((i16)(mx - (i32)2), (i16)(my - (i32)2), (i16)5, (i16)5), (i32)0, (i32)0, (i32)0);
        i32 hx = (i32)(hue * (float)hr.w / (float)360.0);
        g.fillRectRGB(UXGeom.make((i16)(hx - (i32)1), hr.y, (i16)3, hr.h), (i32)0, (i32)0, (i32)0);
        }
    // Pick at a point in the view's own coordinates: a swatch, the square or the hue strip.
    void pickAt(i32 x, i32 y, bool start)
        {
        UXRect sq = self.squareRect();
        UXRect hr = self.hueRect();
        if (start)
            {
            dragPart = (i32)0;
            if (y < (i32)UXCP_SW)
                {
                i32 i = x / ((i32)UXCP_SW + (i32)2);
                if (i >= (i32)0 && i < (i32)12)
                    {
                    self.setColour(UXColourPicker.swatch(i));
                    self.tell();
                    }
                return;
                }
            dragPart = y >= (i32)hr.y ? (i32)2 : (y >= (i32)sq.y ? (i32)1 : (i32)0);
            }
        if (dragPart == (i32)1)
            {
            i32 cx = x < (i32)0 ? (i32)0 : (x > (i32)sq.w ? (i32)sq.w : x);
            i32 cy = y - (i32)sq.y;
            cy = cy < (i32)0 ? (i32)0 : (cy > (i32)sq.h ? (i32)sq.h : cy);
            sat = (float)cx / (float)sq.w;
            val = (float)1.0 - (float)cy / (float)sq.h;
            }
        else if (dragPart == (i32)2)
            {
            i32 cx = x < (i32)0 ? (i32)0 : (x >= (i32)hr.w ? (i32)hr.w - (i32)1 : x);
            hue = (float)cx * (float)360.0 / (float)hr.w;
            if (sat == (float)0.0 && val == (float)0.0)
                {
                sat = (float)1.0;
                val = (float)1.0;
                }
            }
        else
            {
            return;
            }
        self.setNeedsDisplay();
        self.tell();
        }
    void tell(void)
        {
        if (panel != (UXColourPanel*)0)
            {
            panel.choose(self.colour());
            }
        }
    void mouseDown(UXEvent* e)
        {
        UXRect a = self.absoluteFrame();
        self.pickAt((i32)e.x - (i32)a.x, (i32)e.y - (i32)a.y, true);
        self.trackMouse(e);
        }
    void mouseDragged(UXEvent* e)
        {
        UXRect a = self.absoluteFrame();
        self.pickAt((i32)e.x - (i32)a.x, (i32)e.y - (i32)a.y, false);
        }
    }
