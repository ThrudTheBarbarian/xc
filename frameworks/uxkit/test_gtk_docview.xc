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
extern void ux_gtk_pump();
extern void ux_gtk_test_textview_edge_key(i32 handle, i32 node, i32 keyval);
extern void ux_gtk_test_window_key(i32 handle, i32 keyval);
extern i32 ux_gtk_test_focus_is_textview(i32 handle);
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
    ck((i32)f0.h == k0.contentHeight() && (i32)f1.y == (i32)f0.y + (i32)f0.h + (i32)UX_DOC_GAP && (i32)f1.w == (i32)300,
       "the blocks stand one under another, the text as tall as its text");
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
    Stdio.printf(gFails == (i32)0 ? "PASS: documents with live parts (GTK)\n" : "FAIL: %d check(s)\n", gFails);
    }
