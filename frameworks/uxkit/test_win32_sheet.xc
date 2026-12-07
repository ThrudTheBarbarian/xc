// test_win32_sheet.xc — UXWindow.openSheet on Windows: the sheet is a window owned by its parent,
// centred over it, without minimise and maximise boxes; the parent takes no input while it is open;
// closing it gives the parent its input back, keeps it open, and tells the app.
#import <Stdio.xc>
#import "UXWin32Driver.xc"
#import "UXWin32.h.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXControl.xc"

pointer GetWindow(pointer hwnd, u32 cmd);

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
class Delegate : Object<UXApplicationDelegate>
    {
    UXWin32Driver* drv;
    i32 closes;
    void sheetClosed(UXWindow* w)
        {
        closes = closes + (i32)1;
        }
    i32 applicationDidStart(UXApplication* app)
        {
        UXView* content = new UXView();
        UXWindow* win = new UXWindow();
        win.open((u8*)"Mail", UXGeom.make((i16)60, (i16)60, (i16)600, (i16)400), content);
        app.addWindow(win);
        UXView* form = new UXView();
        UXWindow* sheet = new UXWindow();
        sheet.setOnSheetClose(&self.sheetClosed);
        sheet.openSheet((u8*)"New Message", UXGeom.make((i16)0, (i16)0, (i16)400, (i16)240), form, win, (i32)UX_SHEET_HALF);
        app.addWindow(sheet);
        UXTextField* subject = new UXTextField();
        form.addSubview(subject, UXGeom.make((i16)20, (i16)20, (i16)300, (i16)24));
        sheet.displayAll();
        pointer ph = drv.windowNative(win.handle);
        pointer sh = drv.windowNative(sheet.handle);
        ck(GetWindow(sh, (u32)4) == ph, "the sheet is owned by its parent"); // GW_OWNER
        u32 st = (u32)(i64)GetWindowLongPtrA(sh, (i32)GWL_STYLE);
        ck((st & ((u32)$00020000 | (u32)$00010000)) == (u32)0, "...with no minimise or maximise box");
        RECT pr;
        GetWindowRect(ph, (pointer)&pr);
        RECT sr;
        GetWindowRect(sh, (pointer)&sr);
        i32 pc = (pr.left + pr.right) / (i32)2;
        i32 sc = (sr.left + sr.right) / (i32)2;
        ck(sc - pc <= (i32)2 && pc - sc <= (i32)2 && sr.top > pr.top, "...centred over it, below its title");
        ck(IsWindowEnabled(ph) == (i32)0, "the parent takes no input while the sheet is open");
        app.closeWindow(sheet);
        ck(closes == (i32)1, "closing the sheet tells the app");
        ck(IsWindowEnabled(ph) != (i32)0 && win.isOpen() && app.windows.count() == (u16)1, "the parent takes input again and stays open");
        Stdio.printf(gFails == (i32)0 ? "PASS: sheets (Win32)\n" : "FAIL: %d check(s)\n", gFails);
        PostQuitMessage((i32)0);
        return (i32)0;
        }
    }
void main(void)
    {
    UXWin32Driver* d = new UXWin32Driver();
    gDriver = d;
    Delegate* del = new Delegate();
    del.drv = d;
    UXApplication* app = new UXApplication();
    app.setDelegate(del);
    app.run();
    }
