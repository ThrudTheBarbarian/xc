// test_menu_validator.xc — menu validation, headless (UXMenuBar.setValidator, UXMenu.setValidator): the
// application's validator decides whether an item can be used when it is asked, an item it leaves
// alone keeps the state set on it, an Edit item with no action of its own is the responder chain's,
// a shortcut fires only an item the validator allows (and a refused one shows disabled after), and a
// context menu and its submenus are validated as they open, by their own validator or the
// application's.  The live menus (the platform's own, on each backend) are tested per backend.
#import <Stdio.xc>
#if !ARCH_wasm32
pointer memcpy(pointer dst, pointer src, u64 n); // until the compiler declares it for every style (#1526)
#endif
#import "UXMenu.xc"
#import "UXEvent.xc"

i32 gFails;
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
    i32 i = (i32)0;
    while (a[i] != (u8)0 && a[i] == b[i])
        {
        i = i + (i32)1;
        }
    return a[i] == b[i];
    }

i32 gReply;
i32 gArchive;
i32 gAsked;
bool gHaveMessage;
class Ctl : Object
    {
    void reply(UXMenuItem* s)
        {
        gReply = gReply + (i32)1;
        }
    void archive(UXMenuItem* s)
        {
        gArchive = gArchive + (i32)1;
        }
    // the application's answer: the message commands only while a message is shown
    bool validate(UXMenuItem* it)
        {
        gAsked = gAsked + (i32)1;
        u8* id = it.identifier();
        if (same(id, (u8*)"message.reply") || same(id, (u8*)"message.archive"))
            {
            return gHaveMessage;
            }
        return it.enabled; // not one of ours: the state set on it
        }
    // a context menu's own: nothing in it can be used
    bool none(UXMenuItem* it)
        {
        return false;
        }
    }

UXEvent* keyEv(u8 k, u16 mods)
    {
    UXEvent* e = new UXEvent();
    e.kind = (u8)UXEventKeyDown;
    e.key = (u16)k;
    e.modifiers = mods;
    return e;
    }

void main(void)
    {
    Ctl* c = new Ctl();
    gUXCommandModifier = (u16)UX_MOD_CMD; // Apple's spelling, so Command-R is the shortcut
    UXMenuBar* bar = new UXMenuBar();
    UXMenu* msg = bar.addMenu((u8*)"Message");
    UXMenuItem* reply = msg.addItem((u8*)"Reply", &c.reply);
    reply.setIdent((u8*)"message.reply");
    reply.setShortcut((u8)'R', false);
    UXMenuItem* archive = msg.addItem((u8*)"Archive", &c.archive);
    archive.setIdent((u8*)"message.archive");
    UXMenuItem* other = msg.addItem((u8*)"Get Info", &c.reply);
    other.setIdent((u8*)"message.info");
    msg.flatten();

    Stdio.printf("-- the validator decides\n");
    ck(uxMenuItemUsable(reply, (callback bool(UXMenuItem * item))0), "no validator: an item keeps the state set on it (enabled)");
    other.enabled = false;
    ck(!uxMenuItemUsable(other, (callback bool(UXMenuItem * item))0), "...and a disabled one stays disabled");
    bar.setValidator(&c.validate);
    gHaveMessage = false;
    ck(!uxMenuItemUsable(reply, (callback bool(UXMenuItem * item))0), "with no message shown, the validator refuses Reply");
    gHaveMessage = true;
    ck(uxMenuItemUsable(reply, (callback bool(UXMenuItem * item))0), "...and allows it with one");
    ck(!uxMenuItemUsable(other, (callback bool(UXMenuItem * item))0), "an item it does not decide keeps its own state (disabled)");
    UXMenuItem* copy = msg.addItem((u8*)"Copy", (callback void(UXMenuItem * sender))0);
    copy.setRole((u8*)"copy");
    copy.enabled = true;
    gHaveMessage = false;
    i32 before = gAsked;
    ck(uxMenuItemUsable(copy, (callback bool(UXMenuItem * item))0) && gAsked == before,
       "an Edit item with no action is the responder chain's: the validator is not asked");

    Stdio.printf("-- a shortcut fires only an item the validator allows\n");
    gHaveMessage = false;
    gReply = (i32)0;
    bool took = bar.performShortcut(keyEv((u8)'R', (u16)UX_MOD_CMD));
    ck(!took && gReply == (i32)0, "Command-R with no message: not taken, Reply not fired");
    ck(!reply.enabled, "...and Reply now shows disabled");
    gHaveMessage = true;
    took = bar.performShortcut(keyEv((u8)'R', (u16)UX_MOD_CMD));
    ck(took && gReply == (i32)1, "with a message: Command-R fires Reply once, though it was shown disabled");
    ck(reply.enabled, "...and Reply shows enabled again");

    Stdio.printf("-- context menus\n");
    UXMenu* ctx = new UXMenu();
    UXMenuItem* cr = ctx.addItem((u8*)"Reply", &c.reply);
    cr.setIdent((u8*)"message.reply");
    UXMenu* more = ctx.addSubmenu((u8*)"More");
    UXMenuItem* ca = more.addItem((u8*)"Archive", &c.archive);
    ca.setIdent((u8*)"message.archive");
    gHaveMessage = false;
    ctx.validateItems();
    ck(!cr.enabled && !ca.enabled, "a context menu asks the application's validator, a submenu's items too");
    ck(!ctx.anyEnabled(), "...so its submenu shows disabled");
    gHaveMessage = true;
    ctx.validateItems();
    ck(cr.enabled && ca.enabled, "...and both are enabled once a message is shown");
    ctx.setValidator(&c.none);
    ctx.validateItems();
    ck(!cr.enabled && !ca.enabled, "a context menu's own validator wins, in its submenus too");

    Stdio.printf(gFails == (i32)0 ? "PASS: menu validation\n" : "FAIL: %d check(s)\n", gFails);
    }
