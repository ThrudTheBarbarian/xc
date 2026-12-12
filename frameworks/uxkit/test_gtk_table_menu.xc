// test_gtk_table_menu.xc — a row's context menu on GTK's native column views: the data source's
// menuForRow (an outline's menuForItem) shown on a secondary click, with the row selected first unless it
// is in the selection already; the item picked fires; a row with no menu has none.  The selected row's
// menu from Shift-F10 and the menu key.
#import <Stdio.xc>
#import "UXGtkDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXTableView.xc"
#import "UXOutlineView.xc"

extern void ux_gtk_test_table_rclick(i32 handle, i32 node, i32 row);
extern i32 ux_gtk_test_outline_rclick(i32 handle, i32 node, i32 row);
extern i32 ux_gtk_test_table_key(i32 handle, i32 node, i32 kv, i32 shift);
extern void ux_gtk_test_menu_pick(i32 i);
extern u8* ux_gtk_test_menu_titles(void);
extern void ux_gtk_pump(void);

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
bool same(u8* a, u8* b)
    {
    return a != (u8*)0 && String.withCString(a).equals(String.withCString(b));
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
UXMenu* rowMenuFor(Ctl* c)
    {
    UXMenu* m = new UXMenu();
    m.addItem((u8*)"Never legacy", &c.onNever);
    m.addSeparator();
    m.addItem((u8*)"Mute", &c.onMute);
    return m;
    }
class Src : Object<UXTableDataSource>
    {
    i32 numberOfRows(UXTableView* t) { return (i32)3; }
    u8* valueForCell(UXTableView* t, i32 row, i32 col) { return (u8*)"Mail"; }
    UXMenu* menuForRow(UXTableView* t, i32 row)
        {
        return row == (i32)2 ? (UXMenu*)0 : rowMenuFor(gCtl); // the last row has none
        }
    }
// an outline: two folders under an account; a folder's menu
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
void settle(void)
    {
    for (i32 k = (i32)0; k < (i32)20; k = k + (i32)1)
        {
        ux_gtk_pump();
        }
    }
void main(void)
    {
    UXGtkDriver* d = new UXGtkDriver();
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    if (!d.boot(&sw, &sh))
        {
        Stdio.printf("SKIP: no GTK display\n");
        return;
        }
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)d);
    gApp = app;
    gCtl = new Ctl();
    gSrc = new Src();
    gTree = new Tree();
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Inbox", UXGeom.make((i16)0, (i16)0, (i16)440, (i16)240), content);
    app.addWindow(win);
    UXTableView* tv = new UXTableView();
    gCtl.table = tv;
    content.addSubview(tv, UXGeom.make((i16)10, (i16)10, (i16)420, (i16)220));
    tv.addColumn((u8*)"", (i16)300);
    tv.setShowsHeader(false);
    tv.setAllowsMultipleSelection(true);
    tv.setDataSource(gSrc);
    tv.reloadData();
    win.tree.finalise();
    win.displayAll();
    settle();
    i32 h = win.handle;
    i32 n = (i32)tv.index;

    ux_gtk_test_menu_pick((i32)2);
    gDid = (u8*)0;
    ux_gtk_test_table_rclick(h, n, (i32)1);
    Stdio.printf("  (%s)\n", ux_gtk_test_menu_titles());
    ck(same(ux_gtk_test_menu_titles(), (u8*)"Never legacy|-|Mute"), "a secondary click on a row shows its menu (menuForRow)");
    ck(tv.isRowSelected((i32)1) && tv.selectedCount() == (i32)1, "...the row selected first");
    ck(same(gDid, (u8*)"mute") && gDidRow == (i32)1, "...the item picked fires, for that row");

    tv.selectRow((i32)0);
    tv.toggleRow((i32)1);
    ux_gtk_test_menu_pick((i32)0);
    gDid = (u8*)0;
    ux_gtk_test_table_rclick(h, n, (i32)0);
    ck(tv.isRowSelected((i32)0) && tv.isRowSelected((i32)1) && same(gDid, (u8*)"never"), "a row in the selection keeps the selection");

    ux_gtk_test_menu_pick((i32)0);
    gDid = (u8*)0;
    ux_gtk_test_table_rclick(h, n, (i32)2);
    ck(gDid == (u8*)0, "a row with none shows no menu");
    ux_gtk_test_menu_pick((i32)-2);

    tv.selectRow((i32)1);
    ux_gtk_test_menu_pick((i32)2);
    gDid = (u8*)0;
    ck(ux_gtk_test_table_key(h, n, (i32)$FFC7, (i32)1) == (i32)1 && same(gDid, (u8*)"mute") && gDidRow == (i32)1,
       "Shift-F10: the selected row's menu");
    ux_gtk_test_menu_pick((i32)0);
    gDid = (u8*)0;
    ck(ux_gtk_test_table_key(h, n, (i32)$FF67, (i32)0) == (i32)1 && same(gDid, (u8*)"never"), "the menu key: the selected row's menu");
    ck(ux_gtk_test_table_key(h, n, (i32)$FFC7, (i32)0) == (i32)0, "...and plain F10 is not taken");

    gAccount = folder((u8*)"Account");
    gInbox = folder((u8*)"Inbox");
    gSent = folder((u8*)"Sent");
    UXOutlineView* ov = new UXOutlineView();
    ov.addColumn((u8*)"", (i16)200);
    ov.setOutlineSource(gTree);
    ov.setExpanded((Object*)gAccount, true);
    UXView* c2 = new UXView();
    UXWindow* w2 = new UXWindow();
    w2.open((u8*)"Folders", UXGeom.make((i16)460, (i16)0, (i16)240, (i16)220), c2);
    app.addWindow(w2);
    c2.addSubview(ov, UXGeom.make((i16)0, (i16)0, (i16)240, (i16)220));
    ov.reloadData();
    w2.tree.finalise();
    w2.displayAll();
    settle();
    ux_gtk_test_menu_pick((i32)0);
    gDid = (u8*)0;
    gMenuItem = (Folder*)0;
    ck(ux_gtk_test_outline_rclick(w2.handle, (i32)ov.index, (i32)2) == (i32)1 && gMenuItem == gSent && same(gDid, (u8*)"never"),
       "an outline: the item's menu (menuForItem), for the item clicked");
    ck(ov.isRowSelected((i32)2), "...and the item selected");
    ux_gtk_test_menu_pick((i32)-2);
    win.close();
    w2.close();
    Stdio.printf(gFails == (i32)0 ? "PASS: table and outline context menus (GTK)\n" : "FAIL: %d check(s)\n", gFails);
    }
