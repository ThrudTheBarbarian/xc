// ParMetal.xc — runs a `par` block on the GPU through Metal (macOS, Apple
// silicon), for Par.run when XC_PAR=gpu.
//
// The compiler gives each block its kernel as Metal source (gpuSource()),
// printed from the block's own chunk method; its first line says where the
// block object keeps lo, hi, each captured array and each reduction:
//   // xcpar size=<bytes> lo=<off> hi=<off> buf=<off>:<own-ivar>:<elem-bytes>… red=<off>:<bytes>…
// Each GPU thread runs the method over its own slice of the range. Captured
// arrays are copied in and back; each thread's reductions come back as
// partials, folded into the block in thread order with its own merge(), so an
// integer result is the CPU's exactly.
//
// Metal is reached through the Objective-C runtime's C entry points: the
// device by MTLCreateSystemDefaultDevice, everything else by objc_msgSend
// with one function-pointer type per call shape. libobjc is already loaded
// (Metal and Foundation need it), so its entry points come from dlsym and
// nothing has to be passed at link time. The device, the queue and each
// block's pipeline are made at the first launch that needs them.
#import "Foundation.xc"
#import "ParDevice.xc"
// The tiled matrix kernel, only in a unit that may have a matrix product
// (the driver's PAR_MATMUL) and in libRuntime.
#if PAR_MATMUL
#import "ParGemmGpu.xc"
#endif
#define PAR_MTL_DEPTH 3
#import "ParWorker.xc"
#import "ParSoftFloat.xc"   // float arithmetic that keeps subnormals, for bf16 blocks
#import <Metal>
#import <Foundation>

pointer MTLCreateSystemDefaultDevice(void);
pointer dlsym(pointer handle, u8* name);
i32 strcmp(u8* a, u8* b);

struct ParMTLSize
    {
    u64 w;
    u64 h;
    u64 d;
    }

// The kernels compiled so far: each gpuSource() pointer and its pipeline.
pointer gParSrc[64];
pointer gParPso[64];
// The fold kernel's pipeline, from the same library (bug 645): 0 when the
// module has none.
pointer gParPsoFold[64];
u32 gParKernels;

typedef pointer parObjcName_t(u8* name);
typedef pointer parMsg0_t(pointer obj, pointer sel);
typedef u64 parMsgU_t(pointer obj, pointer sel);
typedef pointer parMsgP_t(pointer obj, pointer sel, pointer a);
typedef pointer parMsgPP_t(pointer obj, pointer sel, pointer a, pointer b);
typedef pointer parMsgPPP_t(pointer obj, pointer sel, pointer a, pointer b, pointer c);
typedef pointer parMsgBytes_t(pointer obj, pointer sel, pointer bytes, u64 len, u64 opts);
typedef pointer parMsgLen_t(pointer obj, pointer sel, u64 len, u64 opts);
typedef pointer parMsgNoCopy_t(pointer obj, pointer sel, pointer bytes, u64 len, u64 opts, pointer dealloc);
typedef void parMsgSetBuf_t(pointer obj, pointer sel, pointer buf, u64 offset, u64 index);
typedef void parMsgSetBytes_t(pointer obj, pointer sel, pointer bytes, u64 len, u64 index);
typedef void parMsgSetU_t(pointer obj, pointer sel, u64 v);
typedef void parMsgDispatch_t(pointer obj, pointer sel, ParMTLSize* grid, ParMTLSize* group);
typedef u8* parMsgStr_t(pointer obj, pointer sel);
typedef double parMsgD_t(pointer obj, pointer sel);
// The device, queue and objc_msgSend, for the worker below (a class's static
// ivars are its own).
pointer gMtlSend;
pointer gMtlDev;
pointer gMtlQueue;
// The no-copy buffers kept over page-aligned heap blocks (#927): wrapping a
// block afresh for each dispatch made the GPU map its pages again every time
// (0.5 us a 16 KB page: 1.3 ms of GPU time for a 64 MB weight). A buffer is
// kept per (block, length) until the block is freed: the runtime calls
// parMetalFreed first (_xtc_simd_free_hook), which drops every buffer over
// the freed range, as a no-copy buffer must not outlive its pages. When the
// table is full, the buffer used longest ago gives way (gMtlShUse, a use's
// stamp from gMtlShClock), and a free slot is taken before any is: a mapped
// file of many gigabytes, whose wrap costs 50 ms and more, stays wrapped
// while runs keep binding it, however many short-lived arrays come and go
// beside it. Taken in turn, the slots dropped it every sixteen new buffers:
// products of a few rows by the weights of a 6 GB file wrapped it again on
// one run in ten, 118 ms each time, 97% of their time on the GPU.
pointer gMtlShBase[16];
u64 gMtlShLen[16];
pointer gMtlShBuf[16];
u64 gMtlShUse[16];
u64 gMtlShClock;
i32 gMtlShLock;
bool gMtlShHooked;
void _xtc_simd_set_free_hook(pointer f);
void parMetalFreed(pointer p, u64 bytes)
    {
    ParMetal.dropShared(p, bytes);
    }

class ParMetal
    {
    static pointer _send;
    static parObjcName_t* _cls;
    static parObjcName_t* _sel;
    static pointer _dev;
    static pointer _queue;

    static pointer sel(u8* n)
        {
        return _sel(n);
        }

    static bool start(void)
        {
        if (_dev != (pointer)0)
            return true;
        pointer any = (pointer)((i64)0 - (i64)2); // RTLD_DEFAULT
        _cls = (parObjcName_t*)dlsym(any, "objc_getClass");
        _sel = (parObjcName_t*)dlsym(any, "sel_registerName");
        _send = dlsym(any, "objc_msgSend");
        if (_cls == (parObjcName_t*)0 || _sel == (parObjcName_t*)0 || _send == (pointer)0)
            return false;
        _dev = MTLCreateSystemDefaultDevice();
        if (_dev == (pointer)0)
            return false;
        _queue = ((parMsg0_t*)_send)(_dev, sel("newCommandQueue"));
        gMtlSend = _send;
        gMtlDev = _dev;
        gMtlQueue = _queue;
        return _queue != (pointer)0;
        }

    // The GPU, for the hardware key auto's learned choices are kept under
    // (ParDevice): "metal:<device name>", or "" when there is none.
    // Asked after every run (Par.ranAdd), so the name is read from the
    // device once.
    static String* _ident;
    static String* identity(void)
        {
        if (!start())
            return String.withCString("");
        if (_ident == (String*)0)
            {
            pointer nm = ((parMsg0_t*)_send)(_dev, sel("name"));
            u8* c = nm != (pointer)0 ? (u8*)((parMsg0_t*)_send)(nm, sel("UTF8String")) : (u8*)0;
            String* s = String.withCString("metal:");
            if (c != (u8*)0)
                s.appendCString(c);
            _ident = s;
            }
        return String.withString(_ident);
        }

    static pointer nsString(u8* c)
        {
        return ((parMsgP_t*)_send)(_cls("NSString"), sel("stringWithUTF8String:"), (pointer)c);
        }

    // A captured array's device buffer. A pointer into a page-aligned heap
    // block or a mapped file (ParDevice.simdBase: a `simd:` array, any
    // numeric array of 64 KB and more, a loaded tensor) has its block
    // wrapped where it lies (newBufferWithBytesNoCopy: the unified memory the
    // CPU already holds), bound at the pointer's offset into it, and *shared
    // says so, so its result is not copied back either; anything else is
    // copied in as before. Metal wants a `device` buffer's offset aligned to
    // the type the kernel reads through it: every kernel here reads its
    // arrays as scalars, of at most 8 bytes (long and ulong for i64 and u64;
    // Metal has no f64), and an array of 8-byte elements is 8-aligned in its
    // block, so an offset that is a multiple of 4 is bound in place, and any
    // other is copied. A kernel that reads an array as a vector (float4)
    // needs 16 and must say so.
    static bool isShared(pointer host)
        {
        pointer base = ParDevice.simdBase(host);
        return base != (pointer)0 && (((u64)host - (u64)base) & (u64)3) == (u64)0;
        }

    // The kept buffers' lock: held only to read or change the table, never
    // while calling into the runtime.
    static void shLock(void)
        {
        while (_xt_atomic_cas_i32((pointer)&gMtlShLock, (i32)0, (i32)1) == (i32)0)
            {
            }
        }

    static void shUnlock(void)
        {
        _xt_atomic_store_i32((pointer)&gMtlShLock, (i32)0);
        }

    // A block is being freed (parMetalFreed): every kept buffer over
    // [p, p + bytes) goes, released once the table is let go.
    static void dropShared(pointer p, u64 bytes)
        {
        pointer drop[16];
        u32 nd = (u32)0;
        u64 lo = (u64)p;
        u64 hi = lo + bytes;
        shLock();
        for (u32 q = (u32)0; q < (u32)16; q = q + (u32)1)
            {
            u64 b = (u64)gMtlShBase[q];
            if (gMtlShBuf[q] != (pointer)0 && b < hi && lo < b + gMtlShLen[q])
                {
                drop[nd] = gMtlShBuf[q];
                nd = nd + (u32)1;
                gMtlShBuf[q] = (pointer)0;
                gMtlShBase[q] = (pointer)0;
                gMtlShLen[q] = (u64)0;
                }
            }
        shUnlock();
        for (u32 q = (u32)0; q < nd; q = q + (u32)1)
            ((parMsg0_t*)_send)(drop[q], sel("release"));
        }

    // The block's no-copy buffer: the kept one, retained for the caller, or
    // a new one, kept (the table holds a retain of its own).
    static pointer sharedBuffer(pointer base, u64 pages)
        {
        if (!gMtlShHooked)
            {
            gMtlShHooked = true;
            _xtc_simd_set_free_hook((pointer)&parMetalFreed);
            }
        pointer b = (pointer)0;
        shLock();
        for (u32 q = (u32)0; q < (u32)16 && b == (pointer)0; q = q + (u32)1)
            if (gMtlShBuf[q] != (pointer)0 && gMtlShBase[q] == base && gMtlShLen[q] == pages)
                {
                b = ((parMsg0_t*)_send)(gMtlShBuf[q], sel("retain"));
                gMtlShClock = gMtlShClock + (u64)1;
                gMtlShUse[q] = gMtlShClock;
                }
        shUnlock();
        if (b != (pointer)0)
            return b;
        b = ((parMsgNoCopy_t*)_send)(_dev, sel("newBufferWithBytesNoCopy:length:options:deallocator:"),
                                     base, pages, (u64)0, (pointer)0);
        if (b == (pointer)0)
            return b;
        // Between the wrap above and the table taking it, a free of the
        // block would be a use after free in the program itself (it is
        // being dispatched), so the gap needs no care of its own.
        pointer keep = ((parMsg0_t*)_send)(b, sel("retain"));
        shLock();
        // A free slot, else the one used longest ago.
        u32 at = (u32)0;
        for (u32 q = (u32)0; q < (u32)16; q = q + (u32)1)
            {
            if (gMtlShBuf[q] == (pointer)0)
                {
                at = q;
                break;
                }
            if (gMtlShUse[q] < gMtlShUse[at])
                at = q;
            }
        pointer old = gMtlShBuf[at];
        gMtlShBuf[at] = keep;
        gMtlShBase[at] = base;
        gMtlShLen[at] = pages;
        gMtlShClock = gMtlShClock + (u64)1;
        gMtlShUse[at] = gMtlShClock;
        shUnlock();
        if (old != (pointer)0)
            ((parMsg0_t*)_send)(old, sel("release"));
        return b;
        }

    static pointer bufferFor(pointer host, u64 len, bool* shared, u64* offset)
        {
        *shared = false;
        *offset = (u64)0;
        pointer base = ParDevice.simdBase(host);
        if (isShared(host))
            {
            // The whole block, however much of it this run reads: one buffer
            // object per block. Metal orders command buffers by the buffer
            // objects they share, so two runs over one array through buffers
            // of different lengths were not ordered, and a run that did not
            // wait for the one before it (#1322) could read the array before
            // that run had written it.
            u64 off = (u64)host - (u64)base;
            i64 span = _xtc_simd_span(base);
            u64 whole = span > (i64)0 ? (u64)span : off + len;
            if (whole < off + len)
                whole = off + len;
            u64 pages = ((whole + (u64)16383) / (u64)16384) * (u64)16384;
            pointer b = ParMetal.sharedBuffer(base, pages);
            if (b != (pointer)0)
                {
                *shared = true;
                *offset = off;
                // What a test looks for: the array is the program's own memory.
                if (ParDevice.reporting())
                    Log.info("par: %ld bytes shared in place", (i64)len);
                return b;
                }
            }
        return ((parMsgBytes_t*)_send)(_dev, sel("newBufferWithBytes:length:options:"), host, len, (u64)0);
        }

    // The compiled pipeline for a kernel source, made once.
    // One empty dispatch, on the warm-up's thread once the device is open
    // (#230): a process's first command buffer costs some 3 ms more than
    // later ones, which a block's first run paid. A kernel of no work, one
    // thread, waited for.
    static void warmDispatch(void)
        {
        if (!start())
            return;
        pointer pso = pipeline("kernel void par_kernel() {}\n");
        if (pso == (pointer)0)
            return;
        parMsg0_t* send0 = (parMsg0_t*)_send;
        pointer cb = send0(_queue, sel("commandBuffer"));
        pointer enc = send0(cb, sel("computeCommandEncoder"));
        ((parMsgP_t*)_send)(enc, sel("setComputePipelineState:"), pso);
        ParMTLSize grid;
        ParMTLSize group;
        grid.w = (u64)1; grid.h = (u64)1; grid.d = (u64)1;
        group.w = (u64)1; group.h = (u64)1; group.d = (u64)1;
        ((parMsgDispatch_t*)_send)(enc, sel("dispatchThreads:threadsPerThreadgroup:"), &grid, &group);
        send0(enc, sel("endEncoding"));
        send0(cb, sel("commit"));
        send0(cb, sel("waitUntilCompleted"));
        }

    static pointer pipeline(u8* src)
        {
        for (u32 i = (u32)0; i < gParKernels; i = i + (u32)1)
            if (gParSrc[i] == (pointer)src)
                return gParPso[i];
        pointer opts = ((parMsg0_t*)_send)(_cls("MTLCompileOptions"), sel("new"));
        // Precise maths unless the block says otherwise: MTLMathModeSafe, or
        // MTLMathModeFast for a block whose goal is speed (the default).
        ((parMsgSetU_t*)_send)(opts, sel("setMathMode:"), ParDevice.isFast(src) ? (u64)2 : (u64)0);
        pointer err = (pointer)0;
        pointer lib = ((parMsgPPP_t*)_send)(_dev, sel("newLibraryWithSource:options:error:"),
                                            nsString(src), opts, (pointer)&err);
        pointer pso = (pointer)0;
        pointer fpso = (pointer)0;
        if (lib != (pointer)0)
            {
            pointer fn = ((parMsgP_t*)_send)(lib, sel("newFunctionWithName:"), nsString("par_kernel"));
            pso = ((parMsgPP_t*)_send)(_dev, sel("newComputePipelineStateWithFunction:error:"), fn, (pointer)&err);
            // A module with a fold kernel as well (bug 645): the same library's
            // second function, dispatched after the kernel to combine the
            // workgroups' partials on the device instead of on the host.
            if (hasFold(src))
                {
                pointer ffn = ((parMsgP_t*)_send)(lib, sel("newFunctionWithName:"), nsString("par_fold"));
                fpso = ((parMsgPP_t*)_send)(_dev, sel("newComputePipelineStateWithFunction:error:"), ffn, (pointer)&err);
                }
            }
        else if (err != (pointer)0)
            {
            pointer d = ((parMsg0_t*)_send)(err, sel("localizedDescription"));
            Log.error("par: the GPU kernel did not compile, running on the CPU: %s",
                      ((parMsgStr_t*)_send)(d, sel("UTF8String")));
            }
        if (gParKernels < (u32)64)
            {
            gParSrc[gParKernels] = (pointer)src;
            gParPso[gParKernels] = pso;
            gParPsoFold[gParKernels] = fpso;
            gParKernels = gParKernels + (u32)1;
            }
        return pso;
        }

    // Whether the kernel's header says `devlast`: the module carries a fold
    // kernel the run dispatches after it, so one partial comes back.
    static bool hasFold(u8* src)
        {
        for (u32 at = (u32)0; src[at] != (u8)0 && src[at] != (u8)10; at = at + (u32)1)
            if (src[at] == (u8)' ' && src[at + (u32)1] == (u8)'d' && src[at + (u32)2] == (u8)'e' &&
                src[at + (u32)3] == (u8)'v' && src[at + (u32)4] == (u8)'l' && src[at + (u32)5] == (u8)'a' &&
                src[at + (u32)6] == (u8)'s' && src[at + (u32)7] == (u8)'t')
                return true;
        return false;
        }

    // The fold kernel's pipeline for a source, or 0.
    static pointer foldPipeline(u8* src)
        {
        for (u32 i = (u32)0; i < gParKernels; i = i + (u32)1)
            if (gParSrc[i] == (pointer)src)
                return gParPsoFold[i];
        return (pointer)0;
        }

    // Run [lo, hi) of the block on the GPU. False when the block cannot go
    // there (no kernel, a buffer of unknown size, no device): the caller then
    // runs it on the CPU, which gives the same answer.
    static bool run(ParChunk* proto, u8* src, i64 lo, i64 hi)
        {
        src = ParDevice.sectionFor(src, "msl", true, (String*)0);
        if (src == (u8*)0)
            return ParDevice.cpu("it has no Metal version");
        if (!start())
            return ParDevice.cpu("there is no Metal device");
        pointer pso = pipeline(src);
        if (pso == (pointer)0)
            return ParDevice.cpu("its GPU version did not compile");
        i64 started = ParDevice.nowUs();

        ParLayout* l = ParDevice.layout(proto, src, lo, hi);
        if (l == (ParLayout*)0)
            return false;
        // What one dispatch may launch: Metal's dispatchThreads takes a grid
        // far past any block's size, so a block whose items loop inside runs
        // one item a thread, as on Vulkan (ParLayout.plan, issue #14). 2^30
        // keeps the thread index well inside the kernel's 32 bits.
        l.maxThreads = (i64)1 << (i64)30;
        l.plan(lo, hi);
        // A kernel that reduces on the device runs in threadgroups of 256
        // (bug 645); a pipeline that cannot hold that many stays on the CPU.
        if (l.devred != (i64)0 && ((parMsgU_t*)_send)(pso, sel("maxTotalThreadsPerThreadgroup")) < (u64)256)
            return ParDevice.cpu("its GPU version needs more registers than a 256-thread group has");
        u8* obj = proto.objBytes();
        // A matrix product (ParGemmGpu): the runtime's tiled kernel, over the
        // same bindings, in workgroups of 256.
        bool tiled = false;
        u32 mmGx = (u32)0;
        u32 mmGy = (u32)0;
#if PAR_MATMUL
        ParMMDesc* mm = ParGemmGpu.descOf(src);
        if (mm != (ParMMDesc*)0 && ParGemmGpu.fits(mm, l, obj, lo, hi, (u32)4, (u32)4))
            {
            u8* msrc = ParGemmGpu.kernel(mm, "msl", l);
            pointer mpso = msrc != (u8*)0 ? pipeline(msrc) : (pointer)0;
            if (mpso != (pointer)0 && ((parMsgU_t*)_send)(mpso, sel("maxTotalThreadsPerThreadgroup")) >= (u64)256)
                {
                pso = mpso;
                tiled = true;
                mmGx = mm._gx;
                mmGy = mm._gy;
                ParGemmGpu.report(proto, mm);
                }
            }
#endif
        i64 per = l.per;
        i64 threads = l.threads;
        u32 nbuf = l.nbuf;
        u32 nglob = l.nglob;
        u32 nred = l.nred;

        parMsgBytes_t* withBytes = (parMsgBytes_t*)_send;
        parMsgLen_t* withLen = (parMsgLen_t*)_send;
        parMsgSetBuf_t* setBuf = (parMsgSetBuf_t*)_send;
        parMsg0_t* send0 = (parMsg0_t*)_send;

        i64 span[4];
        span[0] = l.spanLo(lo);
        span[1] = l.spanHi(hi);
        span[2] = per;
        // The fold kernel reads it: how many partials to combine.
        span[3] = l.nparts;
        // The block object and the span go into the command itself
        // (setBytes, up to 4 KB), not into buffers of their own: making and
        // freeing two buffers a run was two calls into the kernel driver
        // each (#2189). An object past 4 KB still gets its buffer.
        bool inlineArgs = l.size <= (i64)4096;
        pointer args = inlineArgs ? (pointer)0
                                  : withBytes(_dev, sel("newBufferWithBytes:length:options:"), (pointer)obj, (u64)l.size, (u64)0);
        // The divide-by-zero flag words (header `dz=`), one a site: filled,
        // bound last (#1926).
        u32* flag0 = new u32[ParDevice.dzWords(l)];
        ParDevice.dzFill(flag0, l);
        pointer flagB = l.dz != (i64)0 ? withBytes(_dev, sel("newBufferWithBytes:length:options:"), (pointer)flag0,
                                                   (u64)(ParDevice.dzWords(l) * (u32)4), (u64)0)
                                       : (pointer)0;
        pointer bufs[16];
        bool bufShared[16];
        u64 bufAt[16];
        pointer reds[16];
        for (u32 i = (u32)0; i < nbuf; i = i + (u32)1)
            {
            pointer host = *(pointer*)(obj + l.bufOff[i]);
            // Overwritten whole (bufOut): a buffer of its size, nothing copied
            // into it; a shared block stays shared.
            if (l.bufOut[i] != (i64)0 && !isShared(host))
                {
                bufShared[i] = false;
                bufAt[i] = (u64)0;
                bufs[i] = withLen(_dev, sel("newBufferWithLength:options:"), (u64)l.bufLen[i], (u64)0);
                }
            else
                bufs[i] = bufferFor(host, (u64)l.bufLen[i], &bufShared[i], &bufAt[i]);
            }
        // A global the compiler gave pages of its own (gpu-globals) is a
        // registered block like a heap one: wrapped where it lies, and neither
        // copied in nor back.
        pointer globs[16];
        bool globShared[16];
        u64 globAt[16];
        for (u32 i = (u32)0; i < nglob; i = i + (u32)1)
            {
            globShared[i] = false;
            globAt[i] = (u64)0;
            if (isShared(l.globPtr[i]))
                globs[i] = bufferFor(l.globPtr[i], (u64)l.globLen[i], &globShared[i], &globAt[i]);
            else
                globs[i] = l.globOut[i] != (i64)0
                               ? withLen(_dev, sel("newBufferWithLength:options:"), (u64)l.globLen[i], (u64)0)
                               : withBytes(_dev, sel("newBufferWithBytes:length:options:"), l.globPtr[i], (u64)l.globLen[i], (u64)0);
            }
        for (u32 i = (u32)0; i < nred; i = i + (u32)1)
            reds[i] = withLen(_dev, sel("newBufferWithLength:options:"), (u64)(l.nparts * l.redStride[i]), (u64)0);
        // An array reduction's array: its contents go in (the kernel's atomics
        // add to them) and the result comes back, unless the GPU shares it in
        // place.
        u32 narr = l.narr;
        pointer arrs[16];
        bool arrShared[16];
        u64 arrAt[16];
        // A narrow array goes as its 32-bit copy (ParLayout.arrIn, #143 3f).
        pointer arrWide[16];
        for (u32 i = (u32)0; i < narr; i = i + (u32)1)
            {
            arrWide[i] = l.arrIn(i, *(pointer*)(obj + l.arrOff[i]));
            arrs[i] = bufferFor(arrWide[i], (u64)l.arrLen[i], &arrShared[i], &arrAt[i]);
            }
        // A buffer Metal did not make is nil, and a kernel bound to nil
        // writes nowhere: the block runs on the CPU instead.
        bool made = (inlineArgs || args != (pointer)0) && (l.dz == (i64)0 || flagB != (pointer)0);
        for (u32 i = (u32)0; i < narr; i = i + (u32)1)
            made = made && arrs[i] != (pointer)0;
        for (u32 i = (u32)0; i < nbuf; i = i + (u32)1)
            made = made && bufs[i] != (pointer)0;
        for (u32 i = (u32)0; i < nglob; i = i + (u32)1)
            made = made && globs[i] != (pointer)0;
        for (u32 i = (u32)0; i < nred; i = i + (u32)1)
            made = made && reds[i] != (pointer)0;
        if (!made)
            {
            for (u32 i = (u32)0; i < nbuf; i = i + (u32)1)
                if (bufs[i] != (pointer)0)
                    send0(bufs[i], sel("release"));
            for (u32 i = (u32)0; i < nglob; i = i + (u32)1)
                if (globs[i] != (pointer)0)
                    send0(globs[i], sel("release"));
            for (u32 i = (u32)0; i < nred; i = i + (u32)1)
                if (reds[i] != (pointer)0)
                    send0(reds[i], sel("release"));
            for (u32 i = (u32)0; i < narr; i = i + (u32)1)
                {
                if (arrs[i] != (pointer)0)
                    send0(arrs[i], sel("release"));
                l.arrDrop(i, *(pointer*)(obj + l.arrOff[i]), arrWide[i]);
                }
            if (args != (pointer)0)
                send0(args, sel("release"));
            if (flagB != (pointer)0)
                send0(flagB, sel("release"));
            return ParDevice.cpu("Metal could not make one of its buffers");
            }

        // Deferred completion (#1322): a run with nothing to fold on the host
        // (no reduction, no array reduction) whose every array the GPU shares
        // in place may return once committed; its arrays are parked until the
        // pending runs are drained. Any other run drains them first, so the
        // pending runs end, and report, in order.
        bool deferRun = nred == (u32)0 && narr == (u32)0;
        pointer dhosts[32];
        u32 ndh = (u32)0;
        for (u32 i = (u32)0; i < nbuf && deferRun; i = i + (u32)1)
            {
            deferRun = bufShared[i];
            dhosts[ndh] = *(pointer*)(obj + l.bufOff[i]);
            ndh = ndh + (u32)1;
            }
        for (u32 i = (u32)0; i < nglob && deferRun; i = i + (u32)1)
            {
            deferRun = globShared[i];
            dhosts[ndh] = l.globPtr[i];
            ndh = ndh + (u32)1;
            }
        if (deferRun)
            deferRun = ParDevice.deferBegin(proto, &dhosts[0], ndh);
        if (!deferRun)
            ParDevice.deferDrain();

        pointer cb = send0(_queue, sel("commandBuffer"));
        pointer enc = send0(cb, sel("computeCommandEncoder"));
        ((parMsgP_t*)_send)(enc, sel("setComputePipelineState:"), pso);
        parMsgSetBytes_t* setBytes = (parMsgSetBytes_t*)_send;
        if (inlineArgs)
            setBytes(enc, sel("setBytes:length:atIndex:"), (pointer)obj, (u64)l.size, (u64)0);
        else
            setBuf(enc, sel("setBuffer:offset:atIndex:"), args, (u64)0, (u64)0);
        setBytes(enc, sel("setBytes:length:atIndex:"), (pointer)&span[0], (u64)32, (u64)1);
        u64 slot = (u64)2;
        for (u32 i = (u32)0; i < nbuf; i = i + (u32)1)
            {
            setBuf(enc, sel("setBuffer:offset:atIndex:"), bufs[i], bufAt[i], slot);
            slot = slot + (u64)1;
            }
        for (u32 i = (u32)0; i < nglob; i = i + (u32)1)
            {
            setBuf(enc, sel("setBuffer:offset:atIndex:"), globs[i], globAt[i], slot);
            slot = slot + (u64)1;
            }
        for (u32 i = (u32)0; i < nred; i = i + (u32)1)
            {
            setBuf(enc, sel("setBuffer:offset:atIndex:"), reds[i], (u64)0, slot);
            slot = slot + (u64)1;
            }
        for (u32 i = (u32)0; i < narr; i = i + (u32)1)
            {
            setBuf(enc, sel("setBuffer:offset:atIndex:"), arrs[i], arrAt[i], slot);
            slot = slot + (u64)1;
            }
        if (flagB != (pointer)0)
            {
            setBuf(enc, sel("setBuffer:offset:atIndex:"), flagB, (u64)0, slot);
            slot = slot + (u64)1;
            }
        u64 width = ((parMsgU_t*)_send)(pso, sel("maxTotalThreadsPerThreadgroup"));
        ParMTLSize grid;
        grid.w = (u64)threads;
        grid.h = (u64)1;
        grid.d = (u64)1;
        ParMTLSize group;
        group.w = width < (u64)threads ? width : (u64)threads;
        group.h = (u64)1;
        group.d = (u64)1;
        if (tiled)
            {
            grid.w = (u64)mmGx;
            grid.h = (u64)mmGy;
            group.w = (u64)256;
            ((parMsgDispatch_t*)_send)(enc, sel("dispatchThreadgroups:threadsPerThreadgroup:"), &grid, &group);
            }
        else if (l.devred != (i64)0)
            {
            // A kernel that reduces on the device (bug 645) needs whole
            // threadgroups of 256: one partial each, every slot written. The
            // threads past the range hold their starting values.
            grid.w = (u64)l.nparts;
            group.w = (u64)256;
            ((parMsgDispatch_t*)_send)(enc, sel("dispatchThreadgroups:threadsPerThreadgroup:"), &grid, &group);
            }
        else if (l.arrTg != (i64)0)
            {
            // A threadgroup copy of an array is filled and folded by every
            // thread of the group, so the groups are whole; the threads past
            // the range do no items.
            group.w = width;
            grid.w = ((u64)threads + width - (u64)1) / width;
            ((parMsgDispatch_t*)_send)(enc, sel("dispatchThreadgroups:threadsPerThreadgroup:"), &grid, &group);
            }
        else
            {
            // A thread's work does not depend on its group here, so a grid
            // of few threads goes in smaller groups, at least 64 of them
            // where a group keeps 32 threads: in groups as wide as the
            // pipeline allows (1024), the 1024 outputs of a one-row product
            // ran as one group, on one of the GPU's cores (#2189).
            while (group.w > (u64)32 && (u64)threads < group.w * (u64)64)
                group.w = group.w / (u64)2;
            ((parMsgDispatch_t*)_send)(enc, sel("dispatchThreads:threadsPerThreadgroup:"), &grid, &group);
            }
        // And when the module has a fold kernel, one more dispatch combines the
        // partials on the device (bug 645). The buffer barrier is the memory
        // dependency; the dispatch boundary is the execution one. The bindings
        // stay as they are — Metal keeps them across a pipeline change.
        if (l.devlast != (i64)0)
            {
            pointer fpso = foldPipeline(src);
            if (fpso != (pointer)0)
                {
                ((parMsgP_t*)_send)(enc, sel("setComputePipelineState:"), fpso);
                ((parMsgSetU_t*)_send)(enc, sel("memoryBarrierWithScope:"), (u64)1);   // MTLBarrierScopeBuffers
                ParMTLSize fgrid;
                fgrid.w = (u64)1; fgrid.h = (u64)1; fgrid.d = (u64)1;
                ParMTLSize fgroup;
                fgroup.w = (u64)256; fgroup.h = (u64)1; fgroup.d = (u64)1;
                ((parMsgDispatch_t*)_send)(enc, sel("dispatchThreadgroups:threadsPerThreadgroup:"), &fgrid, &fgroup);
                }
            }
        send0(enc, sel("endEncoding"));
        if (deferRun)
            {
            // Kept past the run: retained, released by finish.
            send0(cb, sel("retain"));
            send0(cb, sel("commit"));
            ParMetalDeferred* e = new ParMetalDeferred();
            e.cb = cb;
            e.flagB = flagB;
            e.args = args;
            e.nbuf = nbuf;
            for (u32 i = (u32)0; i < nbuf; i = i + (u32)1)
                e.bufs[i] = bufs[i];
            e.nglob = nglob;
            for (u32 i = (u32)0; i < nglob; i = i + (u32)1)
                e.globs[i] = globs[i];
            e.l = l;
            e.proto = proto;
            e.started = started;
            ParDevice.deferAdd(e);
            if (ParDevice.reporting())
                Log.info("par: %s: committed, not waited for (#1322)", proto.parName());
            return true;
            }
        send0(cb, sel("commit"));
        send0(cb, sel("waitUntilCompleted"));
        // An item divided by zero: the program stops, as on the CPU, at the
        // first a serial run meets.
        if (flagB != (pointer)0)
            {
            u32* hit = (u32*)send0(flagB, sel("contents"));
            ParDevice.dzCheck(l, hit);
            send0(flagB, sel("release"));
            }

        // The arrays come back; each thread's partials fold in thread order.
        for (u32 i = (u32)0; i < nbuf; i = i + (u32)1)
            {
            pointer host = *(pointer*)(obj + l.bufOff[i]);
            if (l.bufIn[i] == (i64)0 && !bufShared[i])
                memcpy(host, send0(bufs[i], sel("contents")), (u64)l.bufLen[i]);
            send0(bufs[i], sel("release"));
            }
        for (u32 i = (u32)0; i < nglob; i = i + (u32)1)
            {
            if (l.globIn[i] == (i64)0 && !globShared[i])
                memcpy(l.globPtr[i], send0(globs[i], sel("contents")), (u64)l.globLen[i]);
            send0(globs[i], sel("release"));
            }
        for (u32 i = (u32)0; i < narr; i = i + (u32)1)
            {
            pointer host = *(pointer*)(obj + l.arrOff[i]);
            if (!arrShared[i])
                memcpy(arrWide[i], send0(arrs[i], sel("contents")), (u64)l.arrLen[i]);
            l.arrOut(i, host, arrWide[i]);
            ParDevice.wrote(host);
            send0(arrs[i], sel("release"));
            }
        u8* parts[16];
        for (u32 i = (u32)0; i < nred; i = i + (u32)1)
            parts[i] = (u8*)send0(reds[i], sel("contents"));
        l.fold(proto, &parts[0]);
        for (u32 i = (u32)0; i < nred; i = i + (u32)1)
            send0(reds[i], sel("release"));
        if (args != (pointer)0)
            send0(args, sel("release"));
        // For auto: the whole run (copies in and out included), without the
        // one-off pipeline build; for XC_PAR_REPORT, the GPU's own time too.
        i64 took = ParDevice.nowUs() - started;
        double t0 = ((parMsgD_t*)_send)(cb, sel("GPUStartTime"));
        double t1 = ((parMsgD_t*)_send)(cb, sel("GPUEndTime"));
        ParDevice.ranOnGpu(proto, l, took, (i64)((t1 - t0) * 1000000.0));
        return true;
        }
    }

// The Metal GPU as a worker on the tile queue (par-tiles-and-devices.md
// step 3). Apple silicon shares memory with the CPU, so a run copies each
// buffer into a shared MTLBuffer ONCE (what a single shot does) and each
// tile is a dispatch over its own span of the same buffers; a tile's
// written slices are copied back to the host as it finishes, while later
// tiles run, and its partials fold as a chunk copy. What this buys on a Mac
// is the GPU and the CPU pool splitting one range, and the read-back
// overlapping the kernels.
class ParMetalWorker : ParWorker
    {
    bool _ready;
    pointer _pso;
    pointer _fpso;
    ParChunk* _proto;
    ParLayout* _l;
    pointer _args;          // the object as it was before any fold
    pointer _bufs[16];
    pointer _globs[16];
    bool _globShared[16];
    u64 _globAt[16];
    pointer _span[PAR_MTL_DEPTH];
    pointer _reds[PAR_MTL_DEPTH * 16];
    pointer _cb[PAR_MTL_DEPTH];
    ParTile* _slotTile[PAR_MTL_DEPTH];
    i64 _slotStart[PAR_MTL_DEPTH];
    u32 _nextSlot;
    u32 _oldest;
    u32 _inFlight;
    bool _bufShared[16];      // captured array i is a page-aligned block the GPU shares in place
    u64 _bufAt[16];           // and the pointer's offset into that block

    String* identity(void)
        {
        return ParMetal.identity();
        }
    u32 depth(void)
        {
        return (u32)PAR_MTL_DEPTH;
        }
    u8* section(u8* src)
        {
        return ParDevice.sectionFor(src, "msl", true, (String*)0);
        }
    i64 floor(void)
        {
        return (i64)4096;
        }
    bool holds(ParChunk* proto, u8* src, ParLayout* l)
        {
        src = ParDevice.sectionFor(src, "msl", true, (String*)0);
        if (src == (u8*)0 || l == (ParLayout*)0 || !ParMetal.start())
            return false;
        // The block laid out from this worker's own section.
        l = ParDevice.workerLayout(proto, src, l);
        if (l == (ParLayout*)0)
            return false;
        pointer pso = ParMetal.pipeline(src);
        if (pso == (pointer)0)
            return false;
        if (l.devred != (i64)0 && ((parMsgU_t*)gMtlSend)(pso, ParMetal.sel("maxTotalThreadsPerThreadgroup")) < (u64)256)
            return false;
        // An array reduction runs in one launch on one device.
        if (l.narr > (u32)0)
            return false;
        // So does a block with a divide-by-zero flag word: the single launch
        // binds and reads it (ParMetal.run).
        if (l.dz != (i64)0)
            return false;
        // Every written buffer needs a footprint, so a tile knows which slice
        // to copy back; a read-only one is whole in any case, and a `simd:`
        // block the GPU shares in place has nothing to copy.
        for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1)
            if (l.bufIn[i] == (i64)0 && l.bufFp[i] == (i64)0
                && !ParMetal.isShared(*(pointer*)(proto.objBytes() + l.bufOff[i])))
                return false;
        for (u32 i = (u32)0; i < l.nglob; i = i + (u32)1)
            if (l.globIn[i] == (i64)0 && l.globFp[i] == (i64)0)
                return false;
        return true;
        }

    bool prepare(ParChunk* proto, u8* src, ParLayout* l, i64 tile)
        {
        parMsgBytes_t* withBytes = (parMsgBytes_t*)gMtlSend;
        parMsgLen_t* withLen = (parMsgLen_t*)gMtlSend;
        src = ParDevice.sectionFor(src, "msl", true, (String*)0);
        if (src == (u8*)0)
            return false;
        _proto = proto;
        _l = ParDevice.workerLayout(proto, src, l);
        if (_l == (ParLayout*)0)
            return false;
        l = _l;
        _pso = ParMetal.pipeline(src);
        _fpso = l.devlast != (i64)0 ? ParMetal.foldPipeline(src) : (pointer)0;
        if (_pso == (pointer)0)
            return false;
        u8* obj = proto.objBytes();
        _args = withBytes(gMtlDev, ParMetal.sel("newBufferWithBytes:length:options:"), (pointer)obj, (u64)l.size, (u64)0);
        for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1)
            _bufs[i] = ParMetal.bufferFor(*(pointer*)(obj + l.bufOff[i]), (u64)l.bufLen[i], &_bufShared[i], &_bufAt[i]);
        for (u32 i = (u32)0; i < l.nglob; i = i + (u32)1)
            {
            _globShared[i] = false;
            _globAt[i] = (u64)0;
            if (ParMetal.isShared(l.globPtr[i]))
                _globs[i] = ParMetal.bufferFor(l.globPtr[i], (u64)l.globLen[i], &_globShared[i], &_globAt[i]);
            else
                _globs[i] = withBytes(gMtlDev, ParMetal.sel("newBufferWithBytes:length:options:"), l.globPtr[i], (u64)l.globLen[i], (u64)0);
            }
        // A buffer Metal did not make (nil): this worker takes no tiles.
        bool made = _args != (pointer)0;
        for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1)
            made = made && _bufs[i] != (pointer)0;
        for (u32 i = (u32)0; i < l.nglob; i = i + (u32)1)
            made = made && _globs[i] != (pointer)0;
        if (!made)
            {
            parMsg0_t* send0 = (parMsg0_t*)gMtlSend;
            for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1)
                if (_bufs[i] != (pointer)0)
                    send0(_bufs[i], ParMetal.sel("release"));
            for (u32 i = (u32)0; i < l.nglob; i = i + (u32)1)
                if (_globs[i] != (pointer)0)
                    send0(_globs[i], ParMetal.sel("release"));
            if (_args != (pointer)0)
                send0(_args, ParMetal.sel("release"));
            _proto = (ParChunk*)0;
            _l = (ParLayout*)0;
            return false;
            }
        l.plan(0, tile);
        for (u32 d = (u32)0; d < (u32)PAR_MTL_DEPTH; d = d + (u32)1)
            {
            _span[d] = withLen(gMtlDev, ParMetal.sel("newBufferWithLength:options:"), (u64)32, (u64)0);
            for (u32 r = (u32)0; r < l.nred; r = r + (u32)1)
                _reds[d * (u32)16 + r] = withLen(gMtlDev, ParMetal.sel("newBufferWithLength:options:"), (u64)(l.nparts * l.redStride[r]), (u64)0);
            _slotTile[d] = (ParTile*)0;
            _cb[d] = (pointer)0;
            }
        _nextSlot = (u32)0;
        _oldest = (u32)0;
        _inFlight = (u32)0;
        _ready = true;
        return true;
        }

    void finish(void)
        {
        parMsg0_t* send0 = (parMsg0_t*)gMtlSend;
        if (!_ready)
            return;
        ParLayout* l = _l;
        for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1)
            send0(_bufs[i], ParMetal.sel("release"));
        for (u32 i = (u32)0; i < l.nglob; i = i + (u32)1)
            send0(_globs[i], ParMetal.sel("release"));
        for (u32 d = (u32)0; d < (u32)PAR_MTL_DEPTH; d = d + (u32)1)
            {
            send0(_span[d], ParMetal.sel("release"));
            for (u32 r = (u32)0; r < l.nred; r = r + (u32)1)
                send0(_reds[d * (u32)16 + r], ParMetal.sel("release"));
            }
        send0(_args, ParMetal.sel("release"));
        _ready = false;
        _proto = (ParChunk*)0;
        _l = (ParLayout*)0;
        }

    // Metal's working-set figure and what it has allocated now.
    void memory(u64* total, u64* free)
        {
        *total = (u64)0;
        *free = (u64)0;
        if (gMtlDev == (pointer)0)
            return;
        u64 max = ((parMsgU_t*)gMtlSend)(gMtlDev, ParMetal.sel("recommendedMaxWorkingSetSize"));
        u64 used = ((parMsgU_t*)gMtlSend)(gMtlDev, ParMetal.sel("currentAllocatedSize"));
        *total = max;
        *free = used < max ? max - used : (u64)0;
        }
    bool take(ParTile* t, ParChunk* proto, u8* src, ParLayout* l)
        {
        if (!_ready || _inFlight >= (u32)PAR_MTL_DEPTH)
            return false;
        l = _l;
        parMsg0_t* send0 = (parMsg0_t*)gMtlSend;
        parMsgSetBuf_t* setBuf = (parMsgSetBuf_t*)gMtlSend;
        u32 d = _nextSlot;
        l.plan(t.lo, t.hi);
        i64* span = (i64*)send0(_span[d], ParMetal.sel("contents"));
        span[0] = l.spanLo(t.lo);
        span[1] = l.spanHi(t.hi);
        span[2] = l.per;
        span[3] = l.nparts;
        pointer cb = send0(gMtlQueue, ParMetal.sel("commandBuffer"));
        pointer enc = send0(cb, ParMetal.sel("computeCommandEncoder"));
        ((parMsgP_t*)gMtlSend)(enc, ParMetal.sel("setComputePipelineState:"), _pso);
        setBuf(enc, ParMetal.sel("setBuffer:offset:atIndex:"), _args, (u64)0, (u64)0);
        setBuf(enc, ParMetal.sel("setBuffer:offset:atIndex:"), _span[d], (u64)0, (u64)1);
        u64 slot = (u64)2;
        for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1)
            {
            setBuf(enc, ParMetal.sel("setBuffer:offset:atIndex:"), _bufs[i], _bufAt[i], slot);
            slot = slot + (u64)1;
            }
        for (u32 i = (u32)0; i < l.nglob; i = i + (u32)1)
            {
            setBuf(enc, ParMetal.sel("setBuffer:offset:atIndex:"), _globs[i], _globAt[i], slot);
            slot = slot + (u64)1;
            }
        for (u32 r = (u32)0; r < l.nred; r = r + (u32)1)
            {
            setBuf(enc, ParMetal.sel("setBuffer:offset:atIndex:"), _reds[d * (u32)16 + r], (u64)0, slot);
            slot = slot + (u64)1;
            }
        u64 width = ((parMsgU_t*)gMtlSend)(_pso, ParMetal.sel("maxTotalThreadsPerThreadgroup"));
        ParMTLSize grid;
        grid.w = (u64)l.threads;
        grid.h = (u64)1;
        grid.d = (u64)1;
        ParMTLSize group;
        group.w = width < (u64)l.threads ? width : (u64)l.threads;
        group.h = (u64)1;
        group.d = (u64)1;
        if (l.devred != (i64)0)
            {
            grid.w = (u64)l.nparts;
            group.w = (u64)256;
            ((parMsgDispatch_t*)gMtlSend)(enc, ParMetal.sel("dispatchThreadgroups:threadsPerThreadgroup:"), &grid, &group);
            }
        else
            ((parMsgDispatch_t*)gMtlSend)(enc, ParMetal.sel("dispatchThreads:threadsPerThreadgroup:"), &grid, &group);
        // A fixed-order block's tile keeps its workgroups' partials, each a
        // 256-item group of the block's (#2118 part 3): no device fold. Raw
        // partials (a daemon's) carry them all, with their count.
        if (l.devlast != (i64)0 && _fpso != (pointer)0 && l.tree == (i64)0)
            {
            ((parMsgP_t*)gMtlSend)(enc, ParMetal.sel("setComputePipelineState:"), _fpso);
            ((parMsgSetU_t*)gMtlSend)(enc, ParMetal.sel("memoryBarrierWithScope:"), (u64)1);
            ParMTLSize fgrid;
            fgrid.w = (u64)1; fgrid.h = (u64)1; fgrid.d = (u64)1;
            ParMTLSize fgroup;
            fgroup.w = (u64)256; fgroup.h = (u64)1; fgroup.d = (u64)1;
            ((parMsgDispatch_t*)gMtlSend)(enc, ParMetal.sel("dispatchThreadgroups:threadsPerThreadgroup:"), &fgrid, &fgroup);
            }
        send0(enc, ParMetal.sel("endEncoding"));
        send0(cb, ParMetal.sel("retain"));
        send0(cb, ParMetal.sel("commit"));
        _cb[d] = cb;
        _slotTile[d] = t;
        _slotStart[d] = ParDevice.nowUs();
        t.worker = (ParWorker*)self;
        _nextSlot = (d + (u32)1) % (u32)PAR_MTL_DEPTH;
        _inFlight = _inFlight + (u32)1;
        return true;
        }

    // The oldest slot's tile, finished: its written slices back to the host,
    // its partials into a chunk copy.
    ParTile* complete(u32 d)
        {
        parMsg0_t* send0 = (parMsg0_t*)gMtlSend;
        ParTile* t = _slotTile[d];
        ParLayout* l = _l;
        u8* obj = _proto.objBytes();
        for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1)
            {
            if (l.bufIn[i] != (i64)0 || l.bufFp[i] == (i64)0 || _bufShared[i])
                continue;
            i64 count = l.bufLen[i] / l.bufElem[i];
            i64 e0 = ParTiles.sliceLo(l.bufFpK[i], l.bufFpLo[i], t.lo, count);
            i64 e1 = ParTiles.sliceHi(l.bufFpK[i], l.bufFpHi[i], t.hi, count);
            if (e1 > e0)
                memcpy((pointer)(*(u8**)(obj + l.bufOff[i]) + e0 * l.bufElem[i]),
                       (pointer)((u8*)send0(_bufs[i], ParMetal.sel("contents")) + e0 * l.bufElem[i]), (u64)((e1 - e0) * l.bufElem[i]));
            }
        for (u32 i = (u32)0; i < l.nglob; i = i + (u32)1)
            {
            if (l.globIn[i] != (i64)0 || l.globFp[i] == (i64)0 || _globShared[i])
                continue;
            i64 count = l.globLen[i] / l.globElem[i];
            i64 e0 = ParTiles.sliceLo(l.globFpK[i], l.globFpLo[i], t.lo, count);
            i64 e1 = ParTiles.sliceHi(l.globFpK[i], l.globFpHi[i], t.hi, count);
            if (e1 > e0)
                memcpy((pointer)((u8*)l.globPtr[i] + e0 * l.globElem[i]),
                       (pointer)((u8*)send0(_globs[i], ParMetal.sel("contents")) + e0 * l.globElem[i]), (u64)((e1 - e0) * l.globElem[i]));
            }
        if (l.nred > (u32)0)
            {
            l.plan(t.lo, t.hi);
            u8* parts[16];
            for (u32 r = (u32)0; r < l.nred; r = r + (u32)1)
                parts[r] = (u8*)send0(_reds[d * (u32)16 + r], ParMetal.sel("contents"));
            if (_proto.rawPartials())
                {
                t.raw = Data.withLength((u32)0);
                for (u32 r = (u32)0; r < l.nred; r = r + (u32)1)
                    t.raw.appendBytes(parts[r], (u32)((l.tree != (i64)0 ? l.nparts : l.nback) * l.redStride[r]));
                }
            else if (l.tree != (i64)0)
                t.partial = l.treeTile(_proto, &parts[0], t.lo);
            else
                {
                ParChunk* c = _proto.copyChunk();
                l.fold(c, &parts[0]);
                t.partial = c;
                }
            }
        send0(_cb[d], ParMetal.sel("release"));
        _cb[d] = (pointer)0;
        t.done = true;
        t.usTaken = ParDevice.nowUs() - _slotStart[d];
        _slotTile[d] = (ParTile*)0;
        _oldest = (d + (u32)1) % (u32)PAR_MTL_DEPTH;
        _inFlight = _inFlight - (u32)1;
        return t;
        }

    ParTile* poll(void)
        {
        if (_inFlight == (u32)0)
            return (ParTile*)0;
        u32 d = _oldest;
        // MTLCommandBufferStatus: 4 completed, 5 error.
        u64 st = ((parMsgU_t*)gMtlSend)(_cb[d], ParMetal.sel("status"));
        if (st < (u64)4)
            return (ParTile*)0;
        if (st == (u64)5)
            Log.error("par: a Metal tile failed");
        return complete(d);
        }

    bool waits(void)
        {
        return true;
        }
    bool waitFor(ParTile* t)
        {
        for (u32 d = (u32)0; d < (u32)PAR_MTL_DEPTH; d = d + (u32)1)
            if (_slotTile[d] == t)
                {
                ((parMsg0_t*)gMtlSend)(_cb[d], ParMetal.sel("waitUntilCompleted"));
                return true;
                }
        return false;
        }

    void drain(void)
        {
        parMsg0_t* send0 = (parMsg0_t*)gMtlSend;
        while (_inFlight > (u32)0)
            {
            send0(_cb[_oldest], ParMetal.sel("waitUntilCompleted"));
            complete(_oldest);
            }
        }
    }

// A deferred Metal run (#1322): what the end of ParMetal.run does, done when
// the pending runs are drained. Every array of it was shared in place, so
// nothing is copied back: the error flag is read (a divide by zero stops the
// program, status 70, naming the block, now rather than at the run), the
// buffers are released, and the run is timed by the GPU's own clock.
class ParMetalDeferred : ParDeferred
    {
    pointer cb;
    pointer flagB;
    pointer args;           // 0: the object went in the command (setBytes)
    pointer bufs[16];
    u32 nbuf;
    pointer globs[16];
    u32 nglob;
    ParLayout* l;
    ParChunk* proto;
    i64 started;

    void finish(void)
        {
        parMsg0_t* send0 = (parMsg0_t*)gMtlSend;
        send0(cb, ParMetal.sel("waitUntilCompleted"));
        // MTLCommandBufferStatus 5: an error.
        if (((parMsgU_t*)gMtlSend)(cb, ParMetal.sel("status")) == (u64)5)
            Log.error("par: the GPU run of %s failed", proto.parName());
        if (flagB != (pointer)0)
            {
            u32* hit = (u32*)send0(flagB, ParMetal.sel("contents"));
            ParDevice.dzCheck(l, hit);
            send0(flagB, ParMetal.sel("release"));
            }
        for (u32 i = (u32)0; i < nbuf; i = i + (u32)1)
            send0(bufs[i], ParMetal.sel("release"));
        for (u32 i = (u32)0; i < nglob; i = i + (u32)1)
            send0(globs[i], ParMetal.sel("release"));
        if (args != (pointer)0)
            send0(args, ParMetal.sel("release"));
        double t0 = ((parMsgD_t*)gMtlSend)(cb, ParMetal.sel("GPUStartTime"));
        double t1 = ((parMsgD_t*)gMtlSend)(cb, ParMetal.sel("GPUEndTime"));
        i64 gpuUs = (i64)((t1 - t0) * 1000000.0);
        send0(cb, ParMetal.sel("release"));
        ParDevice.ranOnGpu(proto, l, gpuUs, gpuUs);
        }
    }
