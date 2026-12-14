// test_win32_docview.xc — a document of rich text with live parts shown on Win32 (UXDocView,
// run_win32_docview.sh): the reader lays text, a part its kind knows, a part no kind knows (its picture)
// and an image one under another, each text block as tall as its text, the view as tall as them all,
// and again narrower; the reader's text is read-only.  Composing, typing into a text block grows it
// and the view, the app hears it, the document comes back with the typed text, and before sending a
// part's picture is taken from the window.
#import <Stdio.xc>
#import "UXWin32Driver.xc"
#import "UXWin32.h.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXDocView.xc"
#import "docview_compose_body.xc"

i32 gFails = 0;
// the compose checks' probe: 1 when the RichEdit has a client edge or a scroll bar, 0 with neither
i32 w32Framed(i32 handle, i32 node)
    {
    W32TextView* r = W32TextView.at(handle, node);
    if (r == (W32TextView*)0)
        {
        return (i32)-1;
        }
    u32 st = (u32)(u64)GetWindowLongPtrA(r.hwnd, (i32)GWL_STYLE);
    u32 ex = (u32)(u64)GetWindowLongPtrA(r.hwnd, (i32)GWL_EXSTYLE);
    return ((st & ((u32)WS_VSCROLL | (u32)WS_HSCROLL | (u32)WS_BORDER)) != (u32)0 || (ex & (u32)WS_EX_CLIENTEDGE) != (u32)0) ? (i32)1 : (i32)0;
    }
UXEvent* keyEv(u16 k)
    {
    UXEvent* e = new UXEvent();
    e.key = k;
    return e;
    }
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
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
// a part holding a native text field (a form): a click into the field puts the user in the part
class FormView : UXView
    {
    UXTextField* field;
    void attachTo(UXViewTree* t, UXRect frame)
        {
        super.attachTo(t, frame);
        if (field == (UXTextField*)0) // a subview needs the tree: made once the part's view has one
            {
            field = new UXTextField();
            self.addSubview(field, UXGeom.make((i16)10, (i16)10, (i16)160, (i16)24));
            }
        }
    }
class FormKind : Object<UXPartKind>
    {
    u8* partType(void)
        {
        return (u8*)"application/vnd.e3.form";
        }
    u8* partName(void)
        {
        return (u8*)"Form";
        }
    UXView* makePartView(Data* source, bool editable)
        {
        return new FormView();
        }
    }
class Hears : Object<UXDocViewDelegate>
    {
    i32 sels;     // docSelectionDidChange calls
    i32 lastSel;  // the block the last one gave
    void docSelectionDidChange(UXDocView* v, i32 block)
        {
        sels = sels + (i32)1;
        lastSel = block;
        }
    i32 changes;
    i32 heights;
    void docDidChange(UXDocView* v)
        {
        changes = changes + (i32)1;
        }
    i32 partChanges;
    void docPartDidChange(UXDocView* v, UXDocPart* p)
        {
        partChanges = partChanges + (i32)1;
        }
    void docHeightDidChange(UXDocView* v, i32 h)
        {
        heights = heights + (i32)1;
        }
    }
// a real key at a text block's RichEdit: WM_KEYDOWN posted to it and the message loop turned, as a key
// press goes (the driver may hand it to the toolkit); a key the loop turns into a toolkit event (a part
// selected, the window having the focus) is dispatched to the window as the run loop does
UXWin32Driver* gDrv;
UXWindow* gWinT;
void realKey(pointer hwnd, u32 vk)
    {
    PostMessageA(hwnd, (u32)WM_KEYDOWN, (pointer)(i64)vk, (pointer)0);
    PostMessageA(hwnd, (u32)$0101, (pointer)(i64)vk, (pointer)0);
    MSG pm;
    for (i32 k = (i32)0; k < (i32)200 && PeekMessageA((pointer)&pm, (pointer)0, (u32)0, (u32)0, (u32)0) != (i32)0; k = k + (i32)1) // until the queue is empty
        {
        UXEvent* e = new UXEvent();
        gDrv.nextEvent((i32)0, e); // a message is waiting: GetMessage returns it at once (MsgWait would not wake for one already peeked)
        if (e.kind == (u8)UXEventKeyDown)
            {
            gWinT.dispatchKey(e);
            }
        }
    }
i32 GetKeyboardState(pointer state);
i32 SetKeyboardState(pointer state);
// a real key with Control (and Shift) held: the thread's key state set, as a real press of them sets it
// (the driver reads it with GetKeyState), the key posted, then the state put back
void ctrlKey(pointer hwnd, u32 vk, bool shift)
    {
    u8 ks[256];
    u8 was[256];
    GetKeyboardState((pointer)&ks[0]);
    for (i32 i = (i32)0; i < (i32)256; i = i + (i32)1)
        {
        was[i] = ks[i];
        }
    ks[$11] = (u8)$80; // VK_CONTROL
    if (shift)
        {
        ks[$10] = (u8)$80; // VK_SHIFT
        }
    SetKeyboardState((pointer)&ks[0]);
    realKey(hwnd, vk);
    SetKeyboardState((pointer)&was[0]);
    }
// a real key with Shift held, the same way
void shiftKey(pointer hwnd, u32 vk)
    {
    u8 ks[256];
    u8 was[256];
    GetKeyboardState((pointer)&ks[0]);
    for (i32 i = (i32)0; i < (i32)256; i = i + (i32)1)
        {
        was[i] = ks[i];
        }
    ks[$10] = (u8)$80; // VK_SHIFT
    SetKeyboardState((pointer)&ks[0]);
    realKey(hwnd, vk);
    SetKeyboardState((pointer)&was[0]);
    }
// real typing at a RichEdit: a WM_CHAR a character, the loop turned (its change report reaches the toolkit)
void realType(pointer hwnd, u8* text)
    {
    for (i32 i = (i32)0; text[i] != (u8)0; i = i + (i32)1)
        {
        PostMessageA(hwnd, (u32)$0102, (pointer)(i64)text[i], (pointer)0); // WM_CHAR
        }
    MSG pm;
    for (i32 k = (i32)0; k < (i32)400 && PeekMessageA((pointer)&pm, (pointer)0, (u32)0, (u32)0, (u32)0) != (i32)0; k = k + (i32)1)
        {
        UXEvent* e = new UXEvent();
        gDrv.nextEvent((i32)0, e);
        }
    }
// a real click: the button pressed and let go at (x, y) in hwnd, the loop turned, each event dispatched
// as the run loop does
UXApplication* gAppT;
void realClick(pointer hwnd, i32 x, i32 y)
    {
    u32 lp = ((u32)y << (u32)16) | ((u32)x & (u32)$FFFF);
    PostMessageA(hwnd, (u32)WM_LBUTTONDOWN, (pointer)1, (pointer)(u64)lp);
    PostMessageA(hwnd, (u32)WM_LBUTTONUP, (pointer)0, (pointer)(u64)lp);
    MSG pm;
    for (i32 k = (i32)0; k < (i32)200 && PeekMessageA((pointer)&pm, (pointer)0, (u32)0, (u32)0, (u32)0) != (i32)0; k = k + (i32)1)
        {
        UXEvent* e = new UXEvent();
        gDrv.nextEvent((i32)0, e);
        gAppT.dispatchEvent(e);
        }
    }
pointer richOf(UXTextView* tv)
    {
    W32TextView* r = W32TextView.at(tv.nativeWin, tv.nativeNode);
    return r != (W32TextView*)0 ? r.hwnd : (pointer)0;
    }
// docSelectionDidChange: the part the user is in, told once per change, with real keys and clicks
i32 selectionChecks(UXWindow* win, UXDocView* dv, Hears* hears)
    {
    i32 f0 = gFails;
    dv.setDoc(UXDoc.fromHTML((u8*)"<p>Before</p><img src=\"cid:n1.pic@x\" width=\"300\" height=\"120\" alt=\"Grid\" data-e3-part=\"cid:n1@x\" data-e3-type=\"application/vnd.e3.grid\">"
                                  "<p>Middle</p><img src=\"cid:f1.pic@x\" width=\"300\" height=\"60\" alt=\"Form\" data-e3-part=\"cid:f1@x\" data-e3-type=\"application/vnd.e3.form\"><p>After</p>",
                             (UXHTMLViewDelegate*)new Store()), true);
    win.tree.finalise();
    win.displayAll();
    GridView* grid = (GridView* ?)dv.viewOfBlock((u32)1);
    FormView* form = (FormView* ?)dv.viewOfBlock((u32)3);
    UXTextView* t0 = (UXTextView*)dv.viewOfBlock((u32)0);
    UXTextView* t2 = (UXTextView*)dv.viewOfBlock((u32)2);
    UXTextView* t4 = (UXTextView*)dv.viewOfBlock((u32)4);
    ck(grid != (GridView*)0 && form != (FormView*)0, "selection: a document with a sheet-like part and a form part");
    if (grid == (GridView*)0 || form == (FormView*)0)
        {
        return gFails - f0;
        }
    i32 s = hears.sels;
    t0.focusAt(true);
    ck(hears.sels == s, "selection: the caret in a text block, no part: nothing told");
    ctrlKey(richOf(t0), (u32)$09, false);
    ck(hears.sels == s + (i32)1 && hears.lastSel == (i32)1, "selection: Control-Tab into the part: told block 1");
    realKey(gW32Hwnds[win.handle], (u32)$09);
    ck(hears.sels == s + (i32)1, "selection: Tab inside the part: not told again");
    ctrlKey(gW32Hwnds[win.handle], (u32)$09, false);
    ck(hears.sels == s + (i32)2 && hears.lastSel == (i32)-1 && win.firstResponder == (UXResponder*)t2, "selection: Control-Tab out to the text: told -1");
    t2.focusAt(true);
    realKey(richOf(t2), (u32)$28); // VK_DOWN on the last line
    ck(dv.selectedPart == (i32)3 && hears.sels == s + (i32)3 && hears.lastSel == (i32)3, "selection: Down selects the part below (a ring): told block 3");
    dv.goTo((i32)3, false);
    ck(hears.sels == s + (i32)3, "selection: the same part selected again: not told again");
    realKey(gW32Hwnds[win.handle], (u32)$26); // VK_UP
    ck(hears.sels == s + (i32)4 && hears.lastSel == (i32)-1, "selection: Up to the text above: told -1");
    UXRect gf = grid.absoluteFrame();
    realClick(gW32Hwnds[win.handle], (i32)gf.x + (i32)gf.w / (i32)2, (i32)gf.y + (i32)gf.h / (i32)2);
    ck(win.firstResponder == (UXResponder*)grid && hears.sels == s + (i32)5 && hears.lastSel == (i32)1,
       "selection: a real click into the part's grid: it has the keyboard, told block 1");
    W32Field* wf = (W32Field*)form.field.editor;
    ck(wf != (W32Field*)0 && wf.ctl != (pointer)0, "selection: the form's field is a native EDIT");
    if (wf != (W32Field*)0 && wf.ctl != (pointer)0)
        {
        realClick(wf.ctl, (i32)5, (i32)5);
        ck(win.firstResponder == (UXResponder*)form.field && hears.sels == s + (i32)6 && hears.lastSel == (i32)3,
           "selection: a real click into the form part's native field: the window follows, told block 3");
        }
    i32 sc = hears.sels;
    realClick(richOf(t4), (i32)200, (i32)5);
    ck(hears.sels == sc + (i32)1 && hears.lastSel == (i32)-1, "selection: a real click into a text block's RichEdit: told -1");
    ck(win.firstResponder == (UXResponder*)t4, "...and the window's first responder follows it");
    return gFails - f0;
    }
// Whether a document's text block would take dropped files itself: not when it hands them to its
// parent for the document (ENM_DROPFILES in its RichEdit's event mask).
i32 w32TakesFiles(i32 handle, i32 node)
    {
    W32TextView* r = W32TextView.at(handle, node);
    if (r == (W32TextView*)0)
        {
        return (i32)-1;
        }
    u32 mask = (u32)(u64)SendMessageA(r.hwnd, (u32)EM_GETEVENTMASK, (pointer)0, (pointer)0);
    return (mask & (u32)ENM_DROPFILES) != (u32)0 ? (i32)0 : (i32)1;
    }

void main(void)
    {
    UXWin32Driver* d = new UXWin32Driver();
    gDrv = d;
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    d.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)d);
    gApp = app;
    UXParts.add((UXPartKind*)new NoteKind());
    UXParts.add((UXPartKind*)new GridKind());
    UXParts.add((UXPartKind*)new FormKind());
    gAppT = app;
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Reader", UXGeom.make((i16)0, (i16)0, (i16)500, (i16)700), content);
    app.addWindow(win);
    UXDocView* dv = new UXDocView();
    content.addSubview(dv, UXGeom.make((i16)10, (i16)10, (i16)480, (i16)100));
    Hears* hears = new Hears();
    dv.delegate = (UXDocViewDelegate*)hears;
    u8* html = (u8*)"<p>Dear Bob,</p><p>The figures follow.</p>"
                     "<img src=\"cid:n1.pic@x\" width=\"300\" height=\"120\" alt=\"Note\" data-e3-part=\"cid:n1@x\" data-e3-type=\"application/vnd.e3.note\">"
                     "<p>A part this app does not know, shown as the picture it was sent with:</p>"
                     "<img src=\"cid:u1.pic@x\" width=\"200\" height=\"100\" alt=\"Molecule\" data-e3-part=\"cid:u1@x\" data-e3-type=\"application/vnd.e3.unknown\">"
                     "<p>and a picture:</p><img src=\"cid:img@x\"><p>Alice</p>";
    UXDoc* doc = UXDoc.fromHTML(html, (UXHTMLViewDelegate*)new Store());
    dv.setDoc(doc, false);
    win.tree.finalise();
    win.displayAll(); // the text views become native and the view lays out again with their measure
    ck(doc.count() == (u32)7 && dv.blockViews.count() == (u32)7, "seven blocks: text, a part, text, a part, text, an image, text");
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
    ck(t0.isNative() && (i32)t0.frame().h == t0.contentHeight() && (i32)t0.frame().w == (i32)480, "a text block is native, the view's width and its text's height");
    UXRect pf = dv.viewOfBlock((u32)1).frame();
    ck((NoteView* ?)dv.viewOfBlock((u32)1) != (NoteView*)0 && (i32)pf.w == (i32)480 && (i32)pf.h == (i32)192,
       "a part its kind knows: the kind's view, the document's width, its box's shape kept");
    UXDocPicture* up = (UXDocPicture* ?)dv.viewOfBlock((u32)3);
    ck(up != (UXDocPicture*)0 && up.image != (UXImage*)0 && up.image.w == (i32)50, "a part no kind knows: the picture it was sent with");
    UXDocPicture* im = (UXDocPicture* ?)dv.viewOfBlock((u32)5);
    ck(im != (UXDocPicture*)0 && im.image != (UXImage*)0 && (i32)im.frame().w == (i32)480 && (i32)im.frame().h == (i32)240, "an image fits the width, keeping its aspect");
    UXRect last = dv.viewOfBlock((u32)6).frame();
    ck((i32)dv.frame().h == (i32)last.y + (i32)last.h && dv.contentHeight() == (i32)dv.frame().h, "the view is as tall as its blocks");
    ck(!t0.isEditable(), "the reader's text is read-only");
    i32 tall = (i32)dv.frame().h;
    i32 line2 = (i32)dv.viewOfBlock((u32)2).frame().h;
    dv.setFrame(UXGeom.make((i16)10, (i16)10, (i16)160, dv.frame().h));
    dv.relayout();
    win.displayAll();
    dv.relayout();
    UXRect last2 = dv.viewOfBlock((u32)6).frame();
    Stdio.printf("  (height at 480: %d, at 160: %d; a sentence's block %d, then %d)\n", tall, (i32)dv.frame().h, line2,
                 (i32)dv.viewOfBlock((u32)2).frame().h);
    ck((i32)dv.viewOfBlock((u32)2).frame().h > line2 && (i32)dv.viewOfBlock((u32)1).frame().w == (i32)160 && (i32)dv.viewOfBlock((u32)1).frame().h == (i32)64
       && (i32)dv.frame().h == (i32)last2.y + (i32)last2.h,
       "narrower: the text wraps taller, the part narrows in proportion");

    // composing
    dv.setFrame(UXGeom.make((i16)10, (i16)10, (i16)480, dv.frame().h));
    dv.setDoc(UXDoc.fromHTML((u8*)"<p>Hi Bob,</p><img src=\"cid:n1.pic@x\" width=\"300\" height=\"120\" alt=\"Note\" data-e3-part=\"cid:n1@x\" data-e3-type=\"application/vnd.e3.note\"><p>Alice</p>",
                             (UXHTMLViewDelegate*)new Store()), true);
    win.tree.finalise();
    win.displayAll();
    dv.relayout();
    win.displayAll();
    UXTextView* c0 = (UXTextView*)dv.viewOfBlock((u32)0);
    ck(c0.isEditable(), "composing, the text is editable");
    i32 before = (i32)dv.frame().h;
    i32 heard = hears.changes;
    c0.setSelectedRange(Range.make(c0.length(), (i32)0));
    c0.insertText(String.withCString((u8*)"\nhere are the figures\nfor the quarter"));
    win.displayAll();
    dv.textDidChange(c0); // as the native view's edit report does
    Stdio.printf("  (composing: %d before, %d after)\n", before, (i32)dv.frame().h);
    ck((i32)dv.frame().h > before && (i32)dv.viewOfBlock((u32)1).frame().y > (i32)c0.frame().y + (i32)c0.frame().h - (i32)1,
       "lines added grow the block and the view, and the part moves down");
    ck(hears.changes > heard && hears.heights > (i32)0, "...and the app hears the document change and its height");
    UXDoc* out = dv.doc();
    ck(has(out.toHTML().cString(), (u8*)"for the quarter"), "the document comes back with the added text");
    out.preparePreviews();
    UXDocPart* np = out.blockAt((u32)1).part;
    UXImage* pic = np.preview != (Data*)0 ? UXPng.decode(np.preview.bytes(), (i32)np.preview.length()) : (UXImage*)0;
    Stdio.printf("  (picture: %dx%d, centre %x)\n", pic != (UXImage*)0 ? pic.w : (i32)0, pic != (UXImage*)0 ? pic.h : (i32)0,
                 pic != (UXImage*)0 ? pic.px[(pic.h / (i32)2) * pic.w + pic.w / (i32)2] : (u32)0);
    ck(pic != (UXImage*)0 && pic.w >= (i32)300 && (pic.px[(pic.h / (i32)2) * pic.w + pic.w / (i32)2] & (u32)$FFFFFF) == (u32)$FF8000,
       "before sending, a part's picture is taken from the window (its kind draws orange)");
    // editing: a part inserted at the caret, moved, removed
    dv.setDoc(UXDoc.fromHTML((u8*)"<p>Hi Bob,</p><img src=\"cid:n1.pic@x\" width=\"300\" height=\"120\" alt=\"Note\" data-e3-part=\"cid:n1@x\" data-e3-type=\"application/vnd.e3.note\"><p>Alice</p>",
                             (UXHTMLViewDelegate*)new Store()), true);
    win.tree.finalise();
    win.displayAll();
    dv.relayout();
    UXTextView* e0 = (UXTextView*)dv.viewOfBlock((u32)0);
    e0.setSelectedRange(Range.make((i32)3, (i32)0));
    dv.noteFocus(e0);
    UXDocPart* np2 = dv.insertPartAtCaret((u8*)"application/vnd.e3.note");
    win.tree.finalise();
    win.displayAll();
    dv.relayout();
    UXDoc* ed = dv.doc();
    ck(np2 != (UXDocPart*)0 && ed.count() == (u32)5 && ed.blockAt((u32)1).part == np2 && ed.blockAt((u32)0).text.text().equals(String.withCString((u8*)"Hi "))
       && ed.blockAt((u32)2).text.text().equals(String.withCString((u8*)"Bob,")),
       "a part inserted at the caret splits the text round it");
    ck((NoteView* ?)dv.viewOfBlock((u32)1) != (NoteView*)0 && (i32)dv.viewOfBlock((u32)2).frame().y > (i32)dv.viewOfBlock((u32)1).frame().y,
       "...its kind's view stands between the halves");
    u32 at = dv.moveBlock((u32)1, (i32)1);
    ed = dv.doc();
    ck(at == (u32)1 && ed.count() == (u32)4 && ed.blockAt((u32)0).text.text().equals(String.withCString((u8*)"Hi \nBob,")) && ed.blockAt((u32)1).part == np2,
       "moved down past the text, the text it leaves joins up");
    at = dv.moveBlock(at, (i32)1);
    ed = dv.doc();
    ck(at == (u32)2 && ed.blockAt((u32)2).part == np2 && ed.blockAt((u32)1).kind == (i32)UX_DOC_PART, "moved down again, past the other part");
    dv.removeBlock((u32)2);
    dv.removeBlock((u32)1);
    win.tree.finalise();
    win.displayAll();
    dv.relayout();
    ed = dv.doc();
    ck(ed.count() == (u32)1 && ed.blockAt((u32)0).text.text().equals(String.withCString((u8*)"Hi \nBob,\nAlice")) && dv.blockViews.count() == (u32)1,
       "both parts removed: the text is one block again");
    ck(!has(ed.toHTML().cString(), (u8*)"<img") && ed.mimeParts().count() == (u32)0, "...and the document has no parts left");
    dv.setDoc(new UXDoc(), true);
    ck(dv.doc().count() == (u32)1 && dv.doc().blockAt((u32)0).kind == (i32)UX_DOC_TEXT, "an empty document being edited has a text block to type in");
    dv.insertPartAtCaret((u8*)"application/vnd.e3.note");
    ck(dv.doc().count() == (u32)3 && dv.doc().blockAt((u32)2).kind == (i32)UX_DOC_TEXT && dv.blockViews.count() == (u32)3,
       "...and a part put in it has text to type before and after it");
    // the caret across blocks, with real keys at the RichEdits
    gWinT = win;
    dv.setDoc(UXDoc.fromHTML((u8*)"<p>Hi Bob,</p><img src=\"cid:n1.pic@x\" width=\"300\" height=\"120\" alt=\"Note\" data-e3-part=\"cid:n1@x\" data-e3-type=\"application/vnd.e3.note\"><p>Alice</p>",
                             (UXHTMLViewDelegate*)new Store()), true);
    win.tree.finalise();
    win.displayAll();
    UXTextView* k0 = (UXTextView*)dv.viewOfBlock((u32)0);
    UXTextView* k2 = (UXTextView*)dv.viewOfBlock((u32)2);
    k0.focusAt(true);
    realKey(richOf(k0), (u32)$26); // VK_UP
    ck(dv.selectedPart == (i32)-1, "up from the first block's first line: nowhere to go, the RichEdit keeps it");
    realKey(richOf(k0), (u32)$28); // VK_DOWN
    ck(dv.selectedPart == (i32)1 && win.firstResponder == (UXResponder*)dv, "down from the last line: the part below is selected");
    realKey(gW32Hwnds[win.handle], (u32)$28); // the window has the keyboard now
    ck(dv.selectedPart == (i32)-1 && win.firstResponder == (UXResponder*)k2 && k2.selectedRange().loc == (i32)0, "down again (a real key, at the window): into the text below, at its start");
    realKey(richOf(k2), (u32)$25); // VK_LEFT
    ck(dv.selectedPart == (i32)1, "left at its start: the part above is selected");
    realKey(gW32Hwnds[win.handle], (u32)$26);
    ck(dv.selectedPart == (i32)-1 && win.firstResponder == (UXResponder*)k0 && k0.selectedRange().loc == k0.length(), "up from the part: the text above, at its end");
    k2.focusAt(false);
    realKey(richOf(k2), (u32)$08); // VK_BACK
    ck(dv.selectedPart == (i32)1, "Backspace at the start of the text below a part selects the part");
    win.dispatchKey(keyEv((u16)UX_KEY_BACKSPACE));
    win.displayAll();
    UXDoc* kd = dv.doc();
    UXTextView* kj = (UXTextView*)dv.viewOfBlock((u32)0);
    ck(kd.count() == (u32)1 && kd.blockAt((u32)0).text.text().equals(String.withCString((u8*)"Hi Bob,\nAlice")), "...and Backspace again removes it, the text either side joined");
    ck(win.firstResponder == (UXResponder*)kj && kj.selectedRange().loc == (i32)7, "...with the caret where the two met");
    kj.setSelectedRange(Range.make((i32)3, (i32)0));
    realKey(richOf(kj), (u32)$25);
    ck(kj.selectedRange().loc == (i32)2 && dv.selectedPart == (i32)-1, "left in the middle of the text: the RichEdit moves its caret, the document does nothing");
    // undo: typing and the document's own changes in one history, with real keys
    dv.setDoc(UXDoc.fromHTML((u8*)"<p>Hi Bob,</p><img src=\"cid:n1.pic@x\" width=\"300\" height=\"120\" alt=\"Note\" data-e3-part=\"cid:n1@x\" data-e3-type=\"application/vnd.e3.note\"><p>Alice</p>",
                             (UXHTMLViewDelegate*)new Store()), true);
    win.tree.finalise();
    win.displayAll();
    UXDocPart* u1 = dv.doc().blockAt((u32)1).part;
    UXView* u1view = u1.view;
    UXTextView* u2 = (UXTextView*)dv.viewOfBlock((u32)2);
    u2.focusAt(true);
    realType(richOf(u2), (u8*)" Smith");
    ck(u2.text().equals(String.withCString((u8*)"Alice Smith")) && dv.canUndo(), "undo: typing goes into the document's history");
    u2.focusAt(false);
    realKey(richOf(u2), (u32)$08);
    realKey(gW32Hwnds[win.handle], (u32)$08); // the window has the keyboard: a real Backspace on the part
    win.displayAll();
    ck(dv.doc().count() == (u32)1 && dv.doc().blockAt((u32)0).text.text().equals(String.withCString((u8*)"Hi Bob,\nAlice Smith")), "...a part removed with real Backspaces, the text joined");
    UXTextView* uj = (UXTextView*)dv.viewOfBlock((u32)0);
    uj.focusAt(true);
    ctrlKey(richOf(uj), (u32)$5A, false); // Control-Z
    win.displayAll();
    UXDoc* ud = dv.doc();
    ck(ud.count() == (u32)3 && ud.blockAt((u32)1).part == u1 && dv.viewOfBlock((u32)1) == u1view,
       "Control-Z at the RichEdit: the part comes back, the same part and its live view");
    ck(ud.blockAt((u32)0).text.text().equals(String.withCString((u8*)"Hi Bob,")) && ud.blockAt((u32)2).text.text().equals(String.withCString((u8*)"Alice Smith")),
       "...and the text either side as it was");
    UXTextView* ut = (UXTextView*)dv.viewOfBlock((u32)2);
    ck(ut.isNative() && richOf(ut) != (pointer)0, "...its text blocks have RichEdits again");
    ctrlKey(richOf(ut), (u32)$5A, false);
    ck(dv.doc().blockAt((u32)2).text.text().equals(String.withCString((u8*)"Alice")), "Control-Z again: the typing before it is taken back");
    ctrlKey(richOf(ut), (u32)$5A, true);
    ck(dv.doc().blockAt((u32)2).text.text().equals(String.withCString((u8*)"Alice Smith")), "Shift-Control-Z: the typing again");
    ctrlKey(richOf(ut), (u32)$59, false); // Control-Y
    win.displayAll();
    ck(dv.doc().count() == (u32)1, "Control-Y: the part removed again");
    dv.undo();
    win.displayAll();
    dv.goTo((i32)1, false); // the part selected: the window has the keyboard
    ctrlKey(gW32Hwnds[win.handle], (u32)$5A, true);
    win.displayAll();
    ck(dv.doc().count() == (u32)1, "Shift-Control-Z on a selected part (a real key at the window): the removal redone");
    // into a part and out again with Control-Tab; Tab is the part's own
    dv.setDoc(UXDoc.fromHTML((u8*)"<p>Before</p><img src=\"cid:n1.pic@x\" width=\"300\" height=\"120\" alt=\"Grid\" data-e3-part=\"cid:n1@x\" data-e3-type=\"application/vnd.e3.grid\"><p>After</p>",
                             (UXHTMLViewDelegate*)new Store()), true);
    win.tree.finalise();
    win.displayAll();
    GridView* grid = (GridView* ?)dv.viewOfBlock((u32)1);
    UXTextView* g0 = (UXTextView*)dv.viewOfBlock((u32)0);
    UXTextView* g2 = (UXTextView*)dv.viewOfBlock((u32)2);
    g0.focusAt(true);
    ctrlKey(richOf(g0), (u32)$09, false); // Control-Tab at the RichEdit
    ck(grid != (GridView*)0 && win.firstResponder == (UXResponder*)grid, "Control-Tab from the text: the part's view has the keyboard");
    realKey(gW32Hwnds[win.handle], (u32)$09); // Tab, the window having the keyboard
    ck(grid.tabs == (i32)1 && win.firstResponder == (UXResponder*)grid, "Tab in the part is the part's own");
    ctrlKey(gW32Hwnds[win.handle], (u32)$09, false);
    ck(win.firstResponder == (UXResponder*)g2, "Control-Tab in the part: out to the text after it");
    ctrlKey(richOf(g2), (u32)$09, true); // Shift-Control-Tab
    ck(win.firstResponder == (UXResponder*)grid, "Shift-Control-Tab from the text after it: back into the part");
    realKey(gW32Hwnds[win.handle], (u32)$1B); // Escape
    ck(win.firstResponder == (UXResponder*)g2, "Escape in the part: out to the text after it");
    dv.goTo((i32)1, false);
    realKey(gW32Hwnds[win.handle], (u32)$0D); // Return
    ck(win.firstResponder == (UXResponder*)grid, "a selected part: Return takes it into the part");
    gFails = gFails + selectionChecks(win, dv, hears);
    // a selection across blocks, with real keys
    dv.setDoc(UXDoc.fromHTML((u8*)"<p>Hello world</p><img src=\"cid:n1.pic@x\" width=\"300\" height=\"120\" alt=\"Note\" data-e3-part=\"cid:n1@x\" data-e3-type=\"application/vnd.e3.note\"><p>Alice Smith</p>",
                             (UXHTMLViewDelegate*)new Store()), true);
    win.tree.finalise();
    win.displayAll();
    UXTextView* s0 = (UXTextView*)dv.viewOfBlock((u32)0);
    UXTextView* s2 = (UXTextView*)dv.viewOfBlock((u32)2);
    s0.focusAt(false);
    s0.setSelectedRange(Range.make((i32)6, (i32)5)); // "world"
    shiftKey(richOf(s0), (u32)$27); // Shift-Right at the selection's end, at the RichEdit
    win.displayAll();
    ck(dv.isSpanning() && dv.spanHasPart((i32)1) && win.firstResponder == (UXResponder*)dv,
       "Shift-Right at the selection's end: it goes on over the part, the document has the keyboard");
    for (i32 r = (i32)0; r < (i32)6; r = r + (i32)1) // one step into the text below, five over "Alice"
        {
        shiftKey(gW32Hwnds[win.handle], (u32)$27);
        }
    win.displayAll();
    ck(s0.selectedRange().loc == (i32)6 && s0.selectedRange().len == (i32)5 && s2.selectedRange().loc == (i32)0 && s2.selectedRange().len == (i32)5,
       "...Shift-Right on into the text below (real keys at the window): each block shows its share selected");
    ctrlKey(gW32Hwnds[win.handle], (u32)$43, false); // Control-C
    u8* cp = UXPasteboard.general().text();
    Stdio.printf("  (copied: '%s')\n", cp != (u8*)0 ? cp : (u8*)"-");
    ck(cp != (u8*)0 && has(cp, (u8*)"world") && has(cp, (u8*)"a note") && has(cp, (u8*)"Alice") && !has(cp, (u8*)"Smith"),
       "Control-C copies the span: the text and the part as words");
    realKey(gW32Hwnds[win.handle], (u32)$08); // Backspace
    win.displayAll();
    UXDoc* sd = dv.doc();
    ck(!dv.isSpanning() && sd.count() == (u32)1 && sd.blockAt((u32)0).text.text().equals(String.withCString((u8*)"Hello  Smith")),
       "Backspace takes the span out: the text either side joined, the part gone");
    UXTextView* sj = (UXTextView*)dv.viewOfBlock((u32)0);
    ck(win.firstResponder == (UXResponder*)sj && sj.selectedRange().loc == (i32)6, "...the caret at the join");
    dv.undo();
    win.displayAll();
    ck(dv.doc().count() == (u32)3 && dv.doc().blockAt((u32)2).text.text().equals(String.withCString((u8*)"Alice Smith")), "Undo: the span comes back, part and all");
    dv.selectAll();
    shiftKey(gW32Hwnds[win.handle], (u32)$58); // X, typed with Shift
    win.displayAll();
    ck(dv.doc().count() == (u32)1 && dv.doc().blockAt((u32)0).text.text().equals(String.withCString((u8*)"X")), "Select All, then typing: the whole document replaced by what is typed");
    // a part's view says its content changed: the delegate hears it, as for an edit to the text
    dv.setDoc(UXDoc.fromHTML((u8*)"<p>Text</p><img src=\"cid:n1.pic@x\" width=\"300\" height=\"120\" alt=\"Note\" data-e3-part=\"cid:n1@x\" data-e3-type=\"application/vnd.e3.note\">",
                             (UXHTMLViewDelegate*)new Store()), true);
    win.tree.finalise();
    win.displayAll();
    i32 pc0 = hears.partChanges;
    i32 dc0 = hears.changes;
    ck(UXDocView.partDidChange(dv.viewOfBlock((u32)1)) && hears.partChanges == pc0 + (i32)1 && hears.changes == dc0 + (i32)1,
       "a part's view says it changed: docPartDidChange, then docDidChange");
    ck(!UXDocView.partDidChange(new UXView()), "...and a view in no document is told no");
    gDropTakesFiles = &w32TakesFiles;
    gDropStepEndsUnheld = true; // Win32's step ends at once with no button held
    gFails = gFails + composeChecks(app, &w32Framed, true);
    Stdio.printf(gFails == (i32)0 ? "PASS: documents with live parts (Win32)\n" : "FAIL: %d check(s)\n", gFails);
    }
