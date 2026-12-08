// test_gtk_sensitive.xc — UXTextField/UXTextView.setSensitive on GTK 4 (run_gtk_linux.sh
// test_gtk_sensitive, Xvfb): a sensitive entry and text view have input hints that exclude spellcheck and
// learning, the password purpose with the text still shown, and no undo, while plain ones keep theirs;
// sensitive off puts them back; a sensitive field never reaches the input tap; wipe() empties a
// field and a text view and zeroes the text UXKit held.
#import <Stdio.xc>
#import "UXGtkDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXTextView.xc"
extern i32 ux_gtk_test_input_services(i32 handle, i32 node);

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
    win.open((u8*)"Restore", UXGeom.make((i16)40, (i16)40, (i16)480, (i16)320), content);
    app.addWindow(win);
    UXTextField* plain = new UXTextField();
    content.addSubview(plain, UXGeom.make((i16)20, (i16)20, (i16)200, (i16)24));
    UXTextField* phrase = new UXTextField();
    content.addSubview(phrase, UXGeom.make((i16)240, (i16)20, (i16)220, (i16)24));
    phrase.setSensitive(true);
    UXTextView* notes = new UXTextView();
    content.addSubview(notes, UXGeom.make((i16)20, (i16)60, (i16)200, (i16)120));
    UXTextView* words = new UXTextView();
    content.addSubview(words, UXGeom.make((i16)240, (i16)60, (i16)220, (i16)120));
    words.setSensitive(true);
    win.tree.finalise();
    win.displayAll();
    i32 h = win.handle;

    i32 fp = ux_gtk_test_input_services(h, (i32)plain.index);
    i32 fs = ux_gtk_test_input_services(h, (i32)phrase.index);
    i32 tp = ux_gtk_test_input_services(h, (i32)notes.index);
    i32 ts = ux_gtk_test_input_services(h, (i32)words.index);
    Stdio.printf("  (services: plain field %d, sensitive field %d, plain text view %d, sensitive text view %d)\n", fp, fs, tp, ts);
    ck(fs == (i32)0, "a sensitive entry excludes spellcheck and learning, has no undo and still shows its text");
    ck(fp > (i32)0, "...a plain entry keeps its own");
    ck(ts == (i32)0, "a sensitive text view has every text service off and no undo");
    ck(tp > (i32)0 && (tp & (i32)8) != (i32)0, "...a plain text view keeps its own");
    words.setSensitive(false);
    ck((ux_gtk_test_input_services(h, (i32)words.index) & (i32)4) != (i32)0, "sensitive off gives the text view its undo back");
    words.setSensitive(true);

    // the input tap: a plain field's edits are recorded, a sensitive one's never
    app.setEventTap(&tap);
    plain.setText((u8*)"hello");
    plain.fieldDidChange();
    i32 afterPlain = gTapped;
    phrase.setText((u8*)"abandon ability able");
    phrase.fieldDidChange();
    ck(afterPlain == (i32)1 && gTapped == (i32)1, "a sensitive field's edits never reach the input tap");

    // wipe: the field
    win.displayAll();
    u8* buf = phrase.text();
    phrase.wipe();
    win.displayAll();
    bool zero = true;
    for (i32 i = (i32)0; i < (i32)phrase.cap; i = i + (i32)1)
        {
        zero = zero && buf[i] == (u8)0;
        }
    ck(zero, "wipe zeroes the field's buffer");
    // ...and the text view
    words.setText(String.withCString("abandon ability able about above"));
    String* held = words.model._text; // the string the view holds (text() would hand out a copy)
    u8* hb = held.cString();
    words.wipe();
    ck(hb[0] == (u8)0 && hb[5] == (u8)0 && words.text().byteLength() == (u32)0, "wipe empties the text view and zeroes the text it held");
    Stdio.printf(gFails == (i32)0 ? "PASS: sensitive input (GTK)\n" : "FAIL: %d check(s)\n", gFails);
    }
