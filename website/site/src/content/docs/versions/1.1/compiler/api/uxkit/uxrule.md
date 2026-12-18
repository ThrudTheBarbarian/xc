---
title: UXRule
description: "A rule as data (if any or all of these conditions hold, do these actions), and the vocabulary an app describes its rules with, all as ids it chooses."
slug: versions/1.1/compiler/api/uxkit/uxrule
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

`UXRule` is a rule as data: "if any (or all) of these conditions hold, do these
actions". `UXRuleVocabulary` is what an app's rules are made of: the fields a
condition can test and the actions a rule can take. A
[`UXRuleEditor`](/versions/1.1/compiler/api/uxkit/uxruleeditor/) edits a rule. The app stores
it as JSON and runs it itself.

```c
#import "UXRule.xc"
```

Nothing about any one domain is built in. The app names every field, operator,
choice and action with an id of its own choosing, plus a display name it can
localise. A rule holds only those ids and the values entered, so when it comes
back from storage, the app recognises its own ids. UXKit supplies only the
generic parts: the value kinds, a default operator set for each, and the units
of a duration.

## Two vocabularies

A mail client's rules:

```c
UXRuleVocabulary* v = new UXRuleVocabulary();
v.addField((u8*)"from", (u8*)"From", UX_RULE_TEXT).addOperator((u8*)"contains").addOperator((u8*)"is");
v.addField((u8*)"header", (u8*)"Any header", UX_RULE_TEXT).addArgument((u8*)"Header name");
v.addField((u8*)"mailbox", (u8*)"Mailbox", UX_RULE_CHOICE).addChoice((u8*)"inbox", (u8*)"Inbox").addChoice((u8*)"lists", (u8*)"Lists");
v.addField((u8*)"encrypted", (u8*)"Encrypted", UX_RULE_BOOL);
v.addAction((u8*)"move", (u8*)"Move to").addArgument(UX_RULE_CHOICE, (u8*)"Folder").addChoice((u8*)"junk", (u8*)"Junk");
v.addAction((u8*)"mute", (u8*)"Mute thread");                       // no argument
v.addAction((u8*)"neverLegacy", (u8*)"Never show my legacy contacts");
```

A cement works' rules, through the same API:

```c
UXRuleVocabulary* v = new UXRuleVocabulary();
v.addField((u8*)"kilnTemp", (u8*)"Kiln temperature", UX_RULE_NUMBER).setSuffix((u8*)"°C");
v.addField((u8*)"siloLevel", (u8*)"Silo level", UX_RULE_NUMBER).setSuffix((u8*)"%");
v.addField((u8*)"shift", (u8*)"Shift", UX_RULE_CHOICE).addChoice((u8*)"early", (u8*)"Early").addChoice((u8*)"night", (u8*)"Night");
v.addField((u8*)"alarm", (u8*)"Alarm raised", UX_RULE_BOOL);
v.addAction((u8*)"openValve", (u8*)"Open valve").addArgument(UX_RULE_CHOICE, (u8*)"Valve").addChoice((u8*)"v1", (u8*)"Bypass 1");
v.addAction((u8*)"feed", (u8*)"Reduce feed rate").addArgument(UX_RULE_NUMBER, (u8*)"Rate").setSuffix((u8*)"t/h");
v.addAction((u8*)"notify", (u8*)"Notify shift supervisor").addArgument(UX_RULE_CHOICE, (u8*)"Supervisor").addChoice((u8*)"s1", (u8*)"Ada");
v.addAction((u8*)"stopKiln", (u8*)"Stop kiln");
```

## Value kinds

| Kind | A value is | Default operators (ids) |
|---|---|---|
| `UX_RULE_TEXT` | text as typed | `contains` `notContains` `beginsWith` `endsWith` `is` `isNot` `matches` |
| `UX_RULE_NUMBER` | a number (`12.5`) | `eq` `ne` `lt` `gt` `le` `ge`, shown as = ≠ < > ≤ ≥ |
| `UX_RULE_DATE` | a date (`2026-12-01`) | `before` `after` `inLast` (whose value is a duration) |
| `UX_RULE_DURATION` | a whole number and a unit id (`6 month`) | `eq` `lt` `gt` |
| `UX_RULE_CHOICE` | the id of one of the choices the app gives | `is` `isNot` |
| `UX_RULE_BOOL` | `true` or `false` | none: the condition has no operator |
| `UX_RULE_NONE` | nothing | — |

A field offers its kind's default operators, unless it names its own with
[`addOperator`](#addoperator). A duration's unit ids are `minute`, `hour`,
`day`, `week`, `month` and `year`.

## The JSON form

```json
{"match":"any",
 "conditions":[{"field":"header","args":["X-Spam"],"operator":"is","value":"yes"},
               {"field":"encrypted","value":"false"}],
 "actions":[{"action":"move","args":["junk"]},{"action":"mute"}]}
```

## Topics

**UXRule** · [conditionCount](#conditioncount) · [conditionAt](#conditionat) · [addCondition](#addcondition) · [actionCount](#actioncount) · [actionAt](#actionat) · [addAction](#addaction) · [isValid](#isvalid) · [conditionValid](#conditionvalid) · [actionValid](#actionvalid) · [conditionSentence](#conditionsentence) · [actionSentence](#actionsentence) · [toJSON](#tojson) · [fromJSON](#fromjson) · [toMap](#tomap) · [fromMap](#frommap)

**UXRuleVocabulary** · [addField](#addfield) · [addAction](#uxrulevocabularyaddaction) · [field](#field) · [action](#action) · [operatorsFor](#operatorsfor) · [defaultOperators](#defaultoperators) · [setName](#setname) · [operatorName](#operatorname)

**UXRuleField** · [addArgument](#addargument) · [addOperator](#addoperator) · [addChoice](#addchoice) · [setSuffix](#setsuffix)

**UXRuleActionKind** · [addArgument](#uxruleactionkindaddargument)

## UXRule

### matchAll

```c
bool matchAll
```

True: every condition must hold. False: any one is enough. A new rule matches
all.

### conditionCount

```c
i32 conditionCount(void)
```

### conditionAt

```c
UXRuleCondition* conditionAt(i32 i)
```

A condition's `field`, `op` and `value` (each a `String*`), and its arguments
(`argAt(i)`, `setArg(i, s)`, `addArg(s)`).

### addCondition

```c
UXRuleCondition* addCondition(u8* field, u8* op, u8* value)
```

Adds a condition and returns it, for its arguments: `addArg((u8*)"X-Spam")`.
A boolean field's condition takes no operator: pass nil.

### actionCount

```c
i32 actionCount(void)
```

### actionAt

```c
UXRuleAction* actionAt(i32 i)
```

An action's `action` id and its arguments (`argAt(i)`, `setArg(i, s)`).

### addAction

```c
UXRuleAction* addAction(u8* action)
```

Adds an action and returns it, for its arguments.

### isValid

```c
bool isValid(UXRuleVocabulary* v)
```

At least one condition and one action, and every line complete: its field or
action known, each argument and value complete for its kind, and an operator
the field offers.

### conditionValid

```c
bool conditionValid(UXRuleVocabulary* v, i32 i)
```

### actionValid

```c
bool actionValid(UXRuleVocabulary* v, i32 i)
```

### conditionSentence

```c
String* conditionSentence(UXRuleVocabulary* v, i32 i)
```

A condition in the vocabulary's words: "Any header X-Spam is yes", "Kiln
temperature > 1450 °C". A choice shows its name, not its id.

### actionSentence

```c
String* actionSentence(UXRuleVocabulary* v, i32 i)
```

"Move to Junk", "Reduce feed rate 12.5 t/h", "Stop kiln".

### toJSON

```c
String* toJSON(void)
```

### fromJSON

```c
static UXRule* fromJSON(String* text)
```

Nil when the text isn't JSON, or isn't a rule.

### toMap

```c
Map* toMap(void)
```

The same as `toJSON`, as Foundation objects, for an app that stores the rule
inside a larger document.

### fromMap

```c
static UXRule* fromMap(Map* m)
```

## UXRuleVocabulary

### addField

```c
UXRuleField* addField(u8* id, u8* name, i32 kind)
```

A field a condition can test. Fields appear in the editor's menu in the order
they're added.

### UXRuleVocabulary.addAction

```c
UXRuleActionKind* addAction(u8* id, u8* name)
```

An action with no argument, unless [`addArgument`](#uxruleactionkindaddargument)
gives it some.

### field

```c
UXRuleField* field(u8* id)
```

### action

```c
UXRuleActionKind* action(u8* id)
```

### operatorsFor

```c
Array* operatorsFor(UXRuleField* f)
```

The operator ids a field offers: its own, else its kind's defaults. A boolean
field has none.

### defaultOperators

```c
static Array* defaultOperators(i32 kind)
```

A kind's default operator ids (see [Value kinds](#value-kinds)), which an app
may use, replace or ignore.

### setName

```c
void setName(u8* key, u8* name)
```

Replaces the name shown for a generic id: an operator (`op.gt`), a unit
(`unit.month`), or true and false (`bool.true`, `bool.false`). This is how an
app shows them in its own language; the ids stored don't change.

### operatorName

```c
u8* operatorName(u8* op)
```

## UXRuleField

### addArgument

```c
UXRuleField* addArgument(u8* name)
UXRuleArg* addArgumentOf(i32 kind, u8* name)
```

An argument before the operator: "Any header" takes a header's name, then an
operator and a value. A field can take any number. `name` is the field's
placeholder and what a screen reader says.

### addOperator

```c
UXRuleField* addOperator(u8* id)
```

Offer this operator. Once a field names one, it offers only the ones it names,
in that order.

### addChoice

```c
UXRuleField* addChoice(u8* id, u8* name)
```

A choice for a `UX_RULE_CHOICE` field: its id is stored, its name is shown.

### setSuffix

```c
UXRuleField* setSuffix(u8* s)
```

A unit shown after the value: °C, %.

## UXRuleActionKind

### UXRuleActionKind.addArgument

```c
UXRuleArg* addArgument(i32 kind, u8* name)
```

Adds an argument and returns it, for its choices (`addChoice(id, name)`) and
unit (`setSuffix`). An action can take any number, or none.
