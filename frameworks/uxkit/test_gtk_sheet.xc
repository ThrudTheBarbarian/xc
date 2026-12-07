// test_gtk_sheet.xc — UXWindow.openSheet on GTK: the sheet is a window transient for its parent and
// modal; closing it tells the app and leaves the parent open.
#import <Stdio.xc>
#import "UXGtkDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXControl.xc"

extern i32 ux_gtk_test_window_is_sheet_of(i32 handle, i32 parent);

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
i32 gCloses;
class Ctl : Object
    {
    void closed(UXWindow* w)
        {
        gCloses = gCloses + (i32)1;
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
    Ctl* c = new Ctl();
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Mail", UXGeom.make((i16)0, (i16)0, (i16)600, (i16)400), content);
    app.addWindow(win);
    UXView* form = new UXView();
    UXWindow* sheet = new UXWindow();
    sheet.setOnSheetClose(&c.closed);
    sheet.openSheet((u8*)"New Message", UXGeom.make((i16)0, (i16)0, (i16)400, (i16)240), form, win, (i32)UX_SHEET_HALF);
    app.addWindow(sheet);
    UXTextField* subject = new UXTextField();
    form.addSubview(subject, UXGeom.make((i16)20, (i16)20, (i16)300, (i16)24));
    sheet.displayAll();
    ck(ux_gtk_test_window_is_sheet_of(sheet.handle, win.handle) != (i32)0, "the sheet is transient for its parent, and modal");
    ck(ux_gtk_test_window_is_sheet_of(win.handle, sheet.handle) == (i32)0, "...and the parent is not a sheet");
    app.closeWindow(sheet);
    ck(gCloses == (i32)1, "closing it tells the app");
    ck(win.isOpen() && app.windows.count() == (u16)1, "the parent stays open");
    win.close();
    Stdio.printf(gFails == (i32)0 ? "PASS: sheets (GTK)\n" : "FAIL: %d check(s)\n", gFails);
    }
