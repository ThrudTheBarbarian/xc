// UXControl.xc — target/action, in one field.
//
// This used to be a hand-rolled (target, action) pair, because xtc had no method
// pointers and a bare function pointer cannot carry `self`.  It has callbacks now,
// so the pair collapses to one field that carries both:
//
//     callback action void(UXControl* sender);     // (recv, code), in one value
//
// A callback NEVER owns its receiver, and a stored one AUTO-ZEROES when that
// receiver dies.  Both halves matter here, and they are the language's guarantee
// rather than this file's discipline (xcc 0.5; private:docs/Design/bound-methods.md §6):
//
//   1. A control must NOT own its controller, or
//          window -> viewtree -> button -> action -> window
//      is a retain cycle.  AppKit needs a separate weak `target` field to break
//      it; here the callback's non-ownership IS the break.
//
//   2. `if (action)` reads as "no action set" AND "the target has been
//      deallocated", with the same syntax and no extra machinery.  A dead
//      controller is simply an action that no longer fires.
//
// This used to be spelled `weak: UXAction^ action;`, where the `weak:` was
// load-bearing rather than decorative.  It is now neither needed nor accepted:
// the auto-zeroing is unconditional for a stored callback, with no keyword and
// no way to opt out — which is the point.  A callback is deliberately NOT a
// block: a block owns its captures, a callback never owns its receiver.
#import "UXView.xc"
#import "UXViewDriver.xc"
#import "UXEvent.xc"
#import "UXTextLayout.xc" // UX_ALIGN_*
#import "UXString.xc"     // UXStr.append — the field announcement copies its text

class UXControl : UXView
    {
    // A label naming `field` (it is read with this label's words; this label is not read on its own).
    void labelFor(UXView* field)
        {
        if (field != (UXView*)0)
            {
            field.setAccessibilityTitledBy(self);
            }
        }
    // read as its accessibility label, else as its title
    u8* accessibilityText(void)
        {
        return accLabel != (u8*)0 ? accLabel : title;
        }
    callback action void(UXControl* sender);
    u8* title;
    // The control's own copy of the title it was given (setTitle copies, so a title made from a
    // temporary string stays readable), freed when the title changes.
    u8* ownTitle;
    // How the text sits in the control's box: UX_ALIGN_LEFT / CENTER / RIGHT.
    //
    // It lives on the CONTROL rather than in the shadow tree because the
    // drivers already read a control's own state from its peer when they
    // realize it (the same read that pushes a check box's tick), so alignment
    // needs no new node field on seven backends to travel.
    //
    // Why it matters at all: a column of "Name:" "Size:" "Kind:" labels only
    // lines its colons up if the text is RIGHT-aligned in boxes whose right
    // edges agree.  Left-aligned text makes that impossible however carefully
    // the boxes are placed, because the colon's position then depends on the
    // length of the word before it.
    i32 align;

    void init(void)
        {
        super.init();
        action = (callback void(UXControl * sender))0;
        title = "";
        ownTitle = (u8*)0;
        align = (i32)UX_ALIGN_LEFT;
        }

    void setAlignment(i32 a)
        {
        align = a;
        // the next realize pushes it
        if (owner != (UXViewTree*)0)
            {
            self.setNeedsDisplay();
            }
        }
    i32 alignment(void)
        {
        return align;
        }

    // &controller.onOK — a method, bound to its receiver.  No downcast, no selector.
    void setAction(callback a void(UXControl* sender))
        {
        action = a;
        }
    // The title is copied: the caller's string may be a temporary (a String's cString).
    void setTitle(u8* s)
        {
        u8* old = self.keepTitle(s);
        // A button's, label's, check box's or radio button's content is its title: the drivers
        // read it from the node, so a title changed after attach reaches the screen.
        UXKind k = self.kind();
        if (owner != (UXViewTree*)0 &&
            (k == UXKindButton || k == UXKindLabel || k == UXKindCheckbox || k == UXKindRadio))
            {
            owner.setSpecOf(index, (pointer)title);
            self.setNeedsDisplay();
            }
        if (old != (u8*)0)
            {
            free((pointer)old);
            }
        }
    // Take a copy of s as the title; returns the previous copy, for the caller to free once the
    // node no longer points at it.
    u8* keepTitle(u8* s)
        {
        u8* old = ownTitle;
        ownTitle = s != (u8*)0 ? UXStr.dup(s) : (u8*)0;
        title = ownTitle != (u8*)0 ? ownTitle : s;
        return old;
        }

    void fire(void)
        {
        // false if unset OR if the target died
        if (action)
            {
            action(self);
            }
        }

    // A control consumes its click — it does not pass it up the chain.
    void mouseDown(UXEvent* e)
        {
        if (!self.isEnabled())
            {
            return;
            }
        self.fire();
        }
    }

    // A real G_BUTTON.  We write NO drawing code: the AES themes it, exactly as it
    // themes a button in any other GEM app.
    class UXButton : UXControl
    {
    bool quiet; // setQuiet: its words alone, in the accent colour
    UXKind kind(void)
        {
        return UXKindButton;
        }
    // A quiet button: its words alone in the accent colour, for one beside the main buttons (Not now,
    // Skip).  iOS's plain button and Android's text button, at the width they want; a borderless button
    // on macOS and GTK's flat one.  Windows, the web and GEM keep the ordinary button.  Set it before the
    // window shows the button (the native control is made then).  Forms: "quiet": true.
    void setQuiet(bool on)
        {
        quiet = on;
        }
    bool isQuiet(void)
        {
        return quiet;
        }

    void attachTo(UXViewTree* t, UXRect frame)
        {
        super.attachTo(t, frame);
        t.setSpecOf(index, (pointer)title); // a button's content is its label
        t.setPeerOf(index, (pointer)self);  // so a native backend can fire the action directly
        t.setSelectableOf(index, true);
        }
    }

    // A static text label — no behaviour, just its text.  kind() is Label, which the GEM driver
    // realizes as a native G_STRING and the Win32 driver paints in its Label branch, so the toolkit
    // writes no drawing.  setText before OR after attach both work (spec follows the title).
    // A label's text style (UXLabel.setTextStyle): each backend maps it to the platform's own (AppKit's
    // and UIKit's preferred fonts, Android's and GTK's sizes); the drawn backends use textSize / textWeight.
    #define UX_TEXT_BODY 0
    #define UX_TEXT_TITLE 1
    #define UX_TEXT_HEADLINE 2
    #define UX_TEXT_CAPTION 3

    class UXLabel : UXControl
    {
    // Several lines, broken at words to the label's width (setWraps); one line cut with "..." if not.
    bool wraps;
    // UX_TEXT_BODY (the default), _TITLE, _HEADLINE or _CAPTION.
    i32 textStyle;
    bool selectable; // its text can be selected and copied (setSelectable)

    void init(void)
        {
        super.init();
        wraps = false;
        textStyle = (i32)UX_TEXT_BODY;
        selectable = false;
        }
    // The label's text can be selected and copied (a generated password the user copies elsewhere): an
    // NSTextField made selectable on AppKit, a selectable GtkLabel, an Android TextView whose text is
    // selectable.  Where the label is drawn, nothing changes.
    void setSelectable(bool on)
        {
        selectable = on;
        if (owner != (UXViewTree*)0)
            {
            self.setNeedsDisplay(); // the next realize pushes it
            }
        }
    bool isSelectable(void)
        {
        return selectable;
        }
    i32 nativeSelectable(void)
        {
        return selectable ? (i32)1 : (i32)0;
        }
    UXKind kind(void)
        {
        return UXKindLabel;
        }
    void setWraps(bool w)
        {
        wraps = w;
        if (owner != (UXViewTree*)0)
            {
            self.setNeedsDisplay(); // the next realize pushes it, as alignment
            }
        }
    void setTextStyle(i32 st)
        {
        textStyle = st;
        if (owner != (UXViewTree*)0)
            {
            self.setNeedsDisplay();
            }
        }
    // The point size and weight of a style where the backend draws the text itself: the desktop's
    // sizes (as macOS's text styles), or the device's (as iOS's) on a tablet or phone.
    static i32 textSize(i32 style, bool device)
        {
        // where the platform's native label draws its own sizes, those (measured as drawn)
        if (gDriver != (UXViewDriver*)0)
            {
            callback f i32(i32 st) = &gDriver.labelTextSize;
            if (f)
                {
                i32 sz = f(style);
                if (sz > (i32)0)
                    {
                    return sz;
                    }
                }
            }
        if (style == (i32)UX_TEXT_TITLE)
            {
            return device ? (i32)28 : (i32)22;
            }
        if (style == (i32)UX_TEXT_HEADLINE)
            {
            return device ? (i32)17 : (i32)13;
            }
        if (style == (i32)UX_TEXT_CAPTION)
            {
            return device ? (i32)12 : (i32)10;
            }
        return device ? (i32)17 : (i32)13;
        }
    static i32 textWeight(i32 style)
        {
        return style == (i32)UX_TEXT_HEADLINE ? (i32)UXWEIGHT_SEMIBOLD : (i32)UXWEIGHT_NORMAL;
        }
    // A line's height at a size: the size and a little leading.
    static i32 lineHeight(i32 size)
        {
        return size + size / (i32)4 + (i32)2;
        }
    // One line of a drawn label as it fits `width` at `size`: the text itself, or as much of it as fits
    // with "..." after (as the native labels cut).  A new string: the caller frees it.
    static u8* fitted(u8* text, i32 len, i32 width, i32 size)
        {
        u8* out = (u8*)malloc((u32)len + (u32)4);
        memcpy((pointer)out, (pointer)text, (u32)len);
        out[len] = (u8)0;
        if (width <= (i32)0 || gDriver.textWidth(out, size) <= width)
            {
            return out;
            }
        // The longest start, cut between characters, that fits with "..." after: a binary search over
        // the character starts (a text's width grows with it), so a long text costs a few measurements,
        // not one per byte.
        i32* starts = (i32*)malloc(((u32)len + (u32)1) * (u32)sizeof(i32));
        i32 nc = (i32)0;
        for (i32 i = (i32)0; i < len; i = i + (i32)1)
            {
            if ((text[i] & (u8)$C0) != (u8)$80)
                {
                starts[nc] = i; // not inside a UTF-8 sequence
                nc = nc + (i32)1;
                }
            }
        i32 lo = (i32)0;         // starts[lo]: fits (none at all, "...", is the least there is)
        i32 hi = nc - (i32)1;    // the whole text did not fit; cut before its last character at most
        starts[0] = (i32)0;
        while (lo < hi)
            {
            i32 mid = lo + (hi - lo + (i32)1) / (i32)2;
            UXLabel.cutAt(out, text, starts[mid]);
            if (gDriver.textWidth(out, size) <= width)
                {
                lo = mid;
                }
            else
                {
                hi = mid - (i32)1;
                }
            }
        UXLabel.cutAt(out, text, nc > (i32)0 ? starts[lo] : (i32)0);
        free((pointer)starts);
        return out;
        }
    static void cutAt(u8* out, u8* text, i32 n)
        {
        memcpy((pointer)out, (pointer)text, (u32)n);
        out[n] = (u8)46;
        out[n + (i32)1] = (u8)46;
        out[n + (i32)2] = (u8)46;
        out[n + (i32)3] = (u8)0;
        }
    // The lines a drawn backend draws: the whole text as one, or broken at words to `width`.
    static Array<Range>* linesOf(u8* text, i32 width, i32 size, bool wrap)
        {
        return UXLabel.linesOfWeight(text, width, size, (i32)UXWEIGHT_NORMAL, wrap);
        }
    // The same, measured at a weight (UXLabel.textWeight of the label's style): a headline is drawn
    // semibold, wider than the regular face, and broken at the regular face's widths it lost its end.
    static Array<Range>* linesOfWeight(u8* text, i32 width, i32 size, i32 weight, bool wrap)
        {
        if (wrap && width > (i32)0)
            {
            return UXTextLayout.wrapFontWeight(text, (i16)width, size, weight);
            }
        Array<Range>* one = new Array();
        Range* r = new Range();
        r.loc = (i32)0;
        i32 n = (i32)0;
        while (text[n] != (u8)0)
            {
            n = n + (i32)1;
            }
        r.len = n;
        one.add(r);
        return one;
        }

    void attachTo(UXViewTree* t, UXRect frame)
        {
        super.attachTo(t, frame);
        t.setSpecOf(index, (pointer)title);
        // A label has no action to fire, but the drivers read a control's own
        // state off its peer -- which is how alignment reaches the native text
        // field.  Without this a label could be told to right-align and would
        // silently stay left.
        t.setPeerOf(index, (pointer)self);
        }
    // The text is copied, as setTitle's is.
    void setText(u8* s)
        {
        u8* old = self.keepTitle(s);
        if (owner != (UXViewTree*)0)
            {
            owner.setSpecOf(index, (pointer)title);
            self.setNeedsDisplay();
            }
        if (old != (u8*)0)
            {
            free((pointer)old);
            }
        }
    u8* text(void)
        {
        return title;
        }
    }

    // A checkbox.  kind() is Checkbox: each backend realizes its own (a G_CHECKBOX the AES draws on
    // GEM, a real check box elsewhere), and drawRect below is for a backend with none (headless).
    // State lives here; a click toggles it and fires target/action, exactly like a button that
    // remembers.
    class UXCheckbox : UXControl
    {
    bool checked;

    void init(void)
        {
        super.init();
        checked = false;
        }
    // native where the backend has it, app-drawn else
    UXKind kind(void)
        {
        return UXKindCheckbox;
        }
    // Expose the label + self to the driver: a native backend builds its check box from them (GEM
    // draws the label from the spec and reads the state off the peer).
    void attachTo(UXViewTree* t, UXRect frame)
        {
        super.attachTo(t, frame);
        t.setSpecOf(index, (pointer)title);
        t.setPeerOf(index, (pointer)self);
        }

    bool isChecked(void)
        {
        return checked;
        }
    void setChecked(bool c)
        {
        checked = c;
        self.setNeedsDisplay();
        }

    // The themed box with a checkmark when checked, for a backend that realizes no check box.
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        UXRect b = self.bounds();
        i32 ink = self.isEnabled() ? (i32)1 : (i32)8; // grey the label when disabled
        // The themed check box sprite at its NATIVE 21x21 (theme_blit stretches, so any other size blurs
        // the art).
        i16 sy = (i16)(((i32)b.h - (i32)21) / (i32)2);
        if (sy < (i16)0)
            {
            sy = (i16)0;
            }
        g.drawTheme(checked ? (u8*)"check.selected" : (u8*)"check", UXGeom.make((i16)0, sy, (i16)21, (i16)21));
        g.drawText(title, (i16)24, (i16)(((i32)b.h - (i32)12) / (i32)2), ink, (i32)0);
        }

    // Toggle, then fire — the app hears the new state through the action.
    void mouseDown(UXEvent* e)
        {
        if (!self.isEnabled())
            {
            return;
            }
        checked = checked ? false : true;
        self.setNeedsDisplay();
        self.fire();
        }
    bool acceptsFirstResponder(void)
        {
        return self.isEnabled();
        }
    }

    // A radio button: like a checkbox, but exactly one in its GROUP is selected at a time.  kind() is
    // Radio, realized natively where the backend has one (a G_RADIO the AES draws on GEM).  The
    // mutual exclusion is pure neutral logic in UXRadioGroup: clicking a button asks the group to
    // select it, and the group clears the others.
    class UXRadioButton : UXControl
    {
    bool selected;
    weak : UXRadioGroup* group; // weak: the group owns the button, not the reverse

    void init(void)
        {
        super.init();
        selected = false;
        group = (UXRadioGroup*)0;
        }
    UXKind kind(void)
        {
        return UXKindRadio;
        }
    void attachTo(UXViewTree* t, UXRect frame)
        {
        super.attachTo(t, frame);
        t.setSpecOf(index, (pointer)title);
        t.setPeerOf(index, (pointer)self);
        }

    bool isSelected(void)
        {
        return selected;
        }
    void setSelected(bool s)
        {
        selected = s;
        self.setNeedsDisplay();
        }

    // A round button with a central dot when selected, for a backend that realizes no radio button.
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        UXRect b = self.bounds();
        i32 ink = self.isEnabled() ? (i32)1 : (i32)8; // grey the label when disabled
        i16 sy = (i16)(((i32)b.h - (i32)21) / (i32)2);
        if (sy < (i16)0)
            {
            sy = (i16)0;
            }
        if (g.hasThemeArt())
            {
            g.drawTheme(selected ? (u8*)"radio.selected" : (u8*)"radio", UXGeom.make((i16)0, sy, (i16)21, (i16)21));
            }
        else
            {
            // No sprite atlas on this backend: a geometric ring with a filled dot.
            i16 cx = (i16)10;
            i16 cy = (i16)(sy + (i16)10);
            g.fillCircle(cx, cy, (i16)8, (i32)9);
            g.fillCircle(cx, cy, (i16)7, (i32)0);
            if (selected)
                {
                g.fillCircle(cx, cy, (i16)4, (i32)1);
                }
            }
        g.drawText(title, (i16)24, (i16)(((i32)b.h - (i32)12) / (i32)2), ink, (i32)0);
        }

    void mouseDown(UXEvent* e)
        {
        if (!self.isEnabled())
            {
            return;
            }
        if (group != (UXRadioGroup*)0)
            {
            group.select(self);
            }
        else
            {
            self.setSelected(true);
            }
        self.fire();
        }
    bool acceptsFirstResponder(void)
        {
        return self.isEnabled();
        }
    }

    // The exclusion set.  It STRONG-refs its buttons (the tree does too — shared ownership is fine,
    // there is no cycle because the button's back-reference is weak).  select() clears every button
    // but the chosen one; that IS the whole of "radio behaviour".
    class UXRadioGroup : Object
    {
    Array* buttons;
    void init(void)
        {
        buttons = new Array();
        }

    void add(UXRadioButton* b)
        {
        buttons.add(b);
        b.group = self;
        }

    void select(UXRadioButton* chosen)
        {
        for (Object* o in buttons)
            {
            UXRadioButton* b = (UXRadioButton* ?)o;
            if (b != (UXRadioButton*)0)
                {
                b.setSelected(b == chosen);
                }
            }
        }
    UXRadioButton* selected(void)
        {
        for (Object* o in buttons)
            {
            UXRadioButton* b = (UXRadioButton* ?)o;
            if (b != (UXRadioButton*)0 && b.isSelected())
                {
                return b;
                }
            }
        return (UXRadioButton*)0;
        }
    }

    // ---------------------------------------------------------------------------------
    // UXTextField — an editable text field.
    //
    // It contains NO TEXT-EDITING CODE.  Not "a little"; none.
    //
    // A G_FTEXT object with OF_EDITABLE and a TEDINFO is exactly what GEM's edit engine
    // operates on, so insert, Backspace, Delete, arrows, Ctrl-U, the caret (and its
    // survival across a full redraw), and per-character validation are all objc_edit's
    // job.  We hand it a buffer and forward the keys.
    //
    // This is the same bargain as UXButton, which contains no drawing code: if Xtg is
    // re-implementing something GEM already does, that is a bug in Xtg.
    // Fired on every edit (per keystroke), weak like `action` so the field never owns its
    // controller.  The buffer is already truthful when this fires — read sender.text().
// The keys a single-line field hands its owner before it acts on them itself (UXTextField.setOnKey):
// what a search or token field needs from the platform's own field, which keeps them otherwise.
#define UX_FIELD_KEY_UP 1
#define UX_FIELD_KEY_DOWN 2
#define UX_FIELD_KEY_ESCAPE 3
#define UX_FIELD_KEY_BACKSPACE_AT_START 4 // Backspace with the caret at the start and nothing selected
#define UX_FIELD_KEY_TAB 5                // Tab, before it moves the focus on
#define UX_FIELD_KEY_BACKTAB 6            // Shift-Tab, before it moves the focus back
#define UX_FIELD_KEY_RETURN 7             // Return, before the field's onSubmit
    class UXTextField : UXControl
    {
    u8* buf; // the text; the driver's editor points at it
    u16 cap;
    i32 caret;                                   // the edit engine carries the caret in and out through this
    i32 selLen;                                  // the selection's length after the caret, in code points, where
                                                 // UXKit keeps it (a drawn field; a native one without the keyboard)
    pointer editor;                              // the backend field-editor bound to buf (GEM: a TEDINFO)
    u8* place;                                   // placeholder prompt shown while empty (every backend but GEM)
    bool secure;                                 // mask input as a password (AppKit/Win32; GEM shows plain text)
    bool sensitive;                              // shown, but kept from the platform's text services (setSensitive)
    bool digits;                                 // a number to type: a phone shows its number pad (setDigits)
    callback onChange void(UXTextField* sender); // per-keystroke hook; never owns its receiver
    callback onSubmit void(UXTextField* sender); // Return; "the line is done"; never owns its receiver
    callback onEndEditing void(UXTextField* sender); // the focus left it, any way (a click elsewhere, Tab, Return)
    callback onKey bool(UXTextField* sender, i32 key); // UX_FIELD_KEY_*: true when the owner took it
    i32 endPressX;   // where the press that ended editing was, in the window's content (-1: not a press)
    i32 endPressY;
    bool editable;   // false: read-only, its text still selected and copied (setEditable)

    void init(void)
        {
        super.init();
        cap = (u16)128;
        buf = (u8*)malloc((u32)cap);
        buf[0] = (u8)0;
        caret = (i32)0;
        editor = (pointer)0; // the driver makes it in attachTo
        place = (u8*)0;
        secure = false;
        digits = false;
        onChange = (callback void(UXTextField * sender))0;
        onSubmit = (callback void(UXTextField * sender))0;
        onEndEditing = (callback void(UXTextField * sender))0;
        onKey = (callback bool(UXTextField * sender, i32 key))0;
        endPressX = (i32)-1;
        endPressY = (i32)-1;
        editable = true;
        }
    // false: the field is read-only -- its text can still be selected and copied, but not changed by
    // the user (the app's setText still sets it).  Native fields follow on the next display, whenever it
    // is set: AppKit, GTK, Win32 (a read-only edit), Android; a drawn field ignores typing.
    void setEditable(bool on)
        {
        editable = on;
        if (owner != (UXViewTree*)0)
            {
            self.setNeedsDisplay();
            }
        }
    bool isEditable(void)
        {
        return editable;
        }
    i32 nativeEditable(void)
        {
        return editable ? (i32)1 : (i32)0;
        }

    void dealloc(void)
        {
        if (editor != (pointer)0)
            {
            gDriver.fieldEditorFree(editor);
            }
        }

    UXKind kind(void)
        {
        return UXKindField;
        }

    void attachTo(UXViewTree* t, UXRect frame)
        {
        super.attachTo(t, frame);
        editor = gDriver.fieldEditorNew(buf, (i32)cap); // a field's content is its editor
        t.setSpecOf(index, editor);
        t.setPeerOf(index, (pointer)self); // so a native backend can call fieldDidChange
        t.setEditableOf(index, true);
        if (place != (u8*)0)
            {
            gDriver.fieldEditorSetPlaceholder(editor, place);
            }
        if (secure)
            {
            gDriver.fieldEditorSetSecure(editor, (i32)1);
            }
        }

    void setOnChange(callback c void(UXTextField* sender))
        {
        onChange = c;
        }

    // "The line is done": called when Return is pressed in the field.  A command line, a search
    // box and a login form all want it, and none of them wants to be told a CR was typed -- which
    // is the difference between a client that has a text field in it and one whose field is an
    // imitation (see fieldDidSubmit).
    void setOnSubmit(callback c void(UXTextField* sender))
        {
        onSubmit = c;
        }
    // Editing is over: the focus left the field, however (a click in another field, Tab, Return, the
    // window going).  A token field turns what was typed into a token here, as the platform's does.
    void setOnEndEditing(callback c void(UXTextField* sender))
        {
        onEndEditing = c;
        }
    // Up, Down, Escape, Backspace at the start, Tab, Shift-Tab and Return (UX_FIELD_KEY_*), before the
    // field acts on them -- Tab before it moves the focus, Return before onSubmit: c
    // returns true when it took the key (moved through a list of suggestions, closed it, removed a
    // token), and the field then does nothing with it.  On the web the page's own field cannot wait for
    // the answer: it keeps Up and Down from moving the caret while a handler is set, and Escape and
    // Backspace at the start do nothing there anyway.
    void setOnKey(callback c bool(UXTextField* sender, i32 key))
        {
        onKey = c;
        }
    bool wantsKeys(void)
        {
        return onKey != (callback bool(UXTextField * sender, i32 key))0;
        }
    // ---- the selection, in code points ------------------------------------------------------------
    // Positions count code points (characters as Unicode numbers them) in the field's UTF-8 text: "é" is
    // one, an emoji is one, whatever the platform's own field counts in (UTF-16 units on AppKit, iOS,
    // Android and the web).  A native field answers while it holds a selection (always on Win32, GTK and
    // Android; while it has the keyboard on AppKit, iOS and the web); otherwise UXKit keeps it.
    static i32 cpCount(u8* s, i32 bytes)
        {
        i32 n = (i32)0;
        for (i32 i = (i32)0; i < bytes && s[i] != (u8)0; i = i + (i32)1)
            {
            if ((s[i] & (u8)$C0) != (u8)$80)
                {
                n = n + (i32)1;
                }
            }
        return n;
        }
    static i32 cpToByte(u8* s, i32 cp)
        {
        i32 i = (i32)0;
        i32 n = (i32)0;
        while (s[i] != (u8)0)
            {
            if ((s[i] & (u8)$C0) != (u8)$80)
                {
                if (n == cp)
                    {
                    return i;
                    }
                n = n + (i32)1;
                }
            i = i + (i32)1;
            }
        return i;
        }
    i32 byteLength(void)
        {
        i32 n = (i32)0;
        while (buf[n] != (u8)0)
            {
            n = n + (i32)1;
            }
        return n;
        }
    // the native field's selection, when it holds one: true, and start and length in code points
    bool nativeSelection(i32* start, i32* length)
        {
        callback f i32(pointer ed, i32 handle, i32 node, i32* s, i32* l) = &gDriver.fieldGetSelection;
        if (!f || owner == (UXViewTree*)0)
            {
            return false;
            }
        if (owner.winHandle == (i32)0)
            {
            return false;
            }
        return f(editor, owner.winHandle, (i32)index, start, length) != (i32)0;
        }
    // Where the caret is (the selection's start) and how much is selected, in code points.
    i32 selectionStart(void)
        {
        i32 s = (i32)0;
        i32 l = (i32)0;
        if (self.nativeSelection(&s, &l))
            {
            return s;
            }
        i32 b = caret < (i32)0 ? (i32)0 : caret;
        i32 n = self.byteLength();
        return UXTextField.cpCount(buf, b > n ? n : b);
        }
    i32 selectionLength(void)
        {
        i32 s = (i32)0;
        i32 l = (i32)0;
        if (self.nativeSelection(&s, &l))
            {
            return l;
            }
        return selLen;
        }
    // Put the caret at start (length 0) or select length characters from it, e.g. "range" in
    // "=SUM(range)" to be typed over.  Clamped to the text.
    void setSelection(i32 start, i32 length)
        {
        i32 total = UXTextField.cpCount(buf, self.byteLength());
        i32 s = start < (i32)0 ? (i32)0 : (start > total ? total : start);
        i32 l = length < (i32)0 ? (i32)0 : (s + length > total ? total - s : length);
        caret = UXTextField.cpToByte(buf, s);
        selLen = l;
        callback f i32(pointer ed, i32 handle, i32 node, i32 s, i32 l) = &gDriver.fieldSetSelection;
        if (f) // (a callback is never an operand of && here: wasm32 misreads one, #1123)
            {
            if (owner != (UXViewTree*)0)
                {
                if (owner.winHandle != (i32)0)
                    {
                    f(editor, owner.winHandle, (i32)index, s, l);
                    }
                }
            }
        self.setNeedsDisplay();
        }
    // Type text over the selection (or at the caret), as the user would: the platform's own edit where
    // it has the selection (undoable there), the field's onChange once, and the caret after what went in.
    void replaceSelection(u8* text)
        {
        u8* t = text != (u8*)0 ? text : (u8*)"";
        callback f i32(pointer ed, i32 handle, i32 node, u8* text) = &gDriver.fieldReplaceSelection;
        if (f)
            {
            if (owner != (UXViewTree*)0)
                {
                if (owner.winHandle != (i32)0)
                    {
                    if (f(editor, owner.winHandle, (i32)index, t) != (i32)0)
                        {
                        return; // the platform's change notice synced the text and fired onChange
                        }
                    }
                }
            }
        // UXKit's own: splice the text, as much of it as fits, at the selection
        i32 n = self.byteLength();
        i32 sb = caret < (i32)0 ? (i32)0 : (caret > n ? n : caret);
        i32 eb = UXTextField.cpToByte(buf, UXTextField.cpCount(buf, sb) + selLen);
        i32 tn = (i32)0;
        while (t[tn] != (u8)0)
            {
            tn = tn + (i32)1;
            }
        i32 room = (i32)cap - (i32)1 - (n - (eb - sb));
        if (tn > room)
            {
            tn = room < (i32)0 ? (i32)0 : room;
            while (tn > (i32)0 && (t[tn] & (u8)$C0) == (u8)$80)
                {
                tn = tn - (i32)1; // not through the middle of a character
                }
            }
        u8* tail = UXStr.dup(buf + eb);
        for (i32 i = (i32)0; i < tn; i = i + (i32)1)
            {
            buf[sb + i] = t[i];
            }
        i32 j = (i32)0;
        while (tail[j] != (u8)0)
            {
            buf[sb + tn + j] = tail[j];
            j = j + (i32)1;
            }
        buf[sb + tn + j] = (u8)0;
        free((pointer)tail);
        caret = sb + tn;
        selLen = (i32)0;
        self.setNeedsDisplay();
        self.fieldDidChange();
        }

    // the driver: one of those keys reached the native field; true when the owner took it
    bool fieldKey(i32 key)
        {
        if (!onKey)
            {
            return false;
            }
        return onKey(self, key);
        }
    // the driver: Tab or Shift-Tab reached a field that could not wait for the owner's answer (the web)
    // and the owner did not take it: move the focus on as Tab does
    void fieldTabDeclined(bool forward)
        {
        UXEvent* e = new UXEvent();
        e.kind = (u8)UXEventKeyDown;
        e.key = (u16)UX_KEY_TAB;
        e.modifiers = forward ? (u16)0 : (u16)UX_MOD_SHIFT;
        super.keyDown(e); // up the chain to the window, which moves the focus
        }
    // the driver: a native field's editing ended (any movement); (x, y) the press that ended it, in the
    // window's content, or -1 when it was not a press (Tab, Return, the window going)
    void fieldDidEndEditingAt(i32 x, i32 y)
        {
        endPressX = x;
        endPressY = y;
        if (onEndEditing)
            {
            onEndEditing(self);
            }
        endPressX = (i32)-1;
        endPressY = (i32)-1;
        }
    void fieldDidEndEditing(void)
        {
        self.fieldDidEndEditingAt((i32)-1, (i32)-1);
        }

    // A grey prompt shown while the field is empty.  Set it before OR after attach.
    // The placeholder is copied, as a title is: the caller's string may be a temporary (a String's
    // cString), and the drivers read it later.
    void setPlaceholder(u8* s)
        {
        u8* old = place;
        place = s != (u8*)0 ? UXStr.dup(s) : (u8*)0;
        if (editor != (pointer)0)
            {
            gDriver.fieldEditorSetPlaceholder(editor, place);
            }
        if (old != (u8*)0)
            {
            free((pointer)old);
            }
        self.setNeedsDisplay();
        }

    // Text the platform must not learn from or send anywhere (a recovery phrase): still shown, unlike
    // secure, but no spellcheck, correction, completion, prediction, keyboard learning or writing
    // tools, as far as each platform lets an app say so; and never recorded by the input tap.
    void setSensitive(bool on)
        {
        sensitive = on;
        callback f void(pointer ed, i32 on) = &gDriver.fieldEditorSetSensitive;
        if (f) // (a callback is never an operand of && here: wasm32 misreads one, #1123)
            {
            if (editor != (pointer)0)
                {
                f(editor, on ? (i32)1 : (i32)0);
                }
            }
        self.setNeedsDisplay();
        }
    // A number to type (a code, a long number): a phone or tablet shows its number pad for it and
    // corrects nothing; the web's input asks for a numeric keyboard.  Nothing else is kept out: what is
    // typed or pasted is the owner's to check.  Before or after the field is shown; ignored where there is
    // no on-screen keyboard.
    void setDigits(bool on)
        {
        digits = on;
        self.setNeedsDisplay(); // the backend gives the native field its keyboard at the next display
        }
    // Empty the field and zero the text UXKit holds for it (the buffer), so nothing is left behind.
    void wipe(void)
        {
        for (u16 i = (u16)0; i < cap; i = i + (u16)1)
            {
            buf[i] = (u8)0;
            }
        caret = (i32)0;
        self.setNeedsDisplay();
        }
    // Mask input as a password.  Set it before attach (the native control type is chosen then).
    void setSecure(bool on)
        {
        secure = on;
        if (editor != (pointer)0)
            {
            gDriver.fieldEditorSetSecure(editor, on ? (i32)1 : (i32)0);
            }
        self.setNeedsDisplay();
        }

    // The backend calls this after the native field's text changed (buf already synced); on GEM
    // the neutral keyDown IS the edit engine, so it calls it directly.  One notification path.
    // BOTH native backends funnel here after syncing the buffer (Win32 EN_CHANGE, AppKit
    // controlTextDidChange), so one announcement covers them — the same reason scrollTo is the only
    // place a scroll is announced.  The text is COPIED: the field's buffer keeps changing as the
    // user types, and a recording must hold what was typed then, not what is there now.
    void fieldDidChange(void)
        {
        if (gEventTap != (callback void(UXEvent * e))0 && !gInputReplay && !sensitive && !secure)
            {
            UXEvent* ev = new UXEvent();
            ev.kind = (u8)UXEventTextChanged;
            ev.a = (i32)self.index;
            ev.data = (Object*)String.withCString(self.text()); // copied: the buffer keeps changing
            gEventTap(ev);
            }
        if (onChange)
            {
            onChange(self);
            }
        }

    // The backend calls this when its native control reports Return (AppKit: controlTextDidEndEditing
    // with a return movement; GTK: the entry's "activate"; iOS: editing-end-on-exit; Android: the
    // IME's done action; Win32: a Return key aimed at the EDIT child, which DISCARDS it and so can
    // never be seen as a character), and the neutral keyDown calls it directly where the toolkit's
    // own editor is what sees the key (GEM, the synthetic Win32 path, headless AppKit, web).  One
    // path, like fieldDidChange.
    //
    // Deliberately NOT an event-tap kind: the keystroke that caused it is already on the tap as
    // UXEventKeyDown, so a recording holds everything a replay needs.  What the tap records is
    // INPUT; a submit is a callback, like a button's action.
    void fieldDidSubmit(void)
        {
        if (onSubmit)
            {
            onSubmit(self);
            }
        }

    // The driver: Return reached a native field that reports it as "submit" (GTK's activate, iOS's
    // end-on-exit, Android's IME action, Win32, the web): the owner's onKey first, then onSubmit.
    void fieldReturnPressed(void)
        {
        if (self.fieldKey((i32)UX_FIELD_KEY_RETURN))
            {
            return;
            }
        self.fieldDidSubmit();
        }

    // A per-input-position validation string — '9' digits, 'A' upper+space, 'a' letters,
    // 'X' anything...  the edit engine enforces it on every keystroke, for free.
    void setValidation(u8* v)
        {
        gDriver.fieldEditorSetValid(editor, v);
        }

    u8* text(void)
        {
        return buf;
        }
    void setText(u8* s)
        {
        u16 i = (u16)0;
        while (s[i] != (u8)0 && i < cap - (u16)1)
            {
            buf[i] = s[i];
            i = i + (u16)1;
            }
        buf[i] = (u8)0;
        caret = (i32)i;
        selLen = (i32)0;
        // Where the field is the platform's own and already made, show the text there now, in its editor
        // (a field being edited has one of its own), without a change report: this is the app's text, not
        // the user's.  When that changed what the field shows, the caret goes to the end, nothing
        // selected, as here; the same text again leaves the user's caret where it is.
        if (gDriver != (UXViewDriver*)0)
            {
            callback f i32(pointer ed, i32 handle, i32 node, u8* text) = &gDriver.fieldSetText;
            if (f) // (a callback is never an operand of && here: wasm32 misreads one, #1123)
                {
                if (owner != (UXViewTree*)0)
                    {
                    if (owner.winHandle != (i32)0)
                        {
                        if (f(editor, owner.winHandle, (i32)index, buf) == (i32)1)
                            {
                            self.setSelection(UXTextField.cpCount(buf, (i32)i), (i32)0);
                            }
                        }
                    }
                }
            }
        self.setNeedsDisplay();
        }

    // ---- first responder: focus IS the caret ---------------------------------
    bool acceptsFirstResponder(void)
        {
        return self.isEnabled();
        }

    bool becomeFirstResponder(void)
        {
        owner.editText(index, (i32)0, &caret, (i32)UXEditBegin);
        // where the field is the platform's own, the keyboard goes to it too (a no-op when it has it)
        callback f void(pointer ed, i32 handle, i32 node) = &gDriver.fieldFocus;
        if (f) // (a callback is never an operand of && here: wasm32 misreads one, #1123)
            {
            if (owner.winHandle != (i32)0)
                {
                f(editor, owner.winHandle, (i32)index);
                }
            }
        self.setNeedsDisplay();
        return true;
        }

    // Where the field is the platform's own control (the backend gives it the keyboard, fieldFocus), the
    // keyboard is its: the window does not move the platform's focus to the drawn content after it
    // (UXWindow.makeFirstResponder), which on iOS took it straight back from the field.
    bool keyboardIsNative(void)
        {
        if (gDriver == (UXViewDriver*)0 || owner == (UXViewTree*)0)
            {
            return false;
            }
        callback f void(pointer ed, i32 handle, i32 node) = &gDriver.fieldFocus;
        if (f) // (a callback is never an operand of && here: wasm32 misreads one, #1123)
            {
            return owner.winHandle != (i32)0;
            }
        return false;
        }
    bool resignFirstResponder(void)
        {
        owner.editText(index, (i32)0, &caret, (i32)UXEditEnd);
        self.setNeedsDisplay();
        self.fieldDidEndEditing(); // the toolkit moving the focus away (a drawn field)
        return true;
        }

    // ---- the whole of "text editing" -----------------------------------------
    void keyDown(UXEvent* e)
        {
        // Return ends the line, and only a field that asked to hear about it consumes it -- every
        // other field keeps the old behaviour of passing the key up the chain (a window that binds
        // Return itself still gets it).  Both CR and LF, because the backends disagree on which one
        // a Return key is: GEM and Win32 arrive as 13, some keymaps as 10.
        bool isReturn = e.key == (u16)13 || e.key == (u16)10;
        if (isReturn && onKey)
            {
            if (self.fieldKey((i32)UX_FIELD_KEY_RETURN))
                {
                return;
                }
            }
        if (onSubmit != (callback void(UXTextField * sender))0 && isReturn)
            {
            self.fieldDidSubmit();
            return;
            }
        // the keys the owner may take first (a drawn field: GEM, headless, the synthetic paths)
        if (onKey)
            {
            i32 fk = (i32)0;
            u16 sc = e.key & (u16)UX_KEY_SCAN;
            u16 ac = e.key & (u16)UX_KEY_ASCII;
            if (sc == (u16)UX_KEY_UP)
                {
                fk = (i32)UX_FIELD_KEY_UP;
                }
            else if (sc == (u16)UX_KEY_DOWN)
                {
                fk = (i32)UX_FIELD_KEY_DOWN;
                }
            else if (ac == (u16)27)
                {
                fk = (i32)UX_FIELD_KEY_ESCAPE;
                }
            else if (ac == (u16)8 && caret == (i32)0 && selLen == (i32)0)
                {
                fk = (i32)UX_FIELD_KEY_BACKSPACE_AT_START;
                }
            else if (ac == (u16)UX_KEY_TAB)
                {
                fk = (e.modifiers & (u16)UX_MOD_SHIFT) != (u16)0 ? (i32)UX_FIELD_KEY_BACKTAB : (i32)UX_FIELD_KEY_TAB;
                }
            if (fk != (i32)0 && self.fieldKey(fk))
                {
                return;
                }
            }
        // read-only: what would change the text (a character, Backspace, Delete) is swallowed; the keys
        // that move the caret still do
        if (!editable && (e.key == (u16)8 || e.key == (u16)127 || (e.key >= (u16)32 && e.key < (u16)0xF700)))
            {
            return;
            }
        i32 used = owner.editText(index, (i32)e.key, &caret, (i32)UXEditKey);
        if (used != (i32)0)
            {
            selLen = (i32)0;
            self.setNeedsDisplay(); // objc_edit redrew the field; we still owe the
            self.fieldDidChange();  // GEM path: the neutral keyDown IS the edit engine
            return;                 // window a damage rect for the composite
            }
        super.keyDown(e); // not ours (Tab, Return, a shortcut) -> up the chain
        }
    }
