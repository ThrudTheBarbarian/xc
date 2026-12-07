// test_android_refresh.xc — pull to refresh on the native ListView: a table with setOnRefresh takes the
// gesture, a pull (touches down the list from its top) calls the app and the table is refreshing,
// endRefreshing stops the spinner, beginRefreshing starts it without calling the app, and a table with
// no refresh has no control.
#import <Stdio.xc>
#import "UXAndroidDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXTableView.xc"

extern i32 ux_and_test_table_refresh_state(i32 handle, i32 node);
extern void ux_and_test_table_pull(i32 handle, i32 node);
extern void ux_and_set_entry(pointer fn);
extern void ux_and_shell_run(void);
extern void ux_and_quit(i32 rc);
extern void ux_and_test_watchdog(i32 ms, i32 rc);
extern void ux_and_test_call_later(pointer fn, i32 ms);

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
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
UXWindow* gWin;
UXTableView* gTv;
UXTableView* gPlain;
Src* gSrc;
Ctl* gCtl;

void finish(void)
    {
    ux_and_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }
void stopped(void)
    {
    i32 h = gWin.handle;
    ck(ux_and_test_table_refresh_state(h, (i32)gTv.index) == (i32)1 && !gTv.isRefreshing(), "endRefreshing stops the spinner");
    gTv.beginRefreshing();
    ck(ux_and_test_table_refresh_state(h, (i32)gTv.index) == (i32)2 && gRefreshes == (i32)1,
       "beginRefreshing spins it without calling the app");
    gTv.endRefreshing();
    Stdio.printf(gFails == (i32)0 ? "PASS: pull to refresh (Android)\n" : "FAIL: %d check(s)\n", gFails);
    ux_and_test_call_later((pointer)&finish, (i32)300);
    }
void nativeChecks(void)
    {
    i32 h = gWin.handle;
    ck(ux_and_test_table_refresh_state(h, (i32)gTv.index) == (i32)1, "a table with setOnRefresh takes the gesture");
    ck(ux_and_test_table_refresh_state(h, (i32)gPlain.index) == (i32)-1, "a table without does not");
    ux_and_test_table_pull(h, (i32)gTv.index);
    ck(gRefreshes == (i32)1 && gTv.isRefreshing(), "a pull calls the app, and the table is refreshing");
    ux_and_test_table_pull(h, (i32)gTv.index);
    ck(gRefreshes == (i32)1, "a second pull while refreshing is not another");
    gTv.endRefreshing();
    ux_and_test_call_later((pointer)&stopped, (i32)800);
    }
void testBody(void)
    {
    ux_and_test_watchdog((i32)30000, (i32)2);
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.running = true;
    gApp = app;
    gSrc = new Src();
    gCtl = new Ctl();
    UXView* content = new UXView();
    gWin = new UXWindow();
    gWin.open((u8*)"Inbox", UXGeom.make((i16)0, (i16)0, (i16)sw, (i16)sh), content);
    app.addWindow(gWin);
    gTv = new UXTableView();
    content.addSubview(gTv, UXGeom.make((i16)0, (i16)60, (i16)sw, (i16)300));
    gTv.addColumn((u8*)"", (i16)200);
    gTv.setShowsHeader(false);
    gTv.setDataSource(gSrc);
    gTv.setOnRefresh(&gCtl.onRefresh);
    gPlain = new UXTableView();
    content.addSubview(gPlain, UXGeom.make((i16)0, (i16)380, (i16)sw, (i16)200));
    gPlain.addColumn((u8*)"", (i16)200);
    gPlain.setShowsHeader(false);
    gPlain.setDataSource(gSrc);
    gTv.reloadData();
    gPlain.reloadData();
    gWin.tree.finalise();
    gWin.displayAll();
    ux_and_test_call_later((pointer)&nativeChecks, (i32)1500);
    }
void main(void)
    {
    gDriver = new UXAndroidDriver();
    ux_and_set_entry((pointer)&testBody);
    ux_and_shell_run();
    }
