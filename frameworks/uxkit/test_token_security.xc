// test_token_security.xc — UXTokenField's security states for a compose window, and UXBanner: a chip per
// state (lock; lock with "group"; lock with "S/MIME"; envelope and clock, held; open lock, dashed, in
// the clear; red and struck through, refused), badges widening their chips, the strike in a refused
// chip's pixels, a Bcc line's "sent separately" note, and a banner sized to its words in its tints.
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXTokenField.xc"
#import "UXBanner.xc"
#import "UXLibc.xc"

void ux_ak_set_capture(i32 on);
i32 ux_ak_window_snapshot(i32 handle, i32 x, i32 y, i32 w, i32 h, u32* out);

i32 gFails = 0;
void ck(bool ok, u8* what, i32 v)
    {
    Stdio.printf("  %s %s (%d)\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what, v);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
bool same(u8* a, u8* b)
    {
    i32 i = (i32)0;
    while (a[i] != (u8)0 && a[i] == b[i])
        {
        i = i + (i32)1;
        }
    return a[i] == b[i];
    }
// The e3mail states, by address: the label is the part before the @.
class States : Object<UXTokenFieldDelegate>
    {
    i32 styleForToken(UXTokenField* f, u8* v)
        {
        if (same(v, (u8*)"ann@example.org") || same(v, (u8*)"grp@example.org") || same(v, (u8*)"smi@example.org")) { return (i32)UX_TOKEN_SECURE; }
        if (same(v, (u8*)"new@example.org")) { return (i32)UX_TOKEN_HELD; }
        if (same(v, (u8*)"dav@example.org")) { return (i32)UX_TOKEN_OPEN_LOCK | (i32)UX_TOKEN_PROVISIONAL; }
        if (same(v, (u8*)"bad@example.org")) { return (i32)UX_TOKEN_INVALID | (i32)UX_TOKEN_STRUCK; }
        return (i32)0;
        }
    u8* badgeForToken(UXTokenField* f, u8* v)
        {
        if (same(v, (u8*)"grp@example.org")) { return (u8*)"group"; }
        if (same(v, (u8*)"smi@example.org")) { return (u8*)"S/MIME"; }
        return (u8*)0;
        }
    u8* labelForToken(UXTokenField* f, u8* v)
        {
        return (u8*)"Name"; // one label for all: the widths differ only by what the state adds
        }
    }
States* gStates;
UXTokenItem* item(UXTokenField* f, i32 k)
    {
    return (UXTokenItem* ?)f.tokens.get((u16)k);
    }
bool dimGrey(u32 p)
    {
    i32 r = (i32)((p >> (u32)16) & (u32)255);
    i32 b = (i32)(p & (u32)255);
    return r < (i32)200 && r > (i32)60 && (r - b < (i32)20 && b - r < (i32)20);
    }
// two colours plainly different (ink against the chip's own fill)
bool far(u32 a, u32 b)
    {
    i32 d = (i32)0;
    for (u32 sh = (u32)0; sh < (u32)24; sh = sh + (u32)8)
        {
        i32 x = (i32)((a >> sh) & (u32)255) - (i32)((b >> sh) & (u32)255);
        d = d + (x < (i32)0 ? (i32)0 - x : x);
        }
    return d > (i32)90;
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
    gApp = app;
    gStates = new States();
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Compose", UXGeom.make((i16)0, (i16)0, (i16)600, (i16)300), content);
    app.addWindow(win);
    UXBanner* warn = new UXBanner();
    warn.setText((u8*)"Dave will receive this unencrypted, so anyone who sees his copy can read it.");
    content.addSubview(warn, UXGeom.make((i16)0, (i16)0, (i16)600, (i16)warn.preferredHeight((i32)600)));
    UXTokenField* to = new UXTokenField();
    content.addSubview(to, UXGeom.make((i16)10, (i16)50, (i16)580, (i16)60));
    to.setDelegate(gStates);
    UXTokenField* bcc = new UXTokenField();
    content.addSubview(bcc, UXGeom.make((i16)10, (i16)120, (i16)580, (i16)30));
    win.tree.finalise();
    to.addToken((u8*)"plain@example.org");
    to.addToken((u8*)"ann@example.org");
    to.addToken((u8*)"grp@example.org");
    to.addToken((u8*)"smi@example.org");
    to.addToken((u8*)"new@example.org");
    to.addToken((u8*)"dav@example.org");
    to.addToken((u8*)"bad@example.org");
    bcc.addToken((u8*)"zed@example.org");
    bcc.setNote((u8*)"sent separately");
    win.displayAll();

    i32 w0 = to.chipWidth(item(to, 0));
    ck(to.chipWidth(item(to, 1)) == w0 + (i32)12, "a lock takes room before the label", to.chipWidth(item(to, 1)) - w0);
    ck(to.chipWidth(item(to, 2)) > to.chipWidth(item(to, 1)) && to.chipWidth(item(to, 3)) > to.chipWidth(item(to, 2)),
       "a badge widens its chip (group, then the longer S/MIME)", to.chipWidth(item(to, 3)));
    ck(to.chipWidth(item(to, 4)) == w0 + (i32)20, "the envelope and clock take room too", to.chipWidth(item(to, 4)) - w0);
    ck(to.chipWidth(item(to, 5)) == w0 + (i32)15 && to.styleOf(item(to, 5)) == ((i32)UX_TOKEN_OPEN_LOCK | (i32)UX_TOKEN_PROVISIONAL),
       "in the clear: an open lock (its shackle standing out), a dashed outline", to.styleOf(item(to, 5)));

    u32* px = (u32*)malloc((u32)(600 * 300 * 4));
    ux_ak_window_snapshot(win.handle, (i32)0, (i32)0, (i32)600, (i32)300, px);
    // the refused chip: a red line through the label's middle (at y + 11), from just inside its start
    UXRect ta = to.chips.absoluteFrame();
    UXTokenItem* bad = item(to, 6);
    u32 sp = px[((i32)ta.y + (i32)bad.y + (i32)11) * (i32)600 + (i32)ta.x + (i32)bad.x + (i32)12];
    i32 sr = (i32)((sp >> (u32)16) & (u32)255);
    i32 sg = (i32)((sp >> (u32)8) & (u32)255);
    ck(sr > (i32)150 && sg < (i32)90, "refused: struck through in red", (i32)(sp & (u32)$FFFFFF));
    // the open lock looks open: its shackle's top, swung up and right, is ink where a closed lock has none
    UXTokenItem* openIt = item(to, 5);
    UXTokenItem* shutIt = item(to, 1);
    i32 ox = (i32)ta.x + (i32)openIt.x + (i32)17;
    i32 oy = (i32)ta.y + (i32)openIt.y + (i32)3;
    i32 cx = (i32)ta.x + (i32)shutIt.x + (i32)17;
    i32 cy = (i32)ta.y + (i32)shutIt.y + (i32)3;
    u32 op = px[oy * (i32)600 + ox];
    u32 obg = px[oy * (i32)600 + (i32)ta.x + (i32)openIt.x + (i32)4];
    u32 cp = px[cy * (i32)600 + cx];
    u32 cbg = px[cy * (i32)600 + (i32)ta.x + (i32)shutIt.x + (i32)4];
    ck(far(op, obg) && !far(cp, cbg), "an open lock's shackle stands open (a closed lock's does not)", (i32)(op & (u32)$FFFFFF));
    // the Bcc note: dim grey text after the chip
    UXRect ba = bcc.chips.absoluteFrame();
    bool noteInk = false;
    for (i32 dx = (i32)0; dx < (i32)80 && !noteInk; dx = dx + (i32)1)
        {
        for (i32 dy = (i32)4; dy < (i32)18 && !noteInk; dy = dy + (i32)1)
            {
            noteInk = dimGrey(px[((i32)ba.y + (i32)bcc.noteY + dy) * (i32)600 + (i32)ba.x + (i32)bcc.noteX + dx]);
            }
        }
    ck(bcc.noteX > item(bcc, 0).x + item(bcc, 0).w && noteInk, "a Bcc line's note shows after its chips", (i32)bcc.noteX);
    UXRect bf = bcc.textField().frame();
    ck((i32)bf.x > (i32)bcc.noteX, "...and the text field after the note", (i32)bf.x);
    // the banner: amber, sized to its words, taller when they wrap more
    u32 bp = px[(i32)10 * (i32)600 + (i32)300];
    ck((bp & (u32)$FFFFFF) == (u32)$FFF4D6, "a warning banner is amber", (i32)(bp & (u32)$FFFFFF));
    u32 edge = px[(i32)10 * (i32)600 + (i32)1];
    ck((edge & (u32)$FFFFFF) == (u32)$E3A008, "...with its bar down the left", (i32)(edge & (u32)$FFFFFF));
    ck(warn.preferredHeight((i32)200) > warn.preferredHeight((i32)600), "narrower, it wraps to more lines and grows", warn.preferredHeight((i32)200));
    free((pointer)px);
    Stdio.printf(gFails == (i32)0 ? "PASS: token security states and banners\n" : "FAIL: %d check(s)\n", gFails);
    }
