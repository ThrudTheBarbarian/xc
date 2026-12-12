// test_search_field.xc — UXSearchField with two sets of scopes that share nothing: a mail client's
// (From, To, Subject) and a cement works' log (Kiln, Shift).  Typed text offered in each scope, a
// suggestion taken with Down and Return, a "scope:" typed out, free text searched, the query to a
// string and back (quotes, backslashes and colons in values), Backspace at the start selecting then
// removing a token, Escape closing the list then clearing, the delegate's offers and recent searches,
// what a screen reader reads, and the rsc class.  The keys go through the platform's own field where
// the backend lets a test press them (AppKit's field editor commands, a GtkEntry's key controller, a
// real WM_KEYDOWN at the Win32 EDIT, the iOS field's handlers, a key event at the Android EditText);
// on the web under node, through the field's neutral key path.
//
// Views need a driver to live in a view tree: the AppKit driver in capture mode (no window shown) on
// macOS, the Win32 driver under Wine on win64, the GTK driver under Xvfb on Linux, the web driver
// under node on wasm32, and the iOS simulator's and Android emulator's own (run_search_field.sh).
#import <Stdio.xc>
#if OS_windows
#import "UXWin32Driver.xc"
i32 PostMessageA(pointer hwnd, u32 msg, pointer w, pointer l);
#elif OS_android
#import "UXAndroidDriver.xc"
extern void ux_and_set_entry(pointer fn);
extern void ux_and_shell_run(void);
extern void ux_and_quit(i32 rc);
extern i32 ux_and_test_focus(i32 handle, i32 node);
extern void ux_and_test_press_meta(i32 handle, i32 keycode, i32 meta);
#elif OS_ios
#import "UXIosDriver.xc"
extern void ux_ios_set_entry(pointer fn);
extern void ux_ios_shell_run(void);
extern void ux_ios_quit(i32 rc);
extern i32 ux_ios_test_field_key(i32 handle, i32 node, i32 k);
#elif ARCH_wasm32
#import "UXWebDriver.xc"
#elif OS_linux
#import "UXGtkDriver.xc"
extern i32 ux_gtk_test_field_key(i32 handle, i32 node, i32 kv);
#else
#import "UXAppKitDriver.xc"
extern i32 ux_ak_test_field_command(i32 handle, i32 node, u8* sel);
#endif
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXSearchField.xc"
#import "UXRsc.xc"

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
void type(UXSearchField* f, u8* text)
    {
    f.textField().setText(text);
    f.textField().fieldDidChange();
    }
void pressReturn(UXSearchField* f)
    {
    f.textField().fieldDidSubmit();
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
// Up (1), Down (2), Escape (3) or Backspace (4) as the platform's field takes it, where a test can press
// it there; elsewhere through the field's neutral key path.  Says which way it went the first time.
bool gSaidHow;
void press(UXSearchField* f, i32 k)
    {
    UXTextField* tf = f.textField();
    u8* how = (u8*)"the field's neutral key path";
#if OS_windows
    u32 vk = k == (i32)1 ? (u32)$26 : k == (i32)2 ? (u32)$28 : k == (i32)3 ? (u32)$1B : (u32)$08;
    realKey(tf, vk);
    how = (u8*)"a real WM_KEYDOWN at the EDIT";
#elif OS_android
    ux_and_test_focus(gWin.handle, (i32)tf.index);
    i32 code = k == (i32)1 ? (i32)19 : k == (i32)2 ? (i32)20 : k == (i32)3 ? (i32)111 : (i32)67;
    ux_and_test_press_meta(gWin.handle, code, (i32)0);
    how = (u8*)"a key event at the EditText";
#elif OS_ios
    ux_ios_test_field_key(gWin.handle, (i32)tf.index, k);
    how = (u8*)"the UITextField's own handlers";
#elif ARCH_wasm32
    tf.fieldKey(k);
#elif OS_linux
    u32 kv = k == (i32)1 ? (u32)$FF52 : k == (i32)2 ? (u32)$FF54 : k == (i32)3 ? (u32)$FF1B : (u32)$FF08;
    ux_gtk_test_field_key(gWin.handle, (i32)tf.index, (i32)kv);
    how = (u8*)"the GtkEntry's key controller";
#else
    u8* sel = k == (i32)1 ? (u8*)"moveUp:" : k == (i32)2 ? (u8*)"moveDown:" : k == (i32)3 ? (u8*)"cancelOperation:" : (u8*)"deleteBackward:";
    ux_ak_test_field_command(gWin.handle, (i32)tf.index, sel);
    how = (u8*)"the field editor's command";
#endif
    if (!gSaidHow)
        {
        Stdio.printf("  (keys through %s)\n", how);
        gSaidHow = true;
        }
    }

// ---- what the delegate gives ---------------------------------------------------------------------
class KilnHelp : Object<UXSearchFieldDelegate>
    {
    i32 changes;
    i32 submits;
    Array<UXSearchSuggestion>* searchSuggestions(UXSearchField* f, u8* text, u8* scope)
        {
        // a kiln number typed: the kilns it can be, by name; anything else: the field's own offers
        if (text[0] < (u8)48 || text[0] > (u8)57)
            {
            return (Array<UXSearchSuggestion>*)0;
            }
        Array<UXSearchSuggestion>* a = new Array();
        a.add(UXSearchSuggestion.token((u8*)"kiln", text, UXStr.append((u8*)"Kiln ", UXStr.append(text, (u8*)", east line"))));
        a.add(UXSearchSuggestion.token((u8*)"shift", (u8*)"night", (u8*)"Shift: night"));
        return a;
        }
    Array<UXSearchSuggestion>* searchRecent(UXSearchField* f)
        {
        Array<UXSearchSuggestion>* a = new Array();
        a.add(UXSearchSuggestion.query((u8*)"kiln:\"2\" shift:\"day\" \"overheat\"", (u8*)"Kiln 2, day shift: overheat"));
        return a;
        }
    void searchDidChange(UXSearchField* f)
        {
        changes = changes + (i32)1;
        }
    void searchSubmitted(UXSearchField* f)
        {
        submits = submits + (i32)1;
        }
    }

UXSearchField* place(UXView* content, i32 y)
    {
    UXSearchField* f = new UXSearchField();
    content.addSubview(f, UXGeom.make((i16)10, (i16)y, (i16)420, (i16)UX_SEARCH_H));
    gWin.tree.finalise();
    gWin.displayAll();
    return f;
    }

void testMail(UXView* content)
    {
    Stdio.printf("-- a mail client's scopes\n");
    UXSearchField* f = place(content, (i32)10);
    f.addScope((u8*)"from", (u8*)"From");
    f.addScope((u8*)"to", (u8*)"To");
    f.addScope((u8*)"subject", (u8*)"Subject");
    f.setPlaceholder((u8*)"Search");
    type(f, (u8*)"bob");
    ck(f.suggestionCount() == (i32)3 && same(f.suggestionLabel((i32)0), (u8*)"From: bob") && same(f.suggestionLabel((i32)2), (u8*)"Subject: bob") &&
           f.highlightedSuggestion() == (i32)-1,
       "typed text offered in each scope, nothing lit");
    press(f, (i32)2);
    press(f, (i32)2);
    ck(f.highlightedSuggestion() == (i32)1, "Down, Down: the second offer lit");
    press(f, (i32)1);
    press(f, (i32)2);
    pressReturn(f);
    ck(f.tokenCount() == (i32)1 && same(f.tokenScope((i32)0), (u8*)"to") && same(f.tokenValue((i32)0), (u8*)"bob") && same(f.freeText(), (u8*)"") &&
           !f.suggestionsShown(),
       "Return takes it: a To token, the text gone, the list closed");
    ck(same(f.tokenLabel((i32)0), (u8*)"To: bob"), "...shown as \"To: bob\"");
    type(f, (u8*)"Subject: invoice");
    ck(f.suggestionCount() >= (i32)1 && same(f.suggestionLabel((i32)0), (u8*)"Subject: invoice") && f.highlightedSuggestion() == (i32)0,
       "\"Subject:\" typed out: that token offered first, lit");
    pressReturn(f);
    ck(f.tokenCount() == (i32)2 && same(f.tokenScope((i32)1), (u8*)"subject") && same(f.tokenValue((i32)1), (u8*)"invoice"),
       "...and Return makes it");
    type(f, (u8*)"march");
    pressReturn(f);
    ck(f.tokenCount() == (i32)2 && same(f.freeText(), (u8*)"march"), "plain text and Return: a search, the text stays free text");
    ck(same(f.queryString(), (u8*)"to:\"bob\" subject:\"invoice\" \"march\""), "the query as a string: tokens by id, then the text");
    // Backspace at the start: the last token selected, then removed
    f.setFreeText((u8*)"");
    press(f, (i32)4);
    ck(f.tokenCount() == (i32)2 && f.selectedToken() == (i32)1, "Backspace at the start selects the last token");
    press(f, (i32)4);
    ck(f.tokenCount() == (i32)1 && same(f.tokenScope((i32)0), (u8*)"to"), "...Backspace again removes it");
    // Escape: the list closed first, then the search cleared
    type(f, (u8*)"x");
    ck(f.suggestionsShown(), "typing offers again");
    press(f, (i32)3);
    ck(!f.suggestionsShown() && f.tokenCount() == (i32)1, "Escape closes the list");
    press(f, (i32)3);
    ck(f.isEmpty() && f.tokenCount() == (i32)0, "Escape again clears the search");
    // a press on the drawn parts: a chip's x removes it, the clear button clears
    f.addToken((u8*)"from", (u8*)"alice");
    f.addToken((u8*)"subject", (u8*)"lunch");
    UXSearchToken* t0 = (UXSearchToken*)f.tokens.get((u32)0);
    f.pressAt((i32)t0.x + (i32)t0.w - (i32)6, (i32)UX_SEARCH_H / (i32)2);
    ck(f.tokenCount() == (i32)1 && same(f.tokenValue((i32)0), (u8*)"lunch"), "a press on a chip's x removes it");
    f.pressAt((i32)415, (i32)UX_SEARCH_H / (i32)2);
    ck(f.isEmpty(), "a press on the clear button clears");
    // a screen reader
    f.addToken((u8*)"from", (u8*)"Bob");
    Array* acc = new Array();
    f.accessibilityItems(acc);
    UXAccItem* a0 = (UXAccItem*)acc.get((u32)0);
    ck(acc.count() == (u32)2 && same(a0.label, (u8*)"From: Bob") && same(a0.roleDescription, (u8*)"search token"),
       "a token reads \"From: Bob, search token\", then the clear button");
    f.removeFromSuperview();
    }

void testKiln(UXView* content)
    {
    Stdio.printf("-- a cement works' scopes, with a delegate\n");
    UXSearchField* f = place(content, (i32)60);
    f.addScope((u8*)"kiln", (u8*)"Kiln");
    f.addScope((u8*)"shift", (u8*)"Shift");
    KilnHelp* help = new KilnHelp();
    f.setDelegate((UXSearchFieldDelegate*)help);
    type(f, (u8*)"3");
    ck(f.suggestionCount() == (i32)2 && same(f.suggestionLabel((i32)0), (u8*)"Kiln 3, east line") && same(f.suggestionLabel((i32)1), (u8*)"Shift: night"),
       "the delegate's offers, in its words, in place of the field's own");
    press(f, (i32)2);
    pressReturn(f);
    ck(f.tokenCount() == (i32)1 && same(f.tokenScope((i32)0), (u8*)"kiln") && same(f.tokenValue((i32)0), (u8*)"3"), "one taken: kiln 3");
    type(f, (u8*)"shift:night");
    ck(same(f.suggestionLabel((i32)0), (u8*)"Shift: night"), "\"shift:\" typed by id, any case: that scope");
    pressReturn(f);
    type(f, (u8*)"clinker");
    pressReturn(f);
    ck(help.submits == (i32)1 && help.changes > (i32)3, "the delegate hears every change, and Return");
    u8* q = f.queryString();
    ck(same(q, (u8*)"kiln:\"3\" shift:\"night\" \"clinker\""), "the query: kiln:\"3\" shift:\"night\" \"clinker\"");
    // to a string and back, with what a value can hold
    f.clear();
    f.addToken((u8*)"kiln", (u8*)"3 \"east\" \\ a:b");
    f.setFreeText((u8*)"temp: 1450 \"peak\"");
    String* stored = String.withCString(f.queryString());
    UXSearchField* g = place(content, (i32)100);
    g.addScope((u8*)"kiln", (u8*)"Kiln");
    ck(g.setQueryString(stored.cString()) && g.tokenCount() == (i32)1 && same(g.tokenValue((i32)0), (u8*)"3 \"east\" \\ a:b") &&
           same(g.freeText(), (u8*)"temp: 1450 \"peak\""),
       "quotes, a backslash and colons go to the string and back exactly");
    ck(!g.setQueryString((u8*)"kiln:\"unclosed") && g.tokenCount() == (i32)1, "a string that is no query leaves the field as it was");
    g.removeFromSuperview();
    // recent searches: Down in an empty field
    f.clear();
    press(f, (i32)2);
    ck(f.suggestionCount() == (i32)1 && same(f.suggestionLabel((i32)0), (u8*)"Kiln 2, day shift: overheat") && f.highlightedSuggestion() == (i32)0,
       "Down in an empty field: the recent searches, the first lit");
    pressReturn(f);
    ck(f.tokenCount() == (i32)2 && same(f.tokenValue((i32)1), (u8*)"day") && same(f.freeText(), (u8*)"overheat"), "...Return puts one back whole");
    f.removeFromSuperview();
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
    gWin.open((u8*)"Search", UXGeom.make((i16)0, (i16)0, (i16)460, (i16)360), content);
    app.addWindow(gWin);
    testMail(content);
    testKiln(content);
    Stdio.printf("-- the rsc class\n");
    UXSearchField* r = (UXSearchField* ?)UXRsc.make((u8*)"UXSearchField");
    ck(r != (UXSearchField*)0, "a form can place one: UXRsc makes a UXSearchField");
    if (r != (UXSearchField*)0)
        {
        UXRsc.searchScopes(r, (u8*)"kiln=Kiln | shift=Shift");
        ck(r.scopeCount() == (i32)2 && same(r.scopeName((u8*)"shift"), (u8*)"Shift"), "...with its scopes from the form: \"kiln=Kiln|shift=Shift\"");
        }
    Stdio.printf(gFails == (i32)0 ? "PASS: search field\n" : "FAIL: %d check(s)\n", gFails);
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
