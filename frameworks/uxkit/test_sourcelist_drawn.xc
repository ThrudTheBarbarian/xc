// test_sourcelist_drawn.xc — UXOutlineView's source-list look, as the toolkit draws it (AppKit
// headless, where no native outline is made): the sidebar tint, taller rows, a group heading that a
// click opens and closes but never selects, the rounded selection, and a badge pill; and the model
// answers (badge, group, icon) a native outline reads.
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXOutlineView.xc"
#import "UXEvent.xc"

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
    return dr <= 6 && dr >= -6 && dg <= 6 && dg >= -6 && db <= 6 && db >= -6;
    }

class Box : Object
    {
    u8* name;
    u8* badge;
    u8* icon;
    bool group;
    Array* kids;
    void init(void)
        {
        name = (u8*)"";
        badge = (u8*)0;
        icon = (u8*)0;
        group = false;
        kids = new Array();
        }
    }
Box* box(u8* name, u8* badge, u8* icon, bool group)
    {
    Box* b = new Box();
    b.name = name;
    b.badge = badge;
    b.icon = icon;
    b.group = group;
    return b;
    }
class Sidebar : Object<UXOutlineDataSource>
    {
    Box* root;
    void init(void)
        {
        root = new Box();
        }
    i32 numberOfChildren(UXOutlineView* o, Object* item)
        {
        Box* n = item == (Object*)0 ? root : (Box* ?)item;
        return (i32)n.kids.count();
        }
    Object* childOfItem(UXOutlineView* o, Object* item, i32 i)
        {
        Box* n = item == (Object*)0 ? root : (Box* ?)item;
        return n.kids.get((u16)i);
        }
    bool isExpandable(UXOutlineView* o, Object* item)
        {
        return ((Box* ?)item).kids.count() > (u16)0;
        }
    u8* valueForItem(UXOutlineView* o, Object* item, i32 col)
        {
        return ((Box* ?)item).name;
        }
    u8* badgeForItem(UXOutlineView* o, Object* item)
        {
        return ((Box* ?)item).badge;
        }
    bool isGroupItem(UXOutlineView* o, Object* item)
        {
        return ((Box* ?)item).group;
        }
    u8* iconForItem(UXOutlineView* o, Object* item)
        {
        return ((Box* ?)item).icon;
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
    Sidebar* sb = new Sidebar();
    Box* mail = box((u8*)"Mailboxes", (u8*)0, (u8*)0, true);
    mail.kids.add(box((u8*)"Inbox", (u8*)"12", (u8*)"folder", false));
    mail.kids.add(box((u8*)"Sent", (u8*)"", (u8*)"folder", false));
    mail.kids.add(box((u8*)"Drafts", (u8*)0, (u8*)0, false));
    sb.root.kids.add(mail);

    UXOutlineView* ov = new UXOutlineView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Sidebar", UXGeom.make((i16)40, (i16)40, (i16)220, (i16)200), ov);
    ov.addColumn((u8*)"", (i16)220);
    ov.setOutlineSource(sb);
    ov.setSourceList(true);
    ov.reloadData();
    win.displayAll();
    ov.setExpanded(mail, true);
    ov.reloadData();
    ov.selectRow((i32)2); // Sent

    // the model
    ck(ov.rowHeightValue() == (i16)24, "source list: rows are 24 tall");
    ck(ov.visibleCount() == (i32)4, "the group opens to its three mailboxes");
    ck(ov.isGroupRow((i32)0) && !ov.isGroupRow((i32)1), "row 0 is the group heading");
    ck(ov.rowBadge((i32)1) != (u8*)0 && UXIcon.same(ov.rowBadge((i32)1), (u8*)"12"), "Inbox's badge is 12");
    ck(ov.rowBadge((i32)2) == (u8*)0, "an empty badge is no badge");
    ck(ov.rowIcon((i32)1) != (u8*)0 && ov.rowIcon((i32)3) == (u8*)0, "icons as the data source says");
    ck(ov.nativeIsSourceList() == (i32)1 && ov.nativeItemIsGroup((pointer)mail) == (i32)1, "the native answers agree");

    win.displayAll();
    win.display();
    i32 h = win.handle;
    // (sRGB readback: the tint 236,236,238 reads as e7e7ea, the selection 205,205,210 as c2c2c8,
    // the badge 196,196,200 as b7b7bc)
    ck(near(ux_ak_pixel(h, (i32)200, (i32)12), (i32)0xe7, (i32)0xe7, (i32)0xea), "the sidebar tint, no header strip");
    ck(near(ux_ak_pixel(h, (i32)200, (i32)22), (i32)0xe7, (i32)0xe7, (i32)0xea), "the group row is the full 24 tall");
    ck(near(ux_ak_pixel(h, (i32)200, (i32)30), (i32)0xb7, (i32)0xb7, (i32)0xbc), "Inbox has its badge pill at the right");
    ck(!near(ux_ak_pixel(h, (i32)200, (i32)38), (i32)0xb7, (i32)0xb7, (i32)0xbc), "  with its count drawn in it");
    ck(near(ux_ak_pixel(h, (i32)10, (i32)58), (i32)0xc2, (i32)0xc2, (i32)0xc8), "Sent is selected: the rounded fill");
    ck(near(ux_ak_pixel(h, (i32)2, (i32)58), (i32)0xe7, (i32)0xe7, (i32)0xea), "  inset from the edge");
    ck(near(ux_ak_pixel(h, (i32)10, (i32)82), (i32)0xe7, (i32)0xe7, (i32)0xea), "Drafts is not selected");
    ck(near(ux_ak_pixel(h, (i32)200, (i32)58), (i32)0xc2, (i32)0xc2, (i32)0xc8), "Sent's empty badge draws no pill");

    // a click on the group heading closes it and selects nothing
    UXOutlineRow* r0 = (UXOutlineRow* ?)ov.rows.get((u16)0);
    UXEvent* e = new UXEvent();
    e.x = (i16)140;
    e.y = (i16)50;
    r0.mouseDown(e);
    ck(ov.visibleCount() == (i32)1, "a click on the group heading closes it");
    ck(!ov.isRowSelected((i32)0), "  and does not select it");
    Stdio.printf(gFails == (i32)0 ? "PASS: source list (drawn)\n" : "FAIL: %d check(s)\n", gFails);
    }
