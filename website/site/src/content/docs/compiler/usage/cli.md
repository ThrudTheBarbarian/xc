---
title: CLI flag reference
description: Every command-line option for xcc, grouped by purpose.
---

Every flag the `xcc` driver accepts, grouped by purpose. For the flat listing the
compiler itself prints, run `xcc -h`.

## The short version

```bash
xcc -o prog prog.xc
```

This is a complete invocation. With no `-A`, `xcc` builds a native executable for
the machine it is running on, finds the standard library relative to its own
binary, and optimises at `-O3`. A simple program needs nothing else.

```bash
xcc [options] <input.xc>
xcc [options] <input.c>
```

## Several source files

Several sources may be named in one command. Each is compiled as `-c` would
compile it, and the objects are linked into the program:

```bash
xcc -o prog main.xc util.xc            # one command
xcc -c -o main.o main.xc               # or compile each, then link
xcc -c -o util.o util.xc
xcc -o prog main.o util.o
```

C and C++ files may be named beside xc files (see [C programs](/compiler/usage/c-programs/)).
Objects (`.o`) and archives (`.a`) may be named together on a link line, but
not beside a source file. This works where `-c` does: `arm64` (including `ios`
and `ios-sim`), `x86_64`, `win64` and `arm9`. A `wasm32` build takes one xc file
with any number of C files. On `6502` and `m68k` a program is compiled from one
file; use `#include` to pull in the rest of its source.

An input ending in `.s` is assembly, xcc's own `-S` output, on the native
targets (arm64 macOS and Linux, x86-64 Linux, win64): it is assembled and
linked as the compiled program would be, skipping the compiler. The `-S`
output of a program lists the libraries and frameworks it needs in
`xcc-needs:` comment lines at its head, so the `.s` builds on its own.

## Inputs and outputs

| Flag | Effect |
|------|--------|
| `-o <path>` | Output file. On a native target this is a runnable executable unless the path ends in `.s` (assembly) or `.o` (object). On 6502 and m68k the extension picks the container (see below). The long form is `--output`. |
| `-c` | Compile and assemble to a relocatable object (`.o`), but do not link. |
| `-S` | Stop after code generation and write assembly to the `-o` path, as `cc -S` does. |
| `-E <path>`, `--preprocessed <path>` | Write the preprocessed source to `<path>` and continue. Shows what the lexer sees. |
| `-I <path>` | Add an include-search path. Repeatable. The long form is `--include`. |
| `-D <name>[=<value>]` | Define a preprocessor symbol. `-D DEBUG` is `#define DEBUG 1`; `-D LEVEL=3` defines it as `3`. The name may follow as a separate argument or be joined to the flag: `-D DEBUG` and `-DDEBUG` are the same. |
| `-q`, `--quiet` | Suppress informational output. Errors and warnings still print. |
| `-V`, `--verbose` | Print the resolved support root and every include path at startup. First stop when *Cannot find include file* fires. |
| `-v`, `--version` | Print the version and exit. |
| `-h`, `--help` | Print the full flag listing and exit. |

Output containers on the non-native targets:

| Extension | Format |
|---|---|
| `.asm` | assembly source (stops before the assembler) |
| `.xex` `.exe` `.bin` `.com` | banked 6502 executable (`.xex`) |
| `.tos` `.prg` | GEMDOS executable (m68k) |

## Target architecture

| Flag | Effect |
|------|--------|
| `-A <arch>` | Target architecture. With no `-A`, `xcc` builds for the machine it is running on. The long form is `--arch`. |

| `-A` | Target | Output |
|---|---|---|
| *(none)* | the host you are on | native executable |
| `arm64` | macOS / Linux on 64-bit ARM | Mach-O / ELF; run it |
| `ios` / `ios-sim` | iOS device / simulator (arm64) | Mach-O; sign with `xcc-sign`, install on device/simulator |
| `android` | Android (arm64) | with `--emit-apk`, a signed `.apk` |
| `x86_64` | Linux | dynamically linked glibc ELF that can load GTK 4, libGL and other system libraries; run it. With `-static`, a static ELF over musl that runs on any distribution. |
| `win64` | Windows | PE/COFF `.exe`, or a DLL (see `--emit-lib`) |
| `arm9` | AArch32 / **XTOS** | ELF, or a `.so` (see `--emit-lib`) |
| `m68k` | Motorola 68000 | GEMDOS `.prg`/`.tos`; run under `xcc-sim-68k`. `-A 68000` is the same target, and `-A 68030` builds for the 68030 (run with `xcc-sim-68k --cpu 68030`). |
| `wasm32` | WebAssembly | `.wasm` / WAT |
| `6502` | banked **xt6502** | banked 6502 executable (`.xex`); run under `xcc-sim-6502 -m xt` |

`-A` and `-m` are orthogonal: `-A` picks the instruction set, `-m` picks the
memory layout within it. Only the 6502 path has layouts to choose.

## Native linking

These apply when `xcc` produces a native executable or library. By default it
assembles, links and (on macOS) signs **in-house**, with no system assembler,
linker or `clang`.

| Flag | Effect |
|------|--------|
| `-l<name>` | Link a system library, for example `-lobjc`. On `-A x86_64` the dynamic link takes `lib<name>.so` (or `.a`) from the `-L` path and the standard system library directories; a `-static` link takes `lib<name>.a` from the `-L` path. `-lc`, `-lm`, `-lpthread`, `-ldl` and `-lrt` name the C library itself and need no file. |
| `-static` | On `-A x86_64`, link the executable statically over musl instead of dynamically against glibc: one file with no dependencies, which runs on any x86-64 Linux, musl-based distributions included. It cannot load shared system libraries such as GTK 4. With `--emit-lib` it builds the musl library earlier releases made, for programs linked `-static`. |
| `-dynamic` | On `-A x86_64`, link the executable dynamically against glibc: what a program needs to load GTK 4, libGL or any other shared system library. This is the default and `-dynamic` only names it. Still linked in-house: `xcc` knows glibc's exports from a table in its support tree, so a Mac can link for Linux, and an `-l` library is read for its exports. A symbol that neither glibc nor an `-l` library defines is a link error. Cross-linking names a copy of the libraries with `-L`. A library built with `--emit-lib` follows the same rule (see `--emit-lib`). |
| `-framework <F>` | Link a macOS framework, for example `-framework AppKit`. |
| `-Xlinker <file>` | Link a library or object file named by path. |
| `-Wl,<arg>[,<arg>…]` | The same, in the form clang users write. `xcc` links in-house: a file is linked (on `android`, an aarch64 ELF object or archive built by the NDK's clang), `-rpath <dir>` adds a run-path entry on arm64 and iOS, and any other linker flag is ignored with a note. `-Xlinker` takes the same arguments. |
| `--self-host` | In-house assemble + link + sign. This is the default; the flag is accepted but has no effect. |
| `--no-self-host` | Hand the link to the platform toolchain instead: `clang` for arm64 macOS (linking the same runtime as the in-house link), the NDK's `clang` for android executables and `--emit-apk` packages (found through `$ANDROID_NDK_HOME` or the NDK in `$ANDROID_HOME`), and `arm-none-eabi-gcc` for arm9. Those tools must be installed. x86_64, win64, iOS, android libraries and arm64 libraries link in-house only; m68k, 6502 and wasm32 images are always written in-house. |
| `-fpic`, `-fPIC`, `-mpic` | Position-independent code. On m68k it selects the GOT/`a5` model, which lifts the 32 KB limit on a 68000 program. arm64, android and arm9 code is always position-independent, and `--emit-lib` implies it. |

## Shared libraries

| Flag | Effect |
|------|--------|
| `--emit-lib` | Emit a **shared library** instead of an executable, together with a sibling `.xtc.iface` describing the classes, protocols, structs and enums it exports. Implies `-fpic`. On `-A x86_64` the library links against glibc, as an executable does: each `-l` library it names becomes one of its dependencies, so a program that imports it loads them too, and it exports only its own API. A program that imports it links against glibc. |
| `--emit-python` | Build a shared library, as `--emit-lib` does, and beside it a Python module of the same name (`libfoo.so` and `foo.py`) that loads it with `ctypes`: no C compiler or Python headers are needed. Each `extern` definition whose parameters and result are integers, floats, `bool` or `string` (UTF-8) becomes a Python function; one that `throws` raises `RuntimeError` with the error's message. A `tensor<T, R>` of plain integers, floats or `bool` crosses through [DLPack](/compiler/api/tensor/#dlpack), with no copy either way: any object with `__dlpack__` (a numpy array, a PyTorch tensor) is taken as one, its element type and rank checked, and a returned tensor comes back as an object numpy's or PyTorch's `from_dlpack` takes. A tensor in a device's memory that the CPU addresses (pinned or CUDA managed memory) is taken once the device has finished with it. On x86-64 Windows and Linux a tensor in the memory of CUDA device 0, the one `par` runs blocks on, is taken too, still without a copy: `par` blocks run on that device work on it in place, a tensor the function returns over that memory goes back as a CUDA tensor, and reading its elements anywhere else stops the program with a run-time error (status 70) naming the device. Built with `--par-devices=cpu`, the module refuses such a tensor before the call. With `--emit-python` an `extern` definition may take and return tensors. On `-A win64` it writes the DLL and its module, which loads the DLL and the `libRuntime.dll` beside it. A definition with any other type (an object, a struct by value, a callback) is left out, and the build says which and why. The call releases Python's global lock, so the function's `par` blocks use every core. |
| `--private <dir>` | With `--emit-lib`: the declarations in files under `<dir>` are the library's own. A program that imports the library does not see them unless the library's API names them (a method's parameter or result type, a public field's type, a base class), so it may declare classes of the same names; naming one of them is an error that says it is private to the library. The library binds its own copies, as it does the standard-library files it uses privately. Repeatable. Pass the directory with `-I` too if the library's files import from it. A class whose methods name one of these declarations in their signatures makes it visible: keep such helpers in a private directory as well. |
| `-L <path>` | Add a search path for `#import <Lib>`, which resolves to `lib<Lib>.so` and reads its interface (or, for a C library, its DWARF), and for `-l<name>`. Repeatable. The long form is `--library-path`. |

```bash
xcc --emit-lib -o libXtg.so xtg.xc      # build the library
xcc -L . -o app app.xc                  # build a client against it
```

**Where a program finds its libraries at run time.** On Linux (x86-64 and arm64), a
program or library records a search path (its `RUNPATH`): first `$ORIGIN`, the
directory the image itself is in, then the directory each shared library it needs was
linked from: a library it imports with `#import <Lib>`, one named with `-l<name>` or
by path, and `libRuntime`. macOS records the same directories after `@loader_path`.
Each directory is recorded so that it does not depend on where the program is started
from:

- A directory at or under the image's own directory is recorded relative to the image:
  `$ORIGIN/libs` (macOS: `@loader_path/libs`) for `-L libs` with the program built
  beside `libs`. A library in the image's own directory adds nothing after `$ORIGIN`.
  A program copied together with its libraries still finds them.
- A directory in the compiler's own installation (its `libRuntime`, its third-party
  roots: `3p` beside it, the shared `/opt/xcc/3p`, `$XCC_3P`) is recorded as an
  absolute path, even when the program is built in a directory above it. Those
  libraries belong to the installation, not to the program.
- A directory the loader searches anyway (`/lib`, `/usr/lib` and their `lib64` and
  multiarch forms, also under a cross build's sysroot; `/usr/lib` on macOS) is not
  recorded.
- Any other directory is recorded as an absolute path, so a relative `-L` names the
  same place whatever directory the program is run from. The library is found there on
  the build machine.

An image that needs no shared library records no search path. Android images record
none: an APK carries its libraries.

`#import <Lib>` type-checks the client against the **actual binary**, so there is no
header to fall out of sync. It also works on a plain **C** `.so`, whose DWARF
supplies its functions, types and enum constants. See
[Modules & shared libraries](/compiler/language/modules/).

## The runtime library

Every program links its runtime from **libRuntime**, a shared library built
once for each target and installed with the compiler, in
`lib/xc/runtime-lib/<target>/` (`libRuntime.dylib` on macOS, `libRuntime.so` on
Linux, the Raspberry Pi and Android, `libRuntime.dll` on Windows). It holds the object runtime (allocation, reference
counting, threads) and the `par` runtime (CPU threads, Metal, Vulkan, CUDA and
the network devices). A program that uses `par`, written or made of a loop by
`--par-style`, takes the runtime's declarations from the library instead of
compiling its source, so it builds in a few seconds rather than half a minute
on a Raspberry Pi, and is less than half the size. This is so on macOS,
x86-64 Linux, arm64 Linux and Android, and on Windows for a DLL and a program
that links one; on the other targets (iOS, WebAssembly, the 6502 and m68k) the
runtime is still compiled into each program. An Android app's APK
(`--emit-apk`) carries `libRuntime.so` beside the app's own library.

On Windows, a program that links no xc library carries its runtime itself, so
it stays a single `.exe` you can copy anywhere. A DLL takes `libRuntime.dll`,
and so does a program that can load xc code: one that links an xc library, or
imports `Plugin.xc` to load plugins at run time. Windows has no run path, so xcc writes a copy of
`libRuntime.dll` beside each of them, where Windows looks first. A Windows link
of objects (`.o` files, `-flto` too) carries the runtime in the program, so it
is refused when its objects import an xc library: build that program from its
sources.

A C or C++ program links **libRuntimeSupport** instead, from the same
directory: the same runtime together with the standard-library classes it uses
(strings, arrays, maps and the rest). A program written in C or C++ does not
otherwise use those classes, so it compiles none of them, only its own code and
the loops `--par-style` makes into blocks. A C or C++ program that links an xc
library keeps `libRuntime`, as that library does, so the process has one
runtime.

A program and the xc libraries it links always share that one runtime. On
macOS, Linux, Android and Windows, xcc refuses a program that would link an xc library while
carrying a runtime of its own (`--no-runtime-lib`, `XCC_NO_RUNTIME_LIB=1`,
`-static`, or an install without `libRuntime` for the target). It also
refuses a program that links an xc library built with a runtime of its own;
rebuild that library with the same compiler. With two runtimes, an object
freed by one never cleared the other's weak references to it.

A program finds the library beside itself first, then where the compiler
that built it keeps it. **To run a program on another machine, copy
`libRuntime` (or, for a C or C++ program, `libRuntimeSupport`) from the same
compiler next to it**, or build it with `--no-runtime-lib`. Build it with
`--portable-rpath` to leave the second place out, so the program names no
directory of the machine that built it. An `--emit-app` bundle carries its
copy and a `--bundle` plugin uses its host's, and neither names that directory.

| Flag | Effect |
|------|--------|
| `--portable-rpath` | Record no search path into xcc's install: `libRuntime` and the `3p` libraries the program loads from it are looked for beside the program only (`@loader_path`, `$ORIGIN`), for a program shipped with them. Without it, the program also finds them where the compiler that built it keeps them. |
| `--no-runtime-lib` | Compile the runtime into the program instead: one file that runs without `libRuntime`, larger, and slower to build when it uses `par`. `XCC_NO_RUNTIME_LIB=1` does the same. A `-static` link, and a link that brings object files or archives (`-Wl,x.o`), always do. Not for a program that links an xc library, which must share its runtime. |
| `--foundation-lib` | An xc program takes the standard library from the target's prebuilt `libRuntimeSupport` instead of compiling it: smaller programs and quicker builds, with library calls where a program built from source can inline. `FloatPack.xc` stays source, so a `par` block on the GPU that uses a small float type has its routines' bodies. |
| `--shared-runtime` | With `-c` of an xc file: an object for a program linked with C or C++ objects, which shares their `libRuntime`. See [C++ programs](/compiler/usage/cpp-programs/#several-files). |
| `--emit-runtime` | Build a target's `libRuntime` from its root file, `support/generic/lib/Par.xc`, as `make runtime-libs` does. |
| `--emit-runtime-support` | Build a target's `libRuntimeSupport` from the same root file, as `make runtime-libs` does. |

## Support tree and memory model

| Flag | Effect |
|------|--------|
| `-H <path>` | Root holding the support tree. Rarely needed, because `xcc` finds it relative to its own binary. See [Install](/compiler/usage/install/). |
| `-m <layout>` | Select a memory layout. `-m xt` is the banked 6502 map and implies `-A 6502`. There is no default: with neither `-m` nor `-A`, `xcc` targets the host. The argument is a built-in layout name, or the path of a `.lnk` file (`.lnk` is appended if missing). The long form is `--memory-model`. See [Linker scripts](/compiler/usage/linker-scripts/). |
| `-ll`, `--list-layouts` | List every built-in layout, grouped by platform, and exit. |
| `-dl`, `--dump-layout` | Print a 6502 memory layout's map and exit. Name the layout with `-m`, or `-A 6502` for the default one. |
| `-dp`, `--dump-placement` | xt6502: after code generation, print where each function went (`main`, `bank <n>`, `irq` or `vbi`) and its size, then the bytes of generated code in main RAM and in each code bank, to stderr. The sizes are the compiler's estimates, an upper bound. |
| `-du`, `--dump-usage` | xt6502: after assembly, print the bytes the program uses in every region and code bank of the layout, to stderr: zero page, the software stack, the system, screen and main regions, each code bank in use, the unused code banks as one range, and the data window. With `-S` the assembly is written and also assembled to measure it. |

See [Memory models](/compiler/usage/memory-models/).

## Optimisation

| Flag | Effect |
|------|--------|
| `-O0` | No optimisation. A debug aid; the production level is `-O3`. |
| `-O1`, `-O` | Removes unreachable functions. |
| `-O2` | The full optimiser: inlining, constant folding, dead-code elimination, if-conversion, loop unrolling, vectorisation on `arm64`, `x86_64`, `win64`, `arm9` and `wasm32`, strength reduction, loop-invariant code motion and block layout. |
| `-O3` | **The default.** Currently the same pipeline as `-O2`. Any other `-O` spelling, such as `-Os` or `-O4`, is an error. |
| `-Flu <n>`, `--fn-loop-unroll <n>` | Fully unroll counted loops whose constant trip count is at most `n`. The default depends on the target; see [Optimisation](/compiler/usage/optimization/#-flu--loop-unroll-cap). |
| `-Fli <n>`, `--fn-leaf-inline <n>` | Max leaf-function size (instructions) eligible for inlining. Default 64; needs `-O2+`. |
| `--par-devices=cpu` | Every `par` block runs on the CPU's threads only. No GPU kernel is built, and the program locks its par runtime to the CPU before `main` runs, so `XC_PAR`, `XC_PAR_REMOTE` and `--xc-par=` can't send work to a GPU or another machine. A library built with it makes its clients do the same. With `--no-runtime-lib` or `-static`, the runtime compiled into the program leaves the GPU and remote back ends out altogether. See [Keeping a program on the CPU](/compiler/language/par/#keeping-a-program-on-the-cpu---par-devicescpu). |
| `--par-style=auto\|threads\|gpu\|cpu` | How plain loops run. `auto`, the default, makes a `par` block of each loop whose iterations are independent, and each block picks CPU threads, the GPU or both as it runs; `threads` keeps the blocks on the CPU's threads; `gpu` starts them on the GPU; `cpu` leaves every loop as written, on one thread, where it is still vectorised (a loop around an inner loop can run its items as SIMD lanes). See [Loops that become blocks](/compiler/language/par/#loops-that-become-blocks---par-style). |
| `-Fmb <n>`, `--fn-min-banked <n>` | xt6502: keep a function of fewer than `n` instructions in main RAM instead of a code bank, so a call to it needs no bank switch. The default, 0, banks every function except the entry point and the interrupt handlers. See [Optimisation](/compiler/usage/optimization/#-fmb--small-functions-in-main-ram-xt6502). |

Full discussion on [Optimisation](/compiler/usage/optimization/).

## Allocator, ARC and threads

| Flag | Effect |
|------|--------|
| `-falloc=heap` | Coalescing free-list allocator; supports `delete`. Every supported target has a heap region, so this is the allocator they all use. |
| `-falloc=bump` | Accepted for older build scripts. No supported target uses the bump allocator, so `xcc` warns and builds with the heap. |
| `-farc[=on\|off]` | Retired. ARC is always on. `xcc` accepts the flag and warns that it does nothing. |
| `-fthread-safe-arc` | Force atomic ARC refcounts, so two threads can share an object. |
| `-fgoal=speed\|accuracy` | The default goal of every loop and `par` block in the build. A `#goal speed` or `#goal accuracy` line in a file overrides it for that file, and a `:goal(…)` on a loop or block, or on the loop or block around it, overrides both. Without any, loops are exact and `par` blocks favour speed, both those written in the source and those `--par-style` makes from loops. See [Which goal applies](/compiler/language/par/#which-goal-applies). |
| `-fno-thread-safe-arc` | Force plain, non-atomic refcounts. |
| `-fno-par-fuse` | Run adjacent `par` blocks separately instead of as one block (see [Blocks next to each other run as one](/compiler/language/par/#blocks-next-to-each-other-run-as-one)), for comparison. |
| `-fno-par-chain` | Run `par` blocks that follow one another as separate runs instead of as a chain whose arrays stay on the GPU between them, and which `auto` places as one unit (see [Which device](/compiler/language/par/#which-device)), for comparison. |
| `-fpar-kernels=all` | Every `par` block carries every GPU kernel form (Metal, PTX, SPIR-V, WGSL), for workers on other machines (see [Across machines](/compiler/language/par/#across-machines-xcd)). A build made where `XC_PAR_REMOTE` is set does this by itself. |

Atomic refcounts are decided **per module** and switch on when the module spawns a
thread. These flags override that choice. See
[Allocator & ARC](/compiler/usage/allocator-arc/) and
[Threading](/compiler/language/threading/).

## Floating point (m68k)

| Flag | Effect |
|------|--------|
| `-mhard-float`, `-mfpu` | Use the 68881/68882 FPU for `float` and `double`. |
| `-msoft-float` | Floating point in software. The default. |

arm9 code always uses VFP, so `-mhard-float` is its default and `-msoft-float`
is reported and ignored.

## Stack control

`-S` is not a stack flag; it keeps the assembly (see [Inputs and outputs](#inputs-and-outputs)).

| Flag | Effect |
|------|--------|
| `--xtc-stack` | xt6502: every function keeps its return address and saved registers in a frame on the xcc software stack instead of on the hardware stack. A function marked `:hwStack` keeps the hardware-stack convention; `:xtcStack` selects the software stack for one function without the flag. See [Functions](/compiler/language/functions/#default-calling-convention). |
| `-ss <n>`, `--stack-size <n>` | The stack's size in bytes (decimal, `$hex` or `0xhex`; at most 1 GiB). wasm32: the shadow stack, default 1 MiB; a frame that would pass the bottom of the stack traps. See [The wasm32 layout](/compiler/usage/memory-models/#the-wasm32-layout). Atari ST: the stack reserve kept at start-up, default 64 KB. See [The Atari ST stack](/compiler/usage/memory-models/#the-atari-st-stack). No effect on other targets. |

## Runtime behaviour

| Flag | Effect |
|------|--------|
| `-Q <rts\|loop>`, `--quit-style <rts\|loop>` | xt6502: what the program does when `main` returns. `rts`, the default, returns to the loader (DOS) with `main`'s value in A, and `xcc-sim-6502` exits with that value as its status. `loop` makes the program jump to itself forever; the simulator stops there, also with `main`'s value as its status. |
| `-fno-xc-args` | A program with a `par` block passes every argument to `main`. By default its start code takes out each argument that starts `--xc-` and sets the runtime variable it names ([options on the command line](/compiler/usage/environment/#options-on-the-command-line)). |

## Diagnostics

| Flag | Effect |
|------|--------|
| `--emit-ir` | Dump the IR after lowering, to stderr. Does not change the generated code. |
| `--emit-ir-opt` | Dump the IR after the optimiser, to stderr. |

## More build flags

| Flag | Effect |
|------|--------|
| `-flto` | Link-time optimisation: recompile the whole program from its IR as one module. |
| `-fbounds-check` | Build with subscript bounds checking and a stack report on failure; see [Checked builds](#checked-builds). arm64, x86_64, win64 and the Atari ST, where every function also checks its frame against the stack. |
| `-fbounds-check=light` | The same checks with a short report and no stack, and so a smaller cost; see [Checked builds](#checked-builds). |
| `-fcheck-freed` | A test build that keeps what it frees, marked, and stops at the first use of a freed object with its class, where it was used and the release that freed it (exit status 70). arm64, x86-64 and win64. See [Catching use of a freed object](/compiler/usage/check-freed/). |
| `-fno-bounds-check` | No subscript checks: the default. |
| `--sign <identity.pem>` | Sign the output with a developer identity (iOS/macOS); pair with `--sign-entitlements <plist>`. With `--emit-app`, the bundle is sealed (`_CodeSignature/CodeResources`, in `Contents/` on macOS, with the rules `codesign` writes for the platform) and its executable signed over the seal and `Info.plist`. See also the standalone `xcc-sign`. |
| `--emit-apk` | On `-A android`, package a signed `.apk`. `--sign-key <path>` names the signing key. |
| `--needed <soname>` | On `-A android`, add a `DT_NEEDED` entry naming `<soname>`. Repeatable. A payload that calls into a companion `.so` must name it. |
| `--with-lib <path>` | With `--emit-apk`, store a prebuilt `lib<name>.so` in `lib/arm64-v8a/` beside the payload. It may be given more than once, one library each time. |
| `--lib-name <name>` | With `--emit-apk`, the library the system loads first (`android.app.lib_name`). Default: the payload. |
| `--with-dex <path>` | With `--emit-apk`, package this `classes.dex` and mark the manifest `hasCode="true"`. |
| `--manifest-attr <name>=<value>` | With `--emit-apk`, set an attribute on the manifest's `<application>`; repeatable. `android:<name>=<value>`, as Android's documentation writes it, is the same; a name not listed here is refused. `label` (which also names the activity the launcher shows), and the booleans `debuggable`, `allowBackup`, `hardwareAccelerated`, `largeHeap`, `usesCleartextTraffic`, `resizeableActivity`, `requestLegacyExternalStorage` and `enableOnBackInvokedCallback`. |
| `--manifest-fragment <file>` | With `--emit-apk`, put the XML elements in `<file>` inside the manifest's `<application>`, after the activity xcc writes; repeatable. This is how a library declares the `<provider>`, `<service>`, `<receiver>` or `<meta-data>` it needs: it ships the fragment beside its `.so`, and a client build passes `--manifest-fragment` beside `--with-lib`. `${package}` in a value is the APK's package name (`--bundle-id`), and a component's `android:name` written `.Name` or `Name` is in that package. Attributes are `android:` ones, typed from the framework's definitions as aapt2 types them (boolean, integer, enum or flags names, string). Refused: a malformed fragment, text inside an element, an attribute Android does not define, a resource reference (`@string/...`; the APK has no resources), a float, color or dimension value, an element that belongs in `<manifest>` (`<uses-permission>`: use `--uses-permission`), the activity or `org.compile_xc.app_lib` entry xcc writes itself, and the same element with the same `android:name` twice. |
| `--uses-permission <name>[=<reason>]` | A permission the app asks for; repeatable. With `--emit-apk`, a `<uses-permission>` in the manifest: a bare name is the platform's (`INTERNET` is `android.permission.INTERNET`), a dotted one is used as given, and any reason is dropped. With `--emit-app`, the `Info.plist` usage description for `CAMERA` (`NSCameraUsageDescription`, and on macOS `NSCameraUseContinuityCameraDeviceType`), `MICROPHONE`, `LOCATION` or `LOCATION_WHEN_IN_USE` (`NSLocationWhenInUseUsageDescription`), `PHOTOS`, `CONTACTS`, `BLUETOOTH` (`NSBluetoothAlwaysUsageDescription`) and `LOCAL_NETWORK`, with the reason as the text the system shows: `--uses-permission CAMERA="Reads the pairing code"`. Each of those needs a reason on macOS and iOS, which end an app at its first access without one. Other names have no Apple key and are left out, so one command line serves both platforms. |
| `--emit-app` | On macOS, `-A ios` and `-A ios-sim`, package the executable as an `.app` bundle: `-o Name.app` (or `-o Name`) gives `Name.app` with the executable `Name` (in `Contents/MacOS/` on macOS) and a generated `Info.plist` naming it, with version 1.0 (1). The libraries the executable loads from xcc's own install (`libRuntime`, the `3p` libraries) are copied into the bundle's `Frameworks/` (in `Contents/` on macOS) and found there through a run path relative to the executable, so the app runs where no xcc is installed; the bundle is then sealed with them as nested code, ad hoc unless `--sign` is given. |
| `--bundle-id <id>` | With `--emit-app`, the bundle identifier; with `--emit-apk`, the APK's package, which must be a Java package name (two or more dot-separated parts, each a letter followed by letters, digits or underscores). Default: `org.compile_xc.<name>`. |
| `--provisioning-profile <file>` | With `--emit-app`, put this provisioning profile in the bundle, as `embedded.mobileprovision` on iOS (which a device install needs) or `Contents/embedded.provisionprofile` on macOS; with `--sign` it is sealed with the rest. |
| `--plist-merge <file>` | With `--emit-app`, merge an XML plist whose root is a dict into the generated `Info.plist`; repeatable, in order. An array under a key both have gains the elements it lacks (`UIBackgroundModes`, `BGTaskSchedulerPermittedIdentifiers`), a dict merges the same way, and any other value replaces the generated one, so a fragment can also set the version or any key `xcc` does not write. |
| `--app-service <name>=<worker>` | With `--emit-app` on macOS, put a per-user launchd service in the app: `worker` (an executable xcc linked, or any signed one) goes in `Contents/MacOS/`, and `Contents/Library/LaunchAgents/<name>.plist` runs it on demand for the first message to the Mach service `<name>` (`BundleProgram`, `MachServices`, and the app's bundle identifier in `AssociatedBundleIdentifiers`). Repeatable. The app is sealed with each worker as nested code, ad hoc unless `--sign` is given (then the workers are signed with the identity too), because the system reads such a plist only from a sealed app. [`IPC.install`](/compiler/api/ipc/#a-worker-of-its-own-on-macos) registers the service from the app. |
| `--app-extension <name>=<worker>` | With `--emit-app` on `-A ios` and `-A ios-sim`, put a worker in the app as an app extension: `worker` (an executable xcc linked) goes in `PlugIns/<worker>.appex/` with an `Info.plist` naming the extension (`CFBundlePackageType XPC!`, `CFBundleIdentifier` `<app-id>.<worker>`, `XCIPCServiceName` `<name>`, the `NSExtension` declaration), sealed and signed as its own bundle, ad hoc unless `--sign`; the app is sealed with its files included. `serve` listens on the app group's socket when the running process is that extension. Repeatable. [`IPC`](/compiler/api/ipc/#a-worker-in-an-app-extension-on-ios) reaches it. |
| `--app-daemon <name>=<worker>` | The same for a service of the whole machine: the plist goes in `Contents/Library/LaunchDaemons/`, and the administrator approves it in Login Items before it runs. |
| `--emit-ast` | Write the source file's syntax tree as JSON, in [libXcParser](/compiler/api/xcparser/)'s form, to the `-o` path or to standard output, and stop. Imports are expanded as a compile expands them, so their types read as types; only the declarations from the named file are written. The exit status is 1 when the parse reports an error, which the JSON's `diagnostics` list. |
| `--emit-iface` | Write the module interface (the `.xtc.iface` description) to the `-o` path, or to standard output with no `-o`, and stop. `-c` and `--emit-lib` produce the interface as part of their output without this flag. |
| `-mavx2`, `-msimd=avx2`, `-march=x86-64-v3` | On `-A x86_64` and `-A win64`, one version of every function: vectorised with 256-bit AVX2 instead of the 128-bit SSE2 baseline, with `f16` converted by F16C. The program then needs an AVX2 CPU (Intel Haswell, AMD Zen and later). |
| `-mavx512`, `-mavx512f`, `-msimd=avx512`, `-march=x86-64-v4` | On `-A x86_64` and `-A win64`, one version of every function: vectorised with 512-bit AVX-512 (F, DQ, BW and VL, which every AVX-512 CPU since Intel Skylake-SP and AMD Zen 4 has), with `f16` converted by F16C. The program then needs such a CPU. |
| `-msimd=fp16`, `-march=pi5`, `-march=armv8.2-a+fp16` | On the arm64 targets, one version of every function, with `f16` arithmetic, square roots and comparisons in half-precision instructions (FEAT_FP16). The program then needs an ARMv8.2 CPU with FP16, such as the Raspberry Pi 5 or any Apple silicon Mac. |
| `-msimd=auto` | **The default** for a program built in one invocation at `-O2` and above, on `-A x86_64`, `-A win64` and the arm64 targets. Each function whose code gains from a higher level is built for each level, and the program picks one per function when it loads, from what the CPU and OS support, so one binary uses the best the machine has and still runs everywhere. On x86-64 those are the functions the vectoriser widens and the functions that convert `f16`: SSE2, AVX2 (with F16C) and AVX-512 versions. On arm64 they are the functions with `f16` arithmetic or comparisons: an ARMv8.0 version and an FP16 version, so one binary runs on a Raspberry Pi 4 and uses FP16 on a Raspberry Pi 5. Setting `XC_SIMD=base`, `avx2` or `avx512` (x86-64), or `XC_SIMD=base` or `fp16` (arm64), in the environment forces a level for one run; forcing one the machine lacks falls back to the best it has, with a note on stderr. An object (`-c`), a library and a build below `-O2` have one version: the baseline on x86-64, Linux and Android, and FP16 on macOS and iOS. |
| `-msimd=base`, `-march=x86-64`, `-march=x86-64-v2`, `-march=pi4`, `-march=armv8-a` | One version of every function at the baseline: SSE2 on x86-64 (xcc does not use the SSE4 that `x86-64-v2` adds), ARMv8.0 on arm64, where `f16` arithmetic runs in `f32` with the native conversions. The smallest binary. |
| `-march=<arch>` | One version of every function at that architecture's level, with no dispatch. On arm64: `pi4` (Cortex-A72, ARMv8.0), `pi5` (Cortex-A76, ARMv8.2 with FP16 and the dot product), and `armv8-a` and `armv8.2-a`, each with any of the extensions `+fp16`, `+dotprod` and `+bf16`; of those only `+fp16` changes the code. On x86-64: `x86-64`, `x86-64-v2`, `x86-64-v3` and `x86-64-v4`, as above. An architecture of the other family than the target is refused, as is an unknown extension. |
| `-mnative` | The level of the machine running `xcc`, one version, no dispatch: on x86-64 `avx512` or `avx2` where the CPU and OS support it, otherwise the baseline; on arm64 `fp16` where the CPU has FEAT_FP16, otherwise the baseline. Refused when the machine running `xcc` is not of the target's family, where there is no host level to read. |
| `-fno-matmul` | At `-O2` and above, a dense `float` or `double` matrix multiply (`C[i][j] = Σ A[i][k] · B[k][j]` written as three loops) runs as a matrix kernel: on Apple Silicon macOS on the SME matrix unit when the CPU has one (Apple M4 and later), on x86-64 Linux with SSE2, AVX2 or AVX-512 vectors, picked like the rest of the program's vector code. The results are the loops', bit for bit. When the matrices overlap or hold a NaN, or on a Mac without SME, the loops run as written. A `u32` or `i32` multiply runs on the SME unit too: the kernel scans both matrices, and when every value fits a byte it multiplies four to a word with the 8-bit outer product, when every value fits a half two to a word with SME2's 16-bit form; wider values run the loops. The 32-bit result wraps exactly as the loops' arithmetic does, whatever the inner dimension. A `u64` or `i64` multiply runs on it as well when the CPU has 16-bit-into-64-bit outer products (Apple M4 does) and every value fits a half, four to a doubleword; its 64-bit result wraps as the loops' does. This turns it off. |
| `-fsimd-clones=vector` | C and C++ on x86-64 under the default `-msimd=auto`: every function with a multiply-add has a baseline copy and an AVX2 and FMA one, so the program fuses every multiply-add on a CPU with FMA and none on one without, as `clang` does at a single level (see [C programs](/compiler/usage/c-programs/#floating-point)). This copies only the functions `xcc` vectorises, as for an xc program, and makes a smaller program. |
| `-fmalloc=system\|mimalloc` | Choose the C heap behind the runtime. `mimalloc` is `-A x86_64` only, and needs `-static`: the mimalloc object is linked ahead of libc, so its `malloc` family replaces musl's. |
| `-g` | Write DWARF debug information (line table, functions, call frames) into the executable, for lldb and gdb (arm64, x86-64 and win64). See [Debugging](/compiler/usage/debugging/). |

`xcc --help` prints the complete flag list.

## Checked builds

`-fbounds-check` compiles a program that range-checks its subscripts.
Subscripts are not checked otherwise: checking is a build you ask for.
`-fbounds-check=light` makes the same checks with the short report shown below
for `x86_64` and `win64` on every target, and keeps none of the frame records
the arm64 stack report needs, so it costs less there.

At `-O2` and above a check that cannot fail is left out: one whose index is
proved inside the array by the guards around it and the arithmetic that makes
it. `for (u32 i in 0..N) a[i]` over `u32 a[N]`, a nest's `a[i * M + k]` inside
`i < M` and `k < M`, `a[j - 1]` under `j > 0`, and a heap array made by
`new T[c]` with a constant `c` are all proved, so those loops run as they do
unchecked, vectorised. Over the 20 benchmarks of the
[performance page](/compiler/performance/), a checked build at `-O3` costs
1.5% on the geometric mean on arm64; the frame records the arm64 report's
stack needs are most of that.

Under `-fbounds-check=light`, at `-O2` and above, the checks that are left
inside loops are compiled into the loop rather than called: a loop that
indexes through a lookup table ran 1.67 times faster checked, and checked
binaries are about 40% larger. `-fbounds-check` keeps them calls, so its stack
report has a frame for each.

In a checked build `--par-style=auto` leaves a loop that checks its subscripts
serial: the failing iteration stops the program with every iteration before it
done, as the loop is written. A `par` block written in the source still runs
on the CPU's threads.

On the Atari ST both spellings also check the stack: each function, on entry,
checks that its frame fits in what is left of the stack reserve, and if it does
not the program stops with `stack overflow in <function>: the 64 KB stack was
exceeded; raise it with -ss` and exit status 1. The subscript reports print the
short form.

What each kind of subscript is checked against:

| The base | Checked against |
|----------|-----------------|
| an array with a declared length (`u16 a[8]`), local or global | that length |
| an array sized by its own initialiser (`u16 a[] = { 1, 2, 3 }`) | the inferred length |
| a heap allocation (`new T[n]`) | the count in its own allocation header |
| a bare pointer | the allocation header, so the check means something only if the pointer really points at one |

A failing check prints the site, the real bound, and a symbolised stack, then
aborts:

```
=== xcc: out-of-bounds access ===
  at grid.xc:9:8
  array: index 9, but it holds 5 elements
  stack:
    #0  _xt_check_bounds_n +176
    #1  main +88
    #2  xtc_start +16
```

On `x86_64` and `win64`, and under `-fbounds-check=light` everywhere, the
report names the site, the index and the array's length, without the stack,
and the program stops with status 134:

```
=== xcc: out-of-bounds access ===
  at grid.xc:9:8
  index 9, but the array holds 5 elements
  aborting
```

### Virtual calls

Both modes also check each virtual call. An object's first word points at its
class's table of methods, its vtable. Before a call through that table, or
`&obj.method`, a checked build checks that the pointer lies in the class
tables of a loaded image: the program's own, or those of a library or plugin
it has loaded. A write past the end of a block, or through a freed object,
that lands on an object's first word stops at the next call through it:

```
=== xcc: a virtual call through a pointer that is not a vtable ===
  at shapes.xc:20:30
  the object's vtable pointer is 0x600003f0c1e8, which is in no loaded image's class tables
  aborting
```

The program stops with status 134. Where the compiler has tested the object's
class and calls that class's method directly (it does this in loops whose
call has few possible methods), no vtable is read and there is nothing to
check. The check finds a vtable pointer that points anywhere but into class
tables. It does not find one class's vtable pointer replaced by another's.

Under `-fbounds-check=light` the check costs nothing measurable on the
`poly_dispatch` and `method_call` benchmarks, whose calls the compiler makes
direct. A loop of 256 million calls over six classes, which stay virtual,
took 183 ms unchecked and 326 ms checked on arm64 macOS, and 322 ms and
411 ms on x86-64 Linux.

Every image `xcc` links keeps its class tables in one run and describes it:
a `__DATA,__xt_vtbl` section on macOS and iOS, a program header of type
`0x60787476` on Linux and Android, and an `.xtvt` section holding the run's
start and end addresses (as RVAs) on Windows. A vtable pointer into an image
that does not describe its tables, such as a C library or an image another
linker made, passes, since nothing in that image can be shown not to be a
vtable. So does any pointer into a program linked that way, such as an
Android program built with `--no-self-host`, which the NDK's linker links:
there the check stops only pointers that are in no loaded image at all.

The flag is implemented for arm64, x86_64 and win64. On a target that does not
have it `xcc` stops with an error rather than quietly building an unchecked
program.

## Warnings

Suppress a category with `-Wno-<category>`. All are on by default except `par-auto`, which `-Wpar-auto` turns on: it says which loops `--par-style` made blocks of, why the others stayed loops, and which plain loops run as SIMD lanes on one thread, useful once and noise after.

`ct-audit` is off by default too. `-Wct-audit` lists each conditional branch and each memory access at a computed index left in the final code of every [`:constantTime`](/compiler/language/functions/#constant-time) function, one line each, as `xcc: ct-audit: <function>: <kind>: <instruction>`, for review or for CI to compare. A function's SIMD clones (on x86-64 and win64) are listed under their own names. On arm64 the prologue's test for FEAT_DIT is listed as a branch on the CPU, not on data. On xt6502 every pointer access is `(zp),Y` with Y constant, and on wasm32 every load's address is computed, so neither lists its loads.

| Category | Triggered by |
|----------|--------------|
| `class-init` | a bad initialiser on a stack-allocated class |
| `ct-division` | a `/` or `%` by a value that is not a constant in a [`:constantTime`](/compiler/language/functions/#constant-time) function: most CPUs take data-dependent time to divide |
| `escape` | a stack address stored into a longer-lived slot (global, heap field, outer scope), which is likely to dangle |
| `getter-in-target` | an assignment target reads a field through its getter on the way to the member written (`bx.p.a = 1` where `p` has a `p()` getter): the write goes into what the getter returns, not into the field |
| `secret-copy` | a secret number copied where it is not secret: a local, field, global, array element or parameter not declared `secret:`, or the result of a function that is not (see [Cryptographic support](/compiler/language/crypto/#copies-that-leave-secret-storage)) |
| `secret-timing` | a secret value that decides a branch, is an array index or is a divisor, outside a `:constantTime` function (see [Cryptographic support](/compiler/language/crypto/#timing)) |
| `printf-format` | a `printf`-family format string whose arguments are the wrong kind (a `double` for `%d`) or the wrong count |
| `unguarded-action` | an action used before it was tested since assignment |
| `packed-align` | a `packed` struct field whose access may be misaligned on the target |
| `unknown-annotation` | an unrecognised function annotation, e.g. `:foo` |
| `unknown-pragma` | an unrecognised `#` directive |
| `toolchain-fallback` | the build fell back from the in-house assembler/linker to an external tool |
| `return-type` | a non-`void` function that can reach its closing brace without returning — its body traps at run time, so the missing `return` is named at compile time |
| `par-scatter` | a `par` block writes a buffer at an index that is not `k*i + c` in the item's index, or passes it to a call that may write through it other than at the item's own element, so two items might write the same element |
| `par-gpu` | compiling for a target with a GPU, a `par` block that cannot run there, and why: it runs on the CPU's threads instead |
| `range-init-count` | a range initialiser (`u8 a[10] = 0..9;`) that supplies fewer or more values than the array holds |
| `retain-cycle` | a class whose strong class-pointer fields, its own or inherited, lead back to it through another class (`Parent.kids` holds `Child` and `Child.dad` holds `Parent`): ARC can free none of them. Named at the field that closes the cycle; mark one side `weak:`. A field of the class's own type (a list's `next`) is not a cycle, and typed collections are not followed. |
| `value-copy` | a stack instance copied field by field (`T c = a;`, `c = a;`, a by-value parameter or return) whose class declares an `init()` or a `dealloc()` and does not implement `Copying`: `init()` does not run for the copy, and `dealloc()` runs for both |

`xcc --help` prints the full category list, including any checks added after this
page.

### Static analysis

`-Wanalyze` turns on a further set of checks that are off by default:

- a condition that is always true or always false
- a value that is overwritten before anything reads it
- a local that is never used (prefix its name with `_` to say that is intended)
- code that can never run

## Library versioning

| Flag | Effect |
|------|--------|
| `--migrate=<base>:<to>` | Compile as if the standard library were still `<base>`: methods annotated `since("V")` with `V` newer than `<base>` are removed from lookup, so a call whose **meaning changed** between the versions is an error instead of resolving to the new method. Use it when a library you depend on has renamed or repurposed a method between its versions. |

## Environment

| Variable | Effect |
|---|---|
| `XCC_HOME` | Override the support-tree search. `-H` beats it. |
| `XTC_HOME` | The older spelling of `XCC_HOME`, still read. |
| `XTC_LDFLAGS` | Extra arguments appended to the native link. |
| `XCC_NO_RUNTIME_LIB` | `1`: as `--no-runtime-lib`, for every compile. |

## Combined examples

```bash
# Native build for this machine
xcc -o app app.xc

# Cross-compile the same source three ways
xcc -A win64 -o app.exe app.xc
xcc -A m68k  -o app.tos app.xc
xcc -A 6502  -o app.xex app.xc

# Link against a system library and a framework (macOS)
xcc -o app app.xc -lobjc -framework AppKit

# Build a shared library, then a client against it
xcc --emit-lib -o libgfx.so gfx.xc
xcc -L . -o app app.xc

# Inspect the generated assembly rather than linking
xcc -o app.s app.xc

# Build from two source files: compile each, then link
xcc -c -o main.o main.xc
xcc -c -o util.o util.xc
xcc -o app main.o util.o

# Debug build, one symbol defined, one warning silenced
xcc -O0 -D DEBUG -Wno-escape -o app app.xc

# The 6502 memory map, and where functions ended up
xcc -dl -m xt
xcc -A 6502 -dp -o app.xex app.xc
```
