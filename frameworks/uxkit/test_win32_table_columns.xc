// test_win32_table_columns.xc — a one-column table sized to its view, run_win32_table_columns.sh under
// Wine: its column fills the list's client width, so there is no horizontal scroll bar, and reloading it
// (a mailbox's rows changing) keeps one column, not one more per reload.
#import <Stdio.xc>
#import "UXWin32Driver.xc"
#import "UXWin32.h.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXTableView.xc"
#import "UXGeometry.xc"
pointer GetDlgItem(pointer hwnd, i32 id);
i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
class Source : Object<UXTableDataSource>
    {
    i32 rows;
    i32 numberOfRows(UXTableView* t)
        {
        return rows;
        }
    u8* valueForCell(UXTableView* t, i32 row, i32 col)
        {
        return (u8*)"Alice, The quarterly report";
        }
    }
Source* gSrc;
i32 columns(pointer lv)
    {
    pointer hd = SendMessageA(lv, (u32)$101F, (pointer)0, (pointer)0); // LVM_GETHEADER
    return (i32)(i64)SendMessageA(hd, (u32)$1200, (pointer)0, (pointer)0); // HDM_GETITEMCOUNT
    }
bool hscroll(pointer lv)
    {
    return ((u32)(i64)GetWindowLongPtrA(lv, (i32)-16) & (u32)WS_HSCROLL) != (u32)0; // GWL_STYLE
    }
class Controller : Object<UXApplicationDelegate>
    {
    UXWin32Driver* drv;
    i32 applicationDidStart(UXApplication* app)
        {
        UXWindow* win = new UXWindow();
        UXView* content = new UXView();
        win.open((u8*)"Mailbox", UXGeom.make((i16)80, (i16)80, (i16)420, (i16)300), content);
        UXTableView* list = new UXTableView();
        list.addColumn((u8*)"", (i16)300);
        list.setShowsHeader(false);
        gSrc = new Source();
        gSrc.rows = (i32)3;
        list.setDataSource(gSrc);
        content.addSubview(list, UXGeom.make((i16)10, (i16)10, (i16)300, (i16)200));
        app.addWindow(win);
        win.displayAll();
        pointer lv = GetDlgItem(drv.windowNative(win.handle), (i32)W32_CTRL_ID_BASE + (i32)list.index);
        Stdio.printf("  (3 rows: %d column(s), hscroll %d)\n", columns(lv), hscroll(lv) ? 1 : 0);
        ck(lv != (pointer)0 && columns(lv) == (i32)1 && !hscroll(lv), "a column sized to its view fills the list, with no horizontal scroll bar");
        // more rows than fit (a vertical scroll bar takes width), reloaded twice
        gSrc.rows = (i32)40;
        list.reloadData();
        win.displayAll();
        list.reloadData();
        win.displayAll();
        Stdio.printf("  (40 rows, reloaded twice: %d column(s), hscroll %d)\n", columns(lv), hscroll(lv) ? 1 : 0);
        ck(columns(lv) == (i32)1, "reloading keeps one column, not one more each time");
        ck(!hscroll(lv), "...and with a vertical scroll bar, still no horizontal one");
        Stdio.printf(gFails == (i32)0 ? "PASS: table columns fit (Win32)\n" : "FAIL: %d check(s)\n", gFails);
        PostQuitMessage((i32)0);
        return (i32)0;
        }
    }
void main(void)
    {
    UXWin32Driver* d = new UXWin32Driver();
    gDriver = d;
    UXApplication* app = new UXApplication();
    Controller* c = new Controller();
    c.drv = d;
    app.setDelegate(c);
    app.run();
    }
