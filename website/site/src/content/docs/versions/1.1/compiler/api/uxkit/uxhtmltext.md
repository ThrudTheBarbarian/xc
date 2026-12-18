---
title: UXHTMLText
description: "Styled text as HTML, and HTML as styled text: a composed message's text/html part, and the message a reply quotes."
slug: versions/1.1/compiler/api/uxkit/uxhtmltext
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

`UXHTMLText` turns styled text into HTML and back. The styled text is an
`AttributedString` of [`UXTextStyle`](/versions/1.1/compiler/api/uxkit/uxtextstyle/) runs,
which is what [`UXTextView`](/versions/1.1/compiler/api/uxkit/uxtextview/) edits. A mail
client uses it to send what the user wrote as a message's text/html part, and to
show the message a reply quotes in its editor.

```c
#import "UXHTMLText.xc"
```

```c
String* html = UXHTMLText.fromAttributed(editor.attributedText(), 13);
String* plain = UXHTMLText.plainText(editor.attributedText()); // the text/plain part
editor.setAttributedText(UXHTMLText.toAttributed(quoted.cString()));
```

[`UXTextView.htmlText` and `setHTMLText`](/versions/1.1/compiler/api/uxkit/uxtextview/#htmltext--sethtmltext)
do the same for a text view's content.

### fromAttributed

```c
static String* fromAttributed(AttributedString* as, i32 baseSize)
```

Writes `as` as HTML:

- Each paragraph is a `<div>`; an empty one holds a `<br>`. A heading is an `<h1>`, `<h2>` or `<h3>`. A centred, right-aligned or justified paragraph gets `text-align`, and an indented one `margin-left` (40 pixels a step).
- Each run is escaped and wrapped in `<b>`, `<i>`, `<u>` and `<s>`, in an `<a href>` for a link, and in a `<span>` for its colour, its size, its font family (or a monospace face) and its highlight (`background-color`).
- A run of spaces, or a space that starts a line, keeps its width (`&nbsp;`).

Text at `baseSize`, in the view's ink, is written without a size or a colour, so
the reader's own defaults show it.

### toAttributed

```c
static AttributedString* toAttributed(u8* html)
```

Reads HTML as styled text:

- `b` and `strong` are bold, `i` and `em` italic, `u` and `a` underlined, and `code`, `tt` and `pre` monospace. Headings `h1` to `h3` are headings of that level, and `h4` to `h6` bold paragraphs.
- `p`, `div`, `li`, `tr`, `blockquote` and `pre` start and end a line; `br` breaks one.
- A `style` attribute's `color`, `background-color` (or `background`), `font-size`, `font-family`, `text-align` and `margin-left` (or `padding-left`, in pixels or ems, as indent steps) are read, as are `<font color>` and `<font face>`, and colours as `#rgb`, `#rrggbb` or a few names.
- `font-family` takes its first family. The generic `monospace`, and Courier, Menlo, Monaco and Consolas, read as monospace. Any other named family is kept by name. `serif`, `sans-serif` and the system font read as the view's font.
- Entities are read by name (the common ones) and by number. An unknown one stays as typed.
- White space collapses as a browser collapses it, except inside `pre`.
- `script`, `style`, `head` and `title` are dropped with their contents. Other tags are dropped and their text kept.

Nothing is fetched and nothing runs. To show a message's HTML as the sender laid
it out, with its images, use [`UXHTMLView`](/versions/1.1/compiler/api/uxkit/uxhtmlview/).

### plainText

```c
static String* plainText(AttributedString* as)
```

The text alone, for a text/plain part beside the HTML.
