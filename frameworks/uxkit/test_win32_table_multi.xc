// test_appkit_table_multi.xc — UXTableView.setAllowsMultipleSelection reaches the native list view
// whenever it is set, not only when it is made (run_win32_table_multi.sh; a tree view has no multiple).
#import <Stdio.xc>
#import "UXWin32Driver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXTableView.xc"
#import "UXOutlineView.xc"
UXWin32Driver* gD;

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
i32 multi(i32 h, UXView* v)
    {
    return gD.testTableMulti(h, (i32)v.index);
    }
void main(void)
    {
    UXWin32Driver* d = new UXWin32Driver();
    gDriver = d;
    gD = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    d.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)d);
    gApp = app;
    UXView* c = new UXView();
    UXWindow* w = new UXWindow();
    w.open((u8*)"Lists", UXGeom.make((i16)40, (i16)40, (i16)500, (i16)300), c);
    app.addWindow(w);
    UXTableView* list = new UXTableView();
    list.addColumn((u8*)"Subject", (i16)230);
    c.addSubview(list, UXGeom.make((i16)10, (i16)10, (i16)230, (i16)280));
    UXOutlineView* tree = new UXOutlineView();
    tree.addColumn((u8*)"", (i16)230);
    c.addSubview(tree, UXGeom.make((i16)260, (i16)10, (i16)230, (i16)280));
    w.displayAll();
    i32 h = w.handle;
    ck(multi(h, list) == (i32)0, "one row at a time, as made");
    list.setAllowsMultipleSelection(true);
    tree.setAllowsMultipleSelection(true);
    w.displayAll();
    ck(multi(h, list) == (i32)1, "set after the table was made: the native table lets several rows be selected");
    list.setAllowsMultipleSelection(false);
    w.displayAll();
    ck(multi(h, list) == (i32)0, "cleared again: one row at a time");
    Stdio.printf(gFails == (i32)0 ? "PASS: allowsMultipleSelection (Win32)\n" : "FAIL: %d check(s)\n", gFails);
    }
