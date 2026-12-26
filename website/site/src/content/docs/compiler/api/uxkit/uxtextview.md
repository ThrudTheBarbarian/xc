---
title: UXTextView
description: "An editable, multi-line rich-text view: the content is a Foundation AttributedString, edited in the platform's own text view."
---

`UXTextView` is an editable, multi-line view of styled text. Its content is a
Foundation [`AttributedString`](/compiler/api/attributedstring/), styled with
the attributes [`UXTextStyle`](/compiler/api/uxkit/uxtextstyle/) names: bold,
italic, underline, strikethrough, monospace, a font family, colour, highlight,
size and links, and for a whole paragraph its alignment, heading level, indent,
quote level and list.

```c
#import "UXTextView.xc"
```

The view is the platform's own text view where there is one, so typing, the
caret, selection by mouse and keyboard, the clipboard, undo, scrolling, input
methods and emoji behave as they do in the platform's other applications.
Cut, copy, paste, select all, undo and redo work from the keyboard while the
view has the focus, whatever menus the application has. Where the view keeps
the undo itself, a run of typing is one step. The content is read back after each edit,
so [`attributedText`](#attributedtext) is always current.

| Backend | View |
|---|---|
| macOS | `NSTextView` |
| Web | A `contenteditable` element over the view. Pasted text comes in unstyled, and undo is kept by the view. |
| GTK | `GtkTextView`. Undo is kept by the view, because GTK's own does not record styles. |
| Windows | A RichEdit control. Undo is kept by the view. |
| iOS | `UITextView`. Undo is kept by the view; the system's undo keys and gestures reach it. |
| Android | An `EditText` whose styles are spans. Undo is kept by the view. |
| GEM | Drawn by the view, which also does the editing: typing, Return, Backspace and Delete, the arrow keys, Home and End (with Shift to select), a click and a drag, the wheel, the clipboard and undo. Typed characters are ASCII. |

Offsets and lengths are UTF-8 bytes, as in Foundation's strings. An emoji is
four bytes.

## Overview

```c
UXTextView* tv = new UXTextView();
content.addSubview(tv, UXGeom.make(10, 40, 440, 250));
tv.setText(String.withCString("Dispatch from the front"));

// A Bold button: bold over the selection, or off if all of it is bold already.
void boldPressed(UXControl* c)
    {
    tv.toggleBold();
    }

// The content as runs, for the application's own format.
AttributedString* as = tv.attributedText();
for (u32 k = 0; k < as.runCount(); k = k + 1)
    {
    Range* r = as.runRange(k);
    UXTextStyle* st = UXTextStyle.of(as.runAttributes(k));
    // r.loc, r.len, st.bold, st.italic, ...
    }
```

**Finding text.** `UXTextView` answers [`UXFindable`](/compiler/api/uxkit/uxfindable/):
`find`, `findNext`, `findPrevious`, `currentMatch`, `matchCount` and `clearFind`.
The matches are highlighted in the native view where the backend can (AppKit,
GTK, the web) and drawn where the view draws itself; the current one is
selected and scrolled to. `setFindWholeWord(true)` keeps only whole words. New
content clears a find.

## Topics

[indexAtPoint](#indexatpoint--caretrectat) · [caretRectAt](#indexatpoint--caretrectat) · [setAttributedText](#setattributedtext) · [setText](#settext) · [attributedText](#attributedtext) · [text](#text) · [htmlText](#htmltext--sethtmltext) · [setHTMLText](#htmltext--sethtmltext) · [length](#length) · [selectedRange](#selectedrange) · [setSelectedRange](#setselectedrange) · [focus](#focus) · [setAcceptsTab](#setacceptstab--acceptstab) · [acceptsTab](#setacceptstab--acceptstab) · [insertText](#inserttext) · [toggleBold](#togglebold--toggleitalic--toggleunderline--togglestrikethrough) · [toggleItalic](#togglebold--toggleitalic--toggleunderline--togglestrikethrough) · [toggleUnderline](#togglebold--toggleitalic--toggleunderline--togglestrikethrough) · [toggleStrikethrough](#togglebold--toggleitalic--toggleunderline--togglestrikethrough) · [setLink](#setlink) · [linkAt](#linkat--selectionlink--linkrange) · [selectionLink](#linkat--selectionlink--linkrange) · [linkRange](#linkat--selectionlink--linkrange) · [quoteLevel](#quotelevel--setquotelevel) · [setQuoteLevel](#quotelevel--setquotelevel) · [increaseQuoteLevel](#increasequotelevel--decreasequotelevel) · [decreaseQuoteLevel](#increasequotelevel--decreasequotelevel) · [listKind](#listkind) · [toggleList](#togglelist) · [setColor](#setcolor) · [setHighlight](#sethighlight) · [setFontFamily](#setfontfamily) · [setFontSize](#setfontsize) · [setAlignment](#setalignment) · [alignmentOfSelection](#setalignment) · [headingLevel](#headinglevel--setheading) · [setHeading](#headinglevel--setheading) · [indentLevel](#indentlevel--setindentlevel--indent--outdent) · [setIndentLevel](#indentlevel--setindentlevel--indent--outdent) · [indent](#indentlevel--setindentlevel--indent--outdent) · [outdent](#indentlevel--setindentlevel--indent--outdent) · [selectionStyle](#selectionstyle) · [setBackgroundColor](#setbackgroundcolor--setink--setcaretcolor--setselectioncolor) · [setInk](#setbackgroundcolor--setink--setcaretcolor--setselectioncolor) · [setCaretColor](#setbackgroundcolor--setink--setcaretcolor--setselectioncolor) · [setSelectionColor](#setbackgroundcolor--setink--setcaretcolor--setselectioncolor) · [setDefaultFontSize](#setdefaultfontsize) · [setMonospace](#setmonospace) · [setSpellChecking](#setspellchecking--setgrammarchecking) · [setGrammarChecking](#setspellchecking--setgrammarchecking) · [checkSpellingNow](#checkspellingnow) · [showSpellingPanel](#showspellingpanel--selectnextmisspelling) · [selectNextMisspelling](#showspellingpanel--selectnextmisspelling) · [setPlaceholder](#setplaceholder) · [showsPlaceholder](#showsplaceholder) · [wordCount](#wordcount--charactercount) · [characterCount](#wordcount--charactercount) · [setCountLabel](#setcountlabel) · [undo](#undo--redo) · [redo](#undo--redo) · [canUndo](#canundo--canredo) · [canRedo](#canundo--canredo) · [delegate](#delegate)

### indexAtPoint / caretRectAt

```c
i32  indexAtPoint(i32 x, i32 y)
void caretRectAt(i32 i, i32* x, i32* y, i32* h)
```

`indexAtPoint` is where a caret would go for point (x, y) of the view, in its
own coordinates: the byte offset nearest the point, which a drop uses as its
insertion point. `caretRectAt` gives back where a caret at byte offset `i` is
drawn: its top-left in `x`, `y` and its height in `h`. A native text view asks
the platform (AppKit, Windows, GTK and the web). Where the platform cannot say
(iOS, Android), `indexAtPoint` gives the start of the text for a point in its
top half and the end otherwise.

### setAttributedText

```c
void setAttributedText(AttributedString* as)
```

Replaces the whole content with a copy of `as` and puts the caret at the start.
This is not an edit, so it cannot be undone.

### setText

```c
void setText(String* text)
```

Replaces the whole content with unstyled text.

### attributedText

```c
AttributedString* attributedText(void)
```

A copy of the content as it is now.

### text

```c
String* text(void)
```

The content's text, without its styles.

### htmlText / setHTMLText

```c
String* htmlText(void)
void    setHTMLText(u8* html)
```

The content as HTML, and HTML as the content, through
[`UXHTMLText`](/compiler/api/uxkit/uxhtmltext/). A mail client writes a
message's text/html part with `htmlText`, and shows the message it replies to
with `setHTMLText`. Text at the view's own size and ink is written without a size
or a colour, so the reader's defaults show it.

### length

```c
i32 length(void)
```

The content's length in bytes.

### selectedRange

```c
Range* selectedRange(void)
```

The selection. An empty one is the caret.

### setSelectedRange

```c
void setSelectedRange(Range* r)
```

Selects `r`, clipped to the content, and scrolls it into view.

### UXTextSelectionDidChangeNotification

Posted on `NotificationCenter.shared()` whenever a text view's selection changes
or it takes the keyboard. The notification's object is the text view; its info
holds `"location"` and `"length"` (UTF-8 bytes). Anything that follows the
user's selection across views, such as the
[font and colour panels](/compiler/api/uxkit/uxformatpanels/), listens for it.

### focus

```c
void focus(void)
```

Puts the keyboard focus in the view.

### setAcceptsTab / acceptsTab

```c
void setAcceptsTab(bool on)
bool acceptsTab(void)
```

What Tab does in the view. By default it types a tab, as in a letter, and
Control-Tab moves the keyboard on to the next view (Shift-Control-Tab back to
the one before). Shift-Tab always moves the keyboard back.

`setAcceptsTab(false)` makes the view work like a form's text area: Tab moves
the keyboard on too, and types nothing. A view that isn't editable never takes a
tab: `acceptsTab` is false while `setEditable(false)` holds.

The view is a stop in the window's Tab order like any field
([`UXWindow.moveFocus`](/compiler/api/uxkit/uxwindow/#movefocus)). When Tab
brings the keyboard to it, its native view takes the keys. This works the same
with the native view on every backend:

- **AppKit:** the text view's Tab and Shift-Tab.
- **Win32:** the RichEdit's Tab key.
- **GTK:** the text view's key handler.
- **Web:** the page's editor.
- **iOS and Android:** a hardware keyboard's Tab.

A document's text blocks ([`UXDocView`](/compiler/api/uxkit/uxdocview/)) are not
stops of their own: the document takes the keyboard into its blocks, and its
blocks' Tab keys are as before.

### hasPlatformFocus

```c
i32 hasPlatformFocus(void)
```

1 when the native view has the platform's keyboard focus, 0 when it does not,
and -1 when that cannot be told: the view has no native view yet, or the backend
cannot say.

### insertText

```c
void insertText(String* text)
```

Replaces the selection with `text`, in the style typing has there, and puts the
caret after it. This is an edit, so it can be undone.

### toggleBold / toggleItalic / toggleUnderline / toggleStrikethrough

```c
void toggleBold(void)
void toggleItalic(void)
void toggleUnderline(void)
void toggleStrikethrough(void)
```

Turns the style on over the selection, or off if all of the selection has it.
With an empty selection, changes the style of what is typed next.
Command-B, -I and -U (Control-B, -I and -U off Apple's platforms) do the first
three in the view itself, on every backend.

### setLink

```c
void setLink(String* url)
```

Makes the selection a link to `url`; `nil` takes the link off. With nothing
selected, the link around the caret takes the new address (or comes off); with
no link there, `url` is inserted at the caret as its own text, linked. A link
shows underlined in the link colour unless it has a colour of its own, and is
written to HTML as `<a href>`. The address is the view's: it stays with the text
when the user edits around it in the native view.

### linkAt / selectionLink / linkRange

```c
String* linkAt(i32 i)
String* selectionLink(void)
Range* linkRange(i32 i)
```

The address of the link at byte `i`; at the selection (with an empty
selection, the link the caret is in or just after); and the bytes the link at
`i` covers. `nil` where there is none.

### quoteLevel / setQuoteLevel

```c
i32 quoteLevel(void)
void setQuoteLevel(i32 depth)
```

The block-quote depth of the selection's first paragraph, and the depth of every
paragraph the selection touches, `0` (not quoted) to `UX_QUOTE_MAX` (7). A
native view shows each level as an indent (a view UXKit draws itself, as on
GEM, shows quoted text in a quote colour); HTML nests that many
`<blockquote type="cite">`s, as mail does.

### increaseQuoteLevel / decreaseQuoteLevel

```c
void increaseQuoteLevel(void)
void decreaseQuoteLevel(void)
```

One level deeper, or one back out: a mail client's Quote Level commands.

### listKind

```c
i32 listKind(void)
```

`UX_LIST_BULLET` or `UX_LIST_NUMBER` when the selection's first paragraph is a
list item, else `UX_LIST_NONE`.

### toggleList

```c
void toggleList(i32 kind)
```

Makes every paragraph the selection touches an item of a bulleted
(`UX_LIST_BULLET`) or numbered (`UX_LIST_NUMBER`) list; if all of them already
are, they stop being items. One undoable edit.

An item's marker (`•` and a space, or the number, a full stop and a space) is
the first text of its paragraph, so it shows the same on every backend and is
selected and copied with the text; an item's later lines hang past it. The view
keeps the markers right as the user types: Return in an item starts the next
item, Return in an empty item ends the list there, deleting a marker makes its
paragraph plain again, and numbered items count up from 1 in each run of them.
HTML has the items as `<ul>` and `<ol>` with `<li>`s, the markers left to the
list, and reading HTML puts them back.

### setColor

```c
void setColor(i32 rgb)
```

Colours the selection `0xRRGGBB`. `-1` returns it to the view's ink.

### setHighlight

```c
void setHighlight(i32 rgb)
```

Highlights the selection: `0xRRGGBB` behind its text. `-1` takes the highlight
off. HTML writes it as `background-color`.

### setFontFamily

```c
void setFontFamily(String* family)
```

Sets the selection in a font family, by name. `nil` returns it to the view's
font. A family the platform does not have shows in its fallback, and the name is
kept: it is read back and written to HTML as `font-family`.

### setFontSize

```c
void setFontSize(i32 size)
```

Sets the selection's point size. `0` returns it to the default.

### setAlignment

```c
void setAlignment(i32 align)
```

Aligns every paragraph the selection touches: `UX_ALIGN_LEFT`,
`UX_ALIGN_CENTER`, `UX_ALIGN_RIGHT` or `UX_ALIGN_JUSTIFY`.
`alignmentOfSelection()` is the alignment of the selection's first paragraph.

### headingLevel / setHeading

```c
i32 headingLevel(void)
void setHeading(i32 level)
```

The heading level of the selection's first paragraph, and the level of every
paragraph the selection touches: 1 to `UX_HEADING_MAX` (3), or 0 for body text.
A heading shows bold and larger: about 1.8, 1.4 and 1.15 times the body size
for levels 1, 2 and 3, unless its text has a size of its own. HTML writes a
heading as `<h1>` to `<h3>`. Reading HTML takes `<h1>` to `<h3>` as headings,
and `<h4>` to `<h6>` as bold body text.

### indentLevel / setIndentLevel / indent / outdent

```c
i32 indentLevel(void)
void setIndentLevel(i32 steps)
void indent(void)
void outdent(void)
```

The indent of the selection's first paragraph, in steps, and the indent of every
paragraph the selection touches, from 0 to `UX_INDENT_MAX` (7); one step in, or
one step out. An indent is apart from the quote level: the paragraph moves in by
the same distance a quote level moves it, with no quote, and HTML writes it as
`margin-left` (40 pixels a step), not a `<blockquote>`.

### selectionStyle

```c
UXTextStyle* selectionStyle(void)
```

The style of the selection's first byte, or of what is typed next when the
selection is empty: bold, italic, underline, `strike`, the `font`, colour,
`background` and size, and the paragraph's `alignment`, `heading`, `indent`,
`quote` and `list`. A toolbar reads it to show which
styles are on; [`UXFormatBar`](/compiler/api/uxkit/uxformatbar/) is one.

### setBackgroundColor / setInk / setCaretColor / setSelectionColor

```c
void setBackgroundColor(i32 rgb)
void setInk(i32 rgb)
void setCaretColor(i32 rgb)
void setSelectionColor(i32 rgb)
```

The view's colours, each `0xRRGGBB`; `-1` returns one to the platform's. The
ink is the colour of text with no colour of its own: a run's `color`
attribute overrides it, and text drawn in the ink reads back with no colour.
The caret takes the ink when it has no colour of its own.

On Windows the caret and the selection keep the system's colours. On iOS
the caret and the selection are drawn in one colour, the caret's (or else
the selection's). On Android a caret colour needs Android 10 or later.

### setDefaultFontSize

```c
void setDefaultFontSize(i32 size)
```

The size of text with no size of its own, in the view's pixels. `0` returns
it to the platform's. Text in the default size reads back with no size.

### setMonospace

```c
void setMonospace(bool on)
```

Whether text with no face of its own is monospace. Such text does not read
back as having the `monospace` attribute.

### setSpellChecking / setGrammarChecking

```c
void setSpellChecking(bool on)
bool isSpellChecking(void)
void setGrammarChecking(bool on)
bool isGrammarChecking(void)
```

Misspelled words are marked as the user types, with the platform's own
underline. The platform's suggestions and its Ignore and Learn commands are on
the view's context menu. Spelling is on by default, and grammar is off.
Neither is ever checked while the view is read-only
(`setEditable(false)`) or sensitive (`setSensitive`). The settings are kept, and apply again when
the view is editable.

The marks are only shown: they're never in the text's runs, its undo history
or [`htmlText`](#htmltext--sethtmltext), and the checker changes no word by
itself.

By default, spell checking runs only where the platform's checker is known to
stay on the device. On Android it's off unless the app accepts the user's
checker with
[`UXSpelling.setOnDeviceOnly(false)`](/compiler/api/uxkit/uxspelling/#setondeviceonly--isondeviceonly).
On the web it's always off: a browser may send the text to a server to check
it, and a page can neither see nor prevent that.

| Platform | Spelling | Grammar | On the device |
|---|---|---|---|
| macOS | NSTextView's continuous spell checking | yes | yes |
| Windows 8 and later | RichEdit's own checker | no | yes |
| Web | none: always off (the browser's checker may send the text away) | no | — |
| iOS | UITextView's spell checking | no | yes |
| Android | the EditText's spell checker | no | not guaranteed: off by default |
| Linux (GTK 4) | none: a GtkTextView has no checker | no | — |

### checkSpellingNow

```c
i32 checkSpellingNow(void)
```

Check Document Now: every misspelled word is marked at once. Returns how many
were marked, or -1 where the platform can't check on request (only macOS can).

### showSpellingPanel / selectNextMisspelling

```c
bool showSpellingPanel(void)
bool selectNextMisspelling(void)
```

`showSpellingPanel` opens the platform's spelling panel, and returns true if
it opened (macOS). `selectNextMisspelling` selects the next misspelled word
after the selection, and returns true if there was one (macOS).
[`UXSpelling`](/compiler/api/uxkit/uxspelling/) gives an Edit menu items for
all of these.

### setPlaceholder

```c
void setPlaceholder(u8* s)
```

Words shown, dimmed, while the text is empty, such as "Add a note". The view
keeps its own copy; nil or `""` takes the placeholder away. It is the platform's
own where there is one (Android's hint), a dimmed label or drawn text over the
native view elsewhere (AppKit, iOS, GTK, the web, Win32), and drawn by the view
on backends without a native text view. `placeholderText()` returns it.

### showsPlaceholder

```c
bool showsPlaceholder(void)
```

Whether the placeholder shows now: there is one and the text is empty.

### wordCount / characterCount

```c
i32 wordCount(void)
i32 characterCount(void)
```

The words in the text (runs of characters between spaces, tabs and line breaks)
and its characters (each UTF-8 sequence counts once).

### setCountLabel

```c
void setCountLabel(UXLabel* l, bool words)
```

A label the view keeps showing its count in as the text changes: "12 words" when
`words` is true, else "80 characters". The app places the label; 0 stops it.

### undo / redo

```c
void undo(void)
void redo(void)
```

Undoes or redoes the last edit, typed or made through these methods.

### canUndo / canRedo

```c
bool canUndo(void)
bool canRedo(void)
```

Whether there is an edit to undo or redo.

### delegate

```c
weak : UXTextViewDelegate* delegate;

protocol UXTextViewDelegate
    {
    optional void textDidChange(UXTextView* tv);
    optional void selectionDidChange(UXTextView* tv);
    optional void textViewLinkActivated(UXTextView* tv, String* url);
    }
```

Told when the content changes, by the user or through the view's methods, and
when the selection moves. `textViewLinkActivated` is told the address of a link
clicked (or tapped) in a read-only view (`setEditable(false)`), the platform's
own text view or one the toolkit draws; the link is not opened. A drag that
starts on a link selects text instead, and in an editable view a click only
places the caret.
