// UXNotifier.xc — the app's notifications and its icon badge: a mail client telling the user new mail
// came while it was in the background, and the unread count on its icon.  The platform's own: the
// notification centre on macOS and iOS, the status bar on Android, the browser's notifications on the
// web.  The user decides whether the app may notify; ask once, at a moment the user understands why.
#import "UXViewDriver.xc"
#import "Array.xc"
#import "UXString.xc" // UXStr.append: a category's actions, written for the driver

#define UX_NOTIFY_UNKNOWN 0     // not asked yet
#define UX_NOTIFY_GRANTED 1
#define UX_NOTIFY_DENIED 2
#define UX_NOTIFY_UNAVAILABLE 3 // this platform has no notifications here

callback gNotifyAsked void(i32 state);
callback gNotifyOpened void(u8* ident);
callback gNotifyAction void(u8* ident, u8* action, u8* text);

// An action's options (UXNotifyCategory.add): it deletes or ends something (shown in red where the
// platform marks it); it brings the app to the front; it asks the user for a line of text first.
#define UX_NOTIFY_ACTION_DESTRUCTIVE 1
#define UX_NOTIFY_ACTION_FOREGROUND 2
#define UX_NOTIFY_ACTION_TEXT 4

// One button on a notification: the app's id for it, its title, its options (UX_NOTIFY_ACTION_*) and,
// for a text reply, the send button's title and the field's placeholder.
class UXNotifyAction : Object
    {
    u8* ident;
    u8* title;
    i32 options;
    u8* button;
    u8* placeholder;
    }
// A kind of notification and the buttons it carries ("I'm fine" and "Call for help" on an alert).  The
// app registers it once (UXNotifier.registerCategory) and names it when it posts (postInCategory).  The
// ids are the app's own; they come back to it, as given, when the user picks a button.
class UXNotifyCategory : Object
    {
    u8* ident;
    Array<UXNotifyAction>* actions;
    static UXNotifyCategory* make(u8* ident)
        {
        UXNotifyCategory* c = new UXNotifyCategory();
        c.ident = UXStr.dup(ident != (u8*)0 ? ident : (u8*)"");
        c.actions = new Array();
        return c;
        }
    // A button: the app's id, its title, UX_NOTIFY_ACTION_* options.  Returns the category, to chain.
    UXNotifyCategory* add(u8* ident, u8* title, i32 options)
        {
        UXNotifyAction* a = new UXNotifyAction();
        a.ident = UXStr.dup(ident != (u8*)0 ? ident : (u8*)"");
        a.title = UXStr.dup(title != (u8*)0 ? title : (u8*)"");
        a.options = options;
        a.button = UXStr.dup((u8*)"");
        a.placeholder = UXStr.dup((u8*)"");
        actions.add(a);
        return self;
        }
    // A button that asks for a line of text first (a quick reply): the text comes back with the action.
    UXNotifyCategory* addText(u8* ident, u8* title, u8* button, u8* placeholder, i32 options)
        {
        self.add(ident, title, options | (i32)UX_NOTIFY_ACTION_TEXT);
        UXNotifyAction* a = (UXNotifyAction* ?)actions.get(actions.count() - (u32)1);
        a.button = UXStr.dup(button != (u8*)0 ? button : (u8*)"");
        a.placeholder = UXStr.dup(placeholder != (u8*)0 ? placeholder : (u8*)"");
        return self;
        }
    u32 count(void)
        {
        return actions.count();
        }
    UXNotifyAction* actionAt(u32 i)
        {
        return (UXNotifyAction* ?)actions.get(i);
        }
    // For a driver: the actions as one string, each action's fields joined by 0x1F (id, title, options
    // in decimal, button, placeholder) and the actions by 0x1E; so every backend reads one argument.
    u8* spec(void)
        {
        u8* s = UXStr.dup((u8*)"");
        for (u32 i = (u32)0; i < actions.count(); i = i + (u32)1)
            {
            UXNotifyAction* a = self.actionAt(i);
            if (i > (u32)0)
                {
                s = UXStr.append(s, (u8*)"\x1e");
                }
            s = UXStr.append(s, a.ident);
            s = UXStr.append(s, (u8*)"\x1f");
            s = UXStr.append(s, a.title);
            s = UXStr.append(s, (u8*)"\x1f");
            s = UXStr.append(s, UXStr.fromInt(a.options));
            s = UXStr.append(s, (u8*)"\x1f");
            s = UXStr.append(s, a.button);
            s = UXStr.append(s, (u8*)"\x1f");
            s = UXStr.append(s, a.placeholder);
            }
        return s;
        }
    }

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
    // Whether notifications here can carry buttons (macOS and iOS, as an app bundle; Android).  Where
    // they cannot, postInCategory shows the notification without them, and a tap is setOnOpen's.
    static bool supportsActions(void)
        {
        callback f i32(void) = &gDriver.notifySupportsActions;
        if (!f)
            {
            return false;
            }
        return f() != (i32)0;
        }
    // Register a kind of notification and its buttons, once (again with the same id replaces it).
    // False where notifications carry no buttons.
    static bool registerCategory(UXNotifyCategory* c)
        {
        callback f i32(u8* id, u8* spec) = &gDriver.notifyCategory;
        if (!f || c == (UXNotifyCategory*)0)
            {
            return false;
            }
        return f(c.ident, c.spec()) != (i32)0;
        }
    // Show a notification with the buttons of a registered category; where there are none, as post.
    static bool postInCategory(u8* ident, u8* title, u8* body, u8* category)
        {
        callback f i32(u8* id, u8* t, u8* b, u8* cat) = &gDriver.notifyPostCategory;
        if (!f) // (a callback is never an operand of && here: wasm32 misreads one, #1123)
            {
            return UXNotifier.post(ident, title, body);
            }
        return f(ident, title, body, category != (u8*)0 ? category : (u8*)"") != (i32)0;
        }
    // Hear the user pick a button: the notification's ident, the action's id, and the text typed for a
    // text action ("" for any other).  The strings are the call's: copy what you keep.
    static void setOnAction(callback c void(u8* ident, u8* action, u8* text))
        {
        gNotifyAction = c;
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
// For a driver: the user picked a button (text: the reply typed, or nil).
void ux_notify_action(u8* ident, u8* action, u8* text)
    {
    if (gNotifyAction)
        {
        gNotifyAction(ident != (u8*)0 ? ident : (u8*)"", action != (u8*)0 ? action : (u8*)"", text != (u8*)0 ? text : (u8*)"");
        }
    }
