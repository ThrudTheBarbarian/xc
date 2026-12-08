// test_ios_notify.xc — UXNotifier on iOS, in the simulator: a freshly installed app has not been asked,
// so the permission reads not asked and a post shows nothing (asking shows the system's prompt, which a
// person answers, so the gate does not ask); the badge call is taken; a notification the user opens
// reaches the app with its ident.
#import <Stdio.xc>
#import "UXIosDriver.xc"
#import "UXApplication.xc"
#import "UXNotifier.xc"

extern void ux_ios_test_notify_open(u8* ident);
extern void ux_ios_set_entry(pointer fn);
extern void ux_ios_shell_run(void);
extern void ux_ios_quit(i32 rc);
extern void ux_ios_test_watchdog(i32 ms, i32 rc);
extern void ux_ios_test_call_later(pointer fn, i32 ms);

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
i32 gAnswer = (i32)-1;
u8 gOpened[64];
class Ctl : Object
    {
    void answered(i32 state)
        {
        gAnswer = state;
        }
    void opened(u8* ident)
        {
        i32 i = (i32)0;
        while (ident[i] != (u8)0 && i < (i32)63)
            {
            gOpened[i] = ident[i];
            i = i + (i32)1;
            }
        gOpened[i] = (u8)0;
        }
    }
Ctl* gCtl;
void finish(void)
    {
    ux_ios_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }
void testBody(void)
    {
    ux_ios_test_watchdog((i32)30000, (i32)2);
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.running = true;
    gApp = app;
    gCtl = new Ctl();
    ck(UXNotifier.permission() == (i32)UX_NOTIFY_UNKNOWN, "a fresh install has not been asked");
    ck(!UXNotifier.post((u8*)"mail-1", (u8*)"Alice", (u8*)"Lunch?"), "a post before the user allows it shows nothing");
    ck(UXNotifier.setBadge((i32)3), "the badge is taken");
    UXNotifier.setOnOpen(&gCtl.opened);
    ux_ios_test_notify_open((u8*)"mail-1");
    ck(UXIcon.same(&gOpened[0], (u8*)"mail-1"), "a notification the user opens reaches the app with its ident");
    UXNotifier.setBadge((i32)0);
    Stdio.printf(gFails == (i32)0 ? "PASS: notifications (iOS)\n" : "FAIL: %d check(s)\n", gFails);
    ux_ios_test_call_later((pointer)&finish, (i32)300);
    }
void main(void)
    {
    gDriver = new UXIosDriver();
    ux_ios_set_entry((pointer)&testBody);
    ux_ios_shell_run();
    }
