// test_appkit_table_menu.xc — a row's context menu on the native NSTableView and NSOutlineView: the data
// source's menuForRow (an outline's menuForItem) shown on a secondary click, with the row selected first
// unless it is in the selection already; the item picked fires; a row with no menu has none.  The
// selected row's menu from Shift-F10, the menu key and the accessibility "show menu" action.  And a JSON
// form's table whose owner supplies the menus.
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXTableView.xc"
#import "UXOutlineView.xc"
#import "UXRsc.xc"
#import "UXRscJson.xc"
#import "UXRscWrite.xc"

void ux_ak_set_capture(i32 on);
void ux_ak_test_menu_pick(i32 i);
u8* ux_ak_test_menu_titles();
i32 ux_ak_test_table_menu_click(i32 handle, i32 node, i32 row);
void ux_ak_test_table_key(i32 handle, i32 node, i32 keyCode, i32 ch, i32 shift);
i32 ux_ak_test_table_show_menu(i32 handle, i32 node);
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
// a JSON form's owner: given the table (an outlet), it is the table's data source and supplies its menus
class Owner : Object<UXDesignable, UXTableDataSource>
    {
    UXTableView* list;
    bool setOutlet(u8* name, Object* value)
        {
        if (same(name, (u8*)"list"))
            {
            list = (UXTableView* ?)value;
            list.setDataSource(self);
            list.reloadData();
            return true;
            }
        return false;
        }
    bool wireAction(u8* name, UXControl* control)
        {
        return false;
        }
    i32 numberOfRows(UXTableView* t) { return (i32)2; }
    u8* valueForCell(UXTableView* t, i32 row, i32 col) { return (u8*)"Bob"; }
    UXMenu* menuForRow(UXTableView* t, i32 row)
        {
        UXMenu* m = new UXMenu();
        m.addItem((u8*)"Block", &gCtl.onMute);
        return m;
        }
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
    UXTableView* tv = new UXTableView();
    gCtl.table = tv;
    UXWindow* win = new UXWindow();
    win.open((u8*)"Inbox", UXGeom.make((i16)40, (i16)40, (i16)420, (i16)200), tv);
    app.addWindow(win);
    tv.addColumn((u8*)"", (i16)300);
    tv.setShowsHeader(false);
    tv.setAllowsMultipleSelection(true);
    tv.setDataSource(gSrc);
    tv.reloadData();
    win.displayAll();
    i32 h = win.handle;
    i32 n = (i32)tv.index;

    // a secondary click on an unselected row: it is selected, its menu shows, the item picked fires
    ux_ak_test_menu_pick((i32)2);
    gDid = (u8*)0;
    ck(ux_ak_test_table_menu_click(h, n, (i32)1) == (i32)1, "a secondary click on a row: the toolkit shows its menu, not AppKit's");
    ck(same(ux_ak_test_menu_titles(), (u8*)"Never legacy|-|Mute"), "...the row's menu (menuForRow), separator and all");
    ck(tv.isRowSelected((i32)1) && tv.selectedCount() == (i32)1, "...the row selected first");
    ck(same(gDid, (u8*)"mute") && gDidRow == (i32)1, "...the item picked fires, for that row");

    // on a row already in a multiple selection, the selection stays
    tv.selectRow((i32)0);
    tv.toggleRow((i32)1);
    ux_ak_test_menu_pick((i32)0);
    gDid = (u8*)0;
    ux_ak_test_table_menu_click(h, n, (i32)0);
    ck(tv.isRowSelected((i32)0) && tv.isRowSelected((i32)1) && same(gDid, (u8*)"never"), "a row in the selection keeps the selection: the menu acts on all of it");

    // a row with no menu: AppKit's own (none)
    ck(ux_ak_test_table_menu_click(h, n, (i32)2) == (i32)0, "a row with no menu shows none");

    // the keyboard and accessibility: the selected row's menu
    tv.selectRow((i32)1);
    ux_ak_test_menu_pick((i32)2);
    gDid = (u8*)0;
    ux_ak_test_table_key(h, n, (i32)109, (i32)$F70D, (i32)1); // Shift-F10 (NSF10FunctionKey)
    ck(same(gDid, (u8*)"mute") && gDidRow == (i32)1, "Shift-F10: the selected row's menu");
    ux_ak_test_menu_pick((i32)0);
    gDid = (u8*)0;
    ux_ak_test_table_key(h, n, (i32)110, (i32)$F735, (i32)0); // the menu key (NSMenuFunctionKey)
    ck(same(gDid, (u8*)"never"), "the menu key: the selected row's menu");
    ux_ak_test_menu_pick((i32)0);
    gDid = (u8*)0;
    ck(ux_ak_test_table_show_menu(h, n) == (i32)1 && same(gDid, (u8*)"never"), "the accessibility \"show menu\" action: the selected row's menu");

    // an outline: an item's menu (menuForItem)
    gAccount = folder((u8*)"Account");
    gInbox = folder((u8*)"Inbox");
    gSent = folder((u8*)"Sent");
    // the outline's source set before its window opens, as a native outline is filled when it is made
    UXOutlineView* ov = new UXOutlineView();
    ov.addColumn((u8*)"", (i16)200);
    ov.setOutlineSource(gTree);
    ov.setExpanded((Object*)gAccount, true);
    UXWindow* w2 = new UXWindow();
    w2.open((u8*)"Folders", UXGeom.make((i16)480, (i16)40, (i16)240, (i16)200), ov);
    app.addWindow(w2);
    ov.reloadData();
    w2.displayAll();
    ux_ak_test_outline_native_expand(w2.handle, (i32)ov.index, (i32)0); // the account opened, as its triangle does
    ux_ak_test_menu_pick((i32)0);
    gDid = (u8*)0;
    gMenuItem = (Folder*)0;
    ck(ux_ak_test_table_menu_click(w2.handle, (i32)ov.index, (i32)2) == (i32)1 && gMenuItem == gSent && same(gDid, (u8*)"never"),
       "an outline: the item's menu (menuForItem), for the item clicked");
    ck(ov.isRowSelected((i32)2), "...and the item selected");

    // a JSON form's table: its owner is the data source and supplies the menus
    UXRscJson* cj = new UXRscJson();
    ck(cj.compile(String.withCString("{ \"uxrsc\": 1, \"forms\": [ { \"form\": \"Contacts\", \"owner\": \"Owner\", \"width\": 200, \"height\": 200,\n"
                                     "  \"outlets\": { \"list\": \"people\" }, \"views\": [\n"
                                     "  { \"id\": \"people\", \"class\": \"UXTableView\", \"columns\": \"Name:180\", \"top\": 0, \"left\": 0, \"right\": 0, \"bottom\": 0 } ] } ] }"),
                  String.withCString("contacts.rsc.json")),
       "a form with a table compiles");
    Data* b = UXRscWriter.write(cj.doc);
    UXView* c3 = new UXView();
    UXWindow* w3 = new UXWindow();
    w3.open((u8*)"Contacts", UXGeom.make((i16)40, (i16)300, (i16)200, (i16)200), c3);
    app.addWindow(w3);
    Owner* own = new Owner();
    UXRsc.loadDocAs(UXRscReader.read(b.bytes(), (i32)b.length()), (i32)0, (i32)UXR_V_DESKTOP, (i32)UXR_V_ORIENT_NONE, (UXDesignable*)own, c3);
    w3.displayAll();
    gCtl.table = own.list;
    ux_ak_test_menu_pick((i32)0);
    gDid = (u8*)0;
    ck(own.list != (UXTableView*)0 && ux_ak_test_table_menu_click(w3.handle, (i32)own.list.index, (i32)1) == (i32)1
       && same(ux_ak_test_menu_titles(), (u8*)"Block") && same(gDid, (u8*)"mute") && gDidRow == (i32)1,
       "a form's table: its owner's menu, for the row clicked");
    Stdio.printf(gFails == (i32)0 ? "PASS: table and outline context menus (AppKit)\n" : "FAIL: %d check(s)\n", gFails);
    }
