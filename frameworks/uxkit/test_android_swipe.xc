// test_android_swipe.xc — swipe actions on the native ListView: a row dragged left shows its trailing
// actions as buttons in a popup, left to right, dragged right its leading one; a tap on one tells the app
// the row and the tag; a row with none shows none.
#import <Stdio.xc>
#import "UXAndroidDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXTableView.xc"

extern void ux_and_test_table_swipe(i32 handle, i32 node, i32 row, i32 dir);
extern i32 ux_and_test_table_swipe_showing(i32 handle, i32 node, u8* out, i32 cap);
extern void ux_and_test_table_swipe_tap(i32 handle, i32 node, i32 k);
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
bool same(u8* a, u8* b)
    {
    i32 i = (i32)0;
    while (a[i] != (u8)0 && a[i] == b[i])
        {
        i = i + (i32)1;
        }
    return a[i] == b[i];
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
UXWindow* gWin;
UXTableView* gTv;
Src* gSrc;
Ctl* gCtl;

void finish(void)
    {
    ux_and_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }
void afterRight(void)
    {
    i32 h = gWin.handle;
    i32 n = (i32)gTv.index;
    u8 out[128];
    ux_and_test_table_swipe_showing(h, n, &out[0], (i32)128);
    ck(same(&out[0], (u8*)"Read"), "a drag right shows the leading action");
    ux_and_test_table_swipe_tap(h, n, (i32)0);
    ck(gHits == (i32)2 && gRow == (i32)0 && gTag == (i32)3, "a tap on Read, the same");
    ux_and_test_table_swipe(h, n, (i32)2, (i32)-1);
    ck(ux_and_test_table_swipe_showing(h, n, &out[0], (i32)128) == (i32)0, "a row with none shows none");
    Stdio.printf(gFails == (i32)0 ? "PASS: swipe actions (Android)\n" : "FAIL: %d check(s)\n", gFails);
    ux_and_test_call_later((pointer)&finish, (i32)300);
    }
void afterLeft(void)
    {
    i32 h = gWin.handle;
    i32 n = (i32)gTv.index;
    u8 out[128];
    ck(ux_and_test_table_swipe_showing(h, n, &out[0], (i32)128) != (i32)0, "a drag left on a row shows its trailing actions");
    Stdio.printf("  (%s)\n", &out[0]);
    ck(same(&out[0], (u8*)"Archive|Delete"), "...left to right");
    ux_and_test_table_swipe_tap(h, n, (i32)0);
    ck(gHits == (i32)1 && gRow == (i32)1 && gTag == (i32)1, "a tap on Archive tells the app the row and its tag");
    ck(ux_and_test_table_swipe_showing(h, n, &out[0], (i32)128) == (i32)0, "...and the buttons go");
    ux_and_test_table_swipe(h, n, (i32)0, (i32)1);
    ux_and_test_call_later((pointer)&afterRight, (i32)500);
    }
void nativeChecks(void)
    {
    ux_and_test_table_swipe(gWin.handle, (i32)gTv.index, (i32)1, (i32)-1);
    ux_and_test_call_later((pointer)&afterLeft, (i32)500);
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
    gTv.setOnSwipeAction(&gCtl.onSwipe);
    gTv.reloadData();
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
