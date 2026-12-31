---
title: Classes
description: Class declaration, instance and stack allocation, methods, init/dealloc, properties, static methods.
---

A class is a struct with state and behaviour: instance variables (ivars), methods, optional static methods, an `init` constructor, and a `dealloc` destructor. By convention each class lives in its own file named `<classname>.xc`, so `#import "Foo.xc"` resolves it. The compiler does **not** enforce this: a single file may hold several classes, and the filename need not match the class name.

```c
class Gfx {
    u8 red;
    u8 green;
    u8 blue;

    void hLine(u16 x, u8 y, u8 len) {
        // …
    }
}
```

## Two ways to allocate

Choose the form that fits the lifetime. The syntax tells the compiler everything it needs.

Below, the **enclosing scope** of a declaration is the `{ }` block that contains it, usually a function body, a loop body, or a branch of an `if` or `switch`. When the closing brace executes, the variable goes out of scope: its storage is no longer live, and under default ARC any heap reference it held is released.

### Stack instance

```c
MyClass mine;          // zero-filled, init() runs, dealloc() runs at scope exit
```

A bare `MyClass mine;` allocates the instance in the enclosing scope's local
storage. It is zero-filled on entry to the scope, the parameterless `init()`
(if present) runs automatically, and the bytes are reused when the scope
closes. It does **not touch the heap** unless its address is taken (see
below), so it is safe to declare inside a loop body; the same storage serves
every iteration.

A stack instance owns the objects its ivars refer to, as a heap instance does.
When it goes out of scope (the end of the block, each loop iteration, or a
`return`, `break`, `continue` or `goto` out of the block), its class's
`dealloc()` runs on it and its strong ivars are released.

- `MyClass b = a;` and `b = a;` copy `a`. How the copy is made depends on the
  class, as described in [Copying a stack instance](#copying-a-stack-instance).
  `b = a;` runs `dealloc()` on the instance `b` held once the copy is made.
- A stack instance, a by-value parameter or a global instance cannot take a
  reference: `b = new MyClass();` and `b = p;` with `p` a `MyClass*` are
  compile errors. Declare `MyClass* b` to hold a reference, or copy the object
  in with `b = *p;`.
- A parameter that takes a class by value (`void f(MyClass b)`) is always the
  callee's own copy: storing to its fields, calling its methods or assigning
  it leaves the caller's instance unchanged. A parameter the function only
  reads uses the caller's instance and makes no copy. One the function may
  change is copied on entry as `MyClass c = b;` copies, and like that copy it
  is torn down when the function returns, so its `dealloc()` runs then.
- A function that returns its own stack instance by value moves it to the
  caller: the references are not retained again, and the callee does not
  release them. Returning a parameter, or a local whose address is taken,
  returns a copy.
- A returned instance that is not stored (`make().n`) is torn down at the end
  of the statement.
- A copy of a subclass instance into a superclass value is a compile error,
  whether it is an initialiser, an assignment, a `return` or a by-value
  argument, because the copy would keep only the superclass's ivars. Use the
  subclass's type, or a pointer of the superclass's type.

#### Copying a stack instance

`MyClass b = a;`, `b = a;`, a by-value parameter the function may change, and a
by-value return that is not a move each copy an instance. The class decides
how:

- **The class, or an ancestor, implements `Copying`.** The copy calls
  `a.copy()` and moves the result into `b`. The heap instance `copy()` returned
  is freed without running its `dealloc()`, since what it held now belongs to
  `b`. Each instance runs `init()` (inside `copy()`) and `dealloc()` once.
  `Array`, `String`, `Map`, `Set`, `Data`, `Bag` and `BinaryHeap` implement
  `Copying`, so a copy of one has its own buffer.
- **No `Copying`, and the class holds a raw pointer** (a `pointer`, a `T*` of a
  type that is not a class, or one inside a struct or instance it holds by
  value): the copy is a compile error, because the two instances would share
  what the pointer points at and both would free it. Implement `Copying`, or
  use a reference: `MyClass* b = &a;`.
- **No `Copying`, and only scalar and object fields:** the copy is made field
  by field, retaining each object. `init()` does not run for the copy, but
  `dealloc()` runs for both, so a class that declares either gets a
  `value-copy` warning. A class that declares neither is copied silently.

When `copy()` is inherited from an ancestor, it builds an instance of the
ancestor. The copy takes the ancestor's fields from it and copies the fields
the subclass adds from `a`, retaining their objects. A raw pointer among the
fields the subclass adds is a compile error: override `copy()` in the subclass.

A tensor copy is another view of the same storage. Tensors are not affected by
these rules.

A local array of class instances (`MyClass arr[4];`) is not supported. Declare
an array of references (`MyClass* arr[4];`) instead.

A reference to an instance held by value is always written with `&`. Using
`mine` itself where a `MyClass*` is expected is a compile error: `MyClass* p =
mine;`, `p = mine;`, a field or array element assigned `mine`, `mine` passed to
a `MyClass*` parameter, and `return mine;` from a function that returns
`MyClass*`. Write `&mine` for a local or a global instance, and `&owner.part`
for an instance held inside another class instance (below). A by-value
parameter has no address a reference can hold: copy it into a local and take
the local's address.

A local stack instance whose address is taken moves to the heap. If `&mine`
appears anywhere in the function, `mine` is allocated as an ordinary
reference-counted object instead of in local storage, and the variable holds a
strong reference to it. The reference is released when the variable goes out of
scope, so `dealloc()` still runs there unless something else holds the
instance:

- `&mine` can go into a strong or `weak:` pointer, a field, a global, a
  container, a strong parameter or a return value. The instance lives as long
  as anything holds it.
- A `weak:` pointer to it is cleared when the last strong reference goes, as
  for any heap object.
- `mine` keeps its value semantics. Member access, method calls,
  `MyClass b = mine;` and `mine = b;` behave as for any stack instance.

The instance moves only when the target has a heap, which every current target
has. On a target built without one, `&mine` is a compile error.

A class instance held by value inside another class instance can be held by a
strong or `weak:` pointer: `Part* p = &owner.part;`. A reference to the inner
instance counts the object it is inside, so that object lives while any
reference to one of its parts does, and its `dealloc()` runs once, when the
last reference to it or to any part goes. This works at any depth
(`&owner.mid.part`), from:

- a reference to a heap object (`&o.part` with `o` a `MyClass*`);
- `self` inside a method (`&self.part`, or `&part` alone);
- a local stack instance, which moves to the heap as `&mine` moves it;
- a global instance, whose count is immortal.

Each instance held by value inside a class takes 8 bytes more than the
instance itself: the header that points it at its owner.

An element of an array of instances made with `new` can be held the same way
on every target: `Cell* c = &cells[3];`
keeps the whole array alive, and its elements' `dealloc()` runs when the last
reference to the array or to any element goes. Element 0's address is the
array's own. A cast of the reference to a raw pointer or an integer gives the
element's plain address. Under `-fbounds-check`, a subscript of such a
reference is checked against the whole array. These arrays come from a
reserved region of memory; one too large for what is left of it is made as
an ordinary array and works as any other, but taking `&cells[i]` of it stops
the program with a message saying so (on xt6502, which has no console of
its own, with status 134). On arm9, m68k and xt6502 only a program that takes
`&cells[i]` somewhere uses that region and its test in retain and release; any
other program's arrays and counting are unchanged.

A strong pointer cannot hold the address of:

- an instance inside a `struct` (`&s.part`): a struct has no count;
- an instance inside a by-value parameter (`&param.part`): the parameter
  cannot move to the heap;
- an element of a local or global array of instances (`&arr[i]`), or of a
  heap array where that is not available yet (above).

Copy the member or the element out (`Part c = s.part;`), copy the parameter
into a local, or allocate the instance with `new`.

Where local storage lives depends on the target. It matters only when you are
counting bytes:

| Target | A stack instance lives in |
|---|---|
| `arm64`, `x86_64`, `win64`, `arm9`, `m68k` | the function's stack frame, like any other local |
| `xt6502` | the SP-relative frame, with small hot ivars promoted into zero page where they fit |

The semantics are the same on every target. The practical difference is scale:
on xt6502 a large stack instance competes for a scarce resource, so a class
with many ivars often belongs on the heap. On the register machines a stack
frame is cheap.

### Global instance

```c
MyClass shared;        // at file scope: set up before main, never torn down
```

A bare `MyClass shared;` at file scope is an instance that lives for the whole
run. Its storage is in the program's data, zero-filled, and it is set up before
`main` runs: its vtable is set, the instances it holds by value are set up, and
its parameterless `init()` runs. Global instances are set up in declaration
order, together with the globals whose initialisers run at startup. In a library
they are set up when the library loads, before the program's `main`. In an object
built with `-c`, they are set up before `main` and before the program's own, one
object after another in link order.

A global instance is never torn down: its `dealloc()` does not run at exit, and
the objects its ivars refer to stay referenced.

It has the same header as a heap instance, with a reference count that never
reaches zero, so `&shared` is a reference like any other. It can go into a
strong or `weak:` pointer, a field, a container or a strong parameter; retaining
and releasing it has no effect on its lifetime, and a `weak:` pointer to it is
never cleared. Member access, method calls with virtual dispatch,
`MyClass b = shared;` and `shared = b;` behave as for a stack instance. C code
sees the global's symbol as the address of its fields, as for a reference to a
heap instance.

A global array of class instances (`MyClass all[4];`) is not supported. Declare
an array of references (`MyClass* all[4];`) instead.

### Heap instance

```c
MyClass* mine = new MyClass();
```

This allocates on the heap and returns a pointer to a block whose **reference count is 1**. The variable holding the pointer owns that reference. When its scope exits, the compiler emits a `release`. If that release drops the refcount to zero, the block's `dealloc()` runs and the bytes return to the free list. You write `new MyClass()` and ARC handles the lifecycle.

Use this form when the instance must outlive the scope that created it. The full lifecycle is on [Heap, ARC & weak refs](/compiler/language/memory/).

### An instance inside another

```c
class Inner { i32 v; }
class Outer {
    Inner  inner;      // an instance, laid out inside each Outer
    Inner* other;      // a reference to an instance somewhere else
}
```

An ivar whose type names a class without `*` holds an instance of that class
inside its owner, as a struct member is held. It follows its owner, whether
the owner is a stack instance or a heap instance:

- When the owner is created, the member is zero-filled and its own
  parameterless `init()` runs, before the owner's.
- When the owner comes apart, the owner's `dealloc()` runs the member's.
- Copying the owner copies the member, retaining each object it refers to. A
  raw pointer in the member counts as one in the owner, so an owner without
  `Copying` that holds such a member cannot be copied.
- `o.inner = x;` copies `x` into the member, as `b = a;` does for a stack
  instance, and `Inner c = o.inner;` copies the member out.
- `o.inner` used as a value, for a member access or a method call, is the
  member itself, so `o.inner.v = 5;` changes `o`.

A class cannot hold an instance of itself this way, directly or through
another class, because it would have no size. Use a pointer (`Node* next;`)
for that.

### Parameterised construction

Both forms accept an argument list, which is dispatched to a matching `init(...)` on the class. A class may declare several `init` overloads with different parameter types; the compiler picks the one whose signature matches the call.

```c
class Sprite {
    u16 x;
    u16 y;
    u8  tint;

    void init(void)                       { x = 0;   y = 0;   tint = 0; }
    void init(u16 px, u16 py)             { x = px;  y = py;  tint = 0; }
    void init(u16 px, u16 py, u8 t)       { x = px;  y = py;  tint = t; }
}

void main(void) {
    Sprite  origin;                       // stack, init()        → (0, 0, tint 0)
    Sprite  ship(160, 96);                // stack, init(160, 96) → (160, 96, tint 0)
    Sprite* boss = new Sprite(80, 40, 7); // heap,  init(80, 40, 7)
}
```

The matching overload must exist: `Sprite ship(160, 96);` against a `Sprite` that only declares `init(void)` is a compile-time error. See [Functions → Function overloading](/compiler/language/functions/#function-overloading) for the general resolution rules.

## Methods

Methods are declared inside the class body. The receiver `self` is implicit:

```c
class Counter {
    u16 n;

    void init(void)    { n = 0; }
    void tick(void)    { n = n + 1; }
    u16  value(void)   { return n; }
}

void main(void) {
    Counter c;
    c.tick();
    c.tick();
    Stdio.printInt(c.value());      // 2
}
```

The method receiver is a pointer behind the scenes, whether the instance is on the stack or the heap, so dot-syntax calls (`c.tick()`) read the same for both.

A class may overload a method name with different parameter types, but defining one method twice with the same parameter types is an error at the second definition, naming the first.

Inside a method, a bare name is looked up as a local or parameter first, then as a field of the class (its own or inherited), then as a global, whichever way it is used: read, written, through `&`, subscripted or incremented.

## Constructors: `init`

Any method named `init` whose signature matches the construction arguments is the constructor. xcc supports multiple `init` overloads through the same parameter-type overloading as ordinary functions:

```c
class Sprite {
    u16 x; u16 y;

    void init(void)              { x = 0;  y = 0;  }
    void init(u16 px, u16 py)    { x = px; y = py; }
}
```

`Sprite a;` calls `init()`; `Sprite b(160, 96);` calls `init(160, 96)`.

xcc has **no operator overloading**, only method overloading.

## Destructor: `dealloc`

`dealloc(void)` runs when a heap-allocated class instance's refcount reaches zero, before the bytes return to the free list, and when a stack instance goes out of scope. Every class gets an auto-generated empty `dealloc` stub. Override it only when the instance owns external state (open files, mapped I/O, caches the ARC walker does not see).

```c
class Buffer {
    u8* bytes;
    u16 len;

    void init(u16 n) {
        bytes = new u8[n];
        len   = n;
    }

    void dealloc(void) {
        // bytes is a strong class-pointer ivar — the aggregate
        // walker releases it automatically. Override dealloc only
        // for things the compiler can't see (hardware, logging,
        // cache invalidation, …).
    }
}
```

`dealloc` runs **once** for each instance: for a heap instance when the last owning reference is dropped, and for a stack instance when it goes out of scope. For arrays of class instances (`new T[N]`), `dealloc` runs once per element before the whole block is freed.

With inheritance, the `init` chain runs parent-first and the `dealloc` chain runs subclass-first. Both walk up to the universal `Object` base. See [Inheritance & protocols → Construction and destruction](/compiler/language/inheritance/#construction-and-destruction).

## Static methods

A `static` method is a class-scoped function. It is callable without an instance and has no access to instance variables.

```c
class Math {
    static u16 lerp(u16 a, u16 b, u8 t) {
        return a + (((b - a) * t) >> 8);
    }
}

u16 mid = Math.lerp(0, 100, 128);
```

Use static methods for operations that belong to a class but need no per-instance state. They give you a namespace without dispatch overhead.

A static method may read and write only `static` fields. In a class that has instance methods, naming an instance field in a static method is an error, because there is no instance for it to belong to: make the field `static`, or the method an instance method. A class whose methods are all static (apart from an `init` that sets up its state) is the exception: its fields are the class's state, kept once for the whole program, as the standard library's `Assert` and `Math` keep theirs.

A static method has no `self`. In a class that makes instances, it cannot call one of the class's instance methods by its bare name, since there is no instance to call it on: call it on an instance (`b.area()`), or make the method static.

### Bare-call promotion: `use ClassName`

`use ClassName;` is a top-level directive that adds a class's static methods to the bare-identifier call lookup for the rest of the file. After `use Stdio;`, you can call `printf("hi\n")` instead of `Stdio.printf("hi\n")`.

```c
#import <Stdio.xc>
#import <Math.xc>

use Stdio;
use Math;

void main(void) {
    printf("answer = %u\n", 42);    // resolves to Stdio.printf
    u8 r = rand(100);           // resolves to Math.rand
}
```

Resolution is the same as for a normal `Klass.method(...)` call: overload scoring, varargs handling, the static-init guard, and the implicit `__sdata_<class>` self-pointer. The receiver comes from the `use` directive instead of the call site.

**Composition.** Multiple `use` directives combine: `use Stdio;` and `use Math;` together let you write `printf(...)` and `rand(...)` bare. If two `use`'d classes both have a static method with the same name and an overload would match the call, sema reports the call as ambiguous. Write the explicit `Klass.method(...)` form to disambiguate.

**Scope.** A `use` directive affects only **bare identifiers**. Fields, local variables, free functions, and explicit `Klass.method(...)` calls keep their normal lookup. The directive applies to the **textual file** and does not propagate across `#import`, so a class's source can `use` whatever it likes without affecting the files that import it.

**Pair with `#use` for one-line setup.** The preprocessor has a one-token shorthand that combines the import and the promotion:

```c
#use Stdio          // == #import "Stdio.xc" + use Stdio;

void main(void) {
    printf("hello\n");
}
```

See [Preprocessor → `#use`](/compiler/language/preprocessor/#importing-and-promoting-use) for the angle-bracket and quote forms.

## Properties

Dot-syntax member access becomes a method call **when a method by that name exists**:

- **Read**: `obj.name` becomes `obj.name()` when the class has a zero-arg method `name`.
- **Write**: `obj.name = value` becomes `obj.setName(value)` when the class has a one-arg method `setName` whose parameter accepts `value`'s type. Camel-casing applies: `foo` ↔ `setFoo`, `lineWidth` ↔ `setLineWidth`.

Each side is resolved independently. You can provide a getter, a setter, or both; a side without an accessor uses direct ivar access. With neither, the access is a plain ivar read or write.

In an assignment target, a setter applies to the **last step** only: in `bx.p.a = 1` the write is to `a`, so the setter question is about `a`. Every earlier step is a read like any other; if `bx`'s class has a getter `p()`, that getter is called and `a` is written in what it returns, not in the field `p`. Writing `bx.p = x` is different: that write is to `p` itself, and uses its setter or field. xcc warns when the target of an assignment reads a field through its getter on the way to the member written (`getter-in-target`, on by default; `-Wno-getter-in-target` turns it off), because the value written is almost never the one meant.

```c
class Box {
    u8 _w;                          // backing ivar (underscored by convention)

    void init(void)    { _w = 0; }
    u8   w(void)       { return _w; }
    void setW(u8 v)    { if (v > 100) v = 100; _w = v; }   // clamp
}

void main(void) {
    Box* b = new Box();
    b.w = 150;          // calls setW(150); _w becomes 100
    u8 v = b.w;         // calls w(); returns 100
}
```

The rewritten call behaves like a direct method call: virtual dispatch (for accessors overridden in subclasses), banked-heap bank switching, and ARC parameter retain / release all apply. A setter may take a different parameter type from the backing ivar; the compiler checks the right-hand side against the setter's parameter type.

### One sharp edge: don't call `self.name` inside the accessor

`self.w` inside the getter `w()` recurses forever. **Read the bare ivar instead** (`_w` in the example). Giving the ivar a different name from the accessor, such as with a leading underscore, avoids the problem.

### Compound assignment through setters

`b.w += 1` becomes `b.w = b.w + 1`, so the read uses the getter and the write uses the setter. The base expression (`b`) is evaluated **twice**. This is harmless for identifiers and `self`, but matters if the base has a side effect such as a function call.

## Bound methods (`callback`)

`&obj.method` yields a **bound method**: a `{receiver, code}` pair you can store in a field,
pass as an argument, and call later. It is the callback type.

```c
class Button {
    callback action u16(void);                        // a control that STORES an action
    void setAction(callback a u16(void)) { action = a; }
    u16  fire(void) { if (action) { return action(); } return 0; }
}

Controller* c = new Controller();
Button* b = new Button();

b.setAction(&c.save);        // a bound METHOD — the receiver rides along
b.setAction(&freeFn);        // a plain FUNCTION — widened into the same type
b.setAction(&Ctl.onClick);   // a STATIC method — no receiver, widens the same way
```

All three fill the same field. A plain function has no `self`, so widening wraps it and the
call site does not need to know which kind it holds. This is the target/action pattern.

### A callback never owns its receiver

Retaining the receiver would refcount a `.text` address for a widened function, and would
create a retain cycle for a bound method: a control that owns its target, which owns the control.

A **stored** callback therefore always auto-zeroes. When the receiver dies, the callback becomes
null and `if (action)` is false. This uses the same machinery as
[`weak:`](/compiler/language/memory/#weak-references), applied automatically. Writing
`weak:` on a callback is an error, because there is nothing to opt into. There is no
`unowned` form either, because a callback cannot check a dead receiver for you.

### Identity

A callback compares as a pair, so two callbacks naming the same action are equal. This is how
`removeAction(&f)` finds what `addAction(&f)` stored.

## Access levels

A class member can say who may use it. Put one of these words before the member, with its other modifiers:

| level | who may use the member |
|---|---|
| `public` | everyone who can see the class |
| `internal` | code in the same module: the program, or the library being built with `--emit-lib` |
| `protected` | the class and its subclasses, in any module |
| `private` | the class's own body, and its extensions and categories in the same module |

A member without a level is `public`, so code written before access levels compiles unchanged. A `static` field with no level keeps its own rule: only its class and its subclasses use it, and other code reaches it through a static method. Marked `public static` or `internal static`, it can be used as `Class.field` by the code its level lets see it: read, assigned, `+=` and the like, `++`, and `&Class.field`. A library's `public static` fields are its clients' to use the same way; its `internal static` ones stay its own. A narrower level narrows it further: a `private static` field is its class's alone.

```c
class Hits
{
    public static u32 count;
    static u32 hidden;          // its class and subclasses only
}

void tally(void)
{
    Hits.count++;               // fine: public static
}
```

```c
class Buffer {
    private u8* _bytes;
    private u32 _len;
    public readonly u32 writes;         // anyone reads it; only Buffer writes it
    protected u32 grow;                 // for subclasses

    public u32 len(void) { return _len; }
    private void reserve(u32 n) { ... }
    public void append(u8 b) { reserve(_len + 1); _bytes[_len] = b; _len++; writes++; }
}

void main(void) {
    Buffer* b = new Buffer();
    b.append(7);
    u32 n = b.len();        // fine
    u32 w = b.writes;       // fine: a plain field read
    u32 x = b._len;         // error: '_len' is private to 'Buffer'; use its getter 'len()'
    b.writes = 0;           // error: 'writes' is readonly: only 'Buffer' writes it
}
```

- **`readonly`** goes on a field, with any level. Code that may see the field reads it as a plain field; only the field's own class writes it, including `++` and `--`. A subclass reads it but does not write it.
- **Properties check access too.** If `obj.w` finds a getter `w()` the reader may not call, that's an error; the compiler doesn't fall back to reading the field. The same goes for a setter.
- **Overloads.** The compiler picks an overload first, then checks the one it picked. A private overload never hands the call to a public one of the same name.
- **Construction.** A `private` or `protected` `init` refuses `new X(...)` outside the class (or its subclasses), which makes factories and singletons: a `static` method of the class may still call `new`.
- **Bound methods.** `&obj.method` is checked where it's taken. The callback may be called anywhere afterwards.
- **Overriding.** A `private` method can't be overridden, and an override keeps its parent's level or widens it to `public`: a call through a parent-typed pointer still reaches it. See [Inheritance & protocols](/compiler/language/inheritance/).
- **Protocols.** A method that implements a protocol requirement must be `public`.
- **Libraries.** A library's interface records each member's level. A client is refused what it may not use, but `private` and `internal` fields stay in the layout, so a client can still subclass the class, hold it by value, and read its public fields. A library built before access levels has none recorded, and its members are `public`. See [Modules](/compiler/language/modules/).

The words are contextual, as `since` is: `u32 private;` is still a field named `private`.

Access is a check on names, not a security boundary. Copying a stack instance copies every field, private ones included, and a pointer cast to `u8*` still reaches every byte.

## What's next

- [Inheritance & protocols](/compiler/language/inheritance/): single inheritance, virtual dispatch, downcasts, protocols.
- [Heap, ARC & weak refs](/compiler/language/memory/): lifecycle of heap-allocated class instances.

## Worked example

A class, a convenience constructor, static state, `description()` and ARC-driven `dealloc`:

```c
// classes.xc — declaring a class, allocating one, and letting ARC free it.
#import "Foundation.xc"
#import "Stdio.xc"

class Point : Object
{
    // Instance variables. One `static` copy per CLASS is also allowed.
    i16 _x, _y;
    static u16 _made;          // how many Points have ever been built

    // init() runs on `new`. A subclass's init chains to its parent
    // automatically — you do not call super.init() by hand.
    void init(void)
    {
        _x = 0;
        _y = 0;
        _made = _made + 1;
    }

    // A static method is called on the class, not on an instance. This is
    // the usual way to write a convenience constructor.
    static Point* at(i16 x, i16 y)
    {
        Point* p = new Point();
        p._x = x;
        p._y = y;
        return p;
    }

    // Ordinary methods. `self` is implicit.
    i16 x(void) { return _x; }
    i16 y(void) { return _y; }

    void translate(i16 dx, i16 dy) { _x = _x + dx; _y = _y + dy; }

    // Overriding description() gives every printf("%@") a useful form.
    String* description(void)
    {
        String* s = String.withCString("(");
        s.append(String.withI32(_x));
        s.appendCString(", ");
        s.append(String.withI32(_y));
        s.appendCString(")");
        return s;
    }

    static u16 made(void) { return _made; }

    // dealloc runs when the last reference goes. Like init, it chains up
    // the hierarchy on its own.
    void dealloc(void) { Stdio.printf("  dealloc %@\n", self); }
}

i32 main(void)
{
    // `new` allocates on the heap; ARC releases it when the last reference
    // goes out of scope. There is no free() to forget.
    Point* a = Point.at(3, 4);
    Stdio.printf("a        = %@\n", a);

    a.translate(-1, 2);
    Stdio.printf("moved    = %@  x=%d y=%d\n", a, a.x(), a.y());

    // Static state is shared by every instance.
    Point* b = Point.at(10, 20);
    Stdio.printf("b        = %@\n", b);
    Stdio.printf("made     = %d\n", Point.made());

    // Both are released here, at the end of the enclosing scope — watch the
    // dealloc lines appear after this one.
    Stdio.print("end of main\n");
    return 0;
}
```

```
a        = (3, 4)
moved    = (2, 6)  x=2 y=6
b        = (10, 20)
made     = 2
end of main
  dealloc (10, 20)
  dealloc (2, 6)
```

Both objects are released at the end of `main`, so the two `dealloc` lines come after `end of main`. Nothing calls `free`.
