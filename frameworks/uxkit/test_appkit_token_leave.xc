// test_appkit_token_leave.xc — a token field's typed text becomes a token when the focus leaves it, on
// AppKit (run_appkit_token_leave.sh): by Tab, and by a click in another field.  An address typed in full
// and never committed was no recipient at all (a mail client sent with none).
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXControl.xc"
#import "UXTokenField.xc"
void ux_ak_set_capture(i32 on);
void ux_ak_test_end_editing(i32 handle, i32 node, i32 movement);

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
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
    w.open((u8*)"New Message", UXGeom.make((i16)60, (i16)60, (i16)420, (i16)200), c);
    app.addWindow(w);
    UXTokenField* to = new UXTokenField();
    c.addSubview(to, UXGeom.make((i16)20, (i16)20, (i16)380, (i16)26));
    UXTextField* subject = new UXTextField();
    c.addSubview(subject, UXGeom.make((i16)20, (i16)70, (i16)380, (i16)24));
    w.displayAll();
    i32 h = w.handle;
    // typed in full, then Tab
    to.setEntry((u8*)"bob@example.net");
    ux_ak_test_end_editing(h, (i32)to.entry.index, (i32)$11); // NSTextMovementTab
    Stdio.printf("  (after Tab: %d token(s), typed \"%s\")\n", to.tokenCount(), to.typedText());
    ck(to.tokenCount() == (i32)1 && String.withCString(to.tokenAt((i32)0)).equals(String.withCString("bob@example.net")),
       "Tab out of a token field makes what was typed a token");
    ck(to.typedText()[0] == (u8)0, "...and the typing is empty");
    // typed, then a click in Subject (the text system's "other" movement)
    to.setEntry((u8*)"dave@example.com");
    ux_ak_test_end_editing(h, (i32)to.entry.index, (i32)0); // NSTextMovementOther
    Stdio.printf("  (after a click elsewhere: %d token(s))\n", to.tokenCount());
    ck(to.tokenCount() == (i32)2 && to.typedText()[0] == (u8)0, "a click in another field makes it a token too");
    // nothing typed: leaving adds nothing
    ux_ak_test_end_editing(h, (i32)to.entry.index, (i32)0);
    ck(to.tokenCount() == (i32)2, "leaving with nothing typed adds nothing");
    Stdio.printf(gFails == (i32)0 ? "PASS: a token field commits on leaving (AppKit)\n" : "FAIL: %d check(s)\n", gFails);
    }
