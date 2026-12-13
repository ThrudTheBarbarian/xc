// test_android_docview.xc — a document of rich text with live parts on Android (UXDocView,
// run_android_docview.sh):
// the blocks stand one under another, a text block native at the view's width and its text's height,
// a part its kind knows in its box, a part no kind knows as its picture, the reader's text read-only.
// Composing, the caret crosses the blocks as the EditText reports its edges (a hardware key press, the
// soft keyboard's Backspace through its input connection): down onto a part and into the text below, left onto it, up into the text
// above; Backspace at a text's start selects the part before it and Backspace again removes it, the
// caret where the two sides met.
#import <Stdio.xc>
#import "UXAndroidDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXDocView.xc"
#import "docview_compose_body.xc"
#import "docview_selection_body.xc"
i32 ux_and_test_focus(i32 handle, i32 node);
// a native EditText given the focus, as a tap into it gives it
i32 andFieldFocus(i32 handle, i32 node)
    {
    return ux_and_test_focus(handle, node);
    }
extern i32 ux_and_test_textview_framed(i32 handle, i32 node);
i32 andFramed(i32 handle, i32 node)
    {
    return ux_and_test_textview_framed(handle, node);
    }
extern i32 ux_and_test_textview_editable(i32 handle, i32 node);
extern void ux_and_test_textview_key(i32 handle, i32 node, i32 code);
extern void ux_and_test_press(i32 handle, i32 code);
extern i32 ux_and_test_draw_focused(i32 handle);
extern void ux_and_test_press_meta(i32 handle, i32 code, i32 meta);
extern void ux_and_test_textview_type(i32 handle, i32 node, u8* text);
extern void ux_and_set_entry(pointer fn);
extern void ux_and_shell_run(void);
extern void ux_and_quit(i32 rc);
extern void ux_and_test_watchdog(i32 ms, i32 rc);
extern void ux_and_test_call_later(pointer fn, i32 ms);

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
        else
            {
            return (UXHTMLResource*)0;
            }
        return r;
        }
    }
class NoteView : UXView
    {
    i32 serial;
    void drawRect(UXGraphics* g, UXRect d)
        {
        g.fillRectRGB(self.bounds(), (i32)255, (i32)128, (i32)0);
        }
    }
i32 gMade;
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
        gMade = gMade + (i32)1;
        NoteView* nv = new NoteView();
        nv.serial = gMade;
        return nv;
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
UXWindow* gWin;
UXDocView* gDv;
// the window's first responder is the view v
bool holds(UXWindow* w, UXView* v)
    {
    return v != (UXView*)0 && w.firstResponder == (UXResponder*)v;
    }
void partKeys(void)
    {
    UXWindow* win = gWin;
    UXDocView* dv = gDv;
    i32 h = win.handle;
    i32 ctrl = (i32)$3000; // META_CTRL_ON | META_CTRL_LEFT_ON
    i32 shift = (i32)$41;  // META_SHIFT_ON | META_SHIFT_LEFT_ON
    GridView* grid = (GridView* ?)dv.viewOfBlock((u32)1);
    UXTextView* g0 = (UXTextView*)dv.viewOfBlock((u32)0);
    UXTextView* g2 = (UXTextView*)dv.viewOfBlock((u32)2);
    g0.focusAt(true);
    ux_and_test_press_meta(h, (i32)61, ctrl); // Control-Tab (KEYCODE_TAB), a hardware key at the EditText
    ck(grid != (GridView*)0 && holds(win, (UXView*)grid) && ux_and_test_draw_focused(h) == (i32)1,
       "Control-Tab from the text: the part's view has the keyboard (the drawn content's)");
    ux_and_test_press(h, (i32)61); // Tab
    ck(grid.tabs == (i32)1 && holds(win, (UXView*)grid), "Tab in the part is the part's own");
    ux_and_test_press_meta(h, (i32)61, ctrl);
    ck(holds(win, (UXView*)g2) && ux_and_test_draw_focused(h) == (i32)0, "Control-Tab in the part: out to the text after it");
    ux_and_test_press_meta(h, (i32)61, ctrl | shift); // Shift-Control-Tab
    ck(holds(win, (UXView*)grid), "Shift-Control-Tab from the text after it: back into the part");
    ux_and_test_press(h, (i32)111); // ESCAPE
    ck(holds(win, (UXView*)g2), "Escape in the part: out to the text after it");
    dv.goTo((i32)1, false);
    ux_and_test_press(h, (i32)66); // ENTER
    ck(holds(win, (UXView*)grid), "a selected part: Return takes it into the part");
    gFails = gFails + selectionChecks(gApp, win, dv, (u8*)"application/vnd.e3.grid", &andFieldFocus);
    // a selection across blocks, with keys as a hardware keyboard sends them to the focused view
    i32 shiftMeta = (i32)$41; // META_SHIFT_ON | META_SHIFT_LEFT_ON
    dv.setDoc(UXDoc.fromHTML((u8*)"<p>Hello world</p><img src=\"cid:n1.pic@x\" width=\"300\" height=\"120\" alt=\"Note\" data-e3-part=\"cid:n1@x\" data-e3-type=\"application/vnd.e3.note\"><p>Alice Smith</p>",
                             (UXHTMLViewDelegate*)new Store()), true);
    win.tree.finalise();
    win.displayAll();
    UXTextView* s0 = (UXTextView*)dv.viewOfBlock((u32)0);
    UXTextView* s2 = (UXTextView*)dv.viewOfBlock((u32)2);
    s0.focusAt(false);
    s0.setSelectedRange(Range.make((i32)6, (i32)5)); // "world"
    ux_and_test_press_meta(h, (i32)22, shiftMeta); // Shift-Right (DPAD_RIGHT) at the selection's end, to the text view
    win.displayAll();
    ck(dv.isSpanning() && dv.spanHasPart((i32)1) && ux_and_test_draw_focused(h) == (i32)1,
       "Shift-Right at the selection's end: it goes on over the part, the drawn content has the keyboard");
    for (i32 r = (i32)0; r < (i32)6; r = r + (i32)1) // one step into the text below, five over "Alice"
        {
        ux_and_test_press_meta(h, (i32)22, shiftMeta);
        }
    win.displayAll();
    ck(s0.selectedRange().loc == (i32)6 && s0.selectedRange().len == (i32)5 && s2.selectedRange().loc == (i32)0 && s2.selectedRange().len == (i32)5,
       "...Shift-Right on into the text below: each block shows its share selected");
    ux_and_test_press_meta(h, (i32)31, ctrl); // Control-C (KEYCODE_C)
    u8* cp = UXPasteboard.general().text();
    Stdio.printf("  (copied: '%s')\n", cp != (u8*)0 ? cp : (u8*)"-");
    ck(cp != (u8*)0 && has(cp, (u8*)"world") && has(cp, (u8*)"a note") && has(cp, (u8*)"Alice") && !has(cp, (u8*)"Smith"),
       "Control-C copies the span: the text and the part as words");
    ux_and_test_press(h, (i32)67); // Backspace (KEYCODE_DEL)
    win.displayAll();
    UXDoc* sd = dv.doc();
    ck(!dv.isSpanning() && sd.count() == (u32)1 && sd.blockAt((u32)0).text.text().equals(String.withCString((u8*)"Hello  Smith")),
       "Backspace takes the span out: the text either side joined, the part gone");
    UXTextView* sj = (UXTextView*)dv.viewOfBlock((u32)0);
    ck(sj.selectedRange().loc == (i32)6 && ux_and_test_draw_focused(h) == (i32)0, "...the caret at the join, the text view has the keyboard again");
    dv.undo();
    win.displayAll();
    ck(dv.doc().count() == (u32)3 && dv.doc().blockAt((u32)2).text.text().equals(String.withCString((u8*)"Alice Smith")), "Undo: the span comes back, part and all");
    dv.selectAll();
    ux_and_test_press_meta(h, (i32)52, shiftMeta); // X, typed with Shift (KEYCODE_X)
    win.displayAll();
    ck(dv.doc().count() == (u32)1 && dv.doc().blockAt((u32)0).text.text().equals(String.withCString((u8*)"X")), "Select All, then typing: the whole document replaced by what is typed");
    gFails = gFails + composeChecks(gApp, &andFramed, true);
    Stdio.printf(gFails == (i32)0 ? "PASS: documents with live parts (Android)\n" : "FAIL: %d check(s)\n", gFails);
    ux_and_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }
void caretSteps(void) // (not "caret": a global of that name hid UXTextField's own caret, #1466)
    {
    UXWindow* win = gWin;
    UXDocView* dv = gDv;
    UXTextView* k0 = (UXTextView*)dv.viewOfBlock((u32)0);
    UXTextView* k2 = (UXTextView*)dv.viewOfBlock((u32)2);
    i32 h = win.handle;
    UXDocPart* u1 = dv.doc().blockAt((u32)1).part;
    UXView* u1view = u1.view;
    ck(k0.isNative() && ux_and_test_textview_editable(h, (i32)k0.index) == (i32)1, "composing, the text is an EditText, editable");
    k0.focusAt(true);
    ux_and_test_textview_key(h, (i32)k0.index, (i32)19); // DPAD_UP
    ck(dv.selectedPart == (i32)-1, "up from the first block's first line: nowhere to go, the text view keeps it");
    ux_and_test_textview_key(h, (i32)k0.index, (i32)20); // DPAD_DOWN
    ck(dv.selectedPart == (i32)1 && win.firstResponder == (UXResponder*)dv, "down from the last line: the part below is selected");
    ck(ux_and_test_draw_focused(h) == (i32)1, "...and the native focus moved off the text view to the drawn content");
    ux_and_test_press(h, (i32)20); // a real key now reaches the drawn content, and the toolkit
    ck(ux_and_test_draw_focused(h) == (i32)0, "down again, a real key: the native focus is back in a text view");
    ck(dv.selectedPart == (i32)-1 && win.firstResponder == (UXResponder*)k2 && k2.selectedRange().loc == (i32)0, "down again: into the text below, at its start");
    ux_and_test_textview_key(h, (i32)k2.index, (i32)21); // DPAD_LEFT
    ck(dv.selectedPart == (i32)1, "left at its start: the part above is selected");
    ux_and_test_press(h, (i32)19); // up, a real key on the drawn content
    ck(dv.selectedPart == (i32)-1 && win.firstResponder == (UXResponder*)k0 && k0.selectedRange().loc == k0.length(), "up from the part: the text above, at its end");
    ux_and_test_textview_key(h, (i32)k0.index, (i32)21); // DPAD_LEFT, not at the start: the view moves the caret
    ck(dv.selectedPart == (i32)-1 && k0.selectedRange().loc == k0.length() - (i32)1, "left inside the text: the text view moves its caret, no edge");
    k2.focusAt(false);
    ux_and_test_textview_key(h, (i32)k2.index, (i32)67); // the soft keyboard's Backspace at the start (DEL)
    ck(dv.selectedPart == (i32)1, "the soft keyboard's Backspace at the start of the text below a part selects the part");
    ck(ux_and_test_draw_focused(h) == (i32)1, "...the native focus on the drawn content");
    ux_and_test_press(h, (i32)67); // Backspace, a real key on the drawn content
    win.displayAll();
    UXDoc* kd = dv.doc();
    UXTextView* kj = (UXTextView*)dv.viewOfBlock((u32)0);
    ck(kd.count() == (u32)1 && kd.blockAt((u32)0).text.text().equals(String.withCString((u8*)"Hi Bob,\nAlice")), "...and a real Backspace again removes it, the text either side joined");
    ck(win.firstResponder == (UXResponder*)kj && kj.selectedRange().loc == (i32)7, "...with the caret where the two met");
    // undo: the document's one history, Control-Z as Android delivers it (a shortcut first, then a key)
    i32 ctrl = (i32)$3000;  // META_CTRL_ON | META_CTRL_LEFT_ON
    i32 shift = (i32)$41;   // META_SHIFT_ON | META_SHIFT_LEFT_ON
    ux_and_test_press_meta(h, (i32)54, ctrl); // KEYCODE_Z
    win.displayAll();
    UXDoc* ud = dv.doc();
    NoteView* back = (NoteView* ?)dv.viewOfBlock((u32)1);
    NoteView* had = (NoteView* ?)u1view;
    ck(ud.count() == (u32)3 && ud.blockAt((u32)1).part == u1 && back != (NoteView*)0 && back == had,
       "Control-Z: the removed part comes back, the same part and its live view");
    ck(ud.blockAt((u32)0).text.text().equals(String.withCString((u8*)"Hi Bob,")) && ud.blockAt((u32)2).text.text().equals(String.withCString((u8*)"Alice")),
       "...and the text either side as it was");
    UXTextView* u2 = (UXTextView*)dv.viewOfBlock((u32)2);
    u2.focusAt(true);
    ux_and_test_textview_type(h, (i32)u2.index, (u8*)" Smith");
    ck(u2.text().equals(String.withCString((u8*)"Alice Smith")), "typing goes in");
    ux_and_test_press_meta(h, (i32)54, ctrl);
    ck(u2.text().equals(String.withCString((u8*)"Alice")), "Control-Z takes the typing back");
    ux_and_test_press_meta(h, (i32)54, ctrl | shift);
    ck(u2.text().equals(String.withCString((u8*)"Alice Smith")), "Shift-Control-Z puts it back");
    dv.goTo((i32)1, false);
    ck(dv.selectedPart == (i32)1 && ux_and_test_draw_focused(h) == (i32)1, "a part selected, the drawn content has the keyboard");
    ux_and_test_press_meta(h, (i32)54, ctrl);
    ck(u2.text().equals(String.withCString((u8*)"Alice")), "Control-Z on the selected part undoes too (the typing)");
    dv.goTo((i32)1, false);
    ux_and_test_press_meta(h, (i32)53, ctrl); // KEYCODE_Y
    ck(u2.text().equals(String.withCString((u8*)"Alice Smith")), "...and Control-Y redoes");
    // into a part and out again with Control-Tab; Tab is the part's own
    dv.setDoc(UXDoc.fromHTML((u8*)"<p>Before</p><img src=\"cid:n1.pic@x\" width=\"300\" height=\"120\" alt=\"Grid\" data-e3-part=\"cid:n1@x\" data-e3-type=\"application/vnd.e3.grid\"><p>After</p>",
                             (UXHTMLViewDelegate*)new Store()), true);
    win.tree.finalise();
    win.displayAll();
    ux_and_test_call_later((pointer)&partKeys, (i32)500);
    }
void reader(void)
    {
    UXWindow* win = gWin;
    UXDocView* dv = gDv;
    ck(dv.blockViews.count() == (u32)5, "five blocks: text, a part, text, a part, text");
    i32 y = (i32)0;
    bool stacked = true;
    for (u32 i = (u32)0; i < dv.blockViews.count(); i = i + (u32)1)
        {
        UXRect f = dv.viewOfBlock(i).frame();
        Stdio.printf("    block %u: %d,%d %dx%d\n", i, (i32)f.x, (i32)f.y, (i32)f.w, (i32)f.h);
        stacked = stacked && (i32)f.y == y;
        y = (i32)f.y + (i32)f.h + (i32)UX_DOC_GAP;
        }
    ck(stacked, "the blocks stand one under another");
    UXTextView* t0 = (UXTextView*)dv.viewOfBlock((u32)0);
    i32 ch = t0.contentHeight();
    ck(t0.isNative() && (i32)t0.frame().w == (i32)dv.frame().w && ((i32)t0.frame().h == ch || ((i32)t0.frame().h == (i32)20 && ch < (i32)20)),
       "a text block is native, the view's width and its text's height");
    UXRect pf = dv.viewOfBlock((u32)1).frame();
    ck((NoteView* ?)dv.viewOfBlock((u32)1) != (NoteView*)0 && (i32)pf.w == (i32)dv.frame().w && (i32)pf.h == (i32)120 * (i32)dv.frame().w / (i32)300,
       "a part its kind knows: the kind's view, the document's width, its box's shape kept");
    UXDocPicture* up = (UXDocPicture* ?)dv.viewOfBlock((u32)3);
    ck(up != (UXDocPicture*)0 && up.image != (UXImage*)0 && up.image.w == (i32)50, "a part no kind knows: the picture it was sent with");
    ck(ux_and_test_textview_editable(win.handle, (i32)t0.index) == (i32)0, "the reader's text is read-only");
    dv.setDoc(UXDoc.fromHTML((u8*)"<p>Hi Bob,</p><img src=\"cid:n1.pic@x\" width=\"300\" height=\"120\" alt=\"Note\" data-e3-part=\"cid:n1@x\" data-e3-type=\"application/vnd.e3.note\"><p>Alice</p>",
                             (UXHTMLViewDelegate*)new Store()), true);
    win.tree.finalise();
    win.displayAll();
    ux_and_test_call_later((pointer)&caretSteps, (i32)500);
    }
void testBody(void)
    {
    ux_and_test_watchdog((i32)40000, (i32)2);
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.running = true;
    gApp = app;
    UXParts.add((UXPartKind*)new NoteKind());
    UXParts.add((UXPartKind*)new GridKind());
    UXParts.add((UXPartKind*)new SelFormKind());
    UXView* content = new UXView();
    gWin = new UXWindow();
    gWin.open((u8*)"Doc", UXGeom.make((i16)0, (i16)0, (i16)sw, (i16)sh), content);
    app.addWindow(gWin);
    gDv = new UXDocView();
    content.addSubview(gDv, UXGeom.make((i16)10, (i16)60, (i16)340, (i16)100));
    u8* html = (u8*)"<p>Dear Bob,</p><p>The figures follow.</p>"
                     "<img src=\"cid:n1.pic@x\" width=\"300\" height=\"120\" alt=\"Note\" data-e3-part=\"cid:n1@x\" data-e3-type=\"application/vnd.e3.note\">"
                     "<p>A part this app does not know:</p>"
                     "<img src=\"cid:u1.pic@x\" width=\"200\" height=\"100\" alt=\"Molecule\" data-e3-part=\"cid:u1@x\" data-e3-type=\"application/vnd.e3.unknown\">"
                     "<p>Alice</p>";
    gDv.setDoc(UXDoc.fromHTML(html, (UXHTMLViewDelegate*)new Store()), false);
    gWin.tree.finalise();
    gWin.displayAll();
    ux_and_test_call_later((pointer)&reader, (i32)800);
    }
void main(void)
    {
    gDriver = new UXAndroidDriver();
    ux_and_set_entry((pointer)&testBody);
    ux_and_shell_run();
    }
