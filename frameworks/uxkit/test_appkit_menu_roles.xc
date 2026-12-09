// test_appkit_menu_roles.xc — UXMenuItem.setRole and UXMenu.setRole on AppKit (run_appkit_menu_roles.sh):
// an app's own application, Window and Edit menus made of the system's items, and the standard Edit menu
// the driver adds going after File, as a Mac app's does.  Nothing here is picked that would hide or quit.
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXControl.xc"
#import "UXMenu.xc"
void ux_ak_set_capture(i32 on);
i32 ux_ak_test_menu_action(u8* title, u8* out, i32 cap);
void ux_ak_test_menubar_titles(u8* out, i32 cap);
i32 ux_ak_test_windows_menu(i32 titleOrd);
i32 ux_ak_test_field_focus(i32 handle, i32 node);
void ux_ak_test_pasteboard_set(u8* s);
i32 ux_ak_test_field_text(i32 handle, i32 node, u8* out, i32 cap);
i32 ux_ak_test_menu_send(i32 handle, i32 key, i32 shift);

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
u8 gBuf[256];
String* titles(void)
    {
    ux_ak_test_menubar_titles(&gBuf[(i32)0], (i32)256);
    return String.withCString(&gBuf[(i32)0]);
    }
bool action(u8* title, u8* want)
    {
    ux_ak_test_menu_action(title, &gBuf[(i32)0], (i32)256);
    bool ok = String.withCString(&gBuf[(i32)0]).equals(String.withCString(want));
    if (!ok)
        {
        Stdio.printf("  (%s: %s)\n", title, &gBuf[(i32)0]);
        }
    return ok;
    }
void picked(UXMenuItem* sender)
    {
    }
void main(void)
    {
    ux_ak_set_capture((i32)1);
    UXAppKitDriver* d = new UXAppKitDriver();
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    d.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)d);
    gApp = app;
    UXView* c = new UXView();
    UXWindow* w = new UXWindow();
    w.open((u8*)"Mail", UXGeom.make((i16)60, (i16)60, (i16)360, (i16)100), c);
    app.addWindow(w);
    UXTextField* to = new UXTextField();
    c.addSubview(to, UXGeom.make((i16)20, (i16)20, (i16)300, (i16)24));
    w.displayAll();
    i32 h = w.handle;

    // an application menu and a Window menu of the system's items; no Edit menu of the app's
    UXMenuBar* bar = new UXMenuBar();
    UXMenu* appm = bar.addMenu((u8*)"Mail");
    appm.addItem((u8*)"About Mail", &picked).setRole((u8*)"about");
    appm.addSeparator();
    appm.addItem((u8*)"Hide Mail", &picked).setRole((u8*)"hide");
    appm.addItem((u8*)"Hide Others", &picked).setRole((u8*)"hideOthers");
    appm.addItem((u8*)"Show All", &picked).setRole((u8*)"showAll");
    appm.addSeparator();
    appm.addItem((u8*)"Quit Mail", &picked).setRole((u8*)"quit");
    UXMenu* file = bar.addMenu((u8*)"File");
    file.addItem((u8*)"New Message", &picked).setShortcut((u8)'N', false);
    bar.addMenu((u8*)"View").addItem((u8*)"Show Sidebar", &picked);
    UXMenu* win = bar.addMenu((u8*)"Window");
    win.setRole((u8*)"windows");
    win.addItem((u8*)"Minimize", &picked).setRole((u8*)"minimize");
    win.addItem((u8*)"Zoom", &picked).setRole((u8*)"zoom");
    win.addSeparator();
    win.addItem((u8*)"Bring All to Front", &picked).setRole((u8*)"front");
    bar.install(sw);
    Stdio.printf("  (menu bar: %s)\n", titles().cString());
    ck(titles().equals(String.withCString("Mail,File,Edit,View,Window")), "the standard Edit menu goes after File");
    ck(action((u8*)"About Mail", "orderFrontStandardAboutPanel:") && action((u8*)"Hide Mail", "hide:") &&
       action((u8*)"Hide Others", "hideOtherApplications:") && action((u8*)"Show All", "unhideAllApplications:") &&
       action((u8*)"Quit Mail", "terminate:"),
       "the application menu's roles are the system's items");
    ck(action((u8*)"Minimize", "performMiniaturize:") && action((u8*)"Zoom", "performZoom:") && action((u8*)"Bring All to Front", "arrangeInFront:"),
       "...and the Window menu's");
    ck(ux_ak_test_windows_menu((i32)4) != (i32)0, "the Window menu is NSApp's (it lists the windows)");
    ck(action((u8*)"New Message", "xgMenu:"), "an item with no role is the app's own");

    // an Edit menu the app builds from roles: no second one, and its items edit the focused field
    UXMenuBar* bar2 = new UXMenuBar();
    UXMenu* a2 = bar2.addMenu((u8*)"Mail");
    a2.addItem((u8*)"Quit Mail", &picked).setRole((u8*)"quit");
    bar2.addMenu((u8*)"File").addItem((u8*)"New Message", &picked);
    UXMenu* ed = bar2.addMenu((u8*)"Edit");
    ed.addItem((u8*)"Undo", &picked).setRole((u8*)"undo");
    ed.addItem((u8*)"Redo", &picked).setRole((u8*)"redo");
    ed.addSeparator();
    ed.addItem((u8*)"Cut", &picked).setRole((u8*)"cut");
    ed.addItem((u8*)"Copy", &picked).setRole((u8*)"copy");
    ed.addItem((u8*)"Paste", &picked).setRole((u8*)"paste");
    ed.addItem((u8*)"Select All", &picked).setRole((u8*)"selectAll");
    bar2.install(sw);
    Stdio.printf("  (menu bar: %s)\n", titles().cString());
    ck(titles().equals(String.withCString("Mail,File,Edit")), "an app's own Edit menu: none added");
    ck(action((u8*)"Paste", "paste:") && action((u8*)"Select All", "selectAll:") && action((u8*)"Redo", "redo:"), "its items are the system's");
    ck(ux_ak_test_field_focus(h, (i32)to.index) != (i32)0, "the field takes the keys");
    ux_ak_test_pasteboard_set((u8*)"dave@example.com");
    ux_ak_test_menu_send(h, (i32)86, (i32)0); // Cmd-V: the standard shortcut, given to Paste
    ux_ak_test_field_text(h, (i32)to.index, &gBuf[(i32)0], (i32)256);
    Stdio.printf("  (after Cmd-V: \"%s\")\n", &gBuf[(i32)0]);
    ck(String.withCString(&gBuf[(i32)0]).equals(String.withCString("dave@example.com")), "Cmd-V through the app's Paste item pastes into the field");
    Stdio.printf(gFails == (i32)0 ? "PASS: menu roles (AppKit)\n" : "FAIL: %d check(s)\n", gFails);
    }
