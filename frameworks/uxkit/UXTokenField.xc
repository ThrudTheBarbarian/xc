// UXTokenField.xc — a field of tokens, as a mail client's To, Cc and Bcc lines are: each recipient a
// rounded chip with a remove button, then the platform's own text field for typing the next one.
// Typing a comma or semicolon, or pressing Return, turns the text into a token; completions from the
// delegate show in a list under the field while the user types, and Return takes the first one.
//
// The chips are drawn by the toolkit, wrapping onto as many lines as they need; the typing is a
// UXTextField, so it is the native text field on every backend that has one.  A token is a value (an
// address) with a label (a name) and a style (a lock for a recipient who can get encrypted mail, a
// dashed outline for a provisional one, red for one that will fail), all asked of the delegate.
#import "UXView.xc"
#import "UXControl.xc"
#import "UXGraphics.xc"
#import "UXGeometry.xc"
#import "UXPainter.xc"
#import "UXTextLayout.xc"
#import "UXEvent.xc"
#import "UXDesignable.xc" // the `outlet` field below auto-conforms to it
#import "UXMenu.xc"        // a token's context menu
#import "UXApplication.xc" // gApp: the window a chip takes the keyboard in

#define UX_TOKEN_SECURE 1      // a small lock before the label
#define UX_TOKEN_PROVISIONAL 2 // a dashed outline
#define UX_TOKEN_INVALID 4     // red
#define UX_TOKEN_STRUCK 8      // the label struck through (refused)
#define UX_TOKEN_OPEN_LOCK 16  // an open lock before the label (in the clear)
#define UX_TOKEN_HELD 32       // an envelope and a clock before the label (held, waiting)
#define UX_TOKEN_LIGHT_GREEN 64  // a traffic light before the label, green lit ("Safe" to a screen reader)
#define UX_TOKEN_LIGHT_AMBER 128 // ...amber lit ("Take care")
#define UX_TOKEN_LIGHT_RED 256   // ...red lit ("Danger"); one light at a time (red wins, then amber)
#define UX_TOKEN_LIGHTS 448      // any of the three
#define UX_TOKEN_H 22          // a chip's height
#define UX_TOKEN_LINE 26       // a line of chips
#define UX_TOKEN_TEXT 13       // the label's size
#define UX_TOKEN_X 14          // the remove button's width
#define UX_TOKEN_ROW 22        // a completion's row
#define UX_TOKEN_BADGE 10      // a badge's size


protocol UXTokenFieldDelegate
    {
    // What a token shows: a name for an address.  Without it, the value itself.
    optional u8* labelForToken(UXTokenField * f, u8* value);
    // UX_TOKEN_SECURE | _PROVISIONAL | _INVALID | _STRUCK | _OPEN_LOCK | _HELD, and one of
    // _LIGHT_GREEN / _LIGHT_AMBER / _LIGHT_RED, or 0.
    optional i32 styleForToken(UXTokenField * f, u8* value);
    // A few words after the label, smaller and dimmer ("group", "S/MIME"); 0 for none.
    optional u8* badgeForToken(UXTokenField * f, u8* value);
    // Typed text as a token's value (trimmed, completed, checked): the value, or 0 to refuse it and
    // leave the text in the field.  Without it, the text as typed.
    optional u8* valueForText(UXTokenField * f, u8* text);
    // Completions for what is typed so far (Strings), most likely first; 0 or empty for none.
    optional Array<String>* completionsFor(UXTokenField * f, u8* prefix);
    // The tokens changed: one added or removed, by the user or the app.
    optional void tokensDidChange(UXTokenField * f);
    // Token i was activated: a click or tap on its chip, or Return or Space with it selected (a
    // double-click counts once).  With this, a click selects the chip and activates it each time;
    // without it, a click selects the chip and a second click lets it go.
    optional void tokenActivated(UXTokenField * f, i32 i);
    // Token i's context menu: shown at the pointer on a secondary click (a long press on iOS and
    // Android), or for the selected token from the keyboard (the menu key, Shift-F10) or a screen
    // reader's "show menu".  The chip is selected first.  0 for none.  lastMenuToken says which token
    // an item's action is for.
    optional UXMenu* menuForToken(UXTokenField * f, i32 i);
    }

class UXTokenItem : Object
    {
    String* value;
    i32 x;
    i32 y;
    i32 w;
    }

// The chips: drawn, and hit for a press (select, or remove on the ×).
class UXTokenChips : UXView
    {
    weak : UXTokenField* field;
    i32 downX; // where a touch went down: one that wanders off is not a tap
    i32 downY;
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        if (field != (UXTokenField*)0)
            {
            field.drawChips(g);
            }
        }
    // A press: on the desktops it acts at once (the release is the driver's); on a touch backend the
    // tap acts on the release, so a long press can show the menu instead.
    void mouseDown(UXEvent* e)
        {
        if (field != (UXTokenField*)0)
            {
            UXRect a = self.absoluteFrame();
            bool touch = gDriver != (UXViewDriver*)0 && !gDriver.dragTrackingIsModal();
            downX = (i32)e.x;
            downY = (i32)e.y;
            field.pressAt((i32)e.x - (i32)a.x, (i32)e.y - (i32)a.y, !touch);
            }
        }
    void mouseDragged(UXEvent* e)
        {
        i32 dx = (i32)e.x - downX;
        i32 dy = (i32)e.y - downY;
        if (field != (UXTokenField*)0 && (dx > (i32)10 || -dx > (i32)10 || dy > (i32)10 || -dy > (i32)10))
            {
            field.pressedToken = (i32)-1; // it moved: not a tap
            }
        }
    void mouseUp(UXEvent* e)
        {
        if (field != (UXTokenField*)0)
            {
            field.releasePress();
            }
        }
    void rightMouseDown(UXEvent* e)
        {
        if (field != (UXTokenField*)0)
            {
            UXRect a = self.absoluteFrame();
            if (field.showTokenMenuAt((i32)e.x - (i32)a.x, (i32)e.y - (i32)a.y, (i32)e.x, (i32)e.y))
                {
                return;
                }
            }
        super.rightMouseDown(e);
        }
    // A long press (touch backends) shows the token's menu, where it has one.
    i32 holdDelay(void)
        {
        return field != (UXTokenField*)0 && field.hasTokenMenus() ? (i32)500 : (i32)0;
        }
    void mouseHeld(UXEvent* e)
        {
        if (field != (UXTokenField*)0)
            {
            UXRect a = self.absoluteFrame();
            field.showTokenMenuAt((i32)e.x - (i32)a.x, (i32)e.y - (i32)a.y, (i32)e.x, (i32)e.y);
            }
        }
    // The keyboard comes here while a chip is selected (it goes back to the text when none is).
    bool acceptsFirstResponder(void)
        {
        return field != (UXTokenField*)0 && field.selectedToken() >= (i32)0;
        }
    // A press on a token acts on the token (mouseDown selects it, and the keyboard comes here then);
    // a press anywhere else in the field (past the tokens, between their lines) gives the text field
    // the keyboard.
    UXView* keyFocusTargetAt(i32 x, i32 y)
        {
        if (field == (UXTokenField*)0)
            {
            return (UXView*)self;
            }
        UXRect a = self.frame();
        if (field.tokenAtPoint(x + (i32)a.x, y + (i32)a.y, (bool*)0) >= (i32)0)
            {
            return (UXView*)self;
            }
        return (UXView*)field.entry;
        }
    void keyDown(UXEvent* e)
        {
        if (field != (UXTokenField*)0 && field.chipKey(e))
            {
            return;
            }
        super.keyDown(e);
        }
    }

// The completions under the field: drawn over what is below it, a press takes one.
class UXTokenCompletions : UXView
    {
    weak : UXTokenField* field;
    Array<String>* items;
    void init(void)
        {
        super.init();
        items = new Array();
        }
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        UXRect b = self.bounds();
        bool dark = uxIsDarkAppearance();
        i32 bg = dark ? (i32)40 : (i32)255;
        i32 ln = dark ? (i32)80 : (i32)190;
        i32 ink = dark ? (i32)229 : (i32)30;
        g.fillRectRGB(b, bg, bg, bg + (dark ? (i32)2 : (i32)0));
        g.drawRectRGB(b, (i32)1, ln, ln, ln + (i32)5);
        for (u32 k = (u32)0; k < items.count(); k = k + (u32)1)
            {
            i32 y = (i32)k * (i32)UX_TOKEN_ROW;
            if (k == (u16)0)
                {
                g.fillRectRGB(UXGeom.make((i32)1, (i32)(y + (i32)1), (i32)(b.w - (i32)2), (i32)(UX_TOKEN_ROW - 1)), dark ? (i32)38 : (i32)222,
                              dark ? (i32)58 : (i32)233, dark ? (i32)92 : (i32)252);
                }
            String* s = (String* ?)items.get(k);
            g.drawTextFontRGBA(s.cString(), (i32)8, (i32)(y + (i32)4), (u8*)"", (i32)UX_TOKEN_TEXT, (i32)UXWEIGHT_NORMAL, false,
                               ink, ink, ink + (i32)5 > (i32)255 ? (i32)255 : ink + (i32)5, (i32)255);
            }
        }
    void mouseDown(UXEvent* e)
        {
        UXRect a = self.absoluteFrame();
        i32 k = ((i32)e.y - (i32)a.y) / (i32)UX_TOKEN_ROW;
        if (field != (UXTokenField*)0 && k >= (i32)0 && k < (i32)items.count())
            {
            field.chooseCompletion(k);
            }
        }
    }

class UXTokenField : UXView
    {
    Array<UXTokenItem>* tokens;
    UXTokenChips* chips;
    UXTextField* entry;
    UXTokenCompletions* list;
    weak : outlet UXTokenFieldDelegate* delegate;
    i32 selected; // the selected token, or -1
    i32 lastMenuToken;  // the token whose context menu was shown last (-1 none): for an item's action
    i32 pressedToken;   // a tap on a touch backend, acted on at the release (-1 none)
    i32 activatedToken; // the token a click activated last, and when: a double-click acts once
    i32 activatedAt;
    bool muted;   // while the field's text is set from here
    String* note; // a small label after the chips ("sent separately"), or 0
    i32 noteX;
    i32 noteY;

    void init(void)
        {
        super.init();
        tokens = new Array();
        chips = new UXTokenChips();
        chips.field = self;
        entry = new UXTextField();
        entry.setOnChange(&self.typed);
        entry.setOnSubmit(&self.submitted);
        entry.setOnEndEditing(&self.left);
        list = (UXTokenCompletions*)0;
        delegate = (UXTokenFieldDelegate*)0;
        selected = (i32)-1;
        lastMenuToken = (i32)-1;
        pressedToken = (i32)-1;
        activatedToken = (i32)-1;
        activatedAt = (i32)0;
        entry.setOnKey(&self.entryKey);
        muted = false;
        note = (String*)0;
        noteX = (i32)0;
        noteY = (i32)0;
        }
    void attachTo(UXViewTree* t, UXRect frame)
        {
        super.attachTo(t, frame);
        self.addSubview(chips, UXGeom.make((i32)0, (i32)0, frame.w, frame.h));
        self.addSubview(entry, UXGeom.make((i32)4, (i32)2, (i32)((i32)frame.w - (i32)8), (i32)UX_TOKEN_H));
        self.relayout();
        }

    // ---- the app's side --------------------------------------------------------------------
    void setDelegate(UXTokenFieldDelegate* d)
        {
        delegate = d;
        self.relayout();
        }
    void setPlaceholder(u8* s)
        {
        entry.setPlaceholder(s);
        }
    // A small, dim label after the chips: what is true of all of them (a Bcc line's "sent separately");
    // 0 takes it off.
    void setNote(u8* s)
        {
        note = s != (u8*)0 && s[0] != (u8)0 ? String.withCString(s) : (String*)0;
        self.relayout();
        }
    i32 tokenCount(void)
        {
        return (i32)tokens.count();
        }
    // A token's value (an address).
    u8* tokenAt(i32 i)
        {
        if (i < (i32)0 || i >= (i32)tokens.count())
            {
            return (u8*)0;
            }
        return ((UXTokenItem* ?)tokens.get((u32)i)).value.cString();
        }
    void addToken(u8* value)
        {
        UXTokenItem* it = new UXTokenItem();
        it.value = String.withCString(value);
        tokens.add(it);
        self.changed();
        }
    void removeTokenAt(i32 i)
        {
        if (i < (i32)0 || i >= (i32)tokens.count())
            {
            return;
            }
        tokens.removeAt((u32)i);
        if (selected == i)
            {
            selected = (i32)-1;
            }
        else if (selected > i)
            {
            selected = selected - (i32)1;
            }
        self.changed();
        }
    void removeAllTokens(void)
        {
        tokens.removeAll();
        selected = (i32)-1;
        self.changed();
        }
    // The selected token (a press on its chip), or -1.
    i32 selectedToken(void)
        {
        return selected;
        }
    // What is typed and not yet a token.
    u8* typedText(void)
        {
        return entry.text();
        }
    // Given the keyboard, the field types: the text field, or the tokens while one is selected.
    UXView* keyFocusTarget(void)
        {
        return selected >= (i32)0 ? (UXView*)chips : (UXView*)entry;
        }
    UXView* keyFocusTargetAt(i32 x, i32 y)
        {
        return self.tokenAtPoint(x, y, (bool*)0) >= (i32)0 ? (UXView*)chips : (UXView*)entry;
        }
    UXTextField* textField(void)
        {
        return entry;
        }
    // Makes the typed text a token, as a comma does; false when the delegate refused it (or it is empty).
    bool commitTyped(void)
        {
        String* t = UXTokenField.trimmed(entry.text());
        if (t.cString()[0] == (u8)0)
            {
            return false;
            }
        u8* v = t.cString();
        callback f u8*(UXTokenField * fld, u8* text) = &delegate.valueForText;
        if (f) // (nested: a callback is never an operand of && here, wasm32 misreads one, #1123)
            {
            if (delegate != (UXTokenFieldDelegate*)0)
                {
                v = f(self, t.cString());
                if (v == (u8*)0)
                    {
                    return false;
                    }
                }
            }
        self.addToken(v);
        self.clearEntry();
        return true;
        }
    // The height the chips and the text field take at the field's width (to size it to its content).
    i32 contentHeight(void)
        {
        self.relayout();
        UXRect ef = entry.frame();
        return (i32)ef.y + (i32)UX_TOKEN_H + (i32)2;
        }
    bool completionsShown(void)
        {
        return list != (UXTokenCompletions*)0 && !list.isHidden();
        }
    i32 completionCount(void)
        {
        return self.completionsShown() ? (i32)list.items.count() : (i32)0;
        }
    u8* completionAt(i32 k)
        {
        if (k < (i32)0 || k >= self.completionCount())
            {
            return (u8*)0;
            }
        return ((String* ?)list.items.get((u32)k)).cString();
        }

    // ---- typing ----------------------------------------------------------------------------
    void typed(UXTextField* sender)
        {
        if (muted)
            {
            return;
            }
        u8* s = entry.text();
        i32 n = UXTokenField.len(s);
        if (n > (i32)0 && (s[n - (i32)1] == (u8)44 || s[n - (i32)1] == (u8)59)) // , ;
            {
            String* t = String.withCString(s);
            u8* c = t.cString();
            c[n - (i32)1] = (u8)0;
            self.setEntry(c);
            if (!self.commitTyped())
                {
                self.setEntry(c);
                }
            self.hideCompletions();
            return;
            }
        self.showCompletions(s);
        }
    // the focus left the typing (a click in Subject, Tab): what was typed becomes a token, as Mail's and
    // NSTokenField's do -- an address typed in full and never committed was no recipient at all
    void left(UXTextField* sender)
        {
        if (muted)
            {
            return;
            }
        // a press on the completion list takes focus from the typing first: that press chooses one
        if (list != (UXTokenCompletions*)0 && !list.isHidden() && sender.endPressX >= (i32)0)
            {
            UXRect la = list.absoluteFrame();
            if (sender.endPressX >= (i32)la.x && sender.endPressX < (i32)la.x + (i32)la.w && sender.endPressY >= (i32)la.y &&
                sender.endPressY < (i32)la.y + (i32)la.h)
                {
                return;
                }
            }
        self.hideCompletions();
        if (UXTokenField.len(entry.text()) > (i32)0)
            {
            self.commitTyped();
            }
        }
    void submitted(UXTextField* sender)
        {
        if (self.completionCount() > (i32)0)
            {
            self.chooseCompletion((i32)0);
            return;
            }
        self.commitTyped();
        }
    void chooseCompletion(i32 k)
        {
        u8* c = self.completionAt(k);
        if (c == (u8*)0)
            {
            return;
            }
        String* keep = String.withCString(c);
        self.hideCompletions();
        self.setEntry(keep.cString());
        self.commitTyped();
        }

    // ---- presses on the chips --------------------------------------------------------------
    // The token whose chip is at (x, y) in the chips' space, or -1; *onX: on its × (remove).
    i32 tokenAtPoint(i32 x, i32 y, bool* onX)
        {
        for (u32 k = (u32)0; k < tokens.count(); k = k + (u32)1)
            {
            UXTokenItem* it = (UXTokenItem* ?)tokens.get(k);
            if (x >= (i32)it.x && x < (i32)it.x + (i32)it.w && y >= (i32)it.y && y < (i32)it.y + (i32)UX_TOKEN_H)
                {
                if (onX != (bool*)0)
                    {
                    *onX = x >= (i32)it.x + (i32)it.w - (i32)UX_TOKEN_X - (i32)2;
                    }
                return (i32)k;
                }
            }
        return (i32)-1;
        }
    void pressAt(i32 x, i32 y)
        {
        self.pressAt(x, y, true);
        }
    // A press on the chips: the × removes its token; a chip is selected (the keyboard goes to the
    // chips) and, with tokenActivated, activated -- now, or at the release (act false: a touch, which
    // may yet be a long press).  Without tokenActivated a second press on the selected chip lets it go.
    void pressAt(i32 x, i32 y, bool act)
        {
        pressedToken = (i32)-1;
        bool onX = false;
        i32 k = self.tokenAtPoint(x, y, &onX);
        if (k < (i32)0)
            {
            self.selectToken((i32)-1);
            return;
            }
        if (onX)
            {
            self.removeTokenAt(k);
            return;
            }
        if (!self.activates())
            {
            self.selectToken(selected == k ? (i32)-1 : k);
            return;
            }
        self.selectToken(k);
        if (act)
            {
            self.activateFromPress(k);
            }
        else
            {
            pressedToken = k;
            }
        }
    // The release of a touch's press: activate the token it went down on (unless a long press took it).
    void releasePress(void)
        {
        i32 k = pressedToken;
        pressedToken = (i32)-1;
        if (k >= (i32)0 && k < (i32)tokens.count())
            {
            self.activateFromPress(k);
            }
        }
    // A press activates once: the second press of a double-click on the same token does not again.
    void activateFromPress(i32 k)
        {
        i32 now = gDriver != (UXViewDriver*)0 ? gDriver.nowMs() : (i32)0;
        if (k == activatedToken && now - activatedAt >= (i32)0 && now - activatedAt < (i32)500)
            {
            return;
            }
        activatedToken = k;
        activatedAt = now;
        self.activateToken(k);
        }
    bool activates(void)
        {
        if (delegate == (UXTokenFieldDelegate*)0)
            {
            return false;
            }
        callback f void(UXTokenField * f, i32 i) = &delegate.tokenActivated;
        if (f)
            {
            return true;
            }
        return false;
        }
    // Token i activated, as a click or Return does: the delegate's tokenActivated.
    void activateToken(i32 i)
        {
        if (i < (i32)0 || i >= (i32)tokens.count() || delegate == (UXTokenFieldDelegate*)0)
            {
            return;
            }
        callback f void(UXTokenField * f, i32 i) = &delegate.tokenActivated;
        if (f)
            {
            f(self, i);
            }
        }
    // Select token i (-1: none).  A chip selected takes the keyboard; none selected gives it back to
    // the text.
    void selectToken(i32 i)
        {
        selected = i >= (i32)0 && i < (i32)tokens.count() ? i : (i32)-1;
        chips.setNeedsDisplay();
        UXWindow* w = self.window();
        if (w == (UXWindow*)0)
            {
            return;
            }
        if (selected >= (i32)0)
            {
            if (w.firstResponder != (UXResponder*)chips)
                {
                w.makeFirstResponder((UXResponder*)chips);
                }
            }
        else if (w.firstResponder == (UXResponder*)chips)
            {
            w.makeFirstResponder((UXResponder*)entry);
            }
        }
    UXWindow* window(void)
        {
        if (owner == (UXViewTree*)0 || owner.winHandle == (i32)0 || gApp == (UXApplication*)0)
            {
            return (UXWindow*)0;
            }
        return gApp.windowWithHandle(owner.winHandle);
        }

    // ---- context menus ---------------------------------------------------------------------
    UXMenu* tokenMenu(i32 i)
        {
        if (delegate == (UXTokenFieldDelegate*)0 || i < (i32)0 || i >= (i32)tokens.count())
            {
            return (UXMenu*)0;
            }
        callback f UXMenu*(UXTokenField * f, i32 i) = &delegate.menuForToken;
        if (!f)
            {
            return (UXMenu*)0;
            }
        return f(self, i);
        }
    bool hasTokenMenus(void)
        {
        if (delegate == (UXTokenFieldDelegate*)0)
            {
            return false;
            }
        callback f UXMenu*(UXTokenField * f, i32 i) = &delegate.menuForToken;
        if (f)
            {
            return true;
            }
        return false;
        }
    // Token i's context menu at (wx, wy) in the window's content: the chip selected first.  True when
    // the token had a menu (whether or not an item was picked).
    bool showTokenMenu(i32 i, i32 wx, i32 wy)
        {
        UXMenu* m = self.tokenMenu(i);
        if (m == (UXMenu*)0 || owner == (UXViewTree*)0)
            {
            return false;
            }
        pressedToken = (i32)-1; // a long press is not a tap
        self.selectToken(i);
        lastMenuToken = i;
        m.popUp(owner.winHandle, wx, wy);
        return true;
        }
    // The menu of the token at (x, y) in the chips' space, shown at (wx, wy) in the window.
    bool showTokenMenuAt(i32 x, i32 y, i32 wx, i32 wy)
        {
        i32 k = self.tokenAtPoint(x, y, (bool*)0);
        return k >= (i32)0 && self.showTokenMenu(k, wx, wy);
        }
    // The selected token's menu, from the keyboard or a screen reader: shown at the chip's start.
    bool showMenuForSelection(void)
        {
        if (selected < (i32)0 || selected >= (i32)tokens.count())
            {
            return false;
            }
        UXTokenItem* it = (UXTokenItem* ?)tokens.get((u32)selected);
        UXRect ca = chips.absoluteFrame();
        return self.showTokenMenu(selected, (i32)ca.x + (i32)it.x + (i32)8, (i32)ca.y + (i32)it.y + (i32)UX_TOKEN_H / (i32)2);
        }

    // ---- the keyboard ----------------------------------------------------------------------
    // The text field's Backspace at its start selects the last token (as Mail does): the chips take the
    // keyboard from there.
    bool entryKey(UXTextField* sender, i32 key)
        {
        if (key == (i32)UX_FIELD_KEY_BACKSPACE_AT_START && tokens.count() > (u16)0)
            {
            self.selectToken((i32)tokens.count() - (i32)1);
            return true;
            }
        return false;
        }
    // A key while a chip is selected: Left and Right move along the chips (Right past the last goes
    // back to the text), Return or Space activates, Backspace or Delete removes it, Escape goes back to
    // the text, and the menu key or Shift-F10 shows its menu.  True when it was taken.
    bool chipKey(UXEvent* e)
        {
        if (selected < (i32)0)
            {
            return false;
            }
        u16 code = e.key;
        u16 ch = code & (u16)UX_KEY_ASCII;
        bool shift = ((u16)e.modifiers & (u16)UX_MOD_SHIFT) != (u16)0;
        if (code == (u16)UX_KEY_MENU || (code == (u16)UX_KEY_F10 && shift))
            {
            return self.showMenuForSelection();
            }
        if (code == (u16)UX_KEY_LEFT)
            {
            if (selected > (i32)0)
                {
                self.selectToken(selected - (i32)1);
                }
            return true;
            }
        if (code == (u16)UX_KEY_RIGHT)
            {
            self.selectToken(selected + (i32)1 < (i32)tokens.count() ? selected + (i32)1 : (i32)-1);
            return true;
            }
        if (code == (u16)UX_KEY_ESCAPE)
            {
            self.selectToken((i32)-1);
            return true;
            }
        if (code == (u16)UX_KEY_BACKSPACE || code == (u16)UX_KEY_DELETE)
            {
            i32 k = selected;
            self.removeTokenAt(k);
            self.selectToken(k > (i32)0 ? k - (i32)1 : (tokens.count() > (u16)0 ? (i32)0 : (i32)-1));
            return true;
            }
        if (ch == (u16)$0D || ch == (u16)$20)
            {
            self.activateToken(selected);
            return true;
            }
        return false;
        }

    // ---- layout and drawing ----------------------------------------------------------------
    // Which light a style lights: 0 red, 1 amber, 2 green (top to bottom), -1 none.  Red wins, then amber.
    static i32 lightOf(i32 st)
        {
        if ((st & (i32)UX_TOKEN_LIGHT_RED) != (i32)0)
            {
            return (i32)0;
            }
        if ((st & (i32)UX_TOKEN_LIGHT_AMBER) != (i32)0)
            {
            return (i32)1;
            }
        if ((st & (i32)UX_TOKEN_LIGHT_GREEN) != (i32)0)
            {
            return (i32)2;
            }
        return (i32)-1;
        }
    // A traffic light at (x, y): a dark housing 6 px wide and 16 tall holding three 4 px lamps, red at the
    // top, amber, green, the lit one in its colour (brighter in the dark appearance), the others grey.
    static void drawLight(UXGraphics* g, i32 x, i32 y, i32 lit)
        {
        bool dark = uxIsDarkAppearance();
        i32 hv = dark ? (i32)18 : (i32)64; // the housing: darker than a dark chip, so it still stands out
        UXPainter.fillRoundRectRGB(g, UXGeom.make((i32)x, (i32)(y - (i32)1), (i32)6, (i32)16), (i32)2, hv, hv, hv + (i32)4);
        for (i32 k = (i32)0; k < (i32)3; k = k + (i32)1)
            {
            i32 cr = (i32)201;
            i32 cg = (i32)201;
            i32 cb = (i32)201; // #C9C9C9, unlit
            if (k == lit)
                {
                if (k == (i32)0)
                    {
                    cr = dark ? (i32)255 : (i32)197; cg = dark ? (i32)90 : (i32)34; cb = dark ? (i32)82 : (i32)31; // #C5221F / #FF5A52
                    }
                else if (k == (i32)1)
                    {
                    cr = dark ? (i32)255 : (i32)199; cg = dark ? (i32)176 : (i32)119; cb = dark ? (i32)32 : (i32)0; // #C77700 / #FFB020
                    }
                else
                    {
                    cr = dark ? (i32)52 : (i32)30; cg = dark ? (i32)199 : (i32)142; cb = dark ? (i32)89 : (i32)62; // #1E8E3E / #34C759
                    }
                }
            UXPainter.fillRoundRectRGB(g, UXGeom.make((i32)(x + (i32)1), (i32)(y + k * (i32)5), (i32)4, (i32)4), (i32)2, cr, cg, cb);
            }
        }
    // The room a chip gives its traffic light, and the light itself at the chip's left and top: a
    // subclass draws its own (a larger lamp, say) by overriding both.  By default UXTokenField.drawLight's
    // small light, 8 points.
    i32 lightRoom(void)
        {
        return (i32)8;
        }
    void drawTokenLight(UXGraphics* g, i32 x, i32 y, i32 lit)
        {
        UXTokenField.drawLight(g, x + (i32)6, y + (i32)4, lit);
        }
    i32 chipWidth(UXTokenItem* it)
        {
        u8* lab = self.labelOf(it);
        i32 w = (i32)8 + UXTextLayout.spanWidth(lab, (i32)0, UXTokenField.len(lab), (i32)UX_TOKEN_TEXT) + (i32)4 + (i32)UX_TOKEN_X;
        i32 st = self.styleOf(it);
        if ((st & (i32)UX_TOKEN_LIGHTS) != (i32)0)
            {
            w = w + self.lightRoom(); // the traffic light and a gap
            }
        if ((st & ((i32)UX_TOKEN_SECURE | (i32)UX_TOKEN_OPEN_LOCK)) != (i32)0)
            {
            w = w + ((st & (i32)UX_TOKEN_SECURE) == (i32)0 ? (i32)15 : (i32)12); // an open lock's shackle stands out
            }
        if ((st & (i32)UX_TOKEN_HELD) != (i32)0)
            {
            w = w + (i32)20;
            }
        u8* bd = self.badgeOf(it);
        if (bd != (u8*)0)
            {
            w = w + (i32)5 + UXTextLayout.spanWidth(bd, (i32)0, UXTokenField.len(bd), (i32)UX_TOKEN_BADGE);
            }
        return w;
        }
    // My size changed: the chips and the typing field are laid out for the new size.
    void sizeChanged(void)
        {
        self.relayout();
        }
    void relayout(void)
        {
        self.layoutAt((i32)self.frame().w, true);
        }
    // The height its chips, note and text field take at width w (a form lays it out at that height).
    i32 preferredHeightFor(i32 w)
        {
        return self.layoutAt(w, false);
        }
    // Chips, the note and the text field placed in width w (when apply), and the height they take.
    i32 layoutAt(i32 width, bool apply)
        {
        UXRect b = self.frame();
        i32 x = (i32)4;
        i32 y = (i32)2;
        i32 right = width - (i32)4;
        for (u32 k = (u32)0; k < tokens.count(); k = k + (u32)1)
            {
            UXTokenItem* it = (UXTokenItem* ?)tokens.get(k);
            i32 w = self.chipWidth(it);
            if (w > right - (i32)4)
                {
                w = right - (i32)4;
                }
            if (x + w > right && x > (i32)4)
                {
                x = (i32)4;
                y = y + (i32)UX_TOKEN_LINE;
                }
            if (apply)
                {
                it.x = (i32)x;
                it.y = (i32)y;
                it.w = (i32)w;
                }
            x = x + w + (i32)4;
            }
        if (note != (String*)0)
            {
            i32 nw = UXTextLayout.spanWidth(note.cString(), (i32)0, (i32)note.byteLength(), (i32)UX_TOKEN_BADGE + (i32)1) + (i32)8;
            if (x + nw > right && x > (i32)4)
                {
                x = (i32)4;
                y = y + (i32)UX_TOKEN_LINE;
                }
            if (apply)
                {
                noteX = (i32)(x + (i32)2);
                noteY = (i32)y;
                }
            x = x + nw;
            }
        if (right - x < (i32)80 && x > (i32)4)
            {
            x = (i32)4;
            y = y + (i32)UX_TOKEN_LINE;
            }
        if (apply && entry.owner != (UXViewTree*)0)
            {
            entry.setFrame(UXGeom.make((i32)x, (i32)y, (i32)(right - x), (i32)UX_TOKEN_H));
            chips.setFrame(UXGeom.make((i32)0, (i32)0, b.w, b.h));
            chips.setNeedsDisplay();
            }
        return y + (i32)UX_TOKEN_H + (i32)2;
        }
    // The delegate's styles (or labels, badges) changed for chips already shown: lay them out again, so
    // each is as wide as what it now shows, and redraw.  A draw notices a chip whose width no longer
    // fits and does this itself, but a field that is not drawn until later can be told at once.
    void stylesChanged(void)
        {
        self.relayout();
        chips.setNeedsDisplay();
        }
    // Whether some chip's width no longer fits what it shows (its style or label changed since the
    // layout: a key found after the address was typed, say).
    bool chipsStale(void)
        {
        i32 most = (i32)self.frame().w - (i32)8; // as layoutAt narrows a chip wider than the field
        for (u32 k = (u32)0; k < tokens.count(); k = k + (u32)1)
            {
            UXTokenItem* it = (UXTokenItem* ?)tokens.get(k);
            i32 w = self.chipWidth(it);
            if (w > most)
                {
                w = most;
                }
            if (w != (i32)it.w)
                {
                return true;
                }
            }
        return false;
        }
    void drawChips(UXGraphics* g)
        {
        if (self.chipsStale())
            {
            self.relayout(); // before drawing, so the chips are drawn where and as wide as they now are
            }
        bool dark = uxIsDarkAppearance();
        if (note != (String*)0)
            {
            i32 nc = dark ? (i32)160 : (i32)120;
            g.drawTextFontRGBA(note.cString(), noteX, (i32)((i32)noteY + (i32)5), (u8*)"", (i32)UX_TOKEN_BADGE + (i32)1, (i32)UXWEIGHT_NORMAL,
                               true, nc, nc, nc + (i32)5, (i32)255);
            }
        for (u32 k = (u32)0; k < tokens.count(); k = k + (u32)1)
            {
            UXTokenItem* it = (UXTokenItem* ?)tokens.get(k);
            i32 st = self.styleOf(it);
            bool sel = (i32)k == selected;
            bool bad = (st & (i32)UX_TOKEN_INVALID) != (i32)0;
            i32 fr = sel ? (bad ? (i32)215 : (i32)0) : (bad ? (i32)252 : (i32)222);
            i32 fg = sel ? (bad ? (i32)50 : (i32)122) : (bad ? (i32)226 : (i32)233);
            i32 fb = sel ? (bad ? (i32)40 : (i32)255) : (bad ? (i32)224 : (i32)252);
            i32 tr = sel ? (i32)255 : (bad ? (i32)190 : (i32)25);
            i32 tg = sel ? (i32)255 : (bad ? (i32)30 : (i32)80);
            i32 tb = sel ? (i32)255 : (bad ? (i32)30 : (i32)190);
            if (dark && !sel)
                {
                // the dark appearance: a deep tint with light ink (a selected chip is the same in both)
                fr = bad ? (i32)92 : (i32)38;
                fg = bad ? (i32)36 : (i32)58;
                fb = bad ? (i32)34 : (i32)92;
                tr = bad ? (i32)255 : (i32)160;
                tg = bad ? (i32)138 : (i32)196;
                tb = bad ? (i32)128 : (i32)255;
                }
            UXRect r = UXGeom.make(it.x, it.y, it.w, (i32)UX_TOKEN_H);
            if ((st & (i32)UX_TOKEN_PROVISIONAL) != (i32)0 && !sel)
                {
                // provisional: no fill, a dashed outline
                for (i32 dx = (i32)r.x + (i32)6; dx < (i32)r.x + (i32)r.w - (i32)6; dx = dx + (i32)6)
                    {
                    g.fillRectRGB(UXGeom.make((i32)dx, r.y, (i32)3, (i32)1), tr, tg, tb);
                    g.fillRectRGB(UXGeom.make((i32)dx, (i32)((i32)r.y + (i32)r.h - (i32)1), (i32)3, (i32)1), tr, tg, tb);
                    }
                for (i32 dy = (i32)r.y + (i32)4; dy < (i32)r.y + (i32)r.h - (i32)4; dy = dy + (i32)6)
                    {
                    g.fillRectRGB(UXGeom.make(r.x, (i32)dy, (i32)1, (i32)3), tr, tg, tb);
                    g.fillRectRGB(UXGeom.make((i32)((i32)r.x + (i32)r.w - (i32)1), (i32)dy, (i32)1, (i32)3), tr, tg, tb);
                    }
                }
            else
                {
                UXPainter.fillRoundRectRGB(g, r, (i32)UX_TOKEN_H / (i32)2, fr, fg, fb);
                }
            i32 x = (i32)r.x + (i32)8;
            if ((st & (i32)UX_TOKEN_LIGHTS) != (i32)0)
                {
                self.drawTokenLight(g, (i32)r.x, (i32)r.y, UXTokenField.lightOf(st));
                x = x + self.lightRoom();
                }
            if ((st & ((i32)UX_TOKEN_SECURE | (i32)UX_TOKEN_OPEN_LOCK)) != (i32)0)
                {
                // a lock: the shackle, then the body.  An open lock's shackle is swung up and to the right,
                // one leg still in the body and the other standing clear of it, as the open-padlock symbol
                bool open = (st & (i32)UX_TOKEN_SECURE) == (i32)0;
                i32 ly = (i32)r.y + (i32)6;
                if (open)
                    {
                    i32 sy = ly - (i32)3;
                    g.fillRectRGB(UXGeom.make((i32)(x + (i32)7), (i32)sy, (i32)5, (i32)1), tr, tg, tb);       // the top
                    g.fillRectRGB(UXGeom.make((i32)(x + (i32)6), (i32)(sy + (i32)1), (i32)1, (i32)6), tr, tg, tb); // into the body
                    g.fillRectRGB(UXGeom.make((i32)(x + (i32)12), (i32)(sy + (i32)1), (i32)1, (i32)3), tr, tg, tb); // the free leg
                    }
                else
                    {
                    g.fillRectRGB(UXGeom.make((i32)(x + (i32)2), (i32)ly, (i32)5, (i32)1), tr, tg, tb);
                    g.fillRectRGB(UXGeom.make((i32)(x + (i32)1), (i32)(ly + (i32)1), (i32)1, (i32)4), tr, tg, tb);
                    g.fillRectRGB(UXGeom.make((i32)(x + (i32)7), (i32)(ly + (i32)1), (i32)1, (i32)4), tr, tg, tb);
                    }
                g.fillRectRGB(UXGeom.make((i32)x, (i32)(ly + (i32)4), (i32)9, (i32)7), tr, tg, tb);
                x = x + (i32)(open ? 15 : 12);
                }
            if ((st & (i32)UX_TOKEN_HELD) != (i32)0)
                {
                // an envelope (its outline and flap), then a clock (a ring and two hands)
                i32 ey = (i32)r.y + (i32)6;
                g.drawRectRGB(UXGeom.make((i32)x, (i32)ey, (i32)10, (i32)8), (i32)1, tr, tg, tb);
                for (i32 q = (i32)0; q < (i32)4; q = q + (i32)1)
                    {
                    g.fillRectRGB(UXGeom.make((i32)(x + (i32)1 + q), (i32)(ey + (i32)1 + q), (i32)1, (i32)1), tr, tg, tb);
                    g.fillRectRGB(UXGeom.make((i32)(x + (i32)8 - q), (i32)(ey + (i32)1 + q), (i32)1, (i32)1), tr, tg, tb);
                    }
                i32 cx = x + (i32)14;
                i32 cy = (i32)r.y + (i32)10;
                g.drawRectRGB(UXGeom.make((i32)(cx - (i32)3), (i32)(cy - (i32)4), (i32)7, (i32)8), (i32)1, tr, tg, tb);
                g.fillRectRGB(UXGeom.make((i32)cx, (i32)(cy - (i32)2), (i32)1, (i32)3), tr, tg, tb);
                g.fillRectRGB(UXGeom.make((i32)cx, (i32)cy, (i32)2, (i32)1), tr, tg, tb);
                x = x + (i32)20;
                }
            u8* lab = self.labelOf(it);
            g.drawTextFontRGBA(lab, (i32)x, (i32)((i32)r.y + (i32)4), (u8*)"", (i32)UX_TOKEN_TEXT, (i32)UXWEIGHT_NORMAL, false, tr, tg,
                               tb, (i32)255);
            i32 lw = UXTextLayout.spanWidth(lab, (i32)0, UXTokenField.len(lab), (i32)UX_TOKEN_TEXT);
            if ((st & (i32)UX_TOKEN_STRUCK) != (i32)0)
                {
                g.fillRectRGB(UXGeom.make((i32)x, (i32)((i32)r.y + (i32)11), (i32)lw, (i32)1), tr, tg, tb);
                }
            u8* bd = self.badgeOf(it);
            if (bd != (u8*)0)
                {
                g.drawTextFontRGBA(bd, (i32)(x + lw + (i32)5), (i32)((i32)r.y + (i32)6), (u8*)"", (i32)UX_TOKEN_BADGE, (i32)UXWEIGHT_NORMAL,
                                   false, tr, tg, tb, (i32)170);
                }
            // the remove button: an x
            i32 cx = (i32)r.x + (i32)r.w - (i32)UX_TOKEN_X + (i32)1;
            i32 cy = (i32)r.y + (i32)7;
            for (i32 q = (i32)0; q < (i32)8; q = q + (i32)1)
                {
                g.fillRectRGB(UXGeom.make((i32)(cx + q), (i32)(cy + q), (i32)1, (i32)1), tr, tg, tb);
                g.fillRectRGB(UXGeom.make((i32)(cx + (i32)7 - q), (i32)(cy + q), (i32)1, (i32)1), tr, tg, tb);
                }
            }
        }

    // ---- inside ----------------------------------------------------------------------------
    // The field's label and hint are its editor's too: the text field is what a screen reader lands on to
    // type ("To"), and with nothing of its own it read as nothing.
    void setAccessibilityLabel(u8* s)
        {
        super.setAccessibilityLabel(s);
        entry.setAccessibilityLabel(s);
        }
    void setAccessibilityHint(u8* s)
        {
        super.setAccessibilityHint(s);
        entry.setAccessibilityHint(s);
        }
    // For a screen reader: each chip, read as its light ("Safe", "Take care", "Danger"), its label, what
    // its lock or envelope means, and its badge ("Safe, dave@example.com, encrypted"), as a recipient;
    // then the note.
    void accessibilityItems(Array* out)
        {
        UXRect ca = chips.absoluteFrame();
        for (u32 i = (u32)0; i < tokens.count(); i = i + (u32)1)
            {
            UXTokenItem* it = (UXTokenItem*)tokens.get(i);
            i32 st = self.styleOf(it);
            // the light first, in words: its colour is never the only sign
            i32 lit = UXTokenField.lightOf(st);
            u8* words = (u8*)0;
            if (lit >= (i32)0)
                {
                u8* pre = UXStr.append(lit == (i32)0 ? (u8*)"Danger" : lit == (i32)1 ? (u8*)"Take care" : (u8*)"Safe", (u8*)", ");
                words = UXStr.append(pre, self.labelOf(it));
                free((pointer)pre);
                }
            else
                {
                words = UXStr.dup(self.labelOf(it));
                }
            u8* state = (st & (i32)UX_TOKEN_STRUCK) != (i32)0      ? (u8*)"refused by policy"
                        : (st & (i32)UX_TOKEN_HELD) != (i32)0      ? (u8*)"held until introduced"
                        : (st & (i32)UX_TOKEN_OPEN_LOCK) != (i32)0 ? (u8*)"will receive this unencrypted"
                        : (st & (i32)UX_TOKEN_SECURE) != (i32)0    ? (u8*)"encrypted"
                        : (st & (i32)UX_TOKEN_INVALID) != (i32)0   ? (u8*)"not a valid address"
                                                                   : (u8*)0;
            u8* bd = self.badgeOf(it);
            for (i32 k = (i32)0; k < (i32)2; k = k + (i32)1)
                {
                u8* add = k == (i32)0 ? state : bd;
                if (add != (u8*)0 && add[0] != (u8)0)
                    {
                    u8* sep = UXStr.append(words, (u8*)", ");
                    free((pointer)words);
                    words = UXStr.append(sep, add);
                    free((pointer)sep);
                    }
                }
            UXAccItem* ai = UXAccItem.withWords((i32)UX_ROLE_CUSTOM, words, (i32)ca.x + (i32)it.x, (i32)ca.y + (i32)it.y, (i32)it.w,
                                           (i32)UX_TOKEN_H);
            ai.roleDescription = (u8*)"recipient";
            ai.hint = (u8*)"Delete removes it";
            out.add(ai);
            }
        if (note != (String*)0 && note.byteLength() > (u32)0)
            {
            out.add(UXAccItem.make((i32)UX_ROLE_TEXT, note.cString(), (i32)ca.x + (i32)noteX, (i32)ca.y + (i32)noteY,
                                   UXTextLayout.spanWidth(note.cString(), (i32)0, UXTokenField.len(note.cString()), (i32)UX_TOKEN_BADGE),
                                   (i32)16));
            }
        }
    u8* labelOf(UXTokenItem* it)
        {
        callback f u8*(UXTokenField * fld, u8* value) = &delegate.labelForToken;
        if (f) // (nested: a callback is never an operand of && here, wasm32 misreads one, #1123)
            {
            if (delegate != (UXTokenFieldDelegate*)0)
                {
                u8* l = f(self, it.value.cString());
                if (l != (u8*)0)
                    {
                    return l;
                    }
                }
            }
        return it.value.cString();
        }
    u8* badgeOf(UXTokenItem* it)
        {
        callback f u8*(UXTokenField * fld, u8* value) = &delegate.badgeForToken;
        if (!f || delegate == (UXTokenFieldDelegate*)0) // (a callback is never an operand of && here, #1123)
            {
            return (u8*)0;
            }
        u8* b = f(self, it.value.cString());
        return b != (u8*)0 && b[0] != (u8)0 ? b : (u8*)0;
        }
    i32 styleOf(UXTokenItem* it)
        {
        callback f i32(UXTokenField * fld, u8* value) = &delegate.styleForToken;
        if (!f || delegate == (UXTokenFieldDelegate*)0) // (a callback is never an operand of && here: wasm32 misreads one, #1123)
            {
            return (i32)0;
            }
        return f(self, it.value.cString());
        }
    void changed(void)
        {
        self.relayout();
        callback f void(UXTokenField * fld) = &delegate.tokensDidChange;
        if (f) // (nested: a callback is never an operand of && here, wasm32 misreads one, #1123)
            {
            if (delegate != (UXTokenFieldDelegate*)0)
                {
                f(self);
                }
            }
        }
    void setEntry(u8* s)
        {
        muted = true;
        entry.setText(s);
        entry.fieldDidChange();
        muted = false;
        }
    void clearEntry(void)
        {
        self.setEntry((u8*)"");
        }
    void showCompletions(u8* prefix)
        {
        callback f Array<String>*(UXTokenField * fld, u8* p) = &delegate.completionsFor;
        Array<String>* got = (Array<String>*)0;
        if (f) // (nested: a callback is never an operand of && here, wasm32 misreads one, #1123)
            {
            if (delegate != (UXTokenFieldDelegate*)0 && UXTokenField.len(prefix) > (i32)0)
                {
                got = f(self, prefix);
                }
            }
        if (got == (Array<String>*)0 || got.count() == (u16)0)
            {
            self.hideCompletions();
            return;
            }
        // over everything below: in the window's top view, under the text field
        UXView* top = (UXView*)self;
        while (top.superview != (UXView*)0)
            {
            top = top.superview;
            }
        if (list == (UXTokenCompletions*)0)
            {
            list = new UXTokenCompletions();
            list.field = self;
            top.addSubview(list, UXGeom.make((i32)0, (i32)0, (i32)10, (i32)10));
            }
        list.items = got;
        UXRect ea = entry.absoluteFrame();
        UXRect ta = top.absoluteFrame();
        i32 n = (i32)got.count() < (i32)6 ? (i32)got.count() : (i32)6;
        i32 w = (i32)ea.w < (i32)200 ? (i32)200 : (i32)ea.w;
        list.setFrame(UXGeom.make((i32)((i32)ea.x - (i32)ta.x), (i32)((i32)ea.y - (i32)ta.y + (i32)UX_TOKEN_H + (i32)2), (i32)w,
                                  (i32)(n * (i32)UX_TOKEN_ROW + (i32)2)));
        list.setHidden(false);
        list.setNeedsDisplay();
        }
    void hideCompletions(void)
        {
        if (list != (UXTokenCompletions*)0 && !list.isHidden())
            {
            list.setHidden(true);
            list.setNeedsDisplay();
            }
        }
    static i32 len(u8* s)
        {
        i32 n = (i32)0;
        while (s[n] != (u8)0)
            {
            n = n + (i32)1;
            }
        return n;
        }
    static String* trimmed(u8* s)
        {
        i32 a = (i32)0;
        i32 b = UXTokenField.len(s);
        while (a < b && (s[a] == (u8)32 || s[a] == (u8)9))
            {
            a = a + (i32)1;
            }
        while (b > a && (s[b - (i32)1] == (u8)32 || s[b - (i32)1] == (u8)9))
            {
            b = b - (i32)1;
            }
        String* t = String.withCString(&s[a]);
        u8* c = t.cString();
        c[b - a] = (u8)0;
        return String.withCString(c);
        }
    }
