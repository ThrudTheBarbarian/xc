// UXFindBar.xc — the standard find bar: a search field, the count ("3 of 12"), previous and next,
// match case, and Done, driving any UXFindable view (UXTextView, UXDocView, UXHTMLView).  The app
// places it, usually above the content, and shows or hides it; UXFindBar.addFindItems gives an Edit
// menu the standard Find, Find Next and Find Previous.
//
//     UXFindBar* bar = new UXFindBar();
//     bar.attachTo((UXFindable*)messageView);
//     content.addSubview(bar, UXGeom.make((i16)0, (i16)0, (i16)w, (i16)UX_BAR_HEIGHT));
//     bar.setHidden(true);
//     UXFindBar.addFindItems(editMenu, bar);       // Command-F shows it, Command-G and Shift-Command-G step
//
// Typing finds as it goes; Return (or Command-G, F3 elsewhere) goes to the next match, Shift-Return
// (Shift-Command-G, Shift-F3) to the previous, Escape (or Done) hides the bar and clears the find.
// The buttons are drawn in the look of UXFormatBar's (UXBarButton).
#import "UXView.xc"
#import "UXControl.xc"
#import "UXMenu.xc"
#import "UXEvent.xc"
#import "UXBarButton.xc"
#import "UXFind.xc"
#import "UXApplication.xc" // the window the field takes the keyboard in

#define UX_FIND_PREV 0
#define UX_FIND_NEXT 1
#define UX_FIND_CASE 2
#define UX_FIND_DONE 3

class UXFindBar : UXView
    {
    weak : UXFindable* target;
    UXTextField* field;
    bool matchCase;
    i32 pressed; // the button held (UX_FIND_*), -1 none
    i32 hover;   // the button under the pointer, -1 none
    i32 found;   // the matches of the last find
    i32 at;      // the current one, 1-based (0: none)
    callback onDone void(UXFindBar* bar); // the bar hidden by Escape or Done (focus back to the content, say)

    void init(void)
        {
        super.init();
        target = (UXFindable*)0;
        matchCase = false;
        pressed = (i32)-1;
        hover = (i32)-1;
        found = (i32)0;
        at = (i32)0;
        onDone = (callback void(UXFindBar * bar))0;
        field = new UXTextField();
        field.setPlaceholder((u8*)"Find");
        field.onChange = &self.typed;
        field.onKey = &self.fieldKeyed;
        }

    // The view the bar finds in.
    void attachTo(UXFindable* f)
        {
        if (target != (UXFindable*)0 && target != f)
            {
            target.clearFind();
            }
        target = f;
        found = (i32)0;
        at = (i32)0;
        self.setNeedsDisplay();
        }
    void attachTo(UXViewTree* t, UXRect frame)
        {
        super.attachTo(t, frame);
        self.placeField();
        }

    // ---- layout ---------------------------------------------------------------------------------
    // Right to left: Done 52, match case 30, next 28, previous 28, the count 72; the field takes the rest.
    static i32 doneW(void) { return (i32)52; }
    static i32 caseW(void) { return (i32)30; }
    static i32 stepW(void) { return (i32)28; }
    static i32 countW(void) { return (i32)72; }
    i32 buttonsLeft(void)
        {
        return (i32)self.bounds().w - UXFindBar.doneW() - UXFindBar.caseW() - UXFindBar.stepW() * (i32)2;
        }
    // Button i's left edge and width.
    i32 buttonX(i32 i)
        {
        i32 x = self.buttonsLeft();
        if (i == (i32)UX_FIND_PREV) { return x; }
        x = x + UXFindBar.stepW();
        if (i == (i32)UX_FIND_NEXT) { return x; }
        x = x + UXFindBar.stepW();
        if (i == (i32)UX_FIND_CASE) { return x; }
        return x + UXFindBar.caseW();
        }
    i32 buttonW(i32 i)
        {
        return i == (i32)UX_FIND_DONE ? UXFindBar.doneW() : (i == (i32)UX_FIND_CASE ? UXFindBar.caseW() : UXFindBar.stepW());
        }
    i32 buttonAt(i32 x)
        {
        for (i32 i = (i32)0; i < (i32)4; i = i + (i32)1)
            {
            i32 bx = self.buttonX(i);
            if (x >= bx && x < bx + self.buttonW(i))
                {
                return i;
                }
            }
        return (i32)-1;
        }
    void placeField(void)
        {
        if (owner == (UXViewTree*)0)
            {
            return;
            }
        UXRect b = self.bounds();
        i32 fw = self.buttonsLeft() - UXFindBar.countW() - (i32)8;
        fw = fw < (i32)60 ? (i32)60 : fw;
        UXRect r = UXGeom.make((i16)4, (i16)2, (i16)fw, (i16)((i32)b.h - (i32)4));
        if (field.superview == (UXView*)0)
            {
            self.addSubview(field, r);
            field.setAutoresizeMask((i32)(UX_ANCHOR_LEFT | UX_ANCHOR_TOP | UX_FLEX_WIDTH));
            }
        else
            {
            field.setFrame(r);
            }
        }

    // ---- finding ----------------------------------------------------------------------------------
    // The field's text found again (as the user types), from where the view's selection is.
    void typed(UXTextField* f)
        {
        self.findNow(true);
        }
    void findNow(bool forward)
        {
        if (target == (UXFindable*)0)
            {
            return;
            }
        u8* t = field.text();
        found = target.find(t, forward, matchCase);
        at = target.currentMatch();
        self.setNeedsDisplay();
        }
    // The next match (Return, Command-G); a find first if none has run for the field's text.
    void next(void)
        {
        self.stepFind(true);
        }
    void previous(void)
        {
        self.stepFind(false);
        }
    void stepFind(bool forward)
        {
        if (target == (UXFindable*)0)
            {
            return;
            }
        if (target.matchCount() == (i32)0)
            {
            self.findNow(forward);
            return;
            }
        at = forward ? target.findNext() : target.findPrevious();
        found = target.matchCount();
        self.setNeedsDisplay();
        }
    void setMatchCase(bool on)
        {
        matchCase = on;
        self.findNow(true);
        }
    // The bar shown with the keyboard in its field (Command-F); its text selected so typing replaces it.
    void show(void)
        {
        self.setHidden(false);
        if (owner == (UXViewTree*)0 || owner.winHandle == (i32)0 || gApp == (UXApplication*)0)
            {
            return;
            }
        UXWindow* w = gApp.windowWithHandle(owner.winHandle);
        if (w != (UXWindow*)0)
            {
            w.makeFirstResponder((UXResponder*)field);
            field.setSelection((i32)0, (i32)$7FFFFFFF);
            }
        }
    // Hidden, the find cleared (Escape, Done).
    void done(void)
        {
        if (target != (UXFindable*)0)
            {
            target.clearFind();
            }
        found = (i32)0;
        at = (i32)0;
        self.setHidden(true);
        if (onDone)
            {
            onDone(self);
            }
        }
    // "3 of 12", "No matches", or nothing before a find.
    String* countText(void)
        {
        u8* t = field.text();
        if (t == (u8*)0 || t[0] == (u8)0)
            {
            return String.withCString((u8*)"");
            }
        if (found == (i32)0)
            {
            return String.withCString((u8*)"No matches");
            }
        return String.withFormat("%d of %d", at, found);
        }
    bool fieldKeyed(UXTextField* f, i32 key)
        {
        if (key == (i32)UX_FIELD_KEY_RETURN)
            {
            if ((gUXModifiers & (u16)UX_MOD_SHIFT) != (u16)0)
                {
                self.previous();
                }
            else
                {
                self.next();
                }
            return true;
            }
        if (key == (i32)UX_FIELD_KEY_ESCAPE)
            {
            self.done();
            return true;
            }
        return false;
        }

    // ---- an Edit menu's items ---------------------------------------------------------------------
    // Find... (Command-F) shows the bar, Find Next (Command-G; F3 elsewhere) and Find Previous
    // (Shift-Command-G; Shift-F3) step.  The items are added to menu in that order.
    static void addFindItems(UXMenu* menu, UXFindBar* bar)
        {
        menu.addItem((u8*)"Find…", &bar.menuFind).setIdent((u8*)"edit.find").setShortcutMods((u16)'F', (i32)UX_MOD_COMMAND);
        menu.addItem((u8*)"Find Next", &bar.menuNext).setIdent((u8*)"edit.findNext").setShortcutMods((u16)'G', (i32)UX_MOD_COMMAND).setShortcutElsewhere((u16)UX_KEY_F3, (i32)0);
        menu.addItem((u8*)"Find Previous", &bar.menuPrevious)
            .setIdent((u8*)"edit.findPrevious")
            .setShortcutMods((u16)'G', (i32)(UX_MOD_COMMAND | UX_MOD_SHIFT))
            .setShortcutElsewhere((u16)UX_KEY_F3, (i32)UX_MOD_SHIFT);
        }
    void menuFind(UXMenuItem* mi)
        {
        self.show();
        }
    void menuNext(UXMenuItem* mi)
        {
        self.next();
        }
    void menuPrevious(UXMenuItem* mi)
        {
        self.previous();
        }

    // ---- the buttons ------------------------------------------------------------------------------
    void perform(i32 b)
        {
        if (b == (i32)UX_FIND_PREV)
            {
            self.previous();
            }
        else if (b == (i32)UX_FIND_NEXT)
            {
            self.next();
            }
        else if (b == (i32)UX_FIND_CASE)
            {
            self.setMatchCase(!matchCase);
            }
        else if (b == (i32)UX_FIND_DONE)
            {
            self.done();
            }
        }
    void mouseDown(UXEvent* e)
        {
        UXRect abs = self.absoluteFrame();
        i32 i = self.buttonAt((i32)e.x - (i32)abs.x);
        if (i < (i32)0)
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
        if (self.buttonAt((i32)e.x - (i32)abs.x) == was)
            {
            self.perform(was);
            }
        }
    void mouseMoved(UXEvent* e)
        {
        UXRect abs = self.absoluteFrame();
        i32 i = self.buttonAt((i32)e.x - (i32)abs.x);
        if (i != hover)
            {
            hover = i;
            self.setNeedsDisplay();
            }
        }
    void mouseExited(UXEvent* e)
        {
        if (hover >= (i32)0)
            {
            hover = (i32)-1;
            self.setNeedsDisplay();
            }
        }
    static i32 textW(u8* t, i32 size)
        {
        if (gDriver != (UXViewDriver*)0)
            {
            return gDriver.textWidthStyled(t, (u8*)"", size, false, false);
            }
        i32 n = (i32)0;
        while (t[n] != (u8)0)
            {
            n = n + (i32)1;
            }
        return n * size / (i32)2;
        }
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        UXRect b = self.bounds();
        i32 h = (i32)b.h;
        UXBarButton.drawBand(g, b);
        // the count, right-aligned before the buttons
        String* ct = self.countText();
        i32 ink = UXBarButton.inkColor(true);
        i32 cx = self.buttonsLeft() - (i32)6 - UXFindBar.textW(ct.cString(), (i32)12);
        g.drawTextFontRGBA(ct.cString(), (i16)cx, (i16)((h - (i32)12) / (i32)2 - (i32)1), (u8*)"", (i32)12, (i32)UXWEIGHT_NORMAL, false,
                           (ink >> (i32)16) & (i32)255, (ink >> (i32)8) & (i32)255, ink & (i32)255, (i32)255);
        for (i32 i = (i32)0; i < (i32)4; i = i + (i32)1)
            {
            i32 x = self.buttonX(i);
            i32 w = self.buttonW(i);
            UXBarButton.drawFace(g, x, w, h, i == (i32)UX_FIND_CASE && matchCase, i == pressed, i == hover);
            u8* lab = i == (i32)UX_FIND_PREV ? (u8*)"‹" : (i == (i32)UX_FIND_NEXT ? (u8*)"›" : (i == (i32)UX_FIND_CASE ? (u8*)"Aa" : (u8*)"Done"));
            i32 tw = UXFindBar.textW(lab, (i32)13);
            g.drawTextFontRGBA(lab, (i16)(x + (w - tw) / (i32)2), (i16)((h - (i32)13) / (i32)2 - (i32)1), (u8*)"", (i32)13, (i32)UXWEIGHT_NORMAL, false,
                               (ink >> (i32)16) & (i32)255, (ink >> (i32)8) & (i32)255, ink & (i32)255, (i32)255);
            }
        }
    }
