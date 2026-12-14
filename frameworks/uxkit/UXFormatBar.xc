// UXFormatBar.xc — a bar of formatting controls for rich text: a heading pop-up (body text or heading
// 1-3), a font pop-up and a size pop-up, bold, italic, underline, strikethrough, a text colour and a
// highlight (each a swatch pop-up), the paragraph's alignment (left, centre, right, justified), a
// bulleted and a numbered list, the paragraph's indent one step out and one step in, a link, and the
// block-quote depth one level out and one level in.
//
//     UXFormatBar* bar = new UXFormatBar();
//     content.addSubview(bar, UXGeom.make((i16)8, (i16)8, (i16)bar.preferredWidth(), (i16)UX_FMT_HEIGHT));
//     bar.setTarget(textView);          // or bar.setDocument(docView): the block the user is in
//     bar.delegate = (UXFormatBarDelegate*)self;   // asked for a link's address
//
// The app picks the controls (setButtons, UX_FMT_*) and may restrict the font pop-up to its own faces
// (setFontFamilies; by default a few standard faces and then the platform's).  Each acts on its text
// view's selection (the paragraphs it touches, for headings, alignment, indents, lists and quotes) and
// shows what the selection is: Bold is down while the selection is bold, the font pop-up shows its
// family, and so on, following the selection as it moves.  The pop-ups are the platform's own.  The bar is drawn by UXKit,
// the same on every backend (its pop-ups are native); its buttons never take the keyboard, so pressing
// one leaves the text view's selection where it was, and a choice from a pop-up gives the keyboard
// back to the text view.  Command-B, -I and -U (Control off Apple's platforms) work in the text view
// itself, with or without a bar.  For a screen reader each button is an element with its name, and
// the toggles say whether they are on.
#import "UXView.xc"
#import "UXTextView.xc"
#import "UXDocView.xc"
#import "UXGraphics.xc"
#import "UXString.xc"
#import "UXDesignable.xc"
#import "UXPopUpButton.xc"
#import "UXBarButton.xc" // the buttons' look, shared with an inline UXToolbar

#define UX_FMT_BOLD 1
#define UX_FMT_ITALIC 2
#define UX_FMT_UNDERLINE 4
#define UX_FMT_STRIKE 8
#define UX_FMT_BULLETS 16
#define UX_FMT_NUMBERS 32
#define UX_FMT_LINK 64
#define UX_FMT_QUOTE 128 // two buttons: one level out, one level in
#define UX_FMT_FONT 256      // a pop-up of font families
#define UX_FMT_SIZE 512      // a pop-up of sizes
#define UX_FMT_COLOR 1024    // a pop-up of text colours
#define UX_FMT_HIGHLIGHT 2048 // a pop-up of highlight colours
#define UX_FMT_ALIGN 4096    // four buttons: left, centre, right, justified
#define UX_FMT_HEADING 8192  // a pop-up: body text, heading 1-3
#define UX_FMT_INDENT 16384  // two buttons: one step out, one step in
#define UX_FMT_BASIC 255     // the bold-to-quote buttons alone
#define UX_FMT_ALL 32767

#define UX_FMT_HEIGHT UX_BAR_HEIGHT
#define UX_FMT_BUTTON UX_BAR_BUTTON // a button's width
#define UX_FMT_GAP UX_BAR_GAP       // between groups

// The commands, one per button.
#define UX_FMT_CMD_BOLD 1
#define UX_FMT_CMD_ITALIC 2
#define UX_FMT_CMD_UNDERLINE 3
#define UX_FMT_CMD_STRIKE 4
#define UX_FMT_CMD_BULLETS 5
#define UX_FMT_CMD_NUMBERS 6
#define UX_FMT_CMD_LINK 7
#define UX_FMT_CMD_QUOTE_LESS 8
#define UX_FMT_CMD_QUOTE_MORE 9
#define UX_FMT_CMD_ALIGN_LEFT 10
#define UX_FMT_CMD_ALIGN_CENTER 11
#define UX_FMT_CMD_ALIGN_RIGHT 12
#define UX_FMT_CMD_ALIGN_JUSTIFY 13
#define UX_FMT_CMD_INDENT_LESS 14
#define UX_FMT_CMD_INDENT_MORE 15
// ...and the pop-ups' (each a UXPopUpButton: popupFor gives it; choose* acts as a choice from it).
#define UX_FMT_CMD_HEADING 16
#define UX_FMT_CMD_FONT 17
#define UX_FMT_CMD_SIZE 18
#define UX_FMT_CMD_COLOR 19
#define UX_FMT_CMD_HIGHLIGHT 20

#define UX_FMT_POPUP_W 96 // a pop-up's width (the font pop-up's is wider, the size pop-up's narrower)

protocol UXFormatBarDelegate
    {
    // The Link button: current is the selection's link (nil for none).  Call done with the address (nil
    // takes the link off); not calling it leaves the text as it was.  Without this the button does
    // nothing.
    optional void formatBarWantsLink(UXFormatBar* bar, String* current, callback done void(String* url));
    }

class UXFormatButton : Object
    {
    i32 command;
    u8* glyph;   // what the button shows
    u8* name;    // what a screen reader says
    bool toggle; // shows on and off
    i32 x;
    i32 w;
    bool on;
    bool enabled;
    UXPopUpButton* popup; // a pop-up's control, or nil for a button
    u8* tip;              // its tooltip: the name, with the shortcut where it has one (UXFormatBar.tipOf)
    u16 tipFor;           // ...made for this command key (gUXCommandModifier), 0 = not yet
    }

class UXFormatBar : UXView<UXDesignable>
    {
    weak : UXTextView* target;
    weak : UXFormatBarDelegate* delegate;
    weak : UXDocView* document;
    i32 shown;
    Array<UXFormatButton>* buttons;
    i32 pressed; // the button under a press, or -1
    Array<String>* fonts;   // the font pop-up's families (after "Default")
    bool ownFonts;          // the app's list (setFontFamilies), not the standard one
    bool refreshing;        // the pop-ups being set to the selection: not a choice
    i32 hovered; // the button under the pointer, or -1
    void init(void)
        {
        super.init();
        shown = (i32)UX_FMT_ALL;
        pressed = (i32)-1;
        hovered = (i32)-1;
        buttons = new Array();
        fonts = (Array<String>*)0;
        ownFonts = false;
        refreshing = false;
        self.build();
        // a changed shortcut (Bold's, say) changes what the tooltips say
        uxRegisterFormatShortcuts();
        NotificationCenter.shared().addObserver((Object*)self, &self.shortcutsChanged,
                                                String.withCString(UXShortcutsDidChangeNotification), (Object*)0);
        }
    void shortcutsChanged(Notification* note)
        {
        for (u32 i = (u32)0; i < buttons.count(); i = i + (u32)1)
            {
            UXFormatButton* b = (UXFormatButton*)buttons.get(i);
            b.tipFor = (u16)0; // made again when next asked
            }
        self.toolTipsChanged();
        }

    // ---- what it shows and acts on ------------------------------------------------------------
    // The controls, as UX_FMT_* bits; UX_FMT_ALL by default (UX_FMT_BASIC the bold-to-quote buttons).
    void setButtons(i32 mask)
        {
        shown = mask;
        self.build();
        self.refresh();
        }
    // The font pop-up's families, in order after "Default" (the text view's own font); nil (the default)
    // for a few standard faces and then the platform's installed families.
    void setFontFamilies(Array<String>* names)
        {
        ownFonts = names != (Array<String>*)0;
        fonts = names;
        self.build();
        self.refresh();
        }
    // The families the font pop-up offers now.
    Array<String>* fontFamilies(void)
        {
        if (fonts == (Array<String>*)0)
            {
            fonts = UXFormatBar.standardFonts();
            }
        return fonts;
        }
    // A few faces most platforms have (or stand in for), then the platform's own families.
    static Array<String>* standardFonts(void)
        {
        Array<String>* a = new Array();
        a.add(String.withCString((u8*)"Helvetica"));
        a.add(String.withCString((u8*)"Arial"));
        a.add(String.withCString((u8*)"Georgia"));
        a.add(String.withCString((u8*)"Times New Roman"));
        a.add(String.withCString((u8*)"Courier New"));
        a.add(String.withCString((u8*)"Verdana"));
        if (gDriver != (UXViewDriver*)0)
            {
            UXFormatBar.addPlatformFonts(a);
            }
        return a;
        }
    static void addPlatformFonts(Array<String>* a)
        {
        callback f i32(u8 * buf, i32 cap) = &gDriver.textFontFamilies;
        if (f)
            {
            i32 cap = (i32)65536;
            u8* buf = (u8*)malloc((u32)cap);
            buf[0] = (u8)0;
            i32 n = f(buf, cap);
            i32 i = (i32)0;
            while (n > (i32)0 && buf[i] != (u8)0)
                {
                i32 e = i;
                while (buf[e] != (u8)0 && buf[e] != (u8)10)
                    {
                    e = e + (i32)1;
                    }
                if (e > i)
                    {
                    String* nm = String.withBytes(buf + i, (u32)(e - i));
                    if (UXFormatBar.indexIn(a, nm) < (i32)0)
                        {
                        a.add(nm);
                        }
                    }
                i = buf[e] == (u8)10 ? e + (i32)1 : e;
                }
            free((pointer)buf);
            }
        }
    static i32 indexIn(Array<String>* a, String* s)
        {
        for (u16 i = (u16)0; a != (Array<String>*)0 && i < a.count(); i = i + (u16)1)
            {
            String* x = (String* ?)a.get(i);
            if (x != (String*)0 && x.equals(s))
                {
                return (i32)i;
                }
            }
        return (i32)-1;
        }
    // The text view the buttons act on.  The bar follows its selection.
    void setTarget(UXTextView* tv)
        {
        if (target != (UXTextView*)0 && target != tv && document == (UXDocView*)0)
            {
            target.formatObserver = (callback void(UXTextView * t))0;
            }
        target = tv;
        if (tv != (UXTextView*)0)
            {
            tv.formatObserver = &self.observed;
            }
        self.refresh();
        }
    // A document's text blocks: the buttons act on the one the user is in (the last whose selection
    // moved), the first until then.
    void setDocument(UXDocView* dv)
        {
        document = dv;
        if (dv == (UXDocView*)0)
            {
            return;
            }
        dv.setTextObserver(&self.observed);
        for (u32 i = (u32)0; i < dv.blockViews.count(); i = i + (u32)1)
            {
            UXTextView* tv = (UXTextView* ?)dv.blockViews.get(i);
            if (tv != (UXTextView*)0)
                {
                target = tv;
                break;
                }
            }
        self.refresh();
        }
    void observed(UXTextView* tv)
        {
        target = tv;
        self.refresh();
        }
    // Its natural width for the buttons it shows.
    i32 preferredWidth(void)
        {
        if (buttons.count() == (u16)0)
            {
            return (i32)0;
            }
        UXFormatButton* last = (UXFormatButton* ?)buttons.get((u16)(buttons.count() - (u16)1));
        return last.x + last.w;
        }
    bool acceptsFirstResponder(void)
        {
        return false; // the text view keeps the keyboard and its selection
        }

    // ---- in a form -----------------------------------------------------------------------------
    // Its outlets: "target" (a UXTextView), "document" (a UXDocView), "delegate".  In a JSON form,
    // "outlets": { "bar.target": "body" }; the form's "buttons" attribute picks the buttons by name
    // ("heading font size bold italic underline strike color highlight align bullets numbers indent link
    // quote", in any order, "basic" for bold to quote, or "all").
    bool setOutlet(u8* name, Object* value)
        {
        if (UXStr.same(name, (u8*)"target"))
            {
            UXTextView* tv = (UXTextView* ?)value;
            if (tv != (UXTextView*)0)
                {
                self.setTarget(tv);
                return true;
                }
            return false;
            }
        if (UXStr.same(name, (u8*)"document"))
            {
            UXDocView* dv = (UXDocView* ?)value;
            if (dv != (UXDocView*)0)
                {
                self.setDocument(dv);
                return true;
                }
            return false;
            }
        if (UXStr.same(name, (u8*)"delegate"))
            {
            UXFormatBarDelegate* d = (UXFormatBarDelegate* ?)value;
            if (d != (UXFormatBarDelegate*)0)
                {
                delegate = d;
                return true;
                }
            }
        return false;
        }
    bool wireAction(u8* name, UXControl* control)
        {
        return false;
        }
    // "bold italic link" -> UX_FMT_BOLD | UX_FMT_ITALIC | UX_FMT_LINK; separated by spaces, commas or |
    static i32 buttonsNamed(u8* names)
        {
        if (names == (u8*)0 || UXStr.same(names, (u8*)"all"))
            {
            return (i32)UX_FMT_ALL;
            }
        i32 mask = (i32)0;
        i32 i = (i32)0;
        while (names[i] != (u8)0)
            {
            while (names[i] == (u8)32 || names[i] == (u8)44 || names[i] == (u8)124)
                {
                i = i + (i32)1;
                }
            u8 word[16];
            i32 n = (i32)0;
            while (names[i] != (u8)0 && names[i] != (u8)32 && names[i] != (u8)44 && names[i] != (u8)124)
                {
                if (n < (i32)15)
                    {
                    word[n] = names[i];
                    n = n + (i32)1;
                    }
                i = i + (i32)1;
                }
            word[n] = (u8)0;
            u8* w = &word[0];
            mask = mask | (UXStr.same(w, (u8*)"bold") ? (i32)UX_FMT_BOLD : (UXStr.same(w, (u8*)"italic") ? (i32)UX_FMT_ITALIC
                   : (UXStr.same(w, (u8*)"underline") ? (i32)UX_FMT_UNDERLINE : (UXStr.same(w, (u8*)"strike") ? (i32)UX_FMT_STRIKE
                   : (UXStr.same(w, (u8*)"bullets") ? (i32)UX_FMT_BULLETS : (UXStr.same(w, (u8*)"numbers") ? (i32)UX_FMT_NUMBERS
                   : (UXStr.same(w, (u8*)"link") ? (i32)UX_FMT_LINK : (UXStr.same(w, (u8*)"quote") ? (i32)UX_FMT_QUOTE : (i32)0))))))));
            mask = mask | (UXStr.same(w, (u8*)"font") ? (i32)UX_FMT_FONT : (UXStr.same(w, (u8*)"size") ? (i32)UX_FMT_SIZE
                   : (UXStr.same(w, (u8*)"color") || UXStr.same(w, (u8*)"colour") ? (i32)UX_FMT_COLOR
                   : (UXStr.same(w, (u8*)"highlight") ? (i32)UX_FMT_HIGHLIGHT : (UXStr.same(w, (u8*)"align") ? (i32)UX_FMT_ALIGN
                   : (UXStr.same(w, (u8*)"heading") ? (i32)UX_FMT_HEADING : (UXStr.same(w, (u8*)"indent") ? (i32)UX_FMT_INDENT
                   : (UXStr.same(w, (u8*)"basic") ? (i32)UX_FMT_BASIC : (i32)0))))))));
            }
        return mask;
        }

    // ---- the buttons -------------------------------------------------------------------------
    void build(void)
        {
        // the pop-ups shown until now leave the bar
        for (u16 i = (u16)0; buttons != (Array<UXFormatButton>*)0 && i < buttons.count(); i = i + (u16)1)
            {
            UXFormatButton* ob = (UXFormatButton* ?)buttons.get(i);
            if (ob.popup != (UXPopUpButton*)0)
                {
                ob.popup.removeFromSuperview();
                }
            }
        buttons = new Array();
        i32 x = (i32)0;
        x = self.addPopup(x, (i32)UX_FMT_HEADING, (i32)UX_FMT_CMD_HEADING, (u8*)"Paragraph style", (i32)UX_FMT_POPUP_W);
        x = self.addPopup(x, (i32)UX_FMT_FONT, (i32)UX_FMT_CMD_FONT, (u8*)"Font", (i32)UX_FMT_POPUP_W + (i32)32);
        x = self.addPopup(x, (i32)UX_FMT_SIZE, (i32)UX_FMT_CMD_SIZE, (u8*)"Size", (i32)64);
        x = self.add(x, (i32)UX_FMT_BOLD, (i32)UX_FMT_CMD_BOLD, (u8*)"B", (u8*)"Bold", true);
        x = self.add(x, (i32)UX_FMT_ITALIC, (i32)UX_FMT_CMD_ITALIC, (u8*)"I", (u8*)"Italic", true);
        x = self.add(x, (i32)UX_FMT_UNDERLINE, (i32)UX_FMT_CMD_UNDERLINE, (u8*)"U", (u8*)"Underline", true);
        x = self.add(x, (i32)UX_FMT_STRIKE, (i32)UX_FMT_CMD_STRIKE, (u8*)"S", (u8*)"Strikethrough", true);
        x = self.addPopup(x, (i32)UX_FMT_COLOR, (i32)UX_FMT_CMD_COLOR, (u8*)"Text colour", (i32)UX_FMT_POPUP_W);
        x = self.addPopup(x, (i32)UX_FMT_HIGHLIGHT, (i32)UX_FMT_CMD_HIGHLIGHT, (u8*)"Highlight", (i32)UX_FMT_POPUP_W + (i32)16);
        x = self.add(x, (i32)UX_FMT_ALIGN, (i32)UX_FMT_CMD_ALIGN_LEFT, (u8*)"", (u8*)"Align left", true);
        x = self.add(x, (i32)UX_FMT_ALIGN, (i32)UX_FMT_CMD_ALIGN_CENTER, (u8*)"", (u8*)"Centre", true);
        x = self.add(x, (i32)UX_FMT_ALIGN, (i32)UX_FMT_CMD_ALIGN_RIGHT, (u8*)"", (u8*)"Align right", true);
        x = self.add(x, (i32)UX_FMT_ALIGN, (i32)UX_FMT_CMD_ALIGN_JUSTIFY, (u8*)"", (u8*)"Justify", true);
        x = self.add(x, (i32)UX_FMT_BULLETS, (i32)UX_FMT_CMD_BULLETS, UXTextStyle.marker((i32)UX_LIST_BULLET, (i32)1).cString(), (u8*)"Bulleted list", true);
        x = self.add(x, (i32)UX_FMT_NUMBERS, (i32)UX_FMT_CMD_NUMBERS, (u8*)"1.", (u8*)"Numbered list", true);
        x = self.add(x, (i32)UX_FMT_INDENT, (i32)UX_FMT_CMD_INDENT_LESS, (u8*)"", (u8*)"Decrease indent", false);
        x = self.add(x, (i32)UX_FMT_INDENT, (i32)UX_FMT_CMD_INDENT_MORE, (u8*)"", (u8*)"Increase indent", false);
        x = self.add(x, (i32)UX_FMT_LINK, (i32)UX_FMT_CMD_LINK, (u8*)"Link", (u8*)"Link", true);
        x = self.add(x, (i32)UX_FMT_QUOTE, (i32)UX_FMT_CMD_QUOTE_LESS, (u8*)"<", (u8*)"Decrease quote level", false);
        x = self.add(x, (i32)UX_FMT_QUOTE, (i32)UX_FMT_CMD_QUOTE_MORE, (u8*)">", (u8*)"Increase quote level", false);
        self.placePopups();
        self.setNeedsDisplay();
        }
    // One button, if the app shows it: its x after the gap that starts its group.
    i32 add(i32 x, i32 bit, i32 cmd, u8* glyph, u8* name, bool toggle)
        {
        if ((shown & bit) == (i32)0)
            {
            return x;
            }
        UXFormatButton* b = new UXFormatButton();
        b.command = cmd;
        b.glyph = UXStr.keep(glyph);
        b.name = name;
        b.toggle = toggle;
        b.x = self.startOf(x, cmd);
        b.w = cmd == (i32)UX_FMT_CMD_LINK ? (i32)UX_FMT_BUTTON + (i32)16 : (i32)UX_FMT_BUTTON;
        b.enabled = true;
        buttons.add(b);
        return b.x + b.w;
        }
    // One pop-up, if the app shows it: the platform's own, its items the command's.
    i32 addPopup(i32 x, i32 bit, i32 cmd, u8* name, i32 w)
        {
        if ((shown & bit) == (i32)0)
            {
            return x;
            }
        UXFormatButton* b = new UXFormatButton();
        b.command = cmd;
        b.glyph = UXStr.keep((u8*)"");
        b.name = name;
        b.toggle = false;
        b.x = self.startOf(x, cmd);
        b.w = w;
        b.enabled = true;
        UXPopUpButton* pu = new UXPopUpButton();
        self.fillPopup(pu, cmd);
        pu.setAccessibilityLabel(name);
        pu.setToolTip(name); // its own control's tooltip
        pu.setAction(&self.popupChose);
        b.popup = pu;
        buttons.add(b);
        return b.x + b.w + (i32)2;
        }
    i32 startOf(i32 x, i32 cmd)
        {
        UXFormatButton* last = buttons.count() > (u16)0 ? (UXFormatButton* ?)buttons.get((u16)(buttons.count() - (u16)1)) : (UXFormatButton*)0;
        return last != (UXFormatButton*)0 && self.groupOf(last.command) != self.groupOf(cmd) ? x + (i32)UX_FMT_GAP : x;
        }
    // A pop-up's items: the heading levels, the font families, the sizes, the colours.
    void fillPopup(UXPopUpButton* pu, i32 cmd)
        {
        pu.removeAllItems();
        if (cmd == (i32)UX_FMT_CMD_HEADING)
            {
            pu.addItem((u8*)"Body", (i32)0);
            pu.addItem((u8*)"Heading 1", (i32)1);
            pu.addItem((u8*)"Heading 2", (i32)2);
            pu.addItem((u8*)"Heading 3", (i32)3);
            }
        else if (cmd == (i32)UX_FMT_CMD_FONT)
            {
            pu.addItem((u8*)"Default", (i32)0);
            Array<String>* fs = self.fontFamilies();
            for (u16 i = (u16)0; i < fs.count(); i = i + (u16)1)
                {
                String* f = (String* ?)fs.get(i);
                pu.addItem(f.cString(), (i32)i + (i32)1);
                }
            }
        else if (cmd == (i32)UX_FMT_CMD_SIZE)
            {
            pu.addItem((u8*)"Default", (i32)0);
            i32 sizes[13];
            sizes[0] = (i32)9; sizes[1] = (i32)10; sizes[2] = (i32)11; sizes[3] = (i32)12; sizes[4] = (i32)13; sizes[5] = (i32)14;
            sizes[6] = (i32)16; sizes[7] = (i32)18; sizes[8] = (i32)20; sizes[9] = (i32)24; sizes[10] = (i32)28; sizes[11] = (i32)36;
            sizes[12] = (i32)48;
            for (i32 i = (i32)0; i < (i32)13; i = i + (i32)1)
                {
                UXFormatBar.addNumber(pu, sizes[i]);
                }
            }
        else if (cmd == (i32)UX_FMT_CMD_COLOR)
            {
            pu.addItem((u8*)"Automatic", (i32)-1);
            pu.addItem((u8*)"Black", (i32)$000000);
            pu.addItem((u8*)"Grey", (i32)$808080);
            pu.addItem((u8*)"Red", (i32)$D0021B);
            pu.addItem((u8*)"Orange", (i32)$F5A623);
            pu.addItem((u8*)"Green", (i32)$2E7D32);
            pu.addItem((u8*)"Blue", (i32)$1565C0);
            pu.addItem((u8*)"Purple", (i32)$7B1FA2);
            }
        else if (cmd == (i32)UX_FMT_CMD_HIGHLIGHT)
            {
            pu.addItem((u8*)"No highlight", (i32)-1);
            pu.addItem((u8*)"Yellow", (i32)$FFF176);
            pu.addItem((u8*)"Green", (i32)$C5E1A5);
            pu.addItem((u8*)"Blue", (i32)$B3E5FC);
            pu.addItem((u8*)"Pink", (i32)$F8BBD0);
            pu.addItem((u8*)"Orange", (i32)$FFCC80);
            pu.addItem((u8*)"Grey", (i32)$E0E0E0);
            }
        }
    static void addNumber(UXPopUpButton* pu, i32 n)
        {
        String* t = String.withFormat("%d", n);
        pu.addItem(t.cString(), n);
        }
    // A colour no swatch has: an item of its own, "#RRGGBB", tagged with it.
    static void addColour(UXPopUpButton* pu, i32 rgb)
        {
        String* t = String.withFormat("#%06X", rgb & (i32)$FFFFFF);
        pu.addItem(t.cString(), rgb);
        }
    // The pop-ups as subviews, where their buttons are, once the bar is in a window's tree.
    void placePopups(void)
        {
        if (owner == (UXViewTree*)0)
            {
            return;
            }
        UXRect b = self.bounds();
        i32 h = (i32)b.h > (i32)0 ? (i32)b.h : (i32)UX_FMT_HEIGHT;
        for (u16 i = (u16)0; i < buttons.count(); i = i + (u16)1)
            {
            UXFormatButton* fb = (UXFormatButton* ?)buttons.get(i);
            if (fb.popup != (UXPopUpButton*)0 && fb.popup.superview == (UXView*)0)
                {
                self.addSubview(fb.popup, UXGeom.make((i16)fb.x, (i16)0, (i16)fb.w, (i16)h));
                }
            }
        }
    // ---- tooltips -------------------------------------------------------------------------------------
    // The key the text view gives a command, with the command key (Command on Apple, Control elsewhere),
    // or 0: Bold, Italic and Underline have one.
    static u8 keyOf(i32 cmd)
        {
        if (cmd == (i32)UX_FMT_CMD_BOLD) { return (u8)'b'; }
        if (cmd == (i32)UX_FMT_CMD_ITALIC) { return (u8)'i'; }
        if (cmd == (i32)UX_FMT_CMD_UNDERLINE) { return (u8)'u'; }
        return (u8)0;
        }
    // The name a command's shortcut is kept under (UXShortcuts), or 0 for one without a shortcut.
    static u8* identOf(i32 cmd)
        {
        if (cmd == (i32)UX_FMT_CMD_BOLD) { return (u8*)"format.bold"; }
        if (cmd == (i32)UX_FMT_CMD_ITALIC) { return (u8*)"format.italic"; }
        if (cmd == (i32)UX_FMT_CMD_UNDERLINE) { return (u8*)"format.underline"; }
        return (u8*)0;
        }
    // A button's tooltip: its name, and its shortcut as the platform writes it: "Bold (⌘B)" on Apple's
    // platforms, "Bold (Ctrl+B)" elsewhere.
    u8* tipOf(UXFormatButton* b)
        {
        if (b.tip == (u8*)0 || b.tipFor != gUXCommandModifier)
            {
            u8* sid = UXFormatBar.identOf(b.command);
            u8* key = sid != (u8*)0 ? UXShortcuts.textOf(sid) : (u8*)0; // as the user's choices have it
            String* t = key != (u8*)0 ? String.withFormat("%s (%s)", b.name, key) : String.withCString(b.name);
            UXStr.drop(b.tip);
            b.tip = UXStr.keep(t.cString());
            b.tipFor = gUXCommandModifier;
            }
        return b.tip;
        }
    // One region per button (a pop-up is a control with its own tooltip), at the button.
    void toolTipRegions(Array* out)
        {
        super.toolTipRegions(out);
        i32 h = (i32)self.bounds().h;
        for (u32 i = (u32)0; i < buttons.count(); i = i + (u32)1)
            {
            UXFormatButton* b = (UXFormatButton*)buttons.get(i);
            if (b.popup == (UXPopUpButton*)0 && b.w > (i32)0 && b.name != (u8*)0)
                {
                out.add(UXToolTipRegion.make(b.x, (i32)0, b.w, h, self.tipOf(b)));
                }
            }
        }

    void attachTo(UXViewTree* t, UXRect frame)
        {
        super.attachTo(t, frame);
        gUXToolTipsUsed = true; // its buttons say what they do
        if (!ownFonts && fonts != (Array<String>*)0 && gDriver != (UXViewDriver*)0)
            {
            // the standard list was made before the platform could add its own families
            fonts = (Array<String>*)0;
            UXPopUpButton* fp = self.popupFor((i32)UX_FMT_CMD_FONT);
            if (fp != (UXPopUpButton*)0)
                {
                self.fillPopup(fp, (i32)UX_FMT_CMD_FONT);
                }
            }
        self.placePopups();
        self.refresh();
        }
    i32 groupOf(i32 cmd)
        {
        if (cmd == (i32)UX_FMT_CMD_HEADING)
            {
            return (i32)10;
            }
        if (cmd == (i32)UX_FMT_CMD_FONT || cmd == (i32)UX_FMT_CMD_SIZE)
            {
            return (i32)11;
            }
        if (cmd == (i32)UX_FMT_CMD_COLOR || cmd == (i32)UX_FMT_CMD_HIGHLIGHT)
            {
            return (i32)12;
            }
        if (cmd >= (i32)UX_FMT_CMD_ALIGN_LEFT && cmd <= (i32)UX_FMT_CMD_ALIGN_JUSTIFY)
            {
            return (i32)13;
            }
        if (cmd == (i32)UX_FMT_CMD_INDENT_LESS || cmd == (i32)UX_FMT_CMD_INDENT_MORE)
            {
            return (i32)14;
            }
        return cmd <= (i32)UX_FMT_CMD_STRIKE ? (i32)0 : (cmd <= (i32)UX_FMT_CMD_NUMBERS ? (i32)1 : (cmd == (i32)UX_FMT_CMD_LINK ? (i32)2 : (i32)3));
        }
    // The pop-up for a command (UX_FMT_CMD_HEADING to HIGHLIGHT), nil when it is not shown.
    UXPopUpButton* popupFor(i32 cmd)
        {
        UXFormatButton* b = self.buttonFor(cmd);
        return b != (UXFormatButton*)0 ? b.popup : (UXPopUpButton*)0;
        }
    UXFormatButton* buttonFor(i32 cmd)
        {
        for (u16 i = (u16)0; i < buttons.count(); i = i + (u16)1)
            {
            UXFormatButton* b = (UXFormatButton* ?)buttons.get(i);
            if (b.command == cmd)
                {
                return b;
                }
            }
        return (UXFormatButton*)0;
        }
    // Whether the button for a command is down (a toggle that is on); false when it is not shown.
    bool isOn(i32 cmd)
        {
        UXFormatButton* b = self.buttonFor(cmd);
        return b != (UXFormatButton*)0 && b.on;
        }
    bool isEnabled(i32 cmd)
        {
        UXFormatButton* b = self.buttonFor(cmd);
        return b != (UXFormatButton*)0 && b.enabled;
        }

    // ---- state: what the selection is ---------------------------------------------------------
    void refresh(void)
        {
        bool has = target != (UXTextView*)0 && !target.readOnly;
        UXTextStyle* st = target != (UXTextView*)0 ? target.selectionStyle() : new UXTextStyle();
        i32 lk = target != (UXTextView*)0 ? target.listKind() : (i32)UX_LIST_NONE;
        i32 q = target != (UXTextView*)0 ? target.quoteLevel() : (i32)0;
        bool link = target != (UXTextView*)0 && target.selectionLink() != (String*)0;
        i32 ind = target != (UXTextView*)0 ? target.indentLevel() : (i32)0;
        i32 hd = target != (UXTextView*)0 ? target.headingLevel() : (i32)0;
        i32 al = target != (UXTextView*)0 ? target.alignmentOfSelection() : (i32)UX_ALIGN_LEFT;
        refreshing = true;
        for (u16 i = (u16)0; i < buttons.count(); i = i + (u16)1)
            {
            UXFormatButton* b = (UXFormatButton* ?)buttons.get(i);
            b.enabled = has;
            if (b.popup != (UXPopUpButton*)0)
                {
                self.showValue(b, st, hd);
                if (b.popup.owner != (UXViewTree*)0) // (enabled is the tree's: none until it is in one)
                    {
                    b.popup.setEnabled(has);
                    b.popup.setNeedsDisplay();
                    }
                }
            else if (b.command >= (i32)UX_FMT_CMD_ALIGN_LEFT && b.command <= (i32)UX_FMT_CMD_ALIGN_JUSTIFY)
                {
                i32 want = b.command == (i32)UX_FMT_CMD_ALIGN_CENTER ? (i32)UX_ALIGN_CENTER
                           : (b.command == (i32)UX_FMT_CMD_ALIGN_RIGHT ? (i32)UX_ALIGN_RIGHT
                           : (b.command == (i32)UX_FMT_CMD_ALIGN_JUSTIFY ? (i32)UX_ALIGN_JUSTIFY : (i32)UX_ALIGN_LEFT));
                b.on = al == want;
                }
            else if (b.command == (i32)UX_FMT_CMD_INDENT_LESS)
                {
                b.enabled = has && ind > (i32)0;
                }
            else if (b.command == (i32)UX_FMT_CMD_INDENT_MORE)
                {
                b.enabled = has && ind < (i32)UX_INDENT_MAX;
                }
            else if (b.command == (i32)UX_FMT_CMD_BOLD)
                {
                b.on = st.bold;
                }
            else if (b.command == (i32)UX_FMT_CMD_ITALIC)
                {
                b.on = st.italic;
                }
            else if (b.command == (i32)UX_FMT_CMD_UNDERLINE)
                {
                b.on = st.underline;
                }
            else if (b.command == (i32)UX_FMT_CMD_STRIKE)
                {
                b.on = st.strike;
                }
            else if (b.command == (i32)UX_FMT_CMD_BULLETS)
                {
                b.on = lk == (i32)UX_LIST_BULLET;
                }
            else if (b.command == (i32)UX_FMT_CMD_NUMBERS)
                {
                b.on = lk == (i32)UX_LIST_NUMBER;
                }
            else if (b.command == (i32)UX_FMT_CMD_LINK)
                {
                b.on = link;
                }
            else if (b.command == (i32)UX_FMT_CMD_QUOTE_LESS)
                {
                b.enabled = has && q > (i32)0;
                }
            else if (b.command == (i32)UX_FMT_CMD_QUOTE_MORE)
                {
                b.enabled = has && q < (i32)UX_QUOTE_MAX;
                }
            }
        refreshing = false;
        self.setNeedsDisplay();
        }
    // A pop-up shows the selection's value: an item added for one it does not list (a size, a family
    // or a colour the text came with).
    void showValue(UXFormatButton* b, UXTextStyle* st, i32 hd)
        {
        UXPopUpButton* pu = b.popup;
        if (b.command == (i32)UX_FMT_CMD_HEADING)
            {
            pu.selectByTag(hd);
            }
        else if (b.command == (i32)UX_FMT_CMD_SIZE)
            {
            i32 z = (i32)st.size;
            if (UXFormatBar.tagIndex(pu, z) < (i32)0)
                {
                UXFormatBar.addNumber(pu, z);
                }
            pu.selectByTag(z);
            }
        else if (b.command == (i32)UX_FMT_CMD_FONT)
            {
            if (st.font == (String*)0)
                {
                pu.selectItem((i32)0);
                return;
                }
            Array<String>* fs = self.fontFamilies();
            i32 k = UXFormatBar.indexIn(fs, st.font);
            if (k < (i32)0)
                {
                fs.add(st.font);
                k = (i32)fs.count() - (i32)1;
                pu.addItem(st.font.cString(), k + (i32)1);
                }
            pu.selectByTag(k + (i32)1);
            }
        else
            {
            i32 v = b.command == (i32)UX_FMT_CMD_COLOR ? st.color : st.background;
            if (UXFormatBar.tagIndex(pu, v) < (i32)0)
                {
                UXFormatBar.addColour(pu, v);
                }
            pu.selectByTag(v);
            }
        }
    static i32 tagIndex(UXPopUpButton* pu, i32 tag)
        {
        for (i32 i = (i32)0; i < pu.count(); i = i + (i32)1)
            {
            if (pu.tagAt(i) == tag)
                {
                return i;
                }
            }
        return (i32)-1;
        }

    // ---- acting ------------------------------------------------------------------------------
    // What a button does; the app may call it too (a menu item doing the same as a button).
    void perform(i32 cmd)
        {
        if (target == (UXTextView*)0 || target.readOnly)
            {
            return;
            }
        if (cmd == (i32)UX_FMT_CMD_BOLD)
            {
            target.toggleBold();
            }
        else if (cmd == (i32)UX_FMT_CMD_ITALIC)
            {
            target.toggleItalic();
            }
        else if (cmd == (i32)UX_FMT_CMD_UNDERLINE)
            {
            target.toggleUnderline();
            }
        else if (cmd == (i32)UX_FMT_CMD_STRIKE)
            {
            target.toggleStrikethrough();
            }
        else if (cmd == (i32)UX_FMT_CMD_BULLETS)
            {
            target.toggleList((i32)UX_LIST_BULLET);
            }
        else if (cmd == (i32)UX_FMT_CMD_NUMBERS)
            {
            target.toggleList((i32)UX_LIST_NUMBER);
            }
        else if (cmd == (i32)UX_FMT_CMD_QUOTE_LESS)
            {
            target.decreaseQuoteLevel();
            }
        else if (cmd == (i32)UX_FMT_CMD_QUOTE_MORE)
            {
            target.increaseQuoteLevel();
            }
        else if (cmd == (i32)UX_FMT_CMD_ALIGN_LEFT)
            {
            target.setAlignment((i32)UX_ALIGN_LEFT);
            }
        else if (cmd == (i32)UX_FMT_CMD_ALIGN_CENTER)
            {
            target.setAlignment((i32)UX_ALIGN_CENTER);
            }
        else if (cmd == (i32)UX_FMT_CMD_ALIGN_RIGHT)
            {
            target.setAlignment((i32)UX_ALIGN_RIGHT);
            }
        else if (cmd == (i32)UX_FMT_CMD_ALIGN_JUSTIFY)
            {
            target.setAlignment((i32)UX_ALIGN_JUSTIFY);
            }
        else if (cmd == (i32)UX_FMT_CMD_INDENT_LESS)
            {
            target.outdent();
            }
        else if (cmd == (i32)UX_FMT_CMD_INDENT_MORE)
            {
            target.indent();
            }
        else if (cmd == (i32)UX_FMT_CMD_LINK)
            {
            if (delegate != (UXFormatBarDelegate*)0)
                {
                callback f void(UXFormatBar * bar, String * current, callback done void(String * url)) = &delegate.formatBarWantsLink;
                if (f)
                    {
                    f(self, target.selectionLink(), &self.linkChosen);
                    }
                }
            return;
            }
        self.refresh();
        }
    // ---- the pop-ups' choices (also the app's, for a menu doing the same) ------------------------
    // A heading level (0 body text, 1-3) for the paragraphs the selection touches.
    void chooseHeading(i32 level)
        {
        if (target != (UXTextView*)0 && !target.readOnly)
            {
            target.setHeading(level);
            }
        self.refresh();
        }
    // A font family over the selection; nil the text view's own.
    void chooseFont(String* family)
        {
        if (target != (UXTextView*)0 && !target.readOnly)
            {
            target.setFontFamily(family);
            }
        self.refresh();
        }
    // A size over the selection; 0 the default.
    void chooseSize(i32 size)
        {
        if (target != (UXTextView*)0 && !target.readOnly)
            {
            target.setFontSize(size);
            }
        self.refresh();
        }
    // A text colour (0xRRGGBB, -1 the view's ink) and a highlight (-1 none) over the selection.
    void chooseColor(i32 rgb)
        {
        if (target != (UXTextView*)0 && !target.readOnly)
            {
            target.setColor(rgb);
            }
        self.refresh();
        }
    void chooseHighlight(i32 rgb)
        {
        if (target != (UXTextView*)0 && !target.readOnly)
            {
            target.setHighlight(rgb);
            }
        self.refresh();
        }
    // A pop-up's choice: what its item stands for, then the keyboard back to the text view.
    void popupChose(UXControl* sender)
        {
        if (refreshing)
            {
            return;
            }
        UXPopUpButton* pu = (UXPopUpButton* ?)sender;
        if (pu == (UXPopUpButton*)0)
            {
            return;
            }
        i32 tag = pu.selectedTag();
        if (pu == self.popupFor((i32)UX_FMT_CMD_HEADING))
            {
            self.chooseHeading(tag);
            }
        else if (pu == self.popupFor((i32)UX_FMT_CMD_FONT))
            {
            Array<String>* fs = self.fontFamilies();
            self.chooseFont(tag > (i32)0 && tag <= (i32)fs.count() ? (String* ?)fs.get((u16)(tag - (i32)1)) : (String*)0);
            }
        else if (pu == self.popupFor((i32)UX_FMT_CMD_SIZE))
            {
            self.chooseSize(tag);
            }
        else if (pu == self.popupFor((i32)UX_FMT_CMD_COLOR))
            {
            self.chooseColor(tag);
            }
        else if (pu == self.popupFor((i32)UX_FMT_CMD_HIGHLIGHT))
            {
            self.chooseHighlight(tag);
            }
        if (target != (UXTextView*)0)
            {
            target.focus();
            }
        }
    void linkChosen(String* url)
        {
        if (target != (UXTextView*)0)
            {
            target.setLink(url);
            }
        self.refresh();
        }
    i32 buttonAt(i32 lx)
        {
        for (u16 i = (u16)0; i < buttons.count(); i = i + (u16)1)
            {
            UXFormatButton* b = (UXFormatButton* ?)buttons.get(i);
            if (b.popup == (UXPopUpButton*)0 && lx >= b.x && lx < b.x + b.w)
                {
                return (i32)i;
                }
            }
        return (i32)-1;
        }
    void mouseDown(UXEvent* e)
        {
        UXRect abs = self.absoluteFrame();
        i32 i = self.buttonAt((i32)e.x - (i32)abs.x);
        if (i < (i32)0)
            {
            return;
            }
        UXFormatButton* b = (UXFormatButton* ?)buttons.get((u16)i);
        if (!b.enabled)
            {
            return;
            }
        pressed = i;
        self.setNeedsDisplay();
        // On the desktops the driver follows the press modally: the release reaches mouseUp only through
        // trackMouse (on the touch backends it arrives as an event, and this returns at once).
        self.trackMouse(e);
        }
    void mouseUp(UXEvent* e)
        {
        i32 was = pressed;
        pressed = (i32)-1;
        self.setNeedsDisplay();
        if (was < (i32)0)
            {
            return;
            }
        UXRect abs = self.absoluteFrame();
        if (self.buttonAt((i32)e.x - (i32)abs.x) != was)
            {
            return; // released elsewhere: nothing
            }
        self.perform(((UXFormatButton* ?)buttons.get((u16)was)).command);
        }
    // The button under the pointer is lit, as a toolbar's is.
    void mouseMoved(UXEvent* e)
        {
        UXRect abs = self.absoluteFrame();
        i32 i = self.buttonAt((i32)e.x - (i32)abs.x);
        if (i >= (i32)0 && !((UXFormatButton* ?)buttons.get((u16)i)).enabled)
            {
            i = (i32)-1;
            }
        if (i != hovered)
            {
            hovered = i;
            self.setNeedsDisplay();
            }
        }
    void mouseExited(UXEvent* e)
        {
        if (hovered != (i32)-1)
            {
            hovered = (i32)-1;
            self.setNeedsDisplay();
            }
        }

    // ---- drawing -----------------------------------------------------------------------------
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        UXRect b = self.bounds();
        UXBarButton.drawBand(g, b);
        for (u16 i = (u16)0; i < buttons.count(); i = i + (u16)1)
            {
            UXFormatButton* fb = (UXFormatButton* ?)buttons.get(i);
            UXBarButton.drawFace(g, fb.x, fb.w, (i32)b.h, fb.popup == (UXPopUpButton*)0 && fb.on, fb.popup == (UXPopUpButton*)0 && (i32)i == pressed,
                                 fb.popup == (UXPopUpButton*)0 && (i32)i == hovered);
            // a hairline after the last button of each group
            UXFormatButton* next = i + (u16)1 < buttons.count() ? (UXFormatButton* ?)buttons.get(i + (u16)1) : (UXFormatButton*)0;
            if (next != (UXFormatButton*)0 && self.groupOf(next.command) != self.groupOf(fb.command))
                {
                i32 lx = fb.x + fb.w + (i32)UX_FMT_GAP / (i32)2;
                UXBarButton.drawDivider(g, lx, (i32)b.h);
                }
            i32 c = UXBarButton.inkColor(fb.enabled);
            if (fb.popup != (UXPopUpButton*)0)
                {
                continue; // the platform draws it
                }
            if (fb.command >= (i32)UX_FMT_CMD_ALIGN_LEFT && fb.command <= (i32)UX_FMT_CMD_INDENT_MORE)
                {
                self.drawLines(g, fb, (i32)b.h, c);
                continue;
                }
            i32 size = (i32)13;
            bool bold = fb.command == (i32)UX_FMT_CMD_BOLD;
            bool italic = fb.command == (i32)UX_FMT_CMD_ITALIC;
            i32 tw = gDriver != (UXViewDriver*)0 ? gDriver.textWidthStyled(fb.glyph, (u8*)"", size, bold, italic) : (i32)8;
            i32 tx = fb.x + (fb.w - tw) / (i32)2;
            i32 ty = ((i32)b.h - size) / (i32)2 - (i32)1;
            g.drawTextFontRGBA(fb.glyph, (i16)tx, (i16)ty, (u8*)"", size, bold ? (i32)UXWEIGHT_BOLD : (i32)UXWEIGHT_NORMAL, italic,
                               (c >> (i32)16) & (i32)255, (c >> (i32)8) & (i32)255, c & (i32)255, (i32)255);
            if (fb.command == (i32)UX_FMT_CMD_UNDERLINE || fb.command == (i32)UX_FMT_CMD_STRIKE)
                {
                i32 ly = fb.command == (i32)UX_FMT_CMD_UNDERLINE ? ty + size + (i32)1 : ty + size / (i32)2 + (i32)1;
                g.fillRectRGB(UXGeom.make((i16)tx, (i16)ly, (i16)tw, (i16)1), (c >> (i32)16) & (i32)255, (c >> (i32)8) & (i32)255, c & (i32)255);
                }
            }
        }

    // An alignment or indent button's picture: four lines of text, set as it sets them; an indent's with
    // a small arrow out or in.
    void drawLines(UXGraphics* g, UXFormatButton* fb, i32 h, i32 c)
        {
        i32 r = (c >> (i32)16) & (i32)255;
        i32 gg = (c >> (i32)8) & (i32)255;
        i32 bl = c & (i32)255;
        i32 x0 = fb.x + (fb.w - (i32)14) / (i32)2;
        i32 y0 = (h - (i32)13) / (i32)2;
        bool indent = fb.command == (i32)UX_FMT_CMD_INDENT_LESS || fb.command == (i32)UX_FMT_CMD_INDENT_MORE;
        for (i32 k = (i32)0; k < (i32)4; k = k + (i32)1)
            {
            bool full = k % (i32)2 == (i32)0 || fb.command == (i32)UX_FMT_CMD_ALIGN_JUSTIFY;
            i32 w = full ? (i32)14 : (i32)9;
            i32 x = x0;
            if (indent)
                {
                w = k == (i32)0 || k == (i32)3 ? (i32)14 : (i32)8;
                x = k == (i32)0 || k == (i32)3 ? x0 : x0 + (i32)6;
                }
            else if (fb.command == (i32)UX_FMT_CMD_ALIGN_CENTER)
                {
                x = x0 + ((i32)14 - w) / (i32)2;
                }
            else if (fb.command == (i32)UX_FMT_CMD_ALIGN_RIGHT)
                {
                x = x0 + (i32)14 - w;
                }
            g.fillRectRGB(UXGeom.make((i16)x, (i16)(y0 + k * (i32)4), (i16)w, (i16)2), r, gg, bl);
            }
        if (indent)
            {
            // the arrow beside the short lines: pointing right to indent, left to outdent
            bool more = fb.command == (i32)UX_FMT_CMD_INDENT_MORE;
            for (i32 k = (i32)0; k < (i32)3; k = k + (i32)1)
                {
                i32 ax = more ? x0 + k : x0 + (i32)2 - k;
                g.fillRectRGB(UXGeom.make((i16)ax, (i16)(y0 + (i32)4 + k), (i16)1, (i16)(((i32)3 - k) * (i32)2 - (i32)1)), r, gg, bl);
                }
            }
        }

    // ---- for a screen reader -----------------------------------------------------------------
    void accessibilityItems(Array* out)
        {
        UXRect a = self.absoluteFrame();
        for (u16 i = (u16)0; i < buttons.count(); i = i + (u16)1)
            {
            UXFormatButton* fb = (UXFormatButton* ?)buttons.get(i);
            if (fb.popup != (UXPopUpButton*)0)
                {
                continue; // a native pop-up, its own element
                }
            UXAccItem* it = UXAccItem.make((i32)UX_ROLE_BUTTON, fb.name, (i32)a.x + fb.x, (i32)a.y, fb.w, (i32)a.h);
            if (fb.toggle)
                {
                it.value = fb.on ? (u8*)"on" : (u8*)"off";
                }
            out.add(it);
            }
        }
    }
