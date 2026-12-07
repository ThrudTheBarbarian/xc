// test_gtk_sourcelist.xc — UXOutlineView's source-list look on the GTK GtkColumnView: Adwaita's
// navigation-sidebar, the heading styled as one and its row unselectable, each row's symbolic icon
// and its badge as a dim count at the right.
#import <Stdio.xc>
#import "UXGtkDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXOutlineView.xc"
#import "UXEvent.xc"

extern i32 ux_gtk_test_sourcelist_row(i32 handle, i32 node, i32 row, u8* out, i32 cap);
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
    Sidebar* sb = new Sidebar();
    Box* mail = box((u8*)"Mailboxes", (u8*)0, (u8*)0, true);
    mail.kids.add(box((u8*)"Inbox", (u8*)"12", (u8*)"folder", false));
    mail.kids.add(box((u8*)"Sent", (u8*)"", (u8*)"folder", false));
    mail.kids.add(box((u8*)"Drafts", (u8*)0, (u8*)0, false));
    sb.root.kids.add(mail);
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Sidebar", UXGeom.make((i16)0, (i16)0, (i16)260, (i16)240), content);
    app.addWindow(win);
    UXOutlineView* ov = new UXOutlineView();
    content.addSubview(ov, UXGeom.make((i16)10, (i16)10, (i16)240, (i16)220));
    ov.addColumn((u8*)"", (i16)240);
    ov.setOutlineSource(sb);
    ov.setSourceList(true);
    ov.setExpanded(mail, true);
    ov.reloadData();
    win.tree.finalise();
    win.displayAll();
    for (i32 k = (i32)0; k < (i32)20; k = k + (i32)1)
        {
        ux_gtk_pump();
        }
    u8 out[256];
    i32 h = win.handle;
    i32 n = (i32)ov.index;
    ck(ux_gtk_test_sourcelist_row(h, n, (i32)0, &out[0], (i32)256) != (i32)0, "a native GtkColumnView, its heading bound");
    Stdio.printf("  (row 0: %s)\n", &out[0]);
    ck(UXIcon.same(&out[0], (u8*)"sidebar 1 0 Mailboxes||0"), "the heading: the sidebar style, styled as a heading, not selectable");
    ux_gtk_test_sourcelist_row(h, n, (i32)1, &out[0], (i32)256);
    Stdio.printf("  (row 1: %s)\n", &out[0]);
    ck(UXIcon.same(&out[0], (u8*)"sidebar 0 1 Inbox|12|1"), "Inbox: selectable, its icon, its badge 12");
    ux_gtk_test_sourcelist_row(h, n, (i32)3, &out[0], (i32)256);
    Stdio.printf("  (row 3: %s)\n", &out[0]);
    ck(UXIcon.same(&out[0], (u8*)"sidebar 0 1 Drafts||0"), "Drafts: no icon, no badge");
    win.close();
    Stdio.printf(gFails == (i32)0 ? "PASS: source list (GTK)\n" : "FAIL: %d check(s)\n", gFails);
    }
