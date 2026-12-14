// docview_compose_body.xc — the compose checks every backend's docview test runs (test_<backend>_docview.xc):
// a UXDocView in a UXScrollView with a button below it, as e3mail's compose window has it.
//   - each text block is embedded: no border and no scroller (the backend's own probe says so), and its
//     frame is as tall as its text;
//   - a selected part's ring stops at the scroll view's edge (snapshot pixels), not over the button;
//   - a new width lays the blocks out at it at once, before any display.
#import <Stdio.xc>
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXDocView.xc"
#import "docview_container_body.xc"
#import "docview_drop_body.xc"
#import "UXScrollView.xc"

i32 gComposeFails;
void composeCk(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gComposeFails = gComposeFails + (i32)1;
        }
    }

// a part whose view builds a child in its attachTo and lays the document out from there, as a view
// that starts GL while it is being added does (the window's layout runs inside the attach)
UXDocView* gComposeReentry;
class ComposeReentryView : UXView
    {
    UXView* inner;
    void attachTo(UXViewTree* t, UXRect frame)
        {
        super.attachTo(t, frame);
        if (inner != (UXView*)0)
            {
            return;
            }
        inner = new ComposeGreenView();
        self.addSubview(inner, UXGeom.make((i16)0, (i16)0, frame.w, frame.h));
        if (gComposeReentry != (UXDocView*)0)
            {
            gComposeReentry.relayout(); // while this view is half added: no superview yet
            }
        }
    }
class ComposeReentryKind : Object<UXPartKind>
    {
    u8* partType(void)
        {
        return (u8*)"application/vnd.test.reentry";
        }
    u8* partName(void)
        {
        return (u8*)"Reentry";
        }
    UXView* makePartView(Data* source, bool editable)
        {
        return new ComposeReentryView();
        }
    i32 partHeight(Data* source, i32 width)
        {
        return (i32)80;
        }
    }

// a drawn part: solid green, so its pixels and the ring's blue are told apart
class ComposeGreenView : UXView
    {
    void drawRect(UXGraphics* g, UXRect d)
        {
        g.fillRectRGB(self.bounds(), (i32)40, (i32)170, (i32)60);
        }
    }
class ComposeGreenKind : Object<UXPartKind>
    {
    u8* partType(void)
        {
        return (u8*)"application/vnd.test.green";
        }
    u8* partName(void)
        {
        return (u8*)"Green";
        }
    UXView* makePartView(Data* source, bool editable)
        {
        return new ComposeGreenView();
        }
    i32 partHeight(Data* source, i32 width)
        {
        return (i32)160;
        }
    }

// a part that finds: "needle" twice in any case, once with matchCase (UXPartKind.partFind)
class ComposeFindView : UXView
    {
    i32 shown;
    bool cleared;
    void drawRect(UXGraphics* g, UXRect d)
        {
        g.fillRectRGB(self.bounds(), (i32)200, (i32)200, (i32)240);
        }
    }
class ComposeFindKind : Object<UXPartKind>
    {
    u8* partType(void)
        {
        return (u8*)"application/vnd.test.findable";
        }
    u8* partName(void)
        {
        return (u8*)"Findable";
        }
    UXView* makePartView(Data* source, bool editable)
        {
        ComposeFindView* v = new ComposeFindView();
        v.shown = (i32)-1;
        return v;
        }
    i32 partHeight(Data* source, i32 width)
        {
        return (i32)60;
        }
    i32 partFind(UXView* v, u8* text, bool matchCase)
        {
        ((ComposeFindView*)v).cleared = false;
        String* t = String.withCString(text);
        if (t.equals(String.withCString((u8*)"needle")))
            {
            return matchCase ? (i32)1 : (i32)2;
            }
        return !matchCase && t.lowercased().equals(String.withCString((u8*)"needle")) ? (i32)2 : (i32)0;
        }
    void partFindShow(UXView* v, i32 index)
        {
        ((ComposeFindView*)v).shown = index;
        }
    void partFindClear(UXView* v)
        {
        ((ComposeFindView*)v).cleared = true;
        ((ComposeFindView*)v).shown = (i32)-1;
        }
    }
// A backend's reading of a find's mark in a native text view at byte `at`: 2 the current match, 1
// another, 0 none; the backend's docview test sets it where its driver marks matches natively.
callback gComposeFindMark i32(i32 handle, i32 node, i32 at);

// the ring's blue (10,132,255), allowing for a backend's blending
bool composeRingBlue(u32 p)
    {
    i32 r = (i32)((p >> (u32)16) & (u32)255);
    i32 g = (i32)((p >> (u32)8) & (u32)255);
    i32 b = (i32)(p & (u32)255);
    return r < (i32)70 && g > (i32)100 && g < (i32)175 && b > (i32)210;
    }

void composeBlocks(UXWindow* win, UXDocView* dv, callback framed i32(i32 handle, i32 node), u8* when)
    {
    i32 texts = (i32)0;
    i32 plain = (i32)0;
    i32 fits = (i32)0;
    for (u32 i = (u32)0; i < dv.doc().count(); i = i + (u32)1)
        {
        UXTextView* tv = (UXTextView* ?)dv.viewOfBlock(i);
        if (tv == (UXTextView*)0)
            {
            continue;
            }
        texts = texts + (i32)1;
        i32 fr = framed ? framed(win.handle, (i32)tv.index) : (tv.isEmbedded() ? (i32)0 : (i32)1);
        i32 ch = tv.contentHeight();
        i32 fh = (i32)tv.frame().h;
        Stdio.printf("    (%s block %u: native %d, framed %d, frame h %d, content h %d)\n", when, i, tv.isNative() ? 1 : 0, fr, fh, ch);
        if (fr == (i32)0 && tv.isEmbedded())
            {
            plain = plain + (i32)1;
            }
        if (fh == ch || (fh == (i32)20 && ch < (i32)20)) // a block is at least a line's 20 px
            {
            fits = fits + (i32)1;
            }
        }
    composeCk(texts > (i32)0 && plain == texts, "every text block is embedded: no border and no scroller");
    composeCk(texts > (i32)0 && fits == texts, "...and each is as tall as its text");
    }

// The checks; the number that failed.  framed is the backend's probe of a native text view (1 with a
// border or a scroller, 0 with neither), or nil where the text views are drawn.
// Finding text across a document (UXDocView as a UXFindable): text blocks in order, then a part whose
// kind finds; the current match selected in its block (read back from the native view) and scrolled
// to; the other matches marked where the backend marks them.
void composeFindChecks(UXApplication* app)
    {
    Stdio.printf("-- finding text in a document (UXFindable)\n");
    UXParts.add((UXPartKind*)new ComposeFindKind());
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Find", UXGeom.make((i16)0, (i16)0, (i16)380, (i16)420), content);
    app.addWindow(win);
    UXScrollView* sv = new UXScrollView();
    content.addSubview(sv, UXGeom.make((i16)10, (i16)10, (i16)360, (i16)200));
    UXDocView* dv = new UXDocView();
    sv.document().addSubview(dv, UXGeom.make((i16)0, (i16)0, (i16)340, (i16)100));
    String* html = String.withCString((u8*)"<p>needle at the top</p>");
    for (i32 k = (i32)0; k < (i32)24; k = k + (i32)1)
        {
        html.append(String.withCString((u8*)"<p>Filler words that do not match, a paragraph to push the rest down.</p>"));
        }
    html.append(String.withCString((u8*)"<p>a NEEDLE and a needle far down</p>"));
    dv.setDoc(UXDoc.fromHTML(html.cString(), (UXHTMLViewDelegate*)0), true);
    win.tree.finalise();
    win.displayAll();
    UXTextView* far = (UXTextView* ?)dv.viewOfBlock(dv.doc().count() - (u32)1);
    if (far != (UXTextView*)0)
        {
        far.focusAt(true); // the caret at the end, where the part goes in
        }
    dv.insertPartAtCaret((u8*)"application/vnd.test.findable");
    dv.relayout();
    sv.setDocumentHeight((i32)dv.frame().h);
    win.displayAll();
    i32 partBlock = (i32)-1;
    i32 farBlock = (i32)-1;
    for (u32 i = (u32)0; i < dv.doc().count(); i = i + (u32)1)
        {
        if ((ComposeFindView* ?)dv.viewOfBlock(i) != (ComposeFindView*)0)
            {
            partBlock = (i32)i;
            }
        UXTextView* t = (UXTextView* ?)dv.viewOfBlock(i);
        if (t != (UXTextView*)0 && t.text().contains(String.withCString((u8*)"far down")))
            {
            farBlock = (i32)i;
            }
        }
    UXTextView* top = (UXTextView* ?)dv.viewOfBlock((u32)0);
    UXTextView* low = farBlock >= (i32)0 ? (UXTextView* ?)dv.viewOfBlock((u32)farBlock) : (UXTextView*)0;
    UXFindable* f = (UXFindable*)dv;
    // where the far "NEEDLE" is in its block (paragraphs in a row are one text block)
    i32 farAt = (i32)-1;
    if (low != (UXTextView*)0)
        {
        String* lt = low.text();
        u8* lb = lt.cString();
        for (i32 i = (i32)0; lb[i] != (u8)0; i = i + (i32)1)
            {
            if (lb[i] == (u8)'N' && lb[i + (i32)1] == (u8)'E' && lb[i + (i32)2] == (u8)'E' && lb[i + (i32)3] == (u8)'D')
                {
                farAt = i;
                break;
                }
            }
        }
    if (top != (UXTextView*)0)
        {
        top.setSelectedRange(Range.make((i32)0, (i32)0));
        }
    sv.scrollTo((i32)0);
    i32 n = f.find((u8*)"needle", true, false);
    composeCk(n == (i32)5 && partBlock >= (i32)0 && low != (UXTextView*)0, "5 matches in any case: 1 at the top, 2 far down, 2 in the part");
    composeCk(f.currentMatch() == (i32)1 && dv.findMatchBlock() == (i32)0, "...the first current, in the first block");
    if (top == (UXTextView*)0 || low == (UXTextView*)0 || farAt < (i32)0)
        {
        win.close();
        return;
        }
    Range* r0 = top.selectedRange();
    composeCk(r0.loc == (i32)0 && r0.len == (i32)6, "...selected in its text view (read back from the view)");
    if (gComposeFindMark)
        {
        composeCk(gComposeFindMark(top.nativeWin, top.nativeNode, (i32)0) == (i32)2, "...marked as the current match natively");
        composeCk(gComposeFindMark(low.nativeWin, low.nativeNode, farAt) == (i32)1 && gComposeFindMark(low.nativeWin, low.nativeNode, farAt - (i32)3) == (i32)0,
                  "...the far matches marked too, the words between them not");
        }
    composeCk(f.findNext() == (i32)2 && dv.findMatchBlock() == farBlock, "next: the second, far down");
    Range* r1 = low.selectedRange();
    composeCk(r1.loc == farAt && r1.len == (i32)6, "...selected there (the NEEDLE)");
    composeCk(sv.scrollOffset > (i32)0, "...and the scroll view scrolled down to it");
    if (gComposeFindMark)
        {
        composeCk(gComposeFindMark(top.nativeWin, top.nativeNode, (i32)0) == (i32)1 && gComposeFindMark(low.nativeWin, low.nativeNode, farAt) == (i32)2,
                  "...the first no longer current, the second is");
        }
    f.findNext();
    composeCk(f.findNext() == (i32)4 && dv.findMatchBlock() == partBlock, "next twice: the part's first match");
    ComposeFindView* pv = (ComposeFindView*)dv.viewOfBlock((u32)partBlock);
    composeCk(pv.shown == (i32)0, "...the part told to show its match 0");
    composeCk(f.findNext() == (i32)5 && pv.shown == (i32)1 && f.findNext() == (i32)1 && dv.findMatchBlock() == (i32)0, "...its second, then round to the first");
    composeCk(f.findPrevious() == (i32)5, "previous from the first: the last");
    composeCk(f.find((u8*)"needle", true, true) == (i32)3, "match case: 3 (the top, the far lowercase one, the part's one)");
    f.clearFind();
    composeCk(f.matchCount() == (i32)0 && f.currentMatch() == (i32)0 && pv.cleared && top.matchCount() == (i32)0 && low.matchCount() == (i32)0,
              "clearFind: none, in every block and the part");
    if (gComposeFindMark)
        {
        composeCk(gComposeFindMark(top.nativeWin, top.nativeNode, (i32)0) == (i32)0, "...the native marks gone");
        }
    composeCk(f.find((u8*)"zebra", true, false) == (i32)0, "no match: 0");
    win.close();
    }

i32 composeChecks(UXApplication* app, callback framed i32(i32 handle, i32 node), bool snapshots)
    {
    gComposeFails = (i32)0;
    Stdio.printf("-- compose: a document in a scroll view\n");
    UXParts.add((UXPartKind*)new ComposeGreenKind());
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Compose", UXGeom.make((i16)0, (i16)0, (i16)380, (i16)480), content);
    app.addWindow(win);
    UXScrollView* sv = new UXScrollView();
    content.addSubview(sv, UXGeom.make((i16)10, (i16)150, (i16)360, (i16)200)); // fits a phone's width
    sv.setHidden(true); // as e3mail's form has it: shown once the message has a part
    UXButton* send = new UXButton();
    send.setTitle((u8*)"Send");
    content.addSubview(send, UXGeom.make((i16)10, (i16)362, (i16)360, (i16)60));
    UXDocView* dv = new UXDocView();
    sv.document().addSubview(dv, UXGeom.make((i16)0, (i16)0, (i16)340, (i16)100));
    dv.setDoc(UXDoc.fromHTML((u8*)"<p>e3test1 wrote:</p><p>A first paragraph of the reply, long enough to wrap onto a second line at this width, and a third.</p><p>A short line.</p><p>One more paragraph before the part, which wraps too, so the part sits low.</p>",
                             (UXHTMLViewDelegate*)0), true);
    win.tree.finalise();
    win.displayAll();
    UXTextView* last = (UXTextView* ?)dv.viewOfBlock(dv.doc().count() - (u32)1);
    if (last != (UXTextView*)0)
        {
        last.focusAt(true);
        }
    dv.insertPartAtCaret((u8*)"application/vnd.test.green");
    sv.setHidden(false);
    sv.setDocumentHeight((i32)dv.frame().h);
    win.tree.finalise();
    win.displayAll();
    dv.relayout(); // with the native measures
    sv.setDocumentHeight((i32)dv.frame().h);
    win.displayAll();
    composeBlocks(win, dv, framed, (u8*)"first");

    i32 j = (i32)-1;
    for (u32 i = (u32)0; i < dv.doc().count(); i = i + (u32)1)
        {
        if ((ComposeGreenView* ?)dv.viewOfBlock(i) != (ComposeGreenView*)0)
            {
            j = (i32)i;
            }
        }
    composeCk(j >= (i32)0, "the part is in the document");
    if (j >= (i32)0 && snapshots)
        {
        UXRect pf = dv.viewOfBlock((u32)j).frame();
        // scrolled so the part straddles the scroll view's bottom edge, at y 350 in the window
        i32 want = (i32)pf.y + (i32)pf.h / (i32)2 - (i32)200;
        sv.scrollTo(want > (i32)0 ? want : (i32)0);
        dv.selectPart(j);
        win.displayAll();
        i32 off = sv.scrollPx();
        UXImage* img = win.snapshot((UXRect*)0);
        i32 top = (i32)150 + (i32)pf.y - off;
        Stdio.printf("    (part at document y %d, h %d; scrolled %d: its top at window y %d, the scroll view's bottom at 350)\n", (i32)pf.y,
                     (i32)pf.h, off, top);
        i32 inside = (i32)0;
        i32 below = (i32)0;
        for (i32 x = (i32)16; img != (UXImage*)0 && x < (i32)346; x = x + (i32)1)
            {
            for (i32 y = top - (i32)4; y <= top; y = y + (i32)1) // the ring's top edge, just above the part
                {
                if (y > (i32)150 && y < (i32)350 && composeRingBlue(img.pixelRaw(x, y)))
                    {
                    inside = inside + (i32)1;
                    }
                }
            for (i32 y = (i32)351; y < (i32)362; y = y + (i32)1) // between the scroll view and the button
                {
                if (composeRingBlue(img.pixelRaw(x, y)))
                    {
                    below = below + (i32)1;
                    }
                }
            }
        Stdio.printf("    (ring pixels: %d along its top inside the scroll view, %d below the scroll view)\n", inside, below);
        composeCk(img != (UXImage*)0 && top > (i32)150 && top + (i32)pf.h > (i32)356, "the selected part runs past the scroll view's bottom edge");
        composeCk(inside > (i32)200, "...its ring shows inside the scroll view");
        composeCk(img != (UXImage*)0 && below == (i32)0, "...and none of it below the scroll view's edge");
        sv.scrollTo((i32)0);
        dv.selectPart((i32)-1);
        }

    dv.setFrame(UXGeom.make((i16)0, (i16)0, (i16)260, dv.frame().h));
    i32 nt = (i32)0;
    i32 right = (i32)0;
    for (u32 i = (u32)0; i < dv.doc().count(); i = i + (u32)1)
        {
        UXTextView* tv = (UXTextView* ?)dv.viewOfBlock(i);
        if (tv != (UXTextView*)0)
            {
            nt = nt + (i32)1;
            if ((i32)tv.frame().w == (i32)260 && ((i32)tv.frame().h == tv.contentHeight() || (i32)tv.frame().h == (i32)20))
                {
                right = right + (i32)1;
                }
            }
        }
    composeCk(nt > (i32)0 && right == nt, "a new width lays the blocks out at it at once, before any display");
    sv.setDocumentHeight((i32)dv.frame().h);
    win.displayAll();
    composeBlocks(win, dv, framed, (u8*)"narrower");
    // a part with a source of the app's own (a saved part, or one pasted from another document)
    Stdio.printf("-- a part inserted with its own source (insertPartAtCaretWithSource)\n");
    Data* saved = Data.withBytes((u8*)"saved part", (u32)10);
    u32 n0 = dv.doc().count();
    UXDocPart* sp = dv.insertPartAtCaretWithSource((u8*)"application/vnd.test.green", saved);
    composeCk(sp != (UXDocPart*)0 && String.withBytes(sp.source.bytes(), sp.source.length()).equals(String.withCString((u8*)"saved part")),
              "the part has the given source, not the kind's new one");
    composeCk(sp != (UXDocPart*)0 && sp.source != saved && sp.cid.cString()[0] != (u8)0, "...a copy of it, under a fresh content id");
    i32 at = (i32)-1;
    for (u32 i = (u32)0; i < dv.doc().count(); i = i + (u32)1)
        {
        if (dv.doc().blockAt(i).part == sp)
            {
            at = (i32)i;
            }
        }
    composeCk(sp != (UXDocPart*)0 && dv.doc().count() > n0 && at >= (i32)0 && dv.viewOfBlock((u32)at) != (UXView*)0,
              "...in the document at the caret, with its live view");
    UXDocPart* np = dv.insertPartAtCaretWithSource((u8*)"application/vnd.test.green", (Data*)0);
    composeCk(np != (UXDocPart*)0 && sp != (UXDocPart*)0 && !np.cid.equals(sp.cid), "no source: the kind's new one, another fresh content id");
    composeCk(dv.insertPartAtCaretWithSource((u8*)"application/vnd.test.nosuchkind", saved) == (UXDocPart*)0, "an unknown type: nil");
    // a layout that runs while a part view is being added (its attachTo starts something that lays the
    // window out) leaves the view alone: added once, one node, and the window still draws
    Stdio.printf("-- a layout while a part view is being added\n");
    UXParts.add((UXPartKind*)new ComposeReentryKind());
    gComposeReentry = dv;
    u32 subs0 = dv.subviews.count();
    UXDocPart* rp = dv.insertPartAtCaret((u8*)"application/vnd.test.reentry");
    gComposeReentry = (UXDocView*)0;
    UXView* rv = rp != (UXDocPart*)0 ? rp.view : (UXView*)0;
    i32 times = (i32)0;
    for (u32 i = (u32)0; i < dv.subviews.count(); i = i + (u32)1)
        {
        if ((UXView* ?)dv.subviews.get(i) == rv)
            {
            times = times + (i32)1;
            }
        }
    composeCk(rv != (UXView*)0 && rv.superview == (UXView*)dv && times == (i32)1,
              "the part view is under the document once, though the layout ran inside its attach");
    if (times == (i32)1)
        {
        dv.relayout();
        win.displayAll(); // with a node linked twice this never returns
        composeCk(rv.frame().h == (i16)80 && rv.frame().w > (i16)0, "...the next layout places it, and the window draws");
        }
    win.close();

    // a document given to a doc view before the view is in any window (setDoc used to never return)
    Stdio.printf("-- a document set before the doc view is in a window\n");
    UXDocView* early = new UXDocView();
    early.setDoc(UXDoc.fromHTML((u8*)"<p>Detached words here.</p><p>A second paragraph.</p>", (UXHTMLViewDelegate*)0), true);
    composeCk(early.doc() != (UXDoc*)0 && early.doc().count() > (u32)0, "setDoc returns on a doc view with no window");
    UXDocPart* ep = early.insertPartAtCaret((u8*)"application/vnd.test.green");
    composeCk(ep != (UXDocPart*)0, "...and a part goes in at the caret before it has one");
    UXView* content2 = new UXView();
    UXWindow* win2 = new UXWindow();
    win2.open((u8*)"Early", UXGeom.make((i16)0, (i16)0, (i16)380, (i16)360), content2);
    app.addWindow(win2);
    content2.addSubview(early, UXGeom.make((i16)10, (i16)10, (i16)340, (i16)300));
    win2.tree.finalise();
    win2.displayAll();
    early.relayout();
    win2.displayAll();
    i32 inTree = (i32)0;
    i32 green = (i32)-1;
    for (u32 i = (u32)0; i < early.doc().count(); i = i + (u32)1)
        {
        UXView* bv = early.viewOfBlock(i);
        if (bv != (UXView*)0 && bv.owner == win2.tree && bv.superview == (UXView*)early)
            {
            inTree = inTree + (i32)1;
            }
        if ((ComposeGreenView* ?)bv != (ComposeGreenView*)0)
            {
            green = (i32)i;
            }
        }
    composeCk(inTree == (i32)early.doc().count(), "attached: every block's view is in the window's tree, under the doc view");
    bool words = false; // the part went in at the caret, at the start, so the words are in the text after it
    for (u32 i = (u32)0; i < early.doc().count(); i = i + (u32)1)
        {
        UXTextView* et = (UXTextView* ?)early.viewOfBlock(i);
        if (et != (UXTextView*)0 && et.text().contains(String.withCString((u8*)"Detached words")))
            {
            words = true;
            }
        }
    composeCk(words, "...the text is there");
    if (green >= (i32)0 && snapshots)
        {
        UXRect gf = early.viewOfBlock((u32)green).absoluteFrame();
        UXImage* img2 = win2.snapshot((UXRect*)0);
        u32 px = img2 != (UXImage*)0 ? img2.pixelRaw((i32)gf.x + (i32)gf.w / (i32)2, (i32)gf.y + (i32)gf.h / (i32)2) : (u32)0;
        i32 r = (i32)((px >> (u32)16) & (u32)255);
        i32 g = (i32)((px >> (u32)8) & (u32)255);
        Stdio.printf("    (part at %d,%d %dx%d; its centre %08x)\n", (i32)gf.x, (i32)gf.y, (i32)gf.w, (i32)gf.h, px);
        composeCk(gf.w > (i16)0 && gf.h > (i16)0 && g > (i32)140 && r < (i32)90, "...and the part draws in the window");
        }
    else
        {
        composeCk(green >= (i32)0, "...and the part is laid out with the text");
        }
    win2.close();
    gComposeFails = gComposeFails + containerChecks(app); // container parts, on every backend
    gComposeFails = gComposeFails + dropChecks(app); // a document as a drop target, on every backend
    composeFindChecks(app);
    return gComposeFails;
    }
