// docview_container_body.xc -- container parts (UXPartKind.partChildren), the same on every backend: a
// tab container holding two parts takes them out of the document's flow and places them itself; a
// hidden tab's part is shown when the keyboard goes to it; the part the user is in is the child, not
// the container; parts move out of and into the container, the document's own edits, with undo; the
// container's picture is its first tab's.  Each backend's docview test reaches it through
// docview_compose_body.xc's composeChecks.
#import <Stdio.xc>
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXDocView.xc"
#import "UXSegmentedControl.xc"
#import "UXPng.xc"

i32 gContFails;
void contCk(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gContFails = gContFails + (i32)1;
        }
    }
Data* contBytes(u8* s)
    {
    u32 n = (u32)0;
    while (s[n] != (u8)0)
        {
        n = n + (u32)1;
        }
    return Data.withBytes(s, n);
    }
String* contText(Data* d)
    {
    return d != (Data*)0 ? String.withBytes(d.bytes(), d.length()) : String.withCString((u8*)"");
    }

// a solid swatch: its source is "r g b"; it takes the keyboard, as a sheet does
class ContSwatchView : UXView
    {
    i32 r;
    i32 g;
    i32 b;
    void drawRect(UXGraphics* gr, UXRect d)
        {
        gr.fillRectRGB(self.bounds(), r, g, b);
        }
    bool acceptsFirstResponder(void)
        {
        return true;
        }
    }
class ContSwatchKind : Object<UXPartKind>
    {
    u8* partType(void)
        {
        return (u8*)"application/vnd.test.swatch";
        }
    u8* partName(void)
        {
        return (u8*)"Swatch";
        }
    UXView* makePartView(Data* source, bool editable)
        {
        ContSwatchView* v = new ContSwatchView();
        String* text = contText(source);
        u8* s = text.cString();
        i32 vals[3];
        i32 n = (i32)0;
        i32 cur = (i32)0;
        for (i32 k = (i32)0; n < (i32)3; k = k + (i32)1)
            {
            if (s[k] >= (u8)48 && s[k] <= (u8)57)
                {
                cur = cur * (i32)10 + (i32)(s[k] - (u8)48);
                }
            else
                {
                vals[n] = cur;
                n = n + (i32)1;
                cur = (i32)0;
                if (s[k] == (u8)0)
                    {
                    break;
                    }
                }
            }
        v.r = n > (i32)0 ? vals[0] : (i32)0;
        v.g = n > (i32)1 ? vals[1] : (i32)0;
        v.b = n > (i32)2 ? vals[2] : (i32)0;
        return v;
        }
    i32 partHeight(Data* source, i32 width)
        {
        return (i32)80;
        }
    }

// a part whose picture is drawn by a view INSIDE its view (a chart in a plot part's view): the
// outer view draws nothing, and adds its inner swatch when it is first attached, in the flow
class ContNestedView : UXView
    {
    ContSwatchView* inner;
    i32 r;
    i32 g;
    i32 b;
    void attachTo(UXViewTree* t, UXRect frame)
        {
        super.attachTo(t, frame);
        if (inner == (ContSwatchView*)0)
            {
            inner = new ContSwatchView();
            inner.r = r;
            inner.g = g;
            inner.b = b;
            inner.setAutoresizeMask((i32)0);
            self.addSubview(inner, UXGeom.make((i16)0, (i16)0, frame.w, frame.h));
            }
        }
    void setFrame(UXRect f)
        {
        super.setFrame(f);
        if (inner != (ContSwatchView*)0)
            {
            inner.setFrame(UXGeom.make((i16)0, (i16)0, f.w, f.h));
            }
        }
    }
class ContNestedKind : Object<UXPartKind>
    {
    u8* partType(void)
        {
        return (u8*)"application/vnd.test.nested";
        }
    u8* partName(void)
        {
        return (u8*)"Nested";
        }
    UXView* makePartView(Data* source, bool editable)
        {
        ContSwatchView* sw = (ContSwatchView*)(new ContSwatchKind()).makePartView(source, editable);
        ContNestedView* v = new ContNestedView();
        v.r = sw.r;
        v.g = sw.g;
        v.b = sw.b;
        return v;
        }
    i32 partHeight(Data* source, i32 width)
        {
        return (i32)80;
        }
    }
// the colour at (x, y) in content coordinates of a window snapshot taken at scale sc (pixels a point)
u32 contPixel(UXImage* img, i32 x, i32 y, i32 sc)
    {
    if (img == (UXImage*)0 || x * sc >= img.w || y * sc >= img.h || x < (i32)0 || y < (i32)0)
        {
        return (u32)0;
        }
    return img.pixelRaw(x * sc, y * sc) & (u32)$FFFFFF;
    }
bool contIsRed(u32 p)
    {
    return ((p >> (u32)16) & (u32)255) > (u32)170 && ((p >> (u32)8) & (u32)255) < (u32)90 && (p & (u32)255) < (u32)90;
    }
bool contIsBlue(u32 p)
    {
    return ((p >> (u32)16) & (u32)255) < (u32)90 && ((p >> (u32)8) & (u32)255) < (u32)90 && (p & (u32)255) > (u32)170;
    }

#define CONT_BAR 30 // the tab bar's height

// a tab container: a segmented control across its top, one child shown under it
class ContTabsView : UXView
    {
    UXSegmentedControl* bar;
    Array<UXView>* kids;
    i32 shown;
    void init(void)
        {
        super.init();
        kids = new Array();
        shown = (i32)0;
        }
    void attachTo(UXViewTree* t, UXRect frame)
        {
        super.attachTo(t, frame);
        if (bar == (UXSegmentedControl*)0)
            {
            bar = new UXSegmentedControl();
            bar.action = &self.tabChosen;
            self.addSubview(bar, UXGeom.make((i16)0, (i16)0, frame.w, (i16)24));
            }
        }
    void tabChosen(UXControl* sender)
        {
        self.show(bar.selectedSegment());
        }
    // the tab bar: one segment per child
    void setTabs(i32 n)
        {
        if (bar == (UXSegmentedControl*)0 || bar.count() == n)
            {
            return;
            }
        UXRect f = bar.frame();
        bar.removeFromSuperview();
        bar = new UXSegmentedControl();
        bar.action = &self.tabChosen;
        for (i32 i = (i32)0; i < n; i = i + (i32)1)
            {
            bar.addSegment(String.withFormat("Tab %d", i + (i32)1).cString(), i);
            }
        self.addSubview(bar, f);
        }
    void show(i32 i)
        {
        shown = i < (i32)0 || i >= (i32)kids.count() ? (i32)0 : i;
        for (u32 k = (u32)0; k < kids.count(); k = k + (u32)1)
            {
            kids.get(k).setHidden((i32)k != shown);
            }
        if (bar != (UXSegmentedControl*)0 && bar.count() > shown)
            {
            bar.selectSegment(shown);
            }
        self.setNeedsDisplay();
        }
    void drawRect(UXGraphics* g, UXRect d)
        {
        g.fillRectRGB(self.bounds(), (i32)235, (i32)235, (i32)235);
        }
    }
class ContTabsKind : Object<UXPartKind>
    {
    u8* partType(void)
        {
        return (u8*)"application/vnd.test.tabs";
        }
    u8* partName(void)
        {
        return (u8*)"Tabs";
        }
    UXView* makePartView(Data* source, bool editable)
        {
        return new ContTabsView();
        }
    i32 partHeight(Data* source, i32 width)
        {
        return (i32)CONT_BAR + (i32)40;
        }
    // its source: one "tab <content id>" line a child
    Array<String>* partChildren(Data* source)
        {
        Array<String>* out = new Array();
        String* text = contText(source);
        u8* s = text.cString();
        i32 k = (i32)0;
        while (s[k] != (u8)0)
            {
            i32 e = k;
            while (s[e] != (u8)0 && s[e] != (u8)10)
                {
                e = e + (i32)1;
                }
            if (e - k > (i32)4 && s[k] == (u8)116 && s[k + (i32)1] == (u8)97 && s[k + (i32)2] == (u8)98 && s[k + (i32)3] == (u8)32)
                {
                out.add(String.withBytes(s + k + (i32)4, (u32)(e - k - (i32)4)));
                }
            k = s[e] == (u8)0 ? e : e + (i32)1;
            }
        return out;
        }
    i32 partPlaceChildren(UXView* container, Array<UXView>* children, i32 width)
        {
        ContTabsView* tv = (ContTabsView*)container;
        tv.kids = children;
        tv.setTabs((i32)children.count());
        i32 h = (i32)40;
        for (u32 k = (u32)0; k < children.count(); k = k + (u32)1)
            {
            UXView* c = children.get(k);
            UXRect f = c.frame();
            c.setFrame(UXGeom.make((i16)0, (i16)CONT_BAR, (i16)width, f.h));
            h = (i32)f.h > h ? (i32)f.h : h;
            }
        tv.show(tv.shown);
        return (i32)CONT_BAR + h;
        }
    void partRevealChild(UXView* container, i32 index)
        {
        ((ContTabsView*)container).show(index);
        }
    Data* partSourceWithChildren(Data* source, Array<String>* cids)
        {
        String* s = String.withCString((u8*)"");
        for (u32 k = (u32)0; k < cids.count(); k = k + (u32)1)
            {
            s = s.appending(String.withFormat("tab %s\n", cids.get(k).cString()));
            }
        return contBytes(s.cString());
        }
    // its picture: the first tab, whichever is shown
    UXImage* partPreview(UXView* v, i32 w, i32 h)
        {
        ContTabsView* tv = (ContTabsView*)v;
        i32 was = tv.shown;
        tv.show((i32)0);
        UXRect f = v.frame();
        UXImage* im = v.renderAt((i32)f.w, (i32)f.h);
        tv.show(was);
        return im;
        }
    }
class ContCount : Object<UXDocViewDelegate>
    {
    i32 sels;
    i32 last;
    void docSelectionDidChange(UXDocView* v, i32 block)
        {
        sels = sels + (i32)1;
        last = block;
        }
    }
void contKey(UXWindow* win, u16 k)
    {
    UXEvent* e = new UXEvent();
    e.kind = (u8)UXEventKeyDown;
    e.key = k;
    win.dispatchKey(e);
    }
void contClick(UXApplication* app, UXWindow* win, UXView* v)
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
i32 contBlockOf(UXDocView* dv, UXDocPart* p)
    {
    for (u32 i = (u32)0; i < dv.doc().count(); i = i + (u32)1)
        {
        if (dv.doc().blockAt(i).part == p)
            {
            return (i32)i;
            }
        }
    return (i32)-1;
    }
// whether view v stands inside view outer, by their window frames
bool contInside(UXView* v, UXView* outer)
    {
    UXRect a = v.absoluteFrame();
    UXRect o = outer.absoluteFrame();
    return (i32)a.x >= (i32)o.x && (i32)a.y >= (i32)o.y && (i32)a.x + (i32)a.w <= (i32)o.x + (i32)o.w && (i32)a.y + (i32)a.h <= (i32)o.y + (i32)o.h;
    }

i32 containerChecks(UXApplication* app)
    {
    gContFails = (i32)0;
    Stdio.printf("-- container parts (partChildren): a tab container\n");
    UXParts.add((UXPartKind*)new ContSwatchKind());
    UXParts.add((UXPartKind*)new ContTabsKind());
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Containers", UXGeom.make((i16)0, (i16)0, (i16)380, (i16)560), content);
    app.addWindow(win);
    UXDoc* d = new UXDoc();
    d.addText(AttributedString.withString(String.withCString((u8*)"Before")));
    UXDocPart* a = d.insertPart((u8*)"application/vnd.test.swatch", d.count(), (i32)340);
    a.source = contBytes((u8*)"200 30 30");
    UXDocPart* bp = d.insertPart((u8*)"application/vnd.test.swatch", d.count(), (i32)340);
    bp.source = contBytes((u8*)"30 30 200");
    d.addText(AttributedString.withString(String.withCString((u8*)"After")));
    UXDocPart* cp = d.insertPart((u8*)"application/vnd.test.swatch", d.count(), (i32)340);
    cp.source = contBytes((u8*)"30 200 30");
    d.addText(AttributedString.withString(String.withCString((u8*)"End")));
    UXDocPart* t = d.insertPart((u8*)"application/vnd.test.tabs", (u32)1, (i32)340);
    t.source = contBytes(String.withFormat("tab %s\ntab %s\n", a.cid.cString(), bp.cid.cString()).cString());
    UXDocView* dv = new UXDocView();
    content.addSubview(dv, UXGeom.make((i16)10, (i16)10, (i16)340, (i16)100));
    dv.setDoc(d, true);
    ContCount* cc = new ContCount();
    dv.delegate = (UXDocViewDelegate*)cc;
    win.tree.finalise();
    win.displayAll();
    dv.relayout();
    win.displayAll();
    // blocks: 0 Before, 1 tabs, 2 a, 3 b, 4 After, 5 c, 6 End
    i32 ti = contBlockOf(dv, t);
    i32 ai = contBlockOf(dv, a);
    i32 bi = contBlockOf(dv, bp);
    i32 ci = contBlockOf(dv, cp);
    UXView* tv = dv.viewOfBlock((u32)ti);
    UXView* av = dv.viewOfBlock((u32)ai);
    UXView* bv = dv.viewOfBlock((u32)bi);
    contCk(ti == (i32)1 && ai == (i32)2 && bi == (i32)3 && dv.doc().containerOf((u32)ai) == ti && dv.doc().containerOf((u32)bi) == ti,
           "the document holds the container and its two parts in turn; the container holds both");
    contCk(av.superview == tv && bv.superview == tv && contInside(av, tv) && contInside(bv, tv),
           "the children's views are in the container's view, inside its frame");
    UXView* after = dv.viewOfBlock((u32)4);
    contCk((i32)after.frame().y == (i32)tv.frame().y + (i32)tv.frame().h + (i32)UX_DOC_GAP,
           "...out of the flow: the text after the container comes straight after it");
    contCk((i32)tv.frame().h == (i32)CONT_BAR + (i32)80, "the container takes the height its kind asks for its children");
    contCk(!av.isHidden() && bv.isHidden(), "the first tab shown, the second hidden");
    ((ContTabsView*)tv).bar.selectSegment((i32)1);
    ((ContTabsView*)tv).tabChosen((UXControl*)((ContTabsView*)tv).bar);
    win.displayAll();
    contCk(av.isHidden() && !bv.isHidden(), "the second tab chosen: its part shown, the first hidden");
    ((ContTabsView*)tv).show((i32)0);
    // the keyboard through the container: the ring on it, then on to its parts in turn
    dv.goTo(ti, false);
    contCk(dv.selectedPart == ti && cc.last == ti, "the container selected: told its block");
    contKey(win, (u16)UX_KEY_DOWN);
    contCk(dv.selectedPart == ai && cc.last == ai && !av.isHidden(), "Down: its first part selected, told the part's block, not the container's");
    contKey(win, (u16)UX_KEY_DOWN);
    contCk(dv.selectedPart == bi && cc.last == bi && !bv.isHidden() && av.isHidden(), "Down: the part on the hidden tab selected, and its tab shown");
    contKey(win, (u16)13); // Return: into it
    contCk(win.firstResponder == (UXResponder*)bv && cc.last == bi, "Return takes the keyboard into the part on that tab");
    contKey(win, (u16)UX_KEY_ESCAPE);
    ((ContTabsView*)tv).show((i32)0);
    win.displayAll();
    contClick(app, win, av);
    contCk(win.firstResponder == (UXResponder*)av && cc.last == ai, "a click into a part in the container: the user is in that part, not the container");
    // Shift-Control-Tab from the text after the container (as each backend's text view reports it):
    // the part before it, on the tab not shown, takes the keyboard and its tab is shown
    ((ContTabsView*)tv).show((i32)0);
    dv.goTo((i32)4, false);
    contCk(dv.textViewEdge((UXTextView*)dv.viewOfBlock((u32)4), (i32)UX_TV_EDGE_PREVIOUS_PART) && win.firstResponder == (UXResponder*)bv
               && !bv.isHidden() && av.isHidden() && cc.last == bi,
           "Shift-Control-Tab from the text after it: the part on the hidden tab has the keyboard, its tab shown");
    dv.goTo((i32)4, false);
    // its picture: the first tab's, whichever is shown
    ((ContTabsView*)tv).show((i32)1);
    dv.doc().preparePreviews();
    UXImage* pic = t.preview != (Data*)0 ? UXPng.decode(t.preview.bytes(), (i32)t.preview.length()) : (UXImage*)0;
    u32 px = pic != (UXImage*)0 && pic.h > (i32)CONT_BAR + (i32)10 ? pic.px[(u32)(((i32)CONT_BAR + (i32)10) * pic.w + pic.w / (i32)2)] : (u32)0;
    contCk(pic != (UXImage*)0 && ((px >> (u32)16) & (u32)255) > (u32)150 && (px & (u32)255) < (u32)100,
           "the container's picture: its first tab's part, though the second is shown");
    contCk(((ContTabsView*)tv).shown == (i32)1, "...and the tab shown is left as it was");
    String* html = dv.doc().toHTML();
    u8* h = html.cString(); // html kept: h is its bytes
    i32 pt = (i32)-1;
    i32 pa = (i32)-1;
    i32 pb2 = (i32)-1;
    for (i32 k = (i32)0; h[k] != (u8)0; k = k + (i32)1)
        {
        if (pt < (i32)0 && h[k] == (u8)99 && String.withCString(h + k).hasPrefix(String.withFormat("cid:%s\"", t.cid.cString())))
            {
            pt = k;
            }
        if (pa < (i32)0 && String.withCString(h + k).hasPrefix(String.withFormat("cid:%s\"", a.cid.cString())))
            {
            pa = k;
            }
        if (pb2 < (i32)0 && String.withCString(h + k).hasPrefix(String.withFormat("cid:%s\"", bp.cid.cString())))
            {
            pb2 = k;
            }
        }
    contCk(pt >= (i32)0 && pa > pt && pb2 > pa, "the HTML has the container, then its parts in turn, for a reader that does not know it");
    // moved out, with undo and redo
    contCk(dv.movePartOutOfContainer((u32)ai), "a part moved out of the container");
    ti = contBlockOf(dv, t);
    ai = contBlockOf(dv, a);
    bi = contBlockOf(dv, bp);
    tv = dv.viewOfBlock((u32)ti);
    contCk(!contText(t.source).contains(a.cid) && contText(t.source).contains(bp.cid) && dv.doc().containerOf((u32)ai) < (i32)0,
           "...the container's source no longer names it");
    contCk(bi == ti + (i32)1 && ai == ti + (i32)2 && av.superview == (UXView*)dv && bv.superview == tv,
           "...it stands in the flow after the container and the part it still holds");
    dv.undo();
    ti = contBlockOf(dv, t);
    ai = contBlockOf(dv, a);
    tv = dv.viewOfBlock((u32)ti);
    contCk(contText(t.source).contains(a.cid) && dv.doc().containerOf((u32)ai) == ti && av.superview == tv,
           "undo: back in the container, its source as it was");
    dv.redo();
    ai = contBlockOf(dv, a);
    contCk(dv.doc().containerOf((u32)ai) < (i32)0 && av.superview == (UXView*)dv, "redo: out again");
    dv.undo();
    // moved in, with undo
    ti = contBlockOf(dv, t);
    ci = contBlockOf(dv, cp);
    contCk(dv.movePartIntoContainer((u32)ci, (u32)ti, (i32)1), "a part in the flow moved into the container, second");
    ti = contBlockOf(dv, t);
    ai = contBlockOf(dv, a);
    bi = contBlockOf(dv, bp);
    ci = contBlockOf(dv, cp);
    tv = dv.viewOfBlock((u32)ti);
    contCk(ai == ti + (i32)1 && ci == ti + (i32)2 && bi == ti + (i32)3 && dv.doc().containerOf((u32)ci) == ti && dv.viewOfBlock((u32)ci).superview == tv,
           "...it stands after the container in the container's order, its view in the container's");
    bool joined = true;
    for (u32 i = (u32)0; i + (u32)1 < dv.doc().count(); i = i + (u32)1)
        {
        if (dv.doc().blockAt(i).kind == (i32)UX_DOC_TEXT && dv.doc().blockAt(i + (u32)1).kind == (i32)UX_DOC_TEXT)
            {
            joined = false;
            }
        }
    contCk(joined, "...the text either side of where it was joined up");
    dv.undo();
    ci = contBlockOf(dv, cp);
    contCk(dv.doc().containerOf((u32)ci) < (i32)0 && dv.viewOfBlock((u32)ci).superview == (UXView*)dv && ci == (i32)5, "undo: back in the flow where it was");
    // nesting refused: a container is never moved into one
    ti = contBlockOf(dv, t);
    contCk(!dv.movePartIntoContainer((u32)ti, (u32)ti, (i32)0) && !dv.movePartIntoContainer((u32)0, (u32)ti, (i32)0),
           "a container into itself, or a text block into one: refused");
    // the container removed: its parts come back into the flow; undo puts them back in it
    dv.removeBlock((u32)ti);
    ai = contBlockOf(dv, a);
    contCk(contBlockOf(dv, t) < (i32)0 && ai >= (i32)0 && dv.viewOfBlock((u32)ai).superview == (UXView*)dv && !dv.viewOfBlock((u32)ai).isHidden(),
           "the container removed: its parts stay, in the flow and shown");
    dv.undo();
    ti = contBlockOf(dv, t);
    ai = contBlockOf(dv, a);
    contCk(ti >= (i32)0 && dv.doc().containerOf((u32)ai) == ti && dv.viewOfBlock((u32)ai).superview == dv.viewOfBlock((u32)ti),
           "undo: the container back, holding them");
    // a part removed from the container: the container stops naming it, in the same step
    bi = contBlockOf(dv, bp);
    dv.removeBlock((u32)bi);
    contCk(!contText(t.source).contains(bp.cid) && contBlockOf(dv, bp) < (i32)0, "a part removed from the container: the container no longer names it");
    dv.undo();
    contCk(contText(t.source).contains(bp.cid) && contBlockOf(dv, bp) >= (i32)0, "undo: the part and its place in the container back");
    // children drawn by views inside them: moved into the container, they bring those views along
    Stdio.printf("-- a container's children drawn by views inside them\n");
    dv.delegate = (UXDocViewDelegate*)0;
    UXParts.add((UXPartKind*)new ContNestedKind());
    UXDoc* nd = new UXDoc();
    nd.addText(AttributedString.withString(String.withCString((u8*)"Top")));
    UXDocPart* n1 = nd.insertPart((u8*)"application/vnd.test.nested", nd.count(), (i32)340);
    n1.source = contBytes((u8*)"220 40 40");
    UXDocPart* n2 = nd.insertPart((u8*)"application/vnd.test.nested", nd.count(), (i32)340);
    n2.source = contBytes((u8*)"40 40 220");
    nd.addText(AttributedString.withString(String.withCString((u8*)"Bottom")));
    UXDocPart* nt = nd.insertPart((u8*)"application/vnd.test.tabs", (u32)1, (i32)340);
    nt.source = contBytes(String.withFormat("tab %s\ntab %s\n", n1.cid.cString(), n2.cid.cString()).cString());
    dv.setDoc(nd, true);
    win.displayAll();
    dv.relayout();
    win.displayAll();
    UXView* ntv = dv.viewOfBlock((u32)contBlockOf(dv, nt));
    ContNestedView* nv1 = (ContNestedView* ?)dv.viewOfBlock((u32)contBlockOf(dv, n1));
    ContNestedView* nv2 = (ContNestedView* ?)dv.viewOfBlock((u32)contBlockOf(dv, n2));
    contCk(nv1 != (ContNestedView*)0 && nv2 != (ContNestedView*)0 && nv1.superview == ntv && nv2.superview == ntv
               && nv1.inner != (ContSwatchView*)0 && nv1.inner.superview == (UXView*)nv1,
           "two parts drawn by views inside them, in the container");
    if (nv1 == (ContNestedView*)0 || nv2 == (ContNestedView*)0 || nv1.inner == (ContSwatchView*)0)
        {
        win.close();
        return gContFails;
        }
    contCk(contInside((UXView*)nv1.inner, ntv), "...the view inside the shown part is inside the container's frame");
    // renderAt: the container's own picture has the shown part's drawing under its tab bar
    UXRect tf = ntv.frame();
    UXImage* ri = ntv.renderAt((i32)tf.w, (i32)tf.h);
    u32 rp = ri != (UXImage*)0 ? ri.pixelRaw(ri.w / (i32)2, (((i32)CONT_BAR + (i32)40) * ri.h) / (i32)tf.h) & (u32)$FFFFFF : (u32)0;
    Stdio.printf("    (container %dx%d at %d,%d; its picture under the bar %06x)\n", (i32)tf.w, (i32)tf.h, (i32)tf.x, (i32)tf.y, rp);
    contCk(contIsRed(rp), "the container's picture: the shown part's drawing under the tab bar");
    // the window as it is on screen
    UXRect a1 = nv1.absoluteFrame();
    i32 cx = (i32)a1.x + (i32)a1.w / (i32)2;
    i32 cy = (i32)a1.y + (i32)a1.h / (i32)2;
    UXImage* wi = win.snapshot((UXRect*)0);
    if (wi == (UXImage*)0)
        {
        Stdio.printf("    (no window snapshot on this backend: the on-screen checks are skipped)\n");
        }
    else
        {
        i32 sc = wi.w / (i32)content.frame().w;
        sc = sc < (i32)1 ? (i32)1 : sc;
        u32 p1 = contPixel(wi, cx, cy, sc);
        Stdio.printf("    (on screen at %d,%d: %06x)\n", cx, cy, p1);
        contCk(contIsRed(p1), "on screen: the first tab's part drawn in the container");
        ((ContTabsView*)ntv).show((i32)1);
        win.displayAll();
        wi = win.snapshot((UXRect*)0);
        u32 p2 = contPixel(wi, cx, cy, sc);
        Stdio.printf("    (second tab, on screen at %d,%d: %06x)\n", cx, cy, p2);
        contCk(contIsBlue(p2), "the second tab chosen: its part drawn there instead");
        // hiding a view hides everything inside it: the container, its parts and the views in them
        ntv.setHidden(true);
        win.displayAll();
        wi = win.snapshot((UXRect*)0);
        u32 p3 = contPixel(wi, cx, cy, sc);
        Stdio.printf("    (container hidden, at %d,%d: %06x)\n", cx, cy, p3);
        contCk(!contIsRed(p3) && !contIsBlue(p3), "the container hidden: nothing inside it is drawn");
        ntv.setHidden(false);
        ((ContTabsView*)ntv).show((i32)0);
        win.displayAll();
        wi = win.snapshot((UXRect*)0);
        contCk(contIsRed(contPixel(wi, cx, cy, sc)), "...shown again: drawn again");
        }
    // out of the container and back: the view inside comes along each way
    i32 n1i = contBlockOf(dv, n1);
    contCk(dv.movePartOutOfContainer((u32)n1i), "the part moved out into the flow");
    win.displayAll();
    contCk(nv1.superview == (UXView*)dv && nv1.inner.superview == (UXView*)nv1 && contInside((UXView*)nv1.inner, (UXView*)nv1),
           "...the view inside it is still inside it, in the flow");
    UXImage* fi = win.snapshot((UXRect*)0);
    if (fi != (UXImage*)0)
        {
        i32 sc2 = fi.w / (i32)content.frame().w;
        sc2 = sc2 < (i32)1 ? (i32)1 : sc2;
        UXRect a2 = nv1.absoluteFrame();
        contCk(contIsRed(contPixel(fi, (i32)a2.x + (i32)a2.w / (i32)2, (i32)a2.y + (i32)a2.h / (i32)2, sc2)), "...and drawn there");
        }
    dv.undo();
    win.displayAll();
    contCk(nv1.superview == ntv && nv1.inner.superview == (UXView*)nv1, "undo: back in the container, the view inside it along");
    win.close();
    return gContFails;
    }
