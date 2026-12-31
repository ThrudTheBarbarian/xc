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

// IPCPluginRunner.xc — plugins out of process (#1860, plugin-abi.md §6, §8,
// §9). The host starts one plugin runner per open: a small xc program
// (support/generic/plugin-runner/PluginRunner.xc) that verifies the copy
// again, loads the plain image and serves its xcplugin1 boundary to its
// parent: over a socket pair on macOS and Linux, a message-mode named pipe on
// Windows (IPCPluginLink).
//
// The outer messages are IPC's wire messages too (IPCMessage), carrying the
// inner boundary message (a call, reply or error of the plugin boundary) as
// their payload, with the SharedBuffers beside it as descriptors: memfds on
// Linux, POSIX shared-memory descriptors on macOS, each sent with SCM_RIGHTS;
// on Windows read-only section handles duplicated into the other process
// (IPCWinWire). The inner bytes never change: the runner hands them to
// xcplugin1_call as they are, and the image's own decoder reads them.
//
// IPC.xc imports this file after IPCPluginHost.xc.

#if OS_macos || OS_linux || OS_windows

#if OS_macos || OS_linux
i32 socketpair(i32 domain, i32 type, i32 proto, i32* sv);
i32 kill(i32 pid, i32 sig);
i32 waitpid(i32 pid, i32* status, i32 options);
i32 _NSGetExecutablePath(u8* buf, u32* size);
i64 readlink(u8* path, u8* buf, u64 size);
#else
u32 GetCurrentProcessId(void);
u32 GetModuleFileNameA(pointer module, u8* buf, u32 size);
#endif

#if OS_macos || OS_linux
// One message over the runner's socket: put writes it with its SharedBuffers
// as descriptors, take reads one. SharedBuffer._takeFd makes the descriptor
// on Linux (sealed memfd) and macOS (POSIX shared memory); _fromFd maps a
// received one read-only.
class IPCPluginWire
    {
    // Writes one message, its SharedBuffers as descriptors beside it (each
    // sender's buffer emptied). 0 when it went, 1 when the connection has
    // gone, 2 when there are more buffers than a message carries, 3 when no
    // descriptor could be made for one.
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
                    Socket.closeFd(fds[j]);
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
            Socket.closeFd(fds[i]);     // the peer has its own copies
        return ok ? (i32)0 : (i32)1;
        }

    // Why put returned 2 or 3.
    static IPCError* _cannotSend(i32 rc)
        {
        return IPCError.withC(IPCError.tooLarge(), rc == (i32)3
            ? "IPC: a SharedBuffer could not be sent: no shared region could be made for it"
            : "IPC: a message carries at most 64 SharedBuffers");
        }

    // The regions of a received message mapped as read-only SharedBuffers;
    // null with `why` when one cannot be mapped (the rest are closed).
    static Array* _regions(i32* fds, u32 n, IPCError** why)
        {
        Array* out = new Array();
        for (u32 i = (u32)0; i < n; i++)
            {
            SharedBuffer* b = SharedBuffer._fromFd(fds[i]);
            if (b == (SharedBuffer*)0)
                {
                for (u32 j = i + (u32)1; j < n; j++)
                    Socket.closeFd(fds[j]);
                why[0] = IPCError.withC(IPCError.decodeFailed(), "IPC: a SharedBuffer that is not a shared region");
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
    // saying it was too large, and the connection carries on.
    static IPCMessage* take(Socket* s, CoderLimits* limits, IPCError** why)
        {
        why[0] = (IPCError*)0;
        u8 h[28];
        if (!s.waitReadable((i32)-1))
            return (IPCMessage*)0;
        i32 fds[64];                    // IPCMessage.maxDescriptors()
        u32 nf = (u32)0;
        i32 got = s.readWithFds(&h[0], IPCMessage.headerBytes(), &fds[0], IPCMessage.maxDescriptors(), &nf);
        if (got <= (i32)0)
            return (IPCMessage*)0;
        for (u32 i = (u32)0; i < nf; i++)
            fcntl(fds[i], (i32)2, (i32)1);                             // F_SETFD, FD_CLOEXEC
        u32 have = (u32)got;
        if (have < IPCMessage.headerBytes() && !s.readExact(&h[have], IPCMessage.headerBytes() - have, (i32)-1))
            {
            for (u32 i = (u32)0; i < nf; i++)
                Socket.closeFd(fds[i]);
            return (IPCMessage*)0;
            }
        u64 n = IPCMessage._get(&h[0], (u32)20, (u32)4);
        u32 cap = limits != (CoderLimits*)0 ? limits.maxBytes : (u32)16777216;
        if (n > (u64)$10000000 || h[0] != (u8)'x' || h[1] != (u8)'I' || h[2] != (u8)'P' || h[3] != (u8)'C'
            || IPCMessage._get(&h[0], (u32)24, (u32)4) != (u64)nf)
            {
            for (u32 i = (u32)0; i < nf; i++)
                Socket.closeFd(fds[i]);
            why[0] = IPCError.withC(IPCError.decodeFailed(), "IPC: not an IPC message, or one past any limit");
            s.close();
            return (IPCMessage*)0;
            }
        if (n > (u64)cap + (u64)65536)
            {
            for (u32 i = (u32)0; i < nf; i++)
                Socket.closeFd(fds[i]);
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
                Socket.closeFd(fds[i]);
            return (IPCMessage*)0;
            }
        IPCMessage* m = IPCMessage.decode(b, (u64)len, nf, why);
        if (IPCMessage.holdsSecret(b + IPCMessage.headerBytes(), (u32)n))
            Memory.wipe((pointer)b, (u64)len);
        if (m == (IPCMessage*)0)
            {
            for (u32 i = (u32)0; i < nf; i++)
                Socket.closeFd(fds[i]);
            s.close();
            return m;
            }
        if (nf > (u32)0)
            {
            Array* regions = IPCPluginWire._regions(&fds[0], nf, why);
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

#endif

// The channel to one runner: a socket pair on macOS and Linux, a named pipe
// on Windows (message mode, overlapped, created by the host). put sends one
// outer message with its regions, take reads the next.
#if OS_macos || OS_linux
class IPCPluginLink
    {
    Socket* sock;
    Mutex* wl;

    static IPCPluginLink* fromSocket(Socket* s)
        {
        if (s == (Socket*)0)
            return (IPCPluginLink*)0;
        IPCPluginLink* l = new IPCPluginLink();
        l.sock = s;
        l.wl = new Mutex();
        return l;
        }

    i32 put(u16 kind, u64 id, u32 method, Data* payload)
        {
        if (sock == (Socket*)0)
            return (i32)1;
        return IPCPluginWire.put(sock, wl, kind, id, method, payload);
        }

    IPCMessage* take(CoderLimits* limits, IPCError** why)
        {
        if (sock == (Socket*)0)
            return (IPCMessage*)0;
        return IPCPluginWire.take(sock, limits, why);
        }

    // The boundary regions of a message as SharedBuffers for the outer
    // message: each takes its region from the image (the image no longer
    // owns it).
    static Array* regionsOf(xcplugin1_region_t* regs, u32 n)
        {
        Array* bs = new Array();
        for (u32 i = (u32)0; i < n; i++)
            {
            SharedBuffer* b = SharedBuffer._fromRegion(regs[i].base, regs[i].size, regs[i].length);
            if (b != (SharedBuffer*)0)
                bs.add((Object*)b);
            }
        return bs;
        }

    // Outer regions as boundary regions for the image: this side's mappings,
    // which the image now owns.
    static u32 toRegions(Array* bs, xcplugin1_region_t* regs)
        {
        if (bs == (Array*)0)
            return (u32)0;
        u32 n = bs.count();
        for (u32 i = (u32)0; i < n; i++)
            {
            SharedBuffer* b = (SharedBuffer*)bs.get(i);
            regs[i].base = b._takeRegion(&regs[i].size, &regs[i].length);
            }
        return n;
        }

    static IPCError* cannotSend(i32 rc) { return IPCPluginWire._cannotSend(rc); }

    void close(void)
        {
        if (sock != (Socket*)0)
            {
            sock.close();
            sock = (Socket*)0;
            }
        }
    }
#else
class IPCPluginLink
    {
    IPCWinPipe* pipe;
    pointer peer;               // the other process, for DuplicateHandle

    static IPCPluginLink* of(IPCWinPipe* p, pointer peer)
        {
        if (p == (IPCWinPipe*)0)
            return (IPCPluginLink*)0;
        IPCPluginLink* l = new IPCPluginLink();
        l.pipe = p;
        l.peer = peer;
        return l;
        }

    i32 put(u16 kind, u64 id, u32 method, Data* payload)
        {
        if (pipe == (IPCWinPipe*)0)
            return (i32)1;
        return IPCWinWire.put(pipe, peer, kind, id, method, payload);
        }

    IPCMessage* take(CoderLimits* limits, IPCError** why)
        {
        if (pipe == (IPCWinPipe*)0)
            return (IPCMessage*)0;
        return IPCWinWire.take(pipe, limits, why, (pointer)0, false);
        }

    // The boundary regions of a message as SharedBuffers for the outer
    // message: each takes its region from the image (the image no longer
    // owns it).
    static Array* regionsOf(xcplugin1_region_t* regs, u32 n)
        {
        Array* bs = new Array();
        for (u32 i = (u32)0; i < n; i++)
            {
            SharedBuffer* b = SharedBuffer._fromRegion(regs[i].base, regs[i].size, regs[i].length);
            if (b != (SharedBuffer*)0)
                bs.add((Object*)b);
            }
        return bs;
        }

    // Outer regions as boundary regions for the image: this side's mappings,
    // which the image now owns.
    static u32 toRegions(Array* bs, xcplugin1_region_t* regs)
        {
        if (bs == (Array*)0)
            return (u32)0;
        u32 n = bs.count();
        for (u32 i = (u32)0; i < n; i++)
            {
            SharedBuffer* b = (SharedBuffer*)bs.get(i);
            regs[i].base = b._takeRegion(&regs[i].size, &regs[i].length);
            }
        return n;
        }

    static IPCError* cannotSend(i32 rc) { return IPCWinWire._cannotSend(rc); }

    void close(void)
        {
        if (pipe != (IPCWinPipe*)0)
            {
            pipe.close();
            pipe = (IPCWinPipe*)0;
            }
        }
    }
#endif

class IPCPluginRemoteWait : Object
    {
    u64 id;
    IPCPending* p;
    }

class IPCPluginStart : Object
    {
    u64 at;
    }

// The host's transport behind a plugin opened out of process (#1860 §9):
// implements IPCTransport over a runner process, so IPCConnection, timeouts,
// limits, the hello checks and the generated proxies are the same as in
// process. A call goes out as an outer call carrying the inner boundary
// message; the runner's answer comes back as an outer reply. A call the
// image makes to a host protocol (Plugin.host) arrives as an outer call,
// is dispatched on that protocol's queue here and answered as an outer
// reply.
class IPCPluginRemoteTransport : IPCTransport
    {
    IPCConnection* _owner;
    IPCInterface* _iface;
    String* _dir;
    String* _code;
    String* _runner;
    IPCPluginLink* _link;
    i32 _pid;
    pointer _winProc;           // Windows: the runner's process handle
    Mutex* _lock;               // state and waits
    Mutex* _startLock;          // one start or restart at a time
    Array* _waits;              // IPCPluginRemoteWait: calls to the plugin, under _lock
    u64 _nextId;
    bool _closed;
    bool _dead;
    // The open handshake in progress, under _lock.
    Sem* _openSem;
    bool _opening;
    bool _openDone;
    bool _openOk;
    Data* _openHello;
    IPCError* _openErr;
    // Runner starts in the last minute, for the restart cap.
    Array* _starts;
#if OS_windows
    static u32 _winSeq;
#endif

    static i32 _maxStarts(void) { return (i32)5; }

    // The runner to start: $XCC_PLUGIN_RUNNER when set, else
    // <this executable>-plugin-runner beside this executable.
    static String* runnerPath(void)
        {
        String* over = Platform.env(String.withCString("XCC_PLUGIN_RUNNER"));
        if (over != (String*)0 && over.byteLength() > (u32)0)
            return over;
        String* exe = (String*)0;
#if OS_macos
        u8 buf[1024];
        u32 size = (u32)1024;
        if (_NSGetExecutablePath(&buf[0], &size) == (i32)0)
            exe = String.withCString(&buf[0]);
#elif OS_windows
        u8 wbuf[1024];
        u32 wn = GetModuleFileNameA((pointer)0, &wbuf[0], (u32)1024);
        if (wn > (u32)0 && wn < (u32)1024)
            exe = String.withBytes(&wbuf[0], wn);
#else
        u8 lbuf[1024];
        i64 ln = readlink((u8*)"/proc/self/exe", &lbuf[0], (u64)1023);
        if (ln > (i64)0)
            exe = String.withBytes(&lbuf[0], (u32)ln);
#endif
        if (exe == (String*)0 || exe.byteLength() == (u32)0)
            return (String*)0;
        u32 slash = String.notFound();
        for (u32 i = (u32)0; i < exe.byteLength(); i++)
            if (exe.byteAt(i) == (u8)'/' || exe.byteAt(i) == (u8)'\\')
                slash = i;
#if OS_windows
        String* wdir = slash == String.notFound() ? String.withCString("") : exe.substringBytes((u32)0, slash);
        String* wbase = slash == String.notFound() ? exe : exe.substringFromByte(slash + (u32)1);
        u32 bl = wbase.byteLength();
        if (bl >= (u32)4 && wbase.byteAt(bl - (u32)1) == (u8)'e' && wbase.byteAt(bl - (u32)2) == (u8)'x'
            && wbase.byteAt(bl - (u32)3) == (u8)'e' && wbase.byteAt(bl - (u32)4) == (u8)'.')
            wbase = wbase.substringBytes((u32)0, bl - (u32)4);
        return slash == String.notFound() ? String.withFormat("%s-plugin-runner.exe", wbase.cString())
                                          : String.withFormat("%s\\%s-plugin-runner.exe", wdir.cString(), wbase.cString());
#else
        if (slash == String.notFound())
            return String.withFormat("%s-plugin-runner", exe.cString());
        String* dir = exe.substringBytes((u32)0, slash);
        String* base = exe.substringFromByte(slash + (u32)1);
        return String.withFormat("%s/%s-plugin-runner", dir.cString(), base.cString());
#endif
        }

    // Starts the runner (and, at open, completes the hello exchange): null
    // when it is serving, or why not. For `initial` the image's hello is
    // checked against c and accepted; a hello the connection refused leaves
    // c failed and returns null (the caller sees c._invalid).
    IPCError* _start(IPCConnection* c, bool initial)
        {
        IPCPluginLink* link = (IPCPluginLink*)0;
        i32 pid = (i32)0;
        pointer proc = (pointer)0;
#if OS_windows
        String* se2 = _winSpawn(&link, &pid, &proc);
        if (se2 != (String*)0)
            return IPCError.with(IPCError.notInstalled(),
                   String.withFormat("the plugin runner could not be started: %s", se2.cString()));
#else
        Socket* sock = (Socket*)0;
        i32 sv[2];
        if (socketpair((i32)1, (i32)1, (i32)0, &sv[0]) != (i32)0)
            return IPCError.withC(IPCError.notInstalled(), "the plugin runner could not be reached: no socket pair");
        Socket.setCloseOnExec(sv[0], true);
        Socket.setCloseOnExec(sv[1], true);
        Array* args = new Array();
        args.add((Object*)String.withCString("--fd"));
        args.add((Object*)String.withFormat("%d", sv[1]));
        args.add((Object*)_dir);
        args.add((Object*)_code);
        pid = Process.spawn(_runner, args, sv[1]);
        if (pid < (i32)0)
            {
            Socket.closeFd(sv[0]);
            Socket.closeFd(sv[1]);
            return IPCError.with(IPCError.notInstalled(),
                   String.withFormat("the plugin runner could not be started: %s", _runner.cString()));
            }
        Socket.closeFd(sv[1]);
        sock = Socket.fromFd(sv[0]);
        if (sock == (Socket*)0)
            {
            Socket.closeFd(sv[0]);
            kill(pid, (i32)9);
            i32 st = (i32)0;
            waitpid(pid, &st, (i32)0);
            return IPCError.withC(IPCError.notInstalled(), "the plugin runner could not be reached");
            }
        link = IPCPluginLink.fromSocket(sock);
        if (link == (IPCPluginLink*)0)
            {
            sock.close();
            kill(pid, (i32)9);
            i32 st = (i32)0;
            waitpid(pid, &st, (i32)0);
            return IPCError.withC(IPCError.notInstalled(), "the plugin runner could not be reached");
            }
#endif
        Sem* sem = new Sem();
        _lock.lock();
        _link = link;
        _pid = pid;
        _winProc = proc;
        _dead = false;
        _opening = true;
        _openDone = false;
        _openOk = false;
        _openHello = (Data*)0;
        _openErr = (IPCError*)0;
        _openSem = sem;
        if (_starts == (Array*)0)
            _starts = new Array();
        IPCPluginStart* st = new IPCPluginStart();
        st.at = MonotonicClock.monotonicNanos();
        _starts.add((Object*)st);
        _lock.unlock();
        Thread* th = Thread.spawn(&self.run);
        th.detach();
        Data* hb = Coder.archive((Object*)IPCHello.of(_iface), (u8)0);
        if (hb == (Data*)0)
            {
            _abortStart(link);
            return IPCError.withC(IPCError.noReply(), "IPC: the hello could not be made");
            }
        i32 rc = link.put(IPCMessage.hello(), (u64)0, (u32)0, hb);
        if (rc != (i32)0)
            {
            _abortStart(link);
            return IPCError.withC(IPCError.interrupted(), "IPC: the plugin runner went away before the hello");
            }
        u64 t0 = MonotonicClock.monotonicNanos();
        bool got = false;
        while ((MonotonicClock.monotonicNanos() - t0) < (u64)30000000000)
            {
            if (sem.tryWait())
                {
                got = true;
                break;
                }
            Thread.sleepMs((u32)2);
            }
        _lock.lock();
        _opening = false;
        bool done = _openDone;
        bool ok = _openOk;
        Data* hello = _openHello;
        IPCError* err = _openErr;
        _openHello = (Data*)0;
        _openErr = (IPCError*)0;
        _openSem = (Sem*)0;
        _lock.unlock();
        if (!got || !done)
            {
            _abortStart(link);
            return IPCError.withC(IPCError.timedOut(), "IPC: the plugin runner did not answer the hello");
            }
        if (err != (IPCError*)0)
            {
            _abortStart(link);
            return err;
            }
        if (initial)
            {
            IPCHello* ph = (IPCHello*)0;
            if (hello != (Data*)0 && hello.length() > (u32)0)
                {
                Set* allowed = new Set();
                allowed.add((Hashable*)String.withCString("IPCHello"));
                try
                    {
                    ph = (IPCHello* ?)Coder.unarchiveStrict(hello, allowed, (CoderLimits*)0);
                    }
                catch (CoderError ce)
                    {
                    ph = (IPCHello*)0;
                    }
                }
            if (ph == (IPCHello*)0)
                {
                _abortStart(link);
                return IPCError.with(IPCError.decodeFailed(),
                       hello != (Data*)0 && hello.length() > (u32)0
                           ? String.withCString("IPC: the plugin's hello is not one")
                           : String.withCString("IPC: the plugin gave no hello"));
                }
            c._accept(ph);
            if (c._invalid)
                {
                _abortStart(link);
                return (IPCError*)0;
                }
            }
        if (!ok)
            {
            _abortStart(link);
            return IPCError.with(IPCError.decodeFailed(),
                   String.withFormat("IPC: the plugin did not open the protocol %s", _iface.name.cString()));
            }
        return (IPCError*)0;
        }

    // A start that failed: close the connection, the runner exits.
    void _abortStart(IPCPluginLink* link)
        {
        _lock.lock();
        if (_link == link)
            _link = (IPCPluginLink*)0;
        _dead = true;
        i32 pid = _pid;
        pointer proc = _winProc;
        _pid = (i32)0;
        _winProc = (pointer)0;
        _lock.unlock();
        if (link != (IPCPluginLink*)0)
            link.close();
        _reapOne(pid, proc);
        }

    // Waits for a runner to go (terminating it after a second on Windows).
    void _reapOne(i32 pid, pointer proc)
        {
#if OS_windows
        if (proc != (pointer)0)
            {
            if (WaitForSingleObject(proc, (u32)1000) != (u32)0)
                TerminateProcess(proc, (u32)1);
            WaitForSingleObject(proc, (u32)2000);
            CloseHandle(proc);
            }
#else
        if (pid <= (i32)0)
            return;
        i32 st = (i32)0;
        for (u32 i = (u32)0; i < (u32)200; i++)
            {
            i32 r = waitpid(pid, &st, (i32)1);     // WNOHANG
            if (r == pid || r < (i32)0)
                return;
            Thread.sleepMs((u32)5);
            }
        kill(pid, (i32)9);
        waitpid(pid, &st, (i32)0);
#endif
        }

#if OS_windows
    // Starts the runner on Windows: a unique message-mode named pipe for
    // this user, the runner started hidden with --pipe, connected, and a
    // link naming the child process for DuplicateHandle.
    String* _winSpawn(IPCPluginLink** linkOut, i32* pidOut, pointer* procOut)
        {
        linkOut[0] = (IPCPluginLink*)0;
        pidOut[0] = (i32)0;
        procOut[0] = (pointer)0;
        IPCPluginRemoteTransport._winSeq = IPCPluginRemoteTransport._winSeq + (u32)1;
        String* name = String.withFormat("runner-%u-%u", GetCurrentProcessId(), IPCPluginRemoteTransport._winSeq);
        String* full = IPCWin.pipeName(name);
        pointer sa = IPCWin.securityFor(false);
        pointer h = IPCWin.makeInstance(full, sa, true);
        if (h == (pointer)0)
            return String.withCString("its pipe cannot be made");
        String* cmd = IPCWin._quote(_runner).copy();   // _quote returns its argument when it is plain
        cmd.appendCString(" --pipe ");
        cmd.append(IPCWin._quote(full));
        cmd.appendCString(" ");
        cmd.append(IPCWin._quote(_dir));
        cmd.appendCString(" ");
        cmd.append(IPCWin._quote(_code));
        u16* wcmd = IPCWinText.wide(cmd);
        u8 si[104];                     // STARTUPINFOW
        Memory.wipe((pointer)&si[0], (u64)104);
        *(u32*)(pointer)&si[0] = (u32)104;
        u8 pi[24];                      // PROCESS_INFORMATION
        Memory.wipe((pointer)&pi[0], (u64)24);
        i32 ok = CreateProcessW((u16*)0, wcmd, (pointer)0, (pointer)0, (i32)0, (u32)$08000000, (pointer)0,
                                (pointer)0, (pointer)&si[0], (pointer)&pi[0]);
        u32 err = ok == (i32)0 ? GetLastError() : (u32)0;
        delete wcmd;
        if (ok == (i32)0)
            {
            CloseHandle(h);
            return String.withFormat("CreateProcessW failed (error %u)", err);
            }
        pointer proc = *(pointer*)(pointer)&pi[0];
        CloseHandle(*(pointer*)(pointer)&pi[8]);
        pointer ev = CreateEventW((pointer)0, (i32)1, (i32)0, (u16*)0);
        u8 ov[32];
        Memory.wipe((pointer)&ov[0], (u64)32);
        *(pointer*)(pointer)&ov[24] = ev;
        i32 conn = ConnectNamedPipe(h, (pointer)&ov[0]);
        bool connected = conn != (i32)0;
        if (!connected)
            {
            u32 e = GetLastError();
            if (e == (u32)_IPCWIN_CONNECTED)
                connected = true;
            else if (e == (u32)_IPCWIN_PENDING)
                {
                u32 n = (u32)0;
                if (WaitForSingleObject(ev, (u32)10000) == (u32)0
                    && GetOverlappedResult(h, (pointer)&ov[0], &n, (i32)0) != (i32)0)
                    connected = true;
                }
            }
        CloseHandle(ev);
        if (!connected)
            {
            TerminateProcess(proc, (u32)1);
            WaitForSingleObject(proc, (u32)2000);
            CloseHandle(proc);
            CloseHandle(h);
            return String.withCString("the runner did not connect to its pipe");
            }
        IPCWinPipe* pipe = IPCWinPipe.of(h);
        linkOut[0] = IPCPluginLink.of(pipe, proc);
        procOut[0] = proc;
        return (String*)0;
        }
#endif

    IPCPluginRemoteWait* _takeWait(u64 id)
        {
        IPCPluginRemoteWait* found = (IPCPluginRemoteWait*)0;
        _lock.lock();
        for (u32 i = (u32)0; i < _waits.count(); i++)
            {
            IPCPluginRemoteWait* w = (IPCPluginRemoteWait*)_waits.get(i);
            if (w.id == id)
                {
                found = w;
                _waits.removeAt(i);
                break;
                }
            }
        _lock.unlock();
        return found;
        }

    void _dropBuffers(Array* bs)
        {
        if (bs == (Array*)0)
            return;
        for (u32 i = (u32)0; i < bs.count(); i++)
            {
            xcplugin1_region_t rg;
            SharedBuffer* b = (SharedBuffer*)bs.get(i);
            rg.base = b._takeRegion(&rg.size, &rg.length);
            _ipc_plugin_dropRegions(&rg, (u32)1);
            }
        }

    // Sends one outer message to the runner; 0 when it went.
    i32 _put(u16 kind, u64 id, u32 method, Data* payload)
        {
        IPCPluginLink* l = _link;
        if (l == (IPCPluginLink*)0)
            return (i32)1;
        i32 rc = l.put(kind, id, method, payload);
        if (rc == (i32)2 || rc == (i32)3 || rc == (i32)4)
            return rc;
        if (rc != (i32)0)
            return (i32)1;
        return (i32)0;
        }

    // The inner message `outer` carries, its regions mapped and attached to
    // its payload; null with `why` when the bytes are not one.
    static IPCMessage* _inner(IPCMessage* outer, IPCError** why, Array** bsOut)
        {
        Array* bs = IPCPayload.of(outer.payload);
        u32 nb = bs == (Array*)0 ? (u32)0 : bs.count();
        IPCMessage* inner = IPCMessage.decode(outer.payload.bytes(), (u64)outer.payload.length(), nb, why);
        if (inner == (IPCMessage*)0)
            {
            bsOut[0] = bs;
            return (IPCMessage*)0;
            }
        if (nb > (u32)0)
            inner.payload = (Data*)IPCPayload.with(inner.payload, bs);
        bsOut[0] = bs;
        return inner;
        }

    // The runner's reader thread: answers and calls from the image, until
    // the connection closes.
    void run(void)
        {
        IPCPluginLink* l = _link;
        if (l == (IPCPluginLink*)0)
            return;
        while (true)
            {
            IPCError* why = (IPCError*)0;
            IPCMessage* m = l.take(_owner._limits, &why);
            if (m == (IPCMessage*)0)
                {
                if (why != (IPCError*)0)
                    _transportFailed(why);
                break;
                }
            if (m.kind == IPCMessage.helloAck())
                _onHelloAck(m);
            else if (m.kind == IPCMessage.error())
                _onRunnerError(m);
            else if (m.kind == IPCMessage.reply())
                _onReply(m);
            else if (m.kind == IPCMessage.call())
                _onCall(m);
            }
        _gone(l);
        }

    void _onHelloAck(IPCMessage* m)
        {
        Data* hello = (Data*)0;
        if (m.payload != (Data*)0 && m.payload.length() > (u32)0)
            hello = Data.withBytes(m.payload.bytes(), m.payload.length());
        _lock.lock();
        if (!_opening || _openDone)
            {
            _lock.unlock();
            return;
            }
        _openDone = true;
        _openOk = m.method == (u32)0;
        _openHello = hello;
        Sem* sem = _openSem;
        _lock.unlock();
        if (sem != (Sem*)0)
            sem.post();
        }

    void _onRunnerError(IPCMessage* m)
        {
        IPCError* e = _ipc_errorFrom(m.payload);
        _lock.lock();
        if (_opening && !_openDone)
            {
            _openDone = true;
            _openErr = e;
            Sem* sem = _openSem;
            _lock.unlock();
            if (sem != (Sem*)0)
                sem.post();
            return;
            }
        Array* left = _waits;
        _waits = new Array();
        _lock.unlock();
        for (u32 i = (u32)0; i < left.count(); i++)
            _owner._replied(((IPCPluginRemoteWait*)left.get(i)).p, (Data*)0, (Error*)e);
        }

    void _transportFailed(IPCError* why)
        {
        // A malformed message closed the connection: the reader's _gone
        // reports the interruption; in-flight calls get the reason here.
        _lock.lock();
        Array* left = _waits;
        _waits = new Array();
        _lock.unlock();
        for (u32 i = (u32)0; i < left.count(); i++)
            _owner._replied(((IPCPluginRemoteWait*)left.get(i)).p, (Data*)0, (Error*)why);
        }

    // An answer to a call this program made: delivered to the pending call
    // it names, its regions attached as the payload's SharedBuffers.
    void _onReply(IPCMessage* outer)
        {
        IPCError* why = (IPCError*)0;
        Array* bs = (Array*)0;
        IPCMessage* inner = IPCPluginRemoteTransport._inner(outer, &why, &bs);
        if (inner == (IPCMessage*)0)
            {
            _dropBuffers(bs);
            IPCPluginRemoteWait* w = _takeWait(outer.callId);
            if (w != (IPCPluginRemoteWait*)0)
                _owner._replied(w.p, (Data*)0, (Error*)(why != (IPCError*)0 ? why
                        : IPCError.withC(IPCError.decodeFailed(), "IPC: not an IPC message")));
            return;
            }
        IPCPluginRemoteWait* w = _takeWait(outer.callId);
        if (w == (IPCPluginRemoteWait*)0)
            {
            if (IPCPayload.of(inner.payload) != (Array*)0)
                _dropBuffers(IPCPayload.of(inner.payload));
            return;
            }
        if (inner.kind == IPCMessage.error())
            {
            if (IPCPayload.of(inner.payload) != (Array*)0)
                _dropBuffers(IPCPayload.of(inner.payload));
            _owner._replied(w.p, (Data*)0, (Error*)_ipc_errorFrom(inner.payload));
            return;
            }
        if (inner.kind != IPCMessage.reply())
            {
            if (IPCPayload.of(inner.payload) != (Array*)0)
                _dropBuffers(IPCPayload.of(inner.payload));
            _owner._replied(w.p, (Data*)0, (Error*)IPCError.withC(IPCError.decodeFailed(),
                "IPC: the plugin answered with the wrong kind of message"));
            return;
            }
        _owner._replied(w.p, inner.payload, (Error*)0);
        }

    // A call the image made to a protocol this program provides
    // (Plugin.host): dispatched on that protocol's queue, answered as an
    // outer reply.
    void _onCall(IPCMessage* outer)
        {
        IPCError* why = (IPCError*)0;
        Array* bs = (Array*)0;
        IPCMessage* inner = IPCPluginRemoteTransport._inner(outer, &why, &bs);
        if (inner == (IPCMessage*)0)
            {
            _dropBuffers(bs);
            _hostSendError(outer.callId, why != (IPCError*)0 ? why
                                    : IPCError.withC(IPCError.decodeFailed(), "IPC: not an IPC message"));
            return;
            }
        if (inner.kind != IPCMessage.call())
            {
            if (IPCPayload.of(inner.payload) != (Array*)0)
                _dropBuffers(IPCPayload.of(inner.payload));
            _hostSendError(inner.callId, IPCError.withC(IPCError.decodeFailed(), "IPC: a message that is not a call"));
            return;
            }
        IPCPluginService* svc = IPCPluginHosts.serviceFor(inner);
        if (svc == (IPCPluginService*)0)
            {
            if (IPCPayload.of(inner.payload) != (Array*)0)
                _dropBuffers(IPCPayload.of(inner.payload));
            _hostSendError(inner.callId, IPCError.withC(IPCError.unsupportedMethod(),
                        "IPC: no protocol this program provides matches the call"));
            return;
            }
        Data* payload = IPCPayload.limited(inner.payload, svc.limits);
        u32 method = inner.method;
        u64 callId = inner.callId;
        IPCReplier* r = new IPCReplier();
        r._wantsReply = callId != (u64)0;
        r._limits = svc.limits;
        IPCPluginRemoteTransport* me = self;
        r._out = block void(Data* d, Error* e) { me._hostAnswer(callId, d, e); };
        svc.queue.addBlock(block void(void) {
            IPCDispatch_t^ d = svc.iface.dispatch;
            if (d)
                IPC._dispatch(d, svc.impl, method, payload, r, (IPCClient*)0);
        });
        }

    // The implementation's answer to the image's call: an outer reply with
    // the inner reply or error message and its regions.
    void _hostAnswer(u64 callId, Data* d, Error* e)
        {
        if (e != (Error*)0)
            {
            _hostSendError(callId, IPCError.from(e));
            return;
            }
        Array* bs = IPCPayload.of(d);
        u32 nb = bs == (Array*)0 ? (u32)0 : bs.count();
        if (nb > IPCMessage.maxDescriptors())
            {
            _hostSendError(callId, IPCError.withC(IPCError.tooLarge(),
                         "IPC: a message carries at most 64 SharedBuffers"));
            return;
            }
        IPCMessage* m = IPCMessage.make(IPCMessage.reply(), callId, (u32)0, d);
        m.descriptors = nb;
        Data* framed = m.encode();
        if (nb > (u32)0)
            framed = (Data*)IPCPayload.with(framed, bs);
        _put(IPCMessage.reply(), callId, (u32)0, framed);
        }

    void _hostSendError(u64 callId, IPCError* e)
        {
        if (callId == (u64)0)
            return;
        Data* d = Coder.archive((Object*)e, (u8)0);
        IPCMessage* m = IPCMessage.make(IPCMessage.error(), callId, (u32)0, d);
        Data* framed = m.encode();
        _put(IPCMessage.reply(), callId, (u32)0, framed);
        }

    // The runner went away while running: fail what was in flight with
    // interrupted and let the next call start a new runner.
    void _gone(IPCPluginLink* l)
        {
        _lock.lock();
        if (l != _link)
            {
            _lock.unlock();
            return;
            }
        _link = (IPCPluginLink*)0;
        bool closing = _closed;
        _dead = true;
        i32 pid = _pid;
        pointer proc = _winProc;
        _pid = (i32)0;
        _winProc = (pointer)0;
        Array* left = _waits;
        _waits = new Array();
        Sem* sem = (Sem*)0;
        if (_opening && !_openDone)
            {
            _openDone = true;
            _openErr = IPCError.withC(IPCError.interrupted(), "the plugin runner stopped while opening the plugin");
            sem = _openSem;
            _openSem = (Sem*)0;
            }
        _lock.unlock();
        l.close();
        _reapOne(pid, proc);
        if (closing)
            return;
        IPCError* e = IPCError.withC(IPCError.interrupted(), "IPC: the plugin runner exited or crashed during the call");
        for (u32 i = (u32)0; i < left.count(); i++)
            _owner._replied(((IPCPluginRemoteWait*)left.get(i)).p, (Data*)0, (Error*)e);
        if (sem != (Sem*)0)
            sem.post();
        _owner._interrupted();
        }

    // Makes sure a runner is serving (starting one when the last crashed):
    // at most five starts in a minute, then invalidated.
    IPCError* _ensure(void)
        {
        _startLock.lock();
        if (_closed)
            {
            _startLock.unlock();
            return IPCError.withC(IPCError.invalidated(), "IPC: the plugin is closed");
            }
        _lock.lock();
        bool live = !_dead && _link != (IPCPluginLink*)0;
        _lock.unlock();
        if (live)
            {
            _startLock.unlock();
            return (IPCError*)0;
            }
        u64 now = MonotonicClock.monotonicNanos();
        _lock.lock();
        Array* keep = new Array();
        if (_starts != (Array*)0)
            for (u32 i = (u32)0; i < _starts.count(); i++)
                {
                IPCPluginStart* st = (IPCPluginStart*)_starts.get(i);
                if (now - st.at < (u64)60000000000)
                    keep.add((Object*)st);
                }
        _starts = keep;
        bool over = _starts.count() >= (u32)IPCPluginRemoteTransport._maxStarts();
        _lock.unlock();
        if (over)
            {
            _startLock.unlock();
            return IPCError.withC(IPCError.invalidated(), "IPC: the plugin runner stopped too many times in a minute");
            }
        IPCError* e = _start((IPCConnection*)0, false);
        _startLock.unlock();
        return e;
        }

    // Opens `iface` on the plugin image in `dir` (the file `code` in it)
    // through a runner: the host's hello goes in, the image's comes back and
    // is accepted; a failure leaves c failed. Null when it failed.
    static IPCPluginRemoteTransport* open(IPCConnection* c, IPCInterface* iface, String* dir, String* code)
        {
        String* runner = IPCPluginRemoteTransport.runnerPath();
        if (runner == (String*)0 || runner.byteLength() == (u32)0)
            {
            c._fail(IPCError.withC(IPCError.notInstalled(), "the plugin runner cannot be found"));
            return (IPCPluginRemoteTransport*)0;
            }
        IPCPluginRemoteTransport* t = new IPCPluginRemoteTransport();
        t._owner = c;
        t._iface = iface;
        t._dir = dir;
        t._code = code;
        t._runner = runner;
        t._lock = new Mutex();
        t._startLock = new Mutex();
        t._waits = new Array();
        t._starts = new Array();
        IPCError* e = t._start(c, true);
        if (c._invalid)
            return (IPCPluginRemoteTransport*)0;
        if (e != (IPCError*)0)
            {
            c._fail(e);
            return (IPCPluginRemoteTransport*)0;
            }
        return t;
        }

    void close(void)
        {
        _lock.lock();
        if (_closed)
            {
            _lock.unlock();
            return;
            }
        _closed = true;
        IPCPluginLink* l = _link;
        i32 pid = _pid;
        pointer proc = _winProc;
        _pid = (i32)0;
        _winProc = (pointer)0;
        _lock.unlock();
        if (l != (IPCPluginLink*)0)
            {
            l.put(IPCMessage.goodbye(), (u64)0, (u32)0, Data.withLength((u32)0));
            _lock.lock();
            if (_link == l)
                _link = (IPCPluginLink*)0;
            _dead = true;
            _lock.unlock();
            l.close();
            }
        _reapOne(pid, proc);
        }

    void send(IPCConnection* c, IPCPending* p, u16 kind, Data* payload)
        {
        if (_closed || kind != IPCMessage.call())
            {
            c._replied(p, (Data*)0, (Error*)IPCError.withC(IPCError.invalidated(), "IPC: the plugin is closed"));
            return;
            }
        IPCError* e = _ensure();
        if (e != (IPCError*)0)
            {
            c._replied(p, (Data*)0, (Error*)e);
            return;
            }
        Array* bs = IPCPayload.of(payload);
        u32 nb = bs == (Array*)0 ? (u32)0 : bs.count();
        if (nb > IPCMessage.maxDescriptors())
            {
            c._replied(p, (Data*)0, (Error*)IPCError.withC(IPCError.tooLarge(),
                        "IPC: a message carries at most 64 SharedBuffers"));
            return;
            }
        u64 id = (u64)0;
        if (p.hasDone || p.wake != (Sem*)0)
            {
            _lock.lock();
            _nextId = _nextId + (u64)1;
            id = _nextId;
            IPCPluginRemoteWait* w = new IPCPluginRemoteWait();
            w.id = id;
            w.p = p;
            _waits.add((Object*)w);
            _lock.unlock();
            }
        IPCMessage* m = IPCMessage.make(IPCMessage.call(), id, p.method, payload);
        m.descriptors = nb;
        Data* framed = m.encode();
        if (nb > (u32)0)
            framed = (Data*)IPCPayload.with(framed, bs);
        i32 rc = _put(IPCMessage.call(), id, (u32)0, framed);
        if (p.secret && framed != (Data*)0 && framed.bytes() != (u8*)0)
            Memory.wipe((pointer)framed.bytes(), (u64)framed.length());
        if (rc != (i32)0)
            {
            if (id != (u64)0)
                _takeWait(id);
            c._replied(p, (Data*)0, (Error*)(rc >= (i32)2 ? IPCPluginLink.cannotSend(rc)
                    : IPCError.withC(IPCError.interrupted(), "IPC: the plugin runner went away")));
            }
        }
    }

#endif
