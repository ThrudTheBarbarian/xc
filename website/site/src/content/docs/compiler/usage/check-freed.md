---
title: Catching use of a freed object
description: -fcheck-freed, a test build that keeps what it frees and stops the program at the first use of a freed object, naming its class and the release that freed it.
---

A parameter is borrowed, not retained. So a store that drops the last reference to an object a parameter still points at frees it, and the parameter's next use reads freed memory:

```c
#import "Foundation.xc"
class Obj { u32 v; void init(u32 x) { v = x; } u32 get(void) { return v; } }
class Holder { Obj* o; }
void use(Obj* o) { Stdio.printf("%lu\n", o.get()); }
void f(Holder* t, Obj* o) { t.o = new Obj((u32)2); use(o); }
i32 main(void)
{
    Holder* t = new Holder();
    t.o = new Obj((u32)1);
    f(t, t.o);      // the store in f frees the old t.o, which o is; use(o) reads it
    return 0;
}
```

A program like this may print a stale value, or go on for a while and then crash somewhere unrelated. Build its tests with `-fcheck-freed` and it stops at the use instead:

```text
$ xcc -fcheck-freed -o prog prog.xc && ./prog
xcc: prog.xc:4:47: use of a freed Obj (freed by the release at prog.xc:5)
$ echo $?
70
```

Built without the flag, this program prints `1`, read from the freed object, and exits normally.

## What the build does

- **It keeps what it frees.** When an object's count reaches zero, its `dealloc` runs as usual, but the memory isn't given back yet. The payload is overwritten with a poison pattern and the header is marked freed. The object goes on a quarantine list, and only the oldest block on the list is really freed once the list is full. A later use therefore finds the freed object, not a new one that happens to sit at the same address.
- **It checks every use.** Before a method call through an object, a field read or write through it, and each retain or release, the program checks the object's freed mark. A use of a freed object stops the program. The message names the object's class as the code that used it sees it, where it was used, and the statement whose release freed it. The exit status is 70, as for the program's other run-time errors.
- **It keeps each temporary in a slot of its own.** An expression that makes an object it doesn't keep, such as a call's result passed straight on, releases it at the end of the statement, or earlier on a path that leaves the statement. In this build each such temporary is kept in a frame slot. The slot starts out holding a poison word and gets another once the temporary is released or taken by something else, so a release on a path that never made the temporary, or a second release, stops at once:

  ```text
  xcc: prog.xc:12: release of an object that was never set on this path
  xcc: prog.xc:12: release of an object that was already released
  ```

  Either message means the compiler released something it shouldn't have: please report it, with the program.

## Using it

- **For tests, not releases.** The checks make a program somewhat slower, and the quarantine holds on to memory: 64 MB by default. Set `XC_FREED_QUARANTINE=<megabytes>` to change that. A larger quarantine catches a use that comes long after the free.
- **What it covers.** Objects of classes that have a vtable (most classes) are kept and marked. Arrays are not. `self` is not checked inside its own methods, since the method was called on it.
- **Targets.** arm64 (macOS, iOS, Linux, Android), x86-64 Linux and win64. On win64 a freed object is kept and marked but its payload isn't poisoned. On other targets the flag is refused with an error that names the target.

See also: [Allocator & ARC](/compiler/usage/allocator-arc/) for how objects are counted and freed.
