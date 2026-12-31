// PluginRunner.xc — the plugin runner (#1860, plugin-abi.md §9): a small,
// protocol-agnostic xc program the host starts beside its plugins. One runs
// per open: the host passes it one end of a socket pair (--fd) on macOS and
// Linux, or the name of a message-mode named pipe (--pipe) on Windows, and
// the path of the verified copy in the private store (the bundle directory
// and the image's file inside it, from the manifest). It verifies the copy
// again, loads the plain image with the system loader, resolves the four
// xcplugin1 entry points and serves them over the channel, framing outer
// messages with IPCPluginLink (IPC.xc) and passing the inner boundary
// messages through unchanged.
//
// Build it with the host app and ship it beside it as
// <host>-plugin-runner (or <host>-plugin-runner.exe), or point
// XCC_PLUGIN_RUNNER at it:
//     xcc -O2 --par-style=cpu PluginRunner.xc -o MyApp-plugin-runner
//
// The inner boundary messages and their regions arrive as the host's
// IPCPluginRemoteTransport sends them: outer hello (the host's hello bytes),
// outer call/reply (the inner call/reply/error bytes and their regions) and
// outer goodbye. The image's own answers and host calls go out the same way.
#import "Stdio.xc"
#import "Process.xc"
#import "Files.xc"
#import "Plugin.xc"
#import "IPC.xc"

#if OS_macos || OS_linux || OS_windows

#if OS_macos || OS_linux
pointer dlopen(u8* path, i32 mode);
pointer dlsym(pointer handle, u8* name);
u8* dlerror(void);
#else
pointer LoadLibraryW(u16* path);
pointer GetProcAddress(pointer module, u8* name);
#endif

class PluginRunnerState : Object
    {
    IPCPluginLink* link;
    pointer handle;
    IPCPluginOpen_t* openEntry;
    IPCPluginCall_t* callEntry;
    IPCPluginClose_t* closeEntry;
    IPCPluginFree_t* freeEntry;
    xcplugin1_host_t table;

    // host.reply(ctx, callId, msg, n, regions, nregions): the image's
    // answer to a call the host made: an outer reply with the inner reply
    // message bytes (or error) and its regions.
    static void _reply(pointer ctx, u64 callId, u8* msg, u32 n, xcplugin1_region_t* regions, u32 nregions)
        {
        PluginRunnerState* s = (PluginRunnerState*)(Object*)ctx;
        if (s == (PluginRunnerState*)0)
            return;
        Data* d = (msg != (u8*)0 && n > (u32)0) ? Data.withBytes(msg, (i64)n) : Data.withLength((u32)0);
        if (nregions > (u32)0)
            {
            Array* bs = IPCPluginLink.regionsOf(regions, nregions);
            if (bs.count() > (u32)0)
                d = (Data*)IPCPayload.with(d, bs);
            }
        s.link.put(IPCMessage.reply(), callId, (u32)0, d);
        }

    // host.call(ctx, msg, n, regions, nregions, callId): a call the image
    // makes to a host protocol: an outer call with the inner call bytes and
    // its regions; the host answers with an outer reply carrying the image's
    // callId, which goes back into xcplugin1_call.
    static void _call(pointer ctx, u8* msg, u32 n, xcplugin1_region_t* regions, u32 nregions, u64 callId)
        {
        PluginRunnerState* s = (PluginRunnerState*)(Object*)ctx;
        if (s == (PluginRunnerState*)0)
            return;
        Data* d = (msg != (u8*)0 && n > (u32)0) ? Data.withBytes(msg, (i64)n) : Data.withLength((u32)0);
        if (nregions > (u32)0)
            {
            Array* bs = IPCPluginLink.regionsOf(regions, nregions);
            if (bs.count() > (u32)0)
                d = (Data*)IPCPayload.with(d, bs);
            }
        s.link.put(IPCMessage.call(), callId, (u32)0, d);
        }

    // host.free(p): bytes this program handed the image.
    static void _free(pointer p)
        {
        if (p != (pointer)0)
            free(p);
        }
    }

void sendError(IPCPluginLink* link, i32 code, String* why)
    {
    IPCError* e = IPCError.with(code, why);
    Data* d = Coder.archive((Object*)e, (u8)0);
    link.put(IPCMessage.error(), (u64)0, (u32)0, d);
    }

i32 main(void)
    {
    if (Process.argumentCount() < (u32)5)
        {
        Stdio.printf("usage: plugin-runner --fd N <bundle dir> <code file>\n"
                     "       plugin-runner --pipe NAME <bundle dir> <code file>\n");
        return (i32)2;
        }
    String* mode = Process.argument((u32)1);
    IPCPluginLink* link = (IPCPluginLink*)0;
    if (mode.equals(String.withCString("--fd")))
        {
        String* fds = Process.argument((u32)2);
        i32 fd = (i32)0;
        for (u32 i = (u32)0; i < fds.byteLength(); i++)
            {
            u8 c = fds.byteAt(i);
            if (c < (u8)'0' || c > (u8)'9')
                return (i32)2;
            fd = fd * (i32)10 + (i32)(c - (u8)'0');
            }
#if OS_windows
        return (i32)2;
#else
        Socket* sock = Socket.fromFd(fd);
        if (sock == (Socket*)0)
            return (i32)2;
        link = IPCPluginLink.fromSocket(sock);
#endif
        }
    else if (mode.equals(String.withCString("--pipe")))
        {
#if OS_windows
        String* pname = Process.argument((u32)2);
        u16* w = IPCWinText.wide(pname);
        pointer h = CreateFileW(w, (u32)$C0000000, (u32)0, (pointer)0, (u32)3, (u32)$40000000, (pointer)0);
        delete w;
        if (h == (pointer)(i64)-1 || h == (pointer)0)
            return (i32)2;
        u32 pmode = (u32)2;         // PIPE_READMODE_MESSAGE
        if (SetNamedPipeHandleState(h, &pmode, (u32*)0, (u32*)0) == (i32)0)
            {
            CloseHandle(h);
            return (i32)2;
            }
        IPCWinPipe* p = IPCWinPipe.of(h);
        pointer parent = OpenProcess((u32)$40, (i32)0, p.peerPid(true));   // PROCESS_DUP_HANDLE
        link = IPCPluginLink.of(p, parent);
#else
        return (i32)2;
#endif
        }
    if (link == (IPCPluginLink*)0)
        return (i32)2;
    String* dir = Process.argument((u32)3);
    String* code = Process.argument((u32)4);
    // Verify the private copy again before anything of it runs (plugin-abi.md
    // §9): nothing was swapped between the host's check and this load.
    String* verr = BundleSign.verify(dir);
    if (verr != (String*)0)
        {
        sendError(link, IPCError.authenticationFailed(),
                  String.withFormat("the plugin copy failed verification: %s", verr.cString()));
        return (i32)0;
        }
    // The image file must be one the signed manifest lists.
    Map* man = (Map*)0;
    try
        {
        man = (Map*)BundleRules.parseManifest(Files.readData(BundleSign._join(dir, String.withCString("bundle.json"))));
        }
    catch (JSONError je)
        {
        sendError(link, IPCError.decodeFailed(), String.withFormat("the manifest is not one: %s", je.message().cString()));
        return (i32)0;
        }
    Map* files = man == (Map*)0 ? (Map*)0 : (Map*)man.get((Hashable*)String.withCString("files"));
    if (files == (Map*)0 || files.get((Hashable*)code) == (Object*)0)
        {
        sendError(link, IPCError.authenticationFailed(),
                  String.withFormat("the signed manifest does not list the file %s", code.cString()));
        return (i32)0;
        }
    String* full = BundleSign._join(dir, code);
    pointer lib = (pointer)0;
    String* lerr = (String*)0;
#if OS_windows
    u16* wf = IPCWinText.wide(full);
    lib = LoadLibraryW(wf);
    delete wf;
    if (lib == (pointer)0)
        lerr = String.withFormat("error %u", GetLastError());
#else
    lib = dlopen(full.cString(), (i32)2);
    if (lib == (pointer)0)
        {
        u8* de = dlerror();
        lerr = String.withFormat("%s", de != (u8*)0 ? de : (u8*)"the system refused it");
        }
#endif
    if (lib == (pointer)0)
        {
        sendError(link, IPCError.notInstalled(),
                  String.withFormat("the plugin runner could not load %s: %s", code.cString(), lerr.cString()));
        return (i32)0;
        }
    PluginRunnerState* st = new PluginRunnerState();
    st.link = link;
#if OS_windows
    st.openEntry = (IPCPluginOpen_t*)GetProcAddress(lib, (u8*)"xcplugin1_open");
    st.callEntry = (IPCPluginCall_t*)GetProcAddress(lib, (u8*)"xcplugin1_call");
    st.closeEntry = (IPCPluginClose_t*)GetProcAddress(lib, (u8*)"xcplugin1_close");
    st.freeEntry = (IPCPluginFree_t*)GetProcAddress(lib, (u8*)"xcplugin1_free");
#else
    st.openEntry = (IPCPluginOpen_t*)dlsym(lib, (u8*)"xcplugin1_open");
    st.callEntry = (IPCPluginCall_t*)dlsym(lib, (u8*)"xcplugin1_call");
    st.closeEntry = (IPCPluginClose_t*)dlsym(lib, (u8*)"xcplugin1_close");
    st.freeEntry = (IPCPluginFree_t*)dlsym(lib, (u8*)"xcplugin1_free");
#endif
    if (st.openEntry == (IPCPluginOpen_t*)0 || st.callEntry == (IPCPluginCall_t*)0
        || st.closeEntry == (IPCPluginClose_t*)0 || st.freeEntry == (IPCPluginFree_t*)0)
        {
        sendError(link, IPCError.notInstalled(),
                  String.withCString("the plugin image does not export the xcplugin1 boundary entry points"));
        return (i32)0;
        }
    st.table.ctx = (pointer)st;
    st.table.reply = &PluginRunnerState._reply;
    st.table.call = &PluginRunnerState._call;
    st.table.free = &PluginRunnerState._free;
    CoderLimits* lim = new CoderLimits();
    while (true)
        {
        IPCError* why = (IPCError*)0;
        IPCMessage* m = link.take(lim, &why);
        if (m == (IPCMessage*)0)
            break;
        if (m.kind == IPCMessage.hello())
            {
            u8* hb = m.payload != (Data*)0 && m.payload.length() > (u32)0 ? m.payload.bytes() : (u8*)0;
            u32 hn = m.payload != (Data*)0 ? m.payload.length() : (u32)0;
            u8* out = (u8*)0;
            u32 outN = (u32)0;
            pointer h = st.openEntry(hb, hn, &st.table, &out, &outN);
            st.handle = h;
            Data* d = (out != (u8*)0 && outN > (u32)0) ? Data.withBytes(out, (i64)outN) : Data.withLength((u32)0);
            link.put(IPCMessage.helloAck(), (u64)0, h != (pointer)0 ? (u32)0 : (u32)1, d);
            if (out != (u8*)0)
                st.freeEntry(out);
            }
        else if (m.kind == IPCMessage.call() || m.kind == IPCMessage.reply() || m.kind == IPCMessage.error())
            {
            Array* bs = IPCPayload.of(m.payload);
            u32 nb = bs == (Array*)0 ? (u32)0 : bs.count();
            if (nb > IPCMessage.maxDescriptors())
                continue;
            xcplugin1_region_t regs[64];        // IPCMessage.maxDescriptors()
            u32 nregs = IPCPluginLink.toRegions(bs, &regs[0]);
            u8* b = m.payload != (Data*)0 && m.payload.length() > (u32)0 ? m.payload.bytes() : (u8*)0;
            u32 n = m.payload != (Data*)0 ? m.payload.length() : (u32)0;
            if (st.handle != (pointer)0)
                st.callEntry(st.handle, b, n, nregs > (u32)0 ? &regs[0] : (xcplugin1_region_t*)0, nregs, m.callId);
            else
                _ipc_plugin_dropRegions(nregs > (u32)0 ? &regs[0] : (xcplugin1_region_t*)0, nregs);
            }
        else if (m.kind == IPCMessage.goodbye())
            {
            if (st.handle != (pointer)0)
                st.closeEntry(st.handle);
            break;
            }
        }
    return (i32)0;
    }

#else

i32 main(void)
    {
    return (i32)2;
    }

#endif
