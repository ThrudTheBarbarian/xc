// test_win32_textview.xc — UXTextView on Win32: a native RichEdit, content in and out as attributed
// runs, the selection, bold/italic/underline and alignment on the selection, typing in the style
// before it, emoji, and undo and redo (the view's own: the RichEdit's is off).  Typing is WM_CHAR sent
// to the RichEdit, as a key press makes it; the undo keys are the path the message loop takes for them.
#import <Stdio.xc>
#import "UXWin32Driver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXTextView.xc"
#import "UXRsc.xc"
#import "UXRscJson.xc"
#import "UXRscWrite.xc"
#import "UXGeometry.xc"
#import "UXHTMLText.xc"
#import "format_checks.xc"

// the RichEdit's typing: each character as the WM_CHAR a key press makes (ASCII here)
void w32Type(i32 handle, i32 node, u8* text)
    {
    W32TextView* r = W32TextView.at(handle, node);
    for (i32 i = (i32)0; r != (W32TextView*)0 && text[i] != (u8)0; i = i + (i32)1)
        {
        SendMessageA(r.hwnd, (u32)$0102, (pointer)(u32)text[i], (pointer)0); // WM_CHAR
        }
    }
// Control-Z (redo: with Shift), as the message loop hands it on; and Control-A as the RichEdit does it
i32 w32Key(i32 handle, i32 node, i32 key, i32 shift)
    {
    W32TextView* r = W32TextView.at(handle, node);
    if (r == (W32TextView*)0)
        {
        return (i32)0;
        }
    if (key == (i32)122)
        {
        r.undoKey(shift != (i32)0);
        return (i32)1;
        }
    if (key == (i32)97)
        {
        r.userMoved = true;
        r.select((i32)0, (i32)-1);
        return (i32)1;
        }
    return (i32)0;
    }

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
// the native paragraph and character format at byte b: the paragraph's start indent and its later
// lines' extra indent (pixels), and whether the character is struck through and underlined
i32 w32Para(i32 handle, i32 node, i32 b, i32* start, i32* hang, i32* strike, i32* under)
    {
    W32TextView* r = W32TextView.at(handle, node);
    if (r == (W32TextView*)0)
        {
        return (i32)0;
        }
    String* t = r.tv.text();
    i32 i = W32TextView.u16At(t.cString(), (i32)t.byteLength(), b);
    i32 pf = r.paragraphAt(i);
    start[0] = ((pf >> (i32)8) & (i32)7) * (i32)24;
    hang[0] = (pf & (i32)2048) != (i32)0 ? (i32)18 : (i32)0;
    i32 f = (i32)0;
    i32 c = (i32)0;
    i32 z = (i32)0;
    r.formatOf(i, i + (i32)1, &f, &c, &z);
    strike[0] = (f & (i32)64) != (i32)0 ? (i32)1 : (i32)0;
    under[0] = (f & (i32)4) != (i32)0 ? (i32)1 : (i32)0;
    return (i32)1;
    }
// the full rich-text set, looked at in the RichEdit: the character and paragraph format at a byte
class W32Probe : FormatProbe
    {
    i32 handle;
    i32 look(UXTextView* tv, i32 b, i32* v, u8* fam, i32 cap)
        {
        W32TextView* r = W32TextView.at(handle, (i32)tv.index);
        if (r == (W32TextView*)0)
            {
            return (i32)0;
            }
        String* t = r.tv.text();
        i32 i = W32TextView.u16At(t.cString(), (i32)t.byteLength(), b);
        i32 s0 = (i32)0;
        i32 s1 = (i32)0;
        r.quiet = r.quiet + (i32)1;
        r.selection(&s0, &s1);
        r.select(i, i + (i32)1);
        u8 cf[116];
        r.zero(&cf[0], (i32)116);
        ((u32*)&cf[0])[0] = (u32)116;
        SendMessageA(r.hwnd, (u32)EM_GETCHARFORMAT, (pointer)SCF_SELECTION, (pointer)&cf[0]);
        u32 fx = ((u32*)&cf[0])[2];
        v[0] = (((i32*)&cf[0])[3] + (i32)7) / (i32)15;
        v[1] = (fx & (u32)1) != (u32)0 ? (i32)1 : (i32)0;
        i32 bb = (i32)((u32*)&cf[0])[24];
        v[2] = (fx & (u32)CFE_AUTOBACKCOLOR) != (u32)0 ? (i32)0
               : ((i32)$1000000 | ((bb & (i32)255) << (i32)16) | (bb & (i32)$FF00) | ((bb >> (i32)16) & (i32)255));
        u16* face = (u16*)&cf[26];
        i32 k = (i32)0;
        while (k < cap - (i32)1 && k < (i32)31 && face[k] != (u16)0)
            {
            fam[k] = (u8)face[k];
            k = k + (i32)1;
            }
        fam[k] = (u8)0;
        u8 pf[188];
        r.zero(&pf[0], (i32)188);
        ((u32*)&pf[0])[0] = (u32)188;
        SendMessageA(r.hwnd, (u32)EM_GETPARAFORMAT, (pointer)0, (pointer)&pf[0]);
        v[3] = ((i32*)&pf[0])[3] / (i32)15;
        i32 wa = (i32)((u16*)&pf[24])[0];
        v[4] = wa == (i32)2 ? (i32)1 : (wa == (i32)3 ? (i32)2 : (wa == (i32)4 ? (i32)3 : (i32)0));
        r.select(s0, s1);
        r.quiet = r.quiet - (i32)1;
        return (i32)1;
        }
    void type(UXTextView* tv, u8* text)
        {
        w32Type(handle, (i32)tv.index, text);
        }
    }
// Control with a letter (b, i, u) at the RichEdit, through the message loop
i32 w32CtrlKey(i32 handle, i32 node, i32 key, i32 shift)
    {
    W32TextView* r = W32TextView.at(handle, node);
    if (r == (W32TextView*)0)
        {
        return (i32)0;
        }
    ctrlKey(r.hwnd, (u32)(key - (i32)32), shift != (i32)0); // the letter's virtual key is its capital
    return (i32)1;
    }
class FormOwner : Object<UXDesignable>
    {
    bool setOutlet(u8* name, Object* value)
        {
        return false;
        }
    bool wireAction(u8* name, UXControl* control)
        {
        return false;
        }
    }
UXView* formNamed(UXRscInstance* ni, u8* name)
    {
    for (u32 i = (u32)0; i < ni.objs.count(); i = i + (u32)1)
        {
        UXRscObject* o = (UXRscObject* ?)ni.objs.get(i);
        if (o.name != (u8*)0 && String.withCString(o.name).equals(String.withCString(name)))
            {
            return (UXView* ?)ni.views.get(i);
            }
        }
    return (UXView*)0;
    }
i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
void eqi(i32 got, i32 want, u8* what)
    {
    Stdio.printf("  %s %s = %d (want %d)\n", got == want ? (u8*)"ok  " : (u8*)"FAIL", what, got, want);
    if (got != want)
        {
        gFails = gFails + 1;
        }
    }
bool streq(u8* a, u8* b)
    {
    i32 i = (i32)0;
    while (a[i] != (u8)0 && a[i] == b[i])
        {
        i = i + (i32)1;
        }
    return a[i] == b[i];
    }
bool textIs(UXTextView* tv, u8* want)
    {
    String* t = tv.text();
    return streq(t.cString(), want);
    }
bool boldAt(UXTextView* tv, i32 i)
    {
    return UXTextStyle.at(tv.attributedText(), i).bold;
    }

class Watcher : Object<UXTextViewDelegate>
    {
    i32 changes;
    i32 selections;
    void init(void)
        {
        changes = (i32)0;
        selections = (i32)0;
        }
    void textDidChange(UXTextView* tv)
        {
        changes = changes + (i32)1;
        }
    void selectionDidChange(UXTextView* tv)
        {
        selections = selections + (i32)1;
        }
    }

void main(void)
    {
    UXWin32Driver* d = new UXWin32Driver();
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    d.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    gApp = app;

    // ---- the model, before there is a native view ----
    UXTextView* tv = new UXTextView();
    Watcher* w = new Watcher();
    tv.delegate = w;
    tv.setText(String.withCString((u8*)"hello world"));
    ck(!tv.isNative(), "model: no native view yet");
    tv.setSelectedRange(Range.make((i32)0, (i32)5));
    tv.toggleBold();
    ck(boldAt(tv, (i32)0) && boldAt(tv, (i32)4) && !boldAt(tv, (i32)5), "model: bold over the selection only");
    tv.toggleBold();
    ck(!boldAt(tv, (i32)0), "model: toggling an all-bold selection turns it off");
    tv.undo();
    ck(boldAt(tv, (i32)0), "model: undo brings the bold back");
    tv.redo();
    ck(!boldAt(tv, (i32)0), "model: redo takes it away again");
    tv.setSelectedRange(Range.make((i32)11, (i32)0));
    tv.insertText(String.withCString((u8*)"!"));
    ck(textIs(tv, (u8*)"hello world!"), "model: typing at the caret");
    eqi(tv.selectedRange().loc, (i32)12, "model: the caret moves past what was typed");
    ck(w.changes >= (i32)4, "model: the delegate hears each change");

    // ---- the native view ----
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Text", UXGeom.make((i16)60, (i16)60, (i16)400, (i16)300), content);
    gDrv = d;
    gWinT = win;
    app.addWindow(win);
    content.addSubview(tv, UXGeom.make((i16)10, (i16)10, (i16)380, (i16)280));
    win.tree.finalise();
    win.displayAll();
    ck(tv.isNative(), "native: the backend made a RichEdit");
    eqi((i32)tv.kind(), (i32)UXKindTextView, "native: the node is a text view");
    tv.nativeDidChange(); // read the content back from the RichEdit
    ck(textIs(tv, (u8*)"hello world!"), "native: it shows the model's text");

    tv.setSelectedRange(Range.make((i32)6, (i32)5));
    Range* sel = tv.selectedRange();
    eqi(sel.loc, (i32)6, "native: the selection is set");
    eqi(sel.len, (i32)5, "native: ...over five bytes");
    tv.toggleBold();
    ck(boldAt(tv, (i32)6) && boldAt(tv, (i32)10) && !boldAt(tv, (i32)5) && !boldAt(tv, (i32)11),
       "native: bold reads back from the RichEdit over the selection only");
    tv.toggleItalic();
    tv.toggleUnderline();
    UXTextStyle* st = UXTextStyle.at(tv.attributedText(), (i32)8);
    ck(st.bold && st.italic && st.underline, "native: bold, italic and underline together");
    tv.undo();
    st = UXTextStyle.at(tv.attributedText(), (i32)8);
    ck(st.bold && st.italic && !st.underline, "native: undo takes off the last (underline)");
    tv.redo();
    st = UXTextStyle.at(tv.attributedText(), (i32)8);
    ck(st.underline, "native: redo puts it back");

    tv.setSelectedRange(Range.make((i32)0, (i32)0));
    tv.setAlignment((i32)UX_ALIGN_CENTER);
    eqi(UXTextStyle.at(tv.attributedText(), (i32)3).alignment, (i32)UX_ALIGN_CENTER,
        "native: alignment covers the paragraph the caret is in");

    // An emoji is four UTF-8 bytes (two UTF-16 units on the native side).
    tv.setSelectedRange(Range.make((i32)12, (i32)0));
    tv.insertText(String.withCString((u8*)" \U0001F44B"));
    eqi(tv.length(), (i32)17, "native: an emoji counts four bytes");
    eqi(tv.selectedRange().loc, (i32)17, "native: the caret is after the emoji, in bytes");
    tv.setSelectedRange(Range.make((i32)13, (i32)4));
    tv.toggleBold();
    ck(boldAt(tv, (i32)13), "native: an emoji can be styled");

    i32 before = w.changes;
    tv.setSelectedRange(Range.make((i32)0, (i32)0));
    w32Type(win.handle, (i32)tv.index, (u8*)"Oh, ");
    ck(w.changes > before, "native: the user's typing reaches the delegate");
    String* all = tv.text();
    ck(streq(all.cString(), (u8*)"Oh, hello world! \U0001F44B"), "native: ...and the model");
    ck(boldAt(tv, (i32)10), "native: styles survive typing before them");
    tv.undo();
    ck(textIs(tv, (u8*)"hello world! \U0001F44B"), "native: undo takes the typing back out");

    // The editing keys reach the view's own handler.  (Not cut, copy and paste: they would replace
    // what is on the clipboard of whoever runs this.)  Typing "Ah " is three inserts and one step.
    eqi(w32Key(win.handle, (i32)tv.index, (i32)97, (i32)0), (i32)1, "keys: select all is taken");
    eqi(tv.selectedRange().len, tv.length(), "keys: ...and selects everything");
    tv.setSelectedRange(Range.make((i32)0, (i32)0));
    w32Type(win.handle, (i32)tv.index, (u8*)"A");
    w32Type(win.handle, (i32)tv.index, (u8*)"h");
    w32Type(win.handle, (i32)tv.index, (u8*)" ");
    w32Key(win.handle, (i32)tv.index, (i32)122, (i32)0);
    ck(textIs(tv, (u8*)"hello world! \U0001F44B"), "keys: Control-Z undoes the typing, as one step");
    w32Key(win.handle, (i32)tv.index, (i32)122, (i32)1);
    ck(textIs(tv, (u8*)"Ah hello world! \U0001F44B"), "keys: Shift-Control-Z redoes it");

    // Typed text takes the style before it, or the one chosen at an empty selection.  "world" is bold (bytes 9..14 of "Ah hello world! ..."), so an "s" after it is.
    tv.setSelectedRange(Range.make((i32)14, (i32)0));
    w32Type(win.handle, (i32)tv.index, (u8*)"s");
    ck(textIs(tv, (u8*)"Ah hello worlds! \U0001F44B") && boldAt(tv, (i32)14), "typing: takes the style before it");
    tv.setSelectedRange(Range.make((i32)0, (i32)0));
    tv.toggleUnderline();
    w32Type(win.handle, (i32)tv.index, (u8*)"U");
    ck(UXTextStyle.at(tv.attributedText(), (i32)0).underline && !UXTextStyle.at(tv.attributedText(), (i32)1).underline,
       "typing: an empty selection's style applies to what is typed next");

    // The look: text with no colour or size of its own takes the view's ink and default size, and
    // reads back as having none; a colour of its own stays.
    tv.setBackgroundColor((i32)0x202428);
    tv.setInk((i32)0xE8E8E8);
    tv.setCaretColor((i32)0xFFCC00);
    tv.setSelectionColor((i32)0x3A5A8A);
    tv.setDefaultFontSize((i32)18);
    AttributedString* lk = AttributedString.withString(String.withCString((u8*)"ink red"));
    UXTextStyle.setColor(lk, (i32)0xC03020, (i32)4, (i32)3);
    tv.setAttributedText(lk);
    tv.nativeDidChange();
    UXTextStyle* s0 = UXTextStyle.at(tv.attributedText(), (i32)0);
    UXTextStyle* s5 = UXTextStyle.at(tv.attributedText(), (i32)5);
    ck(s0.color == (i32)-1 && s0.size == (i16)0, "look: text in the ink and default size reads back as plain");
    eqi(s5.color, (i32)0xC03020, "look: a colour of its own stays");
    tv.setMonospace(true);
    tv.nativeDidChange();
    ck(!UXTextStyle.at(tv.attributedText(), (i32)0).monospace, "look: a monospace default is not read back as a style");
    tv.setMonospace(false);
    tv.setInk((i32)-1);
    tv.setBackgroundColor((i32)-1);
    tv.setDefaultFontSize((i32)0);

    // Content set by the app replaces everything and is not an undo step.
    AttributedString* as = AttributedString.withString(String.withCString((u8*)"plain bold"));
    UXTextStyle.setBold(as, true, (i32)6, (i32)4);
    tv.setAttributedText(as);
    ck(textIs(tv, (u8*)"plain bold") && boldAt(tv, (i32)6) && !boldAt(tv, (i32)0),
       "native: setAttributedText round-trips its runs");

    // ---- a placeholder while the text is empty, painted over the RichEdit, and the counts ----
    tv.setText(String.withCString((u8*)""));
    tv.setPlaceholder((u8*)"Add a note");
    W32TextView* pr = W32TextView.at(win.handle, (i32)tv.index);
    ck(pr != (W32TextView*)0 && streq(pr.placeholder, (u8*)"Add a note") && tv.showsPlaceholder(),
       "placeholder: copied and given to the RichEdit");
    i32 painted0 = pr != (W32TextView*)0 ? pr.phPaints : (i32)0;
    if (pr != (W32TextView*)0)
        {
        InvalidateRect(pr.hwnd, (pointer)0, (i32)1);
        UpdateWindow(pr.hwnd);
        }
    ck(pr != (W32TextView*)0 && pr.phPaints > painted0, "...painted over the empty RichEdit");
    UXLabel* count = new UXLabel();
    tv.setCountLabel(count, true);
    w32Type(win.handle, (i32)tv.index, (u8*)"Bob kept the keys");
    i32 painted1 = pr != (W32TextView*)0 ? pr.phPaints : (i32)0;
    if (pr != (W32TextView*)0)
        {
        InvalidateRect(pr.hwnd, (pointer)0, (i32)1);
        UpdateWindow(pr.hwnd);
        }
    ck(pr != (W32TextView*)0 && pr.phPaints == painted1 && !tv.showsPlaceholder(), "typing: it is no longer painted");
    ck(tv.wordCount() == (i32)4 && streq(count.title, (u8*)"4 words"), "4 words, and the count label follows the typing");

    // ---- formatting: quotes, lists, strikethrough and links in the native view ----
    tv.setHTMLText((u8*)"<blockquote><div>said</div></blockquote><ul><li>item</li></ul><div><s>gone</s> <a href=\"https://e.example\">site</a></div>");
    i32 pa = (i32)0;
    i32 pb = (i32)0;
    i32 sk = (i32)0;
    i32 ul = (i32)0;
    w32Para(win.handle, (i32)tv.index, (i32)1, &pa, &pb, &sk, &ul);
    Stdio.printf("    (quoted: %d %d)\n", pa, pb);
    ck(pa == (i32)24 && pb == (i32)0, "native: a quoted paragraph indented one level");
    w32Para(win.handle, (i32)tv.index, (i32)6, &pa, &pb, &sk, &ul);
    Stdio.printf("    (item: %d %d)\n", pa, pb);
    ck(pa == (i32)0 && pb == (i32)18, "...a list item's later lines hang past its marker");
    i32 gone = (i32)5 + (i32)9; // "said\n" then the item's bullet, space and "item\n" (4 + 5 bytes)
    w32Para(win.handle, (i32)tv.index, gone, &pa, &pb, &sk, &ul);
    ck(sk == (i32)1, "...strikethrough");
    w32Para(win.handle, (i32)tv.index, gone + (i32)5, &pa, &pb, &sk, &ul);
    ck(ul == (i32)1 && sk == (i32)0, "...a link shown underlined");
    tv.setSelectedRange(Range.make(tv.length(), (i32)0));
    w32Type(win.handle, (i32)tv.index, (u8*)"!");
    String* fh = tv.htmlText();
    Stdio.printf("    (html after typing: %s)\n", fh.cString());
    ck(fh.contains(String.withCString((u8*)"<blockquote type=\"cite\">")) && fh.contains(String.withCString((u8*)"<ul>\n<li>item</li>")) &&
       fh.contains(String.withCString((u8*)"<s>gone</s>")) && fh.contains(String.withCString((u8*)"<a href=\"https://e.example\">site</a>!")),
       "after typing natively: the quote, the item, the strikethrough and the link all still there");
    tv.setText(String.withCString((u8*)"one\ntwo"));
    tv.setSelectedRange(Range.make((i32)0, (i32)7));
    tv.toggleList((i32)UX_LIST_NUMBER);
    ck(tv.text().equals(String.withCString((u8*)"1. one\n2. two")), "native: a numbered list by command");
    tv.setSelectedRange(Range.make((i32)0, (i32)0));
    tv.increaseQuoteLevel();
    w32Para(win.handle, (i32)tv.index, (i32)0, &pa, &pb, &sk, &ul);
    Stdio.printf("    (quoted item: %d %d)\n", pa, pb);
    ck(pa == (i32)24 && pb == (i32)18, "...the first item quoted: indented, its later lines hanging past the marker");
    tv.setSelectedRange(Range.make((i32)3, (i32)3));
    w32CtrlKey(win.handle, (i32)tv.index, (i32)98, (i32)0);
    ck(boldAt(tv, (i32)3) && !boldAt(tv, (i32)0), "Control-B in the native view: the selection bold");
    String* beforeChords = tv.text();
    w32CtrlKey(win.handle, (i32)tv.index, (i32)105, (i32)0);
    w32CtrlKey(win.handle, (i32)tv.index, (i32)117, (i32)0);
    UXTextStyle* ks = UXTextStyle.at(tv.attributedText(), (i32)3);
    ck(ks.italic && ks.underline, "...Control-I and Control-U");
    ck(tv.text().equals(beforeChords) && tv.selectedRange().loc == (i32)3 && tv.selectedRange().len == (i32)3,
       "...and no character typed by them (Control-I's Tab over the selection on real Windows)");

    // ---- the full set: headings, fonts, sizes, colours, highlights, alignment, indents ----
    W32Probe* probe = new W32Probe();
    probe.handle = win.handle;
    gFails = gFails + FormatChecks.run(content, tv, probe, (i32)270);

    // ---- a format bar in a JSON form, bound to the form's text view ----
    UXRscJson* jc = new UXRscJson();
    ck(jc.compile(String.withCString("{ \"uxrsc\": 1, \"forms\": [ { \"form\": \"Compose\", \"owner\": \"FormOwner\", \"width\": 400, \"height\": 240,\n"
        "  \"views\": [ { \"id\": \"bar\", \"class\": \"UXFormatBar\", \"buttons\": \"bold italic link\", \"top\": 0, \"left\": 0, \"width\": 120, \"height\": 26 },\n"
        "              { \"id\": \"body\", \"class\": \"UXTextView\", \"top\": 30, \"left\": 0, \"right\": 0, \"bottom\": 0 } ],\n"
        "  \"outlets\": { \"bar.target\": \"body\" } } ] }"), String.withCString("compose.rsc.json")),
       "a JSON form with a format bar compiles, its outlet the bar's");
    Data* jb = UXRscWriter.write(jc.doc);
    UXView* content3 = new UXView();
    UXWindow* win3 = new UXWindow();
    win3.open((u8*)"Compose", UXGeom.make((i16)80, (i16)80, (i16)400, (i16)240), content3);
    UXRscInstance* jni = UXRsc.loadDocAs(UXRscReader.read(jb.bytes(), (i32)jb.length()), (i32)0, (i32)UXR_V_DESKTOP, (i32)UXR_V_ORIENT_NONE,
                                         (UXDesignable*)new FormOwner(), content3);
    UXFormatBar* fbar = (UXFormatBar* ?)(Object*)formNamed(jni, (u8*)"bar");
    UXTextView* body = (UXTextView* ?)(Object*)formNamed(jni, (u8*)"body");
    ck(fbar != (UXFormatBar*)0 && body != (UXTextView*)0 && fbar.target == body, "...loaded: the bar's target is the form's text view");
    ck(fbar != (UXFormatBar*)0 && fbar.buttonFor((i32)UX_FMT_CMD_LINK) != (UXFormatButton*)0 && fbar.buttonFor((i32)UX_FMT_CMD_UNDERLINE) == (UXFormatButton*)0,
       "...with the buttons the form names");
    if (fbar != (UXFormatBar*)0 && body != (UXTextView*)0)
        {
        win3.tree.finalise();
        win3.displayAll();
        body.setText(String.withCString((u8*)"make this bold"));
        body.setSelectedRange(Range.make((i32)10, (i32)4));
        fbar.perform((i32)UX_FMT_CMD_BOLD);
        ck(boldAt(body, (i32)10) && fbar.isOn((i32)UX_FMT_CMD_BOLD), "...its Bold acts on the RichEdit, and shows it");

        // Wine's RichEdit has no spell checker and keeps no IMF_SPELLCHECKING; Windows 8 and later do
        bool wine = GetProcAddress(LoadLibraryA((u8*)"ntdll.dll"), (u8*)"wine_get_version") != (pointer)0;
        i32 on = wine ? (i32)0 : (i32)UX_SPELL_TYPING;
        Stdio.printf("-- spelling%s\n", wine ? " (Wine: its RichEdit has no checker, so it reads back off)" : "");
        body.setText(String.withCString((u8*)"Teh quikc brown fox"));
        String* sh0 = UXHTMLText.fromAttributed(body.attributedText(), (i32)0);
        ck(body.nativeSpelling() == on, "spelling: the RichEdit checks spelling as the user types, by default");
        body.setGrammarChecking(true);
        ck(body.nativeSpelling() == on, "spelling: grammar asked for, RichEdit still checks spelling only");
        ck(body.checkSpellingNow() == (i32)-1 && !body.showSpellingPanel(), "spelling: no check on request and no panel on Windows");
        body.setEditable(false);
        ck(body.nativeSpelling() == (i32)0, "spelling: read-only, the RichEdit checks nothing");
        body.setEditable(true);
        body.setSpellChecking(false);
        ck(body.nativeSpelling() == (i32)0, "spelling: setSpellChecking(false): off in the RichEdit");
        body.setSpellChecking(true);
        ck(body.nativeSpelling() == on, "spelling: back on");
        ck(body.text().equals(String.withCString((u8*)"Teh quikc brown fox")) &&
           UXHTMLText.fromAttributed(body.attributedText(), (i32)0).equals(sh0), "spelling: the text and its HTML unchanged");
        }

    if (gFails == (i32)0)
        {
        Stdio.printf("PASS: UXTextView on Win32\n");
        }
    else
        {
        Stdio.printf("FAIL: %d check(s)\n", gFails);
        }
    }
