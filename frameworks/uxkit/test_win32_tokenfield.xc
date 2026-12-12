// test_win32_tokenfield.xc — UXTokenField, the recipients line of a mail client: typed text becomes a token
// at a comma, a semicolon or Return; the delegate completes, checks, labels and styles the tokens; the
// chips wrap and the text field follows the last; a press on a chip selects it and its x removes it.
// Typing is the field's own text and change notice, as a native field sends them (Win32, under Wine).
#import <Stdio.xc>
#import "UXLibc.xc"
#import "UXWin32Driver.xc"
#import "UXWin32.h.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXTokenField.xc"
#import "UXGeometry.xc"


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

void menuPick(i32 i)
    {
    gW32MenuTestPick = i;
    gW32MenuTestTitles[0] = (u8)0;
    }
u8* menuTitles(void)
    {
    return &gW32MenuTestTitles[0];
    }
// A delegate that activates tokens and gives them a menu ("Security…", "Remove"), as a compose window's
UXTokenField* gActsField;
class Acts : Object<UXTokenFieldDelegate>
    {
    i32 activated;
    i32 lastActivated;
    u8* did;
    i32 didToken;
    UXMenu* menu;
    void tokenActivated(UXTokenField* f, i32 i)
        {
        activated = activated + (i32)1;
        lastActivated = i;
        }
    UXMenu* menuForToken(UXTokenField* f, i32 i)
        {
        if (i == (i32)2)
            {
            return (UXMenu*)0; // the third token has no menu
            }
        menu = new UXMenu();
        menu.addItem((u8*)"Security...", &self.security);
        menu.addItem((u8*)"Remove", &self.remove);
        return menu;
        }
    void security(UXMenuItem* m)
        {
        did = (u8*)"security";
        didToken = gActsField.lastMenuToken;
        }
    void remove(UXMenuItem* m)
        {
        did = (u8*)"remove";
        didToken = gActsField.lastMenuToken;
        }
    }
// A press, a secondary press and a key through the window, as the pointer and the keyboard send them
void winPress(UXWindow* w, UXTokenField* f, i32 k)
    {
    UXTokenItem* it = (UXTokenItem* ?)f.tokens.get((u16)k);
    UXRect a = f.chips.absoluteFrame();
    UXEvent* e = new UXEvent();
    e.kind = (u8)UXEventMouseDown;
    e.handle = w.handle;
    e.x = (i16)((i32)a.x + (i32)it.x + (i32)10);
    e.y = (i16)((i32)a.y + (i32)it.y + (i32)8);
    w.dispatchMouse(e);
    }
void winRightPress(UXWindow* w, UXTokenField* f, i32 k)
    {
    UXTokenItem* it = (UXTokenItem* ?)f.tokens.get((u16)k);
    UXRect a = f.chips.absoluteFrame();
    UXEvent* e = new UXEvent();
    e.kind = (u8)UXEventRightMouseDown;
    e.handle = w.handle;
    e.x = (i16)((i32)a.x + (i32)it.x + (i32)10);
    e.y = (i16)((i32)a.y + (i32)it.y + (i32)8);
    w.dispatchRightMouse(e);
    }
void winKey(UXWindow* w, u16 key, u16 mods)
    {
    UXEvent* e = new UXEvent();
    e.kind = (u8)UXEventKeyDown;
    e.handle = w.handle;
    e.key = key;
    e.modifiers = mods;
    w.dispatchKey(e);
    }
class Delegate : Object<UXApplicationDelegate>
    {
    i32 applicationDidStart(UXApplication* app)
        {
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
    // ---- activating a token, and its context menu ----
    Acts* acts = new Acts();
    gActsField = to;
    to.textField().setText((u8*)""); // nothing typed left over: it would become a token as the chips take the keyboard
    to.removeAllTokens();
    to.setDelegate(acts);
    to.addToken((u8*)"bob@example.com");
    to.addToken((u8*)"alice@example.com");
    to.addToken((u8*)"carol@example.org");
    win.displayAll();
    winPress(win, to, (i32)1);
    ck(acts.activated == (i32)1 && acts.lastActivated == (i32)1 && to.selectedToken() == (i32)1,
       "with tokenActivated, a click on a chip selects and activates it", acts.activated);
    winPress(win, to, (i32)1);
    ck(acts.activated == (i32)1 && to.selectedToken() == (i32)1, "...a double-click activates it once, and it stays selected", acts.activated);
    ck(win.firstResponder == (UXResponder*)to.chips, "...the chips have the keyboard", (i32)0);
    winKey(win, (u16)$0D, (u16)0);
    ck(acts.activated == (i32)2 && acts.lastActivated == (i32)1, "Return on the selected chip activates it", acts.activated);
    winKey(win, (u16)$20, (u16)0);
    ck(acts.activated == (i32)3, "...and so does Space", acts.activated);
    winKey(win, (u16)UX_KEY_LEFT, (u16)0);
    ck(to.selectedToken() == (i32)0, "Left moves to the chip before", to.selectedToken());
    winKey(win, (u16)UX_KEY_RIGHT, (u16)0);
    winKey(win, (u16)UX_KEY_RIGHT, (u16)0);
    winKey(win, (u16)UX_KEY_RIGHT, (u16)0);
    ck(to.selectedToken() == (i32)-1 && win.firstResponder == (UXResponder*)to.textField(), "Right past the last goes back to the text",
       to.selectedToken());
    ck(to.entryKey(to.textField(), (i32)UX_FIELD_KEY_BACKSPACE_AT_START) && to.selectedToken() == (i32)2 && win.firstResponder == (UXResponder*)to.chips,
       "Backspace at the text's start selects the last chip, which takes the keyboard", to.selectedToken());
    winKey(win, (u16)UX_KEY_ESCAPE, (u16)0);
    ck(to.selectedToken() == (i32)-1 && win.firstResponder == (UXResponder*)to.textField(), "Escape goes back to the text", to.selectedToken());
    menuPick((i32)0);
    winRightPress(win, to, (i32)0);
    ck(same(menuTitles(), (u8*)"Security...|Remove") && same(acts.did, (u8*)"security") && acts.didToken == (i32)0
       && to.selectedToken() == (i32)0, "a secondary click on a chip: its menu (menuForToken), the chip selected, lastMenuToken for the item", acts.didToken);
    acts.did = (u8*)0;
    menuPick((i32)0);
    winRightPress(win, to, (i32)2);
    ck(acts.did == (u8*)0, "a token with no menu shows none", (i32)0);
    to.selectToken((i32)1);
    menuPick((i32)1);
    winKey(win, (u16)UX_KEY_F10, (u16)UX_MOD_SHIFT);
    ck(same(acts.did, (u8*)"remove") && acts.didToken == (i32)1, "Shift-F10: the selected chip's menu", acts.didToken);
    acts.did = (u8*)0;
    menuPick((i32)0);
    winKey(win, (u16)UX_KEY_MENU, (u16)0);
    ck(same(acts.did, (u8*)"security") && acts.didToken == (i32)1, "...and the menu key", acts.didToken);
    gW32MenuTestPick = (i32)-2;
    Stdio.printf(gFails == (i32)0 ? "PASS: token field (Win32)\n" : "FAIL: %d check(s)\n", gFails);
            PostQuitMessage((i32)0);
        return (i32)0;
        }
    }
void main(void)
    {
    UXWin32Driver* d = new UXWin32Driver();
    gDriver = d;
    Delegate* del = new Delegate();
    UXApplication* app = new UXApplication();
    app.setDelegate(del);
    app.run();
    }
