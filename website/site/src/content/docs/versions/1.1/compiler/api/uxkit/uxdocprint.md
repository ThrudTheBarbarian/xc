---
title: UXDocPrint
description: "Printing a document with live parts, its text as text and each part as its picture, through the print dialog or straight to a PDF."
slug: versions/1.1/compiler/api/uxkit/uxdocprint
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

`UXDocPrint` prints a [`UXDoc`](/versions/1.1/compiler/api/uxkit/uxdoc/): its text as text
and each part as its picture, the way any other mail app shows the message. It
goes through the platform's print dialog, or straight to a PDF file.

```c
#import "UXDocPrint.xc"
```

Before printing, each part with a live view has its picture made from it
([`preparePreviews`](/versions/1.1/compiler/api/uxkit/uxdoc/#preparepreviews)), so the page
shows the part as it is now. The pictures and images come from the document's
own MIME parts, and nothing is fetched.

## Overview

```c
void printMessage(void)
    {
    UXDocPrint.print(dv.doc(), (u8*)"Re: Q4 figures", &self.printed);
    }
void printed(i32 result)
    {
    // 1 printed, 0 cancelled, -1 failed
    }

UXDocPrint.toPDF(dv.doc(), (u8*)"/tmp/message.pdf");
```

The page starts with a style sheet, by default
`html{font:14px 'Helvetica Neue',Helvetica,'Segoe UI',Roboto,'Noto Sans',Arial,sans-serif}`,
so the message prints in a sans-serif face like the reader's.
[`setStyle`](#setstyle) sets another. The style must name its fonts: the system
font (`-apple-system`, `system-ui`) prints in Times, because a PDF does not
embed it.

## Topics

[print](#print) · [toPDF](#topdf) · [style](#style) · [setStyle](#setstyle)

### print

```c
static bool print(UXDoc* d, u8* title, callback done void(i32 result))
```

Prints the document, titled `title`, through the platform's print dialog.
`done` hears the outcome: 1 printed, 0 cancelled, -1 failed. It may be null.
Returns false where the backend cannot print HTML.

### toPDF

```c
static bool toPDF(UXDoc* d, u8* path)
```

Saves the document as a PDF at `path`, with no dialog. Returns false where the
backend cannot print HTML.

### style

```c
static u8* style(void)
```

The CSS the printed page starts with: the one set with `setStyle`, else the
default.

### setStyle

```c
static void setStyle(u8* css)
```

Sets the CSS the printed page starts with, such as the font the application's
reader shows messages in. The style is copied. Null puts the default back. Name
the fonts: the system font prints in Times.
