// ParWebGpu.xc — the `par` GPU runtime for wasm32: WebGPU, through the loader.
//
// A block's kernel is WGSL (XTIRParWGSL.m): the header line ParDevice reads,
// then the text. The loader does the WebGPU work — the device, a pipeline per
// kernel, the buffers, the dispatch and the copies back — in one call, which
// suspends this code until the GPU is done (JSPI, WebAssembly.Suspending):
// WebGPU only answers asynchronously, and a `par` block has to finish before
// the statement after it runs. Where there is no WebGPU or no JSPI (Node, an
// older browser) the call answers 0 at once and the block runs on the CPU.
//
// Bindings, in order: the block object (read), the span (lo, hi, per: three
// i64), each captured array, each global, each reduction's partials (one per
// thread, folded here afterwards in thread order). Each is described to the
// loader as (address, bytes, copy back?).
#import "ParDevice.xc"

// A block's matrix kernel (ParGemmGpu's tiles or skinny kernel), through
// gParWebGpuMM: ParWebGpuTiles where the unit has ParGemmGpu, else none, and
// the block runs its own kernel. A unit with a matrix product (the driver's
// PAR_MATMUL) has it, and so does one with ParGemm (Inference's decode,
// #1363), which sets it on a product's first use.
class ParWebGpuMM : Object
    {
    // The kernel to run in place of the block's, its workgroups at groups,
    // or 0.
    u8* kernel(ParChunk* proto, u8* src, ParLayout* l, u8* obj, i64 lo, i64 hi, u32* groups)
        {
        return (u8*)0;
        }
    }


// The tiled matrix kernel, only in a unit that may have a matrix product
// (the driver's PAR_MATMUL) and in libRuntime.
#if PAR_MATMUL
#import "ParGemmGpu.xc"
#endif
#import "ParSoftFloat.xc"   // correctly rounded division and sqrt for accuracy blocks

#package xcgpu
// 1 the kernel ran, 0 no WebGPU device (or no JSPI), 2 it needs more buffers,
// or a larger one, than the device can bind, -1 its WGSL did not build.
extern i32 _xc_gpu_run(u8* src, u32 n, u32* desc, u32 nb, u32 groups);
// The adapter's vendor, architecture, device and description, for auto's
// hardware key: written at buf, its length returned (0: no adapter).
extern i32 _xc_gpu_info(u8* buf, u32 cap);

u32 parWebGpuLen(u8* s)
    {
    u32 n = (u32)0;
    while (s[n] != (u8)0)
        n = n + (u32)1;
    return n;
    }

class ParWebGpu
    {
    // The GPU, for the hardware key auto's learned choices are kept under
    // (ParDevice): "webgpu:vendor:architecture:device:description", or "".
    static String* identity(void)
        {
        u8 buf[256];
        i32 n = _xc_gpu_info(&buf[0], (u32)255);
        String* s = new String();
        for (i32 k = (i32)0; k < n; k = k + (i32)1)
            s.appendByte(buf[k]);
        return s;
        }

    static bool run(ParChunk* proto, u8* src, i64 lo, i64 hi)
        {
        src = ParDevice.sectionFor(src, "wgsl", true, (String*)0);
        if (src == (u8*)0)
            return ParDevice.cpu("it has no WebGPU version");
        i64 started = ParDevice.nowUs();
        ParLayout* l = ParDevice.layout(proto, src, lo, hi);
        if (l == (ParLayout*)0)
            return false;
        // The loader dispatches rows of 65535 workgroups, which the kernel's
        // thread index takes in, so a block that loops inside runs one item a
        // thread (ParLayout.plan, issue #14); 2^30 keeps the index inside 32 bits.
        l.maxThreads = (i64)1 << (i64)30;
        l.plan(lo, hi);
        u8* obj = proto.objBytes();
        // A matrix product (ParGemmGpu): the runtime's tiled kernel, over the
        // same bindings, in workgroups of 256.
        u8* ksrc = src;
        bool tiled = false;
        u32 mmGroups = (u32)0;
#if PAR_MATMUL
        ParWebGpuTiles.install();
#endif
        if (gParWebGpuMM != (Object*)0)
            {
            u8* w = ((ParWebGpuMM*)gParWebGpuMM).kernel(proto, src, l, obj, lo, hi, &mmGroups);
            if (w != (u8*)0)
                {
                ksrc = w;
                tiled = true;
                }
            }
        // The divide-by-zero flag word (header `dz=`): the last binding, of the
        // block's own kernel (a matrix product's runtime kernel has none).
        bool dz = l.dz != (i64)0 && !tiled;
        u32 nb = (u32)2 + l.nbuf + l.nglob + l.nred + l.narr + (dz ? (u32)1 : (u32)0);
        if (nb > (u32)50)
            return ParDevice.cpu("it uses more buffers than its WebGPU version can bind");
        u32 desc[150];
        i64 span[3];
        span[0] = l.spanLo(lo);
        span[1] = l.spanHi(hi);
        span[2] = l.per;
        desc[0] = (u32)(pointer)obj;
        desc[1] = (u32)l.size;
        desc[2] = (u32)0;
        desc[3] = (u32)(pointer)&span[0];
        desc[4] = (u32)24;
        desc[5] = (u32)0;
        // A run in a chain (#862): each array's binding says so, with the
        // chain's number. The loader keeps a buffer for each array a chain's
        // run synced (sent up, or read back), and a later run of the same
        // chain binds it without sending it again: the compiler saw that the
        // program touches none of the chain's arrays between its blocks.
        // Every result still comes back at once, so a page's script that
        // reads an array while a later block runs sees it current.
        u32 chainBits = ParDevice.runInChain() ? (u32)2 | (ParDevice.chainEpoch() << (u32)8) : (u32)0;
        u32 b = (u32)2;
        for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1)
            {
            desc[b * (u32)3] = (u32)*(pointer*)(obj + l.bufOff[i]);
            desc[b * (u32)3 + (u32)1] = (u32)l.bufLen[i];
            desc[b * (u32)3 + (u32)2] = (u32)1 | chainBits;
            b = b + (u32)1;
            }
        for (u32 i = (u32)0; i < l.nglob; i = i + (u32)1)
            {
            desc[b * (u32)3] = (u32)l.globPtr[i];
            desc[b * (u32)3 + (u32)1] = (u32)l.globLen[i];
            desc[b * (u32)3 + (u32)2] = (u32)1;
            b = b + (u32)1;
            }
        u8* parts[16];
        for (u32 i = (u32)0; i < l.nred; i = i + (u32)1)
            {
            u32 bytes = (u32)(l.nparts * l.redStride[i]);
            parts[i] = new u8[bytes + (u32)4];
            desc[b * (u32)3] = (u32)(pointer)parts[i];
            desc[b * (u32)3 + (u32)1] = bytes;
            desc[b * (u32)3 + (u32)2] = (u32)1;
            b = b + (u32)1;
            }
        // An array reduction's array (#143): its contents go in, the kernel's
        // atomics add to them, and the result comes back. A narrow one goes as
        // its 32-bit copy (ParLayout.arrIn, 3f).
        pointer arrWide[16];
        for (u32 i = (u32)0; i < l.narr; i = i + (u32)1)
            {
            arrWide[i] = l.arrIn(i, *(pointer*)(obj + l.arrOff[i]));
            desc[b * (u32)3] = (u32)arrWide[i];
            desc[b * (u32)3 + (u32)1] = (u32)l.arrLen[i];
            desc[b * (u32)3 + (u32)2] = (u32)1;
            b = b + (u32)1;
            }
        // The flag words, one a site, filled (#1926).
        u32* flag = new u32[ParDevice.dzWords(l)];
        ParDevice.dzFill(flag, l);
        if (dz)
            {
            desc[b * (u32)3] = (u32)(pointer)flag;
            desc[b * (u32)3 + (u32)1] = ParDevice.dzWords(l) * (u32)4;
            desc[b * (u32)3 + (u32)2] = (u32)1;
            b = b + (u32)1;
            }
        i64 gpuStart = ParDevice.nowUs();
        // Workgroups: of 256 for a kernel that reduces on the device (bug 645),
        // one partial each; else of 64.
        u32 groups = l.devred != (i64)0 ? (u32)l.nparts : (u32)((l.threads + (i64)63) / (i64)64);
        if (tiled)
            groups = mmGroups;
        i32 rc = _xc_gpu_run(ksrc, parWebGpuLen(ksrc), &desc[0], nb, groups);
        i64 gpuUs = ParDevice.nowUs() - gpuStart;
        // An item divided by zero: the program stops, as on the CPU.
        if (rc == (i32)1 && dz)
            ParDevice.dzCheck(l, flag);
        if (rc == (i32)1)
            l.fold(proto, &parts[0]);
        for (u32 i = (u32)0; i < l.nred; i = i + (u32)1)
            delete parts[i];
        for (u32 i = (u32)0; i < l.narr; i = i + (u32)1)
            {
            if (rc == (i32)1)
                l.arrOut(i, *(pointer*)(obj + l.arrOff[i]), arrWide[i]);
            else
                l.arrDrop(i, *(pointer*)(obj + l.arrOff[i]), arrWide[i]);
            }
        if (rc == (i32)0)
            return ParDevice.cpu("there is no WebGPU device (or no JSPI to wait for it)");
        if (rc == (i32)2)
            return ParDevice.cpu("it needs more GPU buffers, or a larger one, than this WebGPU device allows");
        if (rc != (i32)1)
            return ParDevice.cpu("its GPU version did not build");
        ParDevice.ranOnGpu(proto, l, ParDevice.nowUs() - started, gpuUs);
        return true;
        }
    }

// The loader's entry point (#1811), last in the file: its package is the
// loader's `browser` one. Par.run calls it at the end of the outermost block.
#package browser
extern u32 _b_entry_waiting(void);
extern u32 _b_entry_point(void);
