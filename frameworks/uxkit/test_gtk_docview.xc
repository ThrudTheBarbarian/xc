// test_gtk_docview.xc — a document of rich text with live parts on GTK 4 (UXDocView, run_gtk_linux.sh
// test_gtk_docview): the blocks stand one under another, each text block native and as tall as its text;
// and the caret moves across them as real keys move it: up with nowhere to go stays, down from the last
// line selects the part below, down again goes into the text below, left at its start selects the part,
// up from the part goes to the text above at its end, and Backspace at the start of the text below a part
// selects it, then removes it, the text either side joined and the caret where they met.
#import <Stdio.xc>
#import "UXGtkDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXDocView.xc"
#import "docview_compose_body.xc"
#import "docview_selection_body.xc"
extern i32 ux_gtk_test_textview_framed(i32 handle, i32 node);
extern void ux_gtk_pump();
extern void ux_gtk_test_textview_edge_key(i32 handle, i32 node, i32 keyval);
extern void ux_gtk_test_window_key(i32 handle, i32 keyval);
extern i32 ux_gtk_test_focus_is_textview(i32 handle);
extern i32 ux_gtk_test_focus(i32 handle, i32 node);
// a native entry given GTK's focus (the main loop run), as a click into it gives it
i32 gtkFieldFocus(i32 handle, i32 node)
    {
    return ux_gtk_test_focus(handle, node);
    }
extern void ux_gtk_test_textview_type(i32 handle, i32 node, u8* text);
extern i32 ux_gtk_test_textview_key(i32 handle, i32 node, i32 key, i32 shift);
extern void ux_gtk_test_window_key_mods(i32 handle, i32 keyval, i32 shift);
extern void ux_gtk_test_key_mods(i32 handle, i32 keyval, i32 mods);
extern void ux_gtk_test_window_key_shift(i32 handle, i32 keyval);
i32 usleep(u32 us);
void settle(void)
    {
    for (i32 i = (i32)0; i < (i32)10; i = i + (i32)1)
        {
        ux_gtk_pump();
        usleep((u32)20000);
        }
    }
#define K_UP $FF52
#define K_DOWN $FF54
#define K_LEFT $FF51
#define K_BACKSPACE $FF08
#define K_TAB $FF09
#define K_LEFT_TAB $FE20
#define K_ESCAPE $FF1B
#define K_RETURN $FF0D
#define K_RIGHT $FF53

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
class Hears : Object<UXDocViewDelegate>
    {
    i32 changes;
    i32 heights;
    void docDidChange(UXDocView* v)
        {
        changes = changes + (i32)1;
        }
    void docHeightDidChange(UXDocView* v, i32 h)
        {
        heights = heights + (i32)1;
        }
    }
void main(void)
    {
    UXGtkDriver* d = new UXGtkDriver();
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    if (!d.boot(&sw, &sh))
        {
        Stdio.printf("SKIP: no display\n");
        return;
        }
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)d);
    gApp = app;
    UXParts.add((UXPartKind*)new NoteKind());
    UXParts.add((UXPartKind*)new GridKind());
    UXParts.add((UXPartKind*)new SelFormKind());
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Doc", UXGeom.make((i16)0, (i16)0, (i16)500, (i16)500), content);
    app.addWindow(win);
    UXDocView* dv = new UXDocView();
    content.addSubview(dv, UXGeom.make((i16)10, (i16)10, (i16)480, (i16)100));
    dv.setDoc(UXDoc.fromHTML((u8*)"<p>Hi Bob,</p><img src=\"cid:n1.pic@x\" width=\"300\" height=\"120\" alt=\"Note\" data-e3-part=\"cid:n1@x\" data-e3-type=\"application/vnd.e3.note\"><p>Alice</p>",
                             (UXHTMLViewDelegate*)new Store()), true);
    win.tree.finalise();
    win.displayAll();
    settle();
    UXTextView* k0 = (UXTextView*)dv.viewOfBlock((u32)0);
    UXTextView* k2 = (UXTextView*)dv.viewOfBlock((u32)2);
    ck(k0.isNative() && k2.isNative(), "the text blocks are GtkTextViews");
    UXRect f0 = k0.frame();
    UXRect f1 = dv.viewOfBlock((u32)1).frame();
    ck((i32)f0.h == k0.contentHeight() && (i32)f1.y == (i32)f0.y + (i32)f0.h + (i32)UX_DOC_GAP && (i32)f1.w == (i32)dv.frame().w,
       "the blocks stand one under another, the text as tall as its text, the live part the document's width");
    k0.focusAt(true);
    settle();
    ux_gtk_test_textview_edge_key(win.handle, (i32)k0.index, (i32)K_UP);
    ck(dv.selectedPart == (i32)-1, "up from the first block's first line: nowhere to go, the text view keeps it");
    ux_gtk_test_textview_edge_key(win.handle, (i32)k0.index, (i32)K_DOWN);
    ck(dv.selectedPart == (i32)1 && win.firstResponder == (UXResponder*)dv, "down from the last line: the part below is selected");
    ck(ux_gtk_test_focus_is_textview(win.handle) == (i32)0, "...and the native focus leaves the text view, so real keys come to the toolkit");
    ux_gtk_test_window_key(win.handle, (i32)K_DOWN);
    settle();
    ck(dv.selectedPart == (i32)-1 && win.firstResponder == (UXResponder*)k2 && k2.selectedRange().loc == (i32)0, "down again (a real key): into the text below, at its start");
    ck(ux_gtk_test_focus_is_textview(win.handle) == (i32)1, "...which has the native focus again");
    ux_gtk_test_textview_edge_key(win.handle, (i32)k2.index, (i32)K_LEFT);
    ck(dv.selectedPart == (i32)1, "left at its start: the part above is selected");
    ux_gtk_test_window_key(win.handle, (i32)K_UP);
    settle();
    ck(dv.selectedPart == (i32)-1 && win.firstResponder == (UXResponder*)k0 && k0.selectedRange().loc == k0.length(), "up from the part: the text above, at its end");
    k2.focusAt(false);
    settle();
    ux_gtk_test_textview_edge_key(win.handle, (i32)k2.index, (i32)K_BACKSPACE);
    ck(dv.selectedPart == (i32)1, "Backspace at the start of the text below a part selects the part");
    ux_gtk_test_window_key(win.handle, (i32)K_BACKSPACE); // a real Backspace: to the toolkit, not the text view
    win.displayAll();
    settle();
    UXDoc* kd = dv.doc();
    UXTextView* kj = (UXTextView*)dv.viewOfBlock((u32)0);
    ck(kd.count() == (u32)1 && kd.blockAt((u32)0).text.text().equals(String.withCString((u8*)"Hi Bob,\nAlice")), "...and Backspace again removes it, the text either side joined");
    ck(win.firstResponder == (UXResponder*)kj && kj.selectedRange().loc == (i32)7, "...with the caret where the two met");
    // not at an edge: the key is the view's own
    kj.setSelectedRange(Range.make((i32)3, (i32)0));
    settle();
    ux_gtk_test_textview_edge_key(win.handle, (i32)kj.index, (i32)K_LEFT);
    settle();
    ck(kj.selectedRange().loc == (i32)2 && dv.selectedPart == (i32)-1, "left in the middle of the text: the view moves its caret, the document does nothing");
    // undo: typing and the document's own changes in one history, through the keys GTK delivers
    dv.setDoc(UXDoc.fromHTML((u8*)"<p>Hi Bob,</p><img src=\"cid:n1.pic@x\" width=\"300\" height=\"120\" alt=\"Note\" data-e3-part=\"cid:n1@x\" data-e3-type=\"application/vnd.e3.note\"><p>Alice</p>",
                             (UXHTMLViewDelegate*)new Store()), true);
    win.tree.finalise();
    win.displayAll();
    settle();
    UXDocPart* u1 = dv.doc().blockAt((u32)1).part;
    UXView* u1view = u1.view;
    UXTextView* u2 = (UXTextView*)dv.viewOfBlock((u32)2);
    u2.focusAt(true);
    settle();
    ux_gtk_test_textview_type(win.handle, (i32)u2.index, (u8*)" Smith");
    settle();
    ck(u2.text().equals(String.withCString((u8*)"Alice Smith")) && dv.canUndo(), "undo: typing goes into the document's history");
    u2.focusAt(false);
    settle();
    ux_gtk_test_textview_edge_key(win.handle, (i32)u2.index, (i32)K_BACKSPACE);
    ux_gtk_test_window_key(win.handle, (i32)K_BACKSPACE);
    win.displayAll();
    settle();
    ck(dv.doc().count() == (u32)1 && dv.doc().blockAt((u32)0).text.text().equals(String.withCString((u8*)"Hi Bob,\nAlice Smith")), "...a part removed with Backspace, the text joined");
    UXTextView* uj = (UXTextView*)dv.viewOfBlock((u32)0);
    ux_gtk_test_textview_key(win.handle, (i32)uj.index, (i32)'z', (i32)0);
    win.displayAll();
    settle();
    UXDoc* ud = dv.doc();
    ck(ud.count() == (u32)3 && ud.blockAt((u32)1).part == u1 && dv.viewOfBlock((u32)1) == u1view,
       "Control-Z in the text: the part comes back, the same part and its live view");
    ck(ud.blockAt((u32)0).text.text().equals(String.withCString((u8*)"Hi Bob,")) && ud.blockAt((u32)2).text.text().equals(String.withCString((u8*)"Alice Smith")),
       "...and the text either side as it was");
    UXTextView* ut = (UXTextView*)dv.viewOfBlock((u32)2);
    ux_gtk_test_textview_key(win.handle, (i32)ut.index, (i32)'z', (i32)0);
    settle();
    ck(dv.doc().blockAt((u32)2).text.text().equals(String.withCString((u8*)"Alice")), "Control-Z again: the typing before it is taken back");
    ux_gtk_test_textview_key(win.handle, (i32)ut.index, (i32)'z', (i32)1);
    settle();
    ck(dv.doc().blockAt((u32)2).text.text().equals(String.withCString((u8*)"Alice Smith")), "Shift-Control-Z: the typing again");
    ux_gtk_test_textview_key(win.handle, (i32)ut.index, (i32)'y', (i32)0);
    win.displayAll();
    settle();
    ck(dv.doc().count() == (u32)1, "Control-Y: the part removed again");
    dv.undo();
    win.displayAll();
    settle();
    ck(dv.doc().count() == (u32)3, "undone again: three blocks");
    dv.goTo((i32)1, false); // the part selected: the native focus leaves the text views
    settle();
    ux_gtk_test_window_key(win.handle, (i32)K_BACKSPACE);
    win.displayAll();
    settle();
    ck(dv.doc().count() == (u32)1, "a selected part removed with a real Backspace");
    dv.goTo((i32)0, true);
    settle();
    dv.selectPart((i32)-1);
    ux_gtk_test_textview_key(win.handle, (i32)((UXTextView*)dv.viewOfBlock((u32)0)).index, (i32)'z', (i32)0);
    win.displayAll();
    settle();
    ck(dv.doc().count() == (u32)3, "...and Control-Z brings it back");
    dv.goTo((i32)1, false);
    settle();
    ux_gtk_test_window_key_mods(win.handle, (i32)'z', (i32)1);
    win.displayAll();
    settle();
    ck(dv.doc().count() == (u32)1, "Shift-Control-Z on a selected part (the window's keys): the removal redone");
    // into a part and out again with Control-Tab; Tab is the part's own
    dv.setDoc(UXDoc.fromHTML((u8*)"<p>Before</p><img src=\"cid:n1.pic@x\" width=\"300\" height=\"120\" alt=\"Grid\" data-e3-part=\"cid:n1@x\" data-e3-type=\"application/vnd.e3.grid\"><p>After</p>",
                             (UXHTMLViewDelegate*)new Store()), true);
    win.tree.finalise();
    win.displayAll();
    settle();
    GridView* grid = (GridView* ?)dv.viewOfBlock((u32)1);
    UXTextView* g0 = (UXTextView*)dv.viewOfBlock((u32)0);
    UXTextView* g2 = (UXTextView*)dv.viewOfBlock((u32)2);
    g0.focusAt(true);
    settle();
    ux_gtk_test_key_mods(win.handle, (i32)K_TAB, (i32)2); // Control-Tab, at the focused text view
    settle();
    ck(grid != (GridView*)0 && win.firstResponder == (UXResponder*)grid && ux_gtk_test_focus_is_textview(win.handle) == (i32)0,
       "Control-Tab from the text: the part's view has the keyboard (no text view has GTK's focus)");
    ux_gtk_test_key_mods(win.handle, (i32)K_TAB, (i32)0); // Tab
    settle();
    ck(grid.tabs == (i32)1 && win.firstResponder == (UXResponder*)grid, "Tab in the part is the part's own");
    ux_gtk_test_key_mods(win.handle, (i32)K_TAB, (i32)2);
    settle();
    ck(win.firstResponder == (UXResponder*)g2 && ux_gtk_test_focus_is_textview(win.handle) == (i32)1, "Control-Tab in the part: out to the text after it");
    ux_gtk_test_key_mods(win.handle, (i32)K_LEFT_TAB, (i32)3); // Shift-Control-Tab, as GTK names it
    settle();
    ck(win.firstResponder == (UXResponder*)grid, "Shift-Control-Tab from the text after it: back into the part");
    ux_gtk_test_key_mods(win.handle, (i32)K_ESCAPE, (i32)0);
    settle();
    ck(win.firstResponder == (UXResponder*)g2, "Escape in the part: out to the text after it");
    dv.goTo((i32)1, false);
    settle();
    ux_gtk_test_key_mods(win.handle, (i32)K_RETURN, (i32)0);
    settle();
    ck(win.firstResponder == (UXResponder*)grid, "a selected part: Return takes it into the part");
    gFails = gFails + selectionChecks(app, win, dv, (u8*)"application/vnd.e3.grid", &gtkFieldFocus);
    // a selection across blocks, with keys as GTK delivers real ones
    dv.setDoc(UXDoc.fromHTML((u8*)"<p>Hello world</p><img src=\"cid:n1.pic@x\" width=\"300\" height=\"120\" alt=\"Note\" data-e3-part=\"cid:n1@x\" data-e3-type=\"application/vnd.e3.note\"><p>Alice Smith</p>",
                             (UXHTMLViewDelegate*)new Store()), true);
    win.tree.finalise();
    win.displayAll();
    settle();
    UXTextView* s0 = (UXTextView*)dv.viewOfBlock((u32)0);
    UXTextView* s2 = (UXTextView*)dv.viewOfBlock((u32)2);
    s0.focusAt(false);
    settle();
    s0.setSelectedRange(Range.make((i32)6, (i32)5)); // "world"
    ux_gtk_test_window_key_shift(win.handle, (i32)K_RIGHT); // Shift-Right at the selection's end, to the focused text view
    win.displayAll();
    settle();
    ck(dv.isSpanning() && dv.spanHasPart((i32)1) && ux_gtk_test_focus_is_textview(win.handle) == (i32)0,
       "Shift-Right at the selection's end: it goes on over the part, no text view keeps the focus");
    for (i32 r = (i32)0; r < (i32)6; r = r + (i32)1) // one step into the text below, five over "Alice"
        {
        ux_gtk_test_window_key_shift(win.handle, (i32)K_RIGHT);
            }
    win.displayAll();
    settle();
    ck(s0.selectedRange().loc == (i32)6 && s0.selectedRange().len == (i32)5 && s2.selectedRange().loc == (i32)0 && s2.selectedRange().len == (i32)5,
       "...Shift-Right on into the text below: each block shows its share selected");
    ux_gtk_test_window_key_mods(win.handle, (i32)'c', (i32)0); // Control-C
    settle();
    u8* cp = UXPasteboard.general().text();
    Stdio.printf("  (copied: '%s')\n", cp != (u8*)0 ? cp : (u8*)"-");
    ck(cp != (u8*)0 && has(cp, (u8*)"world") && has(cp, (u8*)"a note") && has(cp, (u8*)"Alice") && !has(cp, (u8*)"Smith"),
       "Control-C copies the span: the text and the part as words");
    ux_gtk_test_window_key(win.handle, (i32)K_BACKSPACE);
    win.displayAll();
    settle();
    UXDoc* sd = dv.doc();
    ck(!dv.isSpanning() && sd.count() == (u32)1 && sd.blockAt((u32)0).text.text().equals(String.withCString((u8*)"Hello  Smith")),
       "Backspace takes the span out: the text either side joined, the part gone");
    UXTextView* sj = (UXTextView*)dv.viewOfBlock((u32)0);
    ck(sj.selectedRange().loc == (i32)6 && ux_gtk_test_focus_is_textview(win.handle) == (i32)1, "...the caret at the join, the text view focused again");
    dv.undo();
    win.displayAll();
    settle();
    ck(dv.doc().count() == (u32)3 && dv.doc().blockAt((u32)2).text.text().equals(String.withCString((u8*)"Alice Smith")), "Undo: the span comes back, part and all");
    dv.selectAll();
    settle();
    ux_gtk_test_window_key(win.handle, (i32)'X');
    win.displayAll();
    settle();
    ck(dv.doc().count() == (u32)1 && dv.doc().blockAt((u32)0).text.text().equals(String.withCString((u8*)"X")), "Select All, then typing: the whole document replaced by what is typed");
    gComposeFindMark = &ux_gtk_test_textview_mark_at;
    gDropStepEndsUnheld = true; // GTK's step ends at once with no button held
    gFails = gFails + composeChecks(app, &ux_gtk_test_textview_framed, true);
    Stdio.printf(gFails == (i32)0 ? "PASS: documents with live parts (GTK)\n" : "FAIL: %d check(s)\n", gFails);
    }
