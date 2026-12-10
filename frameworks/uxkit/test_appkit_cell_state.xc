// test_appkit_cell_state.xc — a cell's own view (viewForCell) knows, as it draws, whether its row is
// selected and whether the selection is emphasised (UXTableView.drawingRowSelected / ...Emphasized),
// as the native row shows it (run_appkit_cell_state.sh).
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXTableView.xc"
void ux_ak_set_capture(i32 on);
i32 ux_ak_test_select_native(i32 handle, i32 node, i32 row);
i32 ux_ak_test_row_state(i32 handle, i32 node, i32 row);
i32 ux_ak_window_snapshot(i32 handle, i32 x, i32 y, i32 w, i32 h, u32* out);

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
i32 gSeen[3];   // per row: -1 not drawn, else 1 selected | 2 emphasised, as the view was told
class StateCell : UXView
    {
    i32 row;
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        bool sel = UXTableView.drawingRowSelected();
        bool emph = UXTableView.drawingRowEmphasized();
        gSeen[row] = (sel ? (i32)1 : (i32)0) | (emph ? (i32)2 : (i32)0);
        // a selected row's cell marks itself (a mail row's light text would go here)
        if (sel)
            {
            g.fillRectRGB(UXGeom.make((i16)2, (i16)2, (i16)12, (i16)12), (i32)255, (i32)0, (i32)255);
            }
        }
    }
class Rows : Object<UXTableDataSource>
    {
    i32 numberOfRows(UXTableView* t)
        {
        return (i32)3;
        }
    u8* valueForCell(UXTableView* t, i32 row, i32 col)
        {
        return (u8*)"";
        }
    UXView* viewForCell(UXTableView* t, i32 row, i32 col, UXView* reuse)
        {
        StateCell* c = (StateCell* ?)reuse;
        if (c == (StateCell*)0)
            {
            c = new StateCell();
            }
        c.row = row;
        return c;
        }
    }
Rows* gRows;
bool magenta(u32 p)
    {
    return ((p >> (u32)16) & (u32)255) > (u32)200 && ((p >> (u32)8) & (u32)255) < (u32)80 && (p & (u32)255) > (u32)200;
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
    UXView* c = new UXView();
    UXWindow* w = new UXWindow();
    w.open((u8*)"Messages", UXGeom.make((i16)40, (i16)40, (i16)300, (i16)200), c);
    app.addWindow(w);
    UXTableView* t = new UXTableView();
    t.addColumn((u8*)"", (i16)280);
    gRows = new Rows();
    t.setDataSource(gRows);
    c.addSubview(t, UXGeom.make((i16)10, (i16)10, (i16)280, (i16)180));
    t.reloadData();
    w.displayAll();
    i32 h = w.handle;
    i32 n = (i32)t.index;
    u32* px = (u32*)malloc((u32)(300 * 200 * 4));
    for (i32 i = (i32)0; i < (i32)3; i = i + (i32)1)
        {
        gSeen[i] = (i32)-1;
        }
    ux_ak_window_snapshot(h, (i32)0, (i32)0, (i32)300, (i32)200, px);
    ck(gSeen[0] == (i32)0 && gSeen[1] == (i32)0, "nothing selected: each cell is told its row is not");
    // a row selected natively (as a click does): the cell is told as it is drawn, with the native row
    ux_ak_test_select_native(h, n, (i32)1);
    for (i32 i = (i32)0; i < (i32)3; i = i + (i32)1)
        {
        gSeen[i] = (i32)-1;
        }
    ux_ak_window_snapshot(h, (i32)0, (i32)0, (i32)300, (i32)200, px);
    i32 native = ux_ak_test_row_state(h, n, (i32)1);
    Stdio.printf("  (row 1: told %d, the native row %d; rows 0 and 2 told %d and %d)\n", gSeen[1], native, gSeen[0], gSeen[2]);
    ck((gSeen[1] & (i32)1) != (i32)0 && gSeen[1] == native, "the selected row's cell is told so, emphasised as the native row is");
    ck(gSeen[0] == (i32)0 && gSeen[2] == (i32)0, "...and the others are told they are not");
    // its own selected look is in the same picture as the native highlight (row 1 starts at y 10 + its height)
    bool marked = false;
    for (i32 y = (i32)10; y < (i32)120 && !marked; y = y + (i32)1)
        {
        for (i32 x = (i32)10; x < (i32)40 && !marked; x = x + (i32)1)
            {
            marked = magenta(px[y * (i32)300 + x]);
            }
        }
    ck(marked, "...and draws its selected look with the native highlight");
    Stdio.printf(gFails == (i32)0 ? "PASS: a cell's view knows its row's selection (AppKit)\n" : "FAIL: %d check(s)\n", gFails);
    }
