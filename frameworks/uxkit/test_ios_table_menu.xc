// test_ios_table_menu.xc — a row's context menu on the native UITableView in the simulator: a long press
// on a row shows the data source's menuForRow (the row selected first unless it is in the selection), as
// an action sheet, and the item picked fires; a row with none shows none; VoiceOver's "Show menu" on a
// cell shows its row's; an outline item's menu (menuForItem) the same.
#import <Stdio.xc>
#import "UXIosDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXTableView.xc"
#import "UXOutlineView.xc"

extern void ux_ios_set_entry(pointer fn);
extern void ux_ios_shell_run(void);
extern void ux_ios_quit(i32 rc);
extern void ux_ios_test_watchdog(i32 ms, i32 rc);
extern void ux_ios_test_call_later(pointer fn, i32 ms);
extern void ux_ios_test_popup_pick(i32 i);
extern u8* ux_ios_test_popup_titles(void);
extern i32 ux_ios_test_table_long_press(i32 handle, i32 node, i32 row);
extern i32 ux_ios_test_table_show_menu(i32 handle, i32 node, i32 row);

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
UXWindow* gWin;
UXTableView* gTv;
UXOutlineView* gOv;
void finish(void)
    {
    ux_ios_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }
void nativeChecks(void)
    {
    i32 h = gWin.handle;
    i32 n = (i32)gTv.index;
    ux_ios_test_popup_pick((i32)2);
    gDid = (u8*)0;
    ck(ux_ios_test_table_long_press(h, n, (i32)1) == (i32)1, "a long press on a row: the toolkit shows its menu");
    Stdio.printf("  (%s)\n", ux_ios_test_popup_titles());
    ck(same(ux_ios_test_popup_titles(), (u8*)"Never legacy|-|Mute"), "...the row's menu (menuForRow)");
    ck(gTv.isRowSelected((i32)1) && gTv.selectedCount() == (i32)1, "...the row selected first");
    ck(same(gDid, (u8*)"mute") && gDidRow == (i32)1, "...the item picked fires, for that row");
    gTv.selectRow((i32)0);
    gTv.toggleRow((i32)1);
    ux_ios_test_popup_pick((i32)0);
    gDid = (u8*)0;
    ux_ios_test_table_long_press(h, n, (i32)0);
    ck(gTv.isRowSelected((i32)0) && gTv.isRowSelected((i32)1) && same(gDid, (u8*)"never"), "a row in the selection keeps the selection");
    ux_ios_test_popup_pick((i32)0);
    ck(ux_ios_test_table_long_press(h, n, (i32)2) == (i32)0, "a row with none shows none");
    ux_ios_test_popup_pick((i32)-2);
    ux_ios_test_popup_pick((i32)2);
    gDid = (u8*)0;
    ck(ux_ios_test_table_show_menu(h, n, (i32)1) == (i32)1 && same(gDid, (u8*)"mute"), "VoiceOver's \"Show menu\" on a cell: its row's menu");
    ux_ios_test_popup_pick((i32)0);
    gDid = (u8*)0;
    gMenuItem = (Folder*)0;
    ck(ux_ios_test_table_long_press(h, (i32)gOv.index, (i32)2) == (i32)1 && gMenuItem == gSent && same(gDid, (u8*)"never"),
       "an outline: the item's menu (menuForItem), for the item pressed");
    ck(gOv.isRowSelected((i32)2), "...and the item selected");
    Stdio.printf(gFails == (i32)0 ? "PASS: table and outline context menus (iOS)\n" : "FAIL: %d check(s)\n", gFails);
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
    gCtl = new Ctl();
    gSrc = new Src();
    gTree = new Tree();
    gAccount = folder((u8*)"Account");
    gInbox = folder((u8*)"Inbox");
    gSent = folder((u8*)"Sent");
    UXView* content = new UXView();
    gWin = new UXWindow();
    gWin.open((u8*)"Inbox", UXGeom.make((i16)0, (i16)0, (i16)sw, (i16)sh), content);
    app.addWindow(gWin);
    gTv = new UXTableView();
    gCtl.table = gTv;
    content.addSubview(gTv, UXGeom.make((i16)0, (i16)60, (i16)sw, (i16)200));
    gTv.addColumn((u8*)"", (i16)200);
    gTv.setShowsHeader(false);
    gTv.setAllowsMultipleSelection(true);
    gTv.setDataSource(gSrc);
    gTv.reloadData();
    gOv = new UXOutlineView();
    gOv.addColumn((u8*)"", (i16)200);
    gOv.setOutlineSource(gTree);
    gOv.setExpanded((Object*)gAccount, true);
    content.addSubview(gOv, UXGeom.make((i16)0, (i16)280, (i16)sw, (i16)200));
    gOv.reloadData();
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
