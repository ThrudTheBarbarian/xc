// UXDocView.xc — a document of rich text with live parts (UXDoc), shown and edited: each text block a
// native text view sized to its text, each part its kind's view in its box, each image drawn to fit.
// The blocks stand one under another at the view's width, and the view is as tall as they are, so it
// goes in a scroll view (or a window that scrolls) and the document scrolls as a whole.
//
//     UXDocView* dv = new UXDocView();
//     scroller.setDocumentView(dv);            // or any parent, at the reader's width
//     dv.setDoc(UXDoc.fromHTML(html, store), false);  // the reader; true: compose
//     ... dv.doc() is the document, its text as the views hold it (call before toHTML) ...
//
// A part whose type no kind knows shows the picture it was sent with.  Editing (setDoc(..., true))
// lets the text blocks be typed in, and parts be inserted at the caret (the text block splits round
// it), removed (the text either side joins up) and moved up or down; a document being edited always
// has a text block first and last, so there is somewhere to type before and after every part.
//
// The caret moves across the blocks: an arrow, Backspace or Delete at a text block's edge goes to the
// block beside it -- into the text block there, or selecting the part there (a ring round it).  With
// a part selected, Backspace and Delete remove it, the arrows go on to the block beside it, and Return
// or Escape go to the text after it.
//
// Into a part and out again: Control-Tab from a text block gives the next part's view the keyboard
// (Shift-Control-Tab the previous one's), and reads it out; a selected part takes it with Tab or Return.
// In the part, Tab is the part's own; Control-Tab or Escape leave it for the text after it, Shift-
// Control-Tab for the text before it.
//
// Being edited, the document keeps one undo history (undo(), redo(); Command-Z in any of its text
// blocks or on a selected part): its text blocks record their typing in it a run at a time, and its own
// changes -- a part inserted, moved or removed, with the text that splits or joins round it -- record the
// document as it was.  So one Undo takes back the latest change, whichever it was, and a removed part
// comes back as it was: the same part, its source and picture, its live view.
//
// A container part (UXPartKind.partChildren: a tab view, say) arranges other parts.  They stay blocks
// of the document, after it, so it still reads in turn; here they take no room in the flow: their
// views go into the container's view, which places them (partPlaceChildren).  The keyboard goes
// through: a part on a tab not shown has its tab shown first (partRevealChild), and the part the
// user is in is the part, not its container.  movePartIntoContainer and movePartOutOfContainer are
// the document's own changes, with undo.
#import "UXParts.xc"
#import "UXTextView.xc"
#import "UXPng.xc"
#import "UXJpeg.xc"
#import "UXApplication.xc" // the window a block's keyboard focus goes to
#import "UndoManager.xc"
#import "UXPasteboard.xc"
#import "UXFind.xc"
#import "UXScrollView.xc"

#define UX_DOC_HEIGHT_MOST 10000000 // a document's height: an end far past any real one (a size a message gives
                                    // can be anything)
#define UX_DOC_GAP 8 // between blocks

// What a document view tells its app: the document changed (typing, a part edited), or its height did.
protocol UXDocViewDelegate
    {
    optional void docDidChange(UXDocView* v);
    // A part's view said its content changed (UXDocView.partDidChange): docDidChange follows.
    optional void docPartDidChange(UXDocView* v, UXDocPart* p);
    optional void docHeightDidChange(UXDocView* v, i32 height);
    // The line under a part this app has a kind for but cannot read (a newer major version): shown as
    // its picture, with these words under it; without it, "Made with a newer version".
    optional u8* docUnreadablePartNote(UXDocView* v, UXDocPart* p);
    // The part the user is in changed: block is the part's block, selected (a ring round it) or
    // with the keyboard in its view (Control-Tab, or a click into a sheet's grid), or -1 when the
    // user went to text or the document itself.  Told once per change.  The keyboard leaving the
    // document altogether (a field beside it) leaves the part the user was last in as it is.
    optional void docSelectionDidChange(UXDocView* v, i32 block);
    // Dropping on the document (a row dragged out of one of the app's tables, files from the Finder or
    // Explorer).  docCanAcceptDrop is asked, while the drag is over the document, with what the drag
    // offers: the operation the app would do (UX_DRAG_COPY, UX_DRAG_MOVE, UX_DRAG_LINK), or
    // UX_DRAG_NONE to refuse it.  While it would take it, a caret line shows where the drop would land.
    // docPerformDrop gets the data, every type the drag offers, and where it was let go: the text block
    // and the byte offset in it.  The app inserts what it wants there (moveCaretTo, then
    // insertPartAtCaretWithSource or the text view's own calls); true if it took the drop.  Each
    // dropped file is a drop of its own, with its file:// URL as UX_DRAG_TYPE_FILE_URL.
    optional i32 docCanAcceptDrop(UXDocView* v, Array<String>* types);
    optional bool docPerformDrop(UXDocView* v, UXPasteboard* pb, i32 block, i32 caret);
    }

#define UX_DOC_NOTE_H 20 // the line under a part shown as its picture because it cannot be read

// A picture, drawn to fit its box keeping its aspect (an image block, or a part shown as its picture).
class UXDocPicture : UXView
    {
    UXImage* image;
    u8* note; // a line under the picture (a part this app cannot read), or 0
    void drawRect(UXGraphics* g, UXRect d)
        {
        if (image == (UXImage*)0 || image.w <= (i32)0 || image.h <= (i32)0)
            {
            g.fillRectRGB(self.bounds(), (i32)238, (i32)238, (i32)238);
            return;
            }
        UXRect b = self.bounds();
        if (note != (u8*)0)
            {
            g.drawTextRGBA(note, b.x, (i32)((i32)b.y + (i32)b.h - (i32)UX_DOC_NOTE_H + (i32)4), (i32)110, (i32)110, (i32)110, (i32)255, (i32)12);
            b = UXGeom.make(b.x, b.y, b.w, (i32)((i32)b.h - (i32)UX_DOC_NOTE_H));
            }
        i32 w = (i32)b.w;
        i32 h = image.h * w / image.w;
        if (h > (i32)b.h)
            {
            h = (i32)b.h;
            w = image.w * h / image.h;
            }
        g.drawPixels((u8*)image.px, image.w, image.h, (i32)UXPIX_ARGB32, UXGeom.make((i32)0, (i32)0, (i32)image.w, (i32)image.h),
                     UXGeom.make(b.x, b.y, (i32)w, (i32)h), (i32)255);
        }
    static UXImage* decode(Data* d, String* type)
        {
        if (d == (Data*)0 || d.length() < (u32)8)
            {
            return (UXImage*)0;
            }
        u8* b = d.bytes();
        if (b[0] == (u8)$FF && b[1] == (u8)$D8) // JPEG's start of image
            {
            return UXJpeg.decode(b, (i32)d.length());
            }
        return UXPng.decode(b, (i32)d.length());
        }
    }

// The document as it was before one of its own changes: its blocks and their views, and each text
// block's text then (an undo step of the document's history).
class UXDocState : Object
    {
    Array* blocks;
    Array* views;
    Array* texts; // per block: its text, or an empty one for a part
    Array* parts; // per block: its part's source and live view then (UXDocPartState)
    i32 focus;
    i32 caret;
    }
// A part's source and live view as they were (a container's change its source and makes a new view).
class UXDocPartState : Object
    {
    Data* source;
    UXView* view;
    }

class UXDocView : UXView<UXTextViewDelegate, UXFindable>
    {
    UXDoc* document;
    UXFindState* docFind;      // a find across the blocks (UXFindable): one range per match, in order
    Array<Number>* findBlock;  // ...the block each match is in
    Array<Number>* findInBlock; // ...its index among that block's matches
    bool editing;
    bool spelling;                 // its text blocks check spelling as the user types (setSpellChecking)
    bool grammar;                  // ...and grammar (setGrammarChecking)
    Array<UXView>* blockViews;     // one per block, in order
    weak : UXDocViewDelegate* delegate;
    // Given to each of its text views (UXTextView.formatObserver): a format bar following whichever
    // block the user is in (UXFormatBar.setDocument).
    callback textObserver void(UXTextView* tv);
    i32 laidHeight;
    bool cutShort;        // more than fits: the document ends at docEnd(), and the rest isn't shown
    Array<UXView>* past;  // the views hidden for that, shown again when there is room
    i32 laying;     // layouts under way: a part that asks for a height as it is placed starts one inside another
    bool layAgain;  // the one under way passed over a view, or another ran inside it
    bool owed;      // the last one did: the next text block to become native lays out again
    i32 laidWidth;
    u32 focusText;     // the text block the user was last in (the caret's), for inserting at the caret
    i32 selectedPart;  // the block whose part is selected (a ring round it), or -1
    i32 focusedPart;   // the block whose part's view has the keyboard (Control-Tab into it), or -1
    i32 toldPart;      // the part block docSelectionDidChange last gave, or -1
    UndoManager* history; // being edited: the one undo history of its text and its own changes
    // A selection across blocks (Shift with an arrow at a text block's edge, or selectAll): from the
    // anchor to the head, each a block and an offset in it (in a text block, a byte offset; in a part,
    // 0 before it and 1 after it).  While it is on, the document has the keyboard.
    bool spanning;
    i32 anchorBlock;
    i32 anchorOff;
    i32 headBlock;
    i32 headOff;
    bool dropShown;  // a drop's caret line is up
    i32 dropLineX;   // ...where, in the document's coordinates (drawn where the platform has no line)
    i32 dropLineY;
    i32 dropLineH;
    bool dropDrawn;  // the document draws it itself (the driver has no windowLine)
    void init(void)
        {
        dropShown = false;
        dropDrawn = false;
        super.init();
        blockViews = new Array();
        docFind = new UXFindState();
        findBlock = new Array();
        findInBlock = new Array();
        laidHeight = (i32)0;
        laidWidth = (i32)0;
        selectedPart = (i32)-1;
        focusedPart = (i32)-1;
        toldPart = (i32)-1;
        spelling = true;
        grammar = false;
        }

    // Show doc: the reader (editable false) or compose (true).  The views are made now; the layout
    // follows at the view's width.
    void setDoc(UXDoc* doc, bool editable)
        {
        self.detachViews();
        blockViews = new Array();
        document = doc;
        editing = editable;
        selectedPart = (i32)-1;
        focusedPart = (i32)-1;
        spanning = false;
        self.selectionMoved();
        history = editable ? new UndoManager() : (UndoManager*)0;
        if (doc == (UXDoc*)0)
            {
            self.relayout();
            return;
            }
        if (editable)
            {
            self.ensureTextEnds(false); // the views follow, all of them
            }
        doc.makeViews(editable);
        focusText = (u32)0;
        for (u32 i = (u32)0; i < doc.count(); i = i + (u32)1)
            {
            self.addBlockView(doc.blockAt(i), (u32)blockViews.count());
            }
        self.relayout();
        }
    // ---- spelling and grammar ----------------------------------------------------------------------
    // Its text blocks check spelling as the user types (UXTextView.setSpellChecking), now and as blocks
    // come; parts are not checked.  On by default; shown only while it is edited (a text block that is
    // read checks nothing).
    void setSpellChecking(bool on)
        {
        spelling = on;
        for (u32 i = (u32)0; i < blockViews.count(); i = i + (u32)1)
            {
            UXTextView* tv = (UXTextView* ?)blockViews.get(i);
            if (tv != (UXTextView*)0)
                {
                tv.setSpellChecking(on);
                }
            }
        }
    bool isSpellChecking(void)
        {
        return spelling;
        }
    // ...and grammar, where the platform checks it; off by default.
    void setGrammarChecking(bool on)
        {
        grammar = on;
        for (u32 i = (u32)0; i < blockViews.count(); i = i + (u32)1)
            {
            UXTextView* tv = (UXTextView* ?)blockViews.get(i);
            if (tv != (UXTextView*)0)
                {
                tv.setGrammarChecking(on);
                }
            }
        }
    bool isGrammarChecking(void)
        {
        return grammar;
        }
    // Check Document Now across its text blocks: the count of misspellings marked, or -1 where the
    // platform cannot check on request.
    i32 checkSpellingNow(void)
        {
        i32 total = (i32)-1;
        for (u32 i = (u32)0; i < blockViews.count(); i = i + (u32)1)
            {
            UXTextView* tv = (UXTextView* ?)blockViews.get(i);
            if (tv != (UXTextView*)0)
                {
                i32 n = tv.checkSpellingNow();
                if (n >= (i32)0)
                    {
                    total = (total < (i32)0 ? (i32)0 : total) + n;
                    }
                }
            }
        return total;
        }
    // The platform's spelling panel, for the text block the user is in (or the first): true if it opened.
    bool showSpellingPanel(void)
        {
        UXTextView* tv = self.spellBlock();
        return tv != (UXTextView*)0 && tv.showSpellingPanel();
        }
    // The next misspelling, from the block the user is in on through the blocks after it: true if one was
    // selected (where the platform finds them on request).
    bool selectNextMisspelling(void)
        {
        u32 from = focusText < blockViews.count() ? focusText : (u32)0;
        for (u32 i = from; i < blockViews.count(); i = i + (u32)1)
            {
            UXTextView* tv = (UXTextView* ?)blockViews.get(i);
            if (tv != (UXTextView*)0 && tv.selectNextMisspelling())
                {
                focusText = i;
                return true;
                }
            }
        return false;
        }
    UXTextView* spellBlock(void)
        {
        UXTextView* tv = focusText < blockViews.count() ? (UXTextView* ?)blockViews.get(focusText) : (UXTextView*)0;
        for (u32 i = (u32)0; tv == (UXTextView*)0 && i < blockViews.count(); i = i + (u32)1)
            {
            tv = (UXTextView* ?)blockViews.get(i);
            }
        return tv;
        }
    // Its text views, now and to come, tell o of their changes and selections.
    void setTextObserver(callback o void(UXTextView* tv))
        {
        textObserver = o;
        for (u32 i = (u32)0; i < blockViews.count(); i = i + (u32)1)
            {
            UXTextView* tv = (UXTextView* ?)blockViews.get(i);
            if (tv != (UXTextView*)0)
                {
                tv.formatObserver = o;
                }
            }
        }
    void addBlockView(UXDocBlock* b, u32 at)
        {
        UXView* v = (UXView*)0;
        UXRect f = UXGeom.make((i32)0, (i32)0, (i32)(laidWidth > (i32)0 ? laidWidth : (i32)self.frame().w), (i32)40);
        if (b.kind == (i32)UX_DOC_TEXT)
            {
            UXTextView* tv = new UXTextView();
            tv.setEmbedded(true); // the document scrolls; the block has no border or scroller of its own
            tv.setAttributedText(b.text);
            tv.setEditable(editing);
            tv.setSpellChecking(spelling);
            tv.setGrammarChecking(grammar);
            tv.delegate = (UXTextViewDelegate*)self;
            tv.formatObserver = textObserver;
            if (history != (UndoManager*)0)
                {
                tv.setUndoManager(history); // its typing goes in the document's one history
                }
            v = tv;
            }
        else if (b.kind == (i32)UX_DOC_PART && b.part.view != (UXView*)0)
            {
            v = b.part.view;
            }
        else
            {
            UXDocPicture* pic = new UXDocPicture();
            pic.image = UXDocPicture.decode(b.kind == (i32)UX_DOC_PART ? b.part.preview : b.part.source, b.part.type);
            if (b.kind == (i32)UX_DOC_PART && b.part.kind() != (UXPartKind*)0 && !b.part.readable())
                {
                pic.note = self.unreadableNote(b.part); // a kind here, but not for this version
                }
            v = pic;
            }
        if (at >= blockViews.count())
            {
            blockViews.add(v);
            }
        else
            {
            blockViews.insert(at, v);
            }
        self.addSubview(v, f);
        }
    u8* unreadableNote(UXDocPart* p)
        {
        if (delegate != (UXDocViewDelegate*)0)
            {
            callback f u8*(UXDocView* v, UXDocPart* part) = &delegate.docUnreadablePartNote;
            if (f)
                {
                u8* w = f(self, p);
                if (w != (u8*)0)
                    {
                    return w;
                    }
                }
            }
        return (u8*)"Made with a newer version";
        }
    // The document, its text blocks as their views hold them now.
    UXDoc* doc(void)
        {
        if (document == (UXDoc*)0)
            {
            return (UXDoc*)0;
            }
        for (u32 i = (u32)0; i < document.count() && i < blockViews.count(); i = i + (u32)1)
            {
            UXDocBlock* b = document.blockAt(i);
            if (b.kind == (i32)UX_DOC_TEXT)
                {
                b.text = ((UXTextView*)blockViews.get(i)).attributedText();
                }
            }
        return document;
        }
    UXView* viewOfBlock(u32 i)
        {
        return i < blockViews.count() ? (UXView*)blockViews.get(i) : (UXView*)0;
        }

    // ---- layout ----------------------------------------------------------------------------------
    // A new width lays the blocks out again at once, in the pass that resized the view (a window
    // resize, a split dragged), so no frame shows them at the old width.
    void setFrame(UXRect f)
        {
        bool wider = (i32)f.w != (i32)self.frame().w;
        super.setFrame(f);
        if (wider && document != (UXDoc*)0 && (i32)f.w > (i32)0 && (i32)f.w != laidWidth)
            {
            self.relayout();
            }
        }
    // The blocks one under another at the view's width: a text block as tall as its text, a part in its
    // box (narrowed to the width, its height kept in proportion), an image to fit the width.  The view
    // then takes the height they add up to.  The parts a container holds (UXPartKind.partChildren) are
    // no part of that flow: their views go into the container's view, which places them.
    void relayout(void)
        {
        i32 w = (i32)self.frame().w;
        laidWidth = w;
        UXDoc* asked = document;
        if (asked != (UXDoc*)0)
            {
            asked.holdStart();
            }
        layAgain = laying > (i32)0;
        laying = laying + (i32)1;
        for (u32 i = (u32)0; past != (Array<UXView>*)0 && i < past.count(); i = i + (u32)1)
            {
            past.get(i).setHidden(false);
            }
        past = new Array();
        bool ended = false; // a block had no room: nothing is placed after it
        i32 y = (i32)0;
        i32 end = self.docEnd();
        for (u32 i = (u32)0; document != (UXDoc*)0 && i < blockViews.count(); i = i + (u32)1)
            {
            if (document.containerOf(i) >= (i32)0)
                {
                continue; // its container places it
                }
            UXDocBlock* b = document.blockAt(i);
            UXView* v = (UXView*)blockViews.get(i);
            UXRect sz = self.sizeOf(i, w, y);
            if (v.superview == (UXView*)0)
                {
                // not under a view yet: being added right now (its attachTo is what made this layout
                // run), or not added at all.  Adding it here would give it a second node while the first
                // addSubview still holds the old one, and link a node in twice; the next layout places it.
                layAgain = true;
                y = ended ? y : y + (i32)sz.h + (i32)UX_DOC_GAP;
                ended = ended || y > end;
                continue;
                }
            if (v.superview != (UXView*)self)
                {
                v.removeFromSuperview(); // out of a container it was in
                self.addSubview(v, UXGeom.make((i32)0, (i32)UXGeom.coord((i64)y), sz.w, sz.h));
                v.setHidden(false); // a tab container may have hidden it; the flow shows every block
                }
            // A document has an end (docEnd), so a size a message gives cannot make it endless.
            // A text block is cut there; anything else is left out whole, as is everything after it.
            i32 left = ended ? (i32)0 : end - y;
            if ((i32)sz.h > left && b.kind == (i32)UX_DOC_TEXT && left >= (i32)20)
                {
                ended = true;
                sz.h = (i32)left;
                }
            else if ((i32)sz.h > left)
                {
                ended = true;
                self.leaveOut(v, y, w);
                continue;
                }
            v.setFrame(UXGeom.make((i32)0, (i32)y, sz.w, sz.h));
            if (v.owner != (UXViewTree*)0)
                {
                v.owner.setClipsOf(v.index, true); // what is in a block stays inside it, as its drawing does
                }
            i32 bh = (i32)sz.h;
            if (b.kind == (i32)UX_DOC_PART && b.part.view == v && document.isContainer(i))
                {
                i32 ch = self.placeChildren(i, v, w);
                if (ch > (i32)0 && ch != bh)
                    {
                    bh = ch;
                    if (bh > left)
                        {
                        ended = true;
                        self.leaveOut(v, y, w);
                        continue;
                        }
                    v.setFrame(UXGeom.make((i32)0, (i32)y, sz.w, (i32)bh));
                    self.placeChildren(i, v, w); // at its own height now
                    }
                }
            y = y + bh + (i32)UX_DOC_GAP;
            }
        if (asked != (UXDoc*)0)
            {
            asked.holdEnd();
            }
        laying = laying - (i32)1;
        if (laying > (i32)0)
            {
            layAgain = true; // the one this ran in goes on with what it measured before
            }
        owed = layAgain;
        if (y > (i32)0)
            {
            y = y - (i32)UX_DOC_GAP;
            }
        y = y > end ? end : y;
        if (y != laidHeight || ended != cutShort)
            {
            cutShort = ended;
            laidHeight = y;
            UXRect f = self.frame();
            self.setFrame(UXGeom.make(f.x, f.y, f.w, (i32)y));
            if (delegate != (UXDocViewDelegate*)0)
                {
                callback hf void(UXDocView* v, i32 height) = &delegate.docHeightDidChange;
                if (hf)
                    {
                    hf(self, y);
                    }
                }
            }
        self.setNeedsDisplay();
        }
    // Where a document ends: UX_DOC_HEIGHT_MOST, or below the backend's own limit where it has one
    // (GEM's 16-bit OBJECT: 32,000), with room for what stands over and under it.
    i32 docEnd(void)
        {
        i32 end = (i32)UX_DOC_HEIGHT_MOST;
        if (gDriver != (UXViewDriver*)0)
            {
            callback f i32(void) = &gDriver.coordinateLimit;
            if (f)
                {
                i32 lim = f() - (i32)767;
                if (lim > (i32)0 && lim < end)
                    {
                    end = lim;
                    }
                }
            }
        return end;
        }
    // A block past the document's end: not shown, and no higher than nothing, at its end.
    void leaveOut(UXView* v, i32 y, i32 w)
        {
        y = y > self.docEnd() ? self.docEnd() : y;
        v.setFrame(UXGeom.make((i32)0, (i32)y, (i32)w, (i32)0));
        if (!v.isHidden())
            {
            v.setHidden(true);
            past.add(v);
            }
        }
    // The container at block c (its live view cv) places the parts it holds: their views moved into
    // cv, each sized as it would be in the flow at width w, then handed to the kind.  Its height back
    // (0: as its kind's partHeight says).
    i32 placeChildren(u32 c, UXView* cv, i32 w)
        {
        Array<Number>* kids = document.childBlocks(c);
        Array<UXView>* views = new Array();
        for (u32 n = (u32)0; kids != (Array<Number>*)0 && n < kids.count(); n = n + (u32)1)
            {
            u32 k = (u32)kids.get(n).asI32();
            UXView* kv = (UXView*)blockViews.get(k);
            UXRect ks = self.sizeOf(k, w, (i32)0);
            UXRect at = UXGeom.make((i32)0, (i32)0, ks.w, ks.h);
            if (kv.superview == (UXView*)0)
                {
                continue; // being added right now, as in relayout: the next layout moves it in
                }
            if (kv.superview != cv)
                {
                kv.removeFromSuperview();
                cv.addSubview(kv, at);
                }
            kv.setFrame(at);
            views.add(kv);
            }
        UXPartKind* pk = document.blockAt(c).part.kind();
        callback pl i32(UXView* container, Array<UXView>* children, i32 width) = &pk.partPlaceChildren;
        return pl ? pl(cv, views, w) : (i32)0;
        }
    // Block i's size at width w, as the flow lays it (y: where it would stand, for a text view's
    // measuring frame): a text block as tall as its text, a live part as it asked or its kind says,
    // a picture to fit.  Its heights come from the message, so they are worked out in 64 bits; one
    // that is higher than a document may be is a point higher than that, whatever it says.
    UXRect sizeOf(u32 i, i32 w, i32 y)
        {
        UXDocBlock* b = document.blockAt(i);
        UXView* v = (UXView*)blockViews.get(i);
        i32 bw = w;
        i32 bh = (i32)40;
        if (b.kind == (i32)UX_DOC_TEXT)
            {
            UXTextView* tv = (UXTextView*)v;
            if ((i32)tv.frame().w != w)
                {
                tv.setFrame(UXGeom.make((i32)0, (i32)y, (i32)w, tv.frame().h)); // its width first, then measure
                }
            bh = tv.contentHeight();
            bh = bh < (i32)20 ? (i32)20 : bh;
            }
        else if (b.kind == (i32)UX_DOC_PART && b.part.view != (UXView*)0 && v == b.part.view)
            {
            // a live view: the document's width (a received part's box is its picture's, often cropped
            // smaller than the view wants), as tall as it asked to be, else as its kind says at that
            // width, else its box's shape at that width
            bw = w;
            bh = b.part.width > (i32)0 ? (i32)UXGeom.coord((i64)b.part.height * (i64)w / (i64)b.part.width) : w * (i32)2 / (i32)3;
            UXPartKind* lk = b.part.kind();
            if (b.part.heightAsked)
                {
                bh = b.part.height;
                }
            else if (lk != (UXPartKind*)0)
                {
                callback lph i32(Data* src, i32 width) = &lk.partHeight;
                if (lph)
                    {
                    bh = lph(b.part.source, w);
                    }
                }
            }
        else
            {
            i32 pw = b.part.width > (i32)0 ? b.part.width : w;
            i32 ph = b.part.height;
            if (ph <= (i32)0)
                {
                UXDocPicture* pic = (UXDocPicture* ?)v;
                ph = pic != (UXDocPicture*)0 && pic.image != (UXImage*)0 && pic.image.w > (i32)0 ? (i32)UXGeom.coord((i64)pic.image.h * (i64)pw / (i64)pic.image.w) : pw * (i32)2 / (i32)3;
                }
            if (pw > w)
                {
                ph = (i32)UXGeom.coord((i64)ph * (i64)w / (i64)pw);
                pw = w;
                }
            bw = pw;
            bh = ph;
            UXDocPicture* np = (UXDocPicture* ?)v;
            if (np != (UXDocPicture*)0 && np.note != (u8*)0)
                {
                bh = bh + (i32)UX_DOC_NOTE_H;
                }
            }
        return UXGeom.make((i32)0, (i32)0, UXGeom.coord((i64)bw), UXGeom.coord((i64)bh));
        }
    i32 contentHeight(void)
        {
        return laidHeight;
        }

    // ---- a part's own height ----------------------------------------------------------------------
    // A part's view wants another height (a sheet that gained a chart): its box takes it and the
    // document lays out again.  The view need not know its document: it calls this with itself, and
    // the document it stands in is found from its superviews.  false when the view is no part of one.
    // A part's view, from anywhere inside it: its content changed (a cell edited, a molecule turned), so
    // the document is not what was saved.  The delegate hears docPartDidChange then docDidChange, as for
    // an edit to the text.  False when the view is in no document.
    static bool partDidChange(UXView* partView)
        {
        UXView* up = partView != (UXView*)0 ? partView.superview : (UXView*)0;
        while (up != (UXView*)0)
            {
            UXDocView* dv = (UXDocView* ?)up;
            if (dv != (UXDocView*)0)
                {
                return dv.partChanged(partView);
                }
            up = up.superview;
            }
        return false;
        }
    bool partChanged(UXView* v)
        {
        if (document == (UXDoc*)0)
            {
            return false;
            }
        for (u32 i = (u32)0; i < document.count(); i = i + (u32)1)
            {
            UXDocBlock* b = document.blockAt(i);
            if (b.kind == (i32)UX_DOC_PART && b.part.view == v)
                {
                if (delegate != (UXDocViewDelegate*)0)
                    {
                    callback f void(UXDocView* d, UXDocPart* p) = &delegate.docPartDidChange;
                    if (f)
                        {
                        f(self, b.part);
                        }
                    }
                self.fireChange();
                return true;
                }
            }
        return false;
        }
    static bool partWantsHeight(UXView* partView, i32 height)
        {
        UXView* up = partView != (UXView*)0 ? partView.superview : (UXView*)0;
        while (up != (UXView*)0)
            {
            UXDocView* dv = (UXDocView* ?)up;
            if (dv != (UXDocView*)0)
                {
                return dv.setPartHeight(partView, height);
                }
            up = up.superview;
            }
        return false;
        }
    // The part whose view is v takes height h, and the document lays out again.
    bool setPartHeight(UXView* v, i32 h)
        {
        if (document == (UXDoc*)0 || h <= (i32)0)
            {
            return false;
            }
        for (u32 i = (u32)0; i < document.count(); i = i + (u32)1)
            {
            UXDocBlock* b = document.blockAt(i);
            if (b.kind == (i32)UX_DOC_PART && b.part.view == v)
                {
                b.part.heightAsked = true;
                if (b.part.height != h)
                    {
                    b.part.height = h;
                    self.relayout();
                    self.fireChange();
                    }
                return true;
                }
            }
        return false;
        }

    // ---- undo ------------------------------------------------------------------------------------
    // The latest change taken back (typing in a text block, or one of the document's own), and put back.
    void undo(void)
        {
        if (history != (UndoManager*)0 && history.canUndo())
            {
            self.endTypingRuns();
            history.undo();
            }
        }
    void redo(void)
        {
        if (history != (UndoManager*)0 && history.canRedo())
            {
            self.endTypingRuns();
            history.redo();
            }
        }
    bool canUndo(void)
        {
        return history != (UndoManager*)0 && history.canUndo();
        }
    bool canRedo(void)
        {
        return history != (UndoManager*)0 && history.canRedo();
        }
    void endTypingRuns(void)
        {
        for (u32 i = (u32)0; document != (UXDoc*)0 && i < blockViews.count() && i < document.count(); i = i + (u32)1)
            {
            if (document.blockAt(i).kind == (i32)UX_DOC_TEXT)
                {
                ((UXTextView*)blockViews.get(i)).endTypingRun();
                }
            }
        }
    UXDocState* capture(void)
        {
        self.doc();
        UXDocState* s = new UXDocState();
        s.blocks = new Array();
        s.views = new Array();
        s.texts = new Array();
        s.parts = new Array();
        for (u32 i = (u32)0; i < document.count(); i = i + (u32)1)
            {
            UXDocBlock* b = document.blockAt(i);
            s.blocks.add(b);
            s.views.add(blockViews.get(i));
            s.texts.add(b.kind == (i32)UX_DOC_TEXT ? (Object*)b.text.copy() : (Object*)AttributedString.withString(String.withCString((u8*)"")));
            UXDocPartState* ps = new UXDocPartState();
            if (b.kind == (i32)UX_DOC_PART)
                {
                ps.source = b.part.source;
                ps.view = b.part.view;
                }
            s.parts.add(ps);
            }
        s.focus = (i32)focusText;
        s.caret = (i32)0;
        if (focusText < document.count() && document.blockAt(focusText).kind == (i32)UX_DOC_TEXT)
            {
            s.caret = ((UXTextView*)blockViews.get(focusText)).selectedRange().loc;
            }
        return s;
        }
    // Before one of the document's own changes: the document as it is, to record once the change is made.
    UXDocState* beginChange(void)
        {
        self.endTypingRuns();
        return history != (UndoManager*)0 ? self.capture() : (UXDocState*)0;
        }
    void endChange(UXDocState* before)
        {
        if (history != (UndoManager*)0 && before != (UXDocState*)0)
            {
            history.registerUndo(&self.restoreState, (Object*)before);
            }
        }
    // An undo (or redo) step of the document's own: back to the state it recorded, the state now
    // recorded for the step back.  The blocks' views are the same views, so the typing steps recorded
    // in them still find them.
    void restoreState(Object* arg)
        {
        UXDocState* s = (UXDocState* ?)arg;
        if (s == (UXDocState*)0 || history == (UndoManager*)0)
            {
            return;
            }
        history.registerUndo(&self.restoreState, (Object*)self.capture());
        self.detachViews();
        document.blocks = new Array();
        blockViews = new Array();
        i32 w = laidWidth > (i32)0 ? laidWidth : (i32)self.frame().w;
        for (u32 i = (u32)0; i < s.blocks.count(); i = i + (u32)1)
            {
            UXDocBlock* b = (UXDocBlock*)s.blocks.get(i);
            UXView* v = (UXView*)s.views.get(i);
            document.blocks.add(b);
            blockViews.add(v);
            if (b.kind == (i32)UX_DOC_TEXT)
                {
                b.text = ((AttributedString*)s.texts.get(i)).copy();
                ((UXTextView*)v).setAttributedText(b.text); // the shared history is not cleared
                }
            else if (b.kind == (i32)UX_DOC_PART && s.parts != (Array*)0 && i < s.parts.count())
                {
                UXDocPartState* ps = (UXDocPartState*)s.parts.get(i);
                b.part.source = ps.source; // a container's children as they were
                b.part.view = ps.view;
                }
            self.addSubview(v, UXGeom.make((i32)0, (i32)0, (i32)w, (i32)40));
            }
        selectedPart = (i32)-1;
        focusedPart = (i32)-1;
        self.selectionMoved();
        self.relayout();
        if (s.focus >= (i32)0 && s.focus < (i32)document.count() && document.blockAt((u32)s.focus).kind == (i32)UX_DOC_TEXT)
            {
            self.goTo(s.focus, true);
            ((UXTextView*)blockViews.get((u32)s.focus)).setSelectedRange(Range.make(s.caret, (i32)0));
            }
        self.fireChange();
        }

    // ---- editing ---------------------------------------------------------------------------------
    // A text block changed: it may have grown or shrunk, and the app hears the document changed.
    void textDidChange(UXTextView* tv)
        {
        self.noteFocus(tv);
        self.relayout();
        self.fireChange();
        }
    void selectionDidChange(UXTextView* tv)
        {
        self.noteFocus(tv);
        // the user clicked into a text block's native view while in a part: the platform moved its
        // focus without the window's knowing, so the window is told, and the part is left.  Only when
        // the view has the platform's focus: a late report of a selection it had before is not a move.
        if (tv.userSelecting && !spanning && self.currentPart() >= (i32)0 && tv.hasPlatformFocus() == (i32)1)
            {
            UXWindow* w = self.window();
            if (w != (UXWindow*)0)
                {
                w.platformFocused((UXView*)tv);
                }
            self.keyboardMovedWithin((UXResponder*)tv); // (a no-op when the window has told it)
            }
        }
    // A text block's native view was made: lay out again with the platform's measure of its text.
    void textViewDidBecomeNative(UXTextView* tv)
        {
        // ... once, when no text block after it is still to come: a document of n blocks was laid out
        // n times, with every block of it each time.  And only if its height differs, or the last
        // layout left something undone.
        i32 i = document != (UXDoc*)0 && laidWidth == (i32)self.frame().w && tv.superview == (UXView*)self ? self.indexOfView((UXView*)tv) : (i32)-1;
        if (i >= (i32)0 && (u32)i < document.count() && document.blockAt((u32)i).kind == (i32)UX_DOC_TEXT)
            {
            if (tv.isHidden())
                {
                return; // past the document's end: measured again if there is room for it
                }
            if (!owed)
                {
                owed = (i32)self.sizeOf((u32)i, laidWidth, (i32)tv.frame().y).h != (i32)tv.frame().h;
                }
            if (!owed)
                {
                return;
                }
            for (u32 k = (u32)i + (u32)1; k < blockViews.count(); k = k + (u32)1)
                {
                UXTextView* later = (UXTextView* ?)blockViews.get(k);
                if (later != (UXTextView*)0 && !later.isNative() && !later.isHidden())
                    {
                    return; // that one lays out for both
                    }
                }
            }
        self.relayout();
        }
    // A text block's caret tried to leave it: on to the block before (up, left, Backspace) or after it
    // (down, right, Delete).  false at the document's first or last block, where the text view stays.
    bool textViewEdge(UXTextView* tv, i32 edge)
        {
        if (!editing && edge >= (i32)UX_TV_EDGE_BACKSPACE)
            {
            return false;
            }
        i32 i = self.indexOfView((UXView*)tv);
        if (i < (i32)0)
            {
            return false;
            }
        if (edge == (i32)UX_TV_EDGE_NEXT_PART || edge == (i32)UX_TV_EDGE_PREVIOUS_PART)
            {
            bool backward = edge == (i32)UX_TV_EDGE_PREVIOUS_PART;
            for (i32 k = backward ? i - (i32)1 : i + (i32)1; k >= (i32)0 && k < (i32)document.count(); k = backward ? k - (i32)1 : k + (i32)1)
                {
                if (document.blockAt((u32)k).kind != (i32)UX_DOC_TEXT)
                    {
                    return self.enterPart(k);
                    }
                }
            return false; // no part that way: the window moves on as it would
            }
        if (edge >= (i32)UX_TV_EDGE_EXTEND_UP && edge <= (i32)UX_TV_EDGE_EXTEND_RIGHT)
            {
            bool backward = edge == (i32)UX_TV_EDGE_EXTEND_UP || edge == (i32)UX_TV_EDGE_EXTEND_LEFT;
            return self.extendFrom(i, tv, backward);
            }
        bool back = edge == (i32)UX_TV_EDGE_UP || edge == (i32)UX_TV_EDGE_LEFT || edge == (i32)UX_TV_EDGE_BACKSPACE;
        return self.goTo(back ? i - (i32)1 : i + (i32)1, back);
        }

    // ---- selection across blocks -----------------------------------------------------------------
    // A text block's selection reached its edge with Shift held: it goes on into the block beside it,
    // the anchor where the block's selection began, the head past the edge.  false at the document's end.
    bool extendFrom(i32 i, UXTextView* tv, bool backward)
        {
        i32 j = backward ? i - (i32)1 : i + (i32)1;
        if (document == (UXDoc*)0 || j < (i32)0 || j >= (i32)document.count())
            {
            return false;
            }
        Range* r = tv.selectedRange();
        anchorBlock = i;
        anchorOff = backward ? r.loc + r.len : r.loc;
        headBlock = j;
        headOff = backward ? self.endOf(j) : (i32)0;
        if (!backward && document.blockAt((u32)j).kind != (i32)UX_DOC_TEXT)
            {
            headOff = (i32)1; // past the part: it is in the selection
            }
        self.beginSpanning();
        return true;
        }
    // The whole document selected.
    void selectAll(void)
        {
        if (document == (UXDoc*)0 || document.count() == (u32)0)
            {
            return;
            }
        anchorBlock = (i32)0;
        anchorOff = (i32)0;
        headBlock = (i32)document.count() - (i32)1;
        headOff = self.endOf(headBlock);
        self.beginSpanning();
        }
    bool isSpanning(void)
        {
        return spanning;
        }
    void beginSpanning(void)
        {
        spanning = true;
        selectedPart = (i32)-1;
        focusedPart = (i32)-1;
        self.selectionMoved();
        self.takeKeyboard(); // the document has the keyboard while it spans
        self.showSpan();
        }
    // a block's end: a text block's length, 1 for a part (after it)
    i32 endOf(i32 k)
        {
        UXDocBlock* b = document.blockAt((u32)k);
        return b.kind == (i32)UX_DOC_TEXT ? b.text.length() : (i32)1;
        }
    // the span's two ends in document order
    void spanEnds(i32* sb, i32* so, i32* eb, i32* eo)
        {
        bool anchorFirst = anchorBlock < headBlock || (anchorBlock == headBlock && anchorOff <= headOff);
        sb[0] = anchorFirst ? anchorBlock : headBlock;
        so[0] = anchorFirst ? anchorOff : headOff;
        eb[0] = anchorFirst ? headBlock : anchorBlock;
        eo[0] = anchorFirst ? headOff : anchorOff;
        }
    // Whether block k's part is inside the span (drawn with its ring).
    bool spanHasPart(i32 k)
        {
        if (!spanning)
            {
            return false;
            }
        i32 sb = (i32)0;
        i32 so = (i32)0;
        i32 eb = (i32)0;
        i32 eo = (i32)0;
        self.spanEnds(&sb, &so, &eb, &eo);
        bool afterStart = k > sb || (k == sb && so == (i32)0);
        bool beforeEnd = k < eb || (k == eb && eo == (i32)1);
        return afterStart && beforeEnd;
        }
    // Each text block shows its share of the span selected; each part in it has its ring.
    void showSpan(void)
        {
        i32 sb = (i32)0;
        i32 so = (i32)0;
        i32 eb = (i32)0;
        i32 eo = (i32)0;
        self.spanEnds(&sb, &so, &eb, &eo);
        for (i32 k = sb; k <= eb && k < (i32)document.count(); k = k + (i32)1)
            {
            UXDocBlock* b = document.blockAt((u32)k);
            if (b.kind != (i32)UX_DOC_TEXT)
                {
                continue;
                }
            i32 a = k == sb ? so : (i32)0;
            i32 z = k == eb ? eo : b.text.length();
            ((UXTextView*)blockViews.get((u32)k)).setSelectedRange(Range.make(a, z > a ? z - a : (i32)0));
            }
        self.setNeedsDisplay();
        }
    // The head moved by one step (a character in text, a whole part), backward or forward.
    void moveHead(bool backward, bool byBlock)
        {
        UXDocBlock* b = document.blockAt((u32)headBlock);
        if (b.kind == (i32)UX_DOC_TEXT && !byBlock)
            {
            UXTextView* tv = (UXTextView*)blockViews.get((u32)headBlock);
            if (backward && headOff > (i32)0)
                {
                headOff = tv.prevChar(headOff);
                self.showSpan();
                return;
                }
            if (!backward && headOff < b.text.length())
                {
                headOff = tv.nextChar(headOff);
                self.showSpan();
                return;
                }
            }
        else if (b.kind != (i32)UX_DOC_TEXT && !byBlock)
            {
            if (backward && headOff == (i32)1)
                {
                headOff = (i32)0;
                self.showSpan();
                return;
                }
            if (!backward && headOff == (i32)0)
                {
                headOff = (i32)1;
                self.showSpan();
                return;
                }
            }
        i32 j = backward ? headBlock - (i32)1 : headBlock + (i32)1;
        if (j < (i32)0 || j >= (i32)document.count())
            {
            return;
            }
        headBlock = j;
        headOff = backward ? self.endOf(j) : (i32)0;
        self.showSpan();
        }
    // The span's text and parts as words (a part as its kind's words, its source when that is text,
    // else its name), for the clipboard.
    String* spanText(void)
        {
        i32 sb = (i32)0;
        i32 so = (i32)0;
        i32 eb = (i32)0;
        i32 eo = (i32)0;
        self.spanEnds(&sb, &so, &eb, &eo);
        UXDoc* slice = new UXDoc();
        for (i32 k = sb; k <= eb; k = k + (i32)1)
            {
            UXDocBlock* b = document.blockAt((u32)k);
            if (b.kind == (i32)UX_DOC_TEXT)
                {
                i32 a = k == sb ? so : (i32)0;
                i32 z = k == eb ? eo : b.text.length();
                slice.addText(b.text.substring(Range.make(a, z > a ? z - a : (i32)0)));
                }
            else if (self.spanHasPart(k))
                {
                slice.blocks.add(b);
                }
            }
        return slice.plainText();
        }
    // The span taken out: the text before it and after it join in one block, the blocks between go;
    // the caret at the join.  One undo step.
    void deleteSpan(void)
        {
        i32 sb = (i32)0;
        i32 so = (i32)0;
        i32 eb = (i32)0;
        i32 eo = (i32)0;
        self.spanEnds(&sb, &so, &eb, &eo);
        spanning = false;
        UXDocState* before = self.beginChange();
        self.doc();
        UXDocBlock* first = document.blockAt((u32)sb);
        UXDocBlock* last = document.blockAt((u32)eb);
        AttributedString* prefix = first.kind == (i32)UX_DOC_TEXT ? first.text.substring(Range.make((i32)0, so))
                                   : AttributedString.withString(String.withCString((u8*)""));
        AttributedString* suffix = last.kind == (i32)UX_DOC_TEXT ? last.text.substring(Range.make(eo, last.text.length() - eo))
                                   : AttributedString.withString(String.withCString((u8*)""));
        // a part at either end stays when the span stops before it (start after it, end before it)
        i32 from = sb;
        i32 to = eb;
        if (first.kind != (i32)UX_DOC_TEXT && so == (i32)1)
            {
            from = sb + (i32)1;
            }
        if (last.kind != (i32)UX_DOC_TEXT && eo == (i32)0)
            {
            to = eb - (i32)1;
            }
        for (i32 k = to; k >= from; k = k - (i32)1)
            {
            self.dropBlock((u32)k);
            }
        prefix.append(suffix);
        UXDocBlock* joined = new UXDocBlock();
        joined.kind = (i32)UX_DOC_TEXT;
        joined.text = prefix;
        document.blocks.insert((u32)from, joined);
        self.addBlockView(joined, (u32)from);
        i32 caretAt = first.kind == (i32)UX_DOC_TEXT ? so : (i32)0;
        // text either side of the new block joins it (a part that stayed keeps them apart)
        i32 at = from;
        if (at > (i32)0 && document.blockAt((u32)(at - (i32)1)).kind == (i32)UX_DOC_TEXT)
            {
            caretAt = caretAt + document.blockAt((u32)(at - (i32)1)).text.length() + (i32)1;
            at = at - (i32)1;
            }
        self.joinTexts();
        self.ensureTextEnds(true);
        self.endChange(before);
        self.relayout();
        self.goTo(at, false);
        ((UXTextView*)blockViews.get((u32)at)).setSelectedRange(Range.make(caretAt, (i32)0));
        self.fireChange();
        }
    // The span collapsed to its head (or its start or end), the keyboard back in the text there.
    void collapseSpan(bool toEnd)
        {
        i32 sb = (i32)0;
        i32 so = (i32)0;
        i32 eb = (i32)0;
        i32 eo = (i32)0;
        self.spanEnds(&sb, &so, &eb, &eo);
        spanning = false;
        i32 k = toEnd ? eb : sb;
        i32 off = toEnd ? eo : so;
        if (document.blockAt((u32)k).kind != (i32)UX_DOC_TEXT)
            {
            self.goTo(k, false); // a part at the end: selected
            self.setNeedsDisplay();
            return;
            }
        self.goTo(k, false);
        ((UXTextView*)blockViews.get((u32)k)).setSelectedRange(Range.make(off, (i32)0));
        self.setNeedsDisplay();
        }
    // The Edit menu while the document has the keyboard itself (a selection across blocks, or a part
    // selected): copy and cut the selection's text, paste over it, delete it, select everything.  A text
    // block with the keyboard keeps its own (its native copy and Select All).
    bool validateEditRole(u8* role)
        {
        if (spanning)
            {
            if (UXStr.same(role, (u8*)"copy") || UXStr.same(role, (u8*)"selectAll"))
                {
                return true;
                }
            return editing && (UXStr.same(role, (u8*)"cut") || UXStr.same(role, (u8*)"paste") || UXStr.same(role, (u8*)"delete"));
            }
        return selectedPart >= (i32)0 && UXStr.same(role, (u8*)"selectAll");
        }
    bool performEditRole(u8* role)
        {
        if (!self.validateEditRole(role))
            {
            return false;
            }
        if (UXStr.same(role, (u8*)"selectAll"))
            {
            self.selectAll();
            return true;
            }
        if (UXStr.same(role, (u8*)"copy") || UXStr.same(role, (u8*)"cut"))
            {
            UXPasteboard.general().writeText(self.spanText().cString());
            if (UXStr.same(role, (u8*)"cut"))
                {
                self.deleteSpan();
                }
            return true;
            }
        if (UXStr.same(role, (u8*)"paste"))
            {
            u8* t = UXPasteboard.general().text();
            self.deleteSpan();
            self.typeAtCaret(t);
            return true;
            }
        self.deleteSpan(); // delete
        return true;
        }
    // Keys while the selection spans blocks.
    void spanKey(UXEvent* e)
        {
        u16 k = e.key;
        u16 ascii = k & (u16)UX_KEY_ASCII;
        bool shift = ((u16)e.modifiers & (u16)UX_MOD_SHIFT) != (u16)0;
        bool cmd = ((u16)e.modifiers & gUXCommandModifier) != (u16)0;
        u16 letter = ascii >= (u16)1 && ascii <= (u16)26 ? ascii + (u16)96 : (ascii >= (u16)65 && ascii <= (u16)90 ? ascii + (u16)32 : ascii);
        if (cmd)
            {
            if (letter == (u16)99 || letter == (u16)120) // c, x
                {
                UXPasteboard.general().writeText(self.spanText().cString());
                if (letter == (u16)120 && editing)
                    {
                    self.deleteSpan();
                    }
                return;
                }
            if (letter == (u16)118 && editing) // v
                {
                u8* t = UXPasteboard.general().text();
                self.deleteSpan();
                self.typeAtCaret(t);
                return;
                }
            if (letter == (u16)97) // a
                {
                self.selectAll();
                return;
                }
            if (letter == (u16)122) // z
                {
                spanning = false;
                if (shift)
                    {
                    self.redo();
                    }
                else
                    {
                    self.undo();
                    }
                return;
                }
            return;
            }
        if (shift && (k == (u16)UX_KEY_LEFT || k == (u16)UX_KEY_RIGHT || k == (u16)UX_KEY_UP || k == (u16)UX_KEY_DOWN))
            {
            self.moveHead(k == (u16)UX_KEY_LEFT || k == (u16)UX_KEY_UP, k == (u16)UX_KEY_UP || k == (u16)UX_KEY_DOWN);
            return;
            }
        if (k == (u16)UX_KEY_LEFT || k == (u16)UX_KEY_UP || k == (u16)UX_KEY_ESCAPE)
            {
            self.collapseSpan(false);
            return;
            }
        if (k == (u16)UX_KEY_RIGHT || k == (u16)UX_KEY_DOWN)
            {
            self.collapseSpan(true);
            return;
            }
        if (!editing)
            {
            return;
            }
        if (k == (u16)UX_KEY_BACKSPACE || k == (u16)UX_KEY_DELETE || ascii == (u16)8 || ascii == (u16)127)
            {
            self.deleteSpan();
            return;
            }
        if (ascii >= (u16)32 && ascii < (u16)127 || ascii == (u16)13)
            {
            u8 one[2];
            one[0] = ascii == (u16)13 ? (u8)10 : (u8)ascii;
            one[1] = (u8)0;
            self.deleteSpan();
            self.typeAtCaret(&one[0]);
            }
        }
    // Text put in at the caret of the text block the keyboard is in.
    void typeAtCaret(u8* t)
        {
        if (t == (u8*)0 || t[0] == (u8)0)
            {
            return;
            }
        i32 k = self.caretBlock();
        if (k >= (i32)0)
            {
            ((UXTextView*)blockViews.get((u32)k)).insertText(String.withCString(t));
            }
        }
    i32 indexOfView(UXView* v)
        {
        for (u32 k = (u32)0; k < blockViews.count(); k = k + (u32)1)
            {
            if ((UXView*)blockViews.get(k) == v)
                {
                return (i32)k;
                }
            }
        return (i32)-1;
        }
    // The keyboard to block j: a text block takes it with the caret at its end (fromAfter: coming from
    // the block after it) or start; a part is selected.  false when there is no block j.
    bool goTo(i32 j, bool fromAfter)
        {
        if (document == (UXDoc*)0 || j < (i32)0 || j >= (i32)document.count())
            {
            return false;
            }
        UXDocBlock* b = document.blockAt((u32)j);
        if (b.kind == (i32)UX_DOC_TEXT)
            {
            self.selectPart((i32)-1);
            UXTextView* tv = (UXTextView*)blockViews.get((u32)j);
            UXWindow* w = self.window();
            if (w != (UXWindow*)0)
                {
                w.makeFirstResponder((UXResponder*)tv);
                }
            tv.focusAt(fromAfter);
            focusText = (u32)j;
            return true;
            }
        self.selectPart(j);
        self.takeKeyboard();
        return true;
        }
    // The document takes the keyboard (a part selected, a selection across blocks): the window's first
    // responder, and the platform's own focus with it.  Already first responder (the user went into a
    // text block, which moves only the platform's focus), it takes it again, so the platform's follows.
    void takeKeyboard(void)
        {
        UXWindow* w = self.window();
        if (w == (UXWindow*)0)
            {
            return;
            }
        if (w.firstResponder == (UXResponder*)self)
            {
            w.makeFirstResponder((UXResponder*)0);
            }
        w.makeFirstResponder((UXResponder*)self);
        }
    UXWindow* window(void)
        {
        if (owner == (UXViewTree*)0 || owner.winHandle == (i32)0 || gApp == (UXApplication*)0)
            {
            return (UXWindow*)0;
            }
        return gApp.windowWithHandle(owner.winHandle);
        }
    // The part at block j selected (a ring round it), or none (-1).
    void selectPart(i32 j)
        {
        self.revealBlock(j);
        if (selectedPart != j)
            {
            selectedPart = j;
            self.setNeedsDisplay();
            if (j >= (i32)0)
                {
                focusedPart = (i32)-1;
                self.announcePart(j); // a screen reader would otherwise land on it in silence
                }
            }
        self.selectionMoved();
        }
    // ---- finding (UXFindable) ----------------------------------------------------------------
    // A find runs over the blocks in order: each text block's own find (its matches highlighted in
    // it), and each part whose kind finds (UXPartKind.partFind).  The current match is selected in its
    // block, its block revealed if a container holds it, and the scroll view the document is in
    // scrolled to it.
    i32 find(u8* text, bool forward, bool matchCase)
        {
        self.clearFind();
        if (document == (UXDoc*)0 || text == (u8*)0 || text[0] == (u8)0)
            {
            return (i32)0;
            }
        docFind.needle = String.withCString(text);
        docFind.matchCase = matchCase;
        // where the user is: the caret's text block and its selection, else the top
        i32 fromBlock = (i32)0;
        i32 fromByte = (i32)0;
        i32 cb = selectedPart >= (i32)0 ? selectedPart : self.caretBlock();
        for (u32 i = (u32)0; i < document.count() && i < blockViews.count(); i = i + (u32)1)
            {
            UXDocBlock* b = document.blockAt(i);
            UXView* v = (UXView*)blockViews.get(i);
            i32 found = (i32)0;
            if (b.kind == (i32)UX_DOC_TEXT)
                {
                UXTextView* tv = (UXTextView* ?)v;
                if (tv != (UXTextView*)0)
                    {
                    if ((i32)i == cb)
                        {
                        Range* sel = tv.selectedRange();
                        fromBlock = (i32)i;
                        fromByte = forward ? sel.loc : sel.loc + sel.len;
                        }
                    // its matches marked, nothing selected yet: the document picks the current one
                    tv.pull();
                    String* hay = tv.text(); // held while its bytes are read
                    UXFindState* ts = tv.finder();
                    ts.needle = docFind.needle;
                    ts.matchCase = matchCase;
                    ts.ranges = UXFindMatcher.matches(hay.cString(), (i32)hay.byteLength(), text, matchCase, ts.wholeWord);
                    ts.current = (i32)-1;
                    found = ts.count();
                    for (i32 k = (i32)0; k < found; k = k + (i32)1)
                        {
                        docFind.ranges.add(ts.at(k));
                        findBlock.add(Number.withI32((i32)i));
                        findInBlock.add(Number.withI32(k));
                        }
                    tv.pushFindMarks();
                    tv.setNeedsDisplay();
                    }
                }
            else if (b.part != (UXDocPart*)0 && b.part.kind() != (UXPartKind*)0 && v != (UXView*)0)
                {
                UXPartKind* pk = b.part.kind();
                callback pf i32(UXView* pv, u8* t, bool mc) = &pk.partFind;
                if (pf)
                    {
                    if ((i32)i == cb)
                        {
                        fromBlock = (i32)i;
                        fromByte = (i32)0;
                        }
                    found = pf(v, text, matchCase);
                    for (i32 k = (i32)0; k < found; k = k + (i32)1)
                        {
                        docFind.ranges.add(Range.make(k, (i32)1));
                        findBlock.add(Number.withI32((i32)i));
                        findInBlock.add(Number.withI32(k));
                        }
                    }
                }
            }
        // the first match at or after where the user is (the last before it, going backward)
        i32 n = docFind.count();
        docFind.current = n > (i32)0 ? (forward ? (i32)0 : n - (i32)1) : (i32)-1;
        if (forward)
            {
            for (i32 m = (i32)0; m < n; m = m + (i32)1)
                {
                i32 bm = findBlock.get((u32)m).asI32();
                if (bm > fromBlock || (bm == fromBlock && docFind.at(m).loc >= fromByte))
                    {
                    docFind.current = m;
                    break;
                    }
                }
            }
        else
            {
            for (i32 m = n - (i32)1; m >= (i32)0; m = m - (i32)1)
                {
                i32 bm = findBlock.get((u32)m).asI32();
                Range* r = docFind.at(m);
                if (bm < fromBlock || (bm == fromBlock && r.loc + r.len <= fromByte))
                    {
                    docFind.current = m;
                    break;
                    }
                }
            }
        self.showDocFindMatch((i32)-1);
        return n;
        }
    i32 findNext(void)
        {
        i32 was = docFind.current;
        i32 k = docFind.step(true);
        self.showDocFindMatch(was);
        return k;
        }
    i32 findPrevious(void)
        {
        i32 was = docFind.current;
        i32 k = docFind.step(false);
        self.showDocFindMatch(was);
        return k;
        }
    i32 currentMatch(void)
        {
        return docFind.current + (i32)1;
        }
    i32 matchCount(void)
        {
        return docFind.count();
        }
    void clearFind(void)
        {
        for (u32 i = (u32)0; document != (UXDoc*)0 && i < document.count() && i < blockViews.count(); i = i + (u32)1)
            {
            UXDocBlock* b = document.blockAt(i);
            UXView* v = (UXView*)blockViews.get(i);
            if (b.kind == (i32)UX_DOC_TEXT)
                {
                UXTextView* tv = (UXTextView* ?)v;
                if (tv != (UXTextView*)0)
                    {
                    if (tv.matchCount() > (i32)0)
                        {
                        tv.clearFind();
                        }
                    }
                }
            else if (b.part != (UXDocPart*)0 && b.part.kind() != (UXPartKind*)0 && v != (UXView*)0)
                {
                UXPartKind* pk = b.part.kind();
                callback pc void(UXView* pv) = &pk.partFindClear;
                if (pc)
                    {
                    pc(v);
                    }
                }
            }
        docFind.clear();
        findBlock = new Array();
        findInBlock = new Array();
        }
    // The block of the current match (-1: none), for a test or an app's own reveal.
    i32 findMatchBlock(void)
        {
        return docFind.current >= (i32)0 ? findBlock.get((u32)docFind.current).asI32() : (i32)-1;
        }
    // The current match shown: made current in its block (the one before it, `was`, no longer is),
    // its block revealed and scrolled to.
    void showDocFindMatch(i32 was)
        {
        if (was >= (i32)0 && was < docFind.count() && was != docFind.current)
            {
            i32 wb = findBlock.get((u32)was).asI32();
            UXTextView* wtv = (UXTextView* ?)self.viewOfBlock((u32)wb);
            if (wtv != (UXTextView*)0)
                {
                wtv.finder().current = (i32)-1;
                wtv.pushFindMarks();
                wtv.setNeedsDisplay();
                }
            }
        if (docFind.current < (i32)0)
            {
            return;
            }
        i32 blk = findBlock.get((u32)docFind.current).asI32();
        i32 kin = findInBlock.get((u32)docFind.current).asI32();
        self.revealBlock(blk);
        UXView* v = self.viewOfBlock((u32)blk);
        if (v == (UXView*)0)
            {
            return;
            }
        i32 yIn = (i32)0;
        UXTextView* tv = (UXTextView* ?)v;
        if (tv != (UXTextView*)0)
            {
            tv.finder().current = kin;
            tv.showFindMatch();
            focusText = (u32)blk;
            Range* r = tv.finder().currentRange();
            i32 len = tv.length();
            yIn = r != (Range*)0 && len > (i32)0 ? (i32)((i64)v.frame().h * (i64)r.loc / (i64)len) : (i32)0;
            }
        else
            {
            UXPartKind* pk = document.blockAt((u32)blk).part.kind();
            callback ps void(UXView* pv, i32 index) = &pk.partFindShow;
            if (ps)
                {
                ps(v, kin);
                }
            }
        self.scrollToShow(v, yIn);
        }
    // The scroll view this document is in (if any) scrolled so that y points into view v is showing.
    void scrollToShow(UXView* v, i32 y)
        {
        UXView* a = self.superview;
        UXScrollView* sv = (UXScrollView*)0;
        while (a != (UXView*)0)
            {
            sv = (UXScrollView* ?)a;
            if (sv != (UXScrollView*)0)
                {
                break;
                }
            a = a.superview;
            }
        if (sv == (UXScrollView*)0 || sv.doc == (UXView*)0)
            {
            return;
            }
        i32 at = (i32)v.absoluteFrame().y + y - (i32)sv.doc.absoluteFrame().y;
        i32 vh = sv.clip != (UXView*)0 ? (i32)sv.clip.frame().h : (i32)sv.frame().h;
        i32 off = sv.scrollOffset;
        if (at < off + (i32)8 || at + (i32)24 > off + vh)
            {
            sv.scrollTo(at - vh / (i32)3);
            }
        }

    // A part a container holds shown by its container (UXPartKind.partRevealChild): the keyboard or the
    // ring is going to it.  Nothing for a block in the flow.
    void revealBlock(i32 j)
        {
        if (document == (UXDoc*)0 || j < (i32)0 || j >= (i32)document.count())
            {
            return;
            }
        i32 c = document.containerOf((u32)j);
        if (c < (i32)0)
            {
            return;
            }
        Array<Number>* kids = document.childBlocks((u32)c);
        for (u32 n = (u32)0; kids != (Array<Number>*)0 && n < kids.count(); n = n + (u32)1)
            {
            if (kids.get(n).asI32() == j)
                {
                UXPartKind* k = document.blockAt((u32)c).part.kind();
                callback rv void(UXView* container, i32 index) = &k.partRevealChild;
                if (rv)
                    {
                    rv((UXView*)blockViews.get((u32)c), (i32)n);
                    }
                return;
                }
            }
        }
    // The part the user is in: the selected one, else the one whose view has the keyboard, else -1.
    i32 currentPart(void)
        {
        return selectedPart >= (i32)0 ? selectedPart : focusedPart;
        }
    // After any change to the selected or focused part: the delegate told, when the part changed.
    void selectionMoved(void)
        {
        i32 now = self.currentPart();
        if (now == toldPart)
            {
            return;
            }
        toldPart = now;
        if (delegate != (UXDocViewDelegate*)0)
            {
            callback f void(UXDocView* v, i32 block) = &delegate.docSelectionDidChange;
            if (f)
                {
                f(self, now);
                }
            }
        }
    // The window's keyboard moved, and this view holds where it was or where it went: a click into a
    // part's view (a sheet's grid) puts the user in that part, the keyboard in a text block or on the
    // document itself takes them out of one.  Gone from the document altogether, the part stays.
    void keyboardMovedWithin(UXResponder* now)
        {
        UXView* v = (UXView* ?)(Object*)now;
        if (v == (UXView*)self)
            {
            focusedPart = (i32)-1; // the document itself: a part selected, a span, or neither
            self.selectionMoved();
            return;
            }
        i32 j = (i32)-1;
        while (v != (UXView*)0 && v != (UXView*)self && j < (i32)0)
            {
            j = self.indexOfView(v); // the innermost block: a part a container holds, before the container
            v = v.superview;
            }
        if (j < (i32)0 || document == (UXDoc*)0 || j >= (i32)document.count())
            {
            return;
            }
        if (document.blockAt((u32)j).kind == (i32)UX_DOC_TEXT)
            {
            focusedPart = (i32)-1;
            if (selectedPart >= (i32)0)
                {
                selectedPart = (i32)-1;
                self.setNeedsDisplay();
                }
            }
        else if (focusedPart != j || selectedPart >= (i32)0)
            {
            focusedPart = j;
            if (selectedPart >= (i32)0)
                {
                selectedPart = (i32)-1; // the ring goes: the user is inside the part now
                self.setNeedsDisplay();
                }
            }
        self.selectionMoved();
        }
    // The part at block j takes the keyboard: its view, when it takes it (a sheet), else the part is
    // selected.  Read out either way.
    bool enterPart(i32 j)
        {
        if (document == (UXDoc*)0 || j < (i32)0 || j >= (i32)document.count() || document.blockAt((u32)j).kind == (i32)UX_DOC_TEXT)
            {
            return false;
            }
        UXView* v = (UXView*)blockViews.get((u32)j);
        if (!v.acceptsFirstResponder())
            {
            return self.goTo(j, false);
            }
        self.revealBlock(j); // on a tab not shown: its container shows it
        selectedPart = (i32)-1;
        focusedPart = j;
        self.selectionMoved();
        UXWindow* w = self.window();
        if (w != (UXWindow*)0)
            {
            w.makeFirstResponder((UXResponder*)v);
            }
        self.setNeedsDisplay();
        self.announcePart(j);
        return true;
        }
    // Out of the part at block j, to the nearest text block after it (before it, backward).
    void leavePart(i32 j, bool backward)
        {
        for (i32 k = backward ? j - (i32)1 : j + (i32)1; k >= (i32)0 && k < (i32)document.count(); k = backward ? k - (i32)1 : k + (i32)1)
            {
            if (document.blockAt((u32)k).kind == (i32)UX_DOC_TEXT)
                {
                self.goTo(k, backward);
                return;
                }
            }
        self.goTo(j, false); // no text that way: the part stays, selected
        }
    // The part at block j read out once: its view's accessibility label (else the part's name) and value.
    void announcePart(i32 j)
        {
        if (document == (UXDoc*)0 || j < (i32)0 || j >= (i32)blockViews.count() || document.blockAt((u32)j).kind == (i32)UX_DOC_TEXT)
            {
            return;
            }
        UXView* v = (UXView*)blockViews.get((u32)j);
        UXDocPart* p = document.blockAt((u32)j).part;
        u8* label = v.accLabel != (u8*)0 ? v.accLabel : (p.name != (String*)0 ? p.name.cString() : (u8*)"");
        String* words = v.accValue != (u8*)0 ? String.withFormat("%s, %s", label, v.accValue) : String.withCString(label);
        UXAccessibility.announce(words.cString());
        }
    // Being edited, the view takes the keyboard (a part selected has it): fixed for the document, as a
    // backend sets a drawn view's place in its Tab loop up when it realizes the tree (AppKit).
    bool acceptsFirstResponder(void)
        {
        return editing;
        }
    // Keys with a part selected: Backspace or Delete remove it (the caret then at the join), the arrows
    // go on, Return or Escape go to the text after it.
    void keyDown(UXEvent* e)
        {
        if (focusedPart >= (i32)0 && selectedPart < (i32)0)
            {
            // a key the part's view did not take: Control-Tab or Escape leave for the text after it,
            // Shift-Control-Tab for the text before it
            u16 fk = e.key & (u16)UX_KEY_ASCII;
            bool ctrl = ((u16)e.modifiers & (u16)UX_MOD_CTRL) != (u16)0;
            bool shiftHeld = ((u16)e.modifiers & (u16)UX_MOD_SHIFT) != (u16)0;
            if ((fk == (u16)UX_KEY_TAB && ctrl) || e.key == (u16)UX_KEY_ESCAPE)
                {
                i32 from = focusedPart;
                focusedPart = (i32)-1; // told by where the keyboard goes next
                self.leavePart(from, shiftHeld && fk == (u16)UX_KEY_TAB);
                return;
                }
            }
        if (spanning)
            {
            self.spanKey(e);
            return;
            }
        i32 j = selectedPart;
        if (j < (i32)0 || document == (UXDoc*)0 || j >= (i32)document.count())
            {
            super.keyDown(e);
            return;
            }
        u16 k = e.key;
        u16 ascii = k & (u16)UX_KEY_ASCII;
        if (((u16)e.modifiers & gUXCommandModifier) != (u16)0)
            {
            u16 letter = ascii >= (u16)1 && ascii <= (u16)26 ? ascii + (u16)96 : (ascii >= (u16)65 && ascii <= (u16)90 ? ascii + (u16)32 : ascii);
            if (letter == (u16)122) // z
                {
                if (((u16)e.modifiers & (u16)UX_MOD_SHIFT) != (u16)0)
                    {
                    self.redo();
                    }
                else
                    {
                    self.undo();
                    }
                return;
                }
            if (letter == (u16)121) // y
                {
                self.redo();
                return;
                }
            }
        if (editing && (k == (u16)UX_KEY_BACKSPACE || k == (u16)UX_KEY_DELETE || ascii == (u16)8 || ascii == (u16)127))
            {
            // the text before it ends where the caret goes, once the two sides have joined
            i32 joinAt = j > (i32)0 && document.blockAt((u32)(j - (i32)1)).kind == (i32)UX_DOC_TEXT ? document.blockAt((u32)(j - (i32)1)).text.length() : (i32)-1;
            selectedPart = (i32)-1;
            self.selectionMoved();
            self.removeBlock((u32)j);
            i32 to = joinAt >= (i32)0 ? j - (i32)1 : j;
            if (to >= (i32)0 && to < (i32)document.count() && document.blockAt((u32)to).kind == (i32)UX_DOC_TEXT)
                {
                self.goTo(to, true);
                UXTextView* tv = (UXTextView*)blockViews.get((u32)to);
                if (joinAt >= (i32)0)
                    {
                    tv.setSelectedRange(Range.make(joinAt, (i32)0));
                    }
                }
            return;
            }
        if (k == (u16)UX_KEY_UP || k == (u16)UX_KEY_LEFT)
            {
            self.goTo(j - (i32)1, true);
            return;
            }
        // Tab or Return on a selected part: into it, when its view takes the keyboard
        if ((ascii == (u16)UX_KEY_TAB && ((u16)e.modifiers & (u16)UX_MOD_CTRL) == (u16)0 || ascii == (u16)13)
            && ((UXView*)blockViews.get((u32)j)).acceptsFirstResponder())
            {
            self.enterPart(j);
            return;
            }
        if (k == (u16)UX_KEY_DOWN || k == (u16)UX_KEY_RIGHT || ascii == (u16)13 || k == (u16)UX_KEY_ESCAPE)
            {
            self.goTo(j + (i32)1, false);
            return;
            }
        super.keyDown(e);
        }
    // The selected part's ring, in the gap round it.
    void drawRect(UXGraphics* g, UXRect d)
        {
        if (dropShown && dropDrawn)
            {
            g.fillRectRGB(UXGeom.make((i32)(dropLineX - (i32)1), (i32)dropLineY, (i32)2, (i32)dropLineH), (i32)10, (i32)132, (i32)255);
            }
        for (u32 k = (u32)0; k < blockViews.count(); k = k + (u32)1)
            {
            if ((i32)k != selectedPart && !self.spanHasPart((i32)k))
                {
                continue;
                }
            if (document == (UXDoc*)0 || k >= document.count() || document.blockAt(k).kind == (i32)UX_DOC_TEXT)
                {
                continue;
                }
            i32 c = document.containerOf(k); // a part in a container: the ring goes round the container
            UXRect f = ((UXView*)blockViews.get(c >= (i32)0 ? (u32)c : k)).frame();
            g.drawRectRGB(UXGeom.make((i32)((i32)f.x - (i32)3), (i32)((i32)f.y - (i32)3), (i32)((i32)f.w + (i32)6), (i32)((i32)f.h + (i32)6)), (i32)3,
                          (i32)10, (i32)132, (i32)255);
            }
        }
    // ---- a drop target ------------------------------------------------------------------------------
    // Where a drop at (x, y) of the document would land: a text block and the byte offset in it.  Over
    // text, the offset nearest the point; over a part, the end of the text before it (the part's top
    // half) or the start of the text after it (its bottom half); past the end, the end of the last text.
    // A part held by a container (UXDoc.containerOf) is not in the flow: the container stands for it.
    // block -1 when the document has no text block.
    void insertionPointAt(i32 x, i32 y, i32* block, i32* caret)
        {
        block[0] = (i32)-1;
        caret[0] = (i32)0;
        if (document == (UXDoc*)0)
            {
            return;
            }
        i32 n = (i32)blockViews.count() < (i32)document.count() ? (i32)blockViews.count() : (i32)document.count();
        i32 lastText = (i32)-1;
        for (i32 k = (i32)0; k < n; k = k + (i32)1)
            {
            UXView* v = (UXView*)blockViews.get((u32)k);
            if (v.superview != (UXView*)self)
                {
                continue; // held by a container
                }
            bool text = document.blockAt((u32)k).kind == (i32)UX_DOC_TEXT;
            UXRect f = v.frame();
            if (y < (i32)f.y + (i32)f.h)
                {
                if (text)
                    {
                    block[0] = k;
                    caret[0] = y < (i32)f.y ? (i32)0 : ((UXTextView*)v).indexAtPoint(x - (i32)f.x, y - (i32)f.y);
                    return;
                    }
                bool upper = y < (i32)f.y + (i32)f.h / (i32)2;
                i32 after = self.textBlockFrom(k + (i32)1, (i32)1);
                if ((upper || after < (i32)0) && lastText >= (i32)0)
                    {
                    block[0] = lastText;
                    caret[0] = ((UXTextView*)blockViews.get((u32)lastText)).length();
                    return;
                    }
                if (after >= (i32)0)
                    {
                    block[0] = after;
                    caret[0] = (i32)0;
                    return;
                    }
                }
            if (text)
                {
                lastText = k;
                }
            }
        if (lastText >= (i32)0)
            {
            block[0] = lastText;
            caret[0] = ((UXTextView*)blockViews.get((u32)lastText)).length();
            }
        }
    // The first text block from k going in direction dir (1 or -1) that sits in the flow, or -1.
    i32 textBlockFrom(i32 k, i32 dir)
        {
        i32 n = (i32)blockViews.count() < (i32)document.count() ? (i32)blockViews.count() : (i32)document.count();
        while (k >= (i32)0 && k < n)
            {
            if (document.blockAt((u32)k).kind == (i32)UX_DOC_TEXT && ((UXView*)blockViews.get((u32)k)).superview == (UXView*)self)
                {
                return k;
                }
            k = k + dir;
            }
        return (i32)-1;
        }
    // Put the caret at byte offset caret of text block `block`, with the keyboard there: where the next
    // insertPartAtCaret (or the text view's own typing) goes.  Nothing for a block that is not text.
    void moveCaretTo(i32 block, i32 caret)
        {
        if (document == (UXDoc*)0 || block < (i32)0 || block >= (i32)document.count() || block >= (i32)blockViews.count() ||
            document.blockAt((u32)block).kind != (i32)UX_DOC_TEXT)
            {
            return;
            }
        spanning = false;
        self.goTo(block, false);
        UXTextView* tv = (UXTextView*)blockViews.get((u32)block);
        i32 c = caret < (i32)0 ? (i32)0 : (caret > tv.length() ? tv.length() : caret);
        tv.setSelectedRange(Range.make(c, (i32)0));
        focusText = (u32)block;
        self.setNeedsDisplay();
        }
    i32 dropUpdated(UXDragSession* s, i32 x, i32 y)
        {
        if (delegate == (UXDocViewDelegate*)0)
            {
            return (i32)UX_DRAG_NONE;
            }
        callback can i32(UXDocView * v, Array<String> * types) = &delegate.docCanAcceptDrop;
        i32 op = can ? can(self, s.types) : (i32)UX_DRAG_NONE;
        if (op == (i32)UX_DRAG_NONE)
            {
            self.dropExited(s);
            return op;
            }
        i32 block = (i32)-1;
        i32 caret = (i32)0;
        self.insertionPointAt(x, y, &block, &caret);
        if (block < (i32)0)
            {
            self.dropExited(s);
            return op;
            }
        UXView* v = (UXView*)blockViews.get((u32)block);
        UXRect f = v.frame();
        i32 cx = (i32)0;
        i32 cy = (i32)0;
        i32 ch = (i32)0;
        ((UXTextView*)v).caretRectAt(caret, &cx, &cy, &ch);
        dropLineX = (i32)f.x + cx;
        dropLineY = (i32)f.y + cy;
        dropLineH = ch > (i32)0 ? ch : (i32)16;
        dropShown = true;
        callback line void(i32 handle, i32 on, i32 x0, i32 y0, i32 x1, i32 y1, i32 hx, i32 hy, i32 hw, i32 hh) = &gDriver.windowLine;
        if (line && owner != (UXViewTree*)0)
            {
            // on screen: the pointer's window point, less its point here, plus the caret's
            i32 wx = s.windowX - x + dropLineX;
            i32 wy = s.windowY - y + dropLineY;
            line(owner.winHandle, (i32)1, wx, wy, wx, wy + dropLineH, (i32)0, (i32)0, (i32)0, (i32)0);
            dropDrawn = false;
            }
        else
            {
            dropDrawn = true;
            self.setNeedsDisplay();
            }
        return op;
        }
    void dropExited(UXDragSession* s)
        {
        if (!dropShown)
            {
            return;
            }
        dropShown = false;
        callback line void(i32 handle, i32 on, i32 x0, i32 y0, i32 x1, i32 y1, i32 hx, i32 hy, i32 hw, i32 hh) = &gDriver.windowLine;
        if (!dropDrawn && line && owner != (UXViewTree*)0)
            {
            line(owner.winHandle, (i32)0, (i32)0, (i32)0, (i32)0, (i32)0, (i32)0, (i32)0, (i32)0, (i32)0);
            }
        self.setNeedsDisplay();
        }
    bool dropPerform(UXDragSession* s, i32 x, i32 y)
        {
        if (delegate == (UXDocViewDelegate*)0)
            {
            return false;
            }
        callback perform bool(UXDocView * v, UXPasteboard * pb, i32 block, i32 caret) = &delegate.docPerformDrop;
        if (!perform)
            {
            return false;
            }
        i32 block = (i32)-1;
        i32 caret = (i32)0;
        self.insertionPointAt(x, y, &block, &caret);
        self.dropExited(s);
        return perform(self, s.pasteboardForDrop(), block, caret);
        }

    void noteFocus(UXTextView* tv)
        {
        for (u32 i = (u32)0; i < blockViews.count(); i = i + (u32)1)
            {
            if ((UXView*)blockViews.get(i) == (UXView*)tv)
                {
                focusText = i;
                return;
                }
            }
        }
    void fireChange(void)
        {
        if (delegate != (UXDocViewDelegate*)0)
            {
            callback f void(UXDocView* v) = &delegate.docDidChange;
            if (f)
                {
                f(self);
                }
            }
        }
    // The text block the caret is in (the last one the user was in), or -1 when there is none.
    i32 caretBlock(void)
        {
        if (document == (UXDoc*)0 || focusText >= document.count() || document.blockAt(focusText).kind != (i32)UX_DOC_TEXT)
            {
            for (u32 i = (u32)0; document != (UXDoc*)0 && i < document.count(); i = i + (u32)1)
                {
                if (document.blockAt(i).kind == (i32)UX_DOC_TEXT)
                    {
                    focusText = i;
                    return (i32)i;
                    }
                }
            return (i32)-1;
            }
        return (i32)focusText;
        }
    // A new part of a registered kind at the caret: the text block splits there, the part stands
    // between its halves, and the caret's half after it is where typing goes on.  The part is as wide
    // as the view (at most 480), as tall as its kind says.  nil when no kind has the type.
    UXDocPart* insertPartAtCaret(u8* type)
        {
        return self.insertPartAtCaretWithSource(type, (Data*)0);
        }
    // The same with the given source (copied) in place of the kind's new one: a saved part, or one
    // pasted or dragged from another document.  The part gets a fresh content id (the result's cid),
    // so wires that named the old one can be rewritten to it.  nil source: the kind's new one.
    UXDocPart* insertPartAtCaretWithSource(u8* type, Data* source)
        {
        if (document == (UXDoc*)0 || UXParts.kindFor(type) == (UXPartKind*)0)
            {
            return (UXDocPart*)0;
            }
        UXDocState* before = self.beginChange();
        self.doc(); // the text blocks as their views hold them
        i32 tb = self.caretBlock();
        u32 at = document.count();
        if (tb >= (i32)0)
            {
            UXTextView* tv = (UXTextView*)blockViews.get((u32)tb);
            AttributedString* all = document.blockAt((u32)tb).text;
            i32 caret = tv.selectedRange().loc;
            caret = caret < (i32)0 ? (i32)0 : caret > all.length() ? all.length() : caret;
            AttributedString* before = all.substring(Range.make((i32)0, caret));
            AttributedString* after = all.substring(Range.make(caret, all.length() - caret));
            document.blockAt((u32)tb).text = before;
            tv.setAttributedText(before);
            UXDocBlock* rest = new UXDocBlock();
            rest.kind = (i32)UX_DOC_TEXT;
            rest.text = after;
            document.blocks.insert((u32)tb + (u32)1, rest);
            self.addBlockView(rest, (u32)tb + (u32)1);
            at = (u32)tb + (u32)1;
            }
        i32 w = laidWidth > (i32)0 ? laidWidth : (i32)self.frame().w;
        UXDocPart* p = document.insertPartWithSource(type, source, at, w < (i32)480 ? w : (i32)480);
        document.makeViews(editing);
        self.addBlockView(document.blockAt(at), at);
        focusText = at + (u32)1;
        self.ensureTextEnds(true);
        self.endChange(before);
        self.relayout();
        self.fireChange();
        return p;
        }
    // The part (or image) at block i taken out; the text either side joins into one block.
    void removeBlock(u32 i)
        {
        if (document == (UXDoc*)0 || i >= document.count() || document.blockAt(i).kind == (i32)UX_DOC_TEXT)
            {
            return;
            }
        UXDocState* before = self.beginChange();
        i32 c = document.containerOf(i);
        if (c >= (i32)0 && self.rewritesChildren((u32)c))
            {
            // a part a container held: the container no longer names it (in the same step)
            self.setContainerChildren((u32)c, self.idsWithout((u32)c, document.blockAt(i).part.cid));
            }
        self.dropBlock(i);
        self.joinTexts();
        if (editing)
            {
            self.ensureTextEnds(true);
            }
        self.endChange(before);
        self.relayout();
        self.fireChange();
        }
    // The part (or image) at block i moved past its neighbour up (delta -1) or down (+1): past the next
    // part, or into the text beside it, which then joins with the text the part leaves.  The text it
    // moves into is not split: a part moves a block at a time.  Its new index, or i when it cannot move.
    u32 moveBlock(u32 i, i32 delta)
        {
        if (document == (UXDoc*)0 || i >= document.count() || document.blockAt(i).kind == (i32)UX_DOC_TEXT)
            {
            return i;
            }
        i32 j = (i32)i + (delta < (i32)0 ? (i32)-1 : (i32)1);
        if (j < (i32)0 || j >= (i32)document.count())
            {
            return i;
            }
        UXDocState* before = self.beginChange();
        UXDocBlock* moving = document.blockAt(i);
        UXDocBlock* other = document.blockAt((u32)j);
        document.blocks.set(i, other);
        document.blocks.set((u32)j, moving);
        UXView* mv = (UXView*)blockViews.get(i);
        UXView* ov = (UXView*)blockViews.get((u32)j);
        blockViews.set(i, ov);
        blockViews.set((u32)j, mv);
        self.joinTexts();
        if (editing)
            {
            self.ensureTextEnds(true);
            }
        u32 now = (u32)0;
        for (u32 k = (u32)0; k < document.count(); k = k + (u32)1)
            {
            if (document.blockAt(k) == moving)
                {
                now = k;
                }
            }
        self.endChange(before);
        self.relayout();
        self.fireChange();
        return now;
        }
    // ---- containers ------------------------------------------------------------------------------
    // The part at block i moved into the container at block c, at index in its order (clamped; -1:
    // last): the container's source rewritten by its kind (partSourceWithChildren), its view made
    // again from it, and the part's block put after the container's, with its other children in
    // their order, so the document still reads in turn.  Out of another container first, if one held
    // it.  One undo step.  false when block i is no part (text, an image, a container), block c no
    // container, or a kind cannot rewrite its children.
    bool movePartIntoContainer(u32 i, u32 c, i32 index)
        {
        if (document == (UXDoc*)0 || i >= document.count() || c >= document.count() || i == c || !document.isContainer(c))
            {
            return false;
            }
        UXDocBlock* pb = document.blockAt(i);
        UXDocBlock* cb = document.blockAt(c);
        if (pb.kind != (i32)UX_DOC_PART || document.isContainer(i) || !self.rewritesChildren(c))
            {
            return false;
            }
        i32 was = document.containerOf(i);
        if (was >= (i32)0 && was != (i32)c && !self.rewritesChildren((u32)was))
            {
            return false;
            }
        UXDocState* before = self.beginChange();
        if (was >= (i32)0 && was != (i32)c)
            {
            self.setContainerChildren((u32)was, self.idsWithout((u32)was, pb.part.cid));
            }
        u32 cn = self.blockIndexOf(cb);
        Array<String>* ids = self.idsWithout(cn, pb.part.cid);
        u32 at = index < (i32)0 || (u32)index > ids.count() ? ids.count() : (u32)index;
        ids.insert(at, pb.part.cid);
        self.setContainerChildren(cn, ids);
        self.gatherChildren(self.blockIndexOf(cb));
        self.afterContainerEdit(before);
        return true;
        }
    // The part at block i taken out of the container holding it: the container's source rewritten,
    // and the part in the flow straight after the container and the children it still holds.  One
    // undo step.  false when no container holds it or its kind cannot rewrite its children.
    bool movePartOutOfContainer(u32 i)
        {
        if (document == (UXDoc*)0 || i >= document.count())
            {
            return false;
            }
        i32 c = document.containerOf(i);
        if (c < (i32)0 || !self.rewritesChildren((u32)c))
            {
            return false;
            }
        UXDocBlock* pb = document.blockAt(i);
        UXDocBlock* cb = document.blockAt((u32)c);
        UXDocState* before = self.beginChange();
        self.setContainerChildren((u32)c, self.idsWithout((u32)c, pb.part.cid));
        u32 cn = self.blockIndexOf(cb);
        self.gatherChildren(cn);
        cn = self.blockIndexOf(cb);
        Array<Number>* kids = document.childBlocks(cn);
        u32 after = cn + (u32)1 + (kids != (Array<Number>*)0 ? kids.count() : (u32)0);
        self.moveBlockTo(self.blockIndexOf(pb), after);
        self.afterContainerEdit(before);
        return true;
        }
    bool rewritesChildren(u32 c)
        {
        UXPartKind* k = document.blockAt(c).part.kind();
        callback rw Data*(Data* src, Array<String>* ids) = &k.partSourceWithChildren;
        return rw ? true : false;
        }
    // the container at block c's children's ids, cid left out
    Array<String>* idsWithout(u32 c, String* cid)
        {
        Array<String>* ids = document.childIds(c);
        Array<String>* out = new Array();
        for (u32 n = (u32)0; ids != (Array<String>*)0 && n < ids.count(); n = n + (u32)1)
            {
            if (!ids.get(n).equals(cid))
                {
                out.add(ids.get(n));
                }
            }
        return out;
        }
    // The container at block c given these children: its source rewritten, and a new view of it from
    // that source in place of the old (which lets go of the children it held).
    void setContainerChildren(u32 c, Array<String>* ids)
        {
        UXDocPart* p = document.blockAt(c).part;
        UXView* old = (UXView*)blockViews.get(c);
        if (!document.setChildren(c, ids))
            {
            return;
            }
        p.view = p.kind().makePartView(p.source, editing);
        self.releaseChildren(old);
        UXRect f = old.frame();
        old.removeFromSuperview();
        blockViews.set(c, p.view);
        self.addSubview(p.view, f);
        }
    // The container at block c's children moved to stand straight after it, in its order.
    void gatherChildren(u32 c)
        {
        Array<Number>* kids = document.childBlocks(c);
        Array<UXDocBlock>* bs = new Array();
        for (u32 n = (u32)0; kids != (Array<Number>*)0 && n < kids.count(); n = n + (u32)1)
            {
            bs.add(document.blockAt((u32)kids.get(n).asI32()));
            }
        UXDocBlock* cb = document.blockAt(c);
        for (u32 n = (u32)0; n < bs.count(); n = n + (u32)1)
            {
            self.moveBlockTo(self.blockIndexOf(bs.get(n)), self.blockIndexOf(cb) + (u32)1 + n);
            }
        }
    // Block from (and its view) moved to index to (counted as the blocks stand with it taken out).
    void moveBlockTo(u32 from, u32 to)
        {
        if (from >= document.count())
            {
            return;
            }
        UXDocBlock* b = document.blockAt(from);
        UXView* v = (UXView*)blockViews.get(from);
        document.blocks.removeAt(from);
        blockViews.removeAt(from);
        if (to > from)
            {
            to = to - (u32)1;
            }
        if (to >= document.count())
            {
            document.blocks.add(b);
            blockViews.add(v);
            }
        else
            {
            document.blocks.insert(to, b);
            blockViews.insert(to, v);
            }
        }
    u32 blockIndexOf(UXDocBlock* b)
        {
        for (u32 k = (u32)0; k < document.count(); k = k + (u32)1)
            {
            if (document.blockAt(k) == b)
                {
                return k;
                }
            }
        return document.count();
        }
    // After a container edit: the text either side of a part that left joined up, the ends kept, the
    // caret on a text block, the step recorded, the layout and the app told.
    void afterContainerEdit(UXDocState* before)
        {
        selectedPart = (i32)-1;
        focusedPart = (i32)-1;
        self.joinTexts();
        if (editing)
            {
            self.ensureTextEnds(true);
            }
        if (focusText >= document.count() || document.blockAt(focusText).kind != (i32)UX_DOC_TEXT)
            {
            self.caretBlock();
            }
        self.endChange(before);
        self.selectionMoved();
        self.relayout();
        self.fireChange();
        }

    // block i and its view taken out
    void dropBlock(u32 i)
        {
        UXView* v = (UXView*)blockViews.get(i);
        self.releaseChildren(v);
        v.removeFromSuperview();
        blockViews.removeAt(i);
        document.blocks.removeAt(i);
        if (focusText >= i && focusText > (u32)0)
            {
            focusText = focusText - (u32)1;
            }
        }
    // Block views a container's view holds (a container's children) put back under the document, so
    // removing the container's view leaves them whole; the next layout places them.
    void releaseChildren(UXView* cv)
        {
        for (u32 k = (u32)0; k < blockViews.count(); k = k + (u32)1)
            {
            UXView* kv = (UXView*)blockViews.get(k);
            if (kv != cv && kv.superview == cv)
                {
                kv.removeFromSuperview();
                self.addSubview(kv, UXGeom.make((i32)0, (i32)0, (i32)1, (i32)1));
                kv.setHidden(false); // back in the flow, which shows every block
                }
            }
        }
    // Every block view out of the tree: those inside a container's view first, then the rest.
    void detachViews(void)
        {
        for (u32 i = (u32)0; i < blockViews.count(); i = i + (u32)1)
            {
            UXView* v = (UXView*)blockViews.get(i);
            if (v.superview != (UXView*)0 && v.superview != (UXView*)self)
                {
                v.removeFromSuperview();
                }
            }
        for (u32 i = (u32)0; i < blockViews.count(); i = i + (u32)1)
            {
            ((UXView*)blockViews.get(i)).removeFromSuperview();
            }
        }
    // Text blocks next to each other made one (the second's text after the first's, on a new line).
    void joinTexts(void)
        {
        u32 i = (u32)0;
        while (i + (u32)1 < document.count())
            {
            UXDocBlock* a = document.blockAt(i);
            UXDocBlock* b = document.blockAt(i + (u32)1);
            if (a.kind == (i32)UX_DOC_TEXT && b.kind == (i32)UX_DOC_TEXT)
                {
                AttributedString* joined = a.text.copy();
                if (joined.length() > (i32)0 && b.text.length() > (i32)0)
                    {
                    joined.appendString(String.withCString((u8*)"\n"));
                    }
                joined.append(b.text);
                a.text = joined;
                if (i < blockViews.count())
                    {
                    ((UXTextView*)blockViews.get(i)).setAttributedText(joined);
                    }
                self.dropBlock(i + (u32)1);
                continue;
                }
            i = i + (u32)1;
            }
        }
    // Editing: a text block first and last, so there is somewhere to type before the first part and
    // after the last.
    void ensureTextEnds(bool makeViews)
        {
        if (document.count() == (u32)0 || document.blockAt((u32)0).kind != (i32)UX_DOC_TEXT)
            {
            UXDocBlock* t = new UXDocBlock();
            t.kind = (i32)UX_DOC_TEXT;
            t.text = AttributedString.withString(String.withCString((u8*)""));
            document.blocks.insert((u32)0, t);
            if (makeViews)
                {
                self.addBlockView(t, (u32)0);
                }
            }
        if (document.blockAt(document.count() - (u32)1).kind != (i32)UX_DOC_TEXT)
            {
            UXDocBlock* t = new UXDocBlock();
            t.kind = (i32)UX_DOC_TEXT;
            t.text = AttributedString.withString(String.withCString((u8*)""));
            document.blocks.add(t);
            if (makeViews)
                {
                self.addBlockView(t, document.count() - (u32)1);
                }
            }
        }
    }
