// test_win32_format_panels.xc — a Format menu's Show Fonts and Show Colours on Win32 (UXFormatPanels):
// modeless panels that follow the selection.  Windows has no modeless system font or colour panel
// (ChooseFont and ChooseColor are modal), so UXKit draws its own in a utility window owned by the
// document window.  The menu items open them on the focused text view's selection (a RichEdit); the
// test goes on while they are open (they are not modal); a second text view taking the keyboard and
// selecting moves both panels to it; the panels' controls, driven as a user would, change that
// selection live, natively and in its HTML; closing a panel hides it and showing it again brings the
// same window back.
#import <Stdio.xc>
#import "UXWin32Driver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXTextView.xc"
#import "UXFormatPanels.xc"
#import "format_panels_body.xc"
// The panel window is owned by the document window and is a tool window.
bool ownedToolWindow(UXWindow* panel, UXWindow* owner)
    {
    if (panel == (UXWindow*)0 || panel.handle <= (i32)0 || owner.handle <= (i32)0)
        {
        return false;
        }
    pointer hw = gW32Hwnds[panel.handle];
    pointer own = GetWindowLongPtrA(hw, (i32)-8);              // GWLP_HWNDPARENT
    u32 ex = (u32)(i64)GetWindowLongPtrA(hw, (i32)-20);        // GWL_EXSTYLE
    return own == gW32Hwnds[owner.handle] && (ex & (u32)$00000080) != (u32)0; // WS_EX_TOOLWINDOW
    }
class Controller : Object<UXApplicationDelegate>
    {
    i32 applicationDidStart(UXApplication* app)
        {
        UXWindow* win = new UXWindow();
        UXView* content = new UXView();
        win.open((u8*)"Format", UXGeom.make((i16)60, (i16)60, (i16)420, (i16)260), content);
        app.addWindow(win);
        i32 fails = formatPanelsChecks(win, &ownedToolWindow);
        win.close();
        Stdio.printf(fails == (i32)0 ? "PASS: Win32 modeless format panels follow the selection and apply live\n" : "FAIL: %d check(s)\n", fails);
        app.stop();
        return (i32)0;
        }
    }

void main(void)
    {
    UXWin32Driver* d = new UXWin32Driver();
    gDriver = d;
    UXApplication* app = new UXApplication();
    app.setDelegate(new Controller());
    app.run();
    }
