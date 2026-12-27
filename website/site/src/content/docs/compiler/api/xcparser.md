---
title: XcParser
description: "xcc's own lexer, preprocessor and parser as a library: parse xc source into a tree with stable kind names, for interpreters, formatters, linters and editors written in xc. A complete reference."
---

`libXcParser` is xcc's own lexer, preprocessor and parser as a library. A tool
written in xc (an interpreter, a formatter, a linter, an editor's outline) gets
the same tree the compiler parses, through a small API whose names stay stable.

```c
#import <XcParser>
```

The library ships beside libRuntime for each target xcc builds libraries for, so
the import needs no `-L`. Nothing else of the compiler comes with it: a program that
imports it may have its own `Node`, `Token` or `Parser` classes.

The library reads no file and opens no connection. The caller passes the text; an
`#import` asks the caller for the text of the file it names, or is an error. Nothing
is kept between calls.

## Overview

```c
#import "Stdio.xc"
#import <XcParser>

void show(XcNode* n, u32 depth)
{
    for (u32 i = 0; i < depth; i++) Stdio.printf("  ");
    Stdio.printf("%s", n.kind().cString());
    if (n.name() != nil) Stdio.printf(" %s", n.name().cString());
    Stdio.printf(" @%lu:%lu\n", n.line(), n.column());
    XcNode* c = n.slot(String.withCString("cond"));
    if (c != nil) show(c, depth + 1);
    Array* kids = n.children();
    for (u32 i = 0; i < kids.count(); i++) show((XcNode*)kids.get(i), depth + 1);
}

i32 main(void)
{
    XcParse* p = XcParser.parse(String.withCString("i32 f(i32 a) { return a + 1; }\n"),
                                String.withCString("f.xc"));
    show(p.root(), 0);
    return p.ok() ? 0 : 1;
}
```

```
program @1:1
  function f @1:1
    parameter a @1:7
```

The function's body is its `body` slot, and the return value the `return` node's
`value` slot: the tree has **slots** for the fixed parts of a node and **children** for
its list.

## XcParser

| Method | What it does |
|--------|--------------|
| `static XcParse* parse(String* text, String* fileName)` | The tree of `text`. No preprocessing: a `#` line is a diagnostic. `fileName` is the name positions and diagnostics give. |
| `static XcParse* parseWithTypes(String* text, String* fileName, Array* typeNames)` | The same, knowing the names in `typeNames` (Strings) as types, as if an import declared them. |
| `static Array* tokenize(String* text, String* fileName)` | The tokens of `text`, as `XcToken`s, the end of the text left out. |
| `static XcPreprocessed* preprocess(String* text, String* fileName, Map* defines)` | `text` with its `#define`s, `#if`s and macros worked out, and `defines` (name to value, as `-D` gives them) defined first. An `#import` is an error. |
| `static XcPreprocessed* preprocessWith(String* text, String* fileName, Map* defines, XcImportResolver* resolver)` | The same, taking the text of each `#import` from `resolver`. |

A parse knows a name as a type when the text declares it (`class Point`, a
`typedef`, an `enum`), or when it is `Object` or `String`. A type the text uses but
neither declares nor imports reads as a value, so `Point* p = q;` is then a product.
Preprocess with a resolver first, so the imported declarations come with the text, or
name the types in `parseWithTypes`.

## XcParse

| Method | What it gives |
|--------|---------------|
| `XcNode* root(void)` | The tree: a `program` node, even when there are errors. |
| `Array* diagnostics(void)` | The lexer's and the parser's messages, as `XcDiagnostic`s. |
| `bool ok(void)` | `true` when none of them is an error. |
| `String* json(String* file)` | The tree and the diagnostics as JSON, the form `xcc --emit-ast` writes, keeping only the declarations from `file` (all of them when `nil`). |

## XcPreprocessed

| Method | What it gives |
|--------|---------------|
| `String* text(void)` | The preprocessed text, ready for `XcParser.parse`. `#line` markers keep the positions in the files it came from. |
| `Array* diagnostics(void)` | The preprocessor's messages. |
| `bool ok(void)` | `true` when none is an error. |

## XcImportResolver

```c
protocol XcImportResolver
    {
    String* sourceFor(String* importName, String* fromFile);
    }
```

`importName` is the name between the quotes or angle brackets, `fromFile` the file the
import is in. Return the file's text, or `nil` when there is none (an error at the
import). A file imported twice is read once.

## XcNode

| Method | What it gives |
|--------|---------------|
| `String* kind(void)` | Its kind, from the table below. |
| `u32 line(void)`, `u32 column(void)` | Where it starts, from 1: a statement's first token, an expression's operator or first token. |
| `String* file(void)` | The file it came from: `parse`'s file name, or the file a `#line` names. |
| `String* name(void)` | A name: an identifier, a declaration's, a member's, a called function's or method's. `nil` when it has none. |
| `String* op(void)` | An operator's spelling: `+`, `+=`, `!`, `++`. `nil` when it is not an operator. |
| `String* type(void)` | A declaration's type as declared (`i32`, `String*`, `i32[3]`), a function's or method's result type, a cast's type. `f32` and `f64` read as `float` and `double`, which they are. |
| `String* text(void)` | A string literal's text, escapes resolved, or a character's. |
| `i64 number(void)` | An `int` literal's value, a `char`'s code, a `bool`'s 0 or 1. |
| `f64 real(void)` | A `float` literal's value. |
| `bool flag(String* name)` | A qualifier: `static`, `varargs`, `throws`, `extern`, `volatile`, `global`. |
| `XcNode* slot(String* name)` | A fixed part, by name (below), or `nil`. |
| `Array* children(void)` | Its list: a block's statements, a call's arguments, an array's elements, a function's parameters, a class's members, the program's declarations. |
| `String* json(void)` | It and all below it as JSON. |

Methods whose names start with an underscore are the library's own and not part of
its API.

### Kinds and slots

| Kind | Slots | Children |
|------|-------|----------|
| `program` | | declarations |
| `function`, `method` | `body` | parameters |
| `class`, `protocol`, `struct`, `enum` | | members |
| `variable` | `init` | |
| `parameter`, `typedef`, `enum-member`, `use` | | |
| `block` | | statements |
| `expression` | `value` | |
| `if` | `cond`, `then`, `else` | |
| `while` | `cond`, `body` | |
| `for` | `init`, `cond`, `step`, `body` | |
| `for-in` | | the variable, the collection, the body |
| `return`, `throw` | `value` | |
| `break`, `continue`, `goto`, `label` | | |
| `switch`, `case`, `try`, `catch`, `defer`, `delete`, `tuple-assign` | | what they hold |
| `par`, `par-reduce`, `asm`, `asm-line` | | what they hold |
| `assign` | `target`, `value` | |
| `binary` | `left`, `right` | |
| `unary`, `postfix` | `operand` | |
| `ternary` | `cond`, `then`, `else` | |
| `call` | | arguments |
| `method-call` | `receiver` | arguments |
| `member` | `receiver` | |
| `subscript` | `receiver`, `index` | |
| `cast` | `value` | |
| `int`, `float`, `string`, `char`, `bool`, `nil` | | |
| `identifier` | | |
| `array` | | elements: a brace list, `{1, 2, 3}` |
| `new`, `sizeof`, `slice`, `range` | | what they hold |
| `other` | | what it holds |

A loop over a range, `for (u32 i in 0..n)`, reads as the `for` it means: its `init`
declares `i`, its `cond` is `i < n`, its `step` adds one. A loop over a collection is a
`for-in`.

## XcToken

| Method | What it gives |
|--------|---------------|
| `String* kind(void)` | `identifier`, `int`, `float`, `char`, `string`, or the keyword or punctuation itself (`if`, `{`, `+=`). |
| `String* text(void)` | Its text. |
| `i64 number(void)`, `f64 real(void)` | A number's value. |
| `u32 line(void)`, `u32 column(void)` | Where it starts. |

## XcDiagnostic

| Method | What it gives |
|--------|---------------|
| `String* message(void)` | The message, as xcc prints it. |
| `u32 line(void)`, `u32 column(void)` | Where it is (0 when unknown). |
| `bool isError(void)` | An error, or a warning. |

## Stability

Within a major version of xcc, the kind, slot and flag names keep their meaning, and
new ones are only added. A tool should treat a kind it does not know as `other`, and
should not depend on the order of a node's slots in JSON.

## `xcc --emit-ast`

`xcc --emit-ast file.xc` writes the same tree as JSON, to `-o` or to standard output,
and stops. It takes the compile's own options, so imports are found as a compile finds
them and their types read as types, and it keeps only the declarations from
`file.xc`:

```json
{"ast":{"kind":"program","line":1,"column":1,"children":[
  {"kind":"function","line":1,"column":1,"name":"f","type":"i32",
   "slots":{"body":{"kind":"block","line":1,"column":14,"children":[...]}},
   "children":[{"kind":"parameter","line":1,"column":7,"name":"a","type":"i32"}]}]},
 "diagnostics":[]}
```

A string that is not UTF-8 (a `"\xe9"` escape) appears as `"bytes"`, its bytes in hex,
in place of `"text"`. The exit status is 1 when a diagnostic is an error.

## Licence

The library and the files it is built from are GPLv3 with the GCC Runtime Library
Exception, as the standard library is: a program that links it is yours to license
as you like. See `LICENSING.md`.
