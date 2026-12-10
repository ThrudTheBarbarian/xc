// test_appkit_table_multi.xc — UXTableView.setAllowsMultipleSelection reaches the native table and outline
// whenever it is set, not only when they are made (run_gtk_linux.sh test_gtk_table_multi).
#import <Stdio.xc>
#import "UXGtkDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXTableView.xc"
#import "UXOutlineView.xc"
i32 ux_gtk_test_table_multi(i32 handle, i32 node);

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
    return ux_gtk_test_table_multi(h, (i32)v.index);
    }
void main(void)
    {
    UXGtkDriver* d = new UXGtkDriver();
    gDriver = d;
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
    ck(multi(h, list) == (i32)0 && multi(h, tree) == (i32)0, "one row at a time, as made");
    list.setAllowsMultipleSelection(true);
    tree.setAllowsMultipleSelection(true);
    w.displayAll();
    ck(multi(h, list) == (i32)1, "set after the table was made: the native table lets several rows be selected");
    ck(multi(h, tree) == (i32)1, "...and the native outline");
    list.setAllowsMultipleSelection(false);
    w.displayAll();
    ck(multi(h, list) == (i32)0 && multi(h, tree) == (i32)1, "cleared again: one row at a time (the outline as it was set)");
    Stdio.printf(gFails == (i32)0 ? "PASS: allowsMultipleSelection (GTK)\n" : "FAIL: %d check(s)\n", gFails);
    }
