---
title: Cryptographic support
description: "What xc gives code that handles keys, tokens and passwords: constant-time functions, wiping and constant-time comparison of memory, random bytes from the operating system, and keys the operating system keeps."
---

Code that handles keys, tokens and passwords needs things most code does not:
its running time must not depend on the secrets it reads, the secrets must not
stay in memory after use, and they must come from a real random source or from
the operating system's own key store. xc builds these into the language and
its standard library, and this page brings them together.

| Need | What xc has | Targets |
|---|---|---|
| Running time independent of secrets | [`:constantTime`](#constant-time-functions) functions | all |
| Clearing a buffer the optimiser cannot skip | [`Memory.wipe`](#wiping-and-comparing-memory) | all |
| Comparing MACs and tokens without an early exit | [`Memory.equal`](#wiping-and-comparing-memory) | all |
| Secrets cleared when their scope ends, frame included | [`secret:`](#secret-storage) | all (frame: all but xt6502) |
| Keys and nonces | [`SecureRandom`](#random-bytes) | macOS, iOS, Linux, Android, Windows, the web |
| A secret kept by the operating system | [`KeyStore`](#keys-the-operating-system-keeps) | macOS, Windows, Linux |

## Constant-time functions

A function marked `:constantTime` keeps the timing its author wrote. The
optimiser and the back ends add no branch and no data-dependent memory access
of their own, keep every store (a key buffer zeroed before it goes out of
scope stays zeroed), warn on division by a value that is not a constant, and
inline such a function only into another one. On arm64 CPUs with FEAT_DIT the
function also runs with data-independent timing switched on.

```c
// All ones when a == b, else 0: no branch on either value.
u32 ctEq(u32 a, u32 b) :constantTime
{
    u32 d = a ^ b;
    return (u32)0 - (((d | ((u32)0 - d)) >> 31) ^ (u32)1);
}
```

A branch the author writes stays a branch, so `if (secret)` in such a function
is still a branch on a secret. `-Wct-audit` lists each conditional branch and
each memory access at a computed index in every `:constantTime` function of
the final code, so what remains can be checked. The full rules are in
[Functions: Constant time](/compiler/language/functions/#constant-time).

## Wiping and comparing memory

`Memory.wipe(p, n)` sets `n` bytes at `p` to zero, and the optimiser keeps
every one of those stores even when nothing reads the bytes again. An ordinary
loop that zeroes a buffer just before it is freed can be removed as dead code;
this cannot. Use it for a key or password before its buffer is released or
reused.

`Memory.equal(a, b, n)` compares `n` bytes and reads every one of them without
branching on what it reads, so the time it takes depends on `n` alone. An
early-exit comparison would tell a caller, by its timing, how many leading
bytes of a guessed MAC or token were right.

```c
#import "Memory.xc"

u8 key[32];
loadKey(&key[0]);
bool ok = Memory.equal(&tag[0], &expected[0], 16);
Memory.wipe(&key[0], 32);
```

Both are on every target. See [Memory](/compiler/api/memory/).

## Secret storage

`secret:` before a declaration's type marks a variable whose contents are
secret: a local, a parameter, a field, a global or a function's result.

```c
u32 deriveTag(secret: u8* key, u32 n)
{
    secret: u8 block[64];
    ...
}
```

A secret local or parameter is wiped when its scope ends, however it ends:
falling off the end of a block, `return` (after the result has been read),
`break`, `continue` or a throw. The variable is kept in memory, so the wipe
clears its only home. A scalar (an integer, a bool, a float or a pointer) is
cleared by a single zero store of its width; an array or a struct by a call
to `Memory.wipe`, which clears eight bytes at a time on arm64, x86-64 and
wasm32 and a byte at a time on the other targets. The optimiser keeps both
the store and the call. A static local lives as long as the program and is
not wiped.

A function that holds a secret also zeroes its whole stack frame before it
returns, so values it computed from the secret in ordinary locals, and copies
the compiler spilled to the stack, do not outlive the call. A `:constantTime`
function does the same. Frames up to 1 KB are cleared with straight-line
stores, so a constant-time function gains no branch from it. To keep this
true, a function that holds a secret is inlined only into another function
whose frame is cleared.

On a target that zeroes the frame, the outermost scope of a `:constantTime`
function is not wiped separately when it ends: the frame zeroing before each
return clears those locals too. Such a local inlined into another
constant-time function is cleared when that outermost function returns. A
scope that ends earlier, inside the function, is wiped when it ends, and
xt6502, which has no frame zeroing, wipes every scope.

| Target | Wiped on scope exit | Frame zeroed on return |
|---|---|---|
| arm64, x86-64, win64, arm9, m68k | yes | yes |
| wasm32 | yes | the shadow frame in linear memory (the engine's own registers are out of reach) |
| xt6502 | yes | no: its locals live in zero page, not in a frame |

Copies made in registers are cleared only as far as the frame is: a value
still in a register after the function returns is not reached.

### Secret arrays

`new` into a `secret:` local makes a secret array, and so does
`Memory.secretBytes(n)`. A secret array is wiped when it is freed (by
`delete`, or by the class that owns it), whichever way the program frees it,
on every target but xt6502:

```c
secret: u8* key = new u8[32];
loadKey(key);
useKey(key);
delete key;                            // the 32 bytes are zeroed first
```

Arrays of 1-, 2-, 4-, 8- and 16-byte numbers are secret arrays; an array of
anything else made this way is an ordinary one.

### Out of swap and core dumps

On the systems that allow it, the pages a secret array sits on are locked in
memory, so they are never written to swap, and kept out of core dumps:

| System | Kept out of swap | Kept out of core dumps |
|---|---|---|
| Linux, Android | yes (`mlock`) | yes (`MADV_DONTDUMP`) |
| macOS, iOS | yes (`mlock`) | no: the system cannot leave pages out of a core dump, which macOS does not write by default |
| Windows | yes (`VirtualLock`) | no |
| wasm32, arm9, m68k, xt6502 | no swap of their own | no core dumps |

A page that several small secret arrays share stays locked until the last of
them is freed. The system limits how much a program may lock (on Linux,
`ulimit -l`, often 8 MB). Past it, a secret array is still wiped when it is
freed, but is not locked, and the program says so once on its error output.
`XC_SECRET_QUIET=1` keeps it quiet.

### Secret Data and String

A `Data` or `String` stored into a `secret:` local, by its initialiser or by
an assignment, moves its bytes into a secret array and wipes the buffer they
leave. From then on:

- growing it (appending) keeps its bytes secret, and the buffer it outgrows
  is wiped;
- its slices and copies (`subdata`, `substringBytes`, `copy`) are secret too,
  so taking an unmarked copy of a secret is never silent;
- comparing it with `equals` takes the same time wherever the first
  difference is;
- when it is freed, its bytes are wiped.

```c
secret: Data* key = KeyStore.load(String.withCString("relay-key"));
Data* tag = key.subdata(0, 16);        // secret as well
```

Not on xt6502, which has no secret arrays.

This works whatever the variable's type: a `Data` or `String` stored into a
`secret:` local or field typed `Object*`, or as one of their protocols, is
found at run time and moved all the same.

### Secret SharedBuffer

A `SharedBuffer` stored into a `secret:` local or field, or crossing an
`:ipc` call through a `secret:` parameter, is secret storage while it is
alive:

- Its pages are locked in memory where they are (`mlock`, or `VirtualLock`
  on Windows), so they are not swapped out, and on Linux and Android they
  are left out of core dumps. On iOS, as on macOS, the pages are locked but
  not marked out of a core dump: the system provides no call for that (see
  the table under [Out of swap and core dumps](#out-of-swap-and-core-dumps)).
  A writable buffer is marked before the program writes plaintext into it;
  its pages were already zero-filled.
- `copy()` and `mutableCopy()` of a secret buffer are secret too, and
  writable.
- It is wiped when its last holder lets it go. A region sealed against
  writing (a Linux memfd, or a Windows section, sent between processes)
  cannot be written, so there is nothing to wipe: the system frees its pages
  when the last mapping and handle close.
- Across processes on macOS a secret buffer is copied straight into secret
  storage on arrival, and the shared region is wiped through the receiver's
  own view before it is unmapped. Across processes on Linux and Windows the
  receiver locks the sealed region in place. On Android it is an `ASharedMemory`
  region protected read-only, and the receiver locks the mapping it reads. On
  iOS the buffer stays in one process and moves with its lock.
- A `SharedBuffer` stored into a `secret:` variable typed `Object*` is found
  at run time, as `Data` and `String` are.

A lock the system refuses (over `ulimit -l` on Linux) is reported once, as
for secret arrays: the buffer is still wiped when it is freed.

Not on xt6502.

### Secret fields

`Data` and `String`, the library classes that hold bytes, are moved into
secret storage automatically. A class of your own protects what it holds by
declaring those fields `secret:`:

```c
class Credentials
{
    secret: u8 salt[16];
    secret: Data* passwordHash;
    String* userName;
}
```

A `secret:` field is wiped when its object is freed, by the class's dealloc,
after the fields it owns are released. An object stored into a secret field
(`passwordHash = h`, or `c.passwordHash = h`) is moved into secret storage as
it would be in a secret local.

### Archives

A [`Coder`](/compiler/api/coder/#secrets) archive holds a secret only when a
class writes it with `encodeSecret` (a `Data`) or `encodeSecretBuffer` (a
`SharedBuffer`), and only a coder that may carry secrets takes it: `Coder.archiveSecretIn`, which IPC uses for messages to the
program's own processes. That archive is secret storage, wiped when freed.
`Coder.archive`, which writes files, refuses a secret: it archives nothing,
wipes what it had written, and returns null. To keep a secret in a file,
encrypt it and archive the ciphertext. Decoding gives a secret `Data` back.

### IPC

An [`:ipc`](/compiler/api/ipc/#secrets) method's parameter or reply parameter
declared `secret: Data*` arrives as a secret `Data`; one declared `secret:
SharedBuffer*` arrives as a secret `SharedBuffer`, in shared memory beside
the message (see [Secret SharedBuffer](#secret-sharedbuffer)). The message
carrying either is secret storage in both processes. The copies the
operating system makes of a message on the way (XPC's, the kernel's socket
buffers, Binder's transaction buffer) cannot be wiped; a secret
`SharedBuffer`'s bytes are not in those copies.

### Secrets are never formatted

A secret, or any value computed from one, given to a formatter is a
compile-time error: `Stdio.printf`, `printfAt`, `String.withFormat`,
`appendFormat`, `Log.error`, `warning` and `info`, and a variadic function of
your own that passes its `...` on to one of them.

```c
secret: u8* key = Memory.secretBytes((u64)32);
u32 b = key[0];
Stdio.printf("%u\n", b);   // error: a secret value is formatted
```

The compiler counts a value as secret when it reads a `secret:` variable,
parameter, global or field, calls a function or method whose result is
`secret:`, calls a method that returns a value on a secret object, or is
computed from a secret, through arithmetic, a cast, a subscript or `?:`. A
local that is given a secret value, as `b` is above, is treated as secret
from then on, to the end of its scope. `appendFormat` on a secret string is
allowed: the text it builds is secret too.

`declassify(e)` is `e`'s value, no longer secret. It costs nothing at run
time; it marks a value you mean to be seen, such as a length or a check
result, so that formatting it is allowed:

```c
Stdio.printf("tag ok: %u\n", declassify(tagMatches));
```

A cast does not declassify a value.

### Copies that leave secret storage

A secret number copied somewhere that is not secret is a warning,
`-Wsecret-copy`: into a local, field or global not declared `secret:`, an
element of an array that is not, a parameter that is not, or out of a
function whose result is not.

```c
u32 b = key[0];           // warning: a secret value is copied into 'b'
secret: u32 c = key[0];   // no warning: c is wiped when its scope ends
```

The warning is about numbers: integers, enums, `bool` and floats, the
values that carry the secret itself. Passing a pointer or an object to a
secret on is not a copy of what it points to, and is not warned about. A
copy that is meant, such as a check result, is written with
`declassify(...)`; `-Wno-secret-copy` turns the warning off.

A C function is the exception: C reads through a pointer as freely as it
copies a number, and wipes nothing. So any secret passed to a C function (a
declaration with no body) where its parameter is not `secret:`, pointer or
number, is a `-Wsecret-copy` warning, as is a secret in a C function's `...`.
Declaring the parameter `secret:` says the C code treats it as one, which is
how a wrapper of a crypto library takes its keys:

```c
i32 seal(secret: u8* key, u32 n);   // the C code keeps the key secret
i32 write(i32 fd, u8* buf, i32 len);

seal(key, 32);                      // no warning
write(1, key, 32);                  // warning: passed to a C function
```

`secret:` on a C function's result makes the value secret where it is used,
and is a warning at the declaration: the C code that made the value does not
wipe the copies it made. A library's interface carries `secret:` on its
functions' and methods' parameters and results, so a program built against
the library sees them as the library declared them.

A block that captures a secret is a secret value too. The captured copy is a
secret field of the block, wiped when the block is freed, and the block warns
as a secret number does: stored where it is not secret, or passed where the
parameter is not `secret:`. Most functions that take a block keep it, often to
run it later on another thread, and the warning says the secret goes with it.
A block local or parameter can be declared `secret:`; a function that keeps
the blocks it is given safe declares its block parameter `secret:`, and then
takes one that holds a secret without a warning:

```c
void schedule(secret: block work void(void));

secret: block w void(void) = block void(void) { use(key); };
schedule(w);                        // no warning
runLater(block void(void) { use(key); });   // warning: runLater's parameter is not secret:
```


### Timing

How long a branch, an array access or a division takes can depend on the
values involved, and an attacker who can time the program learns something
about them. Outside a [`:constantTime`](#constant-time-functions) function,
a secret value that decides a branch (`if`, `while`, `for`, `?:`, `switch`),
is used as an array index, or is a divisor is a warning, `-Wsecret-timing`:

```c
if (key[0] > 3)            // warning: a secret value decides a branch
    ...
u8 s = table[key[1]];      // warning: a secret value is an array index
```

Do the work in a `:constantTime` function, which the compiler keeps free of
such branches and checks, or without the branch (a mask instead of an `if`).
A value that is public, such as a length, is written with
`declassify(...)`; `-Wno-secret-timing` turns the warning off.

### Secrets in par blocks

A secret is never copied to a GPU or to a remote worker. A
[`par`](/compiler/language/par/) block that holds one, because it reads or
writes a secret array or value, or declares a `secret:` local, runs on the
CPU only, wherever `auto`, `XC_PAR` or your settings would otherwise send it.
The compiler says so with a `-Wpar-gpu` warning:

```c
par mix              // warning: this 'par' block runs on the CPU only,
{                    // because it holds a secret
    for (u32 i in 0..n)
        out[i] = key[i] ^ pad[i];
}
```

A block that holds a secret and names a GPU, `:device(gpu)`, `:device(gpus)`
or `:device(all)`, is an error; write `:device(cpu)`, or nothing.

## Random bytes

`SecureRandom`, in the Crypto framework, takes bytes from the operating
system's random source, never from a pseudo-random generator in the program:

```c
#use <Crypto>

u8 nonce[24];
if (!SecureRandom.fill(&nonce[0], (u32)24))
    return false;                      // no random source
Data* key = SecureRandom.bytes((u32)32);
```

It uses `getentropy` on Apple systems and Linux (glibc, musl and bionic),
`BCryptGenRandom` on Windows, and `crypto.getRandomValues` in the browser.

## Keys the operating system keeps

`KeyStore` saves a secret under a name and loads it back, kept by the operating
system rather than in a file of the program's own:

```c
#import "KeyStore.xc"

KeyStore.save(String.withCString("relay-key"), key);
Data* k = KeyStore.load(String.withCString("relay-key"));
if (k == 0)
    Log.warning("no key: %@", KeyStore.lastError());
```

- **macOS:** the login keychain, as a generic password. User interaction is
  turned off first, so a locked keychain, or a prompt nobody is there to
  answer (an ssh session), is an error at once rather than a wait.
- **Windows:** DPAPI, which encrypts the secret to the user, with prompts
  forbidden.
- **Linux:** the Secret Service (gnome-keyring, KWallet), where a session bus
  is running. A machine reached only by ssh has none, and says so.

A load that finds nothing returns 0 with no error; `lastError()` says why a
load or save failed.

## Crypto framework

The Crypto framework (`#use <Crypto>`) also provides the primitives built on
these rules. Constructors return null and verification returns false for
malformed, truncated or null input rather than raising.

- **SHA-3 and SHAKE:** `Sha3.sha3_256`, `Sha3.sha3_512`, `Sha3.shake128` and
  `Sha3.shake256` write their output into a caller's buffer; `Sha3.of`,
  `Sha3.of512` and `Sha3.hex` return the hash of a message as `Data` or a
  hex string.
- **ML-KEM-768** (FIPS 203): `MlKem768PrivateKey.generate()` or
  `withSecret(seed)`; `MlKem768.encapsulate(publicKey)` returns an
  `MlKem768Encapsulation` holding the 1088-byte ciphertext and the secret;
  `privateKey.decapsulate(ciphertext)` returns the 32-byte shared secret (a
  sensitive `Data`), or null for a malformed key or ciphertext.
  `XWing` is the hybrid ML-KEM-768 and X25519 construction with the same
  key and encapsulation classes (`XWingPrivateKey`, `XWingPublicKey`,
  `XWing.encapsulate`).
- **ECVRF-Ed25519** (RFC 9381): `EcVrfPrivateKey.generate()` or
  `withSecret(seed)`; `proveEll2(alpha)` (preferred when `alpha` is secret,
  since suite 0x03's try-and-increment running time depends on the public
  key and `alpha`) or `proveTai(alpha)` returns an `EcVrfResult` with the
  80-byte proof and 64-byte `beta`; `EcVrfPublicKey.withBytes(pk)` validates
  a key and its `verifyEll2(alpha, proof)` or `verifyTai(alpha, proof)`
  returns `beta`, or null when the proof is invalid.
- **Multi-signature:** `Multisig.verifyData(message, keys, signatures, k)`
  checks that at least `k` of the `n` distinct Ed25519 public keys (32
  bytes each) in `keys` signed `message`. `signatures` holds `n` 64-byte
  slots in the same order as `keys`, an all-zero slot meaning that key did
  not sign; duplicate keys or signatures, malformed keys or signatures, and
  `k` outside 1 to `n` make the result false.
