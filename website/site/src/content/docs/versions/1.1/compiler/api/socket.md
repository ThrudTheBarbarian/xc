---
title: Socket
description: "A TCP connection with the same calls on every hosted target: connect by name, write, and read what has arrived without blocking."
slug: versions/1.1/compiler/api/socket
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

`Socket` is a TCP connection with the same calls on macOS, iOS, Android, Linux
and Windows.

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
[run loop](/versions/1.1/compiler/api/runloop/) keeps turning; [`waitReadable`](#waitreadable)
blocks for as long as the caller chooses. A connection that fails, or that the
peer closes, is closed here, and reads then report it.

[`Http`](/versions/1.1/compiler/api/http/) speaks HTTP over the same declarations.
[`WebSocket`](/versions/1.1/compiler/api/websocket/) runs the WebSocket protocol over a
Socket, as a client or a server.

:::note[Availability]
arm64 (macOS, iOS, Android), x86_64 and win64 have TCP. On wasm32, arm9 and
m68k the file compiles, so a program can import it everywhere, and
[`connect`](#connect) and the listeners throw `no TCP sockets on this
platform`. Not on xt6502.
:::

## Topics

**Connecting** · [connect](#connect) · [isOpen](#isopen) · [close](#close)

**Serving** · [listen](#listen) · [listenLoopback](#listenloopback) · [localPort](#localport) · [accept](#accept)

**Writing** · [write](#write) · [writeData](#writedata) · [writeString](#writestring)

**Reading** · [waitReadable](#waitreadable) · [read](#read) · [readAvailable](#readavailable)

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
The same as [`Data`](/versions/1.1/compiler/api/data/): empty when nothing has arrived, null
when the connection is closed.

[↑ Topics](#topics)

## Errors

### SocketError
```c
class SocketError <Error>
String* message(void)
```
What [`connect`](#connect) throws: `cannot resolve the host '…'`,
`cannot connect to host:port`, or `no TCP sockets on this platform`.

[↑ Topics](#topics)
