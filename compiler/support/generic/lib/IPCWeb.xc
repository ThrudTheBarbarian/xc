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

// IPCWeb.xc — IPC on wasm32: the worker is a Web Worker on the same origin,
// or a cross-origin iframe for a worker served from another origin; the
// transport is postMessage with transferables (ipc.md, a worker on the web).
//
// The host layer (#package xcipc, in the wasm32 runtime) is the broker,
// where the OS kernel is on Linux: the page in a browser, the rig's main
// thread under Node. It owns the services, the connections (a MessagePort
// pair each) and the SharedBuffers' host buffers, and reads and writes the
// program's linear memory directly. The program's threads reach it through a
// control block in shared memory: a request is written under a lock, the
// broker is woken, and the answer is waited for on the state word. A
// blocking wait (accept, recv) polls the broker and then sleeps on an event
// word the broker bumps when something is queued.
//
// Identity: a peer's origin, and the worker script's SHA-256. sameOrigin()
// is the default both ways; executableHash() is the worker script's hash
// (checked by the client). Anything else is refused with the reason, as
// Linux refuses `team`.

#package xcipc
extern i32 _x_ipc_listen(u8* name, u32 n);
extern i32 _x_ipc_accept(i32 timeoutMs);
extern i32 _x_ipc_connect(u8* name, u32 n);
extern i32 _x_ipc_send(i32 conn, u8* frame, u32 len, u32* ids, u32 nIds);
extern i32 _x_ipc_recv(i32 conn, i32 timeoutMs);
extern i32 _x_ipc_take(i32 conn, u8* buf, u32 cap, u32* desc, u32 descCap);
extern i32 _x_ipc_drop(i32 conn);
extern void _x_ipc_close(i32 conn);
extern i32 _x_ipc_peer(i32 conn, u8* what, u32 whatLen, u8* buf, u32 cap);
extern i32 _x_ipc_self(u8* what, u32 whatLen, u8* buf, u32 cap);
// Installing a worker: the install request (see IPCWeb.install) or a
// name, and a reply the host writes: u32 code (0: done), u32 value, u32
// message length, the message's UTF-8 bytes. Returns the bytes written.
extern i32 _x_ipc_install(u8* req, u32 reqLen, u8* out, u32 outCap);
extern i32 _x_ipc_uninstall(u8* name, u32 nameLen, u8* out, u32 outCap);
extern i32 _x_ipc_status(u8* name, u32 nameLen, u8* out, u32 outCap);
// The SHA-256 IPC.install recorded for the name, as 64 hex digits in the
// reply's message, or an empty message when there is no record.
extern i32 _x_ipc_record(u8* name, u32 nameLen, u8* out, u32 outCap);
extern void _x_ipc_hold(i32 delta);

#import "Memory.xc"

// One thread's name in the worker, serialising calls on the queue the
// wasm32 OperationQueue runs inline.
Mutex* _ipc_web_calls;

// Who wrote a message, as the host says: an origin, and the SHA-256 of the
// script it runs when that is known (the worker's, when checking a worker).
class IPCWebPeer
    {
    String* _origin;
    String* _hash;

    static IPCWebPeer* of(String* o, String* h)
        {
        IPCWebPeer* p = new IPCWebPeer();
        p._origin = o == (String*)0 ? String.withCString("") : o;
        p._hash = h == (String*)0 ? String.withCString("") : h;
        return p;
        }

    // Why the peer does not meet `r`, or null when it does.
    String* why(IPCRequirement* r)
        {
        String* what = r.kind();
        if (what.equals(String.withCString("none")))
            return (String*)0;
        if (what.equals(String.withCString("sameOrigin")))
            {
            String* mine = IPCWeb.selfWhat("origin");
            return _origin.equals(mine) ? (String*)0
                 : String.withFormat("it is from %s, not %s", _origin.cString(), mine.cString());
            }
        if (what.equals(String.withCString("executableHash")))
            {
            if (_hash.byteLength() == (u32)0)
                return String.withCString("its script's SHA-256 is not known on the web");
            return _hash.lowercased().equals(r.value().lowercased()) ? (String*)0
                 : String.withFormat("its script's SHA-256 is %s, not %s", _hash.cString(), r.value().cString());
            }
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
        return String.withFormat("IPCRequirement.%s is not available on the web", what.cString());
        }
    }

// The wire as IPCWeb speaks it: IPCMessage's frame as bytes, the
// SharedBuffers' host buffers beside it (up to 64 descriptors), through the
// xcipc host layer.
class IPCWebWire
    {
    // Writes one message of `kind`; each sender's SharedBuffer is emptied.
    // 0 when it went, 1 when the connection has gone, 2 when there are more
    // buffers than a message carries, 3 when no host buffer could be made
    // for one: nothing is sent then.
    static i32 put(i32 conn, u16 kind, u64 id, u32 method, Data* payload)
        {
        IPCMessage* m = IPCMessage.make(kind, id, method, payload);
        Array* bs = IPCPayload.of(payload);
        u32 nb = bs == (Array*)0 ? (u32)0 : bs.count();
        if (nb > IPCMessage.maxDescriptors())
            return (i32)2;
        u32 ids[64];                    // IPCMessage.maxDescriptors()
        for (u32 i = (u32)0; i < nb; i++)
            {
            i32 h = ((SharedBuffer*)bs.get(i))._takeHandle();
            if (h <= (i32)0)
                {
                for (u32 j = (u32)0; j < i; j++)
                    _x_shb_free((i32)ids[j]);
                return (i32)3;
                }
            ids[i] = (u32)h;
            }
        m.descriptors = nb;
        Data* framed = m.encode();      // a secret payload's frame is secret storage too
        return _x_ipc_send(conn, framed.bytes(), framed.length(), nb == (u32)0 ? (u32*)0 : &ids[0], nb);
        }

    // Why put returned 2 or 3.
    static IPCError* _cannotSend(i32 rc)
        {
        return IPCError.withC(IPCError.tooLarge(), rc == (i32)3
            ? "IPC: a SharedBuffer could not be sent: no host buffer could be made for it"
            : "IPC: a message carries at most 64 SharedBuffers on the web");
        }

    // The buffers that came with a message, as read-only SharedBuffers over
    // their host buffers; null with `why` when one did not come.
    static Array* _regions(u32* desc, u32 n, IPCError** why)
        {
        Array* out = new Array();
        for (u32 i = (u32)0; i < n; i++)
            {
            u32 id = desc[i * (u32)2];
            u32 len = desc[i * (u32)2 + (u32)1];
            if (id == (u32)0)
                {
                for (u32 j = i + (u32)1; j < n; j++)
                    _x_shb_free((i32)desc[j * (u32)2]);
                why[0] = IPCError.withC(IPCError.decodeFailed(), "IPC: a SharedBuffer that came without a buffer");
                return (Array*)0;
                }
            out.add((Object*)SharedBuffer._fromHandle((i32)id, (u64)len));
            }
        return out;
        }

    // The next message, waiting as long as it takes. Null when the
    // connection has closed (`why` null) or what came is not a message
    // (`why` says so, and the connection is closed). A message over the
    // limit is dropped: it comes back without its payload, `why` saying it
    // was too large, and the connection carries on.
    static IPCMessage* take(i32 conn, CoderLimits* limits, IPCError** why)
        {
        why[0] = (IPCError*)0;
        u32 cap = limits != (CoderLimits*)0 ? limits.maxBytes : (u32)16777216;
        i32 got = _x_ipc_recv(conn, (i32)-1);
        if (got < (i32)0)
            return (IPCMessage*)0;
        u64 total = (u64)got;
        bool over = total < (u64)IPCMessage.headerBytes()
                 || total - (u64)IPCMessage.headerBytes() > (u64)cap + (u64)65536
                 || total > (u64)$10000000;
        u32 takeLen = over ? (total < (u64)IPCMessage.headerBytes() ? (u32)total : IPCMessage.headerBytes()) : (u32)total;
        Data* f = Data.withLength(takeLen);
        u32 desc[128];                  // 64 descriptors, {id, length} each
        i32 nf = _x_ipc_take(conn, f.bytes(), takeLen, &desc[0], IPCMessage.maxDescriptors());
        if (nf < (i32)0)
            {
            _x_ipc_close(conn);
            why[0] = IPCError.withC(IPCError.decodeFailed(), "IPC: the host layer could not hand over the message");
            return (IPCMessage*)0;
            }
        u8* b = f.bytes();
        if (takeLen < IPCMessage.headerBytes() || b[0] != (u8)'x' || b[1] != (u8)'I' || b[2] != (u8)'P' || b[3] != (u8)'C'
            || total > (u64)$10000000)
            {
            _x_ipc_close(conn);
            why[0] = IPCError.withC(IPCError.decodeFailed(), "IPC: not an IPC message, or one past any limit");
            return (IPCMessage*)0;
            }
        if (over)
            {
            why[0] = IPCError.with(IPCError.tooLarge(),
                                   String.withFormat("IPC: the message is %lu bytes, more than the limit of %u", total, cap));
            return IPCMessage.make((u16)IPCMessage._get(b, (u32)6, (u32)2), IPCMessage._get(b, (u32)8, (u32)8),
                                   (u32)IPCMessage._get(b, (u32)16, (u32)4), (Data*)0);
            }
        if (IPCMessage._get(b, (u32)4, (u32)2) != (u64)1)
            {
            _x_ipc_close(conn);
            why[0] = IPCError.withC(IPCError.versionMismatch(), "IPC: the peer speaks another wire version");
            return (IPCMessage*)0;
            }
        IPCMessage* m = IPCMessage.decode(b, total, (u32)nf, why);
        // decode copied a secret payload into secret storage; these bytes
        // are this transport's own.
        if (m != (IPCMessage*)0 && IPCMessage.holdsSecret(b + IPCMessage.headerBytes(), (u32)(total - (u64)IPCMessage.headerBytes())))
            Memory.wipe((pointer)b, total);
        if (m == (IPCMessage*)0)
            {
            _x_ipc_close(conn);
            return m;
            }
        if (nf > (u32)0)
            {
            Array* regions = IPCWebWire._regions(&desc[0], (u32)nf, why);
            if (regions == (Array*)0)
                {
                _x_ipc_close(conn);
                return (IPCMessage*)0;
                }
            m.payload = (Data*)IPCPayload.with(m.payload, regions);
            }
        return m;
        }
    }

// A call sent and not yet answered.
class IPCWebWait
    {
    u64 id;
    IPCPending* p;
    bool hello;
    bool async;     // an asynchronous call: keeps the program's event loop alive until answered
    }

class IPCWebTransport : IPCTransport
    {
    IPCConnection* _owner;
    String* _name;
    IPCRequirement* _req;
    i32 _conn;
    Mutex* _wl;         // one writer at a time
    Array* _waits;      // IPCWebWait, under the connection's lock
    u64 _nextId;
    bool _closed;       // this side closed it
    bool _stale;        // the worker went away: the next call connects again
    bool _helloDone;
    IPCError* _refused;

    // Connects and checks the worker; null with c failed when it cannot.
    static IPCWebTransport* open(IPCConnection* c, String* name, IPCRequirement* req)
        {
        IPCWebTransport* t = new IPCWebTransport();
        t._owner = c;
        t._name = name;
        t._req = req;
        t._wl = new Mutex();
        t._waits = new Array();
        t._conn = (i32)0;
        t._nextId = (u64)0;
        IPCError* e = t._connect();
        if (e != (IPCError*)0)
            {
            c._fail(e);
            return (IPCWebTransport*)0;
            }
        return t;
        }

    // A connection to the worker, checked; the reason when there is none.
    IPCError* _connect(void)
        {
        i32 r = _x_ipc_connect(_name.cString(), _name.byteLength());
        if (r < (i32)0)
            {
            i32 code = (i32)0 - r;
            if (code == IPCError.notInstalled())
                return IPC._nothingServes(_name);
            if (code == IPCError.authenticationFailed())
                // an installed worker whose script is no longer the one
                // installed: the host will not start it
                return IPCError.with(code, String.withFormat(
                    "IPC: the worker's script changed since it was installed; install '%s' again", _name.cString()));
            return IPCError.with(code, String.withFormat("IPC: the broker did not connect '%s'", _name.cString()));
            }
        if (r == (i32)0)
            return IPC._nothingServes(_name);
        _conn = r;
        // Who the worker is comes from the host: the origin its script was
        // loaded from, and its script's SHA-256. Checked before any message.
        IPCWebPeer* peer = IPCWebPeer.of(IPCWeb.peerWhat(_conn, "origin"), IPCWeb.peerWhat(_conn, "hash"));
        String* why = peer.why(_req);
        if (why != (String*)0)
            {
            _x_ipc_close(_conn);
            _conn = (i32)0;
            return IPCError.with(IPCError.authenticationFailed(),
                                 String.withFormat("IPC: the worker fails the requirement: %s", why.cString()));
            }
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
        IPCHello* hello = IPCWeb.helloFrom(h.result);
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
        IPCWebWait* w = (IPCWebWait*)0;
        if (p.hasDone || p.wake != (Sem*)0)
            {
            c._lock.lock();
            _nextId = _nextId + (u64)1;
            id = _nextId;
            w = new IPCWebWait();
            w.id = id;
            w.p = p;
            w.hello = hello;
            w.async = !hello && p.hasDone && p.wake == (Sem*)0;
            _waits.add((Object*)w);
            c._lock.unlock();
            if (w.async)
                _x_ipc_hold((i32)1);
            }
        i32 conn = _conn;
        _wl.lock();
        i32 rc = conn > (i32)0 ? IPCWebWire.put(conn, kind, id, p.method, payload) : (i32)1;
        _wl.unlock();
        if (rc != (i32)0)
            {
            if (w != (IPCWebWait*)0)
                _drop(w);
            c._replied(p, (Data*)0, (Error*)(rc >= (i32)2 ? IPCWebWire._cannotSend(rc)
                                                         : IPCError.withC(IPCError.interrupted(), "IPC: the worker went away")));
            if (w != (IPCWebWait*)0 && w.async)
                _x_ipc_hold((i32)-1);
            }
        }

    void _drop(IPCWebWait* w)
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

    IPCWebWait* _take(u64 id)
        {
        IPCWebWait* found = (IPCWebWait*)0;
        _owner._lock.lock();
        for (u32 i = (u32)0; i < _waits.count(); i++)
            {
            IPCWebWait* w = (IPCWebWait*)_waits.get(i);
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

    // The replies, until the connection closes.
    void run(void)
        {
        i32 conn = _conn;
        IPCError* lastWhy = (IPCError*)0;
        while (true)
            {
            IPCError* why = (IPCError*)0;
            IPCMessage* m = IPCWebWire.take(conn, _owner._limits, &why);
            if (m == (IPCMessage*)0)
                {
                lastWhy = why;
                break;
                }
            if (m.callId == (u64)0)
                {
                // The worker's only unasked message: it refused this program.
                if (m.kind == IPCMessage.error())
                    _refused = IPCError.from((Error*)_ipc_errorFrom(m.payload));
                continue;
                }
            IPCWebWait* w = _take(m.callId);
            if (w == (IPCWebWait*)0)
                continue;                       // a call that timed out
            if (why != (IPCError*)0)
                _owner._replied(w.p, (Data*)0, (Error*)why);
            else if (m.kind == IPCMessage.error())
                _owner._replied(w.p, (Data*)0, (Error*)_ipc_errorFrom(m.payload));
            else if (m.kind != (w.hello ? IPCMessage.helloAck() : IPCMessage.reply()))
                _owner._replied(w.p, (Data*)0, (Error*)IPCError.withC(IPCError.decodeFailed(), "IPC: the worker answered with the wrong kind of message"));
            else
                _owner._replied(w.p, m.payload, (Error*)0);
            if (w.async)
                _x_ipc_hold((i32)-1);
            }
        if (conn != _conn || _closed)
            return;
        // The worker went away: what was in flight fails first, then
        // onInterrupted, and the next call connects again.
        _stale = true;
        _owner._lock.lock();
        Array* left = _waits;
        _waits = new Array();
        _owner._lock.unlock();
        IPCError* e = _refused != (IPCError*)0 ? _refused
                    : lastWhy != (IPCError*)0 ? lastWhy
                    : IPCError.withC(IPCError.interrupted(), "IPC: the worker exited or crashed during the call");
        for (u32 i = (u32)0; i < left.count(); i++)
            {
            IPCWebWait* w = (IPCWebWait*)left.get(i);
            _owner._replied(w.p, (Data*)0, (Error*)e);
            if (w.async)
                _x_ipc_hold((i32)-1);
            }
        if (_refused != (IPCError*)0)
            _owner._fail(_refused);
        else if (_helloDone)
            _owner._interrupted();
        }

    void close(void)
        {
        _closed = true;
        i32 conn = _conn;
        if (conn > (i32)0)
            _x_ipc_close(conn);
        }
    }

// A worker's listener: each client checked when it is accepted, then its
// calls run on a thread of its own.
class IPCWebServer
    {
    IPCServed* svc;
    IPCRequirement* req;

    void run(void)
        {
        while (true)
            {
            i32 conn = _x_ipc_accept((i32)-1);
            if (conn == (i32)0)
                return;
            IPCWebClient* k = new IPCWebClient();
            k.svc = svc;
            k.conn = conn;
            k.req = req;
            Thread* th = Thread.spawn(&k.run);
            th.detach();
            }
        }
    }

// One client of a worker.
class IPCWebClient
    {
    IPCServed* svc;
    i32 conn;
    IPCRequirement* req;

    void run(void)
        {
        String* origin = IPCWeb.peerWhat(conn, "origin");
        String* hash = IPCWeb.peerWhat(conn, "hash");
        String* why = IPCWebPeer.of(origin, hash).why(req);
        if (why != (String*)0)
            {
            // The client hears only that it was refused; why goes to this
            // worker's log.
            Stdio.error(String.withFormat("IPC.serve('%s'): refused a client from %s: %s\n",
                                          svc.name.cString(), origin.cString(), why.cString()));
            IPCError* e = IPCError.withC(IPCError.authenticationFailed(),
                                         "IPC: the worker refused this program: it does not meet the worker's requirement");
            IPCWebWire.put(conn, IPCMessage.error(), (u64)0, (u32)0, Coder.archive((Object*)e, (u8)0));
            _x_ipc_close(conn);
            return;
            }
        IPCClient* who = IPCClient.make((i32)0, (u32)0);
        who._origin = origin;
        IPCIdle* idle = IPCIdle.shared();
        idle.clientIn();
        while (true)
            {
            IPCError* bad = (IPCError*)0;
            IPCMessage* m = IPCWebWire.take(conn, svc.limits, &bad);
            if (m == (IPCMessage*)0)
                break;
            if (bad != (IPCError*)0)
                {
                if (m.callId != (u64)0)
                    IPCWebWire.put(conn, IPCMessage.error(), m.callId, (u32)0, Coder.archive((Object*)bad, (u8)0));
                continue;
                }
            _received(m, who, idle);
            }
        _x_ipc_close(conn);
        idle.enter();
        svc._gone(who);
        svc.queue.addBlock(block void(void) { idle.leave(); });
        svc.queue.waitUntilAllFinished();
        idle.clientOut();
        }

    void _received(IPCMessage* m, IPCClient* who, IPCIdle* idle)
        {
        i32 c = conn;
        Mutex* lock = _ipc_web_calls;
        u64 id = m.callId;
        if (m.kind == IPCMessage.hello())
            {
            IPCWebWire.put(c, IPCMessage.helloAck(), id, (u32)0, IPC._helloRecord(svc.iface));
            return;
            }
        if (m.kind != IPCMessage.call())
            {
            IPCError* e = IPCError.withC(IPCError.decodeFailed(), "IPC: a client sent a message that is not a call");
            if (id != (u64)0)
                IPCWebWire.put(c, IPCMessage.error(), id, (u32)0, Coder.archive((Object*)e, (u8)0));
            return;
            }
        IPCReplier* r = new IPCReplier();
        r._wantsReply = id != (u64)0;
        r._limits = svc.limits;
        r._out = block void(Data* d, Error* e) {
            if (e != (Error*)0)
                IPCWebWire.put(c, IPCMessage.error(), id, (u32)0, Coder.archive((Object*)IPCError.from(e), (u8)0));
            else
                {
                i32 rc = IPCWebWire.put(c, IPCMessage.reply(), id, (u32)0, d);
                if (rc >= (i32)2)
                    IPCWebWire.put(c, IPCMessage.error(), id, (u32)0, Coder.archive((Object*)IPCWebWire._cannotSend(rc), (u8)0));
                }
            };
        u32 method = m.method;
        Data* payload = IPCPayload.limited(m.payload, svc.limits);
        IPCServed* sv = svc;
        idle.enter();
        // OperationQueue has no thread of its own on wasm32: the reader
        // thread drains what it added, under the lock that makes the
        // worker's calls one at a time across connections too.
        lock.lock();
        sv.queue.addBlock(block void(void) {
            IPCDispatch_t^ d = sv.iface.dispatch;
            if (d)
                IPC._dispatch(d, sv.impl, method, payload, r, who);
            idle.leave();
            });
        sv.queue.waitUntilAllFinished();
        lock.unlock();
        }
    }

class IPCWeb
    {
    // A name is letters, digits, '.', '-' and '_', at most 200 bytes.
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

    // What the host says of this program ("origin", "hash"), as a String;
    // empty when it does not say.
    static String* selfWhat(string what)
        {
        String* w = String.withCString(what);
        u8 buf[512];
        i32 n = _x_ipc_self(w.cString(), w.byteLength(), &buf[0], (u32)512);
        if (n < (i32)0 || n > (i32)512)
            return String.withCString("");
        return String.withBytes(&buf[0], (u32)n);
        }

    // What the host says of the peer at `conn`.
    static String* peerWhat(i32 conn, string what)
        {
        String* w = String.withCString(what);
        u8 buf[512];
        i32 n = _x_ipc_peer(conn, w.cString(), w.byteLength(), &buf[0], (u32)512);
        if (n < (i32)0 || n > (i32)512)
            return String.withCString("");
        return String.withBytes(&buf[0], (u32)n);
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

    // What a client wants of the worker by default: the worker script
    // IPC.install recorded (its SHA-256), on this origin; with no record,
    // the same origin.
    static IPCRequirement* workerDefault(String* name)
        {
        String* h = IPCWeb.recordedHash(name);
        if (h.byteLength() == (u32)64)
            return IPCRequirement.sameOrigin().and(IPCRequirement.executableHash(h));
        return IPCRequirement.sameOrigin();
        }

    // ── Installing a worker ─────────────────────────────────────────────

    static void _put32(Data* d, u32 v)
        {
        d.appendByte((u8)(v & (u32)0xFF));
        d.appendByte((u8)((v >> (u32)8) & (u32)0xFF));
        d.appendByte((u8)((v >> (u32)16) & (u32)0xFF));
        d.appendByte((u8)((v >> (u32)24) & (u32)0xFF));
        }

    static void _putString(Data* d, String* s)
        {
        if (s == (String*)0)
            {
            _put32(d, (u32)0);
            return;
            }
        _put32(d, s.byteLength());
        if (s.byteLength() > (u32)0)
            d.appendBytes(s.cString(), s.byteLength());
        }

    static u32 _get32(u8* p, u32 off)
        {
        return (u32)p[off] | ((u32)p[off + (u32)1] << (u32)8) | ((u32)p[off + (u32)2] << (u32)16)
             | ((u32)p[off + (u32)3] << (u32)24);
        }

    // Why the host refused, or null when it answered `code` 0; `value` (may
    // be null) gets the reply's value, `msg` (may be null) its message bytes.
    static IPCError* _reply(i32 n, u8* out, u32 cap, u32* value, u8** msg, u32* msgLen)
        {
        if (n < (i32)12 || (u32)n > cap)
            return IPCError.withC(IPCError.notInstalled(), "IPC: the host's broker did not answer");
        u32 code = _get32(out, (u32)0);
        if (value != (u32*)0)
            value[0] = _get32(out, (u32)4);
        u32 ml = _get32(out, (u32)8);
        if (ml > (u32)n - (u32)12)
            ml = (u32)n - (u32)12;
        if (msg != (u8**)0)
            msg[0] = &out[12];
        if (msgLen != (u32*)0)
            msgLen[0] = ml;
        if (code == (u32)0)
            return (IPCError*)0;
        String* m = ml > (u32)0 ? String.withBytes(&out[12], ml)
                                : String.withCString("IPC: the host's broker refused the request");
        return IPCError.with((i32)code, m);
        }

    // Installs the worker script `a.executable` as `a.name`: the host
    // fetches it, hashes it (checking `a.integrity` when set), records the
    // name, URL and hash for this origin, and stops an earlier worker of the
    // name. Arguments and the system scope are refused with the reason.
    static IPCError* install(IPCService* a)
        {
        if (a == (IPCService*)0 || a.name == (String*)0)
            return IPCError.withC(IPCError.notInstalled(), "IPC.install: a service needs a name and the worker script's URL");
        Data* req = new Data();
        _putString(req, a.name);
        _putString(req, a.executable);
        _putString(req, a.integrity);
        u32 n = a.arguments == (Array*)0 ? (u32)0 : a.arguments.count();
        _put32(req, n);
        for (u32 i = (u32)0; i < n; i++)
            _putString(req, (String*)a.arguments.get(i));
        _put32(req, (a.isSystem() ? (u32)1 : (u32)0) | (a.restartOnCrash ? (u32)2 : (u32)0));
        u8 out[1024];
        i32 got = _x_ipc_install(req.bytes(), req.length(), &out[0], (u32)1024);
        return _reply(got, &out[0], (u32)1024, (u32*)0, (u8**)0, (u32*)0);
        }

    // Removes the record IPC.install wrote for `name` and stops the worker
    // the host started for it.
    static IPCError* uninstall(String* name)
        {
        if (!IPCWeb.nameOK(name))
            return IPCError.withC(IPCError.notInstalled(), "IPC.uninstall: a name is letters, digits, '.', '-' and '_'");
        u8 out[512];
        i32 got = _x_ipc_uninstall(name.cString(), name.byteLength(), &out[0], (u32)512);
        return _reply(got, &out[0], (u32)512, (u32*)0, (u8**)0, (u32*)0);
        }

    // running while the worker program is alive, installed while only its
    // record is, notInstalled otherwise.
    static i32 status(String* name)
        {
        if (!IPCWeb.nameOK(name))
            return IPCStatus.notInstalled();
        u8 out[64];
        u32 v = (u32)0;
        i32 got = _x_ipc_status(name.cString(), name.byteLength(), &out[0], (u32)64);
        if (_reply(got, &out[0], (u32)64, &v, (u8**)0, (u32*)0) != (IPCError*)0)
            return IPCStatus.notInstalled();
        return (i32)v;
        }

    // The SHA-256 IPC.install recorded for `name`, as 64 hex digits; empty
    // when there is no record.
    static String* recordedHash(String* name)
        {
        if (!IPCWeb.nameOK(name))
            return String.withCString("");
        u8 out[256];
        u8* msg = (u8*)0;
        u32 ml = (u32)0;
        i32 got = _x_ipc_record(name.cString(), name.byteLength(), &out[0], (u32)256);
        if (_reply(got, &out[0], (u32)256, (u32*)0, &msg, &ml) != (IPCError*)0 || ml == (u32)0)
            return String.withCString("");
        return String.withBytes(msg, ml);
        }

    // ── The client ──────────────────────────────────────────────────────

    static void connect(IPCConnection* c, String* name, IPCRequirement* worker)
        {
        if (!IPCWeb.nameOK(name))
            {
            c._fail(IPCError.withC(IPCError.notInstalled(), "IPC: a name is letters, digits, '.', '-' and '_'"));
            return;
            }
        IPCRequirement* q = worker != (IPCRequirement*)0 ? worker : IPCWeb.workerDefault(name);
        IPCWebTransport* t = IPCWebTransport.open(c, name, q);
        if (t == (IPCWebTransport*)0)
            return;
        c._transport = (IPCTransport*)t;
        c._handshake();
        t._helloDone = true;
        }

    // ── The worker ──────────────────────────────────────────────────────

    static void serve(IPCServed* s, IPCRequirement* clients)
        {
        if (!IPCWeb.nameOK(s.name))
            {
            Stdio.error(String.withFormat("IPC.serve('%s'): a name is letters, digits, '.', '-' and '_'; serving no one\n", s.name.cString()));
            return;
            }
        i32 r = _x_ipc_listen(s.name.cString(), s.name.byteLength());
        if (r != (i32)0)
            {
            Stdio.error(String.withFormat("IPC.serve('%s'): this program was not started as its worker; serving no one\n", s.name.cString()));
            return;
            }
        if (_ipc_web_calls == (Mutex*)0)
            _ipc_web_calls = new Mutex();
        IPCWebServer* srv = new IPCWebServer();
        srv.svc = s;
        srv.req = clients != (IPCRequirement*)0 ? clients : IPCRequirement.sameOrigin();
        Thread* th = Thread.spawn(&srv.run);
        th.detach();
        IPCIdle.shared().serving();
        }
    }
