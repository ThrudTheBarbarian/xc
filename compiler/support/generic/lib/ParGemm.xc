// ParGemm.xc — the driver behind a recognised matrix multiply (idiom-matmul).
//
// The compiler calls a matrix kernel in front of a matrix-multiply nest:
//
//   bool kernel(T* A, T* B, T* C, u64 M | N << 32, u32 K, u32 lda, u32 ldb, u32 ldc)
//
// which writes C = A * B for exactly that sub-matrix and returns false when
// the nest must run instead (the nest then writes all of C). Each element is
// the nest's chain in k order, so the kernel can be called on any tile of C's
// rows and columns, with A, B and C advanced to it and the full strides, and
// the result is the same bit for bit. K is never split: each kernel blocks it
// inside.
//
// Where the program has the par runtime, a large product calls ParGemm.drive
// with the kernel's address instead. drive cuts C into tiles, sized to keep a
// panel of B in the cache across the tiles of one column, and runs them as
// the work items of a par block (Par.run), so XC_PAR, XC_PAR_THREADS, the
// learned table and the serial fallback all apply, and a product inside a par
// block that is already running runs its tiles on its own thread. One call
// for C's first row comes first, on the calling thread, before any other
// thread calls the kernel: a kernel makes its one-time choices (the CPU's
// units, a self-test) on its first call. A tile that returns false makes
// drive return false, and the nest writes all of C again: tiles from the
// kernel and tiles from the nest are never mixed. A small product is one call
// of the kernel. The sizes below were measured (private:docs/Design/
// xc-tensor-framework.md, step T4a).
#import "Foundation.xc"
#import "Math.xc"
// The par runtime's ParChunk, which a product's chunk is. In a program Par.xc
// imports this file before declaring it, and this import is then a no-op: the
// unit has it already. Read on its own (the sema, ast and IR differentials
// read every library file so), it brings it itself. An undeclared ParChunk*
// used to read as void* (#1755).
#import "Par.xc"
#if ARCH_wasm32 && !PAR_CPU_ONLY
// WebGPU's skinny kernel for ParMatVecChunk's ` mm=` word (#1363).
#import "ParGemmGpu.xc"
#endif
// A product of at most this many rows is skinny, on the CPU and on a GPU
// (ParGemmGpu.xc defines it too; whichever comes first).
#ifndef PAR_SKINNY_ROWS
#define PAR_SKINNY_ROWS 8
#endif

// A matrix kernel's signature (the comment at the top).
typedef bool ParGemmKernel(pointer a, pointer b, pointer c, u64 mn, u32 kk, u32 lda, u32 ldb, u32 ldc);
#if !ARCH_wasm32
pointer malloc(u64 n);
void free(pointer p);
#endif
pointer memcpy(pointer dst, pointer src, u64 n);
#if OS_macos && ARCH_arm64
i32 sysctlbyname(u8* name, pointer oldp, u64* oldlenp, pointer newp, u64 newlen);
#endif
#if ARCH_arm64
// The selected kernel's register block and preferred tile (the arm64 back
// end's, private:docs/Design/neon-matmul.md): t 0 for f32, 1 for f64; MR in
// bits 0-15, NR in 16-31, tile rows in 32-47, tile columns in 48-63.
u64 __xt_mm_tiles(u32 t);
#endif
#if ARCH_arm64 || (ARCH_x86_64 && !OS_windows)
// The skinny product's kernels (the back end's, #927), f32, bf16 and f16
// weights: ParSkinny's whole passes of outputs, the outputs done.
struct _XtSkinnyArgs { pointer x; pointer w; pointer c; i64 m; i64 n; i64 kk; i64 jw; i64 yc; }
#endif
#if ARCH_arm64
i64 __xt_neon_skinny_f32(_XtSkinnyArgs* a);
i64 __xt_neon_skinny_bf16(_XtSkinnyArgs* a);
i64 __xt_neon_skinny_f16(_XtSkinnyArgs* a);
i64 __xt_neon_skinnyc_f32(_XtSkinnyArgs* a);
// skinnyW's speed order, the 64 lanes (#2188): x row-major (m x k).
i64 __xt_neon_lanes_f32(_XtSkinnyArgs* a);
i64 __xt_neon_lanes_bf16(_XtSkinnyArgs* a);
i64 __xt_neon_lanes_f16(_XtSkinnyArgs* a);
#endif
// System V only: Inference imports this file on Windows too, where the loops
// run (the kernels take their arguments in rdi and keep only its callee-saved
// registers).
#if ARCH_x86_64 && !OS_windows
i64 __xt_x86_skinny_f32(_XtSkinnyArgs* a);
i64 __xt_x86_skinny_bf16(_XtSkinnyArgs* a);
i64 __xt_x86_skinny_f16(_XtSkinnyArgs* a);
i64 __xt_x86_skinnyc_f32(_XtSkinnyArgs* a);
#endif
#if ARCH_x86_64 && OS_linux
i32 open(u8* path, i32 flags, ...);   // variadic, as C declares it (FileHandle passes a mode)
i32 read(i32 fd, u8* buf, i32 len);
i32 close(i32 fd);
#endif

// The fused products ParGemm.swigluW and ParGemm.swigluGemm have run in this
// process (a test reads them).
i64 gParSwiGluRuns;
i64 gParSwiGluGemmRuns;

class ParGemm : ParChunk
    {
    // Scratch memory (packed panels, copies): the C allocator where there
    // is one, the program's own heap on wasm32, which has no malloc to
    // import (#1363).
    static pointer _alloc(u64 n)
        {
#if ARCH_wasm32
        return (pointer)new u8[n > (u64)0 ? n : (u64)1];
#else
        return malloc(n);
#endif
        }

    static void _release(pointer p)
        {
#if ARCH_wasm32
        if (p != (pointer)0)
            delete (u8*)p;
#else
        free(p);
#endif
        }

    pointer _k;
    pointer _a;
    pointer _b;
    pointer _c;
    u32 _m;
    u32 _n;
    u32 _kk;
    u32 _lda;
    u32 _ldb;
    u32 _ldc;
    u32 _esz;       // bytes per element
    u32 _tm;        // rows per tile
    u32 _tn;        // columns per tile
    u32 _mt;        // tiles down C
    i64 _tiles;     // tiles in all
    i64 _items;     // work items: runs of consecutive tiles
    i32 _fail;      // a tile's kernel returned false
    bool _pack;     // B's column panels are copied to one block each
    pointer _pk;    // this chunk's copy of one panel, or null
    u32 _ptj;       // the column of tiles it holds

    // One call of the kernel at `k`.
    static bool call(pointer k, pointer a, pointer b, pointer c, u64 mn, u32 kk, u32 lda, u32 ldb, u32 ldc)
        {
        ParGemmKernel* f = (ParGemmKernel*)k;
        return f(a, b, c, mn, kk, lda, ldb, ldc);
        }

    // The selected arm64 kernel's answer to __xt_mm_tiles for elements of
    // esz bytes, asked once per type (the call runs the kernel selection, on
    // the driver's thread before any tile), or 0 on x86-64.
    static u64 _tiles4;
    static u64 _tiles8;
    static u64 tiles(u32 esz)
        {
#if ARCH_arm64
        if (esz == (u32)8)
            {
            if (_tiles8 == (u64)0)
                _tiles8 = __xt_mm_tiles((u32)1);
            return _tiles8;
            }
        if (_tiles4 == (u64)0)
            _tiles4 = __xt_mm_tiles((u32)0);
        return _tiles4;
#else
        return (u64)0;
#endif
        }

    // The kernel's preferred tile rows and columns: 32 x 64 where it does
    // not say.
    static u32 prefRows(u32 esz)
        {
        u32 r = (u32)((ParGemm.tiles(esz) >> (u64)32) & (u64)65535);
        return r != (u32)0 ? r : (u32)32;
        }
    static u32 prefCols(u32 esz)
        {
        u32 c = (u32)(ParGemm.tiles(esz) >> (u64)48);
        return c != (u32)0 ? c : (u32)64;
        }

    // Whether the selected kernel for esz is Apple's AMX (M1-M3): a CPU
    // without SME whose kernel's register block is 32 rows (NEON's is 8).
    static bool amx(u32 esz)
        {
#if OS_macos && ARCH_arm64
        return ParGemm.unit() == (u32)0 && (ParGemm.tiles(esz) & (u64)65535) == (u64)32;
#else
        return false;
#endif
        }

    // The kind of matrix unit the kernel runs on: 1 Apple's SME (one to a
    // cluster of cores), 2 x86-64's vectors, 0 arm64's NEON (or AMX: amx()).
    // Asked once: every product reads it (threshold), and sysctlbyname cost
    // about 1.7 us a call, which a loop of small products paid each time
    // (matrix_mul_f32, 128^3 x 10000: 28 -> 46 ms on SME).
    static u32 _unit;   // the unit + 1; 0 until asked
    static u32 unit(void)
        {
        if (_unit == (u32)0)
            _unit = ParGemm.unitAsked() + (u32)1;
        return _unit - (u32)1;
        }
    static u32 unitAsked(void)
        {
#if OS_macos && ARCH_arm64
        i32 sme = (i32)0;
        u64 len = (u64)4;
        if (sysctlbyname("hw.optional.arm.FEAT_SME", (pointer)&sme, &len, (pointer)0, (u64)0) == (i32)0 && sme != (i32)0)
            return (u32)1;
        return (u32)0;
#elif ARCH_x86_64
        return (u32)2;
#else
        return (u32)0;
#endif
        }

    // The tile's rows and columns: multiples of the selected kernel's
    // preferred tile (__xt_mm_tiles; 32 x 64 on x86-64, whose kernels suit
    // the same shapes), wide enough that a call's fixed costs are small next
    // to its work, and a column panel of B (K x columns) that stays in the
    // cache while every tile down that column reads it: 8 MB of an Apple
    // cluster's 16 MB L2 (4096^3 on one thread: 512 columns 1.37 TFLOP/s,
    // 1024 0.58), 4 MB on x86-64. The one place tiles are chosen.
    static u32 tileRows(u32 m, u32 n, u32 kk, u32 esz)
        {
        u32 pr = ParGemm.prefRows(esz);
        return pr >= (u32)128 ? pr : ((u32)128 / pr) * pr;
        }
    static u32 tileCols(u32 m, u32 n, u32 kk, u32 esz)
        {
        u64 panel = ParGemm.unit() == (u32)2 ? (u64)4194304 : (u64)8388608;
        u32 pc = ParGemm.prefCols(esz);
        u32 cols = pc >= (u32)512 ? pc : ((u32)512 / pc) * pc;
        while (cols / (u32)2 >= pc && (u64)cols * (u64)kk * (u64)esz > panel)
            cols = ((cols / (u32)2) / pc) * pc;
        return cols;
        }

    // At most this many threads (0: the par runtime's count), for a product
    // of `mnk` multiply-adds. An Apple CPU with SME has one matrix unit to a
    // cluster of cores, shared by the cluster: one thread for each cluster of
    // performance cores (the efficiency cluster's unit is slower, and an
    // equal share for it holds the rest up): at 2048^3, 2 threads 2.92
    // TFLOP/s, 3 2.24, 8 2.42. Below 2^31 multiply-adds, four for each
    // cluster: the system places two short-lived threads on one cluster as
    // often as not, and more of them reach both (1024^3: 2 threads 1.45, 8
    // 2.02; 768^3: 1.66 and 2.47).
    // AMX (M1-M3, f32) is one unit to a cluster too, but its products gain
    // from every thread until they leave the cache: on an M3 Max (two
    // clusters of six), 2048^3 2 threads 16.5 ms, 16 threads 11.1; 4096^3 2
    // threads 88.9 ms, 3 82.6, 16 122.7. So one a cluster from 2^35
    // multiply-adds, the par runtime's count below.
    // On x86-64 Linux with two threads to a core, one thread a core unless
    // XC_PAR_THREADS says otherwise (4096^3: 1.20 TFLOP/s against 0.99).
    static u32 workers(u64 mnk, u32 esz)
        {
        u32 u = ParGemm.unit();
#if OS_macos && ARCH_arm64
        bool amx = u != (u32)1 && ParGemm.amx(esz);
        if (u != (u32)1 && !amx)
            return (u32)0;
        if (amx && mnk < (u64)34359738368)
            return (u32)0;
        i32 cores = (i32)0;
        i32 perL2 = (i32)0;
        u64 len = (u64)4;
        sysctlbyname("hw.perflevel0.physicalcpu", (pointer)&cores, &len, (pointer)0, (u64)0);
        len = (u64)4;
        sysctlbyname("hw.perflevel0.cpusperl2", (pointer)&perL2, &len, (pointer)0, (u64)0);
        if (cores <= (i32)0 || perL2 <= (i32)0)
            return (u32)0;
        u32 clusters = (u32)((cores + perL2 - (i32)1) / perL2);
        return !amx && mnk < (u64)2147483648 ? clusters * (u32)4 : clusters;
#elif ARCH_x86_64 && OS_linux
        if (Platform.env(String.withCString("XC_PAR_THREADS")).byteLength() > (u32)0)
            return (u32)0;
        u8[4] smt;
        smt[0] = (u8)0;
        i32 fd = open("/sys/devices/system/cpu/smt/active", (i32)0);
        if (fd < (i32)0)
            return (u32)0;
        i32 got = read(fd, &smt[0], (i32)1);
        close(fd);
        i32 cpus = Thread.cpuCount();
        if (got == (i32)1 && smt[0] == (u8)'1' && cpus >= (i32)4)
            return (u32)(cpus / (i32)2);
        return (u32)0;
#else
        return (u32)0;
#endif
        }

    // The elements from one row of a copied panel to the next.
    static u32 stride(u32 cols, u32 esz)
        {
        return ((cols * esz) & (u32)4095) == (u32)0 ? cols + (u32)64 / esz : cols;
        }

    // Tiles of `t` across `n`.
    static i64 count(u32 n, u32 t)
        {
        return (i64)((n + t - (u32)1) / t);
        }

    // Whether the panels of B are copied (tile below): where reading down
    // B's rows costs a page a row. SME and x86-64 from rows of a page (SME,
    // 2048^3 on one thread: 28.6 ms as B lies, 12.1 copied); NEON packs B
    // itself, and gains only from rows of four pages.
    static bool packs(u32 ldb, u32 esz)
        {
        u64 row = (u64)ldb * (u64)esz;
        return ParGemm.unit() == (u32)0 ? row >= (u64)16384 : row >= (u64)4096;
        }

    // Products of up to this many multiply-adds are one call: there, the
    // tiles' start costs more than the threads save: about 320^3 on SME,
    // 128^3 on x86-64, 80^3 on NEON.
    static u64 threshold(void)
        {
        u32 u = ParGemm.unit();
        return u == (u32)1 ? (u64)33554432 : (u == (u32)2 ? (u64)2097152 : (u64)524288);
        }

    // Work item w: the w-th of _items equal runs of the tiles, down a
    // column first, so a run's tiles share B's panel.
    void run(void)
        {
        i64 from = lo * _tiles / _items;
        i64 to = hi * _tiles / _items;
        for (i64 t = from; t < to; t = t + (i64)1)
            {
            u32 ti = (u32)(t % (i64)_mt);
            u32 tj = (u32)(t / (i64)_mt);
            if (!tile(ti, tj))
                _fail = (i32)1;
            }
        unpack();
        }

    bool tile(u32 ti, u32 tj)
        {
        u32 r0 = ti * _tm;
        u32 c0 = tj * _tn;
        u32 rows = _m - r0 < _tm ? _m - r0 : _tm;
        u32 cols = _n - c0 < _tn ? _n - c0 : _tn;
        u64 e = (u64)_esz;
        pointer a = (pointer)((u8*)_a + (u64)r0 * (u64)_lda * e);
        pointer b = (pointer)((u8*)_b + (u64)c0 * e);
        pointer c = (pointer)((u8*)_c + ((u64)r0 * (u64)_ldc + (u64)c0) * e);
        u32 ldb = _ldb;
        // The panel's K rows of `cols` elements, one after another: the
        // kernel reads B down its rows, and a row of B a page or more long
        // costs a page a row. A row of a multiple of 4 KB is padded by 64
        // bytes, or every row falls in the same cache sets (f64, 1024^3 on
        // one x86-64 thread: 46 GFLOP/s, padded 62). The same values, so the
        // same result.
        if (_pack && _kk > (u32)0)
            {
            if (_pk == (pointer)0)
                _pk = ParGemm._alloc((u64)_kk * (u64)ParGemm.stride(_tn, _esz) * e);
            if (_pk != (pointer)0)
                {
                if (_ptj != tj)
                    {
                    u64 rb = (u64)cols * e;
                    u64 pst = (u64)ParGemm.stride(cols, _esz) * e;
                    for (u32 k = (u32)0; k < _kk; k = k + (u32)1)
                        memcpy((pointer)((u8*)_pk + (u64)k * pst), (pointer)((u8*)b + (u64)k * (u64)_ldb * e), rb);
                    _ptj = tj;
                    }
                b = _pk;
                ldb = ParGemm.stride(cols, _esz);
                }
            }
        return ParGemm.call(_k, a, b, c, (u64)rows | ((u64)cols << (u64)32), _kk, _lda, ldb, _ldc);
        }

    void unpack(void)
        {
        if (_pk != (pointer)0)
            ParGemm._release(_pk);
        _pk = (pointer)0;
        _ptj = (u32)4294967295;
        }

    ParChunk* copyChunk(void)
        {
        ParGemm* g = new ParGemm();
        g._k = _k;
        g._a = _a;
        g._b = _b;
        g._c = _c;
        g._m = _m;
        g._n = _n;
        g._kk = _kk;
        g._lda = _lda;
        g._ldb = _ldb;
        g._ldc = _ldc;
        g._esz = _esz;
        g._tm = _tm;
        g._tn = _tn;
        g._mt = _mt;
        g._tiles = _tiles;
        g._items = _items;
        g._fail = (i32)0;
        g._pack = _pack;
        g._pk = (pointer)0;
        g._ptj = (u32)4294967295;
        return (ParChunk*)g;
        }

    void merge(ParChunk* other)
        {
        if (((ParGemm*)other)._fail != (i32)0)
            _fail = (i32)1;
        }

    u8* parName(void)
        {
        return "matmul";
        }

    // A product's arrays back on the host before any kernel reads them. An
    // array a GPU run left on the device (residency, or a run still pending)
    // comes back on its first touch, through the fault handler; a touch from
    // inside the SME kernel, in streaming mode, cannot run it (the handler's
    // own floating-point and NEON code is illegal there), and the process
    // stopped with SIGILL. Nothing happens for an array that is not kept.
    static void fetch(pointer a, pointer b, pointer c)
        {
        Par.sync(a);
        Par.sync(b);
        Par.sync(c);
        }

    // The product C = A * B over M x N x K, as the kernel at `k` computes it,
    // in tiles; false when the nest must run instead. esz: bytes per element
    // in its low byte; above it, driveOn's `how` (the compiler sets vec for
    // arm64's checked, accuracy kernel, which is NEON on every Mac: #844).
    static bool drive(pointer k, pointer a, pointer b, pointer c, u64 mn, u32 kk, u32 lda, u32 ldb, u32 ldc, u32 esz)
        {
        return ParGemm.driveOn(k, a, b, c, mn, kk, lda, ldb, ldc, esz & (u32)255, esz >> (u32)8);
        }

    // drive, with `how`: bit 0 (held), its tiles run by Par.runCpu, for a
    // caller that already holds the par runtime (a block the runtime is
    // running on the CPU), where Par.run would run them on the calling
    // thread alone; bit 1 (vec), `k` runs on the cores' own vector units, not
    // a matrix unit (the exact loops of TensorPar.xc), so the threads, the
    // size below which one call does, and the copying of B's panels are
    // NEON's. (One word, not two bools: an arm64 bool passed on the stack
    // is read as a word.)
    static bool driveOn(pointer k, pointer a, pointer b, pointer c, u64 mn, u32 kk, u32 lda, u32 ldb, u32 ldc, u32 esz, u32 how)
        {
        bool held = (how & (u32)1) != (u32)0;
        bool vec = (how & (u32)2) != (u32)0;
        ParGemm.fetch(a, b, c);
        u32 m = (u32)(mn & (u64)4294967295);
        u32 n = (u32)(mn >> (u64)32);
        if ((u64)m * (u64)n * (u64)kk <= (vec ? (u64)524288 : ParGemm.threshold()))
            return ParGemm.call(k, a, b, c, mn, kk, lda, ldb, ldc);
        ParGemm* g = new ParGemm();
        g._k = k;
        g._a = a;
        g._b = b;
        g._c = c;
        g._m = m;
        g._n = n;
        g._kk = kk;
        g._lda = lda;
        g._ldb = ldb;
        g._ldc = ldc;
        g._esz = esz;
        g._tm = ParGemm.tileRows(m, n, kk, esz);
        g._tn = ParGemm.tileCols(m, n, kk, esz);
        // Enough tiles to share: four for each thread, halving the tile's
        // columns to twice the preferred, then its rows to the preferred,
        // then its columns to the preferred (32 rows, 64 columns where the
        // kernel does not say). The columns first: the threads that share a
        // column of tiles each copy its panel of B.
        i64 cap = vec ? (i64)0 : (i64)ParGemm.workers((u64)m * (u64)n * (u64)kk, esz);
        i64 want = (i64)4 * (cap > (i64)0 ? cap : (i64)Par.threads());
        u32 pr = ParGemm.prefRows(esz);
        u32 pc = ParGemm.prefCols(esz);
        while (g._tn / (u32)2 >= (u32)2 * pc && ParGemm.count(m, g._tm) * ParGemm.count(n, g._tn) < want)
            g._tn = ((g._tn / (u32)2) / pc) * pc;
        while (g._tm / (u32)2 >= pr && ParGemm.count(m, g._tm) * ParGemm.count(n, g._tn) < want)
            g._tm = ((g._tm / (u32)2) / pr) * pr;
        while (g._tn / (u32)2 >= pc && ParGemm.count(m, g._tm) * ParGemm.count(n, g._tn) < want)
            g._tn = ((g._tn / (u32)2) / pc) * pc;
        g._mt = (m + g._tm - (u32)1) / g._tm;
        g._pack = vec ? (u64)ldb * (u64)esz >= (u64)16384 : ParGemm.packs(ldb, esz);
        g._pk = (pointer)0;
        g._ptj = (u32)4294967295;
        u32 nt = (n + g._tn - (u32)1) / g._tn;
        i64 tiles = (i64)g._mt * (i64)nt;
        g._tiles = tiles;
        g._items = tiles;
        if (cap > (i64)0 && g._items > cap)
            g._items = cap;
        // A first call here, before any other thread calls the kernel, which
        // makes its one-time choices then: C's first row, which tile 0 writes
        // again, the same.
        u32 cols0 = n < g._tn ? n : g._tn;
        if (!ParGemm.call(k, a, b, c, (u64)1 | ((u64)cols0 << (u64)32), kk, lda, ldb, ldc))
            return false;
        g._fail = (i32)0;
        if (held)
            Par.runCpu((ParChunk*)g, (i64)0, g._items);
        else
            Par.run((ParChunk*)g, (i64)0, g._items);
        g.unpack();
        return g._fail == (i32)0;
        }

    // A skinny product (#914): out[i, j] = the sum over k of x[i, k] * w[j, k]
    // for m <= 8 rows of x, each element the k-ordered chain from +0.0 with
    // its multiply and add each rounded, as the tiles' exact loops; the
    // weight w is read through any view, no copy: row-contiguous (k stride 1,
    // a transposed [out, in] weight) runs each output as its own chain,
    // several outputs a pass sharing x's row; column-contiguous (output
    // stride 1, a [k, n] weight) runs along the outputs, each lane its own
    // chain. The work items are runs of outputs. False when neither layout
    // fits (the tiles run instead).
    static bool skinny(u32 esz, pointer x, i64 ox, i64 yx, i64 kx, pointer w, i64 ow, i64 jw, i64 kw,
                       pointer c, i64 oc, i64 yc, i64 jc, i64 m, i64 n, i64 kk, bool alone)
        {
        if (m <= (i64)0 || n <= (i64)0 || m > (i64)8 || (esz != (u32)4 && esz != (u32)8))
            return false;
        // A column-contiguous weight only for f32 with the back end's kernel
        // (#927): without it the tiles are faster than the column loops.
        if (kw != (i64)1 && (esz != (u32)4 || jw != (i64)1 || jc != (i64)1 || !ParSkinny.kernelOkC()))
            return false;
#if ARCH_x86_64
        // x86-64: fewer than 64 outputs a thread stay on the tiles, which
        // share them out more finely (#914's attention p . V, 128 outputs:
        // 0.15-0.20 ms there against 0.26 on an i5-14500's threads)
        if (kw != (i64)1 && n < (i64)64 * (i64)Par.threads())
            return false;
#endif
        ParSkinny* g = new ParSkinny();
        g._esz = esz;
        g._wt = (u32)0;
        g._lanes = false;
        g._w = w;
        g._ow = ow;
        g._jw = jw;
        g._kw = kw;
        g._c = c;
        g._oc = oc;
        g._yc = yc;
        g._jc = jc;
        g._m = m;
        g._n = n;
        g._kk = kk;
        // x's rows, contiguous (m x k elements at most 8 rows): one copy.
        g._x = ParGemm._alloc((u64)(m * (kk > (i64)0 ? kk : (i64)1)) * (u64)esz);
        if (g._x == (pointer)0)
            return false;
        for (i64 i = (i64)0; i < m; i = i + (i64)1)
            for (i64 k = (i64)0; k < kk; k = k + (i64)1)
                {
                u64 at = (u64)(ox + i * yx + k * kx) * (u64)esz;
                u64 to = (u64)(i * kk + k) * (u64)esz;
                if (esz == (u32)8)
                    *(u64*)((u8*)g._x + to) = *(u64*)((u8*)x + at);
                else
                    *(u32*)((u8*)g._x + to) = *(u32*)((u8*)x + at);
                }
        // Runs of outputs: row-contiguous in blocks of 8 outputs (64 with
        // the kernel), column-contiguous in blocks of 256; four runs a
        // thread, or one when small.
        g._jb = kw == (i64)1 ? (i64)8 : (i64)256;
        if (esz == (u32)4 && g.useKernel() && kw == (i64)1)
            g._jb = (i64)64;
        // the column kernel with too few outputs for a block of 256 a
        // thread: blocks of 64 (a multiple of every run), so the threads
        // share them (attention's p . V has 128)
        if (kw != (i64)1 && g._kern && n < (i64)256 * (i64)Par.threads())
            g._jb = (i64)64;
        i64 blocks = (n + g._jb - (i64)1) / g._jb;
        i64 want = (i64)4 * (i64)Par.threads();
        if (m * n * kk < (i64)65536)
            want = (i64)1;
        g._items = blocks < want ? blocks : want;
        g._blocks = blocks;
        if (alone)
            g._items = (i64)1;
        if (g._items <= (i64)1)
            {
            g._items = (i64)1;
            g.lo = (i64)0;
            g.hi = (i64)1;
            g.run();
            }
        else
            Par.runCpu((ParChunk*)g, (i64)0, g._items);
        g.release();
        return true;
        }

    // The skinny path for an f32 x and output with a weight of its own
    // element (Inference.linear's x [m, in] times W [out, in]ᵀ, W in f32,
    // bf16 or f16, read where it lies, widened in the registers): `wt` 0 f32,
    // 1 bf16, 2 f16. The weight row-contiguous (k stride 1); any m (beyond 8
    // the same chains, more of them). Each output the k-ordered chain from
    // +0.0 of x times the widened weight, a multiply and an add each
    // rounded. `how` bit 0, the block's goal is speed: the sum in 64 lanes
    // instead, lane l the chain from +0.0 of the elements whose k is l
    // modulo 64 below the last whole 64, the rest of k added to lanes 0, 1,
    // ... in order, then the 64 lanes added in order from +0.0 (each multiply
    // and add rounded): an order a vector unit runs at its width. `how` bit
    // 1: run on the calling thread (a caller that is itself one piece of a
    // split over the threads: ParMatVecChunk's run). Bit 2: the caller is
    // inside Par.runCpu, holding the runtime, so the blocks go to the threads
    // through Par.runCpu itself (runCpuShared would run them serially there:
    // ParMatVecChunk's runCpuSelf). False for another layout.
    static bool skinnyW(u32 wt, pointer x, i64 ox, i64 yx, i64 kx, pointer w, i64 ow, i64 jw, i64 kw,
                        pointer c, i64 oc, i64 yc, i64 jc, i64 m, i64 n, i64 kk, u32 how)
        {
        if (m <= (i64)0 || n <= (i64)0 || kw != (i64)1 || wt > (u32)2)
            return false;
        // The 64 lanes take every row in one pass: their kernel and loops
        // keep one output's sums at a time, so each block of the weight is
        // read once for all the rows.
        if ((how & (u32)1) != (u32)0)
            {
            ParGemm.skinnyW8(wt, x, ox, yx, kx, w, ow, jw, kw, c, oc, yc, jc, m, n, kk, how);
            return true;
            }
        // Up to 8 rows of x a pass (the kernel's sums are 8 rows by 8 outputs).
        for (i64 i0 = (i64)0; i0 < m; i0 = i0 + (i64)8)
            {
            i64 mm = m - i0 < (i64)8 ? m - i0 : (i64)8;
            ParGemm.skinnyW8(wt, x, ox + i0 * yx, yx, kx, w, ow, jw, kw, c, oc + i0 * yc, yc, jc, mm, n, kk, how);
            }
        return true;
        }

    static void skinnyW8(u32 wt, pointer x, i64 ox, i64 yx, i64 kx, pointer w, i64 ow, i64 jw, i64 kw,
                         pointer c, i64 oc, i64 yc, i64 jc, i64 m, i64 n, i64 kk, u32 how)
        {
        ParSkinny* g = new ParSkinny();
        g._lanes = (how & (u32)1) != (u32)0;
        g._esz = (u32)4;
        g._wt = wt;
        g._w = w;
        g._ow = ow;
        g._jw = jw;
        g._kw = kw;
        g._c = c;
        g._oc = oc;
        g._yc = yc;
        g._jc = jc;
        g._m = m;
        g._n = n;
        g._kk = kk;
        // x's rows as they lie where they are contiguous (each piece of a
        // split over the threads read and copied all of x: a quarter of a
        // decode step's time at one row), else one copy
        if (kx == (i64)1 && (m == (i64)1 || yx == kk))
            {
            g._x = (pointer)((u8*)x + (u64)ox * (u64)4);
            g._xLent = true;
            }
        else
            {
            g._x = ParGemm._alloc((u64)(m * (kk > (i64)0 ? kk : (i64)1)) * (u64)4);
            if (g._x == (pointer)0)
                return;
            for (i64 i = (i64)0; i < m; i = i + (i64)1)
                for (i64 k = (i64)0; k < kk; k = k + (i64)1)
                    *(u32*)((u8*)g._x + (u64)(i * kk + k) * (u64)4) = *(u32*)((u8*)x + (u64)(ox + i * yx + k * kx) * (u64)4);
            }
        // One work item a block of 8 outputs (64 with the kernel), on the
        // CPU's threads directly (as the tensor operations run theirs):
        // Par.run's choice of device cost a third of the time of a decode
        // step's product.
        g._jb = (g._lanes ? g.useLanesKernel() : g.useKernel()) ? (i64)64 : (i64)8;
        g._blocks = (n + g._jb - (i64)1) / g._jb;
        g._items = m * n * kk < (i64)65536 || (how & (u32)2) != (u32)0 ? (i64)1 : g._blocks;
        // The lanes kernel's items each at least 2^19 multiply-adds (some 30
        // us of one core): a thread woken for less costs more than its share
        // saves (bf16 [1, 2048] . [1024, 2048] on an M4 Max: 4 items 0.045
        // ms, 16 0.078).
        if (g._kern && g._lanes && g._items > (i64)1)
            {
            i64 want = m * n * kk / (i64)524288;
            if (want < (i64)1)
                want = (i64)1;
            if (want < g._items)
                g._items = want;
            }
        if (g._items <= (i64)1)
            {
            g._items = (i64)1;
            g.lo = (i64)0;
            g.hi = (i64)1;
            g.run();
            }
        else if ((how & (u32)4) != (u32)0)
            Par.runCpu((ParChunk*)g, (i64)0, g._items);
        else
            Par.runCpuShared((ParChunk*)g, (i64)0, g._items);
        g.release();
        }

    // Inference.swigluLinear with row-contiguous weights (#2213): out =
    // swiglu(x times gate^T, x times up^T) with both products and the
    // activation in one dispatch over blocks of outputs, and the bits of
    // the three separate calls (the gate's outputs into out, the up's into
    // a scratch block, by ParSkinny's kernels and loops, then each element
    // replaced by gate / (1.0f + exp(-gate)) * up). Both weights
    // row-contiguous (k stride 1), the same element type (wt 0 f32, 1
    // bf16, 2 f16); out's columns contiguous (jc 1). `how` as skinnyW:
    // bit 0 the 64 lanes (skinnyW's speed order), bit 1 on the calling
    // thread, bit 2 the caller holds the par runtime. False for another
    // layout.
    static bool swigluW(u32 wt, pointer x, i64 ox, i64 yx, i64 kx,
                        pointer wg, i64 owg, i64 jwg, pointer wu, i64 owu, i64 jwu,
                        pointer c, i64 oc, i64 yc, i64 jc, i64 m, i64 n, i64 kk, u32 how)
        {
        if (m <= (i64)0 || n <= (i64)0 || wt > (u32)2 || jc != (i64)1)
            return false;
        gParSwiGluRuns = gParSwiGluRuns + (i64)1;
        // As skinnyW: the 64 lanes take every row in one pass (up to 15
        // rows, the scratch block's bound below; more go 8 rows a pass,
        // the same sums), else up to 8 rows of x a pass.
        if ((how & (u32)1) != (u32)0 && m <= (i64)15)
            {
            ParGemm.swigluW8(wt, x, ox, yx, kx, wg, owg, jwg, wu, owu, jwu,
                             c, oc, yc, jc, m, n, kk, how);
            return true;
            }
        for (i64 i0 = (i64)0; i0 < m; i0 = i0 + (i64)8)
            {
            i64 mm = m - i0 < (i64)8 ? m - i0 : (i64)8;
            ParGemm.swigluW8(wt, x, ox + i0 * yx, yx, kx, wg, owg, jwg, wu, owu, jwu,
                             c, oc + i0 * yc, yc, jc, mm, n, kk, how);
            }
        return true;
        }

    static void swigluW8(u32 wt, pointer x, i64 ox, i64 yx, i64 kx,
                         pointer wg, i64 owg, i64 jwg, pointer wu, i64 owu, i64 jwu,
                         pointer c, i64 oc, i64 yc, i64 jc, i64 m, i64 n, i64 kk, u32 how)
        {
        ParSwiGLU* s = new ParSwiGLU();
        ParSkinny* g = new ParSkinny();
        ParSkinny* u = new ParSkinny();
        bool lanes = (how & (u32)1) != (u32)0;
        g._lanes = lanes; g._esz = (u32)4; g._wt = wt;
        g._w = wg; g._ow = owg; g._jw = jwg; g._kw = (i64)1;
        g._c = c; g._oc = oc; g._yc = yc; g._jc = jc;
        g._m = m; g._n = n; g._kk = kk;
        u._lanes = lanes; u._esz = (u32)4; u._wt = wt;
        u._w = wu; u._ow = owu; u._jw = jwu; u._kw = (i64)1;
        u._c = (pointer)0; u._oc = (i64)0; u._yc = (i64)0; u._jc = (i64)1;
        u._m = m; u._n = n; u._kk = kk;
        // x's rows as they lie where they are contiguous, else one copy (as
        // skinnyW8; both products read it)
        if (kx == (i64)1 && (m == (i64)1 || yx == kk))
            {
            g._x = (pointer)((u8*)x + (u64)ox * (u64)4);
            g._xLent = true;
            }
        else
            {
            g._x = ParGemm._alloc((u64)(m * (kk > (i64)0 ? kk : (i64)1)) * (u64)4);
            if (g._x == (pointer)0)
                return;
            for (i64 i = (i64)0; i < m; i = i + (i64)1)
                for (i64 k = (i64)0; k < kk; k = k + (i64)1)
                    *(u32*)((u8*)g._x + (u64)(i * kk + k) * (u64)4) = *(u32*)((u8*)x + (u64)(ox + i * yx + k * kx) * (u64)4);
            }
        bool kkern = lanes ? g.useLanesKernel() : g.useKernel();
        g._jb = kkern ? (i64)64 : (i64)8;
        u._jb = g._jb;
        u._kern = g._kern;
        u._xk = g._xk;
        u._x = g._x;
        u._xLent = true;
        g._blocks = (n + g._jb - (i64)1) / g._jb;
        u._blocks = g._blocks;
        g._items = m * n * kk < (i64)65536 || (how & (u32)2) != (u32)0 ? (i64)1 : g._blocks;
        // The lanes kernel's items each at least 2^19 multiply-adds (as
        // skinnyW8).
        if (g._kern && lanes && g._items > (i64)1)
            {
            i64 want = m * n * kk / (i64)524288;
            if (want < (i64)1)
                want = (i64)1;
            if (want < g._items)
                g._items = want;
            }
        u._items = g._items;
        s._g = g; s._u = u; s._c = c; s._oc = oc; s._yc = yc;
        s._ib = g._jb; s._nb = g._blocks; s._items = g._items; s._m = m; s._n = n;
        if (g._items <= (i64)1)
            {
            s.lo = (i64)0;
            s.hi = (i64)1;
            s.run();
            }
        else if ((how & (u32)4) != (u32)0)
            Par.runCpu((ParChunk*)s, (i64)0, s._items);
        else
            Par.runCpuShared((ParChunk*)s, (i64)0, s._items);
        s.release();
        }

#if PAR_MATMUL
    // A tensor's matrix product (tensor<T, 2>.matmul) on the CPU. The
    // compiler writes it as a par block over the storages' elements, which a
    // GPU runs as ParGemmGpu's tiles; where the runtime runs it on the CPU
    // instead (its choice, XC_PAR, or a GPU that cannot), Par.runCpu hands it
    // here, and it runs as C's tiles on the threads, each tile a call of the
    // unit's tile function (TensorPar.xc): a kernel call, or exact loops where
    // the kernel would fuse what the block's goal keeps apart. The functions,
    // registered by the unit as the block is reached: f32, f64, then the same
    // for a block whose goal is speed.
    static pointer _tt0;
    static pointer _tt1;
    static pointer _tt2;
    static pointer _tt3;

    static void tensorTile(u32 which, pointer f)
        {
        if (which == (u32)0)
            _tt0 = f;
        else if (which == (u32)1)
            _tt1 = f;
        else if (which == (u32)2)
            _tt2 = f;
        else
            _tt3 = f;
        }

    // The tile function for a block named tensor_matmul_<f32|f64>[_speed],
    // or null for any other block.
    static pointer tensorTileOf(u8* nm)
        {
        u8* want = "tensor_matmul_f";
        for (u32 i = (u32)0; i < (u32)15; i = i + (u32)1)
            if (nm[i] != want[i])
                return (pointer)0;
        u32 which = (u32)0;
        if (nm[15] == (u8)'6' && nm[16] == (u8)'4')
            which = (u32)1;
        else if (nm[15] != (u8)'3' || nm[16] != (u8)'2')
            return (pointer)0;
        if (nm[17] == (u8)'_')
            which = which + (u32)2;
        else if (nm[17] != (u8)0)
            return (pointer)0;
        return which == (u32)0 ? _tt0 : which == (u32)1 ? _tt1 : which == (u32)2 ? _tt2 : _tt3;
        }

    // Par.runCpu's look at a block: true when it was a tensor's matrix
    // product and has run here, over the work items [lo, hi) (row-major
    // elements of C). The block's arrays and strides come from its ` mm=`
    // word (ParGemmGpu.descOf); a stride or index past 31 bits, or
    // XC_PAR_MATMUL=0, leaves the block to run as it is.
    static bool tensorRun(ParChunk* proto, i64 lo, i64 hi)
        {
#if PAR_CPU_ONLY
        // The description rides on the GPU forms, which this program has none
        // of (#1995): the block runs as written.
        return false;
#else
        if (_tt0 == (pointer)0 && _tt1 == (pointer)0 && _tt2 == (pointer)0 && _tt3 == (pointer)0)
            return false;
        pointer f = ParGemm.tensorTileOf(proto.parName());
        if (f == (pointer)0)
            return false;
        ParMMDesc* d = ParGemmGpu.descOf(proto.gpuSource());
        // The tile functions read B at A's type and sum in k order: another B,
        // or the lanes order, runs as the block.
        if (d == (ParMMDesc*)0 || !d.plainB() || !d.plainOrder())
            return false;
        u8* obj = proto.objBytes();
        i64 v[12];
        for (u32 i = (u32)0; i < (u32)12; i = i + (u32)1)
            {
            v[i] = i == (u32)1 && d._kind[i] == (u32)2 ? (i64)0 : d.value(obj, i);
            if (v[i] < (i64)0)
                return false;
            }
        if (v[0] <= (i64)0 || lo < (i64)0 || hi <= lo)
            return false;
        pointer a = *(pointer*)(obj + d._fa);
        pointer b = *(pointer*)(obj + d._fb);
        pointer c = *(pointer*)(obj + d._fc);
        ParGemm.fetch(a, b, c);
#if ARCH_arm64
        // arm64's tile functions for accuracy are the exact loops.
        bool vec = f == _tt0 || f == _tt1;
#else
        bool vec = false;
#endif
        return ParGemm.tensorProduct(f, d._esz, a, b, c, &v[0], lo, hi,
                                     (ParDevice.oneThread(proto, hi - lo) ? (u32)1 : (u32)0) | (vec ? (u32)2 : (u32)0));
#endif
        }

    // Elements of `esz` bytes: dst[i * cols + j] = src[o + i * y + j * x]
    // for rows i < rows and columns j < cols: an operand laid out otherwise
    // than the tile functions take it (a transposed view) copied into rows.
    // Rows that lie in order are copied whole; any other layout goes 32 x 32
    // elements at a time, so a transposed view's reads and the copy's writes
    // both stay in the cache (element by element down a column of a
    // 1024-wide matrix read a page an element). A copy of 262144 elements and
    // more is cut into runs of rows over the CPU's threads, unless `alone`:
    // the product runs on this thread.
    static void gather(pointer dst, pointer src, u64 esz, i64 o, i64 y, i64 x, i64 rows, i64 cols, bool alone)
        {
        if (alone || rows * cols < (i64)262144 || rows < (i64)64)
            {
            ParGemm.gatherRows(dst, src, esz, o, y, x, cols, (i64)0, rows);
            return;
            }
        ParGather* g = new ParGather();
        g._dst = dst;
        g._src = src;
        g._esz = esz;
        g._o = o;
        g._y = y;
        g._x = x;
        g._cols = cols;
        Par.runCpu((ParChunk*)g, (i64)0, rows);
        }

    // gather's rows [r0, r1).
    static void gatherRows(pointer dst, pointer src, u64 esz, i64 o, i64 y, i64 x, i64 cols, i64 r0, i64 r1)
        {
        if (x == (i64)1)
            {
            for (i64 i = r0; i < r1; i = i + (i64)1)
                memcpy((pointer)((u8*)dst + (u64)(i * cols) * esz), (pointer)((u8*)src + (u64)(o + i * y) * esz), (u64)cols * esz);
            return;
            }
        for (i64 jb = (i64)0; jb < cols; jb = jb + (i64)32)
            {
            i64 je = jb + (i64)32 < cols ? jb + (i64)32 : cols;
            for (i64 ib = r0; ib < r1; ib = ib + (i64)32)
                {
                i64 ie = ib + (i64)32 < r1 ? ib + (i64)32 : r1;
                if (esz == (u64)8)
                    for (i64 j = jb; j < je; j = j + (i64)1)
                        {
                        u64* s = (u64*)src + (o + j * x);
                        u64* d = (u64*)dst + j;
                        for (i64 i = ib; i < ie; i = i + (i64)1)
                            d[i * cols] = s[i * y];
                        }
                else
                    for (i64 j = jb; j < je; j = j + (i64)1)
                        {
                        u32* s = (u32*)src + (o + j * x);
                        u32* d = (u32*)dst + j;
                        for (i64 i = ib; i < ie; i = i + (i64)1)
                            d[i * cols] = s[i * y];
                        }
                }
            }
        }

    // C = A * B over the work items [lo, hi) of a grid v[0] wide: the
    // twelve scalars of the block's word in v (W, H, K, then each array's
    // offset and strides: A's oA, yA, kA; B's oB, kB, xB; C's oC, yC, xC).
    // The tile function takes A and B with their k and column strides 1, and
    // C with its column stride 1: an array laid out otherwise is copied
    // first (C after). A range that starts or ends inside a row runs that
    // row's columns as tiles of one row. `how`: bit 0, on this thread;
    // bit 1, f runs on the vector units (driveOn).
    static bool tensorProduct(pointer f, u32 esz, pointer a, pointer b, pointer c, i64* v, i64 lo, i64 hi, u32 how)
        {
        bool alone = (how & (u32)1) != (u32)0;
        bool vec = (how & (u32)2) != (u32)0;
        u64 e = (u64)esz;
        i64 w = v[0];
        i64 kk = v[2];
        // The whole of a skinny product (m or n up to 8): the skinny path,
        // which reads B (or A) through its own view, with no copy (#914).
        if (lo == (i64)0 && w > (i64)0 && hi % w == (i64)0 && kk > (i64)0)
            {
            i64 hm = hi / w;
            if (hm <= (i64)8
                && ParGemm.skinny(esz, a, v[3], v[4], v[5], b, v[6], v[8], v[7], c, v[9], v[10], v[11], hm, w, kk, alone))
                return true;
            if (w <= (i64)8 && hm > (i64)8
                && ParGemm.skinny(esz, b, v[6], v[8], v[7], a, v[3], v[4], v[5], c, v[9], v[11], v[10], w, hm, kk, alone))
                return true;
            }
        i64 r0 = lo / w;
        i64 c0 = lo % w;
        i64 r1 = hi / w;
        i64 c1 = hi % w;
        // The rows the range touches, the last one partly when c1 > 0.
        i64 rows = (c1 > (i64)0 ? r1 + (i64)1 : r1) - r0;
        pointer pa = (pointer)((u8*)a + (u64)(v[3] + r0 * v[4]) * e);
        i64 lda = v[4];
        pointer ta = (pointer)0;
        if (v[5] != (i64)1 && kk > (i64)0)
            {
            ta = ParGemm._alloc((u64)(rows * kk) * e);
            if (ta == (pointer)0)
                return false;
            ParGemm.gather(ta, a, e, v[3] + r0 * v[4], v[4], v[5], rows, kk, alone);
            pa = ta;
            lda = kk;
            }
        pointer pb = (pointer)((u8*)b + (u64)v[6] * e);
        i64 ldb = v[7];
        pointer tb = (pointer)0;
        if (v[8] != (i64)1 && kk > (i64)0)
            {
            tb = ParGemm._alloc((u64)(kk * w) * e);
            if (tb == (pointer)0)
                {
                if (ta != (pointer)0)
                    ParGemm._release(ta);
                return false;
                }
            ParGemm.gather(tb, b, e, v[6], v[7], v[8], kk, w, alone);
            pb = tb;
            ldb = w;
            }
        pointer pc = (pointer)((u8*)c + (u64)(v[9] + r0 * v[10]) * e);
        i64 ldc = v[10];
        pointer tc = (pointer)0;
        if (v[11] != (i64)1)
            {
            tc = ParGemm._alloc((u64)(rows * w) * e);
            if (tc == (pointer)0)
                {
                if (ta != (pointer)0)
                    ParGemm._release(ta);
                if (tb != (pointer)0)
                    ParGemm._release(tb);
                return false;
                }
            pc = tc;
            ldc = w;
            }
        u32 k32 = (u32)kk;
        u32 la = (u32)lda;
        u32 lb = (u32)ldb;
        u32 lc = (u32)ldc;
        // The first row from c0, to the range's end when it ends there too.
        i64 full0 = r0;
        if (c0 > (i64)0)
            {
            i64 end = r1 == r0 ? c1 : w;
            ParGemm.call(f, pa, (pointer)((u8*)pb + (u64)c0 * e), (pointer)((u8*)pc + (u64)c0 * e),
                         (u64)1 | ((u64)(end - c0) << (u64)32), k32, la, lb, lc);
            full0 = r0 + (i64)1;
            }
        // The whole rows between.
        if (r1 > full0)
            {
            u64 off = (u64)(full0 - r0);
            pointer ra = (pointer)((u8*)pa + off * (u64)lda * e);
            pointer rc = (pointer)((u8*)pc + off * (u64)ldc * e);
            u64 mn = (u64)(r1 - full0) | ((u64)w << (u64)32);
            if (alone)
                ParGemm.call(f, ra, pb, rc, mn, k32, la, lb, lc);
            else
                ParGemm.driveOn(f, ra, pb, rc, mn, k32, la, lb, lc, esz, vec ? (u32)3 : (u32)1);
            }
        // The last row's first c1 columns, when the range ends inside it.
        if (c1 > (i64)0 && r1 > r0)
            {
            u64 off = (u64)(r1 - r0);
            ParGemm.call(f, (pointer)((u8*)pa + off * (u64)lda * e), pb, (pointer)((u8*)pc + off * (u64)ldc * e),
                         (u64)1 | ((u64)c1 << (u64)32), k32, la, lb, lc);
            }
        // C's elements in the range, from the copy.
        if (tc != (pointer)0)
            {
            for (i64 t = lo; t < hi; t = t + (i64)1)
                {
                i64 i = t / w;
                i64 j = t % w;
                u64 to = (u64)(v[9] + i * v[10] + j * v[11]) * e;
                u64 at = (u64)((i - r0) * w + j) * e;
                if (esz == (u32)8)
                    *(u64*)((u8*)c + to) = *(u64*)((u8*)tc + at);
                else
                    *(u32*)((u8*)c + to) = *(u32*)((u8*)tc + at);
                }
            ParGemm._release(tc);
            }
        if (ta != (pointer)0)
            ParGemm._release(ta);
        if (tb != (pointer)0)
            ParGemm._release(tb);
        return true;
        }
#endif
    }

#if PAR_MATMUL
// ParGemm.gather's work items: rows of the copy.
class ParGather : ParChunk
    {
    pointer _dst;
    pointer _src;
    u64 _esz;
    i64 _o;
    i64 _y;
    i64 _x;
    i64 _cols;

    void run(void)
        {
        ParGemm.gatherRows(_dst, _src, _esz, _o, _y, _x, _cols, lo, hi);
        }

    ParChunk* copyChunk(void)
        {
        ParGather* g = new ParGather();
        g._dst = _dst;
        g._src = _src;
        g._esz = _esz;
        g._o = _o;
        g._y = _y;
        g._x = _x;
        g._cols = _cols;
        return (ParChunk*)g;
        }

    u8* parName(void)
        {
        return "matmul gather";
        }
    }
#endif

// ParGemm.skinny's work items: runs of outputs.
class ParSkinny : ParChunk
    {
    u32 _esz;
    u32 _wt;        // the weight's element: 0 as x's, 1 bf16, 2 f16
    bool _lanes;    // skinnyW's speed order: 64 lanes, then the lanes in order
    pointer _x;     // x's rows, contiguous: m x kk
    bool _xLent;    // _x is the caller's x, not a copy
    pointer _w;
    i64 _ow;
    i64 _jw;        // the weight's stride between outputs
    i64 _kw;        // and along k
    pointer _c;
    i64 _oc;
    i64 _yc;
    i64 _jc;
    i64 _m;
    i64 _n;
    i64 _kk;
    i64 _jb;        // outputs a block
    i64 _blocks;
    i64 _items;
    bool _kern;     // the back end's kernel runs the row-contiguous passes
    pointer _xk;    // x for the kernel at m > 2: k-major, k x mp (4 or 8)

    // Whether this product's row-contiguous passes run in the back end's
    // kernel (#927): an arm64 or x86-64 kernel for f32 elements (the weight
    // f32, bf16 or f16), c's outputs contiguous, the kernel's self-test
    // passed. x is copied k-major for it as kernelX says.
    bool useKernel(void)
        {
#if ARCH_arm64 || (ARCH_x86_64 && !OS_windows)
        if (_esz != (u32)4 || _jc != (i64)1 || _m > (i64)8)
            return false;
        if (_kw != (i64)1)
            {
            // column-contiguous: f32, the outputs contiguous
            if (_wt != (u32)0 || _jw != (i64)1 || !ParSkinny.kernelOkC())
                return false;
            }
        else if (!ParSkinny.kernelOk(_wt))
            return false;
        else
            {
#if ARCH_arm64
            // f32 weights at m 1: the loops already read the weight at the
            // memory's rate, a little faster than the kernel's transposes
            if (_wt == (u32)0 && _m == (i64)1)
                return false;
#else
            // f32 weights at m 1 and 2: on all cores the loops already read the
            // weight at the memory's rate, and the kernel's eight or sixteen row
            // streams a thread read it no faster (a little slower at m 2 on a
            // Ryzen 9 9955HX)
            if (_wt == (u32)0 && _m <= (i64)2)
                return false;
#endif
            }
        if (ParSkinny.kernelLanes(_m) > (i64)0)
            {
            _xk = ParSkinny.kernelX(_x, _m, _kk);
            if (_xk == (pointer)0)
                return false;
            }
        _kern = true;
        return true;
#else
        return false;
#endif
        }

    // The kernel's x at m rows: 0 for x as it is (row-major), else the lanes
    // of a k-major copy (k x lanes, the padding +0.0). arm64 takes it for m >
    // 2 (4 lanes to m 4, else 8), x86-64 for m > 1 (8).
    static i64 kernelLanes(i64 m)
        {
#if ARCH_arm64
        if (m <= (i64)2)
            return (i64)0;
        return m <= (i64)4 ? (i64)4 : (i64)8;
#else
        return m <= (i64)1 ? (i64)0 : (i64)8;
#endif
        }

    static pointer kernelX(pointer x, i64 m, i64 kk)
        {
        i64 mp = ParSkinny.kernelLanes(m);
        pointer xk = ParGemm._alloc((u64)(mp * (kk > (i64)0 ? kk : (i64)1)) * (u64)4);
        if (xk == (pointer)0)
            return xk;
        f32* xs = (f32*)x;
        f32* xd = (f32*)xk;
        for (i64 k = (i64)0; k < kk; k = k + (i64)1)
            for (i64 i = (i64)0; i < mp; i = i + (i64)1)
                xd[k * mp + i] = i < m ? xs[i * kk + k] : 0.0;
        return xk;
        }

    void release(void)
        {
        if (!_xLent)
            ParGemm._release(_x);
        _x = (pointer)0;
        if (_xk != (pointer)0)
            ParGemm._release(_xk);
        _xk = (pointer)0;
        }

    // The kernel's passes over outputs [j0, j1): the outputs done.
    i64 kernel(i64 j0, i64 j1)
        {
#if ARCH_arm64 || (ARCH_x86_64 && !OS_windows)
        u64 es = _wt == (u32)0 ? (u64)4 : (u64)2;
        _XtSkinnyArgs q;
        q.x = _xk != (pointer)0 ? _xk : _x;
        if (_kw != (i64)1)
            {
            // column-contiguous f32: the run's first column, the row stride
            q.w = (pointer)((u8*)_w + (u64)(_ow + j0) * (u64)4);
            q.c = (pointer)((u8*)_c + (u64)(_oc + j0) * (u64)4);
            q.m = _m;
            q.n = j1 - j0;
            q.kk = _kk;
            q.jw = _kw * (i64)4;
            q.yc = _yc * (i64)4;
#if ARCH_arm64
            return __xt_neon_skinnyc_f32(&q);
#else
            return __xt_x86_skinnyc_f32(&q);
#endif
            }
        q.w = (pointer)((u8*)_w + (u64)(_ow + j0 * _jw) * es);
        q.c = (pointer)((u8*)_c + (u64)(_oc + j0) * (u64)4);
        q.m = _m;
        q.n = j1 - j0;
        q.kk = _kk;
        q.jw = _jw * (i64)es;
        q.yc = _yc * (i64)4;
#if ARCH_arm64
        if (_wt == (u32)1)
            return __xt_neon_skinny_bf16(&q);
        if (_wt == (u32)2)
            return __xt_neon_skinny_f16(&q);
        return __xt_neon_skinny_f32(&q);
#else
        if (_wt == (u32)1)
            return __xt_x86_skinny_bf16(&q);
        if (_wt == (u32)2)
            return __xt_x86_skinny_f16(&q);
        return __xt_x86_skinny_f32(&q);
#endif
#else
        return (i64)0;
#endif
        }

    // Whether this product's lanes (skinnyW's speed order) run in the back
    // end's lanes kernel (#2188): arm64, a row-contiguous weight, c's outputs
    // contiguous, the kernel's self-test passed. x stays row-major.
    bool useLanesKernel(void)
        {
#if ARCH_arm64
        if (_esz != (u32)4 || _jc != (i64)1 || _kw != (i64)1 || !ParSkinny.kernelOkL(_wt))
            return false;
        _kern = true;
        return true;
#else
        return false;
#endif
        }

    // The lanes kernel over outputs [j0, j1): the outputs done.
    i64 lanesKernel(i64 j0, i64 j1)
        {
#if ARCH_arm64
        u64 es = _wt == (u32)0 ? (u64)4 : (u64)2;
        _XtSkinnyArgs q;
        q.x = _x;
        q.w = (pointer)((u8*)_w + (u64)(_ow + j0 * _jw) * es);
        q.c = (pointer)((u8*)_c + (u64)(_oc + j0) * (u64)4);
        q.m = _m;
        q.n = j1 - j0;
        q.kk = _kk;
        q.jw = _jw * (i64)es;
        q.yc = _yc * (i64)4;
        if (_wt == (u32)1)
            return __xt_neon_lanes_bf16(&q);
        if (_wt == (u32)2)
            return __xt_neon_lanes_f16(&q);
        return __xt_neon_lanes_f32(&q);
#else
        return (i64)0;
#endif
        }

    // The lanes kernel's self-test, once a weight type (0 untried, 1 passed,
    // 2 failed): every m from 1 to 8, outputs past the kernel's passes, k
    // with whole blocks of 64 and a rest, against the loops, bit for bit. A
    // failure keeps the loops for the process.
    static i32 _okl0;
    static i32 _okl1;
    static i32 _okl2;
    static bool kernelOkL(u32 wt)
        {
        i32 st = wt == (u32)0 ? _okl0 : (wt == (u32)1 ? _okl1 : _okl2);
        if (st == (i32)0)
            {
            st = ParSkinny.selfTestL(wt) ? (i32)1 : (i32)2;
            if (wt == (u32)0)
                _okl0 = st;
            else if (wt == (u32)1)
                _okl1 = st;
            else
                _okl2 = st;
            }
        return st == (i32)1;
        }

    static bool selfTestL(u32 wt)
        {
        i64 n = (i64)10;
        i64 kk = (i64)141;
        u64 es = wt == (u32)0 ? (u64)4 : (u64)2;
        pointer x = ParGemm._alloc((u64)(8 * kk) * (u64)4);
        pointer w = ParGemm._alloc((u64)(n * kk) * es);
        pointer c0 = ParGemm._alloc((u64)(8 * n) * (u64)4);
        pointer c1 = ParGemm._alloc((u64)(8 * n) * (u64)4);
        if (x == (pointer)0 || w == (pointer)0 || c0 == (pointer)0 || c1 == (pointer)0)
            return false;
        // Values of mixed sign and exponent, so a sum in another order or
        // fused rounds differently.
        u32 r = (u32)2463534242;
        for (i64 i = (i64)0; i < (i64)8 * kk; i = i + (i64)1)
            {
            r = r ^ (r << (u32)13); r = r ^ (r >> (u32)17); r = r ^ (r << (u32)5);
            ((u32*)x)[i] = (r & (u32)0x807fffff) | (((r >> (u32)8) % (u32)12 + (u32)121) << (u32)23);
            }
        for (i64 i = (i64)0; i < n * kk; i = i + (i64)1)
            {
            r = r ^ (r << (u32)13); r = r ^ (r >> (u32)17); r = r ^ (r << (u32)5);
            u32 f = (r & (u32)0x807fffff) | (((r >> (u32)8) % (u32)12 + (u32)121) << (u32)23);
            if (wt == (u32)0)
                ((u32*)w)[i] = f;
            else if (wt == (u32)1)
                ((u16*)w)[i] = (u16)(f >> (u32)16);
            else
                ((u16*)w)[i] = (u16)((r & (u32)0x83ff) | (((r >> (u32)10) % (u32)10 + (u32)10) << (u32)10));
            }
        bool ok = true;
        bool did = true;
        for (i64 m = (i64)1; m <= (i64)8 && ok; m = m + (i64)1)
            {
            for (u32 pass = (u32)0; pass < (u32)2; pass = pass + (u32)1)
                {
                ParSkinny* g = new ParSkinny();
                g._esz = (u32)4;
                g._wt = wt;
                g._lanes = true;
                g._w = w;
                g._jw = kk;
                g._kw = (i64)1;
                g._c = pass == (u32)0 ? c0 : c1;
                g._yc = n;
                g._jc = (i64)1;
                g._m = m;
                g._n = n;
                g._kk = kk;
                g._x = ParGemm._alloc((u64)(m * kk) * (u64)4);
                if (g._x == (pointer)0)
                    return false;
                memcpy(g._x, x, (u64)(m * kk) * (u64)4);
                g._jb = n;
                g._blocks = (i64)1;
                g._items = (i64)1;
                g.lo = (i64)0;
                g.hi = (i64)1;
                if (pass == (u32)1)
                    {
                    g._kern = true;
                    if (g.lanesKernel((i64)0, n) != (n / (i64)4) * (i64)4)
                        did = false;
                    }
                g.run();
                g.release();
                }
            for (i64 i = (i64)0; i < m * n; i = i + (i64)1)
                if (((u32*)c0)[i] != ((u32*)c1)[i])
                    ok = false;
            }
        ParGemm._release(x);
        ParGemm._release(w);
        ParGemm._release(c0);
        ParGemm._release(c1);
        return ok && did;
        }

    // The kernel's self-test, once a weight type (0 untried, 1 passed, 2
    // failed): every m from 1 to 8 with tails of outputs and of k, against
    // the loops, bit for bit. A failure keeps the loops for the process.
    static i32 _ok0;
    static i32 _ok1;
    static i32 _ok2;
    static bool kernelOk(u32 wt)
        {
        i32 st = wt == (u32)0 ? _ok0 : (wt == (u32)1 ? _ok1 : _ok2);
        if (st == (i32)0)
            {
            st = ParSkinny.selfTest(wt) ? (i32)1 : (i32)2;
            if (wt == (u32)0)
                _ok0 = st;
            else if (wt == (u32)1)
                _ok1 = st;
            else
                _ok2 = st;
            }
        return st == (i32)1;
        }

    // The column kernel's self-test, once (0 untried, 1 passed, 2 failed):
    // every m from 1 to 8 with a tail of outputs, against the column loops,
    // bit for bit, and the kernel must do some outputs (a CPU without its
    // vector unit has a kernel that does none: the tiles run then).
    static i32 _okc;
    static bool kernelOkC(void)
        {
        if (_okc == (i32)0)
            _okc = ParSkinny.selfTestC() ? (i32)1 : (i32)2;
        return _okc == (i32)1;
        }

    static bool selfTestC(void)
        {
        i64 n = (i64)80;
        i64 kk = (i64)13;
        pointer x = ParGemm._alloc((u64)(8 * kk) * (u64)4);
        pointer w = ParGemm._alloc((u64)(n * kk) * (u64)4);
        pointer c0 = ParGemm._alloc((u64)(8 * n) * (u64)4);
        pointer c1 = ParGemm._alloc((u64)(8 * n) * (u64)4);
        if (x == (pointer)0 || w == (pointer)0 || c0 == (pointer)0 || c1 == (pointer)0)
            return false;
        u32 r = (u32)2463534242;
        for (i64 i = (i64)0; i < (i64)8 * kk + n * kk; i = i + (i64)1)
            {
            r = r ^ (r << (u32)13); r = r ^ (r >> (u32)17); r = r ^ (r << (u32)5);
            u32 f = (r & (u32)0x807fffff) | (((r >> (u32)8) % (u32)12 + (u32)121) << (u32)23);
            if (i < (i64)8 * kk)
                ((u32*)x)[i] = f;
            else
                ((u32*)w)[i - (i64)8 * kk] = f;
            }
        bool ok = true;
        bool did = false;
        for (i64 m = (i64)1; m <= (i64)8 && ok; m = m + (i64)1)
            {
            for (u32 pass = (u32)0; pass < (u32)2; pass = pass + (u32)1)
                {
                ParSkinny* g = new ParSkinny();
                g._esz = (u32)4;
                g._wt = (u32)0;
                g._w = w;
                g._jw = (i64)1;
                g._kw = n;
                g._c = pass == (u32)0 ? c0 : c1;
                g._yc = n;
                g._jc = (i64)1;
                g._m = m;
                g._n = n;
                g._kk = kk;
                g._x = ParGemm._alloc((u64)(m * kk) * (u64)4);
                if (g._x == (pointer)0)
                    return false;
                memcpy(g._x, x, (u64)(m * kk) * (u64)4);
                g._jb = n;
                g._blocks = (i64)1;
                g._items = (i64)1;
                g.lo = (i64)0;
                g.hi = (i64)1;
                if (pass == (u32)1)
                    {
                    if (ParSkinny.kernelLanes(m) > (i64)0)
                        {
                        g._xk = ParSkinny.kernelX(x, m, kk);
                        if (g._xk == (pointer)0)
                            return false;
                        }
                    if (g.kernel((i64)0, n) > (i64)0)
                        did = true;
                    g._kern = true;
                    }
                g.run();
                g.release();
                }
            for (i64 i = (i64)0; i < m * n; i = i + (i64)1)
                if (((u32*)c0)[i] != ((u32*)c1)[i])
                    ok = false;
            }
        ParGemm._release(x);
        ParGemm._release(w);
        ParGemm._release(c0);
        ParGemm._release(c1);
        return ok && did;
        }

    static bool selfTest(u32 wt)
        {
        i64 n = (i64)21;
        i64 kk = (i64)13;
        u64 es = wt == (u32)0 ? (u64)4 : (u64)2;
        pointer x = ParGemm._alloc((u64)(8 * kk) * (u64)4);
        pointer w = ParGemm._alloc((u64)(n * kk) * es);
        pointer c0 = ParGemm._alloc((u64)(8 * n) * (u64)4);
        pointer c1 = ParGemm._alloc((u64)(8 * n) * (u64)4);
        if (x == (pointer)0 || w == (pointer)0 || c0 == (pointer)0 || c1 == (pointer)0)
            return false;
        // Values of mixed sign and exponent, so a sum in another order or
        // fused rounds differently.
        u32 r = (u32)2463534242;
        for (i64 i = (i64)0; i < (i64)8 * kk; i = i + (i64)1)
            {
            r = r ^ (r << (u32)13); r = r ^ (r >> (u32)17); r = r ^ (r << (u32)5);
            ((u32*)x)[i] = (r & (u32)0x807fffff) | (((r >> (u32)8) % (u32)12 + (u32)121) << (u32)23);
            }
        for (i64 i = (i64)0; i < n * kk; i = i + (i64)1)
            {
            r = r ^ (r << (u32)13); r = r ^ (r >> (u32)17); r = r ^ (r << (u32)5);
            u32 f = (r & (u32)0x807fffff) | (((r >> (u32)8) % (u32)12 + (u32)121) << (u32)23);
            if (wt == (u32)0)
                ((u32*)w)[i] = f;
            else if (wt == (u32)1)
                ((u16*)w)[i] = (u16)(f >> (u32)16);
            else
                ((u16*)w)[i] = (u16)((r & (u32)0x83ff) | (((r >> (u32)10) % (u32)10 + (u32)10) << (u32)10));
            }
        bool ok = true;
        for (i64 m = (i64)1; m <= (i64)8 && ok; m = m + (i64)1)
            {
            for (u32 pass = (u32)0; pass < (u32)2; pass = pass + (u32)1)
                {
                ParSkinny* g = new ParSkinny();
                g._esz = (u32)4;
                g._wt = wt;
                g._w = w;
                g._jw = kk;
                g._kw = (i64)1;
                g._c = pass == (u32)0 ? c0 : c1;
                g._yc = n;
                g._jc = (i64)1;
                g._m = m;
                g._n = n;
                g._kk = kk;
                g._x = ParGemm._alloc((u64)(m * kk) * (u64)4);
                if (g._x == (pointer)0)
                    return false;
                memcpy(g._x, x, (u64)(m * kk) * (u64)4);
                g._jb = n;
                g._blocks = (i64)1;
                g._items = (i64)1;
                g.lo = (i64)0;
                g.hi = (i64)1;
                if (pass == (u32)1)
                    {
                    // the kernel's x, as useKernel copies it
                    if (ParSkinny.kernelLanes(m) > (i64)0)
                        {
                        g._xk = ParSkinny.kernelX(x, m, kk);
                        if (g._xk == (pointer)0)
                            return false;
                        }
                    g._kern = true;
                    }
                g.run();
                g.release();
                }
            for (i64 i = (i64)0; i < m * n; i = i + (i64)1)
                if (((u32*)c0)[i] != ((u32*)c1)[i])
                    ok = false;
            }
        ParGemm._release(x);
        ParGemm._release(w);
        ParGemm._release(c0);
        ParGemm._release(c1);
        return ok;
        }

    // The outputs [j0, j1) of this product: the kernel's passes first, the
    // loops for the rest.
    void runRange(i64 j0, i64 j1)
        {
        if (_lanes)
            {
            i64 jl = _kern ? j0 + lanesKernel(j0, j1) : j0;
            if (jl >= j1)
                return;
            if (_wt == (u32)1)
                lanesBf(jl, j1);
            else if (_wt == (u32)2)
                lanesH(jl, j1);
            else
                lanes32(jl, j1);
            }
        else if (_kw == (i64)1)
            {
            i64 jk = _kern ? j0 + kernel(j0, j1) : j0;
            if (jk >= j1)
                return;
            if (_wt == (u32)1)
                rowsBf(jk, j1);
            else if (_wt == (u32)2)
                rowsH(jk, j1);
            else if (_esz == (u32)4)
                rows32(jk, j1);
            else
                rows64(jk, j1);
            }
        else if (_esz == (u32)4)
            {
            i64 jk = _kern ? j0 + kernel(j0, j1) : j0;
            if (jk < j1)
                cols32(jk, j1);
            }
        else
            cols64(j0, j1);
        }

    void run(void)
        {
        i64 b0 = lo * _blocks / _items;
        i64 b1 = hi * _blocks / _items;
        for (i64 b = b0; b < b1; b = b + (i64)1)
            {
            i64 j0 = b * _jb;
            i64 j1 = j0 + _jb < _n ? j0 + _jb : _n;
            runRange(j0, j1);
            }
        }

    // A copy for another thread of a run, sharing this one's read-only x
    // and kernel x (ParSwiGLU runs both a gate and an up product from them).
    ParSkinny* copySkinny(void)
        {
        ParSkinny* g = new ParSkinny();
        g._esz = _esz; g._wt = _wt; g._lanes = _lanes;
        g._x = _x; g._xLent = true; g._xk = _xk;
        g._w = _w; g._ow = _ow; g._jw = _jw; g._kw = _kw;
        g._c = _c; g._oc = _oc; g._yc = _yc; g._jc = _jc;
        g._m = _m; g._n = _n; g._kk = _kk;
        g._jb = _jb; g._blocks = _blocks; g._items = _items; g._kern = _kern;
        return g;
        }

    // Row-contiguous weight, outputs [j0, j1): each its own chain over k,
    // eight at a time sharing x's element.
    void rows32(i64 j0, i64 j1)
        {
        f32* x = (f32*)_x;
        f32* w = (f32*)_w;
        f32* c = (f32*)_c;
        // The sums of the block's outputs for each row, carried from one run
        // of k to the next (the chain's order is k's): a run's eight rows of
        // the weight stay in the cache while every row of x reads them.
        f32 acc[64];
        i64 kc = (i64)1024;
        i64 j = j0;
        while (j + (i64)8 <= j1)
            {
            f32* w0 = w + _ow + j * _jw;
            f32* p0 = w0 + (i64)0 * _jw;
            f32* p1 = w0 + (i64)1 * _jw;
            f32* p2 = w0 + (i64)2 * _jw;
            f32* p3 = w0 + (i64)3 * _jw;
            f32* p4 = w0 + (i64)4 * _jw;
            f32* p5 = w0 + (i64)5 * _jw;
            f32* p6 = w0 + (i64)6 * _jw;
            f32* p7 = w0 + (i64)7 * _jw;
            for (i64 t = (i64)0; t < _m * (i64)8; t = t + (i64)1)
                acc[t] = 0.0;
            for (i64 k0 = (i64)0; k0 < _kk; k0 = k0 + kc)
                {
                i64 k1 = k0 + kc < _kk ? k0 + kc : _kk;
                for (i64 i = (i64)0; i < _m; i = i + (i64)1)
                    {
                    f32* xr = x + i * _kk;
                    f32* a = &acc[i * (i64)8];
                    f32 s0 = a[0]; f32 s1 = a[1]; f32 s2 = a[2]; f32 s3 = a[3];
                    f32 s4 = a[4]; f32 s5 = a[5]; f32 s6 = a[6]; f32 s7 = a[7];
                    for (i64 k = k0; k < k1; k = k + (i64)1) : serial
                        {
                        f32 xv = xr[k];
                        s0 = s0 + xv * p0[k];
                        s1 = s1 + xv * p1[k];
                        s2 = s2 + xv * p2[k];
                        s3 = s3 + xv * p3[k];
                        s4 = s4 + xv * p4[k];
                        s5 = s5 + xv * p5[k];
                        s6 = s6 + xv * p6[k];
                        s7 = s7 + xv * p7[k];
                        }
                    a[0] = s0; a[1] = s1; a[2] = s2; a[3] = s3;
                    a[4] = s4; a[5] = s5; a[6] = s6; a[7] = s7;
                    }
                }
            for (i64 i = (i64)0; i < _m; i = i + (i64)1)
                for (i64 t = (i64)0; t < (i64)8; t = t + (i64)1)
                    c[_oc + i * _yc + (j + t) * _jc] = acc[i * (i64)8 + t];
            j = j + (i64)8;
            }
        while (j < j1)
            {
            f32* wr = w + _ow + j * _jw;
            for (i64 i = (i64)0; i < _m; i = i + (i64)1)
                {
                f32* xr = x + i * _kk;
                f32 s = 0.0;
                for (i64 k = (i64)0; k < _kk; k = k + (i64)1) : serial
                    s = s + xr[k] * wr[k];
                c[_oc + i * _yc + j * _jc] = s;
                }
            j = j + (i64)1;
            }
        }

    void rowsBf(i64 j0, i64 j1)
        {
        f32* x = (f32*)_x;
        bf16* w = (bf16*)_w;
        f32* c = (f32*)_c;
        // The sums of the block's outputs for each row, carried from one run
        // of k to the next (the chain's order is k's): a run's eight rows of
        // the weight stay in the cache while every row of x reads them.
        f32 acc[64];
        i64 kc = (i64)1024;
        i64 j = j0;
        while (j + (i64)8 <= j1)
            {
            bf16* w0 = w + _ow + j * _jw;
            bf16* p0 = w0 + (i64)0 * _jw;
            bf16* p1 = w0 + (i64)1 * _jw;
            bf16* p2 = w0 + (i64)2 * _jw;
            bf16* p3 = w0 + (i64)3 * _jw;
            bf16* p4 = w0 + (i64)4 * _jw;
            bf16* p5 = w0 + (i64)5 * _jw;
            bf16* p6 = w0 + (i64)6 * _jw;
            bf16* p7 = w0 + (i64)7 * _jw;
            for (i64 t = (i64)0; t < _m * (i64)8; t = t + (i64)1)
                acc[t] = 0.0;
            for (i64 k0 = (i64)0; k0 < _kk; k0 = k0 + kc)
                {
                i64 k1 = k0 + kc < _kk ? k0 + kc : _kk;
                for (i64 i = (i64)0; i < _m; i = i + (i64)1)
                    {
                    f32* xr = x + i * _kk;
                    f32* a = &acc[i * (i64)8];
                    f32 s0 = a[0]; f32 s1 = a[1]; f32 s2 = a[2]; f32 s3 = a[3];
                    f32 s4 = a[4]; f32 s5 = a[5]; f32 s6 = a[6]; f32 s7 = a[7];
                    for (i64 k = k0; k < k1; k = k + (i64)1) : serial
                        {
                        f32 xv = xr[k];
                        s0 = s0 + xv * (f32)p0[k];
                        s1 = s1 + xv * (f32)p1[k];
                        s2 = s2 + xv * (f32)p2[k];
                        s3 = s3 + xv * (f32)p3[k];
                        s4 = s4 + xv * (f32)p4[k];
                        s5 = s5 + xv * (f32)p5[k];
                        s6 = s6 + xv * (f32)p6[k];
                        s7 = s7 + xv * (f32)p7[k];
                        }
                    a[0] = s0; a[1] = s1; a[2] = s2; a[3] = s3;
                    a[4] = s4; a[5] = s5; a[6] = s6; a[7] = s7;
                    }
                }
            for (i64 i = (i64)0; i < _m; i = i + (i64)1)
                for (i64 t = (i64)0; t < (i64)8; t = t + (i64)1)
                    c[_oc + i * _yc + (j + t) * _jc] = acc[i * (i64)8 + t];
            j = j + (i64)8;
            }
        while (j < j1)
            {
            bf16* wr = w + _ow + j * _jw;
            for (i64 i = (i64)0; i < _m; i = i + (i64)1)
                {
                f32* xr = x + i * _kk;
                f32 s = 0.0;
                for (i64 k = (i64)0; k < _kk; k = k + (i64)1) : serial
                    s = s + xr[k] * (f32)wr[k];
                c[_oc + i * _yc + j * _jc] = s;
                }
            j = j + (i64)1;
            }
        }

    void rowsH(i64 j0, i64 j1)
        {
        f32* x = (f32*)_x;
        f16* w = (f16*)_w;
        f32* c = (f32*)_c;
        // The sums of the block's outputs for each row, carried from one run
        // of k to the next (the chain's order is k's): a run's eight rows of
        // the weight stay in the cache while every row of x reads them.
        f32 acc[64];
        i64 kc = (i64)1024;
        i64 j = j0;
        while (j + (i64)8 <= j1)
            {
            f16* w0 = w + _ow + j * _jw;
            f16* p0 = w0 + (i64)0 * _jw;
            f16* p1 = w0 + (i64)1 * _jw;
            f16* p2 = w0 + (i64)2 * _jw;
            f16* p3 = w0 + (i64)3 * _jw;
            f16* p4 = w0 + (i64)4 * _jw;
            f16* p5 = w0 + (i64)5 * _jw;
            f16* p6 = w0 + (i64)6 * _jw;
            f16* p7 = w0 + (i64)7 * _jw;
            for (i64 t = (i64)0; t < _m * (i64)8; t = t + (i64)1)
                acc[t] = 0.0;
            for (i64 k0 = (i64)0; k0 < _kk; k0 = k0 + kc)
                {
                i64 k1 = k0 + kc < _kk ? k0 + kc : _kk;
                for (i64 i = (i64)0; i < _m; i = i + (i64)1)
                    {
                    f32* xr = x + i * _kk;
                    f32* a = &acc[i * (i64)8];
                    f32 s0 = a[0]; f32 s1 = a[1]; f32 s2 = a[2]; f32 s3 = a[3];
                    f32 s4 = a[4]; f32 s5 = a[5]; f32 s6 = a[6]; f32 s7 = a[7];
                    for (i64 k = k0; k < k1; k = k + (i64)1) : serial
                        {
                        f32 xv = xr[k];
                        s0 = s0 + xv * (f32)p0[k];
                        s1 = s1 + xv * (f32)p1[k];
                        s2 = s2 + xv * (f32)p2[k];
                        s3 = s3 + xv * (f32)p3[k];
                        s4 = s4 + xv * (f32)p4[k];
                        s5 = s5 + xv * (f32)p5[k];
                        s6 = s6 + xv * (f32)p6[k];
                        s7 = s7 + xv * (f32)p7[k];
                        }
                    a[0] = s0; a[1] = s1; a[2] = s2; a[3] = s3;
                    a[4] = s4; a[5] = s5; a[6] = s6; a[7] = s7;
                    }
                }
            for (i64 i = (i64)0; i < _m; i = i + (i64)1)
                for (i64 t = (i64)0; t < (i64)8; t = t + (i64)1)
                    c[_oc + i * _yc + (j + t) * _jc] = acc[i * (i64)8 + t];
            j = j + (i64)8;
            }
        while (j < j1)
            {
            f16* wr = w + _ow + j * _jw;
            for (i64 i = (i64)0; i < _m; i = i + (i64)1)
                {
                f32* xr = x + i * _kk;
                f32 s = 0.0;
                for (i64 k = (i64)0; k < _kk; k = k + (i64)1) : serial
                    s = s + xr[k] * (f32)wr[k];
                c[_oc + i * _yc + j * _jc] = s;
                }
            j = j + (i64)1;
            }
        }

    // skinnyW's speed order (its comment): per output and row, 64 lanes
    // along k, then the lanes in order.
    void lanes32(i64 j0, i64 j1)
        {
        f32* x_ = (f32*)_x;
        f32* w_ = (f32*)_w;
        f32* o_ = (f32*)_c;
        u64 rows_ = (u64)_m;
        u64 k_ = (u64)_kk;
        u64 wr_ = (u64)_jw;
        u64 kb = k_ - k_ % 64;
        f32* acc = new f32[64];
        for (i64 it = j0; it < j1; it++)
            {
            f32* wrow = w_ + (u64)_ow + (u64)it * wr_;
            for (u64 r = 0; r < rows_; r++)
                {
                f32* xrow = x_ + r * k_;
                for (u64 l = 0; l < 64; l++)
                    acc[l] = 0.0;
                for (u64 j = 0; j < kb; j = j + 64)
                    {
                    f32* xs = xrow + j;
                    f32* ws = wrow + j;
                    for (u64 l = 0; l < 64; l++)
                        acc[l] = acc[l] + xs[l] * ws[l];
                    }
                for (u64 j = kb; j < k_; j++)
                    acc[j - kb] = acc[j - kb] + xrow[j] * wrow[j];
                f32 s = 0.0;
                for (u64 l = 0; l < 64; l++)
                    s = s + acc[l];
                o_[_oc + (i64)r * _yc + it * _jc] = s;
                }
            }
        delete acc;
        }

    // skinnyW's speed order (its comment): per output and row, 64 lanes
    // along k, then the lanes in order.
    void lanesBf(i64 j0, i64 j1)
        {
        f32* x_ = (f32*)_x;
        bf16* w_ = (bf16*)_w;
        f32* o_ = (f32*)_c;
        u64 rows_ = (u64)_m;
        u64 k_ = (u64)_kk;
        u64 wr_ = (u64)_jw;
        u64 kb = k_ - k_ % 64;
        f32* acc = new f32[64];
        for (i64 it = j0; it < j1; it++)
            {
            bf16* wrow = w_ + (u64)_ow + (u64)it * wr_;
            for (u64 r = 0; r < rows_; r++)
                {
                f32* xrow = x_ + r * k_;
                for (u64 l = 0; l < 64; l++)
                    acc[l] = 0.0;
                for (u64 j = 0; j < kb; j = j + 64)
                    {
                    f32* xs = xrow + j;
                    bf16* ws = wrow + j;
                    for (u64 l = 0; l < 64; l++)
                        acc[l] = acc[l] + xs[l] * (f32)ws[l];
                    }
                for (u64 j = kb; j < k_; j++)
                    acc[j - kb] = acc[j - kb] + xrow[j] * (f32)wrow[j];
                f32 s = 0.0;
                for (u64 l = 0; l < 64; l++)
                    s = s + acc[l];
                o_[_oc + (i64)r * _yc + it * _jc] = s;
                }
            }
        delete acc;
        }

    // skinnyW's speed order (its comment): per output and row, 64 lanes
    // along k, then the lanes in order.
    void lanesH(i64 j0, i64 j1)
        {
        f32* x_ = (f32*)_x;
        f16* w_ = (f16*)_w;
        f32* o_ = (f32*)_c;
        u64 rows_ = (u64)_m;
        u64 k_ = (u64)_kk;
        u64 wr_ = (u64)_jw;
        u64 kb = k_ - k_ % 64;
        f32* acc = new f32[64];
        for (i64 it = j0; it < j1; it++)
            {
            f16* wrow = w_ + (u64)_ow + (u64)it * wr_;
            for (u64 r = 0; r < rows_; r++)
                {
                f32* xrow = x_ + r * k_;
                for (u64 l = 0; l < 64; l++)
                    acc[l] = 0.0;
                for (u64 j = 0; j < kb; j = j + 64)
                    {
                    f32* xs = xrow + j;
                    f16* ws = wrow + j;
                    for (u64 l = 0; l < 64; l++)
                        acc[l] = acc[l] + xs[l] * (f32)ws[l];
                    }
                for (u64 j = kb; j < k_; j++)
                    acc[j - kb] = acc[j - kb] + xrow[j] * (f32)wrow[j];
                f32 s = 0.0;
                for (u64 l = 0; l < 64; l++)
                    s = s + acc[l];
                o_[_oc + (i64)r * _yc + it * _jc] = s;
                }
            }
        delete acc;
        }

    void rows64(i64 j0, i64 j1)
        {
        f64* x = (f64*)_x;
        f64* w = (f64*)_w;
        f64* c = (f64*)_c;
        for (i64 i = (i64)0; i < _m; i = i + (i64)1)
            {
            f64* xr = x + i * _kk;
            for (i64 j = j0; j < j1; j = j + (i64)1)
                {
                f64* wr = w + _ow + j * _jw;
                f64 s = 0.0d;
                for (i64 k = (i64)0; k < _kk; k = k + (i64)1) : serial
                    s = s + xr[k] * wr[k];
                c[_oc + i * _yc + j * _jc] = s;
                }
            }
        }

    // Column-contiguous weight, outputs [j0, j1): along the outputs, each
    // lane its own chain, the sums kept in a block of 256.
    void cols32(i64 j0, i64 j1)
        {
        f32* x = (f32*)_x;
        f32* w = (f32*)_w;
        f32* c = (f32*)_c;
        // Each row of the weight read once, for every row of x: the sums of
        // the block's outputs, row by row, along the outputs.
        f32 acc[2048];
        i64 nj = j1 - j0;
        for (i64 t = (i64)0; t < _m * nj; t = t + (i64)1)
            acc[t] = 0.0;
        for (i64 k = (i64)0; k < _kk; k = k + (i64)1) : serial
            {
            f32* wr = w + _ow + k * _kw + j0;
            for (i64 i = (i64)0; i < _m; i = i + (i64)1) : serial
                {
                f32 xv = x[i * _kk + k];
                f32* a = &acc[i * nj];
                for (i64 t = (i64)0; t < nj; t = t + (i64)1)
                    a[t] = a[t] + xv * wr[t];
                }
            }
        for (i64 i = (i64)0; i < _m; i = i + (i64)1)
            for (i64 t = (i64)0; t < nj; t = t + (i64)1)
                c[_oc + i * _yc + (j0 + t) * _jc] = acc[i * nj + t];
        }

    void cols64(i64 j0, i64 j1)
        {
        f64* x = (f64*)_x;
        f64* w = (f64*)_w;
        f64* c = (f64*)_c;
        // Each row of the weight read once, for every row of x: the sums of
        // the block's outputs, row by row, along the outputs.
        f64 acc[2048];
        i64 nj = j1 - j0;
        for (i64 t = (i64)0; t < _m * nj; t = t + (i64)1)
            acc[t] = 0.0d;
        for (i64 k = (i64)0; k < _kk; k = k + (i64)1) : serial
            {
            f64* wr = w + _ow + k * _kw + j0;
            for (i64 i = (i64)0; i < _m; i = i + (i64)1) : serial
                {
                f64 xv = x[i * _kk + k];
                f64* a = &acc[i * nj];
                for (i64 t = (i64)0; t < nj; t = t + (i64)1)
                    a[t] = a[t] + xv * wr[t];
                }
            }
        for (i64 i = (i64)0; i < _m; i = i + (i64)1)
            for (i64 t = (i64)0; t < nj; t = t + (i64)1)
                c[_oc + i * _yc + (j0 + t) * _jc] = acc[i * nj + t];
        }

    ParChunk* copyChunk(void)
        {
        ParSkinny* g = new ParSkinny();
        g._esz = _esz; g._wt = _wt; g._lanes = _lanes; g._x = _x; g._w = _w; g._ow = _ow; g._jw = _jw; g._kw = _kw;
        g._c = _c; g._oc = _oc; g._yc = _yc; g._jc = _jc; g._m = _m; g._n = _n; g._kk = _kk;
        g._jb = _jb; g._blocks = _blocks; g._items = _items; g._kern = _kern; g._xk = _xk; g._xLent = _xLent;
        return (ParChunk*)g;
        }

    void merge(ParChunk* other)
        {
        }

    u8* parName(void)
        {
        return "matmul";
        }
    }

// ParGemm.swigluW's work items: blocks of outputs, the gate and up products
// and the activation in one dispatch (#2213). Each block writes the gate
// product's outputs [j0, j1) into the caller's out and the up product's
// into a scratch block of the same shape with ParSkinny's own kernels and
// loops (so the same orders and the same bits as two separate products,
// which per output depend on nothing but its weight row and x), then
// replaces each element by swiglu(gate, up): gate / (1.0f + exp(-gate)) *
// up, one rounding a step, as Inference.swiglu computes it.
class ParSwiGLU : ParChunk
    {
    ParSkinny* _g;   // the gate product, writing the caller's out
    ParSkinny* _u;   // the up product, writing a scratch block; x and xk shared with _g
    pointer _c;      // out
    i64 _oc;
    i64 _yc;
    i64 _ib;         // outputs a block
    i64 _nb;         // blocks
    i64 _items;
    i64 _m;
    i64 _n;

    void run(void)
        {
        i64 b0 = lo * _nb / _items;
        i64 b1 = hi * _nb / _items;
        f32* out = (f32*)_c;
        // The up product of a block: at most 15 rows by 64 outputs (the 64
        // lanes' single pass) or 8 by 64 (the plain loops' 8-row passes).
        f32 tmp[1024];
        for (i64 b = b0; b < b1; b = b + (i64)1)
            {
            i64 j0 = b * _ib;
            i64 j1 = j0 + _ib < _n ? j0 + _ib : _n;
            i64 w = j1 - j0;
            if (w <= (i64)0)
                continue;
            _g.runRange(j0, j1);
            _u._c = (pointer)&tmp[0];
            _u._oc = (i64)0 - j0;
            _u._yc = w;
            _u._jc = (i64)1;
            _u.runRange(j0, j1);
            for (i64 i = (i64)0; i < _m; i = i + (i64)1)
                {
                f32* o = out + _oc + i * _yc + j0;
                f32* t = &tmp[i * w];
                for (i64 j = (i64)0; j < w; j = j + (i64)1)
                    {
                    f32 gv = o[j];
                    o[j] = (gv / ((f32)1.0 + Math.exp(-gv))) * t[j];
                    }
                }
            }
        }

    ParChunk* copyChunk(void)
        {
        ParSwiGLU* s = new ParSwiGLU();
        s._g = _g.copySkinny();
        s._u = _u.copySkinny();
        s._c = _c; s._oc = _oc; s._yc = _yc;
        s._ib = _ib; s._nb = _nb; s._items = _items;
        s._m = _m; s._n = _n;
        return (ParChunk*)s;
        }

    void merge(ParChunk* other)
        {
        }

    // Frees the one x and kernel x copy the proto's _g owns; the _u that
    // shared them owns nothing.
    void release(void)
        {
        _g.release();
        _u._x = (pointer)0;
        _u._xk = (pointer)0;
        _u._xLent = true;
        }

    u8* parName(void)
        {
        return "swiglu linear";
        }
    }

// ═════════════════════════════════════════════════════════════════════════════
// ParMatVecChunk — decode's skinny product as a block of its own (#927):
// out[i, j] = the sum over k of x[i, k] * w[j, k], x f32 [m, k], the weight
// [n, k] row-contiguous in f32, bf16 or f16, out f32 [m, n]; the work items
// are out's elements, row-major. It runs through Par.run, so the device
// chooser, its learning and residency decide CPU or GPU as for any block.
// On the CPU it is ParGemm.skinnyW. On a GPU its header's ` mm=` word (with
// ,bt= for a 16-bit weight) is ParGemmGpu's skinny kernel's description, so
// for at most PAR_SKINNY_ROWS rows the runtime runs that kernel (Metal,
// CUDA, WebGPU); each section's kernel after its header (MSL, PTX, WGSL) is
// the plain per-element fallback, which a GPU without the skinny kernel
// compiled in, or without one for this weight or order, runs. Vulkan's
// section (SPIR-V, after the text ones) is there where its runtime is. On
// wasm32 only Inference imports this file (Par does not: a page's `par`
// blocks need none of it), and the first product installs WebGPU's matrix
// kernels (ParWebGpuTiles, #1363).
// Each element is the
// k-ordered chain from +0.0 with its multiply and add each rounded, as
// skinnyW's accuracy order, or skinnyW's speed order (64 lanes, ,lanes on
// the header), which the runtimes run as ParGemmGpu's lanes kernel. Its own ivars after lo and hi, in
// binding order: the three arrays (0 x, 1 the weight, 2 out), then the
// scalars the header names.
// ═════════════════════════════════════════════════════════════════════════════

// The header and kernel, and the names, per weight type (and row class: one
// row, up to PAR_SKINNY_ROWS, more, which has no GPU form and so learns
// apart): one text each, so every product of a kind is one block to the
// chooser and its learning. Filled on first use without a lock: two threads
// that race build the same text, and either copy serves (the loser's is
// only not freed).
u8* gParMatVecSrc[6];
u8* gParMatVecName[18];

class ParMatVecChunk : ParChunk
    {
    pointer _x;
    pointer _w;
    pointer _c;
    i64 _n;
    i64 _m;
    i64 _k;
    i64 _yx;
    i64 _jw;
    i64 _yc;
    i64 _jc;
    i64 _xlen;
    i64 _wlen;
    i64 _clen;
    u32 _wt;
    u32 _how;
    i64 _end;

    // Outputs [lo, hi) on the CPU: whole rows in one pass of skinnyW (the
    // weight read once for every row), a row's part alone; each on this
    // thread (how bit 1), as Par.run's split over the threads is the one.
    void run(void)
        {
        if (hi <= lo || _n <= (i64)0)
            return;
        if (lo % _n == (i64)0 && hi % _n == (i64)0)
            {
            i64 r0 = lo / _n;
            ParGemm.skinnyW(_wt, _x, r0 * _yx, _yx, (i64)1, _w, (i64)0, _jw, (i64)1, _c, r0 * _yc, _yc, _jc,
                            hi / _n - r0, _n, _k, _how | (u32)2);
            return;
            }
        for (i64 r = lo / _n; r * _n < hi; r = r + (i64)1)
            {
            i64 j0 = lo > r * _n ? lo - r * _n : (i64)0;
            i64 j1 = hi < (r + (i64)1) * _n ? hi - r * _n : _n;
            ParGemm.skinnyW(_wt, _x, r * _yx, _yx, (i64)1, _w, j0 * _jw, _jw, (i64)1, _c, r * _yc + j0 * _jc, _yc, _jc,
                            (i64)1, j1 - j0, _k, _how | (u32)2);
            }
        }

    // The CPU's share in whole rows: skinnyW over them, its blocks of 64
    // outputs (aligned to its kernel) split over the threads through
    // Par.runCpu, which asks this first (how bit 2). A share that cuts a row
    // runs as Par.run's pieces. On x86-64 always, as measured at decode's
    // [1, 5120] . [17408, 5120] bf16: there the blocks take 4.49 ms against
    // Par.run's equal shares of single outputs 4.88 (i5-14500). On arm64
    // for more than one row, or under speed (the lanes kernel's blocks:
    // bf16 [1, 2048] . [1024, 2048] 0.075 ms against 0.099, M4 Max, #2188):
    // at one row under accuracy the equal shares win, 0.80 ms against 0.93
    // (M4 Max), but with several each share falls inside a row, and every
    // row read its part of the weight on its own (#1453).
    bool runCpuSelf(i64 lo, i64 hi)
        {
#if ARCH_x86_64 || ARCH_arm64
#if ARCH_arm64
        if (_m <= (i64)1 && (_how & (u32)1) == (u32)0)
            return false;
#endif
        if (_n <= (i64)0 || lo % _n != (i64)0 || hi % _n != (i64)0 || hi <= lo)
            return false;
        i64 r0 = lo / _n;
        ParGemm.skinnyW(_wt, _x, r0 * _yx, _yx, (i64)1, _w, (i64)0, _jw, (i64)1, _c, r0 * _yc, _yc, _jc,
                        hi / _n - r0, _n, _k, _how | (u32)4);
        return true;
#else
        return false;
#endif
        }

    ParChunk* copyChunk(void)
        {
        ParMatVecChunk* c = new ParMatVecChunk();
        c._x = _x; c._w = _w; c._c = _c;
        c._n = _n; c._m = _m; c._k = _k;
        c._yx = _yx; c._jw = _jw; c._yc = _yc; c._jc = _jc;
        c._xlen = _xlen; c._wlen = _wlen; c._clen = _clen;
        c._wt = _wt; c._how = _how;
        return (ParChunk*)c;
        }

    void merge(ParChunk* other)
        {
        }

    i64 gpuLength(i32 k)
        {
        return k == (i32)0 ? _xlen : k == (i32)1 ? _wlen : k == (i32)2 ? _clen : (i64)0 - (i64)1;
        }

    bool gpuReadsOnly(i32 k)
        {
        return k == (i32)0 || k == (i32)1;
        }

    u8* parName(void)
        {
        u32 rc = _m == (i64)1 ? (u32)0 : _m <= (i64)PAR_SKINNY_ROWS ? (u32)1 : (u32)2;
        u32 ln = (_how & (u32)1) != (u32)0 ? (u32)1 : (u32)0;
        u32 at = (ln * (u32)3 + _wt) * (u32)3 + rc;
        if (gParMatVecName[at] == (u8*)0)
            {
            u8* t = _wt == (u32)1 ? "bf16" : _wt == (u32)2 ? "f16" : "f32";
            u8* r = rc == (u32)0 ? "m1" : rc == (u32)1 ? "m8" : "rows";
            gParMatVecName[at] = String.withFormat("skinny matvec %s %s%s", r, t, ln == (u32)1 ? " lanes" : "").copyCString();
            }
        return gParMatVecName[at];
        }

    // The sections (MSL, then PTX) and their fallback kernels, in k order or
    // in skinnyW's speed order (`how` bit 0: the header's ,lanes); "" where
    // no GPU form fits: more rows than the skinny kernels take.
    u8* gpuSource(void)
        {
#if PAR_CPU_ONLY
        return "";                      // no GPU form in this program (#1995)
#else
        if (_m > (i64)PAR_SKINNY_ROWS || _wt > (u32)2)
            return "";
#if ARCH_wasm32 && !PAR_CPU_ONLY
        ParWebGpuTiles.install();
#endif
        bool lanes = (_how & (u32)1) != (u32)0;
        u32 slot = _wt + (lanes ? (u32)3 : (u32)0);
        if (gParMatVecSrc[slot] != (u8*)0)
            return gParMatVecSrc[slot];
        u64 base = (u64)(pointer)self;
        u64 ox = (u64)(pointer)&_x - base;
        u64 ow = (u64)(pointer)&_w - base;
        u64 oc = (u64)(pointer)&_c - base;
        u64 on = (u64)(pointer)&_n - base;
        u64 om = (u64)(pointer)&_m - base;
        u64 ok = (u64)(pointer)&_k - base;
        u64 oyx = (u64)(pointer)&_yx - base;
        u64 ojw = (u64)(pointer)&_jw - base;
        u64 oyc = (u64)(pointer)&_yc - base;
        u64 ojc = (u64)(pointer)&_jc - base;
        u64 size = (u64)(pointer)&_end - base + (u64)8;
        u64 olo = (u64)(pointer)&lo - base;
        u64 ohi = (u64)(pointer)&hi - base;
        String* bt = String.withCString(_wt == (u32)1 ? ",bt=bf16" : _wt == (u32)2 ? ",bt=f16" : "");
        if (lanes)
            bt.appendCString(",lanes");
        u32 wsz = _wt == (u32)0 ? (u32)4 : (u32)2;
        u8* wty = _wt == (u32)1 ? "ushort" : _wt == (u32)2 ? "half" : "float";
        u8* wid = _wt == (u32)1 ? "as_type<float>(uint(w[jw * x + k]) << 16)" : _wt == (u32)2 ? "float(w[jw * x + k])" : "w[jw * x + k]";
        // The header after its kind word, the same for every kind. Two
        // formats: a call takes at most 16 arguments (#1315).
        String* hd = String.withFormat(" size=%lu lo=%lu hi=%lu buf=%lu:0:4 buf=%lu:1:%u buf=%lu:2:4 ops=2 loop",
                                       size, olo, ohi, ox, ow, wsz, oc);
        hd.appendFormat(" mm=4,%lu,%lu,%lu,@%lu.8,@%lu.8,@%lu.8,0,@%lu.8,1,0,1,@%lu.8,0,@%lu.8,@%lu.8%s",
                        ox, ow, oc, on, om, ok, oyx, ojw, oyc, ojc, bt.cString());
        String* s = String.withCString("// xcpar msl");
        s.append(hd);
        s.appendCString("\n#include <metal_stdlib>\nusing namespace metal;\n");
        s.appendFormat("kernel void par_kernel(constant uchar* args [[buffer(0)]], constant long* span [[buffer(1)]],"
                       " device const float* xs [[buffer(2)]], device const %s* w [[buffer(3)]], device float* c [[buffer(4)]],"
                       " uint tid [[thread_position_in_grid]])\n{\n", wty);
        s.appendFormat("    const long n = *(constant long*)(args + %lu), kk = *(constant long*)(args + %lu);\n"
                       "    const long yx = *(constant long*)(args + %lu), jw = *(constant long*)(args + %lu);\n"
                       "    const long yc = *(constant long*)(args + %lu), jc = *(constant long*)(args + %lu);\n",
                       on, ok, oyx, ojw, oyc, ojc);
        s.appendFormat("    long lo = span[0] + long(tid) * span[2];\n    long hi = min(lo + span[2], span[1]);\n"
                       "    for (long i = lo; i < hi; i++) {\n"
                       "        long y = i / n, x = i %% n;\n        float s = 0.0f;\n");
        // The lanes order: each lane's chain whole, added to the sum in lane
        // order (the same lanes and the same final order as skinnyW's). The
        // 64 chains go side by side, a step of 64 consecutive elements at a
        // time, so a thread reads its row in order and no add waits for the
        // one before it in another lane; in the k order, eight elements a
        // step are read before any is added. A lane at a time, reading every
        // 64th element, one output took 2 ms for k = 2048 (#2189).
        if (lanes)
            s.appendFormat("        const long kb = kk - kk %% 64;\n        float a[64];\n"
                           "        for (int l = 0; l < 64; l++) a[l] = 0.0f;\n"
                           "        for (long k0 = 0; k0 < kb; k0 += 64) {\n"
                           "            for (int l = 0; l < 64; l++) { const long k = k0 + l; float p = xs[yx * y + k] * %s; a[l] = a[l] + p; }\n"
                           "        }\n"
                           "        for (int l = 0; l < 64; l++) {\n"
                           "            if (kb + l < kk) { const long k = kb + l; float p = xs[yx * y + k] * %s; a[l] = a[l] + p; }\n"
                           "            s = s + a[l];\n        }\n", wid, wid);
        else
            s.appendFormat("        long k0 = 0;\n"
                           "        for (; k0 + 8 <= kk; k0 += 8) {\n            float q[8];\n"
                           "            for (int e = 0; e < 8; e++) { const long k = k0 + e; q[e] = xs[yx * y + k] * %s; }\n"
                           "            for (int e = 0; e < 8; e++) s = s + q[e];\n        }\n"
                           "        for (long k = k0; k < kk; k++) { float p = xs[yx * y + k] * %s; s = s + p; }\n", wid, wid);
        s.appendCString("        c[yc * y + jc * x] = s;\n    }\n}\n");
        String* p = String.withCString("// xcpar ptx");
        p.append(hd);
        p.append(ParMatVecChunk.ptxKernel(_wt, lanes, on, ok, oyx, ojw, oyc, ojc));
        String* g = String.withCString("// xcpar wgsl");
        g.append(hd);
        g.append(ParMatVecChunk.wgslKernel(_wt, lanes, on, ok, oyx, ojw, oyc, ojc));
        // Vulkan's section, where its runtime is: the header line in the
        // 32-bit span form (wg=256), then the module's words. Its module
        // writer (ParMMSpirv) is in a unit that may have a matrix product
        // (the driver's PAR_MATMUL) and in libRuntime; elsewhere the chunk
        // has no Vulkan section, and Vulkan leaves it to the CPU.
        String* v = (String*)0;
        u32* vwords = (u32*)0;
        u32 vn = (u32)0;
#if (ARCH_x86_64 || OS_linux || OS_android) && PAR_MATMUL
        ParWords* vw = ParMMSpirv.matVecModule(_wt, lanes, (u32)on, (u32)ok, (u32)oyx, (u32)ojw, (u32)oyc, (u32)ojc);
        vwords = vw._w;
        vn = vw._n;
        v = String.withCString("// xcpar");
        v.append(hd);
        v.appendFormat(" span=32 wg=256 spirv=%u", vn);
#endif
        // The sections, each ended by a NUL, the next on a 4-byte boundary;
        // SPIR-V's words after its header's NUL, from the next boundary.
        u32 ms = s.byteLength();
        u32 ps = p.byteLength();
        u32 gs = g.byteLength();
        u32 at = (ms + (u32)4) & ~(u32)3;
        u32 gat = (at + ps + (u32)4) & ~(u32)3;
        u32 vat = (gat + gs + (u32)4) & ~(u32)3;
        u32 total = vat;
        u32 wat = vat;
        if (v != (String*)0)
            {
            wat = vat + ((v.byteLength() + (u32)4) & ~(u32)3);
            total = wat + vn * (u32)4;
            }
        u8* src = new u8[total + (u32)4];
        for (u32 i = (u32)0; i < total + (u32)4; i = i + (u32)1)
            src[i] = (u8)0;
        u8* mb = s.cString();
        for (u32 i = (u32)0; i < ms; i = i + (u32)1)
            src[i] = mb[i];
        u8* pb = p.cString();
        for (u32 i = (u32)0; i < ps; i = i + (u32)1)
            src[at + i] = pb[i];
        u8* gb = g.cString();
        for (u32 i = (u32)0; i < gs; i = i + (u32)1)
            src[gat + i] = gb[i];
        if (v != (String*)0)
            {
            u8* vb = v.cString();
            for (u32 i = (u32)0; i < v.byteLength(); i = i + (u32)1)
                src[vat + i] = vb[i];
            u32* words = (u32*)(src + wat);
            for (u32 i = (u32)0; i < vn; i = i + (u32)1)
                words[i] = vwords[i];
            }
        gParMatVecSrc[slot] = src;
        return gParMatVecSrc[slot];
#endif
        }

#if !PAR_CPU_ONLY
    // The WGSL fallback kernel (WebGPU, #1363): each item's element as the
    // MSL one, in workgroups of 64 in rows of 65535 (the loader's dispatch).
    // A 16-bit weight is read a u32 word at a time and widened exactly in
    // integer operations (an f16 subnormal too). Each product and running sum
    // passes through an XOR with z, a 0 the compiler cannot see is 0, so a
    // browser can neither fuse nor regroup them (ParGemmGpu's tiles do the
    // same). The arguments are the block object's words (each i64's low one:
    // wasm32's sizes fit 32 bits).
    static String* wgslKernel(u32 wt, bool lanes, u64 on, u64 ok, u64 oyx, u64 ojw, u64 oyc, u64 ojc)
        {
        String* s = String.withCString("\n@group(0) @binding(0) var<storage, read> args: array<u32>;\n"
                                       "@group(0) @binding(1) var<storage, read> span: array<vec2<u32>, 3>;\n"
                                       "@group(0) @binding(2) var<storage, read_write> xs: array<f32>;\n");
        s.appendFormat("@group(0) @binding(3) var<storage, read_write> w: array<%s>;\n"
                       "@group(0) @binding(4) var<storage, read_write> c: array<f32>;\n",
                       wt == (u32)0 ? "f32" : "u32");
        if (wt == (u32)0)
            s.appendCString("fn wv(e: u32) -> f32 { return w[e]; }\n");
        else
            s.appendCString("fn wh(e: u32) -> u32 { return (w[e >> 1u] >> ((e & 1u) * 16u)) & 0xffffu; }\n");
        if (wt == (u32)1)
            s.appendCString("fn wv(e: u32) -> f32 { return bitcast<f32>(wh(e) << 16u); }\n");
        if (wt == (u32)2)
            s.appendCString("fn wv(e: u32) -> f32 {\n  let h = wh(e);\n  let sg = (h & 0x8000u) << 16u;\n"
                            "  let ex = (h >> 10u) & 0x1fu;\n  var m = h & 0x3ffu;\n"
                            "  if (ex == 0x1fu) { return bitcast<f32>(sg | 0x7f800000u | (m << 13u)); }\n"
                            "  if (ex != 0u) { return bitcast<f32>(sg | ((ex + 112u) << 23u) | (m << 13u)); }\n"
                            "  if (m == 0u) { return bitcast<f32>(sg); }\n  var eb = 113u;\n"
                            "  loop { if ((m & 0x400u) != 0u) { break; } m = m << 1u; eb = eb - 1u; }\n"
                            "  return bitcast<f32>(sg | (eb << 23u) | ((m & 0x3ffu) << 13u));\n}\n");
        s.appendCString("@compute @workgroup_size(64)\n"
                        "fn main(@builtin(global_invocation_id) gid: vec3<u32>) {\n");
        s.appendFormat("  let n = args[%luu];\n  let kk = args[%luu];\n  let yx = args[%luu];\n  let jw = args[%luu];\n"
                       "  let yc = args[%luu];\n  let jc = args[%luu];\n",
                       on / (u64)4, ok / (u64)4, oyx / (u64)4, ojw / (u64)4, oyc / (u64)4, ojc / (u64)4);
        s.appendCString("  let z = select(0u, 1u, kk == 4294967295u);\n"
                        "  let tid = gid.x + gid.y * 4194240u;\n  let per = span[2].x;\n"
                        "  if (per == 0u || tid >= (span[1].x - span[0].x + per - 1u) / per) { return; }\n"
                        "  let lo = span[0].x + tid * per;\n  let hi = min(lo + per, span[1].x);\n"
                        "  for (var i = lo; i < hi; i = i + 1u) {\n"
                        "    let y = i / n;\n    let x = i % n;\n    var s = 0.0f;\n");
        if (lanes)
            s.appendCString("    let kb = kk - kk % 64u;\n"
                            "    for (var l = 0u; l < 64u; l = l + 1u) {\n      var a = 0.0f;\n"
                            "      for (var k = l; k < kb; k = k + 64u) {\n"
                            "        let p = bitcast<f32>(bitcast<u32>(xs[yx * y + k] * wv(jw * x + k)) ^ z);\n"
                            "        a = bitcast<f32>(bitcast<u32>(a + p) ^ z);\n      }\n"
                            "      if (kb + l < kk) {\n        let k = kb + l;\n"
                            "        let p = bitcast<f32>(bitcast<u32>(xs[yx * y + k] * wv(jw * x + k)) ^ z);\n"
                            "        a = bitcast<f32>(bitcast<u32>(a + p) ^ z);\n      }\n"
                            "      s = bitcast<f32>(bitcast<u32>(s + a) ^ z);\n    }\n");
        else
            s.appendCString("    for (var k = 0u; k < kk; k = k + 1u) {\n"
                            "      let p = bitcast<f32>(bitcast<u32>(xs[yx * y + k] * wv(jw * x + k)) ^ z);\n"
                            "      s = bitcast<f32>(bitcast<u32>(s + p) ^ z);\n    }\n");
        s.appendCString("    c[yc * y + jc * x] = s;\n  }\n}\n");
        return s;
        }

    // The PTX fallback kernel (the generated ABI, the arguments and span by
    // pointer): each item's element as the MSL one, the k-ordered chain from
    // +0.0 with mul.rn and add.rn, a 16-bit weight widened exactly.
    static String* ptxKernel(u32 wt, bool lanes, u64 on, u64 ok, u64 oyx, u64 ojw, u64 oyc, u64 ojc)
        {
        String* s = String.withCString("\n.version 7.0\n.target sm_52\n.address_size 64\n"
                                       ".visible .entry par_kernel(.param .u64 args, .param .u64 span,"
                                       " .param .u64 buf_0, .param .u64 buf_1, .param .u64 buf_2)\n{\n"
                                       ".reg .b64 %ap, %sp, %px, %pw, %pc, %lo, %hi, %per, %i, %e, %n, %kk, %yx, %jw, %yc, %jc;\n"
                                       ".reg .b64 %y, %x, %k, %ad, %t, %ra, %rb;\n.reg .b32 %u, %v;\n.reg .b16 %h;\n"
                                       ".reg .f32 %s, %a, %b, %p, %g;\n.reg .b64 %l;\n.reg .pred %q;\n"
                                       "ld.param.u64 %ap, [args];\ncvta.to.global.u64 %ap, %ap;\n"
                                       "ld.param.u64 %sp, [span];\ncvta.to.global.u64 %sp, %sp;\n"
                                       "ld.param.u64 %px, [buf_0];\ncvta.to.global.u64 %px, %px;\n"
                                       "ld.param.u64 %pw, [buf_1];\ncvta.to.global.u64 %pw, %pw;\n"
                                       "ld.param.u64 %pc, [buf_2];\ncvta.to.global.u64 %pc, %pc;\n");
        s.appendFormat("ld.global.u64 %%n, [%%ap+%lu];\nld.global.u64 %%kk, [%%ap+%lu];\nld.global.u64 %%yx, [%%ap+%lu];\n",
                       on, ok, oyx);
        s.appendFormat("ld.global.u64 %%jw, [%%ap+%lu];\nld.global.u64 %%yc, [%%ap+%lu];\nld.global.u64 %%jc, [%%ap+%lu];\n",
                       ojw, oyc, ojc);
        s.appendCString("ld.global.u64 %lo, [%sp];\nld.global.u64 %hi, [%sp+8];\nld.global.u64 %per, [%sp+16];\n"
                        "mov.u32 %u, %ctaid.x;\nmov.u32 %v, %ntid.x;\nmul.wide.u32 %t, %u, %v;\n"
                        "mov.u32 %u, %tid.x;\ncvt.u64.u32 %i, %u;\nadd.u64 %t, %t, %i;\n"
                        "mad.lo.u64 %i, %t, %per, %lo;\nadd.u64 %e, %i, %per;\nmin.u64 %e, %e, %hi;\n"
                        "ITEM:\nsetp.ge.u64 %q, %i, %e;\n@%q bra END;\n"
                        "div.u64 %y, %i, %n;\nrem.u64 %x, %i, %n;\n"
                        "mul.lo.u64 %ra, %y, %yx;\nmul.lo.u64 %rb, %x, %jw;\nmov.f32 %s, 0f00000000;\n");
        // In k order: one chain, k = 0, 1, ... In the lanes order: lane l the
        // chain over k = l, l + 64, ... below K (its whole 64s, then the
        // tail's k when it is l's), each lane's sum added to the total in
        // lane order: skinnyW's lanes and its final order.
        if (lanes)
            s.appendCString("mov.u64 %l, 0;\nLL:\nsetp.ge.u64 %q, %l, 64;\n@%q bra KEND;\nmov.f32 %g, 0f00000000;\nmov.u64 %k, %l;\n");
        else
            s.appendCString("mov.u64 %k, 0;\n");
        s.appendCString("KL:\nsetp.ge.u64 %q, %k, %kk;\n@%q bra ");
        s.appendCString(lanes ? "LEND;\n" : "KEND;\n");
        s.appendCString("add.u64 %t, %ra, %k;\nshl.b64 %t, %t, 2;\nadd.u64 %ad, %px, %t;\nld.global.f32 %a, [%ad];\n"
                        "add.u64 %t, %rb, %k;\n");
        if (wt == (u32)0)
            s.appendCString("shl.b64 %t, %t, 2;\nadd.u64 %ad, %pw, %t;\nld.global.f32 %b, [%ad];\n");
        else if (wt == (u32)1)
            s.appendCString("shl.b64 %t, %t, 1;\nadd.u64 %ad, %pw, %t;\nld.global.b16 %h, [%ad];\n"
                            "cvt.u32.u16 %u, %h;\nshl.b32 %u, %u, 16;\nmov.b32 %b, %u;\n");
        else
            s.appendCString("shl.b64 %t, %t, 1;\nadd.u64 %ad, %pw, %t;\nld.global.b16 %h, [%ad];\ncvt.f32.f16 %b, %h;\n");
        if (lanes)
            s.appendCString("mul.rn.f32 %p, %a, %b;\nadd.rn.f32 %g, %g, %p;\nadd.u64 %k, %k, 64;\nbra KL;\n"
                            "LEND:\nadd.rn.f32 %s, %s, %g;\nadd.u64 %l, %l, 1;\nbra LL;\n");
        else
            s.appendCString("mul.rn.f32 %p, %a, %b;\nadd.rn.f32 %s, %s, %p;\nadd.u64 %k, %k, 1;\nbra KL;\n");
        s.appendCString("KEND:\nmul.lo.u64 %t, %y, %yc;\nmad.lo.u64 %t, %x, %jc, %t;\nshl.b64 %t, %t, 2;\n"
                        "add.u64 %ad, %pc, %t;\nst.global.f32 [%ad], %s;\nadd.u64 %i, %i, 1;\nbra ITEM;\nEND:\nret;\n}\n");
        return s;
        }
#endif
    }

class ParGemm (MatVec)
    {
    // Decode's product (Inference.linear) through Par.run as a ParMatVecChunk,
    // so a GPU may take it: x f32 [m, k] with row stride yx, the weight
    // (wt 0 f32, 1 bf16, 2 f16) [n, k] row-contiguous with row stride jw,
    // out f32 [m, n] with strides yc and jc; `how` bit 0 skinnyW's speed
    // order. The byte lengths are the arrays' own, for the GPU's bindings.
    static void matVec(u32 wt, pointer x, i64 yx, i64 xlen, pointer w, i64 jw, i64 wlen,
                       pointer c, i64 yc, i64 jc, i64 clen, i64 m, i64 n, i64 kk, u32 how)
        {
        ParMatVecChunk* g = new ParMatVecChunk();
        g._x = x; g._w = w; g._c = c;
        g._n = n; g._m = m; g._k = kk;
        g._yx = yx; g._jw = jw; g._yc = yc; g._jc = jc;
        g._xlen = xlen; g._wlen = wlen; g._clen = clen;
        g._wt = wt; g._how = how;
        Par.run((ParChunk*)g, (i64)0, m * n);
        }
    }

// ═════════════════════════════════════════════════════════════════════════════
// ParLinT — Inference.linear's product with a transposed weight: out[i, o] =
// the sum over j of x[i, j] * w[j, o], x f32 [m, k] with contiguous rows, the
// weight W [k, n] with contiguous rows (row stride ld) in f32, bf16 or f16,
// read where it lies: the [n, k] view Inference.linear is given is Wᵀ. Each
// row of W is contiguous along the outputs, so the sums run along them, one
// lane an output, a tile of outputs at a time; W is read once for every block
// of rows, with no copy.
//
// Accuracy (`_lanes` false): each output's sum starts at +0.0 and adds
// x[i, j] * w[j, o] for j = 0, 1, ..., k - 1, each multiply and add rounded:
// the chain of skinnyW's accuracy order. Speed: skinnyW's 64 lanes, lane l
// the chain from +0.0 of the terms whose j is l modulo 64, the lanes then
// added in order from +0.0. Here lane l's chain is a partial tile of its own,
// and the tile's total, from +0.0, adds the partials for l = 0, 1, ... 63:
// the same additions in the same order. A lane with no terms (k < 64) would
// add +0.0, which leaves the total as it is (the total, from +0.0, is never
// -0.0), so it is left out.
//
// The work items are tiles of rows by outputs, the outputs of a tile
// consecutive items, so a thread reads its columns of W once for all its
// rows; within a tile, four rows of W (four j) a pass go to every pair of
// rows of x, each pass one loop along the tile's outputs that the back end
// runs in vector lanes (a multiply and an add each rounded, never fused: the
// library's goal is accuracy).
// ═════════════════════════════════════════════════════════════════════════════

class ParLinT : ParChunk
    {
    u32 _wt;        // the weight's element: 0 f32, 1 bf16, 2 f16
    bool _lanes;    // skinnyW's speed order
    pointer _x;
    i64 _yx;        // x's row stride
    pointer _w;
    i64 _ld;        // W's row stride (the view's stride along k)
    pointer _c;
    i64 _yc;
    i64 _jc;
    i64 _m;
    i64 _n;
    i64 _kk;
    i64 _mb;        // rows a tile
    i64 _nb;        // outputs a tile
    i64 _rt;        // tiles down out
    i64 _tiles;
    i64 _items;

    // Tiles [lo, hi) of _items (one item, all of them).
    void run(void)
        {
        i64 t0 = lo * _tiles / _items;
        i64 t1 = hi * _tiles / _items;
        if (t1 <= t0)
            return;
        i64 cells = _mb * _nb;
        pointer buf = ParGemm._alloc((u64)(_lanes ? (i64)2 * cells : cells) * (u64)4);
        if (buf == (pointer)0)
            return;
        for (i64 t = t0; t < t1; t = t + (i64)1) : serial
            {
            i64 r0 = (t % _rt) * _mb;
            i64 o0 = (t / _rt) * _nb;
            i64 r1 = r0 + _mb < _m ? r0 + _mb : _m;
            i64 o1 = o0 + _nb < _n ? o0 + _nb : _n;
            tile((f32*)buf, (f32*)buf + cells, r0, r1 - r0, o0, o1 - o0);
            }
        ParGemm._release(buf);
        }

    // Rows [r0, r0 + mt) by outputs [o0, o0 + nj), summed in `tot` (and
    // lane by lane in `part`).
    void tile(f32* tot, f32* part, i64 r0, i64 mt, i64 o0, i64 nj)
        {
        i64 cells = mt * nj;
        for (i64 t = (i64)0; t < cells; t = t + (i64)1) : serial
            tot[t] = 0.0;
        if (!_lanes)
            pass(tot, r0, mt, o0, nj, (i64)0, (i64)1, _kk);
        else
            {
            i64 nl = _kk < (i64)64 ? _kk : (i64)64;
            for (i64 l = (i64)0; l < nl; l = l + (i64)1) : serial
                {
                for (i64 t = (i64)0; t < cells; t = t + (i64)1) : serial
                    part[t] = 0.0;
                pass(part, r0, mt, o0, nj, l, (i64)64, (_kk - l + (i64)63) / (i64)64);
                for (i64 t = (i64)0; t < cells; t = t + (i64)1) : serial
                    tot[t] = tot[t] + part[t];
                }
            }
        f32* c = (f32*)_c;
        for (i64 i = (i64)0; i < mt; i = i + (i64)1) : serial
            {
            f32* cr = c + (r0 + i) * _yc + o0 * _jc;
            f32* a = tot + i * nj;
            if (_jc == (i64)1)
                {
                for (i64 t = (i64)0; t < nj; t = t + (i64)1) : serial
                    cr[t] = a[t];
                }
            else
                for (i64 t = (i64)0; t < nj; t = t + (i64)1) : serial
                    cr[t * _jc] = a[t];
            }
        }

    // Adds to the sums `a` (mt rows of nj) the terms of j = j0 + q * js for
    // q = 0 .. cnt - 1, in that order: four j a pass, then one at a time.
    void pass(f32* a, i64 r0, i64 mt, i64 o0, i64 nj, i64 j0, i64 js, i64 cnt)
        {
        i64 es = _wt == (u32)0 ? (i64)4 : (i64)2;
        u8* wb = (u8*)_w + o0 * es;
        f32* x = (f32*)_x + r0 * _yx;
        i64 q = (i64)0;
        while (q + (i64)4 <= cnt)
            {
            i64 ja = j0 + q * js;
            i64 jb = ja + js;
            i64 jc = jb + js;
            i64 jd = jc + js;
            pointer w0 = (pointer)(wb + ja * _ld * es);
            pointer w1 = (pointer)(wb + jb * _ld * es);
            pointer w2 = (pointer)(wb + jc * _ld * es);
            pointer w3 = (pointer)(wb + jd * _ld * es);
            i64 i = (i64)0;
            while (i + (i64)2 <= mt)
                {
                f32* xr = x + i * _yx;
                f32* xs = xr + _yx;
                f32* p = a + i * nj;
                if (_wt == (u32)1)
                    ParLinT.two4B(p, p + nj, (bf16*)w0, (bf16*)w1, (bf16*)w2, (bf16*)w3,
                                  xr[ja], xr[jb], xr[jc], xr[jd], xs[ja], xs[jb], xs[jc], xs[jd], nj);
                else if (_wt == (u32)2)
                    ParLinT.two4H(p, p + nj, (f16*)w0, (f16*)w1, (f16*)w2, (f16*)w3,
                                  xr[ja], xr[jb], xr[jc], xr[jd], xs[ja], xs[jb], xs[jc], xs[jd], nj);
                else
                    ParLinT.two4F(p, p + nj, (f32*)w0, (f32*)w1, (f32*)w2, (f32*)w3,
                                  xr[ja], xr[jb], xr[jc], xr[jd], xs[ja], xs[jb], xs[jc], xs[jd], nj);
                i = i + (i64)2;
                }
            if (i < mt)
                {
                f32* xr = x + i * _yx;
                f32* p = a + i * nj;
                if (_wt == (u32)1)
                    ParLinT.one4B(p, (bf16*)w0, (bf16*)w1, (bf16*)w2, (bf16*)w3, xr[ja], xr[jb], xr[jc], xr[jd], nj);
                else if (_wt == (u32)2)
                    ParLinT.one4H(p, (f16*)w0, (f16*)w1, (f16*)w2, (f16*)w3, xr[ja], xr[jb], xr[jc], xr[jd], nj);
                else
                    ParLinT.one4F(p, (f32*)w0, (f32*)w1, (f32*)w2, (f32*)w3, xr[ja], xr[jb], xr[jc], xr[jd], nj);
                }
            q = q + (i64)4;
            }
        while (q < cnt)
            {
            i64 j = j0 + q * js;
            pointer w0 = (pointer)(wb + j * _ld * es);
            for (i64 i = (i64)0; i < mt; i = i + (i64)1) : serial
                {
                f32* p = a + i * nj;
                f32 xv = x[i * _yx + j];
                if (_wt == (u32)1)
                    ParLinT.one1B(p, (bf16*)w0, xv, nj);
                else if (_wt == (u32)2)
                    ParLinT.one1H(p, (f16*)w0, xv, nj);
                else
                    ParLinT.one1F(p, (f32*)w0, xv, nj);
                }
            q = q + (i64)1;
            }
        }

    // The passes along the outputs, each sum's terms added in j's order:
    // two rows (a, b) or one, four rows of W or one.
    static void two4B(f32* a, f32* b, bf16* w0, bf16* w1, bf16* w2, bf16* w3,
                      f32 x0, f32 x1, f32 x2, f32 x3, f32 y0, f32 y1, f32 y2, f32 y3, i64 nj)
        {
        for (i64 t = (i64)0; t < nj; t = t + (i64)1) : serial
            {
            f32 v0 = (f32)w0[t];
            f32 v1 = (f32)w1[t];
            f32 v2 = (f32)w2[t];
            f32 v3 = (f32)w3[t];
            a[t] = (((a[t] + x0 * v0) + x1 * v1) + x2 * v2) + x3 * v3;
            b[t] = (((b[t] + y0 * v0) + y1 * v1) + y2 * v2) + y3 * v3;
            }
        }
    static void two4H(f32* a, f32* b, f16* w0, f16* w1, f16* w2, f16* w3,
                      f32 x0, f32 x1, f32 x2, f32 x3, f32 y0, f32 y1, f32 y2, f32 y3, i64 nj)
        {
        for (i64 t = (i64)0; t < nj; t = t + (i64)1) : serial
            {
            f32 v0 = (f32)w0[t];
            f32 v1 = (f32)w1[t];
            f32 v2 = (f32)w2[t];
            f32 v3 = (f32)w3[t];
            a[t] = (((a[t] + x0 * v0) + x1 * v1) + x2 * v2) + x3 * v3;
            b[t] = (((b[t] + y0 * v0) + y1 * v1) + y2 * v2) + y3 * v3;
            }
        }
    static void two4F(f32* a, f32* b, f32* w0, f32* w1, f32* w2, f32* w3,
                      f32 x0, f32 x1, f32 x2, f32 x3, f32 y0, f32 y1, f32 y2, f32 y3, i64 nj)
        {
        for (i64 t = (i64)0; t < nj; t = t + (i64)1) : serial
            {
            f32 v0 = w0[t];
            f32 v1 = w1[t];
            f32 v2 = w2[t];
            f32 v3 = w3[t];
            a[t] = (((a[t] + x0 * v0) + x1 * v1) + x2 * v2) + x3 * v3;
            b[t] = (((b[t] + y0 * v0) + y1 * v1) + y2 * v2) + y3 * v3;
            }
        }
    static void one4B(f32* a, bf16* w0, bf16* w1, bf16* w2, bf16* w3, f32 x0, f32 x1, f32 x2, f32 x3, i64 nj)
        {
        for (i64 t = (i64)0; t < nj; t = t + (i64)1) : serial
            a[t] = (((a[t] + x0 * (f32)w0[t]) + x1 * (f32)w1[t]) + x2 * (f32)w2[t]) + x3 * (f32)w3[t];
        }
    static void one4H(f32* a, f16* w0, f16* w1, f16* w2, f16* w3, f32 x0, f32 x1, f32 x2, f32 x3, i64 nj)
        {
        for (i64 t = (i64)0; t < nj; t = t + (i64)1) : serial
            a[t] = (((a[t] + x0 * (f32)w0[t]) + x1 * (f32)w1[t]) + x2 * (f32)w2[t]) + x3 * (f32)w3[t];
        }
    static void one4F(f32* a, f32* w0, f32* w1, f32* w2, f32* w3, f32 x0, f32 x1, f32 x2, f32 x3, i64 nj)
        {
        for (i64 t = (i64)0; t < nj; t = t + (i64)1) : serial
            a[t] = (((a[t] + x0 * w0[t]) + x1 * w1[t]) + x2 * w2[t]) + x3 * w3[t];
        }
    static void one1B(f32* a, bf16* w, f32 xv, i64 nj)
        {
        for (i64 t = (i64)0; t < nj; t = t + (i64)1) : serial
            a[t] = a[t] + xv * (f32)w[t];
        }
    static void one1H(f32* a, f16* w, f32 xv, i64 nj)
        {
        for (i64 t = (i64)0; t < nj; t = t + (i64)1) : serial
            a[t] = a[t] + xv * (f32)w[t];
        }
    static void one1F(f32* a, f32* w, f32 xv, i64 nj)
        {
        for (i64 t = (i64)0; t < nj; t = t + (i64)1) : serial
            a[t] = a[t] + xv * w[t];
        }

    ParChunk* copyChunk(void)
        {
        ParLinT* g = new ParLinT();
        g._wt = _wt; g._lanes = _lanes; g._x = _x; g._yx = _yx; g._w = _w; g._ld = _ld;
        g._c = _c; g._yc = _yc; g._jc = _jc; g._m = _m; g._n = _n; g._kk = _kk;
        g._mb = _mb; g._nb = _nb; g._rt = _rt; g._tiles = _tiles; g._items = _items;
        return (ParChunk*)g;
        }

    void merge(ParChunk* other)
        {
        }

    u8* parName(void)
        {
        return "matmul";
        }
    }

class ParGemm (LinearT)
    {
    // Inference.linear with a transposed weight (ParLinT): x f32 [m, k],
    // rows contiguous with stride yx; W [k, n] (wt 0 f32, 1 bf16, 2 f16),
    // rows contiguous with stride ld; out f32 [m, n] with strides yc and jc;
    // `how` bit 0 skinnyW's speed order. On the CPU's threads, as skinnyW8
    // runs its blocks.
    static void linearT(u32 wt, pointer x, i64 yx, pointer w, i64 ld, pointer c, i64 yc, i64 jc,
                        i64 m, i64 n, i64 kk, u32 how)
        {
        if (m <= (i64)0 || n <= (i64)0 || wt > (u32)2)
            return;
        ParLinT* g = new ParLinT();
        g._wt = wt;
        g._lanes = (how & (u32)1) != (u32)0;
        g._x = x;
        g._yx = yx;
        g._w = w;
        g._ld = ld;
        g._c = c;
        g._yc = yc;
        g._jc = jc;
        g._m = m;
        g._n = n;
        g._kk = kk;
        // A tile's sums at most 8192 (32 KB, in the first-level cache with
        // the four rows of W a pass reads): 128 outputs by up to 64 rows,
        // narrower while there are fewer than two tiles a thread.
        i64 th = (i64)Par.threads();
        i64 nb = (i64)128;
        i64 mb = m < (i64)8192 / nb ? m : (i64)8192 / nb;
        i64 tiles = ((m + mb - (i64)1) / mb) * ((n + nb - (i64)1) / nb);
        while (tiles < (i64)2 * th && nb > (i64)32)
            {
            nb = nb / (i64)2;
            mb = m < (i64)8192 / nb ? m : (i64)8192 / nb;
            tiles = ((m + mb - (i64)1) / mb) * ((n + nb - (i64)1) / nb);
            }
        g._nb = nb < n ? nb : n;
        g._mb = mb;
        g._rt = (m + mb - (i64)1) / mb;
        g._tiles = g._rt * ((n + g._nb - (i64)1) / g._nb);
        g._items = m * n * kk < (i64)65536 ? (i64)1 : g._tiles;
        if (g._items <= (i64)1)
            {
            g._items = (i64)1;
            g.lo = (i64)0;
            g.hi = (i64)1;
            g.run();
            }
        else
            Par.runCpuShared((ParChunk*)g, (i64)0, g._items);
        }
    }

// ParGemm.linearGemm's tile, with a matrix kernel's signature (the top of
// this file): C = A * B over m x n x kk, a matrix nest under speed, which the
// compiler hands to the back end's matrix kernel (each multiply fused into its
// add on arm64), as TensorPar's tile function for a tensor's product under
// speed. The loops start from row s, which is 0 (kk is below 2^31): the nest
// calls the kernel itself, not the tiled driver.
#if (ARCH_arm64 && !OS_ios && !OS_android) || (ARCH_x86_64 && !OS_windows)
bool _xt_lin_tile_f32(pointer pa, pointer pb, pointer pc, u64 mn, u32 kk, u32 lda, u32 ldb, u32 ldc)
{
    f32* a = (f32*)pa;
    f32* b = (f32*)pb;
    f32* c = (f32*)pc;
    u32 m = (u32)mn;
    u32 n = (u32)(mn >> 32);
    u32 s = kk >> 31;
    for (u32 i = s; i < m; i++) :goal(speed)
        for (u32 j = 0; j < n; j++)
        {
            f32 t = 0.0;
            for (u32 k = 0; k < kk; k++)
                t = t + a[i * lda + k] * b[k * ldb + j];
            c[i * ldc + j] = t;
        }
    return true;
}
#endif

// ParGemm.linearGemm's widening of a weight: rows k of B (k rows of n f32),
// B[k * n + j] = w[j * jw + k * kw] (wt 0 f32, 1 bf16, 2 f16), 32 x 32
// elements at a time so the reads along the weight and the writes along B's
// rows both stay in the cache, whichever way the weight lies. The work items
// are B's rows.
class ParWiden : ParChunk
    {
    pointer _dst;
    pointer _src;
    u32 _wt;
    i64 _jw;
    i64 _kw;
    i64 _n;

    void run(void)
        {
        f32* d = (f32*)_dst;
        for (i64 jb = (i64)0; jb < _n; jb = jb + (i64)32) : serial
            {
            i64 je = jb + (i64)32 < _n ? jb + (i64)32 : _n;
            for (i64 kb = lo; kb < hi; kb = kb + (i64)32) : serial
                {
                i64 ke = kb + (i64)32 < hi ? kb + (i64)32 : hi;
                for (i64 j = jb; j < je; j = j + (i64)1) : serial
                    {
                    if (_wt == (u32)1)
                        {
                        bf16* s = (bf16*)_src + j * _jw;
                        for (i64 k = kb; k < ke; k = k + (i64)1) : serial
                            d[k * _n + j] = (f32)s[k * _kw];
                        }
                    else if (_wt == (u32)2)
                        {
                        f16* s = (f16*)_src + j * _jw;
                        for (i64 k = kb; k < ke; k = k + (i64)1) : serial
                            d[k * _n + j] = (f32)s[k * _kw];
                        }
                    else
                        {
                        f32* s = (f32*)_src + j * _jw;
                        for (i64 k = kb; k < ke; k = k + (i64)1) : serial
                            d[k * _n + j] = s[k * _kw];
                        }
                    }
                }
            }
        }

    ParChunk* copyChunk(void)
        {
        ParWiden* g = new ParWiden();
        g._dst = _dst; g._src = _src; g._wt = _wt; g._jw = _jw; g._kw = _kw; g._n = _n;
        return (ParChunk*)g;
        }

    void merge(ParChunk* other)
        {
        }

    u8* parName(void)
        {
        return "matmul widen";
        }
    }

#if ARCH_arm64 && !OS_ios && !OS_android
// ParGemm.linearGemm with the weight's rows along k (a Hugging Face [out,
// in] weight as stored, kw 1): C's transpose, W x^T, so the weight is the
// kernel's A and is read along its rows, a block of rows at a time; an f16 or
// bf16 block is widened to f32 (exactly) into this chunk's own buffer, which
// stays in the cache, never the whole weight. B is x^T (k rows of m, _xt)
// and the block's C^T (its outputs by m) goes back to out, transposed. Each
// element is the kernel's chain over k for out[i, j] as in the product x * B
// (a fused multiply-add's two factors commute), so the bits are those of
// the untransposed product. The work items share out runs of blocks.
class ParLinGemmT : ParChunk
    {
    pointer _k;     // the tile function
    pointer _x;     // x: m rows of kk, stride _yx
    pointer _xt;    // x^T: kk rows of m
    pointer _w;     // the weight, element (o, j) at _w + o * _jw + j
    pointer _c;     // out, strides _yc and _jc
    u32 _wt;
    i64 _yx;
    i64 _jw;
    i64 _yc;
    i64 _jc;
    i64 _m;
    i64 _n;
    i64 _kk;
    i64 _nb;        // the weight's rows a block
    i64 _blocks;
    i64 _items;
    bool _trans;    // this pass transposes x (items: runs of k), not the product
    i32 _fail;

    void run(void)
        {
        if (_trans)
            {
            transposeX();
            return;
            }
        i64 b0 = lo * _blocks / _items;
        i64 b1 = hi * _blocks / _items;
        if (b1 <= b0)
            return;
        u64 rows = (u64)(_nb < _n ? _nb : _n);
        pointer wb = _wt == (u32)0 ? (pointer)0 : ParGemm._alloc(rows * (u64)_kk * (u64)4);
        pointer ct = ParGemm._alloc(rows * (u64)_m * (u64)4);
        if ((_wt != (u32)0 && wb == (pointer)0) || ct == (pointer)0)
            {
            _fail = (i32)1;
            if (wb != (pointer)0)
                ParGemm._release(wb);
            if (ct != (pointer)0)
                ParGemm._release(ct);
            return;
            }
        for (i64 b = b0; b < b1; b = b + (i64)1)
            {
            i64 j0 = b * _nb;
            i64 nr = _n - j0 < _nb ? _n - j0 : _nb;
            pointer a = wb;
            i64 lda = _kk;
            if (_wt == (u32)0)
                {
                a = (pointer)((f32*)_w + j0 * _jw);
                lda = _jw;
                }
            else
                widen(wb, j0, nr);
            if (!ParGemm.call(_k, a, _xt, ct, (u64)nr | ((u64)_m << (u64)32), (u32)_kk, (u32)lda, (u32)_m, (u32)_m))
                {
                _fail = (i32)1;
                break;
                }
            f32* s_ = (f32*)ct;
            f32* d_ = (f32*)_c;
            u64 m_ = (u64)_m;
            u64 yc_ = (u64)_yc;
            u64 jc_ = (u64)_jc;
            u64 nr_ = (u64)nr;
            for (u64 i = 0; i < m_; i++)
                {
                f32* dr = d_ + i * yc_ + (u64)j0 * jc_;
                for (u64 j = 0; j < nr_; j++)
                    dr[j * jc_] = s_[j * m_ + i];
                }
            }
        if (wb != (pointer)0)
            ParGemm._release(wb);
        ParGemm._release(ct);
        }

    // The weight's rows [j0, j0 + nr) widened into wb, rows of kk. (The
    // fields in locals, so the loops vectorise.)
    void widen(pointer wb, i64 j0, i64 nr)
        {
        f32* d_ = (f32*)wb;
        u64 k_ = (u64)_kk;
        u64 jw_ = (u64)_jw;
        u64 nr_ = (u64)nr;
        if (_wt == (u32)1)
            {
            bf16* s_ = (bf16*)_w + (u64)j0 * jw_;
            for (u64 j = 0; j < nr_; j++)
                {
                f32* dr = d_ + j * k_;
                bf16* sr = s_ + j * jw_;
                for (u64 k = 0; k < k_; k++)
                    dr[k] = (f32)sr[k];
                }
            }
        else
            {
            f16* s_ = (f16*)_w + (u64)j0 * jw_;
            for (u64 j = 0; j < nr_; j++)
                {
                f32* dr = d_ + j * k_;
                f16* sr = s_ + j * jw_;
                for (u64 k = 0; k < k_; k++)
                    dr[k] = (f32)sr[k];
                }
            }
        }

    // x^T's rows [lo, hi) (k), 16 at a time, so each row of x is read a
    // cache line at a time.
    void transposeX(void)
        {
        ParLinGemmT.transX(_x, _xt, _m, _yx, lo, hi);
        }

    static void transX(pointer x, pointer xt, i64 m, i64 yx, i64 lo, i64 hi)
        {
        f32* s_ = (f32*)x;
        f32* d_ = (f32*)xt;
        u64 m_ = (u64)m;
        u64 yx_ = (u64)yx;
        u64 hi_ = (u64)hi;
        for (u64 kb = (u64)lo; kb < hi_; kb = kb + 16)
            {
            u64 ke = kb + 16 < hi_ ? kb + 16 : hi_;
            for (u64 i = 0; i < m_; i++)
                {
                f32* sr = s_ + i * yx_;
                for (u64 k = kb; k < ke; k++)
                    d_[k * m_ + i] = sr[k];
                }
            }
        }

    ParChunk* copyChunk(void)
        {
        ParLinGemmT* g = new ParLinGemmT();
        g._k = _k; g._x = _x; g._xt = _xt; g._w = _w; g._c = _c; g._wt = _wt; g._yx = _yx; g._jw = _jw;
        g._yc = _yc; g._jc = _jc; g._m = _m; g._n = _n; g._kk = _kk; g._nb = _nb; g._blocks = _blocks;
        g._items = _items; g._trans = _trans; g._fail = (i32)0;
        return (ParChunk*)g;
        }

    void merge(ParChunk* other)
        {
        if (((ParLinGemmT*)other)._fail != (i32)0)
            _fail = (i32)1;
        }

    u8* parName(void)
        {
        return "matmul";
        }
    }

// ParGemm.swigluGemm: the gate and up products with a weight whose rows
// run along k (as ParLinGemmT, one block of the weights' rows at a time)
// and the activation per block (#2213): each block's gate products go into
// this chunk's buffer, its up products into another, each by the same
// kernel call on the same x^T as a separate product (so the same bits),
// then each element is replaced by gate / (1.0f + exp(-gate)) * up, as
// Inference.swiglu computes it. The work items share out runs of blocks.
class ParSwiGLUGemmT : ParChunk
    {
    pointer _k;     // the tile function
    pointer _x;     // x: m rows of kk, stride _yx
    pointer _xt;    // x^T: kk rows of m
    pointer _wg;    // the gate weight, row j at _wg + j * _jwg
    pointer _wu;    // the up weight, row j at _wu + j * _jwu
    pointer _c;     // out, strides _yc and _jc
    u32 _wt;
    i64 _yx;
    i64 _jwg;
    i64 _jwu;
    i64 _yc;
    i64 _jc;
    i64 _m;
    i64 _n;
    i64 _kk;
    i64 _nb;        // the weights' rows a block
    i64 _blocks;
    i64 _items;
    bool _trans;    // this pass transposes x (items: runs of k), not the product
    i32 _fail;

    void run(void)
        {
        if (_trans)
            {
            ParLinGemmT.transX(_x, _xt, _m, _yx, lo, hi);
            return;
            }
        i64 b0 = lo * _blocks / _items;
        i64 b1 = hi * _blocks / _items;
        if (b1 <= b0)
            return;
        u64 rows = (u64)(_nb < _n ? _nb : _n);
        pointer wb = _wt == (u32)0 ? (pointer)0 : ParGemm._alloc(rows * (u64)_kk * (u64)4);
        pointer cg = ParGemm._alloc(rows * (u64)_m * (u64)4);
        pointer cu = ParGemm._alloc(rows * (u64)_m * (u64)4);
        if ((_wt != (u32)0 && wb == (pointer)0) || cg == (pointer)0 || cu == (pointer)0)
            {
            _fail = (i32)1;
            if (wb != (pointer)0)
                ParGemm._release(wb);
            if (cg != (pointer)0)
                ParGemm._release(cg);
            if (cu != (pointer)0)
                ParGemm._release(cu);
            return;
            }
        u64 m_ = (u64)_m;
        u64 yc_ = (u64)_yc;
        u64 jc_ = (u64)_jc;
        for (i64 b = b0; b < b1; b = b + (i64)1)
            {
            i64 j0 = b * _nb;
            i64 nr = _n - j0 < _nb ? _n - j0 : _nb;
            u64 nr_ = (u64)nr;
            pointer a = wb;
            i64 lda = _kk;
            if (_wt == (u32)0)
                {
                a = (pointer)((f32*)_wg + j0 * _jwg);
                lda = _jwg;
                }
            else
                widenW(wb, _wg, _jwg, j0, nr);
            if (!ParGemm.call(_k, a, _xt, cg, nr_ | (m_ << (u64)32), (u32)_kk, (u32)lda, (u32)_m, (u32)_m))
                {
                _fail = (i32)1;
                break;
                }
            a = wb;
            lda = _kk;
            if (_wt == (u32)0)
                {
                a = (pointer)((f32*)_wu + j0 * _jwu);
                lda = _jwu;
                }
            else
                widenW(wb, _wu, _jwu, j0, nr);
            if (!ParGemm.call(_k, a, _xt, cu, nr_ | (m_ << (u64)32), (u32)_kk, (u32)lda, (u32)_m, (u32)_m))
                {
                _fail = (i32)1;
                break;
                }
            f32* sg = (f32*)cg;
            f32* su = (f32*)cu;
            f32* d_ = (f32*)_c;
            for (u64 i = 0; i < m_; i++)
                {
                f32* dr = d_ + i * yc_ + (u64)j0 * jc_;
                for (u64 j = 0; j < nr_; j++)
                    {
                    f32 gv = sg[j * m_ + i];
                    dr[j * jc_] = (gv / ((f32)1.0 + Math.exp(-gv))) * su[j * m_ + i];
                    }
                }
            }
        if (wb != (pointer)0)
            ParGemm._release(wb);
        ParGemm._release(cg);
        ParGemm._release(cu);
        }

    // Rows [j0, j0 + nr) of the weight at w (row stride jw) widened into wb,
    // rows of kk. (The fields in locals, so the loops vectorise.)
    void widenW(pointer wb, pointer w, i64 jw, i64 j0, i64 nr)
        {
        f32* d_ = (f32*)wb;
        u64 k_ = (u64)_kk;
        u64 jw_ = (u64)jw;
        u64 nr_ = (u64)nr;
        if (_wt == (u32)1)
            {
            bf16* s_ = (bf16*)w + (u64)j0 * jw_;
            for (u64 j = 0; j < nr_; j++)
                {
                f32* dr = d_ + j * k_;
                bf16* sr = s_ + j * jw_;
                for (u64 k = 0; k < k_; k++)
                    dr[k] = (f32)sr[k];
                }
            }
        else
            {
            f16* s_ = (f16*)w + (u64)j0 * jw_;
            for (u64 j = 0; j < nr_; j++)
                {
                f32* dr = d_ + j * k_;
                f16* sr = s_ + j * jw_;
                for (u64 k = 0; k < k_; k++)
                    dr[k] = (f32)sr[k];
                }
            }
        }

    ParChunk* copyChunk(void)
        {
        ParSwiGLUGemmT* g = new ParSwiGLUGemmT();
        g._k = _k; g._x = _x; g._xt = _xt; g._wg = _wg; g._wu = _wu; g._c = _c; g._wt = _wt;
        g._yx = _yx; g._jwg = _jwg; g._jwu = _jwu; g._yc = _yc; g._jc = _jc;
        g._m = _m; g._n = _n; g._kk = _kk; g._nb = _nb; g._blocks = _blocks;
        g._items = _items; g._trans = _trans; g._fail = (i32)0;
        return (ParChunk*)g;
        }

    void merge(ParChunk* other)
        {
        if (((ParSwiGLUGemmT*)other)._fail != (i32)0)
            _fail = (i32)1;
        }

    u8* parName(void)
        {
        return "matmul";
        }
    }

#endif

// The products ParGemm.linearGemm has run in this process (a test reads it).
i64 gParLinGemmRuns;

class ParGemm (LinearGemm)
    {
    static i64 gemmRuns(void)
        {
        return gParLinGemmRuns;
        }

    static i64 swigluWRuns(void)
        {
        return gParSwiGluRuns;
        }

    static i64 swigluGemmRuns(void)
        {
        return gParSwiGluGemmRuns;
        }

    // Inference.linear under speed at 16 rows and more: x f32 [m, k] (rows
    // contiguous, stride yx) times the weight, element (o, j) at w + o * jw +
    // j * kw (wt 0 f32, 1 bf16, 2 f16), into out f32 [m, n] (strides yc, jc).
    // On arm64 a weight whose rows run along k is the kernel's A instead, a
    // block of rows at a time (linearGemmT, ParLinGemmT), with no copy of the
    // whole weight. Otherwise it is laid out as B, k rows of n in f32
    // (widened exactly; an f32 weight that is B already, the transpose of a
    // [k, n] tensor, is used as it lies), and C = x * B runs in the tiles of
    // a tensor's product under speed (driveOn, each tile _xt_lin_tile_f32:
    // the matrix kernel). False where it cannot (no matrix kernel on the
    // target, an index past 31 bits, no memory, the kernel declining): the
    // caller's own order runs then.
    static bool linearGemm(u32 wt, pointer x, i64 yx, pointer w, i64 jw, i64 kw,
                           pointer c, i64 yc, i64 jc, i64 m, i64 n, i64 kk)
        {
#if (ARCH_arm64 && !OS_ios && !OS_android) || (ARCH_x86_64 && !OS_windows)
        pointer k = (pointer)&_xt_lin_tile_f32;
        i64 lim = (i64)2147483647;
        if (m <= (i64)0 || n <= (i64)0 || kk <= (i64)0 || wt > (u32)2 || m >= lim || n >= lim || kk >= lim
            || yx >= lim || (m - (i64)1) * yx + kk >= lim || kk * n >= lim)
            return false;
#if ARCH_arm64
        if (kw == (i64)1 && jw >= kk && (n - (i64)1) * jw + kk < lim && kk * m < lim)
            return ParGemm.linearGemmT(k, wt, x, yx, w, jw, c, yc, jc, m, n, kk);
#endif
        bool asB = wt == (u32)0 && jw == (i64)1 && kw >= n && (kk - (i64)1) * kw + n < lim;
        pointer b = asB ? w : ParGemm._alloc((u64)(kk * n) * (u64)4);
        if (b == (pointer)0)
            return false;
        i64 ldb = asB ? kw : n;
        if (!asB)
            {
            ParWiden* g = new ParWiden();
            g._dst = b;
            g._src = w;
            g._wt = wt;
            g._jw = jw;
            g._kw = kw;
            g._n = n;
            if (kk * n < (i64)65536 || kk < (i64)64)
                {
                g.lo = (i64)0;
                g.hi = kk;
                g.run();
                }
            else
                Par.runCpuShared((ParChunk*)g, (i64)0, kk);
            }
        // C straight into out where its rows are contiguous, else a copy.
        bool direct = jc == (i64)1 && yc < lim && (m - (i64)1) * yc + n < lim;
        pointer cp = direct ? c : ParGemm._alloc((u64)(m * n) * (u64)4);
        bool ok = cp != (pointer)0;
        if (ok)
            {
            i64 ldc = direct ? yc : n;
            ok = ParGemm.driveOn(k, x, b, cp, (u64)m | ((u64)n << (u64)32), (u32)kk, (u32)yx, (u32)ldb, (u32)ldc,
                                 (u32)4, (u32)0);
            if (ok && !direct)
                {
                f32* s = (f32*)cp;
                f32* d = (f32*)c;
                for (i64 i = (i64)0; i < m; i = i + (i64)1) : serial
                    for (i64 j = (i64)0; j < n; j = j + (i64)1) : serial
                        d[i * yc + j * jc] = s[i * n + j];
                }
            if (!direct)
                ParGemm._release(cp);
            }
        if (!asB)
            ParGemm._release(b);
        if (ok)
            gParLinGemmRuns = gParLinGemmRuns + (i64)1;
        return ok;
#else
        return false;
#endif
        }

#if ARCH_arm64 && !OS_ios && !OS_android
    // linearGemm for a weight whose rows run along k (ParLinGemmT): x^T
    // first, on the threads, then the weight's blocks of rows on the threads,
    // as many at once as the matrix kernel's units take (workers).
    static bool linearGemmT(pointer k, u32 wt, pointer x, i64 yx, pointer w, i64 jw,
                            pointer c, i64 yc, i64 jc, i64 m, i64 n, i64 kk)
        {
        pointer xt = ParGemm._alloc((u64)(kk * m) * (u64)4);
        if (xt == (pointer)0)
            return false;
        ParGemm.fetch(x, w, c);
        ParLinGemmT* g = new ParLinGemmT();
        g._k = k; g._x = x; g._xt = xt; g._w = w; g._c = c; g._wt = wt; g._yx = yx; g._jw = jw;
        g._yc = yc; g._jc = jc; g._m = m; g._n = n; g._kk = kk; g._fail = (i32)0;
        g._trans = true;
        if (kk * m < (i64)65536)
            {
            g.lo = (i64)0;
            g.hi = kk;
            g.run();
            }
        else
            Par.runCpuShared((ParChunk*)g, (i64)0, kk);
        g._trans = false;
        g._nb = (i64)64;
        g._blocks = (n + g._nb - (i64)1) / g._nb;
        i64 cap = (i64)ParGemm.workers((u64)m * (u64)n * (u64)kk, (u32)4);
        i64 want = cap > (i64)0 ? cap : (i64)Par.threads();
        g._items = g._blocks < want ? g._blocks : want;
        // the kernel's one-time choices on this thread, before any other
        // thread calls it: the first block alone, the first time
        if (g._items <= (i64)1 || m * n * kk < (i64)1048576)
            {
            g._items = (i64)1;
            g.lo = (i64)0;
            g.hi = (i64)1;
            g.run();
            }
        else if (gParLinGemmRuns > (i64)0)
            Par.runCpuShared((ParChunk*)g, (i64)0, g._items);
        else
            {
            ParLinGemmT* h = (ParLinGemmT*)g.copyChunk();
            h._blocks = (i64)1;
            h._items = (i64)1;
            h.lo = (i64)0;
            h.hi = (i64)1;
            h.run();
            g._fail = h._fail;
            if (g._fail == (i32)0)
                {
                // the rest of the blocks, the first one skipped
                g._w = (pointer)((u8*)w + (u64)(g._nb * jw) * (wt == (u32)0 ? (u64)4 : (u64)2));
                g._c = (pointer)((f32*)c + g._nb * jc);
                g._n = n - g._nb;
                g._blocks = g._blocks - (i64)1;
                if (g._items > g._blocks)
                    g._items = g._blocks;
                if (g._blocks > (i64)0)
                    Par.runCpuShared((ParChunk*)g, (i64)0, g._items);
                }
            }
        ParGemm._release(xt);
        bool ok = g._fail == (i32)0;
        if (ok)
            gParLinGemmRuns = gParLinGemmRuns + (i64)1;
        return ok;
        }

    // swigluGemm's work: as linearGemmT, the gate's and up's blocks of rows
    // through the matrix kernel into two buffers and the activation per
    // block, in one pass over the blocks (ParSwiGLUGemmT). Both weights
    // row-contiguous along k with the same element type.
    static bool swigluGemmT(pointer k, u32 wt, pointer x, i64 yx, pointer wg, i64 jwg,
                            pointer wu, i64 jwu, pointer c, i64 yc, i64 jc, i64 m, i64 n, i64 kk)
        {
        pointer xt = ParGemm._alloc((u64)(kk * m) * (u64)4);
        if (xt == (pointer)0)
            return false;
        ParGemm.fetch(x, wg, c);
        Par.sync(wu);
        ParSwiGLUGemmT* g = new ParSwiGLUGemmT();
        g._k = k; g._x = x; g._xt = xt; g._wg = wg; g._wu = wu; g._c = c; g._wt = wt;
        g._yx = yx; g._jwg = jwg; g._jwu = jwu; g._yc = yc; g._jc = jc;
        g._m = m; g._n = n; g._kk = kk; g._fail = (i32)0;
        g._trans = true;
        if (kk * m < (i64)65536)
            {
            g.lo = (i64)0;
            g.hi = kk;
            g.run();
            }
        else
            Par.runCpuShared((ParChunk*)g, (i64)0, kk);
        g._trans = false;
        g._nb = (i64)64;
        g._blocks = (n + g._nb - (i64)1) / g._nb;
        i64 cap = (i64)ParGemm.workers((u64)m * (u64)n * (u64)kk, (u32)4);
        i64 want = cap > (i64)0 ? cap : (i64)Par.threads();
        g._items = g._blocks < want ? g._blocks : want;
        // the kernel's one-time choices on this thread, before any other
        // thread calls it (as linearGemmT; either product's first run does it)
        if (g._items <= (i64)1 || m * n * kk < (i64)1048576)
            {
            g._items = (i64)1;
            g.lo = (i64)0;
            g.hi = (i64)1;
            g.run();
            }
        else if (gParLinGemmRuns > (i64)0 || gParSwiGluGemmRuns > (i64)0)
            Par.runCpuShared((ParChunk*)g, (i64)0, g._items);
        else
            {
            ParSwiGLUGemmT* h = (ParSwiGLUGemmT*)g.copyChunk();
            h._blocks = (i64)1;
            h._items = (i64)1;
            h.lo = (i64)0;
            h.hi = (i64)1;
            h.run();
            g._fail = h._fail;
            if (g._fail == (i32)0)
                {
                // the rest of the blocks, the first one skipped
                u64 es = wt == (u32)0 ? (u64)4 : (u64)2;
                g._wg = (pointer)((u8*)wg + (u64)(g._nb * jwg) * es);
                g._wu = (pointer)((u8*)wu + (u64)(g._nb * jwu) * es);
                g._c = (pointer)((f32*)c + g._nb * jc);
                g._n = n - g._nb;
                g._blocks = g._blocks - (i64)1;
                if (g._items > g._blocks)
                    g._items = g._blocks;
                if (g._blocks > (i64)0)
                    Par.runCpuShared((ParChunk*)g, (i64)0, g._items);
                }
            }
        ParGemm._release(xt);
        bool ok = g._fail == (i32)0;
        if (ok)
            gParSwiGluGemmRuns = gParSwiGluGemmRuns + (i64)1;
        return ok;
        }
#endif

    // Inference.swigluLinear at 16 rows and more under speed (#2213): x f32
    // [m, k] (rows contiguous, stride yx) with two row-contiguous weights
    // (both kw 1, wt 0 f32, 1 bf16, 2 f16) into out f32 [m, n] (strides yc,
    // jc). On arm64 the two products and the activation
    // run in one pass over the weights' blocks of rows (swigluGemmT), the
    // bits of Inference.linear twice and Inference.swiglu. False where it
    // does not take them (another target, a weight laid out otherwise, an
    // index past 31 bits, no memory, the kernel declining): the caller runs
    // the three calls then, which is exact on every target.
    static bool swigluGemm(u32 wt, pointer x, i64 yx, pointer wg, i64 jwg, pointer wu, i64 jwu,
                           pointer c, i64 yc, i64 jc, i64 m, i64 n, i64 kk)
        {
#if ARCH_arm64 && !OS_ios && !OS_android
        pointer k = (pointer)&_xt_lin_tile_f32;
        i64 lim = (i64)2147483647;
        if (m <= (i64)0 || n <= (i64)0 || kk <= (i64)0 || wt > (u32)2 || m >= lim || n >= lim || kk >= lim
            || yx >= lim || (m - (i64)1) * yx + kk >= lim || kk * n >= lim || kk * m >= lim)
            return false;
        if (!(jwg >= kk && (n - (i64)1) * jwg + kk < lim))
            return false;
        if (!(jwu >= kk && (n - (i64)1) * jwu + kk < lim))
            return false;
        return ParGemm.swigluGemmT(k, wt, x, yx, wg, jwg, wu, jwu, c, yc, jc, m, n, kk);
#else
        return false;
#endif
        }
    }
