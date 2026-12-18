---
title: UXChessBoardView
description: "A chess board view: a UXChessPosition drawn with pieces of its own, highlights and arrows, moved by clicks, a drag or the keyboard."
slug: versions/1.1/compiler/api/uxkit/uxchessboardview
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

`UXChessBoardView` draws a [`UXChessPosition`](/versions/1.1/compiler/api/uxkit/uxchessposition/):
squares in two colours, pieces drawn as vector shapes (no font), files and
ranks on the edge squares, the last move, a selection, tinted squares and
arrows. It is drawn through `UXGraphics`, so it looks the same on every
backend, and exports to SVG and PNG.

With `setInteractive(true)` the user can move a piece by clicking it and then
its target, by dragging it, or from the keyboard. The board only reports the
move to its delegate: the app decides whether it is legal and sets the next
position. UXKit does not play chess.

```c
#import "UXChess.xc"
```

```c
UXChessBoardView* b = new UXChessBoardView();
content.addSubview(b, UXGeom.make((i16)10, (i16)10, (i16)320, (i16)320));
b.setFEN((u8*)"rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq e6 0 2");
b.setLastMove(UXChessPosition.squareIndex((u8*)"e7"), UXChessPosition.squareIndex((u8*)"e5"));
b.setInteractive(true);
b.delegate = (UXChessBoardDelegate*)self;
```

The board is the largest whole multiple of eight pixels that fits the view,
at its top-left.

## Showing

### setPosition / setFEN

```c
void setPosition(UXChessPosition* p)
bool setFEN(u8* fen)
```

The position shown. `setFEN` returns false, and changes nothing, for text that
is not FEN.

### setFlipped

```c
void setFlipped(bool f)
```

Black's side at the bottom.

### setColours / setShowsCoordinates

```c
void setColours(u32 lightSquares, u32 darkSquares)
void setShowsCoordinates(bool on)
```

The two square colours (0xRRGGBB), and the files and ranks on the edge squares
(shown by default).

### setLastMove / setSelected / addMark / clearMarks

```c
void setLastMove(i32 from, i32 to)
void setSelected(i32 sq)
void addMark(i32 sq, u32 colour)
void clearMarks(void)
```

The last move, tinted yellow; a selected square, tinted blue (-1 for none);
and squares tinted by the app (0xAARRGGBB: give the colour some transparency).

### addArrow / clearArrows

```c
void addArrow(i32 from, i32 to, u32 colour)
void clearArrows(void)
```

An arrow from square to square, in a colour (0xAARRGGBB).

## Moving

### setInteractive

```c
void setInteractive(bool on)
```

Lets the user move pieces, and makes the board take the keyboard. A click on
a piece selects it; a click on another square then reports the move, and a
second click on the selected square deselects it. A piece can be dragged too.
With the keyboard, the arrow keys move a focus square (drawn in blue) as the
board looks on screen, Return or Space press it as a click does, and Escape
clears the selection.

### UXChessBoardDelegate

```c
optional void chessBoardMove(UXChessBoardView* b, i32 from, i32 to, u8 promotion);
optional u8 chessBoardPromotion(UXChessBoardView* b, i32 from, i32 to);
optional void chessBoardSelected(UXChessBoardView* b, i32 square);
```

`chessBoardMove` hears a move: from and to as squares, and for a pawn reaching
the last rank the piece it becomes (`q`, `r`, `b`, `n`), else 0. It is asked of
`chessBoardPromotion`, or is a queen without it. `chessBoardSelected` hears a
selection (-1 when it is cleared).

### pressSquare

```c
void pressSquare(i32 sq)
```

A press on a square, as a click or Return makes: for an app's own controls.

## Exporting and reading

### toSVG / toImage / toPNG

```c
String* toSVG(i32 side)
UXImage* toImage(i32 side)
Data* toPNG(i32 side)
```

The board at a side in pixels. The image and the PNG are the same bytes on
every target.

### accessibilityItems

A screen reader lands on each of the 64 squares, read as its piece ("e4, white
knight", "e5, empty"), with "selected" and "last move" where they apply; as
buttons when the board is interactive.
