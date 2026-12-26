// UXLibc.xc — the handful of libc calls the toolkit needs.
//
// Its own file so that a leaf like UXString does not have to #import the whole AES to
// get malloc.  That matters for more than tidiness: UXGeometry and UXString are PURE
// LOGIC, and keeping them free of <GEM> is what lets them be tested on the HOST — which
// is the only verification available while gemd is mid-build.
#if ARCH_wasm32
// wasm32 has NO libc: the one heap is the module's own coalescing free-list
// allocator (XTWasmBackend emitRuntimeInto), and a bodyless
// declaration binds to the generated runtime exactly as Heap.xc's
// _xtc_heap_* introspection does.  So libc's four are shims: stride 1 with a
// null dealloc descriptor is malloc-shaped (the payload arrives ZEROED, so
// calloc is the same call), _xtc_dealloc on a descriptorless block is free,
// and realloc learns the old block's usable length from the allocator's own
// header (ux_usable).  The refcount is 1 at birth and never touched — these blocks
// travel as `pointer`, never through ARC.
pointer _xtc_alloc(u32 count, u32 stride, u32 dealloc);
void _xtc_dealloc(pointer p);

pointer malloc(u32 n)
    {
    return _xtc_alloc(n, (u32)1, (u32)0);
    }
pointer calloc(u32 nmemb, u32 size)
    {
    return _xtc_alloc(nmemb, size, (u32)0);
    }
void free(pointer p)
    {
    if (p != (pointer)0)
        {
        _xtc_dealloc(p);
        }
    }
// How many bytes a block of malloc's holds.  The generated allocator (__xtc_hdr in the wasm32
// back end) puts a 40-byte header before the payload and the block's total size in its word at
// header+32, 8 bytes below the payload.  run_web_realloc.sh checks this against the compiler: the
// offsets read before were an older layout's and copied about 64 KB whatever the block's size.
u32 ux_usable(pointer p)
    {
    return ((u32*)((u8*)p - (u32)8))[0] - (u32)40;
    }
pointer realloc(pointer p, u32 n)
    {
    if (p == (pointer)0)
        {
        return _xtc_alloc(n, (u32)1, (u32)0);
        }
    u8* base = (u8*)p;
    u32 usable = ux_usable(p);
    pointer np = _xtc_alloc(n, (u32)1, (u32)0);
    u8* d = (u8*)np;
    u32 m = usable < n ? usable : n;
    for (u32 i = (u32)0; i < m; i = i + (u32)1)
        {
        d[i] = base[i];
        }
    _xtc_dealloc(p);
    return np;
    }
#elif ARCH_armv7
// 32-bit ARM (GEM/XTOS): C's size_t is 32 bits.
pointer malloc(u32 n);
pointer calloc(u32 nmemb, u32 size);
pointer realloc(pointer p, u32 n);
void free(pointer p);
#else
// size_t is 64 bits on every other target, and the par runtime (which --par-style=auto imports
// into a unit with a liftable loop) declares malloc and calloc so; the spellings must agree.
pointer malloc(u64 n);
pointer calloc(u64 nmemb, u64 size);
pointer realloc(pointer p, u64 n);
void free(pointer p);
#endif
