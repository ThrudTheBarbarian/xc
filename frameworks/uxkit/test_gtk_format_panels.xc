// test_gtk_format_panels.xc -- a Format menu's Show Fonts and Show Colours on GTK (UXFormatPanels).
// GTK 4's font and colour choosers are modal dialogs, so UXKit draws its own modeless panels in a
// utility window: transient for the document window, not modal.  The shared checks
// (format_panels_body.xc) open them from the menu, move the selection between two GtkTextViews,
// drive the panels' controls, and close and reopen a panel.
#import <Stdio.xc>
#import "UXGtkDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXTextView.xc"
#import "UXFormatPanels.xc"
#import "format_panels_body.xc"
extern i32 ux_gtk_test_window_is_utility_of(i32 handle, i32 owner);

// The panel is transient for the document window and not modal.
bool gtkUtility(UXWindow* panel, UXWindow* owner)
    {
    return panel != (UXWindow*)0 && panel.handle > (i32)0 && owner.handle > (i32)0
        && ux_gtk_test_window_is_utility_of(panel.handle, owner.handle) != (i32)0;
    }

void main(void)
    {
    UXGtkDriver* d = new UXGtkDriver();
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    if (!d.boot(&sw, &sh))
        {
        Stdio.printf("SKIP: no display\n");
        return;
        }
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)d);
    gApp = app;
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Format", UXGeom.make((i16)60, (i16)60, (i16)420, (i16)260), content);
    app.addWindow(win);
    win.tree.finalise();
    win.displayAll();
    i32 fails = formatPanelsChecks(win, &gtkUtility);
    win.close();
    Stdio.printf(fails == (i32)0 ? "PASS: GTK modeless format panels follow the selection and apply live\n" : "FAIL: %d check(s)\n", fails);
    }
