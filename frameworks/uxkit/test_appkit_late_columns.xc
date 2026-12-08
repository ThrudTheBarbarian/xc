// test_appkit_late_columns.xc — a native NSTableView whose columns come after it was made (a form
// loads the table, then the app adds its column and data source): one native column fills the
// visible width, a cell view fills it, setRowHeight reaches the native rows, and every row of a
// plain text table shows its text.
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXTableView.xc"
#import "UXPng.xc"
#import "Files.xc"
#import "PlatformCore.xc"
void ux_ak_set_capture(i32 on);
i32 ux_ak_test_table_cell(i32 handle, i32 node, i32 row, i32 col, u8* out, i32 cap);
i32 ux_ak_test_table_col_width(i32 handle, i32 node, i32 col);
i32 ux_ak_test_table_row_height(i32 handle, i32 node, i32 row);
i32 ux_ak_test_table_cell_pixel(i32 handle, i32 node, i32 row, i32 col, i32 x, i32 y);
i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
bool blue(i32 c)
    {
    return (c & 255) > 200 && ((c >> 16) & 255) < 110 && ((c >> 8) & 255) < 180; // sRGB readback: 0,122,255 comes back near 65,143,248
    }
// A row with a blue mark at its right end: drawn only if the view is as wide as the column.
class EndMark : UXView
    {
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        UXRect b = self.bounds();
        g.fillRectRGB(b, (i32)255, (i32)255, (i32)255);
        g.fillRectRGB(UXGeom.make((i16)(b.w - (i16)20), (i16)10, (i16)10, (i16)10), (i32)0, (i32)122, (i32)255);
        }
    }
class Source : Object<UXTableDataSource, UXTableDelegate>
    {
    i32 picks;
    i16 heightOfRow(UXTableView* t, i32 row)
        {
        return t == side ? (i16)26 : (i16)46;
        }
    void tableSelectionDidChange(UXTableView* t, i32 row)
        {
        picks = picks + (i32)1;
        }
    UXTableView* side;
    Array* names;
    i32 numberOfRows(UXTableView* t)
        {
        return t == side ? (i32)names.count() : (i32)3;
        }
    u8* valueForCell(UXTableView* t, i32 row, i32 col)
        {
        if (t == side)
            {
            return row < (i32)names.count() ? ((String*)names.get((u32)row)).cString() : (u8*)"";
            }
        return (u8*)"plain";
        }
    UXView* viewForCell(UXTableView* t, i32 row, i32 col, UXView* reuse)
        {
        if (t == side)
            {
            return (UXView*)0;
            }
        EndMark* m = (EndMark* ?)reuse;
        return m != (EndMark*)0 ? (UXView*)m : (UXView*)new EndMark();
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
    UXView* root = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Mailbox", UXGeom.make((i16)40, (i16)40, (i16)960, (i16)400), root);
    UXTableView* side = new UXTableView();
    UXTableView* list = new UXTableView();
    root.addSubview(side, UXGeom.make((i16)0, (i16)0, (i16)200, (i16)400));
    root.addSubview(list, UXGeom.make((i16)210, (i16)0, (i16)740, (i16)400));
    win.displayAll(); // the tables are made with no columns and no data source
    Source* src = new Source();
    src.side = side;
    src.names = new Array();
    src.names.add(String.withCString("Inbox"));
    src.names.add(String.withCString("Sent"));
    src.names.add(String.withCString("Trash"));
    src.names.add(String.withCString("Projects"));
    side.addColumn((u8*)"", (i16)200);
    side.setShowsHeader(false);
    side.setRowHeight((i16)26);
    side.setDelegate(src);
    side.setDataSource(src);
    list.addColumn((u8*)"", (i16)760);
    list.setShowsHeader(false);
    list.setRowHeight((i16)46);
    list.setDelegate(src);
    list.setDataSource(src);
    side.reloadData();
    list.reloadData();
    win.displayAll();
    i32 h = win.handle;
    i32 lw = ux_ak_test_table_col_width(h, (i32)list.index, (i32)0);
    i32 sdw = ux_ak_test_table_col_width(h, (i32)side.index, (i32)0);
    Stdio.printf("  (native columns: list %d, sidebar %d)\n", lw, sdw);
    ck(lw >= (i32)700 && lw <= (i32)740, "the list's one native column fills the visible width (not the 760 it was added with, nor the stand-in's 80)");
    ck(sdw >= (i32)180 && sdw <= (i32)200, "...and the sidebar's");
    ck(blue(ux_ak_test_table_cell_pixel(h, (i32)list.index, (i32)0, (i32)0, lw - (i32)15, (i32)15)), "the cell view fills the column (its end mark shows)");
    i32 rh = ux_ak_test_table_row_height(h, (i32)list.index, (i32)0);
    Stdio.printf("  (native row height %d)\n", rh);
    ck(rh >= (i32)46 && rh <= (i32)48, "setRowHeight reaches the native table (46, plus the intercell gap)");
    u8 out[64];
    bool all = true;
    for (i32 r = (i32)0; r < (i32)4; r = r + (i32)1)
        {
        ux_ak_test_table_cell(h, (i32)side.index, r, (i32)0, &out[0], (i32)64);
        Stdio.printf("  (sidebar row %d: \"%s\")\n", r, &out[0]);
        all = all && UXIcon.same(&out[0], ((String*)src.names.get((u32)r)).cString());
        }
    ck(all, "every sidebar row shows its text, the first included");
    // UX_LATE_SHOT=<png>: the window as UXWindow.snapshot captures it, for a person to look at
    String* shot = Platform.env(String.withCString("UX_LATE_SHOT"));
    if (shot.byteLength() > (u32)0)
        {
        UXImage* img = win.snapshot((UXRect*)0);
        if (img != (UXImage*)0)
            {
            Files.writeData(shot, UXPng.encode(img));
            }
        }
    Stdio.printf(gFails == (i32)0 ? "PASS: late columns (AppKit)\n" : "FAIL: %d check(s)\n", gFails);
    }
