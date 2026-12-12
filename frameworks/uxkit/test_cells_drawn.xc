// test_cells_drawn.xc — UXTableView's per-row heights, custom cell views and styled cells, as the
// toolkit draws them (AppKit headless, where no native table is made): each row's top and height,
// the document's height, the row under a point, a cell's view reused across reloads, and the pixels
// of a mail-like row (an unread dot, a bold sender) and a styled cell.
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXTableView.xc"
#import "UXOutlineView.xc"
#import "UXTextStyle.xc"
#import "AttributedString.xc"

i32 ux_ak_pixel(i32 handle, i32 x, i32 y);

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
// An outline whose rows take their heights from the items: a heading 24 tall, its children 40.
class Folders : Object<UXOutlineDataSource>
    {
    Object* root;
    Object* kidA;
    Object* kidB;
    void init(void)
        {
        root = new Object();
        kidA = new Object();
        kidB = new Object();
        }
    i32 numberOfChildren(UXOutlineView* o, Object* item)
        {
        return item == (Object*)0 ? (i32)1 : (item == root ? (i32)2 : (i32)0);
        }
    Object* childOfItem(UXOutlineView* o, Object* item, i32 i)
        {
        return item == (Object*)0 ? root : (i == (i32)0 ? kidA : kidB);
        }
    bool isExpandable(UXOutlineView* o, Object* item)
        {
        return item == root;
        }
    u8* valueForItem(UXOutlineView* o, Object* item, i32 col)
        {
        return (u8*)"x";
        }
    i16 heightOfItem(UXOutlineView* o, Object* item)
        {
        return item == root ? (i16)24 : (i16)40;
        }
    }

void main(void)
    {
    UXAppKitDriver* d = new UXAppKitDriver();
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    if (!d.boot(&sw, &sh))
        {
        Stdio.printf("FAIL: boot\n");
        return;
        }
    Inbox* ib = new Inbox();
    UXTableView* tv = new UXTableView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Inbox", UXGeom.make((i16)40, (i16)40, (i16)320, (i16)200), tv);
    tv.addColumn((u8*)"", (i16)200);
    tv.addColumn((u8*)"", (i16)120);
    tv.setShowsHeader(false);
    tv.setDataSource(ib);
    tv.reloadData();
    win.displayAll();

    ck(tv.rowTop((i32)0) == (i32)0 && tv.rowTop((i32)1) == (i32)48 && tv.rowTop((i32)2) == (i32)78, "rows stack at their own heights: 0, 48, 78");
    ck(tv.rowHeightAt((i32)1) == (i32)30 && tv.documentHeight() == (i32)126, "  row 1 is 30 tall, the document 126");
    ck(tv.rowAtContentY((i32)47) == (i32)0 && tv.rowAtContentY((i32)48) == (i32)1 && tv.rowAtContentY((i32)100) == (i32)2,
       "the row under a point follows the heights");
    UXTableRow* r1 = (UXTableRow* ?)tv.rows.get((u16)1);
    ck(r1.frame().y == (i16)48 && r1.frame().h == (i16)30, "row 1's view sits at 48, 30 tall");
    UXTableCell* c0 = (UXTableCell* ?)r1.subviews.get((u16)0);
    UXTableCell* c1 = (UXTableCell* ?)r1.subviews.get((u16)1);
    ck(c0.custom != (UXView*)0 && c0.custom.frame().h == (i16)30, "column 0 holds the data source's view, filling the cell");
    ck(c1.custom == (UXView*)0 && c1.rich != (AttributedString*)0, "column 1 holds the styled text");
    ck(ib.views == (i32)3, "one view per row was made");
    MailRow* keep = (MailRow* ?)c0.custom;
    tv.reloadData();
    ck(c0.custom == (UXView*)keep && ib.views == (i32)3 && keep.fills >= (i32)2, "a reload hands each cell its view back to reuse");

    win.displayAll();
    win.display();
    i32 h = win.handle;
    ck(blue(ux_ak_pixel(h, (i32)10, (i32)14)), "Alice's row shows the unread dot");
    ck(!blue(ux_ak_pixel(h, (i32)10, (i32)62)), "Bob's (read) row shows none");
    bool ink = false;
    for (i32 x = (i32)22; x < (i32)70 && !ink; x = x + (i32)1)
        {
        for (i32 y = (i32)6; y < (i32)20 && !ink; y = y + (i32)1)
            {
            ink = dark(ux_ak_pixel(h, x, y));
            }
        }
    ck(ink, "the sender is drawn in the row");
    bool rich = false;
    for (i32 x = (i32)204; x < (i32)300 && !rich; x = x + (i32)1)
        {
        for (i32 y = (i32)2; y < (i32)46 && !rich; y = y + (i32)1)
            {
            rich = dark(ux_ak_pixel(h, x, y));
            }
        }
    ck(rich, "the styled cell's text is drawn");
    Folders* fd = new Folders();
    UXOutlineView* ov = new UXOutlineView();
    UXWindow* w2 = new UXWindow();
    w2.open((u8*)"Folders", UXGeom.make((i16)40, (i16)260, (i16)200, (i16)160), ov);
    ov.addColumn((u8*)"", (i16)200);
    ov.setOutlineSource(fd);
    ov.setExpanded(fd.root, true);
    ov.reloadData();
    ck(ov.rowTop((i32)1) == (i32)24 && ov.rowTop((i32)2) == (i32)64 && ov.documentHeight() == (i32)104,
       "an outline takes its rows' heights from the items (heightOfItem)");
    // icons after a cell's text
    gLamp = redSquare();
    Marks* mk = new Marks();
    UXTableView* mt = new UXTableView();
    UXWindow* w3 = new UXWindow();
    w3.open((u8*)"Marks", UXGeom.make((i16)40, (i16)300, (i16)320, (i16)120), mt);
    mt.addColumn((u8*)"", (i16)300);
    mt.setShowsHeader(false);
    mt.setDataSource(mk);
    mt.reloadData();
    w3.displayAll();
    UXTableCell* i0 = mt.shadowCell((i32)0, (i32)0);
    UXTableCell* i1 = mt.shadowCell((i32)1, (i32)0);
    ck(i0 != (UXTableCell*)0 && (UXIconCellView* ?)i0.custom != (UXIconCellView*)0, "a cell with icons is drawn by the toolkit (its text and icons)");
    ck(i1 != (UXTableCell*)0 && i1.custom == (UXView*)0, "...a cell with none keeps its plain text");
    bool lamp0 = false;
    bool lamp1 = false;
    i32 rh = mt.rowHeightAt((i32)0);
    for (i32 x = (i32)20; x < (i32)300; x = x + (i32)1)
        {
        lamp0 = lamp0 || reddish(ux_ak_pixel(w3.handle, x, rh / (i32)2));
        lamp1 = lamp1 || reddish(ux_ak_pixel(w3.handle, x, rh + rh / (i32)2));
        }
    ck(lamp0, "the app's picture (the red lamp) is drawn after the text");
    ck(!lamp1, "...and not in the row without icons");
    u8* said = mt.nativeCellAccessibility((i32)0, (i32)0);
    Stdio.printf("  (read: %s)\n", said != (u8*)0 ? said : (u8*)"-");
    ck(said != (u8*)0 && String.withCString(said).equals(String.withCString((u8*)"Alice, Lamp lit, Locked")),
       "the cell is read as its text and the icons' words");
    Stdio.printf(gFails == (i32)0 ? "PASS: table cells (drawn)\n" : "FAIL: %d check(s)\n", gFails);
    }
