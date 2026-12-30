---
title: UdpSocket
description: "UDP datagrams over IPv4 and IPv6: bind, send and receive with the peer address, multicast join and leave, TTL, and the run loop through FdWatch."
---

A `UdpSocket` sends and receives UDP datagrams: one message goes out with
`send` or `sendTo`, and one datagram comes in with `receive` or
`receiveWithin`, with the sender's address and port in a `UdpPeer`. A socket
is IPv4 or IPv6. Reads never block unless asked to, so a UI program can keep
its network on the main thread with [`FdWatch`](/compiler/api/fdwatch/), as
it does for [`Socket`](/compiler/api/socket/).

```c
#import "UdpSocket.xc"
```

## Overview

```c
// A NAT hole-punch pattern on loopback: two sockets, each sending to the
// other's address before either has received anything, then replying to
// the peer a datagram came from.
UdpSocket* a = UdpSocket.bindLoopback(0);
UdpSocket* b = UdpSocket.bindLoopback(0);
a.sendString(String.withCString("ping"), String.withCString("127.0.0.1"), b.localPort());
b.sendString(String.withCString("ping"), String.withCString("127.0.0.1"), a.localPort());

UdpPeer* from = new UdpPeer();
u8 buf[1500];
i32 n = b.receiveWithin(1000, &buf[0], 1500, from);   // the datagram, or -1
b.sendTo(from, &buf[0], n);                            // back to a
```

On the run loop:

```c
FdWatch* w = FdWatch.watch(RunLoop.main(), s.fd(), FD_READABLE,
                           block void(u32 ready) {
    u8 buf[1500];
    UdpPeer* from = new UdpPeer();
    i32 n = s.receive(&buf[0], 1500, from);
    …
});
…
w.cancel();          // before s.close()
```

IPv4 and IPv6 are separate sockets. `bindV6` and `bindV6Loopback` open an
IPv6-only socket (`IPV6_V6ONLY`), so an IPv6 socket does not also take IPv4
traffic. Host addresses, multicast groups and IPv4 interfaces are text
(`"127.0.0.1"`, `"::1"`, `"224.0.0.251"`, `"ff02::1"`); an IPv6 interface
is its name (`"lo0"`, `"en0"`, `"eth0"`) or its index.

A datagram longer than the receive buffer is cut to the buffer's length.
An empty datagram is a length of 0, which is not "none": -1 means none
arrived.

UdpSocket is available on macOS, iOS, Android, Linux and Windows. On wasm32,
arm9 and m68k the file compiles and `open` throws "no UDP sockets on this
platform". Not on xt6502.

## Topics

[bind](#bind) · [bindLoopback](#bindloopback) · [bindV6](#bindv6) ·
[bindV6Loopback](#bindv6loopback) · [open](#open) · [bindTo](#bindto) ·
[setReuse](#setreuse) · [isOpen](#isopen) · [fd](#fd) ·
[localPort](#localport) · [send](#send) · [sendTo](#sendto) ·
[sendData](#senddata) · [sendString](#sendstring) ·
[waitReadable](#waitreadable) · [receive](#receive) ·
[receiveWithin](#receivewithin) · [receiveData](#receivedata) ·
[setTtl](#setttl) · [setMulticastLoopback](#setmulticastloopback) ·
[setMulticastInterface](#setmulticastinterface) · [joinGroup](#joingroup) ·
[joinGroupOn](#joingroupon) · [leaveGroup](#leavegroup) ·
[leaveGroupOn](#leavegroupon) · [close](#close) · [UdpPeer](#udppeer) ·
[UdpSocketError](#udpsocketerror)

## Creating

### bind

```c
static UdpSocket* bind(u16 port) throws
```

A socket bound to `port` on every IPv4 interface (0.0.0.0). Port 0 asks the
system for a free port: [`localPort`](#localport) says which it gave. Throws
a [`UdpSocketError`](#udpsocketerror) saying why when it cannot be bound.

### bindLoopback

```c
static UdpSocket* bindLoopback(u16 port) throws
```

As `bind`, on 127.0.0.1 only: nothing off this machine reaches it.

### bindV6

```c
static UdpSocket* bindV6(u16 port) throws
```

As `bind`, IPv6: every IPv6 address (::), IPv6 only.

### bindV6Loopback

```c
static UdpSocket* bindV6Loopback(u16 port) throws
```

As `bindV6`, on ::1 only.

### open

```c
static UdpSocket* open(bool ipv6) throws
```

An unbound socket: `false` for IPv4, `true` for IPv6 (IPv6 only). For
options that must be set before binding ([`setReuse`](#setreuse)), then
[`bindTo`](#bindto). Throws a [`UdpSocketError`](#udpsocketerror) saying why
when it cannot be made.

### bindTo

```c
void bindTo(String* host, u16 port) throws
```

Binds this socket (from `open`) to a local address and port: `host` is a
local address of the socket's family, numeric or a name; `""` is every
address of the family (0.0.0.0 or ::). Port 0 asks the system for a free
port. Throws a [`UdpSocketError`](#udpsocketerror) saying why when it cannot
be bound.

### setReuse

```c
void setReuse(bool on)
```

Before `bindTo`: let several sockets hold the same port — a multicast
listener shared between processes, or a server restarted while its port is
still in use. Sets `SO_REUSEADDR`, and `SO_REUSEPORT` where it is a separate
option.

## State

### isOpen

```c
bool isOpen(void)
```

True until [`close`](#close).

### fd

```c
i64 fd(void)
```

The host's descriptor (a `SOCKET` on Windows), for [`FdWatch`](/compiler/api/fdwatch/)
and any layer over the socket; -1 when closed.

### localPort

```c
u16 localPort(void)
```

The local port this socket is bound to, or 0 when it is closed or not bound.

## Sending

### send

```c
bool send(u8* p, u32 n, String* host, u16 port)
```

One datagram of `n` bytes to `host:port`: a name or a numeric address of
the socket's family. True when it was sent whole.

### sendTo

```c
bool sendTo(UdpPeer* peer, u8* p, u32 n)
```

One datagram to the peer a datagram came from (`receive`'s `from`), with no
address lookup. True when it was sent whole.

### sendData

```c
bool sendData(Data* d, String* host, u16 port)
```

The Data's bytes as one datagram.

### sendString

```c
bool sendString(String* s, String* host, u16 port)
```

The String's UTF-8 bytes, without a terminator, as one datagram.

## Receiving

### waitReadable

```c
bool waitReadable(i32 ms)
```

Waits up to `ms` milliseconds (0: not at all, -1: for as long as it takes)
for a datagram to be waiting or an error; true when [`receive`](#receive)
would answer with a datagram or an error.

### receive

```c
i32 receive(u8* p, u32 cap, UdpPeer* from)
```

One datagram that has arrived, without waiting: its length (at most `cap`;
0 is a valid empty datagram), or -1 when none has arrived. A datagram
longer than `cap` is cut to `cap` bytes. `from`, when not null, is filled
with the sender's address and port.

### receiveWithin

```c
i32 receiveWithin(i32 ms, u8* p, u32 cap, UdpPeer* from)
```

As `receive`, waiting up to `ms` milliseconds first (0: not at all, -1: for
as long as it takes).

### receiveData

```c
Data* receiveData(u32 max, UdpPeer* from, i32 ms)
```

One datagram as [`Data`](/compiler/api/data/), waiting up to `ms`
milliseconds (0: not at all, -1: for as long as it takes): at most `max`
bytes of it. Null when none came in time; an empty `Data` for an empty
datagram.

## Options

### setTtl

```c
bool setTtl(i32 ttl)
```

The time-to-live (hop limit) of datagrams sent from here, unicast and
multicast: 1 to 255. False when refused.

### setMulticastLoopback

```c
bool setMulticastLoopback(bool on)
```

Whether a multicast datagram sent from here is also delivered to this
machine's listeners (on by default).

### setMulticastInterface

```c
bool setMulticastInterface(String* iface)
```

The interface outgoing multicast datagrams leave by: an IPv4 address
(`"127.0.0.1"`) on an IPv4 socket, or an interface name (`"lo0"`, `"en0"`,
`"eth0"`) or index on an IPv6 socket.

## Multicast

### joinGroup

```c
bool joinGroup(String* group)
```

Joins a multicast group (`"224.0.0.251"` for IPv4, `"ff02::1"` for IPv6) on
the default interface for outgoing multicast. False when refused.

### joinGroupOn

```c
bool joinGroupOn(String* group, String* iface)
```

Joins a multicast group on one interface: an IPv4 address of this machine
(`"127.0.0.1"`) for an IPv4 socket, an interface name or index for an IPv6
socket.

### leaveGroup

```c
bool leaveGroup(String* group)
```

Leaves a group joined with `joinGroup`.

### leaveGroupOn

```c
bool leaveGroupOn(String* group, String* iface)
```

Leaves a group joined with `joinGroupOn` on the same interface.

## Closing

### close

```c
void close(void)
```

Closes the socket: `isOpen` is false, `fd` is -1, and later sends and
receives fail. The socket is closed when its object is freed, too.

## UdpPeer

```c
String* host(void)
u16 port(void)
bool isIPv6(void)
```

The address a datagram came from: what `receive` and `receiveWithin` fill
in, and what [`sendTo`](#sendto) replies to. `host()` is the numeric text
(`"127.0.0.1"` or `"::1"`, IPv6 without brackets). Make one with
`new UdpPeer()` and pass it to each receive.

## Errors

### UdpSocketError

```c
class UdpSocketError <Error>
String* message(void)
```

What [`open`](#open), [`bind`](#bind) and [`bindTo`](#bindto) throw:
`no UDP sockets on this platform`, `cannot make a socket`,
`cannot resolve the local address '…'`, `cannot bind the port`, or
`the socket is closed`.
