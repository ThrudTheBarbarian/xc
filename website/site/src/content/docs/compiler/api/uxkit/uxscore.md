---
title: UXScore
description: "Music written in ABC notation, read into notes, rests and bar lines and laid out as staves: what UXStaffView draws."
---

`UXScore` reads a tune written in [ABC notation](https://abcnotation.com) and
lays it out as staves: systems of whole bars across a width, each starting with
a clef and the key, the time signature on the first. The drawing is a
[`UXVecCanvas`](/compiler/api/uxkit/uxveccanvas/), so it looks the same on
every backend and exports to SVG and PNG. [`UXStaffView`](/compiler/api/uxkit/uxstaffview/)
shows one.

```c
#import "UXScore.xc"
```

```c
UXScore* s = UXScore.parse((u8*)"X:1\nT:Speed the Plough\nM:4/4\nL:1/8\nK:G\n"
                                "|:GABc dedB|dedB dedB|c2ec B2dB|c2A2 A2BA:|\n");
UXVecCanvas* c = s.layout(640, 8);   // 640 px wide, staff lines 8 px apart
```

## What it reads

| ABC | Read as |
|---|---|
| `X:` `T:` `M:` `L:` `K:` `Q:` | The number, the title (the first one), the metre (`4/4`, `6/8`, `C`, `C\|`, `none`), the unit note, the key and the tempo (kept as written) |
| `K:` | A tonic with `#` or `b`, and a mode: `maj`, `m`/`min`, `dor`, `phr`, `lyd`, `mix`, `aeo`, `loc`. `clef=bass` (or `bass`) for the bass clef |
| `A`–`G`, `a`–`g`, `'` `,` | Notes: `C` is middle C, lower case an octave up, `'` and `,` an octave up and down |
| `^` `^^` `_` `__` `=` | Sharp, double sharp, flat, double flat, natural |
| `2` `3/2` `/` `//` `/4` | Lengths, in units of `L:` (by default 1/8, or 1/16 under 3/4 a bar) |
| `z` `x` `Z` `Z4` | A rest, an unseen rest (it takes its time and room), a whole bar's rest, four bars' |
| `\|` `\|\|` `\|]` `[\|` `\|:` `:\|` `::` | Bar lines: single, double, final, thick-thin, and repeats |
| `-` | A tie to the next note |
| `[CEG]` | A chord; `[CEG]2` with a length |
| `(3abc` `(p:q:r` | A triplet and other tuplets |
| `>` `<` `>>` `<<` | Broken rhythm: dotted then short, and the other way |
| `[K:..]` `[M:..]` `[L:..]` | Fields inside the tune |

Notes written together, with no space between them, are beamed together, a
beat at most (a dotted quarter in 6/8, 9/8 and 12/8). Chord symbols and
annotations (`"..."`), decorations (`!..!`, `+..+`, `.`, `~` and the letter
ones), grace notes (`{..}`), slurs, volta numbers, comments (`%`) and other
fields (`w:`, `V:` …) are read past and not drawn. A score has one key and one
metre: a field inside the tune changes them for the whole score.

## Reading

### parse

```c
static UXScore* parse(u8* abc)
```

A tune from ABC text. It never fails: what it does not read it passes over.

### title / refNumber / tempo / keyName / fifths / bass / meterNum / meterDen

The fields: `title`, `refNumber` (`X:`), `tempo` (`Q:` as written), `keyName`
("G major", "F sharp minor"), `fifths` (sharps above zero, flats below),
`bass` (the bass clef), and the metre's `meterNum` and `meterDen` (0 for
`M:none`); `common` and `cut` for `C` and `C|`.

### count / eventAt

```c
i32 count(void)
UXScoreEvent* eventAt(i32 i)
```

The tune as events: `UX_SCORE_NOTE` (a note or chord: `steps`, as diatonic
steps with C4 = 28, and `accs`), `UX_SCORE_REST`, `UX_SCORE_SPACE` (an unseen
rest) and `UX_SCORE_BAR` (its `bar`: `UX_BAR_SINGLE`, `_DOUBLE`, `_FINAL`,
`_REPEAT_START`, `_REPEAT_END`, `_REPEAT_BOTH`, `_THICK_START`). Each has its
`ticks` (`UX_SCORE_WHOLE`, 384, a whole note), the written `base` and `dots`,
`tie`, and its tuplet.

### barCount / summary

```c
i32 barCount(void)
String* summary(void)
```

The bars that hold something, and "Speed the Plough, 4/4, G major, 8 bars":
what a screen reader says for the score.

## Laying out

### layout

```c
UXVecCanvas* layout(i32 width, i32 space)
```

The score drawn at a width in pixels, with staff lines `space` pixels apart
(at least 4). Every system but the last is stretched to the width. The
drawing's height is what it takes.

### heightFor

```c
i32 heightFor(i32 width, i32 space)
```

That height, without drawing.
