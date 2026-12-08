// UXNotifier.xc — the app's notifications and its icon badge: a mail client telling the user new mail
// came while it was in the background, and the unread count on its icon.  The platform's own: the
// notification centre on macOS and iOS, the status bar on Android, the browser's notifications on the
// web.  The user decides whether the app may notify; ask once, at a moment the user understands why.
#import "UXViewDriver.xc"

#define UX_NOTIFY_UNKNOWN 0     // not asked yet
#define UX_NOTIFY_GRANTED 1
#define UX_NOTIFY_DENIED 2
#define UX_NOTIFY_UNAVAILABLE 3 // this platform has no notifications here

callback gNotifyAsked void(i32 state);
callback gNotifyOpened void(u8* ident);

class UXNotifier : Object
    {
    // Whether the app may notify (UX_NOTIFY_*), as far as the platform says without asking.
    static i32 permission(void)
        {
        callback f i32(void) = &gDriver.notifyPermission;
        return f ? f() : (i32)UX_NOTIFY_UNAVAILABLE;
        }
    // Ask the user (the platform's own prompt, the first time); done hears the answer.  Asking again
    // after the user answered gives that answer without a prompt.
    static void requestPermission(callback done void(i32 state))
        {
        gNotifyAsked = done;
        callback f i32(void) = &gDriver.notifyRequest;
        i32 asked = (i32)0;
        if (f)
            {
            asked = f();
            }
        if (asked == (i32)0)
            {
            ux_notify_permission((i32)UX_NOTIFY_UNAVAILABLE);
            }
        }
    // Show a notification now: ident names it (a second with the same ident replaces it), with a title
    // and a body.  False where the platform has none or the app may not notify.
    static bool post(u8* ident, u8* title, u8* body)
        {
        callback f i32(u8* id, u8* t, u8* b) = &gDriver.notifyPost;
        if (!f) // (a callback is never an operand of && here: wasm32 misreads one, #1123)
            {
            return false;
            }
        return f(ident, title, body) != (i32)0;
        }
    // Take a notification away (the mail was read elsewhere).
    static void remove(u8* ident)
        {
        callback f void(u8* id) = &gDriver.notifyRemove;
        if (f)
            {
            f(ident);
            }
        }
    // The number on the app's icon (the Dock tile, the home-screen icon, the browser's app badge);
    // 0 takes it off.  False where the platform shows none.
    static bool setBadge(i32 n)
        {
        callback f i32(i32 n) = &gDriver.notifyBadge;
        if (!f)
            {
            return false;
            }
        return f(n) != (i32)0;
        }
    // Hear the user open a notification (the app comes to the front): its ident.
    static void setOnOpen(callback c void(u8* ident))
        {
        gNotifyOpened = c;
        }
    }

// For a driver: the user answered (UX_NOTIFY_*), and the user opened a notification.
void ux_notify_permission(i32 state)
    {
    callback c void(i32 state) = gNotifyAsked;
    gNotifyAsked = (callback void(i32 state))0;
    if (c)
        {
        c(state);
        }
    }
void ux_notify_opened(u8* ident)
    {
    if (gNotifyOpened)
        {
        gNotifyOpened(ident);
        }
    }
