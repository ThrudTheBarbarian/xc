---
title: UXNotifier
description: "The app's notifications and its icon badge: new mail while the app is in the background, and the unread count on its icon."
slug: versions/1.1/compiler/api/uxkit/uxnotifier
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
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

## Buttons on notifications

A notification can carry buttons, such as "I'm fine" and "Call for help" on an
alert. The app registers each kind of notification once, as a category with its
actions, and names the category when it posts. The ids are the app's own, and
they come back to it, as given, when the user picks a button.

```c
UXNotifyCategory* cat = UXNotifyCategory.make((u8*)"alert.release");
cat.add((u8*)"fine", (u8*)"I'm fine", 0)
   .add((u8*)"help", (u8*)"Call for help", UX_NOTIFY_ACTION_DESTRUCTIVE | UX_NOTIFY_ACTION_FOREGROUND);
cat.addText((u8*)"reply", (u8*)"Reply", (u8*)"Send", (u8*)"A few words", 0);
UXNotifier.registerCategory(cat);
UXNotifier.setOnAction(&self.picked);   // void picked(u8* ident, u8* action, u8* text)
...
UXNotifier.postInCategory((u8*)"alert-1", (u8*)"Release", (u8*)"Are you all right?", (u8*)"alert.release");
```

| Backend | Buttons |
|---|---|
| macOS | the notification centre's actions; the app must be a bundle |
| iOS | the notification centre's actions |
| Android | the notification's action buttons; a text action is a reply field in the notification |
| Web | none: a page's `Notification` takes no actions (only a service worker's does), so the notification shows without them |
| Others | none |

### UXNotifyCategory

```c
static UXNotifyCategory* make(u8* ident)
UXNotifyCategory* add(u8* ident, u8* title, i32 options)
UXNotifyCategory* addText(u8* ident, u8* title, u8* button, u8* placeholder, i32 options)
```

A kind of notification and its buttons. `add` adds a button with the app's id,
its title and its options; `addText` adds one that first asks for a line of text,
with the send button's title and the field's placeholder. Both return the
category, so calls chain. The options are any of `UX_NOTIFY_ACTION_DESTRUCTIVE`
(it deletes or ends something; macOS and iOS show it in red),
`UX_NOTIFY_ACTION_FOREGROUND` (it brings the app to the front) and
`UX_NOTIFY_ACTION_TEXT` (set by `addText`).

### supportsActions / registerCategory / postInCategory

```c
static bool supportsActions(void)
static bool registerCategory(UXNotifyCategory* c)
static bool postInCategory(u8* ident, u8* title, u8* body, u8* category)
```

`supportsActions` is whether notifications here can carry buttons.
`registerCategory` registers a category; registering one again with the same id
replaces it. It returns false where notifications carry no buttons.
`postInCategory` posts like `post`, with the buttons of the named category; where
there are none, it shows the notification without them, and a tap on it is
`setOnOpen`'s.

### setOnAction

```c
static void setOnAction(callback c void(u8* ident, u8* action, u8* text))
```

`c` hears the user pick a button: the notification's `ident`, the action's id,
and, for a text action, the text typed (`""` for any other). A tap on the
notification itself is still `setOnOpen`'s, and dismissing it calls neither. On
Android the notification goes once a button is picked. The strings belong to the
call: copy what you keep.
