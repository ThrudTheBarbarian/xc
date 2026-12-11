// ClassArena.xc — the class-array arena of the 32-bit targets (#636), which
// the compiler imports into a program for a row whose runtime calls out for
// retain and release (wasm32), and on the Atari ST into a program that takes
// a pointer into a heap array of instances (m68k: its inline retain and
// release send a pointer inside the arena's range out of line). An element
// of an array of instances has no
// count of its own: retain and release of a pointer to one find its array
// here, and count that.
//
// The arena is a few slices of the ordinary heap: the first is taken the
// first time a program makes an array of instances, so a program that makes
// none pays nothing, and another is taken whenever an array does not fit
// (4 MB at least, or the array's own size), so the arena has no limit of its
// own. Small arrays share slab pages of one size class; a larger one takes a
// run of whole pages. Each slice's page map gives, for any address in it, the
// block that covers it, in constant time and without a lock. Each block keeps
// the usual 40-byte header, so everything that reads a header sees an ordinary
// array.
//
// The 64-bit runtimes (rt.c, rt-freestanding.c) hold the same design in C,
// over one reserved range.

#if ARCH_wasm32 || ARCH_m68k
// As every other declaration of it on wasm32 (UXLibc.xc): the dealloc is a
// function-table index there, so a u32. One program may import both, and a C
// function has one signature.
pointer _xtc_alloc(u32 count, u32 stride, u32 dealloc);
void _putc(u8 c);
void _xt_exit(i32 code);
#if ARCH_wasm32
i32 _xt_atomic_cas_i32(pointer slot, i32 expected, i32 desired);
void _xt_atomic_store_i32(pointer slot, i32 v);
#define XT_CA_PAGES     1024          // a slice's least size: 4 MB
#define XT_CA_HDR       40
#define XT_CA_MAGIC     $58544F42     // an array block, as _xtc_alloc writes it
#else
// The back end's GEMDOS Malloc, answering 0 when there is no room, where
// _xtc_alloc stops the program.
pointer __xtc_ca_malloc(u32 n);
// An ST has a few MB in all, so a slice is 256 KB at least. The header is
// _xtc_alloc's 14 bytes: [count:2][elemSize:2][dealloc:4][weak_head:4][refcount:2].
#define XT_CA_PAGES     64
#define XT_CA_HDR       14
#endif

#define XT_CA_PAGE      4096
#define XT_CA_SLICES    16
#define XT_CA_SLAB_MAX  2048
#define XT_CA_MAP_SLAB  $80000000

pointer _xtc_classarray_block(pointer p);
bool _xtc_classarray_free(pointer blk);
u32 _xtc_ca_idle_bytes(u32 largest);

// The slices: [gCaLo[s], gCaLo[s] + gCaSpan[s]), each with its own page map.
u32 gCaLo[16];
u32 gCaSpan[16];
u32* gCaMap[16];      // one word a page: 0 free, MAP_SLAB|size, or first page + 1
u32 gCaTop[16];       // pages handed out from the slice so far
u32 gCaTotal[16];     // the heap blocks the slice and its map took, header and all
u32 gCaSliceT[16];    // the slice's block alone
u32 gCaN;             // slices taken
u32 gCaFree[8];       // each size class's free blocks, linked through their first word
u32 gCaRuns;          // free runs of pages: [next, pages] at their start
i32 gCaLock;
u32 gCaLive;          // arrays in the arena now
#if ARCH_m68k
// The range covering every slice, [_xtc_ca_lo, _xtc_ca_lo + _xtc_ca_span),
// which the inline retain and release test (one subtract and one compare); an
// empty range until the first slice. The ST runs one thread, so the two words
// cannot be read half-updated.
u32 _xtc_ca_lo;
u32 _xtc_ca_span;
#endif
// The runtime's retain, release, weak references, dealloc and heap figures
// call these; nothing in the program does, so the allocator holds their
// addresses here, keeping them exactly as long as it is kept.
pointer gCaKeep[3];

// wasm32's compare-and-swap answers 1 when it swapped (the loader's
// Atomics.compareExchange), so the lock spins while it answers 0. The ST has
// one thread and needs none.
void _xtc_ca_lock(void)
{
#if ARCH_wasm32
    while (_xt_atomic_cas_i32((pointer)&gCaLock, (i32)0, (i32)1) == (i32)0)
        {
        }
#endif
}

void _xtc_ca_unlock(void)
{
#if ARCH_wasm32
    _xt_atomic_store_i32((pointer)&gCaLock, (i32)0);
#endif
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

// The slice holding address a, or XT_CA_SLICES for none.
u32 _xtc_ca_slice(u32 a)
{
    for (u32 s = (u32)0; s < gCaN; s = s + (u32)1)
        if (a - gCaLo[s] < gCaSpan[s])
            return s;
    return (u32)XT_CA_SLICES;
}

// A new slice of at least `pages` pages (XT_CA_PAGES at least), or
// XT_CA_SLICES when there is no room for one.
u32 _xtc_ca_grow(u32 pages)
{
    if (gCaN >= (u32)XT_CA_SLICES)
        return (u32)XT_CA_SLICES;
    if (pages < (u32)XT_CA_PAGES)
        pages = (u32)XT_CA_PAGES;
#if ARCH_m68k
    // The slice first: if the heap has room for it, it has room for its map.
    // Malloc does not clear, and fresh pages are taken as zero.
    pointer sl = __xtc_ca_malloc(pages * (u32)XT_CA_PAGE + (u32)XT_CA_PAGE);
    if (sl == (pointer)0)
        return (u32)XT_CA_SLICES;
    pointer m = __xtc_ca_malloc(pages * (u32)4);
    if (m == (pointer)0)
        return (u32)XT_CA_SLICES;
    _xtc_ca_zero((u32)m, pages * (u32)4);
    _xtc_ca_zero((u32)sl, pages * (u32)XT_CA_PAGE + (u32)XT_CA_PAGE);
#else
    pointer m = _xtc_alloc(pages, (u32)4, (u32)0);
    if (m == (pointer)0)
        return (u32)XT_CA_SLICES;
    // One page more than the slice, to start it on a page boundary.
    pointer sl = _xtc_alloc((u32)1, pages * (u32)XT_CA_PAGE + (u32)XT_CA_PAGE, (u32)0);
    if (sl == (pointer)0)
        return (u32)XT_CA_SLICES;
#endif
    u32 s = gCaN;
    // The masks are written out at 32 bits: `~` of a narrow literal is narrow.
    gCaLo[s] = ((u32)sl + (u32)(XT_CA_PAGE - 1)) & (u32)$FFFFF000;
    gCaSpan[s] = pages * (u32)XT_CA_PAGE;
    gCaMap[s] = (u32*)m;
    gCaTop[s] = (u32)0;
#if ARCH_wasm32
    // The headers' size words: what the heap figures count back as free.
    gCaSliceT[s] = *(u32*)(pointer)((u32)sl - (u32)8);
    gCaTotal[s] = *(u32*)(pointer)((u32)m - (u32)8) + gCaSliceT[s];
#endif
    gCaKeep[0] = (pointer)&_xtc_classarray_block;
    gCaKeep[1] = (pointer)&_xtc_classarray_free;
#if ARCH_wasm32
    gCaKeep[2] = (pointer)&_xtc_ca_idle_bytes;
#endif
    gCaN = s + (u32)1;
#if ARCH_m68k
    // The range the inline test reads: from the lowest slice to the end of
    // the highest. An ordinary object between two slices falls inside it, and
    // the out-of-line retain and release count it as the inline code would.
    u32 lo = gCaLo[0];
    u32 hi = gCaLo[0] + gCaSpan[0];
    for (u32 t = (u32)1; t < gCaN; t = t + (u32)1)
        {
        if (gCaLo[t] < lo)
            lo = gCaLo[t];
        if (gCaLo[t] + gCaSpan[t] > hi)
            hi = gCaLo[t] + gCaSpan[t];
        }
    _xtc_ca_lo = lo;
    _xtc_ca_span = hi - lo;
#endif
    return s;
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

// n whole pages: a free run first, else fresh pages from a slice with room,
// else a new slice; 0 when the heap has no room for one.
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
    for (u32 s = (u32)0; s < gCaN; s = s + (u32)1)
        if (gCaTop[s] + n <= gCaSpan[s] / (u32)XT_CA_PAGE)
            {
            u32 p = gCaLo[s] + gCaTop[s] * (u32)XT_CA_PAGE;
            gCaTop[s] = gCaTop[s] + n;
            return p;
            }
    u32 g = _xtc_ca_grow(n);
    if (g == (u32)XT_CA_SLICES)
        return (u32)0;
    gCaTop[g] = n;
    return gCaLo[g];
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
                u32 s = _xtc_ca_slice(pg);
                gCaMap[s][(pg - gCaLo[s]) / (u32)XT_CA_PAGE] = (u32)XT_CA_MAP_SLAB | sz;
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
            u32 s = _xtc_ca_slice(r);
            u32 first = (r - gCaLo[s]) / (u32)XT_CA_PAGE;
            for (u32 i = (u32)0; i < n; i = i + (u32)1)
                gCaMap[s][first + i] = first + (u32)1;
            }
        }
    if (r != (u32)0)
        gCaLive = gCaLive + (u32)1;
    _xtc_ca_unlock();
    // No room for another slice: an ordinary array, which works as any does;
    // only a pointer to one of its elements is refused (_xtc_ca_elem_check).
    if (r == (u32)0)
        return _xtc_alloc(count, stride, (u32)dealloc);
#if ARCH_m68k
    // _xtc_alloc's 14-byte header, the counts at 16 bits as it writes them.
    *(u16*)(pointer)r = (u16)count;
    *(u16*)(pointer)(r + (u32)2) = (u16)stride;
    *(pointer*)(pointer)(r + (u32)4) = dealloc;
    *(u32*)(pointer)(r + (u32)8) = (u32)0;
    *(u16*)(pointer)(r + (u32)12) = (u16)1;
    return (pointer)(r + (u32)XT_CA_HDR);
#else
    *(u32*)(pointer)r = (u32)XT_CA_MAGIC;
    *(u32*)(pointer)(r + (u32)4) = stride;
    *(u32*)(pointer)(r + (u32)12) = count;
    *(pointer*)(pointer)(r + (u32)20) = dealloc;
    *(u32*)(pointer)(r + (u32)28) = (u32)0;
    *(u32*)(pointer)(r + (u32)32) = need;
    *(u32*)(pointer)(r + (u32)36) = (u32)1;
    return (pointer)(r + (u32)XT_CA_HDR);
#endif
}

// The start (payload) of the class array p points into, or null: retain,
// release and weak references go there.
pointer _xtc_classarray_block(pointer p)
{
    u32 a = (u32)p;
    u32 s = _xtc_ca_slice(a);
    if (s == (u32)XT_CA_SLICES)
        return (pointer)0;
    u32 pg = (a - gCaLo[s]) / (u32)XT_CA_PAGE;
    u32 e = gCaMap[s][pg];
    if (e == (u32)0)
        return (pointer)0;
    u32 blk;
    if ((e & (u32)XT_CA_MAP_SLAB) != (u32)0)
        {
        u32 sz = e & (u32)$7FFFFFFF;
        u32 base = gCaLo[s] + pg * (u32)XT_CA_PAGE;
        blk = base + ((a - base) / sz) * sz;
        }
    else
        blk = gCaLo[s] + (e - (u32)1) * (u32)XT_CA_PAGE;
    return (pointer)(blk + (u32)XT_CA_HDR);
}

// Before `&arr[i]` of an array of instances: the array must be in the arena,
// or a pointer to its element would count the wrong word.
void _xtc_ca_elem_check(pointer arr)
{
    if (arr == (pointer)0 || _xtc_classarray_block(arr) != (pointer)0)
        return;
    u8* m = "xcc: a pointer into this array of instances is not supported: the array is larger than the class-array arena\n";
    for (u32 i = (u32)0; m[i] != (u8)0; i = i + (u32)1)
        _putc(m[i]);
    _xt_exit((i32)134);
}

// Frees blk (a block's header) back to the arena, and says whether it was one.
bool _xtc_classarray_free(pointer blk)
{
    u32 b = (u32)blk;
    u32 s = _xtc_ca_slice(b);
    if (s == (u32)XT_CA_SLICES)
        return false;
    _xtc_ca_lock();
    u32 pg = (b - gCaLo[s]) / (u32)XT_CA_PAGE;
    u32 e = gCaMap[s][pg];
    if ((e & (u32)XT_CA_MAP_SLAB) != (u32)0)
        {
        u32 c = _xtc_ca_class(e & (u32)$7FFFFFFF);
        *(u32*)(pointer)b = gCaFree[c];
        gCaFree[c] = b;
        }
    else
        {
        u32 n = (u32)1;
        while (pg + n < gCaTop[s] && gCaMap[s][pg + n] == e)
            n = n + (u32)1;
        for (u32 i = (u32)0; i < n; i = i + (u32)1)
            gCaMap[s][pg + i] = (u32)0;
        *(u32*)(pointer)b = gCaRuns;
        *(u32*)(pointer)(b + (u32)4) = n;
        gCaRuns = b;
        }
    gCaLive = gCaLive - (u32)1;
    _xtc_ca_unlock();
    return true;
}

#if ARCH_wasm32
// The heap's free-space figures (Heap.size, Heap.largest): an arena holding no
// array could be given back, so its blocks count as free. largest asks for the
// largest block alone.
u32 _xtc_ca_idle_bytes(u32 largest)
{
    if (gCaN == (u32)0 || gCaLive != (u32)0)
        return (u32)0;
    u32 sum = (u32)0;
    u32 big = (u32)0;
    for (u32 s = (u32)0; s < gCaN; s = s + (u32)1)
        {
        sum = sum + gCaTotal[s];
        if (gCaSliceT[s] > big)
            big = gCaSliceT[s];
        }
    return largest != (u32)0 ? big : sum;
}
#endif
#endif
