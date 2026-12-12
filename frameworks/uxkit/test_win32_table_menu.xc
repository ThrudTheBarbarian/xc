// test_win32_table_menu.xc — a row's context menu on Windows: a right click on a row of the native
// SysListView32 shows the data source's menuForRow (the row selected first unless it is in the
// selection), and the item picked fires; a row with none shows none; Shift-F10 and the Apps key
// (WM_CONTEXTMENU at -1, -1) show the selected row's; a right click on an item of the native
// SysTreeView32 shows the outline's menuForItem for it.
#import <Stdio.xc>
#import "UXWin32Driver.xc"
#import "UXWin32.h.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXTableView.xc"
#import "UXOutlineView.xc"

pointer GetParent(pointer hwnd);
i32 GetDlgCtrlID(pointer hwnd);
i32 SetCursorPos(i32 x, i32 y);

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
    if (a == (u8*)0)
        {
        return false;
        }
    i32 i = (i32)0;
    while (a[i] != (u8)0 && a[i] == b[i])
        {
        i = i + (i32)1;
        }
    return a[i] == b[i];
    }
u8* gDid;
i32 gDidRow;
class Ctl : Object
    {
    UXTableView* table;
    void onNever(UXMenuItem* it)
        {
        gDid = (u8*)"never";
        gDidRow = table.lastMenuRow;
        }
    void onMute(UXMenuItem* it)
        {
        gDid = (u8*)"mute";
        gDidRow = table.lastMenuRow;
        }
    }
Ctl* gCtl;
class Src : Object<UXTableDataSource>
    {
    i32 numberOfRows(UXTableView* t) { return (i32)3; }
    u8* valueForCell(UXTableView* t, i32 row, i32 col) { return (u8*)"Mail"; }
    UXMenu* menuForRow(UXTableView* t, i32 row)
        {
        if (row == (i32)2)
            {
            return (UXMenu*)0; // the last row has none
            }
        UXMenu* m = new UXMenu();
        m.addItem((u8*)"Never legacy", &gCtl.onNever);
        m.addSeparator();
        m.addItem((u8*)"Mute", &gCtl.onMute);
        return m;
        }
    }
class Folder : Object
    {
    u8* name;
    }
Folder* gAccount;
Folder* gInbox;
Folder* gSent;
Folder* gMenuItem;
class Tree : Object<UXOutlineDataSource>
    {
    i32 numberOfChildren(UXOutlineView* o, Object* item) { return item == (Object*)0 ? (i32)1 : (item == (Object*)gAccount ? (i32)2 : (i32)0); }
    Object* childOfItem(UXOutlineView* o, Object* item, i32 i)
        {
        if (item == (Object*)0)
            {
            return (Object*)gAccount;
            }
        return i == (i32)0 ? (Object*)gInbox : (Object*)gSent;
        }
    bool isExpandable(UXOutlineView* o, Object* item) { return item == (Object*)gAccount; }
    u8* valueForItem(UXOutlineView* o, Object* item, i32 col) { return ((Folder* ?)item).name; }
    UXMenu* menuForItem(UXOutlineView* o, Object* item)
        {
        gMenuItem = (Folder* ?)item;
        UXMenu* m = new UXMenu();
        m.addItem((u8*)"Never legacy", &gCtl.onNever);
        return m;
        }
    }
// a table holds its data source weakly: these keep them alive
Src* gSrc;
Tree* gTree;
Folder* folder(u8* n)
    {
    Folder* f = new Folder();
    f.name = n;
    return f;
    }
// A right click on row r at (10, 5) in the list, as the ListView reports it to its parent; the result.
pointer rclick(pointer lv, i32 r)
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
    return SendMessageA(GetParent(lv), (u32)$004E, (pointer)(i64)GetDlgCtrlID(lv), (pointer)&nm[0]); // WM_NOTIFY
    }
// Shift-F10 or the Apps key on control c: WM_CONTEXTMENU at -1, -1, as the control's default handling
// passes it to its parent.
void keyMenu(pointer c)
    {
    SendMessageA(GetParent(c), (u32)$007B, c, (pointer)(i64)-1);
    }
class Delegate : Object<UXApplicationDelegate>
    {
    UXWin32Driver* drv;
    i32 applicationDidStart(UXApplication* app)
        {
        gCtl = new Ctl();
        gSrc = new Src();
        gTree = new Tree();
        UXTableView* tv = new UXTableView();
        gCtl.table = tv;
        UXWindow* win = new UXWindow();
        win.open((u8*)"Inbox", UXGeom.make((i16)60, (i16)60, (i16)420, (i16)220), tv);
        app.addWindow(win);
        tv.addColumn((u8*)"", (i16)300);
        tv.setShowsHeader(false);
        tv.setAllowsMultipleSelection(true);
        tv.setDataSource(gSrc);
        tv.reloadData();
        win.displayAll();
        pointer lv = FindWindowExA(drv.windowNative(win.handle), (pointer)0, (pointer) "SysListView32", (pointer)0);
        ck(lv != (pointer)0, "a native SysListView32");

        gW32MenuTestPick = (i32)2;
        gW32MenuTestTitles[0] = (u8)0;
        gDid = (u8*)0;
        pointer r1 = rclick(lv, (i32)1);
        Stdio.printf("  (%s)\n", &gW32MenuTestTitles[0]);
        ck(streq(&gW32MenuTestTitles[0], (u8*)"Never legacy|-|Mute"), "a right click on a row shows its menu (menuForRow)");
        ck(r1 != (pointer)0, "...and tells the list it was handled (no WM_CONTEXTMENU after it)");
        ck(tv.isRowSelected((i32)1) && tv.selectedCount() == (i32)1, "...the row selected first");
        ck(streq(gDid, (u8*)"mute") && gDidRow == (i32)1, "...the item picked fires, for that row");

        tv.selectRow((i32)0);
        tv.toggleRow((i32)1);
        gW32MenuTestPick = (i32)0;
        gDid = (u8*)0;
        rclick(lv, (i32)0);
        ck(tv.isRowSelected((i32)0) && tv.isRowSelected((i32)1) && streq(gDid, (u8*)"never"), "a row in the selection keeps the selection");

        gW32MenuTestTitles[0] = (u8)0;
        gW32MenuTestPick = (i32)0;
        ck(rclick(lv, (i32)2) == (pointer)0 && gW32MenuTestTitles[0] == (u8)0, "a row with none shows no menu");

        tv.selectRow((i32)1);
        gW32MenuTestPick = (i32)2;
        gDid = (u8*)0;
        keyMenu(lv);
        ck(streq(gDid, (u8*)"mute") && gDidRow == (i32)1, "Shift-F10 / the Apps key (WM_CONTEXTMENU at -1, -1): the selected row's menu");

        // an outline on a native tree
        gAccount = folder((u8*)"Account");
        gInbox = folder((u8*)"Inbox");
        gSent = folder((u8*)"Sent");
        // the tree is filled when it is made: its source and the open account set before its window opens
        UXOutlineView* ov = new UXOutlineView();
        ov.addColumn((u8*)"", (i16)200);
        ov.setOutlineSource(gTree);
        ov.setExpanded((Object*)gAccount, true);
        UXWindow* w2 = new UXWindow();
        w2.open((u8*)"Folders", UXGeom.make((i16)500, (i16)60, (i16)240, (i16)220), ov);
        app.addWindow(w2);
        ov.reloadData();
        w2.displayAll();
        pointer tr = FindWindowExA(drv.windowNative(w2.handle), (pointer)0, (pointer) "SysTreeView32", (pointer)0);
        ck(tr != (pointer)0, "a native SysTreeView32");
        // the pointer over the third item (Sent), as a right click leaves it
        i32 ih = (i32)(i64)SendMessageA(tr, (u32)$111C, (pointer)0, (pointer)0); // TVM_GETITEMHEIGHT
        POINT p;
        p.x = (i32)30;
        p.y = ih * (i32)2 + ih / (i32)2;
        ClientToScreen(tr, (pointer)&p);
        SetCursorPos(p.x, p.y);
        u8 nm[32];
        for (i32 i = (i32)0; i < (i32)32; i = i + (i32)1)
            {
            nm[i] = (u8)0;
            }
        *((pointer*)&nm[0]) = tr;
        *((i64*)&nm[8]) = (i64)GetDlgCtrlID(tr);
        *((u32*)&nm[16]) = (u32)$FFFFFFFB; // NM_RCLICK
        gW32MenuTestPick = (i32)0;
        gDid = (u8*)0;
        gMenuItem = (Folder*)0;
        SendMessageA(GetParent(tr), (u32)$004E, (pointer)(i64)GetDlgCtrlID(tr), (pointer)&nm[0]);
        ck(gMenuItem == gSent && streq(gDid, (u8*)"never") && ov.isRowSelected((i32)2),
           "a right click on a tree item: the outline's menuForItem for it, the item selected");
        ov.selectRow((i32)1);
        gW32MenuTestPick = (i32)0;
        gMenuItem = (Folder*)0;
        keyMenu(tr);
        ck(gMenuItem == gInbox, "...and the selected item's from the keyboard");
        Stdio.printf(gFails == (i32)0 ? "PASS: table and outline context menus (Win32)\n" : "FAIL: %d check(s)\n", gFails);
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
