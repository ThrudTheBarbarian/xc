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

// IPCPluginHost.xc — the host's side of the in-process boundary (plugin-abi.md
// §4, #1860): the protocols a host program provides to plugins
// (Plugin.provide(iface, impl)), the host table each open is given, and
// IPCPluginTransport, the IPCTransport behind Plugin.open(iface) that drives
// the image's xcplugin1_open, xcplugin1_call and xcplugin1_close.
//
// The bytes either way are IPC's wire message (ipc.md §4.3). The caller keeps
// the bytes it passes in (xcplugin1_call, host.call) and frees them once the
// call returns; bytes the image hands out through host.reply or helloOut are
// freed through xcplugin1_free. Regions move to the receiver, which protects
// them read-only (SharedBuffer._fromRegion).
//
// IPC.xc imports this file after IPCPlugin.xc.

class IPCPluginTransport;
class IPCPluginHostSession;

class IPCPluginService : Object
    {
    IPCInterface* iface;
    Object* impl;
    OperationQueue* queue;      // the protocol's calls run here, one at a time
    CoderLimits* limits;
    }

Array* _ipc_plugin_services;    // IPCPluginService: the host's by-protocol provides
Array* _ipc_plugin_sessions;    // IPCPluginHostSession: kept for the run (ctx names one)

class IPCPluginHosts
    {
    // Plugin.provide(iface, impl): this program serves `iface` with `impl` to
    // the plugins it opens. (The static tables of
    // Plugin.provide(proto, major, minor, table) stay for shared-state ones.)
    static void add(IPCInterface* iface, Object* impl)
        {
        if (iface == (IPCInterface*)0 || impl == (Object*)0)
            return;
        if (_ipc_plugin_services == (Array*)0)
            _ipc_plugin_services = new Array();
        for (u32 i = (u32)0; i < _ipc_plugin_services.count(); i++)
            if (((IPCPluginService*)_ipc_plugin_services.get(i)).iface.name.equals(iface.name))
                {
                _ipc_plugin_services.removeAt(i);
                break;
                }
        IPCPluginService* s = new IPCPluginService();
        s.iface = iface;
        s.impl = impl;
        s.queue = OperationQueue.serial();
        s.limits = new CoderLimits();
        _ipc_plugin_services.add((Object*)s);
        }

    // What this program provides by that name, or null: Plugin.load checks a
    // by-protocol plugin's requires against it.
    static IPCInterface* interfaceNamed(String* name)
        {
        if (name == (String*)0 || _ipc_plugin_services == (Array*)0)
            return (IPCInterface*)0;
        for (u32 i = (u32)0; i < _ipc_plugin_services.count(); i++)
            if (((IPCPluginService*)_ipc_plugin_services.get(i)).iface.name.equals(name))
                return ((IPCPluginService*)_ipc_plugin_services.get(i)).iface;
        return (IPCInterface*)0;
        }

    // What a call from the plugin names: the message has the method index and
    // payload of an :ipc call, and the payload's archive names its args record
    // `_XtIPC_<P>_<m>_Args`; the protocol is the one whose method at that
    // index gives the record the payload holds. Null when none does.
    static IPCPluginService* serviceFor(IPCMessage* m)
        {
        if (m == (IPCMessage*)0 || m.payload == (Data*)0 || _ipc_plugin_services == (Array*)0)
            return (IPCPluginService*)0;
        for (u32 i = (u32)0; i < _ipc_plugin_services.count(); i++)
            {
            IPCPluginService* s = (IPCPluginService*)_ipc_plugin_services.get(i);
            if (m.method >= s.iface.methods.count())
                continue;
            String* cls = String.withFormat("{\"$class\":\"_XtIPC_%s_%s_Args\"", s.iface.name.cString(),
                                            ((String*)s.iface.methods.get(m.method)).cString());
            u8* b = m.payload.bytes();
            u32 n = m.payload.length();
            u32 cn = cls.byteLength();
            if (b == (u8*)0 || cn == (u32)0 || cn > n)
                continue;
            u8* c = cls.cString();
            for (u32 at = (u32)0; at + cn <= n; at++)
                {
                u32 k = (u32)0;
                while (k < cn && b[at + k] == c[k])
                    k = k + (u32)1;
                if (k == cn)
                    return s;
                }
            }
        return (IPCPluginService*)0;
        }
    }

// One open of one protocol: the image's handle and entry points, and the host
// table the image was given (ctx is this session).
class IPCPluginHostSession : Object
    {
    pointer handle;
    weak : IPCPluginTransport* transport;
    IPCPluginCall_t* callEntry;     // the image's xcplugin1_call
    IPCPluginClose_t* closeEntry;   // its xcplugin1_close
    IPCPluginFree_t* freeEntry;     // its xcplugin1_free
    xcplugin1_host_t table;

    // host.reply(ctx, callId, msg, n, regions, nregions): the image's answer
    // to a call this program made through the transport. The bytes were the
    // image's; they are freed with its xcplugin1_free once read.
    static void _reply(pointer ctx, u64 callId, u8* msg, u32 n, xcplugin1_region_t* regions, u32 nregions)
        {
        IPCPluginHostSession* s = (IPCPluginHostSession*)(Object*)ctx;
        if (s == (IPCPluginHostSession*)0)
            return;
        if (s.transport != (IPCPluginTransport*)0)
            s.transport._onReply(callId, msg, n, regions, nregions);
        if (s.freeEntry != (IPCPluginFree_t*)0 && msg != (u8*)0)
            s.freeEntry(msg);
        }

    // host.call(ctx, msg, n, regions, nregions, callId): a call the image
    // makes to a protocol this program provides (Plugin.host). Decoded and
    // dispatched on that protocol's queue; the answer goes back through the
    // image's xcplugin1_call. The bytes are the image's: it frees them.
    static void _call(pointer ctx, u8* msg, u32 n, xcplugin1_region_t* regions, u32 nregions, u64 callId)
        {
        IPCPluginHostSession* s = (IPCPluginHostSession*)(Object*)ctx;
        if (s == (IPCPluginHostSession*)0)
            return;
        s._dispatch(msg, n, regions, nregions, callId);
        }

    // host.free(p): frees bytes this program allocated and handed the image.
    static void _free(pointer p)
        {
        if (p != (pointer)0)
            free(p);
        }

    void _dispatch(u8* msg, u32 n, xcplugin1_region_t* regions, u32 nregions, u64 callId)
        {
        IPCError* why = (IPCError*)0;
        IPCMessage* m = IPCMessage.decode(msg, (u64)n, nregions, &why);
        if (m == (IPCMessage*)0)
            {
            _ipc_plugin_dropRegions(regions, nregions);
            _sendError(callId, why != (IPCError*)0 ? why
                                    : IPCError.withC(IPCError.decodeFailed(), "IPC: not an IPC message"));
            return;
            }
        if (m.kind != IPCMessage.call())
            {
            _ipc_plugin_dropRegions(regions, nregions);
            _sendError(callId, IPCError.withC(IPCError.decodeFailed(), "IPC: a message that is not a call"));
            return;
            }
        IPCPluginService* svc = IPCPluginHosts.serviceFor(m);
        if (svc == (IPCPluginService*)0)
            {
            _ipc_plugin_dropRegions(regions, nregions);
            _sendError(callId, IPCError.withC(IPCError.unsupportedMethod(),
                        "IPC: no protocol this program provides matches the call"));
            return;
            }
        Array* bs = new Array();
        for (u32 i = (u32)0; i < nregions; i++)
            {
            SharedBuffer* b = SharedBuffer._fromRegion(regions[i].base, regions[i].size, regions[i].length);
            if (b == (SharedBuffer*)0)
                {
                _ipc_plugin_dropRegions(&regions[i + (u32)1], nregions - i - (u32)1);
                _sendError(callId, IPCError.withC(IPCError.decodeFailed(), "IPC: a region that is not one"));
                return;
                }
            bs.add((Object*)b);
            }
        Data* payload = m.payload;
        if (bs.count() > (u32)0)
            payload = (Data*)IPCPayload.with(m.payload, bs);
        payload = IPCPayload.limited(payload, svc.limits);
        u32 method = m.method;
        IPCReplier* r = new IPCReplier();
        r._wantsReply = callId != (u64)0;
        r._limits = svc.limits;
        IPCPluginHostSession* me = self;
        r._out = block void(Data* d, Error* e) { me._answer(callId, d, e); };
        svc.queue.addBlock(block void(void) {
            IPCDispatch_t^ d = svc.iface.dispatch;
            if (d)
                IPC._dispatch(d, svc.impl, method, payload, r, (IPCClient*)0);
        });
        }

    // The implementation's answer to the image's call: a reply message with
    // its regions, or an error message, back through xcplugin1_call. The
    // bytes are this program's; it frees them once the call returns.
    void _answer(u64 callId, Data* d, Error* e)
        {
        if (e != (Error*)0)
            {
            _sendError(callId, IPCError.from(e));
            return;
            }
        Array* bs = IPCPayload.of(d);
        u32 nb = bs == (Array*)0 ? (u32)0 : bs.count();
        if (nb > IPCMessage.maxDescriptors())
            {
            _sendError(callId, IPCError.withC(IPCError.tooLarge(),
                        "IPC: a message carries at most 64 SharedBuffers"));
            return;
            }
        xcplugin1_region_t regs[64];        // IPCMessage.maxDescriptors()
        for (u32 i = (u32)0; i < nb; i++)
            regs[i].base = ((SharedBuffer*)bs.get(i))._takeRegion(&regs[i].size, &regs[i].length);
        IPCMessage* m = IPCMessage.make(IPCMessage.reply(), callId, (u32)0, d);
        m.descriptors = nb;
        Data* framed = m.encode();
        u8* p = (u8*)malloc((u64)framed.length());
        if (p == (u8*)0)
            {
            for (u32 i = (u32)0; i < nb; i++)
                if (regs[i].base != (u8*)0)
                    SharedBuffer._unmap(regs[i].base, regs[i].size);
            _sendError(callId, IPCError.withC(IPCError.noReply(), "IPC: the reply could not be made"));
            return;
            }
        memcpy((pointer)p, (pointer)framed.bytes(), (u64)framed.length());
        IPCPluginCall_t* back = callEntry;
        if (back != (IPCPluginCall_t*)0 && handle != (pointer)0)
            {
            back(handle, p, framed.length(), nb > (u32)0 ? &regs[0] : (xcplugin1_region_t*)0, nb, callId);
            if (Data._isSecret(framed))
                Memory.wipe((pointer)p, (u64)framed.length());
            free((pointer)p);
            }
        }

    void _sendError(u64 callId, IPCError* e)
        {
        if (callId == (u64)0 || callEntry == (IPCPluginCall_t*)0 || handle == (pointer)0)
            return;
        Data* d = Coder.archive((Object*)e, (u8)0);
        IPCMessage* m = IPCMessage.make(IPCMessage.error(), callId, (u32)0, d);
        Data* framed = m.encode();
        u8* p = (u8*)malloc((u64)framed.length());
        if (p == (u8*)0)
            return;
        memcpy((pointer)p, (pointer)framed.bytes(), (u64)framed.length());
        callEntry(handle, p, framed.length(), (xcplugin1_region_t*)0, (u32)0, callId);
        free((pointer)p);
        }
    }

// The transport behind Plugin.open(iface): a call goes in through the
// image's xcplugin1_call and its answer comes back through host.reply, on
// whatever thread the image answers.
class IPCPluginTransport : IPCTransport
    {
    IPCConnection* _owner;
    IPCPluginOpen_t* _open;
    IPCPluginCall_t* _call;         // xcplugin1_call
    IPCPluginClose_t* _close;       // xcplugin1_close
    IPCPluginFree_t* _free;         // xcplugin1_free
    pointer _handle;
    IPCPluginHostSession* _sess;
    Mutex* _lock;
    Array* _waits;                  // IPCPluginWait: calls made to the image, under _lock
    u64 _nextId;
    bool _closed;

    // Opens `iface` on the image whose entry points are given: the host's
    // hello goes in, the image's hello comes back and is accepted (its
    // version and method hashes); a mismatch fails c. Null when it failed (c
    // says why).
    static IPCPluginTransport* open(IPCConnection* c, IPCInterface* iface, IPCPluginOpen_t* openFn,
                                    IPCPluginCall_t* callFn, IPCPluginClose_t* closeFn, IPCPluginFree_t* freeFn)
        {
        IPCPluginTransport* t = new IPCPluginTransport();
        t._owner = c;
        t._open = openFn;
        t._call = callFn;
        t._close = closeFn;
        t._free = freeFn;
        t._lock = new Mutex();
        t._waits = new Array();
        if (openFn == (IPCPluginOpen_t*)0 || callFn == (IPCPluginCall_t*)0 || closeFn == (IPCPluginClose_t*)0
            || freeFn == (IPCPluginFree_t*)0)
            {
            c._fail(IPCError.withC(IPCError.notInstalled(),
                   "IPC: the plugin does not export the xcplugin1 boundary entry points"));
            return (IPCPluginTransport*)0;
            }
        IPCPluginHostSession* s = new IPCPluginHostSession();
        s.callEntry = callFn;
        s.closeEntry = closeFn;
        s.freeEntry = freeFn;
        s.transport = t;
        s.table.ctx = (pointer)s;
        s.table.reply = &IPCPluginHostSession._reply;
        s.table.call = &IPCPluginHostSession._call;
        s.table.free = &IPCPluginHostSession._free;
        t._sess = s;
        if (_ipc_plugin_sessions == (Array*)0)
            _ipc_plugin_sessions = new Array();
        _ipc_plugin_sessions.add((Object*)s);
        Data* hello = Coder.archive((Object*)IPCHello.of(iface), (u8)0);
        u8* hb = (u8*)malloc((u64)hello.length());
        if (hb == (u8*)0)
            {
            c._fail(IPCError.withC(IPCError.noReply(), "IPC: the hello could not be made"));
            return (IPCPluginTransport*)0;
            }
        memcpy((pointer)hb, (pointer)hello.bytes(), (u64)hello.length());
        u8* out = (u8*)0;
        u32 outN = (u32)0;
        pointer h = openFn(hb, hello.length(), &s.table, &out, &outN);
        free((pointer)hb);
        t._handle = h;
        s.handle = h;
        IPCHello* ph = (IPCHello*)0;
        if (out != (u8*)0 && outN > (u32)0)
            {
            Set* allowed = new Set();
            allowed.add((Hashable*)String.withCString("IPCHello"));
            try
                {
                ph = (IPCHello* ?)Coder.unarchiveStrict(Data.withBytes(out, (i64)outN), allowed, (CoderLimits*)0);
                }
            catch (CoderError e)
                {
                ph = (IPCHello*)0;
                }
            }
        if (out != (u8*)0)
            freeFn(out);
        if (ph != (IPCHello*)0)
            {
            c._accept(ph);
            if (c._invalid)
                return (IPCPluginTransport*)0;
            }
        else
            {
            String* why = out != (u8*)0 ? String.withCString("IPC: the plugin's hello is not one")
                                        : String.withCString("IPC: the plugin gave no hello");
            c._fail(IPCError.with(IPCError.decodeFailed(), why));
            return (IPCPluginTransport*)0;
            }
        if (h == (pointer)0)
            {
            c._fail(IPCError.with(IPCError.decodeFailed(),
                   String.withFormat("IPC: the plugin did not open the protocol %s", iface.name.cString())));
            return (IPCPluginTransport*)0;
            }
        return t;
        }

    void close(void)
        {
        if (_closed)
            return;
        _closed = true;
        if (_close != (IPCPluginClose_t*)0 && _handle != (pointer)0)
            _close(_handle);
        }

    void send(IPCConnection* c, IPCPending* p, u16 kind, Data* payload)
        {
        if (_closed || _handle == (pointer)0 || _call == (IPCPluginCall_t*)0 || kind != IPCMessage.call())
            {
            c._replied(p, (Data*)0, (Error*)IPCError.withC(IPCError.invalidated(), "IPC: the plugin is closed"));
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
        xcplugin1_region_t regs[64];        // IPCMessage.maxDescriptors()
        for (u32 i = (u32)0; i < nb; i++)
            regs[i].base = ((SharedBuffer*)bs.get(i))._takeRegion(&regs[i].size, &regs[i].length);
        u64 id = (u64)0;
        if (p.hasDone || p.wake != (Sem*)0)
            {
            _lock.lock();
            _nextId = _nextId + (u64)1;
            id = _nextId;
            IPCPluginWait* w = new IPCPluginWait();
            w.id = id;
            w.c = c;
            w.p = p;
            _waits.add((Object*)w);
            _lock.unlock();
            }
        IPCMessage* m = IPCMessage.make(IPCMessage.call(), id, p.method, payload);
        m.descriptors = nb;
        Data* framed = m.encode();
        u8* b = (u8*)malloc((u64)framed.length());
        if (b == (u8*)0)
            {
            _ipc_plugin_dropRegions(nb > (u32)0 ? &regs[0] : (xcplugin1_region_t*)0, nb);
            if (id != (u64)0)
                _take(id);
            c._replied(p, (Data*)0, (Error*)IPCError.withC(IPCError.noReply(), "IPC: the call could not be sent"));
            return;
            }
        memcpy((pointer)b, (pointer)framed.bytes(), (u64)framed.length());
        _call(_handle, b, framed.length(), nb > (u32)0 ? &regs[0] : (xcplugin1_region_t*)0, nb, id);
        if (p.secret)
            Memory.wipe((pointer)b, (u64)framed.length());
        free((pointer)b);
        }

    IPCPluginWait* _take(u64 id)
        {
        IPCPluginWait* found = (IPCPluginWait*)0;
        _lock.lock();
        for (u32 i = (u32)0; i < _waits.count(); i++)
            if (((IPCPluginWait*)_waits.get(i)).id == id)
                {
                found = (IPCPluginWait*)_waits.get(i);
                _waits.removeAt(i);
                break;
                }
        _lock.unlock();
        return found;
        }

    // The image's answer (host.reply), delivered to the call it names.
    void _onReply(u64 callId, u8* msg, u32 n, xcplugin1_region_t* regions, u32 nregions)
        {
        IPCPluginWait* w = self._take(callId);
        IPCError* why = (IPCError*)0;
        IPCMessage* m = IPCMessage.decode(msg, (u64)n, nregions, &why);
        if (m == (IPCMessage*)0)
            {
            _ipc_plugin_dropRegions(regions, nregions);
            if (w != (IPCPluginWait*)0)
                _owner._replied(w.p, (Data*)0, (Error*)(why != (IPCError*)0 ? why
                                        : IPCError.withC(IPCError.decodeFailed(), "IPC: not an IPC message")));
            return;
            }
        if (w == (IPCPluginWait*)0)
            {
            _ipc_plugin_dropRegions(regions, nregions);     // a call that timed out
            return;
            }
        if (m.kind == IPCMessage.error())
            {
            _ipc_plugin_dropRegions(regions, nregions);
            _owner._replied(w.p, (Data*)0, (Error*)_ipc_errorFrom(m.payload));
            return;
            }
        if (m.kind != IPCMessage.reply())
            {
            _ipc_plugin_dropRegions(regions, nregions);
            _owner._replied(w.p, (Data*)0, (Error*)IPCError.withC(IPCError.decodeFailed(),
                "IPC: the plugin answered with the wrong kind of message"));
            return;
            }
        Array* bs = new Array();
        for (u32 i = (u32)0; i < nregions; i++)
            {
            SharedBuffer* b = SharedBuffer._fromRegion(regions[i].base, regions[i].size, regions[i].length);
            if (b == (SharedBuffer*)0)
                {
                _ipc_plugin_dropRegions(&regions[i + (u32)1], nregions - i - (u32)1);
                _owner._replied(w.p, (Data*)0, (Error*)IPCError.withC(IPCError.decodeFailed(), "IPC: a region that is not one"));
                return;
                }
            bs.add((Object*)b);
            }
        Data* payload = m.payload;
        if (bs.count() > (u32)0)
            payload = (Data*)IPCPayload.with(m.payload, bs);
        _owner._replied(w.p, payload, (Error*)0);
        }
    }
