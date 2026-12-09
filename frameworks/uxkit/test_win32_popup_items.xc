// test_win32_popup_items.xc — a native popup (a combo box) whose items change after it was first
// shown, run_win32_popup_items.sh under Wine: items added after the first display, and then replaced,
// are the combo box's (CB_GETCOUNT), with the selection the app made.
#import <Stdio.xc>
#import "UXWin32Driver.xc"
#import "UXWin32.h.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXPopUpButton.xc"
#import "UXGeometry.xc"
i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
class Controller : Object<UXApplicationDelegate>
    {
    UXWin32Driver* drv;
    i32 applicationDidStart(UXApplication* app)
        {
        UXWindow* win = new UXWindow();
        UXView* content = new UXView();
        win.open((u8*)"Popup", UXGeom.make((i16)80, (i16)80, (i16)300, (i16)120), content);
        UXPopUpButton* pop = new UXPopUpButton();
        content.addSubview(pop, UXGeom.make((i16)20, (i16)20, (i16)200, (i16)26));
        app.addWindow(win);
        win.displayAll(); // shown with no items
        pointer c = GetDlgItem(drv.windowNative(win.handle), (i32)W32_CTRL_ID_BASE + (i32)pop.index);
        i32 n0 = (i32)(i64)SendMessageA(c, (u32)CB_GETCOUNT, (pointer)0, (pointer)0);
        pop.addItem((u8*)"A week", (i32)7);
        pop.addItem((u8*)"A month", (i32)30);
        pop.addItem((u8*)"Always", (i32)0);
        pop.selectByTag((i32)30);
        win.displayAll();
        i32 n3 = (i32)(i64)SendMessageA(c, (u32)CB_GETCOUNT, (pointer)0, (pointer)0);
        i32 s3 = (i32)(i64)SendMessageA(c, (u32)CB_GETCURSEL, (pointer)0, (pointer)0);
        pop.removeAllItems();
        pop.addItem((u8*)"Never", (i32)0);
        pop.addItem((u8*)"Always", (i32)1);
        pop.selectItem((i32)1);
        win.displayAll();
        i32 n2 = (i32)(i64)SendMessageA(c, (u32)CB_GETCOUNT, (pointer)0, (pointer)0);
        i32 s2 = (i32)(i64)SendMessageA(c, (u32)CB_GETCURSEL, (pointer)0, (pointer)0);
        Stdio.printf("  (combo box items: %d, then %d selecting %d, then %d selecting %d)\n", n0, n3, s3, n2, s2);
        ck(c != (pointer)0 && n3 == (i32)3 && s3 == (i32)1, "items added after the first display are the combo box's, with the selection");
        ck(n2 == (i32)2 && s2 == (i32)1, "...and so are items that replace them");
        Stdio.printf(gFails == (i32)0 ? "PASS: popup items after the first display (Win32)\n" : "FAIL: %d check(s)\n", gFails);
        PostQuitMessage((i32)0);
        return (i32)0;
        }
    }
void main(void)
    {
    UXWin32Driver* d = new UXWin32Driver();
    gDriver = d;
    UXApplication* app = new UXApplication();
    Controller* c = new Controller();
    c.drv = d;
    app.setDelegate(c);
    app.run();
    }
