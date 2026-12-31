// proto.xc — a by-protocol plugin image (#1860, plugin-abi.md §1): Spice is
// provided (SpiceImpl conforms), Fence is the host's (`bundle requires`).
// `xcc --bundle` records both in the manifest with their versions and method
// signatures, and the image exports the boundary entry points
// (xcplugin1_open/call/close/free). tests/bundle/plugin.sh checks the
// records; tests/bundle/protohost.xc loads the image and calls it: render
// works on a SharedBuffer and calls back into the host through Fence
// (Plugin.host), which the host provides with Plugin.provide(iface, impl).
#import "Foundation.xc"
#import "IPC.xc"
#import "Plugin.xc"

void abort(void);

bundle requires Fence;

protocol Fence :version(2.1) :ipc
    {
    void emit(Data* bytes, block reply void(i32 used, Error* e));
    }

protocol Spice :version(1.2) :ipc
    {
    void render(SharedBuffer* src, u32 w, u32 h, block reply void(SharedBuffer* out, Error* e));
    void name(block reply void(String* n, Error* e));
    }

class SpiceImpl <Spice>
    {
    // w*h bytes: the source read cyclically, each plus h. They go to the
    // host's Fence.emit first (through Plugin.host, answered by the host),
    // and the host's count is checked before the buffer is the reply.
    void render(SharedBuffer* src, u32 w, u32 h, block reply void(SharedBuffer* out, Error* e))
        {
        // A width of 0xDEAD ends this process (a crashed plugin, for the
        // out-of-process tests in plugin.sh, #1860 §9).
        if (w == (u32)0xDEAD)
            abort();
        if (src == (SharedBuffer*)0)
            {
            reply((SharedBuffer*)0, IPCError.withC(IPCError.remote(), "no source"));
            return;
            }
        u64 n = (u64)w * (u64)h;
        SharedBuffer* b = SharedBuffer.withLength(n);
        u8* p = b.bytes();
        u8* s = src.bytes();
        u64 sn = src.length();
        for (u64 i = (u64)0; i < n; i++)
            p[i] = sn == (u64)0 ? (u8)h : (u8)(s[i % sn] + (u8)h);
        _XtIPC_Fence_Proxy* f = (_XtIPC_Fence_Proxy* ?)Plugin.host(Fence.ipc());
        if (f == (_XtIPC_Fence_Proxy*)0)
            {
            reply((SharedBuffer*)0, IPCError.withC(IPCError.notInstalled(), "no host to call"));
            return;
            }
        Fence_emitReply* r = f.emitWait(Data.withBytes(p, (i64)n), (u32)0);
        if (r.error != nil)
            {
            reply((SharedBuffer*)0, r.error);
            return;
            }
        if (r.used != (i32)n * (i32)2)
            {
            reply((SharedBuffer*)0, IPCError.withC(IPCError.remote(), "the host counted wrong"));
            return;
            }
        reply(b, nil);
        }
    void name(block reply void(String* n, Error* e))
        {
        reply(String.withCString("spice"), nil);
        }
    }
