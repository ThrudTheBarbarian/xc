// test_menukeys.xc — menu shortcuts, neutrally: how an item carries one, how a driver reads it back
// (UXMenuKey), and the matcher that fires an item from a key press on the backends whose menus do
// not handle their own keys.  No driver, so it runs on every target.  Then shortcuts with Option,
// Control and keys without a character (setShortcutMods), how each reads on Apple's platforms and
// elsewhere, an explicit one elsewhere (setShortcutElsewhere), and matching them.
#import <Stdio.xc>
#import "UXMenu.xc"
#import "UXEvent.xc"

i32 gFails;
i32 gUndo;
i32 gRedo;
i32 gCopy;
void check(u8* what, i32 got, i32 want)
    {
    if (got == want)
        {
        Stdio.printf("  ok   %s = %d\n", what, got);
        }
    else
        {
        Stdio.printf("  FAIL %s = %d (want %d)\n", what, got, want);
        gFails = gFails + (i32)1;
        }
    }
bool streq(u8* a, u8* b)
    {
    i32 i = (i32)0;
    while (a[i] != (u8)0 && a[i] == b[i])
        {
        i = i + (i32)1;
        }
    return a[i] == b[i];
    }
void checkStr(u8* what, u8* got, u8* want)
    {
    check(what, streq(got, want) ? (i32)1 : (i32)0, (i32)1);
    if (!streq(got, want))
        {
        Stdio.printf("       got \"%s\"\n", got);
        }
    }

class Target : Object
    {
    void onUndo(UXMenuItem* s)
        {
        gUndo = gUndo + (i32)1;
        }
    void onRedo(UXMenuItem* s)
        {
        gRedo = gRedo + (i32)1;
        }
    void onCopy(UXMenuItem* s)
        {
        gCopy = gCopy + (i32)1;
        }
    void onNothing(UXMenuItem* s)
        {
        }
    }

UXEvent* key(u8 c, u16 mods)
    {
    UXEvent* e = new UXEvent();
    e.kind = (u8)UXEventKeyDown;
    e.key = (u16)c;
    e.modifiers = mods;
    return e;
    }

void main(void)
    {
    Target* t = new Target();
    UXMenuBar* bar = new UXMenuBar();
    UXMenu* edit = bar.addMenu((u8*)"Edit");
    UXMenuItem* undo = edit.addItem((u8*)"Undo", &t.onUndo).setShortcut((u8)'z', false);
    UXMenuItem* redo = edit.addItem((u8*)"Redo", &t.onRedo).setShortcut((u8)'Z', true);
    edit.addSeparator();
    UXMenuItem* copy = edit.addItem((u8*)"Copy", &t.onCopy).setShortcut((u8)'C', false);
    UXMenuItem* plain = edit.addItem((u8*)"Plain", &t.onNothing);
    UXMenuItem* off = edit.addItem((u8*)"Paste", &t.onNothing).setShortcut((u8)'V', false);
    off.enabled = false;

    Stdio.printf("-- how an item carries its shortcut\n");
    check("a lower-case key is stored upper-case", (i32)undo.key, (i32)'Z');
    checkStr("Undo", undo.encoded(), (u8*)"Undo\tZ");
    checkStr("Redo, with Shift", redo.encoded(), (u8*)"Redo\t+Z");
    checkStr("an item without one is its title", plain.encoded(), (u8*)"Plain");
    u8* pe = off.encoded();
    check("a disabled one keeps its marker", (i32)pe[0], (i32)2);
    checkStr("and its shortcut", &pe[1], (u8*)"Paste\tV");

    // a title of 64 KB and more is encoded whole (its length was counted in 16 bits and never ended)
    u32 tn = (u32)70000;
    u8* longTitle = (u8*)malloc(tn + (u32)1);
    for (u32 i = (u32)0; i < tn; i++)
        {
        longTitle[i] = (u8)(97 + i % (u32)26);
        }
    longTitle[tn] = (u8)0;
    UXMenuItem* wide = edit.addItem(longTitle, &t.onNothing).setShortcut((u8)'L', false);
    u8* we = wide.encoded();
    u32 wn = (u32)0;
    while (we[wn] != (u8)0)
        {
        wn = wn + (u32)1;
        }
    check("a 70,000-byte title is encoded whole, with its shortcut", (i32)wn, (i32)(tn + (u32)2));
    check("...ending in its key", (i32)we[wn - (u32)1], (i32)'L');

    Stdio.printf("-- how a driver reads it\n");
    check("the key", (i32)UXMenuKey.key(redo.encoded()), (i32)'Z');
    check("Shift", UXMenuKey.shift(redo.encoded()) ? (i32)1 : (i32)0, (i32)1);
    check("no Shift", UXMenuKey.shift(undo.encoded()) ? (i32)1 : (i32)0, (i32)0);
    checkStr("the title alone", UXMenuKey.title(redo.encoded()), (u8*)"Redo");
    checkStr("Win32 spells it out", UXMenuKey.labelled(redo.encoded(), (u8*)"\t", (u8*)"Ctrl+", (u8*)"Shift+"), (u8*)"Redo\tCtrl+Shift+Z");
    checkStr("GEM writes ^Z", UXMenuKey.labelled(undo.encoded(), (u8*)"  ", (u8*)"^", (u8*)"S"), (u8*)"Undo  ^Z");
    check("no shortcut, no key", (i32)UXMenuKey.key(plain.encoded()), (i32)0);

    Stdio.printf("-- the matcher\n");
    check("Ctrl+Z fires Undo", bar.performShortcut(key((u8)'z', (u16)UX_MOD_CTRL)) ? (i32)1 : (i32)0, (i32)1);
    check("  Undo", gUndo, (i32)1);
    check("a control code with Ctrl fires it too", bar.performShortcut(key((u8)26, (u16)UX_MOD_CTRL)) ? (i32)1 : (i32)0, (i32)1);
    check("  Undo", gUndo, (i32)2);
    check("Ctrl+Shift+Z fires Redo", bar.performShortcut(key((u8)26, (u16)(UX_MOD_CTRL | UX_MOD_SHIFT))) ? (i32)1 : (i32)0, (i32)1);
    check("  Redo, not Undo", gRedo * (i32)10 + gUndo, (i32)12);
    check("Ctrl+C fires Copy", bar.performShortcut(key((u8)'c', (u16)UX_MOD_CTRL)) ? (i32)1 : (i32)0, (i32)1);
    check("  Copy", gCopy, (i32)1);
    check("a plain z is typing", bar.performShortcut(key((u8)'z', (u16)0)) ? (i32)1 : (i32)0, (i32)0);
    check("a control code without Ctrl is typing", bar.performShortcut(key((u8)26, (u16)0)) ? (i32)1 : (i32)0, (i32)0);
    check("a disabled item does not fire", bar.performShortcut(key((u8)'v', (u16)UX_MOD_CTRL)) ? (i32)1 : (i32)0, (i32)0);
    check("an unbound key does not", bar.performShortcut(key((u8)'q', (u16)UX_MOD_CTRL)) ? (i32)1 : (i32)0, (i32)0);

    Stdio.printf("-- where Command is the command key (Apple's platforms)\n");
    gUXCommandModifier = (u16)UX_MOD_CMD;
    check("Command+Z fires Undo", bar.performShortcut(key((u8)'z', (u16)UX_MOD_CMD)) ? (i32)1 : (i32)0, (i32)1);
    check("  Undo", gUndo, (i32)3);
    check("Control+Z is not a shortcut there", bar.performShortcut(key((u8)'z', (u16)UX_MOD_CTRL)) ? (i32)1 : (i32)0, (i32)0);
    check("Command+Shift+Z fires Redo", bar.performShortcut(key((u8)'z', (u16)(UX_MOD_CMD | UX_MOD_SHIFT))) ? (i32)1 : (i32)0, (i32)1);
    check("  Redo", gRedo, (i32)2);
    gUXCommandModifier = (u16)UX_MOD_CTRL;

    Stdio.printf("-- Option, Control and keys without a character (setShortcutMods)\n");
    UXMenu* mb = bar.addMenu((u8*)"Mailbox");
    UXMenuItem* raw = mb.addItem((u8*)"Raw Source", &t.onCopy).setShortcutMods((u16)'u', (i32)(UX_MOD_OPTION | UX_MOD_COMMAND));
    UXMenuItem* side = mb.addItem((u8*)"Hide Sidebar", &t.onCopy).setShortcutMods((u16)'S', (i32)(UX_MOD_CONTROL | UX_MOD_COMMAND));
    UXMenuItem* prev = mb.addItem((u8*)"Previous Mailbox", &t.onUndo).setShortcutMods((u16)'[', (i32)(UX_MOD_CONTROL | UX_MOD_COMMAND));
    UXMenuItem* next = mb.addItem((u8*)"Next Mailbox", &t.onRedo).setShortcutMods((u16)']', (i32)(UX_MOD_CONTROL | UX_MOD_COMMAND));
    UXMenuItem* act = mb.addItem((u8*)"Activity", &t.onNothing).setShortcutMods((u16)'0', (i32)(UX_MOD_OPTION | UX_MOD_COMMAND));
    UXMenuItem* del = mb.addItem((u8*)"Delete", &t.onNothing).setShortcutMods((u16)UX_KEY_BACKSPACE, (i32)UX_MOD_COMMAND);
    UXMenuItem* f5 = mb.addItem((u8*)"Get Mail", &t.onNothing).setShortcutMods((u16)UX_KEY_F5, (i32)0);
    UXMenuItem* arch = mb.addItem((u8*)"Archive", &t.onNothing).setShortcutMods((u16)'A', (i32)(UX_MOD_CONTROL | UX_MOD_COMMAND))
                           .setShortcutElsewhere((u16)'E', (i32)(UX_MOD_CONTROL | UX_MOD_SHIFT));
    UXMenuItem* maconly = mb.addItem((u8*)"Mac Only", &t.onNothing).setShortcutMods((u16)'J', (i32)(UX_MOD_OPTION | UX_MOD_COMMAND))
                              .setShortcutElsewhere((u16)0, (i32)0);
    UXMenuItem* four = mb.addItem((u8*)"Four", &t.onNothing).setShortcutMods((u16)'K', (i32)(UX_MOD_CONTROL | UX_MOD_OPTION | UX_MOD_SHIFT | UX_MOD_COMMAND));
    checkStr("Option-Command-U encoded", raw.encoded(), (u8*)"Raw Source\t~U");
    checkStr("Control-Command-[ encoded", prev.encoded(), (u8*)"Previous Mailbox\t^[");
    u8* fe = f5.encoded();
    check("F5 alone encoded: no command key", (i32)fe[9], (i32)'!');
    check("  then F5's byte", (i32)fe[10], (i32)UX_MK_F1 + (i32)4);
    checkStr("with its own shortcut elsewhere", arch.encoded(), (u8*)"Archive\t^A\x1F^+E");
    checkStr("none elsewhere", maconly.encoded(), (u8*)"Mac Only\t~J\x1F");
    check("on a Mac, Option-Command-U: the key", (i32)UXMenuKey.keyFor(raw.encoded(), true), (i32)'U');
    check("  and Option+Command", UXMenuKey.modsFor(raw.encoded(), true), (i32)(UX_MOD_ALT | UX_MOD_CMD));
    check("elsewhere, Ctrl+Alt+U", UXMenuKey.modsFor(raw.encoded(), false), (i32)(UX_MOD_CTRL | UX_MOD_ALT));
    check("on a Mac, Control-Command-S", UXMenuKey.modsFor(side.encoded(), true), (i32)(UX_MOD_CTRL | UX_MOD_CMD));
    check("elsewhere the Mac's Control becomes Shift: Ctrl+Shift+S", UXMenuKey.modsFor(side.encoded(), false), (i32)(UX_MOD_CTRL | UX_MOD_SHIFT));
    check("the item's own reading agrees", side.shortcutModsFor(false), (i32)(UX_MOD_CTRL | UX_MOD_SHIFT));
    check("Control-Command-] elsewhere: Ctrl+Shift+]", UXMenuKey.modsFor(next.encoded(), false), (i32)(UX_MOD_CTRL | UX_MOD_SHIFT));
    check("Command-Backspace: the key", (i32)UXMenuKey.keyFor(del.encoded(), true), (i32)UX_MK_BACKSPACE);
    check("F5 has no modifier", UXMenuKey.modsFor(f5.encoded(), false), (i32)0);
    check("F5's key", (i32)UXMenuKey.keyFor(f5.encoded(), false), (i32)UX_MK_F1 + (i32)4);
    check("Archive elsewhere: its own key E", (i32)UXMenuKey.keyFor(arch.encoded(), false), (i32)'E');
    check("  with Ctrl+Shift", UXMenuKey.modsFor(arch.encoded(), false), (i32)(UX_MOD_CTRL | UX_MOD_SHIFT));
    check("Archive on a Mac stays Control-Command-A", UXMenuKey.modsFor(arch.encoded(), true), (i32)(UX_MOD_CTRL | UX_MOD_CMD));
    check("a Mac-only item has no key elsewhere", (i32)UXMenuKey.keyFor(maconly.encoded(), false), (i32)0);
    check("  but keeps it on a Mac", (i32)UXMenuKey.keyFor(maconly.encoded(), true), (i32)'J');
    check("all four Mac modifiers: none elsewhere (no key left for Control)", (i32)UXMenuKey.keyFor(four.encoded(), false), (i32)0);
    checkStr("Win32 spells out Ctrl+Alt+U", UXMenuKey.labelledMods(raw.encoded(), (u8*)"\t", (u8*)"Ctrl+", (u8*)"Alt+", (u8*)"Shift+"), (u8*)"Raw Source\tCtrl+Alt+U");
    checkStr("...Ctrl+Shift+[", UXMenuKey.labelledMods(prev.encoded(), (u8*)"\t", (u8*)"Ctrl+", (u8*)"Alt+", (u8*)"Shift+"), (u8*)"Previous Mailbox\tCtrl+Shift+[");
    checkStr("...Ctrl+Backspace", UXMenuKey.labelledMods(del.encoded(), (u8*)"\t", (u8*)"Ctrl+", (u8*)"Alt+", (u8*)"Shift+"), (u8*)"Delete\tCtrl+Backspace");
    checkStr("...F5", UXMenuKey.labelledMods(f5.encoded(), (u8*)"\t", (u8*)"Ctrl+", (u8*)"Alt+", (u8*)"Shift+"), (u8*)"Get Mail\tF5");
    checkStr("...the Mac-only item shows no shortcut", UXMenuKey.labelledMods(maconly.encoded(), (u8*)"\t", (u8*)"Ctrl+", (u8*)"Alt+", (u8*)"Shift+"), (u8*)"Mac Only");

    Stdio.printf("-- matching them\n");
    i32 u0 = gUndo;
    i32 r0 = gRedo;
    i32 c0 = gCopy;
    check("elsewhere Ctrl+Alt+U fires Raw Source", bar.performShortcut(key((u8)'u', (u16)(UX_MOD_CTRL | UX_MOD_ALT))) ? (i32)1 : (i32)0, (i32)1);
    check("  it", gCopy - c0, (i32)1);
    check("Ctrl+U alone does not", bar.performShortcut(key((u8)'u', (u16)UX_MOD_CTRL)) ? (i32)1 : (i32)0, (i32)0);
    UXEvent* ctrlBracket = key((u8)27, (u16)(UX_MOD_CTRL | UX_MOD_SHIFT));
    ctrlBracket.key = (u16)$1A1B; // Control-[ arrives as $1B with the [ key's scan code
    check("Ctrl+Shift+[ (a control code) fires Previous Mailbox", bar.performShortcut(ctrlBracket) ? (i32)1 : (i32)0, (i32)1);
    check("  it", gUndo - u0, (i32)1);
    UXEvent* esc = key((u8)27, (u16)(UX_MOD_CTRL | UX_MOD_SHIFT));
    esc.key = (u16)UX_KEY_ESCAPE;
    check("Escape is not [", bar.performShortcut(esc) ? (i32)1 : (i32)0, (i32)0);
    UXEvent* bs = key((u8)8, (u16)UX_MOD_CTRL);
    bs.key = (u16)UX_KEY_BACKSPACE;
    check("Ctrl+Backspace fires Delete", bar.performShortcut(bs) ? (i32)1 : (i32)0, (i32)1);
    UXEvent* ch = key((u8)8, (u16)UX_MOD_CTRL);
    ch.key = (u16)$2308; // Control-H: $08 with the H key's scan code
    check("Ctrl+H is not Backspace", bar.performShortcut(ch) ? (i32)1 : (i32)0, (i32)0);
    UXEvent* f = key((u8)0, (u16)0);
    f.key = (u16)UX_KEY_F5;
    check("F5 alone fires Get Mail", bar.performShortcut(f) ? (i32)1 : (i32)0, (i32)1);
    check("elsewhere the Mac-only item's Alt+Ctrl+J does nothing", bar.performShortcut(key((u8)'j', (u16)(UX_MOD_CTRL | UX_MOD_ALT))) ? (i32)1 : (i32)0, (i32)0);
    gUXCommandModifier = (u16)UX_MOD_CMD;
    check("on a Mac Option-Command-0 fires Activity", bar.performShortcut(key((u8)'0', (u16)(UX_MOD_ALT | UX_MOD_CMD))) ? (i32)1 : (i32)0, (i32)1);
    check("on a Mac Control-Command-] fires Next Mailbox", bar.performShortcut(key((u8)']', (u16)(UX_MOD_CTRL | UX_MOD_CMD))) ? (i32)1 : (i32)0, (i32)1);
    check("  it", gRedo - r0, (i32)1);
    check("on a Mac Command-] alone does not", bar.performShortcut(key((u8)']', (u16)UX_MOD_CMD)) ? (i32)1 : (i32)0, (i32)0);
    check("on a Mac Option-U alone is typing", bar.performShortcut(key((u8)'u', (u16)UX_MOD_ALT)) ? (i32)1 : (i32)0, (i32)0);
    gUXCommandModifier = (u16)UX_MOD_CTRL;
    check("setShortcutMods with 0 clears it", (i32)mb.addItem((u8*)"Clear", &t.onNothing).setShortcutMods((u16)'X', (i32)UX_MOD_COMMAND).setShortcutMods((u16)0, (i32)0).key, (i32)0);

    if (gFails == (i32)0)
        {
        Stdio.printf("PASS: menu shortcuts -- encoding, reading, matching\n");
        }
    else
        {
        Stdio.printf("FAIL: %d check(s)\n", (i16)gFails);
        }
    }
