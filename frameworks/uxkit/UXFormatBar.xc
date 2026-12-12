// UXFormatBar.xc — a bar of formatting buttons for rich text: bold, italic, underline, strikethrough,
// a bulleted and a numbered list, a link, and the block-quote depth one level out and one level in.
//
//     UXFormatBar* bar = new UXFormatBar();
//     content.addSubview(bar, UXGeom.make((i16)8, (i16)8, (i16)bar.preferredWidth(), (i16)UX_FMT_HEIGHT));
//     bar.setTarget(textView);          // or bar.setDocument(docView): the block the user is in
//     bar.delegate = (UXFormatBarDelegate*)self;   // asked for a link's address
//
// The app picks the buttons (setButtons, UX_FMT_*).  Each acts on its text view's selection (the
// paragraphs it touches, for lists and quotes) and shows what the selection is: Bold is down while
// the selection is bold, and so on, following the selection as it moves.  The bar is drawn by UXKit,
// the same on every backend; it never takes the keyboard, so pressing a button leaves the text view's
// selection where it was.  Command-B, -I and -U (Control off Apple's platforms) work in the text view
// itself, with or without a bar.  For a screen reader each button is an element with its name, and
// the toggles say whether they are on.
#import "UXView.xc"
#import "UXTextView.xc"
#import "UXDocView.xc"
#import "UXGraphics.xc"
#import "UXString.xc"
#import "UXDesignable.xc"

#define UX_FMT_BOLD 1
#define UX_FMT_ITALIC 2
#define UX_FMT_UNDERLINE 4
#define UX_FMT_STRIKE 8
#define UX_FMT_BULLETS 16
#define UX_FMT_NUMBERS 32
#define UX_FMT_LINK 64
#define UX_FMT_QUOTE 128 // two buttons: one level out, one level in
#define UX_FMT_ALL 255

#define UX_FMT_HEIGHT 26
#define UX_FMT_BUTTON 28 // a button's width
#define UX_FMT_GAP 8     // between groups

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
    }

class UXFormatBar : UXView<UXDesignable>
    {
    weak : UXTextView* target;
    weak : UXFormatBarDelegate* delegate;
    weak : UXDocView* document;
    i32 shown;
    Array<UXFormatButton>* buttons;
    i32 pressed; // the button under a press, or -1
    void init(void)
        {
        super.init();
        shown = (i32)UX_FMT_ALL;
        pressed = (i32)-1;
        buttons = new Array();
        self.build();
        }

    // ---- what it shows and acts on ------------------------------------------------------------
    // The buttons, as UX_FMT_* bits; UX_FMT_ALL by default.
    void setButtons(i32 mask)
        {
        shown = mask;
        self.build();
        self.refresh();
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
    // ("bold italic underline strike bullets numbers link quote", in any order, or "all").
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
            }
        return mask;
        }

    // ---- the buttons -------------------------------------------------------------------------
    void build(void)
        {
        buttons = new Array();
        i32 x = (i32)0;
        i32 group = (i32)0;
        x = self.add(x, group, (i32)UX_FMT_BOLD, (i32)UX_FMT_CMD_BOLD, (u8*)"B", (u8*)"Bold", true);
        x = self.add(x, group, (i32)UX_FMT_ITALIC, (i32)UX_FMT_CMD_ITALIC, (u8*)"I", (u8*)"Italic", true);
        x = self.add(x, group, (i32)UX_FMT_UNDERLINE, (i32)UX_FMT_CMD_UNDERLINE, (u8*)"U", (u8*)"Underline", true);
        x = self.add(x, group, (i32)UX_FMT_STRIKE, (i32)UX_FMT_CMD_STRIKE, (u8*)"S", (u8*)"Strikethrough", true);
        group = (i32)1;
        x = self.add(x, group, (i32)UX_FMT_BULLETS, (i32)UX_FMT_CMD_BULLETS, UXTextStyle.marker((i32)UX_LIST_BULLET, (i32)1).cString(), (u8*)"Bulleted list", true);
        x = self.add(x, group, (i32)UX_FMT_NUMBERS, (i32)UX_FMT_CMD_NUMBERS, (u8*)"1.", (u8*)"Numbered list", true);
        group = (i32)2;
        x = self.add(x, group, (i32)UX_FMT_LINK, (i32)UX_FMT_CMD_LINK, (u8*)"Link", (u8*)"Link", true);
        group = (i32)3;
        x = self.add(x, group, (i32)UX_FMT_QUOTE, (i32)UX_FMT_CMD_QUOTE_LESS, (u8*)"<", (u8*)"Decrease quote level", false);
        x = self.add(x, group, (i32)UX_FMT_QUOTE, (i32)UX_FMT_CMD_QUOTE_MORE, (u8*)">", (u8*)"Increase quote level", false);
        self.setNeedsDisplay();
        }
    // One button, if the app shows it: its x after the gap that starts its group.
    i32 add(i32 x, i32 group, i32 bit, i32 cmd, u8* glyph, u8* name, bool toggle)
        {
        if ((shown & bit) == (i32)0)
            {
            return x;
            }
        UXFormatButton* last = buttons.count() > (u16)0 ? (UXFormatButton* ?)buttons.get((u16)(buttons.count() - (u16)1)) : (UXFormatButton*)0;
        i32 at = x;
        if (last != (UXFormatButton*)0 && self.groupOf(last.command) != group)
            {
            at = at + (i32)UX_FMT_GAP;
            }
        UXFormatButton* b = new UXFormatButton();
        b.command = cmd;
        b.glyph = UXStr.keep(glyph);
        b.name = name;
        b.toggle = toggle;
        b.x = at;
        b.w = cmd == (i32)UX_FMT_CMD_LINK ? (i32)UX_FMT_BUTTON + (i32)16 : (i32)UX_FMT_BUTTON;
        b.enabled = true;
        buttons.add(b);
        return at + b.w;
        }
    i32 groupOf(i32 cmd)
        {
        return cmd <= (i32)UX_FMT_CMD_STRIKE ? (i32)0 : (cmd <= (i32)UX_FMT_CMD_NUMBERS ? (i32)1 : (cmd == (i32)UX_FMT_CMD_LINK ? (i32)2 : (i32)3));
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
        for (u16 i = (u16)0; i < buttons.count(); i = i + (u16)1)
            {
            UXFormatButton* b = (UXFormatButton* ?)buttons.get(i);
            b.enabled = has;
            if (b.command == (i32)UX_FMT_CMD_BOLD)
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
        self.setNeedsDisplay();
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
            if (lx >= b.x && lx < b.x + b.w)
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

    // ---- drawing -----------------------------------------------------------------------------
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        bool dark = uxIsDarkAppearance();
        i32 bg = dark ? (i32)0x2A2A2C : (i32)0xF2F2F4;
        i32 down = dark ? (i32)0x4A4A50 : (i32)0xD4D6DC;
        i32 line = dark ? (i32)0x48484C : (i32)0xC8C8CE;
        i32 ink = dark ? (i32)0xF0F0F2 : (i32)0x1C1C1E;
        i32 dim = dark ? (i32)0x707074 : (i32)0xA8A8AE;
        UXRect b = self.bounds();
        g.fillRectRGB(b, (bg >> (i32)16) & (i32)255, (bg >> (i32)8) & (i32)255, bg & (i32)255);
        for (u16 i = (u16)0; i < buttons.count(); i = i + (u16)1)
            {
            UXFormatButton* fb = (UXFormatButton* ?)buttons.get(i);
            UXRect r = UXGeom.make((i16)(fb.x + (i32)1), (i16)2, (i16)(fb.w - (i32)2), (i16)((i32)b.h - (i32)4));
            if (fb.on || (i32)i == pressed)
                {
                g.fillRectRGB(r, (down >> (i32)16) & (i32)255, (down >> (i32)8) & (i32)255, down & (i32)255);
                }
            // a hairline after the last button of each group
            UXFormatButton* next = i + (u16)1 < buttons.count() ? (UXFormatButton* ?)buttons.get(i + (u16)1) : (UXFormatButton*)0;
            if (next != (UXFormatButton*)0 && self.groupOf(next.command) != self.groupOf(fb.command))
                {
                i32 lx = fb.x + fb.w + (i32)UX_FMT_GAP / (i32)2;
                g.fillRectRGB(UXGeom.make((i16)lx, (i16)4, (i16)1, (i16)((i32)b.h - (i32)8)), (line >> (i32)16) & (i32)255,
                              (line >> (i32)8) & (i32)255, line & (i32)255);
                }
            i32 c = fb.enabled ? ink : dim;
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

    // ---- for a screen reader -----------------------------------------------------------------
    void accessibilityItems(Array* out)
        {
        UXRect a = self.absoluteFrame();
        for (u16 i = (u16)0; i < buttons.count(); i = i + (u16)1)
            {
            UXFormatButton* fb = (UXFormatButton* ?)buttons.get(i);
            UXAccItem* it = UXAccItem.make((i32)UX_ROLE_BUTTON, fb.name, (i32)a.x + fb.x, (i32)a.y, fb.w, (i32)a.h);
            if (fb.toggle)
                {
                it.value = fb.on ? (u8*)"on" : (u8*)"off";
                }
            out.add(it);
            }
        }
    }
