// test_gtk_swipe.xc — a table row's swipe actions on GTK, which has no swipe: a secondary click on a row
// of the GtkColumnView shows them as a context menu, the leading edge's first, and the one picked reaches
// the app with the row and its tag; a row with none shows no menu.
#import <Stdio.xc>
#import "UXGtkDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXTableView.xc"

extern void ux_gtk_test_table_rclick(i32 handle, i32 node, i32 row);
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
    gSrc = new Src();
    gCtl = new Ctl();
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Inbox", UXGeom.make((i16)0, (i16)0, (i16)440, (i16)240), content);
    app.addWindow(win);
    UXTableView* tv = new UXTableView();
    content.addSubview(tv, UXGeom.make((i16)10, (i16)10, (i16)420, (i16)220));
    tv.addColumn((u8*)"", (i16)300);
    tv.setShowsHeader(false);
    tv.setDataSource(gSrc);
    tv.setOnSwipeAction(&gCtl.onSwipe);
    tv.reloadData();
    win.tree.finalise();
    win.displayAll();
    for (i32 k = (i32)0; k < (i32)20; k = k + (i32)1)
        {
        ux_gtk_pump();
        }
    i32 h = win.handle;
    i32 n = (i32)tv.index;
    ux_gtk_test_menu_pick((i32)3);
    ux_gtk_test_table_rclick(h, n, (i32)1);
    Stdio.printf("  (%s)\n", ux_gtk_test_menu_titles());
    ck(UXIcon.same(ux_gtk_test_menu_titles(), (u8*)"Read|-|Archive|Delete"), "a secondary click on a row shows its actions, the leading edge's first");
    ck(gHits == (i32)1 && gRow == (i32)1 && gTag == (i32)2, "the one picked reaches the app with the row and its tag");
    ux_gtk_test_menu_pick((i32)0);
    ux_gtk_test_table_rclick(h, n, (i32)0);
    ck(gHits == (i32)2 && gRow == (i32)0 && gTag == (i32)3, "...a leading one the same");
    ux_gtk_test_menu_pick((i32)0);
    ux_gtk_test_table_rclick(h, n, (i32)2);
    ck(gHits == (i32)2, "a row with none shows no menu");
    ux_gtk_test_menu_pick((i32)-2);
    win.close();
    Stdio.printf(gFails == (i32)0 ? "PASS: swipe actions (GTK)\n" : "FAIL: %d check(s)\n", gFails);
    }
