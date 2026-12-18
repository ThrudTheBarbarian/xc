---
title: UXShortcuts
description: "Which keyboard shortcut each command has, in layers: the user's, the app's preset, the code's, the built-in default."
slug: versions/1.1/compiler/api/uxkit/uxshortcuts
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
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
2. **The app's preset** for this platform family: one it registers by name
   and the user or the app picks (`registerPreset`, `setActivePresetNamed`;
   the choice is saved with the user's), or a table given directly
   (`setActivePreset`).
3. **UXKit's own preset** for the family, for UXKit's standard commands (see
   below). `setBuiltinPresets(false)` leaves it out.
4. **The code's own shortcut:** `UXMenuItem.setShortcutMods` and
   `setShortcutElsewhere`, or `registerCommand` for a command with no menu item.
5. **The built-in mapping** off Apple's platforms, for a shortcut given only
   the Mac's way: Command becomes Ctrl, Option becomes Alt, and the Mac's Control
   becomes Shift, else Alt (see [`UXMenuItem`](/versions/1.1/compiler/api/uxkit/uxmenuitem/)).

One resolver answers for building menus, for key presses and for anything that
shows a shortcut, such as `UXFormatBar`'s "Bold (⌘B)", so they always agree. A
change reaches a built menu bar at once, in place where the backend can do it,
otherwise by building the bar again.

### Naming commands

Give every item a stable ident with
[`UXMenuItem.setIdent`](/versions/1.1/compiler/api/uxkit/uxmenuitem/#setident): a dotted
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

### Presets

An app offers named shortcut sets per platform family, for example "Windows
standard" and "Emacs" for `windows`, and the user picks one:

```c
UXShortcutTable* emacs = new UXShortcutTable();
emacs.set((u8*)"edit.find", (u8)'S', (i32)UX_MOD_CTRL);
UXShortcuts.registerPreset((u8*)"Emacs", (u8*)"linux", emacs);
UXShortcuts.setActivePresetNamed((u8*)"Emacs");   // saved; read back by setAutosave
```

A preset's modifier keys are as an event carries them on that family
(`UX_MOD_CTRL` is Control there; on the web, `UX_MOD_CMD` stands for the
browser's command key). A saved choice whose preset is registered only later
is taken when it is.

UXKit's own preset gives its standard commands each family's usual shortcuts:

| Command | Apple | Windows | Linux | Web |
|---|---|---|---|---|
| `edit.find` | ⌘F | Ctrl+F | Ctrl+F | Cmd+F |
| `edit.findNext` | ⌘G | F3 | Ctrl+G | Cmd+G |
| `edit.findPrevious` | ⇧⌘G | Shift+F3 | Ctrl+Shift+G | Cmd+Shift+G |
| `format.showFonts` | ⌘T | Ctrl+D | Ctrl+T | none |
| `format.showColours` | ⇧⌘C | Ctrl+Shift+C | Ctrl+Shift+C | none |
| `edit.spelling.panel` | ⌘: | F7 | F7 | — |
| `edit.spelling.checkNow` | ⌘; | Ctrl+; | Ctrl+; | — |
| `format.bold`, `.italic`, `.underline` | ⌘B, ⌘I, ⌘U | Ctrl+B, I, U | Ctrl+B, I, U | Cmd+B, I, U |

On the web, Cmd is the browser's command key (Ctrl off Apple's systems). The
browser keeps Ctrl/Cmd+T (a new tab) and Ctrl/Cmd+Shift+C (its inspector), so
the format panels have no shortcut there.

### Shortcut sets as JSON

Presets and a user's own set travel as JSON, read and written by
`UXShortcutsJSON` (`#import "UXShortcutsJSON.xc"`; it's a separate file so an
app that never reads one carries no JSON reader):

```json
{
  "version": 1,
  "name": "Windows standard",
  "platform": "windows",
  "shortcuts": {
    "edit.findNext": "F3",
    "view.hideSidebar": "Ctrl+Shift+S",
    "mail.erase": null
  }
}
```

A shortcut is modifiers then the key, joined by `+`: `Cmd`, `Ctrl`, `Alt` (or
`Opt`, `Option`) and `Shift`, then a letter, a mark, `F1`–`F12`, or
`Backspace`, `Del`, `Enter`, `Esc`, `Tab`, `Space`, `Up`, `Down`, `Left`,
`Right`, `Home`, `End`, `PgUp`, `PgDn`. The Mac's glyphs (`⌥⌘U`) are read too.
`null` means no shortcut. `"platform"` is the family it was made for.

```c
UXShortcutsJSON.registerPresetJSON(data);          // a preset, under its own name and platform
String* mine = UXShortcutsJSON.exportJSON(false);  // the user's choices
UXShortcutImport* r = UXShortcutsJSON.importJSON(data);
for (u32 i = 0; i < r.warnings.count(); i++) { /* show r.warnings.get(i) */ }
```

Importing replaces the user's choices. It warns about a set made for another
family, commands this app doesn't have (they're kept, for a later version that
has them) and chords that `reserved` refuses or warns about. A shortcut it
can't read is passed over with a warning, and nothing changes when the text
isn't a shortcut set at all (`ok` false, with `error`).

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

[setAutosave](#setautosave) · [setOverride](#setoverride) · [setOverrideKey](#setoverridekey) · [clearOverride](#clearoverride) · [clearAllOverrides](#clearalloverrides) · [overrideOf](#overrideof) · [setActivePreset](#setactivepreset) · [registerPreset](#registerpreset) · [setActivePresetNamed](#setactivepresetnamed) · [activePresetName](#activepresetname) · [presetNames](#presetnames) · [presetNamed](#presetnamed) · [setBuiltinPresets](#setbuiltinpresets) · [builtinPreset](#builtinpreset) · [chordText](#chordtext) · [parseChord](#parsechord) · [registerCommand](#registercommand) · [resolve](#resolve) · [resolveIdent](#resolveident) · [textOf](#textof) · [reserved](#reserved) · [reservedFor](#reservedfor) · [family](#family) · [appleSide](#appleside) · [unnamed](#unnamed) · [setRecording](#setrecording) · [recording](#recording) · [UXShortcutTable](#uxshortcuttable) · [UXShortcutsJSON](#uxshortcutsjson) · [UXShortcutsDidChangeNotification](#uxshortcutsdidchangenotification)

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

### setOverrideKey

```c
static i32 setOverrideKey(u8* ident, u8 key, i32 mods)
```

The same as [`setOverride`](#setoverride), with the key as a `UXMenuKey` byte:
what `UXMenuKey.fromEvent` makes of a key press, so a recorded chord can be set
as it was pressed.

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
code's; 0 for none. A table given this way has no name, so the choice isn't
saved; `setActivePresetNamed` is.

### registerPreset

```c
static void registerPreset(u8* name, u8* fam, UXShortcutTable* t)
```

A named preset for a platform family (`"apple"`, `"windows"`, `"linux"`,
`"web"`). Registering again under the same name and family replaces it. If the
user's saved choice names it, it becomes active at once.

### setActivePresetNamed

```c
static bool setActivePresetNamed(u8* name)
```

Makes this family's preset of that name the active one, and saves the choice
with the user's shortcuts; 0 for none. False when no preset of that name is
registered for this family.

### activePresetName

```c
static u8* activePresetName(void)
```

The active preset's name, or 0 (none, or one given as a table).

### presetNames

```c
static Array<String>* presetNames(u8* fam)
```

The names of the presets registered for a family (0: this one), in the order
registered.

### presetNamed

```c
static UXShortcutTable* presetNamed(u8* name, u8* fam)
```

A registered preset's shortcuts (`fam` 0: this family), or 0.

### setBuiltinPresets

```c
static void setBuiltinPresets(bool on)
```

UXKit's own preset for its standard commands, on (the default) or off.

### builtinPreset

```c
static UXShortcutTable* builtinPreset(u8* fam)
```

UXKit's own preset for a family (0: this one), as the table above has it.

### registerCommand

```c
static void registerCommand(u8* ident, u16 key, i32 macMods)
```

A command reached by a key but not from a menu: its shortcut as the Mac names
it (`UX_MOD_COMMAND`, …), resolved like an item's.

## Reading

### chordText

```c
static String* chordText(u8 key, i32 mods)
```

A shortcut as a file or a person writes it: `"Cmd+Shift+G"`, `"Ctrl+Alt+U"`,
`"F3"`; 0 for none.

### parseChord

```c
static bool parseChord(u8* s, u8* key, i32* mods)
```

Reads `chordText`'s form back, and the aliases above. False when it isn't a
shortcut.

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

## Recording a shortcut

### setRecording

```c
static void setRecording(bool on)
```

While on, no menu takes a key press as its shortcut: neither the platform's
menus nor UXKit's own. The press goes on to the view with the keyboard instead,
so an editor can record a chord a menu already has.
[`UXShortcutEditor`](/versions/1.1/compiler/api/uxkit/uxshortcuteditor/) turns it on while
it waits for a chord and off again after. Each backend keeps its menus off the
keys in its own way, through the optional driver call `menuSuspendShortcuts`:

- **macOS:** the view with the keyboard takes every key equivalent, before the
  main menu would.
- **Windows:** the accelerator table is left out, and every chord reaches the
  window as a key press: Control-Alt with a letter and the function keys
  included.
- **Linux (GTK):** the windows' menu shortcut controllers stop taking keys.
- **The web:** the page's menus let the keys go on, and the browser's own
  handling of a chord with Control, Alt or Command is prevented where the page
  can prevent it.

A key the system never gives an application (Command-Tab, Alt-Tab, a browser's
Control-W) still never arrives.

### recording

```c
static bool recording(void)
```

Whether a shortcut is being recorded.

## UXShortcutTable

A layer: command ident to shortcut. `set(ident, key, mods)`, with a key of 0
for no shortcut; `find(ident)`; `remove(ident)`; `count()` and `at(i)`.

## UXShortcutsJSON

In `UXShortcutsJSON.xc`:

- `parseJSON(Data*)`: reads a set without changing anything, giving a
  `UXShortcutImport` (`ok`, `error`, `warnings`, `name`, `family`, `table`).
- `registerPresetJSON(Data*)`: registers a preset under its own `"name"` and
  `"platform"`.
- `importJSON(Data*)`: replaces the user's choices, saves and posts the change.
- `exportJSON(bool everything)`: the user's choices, or with `everything` every
  command the app has as it resolves here, which can be the start of a preset.

## UXShortcutsDidChangeNotification

Posted after any change. Its user info holds `"ident"` (empty when many
changed at once, such as a new preset), the old and new shortcut as `"oldKey"`,
`"oldMods"`, `"newKey"` and `"newMods"`, and both as people read them, in
`"oldText"` and `"newText"`.
