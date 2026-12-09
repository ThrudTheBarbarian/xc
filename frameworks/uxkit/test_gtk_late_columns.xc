// test_gtk_late_columns.xc — a GTK column view whose columns come after it was made (a form makes the
// table, then the app adds its column and data source), run_gtk_linux.sh test_gtk_late_columns: it gets
// its columns, and a cell view's drawing shows in the window's snapshot.
#import <Stdio.xc>
#import "UXGtkDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXTableView.xc"
extern i32 ux_gtk_test_table_columns(i32 handle, i32 node);

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
// a row with a blue block at its left
class Mark : UXView
    {
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        UXRect b = self.bounds();
        g.fillRectRGB(b, (i32)255, (i32)255, (i32)255);
        g.fillRectRGB(UXGeom.make((i16)8, (i16)8, (i16)30, (i16)20), (i32)0, (i32)90, (i32)220);
        }
    }
class Source : Object<UXTableDataSource>
    {
    UXTableView* side;
    i32 numberOfRows(UXTableView* t)
        {
        return (i32)3;
        }
    u8* valueForCell(UXTableView* t, i32 row, i32 col)
        {
        return t == side ? (row == (i32)0 ? (u8*)"Inbox" : (u8*)"Sent") : (u8*)"";
        }
    UXView* viewForCell(UXTableView* t, i32 row, i32 col, UXView* reuse)
        {
        if (t == side)
            {
            return (UXView*)0;
            }
        Mark* m = (Mark* ?)reuse;
        return m != (Mark*)0 ? (UXView*)m : (UXView*)new Mark();
        }
    }
Source* gSrc;
void main(void)
    {
    UXGtkDriver* d = new UXGtkDriver();
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    if (!d.boot(&sw, &sh))
        {
        Stdio.printf("SKIP: no display\n");
        return;
        }
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)d);
    gApp = app;
    UXView* root = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Mailbox", UXGeom.make((i16)40, (i16)40, (i16)600, (i16)300), root);
    app.addWindow(win);
    UXTableView* side = new UXTableView();
    UXTableView* list = new UXTableView();
    root.addSubview(side, UXGeom.make((i16)0, (i16)0, (i16)180, (i16)300));
    root.addSubview(list, UXGeom.make((i16)190, (i16)0, (i16)400, (i16)300));
    win.displayAll(); // made with no columns and no data source
    gSrc = new Source();
    gSrc.side = side;
    side.addColumn((u8*)"", (i16)180);
    side.setShowsHeader(false);
    side.setDataSource(gSrc);
    list.addColumn((u8*)"", (i16)400);
    list.setShowsHeader(false);
    list.setRowHeight((i16)46);
    list.setDataSource(gSrc);
    side.reloadData();
    list.reloadData();
    win.displayAll();
    i32 h = win.handle;
    i32 sc = ux_gtk_test_table_columns(h, (i32)side.index);
    i32 lc = ux_gtk_test_table_columns(h, (i32)list.index);
    Stdio.printf("  (native columns: sidebar %d, list %d)\n", sc, lc);
    ck(sc == (i32)1 && lc == (i32)1, "columns added after the view was made are its columns");
    // the list's first row's cell view, in the window's picture
    UXImage* img = win.snapshot((UXRect*)0);
    i32 blue = (i32)0;
    for (i32 y = (i32)0; img != (UXImage*)0 && y < (i32)60 && y < img.h; y = y + (i32)1)
        {
        for (i32 x = (i32)190; x < (i32)260 && x < img.w; x = x + (i32)1)
            {
            u32 p = img.pixelRaw(x, y);
            if ((p & (u32)255) > (u32)180 && ((p >> (u32)16) & (u32)255) < (u32)60)
                {
                blue = blue + (i32)1;
                }
            }
        }
    Stdio.printf("  (blue pixels of row 0's cell view: %d)\n", blue);
    ck(blue > (i32)50, "a cell view's drawing shows in the snapshot");
    Stdio.printf(gFails == (i32)0 ? "PASS: late columns (GTK)\n" : "FAIL: %d check(s)\n", gFails);
    }
