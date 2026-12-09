// test_appkit_edit_menu.xc — Cmd-V, Cmd-A, Cmd-X and Cmd-Z in a text field on AppKit, with no menu bar of
// the app's own (run_appkit_edit_menu.sh).  AppKit gives a text field these keys only through the main
// menu's items, so the driver puts in a standard Edit menu (and an application menu with Quit) when the
// app sets none, and adds the Edit menu to a menu bar of the app's that has none.  A secure field pastes
// too.
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXControl.xc"
i32 ux_ak_test_field_focus(i32 handle, i32 node);
void ux_ak_test_pasteboard_set(u8* s);
i32 ux_ak_test_field_text(i32 handle, i32 node, u8* out, i32 cap);
i32 ux_ak_test_menu_send(i32 handle, i32 key, i32 shift);
pointer ux_ak_menu_new(void);
pointer ux_ak_menu_add_title(pointer bar, u8* title);
void ux_ak_menu_set_main(pointer bar);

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
String* text(i32 h, UXView* f)
    {
    ux_ak_test_field_text(h, (i32)f.index, &gBuf[(i32)0], (i32)256);
    return String.withCString(&gBuf[(i32)0]);
    }
void main(void)
    {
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
    w.open((u8*)"Setup", UXGeom.make((i16)60, (i16)60, (i16)360, (i16)140), c);
    app.addWindow(w);
    UXTextField* email = new UXTextField();
    c.addSubview(email, UXGeom.make((i16)20, (i16)20, (i16)300, (i16)24));
    UXTextField* pass = new UXTextField();
    pass.setSensitive(true);
    c.addSubview(pass, UXGeom.make((i16)20, (i16)60, (i16)300, (i16)24));
    w.displayAll();
    i32 h = w.handle;
    ck(ux_ak_test_field_focus(h, (i32)email.index) != (i32)0, "the field takes the keys");
    ux_ak_test_pasteboard_set((u8*)"dave@example.com");
    i32 took = ux_ak_test_menu_send(h, (i32)86, (i32)0); // Cmd-V
    Stdio.printf("  (after Cmd-V: \"%s\", the menu's item took it %d)\n", text(h, email).cString(), took);
    ck(took != (i32)0 && text(h, email).equals(String.withCString("dave@example.com")), "Cmd-V pastes into a field, with no menu bar of the app's");
    ux_ak_test_menu_send(h, (i32)65, (i32)0); // Cmd-A
    ux_ak_test_menu_send(h, (i32)88, (i32)0); // Cmd-X
    ck(text(h, email).byteLength() == (u32)0, "Cmd-A then Cmd-X cuts it all");
    ux_ak_test_menu_send(h, (i32)90, (i32)0); // Cmd-Z
    Stdio.printf("  (after Cmd-Z: \"%s\")\n", text(h, email).cString());
    ck(text(h, email).equals(String.withCString("dave@example.com")), "Cmd-Z undoes the cut");
    ux_ak_test_field_focus(h, (i32)pass.index);
    ux_ak_test_pasteboard_set((u8*)"correct horse");
    ux_ak_test_menu_send(h, (i32)86, (i32)0);
    ck(text(h, pass).equals(String.withCString("correct horse")), "a secure field pastes too");
    // an app's own menu bar, with no Edit menu: the driver adds the standard one
    pointer bar = ux_ak_menu_new();
    ux_ak_menu_add_title(bar, (u8*)"File");
    ux_ak_menu_set_main(bar);
    ux_ak_test_field_focus(h, (i32)email.index);
    ux_ak_test_menu_send(h, (i32)65, (i32)0);
    ux_ak_test_pasteboard_set((u8*)"bob@example.net");
    ux_ak_test_menu_send(h, (i32)86, (i32)0);
    ck(text(h, email).equals(String.withCString("bob@example.net")), "an app's menu bar without an Edit menu gets one");
    Stdio.printf(gFails == (i32)0 ? "PASS: a text field's editing keys (AppKit)\n" : "FAIL: %d check(s)\n", gFails);
    }
