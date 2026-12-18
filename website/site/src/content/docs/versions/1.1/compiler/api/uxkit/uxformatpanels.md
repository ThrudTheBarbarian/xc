---
title: UXFormatPanels
description: "A Format menu's Show Fonts and Show Colours: modeless font and colour panels that follow the selection and apply live."
slug: versions/1.1/compiler/api/uxkit/uxformatpanels
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

`UXFormatPanels` gives a Format menu its Show Fonts and Show Colours: a font
panel and a colour panel that stay open while the user works. Each shows the
font or colour of whatever text the user selects, in any text view or document
text block, and a change in the panel applies at once to that selection, the way
[`UXFormatBar`](/versions/1.1/compiler/api/uxkit/uxformatbar/)'s font, size and colour
controls do. The result is in the text's HTML, so it round-trips through
`toHTML` and `fromHTML`.

```c
#import "UXFormatPanels.xc"
```

## Overview

```c
UXFormatPanels.addFormatItems(formatMenu); // Show Fonts (Command-T), Show Colours (Shift-Command-C)
```

**Following the selection.** Every
[`UXTextView`](/versions/1.1/compiler/api/uxkit/uxtextview/) posts
`UXTextSelectionDidChangeNotification` when its selection changes or it takes
the keyboard, naming itself and the range. An open panel takes the editable view
it names as the text it works on, and shows its selection's font or colour. A
read-only view's selection leaves the panel where it was. A
[`UXDocView`](/versions/1.1/compiler/api/uxkit/uxdocview/)'s text blocks are text views, so a
document is followed the same way.

**The panels.** On macOS they're the shared NSFontPanel and NSColorPanel, left
open: the font panel's family, face, size and underline, and the colour panel's
colour, each apply as the user changes them. Elsewhere UXKit draws its own in a
small utility window above the document (`UXWindow.openUtility`): an owned tool
window on Windows, transient for the document window on Linux.

- The font panel has a list of families (a few standard faces, then the
  installed ones where the platform can list them), a size, Bold, Italic and
  Underline, and a preview.
- The colour panel has a row of swatches, a saturation and brightness square, a
  hue strip, and a hex field.

Closing a drawn panel hides it, so Show Fonts or Show Colours brings it back
where the user left it. Showing an open panel brings it to the front. With no
driver, the commands do nothing.

`UXFontPanel.shared()` and `UXColourPanel.shared()` are the two panels, for an
app that wants them directly.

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

Opens the font panel on `tv`'s selection, or brings it to the front if it's
already open. With `tv` null, the panel works on whatever text the user selects
next. It stays open, following the selection. Returns false with no driver.

### showColours

```c
static bool showColours(UXTextView* tv)
```

Opens the colour panel on `tv`'s selection, or brings it to the front: modeless,
like `showFonts`. Its changes apply as the selection's text colour.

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
