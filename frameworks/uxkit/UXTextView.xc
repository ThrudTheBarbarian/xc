// UXTextView.xc — an editable, multi-line rich-text view.
//
// The content is a Foundation AttributedString whose attributes are the ones UXTextStyle names:
// bold, italic, underline, monospace, color, size, and alignment, which applies to a whole
// paragraph.  Other attributes the app sets are kept in the model but not shown.
//
// A backend that has the driver's textView* methods makes the view natively (NSTextView on AppKit)
// and owns the editing: typing, the caret and selection, the clipboard, undo, scrolling and input
// methods.  The view then reads the native content back whenever the user changes it, so
// attributedText() is always current.  Until the native view exists, and on a backend without
// one, the view edits its own model.  Undo is the native view's where the backend has it
// (textViewUndo); elsewhere the view keeps its own, recording each run of typing as one step.
//
// Offsets are UTF-8 bytes, as everywhere in Foundation's strings.
#import "UXView.xc"
#import "UXGraphics.xc"
#import "UXGeometry.xc"
#import "UXTextStyle.xc"
#import "UXTextLayout.xc"
#import "UXViewDriver.xc"
#import "UXLibc.xc"
#import "AttributedString.xc"
#import "UndoManager.xc"
#import "Range.xc"
#import "UXShortcuts.xc"
#import "UXSpellCheck.xc" // Bold, Italic and Underline's shortcuts (format.bold...), as the user may change them

// The text styles' shortcuts, under the names the shortcut layers keep them by (UXShortcuts): Command-B,
// -I and -U (Control elsewhere) unless the user or the application chose others.
void uxRegisterFormatShortcuts(void)
    {
    UXShortcuts.registerCommand((u8*)"format.bold", (u16)'B', (i32)UX_MOD_COMMAND);
    UXShortcuts.registerCommand((u8*)"format.italic", (u16)'I', (i32)UX_MOD_COMMAND);
    UXShortcuts.registerCommand((u8*)"format.underline", (u16)'U', (i32)UX_MOD_COMMAND);
    }
#import "UXHTMLText.xc" // the content as HTML, and HTML as content
#import "Map.xc"
#import "UXString.xc" // UXStr.dup: the placeholder is the view's own copy
#import "UXControl.xc" // UXLabel, for a count label
#import "Number.xc"
#import "UXPasteboard.xc"
#import "UXString.xc"
#import "UXFind.xc"
#import "NotificationCenter.xc"
#import "UXMenu.xc" // the web's spelling context menu (suggestions, Ignore, Learn)

// Posted (NotificationCenter.shared()) whenever a text view's selection changes or it takes the
// keyboard: the object is the text view that owns the selection, and the info holds "location" and
// "length" (UTF-8 bytes).  Anything that follows the user's selection across views -- the font and
// colour panels -- listens for it instead of being told by each view.
#define UXTextSelectionDidChangeNotification (u8*)"UXTextSelectionDidChange"

#define UX_TV_BOLD 1
#define UX_TV_ITALIC 2
#define UX_TV_UNDERLINE 4
#define UX_TV_MONO 8
// More run flags: 64 strikethrough; the paragraph's block-quote depth in bits 8-10 (0-7, each level an
// indent); 2048 the paragraph is a list item (its marker is text, the item's lines indent past it).
// The alignment is in bits 4-5.
#define UX_TV_STRIKE 64
#define UX_TV_QUOTE_SHIFT 8
#define UX_TV_LIST 2048
// And: the paragraph's heading level in bits 12-13 (shown bold and larger: packRuns puts the heading's
// bold and size in the run too, so a backend need only keep the bits), its indent steps in bits 14-16,
// and the run's font family in bits 17-22, an index into the font table (0 the view's own font; the
// driver's textFontName learns each name once).  A run's size word holds the point size in bits 0-7
// and the highlight in bits 8-31 (0xRRGGBB, 0 none; a black highlight is sent as 0x000001).
#define UX_TV_HEADING_SHIFT 12
#define UX_TV_INDENT_SHIFT 14
#define UX_TV_FONT_SHIFT 17
#define UX_TV_FONT_MAX 63
#define UX_TV_OWN_BITS ((3 << 12) | (7 << 14) | (63 << 17))
// A link is shown underlined, in this colour unless it has one of its own; the URL is the model's.
#define UX_TV_LINK_COLOUR $0B5CAD
#define UX_TV_PAD 4   // the drawn view's inset
#define UX_TV_SIZE 13 // the drawn view's text size

// The font families runs have named, for the packed runs' font index (1-based).
Array<String>* gUXTvFonts;
i32 uxTvFontIndex(String* name)
    {
    if (name == (String*)0 || name.byteLength() == (u32)0)
        {
        return (i32)0;
        }
    if (gUXTvFonts == (Array<String>*)0)
        {
        gUXTvFonts = new Array();
        }
    for (u32 i = (u32)0; i < gUXTvFonts.count(); i = i + (u32)1)
        {
        String* f = (String* ?)gUXTvFonts.get(i);
        if (f != (String*)0 && f.equals(name))
            {
            return (i32)i + (i32)1;
            }
        }
    if ((i32)gUXTvFonts.count() >= (i32)UX_TV_FONT_MAX)
        {
        return (i32)0; // the table is full: the view's own font
        }
    gUXTvFonts.add(String.withString(name));
    return (i32)gUXTvFonts.count();
    }
// The names the driver has not been told yet, told (before runs that use them go to it).
i32 gUXTvFontsTold;
void uxTvTellFonts(void)
    {
    if (gDriver == (UXViewDriver*)0 || gUXTvFonts == (Array<String>*)0)
        {
        return;
        }
    callback f void(i32 index, u8 * name) = &gDriver.textFontName;
    if (!f)
        {
        return;
        }
    while (gUXTvFontsTold < (i32)gUXTvFonts.count())
        {
        String* nm = (String* ?)gUXTvFonts.get((u32)gUXTvFontsTold);
        gUXTvFontsTold = gUXTvFontsTold + (i32)1;
        f(gUXTvFontsTold, nm.cString());
        }
    }
String* uxTvFontName(i32 k)
    {
    if (k <= (i32)0 || gUXTvFonts == (Array<String>*)0 || k > (i32)gUXTvFonts.count())
        {
        return (String*)0;
        }
    return (String* ?)gUXTvFonts.get((u32)(k - (i32)1));
    }

protocol UXTextViewDelegate
    {
    optional void textDidChange(UXTextView * tv);
    optional void selectionDidChange(UXTextView * tv);
    // The backend made its native view (at the window's display): its text now measures as the
    // platform lays it out (contentHeight), which a document laying text views out waits for.
    optional void textViewDidBecomeNative(UXTextView * tv);
    // The caret tried to leave the text: an arrow at its edge (UX_TV_EDGE_UP on its first line, DOWN on
    // its last, LEFT at its start, RIGHT at its end), Backspace at its start or Delete at its end, with
    // nothing selected.  true if the delegate took it (a document moved to the block beside it).
    optional bool textViewEdge(UXTextView * tv, i32 edge);
    // A link was clicked in a read-only drawn view (setEditable(false)): its URL.  Nothing is opened;
    // what to do with it is the delegate's (UXHTMLView's drawn page hands it to its own delegate).
    optional void textViewLinkActivated(UXTextView * tv, String * url);
    }

#define UX_TV_EDGE_UP 1
#define UX_TV_EDGE_DOWN 2
#define UX_TV_EDGE_LEFT 3
#define UX_TV_EDGE_RIGHT 4
#define UX_TV_EDGE_BACKSPACE 5
#define UX_TV_EDGE_DELETE 6
// Not edges but commands the same report carries, from a view whose undo is the toolkit's
// (setUndoManager): undo, redo, and the questions a menu asks before it enables them.
#define UX_TV_EDGE_UNDO 7
#define UX_TV_EDGE_REDO 8
#define UX_TV_EDGE_CAN_UNDO 9
#define UX_TV_EDGE_CAN_REDO 10
// Control-Tab (and Shift-Control-Tab) out of the text: a document takes the keyboard into its next (or
// previous) part.
#define UX_TV_EDGE_NEXT_PART 15
#define UX_TV_EDGE_PREVIOUS_PART 16
// Command-B, -I and -U in a native view (Control off Apple's platforms): the view toggles the style
// over the selection itself.
#define UX_TV_EDGE_BOLD 17
#define UX_TV_EDGE_ITALIC 18
#define UX_TV_EDGE_UNDERLINE 19
// Tab and Shift-Tab, with no other modifier, in a native view: the view decides (acceptsTab) whether
// Tab is typed or moves the keyboard on; Shift-Tab always moves it back.
#define UX_TV_EDGE_TAB 20
#define UX_TV_EDGE_BACKTAB 21
// Shift with an arrow at the text's edge (the selection's moving end at the first line, the last line,
// the start or the end): a document extends the selection into the block beside it.
#define UX_TV_EDGE_EXTEND_UP 11
#define UX_TV_EDGE_EXTEND_DOWN 12
#define UX_TV_EDGE_EXTEND_LEFT 13
#define UX_TV_EDGE_EXTEND_RIGHT 14

// The spelling policy: true once the app accepts the platform's checker wherever it runs
// (UXSpelling.setOnDeviceOnly(false)); false, the default, keeps checking to on-device checkers.
bool gUXSpellOpen;

// One item of the web's spelling context menu: a suggestion (replaces the word), Ignore Spelling or
// Learn Spelling.  A menu item never owns its target, so the view keeps the menu and its choices
// while it is up.
class UXSpellChoice : Object
    {
    UXTextView* tv;
    String* word; // the suggestion, or the misspelled word lowercased
    i32 kind;     // 0 suggestion, 1 ignore, 2 learn
    i32 at;       // the misspelled word's bytes in the text
    i32 len;
    void fire(UXMenuItem* sender)
        {
        if (tv == (UXTextView*)0) { return; }
        if (kind == (i32)0)
            {
            tv.replaceSpelling(at, len, word);
            }
        else if (kind == (i32)1)
            {
            UXSpellCheck.ignoreWord(word.cString());
            tv.pushLocalSpellMarks();
            }
        else
            {
            UXSpellCheck.learnWord(word.cString());
            tv.pushLocalSpellMarks();
            }
        }
    }
UXMenu* gUXSpellMenuKept;
Array* gUXSpellChoicesKept;

class UXTextView : UXView<UXFindable>
    {
    AttributedString* model;
    UXFindState* findState; // the find in progress (UXFindable): its matches and the current one
    i32 selStart;
    i32 selLen;
    i32 nativeWin; // the window and node of the native view, -1 until the backend makes it
    i32 nativeNode;
    UndoManager* undoer; // the model's own undo, used while there is no native view
    bool sharedUndo;     // undoer is a document's, shared with its other views (setUndoManager)
    UXTextStyle* typing; // the style typing gets at an empty selection
    bool typingRun;      // the user's edits since the last other change are one undo step
    i32 caret;           // the drawn view's caret and the selection's anchor (the end that stays)
    i32 anchor;
    i32 scrollY;
    // the look: colours 0xRRGGBB or -1 for the platform's; the default size (0: the platform's)
    i32 background;
    i32 ink;
    i32 caretColor;
    i32 selectionColor;
    i32 baseSize;
    bool baseMono;
    bool sensitive; // kept from the platform's text services, and no undo of it (setSensitive)
    bool readOnly;  // shown and selectable, not edited by the user (setEditable(false))
    bool embedded;  // part of a larger view (a document): no border, no scroller of its own
    bool spelling;  // misspelled words marked as the user types (setSpellChecking)
    bool grammar;   // ...and grammar, where the platform checks it (setGrammarChecking)
    bool wantsFocus; // focus() before the native view was made: it takes the keyboard once it is
    bool noTabs;     // Tab moves the keyboard on rather than typing a tab (setAcceptsTab(false))
    bool userSelecting; // true while the selection the delegate hears of is the user's, in the native view
    weak : UXTextViewDelegate* delegate;
    i32 pressAt;     // the drawn view: the byte a press began at (a click on a link), -1 after a drag
    u8* placeholder;          // shown, dimmed, while the text is empty (the view's own copy), or 0
    weak : UXLabel* countLabel; // kept showing the count ("12 words"), or 0
    bool countsWords;           // what countLabel shows: words, else characters
    AttributedString* listBase; // the content as the list markers were last made right (see tidyLists)
    // Told when the content or the selection changes, beside the delegate: a format bar that shows
    // what the selection is (UXFormatBar.setTarget sets it).
    callback formatObserver void(UXTextView* tv);
    bool tidying;

    void dealloc(void)
        {
        if (placeholder != (u8*)0)
            {
            free((pointer)placeholder);
            }
        }

    void init(void)
        {
        super.init();
        model = AttributedString.withString(String.withCString((u8*)""));
        findState = (UXFindState*)0;
        selStart = (i32)0;
        selLen = (i32)0;
        nativeWin = (i32)-1;
        nativeNode = (i32)-1;
        undoer = new UndoManager();
        typing = new UXTextStyle();
        typingRun = false;
        caret = (i32)0;
        anchor = (i32)0;
        scrollY = (i32)0;
        background = (i32)-1;
        ink = (i32)-1;
        caretColor = (i32)-1;
        selectionColor = (i32)-1;
        baseSize = (i32)0;
        baseMono = false;
        readOnly = false;
        pressAt = (i32)-1;
        sharedUndo = false;
        wantsFocus = false;
        noTabs = false;
        spelling = true;
        grammar = false;
        }

    UXKind kind(void)
        {
        callback f void(i32 handle, i32 node, u8 * text, i32 nbytes, i32 * runs, i32 nruns) = &gDriver.textViewSetAll;
        return f ? UXKindTextView : UXKindView;
        }

    // The backend finds the view from its node (to attach the native view and report edits).
    void attachTo(UXViewTree* t, UXRect frame)
        {
        super.attachTo(t, frame);
        t.setPeerOf(index, (pointer)self);
        }

    bool isNative(void)
        {
        return nativeWin >= (i32)0;
        }

    // Undo kept in um, shared with other views (a document's text blocks and its own changes, so one
    // Undo takes back the latest of them, whichever it was): the native view's own undo is turned off,
    // its typing is recorded here a run at a time, and its undo keys and menu come to the toolkit.
    void setUndoManager(UndoManager* um)
        {
        undoer = um;
        sharedUndo = true;
        self.pushNativeUndo();
        }
    void pushNativeUndo(void)
        {
        callback f void(i32 handle, i32 node, i32 on) = &gDriver.textViewSetNativeUndo;
        if (f)
            {
            if (self.isNative())
                {
                f(nativeWin, nativeNode, sharedUndo ? (i32)0 : (i32)1);
                }
            }
        }
    // A run of typing ends here: the next keystroke starts a new undo step (a document's change in
    // between must not be folded into the run before it).
    void endTypingRun(void)
        {
        typingRun = false;
        }
    // Whether the native view keeps the undo (or this view does).
    bool nativeUndoes(void)
        {
        if (sharedUndo)
            {
            return false;
            }
        callback f i32(i32 handle, i32 node, i32 what) = &gDriver.textViewUndo;
        if (!f) // (a callback is never an operand of && here: wasm32 misreads one, #1123)
            {
            return false;
            }
        return self.isNative();
        }

    // ---- content -----------------------------------------------------------------------------

    // Replaces the whole content (not an undoable edit) and puts the caret at the start.
    void setAttributedText(AttributedString* as)
        {
        model = as != (AttributedString*)0 ? as.copy() : AttributedString.withString(String.withCString((u8*)""));
        listBase = model.copy();
        if (findState != (UXFindState*)0 && findState.count() > (i32)0)
            {
            findState.clear(); // new content: the old matches are gone
            self.pushFindMarks();
            }
        selStart = (i32)0;
        selLen = (i32)0;
        caret = (i32)0; // the drawn caret too: past the end of a shorter text its drawing never ended
        if (!sharedUndo)
            {
            undoer.removeAllActions(); // a shared history is the document's: not this view's to clear
            }
        if (self.isNative())
            {
            self.pushAll();
            self.pushSelection();
            }
        self.setNeedsDisplay();
        }

    void setText(String* text)
        {
        self.setAttributedText(AttributedString.withString(text));
        }

    // A copy of the content as it is now.
    AttributedString* attributedText(void)
        {
        return model.copy();
        }

    // The content as HTML (UXHTMLText): a message's text/html part.  Text at the view's own size and
    // ink is written without a size or colour.
    String* htmlText(void)
        {
        return UXHTMLText.fromAttributed(model, baseSize);
        }
    // HTML as the content (UXHTMLText.toAttributed): its text and styles, nothing fetched or run.
    void setHTMLText(u8* html)
        {
        self.setAttributedText(UXHTMLText.toAttributed(html));
        }

    String* text(void)
        {
        return model.text();
        }

    i32 length(void)
        {
        return model.length();
        }

    // ---- finding (UXFindable) ----------------------------------------------------------------
    // Every match highlighted (the native view's own highlight where the backend has one, else drawn),
    // the current one selected and scrolled to.  Matching is on the text as it is now.
    UXFindState* finder(void)
        {
        if (findState == (UXFindState*)0)
            {
            findState = new UXFindState();
            }
        return findState;
        }
    i32 find(u8* text, bool forward, bool matchCase)
        {
        UXFindState* st = self.finder();
        if (text == (u8*)0 || text[0] == (u8)0)
            {
            self.clearFind();
            return (i32)0;
            }
        self.pull(); // what the user has typed into a native view
        String* hay = model.text(); // held while its bytes are read
        st.needle = String.withCString(text);
        st.matchCase = matchCase;
        st.ranges = UXFindMatcher.matches(hay.cString(), (i32)hay.byteLength(), text, matchCase, st.wholeWord);
        Range* sel = self.selectedRange();
        st.startAt(forward ? sel.loc : sel.loc + sel.len, forward);
        self.showFindMatch();
        return st.count();
        }
    i32 findNext(void)
        {
        i32 k = self.finder().step(true);
        self.showFindMatch();
        return k;
        }
    i32 findPrevious(void)
        {
        i32 k = self.finder().step(false);
        self.showFindMatch();
        return k;
        }
    i32 currentMatch(void)
        {
        return self.finder().current + (i32)1;
        }
    i32 matchCount(void)
        {
        return self.finder().count();
        }
    void clearFind(void)
        {
        self.finder().clear();
        self.pushFindMarks();
        self.setNeedsDisplay();
        }
    // Whole words only, for the finds after this.
    void setFindWholeWord(bool on)
        {
        self.finder().wholeWord = on;
        }
    // The current match selected (and so scrolled to), every match marked.
    void showFindMatch(void)
        {
        self.pushFindMarks();
        Range* r = self.finder().currentRange();
        if (r != (Range*)0)
            {
            self.setSelectedRange(r);
            if (!self.isNative())
                {
                self.scrollToCaret();
                }
            }
        self.setNeedsDisplay();
        }
    // The matches to the native view (UXViewDriver.textViewSetFindMarks); the drawn view draws them.
    void pushFindMarks(void)
        {
        callback f void(i32 handle, i32 node, i32 * ranges, i32 n, i32 current) = &gDriver.textViewSetFindMarks;
        if (f) // (nested: a callback is never an operand of && here, wasm32 misreads one, #1123)
            {
            if (self.isNative())
                {
                UXFindState* st = self.finder();
                i32* fl = st.flat();
                f(nativeWin, nativeNode, fl, st.count(), st.current);
                free((pointer)fl);
                }
            }
        }

    // ---- selection ---------------------------------------------------------------------------

    Range* selectedRange(void)
        {
        if (self.isNative())
            {
            callback f void(i32 handle, i32 node, i32 * start, i32 * len) = &gDriver.textViewSelection;
            if (f)
                {
                i32 s = (i32)0;
                i32 l = (i32)0;
                f(nativeWin, nativeNode, &s, &l);
                selStart = s;
                selLen = l;
                }
            }
        return Range.make(selStart, selLen);
        }

    void setSelectedRange(Range* r)
        {
        i32 n = model.length();
        i32 s = r.loc < (i32)0 ? (i32)0 : (r.loc > n ? n : r.loc);
        i32 e = s + r.len > n ? n : s + r.len;
        selStart = s;
        selLen = e < s ? (i32)0 : e - s;
        caret = selStart + selLen;
        anchor = selStart;
        typing = self.styleBefore(selStart);
        typingRun = false;
        if (self.isNative())
            {
            self.pushSelection();
            }
        self.fireSelection();
        }

    // Puts the keyboard focus in the view.
    void focus(void)
        {
        callback f void(i32 handle, i32 node) = &gDriver.textViewFocus;
        if (f) // (nested: a callback is never an operand of && here, wasm32 misreads one, #1123)
            {
            if (self.isNative())
                {
                wantsFocus = false;
                f(nativeWin, nativeNode);
                }
            else
                {
                wantsFocus = true; // made a moment ago (a document's new block): when its native view is
                }
            }
        }
    // Whether the native view has the platform's keyboard focus: 1, 0, or -1 where that cannot be told
    // (no native view, or a backend that cannot say).
    i32 hasPlatformFocus(void)
        {
        callback f i32(i32 handle, i32 node) = &gDriver.textViewHasFocus;
        if (f)
            {
            if (self.isNative())
                {
                return f(nativeWin, nativeNode);
                }
            }
        return (i32)-1;
        }

    // ---- editing -----------------------------------------------------------------------------

    // Replaces the selection with text, in the typing style, and leaves the caret after it.
    void insertText(String* text)
        {
        Range* sel = self.selectedRange();
        AttributedString* piece = AttributedString.withAttributes(text, self.attrsOf(typing));
        i32 n = piece.length();
        typingRun = false;
        if (self.isNative())
            {
            if (!self.nativeUndoes())
                {
                self.snapshot();
                }
            self.pushReplace(sel.loc, sel.len, piece, (i32)0);
            self.pull();
            selStart = sel.loc + n;
            selLen = (i32)0;
            self.pushSelection();
            }
        else
            {
            self.snapshot();
            model.replaceWithAttributed(sel, piece);
            selStart = sel.loc + n;
            selLen = (i32)0;
            self.fireChange();
            }
        }

    // Bold, italic and underline each turn on over the selection unless all of it has them already,
    // in which case they turn off.  An empty selection changes what typing gets.
    void toggleBold(void)
        {
        self.toggle((u8*)"bold", UX_TV_BOLD);
        }

    void toggleItalic(void)
        {
        self.toggle((u8*)"italic", UX_TV_ITALIC);
        }

    void toggleUnderline(void)
        {
        self.toggle((u8*)"underline", UX_TV_UNDERLINE);
        }

    void toggleStrikethrough(void)
        {
        self.toggle((u8*)"strike", UX_TV_STRIKE);
        }

    // ---- links -------------------------------------------------------------------------------
    // The selection becomes a link to url (nil takes the link off).  With nothing selected, the link
    // around the caret takes the new address (or comes off); with no link there, url is inserted as
    // its own text, linked.
    void setLink(String* url)
        {
        Range* sel = self.selectedRange();
        if (sel.len == (i32)0)
            {
            Range* lr = self.linkRange(sel.loc);
            if (lr != (Range*)0)
                {
                self.restyleText((u8*)"link", (Object*)url, lr.loc, lr.len);
                return;
                }
            if (url == (String*)0)
                {
                return;
                }
            self.insertText(url);
            self.restyleText((u8*)"link", (Object*)url, sel.loc, url.byteLength() > (u32)0 ? (i32)url.byteLength() : (i32)0);
            return;
            }
        self.restyleText((u8*)"link", (Object*)url, sel.loc, sel.len);
        }
    // The URL of the link at byte i, or nil.
    String* linkAt(i32 i)
        {
        if (i < (i32)0 || i >= model.length())
            {
            return (String*)0;
            }
        return UXTextStyle.at(model, i).link;
        }
    // The link at the selection: its first byte's, or at an empty one the byte before the caret's.
    String* selectionLink(void)
        {
        Range* sel = self.selectedRange();
        String* l = self.linkAt(sel.loc);
        if (l == (String*)0 && sel.len == (i32)0 && sel.loc > (i32)0)
            {
            l = self.linkAt(sel.loc - (i32)1);
            }
        return l;
        }
    // The extent of the link at byte i (or the one ending just before it), or nil.
    Range* linkRange(i32 i)
        {
        i32 at = i;
        String* u = self.linkAt(at);
        if (u == (String*)0 && at > (i32)0)
            {
            at = at - (i32)1;
            u = self.linkAt(at);
            }
        if (u == (String*)0)
            {
            return (Range*)0;
            }
        i32 s = at;
        while (s > (i32)0 && UXTextStyle.sameLink(self.linkAt(s - (i32)1), u))
            {
            s = s - (i32)1;
            }
        i32 e = at + (i32)1;
        while (e < model.length() && UXTextStyle.sameLink(self.linkAt(e), u))
            {
            e = e + (i32)1;
            }
        return Range.make(s, e - s);
        }

    // ---- quotes and lists: what a paragraph is -----------------------------------------------
    // The bytes of the paragraphs the selection touches, each with its newline.
    Range* selectedParagraphs(void)
        {
        Range* sel = self.selectedRange();
        i32 s = self.paragraphStart(sel.loc);
        i32 e = self.paragraphEnd(sel.loc + sel.len);
        if (e < model.length())
            {
            e = e + (i32)1;
            }
        return Range.make(s, e - s);
        }
    // The block-quote depth of the selection's first paragraph.
    i32 quoteLevel(void)
        {
        Range* p = self.selectedParagraphs();
        return p.len > (i32)0 ? UXTextStyle.at(model, p.loc).quote : typing.quote;
        }
    // Every paragraph the selection touches quoted to depth (0 to UX_QUOTE_MAX; 0 is none).
    void setQuoteLevel(i32 depth)
        {
        i32 d = depth < (i32)0 ? (i32)0 : (depth > (i32)UX_QUOTE_MAX ? (i32)UX_QUOTE_MAX : depth);
        Range* p = self.selectedParagraphs();
        typing.quote = d;
        if (p.len <= (i32)0)
            {
            self.pushTyping();
            return;
            }
        self.restyle((u8*)"quote", d > (i32)0 ? (Object*)Number.with(d) : (Object*)0, p.loc, p.len);
        }
    // One level deeper, or one back out (the mail client's "Quote Level" commands).
    void increaseQuoteLevel(void)
        {
        self.setQuoteLevel(self.quoteLevel() + (i32)1);
        }
    void decreaseQuoteLevel(void)
        {
        self.setQuoteLevel(self.quoteLevel() - (i32)1);
        }
    // The paragraph indent steps (0 to UX_INDENT_MAX) of the selection's first paragraph; apart from
    // its quote depth: an indent draws no quote bar and writes no <blockquote>.
    i32 indentLevel(void)
        {
        Range* p = self.selectedParagraphs();
        return p.len > (i32)0 ? UXTextStyle.at(model, p.loc).indent : typing.indent;
        }
    void setIndentLevel(i32 steps)
        {
        i32 d = steps < (i32)0 ? (i32)0 : (steps > (i32)UX_INDENT_MAX ? (i32)UX_INDENT_MAX : steps);
        Range* p = self.selectedParagraphs();
        typing.indent = d;
        if (p.len <= (i32)0)
            {
            self.pushTyping();
            return;
            }
        self.restyle((u8*)"indent", d > (i32)0 ? (Object*)Number.with(d) : (Object*)0, p.loc, p.len);
        }
    void indent(void)
        {
        self.setIndentLevel(self.indentLevel() + (i32)1);
        }
    void outdent(void)
        {
        self.setIndentLevel(self.indentLevel() - (i32)1);
        }
    // The heading level (1-3, 0 body text) of the selection's first paragraph, and every paragraph the
    // selection touches made a heading of a level (0 makes it body text).
    i32 headingLevel(void)
        {
        Range* p = self.selectedParagraphs();
        return p.len > (i32)0 ? UXTextStyle.at(model, p.loc).heading : typing.heading;
        }
    void setHeading(i32 level)
        {
        i32 d = level < (i32)0 ? (i32)0 : (level > (i32)UX_HEADING_MAX ? (i32)UX_HEADING_MAX : level);
        Range* p = self.selectedParagraphs();
        typing.heading = d;
        if (p.len <= (i32)0)
            {
            self.pushTyping();
            return;
            }
        self.restyle((u8*)"heading", d > (i32)0 ? (Object*)Number.with(d) : (Object*)0, p.loc, p.len);
        }
    // The alignment (UX_ALIGN_*) of the selection's first paragraph.
    i32 alignmentOfSelection(void)
        {
        Range* p = self.selectedParagraphs();
        return p.len > (i32)0 ? UXTextStyle.at(model, p.loc).alignment : typing.alignment;
        }
    // A font family over the selection (nil returns it to the view's font).
    void setFontFamily(String* family)
        {
        Range* sel = self.selectedRange();
        String* f = family != (String*)0 && family.byteLength() > (u32)0 ? family : (String*)0;
        typing.font = f;
        if (sel.len == (i32)0)
            {
            self.pushTyping();
            return;
            }
        self.restyle((u8*)"font", (Object*)f, sel.loc, sel.len);
        }
    // A highlight (0xRRGGBB) behind the selection; -1 removes it.
    void setHighlight(i32 rgb)
        {
        Range* sel = self.selectedRange();
        typing.background = rgb;
        if (sel.len == (i32)0)
            {
            self.pushTyping();
            return;
            }
        self.restyle((u8*)"background", rgb >= (i32)0 ? (Object*)Number.with(rgb) : (Object*)0, sel.loc, sel.len);
        }
    // UX_LIST_* of the selection's first paragraph: a list item only while its marker is there.
    i32 listKind(void)
        {
        Range* p = self.selectedParagraphs();
        if (p.len <= (i32)0)
            {
            return (i32)UX_LIST_NONE;
            }
        String* t = model.text();
        u8* b = t.cString();
        i32 e = self.paragraphEnd(p.loc);
        i32 k = UXTextStyle.at(model, p.loc).list;
        return k != (i32)UX_LIST_NONE && UXTextStyle.markerLength(b, p.loc, e) > (i32)0 ? k : (i32)UX_LIST_NONE;
        }
    // Every paragraph the selection touches becomes an item of a kind (UX_LIST_BULLET or NUMBER),
    // its marker put in front of its text; if all of them already are, they stop being items.  As one
    // undoable edit; numbered items are numbered again.
    void toggleList(i32 kind)
        {
        Range* p = self.selectedParagraphs();
        Range* sel = self.selectedRange();
        String* t = model.text();
        u8* b = t.cString();
        i32 n = model.length();
        // the paragraphs' starts, and whether all are items of this kind already
        Array<Number>* starts = new Array();
        bool all = true;
        i32 k = p.loc;
        while (true)
            {
            starts.add(Number.with(k));
            i32 e = k;
            while (e < n && b[e] != (u8)10)
                {
                e = e + (i32)1;
                }
            if (UXTextStyle.at(model, k < n ? k : (n > (i32)0 ? n - (i32)1 : (i32)0)).list != kind || UXTextStyle.markerLength(b, k, e) == (i32)0 || n == (i32)0)
                {
                all = false;
                }
            if (e >= n || e + (i32)1 >= p.loc + p.len)
                {
                break;
                }
            k = e + (i32)1;
            }
        self.beginEdit();
        i32 caretShift = (i32)0;
        i32 endShift = (i32)0;
        // last paragraph first, so the earlier ones' offsets hold
        for (i32 j = (i32)starts.count() - (i32)1; j >= (i32)0; j = j - (i32)1)
            {
            i32 ps = ((Number* ?)starts.get((u32)j)).value();
            String* cur = model.text();
            u8* cb = cur.cString();
            i32 cn = model.length();
            i32 pe = ps;
            while (pe < cn && cb[pe] != (u8)10)
                {
                pe = pe + (i32)1;
                }
            i32 ml = UXTextStyle.markerLength(cb, ps, pe);
            i32 delta = (i32)0;
            if (all)
                {
                if (ml > (i32)0)
                    {
                    self.rawReplace(ps, ml, AttributedString.withString(String.withCString((u8*)"")));
                    delta = (i32)0 - ml;
                    }
                }
            else
                {
                String* mk = UXTextStyle.marker(kind, (i32)1);
                AttributedString* piece = AttributedString.withAttributes(mk, self.attrsOf(UXTextStyle.at(model, ps < cn ? ps : (cn > (i32)0 ? cn - (i32)1 : (i32)0))));
                self.rawReplace(ps, ml, piece);
                delta = piece.length() - ml;
                }
            String* after = model.text();
            u8* ab = after.cString();
            i32 an = model.length();
            i32 ae = ps;
            while (ae < an && ab[ae] != (u8)10)
                {
                ae = ae + (i32)1;
                }
            i32 plen = (ae < an ? ae + (i32)1 : ae) - ps;
            if (plen > (i32)0)
                {
                self.rawAttribute((u8*)"list", all ? (Object*)0 : (Object*)Number.with(kind), ps, plen);
                }
            if (ps <= sel.loc)
                {
                caretShift = caretShift + delta;
                }
            endShift = endShift + delta;
            }
        i32 ns = sel.loc + caretShift;
        i32 nl = sel.len > (i32)0 ? sel.len + endShift - caretShift : (i32)0;
        self.endEdit(ns < (i32)0 ? (i32)0 : ns, nl < (i32)0 ? (i32)0 : nl);
        }

    // A colour (0xRRGGBB) over the selection; -1 returns it to the view's ink.
    void setColor(i32 rgb)
        {
        Range* sel = self.selectedRange();
        typing.color = rgb;
        if (sel.len == (i32)0)
            {
            self.pushTyping();
            return;
            }
        self.restyle((u8*)"color", rgb >= (i32)0 ? (Object*)Number.with(rgb) : (Object*)0, sel.loc, sel.len);
        }

    // A point size over the selection; 0 returns it to the default.
    void setFontSize(i32 size)
        {
        Range* sel = self.selectedRange();
        typing.size = (i32)size;
        if (sel.len == (i32)0)
            {
            self.pushTyping();
            return;
            }
        self.restyle((u8*)"size", size > (i32)0 ? (Object*)Number.with(size) : (Object*)0, sel.loc, sel.len);
        }

    // The alignment (UX_ALIGN_*) of every paragraph the selection touches.
    void setAlignment(i32 align)
        {
        Range* sel = self.selectedRange();
        typing.alignment = align;
        i32 s = self.paragraphStart(sel.loc);
        i32 e = self.paragraphEnd(sel.loc + sel.len);
        if (e < model.length())
            {
            e = e + (i32)1; // a paragraph's newline is part of it
            }
        if (e <= s)
            {
            self.pushTyping();
            return;
            }
        self.restyle((u8*)"alignment", align != (i32)UX_ALIGN_LEFT ? (Object*)Number.with(align) : (Object*)0, s, e - s);
        }

    // The style at the selection: of its first byte, or what typing gets at an empty one.
    UXTextStyle* selectionStyle(void)
        {
        Range* sel = self.selectedRange();
        if (sel.len == (i32)0)
            {
            return typing;
            }
        return UXTextStyle.at(model, sel.loc);
        }

    // ---- the look ----------------------------------------------------------------------------
    // Colours are 0xRRGGBB; -1 returns one to the platform's.  The ink is the colour of text with no
    // colour of its own (a run's color attribute overrides it).

    void setBackgroundColor(i32 rgb)
        {
        background = rgb;
        self.lookChanged();
        }

    void setInk(i32 rgb)
        {
        ink = rgb;
        self.lookChanged();
        }

    void setCaretColor(i32 rgb)
        {
        caretColor = rgb;
        self.lookChanged();
        }

    void setSelectionColor(i32 rgb)
        {
        selectionColor = rgb;
        self.lookChanged();
        }

    // The size of text with no size of its own, in the view's pixels; 0 is the platform's.
    void setDefaultFontSize(i32 size)
        {
        baseSize = size;
        self.lookChanged();
        }

    // Whether text with no face of its own is monospace.
    void setMonospace(bool on)
        {
        baseMono = on;
        self.lookChanged();
        }

    void lookChanged(void)
        {
        if (self.isNative())
            {
            self.pushLook();
            self.pushAll(); // the content again, drawn against the new defaults
            self.pushSelection();
            }
        self.setNeedsDisplay();
        }

    static i32 packColour(i32 rgb)
        {
        return rgb >= (i32)0 ? ((i32)0x01000000 | (rgb & (i32)0xFFFFFF)) : (i32)0;
        }

    void pushLook(void)
        {
        callback f void(i32 handle, i32 node, i32 background, i32 ink, i32 caret, i32 selection, i32 size,
                        i32 monospace) = &gDriver.textViewSetLook;
        if (f)
            {
            f(nativeWin, nativeNode, UXTextView.packColour(background), UXTextView.packColour(ink),
              UXTextView.packColour(caretColor), UXTextView.packColour(selectionColor), baseSize,
              baseMono ? (i32)1 : (i32)0);
            }
        }

    // ---- undo --------------------------------------------------------------------------------

    void undo(void)
        {
        typingRun = false;
        if (self.nativeUndoes())
            {
            self.nativeUndo((i32)0);
            self.pull();
            self.fireChange();
            return;
            }
        undoer.undo();
        }

    void redo(void)
        {
        typingRun = false;
        if (self.nativeUndoes())
            {
            self.nativeUndo((i32)1);
            self.pull();
            self.fireChange();
            return;
            }
        undoer.redo();
        }

    bool canUndo(void)
        {
        return self.nativeUndoes() ? self.nativeUndo((i32)2) != (i32)0 : undoer.canUndo();
        }

    bool canRedo(void)
        {
        return self.nativeUndoes() ? self.nativeUndo((i32)3) != (i32)0 : undoer.canRedo();
        }

    // ---- from the backend --------------------------------------------------------------------

    // The backend made the native view for this node: give it the content.
    // Text the platform must not learn from or send anywhere (a recovery phrase): shown, but no
    // spellcheck, correction, completion, prediction, keyboard learning or writing tools, as far as each
    // platform lets an app say so, and no undo history of it.
    void setSensitive(bool on)
        {
        sensitive = on;
        if (on)
            {
            undoer.removeAllActions();
            }
        self.pushSensitive();
        self.pushSpelling();
        }
    void pushSensitive(void)
        {
        callback f void(i32 handle, i32 node, i32 on) = &gDriver.textViewSetSensitive;
        if (f) // (a callback is never an operand of && here: wasm32 misreads one, #1123)
            {
            if (self.isNative())
                {
                f(nativeWin, nativeNode, sensitive ? (i32)1 : (i32)0);
                }
            }
        }
    // Empty the view and zero the text it holds now, with no undo of it.  Copies made while it was
    // edited were freed, not zeroed (each edit makes a new string): set it sensitive before use so the
    // platform keeps none of its own, and wipe straight after.
    // Whether the user may edit it.  Not editable, its text still selects and copies (a message being
    // read, a part's caption); the app's own changes (setAttributedText, insertText) still go in.
    void setEditable(bool on)
        {
        readOnly = !on;
        self.pushEditable();
        self.pushSpelling();
        self.pushAcceptsTab();
        }
    bool isEditable(void)
        {
        return !readOnly;
        }
    // Whether Tab types a tab here.  Yes by default in a view the user edits, as in a letter: Tab types
    // a tab and Control-Tab (Shift-Control-Tab) moves the keyboard on to the next view (back to the one
    // before).  setAcceptsTab(false) makes the view a form's: Tab moves the keyboard on too.  Shift-Tab
    // always moves the keyboard back, and a view that is not editable never takes a tab.
    void setAcceptsTab(bool on)
        {
        noTabs = !on;
        self.pushAcceptsTab();
        }
    bool acceptsTab(void)
        {
        return !noTabs && !readOnly;
        }
    // Embedded in a larger view that lays it out and scrolls it (a document's text block): no border
    // or bezel, no scroller of its own, no background of its own, and sized by its owner to its
    // contentHeight, so it never scrolls inside itself.
    void setEmbedded(bool on)
        {
        embedded = on;
        self.pushEmbedded();
        self.pushAcceptsTab();
        }
    bool isEmbedded(void)
        {
        return embedded;
        }
    void pushEmbedded(void)
        {
        callback f void(i32 handle, i32 node, i32 on) = &gDriver.textViewSetEmbedded;
        if (f)
            {
            if (self.isNative())
                {
                f(nativeWin, nativeNode, embedded ? (i32)1 : (i32)0);
                }
            }
        }
    // ---- spelling and grammar ----------------------------------------------------------------
    // Misspelled words marked as the user types (the platform's underline, its suggestions and its
    // Ignore and Learn on the context menu), where the platform checks spelling: AppKit, Windows 8 and
    // later, the web, iOS and Android; a plain GTK 4 text view has no checker, so nothing is marked
    // there.  On by default for an editable view; never while the view is read-only (setEditable(false))
    // or sensitive (setSensitive), whatever is asked.  And only where the checker stays on the device
    // (AppKit, Windows, iOS) unless the app accepts the platform's (UXSpelling.setOnDeviceOnly(false)):
    // on the web and Android it stays off by default, since the text could leave the device there.  Marks are shown, never part of the text: not in
    // its runs, its undo or toHTML, and the checker changes no word by itself.
    void setSpellChecking(bool on)
        {
        spelling = on;
        self.pushSpelling();
        }
    bool isSpellChecking(void)
        {
        return spelling;
        }
    // Grammar checked along with spelling, where the platform does (AppKit); off by default.  It needs
    // spelling on.
    void setGrammarChecking(bool on)
        {
        grammar = on;
        self.pushSpelling();
        }
    bool isGrammarChecking(void)
        {
        return grammar;
        }
    // What is asked of the platform now: UX_SPELL_TYPING and UX_SPELL_GRAMMAR, none while read-only or
    // sensitive.
    i32 spellingFlags(void)
        {
        if (!spelling || readOnly || sensitive || !UXTextView.spellingAllowed())
            {
            return (i32)0;
            }
        return grammar ? (i32)(UX_SPELL_TYPING | UX_SPELL_GRAMMAR) : (i32)UX_SPELL_TYPING;
        }
    // The on-device-only policy (UXSpelling.setOnDeviceOnly): false, the default, means spell checking
    // runs only where the platform's checker is known to stay on the device.
    static void setSpellingOpen(bool open)
        {
        gUXSpellOpen = open;
        if (gDriver == (UXViewDriver*)0)
            {
            return;
            }
        callback f void(i32 open) = &gDriver.setSpellingOpen;
        if (f)
            {
            f(open ? (i32)1 : (i32)0);
            }
        }
    static bool spellingOpen(void)
        {
        return gUXSpellOpen;
        }
    // Whether this backend's checker is known to run on the device.
    static bool spellCheckerIsLocal(void)
        {
        if (gDriver == (UXViewDriver*)0)
            {
            return false; // no backend: no checker known to be local
            }
        callback f i32(void) = &gDriver.spellCheckerIsLocal;
        if (f)
            {
            return f() != (i32)0;
            }
        return false;
        }
    // Whether spell checking may be switched on here at all: the checker is local, or the app has
    // accepted the platform's checker (setOnDeviceOnly(false)).
    static bool spellingAllowed(void)
        {
        if (UXTextView.spellCheckingRefused())
            {
            return false;
            }
        return gUXSpellOpen || UXTextView.spellCheckerIsLocal();
        }
    // Whether this backend never spell checks, whatever the app asks (the web).
    static bool spellCheckingRefused(void)
        {
        if (gDriver == (UXViewDriver*)0)
            {
            return false;
            }
        callback f i32(void) = &gDriver.spellCheckingRefused;
        if (f)
            {
            return f() != (i32)0;
            }
        return false;
        }
    // The web's own checker (#1523): compute the misspelled byte ranges from the local word list and
    // push them to a backend that draws its own marks (textViewSetSpellMarks).  -1 where the backend
    // has no such seam; else the count marked (0 clears them).
    i32 pushLocalSpellMarks(void)
        {
        callback f i32(i32, i32, i32*, i32) = &gDriver.textViewSetSpellMarks;
        if (!f || !self.isNative())
            {
            return (i32)-1;
            }
        if (self.spellingFlags() == (i32)0)
            {
            f(nativeWin, nativeNode, (i32*)0, (i32)0);
            return (i32)0;
            }
        Array<Range>* rs = UXSpellCheck.misspelled(self.text());
        if (rs == (Array<Range>*)0 || rs.count() == (u32)0)
            {
            f(nativeWin, nativeNode, (i32*)0, (i32)0);
            return (i32)0;
            }
        i32 flat[1024];
        i32 n = (i32)0;
        i32 k = (i32)0;
        while (n < (i32)rs.count() && n < (i32)512)
            {
            Range* rg = (Range*)rs.get((u32)n);
            flat[k] = rg.loc;
            flat[k + (i32)1] = rg.len;
            k = k + (i32)2;
            n = n + (i32)1;
            }
        f(nativeWin, nativeNode, &flat[0], n);
        return n;
        }
    void pushSpelling(void)
        {
        callback f void(i32 handle, i32 node, i32 flags) = &gDriver.textViewSetSpelling;
        if (f)
            {
            if (self.isNative())
                {
                f(nativeWin, nativeNode, self.spellingFlags());
                }
            }
        self.pushLocalSpellMarks();
        }
    // What the native view checks now, as UX_SPELL_* flags, or -1 where the platform cannot say (or has
    // no checker).
    i32 nativeSpelling(void)
        {
        callback f i32(i32 handle, i32 node) = &gDriver.textViewSpelling;
        if (f)
            {
            if (self.isNative())
                {
                return f(nativeWin, nativeNode);
                }
            }
        return (i32)-1;
        }
    // Check Document Now: every misspelled word marked at once.  The count marked, or -1 where the
    // platform cannot check on request.
    i32 checkSpellingNow(void)
        {
        i32 n = self.pushLocalSpellMarks();
        if (n >= (i32)0)
            {
            return n;
            }
        return self.spellCommand((i32)UX_SPELL_CHECK_NOW);
        }
    // Show Spelling and Grammar: the platform's spelling panel, true where one opened (AppKit).
    bool showSpellingPanel(void)
        {
        return self.spellCommand((i32)UX_SPELL_PANEL) > (i32)0;
        }
    // The next misspelled word after the selection selected, true if there is one (AppKit).
    bool selectNextMisspelling(void)
        {
        callback f i32(i32, i32, i32*, i32) = &gDriver.textViewSetSpellMarks;
        if (f && self.isNative())
            {
            Array<Range>* rs = UXSpellCheck.misspelled(self.text());
            if (rs == (Array<Range>*)0 || rs.count() == (u32)0)
                {
                return false;
                }
            Range* sel = self.selectedRange();
            i32 from = sel.len > (i32)0 ? sel.loc + sel.len : sel.loc;
            Range* pick = (Range*)0;
            for (u32 i = (u32)0; i < rs.count(); i = (u32)1)
                {
                Range* rg = (Range*)rs.get(i);
                if (rg.loc >= from)
                    {
                    pick = rg;
                    break;
                    }
                }
            if (pick == (Range*)0)
                {
                pick = (Range*)rs.get((u32)0);
                }
            self.setSelectedRange(Range.make(pick.loc, pick.len));
            return true;
            }
        return self.spellCommand((i32)UX_SPELL_NEXT) > (i32)0;
        }
    // The misspelled word at bytes [s, s+l) replaced by its suggestion (the web's spelling context
    // menu): one undoable edit in the word's own style, the caret after it, the marks refreshed.
    // False while read-only or when the range is not in the text.
    bool replaceSpelling(i32 s, i32 l, String* w)
        {
        if (readOnly || w == (String*)0 || s < (i32)0 || l < (i32)0 || s + l > model.length())
            {
            return false;
            }
        self.pull();
        self.beginEdit();
        i32 ml = model.length();
        i32 sty = s < ml ? s : (ml > (i32)0 ? ml - (i32)1 : (i32)0);
        AttributedString* piece = AttributedString.withAttributes(w, self.attrsOf(UXTextStyle.at(model, sty)));
        self.rawReplace(s, l, piece);
        self.endEdit(s + piece.length(), (i32)0);
        self.pushLocalSpellMarks();
        return true;
        }
    // The spelling context menu for the misspelled word at byte `at` of the text, shown at window
    // point (x, y): the suggestions, then Ignore Spelling and Learn Spelling.  False when `at` is
    // not on a word the checker marks (there is no dictionary, or the word is known).
    bool showSpellingMenu(i32 at, i32 x, i32 y)
        {
        if (!self.isNative() || readOnly)
            {
            return false;
            }
        String* text = self.text();
        u8* p = text.cString();
        i32 n = (i32)text.byteLength();
        if (at < (i32)0 || at >= n)
            {
            return false;
            }
        i32 s = at;
        i32 e = at;
        while (s > (i32)0 && UXWordList.tokenByte(p[s - (i32)1])) { s = s - (i32)1; }
        while (e < n && UXWordList.tokenByte(p[e])) { e = e + (i32)1; }
        while (s < e && (p[s] == (u8)39 || p[s] == (u8)45)) { s = s + (i32)1; }
        while (e > s && (p[e - (i32)1] == (u8)39 || p[e - (i32)1] == (u8)45)) { e = e - (i32)1; }
        if (e <= s || e - s > (i32)126)
            {
            return false;
            }
        Array<Range>* rs = UXSpellCheck.misspelled(text);
        if (rs == (Array<Range>*)0)
            {
            return false;
            }
        bool marked = false;
        for (u32 i = (u32)0; i < rs.count(); i = i + (u32)1)
            {
            Range* rg = (Range*)rs.get(i);
            if (rg.loc == s && rg.len == e - s)
                {
                marked = true;
                }
            }
        if (!marked)
            {
            return false;
            }
        u8 low[128];
        UXWordList.asciiLower(&low[0], &p[s], e - s);
        String* word = String.withCString(&low[0]);
        Array<String>* sug = UXSpellCheck.suggestions(&low[0], (i32)5);
        UXMenu* m = new UXMenu();
        Array* kept = new Array();
        if (sug != (Array<String>*)0)
            {
            for (u32 i = (u32)0; i < sug.count(); i = i + (u32)1)
                {
                UXSpellChoice* c = new UXSpellChoice();
                c.tv = self;
                c.kind = (i32)0;
                c.at = s;
                c.len = e - s;
                c.word = (String*)sug.get(i);
                kept.add(c);
                m.addItem(c.word.cString(), &c.fire);
                }
            if (sug.count() > (u32)0)
                {
                m.addSeparator();
                }
            }
        UXSpellChoice* ci = new UXSpellChoice();
        ci.tv = self;
        ci.kind = (i32)1;
        ci.word = word;
        kept.add(ci);
        m.addItem((u8*)"Ignore Spelling", &ci.fire);
        UXSpellChoice* cl = new UXSpellChoice();
        cl.tv = self;
        cl.kind = (i32)2;
        cl.word = word;
        kept.add(cl);
        m.addItem((u8*)"Learn Spelling", &cl.fire);
        gUXSpellMenuKept = m;
        gUXSpellChoicesKept = kept;
        return m.popUp(nativeWin, x, y);
        }
    i32 spellCommand(i32 cmd)
        {
        callback f i32(i32 handle, i32 node, i32 cmd) = &gDriver.textViewSpellCommand;
        if (f)
            {
            if (self.isNative())
                {
                return f(nativeWin, nativeNode, cmd);
                }
            }
        return (i32)-1;
        }
    // ---- placeholder and counts --------------------------------------------------------------
    // Words shown, dimmed, while the text is empty ("Add a note"): the platform's own placeholder
    // where it has one, else drawn.  Copied; nil or "" takes it away.
    void setPlaceholder(u8* s)
        {
        u8* old = placeholder;
        placeholder = s != (u8*)0 && s[0] != (u8)0 ? UXStr.dup(s) : (u8*)0;
        self.pushPlaceholder();
        if (old != (u8*)0)
            {
            free((pointer)old);
            }
        self.setNeedsDisplay();
        }
    u8* placeholderText(void)
        {
        return placeholder;
        }
    // Whether the placeholder shows now: there is one and the text is empty.
    bool showsPlaceholder(void)
        {
        return placeholder != (u8*)0 && model.length() == (i32)0;
        }
    void pushPlaceholder(void)
        {
        callback f void(i32 handle, i32 node, u8* text) = &gDriver.textViewSetPlaceholder;
        if (f)
            {
            if (self.isNative())
                {
                f(nativeWin, nativeNode, placeholder != (u8*)0 ? placeholder : (u8*)"");
                }
            }
        }
    // The words in the text: runs of characters between spaces, tabs and line breaks.
    static i32 wordsIn(u8* s)
        {
        if (s == (u8*)0)
            {
            return (i32)0;
            }
        i32 n = (i32)0;
        bool inWord = false;
        for (i32 i = (i32)0; s[i] != (u8)0; i = i + (i32)1)
            {
            u8 c = s[i];
            bool space = c == (u8)32 || c == (u8)9 || c == (u8)10 || c == (u8)13 || c == (u8)12 || c == (u8)11;
            if (!space && !inWord)
                {
                n = n + (i32)1;
                }
            inWord = !space;
            }
        return n;
        }
    // The characters in the text (each UTF-8 sequence is one).
    static i32 charactersIn(u8* s)
        {
        if (s == (u8*)0)
            {
            return (i32)0;
            }
        i32 n = (i32)0;
        for (i32 i = (i32)0; s[i] != (u8)0; i = i + (i32)1)
            {
            if ((s[i] & (u8)$C0) != (u8)$80)
                {
                n = n + (i32)1;
                }
            }
        return n;
        }
    i32 wordCount(void)
        {
        String* t = model.text();
        return UXTextView.wordsIn(t.cString());
        }
    i32 characterCount(void)
        {
        String* t = model.text();
        return UXTextView.charactersIn(t.cString());
        }
    // A label the view keeps showing its count in, as the text changes: "12 words" (words true) or
    // "80 characters"; 0 stops it.  The app places the label where it likes.
    void setCountLabel(UXLabel* l, bool words)
        {
        countLabel = l;
        countsWords = words;
        self.showCount();
        }
    void showCount(void)
        {
        if (countLabel == (UXLabel*)0)
            {
            return;
            }
        i32 n = countsWords ? self.wordCount() : self.characterCount();
        u8* num = UXStr.fromInt(n);
        u8* unit = countsWords ? (n == (i32)1 ? (u8*)" word" : (u8*)" words") : (n == (i32)1 ? (u8*)" character" : (u8*)" characters");
        u8* words = UXStr.append(num, unit);
        countLabel.setText(words);
        free((pointer)words);
        free((pointer)num);
        }

    void pushAcceptsTab(void)
        {
        callback f void(i32 handle, i32 node, i32 on) = &gDriver.textViewSetAcceptsTab;
        if (f)
            {
            if (self.isNative())
                {
                // 2: a document's block, whose Tab is the native view's and the document's
                f(nativeWin, nativeNode, embedded ? (i32)2 : (self.acceptsTab() ? (i32)1 : (i32)0));
                }
            }
        }
    void pushEditable(void)
        {
        callback f void(i32 handle, i32 node, i32 on) = &gDriver.textViewSetEditable;
        if (f)
            {
            if (self.isNative())
                {
                f(nativeWin, nativeNode, readOnly ? (i32)0 : (i32)1);
                }
            }
        }
    // The height its text takes at its present width (its frame's, even before the platform has it), in
    // points, insets included: a document that lays
    // text views out one after another sizes each to this, so the document scrolls rather than each view.
    // The native view's own layout where the backend has one; else the drawn layout's lines.
    i32 contentHeight(void)
        {
        callback f i32(i32 handle, i32 node, i32 width) = &gDriver.textViewContentHeight;
        if (f)
            {
            if (self.isNative())
                {
                return f(nativeWin, nativeNode, (i32)self.frame().w); // its width now, pushed or not
                }
            }
        Array<Range>* lines = self.drawnLines();
        i32 hgt = (i32)UX_TV_PAD * (i32)2;
        for (u32 k = (u32)0; k < lines.count(); k = k + (u32)1)
            {
            hgt = hgt + self.lineHeightOf((Range* ?)lines.get(k));
            }
        return hgt;
        }
    void wipe(void)
        {
        String* t = model._text; // its own string (text() hands out a copy)
        u32 n = t.byteLength();
        if (n > (u32)0)
            {
            u8* p = t.cString();
            for (u32 i = (u32)0; i < n; i = i + (u32)1)
                {
                p[i] = (u8)0;
                }
            }
        model = AttributedString.withString(String.withCString((u8*)""));
        selStart = (i32)0;
        selLen = (i32)0;
        undoer.removeAllActions();
        if (self.isNative())
            {
            self.pushAll();
            self.pushSelection();
            }
        self.setNeedsDisplay();
        }

    // Its native view was taken down (UXViewDriver.structNodeGone): put back, it gets a new one.
    void nativeGone(void)
        {
        nativeWin = (i32)-1;
        nativeNode = (i32)-1;
        }
    void nativeAttach(i32 handle, i32 node)
        {
        nativeWin = handle;
        nativeNode = node;
        self.pushSensitive();
        self.pushEditable();
        self.pushAcceptsTab();
        self.pushEmbedded();
        self.pushSpelling();
        self.pushPlaceholder();
        self.pushNativeUndo();
        self.pushLook();
        self.pushAll();
        self.pushSelection();
        self.pushTyping();
        if (wantsFocus)
            {
            self.focus();
            }
        if (delegate != (UXTextViewDelegate*)0)
            {
            callback f void(UXTextView * tv) = &delegate.textViewDidBecomeNative;
            if (f)
                {
                f(self);
                }
            }
        }

    // The user changed the text in the native view.
    void nativeDidChange(void)
        {
        if (!self.nativeUndoes() && !typingRun)
            {
            self.snapshot(); // the model is still the content before this edit
            typingRun = true;
            }
        self.pull();
        self.fireChange();
        self.pushLocalSpellMarks();
        }

    // The native view's caret tried to leave the text (UX_TV_EDGE_*): the delegate's to take.  Tab and
    // Shift-Tab are the view's own: typed, or the keyboard moved on.  Control-Tab that the delegate (a
    // document going into its next part) does not take moves the keyboard on as Tab does in a form.
    bool nativeEdge(i32 edge)
        {
        // a document's text block (embedded): the document and the native view have its keys, as before
        if (embedded && (edge == (i32)UX_TV_EDGE_TAB || edge == (i32)UX_TV_EDGE_BACKTAB))
            {
            return false;
            }
        if (edge == (i32)UX_TV_EDGE_TAB || edge == (i32)UX_TV_EDGE_BACKTAB)
            {
            if (edge == (i32)UX_TV_EDGE_TAB && self.acceptsTab())
                {
                return false; // the native view types it
                }
            self.moveKeyboardOn(edge == (i32)UX_TV_EDGE_TAB);
            return true;
            }
        if (!embedded && (edge == (i32)UX_TV_EDGE_NEXT_PART || edge == (i32)UX_TV_EDGE_PREVIOUS_PART))
            {
            bool took = false;
            if (delegate != (UXTextViewDelegate*)0)
                {
                callback pf bool(UXTextView * tv, i32 e) = &delegate.textViewEdge;
                if (pf)
                    {
                    took = pf(self, edge);
                    }
                }
            if (!took)
                {
                self.moveKeyboardOn(edge == (i32)UX_TV_EDGE_NEXT_PART);
                }
            return true;
            }
        if (edge >= (i32)UX_TV_EDGE_BOLD && edge <= (i32)UX_TV_EDGE_UNDERLINE) // Command-B, -I, -U
            {
            if (readOnly)
                {
                return false;
                }
            if (edge == (i32)UX_TV_EDGE_BOLD)
                {
                self.toggleBold();
                }
            else if (edge == (i32)UX_TV_EDGE_ITALIC)
                {
                self.toggleItalic();
                }
            else
                {
                self.toggleUnderline();
                }
            self.fireSelection(); // the format bar shows what the selection is now
            return true;
            }
        if (edge >= (i32)UX_TV_EDGE_UNDO && edge <= (i32)UX_TV_EDGE_CAN_REDO) // the undo commands of a view whose undo is the toolkit's
            {
            if (edge == (i32)UX_TV_EDGE_CAN_UNDO)
                {
                return self.canUndo();
                }
            if (edge == (i32)UX_TV_EDGE_CAN_REDO)
                {
                return self.canRedo();
                }
            if (edge == (i32)UX_TV_EDGE_UNDO)
                {
                self.undo();
                }
            else
                {
                self.redo();
                }
            return true;
            }
        if (delegate != (UXTextViewDelegate*)0)
            {
            callback f bool(UXTextView * tv, i32 e) = &delegate.textViewEdge;
            if (f)
                {
                return f(self, edge);
                }
            }
        return false;
        }
    // The caret at the start (or the end) of the text, and the keyboard here: where a document puts the
    // user coming into the block from the one before it (or after it).
    void focusAt(bool atEnd)
        {
        i32 at = atEnd ? self.length() : (i32)0;
        self.setSelectedRange(Range.make(at, (i32)0));
        self.focus();
        }

    // The user moved the caret or the selection in the native view.
    void nativeDidSelect(void)
        {
        Range* sel = self.selectedRange();
        typing = self.styleBefore(sel.loc);
        typingRun = false;
        userSelecting = true;
        self.fireSelection();
        userSelecting = false;
        }

    // ---- the drawn view, where there is no native one (GEM) --------------------------------------
    // The view lays its model out with UXTextLayout, draws each run in its style with the selection
    // behind it and the caret, and does the editing itself: typing, Backspace and Delete, Return, the
    // arrows, Home and End (Shift extends the selection), a click and a drag, the wheel, the clipboard
    // and the undo keys (Control-Z, Shift-Control-Z, Control-Y), a run of typing being one step.

    // The keyboard comes here by Tab as to any field: to the native view, where there is one, through
    // becomeFirstResponder.  A document's native text block is not a stop of the window's own: the
    // document takes the keyboard into its blocks.
    bool acceptsFirstResponder(void)
        {
        return !(embedded && self.isNative());
        }
    bool keyboardIsNative(void)
        {
        return self.isNative();
        }
    // Having the keyboard, Tab is this view's to type (acceptsTab), not the window's; a document's block
    // leaves it to the document.
    bool takesTabKey(void)
        {
        return !embedded && self.acceptsTab();
        }
    // The keyboard on to the next view that takes it (back, to the one before), from this one, as the
    // window's Tab moves it.
    void moveKeyboardOn(bool forward)
        {
        if (owner != (UXViewTree*)0 && gUXMoveFocusFromFn)
            {
            gUXMoveFocusFromFn(owner, index, forward);
            }
        }

    // The drawn view's default size.
    i32 size0(void)
        {
        return baseSize > (i32)0 ? baseSize : (i32)UX_TV_SIZE;
        }

    // A colour of the look as red, green, blue, or the given default.
    static i32 part(i32 rgb, i32 dflt, i32 shift)
        {
        i32 c = rgb >= (i32)0 ? rgb : dflt;
        return (c >> shift) & (i32)255;
        }

    // The lines as laid out for the view's width.
    Array<Range>* drawnLines(void)
        {
        UXRect b = self.bounds();
        i32 measure = (i32)((i32)b.w - (i32)UX_TV_PAD * (i32)2);
        return UXTextLayout.wrapAttr(model, measure > (i32)8 ? measure : (i32)8, self.size0());
        }

    // A line's height: room for the largest size on it.
    i32 lineHeightOf(Range* ln)
        {
        i32 big = self.size0();
        for (i32 i = ln.loc; i < ln.loc + ln.len; i = UXTextLayout.styleEnd(model, i, ln.loc + ln.len))
            {
            UXTextStyle* st = UXTextStyle.at(model, i).shown(self.size0());
            if ((i32)st.size > big)
                {
                big = (i32)st.size;
                }
            }
        return big + (i32)5;
        }

    // The x where byte i of a line falls, from the view's left edge, alignment included.
    i32 xIn(Range* ln, i32 i, i32 measure)
        {
        i32 w = UXTextLayout.spanWidthAttr(model, ln.loc, ln.loc + ln.len, self.size0());
        i32 al = model.length() > (i32)0 ? UXTextStyle.at(model, ln.loc < model.length() ? ln.loc : model.length() - (i32)1).alignment : (i32)0;
        i32 off = al == (i32)UX_ALIGN_RIGHT ? measure - w : (al == (i32)UX_ALIGN_CENTER ? (measure - w) / (i32)2 : (i32)0);
        if (off < (i32)0)
            {
            off = (i32)0;
            }
        return (i32)UX_TV_PAD + off + UXTextLayout.spanWidthAttr(model, ln.loc, i, self.size0());
        }

    // The line byte i is on (a byte at a line's end belongs to it).
    u32 lineOf(Array<Range>* lines, i32 i)
        {
        u32 n = lines.count();
        for (u32 k = (u32)0; k < n; k = k + (u32)1)
            {
            Range* ln = (Range* ?)lines.get(k);
            Range* nx = k + (u32)1 < n ? (Range* ?)lines.get(k + (u32)1) : (Range*)0;
            if (nx == (Range*)0 || i < nx.loc)
                {
                return k;
                }
            }
        return n > (u32)0 ? n - (u32)1 : (u32)0;
        }

    // Where a caret would go for point (x, y) of the view, in its own coordinates: the byte offset in
    // its text nearest the point, on every backend (a drop's insertion point, a click mapped by hand).
    // Where the platform cannot say, the start of the text for a point in its top half, else the end.
    i32 indexAtPoint(i32 x, i32 y)
        {
        if (self.isNative())
            {
            callback f i32(i32 handle, i32 node, i32 x, i32 y) = &gDriver.textViewIndexAt;
            if (f)
                {
                i32 r = f(nativeWin, nativeNode, x, y);
                if (r >= (i32)0)
                    {
                    return r > model.length() ? model.length() : r;
                    }
                }
            return y < (i32)self.bounds().h / (i32)2 ? (i32)0 : model.length();
            }
        return self.indexAt(x, y);
        }
    // Where a caret at byte offset i is drawn, in the view's own coordinates: its top-left in x, y and
    // its height in h.  Where the platform cannot say, the start or end of the view.
    void caretRectAt(i32 i, i32* x, i32* y, i32* h)
        {
        i = i < (i32)0 ? (i32)0 : (i > model.length() ? model.length() : i);
        if (self.isNative())
            {
            callback f i32(i32 handle, i32 node, i32 index, i32 * x, i32 * y, i32 * h) = &gDriver.textViewCaretRect;
            if (f)
                {
                if (f(nativeWin, nativeNode, i, x, y, h) != (i32)0)
                    {
                    return;
                    }
                }
            UXRect b = self.bounds();
            x[0] = (i32)UX_TV_PAD;
            h[0] = self.size0() + (i32)5;
            y[0] = i == (i32)0 ? (i32)UX_TV_PAD : (i32)b.h - h[0] - (i32)UX_TV_PAD;
            return;
            }
        Array<Range>* lines = self.drawnLines();
        UXRect b = self.bounds();
        i32 measure = (i32)b.w - (i32)UX_TV_PAD * (i32)2;
        i32 yy = (i32)UX_TV_PAD - scrollY;
        u32 k = self.lineOf(lines, i);
        for (u32 j = (u32)0; j < k && j < lines.count(); j = j + (u32)1)
            {
            yy = yy + self.lineHeightOf((Range* ?)lines.get(j));
            }
        if (lines.count() == (u16)0)
            {
            x[0] = (i32)UX_TV_PAD;
            y[0] = yy;
            h[0] = self.size0() + (i32)5;
            return;
            }
        Range* ln = (Range* ?)lines.get(k);
        x[0] = self.xIn(ln, i, measure);
        y[0] = yy;
        h[0] = self.lineHeightOf(ln);
        }

    // The byte nearest a point in the view.
    i32 indexAt(i32 px, i32 py)
        {
        Array<Range>* lines = self.drawnLines();
        UXRect b = self.bounds();
        i32 measure = (i32)b.w - (i32)UX_TV_PAD * (i32)2;
        i32 y = (i32)UX_TV_PAD - scrollY;
        for (u32 k = (u32)0; k < lines.count(); k = k + (u32)1)
            {
            Range* ln = (Range* ?)lines.get(k);
            i32 lh = self.lineHeightOf(ln);
            if (py < y + lh || k + (u32)1 == lines.count())
                {
                i32 best = ln.loc;
                i32 bestD = (i32)1000000;
                i32 i = ln.loc;
                while (i <= ln.loc + ln.len)
                    {
                    i32 d = self.xIn(ln, i, measure) - px;
                    d = d < (i32)0 ? (i32)0 - d : d;
                    if (d < bestD)
                        {
                        bestD = d;
                        best = i;
                        }
                    if (i == ln.loc + ln.len)
                        {
                        break;
                        }
                    i = self.nextChar(i);
                    }
                return best;
                }
            y = y + lh;
            }
        return model.length();
        }

    // UTF-8 character boundaries either side of byte i.
    i32 nextChar(i32 i)
        {
        String* t = model.text();
        u8* p = t.cString();
        i32 n = model.length();
        i32 k = i + (i32)1;
        while (k < n && (p[k] & (u8)$C0) == (u8)$80)
            {
            k = k + (i32)1;
            }
        return k > n ? n : k;
        }

    i32 prevChar(i32 i)
        {
        String* t = model.text();
        u8* p = t.cString();
        i32 k = i - (i32)1;
        while (k > (i32)0 && (p[k] & (u8)$C0) == (u8)$80)
            {
            k = k - (i32)1;
            }
        return k < (i32)0 ? (i32)0 : k;
        }

    // The caret moves to i: with extend, the selection runs from the anchor to i.
    void moveTo(i32 i, bool extend)
        {
        i32 n = model.length();
        i32 c = i < (i32)0 ? (i32)0 : (i > n ? n : i);
        if (!extend)
            {
            anchor = c;
            }
        selStart = c < anchor ? c : anchor;
        selLen = c < anchor ? anchor - c : c - anchor;
        caret = c;
        typing = self.styleBefore(selStart);
        typingRun = false;
        self.scrollToCaret();
        self.setNeedsDisplay();
        self.fireSelection();
        }

    // Text typed at the selection, in the typing style; a run of it is one undo step.
    void typeText(String* text)
        {
        if (readOnly)
            {
            return; // the drawn view's typing: not while it is read-only
            }
        if (!typingRun)
            {
            self.snapshot();
            typingRun = true;
            }
        AttributedString* piece = AttributedString.withAttributes(text, self.attrsOf(typing));
        model.replaceWithAttributed(Range.make(selStart, selLen), piece);
        selStart = selStart + piece.length();
        selLen = (i32)0;
        caret = selStart;
        anchor = selStart;
        self.scrollToCaret();
        self.fireChange();
        }

    // Bytes [s, e) removed, as one undo step of their own.
    void removeRange(i32 s, i32 e)
        {
        if (e <= s || readOnly)
            {
            return;
            }
        self.snapshot();
        typingRun = false;
        model.replace(Range.make(s, e - s), String.withCString((u8*)""));
        selStart = s;
        selLen = (i32)0;
        caret = s;
        anchor = s;
        typing = self.styleBefore(s);
        self.scrollToCaret();
        self.fireChange();
        }

    void scrollToCaret(void)
        {
        Array<Range>* lines = self.drawnLines();
        UXRect b = self.bounds();
        u32 l = self.lineOf(lines, caret);
        i32 top = (i32)0;
        i32 lh = self.size0() + (i32)5;
        for (u32 k = (u32)0; k < lines.count(); k = k + (u32)1)
            {
            Range* ln = (Range* ?)lines.get(k);
            lh = self.lineHeightOf(ln);
            if (k == l)
                {
                break;
                }
            top = top + lh;
            }
        i32 view = (i32)b.h - (i32)UX_TV_PAD * (i32)2;
        if (top < scrollY)
            {
            scrollY = top;
            }
        else if (top + lh > scrollY + view)
            {
            scrollY = top + lh - view;
            }
        }

    // Which text style a key press is the shortcut of (UXShortcuts' "format.bold", "format.italic",
    // "format.underline"): 1 Bold, 2 Italic, 3 Underline, 0 none.  `letter` is the key's letter in lower
    // case (a Control-letter's code already turned back into it).
    static i32 styleKeyOf(UXEvent* e, i32 letter)
        {
        uxRegisterFormatShortcuts();
        i32 held = (((i32)e.modifiers & (i32)UX_MOD_SHIFT) != (i32)0 ? (i32)UX_MOD_SHIFT : (i32)0) |
                   ((i32)e.modifiers & ((i32)UX_MOD_CTRL | (i32)UX_MOD_ALT | (i32)UX_MOD_CMD));
        if ((held & ((i32)UX_MOD_CTRL | (i32)UX_MOD_ALT | (i32)UX_MOD_CMD)) == (i32)0)
            {
            return (i32)0; // a character typed with at most Shift is typing
            }
        u8 c = letter >= (i32)'a' && letter <= (i32)'z' ? (u8)(letter - (i32)32) : (u8)letter;
        u8* ids[3];
        ids[0] = (u8*)"format.bold";
        ids[1] = (u8*)"format.italic";
        ids[2] = (u8*)"format.underline";
        for (i32 i = (i32)0; i < (i32)3; i = i + (i32)1)
            {
            u8 k = (u8)0;
            i32 m = UXShortcuts.resolveIdent(ids[i], &k);
            if (k != (u8)0 && k == c && m == held)
                {
                return i + (i32)1;
                }
            }
        return (i32)0;
        }
    void keyDown(UXEvent* e)
        {
        if (self.isNative())
            {
            super.keyDown(e);
            return;
            }
        i32 ascii = (i32)e.key & (i32)$FF;
        i32 scan = ((i32)e.key >> (i32)8) & (i32)$FF;
        bool shift = ((u16)e.modifiers & (u16)UX_MOD_SHIFT) != (u16)0;
        bool ctrl = ((u16)e.modifiers & gUXCommandModifier) != (u16)0; // the command key: Command on Apple, Control elsewhere
        // the editing keys with Control: a letter's code, or the letter itself
        i32 letter = ascii >= (i32)1 && ascii <= (i32)26 ? ascii + (i32)96 : (ascii >= (i32)65 && ascii <= (i32)90 ? ascii + (i32)32 : ascii);
        // Bold, Italic and Underline: whatever chords the shortcut layers give them (Command-B... by default)
        i32 style = UXTextView.styleKeyOf(e, letter);
        if (style != (i32)0 && !readOnly)
            {
            if (style == (i32)1)
                {
                self.toggleBold();
                }
            else if (style == (i32)2)
                {
                self.toggleItalic();
                }
            else
                {
                self.toggleUnderline();
                }
            self.fireSelection();
            return;
            }
        if (ctrl)
            {
            if ((letter == (i32)'z' || letter == (i32)'y') && !readOnly)
                {
                if (letter == (i32)'y' || shift)
                    {
                    self.redo();
                    }
                else
                    {
                    self.undo();
                    }
                return;
                }
            if (letter == (i32)'a')
                {
                anchor = (i32)0;
                self.moveTo(model.length(), true);
                return;
                }
            if (letter == (i32)'c' || letter == (i32)'x')
                {
                if (selLen > (i32)0)
                    {
                    AttributedString* part = model.substring(Range.make(selStart, selLen));
                    String* piece = part.text();
                    // its text, and beside it its styles as HTML, for an app (or a view of ours) that takes them
                    UXPasteboard* pb = UXPasteboard.general();
                    pb.clearContents();
                    pb.writeText(piece.cString()); // the pasteboard keeps a copy
                    pb.setString(UXHTMLText.fromAttributed(part, baseSize).cString(), (u8*)UX_PB_HTML);
                    if (letter == (i32)'x')
                        {
                        self.removeRange(selStart, selStart + selLen);
                        }
                    }
                return;
                }
            if (letter == (i32)'v')
                {
                // HTML on the clipboard (a styled copy, ours or another app's): its text with its styles
                u8* html = UXPasteboard.general().stringForType((u8*)UX_PB_HTML);
                if (html != (u8*)0 && html[0] != (u8)0 && !readOnly)
                    {
                    AttributedString* as = UXHTMLText.toAttributed(html);
                    if (as.length() > (i32)0)
                        {
                        self.snapshot();
                        typingRun = false;
                        model.replaceWithAttributed(Range.make(selStart, selLen), as);
                        selStart = selStart + as.length();
                        selLen = (i32)0;
                        caret = selStart;
                        anchor = selStart;
                        self.scrollToCaret();
                        self.fireChange();
                        return;
                        }
                    }
                u8* got = UXPasteboard.general().text();
                if (got != (u8*)0 && got[0] != (u8)0)
                    {
                    typingRun = false;
                    self.typeText(String.withCString(got));
                    typingRun = false;
                    }
                return;
                }
            }
        // the moving keys, by scan code (GEM's), and their Shift forms
        if (scan == (i32)$4B || scan == (i32)$73)
            {
            i32 to = selLen > (i32)0 && !shift ? selStart : self.prevChar(caret);
            self.moveTo(to, shift);
            return;
            }
        if (scan == (i32)$4D || scan == (i32)$74)
            {
            i32 to = selLen > (i32)0 && !shift ? selStart + selLen : self.nextChar(caret);
            self.moveTo(to, shift);
            return;
            }
        if (scan == (i32)$48 || scan == (i32)$50)
            {
            Array<Range>* lines = self.drawnLines();
            UXRect b = self.bounds();
            i32 measure = (i32)b.w - (i32)UX_TV_PAD * (i32)2;
            u32 l = self.lineOf(lines, caret);
            Range* cur = (Range* ?)lines.get(l);
            i32 x = self.xIn(cur, caret, measure);
            i32 target = scan == (i32)$48 ? (i32)l - (i32)1 : (i32)l + (i32)1;
            if (target < (i32)0)
                {
                self.moveTo((i32)0, shift);
                return;
                }
            if (target >= (i32)lines.count())
                {
                self.moveTo(model.length(), shift);
                return;
                }
            Range* ln = (Range* ?)lines.get((u32)target);
            i32 best = ln.loc;
            i32 bestD = (i32)1000000;
            for (i32 i = ln.loc; i <= ln.loc + ln.len; i = i == ln.loc + ln.len ? i + (i32)1 : self.nextChar(i))
                {
                i32 d = self.xIn(ln, i, measure) - x;
                d = d < (i32)0 ? (i32)0 - d : d;
                if (d < bestD)
                    {
                    bestD = d;
                    best = i;
                    }
                }
            self.moveTo(best, shift);
            return;
            }
        if (scan == (i32)$47 || scan == (i32)$4F)
            {
            Array<Range>* lines = self.drawnLines();
            Range* ln = (Range* ?)lines.get(self.lineOf(lines, caret));
            self.moveTo(scan == (i32)$47 ? ln.loc : ln.loc + ln.len, shift);
            return;
            }
        if (ascii == (i32)8)
            {
            if (selLen > (i32)0)
                {
                self.removeRange(selStart, selStart + selLen);
                }
            else if (caret > (i32)0)
                {
                self.removeRange(self.prevChar(caret), caret);
                }
            return;
            }
        if (ascii == (i32)127 || scan == (i32)$53)
            {
            if (selLen > (i32)0)
                {
                self.removeRange(selStart, selStart + selLen);
                }
            else if (caret < model.length())
                {
                self.removeRange(caret, self.nextChar(caret));
                }
            return;
            }
        if (ascii == (i32)13 || ascii == (i32)10)
            {
            self.typeText(String.withCString((u8*)"\n"));
            return;
            }
        // Tab types a tab where the view takes it (acceptsTab); else, and Shift-Tab and Control-Tab
        // always, it goes up the chain to the window, which moves the keyboard on
        if (ascii == (i32)UX_KEY_TAB && !shift && ((u16)e.modifiers & (u16)(UX_MOD_CTRL | UX_MOD_ALT)) == (u16)0 && self.takesTabKey())
            {
            self.typeText(String.withCString((u8*)"\t"));
            return;
            }
        if (ascii >= (i32)32 && ascii < (i32)127 && !ctrl)
            {
            u8 one[2];
            one[0] = (u8)ascii;
            one[1] = (u8)0;
            self.typeText(String.withCString(&one[0]));
            return;
            }
        super.keyDown(e); // not the view's: up the chain
        }

    void mouseDown(UXEvent* e)
        {
        if (self.isNative())
            {
            return;
            }
        UXRect a = self.absoluteFrame();
        pressAt = self.indexAt((i32)e.x - (i32)a.x, (i32)e.y - (i32)a.y);
        self.moveTo(pressAt, false);
        self.trackMouse(e); // the desktops follow the press here: mouseDragged selects, mouseUp a link
        }

    void mouseDragged(UXEvent* e)
        {
        if (self.isNative())
            {
            return;
            }
        UXRect a = self.absoluteFrame();
        i32 at = self.indexAt((i32)e.x - (i32)a.x, (i32)e.y - (i32)a.y);
        if (at != pressAt)
            {
            pressAt = (i32)-1; // a drag selects: not a click on a link
            }
        self.moveTo(at, true);
        }

    // A click (no drag) on a link in a read-only view: to the delegate.
    void mouseUp(UXEvent* e)
        {
        i32 at = pressAt;
        pressAt = (i32)-1;
        if (!self.isNative())
            {
            self.clickedAt(at);
            }
        }
    // The native view was clicked (pressed and let go, no drag) at byte i of the text, the backend
    // reports it for a view the user cannot edit: a link there goes to the delegate, as in the drawn view.
    void nativeClicked(i32 i)
        {
        if (self.isNative())
            {
            self.clickedAt(i);
            }
        }
    // A click at byte i of a read-only view: the link there, if any, to the delegate.
    void clickedAt(i32 i)
        {
        if (!readOnly || i < (i32)0 || delegate == (UXTextViewDelegate*)0)
            {
            return;
            }
        String* url = self.linkAt(i);
        if (url == (String*)0)
            {
            return;
            }
        callback f void(UXTextView * tv, String * u) = &delegate.textViewLinkActivated;
        if (f)
            {
            f(self, url);
            }
        }

    void scrollWheel(UXEvent* e)
        {
        if (self.isNative())
            {
            return;
            }
        scrollY = scrollY - e.a * (self.size0() + (i32)5) * (i32)3;
        scrollY = scrollY < (i32)0 ? (i32)0 : scrollY;
        self.setNeedsDisplay();
        }

    void drawRect(UXGraphics* g, UXRect dirty)
        {
        UXRect b = self.bounds();
        // embedded (a document's block): the page shows through, with no edge; a background of the
        // app's own still fills it
        if (!embedded || background != (i32)0)
            {
            g.fillRectRGB(b, UXTextView.part(background, (i32)0xFFFFFF, (i32)16), UXTextView.part(background, (i32)0xFFFFFF, (i32)8),
                          UXTextView.part(background, (i32)0xFFFFFF, (i32)0));
            }
        if (!embedded)
            {
            i32 r = (i32)((i32)b.x + (i32)b.w - (i32)1);
            i32 bt = (i32)((i32)b.y + (i32)b.h - (i32)1);
            g.drawLine(b.x, b.y, r, b.y, (i32)9);
            g.drawLine(b.x, bt, r, bt, (i32)9);
            g.drawLine(b.x, b.y, b.x, bt, (i32)9);
            g.drawLine(r, b.y, r, bt, (i32)9);
            }
        String* textStr = model.text(); // held while its bytes are read
        u8* text = textStr.cString();
        Array<Range>* lines = self.drawnLines();
        // the placeholder, dimmed, while the text is empty
        if (self.showsPlaceholder())
            {
            i32 psz = self.size0();
            Range* first = lines.count() > (u16)0 ? (Range* ?)lines.get((u32)0) : (Range*)0;
            i32 plh = first != (Range*)0 ? self.lineHeightOf(first) : psz + (i32)6;
            g.drawTextFontRGBA(placeholder, (i32)UX_TV_PAD, (i32)((i32)UX_TV_PAD - scrollY + plh - psz - (i32)3), baseMono ? (u8*)"monospace" : (u8*)"",
                               psz, (i32)UXWEIGHT_NORMAL, false, (i32)140, (i32)140, (i32)140, (i32)255);
            }
        i32 measure = (i32)b.w - (i32)UX_TV_PAD * (i32)2;
        i32 y = (i32)UX_TV_PAD - scrollY;
        for (u32 k = (u32)0; k < lines.count(); k = k + (u32)1)
            {
            Range* ln = (Range* ?)lines.get(k);
            i32 lh = self.lineHeightOf(ln);
            if (y + lh < (i32)0)
                {
                y = y + lh;
                continue;
                }
            if (y > (i32)b.h)
                {
                break;
                }
            // found matches behind this line (the current one stronger), then the selection
            if (findState != (UXFindState*)0)
                {
                for (i32 fm = (i32)0; fm < findState.count(); fm = fm + (i32)1)
                    {
                    Range* fr = findState.at(fm);
                    i32 f0 = fr.loc > ln.loc ? fr.loc : ln.loc;
                    i32 f1 = fr.loc + fr.len < ln.loc + ln.len ? fr.loc + fr.len : ln.loc + ln.len;
                    if (f1 > f0)
                        {
                        i32 fx0 = self.xIn(ln, f0, measure);
                        i32 fx1 = self.xIn(ln, f1, measure);
                        bool cur = fm == findState.current;
                        g.fillRectRGB(UXGeom.make((i32)fx0, (i32)y, (i32)(fx1 - fx0), (i32)lh), (i32)255, cur ? (i32)150 : (i32)235, cur ? (i32)0 : (i32)90);
                        }
                    }
                }
            // the selection behind this line's part of it
            i32 s0 = selStart > ln.loc ? selStart : ln.loc;
            i32 s1 = selStart + selLen < ln.loc + ln.len ? selStart + selLen : ln.loc + ln.len;
            if (selLen > (i32)0 && s1 > s0)
                {
                i32 x0 = self.xIn(ln, s0, measure);
                i32 x1 = self.xIn(ln, s1, measure);
                g.fillRectRGB(UXGeom.make((i32)x0, (i32)y, (i32)(x1 - x0), (i32)lh), UXTextView.part(selectionColor, (i32)0xB4CDF5, (i32)16),
                              UXTextView.part(selectionColor, (i32)0xB4CDF5, (i32)8), UXTextView.part(selectionColor, (i32)0xB4CDF5, (i32)0));
                }
            // the runs, each in its style
            i32 i = ln.loc;
            while (i < ln.loc + ln.len)
                {
                i32 j = UXTextLayout.styleEnd(model, i, ln.loc + ln.len);
                UXTextStyle* st = UXTextStyle.at(model, i).shown(self.size0()); // a heading's bold and size
                i32 n = j - i;
                u8* piece = (u8*)malloc((u32)n + (u32)1);
                for (i32 q = (i32)0; q < n; q = q + (i32)1)
                    {
                    piece[q] = text[i + q] == (u8)10 ? (u8)32 : text[i + q];
                    }
                piece[n] = (u8)0;
                i32 x = self.xIn(ln, i, measure);
                i32 sz = st.size > (i32)0 ? (i32)st.size : self.size0();
                // a link in the link colour; quoted text (no indent here) in the quote colour
                i32 rgb = st.color >= (i32)0 ? st.color
                                             : (st.link != (String*)0 ? (i32)UX_TV_LINK_COLOUR
                                                                      : (st.quote > (i32)0 ? (i32)0x5A6E8C : (ink >= (i32)0 ? ink : (i32)0)));
                if (st.background >= (i32)0)
                    {
                    i32 xe = self.xIn(ln, j, measure);
                    g.fillRectRGB(UXGeom.make((i32)x, (i32)y, (i32)(xe - x), (i32)lh), (st.background >> (i32)16) & (i32)255,
                                  (st.background >> (i32)8) & (i32)255, st.background & (i32)255);
                    }
                g.drawTextFontRGBA(piece, (i32)x, (i32)(y + lh - sz - (i32)3),
                                   st.monospace || baseMono ? (u8*)"monospace" : (st.font != (String*)0 ? st.font.cString() : (u8*)""),
                                   sz, st.bold ? (i32)UXWEIGHT_BOLD : (i32)UXWEIGHT_NORMAL, st.italic,
                                   (rgb >> (i32)16) & (i32)255, (rgb >> (i32)8) & (i32)255, rgb & (i32)255, (i32)255);
                if (st.underline || st.link != (String*)0)
                    {
                    i32 xe = self.xIn(ln, j, measure);
                    g.fillRectRGB(UXGeom.make((i32)x, (i32)(y + lh - (i32)3), (i32)(xe - x), (i32)1),
                                  (rgb >> (i32)16) & (i32)255, (rgb >> (i32)8) & (i32)255, rgb & (i32)255);
                    }
                if (st.strike)
                    {
                    i32 xe = self.xIn(ln, j, measure);
                    g.fillRectRGB(UXGeom.make((i32)x, (i32)(y + lh - sz / (i32)2 - (i32)3), (i32)(xe - x), (i32)1),
                                  (rgb >> (i32)16) & (i32)255, (rgb >> (i32)8) & (i32)255, rgb & (i32)255);
                    }
                free((pointer)piece);
                i = j;
                }
            // the caret
            if (selLen == (i32)0 && self.lineOf(lines, caret) == k)
                {
                i32 cx = self.xIn(ln, caret, measure);
                g.fillRectRGB(UXGeom.make((i32)cx, (i32)(y + (i32)1), (i32)1, (i32)(lh - (i32)2)), UXTextView.part(caretColor, ink >= (i32)0 ? ink : (i32)0, (i32)16),
                          UXTextView.part(caretColor, ink >= (i32)0 ? ink : (i32)0, (i32)8),
                          UXTextView.part(caretColor, ink >= (i32)0 ? ink : (i32)0, (i32)0));
                }
            y = y + lh;
            }
        }

    // ---- inside ------------------------------------------------------------------------------

    void toggle(u8* name, i32 flag)
        {
        Range* sel = self.selectedRange();
        if (sel.len == (i32)0)
            {
            bool v = !self.hasFlag(typing, flag);
            self.setFlag(typing, flag, v);
            self.pushTyping();
            return;
            }
        bool all = true;
        for (i32 i = sel.loc; i < sel.loc + sel.len; i = i + (i32)1)
            {
            if (!self.hasFlag(UXTextStyle.at(model, i), flag))
                {
                all = false;
                break;
                }
            }
        self.setFlag(typing, flag, !all);
        self.restyle(name, all ? (Object*)0 : (Object*)Number.withBool(true), sel.loc, sel.len);
        }

    bool hasFlag(UXTextStyle* st, i32 flag)
        {
        if (flag == UX_TV_STRIKE)
            {
            return st.strike;
            }
        return flag == UX_TV_BOLD ? st.bold : (flag == UX_TV_ITALIC ? st.italic : st.underline);
        }

    void setFlag(UXTextStyle* st, i32 flag, bool v)
        {
        if (flag == UX_TV_BOLD)
            {
            st.bold = v;
            }
        else if (flag == UX_TV_ITALIC)
            {
            st.italic = v;
            }
        else if (flag == UX_TV_STRIKE)
            {
            st.strike = v;
            }
        else
            {
            st.underline = v;
            }
        }

    // One attribute set (or, with value 0, removed) over bytes [s, s+l), as one undoable edit.
    void restyle(u8* name, Object* value, i32 s, i32 l)
        {
        String* key = String.withCString(name);
        typingRun = false;
        if (self.isNative())
            {
            self.pull();
            if (!self.nativeUndoes())
                {
                self.snapshot();
                }
            AttributedString* piece = model.substring(Range.make(s, l));
            if (value != (Object*)0)
                {
                piece.setAttribute(key, value, Range.make((i32)0, l));
                }
            else
                {
                piece.removeAttribute(key, Range.make((i32)0, l));
                }
            self.pushReplace(s, l, piece, (i32)1);
            self.pull();
            self.fireChange();
            return;
            }
        self.snapshot();
        if (value != (Object*)0)
            {
            model.setAttribute(key, value, Range.make(s, l));
            }
        else
            {
            model.removeAttribute(key, Range.make(s, l));
            }
        self.fireChange();
        }

    // The style typing gets with the caret at i: the byte before it, or the first at the start.
    UXTextStyle* styleBefore(i32 i)
        {
        if (model.length() == (i32)0)
            {
            return typing;
            }
        return UXTextStyle.at(model, i > (i32)0 ? i - (i32)1 : (i32)0);
        }

    i32 paragraphStart(i32 i)
        {
        String* t = model.text();
        u8* p = t.cString();
        i32 k = i;
        while (k > (i32)0 && p[k - (i32)1] != (u8)10)
            {
            k = k - (i32)1;
            }
        return k;
        }

    i32 paragraphEnd(i32 i)
        {
        String* t = model.text();
        u8* p = t.cString();
        i32 n = model.length();
        i32 k = i;
        while (k < n && p[k] != (u8)10)
            {
            k = k + (i32)1;
            }
        return k;
        }

    // The attributes a style stands for, leaving out the defaults.
    Map* attrsOf(UXTextStyle* st)
        {
        Map* m = new Map();
        if (st.bold)
            {
            m.set(String.withCString((u8*)"bold"), Number.withBool(true));
            }
        if (st.italic)
            {
            m.set(String.withCString((u8*)"italic"), Number.withBool(true));
            }
        if (st.underline)
            {
            m.set(String.withCString((u8*)"underline"), Number.withBool(true));
            }
        if (st.monospace)
            {
            m.set(String.withCString((u8*)"monospace"), Number.withBool(true));
            }
        if (st.color >= (i32)0)
            {
            m.set(String.withCString((u8*)"color"), Number.with(st.color));
            }
        if (st.size > (i32)0)
            {
            m.set(String.withCString((u8*)"size"), Number.with((i32)st.size));
            }
        if (st.alignment != (i32)UX_ALIGN_LEFT)
            {
            m.set(String.withCString((u8*)"alignment"), Number.with(st.alignment));
            }
        if (st.strike)
            {
            m.set(String.withCString((u8*)"strike"), Number.withBool(true));
            }
        if (st.quote > (i32)0)
            {
            m.set(String.withCString((u8*)"quote"), Number.with(st.quote));
            }
        if (st.list != (i32)UX_LIST_NONE)
            {
            m.set(String.withCString((u8*)"list"), Number.with(st.list));
            }
        if (st.font != (String*)0)
            {
            m.set(String.withCString((u8*)"font"), st.font);
            }
        if (st.background >= (i32)0)
            {
            m.set(String.withCString((u8*)"background"), Number.with(st.background));
            }
        if (st.heading > (i32)0)
            {
            m.set(String.withCString((u8*)"heading"), Number.with(st.heading));
            }
        if (st.indent > (i32)0)
            {
            m.set(String.withCString((u8*)"indent"), Number.with(st.indent));
            }
        return m;
        }

    static i32 flagsOf(UXTextStyle* given)
        {
        UXTextStyle* st = given.shown((i32)UX_TV_SIZE); // a heading's bold
        i32 f = (i32)0;
        if (st.bold)
            {
            f = f | UX_TV_BOLD;
            }
        if (st.italic)
            {
            f = f | UX_TV_ITALIC;
            }
        if (st.underline)
            {
            f = f | UX_TV_UNDERLINE;
            }
        if (st.monospace)
            {
            f = f | UX_TV_MONO;
            }
        if (st.strike)
            {
            f = f | UX_TV_STRIKE;
            }
        if (st.link != (String*)0)
            {
            f = f | UX_TV_UNDERLINE; // a link shows underlined
            }
        if (st.list != (i32)UX_LIST_NONE)
            {
            f = f | UX_TV_LIST;
            }
        f = f | ((st.heading & (i32)3) << UX_TV_HEADING_SHIFT) | ((st.indent & (i32)7) << UX_TV_INDENT_SHIFT) |
            ((uxTvFontIndex(st.font) & (i32)UX_TV_FONT_MAX) << UX_TV_FONT_SHIFT);
        return f | ((st.alignment & (i32)3) << (i32)4) | ((st.quote & (i32)7) << UX_TV_QUOTE_SHIFT);
        }
    // A run's size word: the point size shown (a heading's when it has none) and the highlight.
    static i32 sizeOf(UXTextStyle* given)
        {
        UXTextStyle* st = given.shown((i32)UX_TV_SIZE);
        i32 bg = given.background >= (i32)0 ? (given.background & (i32)0xFFFFFF) : (i32)0;
        if (given.background >= (i32)0 && bg == (i32)0)
            {
            bg = (i32)1;
            }
        return ((i32)st.size & (i32)255) | (bg << (i32)8);
        }

    static i32 colourOf(UXTextStyle* st)
        {
        if (st.color < (i32)0 && st.link != (String*)0)
            {
            return (i32)0x01000000 | (i32)UX_TV_LINK_COLOUR;
            }
        return st.color >= (i32)0 ? ((i32)0x01000000 | (st.color & (i32)0xFFFFFF)) : (i32)0;
        }

    // The style a packed run stands for.
    static UXTextStyle* styleOfRun(i32 flags, i32 colour, i32 size)
        {
        UXTextStyle* st = new UXTextStyle();
        st.bold = (flags & UX_TV_BOLD) != (i32)0;
        st.italic = (flags & UX_TV_ITALIC) != (i32)0;
        st.underline = (flags & UX_TV_UNDERLINE) != (i32)0;
        st.monospace = (flags & UX_TV_MONO) != (i32)0;
        st.strike = (flags & UX_TV_STRIKE) != (i32)0;
        st.quote = (flags >> UX_TV_QUOTE_SHIFT) & (i32)7;
        st.list = (flags & UX_TV_LIST) != (i32)0 ? (i32)UX_LIST_BULLET : (i32)UX_LIST_NONE; // the kind is the marker's (pull)
        st.alignment = (flags >> (i32)4) & (i32)3;
        st.color = (colour & (i32)0x01000000) != (i32)0 ? (colour & (i32)0xFFFFFF) : (i32)-1;
        st.size = (i32)(size & (i32)255);
        i32 bg = (size >> (i32)8) & (i32)0xFFFFFF;
        st.background = bg != (i32)0 ? (bg == (i32)1 ? (i32)0 : bg) : (i32)-1;
        st.heading = (flags >> UX_TV_HEADING_SHIFT) & (i32)3;
        st.indent = (flags >> UX_TV_INDENT_SHIFT) & (i32)7;
        st.font = uxTvFontName((flags >> UX_TV_FONT_SHIFT) & (i32)UX_TV_FONT_MAX);
        if (st.heading > (i32)0)
            {
            // the heading's own look is not the text's: no bold of its own, no size if it has the heading's
            st.bold = false;
            if ((i32)st.size == UXTextStyle.headingSize(st.heading, (i32)UX_TV_SIZE))
                {
                st.size = (i32)0;
                }
            }
        return st;
        }

    // as's runs, packed five i32s each; n receives the count.  The caller frees the result.
    i32* packRuns(AttributedString* as, i32* n)
        {
        u32 k = as.runCount();
        i32* runs = (i32*)malloc(((u32)k + (u32)1) * (u32)5 * (u32)4);
        for (u32 j = (u32)0; j < k; j = j + (u32)1)
            {
            Range* r = as.runRange(j);
            UXTextStyle* st = UXTextStyle.of(as.runAttributes(j));
            i32 o = (i32)j * (i32)5;
            runs[o] = r.loc;
            runs[o + (i32)1] = r.len;
            runs[o + (i32)2] = UXTextView.flagsOf(st);
            runs[o + (i32)3] = UXTextView.colourOf(st);
            runs[o + (i32)4] = UXTextView.sizeOf(st);
            }
        uxTvTellFonts();
        n[0] = (i32)k;
        return runs;
        }

    void pushAll(void)
        {
        callback f void(i32 handle, i32 node, u8 * text, i32 nbytes, i32 * runs, i32 nruns) = &gDriver.textViewSetAll;
        if (!f)
            {
            return;
            }
        String* t = model.text();
        i32 n = (i32)0;
        i32* runs = self.packRuns(model, &n);
        f(nativeWin, nativeNode, t.cString(), model.length(), runs, n);
        free((pointer)runs);
        }

    void pushReplace(i32 s, i32 l, AttributedString* piece, i32 attrsOnly)
        {
        callback f void(i32 handle, i32 node, i32 start, i32 len, u8 * text, i32 nbytes, i32 * runs, i32 nruns,
                        i32 attrsOnly) = &gDriver.textViewReplace;
        if (!f)
            {
            return;
            }
        String* t = piece.text();
        i32 n = (i32)0;
        i32* runs = self.packRuns(piece, &n);
        f(nativeWin, nativeNode, s, l, t.cString(), piece.length(), runs, n, attrsOnly);
        free((pointer)runs);
        }

    void pushSelection(void)
        {
        callback f void(i32 handle, i32 node, i32 start, i32 len) = &gDriver.textViewSetSelection;
        if (f)
            {
            f(nativeWin, nativeNode, selStart, selLen);
            }
        }

    void pushTyping(void)
        {
        callback f void(i32 handle, i32 node, i32 flags, i32 colour, i32 size) = &gDriver.textViewSetTyping;
        if (f) // (nested: a callback is never an operand of && here, wasm32 misreads one, #1123)
            {
            if (self.isNative())
                {
                i32 tf = UXTextView.flagsOf(typing);
                uxTvTellFonts();
                f(nativeWin, nativeNode, tf, UXTextView.colourOf(typing), UXTextView.sizeOf(typing));
                }
            }
        }

    // The model, read back from the native view.
    void pull(void)
        {
        callback size void(i32 handle, i32 node, i32 * nbytes, i32 * nruns) = &gDriver.textViewSize;
        callback rd i32(i32 handle, i32 node, u8 * buf, i32 cap, i32 * runs, i32 maxRuns) = &gDriver.textViewRead;
        if (!self.isNative() || !size || !rd)
            {
            return;
            }
        i32 nb = (i32)0;
        i32 nr = (i32)0;
        size(nativeWin, nativeNode, &nb, &nr);
        u8* buf = (u8*)malloc((u32)nb + (u32)1);
        i32* runs = (i32*)malloc(((u32)nr + (u32)1) * (u32)5 * (u32)4);
        i32 k = (i32)0;
        if (rd)
            {
            k = rd(nativeWin, nativeNode, buf, nb + (i32)1, runs, nr);
            }
        AttributedString* m = AttributedString.withString(String.withCString(buf));
        for (i32 j = (i32)0; j < k; j = j + (i32)1)
            {
            i32 o = j * (i32)5;
            Map* a = self.attrsOf(UXTextView.styleOfRun(runs[o + (i32)2], runs[o + (i32)3], runs[o + (i32)4]));
            if (a.count() > (u32)0)
                {
                m.setAttributes(a, Range.make(runs[o], runs[o + (i32)1]));
                }
            }
        free((pointer)buf);
        free((pointer)runs);
        UXTextView.carryLinks(model, m);
        UXTextView.listKindsFromMarkers(m);
        UXTextView.evenParagraphs(m);
        model = m;
        }

    // A paragraph's heading level, indent and quote depth are its first byte's, over the whole of it:
    // text the user types may come back without them (UIKit leaves UXKit's own record out of what it
    // types), and they are the paragraph's, not the run's.
    static void evenParagraphs(AttributedString* m)
        {
        String* t = m.text();
        u8* b = t.cString();
        i32 n = m.length();
        i32 p = (i32)0;
        while (p < n)
            {
            i32 e = p;
            while (e < n && b[e] != (u8)10)
                {
                e = e + (i32)1;
                }
            i32 end = e < n ? e + (i32)1 : e;
            UXTextStyle* ps = UXTextStyle.at(m, p);
            if (end - p > (i32)1)
                {
                bool uneven = false;
                for (i32 i = UXTextLayout.styleEnd(m, p, end); i < end; i = UXTextLayout.styleEnd(m, i, end))
                    {
                    UXTextStyle* o = UXTextStyle.at(m, i);
                    if (o.heading != ps.heading || o.indent != ps.indent || o.quote != ps.quote)
                        {
                        uneven = true;
                        }
                    }
                if (uneven)
                    {
                    UXTextStyle.setHeading(m, ps.heading, p, end - p);
                    UXTextStyle.setIndent(m, ps.indent, p, end - p);
                    UXTextStyle.setQuote(m, ps.quote, p, end - p);
                    }
                }
            if (ps.heading > (i32)0)
                {
                // a heading's bold and size are the heading's (typed text came back with them as its own)
                m.removeAttribute(String.withCString((u8*)"bold"), Range.make(p, end - p));
                i32 hs = UXTextStyle.headingSize(ps.heading, (i32)UX_TV_SIZE);
                for (i32 i = p; i < end; i = UXTextLayout.styleEnd(m, i, end))
                    {
                    i32 j = UXTextLayout.styleEnd(m, i, end);
                    if ((i32)UXTextStyle.at(m, i).size == hs)
                        {
                        m.removeAttribute(String.withCString((u8*)"size"), Range.make(i, j - i));
                        }
                    }
                }
            p = end;
            }
        }

    // A native view holds no URLs: across its edit, each link of the content before it (old) stays on
    // the same text in the content after it (now), where that text is unchanged at the start or the end;
    // the underline and colour that showed it are the link's, not the text's own.  Text typed just
    // after a link takes its look natively, and none of it here.
    static void carryLinks(AttributedString* old, AttributedString* now)
        {
        if (old == (AttributedString*)0)
            {
            return;
            }
        String* ot = old.text();
        String* nt = now.text();
        u8* ob = ot.cString();
        u8* nb = nt.cString();
        i32 on = old.length();
        i32 nn = now.length();
        i32 pre = (i32)0;
        while (pre < on && pre < nn && ob[pre] == nb[pre])
            {
            pre = pre + (i32)1;
            }
        i32 suf = (i32)0;
        while (suf < on - pre && suf < nn - pre && ob[on - (i32)1 - suf] == nb[nn - (i32)1 - suf])
            {
            suf = suf + (i32)1;
            }
        for (u32 j = (u32)0; j < old.runCount(); j = j + (u32)1)
            {
            UXTextStyle* st = UXTextStyle.of(old.runAttributes(j));
            if (st.link == (String*)0)
                {
                continue;
                }
            Range* r = old.runRange(j);
            i32 a = r.loc;
            i32 b = r.loc + r.len;
            if (a < pre)
                {
                UXTextView.putLink(now, st.link, a, (b < pre ? b : pre) - a);
                }
            if (b > on - suf)
                {
                i32 a2 = a > on - suf ? a : on - suf;
                UXTextView.putLink(now, st.link, a2 + (nn - on), b - a2);
                }
            }
        // typed after a link: the look it took natively is not the text's
        for (i32 i = pre; i < nn - suf; i = i + (i32)1)
            {
            UXTextStyle* s = UXTextStyle.at(now, i);
            if (s.link == (String*)0 && s.underline && s.color == (i32)UX_TV_LINK_COLOUR)
                {
                now.removeAttribute(String.withCString((u8*)"underline"), Range.make(i, (i32)1));
                now.removeAttribute(String.withCString((u8*)"color"), Range.make(i, (i32)1));
                }
            }
        }
    static void putLink(AttributedString* as, String* url, i32 s, i32 l)
        {
        if (l <= (i32)0)
            {
            return;
            }
        Range* r = Range.make(s, l);
        as.setAttribute(String.withCString((u8*)"link"), url, r);
        as.removeAttribute(String.withCString((u8*)"underline"), r);
        if (UXTextStyle.at(as, s).color == (i32)UX_TV_LINK_COLOUR)
            {
            as.removeAttribute(String.withCString((u8*)"color"), r);
            }
        }
    // A native view knows a paragraph is a list item (its indent), not of which kind: the marker says.
    static void listKindsFromMarkers(AttributedString* as)
        {
        String* t = as.text();
        u8* b = t.cString();
        i32 n = as.length();
        i32 p = (i32)0;
        while (p < n)
            {
            i32 e = p;
            while (e < n && b[e] != (u8)10)
                {
                e = e + (i32)1;
                }
            i32 pl = (e < n ? e + (i32)1 : e) - p;
            if (UXTextStyle.at(as, p).list != (i32)UX_LIST_NONE)
                {
                i32 k = UXTextStyle.markerKind(b, p, e);
                if (k != (i32)UX_LIST_NONE)
                    {
                    UXTextStyle.setList(as, k, p, pl);
                    }
                }
            p = e + (i32)1;
            }
        }

    void tellObserver(void)
        {
        callback o void(UXTextView * tv) = formatObserver;
        if (o)
            {
            o(self);
            }
        }

    // ---- edits made of several steps, as one undoable change ------------------------------------
    void beginEdit(void)
        {
        typingRun = false;
        if (self.isNative())
            {
            self.pull();
            if (!self.nativeUndoes())
                {
                self.snapshot();
                }
            return;
            }
        self.snapshot();
        }
    // Bytes [s, s+l) replaced by piece, in the model and the native view alike; the selection stays.
    void rawReplace(i32 s, i32 l, AttributedString* piece)
        {
        if (self.isNative())
            {
            self.pushReplace(s, l, piece, (i32)0);
            }
        model.replaceWithAttributed(Range.make(s, l), piece);
        }
    // One attribute set (value 0: removed) over [s, s+l), in the model and the native view alike.
    void rawAttribute(u8* name, Object* value, i32 s, i32 l)
        {
        String* key = String.withCString(name);
        if (value != (Object*)0)
            {
            model.setAttribute(key, value, Range.make(s, l));
            }
        else
            {
            model.removeAttribute(key, Range.make(s, l));
            }
        if (self.isNative())
            {
            self.pushReplace(s, l, model.substring(Range.make(s, l)), (i32)1);
            }
        }
    void endEdit(i32 selS, i32 selL)
        {
        if (self.isNative())
            {
            self.pull();
            }
        selStart = selS;
        selLen = selL;
        if (self.isNative())
            {
            self.pushSelection();
            }
        self.fireChange();
        self.fireSelection();
        }
    // restyle, for an attribute the native view does not hold (a link): set again after it pulls.
    void restyleText(u8* name, Object* value, i32 s, i32 l)
        {
        self.restyle(name, value, s, l);
        if (self.isNative() && l > (i32)0)
            {
            String* key = String.withCString(name);
            if (value != (Object*)0)
                {
                UXTextView.putLink(model, (String* ?)value, s, l);
                }
            else
                {
                model.removeAttribute(key, Range.make(s, l));
                }
            listBase = model.copy();
            }
        }

    // ---- list markers kept right ----------------------------------------------------------------
    // After every change: Return in a list item makes the new paragraph an item too (its marker put in);
    // Return in an empty item ends the list there; an item whose marker was deleted stops being one;
    // a marker of the wrong kind becomes the right one, and numbered items count up from 1 in each run
    // of them.  Compared with the content as it was last made right (listBase).
    void tidyLists(void)
        {
        AttributedString* base = listBase;
        listBase = model.copy();
        Range* sel = self.selectedRange();
        i32 cs = sel.loc;
        i32 ce = sel.loc + sel.len;
        bool changed = false;
        if (base != (AttributedString*)0)
            {
            String* ot = base.text();
            String* nt = model.text();
            u8* ob = ot.cString();
            u8* nb = nt.cString();
            i32 on = base.length();
            i32 nn = model.length();
            i32 pre = (i32)0;
            while (pre < on && pre < nn && ob[pre] == nb[pre])
                {
                pre = pre + (i32)1;
                }
            i32 suf = (i32)0;
            while (suf < on - pre && suf < nn - pre && ob[on - (i32)1 - suf] == nb[nn - (i32)1 - suf])
                {
                suf = suf + (i32)1;
                }
            // a pure insertion is ambiguous where the bytes around it repeat (a newline typed after
            // "b" in "b\nc" reads as one before "c"): take the earliest place, where Return at the
            // end of an item puts it
            if (on - pre - suf == (i32)0)
                {
                while (pre > (i32)0 && suf < nn - pre && nb[pre - (i32)1] == nb[nn - suf - (i32)1])
                    {
                    pre = pre - (i32)1;
                    suf = suf + (i32)1;
                    }
                }
            // the inserted bytes [pre, nn-suf): a newline among them, in an item?
            i32 nl = (i32)-1;
            for (i32 q = pre; q < nn - suf; q = q + (i32)1)
                {
                if (nb[q] == (u8)10)
                    {
                    nl = q;
                    break;
                    }
                }
            if (nl >= (i32)0 && on > (i32)0)
                {
                i32 ops = pre;
                while (ops > (i32)0 && ob[ops - (i32)1] != (u8)10)
                    {
                    ops = ops - (i32)1;
                    }
                i32 ope = ops;
                while (ope < on && ob[ope] != (u8)10)
                    {
                    ope = ope + (i32)1;
                    }
                i32 oml = UXTextStyle.markerLength(ob, ops, ope);
                i32 okind = oml > (i32)0 ? UXTextStyle.at(base, ops < on ? ops : on - (i32)1).list : (i32)UX_LIST_NONE;
                if (okind != (i32)UX_LIST_NONE)
                    {
                    if (ope - ops == oml && pre == ope && nn - suf - pre == (i32)1)
                        {
                        // Return in an empty item ends the list there: its marker and the new line go, and the
                        // caret stays on the line, now an ordinary empty paragraph
                        self.rawReplace(ops, oml + (i32)1, AttributedString.withString(String.withCString((u8*)"")));
                        cs = ops;
                        ce = ops;
                        i32 n2 = model.length();
                        i32 e2 = ops + (i32)1 <= n2 ? ops + (i32)1 : n2;
                        if (e2 > ops)
                            {
                            self.rawAttribute((u8*)"list", (Object*)0, ops, e2 - ops);
                            }
                        changed = true;
                        }
                    else
                        {
                        // each new paragraph in the inserted bytes is an item of the same kind
                        i32 q = pre;
                        while (q < (i32)model.length() - suf)
                            {
                            String* ct = model.text();
                            u8* cb = ct.cString();
                            if (cb[q] != (u8)10)
                                {
                                q = q + (i32)1;
                                continue;
                                }
                            i32 ps = q + (i32)1;
                            i32 cn = model.length();
                            i32 pe = ps;
                            while (pe < cn && cb[pe] != (u8)10)
                                {
                                pe = pe + (i32)1;
                                }
                            if (UXTextStyle.markerLength(cb, ps, pe) == (i32)0)
                                {
                                String* mk = UXTextStyle.marker(okind, (i32)1);
                                AttributedString* piece = AttributedString.withAttributes(mk, self.attrsOf(UXTextStyle.at(model, q)));
                                self.rawReplace(ps, (i32)0, piece);
                                i32 d = piece.length();
                                if (cs >= ps)
                                    {
                                    cs = cs + d;
                                    ce = ce + d;
                                    }
                                pe = pe + d;
                                }
                            i32 cn2 = model.length();
                            i32 plen = (pe < cn2 ? pe + (i32)1 : pe) - ps;
                            if (plen > (i32)0)
                                {
                                self.rawAttribute((u8*)"list", (Object*)Number.with(okind), ps, plen);
                                }
                            changed = true;
                            q = pe;
                            }
                        }
                    }
                }
            }
        // markers: an item without one stops being an item; the right kind; numbers counting up
        i32 count = (i32)0;
        i32 runQuote = (i32)-1;
        i32 p = (i32)0;
        while (p < model.length())
            {
            String* ct = model.text();
            u8* cb = ct.cString();
            i32 cn = model.length();
            i32 e = p;
            while (e < cn && cb[e] != (u8)10)
                {
                e = e + (i32)1;
                }
            UXTextStyle* ps = UXTextStyle.at(model, p);
            i32 ml = UXTextStyle.markerLength(cb, p, e);
            i32 plen = (e < cn ? e + (i32)1 : e) - p;
            if (ps.list != (i32)UX_LIST_NONE && ml == (i32)0)
                {
                self.rawAttribute((u8*)"list", (Object*)0, p, plen);
                changed = true;
                count = (i32)0;
                }
            else if (ps.list != (i32)UX_LIST_NONE)
                {
                if (ps.list == (i32)UX_LIST_NUMBER)
                    {
                    count = ps.quote == runQuote ? count + (i32)1 : (i32)1;
                    runQuote = ps.quote;
                    }
                else
                    {
                    count = (i32)0;
                    runQuote = (i32)-1;
                    }
                String* want = UXTextStyle.marker(ps.list, count);
                u8* wb = want.cString();
                i32 wl = (i32)want.byteLength();
                bool same = wl == ml;
                for (i32 k = (i32)0; same && k < ml; k = k + (i32)1)
                    {
                    same = cb[p + k] == wb[k];
                    }
                if (!same)
                    {
                    self.rawReplace(p, ml, AttributedString.withAttributes(want, self.attrsOf(ps)));
                    i32 d = wl - ml;
                    if (cs > p)
                        {
                        cs = cs + d;
                        ce = ce + d;
                        }
                    e = e + d;
                    changed = true;
                    }
                }
            else
                {
                count = (i32)0;
                runQuote = (i32)-1;
                }
            if (e >= model.length())
                {
                break;
                }
            p = e + (i32)1;
            }
        if (changed)
            {
            selStart = cs < (i32)0 ? (i32)0 : cs;
            selLen = ce - cs > (i32)0 ? ce - cs : (i32)0;
            if (self.isNative())
                {
                self.pull();
                self.pushSelection();
                }
            listBase = model.copy();
            }
        }

    i32 nativeUndo(i32 what)
        {
        callback f i32(i32 handle, i32 node, i32 what) = &gDriver.textViewUndo;
        return f ? f(nativeWin, nativeNode, what) : (i32)0;
        }

    // Before a model edit: the content as it was, for undo.
    void snapshot(void)
        {
        if (sensitive)
            {
            return; // no undo copies of sensitive text
            }
        undoer.registerUndo(&self.restoreSnapshot, (Object*)model.copy());
        }

    void restoreSnapshot(Object* arg)
        {
        AttributedString* old = (AttributedString* ?)arg;
        if (old == (AttributedString*)0)
            {
            return;
            }
        undoer.registerUndo(&self.restoreSnapshot, (Object*)model.copy()); // so the undo can be redone
        // the caret goes after what changed: past the common start, before the common end
        String* was = model.text();
        String* now = old.text();
        u8* p = was.cString();
        u8* q = now.cString();
        i32 pn = model.length();
        i32 qn = old.length();
        i32 head = (i32)0;
        while (head < pn && head < qn && p[head] == q[head])
            {
            head = head + (i32)1;
            }
        i32 tail = (i32)0;
        while (tail < pn - head && tail < qn - head && p[pn - (i32)1 - tail] == q[qn - (i32)1 - tail])
            {
            tail = tail + (i32)1;
            }
        model = old;
        selStart = qn - tail;
        selLen = (i32)0;
        caret = selStart;
        anchor = selStart;
        typingRun = false;
        if (self.isNative())
            {
            self.pushAll();
            self.pushSelection();
            }
        self.fireChange();
        }

    void fireChange(void)
        {
        if (!tidying)
            {
            tidying = true;
            self.tidyLists();
            tidying = false;
            }
        self.tellObserver();
        self.setNeedsDisplay();
        self.showCount();
        if (delegate != (UXTextViewDelegate*)0)
            {
            callback f void(UXTextView * tv) = &delegate.textDidChange;
            if (f)
                {
                f(self);
                }
            }
        }

    // Tell everyone listening where the selection now is (UXTextSelectionDidChangeNotification).
    void postSelectionChange(void)
        {
        Range* r = self.selectedRange();
        Map* info = new Map();
        info.set(String.withCString((u8*)"location"), Number.withI32(r.loc));
        info.set(String.withCString((u8*)"length"), Number.withI32(r.len));
        NotificationCenter.shared().post(String.withCString(UXTextSelectionDidChangeNotification), (Object*)self, info);
        }
    // Taking the keyboard makes this view's selection the one the user is working on.
    bool becomeFirstResponder(void)
        {
        bool took = super.becomeFirstResponder();
        if (took)
            {
            if (self.isNative() && self.hasPlatformFocus() != (i32)1)
                {
                self.focus(); // the native view takes the keys (Tab into it, or the app's own move)
                }
            self.postSelectionChange();
            }
        return took;
        }
    void fireSelection(void)
        {
        self.tellObserver();
        self.postSelectionChange();
        if (delegate != (UXTextViewDelegate*)0)
            {
            callback f void(UXTextView * tv) = &delegate.selectionDidChange;
            if (f)
                {
                f(self);
                }
            }
        }
    }
