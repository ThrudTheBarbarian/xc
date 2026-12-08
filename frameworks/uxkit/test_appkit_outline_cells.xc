// test_appkit_outline_cells.xc — UXOutlineView's per-item heights and custom cell views on the native
// NSOutlineView: a mailbox tree whose messages draw their own rows (the unread dot) at their own heights
// under a plain mailbox row, the cells self-drawn by the toolkit, the mailbox's a label.
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXOutlineView.xc"

void ux_ak_set_capture(i32 on);
i32 ux_ak_test_table_cell(i32 handle, i32 node, i32 row, i32 col, u8* out, i32 cap);
i32 ux_ak_test_table_row_height(i32 handle, i32 node, i32 row);
i32 ux_ak_test_table_cell_pixel(i32 handle, i32 node, i32 row, i32 col, i32 x, i32 y);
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
    return (c & 255) > 200 && ((c >> 16) & 255) < 110 && ((c >> 8) & 255) < 180; // sRGB readback: 0,122,255 comes back near 65,143,248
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

class Msg : Object
    {
    u8* sender;
    bool unread;
    }
class Box : Object
    {
    u8* name;
    Array<Msg>* msgs;
    }
class Tree : Object<UXOutlineDataSource>
    {
    Box* inbox;
    void init(void)
        {
        inbox = new Box();
        inbox.name = (u8*)"Inbox";
        inbox.msgs = new Array();
        Msg* a = new Msg();
        a.sender = (u8*)"Alice";
        a.unread = true;
        Msg* b = new Msg();
        b.sender = (u8*)"Bob";
        b.unread = false;
        inbox.msgs.add(a);
        inbox.msgs.add(b);
        }
    i32 numberOfChildren(UXOutlineView* o, Object* item)
        {
        if (item == (Object*)0) { return (i32)1; }
        return item == (Object*)inbox ? (i32)inbox.msgs.count() : (i32)0;
        }
    Object* childOfItem(UXOutlineView* o, Object* item, i32 i)
        {
        if (item == (Object*)0) { return (Object*)inbox; }
        return inbox.msgs.get((u16)i);
        }
    bool isExpandable(UXOutlineView* o, Object* item) { return item == (Object*)inbox; }
    u8* valueForItem(UXOutlineView* o, Object* item, i32 col)
        {
        return item == (Object*)inbox ? inbox.name : ((Msg* ?)item).sender;
        }
    i16 heightOfItem(UXOutlineView* o, Object* item)
        {
        return item == (Object*)inbox ? (i16)24 : (i16)48;
        }
    UXView* viewForItem(UXOutlineView* o, Object* item, i32 col, UXView* reuse)
        {
        Msg* m = (Msg* ?)item;
        if (m == (Msg*)0)
            {
            return (UXView*)0; // the mailbox: its plain label
            }
        MailRow* v = (MailRow* ?)reuse;
        if (v == (MailRow*)0)
            {
            v = new MailRow();
            }
        v.sender = m.sender;
        v.subject = (u8*)"Hello";
        v.unread = m.unread;
        return v;
        }
    }
Tree* gTree;
void main(void)
    {
    ux_ak_set_capture((i32)1);
    UXAppKitDriver* d = new UXAppKitDriver();
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    d.boot(&sw, &sh);
    gTree = new Tree();
    UXOutlineView* ov = new UXOutlineView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Mail", UXGeom.make((i16)40, (i16)40, (i16)360, (i16)240), ov);
    ov.addColumn((u8*)"", (i16)300);
    ov.setOutlineSource(gTree);
    ov.reloadData();
    ov.setExpanded((Object*)gTree.inbox, true);
    ov.reloadData();
    win.displayAll();
    i32 h = win.handle;
    i32 n = (i32)ov.index;
    u8 out[128];
    ux_ak_test_table_cell(h, n, (i32)0, (i32)0, &out[0], (i32)128);
    Stdio.printf("  (row 0: %s)\n", &out[0]);
    ck(UXIcon.same(&out[0], (u8*)"Inbox"), "the mailbox is a native label");
    ux_ak_test_table_cell(h, n, (i32)1, (i32)0, &out[0], (i32)128);
    ck(UXIcon.same(&out[0], (u8*)"draw"), "a message with a view is a self-drawn native cell");
    i32 h0 = ux_ak_test_table_row_height(h, n, (i32)0);
    i32 h1 = ux_ak_test_table_row_height(h, n, (i32)1);
    Stdio.printf("  (native rows %d and %d tall)\n", h0, h1);
    ck(h0 >= (i32)24 && h0 <= (i32)26 && h1 >= (i32)48 && h1 <= (i32)50, "the rows take their own heights (24, 48)");
    ck(blue(ux_ak_test_table_cell_pixel(h, n, (i32)1, (i32)0, (i32)10, (i32)14)), "Alice's cell shows the unread dot");
    ck(!blue(ux_ak_test_table_cell_pixel(h, n, (i32)2, (i32)0, (i32)10, (i32)14)), "Bob's shows none");
    // the user opening the mailbox in the native outline: the messages come in drawn, at their heights
    ov.setExpanded((Object*)gTree.inbox, false);
    ov.reloadData();
    win.displayAll();
    ux_ak_test_outline_native_expand(h, n, (i32)0);
    win.displayAll();
    ux_ak_test_table_cell(h, n, (i32)1, (i32)0, &out[0], (i32)128);
    ck(UXIcon.same(&out[0], (u8*)"draw") && ux_ak_test_table_row_height(h, n, (i32)1) >= (i32)48,
       "opened by the user, the messages come in self-drawn at their own heights");
    ck(blue(ux_ak_test_table_cell_pixel(h, n, (i32)1, (i32)0, (i32)10, (i32)14)), "...Alice's with her dot");
    Stdio.printf(gFails == (i32)0 ? "PASS: outline cells (AppKit)\n" : "FAIL: %d check(s)\n", gFails);
    }
