// test_android_notify.xc — UXNotifier on Android, on the emulator: the APK declares POST_NOTIFICATIONS
// and the gate grants it (as a user's Allow would); the permission reads granted, asking answers
// granted, a post is in the status bar with its title and text, the user opening one reaches the app
// with its ident, a removed one goes, and there is no icon badge here.
#import <Stdio.xc>
#import "UXAndroidDriver.xc"
#import "UXApplication.xc"
#import "UXNotifier.xc"

extern i32 ux_and_test_notify_showing(u8* ident, u8* out, i32 cap);
extern void ux_and_test_notify_open(u8* ident);
extern void ux_and_test_notify_resume(void);
extern void ux_and_set_entry(pointer fn);
extern void ux_and_shell_run(void);
extern void ux_and_quit(i32 rc);
extern void ux_and_test_watchdog(i32 ms, i32 rc);
extern void ux_and_test_call_later(pointer fn, i32 ms);

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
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
    ux_and_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }
void removed(void)
    {
    u8 out[128];
    ck(ux_and_test_notify_showing((u8*)"mail-4712", &out[0], (i32)128) == (i32)0, "a removed one goes");
    ck(!UXNotifier.setBadge((i32)3), "no icon badge here");
    Stdio.printf(gFails == (i32)0 ? "PASS: notifications (Android)\n" : "FAIL: %d check(s)\n", gFails);
    ux_and_test_call_later((pointer)&finish, (i32)300);
    }
void resumed(void)
    {
    u8 out[128];
    ux_and_test_notify_resume();
    ck(same(&gOpened[0], (u8*)"mail-4711"), "the user opening it reaches the app with its ident");
    UXNotifier.post((u8*)"mail-4712", (u8*)"Bob", (u8*)"Minutes");
    UXNotifier.remove((u8*)"mail-4712");
    ux_and_test_call_later((pointer)&removed, (i32)800);
    }
void posted(void)
    {
    u8 out[128];
    ux_and_test_notify_showing((u8*)"mail-4711", &out[0], (i32)128);
    Stdio.printf("  (%s)\n", &out[0]);
    ck(same(&out[0], (u8*)"Alice|Lunch on Friday?"), "...and is in the status bar with its title and text");
    UXNotifier.setOnOpen(&gCtl.opened);
    ux_and_test_notify_open((u8*)"mail-4711"); // the tap; the app comes back to the front a moment later
    ux_and_test_call_later((pointer)&resumed, (i32)800);
    }
void later(void)
    {
    u8 out[128];
    ck(gAnswer == (i32)UX_NOTIFY_GRANTED, "asking answers granted");
    ck(UXNotifier.post((u8*)"mail-4711", (u8*)"Alice", (u8*)"Lunch on Friday?"), "a post is taken");
    ux_and_test_call_later((pointer)&posted, (i32)800); // the status bar takes it a moment later
    }
void testBody(void)
    {
    ux_and_test_watchdog((i32)30000, (i32)2);
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.running = true;
    gApp = app;
    gCtl = new Ctl();
    ck(UXNotifier.permission() == (i32)UX_NOTIFY_GRANTED, "the permission reads granted (the gate granted it)");
    UXNotifier.requestPermission(&gCtl.answered);
    ux_and_test_call_later((pointer)&later, (i32)800);
    }
void main(void)
    {
    gDriver = new UXAndroidDriver();
    ux_and_set_entry((pointer)&testBody);
    ux_and_shell_run();
    }
