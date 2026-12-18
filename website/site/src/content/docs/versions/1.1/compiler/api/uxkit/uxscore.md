---
title: UXScore
description: "Music written in ABC notation, read into notes, rests and bar lines and laid out as staves: what UXStaffView draws."
slug: versions/1.1/compiler/api/uxkit/uxscore
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

`UXScore` reads a tune written in [ABC notation](https://abcnotation.com) and
lays it out as staves: systems of whole bars across a width, each starting with
a clef and the key, the time signature on the first. The drawing is a
[`UXVecCanvas`](/versions/1.1/compiler/api/uxkit/uxveccanvas/), so it looks the same on
every backend and exports to SVG and PNG. [`UXStaffView`](/versions/1.1/compiler/api/uxkit/uxstaffview/)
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
| `"G7"` | A chord symbol, over the staff |
| `"^.."` `"_.."` `"<.."` `">.."` `"@.."` | Annotations: above, below, left of and right of the note, and above |
| `.` `~` `H` `L` `M` `O` `P` `S` `T` `u` `v` | Staccato, roll, fermata, accent, lower mordent, coda, upper mordent, segno, trill, up-bow, down-bow |
| `!name!` `+name+` | A decoration by name: `staccato`, `accent` (`emphasis`, `>`), `tenuto`, `marcato` (`^`), `fermata`, `trill`, `roll`, `mordent` (`lowermordent`), `uppermordent` (`pralltriller`), `upbow`, `downbow`, `coda`, `segno`, `breath`, and the dynamics `ppp` `pp` `p` `mp` `mf` `f` `ff` `fff` `sfz`. A name not in this list is ignored |
| `{g}` `{/ga}` | Grace notes before a note; `{/..}` an acciaccatura, slashed |
| `(` `)` | A slur, drawn as a curve on the side away from its first note's stem; slurs may nest |
| `\|1` `:\|2` `[1` `[2` `\|1,3` | First and second endings: a bracket from the bar line where each starts to the next bar line that is not a single one (or the next ending), closed at a repeat sign, numbered |
| `w:` | Lyrics under the notes since the last `w:` lines, each syllable centred under its note: one syllable a note (rests and the second note of a tie are passed over), `-` between the syllables of a word, `_` to hold a syllable over the next note, `*` for a note with none, `\|` to the next bar, `~` a space within a syllable, `\-` a hyphen in one. Each further `w:` line is another verse |
| `V:id` `[V:id]` | Voices, each with `clef=bass` (or `treble`) and `name="…"`. Each voice is a staff of its own in every system, and the bars line up across them: what sounds together is at the same x |
| `%%score` | The staves' order by voice id; `{ RH LH }` joins a group with a brace and runs its bar lines through (a grand staff); `(S A)` draws A on S's staff, S's stems up and A's down |
| `&` | Within a bar: what follows, to the bar line, is a second voice on the same staff from the bar's start, its stems down and the first voice's up |
| `%` `%%…` | A comment, and other directives: read past |

Notes written together, with no space between them, are beamed together, a
beat at most (a dotted quarter in 6/8, 9/8 and 12/8). A score has one key and
one metre: a field inside the tune changes them for the whole score. Two voices
can share a staff, by `(S A)` in `%%score` or `&` in a bar; a third or later
`&` in one bar is not read.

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

The first voice's tune as events: `UX_SCORE_NOTE` (a note or chord: `steps`, as diatonic
steps with C4 = 28, and `accs`), `UX_SCORE_REST`, `UX_SCORE_SPACE` (an unseen
rest) and `UX_SCORE_BAR` (its `bar`: `UX_BAR_SINGLE`, `_DOUBLE`, `_FINAL`,
`_REPEAT_START`, `_REPEAT_END`, `_REPEAT_BOTH`, `_THICK_START`). Each has its
`ticks` (`UX_SCORE_WHOLE`, 384, a whole note), the written `base` and `dots`,
`tie`, and its tuplet. A note or rest also carries what is written on it:
`chordSym`, the annotations `above`, `below`, `left` and `right`, `decos`
(`UX_DECO_*`, or nil), its grace notes (`graceSteps`, `graceAccs`,
`graceSlash`), `slurStarts` and `slurEnds`, `volta` (an ending's numbers, on
its first note) and `lyrics` (`lyric(verse)` gives a verse's
`UXScoreLyric`: its `text`, `hyphen` and `extend`).

### voiceCount / voiceAt / staves

```c
i32 voiceCount(void)
UXScoreVoice* voiceAt(i32 i)
Array* staves(void)
```

The voices, in the order the tune names them; each has its `id`, `name`,
`bass` and its own `count` and `eventAt`. `staves` gives the ones with notes in
staff order (as `%%score` names them, then the rest), leaving out a voice drawn
on another's staff: its `host` is that staff's voice. A voice's `&` overlay is
a voice of its own (`overlay`, with no `id`), given an unseen rest for each bar
before its first so its bars line up. With no `V:` a tune is one voice.

### barCount / summary

```c
i32 barCount(void)
String* summary(void)
```

The bars that hold something, and "Speed the Plough, 4/4, G major, 8 bars":
what a screen reader says for the score; with more than one voice it ends with
the number of voices ("…, 3 bars, 2 voices"). An `&` overlay is not counted as
a voice.

## Laying out

### layout

```c
UXVecCanvas* layout(i32 width, i32 space)
```

The score drawn at a width in pixels, with staff lines `space` pixels apart
(at least 4). Every system but the last is stretched to the width. The
drawing's height is what it takes: a system holds a staff for each voice (two
on one staff when they share it), and lyrics add room under their staff, the
verses of a voice sharing it after the staff's own.

### heightFor

```c
i32 heightFor(i32 width, i32 space)
```

That height, without drawing.
