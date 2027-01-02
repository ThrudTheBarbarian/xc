---
title: ChangeLog
description: Release notes for the xcc toolchain, with bug fixes and new features per version.
---

## Version 1.1.1

Everything since 1.1.

### Removed

- **`Sha1`, `Sha256`, `Sha512`, `Ed25519` and `SecureRandom` left the standard
  library for the Crypto framework** (#1794). The classes keep their names
  and methods, and `Ed25519.sign` is now constant-time. A program that
  imports one of them, `#import "Sha256.xc"`, now stops with "Sha256.xc has
  moved to the Crypto framework: write #use <Crypto> instead; on a target
  without libraries, #import Crypto.xc with -I frameworks/crypto/src -I
  frameworks/crypto/lib". Write `#use <Crypto>` instead; on a target without
  libraries, `#import "Crypto.xc"` with `-I frameworks/crypto/src -I
  frameworks/crypto/lib`. The standard library's own uses (bundle signing,
  plugins, IPC, WebSocket) are unchanged.

### Changed

- **No module needs a load-time constructor for its class names.** The
  table `Object.newInstanceOfClass` looks a name up in (#2148) held the names
  as an array of string pointers and the classes' factories as an array of
  function pointers, which every module filled when it loaded. It now holds
  the names as one run of bytes with their offsets, and makes an instance
  through one function that finds the class by a binary search of its
  index: static data with no relocation, so a module starts without running
  anything, and a lookup that finds a class takes the same time at 16 classes
  as at 256.

- **`Object.newInstanceOfClass(name)` finds a class through a hash table**
  (#2148) instead of comparing the name with every class on each call, so the
  time per call does not grow with the number of classes. Each module's table
  is built by the compiler and carried in the module's own image; classes from
  libraries and plugins are found in theirs, with the same results as before,
  including for an unknown name.
- **A product of one to eight rows costs less per call on the GPU on arm64
  macOS** (#2189). `Inference.linear` in the k order runs a new Metal
  kernel: a workgroup's threads read eight rows of the weight side by side
  and form the products, and a thread for each output adds them in k order,
  with the same results bit for bit. In the 64-lane order, one row no longer
  computes seven unused ones. A run's arguments go inside the command
  instead of into buffers of their own, and each kernel's section is found
  once. A call with x `[1, 2048]` and a bf16 weight `[1024, 2048]` under
  `XC_PAR=gpu`, its result read after each call, takes 0.19 ms (from 0.39)
  in the k order and 0.15 ms (from 0.23) in the 64 lanes; some 0.1 ms of
  that is Metal's own time to run a command buffer and report it done.
- **A `par` run of few items on Metal spreads over the GPU's cores**
  (#2189). A run of fewer than 64 full groups now goes in smaller groups,
  down to 32 threads, instead of groups as wide as the pipeline allows: 1024
  items made one group, on one core. `Inference.linear`'s own Metal kernel,
  used where a program does not link the prebuilt runtime library, also
  reads each row in order: the 64 lanes' sums go side by side, and in the k
  order eight elements are read before any is added, with the same results
  bit for bit. In such a program, an expert block of a mixture-of-experts
  layer (bf16, 2048 to 1024 gate and up, SwiGLU, 1024 to 2048) at one token
  under `XC_PAR=gpu` takes 0.5 ms, from 3.2 ms.
- **A `Math` function called twice with the same arguments is computed
  once** (#2117), when optimising: `Math.exp(-x)` written twice, or repeated
  by inlining, is one call, in a block or in a branch of the one that made
  it. `sqrt`, `sin`, `cos`, `tan`, `atan`, `ln`, `exp`, `pow` and the rest
  of `Math`'s functions of `float` and `double`; not the random numbers.
- **Under `:goal(accuracy)`, a `par` block's float sums and products no
  longer depend on the number of CPU threads** (#2118). A `float` or
  `double` `:reduce(+ …)` or `:reduce(* …)` now combines its values in one
  fixed order, set by the number of items alone: 256-item groups, each
  combined by a fixed tree, then the groups by the same tree. Before, each
  thread summed its own share and the shares were added in turn, so a block
  gave different bits on 1 thread and on 16. The order is described on the
  `par` page. It costs no time on the CPU: a sum and a product over 10
  million doubles take about as long as before on 16 threads, and less on
  one, where the tree's independent adds overlap. A GPU uses the same order
  (Metal, Vulkan, CUDA and WebGPU), so such a block gives the same bits on
  a GPU as on the CPU, and a run split into tiles across the CPU and the
  GPUs keeps it too, tiles on another machine's GPU included.
  a GPU as on the CPU; a run split into tiles across devices does not yet.
  one, where the tree's independent adds overlap. GPU runs, and runs split
  into tiles across devices, still combine in their own order.
- **Tensor statements next to each other share one loop**, when optimising
  (#2116). Element-wise statements of the same rank in a row run as one par
  block over the elements when every destination and operand is contiguous
  and of one shape and none shares a destination's storage; a statement
  reading an earlier one's new tensor takes its element as just computed.
  Otherwise each statement runs on its own, as before, with the same
  results. The conditions are on the
  [tensors page](/compiler/language/tensors/#one-pass-for-each-expression).
- **A tensor temporary read only by a later statement is computed in that
  statement's loop and never made**, when optimising. In
  `s = 1.0 / (1.0 + Math.exp(-x)); dx += dy * s * (1.0 + x * (1.0 - s));`,
  the two statements now run as one pass over the elements, with `exp`
  computed once for each. The conditions are on the
  [tensors page](/compiler/language/tensors/#one-pass-for-each-expression);
  under the default accuracy goal no result changes. A name a tensor
  expression reads twice is passed once, and `XC_PAR_REPORT` names a tensor
  expression's blocks by file and line (`tensor step.xc:12 (contiguous)`).
- **A large program with `par` blocks compiles in minutes, not hours**
  (#1988). Preparing each `par` block looked up every function its code calls
  by scanning all the functions of the program, once per call. A program of
  about 1,500 files that took more than 30 minutes now takes 7 minutes 21
  seconds. The code xcc generates is unchanged.
- **`Process.run` passes the environment from a static Linux program**. A
  program built with `-static` started the other program with no
  environment at all; it now passes its own, as a dynamically linked one
  does.
- **A library built from an edited standard library links** (#1762). A
  program used to be refused whenever a standard-library file it shares with
  a library differed from its own. Now, when the file declares the same
  classes, protocols and method signatures in both, the program uses the
  library's copy of those classes. When the declarations differ, the program
  takes the file from the library, as it takes a file the library provides,
  and compiles against the library's declarations of it. Only `Url.xc` and
  `ParSoftFloat.xc`, which a program compiles from source, are still refused
  when their declarations differ, and the error names the difference, for
  example `Url's methods differ from libSsLib.dylib's at Url.query`.
- **A library's own use of a standard-library class stays its own** (#1674).
  A program sees a class, function or type from a standard-library file its
  library uses only when the program imports that file itself, or reaches the
  declaration through the library's own API (a superclass, a field, a
  parameter or a result). A program that named such a class without
  importing its file, `Number` from a library that imports `Number.xc`, now
  gets "Undefined identifier 'Number': Number is in Number.xc, which libX
  uses privately; #import "Number.xc" to use it here". Add the import: the
  program still uses the library's copy of the class. A class of the
  program's own may now share a name with one its library keeps to itself.
- **An undeclared type name before `*` is an error** (#1755). `Gadgte* g`,
  with no `Gadgte` anywhere, used to compile as a `void*`, so a misspelt
  class name, or a class a library keeps to itself, went unnoticed. It is
  now "Unknown type 'Gadgte'". Declare a class whose declaration is
  elsewhere with `class Gadget;`, or an opaque handle with `struct S;`.
- **A range loop without a type needs literal ends from 0 to 255** (#2018).
  `for (i in 0..n)` with a variable `n` compiled without a word and gave `i`
  one byte, so it counted to 255, wrapped and never ended. It is now "the
  range loop's variable 'i' needs a type unless a u8 counter covers it
  (literal ends from 0 to 255, an inclusive end below 255): write for (u32 i
  in ...)". An inclusive loop up to 255 (`0...255`) is refused too: it would
  need 256 to stop, so a one-byte counter wrapped and never ended. A `step` that is not an integer literal, or is zero, is refused too
  (it was misread, or never ended).

- **A library whose class changed layout is refused at load** (#1784). A
  program built against one build of a library reached its classes through
  that build's layout: a newer build with a field or a method added to a
  class still loaded, and the program read the wrong fields and called the
  wrong methods. Each class a library exports now has a layout check,
  `__xcc_class_layout_<name>_<hash>`, which a program that names the class
  refers to, along with the check of each of the class's ancestors, in
  whichever library defines them; such a program is refused when it loads a
  library whose class, or one of its parents, changed. Rebuild a program
  against the library it loads.
- **A `static` global is private to its module** (#1635). It is no longer
  exported from a library or an object, and a library's interface leaves it
  out. A global another module reads must not be `static`.
- **`RunLoop.main()` is the same loop whichever thread asks first** (#1912).
  When another thread made the first call at the same moment as the main
  thread, each could get a loop of its own, and blocks posted to one were
  never run by the other: an asynchronous IPC call's reply block, for
  example, which left the program waiting in `run()`.
- **`--emit-app` replaces an existing bundle whole** (#1884). Building with
  `-o X.app` when `X.app` already existed failed with `cannot write`. The
  bundle is now built beside its target and swapped in at the end, so a
  rebuild replaces it, a failed build leaves the old one as it was, and a
  running copy of the old app keeps its files.
- **An `--emit-app` bundle carries the libraries xcc provides** (#1919). The
  app's executable named the absolute path of the building xcc's runtime
  library, and the bundle had no copy, so the app ran only where that xcc was
  installed at the same path. `libRuntime` and any other library from xcc's
  own install (its `3p` libraries) now go in the bundle's `Frameworks/`, and
  the executable, its `--app-service`/`--app-daemon` workers and those
  libraries look for them relative to themselves. An app carrying them is
  sealed (ad hoc without `--sign`), with each library as nested code.
- **A String, Data, Array, Map, Set, Bag or BinaryHeap that would grow past
  what it can hold stops the program** (#1906). A sum of two lengths, or a
  doubled capacity, could wrap: too little was reserved and the copy after
  it wrote past the buffer. It now prints `xcc: <operation>: size too large`
  and exits with status 70, as an integer division by zero does. The limit is
  what a `u32` can count on 64-bit targets, 2 GB per buffer on 32-bit ones,
  and 64 KB less a little on the 6502.
- **A large program's compile holds less memory** (#1989). The IR a program
  is lowered to was kept alive, every function of it, through code
  generation and assembly beside the copy those stages use, because a loop's
  blocks refer to one another. It is now freed once it has been copied, and
  the copy once its assembly text is made, which took a program of about
  1,500 files from 17.3 GB to 16.6 GB at its peak.
- **`Inference.linear` under speed is faster on arm64** (#2188), with the
  same results as before, bit for bit. Below 16 rows the 64 lanes run in a
  NEON kernel, four rows sharing each widened piece of the weight, and all
  the rows go in one pass over the weight. From 16 rows an f16 or bf16
  weight stored `[out, in]` is no longer copied, widened to f32, on every
  call: the matrix kernel reads it 64 rows at a time, each block widened
  where it stays in the cache. An expert block of a mixture-of-experts layer
  (bf16, 2048 to 1024 gate and up, SwiGLU, 1024 to 2048) on an M4 Max's CPU
  takes 0.14 ms for 1 token (from 0.33), 0.48 ms for 16 (1.72), 1.02 ms for
  64 (2.05) and 1.89 ms for 256 (3.02).

### Fixed

- **`Ed25519.verify`, which has only public inputs, no longer runs through
  the constant-time arithmetic of `sign`**: 0.65 ms per 64-byte message on
  arm64 macOS, from 7.6 ms (1.45 ms in 1.1); `Multisig` and ECVRF
  verification share the faster path, and signing stays constant-time.
- **A large `par` block no longer sticks to one thread after a slow first
  run**. The small path tried one thread against the CPU threads' best
  time at that size, which after one run was that run's, and a first run
  can take several times a warm one (pages and caches touched for the first
  time). One thread beat it and the block stayed on one thread for good: a
  million-element tensor update took 7.9 ms against 2.5 ms on the threads.
  The trial now waits for a second run on the threads at that size.

- **A `break` that would leave a `par` block's loop is now a compile error**
  (#2209), as one that would leave a `par :grid` body already is. It
  compiled and ended only the chunk of work items the thread was running,
  so a sum gave 15 on one thread and 500019 on four. Use `continue` to end a
  work item. A `break` inside a loop or a `switch` of the body's own is
  unchanged.
- **Fusing a tensor temporary into the statement that reads it no longer
  moves the temporary's reads past a call** (#2207). At -O1 and above,
  `tensor<f32, 2> s = a * b; dest().t = s;` computed `a * b` after `dest()`
  had run, and so saw anything `dest()` changed. Fusion is now skipped when
  the reading statement's target calls something (a function or method in
  its base, a getter in its chain, a class's own index operator), or when an
  operator of a class's own (`m + 1` on an object) stands between the two or
  in either, since such an operator is a method call. A tensor's own
  operators and elements still fuse.
- **`EventQueue` has an arm9 (XTOS) backend** (#996). `make()` now returns a
  queue there, backed by `poll` over the watched descriptors and a pipe for
  `wake()`, instead of 0, so a wait ends on a readable descriptor or a wake
  as on the other targets.

- **A program built as objects with `--shared-runtime` and linked by gcc
  with its defaults runs on x86-64 Linux** (#2155). It died on its first use
  of a class with a static initialiser: `libRuntime.so` listed its data
  symbols with no size and in the wrong section, so the linker copied a
  class's start-up flag into memory that `-z relro` then made read-only.

- **A loop with a `break` or `continue` inside a nest no longer loses it
  when `--par-style=auto` lifts the outer loop** (#2151). The inner loop was
  made a second grid level, so a loop of 8 over a loop of 16 ran as 128 work
  items and a `break` ended a thread's whole run of them: a count of 1
  instead of 4 on one thread. Such a level now stays a loop.

- **A method called as `self.m()` no longer retains `self` on entry**
  (#2185). Its receiver is the outer method's, which can be an instance held
  by value: a tensor's `reshape` calls `self.copy()` on a stack temporary,
  the result of `permute()`. The retain bumped a word of the caller's stack,
  and on x86-64 its release could free the stack address, a crash that
  depended on the stack's layout and came on every run built with `-g`.

- **Products of a few rows by the weights of a mapped tensor file no longer
  stall on the GPU, and `par` auto no longer keeps a GPU choice that turns
  out slower.** On macOS the GPU keeps a buffer over each block of memory it
  reads in place, sixteen at most, and dropped them in turn: the buffer over
  a whole mapped weights file was dropped every sixteen new buffers and made
  again, 50 to 120 ms each time for a file of a few gigabytes. Now the buffer
  used longest ago gives way. 1,400 `Inference.linear` products of 1 to 8
  rows by bf16 weights of a 6 GB file took 21 s on the GPU and now take
  0.36 s (0.41 s on the CPU). Auto, which times each device once at a size
  and keeps the winner, now also adds up the whole time of every GPU run it
  chose that way, and runs the block on the CPU now and then to compare:
  when the GPU's time comes near the CPU's, when it doubles, and otherwise
  after GPU time worth 32 CPU runs (then 64, 128, up to 4096), so the checks
  cost at most a few percent. When the CPU is faster, auto learns the CPU. A
  GPU must also be more than 10% faster than the CPU to win a measurement;
  a near tie goes to the CPU. Learned records now carry each device's time.
- **A getter that returns a class instance by value gives the right value**
  (#2121). Reading a field the class answers with such a getter, as an
  operand of a tensor expression (`x * o.grad`) or as a call's argument,
  passed something other than the instance, so the program stopped with a
  shape that does not broadcast or crashed. The instance now goes into a
  slot of the caller's frame, as a call's result does, and a read calls the
  getter once.
- **A block can return a tensor** (#2119). `block make tensor<f32, 2>(u64 n)
  = { ... };` was refused with "a cast to tensor<f32, 2> takes a tensor, not
  u8", reported at an unrelated line of the standard library. A block now
  returns a tensor, or any value held by value, as a function does. A
  message about a block's type now points at where that type is first
  written.
- **An argument read straight from a field stays alive through the call**
  (#2001). Passing a field, a global, an array element or a local whose
  address is taken, as in `h.put(two, h.leaf)`, to a callee that then dropped
  that field freed the argument while the callee was still using it. The
  caller now keeps such an argument alive until the end of the statement, as
  the rule that a parameter stays alive for the whole call says.
- **A block called straight from a field stays alive while it runs** (#2197).
  Calling a stored block through its field (`onTap()`), an array element or
  a global while the block itself replaced that slot freed the block before
  its body finished, so reading a capture afterwards used freed memory. The
  block is now kept alive until the call returns, as a copy in a local
  already was.

- **A wasm32 program that uses a `Mutex` runs in the browser** (#2165). The
  loader allocates its word through the module's `_xtc_alloc` and
  `_xtc_free`, which only a program linking libraries exported: the first
  `Mutex.new` stopped with "_xtc_alloc is not a function". Every module now
  exports them, with C code or without. And `-Xlinker --export=<name>` now
  exports `<name>` (an error when the module has no such function); other
  linker flags, which a wasm32 build has no linker for, are reported
  instead of dropped.

### Added

- **BLAKE3 in the Crypto framework** (#2245). `Blake3.hash`, with 32 bytes
  or any length of output, `Blake3.keyedHash` under a 32-byte key,
  `Blake3.deriveKey` for a context string, and an incremental `Blake3` object
  (`init`, `initKeyed` or `initDerive`, then `update` and `finalize`). It is
  checked against every case of the BLAKE3 team's test vectors, in all three
  modes and with extended output. See
  [Cryptographic support](/compiler/language/crypto/#crypto-framework).
- **An assignment target that reads a field through its getter is warned**
  (#2134). In `bx.p.a = 1` only `a` is written; `bx.p` is a read, so a getter
  `p()` is called and the write lands in what it returns. xcc now warns
  (`getter-in-target`, on by default; `-Wno-getter-in-target` silences it), and
  the [properties documentation](/compiler/language/classes/#properties)
  states that getters and setters apply only to the last step of an access.
- **`Files.readData` keeps no copy of what it reads** (#2154). It read into
  a buffer of its own and copied that into the `Data` it returned, and never
  freed the buffer: a copy of every file read stayed in memory, a key read
  into a `secret:` variable too, and each time the buffer grew the old one
  was freed unwiped. It now reads straight into the `Data`, wipes a buffer it
  outgrows, and wipes and frees what it read when a read fails.

- **`UdpSocket`: UDP datagrams** (#2108). A UDP socket of the same shape as
  `Socket`: `bind`, `bindLoopback`, `bindV6`, `bindV6Loopback` (IPv4 or
  IPv6-only), `send`/`sendTo` and `receive`/`receiveWithin` with the peer's
  address in a `UdpPeer`, multicast `joinGroup`/`leaveGroup` (with an
  interface where needed), `setTtl`, and `fd()` for `FdWatch` on the run
  loop. macOS, Linux and Windows (also iOS and Android). `Mdns` now uses it.
  See [UdpSocket](/compiler/api/udpsocket/).
- **`Tokenizer` loads the gpt-oss and GPT-4o tokenizers** (#2146). Their
  `Split` pre-tokenizer uses the o200k expression, which is now followed by a
  hand-written scanner over the Unicode categories (upper- and lower-case
  letters, marks, numbers): words of letter runs with a contraction after
  them, one to three numbers, other characters with line breaks and slashes
  after them, and white space as before. The ids match the Hugging Face
  `tokenizers` package. See [Tokenizer](/compiler/api/tokenizer/).
- **Batched prefill and conditional log-probabilities in `Inference` and
  `Qwen35`** (#2110). `Inference` gains `logSoftmax` and `logProb` (the log p
  of given token ids for each row of logits), a batched `attention`
  ([batch, heads, seq, d] with per-sequence lengths), `causalConv` and
  `deltaRule` over a batch of right-padded sequences, and `deltaRule` over a
  run of positions; every batched result equals the one-row or one-position
  call bit for bit. `Qwen35.prefill(ids)` runs a whole prompt through every
  layer as a matrix of tokens and returns the logits for every position;
  `Qwen35.logProbs(ids, lengths, promptLengths)` and
  `Qwen35.logProb(ids, promptLength)` compute log p(continuation | prompt)
  for many prompts in one batched pass without sampling, leaving the model's
  position and caches untouched. A new `Qwen35.speed` field picks linear's
  order (true by default): with it false, prefill and logProbs equal `step`
  row for row bit for bit; with it true they do below 16 tokens, and from 16
  tokens are within the matrix kernel's rounding. See
  [Inference](/compiler/api/inference/) and [Qwen35](/compiler/api/qwen35/).
- **`Math.exp`, `Math.ln`, `Math.pow` and `Math.tanh` give the same bits on
  every target** (#2107). The four functions, `float` and `double` (`pow`'s
  integer-exponent overloads included), now run one deterministic routine
  written in xc instead of the platform's maths library: `exp`, `ln` and
  `tanh` are within 1 ulp of the exact value and `pow` within 2 ulp in the
  worst measured cases, and a NaN result is the canonical quiet NaN. Every
  CPU target that runs them agrees bit for bit: arm64 (macOS, iOS, Linux,
  Android), x86-64 (Linux, linked against glibc or freestanding), win64,
  wasm32 and arm9; xt6502 and m68k keep their size-first versions and stay
  outside the guarantee. In a `par` block with `:goal(accuracy)` GPU kernels
  print the same routines as helpers, so `float` results are the CPU's bits
  on Metal, CUDA, Vulkan and WebGPU (and `double` on CUDA); a block that
  cannot print one, such as `double` on the other GPUs, runs on the CPU.
  Under `:goal(speed)` the GPU keeps its fast approximations. The routines
  are FreeBSD's (from Sun's fdlibm), ported to xc: no tables, no fused
  multiply-add. See [Math](/compiler/api/math/#where-the-results-come-from).
- **`Math.sin`, `Math.cos`, `Math.atan` and `Math.atan2` give the same bits
  on every target** (#2145). The four functions, `float` and `double`, now
  run deterministic routines written in xc instead of the platform's maths
  library, as `exp`, `ln`, `pow` and `tanh` already did (#2107). The worst
  measured errors are 0.826 ulp (`float`) and 0.789 ulp (`double`) for `sin`,
  0.846 and 0.779 for `cos`, 0.853 and 0.853 for `atan`, and 0.750 and 0.700
  for `atan2`; all are within 1 ulp, and a NaN result is the canonical quiet
  NaN. `sin` and `cos` reduce the angle exactly, with a 96-bit integer
  Payne-Hanek for large `float` arguments and the `double` routine's table of
  2/π words, so they stay within 1 ulp for any angle; `atan` and `atan2`
  carry the quotient's rounding error into the final sum, rounded once. Every
  CPU target agrees bit for bit: arm64 (macOS, iOS, Linux, Android), x86-64
  (Linux, static or dynamic), win64, wasm32 and arm9; xt6502 and Atari ST
  keep their size-first versions. No fused multiply-add, and the `float`
  routines return the same bits with subnormals flushed to zero in
  arithmetic. They are FreeBSD's fdlibm routines ported to xc; see
  [Math](/compiler/api/math/#where-the-results-come-from).
- **Plugins by protocol version (`protocol/1`), with `:ipc` protocols**
  (#1860). A bundle built from `:ipc` protocols exports the boundary entry
  points and records each protocol it provides and requires (version, methods
  and method hashes) in its manifest under `"abi": "protocol/1"`. A host
  loads it by version, not by xcc: `Plugin.provide(iface, impl)` provides a
  host protocol, `p.open(Spice.ipc())` returns the proxy (calls are IPC
  messages and `SharedBuffer`s move read-only beside them), and the plugin
  calls back through `Plugin.host(Fence.ipc())` after declaring
  `bundle requires Fence;`. Version mismatches are refused at load (requires)
  and at open (provides) naming both versions. Every protocol/1 image is a
  plain build: its own runtime and standard library in `Exec/` only, only the
  four boundary entry points exported, system imports only (linking an xc
  library is refused), and its par lanes and session threads stop when its
  last session closes; each plain plugin carries its own runtime and standard
  library (about 2.8 MB for a small protocol on x86-64 Linux, about 4.8 MB
  with `par` and `SharedBuffer`). The private store now records where each
  bundle came from beside its copy (`network <url>` or `local <path>`; a path
  bundle the system still marks as downloaded counts as network), and a
  network record stays until the entry is removed. A plugin loaded from the
  network runs out of process only: `Plugin.open` starts a plugin runner, a
  small protocol-agnostic xc worker built from the source xcc ships at
  `lib/xc/generic/plugin-runner/PluginRunner.xc` (installed layout) and found beside the host as
  `<host>-plugin-runner`, `<host>-plugin-runner.exe` on Windows, or named by
  `XCC_PLUGIN_RUNNER`). The runner verifies the private copy again, loads the
  plain image and serves the same boundary over a socket pair (macOS and
  Linux) or a message-mode named pipe (Windows), with calls, `SharedBuffer`
  regions and host protocol
  callbacks the same as in process; `openIsolated` opens a local plugin the
  same way for crash isolation. A crashed runner fails the calls in flight
  with `interrupted` and the next call starts a new one (at most five starts
  a minute); closing the proxy ends the runner. `openInProcess` refuses a
  network plugin, a shared-state plugin from the network is refused at load,
  and a network protocol/1 plugin is still refused on platforms without a
  runner (iOS and the others). See
  [Plugin](/compiler/api/plugin/#by-protocol-plugins).
- **`IPC` in an iOS app extension** (#1792). A worker can be the app's app
  extension: `xcc -A ios --emit-app --app-extension <name>=<worker>` puts it
  in `PlugIns/<worker>.appex/` as a sealed, signed extension, and `serve` in
  that process listens on a Unix-domain socket in the app group's container.
  A client connects with the worker's name as everywhere; each side is
  checked from the peer's audit token (its app group by default). iOS starts
  no worker on demand, so a connect with none running fails `notInstalled`;
  `IPC.install` succeeds when the app carries the extension. See
  [IPC](/compiler/api/ipc/#a-worker-in-an-app-extension-on-ios).
- **`IPC` on iOS in-process** (#1792). The worker is the same code linked
  into the program and serves in the same process: `serve`, `connect`, the
  proxy and its calls work as on the other platforms, through the whole
  encode, decode and dispatch path, and `IPC.status` is `running` for a name
  the program serves. `SharedBuffer` on iOS uses `mmap`, not Mach memory
  calls; one sent to an app extension is a POSIX shared memory descriptor.
  See [IPC](/compiler/api/ipc/).
- **`IPC` on Android over Binder** (#1792). A worker is another app's bound
  `<service>`: an APK built with `--ipc-service <package>` (its own package)
  carries a signature-protected `org.compile_xc.XcIPCService` and the fixed
  bootstrap classes, and runs the program's `main` in the service process;
  an APK built with `--ipc-peer <worker-package>` binds to it. Calls cross as
  Binder transactions, a `SharedBuffer` as an `ASharedMemory` region whose
  descriptor travels with the message, and a `secret: SharedBuffer*` as a
  read-only region locked in the receiver. The default requirement on both
  sides is the same signing certificate. One APK can also serve its own
  package: built with both options naming it, its service runs in a `:ipc`
  process (`XC_IPC_SERVICE=1` in that process's environment) while the
  activity's `main` connects to it. `--min-sdk` defaults to 29 with the IPC
  options. See [IPC](/compiler/api/ipc/#a-worker-of-its-own-on-android).
- **Secret storage: `secret:` values are wiped, locked and kept out of core
  dumps** (#1605). A local, parameter, field or global declared `secret:` is
  wiped when its scope ends, and its function's stack frame is cleared before
  it returns. Secret arrays and `Memory.secretBytes` lock their pages
  (`mlock`; `VirtualLock` on Windows) and stay out of core dumps on Linux and
  Android. A `Data`, `String` or `SharedBuffer` stored into a `secret:`
  variable moves into secret storage: its copies are secret too, and it is
  wiped when its last holder lets it go. `Coder.archiveSecretIn` writes a
  secret into an archive that is secret storage itself, and `:ipc`
  parameters and reply parameters declared `secret: Data*` or `secret:
  SharedBuffer*` cross the call as secrets, the message and its frame in
  secret storage (a secret `SharedBuffer` in shared memory beside the
  message). See
  [Secret storage](/compiler/language/crypto/#secret-storage) and
  [IPC](/compiler/api/ipc/#secrets).
- **xc libraries as Python modules: `--emit-python`** (#774). It builds the
  library as `--emit-lib` does, and beside it a Python module that loads it
  with `ctypes`, so no C compiler or Python headers are needed. Each `extern`
  definition taking and returning integers, floats, `bool`, `string` and
  `tensor<T, R>` becomes a Python function; an error it throws is raised as
  `RuntimeError`. Tensors cross through DLPack with no copy either way: a
  numpy array or a PyTorch tensor is taken as one, and a returned tensor is
  one numpy's or PyTorch's `from_dlpack` takes. `Tensor.fromDLPack`,
  `Tensor.toDLPack` and `Tensor.dropDLPack` do the same for any C code.
- **`--portable-rpath`** (#1919). A program built with it records no search
  path into xcc's install: `libRuntime` and the `3p` libraries it loads are
  looked for beside it only, as for a program shipped with them. A
  `--bundle` plugin no longer records that path either: its shared build uses
  the host's `libRuntime`, and it ships any other library with `--bundle-lib`.
- **Matrix kernels for `int8` and `bf16` on x86-64** (#154). At `-O2` a
  matrix-multiply nest of `i8`/`u8` values summed in `i32`, or of `bf16`
  values summed in `f32`, calls a kernel xcc emits, chosen when the program
  starts: Intel AMX on Linux (after a self-test against the scalar answer),
  else AVX-512 VNNI or AVX512-BF16, else AVX-512, AVX2 or scalar code. The
  `int8` result is exact on every unit, and so is `bf16` under the default
  goal; AMX and AVX512-BF16 serve `bf16` only under `:goal(speed)`. `int8`
  and `bf16` tensors' `matmul` take the same kernels.
  `XC_MATMUL_KERNEL` narrows the choice and `XC_MATMUL_NOTE` names it. On a
  Xeon Platinum 8581C, one thread, 1024×1024: `int8` 500 to 1000 GOPS on
  AMX, about 150 with VNNI, 37 on plain AVX-512 and 27 on AVX2; `bf16` 52
  GFLOPS exact, 100 with AVX512-BF16 and about 300 on AMX.

- **`IPC.install` through `SMAppService`** (#1792). On macOS 13 and later, an
  app that carries a service's plist in `Contents/Library/LaunchAgents` (or
  `LaunchDaemons`, for `scope(IPCScope.system())`) registers it with the
  system; `IPC.status` reports what the system says, `needsApproval`
  included. See [IPC](/compiler/api/ipc/#install).
- **`IPCRequirement.publisher` on macOS** (#1792). A worker or a client can be
  required to be the code a signed bundle with a given key lists. A client a
  worker refuses now gets `authenticationFailed` with that reason at once,
  rather than waiting for the hello to time out. See
  [IPC](/compiler/api/ipc/#identity).
- **`IPC.currentPeer`** (#1792). In the worker, inside an implementation's
  method, the `IPCClient` whose call it is (its `id()`, `pid()` and
  `euid()`). See [IPC](/compiler/api/ipc/#currentpeer).
- **`IPC.exitWhenIdle`** (#1792). A worker the system starts on demand can
  exit once it has had no client for a given time; the next client starts it
  again. See [IPC](/compiler/api/ipc/#exitwhenidle).
- **Unix-domain sockets** (#1792). On Linux, Android and macOS,
  `Socket.connectUnix` and `Socket.listenUnix` make a stream socket at a path.
  `writeWithFds` and `readWithFds` send open descriptors with the bytes, and
  `peer()` gives the process and user at the other end as the kernel recorded
  them, with a pidfd on Linux. See
  [Socket](/compiler/api/socket/#unix-domain-sockets).
- **IPC between processes on Linux** (#1792). A worker started by systemd
  (socket activation) or with `XC_IPC_SERVE` naming its service listens on a
  Unix-domain socket under `$XDG_RUNTIME_DIR/xc-ipc`, and `connect` reaches
  it. Each side checks the other from what the kernel says about it:
  `sameUser`, `executableHash` (the SHA-256 of the executable its process
  maps) and `installedAt`, with and/or. A crash mid-call fails the call with
  `interrupted`, and the size limits and `exitWhenIdle` work as on macOS.
  See [IPC](/compiler/api/ipc/#a-worker-of-its-own-on-linux).
- **`IPC.install` on Linux** (#1792). It installs the worker as a systemd
  user service: a socket unit, so systemd starts the worker with the first
  call and again after it exits, and a service unit, each marked as written
  by `IPC.install`. It records the worker's SHA-256, which a client then
  requires by default. `IPC.uninstall` removes exactly what it wrote, and
  `IPC.status` says `installed` or `running`. It needs a systemd user session.
  See [IPC](/compiler/api/ipc/#a-worker-of-its-own-on-linux).
- **`SharedBuffer` between processes on Linux** (#1792). A buffer is a memfd,
  and its descriptor goes with the message: the bytes are not copied, and
  the receiver maps it read-only. Sending seals it against writing, growing
  and shrinking, so a sender that kept another mapping cannot change what
  the receiver checked; it sends a sealed copy instead. See
  [IPC](/compiler/api/ipc/#sharedbuffer).
- **`IPC` size limits** (#1792). Each side of an `IPC` connection keeps a
  `CoderLimits`, `IPC.connection(proxy).limits()` in the client and
  `IPC.limits(name)` in the worker. A call or reply over a limit fails with
  `tooLarge`, and the connection carries on. One over the sender's own
  `maxBytes` is not sent. `CoderError.isOverLimit()` tells a broken limit from
  malformed input. See [IPC](/compiler/api/ipc/#limits).
- **`IPC.status`** (#1792). `IPC.status(name)` says whether a worker is
  `notInstalled`, `installed`, `running`, or `needsApproval` (turned off by the
  user in Login Items, on macOS), and `IPC.openApprovalSettings()` opens the
  page where the user turns it on. See [IPC](/compiler/api/ipc/#status).
- **`IPC` connection events** (#1792). A client's
  `IPC.connection(proxy).onInterrupted(block)` runs when the worker exits or
  crashes, after the calls in flight have failed. A worker's
  `IPC.onClientGone(name, block)` runs when a client goes away, with an
  `IPCClient` (its `id()`, `pid()` and `euid()`). See
  [IPC](/compiler/api/ipc/#onclientgone).
- **`SharedBuffer`: large data through `IPC` in shared memory** (#1792). A
  `SharedBuffer` may be an argument or a reply value of an `:ipc` method. Its
  region goes beside the message: sending empties the sender's buffer, and the
  receiver's is read-only (`copy()` gives a writable one). In one process the
  region moves and nothing is copied. Between processes on macOS the receiver
  takes a copy-on-write snapshot of each region before reading it, so a sender
  that kept another mapping cannot change the bytes afterwards. A page is then
  copied only if the sender writes to it. In one process, and between
  processes on macOS and Linux.
  See [IPC](/compiler/api/ipc/#sharedbuffer).
- **`IPC` between processes on macOS** (#1792). A worker can be its own
  program: `IPC.install` makes it a per-user launchd job, the system starts it
  with the first call, and calls reach it over XPC. Each side's requirement is
  checked by XPC against the other's code signature before any message is
  read. By default that is the same team ID, or, for a client that is not
  team-signed, exactly the worker it installed. A connection begins with a
  hello that compares the two versions, and a worker that crashes in a call
  fails that call with `interrupted` and is started again by the next. New:
  `IPCRequirement.cdhash`, `IPCService`, `IPC.install` and `IPC.uninstall`. See
  [IPC](/compiler/api/ipc/#a-worker-of-its-own-on-macos).
- **`xcc-sign` seals nested code and signs ad hoc** (#1792). `--seal-resources
  … --nested <rel>` records another signed executable in the bundle (a helper
  in `Contents/MacOS/`) by its code directory hash, as `codesign` records
  nested code, and `--adhoc` re-signs an executable ad hoc over the bundle's
  `Info.plist` and seal, with no identity. An app sealed this way passes
  `codesign --verify --deep --strict`, and the system loads a service plist
  from it.
- **`--app-service` and `--app-daemon`** (#1792). With `--emit-app` on macOS,
  `--app-service <name>=<worker>` puts the worker in `Contents/MacOS/` and a
  launchd plist for the service `<name>` in `Contents/Library/LaunchAgents/`
  (`--app-daemon`: `LaunchDaemons`, for the whole machine), and seals the
  app with the worker as nested code, ad hoc unless `--sign` is given. Such an
  app passes `codesign --verify --deep --strict`, which the system requires
  before it reads the plists. See [the command line](/compiler/usage/cli/).
- **`XPC.xc`: XPC on macOS** (#1792). Generated from the system's
  `<xpc/xpc.h>`, as `Dispatch.xc` is, so connections, messages, endpoints and
  their constants are declared as the header has them, and every handler is
  an xc block.
- **`cblock`: xc blocks for C APIs that take blocks** (#1792). A C function
  declared with a parameter such as `cblock work void(void)` takes an
  ordinary xc block, and xcc passes it in the Blocks ABI that Dispatch, XPC
  and Apple's other C APIs expect. The C side may keep the block and run it
  on its own threads; the captures are released once, when it lets go.
  Import `CBlock.xc`. On macOS and iOS.
  See [Blocks](/compiler/language/blocks/#c-blocks-cblock).
- **`Dispatch.xc`: Grand Central Dispatch on macOS and iOS** (#1792).
  Generated from the system's `<dispatch/dispatch.h>`, so queues, groups,
  semaphores, sources and their constants are declared as the header has
  them, and every function that takes a block takes an xc block.
- **`IPC`: a client and a worker through an agreed protocol** (#1792). A
  protocol marked `:ipc` gets a proxy, the encoding of each call and the
  worker's dispatch from the compiler. `P.connect(name, nil)` returns the
  proxy, and `P.serve(name, impl, nil)` serves an implementation. Each
  reply block runs exactly once, and each method with a reply has a
  blocking `…Wait` form with a timeout. Everything that crosses is decoded
  strictly, and versions are checked per method. This version carries
  calls within one process; the transports between processes come next.
  See [IPC](/compiler/api/ipc/).
- **A library's public globals cross its interface** (#1635). Every global at
  the top level of a library's own files that is not `static` is exported,
  the zero-initialised ones too, and recorded in the library's interface. A
  client that imports the library names it directly, and reaches the
  library's variable on every target. A client's own `extern` of one must give
  the library's type; another type, or a second definition, is an error. Each
  global a client names is checked when it loads: a newer build of the
  library that changed the global's type is refused, naming
  `__xcc_global_abi_<name>_<hash>`.
- **`class X;`, a forward class declaration** (#1755). It declares a class
  whose declaration comes later or from elsewhere, so `X*` is a type before
  then. A pointer is all it gives: a method call, a field, `new`, `sizeof`
  or a variable of the class itself without its declaration is an error
  that names the file to import when the include path has `X.xc`. A
  forward-declared class pointer is a class reference, retained and released
  like any other. A library that only forward-declares a class works with the
  class its client declares. The standard library's `Codable.xc`
  forward-declares `Coder`; no program's code changes with it.
- **`Coder.unarchiveStrict`, for archives from somewhere the program does
  not trust** (#1792). The root may only be a class the caller lists, and
  each object inside is read with the new `decodeObjectOfClass`, which allows
  exactly the class it names; so an archive can make only classes the
  program named, and a class it merely names is refused before its `init`
  runs. Compressed input is refused, and `CoderLimits` caps the size, the
  object count, the nesting depth and each collection. A class written for
  such input adopts the new `SecureCodable` protocol. `decodeI8`, `decodeU8`,
  `decodeI16` and `decodeU16` (and their `encode…` partners) are new too.
- **`Process.run`: start another program and wait for it** (#1792). It
  takes the program's name or path and its arguments, and returns its exit
  status, 128 + the signal that ended it, or -1 when it could not be
  started. macOS and Linux.
- **`Memory.wipe` and `Memory.equal` on every target** (#1605).
  `Memory.wipe(p, n)` zeroes `n` bytes with stores the optimiser keeps, for a
  key or password about to be freed; `Memory.equal(a, b, n)` compares in a
  time that depends on `n` alone, for MACs and tokens. `Memory` was an
  xt6502-only class; its bulk fill and copy primitives still are.
- **`par` blocks that follow one another run as a chain** (#862). Blocks with
  nothing between them that touches their arrays, a time-step loop's blocks
  among them, keep their arrays on the GPU from one block to the next, under
  CUDA, Vulkan and WebGPU. `auto` places a chain as one unit, by its first
  block, timing the whole chain on each device, so a chain that loses as a
  whole runs on the CPU. `-fno-par-chain` turns chains off.
- **libXcParser** (#1728): xcc's own lexer, preprocessor and parser as a
  library, for tools written in xc. `#import <XcParser>`, then
  `XcParser.parse(text, fileName)` gives a tree of `XcNode`s with stable kind
  names (`if`, `call`, `method-call`, …), named slots (`cond`, `then`, `body`)
  and children, positions and diagnostics; `tokenize` gives the tokens and
  `preprocess` works out `#define`s and `#if`s, taking each `#import`'s text
  from the caller. It reads no file. It ships beside libRuntime for each
  target, under the same runtime exception as the standard library, and a
  program that imports it may have classes named `Node` or `Token` of its
  own. See [XcParser](/compiler/api/xcparser/).
- **`xcc --emit-ast`** (#1728) writes a source file's syntax tree as JSON, in
  libXcParser's form, and stops.
- **`--private <dir>`** (#1728), with `--emit-lib`: the declarations in a
  library's files under `<dir>` stay out of its clients' scope unless its API
  names them, as the standard-library files a library uses privately do. A
  client may declare classes of the same names; naming the library's is
  "Unknown type 'Token': Token is private to libPvLib".

## Version 1.1 — C in the browser, constant-time code, pointers into arrays of instances, and a checked library ABI

Everything since 1.0.4.

### Before you update

These change what an existing program or library needs. Each is described
further down.

- **Rebuild every xc library with 1.1.** Classes are laid out per class in
  every object now (#1559), and each library carries the layout it was built
  with: a program refuses at build a library whose interface names none, and
  the loader refuses at start a library of another layout, naming
  `__xcc_class_abi_2_<name>` (#1572). Third-party libraries (UXKit's
  included), anything built with `--emit-lib`, and an install's own
  `libRuntime` need building again with this compiler. A library now also
  provides the standard-library classes it carries, and a program uses the
  library's copy of them, code and state, its classes' static ivars
  included, instead of compiling its own (#1695); a program built from other
  standard-library sources than its library's is refused.
- **Third-party libraries are found under their ABI version,**
  `lib<Name>-<major>-<minor>.<ext>`, which is also their load name; `libtls`
  is `libtls-1-1` and no longer answers to `libtls` (#1577, #1576). A program
  built against an older `libtls` asks for a name a 1.1 install does not
  have, instead of running on it. A program records the name the library
  carries (its install name on arm64 macOS, the name in a DLL's export
  directory on win64), so one linked through `libUXKit.dylib` asks for
  `libUXKit-1-1.dylib` (#1699).
- **An integer given to a class pointer is an error** (`Box* b = n;`): write
  `nil`, or cast with `(Box*)` if the number really is an object's address.
  Literal `0` is still `nil`, and an integer given where an `Object` or a
  collection's element is expected still becomes a `Number`, so `a.add(i)`
  and `a.remove(i)` are unchanged (#897).
- **`return f();` with `f` returning nothing, in a function that returns a
  value, is an error** (#1492). The caller read whatever the result register
  held.
- **A class pointer is not a class value:** `Range r = p;` with `p` a
  `Range*` is an error naming `*p` (#1530), and a struct is not a class, nor a
  class a struct (#1207).
- **A local declared twice in one scope, and a method defined twice in one
  class, are errors** naming the first (#988, #1250). An inner block may still
  declare a name an outer one holds.
- **A static method has no `self`,** and cannot call an instance method of
  its class by its bare name: call it on an instance, or make it static
  (#1015).
- **Class-pointer arithmetic cannot be held in a strong pointer** (#1266):
  `Cell* q = cs + 1;` is an error, since the result points inside an array of
  instances and has no count of its own. It may still be compared, subtracted
  or cast.
- **xt6502's `Math` trades accuracy for size:** `sin`, `cos`, `tan`, the
  `atan` family and `sqrt` are short series with a documented accuracy and
  range, stated on the [Math page](/compiler/api/math/), not near-ulp
  results (#1521, #1539).
- **m68k and arm9: a heap array past what the target can count stops instead
  of wrapping** (#1582). On m68k an array of more than 65,535 elements keeps
  its whole count, but reading its `.length`, a `u16` there, stops the program
  with "xcc: .length: more than 65535 elements", and an array of more than
  65,535 class instances stops at allocation. On arm9 a count whose size in
  bytes passes 32 bits stops the program. A constant count that the target's
  allocator cannot carry (16 bits on xt6502, 32 on the other 32-bit targets)
  is a compile-time error.
- **A program and the xc libraries it links share one runtime** (#1642), so
  a weak reference across a library is cleared when its object dies. On
  macOS, Linux and android, a program or library that links an xc library is
  refused when it would carry a runtime of its own (`--no-runtime-lib`,
  `XCC_NO_RUNTIME_LIB=1`, `-static`, linked xcc objects, or no `libRuntime`
  for the target), and so is a link with an xc library built with a runtime
  of its own: rebuild it with this compiler. Android programs and libraries
  now take `libRuntime.so`, which an APK carries beside the app's library.
  win64 has no shared runtime yet, so a win64 program or DLL that links an xc
  library is refused in 1.1: build the library's sources into the program
  instead (#1660).

### Wrong code and crashes in 1.0.4, fixed

- **A sum of an affine function of the index came out wrong at `-O2` and
  `-O3`** on arm64 and x86-64 (`w = w + (44 + i)`): each unrolled accumulator
  now keeps its own sum.
- **A loop whose counter steps by itself or by another carried value**
  (`s = s + s`) counted wrong wherever it was unrolled (#1341).
- **`*p` of a class pointer copied from the wrong address** (`Range q = *p`),
  so every field came out wrong (#1532).
- **`new C[n]` set up element 0 only;** a virtual call on any later element
  crashed (#1138).
- **A `throws` method reached through a vtable, a category or a protocol lost
  its error,** and the caller read an indeterminate value (#1045); so did a
  `throws` function or method exported from an xc library (#1438).
- **`nil` returned as a pointer, or passed to an inlined pointer parameter,
  was one byte wide,** leaving the rest of the register or field as it was
  (#1046, #1339).
- **A global with a non-constant initialiser stayed zero in a library or a
  `-c` object** (#1455).
- **A static call ran a class's instance `init` on its static data block** when
  the class had instance methods (#1505).
- **`T name[]` as a parameter was a zero-size array passed by value;** it is a
  pointer, as in C, so `main(u8 numArgs, string args[])` reads its arguments
  (#1049).
- **A `main` returning an integer type other than `i32` trapped** when it fell
  off its end; it exits with 0 (#1014).
- **`String.withString` stopped at an embedded NUL,** and `lowercased`,
  `uppercased` and the case-insensitive compares then wrote past the copy
  (#1051).
- **LICM ran a load before the loop's own guard** (`x != nil && i < x.count()`
  crashed on a nil `x`; #1112, and every other guard in #1139).
- **x86-64:** a `u16` widening sum added large elements as negative (#1001);
  an SSE2 vector compare overwrote its right operand (#1004); a 32-bit index
  was read from a stale copy.
- **arm64:** the copy peephole dropped a move still read past a conditional
  branch (#1350).
- **A narrowed constant folded into a compare lost its type's value** at
  `-O3` (#977), and an inner store loop was hoisted out of an outer loop that
  never ran.
- **A name used through `&`, `[ ]` or `++` inside a method found a global
  before the field** of the same name (#1466).
- **A bare call in a `par` block or a block literal** reached an inherited
  `Object` method before the free function of that name (#1359).
- **`Thread.spawn(&w.run)` did not keep `w` alive** while the thread ran
  (#1318).
- **A callback on either side of `&&` or `||` was tested by its first byte**
  (#1123).
- **`--par-style=auto` made a block of a loop that updates a global pointer's
  elements at a data-dependent index,** whose items then raced (#1510).
- **A `throw` inside a loop of a `throws` function did not build** under
  `--par-style=auto`; such a loop stays a loop (#1072).
- **A struct over 4 GB was laid out modulo 2^32**; it is refused (#1508).
- **win64: a section with more than 65,535 relocations** was linked with the
  rest unpatched, and the program crashed (#1209).
- **A several-source build of xc and C files without a shared `libRuntime`**
  (win64, `--no-runtime-lib`, `-static`) gave each object its own runtime, and
  code called through the wrong slots (#1555).
- **Separately compiled objects laid a library class's tables out
  differently,** and the link kept one copy silently; a class's tables are
  the same in every object now, and the link refuses two that differ (#1559).
- **par on CUDA lost a resident array's only current copy** when runs covered
  different parts of it (#1423), Vulkan skipped an upload it needed (#1427),
  and a block with sub-word elements raced when tiled across the CPU and a
  GPU (#1071).
- **A program that used par could crash or hang at exit** while the GPU was
  still opening (#1283, #1376).
- **A declaration shadowing an outer owned pointer was taken as owned:**
  assigning it released the old value as the outer object, and on wasm32 gave
  an invalid module (#1575).
- **A declaration in an inner block took on the outer one of the same name:**
  an inner array shadowing an outer array of owned pointers released its
  elements as objects and crashed after the block (#1586), and an inner class
  value shadowing an outer pointer, number or array was given no instance and
  crashed (#1587).
- **An array, struct or class value declared inside a block that already had
  one of the same name and type shared its storage:** the inner one's writes
  changed the outer one (`i32 x[2]` in a nested block overwrote the outer
  `x`), and a name declared both as a class value and as an array gave the
  array no storage, a crash or a refusal to compile (#1588).
- **A `static` local array and an ordinary one of the same name in nested
  blocks shared storage,** or did not compile (#1604).
- **`y = x` between two fixed-size arrays stored the address of `x` in `y`**
  instead of copying its elements, and an array of class pointers then
  crashed. It is now a copy, as a struct assignment is: elements that own
  something (class pointers, weak references, instances, structs holding
  them) are assigned one by one, with the retains and releases their own
  assignment makes (#1624). Copying a struct out of an array element retains
  the class pointers it holds.
- **A block's capture of a local array read garbage;** it is a snapshot of
  the array's elements (#1619).
- **A struct's array of class pointers did not own its elements:** a copy of
  the struct did not take them, a store neither retained nor released, and
  the objects leaked (#1658).
- **A library whose interface names a block type** its client did not spell
  itself failed in the client; the interface now carries the block types it
  names (#1622).
- **arm64: two functions in one file could define the same local labels**
  (a rotated loop's exit copies, or names differing only in `$` and `_`),
  and the file did not assemble (#1628).
- **`&a[i]` of a local array made with `new` was the variable's address,** not
  the element's (#1557).
- **C positions past line 65,535 wrapped** in diagnostics, `-Wpar-auto` and the
  `-g` line table: a large C file such as SQLite's amalgamation reported line
  3,127 for 134,199 (#1556).
- **Metal: a `par` block with a 16-bit rotate of a masked value ran on the
  CPU,** since Metal's shader compiler stopped on it; the rotate is now written
  as `rotate()` (#1497).
- **A large global with a short initialiser stalled the compiler:** the
  initialiser was expanded to the array's whole size, a byte at a time, so
  `u8 g[3000000000] = { 1, 2, 3 };` never finished and 16 MB took close to a
  minute. The image now ends at the last value given and the rest is zero; a
  zero tail of 16 MB or more is zero-filled storage set up at startup. A
  `static` that would need such a tail has no startup code, and is refused
  with a message to leave it uninitialised and fill it at run time (#1509).
- **A program could keep its own copy of a library's standard-library
  state:** a library that took `libRuntime` recorded all of its state as
  `libRuntime`'s, so a program bound only the files `libRuntime` carries and
  compiled the rest again. `NotificationCenter.shared()` was then two centres,
  and a post from the library never reached the program's observers (#1649,
  #1662).
- **A library whose interface overloads a method on tensor types broke every
  client:** the client took parts of the overload's name for tensor classes
  it had to write (#1702).
- **Optimiser and vectoriser:** a sum of `(constant + i)` totalled wrong at
  `-O2` on arm64 and x86-64 (#1038); an inner store loop ran when its outer
  loop ran no times (#1012); an accumulator read twice after a collapsed
  nest read a partial value; a loop count whose `u32` constant had its top
  bit set lost it.
- **C: `internal ` and `linkonce_odr ` were deleted from inside string
  literals** (#1091), and a packed struct's bitfields stored in an odd-width
  integer crashed the compile (#1672).
- **Checked builds:** `-fbounds-check` stopped a correct large program, its
  report giving an address as the element size (#1079), and
  `-fbounds-check=light` failed to assemble `CoderInflate` (#1059).
- **WebGPU: a `par` block under `:goal(accuracy)` differed from the CPU's
  answer;** each sum and difference is rounded on its own now (#967).
- **wasm32: threads shared one variadic buffer,** so concurrent `printf` or
  `String.withFormat` calls corrupted each other (#1246).
- **A free function passed as a callback into a prebuilt library crashed**
  (a bound method worked) (#1249).
- **Generics across a library:** an optional protocol method with a generic
  parameter was left out when the protocol came from a library (#1666), and
  a block literal with a generic parameter type was refused where that block
  type was expected (#1673).
- **x86-64 Linux: a plugin with load-time constructors was refused,**
  "undefined symbol: `__xt_lib_ctors`". A library now runs its constructors
  when it is loaded, as on arm64 Linux, android and win64, so it loads into
  any program, a plugin included (#1656).
- **An `-flto` link also linked the objects it recompiled,** beside the
  module made from their IR, so their code was in the program twice; on
  x86-64 Linux with the target's `libRuntime` the link failed, "undefined
  symbol reached without a GOT load ... `__xt_stack_guard`". The recompiled
  module replaces the objects; archives stay (#1677).

### Language changes

- **`auto` takes its type from any expression whose type is a block,** a call
  through a block-typed variable or a library method's block included
  (#1625).
- **An integer divide or remainder by zero stops an xc program** on every
  target and in `par` blocks on every device, printing the source position
  and exiting with status 70. It is reported once, however many threads or
  lanes divide by zero, and a GPU block's error still pending is reported
  before a later one on the host (#1596, #1597). C and C++ keep their own
  rules.
- **An unsuffixed float literal takes the precision of its context** (#1340):
  `double s = 0.1 + 0.2;` holds the double sum.
- **Variadic arguments are packed in the caller's frame,** on every target, so
  more than 16 work and a forwarded `...` keeps them all (#1315, #1317).
- **A `while` loop takes the loop annotations that need no index,** after its
  `)`: `: serial` keeps `--par-style=auto` from wrapping it, and
  `:goal(speed)` or `:goal(accuracy)` sets its body's goal (#1524).
- **C's reserved words that xc does not reserve** (`char`, `int`, `long`,
  `signed` …) are ordinary identifiers (#1163).
- **An import that resolves to the importing file goes on to the library**
  (#1241).

### New

- **wasm32: a page learns when the program has finished** through
  `globalThis.xccOnExit`, called with `main`'s result when `main` returns,
  in the page or in the worker run loop, after all of the program's output
  (#1680).
- **`:constantTime` functions** for cryptographic code: selects and integer
  compares without branches on every target, every store kept (wipes
  included), a warning for a divide by a value, FEAT_DIT on arm64 where the
  CPU has it, no `par` blocks, and `-Wct-audit` to list the branches and
  indexed accesses left in the final code. X25519, GHASH and ML-KEM-512 are
  fixtures. See [Constant time](/compiler/language/functions/#constant-time).
- **Pointers into a heap array of instances** (`Cell* c = &cells[3];`) keep
  the array alive, on every target, and `-fbounds-check` follows them; a
  strong pointer may hold an instance held inside another (`&o.part`) (#636).
- **Tile-scaled tensors:** `mx<E, R x C[, scale: S]>`, the block-scaled FP8
  formats of downloaded checkpoints.
- **Inline assembly takes a `clobbers(...)` list** of callee-saved registers on
  arm64 and x86-64 (#834).
- **xcc assembles its own `-S` output:** an input ending in `.s` skips the
  compiler (#1356).
- **x86-64 Linux: global arrays larger than 4 GB** (#646); arm64 macOS refuses
  at link a program too large to start (#1390), and arm64 Linux global data
  past `adrp`'s reach (#1519).

### par and the GPU

- **wasm32: `par` blocks over heap arrays run where they do on native
  targets.** The runtime finds a large heap array's size from its allocation,
  so a block over an array with no stated size, or over two arrays of
  structs, runs on WebGPU instead of the CPU or serially (#1541, #1544).
- **Array reductions** (`:reduce(op a[])`) take `min` and `max`, and run on
  CUDA, Vulkan and WebGPU as well as Metal, over 8-, 16- and 32-bit elements
  (#143).
- **`:scan` runs on the GPU** (#273), and a block's footprint ends at the
  bound its accesses are tested against, so such blocks are no longer serial
  (#1445).
- **A GPU run the host need not wait for returns at once** on Metal and CUDA
  (#1322): the program waits only when it comes back to an array the run
  writes. On Vulkan it is opt-in, with `XC_PAR_DEFER=1`: there a run that
  does not wait copies its arrays in and back, and was slower than waiting
  on every Vulkan device measured, discrete and integrated (#1691). With
  it, Vulkan runs return once submitted on Linux and Android (#1417,
  #1602).
- **Skinny products** (a tensor product of at most 8 rows, as in a language
  model's decode) get their own kernels on NEON, AVX2, AVX-512, Metal, CUDA,
  Vulkan and WebGPU, with 16-bit weights read where they lie (#914, #927).
- **The GPU opens in the background:** a block auto keeps on the CPU starts
  at once, a GPU block runs on the CPU when that beats the opening, and a run
  that stays on the CPU never opens the GPU (#230, #1549).
- **Small runs take a cheap path,** and auto learns where one thread beats all
  of them (#957, #962, #1103).
- **`--par-style=auto` lifts more loops:** steps written with a cast (#523),
  nests whose items write rows of their own, with a GPU kernel over their
  elements (#16).
- **par builds on the m68k and the 6502** again, as one serial `Par` (#1048).

### C and C++

- **C in the browser and under Node** (`-A wasm32`, #1092): wasi-libc over
  xc's heap, files on the origin's private file system (with or without JSPI,
  #1170), C in a library (#1234) and in a threaded program (#1235), and xc and
  C files in one command.
- **C programs for iOS and the iOS simulator** (#1098).
- **A C file's `-D` macros reach only the C file,** not the library sources
  xcc compiles itself (#1552).
- **A matrix multiply in C or C++ goes to xcc's matrix kernel,** lifted or not
  (#973), with a fused entry on x86-64.
- **C and C++ multiply-adds round as clang's** (#966, #968), and on x86-64 the
  whole program fuses at one CPU level (#969); clang's half is built at the
  build's `-O3` and x86-64 level (#705).
- **C++:** exception handlers go through the optimiser (#1034), a dynamic
  exception specification is compiled by xcc (#983), integers of odd widths
  are read (coroutines, `_BitInt`), and escape-time loops run as SIMD lanes,
  as C's do.
- **Byte and halfword sums and counts into an `int`** vectorise (#1000).
- **An object link of plain xc and C or C++ objects shares the runtime**
  (#1385), and a cross link finds the target's libraries in its sysroot
  (#1386).

### Targets

- **Atari ST:** an allocation with no room stops the program with "out of
  memory" (exit 217).
- **xt6502:** a software-stack frame past the stack region is refused or
  stopped (#1127); `printf`'s `%e` and `%g` print as C's do.
- **arm9:** `Files.createDirectory` works (#614).
- **x86-64:** a build for one AVX level is VEX throughout (#986), AVX-512 code
  keeps float constants in xmm16-31, and a shared library or executable with
  no `.bss` is a valid ELF file.
- **x86-64 and win64: `sin`, `cos` and `tan` within 1 ulp for any angle.**
- **Windows:** registering a block for a CUDA card no longer costs 35 times
  heap memory's (#976), and TLS checks a chain ending in a root Windows has not
  fetched yet (#1056).
- **arm64 Linux: a program searches its own `-l` libraries before
  `libRuntime`,** in the libraries it needs and in its `RUNPATH`, as on x86-64
  Linux, so a library's symbol of the same name as the runtime's is the one
  found (#1608).

### Libraries

- **Math:** `asin`, `acos`, `atan2`, `sinh`, `cosh`, `tanh`, `log2`, `log10`,
  `hypot`, `cbrt`, `floor`, `ceil`, `round`, `trunc`, `fmod`, `isNaN` and
  `isFinite`, in `f32` and `f64`, on every target (#1469).
- **Foundation:** `FileHandle` (a file read and written at offsets, wasm32
  included, #1041, #1042), `Date` (the wall clock, #1050), `MonotonicClock`,
  `JSONSource` (JSON people edit, comments kept), `NetworkMonitor` (#1043),
  `FdWatch` (a run loop woken by a socket, #1190), `Socket.listenLoopback` and
  `localPort` (#1132), and `RunLoop` timers on wasm32 (#1090), run in due order
  (#1409).
- **`memcpy` and `memset` come from Foundation** under every `--par-style`
  (#1526).
- **`Settings` loads a store of n keys in O(n)** (#1284).
- **Plugins:** provided protocol versions, protocol handles and `loadAsync`
  (#1458).

### Tools

- **Clearer messages:** a local array of class instances is refused with an
  ordinary error, source line and caret (#1564), and `--par-style=auto` says
  when a loop gets no `par` block on the CPU either, not only on a GPU
  (#1561).
- **`--emit-app`** packages a macOS or iOS app bundle (#1182), sealed and
  signed with `--sign`, with `--provisioning-profile` (#1185).
- **`--emit-apk`:** `--uses-permission` (#1134), `--bundle-id` names the
  package, `--manifest-attr` (#1216), and the activity keeps running through
  a rotation (#1264). `--manifest-fragment <file>` puts a library's elements
  (a `<provider>`, `<service>`, `<receiver>` or `<meta-data>`) inside the
  manifest's `<application>`, so a library that needs one ships it beside
  its `.so` (#1671).
- **A compile leaves nothing behind in `$TMPDIR`.**
- **Checked builds name the user's source** at every check site (#1077), and
  `-fbounds-check` counts a block in bytes through a pointer of another size
  (#1058).
- **Installs and release archives build their runtime libraries** with the
  compiler they ship with, and carry TLS for every target.

### Faster

- **C++ reaches C's speed** on the escape-time loops (mandelbrot, nbody), and
  C++ perlin is ahead of `clang++ -O3 -march=native` on x86-64.
- **Strength reduction** takes `h*31 + x` off a hash's loop-carried chain,
  `x * 2.0` is `x + x`, and two float selects on one condition write their pair
  once.
- x86-64: a cast between two integer registers is one move.

### Slower

- x86-64: a sum of bytes widened through 16 bits is up to about 20% slower
  (string_scan), the cost of #1001's fix for 16-bit sums of large values; a
  1.1.1 change restores the fast path when the values come from bytes.
- perlin on the CPU is about 10% slower (16% on one core of an M3 Max):
  rewriting `x * 2.0` as `x + x` keeps two equal products apart. 1.1.1 fixes
  it.
- C on a Cortex-A76 (Raspberry Pi 5): mandelbrot and mandel_deep are about
  24% slower, since C multiply-adds now round as clang's (#966) and that
  core runs the fused loop more slowly. They remain about twice as fast as
  clang's own build.
- **Known issue:** under the default `--par-style=auto`, a program whose loops
  auto considers but keeps serial still links the par runtime, so its binary
  is larger and it starts about 1.5 ms later on macOS; `--par-style=cpu`
  avoids it. Fixed in 1.1.1 (#1709).

### UXKit

UXKit's own archive gains, on its backends: `UXHTMLView`, `UXDocView` and
`UXParts` (rich text with live parts, printing), sheets, popovers, token
fields, QR codes and a camera, notifications and badges, sign-in through the
system browser, accessibility, printing, find, spelling, keyboard shortcuts
and their editor, drag and drop, diagrams, maps, 3-D meshes, music scores, and
dark appearance.

## Version 1.0.4 — wrong-code fixes, tensors, and a language model decoder

Everything since 1.0.3. 1.0.3 can compile some programs to code that gives
wrong answers or crashes; the first section lists those cases, and every
1.0.3 user should update.

### Wrong code and crashes in 1.0.3, fixed

- **Loops at `-O2` and `-O3` could compute garbage, in xc and in C.** The
  optimiser moved a multiply or compare constant from code after a loop into
  the loop's preheader, which that code can be reached without passing. On
  that path the value was never set: a program printed 9 instead of 81 on
  arm64, and read a garbage address and crashed on x86-64. Only code the
  preheader dominates is rewritten now.
- **A lifted loop's serial fallback ran as SIMD lanes.** When a block's
  arrays overlap, or a run-time guard sees two items meet, the block runs
  serially; that path still took several items at once as lanes, which read
  their inputs before earlier items stored theirs. A loop called with its
  output one element past its input gave a different answer from the loop,
  even under `:goal(accuracy)`. A fallback now runs its items one after
  another, in order.
- **Copying a stack `Array`, `String`, `Map`, `Set` or `Data` (`T c = a;`)
  shared its buffer,** and both copies freed it at scope exit. Every implicit
  copy of a stack instance now follows the class's copy rule (see below), and
  these classes copy through `copy()`.
- **Writes were lost when a `par` block ran in tiles.** A write through a
  chain of element addresses (`r = &g[3*i]; r[1] = …`) was left out of the
  block's footprint, so a tile was sent back without it (`XC_PAR=all`, a
  remote worker). Nested element addresses now add to the footprint, and an
  access that cannot be traced makes its array move whole.
- **A value-class local reassigned from a call's result read freed memory.**
  `y = make();` tore the new value down at the end of the statement while `y`
  still used it, and `y = g;` made `y` an alias of `g`, so both scope exits
  freed one instance. Such a local now has a slot of its own, and each
  assignment replaces its contents.
- **Windows: CPU threads reading an array just copied back from the GPU
  could crash** (0xC0000005) when two of them faulted on it at once.
- **GPU kernels mishandled a comparison's result used as an integer.**
  `(u8)(a < b)` in a phi, a select, `~`, a negation, a store or a comparison
  with a constant other than 0 or 1 produced invalid SPIR-V, which AMD's RADV
  driver miscompiled or crashed on; WGSL and PTX kernels gave wrong answers or
  fell back to the CPU, and Metal turned `b < 100` into `!b`. Each back end
  now converts the bool to 0 or 1 of the right type, and every SPIR-V module
  passes `spirv-val`.
- **Metal and CUDA gave wrong narrow and unsigned integer results.** Apple's
  Metal compiler divides an unsigned 32-bit constant from 0xFFFFFF80 up by a
  run-time divisor as if through a float; such a division is now emitted in a
  form that avoids it. CUDA left an `i8` to `u16` conversion sign-extended.
  A pointer cast to another element type, which Metal refused only at run
  time, keeps the block on the CPU at compile time with a warning.

### Other wrong code fixed

- **The optimiser:** a constant reached through a zero or sign extension
  (`(i64)(u32)v`) was folded without the extension (every target, from 1.0);
  loop versioning read a null receiver's class before the loop's own null
  test; on arm64 a 64-bit value truncated to 32 bits kept its high word
  (`(u64)(u32)w` at `-O2`).
- **The vectoriser:** a C loop to `i <= 8` over a nine-element array ran
  twelve elements; a min or max reduction starting past 0 read past its
  array; an integer sum beside a float divide failed to build at `-O3`; on
  x86-64 a byte multiply stopped the build with `unsupported: VBin:lane`.
- **Class values:** a function returning a call's by-value result
  (`V f() { return makeV(); }`) returned a freed instance, and so did
  `V g = V.make(); return g;`; `S c = a;` copied a struct without retaining
  the class references it holds; a stack instance's array and struct ivars
  started with stack litter instead of zero; `new` on a typedef of a class
  ran no `init`; a class field named `length`, read through a pointer, gave a
  heap array's count instead.
- **Errors:** every error a `catch` arm took leaked, and a raise inside a
  `try` skipped the `defer`s and releases of the scopes it left, and the
  temporaries of the statement that raised.
- **Calls:** a variadic call through a protocol never packed its tail, so
  arm64, x86-64 and win64 read stale arguments; on arm9 a variadic call
  through a method table lost its tail. On x86-64 a signed byte or halfword
  argument is passed sign-extended, as clang and gcc expect. On arm64 a
  narrow parameter on the stack was read 4 bytes wide (or failed to build
  past offset 255), and a float-dispatch clone read stacked `f16` arguments
  at the wrong offsets.
- **NaNs:** x86-64 float add and multiply swapped their operands with the
  register allocation, so which NaN payload came out depended on `-O`; on the
  6502 a comparison with a NaN was not unordered.
- **par:** a loop marked `: serial` could still be outlined into a block; a
  block built with `-g` passed the independence check whatever it did; with
  residency on, a kept result replaced by the next run was copied back for
  nothing; on WebGPU, Chrome fused an accuracy block's `a*b - c`; a bool
  stored to an integer element on Vulkan and WebGPU wrote its raw byte.
- **Links:** an arm64 GOT load of a symbol the image defines loaded a word of
  code; an ELF `.comm` alignment was read as a power of two; a Mach-O data
  section lost its alignment above 8 bytes, which clang's code relies on;
  every arm9 library carried a program entry, so cross-module arm9 programs
  failed to load; arm9 par programs did not load; on arm9 `new S[n]` gave
  each struct 8 bytes; a program linked with `-c` objects numbered its method
  tables differently from them (a crash on x86-64 and win64), skipped their
  load-time constructors and could skip a class's `static init`; a wasm32
  program's own `extern` of a library global did not load; an x86-64
  `-static` program wrote its zero-filled globals into the file.
- **Library and runtime:** `Files.createDirectory` answered the opposite on
  x86-64 Linux and win64; arm9 gave the main thread and the first worker the
  same `Thread.currentId()`; printf of a boxed collection element under
  `#use Stdio` could print the box; on the 6502, `%f` rounded ties up and
  `%.0f` printed six decimals, and the simulator dropped empty lines.
- **m68k:** an `i8`/`i16`/`u16` value converted to a float took its long
  slot's upper bits.

### Language changes

- **arm64: a matrix-multiply nest under the default goal is ISO,** each
  multiply and add rounded on its own, as the loop is. Only `:goal(speed)`
  takes the fused SME, AMX and NEON kernels.
- **`INT_MIN / -1` is `INT_MIN`, and `INT_MIN % -1` is 0,** at every signed
  width, on every target and every GPU. x86-64, win64 and wasm32 trapped.
- **An out-of-range float to integer conversion saturates to the type's
  nearest end, and NaN gives 0,** on every CPU target and in every GPU
  kernel: `(u16)1.2e23` is 65535, `(i32)-1.2e23` is `INT_MIN`, `(u32)-5.0` is
  0. An out-of-range result narrower than 64 bits was 0, and GPUs gave their
  own values.
- **Implicit copies of stack instances follow the class's copy rule:**
  `T c = a;`, `c = a;`, a copied by-value parameter or return, and a copied
  `?:` arm. A class that implements `Copying` (or inherits it) is copied by
  `copy()`. A class without it whose fields include a raw pointer is a
  compile error naming the field and the fix. Otherwise the copy is
  memberwise, with a `value-copy` warning when the class has an `init()` or
  `dealloc()`. `Bag` and `BinaryHeap` gain `Copying`. See [Copying a stack
  instance](/compiler/language/classes/#copying-a-stack-instance).
- **A by-value class parameter is the callee's own copy** when the function
  may change it; one it only reads is still passed without a copy. Writing
  a field of such a parameter changed the caller's instance.
- **A stack instance is not a reference.** `Box* q = b;` with `b` held by
  value, and `Box c; c = new Box();`, are errors saying what to write
  (`&b`, `Box* c = new Box();`, `c = *p;`).
- **`new T(args)` that matches no `init` is an error** naming the inits. It
  allocated an instance and ran no `init`.
- **A static field used outside its class is an error** that says to reach
  it through a static method of the class.
- **An ivar's initialiser is an error** (`i32 n = 7;` in a class), since it
  never ran; set it in `init()`. A static's initialiser runs and stays
  allowed.
- **`%`, `&`, `|`, `^`, shifts and rotates refuse float operands** at the
  operator.
- **An `f64` context takes an unsuffixed float literal from its digits:**
  `f64 a = 0.1;` is the double nearest 0.1, not the float 0.1 widened, and
  `f64 b = 1.0e39;` is finite. An untyped or `f32` context is unchanged.
- **An integer literal at or above 2^63 is a `u64`,** so
  `(f64)$FFFFFFFFFFFFFFFF` is 1.8e19, not -1.0.
- **A loop's annotations combine after a colon too:**
  `for (…) : serial :goal(accuracy)`.
- **A class's static arrays** compile, with brace or string initialisers.
- **Inline assembly has no `clobbers` annotation.** It was documented and
  never implemented; the [inline assembly page](/compiler/language/inline-asm/)
  now lists the registers a block may use on each target.
- **A link refuses a name two `-c` objects define from different sources,**
  naming both objects and source lines. Copies from one source still link.

### New

- **Tensors.** `tensor<T, R>` is a value type: an n-dimensional view (offset,
  shape and strides) over shared storage, with `m[i, j]` indexing. Slices
  (`m[1...2, 2..5]`), transpose, permute, broadcast, `view`, `reshape` and
  `copy` make views without copying. Element-wise expressions with
  broadcasting (`sqrt(a * b + c) - e`, `acc += row`) fuse into one parallel
  kernel per expression, on the CPU's threads or a GPU (Metal, CUDA, Vulkan,
  WebGPU). `a.matmul(b)` multiplies `f32` and `f64` matrices, checking
  shapes. `par` blocks capture tensors. See [Tensors](/compiler/language/tensors/).
- **`Tensor`, `Inference`, `Qwen35` and `Tokenizer` in Foundation.**
  `Tensor` holds a tensor whose element type and rank are known at run time,
  and loads and saves safetensors and GGUF files, memory-mapped. `Inference`
  has a transformer's forward-pass operations (RMS norm, rope, softmax,
  SwiGLU, grouped-query attention, embedding, a KV cache, the DeltaNet
  operations) and seeded top-k/top-p sampling, each bit for bit a scalar
  loop under accuracy. `Qwen35` decodes Qwen3.5-architecture models from
  their safetensors; on Qwen3.5-0.8B its greedy output matches the Hugging
  Face reference token for token. `Tokenizer` loads byte-level BPE
  `tokenizer.json` files.
- **Skinny matrix products,** up to 8 rows or columns, read their weight
  where it lies, in `f32`, `bf16` or `f16`: a `[1, 5120] · [17408, 5120]ᵀ`
  product takes 1.81 ms, from about 15 ms, on an M4 Max. `Inference.linear`
  uses the same kernel.
- **8-bit and 4-bit floats.** `f8` is OCP FP8 E4M3, `f8:pack(e5m2)` E5M2 and
  `f8:pack(ue8m0)` the MX scale; custom packs run from e2m5 to e6m1. `f4` is
  the OCP MX FP4 element, two to a byte in arrays. Block-scaled tensors
  (`tensor<mxfp4, 2>`, MXFP8) quantise, compute and convert exactly, and
  `Tensor.combineMx` joins MX checkpoint pairs. `par` blocks in `f16`, `bf16`,
  `f8` and `f4` run on every GPU with the CPU's bits.
- **Matrix multiplies on every core and on GPUs.** A large float matrix
  multiply runs in tiles on the par runtime's threads, bit for bit the loop.
  A `par` block that computes a matrix product runs as a tiled kernel on the
  GPU. arm64 without SME gets a NEON kernel, and M1 to M3 Macs an AMX kernel
  for `f32` and `f64`.
- **Arrays stay on the GPU by default** in a program made of xc alone, learned
  per block (`XC_PAR_RESIDENT=auto`); a program with C code or a foreign
  library keeps it opt-in.
- **The GPU opens in the background** from the start of `main` when a run
  will use one, so the first block does not pay the device's start-up
  (`XC_PAR_WARMUP=0` turns it off).
- **More blocks run as one:** adjacent loops that `--par-style` lifts, adjacent
  C loops (over pointers, with a run-time overlap check), and blocks in
  different functions once inlining makes them neighbours
  (`c = a.mul(2.0).add(b)`). An intermediate array that only passes a value
  from one part to the next stays in a register.
- **`Deflate.xc`:** deflate, inflate and CRC-32 in a file of their own,
  usable on every target.

### Faster

- **Plain loops on one thread run as SIMD lanes** when their bound is a
  widened constant, each lane keeping its own accumulators in source order,
  so the result is the scalar loop's. nbody over 8192 bodies under
  `--par-style=cpu`: 80.8 ms to 18.5 ms on x86-64 with AVX2, 39.8 ms to
  19.5 ms on an M4 Max. `-Wpar-auto` reports these loops.
- **`f16` and `bf16` use the target's own instructions** where it has them,
  with bit-identical results, and loops over them vectorise. A function
  using `f16` picks its level at load on arm64 and x86-64, so one binary uses
  FP16 on a Pi 5 and runs on a Pi 4.
- **Small arrays reach the GPU:** written and grid blocks say which arrays
  they walk whole, so a GPU can size arrays under 64 KB; an outlined C loop
  does not send the old contents of an array it overwrites.
- **x86-64:** a carried sum fuses along its whole chain under
  `:goal(speed)`; every function of a single-level AVX build uses the
  three-operand float forms; AVX-512 converts a `u32` to float directly.

### Slower

- **A remote GPU served from Windows is slower than in 1.0.3.** On Windows,
  every page-aligned allocation is now a pagefile section mapped twice, which
  keeps a CUDA card from running out of memory when it keeps a block's
  outputs. That costs a program that allocates for each run, as xcd does when
  it serves a GPU. From an x86-64 Linux machine, `mandel_deep` on a remote RTX
  5080 takes 335 ms, where 1.0.3 took 295 ms, and `saxpy` across every GPU
  97.5 ms, where it took 44.9 ms. A fix that limits the double mapping to
  blocks a CUDA card can keep is planned.

### C and C++

- **Functions xcc now reads itself** instead of leaving them to clang:
  `switch`, structs passed by value on the x86-64 stack, small vectors,
  literal struct types (`std::complex`, `std::function`), two-word results
  (`std::pair<T*, bool>`), `[N x i64]` arguments (`std::span`) and
  constant rotates.
- **Wrong code fixed:** `x != y` on floats computed `==` on arm64 (a
  `std::sort` comparator sorted wrongly, and crashed on x86-64 Linux); a
  counted loop from a negative start ran no iteration; a pointer a loop steps
  was one element short after the loop; on arm64 a function returning a
  struct over 16 bytes homed its parameters one register up; a `volatile`
  access could be merged, moved or removed.
- **Builds:** `xcc main.cpp add.c twice.xc -o prog` links on arm64 macOS, as
  does an xc object built with `-c` among C and C++ objects; C++ programs
  whose `main` has exception handlers link on arm64 Linux.
- **The overlap guard** ranges a `std::vector` by its own begin and end, and
  an inner loop bounded by a value from outside, so the C++ perlin and nbody
  blocks run in parallel on Linux. A C++ function keeps clang's copy only
  where clang's calls a parallel algorithm, so md5's and nbody's `main` run
  xcc's code: the C++ md5 takes 231 ms on one thread of a Ryzen 9 9955HX,
  from 2543 ms, and nbody on every thread 6.9 ms, from 96.6 ms.

## Version 1.0.3 — operators defined by a class, 16-bit floats, and C++ programs

Everything since 1.0.2.

### New

- **A class can define the built-in operators.** A method becomes an
  operator by carrying `:operator(pattern)`, the operator written out with the
  method's own names: `Vec2* plus(Vec2* o) :operator(self + o)`, or a static
  `scaledBy(float k, Vec2* v) :operator(k * v)` for a scalar on the left.
  Arithmetic, prefix, bitwise, shift, rotate and relational operators can be
  defined; precedence never changes, and `==` and `!=` stay identity. An
  operator is the method call it resolves to, virtual where the type is not
  exact, and subclasses inherit it. A class that defines no operators keeps C
  pointer arithmetic; one that defines `+` gives up built-in `+` for its
  pointers. See [Operators defined by a class](/compiler/language/operators/#operators-defined-by-a-class).
- **Index operators and compound assignment.** `:operator(self[i])` and
  `:operator(self[i] = x)` make `v[i]` and `v[i] = x` method calls, with
  several indices (`m[r, c]`) or a range (`v[lo..hi]`). `:operator(self += o)`
  defines `+=` in place; a class that defines `+` alone has `a += b` as
  `a = a + b`. The base and indices are evaluated once each, in source order.
  A write into a temporary copy of a by-value result is refused with a
  message saying how to keep it.
- **Operators of a class's own shape, with `:precedence`.** A pattern can name
  an operator the language does not have, from `+ - * / % < > = ! & | ^ ~ ? :
  @` and the Mathematical Operators block: `self ** e`, `self ⊗ o`,
  `self <=> o`, `√self`. A shape takes the precedence of its first character
  unless `:precedence(above *, right)` (or `below`, or the name of an
  operator) says otherwise. Where a shape could also be read the old way
  (`a**b` as `a * *b`), the operand types decide.
- **Bracket operators:** `|x|`, `‖x‖`, `⌊x⌋`, `⌈x⌉` and `⟨x⟩`, as in
  `float len() :operator(|self|)`. A `|` opens a bar only where an operand is
  expected and only when a class in the program defines `|x|`; otherwise `|`
  and `||` keep their meaning.
- **A protocol can require an operator,** of any of these kinds, so generic
  code over the protocol can write `a + b`. A conforming class's method must
  carry the same pattern, and the error says what to add. Operators and
  precedences, a class's or a protocol's, travel in its interface and work
  across modules.
- **`f32` and `f64` are the names of the float types,** matching `i32` and
  `u64`. `float` and `double` are aliases for them; every existing program
  compiles to the same output.
- **`f16` and `bf16`, 16-bit float types on every target.** `f16` is IEEE
  binary16; `bf16` is bfloat16, also written `f16:pack(e8m7)`. Conversions
  round to nearest even, keep subnormals and overflow to ±inf; arithmetic
  rounds to the type after every operation, as ISO C's `_Float16` does. They
  widen implicitly only to `f32` and `f64`, and mixing the two is an error
  that names the cast. They cross into C as clang passes `_Float16` and
  `__bf16` on arm64, x86-64 and win64. A `par` block that computes in them
  runs on the CPU for now, and says so.
- **Class instances held by value.** A class-typed ivar written without `*`
  (`Inner inner;`) is an instance held inside its owner, set up before the
  owner's `init` and torn down with it; it was an uninitialised pointer. A
  class instance declared at file scope (`P g;`) is built before `main`, never
  freed, and visible to C as `extern struct P g`; it was a slot nothing
  allocated, and using it crashed.
- **Arrays kept on the GPU between runs.** On a CUDA card,
  `XC_PAR_RESIDENT=1` leaves a block's outputs on the card after a run and
  sends nothing for them on the next, copying an output back only when the
  host reads or writes it; `XC_PAR_RESIDENT=auto` learns per block whether
  the host touches its outputs between runs. Ten runs over a 16 MB
  accumulator take 0.51 ms where copying back took 17.4 ms. `Par.sync(p)`
  fetches an array before it is handed to a C function. Off by default.
- **Running totals and histograms as blocks.** `par :scan(+ total)` runs a
  prefix sum (`total += x[i]; out[i] = total;`) as blocks over 256 slices,
  with `+ | & ^ min max`, and `--par-style=auto` lifts such loops itself; under
  65,536 items a scan runs as the loop. `:reduce(+ hist[])` reduces into an integer
  array updated at a data index (`hist[key[i]] += 1`); on Metal over 32-bit
  elements, on the CPU's threads elsewhere.
- **`main` gets `argc` and `argv` on the Atari ST and on wasm32** (under
  node). The Atari ST's start-up keeps a 64 KB stack, `-ss` sets it, and a
  program that overran it says so at exit (in every function's prologue under
  `-fbounds-check`). On wasm32 the stack (1 MiB, `-ss`) sits below all static
  and library data, so a large library loads and a stack overflow traps.

### Changed

- **`@` is no longer a pointer sigil or a dereference.** `u8@ p` and `@p` are
  errors that say to write `*`. `*` has been the sigil since August; `@` is
  now free for operators of a class's own.
- **`.length` is `u64` on arm64, x86-64 and win64,** and `u32` where it is
  assigned, returned, cast or passed to something 32 bits or narrower. That
  `u32` form is checked: a count past 2^32 - 1 stops the program with "an
  array's length does not fit a u32; use u64". An array of more than 2^32
  elements reports its whole length, and `for … in` visits every element. A
  call resolves with `.length` as `u32`, so overload sets choose as before.
- **An array declared past 4 GB (global, local or field) is an error** saying
  to allocate it with `new T[n]`, which takes any size on the 64-bit targets.
  A count past 32 bits wrapped, and a global past 4 GB got less storage than
  its `.length` said.
- **Array's sorts are not stable, and order equal elements differently from
  1.0.2.** The quicksort takes the median of three as its pivot and
  partitions so that a run of equal keys splits in the middle; already
  ordered input no longer makes it quadratic or recurse as deep as the array
  is long. A sort by a key with ties can print the ties in another order;
  comparing a second key (an index or sequence number) fixes it.
- **A local class instance whose address is taken lives on the heap.** With
  `&y` anywhere in its function (stored in a pointer, a field or a container,
  returned, passed to a strong parameter), `y` is a reference-counted heap
  object released at the end of its scope, so a pointer kept elsewhere keeps
  it alive and `weak:` pointers to it are cleared. A pointer into an instance
  (`&o.inner`), into an array of instances, or to a by-value parameter is
  refused with what to write instead.
- **Overloads: the smaller widening wins a tie.** With `(u32, u32)` and
  `(u64, u64)` overloads, a `(u32, u16)` call takes the first instead of
  being ambiguous. No call that resolved before resolves differently.
- **A name two objects define: the first definition stands,** in every
  linker: the program's own image, then objects in command-line order, then
  archive members. arm64 macOS kept the last. A tentative `i32 g;` yields to
  an initialised `i32 g = 5;` in either order; on x86-64, win64 and arm9 the
  program read 0 when the tentative one came first.
- **Code that compiled and then ran wrong is refused:** a string literal or
  pointer stored in a number; a subclass instance copied by value into a
  superclass value, which sliced it; a function defined twice with the same
  parameter types; an integer literal past `u64`, which wrapped to 0; a
  global array of class instances; and `-Os`, `-Oz` or `-Og`, which picked a
  meaningless level.
- **arm64: an explicit `:goal(accuracy)` on a matrix-multiply nest is strict
  ISO,** with no SME kernel and nothing fused. Without it, every arm64 OS
  fuses a recognised nest as arm64 macOS's kernel does, so macOS, Linux and
  Android give the same answer at every size.

### Faster

- **Adjacent `par` blocks run as one.** Two written blocks over the same
  range, with nothing between them and each touching what the other writes
  only at `[i]`, become one block: one launch, and on a GPU no round trip
  between them. `-Wpar-auto` says which blocks ran as one; `-fno-par-fuse`
  keeps them apart.
- **Vulkan: an input the host has not written is not sent again,** and on a
  discrete card an array the kernel only reads is not copied back: saxpy on
  an RTX 5070, 25.7 ms to 14.7 ms.
- **Loops:** an outer loop around a data-dependent inner loop runs two to
  four copies per trip, as clang's do (sort_small, 0.800 s to 0.739 s on
  x86-64); a loop of four trips or fewer unrolls with a body of up to 160
  instructions, and an unrolled `:goal(speed)` loop keeps its fused
  multiply-adds (perlin, 2–4%); a float-to-integer conversion proven in range
  drops its range check. On x86-64, AVX2 loops get the vector combines, code
  is padded with multi-byte NOPs, and a compare after arithmetic that set the
  flags goes.

### Fixed

- **x86-64 and win64: `Math.sqrt` at `-O0` never returned.** The runtime's
  `sqrt` and `sqrtf` called themselves.
- **An array operand of `+` or `-`** (`b + 1` with `u32 b[8]`) was typed as
  a narrow integer: a crash or a wrong address on every target. It decays to
  a pointer to its element.
- **Stack instances release their object ivars, and copies retain them.** A
  stack instance leaked what its ivars held, and a by-value copy shared them
  without a retain, so replacing one left the copy reading freed memory. An
  object made in one arm of `?:` is released at the end of that arm.
- **The optimiser:** an invariant load guarded by an `if` was hoisted out of
  its loop and faulted through null; a load was hoisted past an indirect call
  or a vector store that wrote it; an arm64 vector reload was dropped after a
  write to its register; at `-O0` and `-O1` a constant through a narrowing
  cast (`x / (i32)(i8)300`) was used unconverted.
- **x86-64 calls:** a float argument past the eighth and a struct argument
  past the integer registers go on the stack, where SysV puts them; taking a
  method's address no longer overwrites a live value in r10 or r11.
- **Variadic calls on x86-64, win64, wasm32, m68k and the 6502** pack a
  narrow integer as `int`; a forwarded `...` or a format that is not a
  literal printed stale bytes.
- **Compound assignment:** `h[i] += 1`, `*p += 1`, `n += 5` on a bare ivar and
  `x <:= n` were refused; `ps[at(1)].x += 3` called `at` twice.
- **`--par-style=auto` lifted loops whose iterations raced:** a body writing
  its loop variable or bound, taking the address of an outer variable, or
  passing an outer array or pointer to a call. They stay loops, and
  `-Wpar-auto` says why; a written block that passes such a pointer to a call
  that may write through it warns.
- **par:** on the GPU, two arrays in one large block (a static pool) got
  overlapping device buffers and one copy-back undid the other; one array
  passed as two arguments and written gave the values from before the run; a
  program's own function named `max` or `sqrt` became the GPU's built-in. In
  a library linked with an archive (`-Wl,lib.a`) every block ran serially.
  Two programs at once crashed xcd.
- **Links:** an xc library that takes libRuntime loads into a program linked
  from objects; a Mach-O page or GOT reference to a symbol defined elsewhere
  was left zero; an x86-64 Linux link of objects is the dynamic glibc one, as
  a build from source is; a static musl program's threads start;
  `$XTC_LDFLAGS` reaches the clang link once.
- **`Bignum`: an RSA modulus over 2528 bits** gave a wrong `modexp` and an
  invalid signature.
- **`#if` read `0x10` as `00`** and `10UL` as `100`, and evaluated in 32 bits.
- **m68k:** `new u64[n]` allocated the wrong size; dispatched and indirect
  calls passed 8-byte and aggregate arguments as one long, and aggregate
  fields lost their upper half. **arm9:** a variadic forwarder called through
  a method table lost its tail. `-fbounds-check` builds and reports on the
  6502 and wasm32, and for arm64 Linux from a Linux host.

### C and C++

- **C++ programs.** `xcc mandel.cpp -o mandel` builds a C++ program as it
  builds a C one, lifting its loops into `par` blocks, with exceptions, RTTI,
  virtual calls and global constructors linked in-house. Functions with
  exception handlers are compiled by xcc on arm64 macOS, arm64 Linux, x86-64
  Linux and win64, and xcc's functions carry unwind tables, so an exception
  passes through them. See [C++ programs](/compiler/usage/cpp-programs/).
- **Several source files on one command line** (`xcc a.cpp b.cpp c.c -o
  prog`), C and C++ mixed, win64 included.
- **C and C++ code xcc reads itself:** atomics (C11 and `std::atomic`, so
  `shared_ptr` copies too), large results through a hidden pointer (a
  function returning a `std::string`), local arrays, `memset` and `memcpy`,
  and calls through a pointer. Such functions went to clang whole.
- **Thread-local variables** (`_Thread_local`, and `thread_local` with a
  destructor) link and run on arm64 macOS, x86-64 and arm64 Linux, and win64.
- **`_Float16` and `__bf16`** read as `f16` and `bf16`, rounding after every
  operation as clang's do.
- **More loops become blocks:** running totals, histograms (`h[key[i]] += 1`
  into a global array), a float sum under `-fgoal=speed`, and loops over
  `malloc`'d memory on Linux with glibc, whose large blocks now come from a
  heap the runtime can size. `-Wpar-auto` names each loop lifted or left
  serial, with the reason.
- **Faster builds.** A C or C++ program with lifted loops links
  libRuntimeSupport, the runtime's standard library prebuilt, instead of
  compiling it: C mandelbrot builds in 0.39 s, from 1.60 s, on arm64 macOS. A
  program whose loops are not lifted carries no par runtime.

## Version 1.0.2 — fixes

Everything since 1.0.1.

### Fixed

- **C on x86-64: a float select whose arm is a multiply-add gave wrong
  results.** In a copy with FMA (the AVX2 copy, which `-msimd=auto` runs on
  any AVX2 CPU), `c ? 0.0f - 2.0f * v : 2.0f * v` fused the multiply into the
  add that the select computes after its branch, and the branch then read a
  product that was never made. Wrong from 0.9.7 on, in C only; xc code under
  the default `:goal(accuracy)` fuses nothing.

### Work towards a C++ front end

- Loops over a vector of structs, and loops reading their bound through the
  object each pass, become blocks. Not yet a supported route.

## Version 1.0.1 — fixes

Everything since 1.0.

### Fixed

- **C: a prefix sum gave the wrong answer.** A loop that reads its running
  value inside the loop (`s += a[i]; b[i] = s`) was made a par block as if the
  value were a reduction, so each chunk started its sum from zero, on the CPU,
  the GPU and `auto`. Such a loop now stays serial.
- **par on the GPU: a C or C++ loop's read-only arrays are not copied back.**
  Every array a lifted loop captured came back from the device after a GPU
  run, its inputs included; into read-only memory (a string literal, a
  `const` table) that faulted on Metal. Only the arrays the loop writes come
  back now, which also halves the traffic for a loop such as saxpy's.
- **par on Metal: integer arithmetic that wraps.** A kernel did signed
  32-bit arithmetic in MSL's `int`, where overflow is undefined, and Metal's
  compiler could fold a comparison on a wrapped value: a C loop that wraps
  through `unsigned` gave another answer on the GPU than on the CPU.
- **par on the Pi 5's GPU: a C or C++ loop over `double`** was sent to V3D,
  which has no doubles, and Mesa aborted the program. It runs on the CPU
  there now (and on any Vulkan device without doubles).
- **C: `trunc … to i1`** in clang's IR (the low bit of an integer) was read
  as `x != 0`.
- **The vectoriser and the loop unroller with a value computed in a loop's
  condition** from the counter: a reduction reading such a value was
  vectorised without a lane form of it, and the unroller then crashed. The
  loop stays scalar.
- **win64: `atexit` handlers run** at the end of a program (and stdio is
  flushed), and a C program calling `atexit` links.
- **x86-64 Linux: constructors in a C program's clang-compiled objects run.**
  xcc's link left out their `.init_array`, so an
  `__attribute__((constructor))` function never ran; `__dso_handle` is
  defined for them too.
- **macOS: code sections other than `__text`** in an object from clang (a C++
  global constructor's `__StaticInit`) were left out of xcc's own link.

### Work towards a C++ front end

- xcc's own links for C++ on Linux, macOS and Windows, exceptions included; a
  corpus of C++ programs; loops beside a read-only array guarded at run time;
  libstdc++'s unrolled reductions re-rolled. Not yet a supported route.

## Version 1.0 — C arrays on the GPU, options on the command line, and a probe that finishes measuring

Everything since 0.9.7.

### New

- **`--xc-*` options on a program's command line.** A program with a `par`
  block takes every argument starting `--xc-` out of its arguments before
  `main` sees them, and sets the runtime variable it names: `--xc-par=gpu` is
  `XC_PAR=gpu`, `--xc-par-report` is `XC_PAR_REPORT=1`, `--xc-probe` is
  `XC_PAR_PROBE=1`. Scanning stops at `--`. `--xc-help` lists the options;
  `XC_PAR_SECRET` has none, since a process listing shows a program's
  arguments. C programs get the same. `-fno-xc-args` builds a program that
  passes every argument through. See
  [Options on the command line](/compiler/usage/environment/#options-on-the-command-line).
- **The probe measures every block to the end on its first run.** Under
  `XC_PAR_PROBE=1` (or `--xc-probe`), after its tile sweep a block's first run
  carries `auto`'s own measurement to the end, on copies of the block with the
  arrays it writes put back after each run, and keeps `auto`'s choice; the next
  run of the program places the block without measuring. A block that runs
  once per program run, which `auto` could not finish measuring before, is
  placed from the second run on; the report says when a block is one.

### Faster

- **C loops over `malloc`'d arrays run on the GPU.** A loop `--par-style`
  lifts from C over memory from `malloc`, `calloc` or `realloc`, or over
  pointers passed into the function, now has its length: the accesses that
  run for every item reach both ends of the array's footprint, so the runtime
  sizes the array from that. Such blocks stayed on the CPU before ("an array
  whose size is not known").
- **Loops that fill an array from its index** (`a[i] = i * K ^ x`) step the
  lane values by an add, as clang does, not a vector multiply per group:
  sort_small on an Apple M4 Max, 1.16 s to 1.00 s (clang 0.99).
- **arm64: a short-circuit `&&` test with nothing to copy on either edge**
  branches straight to its blocks, so a loop like mandel_deep's escape loop
  ends in one conditional branch. On a Raspberry Pi 5 the old loop ran at one
  of two speeds depending on the code before it: mandel_deep on one core,
  54.98 s to 50.77 s (0.9.6: 51.87 s).
- **C: functions xcc leaves to clang are unrolled and interleaved** as clang
  builds them; they were compiled with clang's unrolling off.

### Fixed

- **C loops run on the GPU over `malloc`'d memory get their real length, or
  stay on the CPU.** A lifted loop reported no size for a pointer it captured
  (with five or more captures, another capture's size), and the runtime took
  a length of 0 as a size: the GPU wrote nowhere and the results came back as
  zeros, on Metal, Vulkan and CUDA. A block whose length is unknown or too
  short for what it touches stays on the CPU.
- **The loop unroller and vectoriser with values computed in a loop's
  condition.** clang's IR can compute an address from the counter in the
  condition block and use it in the body; every unrolled copy reused the first
  copy's address, and a vectorised loop's remainder kept the vector loop's
  last address. C programs could meet it at -O2.
- **An unrolled loop that leaves on a true test** (clang's `icmp eq` exit)
  left after the first element in its unrolled copies.
- **C on macOS: a pointer at an offset from a symbol in the code clang
  compiles** (a computed goto's label table, `char *p = buf + 4`) pointed at
  the symbol itself after xcc's link: a computed goto went back to its
  function's start and never returned.
- **C: a parameter marked `dereferenceable(N)`** in clang's IR lost its name.
- **`-std=<standard>` for C** is listed in `xcc -h` and on the C programs page.

### Work towards a C++ front end

- First steps of reading C++ through clang, as C is: a table of languages,
  and loops over arrays, `std::vector`, `std::array`, iterators and the
  parallel algorithms (`std::execution`) made into par blocks, on macOS. Not
  yet a supported route.

## Version 0.9.7 — C fuses like clang, checked virtual calls, and par's choices

Everything since 0.9.6.

### Changed

- **C fuses its multiply-adds on every target.** A C file's multiply-adds
  within an expression are fused, as clang does by default
  (`-ffp-contract=on`), on x86-64 and win64 as well as arm64.
  `-ffp-contract=fast` fuses across statements too, `-ffp-contract=off` not at
  all. On x86-64 the fused instruction is in the code built for a CPU with FMA:
  the whole program under `-mavx2` or `-msimd=avx512`, and under the default
  `-msimd=auto` the AVX2 and AVX-512 copies the program picks at load. C perlin
  on one thread of a Ryzen 9 9955HX: 81.7 ms to 75.4 ms (clang 74.8).
- **`:goal(accuracy)` never fuses.** Under `-fgoal=accuracy` nothing is fused
  on any target, C included; arm64 C fused before.
- **Checked builds check virtual calls.** Under `-fbounds-check` and
  `-fbounds-check=light`, on arm64, x86-64 and win64, a virtual call checks that
  the object's vtable pointer lies in the class tables of a loaded image, and
  stops with the call site and the pointer if it does not: a heap overrun or a
  use after free that overwrote an object no longer sends its calls anywhere.
  Libraries and plugins need no registration. See
  [Virtual calls](/compiler/usage/cli/#virtual-calls).

### Faster

- **Checked loops.** Under `-fbounds-check=light` a heap check in a loop
  compares against a bound computed once before the loop, and a counted loop
  whose accesses all fit runs an unchecked copy, which vectorises as an
  unchecked build does. A failing access still stops on the same iteration
  with the same report. An xcc built with the checks compiles a large program
  with 1.44 times the instructions of an unchecked one, from 1.82; a byte-copy
  loop runs at the unchecked speed.
- **par blocks over arrays of structs run on the GPU**, written in xc or lifted
  from C, with fields of 1, 2, 4 and 8 bytes, padding, nested structs and
  `bool`, on Metal, CUDA, Vulkan and WebGPU.
- **Device reductions on Vulkan** run one item a thread across dispatches, and
  the runtime times two settings and keeps the faster. On a Raspberry Pi 5's
  GPU: perlin 96.7 ms to 55.9 ms, nbody 32.5 to 23.7, mandel_deep 9.95 s to
  8.39.
- **`par` auto from a machine using a remote GPU.** Checking a remote tile's
  results ran on one thread and held up every other tile; it runs on every CPU
  thread now. md5 from a Raspberry Pi 5 using a remote RTX 5080: 386 ms to
  124 ms.
- **Forced device sets.** Under `XC_PAR=gpus` or `all`, each device's measured
  speed is kept between runs, so a slow device no longer holds a fast one back:
  md5 on an integrated Radeon with a remote RTX 5080, 33.0 ms to 6.8 ms.
- **`par` auto on an Apple M3 Max** no longer settles on a CPU and GPU split
  that is slower than the GPU alone: a split must beat the best single device
  by more than 10%.
- **Loops that store their own index** (`a[i] = i`) vectorise: sort_small on a
  Raspberry Pi 5, 3.19 s to 3.06 s.

### Fixed

- **A lost Vulkan GPU no longer hangs the program.** The loss is reported once,
  naming the GPU, and the work it held is finished by the other devices or the
  CPU.
- **Freed arrays and the Vulkan runtime.** A tile worker kept a freed array's
  memory imported until its next run, and the next submission on some drivers
  was rejected: a program that freed arrays between `par` runs could fail on
  an AMD integrated GPU.
- **A false bounds-check report.** `-fbounds-check=light` could report a stack
  buffer that sat above a saved register holding the heap marker as a heap
  block of 0 elements.
- The compiler's byte images (object files, executables, signatures, archives)
  are byte buffers throughout, which cuts its memory use on large programs.

## Version 0.9.6 — overlapping pointers, GPU kernel choice, and checks that cost less

Everything since 0.9.5, with 0.9.5.1's fix.

### Fixed

- **Vectorised loops and overlapping pointers.** A loop over two pointers
  could be vectorised even when the destination lay just past the source,
  so later elements read values the loop had already written, on arm64 and
  x86-64 at the default settings. Such a loop now compares its pointers
  before it starts and runs element by element when they overlap. Loops
  over globals, locals and new arrays, which cannot overlap, vectorise as
  before.
- **Loops `--par-style=auto` lifts, with overlapping arrays.** A pointer
  loop the compiler lifted into a `par` block ran on several threads even
  when its arrays overlapped. The runtime now works out how much of each
  array a run touches and runs the block on one thread when they overlap.
  Separate arrays, a call that works in place, and disjoint halves of one
  array still run in parallel.
- **The stack canary guards local arrays.** A function's local arrays now
  sit next to the canary on arm64, x86-64 and win64, so a write that runs
  off the end of one reaches the canary before another local. In 0.9.5 a
  16-byte overrun of a 16-byte array changed a neighbouring variable and
  the function returned normally; now the program stops with "stack
  smashing detected".
- **The canary's seed.** x86-64 Linux programs built static now take it from
  the kernel's `getrandom`, and win64 programs from the CPU's `RDRAND`.
  Before, both mixed the cycle counter with addresses.
- **`:goal(accuracy)` gives one answer on every device.** Each float
  operation now rounds on its own on every CPU and GPU: arm64 fuses a
  multiply and an add only under `:goal(speed)`, as x86-64 does, and SPIR-V
  kernels mark their arithmetic so drivers don't fuse it. A 2048×2048
  Mandelbrot under accuracy gave three totals across x86-64, arm64 with
  Metal, and the Raspberry Pi 5's GPU; it now gives one. The SME and NEON
  matrix kernels fuse whatever the goal.
- **Which goal a loop has.** A loop or block takes its own `:goal`, else the
  goal of the loop or block around it, else the file's `#goal`, else
  `-fgoal=`, else the default: speed for a `par` block, whether you write it
  or `--par-style` makes it from a loop, and accuracy for a plain loop. A
  `#goal` line no longer overrides the loop around an inner loop, a block's
  own `:goal(speed)` now overrides `#goal accuracy`, and `while` loops take
  the file's and the build's goal. `-fgoal=accuracy` gives a lifted loop the
  serial loop's answer on every device. See
  [Which goal applies](/compiler/language/par/#which-goal-applies).
- **Bounds checks see pointers made by adding to an array.** With
  `-fbounds-check`, `q = a + 4; q[6]` is checked against `a`; it read past
  the end unchecked before. The debug level also checks a pointer into the
  middle of a block that is passed to another function.
- **macOS: Objective-C objects built by clang link.** xcc's linker makes the
  `objc_msgSend$<selector>` stubs clang now calls by default.
- **Android with `--no-self-host`** links through the NDK's clang again,
  as an executable or an `--emit-apk` payload.
- **`XC_PAR_PROBE=1` learns the right device.** The probe timed the CPU as one
  tile worker, so it underrated the cores. On a Raspberry Pi 5 it chose the
  GPU (118 ms a run) for a Mandelbrot the cores run in 90 ms; it now
  chooses the cores.
- **The compiler removes its scratch files.** A C compile left seven files
  in `/tmp`.

### Faster

- **`par` auto chooses between a block's two GPU kernels.** A block whose
  inner loop has a known trip count carries two GPU kernels, and xcc picked
  one by a fixed rule per device. `auto` now times both on the GPU it uses
  and keeps the faster in the program's settings. On an M4 Max's Metal,
  mandel_deep goes from 45.5 ms to 38.0 ms. On an RTX 5070 and an RTX 5080
  each keeps the kernel that measures faster. `XC_PAR_VARIANT=plain|trips`
  still forces one.
- **One item per GPU thread for blocks that loop inside.** Vulkan, Metal,
  CUDA and WebGPU run each item of such a block on its own thread up to the
  device's launch limit, so the threads finish together. mandel_deep: 9.7%
  faster on the Pi 5's GPU, 5.3% on a Radeon 610M, 50.7 ms to 48.0 ms on an
  M3 Max's Metal, and 100.5 ms to 98.1 ms in Chrome's WebGPU. Blocks of
  4M items or fewer launch as before.
- **Loops that convert between integers and floats vectorise**, in both
  directions, keeping xc's rule that an out-of-range float converts to 0.
- **`par` blocks that also sum** run their vector chains side by side: four
  on arm64, two on x86-64.
- **arm64 loops.** A chain loop with an odd number of rounds is unrolled as
  an even one is: a 37-round float chain over 4M items, 780 µs to 469 µs on
  an M3 Max. A zero test that leaves the loop is a `cbz`/`cbnz` to code
  outside it: sort_small on the Pi 5, 3.50 s to 3.19 s. Loops with a
  parameter or a float constant as an operand vectorise.
- **Bounds checks cost less.** Under `-fbounds-check=light` a failed check's
  trap ends its block, so an inlined check leaves no call in the loop; a
  retain and release with nothing between them go, so a checked search loop
  runs in 0.37 s instead of 0.50 s; and small accessors such as `Array.get`
  have their checks inlined, 6% fewer instructions for a checked xcc
  compiling a large program.
- **Compile time.** A module of 1,600 classes compiles in 15.7 s, from 32.5 s,
  and four times the classes now costs 5–6 times the time, from nearly 10.

### Documentation

- **[A GPU on another machine](/tutorials/remote-gpu/)**: a tutorial
  for xcd, from installing the daemon to checking the report.
- **[Future work](/compiler/future-work/)**: the plan for LLVM IR as an input,
  so C++, Rust, Swift, Zig, Fortran and other languages built on LLVM get
  xcc's optimiser, `par` extraction and back ends.
- The GPU, C and networked benchmark pages have a heading for each machine,
  and the CPU page says each program runs on one thread.
- The Phoronix Test Suite profiles run on arm64 Linux as well as x86-64.

## Version 0.9.5.1 — `auto` for a block run once

One fix to 0.9.5.

### Fixed

- **`par` auto now measures a block the program runs once.** `auto` timed
  each choice from its second run in a process, so a block that a program
  runs once per run was never timed, and stayed on its first guess for
  good. On a Raspberry Pi 5 that guess was the GPU, 118 ms for a 2048×2048
  Mandelbrot whose four cores take 90 ms. The program now notes that the
  block ran once, times each choice on a later run in turn, and after a few
  runs keeps the fastest. On the Pi that's the cores and the GPU together,
  68 ms, for the xc version, and the cores alone, 88 ms, for the C version.
- **A learned split between devices keeps its rates.** A run that went
  straight to a learned "every device" choice split the block between the
  CPU and the GPU without their measured speeds, so the split was a guess:
  the same Mandelbrot took 116 ms where it had been measured at 68.
- The settings `auto` keeps are re-learned for 0.9.5.1.

Programs that run a block several times in a process, the benchmarks among
them, measure as before, so 0.9.5's figures stand.

## Version 0.9.5 — the Raspberry Pi 5, and branches on one bit

Everything since 0.9.4.

### Faster

- **arm64: a float choice on one bit is a branch.** A loop that picks a
  float by one bit of a value, `(h & 1) ? -u : u` as perlin's gradient
  does, now branches around the arithmetic only that side needs, tested
  with `tbz`/`tbnz`, instead of computing both sides and choosing. The
  values that meet after such a branch share registers, so the loop keeps
  them out of memory. C perlin on one Raspberry Pi 5 core: 358 ms to 324 ms
  (clang: 339 ms, GCC: 282 ms); on an M4 Max, 73.5 ms to 66.6 ms, and the xc
  perlin 76.0 ms to 63.7 ms.
- **`par` auto on a GPU that cannot run a block.** Where the GPU cannot run
  a block, such as the Raspberry Pi 5's V3D with a block whose GPU version
  needs 64-bit integers, `auto` compares the CPU's threads with one thread
  and keeps the faster. The Pi's C saxpy: 34.4 ms to 27.8 ms.
- **A few small loops stay where they are.** `--par-style=auto` leaves a
  nest of small loops whose total work is known and small (a 4×4 tile) in
  place, rather than making it a `par` block that is launched every time the
  code around it runs.

### Fixed

- **`par` on the Raspberry Pi 5: no crash in `auto`.** A block whose GPU
  version needs 64-bit integers could reach the Pi's GPU through the tile
  queue while `auto` measured every device, and the driver stopped the
  program.
- **`asm` blocks on arm64 and x86-64: a `;` ends a statement**, as on the
  6502, and the rest of the line is a comment. The x86-64 assembler rejected
  the `;` before.
- **`XC_PAR_VULKAN_DEVICE` and `XC_PAR_CUDA_DEVICES` take whole numbers**:
  `XC_PAR_CUDA_DEVICES=10` chose cards 1 and 0.

### Changed

- **xcd checks the machines' data layout.** A program and a daemon must now
  agree on byte order and pointer width as well as the xcc version, and
  either refuses the other otherwise, saying why. Every machine `par` runs on
  is little-endian with 8-byte pointers, so all of them work together as
  before; a 0.9.4 daemon and a 0.9.5 program refuse each other, as any two
  versions do.

### Documentation

- **A new [home page](/) and an [Architecture](/compiler/architecture/) section**: how
  xcc finds, validates and measures data-parallel loops, generates GPU kernels, tiles work
  across devices and the network, and what it optimises, with diagrams.
- **[Parallel blocks](/compiler/language/par/)** lists the Raspberry Pi 5's
  GPU, and what a GPU without 64-bit integers runs.
- **[Inline assembly](/compiler/language/inline-asm/)** has arm64 and x86-64
  examples.
- **[Performance](/compiler/performance/)**: `method_call` is out of the
  geometric means, beside `matrix_mul_f32`, and in every table and chart.
  **[Networked](/compiler/benchmarks/network/)** has a Raspberry Pi 5 table.

### Benchmarks

- **Where xc stands.** Over the eighteen benchmarks in the means, xc's code
  runs 1.14x faster than clang's C++ on an M3 Max and 1.07x faster on a Ryzen
  9 9955HX (0.9.4: 1.13x and 1.04x), and 1.29x faster than GCC's on both. The
  [performance page](/compiler/performance/) has every figure.
- **perlin on a Raspberry Pi 5**: the xc version on one core 386 ms to
  325 ms, and 65.4 ms to 63.9 ms with `par` auto choosing; the C version on
  one core 358 ms to 324 ms, ahead of clang (339 ms).
- **The C suite** on the Ryzen: xcc's single-thread code is 2.5x faster than
  clang's and 2.3x faster than GCC's, and on every thread 3.0x faster than
  clang with OpenMP and 2.1x faster than GCC with OpenMP.
- **The GPU**: on the M3 Max, `md5` runs 23x faster on its GPU than on all
  sixteen CPU cores.
- **GPUs over the network**, every client measured again with 0.9.5: from
  a Raspberry Pi 5, `mandel_deep` runs about ten times faster on a remote RTX
  5080 than on the Pi's own CPU and GPU, and `md5` takes half the remote
  card's time on both GPUs together. From the Linux machine, `auto` now
  matches the machine alone for `md5` (it was three times slower). The
  [networked page](/compiler/benchmarks/network/) says where `auto` still
  misses.

## Version 0.9.4 — virtual calls in loops, and the Raspberry Pi's GPU and CPU code

Everything since 0.9.3.

### Faster

- **A virtual call in a loop can become a direct call.** When the
  receiver's class has at most four small methods for the call in the
  program, the loop tests the class and calls the method directly, so it can
  be inlined; any other class still dispatches. When the receiver does not
  change in the loop, the test runs once before it, and each class gets its
  own copy of the loop, which can then be unrolled and vectorised like any
  other. `method_call`: 0.92 s to 0.10 s on an M4 Max, 1.41 s to 0.060 s on
  an x86-64 Core i5-14500. `poly_dispatch`, whose receivers change with every
  element: 1.04 s to 0.51 s on that Core i5, 1.51 s to 0.94 s on an M3 Max.
  On an M4 Max, where indirect calls are cheap, it is slower (0.53 s to
  0.60 s).
- **Raspberry Pi 5 GPU: loops inside a `par` block run well.** A `par` body
  with an inner loop of a fixed trip is unrolled so the V3D GPU counts it in
  one group, and `sqrt` is the GPU's own instruction. The nbody benchmark on
  the Pi's GPU: 110.7 ms to 32.6 ms.
- **Vulkan: byte arrays are byte buffers.** A store to an array of bytes was
  two atomic operations on its word; with Vulkan's 8-bit storage it is one
  store. perlin on the Pi's GPU: 119.8 ms to 96.7 ms, and 80 ms to 68 ms
  with `par` auto. A GPU without 8-bit storage runs such a block on the CPU.
- **arm64: loops of independent vector chains are unrolled twice.** A loop
  that updates several independent vectors (`v = v * k + c` for each) now
  writes each result to a register other than its input. On one Pi 5 core:
  10.6 to 15.5 GFLOPS, and 42.5 to 62.2 GFLOPS on four.
- **arm64: a loop's exit leaves it out of line, and arm64 Linux aligns its
  loops.** A loop whose exit needs copies jumps out to them instead of
  jumping over them on every pass, and `x == 0` against an unsigned value is
  one `cbz`. Loop heads on arm64 Linux are aligned to 32 bytes, as they
  already were on macOS: without it, the same loop ran at whatever speed its
  address gave it (poly_dispatch on a Pi 5 core took 1.94 s or 2.68 s by
  where the link put it). On a Pi 5 core: sort_small 4.50 s to 3.50 s
  (clang: 3.25 s), sieve 4.40 s to 4.25 s.
- **arm64: more registers for floats, and fewer compares.** Four more float
  registers hold values between calls, a C cast from float to integer
  converts straight into its result, and a compare the flags already hold is
  not repeated. C perlin on one Pi 5 core: 403 ms to 358 ms (clang: 339 ms,
  GCC: 282 ms).
- **arm64: a shifted term adds into its vector total in one instruction**
  (`usra`). int_muldiv on one Pi 5 core: 5.99 s to 5.46 s, level with
  clang; on an M4 Max 1.31 s to 1.15 s.
- **Linking on macOS is much faster.** The Mach-O writer sorted and searched
  its symbols in quadratic time. Linking xcc itself took 299 s and 1.52 GB;
  it now takes 3.3 s and 702 MB, with byte-identical output.
- **A loop of a few items stays where it is.** `--par-style=auto` no longer
  makes an innermost loop of under 256 items, known at compile time, into a
  `par` block, which cost a launch every time the code around it ran.

### Fixed

- **C on macOS: programs using `fopen`, `fputs` or `fwrite` link.** The
  SDK declares them under assembler names, which xcc read as private
  constants, so the link failed with undefined `cg_` symbols.
- **Vulkan on an integrated GPU: freeing an array the GPU shared is safe.**
  An array an integrated GPU (Radeon, the Pi's V3D) used in place stayed
  mapped in the runtime after it was freed, so a later array at the same
  address could be handed to the GPU with stale pages; RADV rejected the
  work. The runtime now lets go of the array when it is freed, as the CUDA
  runtime already did.

### Documentation

- **[Environment & settings](/compiler/usage/environment/)**, a new page:
  every environment variable a program or xcc reads, in one place, and the
  settings store each program keeps on macOS (`defaults`), Windows (the
  registry, `HKEY_CURRENT_USER\Software\<program>`), Linux, Android and the
  Raspberry Pi (`~/.config/<program>.conf`) and in a browser, with the
  commands to read, set and remove what is there, and what `par` keeps in
  it.

### Benchmarks

- **Where xc stands.** Over the nineteen benchmarks in the means, xc's code
  runs 1.28x faster than clang's C++ on an M3 Max (0.9.3: 1.10x), 1.29x on
  a Ryzen 9 9955HX (0.9.3: 1.07x) and 1.21x on a Raspberry Pi 5 (0.9.3:
  1.08x). One benchmark carries much of that: `method_call`, whose virtual
  call is now direct, runs 9x faster than in 0.9.3 on the M3 Max and 49x on
  the Ryzen. Without it, xc is 1.13x faster than clang on the M3 Max, 1.04x
  on the Ryzen and 1.09x on the Pi. On the Ryzen that is a little below
  0.9.3's 1.06x without it: xc's times are unchanged there, and clang's
  `array_map` and `array_sum` ran faster in this run (the same clang 21.1.8
  gives them two different speeds from run to run). The
  [performance page](/compiler/performance/) has every figure and says
  which benchmark weighs most.
- **Against GCC** xc is 1.32x faster on the M3 Max, 1.58x on the Ryzen and
  1.36x on the Pi (0.9.3: 1.13x, 1.23x, 1.21x).
- **The Pi 5's GPU**: nbody 110.7 ms to 32.5 ms, perlin 119.2 ms to
  96.7 ms (and 80.0 ms to 65.4 ms with `par` auto choosing).
- **The C suite** on the Ryzen is unchanged from 0.9.3: xcc's single-thread
  code is 2.47x faster than clang's and 2.30x faster than GCC's. On the
  Raspberry Pi 5 it is 1.31x faster than clang's and 1.50x faster than GCC's
  (0.9.3: 1.29x and 1.48x), with perlin 1.13x faster than in 0.9.3.
- **Measured twice where it had to be.** The release was re-cut once: its
  first build made `sieve` 28% slower on macOS, which the benchmarks caught.
  The x86 C suite and the Linux and Windows `par` CPU figures were measured
  again on idle machines, because CI work had shared those machines during
  the first run.

## Version 0.9.3 — xcc on the Raspberry Pi, for real, and far less memory

Everything since 0.9.2.

### New

- **A `par` body reads `self`'s fields.** In a method, `self.n`, `self.v[i]`
  and other fields of the class can be read inside a `par` block. They are
  captured by value, as a bare field name already was. So a method's loop
  that only reads its object's fields is now lifted by `--par-style=auto`.
  A loop that calls a method on `self`, or writes a field, stays as written:
  methods are not run in parallel automatically.
- **A repeated reduction runs once.** An outer loop around an inner loop
  that adds the same total on every pass is computed as one pass and a
  multiply, whatever order the additions are written in. It is exact for
  integers. Floating point is left alone.

### Faster

- **Compiling a program with large global arrays takes a fraction of the
  memory.** On Linux and Windows a zero-filled global cost about 80 bytes of
  compiler memory per byte of array. A program with two 64 MB arrays needed
  10 GB, more than a Raspberry Pi 5 has. The same program now compiles in
  under 600 MB, and xcc links itself in 1.4 GB instead of 4.7.
- **x86-64: dividing vectors by a constant is quicker.** The two halves of
  each product are merged with one permute (AVX-512) or a shift and a blend
  (AVX2), not two shuffles. int_muldiv on a Ryzen 9 9955HX: 0.419 s to
  0.377 s.
- **x86-64: loop counters stay in registers in vectorised loops.** Vector
  values no longer use up the general registers. Floats outside the vector
  registers a function uses get registers of their own.
- **`par` auto can choose one thread** when that is fastest for a block. On
  a Raspberry Pi 5, the `par` saxpy benchmark goes from 34.4 ms to 26.9 ms.

### Fixed

- **xcc unpacked anywhere finds its own library.** Run from PATH, it looked
  for its library in /opt/xcc. So an archive unpacked anywhere else, as the
  downloads page says to, could not build hello-world on any Linux or macOS
  machine. That includes the Raspberry Pi 5, which 0.9.2 said it supported.
- **A class's ivars declared in one list** (`float scale, bias;`) can all be
  named in a `par` body.

### Benchmarks

- **Two benchmarks can no longer be skipped.** `int_muldiv` and `array_sum`
  added the same total on every one of their millions of passes, so a
  compiler could do the passes once. GCC did, partly, which made it look 2x
  faster than xc on int_muldiv. Each pass now adds a value that depends on
  the pass. The old forms stay as `int_muldiv_hoist` and `array_sum_hoist`,
  which measure whether a compiler finds the repetition: xc runs both in
  microseconds.
- **Every language is measured on every machine.** The 0.9.2 page compared
  arm64 with the other languages on one benchmark only. The corrected
  figures went up the same day.
- **The C suite's "one thread" xcc figures are one thread again.** Since
  0.9.2 lifting is the default, and the benchmark built its one-thread xcc
  program with no flag, so in 0.9.2 that program ran its loops on every
  thread or the GPU. The 0.9.2 figures in that column were wrong; it is now
  built with `--par-style=cpu`.
- **Where xc stands.** Over the nineteen benchmarks in the means, xc's code
  runs 1.07x faster than clang's C++ on a Ryzen 9 9955HX (0.9.2: 1.01x
  slower) and 1.10x faster on an M3 Max (0.9.2: 1.12x). `int_muldiv` and
  `array_sum` changed, so the two releases are not timed on quite the same
  programs. On a Raspberry Pi 5 xc is 1.16x faster than clang++ and 1.21x
  faster than g++. The [performance page](/compiler/performance/) has every
  figure.
- **The C suite runs on the Raspberry Pi 5** as well, every benchmark
  included: xcc's single-thread code is 1.29x faster than clang's there, and
  1.48x faster than GCC's.

## Version 0.9.2 — plain loops in parallel, and xcc on the Raspberry Pi

Everything since 0.9.1.

### New

- **Plain loops run in parallel.** `--par-style=auto`, the default, makes a
  `par` block of each loop whose iterations are independent, and each block
  picks the CPU's threads, the GPU or both as it runs. `--par-style=threads`
  keeps them on the CPU's threads, `gpu` starts them on the GPU, and `cpu`
  leaves every loop as written. It replaces `--par-auto`. A loop that cannot
  gain is left as written: one whose iterations are not independent, or that
  a GPU could not run, compiles exactly as `--par-style=cpu` builds it, and a
  loop with a small constant count that calls nothing (under 65,536
  iterations) is not lifted at all. `-Wpar-auto` says what was lifted and
  why the rest was not.
- **xcc runs on a Raspberry Pi 5** (64-bit Raspberry Pi OS, Trixie), from its
  own download, `xcc-linux-arm64`.
- **libRuntime.** Every program links its runtime from a shared library
  built once for each target and installed with the compiler, instead of
  compiling it in. A program that uses `par` builds in a few seconds: a
  one-loop program took 54 seconds on a Raspberry Pi 5 with 0.9.1 and takes
  6.7 now (2.9 on x86-64 Linux, 2.3 on a Mac), and is about half the size. To
  run a program on another machine, copy `libRuntime` beside it, or build it
  with `--no-runtime-lib`. See
  [the runtime library](/compiler/usage/cli/#the-runtime-library).
- **A plugin built for another ABI is refused** when it is loaded, rather
  than crashing: `bundle.json` records each platform's ABI and xcc version.
- **CPU threads are pinned to CPUs on Linux**, so a block's pieces do not
  wait on one another when the scheduler moves one. `XC_PAR_PIN=0` turns it
  off.

### Faster

- **Compiling is faster**, most of all for big functions: the optimiser's
  dominator, block-merge, reassociation, LICM and dead-function passes no
  longer rescan the whole function for every block or symbol, and a static
  Linux or Windows program fills memory with `rep stosb`, not a byte at a time.
- **arm64 loops start on 32-byte boundaries on Apple CPUs.**
- **Long vectorised loops stay vectorised.** An unsigned loop of 2^31
  iterations or more, its count known only when it runs, ran entirely in its
  scalar remainder: a `par` block of 2.8 billion items took three times as
  long on one thread as it should.

### Fixed

- **Only one thread drives the `par` runtime at a time**: another thread's
  block runs serially on that thread instead of racing it.
- **A block whose GPU run fails and falls back to the CPU says so only under
  `XC_PAR_REPORT`**; the answer was right either way.

### Benchmarks

- **The language benchmarks compare one thread with one thread**: an xc
  program runs its `par` blocks on one CPU thread (`XC_PAR=cpu
  XC_PAR_THREADS=1`), as the C++ and Swift beside it do.
- **`arc_array` adds `get() ^ r`** in every language, so no compiler can take
  one pass's sum for all of them. Its figures are not comparable with earlier
  releases'.

## Version 0.9.1 — faster x86-64, and a fix for summed loops

Everything since 0.9.

### Fixed

- **A summing loop could get the wrong answer at -O2 and -O3 on arm64.** A
  reduction that starts from a non-zero constant, with a bound that is a
  multiple of four vectors but a trip count that is not, was unrolled from the
  wrong count. Every release since 0.86 at least had it.
- **The escape-loop vectoriser on arm64 no longer runs out of vector
  registers.** 0.89 interleaved four copies of an escape-time loop (mandelbrot)
  without checking they fit, and some failed to build; it now halves the copies
  until they fit.
- **`XC_PAR_REPORT` says a block stays on the CPU only when it does.**

### Faster

- **x86-64**, on a Ryzen 9 9955HX:
  - a vector division by a constant takes five instructions where it took
    eight (int_muldiv 1.31 times faster);
  - a conditional branch is one jump, with the other edge falling through
    (sieve 1.10 times faster);
  - an unrolled vector loop builds its lane indices once per iteration, not
    once per copy (call_depth 1.10 times faster);
  - a loop's counter and its next value share a register, so a vectorised
    loop closes with one branch and no copy (matrix_mul 1.06 times faster,
    struct_copy 1.05).
  - a byte or 16-bit load goes straight into its register, zero-extended,
    and every function starts on a 16-byte boundary (arc_array 1.05 times
    faster).
- **Big modules compile much faster for arm64.** Two lookups in the arm64
  back end searched every symbol in the module, one of them for every virtual
  call: the compiler's own driver, which imports most of the tree, took 160
  seconds where it now takes 23. An object with thousands of classes no
  longer slows down with the square of their number.
- **GPU kernels come in two forms, and each GPU runs the one it does best.** A
  `par` block whose loop exits early (an escape-time test, as in mandelbrot)
  carries a second kernel that runs eight trips of the loop per exit test. The
  Raspberry Pi 5's GPU and NVIDIA GPUs run it (the Pi's mandelbrot 1.8 times
  faster, NVIDIA's up to 1.16); AMD and Apple GPUs keep the plain kernel, which
  they run faster. `XC_PAR_VARIANT=plain|trips` picks one.
- **`gpus` on a machine with one GPU** runs a bandwidth-bound block in a single
  launch rather than splitting it with the CPU.

### Other

- **A category's `final` and `static` methods reach the modules that import
  it**, so one class can be spread over files compiled separately. A
  category method that can be overridden stays private to its module.
- **Each compiler archive carries the TLS library** in its own `3p`, so
  `#use <tls>` works from a download with nothing else installed.
- **A library found in a format this xcc cannot read is skipped.** xcc warns
  that the copy it found is incompatible, names it by its full path, and keeps
  searching the other library directories for one it can use.

## Version 0.9 — smaller objects, and a block's own device

Everything since 0.89.

### Rebuild your libraries and plugins

- **Class instances have an 8-byte header.** On the 64-bit targets (macOS, iOS,
  android, arm64 Linux, x86-64 Linux, Windows), an object made with `new C`
  carried the same 40-byte header as an array. It now carries 8 bytes, its
  magic and its reference count, so a one-field object is a 32-byte allocation
  rather than 64. The vtable gains a word, so **an xc library, bundle or plugin
  built with an earlier xcc must be rebuilt**: importing such a library is
  refused with a message that says so. A plugin cannot be checked yet, so
  rebuild it.
- **Each compiler install has its own third-party tree**, `<prefix>/3p` (such
  as `/opt/xcc/0.9/3p`), searched before the shared `/opt/xcc/3p`, which keeps
  the libraries the earlier compilers built. `xcc --print-3p-dir` names it, for
  scripts that install a library for a given compiler.

### New

- **A `par` block can name its default device**: `par frame :device(gpu) { … }`
  (`cpu`, `gpu`, `gpus`, `all` or `auto`). `auto` does not measure a block that
  has one, so a block meant for the GPU, to keep the CPU's threads free, runs
  there from the start. The user's settings and `XC_PAR` still override it, and
  so does the program's `Par.device`, which now ranks below the user's
  settings, so the user always has the last word.

### Faster

- Objects take half the memory, and programs that keep many of them stay in
  cache longer: on a Raspberry Pi 5, `arc_array` runs in 1.55 s from 2.90 and
  `arc_alloc` in 2.09 s from 2.53 (clang++: 1.42 and 2.01). Compiling the
  compiler's optimiser takes 23% less memory.
- A struct local that is only stored to, never read, is no longer written at
  all: `struct_copy` on a Pi 5 runs in 2.58 s from 3.10.
- `(x + c) * k` beside `x * k` shares one multiply: `call_depth` on a Pi 5 runs
  in 3.85 s from 4.05.
- On arm64 a loop's compare against a constant `cmp` cannot hold (such as
  `i < 2200000000`) keeps the constant in a register instead of rebuilding it
  every turn.

### Fixed

- A `for` loop over a call whose argument was itself a temporary, such as
  `for (w in words(name.trimmed()))`, released that temporary once for every
  element: freed memory was written.
- Designable classes were never registered for their `.rsc` documents since
  UXKit's `UXNib` became `UXRsc`: an app's own designable classes could not be
  made by name.
- `xcc prog.xc` with no `-o` crashed. It prints the program's assembly, as `-S`
  does.
- `new C[n]`, for a class whose `init` takes arguments, called that `init` on
  the first element with no arguments.
- `--no-self-host` on macOS links through clang against the same runtime as the
  in-house link. It used to compile a C runtime the driver generated, which had
  fallen behind the object layout: a program's reference count was read at a
  different place from where it was kept. Android builds no longer go through
  the NDK's clang: they link in-house, as they do by default.

## Version 0.89 — Raspberry Pi 5, and its GPU

Everything since 0.88.

### New

- **A new target, `-A arm64-linux`: Linux on 64-bit Arm with glibc**, such as a
  Raspberry Pi 5 running Raspberry Pi OS. It builds from any host with the same
  in-house assembler and linker as the other targets, links against the
  system's glibc dynamically, and refuses at link time an import that nothing
  defines, rather than leaving it for the loader to find. `-l<name>`, `#import`
  of the system's libraries, the TLS library (https and wss in `Http`, and the
  `par` runtime's encrypted connections), and checked builds
  (`-fbounds-check=light` and `-fbounds-check`) all work there, as they do on
  android.
- **`par` runs on the Raspberry Pi 5's GPU**, the VideoCore VII (V3D 7.1)
  through Vulkan. The V3D has no 64-bit integers, so a kernel that computes
  only in 32 bits is emitted without them, and a block that needs them runs on
  the CPU with a message saying so. Whole workgroups run without the range
  check, which Mesa's compiler would otherwise run lane by lane.
- **`par auto` uses the whole chip.** It measures the CPU before it tries every
  device together, so the combined run starts with both devices' real speeds
  and splits the work between them. On a Pi 5, `mandel_deep` runs in 9.5 s on
  the four cores and the GPU together, against 14.0 s on the cores and 22.9 s
  on the GPU alone; gcc with OpenMP takes 31.9 s.
- **C programs build for arm64 Linux from a Mac** (`xcc -A arm64-linux prog.c`),
  with clang compiling the parts xcc does not and glibc's headers in a sysroot.
- The target table: every `-A` name is one row of a table both compilers share,
  and the target `#if`s are `OS_linux`, `OS_windows`, `OS_macos`, `OS_android`,
  `OS_ios`, `ARCH_arm64`, `ARCH_armv7`, `ARCH_x86_64` and `LIBC_glibc`. The old
  names (`ARCH_arm9`, `LINK_DYNAMIC` and the rest) are gone.

### Faster

- **`par` bodies run as NEON vectors on the CPU**, four vectors side by side so
  their chains overlap: on a Pi 5, an integer multiply chain runs in 28.5 ms
  from 110.9.
- **Constants fold in the IR, floats included**: `(float)W` and `1.5f /
  (float)W` become constants, in the type's own precision. The escape
  vectoriser then takes a `par` body it refused before: on a Pi 5,
  `mandel_deep`'s four-core time goes from 37.5 s to 14.0 s, the same as the C
  build's.
- **Vulkan kernels run in workgroups of 256** (from 64): on the V3D a kernel
  without a reduction ran 3.5 times faster.
- **A float matrix multiply vectorises where no matrix kernel replaces it**
  (arm64 Linux, android, an arm64 Mac without SME): on a Pi 5,
  `matrix_mul_f32` runs in 3.76 s from 15.3, where g++ takes 4.24 s.

### Fixed

- On arm64, a loop rotating three float variables (`t = a; a = b; b = c; c = t`)
  could give one of them the wrong value.
- On x86-64 and win64, comparing an 8- or 16-bit signed value with a negative
  constant could give the wrong answer.
- Benchmarks on arm64 Linux read a coarse clock with 4 ms steps; they read
  `CLOCK_MONOTONIC` now.

## Version 0.88 — CUDA on Linux, and stack instances by value

Everything since 0.87.3.

### New

- **`par` reaches an NVIDIA card on Linux through CUDA**, as on Windows. A
  dynamically linked program (the default on Linux) loads the driver's
  `libcuda.so.1`, so the driver is all it needs; `auto` measures CUDA and
  Vulkan where both work, `XC_PAR_GPU=cuda|vulkan` picks one, and
  `Par.ranOn` names `cuda:…`. On an RTX 5070, CUDA ran the GPU benchmarks 1.5
  to 4 times faster than Vulkan on the same card. A static (musl) program has
  no GPU, as before.
- **A stack instance returns and copies by value.** `V make() { V v; …;
  return v; }` returns the instance's bytes, as a struct does (it used to
  return the address of an instance in a frame already gone), and `V b = a`
  and `b = a` copy the bytes, through a virtual call too. A method that
  returns `self` still returns the reference.

### Faster

- **x86-64 fuses multiply-adds in `:goal(speed)` code**, `par` blocks and C
  built with `-ffp-contract=fast`, wherever the CPU has FMA (the AVX2 and
  AVX-512 code): C perlin noise on one Zen 5 thread runs in 73 ms, from 84.
  Plain code still never fuses on x86-64, so its answer does not depend on the
  CPU.
- **Vectorised loops fuse multiply-adds as scalar code does** (`fmla` on
  arm64, `vfmadd` in x86-64 speed code), so a loop gives the same answer
  whether or not it was vectorised.
- **Large arrays start on a cache line**: heap arrays of 1 KB or more, global
  arrays of 256 bytes or more, and large local arrays on x86-64. A vector loop
  over them no longer splits its loads across two lines, which made the same
  binary's `array_sum` run in 213 or 380 ms from one run to the next.
- Exact float strength reductions: `x / 256.0` is a multiply, and on x86-64
  `x * 2` is `x + x`, both bit-identical to the original.
- **`-fbounds-check=light` puts the checks in loops inline** at `-O2` and
  above: `array_map` ran 1.67 times faster checked, for checked binaries
  about 40% larger. `-fbounds-check` keeps them calls.

### Fixed

- Calling a function that returned a stack instance read a dead frame (above).

## Version 0.87.3 — steadier x86 float code, and which device ran a block

Everything since 0.87.2, from the main line.

### New

- **`Par.ranOn` says which hardware ran a block**: the devices its last run
  used, as `cpu`, `metal:…`, `cuda:…`, `vulkan:…` or `remote:…`, several when
  the run was split across devices. A C program asks with
  `xc_par_ran_on("file.c:line")`. Float results can differ from one device to
  another; integer results never do. See
  [Which hardware ran a block](/compiler/language/par/#which-hardware-ran-a-block).
- A loop `--par-auto` makes a block is named after its file and line
  (`prog.xc:12`), as unnamed blocks and C's loops already were, in
  `XC_PAR_REPORT` and for `Par.device`.
- `xcc` compiles IR text (`.ir` files).
- C: `-S` writes the assembly where asked, `-c` makes one object of a C file,
  and `-ffp-contract=fast|on|off` is handed to clang.

### Faster

- **x86-64 float code no longer waits on its integer-to-float conversions.**
  A conversion writes only part of its register and so waited on whatever had
  last written the rest; in the AVX2 code that was often a long chain of float
  maths. Perlin noise on one Zen 5 thread now runs a steady 91.6 ms where it
  swung between 93 and 122 ms from run to run.
- A retain and a release that cancel each other are dropped.

### Fixed

- `xcc` crashed reading a C file built with `-ffp-contract=fast` (clang's
  fast-math flags on calls, phis and compares).
- On arm64, C's float-to-integer casts are unchecked, as they are on x86-64.
- An Objective-C object built with clang's default selector stubs fails to link
  with an error that names them and the clang flag that avoids them, rather
  than suggesting a missing framework.
- x86-64 picks its AVX2 code only on a CPU that also has FMA (every AVX2 CPU
  does).

## Version 0.87.2 — a 64-bit conversion on arm64

One more fix on top of 0.87.1. Nothing else changed.

### Fixed

- On arm64, a 64-bit integer converted to `float` or `double` could keep only
  its low 32 bits when the value lived on the stack rather than in a register
  (a `u64` of 8779000000 came out 189065408), which register pressure such as
  a `par` block nearby could cause.

## Version 0.87.1 — two par fixes

Two fixes to how `par` runs a program across a GPU and the CPU, found by a
user on Windows with CUDA. Nothing else changed.

### Fixed

- A program could crash when a block that `auto` had run on a GPU was later
  run on the CPU's threads and wrote an array the GPU had used: the threads'
  first writes to that array were taken for an invalid access (an access
  violation on Windows, SIGSEGV on Linux, SIGBUS on macOS).
- On CUDA, a block that wrote a slice of a large array through a pointer into
  it (`stack + k * n`) did not mark the whole array as changed, so a later block
  reading the whole array could get the GPU's earlier copy of it.

## Version 0.87 — C at OpenMP speed

0.87 makes plain C, built with `xcc --par-auto`, run across a machine's cores
about as fast as the same C with OpenMP pragmas built by GCC or clang, and
faster on five of the seven C par benchmarks on x86-64. The single-thread code that each core
runs is tighter on x86-64, and `par` sends a GPU less.

### New

- **Methods return several values**, as functions do, through a protocol
  receiver too.
- **A struct local with no initialiser is zero-filled**, and a struct
  initialiser zero-fills the members it leaves out.
- **C programs cross-build** for x86-64 and win64 from another host.
- **`.obj` objects are link inputs on win64**, and an object-only link honours
  `-l`, `-framework` and an Objective-C object's `libobjc`.
- `Thread.setPriority` for the calling thread.
- `par` blocks may capture variables called `t`, `lo`, `hi`, `run` and
  `merge`, and a work item's own local array runs on Metal, CUDA, Vulkan and
  WebGPU. `par :grid` takes a captured offset.

### Faster

- **C loops that `--par-auto` makes parallel keep their vector code**: n-body
  on 32 threads went from 6.4 ms to 0.82 ms.
- **CPU threads**: each lane runs its own part of a block first, one piece a
  lane when every item costs the same.
- **x86-64 single-thread code**: AVX-512 code uses zmm16-31 and interleaves two
  lane groups (md5 1.7x faster on one thread); a scalar float loop's AVX2 copy
  uses the VEX three-operand forms; selects on a masked bit are one bit test,
  two selects on one condition share a branch, and a select's chosen value is
  computed after its branch; float conversions and constants are read in
  place; `mov` and `add` pairs become `lea`. A C float-to-integer cast is the
  conversion alone, as C leaves an out-of-range one undefined. C perlin on one
  thread: 107 ms to 84 ms.
- **`par` sends a GPU less**: an array the block overwrites whole is not
  uploaded (CUDA 7.2 ms to 3.6 ms on 16 MB), locally and through a worker
  daemon, and CUDA keeps a block's arrays resident while another block runs.
- A checked build whose checks all come out compiles as the unchecked one.
- A static initialiser that only sets its own flag is removed.
- The compiler builds from one object per source file.

### Changed

- **`--dump-layout` needs a layout** (`-m <layout>`, or `-A 6502` for the
  default one); it no longer falls back to the 6502 map silently.
- **The remote `par` protocol is version 7**: a program and an `xcd` daemon
  must both be 0.87.
- **TLS connections on every target are thread-safe**: the bundled Mbed TLS is
  built with threading (pthreads; Windows SRW locks on win64).
- On Linux, `xcc` raises its own stack limit for large inputs.

### Fixed

- In C, an `unsigned char` or `unsigned short` returned from a function or
  passed to one compiled by clang arrived sign-extended on arm64: 65535 read
  as -1.
- A cast to a typed collection pointer, `(Array<Point>*)0`, did not parse.
- A program's free function captured a library method's call to a method of
  the same name.
- A local inside `try`, `catch`, `switch`, `defer` or `for … in` shared a slot
  with another; a `throw` to a local `try` and nested `try`s are kept apart.
- A client of the second library in a chain did not share the first's
  standard-library state; one standard-library singleton per process across
  libraries.
- On win64, `Files.existsExact` compared the name as typed, not as the
  directory stores it.
- An arm64 vector value that is not a constant is spilled instead of stopping
  the build.

## Version 0.86 — safer programs, wider vectors

0.86 hardens what a program does when it goes wrong, and vectorises loops it
used to leave scalar. Stack canaries, reference counts that are atomic wherever
two threads could meet and allocations that cannot wrap are on in every build;
subscript checks are a build you ask for, now cheaper and on every desktop
target.

### New

- **Stack canaries** on arm64, x86-64 and win64: a function with a local array,
  an aggregate local or a taken address keeps a guard word next to them, and a
  write that runs past them stops the program with "stack smashing detected".
  A C program's `clang` half is built with its own stack protector where the
  link has one (macOS, and Linux against glibc).
- **`-fbounds-check` on x86-64 and win64**, and **`-fbounds-check=light`**
  everywhere: the same checks with a short report (the site, the index and the
  array's length) and no stack. A checked build drops the checks it can prove,
  so proved loops run as they do unchecked, vectorised. A raw pointer cast to a
  class is checked too: it must be null or a heap object of that class. See
  [Checked builds](/compiler/usage/cli/#checked-builds).
- **`make contrib`** builds the compiler from an installed release: the tree's
  compiler built by the installed `xcc`, by itself, and by itself again, with
  the last two compared byte for byte.

### Faster

- **Escape-time loops vectorise** across pixels (a Mandelbrot's inner
  iteration), on arm64 and on x86-64 with SSE2, AVX2 and AVX-512.
- **A loop around a counted inner loop vectorises** across its items, as an
  n-body step does, with uniform and per-lane loads.
- **Loops that start at a run-time value vectorise**; before, only a literal
  start did.
- AVX-512 code rotates lanes with `vprold`, selects bits with `vpternlogd`, and
  reads a big block's constants from a table.
- A vector value the registers cannot hold is recomputed or kept in its frame
  slot instead of stopping the build.
- `par` blocks: a global array of 64 KB or more is shared with the GPU as a
  heap array is (used in place on Metal and integrated Vulkan, kept resident on
  CUDA); on CUDA, results come back at the card's copy rate, and a card with
  one copy engine no longer tiles a block whose arrays fit.

### Changed

- **Reference counts are atomic** wherever objects can meet another thread: on
  arm64 with LSE always, and in a library or plugin built on its own.
- **Remote `par` discovery is opt-in**: a program browses the network for
  daemons only when `XC_PAR_POOL` names a pool (or `XC_PAR_REMOTE=mdns`), and
  the results of integer kernels a daemon returns are spot-checked on the local
  machine.
- **An allocation whose size wraps stops the program** instead of returning a
  block too small for its count.
- Text printed as a `printf` format is warned about (`-Wprintf-format`).

### Fixed

- arm64 objects built with `-c` lost their load-time constructors when linked,
  so a designable class built into an object never registered itself.
- An unrolled or inlined copy of a vector compare became an equality compare
  (AVX2 code that counted with `>` counted with `==`).
- A checked build's leaf methods on arm64 kept frames only the stack report
  needs; `-fbounds-check=light` has none.

## Version 0.85, re-issued — C programs

0.85 is re-issued with a C front end and the fixes made since its first
release. `xcc prog.c` builds a C program: `clang` turns it into LLVM IR, and
`xcc` compiles what it reads of that with its own optimiser, vectoriser and back
end. With `--par-auto` the program's loops become `par` blocks, on every core
and the GPU, with no change to the source. See
[C programs](/compiler/usage/c-programs/).

### New

- **C programs** on macOS, Linux and Windows, with the platform's own `clang`
  and headers (on Windows, LLVM for Windows with Microsoft's headers). A
  function `xcc` cannot read yet stays `clang`'s, and the two halves are linked;
  `XC_C_TRACE=1` names each such function and why.
- **Loops found in the IR**: for a C program `--par-auto` finds its loops in the
  optimiser's IR, since C has no xc source to scan; an xc program's are still
  found in its source unless `XC_PAR_PROPOSE=outline` asks for the IR path.
  Two-deep nests, sums, minima and maxima, maps over arrays of structs,
  loops over local arrays and loops calling a class with a static initialiser
  all qualify; pointers a block reads and writes are checked for overlap at the
  call.
- **Structs on the GPU**: an array of structs whose fields are all one number
  type, or all 4-byte numbers of different types (`struct { int id; float m; }`),
  reaches a GPU kernel; before, its loops stayed on the CPU.

### Faster

- x86-64 float code keeps its values in registers: selects, compares,
  constants and loop-carried values no longer pass through memory or the
  general registers.
- A float constant used inside a loop is made once, before it.
- x86-64 loops start on a 64-byte line, so their speed no longer depends on
  how much code precedes them.
- arm64 fuses a multiply into each add that uses it, and a value carried round a
  loop is updated in its own register.
- Reductions as long as MD5's vectorise, on arm64 as two interleaved copies.
- A simplify pass folds constants, drops identities and makes arithmetic trees
  shallow.

### Changed

- **A static method may name only static fields.** In a class with instance
  methods, a static method naming an instance field is now an error. It used to
  read and write a single hidden copy of the field that no instance ever saw. A
  class whose methods are all static keeps its fields as class state, as
  before. See [Classes](/compiler/language/classes/#static-methods).

### Fixed

- A vectorised loop with a constant `<=` bound lost its last iterations
  (in 0.85 as first released).
- On x86-64, a vector value hoisted out of a loop that calls a function could be
  overwritten by the call, in the AVX2 and AVX-512 copies (in 0.85 as first
  released).
- On some x86-64 processors (a Ryzen 9 5950X among them) every AVX2 build ran far
  slower than its SSE build: a legacy SSE instruction among AVX ones. AVX code
  now uses VEX forms throughout (in 0.85 as first released).
- On Windows, a function using xmm6-xmm15 did not save them, though Windows
  callers expect those registers preserved (in 0.85 as first released).
- On arm9, a float constant too small for a normal float became zero.
- A parameter is retained for an assignment only when it is a class pointer.
- `--par-auto`: the `par` runtime is imported for a program that needs it, and
  three bugs in how it wrapped loops are fixed.
- A remote `par` run sends its kernel source once; a program leaves its own
  machine's `xcd` out of its remote workers.
- arm64 functions start on a 64-byte line.

## Version 0.85 — loops parallelised for you, and GPUs on other machines

Two things `par` could not do before. `--par-auto` turns ordinary loops into
`par` blocks where their shape allows, so a program written without `par`
runs on every core and the GPU. And a block's tiles can run on GPUs in
other machines: `xcd`, the par daemon, serves a machine's cards over the
network, and `auto` measures them beside the local devices and keeps
whichever is fastest.

### New

- **`--par-auto`**: a `for` loop whose iterations are independent becomes a
  `par` block. Sums, counts, `min` and `max` become reductions; a perfect
  nest of two or three loops becomes one grid block; C-style loops,
  inclusive ranges and loops inside block literals qualify, and a loop the
  check rejects no longer hides the loops inside it. `:serial` keeps a loop
  as written, `#goal` and `-fgoal=` set the default goal, and
  `-Wpar-auto` names every loop it wrapped. Library code is never changed.
- **GPUs on other machines**: `xcd` serves a machine's GPUs to programs on
  others. Every connection is TLS, the daemon's certificate pinned on first
  sight; a daemon advertises itself on its subnet (`XC_PAR_REMOTE=mdns`, or
  found unasked), keeps every slice and kernel it is sent so a block run
  again sends hashes rather than bytes, declines work its device memory
  cannot hold, serves several programs (its GPUs one run at a time), and
  keeps its hours with `-nimby`. A worker that dies mid-run hands its tiles
  back and the run finishes elsewhere. `XC_PAR_REMOTE` names daemons,
  `XC_PAR_WORKERS=remote` uses only them.
- **`auto` measures the remote GPUs alone** as well as the local devices and
  every set of them, so a card across the network that is many times
  faster than the machine's own takes the block by itself.
- **`EventQueue`**: one wait for a socket to have something to read or
  another thread to call `wake()` (kqueue, epoll, `WSAPoll`). The daemon
  waits on it for a frame or a finished tile, and a program's tile loop for
  its remote GPUs.
- **Bundles and plugins**: `xcc --bundle` builds a signed bundle of a
  program's code, libraries and resources; `Plugin.load` opens one from a
  path or a URL, checks its signature, its publisher's key (pinned links,
  key rotation, domain vouching, a curated list) and its exported symbols.
  Protocols take static members; signing can run apart from the build, and
  the publisher key can live in the OS keychain. Plugins run on the web too.
- **Threads on wasm32**, over Web Workers: a thread can start threads, and
  as many run at once as the program needs.
- **`WebSocket`** clients and servers over `Socket` (with `wss`), `Sha1`,
  `Base64` and Ed25519.
- **par tools**: `XC_PAR_TRACE=<file>` records every tile-queue run and
  `tools/par-trace.html` draws it; `XC_PAR_PROBE=1` makes a block's first
  run a sweep that finds where each device starts to win; `xcmon` shows the
  daemons on the network; the `:constant` hint puts a read-only capture in
  Metal's constant address space.
- **Compiler**: the retain-cycle warning, the unguarded-callback warning in
  the shipped compiler, `nil` choosing a pointer overload, absolute
  `#import` paths, and a string literal initialising a byte array.

### Faster

- **`--par-auto`** on four plain-loop benchmarks: the Mandelbrot set goes
  from 444 ms as written to 778 µs on an M4 Max's GPU and 145 µs on an RTX
  5080 (`auto`), without a `par` in the source.
- **A remote GPU**: from a Linux machine whose only GPU is integrated, the hashcat
  MD5 workload runs in 3.3 ms on an RTX 5080 across the network against
  109 ms on its own devices, and `auto` picks the remote card (3.5 ms).
  A remote run's results come back the moment each tile finishes: the
  floor under a remote run went from 8 ms to about 1 ms.
- **GPU arrays stay on the card between runs**; a CUDA card pins a block's
  memory for as long as it exists, and every numeric array of 64 KB or
  more is a GPU array.
- **The CPU pool** runs a tile across every lane, and the CPU loop reads its
  captures once.
- **arm64**: integer matrix kernels on SME, with values packed to bytes or
  halves; 64-bit and mixed-sign integer matrix kernels.
- **`RunLoop` timers** fire within about a millisecond, where they could be
  17 ms late (24 on Windows).

### Fixed

- A remote GPU sat out a program's later runs once a heartbeat's reply
  arrived after its run had ended.
- Class names with an underscore split wrongly in vtables; a protocol slot
  took a method of the same name but other parameters; returning the result
  of a call through a callback variable leaked a reference.
- `try`/`catch` takes exactly the forms the language defines in every build
  of the compiler.

## Version 0.8 — one `par` block, every device at once

A `par` block no longer runs on a single device. It is cut into tiles handed to
every GPU the machine has, and to the CPU's cores, at the same time, each worker
taking more of the block as it proves faster. Two graphics cards share a block;
a block can even run on one NVIDIA card through CUDA beside another through
Vulkan, on a single machine. `auto` measures the choices for each block — the
CPU, one GPU, every GPU, or every device together — and keeps the fastest.

### New

- **`par` across several devices**: a block is split into tiles on one queue,
  handed out by earliest finish and folded back in order, so every GPU and the
  CPU work on it together. It gives the same answer on CUDA, Vulkan, Metal and
  the CPU, and across a mixed-vendor pair of cards.
- **`auto` chooses the device set per block**: it times the CPU, one GPU, every
  GPU and every device, learns which is fastest, and remembers it for the
  program (keyed by the machine's hardware). `XC_PAR=gpus` and `XC_PAR=all`,
  `par.<block> = gpus`/`all`, and `XC_PAR_WORKERS=cuda,vulkan,cpu` force a set.
- **A GPU reduce runs two items per thread** as `uint2` lanes on Metal, where
  the block's body is a straight-line integer fold over the item index (the
  shape the hashcat MD5 kernel has).
- **Windows C libraries in a DLL**: a DLL bundles a C library built by gcc
  (a glibc link takes libgcc), and HTTPS on Windows verifies against the
  system certificate store.
- **The benchmark visualiser for Windows**.

### Faster

- **`par` across several devices**: the tile queue spreads a block over every
  GPU and the CPU. On the Windows host (RTX 5080 + RTX 3090), `saxpy` splits
  across the two cards as the sum of their PCIe links — one GPU 16 ms, both
  7.8 — the GPU scaling at work; but `saxpy` is memory-bound, so the CPU's own
  DRAM still wins (3.2 ms) and `auto` keeps it on the CPU.
- **`auto` adds a device only where it helps**: the hashcat MD5 workload (64M
  candidates) is already 0.9 ms on one RTX 5080 — a few hundred times the CPU's
  0.3 s — and too small for a second card to help, so `auto` keeps it on the one
  card rather than paying the queue's per-tile cost twice. A second GPU wins on
  a block big enough to need its compute and not bound by the transfer.
- **Mixed graphics APIs**: a block can run one card through CUDA beside another
  through Vulkan (`saxpy` 9.6 ms across the 5080 on CUDA and the 3090 on Vulkan,
  against 7.8 for both through CUDA), so two cards from different vendors can
  share it.

## Version 0.75 — faster code on x86-64 and arm64, and GPU blocks that fold on the device

The x86-64 code generator closes most of its gap to clang and GCC: loops
whose test is a short-circuit chain rotate, unrolled bodies address memory
directly, a splat reads memory, and vectorised sums and matrix loops use the
full vector width. arm64 code is faster too, and a `par` block's reductions
are combined on the GPU on every API.

### New

- **`nil`**, the null pointer of every pointer type.
- **File-scope qualifiers**: a declaration at file scope takes `static` and
  the other storage-class qualifiers.
- **Examples**: Hello world and Hello UX built for six platforms from one
  Makefile, and the Mandelbrot web demo.
- **`par` on Windows**: `auto` measures CUDA and Vulkan and keeps the
  faster.
- **Libraries**: a library is imported once, and the standard library it
  uses is the client's (636, 637); an interface publishes a method's own
  slot when it is the higher (648); UXKit ships its GL declarations to
  clients (638).
- **Android and iOS**: an APK signing key can be generated on a Windows host
  (641); iOS simulator libraries, the Android runtime and APK library names
  resolve from the third-party tree.
- **wasm32**: the embedded loader follows `loader.js.in`, and the page
  environment and the program log reach the worker run loop.

### Faster

- **x86-64**: a loop whose test is a short-circuit chain (`while (j > 0 &&
  a[j-1] > v)`) is rotated like a one-test loop, so its step is one taken
  branch (`sort_small` 1.85 → 0.93 s). A constant index is a displacement,
  a load folds its address from anywhere in its block, and vector loads and
  stores fold theirs (`array_map` 0.43 → 0.33 s, `sieve` 1.11 → 0.98 s). A
  splat of a loaded value broadcasts from memory (`matrix_mul` 0.63 →
  0.12 s with the wider vectors below). The outer-loop vectoriser and the widening byte and short sums
  use the full vector width (`string_scan` 1.62 → 0.47 s). Over the
  nineteen benchmarks xc is 1.05× behind clang on x86-64, where 0.74 was
  1.20× behind, and 1.03× ahead of GCC.
- **arm64**: a float select reads its operands where they are (`perlin`
  −39%), a comparison read only by selects or branches fuses into them, and
  a short-circuit `&&` or `||` fuses into its branch (`mandelbrot` −5.5%).
- **`par`**: every GPU API (CUDA, Vulkan, Metal, WebGPU) folds a block's
  reductions on the device; the Vulkan host keeps its descriptor pool,
  command buffer and fence across runs; a CUDA kernel keeps read-only data
  on the device while it is unchanged, inlines its helpers and keeps its
  block object in registers; the CPU loops of a block vectorise, float
  reductions included (`nbody` from 1.9× behind OpenMP to 1.7× ahead).
- **Benchmarks**: every other compiler is now given the machine's full
  instruction set, and the C++ programs are measured through GCC as well as
  clang on x86-64, so the comparison is fair in both directions.

### Fixed

- A zero-initialised global takes no room in a Mach-O or PE file, and on
  x86-64 an object over 64 KiB is no longer allocated short, with `.data`
  counting only the bytes in the file (642).
- A signed remainder in a `par` block is computed as C defines it on
  Vulkan, whose NVIDIA driver computes `OpSRem` unsigned (649).
- A `-g` build releases the temporaries of a pinned declaration.

## Version 0.74 — debugging

`xcc -g` writes DWARF debug information into the executable, so lldb and gdb
can stop on a source line, step, show a backtrace with each frame's file and
line and arguments, and print a function's variables.

### New

- **`-g`** on `arm64` (macOS), `x86_64` (Linux, dynamic and `-static`) and
  `win64`: a line table for the program and the library files it imports, a
  function entry for every function and method (a breakpoint on a name stops
  at its first statement), call frames (a backtrace is right in every frame,
  leaf functions included), and the integer, floating-point, `bool` and
  pointer variables and parameters of each function, so `frame variable`,
  `print x` and `bt` showing `add(a=2, b=3)` work. `-g` keeps those variables in
  memory for the whole function, as C compilers do at `-O0`; without `-g` the
  output is unchanged. See [Debugging](/compiler/usage/debugging/).
- **Windows executables have a symbol table**, so a debugger or a crash report
  names their functions with or without `-g`.

## Version 0.73 — faster arm64, GPU blocks that remember, and libraries on Linux

arm64 code is faster again, reversing the drift since 0.65. A `par` block keeps
what `auto` learns about the CPU and the GPU, so a machine measures once. On
Vulkan and WebGPU, blocks may divide 64-bit integers, reduce 8- and 16-bit
values, and divide and take square roots exactly. A library built for Linux
links against the system's C library and names the libraries it needs, and on
Windows `#import` reads a MinGW-built DLL's own debug information.

### New

- **`par` remembers**: what `auto` measures is kept in the program's own
  settings store, as a size threshold for each block: a run outside the learned
  bounds is decided without measuring. The keys include a hash of the GPU and
  CPU, so a new GPU is measured afresh, and of the block's GPU version. The
  user's own settings (`par.<block> = cpu`, `gpu`, `auto` or a number of items
  from which the GPU is used) come before them. See
  [Parallel blocks](/compiler/language/par/#which-device).
- **`:goal(accuracy)` on Vulkan and WebGPU**: a block whose goal is accuracy
  divides and takes square roots of `float`s in integer arithmetic, correctly
  rounded, so its results are the CPU's; up to 0.72 it ran on the CPU.
- **More on WebGPU**: 64-bit integer division and remainder, and conversions
  between 64-bit integers and `float`. On Vulkan and WebGPU, reductions of 8-
  and 16-bit values and `bool`s. WebGPU keeps a block's buffers between runs.
- **Linux libraries**: `--emit-lib` on `-A x86_64` builds a library linked
  against glibc, as executables are: each `-l` library becomes one of its
  dependencies, and it exports only its own API. `-static` keeps the musl
  library.
- **`#import <clib>` on Windows**: a DLL built by a MinGW toolchain with `-g`
  is read for its functions, types and enum constants, as on Linux and macOS.
- **iOS and Android libraries**: the third-party tree is searched in the
  target's own directory (`ios`, `ios-sim`, `android`) before the
  architecture's; `#import <UIKit>` finds the iOS SDK without `SDKROOT`;
  `--with-lib` may be given more than once.

### Faster

- arm64: `matrix_mul` takes 225 ms instead of 389 (1.73× faster; clang's C++
  takes 224), `poly_dispatch` is 1.20× faster, `array_sum` 1.13× and
  `sort_small` 1.10×. A dense integer matrix multiply now loads four elements
  of a row at once and multiplies by lanes, and a 32-bit copy feeding a call or
  a loop is a 64-bit one, which costs nothing on Apple's cores.
- The benchmark suite runs 1.04× faster than 0.72 on arm64 and 1.08× faster on
  x86-64, where `arc_alloc` is 2.6× faster, `array_sum` 1.6× and `sieve` 1.25×
  (`matrix_mul` is 11% slower). xc's code is 1.45× faster than C++ on arm64 and
  1.60× faster on x86-64 (geometric mean); without `matrix_mul_f32`, 1.09× and
  1.38× faster. See [Performance](/compiler/performance/).

### Fixed

- On x86-64 and Windows, converting a `float` to `u64` in an unrolled loop
  could overwrite another value the loop was carrying, giving a wrong result at
  `-O2`.
- A WebGPU block with more than eight arrays returned zeros; it now runs where
  the device allows, and on the CPU where it does not.
- On Vulkan, an 8- or 16-bit or `bool` field of a block written by its body
  overwrote its neighbours' bytes.

## Version 0.72 — the GPU everywhere, and Foundation grows

`par` blocks now reach the GPU on every desktop and mobile target and in the
browser: Vulkan on Linux, Windows and Android, and WebGPU on the web, beside
0.7's Metal and CUDA. A block can cover a 2-D or 3-D grid. A `for` loop says
whether it wants speed or exactness. Linux programs link dynamically against
the system's C library by default, as C programs do, and `#import` of a C
library finds its debug information in a separate debug file. Foundation gains
twenty-one classes, many of them moved from UXKit.

### New

- **`par` on Vulkan and WebGPU**: on `x86_64` Linux, `win64` and `android`
  each block also gets a Vulkan version, and on `wasm32` a WebGPU one, run in
  the browser while the program waits (JSPI). On Windows, CUDA is tried first
  on an NVIDIA GPU and Vulkan on any other; `XC_PAR_GPU=vulkan|cuda` chooses.
  8- and 16-bit values and `bool`s are exact on every Vulkan and WebGPU device.
  See [Parallel blocks](/compiler/language/par/#running-on-the-gpu).
- **`par :grid(w, h[, d])`**: a block over the points of a grid, reading its
  point as `par.x`, `par.y` and `par.z`, on the CPU and every GPU.
- **`:goal` on a `for` loop**: `:goal(speed)` lets the compiler drop a loop's
  exactness checks (a matrix multiply then skips its NaN check); plain loops
  keep `:goal(accuracy)`, while a `par` block's loops follow its own goal.
- **Linux links dynamically**: `-A x86_64` executables link against glibc by
  default and can load any system library; `-static` gives the self-contained
  musl executable earlier releases made.
- **`#import <clib>`** reads a stripped library's types and functions from its
  separate debug file (by build ID or `.gnu_debuglink`, under `/usr/lib/debug`
  or `$XCC_DEBUG_DIR`), compressed DWARF included, and says so when a library
  has no debug information at all.
- **Foundation**: `Bag`, `Range`, `BinaryHeap`, `Cache`, `Null`, `JSON`,
  `Expression`, `NumberFormatter`, `NotificationCenter`, `UndoManager`,
  `Progress`, `StateMachine`, `SearchIndex`, `IndexSet`, `AttributedString`,
  `Regex`, `Predicate`, `Validator`, `SortDescriptor`, `Socket` and `CSV`; log
  levels, subsystems and monitors in `Log`; file URLs in `Url`; path
  components in `String`; more `CharacterSet`s; `Number.withBool`. See
  [Foundation](/compiler/api/foundation/).
- **UXKit**: `UXTextView`, an editable rich-text view: the platform's own
  editor on macOS, iOS, Android, Windows, GTK and the web, and drawn and edited
  by the view elsewhere. UXKit's copies of the classes Foundation now has are
  gone.

### Faster

- The SME matrix kernel works on a 2×2 block of tiles, and under
  `:goal(speed)` skips its NaN check: `matrix_mul_f32` takes 30 ms on an Apple
  M4 Max, 2.4× faster than in 0.71 and 327× faster than clang's C++.
- The benchmark suite runs 1.05× faster than 0.71 on arm64 and 1.01× faster on
  x86-64, where it is now measured as shipped, linked dynamically. xc's code
  is 1.37× faster than C++ on arm64 and 1.47× faster on x86-64 (geometric
  mean); without `matrix_mul_f32`, 1.03× and 1.27× faster.
- GPU kernels for Vulkan are structured loops and ifs, so a SIMD group's
  threads reconverge, and on a discrete GPU they work in its own memory: on an
  RTX 3090, Vulkan comes within 1.2–1.7× of CUDA (`mandelbrot` 2.2 ms against
  1.9). See [Performance](/compiler/performance/#the-gpu-and-the-network).

### Fixed

- A variable assigned in a `try` block kept its old value after a `catch`
  that returned.
- `#import` of a C library: 8-byte integers in its DWARF were read as 32-bit,
  and a program using one in another directory could not find it at run time.
- A 64-bit shift by a 32-bit count printed a CUDA kernel NVIDIA's driver
  refused, so the block ran on the CPU.

## Version 0.71 — AVX-512, and matrix multiplies on the matrix unit

A dense matrix multiply written as three loops now runs as a matrix kernel the
compiler generates itself: on Apple silicon with SME (M4 and later) on the
matrix unit, and on x86-64 with SSE2, AVX2 or AVX-512 — with the results of
the loops, bit for bit. x86-64 and Windows gain AVX-512, as a flag and as a
third level the program picks at load.

### New

- **AVX-512**: `-mavx512` (or `-msimd=avx512`) vectorises x86-64 and Windows
  code with 512-bit registers (F, DQ, BW and VL). Under `-msimd=auto`, the
  default, each vectorised function is also built for AVX-512 and the program
  picks it at load on a machine that has it; `XC_SIMD=avx512` forces it and
  `-mnative` selects it where the build machine supports it.
- **Matrix kernels**: at `-O2` and above, `C[i][j] = Σ A[i][k] · B[k][j]` over
  `float` or `double`, written as three loops, runs on the SME matrix unit on
  Apple silicon macOS and as a vector kernel on x86-64 Linux. The results are
  the loops' to the last bit, NaNs and signed zeros included; on a Mac without
  SME, or when the matrices overlap or hold a NaN, the loops run as written.
  `-fno-matmul` turns it off.
- A class that lists a protocol and leaves out one of its required methods is
  now refused, naming the class, the protocol and the method (it built, and
  crashed calling the missing method).

### Faster

- `matrix_mul_f32` (a 128×128 `float` multiply, 400 times): 3.5 ms on an Apple
  M4 Max against 391 ms for clang's C++, and 12.5 ms on an AMD Zen 5 processor
  with AVX-512 against 252 ms.
- The benchmark suite, now twenty programs with `matrix_mul_f32` (measured
  back to 0.62 for the history chart), runs 1.23× faster than 0.7 on arm64 and
  1.37× faster on x86-64, where AVX-512 also makes `array_map`, `call_depth`
  and `int_muldiv` twice as fast. xc's code is 1.30× faster than C++ on arm64
  and 1.47× faster on x86-64 (geometric mean); without `matrix_mul_f32`, 1.03×
  and 1.28× faster.
- Compiling long x86-64 functions: `vectorize_wide_tails` builds in 20 s
  instead of 45 (copy propagation and loop-invariant motion no longer scale
  with the square of a function's length).

## Version 0.7 — parallel blocks, on every CPU thread and on the GPU

A `par` block runs a loop's iterations at once: over every CPU thread, or on
the GPU — Metal on Apple silicon, and NVIDIA GPUs under Windows through the
driver alone, with no CUDA toolkit. The compiler holds every block to what a GPU
can run, on every target, so the same source runs anywhere; by default each
block measures the CPU and the GPU and keeps the faster. Foundation gains
`Operation` and `OperationQueue`. See [Parallel blocks](/compiler/language/par/)
and the new GPU section of [Performance](/compiler/performance/).

### New

- **`par` blocks**: `par name { for (T i in a..b) { … } }` runs independent
  iterations across every CPU thread; `:reduce(op var)` folds results, and an
  integer reduction matches a serial run exactly.
- **On the GPU**: Metal on Apple silicon (macOS), and NVIDIA on Windows, where
  the program hands the driver PTX and needs no toolkit. Global and captured
  arrays become GPU buffers; helper functions of plain values run there too.
- **The device is chosen per block** (`auto`, the default): the CPU is timed
  first, a block under 1 ms stays there, otherwise the GPU is timed too and the
  faster kept, each after a warm-up run. `XC_PAR=cpu|gpu|auto`,
  `Par.device(name, choice)` and `XC_PAR_REPORT=1` override and report it.
- `:goal(speed)` (the default) lets the GPU use its fast maths;
  `:goal(accuracy)` keeps precise `sin`, `exp` and friends.
- The `par-gpu` warning says why a block cannot run on the target's GPU, and
  what to change; a block whose items read each other's results is an error.
- **`Operation` and `OperationQueue`**: units of work with dependencies across
  queues, priorities, cancellation and completion blocks, run on worker
  threads, serially, or on the main run loop; on targets without threads a
  queue runs its operations when the program waits for them.
- `--manifest-attr name=value` sets an attribute on an APK's `<application>`.
- `sizeof` is the target's size type: `u64` on 64-bit targets, `u32` on 32-bit
  ones, `u16` on the 6502, so `sizeof` of a 1 MB buffer is 1048576.
- A loop variable can be captured by a block or a `par` block inside the loop.

### Faster

- A `par` block on the GPU: `mandelbrot` over 2048×2048 pixels takes 2.0 ms on
  Apple silicon's GPU against 99 ms on every CPU thread and 482 ms on one, and
  1.9 ms on an RTX 3090. A memory-bound block such as `saxpy` stays on the CPU,
  where `auto` finds it is faster.
- x86-64 and Windows: an unrolled AVX2 loop no longer chains its iterations
  through the integer splats, so `call_depth` runs 2.9× faster than in 0.66
  and the x86-64 benchmark suite 1.08× faster. xc's code is now 1.11× faster
  than C++ on x86-64 (geometric mean), and 1.04× faster on arm64.

### Wrong code fixed

- A static method called on a class that also has instances no longer runs
  the class's `init` on its static storage (it crashed Windows programs and
  broke `OperationQueue` on the 6502).
- x86-64 and Windows, at `-O3`: a checked downcast past an object's own class
  could return null after loop rotation.
- AVX2: an unrolled loop's integer splats no longer chain one iteration into
  the next.
- wasm32: an indirect call that returns a struct declares its return slot.
- arm9: a DWARF import takes the declaration that has the parameters.

### Errors that used to be silent

- A protocol cast the 6502 or m68k cannot check at run time is an error unless
  the class declares the protocol.
- `sizeof` a value too large for the target's size type is an error.

### Linking

- A program links with `-c` objects passed through `-Wl,` or `XTC_LDFLAGS`.
- Windows: a program calling POSIX names such as `close` or `chdir` loads,
  through the C runtime's own exports.

## Version 0.66 — AVX2 wherever it runs, and Linux GUI programs

x86-64 and Windows programs now use AVX2 on machines that have it and SSE2 on
machines that don't, from one binary, picked when the program starts: on a
Zen 5 machine an elementwise map and a sum take about half the time they did.
`-A x86_64 -dynamic` links against glibc, so a Linux program can load GTK 4,
libGL and other shared system libraries, still with xcc's own linker.

### New

- **Runtime SIMD dispatch** on `-A x86_64` and `-A win64`, the default
  (`-msimd=auto`): each function the vectoriser widens is built for SSE2 and
  for AVX2, and the program picks one per function at startup from what the
  CPU and the operating system support. `XC_SIMD=base` or `XC_SIMD=avx2`
  forces a level for one run; forcing one the machine lacks falls back, with a
  note on stderr. `-c` objects and libraries keep one version.
- `-mavx2` (or `-msimd=avx2`) builds AVX2 code only, `-msimd=base` SSE2 only,
  and `-mnative` the level of the machine running `xcc`.
- `-dynamic` on `-A x86_64`: a dynamically linked glibc executable that can
  load shared system libraries. `-l<name>` takes `lib<name>.so` from `-L` and
  the system library directories; a Mac can link for Linux with `-L` to copies
  of the libraries. A symbol that neither glibc nor an `-l` library defines is
  a link error.
- `libUXGtk.so`, UXKit's GTK 4 back end as a shared library, is a separate
  download for Linux GUI programs linked with `-dynamic`.
- A library's structs, enums and typedefs import into its clients.
- `defer` takes a block.
- `Bundle.main()` finds the program's executable through `PATH` when it was
  started by name.

### Faster

- AVX2 code (dispatched, or with `-mavx2`): 256-bit vector loops, with
  `vzeroupper` around calls. On a Zen 5 machine `array_map` runs 2.0× and
  `array_sum` 1.9× faster than with SSE2.
- The compiler holds less memory while it builds a large program.

### Wrong code fixed

- arm64, in a program that starts a thread: a `dealloc` that called a method on
  `self` could run again from inside itself until the stack overflowed.
- An array ivar of class pointers, and an object local whose address is taken,
  now own what they hold.
- x86-64 and Windows: `exp` and `pow` are accurate to the last bit.
- A single-precision denormal constant keeps its value.
- `printf` of a typed collection's element prints its value.
- Windows: a frame larger than a page is probed one page at a time; a `float`
  passed through `...` reaches the callee; a weak reference is unlinked only
  through a valid back-pointer.
- wasm32: objects use the 40-byte header and 32-bit reference count the other
  targets use.
- `Files` reads `/proc` and `/sys` files, which report no size.

### Errors that used to be silent

- macOS: calling a C function that no linked library exports is a link error.
- A static `-A x86_64` link refuses an `-l` it cannot use (only a shared
  library, or nothing) instead of dropping it.
- A typed collection of primitives without `Number` is an error, and so is a
  checked cast from a raw pointer.
- A construct the lowering cannot handle is named, not numbered.

### Install

- `make install PREFIX=<dir>` keeps the third-party tree beside the prefix
  instead of writing `/opt/xcc/3p`.

## Version 0.65 — faster loops, native settings and system frameworks

The optimiser and the arm64 back end close the distance to clang: across the
benchmark suite arm64 code is now 1.03× faster than clang's C++ (geometric
mean), from 1.24× slower, and 1.38× faster than 0.64; matrix multiply is 4.7×
faster. x86-64 code is 1.08× slower than C++, from 1.13× slower. See
[Performance](/compiler/performance/).
`Settings.standard()` keeps its values in the platform's own settings store, and
`#import <Framework>` links a macOS or iOS system framework.

### New

- `Settings.standard(name)` uses the platform's own store: the user's
  preferences on macOS and iOS, the registry on Windows, `localStorage` in a
  browser, and a text file under `$XDG_CONFIG_HOME` (or `~/.config`) elsewhere.
  The API is unchanged. A 0.64 settings file is read the first time and the next
  `save` writes the new location.
- `#import <Framework>` links a macOS or iOS system framework, as `-framework`
  does.
- The wasm32 loader passes the mouse wheel and the right button to the program.

### Faster

- A loop around a reduction loop is vectorised across the outer loop: four
  neighbouring outer iterations are four lanes, which is the shape of a matrix
  multiply.
- Pointers step through strided and offset array walks (`a[i*n + k]`) instead
  of recomputing the index.
- An integer reduction in an unrolled loop keeps one operation per iteration on
  the carried value; the rest run in parallel.
- More loops are rotated so the test sits at the bottom, and a value computed
  in a loop's condition is not computed again in its body.
- arm64: a leaf function that never touches its frame has none; parameters and
  call results stay in the registers they arrive in; `madd`, `msub` and `mla`
  replace multiply-then-add; local arrays and functions start on 16-byte
  boundaries.
- x86-64: local arrays start on 16-byte boundaries.

### Wrong code fixed

- arm64: a value live across a call could share an argument register with a
  loop-carried value at -O2 and above.

## Version 0.64 — C's printf, an HTTP client and a run loop

`printf` and the other format functions now follow C, keeping `%@` for objects.
The library gains settings files, bundles, an HTTP client, file operations on a
background thread and a run loop to deliver their results. The x86-64 back end
is faster, and a number of wrong-code bugs are fixed.

### Changed

- `Stdio.printf`, `String.withFormat`, `String.appendFormat` and `Log.error`,
  `Log.warning` and `Log.info` take C's conversions, flags, field widths,
  precisions and `*`, with C's output: `%x` has no leading zeros, `%f` and `%lf`
  both print six places, `%e` and `%g` are C's, and the floating conversions
  round exactly as C does. `%@` still prints an object's `description()`, and
  now an enum's name too.
- The arguments follow C: an integer narrower than `int` is passed as an `int`
  and a `float` as a `double`. `int` is 32 bits, 16 on xt6502; `long` is 64 bits
  on the 64-bit targets.
- With a literal format the compiler sizes each integer conversion to the
  argument actually passed, so `%d` prints an `i64` whole; the check now reports
  only an argument of the wrong kind or a wrong count. A variadic function that
  passes its format and `...` on to one of these is treated the same way at its
  own call sites.

### New

- `Settings` (a key/value file) and `Bundle` (a program's resources).
- `Http`: an HTTP/1.1 client, with TLS where the platform provides it, and the
  native transport for `url.fetch`.
- `AsyncFiles`: the `Files` operations on a background thread, and `RunLoop`,
  which the completions can be delivered to.
- Third-party libraries resolve and load with the compiler.
- A float literal may have an exponent without a point (`1e30`), and the
  `f`/`F` suffix marks a single-precision literal.
- `PLATFORM_android` is defined for `-A android`.
- New warnings: a non-void function that can reach its closing brace, and a
  local that hides a field.

### Faster

- x86-64: values are loaded straight into their home registers, registers are
  ranked by loop-weighted use and shared along live segments, a float phi copy
  is one `movaps`, and loops rotate so the test sits at the bottom.
  Across the benchmark suite x86-64 code is now 1.14× faster than clang's
  (geometric mean), from 1.03× slower; see [Performance](/compiler/performance/).

### Wrong code fixed

- A `%@` argument to `String.withFormat` or `appendFormat` was released once
  too often, so a local object could be freed while still in use.
- A method called through the vtable with variadic arguments got its tail on
  arm64.
- A scalar argument converts to a `float` parameter; a local that shadows a
  field writes the local; `sizeof(x)` on a variable measures the variable; a
  string literal in a global aggregate initialiser is emitted; an implicit-self
  call boxes its arguments; an array bound folds in a struct field and a prefix
  type.
- A `double` literal below the smallest normal value is kept rather than
  flushed to zero.

## Version 0.63 — archiving, class names and Windows DLLs

This release adds keyed archiving to the language, gives every object a runtime
class name, and lets win64 build a DLL in-house. It also fixes wrong code across
the back ends, and arm9 gains load-time constructors and can build a program
from objects.

### New

- `Codable` and `Coder`: keyed archiving. A class that adopts `Codable` gains
  `encodeWith(coder)` and `initWith(coder)`; a `Coder` writes a keyed archive as
  JSON, optionally gzipped. `Object` adopts `Codable`.
- `Object.className()` returns an object's runtime class name, and
  `Object.newInstanceOfClass()` makes another instance of it. Class and block
  names are carried into the image.
- Windows: `xcc -A win64 --emit-lib` builds a DLL in-house, with an entry point,
  imports and an export table. A DLL's interface is read back, and a module
  dispatches protocols through the itable under the Microsoft ABI.
- arm9: a load-time constructor in an object runs, and both compilers' `-c`
  objects and IR are the same, so a program can be built from objects and linked
  in-house.
- `xcc-sim-6502` and `xcc-sim-68k` report their own name and the version they
  were built from.

### Wrong code fixed

- Floating point: a comparison follows IEEE where either operand is a NaN; a
  negated float flips its sign bit instead of subtracting from zero; a negated
  integer literal wider than its type is built at the wider type; and an integer
  initialiser for a float global is folded into the image rather than built at
  run time.
- Conversions between floating point and unsigned or 64-bit integers are
  complete on x86-64, win64, m68k and arm9. On xt6502 a 64-bit integer converts
  straight to `float` and rounds once.
- x86-64 and win64 no longer rename a function that is named after a register,
  which broke a call to one.
- A 64-bit select copies both words on m68k and arm9, and a 64-bit phi stays out
  of a register home on those targets.
- wasm32: a local the optimiser pinned and then removed is given no slot.
- x86-64: a weak undefined symbol in a dynamic link keeps its value 0.
- arm32: both assemblers write one literal-pool word per distinct expression, as
  `as` does, so the linked images agree.
- xt6502: `:main` and `:banked` place free functions and methods; every new
  block is sized to its contents with its header in a trailer; and a variadic
  reentrance error no longer names the 6502 packing-buffer address.
- arm9 and android place the extra arguments of a variadic call where the callee
  reads them. On android a library can also be `#import`ed.
- `-flto` keeps an imported vtable and each object's string literals.
- The shipped compiler refuses a class whose parent is not a class, an
  unreachable function end is `Unreachable`, an open slice start is a zero of the
  count's width, and preprocessor diagnostics carry their location.
- The reference compiler catches up on several points of its own: a `float`
  result returned through an indirect call comes from `s0`/`d0`; an autoboxed
  argument is not a raw pointer for a class parameter; an array ivar of an
  inline class-array element is at its address; an enum ivar counts as an
  integer ivar; a library interface does not re-export a protocol it imported;
  an x86-64 dynamic link exports what the shipped linker exports; and `-S` on
  arm9 writes the assembly a link would assemble.

## Version 0.62 — wrong code fixed, shared libraries that work together

Most of this release fixes wrong code and makes xc libraries work with each
other: a library can now import another library and be used from a program on
arm64, x86_64 and wasm32. Several mistakes that used to compile are now
errors. Libraries built by an earlier release must be rebuilt, and on x86_64
programs that use them must be rebuilt too.

### New errors

- Every call checks its argument count: static, instance, inherited,
  category, protocol and free-function calls, library imports, and calls
  through function pointers, callbacks and blocks. A variadic call must pass
  at least the fixed arguments.
- A call argument whose class is unrelated to the parameter's (neither a
  subclass nor an ancestor) is refused, for methods and functions alike.
  Passing an ancestor, such as the `Object*` a collection returns, where a
  subclass is declared is still accepted. A class reference still does not
  convert to a raw `pointer` implicitly; cast it.
- `delete` on a class instance is refused. ARC owns the object; freeing it by
  hand freed it twice. `delete` on a struct or primitive array is unchanged.
- On xt6502, a call to a function that is declared but never defined is an
  error naming the function and the call's position. It used to become a jump
  to address 0.
- m68k refuses inline assembly it cannot compile. It used to drop the block.
- Errors in a call now point at the name being called, not at the closing `)`.

### Wrong code fixed

- A virtual call to an overloaded method could run another overload's body.
  Each overload now dispatches through its own slot.
- An overload that differs only by return type, passed directly as an
  argument (`Math.ln(Math.E())`), takes the parameter's type.
- A call through a callback or function pointer now converts each argument to
  the parameter's type, as a direct call does. On xt6502 the callee read
  garbage; on arm64 a negative narrow integer passed to a 64-bit parameter
  arrived as a large positive number.
- A condition is tested on its whole value on every target. arm64, x86_64 and
  win64 tested only the low 32 bits of a 64-bit value or pointer, arm9 and m68k
  one half of a 64-bit value, and xt6502 the low byte of a pointer. The right
  side of `&&` and `||` was reduced to its low byte. A floating-point
  condition was tested by its bits, so `-0.0` counted as true.
- `!p` on a pointer tests the whole pointer. On arm64 a pointer on a 64 KB
  boundary read as null.
- An integer converted to a pointer keeps the full pointer width. arm64 kept
  only 16 bits, so an address round-tripped through an integer crashed.
- On arm64 and x86_64 at `-O2` and above, the first call to a static method of
  a class from a library could crash.
- xt6502 at `-O3` could lose a struct parameter across a call when only the
  addresses of its fields were still in use.
- On arm9, m68k, wasm32 and xt6502 the 16-bit retain count now stops at
  `$FFFF` in both directions. It used to wrap, freeing an object that was
  still in use. An object that reaches the limit is never freed.
- Freeing `new C[0]` ran one element's `dealloc`, and an empty array created
  at run time reported a `.length` of 1.
- xt6502 converts between floating point and 64-bit integers correctly.
- m68k converts a floating-point value to a narrow integer correctly: out of
  range gives 0, and values from 2^31 to 2^32 reach `u32`. A pointer converted
  to a 64-bit integer fills both halves.
- On arm64, a call to a cloaked or banked variadic function put its extra
  arguments in the wrong place.
- A struct passed to a variadic function had all its fields written to its
  first byte.
- A static method could fill a protocol's method slot, so a call through the
  protocol passed the object as an extra first argument.
- On arm9, inside a class or block body, a bare `printf` called the C library
  instead of the `Stdio.printf` that `use Stdio;` brings in.
- A `weak` field of protocol type was not cleared when its object was freed.
- A bound-method field was aligned to 8 bytes on 32-bit targets.
- win64 code is optimised as fully as x86_64 code.

### Library and runtime

- xt6502: `Math.ln`, `Math.exp` and `Math.pow` give correct results for
  `double` and `float`. `Math.rand()` returns a value in [0.5, 1.0) instead of
  0. `Time.secondsSince` no longer always returns 0, and `Time.delaySeconds`
  reads its argument correctly.
- Soft-float m68k has `Math.sqrt`, the trigonometric functions, `ln`, `exp`
  and `pow`. They used to fail at assembly.

### Libraries that import libraries

- A library can subclass a class from another library. Its new methods took
  slots the parent library already used.
- Calls through `Hashable`, `Comparable`, `Object*` and `String*` across a
  library boundary use each class's protocol table, which every module numbers
  the same way. They used each module's own slot numbers and gave wrong
  answers or crashed. This makes protocol calls in a multi-module program a
  short table walk, and a program that uses an xc library now carries every
  built-in method.
- arm64: a library records the libraries it imports and binds its imports to
  them, so a program that names only the dependent library runs.
- x86_64: programs that use xc libraries link, including a client class that
  subclasses a library class, and a library that takes the address of another
  library's function. A library records the libraries it imports, and its
  load-time constructors run, in dependency order, before the program's own.
- wasm32: a library's vtable entries that name another library's methods are
  filled in. The loader loads every library a program needs, including those
  imported only by other libraries, in dependency order, and reports a missing
  library or a cycle. A library's `.json` sidecar lists the libraries it
  imports.
- Library builds are byte-identical between runs and machines, with the
  interface written in one canonical form.

### xt6502 options

- `-Q rts|loop` chooses what happens when `main` returns: return to DOS with
  `main`'s value (the default) or spin. Programs used to stop at a `BRK`.
  `xcc-sim-6502` still exits with `main`'s value.
- `--xtc-stack` moves return addresses and saved registers onto the software
  stack, and the `:xtcStack` and `:hwStack` annotations choose per function.
  The software stack is smaller than the hardware stack, so recursion runs out
  sooner, and there is no overflow check.
- `-Fmb <n>` keeps functions shorter than `n` instructions in main RAM.
- `-dp` prints each function's placement and `-du` each region's and bank's
  usage.

## Version 0.61 — optimiser work, measured, and wrong code fixed

Most of this release is optimiser and back-end work, measured against clang on
a new benchmark suite. It also fixes wrong-code bugs found by building real
programs, and refuses several mistakes that used to compile without a word.

### Licence

- The compiler and its tools are GPLv3. The archives carry the text as `COPYING`.
- The standard library and runtime (`lib/xc/` in an install) are GPLv3 with the
  GCC Runtime Library Exception (`lib/xc/COPYING.RUNTIME`). They are compiled
  into every program xcc builds, and the exception means those programs carry
  no obligation. Closed and commercial programs are fine.

### New errors

- A pointer to a scalar of a different width is refused as an argument.
  Passing `&narrow` (an `i32`) where `i64*` is declared used to write eight
  bytes into four; the reverse left the high half unset. Differences of sign
  only, `void*`, function pointers, and struct and class pointers are not
  affected. A cast still overrides the check.
- Two file-scope declarations of one name at different types, such as
  `u32 gX;` in one file and `u32 gX[64];` in another, are an error naming both
  types. They used to share one object. Identical redeclarations still merge.
- `new C(args)` checks its arguments against the class's `init` methods,
  including inherited ones. A subclass with no `init` of its own used to run
  no initialiser, so every field read back zero. Arguments that match no `init`
  are an error. `new C()` with no arguments is still the allocate-and-zero form.
- `xcc` refuses more than one source file. It used to compile only the last
  one and write a binary with no `main`, which failed at load time with
  `Symbol not found: _main`. Objects and archives can still be listed beside
  the source file.

### Wrong code fixed

- `.length` on an array of more than 65535 elements returned the count
  modulo 65536 (120000 read as 54464). `for (v in arr)` used the same value, so
  long arrays were iterated short. The count is 32 bits on arm64, x86-64, win64,
  arm9 and wasm32.
- A bodyless `extern` global, such as a framework constant or a global defined
  in a library, read a zeroed copy of its own instead of the real object, so a
  framework constant came back null. It is now a reference to the definition.
- `new i64[N]` and `new u64[N]` called the allocator with a missing argument
  and could abort with a nonsense size.
- arm64: a function containing a floating-point conditional, such as
  `if (c) x = -x;`, could corrupt a `double` its caller held in a register.
- x86-64 Linux: storing a callback into a slot holding stale data, such as a
  reused union member, could crash. arm64 already had this fix.
- `Pool.forRangeWithThreads` skipped any chunk whose thread failed to start
  and returned as if it had run. Those chunks now run on the calling thread.
- `printf` field widths now apply to `%ld`, `%lu` and `%c` on x86-64, win64,
  arm9, Atari ST and wasm32, as they already did on arm64.

### Checked builds

- `-fbounds-check` checks fixed-size arrays (locals, globals, and arrays sized
  by their initialiser) against their declared length. Before, only heap
  allocations were checked and other subscripts passed unchecked.
- A failed check reports the source position. Most sites used to print
  `?:0:0`.
- `-fbounds-check` on a target other than arm64 is an error. `xcc` used to accept
  it and then fail at link on x86-64 and win64, or build a wasm32 module that
  checked nothing.

### Performance

The repository has a benchmark suite in `benchmark/`: nineteen programs, each
written in xc and in Objective-C with ARC, both built at `-O3`, with a
checksum that must agree. The figures come from the compiler that ships.
Against clang the geometric mean is 0.92x on arm64 and 1.04x on x86-64, where
lower is faster. The [Performance](/compiler/performance/) page has the
per-program table and the caveats.

Optimiser:

- More loops vectorise: counting matches over bytes, loops that carry two
  accumulators, division by a constant, and reductions over the loop counter
  with no array.
- Small structs passed or copied by value are split into fields and kept in
  registers.
- Functions whose locals have their address taken can be inlined. On arm64,
  x86-64 and win64 so can functions taking a struct by value.
- A value stored to a field and read back in the same block is reused.
- An `if`/`else` choosing between two values becomes a branch-free select, and
  a short-circuit `&&` no longer builds a boolean in memory.
- Full unrolling is capped by the size of the result, so large unrolled loops
  no longer spill.
- On arm64, loop blocks are laid out so the hot path falls through.

arm64:

- Functions with large stack arrays get full register allocation and
  single-instruction frame access. Past 16 KB of frame, each access cost three
  instructions, and past 32 KB nothing was kept in a register.
- Functions with several loops reuse registers again. A live-range error made
  every value overlap every other.
- Floating-point code uses d16-d31 in functions that do not vectorise, and
  values between calls use x0-x7.
- More constants are encoded in the instruction: shifted 12-bit immediates
  such as `#4096`, logical immediates, shift counts and shifted-register
  operands.

x86-64:

- Floats are kept in registers instead of stack slots.
- The register allocator gains six caller-saved registers on Linux and four
  on win64.
- A block that ends by jumping to the next block falls through.
- Loop heads are aligned to 32 bytes, and ELF `.text` is aligned to 64 bytes
  so that alignment holds.
- A conditional select reuses the flags from its compare, and vector
  operations no longer copy a source register that dies at the instruction.
- Division by a constant vectorises, and constant array indices fold into the
  address.

Runtime:

- Small objects are cheaper to allocate. The macOS and x86-64 Linux runtimes
  no longer round every allocation up to 256 bytes, and x86-64 Linux keeps up
  to 64 freed blocks per 16-byte size class, up to 1 KB, for reuse. The
  allocation benchmark is now faster than clang on both hosts. win64 and arm9
  are unchanged.

wasm32:

- Three optimisations are on: unrolling loops with a run-time trip count,
  inlining functions that take a struct by value, and hoisting global
  addresses. Over eight benchmarks under Node, code is 31.5% faster on the
  geometric mean for modules 1.9% larger.
- The loader provides `clock_gettime`, so programs that time themselves run.

### Assemblers

- x86-64: SSE shifts by an immediate (`psrlw`, `psrld`, `psrlq`, `psllq`) were
  encoded as the register form and produced invalid code. `psrad`, `pslld`,
  `psrlq` and `psllq` by immediate, and `pcmpeqb`, `pcmpeqw`, `pcmpgtb` and
  `pcmpgtw`, were missing.
- arm64: `umull2` and `ushr` are supported.
- arm9: `//` comments are accepted as well as `@`, and neither is treated as a
  comment inside a quoted string.

### Install contents

- The install and every archive hold `xcc`, `xcc-sign`, `xcc-as` and the two
  simulators, `xcc-sim-6502` and `xcc-sim-68k`, plus the support tree in
  `lib/xc`. `xcc` runs every stage itself, from parsing to linking, so there are
  no separate stage programs in `bin/`.

### Options

`xcc` in 0.6 answered "unrecognised option" to many options this site
documented. They all work now, and `xcc -h` lists every option in sections.

- Output and inspection: `--output`, `-a`/`--assemble-only`, `-E`/`--preprocessed
  <path>`, `--emit-ir`, `--emit-ir-opt`, `-fdce-trace`.
- Paths and definitions: joined `-DNAME[=VALUE]`, `--include`, `--library-path`,
  `--xcc-home`, and the `XCC_HOME`, `XTC_HOME` and `XTC_LDFLAGS` environment
  variables. `~/xcc` and `~/xtc` are searched for the support tree.
- Targets: `--arch`, the spellings `x86-64`, `amd64`, `windows`, `wasm`, `armv7`
  and `cortex-a9`, and `-A 68000` / `-A 68030` with `-mhard-float` (68881) and
  `-fpic` (the GOT/`a5` model) on m68k.
- 6502 layouts: `-m` takes the built-in layouts the back end supports and a
  `.lnk` file by path, and names what is missing in a layout it cannot build
  (`xt-heap` and `xt-test-fallover` need split banking, which the back end does
  not have). `-ll`/`--list-layouts` and `-dl`/`--dump-layout` print layouts.
- Optimisation: bare `-O`, `-Fli`/`--fn-leaf-inline`.
- Code generation: `-fthread-safe-arc`, `-fno-thread-safe-arc`, and
  `-fmalloc=mimalloc` on x86_64, which the in-house link now honours.
- Linking: `-Wl,`/`-Xlinker` take linker flags as well as files (`-rpath`
  becomes a run-path entry; other flags are reported and skipped),
  `--no-self-host` links arm64, android and arm9 executables with the platform
  toolchain, and `--emit-lib` builds android and iOS libraries.
- Android packaging: `--needed`, `--with-lib`, `--lib-name`, `--with-dex`.
- Accepted with a warning that they have no effect: `-Q`, `--xtc-stack`, `-Fmb`,
  `-dp`, `-du`, `-falloc=bump`, `-g` and the retired `-farc`.

`xcc-sign` exports a signing identity from the macOS keychain
(`--export-identity`) and creates one through App Store Connect
(`--fetch-identity`, with `--list-certs` and `--revoke-cert`), with no other
tool. `xcc-as` takes the full assembler command line: banked and split-bank
output, PRG, listings, `-D`, `-I` and multiple inputs.

### Tools and documentation

- An `xcc` run from outside an install looked for `/opt/xcc/0.6` as its fallback
  library root, so a newer compiler could build against 0.6's libraries. The
  fallback now follows the compiler's own version.
- `XTIR_OPT_STOP_AFTER=<pass>` works with an installed `xcc`. It used to be
  ignored. An unknown pass name is refused with the list of valid names, and
  an empty value counts as unset.
- The language reference has a Grammar page, and `docs/xtc.bnf` holds the same
  grammar.

## Version 0.6 — the compiler is written in xc

The `xcc` in this release is the compiler written in xc, compiled by itself. 0.5 was
the internal line that led to this release and was never published, so its changes are
all listed here.

### `xcc` is written in xc

- `xcc` is the compiler written in xc, compiled by itself. The whole toolchain
  rebuilds itself to a fixed point.
- It ships for all three hosts: macOS on Apple silicon, Linux x86-64 and Windows x64.
  Each is a single self-contained binary. With no `-A`, it builds for the host it
  runs on.
- `xcc-sign` is written in xc too.
- `xcc` rejects an option it does not implement with an error rather than ignoring it.
- The install goes to `/opt/xcc/0.6` and leaves an installed 0.4 alone. `xcc -v`
  reports `xcc 0.6 (xc, self-hosted)`.

### `callback`

A bound method now has a named type, spelled like `block`, with the signature inline:

```c
callback onChange void(i32 value) = &controller.valueChanged;
if (onChange) { onChange(3); }
onChange = (callback void(i32))0;
```

It works for locals, fields, parameters, globals and return types, and the standard
library uses it. A stored callback always auto-zeroes when its receiver dies, so writing
`weak:` on one is an error.

- A callback can be called from any expression: an array element, a struct field,
  another object's field, or the result of a call.
- Arrays of callbacks, and global arrays of pointers, take initialisers such as
  `{ &dbl, &sq }`.
- `(pointer)cb` gives the function's code address, and `(callback i32(i32))p` makes a
  callable callback from a C function pointer.
- A C function can no longer declare a `callback` parameter. C expects a one-word
  function pointer, and the two-word callback shifted every argument after it. Declare
  the parameter as `pointer` and pass `(pointer)&fn`.
- Assigning `&obj.method` to a `block` is refused. Before, it compiled and the call did
  nothing.

### Checked builds and analysis

- `-fbounds-check` checks every subscript against the array's declared length or the
  allocation's own count. A failing check prints the index, the real bound and a
  symbolised stack, then aborts. It is implemented for arm64.
- `-Wanalyze` turns on static checks for unreachable code, dead stores, conditions that
  are always true or false, and unused locals. It is off by default.
- The "`new` in a loop will leak" warning is removed. Under ARC none of the cases it
  reported leaked.

### Language

- `q - p` on two pointers gives the distance in elements, as in C, as a signed integer
  of the target's pointer width. It used to be rejected.
- Dereferencing a value that is not a pointer is an error. Before, it compiled and read
  from whatever address the value held. To write to an absolute address, cast first:
  `*(main:u8*)addr = v`.
- The `: unroll` loop annotation now makes the optimiser unroll that loop beyond its
  usual limits. It used to be accepted and ignored.
- A type that is never defined but used only through a pointer (`Handle*` as a field,
  parameter, return type or cast) is an opaque handle, as in C.
- `struct Foo;` declares a struct that is defined later.

### Library and runtime

- `Data.withCapacity(n)` reserves space, as `Array`, `Set` and `Map` do. It used to
  return `n` zero bytes already counted as content. `Data.withLength(n)` is the sized
  buffer.
- `cString()` on an empty `String` returns an empty string instead of null.
- `printf` honours flags and field widths (`%5d`, `%-10s`). An unrecognised
  specification used to shift every argument after it. The 6502 copies accept widths
  but do not pad.
- On 64-bit hosts the reference count is 32 bits, so an object can be retained more than
  65,535 times without being freed while still in use.
- File and process functions (`Files`, `Process`) work on x86-64 Linux, Windows, wasm32
  under Node, and m68k.
- Load-time constructors run on Android, x86-64 Linux and Windows.
- xt6502: `Math.TWO_PI()` for `float` returns 2π instead of 2/π, and `Math` seeds its
  random generator instead of writing to address `$0000`.

### Targets

- **arm64:** variadic functions use the native AAPCS convention, so a variadic xc
  function can be called through a prototype from another unit or from C. Structs and
  callbacks passed by value that do not fit in registers go on the stack as AAPCS
  requires.
- **Separate compilation:** uninitialised file-scope globals and `extern` globals are
  common symbols on arm64 and x86-64, so every unit shares one copy and the largest
  definition wins. Initialised globals are exported on x86-64.
- **x86-64 linking:** the static link drops unreachable functions and duplicate data from
  separately compiled objects, and uninitialised globals take no space in the file. A
  program built from separate objects is now about the size of the same program built as
  one unit.
- **iOS:** `xcc --sign <identity.pem>` (with `--sign-entitlements <plist>`) signs the
  output as part of the build. `xcc-sign --seal-resources` writes an app bundle's
  resource seal, and `--info-plist`, `--code-resources` and entitlements are bound into
  the signature, so a bundle signed without Apple's `codesign` installs on a device.
  `Url.fetch` and `Log` work on iOS.

### Bug fixes

- A chain of constants such as `192 * 128 * 16` folds at full precision. It wrapped at
  16 bits, silently giving 0.
- Integer literal division such as `840 / 56` gives 15. The dividend was truncated to
  8 bits.
- `while (n-- > 0)` terminates.
- A `switch` case reached by fall-through sees the previous case's updates to locals, and
  a local updated inside a `switch` inside a loop keeps its value across iterations.
- Swapping two class-pointer locals inside a loop is no longer lost at loop exit (arm64,
  arm9).
- Taking the address of a parameter no longer corrupts the caller's arguments when the
  function is inlined.
- Values in very long functions are no longer corrupted across calls at `-O2` and above
  (arm64).
- A sum of two `double` products (`a*a + b*b`) is computed correctly on arm64.
- `double` to `i64`/`u64` conversion keeps values above 2³² on arm64.
- A function-local `static` array keeps its contents between calls.
- `!` on a `float` compiles.
- `s.n++`, `p->n++`, `s.n += k` and `++` on an instance variable compile and update the
  field.
- A struct's array field decays to a pointer; `&local` inside a ternary and `&*p`
  compile.
- A name declared as an array in one block and a scalar in another no longer shares one
  slot and crashes.
- A function returned as a callback no longer loses half its address and crashes.
- `p = c ? new P() : new P()` no longer leaks the object.
- Returning a `weak:` field retains it. The caller used to release an object it did not
  own.
- Storing a new object into a `weak:` local, field, global or array element, and a
  `weak:` return type, no longer leak.
- A function with a prototype in a shared header and a definition in one unit links from
  every unit.
- Virtual and protocol calls work in x86-64 programs built from separately compiled
  objects. They could crash at startup.
- String literals in two arm64 objects compiled with `-c` no longer collide at link.
- A static x86-64 program that uses OpenSSL (through libpq, for example) no longer
  crashes at exit.
- `main` receives `argc` and `argv` on Windows. On xt6502 they are zero rather than
  undefined.
- wasm32: `main(argc, argv)`, float-heavy code, locals of one name in sibling blocks,
  64-bit pointer offsets and `new T[n]` with a 64-bit count all produce valid modules. A
  comparison inside a ternary is typed `bool`, and inline assembly is a hard error. A
  library can call a virtual method on an object the application created.
- The m68k assembler no longer mis-resolves labels longer than 79 characters.
- The arm64 assemblers accept `fmsub` and `fnmadd`.
- In-house links that include Objective-C objects keep the data after them aligned.
- A code signature is the last thing in the file, as device install and `codesign`
  require.

## Version 0.4 — blocks, UTF-8 strings, the ambient platform, iOS and Android

The first release published as `xcc` archives.

### Host builds for Linux and Windows

Every host build (macOS, Linux as static musl binaries that run on any x86_64
distribution, and Windows) carries all the code generators, so the host decides only
where the compiler runs, never what it can produce. On a Windows host the default
target is win64.

### Blocks

Closures as first-class values, declared like variables
(`block b u32(u16 x, u16 y) = { … };`), with by-value snapshot captures. A block can
be passed as a parameter, returned, stored in an ivar, written inline as a method
argument, and given a bare `{ … }` body that takes the declared signature. A named
literal can call itself. Locals declared `block:` are captured copy-in/write-back;
returning such a block or storing it through a member or subscript is a compile
error. Capturing `self` or an ivar is an error in this release: copy it into a local
first. A block passed where a bound method is expected is refused. Blocks are
lowered onto classes at parse time, so they work on every backend including the 6502.
See [Blocks](/compiler/language/blocks/).

### Strings are UTF-8, end to end

`String` is UTF-8-native. Methods that work in bytes carry `Byte` in their name, and
methods that work in characters carry `Char`. This is a breaking change: `length` is
now `byteLength`, `substring` is `substringBytes`, `indexOf` is `byteIndexOf`, and
the other byte-position methods follow the same pattern. Two names keep their
spelling with a new meaning: `charAt(n)` returns the n-th code point, and
`appendChar` appends a code point. New members include `charCount`,
`substringChars`, `isValidUtf8` and `sanitizedUtf8` (invalid sequences become
U+FFFD). `String.withEncodedBytes` and `Data.withStringEncoded` transcode UTF-8,
ASCII, Latin-1 and UTF-16LE/BE at the edges.

String and char literals gain `\uNNNN` and `\UNNNNNNNN` escapes with fixed digit
counts, unlike C's greedy `\x`. The code point is stored as UTF-8. `\xNN` is limited
to ASCII (`\x7F` and below): use `\u` for a character, or `appendByte` for a raw
byte.

### Moving code to 0.4

Renamed methods fail to compile, so the compiler finds those call sites for you.
`charAt` and `appendChar` still compile with their new meaning, so library members
added in 0.4 carry `since("0.4")`, and `xcc --migrate=0.3:0.4` compiles as if the
library were still 0.3. Newer members drop out of lookup, and every call that relied
on the old meaning fails with a position. Fix those, then build without the flag.

### The ambient platform surface

`Url` (with a `fetch` whose completion is a block), `Log` with the `Logger` protocol
behind it, and the `Platform` facade with its `PlatformDelegate` are available with
**zero imports** on every target. Each target's prelude wires its own transport and
logger (browser fetch and console on wasm32, a tty-coloured console on hosted
targets), and application source never names a platform. On wasm32 the generated
loader carries default browser implementations, and a page can replace any of them
through `globalThis.xccImports.browser`.

### iOS, Android and code signing

- `-A ios` and `-A ios-sim` build arm64 Mach-O for iOS devices and the simulator.
- `xcc --sign <identity.pem>` (or the standalone `xcc-sign`) replaces the ad-hoc
  signature with a developer signature; `--sign-entitlements` embeds an entitlements
  plist. The signer has no Apple dependency and runs on Linux and Windows hosts.
- `-A android` builds aarch64 ELF for Android, and `--emit-apk` packages an
  installable APK. Both link in-house, with no Android SDK, NDK or JDK.

### The toolchain-free cross matrix

`make install` copies the musl and mingw link pools into the install, so a machine
with only xcc on it produces static Linux ELFs and Windows PEs. An x86-64 link that
finds no musl pool fails with an error naming where it looked, never a silent
fallback. A win64 link without the mingw pool uses the freestanding runtime, which
carries its own allocator and `printf`. The in-house Mach-O path is now the default
on Linux and Windows hosts too; linking `-l` against macOS system libraries still
needs an Apple SDK's `.tbd` stubs. x86-64 shared libraries link and run in-house.

### Sharper edges made safe

- Raw and class pointers no longer convert silently in either direction; a sema error
  names the fix. An explicit cast still works.
- On wasm32, an `extern` definition exports its *spelled* name even when overloads
  mangle the symbol internally, and two `extern` definitions of one name are an
  error.
- A C-variadic import on wasm32 is a compile error instead of an invalid module. Use
  `Stdio.printf` or a fixed-arity import.
- A Linux binary's `main` return flushes stdio through `exit(3)`, so piped output is no
  longer truncated at the buffer.
- A 64-bit multiply by a constant wider than 32 bits keeps its top bits on x86_64 and
  win64.

### Fixes

- A global whose initialiser cannot be folded, such as a string literal, held zero.
  It is now initialised before the first statement of `main`.
- A cyclic `#import` could silently corrupt field offsets at `-O2` and above.
- A declaration that shadowed an outer name rebound it for the rest of the function.
  The outer binding is now restored at scope exit, and a C-style `for` variable is
  scoped to the loop.
- An enum constant now matches an enum-typed parameter in an overloaded call.
- Assigning a strong local to a class-pointer parameter freed the object while the
  parameter still used it.

## Version 0.3 — wasm32, separate compilation, the in-house toolchain

### Renamed to `xcc`, and installable

The binaries are renamed: the driver is **`xcc`**, the assembler `xcc-as`, and the
simulators `xcc-sim-6502` / `xcc-sim-68k`. The language is still called xc.
`make install` puts the toolchain in `/opt/xcc/<version>`, and the compiler finds its
libraries relative to its own binary. With no `-A` or `-m`, `xcc` builds for the host,
as `cc` does; the 6502 is `-A 6502`.

Source files use the `.xc` extension, and the pointer sigil is `*` (`u8* p`, `*p`).
The old `.xt` extension and `@` sigil are still accepted.

### wasm32

`-A wasm32` produces a `.wasm` file and a loader that runs under Node or in a browser.
The WAT assembler and binary writer are in-house. Classes, ARC, protocols, weak
references, `i64` and floats all work. It also has structured control flow at `-O1`
and above, `v128` SIMD, and multi-module `--emit-lib`. `#package` and `extern` declare
wasm imports and exports.

### The in-house toolchain

xcc has its own assembler, object writer and linker for every target: Mach-O (with an
ad-hoc code signer), ELF, PE/COFF and wasm. It is the default everywhere. A Mac builds
Linux and Windows executables with no other toolchain installed, and the compiler
builds and runs on Linux and Windows. The in-house linkers read static archives and
resolve `-l` themselves. A failed in-house link fails the build. `--no-self-host`
selects the external toolchain, and any build it finishes carries a warning.

### Separate compilation

- **`-c`** writes a relocatable object with its interface (`.xtc.iface`) beside it. A
  client compiles against the interface, not the source, and virtual dispatch across
  objects uses the defining module's slot numbering.
- **`-flto`** recompiles the IR each object carries as one module, so inlining and
  dead-code removal work across objects again.
- Both work on arm64, x86_64, win64 and arm9.
- `--emit-lib` can build a library that wraps an external C library. Third-party
  libraries install under `/opt/xcc/3p`.

### Categories and extensions

`class Shape (Drawing) { … }` adds methods to any class in scope, including one inside
a prebuilt shared library. `class Shape () { … }` may also add fields, but only where
the class itself is compiled. Category methods that a subclass overrides dispatch
correctly across library boundaries, and several libraries may extend one class.

### Threading

`Thread.spawn(&obj.method)`, `Mutex`, `Cond`, `Sem`, `Atomic`, `ThreadLocal` and
`Pool.forRange` are available on arm64, x86_64, win64 and arm9 (XTOS). ARC refcounts
become atomic automatically in modules that use threads; `-fthread-safe-arc` and
`-fno-thread-safe-arc` override the choice.

### Language

- **`i64` / `u64` on every target**, including xt6502, m68k and arm9. `Number` holds
  64-bit values and `printf` prints them.
- **`defer { … }`** runs when the enclosing scope exits by any path, before that
  scope's ARC releases.
- **Checked errors:** `throws`, `throw`, `try` and `catch`, with typed `catch (T e)`
  arms. Calling a `throws` function outside a `try` is a compile error.
- **Typed collections:** `Array<String>*`, `Set<T>` and `Map<K, V>` check what goes in
  and return the element type without a cast. `for (i32 v in coll)` unboxes.
- A `static` field has one copy per class.
- Structs lay out with the target's C alignment. `struct Name :packed { … }` opts out.
- A bodyless function declared with `...` uses the C variadic ABI, and `f(fmt, ...)`
  forwards a variadic's arguments.
- Adjacent string literals concatenate.
- `return;` in a function that declares a return value is an error. `-farc=off` is
  removed.

### Foundation

A `Copying` protocol. `String.appendFormat` and `String.withFormat`, in-place string
editing, path helpers and `CharacterSet`. Array insert, remove and replace. Host file
I/O and `argv`. `Map` and `Set` iterate in insertion order.

### Self-hosting

The front end, optimiser, every back end, the assemblers and the linkers are ported to
xc. The port produces byte-identical output and builds itself to a fixed point.

### Options

`-fmalloc=mimalloc` (x86_64), `-Wunguarded-action` (a callback called without being
tested), `-x-<arch>,<option>` for target-specific options, and `xcc -v` reports the
build identity.

### Fixes

- ARC: `break` and `continue` released nothing, the right arm of `&&`/`||` leaked a
  temporary, and a store through a pointer did not retain.
- Returning a strong local through an upcast freed it.
- arm64 passes call arguments past the eighth on the stack, and its frame limit rises
  from 16 KB to 4 MB.
- Inline assembly was silently dropped on x86_64 and arm9.
- x86_64 returns a struct larger than 16 bytes through memory, as System V requires.
- A Mach-O dylib is no longer limited to 255 exported symbols.
- A failed checked downcast aborts on every target.
- A reduction loop that did not start at zero produced wrong results.

## Version 0.2 — the IR compiler, shared libraries, bound methods

A new version line. 0.12 was the last release of the AST code generator; **0.2** is the
first of the IR compiler, which replaces it. The old code generator is removed.

### One IR, six targets

The compiler lowers to a single architecture-neutral IR, and each backend passes the
full fixture corpus:

| `-A` | Target | Output |
|---|---|---|
| `6502` *(default)* | banked **xt6502**: 4 KB hidden hardware stack, SP-relative addressing | banked 6502 executable (`.xex`), run under `xts` (now `xcc-sim-6502`) |
| `arm64` | native macOS / Linux host | Mach-O / ELF executable |
| `arm9` | AArch32 / **XTOS** | ELF executable, or a `.so` |
| `m68k` | Motorola 680x0, `-m atarist` | GEMDOS `.tos`, run under `xst` (now `xcc-sim-68k`) |
| `x86_64` | Linux (musl) | ELF executable |
| `win64` | Windows x64 | PE executable or DLL |

`win64` joined later in the line. It runs under Wine and has full C interop, including
struct arguments, callbacks from C, and `#import <user32>` for the Windows API.

Standard-library classes resolve by **architecture × platform**, so one source serves
all of them. The compiler imports a per-platform prelude before every file, so
application source does not name its platform.

The `xl` / `xe` flat and PORTB memory models, and the Commodore `c64` target, are
**retired**.

On the m68k, floats are software by default; `-mhard-float` uses a 68881/68882. On
the xt6502, `float` and `double` are IEEE, computed by the MECH math coprocessor, which
also handles 32-bit multiply and divide. The 5-byte software float is removed.

### Optimiser

`-O3` is the default. Every backend has a register allocator. The IR optimiser adds
inlining, loop-invariant code motion, loop unrolling, recursion-to-loop, if-conversion
and strength reduction. Loops auto-vectorise to NEON on arm64 and arm9 and to SSE on
x86_64.

### Shared libraries: `--emit-lib` and `#import <Lib>`

A program can be split into a library and its clients:

```bash
xtc -A arm9 --emit-lib -o libShapes.so shapes.xt
xtc -A arm9 -L . -o app.so app.xt
```

This works on arm9 (`.so`), arm64 (`.dylib`), x86_64 (`.so`) and win64 (DLL). The
library carries its **own interface inside the binary**, so `#import <Shapes>`
type-checks the client against the real library, with no header to fall out of sync.
Classes (with inheritance, virtual dispatch back into a client subclass, and
downcasts), protocols, structs by value, enums (constants *and* type names), free
functions, typedefs, `weak:` fields, bound methods, and C types re-exported from
*other* libraries all cross the boundary.

`#import <Foo>` also reads a plain **C** library's DWARF for its functions, types and
enum constants. Build the C library with `-fno-eliminate-unused-debug-types`, or gcc
drops the enum constants. See [Modules](/compiler/language/modules/).

### Protocols across a shared library

A protocol method is identified by its **index within its own declaration**, and the
protocol by a hash of its **name**. Every module derives both identically with no
coordination, so two independently built libraries compose, and a class conforming to
a protocol from each dispatches correctly through both. An object can be downcast to a
protocol at runtime.

### Bound methods and optional protocol methods

`&obj.method` yields a storable, callable `{receiver, code}` value. A plain function or
a static method **widens** into the same type, so one `action` field accepts any of
them. A stored callback never owns its receiver and auto-zeroes when the receiver dies.
The type was spelled with `^` in this release; it is written `callback` today, as below.

An `optional` protocol method may be left unimplemented, which leaves a **null slot**,
so testing a callback is equivalent to `respondsTo`:

```c
callback resized void(i32 w, i32 h) = &delegate.didResize;
if (resized) { resized(w, h); }
```

Together these support the delegate and target/action patterns.

### `extern` globals

Globals are scoped to the module they are compiled in. `extern u16 gCounter;` refers to
one defined elsewhere without reserving storage for a second copy, as an imported
library's globals require.

### `weak:` without a table

Weak slots are linked onto an **intrusive list** whose head lives in the referent's own
heap header. There is no capacity limit (the bounded side table and its
`[weak] entries` setting are removed), stores are O(1), and destroying an object with
**no** weak references costs one null test instead of a full table scan. A stored
callback gets the same auto-zeroing with nothing to declare.

### `final`

Removes a method from the vtable under `--emit-lib`, where whole-program
devirtualisation is unsound because the program is not whole.

### Smaller changes

- `main` returns the process exit code. A `void main` returns 0, and the 6502
  simulator reports the code.
- The preprocessor supports `#` and `##`, and macro arguments substitute whole tokens
  only.
- `printf` `%d`, `%u` and `%x` format an argument at its own width.
- Foundation gains ordering and sorting, a full `String`, set algebra, functional
  `Array` methods and `Data.hexString`. The containers no longer leak.

### Diagnostics

Cases that previously degraded silently are now **errors**: a store to a non-existent
struct field, an unknown type name, an unresolvable imported type, and a construct the
lowering cannot express. Before, these produced notes and the build succeeded with the
code missing.

## Version 0.12

### New features

The main change is **3-byte heap pointers on banked-heap layouts**. A heap pointer carries its bank byte alongside lo/hi, so a class instance, struct, or array allocated in any heap bank can be passed, returned, stored as an ivar, or kept in a collection without losing track of its bank. Every codegen path that moves a heap pointer was updated: ARC retains/releases, member access, ivar stores, multi-return tuples, downcasts, weak slots, stack-array zero-init / scope-exit walkers, subscript stores (const- and dyn-indexed), chained writes (`o.mid.leaf = …`), and Foundation `Array` / `Map` / `Set` storage. Programs on `xt`, `rambo*`, `compy*`, and `xe-heap` can spread their object graph across the full heap without trampolining through main RAM.

The **bank-switch bracket optimiser** covers more multi-byte field-access patterns:

- width=2 path-A bracket gate
- multi-byte heap-pointer field reads
- width=4 global-base banked field reads
- ARC field stores + struct copies
- multi-byte banked-store clusters (ExprAssign, ExprMembers)
- width=2 / width=4 dyn-banked-array reads
- xe-family bracket coverage

Each removes a save/restore around bank-select registers when the cluster shares a bank. On real programs this means fewer cycles per banked field access.

**Bank-register addresses are layout-configurable.** Layouts may place the bank-select hardware registers (previously hardcoded at `$82`/`$83`/`$84`/`$85`) at any address, for cartridge-mapped designs that expose the bank latches outside zero page. The compiler, the xcc-as preload-stub generator, and the xcc-sim-6502 simulator all use the layout's addresses.

**Graphics:**

- `Gfx7`: GR.7 (160×96 4-colour) with bulk-byte hline / vline fast paths
- `Gfx15`: GR.15 (160×192 4-colour) with the same bulk-byte path
- `gfxCreate(mode, textRows)` factory in `GfxFactory.xc`, with `GFX_<w>_<h>_<b>` aliases (`GFX_320_192_1`, etc.). It picks the right subclass and returns a `Gfx@` for polymorphic use. Call it as `inline:gfxCreate(MODE, ROWS)` when the mode is a compile-time constant: asm-level branch elimination then drops the unused subclass arms (~5 KB saved on a typical factory call)
- `Gfx.clear()` moved to the base class so it dispatches through `Gfx@`

**Other:**

- `inline:method()` on banked-heap (xe) PORTB-brackets the inlined body
- Vtable reachability uses the call-site × instantiation cross product, so dead vtable slots are zeroed instead of dangling
- Dead ARC retval stash/restore pairs are elided
- `xcc-as` warns on indirect-indexed addressing through a non-ZP operand
- `xcc-as` enforces split-bank size limits in `writeBankedXEX`

### Bug fixes

- codegen: `_virtual_dispatch` tail switched from `JMP (__vt_call_vec)` to self-modifying `JMP $0000` (the indirect form hit the 6502 `JMP ($XXFF)` page-crossing bug at -O3 on xl-shadow / xe-nobank)
- codegen: pin vtable targets to `:main`, because virtual dispatch is not bank-aware
- codegen: pre-allocate ZP for inline-asm `(name),Y` operands
- codegen: `_method_call_tramp` routes region-C receivers via `$84`/`$85`
- codegen: `emitMethodDispatch` receiver bank source for heap-w3
- codegen: `_xcall_*_resume` preserves Y across the trampoline
- codegen: bank packer estimator counts long-branch rewrites
- codegen: heap-w3 for-in stores result + bank source for spilled receiver
- codegen: heap-w3 ZP-resident struct field loads slot+2 bank
- codegen: heap-w3 pointer null-check tests lo+hi (was lo only)
- codegen: heap-w3 borrowed-init retain on 3-byte strong class pointer
- codegen: widen narrow call return when target type is wider
- codegen: gate `_cast_op_bank` emit on heap-w3 cast site
- foundation: `Map.contains` delegates to `get`; `Set.contains` uses if/else (avoids `&&` short-circuit bool-return path)
- foundation: `Gfx7.vline` pen=0 erase + colour overwrite

## Version 0.11

### New features

The main addition is a Foundation-style class library:
- an `Object` root class
- primitive wrappers (`Number` / `String` / `Data`)
- heterogeneous collections: `Array`, hash-based `Map` and `Set`
- the supporting `Comparable` / `Hashable` / `Enumerable` protocols

Autoboxing promotes primitives at `Object@` call sites, with matching unboxing into primitive destinations. The language also gained:

- range-based `for-in` (`for (T i in start..end)`, with step and descending forms)
- array slicing (`arr[m..n]`, `arr[..n]`, `arr[m..]`)
- range expressions as fixed-array initialisers

To obtain pointers to banks used as data, `bank(BANK_TYPE, idx)` is a builtin, and the `raw:T@` pointer flavour is added.

In codegen, cloaked code regions extend across the full set of bank windows that a target's memory-map layout defines. Calls across regions are transparent, an auto-overflow demote ladder handles full regions, and same-region bracket elision means a call from a bank to a function in the same bank pays no banked calling-convention penalty.

A new `xt-shadow-heap-regC` layout adds shadow main + region-C heap fallover, and the xt layouts are restructured to use banking by default.

The toolchain has a `-v/--version` flag, which helps diagnose why an include file is not found.

### Bug fixes

- codegen: retbuf-aliasing and banked frame-save symbol leak
- codegen: per-region cloak tracker + xe-heap bank-0 cloak placement
- codegen: zero out vtable slots whose implementation was dropped by reachability
- codegen: preserve Z = retval-lo across banked-call trampolines
- codegen: float→int cast staging bugs
- codegen: drop stackRangeSet gate on auto-cloak; fix xe-heap dispatch
- driver: -H path sanitisation, search-path diagnostics, ASCII output mode
- driver: sanitise XTC_HOME env var on Windows (strip quotes, normalise backslashes)
- driver: use strtoull in parseLongLongAddr for GNUstep portability
- sema: preserve resolved return type on implicit-self bare calls
- arc: set Y to heap_bank_first before stashing _arc_retval_bank
- banked: nested method-call trampoline + Number cross-kind equals
- xl-shadow: reserve screen RAM at $8000-$9FFF; ship Array.dealloc
- xcc-sim-6502: keep SAVMSC at $8000 for explicit banked targets
- xcc-as: keep longbr trio together when previous line has its `; longbr` comment
- xcc-as: bank-page overflow handling
- stdio: use BOTSCR (1-based row count), not BOTSCR-1
- stdio: port scroll() into cloaked Stdio variant
- optimiser: incorrect CMP #$00 elision in for-in range loops
- foundation: Number lazy cross-kind cache + float-cast ivar store fix
