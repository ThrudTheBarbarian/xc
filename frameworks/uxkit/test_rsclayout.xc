// test_rsclayout.xc — UXRscLayout: JSON placement rules resolved to frames, against frames worked by
// hand: the pairing form (edges, a named gap, a far edge against a later sibling, centring, a
// minimum), its phone override, hidden views collapsing, fill and fraction and same sizes, wrapped
// text, a row stack, and each error: a missing sibling, a circle, too many rules on an axis.
#import <Stdio.xc>
#import "Foundation.xc"
#import "JSON.xc"
#import "UXRscLayout.xc"

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
// A root of w x h with children from a JSON array of views; natural sizes by class.
UXRscLayoutItem* tree(u8* json, i32 w, i32 h)
    {
    UXRscLayoutItem* root = new UXRscLayoutItem();
    root.w = w;
    root.h = h;
    Array* views = (Array*)0;
    try
        {
        views = (Array*)JSON.parse(String.withCString(json));
        }
    catch (JSONError e)
        {
        Stdio.printf("  (bad test JSON: %s)\n", e.message().cString());
        return root;
        }
    for (u32 i = (u32)0; i < views.count(); i = i + (u32)1)
        {
        Map* m = (Map*)views.get(i);
        UXRscLayoutItem* it = new UXRscLayoutItem();
        it.id = (String*)m.get(String.withCString("id"));
        String* cls = (String* ?)m.get(String.withCString("class"));
        it.cls = cls != (String*)0 ? cls : String.withCString("UXView");
        it.rules = m;
        Number* hid = (Number* ?)m.get(String.withCString("hidden"));
        it.hidden = hid != (Number*)0 && hid.asBool();
        it.natW = (i32)80;
        it.natH = it.cls.equals(String.withCString("UXLabel")) ? (i32)20 : (i32)28;
        root.children.add(it);
        }
    return root;
    }
UXRscLayoutItem* find(UXRscLayoutItem* root, u8* id)
    {
    for (u32 i = (u32)0; i < root.children.count(); i = i + (u32)1)
        {
        UXRscLayoutItem* it = (UXRscLayoutItem* ?)root.children.get(i);
        if (it.id.equals(String.withCString(id)))
            {
            return it;
            }
        }
    return (UXRscLayoutItem*)0;
    }
bool at(UXRscLayoutItem* root, u8* id, i32 x, i32 y, i32 w, i32 h)
    {
    UXRscLayoutItem* it = find(root, id);
    if (it == (UXRscLayoutItem*)0)
        {
        return false;
        }
    bool ok = it.x == x && it.y == y && it.w == w && it.h == h;
    if (!ok)
        {
        Stdio.printf("    (%s is %d,%d %dx%d, wanted %d,%d %dx%d)\n", id, it.x, it.y, it.w, it.h, x, y, w, h);
        }
    return ok;
    }
UXRscLayout* run(UXRscLayoutItem* root)
    {
    UXRscLayout* l = new UXRscLayout();
    l.measure(root);
    l.layout(root);
    for (u32 i = (u32)0; i < l.errors.count(); i = i + (u32)1)
        {
        Stdio.printf("    (error: %s)\n", ((String*)l.errors.get(i)).cString());
        }
    return l;
    }
bool errorHas(UXRscLayout* l, u8* text)
    {
    for (u32 i = (u32)0; i < l.errors.count(); i = i + (u32)1)
        {
        if (((String*)l.errors.get(i)).contains(String.withCString(text)))
            {
            return true;
            }
        }
    return false;
    }
i32 wrapped(UXRscLayoutItem* it, i32 w)
    {
    // 7 px a character, 18 px a line, 30 characters of text
    i32 perLine = w / (i32)7;
    i32 lines = ((i32)30 + perLine - (i32)1) / perLine;
    return lines * (i32)18;
    }
u8* gPairing = (u8*)"[ { \"id\": \"title\", \"class\": \"UXLabel\", \"top\": 20, \"left\": 20, \"right\": 20 }, { \"id\": \"scanner\", \"below\": \"title\", \"gap\": \"standard\", \"left\": 20, \"right\": 20, \"bottom\": { \"above\": \"cancel\" }, \"minHeight\": 240 }, { \"id\": \"cancel\", \"class\": \"UXButton\", \"bottom\": 20, \"centreX\": true } ]";
void main(void)
    {
    UXRscLayoutItem* r = tree(gPairing, (i32)400, (i32)600);
    UXRscLayout* l = run(r);
    ck(l.errors.count() == (u32)0, "the pairing form has no errors");
    ck(at(r, (u8*)"title", (i32)20, (i32)20, (i32)360, (i32)20), "title: top and side margins, its natural height");
    ck(at(r, (u8*)"cancel", (i32)160, (i32)552, (i32)80, (i32)28), "cancel: 20 from the bottom, centred, natural size");
    ck(at(r, (u8*)"scanner", (i32)20, (i32)48, (i32)360, (i32)496), "scanner: below title by the standard gap, down to above cancel (a later sibling)");
    // a short phone: the minimum holds
    UXRscLayoutItem* r2 = tree(gPairing, (i32)320, (i32)300);
    run(r2);
    ck(find(r2, (u8*)"scanner").h == (i32)240, "on a short screen the scanner keeps its minimum height");
    // the phone override: cancel full width
    UXRscLayoutItem* r3 = tree(gPairing, (i32)390, (i32)700);
    Map* cancel = find(r3, (u8*)"cancel").rules;
    cancel.set(String.withCString("left"), (Object*)Number.withI64((i64)0));
    cancel.set(String.withCString("right"), (Object*)Number.withI64((i64)0));
    cancel.remove(String.withCString("centreX"));
    run(r3);
    ck(at(r3, (u8*)"cancel", (i32)0, (i32)652, (i32)390, (i32)28), "phone: cancel edge to edge");

    // hidden rows collapse
    u8* rows = (u8*)"[ { \"id\": \"a\", \"top\": 10, \"left\": 0, \"height\": 20 }, { \"id\": \"server\", \"below\": \"a\", \"gap\": 8, \"left\": 0, \"height\": 30, \"hidden\": true }, { \"id\": \"c\", \"below\": \"server\", \"gap\": 8, \"left\": 0, \"height\": 20 } ]";
    UXRscLayoutItem* r4 = tree(rows, (i32)300, (i32)200);
    run(r4);
    ck(at(r4, (u8*)"c", (i32)0, (i32)38, (i32)80, (i32)20), "a hidden row takes no space: the next closes up to its gap");
    find(r4, (u8*)"server").hidden = false;
    run(r4);
    ck(at(r4, (u8*)"c", (i32)0, (i32)76, (i32)80, (i32)20), "shown again, it takes its place");

    // a hidden view held only at its foot gives its room back, as one held at its top does
    u8* foot = (u8*)"[ { \"id\": \"b\", \"left\": 0, \"bottom\": 20 }, { \"id\": \"a\", \"left\": 0, \"bottom\": { \"above\": \"b\" }, \"gap\": 8 } ]";
    UXRscLayoutItem* rf = tree(foot, (i32)300, (i32)400);
    run(rf);
    ck(at(rf, (u8*)"a", (i32)0, (i32)316, (i32)80, (i32)28), "a view above a foot-held one stands above it with its gap");
    find(rf, (u8*)"b").hidden = true;
    run(rf);
    ck(at(rf, (u8*)"a", (i32)0, (i32)344, (i32)80, (i32)28), "...and with that one hidden it moves down into its room");

    // sizes
    u8* sizes = (u8*)"[ { \"id\": \"f\", \"left\": 20, \"width\": \"fill\", \"top\": 0 }, { \"id\": \"q\", \"left\": 0, \"width\": { \"fraction\": 0.25 }, \"below\": \"f\" }, { \"id\": \"s\", \"rightOf\": \"q\", \"gap\": \"large\", \"width\": { \"same\": \"q\" }, \"below\": \"f\" }, { \"id\": \"r\", \"right\": 10, \"top\": 0 } ]";
    UXRscLayoutItem* r5 = tree(sizes, (i32)400, (i32)300);
    run(r5);
    ck(at(r5, (u8*)"f", (i32)20, (i32)0, (i32)380, (i32)28), "fill: from its edge to the parent's");
    ck(at(r5, (u8*)"q", (i32)0, (i32)36, (i32)100, (i32)28), "fraction of the parent");
    ck(at(r5, (u8*)"s", (i32)120, (i32)48, (i32)100, (i32)28), "same as a sibling, right of it (and below f) by the large gap");
    ck(at(r5, (u8*)"r", (i32)310, (i32)0, (i32)80, (i32)28), "a far edge alone: natural size against it");

    // wrapped text
    UXRscLayoutItem* r6 = tree((u8*)"[ { \"id\": \"t\", \"class\": \"UXLabel\", \"left\": 20, \"right\": 20, \"top\": 0, \"wrap\": true } ]", (i32)300, (i32)400);
    find(r6, (u8*)"t").heightForWidth = &wrapped;
    run(r6);
    ck(at(r6, (u8*)"t", (i32)20, (i32)0, (i32)260, (i32)18), "wrapped text, wide: one line");
    UXRscLayoutItem* r7 = tree((u8*)"[ { \"id\": \"t\", \"class\": \"UXLabel\", \"left\": 20, \"right\": 20, \"top\": 0, \"wrap\": true } ]", (i32)200, (i32)400);
    find(r7, (u8*)"t").heightForWidth = &wrapped;
    run(r7);
    ck(at(r7, (u8*)"t", (i32)20, (i32)0, (i32)160, (i32)36), "...narrower: measured at the width it got (two lines)");
    UXRscLayoutItem* r8 = tree((u8*)"[ { \"id\": \"t\", \"class\": \"UXLabel\", \"left\": 20, \"right\": 20, \"top\": 0, \"wrap\": true } ]", (i32)100, (i32)400);
    find(r8, (u8*)"t").heightForWidth = &wrapped;
    run(r8);
    ck(at(r8, (u8*)"t", (i32)20, (i32)0, (i32)60, (i32)72), "...narrow: four lines (30 characters at 8 a line)");
    UXRscLayoutItem* r9 = tree((u8*)"[ { \"id\": \"t\", \"class\": \"UXLabel\", \"left\": 20, \"right\": 20, \"bottom\": 50, \"minHeight\": 40, \"wrap\": true } ]", (i32)300, (i32)400);
    find(r9, (u8*)"t").heightForWidth = &wrapped;
    run(r9);
    ck(at(r9, (u8*)"t", (i32)20, (i32)310, (i32)260, (i32)40), "held at its foot with a least height above its text's: its foot stays on the rule");
    UXRscLayoutItem* r10 = tree((u8*)"[ { \"id\": \"t\", \"class\": \"UXLabel\", \"left\": 20, \"right\": 20, \"centreY\": true, \"wrap\": true } ]", (i32)100, (i32)400);
    find(r10, (u8*)"t").heightForWidth = &wrapped;
    run(r10);
    ck(at(r10, (u8*)"t", (i32)20, (i32)164, (i32)60, (i32)72), "centred, its height from its text: centred at that height");

    // a row stack, equal widths
    UXRscLayoutItem* st = new UXRscLayoutItem();
    st.cls = String.withCString("UXStack");
    st.w = (i32)300;
    st.h = (i32)40;
    try
        {
        st.rules = (Map*)JSON.parse(String.withCString("{ \"axis\": \"row\", \"spacing\": 10, \"distribute\": \"equal\", \"align\": \"centre\" }"));
        }
    catch (JSONError e)
        {
        }
    for (i32 i = (i32)0; i < (i32)3; i = i + (i32)1)
        {
        UXRscLayoutItem* b = new UXRscLayoutItem();
        b.id = String.withFormat("b%d", i);
        b.natW = (i32)60;
        b.natH = (i32)28;
        st.children.add(b);
        }
    run(st);
    ck(at(st, (u8*)"b0", (i32)0, (i32)6, (i32)93, (i32)28) && at(st, (u8*)"b1", (i32)103, (i32)6, (i32)93, (i32)28) &&
           at(st, (u8*)"b2", (i32)206, (i32)6, (i32)93, (i32)28),
       "a row stack: equal widths, the spacing between, centred across");
    ((UXRscLayoutItem* ?)st.children.get((u32)1)).hidden = true;
    run(st);
    ck(at(st, (u8*)"b2", (i32)155, (i32)6, (i32)145, (i32)28), "...a hidden child gives its share to the rest");

    // a form grid: label column as wide as the widest label, labels against the fields, a full row
    UXRscLayoutItem* g = new UXRscLayoutItem();
    g.cls = String.withCString("UXFormGrid");
    g.w = (i32)400;
    g.h = (i32)300;
    try
        {
        g.rules = (Map*)JSON.parse(String.withCString("{ \"spacing\": 8, \"columnGap\": 12, \"padding\": 10 }"));
        }
    catch (JSONError e)
        {
        }
    u8* gids[5];
    gids[0] = (u8*)"lName"; gids[1] = (u8*)"fName"; gids[2] = (u8*)"lServer"; gids[3] = (u8*)"fServer"; gids[4] = (u8*)"note";
    i32 gw[5];
    gw[0] = (i32)40; gw[1] = (i32)160; gw[2] = (i32)90; gw[3] = (i32)160; gw[4] = (i32)200;
    i32 gh[5];
    gh[0] = (i32)16; gh[1] = (i32)24; gh[2] = (i32)16; gh[3] = (i32)24; gh[4] = (i32)40;
    for (i32 i = (i32)0; i < (i32)5; i = i + (i32)1)
        {
        UXRscLayoutItem* c = new UXRscLayoutItem();
        c.id = String.withCString(gids[i]);
        c.natW = gw[i];
        c.natH = gh[i];
        if (i == (i32)4)
            {
            c.rules.set(String.withCString("span"), (Object*)Number.withBool(true));
            }
        g.children.add(c);
        }
    run(g);
    ck(at(g, (u8*)"lName", (i32)60, (i32)14, (i32)40, (i32)16) && at(g, (u8*)"fName", (i32)112, (i32)10, (i32)278, (i32)24),
       "a grid row: the short label against the field, the field from the column's edge to the end, centred on the row");
    // a field of three lines with "firstLine": its label beside the first line, not the middle
    UXRscLayoutItem* g2 = new UXRscLayoutItem();
    g2.cls = String.withCString("UXFormGrid");
    g2.w = (i32)400;
    g2.h = (i32)300;
    try
        {
        g2.rules = (Map*)JSON.parse(String.withCString("{ \"spacing\": 8, \"columnGap\": 12, \"padding\": 10 }"));
        }
    catch (JSONError e)
        {
        }
    UXRscLayoutItem* lTo = new UXRscLayoutItem();
    lTo.id = String.withCString("lTo");
    lTo.natW = (i32)30;
    lTo.natH = (i32)16;
    g2.children.add(lTo);
    UXRscLayoutItem* fTo = new UXRscLayoutItem();
    fTo.id = String.withCString("fTo");
    fTo.natW = (i32)200;
    fTo.natH = (i32)72;
    g2.children.add(fTo);
    run(g2);
    ck((i32)lTo.y == (i32)38, "a label beside a field of three lines: centred on the row");
    fTo.rules.set(String.withCString("firstLine"), (Object*)Number.withI32((i32)26));
    run(g2);
    ck((i32)lTo.y == (i32)15, "...with firstLine 26 on the field: centred on its first line");
    ck(at(g, (u8*)"lServer", (i32)10, (i32)46, (i32)90, (i32)16) && at(g, (u8*)"fServer", (i32)112, (i32)42, (i32)278, (i32)24),
       "...the widest label sets the column");
    ck(at(g, (u8*)"note", (i32)10, (i32)74, (i32)380, (i32)40), "a spanning row is full width");
    find(g, (u8*)"fServer").hidden = true;
    run(g);
    ck(at(g, (u8*)"note", (i32)10, (i32)42, (i32)380, (i32)40) && at(g, (u8*)"lName", (i32)10, (i32)14, (i32)40, (i32)16),
       "a hidden field takes its row with it (the column keeps to the rows shown)");
    find(g, (u8*)"fServer").hidden = false;
    g.rules.set(String.withCString("stack"), (Object*)Number.withBool(true));
    run(g);
    ck(at(g, (u8*)"lName", (i32)10, (i32)10, (i32)380, (i32)16) && at(g, (u8*)"fName", (i32)10, (i32)30, (i32)380, (i32)24),
       "stacked (a narrow theme): the label above its field, both full width");

    // a cell grid: 12 words in 3 columns down each column first, then 2 columns (a phone)
    UXRscLayoutItem* cg = new UXRscLayoutItem();
    cg.cls = String.withCString("UXGrid");
    cg.w = (i32)320;
    cg.h = (i32)400;
    try
        {
        cg.rules = (Map*)JSON.parse(String.withCString("{ \"columns\": 3, \"order\": \"column\", \"spacing\": 4, \"columnGap\": 10 }"));
        }
    catch (JSONError e)
        {
        }
    for (i32 i = (i32)0; i < (i32)12; i = i + (i32)1)
        {
        UXRscLayoutItem* w = new UXRscLayoutItem();
        w.id = String.withFormat("w%d", i + (i32)1);
        w.natW = (i32)60;
        w.natH = (i32)24;
        cg.children.add(w);
        }
    run(cg);
    // cells (320 - 2*10) / 3 = 100 wide; rows 28 apart
    ck(at(cg, (u8*)"w1", (i32)0, (i32)0, (i32)100, (i32)24) && at(cg, (u8*)"w4", (i32)0, (i32)84, (i32)100, (i32)24) &&
           at(cg, (u8*)"w5", (i32)110, (i32)0, (i32)100, (i32)24) && at(cg, (u8*)"w12", (i32)220, (i32)84, (i32)100, (i32)24),
       "12 words in 3 columns, down each column: 1-4 in the first, 5 tops the second, 12 ends the third");
    cg.rules.set(String.withCString("columns"), (Object*)Number.withI64((i64)2));
    run(cg);
    ck(at(cg, (u8*)"w6", (i32)0, (i32)140, (i32)155, (i32)24) && at(cg, (u8*)"w7", (i32)165, (i32)0, (i32)155, (i32)24),
       "...in 2 columns (a phone): 1-6 down the first, 7 tops the second");
    cg.rules.set(String.withCString("order"), (Object*)String.withCString("row"));
    run(cg);
    ck(at(cg, (u8*)"w2", (i32)165, (i32)0, (i32)155, (i32)24) && at(cg, (u8*)"w3", (i32)0, (i32)28, (i32)155, (i32)24),
       "...row by row: 2 beside 1, 3 below");

    // errors
    UXRscLayout* e1 = run(tree((u8*)"[ { \"id\": \"a\", \"below\": \"titel\" } ]", (i32)100, (i32)100));
    ck(errorHas(e1, (u8*)"a: rules: no sibling view 'titel'"), "a missing sibling is named");
    UXRscLayout* e2 = run(tree((u8*)"[ { \"id\": \"a\", \"below\": \"b\" }, { \"id\": \"b\", \"below\": \"a\" } ]", (i32)100, (i32)100));
    ck(errorHas(e2, (u8*)"(a circle)"), "a circle is found, not looped on");
    UXRscLayout* e3 = run(tree((u8*)"[ { \"id\": \"a\", \"left\": 1, \"right\": 1, \"width\": 50 } ]", (i32)100, (i32)100));
    ck(errorHas(e3, (u8*)"a: horizontal: more rules than the axis takes"), "left, right and width is too many");
    UXRscLayout* e4 = run(tree((u8*)"[ { \"id\": \"a\", \"gap\": \"huge\", \"below\": \"b\" }, { \"id\": \"b\", \"top\": 0 } ]", (i32)100, (i32)100));
    ck(errorHas(e4, (u8*)"gap: a number, or small, standard or large, not 'huge'"), "an unknown gap name");
    if (gFails == (i32)0)
        {
        Stdio.printf("PASS: placement rules\n");
        }
    else
        {
        Stdio.printf("FAIL: %d check(s)\n", gFails);
        }
    }
