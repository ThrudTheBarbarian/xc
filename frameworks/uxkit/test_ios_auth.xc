// test_ios_auth.xc — UXAuthSession on iOS: a sign-in started over a window is an
// ASWebAuthenticationSession for the URL and callback scheme (made, not shown: the shim's test mode);
// the browser coming back to the scheme ends it with the URL, whose code and state read back decoded;
// the user cancelling, or the app, ends it cancelled; a session the app let go still finishes.
#import <Stdio.xc>
#import "UXIosDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXAuthSession.xc"

extern void ux_ios_set_auth_test(i32 on);
extern i32 ux_ios_test_auth(u8* out, i32 cap);
extern void ux_ios_test_auth_return(u8* url);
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
i32 gDone;
i32 gLast;
class Ctl : Object
    {
    void done(UXAuthSession* s)
        {
        gDone = gDone + (i32)1;
        gLast = s.status();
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
    ux_ios_set_auth_test((i32)1);
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.running = true;
    gApp = app;
    gCtl = new Ctl();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Accounts", UXGeom.make((i16)40, (i16)40, (i16)400, (i16)300), new UXView());
    u8* req = (u8*)"https://accounts.example.com/o/oauth2/auth?client_id=mail&redirect_uri=com.example.mail:/oauth&code_challenge=x&state=xyz";
    UXAuthSession* s = UXAuthSession.start(win, req, (u8*)"com.example.mail", true, &gCtl.done);
    u8 out[512];
    ck(s.status() == (i32)UX_AUTH_PENDING, "a sign-in started is pending");
    ck(ux_ios_test_auth(&out[0], (i32)512) != (i32)0, "an ASWebAuthenticationSession is running");
    ck(UXIcon.same(&out[0], (u8*)"https://accounts.example.com/o/oauth2/auth?client_id=mail&redirect_uri=com.example.mail:/oauth&code_challenge=x&state=xyz|com.example.mail|1"),
       "...for the request, the callback scheme, ephemeral");
    ck(UXAuthSession.start(win, req, (u8*)"com.example.mail", false, &gCtl.done).status() == (i32)UX_AUTH_UNAVAILABLE && gDone == (i32)1,
       "a second at the same time cannot start");
    gDone = (i32)0;
    ux_ios_test_auth_return((u8*)"com.example.mail:/oauth?code=4%2F0Ab_x%2By&scope=mail+read&state=xyz");
    ck(gDone == (i32)1 && s.status() == (i32)UX_AUTH_OK, "the browser coming back ends it, and the app hears it");
    ck(same(s.queryValue((u8*)"code").cString(), (u8*)"4/0Ab_x+y") && same(s.queryValue((u8*)"state").cString(), (u8*)"xyz"),
       "the code and state, percent-decoded");
    ck(same(s.queryValue((u8*)"scope").cString(), (u8*)"mail read") && s.queryValue((u8*)"error") == (String*)0, "a + is a space; a parameter not there is 0");
    ck(ux_ios_test_auth(&out[0], (i32)512) == (i32)0, "the session is over");
    UXAuthSession* c = UXAuthSession.start(win, req, (u8*)"com.example.mail", false, &gCtl.done);
    ux_ios_test_auth_return((u8*)0);
    ck(c.status() == (i32)UX_AUTH_CANCELLED && c.callbackURL() == (String*)0 && gLast == (i32)UX_AUTH_CANCELLED, "the user closing it: cancelled");
    UXAuthSession* e = UXAuthSession.start(win, req, (u8*)"com.example.mail", false, &gCtl.done);
    e.cancel();
    ck(e.status() == (i32)UX_AUTH_CANCELLED && ux_ios_test_auth(&out[0], (i32)512) == (i32)0, "the app cancelling it: cancelled, and over");
    gDone = (i32)0;
    UXAuthSession.start(win, req, (u8*)"com.example.mail", false, &gCtl.done);
    ux_ios_test_auth_return((u8*)"com.example.mail:/oauth?code=z");
    ck(gDone == (i32)1 && gLast == (i32)UX_AUTH_OK, "a session the app did not keep still finishes");
    Stdio.printf(gFails == (i32)0 ? "PASS: sign-in through the system browser (iOS)\n" : "FAIL: %d check(s)\n", gFails);
    ux_ios_test_call_later((pointer)&finish, (i32)300);
    }
void main(void)
    {
    gDriver = new UXIosDriver();
    ux_ios_set_entry((pointer)&testBody);
    ux_ios_shell_run();
    }
