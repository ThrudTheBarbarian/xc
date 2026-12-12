// test_android_table_keys.xc — hardware keys at the focused native ListView reach the toolkit first (the
// delegate's tableKey, an outline source's outlineKey, then a subclass's keyDown); a key nobody takes goes
// on to the list (the arrows).  And scrollRowToVisible on the native list.  In the emulator.
#import <Stdio.xc>
#import "UXAndroidDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXTableView.xc"
#import "UXOutlineView.xc"

extern void ux_and_set_entry(pointer fn);
extern void ux_and_shell_run(void);
extern void ux_and_quit(i32 rc);
extern void ux_and_test_watchdog(i32 ms, i32 rc);
extern void ux_and_test_call_later(pointer fn, i32 ms);
extern i32 ux_and_test_table_key(i32 handle, i32 node, i32 code, i32 meta);
extern void ux_and_test_table_visible_rows(i32 handle, i32 node, i32* first, i32* last);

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
UXWindow* gWin;
KeyTable* gTv;
UXOutlineView* gOv;
void finish(void)
    {
    ux_and_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }
void afterScroll(void)
    {
    i32 f = (i32)0;
    i32 l = (i32)0;
    ux_and_test_table_visible_rows(gWin.handle, (i32)gTv.index, &f, &l);
    Stdio.printf("  (visible after scrollRowToVisible(80): %d..%d)\n", f, l);
    ck(f <= (i32)80 && l >= (i32)80, "scrollRowToVisible(80): row 80 is in view, whole");
    ck(l == (i32)80, "...scrolled the least: it is the last row in view");
    gOutlineKey = (i32)0;
    ck(ux_and_test_table_key(gWin.handle, (i32)gOv.index, (i32)38, (i32)0) == (i32)1 && gOutlineKey == (i32)1, "an outline: J reaches its source's outlineKey");
    ck(gOv.scrollItemToVisible((Object*)gSent) && !gOv.scrollItemToVisible((Object*)folder((u8*)"Nowhere")), "scrollItemToVisible: a visible item's row; false for an item with none");
    Stdio.printf(gFails == (i32)0 ? "PASS: table and outline keys, scrollRowToVisible (Android)\n" : "FAIL: %d check(s)\n", gFails);
    ux_and_test_call_later((pointer)&finish, (i32)300);
    }
void keys(void)
    {
    i32 h = gWin.handle;
    i32 n = (i32)gTv.index;
    gTaken = (i32)0;
    ck(ux_and_test_table_key(h, n, (i32)38, (i32)0) == (i32)1 && gKey == (i32)106 && gTaken == (i32)1, "J at the focused list: the delegate's tableKey has it, and takes it");
    ux_and_test_table_key(h, n, (i32)33, (i32)0);      // E
    ux_and_test_table_key(h, n, (i32)18, (i32)0);      // # (POUND)
    ck(gTaken == (i32)3, "E and # too");
    gTaken = (i32)0;
    ck(ux_and_test_table_key(h, n, (i32)112, (i32)0) == (i32)1 && gKey == (i32)$537F, "Delete reaches the hook (UX_KEY_DELETE)");
    ck(ux_and_test_table_key(h, n, (i32)67, (i32)0) == (i32)1 && gKey == (i32)$0E08, "...and Backspace");
    gSubKeys = (i32)0;
    ck(ux_and_test_table_key(h, n, (i32)52, (i32)0) == (i32)1 && gSubKeys == (i32)1, "X, which the app declines: the subclass's keyDown takes it");
    gTaken = (i32)0;
    gSubKeys = (i32)0;
    ux_and_test_table_key(h, n, (i32)54, (i32)0); // Z
    ck(gKey == (i32)122 && gTaken == (i32)0 && gSubKeys == (i32)0, "Z, which nobody takes: offered and declined (ListView has no type-select)");
    i32 down = ux_and_test_table_key(h, n, (i32)20, (i32)0); // DPAD_DOWN
    ck(gKey == (i32)$5000 && down == (i32)1, "Down, declined by the app: the list moves its own selection with it");
    gTv.scrollRowToVisible((i32)80);
    gWin.displayAll();
    ux_and_test_call_later((pointer)&afterScroll, (i32)600);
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
    gCtl = new Ctl();
    gSrc = new Src();
    gTree = new Tree();
    gAccount = folder((u8*)"Account");
    gInbox = folder((u8*)"Inbox");
    gSent = folder((u8*)"Sent");
    UXView* content = new UXView();
    gWin = new UXWindow();
    gWin.open((u8*)"Inbox", UXGeom.make((i16)0, (i16)0, (i16)sw, (i16)sh), content);
    app.addWindow(gWin);
    gTv = new KeyTable();
    content.addSubview(gTv, UXGeom.make((i16)0, (i16)60, (i16)sw, (i16)200));
    gTv.addColumn((u8*)"", (i16)200);
    gTv.setShowsHeader(false);
    gTv.setDataSource(gSrc);
    gTv.setDelegate(gCtl);
    gTv.reloadData();
    gOv = new UXOutlineView();
    gOv.addColumn((u8*)"", (i16)200);
    gOv.setOutlineSource(gTree);
    gOv.setExpanded((Object*)gAccount, true);
    content.addSubview(gOv, UXGeom.make((i16)0, (i16)280, (i16)sw, (i16)200));
    gOv.reloadData();
    gWin.tree.finalise();
    gWin.displayAll();
    ux_and_test_call_later((pointer)&keys, (i32)1500);
    }
void main(void)
    {
    gDriver = new UXAndroidDriver();
    ux_and_set_entry((pointer)&testBody);
    ux_and_shell_run();
    }
