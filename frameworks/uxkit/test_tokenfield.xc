// test_tokenfield.xc — UXTokenField, the recipients line of a mail client: typed text becomes a token
// at a comma, a semicolon or Return; the delegate completes, checks, labels and styles the tokens; the
// chips wrap and the text field follows the last; a press on a chip selects it and its x removes it.
// Typing is the field's own text and change notice, as a native field sends them (AppKit headless).
#import <Stdio.xc>
#import "UXLibc.xc"
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXTokenField.xc"
#import "UXGeometry.xc"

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
    if (a == (u8*)0 || b == (u8*)0)
        {
        return a == b;
        }
    i32 i = (i32)0;
    while (a[i] != (u8)0 && a[i] == b[i])
        {
        i = i + (i32)1;
        }
    return a[i] == b[i];
    }
bool startsWith(u8* s, u8* p)
    {
    i32 i = (i32)0;
    while (p[i] != (u8)0)
        {
        if (s[i] != p[i])
            {
            return false;
            }
        i = i + (i32)1;
        }
    return true;
    }
class Contacts : Object<UXTokenFieldDelegate>
    {
    i32 changes;
    u8* labelForToken(UXTokenField* f, u8* value)
        {
        if (same(value, (u8*)"alice@example.com")) { return (u8*)"Alice Liddell"; }
        return (u8*)0;
        }
    i32 styleForToken(UXTokenField* f, u8* value)
        {
        if (same(value, (u8*)"alice@example.com")) { return (i32)UX_TOKEN_SECURE; }
        if (same(value, (u8*)"carol@example.org")) { return (i32)UX_TOKEN_PROVISIONAL; }
        return (i32)0;
        }
    u8* valueForText(UXTokenField* f, u8* text)
        {
        i32 i = (i32)0;
        while (text[i] != (u8)0)
            {
            if (text[i] == (u8)64) { return text; } // an address has an @
            i = i + (i32)1;
            }
        return (u8*)0;
        }
    Array<String>* completionsFor(UXTokenField* f, u8* prefix)
        {
        Array<String>* out = new Array();
        if (startsWith((u8*)"alice@example.com", prefix)) { out.add(String.withCString((u8*)"alice@example.com")); }
        if (startsWith((u8*)"albert@example.com", prefix)) { out.add(String.withCString((u8*)"albert@example.com")); }
        if (startsWith((u8*)"bob@example.com", prefix)) { out.add(String.withCString((u8*)"bob@example.com")); }
        return out;
        }
    void tokensDidChange(UXTokenField* f)
        {
        changes = changes + (i32)1;
        }
    }
// A delegate with none of the optional methods: every call to it is a null callback, skipped.
class Bare : Object<UXTokenFieldDelegate>
    {
    }
Bare* gBare;
void type(UXTokenField* f, u8* s)
    {
    f.textField().setText(s);
    f.textField().fieldDidChange();
    }
void press(UXTokenField* f, i32 x, i32 y)
    {
    UXRect a = f.chips.absoluteFrame();
    UXEvent* e = new UXEvent();
    e.x = (i16)((i32)a.x + x);
    e.y = (i16)((i32)a.y + y);
    f.chips.mouseDown(e);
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
    Contacts* c = new Contacts();
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Compose", UXGeom.make((i16)0, (i16)0, (i16)420, (i16)240), content);
    app.addWindow(win);
    UXTokenField* to = new UXTokenField();
    content.addSubview(to, UXGeom.make((i16)10, (i16)10, (i16)300, (i16)80));
    to.setDelegate(c);
    to.setPlaceholder((u8*)"To");
    win.tree.finalise();
    win.displayAll();

    type(to, (u8*)"bob@example.com,");
    ck(to.tokenCount() == (i32)1 && same(to.tokenAt((i32)0), (u8*)"bob@example.com"), "a comma makes the text a token", to.tokenCount());
    ck(same(to.typedText(), (u8*)"") && c.changes == (i32)1, "...the field empties and the delegate hears it", c.changes);
    type(to, (u8*)"al");
    ck(to.completionCount() == (i32)2 && same(to.completionAt((i32)0), (u8*)"alice@example.com"), "typing shows the completions",
       to.completionCount());
    UXRect ef = to.textField().absoluteFrame();
    UXRect lf = to.list.absoluteFrame();
    ck((i32)lf.y >= (i32)ef.y + (i32)ef.h && (i32)lf.x == (i32)ef.x, "...in a list under the text field", (i32)lf.y);
    to.textField().fieldDidSubmit();
    ck(to.tokenCount() == (i32)2 && same(to.tokenAt((i32)1), (u8*)"alice@example.com"), "Return takes the first completion",
       to.tokenCount());
    ck(!to.completionsShown(), "...and the list goes", (i32)0);
    type(to, (u8*)"  nonsense ;");
    ck(to.tokenCount() == (i32)2 && same(to.typedText(), (u8*)"  nonsense "), "text the delegate refuses stays in the field",
       to.tokenCount());
    type(to, (u8*)"  carol@example.org ");
    to.textField().fieldDidSubmit();
    ck(to.tokenCount() == (i32)3 && same(to.tokenAt((i32)2), (u8*)"carol@example.org"), "Return with no completion: the text, trimmed",
       to.tokenCount());
    type(to, (u8*)"b");
    UXRect la = to.list.absoluteFrame();
    UXEvent* e = new UXEvent();
    e.x = (i16)((i32)la.x + (i32)20);
    e.y = (i16)((i32)la.y + (i32)UX_TOKEN_ROW / (i32)2);
    to.list.mouseDown(e);
    ck(to.tokenCount() == (i32)4 && same(to.tokenAt((i32)3), (u8*)"bob@example.com"), "a press on a completion takes it",
       to.tokenCount());

    // the chips: labels, styles and the wrap
    UXTokenItem* bob = (UXTokenItem* ?)to.tokens.get((u16)0);
    UXTokenItem* alice = (UXTokenItem* ?)to.tokens.get((u16)1);
    ck(same(to.labelOf(alice), (u8*)"Alice Liddell") && same(to.labelOf(bob), (u8*)"bob@example.com"),
       "a token shows the delegate's label, else its value", (i32)0);
    ck(to.chipWidth(alice) > to.chipWidth(bob) - (i32)40 && to.styleOf(alice) == (i32)UX_TOKEN_SECURE, "...and its style (a lock)",
       to.styleOf(alice));
    UXTokenItem* last = (UXTokenItem* ?)to.tokens.get((u16)3);
    ck((i32)last.y > (i32)bob.y, "four chips do not fit one line of 300: they wrap", (i32)last.y);
    UXRect tf = to.textField().frame();
    ck((i32)tf.y >= (i32)last.y && ((i32)tf.y > (i32)last.y || (i32)tf.x >= (i32)last.x + (i32)last.w), "the text field follows the last chip",
       (i32)tf.x);
    ck(to.contentHeight() == (i32)tf.y + (i32)UX_TOKEN_H + (i32)2, "contentHeight covers the lines", to.contentHeight());

    // presses
    press(to, (i32)alice.x + (i32)10, (i32)alice.y + (i32)8);
    ck(to.selectedToken() == (i32)1, "a press on a chip selects it", to.selectedToken());
    press(to, (i32)alice.x + (i32)10, (i32)alice.y + (i32)8);
    ck(to.selectedToken() == (i32)-1, "...a second press lets it go", to.selectedToken());
    i32 before = c.changes;
    press(to, (i32)bob.x + (i32)bob.w - (i32)8, (i32)bob.y + (i32)10);
    ck(to.tokenCount() == (i32)3 && same(to.tokenAt((i32)0), (u8*)"alice@example.com") && c.changes == before + (i32)1,
       "its x removes it", to.tokenCount());
    to.removeAllTokens();
    to.addToken((u8*)"dave@example.net");
    ck(to.tokenCount() == (i32)1 && to.textField().frame().y == (i16)2, "the app sets the tokens; the field back on line one",
       to.tokenCount());
    to.addToken((u8*)"carol@example.org");
    win.displayAll();
    // what shows: dave's chip filled, carol's (provisional) only outlined
    u32* px = (u32*)malloc((u32)(420 * 240 * 4));
    ux_ak_window_snapshot(win.handle, (i32)0, (i32)0, (i32)420, (i32)240, px);
    UXRect ca = to.chips.absoluteFrame();
    UXTokenItem* dave = (UXTokenItem* ?)to.tokens.get((u16)0);
    UXTokenItem* carol = (UXTokenItem* ?)to.tokens.get((u16)1);
    u32 dp = px[((i32)ca.y + (i32)dave.y + (i32)11) * (i32)420 + (i32)ca.x + (i32)dave.x + (i32)4];
    u32 cp = px[((i32)ca.y + (i32)carol.y + (i32)11) * (i32)420 + (i32)ca.x + (i32)carol.x + (i32)4];
    i32 db = (i32)(dp & (u32)255);
    i32 dr = (i32)((dp >> (u32)16) & (u32)255);
    ck(db > (i32)235 && dr < (i32)235 && dr > (i32)200, "a chip is drawn: the pale blue fill", (i32)dp);
    ck((cp & (u32)$FFFFFF) != (dp & (u32)$FFFFFF), "a provisional chip has no fill", (i32)cp);
    free((pointer)px);
    gBare = new Bare();
    to.setDelegate(gBare);
    to.removeAllTokens();
    type(to, (u8*)"xavier@example.org,");
    type(to, (u8*)"zz");
    ck(to.tokenCount() == (i32)1 && same(to.tokenAt((i32)0), (u8*)"xavier@example.org") && same(to.labelOf((UXTokenItem* ?)to.tokens.get((u16)0)), (u8*)"xavier@example.org") &&
       !to.completionsShown(), "a delegate with no optional methods: the text as typed, the value as the label, no completions", to.tokenCount());
    Stdio.printf(gFails == (i32)0 ? "PASS: token field\n" : "FAIL: %d check(s)\n", gFails);
    }
