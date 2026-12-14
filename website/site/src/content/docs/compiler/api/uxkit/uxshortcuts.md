---
title: UXShortcuts
description: "Which keyboard shortcut each command has, in layers: the user's, the app's preset, the code's, the built-in default."
---

`UXShortcuts` decides which keyboard shortcut each command has. A command is
named by a stable identifier. Its shortcut comes from the first of four layers
that has one, so the user and the app can change any shortcut while the code
keeps its own.

```c
#import "UXShortcuts.xc"
```

## Overview

```c
UXMenuItem* it = view.addItem((u8*)"Hide Sidebar", &self.hideSidebar);
it.setIdent((u8*)"view.hideSidebar")
  .setShortcutMods((u16)'S', (i32)(UX_MOD_CONTROL | UX_MOD_COMMAND));

UXShortcuts.setAutosave((u8*)"shortcuts", UXKeyValueStore.forDomain((u8*)"myapp"));
UXShortcuts.setOverride((u8*)"view.hideSidebar", (u16)'H', (i32)(UX_MOD_CMD | UX_MOD_SHIFT));
```

The layers, first match wins:

1. **The user's choice** (`setOverride`), saved per application and per
   platform family, so a choice made on Windows isn't imposed on a Mac.
2. **The app's preset** for this platform family (`setActivePreset`).
3. **The code's own shortcut:** `UXMenuItem.setShortcutMods` and
   `setShortcutElsewhere`, or `registerCommand` for a command with no menu item.
4. **The built-in mapping** off Apple's platforms, for a shortcut given only
   the Mac's way: Command becomes Ctrl, Option becomes Alt, and the Mac's Control
   becomes Shift, else Alt (see [`UXMenuItem`](/compiler/api/uxkit/uxmenuitem/)).

One resolver answers for building menus, for key presses and for anything that
shows a shortcut, such as `UXFormatBar`'s "Bold (⌘B)", so they always agree. A
change reaches a built menu bar at once, in place where the backend can do it,
otherwise by building the bar again.

### Naming commands

Give every item a stable ident with
[`UXMenuItem.setIdent`](/compiler/api/uxkit/uxmenuitem/#setident): a dotted
name that stays the same when the title is renamed or translated. Without one,
an item is named by its platform role (`"edit.copy"`, `"app.quit"`,
`"window.minimize"`), else its action name, else its menu path (`"View/Zoom/Actual
Size"`). The path breaks on a rename or a translation, so it's noted in
`unnamed()`, and with `UX_DEBUG` set it's reported on the error stream.

The items UXKit makes have fixed idents:
- Find: `edit.find`, `edit.findNext`, `edit.findPrevious`
- Format: `format.showFonts`, `format.showColours`, and the format bar's
  `format.bold`, `format.italic`, `format.underline`
- Spelling: `edit.spelling.panel`, `edit.spelling.checkNow`,
  `edit.spelling.whileTyping`, `edit.spelling.grammar`
- Toolbar: `toolbar.customize`, and `toolbar.more.<item>` for More…'s entries

### Chords an app can't take

Some chords never reach the app, and some are better left alone:

| Family | Chord | Why |
|---|---|---|
| Web | Ctrl or Command with W, T, N, Shift-T, Tab, Shift-Tab; Command-Q | the browser keeps it (refused) |
| Apple | Command-Tab | the system switches applications (refused) |
| Windows, Linux | Alt-Tab, Alt-F4 | the system's (refused) |
| Windows, Linux, Apple | Ctrl-Space | an input method may switch on it (warning) |
| Apple, web | Command-Space | Spotlight or the input source (warning) |
| Linux | Ctrl-Shift-Space | some input methods (warning) |
| Windows, Linux | Ctrl-Alt with a letter or digit | AltGr on many keyboards, which types characters (warning) |

`reserved` says which applies to a chord. `setOverride` returns it, and
`reservedFor` checks the shortcut a command's override or preset gives it.

### Format bar and text view

`UXFormatBar`'s Bold, Italic and Underline tooltips, and a drawn `UXTextView`'s
own Bold, Italic and Underline keys, follow the `format.*` shortcuts. A native
text view (AppKit, Windows) handles its own Command-B, Command-I and Command-U.

## Topics

[setAutosave](#setautosave) · [setOverride](#setoverride) · [clearOverride](#clearoverride) · [clearAllOverrides](#clearalloverrides) · [overrideOf](#overrideof) · [setActivePreset](#setactivepreset) · [registerCommand](#registercommand) · [resolve](#resolve) · [resolveIdent](#resolveident) · [textOf](#textof) · [reserved](#reserved) · [reservedFor](#reservedfor) · [family](#family) · [appleSide](#appleside) · [unnamed](#unnamed) · [UXShortcutTable](#uxshortcuttable) · [UXShortcutsDidChangeNotification](#uxshortcutsdidchangenotification)

## The user's choices

### setAutosave

```c
static void setAutosave(u8* key, UXKeyValueStore* store)
```

Where the user's choices are kept: `store` under `key`, one entry per platform
family. Give the app's own domain (`UXKeyValueStore.forDomain`), as
`UXToolbar` does. The saved choices are read at once.

### setOverride

```c
static i32 setOverride(u8* ident, u16 key, i32 mods)
```

The user's shortcut for a command on this platform family. `key` is a character
or a `UX_KEY_*` key, as `setShortcutMods` takes, or 0 for no shortcut at all.
`mods` are `UX_MOD_*` as this platform's keyboard has them: `UX_MOD_CTRL` is
Control, `UX_MOD_CMD` Command on Apple's. On the web the browser's command key
is kept as Command, so a choice reads right on a Mac and elsewhere. The choice
is saved and the change posted. Returns what [`reserved`](#reserved) says of
the chord; it's set either way.

### clearOverride

```c
static void clearOverride(u8* ident)
```

Back to what the preset or the code gives the command.

### clearAllOverrides

```c
static void clearAllOverrides(void)
```

Every one of the user's choices dropped, and nothing left saved.

### overrideOf

```c
static bool overrideOf(u8* ident, u8* key, i32* mods)
```

Whether the user chose a shortcut for the command, and which: a key of 0 means
no shortcut at all.

## The app's shortcuts

### setActivePreset

```c
static void setActivePreset(UXShortcutTable* t)
```

The app's shortcuts for this platform family, between the user's and the
code's; 0 for none.

### registerCommand

```c
static void registerCommand(u8* ident, u16 key, i32 macMods)
```

A command reached by a key but not from a menu: its shortcut as the Mac names
it (`UX_MOD_COMMAND`, …), resolved like an item's.

## Reading

### resolve

```c
static i32 resolve(u8* ident, u8 macKey, i32 macMods, bool other, u8 otherKey, i32 otherMods, bool apple, u8* outKey)
```

A command's shortcut on Apple's side (`apple`) or the other: its key in
`*outKey` (0 for none) and its modifier keys, as an event carries them, as the
result. The user's and the preset's layers apply to this platform's side; the
code's shortcut (as `UXMenuItem` keeps it) and the built-in mapping otherwise.
`UXMenuItem.shortcutKeyFor` and `shortcutModsFor` use it.

### resolveIdent

```c
static i32 resolveIdent(u8* ident, u8* outKey)
```

A registered command's shortcut here (`registerCommand`).

### textOf

```c
static u8* textOf(u8* ident)
```

A command's shortcut as people read it here, such as "⌘B" or "Ctrl+B"; 0 for
none.

### reserved

```c
static i32 reserved(u8 key, i32 mods, u8* family, u8** why)
```

What a platform family does with a chord: `UX_SC_FREE`, `UX_SC_WARN` (the app
may take it, but something else often wants it) or `UX_SC_REFUSE` (the
platform or the browser keeps it). The reason goes in `*why`.

### reservedFor

```c
static i32 reservedFor(u8* ident, u8** why)
```

What `reserved` says of the shortcut a command's override or preset gives it
here; `UX_SC_FREE` when neither does.

### family

```c
static u8* family(void)
```

`"apple"`, `"windows"`, `"linux"` or `"web"`: what the user's choices are saved
for, and what the reserved chords are checked against. The web is its own
family on every system.

### appleSide

```c
static bool appleSide(void)
```

Whether shortcuts here are read the Mac's way, with Command as the command key:
on Apple's platforms, and in a browser on a Mac.

### unnamed

```c
static Array<String>* unnamed(void)
```

The menu paths that stood in for a missing ident so far.

## UXShortcutTable

A layer: command ident to shortcut. `set(ident, key, mods)`, with a key of 0
for no shortcut; `find(ident)`; `remove(ident)`; `count()` and `at(i)`.

## UXShortcutsDidChangeNotification

Posted after any change. Its user info holds `"ident"` (empty when many
changed at once, such as a new preset), the old and new shortcut as `"oldKey"`,
`"oldMods"`, `"newKey"` and `"newMods"`, and both as people read them, in
`"oldText"` and `"newText"`.
