// UXAuthSession.xc — signing in through the system browser (OAuth 2.0 for native apps, RFC 8252): the
// app opens the provider's authorisation page in the browser the user already trusts, with its saved
// passwords and passkeys, and hears the redirect back to its callback scheme carrying the code.  The
// app never sees the password, and the page is not a web view the app could read.
//
// macOS and iOS: ASWebAuthenticationSession.  Linux and Windows: the default browser and a loopback
// redirect (UXAuthLoopback).  Elsewhere (Android, the web, GEM) status() is UX_AUTH_UNAVAILABLE for now.
#import "UXViewDriver.xc"
#import "UXWindow.xc"
#import "UXLibc.xc"

#define UX_AUTH_PENDING 0
#define UX_AUTH_OK 1          // callbackURL() has the redirect
#define UX_AUTH_CANCELLED 2   // the user closed the sheet or the browser
#define UX_AUTH_UNAVAILABLE 3 // this platform has no system-browser sign-in here
#define UX_AUTH_FAILED 4

class UXAuthSession : Object
    {
    String* startURL;
    String* scheme;
    String* result;
    i32 state;
    bool ephemeral;
    callback onDone void(UXAuthSession* s);

    // Opens url (the provider's authorisation request, with your client id, redirect, PKCE challenge
    // and state) in the system browser over window w, and calls c when the browser comes back to
    // callbackScheme (the scheme of your redirect URI, as "com.example.mail"), or the user gives up.
    // ephemeral: no cookies shared with the user's browser (a fresh sign-in each time).
    static UXAuthSession* start(UXWindow* w, u8* url, u8* callbackScheme, bool ephemeral, callback c void(UXAuthSession* s))
        {
        UXAuthSession* s = new UXAuthSession();
        s.startURL = String.withCString(url);
        s.scheme = String.withCString(callbackScheme);
        s.result = (String*)0;
        s.state = (i32)UX_AUTH_PENDING;
        s.ephemeral = ephemeral;
        s.onDone = c;
        callback f i32(i32 handle, u8* u, u8* sch, i32 eph, pointer sess) = &gDriver.authStart;
        i32 started = (i32)0;
        if (f)
            {
            if (gAuthRunning == (Array<UXAuthSession>*)0)
                {
                gAuthRunning = new Array();
                }
            gAuthRunning.add(s);
            started = f(w != (UXWindow*)0 ? w.handle : (i32)0, s.startURL.cString(), s.scheme.cString(), ephemeral ? (i32)1 : (i32)0,
                        (pointer)s);
            }
        if (started == (i32)0)
            {
            s.finish((u8*)0, (i32)UX_AUTH_UNAVAILABLE);
            }
        return s;
        }
    // UX_AUTH_PENDING until it ends, then _OK, _CANCELLED, _UNAVAILABLE or _FAILED.
    i32 status(void)
        {
        return state;
        }
    // The URL the browser was sent back to (UX_AUTH_OK), with the code and state in its query.
    String* callbackURL(void)
        {
        return result;
        }
    // A query parameter of the callback URL ("code", "state", "error"), percent-decoded; 0 if absent.
    String* queryValue(u8* name)
        {
        if (result == (String*)0)
            {
            return (String*)0;
            }
        u8* u = result.cString();
        i32 i = (i32)0;
        while (u[i] != (u8)0 && u[i] != (u8)63) // ?
            {
            i = i + (i32)1;
            }
        while (u[i] != (u8)0 && u[i] != (u8)35) // until #
            {
            i = i + (i32)1; // past ? or &
            i32 k = (i32)0;
            bool m = true;
            while (name[k] != (u8)0)
                {
                if (u[i + k] != name[k])
                    {
                    m = false;
                    break;
                    }
                k = k + (i32)1;
                }
            if (m && u[i + k] == (u8)61)
                {
                i32 a = i + k + (i32)1;
                i32 e = a;
                while (u[e] != (u8)0 && u[e] != (u8)38 && u[e] != (u8)35)
                    {
                    e = e + (i32)1;
                    }
                return UXAuthSession.percentDecoded(u, a, e);
                }
            while (u[i] != (u8)0 && u[i] != (u8)38 && u[i] != (u8)35)
                {
                i = i + (i32)1;
                }
            }
        return (String*)0;
        }
    // Gives up on a session still running: the browser sheet closes, status is _CANCELLED.
    void cancel(void)
        {
        callback f void(pointer sess) = &gDriver.authCancel;
        if (!f || state != (i32)UX_AUTH_PENDING) // (a callback is never an operand of && here: wasm32 misreads one, #1123)
            {
            return;
            }
        f((pointer)self);
        }
    // The driver: the session ended with this URL (or 0) and status.
    void finish(u8* url, i32 st)
        {
        if (state != (i32)UX_AUTH_PENDING)
            {
            return;
            }
        result = url != (u8*)0 ? String.withCString(url) : (String*)0;
        state = st;
        if (onDone)
            {
            onDone(self);
            }
        if (gAuthRunning != (Array<UXAuthSession>*)0)
            {
            for (u16 k = (u16)0; k < gAuthRunning.count(); k = k + (u16)1)
                {
                if (gAuthRunning.get(k) == (Object*)self)
                    {
                    gAuthRunning.removeAt((u32)k);
                    break;
                    }
                }
            }
        }
    static String* percentDecoded(u8* u, i32 a, i32 e)
        {
        u8* out = (u8*)malloc((u32)(e - a + (i32)1));
        i32 n = (i32)0;
        i32 i = a;
        while (i < e)
            {
            u8 c = u[i];
            if (c == (u8)37 && i + (i32)2 < e + (i32)1 && UXAuthSession.hex(u[i + (i32)1]) >= (i32)0 && UXAuthSession.hex(u[i + (i32)2]) >= (i32)0)
                {
                out[n] = (u8)(UXAuthSession.hex(u[i + (i32)1]) * (i32)16 + UXAuthSession.hex(u[i + (i32)2]));
                i = i + (i32)3;
                }
            else
                {
                out[n] = c == (u8)43 ? (u8)32 : c;
                i = i + (i32)1;
                }
            n = n + (i32)1;
            }
        out[n] = (u8)0;
        String* s = String.withCString(out);
        free((pointer)out);
        return s;
        }
    static i32 hex(u8 c)
        {
        if (c >= (u8)48 && c <= (u8)57) { return (i32)c - (i32)48; }
        if (c >= (u8)97 && c <= (u8)102) { return (i32)c - (i32)87; }
        if (c >= (u8)65 && c <= (u8)70) { return (i32)c - (i32)55; }
        return (i32)-1;
        }
    }

// The sessions running: held until they finish, so the app may drop its own reference.
Array<UXAuthSession>* gAuthRunning;

// For a driver: a session it started ended (status UX_AUTH_*).
void ux_auth_finished(pointer sess, u8* url, i32 st)
    {
    UXAuthSession* s = (UXAuthSession* ?)(Object*)sess;
    if (s != (UXAuthSession*)0)
        {
        s.finish(url, st);
        }
    }
