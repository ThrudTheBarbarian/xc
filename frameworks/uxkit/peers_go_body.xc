// peers_go_body.xc — views a backend made native widgets for are freed once taken out of the window,
// shared by the backends.
//
// A view taken out of its window for good is let go by the window's table (UXViewTree.unbind).  One that
// was its node's peer -- a native text view, table, button, field, check box or scroll view -- used to be
// kept for as long as the window lived, because the backend's widget held it by its address; a document
// view shown again and again kept every old text view.  Now the backend takes the widget down first.
//
// The including file supplies peersClick(handle, node) -> 1 when it pressed node's native button as a
// person would (0: no such hook here, or no button at that node), peersNative(handle, node) -> 1 while the
// backend still has a native widget at node (-1: it cannot say), peersRun() to let events arrive, and
// PEERS_BACKEND; it sets gDriver (booted) before calling peersGoBody().  Returns the number of failed checks.

i32 gPeersFails;
i32 gPeersGone;
i32 gPeersFired;
i32 gPeersKind[6]; // freed of each: text views, tables, buttons, check boxes, fields, scroll views
void pck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gPeersFails = gPeersFails + (i32)1;
        }
    }

class PeersTextView : UXTextView
    {
    void dealloc(void)
        {
        gPeersGone = gPeersGone + (i32)1;
        gPeersKind[0] = gPeersKind[0] + (i32)1;
        }
    }
class PeersTable : UXTableView
    {
    void dealloc(void)
        {
        gPeersGone = gPeersGone + (i32)1;
        gPeersKind[1] = gPeersKind[1] + (i32)1;
        }
    }
class PeersButton : UXButton
    {
    void dealloc(void)
        {
        gPeersGone = gPeersGone + (i32)1;
        gPeersKind[2] = gPeersKind[2] + (i32)1;
        }
    }
class PeersCheckbox : UXCheckbox
    {
    void dealloc(void)
        {
        gPeersGone = gPeersGone + (i32)1;
        gPeersKind[3] = gPeersKind[3] + (i32)1;
        }
    }
class PeersField : UXTextField
    {
    void dealloc(void)
        {
        gPeersGone = gPeersGone + (i32)1;
        gPeersKind[4] = gPeersKind[4] + (i32)1;
        }
    }
class PeersScroll : UXScrollView
    {
    void dealloc(void)
        {
        gPeersGone = gPeersGone + (i32)1;
        gPeersKind[5] = gPeersKind[5] + (i32)1;
        }
    }

class PeersRows : Object<UXTableDataSource>
    {
    i32 numberOfRows(UXTableView* t)
        {
        return (i32)3;
        }
    u8* valueForCell(UXTableView* t, i32 row, i32 col)
        {
        return (u8*)"row";
        }
    }

class PeersTarget : Object
    {
    void onPress(UXControl* c)
        {
        gPeersFired = gPeersFired + (i32)1;
        }
    }

// One box of native views (seven of them counted), shown and taken out.  Its views die with this call's
// locals unless the window still keeps them.  Answers the button's node.
u32 peersRound(UXWindow* win, UXView* content, PeersRows* rows, PeersTarget* t, bool keep, UXView** kept, bool stay)
    {
    UXView* box = new UXView();
    content.addSubview(box, UXGeom.make((i32)0, (i32)0, (i32)400, (i32)300));
    PeersTextView* tv = new PeersTextView();
    box.addSubview(tv, UXGeom.make((i32)10, (i32)10, (i32)180, (i32)80));
    tv.setText(String.withCString((u8*)"bob@example.com, a long address in a text view"));
    PeersTable* tb = new PeersTable();
    tb.addColumn((u8*)"Name", (i32)120);
    tb.setDataSource(rows);
    box.addSubview(tb, UXGeom.make((i32)200, (i32)10, (i32)180, (i32)80));
    PeersButton* b = new PeersButton();
    b.setTitle((u8*)"Press");
    b.setAction(&t.onPress);
    box.addSubview(b, UXGeom.make((i32)10, (i32)100, (i32)80, (i32)24));
    PeersCheckbox* cb = new PeersCheckbox();
    cb.setTitle((u8*)"Tick");
    box.addSubview(cb, UXGeom.make((i32)100, (i32)100, (i32)80, (i32)18));
    PeersField* f = new PeersField();
    box.addSubview(f, UXGeom.make((i32)200, (i32)100, (i32)120, (i32)22));
    PeersScroll* sv = new PeersScroll();
    box.addSubview(sv, UXGeom.make((i32)10, (i32)140, (i32)200, (i32)100));
    PeersButton* inner = new PeersButton();
    inner.setTitle((u8*)"Inside");
    sv.addSubview(inner, UXGeom.make((i32)4, (i32)4, (i32)80, (i32)24));
    win.displayAll();
    peersRun();
    u32 node = b.index;
    if (keep)
        {
        // the press itself works: a button never taken down fires
        i32 c0 = peersClick(win.handle, (i32)node);
        peersRun();
        pck(c0 == (i32)0 || gPeersFired == (i32)1, "a press on a native button fires its action");
        }
    if (stay)
        {
        *kept = box;
        return node;
        }
    box.removeFromSuperview();
    win.displayAll();
    if (keep)
        {
        *kept = box;
        }
    return node;
    }

i32 peersGoBody(void)
    {
    gPeersFails = (i32)0;
    gPeersGone = (i32)0;
    gPeersFired = (i32)0;
    for (i32 z = (i32)0; z < (i32)6; z = z + (i32)1)
        {
        gPeersKind[z] = (i32)0;
        }
    Stdio.printf("-- %s: native views shown 200 times and taken out\n", (u8*)PEERS_BACKEND);
    UXApplication* app = gApp; // a backend that boots through UXApplication.run calls this from its delegate
    if (app == (UXApplication*)0)
        {
        app = new UXApplication();
        app.running = true;
        gApp = app;
        }
    PeersTarget* t = new PeersTarget();
    PeersRows* rows = new PeersRows();
    UXWindow* win = new UXWindow();
    UXView* content = new UXView();
    win.open((u8*)"Peers", UXGeom.make((i32)40, (i32)40, (i32)400, (i32)300), content);
    app.addWindow(win);
    win.displayAll();

    // a box the app keeps, made first (it holds its places while it is out of the window)
    UXView* none = (UXView*)0;
    UXView* kept = (UXView*)0;
    u32 keptNode = peersRound(win, content, rows, t, true, &kept, false);
    pck(gPeersGone == (i32)0, "a box the app keeps is not freed");

    u32 firstNode = peersRound(win, content, rows, t, false, &none, false);
    u32 placesAfterTwo = win.tree.length();
    for (i32 n = (i32)1; n < (i32)200; n = n + (i32)1)
        {
        peersRound(win, content, rows, t, false, &none, false);
        }
    peersRun();
    Stdio.printf("  (%d of 1,400 native-backed views freed; the window's tree has %u nodes)\n", gPeersGone, win.tree.length());
    Stdio.printf("  (freed: %d text views, %d tables, %d buttons, %d check boxes, %d fields, %d scroll views)\n",
                 gPeersKind[0], gPeersKind[1], gPeersKind[2], gPeersKind[3], gPeersKind[4], gPeersKind[5]);
    pck(gPeersGone == (i32)1400, "every text view, table, button, check box, field and scroll view taken out is freed");
    // a freed view's place is used again (after one display pass), so the tree stays about two boxes
    // larger than what is on show, not 200
    pck(win.tree.length() <= placesAfterTwo + (u32)20, "the places of freed views are used again: the tree does not grow");
    i32 still = peersNative(win.handle, (i32)firstNode);
    pck(still != (i32)1, "the first round's button has no native widget left");

    // a press on where the first round's button was reaches nothing, and nothing breaks
    i32 firedBefore = gPeersFired;
    i32 c = peersClick(win.handle, (i32)firstNode);
    peersRun();
    pck(gPeersFired == firedBefore, "a press on a removed button's place fires nothing");

    // the kept box put back: its widgets are made again, and its button works
    content.addSubview(kept, UXGeom.make((i32)0, (i32)0, (i32)400, (i32)300));
    win.displayAll();
    peersRun();
    pck(peersNative(win.handle, (i32)keptNode) != (i32)0, "the kept box put back: its button has a native widget again");
    i32 c2 = peersClick(win.handle, (i32)keptNode);
    peersRun();
    pck(c2 == (i32)0 || gPeersFired == firedBefore + (i32)1, "...and a press on it fires its action");

    // a box made after all that lives in used-again places, and is native like the first
    UXView* last = (UXView*)0;
    u32 placesBefore = win.tree.length();
    u32 lastNode = peersRound(win, content, rows, t, false, &last, true);
    win.displayAll();
    peersRun();
    pck(lastNode < placesBefore && win.tree.length() == placesBefore, "a new box takes places used before");
    pck(peersNative(win.handle, (i32)lastNode) != (i32)0, "...and has a native widget");
    i32 c3 = peersClick(win.handle, (i32)lastNode);
    peersRun();
    pck(c3 == (i32)0 || gPeersFired == firedBefore + (i32)2, "...and a press on it fires its action");
    if (c == (i32)0 && c2 == (i32)0)
        {
        Stdio.printf("  (no native button press on %s)\n", (u8*)PEERS_BACKEND);
        }

    if (gPeersFails == (i32)0)
        {
        Stdio.printf("PASS: native views go (%s)\n", (u8*)PEERS_BACKEND);
        }
    else
        {
        Stdio.printf("FAIL: %d check(s)\n", gPeersFails);
        }
    return gPeersFails;
    }
