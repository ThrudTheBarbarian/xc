// test_win32_swipe.xc — a table row's swipe actions on Windows, which has no swipe: a right click on a
// row of the native SysListView32 shows them as a context menu, the leading edge's first, and the one
// picked reaches the app with the row and its tag; a row with none shows no menu.
#import <Stdio.xc>
#import "UXWin32Driver.xc"
#import "UXWin32.h.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXTableView.xc"

pointer GetParent(pointer hwnd);
i32 GetDlgCtrlID(pointer hwnd);

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
bool streq(u8* a, u8* b)
    {
    i32 i = (i32)0;
    while (a[i] != (u8)0 && a[i] == b[i])
        {
        i = i + (i32)1;
        }
    return a[i] == b[i];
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
// A right click on row r at (10, 5) in the list, as the ListView reports it to its parent.
void rclick(pointer lv, i32 r)
    {
    u8 nm[64];
    for (i32 i = (i32)0; i < (i32)64; i = i + (i32)1)
        {
        nm[i] = (u8)0;
        }
    *((pointer*)&nm[0]) = lv;
    *((i64*)&nm[8]) = (i64)GetDlgCtrlID(lv);
    *((u32*)&nm[16]) = (u32)$FFFFFFFB; // NM_RCLICK
    *((i32*)&nm[24]) = r;
    *((i32*)&nm[44]) = (i32)10;
    *((i32*)&nm[48]) = (i32)5;
    SendMessageA(GetParent(lv), (u32)$004E, (pointer)(i64)GetDlgCtrlID(lv), (pointer)&nm[0]); // WM_NOTIFY
    }
class Delegate : Object<UXApplicationDelegate>
    {
    UXWin32Driver* drv;
    Src* src;
    Ctl* ctl;
    i32 applicationDidStart(UXApplication* app)
        {
        src = new Src();
        ctl = new Ctl();
        UXTableView* tv = new UXTableView();
        UXWindow* win = new UXWindow();
        win.open((u8*)"Inbox", UXGeom.make((i16)60, (i16)60, (i16)420, (i16)220), tv);
        app.addWindow(win);
        tv.addColumn((u8*)"", (i16)300);
        tv.setShowsHeader(false);
        tv.setDataSource(src);
        tv.setOnSwipeAction(&ctl.onSwipe);
        tv.reloadData();
        win.displayAll();
        pointer lv = FindWindowExA(drv.windowNative(win.handle), (pointer)0, (pointer) "SysListView32", (pointer)0);
        ck(lv != (pointer)0, "a native SysListView32");
        gW32MenuTestPick = (i32)3; // Delete: Read, -, Archive, Delete
        gW32MenuTestTitles[0] = (u8)0;
        rclick(lv, (i32)1);
        Stdio.printf("  (%s)\n", &gW32MenuTestTitles[0]);
        ck(streq(&gW32MenuTestTitles[0], (u8*)"Read|-|Archive|Delete"), "a right click on a row shows its actions, the leading edge's first");
        ck(gHits == (i32)1 && gRow == (i32)1 && gTag == (i32)2, "the one picked reaches the app with the row and its tag");
        gW32MenuTestPick = (i32)0;
        rclick(lv, (i32)0);
        ck(gHits == (i32)2 && gRow == (i32)0 && gTag == (i32)3, "...a leading one the same");
        gW32MenuTestTitles[0] = (u8)0;
        gW32MenuTestPick = (i32)0;
        rclick(lv, (i32)2);
        ck(gW32MenuTestTitles[0] == (u8)0 && gHits == (i32)2, "a row with none shows no menu");
        Stdio.printf(gFails == (i32)0 ? "PASS: swipe actions (Win32)\n" : "FAIL: %d check(s)\n", gFails);
        PostQuitMessage((i32)0);
        return (i32)0;
        }
    }
void main(void)
    {
    UXWin32Driver* d = new UXWin32Driver();
    gDriver = d;
    Delegate* del = new Delegate();
    del.drv = d;
    UXApplication* app = new UXApplication();
    app.setDelegate(del);
    app.run();
    }
