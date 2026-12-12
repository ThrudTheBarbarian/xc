// test_web_table_menu.xc — a row's context menu on the web, where the table is drawn: a right click on a
// row selects it and hands the page its menu (menuForRow), as a list with its separator and disabled item
// marked; the pick through the ring (type 10, the menu's token) fires the item once; a row with none hands
// the page nothing; Shift-F10 and the menu key show the selected row's.  Under the node rig.
#import <Stdio.xc>
#import "UXWebDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXTableView.xc"
#import "UXEvent.xc"

extern i32 ux_test_popup(i32 what);
extern void ux_test_popup_done(i32 token);
i32 gFails = 0;
void ck(bool ok, u8* what, i32 v)
    {
    Stdio.printf("  %s %s (%d)\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what, v);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
i32 gMute;
i32 gNever;
i32 gRow;
UXTableView* gTable;
class Ctl : Object
    {
    void onNever(UXMenuItem* it)
        {
        gNever = gNever + (i32)1;
        gRow = gTable.lastMenuRow;
        }
    void onMute(UXMenuItem* it)
        {
        gMute = gMute + (i32)1;
        gRow = gTable.lastMenuRow;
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
            return (UXMenu*)0;
            }
        UXMenu* m = new UXMenu();
        m.addItem((u8*)"Never legacy", &gCtl.onNever);
        m.addSeparator();
        m.addItem((u8*)"Mute", &gCtl.onMute);
        UXMenuItem* b = m.addItem((u8*)"Block", &gCtl.onMute);
        b.enabled = false;
        return m;
        }
    }
Src* gSrc;
void main(void)
    {
    UXWebDriver* wd = new UXWebDriver();
    gDriver = wd;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    gApp = app;
    gCtl = new Ctl();
    gSrc = new Src();
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Inbox", UXGeom.make((i16)0, (i16)0, (i16)320, (i16)200), content);
    app.addWindow(win);
    UXTableView* tv = new UXTableView();
    gTable = tv;
    content.addSubview(tv, UXGeom.make((i16)10, (i16)10, (i16)300, (i16)180));
    tv.addColumn((u8*)"", (i16)280);
    tv.setShowsHeader(false);
    tv.setDataSource(gSrc);
    tv.reloadData();
    win.tree.finalise();
    win.displayAll();
    // a right click on the second row, where the window puts it
    UXRect ab = tv.absoluteFrame();
    UXEvent* rc = new UXEvent();
    rc.kind = (u8)UXEventRightMouseDown;
    rc.buttons = (u16)UX_BUTTON_RIGHT;
    rc.x = (i16)((i32)ab.x + (i32)20);
    rc.y = (i16)((i32)ab.y + tv.rowTop((i32)1) + tv.rowHeightAt((i32)1) / (i32)2);
    win.dispatchRightMouse(rc);
    i32 token = ux_test_popup((i32)-1);
    if (token == (i32)-100)
        {
        Stdio.printf("SKIP: not the node rig\n");
        ux_test_popup_done(token);
        return;
        }
    ck(tv.isRowSelected((i32)1), "a right click on a row selects it", tv.selection());
    ck(ux_test_popup((i32)-2) == (i32)4, "...and hands the page its menu: four entries", ux_test_popup((i32)-2));
    ck(ux_test_popup((i32)0) == (i32)12 && ux_test_popup((i32)1) == (i32)0 && ux_test_popup((i32)2) == (i32)4,
       "...Never legacy, the separator (no title), Mute", ux_test_popup((i32)0));
    ck(gMute == (i32)0 && gNever == (i32)0, "...and fires nothing yet", gMute);
    i32 r[8];
    UXEvent* ev = new UXEvent();
    r[0] = (i32)10;
    r[1] = token;
    r[2] = (i32)2;
    wd.decodeRing(&r[(i32)0], ev);
    ck(gMute == (i32)1 && gRow == (i32)1, "the pick through the ring fires Mute once, for that row", gMute);
    wd.decodeRing(&r[(i32)0], ev);
    ck(gMute == (i32)1, "...and a second report of it fires nothing", gMute);
    // a row with no menu hands the page nothing
    i32 before = ux_test_popup((i32)-1);
    rc.y = (i16)((i32)ab.y + tv.rowTop((i32)2) + tv.rowHeightAt((i32)2) / (i32)2);
    win.dispatchRightMouse(rc);
    ck(ux_test_popup((i32)-1) == before, "a row with none hands the page no menu", ux_test_popup((i32)-1));
    // the keyboard: the selected row's
    tv.selectRow((i32)0);
    UXEvent* k = new UXEvent();
    k.kind = (u8)UXEventKeyDown;
    k.key = (u16)UX_KEY_F10;
    k.modifiers = (u16)UX_MOD_SHIFT;
    tv.keyDown(k);
    i32 t2 = ux_test_popup((i32)-1);
    ck(t2 > before && ux_test_popup((i32)-2) == (i32)4, "Shift-F10: the selected row's menu", t2);
    r[1] = t2;
    r[2] = (i32)0;
    wd.decodeRing(&r[(i32)0], ev);
    ck(gNever == (i32)1 && gRow == (i32)0, "...and its pick fires for that row", gNever);
    k.key = (u16)UX_KEY_MENU;
    k.modifiers = (u16)0;
    tv.keyDown(k);
    ck(ux_test_popup((i32)-1) > t2, "the menu key: the same", ux_test_popup((i32)-1));
    Stdio.printf(gFails == 0 ? "PASS: web table menu (node rig) -- the page gets the row's menu, the pick comes back once\n" : "FAIL: %d\n", gFails);
    ux_test_popup_done(token);
    }
