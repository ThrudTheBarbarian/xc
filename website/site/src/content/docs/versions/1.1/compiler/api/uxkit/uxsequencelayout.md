---
title: UXSequenceLayout
description: "A sequence-diagram layout: participants and lifelines, messages in order, activation bars and fragments. Positions in, nothing drawn."
slug: versions/1.1/compiler/api/uxkit/uxsequencelayout
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

`UXSequenceLayout` works out where the parts of a sequence diagram go:
participants across the top with their lifelines, messages down the page in
order, activation bars and fragments (boxes such as `alt` or `loop` around a run
of messages). Like [`UXGraphLayout`](/versions/1.1/compiler/api/uxkit/uxgraphlayout/) it
draws nothing: you give the sizes of the text you measured, and draw what comes
back.

```c
UXSequenceLayout* s = new UXSequenceLayout();
i32 client = s.addParticipant((u8*)"client", 70, 28);
i32 server = s.addParticipant((u8*)"server", 70, 28);
i32 req = s.addMessage((u8*)"req", client, server, 50, 14);
i32 resp = s.addMessage((u8*)"resp", server, client, 40, 14);
s.addActivation(server, req, resp);
s.addFragment((u8*)"loop", req, resp, 36, 14);
s.layout();

UXSeqMessage* m = s.message(req);   // m.points: the arrow; m.labelX, m.labelY
```

## Overview

Your identifiers ride along; coordinates are whole units, y downwards, and the
arithmetic is integer only, so the same input gives the same output everywhere.

- **Participants** sit left to right on a common baseline. Each lifeline is as
  far left as its neighbour, the labels of the messages that cross to it, and
  any self-message loops allow.
- **Messages** go down the page in the order you add them, each on its own row
  with its label above the arrow. A message to the same participant is a loop
  on the right of its lifeline, with its label beside it.
- **Activation bars** span from their first message to their last. A bar
  inside another on the same lifeline is drawn half a bar to the right, and an
  arrow starts and ends at the edge of the bars it meets.
- **Fragments** span a range of messages and the lifelines those messages
  touch. A fragment inside another stands further in, and its label sits in its
  top-left corner.

## Topics

[addParticipant](#addparticipant) · [addMessage](#addmessage) · [addActivation](#addactivation) · [addFragment](#addfragment) · [layout](#layout) · [Accessors](#accessors) · [Options](#options) · [Results](#results)

### addParticipant

```c
i32 addParticipant(u8* ident, i32 w, i32 h)
```

Adds a participant whose header box has that size; returns its index.

### addMessage

```c
i32 addMessage(u8* ident, i32 from, i32 to, i32 labelW, i32 labelH)
```

Adds the next message, between two participants by index, with its label's
size; returns its index.

### addActivation

```c
i32 addActivation(i32 participant, i32 first, i32 last)
```

An activation bar on a participant's lifeline, from message `first` to message
`last`.

### addFragment

```c
i32 addFragment(u8* ident, i32 first, i32 last, i32 labelW, i32 labelH)
```

A fragment box around messages `first` to `last`, with its label's size.

### layout

```c
void layout(void)
```

### Accessors

```c
UXSeqParticipant* participant(i32 i)
UXSeqMessage* message(i32 i)
UXSeqActivation* activation(i32 i)
UXSeqFragment* fragment(i32 i)
i32 participantCount(void)
i32 messageCount(void)
i32 activationCount(void)
i32 fragmentCount(void)
```

### Options

| Field | Default | Meaning |
|---|---|---|
| `participantSep` | 24 | Between two participants' header boxes |
| `messageGap` | 12 | Between one message row and the next |
| `labelPad` | 8 | Around a message's label along its arrow |
| `loopW`, `loopH` | 32, 20 | A self-message's loop |
| `activationW` | 10 | An activation bar's width |
| `fragmentPad` | 10 | A fragment's box around what it holds |
| `headerGap` | 16 | Between the headers and the first row |

### Results

`width` and `height` are the bounds of everything.

| Class | Fields |
|---|---|
| `UXSeqParticipant` | `x`, `y` (the header's top-left), `w`, `h`, `lifeX`, `lifeTop`, `lifeBottom` |
| `UXSeqMessage` | `y` (the arrow, or a loop's top), `points` (the arrow from its start to its head; a loop has four points), `labelX`, `labelY` |
| `UXSeqActivation` | `x`, `y`, `w`, `h`, `depth` |
| `UXSeqFragment` | `x`, `y`, `w`, `h`, `labelX`, `labelY` |
