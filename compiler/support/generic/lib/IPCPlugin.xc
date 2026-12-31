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

// IPCPlugin.xc — the plugin's side of the in-process boundary (plugin-abi.md
// §4, #1860). The compiler writes `xcplugin1_open`, `xcplugin1_call`,
// `xcplugin1_close` and `xcplugin1_free` into a by-protocol bundle image
// (`xcc --bundle`); they call this. The host's side is the loader and
// IPCPluginTransport (Plugin.open/host).
//
// The bytes of a call and of a reply are IPC's wire message (ipc.md §4.3):
// the same header, codec and strict decoding. SharedBuffer regions travel
// beside them as xcplugin1_region_t, which move: the receiver owns the pages
// and protects them read-only (SharedBuffer._fromRegion). Each side frees
// only what it allocated: the host frees the hello and reply bytes this
// image hands out through `xcplugin1_free`.
//
// IPC.xc imports this file; nothing else should.

pointer malloc(u64 n);
void free(pointer p);
pointer memcpy(pointer dst, pointer src, u64 n);

// The region of a SharedBuffer given to the other image: system pages, their
// size and the bytes the sender asked for.
struct xcplugin1_region_t { u8* base; u64 size; u64 length; }

typedef void IPCPluginReply_t(pointer ctx, u64 callId, u8* msg, u32 n, xcplugin1_region_t* regions, u32 nregions);
typedef void IPCPluginCall_t(pointer ctx, u8* msg, u32 n, xcplugin1_region_t* regions, u32 nregions, u64 callId);
typedef void IPCPluginFree_t(pointer p);

// The host's table, passed at open: `ctx` is the host's, the rest are its
// functions. reply answers a call this image dispatched; call makes one to a
// host protocol (the plugin's Plugin.host proxy); free frees bytes the host
// handed this image.
struct xcplugin1_host_t
    {
    pointer ctx;
    IPCPluginReply_t* reply;
    IPCPluginCall_t* call;
    IPCPluginFree_t* free;
    }

// The image's entry points, as the host resolves them (xcplugin1_call has the
// signature of IPCPluginCall_t: the handle takes the place of ctx).
typedef pointer IPCPluginOpen_t(u8* hello, u32 n, xcplugin1_host_t* host, u8** helloOut, u32* helloOutN);
typedef void IPCPluginClose_t(pointer h);

// Regions of a message that arrived, unmapped without being read (the
// message was refused, or no call is waiting for it).
void _ipc_plugin_dropRegions(xcplugin1_region_t* regions, u32 n)
    {
    for (u32 i = (u32)0; i < n; i++)
        if (regions[i].base != (u8*)0)
            SharedBuffer._unmap(regions[i].base, regions[i].size);
    }

typedef IPCInterface* IPCPluginIface_t(String* name);
typedef Object* IPCPluginMake_t(String* name);

Array* _ipc_plugin_live;    // the open sessions: a handle names one of these
// What the image wants done when its last session closes (plugin-abi.md §3):
// a plain plugin's par runtime stops its threads here. Hooks stay registered
// (the image is not unmapped, and a new open may use them again).
Array* _ipc_plugin_closeHooks;
class IPCPluginCloseHook : Object
    {
    callback cb void(void);
    }
void _xtc_plugin_on_close(callback cb void(void))
    {
    if (_ipc_plugin_closeHooks == (Array*)0)
        _ipc_plugin_closeHooks = new Array();
    IPCPluginCloseHook* h = new IPCPluginCloseHook();
    h.cb = cb;
    _ipc_plugin_closeHooks.add((Object*)h);
    }

// ── Calls this image makes to the host (Plugin.host) ────────────────────────
//
// A host protocol is called through the host table's `call`; the host answers
// by calling the image's xcplugin1_call with a reply or error message, which
// carries the callId the call went out with. The waits are kept here, by id,
// whatever thread the host answers on.

class IPCPluginWait : Object
    {
    u64 id;
    IPCConnection* c;
    IPCPending* p;
    }

class IPCPluginCalls
    {
    static Array* _waits;
    static Mutex* _lock;
    static u64 _nextId;

    static Mutex* _mutex(void)
        {
        if (_lock == (Mutex*)0)
            _lock = new Mutex();
        return _lock;
        }

    // The id for a new call, with its wait registered under it.
    static u64 add(IPCConnection* c, IPCPending* p)
        {
        Mutex* m = IPCPluginCalls._mutex();
        m.lock();
        if (_waits == (Array*)0)
            _waits = new Array();
        _nextId = _nextId + (u64)1;
        IPCPluginWait* w = new IPCPluginWait();
        w.id = _nextId;
        w.c = c;
        w.p = p;
        _waits.add((Object*)w);
        u64 id = _nextId;
        m.unlock();
        return id;
        }

    static IPCPluginWait* take(u64 id)
        {
        if (_waits == (Array*)0)
            return (IPCPluginWait*)0;
        Mutex* m = IPCPluginCalls._mutex();
        m.lock();
        IPCPluginWait* found = (IPCPluginWait*)0;
        for (u32 i = (u32)0; i < _waits.count(); i++)
            if (((IPCPluginWait*)_waits.get(i)).id == id)
                {
                found = (IPCPluginWait*)_waits.get(i);
                _waits.removeAt(i);
                break;
                }
        m.unlock();
        return found;
        }

    // A reply or error message from the host for the call `m.callId`: the
    // pending call's connection gets it. Regions that came with a reply move
    // to its payload; an error message has none (any are dropped).
    static void deliver(IPCMessage* m, xcplugin1_region_t* regions, u32 nregions)
        {
        IPCPluginWait* w = IPCPluginCalls.take(m.callId);
        if (w == (IPCPluginWait*)0)
            {
            _ipc_plugin_dropRegions(regions, nregions);
            return;
            }
        if (m.kind == IPCMessage.error())
            {
            _ipc_plugin_dropRegions(regions, nregions);
            w.c._replied(w.p, (Data*)0, (Error*)_ipc_errorFrom(m.payload));
            return;
            }
        Array* bs = new Array();
        for (u32 i = (u32)0; i < nregions; i++)
            {
            SharedBuffer* b = SharedBuffer._fromRegion(regions[i].base, regions[i].size, regions[i].length);
            if (b == (SharedBuffer*)0)
                {
                _ipc_plugin_dropRegions(&regions[i + (u32)1], nregions - i - (u32)1);
                w.c._replied(w.p, (Data*)0, (Error*)IPCError.withC(IPCError.decodeFailed(), "IPC: a region that is not one"));
                return;
                }
            bs.add((Object*)b);
            }
        Data* payload = m.payload;
        if (bs.count() > (u32)0)
            payload = (Data*)IPCPayload.with(m.payload, bs);
        w.c._replied(w.p, payload, (Error*)0);
        }

    // Every call still waiting fails with `e` (the image was closed under it).
    static void failAll(IPCError* e)
        {
        if (_waits == (Array*)0)
            return;
        Mutex* m = IPCPluginCalls._mutex();
        m.lock();
        Array* left = _waits;
        _waits = new Array();
        m.unlock();
        for (u32 i = (u32)0; i < left.count(); i++)
            ((IPCPluginWait*)left.get(i)).c._replied(((IPCPluginWait*)left.get(i)).p, (Data*)0, (Error*)e);
        }
    }

// The IPCTransport behind Plugin.host(iface): one of the host's protocols,
// called through the host table (call). The host's answer comes back through
// xcplugin1_call and is delivered to the wait by callId (IPCPluginCalls).
// The bytes go out as an IPC message; the caller keeps them, as the host
// reads them during the call and never keeps them.
class IPCPluginHostTransport : IPCTransport
    {
    pointer _ctx;
    IPCPluginCall_t* _call;
    bool _closed;

    void close(void)
        {
        _closed = true;
        }

    void send(IPCConnection* c, IPCPending* p, u16 kind, Data* payload)
        {
        if (_closed || _call == (IPCPluginCall_t*)0 || kind != IPCMessage.call())
            {
            c._replied(p, (Data*)0, (Error*)IPCError.withC(IPCError.invalidated(),
                        "IPC: the host is not there to call"));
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
            id = IPCPluginCalls.add(c, p);
        IPCMessage* m = IPCMessage.make(IPCMessage.call(), id, p.method, payload);
        m.descriptors = nb;
        Data* framed = m.encode();
        u8* b = (u8*)malloc((u64)framed.length());
        if (b == (u8*)0)
            {
            _ipc_plugin_dropRegions(nb > (u32)0 ? &regs[0] : (xcplugin1_region_t*)0, nb);
            if (id != (u64)0)
                IPCPluginCalls.take(id);
            c._replied(p, (Data*)0, (Error*)IPCError.withC(IPCError.noReply(), "IPC: the call could not be sent"));
            return;
            }
        memcpy((pointer)b, (pointer)framed.bytes(), (u64)framed.length());
        _call(_ctx, b, framed.length(), nb > (u32)0 ? &regs[0] : (xcplugin1_region_t*)0, nb, id);
        if (p.secret)
            Memory.wipe((pointer)b, (u64)framed.length());
        free((pointer)b);
        }
    }

// One open of one of this image's protocols: what the host asked for, an
// implementation of it, and the queue its calls run on.
class IPCPluginSide
    {
    IPCInterface* iface;
    Object* impl;
    OperationQueue* queue;
    CoderLimits* limits;
    xcplugin1_host_t* host;
    bool closed;

    // The host table the first open was given: what Plugin.host(iface) sends
    // through (the host's ctx and call). Cleared when the last session drops.
    static xcplugin1_host_t* _host;

    static IPCPluginSide* _at(pointer h)
        {
        if (h == (pointer)0 || _ipc_plugin_live == (Array*)0)
            return (IPCPluginSide*)0;
        for (u32 i = (u32)0; i < _ipc_plugin_live.count(); i++)
            if ((pointer)_ipc_plugin_live.get(i) == h)
                return (IPCPluginSide*)_ipc_plugin_live.get(i);
        return (IPCPluginSide*)0;
        }

    // xcplugin1_open: the host's hello for the protocol it wants, `ifaceFor`
    // and `make` the image's (generated) lookup of the protocol and a new
    // implementation of it. The handle, or 0; the plugin's hello is left in
    // helloOut/helloOutN for the host to free (also when the major versions
    // differ: it names the version this image has).
    static pointer open(u8* hello, u32 n, xcplugin1_host_t* host, u8** helloOut, u32* helloOutN,
                        IPCPluginIface_t* ifaceFor, IPCPluginMake_t* make)
        {
        if (helloOut != (u8**)0)
            helloOut[0] = (u8*)0;
        if (helloOutN != (u32*)0)
            helloOutN[0] = (u32)0;
        if (hello == (u8*)0 || n == (u32)0 || host == (xcplugin1_host_t*)0
            || ifaceFor == (IPCPluginIface_t*)0 || make == (IPCPluginMake_t*)0)
            return (pointer)0;
        IPCPluginReply_t* reply = host.reply;
        if (reply == (IPCPluginReply_t*)0)
            return (pointer)0;
        Set* allowed = new Set();
        allowed.add((Hashable*)String.withCString("IPCHello"));
        IPCHello* h = (IPCHello*)0;
        try
            {
            h = (IPCHello* ?)Coder.unarchiveStrict(Data.withBytes(hello, (i64)n), allowed, (CoderLimits*)0);
            }
        catch (CoderError e)
            {
            return (pointer)0;
            }
        if (h == (IPCHello*)0)
            return (pointer)0;
        IPCInterface* iface = ifaceFor(h.name);
        if (iface == (IPCInterface*)0)
            return (pointer)0;
        Data* phello = Coder.archive((Object*)IPCHello.of(iface), (u8)0);
        if (phello != (Data*)0 && phello.length() > (u32)0)
            {
            u8* p = (u8*)malloc((u64)phello.length());
            if (p == (u8*)0)
                return (pointer)0;
            memcpy((pointer)p, (pointer)phello.bytes(), (u64)phello.length());
            if (helloOut != (u8**)0)
                helloOut[0] = p;
            if (helloOutN != (u32*)0)
                helloOutN[0] = phello.length();
            }
        if (h.major != iface.major)
            return (pointer)0;
        Object* impl = make(h.name);
        if (impl == (Object*)0)
            return (pointer)0;
        IPCPluginSide* s = new IPCPluginSide();
        s.iface = iface;
        s.impl = impl;
        s.queue = OperationQueue.serial();
        s.limits = new CoderLimits();
        s.host = host;
        s.closed = false;
        if (IPCPluginSide._host == (xcplugin1_host_t*)0)
            IPCPluginSide._host = host;
        if (_ipc_plugin_live == (Array*)0)
            _ipc_plugin_live = new Array();
        _ipc_plugin_live.add((Object*)s);
        return (pointer)s;
        }

    // One message from the host: a call on the protocol `h` was opened for,
    // or the host's answer (a reply or error message) to a call this image
    // made through Plugin.host. A call is decoded, queued on the session's
    // queue and dispatched; its reply goes back through the host's table (so
    // a call returns before its answer). An answer goes to the wait its
    // callId names (IPCPluginCalls).
    static void call(pointer h, u8* msg, u32 n, xcplugin1_region_t* regions, u32 nregions, u64 callId)
        {
        IPCPluginSide* s = _at(h);
        if (s == (IPCPluginSide*)0)
            return;
        IPCError* why = (IPCError*)0;
        IPCMessage* m = IPCMessage.decode(msg, (u64)n, nregions, &why);
        if (m == (IPCMessage*)0)
            {
            _dropRegions(regions, nregions);
            _sendError(s.host, callId, why != (IPCError*)0 ? why
                                        : IPCError.withC(IPCError.decodeFailed(), "IPC: not an IPC message"));
            return;
            }
        if (m.kind == IPCMessage.reply() || m.kind == IPCMessage.error())
            {
            IPCPluginCalls.deliver(m, regions, nregions);
            return;
            }
        if (s.closed)
            {
            _dropRegions(regions, nregions);
            _sendError(s.host, callId, IPCError.withC(IPCError.invalidated(), "IPC: the plugin is closed"));
            return;
            }
        if (m.kind != IPCMessage.call())
            {
            _dropRegions(regions, nregions);
            _sendError(s.host, callId, IPCError.withC(IPCError.decodeFailed(), "IPC: a message that is not a call"));
            return;
            }
        Array* bs = new Array();
        for (u32 i = (u32)0; i < nregions; i++)
            {
            xcplugin1_region_t* rg = &regions[i];
            SharedBuffer* b = SharedBuffer._fromRegion(rg.base, rg.size, rg.length);
            if (b == (SharedBuffer*)0)
                {
                _dropRegions(&regions[i + (u32)1], nregions - i - (u32)1);
                _sendError(s.host, callId, IPCError.withC(IPCError.decodeFailed(), "IPC: a region that is not one"));
                return;
                }
            bs.add((Object*)b);
            }
        if (bs.count() > (u32)0)
            m.payload = (Data*)IPCPayload.with(m.payload, bs);
        Data* payload = IPCPayload.limited(m.payload, s.limits);
        u32 method = m.method;
        IPCReplier* r = new IPCReplier();
        r._wantsReply = callId != (u64)0;
        r._limits = s.limits;
        r._out = block void(Data* d, Error* e) { IPCPluginSide._answer(s, callId, d, e); };
        IPCPluginSide* sv = s;
        sv.queue.addBlock(block void(void) {
            if (sv.closed)
                {
                r.fail(IPCError.withC(IPCError.invalidated(), "IPC: the plugin is closed"));
                return;
                }
            IPCDispatch_t^ d = sv.iface.dispatch;
            if (d)
                IPC._dispatch(d, sv.impl, method, payload, r, (IPCClient*)0);
        });
        }

    // A call's answer, from the implementation's replier: a reply message,
    // or an error message.
    static void _answer(IPCPluginSide* s, u64 callId, Data* d, Error* e)
        {
        if (s.closed)
            {
            _sendError(s.host, callId, IPCError.withC(IPCError.invalidated(), "IPC: the plugin is closed"));
            return;
            }
        if (e != (Error*)0)
            {
            _sendError(s.host, callId, IPCError.from(e));
            return;
            }
        Array* bs = IPCPayload.of(d);
        u32 nb = bs == (Array*)0 ? (u32)0 : bs.count();
        if (nb > IPCMessage.maxDescriptors())
            {
            _sendError(s.host, callId, IPCError.withC(IPCError.tooLarge(),
                        "IPC: a message carries at most 64 SharedBuffers"));
            return;
            }
        xcplugin1_region_t regs[64];        // IPCMessage.maxDescriptors()
        for (u32 i = (u32)0; i < nb; i++)
            {
            SharedBuffer* b = (SharedBuffer*)bs.get(i);
            regs[i].base = b._takeRegion(&regs[i].size, &regs[i].length);
            }
        IPCMessage* m = IPCMessage.make(IPCMessage.reply(), callId, (u32)0, d);
        m.descriptors = nb;
        Data* framed = m.encode();
        u8* p = (u8*)malloc((u64)framed.length());
        if (p == (u8*)0)
            {
            for (u32 i = (u32)0; i < nb; i++)
                if (regs[i].base != (u8*)0)
                    SharedBuffer._unmap(regs[i].base, regs[i].size);
            _sendError(s.host, callId, IPCError.withC(IPCError.noReply(), "IPC: the reply could not be made"));
            return;
            }
        memcpy((pointer)p, (pointer)framed.bytes(), (u64)framed.length());
        IPCPluginReply_t* rep = s.host.reply;
        if (rep == (IPCPluginReply_t*)0)
            return;
        rep(s.host.ctx, callId, p, framed.length(), nb > (u32)0 ? &regs[0] : (xcplugin1_region_t*)0, nb);
        }

    // An error message for `callId`, through the host's table.
    static void _sendError(xcplugin1_host_t* host, u64 callId, IPCError* e)
        {
        if (callId == (u64)0 || host == (xcplugin1_host_t*)0)
            return;
        IPCPluginReply_t* rep = host.reply;
        if (rep == (IPCPluginReply_t*)0)
            return;
        Data* d = Coder.archive((Object*)e, (u8)0);
        IPCMessage* m = IPCMessage.make(IPCMessage.error(), callId, (u32)0, d);
        Data* framed = m.encode();
        u8* p = (u8*)malloc((u64)framed.length());
        if (p == (u8*)0)
            return;
        memcpy((pointer)p, (pointer)framed.bytes(), (u64)framed.length());
        rep(host.ctx, callId, p, framed.length(), (xcplugin1_region_t*)0, (u32)0);
        }

    static void _dropRegions(xcplugin1_region_t* regions, u32 n)
        {
        for (u32 i = (u32)0; i < n; i++)
            if (regions[i].base != (u8*)0)
                SharedBuffer._unmap(regions[i].base, regions[i].size);
        }

    // xcplugin1_close: no more calls are accepted; those queued are answered
    // invalidated without running, and a call already running answers
    // invalidated. A call this image made to the host and still waiting fails
    // invalidated too. The handle is dropped once the queue has drained.
    static void close(pointer h)
        {
        IPCPluginSide* s = _at(h);
        if (s == (IPCPluginSide*)0 || s.closed)
            return;
        s.closed = true;
        IPCPluginCalls.failAll(IPCError.withC(IPCError.invalidated(), "IPC: the plugin is closed"));
        IPCPluginSide* me = s;
        s.queue.addBlock(block void(void) { IPCPluginSide._drop(me); });
        }

    static void _drop(IPCPluginSide* s)
        {
        if (_ipc_plugin_live == (Array*)0)
            return;
        for (u32 i = (u32)0; i < _ipc_plugin_live.count(); i++)
            if (_ipc_plugin_live.get(i) == (Object*)s)
                {
                _ipc_plugin_live.removeAt(i);
                if (_ipc_plugin_live.count() == (u32)0)
                    {
                    IPCPluginSide._host = (xcplugin1_host_t*)0;
#if XTC_PLUGIN_PLAIN
                    // This image's session queue worker returns once this
                    // drop (its running operation) ends.
                    s.queue.stop();
#endif
                    if (_ipc_plugin_closeHooks != (Array*)0)
                        {
                        Array* hs = _ipc_plugin_closeHooks;
                        for (u32 k = (u32)0; k < hs.count(); k++)
                            {
                            callback cb void(void) = ((IPCPluginCloseHook*)hs.get(k)).cb;
                            if (cb)
                                cb();
                            }
                        }
                    }
                return;
                }
        }

    // Plugin.host(iface): a proxy for a protocol the host provides, sent
    // through the host table's call and answered through xcplugin1_call.
    static IPCProxy* host(IPCInterface* iface)
        {
        if (iface == (IPCInterface*)0)
            return (IPCProxy*)0;
        IPCConnection* c = new IPCConnection();
        c._iface = iface;
        c._lock = new Mutex();
        c._defaultTimeout = (u32)30000;
        c._limits = new CoderLimits();
        c._peerMajor = iface.major;
        c._peerHashes = new Array();
        IPCPluginHostTransport* t = new IPCPluginHostTransport();
        xcplugin1_host_t* h = IPCPluginSide._host;
        if (h != (xcplugin1_host_t*)0)
            {
            t._ctx = h.ctx;
            t._call = h.call;
            }
        else
            t._closed = true;
        c._transport = (IPCTransport*)t;
        IPCMakeProxy_t^ mk = iface.makeProxy;
        if (!mk)
            return (IPCProxy*)0;
        if (h != (xcplugin1_host_t*)0)
            c._accept(IPCHello.of(iface));
        else
            c._fail(IPCError.withC(IPCError.notInstalled(),
                   "IPC: Plugin.host: this image was not opened by a host"));
        return mk(c);
        }

    // xcplugin1_free: bytes this image handed out (the hello, a reply).
    static void freeBytes(pointer p)
        {
        if (p != (pointer)0)
            free(p);
        }
    }
