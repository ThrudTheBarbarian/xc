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

typedef IPCInterface* IPCPluginIface_t(String* name);
typedef Object* IPCPluginMake_t(String* name);

Array* _ipc_plugin_live;    // the open sessions: a handle names one of these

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
        if (_ipc_plugin_live == (Array*)0)
            _ipc_plugin_live = new Array();
        _ipc_plugin_live.add((Object*)s);
        return (pointer)s;
        }

    // One message from the host: a call on the protocol `h` was opened for.
    // Decoded, queued on the session's queue, dispatched; the reply goes back
    // through the host's table (so a call returns before its answer).
    static void call(pointer h, u8* msg, u32 n, xcplugin1_region_t* regions, u32 nregions, u64 callId)
        {
        IPCPluginSide* s = _at(h);
        if (s == (IPCPluginSide*)0)
            return;
        if (s.closed)
            {
            _sendError(s.host, callId, IPCError.withC(IPCError.invalidated(), "IPC: the plugin is closed"));
            return;
            }
        IPCError* why = (IPCError*)0;
        IPCMessage* m = IPCMessage.decode(msg, (u64)n, nregions, &why);
        if (m == (IPCMessage*)0)
            {
            _dropRegions(regions, nregions);
            _sendError(s.host, callId, why != (IPCError*)0 ? why
                                        : IPCError.withC(IPCError.decodeFailed(), "IPC: not an IPC message"));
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
    // invalidated. The handle is dropped once the queue has drained.
    static void close(pointer h)
        {
        IPCPluginSide* s = _at(h);
        if (s == (IPCPluginSide*)0 || s.closed)
            return;
        s.closed = true;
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
                return;
                }
        }

    // xcplugin1_free: bytes this image handed out (the hello, a reply).
    static void freeBytes(pointer p)
        {
        if (p != (pointer)0)
            free(p);
        }
    }
