// test_ios_table_keys.xc — keys from a hardware keyboard reach a table the window has as first responder (the
// native UITableView takes no keys itself): the delegate's tableKey first, then a subclass's keyDown, as
// UIKit sends them to the drawn content.  And scrollRowToVisible on the native table.
#import <Stdio.xc>
#import "UXIosDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXTableView.xc"
#import "UXOutlineView.xc"

extern void ux_ios_set_entry(pointer fn);
extern void ux_ios_shell_run(void);
extern void ux_ios_quit(i32 rc);
extern void ux_ios_test_watchdog(i32 ms, i32 rc);
extern void ux_ios_test_call_later(pointer fn, i32 ms);
extern void ux_ios_test_press_chars(i32 handle, i32 code, u8* chars);
extern void ux_ios_test_press(i32 handle, i32 code);
extern void ux_ios_test_table_visible_rows(i32 handle, i32 node, i32* first, i32* last);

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
    ux_ios_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }
void afterScroll(void)
    {
    i32 f = (i32)0;
    i32 l = (i32)0;
    ux_ios_test_table_visible_rows(gWin.handle, (i32)gTv.index, &f, &l);
    Stdio.printf("  (visible after scrollRowToVisible(80): %d..%d)\n", f, l);
    ck(f <= (i32)80 && l >= (i32)80, "scrollRowToVisible(80): row 80 is in view, whole");
    ck(l == (i32)80, "...scrolled the least: it is the last row in view");
    // an outline: its source's outlineKey, with the outline as first responder
    gWin.makeFirstResponder(gOv);
    gWin.displayAll();
    gOutlineKey = (i32)0;
    ux_ios_test_press_chars(gWin.handle, (i32)$0D, (u8*)"j");
    ck(gOutlineKey == (i32)1, "an outline: j reaches its source's outlineKey");
    ck(gOv.scrollItemToVisible((Object*)gSent) && !gOv.scrollItemToVisible((Object*)folder((u8*)"Nowhere")), "scrollItemToVisible: a visible item's row; false for an item with none");
    Stdio.printf(gFails == (i32)0 ? "PASS: table and outline keys, scrollRowToVisible (iOS)\n" : "FAIL: %d check(s)\n", gFails);
    ux_ios_test_call_later((pointer)&finish, (i32)300);
    }
void keys(void)
    {
    i32 h = gWin.handle;
    ck(gWin.firstResponder == (UXResponder*)gTv, "the table takes the keyboard (the window's first responder)");
    gTaken = (i32)0;
    ux_ios_test_press_chars(h, (i32)$0D, (u8*)"j"); // HID j
    ck(gKey == (i32)106 && gTaken == (i32)1, "j from a hardware keyboard: the delegate's tableKey has it, and takes it");
    ux_ios_test_press_chars(h, (i32)$08, (u8*)"e");
    ck(gTaken == (i32)2, "e too");
    gTaken = (i32)0;
    ux_ios_test_press(h, (i32)$4C); // forward delete
    ck(gKey == (i32)$537F && gTaken == (i32)1, "Delete reaches the hook (UX_KEY_DELETE)");
    ux_ios_test_press(h, (i32)$2A); // backspace
    ck(gKey == (i32)$0E08 && gTaken == (i32)2, "...and Backspace");
    gSubKeys = (i32)0;
    ux_ios_test_press_chars(h, (i32)$1B, (u8*)"x");
    ck(gSubKeys == (i32)1, "x, which the app declines: the subclass's keyDown takes it");
    gTaken = (i32)0;
    gSubKeys = (i32)0;
    ux_ios_test_press_chars(h, (i32)$1D, (u8*)"z");
    ck(gKey == (i32)122 && gTaken == (i32)0 && gSubKeys == (i32)0, "z, which nobody takes: offered and declined (UITableView has no type-select)");
    gTv.scrollRowToVisible((i32)80);
    gWin.displayAll();
    ux_ios_test_call_later((pointer)&afterScroll, (i32)400);
    }
void testBody(void)
    {
    ux_ios_test_watchdog((i32)30000, (i32)2);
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
    gWin.makeFirstResponder(gTv);
    gWin.displayAll();
    ux_ios_test_call_later((pointer)&keys, (i32)800);
    }
void main(void)
    {
    gDriver = new UXIosDriver();
    ux_ios_set_entry((pointer)&testBody);
    ux_ios_shell_run();
    }
