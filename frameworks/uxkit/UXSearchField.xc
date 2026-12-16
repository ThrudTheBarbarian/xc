// UXSearchField.xc — a search field with scope tokens: free text, and tokens that say where to look
// ("From: Bob", "Subject: invoice" in a mail client; "Kiln: 3", "Shift: night" in a works log).
//
// The app gives the scopes (an id it chooses and the name shown); the field knows nothing else about
// them.  The user types; as they type, a list under the field offers the text in each scope ("From:
// bob", "Subject: bob", ...) or what the delegate suggests, and choosing one turns the text into a
// token.  Typing a scope's name (or id) and a colon first ("from:bob") offers that scope's token at
// the top, and Return takes it.  Return otherwise searches.  The query is the tokens, each a scope id
// and a value, plus the free text; it is delivered on every change and on Return, and it goes to a
// string and back for storage (queryString / setQueryString).
//
// The typing is a UXTextField, so it is the platform's own field on every backend (IME, selection,
// the soft keyboard); the magnifier, the chips, the clear button and the list of suggestions are drawn
// by the toolkit, as UXTokenField draws its chips, so they look and behave the same everywhere.  The
// field hears Up, Down, Escape and Backspace at the start from the platform's field
// (UXTextField.setOnKey): Up and Down move through the suggestions, Escape closes them (or, with none
// shown, clears the search), and Backspace at the start selects the last token, then removes it.
#import "UXView.xc"
#import "UXControl.xc"
#import "UXGraphics.xc"
#import "UXGeometry.xc"
#import "UXPainter.xc"
#import "UXTextLayout.xc"
#import "UXEvent.xc"
#import "UXString.xc"
#import "UXWindow.xc"     // UXAccessibility.announce
#import "UXDesignable.xc" // the `outlet` field below auto-conforms to it

#define UX_SEARCH_H 26     // the field's height
#define UX_SEARCH_CHIP 20  // a token's height
#define UX_SEARCH_TEXT 13  // the text size in chips and the list
#define UX_SEARCH_X 14     // a chip's remove button
#define UX_SEARCH_ROW 22   // a suggestion's row
#define UX_SEARCH_GLASS 22 // the magnifier's room at the left
#define UX_SEARCH_CLEAR 20 // the clear button's room at the right
#define UX_SEARCH_ROWS 8   // suggestions shown at most

// A scope: the id the app chose and the name the user sees.
class UXSearchScope : Object
    {
    String* ident;
    String* name;
    }
// A token: a scope id and the value to look for in it.  x, y, w: where its chip is.
class UXSearchToken : Object
    {
    String* scope;
    String* value;
    i16 x;
    i16 w;
    }
// One line of the list under the field: a token to make (scope and value), or, with no scope, a whole
// query to put back (a recent search, as its queryString).  label: what the line shows; nil shows
// "Name: value".
class UXSearchSuggestion : Object
    {
    String* scope;
    String* value;
    String* label;
    static UXSearchSuggestion* token(u8* scope, u8* value, u8* label)
        {
        UXSearchSuggestion* s = new UXSearchSuggestion();
        s.scope = String.withCString(scope != (u8*)0 ? scope : (u8*)"");
        s.value = String.withCString(value != (u8*)0 ? value : (u8*)"");
        s.label = label != (u8*)0 ? String.withCString(label) : (String*)0;
        return s;
        }
    static UXSearchSuggestion* query(u8* queryString, u8* label)
        {
        return UXSearchSuggestion.token((u8*)"", queryString, label);
        }
    bool isQuery(void)
        {
        return scope.byteLength() == (u32)0;
        }
    }

protocol UXSearchFieldDelegate
    {
    // What to offer for the text typed so far (text is what follows a typed "scope:", if any; scope is
    // that scope's id, or nil).  Nil: the field offers the text in each scope itself.
    optional Array<UXSearchSuggestion>* searchSuggestions(UXSearchField * f, u8* text, u8* scope);
    // What to offer when the field is empty and the user asks (Down): recent searches, as queries.
    optional Array<UXSearchSuggestion>* searchRecent(UXSearchField * f);
    // The query changed (a token added or removed, the text edited, the search cleared).
    optional void searchDidChange(UXSearchField * f);
    // Return: search now.
    optional void searchSubmitted(UXSearchField * f);
    }

class UXSearchField : UXView
    {
    Array<UXSearchScope>* scopes;
    Array<UXSearchToken>* tokens;
    UXSearchChips* chips;
    UXTextField* entry;
    UXSearchList* list;
    weak : outlet UXSearchFieldDelegate* delegate;
    callback onChange void(UXSearchField* sender);
    callback onSubmit void(UXSearchField* sender);
    i32 selected;    // the selected token (Backspace selected it), or -1
    i32 highlighted; // the highlighted suggestion, or -1
    bool muted;      // while the entry's text is set from here
    String* lastText; // the text as last seen: a platform field may report a change that is none
    String* said;     // what tokenLabel, suggestionLabel and queryString last returned: kept here, so the
                      // characters they hand back outlive the call (until the next one)

    void init(void)
        {
        super.init();
        scopes = new Array();
        tokens = new Array();
        chips = new UXSearchChips();
        chips.field = self;
        entry = new UXTextField();
        entry.setOnChange(&self.typed);
        entry.setOnSubmit(&self.submitted);
        entry.setOnKey(&self.key);
        list = (UXSearchList*)0;
        delegate = (UXSearchFieldDelegate*)0;
        onChange = (callback void(UXSearchField * sender))0;
        onSubmit = (callback void(UXSearchField * sender))0;
        selected = (i32)-1;
        highlighted = (i32)-1;
        muted = false;
        lastText = String.withCString((u8*)"");
        said = String.withCString((u8*)"");
        }
    void attachTo(UXViewTree* t, UXRect frame)
        {
        super.attachTo(t, frame);
        self.addSubview(chips, UXGeom.make((i16)0, (i16)0, frame.w, frame.h));
        self.addSubview(entry, UXGeom.make((i16)UX_SEARCH_GLASS, (i16)2, (i16)((i32)frame.w - (i32)UX_SEARCH_GLASS - (i32)UX_SEARCH_CLEAR),
                                           (i16)((i32)frame.h - (i32)4)));
        self.relayout();
        }

    // ---- the app's side ----------------------------------------------------------------------
    void setDelegate(UXSearchFieldDelegate* d)
        {
        delegate = d;
        }
    void setOnChange(callback c void(UXSearchField* sender))
        {
        onChange = c;
        }
    void setOnSubmit(callback c void(UXSearchField* sender))
        {
        onSubmit = c;
        }
    void setPlaceholder(u8* s)
        {
        entry.setPlaceholder(s);
        }
    // A scope the user can search in: the app's id for it, and its name ("From").
    void addScope(u8* ident, u8* name)
        {
        UXSearchScope* s = new UXSearchScope();
        s.ident = String.withCString(ident);
        s.name = String.withCString(name);
        scopes.add(s);
        }
    void removeAllScopes(void)
        {
        scopes.removeAll();
        }
    i32 scopeCount(void)
        {
        return (i32)scopes.count();
        }
    // A scope's name for its id (the id itself when there is no such scope).
    u8* scopeName(u8* ident)
        {
        for (u32 i = (u32)0; i < scopes.count(); i = i + (u32)1)
            {
            UXSearchScope* s = (UXSearchScope*)scopes.get(i);
            if (UXStr.same(s.ident.cString(), ident))
                {
                return s.name.cString();
                }
            }
        return ident;
        }
    i32 tokenCount(void)
        {
        return (i32)tokens.count();
        }
    u8* tokenScope(i32 i)
        {
        UXSearchToken* t = self.tokenAt(i);
        return t != (UXSearchToken*)0 ? t.scope.cString() : (u8*)0;
        }
    u8* tokenValue(i32 i)
        {
        UXSearchToken* t = self.tokenAt(i);
        return t != (UXSearchToken*)0 ? t.value.cString() : (u8*)0;
        }
    // A token's words, as its chip shows them and a screen reader says them ("From: Bob").
    u8* tokenLabel(i32 i)
        {
        UXSearchToken* t = self.tokenAt(i);
        if (t == (UXSearchToken*)0)
            {
            return (u8*)0;
            }
        u8* a = UXStr.append(self.scopeName(t.scope.cString()), (u8*)": ");
        u8* b = UXStr.append(a, t.value.cString());
        free((pointer)a);
        said = String.withCString(b);
        free((pointer)b);
        return said.cString();
        }
    void addToken(u8* scope, u8* value)
        {
        UXSearchToken* t = new UXSearchToken();
        t.scope = String.withCString(scope);
        t.value = String.withCString(value);
        tokens.add(t);
        selected = (i32)-1;
        self.changed();
        }
    void removeTokenAt(i32 i)
        {
        if (i < (i32)0 || i >= (i32)tokens.count())
            {
            return;
            }
        tokens.removeAt((u32)i);
        selected = (i32)-1;
        self.changed();
        }
    i32 selectedToken(void)
        {
        return selected;
        }
    // The free text: what is typed and not a token.
    u8* freeText(void)
        {
        return entry.text();
        }
    void setFreeText(u8* s)
        {
        self.setEntry(s != (u8*)0 ? s : (u8*)"");
        self.changed();
        }
    UXTextField* textField(void)
        {
        return entry;
        }
    // Everything off: tokens, text, the list.
    void clear(void)
        {
        tokens.removeAll();
        selected = (i32)-1;
        self.hideSuggestions();
        self.setEntry((u8*)"");
        self.changed();
        }
    bool isEmpty(void)
        {
        return tokens.count() == (u32)0 && UXSearchField.len(entry.text()) == (i32)0;
        }

    // ---- the query as a string, for storage ---------------------------------------------------
    // Each token as scope:"value", then the free text as "text", separated by spaces; a quote or a
    // backslash inside a value is escaped with a backslash.  setQueryString reads it back exactly.
    u8* queryString(void)
        {
        String* out = String.withCString((u8*)"");
        for (u32 i = (u32)0; i < tokens.count(); i = i + (u32)1)
            {
            UXSearchToken* t = (UXSearchToken*)tokens.get(i);
            if (out.byteLength() > (u32)0)
                {
                out.append(String.withCString((u8*)" "));
                }
            out.append(t.scope);
            out.append(String.withCString((u8*)":"));
            UXSearchField.appendQuoted(out, t.value.cString());
            }
        u8* ft = entry.text();
        if (UXSearchField.len(ft) > (i32)0)
            {
            if (out.byteLength() > (u32)0)
                {
                out.append(String.withCString((u8*)" "));
                }
            UXSearchField.appendQuoted(out, ft);
            }
        said = out;
        return said.cString();
        }
    // Put a stored query back (tokens and text); false, and the field unchanged, when s is not one.
    bool setQueryString(u8* s)
        {
        Array<UXSearchToken>* got = new Array();
        String* text = String.withCString((u8*)"");
        i32 n = UXSearchField.len(s);
        i32 i = (i32)0;
        while (i < n)
            {
            while (i < n && s[i] == (u8)32)
                {
                i = i + (i32)1;
                }
            if (i >= n)
                {
                break;
                }
            String* scope = (String*)0;
            if (s[i] != (u8)34)
                {
                i32 a = i;
                while (i < n && s[i] != (u8)58 && s[i] != (u8)32 && s[i] != (u8)34)
                    {
                    i = i + (i32)1;
                    }
                if (i >= n || s[i] != (u8)58 || i == a)
                    {
                    return false;
                    }
                scope = UXSearchField.slice(s, a, i);
                i = i + (i32)1; // the colon
                }
            if (i >= n || s[i] != (u8)34)
                {
                return false;
                }
            i = i + (i32)1;
            String* v = String.withCString((u8*)"");
            bool closed = false;
            while (i < n)
                {
                u8 c = s[i];
                if (c == (u8)92 && i + (i32)1 < n)
                    {
                    v.append(UXSearchField.slice(s, i + (i32)1, i + (i32)2));
                    i = i + (i32)2;
                    continue;
                    }
                if (c == (u8)34)
                    {
                    closed = true;
                    i = i + (i32)1;
                    break;
                    }
                v.append(UXSearchField.slice(s, i, i + (i32)1));
                i = i + (i32)1;
                }
            if (!closed)
                {
                return false;
                }
            if (scope != (String*)0)
                {
                UXSearchToken* t = new UXSearchToken();
                t.scope = scope;
                t.value = v;
                got.add(t);
                }
            else
                {
                text = v;
                }
            }
        tokens = got;
        selected = (i32)-1;
        self.hideSuggestions();
        self.setEntry(text.cString());
        self.changed();
        return true;
        }

    // ---- suggestions --------------------------------------------------------------------------
    bool suggestionsShown(void)
        {
        return list != (UXSearchList*)0 && !list.isHidden();
        }
    i32 suggestionCount(void)
        {
        return self.suggestionsShown() ? (i32)list.items.count() : (i32)0;
        }
    UXSearchSuggestion* suggestionAt(i32 k)
        {
        if (k < (i32)0 || k >= self.suggestionCount())
            {
            return (UXSearchSuggestion*)0;
            }
        return (UXSearchSuggestion*)list.items.get((u32)k);
        }
    // A suggestion's line: its label, or "Name: value".
    u8* suggestionLabel(i32 k)
        {
        UXSearchSuggestion* s = self.suggestionAt(k);
        if (s == (UXSearchSuggestion*)0)
            {
            return (u8*)0;
            }
        if (s.label != (String*)0)
            {
            return s.label.cString();
            }
        if (s.isQuery())
            {
            return s.value.cString();
            }
        u8* a = UXStr.append(self.scopeName(s.scope.cString()), (u8*)": ");
        u8* b = UXStr.append(a, s.value.cString());
        free((pointer)a);
        said = String.withCString(b);
        free((pointer)b);
        return said.cString();
        }
    i32 highlightedSuggestion(void)
        {
        return highlighted;
        }
    // Take suggestion k: its token, or the query it puts back.
    void chooseSuggestion(i32 k)
        {
        UXSearchSuggestion* s = self.suggestionAt(k);
        if (s == (UXSearchSuggestion*)0)
            {
            return;
            }
        self.hideSuggestions();
        if (s.isQuery())
            {
            self.setQueryString(s.value.cString());
            return;
            }
        tokens.add(UXSearchField.makeToken(s.scope.cString(), s.value.cString()));
        selected = (i32)-1;
        self.setEntry((u8*)"");
        self.changed();
        }

    // ---- the entry's events -------------------------------------------------------------------
    void typed(UXTextField* sender)
        {
        if (muted)
            {
            return;
            }
        // the text put back into the platform's field after a repaint (Win32's EDIT then reports a
        // change): nothing typed, so the list and its lit line stay as they are
        if (UXStr.same(lastText.cString(), entry.text()))
            {
            return;
            }
        lastText = String.withCString(entry.text());
        selected = (i32)-1;
        self.offerFor(entry.text());
        self.changed();
        }
    void submitted(UXTextField* sender)
        {
        if (highlighted >= (i32)0 && highlighted < self.suggestionCount())
            {
            self.chooseSuggestion(highlighted);
            return;
            }
        // "scope:value" typed out in full: that token
        String* sc = (String*)0;
        String* val = (String*)0;
        if (self.splitScoped(entry.text(), &sc, &val) && val.byteLength() > (u32)0)
            {
            tokens.add(UXSearchField.makeToken(sc.cString(), val.cString()));
            self.setEntry((u8*)"");
            self.hideSuggestions();
            self.changed();
            return;
            }
        self.hideSuggestions();
        self.submit();
        }
    // Up, Down, Escape and Backspace at the start, from the platform's field; true when taken.
    bool key(UXTextField* sender, i32 k)
        {
        if (k == (i32)UX_FIELD_KEY_DOWN || k == (i32)UX_FIELD_KEY_UP)
            {
            if (!self.suggestionsShown())
                {
                if (k == (i32)UX_FIELD_KEY_UP)
                    {
                    return false;
                    }
                // Down with nothing offered: the recent searches (empty field) or the offers for the text
                if (UXSearchField.len(entry.text()) == (i32)0)
                    {
                    self.showRecent();
                    }
                else
                    {
                    self.offerFor(entry.text());
                    }
                if (!self.suggestionsShown())
                    {
                    return false;
                    }
                self.moveHighlight(highlighted < (i32)0 ? (i32)1 : (i32)0); // the first, or the one already lit
                return true;
                }
            self.moveHighlight(k == (i32)UX_FIELD_KEY_DOWN ? (i32)1 : (i32)-1);
            return true;
            }
        if (k == (i32)UX_FIELD_KEY_ESCAPE)
            {
            if (self.suggestionsShown())
                {
                self.hideSuggestions();
                return true;
                }
            if (!self.isEmpty())
                {
                self.clear();
                return true;
                }
            return false;
            }
        if (k == (i32)UX_FIELD_KEY_BACKSPACE_AT_START)
            {
            if (tokens.count() == (u32)0)
                {
                return false;
                }
            if (selected >= (i32)0)
                {
                self.removeTokenAt(selected);
                UXAccessibility.announce((u8*)"Token removed");
                }
            else
                {
                selected = (i32)tokens.count() - (i32)1;
                chips.setNeedsDisplay();
                UXAccessibility.announce(self.tokenLabel(selected));
                }
            return true;
            }
        return false;
        }

    // ---- presses on the drawn parts -----------------------------------------------------------
    // The token under x (in the field's coordinates), or -1.
    i32 tokenIndexAtX(i32 x)
        {
        for (u32 k = (u32)0; k < tokens.count(); k = k + (u32)1)
            {
            UXSearchToken* t = (UXSearchToken*)tokens.get(k);
            if (x >= (i32)t.x && x < (i32)t.x + (i32)t.w)
                {
                return (i32)k;
                }
            }
        return (i32)-1;
        }
    // Given the keyboard, the field types in its text field.
    UXView* keyFocusTarget(void)
        {
        return (UXView*)entry;
        }
    UXView* keyFocusTargetAt(i32 x, i32 y)
        {
        return (UXView*)entry;
        }
    void pressAt(i32 x, i32 y)
        {
        UXRect b = self.frame();
        if (!self.isEmpty() && x >= (i32)b.w - (i32)UX_SEARCH_CLEAR)
            {
            self.clear();
            return;
            }
        for (u32 k = (u32)0; k < tokens.count(); k = k + (u32)1)
            {
            UXSearchToken* t = (UXSearchToken*)tokens.get(k);
            if (x >= (i32)t.x && x < (i32)t.x + (i32)t.w)
                {
                if (x >= (i32)t.x + (i32)t.w - (i32)UX_SEARCH_X - (i32)2)
                    {
                    self.removeTokenAt((i32)k);
                    }
                else
                    {
                    selected = selected == (i32)k ? (i32)-1 : (i32)k;
                    chips.setNeedsDisplay();
                    }
                return;
                }
            }
        selected = (i32)-1;
        chips.setNeedsDisplay();
        }

    // ---- layout and drawing -------------------------------------------------------------------
    i32 chipWidth(i32 i)
        {
        u8* lab = self.tokenLabel(i);
        return (i32)8 + UXTextLayout.spanWidth(lab, (i32)0, UXSearchField.len(lab), (i32)UX_SEARCH_TEXT) + (i32)4 + (i32)UX_SEARCH_X;
        }
    // My size changed (a form's rules, a window resize, the app): the border layer and the typing field
    // follow, or the border is drawn at the old width (past a phone's edge).
    void sizeChanged(void)
        {
        self.relayout();
        }
    void relayout(void)
        {
        UXRect b = self.frame();
        i32 x = (i32)UX_SEARCH_GLASS;
        i32 right = (i32)b.w - (i32)UX_SEARCH_CLEAR;
        for (u32 k = (u32)0; k < tokens.count(); k = k + (u32)1)
            {
            UXSearchToken* t = (UXSearchToken*)tokens.get(k);
            i32 w = self.chipWidth((i32)k);
            i32 room = right - (i32)60 - x; // the typing keeps 60 points at least
            if (w > room)
                {
                w = room > (i32)UX_SEARCH_X + (i32)16 ? room : (i32)UX_SEARCH_X + (i32)16;
                }
            t.x = (i16)x;
            t.w = (i16)w;
            x = x + w + (i32)4;
            }
        if (entry.owner != (UXViewTree*)0)
            {
            i32 ew = right - x;
            entry.setFrame(UXGeom.make((i16)x, (i16)2, (i16)(ew > (i32)20 ? ew : (i32)20), (i16)((i32)b.h - (i32)4)));
            chips.setFrame(UXGeom.make((i16)0, (i16)0, b.w, b.h));
            chips.setNeedsDisplay();
            }
        }
    void drawField(UXGraphics* g)
        {
        UXRect b = self.bounds();
        bool dark = uxIsDarkAppearance();
        i32 bg = dark ? (i32)44 : (i32)255;
        i32 ln = dark ? (i32)90 : (i32)192;
        UXPainter.fillRoundRectRGB(g, b, (i32)7, ln, ln, ln + (i32)4);
        UXPainter.fillRoundRectRGB(g, UXGeom.make((i16)1, (i16)1, (i16)((i32)b.w - (i32)2), (i16)((i32)b.h - (i32)2)), (i32)6, bg, bg, bg);
        // the magnifier: a ring and a handle
        i32 ink = dark ? (i32)170 : (i32)110;
        i32 cy = (i32)b.h / (i32)2 - (i32)1;
        UXPainter.fillRoundRectRGB(g, UXGeom.make((i16)6, (i16)(cy - (i32)5), (i16)10, (i16)10), (i32)5, ink, ink, ink);
        UXPainter.fillRoundRectRGB(g, UXGeom.make((i16)8, (i16)(cy - (i32)3), (i16)6, (i16)6), (i32)3, bg, bg, bg);
        i16 hx[8];
        hx[0] = (i16)14; hx[1] = (i16)(cy + (i32)3);
        hx[2] = (i16)16; hx[3] = (i16)(cy + (i32)3);
        hx[4] = (i16)19; hx[5] = (i16)(cy + (i32)7);
        hx[6] = (i16)17; hx[7] = (i16)(cy + (i32)8);
        g.fillPolygonRGB(&hx[0], (i32)4, ink, ink, ink);
        // the chips
        for (u32 k = (u32)0; k < tokens.count(); k = k + (u32)1)
            {
            UXSearchToken* t = (UXSearchToken*)tokens.get(k);
            bool sel = (i32)k == selected;
            i32 fr = sel ? (i32)37 : dark ? (i32)52 : (i32)221;
            i32 fg = sel ? (i32)99 : dark ? (i32)72 : (i32)232;
            i32 fb = sel ? (i32)235 : dark ? (i32)110 : (i32)252;
            i32 tr = sel ? (i32)255 : dark ? (i32)225 : (i32)24;
            i32 tg = sel ? (i32)255 : dark ? (i32)232 : (i32)52;
            i32 tb = sel ? (i32)255 : dark ? (i32)245 : (i32)120;
            UXRect r = UXGeom.make(t.x, (i16)(((i32)b.h - (i32)UX_SEARCH_CHIP) / (i32)2), t.w, (i16)UX_SEARCH_CHIP);
            UXPainter.fillRoundRectRGB(g, r, (i32)UX_SEARCH_CHIP / (i32)2, fr, fg, fb);
            g.drawTextFontRGBA(self.tokenLabel((i32)k), (i16)((i32)t.x + (i32)8), (i16)((i32)r.y + (i32)3), (u8*)"", (i32)UX_SEARCH_TEXT,
                               (i32)UXWEIGHT_NORMAL, false, tr, tg, tb, (i32)255);
            i32 cx = (i32)t.x + (i32)t.w - (i32)UX_SEARCH_X + (i32)1;
            i32 xy = (i32)r.y + (i32)6;
            for (i32 q = (i32)0; q < (i32)8; q = q + (i32)1)
                {
                g.fillRectRGB(UXGeom.make((i16)(cx + q), (i16)(xy + q), (i16)1, (i16)1), tr, tg, tb);
                g.fillRectRGB(UXGeom.make((i16)(cx + (i32)7 - q), (i16)(xy + q), (i16)1, (i16)1), tr, tg, tb);
                }
            }
        // the clear button: a grey disc with an x, while there is something to clear
        if (!self.isEmpty())
            {
            i32 cx = (i32)b.w - (i32)UX_SEARCH_CLEAR + (i32)3;
            i32 cg = dark ? (i32)120 : (i32)170;
            UXPainter.fillRoundRectRGB(g, UXGeom.make((i16)cx, (i16)(cy - (i32)6), (i16)14, (i16)14), (i32)7, cg, cg, cg);
            for (i32 q = (i32)0; q < (i32)6; q = q + (i32)1)
                {
                g.fillRectRGB(UXGeom.make((i16)(cx + (i32)4 + q), (i16)(cy - (i32)2 + q), (i16)1, (i16)1), bg, bg, bg);
                g.fillRectRGB(UXGeom.make((i16)(cx + (i32)9 - q), (i16)(cy - (i32)2 + q), (i16)1, (i16)1), bg, bg, bg);
                }
            }
        }

    // ---- accessibility ------------------------------------------------------------------------
    // The field's label and hint are its typing's too: that is where a screen reader lands to type.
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
    // Each token ("From: Bob", a search token), then the clear button.
    void accessibilityItems(Array* out)
        {
        UXRect a = chips.absoluteFrame();
        i32 top = (i32)a.y + ((i32)a.h - (i32)UX_SEARCH_CHIP) / (i32)2;
        for (u32 i = (u32)0; i < tokens.count(); i = i + (u32)1)
            {
            UXSearchToken* t = (UXSearchToken*)tokens.get(i);
            UXAccItem* ai = UXAccItem.withWords((i32)UX_ROLE_CUSTOM, UXStr.dup(self.tokenLabel((i32)i)), (i32)a.x + (i32)t.x, top, (i32)t.w,
                                                (i32)UX_SEARCH_CHIP);
            ai.roleDescription = (u8*)"search token";
            ai.hint = (u8*)"Backspace at the start of the search selects it, then removes it";
            out.add(ai);
            }
        if (!self.isEmpty())
            {
            out.add(UXAccItem.make((i32)UX_ROLE_BUTTON, (u8*)"Clear search", (i32)a.x + (i32)a.w - (i32)UX_SEARCH_CLEAR, top,
                                   (i32)UX_SEARCH_CLEAR, (i32)UX_SEARCH_CHIP));
            }
        }

    // ---- inside -------------------------------------------------------------------------------
    void changed(void)
        {
        self.relayout();
        if (onChange)
            {
            onChange(self);
            }
        callback f void(UXSearchField * fld) = &delegate.searchDidChange;
        if (f) // (nested: a callback is never an operand of && here, wasm32 misreads one, #1123)
            {
            if (delegate != (UXSearchFieldDelegate*)0)
                {
                f(self);
                }
            }
        }
    void submit(void)
        {
        if (onSubmit)
            {
            onSubmit(self);
            }
        callback f void(UXSearchField * fld) = &delegate.searchSubmitted;
        if (f) // (nested: a callback is never an operand of && here, wasm32 misreads one, #1123)
            {
            if (delegate != (UXSearchFieldDelegate*)0)
                {
                f(self);
                }
            }
        }
    // "name:value" or "id:value" (a scope's name or id, any case, then a colon): the scope's id and
    // the value, trimmed.
    bool splitScoped(u8* s, String** scope, String** value)
        {
        i32 n = UXSearchField.len(s);
        i32 c = (i32)0;
        while (c < n && s[c] != (u8)58)
            {
            c = c + (i32)1;
            }
        if (c >= n || c == (i32)0)
            {
            return false;
            }
        String* head = UXSearchField.trimmedSlice(s, (i32)0, c);
        for (u32 i = (u32)0; i < scopes.count(); i = i + (u32)1)
            {
            UXSearchScope* sc = (UXSearchScope*)scopes.get(i);
            if (UXSearchField.sameFold(head.cString(), sc.name.cString()) || UXSearchField.sameFold(head.cString(), sc.ident.cString()))
                {
                *scope = sc.ident;
                *value = UXSearchField.trimmedSlice(s, c + (i32)1, n);
                return true;
                }
            }
        return false;
        }
    // The list for what is typed: a typed "scope:" first, then the delegate's offers, or the text in
    // each scope.
    void offerFor(u8* s)
        {
        Array<UXSearchSuggestion>* got = new Array();
        String* sc = (String*)0;
        String* val = (String*)0;
        bool scoped = self.splitScoped(s, &sc, &val);
        u8* text = scoped ? val.cString() : s;
        if (UXSearchField.len(text) == (i32)0)
            {
            self.hideSuggestions();
            return;
            }
        if (scoped)
            {
            got.add(UXSearchSuggestion.token(sc.cString(), text, (u8*)0));
            }
        Array<UXSearchSuggestion>* asked = (Array<UXSearchSuggestion>*)0;
        callback f Array<UXSearchSuggestion>*(UXSearchField * fld, u8* t, u8* scope) = &delegate.searchSuggestions;
        if (f) // (nested: a callback is never an operand of && here, wasm32 misreads one, #1123)
            {
            if (delegate != (UXSearchFieldDelegate*)0)
                {
                asked = f(self, text, scoped ? sc.cString() : (u8*)0);
                }
            }
        if (asked != (Array<UXSearchSuggestion>*)0)
            {
            for (u32 i = (u32)0; i < asked.count(); i = i + (u32)1)
                {
                got.add(asked.get(i));
                }
            }
        else if (!scoped)
            {
            for (u32 i = (u32)0; i < scopes.count(); i = i + (u32)1)
                {
                UXSearchScope* one = (UXSearchScope*)scopes.get(i);
                got.add(UXSearchSuggestion.token(one.ident.cString(), text, (u8*)0));
                }
            }
        self.showSuggestions(got, scoped ? (i32)0 : (i32)-1);
        }
    void showRecent(void)
        {
        callback f Array<UXSearchSuggestion>*(UXSearchField * fld) = &delegate.searchRecent;
        Array<UXSearchSuggestion>* got = (Array<UXSearchSuggestion>*)0;
        if (f) // (nested: a callback is never an operand of && here, wasm32 misreads one, #1123)
            {
            if (delegate != (UXSearchFieldDelegate*)0)
                {
                got = f(self);
                }
            }
        if (got != (Array<UXSearchSuggestion>*)0)
            {
            self.showSuggestions(got, (i32)-1);
            }
        }
    void showSuggestions(Array<UXSearchSuggestion>* got, i32 hi)
        {
        if (got == (Array<UXSearchSuggestion>*)0 || got.count() == (u32)0)
            {
            self.hideSuggestions();
            return;
            }
        // over everything below: in the window's top view, under the field
        UXView* top = (UXView*)self;
        while (top.superview != (UXView*)0)
            {
            top = top.superview;
            }
        bool was = self.suggestionsShown();
        if (list == (UXSearchList*)0)
            {
            list = new UXSearchList();
            list.field = self;
            top.addSubview(list, UXGeom.make((i16)0, (i16)0, (i16)10, (i16)10));
            }
        list.items = got;
        highlighted = hi;
        UXRect fa = self.absoluteFrame();
        UXRect ta = top.absoluteFrame();
        i32 n = (i32)got.count() < (i32)UX_SEARCH_ROWS ? (i32)got.count() : (i32)UX_SEARCH_ROWS;
        list.setFrame(UXGeom.make((i16)((i32)fa.x - (i32)ta.x), (i16)((i32)fa.y - (i32)ta.y + (i32)fa.h + (i32)2), fa.w,
                                  (i16)(n * (i32)UX_SEARCH_ROW + (i32)2)));
        list.setHidden(false);
        list.setNeedsDisplay();
        if (!was)
            {
            u8* num = UXStr.fromInt((i32)got.count());
            u8* words = UXStr.append(num, (i32)got.count() == (i32)1 ? (u8*)" suggestion" : (u8*)" suggestions");
            UXAccessibility.announce(words);
            free((pointer)words);
            }
        }
    void hideSuggestions(void)
        {
        highlighted = (i32)-1;
        if (list != (UXSearchList*)0 && !list.isHidden())
            {
            list.setHidden(true);
            list.setNeedsDisplay();
            }
        }
    void moveHighlight(i32 by)
        {
        i32 n = self.suggestionCount();
        if (n == (i32)0)
            {
            return;
            }
        i32 h = highlighted + by;
        h = h < (i32)0 ? (i32)0 : h >= n ? n - (i32)1 : h;
        highlighted = h;
        list.setNeedsDisplay();
        UXAccessibility.announce(self.suggestionLabel(h));
        }
    void setEntry(u8* s)
        {
        muted = true;
        entry.setText(s);
        entry.fieldDidChange();
        muted = false;
        lastText = String.withCString(entry.text());
        }
    static UXSearchToken* makeToken(u8* scope, u8* value)
        {
        UXSearchToken* t = new UXSearchToken();
        t.scope = String.withCString(scope);
        t.value = String.withCString(value);
        return t;
        }
    UXSearchToken* tokenAt(i32 i)
        {
        if (i < (i32)0 || i >= (i32)tokens.count())
            {
            return (UXSearchToken*)0;
            }
        return (UXSearchToken*)tokens.get((u32)i);
        }
    static void appendQuoted(String* out, u8* v)
        {
        out.append(String.withCString((u8*)"\""));
        i32 n = UXSearchField.len(v);
        for (i32 i = (i32)0; i < n; i = i + (i32)1)
            {
            if (v[i] == (u8)34 || v[i] == (u8)92)
                {
                out.append(String.withCString((u8*)"\\"));
                }
            out.append(UXSearchField.slice(v, i, i + (i32)1));
            }
        out.append(String.withCString((u8*)"\""));
        }
    static String* slice(u8* s, i32 a, i32 b)
        {
        String* t = String.withCString(&s[a]);
        u8* c = t.cString();
        c[b - a] = (u8)0;
        return String.withCString(c);
        }
    static String* trimmedSlice(u8* s, i32 a, i32 b)
        {
        while (a < b && (s[a] == (u8)32 || s[a] == (u8)9))
            {
            a = a + (i32)1;
            }
        while (b > a && (s[b - (i32)1] == (u8)32 || s[b - (i32)1] == (u8)9))
            {
            b = b - (i32)1;
            }
        return UXSearchField.slice(s, a, b);
        }
    static bool sameFold(u8* a, u8* b)
        {
        i32 i = (i32)0;
        while (a[i] != (u8)0 && b[i] != (u8)0)
            {
            u8 x = a[i] >= (u8)65 && a[i] <= (u8)90 ? a[i] + (u8)32 : a[i];
            u8 y = b[i] >= (u8)65 && b[i] <= (u8)90 ? b[i] + (u8)32 : b[i];
            if (x != y)
                {
                return false;
                }
            i = i + (i32)1;
            }
        return a[i] == b[i];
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
    }

// The field's drawn parts: the outline, the magnifier, the chips and the clear button.
class UXSearchChips : UXView
    {
    weak : UXSearchField* field;
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        if (field != (UXSearchField*)0)
            {
            field.drawField(g);
            }
        }
    void mouseDown(UXEvent* e)
        {
        if (field != (UXSearchField*)0)
            {
            UXRect a = self.absoluteFrame();
            field.pressAt((i32)e.x - (i32)a.x, (i32)e.y - (i32)a.y);
            }
        }
    // A press on the magnifier, the padding or the clear button gives the text field the keyboard; a
    // press on a token acts on the token.
    UXView* keyFocusTargetAt(i32 x, i32 y)
        {
        if (field == (UXSearchField*)0 || field.tokenIndexAtX(x) >= (i32)0)
            {
            return (UXView*)self;
            }
        return (UXView*)field.entry;
        }
    }

// The suggestions under the field: drawn over what is below it; a press takes one.
class UXSearchList : UXView
    {
    weak : UXSearchField* field;
    Array<UXSearchSuggestion>* items;
    void init(void)
        {
        super.init();
        items = new Array();
        }
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        if (field == (UXSearchField*)0)
            {
            return;
            }
        UXRect b = self.bounds();
        bool dark = uxIsDarkAppearance();
        i32 bg = dark ? (i32)40 : (i32)255;
        i32 ln = dark ? (i32)80 : (i32)190;
        i32 ink = dark ? (i32)229 : (i32)30;
        g.fillRectRGB(b, bg, bg, bg + (dark ? (i32)2 : (i32)0));
        g.drawRectRGB(b, (i32)1, ln, ln, ln + (i32)5);
        i32 n = (i32)items.count() < (i32)UX_SEARCH_ROWS ? (i32)items.count() : (i32)UX_SEARCH_ROWS;
        for (i32 k = (i32)0; k < n; k = k + (i32)1)
            {
            i32 y = k * (i32)UX_SEARCH_ROW;
            bool hi = k == field.highlighted;
            if (hi)
                {
                g.fillRectRGB(UXGeom.make((i16)1, (i16)(y + (i32)1), (i16)((i32)b.w - (i32)2), (i16)(UX_SEARCH_ROW - 1)), (i32)37, (i32)99,
                              (i32)235);
                }
            i32 c = hi ? (i32)255 : ink;
            g.drawTextFontRGBA(field.suggestionLabel(k), (i16)8, (i16)(y + (i32)4), (u8*)"", (i32)UX_SEARCH_TEXT, (i32)UXWEIGHT_NORMAL, false,
                               c, c, c, (i32)255);
            }
        }
    void mouseDown(UXEvent* e)
        {
        UXRect a = self.absoluteFrame();
        i32 k = ((i32)e.y - (i32)a.y) / (i32)UX_SEARCH_ROW;
        if (field != (UXSearchField*)0 && k >= (i32)0 && k < (i32)items.count())
            {
            field.chooseSuggestion(k);
            }
        }
    }
