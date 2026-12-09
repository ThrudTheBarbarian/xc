// test_appkit_sheet.xc — UXWindow.openSheet on macOS: the sheet is a real AppKit sheet attached to its
// parent's title bar, its controls are its own, closing it takes it off the parent and tells the app,
// and the app goes on with the parent open.
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXControl.xc"

i32 ux_ak_test_window_sheet_parent(i32 handle);
i32 ux_ak_test_window_has_sheet(i32 handle);
i32 ux_ak_quit(void);

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
class Starter : Object<UXApplicationDelegate>
    {
    i32 closes;
    void sheetClosed(UXWindow* w)
        {
        closes = closes + (i32)1;
        }
    i32 applicationDidStart(UXApplication* app)
        {
        UXView* content = new UXView();
        UXWindow* win = new UXWindow();
        win.open((u8*)"Mail", UXGeom.make((i16)80, (i16)80, (i16)600, (i16)400), content);
        app.addWindow(win);
        UXView* form = new UXView();
        UXWindow* sheet = new UXWindow();
        sheet.setOnSheetClose(&self.sheetClosed);
        sheet.openSheet((u8*)"New Message", UXGeom.make((i16)0, (i16)0, (i16)420, (i16)240), form, win, (i32)UX_SHEET_HALF);
        app.addWindow(sheet);
        UXTextField* subject = new UXTextField();
        form.addSubview(subject, UXGeom.make((i16)20, (i16)20, (i16)300, (i16)24));
        sheet.displayAll();
        ck(sheet.isSheet() && !win.isSheet(), "openSheet makes a sheet");
        ck(ux_ak_test_window_sheet_parent(sheet.handle) == win.handle, "an AppKit sheet, attached to its parent");
        ck(ux_ak_test_window_has_sheet(win.handle) != (i32)0, "the parent has it attached");
        app.closeWindow(sheet);
        ck(closes == (i32)1, "closing it tells the app");
        ck(ux_ak_test_window_has_sheet(win.handle) == (i32)0, "the parent has no sheet any more");
        ck(win.isOpen() && app.windows.count() == (u16)1, "the parent stays open, and the app goes on");
        ck(ux_ak_quit() == (i32)0, "...and closing the sheet did not ask AppKit to quit");
        Stdio.printf(gFails == (i32)0 ? "PASS: sheets (AppKit)\n" : "FAIL: %d check(s)\n", gFails);
        app.stop();
        return (i32)0;
        }
    }
void main(void)
    {
    UXAppKitDriver* d = new UXAppKitDriver();
    gDriver = d;
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)d);
    Starter* s = new Starter();
    app.setDelegate(s);
    app.run();
    }
