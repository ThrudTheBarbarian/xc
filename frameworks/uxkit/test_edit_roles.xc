// test_edit_roles.xc — the Edit menu's roles reach a drawn view that has the keyboard: performEditRole
// and validateEditRole on the responder, up the chain from the first responder (the view, a view
// above it, the window, the application).  The menu's items are enabled as the chain says; an item
// fires to the chain; an Edit shortcut goes to the chain once, and on to the key path only when nothing
// took it.  On AppKit the native menu does the same: its items validated and chosen, and Command-C
// offered to the window before the menu.  On Win32 a native field still copies through the menu.
//
// The AppKit driver in capture mode (no window shown) on macOS, the Win32 driver under Wine, the GTK
// driver under Xvfb, the web driver under node (run_edit_roles.sh; sh run_gtk_linux.sh test_edit_roles).
#import <Stdio.xc>
#if OS_windows
#import "UXWin32Driver.xc"
#elif ARCH_wasm32
#import "UXWebDriver.xc"
#elif OS_linux
#import "UXGtkDriver.xc"
#else
#import "UXAppKitDriver.xc"
extern i32 ux_ak_test_menu_validate(u8* title);
extern i32 ux_ak_test_menu_choose_in(i32 handle, u8* title);
extern i32 ux_ak_test_window_key_equivalent(i32 handle, u8* key, i32 shift);
#endif
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXMenu.xc"
#import "UXPasteboard.xc"

i32 gFails;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + (i32)1;
        }
    }

// A drawn view with a selection of its own (a grid of cells): it copies, pastes and selects all, and
// says no to paste when told to.  It counts what reached it and the keys that did.
class GridView : UXView
    {
    u8* did;
    i32 count;
    i32 keys;
    bool refusePaste;
    void init(void)
        {
        did = (u8*)"";
        }
    bool acceptsFirstResponder(void)
        {
        return true;
        }
    bool validateEditRole(u8* r)
        {
        if (UXStr.same(r, (u8*)"paste"))
            {
            return !refusePaste;
            }
        return UXStr.same(r, (u8*)"copy") || UXStr.same(r, (u8*)"selectAll");
        }
    bool performEditRole(u8* r)
        {
        if (!self.validateEditRole(r))
            {
            return false;
            }
        did = r;
        count = count + (i32)1;
        return true;
        }
    void keyDown(UXEvent* e)
        {
        keys = keys + (i32)1;
        }
    }
// The view above it, which cuts (the chain walking up when the grid says no).
class Holder : UXView
    {
    u8* did;
    i32 count;
    void init(void)
        {
        did = (u8*)"";
        }
    bool validateEditRole(u8* r)
        {
        return UXStr.same(r, (u8*)"cut");
        }
    bool performEditRole(u8* r)
        {
        if (!self.validateEditRole(r))
            {
            return false;
            }
        did = r;
        count = count + (i32)1;
        return true;
        }
    }

UXEvent* commandKey(u8 c)
    {
    UXEvent* e = new UXEvent();
    e.kind = (u8)UXEventKeyDown;
    e.key = (u16)c;
    e.modifiers = gUXCommandModifier;
    return e;
    }

void body(void)
    {
    gFails = (i32)0;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.setDriver(gDriver);
    app.running = true;
    gApp = app;
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Sheet", UXGeom.make((i16)0, (i16)0, (i16)400, (i16)300), content);
    app.addWindow(win);
    Holder* holder = new Holder();
    content.addSubview(holder, UXGeom.make((i16)10, (i16)40, (i16)380, (i16)250));
    GridView* grid = new GridView();
    holder.addSubview(grid, UXGeom.make((i16)0, (i16)0, (i16)380, (i16)250));
    UXTextField* field = new UXTextField();
    content.addSubview(field, UXGeom.make((i16)10, (i16)8, (i16)200, (i16)24));
    // an Edit menu of roles alone, as an app writes one
    UXMenuBar* mb = new UXMenuBar();
    UXMenu* edit = mb.addMenu((u8*)"Edit");
    UXMenuItem* undo = edit.addItem((u8*)"Undo", (callback void(UXMenuItem * sender))0).setRole((u8*)"undo").setShortcut((u8)'Z', false);
    UXMenuItem* cut = edit.addItem((u8*)"Cut", (callback void(UXMenuItem * sender))0).setRole((u8*)"cut").setShortcut((u8)'X', false);
    UXMenuItem* copy = edit.addItem((u8*)"Copy", (callback void(UXMenuItem * sender))0).setRole((u8*)"copy").setShortcut((u8)'C', false);
    UXMenuItem* paste = edit.addItem((u8*)"Paste", (callback void(UXMenuItem * sender))0).setRole((u8*)"paste").setShortcut((u8)'V', false);
    UXMenuItem* all = edit.addItem((u8*)"Select All", (callback void(UXMenuItem * sender))0).setRole((u8*)"selectAll").setShortcut((u8)'A', false);
    app.setMenuBar(mb);
    win.tree.finalise();
    win.displayAll();
    win.makeFirstResponder(grid);

    Stdio.printf("-- the chain\n");
    ck(app.editRole((u8*)"copy", false) && app.editRole((u8*)"selectAll", false), "the grid with the keyboard would copy and select all");
    ck(app.editRole((u8*)"cut", false), "...the view above it would cut (the chain walks up)");
    ck(!app.editRole((u8*)"redo", false), "...and nothing on it redoes");
    ck(copy.enabled && cut.enabled && paste.enabled && all.enabled && !undo.enabled,
       "the menu's Edit items follow the chain: Undo off, the rest on");
    copy.fire();
    ck(UXStr.same(grid.did, (u8*)"copy") && grid.count == (i32)1, "Copy chosen: the grid copies");
    cut.fire();
    ck(UXStr.same(holder.did, (u8*)"cut") && holder.count == (i32)1 && grid.count == (i32)1, "Cut chosen: the view above cuts, the grid does not");
    grid.refusePaste = true;
    grid.editStateChanged(); // the grid tells the menus: the items revalidate
    ck(!paste.enabled, "the grid saying no to paste (and saying so): Paste is off");
    grid.refusePaste = false;
    grid.editStateChanged();
    ck(paste.enabled, "...and on again when it says yes");

    Stdio.printf("-- the shortcuts\n");
    i32 k0 = grid.keys;
    ck(mb.performShortcut(commandKey((u8)'c')) && grid.count == (i32)2 && grid.keys == k0, "the command key with C: the grid copies, once, and gets no key");
    ck(mb.performShortcut(commandKey((u8)'a')) && UXStr.same(grid.did, (u8*)"selectAll") && grid.count == (i32)3, "...with A: it selects all");
    ck(!mb.performShortcut(commandKey((u8)'z')), "...with Z, which nothing takes: the shortcut goes on as a key");

#if !OS_windows && !ARCH_wasm32 && !OS_linux
    Stdio.printf("-- AppKit's own menu\n");
    ck(ux_ak_test_menu_validate((u8*)"Copy") == (i32)1 && ux_ak_test_menu_validate((u8*)"Cut") == (i32)1,
       "AppKit validates Copy and Cut on (the grid, the view above)");
    grid.refusePaste = true;
    grid.editStateChanged();
    ck(ux_ak_test_menu_validate((u8*)"Paste") == (i32)0, "...and Paste off while the grid says no");
    grid.refusePaste = false;
    grid.editStateChanged();
    ck(ux_ak_test_menu_validate((u8*)"Paste") == (i32)1, "...and on when it says yes");
    i32 c0 = grid.count;
    ck(ux_ak_test_menu_choose_in(win.handle, (u8*)"Copy") == (i32)1 && grid.count == c0 + (i32)1 && UXStr.same(grid.did, (u8*)"copy"),
       "Copy chosen in AppKit's menu reaches the grid");
    i32 c1 = grid.count;
    i32 k1 = grid.keys;
    ck(ux_ak_test_window_key_equivalent(win.handle, (u8*)"c", (i32)0) == (i32)1 && grid.count == c1 + (i32)1 && grid.keys == k1,
       "Command-C with the grid focused: copied once, before the menu, no key as well");
    i32 h0 = holder.count;
    ck(ux_ak_test_window_key_equivalent(win.handle, (u8*)"x", (i32)0) == (i32)1 && holder.count == h0 + (i32)1,
       "Command-X: the grid says no, the view above cuts");
#endif

#if OS_windows
    Stdio.printf("-- a native field (Win32)\n");
    UXWin32Driver* drv = (UXWin32Driver*)gDriver;
    pointer hw = drv.windowNative(win.handle);
    pointer edt = GetDlgItem(hw, (i32)W32_CTRL_ID_BASE + (i32)field.index);
    field.setText((u8*)"=SUM(A1:A4)");
    win.displayAll();
    win.makeFirstResponder(field);
    SetFocus(edt);
    u8 nt[64];
    nt[0] = (u8)0;
    GetWindowTextA(edt, (pointer)&nt[0], (i32)64);
    Stdio.printf("  (the native field holds: %s; it has the focus: %d)\n", &nt[0], GetFocus() == edt ? 1 : 0);
    ck(edt != (pointer)0 && app.editRole((u8*)"copy", false), "a native field with the focus: Copy is on (the field's own)");
    UXPasteboard.general().writeText((u8*)"before");
    all.fire();
    copy.fire();
    u8* got = UXPasteboard.general().text();
    Stdio.printf("  (copied: %s)\n", got != (u8*)0 ? got : (u8*)"(nil)");
    ck(got != (u8*)0 && UXStr.same(got, (u8*)"=SUM(A1:A4)") && grid.count >= (i32)3, "Select All then Copy chosen: the field selects and copies its own text");
#endif
    Stdio.printf(gFails == (i32)0 ? "PASS: edit roles\n" : "FAIL: %d check(s)\n", gFails);
    }

void main(void)
    {
#if OS_windows
    gDriver = new UXWin32Driver();
#elif ARCH_wasm32
    gDriver = new UXWebDriver();
#elif OS_linux
    gDriver = new UXGtkDriver();
#else
    ux_ak_set_capture((i32)1);
    gDriver = new UXAppKitDriver();
#endif
    body();
    }
