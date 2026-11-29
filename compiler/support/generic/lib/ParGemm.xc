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

// A matrix kernel's signature (the comment at the top).
typedef bool ParGemmKernel(pointer a, pointer b, pointer c, u64 mn, u32 kk, u32 lda, u32 ldb, u32 ldc);
pointer malloc(u64 n);
void free(pointer p);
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
#if ARCH_x86_64 && OS_linux
i32 open(u8* path, i32 flags);
i32 read(i32 fd, u8* buf, i32 len);
i32 close(i32 fd);
#endif

class ParGemm : ParChunk
    {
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
    static u32 unit(void)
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

    // Products below this many multiply-adds are one call: there, the tiles'
    // start costs more than the threads save: about 320^3 on SME, 128^3 on
    // x86-64, 80^3 on NEON.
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
                _pk = malloc((u64)_kk * (u64)ParGemm.stride(_tn, _esz) * e);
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
            free(_pk);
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

    // The product C = A * B over M x N x K, as the kernel at `k` computes it,
    // in tiles; false when the nest must run instead. esz: bytes per element.
    static bool drive(pointer k, pointer a, pointer b, pointer c, u64 mn, u32 kk, u32 lda, u32 ldb, u32 ldc, u32 esz)
        {
        u32 m = (u32)(mn & (u64)4294967295);
        u32 n = (u32)(mn >> (u64)32);
        if ((u64)m * (u64)n * (u64)kk < ParGemm.threshold())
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
        i64 cap = (i64)ParGemm.workers((u64)m * (u64)n * (u64)kk, esz);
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
        g._pack = ParGemm.packs(ldb, esz);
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
        Par.run((ParChunk*)g, (i64)0, g._items);
        g.unpack();
        return g._fail == (i32)0;
        }
    }
