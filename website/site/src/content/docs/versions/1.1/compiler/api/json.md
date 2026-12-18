---
title: JSON
description: "JSON text to Foundation objects and back: Map, Array, String, Number and Null, with exact numbers and compact or indented output."
slug: versions/1.1/compiler/api/json
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

`JSON` reads JSON text into Foundation objects and writes them back
(`NSJSONSerialization` in shape). Objects become a [`Map`](/versions/1.1/compiler/api/map/),
arrays an [`Array`](/versions/1.1/compiler/api/array/), and the scalars a
[`String`](/versions/1.1/compiler/api/string/), a [`Number`](/versions/1.1/compiler/api/number/) or
[`Null`](/versions/1.1/compiler/api/null/).

```c
#import "JSON.xc"          // not in the Foundation umbrella: import it by name
```

## Overview

```c
try
    {
    Map* m = (Map*)JSON.parse(String.withCString("{\"name\":\"xc\",\"tags\":[1,2.5,true,null]}"));
    String* name = (String*)m.get(String.withCString("name"));
    Stdio.printf("%s\n", JSON.stringify(m).cString());   // {"name":"xc","tags":[1,2.5,true,null]}
    }
catch (JSONError e)
    {
    Stdio.printf("%s\n", e.message().cString());        // bad JSON at byte 12: …
    }
```

| JSON | Foundation |
|---|---|
| object | `Map` with `String` keys, in the order the text has them |
| array | `Array` |
| string | `String`, UTF-8, with `\u` escapes and surrogate pairs decoded |
| number | `Number`: an int when written without `.` or an exponent and it fits 64 bits, otherwise a double |
| `true` / `false` | [`Number.withBool`](/versions/1.1/compiler/api/number/#withbool) |
| `null` | [`Null.null()`](/versions/1.1/compiler/api/null/) |

**Numbers are exact both ways.** An integer keeps all 64 bits. A double is read
correctly rounded and written in the shortest form that reads back as the same
bits, always with a `.` or an exponent (`3.0`, `1.0e+300`), so it reads back as
a double.

**Objects** keep their keys in the order the text has them, so a parse and a
write give the members back in the same order. A key that appears twice keeps
its last value. Nesting deeper than 256 is refused.

:::note[Availability]
Every target except xt6502. [`Coder`](/versions/1.1/compiler/api/coder/) reads its archives
with the same parser.
:::

## Topics

**Reading** · [parse](#parse) · [parseData](#parsedata)

**Writing** · [stringify](#stringify) · [stringifyPretty](#stringifypretty) · [data](#data)

**Documents people edit** · [JSONSource](#jsonsource) · [JSONSource.parse](#jsonsourceparse) · [lines](#lines) · [comments](#comments) · [JSONSource.stringify](#jsonsourcestringify)

**Errors** · [JSONError](#jsonerror)

---

## Reading

### parse
```c
static Object* parse(String* text) throws
```
The value `text` holds: a `Map`, `Array`, `String`, `Number` or `Null`. Any value
may be the root, so `"42"` parses to a `Number`. Throws a
[`JSONError`](#jsonerror) for text that is not one complete JSON value.

### parseData
```c
static Object* parseData(Data* data) throws
```
The same, from UTF-8 bytes.

[↑ Topics](#topics)

## Writing

The writers accept the classes above, and write a null reference as `null`.
They throw a [`JSONError`](#jsonerror) for anything else: another class, a `Map`
key that is not a `String`, a NaN or infinite double (JSON has no spelling for
them), or a `String` that is not valid UTF-8.

### stringify
```c
static String* stringify(Object* v) throws
```
`v` as compact JSON: no spaces or newlines.

### stringifyPretty
```c
static String* stringifyPretty(Object* v) throws
```
`v` as indented JSON: two spaces a level, `"key": value`, one member or element a
line, empty containers as `{}` and `[]`, and a final newline.

```json
{
  "a": [
    1,
    2
  ],
  "b": {}
}
```

### data
```c
static Data* data(Object* v) throws
```
The compact text as UTF-8 bytes.

[↑ Topics](#topics)

## Documents people edit

### JSONSource
```c
class JSONSource
Object* value(void)
```
JSON that people and programs both edit: a settings file, a form description.
It reads what `parse` reads, plus `//` and `/* */` comments and a comma before
`]` or `}`. It keeps the line of every item, so a program can say where a
problem is, and it keeps the comments, so writing the document back after a
change does not lose them. `value` is what `parse` would have returned.

```c
JSONSource* src = JSONSource.parse(text);
Map* form = (Map*)src.value();
if (form.get(String.withCString("views")) == 0)
    Stdio.printf("line %u: no views\n", src.line((Object*)form));
form.set(String.withCString("title"), (Object*)String.withCString("Pairing"));
Files.writeText(path, src.stringify((Object*)form));   // the comments are still there
```

A key that appears twice in one object is an error here, not the last value
winning: in a file people edit it is almost always a mistake.

### JSONSource.parse
```c
static JSONSource* parse(String* text) throws
static JSONSource* parseData(Data* data) throws
```
Read `text`, or UTF-8 bytes. Errors give the line, as in
`bad JSON at line 3: expected a value`.

### lines
```c
u32 line(Object* container)
u32 lineOf(Object* container, u32 index)
u32 lineOfKey(Map* m, String* key)
```
Where a `Map` or `Array` from `value` starts, where its item at `index` is, and
where a `Map`'s member is: 1-based, and for a member the line its key is on.
`0` for a container that was not read from this source, or an index or key it
did not have.

### comments
```c
String* commentAtStart(void)
String* commentBefore(Object* container, u32 index)
String* commentBeforeKey(Map* m, String* key)
String* commentAtEnd(Object* container)
```
The comments before the document, before an item, before a member, and after a
container's last item. Each is the comment text as written, `//` or `/* */`
included, several comments one to a line; `""` for none. The later lines of a
`/* */` comment are kept relative to the column it starts in.

### JSONSource.stringify
```c
String* stringify(Object* v) throws
```
`v` written as [`stringifyPretty`](#stringifypretty) writes it, with the
comments this source read put back: a `Map`'s before the member they were
before, wherever it is now; an `Array`'s by position. `Map`s and `Array`s made
after reading have none. Writing what this wrote, read again, gives the same
text. Numbers come back in JSON's shortest form, so `0.50` is written `0.5`.

```c
// the form
{
  /* the views,
     top to bottom */
  "views": [
    { "id": "title" }
  ]
}
```
is written back as

```c
// the form
{
  /* the views,
     top to bottom */
  "views": [
    {
      "id": "title"
    }
  ]
}
```

[↑ Topics](#topics)

## Errors

### JSONError
```c
class JSONError <Error>
String* message(void)
```
What the methods throw. A parse error gives the byte offset where reading
stopped, as in `bad JSON at byte 4: unterminated array` (a `JSONSource` error
gives the line instead); a write error names
what could not be written, as in `JSON: a Set cannot be written as JSON`.

[↑ Topics](#topics)
