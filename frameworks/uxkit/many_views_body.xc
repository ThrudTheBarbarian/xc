// many_views_body.xc — a window with more views than 16 bits can number, shared by the backends.
//
// A received page of a few hundred KB makes tens of thousands of views.  Their places in the window's tree
// were linked in 16 bits (past the 32,768th view a link went negative and linking wrote outside the tree),
// a view kept its place in 16 bits (past 65,535 it named another view), and the native controls' numbers
// kept the view in 8 bits on iOS and Android, below 1,000 on AppKit (a press went to another control).
//
// The including file supplies manyClick(handle, node) -> 1 when it pressed node's native button as a person
// would (0: this backend has no such hook, or the node has no button), manyRun() to let a pressed button's
// action arrive, and MANY_BACKEND; it sets gDriver (booted) before calling manyViewsBody().  Returns the
// number of failed checks.

i32 gManyFails;
void mck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gManyFails = gManyFails + (i32)1;
        }
    }

class ManyTarget : Object
    {
    i32 lateFired;
    i32 firstFired;
    i32 secondFired;
    void onLate(UXControl* c)
        {
        lateFired = lateFired + (i32)1;
        }
    void onFirst(UXControl* c)
        {
        firstFired = firstFired + (i32)1;
        }
    void onSecond(UXControl* c)
        {
        secondFired = secondFired + (i32)1;
        }
    }

// Plain views into `row` until the window's tree holds `upTo` places.
void manyFill(UXWindow* win, UXView* row, u32 upTo)
    {
    u32 k = (u32)0;
    while (win.tree.length() < upTo)
        {
        UXView* v = new UXView();
        row.addSubview(v, UXGeom.make((i16)(k % (u32)40), (i16)(k / (u32)40 % (u32)30), (i16)1, (i16)1));
        k = k + (u32)1;
        }
    }

i32 manyViewsBody(void)
    {
    gManyFails = (i32)0;
    Stdio.printf("-- %s: a window with 70,000 views\n", (u8*)MANY_BACKEND);
    UXApplication* app = new UXApplication();
    app.running = true;
    gApp = app;
    ManyTarget* t = new ManyTarget();
    UXWindow* win = new UXWindow();
    UXView* content = new UXView();
    win.open((u8*)"Many", UXGeom.make((i16)40, (i16)40, (i16)400, (i16)300), content);
    app.addWindow(win);

    // native buttons past the 256th and the 1,000th place, where the controls' numbers ran out
    UXView* row0 = new UXView();
    content.addSubview(row0, UXGeom.make((i16)0, (i16)0, (i16)400, (i16)300));
    manyFill(win, row0, (u32)300);
    UXButton* first = new UXButton();
    first.setTitle((u8*)"First");
    first.setAction(&t.onFirst);
    content.addSubview(first, UXGeom.make((i16)10, (i16)200, (i16)80, (i16)24));
    manyFill(win, row0, (u32)1010);
    UXButton* second = new UXButton();
    second.setTitle((u8*)"Second");
    second.setAction(&t.onSecond);
    content.addSubview(second, UXGeom.make((i16)100, (i16)200, (i16)80, (i16)24));

    // 70 rows of plain views, then a drawn checkbox after them all
    UXView* last = (UXView*)0;
    for (u32 r = (u32)0; r < (u32)70; r = r + (u32)1)
        {
        UXView* row = new UXView();
        content.addSubview(row, UXGeom.make((i16)0, (i16)0, (i16)400, (i16)300));
        for (u32 k = (u32)0; k < (u32)1000; k = k + (u32)1)
            {
            last = new UXView();
            row.addSubview(last, UXGeom.make((i16)(k % (u32)40), (i16)(r % (u32)30), (i16)1, (i16)1));
            }
        }
    UXCheckbox* late = new UXCheckbox();
    late.setTitle((u8*)"Late");
    late.setAction(&t.onLate);
    content.addSubview(late, UXGeom.make((i16)200, (i16)150, (i16)120, (i16)16));
    UXButton* past = new UXButton(); // past every table of native controls: drawn, or nothing, but no harm
    past.setTitle((u8*)"Past");
    content.addSubview(past, UXGeom.make((i16)200, (i16)250, (i16)80, (i16)24));
    win.displayAll();

    mck(first.index >= (u32)256 && second.index >= (u32)1000 && late.index > (u32)65536,
        "the buttons stand past the 256th and 1,000th places, the checkbox past the 65,536th");
    mck(win.tree.length() > (u32)71000, "the window holds every view");
    bool all = true;
    for (u32 i = (u32)0; i < content.subviews.count(); i = i + (u32)1)
        {
        UXView* row = (UXView* ?)content.subviews.get(i);
        if (win.tree.viewAt(row.index) != (Object*)row)
            {
            all = false;
            }
        for (u32 j = (u32)0; j < row.subviews.count(); j = j + (u32)1)
            {
            UXView* v = (UXView* ?)row.subviews.get(j);
            if (win.tree.viewAt(v.index) != (Object*)v)
                {
                all = false;
                }
            }
        }
    mck(all, "each view is found at its own place");
    UXRect lf = last.absoluteFrame();
    mck((i32)lf.x == (i32)39 && (i32)lf.y == (i32)9, "the last plain view's frame is found up its links");

    // a press on the checkbox: the hit test walks the links down to it
    UXEvent* e = new UXEvent();
    e.kind = (u8)UXEventMouseDown;
    e.x = (i16)205;
    e.y = (i16)158;
    win.dispatchMouse(e);
    e.kind = (u8)UXEventMouseUp;
    win.dispatchMouseUp(e);
    mck(t.lateFired == (i32)1 && late.isChecked(), "a press reaches the checkbox past the 65,536th place");

    // the native buttons: each press reaches its own button
    i32 c1 = manyClick(win.handle, (i32)first.index);
    i32 c2 = manyClick(win.handle, (i32)second.index);
    if (c1 != (i32)0 || c2 != (i32)0)
        {
        manyRun();
        mck(c1 == (i32)0 || t.firstFired == (i32)1, "the native button past the 256th place fires its own action");
        mck(c2 == (i32)0 || t.secondFired == (i32)1, "...and the one past the 1,000th its own");
        mck(t.lateFired == (i32)1, "...and neither reaches the checkbox");
        }
    else
        {
        Stdio.printf("  (no native button press on %s)\n", (u8*)MANY_BACKEND);
        }

    // a row out of the middle: unlinking walks the links too, and the rest stay in place
    UXView* mid = (UXView* ?)content.subviews.get((u32)35);
    mid.removeFromSuperview();
    UXRect lf2 = last.absoluteFrame();
    mck((i32)lf2.x == (i32)39 && (i32)lf2.y == (i32)9 && win.tree.viewAt(late.index) == (Object*)late,
        "a row taken out of the middle leaves the others linked");

    if (gManyFails == (i32)0)
        {
        Stdio.printf("PASS: many views (%s)\n", (u8*)MANY_BACKEND);
        }
    else
        {
        Stdio.printf("FAIL: %d check(s)\n", gManyFails);
        }
    return gManyFails;
    }
