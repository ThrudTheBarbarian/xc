---
title: IPC
description: "A client and a worker talking through an agreed protocol: calls that look local, every reply exactly once, blocking calls with a timeout, and strict decoding of everything that crosses."
---

`IPC` connects a client to a worker through an agreed protocol. The worker
implements the protocol, and the client calls a proxy that looks like a local
object. The compiler writes the proxy, the encoding of each call and the
worker's dispatch from the protocol alone, so the two sides cannot disagree
about the format.

```c
#import "IPC.xc"
```

This version carries calls between a worker and its clients in one process,
through the whole encode, decode and dispatch path. Transports between
processes, with each side's identity checked by the platform, come next: XPC
on macOS first. A program written against this page keeps working when they
arrive.

## Overview

```c
#import "IPC.xc"

protocol Vault :version(1.0) :ipc
    {
    void sign(Data* message, block reply void(Data* signature, Error* e));
    void note(String* line);
    }

class VaultImpl <Vault>
    {
    void sign(Data* message, block reply void(Data* signature, Error* e)) { reply(signatureOf(message), nil); }
    void note(String* line) { … }
    }

// the worker
Vault.serve(String.withCString("org.example.vault"), new VaultImpl(), nil);

// a client
auto v = Vault.connect(String.withCString("org.example.vault"), nil);
v.sign(msg, block void(Data* sig, Error* e) { … });     // asynchronous
auto r = v.signWait(msg, 0);                             // blocking
if (r.error == nil) use(r.signature);
```

- `:ipc` marks the protocol. It needs a `:version` before it.
- `Vault.connect` returns the proxy. It conforms to `Vault`, so it can be
  passed wherever a `Vault*` is expected. It also has a blocking `…Wait` form
  of each method that has a reply.
- `Vault.serve` serves an implementation under a name.
- `Vault.ipc()` is the protocol's description, for the general forms
  [`IPC.connect`](#connect) and [`IPC.serve`](#serve).

## What an :ipc protocol may contain

Every method returns `void`. A result comes back through a **reply block**, the
last parameter, which ends with `Error* e`:

```c
void add(i32 a, i32 b, block reply void(i32 sum, Error* e));
```

A method without a reply block is one-way: nothing comes back, not even an
error.

Arguments and reply values may be:
- the integer types, `float`, `double`, `bool` and enums;
- `String`, `Number`, `Data`, and typed `Array`, `Map` and `Set`;
- a class that adopts [`SecureCodable`](/compiler/api/codable/#securecodable).

Anything else is refused where the protocol is compiled: a raw pointer, a
struct, a callback, a return value, a static member, or a class that does not
adopt `SecureCodable`.

## Calls and replies

- **Exactly once.** A reply block runs exactly once: with the result, with the
  implementation's error, or with a transport error. An implementation that
  drops its reply block without calling it produces a `noReply` error for the
  caller.
- **Asynchronous calls** never block. Their reply blocks run on the main
  [`RunLoop`](/compiler/api/runloop/).
- **Blocking calls** (`signWait(args, timeoutMs)`) return a reply record. It has
  one field per reply value, under the protocol's own names, and `error`.
  `timeoutMs` is milliseconds; 0 means the connection's default of 30 s. A
  blocking call never hangs: a timeout returns an error. On the main thread it
  stalls the user interface for as long as it waits.
- **The worker** runs each connection's calls one at a time, on a queue of its
  own.
- **Strict decoding.** Everything that crosses is decoded strictly (see
  [`Coder.unarchiveStrict`](/compiler/api/coder/#unarchivestrict)): only the
  classes the protocol names are made, and sizes are capped.

## Versions

The client and the worker each know the protocol's version, and the signature
of each method.

- A different major version, or a different protocol, fails every call with
  `versionMismatch`.
- With the same major version, the connection is made. A method that the
  worker's older minor version lacks fails that call alone, with
  `unsupportedMethod`. `peerVersionMajor()` and `peerVersionMinor()` let a
  client check first.
- A method whose signature changed without a major version bump fails with
  `signatureMismatch`.

## IPCError

`code()` is one of:

| Code | Meaning |
|---|---|
| `interrupted()` | the worker exited or crashed during the call; the next call reconnects |
| `invalidated()` | the connection is finished |
| `notInstalled()` | nothing serves the name |
| `authenticationFailed()` | a side's requirement was not met |
| `versionMismatch()` | a different protocol or major version |
| `unsupportedMethod()` | the worker's version has no such method |
| `signatureMismatch()` | the method's signature differs in the worker |
| `decodeFailed()` | a message did not decode strictly |
| `tooLarge()` | a message was over a limit |
| `timedOut()` | a blocking call's time ran out |
| `cancelled()` | the call was cancelled |
| `noReply()` | the implementation dropped the reply block |
| `remote()` | the implementation's own error, with its message |

## Topics

### connect
```c
static Object* connect(String* name, IPCInterface* iface, IPCRequirement* worker)
```
A proxy for the worker serving `name`. Cast it to the protocol, or use the
protocol's own `connect`, which returns the proxy's type. It is never null: a
connection that cannot be made fails every call with the reason.

### serve
```c
static void serve(String* name, IPCInterface* iface, Object* impl, IPCRequirement* clients)
```
Serve `impl`, an implementation of the protocol `iface` describes, under `name`.

### IPCRequirement
What one side requires of the other: `none()`, `sameUser()`, `team(id)`,
`signingIdentity(id)`, `entitlement(name)`, `authenticode(subject)`,
`signingCertificate(sha256)`, `installedAt(path)`, `executableHash(sha256)`,
`publisher(keyId)`, `sameOrigin()`, combined with `and` and `or`. `nil` means
the platform's default. The transports between processes check them; in one
process both sides are the same program.

### connection
```c
static IPCConnection* connection(Object* proxy)
```
The connection behind a proxy: `setDefaultTimeout(ms)`,
`onInvalidated(block)`, `invalidate()`, `peerMajor()`, `peerMinor()`.
