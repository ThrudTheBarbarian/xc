// docview_selection_body.xc -- UXDocViewDelegate.docSelectionDidChange, the same on every backend: the
// part the user is in, told once per change.  A document with the test's own sheet-like part (a drawn
// view that takes the keyboard) and a form part holding a native text field.  Each backend's test
// imports this, registers SelFormKind, and passes the platform's way of giving a native field the
// focus as a click would (0 where fields are drawn: a click goes through the window).
#import <Stdio.xc>
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXDocView.xc"

// a part holding a native text field (a form)
class SelFormView : UXView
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
class SelFormKind : Object<UXPartKind>
    {
    u8* partType(void)
        {
        return (u8*)"application/vnd.e3.selform";
        }
    u8* partName(void)
        {
        return (u8*)"Form";
        }
    UXView* makePartView(Data* source, bool editable)
        {
        return new SelFormView();
        }
    }
class SelCount : Object<UXDocViewDelegate>
    {
    i32 sels; // docSelectionDidChange calls
    i32 last; // the block the last one gave
    void docSelectionDidChange(UXDocView* v, i32 block)
        {
        sels = sels + (i32)1;
        last = block;
        }
    }
class SelStore : Object<UXHTMLViewDelegate>
    {
    }
i32 gSelFails = 0;
void selCk(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gSelFails = gSelFails + (i32)1;
        }
    }
// a press and release at the middle of v, dispatched as the run loop dispatches a backend's events
void selClick(UXApplication* app, UXWindow* win, UXView* v)
    {
    UXRect f = v.absoluteFrame();
    for (i32 k = (i32)0; k < (i32)2; k = k + (i32)1)
        {
        UXEvent* e = new UXEvent();
        e.kind = k == (i32)0 ? (u8)UXEventMouseDown : (u8)UXEventMouseUp;
        e.x = (i16)((i32)f.x + (i32)f.w / (i32)2);
        e.y = (i16)((i32)f.y + (i32)f.h / (i32)2);
        e.handle = win.handle;
        app.dispatchEvent(e);
        }
    }
void selKey(UXWindow* win, u16 k)
    {
    UXEvent* e = new UXEvent();
    e.kind = (u8)UXEventKeyDown;
    e.key = k;
    win.dispatchKey(e);
    }
// gridType: the test's part whose view takes the keyboard; nativeFocus(handle, node): the platform's
// focus given to a native field as a click gives it, or 0
i32 selectionChecks(UXApplication* app, UXWindow* win, UXDocView* dv, u8* gridType, callback nativeFocus i32(i32 handle, i32 node))
    {
    gSelFails = (i32)0;
    Stdio.printf("-- the part the user is in (docSelectionDidChange)\n");
    String* html = String.withFormat("<p>Before</p><img src=\"cid:g1.pic@x\" width=\"300\" height=\"120\" alt=\"Grid\" data-e3-part=\"cid:g1@x\" data-e3-type=\"%s\">"
                                     "<p>Middle</p><img src=\"cid:f1.pic@x\" width=\"300\" height=\"60\" alt=\"Form\" data-e3-part=\"cid:f1@x\" data-e3-type=\"application/vnd.e3.selform\"><p>After</p>",
                                     gridType);
    UXDocViewDelegate* was = dv.delegate;
    SelCount* c = new SelCount();
    dv.setDoc(UXDoc.fromHTML(html.cString(), (UXHTMLViewDelegate*)new SelStore()), true);
    dv.delegate = (UXDocViewDelegate*)c;
    win.tree.finalise();
    win.displayAll();
    UXView* grid = dv.viewOfBlock((u32)1);
    SelFormView* form = (SelFormView* ?)dv.viewOfBlock((u32)3);
    selCk(grid.acceptsFirstResponder() && form != (SelFormView*)0 && form.field != (UXTextField*)0, "a document with a sheet-like part and a form part");
    if (form == (SelFormView*)0 || form.field == (UXTextField*)0)
        {
        dv.delegate = was;
        return gSelFails;
        }
    dv.goTo((i32)1, false);
    selCk(c.sels == (i32)1 && c.last == (i32)1 && dv.selectedPart == (i32)1, "a part selected (its ring): told block 1");
    dv.goTo((i32)1, false);
    selCk(c.sels == (i32)1, "...selected again: not told again");
    selKey(win, (u16)13); // Return: into the part
    selCk(win.firstResponder == (UXResponder*)grid && c.sels == (i32)1, "Return takes the keyboard into it: the same part, not told again");
    selKey(win, (u16)UX_KEY_ESCAPE);
    selCk(c.sels == (i32)2 && c.last == (i32)-1, "Escape out to the text after it: told -1");
    selClick(app, win, grid);
    selCk(win.firstResponder == (UXResponder*)grid && c.sels == (i32)3 && c.last == (i32)1,
          "a click into the part's grid: it has the keyboard, told block 1");
    selClick(app, win, grid);
    selCk(c.sels == (i32)3, "...a second click in it: not told again");
    if (nativeFocus)
        {
        selCk(nativeFocus(win.handle, (i32)form.field.index) != (i32)0, "the form part's native field takes the platform's focus");
        }
    else
        {
        selClick(app, win, (UXView*)form.field);
        }
    selCk(win.firstResponder == (UXResponder*)form.field && c.sels == (i32)4 && c.last == (i32)3,
          "a native field in the form part takes the keyboard: the window follows, told block 3");
    dv.goTo((i32)4, false);
    selCk(c.sels == (i32)5 && c.last == (i32)-1, "to the text after it: told -1");
    dv.goTo((i32)3, false);
    selCk(c.sels == (i32)6 && c.last == (i32)3, "the form part selected: told block 3");
    dv.setDoc(new UXDoc(), true);
    selCk(c.sels == (i32)7 && c.last == (i32)-1, "a new document: told -1");
    dv.delegate = was;
    // a part with a source of the app's own (a saved part, or one pasted from another document)
    Stdio.printf("-- a part inserted with its own source (insertPartAtCaretWithSource)\n");
    Data* saved = Data.withBytes((u8*)"saved form", (u32)10);
    u32 n0 = dv.doc().count();
    UXDocPart* sp = dv.insertPartAtCaretWithSource((u8*)"application/vnd.e3.selform", saved);
    selCk(sp != (UXDocPart*)0 && String.withBytes(sp.source.bytes(), sp.source.length()).equals(String.withCString((u8*)"saved form")),
          "the part has the given source, not the kind's new one");
    selCk(sp != (UXDocPart*)0 && sp.source != saved && sp.cid.cString()[0] != (u8)0 && !sp.cid.equals(String.withCString((u8*)"f1@x")),
          "...a copy of it, under a fresh content id");
    i32 at = (i32)-1;
    for (u32 i = (u32)0; i < dv.doc().count(); i = i + (u32)1)
        {
        if (dv.doc().blockAt(i).part == sp)
            {
            at = (i32)i;
            }
        }
    selCk(sp != (UXDocPart*)0 && dv.doc().count() > n0 && at >= (i32)0 && dv.viewOfBlock((u32)at) != (UXView*)0,
          "...in the document at the caret, with its live view");
    UXDocPart* np = dv.insertPartAtCaretWithSource((u8*)"application/vnd.e3.selform", (Data*)0);
    selCk(np != (UXDocPart*)0 && !np.cid.equals(sp.cid), "no source: the kind's new one, another fresh content id");
    selCk(dv.insertPartAtCaretWithSource((u8*)"application/vnd.e3.nosuchkind", saved) == (UXDocPart*)0, "an unknown type: nil");
    return gSelFails;
    }
