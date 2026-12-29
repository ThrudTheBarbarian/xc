---
title: UXSpelling
description: "An Edit menu's Spelling and Grammar submenu, for a UXTextView or a UXDocView."
---

`UXSpelling` adds the standard Spelling and Grammar submenu to an Edit menu. It
acts on a [`UXTextView`](/compiler/api/uxkit/uxtextview/) or a
[`UXDocView`](/compiler/api/uxkit/uxdocview/), or on whichever of them has the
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
[`setSpellChecking`](/compiler/api/uxkit/uxtextview/#setspellchecking--setgrammarchecking)
and `setGrammarChecking` on and off for the view in use, and show its setting.

## On the device only

Spell checking reads the text being written, so where that text goes matters.
By default, UXKit switches checking on only where the platform's checker is
known to run on the device: macOS, Windows and iOS.

- **The web: the browser's checker is always off.** It may be a cloud service
  the user turned on, such as Chrome's Enhanced spell check or Edge's Editor,
  which send the text to a server. A page can't tell whether that's on, or stop
  it; its only control is to turn spell checking off. So UXKit writes
  `spellcheck="false"` on its editors and on the fields it shows, whatever the
  app asks, `setOnDeviceOnly(false)` included. The web also has an on-device
  checker of its own: call [`setWebDictionary`](#setwebdictionary) with a word
  list; Foundation's `Bundle` fetches and caches it, the worker checks against it, and the
  misspelled words are underlined on the page, with no text sent anywhere. It
  becomes available once the dictionary has loaded. Right-clicking a marked word
  opens UXKit's spelling menu there: its suggestions (picking one replaces the
  word, undoable), then Ignore Spelling and Learn Spelling; elsewhere the
  browser's own menu opens. Ignored and learned words are kept for the
  language in the page's IndexedDB store, so they survive a reload.
- **Android:** the checker is whichever spell-checker service the user has
  chosen, which the app can't verify. So by default the EditText's suggestions
  stay off; an app that accepts the user's service calls
  [`setOnDeviceOnly(false)`](#setondeviceonly--isondeviceonly) at launch.

Where checking is off, the menu's two toggles are unchecked and dimmed, and
Check Document Now does nothing.
[`unavailableReason`](#unavailablereason) gives the reason in words an app can
show beside them or in its help.

## Topics

[setOnDeviceOnly](#setondeviceonly--isondeviceonly) · [isOnDeviceOnly](#setondeviceonly--isondeviceonly) · [isAvailable](#isavailable) · [unavailableReason](#unavailablereason) · [addSpellingItems](#addspellingitems) · [refreshChecks](#refreshchecks) · [setWebDictionary](#setwebdictionary) · [webDictionaryReady](#webdictionaryready) · [ignoreWord / learnWord](#ignoreword--learnword) · [suggestions](#suggestions)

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
the device, the app has accepted it with `setOnDeviceOnly(false)`, or on the web
a local dictionary is loaded. On the web, without `setOnDeviceOnly(false)` it is
false until that dictionary is ready.

### unavailableReason

```c
static u8* unavailableReason(void)
```

Why spell checking is off here, as a sentence an app can show beside the dimmed
menu items or in its help, or `""` when it's available. On the web it says the
browser may send the text to a server to check it, which a page can't see or
prevent; once a web dictionary is configured it says whether it is loading or
failed instead.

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

### setWebDictionary

```c
static void setWebDictionary(u8* lang, u8* url, u8* version)
```

The web's on-device dictionary: ask for `lang`'s word list at `url`
(UTF-8, one word per line or whitespace separated, `#` comments). Foundation's
`Bundle.dataForResourceWithSourceUrl` fetches it, or takes the cached copy when
`version` matches (cached in IndexedDB on the web); the worker checks against
it and the page underlines the misspelled
words. Only the dictionary URL is fetched: no text is sent anywhere. The
`UXSpellAvailabilityDidChange` notification is posted once it is ready (or
failed), and the menu's toggles follow it. Where the backend has no such
checker this does nothing.

### webDictionaryReady

```c
static bool webDictionaryReady(void)
```

Whether the web dictionary has loaded and the local checker is available.

### ignoreWord / learnWord

```c
static void ignoreWord(u8* word)
static void learnWord(u8* word)
```

Words the local checker leaves alone: ignored, or learned. On the web the list
is kept for the dictionary's language in the page's IndexedDB store (the same
store as the dictionary), so it survives a reload, and words added before the
dictionary has loaded are remembered too.

### suggestions

```c
static Array<String>* suggestions(u8* word, i32 max)
```

Up to `max` dictionary words within edit distance 2 of `word`, nearest first.
