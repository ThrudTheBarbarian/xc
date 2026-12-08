// test_ios_bgrefresh.xc — UXBackgroundRefresh on iOS, in the simulator: start registers the task (the
// Info.plist names the identifier and the fetch background mode; one it does not name would throw) and
// submits a refresh request, which the simulator, having no background tasks, answers "unavailable" (on a
// device it is taken and pending, and iOS chooses when it runs); so start returns 0 here, and stop is
// harmless.
#import <Stdio.xc>
#import "UXIosDriver.xc"
#import "UXApplication.xc"
#import "UXBackgroundRefresh.xc"

extern i32 ux_ios_test_bg_pending(u8* ident);
extern i32 ux_ios_test_bg_error(void);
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
class Ctl : Object
    {
    void fetch(UXBackgroundRefresh* r)
        {
        r.done(true);
        }
    }
Ctl* gCtl;
UXBackgroundRefresh* gR;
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
    gR = UXBackgroundRefresh.start((u8*)"org.compile-xc.uxkit.test.fetch", (i32)900, &gCtl.fetch);
    Stdio.printf("  (start: %s, error %d)\n", gR != (UXBackgroundRefresh*)0 ? (u8*)"taken" : (u8*)"refused", ux_ios_test_bg_error());
    ck(gR == (UXBackgroundRefresh*)0 && ux_ios_test_bg_error() == (i32)2,
       "the task registers, and the simulator answers the request unavailable (it has no background tasks)");
    ck(ux_ios_test_bg_pending((u8*)"org.compile-xc.uxkit.test.fetch") == (i32)0, "nothing is left pending");
    Stdio.printf(gFails == (i32)0 ? "PASS: background refresh (iOS)\n" : "FAIL: %d check(s)\n", gFails);
    ux_ios_test_call_later((pointer)&finish, (i32)300);
    }
void main(void)
    {
    gDriver = new UXIosDriver();
    ux_ios_set_entry((pointer)&testBody);
    ux_ios_shell_run();
    }
