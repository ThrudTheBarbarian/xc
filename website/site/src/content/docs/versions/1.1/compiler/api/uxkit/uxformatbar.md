---
title: UXFormatBar
description: "A bar of formatting controls for rich text: headings, font, size, bold to strikethrough, colour and highlight, alignment, lists, indents, a link and the quote level, showing what the selection is."
slug: versions/1.1/compiler/api/uxkit/uxformatbar
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

`UXFormatBar` is a row of formatting controls for a
[`UXTextView`](/versions/1.1/compiler/api/uxkit/uxtextview/):

- a heading pop-up: body text, or heading 1 to 3;
- a font pop-up and a size pop-up;
- bold, italic, underline and strikethrough;
- a text colour and a highlight, each a pop-up of swatches;
- the paragraph's alignment: left, centre, right or justified;
- a bulleted and a numbered list;
- the paragraph's indent, one step out and one step in;
- a link;
- the block-quote depth, one level out and one level in.

Each control acts on the text view's selection. Headings, alignment, indents,
lists and quotes act on the paragraphs the selection touches. Each control
shows what the selection is: Bold is down while the selection is bold, the font
pop-up shows its family, and so on, and the controls follow the selection as it
moves. The app picks which controls appear, and may give the font pop-up its own
list of faces.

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

UXKit draws the bar's buttons, the same on every backend, and they never take
the keyboard: pressing one leaves the text view's selection where it was. The button under
the pointer is lit. An [inline `UXToolbar`](/versions/1.1/compiler/api/uxkit/uxtoolbar/#setinline)
has the same look, so the two can sit side by side. The
pop-ups are the platform's own (a
[`UXPopUpButton`](/versions/1.1/compiler/api/uxkit/uxpopupbutton/) each). A choice from one
gives the keyboard back to the text view. Command-B, -I and -U (Control off
Apple's platforms) work in the text view itself, with or without a bar. For a
screen reader each button is an element with its name, the toggles say whether
they are on, and each pop-up is named.

Every attribute the bar sets is one the text view shows natively on each
backend and reads back as the user types. Each is written by
[`htmlText`](/versions/1.1/compiler/api/uxkit/uxtextview/#htmltext--sethtmltext) and read
back by `setHTMLText`.

## In a form

The bar is the class `UXFormatBar` in an rsc document or a JSON form. Its
`buttons` attribute names the controls, in any order: `heading`, `font`,
`size`, `bold`, `italic`, `underline`, `strike`, `color` (or `colour`),
`highlight`, `align`, `bullets`, `numbers`, `indent`, `link`, `quote`, `basic`
(bold to quote) or `all` (the default). Its outlets are `target`, `document` and
`delegate`. In a JSON form, an outlet of a view is written with the view's id:

```json
{ "uxrsc": 1, "forms": [ { "form": "Compose", "owner": "Composer", "width": 600, "height": 400,
  "views": [ { "id": "bar", "class": "UXFormatBar", "buttons": "heading font size bold italic underline color link",
               "top": 0, "left": 0, "width": 560, "height": 26 },
             { "id": "body", "class": "UXTextView", "top": 30, "left": 0, "right": 0, "bottom": 0 } ],
  "outlets": { "bar.target": "body" } } ] }
```

## Topics

[setTarget](#settarget) · [setDocument](#setdocument) · [tooltips](#tooltips) · [setButtons](#setbuttons) · [setFontFamilies](#setfontfamilies--fontfamilies) · [preferredWidth](#preferredwidth) · [perform](#perform) · [chooseHeading](#chooseheading--choosefont--choosesize--choosecolor--choosehighlight) · [popupFor](#popupfor) · [isOn](#ison--isenabled) · [isEnabled](#ison--isenabled) · [refresh](#refresh) · [delegate](#delegate)

### Tooltips

Every button has a tooltip: its name, with its shortcut where the text view
gives it one, written as the platform writes shortcuts: "Bold (⌘B)",
"Italic (⌘I)" and "Underline (⌘U)" on Apple's platforms, "Bold (Ctrl+B)" and
so on elsewhere. Each pop-up (heading, font, size, colours) has its name as its
own control's tooltip. Nothing to set: see
[`UXView.setToolTip`](/versions/1.1/compiler/api/uxkit/uxview/#settooltip--tooltip) for how
each platform shows them.

### setTarget

```c
void setTarget(UXTextView* tv)
```

The text view the controls act on. The bar follows its selection and its changes
(through the view's `formatObserver`, beside its delegate, which stays the app's).

### setDocument

```c
void setDocument(UXDocView* dv)
```

A document's text blocks: the controls act on the block the user is in (the last
whose selection moved), the first until then, including blocks made later.

### setButtons

```c
void setButtons(i32 mask)
```

Which controls appear, as `UX_FMT_*` bits:

- the pop-ups `UX_FMT_HEADING`, `UX_FMT_FONT`, `UX_FMT_SIZE`, `UX_FMT_COLOR`
  and `UX_FMT_HIGHLIGHT`;
- the buttons `UX_FMT_BOLD`, `UX_FMT_ITALIC`, `UX_FMT_UNDERLINE`,
  `UX_FMT_STRIKE`, `UX_FMT_BULLETS`, `UX_FMT_NUMBERS` and `UX_FMT_LINK`;
- the button groups `UX_FMT_ALIGN` (its four buttons), `UX_FMT_INDENT` (out and
  in) and `UX_FMT_QUOTE` (out and in).

`UX_FMT_BASIC` is bold to quote, and `UX_FMT_ALL` (the default) is every control.
Related controls are grouped, with a rule between the groups.

### setFontFamilies / fontFamilies

```c
void setFontFamilies(Array<String>* names)
Array<String>* fontFamilies(void)
```

The font pop-up's families, in order. "Default" (the text view's own font)
always comes first. With `nil`, the default, the pop-up offers a few standard
faces (Helvetica, Arial, Georgia, Times New Roman, Courier New, Verdana) and then
the families the platform has installed, where the backend can list them
(AppKit, iOS and GTK). A selection in a family that is not on the list adds that
family, so the pop-up can show it.

### preferredWidth

```c
i32 preferredWidth(void)
```

The width the shown controls take. The bar is `UX_FMT_HEIGHT` (26) high.

### perform

```c
void perform(i32 cmd)
```

What a button does, for a menu item that does the same:

- `UX_FMT_CMD_BOLD`, `UX_FMT_CMD_ITALIC`, `UX_FMT_CMD_UNDERLINE`,
  `UX_FMT_CMD_STRIKE`;
- `UX_FMT_CMD_ALIGN_LEFT`, `UX_FMT_CMD_ALIGN_CENTER`, `UX_FMT_CMD_ALIGN_RIGHT`,
  `UX_FMT_CMD_ALIGN_JUSTIFY`;
- `UX_FMT_CMD_BULLETS`, `UX_FMT_CMD_NUMBERS`;
- `UX_FMT_CMD_INDENT_LESS`, `UX_FMT_CMD_INDENT_MORE`;
- `UX_FMT_CMD_LINK`;
- `UX_FMT_CMD_QUOTE_LESS`, `UX_FMT_CMD_QUOTE_MORE`.

Nothing happens without a target, or with a read-only one.

### chooseHeading / chooseFont / chooseSize / chooseColor / chooseHighlight

```c
void chooseHeading(i32 level)
void chooseFont(String* family)
void chooseSize(i32 size)
void chooseColor(i32 rgb)
void chooseHighlight(i32 rgb)
```

What a choice from a pop-up does, for a menu item that does the same:

- a heading level for the paragraphs the selection touches: 1 to 3, or 0 for
  body text;
- a font family over the selection, `nil` for the text view's own;
- a size, 0 for the default;
- a text colour, `0xRRGGBB` or -1 for the view's ink;
- a highlight, `0xRRGGBB` or -1 for none.

The colour pop-up's swatches are Automatic, black, grey, red, orange, green,
blue and purple. The highlight pop-up's are none, yellow, green, blue, pink,
orange and grey. A colour on the selection that no swatch has is added as an
item of its own (`#RRGGBB`).

### popupFor

```c
UXPopUpButton* popupFor(i32 cmd)
```

The pop-up for `UX_FMT_CMD_HEADING`, `UX_FMT_CMD_FONT`, `UX_FMT_CMD_SIZE`,
`UX_FMT_CMD_COLOR` or `UX_FMT_CMD_HIGHLIGHT`; `nil` when it is not shown. Its
selected item is the selection's value, and its tags are the values:

- the heading level;
- the size;
- the colour;
- for the font pop-up, the family's place in [`fontFamilies`](#setfontfamilies--fontfamilies),
  counted from 1, with 0 for Default.

### isOn / isEnabled

```c
bool isOn(i32 cmd)
bool isEnabled(i32 cmd)
```

Whether a command's button is down (a toggle that is on, or the selection's
alignment), and whether it can be pressed.

All the controls are disabled with no target or a read-only one. Decrease
Indent is disabled with no indent, and Increase at the deepest; the quote
buttons work the same way. Each is `false` for a button that is not shown.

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
