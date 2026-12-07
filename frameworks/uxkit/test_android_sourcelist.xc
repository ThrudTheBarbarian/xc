// test_android_sourcelist.xc — UXOutlineView's source-list look on the Android ListView: the heading
// small and grey and never selected, each row's icon and its badge as a grey count at the right.
#import <Stdio.xc>
#import "UXAndroidDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXOutlineView.xc"
#import "UXEvent.xc"

extern i32 ux_and_test_sourcelist_row(i32 handle, i32 node, i32 row, u8* out, i32 cap);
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

UXWindow* gWin;
UXOutlineView* gOv;
Sidebar* gSb;

void finish(void)
    {
    ux_and_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }
void nativeChecks(void)
    {
    u8 out[256];
    i32 h = gWin.handle;
    i32 n = (i32)gOv.index;
    ck(ux_and_test_sourcelist_row(h, n, (i32)0, &out[0], (i32)256) != (i32)0, "a native ListView was made");
    Stdio.printf("  (row 0: %s)\n", &out[0]);
    ck(UXIcon.same(&out[0], (u8*)"1 0 Mailboxes||0"), "the heading: small and grey, not selectable");
    ux_and_test_sourcelist_row(h, n, (i32)1, &out[0], (i32)256);
    Stdio.printf("  (row 1: %s)\n", &out[0]);
    ck(UXIcon.same(&out[0], (u8*)"0 1 Inbox|12|1"), "Inbox: selectable, its symbol, its badge 12");
    ux_and_test_sourcelist_row(h, n, (i32)3, &out[0], (i32)256);
    Stdio.printf("  (row 3: %s)\n", &out[0]);
    ck(UXIcon.same(&out[0], (u8*)"0 1 Drafts||0"), "Drafts: no symbol, no badge");
    Stdio.printf(gFails == (i32)0 ? "PASS: source list (Android)\n" : "FAIL: %d check(s)\n", gFails);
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
    gSb = new Sidebar();
    Box* mail = box((u8*)"Mailboxes", (u8*)0, (u8*)0, true);
    mail.kids.add(box((u8*)"Inbox", (u8*)"12", (u8*)"folder", false));
    mail.kids.add(box((u8*)"Sent", (u8*)"", (u8*)"folder", false));
    mail.kids.add(box((u8*)"Drafts", (u8*)0, (u8*)0, false));
    gSb.root.kids.add(mail);
    gOv = new UXOutlineView();
    UXView* content = new UXView();
    gWin = new UXWindow();
    gWin.open((u8*)"Sidebar", UXGeom.make((i16)0, (i16)0, (i16)sw, (i16)sh), content);
    app.addWindow(gWin);
    content.addSubview(gOv, UXGeom.make((i16)0, (i16)60, (i16)sw, (i16)400));
    gOv.addColumn((u8*)"", (i16)sw);
    gOv.setOutlineSource(gSb);
    gOv.setSourceList(true);
    gOv.setExpanded(mail, true);
    gOv.reloadData();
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
