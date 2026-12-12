// test_field_selection.xc — a text field's caret and selection for formula editing (UXTextField
// selectionStart, selectionLength, setSelection, replaceSelection) and Tab, Shift-Tab and Return offered to
// its owner first (setOnKey).  "=SUM(range)" with "range" selected and a reference typed over it; the
// same with "é" and an emoji, whose positions count code points; the user's caret move read back; Tab
// taken by the owner, and Tab declined moving the focus on; Return taken, and Return declined submitting.
// The native field answers where the backend has one (AppKit's field editor, the Win32 EDIT, the
// GtkEntry, the UITextField, the EditText); on the web under node there is no page, and UXKit keeps it.
//
// Views need a driver to live in a view tree: the AppKit driver in capture mode (no window shown) on
// macOS, the Win32 driver under Wine on win64, the GTK driver under Xvfb on Linux, the web driver under
// node on wasm32, and the iOS simulator's and Android emulator's own (run_field_selection.sh).
#import <Stdio.xc>
#if OS_windows
#import "UXWin32Driver.xc"
i32 PostMessageA(pointer hwnd, u32 msg, pointer w, pointer l);
pointer SetFocus(pointer hwnd);
i32 GetKeyboardState(pointer keys);
i32 SetKeyboardState(pointer keys);
#elif OS_android
#import "UXAndroidDriver.xc"
extern void ux_and_set_entry(pointer fn);
extern void ux_and_shell_run(void);
extern void ux_and_quit(i32 rc);
extern i32 ux_and_test_focus(i32 handle, i32 node);
extern void ux_and_test_press_meta(i32 handle, i32 keycode, i32 meta);
extern i32 ux_and_test_field_key(i32 handle, i32 node, i32 keycode);
#elif OS_ios
#import "UXIosDriver.xc"
extern void ux_ios_set_entry(pointer fn);
extern void ux_ios_shell_run(void);
extern void ux_ios_quit(i32 rc);
extern i32 ux_ios_test_field_key(i32 handle, i32 node, i32 k);
extern i32 ux_ios_test_focus(i32 handle, i32 node);
extern i32 ux_ios_test_field_left(i32 handle, i32 node);
#elif ARCH_wasm32
#import "UXWebDriver.xc"
#elif OS_linux
#import "UXGtkDriver.xc"
extern i32 ux_gtk_test_field_key(i32 handle, i32 node, i32 kv);
extern i32 ux_gtk_test_focus(i32 handle, i32 node);
extern i32 ux_gtk_test_field_left(i32 handle, i32 node);
#else
#import "UXAppKitDriver.xc"
extern i32 ux_ak_test_field_command(i32 handle, i32 node, u8* sel);
extern i32 ux_ak_test_field_focus(i32 handle, i32 node);
extern i32 ux_ak_test_field_editor_command(i32 handle, i32 node, u8* sel);
extern i32 ux_ak_test_tab(i32 handle, i32 shift);
extern i32 ux_ak_test_field_editor_text(i32 handle, i32 node, u8* out, i32 cap);
#endif
#import "UXApplication.xc"
#import "UXWindow.xc"

i32 gFails;
UXWindow* gWin;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + (i32)1;
        }
    }
bool same(u8* a, u8* b)
    {
    return a != (u8*)0 && b != (u8*)0 && UXStr.same(a, b);
    }

// What the field's owner hears, and whether it takes Tab and Return.
class Owner : Object
    {
    i32 changes;
    i32 submits;
    i32 lastKey;
    i32 keys;
    bool takeTab;
    bool takeReturn;
    void changed(UXTextField* f)
        {
        changes = changes + (i32)1;
        }
    void submitted(UXTextField* f)
        {
        submits = submits + (i32)1;
        }
    bool key(UXTextField* f, i32 k)
        {
        lastKey = k;
        keys = keys + (i32)1;
        if (k == (i32)UX_FIELD_KEY_TAB || k == (i32)UX_FIELD_KEY_BACKTAB)
            {
            return takeTab;
            }
        if (k == (i32)UX_FIELD_KEY_RETURN)
            {
            return takeReturn;
            }
        return false;
        }
    }

#if OS_windows
UXWin32Driver* gDrv;
// a real key at the field's EDIT: WM_KEYDOWN posted and the message loop turned, as a key press goes
void realKey(UXTextField* tf, u32 vk)
    {
    pointer hw = ((W32Field*)tf.editor).ctl;
    PostMessageA(hw, (u32)WM_KEYDOWN, (pointer)(i64)vk, (pointer)0);
    PostMessageA(hw, (u32)$0101, (pointer)(i64)vk, (pointer)0);
    MSG pm;
    for (i32 k = (i32)0; k < (i32)200 && PeekMessageA((pointer)&pm, (pointer)0, (u32)0, (u32)0, (u32)0) != (i32)0; k = k + (i32)1)
        {
        UXEvent* e = new UXEvent();
        gDrv.nextEvent((i32)0, e);
        if (e.kind == (u8)UXEventKeyDown)
            {
            gWin.dispatchKey(e);
            }
        }
    }
#endif
// the field given the keyboard, natively where the backend has a native field
void focus(UXTextField* tf)
    {
    gWin.makeFirstResponder(tf);
#if OS_windows
    SetFocus(((W32Field*)tf.editor).ctl);
#elif OS_android
    ux_and_test_focus(gWin.handle, (i32)tf.index);
#elif OS_ios
    ux_ios_test_focus(gWin.handle, (i32)tf.index);
#elif ARCH_wasm32
#elif OS_linux
    ux_gtk_test_focus(gWin.handle, (i32)tf.index);
#else
    ux_ak_test_field_focus(gWin.handle, (i32)tf.index);
#endif
    }
// the caret one character left, as the user's Left key moves it
u8* caretLeft(UXTextField* tf)
    {
#if OS_windows
    realKey(tf, (u32)$25);
    return (u8*)"a real WM_KEYDOWN at the EDIT";
#elif OS_android
    ux_and_test_field_key(gWin.handle, (i32)tf.index, (i32)21); // KEYCODE_DPAD_LEFT
    return (u8*)"a key event at the EditText";
#elif OS_ios
    ux_ios_test_field_left(gWin.handle, (i32)tf.index);
    return (u8*)"the UITextField's own positions";
#elif ARCH_wasm32
    UXEvent* e = new UXEvent();
    e.kind = (u8)UXEventKeyDown;
    e.key = (u16)UX_KEY_LEFT;
    gWin.dispatchKey(e);
    return (u8*)"the field's neutral key path";
#elif OS_linux
    ux_gtk_test_field_left(gWin.handle, (i32)tf.index);
    return (u8*)"the GtkEntry's position";
#else
    ux_ak_test_field_editor_command(gWin.handle, (i32)tf.index, (u8*)"moveLeft:");
    return (u8*)"the field editor's moveLeft:";
#endif
    }
// Tab (or Shift-Tab) at the field as the platform delivers it: true when the field's owner took it;
// where a test can see the platform move the focus, *moved says which field has it after (-1 unknown)
bool tab(UXTextField* tf, bool shift, i32* moved)
    {
    *moved = (i32)-1;
#if OS_windows
    u8 ks[256];
    GetKeyboardState((pointer)&ks[0]);
    ks[16] = shift ? (u8)$80 : (u8)0; // VK_SHIFT, as GetKeyState reads it while the key is handled
    SetKeyboardState((pointer)&ks[0]);
    realKey(tf, (u32)$09);
    ks[16] = (u8)0;
    SetKeyboardState((pointer)&ks[0]);
    return false; // the caller reads the owner's count and the window's first responder
#elif OS_android
    ux_and_test_press_meta(gWin.handle, (i32)61, shift ? (i32)$41 : (i32)0); // KEYCODE_TAB
    return false;
#elif OS_ios
    return ux_ios_test_field_key(gWin.handle, (i32)tf.index, shift ? (i32)6 : (i32)5) != (i32)0;
#elif ARCH_wasm32
    UXEvent* e = new UXEvent();
    e.kind = (u8)UXEventKeyDown;
    e.key = (u16)UX_KEY_TAB;
    e.modifiers = shift ? (u16)UX_MOD_SHIFT : (u16)0;
    gWin.dispatchKey(e);
    return false;
#elif OS_linux
    return ux_gtk_test_field_key(gWin.handle, (i32)tf.index, shift ? (i32)$FE20 : (i32)$FF09) != (i32)0;
#else
    *moved = ux_ak_test_tab(gWin.handle, shift ? (i32)1 : (i32)0);
    return false;
#endif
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
    gWin = new UXWindow();
    gWin.open((u8*)"Formula", UXGeom.make((i16)0, (i16)0, (i16)420, (i16)200), content);
    app.addWindow(gWin);
    UXTextField* f = new UXTextField();
    UXTextField* next = new UXTextField();
    content.addSubview(f, UXGeom.make((i16)10, (i16)10, (i16)300, (i16)24));
    content.addSubview(next, UXGeom.make((i16)10, (i16)50, (i16)300, (i16)24));
    Owner* o = new Owner();
    f.setOnChange(&o.changed);
    f.setOnSubmit(&o.submitted);
    f.setOnKey(&o.key);
    f.setText((u8*)"=SUM(range)");
    gWin.tree.finalise();
    gWin.displayAll();
    focus(f);
    gWin.displayAll();

    Stdio.printf("-- the selection\n");
    f.setSelection((i32)5, (i32)5);
    i32 s0 = (i32)0;
    i32 l0 = (i32)0;
    bool native = f.nativeSelection(&s0, &l0);
    Stdio.printf("  (the selection is %s's)\n", native ? (u8*)"the platform's field" : (u8*)"UXKit");
    ck(f.selectionStart() == (i32)5 && f.selectionLength() == (i32)5, "setSelection(5, 5) on \"=SUM(range)\": \"range\" selected, read back");
    i32 c0 = o.changes;
    f.replaceSelection((u8*)"A1:B4");
    Stdio.printf("  (text now \"%s\", %d change(s), caret %d+%d)\n", f.text(), o.changes - c0, f.selectionStart(), f.selectionLength());
    ck(same(f.text(), (u8*)"=SUM(A1:B4)"), "replaceSelection(\"A1:B4\"): typed over it");
    ck(o.changes == c0 + (i32)1, "...onChange once");
    ck(f.selectionStart() == (i32)10 && f.selectionLength() == (i32)0, "...the caret after what went in");
    f.setSelection((i32)4, (i32)0);
    ck(f.selectionStart() == (i32)4 && f.selectionLength() == (i32)0, "setSelection(4, 0): the caret placed, nothing selected");

    Stdio.printf("-- setText while the field has the keyboard\n");
    f.setSelection((i32)0, (i32)11); // all of it, as becoming first responder selects
    f.setText((u8*)"=B4/B$4");
    gWin.displayAll();
    f.setText((u8*)"=SUM(");
    gWin.displayAll();
    Stdio.printf("  (text \"%s\", caret %d+%d)\n", f.text(), f.selectionStart(), f.selectionLength());
    ck(same(f.text(), (u8*)"=SUM("), "setText twice on the focused field: the second text is the field's text");
    ck(f.selectionStart() == (i32)5 && f.selectionLength() == (i32)0, "...and the caret at its end, nothing selected");
#if !OS_windows && !OS_android && !OS_ios && !ARCH_wasm32 && !OS_linux
    u8 edt[64];
    i32 edOn = ux_ak_test_field_editor_text(gWin.handle, (i32)f.index, &edt[0], (i32)64);
    ck(edOn == (i32)1 && same(&edt[0], (u8*)"=SUM("), "...and the field editor (what is on screen) holds it");
#endif
    f.replaceSelection((u8*)"A1");
    ck(same(f.text(), (u8*)"=SUM(A1"), "...typing at the caret then follows it");
    f.setText((u8*)"=SUM(A1:B4)"); // back to the text the sections below expect

    Stdio.printf("-- code points: \"é\" and an emoji are one each\n");
    f.setSelection((i32)0, (i32)100);
    ck(f.selectionStart() == (i32)0 && f.selectionLength() == (i32)11, "a selection past the end is clamped to the text (11 characters)");
    f.replaceSelection((u8*)"\u00E9\U0001F600x"); // é, U+1F600, x
    ck(same(f.text(), (u8*)"\u00E9\U0001F600x"), "the text replaced whole: \"é😀x\"");
    f.setSelection((i32)1, (i32)1);
    ck(f.selectionStart() == (i32)1 && f.selectionLength() == (i32)1, "setSelection(1, 1) selects the emoji: positions count code points");
    f.replaceSelection((u8*)"y");
    ck(same(f.text(), (u8*)"\u00E9yx"), "...typed over: \"éyx\"");
    ck(f.selectionStart() == (i32)2 && f.selectionLength() == (i32)0, "...the caret after it, at 2");

    Stdio.printf("-- the user's caret\n");
    focus(f); // the user's key goes to the field with the keyboard
    f.setSelection((i32)3, (i32)0);
#if ARCH_wasm32
    // with no page (node) the field is the toolkit's own editor, which has no arrow keys; on a page the
    // browser's <input> moves the caret and answers selectionStart
    Stdio.printf("  (no page here: the caret is the browser input's, not observed under node)\n");
#else
    i32 cb = f.selectionStart();
    u8* how = caretLeft(f);
    Stdio.printf("  (moved by %s: %d to %d)\n", how, cb, f.selectionStart());
    ck(f.selectionStart() == (i32)2 && f.selectionLength() == (i32)0, "the caret moved one left by the user: read back at 2");
#endif

    Stdio.printf("-- Tab and Return through the owner first\n");
    focus(f);
    gWin.displayAll();
    o.takeTab = true;
    i32 k0 = o.keys;
    i32 moved = (i32)-1;
    tab(f, false, &moved);
    ck(o.keys == k0 + (i32)1 && o.lastKey == (i32)UX_FIELD_KEY_TAB, "Tab reaches the owner (UX_FIELD_KEY_TAB), once");
    ck(moved == (i32)-1 || moved == (i32)f.index, "...taken: the focus stays in the field");
    k0 = o.keys;
    tab(f, true, &moved);
    ck(o.keys == k0 + (i32)1 && o.lastKey == (i32)UX_FIELD_KEY_BACKTAB, "Shift-Tab reaches it as UX_FIELD_KEY_BACKTAB");
    focus(f);
    gWin.displayAll();
    o.takeTab = false;
    k0 = o.keys;
    tab(f, false, &moved);
    ck(o.keys == k0 + (i32)1 && o.lastKey == (i32)UX_FIELD_KEY_TAB, "Tab declined: the owner was asked once");
    if (moved != (i32)-1)
        {
        ck(moved == (i32)next.index, "...and the platform moved the focus on to the next field");
        }
    else
        {
#if ARCH_wasm32 || OS_windows
        ck(gWin.firstResponder == (UXResponder*)next, "...and the focus moved on to the next field");
#else
        Stdio.printf("  (the platform's own focus move is not observed here)\n");
#endif
        }
    o.takeReturn = true;
    i32 s1 = o.submits;
#if !OS_windows && !OS_android && !OS_ios && !ARCH_wasm32 && !OS_linux
    focus(f);
    i32 tookR = ux_ak_test_field_command(gWin.handle, (i32)f.index, (u8*)"insertNewline:");
    ck(tookR == (i32)1 && o.lastKey == (i32)UX_FIELD_KEY_RETURN && o.submits == s1, "Return through the field editor, taken: onSubmit not fired");
    o.takeReturn = false;
    tookR = ux_ak_test_field_command(gWin.handle, (i32)f.index, (u8*)"insertNewline:");
    ck(tookR == (i32)0, "Return declined: the field editor goes on (and ends editing as a submit)");
#else
    f.fieldReturnPressed(); // the backends' Return: GTK's activate, iOS end-on-exit, Android's IME action, Win32, the web
    ck(o.lastKey == (i32)UX_FIELD_KEY_RETURN && o.submits == s1, "Return taken by the owner: onSubmit not fired");
    o.takeReturn = false;
    f.fieldReturnPressed();
    ck(o.submits == s1 + (i32)1, "Return declined: onSubmit fired");
#endif

    Stdio.printf(gFails == (i32)0 ? "PASS: field selection\n" : "FAIL: %d check(s)\n", gFails);
#if OS_android
    ux_and_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
#elif OS_ios
    ux_ios_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
#endif
    }
void main(void)
    {
#if OS_windows
    gDrv = new UXWin32Driver();
    gDriver = gDrv;
#elif OS_android
    gDriver = new UXAndroidDriver();
    ux_and_set_entry((pointer)&body);
    ux_and_shell_run();
    return;
#elif OS_ios
    gDriver = new UXIosDriver();
    ux_ios_set_entry((pointer)&body);
    ux_ios_shell_run();
    return;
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
