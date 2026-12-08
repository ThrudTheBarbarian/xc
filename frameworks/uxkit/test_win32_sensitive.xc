// test_win32_sensitive.xc — UXTextField/UXTextView.setSensitive on Win32 (run_win32_sensitive.sh, Wine):
// a sensitive EDIT keeps no undo of what is typed (a plain one can undo), a sensitive field never
// reaches the input tap, and wipe() empties a field and a text view and zeroes the text UXKit held.
#import <Stdio.xc>
#import "UXWin32Driver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXTextView.xc"

i32 gFails = 0;
i32 gTapped = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
void tap(UXEvent* e)
    {
    if ((i32)e.kind == (i32)UXEventTextChanged)
        {
        gTapped = gTapped + 1;
        }
    }
// type "x" into the EDIT as a user's edit (undoable), and ask whether it can be undone
i32 typeAndCanUndo(UXTextField* f)
    {
    W32Field* r = (W32Field*)f.editor;
    if (r == (W32Field*)0 || r.ctl == (pointer)0)
        {
        return (i32)-1;
        }
    SendMessageA(r.ctl, (u32)EM_REPLACESEL, (pointer)1, (pointer) "x");
    return (i32)(i64)SendMessageA(r.ctl, (u32)EM_CANUNDO, (pointer)0, (pointer)0);
    }
void main(void)
    {
    UXWin32Driver* d = new UXWin32Driver();
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    if (!d.boot(&sw, &sh))
        {
        Stdio.printf("SKIP: no Windows\n");
        return;
        }
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)d);
    gApp = app;
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Restore", UXGeom.make((i16)40, (i16)40, (i16)480, (i16)320), content);
    app.addWindow(win);
    UXTextField* plain = new UXTextField();
    content.addSubview(plain, UXGeom.make((i16)20, (i16)20, (i16)200, (i16)24));
    UXTextField* phrase = new UXTextField();
    content.addSubview(phrase, UXGeom.make((i16)240, (i16)20, (i16)220, (i16)24));
    phrase.setSensitive(true);
    UXTextView* words = new UXTextView();
    content.addSubview(words, UXGeom.make((i16)20, (i16)60, (i16)440, (i16)120));
    words.setSensitive(true);
    win.tree.finalise();
    win.displayAll();
    i32 up = typeAndCanUndo(plain);
    i32 us = typeAndCanUndo(phrase);
    Stdio.printf("  (can undo: plain %d, sensitive %d)\n", up, us);
    ck(up == (i32)1 && us == (i32)0, "a sensitive field keeps no undo of what is typed (a plain one can undo)");
    app.setEventTap(&tap);
    plain.fieldDidChange();
    i32 afterPlain = gTapped;
    phrase.fieldDidChange();
    ck(afterPlain == (i32)1 && gTapped == (i32)1, "a sensitive field's edits never reach the input tap");
    phrase.setText((u8*)"abandon ability able");
    u8* buf = phrase.text();
    phrase.wipe();
    win.displayAll();
    bool zero = true;
    for (i32 i = (i32)0; i < (i32)phrase.cap; i = i + (i32)1)
        {
        zero = zero && buf[i] == (u8)0;
        }
    ck(zero, "wipe zeroes the field's buffer");
    words.setText(String.withCString("abandon ability able about above"));
    u8* hb = words.model._text.cString();
    words.wipe();
    ck(hb[0] == (u8)0 && words.text().byteLength() == (u32)0, "wipe empties the text view and zeroes the text it held");
    Stdio.printf(gFails == (i32)0 ? "PASS: sensitive input (Win32)\n" : "FAIL: %d check(s)\n", gFails);
    }
