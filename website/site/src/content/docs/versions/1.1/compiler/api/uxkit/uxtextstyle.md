---
title: UXTextStyle
description: "How a span of rich text is drawn: the style attributes UXKit reads from a Foundation AttributedString."
slug: versions/1.1/compiler/api/uxkit/uxtextstyle
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

Rich text in UXKit is a Foundation
[`AttributedString`](/versions/1.1/compiler/api/attributedstring/). `UXTextStyle` names the
attributes UXKit draws and reads them as one value:

| Attribute | Value | Default |
|---|---|---|
| `bold`, `italic`, `underline`, `monospace` | Number booleans | off |
| `pen` | Number, the colour pen | `1`, ink |
| `color` | Number, `0xRRGGBB` | none: the view's ink |
| `size` | Number, the point size | `0`: the view's own |
| `alignment` | Number, `UX_ALIGN_*` | `UX_ALIGN_LEFT` |
| `font` | String, the font family | none: the view's font |
| `background` | Number, `0xRRGGBB`, the highlight behind the text | none |
| `heading` | Number, the heading level, 1 to `UX_HEADING_MAX` (3) | `0`: body text |
| `indent` | Number, the paragraph's indent steps, 0 to `UX_INDENT_MAX` (7) | `0` |

[`UXTextView`](/versions/1.1/compiler/api/uxkit/uxtextview/) applies `alignment`,
`heading` and `indent` to whole paragraphs and draws `color`, `font` and
`background`. A heading is shown bold, at its heading size unless the text has
a size of its own. An indent is apart from a quote level: it draws no quote and
writes no `<blockquote>`; the drawn text views use `pen`. Other attributes
are kept by the string and ignored when drawing.

```c
#import "UXTextStyle.xc"
```

## Overview

```c
AttributedString* s = AttributedString.withString(String.withCString("The quick fox"));
UXTextStyle.setBold(s, true, 4, 5);    // "quick"
UXTextStyle.setPen(s, 2, 10, 3);  // "fox" in red
UXTextStyle* st = UXTextStyle.at(s, 4);     // st.bold is true
```

[`UXTextLayout`](/versions/1.1/compiler/api/uxkit/uxtextlayout/) measures and wraps each run
in its own style, and [`UXMarkdown`](/versions/1.1/compiler/api/uxkit/uxmarkdown/) produces
strings styled this way.

## Topics

[of](#of) · [at](#at) · [sameAs](#sameas) · [setBold](#setbold--setitalic--setunderline--setmonospace--setpen--setcolor--setsize--setalignment) · [setItalic](#setbold--setitalic--setunderline--setmonospace--setpen--setcolor--setsize--setalignment) · [setUnderline](#setbold--setitalic--setunderline--setmonospace--setpen--setcolor--setsize--setalignment) · [setMonospace](#setbold--setitalic--setunderline--setmonospace--setpen--setcolor--setsize--setalignment) · [setPen](#setbold--setitalic--setunderline--setmonospace--setpen--setcolor--setsize--setalignment) · [setColor](#setbold--setitalic--setunderline--setmonospace--setpen--setcolor--setsize--setalignment) · [setSize](#setbold--setitalic--setunderline--setmonospace--setpen--setcolor--setsize--setalignment) · [setAlignment](#setbold--setitalic--setunderline--setmonospace--setpen--setcolor--setsize--setalignment)

### of

```c
static UXTextStyle* of(Map* attrs)
```

The style an attribute set describes. Names it does not have keep their
defaults. The fields include `bold`, `italic`, `underline`, `monospace`, `pen`,
`color` (`-1` for none), `size`, `alignment`, `font` (`nil` for none),
`background` (`-1` for none), `heading` and `indent`.

### at

```c
static UXTextStyle* at(AttributedString* as, i32 i)
```

The style of the byte at `i`.

### sameAs

```c
bool sameAs(UXTextStyle* o)
```

Whether two styles draw the same.

### setBold / setItalic / setUnderline / setMonospace / setPen / setColor / setSize / setAlignment

```c
static void setBold(AttributedString* as, bool v, i32 start, i32 len)
static void setItalic(AttributedString* as, bool v, i32 start, i32 len)
static void setUnderline(AttributedString* as, bool v, i32 start, i32 len)
static void setMonospace(AttributedString* as, bool v, i32 start, i32 len)
static void setPen(AttributedString* as, i32 pen, i32 start, i32 len)
static void setColor(AttributedString* as, i32 rgb, i32 start, i32 len)
static void setSize(AttributedString* as, i16 size, i32 start, i32 len)
static void setAlignment(AttributedString* as, i32 align, i32 start, i32 len)
static void setFont(AttributedString* as, String* family, i32 start, i32 len)
static void setBackground(AttributedString* as, i32 rgb, i32 start, i32 len)
static void setHeading(AttributedString* as, i32 level, i32 start, i32 len)
static void setIndent(AttributedString* as, i32 steps, i32 start, i32 len)
```

`setFont` with `nil`, `setBackground` with `-1`, and `setHeading` or
`setIndent` with `0` take the attribute off.

Set one attribute over `len` bytes from `start`. `setColor` with `-1` takes
the colour off, back to the view's ink.
