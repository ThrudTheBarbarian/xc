// test_stackview_views.xc — UXStack as a live container: arranged views placed, laid out again when the
// stack is resized (by setFrame and by the window's springs-and-struts pass) and when a view is added,
// inserted, removed, hidden or shown; nested stacks; a view that wraps; and a stack in an rsc document
// (its attributes, its children in order, a child that grows), loaded, written and read back.
//
// Views need a driver to live in a view tree: the AppKit driver in capture mode (no window shown) on
// macOS, the Win32 driver under Wine on win64.  test_stackview covers the arithmetic alone.
#import <Stdio.xc>
#if OS_windows
#import "UXWin32Driver.xc"
#else
#import "UXAppKitDriver.xc"
#endif
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXLayoutViews.xc"
#import "UXRsc.xc"
#import "UXRscWrite.xc"

i32 gFails;
void frame(u8* what, UXView* v, i32 x, i32 y, i32 w, i32 h)
    {
    UXRect f = v.frame();
    if ((i32)f.x == x && (i32)f.y == y && (i32)f.w == w && (i32)f.h == h)
        {
        Stdio.printf("  ok   %s = %d,%d %dx%d\n", what, (i32)f.x, (i32)f.y, (i32)f.w, (i32)f.h);
        }
    else
        {
        Stdio.printf("  FAIL %s = %d,%d %dx%d (want %d,%d %dx%d)\n", what, (i32)f.x, (i32)f.y, (i32)f.w, (i32)f.h, x, y, w, h);
        gFails = gFails + (i32)1;
        }
    }
void check(u8* what, bool ok)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + (i32)1;
        }
    }
bool streq(u8* a, u8* b)
    {
    if (a == (u8*)0 || b == (u8*)0)
        {
        return a == b;
        }
    i32 i = (i32)0;
    while (a[i] != (u8)0 && a[i] == b[i])
        {
        i = i + (i32)1;
        }
    return a[i] == b[i];
    }

// a view whose height depends on its width: 600 square pixels of "text"
class Wrapper : UXView
    {
    i32 preferredHeightFor(i32 w)
        {
        return w > (i32)0 ? (i32)6000 / w : (i32)0;
        }
    }
class Owner : Object<UXDesignable>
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

UXRscObject* add(UXRscObject* parent, i32 type, i32 x, i32 y, i32 w, i32 h)
    {
    UXRscObject* o = UXRscObject.make(type, x, y, w, h);
    parent.addChild(o);
    return o;
    }

// A form with a row stack at 10,10 300x40: insets 2,4,2,4, spacing 6, distribute fill; three buttons
// designed at assorted places and sizes (60, 80, 50 wide), the second growing.
i32 gStackId;
i32 gB0;
i32 gB1;
i32 gB2;
UXRscDoc* stackDoc(void)
    {
    UXRscDoc* d = UXRscDoc.emptyDialog();
    UXRscTree* t = d.treeAt((i32)0);
    t.name = (u8*)"STACKED";
    t.root.w = (i32)320;
    t.root.h = (i32)60;
    UXRscObject* st = add(t.root, (i32)UXR_T_BOX, (i32)10, (i32)10, (i32)300, (i32)40);
    UXRscObject* b0 = add(st, (i32)UXR_T_BUTTON, (i32)200, (i32)5, (i32)60, (i32)24);
    UXRscObject* b1 = add(st, (i32)UXR_T_BUTTON, (i32)0, (i32)0, (i32)80, (i32)24);
    UXRscObject* b2 = add(st, (i32)UXR_T_BUTTON, (i32)100, (i32)10, (i32)50, (i32)24);
    d.setClassOf(t, st, (u8*)"UXStack");
    d.setAttrOf(t, st, (u8*)"axis", (u8*)"row");
    d.setAttrOf(t, st, (u8*)"spacing", (u8*)"6");
    d.setAttrOf(t, st, (u8*)"insets", (u8*)"2,4,2,4");
    d.setAttrOf(t, st, (u8*)"distribute", (u8*)"fill");
    d.setAttrOf(t, b1, (u8*)"grow", (u8*)"1");
    gStackId = d.ensureLogicalId(t, st);
    gB0 = d.ensureLogicalId(t, b0);
    gB1 = d.ensureLogicalId(t, b1);
    gB2 = d.ensureLogicalId(t, b2);
    return d;
    }
void checkLoaded(u8* which, UXRscDoc* d)
    {
    UXRscInstance* ni = UXRsc.loadDocAs(d, (i32)0, (i32)UXR_V_DESKTOP, (i32)UXR_V_ORIENT_NONE, (UXDesignable*)new Owner(), (UXView*)0);
    check("the form loads", ni != (UXRscInstance*)0);
    if (ni == (UXRscInstance*)0)
        {
        return;
        }
    UXStack* sk = (UXStack* ?)ni.viewForLogical(gStackId);
    check("the box of class UXStack is a UXStack", sk != (UXStack*)0);
    if (sk == (UXStack*)0)
        {
        return;
        }
    check("a row, spacing 6, distribute fill", sk.axis == (i32)UX_STACK_ROW && sk.spacing == (i32)6 && sk.distribution == (i32)UX_STACK_DIST_FILL);
    check("its three children arranged, in the document's order", sk.arrangedCount() == (i32)3 &&
          sk.arrangedAt((i32)0) == ni.viewForLogical(gB0) && sk.arrangedAt((i32)2) == ni.viewForLogical(gB2));
    Stdio.printf("  (%s)\n", which);
    // 292 along, 36 across; 280 after spacing, 190 used: the growing second takes the 90 left
    frame("first child: designed width, at the left inset", ni.viewForLogical(gB0), (i32)4, (i32)2, (i32)60, (i32)36);
    frame("second child grows", ni.viewForLogical(gB1), (i32)70, (i32)2, (i32)170, (i32)36);
    frame("third child ends at the right inset", ni.viewForLogical(gB2), (i32)246, (i32)2, (i32)50, (i32)36);
    }

void main(void)
    {
    gFails = (i32)0;
#if OS_windows
    UXWin32Driver* drv = new UXWin32Driver();
#else
    ux_ak_set_capture((i32)1);
    UXAppKitDriver* drv = new UXAppKitDriver();
#endif
    gDriver = drv;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    drv.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)drv);
    gApp = app;
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Stacks", UXGeom.make((i16)0, (i16)0, (i16)500, (i16)500), content);
    app.addWindow(win);

    Stdio.printf("-- a column: added views placed, spacing 8, padding 10\n");
    UXStack* col = UXStack.column((i32)8);
    content.addSubview(col, UXGeom.make((i16)0, (i16)0, (i16)200, (i16)300));
    col.setPadding((i32)10);
    UXView* a = new UXView();
    UXView* b = new UXView();
    UXView* c = new UXView();
    col.addArrangedSubview(a, (i32)100, (i32)20);
    col.addArrangedSubview(b, (i32)100, (i32)30);
    col.addArrangedSubview(c, (i32)100, (i32)40);
    frame("a", a, (i32)10, (i32)10, (i32)180, (i32)20);
    frame("b", b, (i32)10, (i32)38, (i32)180, (i32)30);
    frame("c", c, (i32)10, (i32)76, (i32)180, (i32)40);

    Stdio.printf("-- hidden views take no room\n");
    b.setHidden(true);
    frame("c moves up over the hidden b", c, (i32)10, (i32)38, (i32)180, (i32)40);
    b.setHidden(false);
    frame("shown again: c back below b", c, (i32)10, (i32)76, (i32)180, (i32)40);

    Stdio.printf("-- insert, remove\n");
    UXView* d0 = new UXView();
    col.insertArrangedSubview(d0, (i32)100, (i32)12, (i32)0);
    frame("inserted first", d0, (i32)10, (i32)10, (i32)180, (i32)12);
    frame("a after it", a, (i32)10, (i32)30, (i32)180, (i32)20);
    col.removeArrangedSubview(d0);
    d0.removeFromSuperview();
    frame("removed: a first again", a, (i32)10, (i32)10, (i32)180, (i32)20);
    check("three arranged", col.arrangedCount() == (i32)3);

    Stdio.printf("-- alignment and distribution, changed live\n");
    col.setAlignment((i32)UX_STACK_ALIGN_CENTRE);
    frame("centred across: own width", b, (i32)50, (i32)38, (i32)100, (i32)30);
    col.setAlignment((i32)UX_STACK_ALIGN_FILL);
    col.setDistribution((i32)UX_STACK_DIST_FILL);
    col.setGrows(b, true);
    // 280 along, 16 of spacing, 90 used: b takes the 174 left
    frame("fill: b grows", b, (i32)10, (i32)38, (i32)180, (i32)204);
    frame("...c at the bottom inset", c, (i32)10, (i32)250, (i32)180, (i32)40);

    Stdio.printf("-- resized by setFrame\n");
    col.setFrame(UXGeom.make((i16)0, (i16)0, (i16)300, (i16)400));
    frame("wider and taller: b takes the extra 100", b, (i32)10, (i32)38, (i32)280, (i32)304);
    frame("c at the new bottom inset", c, (i32)10, (i32)350, (i32)280, (i32)40);

    Stdio.printf("-- nested, and resized by the window's springs\n");
    UXView* holder = new UXView();
    content.addSubview(holder, UXGeom.make((i16)0, (i16)0, (i16)240, (i16)100));
    UXStack* rowS = UXStack.row((i32)0);
    holder.addSubview(rowS, UXGeom.make((i16)0, (i16)0, (i16)240, (i16)100));
    rowS.setAutoresizeMask((i32)UX_FLEX_WIDTH | (i32)UX_FLEX_HEIGHT);
    rowS.setDistribution((i32)UX_STACK_DIST_EQUAL);
    UXView* left = new UXView();
    UXStack* inner = UXStack.column((i32)4);
    rowS.addArrangedSubview(left, (i32)10, (i32)10);
    rowS.addArrangedSubview(inner, (i32)10, (i32)10);
    UXView* i0 = new UXView();
    UXView* i1 = new UXView();
    inner.setDistribution((i32)UX_STACK_DIST_FILL);
    inner.addArrangedSubview(i0, (i32)50, (i32)20);
    inner.addArrangedSubview(i1, (i32)50, (i32)20);
    frame("the inner column, half the row", inner, (i32)120, (i32)0, (i32)120, (i32)100);
    frame("its last view takes the rest", i1, (i32)0, (i32)24, (i32)120, (i32)76);
    holder.setFrame(UXGeom.make((i16)0, (i16)0, (i16)400, (i16)200));
    holder.resizeSubviews((i32)240, (i32)100, (i32)400, (i32)200);
    frame("springs: the row follows its parent", rowS, (i32)0, (i32)0, (i32)400, (i32)200);
    frame("...the inner column is half of it", inner, (i32)200, (i32)0, (i32)200, (i32)200);
    frame("...and lays out again inside", i1, (i32)0, (i32)24, (i32)200, (i32)176);

    Stdio.printf("-- a view that wraps\n");
    UXStack* wcol = UXStack.column((i32)0);
    content.addSubview(wcol, UXGeom.make((i16)0, (i16)0, (i16)100, (i16)300));
    Wrapper* wr = new Wrapper();
    wcol.addArrangedSubview(wr, (i32)100, (i32)10);
    frame("as tall as it asks at the column's width", wr, (i32)0, (i32)0, (i32)100, (i32)60);
    wcol.setFrame(UXGeom.make((i16)0, (i16)0, (i16)200, (i16)300));
    frame("wider: shorter", wr, (i32)0, (i32)0, (i32)200, (i32)30);

    Stdio.printf("-- in an rsc document\n");
    UXRscDoc* doc = stackDoc();
    checkLoaded((u8*)"the document as built", doc);
    Data* bytes = UXRscWriter.write(doc);
    UXRscDoc* back = UXRscReader.read(bytes.bytes(), bytes.length());
    check("written and read back", back != (UXRscDoc*)0);
    if (back != (UXRscDoc*)0)
        {
        i32 fid = back.formIdOf(back.treeAt((i32)0));
        check("the stack's class survives", streq(back.classOf(back.treeAt((i32)0), back.treeAt((i32)0).root.childAt((i32)0)), (u8*)"UXStack"));
        check("its attributes survive", streq(back.attrIn(fid, gStackId, (i32)UXR_ATTR_SHARED, (u8*)"insets"), (u8*)"2,4,2,4") &&
              streq(back.attrIn(fid, gStackId, (i32)UXR_ATTR_SHARED, (u8*)"distribute"), (u8*)"fill") &&
              streq(back.attrIn(fid, gB1, (i32)UXR_ATTR_SHARED, (u8*)"grow"), (u8*)"1"));
        Data* again = UXRscWriter.write(back);
        bool same = again.length() == bytes.length();
        for (i32 i = (i32)0; same && i < bytes.length(); i = i + (i32)1)
            {
            same = again.bytes()[i] == bytes.bytes()[i];
            }
        check("a second write is byte-identical", same);
        checkLoaded((u8*)"the document read back", back);
        }

    if (gFails == (i32)0)
        {
        Stdio.printf("PASS: UXStack -- live layout, hidden views, insert and remove, resize, nesting, wrapping, rsc documents\n");
        }
    else
        {
        Stdio.printf("FAIL: %d\n", gFails);
        }
    }
