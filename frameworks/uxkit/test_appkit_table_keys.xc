// test_appkit_table_keys.xc — keys at the native NSTableView and NSOutlineView reach the toolkit first: the
// delegate's tableKey (an outline's source's outlineKey), then a subclass's keyDown; a key neither takes goes
// on to AppKit's own handling (type-select, the arrows).  And scrollRowToVisible on the native table.
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXTableView.xc"
#import "UXOutlineView.xc"

void ux_ak_set_capture(i32 on);
void ux_ak_test_table_key(i32 handle, i32 node, i32 keyCode, i32 ch, i32 shift);
void ux_ak_test_table_visible_rows(i32 handle, i32 node, i32* first, i32* last);
i32 ux_ak_test_table_selected_row(i32 handle, i32 node);
void ux_ak_test_menu_pick(i32 i);
void ux_ak_test_outline_native_expand(i32 handle, i32 node, i32 row);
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
void main(void)
    {
    ux_ak_set_capture((i32)1);
    UXAppKitDriver* d = new UXAppKitDriver();
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    d.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)d);
    gApp = app;
    gCtl = new Ctl();
    gSrc = new Src();
    gTree = new Tree();
    KeyTable* tv = new KeyTable();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Inbox", UXGeom.make((i16)40, (i16)40, (i16)420, (i16)200), tv);
    app.addWindow(win);
    tv.addColumn((u8*)"", (i16)300);
    tv.setShowsHeader(false);
    tv.setDataSource(gSrc);
    tv.setDelegate(gCtl);
    tv.reloadData();
    win.displayAll();
    i32 h = win.handle;
    i32 n = (i32)tv.index;
    tv.selectRow((i32)3);
    win.displayAll();

    // J: the app's tableKey takes it; AppKit does nothing with it (the selection stays)
    gTaken = (i32)0;
    ux_ak_test_table_key(h, n, (i32)38, (i32)106, (i32)0); // J
    ck(gKey == (i32)106 && gTaken == (i32)1, "J at the native table: the delegate's tableKey has it, and takes it");
    ck(ux_ak_test_table_selected_row(h, n) == (i32)3, "...AppKit does nothing more with it (no type-select)");
    ux_ak_test_table_key(h, n, (i32)14, (i32)101, (i32)0); // E
    ux_ak_test_table_key(h, n, (i32)20, (i32)35, (i32)1);  // # (Shift-3)
    ck(gTaken == (i32)3, "E and # too");
    // Delete and Backspace
    gTaken = (i32)0;
    ux_ak_test_table_key(h, n, (i32)117, (i32)$F728, (i32)0); // forward delete
    ck(gKey == (i32)$537F && gTaken == (i32)1, "Delete reaches the hook (UX_KEY_DELETE)");
    ux_ak_test_table_key(h, n, (i32)51, (i32)$7F, (i32)0); // the delete key above Return: backspace
    ck(gKey == (i32)$0E08 && gTaken == (i32)2, "...and Backspace");
    // X: the app declines; the subclass's keyDown takes it
    gSubKeys = (i32)0;
    ux_ak_test_table_key(h, n, (i32)7, (i32)120, (i32)0); // X
    ck(gSubKeys == (i32)1 && ux_ak_test_table_selected_row(h, n) == (i32)3, "X, which the app declines: the subclass's keyDown takes it");
    // Z: nobody takes it, so AppKit's type-select does: the row that starts with Z
    ux_ak_test_table_key(h, n, (i32)6, (i32)122, (i32)0); // Z
    win.displayAll();
    i32 zs = ux_ak_test_table_selected_row(h, n);
    Stdio.printf("  (after Z, the native table selects row %d)\n", zs);
    ck(zs == (i32)60, "Z, which nobody takes: AppKit's own type-select still selects the Z row");
    // Down: declined by the app and the subclass, so the native table moves the selection
    tv.selectRow((i32)10);
    win.displayAll();
    ux_ak_test_table_key(h, n, (i32)125, (i32)$F701, (i32)0); // Down
    win.displayAll();
    ck(ux_ak_test_table_selected_row(h, n) == (i32)11 && tv.isRowSelected((i32)11), "Down, declined: AppKit moves the selection, and the table hears it");
    // Shift-F10: the selected row's menu, as before
    gMenuFired = (i32)0;
    ux_ak_test_menu_pick((i32)0);
    ux_ak_test_table_key(h, n, (i32)109, (i32)$F70D, (i32)1);
    ck(gMenuFired == (i32)1, "Shift-F10 still opens the selected row's menu");

    // scrollRowToVisible: row 80 of 100 comes into view; already-visible rows do not move it
    i32 f = (i32)0;
    i32 l = (i32)0;
    ux_ak_test_table_visible_rows(h, n, &f, &l);
    Stdio.printf("  (visible before: %d..%d)\n", f, l);
    tv.scrollRowToVisible((i32)80);
    win.displayAll();
    ux_ak_test_table_visible_rows(h, n, &f, &l);
    Stdio.printf("  (visible after scrollRowToVisible(80): %d..%d)\n", f, l);
    ck(f <= (i32)80 && l >= (i32)80, "scrollRowToVisible(80): row 80 is in view, whole");
    ck(l == (i32)80, "...scrolled the least: it is the last row in view");
    i32 f2 = f;
    tv.scrollRowToVisible(f + (i32)1);
    win.displayAll();
    ux_ak_test_table_visible_rows(h, n, &f, &l);
    ck(f == f2, "a row already in view: nothing scrolls");

    // an outline: its source's outlineKey
    gAccount = folder((u8*)"Account");
    gInbox = folder((u8*)"Inbox");
    gSent = folder((u8*)"Sent");
    UXOutlineView* ov = new UXOutlineView();
    ov.addColumn((u8*)"", (i16)200);
    ov.setOutlineSource(gTree);
    ov.setExpanded((Object*)gAccount, true);
    UXWindow* w2 = new UXWindow();
    w2.open((u8*)"Folders", UXGeom.make((i16)480, (i16)40, (i16)240, (i16)200), ov);
    app.addWindow(w2);
    ov.reloadData();
    w2.displayAll();
    ux_ak_test_outline_native_expand(w2.handle, (i32)ov.index, (i32)0);
    gOutlineKey = (i32)0;
    ux_ak_test_table_key(w2.handle, (i32)ov.index, (i32)38, (i32)106, (i32)0); // J
    ck(gOutlineKey == (i32)1, "an outline: J reaches its source's outlineKey");
    ck(ov.scrollItemToVisible((Object*)gSent) && !ov.scrollItemToVisible((Object*)folder((u8*)"Nowhere")), "scrollItemToVisible: a visible item's row; false for an item with none");
    Stdio.printf(gFails == (i32)0 ? "PASS: table and outline keys, scrollRowToVisible (AppKit)\n" : "FAIL: %d check(s)\n", gFails);
    }
