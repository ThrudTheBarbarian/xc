// test_rsc_submenu.xc — a menu in a resource document with a submenu (UXRsc.loadMenuBar): an item
// object holding items of its own loads as a submenu of them, to any depth, and their action names
// reach the nested items.  Headless.
#import <Stdio.xc>
#import "UXRscModel.xc"
#import "UXRsc.xc"
#import "UXMenu.xc"

i32 gFails;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + (i32)1;
        }
    }
bool same(u8* a, u8* b)
    {
    i32 i = (i32)0;
    while (a[i] != (u8)0 && a[i] == b[i])
        {
        i = i + (i32)1;
        }
    return a[i] == b[i];
    }
UXRscObject* str(u8* text, u8* name)
    {
    UXRscObject* o = UXRscObject.make((i32)UXR_T_STRING, (i32)0, (i32)0, (i32)100, (i32)16);
    o.text = text;
    o.name = name;
    return o;
    }
void main(void)
    {
    UXRscTree* t = new UXRscTree();
    t.kind = (i32)UXR_K_MENU;
    t.root = UXRscObject.make((i32)UXR_T_IBOX, (i32)0, (i32)0, (i32)640, (i32)400);
    UXRscObject* bar = UXRscObject.make((i32)UXR_T_IBOX, (i32)0, (i32)0, (i32)640, (i32)20);
    UXRscObject* title = UXRscObject.make((i32)UXR_T_TITLE, (i32)0, (i32)0, (i32)80, (i32)20);
    title.text = (u8*)"Message";
    bar.addChild(title);
    UXRscObject* active = UXRscObject.make((i32)UXR_T_IBOX, (i32)0, (i32)20, (i32)640, (i32)380);
    UXRscObject* dd = UXRscObject.make((i32)UXR_T_BOX, (i32)0, (i32)20, (i32)200, (i32)200);
    dd.addChild(str((u8*)"Mark Read", (u8*)"markRead"));
    UXRscObject* snooze = str((u8*)"Snooze", (u8*)0);
    snooze.addChild(str((u8*)"Later Today", (u8*)"snoozeLater"));
    UXRscObject* more = str((u8*)"More", (u8*)0);
    more.addChild(str((u8*)"Custom", (u8*)"snoozeCustom"));
    snooze.addChild(more);
    dd.addChild(snooze);
    dd.addChild(str((u8*)"-", (u8*)0));
    dd.addChild(str((u8*)"Archive", (u8*)"archive"));
    active.addChild(dd);
    t.root.addChild(bar);
    t.root.addChild(active);
    UXRscDoc* doc = new UXRscDoc();
    doc.addTree(t);
    UXMenuBar* mb = UXRsc.loadMenuBar(doc, (i32)0);
    ck(mb != (UXMenuBar*)0, (u8*)"the menu tree loads");
    UXMenu* m = (UXMenu* ?)mb.menus.get((u32)0);
    ck(m.items.count() == (u32)4, (u8*)"Message holds Mark Read, Snooze, a separator and Archive");
    UXMenuItem* sn = (UXMenuItem* ?)m.items.get((u32)1);
    ck(sn.submenu() != (UXMenu*)0 && same(sn.title, (u8*)"Snooze") && sn.submenu().items.count() == (u32)2,
       (u8*)"Snooze, an item holding items, is a submenu of Later Today and More");
    UXMenuItem* mo = (UXMenuItem* ?)sn.submenu().items.get((u32)1);
    ck(mo.submenu() != (UXMenu*)0 && mo.submenu().items.count() == (u32)1, (u8*)"...and More inside it one of Custom (two levels)");
    ck(mb.itemNamed((u8*)"snoozeCustom") != (UXMenuItem*)0 && same(mb.itemNamed((u8*)"snoozeCustom").title, (u8*)"Custom"),
       (u8*)"the nested item carries its action name");
    ck(((UXMenuItem* ?)m.items.get((u32)0)).submenu() == (UXMenu*)0, (u8*)"an item without children is an item");
    Stdio.printf(gFails == (i32)0 ? "PASS: submenus from a resource document\n" : "FAIL: %d\n", gFails);
    }
