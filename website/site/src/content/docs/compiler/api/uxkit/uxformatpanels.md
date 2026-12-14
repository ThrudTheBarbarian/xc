---
title: UXFormatPanels
description: "A Format menu's Show Fonts and Show Colours: the platform's own font and colour pickers, applied to the focused text's selection."
---

`UXFormatPanels` gives a Format menu its Show Fonts and Show Colours. Each opens
the platform's own picker on the selection of the text view that has the
keyboard, and applies the choice the way
[`UXFormatBar`](/compiler/api/uxkit/uxformatbar/)'s font, size and colour
controls do. The result is in the text's HTML, so it round-trips through
`toHTML` and `fromHTML`.

```c
#import "UXFormatPanels.xc"
```

## Overview

```c
UXFormatPanels.addFormatItems(formatMenu); // Show Fonts (Command-T), Show Colours (Shift-Command-C)
```

The pickers are the driver's `pickFont` and `pickColor`: NSFontPanel and
NSColorPanel on macOS, ChooseFont and ChooseColor on Windows, GTK's font and
colour dialogs, the web's colour input, and iOS's font and colour pickers.
Android has none, so there the commands do nothing.

A picker opens on the selection's current font or colour. It's modal where the
platform's is: the user picks, then chooses Select or Cancel, and the choice is
applied once when it closes. It doesn't follow the selection while open.

A [`UXDocView`](/compiler/api/uxkit/uxdocview/)'s text blocks are
[`UXTextView`](/compiler/api/uxkit/uxtextview/)s and take the keyboard, so a
document's selection is reached the same way. With no editable text view
focused, a read-only one, or a cancelled picker, nothing changes.

## Topics

[addFormatItems](#addformatitems) · [showFonts](#showfonts) · [showColours](#showcolours) · [focusedText](#focusedtext) · [applyFont](#applyfont) · [applyColour](#applycolour) · [fontSeed](#fontseed) · [colourSeed](#colourseed)

### addFormatItems

```c
static void addFormatItems(UXMenu* menu)
```

Adds Show Fonts (Command-T, Ctrl+T elsewhere) and Show Colours
(Shift-Command-C, Ctrl+Shift+C elsewhere) to `menu`. They act on the text view
focused when they're chosen. Their actions are static, so nothing has to be
kept alive for them.

### showFonts

```c
static bool showFonts(UXTextView* tv)
```

Opens the platform's font picker on `tv`'s selection and applies the chosen
family, size, bold and italic. Returns true when a font was chosen; false when
it was cancelled, the platform has no picker, or `tv` is null or read-only.

### showColours

```c
static bool showColours(UXTextView* tv)
```

Opens the platform's colour picker on `tv`'s selection and applies the chosen
colour as its text colour. Returns true when a colour was chosen.

### focusedText

```c
static UXTextView* focusedText(void)
```

The key window's first responder when it is an editable `UXTextView`, else null.

### applyFont

```c
static void applyFont(UXTextView* tv, u8* family, i32 size, bool bold, bool italic)
```

A font over `tv`'s selection, as the font picker applies it. An empty
`family` or a `size` of 0 leaves that part as it is; bold and italic change
only where they differ from the selection.

### applyColour

```c
static void applyColour(UXTextView* tv, i32 rgb)
```

A text colour, `0xRRGGBB`, over `tv`'s selection.

### fontSeed

```c
static UXTextStyle* fontSeed(UXTextView* tv)
```

What the font picker opens on: the selection's style. Its `font` is null for
the view's own family.

### colourSeed

```c
static i32 colourSeed(UXTextView* tv)
```

What the colour picker opens on: the selection's text colour, or black for the
view's own ink.
