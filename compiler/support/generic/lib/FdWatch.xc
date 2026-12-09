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

// FdWatch.xc — a run loop woken when a socket (or any descriptor poll can
// wait on) is ready: a UI program's network on its main thread, waking only
// on I/O rather than polling on a timer.
//
//     FdWatch* w = FdWatch.watch(RunLoop.main(), sock.fd(), (u32)FD_READABLE,
//                                block void(u32 ready) { ... read what came ... });
//     ...
//     w.cancel();                      // before closing the descriptor
//
// One poller thread per process waits in poll() (select() on Windows) on
// every armed watch and a wake socket.  A ready descriptor's block is posted
// to its watch's run loop, and the watch is disarmed until that block has
// run, then armed again: readiness is level-triggered, and a slow handler is
// not flooded with the same "readable" over and over.  `ready` says what is
// ready: FD_READABLE, FD_WRITABLE, FD_ERROR (an error or hang-up on it).
//
// Cancel a watch before closing its descriptor: the number can be reused at
// once by the next socket opened.  A descriptor closed while still watched is
// reported once, as FD_ERROR, and the watch then cancels itself -- within
// about half a second: closing a descriptor does not wake a poll() already
// waiting on it (Linux reports it only when a poll starts), so while there are
// watches the poller looks again every 500 ms.  With none, it sleeps.
//
// Windows: select(), not WSAPoll, which does not report a non-blocking
// connect that failed (a known Winsock bug); select puts it in the error set,
// so a watch for FD_WRITABLE on a connecting socket hears FD_ERROR.

#if ARCH_6502 || ARCH_m68k || OS_xtos || ARCH_wasm32
#error "FdWatch: no descriptors to wait on for this target (arm64, x86_64, win64 or android)"
#endif

#import "Foundation.xc"
#import "RunLoop.xc"
#import "Socket.xc"

#define FD_READABLE 1
#define FD_WRITABLE 2
#define FD_ERROR 4

#if OS_windows
i32 select(i32 n, pointer readfds, pointer writefds, pointer exceptfds, pointer timeout);
#endif

class FdWatch
    {
    RunLoop* _loop;
    i64 _fd;
    u32 _events;
    block _work void(u32 ready);
    bool _armed;
    bool _cancelled;

    // Wake `loop` with `work(ready)` whenever `fd` is ready for `events`
    // (FD_READABLE and/or FD_WRITABLE; errors are always reported).
    static FdWatch* watch(RunLoop* loop, i64 fd, u32 events, block work void(u32 ready))
        {
        FdWatch* w = new FdWatch();
        w._loop = loop;
        w._fd = fd;
        w._events = events;
        w._work = work;
        w._armed = true;
        w._cancelled = false;
        _FdPoller.shared().add(w);
        return w;
        }

    // No more calls (a block already posted does not run).  Call it before
    // closing the descriptor.
    void cancel(void)
        {
        _FdPoller* p = _FdPoller.shared();
        p._lock.lock();
        _cancelled = true;
        p._lock.unlock();
        p.wakeUp();
        }

    bool isCancelled(void)
        {
        return _cancelled;
        }

    i64 fd(void)
        {
        return _fd;
        }

    // On the loop's thread: run the block, then wait for the descriptor again
    // (or, for one closed under the watch, stop).
    void _deliver(u32 ready, bool gone)
        {
        if (_cancelled)
            return;
        _work(ready);
        _FdPoller* p = _FdPoller.shared();
        p._lock.lock();
        if (gone)
            _cancelled = true;
        else
            _armed = true;
        p._lock.unlock();
        p.wakeUp();
        }
    }

_FdPoller* _fdpoller_shared = (_FdPoller*)0;

class _FdPoller
    {
    Mutex* _lock;
    Array* _watches;   // FdWatch@, armed or not; cancelled ones are dropped
    Thread* _thread;
    i64 _wake;         // a loopback UDP socket connected to itself
    u8 _addr[16];

    static _FdPoller* shared(void)
        {
        if (_fdpoller_shared == (_FdPoller*)0)
            {
            _FdPoller* p = new _FdPoller();
            p._lock = new Mutex();
            p._watches = new Array();
            p._wake = (i64)-1;
            p._openWake();
            _fdpoller_shared = p;
            }
        return _fdpoller_shared;
        }

    // The wake: a UDP socket bound to 127.0.0.1 and connected to itself, so a
    // send to it makes it readable.  (A socket rather than a pipe: the same
    // on every host, Windows included.)
    void _openWake(void)
        {
        if (!_socket_startup())
            return;
        for (i32 i = (i32)0; i < (i32)16; i = i + (i32)1)
            _addr[i] = (u8)0;
#if OS_darwin
        _addr[0] = (u8)16;
        _addr[1] = (u8)2;                // sin_len, AF_INET
#else
        _addr[0] = (u8)2;                // AF_INET (little-endian u16)
#endif
        _addr[4] = (u8)127;
        _addr[7] = (u8)1;                // 127.0.0.1, port 0: any
#if OS_windows
        u64 s = socket((i32)2, (i32)2, (i32)17);
        if (s == (u64)0xFFFFFFFFFFFFFFFF)
            return;
        i32 len = (i32)16;
        if (bind(s, &_addr[0], (i32)16) != (i32)0 || getsockname(s, &_addr[0], &len) != (i32)0 ||
            connect(s, &_addr[0], (i32)16) != (i32)0)
            {
            closesocket(s);
            return;
            }
        _wake = (i64)s;
#else
        i32 s = socket((i32)2, (i32)2, (i32)17);
        if (s < (i32)0)
            return;
        u32 len = (u32)16;
        if (bind(s, &_addr[0], (u32)16) != (i32)0 || getsockname(s, &_addr[0], &len) != (i32)0 ||
            connect(s, &_addr[0], (u32)16) != (i32)0)
            {
            close(s);
            return;
            }
        _wake = (i64)s;
#endif
        }

    void wakeUp(void)
        {
        if (_wake < (i64)0)
            return;
        u8 b = (u8)1;
#if OS_windows
        send((u64)_wake, &b, (i32)1, (i32)0);
#else
        send((i32)_wake, &b, (u64)1, (i32)0);
#endif
        }

    void _drainWake(void)
        {
        u8 buf[64];
#if OS_windows
        // non-blocking enough: only called when select said it is readable
        recv((u64)_wake, &buf[0], (i32)64, (i32)0);
#else
        // every queued wake datagram, without blocking (MSG_DONTWAIT)
#if OS_darwin
        while (recv((i32)_wake, &buf[0], (u64)64, (i32)0x80) > (i64)0)
            {
            }
#else
        while (recv((i32)_wake, &buf[0], (u64)64, (i32)0x40) > (i64)0)
            {
            }
#endif
#endif
        }

    void add(FdWatch* w)
        {
        _lock.lock();
        _watches.add((Object*)w);
        if (_thread == (Thread*)0)
            {
            _thread = Thread.spawn(&self._run);
            _thread.detach();
            }
        _lock.unlock();
        self.wakeUp();
        }

    // The armed, live watches (cancelled ones dropped), under the lock.
    Array* _armedWatches(void)
        {
        Array* keep = new Array();
        Array* armed = new Array();
        for (u32 i = (u32)0; i < _watches.count(); i = i + (u32)1)
            {
            FdWatch* w = (FdWatch*)_watches.get(i);
            if (w._cancelled)
                continue;
            keep.add((Object*)w);
            if (w._armed)
                armed.add((Object*)w);
            }
        _watches = keep;
        return armed;
        }

    // Post `w`'s block for `ready` (it is disarmed until the block has run).
    void _fire(FdWatch* w, u32 ready, bool gone)
        {
        _lock.lock();
        bool live = !w._cancelled && w._armed;
        if (live)
            w._armed = false;
        _lock.unlock();
        if (!live)
            return;
        FdWatch* me = w;
        u32 r = ready;
        bool g = gone;
        w._loop.post(block void(void) { me._deliver(r, g); });
        }

#if OS_windows
    // fd_set: a u32 count, padding, then the sockets as u64.
    static void _setClear(u8* set)
        {
        *(u32*)set = (u32)0;
        }
    static void _setAdd(u8* set, u64 s)
        {
        u32 n = *(u32*)set;
        u64* a = (u64*)&set[8];
        a[n] = s;
        *(u32*)set = n + (u32)1;
        }
    static bool _setHas(u8* set, u64 s)
        {
        u32 n = *(u32*)set;
        u64* a = (u64*)&set[8];
        for (u32 i = (u32)0; i < n; i = i + (u32)1)
            {
            if (a[i] == s)
                return true;
            }
        return false;
        }
#endif

    void _run(void)
        {
        while (true)
            {
            _lock.lock();
            Array* armed = self._armedWatches();
            _lock.unlock();
            u32 n = armed.count();
#if OS_windows
            u32 bytes = (u32)8 + (n + (u32)1) * (u32)8;
            u8* rs = new u8[bytes];
            u8* ws = new u8[bytes];
            u8* es = new u8[bytes];
            _FdPoller._setClear(rs);
            _FdPoller._setClear(ws);
            _FdPoller._setClear(es);
            if (_wake >= (i64)0)
                _FdPoller._setAdd(rs, (u64)_wake);
            for (u32 i = (u32)0; i < n; i = i + (u32)1)
                {
                FdWatch* w = (FdWatch*)armed.get(i);
                if ((w._events & (u32)FD_READABLE) != (u32)0)
                    _FdPoller._setAdd(rs, (u64)w._fd);
                if ((w._events & (u32)FD_WRITABLE) != (u32)0)
                    _FdPoller._setAdd(ws, (u64)w._fd);
                _FdPoller._setAdd(es, (u64)w._fd);
                }
            u8 every[16]; // struct timeval: 500 ms while there are watches (a closed socket is seen)
            *(i32*)&every[0] = (i32)0;
            *(i32*)&every[4] = (i32)500000;
            i32 got = select((i32)0, (pointer)rs, (pointer)ws, (pointer)es, n > (u32)0 ? (pointer)&every[0] : (pointer)0);
            if (got < (i32)0)
                {
                // a socket closed under a watch makes the whole select fail: find it alone
                for (u32 i = (u32)0; i < n; i = i + (u32)1)
                    {
                    FdWatch* w = (FdWatch*)armed.get(i);
                    _FdPoller._setClear(es);
                    _FdPoller._setAdd(es, (u64)w._fd);
                    u8 tv[8];
                    *(i32*)&tv[0] = (i32)0;
                    *(i32*)&tv[4] = (i32)0;
                    if (select((i32)0, (pointer)0, (pointer)0, (pointer)es, (pointer)&tv[0]) < (i32)0)
                        self._fire(w, (u32)FD_ERROR, true);
                    }
                }
            else
                {
                if (_wake >= (i64)0 && _FdPoller._setHas(rs, (u64)_wake))
                    self._drainWake();
                for (u32 i = (u32)0; i < n; i = i + (u32)1)
                    {
                    FdWatch* w = (FdWatch*)armed.get(i);
                    u32 ready = (u32)0;
                    if (_FdPoller._setHas(rs, (u64)w._fd))
                        ready = ready | (u32)FD_READABLE;
                    if (_FdPoller._setHas(ws, (u64)w._fd))
                        ready = ready | (u32)FD_WRITABLE;
                    if (_FdPoller._setHas(es, (u64)w._fd))
                        ready = ready | (u32)FD_ERROR;
                    if (ready != (u32)0)
                        {
                        // a socket closed under the watch can wake select as readable (Wine does): no
                        // longer a socket, it is reported as closed, once, not as ready
                        i32 type = (i32)0;
                        i32 tl = (i32)4;
                        if (getsockopt((u64)w._fd, (i32)0xFFFF, (i32)0x1008, (u8*)&type, &tl) != (i32)0)   // SOL_SOCKET, SO_TYPE
                            self._fire(w, (u32)FD_ERROR, true);
                        else
                            self._fire(w, ready, false);
                        }
                    }
                }
#else
            _SocketPoll* polls = (_SocketPoll*)new u8[(n + (u32)1) * (u32)sizeof(_SocketPoll)];
            polls[0].fd = (i32)_wake;
            polls[0].events = (i16)1;    // POLLIN
            polls[0].revents = (i16)0;
            for (u32 i = (u32)0; i < n; i = i + (u32)1)
                {
                FdWatch* w = (FdWatch*)armed.get(i);
                i16 ev = (i16)0;
                if ((w._events & (u32)FD_READABLE) != (u32)0)
                    ev = ev | (i16)1;    // POLLIN
                if ((w._events & (u32)FD_WRITABLE) != (u32)0)
                    ev = ev | (i16)4;    // POLLOUT
                polls[i + (u32)1].fd = (i32)w._fd;
                polls[i + (u32)1].events = ev;
                polls[i + (u32)1].revents = (i16)0;
                }
#if LIBC_glibc || LIBC_musl
            i32 got = poll((pointer)polls, (u64)(n + (u32)1), n > (u32)0 ? (i32)500 : (i32)-1);
#else
            i32 got = poll((pointer)polls, n + (u32)1, n > (u32)0 ? (i32)500 : (i32)-1);
#endif
            if (got > (i32)0)
                {
                if (polls[0].revents != (i16)0)
                    self._drainWake();
                for (u32 i = (u32)0; i < n; i = i + (u32)1)
                    {
                    FdWatch* w = (FdWatch*)armed.get(i);
                    i16 re = polls[i + (u32)1].revents;
                    if (re == (i16)0)
                        continue;
                    // POLLNVAL (32): the descriptor was closed under the watch
                    bool gone = (re & (i16)32) != (i16)0;
                    u32 ready = (u32)0;
                    if ((re & (i16)1) != (i16)0)
                        ready = ready | (u32)FD_READABLE;
                    if ((re & (i16)4) != (i16)0)
                        ready = ready | (u32)FD_WRITABLE;
                    if ((re & (i16)(8 | 16 | 32)) != (i16)0)   // POLLERR, POLLHUP, POLLNVAL
                        ready = ready | (u32)FD_ERROR;
                    self._fire(w, ready, gone);
                    }
                }
#endif
            }
        }
    }
