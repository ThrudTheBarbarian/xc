// test_android_cells.xc — UXTableView's per-row heights, custom cell views and styled cells on the native
// ListView: a column with a view or styled text is drawn by the toolkit in its cell, a plain one keeps its
// text, the rows take their own heights, and the cell shows the view's pixels (the unread dot).
#import <Stdio.xc>
#import "UXAndroidDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXTableView.xc"
#import "UXOutlineView.xc"
#import "UXTextStyle.xc"
#import "AttributedString.xc"

extern i32 ux_and_test_table_cell(i32 handle, i32 node, i32 row, i32 col, u8* out, i32 cap);
extern i32 ux_and_test_table_row_height(i32 handle, i32 node, i32 row);
extern i32 ux_and_test_table_cell_pixel(i32 handle, i32 node, i32 row, i32 col, i32 x, i32 y);
extern void ux_and_set_entry(pointer fn);
extern void ux_and_shell_run(void);
extern void ux_and_quit(i32 rc);
extern void ux_and_test_watchdog(i32 ms, i32 rc);
extern void ux_and_test_call_later(pointer fn, i32 ms);

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
bool near(i32 c, i32 r, i32 g, i32 b)
    {
    i32 dr = ((c >> 16) & 255) - r;
    i32 dg = ((c >> 8) & 255) - g;
    i32 db = (c & 255) - b;
    return dr <= 24 && dr >= -24 && dg <= 24 && dg >= -24 && db <= 24 && db >= -24;
    }
// clearly blue (the dot; sRGB readback shifts the exact value)
bool blue(i32 c)
    {
    return (c & 255) > 200 && ((c >> 16) & 255) < 60 && ((c >> 8) & 255) < 160;
    }
bool dark(i32 c)
    {
    return ((c >> 16) & 255) < 120 && ((c >> 8) & 255) < 120 && (c & 255) < 120;
    }

// A mail row: an unread dot at the left, the sender in bold, the subject beneath.
class MailRow : UXView
    {
    u8* sender;
    u8* subject;
    bool unread;
    i32 fills; // how often the data source filled it (reuse)
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        UXRect b = self.bounds();
        g.fillRectRGB(b, (i32)255, (i32)255, (i32)255);
        if (unread)
            {
            g.fillRectRGB(UXGeom.make((i16)6, (i16)10, (i16)8, (i16)8), (i32)0, (i32)122, (i32)255);
            }
        g.drawTextFontRGBA(sender, (i16)22, (i16)4, (u8*)0, (i32)14, (i32)UXWEIGHT_BOLD, false, (i32)0, (i32)0, (i32)0, (i32)255);
        g.drawTextFontRGBA(subject, (i16)22, (i16)24, (u8*)0, (i32)12, (i32)UXWEIGHT_NORMAL, false, (i32)90, (i32)90, (i32)90, (i32)255);
        }
    }

class Inbox : Object<UXTableDataSource>
    {
    i32 views; // how many views it made
    i32 numberOfRows(UXTableView* t)
        {
        return (i32)3;
        }
    u8* valueForCell(UXTableView* t, i32 row, i32 col)
        {
        return (u8*)"plain";
        }
    i16 heightOfRow(UXTableView* t, i32 row)
        {
        return row == (i32)1 ? (i16)30 : (i16)48;
        }
    UXView* viewForCell(UXTableView* t, i32 row, i32 col, UXView* reuse)
        {
        if (col != (i32)0)
            {
            return (UXView*)0;
            }
        MailRow* m = (MailRow* ?)reuse;
        if (m == (MailRow*)0)
            {
            m = new MailRow();
            views = views + (i32)1;
            }
        m.sender = row == (i32)0 ? (u8*)"Alice" : (row == (i32)1 ? (u8*)"Bob" : (u8*)"Carol");
        m.subject = (u8*)"Quarterly report";
        m.unread = row != (i32)1;
        m.fills = m.fills + (i32)1;
        return m;
        }
    AttributedString* attributedValueForCell(UXTableView* t, i32 row, i32 col)
        {
        if (col != (i32)1)
            {
            return (AttributedString*)0;
            }
        AttributedString* as = AttributedString.withString(String.withCString((u8*)"Today 09:41"));
        UXTextStyle.setBold(as, true, (i32)0, (i32)5);
        return as;
        }
    }

UXWindow* gWin;
UXTableView* gTv;
Inbox* gIb;

// A list whose first row has icons after its text (iconsForCell): a picture of the app's own (a red
// lamp) and a named one (a lock), each with its words; the second row has none.
UXImage* gLamp;
class Marks : Object<UXTableDataSource>
    {
    i32 numberOfRows(UXTableView* t) { return (i32)2; }
    u8* valueForCell(UXTableView* t, i32 row, i32 col) { return row == (i32)0 ? (u8*)"Alice" : (u8*)"Bob"; }
    Array<UXCellIcon>* iconsForCell(UXTableView* t, i32 row, i32 col)
        {
        Array<UXCellIcon>* a = new Array();
        if (row == (i32)0)
            {
            a.add(UXCellIcon.withImage(gLamp, (u8*)"Lamp lit"));
            a.add(UXCellIcon.named((u8*)"lock", (u8*)"Locked"));
            }
        return a;
        }
    }
UXImage* redSquare(void)
    {
    UXImage* im = UXImage.make((i32)16, (i32)16);
    for (i32 i = (i32)0; i < (i32)256; i = i + (i32)1)
        {
        im.px[i] = (u32)$FFE02020;
        }
    return im;
    }
bool reddish(i32 c)
    {
    return ((c >> 16) & 255) > 180 && ((c >> 8) & 255) < 90 && (c & 255) < 90;
    }
Marks* gMarks; // the table holds its data source weakly
UXTableView* gMt;
void finish(void)
    {
    ux_and_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }
void nativeChecks(void)
    {
    i32 h = gWin.handle;
    i32 n = (i32)gTv.index;
    u8 out[128];
    ck(ux_and_test_table_cell(h, n, (i32)0, (i32)0, &out[0], (i32)128) != (i32)0 && UXIcon.same(&out[0], (u8*)"draw"),
       "a column with a view is drawn by the toolkit in its cell");
    ux_and_test_table_cell(h, n, (i32)0, (i32)1, &out[0], (i32)128);
    ck(UXIcon.same(&out[0], (u8*)"draw"), "a styled column is drawn the same way");
    ux_and_test_table_cell(h, n, (i32)0, (i32)2, &out[0], (i32)128);
    ck(UXIcon.same(&out[0], (u8*)"plain"), "a plain column keeps its text");
    ck(ux_and_test_table_row_height(h, n, (i32)0) == (i32)48 && ux_and_test_table_row_height(h, n, (i32)1) == (i32)30,
       "the rows take their own heights (48, 30)");
    ck(blue(ux_and_test_table_cell_pixel(h, n, (i32)0, (i32)0, (i32)10, (i32)14)), "Alice's cell shows the unread dot");
    ck(!blue(ux_and_test_table_cell_pixel(h, n, (i32)1, (i32)0, (i32)10, (i32)14)), "Bob's shows none");
    // icons after a cell's text, in the native table's own cells
    i32 mn = (i32)gMt.index;
    u8 mo[128];
    ck(ux_and_test_table_cell(h, mn, (i32)0, (i32)0, &mo[0], (i32)128) != (i32)0 && UXIcon.same(&mo[0], (u8*)"draw"),
       "a cell with icons is drawn by the toolkit in its cell");
    ux_and_test_table_cell(h, mn, (i32)1, (i32)0, &mo[0], (i32)128);
    ck(UXIcon.same(&mo[0], (u8*)"Bob"), "...a cell with none keeps its label");
    bool lamp0 = false;
    bool lamp1 = false;
    for (i32 x = (i32)20; x < (i32)280; x = x + (i32)2)
        {
        lamp0 = lamp0 || reddish(ux_and_test_table_cell_pixel(h, mn, (i32)0, (i32)0, x, (i32)12));
        lamp1 = lamp1 || reddish(ux_and_test_table_cell_pixel(h, mn, (i32)1, (i32)0, x, (i32)12));
        }
    ck(lamp0, "the app's picture (the red lamp) is drawn after the text");
    ck(!lamp1, "...and not in the row without icons");
    u8* said = gMt.nativeCellAccessibility((i32)0, (i32)0);
    ck(said != (u8*)0 && String.withCString(said).equals(String.withCString((u8*)"Alice, Lamp lit, Locked")),
       "the cell is read as its text and the icons' words");
    Stdio.printf(gFails == (i32)0 ? "PASS: table cells (Android)\n" : "FAIL: %d check(s)\n", gFails);
    ux_and_test_call_later((pointer)&finish, (i32)300);
    }
void testBody(void)
    {
    ux_and_test_watchdog((i32)30000, (i32)2);
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.running = true;
    gApp = app;
    gIb = new Inbox();
    gTv = new UXTableView();
    UXView* content = new UXView();
    gWin = new UXWindow();
    gWin.open((u8*)"Inbox", UXGeom.make((i16)0, (i16)0, (i16)sw, (i16)sh), content);
    app.addWindow(gWin);
    content.addSubview(gTv, UXGeom.make((i16)0, (i16)60, (i16)sw, (i16)400));
    gTv.addColumn((u8*)"", (i16)200);
    gTv.addColumn((u8*)"", (i16)100);
    gTv.addColumn((u8*)"", (i16)60);
    gTv.setShowsHeader(false);
    gTv.setDataSource(gIb);
    gTv.reloadData();
    gLamp = redSquare();
    gMarks = new Marks();
    gMt = new UXTableView();
    content.addSubview(gMt, UXGeom.make((i16)0, (i16)470, (i16)300, (i16)100));
    gMt.addColumn((u8*)"", (i16)300);
    gMt.setShowsHeader(false);
    gMt.setDataSource(gMarks);
    gMt.reloadData();
    gWin.tree.finalise();
    gWin.displayAll();
    ux_and_test_call_later((pointer)&nativeChecks, (i32)1500);
    }
void main(void)
    {
    gDriver = new UXAndroidDriver();
    ux_and_set_entry((pointer)&testBody);
    ux_and_shell_run();
    }
