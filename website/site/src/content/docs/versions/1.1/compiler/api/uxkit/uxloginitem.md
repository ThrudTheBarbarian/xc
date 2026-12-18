---
title: UXLoginItem
description: "Opening the app when the user logs in, and knowing that this run was started that way, so it can start with no window."
slug: versions/1.1/compiler/api/uxkit/uxloginitem
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

`UXLoginItem` opens the app when the user logs in, so it can keep working in
the background. Pair it with
[`setQuitsWhenLastWindowCloses(false)`](/versions/1.1/compiler/api/uxkit/uxapplication/#setquitswhenlastwindowcloses)
and a [`UXStatusItem`](/versions/1.1/compiler/api/uxkit/uxstatusitem/) to reach it by.

```c
#import "UXLoginItem.xc"
```

```c
UXLoginItem.setEnabled(openAtLogin.isChecked());  // from a check box
...
if (!UXLoginItem.launchedAtLogin())
    showMainWindow();                              // at login: just the status item
```

| Backend | Where it is kept |
|---|---|
| macOS 13 and later | the system's login items for the app (`SMAppService`); it needs an app bundle, and a program run on its own is not supported |
| Windows | the user's Run key, `HKCU\Software\Microsoft\Windows\CurrentVersion\Run`: the program, quoted, then `--login` |
| Linux | an XDG autostart entry, `$XDG_CONFIG_HOME/autostart/<identifier>.desktop` (`~/.config` when that is not set), starting the program with `--login` |
| iOS, Android, the web | none: [`supported`](#supported) is `false` |

On Windows and Linux a login launch carries the argument `--login`, which
[`launchedAtLogin`](#launchedatlogin) reads. macOS does not mark a login launch
for the app, so there `launchedAtLogin` is `true` only when the app was started
with `--login` itself.

## Topics

**The entry** · [setIdentifier](#setidentifier) · [identifier](#identifier)
**On or off** · [supported](#supported) · [isEnabled](#isenabled) · [setEnabled](#setenabled)
**This run** · [launchedAtLogin](#launchedatlogin)

### setIdentifier

```c
static void setIdentifier(u8* ident)
```

The name the entry is kept under on Windows and Linux. Letters, digits, `.`,
`-` and `_` are kept, and anything else becomes `-`. macOS keeps it under the
app bundle's own identifier.

### identifier

```c
static u8* identifier(void)
```

The identifier as set, or else the program's file name without its directory
or `.exe`.

### supported

```c
static bool supported(void)
```

Whether this platform, and this build of the app, can open it at login.

### isEnabled

```c
static bool isEnabled(void)
```

Whether it opens at login now, as the system has it: the user may have changed
it in the system's settings.

### setEnabled

```c
static bool setEnabled(bool on)
```

Opens the app at login, or stops; `true` when that is how it stands afterwards.

### launchedAtLogin

```c
static bool launchedAtLogin(void)
```

Whether this run was started at login (its arguments hold `--login`). An app
starts with no window then.
