// test_ios_notify_shown.xc — a notification that really shows, on iOS (the simulator): asks for the
// permission (the first run shows the system's prompt, which a person answers once; the simulator
// remembers it), posts, finds it delivered in the notification centre, removes it and finds it gone.
#import <Stdio.xc>
#import "UXIosDriver.xc"
#import "UXApplication.xc"
#import "UXNotifier.xc"

extern i32 ux_ios_test_notify_delivered(u8* ident);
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
void finish(void)
    {
    Stdio.printf(gFails == (i32)0 ? "PASS: a notification shows (iOS)\n" : "FAIL: %d check(s)\n", gFails);
    ux_ios_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }
void removed(void)
    {
    ck(ux_ios_test_notify_delivered((u8*)"uxkit-shown") == (i32)0, "removed, it is gone");
    finish();
    }
void delivered(void)
    {
    ck(ux_ios_test_notify_delivered((u8*)"uxkit-shown") == (i32)1, "it is delivered to the notification centre");
    UXNotifier.remove((u8*)"uxkit-shown");
    ux_ios_test_call_later((pointer)&removed, (i32)1000);
    }
class Ctl : Object
    {
    void answered(i32 state)
        {
        Stdio.printf("  (permission answer %d)\n", state);
        ck(state == (i32)UX_NOTIFY_GRANTED, "the permission is granted");
        if (state != (i32)UX_NOTIFY_GRANTED)
            {
            finish();
            return;
            }
        ck(UXNotifier.post((u8*)"uxkit-shown", (u8*)"UXKit", (u8*)"A notification from the test"), "a post is taken");
        ux_ios_test_call_later((pointer)&delivered, (i32)1500);
        }
    }
Ctl* gCtl;
void testBody(void)
    {
    ux_ios_test_watchdog((i32)600000, (i32)2); // time for a person at the prompt
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.running = true;
    gApp = app;
    gCtl = new Ctl();
    Stdio.printf("  (permission before asking %d)\n", UXNotifier.permission());
    UXNotifier.requestPermission(&gCtl.answered);
    }
void main(void)
    {
    gDriver = new UXIosDriver();
    ux_ios_set_entry((pointer)&testBody);
    ux_ios_shell_run();
    }
