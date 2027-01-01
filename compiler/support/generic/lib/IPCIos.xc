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

// IPCIos.xc — IPC's iOS transport: an app extension, over a Unix-domain
// socket in the app group container.
//
// iOS runs no daemons: a worker is the app's app extension, an .appex in the
// app's PlugIns/ that the system starts for its extension point (xcc
// --emit-app --app-extension <name>=<worker>). The extension's executable is
// the worker program; its serve(name) listens when the running bundle's
// Info.plist names XCIPCServiceName `name` (or XC_IPC_SERVE names it). The
// rest of the program serves in-process, as before.
//
// The socket is in the container of the app group the process is entitled to
// (com.apple.security.application-groups, the first group):
// <container>/Library/Application Support/xc-ipc/<name>.sock (directory 0700,
// socket 0600); XC_IPC_DIR overrides the directory. The sandbox lets only the
// group's processes reach that container, and each side checks the other
// from the audit token the kernel gives for the connection
// (LOCAL_PEERTOKEN), through Security's SecTask: the default both ways is
// that the peer is entitled to the same app group. Everything else in the
// wire is the Unix transport's: one IPCMessage per message, its SharedBuffers
// as POSIX shared memory descriptors passed with SCM_RIGHTS.
//
// iOS starts no worker on demand: connect() to a name no worker serves fails
// notInstalled. The extension is installed with its app (IPC.install checks
// it is in PlugIns/).
//
// IPC.xc imports this file on iOS; nothing else should.

#import "IPC.xc"
#import "Socket.xc"
#import "Memory.xc"
#import "Thread.xc"
#import "Files.xc"
#import "Directory.xc"

pointer dlopen(u8* path, i32 mode);
pointer dlsym(pointer handle, u8* sym);
i32 mkdir(u8* path, u32 mode);
i32 chmod(u8* path, u32 mode);
i32 unlink(u8* path);
i32 chdir(u8* path);
u8* getcwd(u8* buf, u64 size);
u32 geteuid(void);

// ── CoreFoundation and Security, looked up once ─────────────────────────────
//
// SecTask is what Security uses to answer for the process an audit token
// names (the entitlement and signing-identifier lookups the system itself
// uses); the calls are found at run time, as IPC's macOS transport finds
// libxpc's.

typedef pointer _xIoTask_t(pointer alloc, u8* token);
typedef pointer _xIoTaskSelf_t(pointer alloc);
typedef pointer _xIoCopyEnt_t(pointer task, pointer key, pointer err);
typedef pointer _xIoCopyId_t(pointer task, pointer err);
typedef pointer _xIoCfStr_t(pointer alloc, u8* cstr, u32 encoding);
typedef u8 _xIoGetStr_t(pointer s, u8* buf, i64 size, u32 encoding);
typedef i64 _xIoCount_t(pointer a);
typedef pointer _xIoAt_t(pointer a, i64 i);
typedef u8 _xIoBool_t(pointer b);
typedef u64 _xIoType_t(pointer o);
typedef u8 _xIoEqual_t(pointer a, pointer b);
typedef void _xIoRelease_t(pointer o);
typedef pointer _xIoName_t(u8* name);
typedef pointer _xIoMsg0_t(pointer obj, pointer sel);
typedef pointer _xIoMsgP_t(pointer obj, pointer sel, pointer a);
typedef u8* _xIoStr_t(pointer obj, pointer sel);

class IPCIosCF
    {
    static pointer _sec;
    static pointer _cf;

    static pointer _secFn(u8* name)
        {
        if (_sec == (pointer)0)
            _sec = dlopen((u8*)"/System/Library/Frameworks/Security.framework/Security", (i32)2);
        return _sec == (pointer)0 ? (pointer)0 : dlsym(_sec, name);
        }

    static pointer _cfFn(u8* name)
        {
        if (_cf == (pointer)0)
            _cf = dlopen((u8*)"/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation", (i32)2);
        return _cf == (pointer)0 ? (pointer)0 : dlsym(_cf, name);
        }

    // A CFString from `s`, or null.
    static pointer cstr(String* s)
        {
        _xIoCfStr_t* mk = (_xIoCfStr_t*)IPCIosCF._cfFn((u8*)"CFStringCreateWithCString");
        if (mk == (_xIoCfStr_t*)0 || s == (String*)0)
            return (pointer)0;
        return mk((pointer)0, s.cString(), (u32)$08000100);       // UTF-8
        }

    // A CFString as a String*, or null; `v` is not released.
    static String* str(pointer v)
        {
        _xIoType_t* type = (_xIoType_t*)IPCIosCF._cfFn((u8*)"CFGetTypeID");
        _xIoType_t* sid = (_xIoType_t*)IPCIosCF._cfFn((u8*)"CFStringGetTypeID");
        _xIoGetStr_t* get = (_xIoGetStr_t*)IPCIosCF._cfFn((u8*)"CFStringGetCString");
        if (type == (_xIoType_t*)0 || sid == (_xIoType_t*)0 || get == (_xIoGetStr_t*)0 || v == (pointer)0)
            return (String*)0;
        if (type(v) != sid(v))
            return (String*)0;
        u8* buf = new u8[1024];
        u8 ok = get(v, buf, (i64)1024, (u32)$08000100);
        String* out = ok != (u8)0 ? String.withCString(buf) : (String*)0;
        __arc_release((pointer)buf);
        return out;
        }

    static bool isBool(pointer v)
        {
        _xIoType_t* type = (_xIoType_t*)IPCIosCF._cfFn((u8*)"CFGetTypeID");
        _xIoType_t* bid = (_xIoType_t*)IPCIosCF._cfFn((u8*)"CFBooleanGetTypeID");
        return type != (_xIoType_t*)0 && bid != (_xIoType_t*)0 && v != (pointer)0 && type(v) == bid(v);
        }

    static bool isArray(pointer v)
        {
        _xIoType_t* type = (_xIoType_t*)IPCIosCF._cfFn((u8*)"CFGetTypeID");
        _xIoType_t* aid = (_xIoType_t*)IPCIosCF._cfFn((u8*)"CFArrayGetTypeID");
        return type != (_xIoType_t*)0 && aid != (_xIoType_t*)0 && v != (pointer)0 && type(v) == aid(v);
        }

    static bool boolValue(pointer v)
        {
        _xIoBool_t* b = (_xIoBool_t*)IPCIosCF._cfFn((u8*)"CFBooleanGetValue");
        return b != (_xIoBool_t*)0 && b(v) != (u8)0;
        }

    // Whether an array (or a single value) holds the string `s`.
    static bool holds(pointer v, String* s)
        {
        if (v == (pointer)0)
            return false;
        pointer key = IPCIosCF.cstr(s);
        _xIoEqual_t* eq = (_xIoEqual_t*)IPCIosCF._cfFn((u8*)"CFEqual");
        _xIoRelease_t* rel = (_xIoRelease_t*)IPCIosCF._cfFn((u8*)"CFRelease");
        if (key == (pointer)0 || eq == (_xIoEqual_t*)0 || rel == (_xIoRelease_t*)0)
            return false;
        bool found = false;
        if (IPCIosCF.isArray(v))
            {
            _xIoCount_t* count = (_xIoCount_t*)IPCIosCF._cfFn((u8*)"CFArrayGetCount");
            _xIoAt_t* at = (_xIoAt_t*)IPCIosCF._cfFn((u8*)"CFArrayGetValueAtIndex");
            if (count != (_xIoCount_t*)0 && at != (_xIoAt_t*)0)
                {
                i64 n = count(v);
                for (i64 i = (i64)0; i < n; i++)
                    if (eq(at(v, i), key) != (u8)0)
                        found = true;
                }
            }
        else if (eq(v, key) != (u8)0)
            found = true;
        rel(key);
        return found;
        }

    // The first string of an array, or the value itself when it is a string.
    static String* firstString(pointer v)
        {
        if (IPCIosCF.isArray(v))
            {
            _xIoCount_t* count = (_xIoCount_t*)IPCIosCF._cfFn((u8*)"CFArrayGetCount");
            _xIoAt_t* at = (_xIoAt_t*)IPCIosCF._cfFn((u8*)"CFArrayGetValueAtIndex");
            if (count == (_xIoCount_t*)0 || at == (_xIoAt_t*)0 || count(v) <= (i64)0)
                return (String*)0;
            return IPCIosCF.str(at(v, (i64)0));
            }
        return IPCIosCF.str(v);
        }

    static void release(pointer v)
        {
        _xIoRelease_t* rel = (_xIoRelease_t*)IPCIosCF._cfFn((u8*)"CFRelease");
        if (rel != (_xIoRelease_t*)0 && v != (pointer)0)
            rel(v);
        }

    static pointer taskForToken(u8* token)
        {
        _xIoTask_t* mk = (_xIoTask_t*)IPCIosCF._secFn((u8*)"SecTaskCreateWithAuditToken");
        return mk == (_xIoTask_t*)0 || token == (u8*)0 ? (pointer)0 : mk((pointer)0, token);
        }

    static pointer selfTask(void)
        {
        _xIoTaskSelf_t* mk = (_xIoTaskSelf_t*)IPCIosCF._secFn((u8*)"SecTaskCreateFromSelf");
        return mk == (_xIoTaskSelf_t*)0 ? (pointer)0 : mk((pointer)0);
        }

    // The task's value for the entitlement `name`: 0 when it has none.
    static pointer entitlement(pointer task, String* name)
        {
        _xIoCopyEnt_t* cv = (_xIoCopyEnt_t*)IPCIosCF._secFn((u8*)"SecTaskCopyValueForEntitlement");
        pointer key = IPCIosCF.cstr(name);
        if (cv == (_xIoCopyEnt_t*)0 || key == (pointer)0 || task == (pointer)0)
            return (pointer)0;
        pointer v = cv(task, key, (pointer)0);
        IPCIosCF.release(key);
        return v;
        }

    // The signing identifier of `task`, or null.
    static String* signingIdentifier(pointer task)
        {
        _xIoCopyId_t* cid = (_xIoCopyId_t*)IPCIosCF._secFn((u8*)"SecTaskCopySigningIdentifier");
        if (cid == (_xIoCopyId_t*)0 || task == (pointer)0)
            return (String*)0;
        pointer id = cid(task, (pointer)0);
        String* out = IPCIosCF.str(id);
        IPCIosCF.release(id);
        return out;
        }
    }

// The Objective-C runtime by name: NSBundle (the running bundle's Info.plist
// and the app's PlugIns) and NSFileManager (the app group's container), as
// IPC's macOS transport reaches SMAppService.
class IPCIosObjc
    {
    static pointer _send;
    static _xIoName_t* _cls;
    static _xIoName_t* _sel;

    static bool start(void)
        {
        if (_send != (pointer)0)
            return true;
        pointer any = (pointer)((i64)0 - (i64)2);       // RTLD_DEFAULT
        _cls = (_xIoName_t*)dlsym(any, (u8*)"objc_getClass");
        _sel = (_xIoName_t*)dlsym(any, (u8*)"sel_registerName");
        _send = dlsym(any, (u8*)"objc_msgSend");
        return _cls != (_xIoName_t*)0 && _sel != (_xIoName_t*)0 && _send != (pointer)0;
        }

    static pointer nsstr(String* s)
        {
        if (!IPCIosObjc.start() || s == (String*)0)
            return (pointer)0;
        return ((_xIoMsgP_t*)_send)(_cls((u8*)"NSString"), _sel((u8*)"stringWithUTF8String:"), (pointer)s.cString());
        }

    static String* utf8(pointer ns)
        {
        if (!IPCIosObjc.start() || ns == (pointer)0)
            return (String*)0;
        u8* c = ((_xIoStr_t*)_send)(ns, _sel((u8*)"UTF8String"));
        return c == (u8*)0 ? (String*)0 : String.withCString(c);
        }

    static pointer mainBundle(void)
        {
        if (!IPCIosObjc.start())
            return (pointer)0;
        return ((_xIoMsg0_t*)_send)(_cls((u8*)"NSBundle"), _sel((u8*)"mainBundle"));
        }

    static pointer bundleAt(String* path)
        {
        if (!IPCIosObjc.start())
            return (pointer)0;
        return ((_xIoMsgP_t*)_send)(_cls((u8*)"NSBundle"), _sel((u8*)"bundleWithPath:"), IPCIosObjc.nsstr(path));
        }

    static String* bundlePath(pointer bundle)
        {
        if (!IPCIosObjc.start() || bundle == (pointer)0)
            return (String*)0;
        return IPCIosObjc.utf8(((_xIoMsg0_t*)_send)(bundle, _sel((u8*)"bundlePath")));
        }

    // The Info.plist string `key` of `bundle`, or null.
    static String* infoString(pointer bundle, String* key)
        {
        if (!IPCIosObjc.start() || bundle == (pointer)0)
            return (String*)0;
        pointer dict = ((_xIoMsg0_t*)_send)(bundle, _sel((u8*)"infoDictionary"));
        if (dict == (pointer)0)
            return (String*)0;
        pointer v = ((_xIoMsgP_t*)_send)(dict, _sel((u8*)"objectForKey:"), IPCIosObjc.nsstr(key));
        return IPCIosObjc.utf8(v);
        }

    // The app group container's path, or null when the process is not
    // entitled to the group (or the system has none for it).
    static String* groupContainer(String* group)
        {
        if (!IPCIosObjc.start())
            return (String*)0;
        pointer fm = ((_xIoMsg0_t*)_send)(_cls((u8*)"NSFileManager"), _sel((u8*)"defaultManager"));
        if (fm == (pointer)0)
            return (String*)0;
        pointer url = ((_xIoMsgP_t*)_send)(fm, _sel((u8*)"containerURLForSecurityApplicationGroupIdentifier:"),
                                           IPCIosObjc.nsstr(group));
        if (url == (pointer)0)
            return (String*)0;
        return IPCIosObjc.utf8(((_xIoMsg0_t*)_send)(url, _sel((u8*)"path")));
        }
    }

// ── Who a peer is ───────────────────────────────────────────────────────────

// The peer at the other end of a connection, from its audit token: what the
// kernel says it runs as, and what the system's code signing says of it.
class IPCIosPeer
    {
    SocketPeer* peer;
    pointer _task;
    bool _taskTried;

    static IPCIosPeer* of(SocketPeer* p)
        {
        IPCIosPeer* u = new IPCIosPeer();
        u.peer = p;
        return u;
        }

    pointer task(void)
        {
        if (!_taskTried)
            {
            _taskTried = true;
            _task = IPCIosCF.taskForToken(peer.auditToken());
            }
        return _task;
        }

    // The value of the entitlement `name`, or 0.
    pointer entitlement(String* name)
        {
        pointer t = task();
        return t == (pointer)0 ? (pointer)0 : IPCIosCF.entitlement(t, name);
        }

    bool hasEntitlement(String* name)
        {
        pointer v = entitlement(name);
        if (v == (pointer)0)
            return false;
        bool on = IPCIosCF.isBool(v) ? IPCIosCF.boolValue(v) : true;
        IPCIosCF.release(v);
        return on;
        }

    bool hasGroup(String* group)
        {
        pointer v = entitlement(String.withCString("com.apple.security.application-groups"));
        if (v == (pointer)0)
            return false;
        bool on = IPCIosCF.holds(v, group);
        IPCIosCF.release(v);
        return on;
        }

    // The entitlement as a string, or null.
    String* entitlementString(String* name)
        {
        pointer v = entitlement(name);
        if (v == (pointer)0)
            return (String*)0;
        String* s = IPCIosCF.str(v);
        IPCIosCF.release(v);
        return s;
        }

    // Why the peer does not meet `r`, or null when it does. "appGroup" is
    // the default: the peer is entitled to the app group the socket is in.
    String* why(IPCRequirement* r)
        {
        String* what = r.kind();
        if (what.equals(String.withCString("none")))
            return (String*)0;
        if (what.equals(String.withCString("appGroup")))
            return hasGroup(r.value()) ? (String*)0
                 : String.withCString("it is not entitled to this app's app group");
        if (what.equals(String.withCString("sameUser")))
            return peer.uid() == geteuid() ? (String*)0 : String.withCString("it runs as another user");
        if (what.equals(String.withCString("entitlement")))
            return hasEntitlement(r.value()) ? (String*)0
                 : String.withFormat("it does not have the entitlement %s", r.value().cString());
        if (what.equals(String.withCString("signingIdentity")))
            {
            if (task() == (pointer)0)
                return String.withCString("the system does not say what it is signed as");
            String* id = IPCIosCF.signingIdentifier(task());
            if (id == (String*)0)
                return String.withCString("it carries no signing identifier");
            return id.equals(r.value()) ? (String*)0
                 : String.withFormat("it is signed as %s, not %s", id.cString(), r.value().cString());
            }
        if (what.equals(String.withCString("team")))
            {
            String* team = entitlementString(String.withCString("com.apple.developer.team-identifier"));
            if (team == (String*)0)
                return String.withCString("it carries no team identifier (it is not signed by a development team)");
            return team.equals(r.value()) ? (String*)0
                 : String.withFormat("its team is %s, not %s", team.cString(), r.value().cString());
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
        return String.withFormat("IPCRequirement.%s is not available on iOS", what.cString());
        }

    void dealloc(void)
        {
        if (_taskTried && _task != (pointer)0)
            IPCIosCF.release(_task);
        _task = (pointer)0;
        _taskTried = true;
        }
    }

// ── Framing ─────────────────────────────────────────────────────────────────

// One message to or from a socket, its SharedBuffers as shared memory
// descriptors beside it (SCM_RIGHTS).
class IPCIosWire
    {
    // 0 when it went, 1 when the connection has gone, 2 when there are more
    // buffers than a message carries, 3 when no shared object could be made
    // for one: nothing is sent then.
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
        Data* framed = m.encode();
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
            ? "IPC: a SharedBuffer could not be sent: no shared memory object could be made"
            : "IPC: a message carries at most 64 SharedBuffers on iOS");
        }

    // The descriptors that came with a message, as read-only SharedBuffers;
    // null with `why` when one cannot be mapped (all closed).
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
                why[0] = IPCError.withC(IPCError.decodeFailed(), "IPC: a SharedBuffer that cannot be mapped");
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
        u32 have = (u32)0;
        i32 fds[64];                    // IPCMessage.maxDescriptors()
        u32 nf = (u32)0;
        if (!s.waitReadable((i32)-1))
            return (IPCMessage*)0;
        // The descriptors of the message's SharedBuffers come with its first
        // bytes: SCM_RIGHTS travels beside the start of the send.
        i32 got = s.readWithFds(&h[0], IPCMessage.headerBytes(), &fds[0], IPCMessage.maxDescriptors(), &nf);
        if (got <= (i32)0)
            return (IPCMessage*)0;
        have = (u32)got;
        if (have < IPCMessage.headerBytes() && !s.readExact(&h[have], IPCMessage.headerBytes() - have, (i32)-1))
            {
            for (u32 i = (u32)0; i < nf; i++)
                _socket_closeFd((i64)fds[i]);
            return (IPCMessage*)0;
            }
        u64 n = IPCMessage._get(&h[0], (u32)20, (u32)4);
        u32 cap = limits != (CoderLimits*)0 ? limits.maxBytes : (u32)16777216;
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
            Array* regions = IPCIosWire._regions(&fds[0], nf, why);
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
class IPCIosWait
    {
    u64 id;
    IPCPending* p;
    bool hello;
    }

class IPCIosTransport : IPCTransport
    {
    IPCConnection* _owner;
    String* _name;
    IPCRequirement* _req;
    Socket* _sock;
    Mutex* _wl;         // one writer at a time
    Array* _waits;      // IPCIosWait, under the connection's lock
    u64 _nextId;
    bool _closed;       // this side closed it
    bool _stale;        // the worker went away: the next call connects again
    bool _helloDone;
    IPCError* _refused;

    // Connects and checks the worker; null with c failed when it cannot.
    static IPCIosTransport* open(IPCConnection* c, String* name, IPCRequirement* req)
        {
        IPCIosTransport* t = new IPCIosTransport();
        t._owner = c;
        t._name = name;
        t._req = req;
        t._wl = new Mutex();
        t._waits = new Array();
        IPCError* e = t._connect();
        if (e != (IPCError*)0)
            {
            c._fail(e);
            return (IPCIosTransport*)0;
            }
        return t;
        }

    // A connection to the worker, checked; the reason when there is none.
    IPCError* _connect(void)
        {
        String* dir = IPCIos.socketDir();
        if (dir == (String*)0)
            return IPCError.withC(IPCError.notInstalled(),
                "IPC: this program is not in an app group (com.apple.security.application-groups); an iOS worker is reached through its app group's container");
        String* base = dir.deletingLastPathComponent();
        String* rel = String.withFormat("%s/%s.sock", dir.lastPathComponent().cString(), _name.cString());
        Socket* s = (Socket*)0;
        try
            {
            s = IPCIosDir.connect(base, rel);
            }
        catch (SocketError e)
            {
            return IPC._nothingServes(_name);
            }
        // Who the worker is: the kernel's audit token of the listener, the
        // worker itself on iOS.
        SocketPeer* who = s.peer();
        if (who == (SocketPeer*)0)
            {
            s.close();
            return IPCError.withC(IPCError.authenticationFailed(), "IPC: the system does not say who the worker is");
            }
        String* why = IPCIosPeer.of(who).why(_req);
        if (why != (String*)0)
            {
            s.close();
            return IPCError.with(IPCError.authenticationFailed(), String.withFormat("IPC: the worker fails the requirement: %s", why.cString()));
            }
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
        IPCHello* hello = IPCIos.helloFrom(h.result);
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
        IPCIosWait* w = (IPCIosWait*)0;
        if (p.hasDone || p.wake != (Sem*)0)
            {
            c._lock.lock();
            _nextId = _nextId + (u64)1;
            id = _nextId;
            w = new IPCIosWait();
            w.id = id;
            w.p = p;
            w.hello = hello;
            _waits.add((Object*)w);
            c._lock.unlock();
            }
        i32 rc = IPCIosWire.put(_sock, _wl, kind, id, p.method, payload);
        if (rc != (i32)0)
            {
            if (w != (IPCIosWait*)0)
                _drop(w);
            c._replied(p, (Data*)0, (Error*)(rc >= (i32)2 ? IPCIosWire._cannotSend(rc)
                                                         : IPCError.withC(IPCError.interrupted(), "IPC: the worker went away")));
            }
        }

    void _drop(IPCIosWait* w)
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

    IPCIosWait* _take(u64 id)
        {
        IPCIosWait* found = (IPCIosWait*)0;
        _owner._lock.lock();
        for (u32 i = (u32)0; i < _waits.count(); i++)
            {
            IPCIosWait* w = (IPCIosWait*)_waits.get(i);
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
        Socket* s = _sock;
        while (true)
            {
            IPCError* why = (IPCError*)0;
            IPCMessage* m = IPCIosWire.take(s, _owner._limits, &why);
            if (m == (IPCMessage*)0)
                break;
            if (m.callId == (u64)0)
                {
                // The worker's only unasked message: it refused this program.
                if (m.kind == IPCMessage.error())
                    _refused = IPCError.from((Error*)_ipc_errorFrom(m.payload));
                continue;
                }
            IPCIosWait* w = _take(m.callId);
            if (w == (IPCIosWait*)0)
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
            _owner._replied(((IPCIosWait*)left.get(i)).p, (Data*)0, (Error*)e);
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

// A socket call in a long directory: sockaddr_un holds 104 bytes of path, and
// the app group container's path is longer than that in the simulator (and
// can be anywhere). With the working directory in the directory itself the
// socket is named by a relative path of a few bytes; the switch is under one
// lock, so two threads do not see each other's directory.
class IPCIosDir
    {
    static Mutex* _lock;

    static Mutex* lockOf(void)
        {
        if (_lock == (Mutex*)0)
            _lock = new Mutex();
        return _lock;
        }

    static bool fits(String* base, String* rel)
        {
        return base.byteLength() + (u32)1 + rel.byteLength() < (u32)103;
        }

    static Socket* connect(String* base, String* rel) throws
        {
        if (IPCIosDir.fits(base, rel))
            return Socket.connectUnix(String.withFormat("%s/%s", base.cString(), rel.cString()));
        Mutex* l = IPCIosDir.lockOf();
        l.lock();
        u8 saved[1024];
        bool back = getcwd(saved, (u64)1024) != (u8*)0;
        bool entered = chdir(base.cString()) == (i32)0;
        Socket* s = (Socket*)0;
        SocketError* bad = (SocketError*)0;
        if (entered)
            {
            try
                {
                s = Socket.connectUnix(rel);
                }
            catch (SocketError e)
                {
                bad = e;
                }
            }
        if (back)
            chdir(saved);
        l.unlock();
        if (!entered)
            throw new SocketError(String.withFormat("cannot enter the socket directory %s", base.cString()));
        if (bad != (SocketError*)0)
            throw bad;
        return s;
        }

    static Socket* listen(String* base, String* rel) throws
        {
        if (IPCIosDir.fits(base, rel))
            return Socket.listenUnix(String.withFormat("%s/%s", base.cString(), rel.cString()));
        Mutex* l = IPCIosDir.lockOf();
        l.lock();
        u8 saved[1024];
        bool back = getcwd(saved, (u64)1024) != (u8*)0;
        bool entered = chdir(base.cString()) == (i32)0;
        Socket* s = (Socket*)0;
        SocketError* bad = (SocketError*)0;
        if (entered)
            {
            try
                {
                s = Socket.listenUnix(rel);
                }
            catch (SocketError e)
                {
                bad = e;
                }
            }
        if (back)
            chdir(saved);
        l.unlock();
        if (!entered)
            throw new SocketError(String.withFormat("cannot enter the socket directory %s", base.cString()));
        if (bad != (SocketError*)0)
            throw bad;
        return s;
        }

    static void unlink(String* base, String* rel)
        {
        if (IPCIosDir.fits(base, rel))
            {
            String* p = String.withFormat("%s/%s", base.cString(), rel.cString());
            unlink(p.cString());
            return;
            }
        Mutex* l = IPCIosDir.lockOf();
        l.lock();
        u8 saved[1024];
        bool back = getcwd(saved, (u64)1024) != (u8*)0;
        if (chdir(base.cString()) == (i32)0)
            unlink(rel.cString());
        if (back)
            chdir(saved);
        l.unlock();
        }
    }

// What IPCIos._listener found: the socket, or why there is none.
class IPCIosListen
    {
    Socket* sock;
    String* why;
    }

class IPCIos
    {
    static String* _group;
    static bool _groupTried;

    // ── Paths ───────────────────────────────────────────────────────────

    // The app group this process is entitled to: the first of
    // com.apple.security.application-groups, or null.
    static String* group(void)
        {
        if (_groupTried)
            return _group;
        _groupTried = true;
        pointer task = IPCIosCF.selfTask();
        if (task == (pointer)0)
            return (String*)0;
        pointer v = IPCIosCF.entitlement(task, String.withCString("com.apple.security.application-groups"));
        IPCIosCF.release(task);
        if (v == (pointer)0)
            return (String*)0;
        _group = IPCIosCF.firstString(v);
        IPCIosCF.release(v);
        return _group;
        }

    // Where the sockets are: $XC_IPC_DIR when set, else xc-ipc in the app
    // group's container. Null when there is neither.
    static String* socketDir(void)
        {
        String* o = Platform.env(String.withCString("XC_IPC_DIR"));
        if (o.byteLength() > (u32)0)
            return o;
        String* g = IPCIos.group();
        if (g == (String*)0)
            return (String*)0;
        String* c = IPCIosObjc.groupContainer(g);
        if (c == (String*)0 || c.byteLength() == (u32)0)
            return (String*)0;
        return c.appendingPathComponent(String.withCString("Library/Application Support/xc-ipc"));
    }

    // A name is letters, digits, '.', '-' and '_', at most 90 bytes: it
    // becomes a file name in a relative socket path.
    static bool nameOK(String* n)
        {
        if (n == (String*)0 || n.byteLength() == (u32)0 || n.byteLength() > (u32)90)
            return false;
        for (u32 i = (u32)0; i < n.byteLength(); i = i + (u32)1)
            {
            u8 c = n.byteAt(i);
            bool ok = (c >= (u8)'a' && c <= (u8)'z') || (c >= (u8)'A' && c <= (u8)'Z')
                   || (c >= (u8)'0' && c <= (u8)'9') || c == (u8)'.' || c == (u8)'-' || c == (u8)'_';
            if (!ok)
                return false;
            }
        return true;
        }

    // A directory for this app group's sockets: made 0700.
    static String* _ownDir(String* dir)
        {
        if (dir == (String*)0 || dir.byteLength() == (u32)0)
            return String.withCString("no socket directory");
        u8* c = dir.cString();
        u32 n = dir.byteLength();
        for (u32 i = (u32)1; i <= n; i = i + (u32)1)
            {
            if (i < n && c[i] != (u8)'/')
                continue;
            String* pre = dir.substringBytes((u32)0, i);
            mkdir(pre.cString(), (u32)0x1C0);
            }
        chmod(dir.cString(), (u32)0x1C0);
        return Files.exists(dir) ? (String*)0 : String.withFormat("cannot make the socket directory %s", dir.cString());
        }

    static IPCHello* helloFrom(Data* d)
        {
        Set* allowed = new Set();
        allowed.add((Hashable*)String.withCString("IPCHello"));
        try
            {
            Object* o = Coder.unarchiveStrict(d, allowed, (CoderLimits*)0);
            IPCHello* h = (IPCHello* ?)o;
            if (h != (IPCHello*)0)
                return h;
            }
        catch (CoderError e)
            {
            }
        return (IPCHello*)0;
        }

    // The requirement a worker puts on its clients by default, and a client
    // on its worker: the same app group, or (with none) the same user.
    static IPCRequirement* defaultRequirement(void)
        {
        String* g = IPCIos.group();
        return g != (String*)0 ? IPCRequirement.make("appGroup", g) : IPCRequirement.sameUser();
        }

    // ── The client ──────────────────────────────────────────────────────

    static void connect(IPCConnection* c, String* name, IPCRequirement* worker)
        {
        if (!IPCIos.nameOK(name))
            {
            c._fail(IPCError.withC(IPCError.notInstalled(), "IPC: a name is letters, digits, '.', '-' and '_', at most 90 bytes"));
            return;
            }
        IPCRequirement* q = worker != (IPCRequirement*)0 ? worker : IPCIos.defaultRequirement();
        IPCIosTransport* t = IPCIosTransport.open(c, name, q);
        if (t == (IPCIosTransport*)0)
            return;
        c._transport = (IPCTransport*)t;
        c._handshake();
        t._helloDone = true;
        }

    // Whether `name` is answered on its socket.
    static i32 status(String* name)
        {
        if (!IPCIos.nameOK(name))
            return IPCStatus.notInstalled();
        String* dir = IPCIos.socketDir();
        if (dir == (String*)0)
            return IPCStatus.notInstalled();
        String* base = dir.deletingLastPathComponent();
        String* rel = String.withFormat("%s/%s.sock", dir.lastPathComponent().cString(), name.cString());
        try
            {
            Socket* s = IPCIosDir.connect(base, rel);
            s.close();
            return IPCStatus.running();
            }
        catch (SocketError e)
            {
            return IPCStatus.notInstalled();
            }
        }

    // ── Install ─────────────────────────────────────────────────────────

    // The app's own PlugIns/ carries the extension serving `name`: it is
    // installed with the app, which is all installing one means on iOS.
    static IPCError* install(IPCService* a)
        {
        if (a == (IPCService*)0 || a.name == (String*)0 || !IPCIos.nameOK(a.name))
            return IPCError.withC(IPCError.notInstalled(), "IPC.install: a name is letters, digits, '.', '-' and '_'");
        pointer mb = IPCIosObjc.mainBundle();
        String* path = mb == (pointer)0 ? (String*)0 : IPCIosObjc.bundlePath(mb);
        if (path == (String*)0)
            return IPCError.withC(IPCError.notInstalled(), "IPC.install: this program is not in an app bundle");
        String* plug = path.appendingPathComponent(String.withCString("PlugIns"));
        Array* entries = Directory.list(plug);
        if (entries != (Array*)0)
            for (u32 i = (u32)0; i < entries.count(); i = i + (u32)1)
                {
                DirEntry* e = (DirEntry*)entries.get(i);
                if (!e.name.hasSuffix(String.withCString(".appex")))
                    continue;
                pointer b = IPCIosObjc.bundleAt(plug.appendingPathComponent(e.name));
                String* svc = b == (pointer)0 ? (String*)0 : IPCIosObjc.infoString(b, String.withCString("XCIPCServiceName"));
                if (svc != (String*)0 && svc.equals(a.name))
                    return (IPCError*)0;
                }
        return IPCError.with(IPCError.notInstalled(), String.withFormat(
            "IPC.install: no app extension in this app's PlugIns serves '%s'; build the app with --emit-app --app-extension",
            a.name.cString()));
        }

    static IPCError* uninstall(String* name)
        {
        return IPCError.withC(IPCError.notInstalled(),
            "IPC.uninstall: an app extension is installed and removed with its app; there is nothing to uninstall");
        }

    // ── The worker ──────────────────────────────────────────────────────

    // Whether this process is the app extension serving `name`: the
    // appex's Info.plist names it (XCIPCServiceName), or XC_IPC_SERVE does.
    static bool _isWorkerFor(String* name)
        {
        if (Platform.env(String.withCString("XC_IPC_SERVE")).equals(name))
            return true;
        pointer mb = IPCIosObjc.mainBundle();
        String* svc = mb == (pointer)0 ? (String*)0 : IPCIosObjc.infoString(mb, String.withCString("XCIPCServiceName"));
        return svc != (String*)0 && svc.equals(name);
        }

    // The socket to serve `name` on, or none (the reason when there is one).
    static IPCIosListen* _listener(String* name)
        {
        IPCIosListen* r = new IPCIosListen();
        if (!IPCIos._isWorkerFor(name))
            return r;
        String* dir = IPCIos.socketDir();
        if (dir == (String*)0)
            {
            r.why = String.withCString("this program has no app group container (it needs com.apple.security.application-groups)");
            return r;
            }
        r.why = IPCIos._ownDir(dir);
        if (r.why != (String*)0)
            return r;
        String* base = dir.deletingLastPathComponent();
        String* rel = String.withFormat("%s/%s.sock", dir.lastPathComponent().cString(), name.cString());
        // A socket file nobody answers at is a dead worker's: take its place.
        try
            {
            Socket* probe = IPCIosDir.connect(base, rel);
            probe.close();
            r.why = String.withFormat("another worker serves at %s/%s", dir.cString(), name.cString());
            return r;
            }
        catch (SocketError e)
            {
            IPCIosDir.unlink(base, rel);
            }
        try
            {
            r.sock = IPCIosDir.listen(base, rel);
            }
        catch (SocketError e)
            {
            r.why = String.withString(e.message());
            }
        return r;
        }

    static void serve(IPCServed* s, IPCRequirement* clients)
        {
        if (!IPCIos.nameOK(s.name))
            {
            if (IPCIos._isWorkerFor(s.name))
                Stdio.error(String.withFormat("IPC.serve('%s'): a name is letters, digits, '.', '-' and '_', at most 90 bytes; serving no one\n", s.name.cString()));
            return;
            }
        if (!IPCIos._isWorkerFor(s.name))
            return;                     // serves in this process only
        IPCIosListen* got = IPCIos._listener(s.name);
        if (got.sock == (Socket*)0)
            {
            if (got.why != (String*)0)
                Stdio.error(String.withFormat("IPC.serve('%s'): %s; serving no one\n", s.name.cString(), got.why.cString()));
            return;
            }
        IPCIosServer* srv = new IPCIosServer();
        srv.svc = s;
        srv.listener = got.sock;
        srv.req = clients != (IPCRequirement*)0 ? clients : IPCIos.defaultRequirement();
        Thread* th = Thread.spawn(&srv.run);
        th.detach();
        IPCIdle.shared().serving();
        }
    }

// A worker's listener: each client checked, then read on a thread of its own.
class IPCIosServer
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
            IPCIosClient* k = new IPCIosClient();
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
class IPCIosClient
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
        String* why = IPCIosPeer.of(sp).why(req);
        if (why != (String*)0)
            {
            // The client hears only that it was refused; why goes to this
            // worker's error stream.
            Stdio.error(String.withFormat("IPC.serve('%s'): refused a client (pid %d): %s\n", svc.name.cString(), sp.pid(), why.cString()));
            IPCError* e = IPCError.withC(IPCError.authenticationFailed(),
                                         "IPC: the worker refused this program: it does not meet the worker's requirement");
            IPCIosWire.put(sock, wl, IPCMessage.error(), (u64)0, (u32)0, Coder.archive((Object*)e, (u8)0));
            sock.close();
            return;
            }
        IPCClient* who = IPCClient.make(sp.pid(), sp.uid());
        IPCIdle* idle = IPCIdle.shared();
        idle.clientIn();
        while (true)
            {
            IPCError* bad = (IPCError*)0;
            IPCMessage* m = IPCIosWire.take(sock, svc.limits, &bad);
            if (m == (IPCMessage*)0)
                break;
            if (bad != (IPCError*)0)
                {
                if (m.callId != (u64)0)
                    IPCIosWire.put(sock, wl, IPCMessage.error(), m.callId, (u32)0, Coder.archive((Object*)bad, (u8)0));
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
            IPCIosWire.put(s, lock, IPCMessage.helloAck(), id, (u32)0, IPC._helloRecord(svc.iface));
            return;
            }
        if (m.kind != IPCMessage.call())
            {
            IPCError* e = IPCError.withC(IPCError.decodeFailed(), "IPC: a client sent a message that is not a call");
            if (id != (u64)0)
                IPCIosWire.put(s, lock, IPCMessage.error(), id, (u32)0, Coder.archive((Object*)e, (u8)0));
            return;
            }
        IPCReplier* r = new IPCReplier();
        r._wantsReply = id != (u64)0;
        r._limits = svc.limits;
        r._out = block void(Data* d, Error* e) {
            if (e != (Error*)0)
                IPCIosWire.put(s, lock, IPCMessage.error(), id, (u32)0, Coder.archive((Object*)IPCError.from(e), (u8)0));
            else
                {
                i32 rc = IPCIosWire.put(s, lock, IPCMessage.reply(), id, (u32)0, d);
                if (rc >= (i32)2)
                    IPCIosWire.put(s, lock, IPCMessage.error(), id, (u32)0, Coder.archive((Object*)IPCIosWire._cannotSend(rc), (u8)0));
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
