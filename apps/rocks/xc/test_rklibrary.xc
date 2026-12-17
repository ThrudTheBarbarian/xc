// test_rklibrary.xc — the library's UXKit views: every class the library offers is one the loader
// can make, and each placed from the library is a view of its class on the canvas and in a loaded
// form, with the settings the inspector edits applied.
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXWindow.xc"
#import "UXGeometry.xc"
#import "UXRsc.xc"
#import "UXRscModel.xc"
#import "UXRscRead.xc"
#import "UXRscWrite.xc"
#import "RKMainController.xc"
#import "RKMainBuilder.xc"

i32 gFails;
void check(u8* what, i32 got, i32 want)
    {
    if (got == want)
        {
        Stdio.printf("  ok   %s = %d\n", what, (i16)got);
        }
    else
        {
        Stdio.printf("  FAIL %s = %d (want %d)\n", what, (i16)got, (i16)want);
        gFails = gFails + (i32)1;
        }
    }
void checkTrue(u8* what, bool got)
    {
    check(what, got ? (i32)1 : (i32)0, (i32)1);
    }
// place the library item `name` at (x, y) on the form; the placed object
UXRscObject* place(RKMainController* c, u8* name, i32 x, i32 y)
    {
    c.libraryPick(c.library.named(name));
    c.placeAt(x, y);
    return c.selected;
    }
void setAttr(RKMainController* c, u8* key, u8* value)
    {
    RKRow* r = c.inspectorCtl.rowNamed(key);
    if (r == (RKRow*)0)
        {
        Stdio.printf("  FAIL no %s row\n", key);
        gFails = gFails + (i32)1;
        return;
        }
    r.field.setText(value);
    c.inspectorCtl.onField(r.field);
    }
UXView* loadedFor(UXRscInstance* ni, UXRscObject* o)
    {
    for (u32 i = (u32)0; i < ni.objs.count(); i = i + (u32)1)
        {
        if ((UXRscObject* ?)ni.objs.get(i) == o)
            {
            return (UXView* ?)ni.views.get(i);
            }
        }
    return (UXView*)0;
    }

void main(void)
    {
    gFails = (i32)0;
    ux_ak_set_capture((i32)1);
    UXAppKitDriver* d = new UXAppKitDriver();
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    if (!d.boot(&sw, &sh))
        {
        Stdio.printf("SKIP: no AppKit boot\n");
        return;
        }
    UXWindow* win = new UXWindow();
    UXView* content = new UXView();
    win.open((u8*)"Rocks", UXGeom.make((i16)0, (i16)0, (i16)1100, (i16)700), content);
    RKMainController* c = new RKMainController();
    checkTrue("the window wires", RKMainBuilder.buildInto(content, c, (i16)1100, (i16)700));

    Stdio.printf("-- every UXKit class in the library can be made\n");
    for (i32 i = (i32)0; i < c.library.count(); i = i + (i32)1)
        {
        RKLibraryItem* it = (RKLibraryItem* ?)c.library.all.get((u32)i);
        if (it.cls != (u8*)0 && UXRsc.makeUXKit(it.cls) == (Object*)0)
            {
            Stdio.printf("  FAIL the loader cannot make %s\n", it.cls);
            gFails = gFails + (i32)1;
            }
        }

    UXRscDoc* r = new UXRscDoc();
    UXRscTree* t = new UXRscTree();
    t.name = (u8*)"MAIN";
    t.root = UXRscObject.make((i32)UXR_T_BOX, (i32)0, (i32)0, (i32)500, (i32)400);
    r.addTree(t);
    c.showResource(r, (i32)0);
    win.tree.finalise();

    Stdio.printf("-- placed and set\n");
    UXRscObject* tvo = place(c, (u8*)"Text View", (i32)20, (i32)20);
    checkTrue("a text view is placed", tvo != (UXRscObject*)0);
    setAttr(c, (u8*)"text", (u8*)"Once upon a time");
    setAttr(c, (u8*)"fontSize", (u8*)"18");
    UXRscObject* dpo = place(c, (u8*)"Date Picker", (i32)20, (i32)200);
    setAttr(c, (u8*)"date", (u8*)"2026-10-08");
    UXRscObject* bco = place(c, (u8*)"Breadcrumb", (i32)20, (i32)260);
    setAttr(c, (u8*)"segments", (u8*)"Home|Music|Jazz");
    UXRscObject* tblo = place(c, (u8*)"Table View", (i32)20, (i32)320);
    setAttr(c, (u8*)"columns", (u8*)"Name:120|Size:60");
    UXRscObject* olo = place(c, (u8*)"Outline View", (i32)260, (i32)20);
    setAttr(c, (u8*)"columns", (u8*)"Item:180");
    UXRscObject* cvo = place(c, (u8*)"Collection View", (i32)260, (i32)200);
    setAttr(c, (u8*)"items", (u8*)"One|Two|Three");
    UXRscObject* sco = place(c, (u8*)"Scroll View", (i32)20, (i32)480);
    UXRscObject* lbo = place(c, (u8*)"Label", (i32)40, (i32)500);
    UXRscObject* spo = place(c, (u8*)"Split View", (i32)260, (i32)480);
    UXRscObject* lbo2 = place(c, (u8*)"Label", (i32)380, (i32)500);
    setAttr(c, (u8*)"slot", (u8*)"1");
    UXRscObject* tbo = place(c, (u8*)"Tab View", (i32)260, (i32)800);
    UXRscObject* lbo3 = place(c, (u8*)"Label", (i32)280, (i32)850);
    setAttr(c, (u8*)"slot", (u8*)"1");
    UXRscObject* nvo = place(c, (u8*)"Navigation View", (i32)20, (i32)1000);
    UXRscObject* lbo4 = place(c, (u8*)"Label", (i32)320, (i32)1050);
    setAttr(c, (u8*)"slot", (u8*)"1");
    checkTrue("on the canvas, a UXTextView", (UXTextView* ?)(Object*)c.canvasMap.viewFor(tvo) != (UXTextView*)0);
    checkTrue("a UXDatePicker", (UXDatePicker* ?)(Object*)c.canvasMap.viewFor(dpo) != (UXDatePicker*)0);
    checkTrue("a UXBreadcrumb", (UXBreadcrumb* ?)(Object*)c.canvasMap.viewFor(bco) != (UXBreadcrumb*)0);
    UXTableView* tblw = (UXTableView* ?)(Object*)c.canvasMap.viewFor(tblo);
    UXOutlineView* olw = (UXOutlineView* ?)(Object*)c.canvasMap.viewFor(olo);
    UXCollectionView* cvw = (UXCollectionView* ?)(Object*)c.canvasMap.viewFor(cvo);
    checkTrue("a UXTableView", tblw != (UXTableView*)0);
    check("with two columns", tblw != (UXTableView*)0 ? tblw.numberOfColumns() : (i32)0, (i32)2);
    check("and the widths given", tblw != (UXTableView*)0 ? (i32)tblw.columnWidth((i32)1) : (i32)0, (i32)60);
    checkTrue("a UXOutlineView", olw != (UXOutlineView*)0);
    check("with its column", olw != (UXOutlineView*)0 ? olw.numberOfColumns() : (i32)0, (i32)1);
    checkTrue("a UXCollectionView", cvw != (UXCollectionView*)0);
    check("with its three items", cvw != (UXCollectionView*)0 ? cvw.count() : (i32)0, (i32)3);
    UXScrollView* scw = (UXScrollView* ?)(Object*)c.canvasMap.viewFor(sco);
    UXView* lbw = (UXView* ?)c.canvasMap.viewFor(lbo);
    checkTrue("a UXScrollView", scw != (UXScrollView*)0);
    check("a control dropped on it becomes its child", sco != (UXRscObject*)0 ? sco.childCount() : (i32)0, (i32)1);
    checkTrue("and the canvas puts it in the document",
              scw != (UXScrollView*)0 && lbw != (UXView*)0 && lbw.superview == scw.document());
    UXSplitView* spw = (UXSplitView* ?)(Object*)c.canvasMap.viewFor(spo);
    UXView* lbw2 = (UXView* ?)c.canvasMap.viewFor(lbo2);
    checkTrue("a UXSplitView", spw != (UXSplitView*)0);
    check("a control in its second pane nests", spo != (UXRscObject*)0 ? spo.childCount() : (i32)0, (i32)1);
    checkTrue("and the canvas puts it in pane 1",
              spw != (UXSplitView*)0 && lbw2 != (UXView*)0 && lbw2.superview == spw.secondPane());
    UXTabView* tbw = (UXTabView* ?)(Object*)c.canvasMap.viewFor(tbo);
    UXView* lbw3 = (UXView* ?)c.canvasMap.viewFor(lbo3);
    checkTrue("a UXTabView", tbw != (UXTabView*)0);
    check("a control in its second tab nests", tbo != (UXRscObject*)0 ? tbo.childCount() : (i32)0, (i32)1);
    checkTrue("and the canvas puts it in tab 1",
              tbw != (UXTabView*)0 && lbw3 != (UXView*)0 && lbw3.superview == tbw.contentAt((i32)1));
    UXNavigationView* nvw = (UXNavigationView* ?)(Object*)c.canvasMap.viewFor(nvo);
    UXView* lbw4 = (UXView* ?)c.canvasMap.viewFor(lbo4);
    checkTrue("a UXNavigationView", nvw != (UXNavigationView*)0);
    check("its two panes", nvw != (UXNavigationView*)0 ? nvw.count() : (i32)0, (i32)2);
    check("a control in its second pane nests", nvo != (UXRscObject*)0 ? nvo.childCount() : (i32)0, (i32)1);
    checkTrue("and the canvas puts it in pane 1",
              nvw != (UXNavigationView*)0 && lbw4 != (UXView*)0 && lbw4.superview == nvw.paneAt((i32)1));
    // a stack: two labels dropped in it are arranged, live as its attributes change
    UXRscObject* sko = place(c, (u8*)"Stack", (i32)20, (i32)1400);
    if (sko != (UXRscObject*)0)
        {
        sko.w = (i32)400; // room for two labels side by side and some over, for distribute fill
        c.rebuildShownPane();
        }
    UXRscObject* ska = place(c, (u8*)"Label", (i32)40, (i32)1410);
    UXRscObject* skb = place(c, (u8*)"Label", (i32)40, (i32)1480);
    UXStack* skw = (UXStack* ?)(Object*)c.canvasMap.viewFor(sko);
    checkTrue("a UXStack", skw != (UXStack*)0);
    check("two controls dropped in it nest", sko != (UXRscObject*)0 ? sko.childCount() : (i32)0, (i32)2);
    check("and it arranges both", skw != (UXStack*)0 ? skw.arrangedCount() : (i32)0, (i32)2);
    UXView* skav = c.canvasMap.viewFor(ska);
    UXView* skbv = c.canvasMap.viewFor(skb);
    checkTrue("a column: the first at the top, the full width",
              skav != (UXView*)0 && skw != (UXStack*)0 && (i32)skav.frame().y == (i32)0 && (i32)skav.frame().w == (i32)skw.frame().w);
    checkTrue("the second under it, the spacing between",
              skav != (UXView*)0 && skbv != (UXView*)0 && (i32)skbv.frame().y == (i32)skav.frame().h + (i32)8);
    checkTrue("each object keeps its designed size, stretched to the column only on the canvas",
              skbv != (UXView*)0 && skb.w < (i32)skbv.frame().w);
    c.selectObject(sko);
    setAttr(c, (u8*)"axis", (u8*)"row");
    setAttr(c, (u8*)"spacing", (u8*)"10");
    skw = (UXStack* ?)(Object*)c.canvasMap.viewFor(sko);
    skav = c.canvasMap.viewFor(ska);
    skbv = c.canvasMap.viewFor(skb);
    checkTrue("axis row: side by side, 10 apart, on the canvas at once",
              skav != (UXView*)0 && skbv != (UXView*)0 && (i32)skbv.frame().y == (i32)0 &&
              (i32)skbv.frame().x == (i32)skav.frame().w + (i32)10);
    c.selectObject(skb);
    setAttr(c, (u8*)"grow", (u8*)"1");
    c.selectObject(sko);
    setAttr(c, (u8*)"distribute", (u8*)"fill");
    skw = (UXStack* ?)(Object*)c.canvasMap.viewFor(sko);
    skbv = c.canvasMap.viewFor(skb);
    checkTrue("distribute fill: the control that grows takes the rest of the row",
              skw != (UXStack*)0 && skbv != (UXView*)0 && (i32)skbv.frame().x + (i32)skbv.frame().w == (i32)skw.frame().w);
    checkTrue("a table view is designable", (UXDesignable* ?)(Object*)tblw != (UXDesignable*)0);
    checkTrue("its datasource is an outlet",
              (UXDesignable* ?)(Object*)tblw != (UXDesignable*)0 &&
              ((UXDesignable* ?)(Object*)tblw).setOutlet((u8*)"dataSource", (Object*)c.library));
    checkTrue("a wrong type is refused",
              (UXDesignable* ?)(Object*)tblw != (UXDesignable*)0 &&
              !((UXDesignable* ?)(Object*)tblw).setOutlet((u8*)"dataSource", (Object*)new UXLabel()));

    // today's controls, each placed on the form as its own class
    UXRscObject* sfo = place(c, (u8*)"Search Field", (i32)20, (i32)1700);
    UXRscObject* slo = place(c, (u8*)"Status Line", (i32)20, (i32)1760);
    UXRscObject* dfo = place(c, (u8*)"Duration Field", (i32)20, (i32)1820);
    UXRscObject* fbo = place(c, (u8*)"Format Bar", (i32)20, (i32)1880);
    UXRscObject* reo = place(c, (u8*)"Rule Editor", (i32)20, (i32)1940);
    UXRscObject* tpo = place(c, (u8*)"Time Picker", (i32)20, (i32)2000);
    if (tpo != (UXRscObject*)0)
        {
        setAttr(c, (u8*)"time", (u8*)"14:05:30");
        }
    checkTrue("a search field, a status line, a duration field, a format bar and a rule editor on the canvas",
              (UXSearchField* ?)(Object*)c.canvasMap.viewFor(sfo) != (UXSearchField*)0 &&
              (UXStatusLine* ?)(Object*)c.canvasMap.viewFor(slo) != (UXStatusLine*)0 &&
              (UXDurationField* ?)(Object*)c.canvasMap.viewFor(dfo) != (UXDurationField*)0 &&
              (UXFormatBar* ?)(Object*)c.canvasMap.viewFor(fbo) != (UXFormatBar*)0 &&
              (UXRuleEditor* ?)(Object*)c.canvasMap.viewFor(reo) != (UXRuleEditor*)0);

    checkTrue("a time picker on the canvas, at 14:05:30",
              (UXTimePicker* ?)(Object*)c.canvasMap.viewFor(tpo) != (UXTimePicker*)0 &&
              ((UXTimePicker* ?)(Object*)c.canvasMap.viewFor(tpo)).hour() == (i32)14 &&
              ((UXTimePicker* ?)(Object*)c.canvasMap.viewFor(tpo)).minute() == (i32)5 &&
              ((UXTimePicker* ?)(Object*)c.canvasMap.viewFor(tpo)).second() == (i32)30 &&
              ((UXTimePicker* ?)(Object*)c.canvasMap.viewFor(tpo)).showsSeconds());

    Stdio.printf("-- saved and loaded\n");
    Data* b = UXRscWriter.write(c.doc);
    UXRscDoc* back = UXRscReader.read(b.bytes(), b.length());
    UXView* host = new UXView();
    content.addSubview(host, UXGeom.make((i16)0, (i16)0, (i16)500, (i16)400));
    UXRscInstance* ni = UXRsc.loadDoc(back, (i32)0, (UXDesignable*)0, host);
    UXRscTree* bt = back.treeAt((i32)0);
    UXTextView* tv = (UXTextView* ?)(Object*)loadedFor(ni, bt.root.childAt((i32)0));
    checkTrue("the text view loads as one", tv != (UXTextView*)0);
    checkTrue("with its text", tv != (UXTextView*)0 && tv.text().equals(String.withCString((u8*)"Once upon a time")));
    UXDatePicker* dp = (UXDatePicker* ?)(Object*)loadedFor(ni, bt.root.childAt((i32)1));
    checkTrue("the date picker loads as one", dp != (UXDatePicker*)0);
    check("on the day it was given", dp != (UXDatePicker*)0 ? dp.day() : (i32)0, (i32)8);
    check("...of the month", dp != (UXDatePicker*)0 ? dp.month() : (i32)0, (i32)10);
    UXBreadcrumb* bc = (UXBreadcrumb* ?)(Object*)loadedFor(ni, bt.root.childAt((i32)2));
    checkTrue("the breadcrumb loads as one", bc != (UXBreadcrumb*)0);
    check("with its three segments", bc != (UXBreadcrumb*)0 ? (i32)bc.segments.count() : (i32)0, (i32)3);
    UXTableView* tbl = (UXTableView* ?)(Object*)loadedFor(ni, bt.root.childAt((i32)3));
    checkTrue("the table view loads as one", tbl != (UXTableView*)0);
    check("with its two columns", tbl != (UXTableView*)0 ? tbl.numberOfColumns() : (i32)0, (i32)2);
    check("and the widths given", tbl != (UXTableView*)0 ? (i32)tbl.columnWidth((i32)0) : (i32)0, (i32)120);
    UXOutlineView* ol = (UXOutlineView* ?)(Object*)loadedFor(ni, bt.root.childAt((i32)4));
    checkTrue("the outline view loads as one", ol != (UXOutlineView*)0);
    check("with its column", ol != (UXOutlineView*)0 ? ol.numberOfColumns() : (i32)0, (i32)1);
    UXCollectionView* cv = (UXCollectionView* ?)(Object*)loadedFor(ni, bt.root.childAt((i32)5));
    checkTrue("the collection view loads as one", cv != (UXCollectionView*)0);
    check("with its three items", cv != (UXCollectionView*)0 ? cv.count() : (i32)0, (i32)3);
    UXScrollView* scl = (UXScrollView* ?)(Object*)loadedFor(ni, bt.root.childAt((i32)6));
    checkTrue("the scroll view loads as one", scl != (UXScrollView*)0);
    check("with the dropped control in its document",
          scl != (UXScrollView*)0 ? (i32)scl.document().subviews.count() : (i32)0, (i32)1);
    UXSplitView* spl = (UXSplitView* ?)(Object*)loadedFor(ni, bt.root.childAt((i32)7));
    checkTrue("the split view loads as one", spl != (UXSplitView*)0);
    check("with the control in its second pane",
          spl != (UXSplitView*)0 ? (i32)spl.secondPane().subviews.count() : (i32)0, (i32)1);
    UXTabView* tabs = (UXTabView* ?)(Object*)loadedFor(ni, bt.root.childAt((i32)8));
    checkTrue("the tab view loads as one", tabs != (UXTabView*)0);
    check("with the control in its second tab",
          tabs != (UXTabView*)0 ? (i32)tabs.contentAt((i32)1).subviews.count() : (i32)0, (i32)1);
    UXNavigationView* nvl = (UXNavigationView* ?)(Object*)loadedFor(ni, bt.root.childAt((i32)9));
    checkTrue("the navigation view loads as one", nvl != (UXNavigationView*)0);
    check("with its two panes", nvl != (UXNavigationView*)0 ? nvl.count() : (i32)0, (i32)2);
    check("and the control in its second pane",
          nvl != (UXNavigationView*)0 ? (i32)nvl.paneAt((i32)1).subviews.count() : (i32)0, (i32)1);
    UXStack* skl = (UXStack* ?)(Object*)loadedFor(ni, bt.root.childAt((i32)10));
    checkTrue("the stack loads as one", skl != (UXStack*)0);
    check("with both controls arranged", skl != (UXStack*)0 ? skl.arrangedCount() : (i32)0, (i32)2);
    UXView* skl1 = skl != (UXStack*)0 && skl.arrangedCount() == (i32)2 ? skl.arrangedAt((i32)1) : (UXView*)0;
    checkTrue("in a row, the second growing to the end, as designed",
              skl1 != (UXView*)0 && (i32)skl1.frame().y == (i32)0 && (i32)skl1.frame().x + (i32)skl1.frame().w == (i32)skl.frame().w);
    checkTrue("the search field loads as one", (UXSearchField* ?)(Object*)loadedFor(ni, bt.root.childAt((i32)11)) != (UXSearchField*)0);
    UXStatusLine* sll = (UXStatusLine* ?)(Object*)loadedFor(ni, bt.root.childAt((i32)12));
    checkTrue("the status line loads as one", sll != (UXStatusLine*)0);
    UXDurationField* dfl = (UXDurationField* ?)(Object*)loadedFor(ni, bt.root.childAt((i32)13));
    checkTrue("the duration field loads as one, at 6 months", dfl != (UXDurationField*)0 && dfl.countValue() == (i32)6);
    checkTrue("the format bar loads as one", (UXFormatBar* ?)(Object*)loadedFor(ni, bt.root.childAt((i32)14)) != (UXFormatBar*)0);
    checkTrue("the rule editor loads as one", (UXRuleEditor* ?)(Object*)loadedFor(ni, bt.root.childAt((i32)15)) != (UXRuleEditor*)0);
    UXTimePicker* tpl = (UXTimePicker* ?)(Object*)loadedFor(ni, bt.root.childAt((i32)16));
    checkTrue("the time picker loads as one, at 14:05:30 with seconds", tpl != (UXTimePicker*)0 &&
              tpl.hour() == (i32)14 && tpl.minute() == (i32)5 && tpl.second() == (i32)30 && tpl.showsSeconds());
    checkTrue("a bad date is no date", UXRsc.dateFrom((u8*)"2026-13-01") == (UXDate*)0 && UXRsc.dateFrom((u8*)"soon") == (UXDate*)0);
    i32 tf[4];
    checkTrue("a good time parses", UXRsc.timeFrom((u8*)"12:34", &tf[0]) && tf[0] == (i32)12 && tf[1] == (i32)34 && tf[3] == (i32)0);
    checkTrue("with seconds parses and shows them", UXRsc.timeFrom((u8*)"23:59:58", &tf[0]) && tf[2] == (i32)58 && tf[3] == (i32)1);
    checkTrue("a bad time is no time", !UXRsc.timeFrom((u8*)"24:00", &tf[0]) && !UXRsc.timeFrom((u8*)"12:60", &tf[0]) &&
              !UXRsc.timeFrom((u8*)"12", &tf[0]) && !UXRsc.timeFrom((u8*)"soon", &tf[0]) && !UXRsc.timeFrom((u8*)0, &tf[0]));

    win.close();
    if (gFails == (i32)0)
        {
        Stdio.printf("PASS: the library's UXKit views are placed, set, saved and loaded\n");
        }
    else
        {
        Stdio.printf("FAIL: %d check(s)\n", (i16)gFails);
        }
    }
