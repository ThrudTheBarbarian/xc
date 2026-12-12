---
title: UXFormatBar
description: "A bar of formatting buttons for rich text: bold, italic, underline, strikethrough, lists, a link and the quote level, showing what the selection is."
---

`UXFormatBar` is a row of formatting buttons for a
[`UXTextView`](/compiler/api/uxkit/uxtextview/): bold, italic, underline and
strikethrough; a bulleted and a numbered list; a link; and the block-quote depth
one level out and one level in. Each button acts on the text view's selection
(the paragraphs it touches, for lists and quotes), and each shows what the
selection is: Bold is down while the selection is bold, and it follows the
selection as it moves. The app picks which buttons appear.

```c
#use <UXKit>
```

## Overview

```c
UXFormatBar* bar = new UXFormatBar();
content.addSubview(bar, UXGeom.make(8, 8, bar.preferredWidth(), UX_FMT_HEIGHT));
bar.setTarget(body);                       // a UXTextView
bar.delegate = (UXFormatBarDelegate*)self; // asked for a link's address

// the delegate: show a sheet, then call done with the address (nil takes the link off)
void formatBarWantsLink(UXFormatBar* bar, String* current, callback done void(String* url))
    {
    self.askForAddress(current, done);
    }
```

For a document of text and live parts, [`setDocument`](#setdocument) makes the
bar act on whichever text block the user is in.

UXKit draws the bar, the same on every backend, and it never takes the keyboard:
pressing a button leaves the text view's selection where it was.
Command-B, -I and -U (Control off Apple's platforms) work in the text view itself,
with or without a bar. For a screen reader each button is an element with its
name, and the toggles say whether they are on.

## In a form

The bar is the class `UXFormatBar` in an rsc document or a JSON form. Its
`buttons` attribute names the buttons, in any order: `bold`, `italic`,
`underline`, `strike`, `bullets`, `numbers`, `link`, `quote`, or `all` (the
default). Its outlets are `target`, `document` and `delegate`; in a JSON form an
outlet of a view is written with the view's id:

```json
{ "uxrsc": 1, "forms": [ { "form": "Compose", "owner": "Composer", "width": 600, "height": 400,
  "views": [ { "id": "bar", "class": "UXFormatBar", "buttons": "bold italic underline link quote",
               "top": 0, "left": 0, "width": 220, "height": 26 },
             { "id": "body", "class": "UXTextView", "top": 30, "left": 0, "right": 0, "bottom": 0 } ],
  "outlets": { "bar.target": "body" } } ] }
```

## Topics

[setTarget](#settarget) · [setDocument](#setdocument) · [setButtons](#setbuttons) · [preferredWidth](#preferredwidth) · [perform](#perform) · [isOn](#ison--isenabled) · [isEnabled](#ison--isenabled) · [refresh](#refresh) · [delegate](#delegate)

### setTarget

```c
void setTarget(UXTextView* tv)
```

The text view the buttons act on. The bar follows its selection and its changes
(through the view's `formatObserver`, beside its delegate, which stays the app's).

### setDocument

```c
void setDocument(UXDocView* dv)
```

A document's text blocks: the buttons act on the block the user is in (the last
whose selection moved), the first until then, including blocks made later.

### setButtons

```c
void setButtons(i32 mask)
```

Which buttons appear, as `UX_FMT_*` bits: `UX_FMT_BOLD`, `UX_FMT_ITALIC`,
`UX_FMT_UNDERLINE`, `UX_FMT_STRIKE`, `UX_FMT_BULLETS`, `UX_FMT_NUMBERS`,
`UX_FMT_LINK` and `UX_FMT_QUOTE` (its two buttons, out and in), or
`UX_FMT_ALL`, the default. Related buttons are grouped, with a rule between
groups.

### preferredWidth

```c
i32 preferredWidth(void)
```

The width the shown buttons take. The bar is `UX_FMT_HEIGHT` (26) high.

### perform

```c
void perform(i32 cmd)
```

What a button does, for a menu item that does the same: `UX_FMT_CMD_BOLD`,
`UX_FMT_CMD_ITALIC`, `UX_FMT_CMD_UNDERLINE`, `UX_FMT_CMD_STRIKE`,
`UX_FMT_CMD_BULLETS`, `UX_FMT_CMD_NUMBERS`, `UX_FMT_CMD_LINK`,
`UX_FMT_CMD_QUOTE_LESS` or `UX_FMT_CMD_QUOTE_MORE`. Nothing happens without a
target, or with a read-only one.

### isOn / isEnabled

```c
bool isOn(i32 cmd)
bool isEnabled(i32 cmd)
```

Whether a command's button is down (a toggle that is on), and whether it can be
pressed: the buttons are disabled with no target or a read-only one, Decrease
Quote Level at depth 0 and Increase at the deepest. `false` for a button that is
not shown.

### refresh

```c
void refresh(void)
```

Reads the selection's state again. The bar calls it itself as the selection and
the text change; an app calls it after changing the target's read-only state.

### delegate

```c
weak : UXFormatBarDelegate* delegate
```

Asked for a link's address by the Link button, through its optional method:

```c
void formatBarWantsLink(UXFormatBar* bar, String* current, callback done void(String* url))
```

`current` is the selection's link, or `nil`. Calling `done` with an address sets
it over the selection (or the link the caret is in); `nil` takes the link off;
not calling it leaves the text as it was. Without a delegate the Link button does
nothing.
