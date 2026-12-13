// test_appkit_docview.xc — a document of rich text with live parts shown on AppKit (UXDocView,
// run_appkit_docview.sh): the reader lays text, a part its kind knows, a part no kind knows (its picture)
// and an image one under another, each text block as tall as its text, the view as tall as them all,
// and again narrower; the reader's text is read-only.  Composing, typing into a text block grows it
// and the view, the app hears it, the document comes back with the typed text, and before sending a
// part's picture is taken from the window.
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXDocView.xc"
#import "UXDocPrint.xc"
#import "docview_selection_body.xc"
#import "Files.xc"
void ux_ak_set_capture(i32 on);
extern void ux_ak_test_textview_type(i32 handle, i32 node, u8* text);
extern void ux_ak_test_runloop();
extern i32 ux_ak_test_textview_editable(i32 handle, i32 node);
extern void ux_ak_test_textview_command(i32 handle, i32 node, u8* sel);
extern i32 ux_ak_test_focus_node(i32 handle);
extern i32 ux_ak_test_field_focus(i32 handle, i32 node);
// a native field given AppKit's focus, as a click into it gives it
i32 akFieldFocus(i32 handle, i32 node)
    {
    return ux_ak_test_field_focus(handle, node);
    }
extern i32 ux_ak_test_acc_said(u8* out, i32 cap);
extern i32 ux_ak_test_pdf_font(u8* path, u8* out, i32 cap);
extern void ux_ak_test_responder_key(i32 handle, i32 keyCode, i32 ch, i32 mods);
extern i32 ux_ak_test_pdf_text(u8* path, u8* out, i32 cap);
u8* getenv(u8* name);
extern i32 ux_ak_test_textview_menu_undo(i32 handle, i32 node, i32 redo);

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
UXEvent* keyMod(u16 k, u16 mods)
    {
    UXEvent* e = new UXEvent();
    e.key = k;
    e.modifiers = mods;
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
// a kind that says how tall it is at a width (a sheet: a formula bar over its grid)
class TallKind : Object<UXPartKind>
    {
    u8* partType(void)
        {
        return (u8*)"application/vnd.e3.tall";
        }
    u8* partName(void)
        {
        return (u8*)"Tall";
        }
    UXView* makePartView(Data* source, bool editable)
        {
        return new NoteView();
        }
    i32 partHeight(Data* source, i32 width)
        {
        return width / (i32)2 + (i32)30;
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
        GridView* g = new GridView();
        g.setAccessibilityLabel((u8*)"Grid, 2 rows");
        return g;
        }
    }
class Hears : Object<UXDocViewDelegate>
    {
    i32 changes;
    i32 heights;
    u8* docUnreadablePartNote(UXDocView* v, UXDocPart* p)
        {
        return (u8*)"Made with a newer e3mail";
        }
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
void main(void)
    {
    ux_ak_set_capture((i32)1);
    UXAppKitDriver* d = new UXAppKitDriver();
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    d.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)d);
    gApp = app;
    UXParts.add((UXPartKind*)new NoteKind());
    UXParts.add((UXPartKind*)new TallKind());
    UXParts.add((UXPartKind*)new GridKind());
    UXParts.add((UXPartKind*)new SelFormKind());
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
    ck(ux_ak_test_textview_editable(win.handle, (i32)t0.index) == (i32)2, "the reader's text is read-only, still selectable");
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
    ck(ux_ak_test_textview_editable(win.handle, (i32)c0.index) == (i32)3, "composing, the text is editable");
    i32 before = (i32)dv.frame().h;
    i32 heard = hears.changes;
    c0.setSelectedRange(Range.make(c0.length(), (i32)0));
    ux_ak_test_textview_type(win.handle, (i32)c0.index, (u8*)"\nhere are the figures\nfor the quarter");
    ux_ak_test_runloop();
    win.displayAll();
    Stdio.printf("  (composing: %d before typing, %d after)\n", before, (i32)dv.frame().h);
    ck((i32)dv.frame().h > before && (i32)dv.viewOfBlock((u32)1).frame().y > (i32)c0.frame().y + (i32)c0.frame().h - (i32)1,
       "typing lines grows the block and the view, and the part moves down");
    ck(hears.changes > heard && hears.heights > (i32)0, "...and the app hears the document change and its height");
    UXDoc* out = dv.doc();
    ck(has(out.toHTML().cString(), (u8*)"for the quarter"), "the document comes back with the typed text");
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
    // the caret across blocks
    dv.setDoc(UXDoc.fromHTML((u8*)"<p>Hi Bob,</p><img src=\"cid:n1.pic@x\" width=\"300\" height=\"120\" alt=\"Note\" data-e3-part=\"cid:n1@x\" data-e3-type=\"application/vnd.e3.note\"><p>Alice</p>",
                             (UXHTMLViewDelegate*)new Store()), true);
    win.tree.finalise();
    win.displayAll();
    UXTextView* k0 = (UXTextView*)dv.viewOfBlock((u32)0);
    UXTextView* k2 = (UXTextView*)dv.viewOfBlock((u32)2);
    k0.focusAt(true);
    ux_ak_test_textview_command(win.handle, (i32)k0.index, (u8*)"moveUp:");
    ck(dv.selectedPart == (i32)-1, "up from the first block's first line: nowhere to go, the text view keeps it");
    ux_ak_test_textview_command(win.handle, (i32)k0.index, (u8*)"moveDown:");
    win.displayAll();
    ck(dv.selectedPart == (i32)1 && win.firstResponder == (UXResponder*)dv, "down from the last line: the part below is selected, and the view has the keyboard");
    Stdio.printf("  (AppKit's focus: node %d; the document view is %d)\n", ux_ak_test_focus_node(win.handle), (i32)dv.index);
    ck(ux_ak_test_focus_node(win.handle) == (i32)dv.index, "...AppKit's own focus too (the drawn view's focus proxy), so real keys reach it");
    win.dispatchKey(keyEv((u16)UX_KEY_DOWN));
    ck(dv.selectedPart == (i32)-1 && win.firstResponder == (UXResponder*)k2 && k2.selectedRange().loc == (i32)0, "down again: into the text below, at its start");
    ux_ak_test_textview_command(win.handle, (i32)k2.index, (u8*)"moveLeft:");
    ck(dv.selectedPart == (i32)1, "left at its start: the part above is selected");
    win.dispatchKey(keyEv((u16)UX_KEY_UP));
    ck(dv.selectedPart == (i32)-1 && win.firstResponder == (UXResponder*)k0 && k0.selectedRange().loc == k0.length(), "up from the part: the text above, at its end");
    ux_ak_test_textview_command(win.handle, (i32)k2.index, (u8*)"deleteBackward:");
    ck(dv.selectedPart == (i32)1, "Backspace at the start of the text below a part selects the part");
    win.dispatchKey(keyEv((u16)UX_KEY_BACKSPACE));
    win.displayAll();
    UXDoc* kd = dv.doc();
    UXTextView* kj = (UXTextView*)dv.viewOfBlock((u32)0);
    ck(kd.count() == (u32)1 && kd.blockAt((u32)0).text.text().equals(String.withCString((u8*)"Hi Bob,\nAlice")), "...and Backspace again removes it, the text either side joined");
    ck(win.firstResponder == (UXResponder*)kj && kj.selectedRange().loc == (i32)7, "...with the caret where the two met");
    // a part of a version the kind cannot read: its picture, the app's note under it, no view of it
    dv.setDoc(UXDoc.fromHTML((u8*)"<p>From the future:</p><img src=\"cid:u1.pic@x\" width=\"200\" height=\"100\" alt=\"Note\" data-e3-part=\"cid:n1@x\" data-e3-type=\"application/vnd.e3.note; version=2.0\">",
                             (UXHTMLViewDelegate*)new Store()), false);
    win.tree.finalise();
    win.displayAll();
    UXDocPicture* fut = (UXDocPicture* ?)dv.viewOfBlock((u32)1);
    ck(fut != (UXDocPicture*)0 && fut.image != (UXImage*)0 && dv.doc().blockAt((u32)1).part.view == (UXView*)0,
       "a part of a newer major version: shown as its picture, no view made of it");
    ck(fut != (UXDocPicture*)0 && fut.note != (u8*)0 && has(fut.note, (u8*)"newer e3mail") && (i32)fut.frame().h == (i32)100 + (i32)UX_DOC_NOTE_H,
       "...with the app's line under it, its box taller by the line");
    // undo: typing and the document's own changes in one history
    dv.setDoc(UXDoc.fromHTML((u8*)"<p>Hi Bob,</p><img src=\"cid:n1.pic@x\" width=\"300\" height=\"120\" alt=\"Note\" data-e3-part=\"cid:n1@x\" data-e3-type=\"application/vnd.e3.note\"><p>Alice</p>",
                             (UXHTMLViewDelegate*)new Store()), true);
    win.tree.finalise();
    win.displayAll();
    UXDocPart* u1 = dv.doc().blockAt((u32)1).part;
    UXView* u1view = u1.view;
    UXTextView* u0 = (UXTextView*)dv.viewOfBlock((u32)0);
    UXTextView* u2 = (UXTextView*)dv.viewOfBlock((u32)2);
    u2.focusAt(true);
    ux_ak_test_textview_type(win.handle, (i32)u2.index, (u8*)" Smith");
    ux_ak_test_runloop();
    ck(u2.text().equals(String.withCString((u8*)"Alice Smith")) && dv.canUndo(), "undo: typing goes into the document's history");
    u2.focusAt(false);
    ux_ak_test_textview_command(win.handle, (i32)u2.index, (u8*)"deleteBackward:");
    win.dispatchKey(keyEv((u16)UX_KEY_BACKSPACE));
    win.displayAll();
    ck(dv.doc().count() == (u32)1 && dv.doc().blockAt((u32)0).text.text().equals(String.withCString((u8*)"Hi Bob,\nAlice Smith")), "...a part removed with Backspace, the text joined");
    UXTextView* uj = (UXTextView*)dv.viewOfBlock((u32)0);
    ck(ux_ak_test_textview_menu_undo(win.handle, (i32)uj.index, (i32)0) == (i32)1, "Undo from the Edit menu (the first responder's undo manager) is enabled and taken");
    win.displayAll();
    UXDoc* ud = dv.doc();
    ck(ud.count() == (u32)3 && ud.blockAt((u32)1).part == u1 && dv.viewOfBlock((u32)1) == u1view && (NoteView* ?)u1view != (NoteView*)0,
       "...the part comes back: the same part, its live view");
    ck(ud.blockAt((u32)0).text.text().equals(String.withCString((u8*)"Hi Bob,")) && ud.blockAt((u32)2).text.text().equals(String.withCString((u8*)"Alice Smith")),
       "...and the text either side as it was");
    UXTextView* ut = (UXTextView*)dv.viewOfBlock((u32)2);
    ck(ux_ak_test_textview_menu_undo(win.handle, (i32)ut.index, (i32)0) == (i32)1 && dv.doc().blockAt((u32)2).text.text().equals(String.withCString((u8*)"Alice")),
       "Undo again: the typing before it is taken back");
    ck(ux_ak_test_textview_menu_undo(win.handle, (i32)ut.index, (i32)1) == (i32)1 && dv.doc().blockAt((u32)2).text.text().equals(String.withCString((u8*)"Alice Smith")),
       "Redo: the typing again");
    ck(ux_ak_test_textview_menu_undo(win.handle, (i32)ut.index, (i32)1) == (i32)1 && dv.doc().count() == (u32)1, "Redo again: the part removed again");
    dv.undo();
    win.displayAll();
    UXTextView* ui = (UXTextView*)dv.viewOfBlock((u32)0);
    ui.setSelectedRange(Range.make((i32)2, (i32)0));
    dv.noteFocus(ui);
    dv.insertPartAtCaret((u8*)"application/vnd.e3.note");
    ck(dv.doc().count() == (u32)5, "a part inserted at the caret (five blocks)");
    dv.undo();
    win.displayAll();
    ck(dv.doc().count() == (u32)3 && dv.doc().blockAt((u32)0).text.text().equals(String.withCString((u8*)"Hi Bob,")), "...undone: the text whole again, three blocks");
    // a part's view asks for another height (a sheet that gained a chart)
    dv.setDoc(UXDoc.fromHTML((u8*)"<p>A</p><img src=\"cid:n1.pic@x\" width=\"300\" height=\"120\" alt=\"Note\" data-e3-part=\"cid:n1@x\" data-e3-type=\"application/vnd.e3.note\"><p>B</p>",
                             (UXHTMLViewDelegate*)new Store()), false);
    win.tree.finalise();
    win.displayAll();
    UXView* hv = dv.viewOfBlock((u32)1);
    i32 hy = (i32)dv.viewOfBlock((u32)2).frame().y;
    i32 hdoc = (i32)dv.frame().h;
    ck(UXDocView.partWantsHeight(hv, (i32)200), "a part's view asks for a new height, its document found from its superviews");
    i32 hwas = (i32)192; // the document's width, its box's shape (300x120 at 480)
    ck((i32)hv.frame().h == (i32)200 && (i32)dv.viewOfBlock((u32)2).frame().y == hy + (i32)200 - hwas && (i32)dv.frame().h == hdoc + (i32)200 - hwas
       && dv.doc().blockAt((u32)1).part.height == (i32)200,
       "...its box takes it, the text after it moves down, the document grows");
    ck(!UXDocView.partWantsHeight(new UXView(), (i32)50), "...and a view in no document is told no");
    // printing a document: its text, each part as its picture (made from its view first), to a PDF
    dv.setDoc(UXDoc.fromHTML((u8*)"<p>Print me</p><img src=\"cid:n1.pic@x\" width=\"300\" height=\"120\" alt=\"Note\" data-e3-part=\"cid:n1@x\" data-e3-type=\"application/vnd.e3.note\"><p>The end</p>",
                             (UXHTMLViewDelegate*)new Store()), false);
    win.tree.finalise();
    win.displayAll();
    u8* pdir = getenv((u8*)"UX_PRINT_DIR");
    u8* ppath = UXStr.append(pdir != (u8*)0 ? pdir : (u8*)"/tmp", (u8*)"/uxdocprint.pdf");
    bool printed = UXDocPrint.toPDF(dv.doc(), ppath);
    u8 ptext[2048];
    i32 ppages = ux_ak_test_pdf_text(ppath, &ptext[0], (i32)2048);
    Stdio.printf("  (printed %d: %d page(s), text: %s)\n", printed ? (i32)1 : (i32)0, ppages, &ptext[0]);
    ck(printed && ppages >= (i32)1 && has(&ptext[0], (u8*)"Print me") && has(&ptext[0], (u8*)"The end"), "a document prints to a PDF, with its text");
    u8 pfont[128];
    ux_ak_test_pdf_font(ppath, &pfont[0], (i32)128);
    Stdio.printf("  (printed in: %s)\n", &pfont[0]);
    ck(pfont[0] != (u8)0 && !has(&pfont[0], (u8*)"Times"), "...in a sans-serif face, not the print default (Times)");
    UXDocPart* pp = dv.doc().blockAt((u32)1).part;
    UXImage* ppic = pp.preview != (Data*)0 ? UXPng.decode(pp.preview.bytes(), (i32)pp.preview.length()) : (UXImage*)0;
    ck(ppic != (UXImage*)0 && (ppic.px[(ppic.h / (i32)2) * ppic.w + ppic.w / (i32)2] & (u32)$FFFFFF) == (u32)$FF8000,
       "...the part's picture made from its live view before printing (its kind draws orange)");
    ck(gUXDocPrintRes != (UXDocResources*)0 && gUXDocPrintRes.htmlViewResource((UXHTMLView*)0, (u8*)"cid:n1.pic@x") != (UXHTMLResource*)0,
       "...and served to the print job from the document's own parts");
    // a part selected is read out: its view's label and value
    dv.setDoc(UXDoc.fromHTML((u8*)"<p>Text</p><img src=\"cid:n1.pic@x\" width=\"300\" height=\"120\" alt=\"Note\" data-e3-part=\"cid:n1@x\" data-e3-type=\"application/vnd.e3.note\"><p>More</p>",
                             (UXHTMLViewDelegate*)new Store()), true);
    win.tree.finalise();
    win.displayAll();
    UXView* av = dv.viewOfBlock((u32)1);
    av.setAccessibilityLabel((u8*)"Spreadsheet, 4 rows, 3 columns");
    av.setAccessibilityValue((u8*)"selected B4, 1810");
    u8 said[256];
    i32 said0 = ux_ak_test_acc_said(&said[0], (i32)256);
    UXTextView* a0 = (UXTextView*)dv.viewOfBlock((u32)0);
    a0.focusAt(true);
    ux_ak_test_textview_command(win.handle, (i32)a0.index, (u8*)"moveDown:");
    i32 said1 = ux_ak_test_acc_said(&said[0], (i32)256);
    Stdio.printf("  (said: %s)\n", &said[0]);
    ck(dv.selectedPart == (i32)1 && said1 == said0 + (i32)1 && has(&said[0], (u8*)"Spreadsheet, 4 rows, 3 columns, selected B4, 1810"),
       "a part selected is read out once: its label and value");
    // a reopened draft: the part's picture is cropped small, its live view takes the document's width
    dv.setDoc(UXDoc.fromHTML((u8*)"<p>Draft</p><img src=\"cid:n1.pic@x\" width=\"200\" height=\"50\" alt=\"Tall\" data-e3-part=\"cid:n1@x\" data-e3-type=\"application/vnd.e3.tall\">",
                             (UXHTMLViewDelegate*)new Store()), true);
    win.tree.finalise();
    win.displayAll();
    UXRect tf = dv.viewOfBlock((u32)1).frame();
    Stdio.printf("  (reopened part: %dx%d)\n", (i32)tf.w, (i32)tf.h);
    ck((i32)tf.w == (i32)480 && (i32)tf.h == (i32)270, "a reopened draft's part with a small picture: its live view at the document's width, its kind's height");
    // into a part and out again with Control-Tab; Tab is the part's own
    dv.setDoc(UXDoc.fromHTML((u8*)"<p>Before</p><img src=\"cid:n1.pic@x\" width=\"300\" height=\"120\" alt=\"Grid\" data-e3-part=\"cid:n1@x\" data-e3-type=\"application/vnd.e3.grid\"><p>After</p>",
                             (UXHTMLViewDelegate*)new Store()), true);
    win.tree.finalise();
    win.displayAll();
    GridView* grid = (GridView* ?)dv.viewOfBlock((u32)1);
    UXTextView* g0 = (UXTextView*)dv.viewOfBlock((u32)0);
    UXTextView* g2 = (UXTextView*)dv.viewOfBlock((u32)2);
    g0.focusAt(true);
    u8 gsaid[256];
    i32 gs0 = ux_ak_test_acc_said(&gsaid[0], (i32)256);
    ux_ak_test_responder_key(win.handle, (i32)48, (i32)9, (i32)2); // Control-Tab, as AppKit delivers it
    ck(grid != (GridView*)0 && win.firstResponder == (UXResponder*)grid && ux_ak_test_focus_node(win.handle) == (i32)grid.index,
       "Control-Tab from the text: the part's view has the keyboard (AppKit's focus too)");
    ck(ux_ak_test_acc_said(&gsaid[0], (i32)256) == gs0 + (i32)1 && has(&gsaid[0], (u8*)"Grid, 2 rows"), "...and it is read out");
    ux_ak_test_responder_key(win.handle, (i32)48, (i32)9, (i32)0); // Tab
    ck(grid.tabs == (i32)1 && win.firstResponder == (UXResponder*)grid, "Tab in the part is the part's own");
    ux_ak_test_responder_key(win.handle, (i32)48, (i32)9, (i32)2); // Control-Tab
    ck(win.firstResponder == (UXResponder*)g2, "Control-Tab in the part: out to the text after it");
    ux_ak_test_responder_key(win.handle, (i32)48, (i32)9, (i32)3); // Shift-Control-Tab
    ck(win.firstResponder == (UXResponder*)grid, "Shift-Control-Tab from the text after it: back into the part");
    ux_ak_test_responder_key(win.handle, (i32)53, (i32)27, (i32)0); // Escape
    ck(win.firstResponder == (UXResponder*)g2, "Escape in the part: out to the text after it");
    dv.goTo((i32)1, false);
    win.dispatchKey(keyEv((u16)13));
    ck(win.firstResponder == (UXResponder*)grid, "a selected part: Return takes it into the part");
    gFails = gFails + selectionChecks(app, win, dv, (u8*)"application/vnd.e3.grid", &akFieldFocus);
    // a selection across blocks
    dv.setDoc(UXDoc.fromHTML((u8*)"<p>Hello world</p><img src=\"cid:n1.pic@x\" width=\"300\" height=\"120\" alt=\"Note\" data-e3-part=\"cid:n1@x\" data-e3-type=\"application/vnd.e3.note\"><p>Alice Smith</p>",
                             (UXHTMLViewDelegate*)new Store()), true);
    win.tree.finalise();
    win.displayAll();
    UXTextView* s0 = (UXTextView*)dv.viewOfBlock((u32)0);
    UXTextView* s2 = (UXTextView*)dv.viewOfBlock((u32)2);
    s0.focusAt(false);
    s0.setSelectedRange(Range.make((i32)6, (i32)5)); // "world"
    ux_ak_test_textview_command(win.handle, (i32)s0.index, (u8*)"moveRightAndModifySelection:");
    win.displayAll();
    ck(dv.isSpanning() && win.firstResponder == (UXResponder*)dv && dv.spanHasPart((i32)1), "Shift-Right at the selection's end: it goes on over the part, the document has the keyboard");
    // one step into the text below (the break between blocks, as between paragraphs), five over "Alice"
    for (i32 r = (i32)0; r < (i32)6; r = r + (i32)1)
        {
        win.dispatchKey(keyMod((u16)UX_KEY_RIGHT, (u16)UX_MOD_SHIFT));
        }
    win.displayAll();
    ck(s0.selectedRange().loc == (i32)6 && s0.selectedRange().len == (i32)5 && s2.selectedRange().loc == (i32)0 && s2.selectedRange().len == (i32)5,
       "...Shift-Right on into the text below: each block shows its share selected");
    win.dispatchKey(keyMod((u16)99, gUXCommandModifier));
    u8* cp = UXPasteboard.general().text();
    Stdio.printf("  (copied: '%s')\n", cp != (u8*)0 ? cp : (u8*)"-");
    ck(cp != (u8*)0 && has(cp, (u8*)"world") && has(cp, (u8*)"a note") && has(cp, (u8*)"Alice") && !has(cp, (u8*)"Smith"),
       "Command-C copies the span: the text and the part as words");
    win.dispatchKey(keyEv((u16)UX_KEY_BACKSPACE));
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
    win.dispatchKey(keyEv((u16)88)); // X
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
    Stdio.printf(gFails == (i32)0 ? "PASS: documents with live parts (AppKit)\n" : "FAIL: %d check(s)\n", gFails);
    }
