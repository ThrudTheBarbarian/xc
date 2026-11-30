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
        u32 m = (u32)(mn & (u64)4294967295);
        u32 n = (u32)(mn >> (u64)32);
        if ((u64)m * (u64)n * (u64)kk < (vec ? (u64)524288 : ParGemm.threshold()))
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
        if (_tt0 == (pointer)0 && _tt1 == (pointer)0 && _tt2 == (pointer)0 && _tt3 == (pointer)0)
            return false;
        pointer f = ParGemm.tensorTileOf(proto.parName());
        if (f == (pointer)0)
            return false;
        ParMMDesc* d = ParGemmGpu.descOf(proto.gpuSource());
        if (d == (ParMMDesc*)0)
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
#if ARCH_arm64
        // arm64's tile functions for accuracy are the exact loops.
        bool vec = f == _tt0 || f == _tt1;
#else
        bool vec = false;
#endif
        return ParGemm.tensorProduct(f, d._esz, a, b, c, &v[0], lo, hi,
                                     (ParDevice.oneThread(proto) ? (u32)1 : (u32)0) | (vec ? (u32)2 : (u32)0));
        }

    // Elements of `esz` bytes: dst[i * w + j] = src[o + i * y + j * x] for
    // rows i < rows and columns j < cols.
    static void gather(pointer dst, pointer src, u64 esz, i64 o, i64 y, i64 x, i64 rows, i64 cols)
        {
        for (i64 i = (i64)0; i < rows; i = i + (i64)1)
            for (i64 j = (i64)0; j < cols; j = j + (i64)1)
                {
                u64 at = (u64)(o + i * y + j * x) * esz;
                u64 to = (u64)(i * cols + j) * esz;
                if (esz == (u64)8)
                    *(u64*)((u8*)dst + to) = *(u64*)((u8*)src + at);
                else
                    *(u32*)((u8*)dst + to) = *(u32*)((u8*)src + at);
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
            ta = malloc((u64)(rows * kk) * e);
            if (ta == (pointer)0)
                return false;
            ParGemm.gather(ta, a, e, v[3] + r0 * v[4], v[4], v[5], rows, kk);
            pa = ta;
            lda = kk;
            }
        pointer pb = (pointer)((u8*)b + (u64)v[6] * e);
        i64 ldb = v[7];
        pointer tb = (pointer)0;
        if (v[8] != (i64)1 && kk > (i64)0)
            {
            tb = malloc((u64)(kk * w) * e);
            if (tb == (pointer)0)
                {
                if (ta != (pointer)0)
                    free(ta);
                return false;
                }
            ParGemm.gather(tb, b, e, v[6], v[7], v[8], kk, w);
            pb = tb;
            ldb = w;
            }
        pointer pc = (pointer)((u8*)c + (u64)(v[9] + r0 * v[10]) * e);
        i64 ldc = v[10];
        pointer tc = (pointer)0;
        if (v[11] != (i64)1)
            {
            tc = malloc((u64)(rows * w) * e);
            if (tc == (pointer)0)
                {
                if (ta != (pointer)0)
                    free(ta);
                if (tb != (pointer)0)
                    free(tb);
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
            free(tc);
            }
        if (ta != (pointer)0)
            free(ta);
        if (tb != (pointer)0)
            free(tb);
        return true;
        }
#endif
    }
