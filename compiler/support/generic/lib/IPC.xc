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
// A worker served in this process is reached in the process, through the
// whole encode, decode and dispatch path. Otherwise `connect` goes to the
// platform: on macOS the worker is a launchd Mach service reached over XPC
// (IPCXPC.xc), which a program installs with IPC.install; on Linux a Unix
// socket (IPCUnix.xc); on wasm32 the web's postMessage (IPCWeb.xc), to a
// Web Worker or a cross-origin iframe, brokered by the page or the Node rig.
//
// Either way the worker's calls run on a serial queue of their own, and
// replies to asynchronous calls are delivered on the main run loop. Between
// processes each message is the record of §4.3 (a header, then the Coder
// archive), and a connection starts with the hello: each side's protocol
// name, version and method signatures.

#if ARCH_6502 || ARCH_m68k
#error "IPC: no threads on this target"
#endif

#import "Foundation.xc"
#import "Coder.xc"
#import "Mutex.xc"
#import "Sem.xc"
#import "Thread.xc"
#import "ThreadLocal.xc"
#import "OperationQueue.xc"
#import "RunLoop.xc"
#import "SharedBuffer.xc"

// The platforms with a transport between processes: XPC on macOS
// (IPCXPC.xc), a Unix-domain socket on Linux (IPCUnix.xc) and in an iOS app
// extension (IPCIos.xc), a named pipe on Windows (IPCWin.xc), Binder on
// Android (IPCAndroid.xc), postMessage on wasm32 (IPCWeb.xc).
#if OS_macos
#elif OS_windows
#define _IPC_WIN 1
#elif OS_android
#define _IPC_ANDROID 1
#elif OS_ios
#define _IPC_IOS 1
#elif ARCH_wasm32
#define _IPC_WEB 1
#elif ARCH_x86_64 || OS_linux
#define _IPC_UNIX 1
#endif
#if OS_macos || _IPC_UNIX || _IPC_IOS || _IPC_WEB || _IPC_WIN
#import "Process.xc"
#import "MonotonicClock.xc"
#endif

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
    // Windows: a process of a user logged on at this machine (the
    // Interactive group), or one running as an administrator (the
    // Administrators group, enabled: an elevated process).
    static IPCRequirement* interactiveUsers(void)        { return IPCRequirement.make("interactiveUsers", (String*)0); }
    static IPCRequirement* administrators(void)          { return IPCRequirement.make("administrators", (String*)0); }
    static IPCRequirement* publisher(String* keyId)      { return IPCRequirement.make("publisher", keyId); }
    static IPCRequirement* sameOrigin(void)              { return IPCRequirement.make("sameOrigin", (String*)0); }
    // macOS: exactly the code whose code directory hash is `hex` (40 hex
    // digits, as `codesign -dvvv` prints after CDHash=).
    static IPCRequirement* cdhash(String* hex)           { return IPCRequirement.make("cdhash", hex); }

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

// ── The hello: what each side serves or expects (ipc.md §6) ────────────────

class IPCHello <SecureCodable>
    {
    String* name;
    u32 major;
    u32 minor;
    String* hashes;     // each method's signature hash, by index, comma-separated
    u32 caps;           // what the worker can do beyond the base protocol (0 when none)

    // The worker takes SharedBuffer regions as handles in the sender's
    // process, duplicated from it (Windows: a system worker, whose clients
    // grant it PROCESS_DUP_HANDLE on their own processes).
    static u32 capRawBuffers(void) { return (u32)1; }

    static IPCHello* of(IPCInterface* i)
        {
        IPCHello* h = new IPCHello();
        h.name = i.name;
        h.major = i.major;
        h.minor = i.minor;
        h.hashes = new String();
        for (u32 k = (u32)0; k < i.hashes.count(); k++)
            {
            if (k > (u32)0)
                h.hashes.appendByte((u8)',');
            h.hashes.append((String*)i.hashes.get(k));
            }
        return h;
        }

    Array* hashList(void)
        {
        Array* a = new Array();
        u32 n = hashes.byteLength();
        u32 from = (u32)0;
        for (u32 k = (u32)0; k <= n; k++)
            if (k == n || hashes.byteAt(k) == (u8)',')
                {
                if (k > from)
                    a.add((Object*)hashes.substringBytes(from, k - from));
                from = k + (u32)1;
                }
        return a;
        }

    void encodeWithCoder(Coder* c)
        {
        c.encodeObject(name, "name");
        c.encodeU32(major, "major");
        c.encodeU32(minor, "minor");
        c.encodeObject(hashes, "hashes");
        if (caps != (u32)0)
            c.encodeU32(caps, "caps");
        }

    void initWithCoder(Coder* c)
        {
        name = (String* ?)c.decodeObjectOfClass("name", "String");
        major = c.decodeU32("major");
        minor = c.decodeU32("minor");
        hashes = (String* ?)c.decodeObjectOfClass("hashes", "String");
        caps = c.containsKey("caps") ? c.decodeU32("caps") : (u32)0;
        if (name == (String*)0)
            name = String.withCString("");
        if (hashes == (String*)0)
            hashes = String.withCString("");
        }
    }

// ── The message between processes (ipc.md §4.3) ─────────────────────────────
//
//     u32 magic 'xIPC'   u16 wire version (1)   u16 kind
//     u64 call id        u32 method index       u32 payload bytes
//     u32 descriptor count                       (then the payload)
//
// Little-endian, written byte by byte.

class IPCMessage
    {
    u16 kind;
    u64 callId;
    u32 method;
    Data* payload;
    u32 descriptors;    // the regions beside the message (SharedBuffer)

    static u32 maxDescriptors(void) { return (u32)64; }

    static u16 hello(void)    { return (u16)1; }
    static u16 helloAck(void) { return (u16)2; }
    static u16 call(void)     { return (u16)3; }
    static u16 reply(void)    { return (u16)4; }
    static u16 error(void)    { return (u16)5; }
    static u16 cancel(void)   { return (u16)6; }
    static u16 goodbye(void)  { return (u16)7; }

    static u32 headerBytes(void) { return (u32)28; }

    static IPCMessage* make(u16 kind, u64 callId, u32 method, Data* payload)
        {
        IPCMessage* m = new IPCMessage();
        m.kind = kind;
        m.callId = callId;
        m.method = method;
        m.payload = payload;
        return m;
        }

    static void _put(u8* b, u32 at, u64 v, u32 n)
        {
        for (u32 i = (u32)0; i < n; i++)
            b[at + i] = (u8)((v >> ((u64)8 * (u64)i)) & (u64)$FF);
        }

    static u64 _get(u8* b, u32 at, u32 n)
        {
        u64 v = (u64)0;
        for (u32 i = (u32)0; i < n; i++)
            v = v | ((u64)b[at + i] << ((u64)8 * (u64)i));
        return v;
        }

    // Whether these bytes hold a secret record (#1605): the head of the
    // record Coder.encodeSecret writes, in the archive's own syntax. Text
    // inside a string has its quotes escaped (\"), so an argument that
    // merely holds these characters does not match. Searched in place, so
    // no copy is made to look.
    static bool _hasPat(u8* b, u32 n, u8* pat, u32 m)
        {
        for (u32 i = (u32)0; i + m <= n; i++)
            {
            u32 k = (u32)0;
            while (k < m && b[i + k] == pat[k])
                k = k + (u32)1;
            if (k == m)
                return true;
            }
        return false;
        }

    // Whether a record in these bytes is a secret: a Data written with
    // encodeSecret, or a SharedBuffer written with encodeSecretBuffer.
    static bool holdsSecret(u8* b, u32 n)
        {
#if !ARCH_6502
        if (b == (u8*)0)
            return false;
        if (IPCMessage._hasPat(b, n, (u8*)"{\"$class\":\"Data\",\"$secret\":true,\"$base64\":\"", (u32)43))
            return true;
        if (IPCMessage._hasPat(b, n, (u8*)"{\"$class\":\"SharedBuffer\",\"$secret\":true,", (u32)40))
            return true;
#endif
        return false;
        }

    // The message as bytes for a transport. A secret payload's frame is
    // secret storage before the payload is copied in (#1605), so the bytes
    // never sit in plain memory here.
    Data* encode(void)
        {
        u32 n = payload == (Data*)0 ? (u32)0 : payload.length();
        Data* d = Data.withLength(IPCMessage.headerBytes() + n);
#if !ARCH_6502
        if (payload != (Data*)0 && Data._isSecret(payload))
            Data._secretMark(d);
#endif
        u8* b = d.bytes();
        b[0] = (u8)'x'; b[1] = (u8)'I'; b[2] = (u8)'P'; b[3] = (u8)'C';
        IPCMessage._put(b, (u32)4, (u64)1, (u32)2);
        IPCMessage._put(b, (u32)6, (u64)kind, (u32)2);
        IPCMessage._put(b, (u32)8, callId, (u32)8);
        IPCMessage._put(b, (u32)16, (u64)method, (u32)4);
        IPCMessage._put(b, (u32)20, (u64)n, (u32)4);
        IPCMessage._put(b, (u32)24, (u64)descriptors, (u32)4);
        u8* src = n == (u32)0 ? (u8*)0 : payload.bytes();
        for (u32 i = (u32)0; i < n; i++)
            b[IPCMessage.headerBytes() + i] = src[i];
        return d;
        }

    // One message, or 0 with the reason: anything malformed is refused whole,
    // and so is one whose descriptor count is not the `arrived` regions that
    // came with it.
    static IPCMessage* decode(u8* b, u64 len, u32 arrived, IPCError** why)
        {
        if (b == (u8*)0 || len < (u64)IPCMessage.headerBytes()
            || b[0] != (u8)'x' || b[1] != (u8)'I' || b[2] != (u8)'P' || b[3] != (u8)'C')
            {
            *why = IPCError.withC(IPCError.decodeFailed(), "IPC: not an IPC message");
            return (IPCMessage*)0;
            }
        if (IPCMessage._get(b, (u32)4, (u32)2) != (u64)1)
            {
            *why = IPCError.withC(IPCError.versionMismatch(), "IPC: the peer speaks another wire version");
            return (IPCMessage*)0;
            }
        u64 n = IPCMessage._get(b, (u32)20, (u32)4);
        if (n != len - (u64)IPCMessage.headerBytes() || IPCMessage._get(b, (u32)24, (u32)4) != (u64)arrived
            || arrived > IPCMessage.maxDescriptors())
            {
            *why = IPCError.withC(IPCError.decodeFailed(), "IPC: a message whose length or descriptors do not match");
            return (IPCMessage*)0;
            }
        IPCMessage* m = new IPCMessage();
        m.kind = (u16)IPCMessage._get(b, (u32)6, (u32)2);
        m.callId = IPCMessage._get(b, (u32)8, (u32)8);
        m.method = (u32)IPCMessage._get(b, (u32)16, (u32)4);
        // A payload holding a secret goes straight into secret storage
        // (#1605); what it arrived in is the transport's to wipe.
        if (IPCMessage.holdsSecret(b + IPCMessage.headerBytes(), (u32)n))
            m.payload = Data._secretWithBytes(b + IPCMessage.headerBytes(), (u32)n);
        else
            m.payload = Data.withBytes(b + IPCMessage.headerBytes(), (u32)n);
        m.descriptors = arrived;
        return m;
        }
    }

// An archived IPCError, decoded strictly; a decode failure as itself.
IPCError* _ipc_errorFrom(Data* d)
    {
    Set* allowed = new Set();
    allowed.add((Hashable*)String.withCString("IPCError"));
    try
        {
        IPCError* e = (IPCError* ?)Coder.unarchiveStrict(d, allowed, (CoderLimits*)0);
        if (e != (IPCError*)0)
            return e;
        }
    catch (CoderError ce)
        {
        return IPCError.with(IPCError.decodeFailed(), ce.message());
        }
    return IPCError.withC(IPCError.decodeFailed(), "IPC: an error record that is not one");
    }

// A call's or a reply's archive, with the SharedBuffers its records name
// (by index into `buffers`), which travel beside it.
class IPCPayload : Data
    {
    Array* buffers;
    CoderLimits* limits;    // the receiver's, for the strict decode

    // `record` archived; each SharedBuffer in it is collected, in order.
    static Data* pack(Object* record)
        {
        IPCOutbox* box = new IPCOutbox();
        // By a coder that may carry secrets (#1605): a `secret:` argument or
        // reply parameter goes in, and a payload holding one is secret
        // storage, wiped when the last holder (the transport, or the
        // receiver in this process) lets it go. Without one, a plain archive.
        Data* d = Coder.archiveSecretIn(record, (Object*)box);
        if (box.buffers.count() == (u32)0)
            return d;
        return (Data*)IPCPayload.with(d, box.buffers);
        }

    // `d`'s bytes, taken without a copy, with `bs` beside them.
    static IPCPayload* with(Data* d, Array* bs)
        {
        IPCPayload* p = new IPCPayload();
        p._bytes = d._bytes;
        p._length = d._length;
        p._capacity = d._capacity;
        d._bytes = (u8*)0;
        d._length = (u32)0;
        d._capacity = (u32)0;
        p.buffers = bs;
        return p;
        }

    // `d` as received under `lim`: a payload that carries the limits its
    // decode must keep to (a plain Data's bytes are taken, not copied).
    static Data* limited(Data* d, CoderLimits* lim)
        {
        if (d == (Data*)0)
            return d;
        IPCPayload* p = (IPCPayload* ?)(Object*)d;
        if (p == (IPCPayload*)0)
            p = IPCPayload.with(d, (Array*)0);
        p.limits = lim;
        IPCPayload.secureIfSecret((Data*)p);
        return (Data*)p;
        }

    // A payload as it arrives (#1605): one that holds a secret record and is
    // not yet in secret storage (a transport's own copy) is moved there
    // before it waits in a queue for its decode, its plain bytes wiped; it is
    // wiped again when the decode lets it go.
    static void secureIfSecret(Data* d)
        {
#if !ARCH_6502
        if (d != (Data*)0 && !Data._isSecret(d) && IPCMessage.holdsSecret(d.bytes(), d.length()))
            Data._secretMark(d);
#endif
        }

    // The limits `d` arrived under, or 0 for the defaults.
    static CoderLimits* limitsOf(Data* d)
        {
        IPCPayload* p = (IPCPayload* ?)(Object*)d;
        return p != (IPCPayload*)0 ? p.limits : (CoderLimits*)0;
        }

    // A payload larger than `lim` allows, as the error that refuses it.
    static IPCError* tooLarge(Data* d, CoderLimits* lim, string what)
        {
        if (d == (Data*)0 || lim == (CoderLimits*)0 || d.length() <= lim.maxBytes)
            return (IPCError*)0;
        return IPCError.with(IPCError.tooLarge(), String.withFormat("IPC: %s is %u bytes, more than the limit of %u",
                                                                    what, d.length(), lim.maxBytes));
        }

    // The buffers of `d`, a payload or not.
    static Array* of(Data* d)
        {
        IPCPayload* p = (IPCPayload* ?)(Object*)d;
        return p != (IPCPayload*)0 ? p.buffers : (Array*)0;
        }

    // `d` handed to a receiver in this process: its buffers move, read-only.
    static Data* moved(Data* d)
        {
        Array* bs = IPCPayload.of(d);
        if (bs == (Array*)0)
            return d;
        Array* out = new Array();
        for (u32 i = (u32)0; i < bs.count(); i++)
            out.add((Object*)((SharedBuffer*)bs.get(i))._moved());
        ((IPCPayload*)(Object*)d).buffers = out;
        return d;
        }
    }

// ── A call in flight ────────────────────────────────────────────────────────

class IPCPending
    {
    u32 method;
    // The call's payload holds a secret (#1605): a transport that keeps copies
    // of its own (a send buffer, a receive buffer) wipes them once the send
    // has returned or the payload is handed over. False unless set.
    bool secret;
    block done void(Data* payload, Error* e);
    bool hasDone;
    bool finished;
    Data* result;
    Error* error;
    Sem* wake;          // a blocking call waits here
    i64 deadline;       // the timer's clock, ms; 0 for none
    }

IPCTimer* _ipc_timer;       // made by the first connect
Map* _ipc_services;         // name -> IPCServed, in this process
ThreadLocal* _ipc_peer;     // the IPCClient whose call this thread runs

#if XTC_PLUGIN_PLAIN
// A plain plugin's timer thread belongs to its image: the close hook stops
// it with the last session, as it stops par's lanes (plugin-abi.md §3).
class IPCTimerCloseHook : Object
    {
    void stop(void)
        {
        IPCTimer.shutdownShared();
        }
    }
#endif

// The one thread that ends blocking waits at their deadlines. It sleeps on
// a semaphore while no wait has a deadline, and in short steps while one does.
class IPCTimer
    {
    Mutex* _lock;
    Array* _waits;      // IPCPending
    Sem* _idle;
    i64 _now;           // ms since the thread started, in its steps
    Thread* _thread;    // kept to join it when a plain plugin closes
    bool _quit;
#if XTC_PLUGIN_PLAIN
    static bool _hooked;
    static IPCTimerCloseHook* _hookKeep;
#endif

    static IPCTimer* shared(void)
        {
        if (_ipc_timer == (IPCTimer*)0)
            {
            IPCTimer* t = new IPCTimer();
            t._lock = new Mutex();
            t._waits = new Array();
            t._idle = Sem.withCount((i32)0);
            t._now = (i64)0;
            t._quit = false;
            _ipc_timer = t;
            t._thread = Thread.spawn(&t.run);
#if XTC_PLUGIN_PLAIN
            if (!_hooked)
                {
                _hooked = true;
                IPCTimerCloseHook* h = new IPCTimerCloseHook();
                _hookKeep = h;
                callback cb void(void) = &h.stop;
                _xtc_plugin_on_close(cb);
                }
#endif
            }
        return _ipc_timer;
        }

#if XTC_PLUGIN_PLAIN
    // The last session of a plain plugin closed: stop the timer and let the
    // next open make a new one.
    static void shutdownShared(void)
        {
        IPCTimer* t = _ipc_timer;
        if (t == (IPCTimer*)0)
            return;
        _ipc_timer = (IPCTimer*)0;
        t.stop();
        }

    void stop(void)
        {
        _lock.lock();
        _quit = true;
        _lock.unlock();
        _idle.post();
        if (_thread != (Thread*)0)
            {
            _thread.join();
            _thread = (Thread*)0;
            }
        }
#endif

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
            if (_quit)
                {
                _lock.unlock();
                return;
                }
            bool empty = _waits.count() == (u32)0;
            _lock.unlock();
            if (empty)
                {
                _idle.wait();
                _lock.lock();
                bool q = _quit;
                _lock.unlock();
                if (q)
                    return;
                }
            Thread.sleepMs((u32)5);
            _lock.lock();
            if (_quit)
                {
                _lock.unlock();
                return;
                }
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

// The transport gives each call a replier whose `_out` carries the answer
// back: to the waiting connection in process, as a reply message between
// processes. A call sent without a reply block has `_wantsReply` false, and
// nothing goes back for it.
class IPCReplier
    {
    block _out void(Data* payload, Error* e);
    bool _wantsReply;
    bool _sent;
    CoderLimits* _limits;   // the service's: a larger reply is not sent

    // The implementation answered; `record` is the generated reply record.
    void send(Object* record)
        {
        if (_sent)
            return;
        _sent = true;
        if (!_wantsReply)
            return;
        Data* d = IPCPayload.pack(record);
        IPCError* big = IPCPayload.tooLarge(d, _limits, "the reply");
        if (big != (IPCError*)0)
            _out((Data*)0, (Error*)big);
        else
            _out(d, (Error*)0);
        }

    // The call failed before the implementation could answer.
    void fail(IPCError* e)
        {
        if (_sent)
            return;
        _sent = true;
        if (_wantsReply)
            _out((Data*)0, (Error*)e);
        }

    // An implementation that dropped its reply block without calling it.
    void dealloc(void)
        {
        if (!_sent && _wantsReply)
            {
            _sent = true;
            _out((Data*)0, (Error*)IPCError.withC(IPCError.noReply(),
                 "IPC: the worker dropped the reply without answering"));
            }
        }
    }

// ── A connection ────────────────────────────────────────────────────────────

u64 _ipc_lastClient;

// A client connected to a worker (ipc.md §9): what onClientGone reports.
class IPCClient
    {
    u64 _id;
    i32 _pid;
    u32 _euid;
    String* _origin;    // on the web: the client's origin (IPCWeb.xc)
    String* _sid;       // Windows: the client's user, as a SID string
    bool _refused;      // it failed the worker's requirement: never a client

    // A number for this connection, unique in the worker while it runs.
    u64 id(void)  { return _id; }
    // The client's process; 0 for a client in this process, and on the web.
    i32 pid(void) { return _pid; }
    // The client's user ID (0 in this process, on the web and on Windows:
    // not asked).
    u32 euid(void) { return _euid; }
    // On the web, the origin the client's program was loaded from (the
    // page's, or the iframe's that hosts a worker); nil on other platforms
    // and for a client in this process.
    String* origin(void) { return _origin; }
    // On Windows, the client's user as a SID string ("S-1-5-21-…"); empty
    // elsewhere and in this process.
    String* sid(void) { return _sid != (String*)0 ? _sid : String.withCString(""); }

    static IPCClient* make(i32 pid, u32 euid)
        {
        IPCClient* c = new IPCClient();
        _ipc_lastClient = _ipc_lastClient + (u64)1;
        c._id = _ipc_lastClient;
        c._pid = pid;
        c._euid = euid;
        return c;
        }
    }

class IPCServed
    {
    String* name;
    IPCInterface* iface;
    Object* impl;
    OperationQueue* queue;  // the worker's calls run here, one at a time
    block onGone void(IPCClient* c);
    bool hasOnGone;
    CoderLimits* limits;    // what a call may bring, and a reply take

    // `c` went away: after every call of its already queued.
    void _gone(IPCClient* c)
        {
        if (!hasOnGone)
            return;
        block f void(IPCClient* c) = onGone;
        queue.addBlock(block void(void) { f(c); });
        }
    }

// How a connection's messages travel. `send` carries one message of `kind`
// (a call, or the hello) whose answer reaches `p` through c._replied.
class IPCTransport
    {
    void send(IPCConnection* c, IPCPending* p, u16 kind, Data* payload)
        {
        c._replied(p, (Data*)0, (Error*)IPCError.withC(IPCError.invalidated(), "IPC: no transport"));
        }

    void close(void)
        {
        }
    }

// A worker served in this process: the call is dispatched on the worker's
// queue and its replier answers the connection directly.
class IPCLocalTransport : IPCTransport
    {
    IPCServed* _svc;
    IPCClient* _client;
    bool _closed;

    void close(void)
        {
        if (_closed)
            return;
        _closed = true;
        _svc._gone(_client);
        }

    void send(IPCConnection* c, IPCPending* p, u16 kind, Data* payload)
        {
        IPCServed* svc = _svc;
        IPCReplier* r = new IPCReplier();
        r._wantsReply = p.hasDone;
        r._limits = svc.limits;
        r._out = block void(Data* d, Error* e) { c._replied(p, IPCPayload.moved(d), e); };
        u32 m = p.method;
        payload = IPCPayload.limited(IPCPayload.moved(payload), svc.limits);
        IPCClient* who = _client;
        svc.queue.addBlock(block void(void) {
            IPCDispatch_t^ d = svc.iface.dispatch;
            if (d)
                IPC._dispatch(d, svc.impl, m, payload, r, who);
        });
        }
    }

class IPCConnection
    {
    IPCInterface* _iface;
    IPCTransport* _transport;
    Mutex* _lock;
    bool _invalid;
    IPCError* _why;     // why it is invalid
    u32 _peerMajor;
    u32 _peerMinor;
    u32 _peerCaps;      // the worker's IPCHello.caps
    Array* _peerHashes;
    block _onInvalidated void(void);
    bool _hasOnInvalidated;
    block _onInterrupted void(void);
    bool _hasOnInterrupted;
    u32 _defaultTimeout;
    CoderLimits* _limits;

    u32 peerMajor(void) { return _peerMajor; }
    u32 peerMinor(void) { return _peerMinor; }

    void setDefaultTimeout(u32 ms)
        {
        _defaultTimeout = ms;
        }

    // What a reply may bring, and a call take: change its fields to set them.
    // A call larger than maxBytes fails with tooLarge before it is sent.
    CoderLimits* limits(void)
        {
        return _limits;
        }

    // The worker exited or crashed (ipc.md §9): run on the main run loop,
    // after the calls that were in flight have failed with `interrupted`.
    // The connection stays usable; the next call reaches a new worker.
    void onInterrupted(block f void(void))
        {
        _onInterrupted = f;
        _hasOnInterrupted = true;
        }

    void _interrupted(void)
        {
        if (_hasOnInterrupted && !_invalid)
            RunLoop.main().post(_onInterrupted);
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
        IPCTransport* t = _transport;
        _lock.unlock();
        if (!was && t != (IPCTransport*)0)
            t.close();
        if (!was && _hasOnInvalidated)
            RunLoop.main().post(_onInvalidated);
        }

    // Finished, with the reason every later call fails with.
    void _fail(IPCError* why)
        {
        _lock.lock();
        if (_why == (IPCError*)0)
            _why = why;
        _lock.unlock();
        invalidate();
        }

    // The worker's hello: its protocol, version and method signatures.
    void _accept(IPCHello* h)
        {
        if (!h.name.equals(_iface.name) || h.major != _iface.major)
            {
            String* m = String.withCString("IPC: the worker has ");
            m.append(h.name);
            m.appendFormat(" %lu.%lu; this program uses ", h.major, h.minor);
            m.append(_iface.name);
            m.appendFormat(" %lu.x", _iface.major);
            _fail(IPCError.with(IPCError.versionMismatch(), m));
            return;
            }
        _lock.lock();
        _peerMajor = h.major;
        _peerMinor = h.minor;
        _peerCaps = h.caps;
        _peerHashes = h.hashList();
        _lock.unlock();
        }

    // Send the hello and wait for the worker's, at most the default timeout.
    void _handshake(void)
        {
        IPCPending* p = new IPCPending();
        p.hasDone = true;
        p.wake = Sem.withCount((i32)0);
        IPCTimer* t = IPCTimer.shared();
        t.add(p, _defaultTimeout);
        _transport.send(self, p, IPCMessage.hello(), Coder.archive((Object*)IPCHello.of(_iface), (u8)0));
        p.wake.wait();
        t.remove(p);
        _lock.lock();
        if (!p.finished)
            {
            p.finished = true;
            p.error = (Error*)IPCError.withC(IPCError.timedOut(), "IPC: the worker did not answer the hello");
            }
        _lock.unlock();
        if (p.error != (Error*)0)
            {
            _fail(IPCError.from(p.error));
            return;
            }
        Set* allowed = new Set();
        allowed.add((Hashable*)String.withCString("IPCHello"));
        IPCHello* h = (IPCHello*)0;
        try
            {
            h = (IPCHello* ?)Coder.unarchiveStrict(p.result, allowed, (CoderLimits*)0);
            }
        catch (CoderError e)
            {
            _fail(IPCError.with(IPCError.decodeFailed(), e.message()));
            return;
            }
        if (h == (IPCHello*)0)
            {
            _fail(IPCError.withC(IPCError.decodeFailed(), "IPC: the worker's hello is not one"));
            return;
            }
        _accept(h);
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
            s.appendFormat(" is %lu.%lu and has no '", _peerMajor, _peerMinor);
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
        Data* d = IPCPayload.pack(args);
#if !ARCH_6502
        p.secret = Data._isSecret(d);
#endif
        IPCError* big = IPCPayload.tooLarge(d, _limits, "the call");
        if (big != (IPCError*)0)
            {
            _replied(p, (Data*)0, (Error*)big);
            return;
            }
        _transport.send(self, p, IPCMessage.call(), d);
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
        p.result = IPCPayload.limited(payload, _limits);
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
        CoderLimits* lim = IPCPayload.limitsOf(payload);
        IPCError* big = IPCPayload.tooLarge(payload, lim, recordClass[0] == (u8)'_' ? "the call" : "the reply");
        if (big != (IPCError*)0)
            {
            p.error = (Error*)big;
            return (Object*)0;
            }
        try
            {
            return Coder.unarchiveStrictIn(payload, allowed, lim,
                                           (Object*)IPCInbox.with(IPCPayload.of(payload)));
            }
        catch (CoderError e)
            {
            p.error = (Error*)IPCError.with(e.isOverLimit() ? IPCError.tooLarge() : IPCError.decodeFailed(), e.message());
            }
        return (Object*)0;
        }
    }

// ── Installing a worker ─────────────────────────────────────────────────────
//
//     IPCService* a = IPCService.make(String.withCString("org.example.vault"),
//                                     String.withCString("/Applications/Vault.app/Contents/MacOS/vaultd"));
//     IPC.install(a);          // throws an IPCError; replaces an earlier install
//     IPC.uninstall(a.name);
//
// The worker runs on demand: the platform starts it with the first message
// for its name, and it calls IPC.serve with that name. macOS 13 and later,
// in an app built with --app-service (or --app-daemon for the system
// scope): SMAppService registers the plist the app carries. Otherwise, per
// user: a launchd job (~/Library/LaunchAgents/<name>.plist, `launchctl
// bootstrap gui/<uid>`). Either way the worker's code directory hash is
// recorded, so a client that is not team-signed can require exactly that
// worker (ipc.md §5.1). On the web the page's broker fetches the worker
// script, records its SHA-256 (checked against a.integrity, the script's
// SRI value, when one is set) in the origin's storage, and starts it with
// the first connect; it checks the fetched script against the record at
// every start.

// Whose a service is: this user's (the default), or the whole machine's,
// which needs the administrator's approval.
class IPCScope
    {
    bool _system;

    static IPCScope* user(void)   { return new IPCScope(); }
    static IPCScope* system(void) { IPCScope* s = new IPCScope(); s._system = true; return s; }
    bool isSystem(void)           { return _system; }
    }

class IPCService
    {
    String* name;
    String* executable;     // an absolute path; in an app with the service's plist, the plist says;
                            // on the web, the worker script's URL: a path on this origin or an absolute URL
    Array* arguments;       // String, after the executable's own name (not on the web)
    bool restartOnCrash;
    String* integrity;      // optional: on the web, the worker script's SRI value (sha256-<base64>),
                            // set at build time; the browser checks the script against it at install
                            // and at every start, instead of only the hash recorded at install
    IPCScope* _scope;
    bool _localSystem;      // Windows: a system service run as LocalSystem, not its own account
    IPCRequirement* _clients;

    static IPCService* make(String* name, String* executable)
        {
        IPCService* a = new IPCService();
        a.name = name;
        a.executable = executable;
        a.arguments = new Array();
        a._scope = IPCScope.user();
        return a;
        }

    // This service with scope `s`; for chaining.
    IPCService* scope(IPCScope* s)
        {
        _scope = s != (IPCScope*)0 ? s : IPCScope.user();
        return self;
        }

    // This service with the worker script's SRI integrity value `sri`; for chaining.
    IPCService* withIntegrity(String* sri)
        {
        integrity = sri;
        return self;
        }

    bool isSystem(void) { return _scope.isSystem(); }

    // On Windows, a system service (scope(IPCScope.system())) runs as its own
    // virtual account, NT SERVICE\xc-ipc.<name>, with no rights it is not
    // given. This makes it run as LocalSystem instead, for a worker that
    // needs the machine's full rights; for chaining. Ignored elsewhere.
    IPCService* runAsLocalSystem(void)
        {
        _localSystem = true;
        return self;
        }

    bool isLocalSystem(void) { return _localSystem; }

    // The clients a system worker accepts, recorded at install and required
    // as well as the worker's own requirement; for chaining. On Windows a
    // system worker is not installed without one.
    IPCService* clients(IPCRequirement* r)
        {
        _clients = r;
        return self;
        }

    IPCRequirement* clientRequirement(void) { return _clients; }
    }

// What IPC.status(name) says about a worker.
class IPCStatus
    {
    static i32 notInstalled(void)  { return (i32)0; }  // nothing installed, and nothing in this process serves it
    static i32 installed(void)     { return (i32)1; }  // installed; it starts with the first connect
    static i32 running(void)       { return (i32)2; }  // its process is running (or this process serves it)
    static i32 needsApproval(void) { return (i32)3; }  // installed, but the user has turned it off
    static i32 workerChanged(void) { return (i32)4; }  // installed, but its executable is not the one installed (Windows)

    static String* name(i32 status)
        {
        if (status == IPCStatus.installed())     return String.withCString("installed");
        if (status == IPCStatus.running())       return String.withCString("running");
        if (status == IPCStatus.needsApproval()) return String.withCString("needsApproval");
        if (status == IPCStatus.workerChanged()) return String.withCString("workerChanged");
        return String.withCString("notInstalled");
        }
    }

class IPCXPC;
class IPCWin;
class IPCUnix;
class IPCWin;
class IPCAndroid;
class IPCWeb;
class IPCIos;
class IPCIdle;

// ── Serving and connecting ──────────────────────────────────────────────────

#if OS_macos || _IPC_UNIX || _IPC_IOS || _IPC_WEB || _IPC_WIN
IPCIdle* _ipc_idle;

// When a worker the system started exits for IPC.exitWhenIdle: no client
// connected and nothing queued for `limit` ms, measured on the monotonic
// clock. Its thread wakes every 100 ms, which macOS may stretch to seconds
// for an idle background job; the clock, not the wake-ups, decides. The
// thread starts once both a limit is set and the worker serves. macOS, Linux
// and the web.
class IPCIdle
    {
    Mutex* _lock;
    u32 _limitMs;       // 0: never
    i64 _busyAt;        // ns: the last moment it had a client or work
    i32 _clients;
    i32 _pending;       // calls and events queued or running
    bool _serving;
    bool _started;

    static IPCIdle* shared(void)
        {
        if (_ipc_idle == (IPCIdle*)0)
            {
            IPCIdle* i = new IPCIdle();
            i._lock = new Mutex();
            i._busyAt = MonotonicClock.monotonicNanos();
            _ipc_idle = i;
            }
        return _ipc_idle;
        }

    void setLimit(u32 seconds)
        {
        _lock.lock();
        _limitMs = seconds * (u32)1000;
        _busyAt = MonotonicClock.monotonicNanos();
        _start();
        _lock.unlock();
        }

    void serving(void)
        {
        _lock.lock();
        _serving = true;
        _start();
        _lock.unlock();
        }

    void _start(void)
        {
        if (_started || !_serving || _limitMs == (u32)0)
            return;
        _started = true;
        Thread* th = Thread.spawn(&self.run);
        th.detach();
        }

    // Each under the lock, and each a moment of activity.
    void clientIn(void)  { _lock.lock(); _clients = _clients + (i32)1; _busyAt = MonotonicClock.monotonicNanos(); _lock.unlock(); }
    void clientOut(void) { _lock.lock(); _clients = _clients - (i32)1; _busyAt = MonotonicClock.monotonicNanos(); _lock.unlock(); }
    void enter(void)     { _lock.lock(); _pending = _pending + (i32)1; _busyAt = MonotonicClock.monotonicNanos(); _lock.unlock(); }
    void leave(void)     { _lock.lock(); _pending = _pending - (i32)1; _busyAt = MonotonicClock.monotonicNanos(); _lock.unlock(); }

    void run(void)
        {
        while (true)
            {
            Thread.sleepMs((u32)100);
            _lock.lock();
            i64 now = MonotonicClock.monotonicNanos();
            if (_limitMs == (u32)0 || _clients > (i32)0 || _pending > (i32)0)
                _busyAt = now;
            else if (now - _busyAt >= (i64)_limitMs * (i64)1000000)
                {
#if _IPC_WIN
                IPCWin.leaving();            // a service tells the system it stopped
#endif
                Process.exit((i32)0);        // under the lock: no client is let in meanwhile
                }
            _lock.unlock();
            }
        }
    }
#endif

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
        IPCServed* s = new IPCServed();
        s.name = name;
        s.iface = iface;
        s.impl = impl;
        s.queue = OperationQueue.serial();
        s.limits = new CoderLimits();
        if (_ipc_peer == (ThreadLocal*)0)
            _ipc_peer = new ThreadLocal();
        IPC._registry().set((Hashable*)name, (Object*)s);
#if OS_macos
        IPCXPC.serve(s, clients);
#elif _IPC_UNIX
        IPCUnix.serve(s, clients);
#elif _IPC_IOS
        IPCIos.serve(s, clients);
#elif _IPC_WEB
        IPCWeb.serve(s, clients);
#elif _IPC_WIN
        IPCWin.serve(s, clients);
#elif _IPC_ANDROID
        IPCAndroid.serve(s, clients);
#endif
        }

    // A worker the system started on demand exits once no client has been
    // connected, and no call or event has been left to run, for `seconds`;
    // its next client starts it again. 0 (the default) never exits. A
    // program that serves only in its own process never exits for this.
    static void exitWhenIdle(u32 seconds)
        {
#if OS_macos || _IPC_UNIX || _IPC_IOS || _IPC_WEB || _IPC_WIN
        IPCIdle.shared().setLimit(seconds);
#endif
        }

    // What a call to `name` may bring, and a reply take, in this worker:
    // change its fields to set them (after IPC.serve). A larger call fails
    // with tooLarge and the worker carries on; so does a larger reply.
    static CoderLimits* limits(String* name)
        {
        IPCServed* s = (IPCServed* ?)IPC._registry().get((Hashable*)name);
        return s == (IPCServed*)0 ? (CoderLimits*)0 : s.limits;
        }

    // Run `f` on the worker's queue when a client of `name` goes away (its
    // connection closed, its process exited), after any of its calls still
    // queued. Call it after IPC.serve.
    static void onClientGone(String* name, block f void(IPCClient* c))
        {
        IPCServed* s = (IPCServed* ?)IPC._registry().get((Hashable*)name);
        if (s == (IPCServed*)0)
            return;
        s.onGone = f;
        s.hasOnGone = true;
        }

    // A program served by the platform (a launchd service on macOS) answers
    // the hello with this.
    static Data* _helloRecord(IPCInterface* iface)
        {
        return IPC._helloRecordCaps(iface, (u32)0);
        }

    static Data* _helloRecordCaps(IPCInterface* iface, u32 caps)
        {
        IPCHello* h = IPCHello.of(iface);
        h.caps = caps;
        return Coder.archive((Object*)h, (u8)0);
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
        c._limits = new CoderLimits();
        c._peerMajor = iface.major;
        c._peerHashes = new Array();
        c._transport = new IPCTransport();
        IPCServed* s = (IPCServed* ?)IPC._registry().get((Hashable*)name);
        if (s != (IPCServed*)0)
            {
            IPCLocalTransport* t = new IPCLocalTransport();
            t._svc = s;
            t._client = IPCClient.make((i32)0, (u32)0);
            c._transport = (IPCTransport*)t;
            c._accept(IPCHello.of(s.iface));
            }
        else
            {
#if OS_macos
            IPCXPC.connect(c, name, worker);
#elif _IPC_UNIX
            IPCUnix.connect(c, name, worker);
#elif _IPC_IOS
            IPCIos.connect(c, name, worker);
#elif _IPC_WEB
            IPCWeb.connect(c, name, worker);
#elif _IPC_WIN
            IPCWin.connect(c, name, worker);
#elif _IPC_ANDROID
            IPCAndroid.connect(c, name, worker);
#else
            c._fail(IPC._nothingServes(name));
#endif
            }
        IPCMakeProxy_t^ mk = iface.makeProxy;
        if (!mk)
            return (Object*)0;
        return (Object*)mk(c);
        }

    // Install `a` for this user; an earlier install of the same name is
    // replaced. Throws an IPCError with the reason.
    static void install(IPCService* a) throws
        {
#if OS_macos
        IPCError* e = IPCXPC.install(a);
        if (e != (IPCError*)0)
            throw e;
#elif _IPC_UNIX
        IPCError* e = IPCUnix.install(a);
        if (e != (IPCError*)0)
            throw e;
#elif _IPC_IOS
        IPCError* e = IPCIos.install(a);
        if (e != (IPCError*)0)
            throw e;
#elif _IPC_ANDROID
        IPCAndroid.installError();
#elif _IPC_WEB
        IPCError* e = IPCWeb.install(a);
        if (e != (IPCError*)0)
            throw e;
#elif _IPC_WIN
        IPCError* e = IPCWin.install(a);
        if (e != (IPCError*)0)
            throw e;
#else
        throw IPCError.withC(IPCError.notInstalled(), "IPC.install: installing a worker is not implemented on this platform yet");
#endif
        }

    // Stop and remove what IPC.install wrote for `name`.
    static void uninstall(String* name) throws
        {
#if OS_macos
        IPCError* e = IPCXPC.uninstall(name);
        if (e != (IPCError*)0)
            throw e;
#elif _IPC_UNIX
        IPCError* e = IPCUnix.uninstall(name);
        if (e != (IPCError*)0)
            throw e;
#elif _IPC_IOS
        IPCError* e = IPCIos.uninstall(name);
        if (e != (IPCError*)0)
            throw e;
#elif _IPC_ANDROID
        IPCAndroid.uninstallError();
#elif _IPC_WEB
        IPCError* e = IPCWeb.uninstall(name);
        if (e != (IPCError*)0)
            throw e;
#elif _IPC_WIN
        IPCError* e = IPCWin.uninstall(name);
        if (e != (IPCError*)0)
            throw e;
#else
        throw IPCError.withC(IPCError.notInstalled(), "IPC.uninstall: installing a worker is not implemented on this platform yet");
#endif
        }

    // Whether `name` is installed and running: one of IPCStatus's values.
    // A service this process serves is running.
    static i32 status(String* name)
        {
        if (name != (String*)0 && IPC._registry().get((Hashable*)name) != (Object*)0)
            return IPCStatus.running();
#if OS_macos
        return IPCXPC.status(name);
#elif _IPC_UNIX
        return IPCUnix.status(name);
#elif _IPC_IOS
        return IPCIos.status(name);
#elif _IPC_WIN
        return IPCWin.status(name);
#elif _IPC_ANDROID
        return IPCStatus.notInstalled();
#elif _IPC_WEB
        return IPCWeb.status(name);
#else
        return IPCStatus.notInstalled();
#endif
        }

    // Open the settings where the user allows a worker that needsApproval
    // (System Settings > General > Login Items on macOS). False when there is
    // no such place here.
    static bool openApprovalSettings(void)
        {
#if OS_macos
        return IPCXPC.openApprovalSettings();
#else
        return false;
#endif
        }

    // The client whose call is running on this thread, in the worker: from
    // the start of the implementation's method until it returns (keep it,
    // to use it after). Null outside a call.
    static IPCClient* currentPeer(void)
        {
        if (_ipc_peer == (ThreadLocal*)0)
            return (IPCClient*)0;
        pointer p = _ipc_peer.get();
        if (p == (pointer)0)
            return (IPCClient*)0;
        return (IPCClient*)(Object*)p;
        }

    // Run one call with `who` as the current peer.
    static void _dispatch(IPCDispatch_t^ d, Object* impl, u32 m, Data* payload, IPCReplier* r, IPCClient* who)
        {
        if (!d)
            return;
        if (_ipc_peer == (ThreadLocal*)0)
            _ipc_peer = new ThreadLocal();   // a plugin served without IPC.serve
        pointer before = _ipc_peer.get();
        _ipc_peer.set((pointer)who);
        d(impl, m, payload, r);
        _ipc_peer.set(before);
        }

    static IPCError* _nothingServes(String* name)
        {
        String* m = String.withCString("IPC: nothing serves '");
        m.append(name);
        m.appendCString("'");
        return IPCError.with(IPCError.notInstalled(), m);
        }

    // The connection behind a proxy, for its events and settings.
    static IPCConnection* connection(Object* proxy)
        {
        IPCProxy* p = (IPCProxy* ?)proxy;
        return p == (IPCProxy*)0 ? (IPCConnection*)0 : p._conn;
        }
    }

#if OS_macos
#import "IPCXPC.xc"
#elif _IPC_UNIX
#import "IPCUnix.xc"
#elif _IPC_IOS
#import "IPCIos.xc"
#elif _IPC_WEB
#import "IPCWeb.xc"
#elif _IPC_WIN
#import "IPCWin.xc"
#elif _IPC_ANDROID
#import "IPCAndroid.xc"
#endif
// The plugin boundary (#1860, plugin-abi.md §4): the image's side, then the
// host's.
#import "IPCPlugin.xc"
#import "IPCPluginHost.xc"
#import "IPCPluginRunner.xc"
