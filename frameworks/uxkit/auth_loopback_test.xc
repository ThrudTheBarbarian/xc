// auth_loopback_test.xc — shared by test_win32_auth.xc and test_gtk_auth.xc: a "browser" for the
// loopback sign-in.  Its open() is the test's opener in place of the system browser: from a thread it
// asks the redirect for /oauth?code=...&state=..., as a browser sent back by the provider does, and keeps
// the page it gets.
#import <Stdio.xc>
#import "Socket.xc"
#import "Thread.xc"
#import "UXAuthLoopback.xc"

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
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
bool contains(u8* s, u8* p)
    {
    for (i32 i = (i32)0; s[i] != (u8)0; i = i + (i32)1)
        {
        if (startsWith(&s[i], p))
            {
            return true;
            }
        }
    return false;
    }
class Browser : Object
    {
    u16 port;
    String* opened;
    u8 page[2048];
    Thread* th;
    i32 open(u8* url)
        {
        opened = String.withCString(url);
        page[0] = (u8)0;
        th = Thread.spawn(&self.run);
        return (i32)1;
        }
    void run(void)
        {
        Socket* s = (Socket*)0;
        try
            {
            s = Socket.connect(String.withCString((u8*)"127.0.0.1"), port);
            }
        catch (SocketError e)
            {
            return;
            }
        u8* req = (u8*)"GET /oauth?code=4%2F0Ab_x%2By&state=xyz HTTP/1.1\r\nHost: 127.0.0.1\r\nUser-Agent: test\r\n\r\n";
        i32 n = (i32)0;
        while (req[n] != (u8)0)
            {
            n = n + (i32)1;
            }
        s.write(req, (u32)n);
        i32 got = (i32)0;
        while (got < (i32)2000 && s.waitReadable((i32)3000))
            {
            Data* d = s.readAvailable((u32)(2000 - got));
            if (d == (Data*)0 || d.length() == (u32)0)
                {
                break;
                }
            u8* b = d.bytes();
            for (u32 i = (u32)0; i < d.length(); i = i + (u32)1)
                {
                page[got] = b[i];
                got = got + (i32)1;
                }
            }
        page[got] = (u8)0;
        s.close();
        }
    }
Browser* gBrowser;
i32 gDone;
i32 gLast;
UXAuthSession* gS;
class Ctl : Object
    {
    void done(UXAuthSession* s)
        {
        gDone = gDone + (i32)1;
        gLast = s.status();
        }
    }
Ctl* gCtl;
// The checks of one sign-in; pump(ms) turns the platform's loop and runs what threads posted.
void runChecks(UXWindow* win, callback pump void(void))
    {
    gCtl = new Ctl();
    gBrowser = new Browser();
    gAuthOpenOverride = &gBrowser.open;
    String* redir = UXAuthLoopback.redirect((u8*)"/oauth");
    ck(redir != (String*)0 && startsWith(redir.cString(), (u8*)"http://127.0.0.1:") && contains(redir.cString(), (u8*)"/oauth"),
       "a redirect on the loopback address, a port the system picked");
    Stdio.printf("  (%s)\n", redir.cString());
    gBrowser.port = gAuthLoopback.port;
    u8* req = (u8*)"https://accounts.example.com/o/oauth2/auth?client_id=mail&code_challenge=x&state=xyz";
    gS = UXAuthSession.start(win, req, (u8*)"", false, &gCtl.done);
    ck(gS.status() == (i32)UX_AUTH_PENDING && UXIcon.same(gBrowser.opened.cString(), req), "the request opened in the browser, pending");
    for (i32 k = (i32)0; k < (i32)400 && gDone == (i32)0; k = k + (i32)1)
        {
        if (pump)
            {
            pump();
            }
        Thread.sleepMs((u32)10); // the threads' round trip takes real time
        }
    ck(gDone == (i32)1 && gS.status() == (i32)UX_AUTH_OK, "the browser's request to the redirect ends it, and the app hears it");
    ck(gS.callbackURL() != (String*)0 && startsWith(gS.callbackURL().cString(), redir.cString()), "the callback URL is the redirect, with its query");
    ck(gS.queryValue((u8*)"code") != (String*)0 && UXIcon.same(gS.queryValue((u8*)"code").cString(), (u8*)"4/0Ab_x+y") &&
       UXIcon.same(gS.queryValue((u8*)"state").cString(), (u8*)"xyz"), "the code and state, decoded");
    gBrowser.th.join();
    ck(startsWith(&gBrowser.page[0], (u8*)"HTTP/1.1 200") && contains(&gBrowser.page[0], (u8*)"signed in"), "the browser is shown a page saying so");
    // the app gives up on one
    UXAuthLoopback.redirect((u8*)"oauth");
    gAuthOpenOverride = (callback i32(u8* u))0;
    UXBrowserless* nb = new UXBrowserless();
    gAuthOpenOverride = &nb.open;
    gDone = (i32)0;
    UXAuthSession* c = UXAuthSession.start(win, req, (u8*)"", false, &gCtl.done);
    c.cancel();
    for (i32 k = (i32)0; k < (i32)400 && gDone == (i32)0; k = k + (i32)1)
        {
        if (pump)
            {
            pump();
            }
        Thread.sleepMs((u32)10); // the threads' round trip takes real time
        }
    ck(gDone == (i32)1 && c.status() == (i32)UX_AUTH_CANCELLED, "the app cancelling it: cancelled");
    // no redirect made: unavailable
    gDone = (i32)0;
    ck(UXAuthSession.start(win, req, (u8*)"", false, &gCtl.done).status() == (i32)UX_AUTH_UNAVAILABLE, "without a redirect first: unavailable");
    }
// An opener that opens nothing (for the cancel check): the sign-in waits until the app gives up.
class UXBrowserless : Object
    {
    i32 open(u8* url)
        {
        return (i32)1;
        }
    }
