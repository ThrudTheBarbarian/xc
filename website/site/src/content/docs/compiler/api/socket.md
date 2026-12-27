---
title: Socket
description: "A TCP connection with the same calls on every hosted target: connect by name, write, and read what has arrived without blocking. Unix-domain sockets between processes on one machine."
---

`Socket` is a TCP connection with the same calls on macOS, iOS, Android, Linux
and Windows. On Linux, Android and macOS it is also a
[Unix-domain socket](#unix-domain-sockets) between processes on one machine,
which can carry open descriptors and says which process is at the other end.

```c
#import "Socket.xc"        // not in the Foundation umbrella: import it by name
```

## Overview

```c
try
    {
    Socket* s = Socket.connect(String.withCString("localhost"), 7070);
    s.writeString(String.withCString("hello\n"));
    s.waitReadable(1000);                 // up to a second for a reply
    Data* reply = s.readAvailable(4096);
    s.close();
    }
catch (SocketError e)
    {
    Stdio.printf("%s\n", e.message().cString());   // cannot connect to localhost:7070
    }
```

It hides what differs between the hosts: Winsock's start-up, `SOCKET` and
`closesocket` on Windows, the two `addrinfo` layouts, and `SIGPIPE` from a peer
that went away. The address comes from `getaddrinfo`, IPv4 or IPv6.

**Reading never blocks.** [`read`](#read) and [`readAvailable`](#readavailable)
return what has arrived, so a client can poll from a timer and the
[run loop](/compiler/api/runloop/) keeps turning; [`waitReadable`](#waitreadable)
blocks for as long as the caller chooses. A connection that fails, or that the
peer closes, is closed here, and reads then report it.

[`Http`](/compiler/api/http/) speaks HTTP over the same declarations.
[`WebSocket`](/compiler/api/websocket/) runs the WebSocket protocol over a
Socket, as a client or a server.

:::note[Availability]
arm64 (macOS, iOS, Android), x86_64 and win64 have TCP. On wasm32, arm9 and
m68k the file compiles, so a program can import it everywhere, and
[`connect`](#connect) and the listeners throw `no TCP sockets on this
platform`. Not on xt6502.

Unix-domain sockets are on Linux, Android and macOS. Elsewhere
[`connectUnix`](#connectunix) and [`listenUnix`](#listenunix) throw `no
Unix-domain sockets on this platform`.
:::

## Topics

**Connecting** · [connect](#connect) · [isOpen](#isopen) · [close](#close)

**Serving** · [listen](#listen) · [listenLoopback](#listenloopback) · [localPort](#localport) · [accept](#accept)

**Writing** · [write](#write) · [writeData](#writedata) · [writeString](#writestring)

**Reading** · [waitReadable](#waitreadable) · [read](#read) · [readAvailable](#readavailable)

**Unix-domain sockets** · [connectUnix](#connectunix) · [listenUnix](#listenunix) · [writeWithFds](#writewithfds) · [readWithFds](#readwithfds) · [peer](#peer) · [passCredentials](#passcredentials) · [readCredited](#readcredited) · [SocketPeer](#socketpeer)

**Errors** · [SocketError](#socketerror)

---

## Connecting

### connect
```c
static Socket* connect(String* host, u16 port) throws
```
A connection to `host:port` (a name or a numeric address, IPv4 or IPv6),
blocking until it is made or refused. Throws a [`SocketError`](#socketerror)
saying why when it cannot be.

### isOpen
```c
bool isOpen(void)
```

### close
```c
void close(void)
```
A socket is also closed when it is freed.

[↑ Topics](#topics)

---

## Serving

### listen
```c
static Socket* listen(u16 port) throws
```
A listening socket on every IPv4 address, port `port`. The address can be
bound again at once, so a restarted server gets its port back. Throws a
[`SocketError`](#socketerror) saying why when it cannot be.

### listenLoopback
```c
static Socket* listenLoopback(u16 port) throws
```
A listening socket on `127.0.0.1` only, so nothing off this machine can
connect. Port 0 asks the system for a free port, and [`localPort`](#localport)
says which one it gave. This is the listener a native app's sign-in needs for
its browser redirect ([RFC 8252](https://www.rfc-editor.org/rfc/rfc8252)
§7.3, §8.3):

```c
Socket* server = Socket.listenLoopback(0);
String* redirect = String.withFormat("http://127.0.0.1:%d/callback",
                                     (i32)server.localPort());
// ... open the browser on the sign-in page with that redirect ...
Socket* c = server.accept(120000);
```

### localPort
```c
u16 localPort(void)
```
The local port this socket is bound to: a listener's port, or a connection's
own end. 0 when it is closed.

### accept
```c
Socket* accept(i32 ms)
```
The next connection to a listening socket, waiting up to `ms` milliseconds for
one (-1: as long as it takes). Null when none came in time.

[↑ Topics](#topics)

## Writing

### write
```c
bool write(u8* p, u32 n)
```
Sends every byte; false when the connection has gone (it is then closed).

### writeData
```c
bool writeData(Data* d)
```

### writeString
```c
bool writeString(String* s)
```
The String's UTF-8 bytes, without a terminator.

[↑ Topics](#topics)

## Reading

### waitReadable
```c
bool waitReadable(i32 ms)
```
Waits up to `ms` milliseconds (0: not at all, -1: for as long as it takes) for
something to read, or for the peer to go; true when [`read`](#read) would return
something other than 0.

### read
```c
i32 read(u8* p, u32 cap)
```
What has arrived, without waiting: the number of bytes (up to `cap`), 0 when
nothing has yet, -1 when the peer has closed the connection or it failed (it is
then closed).

### readAvailable
```c
Data* readAvailable(u32 max)
```
The same as [`Data`](/compiler/api/data/): empty when nothing has arrived, null
when the connection is closed.

[↑ Topics](#topics)

## Unix-domain sockets

```c
Socket* l = Socket.listenUnix(String.withCString("/run/user/1000/demo.sock"));
Socket* a = l.accept(-1);
SocketPeer* who = a.peer();          // the process and user that connected
```

A stream socket at a path, between processes on this machine. The kernel says
who the peer is ([`peer`](#peer)), and open descriptors can travel with the
bytes ([`writeWithFds`](#writewithfds), [`readWithFds`](#readwithfds)). These
sockets are close-on-exec, so a program they start does not inherit them.

A listener's socket file is made 0600 after it is bound. The directory it is in
decides who can reach it at all, so make that 0700 when only this user should.
A socket file left by a listener that has gone makes [`listenUnix`](#listenunix)
fail: remove it first (connecting to it fails when nobody listens).

### connectUnix
```c
static Socket* connectUnix(String* path) throws
```
A connection to the socket at `path`. Throws a [`SocketError`](#socketerror):
`cannot connect to the socket …` when nothing listens there, or `a Unix socket
path is 1 to 107 bytes` (103 on macOS).

### listenUnix
```c
static Socket* listenUnix(String* path) throws
```
A socket listening at `path`, its file made 0600; [`accept`](#accept) takes the
connections. Throws `cannot listen on …` when a file is already there or its
directory is missing.

### writeWithFds
```c
bool writeWithFds(u8* p, u32 n, i32* fds, u32 nfds)
```
Sends every byte, the descriptors `fds[0 .. nfds)` going with the first ones
(at most 16). The peer gets its own copies, and these stay open here. `n` must
be at least 1. False when the connection has gone (it is then closed), for too
many descriptors, or on a TCP connection.

### readWithFds
```c
i32 readWithFds(u8* p, u32 cap, i32* fds, u32 maxFds, u32* nfds)
```
As [`read`](#read), also taking the descriptors that came with these bytes: up
to `maxFds` of them into `fds` and their count into `nfds[0]` (any beyond
`maxFds` are closed). They belong to this process and are close-on-exec: close
them when done. A message whose descriptors did not all fit closes the
connection and returns -1.

### peer
```c
SocketPeer* peer(void)
```
Who is at the other end of a Unix-domain connection, from the kernel: the
process that connected, or for the connecting side the one that called
`listen`. Null for a TCP connection, a closed one, or where it cannot be asked.

### passCredentials
```c
void passCredentials(void)
```
Linux: has the kernel say who wrote what arrives on this connection
(`SO_PASSCRED`, and `SO_PASSPIDFD` from Linux 6.5), for
[`readCredited`](#readcredited). Call it before the peer writes.
[`peer`](#peer) names the process that called `listen`, which for a socket
systemd made is systemd; this names the process that wrote the bytes.

### readCredited
```c
i32 readCredited(u8* p, u32 cap)
SocketPeer* sender(void)
```
As [`read`](#read), also noting who wrote the first of these bytes, as the
kernel recorded it (Linux, after [`passCredentials`](#passcredentials)).
`sender()` then returns a [`SocketPeer`](#socketpeer) with their process, user
and group, and a pidfd where the kernel sent one. It is null when nothing came
with those bytes, before any `readCredited`, and off Linux.

### SocketPeer
```c
class SocketPeer
i32 pid(void)
u32 uid(void)
u32 gid(void)
i32 pidfd(void)
```
The peer's process ID and effective user and group IDs, as the kernel recorded
them when the connection was made.

`pidfd` is a Linux pidfd for the peer's process, or -1 where there is none
(macOS, or a Linux kernel before 5.3). On Linux 6.5 and later it
comes from `SO_PEERPIDFD` and names the very process that connected. On older
kernels it is opened by pid afterwards, and kept only while the connection is
not hung up. A peer that had exited, its pid then reused, would show as gone.
The pidfd belongs to the `SocketPeer` and is closed with it.

[↑ Topics](#topics)

## Errors

### SocketError
```c
class SocketError <Error>
String* message(void)
```
What [`connect`](#connect) throws: `cannot resolve the host '…'`,
`cannot connect to host:port`, or `no TCP sockets on this platform`; and what
[`connectUnix`](#connectunix) and [`listenUnix`](#listenunix) throw.

[↑ Topics](#topics)
