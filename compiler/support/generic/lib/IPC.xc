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

// IPC.xc — a client and a worker process talking through an agreed protocol
// (private:docs/Design/ipc.md; #1792).
//
//     protocol Vault :version(1.0) :ipc
//         {
//         void sign(Data* message, block reply void(Data* signature, Error* e));
//         }
//
//     IPC.serve(String.withCString("org.example.vault"), Vault.ipc(), impl, nil);       // the worker
//     Vault* v = (Vault*)IPC.connect(String.withCString("org.example.vault"), Vault.ipc(), nil);
//     v.sign(msg, block void(Data* sig, Error* e) { … });                            // the client
//     auto r = v.signWait(msg, 0);                                                    // or blocking
//
// The compiler generates, for each `:ipc` protocol, a proxy (IPCProxy) whose
// methods encode their arguments, a dispatcher that decodes them and calls the
// implementation, one SecureCodable record class per method's arguments and
// one per its reply (`<P>_<method>Reply`, which the blocking form returns), and
// `<P>.ipc()`, the IPCInterface that ties them together. This file is the
// rest: connections, calls in flight, replies, errors and the transports.
//
// Every reply block runs exactly once: with the result, the implementation's
// error, or a transport error (IPCError). A blocking call always has a timeout
// and returns an error rather than hanging.
//
// ── Transports ──────────────────────────────────────────────────────────────
//
// This version has the in-process transport: a worker served in this process
// and its clients, through the whole encode, decode and dispatch path. The
// worker's calls run on a serial queue of their own; replies to asynchronous
// calls are delivered on the main run loop. The platform transports (XPC on
// macOS, Unix sockets on Linux, named pipes on Windows) come next.

#if ARCH_6502 || ARCH_m68k
#error "IPC: no threads on this target"
#endif

#import "Foundation.xc"
#import "Coder.xc"
#import "Mutex.xc"
#import "Sem.xc"
#import "Thread.xc"
#import "OperationQueue.xc"
#import "RunLoop.xc"

// ── Errors ──────────────────────────────────────────────────────────────────

class IPCError <Error, SecureCodable>
    {
    i32 _code;
    String* _message;

    static i32 interrupted(void)          { return (i32)1; }
    static i32 invalidated(void)          { return (i32)2; }
    static i32 notInstalled(void)         { return (i32)3; }
    static i32 authenticationFailed(void) { return (i32)4; }
    static i32 versionMismatch(void)      { return (i32)5; }
    static i32 unsupportedMethod(void)    { return (i32)6; }
    static i32 signatureMismatch(void)    { return (i32)7; }
    static i32 decodeFailed(void)         { return (i32)8; }
    static i32 tooLarge(void)             { return (i32)9; }
    static i32 timedOut(void)             { return (i32)10; }
    static i32 cancelled(void)            { return (i32)11; }
    static i32 noReply(void)              { return (i32)12; }
    static i32 remote(void)               { return (i32)13; }

    static IPCError* with(i32 code, String* message)
        {
        IPCError* e = new IPCError();
        e._code = code;
        e._message = message;
        return e;
        }

    static IPCError* withC(i32 code, string message)
        {
        return IPCError.with(code, String.withCString(message));
        }

    // Any error as one that can cross: an IPCError as it is, any other as
    // `remote` with its message.
    static IPCError* from(Error* e)
        {
        if (e == (Error*)0)
            return (IPCError*)0;
        IPCError* ie = (IPCError* ?)(Object*)e;
        if (ie != (IPCError*)0)
            return ie;
        return IPCError.with(IPCError.remote(), e.message());
        }

    i32 code(void)
        {
        return _code;
        }

    String* message(void)
        {
        return _message;
        }

    void encodeWithCoder(Coder* c)
        {
        c.encodeI32(_code, "code");
        c.encodeObject(_message, "message");
        }

    void initWithCoder(Coder* c)
        {
        _code = c.decodeI32("code");
        _message = (String* ?)c.decodeObjectOfClass("message", "String");
        if (_message == (String*)0)
            _message = String.withCString("");
        }
    }

// ── What each side requires of the other ────────────────────────────────────
//
// A requirement is checked by the platform transport before any message is
// read (ipc.md §5). In process, both sides are this program, so every
// requirement the program itself meets is met; the in-process transport
// checks none.
class IPCRequirement
    {
    String* _kind;
    String* _value;
    IPCRequirement* _a;
    IPCRequirement* _b;

    static IPCRequirement* make(string kind, String* value)
        {
        IPCRequirement* r = new IPCRequirement();
        r._kind = String.withCString(kind);
        r._value = value;
        return r;
        }

    static IPCRequirement* none(void)                    { return IPCRequirement.make("none", (String*)0); }
    static IPCRequirement* sameUser(void)                { return IPCRequirement.make("sameUser", (String*)0); }
    static IPCRequirement* team(String* id)              { return IPCRequirement.make("team", id); }
    static IPCRequirement* signingIdentity(String* id)   { return IPCRequirement.make("signingIdentity", id); }
    static IPCRequirement* entitlement(String* name)     { return IPCRequirement.make("entitlement", name); }
    static IPCRequirement* authenticode(String* subject) { return IPCRequirement.make("authenticode", subject); }
    static IPCRequirement* signingCertificate(String* h) { return IPCRequirement.make("signingCertificate", h); }
    static IPCRequirement* installedAt(String* path)     { return IPCRequirement.make("installedAt", path); }
    static IPCRequirement* executableHash(String* h)     { return IPCRequirement.make("executableHash", h); }
    static IPCRequirement* publisher(String* keyId)      { return IPCRequirement.make("publisher", keyId); }
    static IPCRequirement* sameOrigin(void)              { return IPCRequirement.make("sameOrigin", (String*)0); }

    IPCRequirement* and(IPCRequirement* other)
        {
        IPCRequirement* r = IPCRequirement.make("and", (String*)0);
        r._a = self;
        r._b = other;
        return r;
        }

    IPCRequirement* or(IPCRequirement* other)
        {
        IPCRequirement* r = IPCRequirement.make("or", (String*)0);
        r._a = self;
        r._b = other;
        return r;
        }

    String* kind(void)  { return _kind; }
    String* value(void) { return _value; }
    }

// ── The protocol, as the compiler describes it ──────────────────────────────

class IPCProxy;
class IPCConnection;
class IPCReplier;

typedef IPCProxy* IPCMakeProxy_t(IPCConnection* c);
typedef void IPCDispatch_t(Object* impl, u32 method, Data* payload, IPCReplier* r);

class IPCInterface
    {
    String* name;
    u32 major;
    u32 minor;
    Array* methods;     // String: each method's name, by index
    Array* hashes;      // String: each method's signature hash, by index
    IPCMakeProxy_t^ makeProxy;
    IPCDispatch_t^ dispatch;

    static IPCInterface* make(string name, u32 major, u32 minor)
        {
        IPCInterface* i = new IPCInterface();
        i.name = String.withCString(name);
        i.major = major;
        i.minor = minor;
        i.methods = new Array();
        i.hashes = new Array();
        return i;
        }

    void method(string name, string hash)
        {
        methods.add((Object*)String.withCString(name));
        hashes.add((Object*)String.withCString(hash));
        }

    // The generated code passes each class an :ipc method names through
    // here, so a class that does not adopt SecureCodable is refused where
    // the program is compiled.
    static void secure(SecureCodable* x)
        {
        }
    }

// ── A call in flight ────────────────────────────────────────────────────────

class IPCPending
    {
    u32 method;
    block done void(Data* payload, Error* e);
    bool hasDone;
    bool finished;
    Data* result;
    Error* error;
    Sem* wake;          // a blocking call waits here
    i64 deadline;       // the timer's clock, ms; 0 for none
    }

IPCTimer* _ipc_timer;       // made by the first connect
Map* _ipc_services;         // name -> IPCService, in this process

// The one thread that ends blocking waits at their deadlines. It sleeps on
// a semaphore while no wait has a deadline, and in short steps while one does.
class IPCTimer
    {
    Mutex* _lock;
    Array* _waits;      // IPCPending
    Sem* _idle;
    i64 _now;           // ms since the thread started, in its steps

    static IPCTimer* shared(void)
        {
        if (_ipc_timer == (IPCTimer*)0)
            {
            IPCTimer* t = new IPCTimer();
            t._lock = new Mutex();
            t._waits = new Array();
            t._idle = Sem.withCount((i32)0);
            t._now = (i64)0;
            _ipc_timer = t;
            Thread* th = Thread.spawn(&t.run);
            th.detach();
            }
        return _ipc_timer;
        }

    i64 now(void)
        {
        _lock.lock();
        i64 n = _now;
        _lock.unlock();
        return n;
        }

    void add(IPCPending* p, u32 ms)
        {
        _lock.lock();
        p.deadline = _now + (i64)ms;
        _waits.add((Object*)p);
        bool first = _waits.count() == (u32)1;
        _lock.unlock();
        if (first)
            _idle.post();
        }

    void remove(IPCPending* p)
        {
        _lock.lock();
        for (u32 i = (u32)0; i < _waits.count(); i++)
            if (_waits.get(i) == (Object*)p)
                {
                _waits.removeAt(i);
                break;
                }
        _lock.unlock();
        }

    void run(void)
        {
        while (true)
            {
            _lock.lock();
            bool empty = _waits.count() == (u32)0;
            _lock.unlock();
            if (empty)
                _idle.wait();
            Thread.sleepMs((u32)5);
            _lock.lock();
            _now = _now + (i64)5;
            u32 i = (u32)0;
            while (i < _waits.count())
                {
                IPCPending* p = (IPCPending*)_waits.get(i);
                if (p.deadline <= _now)
                    {
                    _waits.removeAt(i);
                    p.wake.post();
                    continue;
                    }
                i++;
                }
            _lock.unlock();
            }
        }
    }

// ── The implementation's side of one call ───────────────────────────────────

class IPCReplier
    {
    IPCConnection* _conn;
    IPCPending* _call;
    bool _sent;

    // The implementation answered; `record` is the generated reply record.
    void send(Object* record)
        {
        if (_sent)
            return;
        _sent = true;
        _conn._replied(_call, Coder.archive(record, (u8)0), (Error*)0);
        }

    // The call failed before the implementation could answer.
    void fail(IPCError* e)
        {
        if (_sent)
            return;
        _sent = true;
        _conn._replied(_call, (Data*)0, (Error*)e);
        }

    // An implementation that dropped its reply block without calling it.
    void dealloc(void)
        {
        if (!_sent && _call != (IPCPending*)0 && _call.hasDone)
            {
            _sent = true;
            _conn._replied(_call, (Data*)0, (Error*)IPCError.withC(IPCError.noReply(),
                           "IPC: the worker dropped the reply without answering"));
            }
        }
    }

// ── A connection ────────────────────────────────────────────────────────────

class IPCService
    {
    String* name;
    IPCInterface* iface;
    Object* impl;
    OperationQueue* queue;  // the worker's calls run here, one at a time
    }

class IPCConnection
    {
    IPCInterface* _iface;
    IPCService* _svc;
    Mutex* _lock;
    bool _invalid;
    IPCError* _why;     // why it is invalid
    u32 _peerMinor;
    Array* _peerHashes;
    block _onInvalidated void(void);
    bool _hasOnInvalidated;
    u32 _defaultTimeout;

    u32 peerMajor(void) { return _svc.iface.major; }
    u32 peerMinor(void) { return _peerMinor; }

    void setDefaultTimeout(u32 ms)
        {
        _defaultTimeout = ms;
        }

    void onInvalidated(block f void(void))
        {
        _onInvalidated = f;
        _hasOnInvalidated = true;
        }

    // The connection is finished: later calls fail at once.
    void invalidate(void)
        {
        _lock.lock();
        bool was = _invalid;
        _invalid = true;
        _lock.unlock();
        if (!was && _hasOnInvalidated)
            RunLoop.main().post(_onInvalidated);
        }

    // Whether method `m` can be called on this worker: an error if not.
    IPCError* _check(u32 m)
        {
        if (_invalid)
            return _why != (IPCError*)0 ? _why
                 : IPCError.withC(IPCError.invalidated(), "IPC: the connection is invalidated");
        if (m >= _peerHashes.count())
            {
            String* s = String.withCString("IPC: the worker's ");
            s.append(_iface.name);
            s.appendFormat(" is %lu.%lu and has no '", _svc.iface.major, _peerMinor);
            s.append((String*)_iface.methods.get(m));
            s.appendCString("'");
            return IPCError.with(IPCError.unsupportedMethod(), s);
            }
        if (!((String*)_peerHashes.get(m)).equals((String*)_iface.hashes.get(m)))
            {
            String* s = String.withCString("IPC: '");
            s.append((String*)_iface.methods.get(m));
            s.appendCString("' has a different signature in the worker");
            return IPCError.with(IPCError.signatureMismatch(), s);
            }
        return (IPCError*)0;
        }

    // Send a call. The reply, or the error, reaches p (its block on the main
    // run loop; a blocking waiter directly).
    void _send(IPCPending* p, Object* args)
        {
        IPCError* bad = _check(p.method);
        if (bad != (IPCError*)0)
            {
            _replied(p, (Data*)0, (Error*)bad);
            return;
            }
        Data* payload = Coder.archive(args, (u8)0);
        IPCReplier* r = new IPCReplier();
        r._conn = self;
        r._call = p;
        IPCService* svc = _svc;
        u32 m = p.method;
        svc.queue.addBlock(block void(void) {
            IPCDispatch_t^ d = svc.iface.dispatch;
            if (d)
                d(svc.impl, m, payload, r);
        });
        }

    void _replied(IPCPending* p, Data* payload, Error* e)
        {
        _lock.lock();
        if (p.finished)
            {
            _lock.unlock();
            return;
            }
        p.finished = true;
        p.result = payload;
        p.error = e;
        Sem* w = p.wake;
        _lock.unlock();
        if (w != (Sem*)0)
            {
            w.post();
            return;
            }
        if (p.hasDone)
            {
            block f void(Data* payload, Error* e) = p.done;
            Data* res = p.result;
            Error* err = p.error;
            RunLoop.main().post(block void(void) { f(res, err); });
            }
        }
    }

// ── The proxy's base ────────────────────────────────────────────────────────

class IPCProxy
    {
    IPCConnection* _conn;

    IPCConnection* connection(void)
        {
        return _conn;
        }

    u32 peerVersionMajor(void) { return _conn.peerMajor(); }
    u32 peerVersionMinor(void) { return _conn.peerMinor(); }

    // An asynchronous call (generated proxies call this).
    void _call(u32 method, Object* args, block done void(Data* payload, Error* e))
        {
        IPCPending* p = new IPCPending();
        p.method = method;
        p.done = done;
        p.hasDone = true;
        _conn._send(p, args);
        }

    // A call with no reply block: nothing comes back, not even an error.
    void _post(u32 method, Object* args)
        {
        IPCPending* p = new IPCPending();
        p.method = method;
        p.hasDone = false;
        _conn._send(p, args);
        }

    // A blocking call: the reply's payload, or 0 with `p.error` set. Never
    // longer than `timeoutMs` (0: the connection's default).
    IPCPending* _wait(u32 method, Object* args, u32 timeoutMs)
        {
        IPCPending* p = new IPCPending();
        p.method = method;
        p.hasDone = true;           // a dropped reply still reports noReply
        p.wake = Sem.withCount((i32)0);
        u32 ms = timeoutMs != (u32)0 ? timeoutMs : _conn._defaultTimeout;
        IPCTimer* t = IPCTimer.shared();
        t.add(p, ms);
        _conn._send(p, args);
        p.wake.wait();
        t.remove(p);
        _conn._lock.lock();
        if (!p.finished)
            {
            p.finished = true;
            p.error = (Error*)IPCError.withC(IPCError.timedOut(), "IPC: the call timed out");
            }
        _conn._lock.unlock();
        return p;
        }

    // A call's argument record, decoded strictly (the worker's side); 0, with
    // the call failed, when it does not decode.
    static Object* _args(Data* payload, string recordClass, IPCReplier* r)
        {
        IPCPending* q = new IPCPending();
        Object* o = IPCProxy._decode(payload, recordClass, q);
        if (o == (Object*)0)
            r.fail(IPCError.from(q.error));
        return o;
        }

    // A reply's record, decoded strictly; 0 with an error for the reply block.
    static Object* _decode(Data* payload, string recordClass, IPCPending* p)
        {
        if (payload == (Data*)0)
            return (Object*)0;
        Set* allowed = new Set();
        allowed.add((Hashable*)String.withCString(recordClass));
        try
            {
            return Coder.unarchiveStrict(payload, allowed, (CoderLimits*)0);
            }
        catch (CoderError e)
            {
            p.error = (Error*)IPCError.with(IPCError.decodeFailed(), e.message());
            }
        return (Object*)0;
        }
    }

// ── Serving and connecting ──────────────────────────────────────────────────

class IPC
    {
    static Map* _registry(void)
        {
        if (_ipc_services == (Map*)0)
            _ipc_services = new Map();
        return _ipc_services;
        }

    // Serve `impl`, which implements the protocol `iface` describes, under
    // `name`. `clients` is what a client must be (nil: the default, ipc.md §5.1).
    static void serve(String* name, IPCInterface* iface, Object* impl, IPCRequirement* clients)
        {
        IPCService* s = new IPCService();
        s.name = name;
        s.iface = iface;
        s.impl = impl;
        s.queue = OperationQueue.serial();
        IPC._registry().set((Hashable*)name, (Object*)s);
        }

    // A proxy for the worker serving `name`: cast it to the protocol. It is
    // never null: a connection that cannot be made is invalidated, and every
    // call on it fails with the reason.
    static Object* connect(String* name, IPCInterface* iface, IPCRequirement* worker)
        {
        IPCTimer.shared();          // here, on the connecting thread, not raced later
        IPCConnection* c = new IPCConnection();
        c._iface = iface;
        c._lock = new Mutex();
        c._defaultTimeout = (u32)30000;
        c._peerHashes = new Array();
        IPCService* s = (IPCService* ?)IPC._registry().get((Hashable*)name);
        if (s == (IPCService*)0)
            {
            c._invalid = true;
            String* m = String.withCString("IPC: nothing serves '");
            m.append(name);
            m.appendCString("'");
            c._why = IPCError.with(IPCError.notInstalled(), m);
            s = new IPCService();
            s.iface = iface;
            }
        else if (!s.iface.name.equals(iface.name) || s.iface.major != iface.major)
            {
            c._invalid = true;
            String* m = String.withCString("IPC: the worker has ");
            m.append(s.iface.name);
            m.appendFormat(" %lu.%lu; this program uses ", s.iface.major, s.iface.minor);
            m.append(iface.name);
            m.appendFormat(" %lu.x", iface.major);
            c._why = IPCError.with(IPCError.versionMismatch(), m);
            }
        else
            {
            c._peerMinor = s.iface.minor;
            c._peerHashes = s.iface.hashes;
            }
        c._svc = s;
        IPCMakeProxy_t^ mk = iface.makeProxy;
        if (!mk)
            return (Object*)0;
        return (Object*)mk(c);
        }

    // The connection behind a proxy, for its events and settings.
    static IPCConnection* connection(Object* proxy)
        {
        IPCProxy* p = (IPCProxy* ?)proxy;
        return p == (IPCProxy*)0 ? (IPCConnection*)0 : p._conn;
        }
    }
