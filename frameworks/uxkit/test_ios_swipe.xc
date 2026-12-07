// test_ios_swipe.xc — swipe actions on the native UITableView: a row's trailing and leading actions are
// UIContextualActions from the edge inward, a destructive one at the edge taken by a full swipe; a tap on
// one tells the app the row and the tag; a row with none has none.
#import <Stdio.xc>
#import "UXIosDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXTableView.xc"

extern i32 ux_ios_test_table_swipe(i32 handle, i32 node, i32 row, i32 leading, u8* out, i32 cap);
extern void ux_ios_test_table_swipe_tap(i32 handle, i32 node, i32 row, i32 leading, i32 k);
extern void ux_ios_set_entry(pointer fn);
extern void ux_ios_shell_run(void);
extern void ux_ios_quit(i32 rc);
extern void ux_ios_test_watchdog(i32 ms, i32 rc);
extern void ux_ios_test_call_later(pointer fn, i32 ms);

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
    ux_ios_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }
void nativeChecks(void)
    {
    i32 h = gWin.handle;
    i32 n = (i32)gTv.index;
    u8 out[128];
    ck(ux_ios_test_table_swipe(h, n, (i32)0, (i32)0, &out[0], (i32)128) == (i32)2, "a row's trailing actions are UIContextualActions");
    Stdio.printf("  (%s)\n", &out[0]);
    ck(same(&out[0], (u8*)"!Delete*|Archive"), "...from the edge inward, Delete destructive and taken by a full swipe");
    ux_ios_test_table_swipe(h, n, (i32)0, (i32)1, &out[0], (i32)128);
    ck(same(&out[0], (u8*)"Read"), "the leading action");
    ck(ux_ios_test_table_swipe(h, n, (i32)2, (i32)0, &out[0], (i32)128) == (i32)0, "a row with none has none");
    ux_ios_test_table_swipe_tap(h, n, (i32)1, (i32)0, (i32)1);
    ck(gHits == (i32)1 && gRow == (i32)1 && gTag == (i32)1, "a tap on Archive tells the app the row and its tag");
    ux_ios_test_table_swipe_tap(h, n, (i32)0, (i32)1, (i32)0);
    ck(gHits == (i32)2 && gRow == (i32)0 && gTag == (i32)3, "a tap on Read, the same");
    Stdio.printf(gFails == (i32)0 ? "PASS: swipe actions (iOS)\n" : "FAIL: %d check(s)\n", gFails);
    ux_ios_test_call_later((pointer)&finish, (i32)300);
    }
void testBody(void)
    {
    ux_ios_test_watchdog((i32)30000, (i32)2);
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
    ux_ios_test_call_later((pointer)&nativeChecks, (i32)800);
    }
void main(void)
    {
    gDriver = new UXIosDriver();
    ux_ios_set_entry((pointer)&testBody);
    ux_ios_shell_run();
    }
