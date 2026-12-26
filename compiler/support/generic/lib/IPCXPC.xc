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

// IPCXPC.xc — IPC's macOS transport: XPC (private:docs/Design/ipc.md §5.2, §7).
//
// The worker is a launchd Mach service: IPC.install writes its launchd job,
// launchd starts it with the first message for its name, and its IPC.serve
// listens there. Every message is an XPC dictionary whose "x" is one IPC
// message (IPC.xc's IPCMessage); XPC pairs a call with its reply.
//
// Identity is checked by XPC itself. Each side states a code-signing
// requirement on the connection before it is resumed, and XPC enforces it
// against the peer's audit token before any message is delivered: the
// library never reads the peer's identity from a path. The call that sets
// it arrived in macOS 12; it is looked up at run time, so a program that
// uses IPC still starts on macOS 11, and its connections that need a check
// fail there with the reason.
//
// IPC.xc imports this file on macOS; nothing else should.

#import "XPC.xc"
#import "Process.xc"
#import "Files.xc"
#import "BundleSign.xc"

pointer dlopen(u8* path, i32 mode);
pointer dlsym(pointer handle, u8* name);
u32 geteuid(void);
i32 unlink(u8* path);
IPCIdle* _ipcx_idle;
i32 proc_pidpath(i32 pid, u8* buf, u32 size);
u8* mkdtemp(u8* template);
i32 rmdir(u8* path);
i32 getpid(void);
pointer popen(u8* cmd, u8* mode);
i32 pclose(pointer f);
u64 fread(u8* p, u64 size, u64 n, pointer f);
// launchctl with its error stream sent away (IPCXPC._launchctl).
i32 posix_spawn_file_actions_init(pointer* fa);
i32 posix_spawn_file_actions_addopen(pointer* fa, i32 fd, u8* path, i32 flags, u16 mode);
i32 posix_spawn_file_actions_destroy(pointer* fa);

typedef i32 IPCXPCSetReq_t(pointer conn, u8* requirement);
typedef i32 IPCXPCSelf_t(u32 flags, pointer* code);
typedef i32 IPCXPCStatic_t(pointer url, u32 flags, pointer* code);
typedef i32 IPCXPCInfo_t(pointer code, u32 flags, pointer* info);
typedef pointer IPCXPCURL_t(pointer alloc, u8* path, i64 length, u8 isDirectory);
typedef pointer IPCXPCGet_t(pointer dict, pointer key);
typedef i64 IPCXPCLen_t(pointer data);
typedef u8* IPCXPCBytes_t(pointer data);
typedef u8 IPCXPCCStr_t(pointer s, u8* buf, i64 size, u32 encoding);
typedef void IPCXPCRelease_t(pointer cf);

// What one side requires of the other, as XPC checks it: a requirement in
// macOS's code-signing requirement language ("" for none), and whether the
// peer must also run as this user (checked from its audit token's euid).
class IPCXPCReq
    {
    String* text;
    bool sameUser;
    String* bad;        // the kind macOS cannot check, if any
    String* publisher;  // publisher(keyId)'s key id: `text` holds a mark for its cdhash

    static IPCXPCReq* make(String* text, bool sameUser)
        {
        IPCXPCReq* q = new IPCXPCReq();
        q.text = text;
        q.sameUser = sameUser;
        return q;
        }

    static IPCXPCReq* refuse(String* why)
        {
        IPCXPCReq* q = IPCXPCReq.make(String.withCString(""), false);
        q.bad = why;
        return q;
        }
    }

// The client's end of one connection to a worker.
class IPCXPCTransport : IPCTransport
    {
    pointer _conn;
    IPCConnection* _owner;
    String* _name;
    bool _helloDone;    // until then a dead connection means nothing serves the name
    bool _refused;      // the worker said this program fails its requirement
    bool _stale;        // the worker went away: the next call says hello again
    bool _probe;        // no requirement could be formed: only find out whether the name is served
    // Calls sent and not yet answered, and an interruption waiting for them
    // to fail first; under the connection's lock.
    u32 _inflight;
    bool _interruptWaits;

    static IPCXPCTransport* open(IPCConnection* c, String* name, String* req, bool probe)
        {
        IPCXPCTransport* t = new IPCXPCTransport();
        t._owner = c;
        t._name = name;
        t._probe = probe;
        t._conn = xpc_connection_create_mach_service(name.cString(), (pointer)0, (u64)0);
        IPCXPCSetReq_t* setReq = IPCXPC._setReq();
        if (req.byteLength() > (u32)0)
            setReq(t._conn, req.cString());
        xpc_connection_set_event_handler(t._conn, block void(pointer ev) {
            t._event(ev);
        });
        xpc_connection_resume(t._conn);
        return t;
        }

    void _event(pointer ev)
        {
        if (xpc_get_type(ev) == XPC_TYPE_DICTIONARY && xpc_dictionary_get_bool(ev, "refused"))
            {
            _refused = true;                    // its only unasked message
            return;
            }
        if (xpc_get_type(ev) != XPC_TYPE_ERROR)
            return;
        if (ev == XPC_ERROR_CONNECTION_INTERRUPTED)
            {
            _stale = true;
            if (_helloDone)
                {
                _owner._lock.lock();
                bool now = _inflight == (u32)0;
                if (!now)
                    _interruptWaits = true;
                _owner._lock.unlock();
                if (now)
                    _owner._interrupted();
                }
            return;
            }
        if (!_helloDone)
            return;                             // the hello's own reply says why
        _owner._fail(IPCXPC.error(ev, _name, true));
        }

    void send(IPCConnection* c, IPCPending* p, u16 kind, Data* payload)
        {
        if (kind == IPCMessage.call() && _stale)
            {
            _stale = false;
            _rehello(c, p, payload, (u32)3);
            return;
            }
        _message(c, kind, p.method, payload, p.hasDone, block void(Data* d, Error* e) {
            c._replied(p, d, e);
        });
        }

    // The worker went away: say hello to the one launchd starts next, then
    // send the call. The hello changes nothing in the worker, so one that
    // meets the last moments of the old connection is sent again; the call
    // itself never is.
    void _rehello(IPCConnection* c, IPCPending* p, Data* payload, u32 tries)
        {
        IPCXPCTransport* t = self;
        Data* hello = IPC._helloRecord(c._iface);
        t._message(c, IPCMessage.hello(), (u32)0, hello, true, block void(Data* d, Error* e) {
            IPCError* ie = (IPCError* ?)(Object*)e;
            if (ie != (IPCError*)0 && ie.code() == IPCError.interrupted() && tries > (u32)1)
                {
                t._rehello(c, p, payload, tries - (u32)1);
                return;
                }
            if (e != (Error*)0)
                {
                c._replied(p, (Data*)0, e);
                return;
                }
            IPCHello* h = IPCXPC.helloFrom(d);
            if (h == (IPCHello*)0)
                {
                c._replied(p, (Data*)0, (Error*)IPCError.withC(IPCError.decodeFailed(), "IPC: the worker's hello is not one"));
                return;
                }
            c._accept(h);
            IPCError* bad = c._check(p.method);
            if (bad != (IPCError*)0)
                {
                c._replied(p, (Data*)0, (Error*)bad);
                return;
                }
            t._message(c, IPCMessage.call(), p.method, payload, p.hasDone, block void(Data* d2, Error* e2) {
                c._replied(p, d2, e2);
            });
        });
        }

    // One message; `done` gets the reply's payload or the reason there is none.
    void _message(IPCConnection* c, u16 kind, u32 method, Data* payload, bool wantsReply, block done void(Data* d, Error* e))
        {
        pointer msg = xpc_dictionary_create((u8**)0, (pointer)0, (u64)0);
        IPCMessage* out = IPCMessage.make(kind, (u64)0, method, payload);
        out.descriptors = IPCXPC._attach(msg, payload);
        Data* framed = out.encode();
        xpc_dictionary_set_data(msg, "x", (pointer)framed.bytes(), (u64)framed.length());
        if (!wantsReply)
            {
            xpc_connection_send_message(_conn, msg);
            xpc_release(msg);
            return;
            }
        IPCXPCTransport* t = self;
        bool hello = kind == IPCMessage.hello();
        _owner._lock.lock();
        _inflight = _inflight + (u32)1;
        _owner._lock.unlock();
        xpc_connection_send_message_with_reply(_conn, msg, (pointer)0, block void(pointer reply) {
            if (xpc_get_type(reply) == XPC_TYPE_ERROR)
                {
                // before the caller hears of it, so its next call says hello
                // first: the connection's own event can come later
                if (reply == XPC_ERROR_CONNECTION_INTERRUPTED)
                    t._stale = true;
                // The failed reply goes out while the call still counts as in
                // flight, so an interruption seen meanwhile waits for it and
                // onInterrupted always comes after.
                if (t._refused)
                    done((Data*)0, (Error*)IPCError.withC(IPCError.authenticationFailed(),
                                                          "IPC: the worker refused this program: it does not meet the worker's requirement"));
                else
                    done((Data*)0, (Error*)IPCXPC.error(reply, t._name, t._helloDone || !hello));
                t._owner._lock.lock();
                t._inflight = t._inflight - (u32)1;
                bool fire = t._interruptWaits && t._inflight == (u32)0;
                if (fire)
                    t._interruptWaits = false;
                t._owner._lock.unlock();
                if (fire)
                    t._owner._interrupted();
                return;
                }
            t._owner._lock.lock();
            t._inflight = t._inflight - (u32)1;
            t._owner._lock.unlock();
            if (t._probe)
                {
                done((Data*)0, (Error*)IPCError.with(IPCError.authenticationFailed(), IPCXPC.noDefault(t._name)));
                return;
                }
            u64 n = (u64)0;
            u8* b = (u8*)xpc_dictionary_get_data(reply, "x", &n);
            IPCError* why = (IPCError*)0;
            Array* regions = IPCXPC._regions(reply, &why);
            IPCMessage* m = regions == (Array*)0 ? (IPCMessage*)0 : IPCMessage.decode(b, n, regions.count(), &why);
            if (m == (IPCMessage*)0)
                {
                done((Data*)0, (Error*)why);
                return;
                }
            if (m.kind == IPCMessage.error())
                {
                done((Data*)0, (Error*)_ipc_errorFrom(m.payload));
                return;
                }
            if (m.kind != (hello ? IPCMessage.helloAck() : IPCMessage.reply()))
                {
                done((Data*)0, (Error*)IPCError.withC(IPCError.decodeFailed(), "IPC: the worker answered with the wrong kind of message"));
                return;
                }
            done(IPCXPC._withRegions(m.payload, regions), (Error*)0);
        });
        xpc_release(msg);
        }

    void close(void)
        {
        xpc_connection_cancel(_conn);
        }
    }

typedef pointer IPCObjcName_t(u8* name);
typedef pointer IPCSMMsg0_t(pointer obj, pointer sel);
typedef pointer IPCSMMsgP_t(pointer obj, pointer sel, pointer a);
typedef u8 IPCSMMsgErr_t(pointer obj, pointer sel, pointer* err);
typedef i64 IPCSMMsgI_t(pointer obj, pointer sel);
typedef u8* IPCSMMsgStr_t(pointer obj, pointer sel);

// SMAppService (macOS 13 and later), looked up when first used (dlopen,
// dlsym) so a program using IPC still starts on 11 and 12.
class IPCSM
    {
    static pointer _send;
    static IPCObjcName_t* _cls;
    static IPCObjcName_t* _sel;
    static pointer _class;

    static bool start(void)
        {
        if (_class != (pointer)0)
            return true;
        if (dlopen("/System/Library/Frameworks/ServiceManagement.framework/ServiceManagement", (i32)2) == (pointer)0)
            return false;
        pointer any = (pointer)((i64)0 - (i64)2);       // RTLD_DEFAULT
        _cls = (IPCObjcName_t*)dlsym(any, "objc_getClass");
        _sel = (IPCObjcName_t*)dlsym(any, "sel_registerName");
        _send = dlsym(any, "objc_msgSend");
        if (_cls == (IPCObjcName_t*)0 || _sel == (IPCObjcName_t*)0 || _send == (pointer)0)
            return false;
        _class = _cls("SMAppService");
        return _class != (pointer)0;
        }

    static pointer _str(String* s)
        {
        return ((IPCSMMsgP_t*)_send)(_cls("NSString"), _sel("stringWithUTF8String:"), (pointer)s.cString());
        }

    // The service for the plist <name>.plist in the app's
    // Contents/Library/LaunchAgents (or LaunchDaemons for `daemon`).
    static pointer service(String* name, bool daemon)
        {
        string m = daemon ? "daemonServiceWithPlistName:" : "agentServiceWithPlistName:";
        return ((IPCSMMsgP_t*)_send)(_class, _sel(m), IPCSM._str(String.withFormat("%s.plist", name.cString())));
        }

    static String* _why(pointer err)
        {
        if (err == (pointer)0)
            return String.withCString("for no reason the system gave");
        pointer d = ((IPCSMMsg0_t*)_send)(err, _sel("localizedDescription"));
        u8* c = d == (pointer)0 ? (u8*)0 : ((IPCSMMsgStr_t*)_send)(d, _sel("UTF8String"));
        return c == (u8*)0 ? String.withCString("for no reason the system gave") : String.withCString(c);
        }

    // 0, or why not.
    static String* add(pointer svc)
        {
        pointer err = (pointer)0;
        if (((IPCSMMsgErr_t*)_send)(svc, _sel("registerAndReturnError:"), &err) != (u8)0)
            return (String*)0;
        return IPCSM._why(err);
        }

    static String* remove(pointer svc)
        {
        pointer err = (pointer)0;
        if (((IPCSMMsgErr_t*)_send)(svc, _sel("unregisterAndReturnError:"), &err) != (u8)0)
            return (String*)0;
        return IPCSM._why(err);
        }

    // SMAppServiceStatus: 0 notRegistered, 1 enabled, 2 requiresApproval, 3 notFound.
    static i64 status(pointer svc)
        {
        return ((IPCSMMsgI_t*)_send)(svc, _sel("status"));
        }

    static void openSettings(void)
        {
        ((IPCSMMsg0_t*)_send)(_class, _sel("openSystemSettingsLoginItems"));
        }
    }

// When a worker the system started exits for IPC.exitWhenIdle: no client
// connected and nothing queued for `limit` ms, measured on the monotonic
// clock. Its thread wakes every 100 ms, which macOS may stretch to seconds
// for an idle background job; the clock, not the wake-ups, decides. The
// thread starts once both a limit is set and the worker serves.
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
        if (_ipcx_idle == (IPCIdle*)0)
            {
            IPCIdle* i = new IPCIdle();
            i._lock = new Mutex();
            i._busyAt = MonotonicClock.monotonicNanos();
            _ipcx_idle = i;
            }
        return _ipcx_idle;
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
                Process.exit((i32)0);        // under the lock: no client is let in meanwhile
            _lock.unlock();
            }
        }
    }

class IPCXPC
    {
    static pointer _sec;
    static pointer _cf;

    // xpc_connection_set_peer_code_signing_requirement, or 0 before macOS 12.
    static IPCXPCSetReq_t* _setReq(void)
        {
        return (IPCXPCSetReq_t*)dlsym((pointer)(i64)-2, "xpc_connection_set_peer_code_signing_requirement");
        }

    static pointer _secFn(u8* name)
        {
        if (_sec == (pointer)0)
            _sec = dlopen("/System/Library/Frameworks/Security.framework/Security", (i32)2);
        return _sec == (pointer)0 ? (pointer)0 : dlsym(_sec, name);
        }

    static pointer _cfFn(u8* name)
        {
        if (_cf == (pointer)0)
            _cf = dlopen("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation", (i32)2);
        return _cf == (pointer)0 ? (pointer)0 : dlsym(_cf, name);
        }

    // A value from a code object's signing information: the team ID (as
    // text) or the code directory hash (as hex); 0 when it has none.
    static String* _info(pointer code, u8* keyName, bool hex)
        {
        IPCXPCInfo_t* info = (IPCXPCInfo_t*)IPCXPC._secFn("SecCodeCopySigningInformation");
        pointer* key = (pointer*)IPCXPC._secFn(keyName);
        IPCXPCGet_t* get = (IPCXPCGet_t*)IPCXPC._cfFn("CFDictionaryGetValue");
        IPCXPCRelease_t* rel = (IPCXPCRelease_t*)IPCXPC._cfFn("CFRelease");
        if (info == (IPCXPCInfo_t*)0 || key == (pointer*)0 || get == (IPCXPCGet_t*)0 || rel == (IPCXPCRelease_t*)0)
            return (String*)0;
        pointer dict = (pointer)0;
        if (info(code, (u32)2, &dict) != (i32)0 || dict == (pointer)0)       // kSecCSSigningInformation
            return (String*)0;
        pointer v = get(dict, *key);
        String* out = (String*)0;
        if (v != (pointer)0 && hex)
            {
            IPCXPCLen_t* len = (IPCXPCLen_t*)IPCXPC._cfFn("CFDataGetLength");
            IPCXPCBytes_t* bytes = (IPCXPCBytes_t*)IPCXPC._cfFn("CFDataGetBytePtr");
            if (len != (IPCXPCLen_t*)0 && bytes != (IPCXPCBytes_t*)0)
                {
                out = new String();
                u8* b = bytes(v);
                i64 n = len(v);
                for (i64 i = (i64)0; i < n; i++)
                    out.appendFormat("%02x", (u32)b[i]);
                }
            }
        else if (v != (pointer)0)
            {
            IPCXPCCStr_t* cstr = (IPCXPCCStr_t*)IPCXPC._cfFn("CFStringGetCString");
            u8[128] buf;
            if (cstr != (IPCXPCCStr_t*)0 && cstr(v, &buf[0], (i64)128, (u32)$08000100) != (u8)0)   // UTF-8
                out = String.withCString(&buf[0]);
            }
        rel(dict);
        return out;
        }

    // This program's team ID, or 0 when it is not team-signed (ad hoc).
    static String* teamOfSelf(void)
        {
        IPCXPCSelf_t* copySelf = (IPCXPCSelf_t*)IPCXPC._secFn("SecCodeCopySelf");
        IPCXPCRelease_t* rel = (IPCXPCRelease_t*)IPCXPC._cfFn("CFRelease");
        if (copySelf == (IPCXPCSelf_t*)0 || rel == (IPCXPCRelease_t*)0)
            return (String*)0;
        pointer code = (pointer)0;
        if (copySelf((u32)0, &code) != (i32)0 || code == (pointer)0)
            return (String*)0;
        String* t = IPCXPC._info(code, "kSecCodeInfoTeamIdentifier", false);
        rel(code);
        return t;
        }

    // The code directory hash of the executable at `path`, or 0.
    static String* cdhashOf(String* path)
        {
        IPCXPCURL_t* url = (IPCXPCURL_t*)IPCXPC._cfFn("CFURLCreateFromFileSystemRepresentation");
        IPCXPCStatic_t* make = (IPCXPCStatic_t*)IPCXPC._secFn("SecStaticCodeCreateWithPath");
        IPCXPCRelease_t* rel = (IPCXPCRelease_t*)IPCXPC._cfFn("CFRelease");
        if (url == (IPCXPCURL_t*)0 || make == (IPCXPCStatic_t*)0 || rel == (IPCXPCRelease_t*)0)
            return (String*)0;
        pointer u = url((pointer)0, path.cString(), (i64)path.byteLength(), (u8)0);
        if (u == (pointer)0)
            return (String*)0;
        pointer code = (pointer)0;
        i32 st = make(u, (u32)0, &code);
        rel(u);
        if (st != (i32)0 || code == (pointer)0)
            return (String*)0;
        String* h = IPCXPC._info(code, "kSecCodeInfoUnique", true);
        rel(code);
        return h;
        }

    // Where IPC.install keeps the worker's code directory hash.
    static String* _recordPath(String* name)
        {
        String* d = Platform.home();
        d.appendCString("/Library/Application Support/xc-ipc");
        return d;
        }

    static String* _plistPath(String* name)
        {
        String* p = Platform.home();
        p.appendCString("/Library/LaunchAgents/");
        p.append(name);
        p.appendCString(".plist");
        return p;
        }

    static String* recordedCdhash(String* name)
        {
        String* p = IPCXPC._recordPath(name);
        p.appendByte((u8)'/');
        p.append(name);
        p.appendCString(".cdhash");
        String* t = Files.readText(p);
        if (t == (String*)0)
            return (String*)0;
        while (t.byteLength() > (u32)0 && t.byteAt(t.byteLength() - (u32)1) <= (u8)' ')
            t = t.substringBytes((u32)0, t.byteLength() - (u32)1);
        return t.byteLength() == (u32)40 ? t : (String*)0;
        }

    static String* noDefault(String* name)
        {
        return String.withFormat("IPC: no requirement for the worker of '%s': this program is not team-signed and IPC.install recorded no code directory hash for it; state one", name.cString());
        }

    // A value that may go inside the requirement language's quotes.
    static bool _plain(String* v)
        {
        if (v == (String*)0 || v.byteLength() == (u32)0)
            return false;
        for (u32 i = (u32)0; i < v.byteLength(); i++)
            {
            u8 c = v.byteAt(i);
            if (c == (u8)'"' || c == (u8)'\\' || c < (u8)' ')
                return false;
            }
        return true;
        }

    // `r` in macOS's requirement language (ipc.md §5.2).
    static IPCXPCReq* requirement(IPCRequirement* r)
        {
        String* k = r.kind();
        String* v = r.value();
        if (k.equals(String.withCString("none")))
            return IPCXPCReq.make(String.withCString(""), false);
        if (k.equals(String.withCString("sameUser")))
            return IPCXPCReq.make(String.withCString(""), true);
        if (k.equals(String.withCString("team")) || k.equals(String.withCString("signingIdentity"))
            || k.equals(String.withCString("entitlement")) || k.equals(String.withCString("cdhash")))
            {
            if (!IPCXPC._plain(v))
                return IPCXPCReq.refuse(String.withFormat("IPC: a '%s' requirement whose value is empty or has a quote, backslash or control character", k.cString()));
            if (k.equals(String.withCString("team")))
                return IPCXPCReq.make(String.withFormat("anchor apple generic and certificate leaf[subject.OU] = \"%s\"", v.cString()), false);
            if (k.equals(String.withCString("signingIdentity")))
                return IPCXPCReq.make(String.withFormat("identifier \"%s\"", v.cString()), false);
            if (k.equals(String.withCString("entitlement")))
                return IPCXPCReq.make(String.withFormat("entitlement[\"%s\"] exists", v.cString()), false);
            if (v.byteLength() != (u32)40)
                return IPCXPCReq.refuse(String.withCString("IPC: a cdhash requirement is 40 hex digits"));
            return IPCXPCReq.make(String.withFormat("cdhash H\"%s\"", v.cString()), false);
            }
        if (k.equals(String.withCString("publisher")))
            {
            if (!IPCXPC._plain(v) || v.byteLength() != (u32)64)
                return IPCXPCReq.refuse(String.withCString("IPC: a publisher requirement is the key's id, 64 hex digits"));
            IPCXPCReq* q = IPCXPCReq.make(IPCXPC._mark(), false);
            q.publisher = v.lowercased();
            return q;
            }
        if (k.equals(String.withCString("and")) || k.equals(String.withCString("or")))
            {
            IPCXPCReq* a = IPCXPC.requirement(r._a);
            if (a.bad != (String*)0) return a;
            IPCXPCReq* b = IPCXPC.requirement(r._b);
            if (b.bad != (String*)0) return b;
            if (a.publisher != (String*)0 && b.publisher != (String*)0 && !a.publisher.equals(b.publisher))
                return IPCXPCReq.refuse(String.withCString("IPC: one requirement can name only one publisher key on macOS"));
            bool isOr = k.equals(String.withCString("or"));
            if (isOr && (a.sameUser || b.sameUser))
                return IPCXPCReq.refuse(String.withCString("IPC: sameUser() cannot be one side of an or() on macOS"));
            if (isOr && (a.text.byteLength() == (u32)0 || b.text.byteLength() == (u32)0))
                return IPCXPCReq.make(String.withCString(""), false);         // none() or anything
            String* t = a.text.byteLength() == (u32)0 ? b.text
                      : b.text.byteLength() == (u32)0 ? a.text
                      : String.withFormat("(%s) %s (%s)", a.text.cString(), k.cString(), b.text.cString());
            IPCXPCReq* q = IPCXPCReq.make(t, a.sameUser || b.sameUser);
            q.publisher = a.publisher != (String*)0 ? a.publisher : b.publisher;
            return q;
            }
        return IPCXPCReq.refuse(String.withFormat("IPC: a '%s' requirement cannot be checked on macOS", k.cString()));
        }

    // Where a publisher(keyId) requirement's cdhash goes in the text: a value
    // may not hold a control character, so no value can look like it.
    static String* _mark(void)
        {
        String* m = new String();
        m.appendByte((u8)1);
        m.appendCString("publisher");
        m.appendByte((u8)1);
        return m;
        }

    // `q`'s text for a peer whose executable is, as far as can be told,
    // `candidate`. For publisher(keyId) the candidate is verified (ipc.md
    // §5.2) and its cdhash required; XPC then checks that against the peer's
    // audit token, so a candidate that is not the peer's code can only cause
    // a refusal. A candidate that fails requires a cdhash nothing has.
    static String* resolved(IPCXPCReq* q, String* candidate, String** why)
        {
        if (q.publisher == (String*)0)
            return q.text;
        String* h = IPCXPC.publisherCdhash(candidate, q.publisher, why);
        if (h == (String*)0)
            h = String.withCString("0000000000000000000000000000000000000000");
        return q.text.replacing(IPCXPC._mark(), String.withFormat("cdhash H\"%s\"", h.cString()));
        }

    // The cdhash of the executable at `path` when it sits in a bundle signed
    // with the key whose id is `keyId` (or one that key handed over to), and
    // is the file the manifest lists; 0 with the reason otherwise. The hash
    // and the cdhash are taken from the same bytes, read once.
    static String* publisherCdhash(String* path, String* keyId, String** why)
        {
        if (path == (String*)0 || path.byteLength() == (u32)0)
            {
            *why = String.withCString("there is no executable to check");
            return (String*)0;
            }
        String* exec = String.withCString("/Exec/");
        u32 at = String.notFound();
        u32 from = (u32)0;
        while (true)
            {
            u32 i = path.byteIndexOf(exec, from);
            if (i == String.notFound())
                break;
            at = i;
            from = i + (u32)1;
            }
        if (at == String.notFound())
            {
            *why = String.withFormat("%s is not in a bundle's Exec/", path.cString());
            return (String*)0;
            }
        String* dir = path.substringBytes((u32)0, at);
        String* rel = path.substringFromByte(at + (u32)1);
        Data* mb = Files.readData(String.withFormat("%s/bundle.json", dir.cString()));
        String* st = Files.readText(String.withFormat("%s/bundle.sig", dir.cString()));
        if (mb == (Data*)0 || st == (String*)0)
            {
            *why = String.withFormat("%s is not a signed bundle", dir.cString());
            return (String*)0;
            }
        String* err = BundleSign.verifyManifest(mb, st);
        if (err != (String*)0)
            {
            *why = err;
            return (String*)0;
            }
        Map* m = (Map*)0;
        try
            {
            m = (Map*)BundleRules.parseManifest(mb);
            }
        catch (JSONError e)
            {
            *why = e.message();
            return (String*)0;
            }
        // The key's id from the key itself: the manifest's keyId field is
        // only what its signer wrote. A rotation's previousKeyId was checked
        // against its key, and the hand-over against its signature, above.
        Map* pub = (Map*)m.get((Hashable*)String.withCString("publisher"));
        Data* key = BundleSign._unhex((String*)pub.get((Hashable*)String.withCString("key")), (u32)32);
        String* prev = (String* ?)pub.get((Hashable*)String.withCString("previousKeyId"));
        if (!Sha256.hex(key.bytes(), (u32)32).equals(keyId) && (prev == (String*)0 || !prev.equals(keyId)))
            {
            *why = String.withFormat("%s is signed with another publisher's key", dir.cString());
            return (String*)0;
            }
        Map* files = (Map*)m.get((Hashable*)String.withCString("files"));
        String* want = (String* ?)files.get((Hashable*)rel);
        if (want == (String*)0)
            {
            *why = String.withFormat("the bundle does not list %s", rel.cString());
            return (String*)0;
            }
        Data* d = Files.readData(path);
        if (d == (Data*)0 || !Sha256.hex(d.bytes(), d.length()).equals(want))
            {
            *why = String.withFormat("%s has changed since the bundle was signed", rel.cString());
            return (String*)0;
            }
        String* tmp = Platform.env(String.withCString("TMPDIR"));
        if (tmp == (String*)0 || tmp.byteLength() == (u32)0)
            tmp = String.withCString("/tmp");
        String* tdir = String.withFormat("%s/xc-ipc.XXXXXX", tmp.cString());
        if (mkdtemp(tdir.cString()) == (u8*)0)
            {
            *why = String.withCString("no private directory to read the code signature in");
            return (String*)0;
            }
        String* tf = String.withFormat("%s/code", tdir.cString());
        String* h = Files.writeData(tf, d) ? IPCXPC.cdhashOf(tf) : (String*)0;
        unlink(tf.cString());
        rmdir(tdir.cString());
        if (h == (String*)0)
            *why = String.withFormat("%s has no code signature", rel.cString());
        return h;
        }

    // The executable of process `pid` now: only a candidate, since the pid
    // can be reused (see resolved()).
    static String* pathOfPid(i32 pid)
        {
        u8[4096] buf;
        i32 n = proc_pidpath(pid, &buf[0], (u32)4096);
        if (n <= (i32)0)
            return (String*)0;
        return String.withBytes(&buf[0], (u32)n);
        }

    // The executable IPC.install installed for `name`, or 0.
    static String* recordedPath(String* name)
        {
        String* p = IPCXPC._recordPath(name);
        p.appendByte((u8)'/');
        p.append(name);
        p.appendCString(".path");
        String* t = Files.readText(p);
        if (t == (String*)0)
            return (String*)0;
        while (t.byteLength() > (u32)0 && t.byteAt(t.byteLength() - (u32)1) == (u8)10)
            t = t.substringBytes((u32)0, t.byteLength() - (u32)1);
        return t;
        }

    // What a client requires of the worker when it states nothing (ipc.md
    // §5.1): the same team as its own signature, or, when it is not
    // team-signed, the worker's code directory hash IPC.install recorded.
    // 0 when neither exists.
    static IPCXPCReq* workerDefault(String* name)
        {
        String* team = IPCXPC.teamOfSelf();
        if (team != (String*)0 && team.byteLength() > (u32)0)
            return IPCXPC.requirement(IPCRequirement.team(team));
        String* h = IPCXPC.recordedCdhash(name);
        if (h != (String*)0)
            return IPCXPC.requirement(IPCRequirement.cdhash(h));
        return (IPCXPCReq*)0;
        }

    // What a worker requires of its clients when it states nothing: the same
    // team as its own signature, or, when it is not team-signed, the same user.
    static IPCXPCReq* clientsDefault(void)
        {
        String* team = IPCXPC.teamOfSelf();
        if (team != (String*)0 && team.byteLength() > (u32)0)
            return IPCXPC.requirement(IPCRequirement.team(team));
        return IPCXPCReq.make(String.withCString(""), true);
        }

    // An XPC error as an IPCError. `connected`: the hello has been answered,
    // so a dead connection is no longer "nothing serves this name".
    static IPCError* error(pointer e, String* name, bool connected)
        {
        if (e == XPC_ERROR_CONNECTION_INTERRUPTED)
            return IPCError.withC(IPCError.interrupted(), "IPC: the worker exited or crashed during the call");
        if (e == XPC_ERROR_PEER_CODE_SIGNING_REQUIREMENT)
            return IPCError.withC(IPCError.authenticationFailed(), "IPC: the worker does not meet the requirement");
        if (!connected)
            return IPC._nothingServes(name);
        return IPCError.withC(IPCError.invalidated(), "IPC: the connection is invalidated");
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

    // ── The client ──────────────────────────────────────────────────────────

    static void connect(IPCConnection* c, String* name, IPCRequirement* worker)
        {
        IPCXPCReq* q = worker != (IPCRequirement*)0 ? IPCXPC.requirement(worker) : IPCXPC.workerDefault(name);
        if (q != (IPCXPCReq*)0 && q.bad != (String*)0)
            {
            c._fail(IPCError.with(IPCError.authenticationFailed(), q.bad));
            return;
            }
        if (q != (IPCXPCReq*)0 && q.publisher != (String*)0)
            {
            // The worker IPC.install installed is the candidate.
            String* why = (String*)0;
            String* text = IPCXPC.resolved(q, IPCXPC.recordedPath(name), &why);
            if (why != (String*)0 && q.text.equals(IPCXPC._mark()))
                {
                c._fail(IPCError.with(IPCError.authenticationFailed(), String.withFormat("IPC: the worker is not the publisher's: %s", why.cString())));
                return;
                }
            q = IPCXPCReq.make(text, q.sameUser);
            }
        if (q != (IPCXPCReq*)0 && q.text.byteLength() > (u32)0 && IPCXPC._setReq() == (IPCXPCSetReq_t*)0)
            {
            c._fail(IPCError.withC(IPCError.authenticationFailed(), "IPC: checking the worker's identity needs macOS 12 or later"));
            return;
            }
        // With no requirement the hello still goes out, so a name nothing
        // serves says so; its answer is never read.
        IPCXPCTransport* t = IPCXPCTransport.open(c, name, q == (IPCXPCReq*)0 ? String.withCString("") : q.text,
                                                  q == (IPCXPCReq*)0);
        c._transport = (IPCTransport*)t;
        c._handshake();
        t._helloDone = true;
        if (c._invalid)
            return;
        if (q.sameUser && xpc_connection_get_euid(t._conn) != geteuid())
            c._fail(IPCError.withC(IPCError.authenticationFailed(), "IPC: the worker runs as another user"));
        }

    // ── The worker ──────────────────────────────────────────────────────────

    // Listen for `s` when launchd started this program as that service; a
    // program serving in its own process only does nothing more here.
    static void serve(IPCServed* s, IPCRequirement* clients)
        {
        if (!Platform.env(String.withCString("XPC_SERVICE_NAME")).equals(s.name))
            return;
        IPCXPCReq* q = clients != (IPCRequirement*)0 ? IPCXPC.requirement(clients) : IPCXPC.clientsDefault();
        if (q.bad != (String*)0)
            {
            Stdio.error(String.withFormat("IPC.serve('%s'): %s; serving no one\n", s.name.cString(), q.bad.cString()));
            return;
            }
        IPCXPCSetReq_t* setReq = IPCXPC._setReq();
        if (q.text.byteLength() > (u32)0 && setReq == (IPCXPCSetReq_t*)0)
            {
            Stdio.error(String.withFormat("IPC.serve('%s'): checking clients needs macOS 12 or later; serving no one\n", s.name.cString()));
            return;
            }
        pointer l = xpc_connection_create_mach_service(s.name.cString(), (pointer)0, (u64)XPC_CONNECTION_MACH_SERVICE_LISTENER);
        String* req = q.text;
        bool user = q.sameUser;
        xpc_connection_set_event_handler(l, block void(pointer peer) {
            if (xpc_get_type(peer) != XPC_TYPE_CONNECTION)
                return;
            if (user && xpc_connection_get_euid(peer) != geteuid())
                {
                xpc_connection_cancel(peer);
                return;
                }
            String* text = req;
            String* why = (String*)0;
            if (q.publisher != (String*)0)
                text = IPCXPC.resolved(q, IPCXPC.pathOfPid(xpc_connection_get_pid(peer)), &why);
            if (text.byteLength() > (u32)0)
                setReq(peer, text.cString());
            IPCClient* who = IPCClient.make(xpc_connection_get_pid(peer), xpc_connection_get_euid(peer));
            IPCIdle* idle = IPCIdle.shared();
            idle.clientIn();
            xpc_connection_set_event_handler(peer, block void(pointer msg) {
                if (msg == XPC_ERROR_PEER_CODE_SIGNING_REQUIREMENT)
                    {
                    // Its message was dropped unread. The client hears only
                    // that it was refused; why goes to this worker's log.
                    who._refused = true;
                    Stdio.error(String.withFormat("IPC.serve('%s'): refused a client (pid %d): %s\n", s.name.cString(), who.pid(),
                                                  why != (String*)0 ? why.cString() : "it does not meet the requirement"));
                    pointer note = xpc_dictionary_create((u8**)0, (pointer)0, (u64)0);
                    xpc_dictionary_set_bool(note, "refused", true);
                    xpc_connection_send_message(peer, note);
                    xpc_release(note);
                    xpc_connection_cancel(peer);
                    return;
                    }
                if (msg == XPC_ERROR_CONNECTION_INVALID)
                    {
                    idle.enter();
                    if (!who._refused)
                        s._gone(who);
                    s.queue.addBlock(block void(void) { idle.leave(); });
                    idle.clientOut();
                    return;
                    }
                IPCXPC._received(s, peer, msg, who);
            });
            xpc_connection_resume(peer);
        });
        xpc_connection_resume(l);
        IPCIdle.shared().serving();
        }

    // One message from a client.
    static void _received(IPCServed* s, pointer peer, pointer msg, IPCClient* who)
        {
        if (xpc_get_type(msg) != XPC_TYPE_DICTIONARY)
            return;                             // the client went away
        pointer reply = xpc_dictionary_create_reply(msg);
        u64 n = (u64)0;
        u8* b = (u8*)xpc_dictionary_get_data(msg, "x", &n);
        IPCError* why = (IPCError*)0;
        Array* regions = IPCXPC._regions(msg, &why);
        IPCMessage* m = regions == (Array*)0 ? (IPCMessage*)0 : IPCMessage.decode(b, n, regions.count(), &why);
        if (m != (IPCMessage*)0 && m.kind == IPCMessage.hello())
            {
            IPCXPC._answer(peer, reply, IPCMessage.helloAck(), IPC._helloRecord(s.iface));
            return;
            }
        if (m != (IPCMessage*)0 && m.kind != IPCMessage.call())
            why = IPCError.withC(IPCError.decodeFailed(), "IPC: a client sent a message that is not a call");
        if (m == (IPCMessage*)0 || why != (IPCError*)0)
            {
            IPCXPC._answer(peer, reply, IPCMessage.error(), Coder.archive((Object*)why, (u8)0));
            return;
            }
        IPCReplier* r = new IPCReplier();
        r._wantsReply = reply != (pointer)0;
        r._limits = s.limits;
        r._out = block void(Data* d, Error* e) {
            if (e != (Error*)0)
                IPCXPC._answer(peer, reply, IPCMessage.error(), Coder.archive((Object*)IPCError.from(e), (u8)0));
            else
                IPCXPC._answer(peer, reply, IPCMessage.reply(), d);
        };
        u32 method = m.method;
        Data* payload = IPCPayload.limited(IPCXPC._withRegions(m.payload, regions), s.limits);
        IPCIdle* idle = IPCIdle.shared();
        idle.enter();
        s.queue.addBlock(block void(void) {
            IPCDispatch_t^ d = s.iface.dispatch;
            if (d)
                IPC._dispatch(d, s.impl, method, payload, r, who);
            idle.leave();
        });
        }

    // Send the reply a call asked for; nothing when it asked for none.
    static void _answer(pointer peer, pointer reply, u16 kind, Data* payload)
        {
        if (reply == (pointer)0)
            return;
        IPCMessage* out = IPCMessage.make(kind, (u64)0, (u32)0, payload);
        out.descriptors = IPCXPC._attach(reply, payload);
        Data* framed = out.encode();
        xpc_dictionary_set_data(reply, "x", (pointer)framed.bytes(), (u64)framed.length());
        xpc_connection_send_message(peer, reply);
        xpc_release(reply);
        }

    // The SharedBuffers of `payload` beside the message `msg`, under "d", as
    // XPC shared memory; how many. Each sender's buffer is emptied: the
    // region belongs to the message now (an empty buffer goes as a null).
    static u32 _attach(pointer msg, Data* payload)
        {
        Array* bs = IPCPayload.of(payload);
        if (bs == (Array*)0 || bs.count() == (u32)0)
            return (u32)0;
        pointer arr = xpc_array_create_empty();
        u32 n = (u32)0;
        for (u32 i = (u32)0; i < bs.count(); i++)
            {
            SharedBuffer* sb = (SharedBuffer*)bs.get(i);
            pointer v = sb._bytes == (u8*)0 ? xpc_null_create() : xpc_shmem_create((pointer)sb._bytes, sb._size);
            if (v == (pointer)0)
                continue;               // the count then disagrees, and the peer refuses the message
            xpc_array_append_value(arr, v);
            xpc_release(v);
            sb._empty();
            n = n + (u32)1;
            }
        xpc_dictionary_set_value(msg, "d", arr);
        xpc_release(arr);
        return n;
        }

    // The regions that came with `msg`, each a read-only snapshot taken
    // before anything reads it (SharedBuffer._snapshot); 0 with the reason
    // when one is not a region or there are too many.
    static Array* _regions(pointer msg, IPCError** why)
        {
        Array* out = new Array();
        pointer arr = xpc_dictionary_get_value(msg, "d");
        if (arr == (pointer)0)
            return out;
        if (xpc_get_type(arr) != XPC_TYPE_ARRAY || xpc_array_get_count(arr) > (u64)IPCMessage.maxDescriptors())
            {
            *why = IPCError.withC(IPCError.decodeFailed(), "IPC: a message with more regions than allowed, or not a list of them");
            return (Array*)0;
            }
        u64 n = xpc_array_get_count(arr);
        for (u64 i = (u64)0; i < n; i++)
            {
            pointer v = xpc_array_get_value(arr, i);
            if (xpc_get_type(v) == XPC_TYPE_NULL)
                {
                SharedBuffer* e = new SharedBuffer();
                e._readOnly = true;
                out.add((Object*)e);
                continue;
                }
            if (xpc_get_type(v) != XPC_TYPE_SHMEM)
                {
                *why = IPCError.withC(IPCError.decodeFailed(), "IPC: a message carried something that is not a shared region");
                return (Array*)0;
                }
            pointer at = (pointer)0;
            u64 size = xpc_shmem_map(v, (pointer)&at);
            SharedBuffer* sb = SharedBuffer._snapshot((u8*)at, size);
            if (sb._bytes == (u8*)0)
                {
                *why = IPCError.withC(IPCError.decodeFailed(), "IPC: a shared region that could not be mapped");
                return (Array*)0;
                }
            out.add((Object*)sb);
            }
        return out;
        }

    // `d` with the regions that came beside it.
    static Data* _withRegions(Data* d, Array* regions)
        {
        if (regions == (Array*)0 || regions.count() == (u32)0 || d == (Data*)0)
            return d;
        return (Data*)IPCPayload.with(d, regions);
        }

    // ── Install ─────────────────────────────────────────────────────────────

    static bool _nameOK(String* n)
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

    static String* _xml(String* v)
        {
        String* o = new String();
        for (u32 i = (u32)0; i < v.byteLength(); i++)
            {
            u8 c = v.byteAt(i);
            if (c == (u8)'&') o.appendCString("&amp;");
            else if (c == (u8)'<') o.appendCString("&lt;");
            else if (c == (u8)'>') o.appendCString("&gt;");
            else o.appendByte(c);
            }
        return o;
        }

    static String* _domain(void)
        {
        return String.withFormat("gui/%lu", geteuid());
        }

    // launchctl <verb> <a> [<b>]: its exit status, or -1 when it could not
    // be started. A quiet one sends launchctl's error stream to /dev/null,
    // for a step that is retried or whose failure does not matter: what it
    // prints there would otherwise land in the program's own error output,
    // even when a later try succeeds.
    static i32 _launchctl(string verb, String* a, String* b, bool quiet)
        {
        if (!quiet)
            {
            Array* args = new Array();
            args.add((Object*)String.withCString(verb));
            args.add((Object*)a);
            if (b != (String*)0)
                args.add((Object*)b);
            return Process.run(String.withCString("/bin/launchctl"), args);
            }
        pointer* argv = new pointer[5];
        argv[0] = (pointer)"/bin/launchctl";
        argv[1] = (pointer)verb;
        argv[2] = (pointer)a.cString();
        argv[3] = b == (String*)0 ? (pointer)0 : (pointer)b.cString();
        argv[4] = (pointer)0;
        pointer fa = (pointer)0;     // posix_spawn_file_actions_t: one pointer on macOS
        posix_spawn_file_actions_init(&fa);
        posix_spawn_file_actions_addopen(&fa, (i32)2, "/dev/null", (i32)1, (u16)0);   // O_WRONLY
        i32 pid = (i32)0;
        i32 rc = posix_spawnp(&pid, "/bin/launchctl", (pointer)&fa, (pointer)0, (pointer)argv, *_NSGetEnviron());
        posix_spawn_file_actions_destroy(&fa);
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

    // The .app this program runs from, or 0.
    static String* _app(void)
        {
        String* me = IPCXPC.pathOfPid(getpid());
        if (me == (String*)0)
            return (String*)0;
        u32 at = me.byteIndexOf(String.withCString(".app/Contents/MacOS/"));
        return at == String.notFound() ? (String*)0 : me.substringBytes((u32)0, at + (u32)4);
        }

    // The plist the app carries for `name` (from --app-service, or
    // --app-daemon for `daemon`), or 0.
    static String* _appPlist(String* app, String* name, bool daemon)
        {
        if (app == (String*)0)
            return (String*)0;
        String* p = String.withFormat("%s/Contents/Library/%s/%s.plist", app.cString(),
                                      daemon ? "LaunchDaemons" : "LaunchAgents", name.cString());
        return Files.exists(p) ? p : (String*)0;
        }

    // The worker a bundled plist names (BundleProgram, relative to the app).
    static String* _bundleProgram(String* plist, String* app)
        {
        String* t = Files.readText(plist);
        if (t == (String*)0)
            return (String*)0;
        u32 k = t.byteIndexOf(String.withCString("<key>BundleProgram</key>"));
        if (k == String.notFound())
            return (String*)0;
        u32 a = t.byteIndexOf(String.withCString("<string>"), k);
        u32 b = a == String.notFound() ? String.notFound() : t.byteIndexOf(String.withCString("</string>"), a);
        if (b == String.notFound())
            return (String*)0;
        return String.withFormat("%s/%s", app.cString(), t.substringBytes(a + (u32)8, b - a - (u32)8).cString());
        }

    // What IPC.install keeps for `name`: the worker's code directory hash and path.
    static IPCError* _record(String* name, String* exe, String* h)
        {
        String* dir = IPCXPC._recordPath(name);
        Files.createDirectory(dir);
        String* rec = String.withFormat("%s/%s.cdhash", dir.cString(), name.cString());
        if (!Files.writeText(rec, String.withFormat("%s\n", h.cString())))
            return IPCError.with(IPCError.notInstalled(), String.withFormat("IPC.install: cannot write %s", rec.cString()));
        String* recp = String.withFormat("%s/%s.path", dir.cString(), name.cString());
        if (!Files.writeText(recp, String.withFormat("%s\n", exe.cString())))
            return IPCError.with(IPCError.notInstalled(), String.withFormat("IPC.install: cannot write %s", recp.cString()));
        return (IPCError*)0;
        }

    static void _unrecord(String* name)
        {
        String* dir = IPCXPC._recordPath(name);
        unlink(String.withFormat("%s/%s.cdhash", dir.cString(), name.cString()).cString());
        unlink(String.withFormat("%s/%s.path", dir.cString(), name.cString()).cString());
        }

    // Through SMAppService, for a service whose plist the app carries.
    static IPCError* _installBundled(IPCService* a, String* app, String* plist)
        {
        String* exe = IPCXPC._bundleProgram(plist, app);
        String* h = exe == (String*)0 ? (String*)0 : IPCXPC.cdhashOf(exe);
        if (h == (String*)0 || h.byteLength() != (u32)40)
            return IPCError.with(IPCError.notInstalled(),
                String.withFormat("IPC.install: %s names no signed BundleProgram", plist.cString()));
        IPCError* e = IPCXPC._record(a.name, exe, h);
        if (e != (IPCError*)0)
            return e;
        pointer svc = IPCSM.service(a.name, a.isSystem());
        String* why = IPCSM.add(svc);
        // A service that waits for the user's (or the administrator's)
        // approval is refused for now but registered: IPC.status says
        // needsApproval, and installing asks nothing more of anyone.
        if (why != (String*)0 && IPCSM.status(svc) == (i64)2)
            return (IPCError*)0;
        if (why != (String*)0)
            return IPCError.with(IPCError.notInstalled(), String.withFormat("IPC.install: the system did not register '%s': %s",
                                                                           a.name.cString(), why.cString()));
        return (IPCError*)0;
        }

    static IPCError* install(IPCService* a)
        {
        if (!IPCXPC._nameOK(a.name))
            return IPCError.withC(IPCError.notInstalled(), "IPC.install: a name is letters, digits, '.', '-' and '_'");
        String* app = IPCXPC._app();
        String* bundled = IPCXPC._appPlist(app, a.name, a.isSystem());
        if (bundled != (String*)0 && IPCSM.start())
            return IPCXPC._installBundled(a, app, bundled);
        if (a.isSystem())
            return IPCError.with(IPCError.notInstalled(), String.withFormat(
                "IPC.install: a system service is installed from an app built with --app-daemon %s=<worker>, on macOS 13 or later",
                a.name.cString()));
        if (a.executable == (String*)0 || !a.executable.hasPrefix(String.withCString("/")) || !Files.exists(a.executable))
            return IPCError.withC(IPCError.notInstalled(), "IPC.install: the executable must be an absolute path to an existing file");
        String* h = IPCXPC.cdhashOf(a.executable);
        if (h == (String*)0 || h.byteLength() != (u32)40)
            return IPCError.with(IPCError.notInstalled(),
                String.withFormat("IPC.install: %s has no code signature (xcc signs what it links; codesign -s - signs others)", a.executable.cString()));
        String* x = String.withCString("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
            "<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">\n"
            "<plist version=\"1.0\">\n<dict>\n\t<key>Label</key>\n\t<string>");
        x.append(a.name);
        x.appendCString("</string>\n\t<key>ProgramArguments</key>\n\t<array>\n\t\t<string>");
        x.append(IPCXPC._xml(a.executable));
        x.appendCString("</string>\n");
        for (u32 i = (u32)0; i < a.arguments.count(); i++)
            {
            x.appendCString("\t\t<string>");
            x.append(IPCXPC._xml((String*)a.arguments.get(i)));
            x.appendCString("</string>\n");
            }
        x.appendCString("\t</array>\n\t<key>MachServices</key>\n\t<dict>\n\t\t<key>");
        x.append(a.name);
        x.appendCString("</key>\n\t\t<true/>\n\t</dict>\n");
        if (a.restartOnCrash)
            x.appendCString("\t<key>KeepAlive</key>\n\t<dict>\n\t\t<key>Crashed</key>\n\t\t<true/>\n\t</dict>\n");
        x.appendCString("</dict>\n</plist>\n");

        String* plist = IPCXPC._plistPath(a.name);
        String* dir = Platform.home();
        dir.appendCString("/Library/LaunchAgents");
        Files.createDirectory(dir);
        String* svc = String.withFormat("%s/%s", IPCXPC._domain().cString(), a.name.cString());
        if (Files.exists(plist))
            IPCXPC._launchctl("bootout", svc, (String*)0, true);
        if (!Files.writeText(plist, x))
            return IPCError.with(IPCError.notInstalled(), String.withFormat("IPC.install: cannot write %s", plist.cString()));
        IPCError* re = IPCXPC._record(a.name, a.executable, h);
        if (re != (IPCError*)0)
            return re;
        // A bootout finishes in the background: try the bootstrap for a
        // while. Until the last try launchctl is quiet, so a job still being
        // taken down ("Bootstrap failed: 5") prints nothing when a later try
        // loads it; a bootstrap that never succeeds says why once.
        i32 rc = (i32)0;
        for (u32 tries = (u32)0; tries < (u32)20; tries++)
            {
            rc = IPCXPC._launchctl("bootstrap", IPCXPC._domain(), plist, tries < (u32)19);
            if (rc == (i32)0)
                return (IPCError*)0;
            Thread.sleepMs((u32)250);
            }
        return IPCError.with(IPCError.notInstalled(), String.withFormat("IPC.install: launchctl bootstrap %s %s failed (status %d)",
                             IPCXPC._domain().cString(), plist.cString(), rc));
        }

    static IPCError* uninstall(String* name)
        {
        if (!IPCXPC._nameOK(name))
            return IPCError.withC(IPCError.notInstalled(), "IPC.uninstall: a name is letters, digits, '.', '-' and '_'");
        String* app = IPCXPC._app();
        for (u32 d = (u32)0; d < (u32)2; d++)
            {
            bool daemon = d == (u32)1;
            if (IPCXPC._appPlist(app, name, daemon) == (String*)0 || !IPCSM.start())
                continue;
            pointer svc = IPCSM.service(name, daemon);
            i64 st = IPCSM.status(svc);
            if (st != (i64)1 && st != (i64)2)
                continue;
            String* why = IPCSM.remove(svc);
            if (why != (String*)0)
                return IPCError.with(IPCError.notInstalled(), String.withFormat("IPC.uninstall: the system did not unregister '%s': %s",
                                                                               name.cString(), why.cString()));
            IPCXPC._unrecord(name);
            return (IPCError*)0;
            }
        String* plist = IPCXPC._plistPath(name);
        if (!Files.exists(plist))
            return IPCError.with(IPCError.notInstalled(), String.withFormat("IPC.uninstall: '%s' is not installed", name.cString()));
        IPCXPC._launchctl("bootout", String.withFormat("%s/%s", IPCXPC._domain().cString(), name.cString()), (String*)0, false);
        unlink(plist.cString());
        IPCXPC._unrecord(name);
        return (IPCError*)0;
        }

    // What a shell command writes on its standard output, and its status.
    static String* _output(String* cmd, i32* status)
        {
        *status = (i32)-1;
        pointer f = popen(cmd.cString(), "r");
        if (f == (pointer)0)
            return (String*)0;
        String* s = new String();
        u8[1024] buf;
        u64 n = fread(&buf[0], (u64)1, (u64)1024, f);
        while (n > (u64)0)
            {
            s.append(String.withBytes(&buf[0], (u32)n));
            n = fread(&buf[0], (u64)1, (u64)1024, f);
            }
        i32 rc = pclose(f);
        *status = (rc >> (i32)8) & (i32)$FF;
        return s;
        }

    // The value of the first line `<tab>key = value` at the top level of
    // launchctl print's output, or null.
    static String* _field(String* out, string key)
        {
        String* want = String.withFormat("\n\t%s = ", key);
        u32 at = out.byteIndexOf(want);
        if (at == String.notFound())
            return (String*)0;
        u32 from = at + want.byteLength();
        u32 to = from;
        while (to < out.byteLength() && out.byteAt(to) != (u8)10)
            to++;
        return out.substringBytes(from, to - from);
        }

    // notInstalled when IPC.install wrote no launchd job for `name`;
    // needsApproval when the user has turned it off (launchd lists it as
    // disabled, which is what Login Items' switch does); running when launchd
    // has a process for it; else installed.
    // Whether launchd has a process for `name` in `domain`.
    static bool _hasProcess(String* domain, String* name)
        {
        i32 rc = (i32)0;
        String* out = IPCXPC._output(String.withFormat("/bin/launchctl print %s/%s 2>/dev/null", domain.cString(), name.cString()), &rc);
        if (out == (String*)0 || rc != (i32)0)
            return false;
        String* st = IPCXPC._field(out, "state");
        return IPCXPC._field(out, "pid") != (String*)0 || (st != (String*)0 && st.equals(String.withCString("running")));
        }

    static i32 status(String* name)
        {
        if (name == (String*)0 || !IPCXPC._nameOK(name))
            return IPCStatus.notInstalled();
        // A service the app carries, as SMAppService sees it.
        String* app = IPCXPC._app();
        for (u32 d = (u32)0; d < (u32)2; d++)
            {
            bool daemon = d == (u32)1;
            if (IPCXPC._appPlist(app, name, daemon) == (String*)0 || !IPCSM.start())
                continue;
            i64 st = IPCSM.status(IPCSM.service(name, daemon));
            if (st == (i64)2)
                return IPCStatus.needsApproval();
            if (st == (i64)1)
                return IPCXPC._hasProcess(daemon ? String.withCString("system") : IPCXPC._domain(), name)
                       ? IPCStatus.running() : IPCStatus.installed();
            }
        if (!Files.exists(IPCXPC._plistPath(name)))
            return IPCStatus.notInstalled();
        i32 rc = (i32)0;
        String* dis = IPCXPC._output(String.withFormat("/bin/launchctl print-disabled %s 2>/dev/null", IPCXPC._domain().cString()), &rc);
        if (dis != (String*)0 && dis.contains(String.withFormat("\"%s\" => disabled", name.cString())))
            return IPCStatus.needsApproval();
        String* out = IPCXPC._output(String.withFormat("/bin/launchctl print %s/%s 2>/dev/null", IPCXPC._domain().cString(), name.cString()), &rc);
        if (out == (String*)0 || rc != (i32)0)
            return IPCStatus.installed();
        String* st = IPCXPC._field(out, "state");
        String* pid = IPCXPC._field(out, "pid");
        if (pid != (String*)0 || (st != (String*)0 && st.equals(String.withCString("running"))))
            return IPCStatus.running();
        return IPCStatus.installed();
        }

    static bool openApprovalSettings(void)
        {
        if (IPCSM.start())
            {
            IPCSM.openSettings();
            return true;
            }
        Array* args = new Array();
        args.add((Object*)String.withCString("x-apple.systempreferences:com.apple.LoginItems-Settings.extension"));
        return Process.run(String.withCString("/usr/bin/open"), args) == (i32)0;
        }
    }
