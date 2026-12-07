// test_drawn_refresh.xc — pull to refresh on a table the toolkit draws (the web, GEM): a drag down from
// the top of the rows past 60 px calls the app and shows the refresh strip until endRefreshing; a short
// drag, a table with no refresh, and a drag while refreshing do not.  The drag is scripted.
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
    }
i32 gRefreshes;
class Ctl : Object
    {
    void onRefresh(UXTableView* t)
        {
        gRefreshes = gRefreshes + (i32)1;
        }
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
    Ctl* c = new Ctl();
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Drawn", UXGeom.make((i16)0, (i16)0, (i16)300, (i16)200), content);
    app.addWindow(win);
    UXTableView* table = new UXTableView();
    table.addColumn((u8*)"Subject", (i16)200);
    Src* src = new Src(); // the table holds its source weakly
    table.setDataSource(src);
    content.addSubview(table, UXGeom.make((i16)10, (i16)10, (i16)260, (i16)160));
    win.tree.finalise();
    table.reloadData();
    win.displayAll();
    UXEvent* e = new UXEvent();
    e.x = (i16)40;
    e.y = (i16)40;
    UXTableRow* top = (UXTableRow* ?)table.rows.get((u16)0);
    d.script2((i32)40, (i32)40, (i32)40, (i32)140);
    top.mouseDown(e);
    ck(gRefreshes == (i32)0 && !table.isRefreshing(), "a table with no refresh only selects", gRefreshes);
    table.setOnRefresh(&c.onRefresh);
    d.script2((i32)40, (i32)40, (i32)40, (i32)70);
    top.mouseDown(e);
    ck(gRefreshes == (i32)0, "a short pull does not refresh", gRefreshes);
    d.script2((i32)40, (i32)40, (i32)40, (i32)140);
    top.mouseDown(e);
    ck(gRefreshes == (i32)1 && table.isRefreshing(), "a pull past 60 px refreshes", gRefreshes);
    ck(table.refreshStrip != (UXRefreshStrip*)0 && !table.refreshStrip.isHidden(), "...and shows the strip", (i32)0);
    d.script2((i32)40, (i32)40, (i32)40, (i32)140);
    top.mouseDown(e);
    ck(gRefreshes == (i32)1, "a pull while refreshing is not another", gRefreshes);
    table.endRefreshing();
    ck(!table.isRefreshing() && table.refreshStrip.isHidden(), "endRefreshing hides the strip", (i32)0);
    d.script2((i32)40, (i32)40, (i32)40, (i32)140);
    top.mouseDown(e);
    ck(gRefreshes == (i32)2, "and the next pull refreshes again", gRefreshes);
    Stdio.printf(gFails == (i32)0 ? "PASS: pull to refresh on a drawn table\n" : "FAIL: %d check(s)\n", gFails);
    }
