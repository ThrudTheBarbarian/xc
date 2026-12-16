// clip_private_body.xc — the checks every backend's private-clipboard test shares
// (test_*_clip_private.xc): with a board of the app's own in the clipboard's place
// (UXPasteboard.setGeneral), the native text controls -- two fields and a text view -- cut, copy and
// paste through it, the system clipboard keeps what it had, what the app writes to the board a native
// paste reads, and setGeneral(nil) gives the native controls the system clipboard back.  Each backend's
// test fills in ClipNative: the system clipboard, and the native control's own cut, copy and paste as
// the user's key or Edit menu reaches it.
#import <Stdio.xc>
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXControl.xc"
#import "UXTextView.xc"
#import "UXPasteboard.xc"

i32 gCpFails = 0;
void cpCk(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gCpFails = gCpFails + 1;
        }
    }
bool cpSame(u8* a, u8* b)
    {
    if (a == (u8*)0 || b == (u8*)0)
        {
        return false;
        }
    i32 i = (i32)0;
    while (a[i] != (u8)0 && a[i] == b[i])
        {
        i = i + (i32)1;
        }
    return a[i] == b[i];
    }
u8* cpShow(u8* s)
    {
    return s != (u8*)0 ? s : (u8*)"(none)";
    }

class ClipNative
    {
    // the system clipboard's text, put there as another app would, and read back
    void systemSet(u8* s)
        {
        }
    u8* systemText(void)
        {
        return (u8*)0;
        }
    // role ("copy", "cut", "paste") carried out by v's native control, which has the keyboard, the way
    // the platform's key or Edit menu does it; false where it could not be
    bool act(UXView* v, u8* role)
        {
        return false;
        }
    // time for the platform to deliver what the action posted (the web page's events)
    void settle()
        {
        }
    }

class ClipViews
    {
    UXTextField* fa;
    UXTextField* fb;
    UXTextView* tv;
    }

i32 clipPrivateRun(UXWindow* w, UXView* c, ClipNative* n)
    {
    ClipViews* v = new ClipViews();
    v.fa = new UXTextField();
    c.addSubview(v.fa, UXGeom.make((i16)10, (i16)10, (i16)240, (i16)22));
    v.fb = new UXTextField();
    c.addSubview(v.fb, UXGeom.make((i16)10, (i16)40, (i16)240, (i16)22));
    v.tv = new UXTextView();
    c.addSubview(v.tv, UXGeom.make((i16)10, (i16)70, (i16)300, (i16)90));
    w.displayAll();
    Stdio.printf("a private board in the clipboard's place: native fields and a %s text view\n",
                 v.tv.isNative() ? (u8*)"native" : (u8*)"drawn");
    n.systemSet((u8*)"the user's own copy");
    cpCk(cpSame(n.systemText(), (u8*)"the user's own copy"), "the system clipboard holds the user's copy");

    UXPasteboard* mine = new UXPasteboard();
    UXPasteboard.setGeneral(mine);
    cpCk(mine.viaDriver, "setGeneral: the native controls go through the driver's private store");

    // copy in a native field
    v.fa.setText((u8*)"alpha beta");
    w.makeFirstResponder((UXResponder*)v.fa);
    v.fa.setSelection((i32)0, (i32)5);
    i32 m0 = mine.currentChangeCount();
    bool did = n.act((UXView*)v.fa, (u8*)"copy");
    n.settle();
    Stdio.printf("  (the board holds: %s; the system: %s)\n", cpShow(mine.text()), cpShow(n.systemText()));
    cpCk(did && cpSame(mine.text(), (u8*)"alpha"), "copy in a native field: the private board has it");
    cpCk(mine.currentChangeCount() != m0, "...and the board's change count moves");
    cpCk(cpSame(n.systemText(), (u8*)"the user's own copy"), "...and the system clipboard is untouched");

    // paste into the other field
    v.fb.setText((u8*)"");
    w.makeFirstResponder((UXResponder*)v.fb);
    did = n.act((UXView*)v.fb, (u8*)"paste");
    n.settle();
    Stdio.printf("  (the second field holds: %s)\n", cpShow(v.fb.text()));
    cpCk(did && cpSame(v.fb.text(), (u8*)"alpha"), "paste in the other native field: the board's text");

    // cut in the first field
    w.makeFirstResponder((UXResponder*)v.fa);
    v.fa.setSelection((i32)6, (i32)4);
    did = n.act((UXView*)v.fa, (u8*)"cut");
    n.settle();
    Stdio.printf("  (after cut the field holds: %s; the board: %s)\n", cpShow(v.fa.text()), cpShow(mine.text()));
    cpCk(did && cpSame(v.fa.text(), (u8*)"alpha ") && cpSame(mine.text(), (u8*)"beta"), "cut in a native field: the text goes to the board and out of the field");
    cpCk(cpSame(n.systemText(), (u8*)"the user's own copy"), "...and the system clipboard is still untouched");

    // the text view: paste in, copy out
    v.tv.setText(String.withCString((u8*)""));
    w.makeFirstResponder((UXResponder*)v.tv);
    did = n.act((UXView*)v.tv, (u8*)"paste");
    n.settle();
    Stdio.printf("  (the text view holds: %s)\n", cpShow(v.tv.text().cString()));
    cpCk(did && cpSame(v.tv.text().cString(), (u8*)"beta"), "paste in the text view: the board's text");
    v.tv.setText(String.withCString((u8*)"gamma delta"));
    v.tv.setSelectedRange(Range.make((i32)6, (i32)5));
    did = n.act((UXView*)v.tv, (u8*)"copy");
    n.settle();
    cpCk(did && cpSame(mine.text(), (u8*)"delta"), "copy in the text view: the private board has it");
    cpCk(cpSame(n.systemText(), (u8*)"the user's own copy"), "...and the system clipboard is untouched");

    // what the app writes to the board, a native paste reads
    mine.writeText((u8*)"from the app");
    v.fb.setText((u8*)"");
    w.makeFirstResponder((UXResponder*)v.fb);
    did = n.act((UXView*)v.fb, (u8*)"paste");
    n.settle();
    cpCk(did && cpSame(v.fb.text(), (u8*)"from the app"), "the app's own write to the board: a native paste reads it");
    cpCk(cpSame(n.systemText(), (u8*)"the user's own copy"), "...and it never reached the system clipboard");

    // the board's text comes home when it leaves; the native controls have the system's again
    w.makeFirstResponder((UXResponder*)v.fa);
    v.fa.setText((u8*)"last copy");
    v.fa.setSelection((i32)0, (i32)9);
    n.act((UXView*)v.fa, (u8*)"copy");
    n.settle();
    UXPasteboard.setGeneral((UXPasteboard*)0);
    cpCk(!mine.viaDriver && cpSame(mine.text(), (u8*)"last copy"), "setGeneral(nil): the board keeps the last native copy");
    cpCk(cpSame(UXPasteboard.general().text(), (u8*)"the user's own copy") || UXPasteboard.general().text() == (u8*)0,
         "...and general() is the system clipboard again");
    v.fb.setText((u8*)"");
    w.makeFirstResponder((UXResponder*)v.fb);
    did = n.act((UXView*)v.fb, (u8*)"paste");
    n.settle();
    Stdio.printf("  (pasted from the system: %s)\n", cpShow(v.fb.text()));
    cpCk(did && cpSame(v.fb.text(), (u8*)"the user's own copy"), "...and a native paste reads the system clipboard");
    w.makeFirstResponder((UXResponder*)v.fa);
    v.fa.setText((u8*)"to the system");
    v.fa.setSelection((i32)0, (i32)13);
    did = n.act((UXView*)v.fa, (u8*)"copy");
    n.settle();
    cpCk(did && cpSame(n.systemText(), (u8*)"to the system"), "...and a native copy reaches it");
    return gCpFails;
    }
