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

// IPCUnix.xc — IPC's Linux transport: a Unix-domain stream socket.
//
// The worker listens at $XDG_RUNTIME_DIR/xc-ipc/<name>.sock (the directory
// 0700). It listens when systemd hands it the socket (LISTEN_PID and
// LISTEN_FDS: fd 3), or when XC_IPC_SERVE names the service, for a worker
// started some other way (a container, a test). A program that serves only
// in its own process listens nowhere.
//
// Every message is one IPCMessage (IPC.xc), its header carrying the payload's
// length, so the stream needs no framing of its own. A call that wants a
// reply carries a call id the reply repeats; id 0 wants none.
//
// Each side checks the other from what the kernel says about it: its user,
// and its executable as its process maps it (/proc/<pid>/exe opened, then
// the peer's pidfd checked so a reused pid is not taken for it). The worker
// checks a client when it accepts it (Socket.peer: the process that
// connected). The client checks the worker from the credentials the kernel
// attaches to the worker's first answer (Socket.passCredentials), before any
// call goes out: the process that listens may not be the worker, since
// systemd listens for a worker it starts on demand. Requirements: sameUser, executableHash
// (the SHA-256 of that executable), installedAt (that executable is the file
// at a path whose every directory root owns and nobody else can write),
// none, and their and/or. The defaults: a worker serves this user's
// programs; a client wants the executable IPC.install recorded, else this
// user's.
//
// IPC.install writes a systemd user service for the worker: <name>.socket
// (ListenStream=%t/xc-ipc/<name>.sock) and <name>.service in
// ~/.config/systemd/user, each marked as written by IPC.install, records the
// worker's SHA-256 and path in ~/.local/share/xc-ipc, and enables the socket.
// systemd then starts the worker with the first connection, handing it the
// socket, and again after it exits. IPC.uninstall undoes exactly that.
//
// IPC.xc imports this file on Linux; nothing else should.

// IPC.xc imports this file at its end; importing it here as well (taken
// once) keeps this file complete when it is read on its own.
#import "IPC.xc"
#import "Socket.xc"
#import "Sha256.xc"
#import "Memory.xc"
#import "Thread.xc"
#import "Files.xc"

i32 open(u8* path, i32 flags, ...);
i32 fstat(i32 fd, u8* st);
i32 stat(u8* path, u8* st);
i64 pread(i32 fd, u8* buf, u64 n, i64 offset);
i32 mkdir(u8* path, u32 mode);
u32 geteuid(void);
i32 getpid(void);
i32 unlink(u8* path);
// pidfd_send_signal (424) and pidfd_open (434) are made by number through
// syscall (Socket.xc): not every C library a program links has the
// functions (a static link's, or an older glibc).
// systemctl with its error stream sent away (IPCUnix._systemctl); the file
// actions are a structure of 80 bytes in glibc and in musl.
i32 posix_spawn_file_actions_init(pointer fa);
i32 posix_spawn_file_actions_addopen(pointer fa, i32 fd, u8* path, i32 flags, u32 mode);
i32 posix_spawn_file_actions_destroy(pointer fa);

// What stat says of a file, in the two Linux layouts (x86-64, and the
// generic one arm64 uses).
class IPCUnixStat
    {
    u64 dev;
    u64 ino;
    u32 mode;
    u32 uid;
    i64 size;

    static IPCUnixStat* _from(u8* b)
        {
        IPCUnixStat* s = new IPCUnixStat();
        u64* q = (u64*)&b[0];
        u32* w = (u32*)&b[0];
        i64* z = (i64*)&b[0];
        s.dev = q[0];
        s.ino = q[1];
#if ARCH_x86_64
        s.mode = w[6];
        s.uid = w[7];
#else
        s.mode = w[4];
        s.uid = w[6];
#endif
        s.size = z[6];
        return s;
        }

    static IPCUnixStat* ofFd(i32 fd)
        {
        u8 b[160];
        if (fstat(fd, &b[0]) != (i32)0)
            return (IPCUnixStat*)0;
        return IPCUnixStat._from(&b[0]);
        }

    static IPCUnixStat* ofPath(String* path)
        {
        u8 b[160];
        if (stat(path.cString(), &b[0]) != (i32)0)
            return (IPCUnixStat*)0;
        return IPCUnixStat._from(&b[0]);
        }
    }

// The running image of a peer, and what the requirements ask of it.
class IPCUnixPeer
    {
    SocketPeer* peer;
    i32 _exe;           // /proc/<pid>/exe, opened once; -1 until then, -2 when it cannot be
    String* _hash;

    static IPCUnixPeer* of(SocketPeer* p)
        {
        IPCUnixPeer* u = new IPCUnixPeer();
        u.peer = p;
        u._exe = (i32)-1;
        return u;
        }

    // The executable the peer runs, as its process maps it: -2 when it
    // cannot be opened, or the process is no longer the one that connected.
    i32 _image(void)
        {
        if (_exe != (i32)-1)
            return _exe;
        _exe = (i32)-2;
        String* path = String.withFormat("/proc/%d/exe", peer.pid());
        i32 fd = open(path.cString(), (i32)0x80000);            // O_RDONLY | O_CLOEXEC
        if (fd < (i32)0)
            return _exe;
        // Still the process that connected: a pidfd names it, not its pid.
        if (peer.pidfd() >= (i32)0 && syscall((i64)424, (i64)peer.pidfd(), (i64)0, (i64)0, (i64)0) != (i64)0)   // pidfd_send_signal
            {
            _socket_closeFd((i64)fd);
            return _exe;
            }
        _exe = fd;
        return _exe;
        }

    // The SHA-256 of the peer's executable, lowercase hex; null when it
    // cannot be read.
    String* hash(void)
        {
        if (_hash != (String*)0)
            return _hash;
        i32 fd = _image();
        if (fd < (i32)0)
            return (String*)0;
        IPCUnixStat* st = IPCUnixStat.ofFd(fd);
        if (st == (IPCUnixStat*)0 || st.size < (i64)0 || st.size > (i64)$7FFFFFFF)
            return (String*)0;
        u32 n = (u32)st.size;
        Data* d = Data.withLength(n);
        u32 got = (u32)0;
        while (got < n)
            {
            i64 r = pread(fd, d.bytes() + got, (u64)(n - got), (i64)got);
            if (r <= (i64)0)
                return (String*)0;
            got = got + (u32)r;
            }
        _hash = Sha256.hex(d.bytes(), n);
        return _hash;
        }

    // Why the peer is not installed at `path`, or null when it is.
    String* _notAt(String* path)
        {
        i32 fd = _image();
        if (fd < (i32)0)
            return String.withCString("its executable cannot be read");
        IPCUnixStat* img = IPCUnixStat.ofFd(fd);
        IPCUnixStat* at = IPCUnixStat.ofPath(path);
        if (img == (IPCUnixStat*)0 || at == (IPCUnixStat*)0 || img.dev != at.dev || img.ino != at.ino)
            return String.withFormat("it is not the program at %s", path.cString());
        // The path and every directory above it: root's, writable by no one else.
        String* p = path;
        while (p.byteLength() > (u32)0)
            {
            IPCUnixStat* s = IPCUnixStat.ofPath(p);
            if (s == (IPCUnixStat*)0 || s.uid != (u32)0 || (s.mode & (u32)0x12) != (u32)0)  // group or other may write
                return String.withFormat("%s is not root's alone", p.cString());
            if (p.byteLength() == (u32)1)
                break;
            p = IPCUnixPeer._parent(p);
            }
        return (String*)0;
        }

    // The directory `p` is in: "/" for "/x", "" for a name with no slash.
    static String* _parent(String* p)
        {
        u8* c = p.cString();
        u32 n = p.byteLength();
        while (n > (u32)0 && c[n - (u32)1] != (u8)'/')
            n = n - (u32)1;
        if (n == (u32)0)
            return String.withCString("");
        if (n == (u32)1)
            return String.withCString("/");
        return p.substringBytes((u32)0, n - (u32)1);
        }

    // Why the peer does not meet `r`, or null when it does.
    String* why(IPCRequirement* r)
        {
        String* what = r.kind();
        if (what.equals(String.withCString("none")))
            return (String*)0;
        if (what.equals(String.withCString("sameUser")))
            return peer.uid() == geteuid() ? (String*)0 : String.withCString("it runs as another user");
        if (what.equals(String.withCString("executableHash")))
            {
            String* h = hash();
            if (h == (String*)0)
                return String.withCString("its executable cannot be read");
            return h.equals(r.value().lowercased()) ? (String*)0
                 : String.withFormat("its executable's SHA-256 is %s, not %s", h.cString(), r.value().cString());
            }
        if (what.equals(String.withCString("installedAt")))
            return _notAt(r.value());
        if (what.equals(String.withCString("and")))
            {
            String* a = why(r._a);
            return a != (String*)0 ? a : why(r._b);
            }
        if (what.equals(String.withCString("or")))
            {
            String* a = why(r._a);
            if (a == (String*)0)
                return (String*)0;
            String* b = why(r._b);
            return b == (String*)0 ? (String*)0 : String.withFormat("%s; and %s", a.cString(), b.cString());
            }
        return String.withFormat("IPCRequirement.%s is not available on Linux", what.cString());
        }

    void dealloc(void)
        {
        if (_exe >= (i32)0)
            _socket_closeFd((i64)_exe);
        _exe = (i32)-2;
        }
    }

// One message to or from a socket.
class IPCUnixWire
    {
    // Writes one message, its SharedBuffers as sealed memfds beside it
    // (SharedBuffer._takeFd; each sender's buffer is emptied). 0 when it
    // went, 1 when the connection has gone, 2 when there are more buffers
    // than a message carries, 3 when no memfd could be made for one: nothing
    // is sent then.
    static i32 put(Socket* s, Mutex* lock, u16 kind, u64 id, u32 method, Data* payload)
        {
        IPCMessage* m = IPCMessage.make(kind, id, method, payload);
        Array* bs = IPCPayload.of(payload);
        u32 nb = bs == (Array*)0 ? (u32)0 : bs.count();
        if (nb > IPCMessage.maxDescriptors())
            return (i32)2;
        i32 fds[64];                    // IPCMessage.maxDescriptors()
        for (u32 i = (u32)0; i < nb; i++)
            {
            fds[i] = ((SharedBuffer*)bs.get(i))._takeFd();
            if (fds[i] < (i32)0)
                {
                for (u32 j = (u32)0; j < i; j++)
                    _socket_closeFd((i64)fds[j]);
                return (i32)3;
                }
            }
        m.descriptors = nb;
        Data* framed = m.encode();      // a secret payload's frame is secret storage too
        lock.lock();
        bool ok = nb == (u32)0 ? s.write(framed.bytes(), framed.length())
                               : s.writeWithFds(framed.bytes(), framed.length(), &fds[0], nb);
        lock.unlock();
        for (u32 i = (u32)0; i < nb; i++)
            _socket_closeFd((i64)fds[i]);   // the peer has its own copies
        return ok ? (i32)0 : (i32)1;
        }

    // Why put returned 2 or 3.
    static IPCError* _cannotSend(i32 rc)
        {
        return IPCError.withC(IPCError.tooLarge(), rc == (i32)3
            ? "IPC: a SharedBuffer could not be sent: no memfd could be made"
            : "IPC: a message carries at most 64 SharedBuffers on Linux, each in a memfd");
        }

    // The descriptors that came with a message, as read-only SharedBuffers;
    // null with `why` when one is not sealed against change (all closed).
    static Array* _regions(i32* fds, u32 n, IPCError** why)
        {
        Array* out = new Array();
        for (u32 i = (u32)0; i < n; i++)
            {
            SharedBuffer* b = SharedBuffer._fromFd(fds[i]);
            if (b == (SharedBuffer*)0)
                {
                for (u32 j = i + (u32)1; j < n; j++)
                    _socket_closeFd((i64)fds[j]);
                why[0] = IPCError.withC(IPCError.decodeFailed(), "IPC: a SharedBuffer that is not sealed against change");
                return (Array*)0;
                }
            out.add((Object*)b);
            }
        return out;
        }

    // The next message, waiting as long as it takes. Null when the
    // connection has closed (`why` null) or what came is not a message
    // (`why` says so, and the connection is closed). A message over the
    // limit is read and dropped: it comes back without its payload, `why`
    // saying it was too large, and the connection carries on. After the
    // read, s.sender() says who wrote it, where the kernel recorded that.
    static IPCMessage* take(Socket* s, CoderLimits* limits, IPCError** why)
        {
        why[0] = (IPCError*)0;
        u8 h[28];
        u32 have = (u32)0;
        // readCredited is the read: the descriptors of the message's
        // SharedBuffers come with the first bytes (and, after
        // passCredentials, who wrote them).
        if (!s.waitReadable((i32)-1))
            return (IPCMessage*)0;
        i32 got = s.readCredited(&h[0], IPCMessage.headerBytes());
        if (got <= (i32)0)
            return (IPCMessage*)0;
        have = (u32)got;
        if (have < IPCMessage.headerBytes() && !s.readExact(&h[have], IPCMessage.headerBytes() - have, (i32)-1))
            return (IPCMessage*)0;
        u64 n = IPCMessage._get(&h[0], (u32)20, (u32)4);
        u32 cap = limits != (CoderLimits*)0 ? limits.maxBytes : (u32)16777216;
        i32 fds[64];                    // IPCMessage.maxDescriptors()
        u32 nf = s.takeFds(&fds[0], IPCMessage.maxDescriptors());
        if (n > (u64)$10000000 || h[0] != (u8)'x' || h[1] != (u8)'I' || h[2] != (u8)'P' || h[3] != (u8)'C')
            {
            for (u32 i = (u32)0; i < nf; i++)
                _socket_closeFd((i64)fds[i]);
            why[0] = IPCError.withC(IPCError.decodeFailed(), "IPC: not an IPC message, or one past any limit");
            s.close();
            return (IPCMessage*)0;
            }
        // The archive and the header: what a message within the limit needs.
        if (n > (u64)cap + (u64)65536)
            {
            for (u32 i = (u32)0; i < nf; i++)
                _socket_closeFd((i64)fds[i]);
            u8 junk[4096];
            u64 left = n;
            while (left > (u64)0)
                {
                u32 k = left > (u64)4096 ? (u32)4096 : (u32)left;
                if (!s.readExact(&junk[0], k, (i32)-1))
                    return (IPCMessage*)0;
                left = left - (u64)k;
                }
            why[0] = IPCError.with(IPCError.tooLarge(), String.withFormat("IPC: the message is %lu bytes, more than the limit of %u", n, cap));
            return IPCMessage.make((u16)IPCMessage._get(&h[0], (u32)6, (u32)2), IPCMessage._get(&h[0], (u32)8, (u32)8),
                                   (u32)IPCMessage._get(&h[0], (u32)16, (u32)4), (Data*)0);
            }
        u32 len = IPCMessage.headerBytes() + (u32)n;
        Data* f = Data.withLength(len);
        u8* b = f.bytes();
        for (u32 i = (u32)0; i < IPCMessage.headerBytes(); i++)
            b[i] = h[i];
        if (n > (u64)0 && !s.readExact(b + IPCMessage.headerBytes(), (u32)n, (i32)-1))
            {
            for (u32 i = (u32)0; i < nf; i++)
                _socket_closeFd((i64)fds[i]);
            return (IPCMessage*)0;
            }
        IPCMessage* m = IPCMessage.decode(b, (u64)len, nf, why);
        // decode copied a secret payload into secret storage; these bytes
        // are this transport's own.
        if (IPCMessage.holdsSecret(b + IPCMessage.headerBytes(), (u32)n))
            Memory.wipe((pointer)b, (u64)len);
        if (m == (IPCMessage*)0)
            {
            for (u32 i = (u32)0; i < nf; i++)
                _socket_closeFd((i64)fds[i]);
            s.close();
            return m;
            }
        if (nf > (u32)0)
            {
            Array* regions = IPCUnixWire._regions(&fds[0], nf, why);
            if (regions == (Array*)0)
                {
                s.close();
                return (IPCMessage*)0;
                }
            m.payload = (Data*)IPCPayload.with(m.payload, regions);
            }
        return m;
        }
    }

// A call sent and not yet answered.
class IPCUnixWait
    {
    u64 id;
    IPCPending* p;
    bool hello;
    }

class IPCUnixTransport : IPCTransport
    {
    IPCConnection* _owner;
    String* _name;
    IPCRequirement* _req;
    Socket* _sock;
    Mutex* _wl;         // one writer at a time
    Array* _waits;      // IPCUnixWait, under the connection's lock
    u64 _nextId;
    bool _closed;       // this side closed it
    bool _stale;        // the worker went away: the next call connects again
    bool _helloDone;
    IPCError* _refused;

    // Connects and checks the worker; null with c failed when it cannot.
    static IPCUnixTransport* open(IPCConnection* c, String* name, IPCRequirement* req)
        {
        IPCUnixTransport* t = new IPCUnixTransport();
        t._owner = c;
        t._name = name;
        t._req = req;
        t._wl = new Mutex();
        t._waits = new Array();
        IPCError* e = t._connect();
        if (e != (IPCError*)0)
            {
            c._fail(e);
            return (IPCUnixTransport*)0;
            }
        return t;
        }

    // A connection to the worker, checked; the reason when there is none.
    IPCError* _connect(void)
        {
        Socket* s = (Socket*)0;
        try
            {
            s = Socket.connectUnix(IPCUnix.socketPath(_name));
            }
        catch (SocketError e)
            {
            return IPC._nothingServes(_name);
            }
        // Who the worker is comes with its first answer (run checks it).
        s.passCredentials();
        _sock = s;
        _stale = false;
        _refused = (IPCError*)0;
        Thread* th = Thread.spawn(&self.run);
        th.detach();
        return (IPCError*)0;
        }

    void send(IPCConnection* c, IPCPending* p, u16 kind, Data* payload)
        {
        if (kind == IPCMessage.call() && _stale)
            {
            IPCError* e = _connect();
            if (e != (IPCError*)0)
                {
                c._replied(p, (Data*)0, (Error*)e);
                return;
                }
            if (!_rehello(c))
                {
                c._replied(p, (Data*)0, (Error*)c._why);
                return;
                }
            IPCError* bad = c._check(p.method);
            if (bad != (IPCError*)0)
                {
                c._replied(p, (Data*)0, (Error*)bad);
                return;
                }
            }
        _put(c, p, kind, payload, kind == IPCMessage.hello());
        }

    // A new worker's hello, before the call that found the old one gone.
    bool _rehello(IPCConnection* c)
        {
        IPCPending* h = new IPCPending();
        h.hasDone = true;
        h.wake = Sem.withCount((i32)0);
        IPCTimer* tm = IPCTimer.shared();
        tm.add(h, c._defaultTimeout);
        _put(c, h, IPCMessage.hello(), IPC._helloRecord(c._iface), true);
        h.wake.wait();
        tm.remove(h);
        if (!h.finished || h.error != (Error*)0)
            {
            c._fail(h.error != (Error*)0 ? IPCError.from(h.error)
                    : IPCError.withC(IPCError.timedOut(), "IPC: the worker did not answer the hello"));
            return false;
            }
        IPCHello* hello = IPCUnix.helloFrom(h.result);
        if (hello == (IPCHello*)0)
            {
            c._fail(IPCError.withC(IPCError.decodeFailed(), "IPC: the worker's hello is not one"));
            return false;
            }
        c._accept(hello);
        return !c._invalid;
        }

    void _put(IPCConnection* c, IPCPending* p, u16 kind, Data* payload, bool hello)
        {
        u64 id = (u64)0;
        IPCUnixWait* w = (IPCUnixWait*)0;
        if (p.hasDone || p.wake != (Sem*)0)
            {
            c._lock.lock();
            _nextId = _nextId + (u64)1;
            id = _nextId;
            w = new IPCUnixWait();
            w.id = id;
            w.p = p;
            w.hello = hello;
            _waits.add((Object*)w);
            c._lock.unlock();
            }
        i32 rc = IPCUnixWire.put(_sock, _wl, kind, id, p.method, payload);
        if (rc != (i32)0)
            {
            if (w != (IPCUnixWait*)0)
                _drop(w);
            c._replied(p, (Data*)0, (Error*)(rc >= (i32)2 ? IPCUnixWire._cannotSend(rc)
                                                         : IPCError.withC(IPCError.interrupted(), "IPC: the worker went away")));
            }
        }

    void _drop(IPCUnixWait* w)
        {
        _owner._lock.lock();
        for (u32 i = (u32)0; i < _waits.count(); i++)
            if (_waits.get(i) == (Object*)w)
                {
                _waits.removeAt(i);
                break;
                }
        _owner._lock.unlock();
        }

    IPCUnixWait* _take(u64 id)
        {
        IPCUnixWait* found = (IPCUnixWait*)0;
        _owner._lock.lock();
        for (u32 i = (u32)0; i < _waits.count(); i++)
            {
            IPCUnixWait* w = (IPCUnixWait*)_waits.get(i);
            if (w.id == id)
                {
                found = w;
                _waits.removeAt(i);
                break;
                }
            }
        _owner._lock.unlock();
        return found;
        }

    // The worker that wrote the first answer, checked against the
    // requirement: the reason it fails, or null.
    IPCError* _checkWorker(SocketPeer* who)
        {
        if (who == (SocketPeer*)0)
            return IPCError.withC(IPCError.authenticationFailed(), "IPC: the system does not say who the worker is");
        // No pidfd came with it (Linux before 6.5): one by pid, kept only
        // while the connection is up, as Socket.peer does.
        if (who._pidfd < (i32)0)
            {
            i32 pfd = (i32)syscall((i64)434, (i64)who.pid(), (i64)0);       // pidfd_open
            if (pfd >= (i32)0 && Socket._hungUp((i32)_sock._fd))
                {
                _socket_closeFd((i64)pfd);
                pfd = (i32)-1;
                }
            who._pidfd = pfd;
            }
        String* why = IPCUnixPeer.of(who).why(_req);
        if (why == (String*)0)
            return (IPCError*)0;
        return IPCError.with(IPCError.authenticationFailed(), String.withFormat("IPC: the worker fails the requirement: %s", why.cString()));
        }

    // The replies, until the connection closes. The first is checked before
    // anything is delivered: who wrote it must meet the requirement.
    void run(void)
        {
        Socket* s = _sock;
        bool first = true;
        while (true)
            {
            IPCError* why = (IPCError*)0;
            IPCMessage* m = IPCUnixWire.take(s, _owner._limits, &why);
            if (m == (IPCMessage*)0)
                break;
            if (first)
                {
                first = false;
                if (!(m.callId == (u64)0 && m.kind == IPCMessage.error()))
                    {
                    IPCError* bad = _checkWorker(s.sender());
                    if (bad != (IPCError*)0)
                        {
                        _refused = bad;
                        s.close();
                        break;
                        }
                    }
                }
            if (m.callId == (u64)0)
                {
                // The worker's only unasked message: it refused this program.
                if (m.kind == IPCMessage.error())
                    _refused = IPCError.from((Error*)_ipc_errorFrom(m.payload));
                continue;
                }
            IPCUnixWait* w = _take(m.callId);
            if (w == (IPCUnixWait*)0)
                continue;                       // a call that timed out
            if (why != (IPCError*)0)
                _owner._replied(w.p, (Data*)0, (Error*)why);
            else if (m.kind == IPCMessage.error())
                _owner._replied(w.p, (Data*)0, (Error*)_ipc_errorFrom(m.payload));
            else if (m.kind != (w.hello ? IPCMessage.helloAck() : IPCMessage.reply()))
                _owner._replied(w.p, (Data*)0, (Error*)IPCError.withC(IPCError.decodeFailed(), "IPC: the worker answered with the wrong kind of message"));
            else
                _owner._replied(w.p, m.payload, (Error*)0);
            }
        if (s != _sock || _closed)
            return;
        // The worker went away: what was in flight fails first, then
        // onInterrupted, and the next call connects again.
        _stale = true;
        _owner._lock.lock();
        Array* left = _waits;
        _waits = new Array();
        _owner._lock.unlock();
        IPCError* e = _refused != (IPCError*)0 ? _refused
                    : IPCError.withC(IPCError.interrupted(), "IPC: the worker exited or crashed during the call");
        for (u32 i = (u32)0; i < left.count(); i++)
            _owner._replied(((IPCUnixWait*)left.get(i)).p, (Data*)0, (Error*)e);
        if (_refused != (IPCError*)0)
            _owner._fail(_refused);
        else if (_helloDone)
            _owner._interrupted();
        }

    void close(void)
        {
        _closed = true;
        if (_sock != (Socket*)0)
            _sock.close();
        }
    }

// What IPCUnix._listener found: the socket, or why there is none.
class IPCUnixListen
    {
    Socket* sock;
    String* why;
    }

class IPCUnix
    {
    // ── Paths ───────────────────────────────────────────────────────────

    // Where this user's workers listen: $XDG_RUNTIME_DIR/xc-ipc, else
    // /tmp/xc-ipc-<uid>.
    static String* socketDir(void)
        {
        String* r = IPCUnix.runtimeDir();
        if (r == (String*)0)
            return String.withFormat("/tmp/xc-ipc-%u", geteuid());
        return String.withFormat("%s/xc-ipc", r.cString());
        }

    // This user's runtime directory: $XDG_RUNTIME_DIR, else /run/user/<uid>
    // when it is there and this user's (a process cron started has a
    // session's directory but not the variable), else null. systemd puts an
    // installed worker's socket there.
    static String* runtimeDir(void)
        {
        String* r = Platform.env(String.withCString("XDG_RUNTIME_DIR"));
        if (r.byteLength() > (u32)0)
            return r;
        String* d = String.withFormat("/run/user/%u", geteuid());
        IPCUnixStat* s = IPCUnixStat.ofPath(d);
        if (s != (IPCUnixStat*)0 && (s.mode & (u32)0xF000) == (u32)0x4000 && s.uid == geteuid())
            return d;
        return (String*)0;
        }

    // A name is letters, digits, '.', '-' and '_', at most 200 bytes: it
    // becomes a file name.
    static bool nameOK(String* n)
        {
        if (n == (String*)0 || n.byteLength() == (u32)0 || n.byteLength() > (u32)200)
            return false;
        for (u32 i = (u32)0; i < n.byteLength(); i++)
            {
            u8 c = n.byteAt(i);
            bool ok = (c >= (u8)'a' && c <= (u8)'z') || (c >= (u8)'A' && c <= (u8)'Z')
                   || (c >= (u8)'0' && c <= (u8)'9') || c == (u8)'.' || c == (u8)'-' || c == (u8)'_';
            if (!ok)
                return false;
            }
        return true;
        }

    static String* socketPath(String* name)
        {
        return String.withFormat("%s/%s.sock", IPCUnix.socketDir().cString(), name.cString());
        }

    // Where IPC.install records what it installed: $XDG_DATA_HOME/xc-ipc,
    // else ~/.local/share/xc-ipc.
    static String* recordDir(void)
        {
        String* d = Platform.env(String.withCString("XDG_DATA_HOME"));
        if (d.byteLength() == (u32)0)
            return String.withFormat("%s/.local/share/xc-ipc", Platform.home().cString());
        return String.withFormat("%s/xc-ipc", d.cString());
        }

    // The SHA-256 IPC.install recorded for `name`, or null.
    static String* recordedHash(String* name)
        {
        String* t = Files.readText(String.withFormat("%s/%s.sha256", IPCUnix.recordDir().cString(), name.cString()));
        if (t == (String*)0)
            return (String*)0;
        t = t.trimmed();
        return t.byteLength() == (u32)64 ? t : (String*)0;
        }

    // A directory for this user's sockets: made 0700, and refused when it is
    // someone else's or others may enter it.
    static String* _ownDir(String* dir)
        {
        mkdir(dir.cString(), (u32)0x1C0);                          // 0700
        IPCUnixStat* s = IPCUnixStat.ofPath(dir);
        if (s == (IPCUnixStat*)0 || (s.mode & (u32)0xF000) != (u32)0x4000)
            return String.withFormat("%s is not a directory", dir.cString());
        if (s.uid != geteuid() || (s.mode & (u32)0x3F) != (u32)0)
            return String.withFormat("%s is not this user's alone", dir.cString());
        return (String*)0;
        }

    static IPCHello* helloFrom(Data* d)
        {
        Set* allowed = new Set();
        allowed.add((Hashable*)String.withCString("IPCHello"));
        try
            {
            return (IPCHello* ?)Coder.unarchiveStrict(d, allowed, (CoderLimits*)0);
            }
        catch (CoderError e)
            {
            }
        return (IPCHello*)0;
        }

    // ── Install ─────────────────────────────────────────────────────────

    // Where systemd looks for this user's units: $XDG_CONFIG_HOME/systemd/user,
    // else ~/.config/systemd/user.
    static String* unitDir(void)
        {
        String* c = Platform.env(String.withCString("XDG_CONFIG_HOME"));
        if (c.byteLength() == (u32)0)
            return String.withFormat("%s/.config/systemd/user", Platform.home().cString());
        return String.withFormat("%s/systemd/user", c.cString());
        }

    static String* _mark(String* name)
        {
        return String.withFormat("# Written by IPC.install for %s; IPC.uninstall removes it.\n", name.cString());
        }

    // Whether the unit file at `path` is one IPC.install wrote for `name`.
    static bool _ours(String* path, String* name)
        {
        String* t = Files.readText(path);
        return t != (String*)0 && t.hasPrefix(IPCUnix._mark(name));
        }

    // Every directory down to `path`, each made if missing.
    static void _makeDirs(String* path)
        {
        u8* c = path.cString();
        u32 n = path.byteLength();
        for (u32 i = (u32)1; i <= n; i++)
            if (i == n || c[i] == (u8)'/')
                mkdir(path.substringBytes((u32)0, i).cString(), (u32)0x1ED);    // 0755
        }

    // One word of ExecStart: quoted, with systemd's specifiers and
    // variables kept literal.
    static String* _word(String* v)
        {
        String* o = String.withCString("\"");
        u8* c = v.cString();
        for (u32 i = (u32)0; i < v.byteLength(); i++)
            {
            u8 b = c[i];
            if (b == (u8)'"' || b == (u8)'\\')
                o.appendByte((u8)'\\');
            if (b == (u8)'%')
                o.appendByte((u8)'%');
            if (b == (u8)'$')
                o.appendByte((u8)'$');
            o.appendByte(b);
            }
        o.appendByte((u8)'"');
        return o;
        }

    // systemctl --user --quiet <args>: its exit status, or -1 when it could
    // not be started. --quiet keeps what it says on success ("Created
    // symlink") out of the program's own output; a quiet call also sends
    // its errors to /dev/null, for a step whose failure does not matter.
    static i32 _systemctl(Array* args, bool quiet)
        {
        u32 n = args.count();
        pointer* argv = new pointer[n + (u32)4];
        Array* keep = new Array();
        argv[0] = (pointer)"systemctl";
        argv[1] = (pointer)"--user";
        argv[2] = (pointer)"--quiet";
        for (u32 i = (u32)0; i < n; i++)
            {
            String* a = (String*)args.get(i);
            keep.add((Object*)a);
            argv[i + (u32)3] = (pointer)a.cString();
            }
        argv[n + (u32)3] = (pointer)0;
        u8 fa[80];
        pointer fap = (pointer)0;
        if (quiet)
            {
            posix_spawn_file_actions_init((pointer)&fa[0]);
            posix_spawn_file_actions_addopen((pointer)&fa[0], (i32)2, "/dev/null", (i32)1, (u32)0);   // O_WRONLY
            fap = (pointer)&fa[0];
            }
        i32 pid = (i32)0;
        // systemctl --user finds the user's manager through XDG_RUNTIME_DIR:
        // given it here when this process has none but the user has one.
        pointer envp = __environ;
        Array* env = new Array();
        pointer* withDir = (pointer*)0;
        String* rd = IPCUnix.runtimeDir();
        if (Platform.env(String.withCString("XDG_RUNTIME_DIR")).byteLength() == (u32)0 && rd != (String*)0)
            {
            pointer* cur = (pointer*)__environ;
            u32 n = (u32)0;
            while (cur != (pointer*)0 && cur[n] != (pointer)0)
                n = n + (u32)1;
            withDir = new pointer[n + (u32)2];
            for (u32 i = (u32)0; i < n; i++)
                withDir[i] = cur[i];
            String* kv = String.withFormat("XDG_RUNTIME_DIR=%s", rd.cString());
            env.add((Object*)kv);
            withDir[n] = (pointer)kv.cString();
            withDir[n + (u32)1] = (pointer)0;
            envp = (pointer)withDir;
            }
        i32 rc = posix_spawnp(&pid, "systemctl", fap, (pointer)0, (pointer)argv, envp);
        if (withDir != (pointer*)0)
            delete withDir;
        if (quiet)
            posix_spawn_file_actions_destroy((pointer)&fa[0]);
        delete argv;
        if (rc != (i32)0)
            return (i32)-1;
        i32 status = (i32)0;
        while (waitpid(pid, &status, (i32)0) < (i32)0)
            {
            }
        if ((status & (i32)$7F) != (i32)0)
            return (i32)128 + (status & (i32)$7F);
        return (status >> (i32)8) & (i32)$FF;
        }

    static i32 _sc(string a, String* b, bool quiet)
        {
        Array* args = new Array();
        args.add((Object*)String.withCString(a));
        if (b != (String*)0)
            args.add((Object*)b);
        return IPCUnix._systemctl(args, quiet);
        }

    static i32 _sc2(string a, string b, String* c, bool quiet)
        {
        Array* args = new Array();
        args.add((Object*)String.withCString(a));
        args.add((Object*)String.withCString(b));
        if (c != (String*)0)
            args.add((Object*)c);
        return IPCUnix._systemctl(args, quiet);
        }

    static IPCError* install(IPCService* a)
        {
        if (!IPCUnix.nameOK(a.name))
            return IPCError.withC(IPCError.notInstalled(), "IPC.install: a name is letters, digits, '.', '-' and '_'");
        if (a.isSystem())
            return IPCError.withC(IPCError.notInstalled(), "IPC.install: a system service is not installed on Linux yet");
        if (a.executable == (String*)0 || !a.executable.hasPrefix(String.withCString("/")) || !Files.exists(a.executable))
            return IPCError.withC(IPCError.notInstalled(), "IPC.install: the executable must be an absolute path to an existing file");
        Data* image = Files.readData(a.executable);
        if (image == (Data*)0)
            return IPCError.with(IPCError.notInstalled(), String.withFormat("IPC.install: cannot read %s", a.executable.cString()));
        String* h = Sha256.hex(image.bytes(), image.length());
        String* units = IPCUnix.unitDir();
        String* sock = String.withFormat("%s/%s.socket", units.cString(), a.name.cString());
        String* svc = String.withFormat("%s/%s.service", units.cString(), a.name.cString());
        if ((Files.exists(sock) && !IPCUnix._ours(sock, a.name)) || (Files.exists(svc) && !IPCUnix._ours(svc, a.name)))
            return IPCError.with(IPCError.notInstalled(), String.withFormat("IPC.install: %s has units IPC.install did not write", a.name.cString()));
        IPCUnix._makeDirs(units);
        String* st = IPCUnix._mark(a.name);
        st.appendFormat("[Unit]\nDescription=IPC socket for %s\n\n[Socket]\nListenStream=%%t/xc-ipc/%s.sock\nSocketMode=0600\nDirectoryMode=0700\n\n[Install]\nWantedBy=sockets.target\n",
                        a.name.cString(), a.name.cString());
        String* sv = IPCUnix._mark(a.name);
        sv.appendFormat("[Unit]\nDescription=IPC worker %s\nRequires=%s.socket\n\n[Service]\nExecStart=", a.name.cString(), a.name.cString());
        sv.append(IPCUnix._word(a.executable));
        for (u32 i = (u32)0; i < a.arguments.count(); i++)
            {
            sv.appendCString(" ");
            sv.append(IPCUnix._word((String*)a.arguments.get(i)));
            }
        sv.appendCString(a.restartOnCrash ? "\nRestart=on-failure\n" : "\n");
        // An earlier install's worker stops, so the next call starts this one.
        IPCUnix._sc("stop", String.withFormat("%s.service", a.name.cString()), true);
        if (!Files.writeText(sock, st) || !Files.writeText(svc, sv))
            return IPCError.with(IPCError.notInstalled(), String.withFormat("IPC.install: cannot write the units in %s", units.cString()));
        String* rec = IPCUnix.recordDir();
        IPCUnix._makeDirs(rec);
        if (!Files.writeText(String.withFormat("%s/%s.sha256", rec.cString(), a.name.cString()), String.withFormat("%s\n", h.cString()))
            || !Files.writeText(String.withFormat("%s/%s.path", rec.cString(), a.name.cString()), String.withFormat("%s\n", a.executable.cString())))
            return IPCError.with(IPCError.notInstalled(), String.withFormat("IPC.install: cannot write the record in %s", rec.cString()));
        if (IPCUnix._sc("daemon-reload", (String*)0, false) != (i32)0)
            return IPCError.withC(IPCError.notInstalled(), "IPC.install: systemctl --user daemon-reload failed (is there a systemd user session? loginctl enable-linger)");
        i32 rc = IPCUnix._sc2("enable", "--now", String.withFormat("%s.socket", a.name.cString()), false);
        if (rc != (i32)0)
            return IPCError.with(IPCError.notInstalled(), String.withFormat("IPC.install: systemctl --user enable --now %s.socket failed (status %d)", a.name.cString(), rc));
        return (IPCError*)0;
        }

    static IPCError* uninstall(String* name)
        {
        if (!IPCUnix.nameOK(name))
            return IPCError.withC(IPCError.notInstalled(), "IPC.uninstall: a name is letters, digits, '.', '-' and '_'");
        String* units = IPCUnix.unitDir();
        String* sock = String.withFormat("%s/%s.socket", units.cString(), name.cString());
        String* svc = String.withFormat("%s/%s.service", units.cString(), name.cString());
        bool had = IPCUnix._ours(sock, name) || IPCUnix._ours(svc, name);
        if (IPCUnix._ours(sock, name))
            IPCUnix._sc2("disable", "--now", String.withFormat("%s.socket", name.cString()), true);
        if (IPCUnix._ours(svc, name))
            IPCUnix._sc("stop", String.withFormat("%s.service", name.cString()), true);
        if (IPCUnix._ours(sock, name))
            unlink(sock.cString());
        if (IPCUnix._ours(svc, name))
            unlink(svc.cString());
        String* rec = IPCUnix.recordDir();
        unlink(String.withFormat("%s/%s.sha256", rec.cString(), name.cString()).cString());
        unlink(String.withFormat("%s/%s.path", rec.cString(), name.cString()).cString());
        if (had)
            IPCUnix._sc("daemon-reload", (String*)0, true);
        return (IPCError*)0;
        }

    // installed, running or notInstalled: from what IPC.install wrote and
    // what systemd says of the service, else whether a worker started some
    // other way answers at the socket.
    static i32 status(String* name)
        {
        if (!IPCUnix.nameOK(name))
            return IPCStatus.notInstalled();
        String* sock = String.withFormat("%s/%s.socket", IPCUnix.unitDir().cString(), name.cString());
        if (IPCUnix._ours(sock, name))
            {
            Array* args = new Array();
            args.add((Object*)String.withCString("is-active"));
            args.add((Object*)String.withCString("--quiet"));
            args.add((Object*)String.withFormat("%s.service", name.cString()));
            return IPCUnix._systemctl(args, true) == (i32)0 ? IPCStatus.running() : IPCStatus.installed();
            }
        try
            {
            Socket* s = Socket.connectUnix(IPCUnix.socketPath(name));
            s.close();
            return IPCStatus.running();
            }
        catch (SocketError e)
            {
            }
        return IPCStatus.notInstalled();
        }

    // ── The client ──────────────────────────────────────────────────────

    // What a client wants of the worker by default: the executable
    // IPC.install recorded, else a program of this user's.
    static IPCRequirement* workerDefault(String* name)
        {
        String* h = IPCUnix.recordedHash(name);
        return h != (String*)0 ? IPCRequirement.executableHash(h) : IPCRequirement.sameUser();
        }

    static void connect(IPCConnection* c, String* name, IPCRequirement* worker)
        {
        if (!IPCUnix.nameOK(name))
            {
            c._fail(IPCError.withC(IPCError.notInstalled(), "IPC: a name is letters, digits, '.', '-' and '_'"));
            return;
            }
        IPCRequirement* q = worker != (IPCRequirement*)0 ? worker : IPCUnix.workerDefault(name);
        IPCUnixTransport* t = IPCUnixTransport.open(c, name, q);
        if (t == (IPCUnixTransport*)0)
            return;
        c._transport = (IPCTransport*)t;
        c._handshake();
        t._helloDone = true;
        }

    // ── The worker ──────────────────────────────────────────────────────

    // The socket to serve `name` on: systemd's (fd 3) when it started this
    // program for it, a new one when XC_IPC_SERVE names it, else none (the
    // reason when there is one).
    static IPCUnixListen* _listener(String* name)
        {
        IPCUnixListen* r = new IPCUnixListen();
        String* pid = Platform.env(String.withCString("LISTEN_PID"));
        String* fds = Platform.env(String.withCString("LISTEN_FDS"));
        if (pid.byteLength() > (u32)0 && pid.equals(String.withFormat("%d", getpid())) && fds.byteLength() > (u32)0
            && !fds.equals(String.withCString("0")))
            {
            Socket* s = new Socket();
            s._fd = (i64)3;
            s._open = true;
            s._unix = true;
            r.sock = s;
            return r;
            }
        if (!Platform.env(String.withCString("XC_IPC_SERVE")).equals(name))
            return r;
        String* dir = IPCUnix.socketDir();
        r.why = IPCUnix._ownDir(dir);
        if (r.why != (String*)0)
            return r;
        String* path = IPCUnix.socketPath(name);
        // A socket file nobody answers at is a dead worker's: take its place.
        try
            {
            Socket* probe = Socket.connectUnix(path);
            probe.close();
            r.why = String.withFormat("another worker serves at %s", path.cString());
            return r;
            }
        catch (SocketError e)
            {
            unlink(path.cString());
            }
        try
            {
            r.sock = Socket.listenUnix(path);
            }
        catch (SocketError e)
            {
            r.why = String.withString(e.message());
            }
        return r;
        }

    static void serve(IPCServed* s, IPCRequirement* clients)
        {
        if (!IPCUnix.nameOK(s.name))
            {
            if (Platform.env(String.withCString("XC_IPC_SERVE")).byteLength() > (u32)0)
                Stdio.error(String.withFormat("IPC.serve('%s'): a name is letters, digits, '.', '-' and '_'; serving no one\n", s.name.cString()));
            return;
            }
        IPCUnixListen* got = IPCUnix._listener(s.name);
        if (got.sock == (Socket*)0)
            {
            if (got.why != (String*)0)
                Stdio.error(String.withFormat("IPC.serve('%s'): %s; serving no one\n", s.name.cString(), got.why.cString()));
            return;
            }
        IPCUnixServer* srv = new IPCUnixServer();
        srv.svc = s;
        srv.listener = got.sock;
        srv.req = clients != (IPCRequirement*)0 ? clients : IPCRequirement.sameUser();
        Thread* th = Thread.spawn(&srv.run);
        th.detach();
        IPCIdle.shared().serving();
        }
    }

// A worker's listener: each client checked, then read on a thread of its own.
class IPCUnixServer
    {
    IPCServed* svc;
    Socket* listener;
    IPCRequirement* req;

    void run(void)
        {
        while (true)
            {
            Socket* c = listener.accept((i32)-1);
            if (c == (Socket*)0)
                {
                if (!listener.isOpen())
                    return;
                continue;
                }
            IPCUnixClient* k = new IPCUnixClient();
            k.svc = svc;
            k.sock = c;
            k.wl = new Mutex();
            k.req = req;
            Thread* th = Thread.spawn(&k.run);
            th.detach();
            }
        }
    }

// One client of a worker.
class IPCUnixClient
    {
    IPCServed* svc;
    Socket* sock;
    Mutex* wl;
    IPCRequirement* req;

    void run(void)
        {
        SocketPeer* sp = sock.peer();
        if (sp == (SocketPeer*)0)
            {
            sock.close();
            return;
            }
        String* why = IPCUnixPeer.of(sp).why(req);
        if (why != (String*)0)
            {
            // The client hears only that it was refused; why goes to this
            // worker's log.
            Stdio.error(String.withFormat("IPC.serve('%s'): refused a client (pid %d): %s\n", svc.name.cString(), sp.pid(), why.cString()));
            IPCError* e = IPCError.withC(IPCError.authenticationFailed(),
                                         "IPC: the worker refused this program: it does not meet the worker's requirement");
            IPCUnixWire.put(sock, wl, IPCMessage.error(), (u64)0, (u32)0, Coder.archive((Object*)e, (u8)0));
            sock.close();
            return;
            }
        IPCClient* who = IPCClient.make(sp.pid(), sp.uid());
        IPCIdle* idle = IPCIdle.shared();
        idle.clientIn();
        while (true)
            {
            IPCError* bad = (IPCError*)0;
            IPCMessage* m = IPCUnixWire.take(sock, svc.limits, &bad);
            if (m == (IPCMessage*)0)
                break;
            if (bad != (IPCError*)0)
                {
                if (m.callId != (u64)0)
                    IPCUnixWire.put(sock, wl, IPCMessage.error(), m.callId, (u32)0, Coder.archive((Object*)bad, (u8)0));
                continue;
                }
            _received(m, who, idle);
            }
        sock.close();
        idle.enter();
        svc._gone(who);
        svc.queue.addBlock(block void(void) { idle.leave(); });
        idle.clientOut();
        }

    void _received(IPCMessage* m, IPCClient* who, IPCIdle* idle)
        {
        Socket* s = sock;
        Mutex* lock = wl;
        u64 id = m.callId;
        if (m.kind == IPCMessage.hello())
            {
            IPCUnixWire.put(s, lock, IPCMessage.helloAck(), id, (u32)0, IPC._helloRecord(svc.iface));
            return;
            }
        if (m.kind != IPCMessage.call())
            {
            IPCError* e = IPCError.withC(IPCError.decodeFailed(), "IPC: a client sent a message that is not a call");
            if (id != (u64)0)
                IPCUnixWire.put(s, lock, IPCMessage.error(), id, (u32)0, Coder.archive((Object*)e, (u8)0));
            return;
            }
        IPCReplier* r = new IPCReplier();
        r._wantsReply = id != (u64)0;
        r._limits = svc.limits;
        r._out = block void(Data* d, Error* e) {
            if (e != (Error*)0)
                IPCUnixWire.put(s, lock, IPCMessage.error(), id, (u32)0, Coder.archive((Object*)IPCError.from(e), (u8)0));
            else
                {
                i32 rc = IPCUnixWire.put(s, lock, IPCMessage.reply(), id, (u32)0, d);
                if (rc >= (i32)2)
                    IPCUnixWire.put(s, lock, IPCMessage.error(), id, (u32)0, Coder.archive((Object*)IPCUnixWire._cannotSend(rc), (u8)0));
                }
        };
        u32 method = m.method;
        Data* payload = IPCPayload.limited(m.payload, svc.limits);
        IPCServed* sv = svc;
        idle.enter();
        sv.queue.addBlock(block void(void) {
            IPCDispatch_t^ d = sv.iface.dispatch;
            if (d)
                IPC._dispatch(d, sv.impl, method, payload, r, who);
            idle.leave();
        });
        }
    }
