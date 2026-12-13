// test_web_docview.xc — the caret across a document's blocks in a real browser (run_web_textview_doc.sh with
// TEST=test_web_docview; tools/web_docview.html plays the user with real key events on the editors): up
// with nowhere to go stays; down from the last line selects the part below, and down again goes into the
// text below; left at its start selects the part, up from it goes to the text above; Backspace at the
// start of the text below selects the part and Backspace again removes it, the text joined and the caret
// where they met; a key away from an edge is the editor's own.  With a part selected the focus has left
// the editors, and the page's real keys (at whatever has the focus) come to the toolkit.
#import <Stdio.xc>
#import "UXWebDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXDocView.xc"
#import "docview_compose_body.xc"
#import "docview_selection_body.xc"
// the compose checks' probe: the editor's own border or scroller, as the page computes its style
// a find's mark in the page's editor (a host import is wrapped: on wasm32 a callback cannot hold one)
i32 webFindMark(i32 handle, i32 node, i32 at)
    {
    return ux_tv_test_find_mark(handle, node, at);
    }
i32 webFramed(i32 handle, i32 node)
    {
    return ux_tv_test_framed(handle, node);
    }
UXApplication* gTheApp;
UXWindow* gWin;
i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
UXEvent* keyEv(u16 k)
    {
    UXEvent* e = new UXEvent();
    e.key = k;
    return e;
    }
bool has(u8* s, u8* sub)
    {
    for (i32 i = (i32)0; s[i] != (u8)0; i = i + (i32)1)
        {
        i32 j = (i32)0;
        while (sub[j] != (u8)0 && s[i + j] == sub[j])
            {
            j = j + (i32)1;
            }
        if (sub[j] == (u8)0)
            {
            return true;
            }
        }
    return false;
    }
UXImage* swatch(i32 w, i32 h, u32 argb)
    {
    UXImage* im = UXImage.make(w, h);
    for (i32 i = (i32)0; i < w * h; i = i + (i32)1)
        {
        im.px[i] = argb;
        }
    return im;
    }
class Store : Object<UXHTMLViewDelegate>
    {
    UXHTMLResource* htmlViewResource(UXHTMLView* v, u8* url)
        {
        UXHTMLResource* r = new UXHTMLResource();
        r.mimeType = (u8*)"image/png";
        if (has(url, (u8*)"cid:n1@x"))
            {
            r.bytes = Data.withBytes((u8*)"a note", (u32)6);
            r.mimeType = (u8*)"application/vnd.e3.note";
            }
        else if (has(url, (u8*)"cid:u1@x"))
            {
            r.bytes = Data.withBytes((u8*)"??", (u32)2);
            }
        else if (has(url, (u8*)"cid:u1.pic@x"))
            {
            r.bytes = UXPngEncode.encode(swatch((i32)50, (i32)25, (u32)$FF00AA00));
            }
        else if (has(url, (u8*)"cid:img@x"))
            {
            r.bytes = UXPngEncode.encode(swatch((i32)100, (i32)50, (u32)$FF0000FF));
            }
        else
            {
            return (UXHTMLResource*)0;
            }
        return r;
        }
    }
// a part kind drawn as a solid orange box
class NoteView : UXView
    {
    void drawRect(UXGraphics* g, UXRect d)
        {
        g.fillRectRGB(self.bounds(), (i32)255, (i32)128, (i32)0);
        }
    }
class NoteKind : Object<UXPartKind>
    {
    u8* partType(void)
        {
        return (u8*)"application/vnd.e3.note";
        }
    u8* partName(void)
        {
        return (u8*)"Note";
        }
    UXView* makePartView(Data* source, bool editable)
        {
        return new NoteView();
        }
    }
// a part that takes the keyboard and Tab itself (a sheet): counts its Tabs, passes other keys on
class GridView : UXView
    {
    i32 tabs;
    bool acceptsFirstResponder(void)
        {
        return true;
        }
    bool takesTabKey(void)
        {
        return true;
        }
    void keyDown(UXEvent* e)
        {
        if ((e.key & (u16)UX_KEY_ASCII) == (u16)UX_KEY_TAB && ((u16)e.modifiers & (u16)UX_MOD_CTRL) == (u16)0)
            {
            tabs = tabs + (i32)1;
            return;
            }
        super.keyDown(e);
        }
    }
class GridKind : Object<UXPartKind>
    {
    u8* partType(void)
        {
        return (u8*)"application/vnd.e3.grid";
        }
    u8* partName(void)
        {
        return (u8*)"Grid";
        }
    UXView* makePartView(Data* source, bool editable)
        {
        return new GridView();
        }
    }
// the document, with each edge report and each key it takes driving the test's next step
class Doc : UXDocView
    {
    i32 step;
    i32 shifts;       // Shift-Right presses counted in the selection steps
    UXDocPart* part;  // the part as first made, to see the same one come back
    UXView* partView;
    // each change the document makes (an undo or redo among them) drives the undo steps
    void fireChange(void)
        {
        super.fireChange();
        if (step == (i32)9)
            {
            UXDoc* d = self.doc();
            ck(d.count() == (u32)3 && d.blockAt((u32)1).part == part && self.viewOfBlock((u32)1) == partView,
               "the command key with Z on an editor: the removed part comes back, the same part and its view");
            ck(d.blockAt((u32)0).text.text().equals(String.withCString((u8*)"Hi Bob,")) && d.blockAt((u32)2).text.text().equals(String.withCString((u8*)"Alice")),
               "...and the text either side as it was");
            step = (i32)10;
            Stdio.printf("STEP histredo\n");
            }
        else if (step == (i32)10)
            {
            ck(self.doc().count() == (u32)1, "the browser's redo (a historyRedo input): the part removed again");
            step = (i32)11;
            Stdio.printf("STEP undo0\n");
            }
        else if (step == (i32)11)
            {
            ck(self.doc().count() == (u32)3, "undone again: the part back");
            step = (i32)12;
            self.goTo((i32)1, false); // the part selected: the focus leaves the editors
            Stdio.printf("STEP partredo\n");
            }
        else if (step == (i32)12)
            {
            ck(self.doc().count() == (u32)1, "Shift with the command key and Z on a selected part (a real key where the focus is): the removal redone");
            // into a part and out again with Control-Tab; Tab is the part's own
            step = (i32)13;
            self.setDoc(UXDoc.fromHTML((u8*)"<p>Before</p><img src=\"cid:n1.pic@x\" width=\"300\" height=\"120\" alt=\"Grid\" data-e3-part=\"cid:n1@x\" data-e3-type=\"application/vnd.e3.grid\"><p>After</p>",
                                       (UXHTMLViewDelegate*)new Store()), true);
            gWin.tree.finalise();
            gWin.displayAll();
            Stdio.printf("STEP ctab0\n"); // the page presses Control-Tab in the first editor
            }
        }
    GridView* grid(void)
        {
        return (GridView* ?)self.viewOfBlock((u32)1);
        }
    bool textViewEdge(UXTextView* tv, i32 edge)
        {
        bool took = super.textViewEdge(tv, edge);
        Stdio.printf("EDGE %d at step %d: took %d, part %d\n", edge, step, took ? (i32)1 : (i32)0, selectedPart);
        if (step == (i32)19)
            {
            ck(edge == (i32)UX_TV_EDGE_EXTEND_RIGHT && took && self.isSpanning() && self.spanHasPart((i32)1),
               "Shift-Right at the selection's end (a real key on the editor): it goes on over the part");
            step = (i32)20;
            shifts = (i32)0;
            Stdio.printf("STEP shiftR6\n"); // six more where the focus now is: one into the text below, five over "Alice"
            }
        else if (step == (i32)13)
            {
            ck(edge == (i32)UX_TV_EDGE_NEXT_PART && took && self.grid() != (GridView*)0 && gWin.firstResponder == (UXResponder*)self.grid(),
               "Control-Tab from the text: the part's view has the keyboard");
            step = (i32)14;
            Stdio.printf("STEP gtab\n"); // the page checks the canvas has the focus, presses Tab then Control-Tab there
            }
        else if (step == (i32)15)
            {
            ck(edge == (i32)UX_TV_EDGE_PREVIOUS_PART && took && gWin.firstResponder == (UXResponder*)self.grid(),
               "Shift-Control-Tab from the text after it: back into the part");
            step = (i32)16;
            Stdio.printf("STEP gesc\n");
            }
        else if (step == (i32)1)
            {
            ck(edge == (i32)UX_TV_EDGE_UP && !took && selectedPart == (i32)-1, "up from the first block's first line: nowhere to go");
            step = (i32)2;
            Stdio.printf("STEP down0\n");
            }
        else if (step == (i32)2)
            {
            ck(edge == (i32)UX_TV_EDGE_DOWN && selectedPart == (i32)1 && gWin.firstResponder == (UXResponder*)self, "down from the last line: the part below is selected");
            step = (i32)3;
            Stdio.printf("STEP partdown\n"); // the page checks the focus left the editor and presses Down where it is
            }
        else if (step == (i32)4)
            {
            ck(edge == (i32)UX_TV_EDGE_LEFT && selectedPart == (i32)1, "left at its start: the part above is selected");
            step = (i32)5;
            Stdio.printf("STEP partup\n");
            }
        else if (step == (i32)6)
            {
            ck(edge == (i32)UX_TV_EDGE_BACKSPACE && selectedPart == (i32)1, "Backspace at the start of the text below a part selects the part");
            step = (i32)7;
            Stdio.printf("STEP partback\n");
            }
        else if (step == (i32)8)
            {
            // the page pressed left in the middle (no edge, nothing reported), then down on the last line
            ck(edge == (i32)UX_TV_EDGE_DOWN && !took, "down on the last line of the last block: nowhere to go");
            step = (i32)9;
            Stdio.printf("STEP undo0\n"); // on to undo: the removal taken back
            }
        return took;
        }
    // a real key pressed with a part selected: the page's, at whatever has the focus, come to the toolkit
    void keyDown(UXEvent* e)
        {
        super.keyDown(e);
        Stdio.printf("KEY %x at step %d: part %d\n", (u32)e.key, step, selectedPart);
        UXTextView* k0 = (UXTextView*)self.viewOfBlock((u32)0);
        bool ctrl = ((u16)e.modifiers & (u16)UX_MOD_CTRL) != (u16)0;
        if (step == (i32)14 && (e.key & (u16)UX_KEY_ASCII) == (u16)UX_KEY_TAB && ctrl)
            {
            // the Tab before it stayed in the part; this one climbed to the document
            ck(self.grid().tabs == (i32)1, "Tab in the part is the part's own");
            ck(gWin.firstResponder == (UXResponder*)self.viewOfBlock((u32)2), "Control-Tab in the part: out to the text after it");
            step = (i32)15;
            Stdio.printf("STEP sctab2\n");
            }
        else if (step == (i32)16 && e.key == (u16)UX_KEY_ESCAPE)
            {
            ck(gWin.firstResponder == (UXResponder*)self.viewOfBlock((u32)2), "Escape in the part: out to the text after it");
            step = (i32)17;
            self.goTo((i32)1, false);
            Stdio.printf("STEP gret\n");
            }
        else if (step == (i32)17 && (e.key & (u16)UX_KEY_ASCII) == (u16)13)
            {
            ck(gWin.firstResponder == (UXResponder*)self.grid(), "a selected part: Return takes it into the part");
            step = (i32)18; // (the checks' own keys pass through here unanswered)
            gFails = gFails + selectionChecks(gApp, gWin, (UXDocView*)self, (u8*)"application/vnd.e3.grid", (callback i32(i32 handle, i32 node))0);
            // on to a selection across blocks
            step = (i32)19;
            self.setDoc(UXDoc.fromHTML((u8*)"<p>Hello world</p><img src=\"cid:n1.pic@x\" width=\"300\" height=\"120\" alt=\"Note\" data-e3-part=\"cid:n1@x\" data-e3-type=\"application/vnd.e3.note\"><p>Alice Smith</p>",
                                       (UXHTMLViewDelegate*)new Store()), true);
            gWin.tree.finalise();
            gWin.displayAll();
            UXTextView* s0 = (UXTextView*)self.viewOfBlock((u32)0);
            s0.focusAt(false);
            s0.setSelectedRange(Range.make((i32)6, (i32)5)); // "world"
            Stdio.printf("STEP shiftR0\n"); // the page presses Shift-Right on the editor, at that selection's end
            }
        else if (step == (i32)20 && e.key == (u16)UX_KEY_RIGHT)
            {
            shifts = shifts + (i32)1;
            if (shifts == (i32)6)
                {
                UXTextView* s0 = (UXTextView*)self.viewOfBlock((u32)0);
                UXTextView* s2 = (UXTextView*)self.viewOfBlock((u32)2);
                ck(s0.selectedRange().loc == (i32)6 && s0.selectedRange().len == (i32)5 && s2.selectedRange().loc == (i32)0 && s2.selectedRange().len == (i32)5,
                   "...Shift-Right on into the text below (real keys where the focus is): each block shows its share selected");
                // (no clipboard check here: the web's clipboard is written, and a page cannot read it back)
                step = (i32)21;
                Stdio.printf("STEP partback\n"); // Backspace where the focus is
                }
            }
        else if (step == (i32)21 && e.key == (u16)UX_KEY_BACKSPACE)
            {
            gWin.displayAll();
            UXDoc* sd = self.doc();
            ck(!self.isSpanning() && sd.count() == (u32)1 && sd.blockAt((u32)0).text.text().equals(String.withCString((u8*)"Hello  Smith")),
               "Backspace takes the span out: the text either side joined, the part gone");
            UXTextView* sj = (UXTextView*)self.viewOfBlock((u32)0);
            ck(gWin.firstResponder == (UXResponder*)sj && sj.selectedRange().loc == (i32)6, "...the caret at the join");
            self.undo();
            gWin.displayAll();
            ck(self.doc().count() == (u32)3 && self.doc().blockAt((u32)2).text.text().equals(String.withCString((u8*)"Alice Smith")), "Undo: the span comes back, part and all");
            self.selectAll();
            step = (i32)22;
            Stdio.printf("STEP typeX\n");
            }
        else if (step == (i32)22 && (e.key & (u16)UX_KEY_ASCII) == (u16)88)
            {
            gWin.displayAll();
            ck(self.doc().count() == (u32)1 && self.doc().blockAt((u32)0).text.text().equals(String.withCString((u8*)"X")),
               "Select All, then typing (a real key): the whole document replaced by what is typed");
            step = (i32)23;
            if (ux_tv_available() != (i32)0)
                {
                gComposeFindMark = &webFindMark; // the page's editors mark a find's matches
                }
            gFails = gFails + composeChecks(gTheApp, &webFramed, true);
            Stdio.printf(gFails == (i32)0 ? "PASS: the caret across a document's blocks (web)\n" : "FAIL: %d check(s)\n", gFails);
            gTheApp.stop();
            }
        else if (step == (i32)3 && e.key == (u16)UX_KEY_DOWN)
            {
            UXTextView* k2 = (UXTextView*)self.viewOfBlock((u32)2);
            ck(selectedPart == (i32)-1 && gWin.firstResponder == (UXResponder*)k2 && k2.selectedRange().loc == (i32)0, "down again (a real key): into the text below, at its start");
            step = (i32)4;
            Stdio.printf("STEP left2\n");
            }
        else if (step == (i32)5 && e.key == (u16)UX_KEY_UP)
            {
            ck(selectedPart == (i32)-1 && gWin.firstResponder == (UXResponder*)k0 && k0.selectedRange().loc == k0.length(), "up from the part (a real key): the text above, at its end");
            step = (i32)6;
            Stdio.printf("STEP back2\n");
            }
        else if (step == (i32)7 && e.key == (u16)UX_KEY_BACKSPACE)
            {
            gWin.displayAll();
            UXDoc* d = self.doc();
            UXTextView* kj = (UXTextView*)self.viewOfBlock((u32)0);
            ck(d.count() == (u32)1 && d.blockAt((u32)0).text.text().equals(String.withCString((u8*)"Hi Bob,\nAlice")), "...and a real Backspace removes it, the text either side joined");
            ck(gWin.firstResponder == (UXResponder*)kj && kj.selectedRange().loc == (i32)7, "...with the caret where the two met");
            step = (i32)8;
            Stdio.printf("STEP mid\n");
            }
        }
    }
class Starter : Object<UXApplicationDelegate>
    {
    i32 applicationDidStart(UXApplication* a)
        {
        return (i32)0;
        }
    }
void main(void)
    {
    UXWebDriver* wd = new UXWebDriver();
    gDriver = wd;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    gApp = app;
    gTheApp = app;
    UXParts.add((UXPartKind*)new NoteKind());
    UXParts.add((UXPartKind*)new GridKind());
    UXParts.add((UXPartKind*)new SelFormKind());
    UXWindow* win = new UXWindow();
    gWin = win;
    win.open((u8*)"Doc", UXGeom.make((i16)0, (i16)0, (i16)500, (i16)500), new UXView());
    app.addWindow(win);
    Doc* dv = new Doc();
    win.contentView.addSubview(dv, UXGeom.make((i16)10, (i16)10, (i16)480, (i16)100));
    dv.setDoc(UXDoc.fromHTML((u8*)"<p>Hi Bob,</p><img src=\"cid:n1.pic@x\" width=\"300\" height=\"120\" alt=\"Note\" data-e3-part=\"cid:n1@x\" data-e3-type=\"application/vnd.e3.note\"><p>Alice</p>",
                             (UXHTMLViewDelegate*)new Store()), true);
    win.tree.finalise();
    win.displayAll();
    UXTextView* k0 = (UXTextView*)dv.viewOfBlock((u32)0);
    ck(k0.isNative(), "the text blocks are editors on the page");
    dv.part = dv.doc().blockAt((u32)1).part;
    dv.partView = dv.part.view;
    dv.step = (i32)1;
    Stdio.printf("STEP up0\n");
    app.setDelegate(new Starter());
    app.run(); // until the last step stops it
    if (dv.step != (i32)23)
        {
        Stdio.printf("FAIL: stopped at step %d\n", dv.step);
        }
    }
