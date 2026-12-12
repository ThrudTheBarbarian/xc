// test_touch_token.xc — a token field's chips under a finger (the ios-touch-token / android-touch-token
// gates): a tap activates the token (tokenActivated); a long press shows its menu (menuForToken), the
// window timing the hold, and the release after it is not a tap; a touch that wanders off is no tap.
// Touches go in through each platform's own touch path (UXTouch).
#import <Stdio.xc>
// One test, two backends: run_android_touch_token.sh builds it with -D TOUCH_ANDROID.
#if TOUCH_ANDROID
#import "UXAndroidDriver.xc"
#else
#import "UXIosDriver.xc"
#endif
#import "UXWindow.xc"
#import "UXTokenField.xc"

#if TOUCH_ANDROID
extern void ux_and_set_entry(pointer fn);
extern void ux_and_shell_run(void);
extern void ux_and_quit(i32 rc);
extern void ux_and_test_watchdog(i32 ms, i32 rc);
extern void ux_and_test_touch(i32 handle, i32 phase, i32 x, i32 y);
extern void ux_and_test_call_later(pointer fn, i32 ms);
extern void ux_and_test_popup_pick(i32 pick);
#else
extern void ux_ios_set_entry(pointer fn);
extern void ux_ios_shell_run(void);
extern void ux_ios_quit(i32 rc);
extern void ux_ios_test_watchdog(i32 ms, i32 rc);
extern void ux_ios_test_touch(i32 handle, i32 phase, i32 x, i32 y);
extern void ux_ios_test_call_later(pointer fn, i32 ms);
extern void ux_ios_test_popup_pick(i32 i);
#endif

void quit(i32 rc)
    {
#if TOUCH_ANDROID
    ux_and_quit(rc);
#else
    ux_ios_quit(rc);
#endif
    }
void touch(i32 h, i32 phase, i32 x, i32 y)
    {
#if TOUCH_ANDROID
    ux_and_test_touch(h, phase, x, y);
#else
    ux_ios_test_touch(h, phase, x, y);
#endif
    }
void later(pointer fn, i32 ms)
    {
#if TOUCH_ANDROID
    ux_and_test_call_later(fn, ms);
#else
    ux_ios_test_call_later(fn, ms);
#endif
    }
void menuPick(i32 i)
    {
#if TOUCH_ANDROID
    ux_and_test_popup_pick(i);
#else
    ux_ios_test_popup_pick(i);
#endif
    }

i32 gFails;
void ck(u8* what, bool ok)
    {
    if (ok)
        {
        Stdio.printf("  ok   %s\n", what);
        }
    else
        {
        Stdio.printf("  FAIL %s\n", what);
        gFails = gFails + (i32)1;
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

UXTokenField* gTo;
class Acts : Object<UXTokenFieldDelegate>
    {
    i32 activated;
    i32 lastActivated;
    u8* did;
    i32 didToken;
    void tokenActivated(UXTokenField* f, i32 i)
        {
        activated = activated + (i32)1;
        lastActivated = i;
        }
    UXMenu* menuForToken(UXTokenField* f, i32 i)
        {
        UXMenu* m = new UXMenu();
        m.addItem((u8*)"Security...", &self.security);
        m.addItem((u8*)"Remove", &self.remove);
        return m;
        }
    void security(UXMenuItem* m)
        {
        did = (u8*)"security";
        didToken = gTo.lastMenuToken;
        }
    void remove(UXMenuItem* m)
        {
        did = (u8*)"remove";
        didToken = gTo.lastMenuToken;
        }
    }
Acts* gActs;
UXWindow* gWin;
// a chip's centre, in the window's content
i32 cx(i32 k)
    {
    UXTokenItem* it = (UXTokenItem* ?)gTo.tokens.get((u16)k);
    return (i32)gTo.chips.absoluteFrame().x + (i32)it.x + (i32)it.w / (i32)2 - (i32)6;
    }
i32 cy(i32 k)
    {
    UXTokenItem* it = (UXTokenItem* ?)gTo.tokens.get((u16)k);
    return (i32)gTo.chips.absoluteFrame().y + (i32)it.y + (i32)UX_TOKEN_H / (i32)2;
    }

void finish(void)
    {
    Stdio.printf(gFails == (i32)0 ? "PASS: token chips under a finger\n" : "FAIL: %d check(s)\n", gFails);
    quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }
void afterWander(void)
    {
    ck((u8*)"a touch that wanders off a chip before it lifts is no tap", gActs.activated == (i32)1);
    finish();
    }
void afterHeld(void)
    {
    ck((u8*)"a long press on a chip: its menu (menuForToken), the item picked fires for it (lastMenuToken)",
       same(gActs.did, (u8*)"security") && gActs.didToken == (i32)1);
    ck((u8*)"...the chip selected, and the release after it is no tap", gTo.selectedToken() == (i32)1 && gActs.activated == (i32)1);
    // a press that moves 30 px before it lifts
    touch(gWin.handle, (i32)0, cx((i32)2), cy((i32)2));
    touch(gWin.handle, (i32)1, cx((i32)2) + (i32)30, cy((i32)2));
    touch(gWin.handle, (i32)2, cx((i32)2) + (i32)30, cy((i32)2));
    later((pointer)&afterWander, (i32)400);
    }
void held(void)
    {
    touch(gWin.handle, (i32)2, cx((i32)1), cy((i32)1)); // the finger lifts after the menu came up
    later((pointer)&afterHeld, (i32)600);
    }
void afterTap(void)
    {
    ck((u8*)"a tap on a chip activates its token (tokenActivated), on the release", gActs.activated == (i32)1 && gActs.lastActivated == (i32)0);
    menuPick((i32)0);
    touch(gWin.handle, (i32)0, cx((i32)1), cy((i32)1)); // held: the window times it
    later((pointer)&held, (i32)1000);
    }
void touches(void)
    {
    touch(gWin.handle, (i32)0, cx((i32)0), cy((i32)0));
    touch(gWin.handle, (i32)2, cx((i32)0), cy((i32)0));
    later((pointer)&afterTap, (i32)400);
    }

void testBody(void)
    {
    gFails = (i32)0;
#if TOUCH_ANDROID
    ux_and_test_watchdog((i32)20000, (i32)2);
#else
    ux_ios_test_watchdog((i32)20000, (i32)2);
#endif
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    if (!gDriver.boot(&sw, &sh))
        {
        Stdio.printf("FAIL: boot\n");
        quit((i32)1);
        return;
        }
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"tokens", UXGeom.make((i16)0, (i16)0, (i16)sw, (i16)sh), content);
    UXApplication* app = new UXApplication();
    app.running = true;
    gApp = app;
    // as run() does: RunLoop.main()'s posted work and timers (the window times a long press with one)
    gDriver.setPostedHook(&uxRunPosted);
    RunLoop.main().setWakeHook(block void(void) { gDriver.wakeForPosted(); }, true);
    app.addWindow(win);
    UXTokenField* to = new UXTokenField();
    content.addSubview(to, UXGeom.make((i16)20, (i16)80, (i16)330, (i16)80));
    gActs = new Acts();
    gTo = to;
    to.setDelegate(gActs);
    to.addToken((u8*)"bob@example.com");
    to.addToken((u8*)"alice@example.com");
    to.addToken((u8*)"carol@example.org");
    win.tree.finalise();
    win.displayAll();
    gWin = win;
    later((pointer)&touches, (i32)800);
    }

void main(void)
    {
#if TOUCH_ANDROID
    gDriver = new UXAndroidDriver();
    ux_and_set_entry((pointer)&testBody);
    ux_and_shell_run();
#else
    gDriver = new UXIosDriver();
    ux_ios_set_entry((pointer)&testBody);
    ux_ios_shell_run();
#endif
    }
