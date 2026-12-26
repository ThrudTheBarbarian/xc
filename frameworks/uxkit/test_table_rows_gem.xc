// test_table_rows_gem.xc — a long list drawn by the toolkit (GEM here): a table of 20,000 rows keeps a
// bounded pool of row objects, row r in the object it is given and filled again as the list scrolls;
// scrolled to the end it shows the last rows, with their own text, in the viewport (they are 400,000
// points down, far past what a view's 16-bit rectangle can hold); the selection is the table's and
// outlives scrolling; and a swipe or a row drag that began before reloadData does nothing after it.
#import <Stdio.xc>
#import "UXApplication.xc"
#import "UXGemDriver.xc"
#import "UXWindow.xc"
#import "UXTableView.xc"
#import "UXString.xc"
#import "UXBoot.xc"

#define NROWS 20000
#define ROW_H 20

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }

class Rows : Object<UXTableDataSource>
    {
    u8 buf[32];
    i32 count;
    i32 numberOfRows(UXTableView* t)
        {
        return count;
        }
    u8* valueForCell(UXTableView* t, i32 row, i32 col)
        {
        u8* n = UXStr.fromInt(row);
        u8* s = UXStr.cat((u8*)"row", (u8)32, n);
        UXStr.drop(n);
        return s;
        }
    }

class Controller : Object<UXApplicationDelegate>
    {
    UXWindow* win;
    UXTableView* table;
    Rows* data;

    // the row object showing row r, and whether it is shown at the right place in the viewport
    UXTableRow* shownRow(i32 r)
        {
        for (u32 i = (u32)0; i < table.rows.count(); i = i + (u32)1)
            {
            UXTableRow* rv = (UXTableRow* ?)table.rows.get(i);
            if (rv.row == r && !rv.isHidden())
                {
                return rv;
                }
            }
        return (UXTableRow*)0;
        }
    bool textIs(UXTableRow* rv, i32 r)
        {
        UXTableCell* c = (UXTableCell* ?)rv.subviews.get((u32)0);
        u8* n = UXStr.fromInt(r);
        u8* want = UXStr.cat((u8*)"row", (u8)32, n);
        bool same = c != (UXTableCell*)0 && c.text != (u8*)0 && UXStr.same(c.text, want);
        UXStr.drop(n);
        UXStr.drop(want);
        return same;
        }

    i32 applicationDidStart(UXApplication* a)
        {
        UXView* content = new UXView();
        win = new UXWindow();
        a.addWindow(win);
        win.open("Rows", UXGeom.make((i16)4, (i16)4, (i16)320, (i16)300), content);
        table = new UXTableView();
        content.addSubview(table, UXGeom.make((i16)0, (i16)0, (i16)300, (i16)260));
        data = new Rows();
        data.count = (i32)NROWS;
        table.setRowHeight((i16)ROW_H);
        table.addColumn("Name", (i16)200);
        table.setDataSource(data);
        table.reloadData();
        win.tree.finalise();
        win.displayAll();

        Stdio.printf("  (%d rows, %d row objects)\n", table.rowCount(), (i32)table.rows.count());
        ck(table.rowCount() == (i32)NROWS, "20,000 rows from the data source");
        ck(table.rows.count() <= (u32)UX_TABLE_ROWS_MOST && table.rows.count() >= (u32)13, "a bounded pool of row objects, enough for the viewport");
        UXTableRow* r0 = self.shownRow((i32)0);
        ck(r0 != (UXTableRow*)0 && self.textIs(r0, (i32)0) && (i32)r0.frame().y == (i32)0, "row 0 at the top, with its text");

        table.selectRow((i32)5);
        ck(table.isRowSelected((i32)5) && table.selectedCount() == (i32)1, "row 5 selected");

        // to the end: the last row, 399,980 points down
        table.scrollRowToVisible((i32)NROWS - (i32)1);
        win.displayAll();
        UXTableRow* last = self.shownRow((i32)NROWS - (i32)1);
        UXRect lf = last != (UXTableRow*)0 ? last.frame() : UXGeom.zero();
        Stdio.printf("  (the last row's object at y %d in the document, %d high; scrolled %d)\n", (i32)lf.y, (i32)lf.h, table.scroll.scrollPx());
        ck(last != (UXTableRow*)0 && self.textIs(last, (i32)NROWS - (i32)1), "scrolled to the end: the last row is shown, with its own text");
        ck(last != (UXTableRow*)0 && (i32)lf.y >= (i32)0 && (i32)lf.y + (i32)lf.h <= table.scroll.viewportPx() + (i32)ROW_H,
           "...placed in the viewport, though it is 400,000 points down");
        UXRect la = last != (UXTableRow*)0 ? last.absoluteFrame() : UXGeom.zero();
        ck(last != (UXTableRow*)0 && table.rowAtWindowY((i16)((i32)la.y + (i32)ROW_H / (i32)2)) == (i32)NROWS - (i32)1, "a press on it is a press on row 19,999");
        ck(table.rows.count() <= (u32)UX_TABLE_ROWS_MOST, "...with no more row objects than before");
        ck(self.shownRow((i32)5) == (UXTableRow*)0 && table.isRowSelected((i32)5), "row 5 is out of sight and still selected");

        table.scrollRowToVisible((i32)0);
        win.displayAll();
        UXTableRow* r5 = self.shownRow((i32)5);
        ck(r5 != (UXTableRow*)0 && self.textIs(r5, (i32)5) && win.tree.selectedOf(r5.index), "back at the top: row 5 shows its text and its selection again");

        // what began before a reload does nothing after it
        UXTableRowDrag* d = new UXTableRowDrag();
        d.table = table;
        d.row = (i32)7;
        d.reloads = table.reloads;
        i32 asked = table.nativeSwipeCount((i32)7, (i32)0);
        data.count = (i32)100;
        table.clearNativeSelectionPush();
        table.reloadData();
        ck(table.nativeSelectionNeedsPush(), "a reload that drops a selection tells a native list (it would keep the old row highlighted)");
        ck(d.gone() && d.dragData((u8*)"text/plain") == (u8*)0, "a row drag that began before reloadData carries nothing after it");
        ck(table.swipeAsked != table.reloads, "...and a swipe asked for before it is not chosen after it");
        ck(table.rowCount() == (i32)100 && !table.isRowSelected((i32)5), "reloadData: the new count, no selection");

        Stdio.printf(gFails == (i32)0 ? "PASS: a long table on GEM, its rows recycled\n" : "FAIL: %d check(s)\n", gFails);
        a.stop();
        return (i32)0;
        }
    }

void main(void)
    {
    if (!UXBoot.ensureWindowServer())
        {
        Stdio.printf("no gemd\n");
        return;
        }
    gDriver = new UXGemDriver();
    UXApplication* app = new UXApplication();
    app.setDelegate(new Controller());
    app.run();
    }
