---
title: UXSpelling
description: "An Edit menu's Spelling and Grammar submenu, for a UXTextView or a UXDocView."
slug: versions/1.1/compiler/api/uxkit/uxspelling
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

`UXSpelling` adds the standard Spelling and Grammar submenu to an Edit menu. It
acts on a [`UXTextView`](/versions/1.1/compiler/api/uxkit/uxtextview/) or a
[`UXDocView`](/versions/1.1/compiler/api/uxkit/uxdocview/), or on whichever of them has the
keyboard.

```c
#import "UXSpelling.xc"
```

## Overview

```c
UXSpelling.addSpellingItems(editMenu, docView); // or nil: the text view in use
```

| Item | macOS | Elsewhere |
|---|---|---|
| Show Spelling and Grammar | ⌘: | F7 |
| Check Document Now | ⌘; | Ctrl+; |
| Check Spelling While Typing | a check mark | a check mark |
| Check Grammar With Spelling | a check mark | a check mark |

Show Spelling and Grammar opens the platform's spelling panel where it has
one (macOS). Elsewhere it selects the next misspelled word, where the platform
can find one. Check Document Now marks every misspelling. The two toggles turn
[`setSpellChecking`](/versions/1.1/compiler/api/uxkit/uxtextview/#setspellchecking--setgrammarchecking)
and `setGrammarChecking` on and off for the view in use, and show its setting.

## On the device only

Spell checking reads the text being written, so where that text goes matters.
By default, UXKit switches checking on only where the platform's checker is
known to run on the device: macOS, Windows and iOS.

- **The web: always off.** The checker would be the browser's, and it may be a
  cloud service the user turned on, such as Chrome's Enhanced spell check or
  Edge's Editor, which send the text to a server. A page can't tell whether
  that's on, or stop it; its only control is to turn spell checking off. So
  UXKit writes `spellcheck="false"` on its editors and on the fields it shows,
  whatever the app asks, `setOnDeviceOnly(false)` included.
- **Android:** the checker is whichever spell-checker service the user has
  chosen, which the app can't verify. So by default the EditText's suggestions
  stay off; an app that accepts the user's service calls
  [`setOnDeviceOnly(false)`](#setondeviceonly--isondeviceonly) at launch.

Where checking is off, the menu's two toggles are unchecked and dimmed, and
Check Document Now does nothing.
[`unavailableReason`](#unavailablereason) gives the reason in words an app can
show beside them or in its help.

## Topics

[setOnDeviceOnly](#setondeviceonly--isondeviceonly) · [isOnDeviceOnly](#setondeviceonly--isondeviceonly) · [isAvailable](#isavailable) · [unavailableReason](#unavailablereason) · [addSpellingItems](#addspellingitems) · [refreshChecks](#refreshchecks)

### setOnDeviceOnly / isOnDeviceOnly

```c
static void setOnDeviceOnly(bool on)
static bool isOnDeviceOnly(void)
```

With `true`, the default, spell checking runs only where the platform's checker
is known to stay on the device. With `false`, the app accepts the platform's
checker where it may not be, which today means Android's. It never opens a
browser's checker: the web is always off. Set it at launch,
before any text view is made: a view made earlier takes the new policy the next
time its spelling setting changes.

### isAvailable

```c
static bool isAvailable(void)
```

Whether spell checking can be switched on here: the platform's checker stays on
the device, or the app has accepted it with `setOnDeviceOnly(false)`. Always
false on the web.

### unavailableReason

```c
static u8* unavailableReason(void)
```

Why spell checking is off here, as a sentence an app can show beside the dimmed
menu items or in its help, or `""` when it's available. On the web it says the
browser may send the text to a server to check it, which a page can't see or
prevent.

### addSpellingItems

```c
static UXSpelling* addSpellingItems(UXMenu* menu, UXView* target)
```

Adds the submenu to `menu`, acting on `target` (a `UXTextView` or a
`UXDocView`). With nil, it acts on whichever of them has the keyboard in the
key window; a text block acts as its whole document. Returns the controller.
A menu item never owns its target, so the controller is kept for the life of
the program.

### refreshChecks

```c
void refreshChecks(void)
```

Sets the two toggles' check marks from the view in use. Call it when the app
changes the setting itself, or when the target changes.
