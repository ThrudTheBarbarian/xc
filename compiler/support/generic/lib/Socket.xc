// xcc runtime library.
//
// Copyright (C) 2026 ThrudTheBarbarian@compile-xc.org
//
// This file is part of the xcc runtime library: the code that is combined
// with a program when xcc compiles it. It is free software; you can
// redistribute it and/or modify it under the terms of the GNU General Public
// License as published by the Free Software Foundation, either version 3 of
// the License, or (at your option) any later version.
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
// Socket.xc — a TCP connection, the same calls on every hosted target; and a
// Unix-domain one between processes on one machine (Linux, Android, macOS).
// ===========================================================================
//
//     try
//         {
//         Socket* s = Socket.connect(String.withCString("localhost"), (u16)7070);
//         s.writeString(String.withCString("hello\n"));
//         s.waitReadable((i32)1000);          // up to a second for a reply
//         Data* reply = s.readAvailable((u32)4096);
//         s.close();
//         }
//     catch (SocketError e) { … e.message() says why }
//
// It hides what differs between the hosts: Winsock's start-up, SOCKET and
// closesocket on Windows, the two addrinfo layouts, SIGPIPE from a peer that
// went away. The address comes from getaddrinfo, IPv4 or IPv6.
//
// Reading never blocks: read and readAvailable return what has arrived, so a
// client can poll from a timer and the run loop keeps turning; waitReadable
// blocks for as long as the caller chooses. A connection that fails or that
// the peer closes is closed here, and reads then report it.
//
// Http.xc speaks HTTP over the same declarations.
//
// ── Availability ────────────────────────────────────────────────────────────
//
// arm64 (macOS, iOS, Android), x86_64 and win64 have TCP. On wasm32, arm9 and
// m68k this file compiles, so a program can import it everywhere, and
// connect throws "no TCP sockets on this platform". Not on xt6502.
//
// Unix-domain sockets (connectUnix, listenUnix), descriptors sent with the
// bytes (writeWithFds, readWithFds) and the peer's process and user (peer):
// Linux, Android and macOS. Elsewhere connectUnix and listenUnix throw "no
// Unix-domain sockets on this platform".

#if ARCH_6502
#error "Socket: not available on xt6502"
#endif

#import "Foundation.xc"
#import "Error.xc"
// A system call given an array a GPU run kept on its device (#15, its pages
// no-access until the host touches them) fails with EFAULT instead of
// faulting into the par runtime, which would bring it back. So a buffer is
// read once at each end, through the C library, before it is handed to one:
// a read faults like any other host access and brings the array back first.
#if ARCH_arm64 || ARCH_x86_64 || OS_windows
pointer memchr(pointer s, i32 c, u64 n);
#endif

#if ARCH_wasm32 || ARCH_armv7 || ARCH_m68k
#define _SOCKET_NO_TCP 1
#endif

// ── The host's sockets ──────────────────────────────────────────────────
//
// Three families of declaration. Windows: Winsock, a SOCKET is 64 bits and
// lengths are int. Linux (x86_64): glibc/musl, whose addrinfo puts ai_addr
// BEFORE ai_canonname. Everything else here (macOS, iOS, Android): BSD, whose
// addrinfo puts ai_canonname first. The two addrinfo shapes differ only in
// that order; Windows's size_t ai_addrlen fills the padding the others have.

#if !_SOCKET_NO_TCP
#if OS_windows
struct _HttpAddr { i32 flags; i32 family; i32 socktype; i32 proto; u32 addrlen; u32 _pad; u8* canon; u8* addr; _HttpAddr* next; }
i32 WSAStartup(u16 version, u8* data);
u64 socket(i32 domain, i32 type, i32 proto);
i32 connect(u64 s, u8* addr, i32 len);
i32 send(u64 s, u8* buf, i32 len, i32 flags);
i32 recv(u64 s, u8* buf, i32 len, i32 flags);
i32 setsockopt(u64 s, i32 level, i32 name, u8* value, i32 len);
i32 closesocket(u64 s);
struct _SocketPoll { u64 fd; i16 events; i16 revents; i32 _pad; }
i32 WSAPoll(pointer fds, u32 n, i32 timeout);
#define _SOCKET_POLLIN 0x0100
#define _SOCKET_POLLGONE 0x0003
#elif LIBC_glibc || LIBC_musl
struct _HttpAddr { i32 flags; i32 family; i32 socktype; i32 proto; u32 addrlen; u32 _pad; u8* addr; u8* canon; _HttpAddr* next; }
i32 socket(i32 domain, i32 type, i32 proto);
i32 connect(i32 fd, u8* addr, u32 len);
i64 send(i32 fd, u8* buf, u64 len, i32 flags);
i64 recv(i32 fd, u8* buf, u64 len, i32 flags);
i32 setsockopt(i32 fd, i32 level, i32 name, u8* value, u32 len);
i32 close(i32 fd);
struct _SocketPoll { i32 fd; i16 events; i16 revents; }
i32 poll(pointer fds, u64 n, i32 timeout);
#define _SOCKET_POLLIN 0x0001
#define _SOCKET_POLLGONE 0x0018
#else
struct _HttpAddr { i32 flags; i32 family; i32 socktype; i32 proto; u32 addrlen; u32 _pad; u8* canon; u8* addr; _HttpAddr* next; }
i32 socket(i32 domain, i32 type, i32 proto);
i32 connect(i32 fd, u8* addr, u32 len);
i64 send(i32 fd, u8* buf, u64 len, i32 flags);
i64 recv(i32 fd, u8* buf, u64 len, i32 flags);
i32 setsockopt(i32 fd, i32 level, i32 name, u8* value, u32 len);
i32 close(i32 fd);
struct _SocketPoll { i32 fd; i16 events; i16 revents; }
i32 poll(pointer fds, u32 n, i32 timeout);
#define _SOCKET_POLLIN 0x0001
#define _SOCKET_POLLGONE 0x0018
#endif

i32 getaddrinfo(u8* node, u8* service, _HttpAddr* hints, _HttpAddr** res);
void freeaddrinfo(_HttpAddr* res);
// A connect with a time limit: the socket non-blocking for the connect, the
// wait a poll for writable, the outcome SO_ERROR (Socket.connectWithin).
#if OS_windows
i32 ioctlsocket(u64 s, i32 cmd, u32* arg);
i32 getsockopt(u64 s, i32 level, i32 name, u8* value, i32* len);
#define _SOCKET_POLLOUT 0x0010
#elif ARCH_x86_64 || OS_linux || OS_android
i32 fcntl(i32 fd, i32 cmd, ...);
i32 getsockopt(i32 fd, i32 level, i32 name, u8* value, u32* len);
#define _SOCKET_O_NONBLOCK 0x800
#define _SOCKET_SOL 1
#define _SOCKET_SO_ERROR 4
#define _SOCKET_POLLOUT 0x0004
#else
// Variadic in C, and on Darwin arm64 a variadic argument goes on the stack:
// declared with fixed arguments, fcntl never saw the flags.
i32 fcntl(i32 fd, i32 cmd, ...);
i32 getsockopt(i32 fd, i32 level, i32 name, u8* value, u32* len);
#define _SOCKET_O_NONBLOCK 0x4
#define _SOCKET_SOL 0xFFFF
#define _SOCKET_SO_ERROR 0x1007
#define _SOCKET_POLLOUT 0x0004
#endif
// The server side: bind, listen, accept (Socket.listen / accept below).
#if OS_windows
i32 bind(u64 s, u8* addr, i32 len);
i32 listen(u64 s, i32 backlog);
u64 accept(u64 s, u8* addr, i32* len);
i32 getsockname(u64 s, u8* addr, i32* len);
#else
i32 bind(i32 fd, u8* addr, u32 len);
i32 listen(i32 fd, i32 backlog);
i32 accept(i32 fd, u8* addr, u32* len);
i32 getsockname(i32 fd, u8* addr, u32* len);
#endif

// Unix-domain stream sockets (Socket.connectUnix / listenUnix), descriptors
// passed with SCM_RIGHTS (writeWithFds / readWithFds) and the peer's
// credentials (peer): Linux and Android in one layout, macOS and iOS in the
// BSD one. iovec is the same everywhere; msghdr and cmsghdr differ in their
// length fields' widths.
#if OS_windows
#elif ARCH_x86_64 || OS_linux || OS_android
#define _SOCKET_UNIX 1
#define _SOCKET_UNIX_LINUX 1
#elif OS_macos || OS_ios
#define _SOCKET_UNIX 1
#endif
#if _SOCKET_UNIX
struct _SocketIov { u8* base; u64 len; }
#if _SOCKET_UNIX_LINUX
struct _SocketMsg { pointer name; u32 namelen; u32 _pad0; _SocketIov* iov; u64 iovlen; u8* control; u64 controllen; i32 flags; i32 _pad1; }
struct _SocketCred { i32 pid; u32 uid; u32 gid; }
#define _SOCKET_CMSG_HDR 16
#define _SOCKET_CMSG_ALIGN 8
#define _SOCKET_SOL_SOCKET 1
#define _SOCKET_MSG_CTRUNC 0x8
#define _SOCKET_SUN_PATH 108
// pidfd_open by number (434 on x86-64 and arm64): not every C library a
// program links has the function (a static link's, or an older glibc).
i64 syscall(i64 number, ...);   // variadic, as C declares it
#else
struct _SocketMsg { pointer name; u32 namelen; u32 _pad0; _SocketIov* iov; i32 iovlen; i32 _pad1; u8* control; u32 controllen; i32 flags; }
#define _SOCKET_CMSG_HDR 12
#define _SOCKET_CMSG_ALIGN 4
#define _SOCKET_SOL_SOCKET 0xFFFF
#define _SOCKET_MSG_CTRUNC 0x20
#define _SOCKET_SUN_PATH 104
i32 getpeereid(i32 fd, u32* uid, u32* gid);
#endif
// At most this many descriptors go with one message.
#define _SOCKET_MAX_FDS 64
// A control buffer for that many: the descriptors, and on Linux the kernel's
// record of who wrote the bytes (SCM_CREDENTIALS, SCM_PIDFD) beside them.
#define _SOCKET_CMSG_BUF (_SOCKET_CMSG_HDR + 4 * _SOCKET_MAX_FDS + 64)
i64 sendmsg(i32 fd, _SocketMsg* msg, i32 flags);
i64 recvmsg(i32 fd, _SocketMsg* msg, i32 flags);
i32 chmod(u8* path, u32 mode);
#endif

bool _socket_winsock_ready = false;

// Winsock's start-up, once (true on the other hosts).
bool _socket_startup(void)
    {
#if OS_windows
    if (!_socket_winsock_ready)
        {
        u8 wsa[512];
        if (WSAStartup((u16)0x0202, wsa) != (i32)0)
            return false;
        _socket_winsock_ready = true;
        }
#endif
    return true;
    }

// C's connect, by another name: inside Socket the bare name is its own.
bool _socket_connectFd(i64 fd, u8* addr, u32 len)
    {
#if OS_windows
    return connect((u64)fd, addr, (i32)len) == (i32)0;
#else
    return connect((i32)fd, addr, len) == (i32)0;
#endif
    }

// C's bind then listen, by another name: inside Socket the bare name listen
// is its own.
bool _socket_bindListenFd(i64 fd, u8* addr, u32 len)
    {
#if OS_windows
    return bind((u64)fd, addr, (i32)len) == (i32)0 && listen((u64)fd, (i32)16) == (i32)0;
#else
    return bind((i32)fd, addr, len) == (i32)0 && listen((i32)fd, (i32)16) == (i32)0;
#endif
    }

// C's close, by another name: inside Socket the bare name is its own close().
void _socket_closeFd(i64 fd)
    {
#if OS_windows
    closesocket((u64)fd);
#else
    close((i32)fd);
#endif
    }
#endif

class SocketError <Error>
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

// Who is at the other end of a Unix-domain connection (Socket.peer), as the
// kernel recorded it when the connection was made.
class SocketPeer
    {
    i32 _pid;
    u32 _uid;
    u32 _gid;
    i32 _pidfd;
    Data* _token;       // Darwin: the peer's audit token (32 bytes), null where there is none

    void init(void)
        {
        _pid = (i32)0;
        _uid = (u32)0;
        _gid = (u32)0;
        _pidfd = (i32)-1;
        }

    // The peer's process ID.
    i32 pid(void)  { return _pid; }
    // The peer's effective user ID.
    u32 uid(void)  { return _uid; }
    // The peer's effective group ID.
    u32 gid(void)  { return _gid; }
    // Darwin: the peer's audit token, as the kernel gave it (LOCAL_PEERTOKEN):
    // the process the code-signing checks name. Null where there is none.
    u8* auditToken(void) { return _token == (Data*)0 ? (u8*)0 : _token.bytes(); }

    // Linux: a pidfd for the peer's process, -1 where there is none (macOS,
    // or a kernel before Linux 5.3). From SO_PEERPIDFD on Linux 6.5 and
    // later, which names the very process that connected. On older kernels
    // it is opened by pid afterwards, and kept only while the connection is
    // not hung up: a peer that had exited, its pid then reused, would show
    // as gone. It belongs to this object and is closed with it.
    i32 pidfd(void) { return _pidfd; }

    void dealloc(void)
        {
#if _SOCKET_UNIX
        if (_pidfd >= (i32)0)
            _socket_closeFd((i64)_pidfd);
#endif
        _pidfd = (i32)-1;
        }
    }

class Socket
    {
    i64 _fd;
    bool _open;
    bool _unix;     // a Unix-domain listener: what it accepts is close-on-exec
    SocketPeer* _sender;    // who wrote what readCredited last read
    i32* _rx;               // descriptors that came with what readCredited read, for takeFds
    u32 _rxCount;

    void init(void)
        {
        _fd = (i64)-1;
        _open = false;
        _unix = false;
        }

    // A connection to host:port (a name or a numeric address, IPv4 or IPv6),
    // blocking until it is made or refused. Throws a SocketError saying why
    // when it cannot be.
    static Socket* connect(String* host, u16 port) throws
        {
        return Socket.connectWithin(host, port, (i32)-1);
        }

    // As connect, giving up after `ms` milliseconds (-1: the system's own
    // limit, which can be minutes): a host that silently drops the packets
    // (a firewall) would otherwise hold the caller that long.
    static Socket* connectWithin(String* host, u16 port, i32 ms) throws
        {
#if _SOCKET_NO_TCP
        throw new SocketError(String.withCString("no TCP sockets on this platform"));
        return (Socket*)0;
#else
        if (host == 0)
            throw new SocketError(String.withCString("no host"));
        if (!_socket_startup())
            throw new SocketError(String.withCString("Winsock would not start"));
        _HttpAddr hints;
        hints.flags = (i32)0;
        hints.family = (i32)0;          // AF_UNSPEC: IPv4 or IPv6
        hints.socktype = (i32)1;        // SOCK_STREAM
        hints.proto = (i32)0;
        hints.addrlen = (u32)0;
        hints._pad = (u32)0;
        hints.canon = (u8*)0;
        hints.addr = (u8*)0;
        hints.next = (_HttpAddr*)0;
        _HttpAddr* res = (_HttpAddr*)0;
        String* service = String.withU32((u32)port);
        if (getaddrinfo(host.cString(), service.cString(), &hints, &res) != (i32)0 || res == (_HttpAddr*)0)
            {
            String* m = String.withCString("cannot resolve the host '");
            m.append(host);
            m.appendCString("'");
            throw new SocketError(m);
            }
        Socket* s = (Socket*)0;
        for (_HttpAddr* a = res; a != (_HttpAddr*)0 && s == 0; a = a.next)
            {
#if OS_windows
            u64 h = socket(a.family, a.socktype, a.proto);
            if (h == (u64)0xFFFFFFFFFFFFFFFF)
                continue;
            if (Socket._connectOne((i64)h, a.addr, a.addrlen, ms))
                {
                s = new Socket();
                s._fd = (i64)h;
                }
            else
                closesocket(h);
#else
            i32 h = socket(a.family, a.socktype, a.proto);
            if (h < (i32)0)
                continue;
            if (Socket._connectOne((i64)h, a.addr, a.addrlen, ms))
                {
                s = new Socket();
                s._fd = (i64)h;
                }
            else
                _socket_closeFd((i64)h);
#endif
            }
        freeaddrinfo(res);
        if (s == 0)
            {
            String* m = String.withCString("cannot connect to ");
            m.append(host);
            m.appendCString(":");
            m.append(service);
            throw new SocketError(m);
            }
        s._open = true;
#if !OS_windows && !OS_linux && !OS_android
        // A peer that closes early must fail the write, not kill the process.
        i32 one = (i32)1;
        setsockopt((i32)s._fd, (i32)0xFFFF, (i32)0x1022, (u8*)&one, (u32)4);  // SO_NOSIGPIPE
#endif
        return s;
#endif
        }

    bool isOpen(void)
        {
        return _open;
        }

#if !_SOCKET_NO_TCP
    // One address: connected (true), or not within `ms` (-1: blocking, as
    // the system does it). The socket is left blocking either way.
    static bool _connectOne(i64 h, u8* addr, u32 len, i32 ms)
        {
#if OS_windows
        if (ms < (i32)0)
            return _socket_connectFd(h, addr, len);
        u32 on = (u32)1;
        ioctlsocket((u64)h, (i32)0x8004667E, &on);          // FIONBIO
        bool ok = _socket_connectFd(h, addr, len);
        if (!ok)
            {
            _SocketPoll p;
            p.fd = (u64)h;
            p._pad = (i32)0;
            p.events = (i16)_SOCKET_POLLOUT;
            p.revents = (i16)0;
            if (WSAPoll((pointer)&p, (u32)1, ms) > (i32)0 && ((i32)p.revents & (i32)_SOCKET_POLLOUT) != (i32)0)
                {
                i32 err = (i32)0;
                i32 el = (i32)4;
                getsockopt((u64)h, (i32)0xFFFF, (i32)0x1007, (u8*)&err, &el);   // SOL_SOCKET, SO_ERROR
                ok = err == (i32)0;
                }
            }
        u32 off = (u32)0;
        ioctlsocket((u64)h, (i32)0x8004667E, &off);
        return ok;
#else
        if (ms < (i32)0)
            return _socket_connectFd(h, addr, len);
        i32 fl = fcntl((i32)h, (i32)3, (i32)0);              // F_GETFL
        fcntl((i32)h, (i32)4, fl | (i32)_SOCKET_O_NONBLOCK); // F_SETFL
        bool ok = _socket_connectFd(h, addr, len);
        if (!ok)
            {
            _SocketPoll p;
            p.fd = (i32)h;
            p.events = (i16)_SOCKET_POLLOUT;
            p.revents = (i16)0;
#if LIBC_glibc || LIBC_musl
            i32 r = poll((pointer)&p, (u64)1, ms);
#else
            i32 r = poll((pointer)&p, (u32)1, ms);
#endif
            if (r > (i32)0 && ((i32)p.revents & (i32)_SOCKET_POLLOUT) != (i32)0)
                {
                i32 err = (i32)0;
                u32 el = (u32)4;
                getsockopt((i32)h, (i32)_SOCKET_SOL, (i32)_SOCKET_SO_ERROR, (u8*)&err, &el);
                ok = err == (i32)0;
                }
            }
        fcntl((i32)h, (i32)4, fl);
        return ok;
#endif
        }
#endif

    // TCP_NODELAY: a write leaves at once instead of waiting until the last
    // one is acknowledged. For a request/answer protocol of small frames:
    // against the peer's delayed acknowledgement that wait is ~40 ms a
    // round trip on Linux.
    void setNoDelay(void)
        {
#if !_SOCKET_NO_TCP
        if (!_open)
            return;
        i32 one = (i32)1;
#if OS_windows
        setsockopt((u64)_fd, (i32)6, (i32)1, (u8*)&one, (i32)4);    // IPPROTO_TCP, TCP_NODELAY
#else
        setsockopt((i32)_fd, (i32)6, (i32)1, (u8*)&one, (u32)4);    // IPPROTO_TCP, TCP_NODELAY
#endif
#endif
        }
    // The host's descriptor (a SOCKET on Windows), for a layer over the
    // connection such as TLS; -1 when closed.
    i64 fd(void)
        {
        return _fd;
        }

    // ── Serving ──────────────────────────────────────────────────────────

    // A listening socket on every IPv4 address, port `port` (the address is
    // reusable at once, so a restarted server binds again). Throws a
    // SocketError saying why when it cannot be. accept() takes connections.
    static Socket* listen(u16 port) throws
        {
        return Socket._listenOn(port, false);
        }

    // A listening socket on the loopback address 127.0.0.1 only, so nothing
    // off this machine can connect: what a native app's sign-in redirect
    // wants (RFC 8252 §7.3, §8.3). Port 0 asks the system for a free port;
    // localPort() says which it gave. Throws a SocketError as listen() does.
    static Socket* listenLoopback(u16 port) throws
        {
        return Socket._listenOn(port, true);
        }

    // The local port this socket is bound to (a listener's, or a connection's
    // own end), or 0 when it is closed or not bound.
    u16 localPort(void)
        {
#if _SOCKET_NO_TCP
        return (u16)0;
#else
        if (!_open)
            return (u16)0;
        u8 sa[16];
        for (u32 i = (u32)0; i < (u32)16; i = i + (u32)1)
            sa[i] = (u8)0;
#if OS_windows
        i32 len = (i32)16;
        if (getsockname((u64)_fd, &sa[0], &len) != (i32)0)
            return (u16)0;
#else
        u32 len = (u32)16;
        if (getsockname((i32)_fd, &sa[0], &len) != (i32)0)
            return (u16)0;
#endif
        // sin_port, big-endian, at the same offset in every layout.
        return (u16)(((u16)sa[2] << (u16)8) | (u16)sa[3]);
#endif
        }

    static Socket* _listenOn(u16 port, bool loopback) throws
        {
#if _SOCKET_NO_TCP
        throw new SocketError(String.withCString("no TCP sockets on this platform"));
        return (Socket*)0;
#else
        if (!_socket_startup())
            throw new SocketError(String.withCString("Winsock would not start"));
        // sockaddr_in: 16 bytes. BSD puts a length byte first; Linux and
        // Windows a 16-bit family. AF_INET is 2, the port is big-endian.
        u8 sa[16];
        for (u32 i = (u32)0; i < (u32)16; i = i + (u32)1)
            sa[i] = (u8)0;
#if OS_windows || ARCH_x86_64 || OS_linux || OS_android
        sa[0] = (u8)2;
#else
        sa[0] = (u8)16;
        sa[1] = (u8)2;
#endif
        sa[2] = (u8)(port >> (u16)8);
        sa[3] = (u8)(port & (u16)255);
        // sin_addr, big-endian: 0.0.0.0 (every address) or 127.0.0.1.
        if (loopback)
            {
            sa[4] = (u8)127;
            sa[7] = (u8)1;
            }
        i32 one = (i32)1;
#if OS_windows
        u64 h = socket((i32)2, (i32)1, (i32)0);
        if (h == (u64)0xFFFFFFFFFFFFFFFF)
            throw new SocketError(String.withCString("cannot make a socket"));
        // SO_EXCLUSIVEADDRUSE, not SO_REUSEADDR: on Windows the latter lets a
        // SECOND process bind the same port while a listener holds it, and
        // connections then reach either server (two sweeps running the
        // websocket fixture at once shared one port). Exclusive use is what
        // SO_REUSEADDR means on every other platform, and a port whose last
        // connection is in TIME_WAIT can still be bound.
        i32 exclusive = (i32)1;
        setsockopt(h, (i32)0xFFFF, (i32)0 - (i32)5, (u8*)&exclusive, (i32)4);   // SO_EXCLUSIVEADDRUSE (~SO_REUSEADDR)
        if (!_socket_bindListenFd((i64)h, &sa[0], (u32)16))
            {
            closesocket(h);
            throw new SocketError(String.withCString("cannot listen on the port"));
            }
        i64 fd = (i64)h;
#else
        i32 h = socket((i32)2, (i32)1, (i32)0);
        if (h < (i32)0)
            throw new SocketError(String.withCString("cannot make a socket"));
#if ARCH_x86_64 || OS_linux || OS_android
        setsockopt(h, (i32)1, (i32)2, (u8*)&one, (u32)4);                    // SOL_SOCKET, SO_REUSEADDR
#else
        setsockopt(h, (i32)0xFFFF, (i32)4, (u8*)&one, (u32)4);
#endif
        if (!_socket_bindListenFd((i64)h, &sa[0], (u32)16))
            {
            _socket_closeFd((i64)h);
            throw new SocketError(String.withCString("cannot listen on the port"));
            }
        i64 fd = (i64)h;
#endif
        Socket* s = new Socket();
        s._fd = fd;
        s._open = true;
        return s;
#endif
        }

    // The next connection to a listening socket, waiting up to `ms` for one
    // (-1: as long as it takes); null when none came in time, or on failure.
    Socket* accept(i32 ms)
        {
#if _SOCKET_NO_TCP
        return (Socket*)0;
#else
        if (!_open || !waitReadable(ms))
            return (Socket*)0;
        u8 sa[128];
#if OS_windows
        i32 len = (i32)128;
        u64 h = accept((u64)_fd, &sa[0], &len);
        if (h == (u64)0xFFFFFFFFFFFFFFFF)
            return (Socket*)0;
        i64 fd = (i64)h;
#else
        u32 len = (u32)128;
        i32 h = accept((i32)_fd, &sa[0], &len);
        if (h < (i32)0)
            return (Socket*)0;
        i64 fd = (i64)h;
#endif
        Socket* s = new Socket();
        s._fd = fd;
        s._open = true;
#if _SOCKET_UNIX
        if (_unix)
            fcntl((i32)fd, (i32)2, (i32)1);                                 // F_SETFD, FD_CLOEXEC
#endif
#if !OS_windows && !OS_linux && !OS_android
        i32 one = (i32)1;
        setsockopt((i32)fd, (i32)0xFFFF, (i32)0x1022, (u8*)&one, (u32)4);  // SO_NOSIGPIPE
#endif
        return s;
#endif
        }

    // Exactly n bytes, waiting up to `ms` for each piece to arrive (-1: as
    // long as it takes); false when the connection closed or time ran out.
    bool readExact(u8* p, u32 n, i32 ms)
        {
        u32 got = (u32)0;
        while (got < n)
            {
            if (!waitReadable(ms))
                return false;
            i32 r = read(p + got, n - got);
            if (r < (i32)0)
                return false;
            if (r == (i32)0 && !_open)
                return false;
            got = got + (u32)r;
            }
        return true;
        }

    // ── Unix-domain sockets ──────────────────────────────────────────────
    //
    // A stream socket at a path, between processes on this machine: Linux,
    // Android and macOS (elsewhere connectUnix and listenUnix throw). The
    // kernel says who the peer is (peer), and descriptors can travel with
    // the bytes (writeWithFds, readWithFds). These sockets are close-on-exec,
    // so a program they start does not inherit them.
    //
    // A listener's socket file is made 0600 after bind; the directory it is
    // in decides who can reach it at all, so make that 0700 when only this
    // user should. A socket file left by a listener that has gone makes bind
    // fail: remove it first (connecting to it fails when nobody listens).

    // A connection to the Unix-domain socket at `path`. Throws a SocketError
    // saying why when it cannot be made.
    static Socket* connectUnix(String* path) throws
        {
#if !_SOCKET_UNIX
        throw new SocketError(String.withCString("no Unix-domain sockets on this platform"));
        return (Socket*)0;
#else
        u8 sa[112];
        u32 len = Socket._unixAddr(path, &sa[0]);
        if (len == (u32)0)
            throw new SocketError(Socket._unixPathTooLong());
        i32 h = Socket._unixSocketFd();
        if (h < (i32)0)
            throw new SocketError(String.withCString("cannot make a socket"));
        if (!_socket_connectFd((i64)h, &sa[0], len))
            {
            _socket_closeFd((i64)h);
            String* m = String.withCString("cannot connect to the socket ");
            m.append(path);
            throw new SocketError(m);
            }
        Socket* s = new Socket();
        s._fd = (i64)h;
        s._open = true;
        return s;
#endif
        }

    // A socket over a descriptor this process already has (a socket pair's
    // end): the Socket owns it and close() closes it. Null where there are
    // no Unix-domain sockets or the descriptor is negative. On macOS SIGPIPE
    // is switched off for writes, as connect does.
    static Socket* fromFd(i32 fd)
        {
#if _SOCKET_UNIX
        if (fd < (i32)0)
            return (Socket*)0;
#if OS_macos || OS_ios
        i32 one = (i32)1;
        setsockopt(fd, (i32)0xFFFF, (i32)0x1022, (u8*)&one, (u32)4);      // SO_NOSIGPIPE
#endif
        Socket* s = new Socket();
        s._fd = (i64)fd;
        s._open = true;
        s._unix = true;
        return s;
#else
        return (Socket*)0;
#endif
        }

    // Whether a descriptor survives exec (close-on-exec), for a socket pair
    // whose child end is inherited by a program this one starts.
    static void setCloseOnExec(i32 fd, bool on)
        {
#if _SOCKET_UNIX
        fcntl(fd, (i32)2, on ? (i32)1 : (i32)0);                            // F_SETFD, FD_CLOEXEC
#endif
        }

    // Closes a descriptor this process owns (a socket pair's end before it
    // becomes a Socket, or one received with writeWithFds and refused).
    static void closeFd(i32 fd)
        {
#if _SOCKET_UNIX
        if (fd >= (i32)0)
            _socket_closeFd((i64)fd);
#endif
        }

    // A socket listening at `path`, its file made 0600. accept() takes the
    // connections. Throws a SocketError saying why when it cannot be made.
    static Socket* listenUnix(String* path) throws
        {
#if !_SOCKET_UNIX
        throw new SocketError(String.withCString("no Unix-domain sockets on this platform"));
        return (Socket*)0;
#else
        u8 sa[112];
        u32 len = Socket._unixAddr(path, &sa[0]);
        if (len == (u32)0)
            throw new SocketError(Socket._unixPathTooLong());
        i32 h = Socket._unixSocketFd();
        if (h < (i32)0)
            throw new SocketError(String.withCString("cannot make a socket"));
        if (!_socket_bindListenFd((i64)h, &sa[0], len))
            {
            _socket_closeFd((i64)h);
            String* m = String.withCString("cannot listen on ");
            m.append(path);
            m.appendCString(" (a file is there already, or its directory is missing)");
            throw new SocketError(m);
            }
        chmod(path.cString(), (u32)0x180);                                 // 0600
        Socket* s = new Socket();
        s._fd = (i64)h;
        s._open = true;
        s._unix = true;
        return s;
#endif
        }

    // Sends every byte, the descriptors fds[0 .. nfds) going with the first
    // ones (at most 16; the peer gets its own copies, and these stay open
    // here). n must be at least 1. False when the connection has gone (it is
    // then closed), or for too many descriptors, or on a TCP connection.
    bool writeWithFds(u8* p, u32 n, i32* fds, u32 nfds)
        {
#if !_SOCKET_UNIX
        return false;
#else
        if (!_open || n == (u32)0 || nfds > (u32)_SOCKET_MAX_FDS)
            return false;
        if (nfds == (u32)0)
            return write(p, n);
        u8 cbuf[_SOCKET_CMSG_BUF];
        for (u32 i = (u32)0; i < (u32)_SOCKET_CMSG_BUF; i = i + (u32)1)
            cbuf[i] = (u8)0;
        u32 clen = (u32)_SOCKET_CMSG_HDR + (u32)4 * nfds;
        u32 cspace = (clen + (u32)(_SOCKET_CMSG_ALIGN - 1)) & ~(u32)(_SOCKET_CMSG_ALIGN - 1);
#if _SOCKET_UNIX_LINUX
        u64* L = (u64*)&cbuf[0];
        L[0] = (u64)clen;
#else
        u32* L = (u32*)&cbuf[0];
        L[0] = clen;
#endif
        i32* hd = (i32*)&cbuf[_SOCKET_CMSG_HDR - 8];
        hd[0] = (i32)_SOCKET_SOL_SOCKET;
        hd[1] = (i32)1;                                                     // SCM_RIGHTS
        i32* fd = (i32*)&cbuf[_SOCKET_CMSG_HDR];
        for (u32 i = (u32)0; i < nfds; i = i + (u32)1)
            fd[i] = fds[i];
        _SocketIov iov;
        iov.base = p;
        iov.len = (u64)n;
        _SocketMsg m;
        Socket._clearMsg(&m, &iov, &cbuf[0], cspace);
#if _SOCKET_UNIX_LINUX
        i64 put = sendmsg((i32)_fd, &m, (i32)0x4000);                       // MSG_NOSIGNAL
#else
        i64 put = sendmsg((i32)_fd, &m, (i32)0);
#endif
        if (put <= (i64)0)
            {
            close();
            return false;
            }
        if ((u64)put < (u64)n)
            return write(p + (u32)put, n - (u32)put);
        return true;
#endif
        }

    // As read, also taking the descriptors that came with these bytes: up
    // to maxFds of them into fds and their count into nfds[0] (any beyond
    // maxFds are closed). They are this process's own, close-on-exec: close
    // them when done. A message whose descriptors did not all fit in the
    // kernel's buffer closes the connection and returns -1.
    i32 readWithFds(u8* p, u32 cap, i32* fds, u32 maxFds, u32* nfds)
        {
        nfds[0] = (u32)0;
#if !_SOCKET_UNIX
        return (i32)-1;
#else
        if (!_open)
            return (i32)-1;
        if (cap == (u32)0 || !waitReadable((i32)0))
            return (i32)0;
        u8 cbuf[_SOCKET_CMSG_BUF];
        for (u32 i = (u32)0; i < (u32)_SOCKET_CMSG_BUF; i = i + (u32)1)
            cbuf[i] = (u8)0;
        _SocketIov iov;
        iov.base = p;
        iov.len = (u64)cap;
        _SocketMsg m;
        Socket._clearMsg(&m, &iov, &cbuf[0], (u32)_SOCKET_CMSG_BUF);
#if _SOCKET_UNIX_LINUX
        i64 got = recvmsg((i32)_fd, &m, (i32)0x40000000);                   // MSG_CMSG_CLOEXEC
#else
        i64 got = recvmsg((i32)_fd, &m, (i32)0);
#endif
        if (got <= (i64)0)
            {
            close();
            return (i32)-1;
            }
        u32 total = (u32)m.controllen;
        u32 kept = (u32)0;
        u32 off = (u32)0;
        while (off + (u32)_SOCKET_CMSG_HDR <= total)
            {
#if _SOCKET_UNIX_LINUX
            u64* L = (u64*)&cbuf[off];
            u32 len = (u32)L[0];
#else
            u32* L = (u32*)&cbuf[off];
            u32 len = L[0];
#endif
            if (len < (u32)_SOCKET_CMSG_HDR || off + len > total)
                break;
            i32* hd = (i32*)&cbuf[off + (u32)_SOCKET_CMSG_HDR - (u32)8];
            if (hd[0] == (i32)_SOCKET_SOL_SOCKET && hd[1] == (i32)1)        // SCM_RIGHTS
                {
                i32* r = (i32*)&cbuf[off + (u32)_SOCKET_CMSG_HDR];
                u32 k = (len - (u32)_SOCKET_CMSG_HDR) / (u32)4;
                for (u32 j = (u32)0; j < k; j = j + (u32)1)
                    {
                    i32 f = r[j];
#if !_SOCKET_UNIX_LINUX
                    fcntl(f, (i32)2, (i32)1);                               // F_SETFD, FD_CLOEXEC
#endif
                    if (kept < maxFds)
                        {
                        fds[kept] = f;
                        kept = kept + (u32)1;
                        }
                    else
                        _socket_closeFd((i64)f);
                    }
                }
            off = off + ((len + (u32)(_SOCKET_CMSG_ALIGN - 1)) & ~(u32)(_SOCKET_CMSG_ALIGN - 1));
            }
        if ((m.flags & (i32)_SOCKET_MSG_CTRUNC) != (i32)0)
            {
            for (u32 j = (u32)0; j < kept; j = j + (u32)1)
                _socket_closeFd((i64)fds[j]);
            close();
            return (i32)-1;
            }
        nfds[0] = kept;
        return (i32)got;
#endif
        }

    // Linux: have the kernel say who wrote what arrives on this connection
    // (SO_PASSCRED, and SO_PASSPIDFD from Linux 6.5), for readCredited.
    // Call it before the peer writes. peer() names whoever called listen,
    // which for a socket that systemd made is systemd; this names the
    // process that wrote the bytes.
    void passCredentials(void)
        {
#if _SOCKET_UNIX_LINUX
        if (!_open)
            return;
        i32 one = (i32)1;
        setsockopt((i32)_fd, (i32)1, (i32)16, (u8*)&one, (u32)4);           // SO_PASSCRED
        setsockopt((i32)_fd, (i32)1, (i32)76, (u8*)&one, (u32)4);           // SO_PASSPIDFD
#endif
        }

    // As read, also noting who wrote the first of these bytes, as the kernel
    // recorded it (Linux, after passCredentials): sender() says. The
    // descriptors that came with the bytes are kept for takeFds; more than
    // fit in one message's worth closes the connection.
    i32 readCredited(u8* p, u32 cap)
        {
        _sender = (SocketPeer*)0;
#if !_SOCKET_UNIX_LINUX
        return read(p, cap);
#else
        if (!_open)
            return (i32)-1;
        if (cap == (u32)0 || !waitReadable((i32)0))
            return (i32)0;
        u8 cbuf[_SOCKET_CMSG_BUF];
        for (u32 i = (u32)0; i < (u32)_SOCKET_CMSG_BUF; i = i + (u32)1)
            cbuf[i] = (u8)0;
        _SocketIov iov;
        iov.base = p;
        iov.len = (u64)cap;
        _SocketMsg m;
        Socket._clearMsg(&m, &iov, &cbuf[0], (u32)_SOCKET_CMSG_BUF);
        i64 got = recvmsg((i32)_fd, &m, (i32)0x40000000);                   // MSG_CMSG_CLOEXEC
        if (got <= (i64)0)
            {
            close();
            return (i32)-1;
            }
        SocketPeer* who = (SocketPeer*)0;
        i32 pfd = (i32)-1;
        u32 total = (u32)m.controllen;
        u32 off = (u32)0;
        while (off + (u32)16 <= total)
            {
            u64* L = (u64*)&cbuf[off];
            u32 len = (u32)L[0];
            if (len < (u32)16 || off + len > total)
                break;
            i32* hd = (i32*)&cbuf[off + (u32)8];
            i32* cv = (i32*)&cbuf[off + (u32)16];
            i32 level = hd[0];
            i32 type = hd[1];
            if (level == (i32)1 && type == (i32)2 && len >= (u32)28)          // SCM_CREDENTIALS
                {
                i32 cpid = cv[0];
                i32 cuid = cv[1];
                i32 cgid = cv[2];
                who = new SocketPeer();
                who._pid = cpid;
                who._uid = (u32)cuid;
                who._gid = (u32)cgid;
                }
            else if (level == (i32)1 && type == (i32)4 && len >= (u32)20)     // SCM_PIDFD
                pfd = cv[0];
            else if (level == (i32)1 && type == (i32)1)                       // SCM_RIGHTS: kept for takeFds
                {
                if (_rx == (i32*)0)
                    _rx = new i32[_SOCKET_MAX_FDS];
                for (u32 j = (u32)0; j < (len - (u32)16) / (u32)4; j = j + (u32)1)
                    {
                    if (_rxCount < (u32)_SOCKET_MAX_FDS)
                        {
                        _rx[_rxCount] = cv[j];
                        _rxCount = _rxCount + (u32)1;
                        }
                    else
                        _socket_closeFd((i64)cv[j]);
                    }
                }
            off = off + ((len + (u32)7) & ~(u32)7);
            }
        if ((m.flags & (i32)_SOCKET_MSG_CTRUNC) != (i32)0)
            {
            // More came with the bytes than fit: what the kernel dropped is
            // gone, and what it kept cannot be trusted to be all of it.
            for (u32 i = (u32)0; i < _rxCount; i = i + (u32)1)
                _socket_closeFd((i64)_rx[i]);
            _rxCount = (u32)0;
            if (pfd >= (i32)0)
                _socket_closeFd((i64)pfd);
            close();
            return (i32)-1;
            }
        if (who != (SocketPeer*)0)
            who._pidfd = pfd;
        else if (pfd >= (i32)0)
            _socket_closeFd((i64)pfd);
        _sender = who;
        return (i32)got;
#endif
        }

    // The descriptors that came with what readCredited has read since the
    // last takeFds, at most max of them into out (any beyond max are
    // closed); how many. They are this process's own, close-on-exec: close
    // them when done. Any not taken are closed with the socket.
    u32 takeFds(i32* out, u32 max)
        {
        u32 n = (u32)0;
        for (u32 i = (u32)0; i < _rxCount; i = i + (u32)1)
            {
            if (n < max)
                {
                out[n] = _rx[i];
                n = n + (u32)1;
                }
#if _SOCKET_UNIX
            else
                _socket_closeFd((i64)_rx[i]);
#endif
            }
        _rxCount = (u32)0;
        return n;
        }

    // Who wrote what readCredited last read: their process, user and group,
    // and a pidfd where the kernel sent one. Null when nothing came with
    // those bytes, before any readCredited, and off Linux.
    SocketPeer* sender(void)
        {
        return _sender;
        }

    // Who is at the other end of a Unix-domain connection, from the kernel;
    // null for a TCP connection, a closed one, or where it cannot be asked.
    // For a listener systemd made, that is systemd: see passCredentials.
    SocketPeer* peer(void)
        {
#if !_SOCKET_UNIX
        return (SocketPeer*)0;
#else
        if (!_open)
            return (SocketPeer*)0;
        SocketPeer* r = new SocketPeer();
#if _SOCKET_UNIX_LINUX
        _SocketCred c;
        c.pid = (i32)0;
        c.uid = (u32)0;
        c.gid = (u32)0;
        u32 cl = (u32)12;
        if (getsockopt((i32)_fd, (i32)1, (i32)17, (u8*)&c, &cl) != (i32)0 || c.pid <= (i32)0)  // SO_PEERCRED
            return (SocketPeer*)0;
        r._pid = c.pid;
        r._uid = c.uid;
        r._gid = c.gid;
        i32 pfd = (i32)-1;
        u32 pl = (u32)4;
        if (getsockopt((i32)_fd, (i32)1, (i32)77, (u8*)&pfd, &pl) != (i32)0)                   // SO_PEERPIDFD
            pfd = (i32)-1;
        if (pfd < (i32)0)
            {
            pfd = (i32)syscall((i64)434, (i64)c.pid, (i64)0);             // pidfd_open
            if (pfd >= (i32)0 && Socket._hungUp((i32)_fd))
                {
                _socket_closeFd((i64)pfd);
                pfd = (i32)-1;
                }
            }
        r._pidfd = pfd;
#else
        i32 pid = (i32)0;
        u32 pl = (u32)4;
        if (getsockopt((i32)_fd, (i32)0, (i32)2, (u8*)&pid, &pl) != (i32)0)                     // SOL_LOCAL, LOCAL_PEERPID
            return (SocketPeer*)0;
        u32 uid = (u32)0;
        u32 gid = (u32)0;
        if (getpeereid((i32)_fd, &uid, &gid) != (i32)0)
            return (SocketPeer*)0;
#if OS_macos || OS_ios
        // The peer's audit token (Darwin 18 and later): the process the
        // system's code signing names as the one at the other end.
        Data* tok = Data.withLength((u32)32);
        u32 tl = (u32)32;
        if (getsockopt((i32)_fd, (i32)0, (i32)6, tok.bytes(), &tl) == (i32)0 && tl == (u32)32)   // SOL_LOCAL, LOCAL_PEERTOKEN
            r._token = tok;
#endif
        r._pid = pid;
        r._uid = uid;
        r._gid = gid;
#endif
        return r;
#endif
        }

#if _SOCKET_UNIX
    // sockaddr_un for `path` into sa (112 bytes); its length, or 0 when the
    // path is empty or too long.
    static u32 _unixAddr(String* path, u8* sa)
        {
        if (path == 0)
            return (u32)0;
        u32 n = path.byteLength();
        if (n == (u32)0 || n >= (u32)_SOCKET_SUN_PATH)
            return (u32)0;
        for (u32 i = (u32)0; i < (u32)112; i = i + (u32)1)
            sa[i] = (u8)0;
        u8* c = path.cString();
        for (u32 i = (u32)0; i < n; i = i + (u32)1)
            sa[(u32)2 + i] = c[i];
        u32 len = (u32)2 + n + (u32)1;
#if _SOCKET_UNIX_LINUX
        sa[0] = (u8)1;                                                      // AF_UNIX, a 16-bit family
#else
        sa[0] = (u8)len;                                                    // sun_len, then the family
        sa[1] = (u8)1;
#endif
        return len;
        }

    static String* _unixPathTooLong(void)
        {
        return String.withFormat("a Unix socket path is 1 to %d bytes", (i32)_SOCKET_SUN_PATH - (i32)1);
        }

    // A Unix-domain stream socket, close-on-exec (and, on macOS, without
    // SIGPIPE); -1 when none can be made.
    static i32 _unixSocketFd(void)
        {
#if _SOCKET_UNIX_LINUX
        return socket((i32)1, (i32)1 | (i32)0x80000, (i32)0);              // AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC
#else
        i32 h = socket((i32)1, (i32)1, (i32)0);
        if (h >= (i32)0)
            {
            fcntl(h, (i32)2, (i32)1);                                       // F_SETFD, FD_CLOEXEC
            i32 one = (i32)1;
            setsockopt(h, (i32)0xFFFF, (i32)0x1022, (u8*)&one, (u32)4);    // SO_NOSIGPIPE
            }
        return h;
#endif
        }

    static void _clearMsg(_SocketMsg* m, _SocketIov* iov, u8* control, u32 controllen)
        {
        m.name = (pointer)0;
        m.namelen = (u32)0;
        m._pad0 = (u32)0;
        m.iov = iov;
        m.control = control;
        m.flags = (i32)0;
        m._pad1 = (i32)0;
#if _SOCKET_UNIX_LINUX
        m.iovlen = (u64)1;
        m.controllen = (u64)controllen;
#else
        m.iovlen = (i32)1;
        m.controllen = controllen;
#endif
        }

#if _SOCKET_UNIX_LINUX
    // Whether the peer has hung up (POLLRDHUP or POLLHUP), without waiting.
    static bool _hungUp(i32 fd)
        {
        _SocketPoll p;
        p.fd = fd;
        p.events = (i16)0x2000;                                             // POLLRDHUP
        p.revents = (i16)0;
#if LIBC_glibc || LIBC_musl
        i32 r = poll((pointer)&p, (u64)1, (i32)0);
#else
        i32 r = poll((pointer)&p, (u32)1, (i32)0);
#endif
        return r > (i32)0 && ((i32)p.revents & ((i32)0x2000 | (i32)0x0010)) != (i32)0;   // POLLRDHUP, POLLHUP
        }
#endif
#endif

    // ── Writing ──────────────────────────────────────────────────────────

    // Sends every byte; false when the connection has gone (it is then
    // closed).
    bool write(u8* p, u32 n)
        {
#if _SOCKET_NO_TCP
        return false;
#else
        // An array a GPU run kept on its device comes back first (#15).
#if ARCH_arm64 || ARCH_x86_64 || OS_windows
        if (n > (u32)0)
            {
            memchr((pointer)p, (i32)0, (u64)1);
            memchr((pointer)(p + (n - (u32)1)), (i32)0, (u64)1);
            }
#endif
        if (!_open)
            return false;
        u32 done = (u32)0;
        while (done < n)
            {
#if OS_windows
            i32 put = send((u64)_fd, p + done, (i32)(n - done), (i32)0);
            if (put <= (i32)0)
                {
                close();
                return false;
                }
            done = done + (u32)put;
#elif ARCH_x86_64 || OS_linux || OS_android
            i64 put = send((i32)_fd, p + done, (u64)(n - done), (i32)0x4000);   // MSG_NOSIGNAL
            if (put <= (i64)0)
                {
                close();
                return false;
                }
            done = done + (u32)put;
#else
            i64 put = send((i32)_fd, p + done, (u64)(n - done), (i32)0);
            if (put <= (i64)0)
                {
                close();
                return false;
                }
            done = done + (u32)put;
#endif
            }
        return true;
#endif
        }

    bool writeData(Data* d)
        {
        return d != 0 && write(d.bytes(), d.length());
        }

    // The String's UTF-8 bytes, without a terminator.
    bool writeString(String* s)
        {
        return s != 0 && write(s.cString(), s.byteLength());
        }

    // ── Reading ──────────────────────────────────────────────────────────

    // Waits up to `ms` milliseconds (0: not at all, -1: for as long as it
    // takes) for something to read or for the peer to go; true when read
    // would return something other than 0.
    bool waitReadable(i32 ms)
        {
#if _SOCKET_NO_TCP
        return true;
#else
        if (!_open)
            return true;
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

    // What has arrived, without waiting: the byte count (up to cap), 0 when
    // nothing has yet, -1 when the peer has closed the connection or it
    // failed (it is then closed).
    i32 read(u8* p, u32 cap)
        {
#if _SOCKET_NO_TCP
        return (i32)-1;
#else
        if (!_open)
            return (i32)-1;
        if (cap == (u32)0 || !waitReadable((i32)0))
            return (i32)0;
#if OS_windows
        i32 got = recv((u64)_fd, p, (i32)cap, (i32)0);
#else
        i32 got = (i32)recv((i32)_fd, p, (u64)cap, (i32)0);
#endif
        if (got <= (i32)0)
            {
            close();
            return (i32)-1;
            }
        return got;
#endif
        }

    // What has arrived, up to `max` bytes, as Data: empty when nothing has
    // yet, null when the connection is closed.
    Data* readAvailable(u32 max)
        {
        u8* buf = new u8[max == (u32)0 ? (u32)1 : max];
        i32 got = read(buf, max);
        Data* d = (Data*)0;
        if (got >= (i32)0)
            d = Data.withBytes(buf, (u32)got);
        __arc_release((pointer)buf);
        return d;
        }

    // ── Closing ──────────────────────────────────────────────────────────

    void close(void)
        {
#if _SOCKET_UNIX
        for (u32 i = (u32)0; i < _rxCount; i = i + (u32)1)
            _socket_closeFd((i64)_rx[i]);
        _rxCount = (u32)0;
#endif
#if !_SOCKET_NO_TCP
        if (_open)
            _socket_closeFd(_fd);
#endif
        _open = false;
        _fd = (i64)-1;
        }

    void dealloc(void)
        {
        close();
#if _SOCKET_UNIX
        if (_rx != (i32*)0)
            delete _rx;
        _rx = (i32*)0;
#endif
        }
    }
