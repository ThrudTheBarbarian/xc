// focus_skip_body.xc -- the keyboard passes over what the user cannot see or use: the toolkit's own
// checks, the same on every backend (test_focus_skip_win32.xc, test_appkit_focus_skip.xc include it).
//
// A form in tree order: a field, a hidden field, a hidden pane holding a field and a drawn view that
// takes the keyboard, a disabled field, a drawn view that takes the keyboard, a field.  Tab and Shift-
// Tab visit the first field, the drawn view and the last field only, wrapping; hiding or disabling the
// view with the keyboard moves the keyboard on; showing the pane puts its field back in the ring; and
// with nothing left to take the keyboard, Tab leaves it where it is.
//
// The including file supplies the driver, boots it, and calls focusSkipRun with a window and its
// content view, open and in the application.

i32 gFsFails = 0;
void fsCk(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFsFails = gFsFails + 1;
        }
    }

// a list the app draws itself that takes the keyboard
class FsCard : UXView
    {
    bool acceptsFirstResponder(void)
        {
        return true;
        }
    void drawRect(UXGraphics* g, UXRect d)
        {
        g.fillRectRGB(self.bounds(), (i32)240, (i32)240, (i32)245);
        }
    }

class FocusSkip
    {
    UXWindow* w;
    UXTextField* f1;
    UXTextField* fHid;
    UXView* pane;
    UXTextField* fPane;
    FsCard* cardPane;
    UXTextField* fDis;
    FsCard* card;
    UXTextField* f2;

    void build(UXWindow* win, UXView* c)
        {
        w = win;
        f1 = new UXTextField();
        c.addSubview(f1, UXGeom.make((i16)10, (i16)10, (i16)200, (i16)22));
        fHid = new UXTextField(); // a form row the app hides (Reply-To)
        c.addSubview(fHid, UXGeom.make((i16)10, (i16)40, (i16)200, (i16)22));
        fHid.setHidden(true);
        pane = new UXView();       // a pane the app hides, with a field and a drawn view in it
        c.addSubview(pane, UXGeom.make((i16)10, (i16)70, (i16)300, (i16)60));
        fPane = new UXTextField();
        pane.addSubview(fPane, UXGeom.make((i16)0, (i16)0, (i16)200, (i16)22));
        cardPane = new FsCard();
        pane.addSubview(cardPane, UXGeom.make((i16)0, (i16)30, (i16)200, (i16)24));
        pane.setHidden(true);
        fDis = new UXTextField();  // a field the app disables
        c.addSubview(fDis, UXGeom.make((i16)10, (i16)140, (i16)200, (i16)22));
        fDis.setEnabled(false);
        card = new FsCard();
        c.addSubview(card, UXGeom.make((i16)10, (i16)170, (i16)300, (i16)60));
        f2 = new UXTextField();
        c.addSubview(f2, UXGeom.make((i16)10, (i16)240, (i16)200, (i16)22));
        }

    void tab(bool forward)
        {
        UXEvent* e = new UXEvent();
        e.kind = (u8)UXEventKeyDown;
        e.key = (u16)UX_KEY_TAB;
        e.modifiers = forward ? (u16)0 : (u16)UX_MOD_SHIFT;
        w.dispatchKey(e);
        }
    bool at(UXView* v)
        {
        return w.firstResponder == (UXResponder*)v;
        }
    }

i32 focusSkipRun(UXWindow* win, UXView* c, FocusSkip* t)
    {
    t.build(win, c);
    win.displayAll();

    Stdio.printf("which views can take the keyboard\n");
    fsCk(t.f1.canBecomeKeyView(), "a shown field can");
    fsCk(t.card.canBecomeKeyView(), "a shown drawn view that takes the keyboard can");
    fsCk(!t.fHid.canBecomeKeyView(), "a hidden field cannot");
    fsCk(!t.fPane.canBecomeKeyView(), "a field in a hidden pane cannot");
    fsCk(!t.cardPane.canBecomeKeyView(), "a drawn view in a hidden pane cannot");
    fsCk(!t.fDis.canBecomeKeyView(), "a disabled field cannot");
    fsCk(!c.canBecomeKeyView(), "a plain view (which does not take the keyboard) cannot");

    Stdio.printf("Tab and Shift-Tab\n");
    win.makeFirstResponder((UXResponder*)t.f1);
    t.tab(true);
    fsCk(t.at(t.card), "Tab from the first field: past the hidden field, the hidden pane and the disabled field, to the drawn view");
    t.tab(true);
    fsCk(t.at(t.f2), "Tab: the last field");
    t.tab(true);
    fsCk(t.at(t.f1), "Tab: round to the first field");
    t.tab(false);
    fsCk(t.at(t.f2), "Shift-Tab from the first field: round to the last");
    t.tab(false);
    fsCk(t.at(t.card), "Shift-Tab: the drawn view");
    t.tab(false);
    fsCk(t.at(t.f1), "Shift-Tab: past them all again, to the first field");

    Stdio.printf("hiding or disabling what has the keyboard\n");
    win.makeFirstResponder((UXResponder*)t.f2);
    t.f2.setHidden(true);
    fsCk(t.at(t.f1), "the last field hidden with the keyboard: the keyboard goes on, round to the first field");
    win.makeFirstResponder((UXResponder*)t.card);
    t.card.setEnabled(false);
    fsCk(t.at(t.f1), "the drawn view disabled with the keyboard: the keyboard goes on to the first field");
    t.card.setEnabled(true);
    t.f2.setHidden(false);

    Stdio.printf("a pane shown, then hidden with the keyboard in it\n");
    t.pane.setHidden(false);
    fsCk(t.fPane.canBecomeKeyView() && t.cardPane.canBecomeKeyView(), "shown, the pane's field and drawn view can take the keyboard");
    win.makeFirstResponder((UXResponder*)t.f1);
    t.tab(true);
    fsCk(t.at(t.fPane), "Tab from the first field: the pane's field (the hidden field is still passed over)");
    t.tab(true);
    fsCk(t.at(t.cardPane), "Tab: the pane's drawn view");
    t.pane.setHidden(true);
    fsCk(t.at(t.card), "the pane hidden with the keyboard in it: the keyboard goes on to the next view that can take it");

    Stdio.printf("nothing left to take the keyboard\n");
    win.makeFirstResponder((UXResponder*)t.f1);
    t.card.setHidden(true);
    t.f2.setHidden(true);
    t.tab(true);
    fsCk(t.at(t.f1), "only the first field left: Tab stays on it");
    t.f1.setHidden(true);
    fsCk(win.firstResponder == (UXResponder*)0, "the first field hidden too: no view has the keyboard");
    t.tab(true);
    t.tab(false);
    fsCk(win.firstResponder == (UXResponder*)0, "Tab and Shift-Tab with nowhere to go: still none, and no hang");
    t.f1.setHidden(false);
    t.card.setHidden(false);
    t.f2.setHidden(false);

    // a pane whose form is taken out and a fresh copy put in each time it is shown: the removed views
    // keep their slots in the tree's table, but are not in the window
    Stdio.printf("a form removed and a fresh copy added, three times\n");
    UXView* host = new UXView();
    c.addSubview(host, UXGeom.make((i16)10, (i16)270, (i16)300, (i16)60));
    Array* olds = new Array();
    UXTextField* a = (UXTextField*)0;
    UXTextField* b = (UXTextField*)0;
    for (i32 k = (i32)0; k < (i32)3; k = k + (i32)1)
        {
        if (a != (UXTextField*)0)
            {
            olds.add((Object*)a);
            olds.add((Object*)b);
            }
        host.removeAllSubviews();
        a = new UXTextField();
        a.setAccessibilityLabel((u8*)"Name");
        host.addSubview(a, UXGeom.make((i16)0, (i16)0, (i16)200, (i16)22));
        b = new UXTextField();
        b.setAccessibilityLabel((u8*)"Address");
        host.addSubview(b, UXGeom.make((i16)0, (i16)30, (i16)200, (i16)22));
        }
    win.displayAll();
    bool oldOut = true;
    for (u32 i = (u32)0; i < olds.count(); i = i + (u32)1)
        {
        UXView* o = (UXView*)olds.get(i);
        oldOut = oldOut && !o.isInWindow() && !o.canBecomeKeyView();
        }
    fsCk(oldOut && olds.count() == (u32)4 && a.isInWindow() && b.isInWindow(), "the removed copies are not in the window; the live one is");
    win.makeFirstResponder((UXResponder*)t.f1);
    UXResponder* seen[6];
    for (i32 k = (i32)0; k < (i32)5; k = k + (i32)1)
        {
        t.tab(true);
        seen[k] = win.firstResponder;
        }
    fsCk(seen[0] == (UXResponder*)t.card && seen[1] == (UXResponder*)t.f2 && seen[2] == (UXResponder*)a &&
         seen[3] == (UXResponder*)b && seen[4] == (UXResponder*)t.f1,
         "Tab round: the drawn view, the last field, the live copy's two fields, and back to the first field");
    UXRect af = a.absoluteFrame();
    i32 hit = win.tree.hitTest((i16)((i32)af.x + (i32)4), (i16)((i32)af.y + (i32)4));
    fsCk(hit == (i32)a.index, "a press where every copy's field was: the live one's");
    Array* items = new Array();
    win.accCollect(win.contentView, items, true);
    i32 names = (i32)0;
    bool oldListed = false;
    for (u32 i = (u32)0; i < items.count(); i = i + (u32)1)
        {
        UXAccItem* it = (UXAccItem*)items.get(i);
        names = names + (it.label != (u8*)0 && UXStr.same(it.label, (u8*)"Name") ? (i32)1 : (i32)0);
        for (u32 j = (u32)0; j < olds.count(); j = j + (u32)1)
            {
            oldListed = oldListed || it.node == (i32)((UXView*)olds.get(j)).index;
            }
        }
    fsCk(names == (i32)1 && !oldListed, "accessibility lists the live copy only");
    win.makeFirstResponder((UXResponder*)b);
    host.removeAllSubviews();
    fsCk(t.at(t.f1), "the form removed with the keyboard in it: the keyboard goes on, round to the first field");
    return gFsFails;
    }

// ---- a text view between two fields ------------------------------------------------------------
// It is a stop like any field: Tab from the field before goes into it, and the keyboard goes to its
// native view where there is one.  In it, Tab types a tab by default (acceptsTab), Shift-Tab goes back
// and Control-Tab on; with setAcceptsTab(false), Tab goes on too.  A view that is not editable never
// takes a tab.  Where the view is native, its keys are the native view's: the check offers them as the
// native view does (UXTextView.nativeEdge, which every backend's text view calls); a drawn view takes
// them from the window.
class FocusText
    {
    UXWindow* w;
    UXTextField* fa;
    UXTextView* tv;
    UXTextField* fb;
    void build(UXWindow* win, UXView* c)
        {
        w = win;
        fa = new UXTextField();
        c.addSubview(fa, UXGeom.make((i16)10, (i16)10, (i16)200, (i16)22));
        tv = new UXTextView();
        c.addSubview(tv, UXGeom.make((i16)10, (i16)40, (i16)300, (i16)100));
        fb = new UXTextField();
        c.addSubview(fb, UXGeom.make((i16)10, (i16)150, (i16)200, (i16)22));
        }
    void tab(bool forward)
        {
        UXEvent* e = new UXEvent();
        e.kind = (u8)UXEventKeyDown;
        e.key = (u16)UX_KEY_TAB;
        e.modifiers = forward ? (u16)0 : (u16)UX_MOD_SHIFT;
        w.dispatchKey(e);
        }
    // a key in the text view, as its native view offers it (or the window gives it to the drawn view)
    bool tvKey(bool shift, bool ctrl)
        {
        if (tv.isNative())
            {
            i32 edge = ctrl ? (shift ? (i32)UX_TV_EDGE_PREVIOUS_PART : (i32)UX_TV_EDGE_NEXT_PART)
                            : (shift ? (i32)UX_TV_EDGE_BACKTAB : (i32)UX_TV_EDGE_TAB);
            return tv.nativeEdge(edge);
            }
        UXEvent* e = new UXEvent();
        e.kind = (u8)UXEventKeyDown;
        e.key = (u16)UX_KEY_TAB;
        e.modifiers = (shift ? (u16)UX_MOD_SHIFT : (u16)0) | (ctrl ? (u16)UX_MOD_CTRL : (u16)0);
        w.dispatchKey(e);
        return true;
        }
    bool at(UXResponder* r)
        {
        return w.firstResponder == r;
        }
    }

i32 focusTextRun(UXWindow* win, UXView* c, FocusText* t)
    {
    t.build(win, c);
    win.displayAll();
    Stdio.printf("a text view between two fields (%s)\n", t.tv.isNative() ? (u8*)"native" : (u8*)"drawn");
    fsCk(t.tv.canBecomeKeyView(), "the text view can take the keyboard");
    fsCk(t.tv.acceptsTab(), "by default Tab types a tab in it");
    win.makeFirstResponder((UXResponder*)t.fa);
    t.tab(true);
    fsCk(t.at((UXResponder*)t.tv), "Tab from the field before: into the text view");
    if (t.tv.isNative())
        {
        i32 pf = t.tv.hasPlatformFocus();
        Stdio.printf("  (the native view's own focus: %d; -1 where the backend cannot tell)\n", pf);
        fsCk(pf != (i32)0, "...and the keyboard is the native view's");
        }
    bool took = t.tvKey(false, false);
    fsCk(t.at((UXResponder*)t.tv) && (t.tv.isNative() ? !took : true), "Tab in it: typed (the keyboard stays)");
    if (!t.tv.isNative())
        {
        fsCk(t.tv.text().byteLength() == (u32)1 && t.tv.text().cString()[0] == (u8)9, "...a tab in the text");
        }
    t.tvKey(false, true);
    fsCk(t.at((UXResponder*)t.fb), "Control-Tab in it: on to the field after");
    t.tab(false);
    fsCk(t.at((UXResponder*)t.tv), "Shift-Tab from the field after: back into the text view");
    t.tvKey(true, false);
    fsCk(t.at((UXResponder*)t.fa), "Shift-Tab in it: back to the field before");
    t.tv.setAcceptsTab(false);
    fsCk(!t.tv.acceptsTab(), "setAcceptsTab(false): Tab no longer typed");
    t.tab(true);
    took = t.tvKey(false, false);
    fsCk(took && t.at((UXResponder*)t.fb), "Tab in it: on to the field after, nothing typed");
    t.tv.setAcceptsTab(true);
    t.tv.setEditable(false);
    fsCk(!t.tv.acceptsTab(), "not editable: never takes a tab");
    fsCk(t.tv.canBecomeKeyView(), "...but still takes the keyboard (its text selects and copies)");
    t.tv.setEditable(true);
    return gFsFails;
    }
