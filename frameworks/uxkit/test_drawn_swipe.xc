// test_drawn_swipe.xc — swipe actions on a table the toolkit draws (the web, GEM): a row dragged left
// past 40 px shows its trailing actions over its end, dragged right its leading ones; a press on one
// tells the app the row and the action's tag; a short drag, a row with none, and a press elsewhere do
// not show them or take them away.  The drag is scripted.
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXTableView.xc"
#import "UXGeometry.xc"

// AppKit, but with the pointer's path scripted: each step a point, then the release.
class ScriptedDriver : UXAppKitDriver
    {
    i32 xs[8];
    i32 ys[8];
    i32 n;
    i32 at;
    bool dragTrackingIsModal(void)
        {
        return true;
        }
    i32 trackDragStep(i32* x, i32* y)
        {
        if (at >= n)
            {
            return (i32)0;
            }
        x[0] = xs[at];
        y[0] = ys[at];
        at = at + (i32)1;
        return (i32)1;
        }
    void script2(i32 x0, i32 y0, i32 x1, i32 y1)
        {
        xs[0] = x0; ys[0] = y0; xs[1] = x1; ys[1] = y1;
        n = (i32)2;
        at = (i32)0;
        }
    }

i32 gFails = 0;
void ck(bool ok, u8* what, i32 v)
    {
    Stdio.printf("  %s %s (%d)\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what, v);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
class Src : Object<UXTableDataSource>
    {
    i32 numberOfRows(UXTableView* t) { return (i32)3; }
    u8* valueForCell(UXTableView* t, i32 row, i32 col) { return (u8*)"Mail"; }
    Array<UXSwipeAction>* swipeActionsForRow(UXTableView* t, i32 row, bool leading)
        {
        Array<UXSwipeAction>* a = new Array();
        if (row == (i32)2)
            {
            return a; // the last row has none
            }
        if (leading)
            {
            a.add(UXSwipeAction.make((u8*)"Read", (i32)$007AFF, (i32)3));
            return a;
            }
        a.add(UXSwipeAction.make((u8*)"Archive", (i32)$A259FF, (i32)1));
        a.add(UXSwipeAction.destructiveAction((u8*)"Delete", (i32)2));
        return a;
        }
    }
i32 gRow;
i32 gTag;
i32 gHits;
class Ctl : Object
    {
    void onSwipe(UXTableView* t, i32 row, i32 tag)
        {
        gRow = row;
        gTag = tag;
        gHits = gHits + (i32)1;
        }
    }
Ctl* gCtl;
Src* gSrc;
void pressStrip(UXTableView* table, i32 k)
    {
    UXRect a = table.swipeStrip.absoluteFrame();
    UXEvent* e = new UXEvent();
    e.x = (i16)((i32)a.x + k * (i32)UX_SWIPE_W + (i32)10);
    e.y = (i16)((i32)a.y + (i32)5);
    table.swipeStrip.mouseDown(e);
    }

void main(void)
    {
    ux_ak_set_capture((i32)1);
    ScriptedDriver* d = new ScriptedDriver();
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    d.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    gApp = app;
    gCtl = new Ctl();
    gSrc = new Src();
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Drawn", UXGeom.make((i16)0, (i16)0, (i16)300, (i16)200), content);
    app.addWindow(win);
    UXTableView* table = new UXTableView();
    table.addColumn((u8*)"Subject", (i16)200);
    table.setDataSource(gSrc);
    table.setOnSwipeAction(&gCtl.onSwipe);
    content.addSubview(table, UXGeom.make((i16)10, (i16)10, (i16)260, (i16)160));
    win.tree.finalise();
    table.reloadData();
    win.displayAll();
    UXTableRow* r1 = (UXTableRow* ?)table.rows.get((u16)1);
    UXRect ra = r1.absoluteFrame();
    i32 cy = (i32)ra.y + (i32)ra.h / (i32)2;
    UXEvent* e = new UXEvent();
    e.x = (i16)200;
    e.y = (i16)cy;
    d.script2((i32)200, cy, (i32)180, cy);
    r1.mouseDown(e);
    ck(!table.swipeActionsShown(), "a short sideways drag shows nothing", (i32)0);
    d.script2((i32)200, cy, (i32)120, cy);
    r1.mouseDown(e);
    ck(table.swipeActionsShown() && table.swipeStrip.row == (i32)1 && !table.swipeStrip.leading, "a drag left shows the row's trailing actions",
       (i32)0);
    UXRect sa = table.swipeStrip.absoluteFrame();
    ck((i32)sa.x + (i32)sa.w == (i32)ra.x + (i32)ra.w && (i32)sa.w == (i32)2 * (i32)UX_SWIPE_W, "...two buttons over the row's end",
       (i32)sa.w);
    pressStrip(table, (i32)1);
    ck(gHits == (i32)1 && gRow == (i32)1 && gTag == (i32)2, "a press on Delete tells the app the row and its tag", gTag);
    ck(!table.swipeActionsShown(), "...and puts the buttons away", (i32)0);
    d.script2((i32)60, cy, (i32)150, cy);
    r1.mouseDown(e);
    ck(table.swipeActionsShown() && table.swipeStrip.leading && (i32)table.swipeStrip.absoluteFrame().x == (i32)ra.x,
       "a drag right shows the leading actions, at the row's start", (i32)0);
    d.script2((i32)100, cy, (i32)100, cy);
    r1.mouseDown(e);
    ck(!table.swipeActionsShown() && gHits == (i32)1, "a press elsewhere puts them away, choosing nothing", gHits);
    UXTableRow* r2 = (UXTableRow* ?)table.rows.get((u16)2);
    UXRect rb = r2.absoluteFrame();
    i32 cy2 = (i32)rb.y + (i32)rb.h / (i32)2;
    d.script2((i32)200, cy2, (i32)100, cy2);
    e.y = (i16)cy2;
    r2.mouseDown(e);
    ck(!table.swipeActionsShown(), "a row with no actions shows none", (i32)0);
    Stdio.printf(gFails == (i32)0 ? "PASS: swipe actions on a drawn table\n" : "FAIL: %d check(s)\n", gFails);
    }
