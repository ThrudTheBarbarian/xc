// test_win32_table_keys.xc — keys at the native SysListView32 and SysTreeView32 reach the toolkit first
// (the delegate's tableKey, an outline source's outlineKey, then a subclass's keyDown), through the message
// loop as real keys arrive; a key nobody takes goes on to the control (incremental search, the arrows).
// And scrollRowToVisible on the native list.
#import <Stdio.xc>
#import "UXWin32Driver.xc"
#import "UXWin32.h.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXTableView.xc"
#import "UXOutlineView.xc"

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
i32 gKey;      // the last key the app's hook saw
i32 gTaken;    // keys the app's hook took
i32 gSubKeys;  // keys the subclass's keyDown took
i32 gMenuFired;
// the app's hook takes J, K, E, # and Delete/Backspace; declines everything else
bool takes(i32 k)
    {
    return k == (i32)106 || k == (i32)107 || k == (i32)101 || k == (i32)35 || k == (i32)$537F || k == (i32)$0E08;
    }
class Ctl : Object<UXTableDelegate>
    {
    bool tableKey(UXTableView* t, UXEvent* e)
        {
        gKey = (i32)e.key;
        if (takes((i32)e.key))
            {
            gTaken = gTaken + (i32)1;
            return true;
            }
        return false;
        }
    void onMenu(UXMenuItem* it)
        {
        gMenuFired = gMenuFired + (i32)1;
        }
    }
Ctl* gCtl;
// a subclass that takes X in its own keyDown
class KeyTable : UXTableView
    {
    void keyDown(UXEvent* e)
        {
        if (e.key == (u16)120)
            {
            gSubKeys = gSubKeys + (i32)1;
            return;
            }
        super.keyDown(e);
        }
    }
class Src : Object<UXTableDataSource>
    {
    i32 numberOfRows(UXTableView* t) { return (i32)100; }
    u8* valueForCell(UXTableView* t, i32 row, i32 col) { return row == (i32)60 ? (u8*)"Zebra" : (u8*)"Mail"; }
    UXMenu* menuForRow(UXTableView* t, i32 row)
        {
        UXMenu* m = new UXMenu();
        m.addItem((u8*)"Archive", &gCtl.onMenu);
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
i32 gOutlineKey;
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
    bool outlineKey(UXOutlineView* o, UXEvent* e)
        {
        if (e.key == (u16)106)
            {
            gOutlineKey = gOutlineKey + (i32)1;
            return true;
            }
        return false;
        }
    }
Src* gSrc;
Tree* gTree;
Folder* folder(u8* n)
    {
    Folder* f = new Folder();
    f.name = n;
    return f;
    }
UXWin32Driver* gDrv;
// pump the queue the way the run loop does
void pump()
    {
    MSG pm;
    for (i32 k = (i32)0; k < (i32)200 && PeekMessageA((pointer)&pm, (pointer)0, (u32)0, (u32)0, (u32)0) != (i32)0; k = k + (i32)1)
        {
        UXEvent* e = new UXEvent();
        gDrv.nextEvent((i32)0, e);
        }
    }
// a key with no character (arrows, Delete, Backspace, F10): WM_KEYDOWN and WM_KEYUP
void vkey(pointer hwnd, u32 vk)
    {
    PostMessageA(hwnd, (u32)WM_KEYDOWN, (pointer)(i64)vk, (pointer)0);
    PostMessageA(hwnd, (u32)$0101, (pointer)(i64)vk, (pointer)0);
    pump();
    }
// a typed character, as TranslateMessage makes it from its key: WM_CHAR
void typed(pointer hwnd, u32 c)
    {
    PostMessageA(hwnd, (u32)WM_CHAR, (pointer)(i64)c, (pointer)0);
    pump();
    }
// the row the list has focused (its keyboard position), as a click on it leaves it: focus and selection
void focusRow(pointer lv, i32 r)
    {
    SetFocus(lv);
    LVITEM it;
    it.mask = (u32)$8; // LVIF_STATE
    it.iItem = r;
    it.iSubItem = (i32)0;
    it.pszText = (pointer)0;
    it.cchTextMax = (i32)0;
    it.iImage = (i32)0;
    it.lParam = (pointer)0;
    it.iIndent = (i32)0;
    it.stateMask = (u32)$3; // LVIS_FOCUSED | LVIS_SELECTED
    it.state = (u32)$3;
    SendMessageA(lv, (u32)LVM_SETITEMSTATE, (pointer)(i64)r, (pointer)&it);
    }
i32 listFocused(pointer lv)
    {
    return (i32)(i64)SendMessageA(lv, (u32)$100C, (pointer)(i64)-1, (pointer)1); // LVNI_FOCUSED
    }
i32 listSelected(pointer lv)
    {
    return (i32)(i64)SendMessageA(lv, (u32)$100C, (pointer)(i64)-1, (pointer)2); // LVM_GETNEXTITEM, LVNI_SELECTED
    }
class Delegate : Object<UXApplicationDelegate>
    {
    UXWin32Driver* drv;
    i32 applicationDidStart(UXApplication* app)
        {
        gCtl = new Ctl();
        gSrc = new Src();
        gTree = new Tree();
        KeyTable* tv = new KeyTable();
        UXWindow* win = new UXWindow();
        win.open((u8*)"Inbox", UXGeom.make((i16)60, (i16)60, (i16)420, (i16)220), tv);
        app.addWindow(win);
        tv.addColumn((u8*)"", (i16)300);
        tv.setShowsHeader(false);
        tv.setDataSource(gSrc);
        tv.setDelegate(gCtl);
        tv.reloadData();
        win.displayAll();
        pointer lv = FindWindowExA(drv.windowNative(win.handle), (pointer)0, (pointer) "SysListView32", (pointer)0);
        ck(lv != (pointer)0, "a native SysListView32");
        tv.selectRow((i32)3);
        win.displayAll();
        focusRow(lv, (i32)3);
        pump();

        gTaken = (i32)0;
        typed(lv, (u32)106); // j
        ck(gKey == (i32)106 && gTaken == (i32)1, "j at the native list: the delegate's tableKey has it, and takes it");
        ck(listSelected(lv) == (i32)3, "...the list does nothing more with it (no incremental search)");
        typed(lv, (u32)101); // e
        typed(lv, (u32)35);  // #
        ck(gTaken == (i32)3, "e and # too");
        gTaken = (i32)0;
        vkey(lv, (u32)$2E); // VK_DELETE
        ck(gKey == (i32)$537F && gTaken == (i32)1, "Delete reaches the hook (UX_KEY_DELETE)");
        vkey(lv, (u32)$08); // VK_BACK
        ck(gKey == (i32)$0E08 && gTaken == (i32)2, "...and Backspace");
        gSubKeys = (i32)0;
        typed(lv, (u32)120); // x
        ck(gSubKeys == (i32)1 && listSelected(lv) == (i32)3, "x, which the app declines: the subclass's keyDown takes it");
        // z, which nobody takes, goes on to the list (its incremental search).  Wine's list view does not
        // search a list whose text comes by callback (on main as well), so what is checked here is that z
        // was offered and declined; Down, below, shows a declined key reaching the list.
        gTaken = (i32)0;
        gSubKeys = (i32)0;
        typed(lv, (u32)122); // z
        ck(gKey == (i32)122 && gTaken == (i32)0 && gSubKeys == (i32)0, "z, which nobody takes: offered to the app and declined, so the list has it");
        tv.selectRow((i32)10);
        win.displayAll();
        focusRow(lv, (i32)10);
        pump();
        vkey(lv, (u32)$28); // VK_DOWN
        Stdio.printf("  (after Down: selected %d, focused %d)\n", listSelected(lv), listFocused(lv));
        win.displayAll();
        ck(listSelected(lv) == (i32)11 && tv.isRowSelected((i32)11), "Down, declined: the list moves the selection, and the table hears it");

        i32 top = (i32)(i64)SendMessageA(lv, (u32)$1027, (pointer)0, (pointer)0); // LVM_GETTOPINDEX
        i32 per = (i32)(i64)SendMessageA(lv, (u32)$1028, (pointer)0, (pointer)0); // LVM_GETCOUNTPERPAGE
        Stdio.printf("  (visible before: %d..%d)\n", top, top + per - (i32)1);
        tv.scrollRowToVisible((i32)80);
        win.displayAll();
        top = (i32)(i64)SendMessageA(lv, (u32)$1027, (pointer)0, (pointer)0);
        per = (i32)(i64)SendMessageA(lv, (u32)$1028, (pointer)0, (pointer)0);
        Stdio.printf("  (visible after scrollRowToVisible(80): %d..%d)\n", top, top + per - (i32)1);
        ck(top <= (i32)80 && top + per - (i32)1 >= (i32)80, "scrollRowToVisible(80): row 80 is in view, whole");
        ck(top + per - (i32)1 == (i32)80, "...scrolled the least: it is the last row in view");

        gAccount = folder((u8*)"Account");
        gInbox = folder((u8*)"Inbox");
        gSent = folder((u8*)"Sent");
        UXOutlineView* ov = new UXOutlineView();
        ov.addColumn((u8*)"", (i16)200);
        ov.setOutlineSource(gTree);
        ov.setExpanded((Object*)gAccount, true);
        UXWindow* w2 = new UXWindow();
        w2.open((u8*)"Folders", UXGeom.make((i16)500, (i16)60, (i16)240, (i16)200), ov);
        app.addWindow(w2);
        ov.reloadData();
        w2.displayAll();
        pointer tr = FindWindowExA(drv.windowNative(w2.handle), (pointer)0, (pointer) "SysTreeView32", (pointer)0);
        ck(tr != (pointer)0, "a native SysTreeView32");
        gOutlineKey = (i32)0;
        typed(tr, (u32)106); // j
        ck(gOutlineKey == (i32)1, "an outline: j reaches its source's outlineKey");
        ck(ov.scrollItemToVisible((Object*)gSent) && !ov.scrollItemToVisible((Object*)folder((u8*)"Nowhere")), "scrollItemToVisible: a visible item's row; false for an item with none");
        Stdio.printf(gFails == (i32)0 ? "PASS: table and outline keys, scrollRowToVisible (Win32)\n" : "FAIL: %d check(s)\n", gFails);
        PostQuitMessage((i32)0);
        return (i32)0;
        }
    }
void main(void)
    {
    UXWin32Driver* d = new UXWin32Driver();
    gDriver = d;
    gDrv = d;
    Delegate* del = new Delegate();
    del.drv = d;
    UXApplication* app = new UXApplication();
    app.setDelegate(del);
    app.run();
    }
