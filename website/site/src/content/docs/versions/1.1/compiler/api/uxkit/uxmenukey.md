---
title: UXMenuKey
description: "Reads a menu item's shortcut back out of its driver form, for a driver showing it in its own menus."
slug: versions/1.1/compiler/api/uxkit/uxmenukey
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

`UXMenuKey` is for drivers. It reads the shortcut that
[`UXMenuItem.encoded`](/versions/1.1/compiler/api/uxkit/uxmenuitem/#encoded) writes after
an item's title, and gives it for the driver's platform.

```c
#import "UXViewDriver.xc"
```

## Overview

After the title come a tab, the shortcut as the Mac names it, and optionally
the item's own shortcut off Apple's platforms:

- markers, then the key as one byte: `!` no command key (it is implied
  otherwise), `^` Control, `~` Option, `+` Shift;
- then, if the item gave one, `\x1F`, the markers `^` Control, `~` Alt and `+`
  Shift, and the key; nothing after the `\x1F` means none there.

The key is always the last byte of its part, so any key can be one. A letter is
upper case; the keys without a character are the `UX_MK_*` bytes
(`UX_MK_BACKSPACE`, `UX_MK_DELETE`, `UX_MK_RETURN`, `UX_MK_ESCAPE`, `UX_MK_TAB`,
`UX_MK_SPACE`, the arrows, `UX_MK_HOME`, `UX_MK_END`, `UX_MK_PAGEUP`,
`UX_MK_PAGEDOWN`, and `UX_MK_F1` onwards for F1 to F12).

```c
u8* s = items[j];                                // "Raw Source\t~U"
u8* title = UXMenuKey.title(s);                  // "Raw Source"
u8 key = UXMenuKey.keyFor(s, true);              // 'U'
i32 mac = UXMenuKey.modsFor(s, true);            // UX_MOD_ALT | UX_MOD_CMD
i32 pc = UXMenuKey.modsFor(s, false);            // UX_MOD_CTRL | UX_MOD_ALT
u8* w = UXMenuKey.labelledMods(s, (u8*)"\t", (u8*)"Ctrl+", (u8*)"Alt+", (u8*)"Shift+");  // "Raw Source\tCtrl+Alt+U"
```

## Topics

[keyFor](#keyfor) · [modsFor](#modsfor) · [resolveKey](#resolvekey) · [title](#title) · [labelledMods](#labelledmods) · [shortcutText](#shortcuttext) · [keyName](#keyname) · [fromKeyCode](#fromkeycode) · [fromEvent](#fromevent) · [key](#key--shift) · [shift](#key--shift) · [labelled](#labelled) · [tabAt](#tabat) · [append](#append)

### keyFor

```c
static u8 keyFor(u8* s, bool apple)
```

The shortcut's key on Apple's platforms (`apple`, where Command is the command
key) or elsewhere, or 0 when it has none there.

### modsFor

```c
static i32 modsFor(u8* s, bool apple)
```

Its modifier keys there, as an event carries them: `UX_MOD_SHIFT`,
`UX_MOD_CTRL`, `UX_MOD_ALT` and `UX_MOD_CMD`.

### resolveKey

```c
static u8 resolveKey(u8 macKey, i32 macMods, bool other, u8 otherKey, i32 otherMods, bool apple)
static i32 resolveMods(u8 macKey, i32 macMods, bool other, u8 otherKey, i32 otherMods, bool apple)
```

The same from an item's fields. Elsewhere Command is Control, Option is Alt and
Shift is Shift; the Mac's Control becomes Shift if the shortcut has none, else
Alt if it has none, else the item has no shortcut there. Control alone stays
Control. An item's own shortcut elsewhere (`other`) is used as it is.

### title

```c
static u8* title(u8* s)
```

The text before the shortcut: `s` itself when it has none, otherwise a new
copy.

### labelledMods

```c
static u8* labelledMods(u8* s, u8* sep, u8* ctrl, u8* alt, u8* shiftWord)
```

The text with the shortcut as it is off Apple's platforms spelled out after
`sep`, in the order Control, Alt, Shift, key, with the key named by
[`keyName`](#keyname). Win32 uses `"\t"`, `"Ctrl+"`, `"Alt+"`, `"Shift+"`. The
title alone when the item has no shortcut there.

### shortcutText

```c
static u8* shortcutText(u8 k, i32 mods, bool apple)
```

A shortcut as people read it, for a tooltip or a hint: where `apple`, the
modifier glyphs in Apple's order (⌃ Control, ⌥ Option, ⇧ Shift, ⌘ Command) and
then the key, `"⇧⌘Z"`; elsewhere `"Ctrl+"`, `"Alt+"` and `"Shift+"` and then the
key, as [`labelledMods`](#labelledmods) writes a menu's, `"Ctrl+Shift+Z"`. A
letter is written as on the key. `mods` are `UX_MOD_*`; null when `k` is 0.

### keyName

```c
static u8* keyName(u8 k)
```

A key byte's name off Apple's platforms: `"Backspace"`, `"Del"`, `"Enter"`,
`"Esc"`, `"Tab"`, `"Space"`, `"Up"`, `"PgDn"`, `"F5"`, or the character.

### fromKeyCode

```c
static u8 fromKeyCode(u16 k)
```

The key byte for a character or a `UX_KEY_*` code, as
[`UXMenuItem.setShortcutMods`](/versions/1.1/compiler/api/uxkit/uxmenuitem/#setshortcutmods)
stores it.

### fromEvent

```c
static u8 fromEvent(u16 k)
```

The key byte a key press is, for matching a shortcut. A Control-letter may
arrive as a control code (Control-Z is `$1A`), and Control-`[`, `\` and `]` as
`$1B` to `$1D`; scan codes tell those from Escape, Backspace, Tab and Return.

### key / shift

```c
static u8 key(u8* s)
static bool shift(u8* s)
```

The Mac shortcut's key, and whether it has Shift.

### labelled

```c
static u8* labelled(u8* s, u8* sep, u8* ctrl, u8* shiftWord)
```

[`labelledMods`](#labelledmods) with `"Alt+"` for Alt. GEM uses two spaces,
`"^"` and the system font's up arrow.

### tabAt

```c
static i32 tabAt(u8* s)
```

Where the shortcut starts, or -1 when there is none.

### append

```c
static i32 append(u8* b, i32 at, u8* w)
```

Copies `w` into `b` at `at` and returns the new end.

## See also

- [`UXMenuItem`](/versions/1.1/compiler/api/uxkit/uxmenuitem/#keyboard-shortcuts)
