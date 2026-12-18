---
title: UXRuleEditor
description: "A rules sheet: if any or all of the following conditions are met, perform the following actions, as lines of the platform's own controls, in the app's vocabulary."
slug: versions/1.1/compiler/api/uxkit/uxruleeditor
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

`UXRuleEditor` is a rules sheet. It edits a [`UXRule`](/versions/1.1/compiler/api/uxkit/uxrule/)
in the app's vocabulary:

- a header: "If [any|all] of the following conditions are met:";
- a line for each condition: field, its arguments, operator, value, − and +;
- "Perform the following actions:";
- a line for each action: action, its arguments, − and +.

```c
#import "UXRuleEditor.xc"
```

It's built from the platform's own controls (pop-up buttons, text fields and
buttons), so it looks native on every backend. It knows nothing about the
app's domain: the fields, operators, choices and actions are the app's, given
as a [`UXRuleVocabulary`](/versions/1.1/compiler/api/uxkit/uxrule/) or by a
[delegate](#the-delegate), and every word it shows itself can be
[replaced](#the-words-it-says).

## Overview

```c
void showRules(UXView* content, String* saved)
    {
    ed = new UXRuleEditor();
    content.addSubview(ed, UXGeom.make((i16)20, (i16)20, (i16)560, (i16)0));
    ed.setVocabulary(vocabulary);                 // see UXRule for two examples
    ed.setRule(UXRule.fromJSON(saved));           // nil: a new rule
    ed.onChange = &self.ruleChanged;
    ed.onHeightChange = &self.ruleResized;
    }
void ruleChanged(UXRuleEditor* e)
    {
    saveButton.setEnabled(e.isValid());
    }
void ruleResized(UXRuleEditor* e, i32 height)
    {
    // a line was added or removed: lay the window out again
    }
```

**How each line behaves:**
- **The value editor** follows the field's kind: a text field, a pop-up of choices, yes and no, or a number and a unit. A date whose operator is "is in the last" takes a duration.
- **A boolean field** has no operator.
- **An action with no arguments** shows only its − and +.
- **At least one of each:** a rule always has one condition and one action, and − on the last one clears it instead of removing it.
- **A red bar** at a line's left edge marks a line that isn't complete, or that the delegate refuses.

**Reading:** each line is a group whose label is its words, such as
"Condition 2: Kiln temperature > 1450 °C". − and + say what they do
("Remove condition 2"). Tab moves through a line's controls in order.

**Height:** the editor's height follows its lines: two for the headings, plus
one per condition and per action.

## The delegate

For simple cases a vocabulary is enough. A delegate can also give the
vocabulary itself, the operators or choices for a line from what other lines
say, and refuse a line that's complete but not acceptable. Every method is
optional.

```c
class Works : Object<UXRuleEditorDelegate>
    {
    // the valves on offer follow the shift chosen in another line
    Array* ruleEditorActionChoices(UXRuleEditor* e, i32 action, i32 arg)
        {
        if (nightShift(e.rule()))
            {
            Array* only = new Array();
            only.add((Object*)UXRuleChoice.make((u8*)"v2", (u8*)"Bypass 2"));
            return only;
            }
        return (Array*)0; // the vocabulary's
        }
    bool ruleEditorConditionIsValid(UXRuleEditor* e, i32 condition)
        {
        return temperatureInRange(e.rule().conditionAt(condition));
        }
    }
```

| Method | Asked or told |
|---|---|
| `ruleEditorVocabulary(e)` | The vocabulary, if the app doesn't call `setVocabulary` |
| `ruleEditorOperators(e, condition, field)` | The operator ids for one condition now; nil: the field's own |
| `ruleEditorChoices(e, condition, arg)` | The choices for a condition's argument, or its value when `arg` is -1; nil: the vocabulary's |
| `ruleEditorActionChoices(e, action, arg)` | The choices for an action's argument |
| `ruleEditorConditionIsValid(e, condition)` | Whether a complete condition is acceptable |
| `ruleEditorActionIsValid(e, action)` | Whether a complete action is acceptable |
| `ruleEditorDidChange(e)` | Each edit, after the rule has it |

When the delegate gives operators or choices, an edit lays all the lines out
again, so that one line's choices can follow another's. A value that's no longer
among its line's choices marks the line.

## The words it says

```c
UXRuleEditorText* t = new UXRuleEditorText();
t.ifWord = String.withCString((u8*)"Wenn");
t.conditionLine = String.withCString((u8*)"Bedingung {n}");
t.removeCondition = String.withCString((u8*)"Bedingung {n} entfernen");
ed.setText(t);
vocabulary.setName((u8*)"bool.true", (u8*)"ja");
vocabulary.setName((u8*)"op.gt", (u8*)"über");
```

`UXRuleEditorText` holds every phrase the editor shows or reads out, in
English by default. `{n}` is a line's number. The operators', units' and
booleans' names belong to the vocabulary
([`setName`](/versions/1.1/compiler/api/uxkit/uxrule/#setname)).

## On a narrow screen

Where a line can't keep every control at its natural width, with its value at
a usable width, in one row, as on a phone, each line takes two rows. The field
and its operator share the upper row (an action has it to itself), and the
arguments, the value or the action's target, and − and +, take the lower. Which
it is depends on the rule's own lines, not on a fixed width. It changes live
as the editor is resized, and the editor's height follows (`onHeightChange`).
A pop-up too narrow for its title cuts it with "…" on one line.

## In a form

A form places one as class `UXRuleEditor`. Its owner gives it its vocabulary,
or itself as delegate, in code.

## Topics

[setVocabulary](#setvocabulary) · [setDelegate](#setdelegate) · [setRule](#setrule) · [rule](#rule) · [setText](#settext) · [vocabulary](#vocabulary) · [isValid](#isvalid) · [preferredHeight](#preferredheight) · [heightForWidth](#heightforwidth) · [isNarrow](#isnarrow) · [narrowAt](#narrowat) · [onChange](#onchange) · [onHeightChange](#onheightchange) · [conditionRow](#conditionrow) · [actionRow](#actionrow) · [matchButton](#matchbutton) · [rowSentence](#rowsentence) · [rowInvalid](#rowinvalid)

### setVocabulary

```c
void setVocabulary(UXRuleVocabulary* v)
```

### setDelegate

```c
void setDelegate(UXRuleEditorDelegate* d)
```

### setRule

```c
void setRule(UXRule* r)
```

The rule to edit. It's kept, not copied: the editor changes it as the user
edits. Nil starts a new rule with one condition on the first field and one
action, the first.

### rule

```c
UXRule* rule(void)
```

The rule as edited.

### setText

```c
void setText(UXRuleEditorText* t)
```

### vocabulary

```c
UXRuleVocabulary* vocabulary(void)
```

`setVocabulary`'s, else the delegate's.

### isValid

```c
bool isValid(void)
```

At least one condition and one action, every line complete, and none refused
by the delegate.

### preferredHeight

```c
i32 preferredHeight(void)
```

The height its lines take at its width. The editor sets its own frame to it.

### heightForWidth

```c
i32 heightForWidth(i32 w)
```

The height its lines would take at width `w`: one row a line, or two where
[`narrowAt`](#narrowat) says so. A sheet sizes itself with it before it is
shown.

### isNarrow

```c
bool isNarrow(void)
```

Whether its lines are each in two rows now.

### narrowAt

```c
bool narrowAt(i32 w)
```

Whether its lines would each take two rows at width `w`: true when any line of
its rule doesn't fit in one.

### onChange

```c
callback onChange void(UXRuleEditor* e)
```

Each edit.

### onHeightChange

```c
callback onHeightChange void(UXRuleEditor* e, i32 height)
```

A line added or removed, or a new width that changed its layout, changed the
editor's height.

### conditionRow

```c
UXRuleRow* conditionRow(i32 i)
```

A condition's line, with its controls: `kindPop`, `args` (`arg(n)`),
`opPop`, `value` (a `UXRuleSlot`: `field`, `pop`, `unit`), `minus` and `plus`.
For an app that adjusts a control, or a test that drives one.

### actionRow

```c
UXRuleRow* actionRow(i32 i)
```

### matchButton

```c
UXPopUpButton* matchButton(void)
```

The any/all pop-up.

### rowSentence

```c
u8* rowSentence(UXRuleRow* r)
```

What a line reads as: "Condition 1: From contains bob".

### rowInvalid

```c
bool rowInvalid(UXRuleRow* r)
```

Whether a line is marked.
