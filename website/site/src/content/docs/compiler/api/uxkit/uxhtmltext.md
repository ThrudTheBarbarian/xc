---
title: UXHTMLText
description: "Styled text as HTML, and HTML as styled text: a composed message's text/html part, and the message a reply quotes."
---

`UXHTMLText` turns styled text into HTML and back. The styled text is an
`AttributedString` of [`UXTextStyle`](/compiler/api/uxkit/uxtextstyle/) runs,
which is what [`UXTextView`](/compiler/api/uxkit/uxtextview/) edits. A mail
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

[`UXTextView.htmlText` and `setHTMLText`](/compiler/api/uxkit/uxtextview/#htmltext--sethtmltext)
do the same for a text view's content.

### fromAttributed

```c
static String* fromAttributed(AttributedString* as, i32 baseSize)
```

Writes `as` as HTML:

- Each paragraph is a `<div>`; an empty one holds a `<br>`. A centred, right-aligned or justified paragraph gets `text-align`.
- Each run is escaped and wrapped in `<b>`, `<i>` and `<u>`, and in a `<span>` for its colour, its size and a monospace face.
- A run of spaces, or a space that starts a line, keeps its width (`&nbsp;`).

Text at `baseSize`, in the view's ink, is written without a size or a colour, so
the reader's own defaults show it.

### toAttributed

```c
static AttributedString* toAttributed(u8* html)
```

Reads HTML as styled text:

- `b` and `strong` are bold, `i` and `em` italic, `u` and `a` underlined, and `code`, `tt` and `pre` monospace. Headings `h1` to `h6` are bold paragraphs.
- `p`, `div`, `li`, `tr`, `blockquote` and `pre` start and end a line; `br` breaks one.
- A `style` attribute's `color`, `font-size`, `font-family` (a monospace family) and `text-align` are read, as are `<font color>` and colours as `#rgb`, `#rrggbb` or a few names.
- Entities are read by name (the common ones) and by number. An unknown one stays as typed.
- White space collapses as a browser collapses it, except inside `pre`.
- `script`, `style`, `head` and `title` are dropped with their contents. Other tags are dropped and their text kept.

Nothing is fetched and nothing runs. To show a message's HTML as the sender laid
it out, with its images, use [`UXHTMLView`](/compiler/api/uxkit/uxhtmlview/).

### plainText

```c
static String* plainText(AttributedString* as)
```

The text alone, for a text/plain part beside the HTML.
