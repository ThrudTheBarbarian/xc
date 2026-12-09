---
title: UXNotifier
description: "The app's notifications and its icon badge: new mail while the app is in the background, and the unread count on its icon."
---

`UXNotifier` shows the app's notifications and sets the badge on its icon. A
mail client uses it to tell the user that new mail arrived while the app was in
the background, and to show the unread count on its icon. The notifications are
the platform's own. The user decides whether the app may notify, so ask once, at
a moment when the user understands why.

```c
#import "UXNotifier.xc"
```

```c
void answered(i32 state)
    {
    if (state == UX_NOTIFY_GRANTED)
        UXNotifier.post((u8*)"mail-4711", (u8*)"Alice", (u8*)"Lunch on Friday?");
    }
...
UXNotifier.setOnOpen(&self.showMessage);   // void showMessage(u8* ident)
UXNotifier.requestPermission(&self.answered);
UXNotifier.setBadge(unread);
```

| Backend | Notifications | Badge |
|---|---|---|
| macOS | the notification centre; the app must be a bundle with an identifier (`xcc --emit-app --bundle-id <id>`) | the Dock tile |
| iOS | the notification centre | the home-screen icon |
| Web | the browser's notifications; the user allows them for the site | an installed web app's badge |
| Android | the status bar, on a channel named after the app; the app's manifest must declare `POST_NOTIFICATIONS` (`xcc --emit-apk --uses-permission POST_NOTIFICATIONS`) | none: Android shows its own dot |
| Others | not yet: `permission` is `UX_NOTIFY_UNAVAILABLE` | not yet |

### permission / requestPermission

```c
static i32  permission(void)
static void requestPermission(callback done void(i32 state))
```

`permission` is whether the app may notify, as far as the platform can say
without asking: `UX_NOTIFY_UNKNOWN` (not asked yet), `UX_NOTIFY_GRANTED`,
`UX_NOTIFY_DENIED`, or `UX_NOTIFY_UNAVAILABLE` (no notifications here).
`requestPermission` shows the platform's prompt the first time and calls `done`
with the answer. Asked again after the user answered, it gives that answer
without a prompt. Where there are no notifications, `done` is called at once
with `UX_NOTIFY_UNAVAILABLE`.

### post / remove

```c
static bool post(u8* ident, u8* title, u8* body)
static void remove(u8* ident)
```

`post` shows a notification now. `ident` names it; a second post with the same
`ident` replaces it. It returns false where there are no notifications or the
app may not notify. While the app is in front, the notification still shows.
`remove` takes one away, for example when the message was read on another
device.

### setBadge

```c
static bool setBadge(i32 n)
```

The number on the app's icon; `0` takes it off. Returns false where the platform
shows none.

### setOnOpen

```c
static void setOnOpen(callback c void(u8* ident))
```

`c` hears the user open a notification, with its `ident`, as the app comes to
the front. Set it early in launch: an app started by a tap on its notification
hears which one.
