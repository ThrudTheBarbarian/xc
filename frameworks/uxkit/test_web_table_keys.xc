// test_web_table_keys.xc — the drawn table (the web, GEM): a click on a row gives the table the keyboard;
// keys the window gives it reach the delegate's tableKey first, then a subclass's keyDown, and a key nobody
// takes goes on up the responder chain.  scrollRowToVisible scrolls the drawn table's own scroller the least.
// Under the node rig.
#import <Stdio.xc>
#import "UXWebDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXTableView.xc"
#import "UXEvent.xc"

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
Src* gSrc;
UXEvent* keyEv(i32 k)
    {
    UXEvent* e = new UXEvent();
    e.kind = (u8)UXEventKeyDown;
    e.key = (u16)k;
    return e;
    }
void main(void)
    {
    UXWebDriver* wd = new UXWebDriver();
    gDriver = wd;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    gApp = app;
    gCtl = new Ctl();
    gSrc = new Src();
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Inbox", UXGeom.make((i16)0, (i16)0, (i16)320, (i16)200), content);
    app.addWindow(win);
    KeyTable* tv = new KeyTable();
    content.addSubview(tv, UXGeom.make((i16)10, (i16)10, (i16)300, (i16)180));
    tv.addColumn((u8*)"", (i16)280);
    tv.setShowsHeader(false);
    tv.setDataSource(gSrc);
    tv.setDelegate(gCtl);
    tv.reloadData();
    win.tree.finalise();
    win.displayAll();
    // the fourth row selected and the table given the keyboard, as a click on a row does (UXTableRow.mouseDown
    // calls takeKeyboard; the click itself starts a drag-select the node rig cannot track)
    tv.selectRow((i32)3);
    tv.takeKeyboard();
    ck(tv.isRowSelected((i32)3) && win.firstResponder == (UXResponder*)tv, "the row selected, and the table has the keyboard (takeKeyboard)");
    gTaken = (i32)0;
    win.dispatchKey(keyEv((i32)106));
    ck(gKey == (i32)106 && gTaken == (i32)1, "j: the delegate's tableKey has it, and takes it");
    win.dispatchKey(keyEv((i32)$537F));
    ck(gKey == (i32)$537F && gTaken == (i32)2, "Delete reaches the hook");
    gSubKeys = (i32)0;
    win.dispatchKey(keyEv((i32)120));
    ck(gSubKeys == (i32)1, "x, which the app declines: the subclass's keyDown takes it");
    gTaken = (i32)0;
    gSubKeys = (i32)0;
    win.dispatchKey(keyEv((i32)122));
    ck(gKey == (i32)122 && gTaken == (i32)0 && gSubKeys == (i32)0, "z, which nobody takes: offered and declined (it goes on up the chain)");
    // scrollRowToVisible: the drawn scroller, the least
    UXScrollView* sc = tv.scroll;
    i32 view = sc.viewportPx();
    tv.scrollRowToVisible((i32)80);
    i32 off = sc.scrollPx();
    i32 top = tv.rowTop((i32)80);
    i32 bot = top + tv.rowHeightAt((i32)80);
    Stdio.printf("  (offset %d, view %d, row 80 at %d..%d)\n", off, view, top, bot);
    ck(top >= off && bot <= off + view, "scrollRowToVisible(80): row 80 is in view, whole");
    ck(bot == off + view, "...scrolled the least: its bottom at the view's bottom");
    tv.scrollRowToVisible((i32)79);
    ck(sc.scrollPx() == off, "a row already in view: nothing scrolls");
    tv.scrollRowToVisible((i32)2);
    ck(sc.scrollPx() == tv.rowTop((i32)2), "a row above: scrolled up just to its top");
    Stdio.printf(gFails == (i32)0 ? "PASS: table keys and scrollRowToVisible, drawn (web)\n" : "FAIL: %d check(s)\n", gFails);
    }
