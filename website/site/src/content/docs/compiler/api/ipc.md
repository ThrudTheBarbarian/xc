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

A worker served in the same process is called in the process, through the
whole encode, decode and dispatch path. On macOS a worker can also be its own
program: [installed](#install) as a launchd job, started by the system with
the first call, and reached over XPC, with each side's identity checked by the
system before any message is read. On Linux a worker can be its own program
too, [installed](#a-worker-of-its-own-on-linux) as a systemd user service
started with the first call and reached over a Unix-domain socket, with each
side's identity checked from what the kernel says about the other. On
Windows a worker is its own program
[over a named pipe](#a-worker-of-its-own-on-windows), each side's identity
checked from the other's process, and installed so that its first client
starts it. On Android a worker is another app's bound `<service>`, reached
over Binder: an APK built with `--ipc-service` serves, and one built with
`--ipc-peer` binds to it, with each side's signing certificate checked. On
iOS a worker is the app's app extension, which the system starts for its
extension point, [reached through a Unix-domain socket](#a-worker-in-an-app-extension-on-ios)
in the app group's container; the same code linked into the program serves
in-process there too, over the same API. On the web
(wasm32) a worker can be its own program too, a Web Worker started by the
page with the first call and reached through the page's broker, with each
side's identity checked from its origin and its script's SHA-256. A
program written against this page keeps working when it arrives.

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
- [`SharedBuffer`](#sharedbuffer), for large data;
- a class that adopts [`SecureCodable`](/compiler/api/codable/#securecodable);
- `secret: Data*`, for a [secret](#secrets).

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
  `signatureMismatch`. Adding or removing `secret:` on a parameter or a reply
  parameter changes the signature.

## SharedBuffer

A `SharedBuffer` carries large data from one process to the other in shared
memory, beside the message rather than inside it:

```c
SharedBuffer* b = SharedBuffer.withLength(n);    // writable, zero-filled
u8* p = b.bytes();                               // fill it
v.digest(b, block void(String* d, Error* e) { ... });
// b is now empty: bytes() is null and length() is 0
```

- **Sending transfers it.** The region goes with the message, and the
  sender's buffer is empty afterwards. To keep the bytes, send a `copy()`.
- **What arrives is read-only.** `isReadOnly()` is true, and writing to
  `bytes()` faults. `copy()` gives a writable buffer that nobody else sees.
- **Where a copy is made.**
  - In one process, never: the region moves to the receiver.
  - Between processes on Linux, never either: the region is a memfd, and its
    descriptor goes with the message. Sending seals it against writing,
    growing and shrinking, so a sender that kept another mapping cannot
    change what the receiver checked. When such a mapping stops the seal,
    the sender sends a sealed copy instead.
  - Between processes on macOS, the receiver takes a copy-on-write snapshot
    of each region before anything reads it. A sender that kept another
    mapping of the memory then cannot change what the receiver checked.
    Taking the snapshot costs a few microseconds whatever the size. A page
    is copied only if the sender writes to it later, and then only that
    page, in the receiver. A secret buffer is copied straight into secret
    storage instead (see [Secrets](#secrets)).
  - Between processes on Android, the region is an `ASharedMemory` object
    and its descriptor goes with the message. Sending protects it read-only;
    a region the sender still has another mapping of is copied first. The
    receiver maps it read-only and refuses a descriptor it could write.
  - `copy()` always copies.
- **Limits.** At most 64 buffers in one message. A buffer of length 0 arrives
  empty. On Linux and Android, a message whose buffers cannot go (more than
  64, or no memfd or shared-memory region to put one in) fails with
  `tooLarge`, and nothing is sent.
- **Only in IPC.** A SharedBuffer travels only in an IPC message: archived
  with [`Coder`](/compiler/api/coder/) on its own, it does not decode.

In one process this works on every platform with threads, iOS included;
between processes it is on macOS, Linux, Windows and Android, and the other
platforms follow with their transports.

## Secrets

A parameter or reply parameter declared `secret: Data*` or `secret:
SharedBuffer*` carries a
[secret](/compiler/language/crypto/#secret-storage):

```c
protocol Vault :version(1.0) :ipc
    {
    void open(secret: Data* sealed, block reply void(secret: Data* plain, Error* e));
    void digest(secret: SharedBuffer* b, block reply void(secret: SharedBuffer* out, Error* e));
    }
```

- **What arrives is secret.** The worker's argument, and the caller's reply
  value, is a secret `Data`, so the rules for secrets apply to it on the
  other side too.
- **The message is secret storage.** A message that carries a secret is
  archived with [`Coder.archiveSecretIn`](/compiler/api/coder/#archivesecretin)
  into secret storage, and wiped when the transport lets it go. A message
  that arrives holding a secret is moved into secret storage as it arrives,
  before it waits to be decoded, and is wiped once decoded.
- **What cannot be wiped.** The operating system copies a message on its way:
  between processes on macOS, XPC keeps its own copy of the bytes, and
  sockets pass through kernel buffers. Neither can be wiped by the program.
  For a large secret, or one that must never sit in such a copy, use a
  `secret: SharedBuffer*`.
- **A `SharedBuffer` for large secrets.** A `secret: SharedBuffer*` travels
  beside the message in shared memory, so the operating system's copies of
  the message never hold its bytes. The buffer arrives as secret storage,
  read-only:
  - In one process the region moves, as any `SharedBuffer` does.
  - On Linux it is a sealed memfd; the receiver's mapping is locked in memory
    and, when the sender could not seal the region it made (another writable
    mapping was left), the sender sends a sealed copy instead, made in
    secret storage. Nothing can write a sealed region, so there is nothing
    to wipe: the kernel frees its pages when both sides have let it go.
  - On macOS the receiver's copy is made straight into secret storage, and
    the shared region is wiped through the receiver's own view before it is
    unmapped.
  - On Windows it is a section of the paging file that the sender keeps no
    handle to write: the receiver maps it read-only and locks its view in
    memory (`VirtualLock`). A copy the sender makes into a new section is
    locked while it is written, and the sender's own buffer is wiped after.
    Nothing can write the section, so there is nothing to wipe: the system
    frees its pages when both sides have let it go.
  - On Android it is an `ASharedMemory` region protected read-only, and the
    receiver locks the mapping it reads. Nothing can write the protected
    region, so there is nothing to wipe: it is freed when the last side lets
    it go.
  See [Secret SharedBuffer](/compiler/language/crypto/#secret-sharedbuffer).
- **Only `Data*` and `SharedBuffer*`.** `secret:` on any other type is
  refused where the protocol is compiled. Put a secret number or string in a
  `Data` first.
- **In one process on every platform.** A `secret: SharedBuffer*` handed
  within the process moves with its lock as any in-process buffer does.

## A worker of its own on macOS

The worker is a program that serves its protocol and then runs its main
[`RunLoop`](/compiler/api/runloop/):

```c
i32 main(void)
    {
    Vault.serve(String.withCString("org.example.vault"), new VaultImpl(), nil);
    RunLoop.main().run();
    return 0;
    }
```

The application installs it once, then connects as usual:

```c
IPCService* a = IPCService.make(String.withCString("org.example.vault"),
                                String.withCString("/Applications/Vault.app/Contents/MacOS/vaultd"));
IPC.install(a);                                          // throws an IPCError
auto v = Vault.connect(String.withCString("org.example.vault"), nil);
```

- In an app that carries the service's plist (on macOS 13 and later),
  `IPC.install` registers it with the system's `SMAppService`: the plist
  is in `Contents/Library/LaunchAgents/<name>.plist`, naming the worker
  inside the app (`BundleProgram`) and the service's name (`MachServices`).
  The app must be signed as a whole, with the worker and the plist sealed
  in it (`codesign -s - --deep App.app`, or with a developer identity): the
  system reads no plist from an app that is not.
  A service of the whole machine, `a.scope(IPCScope.system())`, is in
  `Contents/Library/LaunchDaemons/` and needs the administrator's approval
  in Login Items: until then it is `needsApproval`. A system service is
  installed only this way.
  `xcc --emit-app --app-service org.example.vault=vaultd` builds such an
  app, plist, worker and seal included (`--app-daemon` for a system service;
  see [the command line](/compiler/usage/cli/)). launchd passes no
  arguments to such a worker, and sets `XPC_SERVICE_NAME` to its name.
- Otherwise `IPC.install` writes a per-user launchd job
  (`~/Library/LaunchAgents/<name>.plist`) and loads it; `a.arguments` are
  passed to the worker, and `a.restartOnCrash` restarts it if it crashes.
- Either way the system starts the worker with the first message for its
  name. Installing again replaces the earlier install. `IPC.uninstall(name)`
  stops it and removes what `install` wrote, or unregisters it.
- `IPC.status(name)` says whether it is installed and running, and
  `needsApproval` when the user has turned it off in System Settings > General
  > Login Items; `IPC.openApprovalSettings()` opens that page. Installing
  never asks the user anything.
- `connect` waits for the worker's answer to its first message, which carries
  the worker's protocol version, at most the connection's default timeout.
- A worker that crashes during a call fails that call with `interrupted`. The
  next call starts it again.
- `IPC.exitWhenIdle(seconds)`, called in the worker, lets it exit once no
  client has been connected for that long; the next client starts it again.
- A program that serves a name but was not started by the system for it
  serves only in its own process.

### Identity

XPC checks each side's requirement against the other process's code
signature before the first message is delivered. The library states what it
expects and never reads a path to decide.

| Side | Default (`nil`) |
|---|---|
| the client, of the worker | the same team ID as the client's own signature; a client that is not team-signed requires exactly the worker that `IPC.install` installed (its code directory hash, recorded at install) |
| the worker, of its clients | the same team ID as the worker's own signature; a worker that is not team-signed admits only processes of the same user |

`team`, `signingIdentity`, `entitlement` and `cdhash` are checked by XPC, and
`sameUser` from the peer's user ID. A requirement macOS cannot check, such as
`installedAt`, is an error at `connect` or `serve`, never ignored. A client a
worker refuses gets `authenticationFailed` ("the worker refused this
program").

`publisher(keyId)` admits code in a [signed bundle](/compiler/api/bundle/)
whose key has that id (or was handed over from it), and only the file its
manifest lists. The library finds a candidate (for the worker, the executable
`IPC.install` installed; for a client, its process's executable), checks its
bundle and its SHA-256, and requires that file's code directory hash. XPC
then checks that hash against the running process. A process that is not the
file checked, for example because its file was replaced after it started or
because it ran other code under the same process ID, is refused. The checks
need macOS 12; on macOS 11 a connection that needs one fails with the reason.

A worker updated in place has a new code directory hash, so a client that is
not team-signed refuses it until it is installed again.

## A worker of its own on Linux

The worker serves its protocol and runs its main [`RunLoop`](/compiler/api/runloop/),
as on macOS. It listens at `$XDG_RUNTIME_DIR/xc-ipc/<name>.sock` (the
directory made 0700, the socket 0600) when it was started for that name:

- by systemd, which hands it the socket (`LISTEN_PID` and `LISTEN_FDS`; it
  takes fd 3); or
- by anything else that sets `XC_IPC_SERVE` to the name, such as a container's
  entry point or a test.

A program that serves a name without either serves only in its own process.
A socket file nobody answers at, left by a worker that has gone, is replaced.

The application installs the worker once, then connects as on macOS:

```c
IPCService* a = IPCService.make(String.withCString("org.example.vault"),
                                String.withCString("/usr/libexec/vault/vaultd"));
IPC.install(a);                                          // throws an IPCError
auto v = Vault.connect(String.withCString("org.example.vault"), nil);
```

- `IPC.install` writes a systemd user service in `~/.config/systemd/user`:
  `<name>.socket`, listening at `%t/xc-ipc/<name>.sock`, and `<name>.service`,
  running the executable with `a.arguments` (and `Restart=on-failure` with
  `a.restartOnCrash`). Each file is marked as written by `IPC.install`. It
  records the executable's SHA-256 and path in `~/.local/share/xc-ipc`, then
  enables the socket.
- systemd starts the worker with the first connection, and again for the
  next call after it exits or crashes. Installing again replaces the earlier
  install and stops its worker. `IPC.uninstall(name)` stops and disables the
  units and removes the files `install` wrote, and only those.
- It needs a systemd user session: a logged-in user, or one with lingering
  enabled (`loginctl enable-linger`). A system service (`IPCScope.system()`)
  is not installed on Linux yet.
- `IPC.status(name)` is `running` while the service runs, `installed` while
  only its socket waits, and `notInstalled` otherwise. A worker started with
  `XC_IPC_SERVE` that answers at the socket is `running`.

A worker can also be started some other way, for a container or a test:

```sh
XC_IPC_SERVE=org.example.vault ./vaultd &
```

- Each message is one IPC message over the stream. A call that wants a reply
  carries an id the reply repeats.
- A worker that exits or crashes during a call fails that call with
  `interrupted`, then the connection's `onInterrupted` runs. The next call
  connects again: an installed worker is started again by systemd, while one
  started some other way, if it is not running, fails the call with
  `notInstalled`.
- A call or reply over a side's [limits](#limits) is read and dropped, and
  fails with `tooLarge`; the connection carries on.
- A [`SharedBuffer`](#sharedbuffer) travels beside the message as a sealed
  memfd, its descriptor passed with the bytes: nothing is copied, and the
  receiver maps it read-only.
- `IPC.exitWhenIdle(seconds)` works as on macOS.

### Identity on Linux

Each side checks the other from what the kernel says about it: its user, and
its executable as its process maps it (`/proc/<pid>/exe`, opened once). The
peer's pidfd makes sure the process is still the one the kernel named, so a
reused process ID is not taken for it.

- The worker checks a client when it accepts the connection: the kernel names
  the process that connected ([`Socket.peer`](/compiler/api/socket/#peer)).
- The client checks the worker from the credentials the kernel attaches to the
  worker's first answer ([`Socket.passCredentials`](/compiler/api/socket/#passcredentials)),
  before any call goes out. The process that listens is not always the worker:
  systemd listens for a worker it starts on demand.

| Requirement | Met when |
|---|---|
| `sameUser()` | the peer runs as this user |
| `executableHash(sha256)` | the SHA-256 of the peer's executable is these 64 hex digits |
| `installedAt(path)` | the peer's executable is the file at `path`, and `path` and every directory above it belong to root and nobody else can write them |
| `none()`, `and`, `or` | as everywhere |

| Side | Default (`nil`) |
|---|---|
| the client, of the worker | the executable `IPC.install` recorded (its SHA-256); with no record, a program of this user's |
| the worker, of its clients | a program of this user's |

A requirement Linux cannot check, such as `team` or `cdhash`, refuses the peer
with the reason, never ignored. A client a worker refuses gets
`authenticationFailed` ("the worker refused this program"), and the worker
writes why on its error stream.

## A worker of its own on Windows

The worker serves its protocol and runs its main [`RunLoop`](/compiler/api/runloop/),
as elsewhere. It serves a name when `XC_IPC_SERVE` names it. The application
installs the worker once, then connects as on macOS and Linux:

```c
IPCService* a = IPCService.make(String.withCString("org.example.vault"),
                                String.withCString("C:\\Program Files\\Vault\\vaultd.exe"));
IPC.install(a);                                          // throws an IPCError
auto v = Vault.connect(String.withCString("org.example.vault"), nil);
```

- `IPC.install` records the worker for this user in `%LOCALAPPDATA%\xc-ipc`:
  its executable's path and SHA-256, and `a.arguments`. Installing needs no
  rights and writes nothing else.
- The first client to find no worker starts it: hidden, in the background,
  with the user's own default environment (not the client's) and
  `XC_IPC_SERVE` set. Only the executable whose SHA-256 is the one recorded
  is started, through a handle held so the file cannot change between the
  check and the start. The next call after the worker exits or crashes
  starts it again. Nothing restarts it before then, so `a.restartOnCrash`
  changes nothing on Windows.
- A worker is not started when the user logs on, only by a client.
- Installing again replaces the earlier install and stops its worker.
  `IPC.uninstall(name)` stops the worker and removes the record.

A worker of the whole machine, for every user, is a service:

```c
IPCService* a = IPCService.make(String.withCString("org.example.vault"),
                                String.withCString("C:\\Program Files\\Vault\\vaultd.exe"))
                    .scope(IPCScope.system())
                    .clients(IPCRequirement.interactiveUsers());
IPC.install(a);                                          // by an administrator
```

- `IPC.install` makes it a service, `xc-ipc.<name>`, started on demand.
  It needs an administrator (an elevated process).
- It runs as its own virtual account, `NT SERVICE\xc-ipc.<name>`, with no
  rights it is not given. `a.runAsLocalSystem()` runs it as LocalSystem
  instead, for a worker that needs the machine's full rights.
- Its executable must be a file only SYSTEM, the Administrators or
  TrustedInstaller may change (under `C:\Program Files`, say); install
  refuses one in a folder others may write.
- It serves every user of the machine, so it is not installed without
  `a.clients(...)`, which says which clients it accepts: for example
  `interactiveUsers()`, `administrators()` or a signer. The worker's own
  `IPC.serve` must state one too. A client must meet both.
- The install is recorded in `%ProgramData%\xc-ipc`, which only SYSTEM and
  the Administrators may write: the executable's path and SHA-256, its
  account and the clients it accepts. The service's environment sets
  `XC_IPC_SERVE`; `a.arguments` are passed to the worker.
- A client finds this user's worker first, then the machine's. The first
  client to find the service stopped starts it; any user logged on at the
  machine may start it.
- `a.restartOnCrash` restarts it a second after a crash, three times a day
  at most. Without it, the next call starts it again. A worker that exits
  for `IPC.exitWhenIdle` tells the system it stopped, which is not a crash.
- Installing again replaces the service. `IPC.uninstall(name)`, by an
  administrator, stops and removes it and its record.
- A [`SharedBuffer`](#sharedbuffer) travels to and from a system worker as
  it does with a worker of this user. Once a client has checked the worker
  it connects to, it adds `PROCESS_DUP_HANDLE` (the right to take handles
  from its process) to its process's access list for the service's account,
  so the worker can open the client's process, duplicate the sections sent
  to it out of it, and duplicate its own sections into it. The right is for
  that process's lifetime. A call with a buffer to an older worker, which
  takes no such handles, fails with `tooLarge` and the sender keeps the
  buffer.

A worker can also be started some other way, for a test:

```sh
set XC_IPC_SERVE=org.example.vault
vaultd.exe
```

- It listens on a message-mode named pipe, `\\.\pipe\xc-ipc\<user SID>\<name>`,
  so one user's names never meet another's. A system worker's is
  `\\.\pipe\xc-ipc\system\<name>`.
- Only the user it runs as (and SYSTEM) may open the pipe, and clients on
  other machines are turned away. A system worker's pipe is owned by the
  service's account, and the users logged on at the machine and the
  Administrators may open it.
- It makes the pipe's first instance so that a pipe another process already
  holds under that name is refused, not shared: the worker says so on its
  error stream and serves no one.
- Each message is one pipe message. A call that wants a reply carries an id
  the reply repeats.
- A worker that exits or crashes during a call fails that call with
  `interrupted`, then the connection's `onInterrupted` runs. The next call
  connects again; if nothing serves the name, it fails with `notInstalled`.
- A call or reply over a side's [limits](#limits) is read and dropped, and
  fails with `tooLarge`; the connection carries on.
- A [`SharedBuffer`](#sharedbuffer) travels as a read-only handle to a section
  of the paging file, duplicated into the receiver's process: the receiver
  maps it read-only. A buffer the sender made goes uncopied, its writable view
  closed by the send. A section cannot be sealed, so any other buffer (one
  the sender received, say) is copied into a section of its own first, and
  nothing the sender keeps can change what the receiver sees. With a system
  worker the client sends the section's handle as it is in its own process
  and the worker duplicates it from there; the worker's own buffers are
  duplicated into the client's process as usual. Both directions use the
  handle the worker opened on the client, which the client's grant lets it
  open for duplicating.
- `IPC.exitWhenIdle(seconds)` works as elsewhere.
- `IPC.status(name)` is `running` while a worker serves the pipe (asked
  without connecting to it, so asking does not keep an idle worker running).
  Otherwise it is `installed` while a worker is recorded and its executable
  is still the one recorded, `workerChanged` when it is not (it is then not
  started), and `notInstalled` otherwise.

Not yet on Windows:

- A worker is not started when the user logs on, only by a client.
- A system worker that runs as its own account reads a client's image as
  that account, so `executableHash`, `installedAt`, `authenticode` and
  `signingCertificate` may refuse a client whose image or folder it cannot
  read; one that runs as LocalSystem can read them all.

### Identity on Windows

Each side names the other's process from the pipe and opens it, keeping the
handle for as long as the connection lasts, so a reused process ID is never
taken for it. Before each call, each side checks that the handle is still the
live process the pipe names. From the process come its user (its token's SID)
and its image. The image is read through a handle that keeps writers out
while it is read.

- The client checks the worker as soon as it connects, before anything is
  sent: the process that made the pipe is the worker.
- The worker checks a client when it connects.
- A system worker's account may not open a user's process by itself. A
  client that connects to a service lets the worker's account open its
  process for taking handles (the right noted for a system-worker
  `SharedBuffer` above), and the worker checks the client through that
  handle. Without the grant (an older client) the worker takes the client's
  user and groups from the client's token, which the pipe gives it at
  identification level only: the worker cannot act as the client. A
  requirement on the client's image (`executableHash`, `installedAt`,
  `authenticode`, `signingCertificate`) refuses a client whose image the
  worker cannot read as its own account, saying why, unless the worker runs
  as LocalSystem.

| Requirement | Met when |
|---|---|
| `sameUser()` | the peer runs as this user |
| `executableHash(sha256)` | the SHA-256 of the peer's image is these 64 hex digits |
| `installedAt(path)` | the peer's image is the file at `path`, and only SYSTEM, the Administrators or TrustedInstaller own or may write that file and every folder above it |
| `authenticode(subject)` | the image's Authenticode signature verifies (`WinVerifyTrust`), and its signer's name is `subject` |
| `signingCertificate(sha256)` | the signature verifies, and the SHA-256 of its signer's certificate is these 64 hex digits |
| `interactiveUsers()` | the peer runs as a user logged on at this machine (the Interactive group; not a network or service logon) |
| `administrators()` | the peer runs as an administrator, elevated |
| `none()`, `and`, `or` | as everywhere |

| Side | Default (`nil`) |
|---|---|
| the client, of the worker | the executable `IPC.install` recorded (its SHA-256); with no record, a program of this user's |
| the client, of a system worker | the service's account (the pipe's owner: the virtual account's SID, or SYSTEM's) and the executable recorded; with no record only administrators can write, the connection fails and asks for a requirement |
| the worker, of its clients | a program of this user's |
| a system worker, of its clients | none: it serves no one until it states one |

A requirement Windows cannot check, such as `team` or `cdhash`, refuses the
peer with the reason, never ignored. A client a worker refuses gets
`authenticationFailed` ("the worker refused this program"), and the worker
writes why on its error stream.

## A worker of its own on Android

On Android a worker is another APK's bound `<service>`, and calls cross
between the apps over Binder. The worker program serves its protocol as
elsewhere; build its APK with `--ipc-service <package>`, naming its own
package (which must equal `--bundle-id`):

```sh
xcc -A android --emit-apk --bundle-id org.example.vault \
    --ipc-service org.example.vault -o vault.apk vaultworker.xc
```

The manifest declares a signature-protected permission
`<package>.XC_IPC` and an exported `org.compile_xc.XcIPCService` that requires
it. A fixed set of Java classes rides in the APK (`classes.dex`, or
`classes2.dex` beside a `--with-dex` one): when a client binds, the service
loads the app's library and runs the program's `main` in the service process,
where `Vault.serve` makes the Binder the service hands back.

A client APK is built with `--ipc-peer <worker-package>`:

```sh
xcc -A android --emit-apk --bundle-id org.example.client \
    --ipc-peer org.example.vault -o client.apk client.xc
```

Its manifest asks for `<worker-package>.XC_IPC` and declares `<queries>` for
the worker package. It connects with the worker's package as the name:

```c
auto v = Vault.connect(String.withCString("org.example.vault"), nil);
```

### One APK, serving its own package

An app can serve its own protocol from a service in another process of the
same APK. Build one APK with both options naming its own package:

```sh
xcc -A android --emit-apk --bundle-id org.example.vault \
    --ipc-service org.example.vault --ipc-peer org.example.vault \
    -o vault.apk vault.xc
```

The service is declared with `android:process=":ipc"`, so the service's
process and the activity's process each run the program's `main`: the
service's process has `XC_IPC_SERVICE=1` in its environment, as a Windows
service does, and the activity's does not. `main` serves in the former and
connects with its own package as the name in the latter. The signing checks
are as for two APKs; the app binds to its own service under its own
certificate.

- Both sides use the Binder NDK (`libbinder_ndk.so`, API 29). The two
  `--ipc-*` options set the APK's `minSdkVersion` to 29 and refuse a lower
  `--min-sdk`; `--min-sdk` sets another value. The client is normally
  started as its activity; the worker's service starts on the first bind.
- Each message is one Binder transaction: the parcel holds the encoded call
  and any `SharedBuffer` descriptors. A call with a reply waits for its
  transaction; a call without a reply block returns once the worker has
  queued it, and calls keep their order.
- The service's signature permission lets only an app signed with the
  worker's certificate bind. Each side also checks the other's signing
  certificate; the default requirement (`nil`) on both sides is the same
  signing certificate. `none()`, `sameUser()`, `signingCertificate(sha256)`,
  `and` and `or` are available; any other requirement refuses the peer with
  the reason (the client gets `authenticationFailed`).
- A worker that exits or crashes during a call fails that call with
  `interrupted`; the next call binds again, and starts the service again if
  the system has not.
- `IPC.install` and `IPC.uninstall` throw `notInstalled`: the worker is
  installed as its APK. `IPC.status(name)` is `running` for a name this
  process serves and `notInstalled` otherwise.

### Identity on Android

The signature permission on the service is the system's check on who may
bind; the connection adds the program's own requirements on top.

| Requirement | Met when |
|---|---|
| `sameUser()` | the peer runs as this app's Android user |
| `signingCertificate(sha256)` | the SHA-256 of the peer's signing certificate (per package, or per calling UID at the worker) is these 64 hex digits |
| `none()`, `and`, `or` | as everywhere |

| Side | Default (`nil`) |
|---|---|
| the client, of the worker | the worker's package has this client's signing certificate |
| the worker, of its clients | the calling UID has this worker's signing certificate |

A requirement Android cannot check, such as `team` or `cdhash`, refuses the
peer with the reason, never ignored. A client the worker refuses gets
`authenticationFailed` ("the worker refused this program").

## A worker in an app extension on iOS

iOS runs no daemons, so a worker there is an app extension: an `.appex`
inside the app's `PlugIns/`, which the system starts for its extension point.
Build the app with `--app-extension <name>=<worker>`:

```sh
xcc -A ios --emit-app --bundle-id org.example.vault \
    --app-extension org.example.vault=vaultd -o Vault.app vault.xc
```

`vaultd` is the worker program. xcc puts it in
`Vault.app/PlugIns/vaultd.appex/` with an `Info.plist` naming the extension
(`CFBundlePackageType` `XPC!`, `CFBundleIdentifier` `<app-id>.vaultd`,
`XCIPCServiceName` the service it serves, and the `NSExtension`
declaration), and seals and signs the extension as its own bundle, ad hoc
unless `--sign`. The app is sealed with the extension's files included.

The extension's executable is the worker's `main`. `serve(name)` listens when
the running process is the appex whose `Info.plist` names `name` (or when
`XC_IPC_SERVE` is set to it, for a test or another launcher); a program that
is not that extension serves in its own process, as before. The worker
listens at `xc-ipc/<name>.sock` in the container of the app group the process
is entitled to (`com.apple.security.application-groups`, its first group):
the directory made 0700, the socket 0600. `XC_IPC_DIR` names the directory
instead. The sandbox lets only the app group's processes reach that
container. A client connects with the worker's name:

```c
auto v = Vault.connect(String.withCString("org.example.vault"), nil);
```

- iOS starts no worker on demand: the system starts the extension for its
  extension point, and a connect with no worker running fails with
  `notInstalled`. A worker that exits or crashes fails calls in flight with
  `interrupted`; the next call connects again.
- Each message is one `IPCMessage`; a `SharedBuffer` travels as a POSIX
  shared memory descriptor with the message (`SCM_RIGHTS`), mapped read-only
  at the receiver, and a received buffer sent on is the same region. A
  secret buffer's pages are locked at both ends and wiped when let go.
- `IPC.install(a)` succeeds when the running app's `PlugIns/` carries the
  extension serving `a.name` (it is installed with its app); otherwise it
  throws `notInstalled`. `IPC.uninstall` throws `notInstalled`: an extension
  is removed with its app. `IPC.status(name)` is `running` when a worker
  answers on the socket (it connects and closes at once, so the worker's
  `onClientGone` runs for it), else `notInstalled`.
- `IPC.exitWhenIdle(seconds)` works as on Unix.

The appex carries no Objective-C principal class: the extension's executable
is the worker's own `main`, and an extension point that needs a principal
class is not provided by xcc yet.

### Identity on iOS

Each side is checked from the audit token the kernel gives for the socket's
peer (`LOCAL_PEERTOKEN`), through Security's `SecTask`: what the system's
code signing says the peer is. The default both ways is the same app group.

| Requirement | Met when |
|---|---|
| `entitlement(name)` | the peer's code signature carries the entitlement `name` (and not `false`) |
| `signingIdentity(id)` | the peer's signing identifier is `id` |
| `team(id)` | the peer's `com.apple.developer.team-identifier` entitlement is `id` |
| `sameUser()` | the peer runs as this process's user |
| `none()`, `and`, `or` | as everywhere |

| Side | Default (`nil`) |
|---|---|
| the client, of the worker | the worker is entitled to this app's app group |
| the worker, of its clients | the client is entitled to the same app group |

A process with no app group (with `XC_IPC_DIR` set) falls back to `sameUser()`
both ways. A requirement iOS cannot check, such as `cdhash`, `publisher`,
`authenticode`, `executableHash`, `installedAt` or `signingCertificate`,
refuses the peer with the reason, never ignored. A client a worker refuses
gets `authenticationFailed` ("the worker refused this program").

## A worker on the web

On wasm32 the worker runs as its own program too, a Web Worker started by
the page with the first call. It serves its protocol and runs its main
[`RunLoop`](/compiler/api/runloop/), as on macOS and Linux. The page is the
broker: it owns the services, the connections (a `MessageChannel` pair each,
`postMessage` with transferable `ArrayBuffer`s), the start and stop of the
workers, and reads and writes each program's memory. The wasm32 runtime
ships it as `xcipc-page.js`; copy it beside the page.

The page must be cross-origin isolated — the broker shares memory with its
programs — so serve it with

```
Cross-Origin-Opener-Policy: same-origin
Cross-Origin-Embedder-Policy: require-corp
```

and include the broker and set the page's configuration before the program's
script:

```html
<script src="xcipc-page.js"></script>
<script>
globalThis.xccConfig = { runLoop: "worker", ipc: "host", ipcScript: "vaultd.js.js", ipcArgv: ["vault"] };
</script>
<script src="vaultd.js.js"></script>
```

The page's program runs in a Web Worker of its own (the page thread cannot
block), as a client of the broker. `ipcScript` is the URL of the program's
loader, whose SHA-256 the broker reports as this program's identity;
`ipcArgv` are the program's arguments. A page that is not cross-origin
isolated is refused with the two headers named; a worker in the program's own
process works without them.

The application installs the worker once, then connects as on macOS and
Linux:

```c
IPCService* a = IPCService.make(String.withCString("org.example.vault"),
                                String.withCString("/vaultd.js.js"));
IPC.install(a);                                          // throws an IPCError
auto v = Vault.connect(String.withCString("org.example.vault"), nil);
```

- On the web `a.executable` is the worker script's URL: a path on this
  origin (`/vaultd.js.js`) or an absolute URL on this origin. The broker
  fetches it, hashes it, and records the name, URL and SHA-256 in the page
  origin's storage (`localStorage`). An earlier install is replaced and its
  worker stopped; installing again is how a new script is taken up.
- `a.integrity` is optional: an SRI integrity value, `sha256-<base64>`, set
  at build time with `IPCService.withIntegrity`. When present it is the
  stronger check and wins: the browser checks the fetched script against it
  at install and at every start, and the hash it names is the one recorded.
  Without one, the hash of the script fetched at install is recorded, and
  the script fetched at every start must hash the same.
- `a.arguments` and `IPCScope.system()` are refused with the reason: a
  worker on the web takes no arguments, and a page has no system scope.
- `IPC.uninstall(name)` removes the record and stops the worker the broker
  started for it, and nothing else.
- `IPC.status(name)` is `running` while the worker program is alive,
  `installed` while only its record is, and `notInstalled` otherwise.
- On demand: the first connect to an installed name with no worker running
  starts it, and a worker that exited is started again on the next call.
  With `a.restartOnCrash` the broker starts a worker that crashed in a call
  (a non-zero exit) again while clients remain connected, at most 5 times
  in 60 s; a worker that exits cleanly, or for `exitWhenIdle`, is taken up
  by the next connect.
- A connect to an installed worker whose script at its URL changed since
  the install fails with `authenticationFailed` ("the worker's script
  changed since it was installed; install it again"): the broker does not
  start a script that does not match the record.
- A worker from another origin is an iframe, not an install: a page on that
  origin includes `xcipc-page.js` and calls `xccIpcHost.serveParent()`, and
  the application's page declares it for the broker with
  `xccIpcHost.declare({ service, url, kind: "iframe", worker: "vaultd.js.js", argv, hash })`.
  `url` is the page on that origin, `worker` the worker program's loader
  relative to it, and the iframe's broker runs the worker and is its broker.
  A `SharedArrayBuffer` cannot cross origins, so a connection to a worker on
  another origin carries its buffers as transferred `ArrayBuffer`s.
- On the web a [`SharedBuffer`](#sharedbuffer) is a transferred
  `ArrayBuffer`: the sender's buffer is detached by the browser and the
  receiver owns it; nothing is shared.
- `IPC.exitWhenIdle(seconds)` works as on Unix.

### Identity on the web

A program's identity is its origin and the SHA-256 of its script. The
worker's origin is its script URL's; its hash is its script's SHA-256 as the
broker fetched and checked it.

| Requirement | Met when |
|---|---|
| `sameOrigin()` | the peer's origin is the page's origin |
| `executableHash(sha256)` | the peer's script's SHA-256 is these 64 hex digits |
| `none()`, `and`, `or` | as everywhere |

| Side | Default (`nil`) |
|---|---|
| the client, of the worker | the script `IPC.install` recorded (its SHA-256), on this origin; with no record, the same origin |
| the worker, of its clients | the same origin |

A requirement the web cannot check, such as `team` or `cdhash`, refuses the
peer with the reason, never ignored.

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
| `tooLarge()` | a call or a reply was over a [limit](#limits); the connection stays usable |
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
`signingIdentity(id)`, `entitlement(name)`, `cdhash(hex)`,
`authenticode(subject)`, `signingCertificate(sha256)`, `installedAt(path)`,
`executableHash(sha256)`, `interactiveUsers()`, `administrators()`,
`publisher(keyId)`, `sameOrigin()`, combined with
`and` and `or`. `nil` means the platform's default ([macOS](#identity),
[Linux](#identity-on-linux), [Android](#identity-on-android),
[iOS](#identity-on-ios), [the web](#identity-on-the-web), Windows). The transports between processes
check them; in one process both sides are the same program.

`cdhash(hex)` is macOS's: exactly the code whose code directory hash is the 40
hex digits `codesign -dvvv` prints after `CDHash=`. `publisher(keyId)` takes
the 64 hex digits of a bundle key's id (the manifest's `publisher.keyId`, the
SHA-256 of the key); on macOS one requirement may name one key.

### install
```c
static void install(IPCService* a) throws
static void uninstall(String* name) throws
```
Install a worker, or remove it (macOS, Linux, Windows and
[the web](#a-worker-on-the-web); on iOS the worker is its app's
[app extension](#a-worker-in-an-app-extension-on-ios), so `install` succeeds
when the app's `PlugIns/` carries the extension serving the name and throws
`notInstalled` otherwise, and `uninstall` throws `notInstalled`; on Android
the worker is its APK's `<service>`, so installing one throws `notInstalled`;
elsewhere they throw `notInstalled`).
`IPCService.make(name, executable)` takes an absolute path to a signed
executable (xcc signs what it links); in an app that carries the service's
plist, the plist names the worker instead; on the web, the worker script's
URL. `scope(IPCScope.user())`, the default, or `scope(IPCScope.system())`
says whose service it is, `withIntegrity(sri)` sets the worker script's SRI
value (the web), `clients(requirement)` the clients a system worker accepts
and `runAsLocalSystem()` runs one as LocalSystem (Windows; see
[a worker of its own on Windows](#a-worker-of-its-own-on-windows)); all
return the service, so they chain. `arguments` and `restartOnCrash` are
service fields.

### status
```c
static i32 status(String* name)
static bool openApprovalSettings(void)
```
One of `IPCStatus`'s values; `IPCStatus.name(status)` spells it.

| Status | Meaning |
|---|---|
| `notInstalled()` | nothing is installed for `name`, and this process does not serve it |
| `installed()` | installed; the system starts the worker with the first message |
| `running()` | the worker's process is running, or this process serves `name` |
| `needsApproval()` | installed, but the user has turned it off; `openApprovalSettings()` opens the page where they can turn it on again |
| `workerChanged()` | on Windows, installed, but the executable at the recorded path is no longer the one installed; it is not started |

On Linux, `running` and `installed` come from systemd's
[user service](#a-worker-of-its-own-on-linux), and on Windows from the
[record and the pipe](#a-worker-of-its-own-on-windows); on the web, from the worker the page's broker
started and the record `IPC.install` made
([the web](#a-worker-on-the-web)); on iOS, from a worker that answers on the
socket ([the app extension](#a-worker-in-an-app-extension-on-ios)). On
Android, and elsewhere than macOS, Linux, Windows, iOS and the web, only a
name served in this process is `running`; everything else is
`notInstalled`. `openApprovalSettings()` returns false except on macOS.

### SharedBuffer
```c
static SharedBuffer* withLength(u64 n)
u8* bytes(void)
u64 length(void)
bool isReadOnly(void)
SharedBuffer* copy(void)
SharedBuffer* mutableCopy(void)
```
A region of `n` bytes, page-aligned and zero-filled; empty when the system has
no memory for it. `mutableCopy()` is `copy()`. See [SharedBuffer](#sharedbuffer).

### currentPeer
```c
static IPCClient* currentPeer(void)
```
In the worker, inside an implementation's method: the client whose call it
is, the same `IPCClient` that [`onClientGone`](#onclientgone) later names. It is
set from the start of the method until it returns, and is null outside a call;
keep it in a variable to use it in a reply sent later. `pid()` is its process.
On Linux and macOS `euid()` is its user; on Windows `sid()` is, as a SID
string (`S-1-5-21-…`).

### exitWhenIdle
```c
static void exitWhenIdle(u32 seconds)
```
In a worker the system started on demand: exit once no client has been
connected, and no call or `onClientGone` block has been left to run, for
`seconds`. The next client's first message starts it again. 0, the default,
never exits. A program that serves only in its own process never exits for
this. macOS and Linux.

### limits
```c
CoderLimits* limits(void)                    // IPCConnection, in the client
static CoderLimits* limits(String* name)     // IPC, in the worker, after serve
```
What a message may hold, as [`CoderLimits`](/compiler/api/coder/#coderlimits)
(16 MiB, 100 000 objects, nesting 64, 1 000 000 items in a collection, by
default). Set a field to change it. Each side holds its own:

- a call larger than the client's `maxBytes` fails with `tooLarge` and is not
  sent; its `SharedBuffer`s stay with the sender;
- a reply over the client's limits fails its call with `tooLarge`;
- a call over the worker's limits fails with `tooLarge`, and the
  implementation never sees it;
- a reply larger than the worker's `maxBytes` is not sent; the call fails with
  `tooLarge`.

The connection and the worker carry on. A `SharedBuffer`'s bytes travel beside
the message, so they do not count towards `maxBytes`.

### connection
```c
static IPCConnection* connection(Object* proxy)
```
The connection behind a proxy: `setDefaultTimeout(ms)`,
`onInvalidated(block)`, `onInterrupted(block)`, `invalidate()`, `peerMajor()`,
`peerMinor()`, `limits()`.

`onInterrupted` runs on the main run loop when the worker exits or crashes,
after the calls that were in flight have failed with `interrupted`. The
connection stays usable: the next call reaches a new worker. `onInvalidated`
runs once the connection is finished.

### onClientGone
```c
static void onClientGone(String* name, block f void(IPCClient* c))
```
In the worker: run `f` when a client of `name` goes away, because its
connection closed or its process exited. It runs on the worker's queue, after
any of that client's calls still queued. Call it after `serve`. An `IPCClient`
has `id()` (unique in the worker while it runs), `pid()` (0 for a client in the
same process) and `euid()`.
