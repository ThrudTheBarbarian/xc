// protopar.xc — a by-protocol plugin that uses par and SharedBuffer
// (plugin-abi.md §2, §3; #1860). It is a plain build: its own runtime and
// standard library, its par lanes of its own, and no libRuntime import.
// tests/bundle/protoparhost.xc loads two copies of it at once, calls both,
// closes them and checks that their threads are gone.
#import "Foundation.xc"
#import "IPC.xc"
#import "Plugin.xc"
#import "Par.xc"

protocol Work :version(1.0) :ipc
    {
    void scale(SharedBuffer* src, u32 n, u32 k, block reply void(SharedBuffer* out, Error* e));
    }

class WorkImpl <Work>
    {
    void scale(SharedBuffer* src, u32 n, u32 k, block reply void(SharedBuffer* out, Error* e))
        {
        if (src == (SharedBuffer*)0 || src.length() < (u64)n)
            {
            reply((SharedBuffer*)0, IPCError.withC(IPCError.remote(), "no source"));
            return;
            }
        SharedBuffer* b = SharedBuffer.withLength((u64)n);
        u8* p = b.bytes();
        u8* q = src.bytes();
        u32 kk = k;
        par work
            {
            for (u32 i in 0..n)
                p[i] = (u8)((u32)q[i] * kk + (u32)1);
            }
        reply(b, nil);
        }
    }
