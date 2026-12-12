// test_gtk_table_keys.xc — keys at GTK's native column views reach the toolkit first, in the capture phase:
// the delegate's tableKey (an outline source's outlineKey), then a subclass's keyDown; a key nobody takes
// is left to GTK.  And scrollRowToVisible on the native table.  (GTK 4's column view has no type-ahead.)
#import <Stdio.xc>
#import "UXGtkDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXTableView.xc"
#import "UXOutlineView.xc"
extern i32 ux_gtk_test_table_key(i32 handle, i32 node, i32 kv, i32 shift);
extern void ux_gtk_test_table_scroll(i32 handle, i32 node, i32* value, i32* page, i32* upper);
extern void ux_gtk_test_menu_pick(i32 i);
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
i32 gKey;      // the last key the app's hook saw
i32 gTaken;    // keys the app's hook took
i32 gSubKeys;  // keys the subclass's keyDown took
i32 gMenuFired;
// the app's hook takes J, K, E, # and Delete/Backspace; declines everything else
bool takes(i32 k)
    {
    return k == (i32)106 || k == (i32)107 || k == (i32)101 || k == (i32)35 || k == (i32)$537F || k == (i32)$0E08;
    }
class Ctl : Object<UXTableDelegate>
    {
    bool tableKey(UXTableView* t, UXEvent* e)
        {
        gKey = (i32)e.key;
        if (takes((i32)e.key))
            {
            gTaken = gTaken + (i32)1;
            return true;
            }
        return false;
        }
    void onMenu(UXMenuItem* it)
        {
        gMenuFired = gMenuFired + (i32)1;
        }
    }
Ctl* gCtl;
// a subclass that takes X in its own keyDown
class KeyTable : UXTableView
    {
    void keyDown(UXEvent* e)
        {
        if (e.key == (u16)120)
            {
            gSubKeys = gSubKeys + (i32)1;
            return;
            }
        super.keyDown(e);
        }
    }
class Src : Object<UXTableDataSource>
    {
    i32 numberOfRows(UXTableView* t) { return (i32)100; }
    u8* valueForCell(UXTableView* t, i32 row, i32 col) { return row == (i32)60 ? (u8*)"Zebra" : (u8*)"Mail"; }
    UXMenu* menuForRow(UXTableView* t, i32 row)
        {
        UXMenu* m = new UXMenu();
        m.addItem((u8*)"Archive", &gCtl.onMenu);
        return m;
        }
    }
class Folder : Object
    {
    u8* name;
    }
Folder* gAccount;
Folder* gInbox;
Folder* gSent;
i32 gOutlineKey;
class Tree : Object<UXOutlineDataSource>
    {
    i32 numberOfChildren(UXOutlineView* o, Object* item) { return item == (Object*)0 ? (i32)1 : (item == (Object*)gAccount ? (i32)2 : (i32)0); }
    Object* childOfItem(UXOutlineView* o, Object* item, i32 i)
        {
        if (item == (Object*)0)
            {
            return (Object*)gAccount;
            }
        return i == (i32)0 ? (Object*)gInbox : (Object*)gSent;
        }
    bool isExpandable(UXOutlineView* o, Object* item) { return item == (Object*)gAccount; }
    u8* valueForItem(UXOutlineView* o, Object* item, i32 col) { return ((Folder* ?)item).name; }
    bool outlineKey(UXOutlineView* o, UXEvent* e)
        {
        if (e.key == (u16)106)
            {
            gOutlineKey = gOutlineKey + (i32)1;
            return true;
            }
        return false;
        }
    }
Src* gSrc;
Tree* gTree;
Folder* folder(u8* n)
    {
    Folder* f = new Folder();
    f.name = n;
    return f;
    }
void settle(void)
    {
    for (i32 k = (i32)0; k < (i32)20; k = k + (i32)1)
        {
        ux_gtk_pump();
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
    gCtl = new Ctl();
    gSrc = new Src();
    gTree = new Tree();
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Inbox", UXGeom.make((i16)0, (i16)0, (i16)440, (i16)240), content);
    app.addWindow(win);
    KeyTable* tv = new KeyTable();
    content.addSubview(tv, UXGeom.make((i16)10, (i16)10, (i16)420, (i16)220));
    tv.addColumn((u8*)"", (i16)300);
    tv.setShowsHeader(false);
    tv.setDataSource(gSrc);
    tv.setDelegate(gCtl);
    tv.reloadData();
    win.tree.finalise();
    win.displayAll();
    settle();
    i32 h = win.handle;
    i32 n = (i32)tv.index;
    tv.selectRow((i32)3);
    win.displayAll();
    settle();

    gTaken = (i32)0;
    ck(ux_gtk_test_table_key(h, n, (i32)106, (i32)0) == (i32)1 && gKey == (i32)106 && gTaken == (i32)1, "j at the column view: the delegate's tableKey has it, and takes it (GTK does nothing more)");
    ux_gtk_test_table_key(h, n, (i32)101, (i32)0); // e
    ux_gtk_test_table_key(h, n, (i32)35, (i32)1);  // #
    ck(gTaken == (i32)3, "e and # too");
    gTaken = (i32)0;
    ck(ux_gtk_test_table_key(h, n, (i32)$FFFF, (i32)0) == (i32)1 && gKey == (i32)$537F, "Delete reaches the hook (UX_KEY_DELETE)");
    ck(ux_gtk_test_table_key(h, n, (i32)$FF08, (i32)0) == (i32)1 && gKey == (i32)$0E08, "...and Backspace");
    gSubKeys = (i32)0;
    ck(ux_gtk_test_table_key(h, n, (i32)120, (i32)0) == (i32)1 && gSubKeys == (i32)1, "x, which the app declines: the subclass's keyDown takes it");
    ck(ux_gtk_test_table_key(h, n, (i32)122, (i32)0) == (i32)0 && gKey == (i32)122, "z, which nobody takes: offered, declined, left to GTK");
    ck(ux_gtk_test_table_key(h, n, (i32)$FF54, (i32)0) == (i32)0, "Down, declined: left to GTK (its own selection keys)");
    gMenuFired = (i32)0;
    ux_gtk_test_menu_pick((i32)0);
    ck(ux_gtk_test_table_key(h, n, (i32)$FFC7, (i32)1) == (i32)1 && gMenuFired == (i32)1, "Shift-F10 still opens the selected row's menu");
    ux_gtk_test_menu_pick((i32)-2);

    i32 v = (i32)0;
    i32 pg = (i32)0;
    i32 up = (i32)0;
    ux_gtk_test_table_scroll(h, n, &v, &pg, &up);
    Stdio.printf("  (scroller before: value %d, page %d, total %d)\n", v, pg, up);
    tv.scrollRowToVisible((i32)80);
    win.displayAll();
    settle();
    ux_gtk_test_table_scroll(h, n, &v, &pg, &up);
    Stdio.printf("  (after scrollRowToVisible(80): value %d, page %d, total %d)\n", v, pg, up);
    i32 rh = up > (i32)0 ? up / (i32)100 : (i32)0;
    bool inView = rh > (i32)0 && v <= (i32)80 * rh && v + pg >= (i32)81 * rh;
    ck(inView, "scrollRowToVisible(80): row 80 is in view, whole");
    ck(rh > (i32)0 && v + pg - (i32)81 * rh < rh, "...scrolled the least: it is the last row in view");

    gAccount = folder((u8*)"Account");
    gInbox = folder((u8*)"Inbox");
    gSent = folder((u8*)"Sent");
    UXOutlineView* ov = new UXOutlineView();
    ov.addColumn((u8*)"", (i16)200);
    ov.setOutlineSource(gTree);
    ov.setExpanded((Object*)gAccount, true);
    UXView* c2 = new UXView();
    UXWindow* w2 = new UXWindow();
    w2.open((u8*)"Folders", UXGeom.make((i16)460, (i16)0, (i16)240, (i16)220), c2);
    app.addWindow(w2);
    c2.addSubview(ov, UXGeom.make((i16)0, (i16)0, (i16)240, (i16)220));
    ov.reloadData();
    w2.tree.finalise();
    w2.displayAll();
    settle();
    gOutlineKey = (i32)0;
    ck(ux_gtk_test_table_key(w2.handle, (i32)ov.index, (i32)106, (i32)0) == (i32)1 && gOutlineKey == (i32)1, "an outline: j reaches its source's outlineKey");
    ck(ov.scrollItemToVisible((Object*)gSent) && !ov.scrollItemToVisible((Object*)folder((u8*)"Nowhere")), "scrollItemToVisible: a visible item's row; false for an item with none");
    win.close();
    w2.close();
    Stdio.printf(gFails == (i32)0 ? "PASS: table and outline keys, scrollRowToVisible (GTK)\n" : "FAIL: %d check(s)\n", gFails);
    }
