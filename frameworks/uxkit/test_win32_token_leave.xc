// test_win32_token_leave.xc — a token field's typed text becomes a token when the focus leaves it, on
// Win32 (run_win32_token_leave.sh, Wine): the EDIT's EN_KILLFOCUS ends its editing.
#import <Stdio.xc>
#import "UXWin32Driver.xc"
#import "UXWin32.h.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXControl.xc"
#import "UXTokenField.xc"
pointer GetDlgItem(pointer hwnd, i32 id);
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
        win.open((u8*)"New Message", UXGeom.make((i16)80, (i16)80, (i16)420, (i16)200), content);
        UXTokenField* to = new UXTokenField();
        content.addSubview(to, UXGeom.make((i16)20, (i16)20, (i16)380, (i16)26));
        UXTextField* subject = new UXTextField();
        content.addSubview(subject, UXGeom.make((i16)20, (i16)70, (i16)380, (i16)24));
        app.addWindow(win);
        win.displayAll();
        pointer hw = drv.windowNative(win.handle);
        pointer entry = GetDlgItem(hw, (i32)W32_CTRL_ID_BASE + (i32)to.entry.index);
        pointer subj = GetDlgItem(hw, (i32)W32_CTRL_ID_BASE + (i32)subject.index);
        SetFocus(entry);
        to.setEntry((u8*)"bob@example.net");
        SetFocus(subj); // the focus leaves the typing: EN_KILLFOCUS
        Stdio.printf("  (edits %d %d; after the focus left: %d token(s), typed \"%s\")\n", entry != (pointer)0 ? 1 : 0, subj != (pointer)0 ? 1 : 0,
                     to.tokenCount(), to.typedText());
        ck(to.tokenCount() == (i32)1 && to.typedText()[0] == (u8)0, "the focus leaving a token field makes what was typed a token");
        Stdio.printf(gFails == (i32)0 ? "PASS: a token field commits on leaving (Win32)\n" : "FAIL: %d check(s)\n", gFails);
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
