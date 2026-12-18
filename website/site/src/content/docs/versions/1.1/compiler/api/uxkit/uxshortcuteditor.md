---
title: UXShortcutEditor
description: "The keyboard shortcuts editor: a window where the user gives any command the shortcut they want."
slug: versions/1.1/compiler/api/uxkit/uxshortcuteditor
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

`UXShortcutEditor` lets the user change the app's keyboard shortcuts. It's a
window UXKit draws the same way on every platform: the app's menu items, and
the commands it registered without one, each with the shortcut it has now.

```c
#import "UXShortcutEditor.xc"
```

## Overview

```c
UXShortcuts.setAutosave((u8*)"shortcuts", UXKeyValueStore.forDomain((u8*)"myapp"));
UXShortcutEditor.addEditorItem(bar);  // "Keyboard Shortcuts…", in UXKit's place for it
app.setMenuBar(bar);
```

The window has a search field above the list. Typing narrows the list to the
commands whose menu path or shortcut holds the text, as the platform writes the
shortcut (⇧⌘R) or as files do ("Cmd+Shift+R", see
[`UXShortcuts.chordText`](/versions/1.1/compiler/api/uxkit/uxshortcuts/)).

Where the app has registered presets for this platform
(`UXShortcuts.registerPreset`), a pop-up beside the search chooses the active
one, or **No Preset**. The user's own changes still come before the preset's.

To record a shortcut, click a command, or select it with the arrow keys and
press Return. Then:

- **Press the new chord:** it becomes the command's shortcut.
- **Escape:** leaves the shortcut as it was.
- **Backspace (Delete on a Mac):** takes the shortcut away.

While a chord is being recorded no menu takes it
([`UXShortcuts.setRecording`](/versions/1.1/compiler/api/uxkit/uxshortcuts/#setrecording)),
so a chord another menu item already has can be recorded too.

A recorded chord is checked first:

- **A character with no modifier key** is typing, not a shortcut, and isn't
  taken. A function key alone is.
- **A chord the platform or the browser keeps** is refused, and the editor says
  why: "the browser keeps this one", for example. See
  [`UXShortcuts.reserved`](/versions/1.1/compiler/api/uxkit/uxshortcuts/#reserved).
- **A chord something else often wants** is taken with a warning: an input
  method's Control-Space, or Control-Alt with a letter, which is AltGr on many
  keyboards.
- **A chord another command already has** isn't taken yet. The editor names
  that command and offers **Swap** (the other command gets this one's old
  shortcut), **Take It** (the other command is left with none), or **Cancel**.

**Reset** gives the selected command back what the app gives it, and **Reset
All** does so for every command. A command the user changed has a dot beside
its shortcut.

Every change goes through [`UXShortcuts`](/versions/1.1/compiler/api/uxkit/uxshortcuts/), so
it's saved, posted in `UXShortcutsDidChangeNotification`, and reaches the menus
at once, as any other change does.

Each row is a screen-reader item, read as its menu path and shortcut ("Edit ›
Copy, ⌘C").

## Topics

[run](#run) · [runFor](#runfor) · [runWith](#runwith) · [current](#current) · [addEditorItem](#addeditoritem) · [choosePreset](#choosepreset) · [close](#close) · [UXShortcutEditorModel](#uxshortcuteditormodel)

## Opening it

### run

```c
static UXShortcutEditor* run(void)
```

The editor for the app's menu bar (`UXApplication.setMenuBar`), in a window of
its own. If one is open already, it's brought to the front instead.

### runFor

```c
static UXShortcutEditor* runFor(UXWindow* parent)
```

The same, as a sheet on `parent`: attached on Apple's platforms, an owned
window elsewhere.

### runWith

```c
static UXShortcutEditor* runWith(UXMenuBar* mb, UXWindow* parent)
```

The editor for menu bar `mb`, as a sheet on `parent`, or in a window of its own
when `parent` is null.

### current

```c
static UXShortcutEditor* current(void)
```

The editor that's open, or null.

### addEditorItem

```c
static UXMenuItem* addEditorItem(UXMenuBar* mb)
```

Adds "Keyboard Shortcuts…", with the ident `app.keyboardShortcuts`, in UXKit's
place for it:

- **Apple's platforms:** in the application menu, after Settings (or
  Preferences), else before Quit.
- **Elsewhere:** at the end of the Edit menu.

Call it before `UXApplication.setMenuBar`. The item is returned, so an app that
wants it elsewhere can move it.

### choosePreset

```c
void choosePreset(i32 i)
```

Makes the preset pop-up's item `i` the active preset, as picking it does: 0 is
**No Preset**, then the registered presets in the order they were registered
([`UXShortcuts.setActivePresetNamed`](/versions/1.1/compiler/api/uxkit/uxshortcuts/)).

### close

```c
void close(void)
```

Closes the editor, as its Done button does. A chord being recorded is
abandoned.

## UXShortcutEditorModel

The list and what can be done to it, with no window: the editor's view draws
it, and a test can drive it.

- **`build(mb)`:** lists every command of the bar's menus, then the registered
  commands no menu item carries.
- **`filter(q)`:** shows the commands whose path or shortcut holds `q`.
- **`record(row, key, mods)`:** records a chord, and returns one of
  `UX_SCE_SET`, `UX_SCE_WARNED`, `UX_SCE_REFUSED`, `UX_SCE_CONFLICT`,
  `UX_SCE_NEEDSMOD` or `UX_SCE_CANCELLED`, with the reason in `why`.
- **`resolveConflict(swap)` and `cancelConflict()`:** settle a
  `UX_SCE_CONFLICT`.
- **`clear(row)`, `reset(row)` and `resetAll()`:** take a shortcut away, give
  one back, or give them all back.
