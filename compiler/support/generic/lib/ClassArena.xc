// ClassArena.xc — the class-array arena of the 32-bit targets (#636), which
// the compiler imports into a program for a row whose runtime calls out for
// retain and release (wasm32). An element of an array of instances has no
// count of its own: retain and release of a pointer to one find its array
// here, and count that.
//
// The arena is one slice of the ordinary heap, taken the first time a program
// makes an array of instances, so a program that makes none pays nothing.
// Small arrays share slab pages of one size class; a larger one takes a run
// of whole pages. A page map gives, for any address in the slice, the block
// that covers it, in constant time and without a lock. Each block keeps the
// usual 40-byte header, so everything that reads a header sees an ordinary
// array.
//
// The 64-bit runtimes (rt.c, rt-freestanding.c) hold the same design in C.

#if ARCH_wasm32
pointer _xtc_alloc(u32 count, u32 stride, pointer dealloc);
i32 _xt_atomic_cas_i32(pointer slot, i32 expected, i32 desired);
void _xt_atomic_store_i32(pointer slot, i32 v);
void _putc(u8 c);
void _xt_exit(i32 code);

#define XT_CA_PAGE      4096
#define XT_CA_PAGES     1024          // 4 MB
#define XT_CA_SLAB_MAX  2048
#define XT_CA_CLASSES   8             // 16, 32, ... 2048
#define XT_CA_MAP_SLAB  $80000000
#define XT_CA_HDR       40
#define XT_CA_MAGIC     $58544F42     // an array block, as _xtc_alloc writes it

pointer _xtc_classarray_block(pointer p);
bool _xtc_classarray_free(pointer blk);
u32 _xtc_ca_idle_bytes(u32 largest);

u32 gCaLo;          // the slice: [gCaLo, gCaHi), 0 and 0 before the first array
u32 gCaHi;
u32* gCaMap;        // one word a page: 0 free, MAP_SLAB|size, or first page + 1
u32 gCaTop;         // pages handed out from the slice so far
u32 gCaFree[8];     // each size class's free blocks, linked through their first word
u32 gCaRuns;        // free runs of pages: [next, pages] at their start
i32 gCaLock;
u32 gCaLive;        // arrays in the arena now
u32 gCaSliceTotal;  // the heap blocks the slice and the map took, header and all
u32 gCaMapTotal;
// The runtime's retain, release, weak references and dealloc call the lookup
// and the free; nothing in the program does, so the allocator holds their
// addresses here, keeping them exactly as long as it is kept.
pointer gCaKeep[3];

// wasm32's compare-and-swap answers 1 when it swapped (the loader's
// Atomics.compareExchange), so the lock spins while it answers 0.
void _xtc_ca_lock(void)
{
    while (_xt_atomic_cas_i32((pointer)&gCaLock, (i32)0, (i32)1) == (i32)0)
        {
        }
}

void _xtc_ca_unlock(void)
{
    _xt_atomic_store_i32((pointer)&gCaLock, (i32)0);
}

void _xtc_ca_zero(u32 p, u32 n)
{
    u32 e = p + n;
    while (p < e)
        {
        *(u32*)(pointer)p = (u32)0;
        p = p + (u32)4;
        }
}

// The slice and its map, once.
bool _xtc_ca_reserve(void)
{
    if (gCaLo != (u32)0)
        return true;
    pointer m = _xtc_alloc((u32)XT_CA_PAGES, (u32)4, (pointer)0);
    if (m == (pointer)0)
        return false;
    // One page more than the slice, to start it on a page boundary.
    pointer s = _xtc_alloc((u32)1, (u32)(XT_CA_PAGES * XT_CA_PAGE + XT_CA_PAGE), (pointer)0);
    if (s == (pointer)0)
        return false;
    // The masks are written out at 32 bits: `~` of a narrow literal is narrow.
    u32 lo = ((u32)s + (u32)(XT_CA_PAGE - 1)) & (u32)$FFFFF000;
    gCaMap = (u32*)m;
    gCaKeep[0] = (pointer)&_xtc_classarray_block;
    gCaKeep[1] = (pointer)&_xtc_classarray_free;
    gCaKeep[2] = (pointer)&_xtc_ca_idle_bytes;
    gCaMapTotal = *(u32*)(pointer)((u32)m - (u32)8);     // the header's size word
    gCaSliceTotal = *(u32*)(pointer)((u32)s - (u32)8);
    gCaHi = lo + (u32)(XT_CA_PAGES * XT_CA_PAGE);
    gCaLo = lo;
    return true;
}

u32 _xtc_ca_class(u32 size)
{
    u32 c = (u32)0;
    u32 s = (u32)16;
    while (s < size)
        {
        s = s + s;
        c = c + (u32)1;
        }
    return c;
}

// n whole pages: a free run first, else fresh pages from the slice.
u32 _xtc_ca_pages(u32 n)
{
    u32 prev = (u32)0;
    u32 r = gCaRuns;
    while (r != (u32)0)
        {
        u32 have = *(u32*)(pointer)(r + (u32)4);
        u32 next = *(u32*)(pointer)r;
        if (have >= n)
            {
            if (have > n)
                {
                u32 rest = r + n * (u32)XT_CA_PAGE;
                *(u32*)(pointer)rest = next;
                *(u32*)(pointer)(rest + (u32)4) = have - n;
                next = rest;
                }
            if (prev == (u32)0)
                gCaRuns = next;
            else
                *(u32*)(pointer)prev = next;
            _xtc_ca_zero(r, n * (u32)XT_CA_PAGE);
            return r;
            }
        prev = r;
        r = next;
        }
    if (gCaTop + n > (u32)XT_CA_PAGES)
        return (u32)0;
    u32 p = gCaLo + gCaTop * (u32)XT_CA_PAGE;
    gCaTop = gCaTop + n;
    return p;
}

// count elements of stride bytes, with the 40-byte header, in the arena.
pointer _xtc_alloc_classarray(u32 count, u32 stride, pointer dealloc)
{
    u32 b = count * stride;
    if (b < (u32)16)
        b = (u32)16;
    u32 need = b + (u32)XT_CA_HDR;
    u32 r = (u32)0;
    _xtc_ca_lock();
    if (_xtc_ca_reserve())
        {
        if (need <= (u32)XT_CA_SLAB_MAX)
            {
            u32 c = _xtc_ca_class(need);
            u32 sz = (u32)16 << c;
            r = gCaFree[c];
            if (r != (u32)0)
                {
                gCaFree[c] = *(u32*)(pointer)r;
                _xtc_ca_zero(r, sz);
                }
            else
                {
                u32 pg = _xtc_ca_pages((u32)1);
                if (pg != (u32)0)
                    {
                    gCaMap[(pg - gCaLo) / (u32)XT_CA_PAGE] = (u32)XT_CA_MAP_SLAB | sz;
                    // The page's other blocks go on the free list.
                    u32 q = pg + sz;
                    while (q + sz <= pg + (u32)XT_CA_PAGE)
                        {
                        *(u32*)(pointer)q = gCaFree[c];
                        gCaFree[c] = q;
                        q = q + sz;
                        }
                    r = pg;
                    }
                }
            }
        else
            {
            u32 n = (need + (u32)(XT_CA_PAGE - 1)) / (u32)XT_CA_PAGE;
            r = _xtc_ca_pages(n);
            if (r != (u32)0)
                {
                u32 first = (r - gCaLo) / (u32)XT_CA_PAGE;
                for (u32 i = (u32)0; i < n; i = i + (u32)1)
                    gCaMap[first + i] = first + (u32)1;
                }
            }
        }
    if (r != (u32)0)
        gCaLive = gCaLive + (u32)1;
    _xtc_ca_unlock();
    if (r == (u32)0)
        {
        // An ordinary array would not do: a pointer to one of its elements
        // could not find it, and would count the wrong word.
        u8* m = "xcc: the class-array arena is full (4 MB of arrays of instances)\n";
        for (u32 i = (u32)0; m[i] != (u8)0; i = i + (u32)1)
            _putc(m[i]);
        _xt_exit((i32)134);
        }
    *(u32*)(pointer)r = (u32)XT_CA_MAGIC;
    *(u32*)(pointer)(r + (u32)4) = stride;
    *(u32*)(pointer)(r + (u32)12) = count;
    *(pointer*)(pointer)(r + (u32)20) = dealloc;
    *(u32*)(pointer)(r + (u32)28) = (u32)0;
    *(u32*)(pointer)(r + (u32)32) = need;
    *(u32*)(pointer)(r + (u32)36) = (u32)1;
    return (pointer)(r + (u32)XT_CA_HDR);
}

// The start (payload) of the class array p points into, or null: retain,
// release and weak references go there.
pointer _xtc_classarray_block(pointer p)
{
    u32 a = (u32)p;
    if (a - gCaLo >= gCaHi - gCaLo)
        return (pointer)0;
    u32 pg = (a - gCaLo) / (u32)XT_CA_PAGE;
    u32 e = gCaMap[pg];
    if (e == (u32)0)
        return (pointer)0;
    u32 blk;
    if ((e & (u32)XT_CA_MAP_SLAB) != (u32)0)
        {
        u32 sz = e & (u32)$7FFFFFFF;
        u32 base = gCaLo + pg * (u32)XT_CA_PAGE;
        blk = base + ((a - base) / sz) * sz;
        }
    else
        blk = gCaLo + (e - (u32)1) * (u32)XT_CA_PAGE;
    return (pointer)(blk + (u32)XT_CA_HDR);
}

// Frees blk (a block's header) back to the arena, and says whether it was one.
bool _xtc_classarray_free(pointer blk)
{
    u32 b = (u32)blk;
    if (b - gCaLo >= gCaHi - gCaLo)
        return false;
    _xtc_ca_lock();
    u32 pg = (b - gCaLo) / (u32)XT_CA_PAGE;
    u32 e = gCaMap[pg];
    if ((e & (u32)XT_CA_MAP_SLAB) != (u32)0)
        {
        u32 c = _xtc_ca_class(e & (u32)$7FFFFFFF);
        *(u32*)(pointer)b = gCaFree[c];
        gCaFree[c] = b;
        }
    else
        {
        u32 n = (u32)1;
        while (pg + n < gCaTop && gCaMap[pg + n] == e)
            n = n + (u32)1;
        for (u32 i = (u32)0; i < n; i = i + (u32)1)
            gCaMap[pg + i] = (u32)0;
        *(u32*)(pointer)b = gCaRuns;
        *(u32*)(pointer)(b + (u32)4) = n;
        gCaRuns = b;
        }
    gCaLive = gCaLive - (u32)1;
    _xtc_ca_unlock();
    return true;
}

// The heap's free-space figures (Heap.size, Heap.largest): an arena holding no
// array could be given back, so its two blocks count as free. largest asks for
// the larger block alone.
u32 _xtc_ca_idle_bytes(u32 largest)
{
    if (gCaLo == (u32)0 || gCaLive != (u32)0)
        return (u32)0;
    if (largest != (u32)0)
        return gCaSliceTotal;
    return gCaSliceTotal + gCaMapTotal;
}
#endif
