// Par.xc — the CPU runtime behind `par` blocks.
//
// The compiler turns each `par` block into a subclass of ParChunk whose ivars
// are the values the block captured (an array as a pointer to its first
// element), whose reduction variables start at their operator's identity, and
// whose run() is the block's loop over [lo, hi). Par.run splits the range into
// one contiguous chunk per thread, runs them, and folds every chunk's
// reductions into the first in chunk order — so integer reductions are exact
// and the same whatever the thread count.
//
// XC_PAR_THREADS=<n> sets the thread count for one run (1: no threads at all).
// On Linux the threads are pinned, one a CPU of the process's allowed set;
// XC_PAR_PIN=0 leaves them unpinned (ParCpuLanes.pinCpus).
// Targets without threads (xt6502, m68k, wasm32) run the whole range on the
// calling thread: a `par` block compiles everywhere and is sequential there.
// The 6502 and the m68k take only what their serial Par uses: no
// Foundation, and none of the outlined blocks' classes below (#1048).
#if !(ARCH_6502 || ARCH_m68k)
#import "Foundation.xc"
#endif
#if !(ARCH_6502 || ARCH_m68k || ARCH_wasm32)
#import "Thread.xc"
#import "Mutex.xc"
#import "Atomic.xc"
#import "PlatformCore.xc"
#endif
// A GPU runtime: Metal on macOS (Apple silicon), Vulkan on Linux and Windows,
// CUDA's driver on Windows and on Linux in a dynamically linked program
// (NVIDIA). Each runs a block on the GPU when ParDevice chooses it.
// PAR_CPU_ONLY (--par-devices=cpu with the runtime compiled into the
// program, #1995): no GPU or remote back end is compiled in at all.
#if OS_macos && !PAR_CPU_ONLY
#import "ParMetal.xc"
#endif
#if (ARCH_x86_64 || OS_linux || OS_android) && !PAR_CPU_ONLY
#import "ParVulkan.xc"
#endif
#if (OS_windows || (ARCH_x86_64 && LIBC_glibc && !OS_android)) && !PAR_CPU_ONLY
#import "ParCuda.xc"
#endif
#if PAR_CPU_ONLY && !(ARCH_6502 || ARCH_m68k || ARCH_wasm32)
// ParVulkan and ParCuda bring it otherwise, and ParTiles' workers name its
// types (ParLayout).
#import "ParDevice.xc"
#endif
#if !(ARCH_6502 || ARCH_m68k || ARCH_wasm32)
#import "ParTiles.xc"
#endif
#if ARCH_wasm32 && !PAR_CPU_ONLY
#import "ParWebGpu.xc"
#endif
// The tiled, threaded driver of a recognised matrix multiply (idiom-matmul):
// on the rows with a matrix kernel.
#if (ARCH_arm64 && !OS_ios && !OS_android) || (ARCH_x86_64 && !OS_windows)
#import "ParGemm.xc"
#endif

#if !(ARCH_6502 || ARCH_m68k)
i32 _xt_atomic_cas_i32(pointer slot, i32 expected, i32 desired);
void _xt_atomic_store_i32(pointer slot, i32 v);
#endif
#if (ARCH_arm64 && !OS_ios) || ARCH_x86_64
i32 _xt_atomic_load_i32(pointer slot);
#endif
#if !(ARCH_6502 || ARCH_m68k || ARCH_wasm32)
pointer _xt_atomic_load_ptr(pointer slot);
void _xt_atomic_store_ptr(pointer slot, pointer v);
#endif
// 1 while a thread's block holds the runtime (Par.run).
i32 gParActive;
// The CPU path's last run used one thread (Par.runCpu, Par.noteOneThread).
bool gParRanOne;
// The small path (#957): a run that takes under PAR_SMALL_US on one thread
// is one no other device can finish sooner: the CPU's own threads cost more
// than that to wake and join (25 to 45 us on an M4 Max and on an x86-64
// desktop), and a GPU's dispatch more still.
// PAR_SMALL_OPS is how many of the operations the compiler counts in an
// item (` ops=`) a run may hold and still be known to be that small, at a
// nanosecond an operation; a vectorised map does dozens in a nanosecond.
#define PAR_SMALL_US 20
#define PAR_SMALL_OPS 20000
// A run on the CPU's lanes under PAR_LANES_TRY_US lets its size take one timed
// run on this thread instead, kept when it is the faster (#1103). The cap
// bounds that trial: an item so large that a run took longer is no small run.
#define PAR_LANES_TRY_US 2000

#if ARCH_arm64 || ARCH_x86_64 || OS_windows
// The bytes from p to the end of the page-aligned heap block it points into,
// or -1 outside every such block (the runtime's registry, rt.c).
i64 _xtc_simd_span(pointer p);
// An array reduction's private copies (ParFnChunk.arrNew, arrMerge).
pointer malloc(u64 n);
void free(pointer p);
pointer memset(pointer dst, i32 c, u64 n);
#endif
#if ARCH_wasm32
// The same, from the registry the wasm32 allocator keeps of its blocks of
// 64 KB and more (#1544).
i64 _xtc_simd_span(pointer p);
#endif

// Two C strings equal: how a block's generated gpuGlobal() finds a global by
// the name its Metal kernel gives it.
bool parSameName(u8* a, u8* b)
    {
    u32 i = (u32)0;
    while (a[i] != (u8)0 && a[i] == b[i])
        i = i + (u32)1;
    return a[i] == b[i];
    }

class ParChunk : Object
    {
    i64 lo;
    i64 hi;

    // Generated per block.
    void run(void)
        {
        }

    // A float + or * reduction's fixed order under :goal(accuracy) (#2118):
    // such a block overrides treeOrder() and runTree(), which computes its
    // items as 256-item chunks combined by a fixed tree (Par.chunkTree…) and
    // keeps its running value too. The CPU's paths call cpuRun() and cut the
    // range on chunk boundaries (Par.cutFor); the block's site folds the
    // chunks when every piece took the tree, and its running value otherwise
    // (a GPU's or a tile's run). Methods only: a field here would move the
    // block's own, which its GPU tag numbers.
    bool treeOrder(void)
        {
        return false;
        }
    void runTree(void)
        {
        run();
        }
    void cpuRun(void)
        {
        if (treeOrder())
            runTree();
        else
            run();
        }
    // A fixed-order block cut into tiles (#2118 part 3): treeBegin() before
    // the tiles; treeGroup(lo, g) stores the 256-item group starting at item
    // lo, held in g's reductions, into the block's group values. Nothing for
    // any other block.
    void treeBegin(void)
        {
        }
    void treeGroup(i64 lo, ParChunk* g)
        {
        }
    ParChunk* copyChunk(void)
        {
        return (ParChunk*)0;
        }
    void merge(ParChunk* other)
        {
        }

    // For the GPU (generated per block): the kernel's Metal source, or "" when
    // the block cannot run there, and the byte length of own ivar k when it is
    // a captured array, else -1.
    u8* gpuSource(void)
        {
        return "";
        }
    i64 gpuLength(i32 k)
        {
        return (i64)0 - (i64)1;
        }
    // Generated too: the block's name (its source name, or file:line).
    // The block's :device(…), its developer's default device (ParDevice's
    // code: cpu 1, gpu 2, gpus 3, all 4), or 0 when it has none. The
    // desugaring overrides it only for a block that says one.
    i32 defaultDevice(void)
        {
        return (i32)0;
        }
    // True for a block that can run only once per program run (outside
    // every loop, reached only from main); the compiler overrides it for
    // those, so the probe can say so. Nothing else depends on it.
    bool runsOnce(void)
        {
        return false;
        }

    u8* parName(void)
        {
        return "par";
        }
    // Generated too: where the global called `name` lives, and its size in
    // bytes; null and -1 for a name the block does not use.
    pointer gpuGlobal(u8* name)
        {
        return (pointer)0;
        }
    // Generated too, for a block that overwrites a global array whole: true
    // for that global's name, so its old contents need not reach the device.
    bool gpuWritesAll(u8* name)
        {
        return false;
        }
    // Generated too, for a block that overwrites a captured array whole: true
    // for own ivar k, so its old contents need not reach the device.
    bool gpuWritesAllOwn(i32 k)
        {
        return false;
        }
    // Generated too: true for own ivar k / the named global when the body only
    // reads that array, so it need not be copied back.
    bool gpuReadsOnly(i32 k)
        {
        return false;
        }
    bool gpuReadsOnlyGlobal(u8* name)
        {
        return false;
        }
    i64 gpuGlobalBytes(u8* name)
        {
        return (i64)0 - (i64)1;
        }

    // The bytes a GPU kernel takes the block object as: this object's own,
    // for a generated block; a worker on another machine (ParRemote.xc)
    // holds the object it was sent as bytes beside a stand-in chunk.
    u8* objBytes(void)
        {
        return (u8*)(pointer)self;
        }
    // Whether a worker should hand a tile's reduction partials back raw, as
    // bytes, instead of folding them into a chunk copy: the remote worker,
    // whose fold happens where the block's class is.
    bool rawPartials(void)
        {
        return false;
        }
    // The block whose auto record a run of this chunk keeps (ParDevice.slotOf):
    // itself; a stand-in for a block (ParSliceChunk), that block.
    ParChunk* recordChunk(void)
        {
        return self;
        }
    // A hand-made block that runs its CPU share [lo, hi) itself, spread over
    // the threads its own way, and says true; Par.runCpu asks it before it
    // splits a run over more than one thread.
    // ParMatVecChunk on x86-64: its work items are its kernel's blocks of 64
    // outputs, where the block's own items (single outputs, shared out
    // equally) cut across them, some 9% slower.
    bool runCpuSelf(i64 lo, i64 hi)
        {
        return false;
        }
    // What a thread runs: a bound method that is never overridden, so the
    // binding is unambiguous, and whose call to run() dispatches to the block.
    void go(void)
        {
        run();
        }
    }

#if !(ARCH_6502 || ARCH_m68k)
// A block the IR outliner made (XC_PAR_PROPOSE=outline; experimental): one
// class for every such block. Its captured values and its reductions'
// accumulators are a byte record, and the three pieces that differ per block
// are methods the compiler replaces in a vtable it makes for the block: body
// (the loop over [lo, hi) on a record), resetCtx (a record's accumulators to
// their identities) and mergeCtx (one record's accumulators folded into
// another's).
class ParFnChunk : ParChunk
    {
    Data* _ctx;
    u8* _name;

    void body(u8* ctx, i64 from, i64 to)
        {
        }
    void resetCtx(u8* ctx)
        {
        }
    void mergeCtx(u8* into, u8* from)
        {
        }
    void run(void)
        {
        body(_ctx.bytes(), lo, hi);
        }
    ParChunk* copyChunk(void)
        {
        ParFnChunk* c = new ParFnChunk();
        // The block's own vtable, so that the copy runs the same body.
        *(pointer*)(pointer)c = *(pointer*)(pointer)self;
        c._ctx = Data.withData(_ctx);
        c._name = _name;
        resetCtx(c._ctx.bytes());
        return (ParChunk*)c;
        }
    void merge(ParChunk* other)
        {
        mergeCtx(_ctx.bytes(), ((ParFnChunk*)other)._ctx.bytes());
        }
    u8* parName(void)
        {
        return _name;
        }
    // A GPU takes the block as its record: the captures, as a generated
    // block's object holds them, and lo and hi where a generated block's
    // object has them (bytes 8 and 16, ParChunk's fields).
    u8* objBytes(void)
        {
        u8* r = _ctx.bytes();
        *(i64*)(pointer)(r + 8) = lo;
        *(i64*)(pointer)(r + 16) = hi;
        return r;
        }
    u8* ctx(void)
        {
        return _ctx.bytes();
        }
    // An array reduction (h[k[i]] += x, or a written block's
    // :reduce(+ h[])): each chunk updates a private copy of the array, which
    // resetCtx or copyChunk makes here, `bytes` bytes each `fill` (the
    // operator's identity: 0, or 0xFF for &).
#if ARCH_arm64 || ARCH_x86_64 || OS_windows
    static u8* arrNew(i64 bytes, u32 fill)
        {
        u8* p = (u8*)malloc((u64)bytes);
        memset((pointer)p, (i32)fill, (u64)bytes);
        return p;
        }
    static void arrFree(u8* p)
        {
        free((pointer)p);
        }
#else
    static u8* arrNew(i64 bytes, u32 fill)
        {
        u32 n = (u32)bytes;
        u8* p = new u8[n];
        for (u32 at = (u32)0; at < n; at = at + (u32)1)
            p[at] = (u8)fill;
        return p;
        }
    static void arrFree(u8* p)
        {
        delete p;
        }
#endif
    // A min or max array reduction's private copy (#143): every element the
    // operator's identity, from the code (arrMerge's): an unsigned min all
    // ones, an unsigned max 0, a signed min the largest value, a signed max
    // the smallest.
    static u8* arrNewFor(i64 code)
        {
        i64 bytes = code >> (i64)8;
        u32 op = (u32)((code >> (i64)4) & (i64)15);
        i64 w = code & (i64)15;
        u8* p = ParFnChunk.arrNew(bytes, op == (u32)5 ? (u32)255 : (u32)0);
        if (op == (u32)7 || op == (u32)8)
            {
            u64 top = (u64)1 << (u64)(w * (i64)8 - (i64)1);
            u64 v = op == (u32)7 ? top - (u64)1 : top;
            for (i64 at = (i64)0; at < bytes; at = at + w)
                ParFnChunk.arrSet(p + at, w, v);
            }
        return p;
        }
    // One chunk's copy folded into another's, or into the array itself at
    // the end of the block, and freed. code: the array's bytes << 8, the
    // operator << 4 (1 +, 2 |, 3 &, 4 ^, 5 unsigned min, 6 unsigned max,
    // 7 signed min, 8 signed max), the element's width in bytes.
    static u8* arrMerge(u8* into, u8* from, i64 code)
        {
        i64 bytes = code >> (i64)8;
        u32 op = (u32)((code >> (i64)4) & (i64)15);
        i64 w = code & (i64)15;
        // A signed element compared as itself: its bits moved up to the top
        // of an i64, so the order is the element's.
        i64 sh = (i64)64 - w * (i64)8;
        for (i64 at = (i64)0; at < bytes; at = at + w)
            {
            u64 a = ParFnChunk.arrGet(into + at, w);
            u64 b = ParFnChunk.arrGet(from + at, w);
            u64 r = (u64)0;
            if (op == (u32)1)
                r = a + b;
            else if (op == (u32)2)
                r = a | b;
            else if (op == (u32)3)
                r = a & b;
            else if (op == (u32)4)
                r = a ^ b;
            else if (op == (u32)5)
                r = b < a ? b : a;
            else if (op == (u32)6)
                r = b > a ? b : a;
            else
                {
                i64 sa = (i64)(a << (u64)sh);
                i64 sb = (i64)(b << (u64)sh);
                r = (op == (u32)7 ? sb < sa : sb > sa) ? b : a;
                }
            ParFnChunk.arrSet(into + at, w, r);
            }
        ParFnChunk.arrFree(from);
        return into;
        }
    static u64 arrGet(u8* p, i64 w)
        {
        if (w == (i64)1)
            return (u64)*p;
        if (w == (i64)2)
            return (u64)*(u16*)(pointer)p;
        if (w == (i64)4)
            return (u64)*(u32*)(pointer)p;
        return *(u64*)(pointer)p;
        }
    static void arrSet(u8* p, i64 w, u64 v)
        {
        if (w == (i64)1)
            *p = (u8)v;
        else if (w == (i64)2)
            *(u16*)(pointer)p = (u16)v;
        else if (w == (i64)4)
            *(u32*)(pointer)p = (u32)v;
        else
            *(u64*)(pointer)p = v;
        }
    static ParFnChunk* make(u32 bytes, u8* name)
        {
        ParFnChunk* c = new ParFnChunk();
        c._ctx = Data.withLength(bytes);
        c._name = name;
        return c;
        }
    // The block over [lo, hi): on the par runtime, or here, serially, where
    // the compiler's check at the call found two of its arrays overlapping.
    static void runOn(ParFnChunk* c, i64 from, i64 to, bool serial)
        {
        if (serial)
            {
            c.lo = from;
            c.hi = to;
            c.run();
            // The record is the runtime's: kept only by the thread that holds
            // it (Par.run), so two threads' blocks never meet in its map.
#if !(ARCH_6502 || ARCH_m68k)
            if (_xt_atomic_cas_i32((pointer)&gParActive, (i32)0, (i32)1) == (i32)0)
                return;
#endif
            ParDevice.ranClear((ParChunk*)c);
            ParDevice.ranAdd((ParChunk*)c, String.withCString("serial"));
#if !(ARCH_6502 || ARCH_m68k)
            _xt_atomic_store_i32((pointer)&gParActive, (i32)0);
#endif
            return;
            }
        // The record holds each accumulator's value from before the loop,
        // where a generated block's object holds its identity (the code
        // after the block folds in the value before). A device takes the
        // record as it is, every thread starting from it, so the block
        // runs from the identity and the value before is folded in after.
        Data* before = Data.withData(c._ctx);
        c.resetCtx(c._ctx.bytes());
        Par.run((ParChunk*)c, from, to);
        c.mergeCtx(before.bytes(), c._ctx.bytes());
        memcpy((pointer)c._ctx.bytes(), (pointer)before.bytes(), (u64)before.length());
        }

    // A running total (#272): the loop stores its accumulator at every
    // element. Its block runs in two passes over 256 slices in order. The
    // first runs each slice from the operator's identity (a copy, as for a
    // reduction), which stores the slice's own running values and leaves its
    // total in the copy's record; the totals are folded in order from the
    // value before the loop, which gives each slice its offset; the second
    // pass combines each slice's offset into what it stored (fixCtx). A short
    // range, or one the call site found overlapping, runs as the loop.
    void fixCtx(u8* off, i64 from, i64 to)
        {
        }
    static void runScanOn(ParFnChunk* c, i64 from, i64 to, bool serial)
        {
        if (serial || to - from < (i64)65536)
            {
            ParFnChunk.runOn(c, from, to, true);
            return;
            }
        u32 k = (u32)256;
        Array* parts = new Array();
        for (u32 j = (u32)0; j < k; j = j + (u32)1)
            {
            ParFnChunk* p = (ParFnChunk*)c.copyChunk();
            p.lo = from + (to - from) * (i64)j / (i64)k;
            p.hi = from + (to - from) * (i64)(j + (u32)1) / (i64)k;
            parts.add((Object*)p);
            }
        ParScanPass* one = ParScanPass.with(c, parts, (Array*)0);
        Par.run((ParChunk*)one, (i64)0, (i64)k);
        Data* run = Data.withData(c._ctx);
        Array* offs = new Array();
        for (u32 j = (u32)0; j < k; j = j + (u32)1)
            {
            offs.add((Object*)Data.withData(run));
            c.mergeCtx(run.bytes(), ((ParFnChunk*)parts.get(j))._ctx.bytes());
            }
        ParScanPass* two = ParScanPass.with(c, parts, offs);
        Par.run((ParChunk*)two, (i64)0, (i64)k);
        memcpy((pointer)c._ctx.bytes(), (pointer)run.bytes(), (u64)run.length());
        }
    // One stored array's slice [from, to) combined with the slice's offset,
    // for a block's fixCtx. code: bits 0-15 the array pointer's byte offset
    // in the record, 16-31 the accumulator's; 32-33 the element's size as
    // log2, 34 signed, 35 float; 36-37 the accumulator's size as log2, 38
    // signed, 39 float; 40-43 the operator (1 +, 2 |, 3 &, 4 ^, 5 min, 6 max).
    // Bit 39 is not read: a float element's accumulator has the element's
    // type, so bit 35 decides.
    static void fixRange(u8* off, i64 from, i64 to, i64 code)
        {
        u8* base = *(u8**)(pointer)(off + (code & (i64)65535));
        u8* ap = off + ((code >> (i64)16) & (i64)65535);
        u32 esz = (u32)1 << (u32)((code >> (i64)32) & (i64)3);
        bool esg = ((code >> (i64)34) & (i64)1) != (i64)0;
        bool efl = ((code >> (i64)35) & (i64)1) != (i64)0;
        u32 asz = (u32)1 << (u32)((code >> (i64)36) & (i64)3);
        bool asg = ((code >> (i64)38) & (i64)1) != (i64)0;
        u32 op = (u32)((code >> (i64)40) & (i64)15);
        if (efl)
            {
            // + only, the accumulator of the element's type.
            if (esz == (u32)4)
                {
                float o = *(float*)(pointer)ap;
                float* e = (float*)(pointer)base;
                for (i64 i = from; i < to; i = i + (i64)1)
                    e[i] = o + e[i];
                }
            else
                {
                double o = *(double*)(pointer)ap;
                double* e = (double*)(pointer)base;
                for (i64 i = from; i < to; i = i + (i64)1)
                    e[i] = o + e[i];
                }
            return;
            }
        // The accumulator, widened by its own signedness.
        i64 a = (i64)0;
        if (asz == (u32)1) a = asg ? (i64)*(i8*)(pointer)ap : (i64)*(u8*)(pointer)ap;
        else if (asz == (u32)2) a = asg ? (i64)*(i16*)(pointer)ap : (i64)*(u16*)(pointer)ap;
        else if (asz == (u32)4) a = asg ? (i64)*(i32*)(pointer)ap : (i64)*(u32*)(pointer)ap;
        else a = *(i64*)(pointer)ap;
        for (i64 i = from; i < to; i = i + (i64)1)
            {
            u8* q = base + i * (i64)esz;
            i64 v = (i64)0;
            if (esz == (u32)1) v = esg ? (i64)*(i8*)(pointer)q : (i64)*(u8*)(pointer)q;
            else if (esz == (u32)2) v = esg ? (i64)*(i16*)(pointer)q : (i64)*(u16*)(pointer)q;
            else if (esz == (u32)4) v = esg ? (i64)*(i32*)(pointer)q : (i64)*(u32*)(pointer)q;
            else v = *(i64*)(pointer)q;
            i64 r = v;
            if (op == (u32)1) r = a + v;
            else if (op == (u32)2) r = a | v;
            else if (op == (u32)3) r = a & v;
            else if (op == (u32)4) r = a ^ v;
            else if (op == (u32)5) r = (esg ? a < v : (u64)a < (u64)v) ? a : v;
            else if (op == (u32)6) r = (esg ? a > v : (u64)a > (u64)v) ? a : v;
            if (esz == (u32)1) *(u8*)(pointer)q = (u8)r;
            else if (esz == (u32)2) *(u16*)(pointer)q = (u16)r;
            else if (esz == (u32)4) *(u32*)(pointer)q = (u32)r;
            else *(i64*)(pointer)q = r;
            }
        }
    }

// A pass of a running total's run (ParFnChunk.runScanOn): work item j is
// slice j. Without offsets it runs the slices (each its own copy); with them
// it combines each slice's offset into what the slice stored.
class ParScanPass : ParChunk
    {
    ParFnChunk* _c;
    Array* _parts;
    Array* _offs;

    static ParScanPass* with(ParFnChunk* c, Array* parts, Array* offs)
        {
        ParScanPass* s = new ParScanPass();
        s._c = c;
        s._parts = parts;
        s._offs = offs;
        return s;
        }
    void run(void)
        {
        for (i64 j = lo; j < hi; j = j + (i64)1)
            {
            ParFnChunk* p = (ParFnChunk*)_parts.get((u32)j);
            if (_offs == (Array*)0)
                p.run();
            else
                _c.fixCtx(((Data*)_offs.get((u32)j)).bytes(), p.lo, p.hi);
            }
        }
    ParChunk* copyChunk(void)
        {
        return (ParChunk*)ParScanPass.with(_c, _parts, _offs);
        }
    void merge(ParChunk* other)
        {
        }
    u8* parName(void)
        {
        return _c.parName();
        }
    }

// Never made. A second class that overrides the three per-block methods, so
// that ParFnChunk's calls to them are dispatched through the vtable (the
// compiler binds a call to a method nothing overrides), which is where a
// block's own vtable puts its versions.
class ParFnChunkBase : ParFnChunk
    {
    void body(u8* ctx, i64 from, i64 to)
        {
        }
    u8* gpuSource(void)
        {
        return "";
        }
    pointer gpuGlobal(u8* name)
        {
        return (pointer)0;
        }
    i64 gpuGlobalBytes(u8* name)
        {
        return (i64)0 - (i64)1;
        }
    i64 gpuLength(i32 k)
        {
        return (i64)0 - (i64)1;
        }
    void resetCtx(u8* ctx)
        {
        }
    void mergeCtx(u8* into, u8* from)
        {
        }
    void fixCtx(u8* off, i64 from, i64 to)
        {
        }
    }

// A block's sliced form (#146, par-fields.md): each field of an array of
// structs the block uses by fields alone is an array of its own on the
// device. This stands in for the block on one device's run: its source is
// the block's sliced sections alone, its object the block's widened by one
// pointer a slice, pointing at a staging copy of that field. The fields read
// are gathered into their slices before the run, those written scattered
// back after it (ParSlice.done). On one device. Where the array of structs
// is a page-aligned block on a host that parks pages, each field's staging
// block is kept from run to run (ParSlice's table): gathered again only when
// the array has changed, and a field written may stay on the device, the
// array parked until it is put back (_keep).
class ParSliceChunk : ParChunk
    {
    bool _keep;         // the staging blocks are the table's, kept
    i64 _ent[16];       // each slice's entry in the table
    i64 _gen[16];       // its array's generation at this run's start
    ParChunk* _p;
    u8* _src;
    Data* _obj;
    i64 _host;          // the block's own object's bytes
    u32 _n;
    i64 _ivar[16];      // the slice's ivar (buf= numbering)
    i64 _srcOff[16];    // its array's field in the object (byte offset)
    i64 _elem[16];      // the struct's size
    i64 _off[16];       // the field's offset in it
    i64 _w[16];         // the field's width
    i64 _rw[16];        // 1 read, 2 written, 3 both
    i64 _boff[16];      // the slice's pointer in the widened object
    i64 _first[16];     // the elements it covers over the run
    i64 _end[16];
    u8* _stage[16];

    void run(void)
        {
        _p.run();
        }
    ParChunk* copyChunk(void)
        {
        return _p.copyChunk();
        }
    void merge(ParChunk* other)
        {
        _p.merge(other);
        }
    u8* gpuSource(void)
        {
        return _src;
        }
    i64 gpuLength(i32 k)
        {
        for (u32 j = (u32)0; j < _n; j = j + (u32)1)
            if (_ivar[j] == (i64)k)
                return _end[j] * _w[j];
        return _p.gpuLength(k);
        }
    i32 defaultDevice(void)
        {
        return _p.defaultDevice();
        }
    bool runsOnce(void)
        {
        return _p.runsOnce();
        }
    u8* parName(void)
        {
        return _p.parName();
        }
    ParChunk* recordChunk(void)
        {
        return _p.recordChunk();
        }
    pointer gpuGlobal(u8* name)
        {
        return _p.gpuGlobal(name);
        }
    bool gpuWritesAll(u8* name)
        {
        return _p.gpuWritesAll(name);
        }
    bool gpuWritesAllOwn(i32 k)
        {
        for (u32 j = (u32)0; j < _n; j = j + (u32)1)
            if (_ivar[j] == (i64)k)
                return false;
        return _p.gpuWritesAllOwn(k);
        }
    bool gpuReadsOnly(i32 k)
        {
        for (u32 j = (u32)0; j < _n; j = j + (u32)1)
            if (_ivar[j] == (i64)k)
                return _rw[j] == (i64)1;
        return _p.gpuReadsOnly(k);
        }
    bool gpuReadsOnlyGlobal(u8* name)
        {
        return _p.gpuReadsOnlyGlobal(name);
        }
    i64 gpuGlobalBytes(u8* name)
        {
        return _p.gpuGlobalBytes(name);
        }
    bool rawPartials(void)
        {
        return _p.rawPartials();
        }
    bool runCpuSelf(i64 from, i64 to)
        {
        return _p.runCpuSelf(from, to);
        }
    // The widened object: the block's, lo and hi this run's, then a pointer a
    // slice to its staging copy.
    u8* objBytes(void)
        {
        u8* b = _obj.bytes();
        u8* h = _p.objBytes();
        for (i64 q = (i64)0; q < _host; q = q + (i64)1)
            b[q] = h[q];
        *(i64*)(pointer)(b + 8) = lo;
        *(i64*)(pointer)(b + 16) = hi;
        for (u32 j = (u32)0; j < _n; j = j + (u32)1)
            *(pointer*)(pointer)(b + _boff[j]) = (pointer)_stage[j];
        return b;
        }
    }

// ParSlice's staging blocks kept from run to run (#146): one a field of an
// array of structs (the array, the field's offset, the struct's size, the
// field's width), all of the array's elements; the array's generation when
// it was last gathered (-1 never); whether the device holds a newer copy,
// the array parked until it is put back; when it was last used.
#define PAR_SLICE_T 32
pointer gParSlAos[PAR_SLICE_T];
i64 gParSlOff[PAR_SLICE_T];
i64 gParSlElem[PAR_SLICE_T];
i64 gParSlW[PAR_SLICE_T];
i64 gParSlCount[PAR_SLICE_T];
i64 gParSlGen[PAR_SLICE_T];
u8* gParSlStage[PAR_SLICE_T];
bool gParSlPend[PAR_SLICE_T];
u64 gParSlUse[PAR_SLICE_T];
u64 gParSlClock;
// Each parked array's generation when it was parked (its fields gathered
// at it are current with it), by its place in ParDevice's list.
pointer gParSlParkAos[16];
i64 gParSlParkGen[16];
i32 gParSlLock;
Object* gParSlFlusher;
// A block is freed: an array of structs whose fields are kept, or one of
// the staging blocks.
void parSliceFreed(pointer payload)
{
    ParSlice.freed(payload);
}
// The fault handler's (and a run's) way back into ParSlice.
class ParSliceFlusher : ParSliceFlush
    {
    bool flush(pointer aos)
        {
        return ParSlice.flushAos(aos);
        }
    }

class ParSlice
    {
    // Each block's sliced sections as a plain source, made once (a device
    // knows a compiled kernel by its source's address): its source -> them.
    static Map* _srcs;
    // Auto's choice between a block's plain and sliced forms, per block:
    // its name -> [stage, plain us, sliced us]. Stage 0 the plain form's
    // first run (its arrays may stay on the device after it), 1 the plain
    // form timed, 2 the sliced form's first run (its staging blocks made
    // and gathered), 3 the sliced form timed, 4 the sliced form's time
    // taken at the next run, 5 plain kept, 6 sliced kept. So each form is
    // timed after a run that leaves on the device what it keeps there.
    // A form's time runs from the start of its timed run to the start of
    // the block's next run (#1925): the run, what it leaves to be put back
    // or fetched when the host touches the array, and the host's own work
    // between runs, the same under either form. A sliced run's fields stay
    // in their copies until the host reads the array, so the run alone
    // measured faster where every host read then paid for it.
    static Map* _auto;
    static i64 _t0;
    static u32 _timing;       // 0 none, 1 this run times the plain form, 2 the sliced
    static Array* _cur;       // the block's record, while a run is timed

    static Array* autoRecord(ParChunk* proto)
        {
        if (_auto == (Map*)0)
            _auto = new Map();
        String* key = String.withCString(proto.parName());
        Array* a = (Array*)_auto.get((Hashable*)key);
        if (a == (Array*)0)
            {
            a = new Array();
            a.add((Object*)Number.withI64((i64)0));
            a.add((Object*)Number.withI64((i64)0));
            a.add((Object*)Number.withI64((i64)0));
            a.add((Object*)Number.withI64((i64)0));   // the timed run's start
            _auto.set((Hashable*)key, (Object*)a);
            }
        return a;
        }

    // Which form auto runs the block in now: true the sliced one. In a
    // chain (inChain), only the form already kept: nothing is timed there.
    static bool autoSliced(ParChunk* proto, i64 n, bool inChain)
        {
        _timing = (u32)0;
        _cur = (Array*)0;
        Array* a = autoRecord(proto);
        i64 st = ((Number*)a.get((u32)0)).asI64();
        if (inChain)
            return st == (i64)6;
        i64 now = ParDevice.nowUs();
        if (st == (i64)0)
            {
            a.set((u32)0, (Object*)Number.withI64((i64)1));
            return false;
            }
        if (st == (i64)1)
            {
            // The plain run timed is waited for, as a sliced run is, with
            // the runs before it done; it keeps on the device what it would.
            ParDevice.deferDrain();
            ParDevice.setSliceRun(true);
            ParDevice.setSliceKeep(true);
            a.set((u32)3, (Object*)Number.withI64(ParDevice.nowUs()));
            a.set((u32)0, (Object*)Number.withI64((i64)2));
            return false;
            }
        if (st == (i64)2)
            {
            a.set((u32)1, (Object*)Number.withI64(now - ((Number*)a.get((u32)3)).asI64()));
            a.set((u32)0, (Object*)Number.withI64((i64)3));
            return true;
            }
        if (st == (i64)3)
            {
            a.set((u32)3, (Object*)Number.withI64(now));
            a.set((u32)0, (Object*)Number.withI64((i64)4));
            return true;
            }
        if (st == (i64)4)
            {
            i64 us = now - ((Number*)a.get((u32)3)).asI64();
            i64 p = ((Number*)a.get((u32)1)).asI64();
            a.set((u32)2, (Object*)Number.withI64(us));
            a.set((u32)0, (Object*)Number.withI64(us < p ? (i64)6 : (i64)5));
            if (ParDevice.reporting())
                Log.info("par: %s: auto keeps the %s form (plain %ld us, sliced %ld us, a run to the next)", ParDevice.shown(proto.parName()),
                         us < p ? "sliced" : "plain", p, us);
            return us < p;
            }
        return st == (i64)6;
        }

    // The value of `<word><n>` on header line s (or -1), the c'th such word.
    static i64 wordNum(u8* s, u8* word, u32 c, u32 part)
        {
        u32 seen = (u32)0;
        for (u32 h = (u32)0; s[h] != (u8)0 && s[h] != (u8)10; h = h + (u32)1)
            {
            if (s[h] != (u8)' ')
                continue;
            u32 k = (u32)0;
            while (word[k] != (u8)0 && s[h + (u32)1 + k] == word[k])
                k = k + (u32)1;
            if (word[k] != (u8)0)
                continue;
            if (seen != c)
                {
                seen = seen + (u32)1;
                continue;
                }
            u32 at = h + (u32)1 + k;
            for (u32 p = (u32)0; p < part; p = p + (u32)1)
                {
                while (s[at] >= (u8)'0' && s[at] <= (u8)'9')
                    at = at + (u32)1;
                if (s[at] != (u8)':')
                    return (i64)0 - (i64)1;
                at = at + (u32)1;
                }
            if (s[at] == (u8)'r' || s[at] == (u8)'w')
                return s[at] == (u8)'r' ? (s[at + (u32)1] == (u8)'w' ? (i64)3 : (i64)1) : (i64)2;
            return ParDevice.num(s, &at);
            }
        return (i64)0 - (i64)1;
        }

    static bool hasWord(u8* s, u8* word)
        {
        return wordNum(s, word, (u32)0, (u32)0) != (i64)0 - (i64)1 || headerWord(s, word);
        }
    static bool headerWord(u8* s, u8* word)
        {
        for (u32 h = (u32)0; s[h] != (u8)0 && s[h] != (u8)10; h = h + (u32)1)
            {
            if (s[h] != (u8)' ')
                continue;
            u32 k = (u32)0;
            while (word[k] != (u8)0 && s[h + (u32)1 + k] == word[k])
                k = k + (u32)1;
            if (word[k] == (u8)0 && (s[h + (u32)1 + k] == (u8)' ' || s[h + (u32)1 + k] == (u8)10 || s[h + (u32)1 + k] == (u8)0))
                return true;
            }
        return false;
        }

    // The section after the one at s, or 0.
    static u8* nextSection(u8* s)
        {
        if (wordNum(s, "spirv=", (u32)0, (u32)0) > (i64)0)
            return ParDevice.nextSpirv(s);
        u32 e = (u32)0;
        while (s[e] != (u8)0)
            e = e + (u32)1;
        u8* n = s + ((e + (u32)4) & ~(u32)3);
        return n[0] == (u8)'/' && n[1] == (u8)'/' ? n : (u8*)0;
        }

    // The bytes of the section at s (with its padding).
    static u32 sectionBytes(u8* s)
        {
        u32 e = (u32)0;
        while (s[e] != (u8)0)
            e = e + (u32)1;
        u32 b = (e + (u32)4) & ~(u32)3;
        i64 words = wordNum(s, "spirv=", (u32)0, (u32)0);
        if (words > (i64)0)
            b = b + (u32)(words * (i64)4);
        return b;
        }

    // The block's sliced sections, `sliced` blanked, as a source of their own.
    static u8* slicedSource(u8* src)
        {
        if (_srcs == (Map*)0)
            _srcs = new Map();
        String* key = String.withU64((u64)(pointer)src);
        Data* have = (Data*)_srcs.get((Hashable*)key);
        if (have != (Data*)0)
            return have.length() > (u32)0 ? have.bytes() : (u8*)0;
        Data* out = new Data();
        for (u8* s = src; s != (u8*)0 && s[0] == (u8)'/'; s = nextSection(s))
            {
            if (!headerWord(s, "sliced"))
                continue;
            u32 at = out.length();
            u32 n = sectionBytes(s);
            out.appendBytes(s, n);
            u8* d = out.bytes() + at;
            for (u32 h = (u32)0; d[h] != (u8)0 && d[h] != (u8)10; h = h + (u32)1)
                if (d[h] == (u8)' ' && d[h + (u32)1] == (u8)'s' && d[h + (u32)2] == (u8)'l' && d[h + (u32)3] == (u8)'i'
                    && d[h + (u32)4] == (u8)'c' && d[h + (u32)5] == (u8)'e' && d[h + (u32)6] == (u8)'d')
                    for (u32 q = (u32)1; q <= (u32)6; q = q + (u32)1)
                        d[h + q] = (u8)' ';
            }
        if (out.length() > (u32)0)
            {
            u8 z = (u8)0;
            out.appendBytes(&z, (u32)1);
            }
        _srcs.set((Hashable*)key, (Object*)out);
        return out.length() > (u32)0 ? out.bytes() : (u8*)0;
        }

    // The chunk a device runs for this block over [lo, hi): a ParSliceChunk
    // where the block has a sliced form and XC_PAR_SLICE=1 asks for it,
    // else the block itself.
    static ParChunk* wrapFor(ParChunk* proto, i64 lo, i64 hi)
        {
        ParChunk* c = wrapInner(proto, lo, hi);
        // The plain form binds the array whole: its fields kept on the
        // device are put back first.
        if (c == proto)
            flushFor(proto);
        return c;
        }

    static ParChunk* wrapInner(ParChunk* proto, i64 lo, i64 hi)
        {
        _timing = (u32)0;
        _t0 = ParDevice.nowUs();
        if (hi <= lo)
            return proto;
        u8* src = proto.gpuSource();
        if (src == (u8*)0 || src[0] != (u8)'/')
            return proto;
        u8* ss = slicedSource(src);
        if (ss == (u8*)0)
            return proto;
        // XC_PAR_SLICE=1 the sliced form, 0 the plain one; else auto times
        // both and keeps the faster.
        String* force = Platform.env(String.withCString("XC_PAR_SLICE"));
        if (force.equals(String.withCString("0")))
            return proto;
        if (!force.equals(String.withCString("1")) && !autoSliced(proto, hi - lo, ParDevice.chainRole(proto) != (i32)0))
            return proto;
        ParSliceChunk* c = new ParSliceChunk();
        c._p = proto;
        c._src = ss;
        c.lo = lo;
        c.hi = hi;
        c._host = wordNum(src, "size=", (u32)0, (u32)0);
        i64 size = wordNum(ss, "size=", (u32)0, (u32)0);
        if (c._host <= (i64)0 || size <= c._host)
            return proto;
        c._obj = Data.withLength((u32)size);
        u32 n = (u32)0;
        while (n < (u32)16 && wordNum(ss, "slice=", n, (u32)0) != (i64)0 - (i64)1)
            {
            i64 iv = wordNum(ss, "slice=", n, (u32)0);
            i64 sv = wordNum(ss, "slice=", n, (u32)1);
            c._ivar[n] = iv;
            c._elem[n] = wordNum(ss, "slice=", n, (u32)2);
            c._off[n] = wordNum(ss, "slice=", n, (u32)3);
            c._w[n] = wordNum(ss, "slice=", n, (u32)4);
            c._rw[n] = wordNum(ss, "slice=", n, (u32)5);
            // The slice's pointer in the widened object, and its array's in
            // the block's: their buf= words.
            c._boff[n] = (i64)0 - (i64)1;
            c._srcOff[n] = (i64)0 - (i64)1;
            for (u32 q = (u32)0; q < (u32)32; q = q + (u32)1)
                {
                i64 bo = wordNum(ss, "buf=", q, (u32)0);
                if (bo == (i64)0 - (i64)1)
                    break;
                if (wordNum(ss, "buf=", q, (u32)1) == iv)
                    c._boff[n] = bo;
                }
            for (u32 q = (u32)0; q < (u32)32; q = q + (u32)1)
                {
                i64 bo = wordNum(src, "buf=", q, (u32)0);
                if (bo == (i64)0 - (i64)1)
                    break;
                if (wordNum(src, "buf=", q, (u32)1) == sv)
                    c._srcOff[n] = bo;
                }
            // The elements it covers: its footprint over the run.
            i64 fk = (i64)0 - (i64)1;
            i64 flo = (i64)0;
            i64 fhi = (i64)0;
            for (u32 q = (u32)0; q < (u32)32; q = q + (u32)1)
                {
                i64 fi = wordNum(ss, "fp=", q, (u32)0);
                if (fi == (i64)0 - (i64)1)
                    break;
                if (fi == iv)
                    {
                    fk = wordNum(ss, "fp=", q, (u32)1);
                    flo = wordNum(ss, "fp=", q, (u32)2);
                    fhi = wordNum(ss, "fp=", q, (u32)3);
                    }
                }
            if (fk < (i64)0 || c._boff[n] < (i64)0 || c._srcOff[n] < (i64)0 || c._w[n] <= (i64)0 || c._elem[n] <= (i64)0)
                return proto;
            c._first[n] = fk * lo + flo;
            c._end[n] = fk * (hi - (i64)1) + fhi;
            if (c._first[n] < (i64)0)
                return proto;
            n = n + (u32)1;
            }
        if (n == (u32)0)
            return proto;
        c._n = n;
        // A run of the block still in flight may write what is gathered:
        // done first.
        ParDevice.deferDrain();
        // Each slice's staging copy, its field gathered into it: a field
        // only written too, since the kernel may write it for some items
        // alone, and the whole slice goes back. Kept from run to run where
        // the arrays allow it (stageKept), else made for this run alone.
        u8* host = proto.objBytes();
        c._keep = keepable(c, host);
        for (u32 j = (u32)0; j < n; j = j + (u32)1)
            {
            if (c._keep)
                {
                stageKept(c, j, *(pointer*)(pointer)(host + c._srcOff[j]));
                continue;
                }
            c._stage[j] = new u8[(u64)(c._end[j] * c._w[j] + (i64)8)];
            u8* a = *(u8**)(pointer)(host + c._srcOff[j]);
            copyField(c._stage[j], c._w[j], a + c._off[j], c._elem[j], c._first[j], c._end[j], c._w[j]);
            }
        ParDevice.setSliceRun(true);
        ParDevice.setSliceKeep(c._keep);
        if (ParDevice.reporting())
            {
            i64 up = (i64)0;
            i64 down = (i64)0;
            for (u32 j = (u32)0; j < n; j = j + (u32)1)
                {
                up = up + c._w[j];
                if ((c._rw[j] & (i64)2) != (i64)0) down = down + c._w[j];
                }
            Log.info("par: %s: sliced: %ld bytes an element up, %ld back, of %ld", ParDevice.shown(proto.parName()), up, down, c._elem[0]);
            }
        return (ParChunk*)c;
        }

    // ── staging blocks kept from run to run (#146, part 3) ──
    // Whether c's staging blocks may be the table's: on a host that parks
    // pages, every array it slices a page-aligned block it starts, of whole
    // elements.
    static bool keepable(ParSliceChunk* c, u8* host)
        {
#if ARCH_arm64 || ARCH_x86_64 || OS_windows
        for (u32 j = (u32)0; j < c._n; j = j + (u32)1)
            {
            pointer a = *(pointer*)(pointer)(host + c._srcOff[j]);
            if (a == (pointer)0 || ParDevice.simdBase(a) != a)
                return false;
            i64 span = Par.spanOf(a, (i64)1, true);
            if (span <= (i64)0 || span % c._elem[j] != (i64)0)
                return false;
            }
        return true;
#else
        return false;
#endif
        }

    static void take(void)
        {
#if ARCH_arm64 || ARCH_x86_64 || OS_windows
        while (_xt_atomic_cas_i32((pointer)&gParSlLock, (i32)0, (i32)1) == (i32)0)
            _xt_thread_yield();
#endif
        }
    static void give(void)
        {
#if ARCH_arm64 || ARCH_x86_64 || OS_windows
        _xt_atomic_store_i32((pointer)&gParSlLock, (i32)0);
#endif
        }

    // The array's generation for its kept fields: while parked for them, the
    // one it was parked at (nothing on the host has written it since).
    static i64 genOf(pointer aos)
        {
        for (u32 i = (u32)0; i < (u32)16; i = i + (u32)1)
            if (gParSlParkAos[i] == aos)
                return gParSlParkGen[i];
        return ParDevice.generation(aos);
        }

    // Entry i's field put back into its array, every element.
    static void scatterEnt(u32 i)
        {
        u8* a = (u8*)gParSlAos[i];
        u8* st = gParSlStage[i];
        i64 w = gParSlW[i];
        i64 el = gParSlElem[i];
        i64 off = gParSlOff[i];
        copyField(a + off, el, st, w, (i64)0, gParSlCount[i], w);
        }

    // The array has been written by its fields put back: its new generation,
    // which every field gathered at old (and each one put back) is current
    // with, since nothing else of the array changed.
    static void rewatch(pointer aos, i64 old, bool* put)
        {
        ParDevice.wrote(aos);
        i64 g = ParDevice.generation(aos);
        for (u32 i = (u32)0; i < (u32)PAR_SLICE_T; i = i + (u32)1)
            if (gParSlAos[i] == aos && ((old >= (i64)0 && gParSlGen[i] == old) || put[i]))
                gParSlGen[i] = g;
        }

    // The table's entry for a field of aos, made (or remade, the array's
    // length having changed) where there is none: -1 where its staging
    // block cannot be had.
    static i64 entryFor(pointer aos, i64 off, i64 elem, i64 w, i64 count)
        {
#if ARCH_arm64 || ARCH_x86_64 || OS_windows
        u32 at = (u32)PAR_SLICE_T;
        for (u32 i = (u32)0; i < (u32)PAR_SLICE_T; i = i + (u32)1)
            if (gParSlAos[i] == aos && gParSlOff[i] == off && gParSlElem[i] == elem && gParSlW[i] == w)
                {
                if (gParSlCount[i] == count)
                    {
                    gParSlClock = gParSlClock + (u64)1;
                    gParSlUse[i] = gParSlClock;
                    return (i64)i;
                    }
                releaseEnt(i);
                at = i;
                break;
                }
        if (at == (u32)PAR_SLICE_T)
            for (u32 i = (u32)0; i < (u32)PAR_SLICE_T && at == (u32)PAR_SLICE_T; i = i + (u32)1)
                if (gParSlAos[i] == (pointer)0)
                    at = i;
        if (at == (u32)PAR_SLICE_T)
            {
            // Full: the one used longest ago goes, its field put back first.
            at = (u32)0;
            for (u32 i = (u32)1; i < (u32)PAR_SLICE_T; i = i + (u32)1)
                if (gParSlUse[i] < gParSlUse[at])
                    at = i;
            releaseEnt(at);
            }
        simd: u8* st = new u8[(u64)(count * w)];
        if (st == (u8*)0)
            return (i64)0 - (i64)1;
        if (gParSlFlusher == (Object*)0)
            {
            ParSliceFlusher* f = new ParSliceFlusher();
            gParSlFlusher = (Object*)f;
            ParDevice.sliceFlusher(gParSlFlusher);
            }
        ParDevice.onFree(aos, &parSliceFreed);
        gParSlAos[at] = aos;
        gParSlOff[at] = off;
        gParSlElem[at] = elem;
        gParSlW[at] = w;
        gParSlCount[at] = count;
        gParSlGen[at] = (i64)0 - (i64)1;
        gParSlStage[at] = st;
        gParSlPend[at] = false;
        gParSlClock = gParSlClock + (u64)1;
        gParSlUse[at] = gParSlClock;
        return (i64)at;
#else
        return (i64)0 - (i64)1;
#endif
        }

    // Entry i goes: its field put back where the device holds it, its
    // staging block freed.
    static void releaseEnt(u32 i)
        {
        pointer aos = gParSlAos[i];
        if (aos == (pointer)0)
            return;
        if (gParSlPend[i])
            flushAos(aos);
        u8* st = gParSlStage[i];
        gParSlAos[i] = (pointer)0;
        gParSlStage[i] = (u8*)0;
        gParSlPend[i] = false;
        ParDevice.dropResident((pointer)st);
        delete st;
        }

    // Slice j of c in the table: its field gathered unless the staging block
    // is current with the array (or the device holds a newer copy).
    static void stageKept(ParSliceChunk* c, u32 j, pointer aos)
        {
#if ARCH_arm64 || ARCH_x86_64 || OS_windows
        i64 count = Par.spanOf(aos, (i64)1, true) / c._elem[j];
        i64 e = entryFor(aos, c._off[j], c._elem[j], c._w[j], count);
        u32 i = (u32)e;
        i64 g = genOf(aos);
        if (!gParSlPend[i] && (g < (i64)0 || gParSlGen[i] != g))
            {
            // Parked for other fields kept on the device: those are not read
            // here, and the array is parked again after.
            take();
            bool parked = ParDevice.sliceParked(aos);
            if (parked)
                _xtc_simd_unpark(aos);
            u8* a = (u8*)aos;
            u8* st = gParSlStage[i];
            copyField(st, c._w[j], a + c._off[j], c._elem[j], (i64)0, count, c._w[j]);
            if (parked)
                _xtc_simd_park(aos);
            give();
            ParDevice.wrote((pointer)st);
            gParSlGen[i] = g;
            }
        c._stage[j] = gParSlStage[i];
        c._first[j] = (i64)0;
        c._end[j] = count;
        c._ent[j] = e;
        c._gen[j] = g;
#endif
        }

    // After a run of c whose staging blocks are the table's: each field
    // written goes back into its array now where its staging block holds it,
    // or stays on the device (kept there by the run) with the array parked
    // until it is put back (flushAos).
    static void keptDone(ParSliceChunk* c, bool ran)
        {
#if ARCH_arm64 || ARCH_x86_64 || OS_windows
        if (!ran)
            return;
        bool put[PAR_SLICE_T];
        for (u32 i = (u32)0; i < (u32)PAR_SLICE_T; i = i + (u32)1)
            put[i] = false;
        // Every field written stays where the run left it, in its staging
        // block, on the device where the run kept it there (CUDA, Vulkan)
        // and on the host otherwise (a GPU that shares memory, or a run that
        // copied back): its array is parked below, and put back only when
        // the host or a run binding the array whole needs it (flushAos). So
        // runs again with nothing between them move nothing back.
        bool kept = false;
        for (u32 j = (u32)0; j < c._n; j = j + (u32)1)
            {
            if ((c._rw[j] & (i64)2) == (i64)0)
                continue;
            gParSlPend[(u32)c._ent[j]] = true;
            kept = true;
            }
        if (!kept)
            return;
        // The arrays of the fields kept: parked, so the host's next touch
        // (or a run binding one whole) has them put back first.
        for (u32 j = (u32)0; j < c._n; j = j + (u32)1)
            {
            u32 i = (u32)c._ent[j];
            pointer aos = gParSlAos[i];
            if (!gParSlPend[i] || ParDevice.sliceParked(aos))
                continue;
            i64 g = ParDevice.generation(aos);
            u32 slot = (u32)16;
            for (u32 q = (u32)0; q < (u32)16 && slot == (u32)16; q = q + (u32)1)
                if (gParSlParkAos[q] == (pointer)0)
                    slot = q;
            if (slot < (u32)16 && ParDevice.sliceMark(aos, true))
                {
                if (_xtc_simd_park(aos) != (i32)0)
                    {
                    gParSlParkAos[slot] = aos;
                    gParSlParkGen[slot] = g;
                    continue;
                    }
                ParDevice.sliceMark(aos, false);
                }
            // Not parked: its fields come back now.
            for (u32 q = (u32)0; q < (u32)PAR_SLICE_T; q = q + (u32)1)
                if (gParSlAos[q] == aos && gParSlPend[q])
                    {
                    ParDevice.fetchResident((pointer)gParSlStage[q], false);
                    scatterEnt(q);
                    gParSlPend[q] = false;
                    put[q] = true;
                    }
            rewatch(aos, g, &put[0]);
            }
#endif
        }

    // Every field of aos the device holds is put back, and aos unparked:
    // true (the access that faulted is retried).
    static bool flushAos(pointer aos)
        {
#if ARCH_arm64 || ARCH_x86_64 || OS_windows
        take();
        if (!ParDevice.sliceParked(aos))
            {
            give();
            return true;
            }
        bool put[PAR_SLICE_T];
        for (u32 i = (u32)0; i < (u32)PAR_SLICE_T; i = i + (u32)1)
            {
            put[i] = false;
            if (gParSlAos[i] == aos && gParSlPend[i])
                ParDevice.fetchResident((pointer)gParSlStage[i], false);
            }
        _xtc_simd_unpark(aos);
        ParDevice.sliceMark(aos, false);
        i64 old = (i64)0 - (i64)1;
        for (u32 q = (u32)0; q < (u32)16; q = q + (u32)1)
            if (gParSlParkAos[q] == aos)
                {
                old = gParSlParkGen[q];
                gParSlParkAos[q] = (pointer)0;
                }
        for (u32 i = (u32)0; i < (u32)PAR_SLICE_T; i = i + (u32)1)
            if (gParSlAos[i] == aos && gParSlPend[i])
                {
                scatterEnt(i);
                gParSlPend[i] = false;
                put[i] = true;
                }
        rewatch(aos, old, &put[0]);
        give();
        if (ParDevice.reporting())
            Log.info("par: the fields kept on the GPU are put back into their array");
#endif
        return true;
        }

    // A run of proto that binds its arrays whole (the plain form, the CPU,
    // tiles, several devices): every array of it parked for kept fields has
    // them put back first.
    static void flushFor(ParChunk* proto)
        {
#if ARCH_arm64 || ARCH_x86_64 || OS_windows
        if (!ParDevice.sliceAnyParked())
            return;
        u8* src = proto.gpuSource();
        if (src == (u8*)0 || src[0] != (u8)'/')
            return;
        u8* host = proto.objBytes();
        for (u32 q = (u32)0; q < (u32)32; q = q + (u32)1)
            {
            i64 bo = wordNum(src, "buf=", q, (u32)0);
            if (bo == (i64)0 - (i64)1)
                break;
            pointer b = ParDevice.simdBase(*(pointer*)(pointer)(host + bo));
            if (ParDevice.sliceParked(b))
                flushAos(b);
            }
#endif
        }

    // A block is freed (ParDevice's free hook): an array whose fields are
    // kept takes them with it, nothing put back.
    static void freed(pointer payload)
        {
#if ARCH_arm64 || ARCH_x86_64 || OS_windows
        if (payload == (pointer)0)
            return;
        bool any = false;
        for (u32 i = (u32)0; i < (u32)PAR_SLICE_T; i = i + (u32)1)
            if (gParSlAos[i] == payload)
                any = true;
        if (!any)
            return;
        if (ParDevice.sliceParked(payload))
            {
            _xtc_simd_unpark(payload);
            ParDevice.sliceMark(payload, false);
            for (u32 q = (u32)0; q < (u32)16; q = q + (u32)1)
                if (gParSlParkAos[q] == payload)
                    gParSlParkAos[q] = (pointer)0;
            }
        for (u32 i = (u32)0; i < (u32)PAR_SLICE_T; i = i + (u32)1)
            if (gParSlAos[i] == payload)
                {
                gParSlPend[i] = false;
                releaseEnt(i);
                }
#endif
        }

    // Elements [first, end) of a field: element e from s + e*ss to d + e*ds,
    // w bytes each, one loop a width (a gather or a scatter moves a whole
    // field at a time).
    static void copyField(u8* d, i64 ds, u8* s, i64 ss, i64 first, i64 end, i64 w)
        {
        if (w == (i64)4)
            {
            for (i64 e = first; e < end; e = e + (i64)1)
                *(u32*)(pointer)(d + e * ds) = *(u32*)(pointer)(s + e * ss);
            }
        else if (w == (i64)8)
            {
            for (i64 e = first; e < end; e = e + (i64)1)
                *(u64*)(pointer)(d + e * ds) = *(u64*)(pointer)(s + e * ss);
            }
        else if (w == (i64)2)
            {
            for (i64 e = first; e < end; e = e + (i64)1)
                *(u16*)(pointer)(d + e * ds) = *(u16*)(pointer)(s + e * ss);
            }
        else
            {
            for (i64 e = first; e < end; e = e + (i64)1)
                d[e * ds] = s[e * ss];
            }
        }

    // After a run of c (a ParSliceChunk, else nothing to do): the fields
    // written scattered back into the block's arrays.
    static void done(ParChunk* c, ParChunk* proto, bool ran)
        {
        // (Auto times a form from one run's start to the next's:
        // autoSliced.)
        _timing = (u32)0;
        _cur = (Array*)0;
        ParDevice.setSliceRun(false);
        if (c == proto)
            return;
        ParSliceChunk* s = (ParSliceChunk*)c;
        u8* host = proto.objBytes();
        if (s._keep)
            {
            keptDone(s, ran);
            return;
            }
        for (u32 j = (u32)0; j < s._n; j = j + (u32)1)
            {
            if (ran && (s._rw[j] & (i64)2) != (i64)0)
                {
                u8* a = *(u8**)(pointer)(host + s._srcOff[j]);
                copyField(a + s._off[j], s._elem[j], s._stage[j], s._w[j], s._first[j], s._end[j], s._w[j]);
                }
            delete s._stage[j];
            }
        // A run's reductions are folded into the block itself (ParLayout.fold
        // merges into the chunk it copies from, the block), not the widened
        // object: nothing to copy back from it.
        }
    }

#endif

// When the warm-up began, and how long the GPU took to open (0 until it
// is): the run thread keeps the latter in the settings (ParDevice), for the
// next run to judge what is left of an opening (warmCpuFaster).
i64 gParWarmStart;
i64 gParWarmOpenUs;
#if (ARCH_arm64 && !OS_ios) || ARCH_x86_64
// The background opening of the GPU (#230): 0 none, 1 opening, 2 open, 3
// deciding (on macOS, the warm-up thread is reading the settings that say
// whether to open it; main does not wait for them).
i32 gParWarmState;
// Marks the opening for the runtime, whose exit paths wait while it lasts: an
// exit() inside the driver's set-up crashes Mesa's Vulkan (#1283), and
// Windows the same way (#1376).
void _xtc_warm_busy(i32 on);
class ParWarmUp
    {
    void run(void)
        {
#if OS_macos
        // On macOS whether to open the GPU at all is decided here, off main:
        // the settings it reads come through CFPreferences, a round trip to
        // cfprefsd that cost every start 1.5 ms (#1709). The state stays 3
        // (deciding) until it has decided, so nothing else uses the store
        // meanwhile. The store is only read here (ParDevice.warmStore): the
        // process may end at any instruction of this thread, by a trap or an
        // exit that does not wait, and leaves the store as it was.
        Settings* st = ParDevice.warmStore();
        bool want = ParDevice.warmUpWanted(st);
        // Exit waits only while this is marked (#1283), so it is marked before
        // a driver is opened, and that goes ahead only if the process's end
        // has not called the warm-up off already (Par.warmCancel, from the
        // exit drain, which then waits).
        _xtc_warm_busy((i32)1);
        if (_xt_atomic_load_i32((pointer)&gParWarmState) != (i32)3)
            {
            _xtc_warm_busy((i32)0);
            return;
            }
        gParWarmStart = ParDevice.nowUs();
        if (_xt_atomic_cas_i32((pointer)&gParWarmState, (i32)3, want ? (i32)1 : (i32)0) == (i32)0 || !want)
            {
            _xtc_warm_busy((i32)0);
            return;
            }
#endif
        i64 t0 = ParDevice.nowUs();
        String* id = Par.gpuIdentity();
        i64 took = ParDevice.nowUs() - t0;
        if (ParDevice.reporting())
            Log.info("par: opened %s in the background (%ld us)", id.byteLength() > (u32)0 ? id.cString() : (u8*)"no GPU", took);
        if (id.byteLength() > (u32)0)
            gParWarmOpenUs = took;
#if ARCH_arm64 && !OS_linux && !OS_android && !PAR_CPU_ONLY
        // The process's first dispatch, done here rather than in a block's
        // first run (#230).
        if (id.byteLength() > (u32)0)
            ParMetal.warmDispatch();
#endif
        _xt_atomic_store_i32((pointer)&gParWarmState, (i32)2);
        _xtc_warm_busy((i32)0);
        }
    }
#endif

#if !(ARCH_6502 || ARCH_m68k || ARCH_wasm32)
// A divide by zero in a block on the CPU's threads (#1923). Each lane runs its
// pieces in order and stops at its first trap, so the trap of the lowest piece
// that trapped is the one a serial run meets first; the block reports that one,
// whatever the number of threads. The runtime's _xt_div_zero calls the hook
// (ParTrap.trapped) first: on a thread that runs a piece it records the trap
// and stops the thread; elsewhere it returns, and the runtime reports as ever.
void _xtc_on_div_zero(pointer code, pointer recv);
void _xt_div_zero(u8* site);
#if !((ARCH_arm64 && !OS_ios) || ARCH_x86_64)
i32 _xt_atomic_load_i32(pointer slot);
#endif
i32 gParTrapState;           // 0, 1 installing, 2 ready
Array* gParTrapActive;       // ParTrapCtx@: each thread's part in a run under way
Mutex* gParTrapLock;         // over both
Object* gParTrapHook;        // the ParTrapHook the runtime calls

// A chunk of a block on a thread of its own: it says when it has stopped.
class ParTrapRunner : Object
    {
    ParChunk* chunk;
    ParTrapSlot* slot;
    Atomic* done;
    void go(void)
        {
        ParTrapCtx* c = ParTrap.enter(slot, false, done, (Object*)0);
        c.lo = chunk.lo;
        chunk.cpuRun();
        ParTrap.leave(c);
        done.store((i32)1);
        }
    }

// One run of a block over its range: the lowest trap its pieces met.
class ParTrapSlot : Object
    {
    i64 blockLo;     // the range's first item: a trap there is the first a serial run meets
    bool have;
    i64 bestLo;      // the first item of the piece that trapped lowest
    String* bestSite;
    }

// A thread's part in a run: the piece it runs, where it waits if it leads.
class ParTrapCtx : Object
    {
    ParTrapSlot* slot;
    i64 lo;              // the first item of the piece it runs now
    bool leads;          // the thread that dispatched the block
    Atomic* done;        // a lane's flag, set when it stops
    Object* waiter;      // the leader's: waits for the others (ParTrapWaiter)
    u32 tid;             // its thread (Thread.currentId)
    }

class ParTrapWaiter : Object
    {
    void wait(void)
        {
        }
    }

class ParTrapHook : Object
    {
    void trapped(u8* site)
        {
        ParTrap.trapped(site);
        }
    }

class ParTrap
    {
    static void install(void)
        {
        if (_xt_atomic_load_i32((pointer)&gParTrapState) == (i32)2)
            return;
        if (_xt_atomic_cas_i32((pointer)&gParTrapState, (i32)0, (i32)1) != (i32)0)
            {
            gParTrapActive = new Array();
            gParTrapLock = new Mutex();
            ParTrapHook* h = new ParTrapHook();
            gParTrapHook = (Object*)h;
            callback cb void(u8* site) = &h.trapped;
            _xtc_on_div_zero((pointer)cb.code, (pointer)cb.recv);
            _xt_atomic_store_i32((pointer)&gParTrapState, (i32)2);
            return;
            }
        while (_xt_atomic_load_i32((pointer)&gParTrapState) != (i32)2)
            Thread.yield();
        }

    static ParTrapSlot* slot(i64 blockLo)
        {
        ParTrap.install();
        ParTrapSlot* s = new ParTrapSlot();
        s.blockLo = blockLo;
        return s;
        }

    // This thread runs pieces of the run `s` from now on.
    static ParTrapCtx* enter(ParTrapSlot* s, bool leads, Atomic* done, Object* waiter)
        {
        ParTrapCtx* c = new ParTrapCtx();
        c.slot = s;
        c.lo = s.blockLo;
        c.leads = leads;
        c.done = done;
        c.waiter = waiter;
        c.tid = Thread.currentId();
        gParTrapLock.lock();
        gParTrapActive.add((Object*)c);
        gParTrapLock.unlock();
        return c;
        }
    static void leave(ParTrapCtx* c)
        {
        gParTrapLock.lock();
        for (u32 i = gParTrapActive.count(); i > (u32)0; i = i - (u32)1)
            if ((ParTrapCtx*)gParTrapActive.get(i - (u32)1) == c)
                {
                gParTrapActive.removeAt(i - (u32)1);
                break;
                }
        gParTrapLock.unlock();
        }
    // The innermost part this thread has in a run under way, or 0.
    static ParTrapCtx* mine(void)
        {
        u32 me = Thread.currentId();
        ParTrapCtx* found = (ParTrapCtx*)0;
        gParTrapLock.lock();
        for (u32 i = gParTrapActive.count(); i > (u32)0 && found == (ParTrapCtx*)0; i = i - (u32)1)
            {
            ParTrapCtx* c = (ParTrapCtx*)gParTrapActive.get(i - (u32)1);
            if (c.tid == me)
                found = c;
            }
        gParTrapLock.unlock();
        return found;
        }

    static void trapped(u8* site)
        {
        if (_xt_atomic_load_i32((pointer)&gParTrapState) != (i32)2)
            return;
        ParTrapCtx* c = ParTrap.mine();
        if (c == (ParTrapCtx*)0)
            return;
        ParTrapSlot* s = c.slot;
        gParTrapLock.lock();
        if (!s.have || c.lo < s.bestLo)
            {
            s.have = true;
            s.bestLo = c.lo;
            s.bestSite = String.withCString(site);
            }
        gParTrapLock.unlock();
        if (c.leads)
            {
            // A piece below this one may still trap, unless this is the first.
            if (c.lo != s.blockLo && c.waiter != (Object*)0)
                ((ParTrapWaiter*)c.waiter).wait();
            ParTrap.report(s);
            }
        // A lane: it is done, and stops here; the leader reports.
        if (c.done != (Atomic*)0)
            c.done.store((i32)1);
        while (true)
            Thread.sleepMs((u32)1000);
        }

    // The run's lowest trap, as the runtime reports one: it does not return.
    static void report(ParTrapSlot* s)
        {
        // This thread's parts end, so the runtime's report does not come back here.
        u32 me = Thread.currentId();
        gParTrapLock.lock();
        for (u32 i = gParTrapActive.count(); i > (u32)0; i = i - (u32)1)
            if (((ParTrapCtx*)gParTrapActive.get(i - (u32)1)).tid == me)
                gParTrapActive.removeAt(i - (u32)1);
        String* site = s.bestSite;
        gParTrapLock.unlock();
        _xt_div_zero(site.cString());
        }
    // After the run: a trap a lane met is reported now.
    static void check(ParTrapSlot* s)
        {
        gParTrapLock.lock();
        bool have = s.have;
        gParTrapLock.unlock();
        if (have)
            ParTrap.report(s);
        }
    }
#endif

// One GPU par can use, as Par.gpuInfo (and SystemState.gpus() over it) reports
// it (#2109): the worker's identity as Par.ranOn gives it, and the device's
// memory as its runtime tells it. Defined here, in the runtime, because
// Par.gpuInfo makes them and SystemState.xc imports this file.
class GPUInfo : Object
    {
    String* name;      // "cuda:<name>", "vulkan:<name>:…", "metal:<name>", "remote:<name>"
    u64 totalBytes;    // the device's memory as its driver reports it; 0 unknown
    u64 freeBytes;     // free now (see SystemState.gpus()); 0 unknown
    bool remote;       // a par worker on another machine (name starts "remote:")
    }

#if ARCH_6502 || ARCH_m68k
// The 6502 and the m68k have no threads and no devices: every block runs on
// the calling thread, in one run over its range. This is all of Par there,
// each method as the full one answers on one thread (#1048).
class Par
    {
    static void sync(pointer p)
        {
        }

    static i64 spanOf(pointer p, i64 elem, bool simdType)
        {
        if (p == (pointer)0)
            return (i64)0 - (i64)1;
#if ARCH_6502
        return (i64)0 - (i64)1;
#else
        if (!simdType)
            return (i64)0 - (i64)1;
        return (i64)((u8*)p).length * elem;
#endif
        }

    // The next statement is another block (#862); a serial run has nothing
    // to overlap.
    static void chainNext(void)
        {
        }

    // A time-step loop's chain ends where the loop exits (#862).
    static void chainEnd(void)
        {
        }

    static bool kept(u32 n)
        {
        return true;
        }

    static void run(ParChunk* proto, i64 lo, i64 hi)
        {
        if (hi <= lo)
            return;
        proto.lo = lo;
        proto.hi = hi;
        proto.cpuRun();
        }

    static void runInOrder(ParChunk* proto, i64 lo, i64 hi)
        {
        // A fixed reduction order (#2118): its runTree() takes the items in
        // order too, over the whole range at once.
        if (proto.treeOrder())
            {
            proto.lo = lo;
            proto.hi = hi;
            proto.cpuRun();
            return;
            }
        for (i64 k = lo; k < hi; k = k + (i64)1)
            {
            proto.lo = k;
            proto.hi = k + (i64)1;
            proto.cpuRun();
            }
        proto.lo = lo;
        proto.hi = hi;
        }

    static void dispatch(ParChunk* proto, i64 lo, i64 hi)
        {
        Par.run(proto, lo, hi);
        }

    static void runCpu(ParChunk* proto, i64 lo, i64 hi)
        {
        Par.run(proto, lo, hi);
        }

    static void runCpuShared(ParChunk* proto, i64 lo, i64 hi)
        {
        Par.run(proto, lo, hi);
        }

    static void markPure(void)
        {
        }

    // --par-devices=cpu (#1995): every block is on this thread here anyway.
    static void lockCpu(void)
        {
        }

    static bool cpuLocked(void)
        {
        return true;
        }

    static void warmUp(void)
        {
        }

    static void warmDecided(void)
        {
        }

    static void warmCancel(void)
        {
        }

    static String* gpuIdentity(void)
        {
        return String.withCString("");
        }

    // No GPUs to report on this target (SystemState.gpus()).
    static void gpuInfo(Array* out)
        {
        }

    static bool gpuStarted(void)
        {
        return false;
        }

    static Array* ranOn(u8* block)
        {
        return new Array();
        }

    static void device(u8* block, u8* choice)
        {
        }

    static i32 threads(void)
        {
        return (i32)1;
        }
    }
#else
class Par
    {
    static bool _cpuLock;      // --par-devices=cpu took the lock (#1995)

    // --par-devices=cpu (#1995): main's first act (every target of this class, iOS too), before any global
    // initialiser and any block. From then on every block runs on the CPU's
    // threads: no GPU is opened, no driver library loaded and no remote
    // worker reached, whatever XC_PAR, XC_PAR_REMOTE, --xc-par= or a block's
    // own :device asks for. There is no way to undo it.
    static void lockCpu(void)
        {
        _cpuLock = true;
        }

    static bool cpuLocked(void)
        {
        return _cpuLock;
        }

    // Bring an array a GPU run kept on the device back to the host now
    // (XC_PAR_RESIDENT=1, #15): any host access does so by itself, but a
    // system call or a C library given the array (write(), memcpy inside
    // libc) does not fault into the runtime and fails instead, so a program
    // that hands such an array on calls this first. Nothing happens for an
    // array that is not kept on a device.
    static void sync(pointer p)
        {
        ParDevice.fetchResident(ParDevice.simdBase(p) != (pointer)0 ? ParDevice.simdBase(p) : p, false);
        }

    // The byte length a block's generated gpuLength() reports for a captured
    // pointer to numbers: the bytes from p to the end of the page-aligned
    // heap block it points into (a `simd:` array, any numeric array of 64 KB
    // and more, which the runtime aligns unasked, or a C program's malloc
    // block of 64 KB and more, CAlloc.xc), or -1 when p is in no such
    // block — a pointer into a small array, a stack array, a global, memory a
    // library allocated — and the block runs on the CPU as before. On a
    // target without the aligned allocator a `simd:` pointer is trusted to be
    // its block's start and sized from the header, as it was; elem is the
    // element's size.
    static i64 spanOf(pointer p, i64 elem, bool simdType)
        {
        if (p == (pointer)0)
            return (i64)0 - (i64)1;
#if ARCH_arm64 || ARCH_x86_64 || OS_windows
        parGlobals();
        return _xtc_simd_span(p);
#else
#if ARCH_6502
        // No GPU, and no element count in a primitive array's header.
        return (i64)0 - (i64)1;
#else
#if ARCH_wasm32
        // A heap block of 64 KB and more is in the allocator's registry, as
        // on the native targets (#1544); a smaller `simd:` array is sized
        // from its header below.
        i64 span = _xtc_simd_span(p);
        if (span >= (i64)0)
            return span;
#endif
        if (!simdType)
            return (i64)0 - (i64)1;
        return (i64)((u8*)p).length * elem;
#endif
#endif
        }

    // The block about to run is a link of a chain (#862): the next statement
    // is another block, and the host does nothing between them
    // (ParDevice.chainNext).
    static void chainNext(void)
        {
        ParDevice.chainNext();
        }

    // A time-step loop whose last block is a link (#862) has exited: the
    // chain ends here.
    static void chainEnd(void)
        {
        ParDevice.chainEnd();
        }

    // Whether the block --par-style made of a loop (ParImpl$<n>) runs as a
    // block: the loop's site is `if (Par.kept(n)) <the block> else <the loop
    // as written>`, and par-check, which decides, puts the answer in place of
    // the call, so the branch it does not take is dead code. A build that
    // leaves the call keeps the block, as before.
    static bool kept(u32 n)
        {
        return true;
        }

    // Run a block over [lo, hi), on the device chosen for it: the GPU or the
    // CPU, by XC_PAR, Par.device, or (auto) by measuring both (ParDevice.xc).
    // One run at a time drives the runtime: its device choice, the learned
    // table, the lanes and Par.ranOn's record are the process's, not a
    // thread's. A block that starts while another thread's block runs (a
    // loop --par-style made a block of, in a function several threads call)
    // runs on its own thread, serially, as its source reads, and touches none
    // of that state: three threads in one ran into each other's map and the
    // program crashed now and then.
    static void run(ParChunk* proto, i64 lo, i64 hi)
        {
#if !(ARCH_6502 || ARCH_m68k)
        // Whether this run is a link of a chain (#862), taken by every run.
        ParDevice.chainTake();
#endif
        if (hi <= lo)
            {
#if !(ARCH_6502 || ARCH_m68k)
            ParDevice.chainAfter();
#endif
            return;
            }
#if !(ARCH_6502 || ARCH_m68k)
        if (_xt_atomic_cas_i32((pointer)&gParActive, (i32)0, (i32)1) == (i32)0)
            {
            // Arrays that overlap, or items a guard says meet, take the
            // items in order here too (#942).
            ParHead* h = Par.headOf(proto);
            if (!ParDevice.guardsHold(proto, h, lo, hi) || ParDevice.bufferOverlap(proto, h, lo, hi))
                {
                Par.runInOrder(proto, lo, hi);
                return;
                }
            proto.lo = lo;
            proto.hi = hi;
            proto.cpuRun();
            return;
            }
        Par._runOwned(proto, lo, hi);
        ParDevice.chainAfter();
        _xt_atomic_store_i32((pointer)&gParActive, (i32)0);
#if ARCH_wasm32
        // The block is done: answers held while it waited on the GPU run
        // now, before the program goes on (#1811).
        if (_b_entry_waiting() != (u32)0)
            _b_entry_point();
#endif
#else
        Par._runOwned(proto, lo, hi);
#endif
        }

    // The block's head (ParHead): its header line read once and kept for
    // the process, per block (its name and source). Any thread may ask.
    static ParHead* headOf(ParChunk* proto)
        {
        u8* name = proto.parName();
        u8* src = proto.gpuSource();
        u64 k = (u64)name * (u64)0x9E3779B97F4A7C15 ^ (u64)src;
        u32 at = (u32)((k ^ (k >> (u64)29)) & (u64)255);
#if !(ARCH_6502 || ARCH_m68k || ARCH_wasm32)
        // Without the lock first: a place, once set, holds its head for
        // good, and is set only after the head is read.
        for (u32 p = (u32)0; p < (u32)256; p = p + (u32)1)
            {
            ParHead* e = (ParHead*)_xt_atomic_load_ptr((pointer)&gParHeadTab[(at + p) & (u32)255]);
            if (e == (ParHead*)0)
                break;
            if (e.name == name && e.src == src)
                return e;
            }
#endif
#if !(ARCH_6502 || ARCH_m68k)
        while (_xt_atomic_cas_i32((pointer)&gParHeadLock, (i32)0, (i32)1) == (i32)0)
            {
            }
#endif
        ParHead* h = (ParHead*)0;
        for (u32 p = (u32)0; p < (u32)256; p = p + (u32)1)
            {
            u32 q = (at + p) & (u32)255;
            ParHead* e = gParHeads[q];
            if (e == (ParHead*)0)
                {
                h = Par.readHead(proto, name, src);
                gParHeads[q] = h;
#if ARCH_6502 || ARCH_m68k || ARCH_wasm32
                gParHeadTab[q] = (pointer)h;
#else
                _xt_atomic_store_ptr((pointer)&gParHeadTab[q], (pointer)h);
#endif
                break;
                }
            if (e.name == name && e.src == src)
                {
                h = e;
                break;
                }
            }
#if !(ARCH_6502 || ARCH_m68k)
        _xt_atomic_store_i32((pointer)&gParHeadLock, (i32)0);
#endif
        // Every place taken: read for this run alone.
        if (h == (ParHead*)0)
            h = Par.readHead(proto, name, src);
        return h;
        }

    static ParHead* readHead(ParChunk* proto, u8* name, u8* src)
        {
        ParHead* h = new ParHead();
        h.name = name;
        h.src = src;
        h.serial = ParDevice.serialOnly(src);
        h.kernel = ParDevice.hasKernel(src);
        h.mm = ParDevice.countWord(src, "mm=") > (u32)0;
        h.pairs = Par.pairsOf(src);
        h.slot = (i32)-1;
        h.defDev = proto.defaultDevice();
        h.loop = ParDevice.countWord(src, "loop") > (u32)0;
        h.ops = (i64)-1;
        if (src != (u8*)0)
            for (u32 i = (u32)0; src[i] != (u8)0 && src[i] != (u8)10; i = i + (u32)1)
                if (src[i] == (u8)' ' && src[i + (u32)1] == (u8)'o' && src[i + (u32)2] == (u8)'p' && src[i + (u32)3] == (u8)'s'
                    && src[i + (u32)4] == (u8)'=')
                    {
                    u32 at = i + (u32)5;
                    h.ops = ParDevice.num(src, &at);
                    break;
                    }
        ParDevice.parseGuards(h, src);
        ParDevice.parseBufs(h, src);
        // The small path's first bound, from the compiler's count of the
        // operations in one item (` ops=`): a run of at most PAR_SMALL_OPS
        // operations, taken as a nanosecond each, is one that neither the
        // CPU's other threads nor a GPU can finish sooner, their own costs
        // being more than that. A block whose items run loops of their own
        // has no such bound: one item may be any amount of work, and only a
        // measured run sets one (noteOneThread, or a fast run on the CPU's
        // lanes, noteFastLanes). A block with no GPU kernel takes the same
        // small run: its full path is the lanes, which a short run pays for
        // too (#1103).
        h.smallMax = (i64)0;
        if (!h.serial && !h.mm && !h.loop && h.ops >= (i64)0)
            {
            h.smallMax = (i64)PAR_SMALL_OPS / (h.ops > (i64)0 ? h.ops : (i64)1);
            h.tryMax = h.smallMax * (i64)8;
            }
        return h;
        }

#if !(ARCH_6502 || ARCH_m68k)
    // A small run (#957): the block's items over [lo, hi) on this thread, in
    // one run, as the CPU path runs them when it uses one thread, without
    // the device choice and its bookkeeping. Taken after the block's first
    // run has gone the full way, for a range of at most the head's
    // smallMax items, when nothing asks for another device (ParDevice.
    // smallOk) and XC_PAR_REPORT is not set (the report describes each
    // run's choice). Every 64th small run is timed, and two in a row that
    // take PAR_SMALL_US or more (one may be a thread switch) halve the
    // bound to below the size. False: the run goes the full way.
    static bool runSmall(ParChunk* proto, ParHead* h, i64 lo, i64 hi)
        {
        i64 n = hi - lo;
        if (ParDevice.reporting())
            return false;
        // A block's first run goes the full way, unless the full way would
        // open the GPU only to look its choice up (#1549) and the run is
        // within the bound from the compiler's count of its operations,
        // which no other device can beat: then it asks for no device. A
        // trial above the bound, and a first run that opens nothing anyway
        // (XC_PAR=cpu, or the GPU already known), go the full way as before.
        if (!h.fullRan && (h.smallMax <= (i64)0 || n > h.smallMax || !ParDevice.needsHardware(proto)))
            return false;
        // Above the bound, a block with a static one tries a size up to
        // eight times it, timed, at most once per doubling: under
        // PAR_SMALL_US, the bound rises to it. So does any size a one-thread
        // run's time an item says takes under PAR_SMALL_US (#962): a block
        // that only ever runs above eight times its first bound reaches it
        // too. That rate comes from the timed small runs, else from auto's
        // own timing of the block on one thread.
        bool trial = n > h.smallMax;
        if (trial && h.psItem == (i64)0)
            h.psItem = ParDevice.oneThreadPs(proto);
        // With no rate yet, one timed trial learns it, at a size no more
        // than 64 times the first bound (which takes an operation as a
        // nanosecond; vectorised code runs up to some fifty in one), so a
        // size far past it never pays a slow trial. A block whose items run
        // loops of their own has no such bound, and tries only a size whose
        // run on the CPU's lanes itself took under PAR_SMALL_US, twice (fastTwice,
        // noteFastLanes): that run's evidence, not a guess at an item's work
        // (#1103). Once for each power of two, whichever order the sizes come.
        u32 bucket = (u32)0;
        for (i64 v = n; v > (i64)1 && bucket < (u32)63; v = v >> (i64)1)
            bucket = bucket + (u32)1;
        u64 bit = (u64)1 << (u64)bucket;
        bool canTry = (h.tryMax != (i64)0
                       && (n <= h.tryMax || (h.psItem == (i64)0 && n <= h.tryMax * (i64)8)
                           || (h.psItem > (i64)0 && h.psItem * n < (i64)PAR_SMALL_US * (i64)1000000)))
                      || (h.fastTwice & bit) != (u64)0;
        if (trial && (!canTry || (h.triedBits & bit) != (u64)0))
            return false;
        if (h.pairs >= (i32)0 && ((lo ^ (i64)h.pairs) & (i64)1) != (i64)0)
            return false;
        if (!ParDevice.smallOk(proto, h, n))
            return false;
#if !ARCH_wasm32
        if (ParTiles.explicit())
            return false;
#endif
        bool timed = trial || (h.smallRuns & (u32)63) == (u32)0;
        h.smallRuns = h.smallRuns + (u32)1;
        if (trial)
            {
            h.tried = n;
            h.triedBits = h.triedBits | bit;
            }
        i64 t0 = timed ? ParDevice.nowUs() : (i64)0;
        // An array kept on a device (#15) faults back as it does in any CPU
        // run of the block.
        bool res = gParResEver;
        if (res)
            ParDevice.dispatchBegins(proto);
        proto.lo = lo;
        proto.hi = hi;
        proto.cpuRun();
        if (res)
            ParDevice.dispatchEnds();
        i64 took = timed ? ParDevice.nowUs() - t0 : (i64)0;
        // A timed run long enough to read (2 us or more) keeps the rate.
        if (timed && n >= (i64)256 && took >= (i64)2)
            h.psItem = took * (i64)1000000 / n + (i64)1;
        // The time a small run must beat: PAR_SMALL_US, or at a size the
        // lanes ran in more, their best time there (noteFastLanes).
        i64 lim = (i64)PAR_SMALL_US;
        if ((h.fastTwice & bit) != (u64)0 && h.lanesUs[bucket] > lim)
            lim = h.lanesUs[bucket];
        if (trial)
            {
            if (took < lim)
                h.smallMax = n;
            }
        else if (timed)
            {
            bool slow = took >= lim;
            if (slow && h.slowOnce)
                h.smallMax = n / (i64)2;
            h.slowOnce = slow;
            }
        ParDevice.ranOnly(proto, h, "cpu");
        return true;
        }
#endif

    // A run of n items on the CPU's lanes took us microseconds: under
    // PAR_LANES_TRY_US, its size's power of two may take one timed small run
    // (runSmall), kept when one thread beats the lanes' best time at that
    // size. Waking the lanes alone can cost a millisecond on a busy host, so
    // the comparison is with them, not with a fixed time.
    static void noteFastLanes(ParChunk* proto, i64 n, i64 us)
        {
        if (us >= (i64)PAR_LANES_TRY_US || n <= (i64)0)
            return;
        ParHead* h = Par.headOf(proto);
        if (h.serial || h.mm)
            return;
        u32 bucket = (u32)0;
        for (i64 v = n; v > (i64)1 && bucket < (u32)63; v = v >> (i64)1)
            bucket = bucket + (u32)1;
        if (h.lanesUs[bucket] == (i64)0 || us < h.lanesUs[bucket])
            h.lanesUs[bucket] = us < (i64)1 ? (i64)1 : us;
        u64 bit = (u64)1 << (u64)bucket;
        // The second run at a size: the lanes' best is now the better of two.
        // A first run pays for pages and caches the block touches first, and
        // can take several times a warm one; a trial beaten against it
        // stayed on one thread for good (the periodic check compares with
        // the same time), a million items running on one thread where the
        // lanes take a quarter of the time.
        if ((h.fastBits & bit) != (u64)0)
            h.fastTwice = h.fastTwice | bit;
        h.fastBits = h.fastBits | bit;
        // A size still on the lanes after its small trial may try again every
        // 64 such runs: one trial preempted on a loaded host, or a recheck
        // that halved the bound, would otherwise leave it on the lanes for
        // good, each run waking them (the small-loop gate leg took 182 ms
        // against 14 on one thread).
        h.lanesRuns = h.lanesRuns + (u32)1;
        if ((h.lanesRuns & (u32)63) == (u32)0)
            h.triedBits = h.triedBits & ~bit;
        }

    // A run of n items on the CPU took us microseconds, on one thread when
    // runCpu says so (gParRanOne): under PAR_SMALL_US, a run of n items or
    // fewer takes the small path from now on.
    static void noteOneThread(ParChunk* proto, i64 n, i64 us)
        {
        if (!gParRanOne || us >= (i64)PAR_SMALL_US)
            return;
        ParHead* h = Par.headOf(proto);
        if (!h.serial && !h.mm && n > h.smallMax)
            h.smallMax = n;
        }

    // The block's items over [lo, hi) one after another, each a run of its
    // own, as the loop it came from runs them (#942): a block whose items may
    // touch each other's elements at this run (two of its arrays overlap, or a
    // guard says two items meet). One run over the range is not that
    // loop: its item loop may run several items at once as SIMD lanes, each
    // reading its inputs before the items before it have stored theirs. A run
    // of one item has no lanes. Each run folds into the block's reductions in
    // item order, as the loop does.
    static void runInOrder(ParChunk* proto, i64 lo, i64 hi)
        {
        // A fixed reduction order (#2118): its runTree() takes the items in
        // order too, over the whole range at once.
        if (proto.treeOrder())
            {
            proto.lo = lo;
            proto.hi = hi;
            proto.cpuRun();
            return;
            }
        for (i64 k = lo; k < hi; k = k + (i64)1)
            {
            proto.lo = k;
            proto.hi = k + (i64)1;
            proto.cpuRun();
            }
        proto.lo = lo;
        proto.hi = hi;
        }

    // The GPU still opening in the background (#230), before a block's run
    // asks for it: the run waits for it, so its device (and the hardware key
    // its learned choices are kept under) and its results are those of any
    // other run (owner, 2026-11-30); except where auto's choices for this
    // size, kept under the last run's hardware key, are the CPU anyway
    // (ParDevice.warmCpuFits): that run starts on the CPU at once, as it
    // would with the GPU open. 0: go on with the run; 2: run it on the CPU.
    static i32 warmGate(ParChunk* proto, i64 lo, i64 hi)
        {
#if (ARCH_arm64 && !OS_ios) || ARCH_x86_64
        Par.warmDecided();
        if (_xt_atomic_load_i32((pointer)&gParWarmState) != (i32)1)
            return (i32)0;
        if (ParDevice.warmCpuFits(proto, hi - lo))
            {
            if (ParDevice.reporting())
                Log.info("par: %s: runs on the CPU while the GPU opens (its choice at this size)", ParDevice.shown(proto.parName()));
            return (i32)2;
            }
        if (ParDevice.warmCpuFaster(proto, hi - lo, ParDevice.nowUs() - gParWarmStart))
            {
            if (ParDevice.reporting())
                Log.info("par: %s: runs on the CPU, which finishes before the GPU would open", ParDevice.shown(proto.parName()));
            return (i32)2;
            }
#endif
        Par.warmWait(proto);
        return (i32)0;
        }

    // The process is ending: a warm-up still deciding does not open the GPU.
    // Called from the exit drain, before exit waits for an opening.
    static void warmCancel(void)
        {
#if (ARCH_arm64 && !OS_ios) || ARCH_x86_64
        _xt_atomic_cas_i32((pointer)&gParWarmState, (i32)3, (i32)0);
#endif
        }

    // Waits while the warm-up thread decides whether to open the GPU (state 3):
    // a block, or the settings store, used before then sees what it would have
    // seen had main decided (#1709). Returns at once in any other state.
    static void warmDecided(void)
        {
#if (ARCH_arm64 && !OS_ios) || ARCH_x86_64
        while (_xt_atomic_load_i32((pointer)&gParWarmState) == (i32)3)
            _xt_thread_yield();
#endif
        }

    // Waits while the GPU is still opening in the background (#230).
    static void warmWait(ParChunk* proto)
        {
#if (ARCH_arm64 && !OS_ios) || ARCH_x86_64
        Par.warmDecided();
        if (_xt_atomic_load_i32((pointer)&gParWarmState) != (i32)1)
            return;
        i64 w0 = ParDevice.nowUs();
        while (_xt_atomic_cas_i32((pointer)&gParWarmState, (i32)1, (i32)1) == (i32)1)
            _xt_thread_sleep_ms((u32)1);
        if (ParDevice.reporting())
            Log.info("par: %s: waited %ld us for the GPU to open", ParDevice.shown(proto.parName()), ParDevice.nowUs() - w0);
#endif
        }

    static void _runOwned(ParChunk* proto, i64 lo, i64 hi)
        {
        // Every way into a run passes here: none may ask for the GPU while
        // it is still opening in the background (#230).
        i32 warm = Par.warmGate(proto, lo, hi);
        ParHead* h = Par.headOf(proto);
        // A block --par-style=auto made from a plain loop that par-check could not
        // prove independent, or that a GPU could not run: its kernel is the
        // marker `// xcpar serial`, and it runs as its source reads, one item
        // after another, on this thread. First, before anything asks the
        // hardware: that cost a demoted loop 15 % over the plain one.
        // Its run() is compiled as the plain loop (no lanes), so one run
        // over the range is that loop.
        if (h.serial)
            {
            proto.lo = lo;
            proto.hi = hi;
            proto.cpuRun();
            ParDevice.ranOnly(proto, h, "serial");
            return;
            }
        // Two captured arrays that overlap, one written, run serially too
        // (the alias guard). Before the tile queue, which would split the
        // range across devices as well (#96).
        if (!ParDevice.guardsHold(proto, h, lo, hi))
            {
            if (ParDevice.reporting())
                Log.info("par: %s: at this run's offset two work items touch the same element, so it runs serially", ParDevice.shown(proto.parName()));
            Par.runInOrder(proto, lo, hi);
            ParDevice.ranOnly(proto, h, "serial");
            return;
            }
        if (ParDevice.bufferOverlap(proto, h, lo, hi))
            {
            if (ParDevice.reporting())
                Log.info("par: %s: two of its arrays overlap and one is written, so it runs serially", ParDevice.shown(proto.parName()));
            Par.runInOrder(proto, lo, hi);
            ParDevice.ranOnly(proto, h, "serial");
            return;
            }
        // A block writing f4 arrays, two elements to a byte (`pairs=` on its
        // header line): every piece of its range a thread takes starts on the
        // parity that keeps each byte to one thread, the CPU's chunks
        // (Par.cut), a GPU's threads (an even number of items each,
        // ParLayout.plan) and the tiles (even sizes, ParTiles). So the range
        // must start on it: when it does not, its first item runs here, on
        // this thread, before the rest, on a copy of the block whose
        // reductions are folded in after the rest's, and the rest starts on
        // the parity. (A GPU starts each thread's partials from the block's
        // own values, so the first item's cannot be in the block yet.)
        // `pairs=2`: its writes could not be placed, so it runs on one thread.
        i32 pairs = h.pairs;
        if (pairs == (i32)2)
            {
            proto.lo = lo;
            proto.hi = hi;
            proto.cpuRun();
            ParDevice.ranOnly(proto, h, "serial");
            return;
            }
#if !(ARCH_6502 || ARCH_m68k)
        // A small run on the calling thread, without the device choice
        // (#957).
        if (Par.runSmall(proto, h, lo, hi))
            return;
#endif
        // The full path from here: the record of where the run went starts
        // empty, and each device that takes part adds itself.
        h.fullRan = true;
        ParDevice.ranClear(proto);
        if (pairs >= (i32)0 && ((lo ^ (i64)pairs) & (i64)1) != (i64)0)
            {
            ParChunk* first = proto.copyChunk();
            first.lo = lo;
            first.hi = lo + (i64)1;
            first.run();
            if (lo + (i64)1 < hi)
                Par._runOwned(proto, lo + (i64)1, hi);
            else
                ParDevice.ranAdd(proto, String.withCString("cpu"));
            proto.merge(first);
            return;
            }
#if (ARCH_arm64 && !OS_ios) || ARCH_x86_64 || ARCH_wasm32
        // One array passed twice and written runs on the CPU's threads: a
        // device binds each of the two as its own buffer (#264).
        if (ParDevice.bufferAliased(proto, h))
            {
            if (ParDevice.reporting())
                Log.info("par: %s: one array is passed twice and written, so it runs on the CPU", ParDevice.shown(proto.parName()));
            Par.runCpu(proto, lo, hi);
            ParDevice.ranAdd(proto, String.withCString("cpu"));
            return;
            }
        // Its choice while the GPU is still opening: the CPU (warmGate). The
        // GPU's runtime is not asked anything until it is open.
        if (warm == (i32)2)
            {
            Par.runCpu(proto, lo, hi);
            ParDevice.ranAdd(proto, String.withCString("cpu"));
            return;
            }
        // The GPU's identity, for the hardware key auto keeps its choices
        // under, asked of the runtime only when choose() will look them up.
        // Not when its learned choice at this size is the CPU, under the last
        // run's key (#1549): such a run never asks the GPU anything.
        if (ParDevice.needsHardware(proto) && !ParDevice.cpuUnderLastKey(proto, hi - lo))
#if ARCH_wasm32
            ParDevice.setHardware(Par.gpuIdentity(), new String());
#else
            ParDevice.setHardware(Par.gpuIdentity(), ParDevice.workerIds(Par.gpuIdentity()));
        // Several devices on one tile queue (par-tiles-and-devices.md step
        // 3): every block when XC_PAR_WORKERS names the workers, else when
        // auto finds the GPUs (3) or every device (4) the fastest. Not on
        // wasm32: its runtime has no threads, so no CPU worker, and WebGPU
        // is one device.
        if (ParTiles.explicit() && ParTiles.run(proto, proto.gpuSource(), lo, hi, (i32)0))
            return;
#endif
#if !ARCH_wasm32
        // XC_PAR_PROBE=1: the block's first run is a sweep of tile sizes per
        // worker, written as priors (ParTiles.probe); the run itself follows.
        // Then one run of the whole block on the CPU path, as auto would time
        // it, on a scratch copy, and the arrays put back: the probe's choice
        // of CPU or GPU compares that with the GPU (ParTiles.probeDecide).
        //
        // Then auto's own measurement, carried to the end on this first run
        // (#148): each candidate's warm-up and timed runs, on copies of the
        // block with the arrays it writes put back after each, until auto
        // has decided and saved it, so a block that runs once per program
        // run is placed on the next run without measuring. Where that cannot
        // run (auto is not choosing, or the block's arrays are not known),
        // the sweep's own CPU-against-GPU choice stands as before.
        if (ParDevice.probing() && !ParDevice.probed(proto))
            {
            bool swept = ParTiles.probe(proto, proto.gpuSource(), lo, hi);
            if (Par.measureToEnd(proto, lo, hi))
                ParTiles.probeForget();
            else if (swept)
                {
                ParChunk* scratch = proto.copyChunk();
                i64 t0 = ParDevice.nowUs();
                Par.runCpu(scratch, lo, hi);
                i64 us = ParDevice.nowUs() - t0;
                ParTiles.probeRestore();
                ParTiles.probeDecide(proto, hi - lo, us);
                }
            }
#endif
        Par.dispatch(proto, lo, hi);
#else
        Par.runCpu(proto, lo, hi);
        ParDevice.ranAdd(proto, String.withCString("cpu"));
#endif
        }

#if (ARCH_arm64 && !OS_ios) || ARCH_x86_64 || ARCH_wasm32
#if !ARCH_wasm32
    // The probe's measurement to the end (#148): auto's runs of the block,
    // one after another on copies of it as it was before any ran (so a
    // reduction starts from its own initial value each time), the written
    // arrays put back after each, until auto stops measuring. True when it
    // finished: auto's choice is saved, and the arrays are as they were.
    static bool measureToEnd(ParChunk* proto, i64 lo, i64 hi)
        {
        if (!ParDevice.wouldMeasure(proto, hi - lo))
            return false;
        if (!ParTiles.keep(proto, proto.gpuSource(), lo, hi))
            return false;
        ParChunk* first = proto.copyChunk();
        bool done = false;
        u32 runs = (u32)0;
        while (!done && runs < (u32)32)
            {
            Par.dispatch(first.copyChunk(), lo, hi);
            ParTiles.putBack();
            runs = runs + (u32)1;
            done = !ParDevice.wouldMeasure(proto, hi - lo);
            }
        ParTiles.forgetKept();
        if (ParDevice.reporting())
            {
            if (done)
                Log.info("par: probe: %s: auto measured it to the end in %u runs%s", proto.parName(), runs,
                         proto.runsOnce() ? " (it runs once per program run)" : "");
            else
                Log.info("par: probe: %s: auto had not decided after %u runs", proto.parName(), runs);
            }
        return done;
        }
#endif

    // Where the block runs and the run itself: auto's choice (or the forced
    // device), then that device, falling back to the CPU.
    // A run of the block, with the runtime's own faults on resident arrays
    // told apart from the host's (#15).
    static void dispatch(ParChunk* proto, i64 lo, i64 hi)
        {
#if (ARCH_arm64 && !OS_ios) || ARCH_x86_64
        Par.warmWait(proto);
#endif
        ParDevice.dispatchBegins(proto);
        dispatchOne(proto, lo, hi);
        ParDevice.dispatchEnds();
        }

    // The program is all xc (#15): the driver has main call this first.
    static void markPure(void)
        {
        ParDevice.markPure();
        }

    // main's first act in a program that uses par (#230): when this run will
    // use a GPU, the device is opened on a thread of its own while the
    // program goes on, so the first block finds it open.
    static void warmUp(void)
        {
        if (_cpuLock)
            return;                     // nothing to open (#1995)
#if OS_windows
        // A process whose residency is off never parks a block, so its blocks
        // need no second view, which costs every registration with the CUDA
        // driver (#976). markPure has run by now, so the mode is final.
        if (!ParDevice.residentOn())
            _xtc_twin_set((i32)0);
#endif
#if (ARCH_arm64 && !OS_ios) || ARCH_x86_64
        if (ParDevice.warmUpRefused())
            return;
#if OS_macos
        // The settings are read on the warm-up thread (ParWarmUp.run), which
        // costs less than reading them here. Elsewhere they are a file or the
        // registry, cheaper to read than a thread is to start.
        _xt_atomic_store_i32((pointer)&gParWarmState, (i32)3);
        ParDevice.deferHookExit();
#else
        if (!ParDevice.warmUpWanted(ParDevice.store()))
            return;
        _xt_atomic_store_i32((pointer)&gParWarmState, (i32)1);
        _xtc_warm_busy((i32)1);
        gParWarmStart = ParDevice.nowUs();
#endif
        ParWarmUp* w = new ParWarmUp();
        Thread.spawn(&w.run);
#endif
        }

    static void dispatchOne(ParChunk* proto, i64 lo, i64 hi)
        {
#if (OS_windows || (ARCH_x86_64 && LIBC_glibc && !OS_android)) && !PAR_CPU_ONLY
        // A block over memory only a CUDA device addresses (#774, a tensor
        // from another library) runs there, as one run. Anywhere else its
        // first access to that memory stops the program with an error.
        if (ParDevice.anyExternal() && ParDevice.externalIn(proto, lo, hi) >= (i32)0)
            {
            ParDevice.useApi((i32)1);
            if (ParCuda.run(proto, proto.gpuSource(), lo, hi))
                {
                ParDevice.ranAdd(proto, ParCuda.identity());
                return;
                }
            ParDevice.cannotRun(proto, (i32)1);
            }
#endif
        // A chain is placed as one unit, by its first block (#862).
        i32 role = ParDevice.chainRole(proto);
        i32 choice = (i32)0;
        if (role == (i32)2)
            choice = ParDevice.chainFollow(proto, hi - lo);
        else
            {
            choice = ParDevice.choose(proto, hi - lo);
            if (role == (i32)1)
                ParDevice.chainLead(proto, choice);
            }
#if !ARCH_wasm32
        if (choice >= (i32)3)
            {
            ParSlice.flushFor(proto);
            if (ParTiles.run(proto, proto.gpuSource(), lo, hi, choice))
                return;
            choice = (i32)2;
            }
#endif
        if (choice == (i32)2)
            {
            ParDevice.deferTick(proto, hi - lo);
            // The block's sliced form, where asked for (#146): a stand-in
            // the device runs, its slices scattered back after (ParSlice).
            ParChunk* gp = ParSlice.wrapFor(proto, lo, hi);
#if PAR_CPU_ONLY
            // No GPU runtime in this program (#1995): straight to the CPU.
#elif ARCH_wasm32
            if (ParWebGpu.run(gp, gp.gpuSource(), lo, hi))
                {
                ParSlice.done(gp, proto, true);
                ParDevice.ranAdd(proto, ParWebGpu.identity());
                return;
                }
#elif OS_windows || (ARCH_x86_64 && LIBC_glibc && !OS_android)
            // NVIDIA's own driver or Vulkan (AMD, Intel, or NVIDIA where CUDA
            // is missing): auto measures both where both work and keeps the
            // faster; XC_PAR_GPU=cuda|vulkan picks one. If the one tried
            // cannot run the block, the other may.
            // Why one interface refused is said only if neither runs it.
            i32 api = ParDevice.chainApi(proto, role);
            ParDevice.holdReasons();
            if (api == (i32)1)
                {
                ParDevice.useApi((i32)1);
                ParDevice.tileRunStart(proto);
                if (ParCuda.run(gp, gp.gpuSource(), lo, hi))
                    {
                    ParDevice.dropHeld();
                    ParSlice.done(gp, proto, true);
                    ParDevice.ranAdd(proto, ParCuda.identity());
                    return;
                    }
                ParDevice.cannotRun(proto, (i32)1);
                }
            ParDevice.useApi((i32)2);
            if (ParVulkan.run(gp, gp.gpuSource(), lo, hi))
                {
                ParDevice.dropHeld();
                ParSlice.done(gp, proto, true);
                ParDevice.ranAdd(proto, ParVulkan.identity());
                return;
                }
            ParDevice.cannotRun(proto, (i32)2);
            if (api == (i32)2 && !ParDevice.vulkanOnly())
                {
                ParDevice.useApi((i32)1);
                ParDevice.tileRunStart(proto);
                if (ParCuda.run(gp, gp.gpuSource(), lo, hi))
                    {
                    ParDevice.dropHeld();
                    ParSlice.done(gp, proto, true);
                    ParDevice.ranAdd(proto, ParCuda.identity());
                    return;
                    }
                ParDevice.cannotRun(proto, (i32)1);
                }
            ParDevice.sayHeld();
#elif ARCH_x86_64 || OS_linux || OS_android
            if (ParVulkan.run(gp, gp.gpuSource(), lo, hi))
                {
                ParSlice.done(gp, proto, true);
                ParDevice.ranAdd(proto, ParVulkan.identity());
                return;
                }
#else
            if (ParMetal.run(gp, gp.gpuSource(), lo, hi))
                {
                ParSlice.done(gp, proto, true);
                ParDevice.ranAdd(proto, ParMetal.identity());
                return;
                }
#endif
            // No GPU took it: auto's measuring moves on to the CPU.
            ParSlice.done(gp, proto, false);
            ParDevice.gpuDeclined(proto);
            }
        ParSlice.flushFor(proto);
        i64 t0 = ParDevice.nowUs();
        gParRanOne = false;
        Par.runCpu(proto, lo, hi);
        i64 us = ParDevice.nowUs() - t0;
        Par.noteOneThread(proto, hi - lo, us);
        ParDevice.ranOnCpu(proto, us);
        ParDevice.ranAdd(proto, String.withCString("cpu"));
        }
#endif

#if ((ARCH_arm64 && !OS_ios) || ARCH_x86_64 || ARCH_wasm32) && !PAR_CPU_ONLY
    // The GPU this program would run on, as its runtime names it ("" for none).
    static String* gpuIdentity(void)
        {
#if ARCH_wasm32
        return ParWebGpu.identity();
#elif OS_windows || (ARCH_x86_64 && LIBC_glibc && !OS_android)
        if (!ParDevice.vulkanOnly())
            {
            String* c = ParCuda.identity();
            if (c.byteLength() > (u32)0)
                return c;
            }
        return ParVulkan.identity();
#elif ARCH_x86_64 || OS_linux || OS_android
        return ParVulkan.identity();
#else
        return ParMetal.identity();
#endif
        }
#else
    // No GPU runtime on this target (arm9, iOS) or in this program
    // (PAR_CPU_ONLY): no GPU, as ParDevice's hardware key reads it.
    static String* gpuIdentity(void)
        {
        return String.withCString("");
        }
#endif

    // The GPUs this program can use, appended to `out` as GPUInfo: each GPU
    // worker of par's set — every card, local or remote, but not the CPU pool
    // and not the Vulkan view of a card CUDA drives. Makes the worker set
    // ready first: the first call opens every GPU (hundreds of milliseconds,
    // as the first par block does). Empty with --par-devices=cpu or
    // XC_PAR_WORKERS=cpu, on wasm32 (WebGPU reports no memory), and on
    // targets without a GPU runtime. SystemState.gpus() returns these.
    static void gpuInfo(Array* out)
        {
#if !ARCH_wasm32
        ParTiles.gpuInfo(out);
#endif
        }

    // Whether the GPU worker set has been started (opened) in this process:
    // Par.gpuInfo and a par block's first run do; SystemState.start() watches
    // the GPU list only once it is.
    static bool gpuStarted(void)
        {
#if !ARCH_wasm32
        return ParTiles.started();
#else
        return false;
#endif
        }

    // The hardware the block's last run used, as its runtimes name it: "cpu",
    // "metal:…", "cuda:…", "vulkan:…", "remote:…" — several when the run was
    // split across devices; empty when it has not run. "serial" when the
    // runtime ran it item after item on the calling thread because running
    // it on the pool could change its answer (#462): two of its arrays
    // overlap and one is written, or --par-style=auto could not prove its
    // loop independent. A CPU run on one thread (XC_PAR_THREADS=1, auto's
    // one-thread choice, fewer items than threads) is "cpu". By the block's
    // name, as Par.device takes it: its source name, or file:line (a lifted loop
    // too). Float results can differ in their last bits from one device to
    // another; integer results never do.
    static Array* ranOn(u8* block)
        {
        return ParDevice.ranOn(block);
        }

    // Which device a block runs on: "cpu", "gpu" or "auto" (measure both
    // and keep the faster), by the block's name — its source name, or
    // file:line — or "par" for every block without its own. An app that keeps
    // the choice in its Settings passes it on here; XC_PAR overrides all.
    static void device(u8* block, u8* choice)
        {
#if (ARCH_arm64 && !OS_ios) || ARCH_x86_64 || ARCH_wasm32
        ParDevice.setDevice(block, choice);
#endif
        }

    // The parity a block's chunks start on, from ` pairs=<p>` on its header
    // line: a block writing f4 arrays, two elements to a byte, at k * i + c
    // with k odd needs every chunk but the first to start where k * i + c is
    // even, so that no two threads write the two halves of one byte: 0 or 1,
    // or 2 for a block whose writes could not be placed, which runs on one
    // thread. -1 for any other block.
    static i32 pairsOf(u8* src)
        {
        if (src == (u8*)0)
            return (i32)-1;
        for (u32 i = (u32)0; src[i] != (u8)0 && src[i] != (u8)10; i = i + (u32)1)
            if (src[i] == (u8)' ' && src[i + (u32)1] == (u8)'p' && src[i + (u32)2] == (u8)'a' && src[i + (u32)3] == (u8)'i'
                && src[i + (u32)4] == (u8)'r' && src[i + (u32)5] == (u8)'s' && src[i + (u32)6] == (u8)'=')
                return (i32)(src[i + (u32)7] - (u8)'0');
        return (i32)-1;
        }

    // Where chunk j of k starts for this block: cut's, but for a block with
    // a fixed reduction order (treeOrder) on a multiple of 256 items from lo,
    // so no 256-item chunk of its tree is split between two pieces.
    static i64 cutFor(ParChunk* c, i64 lo, i64 n, i64 j, i64 k, i32 pair)
        {
        if (!c.treeOrder())
            return Par.cut(lo, n, j, k, pair);
        if (j >= k)
            return lo + n;
        return lo + ((n * j) / k) / (i64)256 * (i64)256;
        }

    // ── The fixed reduction order (#2118) ──────────────────────────────────
    // Chunk: m items' values (m <= 256) in a[0..m), the rest the operation's
    // identity (-0.0 for +, which leaves every value as it is, -0.0
    // included; 1.0 for *), combined by the 256-wide stride-halving tree:
    // for s = 128, 64, ... 1, a[i] = a[i] op a[i + s]. Above the chunks: the
    // chunk values combined by the same tree, 256 at a time, level after
    // level, until one is left. A GPU's group of 256 threads uses this tree.
    static f64 chunkTreeAddF64(f64* a, u32 m)
        {
        for (u32 i = m; i < (u32)256; i = i + (u32)1)
            a[i] = Par.negZeroF64();
        for (u32 s = (u32)128; s > (u32)0; s = s >> (u32)1)
            for (u32 i = (u32)0; i < s; i = i + (u32)1)
                a[i] = a[i] + a[i + s];
        return a[0];
        }
    static f64 chunkTreeMulF64(f64* a, u32 m)
        {
        for (u32 i = m; i < (u32)256; i = i + (u32)1)
            a[i] = 1.0;
        for (u32 s = (u32)128; s > (u32)0; s = s >> (u32)1)
            for (u32 i = (u32)0; i < s; i = i + (u32)1)
                a[i] = a[i] * a[i + s];
        return a[0];
        }
    static f32 chunkTreeAddF32(f32* a, u32 m)
        {
        for (u32 i = m; i < (u32)256; i = i + (u32)1)
            a[i] = Par.negZeroF32();
        for (u32 s = (u32)128; s > (u32)0; s = s >> (u32)1)
            for (u32 i = (u32)0; i < s; i = i + (u32)1)
                a[i] = a[i] + a[i + s];
        return a[0];
        }
    static f32 chunkTreeMulF32(f32* a, u32 m)
        {
        for (u32 i = m; i < (u32)256; i = i + (u32)1)
            a[i] = (f32)1.0;
        for (u32 s = (u32)128; s > (u32)0; s = s >> (u32)1)
            for (u32 i = (u32)0; i < s; i = i + (u32)1)
                a[i] = a[i] * a[i + s];
        return a[0];
        }
    // The levels above the chunks: p[0..n) the chunks' values, overwritten.
    static f64 treeAddF64(f64* p, u64 n)
        {
        f64 t[256];
        if (n == (u64)0)
            return Par.negZeroF64();
        while (n > (u64)1)
            {
            u64 g = (n + (u64)255) / (u64)256;
            for (u64 k = (u64)0; k < g; k = k + (u64)1)
                {
                u64 m = n - k * (u64)256 < (u64)256 ? n - k * (u64)256 : (u64)256;
                for (u64 i = (u64)0; i < m; i = i + (u64)1)
                    t[i] = p[k * (u64)256 + i];
                p[k] = Par.chunkTreeAddF64(&t[0], (u32)m);
                }
            n = g;
            }
        return p[0];
        }
    static f64 treeMulF64(f64* p, u64 n)
        {
        f64 t[256];
        if (n == (u64)0)
            return 1.0;
        while (n > (u64)1)
            {
            u64 g = (n + (u64)255) / (u64)256;
            for (u64 k = (u64)0; k < g; k = k + (u64)1)
                {
                u64 m = n - k * (u64)256 < (u64)256 ? n - k * (u64)256 : (u64)256;
                for (u64 i = (u64)0; i < m; i = i + (u64)1)
                    t[i] = p[k * (u64)256 + i];
                p[k] = Par.chunkTreeMulF64(&t[0], (u32)m);
                }
            n = g;
            }
        return p[0];
        }
    static f32 treeAddF32(f32* p, u64 n)
        {
        f32 t[256];
        if (n == (u64)0)
            return Par.negZeroF32();
        while (n > (u64)1)
            {
            u64 g = (n + (u64)255) / (u64)256;
            for (u64 k = (u64)0; k < g; k = k + (u64)1)
                {
                u64 m = n - k * (u64)256 < (u64)256 ? n - k * (u64)256 : (u64)256;
                for (u64 i = (u64)0; i < m; i = i + (u64)1)
                    t[i] = p[k * (u64)256 + i];
                p[k] = Par.chunkTreeAddF32(&t[0], (u32)m);
                }
            n = g;
            }
        return p[0];
        }
    static f32 treeMulF32(f32* p, u64 n)
        {
        f32 t[256];
        if (n == (u64)0)
            return (f32)1.0;
        while (n > (u64)1)
            {
            u64 g = (n + (u64)255) / (u64)256;
            for (u64 k = (u64)0; k < g; k = k + (u64)1)
                {
                u64 m = n - k * (u64)256 < (u64)256 ? n - k * (u64)256 : (u64)256;
                for (u64 i = (u64)0; i < m; i = i + (u64)1)
                    t[i] = p[k * (u64)256 + i];
                p[k] = Par.chunkTreeMulF32(&t[0], (u32)m);
                }
            n = g;
            }
        return p[0];
        }
    // -0.0, from its bits: a literal -0.0 could be folded to +0.0.
    static f64 negZeroF64(void)
        {
        u64 b = (u64)1 << (u64)63;
        return *(f64*)(pointer)&b;
        }
    static f32 negZeroF32(void)
        {
        u32 b = (u32)1 << (u32)31;
        return *(f32*)(pointer)&b;
        }

    // Where chunk j of k starts in [lo, lo + n): an equal cut, moved up one
    // item for a block that needs another parity (pairsOf), so a chunk is
    // one item longer or shorter; pair -1 leaves it.
    static i64 cut(i64 lo, i64 n, i64 j, i64 k, i32 pair)
        {
        i64 b = lo + (n * j) / k;
        if (pair >= (i32)0 && j > (i64)0 && j < k && ((b ^ (i64)pair) & (i64)1) != (i64)0)
            b = b + (i64)1;
        return b;
        }

    // The CPU path: one chunk per thread.
    // The block over [lo, hi) on the CPU's threads (runCpu) when no other
    // block holds the runtime, else serially on this thread: what a tensor
    // expression's kernel runs through, so it nests inside a par block as
    // Par.run does.
    static void runCpuShared(ParChunk* proto, i64 lo, i64 hi)
        {
        if (hi <= lo)
            return;
#if !(ARCH_6502 || ARCH_m68k)
        if (_xt_atomic_cas_i32((pointer)&gParActive, (i32)0, (i32)1) == (i32)0)
            {
            proto.lo = lo;
            proto.hi = hi;
            proto.cpuRun();
            return;
            }
        Par.runCpu(proto, lo, hi);
        _xt_atomic_store_i32((pointer)&gParActive, (i32)0);
#else
        proto.lo = lo;
        proto.hi = hi;
        proto.cpuRun();
#endif
        }

    static void runCpu(ParChunk* proto, i64 lo, i64 hi)
        {
#if PAR_MATMUL && ((ARCH_arm64 && !OS_ios && !OS_android) || (ARCH_x86_64 && !OS_windows))
        // A tensor's matrix product runs as tiles of C, on the matrix
        // kernels where they keep the block's answer (ParGemm.tensorRun).
        if (ParGemm.tensorRun(proto, lo, hi))
            return;
#endif
#if ARCH_6502 || ARCH_m68k || ARCH_wasm32
        gParRanOne = true;
        proto.lo = lo;
        proto.hi = hi;
        proto.cpuRun();
#else
        i64 n = hi - lo;
        i32 k = Par.threads();
        // A block auto finds faster on one thread (issue 9) runs on one.
        if (ParDevice.oneThread(proto, n))
            k = (i32)1;
        if ((i64)k > n)
            k = (i32)n;
        if (k <= (i32)1)
            {
            gParRanOne = true;
            proto.lo = lo;
            proto.hi = hi;
            proto.cpuRun();
            return;
            }
        // After the clamp, so a learned one-thread choice or XC_PAR_THREADS=1
        // still holds: the block's own run() then, on this thread.
        if (proto.runCpuSelf(lo, hi))
            return;
#if !ARCH_wasm32
        // The lanes made once for the process, unless they are taken: a
        // thread spawned per run cost a third of a small block's time. A run
        // there under PAR_SMALL_US marks its size (noteFastLanes): it may be
        // faster on this thread alone, and runSmall tries that once (#1103: a
        // block over 16 items, run some 14,000 times, woke the lanes each time).
        i64 lt0 = ParDevice.nowUs();
        if (ParCpuLanes.run(proto, lo, hi, k))
            {
            Par.noteFastLanes(proto, n, ParDevice.nowUs() - lt0);
            return;
            }
#endif
        // The calling thread takes the first chunk itself, on `proto`, so a
        // block costs k - 1 spawns and its reductions land in proto directly.
        Array* chunks = new Array();
        Array* threads = new Array();
        Array* runners = new Array();
        i32 pair = Par.pairsOf(proto.gpuSource());
        // A divide by zero in one of them: the lowest chunk's is reported (#1923).
        ParTrapSlot* trap = ParTrap.slot(lo);
        for (i32 j = (i32)1; j < k; j = j + (i32)1)
            {
            ParChunk* c = proto.copyChunk();
            c.lo = Par.cutFor(proto, lo, n, (i64)j, (i64)k, pair);
            c.hi = Par.cutFor(proto, lo, n, (i64)(j + (i32)1), (i64)k, pair);
            chunks.add((Object*)c);
            ParTrapRunner* r = new ParTrapRunner();
            r.chunk = c;
            r.slot = trap;
            r.done = Atomic.withValue((i32)0);
            runners.add((Object*)r);
            threads.add((Object*)Thread.spawn(&r.go));
            }
        // This thread runs the first chunk: a trap there is the first a serial
        // run meets, and is reported at once.
        ParTrapCtx* tc = ParTrap.enter(trap, true, (Atomic*)0, (Object*)0);
        proto.lo = lo;
        proto.hi = Par.cutFor(proto, lo, n, (i64)1, (i64)k, pair);
        proto.cpuRun();
        ParTrap.leave(tc);
        // A chunk that trapped has stopped without ending its thread.
        for (u32 j = (u32)0; j < runners.count(); j = j + (u32)1)
            while (((ParTrapRunner*)runners.get(j)).done.load() == (i32)0)
                Thread.yield();
        ParTrap.check(trap);
        for (u32 j = (u32)0; j < threads.count(); j = j + (u32)1)
            ((Thread*)threads.get(j)).join();
        for (u32 j = (u32)0; j < chunks.count(); j = j + (u32)1)
            proto.merge((ParChunk*)chunks.get(j));
#endif
        }

#if !(ARCH_6502 || ARCH_m68k || ARCH_wasm32)
    // XC_PAR_THREADS when it holds a positive number, else the machine's CPUs.
    static i32 threads(void)
        {
        String* v = Platform.env(String.withCString("XC_PAR_THREADS"));
        i32 n = (i32)0;
        for (u32 i = (u32)0; i < v.byteLength(); i = i + (u32)1)
            {
            u8 c = v.byteAt(i);
            if (c < (u8)'0' || c > (u8)'9')
                {
                n = (i32)0;
                break;
                }
            n = n * (i32)10 + (i32)(c - (u8)'0');
            }
        if (n > (i32)0)
            return n;
        i32 cpus = Thread.cpuCount();
        return cpus > (i32)0 ? cpus : (i32)1;
        }
#endif
#if ARCH_wasm32
    // One: on wasm32 a block runs on the calling thread (a page has no
    // worker pool), so ParGemm splits nothing (#1363).
    static i32 threads(void)
        {
        return (i32)1;
        }
#endif
    }
#endif

// From C: the hardware a block's last run used, as Par.ranOn gives it, joined
// with ", " ("cuda:…, cpu"); "" when it has not run. The block is named as
// XC_PAR_REPORT names it: file:line for a loop --par-style=auto made a block of.
// The text stays valid until the next call for the same block.
u8* xc_par_ran_on(u8* block)
{
#if ARCH_6502 || ARCH_m68k
    return (u8*)"";
#else
    return ParDevice.ranOnText(block);
#endif
}

// From a tensor expression's kernel (XTParser+TensorKernels.m): where the
// expression is, `file:line`, which XC_PAR_REPORT names its blocks by. Set
// on the kernel's own thread before its blocks run.
void xc_par_site(u8* site)
{
#if !(ARCH_6502 || ARCH_m68k)
    ParDevice.siteSet(site);
#endif
}
