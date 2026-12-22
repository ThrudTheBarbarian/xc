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

## Random bytes

`SecureRandom` takes bytes from the operating system's random source, never
from a pseudo-random generator in the program:

```c
#import "SecureRandom.xc"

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
