---
title: UXChoiceSheet
description: "A few choices offered at a control: the phone's own sheet from below, a menu at the control on the desktops and the web, an alert on GEM; the block runs once with the choice or -1."
---

`UXChoiceSheet` offers a few choices at a control and tells the program which
one was taken. A sheet has an optional title and text, its choices (one may be
marked destructive, one shown ticked) and a Cancel. It isn't modal:
[`showFrom`](#showfrom) returns, and the block runs later on the UI thread,
**exactly once**, with the choice's 0-based index or -1.

```c
#use <UXKit>
```

## Overview

```c
UXChoiceSheet* s = UXChoiceSheet.with((u8*)"Delete this message?", (u8*)"It goes from every device.");
s.addChoice((u8*)"Delete", true);       // destructive
s.addChoice((u8*)"Archive", false);
s.setCancel((u8*)"Keep");
s.showFrom(button, block void(i32 chosen) {
    if (chosen == 0) { /* delete */ }
    if (chosen == 1) { /* archive */ }
    // -1: Cancel, a tap outside, Escape, back, dismiss(), the window closing
});
```

| Backend | The sheet |
|---|---|
| iOS | An action sheet (`UIAlertController`), a popover at the control on an iPad. The destructive choice is in the destructive style; the selected one has a tick. |
| Android | A list at the foot of the screen (an `AlertDialog` with its rows and Cancel), the title and text over it. The destructive choice is in the error red; the selected one has its radio set. |
| macOS, Windows, GTK, web | A menu at the control: the title and text as its first, disabled items over a separator, then the choices, the selected one ticked. Closing it with nothing picked answers -1. A destructive choice looks like the others. The menu answers before `showFrom` returns, except on the web. |
| GEM | An alert, the choices as its buttons and Cancel last. |

A press in the first third of a second after the sheet opens isn't taken, so
the second tap of a double tap that opened it can't choose. Where the platform
closed its own sheet on such a press, the sheet is shown again.

Titles are text: nothing in them is markup or a shortcut mark (an `&` on
Windows, a `_` on GTK). A choice is one line and a title or text at most two,
each cut with an ellipsis after 64 characters, so a contact's long name can't
push the sheet off the screen.

## Topics

### with

```c
static UXChoiceSheet* with(u8* title, u8* text)
```

A sheet with a title and a text; either may be nil or empty.

### addChoice

```c
void addChoice(u8* t, bool isDestructive)
```

Adds a choice. `isDestructive` marks one that deletes or discards something, where the platform has a way to show it.

### setCancel

```c
void setCancel(u8* t)
```

The cancel choice's title; "Cancel" when not set. Desktop menus have no cancel item: closing the menu cancels.

### setSelected

```c
void setSelected(i32 i)
```

One choice shown ticked, for choices among settings; -1 for none.

### showFrom

```c
void showFrom(UXView* a, block b void(i32 chosen))
```

Shows the sheet at the view `a`. The block runs once, with the choice's index or -1. Showing a sheet that is already open answers the first block -1.

### dismiss

```c
void dismiss(void)
```

Takes the question back: the sheet closes and the block runs with -1. Closing the window of the view the sheet belongs to does the same.

### isOpen

```c
bool isOpen(void)
```

Whether the sheet is waiting for an answer.

### pressChoice

```c
void pressChoice(i32 i)
```

Presses choice `i` (-1 for Cancel) as a person would, through the same path a press on the platform's sheet takes. For tests and for a program without a screen, where the sheet waits for it.

### setPressGuard

```c
void setPressGuard(i32 ms)
```

How long after opening a press isn't taken, in milliseconds. 330 unless set; 0 for a test that answers a menu the moment it opens.
