---
title: UXChessPosition
description: "A chess position, read from FEN and written back: what UXChessBoardView shows."
slug: versions/1.1/compiler/api/uxkit/uxchessposition
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

`UXChessPosition` holds a chess position: the pieces, the side to move, the
castling rights, the en passant square and the two move counters. It reads
and writes [FEN](https://www.chessprogramming.org/Forsyth-Edwards_Notation).
It does not know the rules: whether a move is legal is the app's to decide.

```c
#import "UXChess.xc"
```

Squares are numbered 0 to 63: a1 is 0, b1 is 1, and h8 is 63 (the file plus
eight times the rank).

### fromFEN / start / toFEN

```c
static UXChessPosition* fromFEN(u8* fen)
static UXChessPosition* start(void)
String* toFEN(void)
```

A position from FEN's six fields, or nil when the text is not one: eight ranks
of eight squares, `w` or `b`, castling `-` or a subset of `KQkq`, en passant
`-` or a square on the third or sixth rank, then the half-move and full-move
counters (which may be left off: 0 and 1). `start` is the opening position.
`toFEN` writes all six fields back.

### pieceAt / setPiece

```c
u8 pieceAt(i32 sq)
void setPiece(i32 sq, u8 p)
```

`P N B R Q K` for white, `p n b r q k` for black, `.` for an empty square.

### turn / castling / enPassant / halfmove / fullmove

The other fields: `turn` (`w` or `b`), `castling` (a C string), `enPassant` (a
square, or -1), and the counters.

### squareIndex / squareName / squareWords

```c
static i32 squareIndex(u8* s)
static void squareName(i32 sq, u8* out)
u8* squareWords(i32 sq)
```

"e4" to 28 (or -1), 28 to "e4" (into three bytes), and "e4, white knight" or
"e4, empty", as a screen reader says a square (the caller frees it).
