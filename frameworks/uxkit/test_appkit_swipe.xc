// test_appkit_swipe.xc — swipe actions on the native NSTableView: the table's delegate gives AppKit a
// row's trailing and leading actions as NSTableViewRowActions, from the edge inward, Delete destructive;
// a click on one tells the app the row and the tag; a row with none has none.
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXTableView.xc"

void ux_ak_set_capture(i32 on);
i32 ux_ak_test_table_swipe(i32 handle, i32 node, i32 row, i32 leading, u8* out, i32 cap);
void ux_ak_test_table_swipe_click(i32 handle, i32 node, i32 row, i32 leading, i32 k);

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
void main(void)
    {
    ux_ak_set_capture((i32)1);
    UXAppKitDriver* d = new UXAppKitDriver();
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    d.boot(&sw, &sh);
    gSrc = new Src();
    gCtl = new Ctl();
    UXTableView* tv = new UXTableView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Inbox", UXGeom.make((i16)40, (i16)40, (i16)420, (i16)200), tv);
    tv.addColumn((u8*)"", (i16)300);
    tv.setShowsHeader(false);
    tv.setDataSource(gSrc);
    tv.setOnSwipeAction(&gCtl.onSwipe);
    tv.reloadData();
    win.displayAll();
    i32 h = win.handle;
    i32 n = (i32)tv.index;
    u8 out[128];
    ck(ux_ak_test_table_swipe(h, n, (i32)0, (i32)0, &out[0], (i32)128) == (i32)2, "a row's trailing actions are NSTableViewRowActions");
    Stdio.printf("  (%s)\n", &out[0]);
    ck(UXIcon.same(&out[0], (u8*)"!Delete|Archive"), "...from the edge inward, Delete destructive");
    ux_ak_test_table_swipe(h, n, (i32)0, (i32)1, &out[0], (i32)128);
    ck(UXIcon.same(&out[0], (u8*)"Read"), "the leading action");
    ck(ux_ak_test_table_swipe(h, n, (i32)2, (i32)0, &out[0], (i32)128) == (i32)0, "a row with none has none");
    ux_ak_test_table_swipe_click(h, n, (i32)1, (i32)0, (i32)1);
    ck(gHits == (i32)1 && gRow == (i32)1 && gTag == (i32)1, "a click on Archive tells the app the row and its tag");
    ux_ak_test_table_swipe_click(h, n, (i32)0, (i32)0, (i32)0);
    ck(gHits == (i32)2 && gRow == (i32)0 && gTag == (i32)2, "a click on Delete, the same");
    Stdio.printf(gFails == (i32)0 ? "PASS: swipe actions (AppKit)\n" : "FAIL: %d check(s)\n", gFails);
    }
