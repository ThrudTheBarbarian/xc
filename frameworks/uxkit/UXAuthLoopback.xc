// UXAuthLoopback.xc — signing in through the system browser where the platform has no sign-in session
// of its own (Windows, Linux): the loopback redirect of OAuth 2.0 for native apps (RFC 8252 §7.3).  The
// app asks for a redirect URL first -- http://127.0.0.1:<port>/<path>, on a port the system picks, the
// loopback address only (§8.3) -- and names it in its authorisation request; UXAuthSession.start then
// opens the request in the default browser, and a thread waits for the browser's one request to that
// address, answers it with a short page, and hands the URL it asked for (the code and state in its
// query) back to the app on the main thread.  Where there is no TCP (the web) redirect() answers 0.
#import "UXAuthSession.xc"
#import "UXViewDriver.xc"
#import "Socket.xc"
#if !_SOCKET_NO_TCP
#import "Thread.xc" // where there is no TCP (the web) there is no listener to wait on, and a wasm32 library starts no thread
#endif
#import "RunLoop.xc"

class UXAuthLoopback : Object
    {
    Socket* server;
    u16 port;
    UXAuthSession* sess;
#if !_SOCKET_NO_TCP
    Thread* waiter;
#endif
    String* got;      // the request target the browser asked for (path and query)
    bool cancelled;

    // A redirect URL for the next sign-in: listening already, on the loopback address, on a port the
    // system picked.  0 if it could not listen.  Name it, unchanged, as the request's redirect_uri.
    static String* redirect(u8* path)
        {
        UXAuthLoopback* l = new UXAuthLoopback();
        try
            {
            l.server = Socket.listenLoopback((u16)0);
            }
        catch (SocketError e)
            {
            return (String*)0;
            }
        l.port = l.server.localPort();
        l.got = (String*)0;
        l.cancelled = false;
        if (gAuthLoopback != (UXAuthLoopback*)0)
            {
            gAuthLoopback.server.close();
            }
        gAuthLoopback = l;
        u8 buf[256];
        i32 n = UXAuthLoopback.put(&buf[0], (i32)0, (u8*)"http://127.0.0.1:");
        n = UXAuthLoopback.putInt(&buf[0], n, (i32)l.port);
        n = UXAuthLoopback.put(&buf[0], n, (u8*)"/");
        i32 k = (i32)0;
        while (path[k] == (u8)47)
            {
            k = k + (i32)1;
            }
        while (path[k] != (u8)0 && n < (i32)250)
            {
            buf[n] = path[k];
            n = n + (i32)1;
            k = k + (i32)1;
            }
        buf[n] = (u8)0;
        return String.withCString(&buf[0]);
        }

    // The driver: the browser has the request; wait for its answer on a thread.
    void begin(UXAuthSession* s)
        {
        sess = s;
#if _SOCKET_NO_TCP
        // No TCP (the web): redirect() cannot listen and returns 0, so no sign-in comes here.
        deliver();
#else
        waiter = Thread.spawn(&self.wait);
#endif
        }
    // The waiting thread: one connection (five minutes at most), its request line read, a page sent.
    void wait(void)
        {
        Socket* c = server.accept((i32)300000);
        if (c != (Socket*)0)
            {
            u8 req[4096];
            i32 n = (i32)0;
            while (n < (i32)4095 && !UXAuthLoopback.hasLine(&req[0], n) && c.waitReadable((i32)5000))
                {
                Data* d = c.readAvailable((u32)(4095 - n));
                if (d == (Data*)0 || d.length() == (u32)0)
                    {
                    break;
                    }
                u8* b = d.bytes();
                for (u32 i = (u32)0; i < d.length(); i = i + (u32)1)
                    {
                    req[n] = b[i];
                    n = n + (i32)1;
                    }
                }
            req[n] = (u8)0;
            // "GET <target> HTTP/1.1"
            if (n > (i32)4 && req[0] == (u8)71 && req[1] == (u8)69 && req[2] == (u8)84 && req[3] == (u8)32)
                {
                i32 e = (i32)4;
                while (req[e] != (u8)0 && req[e] != (u8)32 && req[e] != (u8)13)
                    {
                    e = e + (i32)1;
                    }
                req[e] = (u8)0;
                got = String.withCString(&req[4]);
                }
            u8* page = (u8*)"HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nConnection: close\r\n\r\n<!doctype html><title>Signed in</title><p style=\"font:16px system-ui;margin:3em\">You are signed in. You can close this window and go back to the app.</p>";
            c.write(page, (u32)UXAuthLoopback.len(page));
            c.close();
            }
        UXAuthLoopback* me = self; // a block captures locals, not self
        RunLoop.main().post(block void(void) { me.deliver(); });
        }
    // Back on the main thread: the session ends with the URL the browser asked for.
    void deliver(void)
        {
        server.close();
        if (gAuthLoopback == self)
            {
            gAuthLoopback = (UXAuthLoopback*)0;
            }
        if (got != (String*)0 && !cancelled)
            {
            u8 buf[4200];
            i32 n = UXAuthLoopback.put(&buf[0], (i32)0, (u8*)"http://127.0.0.1:");
            n = UXAuthLoopback.putInt(&buf[0], n, (i32)port);
            n = UXAuthLoopback.put(&buf[0], n, got.cString());
            sess.finish(&buf[0], (i32)UX_AUTH_OK);
            return;
            }
        sess.finish((u8*)0, cancelled ? (i32)UX_AUTH_CANCELLED : (i32)UX_AUTH_FAILED);
        }
    // The app gave up: the listener closes, and the waiting thread reports it.
    void cancel(void)
        {
        cancelled = true;
        server.close();
        }

    static bool hasLine(u8* b, i32 n)
        {
        for (i32 i = (i32)0; i + (i32)1 < n; i = i + (i32)1)
            {
            if (b[i] == (u8)13 && b[i + (i32)1] == (u8)10)
                {
                return true;
                }
            }
        return false;
        }
    static i32 put(u8* buf, i32 n, u8* s)
        {
        i32 k = (i32)0;
        while (s[k] != (u8)0)
            {
            buf[n] = s[k];
            n = n + (i32)1;
            k = k + (i32)1;
            }
        buf[n] = (u8)0;
        return n;
        }
    static i32 putInt(u8* buf, i32 n, i32 v)
        {
        u8 d[12];
        i32 k = (i32)0;
        if (v == (i32)0)
            {
            d[0] = (u8)48;
            k = (i32)1;
            }
        while (v > (i32)0)
            {
            d[k] = (u8)((i32)48 + v % (i32)10);
            v = v / (i32)10;
            k = k + (i32)1;
            }
        while (k > (i32)0)
            {
            k = k - (i32)1;
            buf[n] = d[k];
            n = n + (i32)1;
            }
        buf[n] = (u8)0;
        return n;
        }
    static i32 len(u8* s)
        {
        i32 n = (i32)0;
        while (s[n] != (u8)0)
            {
            n = n + (i32)1;
            }
        return n;
        }
    }

// The redirect the next sign-in will come back to (UXAuthLoopback.redirect made it).
UXAuthLoopback* gAuthLoopback;
// Tests: an opener in place of the system browser (it plays the browser).
callback gAuthOpenOverride i32(u8* u);

// For a driver with a browser to open but no sign-in session of its own: open url and wait on the
// loopback redirect made for it.  1 when started; 0 (unavailable) without a redirect or a browser.
i32 ux_auth_loopback_start(u8* url, pointer sess, callback open i32(u8* u))
    {
    UXAuthSession* s = (UXAuthSession* ?)(Object*)sess;
    if (gAuthLoopback == (UXAuthLoopback*)0 || s == (UXAuthSession*)0)
        {
        return (i32)0;
        }
    i32 opened = (i32)0;
    if (gAuthOpenOverride)
        {
        opened = gAuthOpenOverride(url);
        }
    else if (open)
        {
        opened = open(url);
        }
    if (opened == (i32)0)
        {
        return (i32)0;
        }
    gAuthLoopback.begin(s);
    return (i32)1;
    }
void ux_auth_loopback_cancel(pointer sess)
    {
    if (gAuthLoopback != (UXAuthLoopback*)0 && gAuthLoopback.sess == (UXAuthSession* ?)(Object*)sess)
        {
        gAuthLoopback.cancel();
        }
    }
