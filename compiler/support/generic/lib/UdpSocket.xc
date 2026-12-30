// xcc runtime library.
//
// Copyright (C) 2026 ThrudTheBarbarian@compile-xc.org
//
// This file is part of the xcc runtime library: the code that is combined
// with a program when xcc compiles it. It is free software; you can
// redistribute it and/or modify it under the terms of the GNU General
// Public License as published by the Free Software Foundation, either
// version 3 of the License, or (at your option) any later version.
//
// Under Section 7 of GPL version 3, you are granted additional permissions
// described in the GCC Runtime Library Exception, version 3.1, as published
// by the Free Software Foundation -- see COPYING.RUNTIME in this directory's
// parent.
//
// The effect of that exception is the point: a program compiled by xcc
// contains parts of this file, and the exception is what leaves that program
// under whatever licence its author chooses, including a proprietary one.
//
// This file is distributed in the hope that it will be useful, but WITHOUT
// ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or
// FITNESS FOR A PARTICULAR PURPOSE.
// UdpSocket.xc — a UDP socket (datagrams), the same calls on every hosted
// target: IPv4 and IPv6, unicast and multicast, bind/send/receive with the
// peer's address, and on a run loop through FdWatch like Socket.
// ===========================================================================
//
//     UdpSocket* a = UdpSocket.bindLoopback((u16)0);   // 127.0.0.1, a free port
//     UdpSocket* b = UdpSocket.bindLoopback((u16)0);
//     a.send("ping", 4, String.withCString("127.0.0.1"), b.localPort());
//     UdpPeer* from = new UdpPeer();
//     u8 buf[1500];
//     i32 n = b.receiveWithin((i32)1000, &buf[0], (u32)1500, from);
//     // n >= 0: a datagram; it came from from.host():from.port()
//     b.sendTo(from, "pong", 4);
//
// A datagram is one message: receive returns what arrived (0 is a valid
// empty datagram; a datagram longer than the buffer is cut to the buffer's
// size), and -1 when none has arrived. Reading never blocks unless asked
// (receiveWithin's ms; waitReadable), so a UI program reads on its main
// thread with FdWatch:
//
//     FdWatch* w = FdWatch.watch(RunLoop.main(), s.fd(), (u32)FD_READABLE,
//                                block void(u32 ready) { ... s.receive(buf, 1500, from) ... });
//
// IPv4 and IPv6 are separate sockets (bindV6 opens an IPv6-only socket):
// host addresses and multicast groups are text ("127.0.0.1", "::1",
// "224.0.0.251", "ff02::1"), an interface for IPv6 is its name ("lo0",
// "en0", "eth0") or its index.
//
// ── Availability ────────────────────────────────────────────────────────────
//
// arm64 (macOS, iOS, Android), x86_64 and win64. On wasm32, arm9 and m68k
// this file compiles, so a program can import it everywhere, and open throws
// "no UDP sockets on this platform". Not on xt6502.

#if ARCH_6502
#error "UdpSocket: not available on xt6502"
#endif

#import "Foundation.xc"
#import "Error.xc"
#import "Socket.xc"

// AF_INET6 and the socket option numbers differ between the hosts (macOS
// and Windows share them; Linux differs); AF_INET6 is 30 on macOS, 10 on
// Linux and Android, 23 on Windows. The levels: IPPROTO_IP (0) and
// IPPROTO_IPV6 (41) everywhere.
#if OS_windows
#define _UDP_AF_INET6 23
#define _UDP_IP_TTL 4
#define _UDP_IP_MULTICAST_IF 9
#define _UDP_IP_MULTICAST_TTL 10
#define _UDP_IP_MULTICAST_LOOP 11
#define _UDP_IP_ADD_MEMBERSHIP 12
#define _UDP_IP_DROP_MEMBERSHIP 13
#define _UDP_IPV6_UNICAST_HOPS 4
#define _UDP_IPV6_MULTICAST_IF 9
#define _UDP_IPV6_MULTICAST_HOPS 10
#define _UDP_IPV6_MULTICAST_LOOP 11
#define _UDP_IPV6_JOIN_GROUP 12
#define _UDP_IPV6_LEAVE_GROUP 13
#define _UDP_IPV6_V6ONLY 27
#elif ARCH_x86_64 || OS_linux || OS_android
#define _UDP_AF_INET6 10
#define _UDP_IP_TTL 2
#define _UDP_IP_MULTICAST_IF 32
#define _UDP_IP_MULTICAST_TTL 33
#define _UDP_IP_MULTICAST_LOOP 34
#define _UDP_IP_ADD_MEMBERSHIP 35
#define _UDP_IP_DROP_MEMBERSHIP 36
#define _UDP_IPV6_UNICAST_HOPS 16
#define _UDP_IPV6_MULTICAST_IF 17
#define _UDP_IPV6_MULTICAST_HOPS 18
#define _UDP_IPV6_MULTICAST_LOOP 19
#define _UDP_IPV6_JOIN_GROUP 20
#define _UDP_IPV6_LEAVE_GROUP 21
#define _UDP_IPV6_V6ONLY 26
#else
#define _UDP_AF_INET6 30
#define _UDP_IP_TTL 4
#define _UDP_IP_MULTICAST_IF 9
#define _UDP_IP_MULTICAST_TTL 10
#define _UDP_IP_MULTICAST_LOOP 11
#define _UDP_IP_ADD_MEMBERSHIP 12
#define _UDP_IP_DROP_MEMBERSHIP 13
#define _UDP_IPV6_UNICAST_HOPS 4
#define _UDP_IPV6_MULTICAST_IF 9
#define _UDP_IPV6_MULTICAST_HOPS 10
#define _UDP_IPV6_MULTICAST_LOOP 11
#define _UDP_IPV6_JOIN_GROUP 12
#define _UDP_IPV6_LEAVE_GROUP 13
#define _UDP_IPV6_V6ONLY 27
#endif

#if _SOCKET_NO_TCP
#define _UDP_NO_SOCKETS 1
#endif

// A UDP socket error: why open or bindTo failed.
class UdpSocketError <Error>
    {
    String* _message;

    void init(String* message)
        {
        _message = message;
        }

    String* message(void)
        {
        return _message;
        }
    }

// The address a datagram came from: what receive and receiveWithin fill in,
// and what sendTo replies to.
class UdpPeer
    {
    u8 _sa[28];         // sockaddr_in or sockaddr_in6, as the kernel wrote it
    i32 _len;
    i32 _family;        // AF_INET or AF_INET6
    String* _host;      // the numeric text, made on the first host()
    u16 _port;

    void init(void)
        {
        for (u32 i = (u32)0; i < (u32)28; i = i + (u32)1)
            _sa[i] = (u8)0;
        _len = (i32)0;
        _family = (i32)0;
        _host = (String*)0;
        _port = (u16)0;
        }

    // The sender's address as text: "127.0.0.1" or "::1" (IPv6 without
    // brackets), or "" when there is none.
    String* host(void)
        {
        if (_host == (String*)0)
            {
            _host = new String();
#if !_UDP_NO_SOCKETS
            if (_len > (i32)0)
                {
                u8 buf[64];
                for (u32 i = (u32)0; i < (u32)64; i = i + (u32)1)
                    buf[i] = (u8)0;
                u8* src = _family == (i32)_UDP_AF_INET6 ? &_sa[8] : &_sa[4];
#if OS_windows
                if (inet_ntop(_family, src, &buf[0], (u64)64) != (u8*)0)
#else
                if (inet_ntop(_family, src, &buf[0], (u32)64) != (u8*)0)
#endif
                    _host = String.withCString(&buf[0]);
                }
#endif
            }
        return _host;
        }

    // The sender's port.
    u16 port(void)
        {
        return _port;
        }

    // True for an IPv6 sender, false for IPv4.
    bool isIPv6(void)
        {
        return _family == (i32)_UDP_AF_INET6;
        }

    // Kept from the kernel's sockaddr: the family and port at the same
    // offsets on every host (sa[2], sa[3] the port, big-endian).
    void _set(u8* sa, i32 len)
        {
        if (len < (i32)0)
            len = (i32)0;
        if (len > (i32)28)
            len = (i32)28;
        for (u32 i = (u32)0; i < (u32)28; i = i + (u32)1)
            _sa[i] = i < (u32)len ? sa[i] : (u8)0;
        _len = len;
#if OS_windows || ARCH_x86_64 || OS_linux || OS_android
        _family = (i32)sa[0] | ((i32)sa[1] << 8);
#else
        _family = (i32)sa[1];           // sa[0] is the length byte
#endif
        _port = (u16)(((u16)sa[2] << 8) | (u16)sa[3]);
        _host = (String*)0;
        }
    }

#if !_UDP_NO_SOCKETS

#if OS_windows
i32 sendto(u64 s, u8* buf, i32 len, i32 flags, u8* to, i32 tolen);
i32 recvfrom(u64 s, u8* buf, i32 len, i32 flags, u8* from, i32* fromlen);
u8* inet_ntop(i32 af, u8* src, u8* dst, u64 size);
i32 inet_pton(i32 af, u8* src, u8* dst);
#else
i64 sendto(i32 fd, u8* buf, u64 len, i32 flags, u8* to, u32 tolen);
i64 recvfrom(i32 fd, u8* buf, u64 len, i32 flags, u8* from, u32* fromlen);
u8* inet_ntop(i32 af, u8* src, u8* dst, u32 size);
i32 inet_pton(i32 af, u8* src, u8* dst);
#endif

#if OS_windows
pointer LoadLibraryA(u8* name);
pointer GetProcAddress(pointer module, u8* name);
typedef u32 _UdpIfIndexFn(u8* name);
_UdpIfIndexFn* _udp_ifIndexFn;
bool _udp_ifIndexLoaded;
#else
u32 if_nametoindex(u8* name);
#endif

// sockaddr_in / sockaddr_in6 headers: BSD puts a length byte then the family,
// Linux and Windows a 16-bit family first. The port is at [2], [3] on every
// host.
void _udp_setHeader(u8* sa, u16 port, bool v6)
    {
#if OS_windows || ARCH_x86_64 || OS_linux || OS_android
    sa[0] = (u8)(v6 ? (_UDP_AF_INET6 & 255) : 2);
    sa[1] = (u8)(v6 ? (_UDP_AF_INET6 >> 8) : 0);
#else
    sa[0] = (u8)(v6 ? 28 : 16);
    sa[1] = (u8)(v6 ? _UDP_AF_INET6 : 2);
#endif
    sa[2] = (u8)(port >> 8);
    sa[3] = (u8)(port & 255);
    }

bool _udp_makeSocket(bool v6, i64* out)
    {
    i32 af = v6 ? (i32)_UDP_AF_INET6 : (i32)2;
#if OS_windows
    u64 h = socket(af, (i32)2, (i32)17);
    if (h == (u64)0xFFFFFFFFFFFFFFFF)
        return false;
    *out = (i64)h;
    return true;
#else
    i32 h = socket(af, (i32)2, (i32)17);
    if (h < (i32)0)
        return false;
    *out = (i64)h;
    return true;
#endif
    }

void _udp_close(i64 fd)
    {
    _socket_closeFd(fd);
    }

bool _udp_bind(i64 fd, u8* sa, i32 len)
    {
#if OS_windows
    return bind((u64)fd, sa, len) == (i32)0;
#else
    return bind((i32)fd, sa, (u32)len) == (i32)0;
#endif
    }

i32 _udp_setOpt(i64 fd, i32 level, i32 name, u8* value, i32 len)
    {
#if OS_windows
    return setsockopt((u64)fd, level, name, value, len);
#else
    return setsockopt((i32)fd, level, name, value, (u32)len);
#endif
    }

bool _udp_sendto(i64 fd, u8* p, u32 n, u8* sa, i32 len)
    {
    u8 dummy = (u8)0;
    if (p == (u8*)0)
        p = &dummy;
#if OS_windows
    i32 put = sendto((u64)fd, p, (i32)n, (i32)0, sa, len);
    return put == (i32)n;
#else
    i64 put = sendto((i32)fd, p, (u64)n, (i32)0, sa, (u32)len);
    return put == (i64)n;
#endif
    }

u16 _udp_localPort(i64 fd)
    {
    u8 sa[28];
    for (u32 i = (u32)0; i < (u32)28; i = i + (u32)1)
        sa[i] = (u8)0;
#if OS_windows
    i32 len = (i32)28;
    if (getsockname((u64)fd, &sa[0], &len) != (i32)0)
        return (u16)0;
#else
    u32 len = (u32)28;
    if (getsockname((i32)fd, &sa[0], &len) != (i32)0)
        return (u16)0;
#endif
    return (u16)(((u16)sa[2] << 8) | (u16)sa[3]);
    }

// Every address of the socket's family, port: 0.0.0.0 or ::.
void _udp_anyAddr(u8* sa, u16 port, bool v6)
    {
    for (u32 i = (u32)0; i < (u32)28; i = i + (u32)1)
        sa[i] = (u8)0;
    _udp_setHeader(sa, port, v6);
    }

// Host as a sockaddr for the socket's family: a numeric address parsed
// directly, else a name looked up for UDP. 1 and sa/len filled, or 0.
i32 _udp_resolve(String* host, u16 port, bool v6, u8* sa, i32* outLen)
    {
    for (u32 i = (u32)0; i < (u32)28; i = i + (u32)1)
        sa[i] = (u8)0;
    i32 af = v6 ? (i32)_UDP_AF_INET6 : (i32)2;
    if (inet_pton(af, host.cString(), v6 ? sa + 8 : sa + 4) == 1)
        {
        _udp_setHeader(sa, port, v6);
        *outLen = v6 ? (i32)28 : (i32)16;
        return 1;
        }
    _HttpAddr hints;
    hints.flags = (i32)0;
    hints.family = af;
    hints.socktype = (i32)2;            // SOCK_DGRAM
    hints.proto = (i32)17;              // IPPROTO_UDP
    hints.addrlen = (u32)0;
    hints._pad = (u32)0;
    hints.canon = (u8*)0;
    hints.addr = (u8*)0;
    hints.next = (_HttpAddr*)0;
    _HttpAddr* res = (_HttpAddr*)0;
    String* service = String.withU32((u32)port);
    if (getaddrinfo(host.cString(), service.cString(), &hints, &res) != (i32)0 || res == (_HttpAddr*)0)
        return 0;
    i32 ok = 0;
    for (_HttpAddr* a = res; a != (_HttpAddr*)0 && ok == 0; a = a.next)
        {
        if (a.family != af || a.addr == (u8*)0)
            continue;
        u32 n = a.addrlen > (u32)28 ? (u32)28 : a.addrlen;
        for (u32 i = (u32)0; i < n; i = i + (u32)1)
            sa[i] = a.addr[i];
        *outLen = (i32)n;
        ok = 1;
        }
    freeaddrinfo(res);
    return ok;
    }

// An interface as an index for IPv6 multicast: a number, or a name such as
// "lo0", "en0", "eth0". 0 when it is neither.
u32 _udp_ifIndex(String* iface)
    {
    u32 digits = (u32)0;
    u64 v = (u64)0;
    for (u32 i = (u32)0; i < iface.byteLength(); i = i + (u32)1)
        {
        u8 c = iface.byteAt(i);
        if (c < (u8)'0' || c > (u8)'9')
            {
            digits = (u32)0;
            break;
            }
        v = v * (u64)10 + (u64)(c - (u8)'0');
        if (v > (u64)0x7FFFFFFF)
            return (u32)0;
        digits = digits + (u32)1;
        }
    if (digits > (u32)0)
        return (u32)v;
#if OS_windows
    if (!_udp_ifIndexLoaded)
        {
        _udp_ifIndexLoaded = true;
        pointer ip = LoadLibraryA((u8*)"iphlpapi.dll");
        if (ip != (pointer)0)
            _udp_ifIndexFn = (_UdpIfIndexFn*)GetProcAddress(ip, (u8*)"if_nametoindex");
        }
    if (_udp_ifIndexFn == (_UdpIfIndexFn*)0)
        return (u32)0;
    return _udp_ifIndexFn(iface.cString());
#else
    return if_nametoindex(iface.cString());
#endif
    }

// ip_mreq / ipv6_mreq, as the OS lays them out.
struct _UdpMreq4 { u32 group; u32 iface; }
struct _UdpMreq6 { u8 group[16]; u32 ifindex; }

#endif

class UdpSocket
    {
    i64 _fd;
    bool _open;
    bool _v6;

    void init(void)
        {
        _fd = (i64)-1;
        _open = false;
        _v6 = false;
        }

    // ── Creating ──────────────────────────────────────────────────────────

    // An unbound UDP socket: false for IPv4, true for IPv6 (IPv6 only: it
    // does not also take IPv4). For options that must be set before binding
    // (setReuse, setTtl) and then bindTo. Throws a UdpSocketError saying why
    // when it cannot be made.
    static UdpSocket* open(bool ipv6) throws
        {
#if _UDP_NO_SOCKETS
        (void)ipv6;
        throw new UdpSocketError(String.withCString("no UDP sockets on this platform"));
        return (UdpSocket*)0;
#else
        if (!_socket_startup())
            throw new UdpSocketError(String.withCString("Winsock would not start"));
        i64 fd = (i64)-1;
        if (!_udp_makeSocket(ipv6, &fd))
            throw new UdpSocketError(String.withCString("cannot make a socket"));
        if (ipv6)
            {
            i32 one = (i32)1;
            _udp_setOpt(fd, (i32)41, (i32)_UDP_IPV6_V6ONLY, (u8*)&one, (i32)4);  // IPPROTO_IPV6
            }
        UdpSocket* s = new UdpSocket();
        s._fd = fd;
        s._open = true;
        s._v6 = ipv6;
        return s;
#endif
        }

    // A socket bound to port on every IPv4 interface (0.0.0.0). Port 0 asks
    // the system for a free port: localPort() says which it gave. Throws a
    // UdpSocketError saying why when it cannot be bound.
    static UdpSocket* bind(u16 port) throws
        {
        UdpSocket* s = UdpSocket.open(false);
        s.bindTo(String.withCString("0.0.0.0"), port);
        return s;
        }

    // As bind, on 127.0.0.1 only: nothing off this machine reaches it.
    static UdpSocket* bindLoopback(u16 port) throws
        {
        UdpSocket* s = UdpSocket.open(false);
        s.bindTo(String.withCString("127.0.0.1"), port);
        return s;
        }

    // As bind, IPv6: every IPv6 address (::), IPv6 only.
    static UdpSocket* bindV6(u16 port) throws
        {
        UdpSocket* s = UdpSocket.open(true);
        s.bindTo(String.withCString("::"), port);
        return s;
        }

    // As bindV6, on ::1 only.
    static UdpSocket* bindV6Loopback(u16 port) throws
        {
        UdpSocket* s = UdpSocket.open(true);
        s.bindTo(String.withCString("::1"), port);
        return s;
        }

    // Bind this socket (from open) to a local address and port: host is a
    // local address of the socket's family (numeric or a name); "" is every
    // address of the family (0.0.0.0 or ::). Port 0 asks the system for a
    // free port; localPort() says which. Throws a UdpSocketError saying why
    // when it cannot be bound.
    void bindTo(String* host, u16 port) throws
        {
#if _UDP_NO_SOCKETS
        (void)host;
        (void)port;
        throw new UdpSocketError(String.withCString("no UDP sockets on this platform"));
#else
        if (!_open)
            throw new UdpSocketError(String.withCString("the socket is closed"));
        u8 sa[28];
        i32 len = (i32)0;
        if (host == (String*)0 || host.byteLength() == (u32)0)
            {
            _udp_anyAddr(&sa[0], port, _v6);
            len = _v6 ? (i32)28 : (i32)16;
            }
        else if (!_udp_resolve(host, port, _v6, &sa[0], &len))
            {
            String* m = String.withCString("cannot resolve the local address '");
            m.append(host);
            m.appendCString("'");
            throw new UdpSocketError(m);
            }
        if (!_udp_bind(_fd, &sa[0], len))
            throw new UdpSocketError(String.withCString("cannot bind the port"));
#endif
        }

    // Before bindTo: let several sockets hold the same port (a multicast
    // listener shared between processes, or a server restarted while its
    // port is still in use): SO_REUSEADDR, and SO_REUSEPORT where that is a
    // separate option.
    void setReuse(bool on)
        {
#if !_UDP_NO_SOCKETS
        if (!_open)
            return;
        i32 v = on ? (i32)1 : (i32)0;
#if OS_windows
        _udp_setOpt(_fd, (i32)0xFFFF, (i32)4, (u8*)&v, (i32)4);           // SOL_SOCKET, SO_REUSEADDR
#elif ARCH_x86_64 || OS_linux || OS_android
        _udp_setOpt(_fd, (i32)1, (i32)2, (u8*)&v, (i32)4);                // SOL_SOCKET, SO_REUSEADDR
        _udp_setOpt(_fd, (i32)1, (i32)15, (u8*)&v, (i32)4);               // SO_REUSEPORT
#else
        _udp_setOpt(_fd, (i32)0xFFFF, (i32)4, (u8*)&v, (i32)4);
        _udp_setOpt(_fd, (i32)0xFFFF, (i32)0x0200, (u8*)&v, (i32)4);      // SO_REUSEPORT
#endif
#endif
        }

    // ── State ─────────────────────────────────────────────────────────────

    bool isOpen(void)
        {
        return _open;
        }

    // The host's descriptor (a SOCKET on Windows), for FdWatch and a layer
    // over the socket; -1 when closed.
    i64 fd(void)
        {
        return _fd;
        }

    // The local port this socket is bound to, or 0 when it is closed or not
    // bound.
    u16 localPort(void)
        {
#if _UDP_NO_SOCKETS
        return (u16)0;
#else
        if (!_open)
            return (u16)0;
        return _udp_localPort(_fd);
#endif
        }

    // ── Sending ───────────────────────────────────────────────────────────

    // One datagram of n bytes to host:port (a name or a numeric IPv4/IPv6
    // address of the socket's family). True when it was sent whole.
    bool send(u8* p, u32 n, String* host, u16 port)
        {
#if _UDP_NO_SOCKETS
        (void)p;
        (void)n;
        (void)host;
        (void)port;
        return false;
#else
        if (!_open || host == (String*)0)
            return false;
        if (n > (u32)0 && p == (u8*)0)
            return false;
        // An array a GPU run kept on its device comes back first (#15).
#if ARCH_arm64 || ARCH_x86_64 || OS_windows
        if (n > (u32)0)
            {
            memchr((pointer)p, (i32)0, (u64)1);
            memchr((pointer)(p + (n - (u32)1)), (i32)0, (u64)1);
            }
#endif
        u8 sa[28];
        i32 len = (i32)0;
        if (!_udp_resolve(host, port, _v6, &sa[0], &len))
            return false;
        return _udp_sendto(_fd, p, n, &sa[0], len);
#endif
        }

    // One datagram to the peer a datagram came from (receive's from), with no
    // address lookup. True when it was sent whole.
    bool sendTo(UdpPeer* peer, u8* p, u32 n)
        {
#if _UDP_NO_SOCKETS
        (void)peer;
        (void)p;
        (void)n;
        return false;
#else
        if (!_open || peer == (UdpPeer*)0 || peer._len <= (i32)0)
            return false;
        if ((peer._family == (i32)_UDP_AF_INET6) != _v6)
            return false;
        if (n > (u32)0 && p == (u8*)0)
            return false;
#if ARCH_arm64 || ARCH_x86_64 || OS_windows
        if (n > (u32)0)
            {
            memchr((pointer)p, (i32)0, (u64)1);
            memchr((pointer)(p + (n - (u32)1)), (i32)0, (u64)1);
            }
#endif
        return _udp_sendto(_fd, p, n, &peer._sa[0], peer._len);
#endif
        }

    bool sendData(Data* d, String* host, u16 port)
        {
        return d != 0 && send(d.bytes(), d.length(), host, port);
        }

    // The String's UTF-8 bytes, without a terminator, as one datagram.
    bool sendString(String* s, String* host, u16 port)
        {
        return s != 0 && send(s.cString(), s.byteLength(), host, port);
        }

    // ── Receiving ─────────────────────────────────────────────────────────

    // Waits up to ms milliseconds (0: not at all, -1: for as long as it
    // takes) for a datagram to be waiting or an error; true when receive
    // would answer with a datagram or an error.
    bool waitReadable(i32 ms)
        {
#if _UDP_NO_SOCKETS
        (void)ms;
        return false;
#else
        if (!_open)
            return false;
        _SocketPoll p;
#if OS_windows
        p.fd = (u64)_fd;
        p._pad = (i32)0;
#else
        p.fd = (i32)_fd;
#endif
        p.events = (i16)_SOCKET_POLLIN;
        p.revents = (i16)0;
#if OS_windows
        i32 r = WSAPoll((pointer)&p, (u32)1, ms);
#elif LIBC_glibc || LIBC_musl
        i32 r = poll((pointer)&p, (u64)1, ms);
#else
        i32 r = poll((pointer)&p, (u32)1, ms);
#endif
        return r > (i32)0 && ((i32)p.revents & ((i32)_SOCKET_POLLIN | (i32)_SOCKET_POLLGONE)) != (i32)0;
#endif
        }

    // One datagram that has arrived, without waiting: its length (at most
    // cap; 0 is a valid empty datagram), or -1 when none has arrived. A
    // datagram longer than cap is cut to cap bytes. from, when not null, is
    // filled with the sender's address and port.
    i32 receive(u8* p, u32 cap, UdpPeer* from)
        {
#if _UDP_NO_SOCKETS
        (void)p;
        (void)cap;
        (void)from;
        return (i32)-1;
#else
        if (!_open || p == (u8*)0 || cap == (u32)0)
            return (i32)-1;
        if (!waitReadable((i32)0))
            return (i32)-1;
        u8 sa[28];
        for (u32 i = (u32)0; i < (u32)28; i = i + (u32)1)
            sa[i] = (u8)0;
#if OS_windows
        i32 len = (i32)28;
        i32 got = recvfrom((u64)_fd, p, (i32)cap, (i32)0, &sa[0], &len);
#else
        u32 len = (u32)28;
        i32 got = (i32)recvfrom((i32)_fd, p, (u64)cap, (i32)0, &sa[0], &len);
#endif
        if (got < (i32)0)
            return (i32)-1;
        if (from != (UdpPeer*)0)
            from._set(&sa[0], (i32)len);
        return got;
#endif
        }

    // As receive, waiting up to ms milliseconds first (0: not at all, -1: for
    // as long as it takes).
    i32 receiveWithin(i32 ms, u8* p, u32 cap, UdpPeer* from)
        {
#if _UDP_NO_SOCKETS
        (void)ms;
        (void)p;
        (void)cap;
        (void)from;
        return (i32)-1;
#else
        if (!_open || p == (u8*)0 || cap == (u32)0)
            return (i32)-1;
        if (!waitReadable(ms))
            return (i32)-1;
        return receive(p, cap, from);
#endif
        }

    // One datagram as Data, waiting up to ms milliseconds (0: not at all, -1:
    // for as long as it takes): at most max bytes of it. Null when none came
    // in time; an empty Data for an empty datagram.
    Data* receiveData(u32 max, UdpPeer* from, i32 ms)
        {
        u32 cap = max == (u32)0 ? (u32)65536 : max;
        u8* buf = new u8[cap];
        i32 got = receiveWithin(ms, buf, cap, from);
        Data* d = (Data*)0;
        if (got >= (i32)0)
            d = Data.withBytes(buf, (u32)got);
        __arc_release((pointer)buf);
        return d;
        }

    // ── Options ───────────────────────────────────────────────────────────

    // The time-to-live (hop limit) of datagrams sent from here, unicast and
    // multicast: 1 to 255. False when refused.
    bool setTtl(i32 ttl)
        {
#if _UDP_NO_SOCKETS
        (void)ttl;
        return false;
#else
        if (!_open || ttl < (i32)1 || ttl > (i32)255)
            return false;
        i32 v = ttl;
        if (_v6)
            {
            bool ok = _udp_setOpt(_fd, (i32)41, (i32)_UDP_IPV6_UNICAST_HOPS, (u8*)&v, (i32)4) == (i32)0;
            if (_udp_setOpt(_fd, (i32)41, (i32)_UDP_IPV6_MULTICAST_HOPS, (u8*)&v, (i32)4) != (i32)0)
                ok = false;
            return ok;
            }
        bool ok = _udp_setOpt(_fd, (i32)0, (i32)_UDP_IP_TTL, (u8*)&v, (i32)4) == (i32)0;
        if (_udp_setOpt(_fd, (i32)0, (i32)_UDP_IP_MULTICAST_TTL, (u8*)&v, (i32)4) != (i32)0)
            ok = false;
        return ok;
#endif
        }

    // Whether a multicast datagram sent from here is also delivered to this
    // machine's listeners (on by default).
    bool setMulticastLoopback(bool on)
        {
#if _UDP_NO_SOCKETS
        (void)on;
        return false;
#else
        if (!_open)
            return false;
        i32 v = on ? (i32)1 : (i32)0;
        if (_v6)
            return _udp_setOpt(_fd, (i32)41, (i32)_UDP_IPV6_MULTICAST_LOOP, (u8*)&v, (i32)4) == (i32)0;
        return _udp_setOpt(_fd, (i32)0, (i32)_UDP_IP_MULTICAST_LOOP, (u8*)&v, (i32)4) == (i32)0;
#endif
        }

    // The interface outgoing multicast datagrams leave by: an IPv4 address
    // ("127.0.0.1") on an IPv4 socket, or an interface name ("lo0", "en0",
    // "eth0") or index on an IPv6 socket.
    bool setMulticastInterface(String* iface)
        {
#if _UDP_NO_SOCKETS
        (void)iface;
        return false;
#else
        if (!_open || iface == (String*)0 || iface.byteLength() == (u32)0)
            return false;
        if (_v6)
            {
            u32 idx = _udp_ifIndex(iface);
            if (idx == (u32)0)
                return false;
            return _udp_setOpt(_fd, (i32)41, (i32)_UDP_IPV6_MULTICAST_IF, (u8*)&idx, (i32)4) == (i32)0;
            }
        u8 a[4];
        for (u32 i = (u32)0; i < (u32)4; i = i + (u32)1)
            a[i] = (u8)0;
        if (inet_pton((i32)2, iface.cString(), &a[0]) != (i32)1)
            return false;
        return _udp_setOpt(_fd, (i32)0, (i32)_UDP_IP_MULTICAST_IF, &a[0], (i32)4) == (i32)0;
#endif
        }

    // ── Multicast ─────────────────────────────────────────────────────────

    // Join a multicast group ("224.0.0.251" for IPv4, "ff02::1" for IPv6) on
    // the default interface for outgoing multicast. False when refused.
    bool joinGroup(String* group)
        {
        return self._join(group, (String*)0, true);
        }

    // Join a multicast group on one interface: an IPv4 address of this
    // machine ("127.0.0.1") for an IPv4 socket, an interface name or index
    // for an IPv6 socket.
    bool joinGroupOn(String* group, String* iface)
        {
        return self._join(group, iface, true);
        }

    // Leave a group joined with joinGroup.
    bool leaveGroup(String* group)
        {
        return self._join(group, (String*)0, false);
        }

    // Leave a group joined with joinGroupOn on the same interface.
    bool leaveGroupOn(String* group, String* iface)
        {
        return self._join(group, iface, false);
        }

    bool _join(String* group, String* iface, bool add)
        {
#if _UDP_NO_SOCKETS
        (void)group;
        (void)iface;
        (void)add;
        return false;
#else
        if (!_open || group == (String*)0)
            return false;
        if (_v6)
            {
            _UdpMreq6 m;
            for (u32 i = (u32)0; i < (u32)16; i = i + (u32)1)
                m.group[i] = (u8)0;
            if (inet_pton((i32)_UDP_AF_INET6, group.cString(), &m.group[0]) != (i32)1)
                return false;
            u32 idx = (u32)0;
            if (iface != (String*)0 && iface.byteLength() > (u32)0)
                {
                idx = _udp_ifIndex(iface);
                if (idx == (u32)0)
                    return false;
                }
            m.ifindex = idx;
            i32 opt = add ? (i32)_UDP_IPV6_JOIN_GROUP : (i32)_UDP_IPV6_LEAVE_GROUP;
            return _udp_setOpt(_fd, (i32)41, opt, (u8*)&m, (i32)20) == (i32)0;
            }
        _UdpMreq4 m;
        m.group = (u32)0;
        m.iface = (u32)0;
        if (inet_pton((i32)2, group.cString(), (u8*)&m.group) != (i32)1)
            return false;
        if (iface != (String*)0 && iface.byteLength() > (u32)0)
            {
            if (inet_pton((i32)2, iface.cString(), (u8*)&m.iface) != (i32)1)
                return false;
            }
        i32 opt = add ? (i32)_UDP_IP_ADD_MEMBERSHIP : (i32)_UDP_IP_DROP_MEMBERSHIP;
        return _udp_setOpt(_fd, (i32)0, opt, (u8*)&m, (i32)8) == (i32)0;
#endif
        }

    // ── Closing ───────────────────────────────────────────────────────────

    void close(void)
        {
#if !_UDP_NO_SOCKETS
        if (_open)
            _udp_close(_fd);
#endif
        _open = false;
        _fd = (i64)-1;
        }

    void dealloc(void)
        {
        close();
        }
    }
