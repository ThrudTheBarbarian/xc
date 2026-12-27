---
title: Modules & shared libraries
description: Building an xcc shared library with --emit-lib, importing it with #import <Lib>, what crosses the interface, and how globals cross it.
---

On every target with a dynamic loader (the native hosts `arm64`, `x86_64`, `win64`, and
**arm9** under XTOS), a program can be split into a **shared library** and its clients. The
library is a real `.dylib` / `.so` / `.dll`. The client is type-checked against the actual
binary, not against a header that might have drifted from it.

```bash
# build the library (native host — add -A arm9 etc. to cross-compile)
xcc --emit-lib -o libXtg.dylib xtg.xc

# build a client against it
xcc -L . -o app app.xc
```

`--emit-lib` also writes a sibling `.xtc.iface` describing the classes, protocols, structs
and enums the library exports, which `#import <Lib>` reads. The 6502 and m68k targets
have no dynamic loader and remain whole-program.

`#import <Lib>` looks for `libLib` with the target's extension in each `-L` directory, then
in the third-party tree, and `#use <Lib>` does the same and also promotes the static methods
of a class named `Lib`. [Preprocessor → Where it looks](/compiler/language/preprocessor/#where-it-looks)
gives the full search order.

```c
#import <Xtg>          // resolves to libXtg.so on the -L search path

i16 main(void)
{
    XGButton* b = new XGButton();   // a class from the library
    b.setAction(&onClick);          // …taking a bound method from HERE
    return 0;
}
```

## The interface travels with the binary

`--emit-lib` embeds a description of the library's public API in the `.so` itself (an
`.xtc.iface` section), and `#import <Lib>` reads it back. There is no header file to keep in
sync: the types you compile against are the types the library was built with.

## A library of another layout does not load

A client calls a library's classes through the method slots its compiler numbered, so the
two must agree on how classes are laid out. Each library defines a symbol naming the layout
its compiler uses, `__xcc_class_abi_2_<id>`, where the id is the library's name as
it was built (`libXtg.dylib` gives `Xtg`, `libtls-1-1.dylib` gives `tls_1_1`) and is recorded
in its interface. Every program or library that imports it refers to that symbol, so the
loader refuses, naming the symbol, a library built with another layout, or a different
library put in its place. Renaming the file does not matter, since the id travels inside it;
two different libraries built under the same name would have the same id, and could stand in
for each other.

A library whose interface names no layout was built by an older xcc, and a program that
imports it is refused when it is built: rebuild the library with the same compiler.

Each class is checked too. A library defines a symbol for every class it exports,
`__xcc_class_layout_<name>_<hash>`, where the hash covers the class's fields (names and
types, in order), its methods in order with their parameter and result types, which fix
its method slots, and its parent's name, so a class has one check wherever it is read from.
A program refers to the symbol of each library class it names (one it creates, subclasses,
or reaches the fields or methods of) and of each of that class's ancestors, in whichever
library defines them, since a parent's layout fixes where its subclasses' fields go. When a newer
build of the library changes such a class, the loader refuses the program, naming the
symbol, instead of letting it reach the class through the old layout. A change to a class
the program does not use breaks nothing.

## What crosses the boundary

A library can export:

| | |
|---|---|
| **classes** | with inheritance, static methods, and virtual dispatch, including the library calling back into a client subclass |
| **protocols** | with working dispatch across the `.so` (see below) |
| **structs** | by value, in and out of a library method |
| **enums** | both the constants and the type name |
| **free functions**, **typedefs** | |
| **`weak:` fields** | object references; a `callback` field is already non-owning |
| **bound methods** (`callback`) | widened plain functions and bound `&obj.method` alike |
| **blocks** | as parameters, results and fields, including a block that takes a block |
| **C types from another library** | by reference, not by copy (see below) |
| **access levels** | each member's `internal`, `protected` or `private` (see below) |

### Access levels across a `.so`

The interface records each class member's [access level](/compiler/language/classes/#access-levels).
A client may use `public` members, and `protected` ones from a subclass of its own; it is refused
`internal` and `private` ones by name. Those fields still appear in the interface with their
offsets, because a client needs the whole layout to subclass the class, hold an instance by value
or read its public fields. A `readonly` field reads as a plain field and is written only by the
library's own class. A library built before access levels records none, and every member is
`public`.

### Protocols across a `.so`

A protocol method's dispatch index is its position in the protocol's own declaration, so
every module derives it identically without coordination. The protocol's identity is a
hash of its name, a value and not an address.

Two libraries built independently, neither importing the other, have no way to agree on a
shared slot number, and they do not need one. A class conforming to a protocol from each
dispatches correctly through both.

### C types come by reference

A binding library, one that exposes a C library, has a problem to solve. If `libXtg`
exposes GEM's `OBJECT`, that type belongs to **libGEM**, not to Xtg, so Xtg does not
describe it.

The interface records only where the type lives (`"cImports": ["GEM"]`), and the client
re-imports the same `libGEM.so` through the same DWARF reader, so there is one source of
truth. Copying the layout would let two libraries silently disagree about `OBJECT` after a
header change. A layout disagreement across a `.so` is the worst failure there is, because
nothing type-checks it and nothing reports it.

The client does not need to know: importing `libXtg` pulls in `libGEM`.

## A library's standard-library classes are the program's

A library carries the standard-library files it uses, compiled into it, and provides
them: its interface declares their classes, and a program that imports the library uses
the library's copy instead of compiling its own. There is one copy of each class per
process, code and state. `RunLoop.main()`, `NotificationCenter.shared()`, `Null.null()`,
`CoderDeflate`'s tables and every other global or static the standard library keeps are
the library's in the program too. A program can `post()` to `RunLoop.main()` and have
the library's loop run it.

It does not matter where the program imports such a file, above or below the library.
The program compiles none of it.

The standard-library files that libRuntime carries (`Data`, `Number`, `Set`, `Thread`
and others) belong to libRuntime, not to the library. They, the prelude, and
`ParSoftFloat.xc` and `Url.xc` are compiled into each image, and their state is shared
across a library boundary instead. A library exports that state, and the program refers to it. The
interface records a hash of each of those files, and the classes and protocols each one
declares.

A library built from other sources of one of them, by another compiler version or from
an edited standard library, still links when the file declares the same things in both:
the same classes with the same fields, parents and protocols, and the same methods with
the same types, in the same order. The program then uses the library's copy of that
file's classes, code and state, as it does for a file the library provides. An edit to a
method's body, or a comment, changes nothing a program sees. Free functions in an edited
standard file stay each image's own.

When the declarations differ, the program takes the file from the library as it takes a
file the library provides. It compiles none of that file, and sees the library's
declarations of it: its classes, protocols, functions, types and `#define`s, as the
library was built with them. A change of signature, a new method or a field added to a
class then links too, and the program runs on the library's code and layouts. A program
that calls a method the library's copy does not have, or calls one with the old types,
gets the error it would get compiling against that library's source.

`ParSoftFloat.xc` and `Url.xc` are the exception: a program compiles them from source
(a GPU kernel inlines `ParSoftFloat.xc`), so one whose declarations differ from the
library's is refused, naming the file and the first difference:

```
xcc: error: libSsLib.dylib was built from a different Url.xc than this xcc's, and Url's methods differ from libSsLib.dylib's at Url.query, so a program cannot use it: rebuild it with this xcc
```

Rebuild the library with the compiler that builds the program. A library built by an
earlier xcc does not record the declarations, and a program whose declarations differ
from it is refused as before.

A program takes a class from the first library it imports that provides it. If it imports
two libraries built independently that both use, say, `Deflate.xc`, each library still
has its own copy of the code inside it. On arm64 macOS and iOS, x86-64 and arm64 Linux,
Android, win64 and wasm32, the two share the file's state: its class tables, statics and singletons are
the first library's, so an object made in one passes a cast in the other, and
`NotificationCenter.shared()` is one object. A virtual call reaches the shared class's
methods; a direct call, or a free function, runs the calling library's own code. On other
targets each library keeps its own state, too. A program that loads plugins and its
plugins share the state of the files libRuntime carries (see [Plugin](/compiler/api/plugin/)).

### What a client sees of them

A library's standard-library classes are its own business unless its public API names
them. A client sees one of them only when:

- the library's own declarations name it, as a superclass, protocol, field, parameter or
  result, directly or through another class they name; or
- the client imports that file itself (`#import "Sort.xc"`), or a file that imports it.
  It then uses the library's copy, as above.

Any other class stays out of the client's scope. A client that names one without importing
its file is told which file to import:

```
error: Undefined identifier 'Sort': Sort is in Sort.xc, which libStpLib uses privately; #import "Sort.xc" to use it here
```

So a client can also have a class of its own with the same name. A library that sorts with `Sort` inside does not stop its client
from writing a `Sort` class: each calls its own. A class the library's API does name is
the library's in the client too, and a client class of that name is refused, naming the
library:

```
error: Redefinition of class 'Sort' (declared by libStpPub.dylib)
```

The same holds for the library's functions, structs, enums and typedefs from those files.
This is about the files a library makes its own. The classes of the files libRuntime
carries, of the prelude, and of `ParSoftFloat.xc` and `Url.xc` are in every client's
scope: they are libRuntime's, or compiled into the client.

### A library's own private files

`--private <dir>` (with `--emit-lib`) treats the library's own files under `<dir>` the
same way: their declarations stay out of a client's scope unless the library's API names
them. A library whose API is `PvCount`, built over a directory of helper classes,

```bash
xcc --emit-lib -I pvpriv --private pvpriv -o libPvLib.dylib pvlib.xc
```

leaves its client free to declare its own `Token` and `Node`; a client that names the
library's is told:

```
error: Unknown type 'Token': Token is private to libPvLib
```

A method that names a private class in its signature makes the class visible, as above:
keep helpers whose signatures name them under a private directory too.

## A library's `#define`s

A library's interface carries the `#define`s its own files make, object-like and
function-like. `#import <Lib>` defines each one the program has not defined itself, as an
`#import` of the library's source would, so they work in `#if` too:

```c
#import <MyLib>        // MyLib's own source says #define MYLIB_LEVEL 3

#if MYLIB_LEVEL >= 3
...
#endif
```

Only the library's own macros travel: not the standard library's, not those given with
`-D`, and not those of another library it imports.

## Globals across modules

A library's **public globals** cross its interface: every global at the top level of the
library's own files that is not `static`. The library exports each one, and a client that
imports the library names it directly, with no declaration of its own:

```c
// in the library
u16 gCounter;                 // public: in the interface
static u16 gScratch;          // the library's own: not exported, not in the interface
void bump(void) { gCounter = gCounter + 1; }

// in a client
#import <Counter>

i16 main(void)
{
    gCounter = 10;   // the app writes it…
    bump();          // …the library increments it…
    return gCounter; // …and both see the same variable. 11.
}
```

The client reaches the library's variable itself, on every target: through the global
offset table on macOS, Linux, iOS and Android, through the import table on Windows, and as
an import from the library's module on wasm32.

A client may still declare one of them `extern`, as before; the declaration must give the
library's type. Another type is an error that names it (*"'gCounter' is a u16 in
libCounter.dylib; this declares it a u32"*), and so is a definition of the same name
(*"'gCounter' is a global of libCounter.dylib; this defines it again"*): either would be a
second variable the library never sees.

`extern` also names a global that lives in a module with no xc interface, such as a C
library or an object file:

```c
extern u16 gTicks;            // DEFINED elsewhere; reserve no storage here
```

Without `extern`, a plain declaration defines a variable of the client's own. `extern`
globals may not have an initialiser, because the defining module owns it.

### The load-time check

Each public global carries a check. The library defines a symbol for it named with a hash
of its type, `__xcc_global_abi_<name>_<hash>`, and a client that names the global refers to
that symbol. When a newer build of the library changes the global's type, the loader
refuses a client built against the old one, naming the symbol, instead of letting it read
the variable with the wrong size. A change to a global that a client does not name breaks
nothing.

### Accessors

An accessor, a static method on the class the state belongs to, is still often the better
contract: the library can create the value on first use, check it, or move it, without
breaking its clients.

```c
#use <UXKit>

UXApplication* app = UXApplication.shared();
UXPasteboard* pb = UXPasteboard.general();
```

## Importing a C library

`#import <Foo>` also works for a plain C `.so`. It has no `.xtc.iface`, so xcc reads its
**DWARF** instead and brings in its functions, its types and its enum constants:

```c
#import <GEM>

if (obj.ob_state == OS_DISABLED) { … }     // OS_DISABLED comes from the .so
```

:::caution[Build the C library with `-fno-eliminate-unused-debug-types`]
gcc's `-feliminate-unused-debug-types` is on by default, and using an enumerator does not
count as using the enum type. A header that declares its constants in an enum whose type is
never named (most of them) loses every constant from its DWARF.

One flag on the C library's build brings them all back, at zero runtime cost (only debug
sections grow, and they are not loaded):

```make
CFLAGS += -g -fno-eliminate-unused-debug-types
```
:::

## Windows DLLs

On `win64`, `--emit-lib` writes a DLL, and `#import <Lib>` finds `libLib.dll` on the `-L`
path:

```bash
xcc -A win64 --emit-lib -o libXtg.dll xtg.xc
xcc -A win64 -L . -o app.exe app.xc
```

- **No import library.** The client links against the DLL itself: `xcc` reads the DLL's
  export table. Keep the DLL beside the program (or on `PATH`) when it runs.
- **Every public symbol is exported**, and the interface rides in the DLL as an
  `xtciface` section.
- **One heap.** The program and every DLL allocate from the process heap, so an object may
  be created in one image and released in another.
- **Load-time code runs in dependency order.** A library's load-time constructors run from
  its `DllMain`, after those of the DLLs it imports and before the program's.

## Limits

- **6502 and m68k are whole-program.** They have no dynamic loader, so `--emit-lib` does
  not apply there.
- **No limit on exported symbols.** The Mach-O export trie is a real prefix tree, so a
  macOS dylib exports as many symbols as an ELF or PE library does.
- **A library and its dependencies compose**, transitively. Two libraries built without
  knowledge of each other also compose, which is what the protocol design above provides.
