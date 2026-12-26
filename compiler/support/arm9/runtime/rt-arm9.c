// xcc runtime library.
//
// Copyright (C) 2026 ThrudTheBarbarian@compile-xc.org
//
// This file is part of the xcc runtime library: the code that is combined
// with a program when xcc compiles it. It is free software; you can
// redistribute it and/or modify it under the terms of the GNU General Public
// License as published by the Free Software Foundation, either version 3 of
// the License, or (at your option) any later version.
//
// Under Section 7 of GPL version 3, you are granted additional permissions
// described in the GCC Runtime Library Exception, version 3.1, as published
// by the Free Software Foundation -- see COPYING.RUNTIME in this directory's
// parent.
//
// The effect of that exception is the point: a program compiled by xcc
// contains parts of this file, and the exception is what leaves that program
// under whatever licence its author chooses, including a proprietary one.
//
// This file is distributed in the hope that it will be useful, but WITHOUT
// ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or
// FITNESS FOR A PARTICULAR PURPOSE.

// rt-arm9.c — the SOURCE of support/arm9/runtime/rtgen-arm9.s.
//
// Compiled to assembly ONCE and the assembly checked in, so a build needs no C
// compiler: exactly the arrangement rtgen-linux.s has on x86-64. Regenerate with
//   arm-none-eabi-gcc -mcpu=cortex-a9 -mfloat-abi=softfp -mfpu=vfpv3 -O2 -fPIC \
//       -S -o support/arm9/runtime/rtgen-arm9.s <this file>
// and check the result in. The program entry `main` is in rtmain-arm9.c, linked
// into a program only.
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

uint16_t _xtc_count(void* o)
    {
    return (uint16_t)*(uint32_t*)((uint8_t*)o - 16);
    }

void* _xtc_alloc(unsigned long count, unsigned long stride, void (*dealloc)(void*))
    {
    /* A count of 0 stays 0, so freeing `new C[0]` runs no dealloc (bug 472). */
    /* A size past 32 bits stops the program instead of wrapping to a small
       block (#1582). */
    if (stride != 0 && count > 0xFFFFFFFFUL / stride)
        {
        fprintf(stderr, "xcc: new: %lu elements of %lu bytes is past 4 GB\n", count, stride);
        abort();
        }
    unsigned long b = count * stride;
    if (b < 256)
        b = 256;
    uint8_t* p = (uint8_t*)calloc(1, b + 24);
    if (!p)
        {
        fprintf(stderr, "xcc: out of memory (%lu x %lu bytes)\n", count, stride);
        abort();
        }
    *(uint32_t*)(p + 0) = 0x58544F42U;
    *(uint32_t*)(p + 4) = (uint32_t)stride;
    *(uint32_t*)(p + 8) = (uint32_t)count;
    *(void (**)(void*))(p + 12) = dealloc;
    *(void**)(p + 16) = 0;
    *(uint16_t*)(p + 22) = 1;
    return p + 24;
    }

/* A heap array's element-dealloc slot, read and set (#1605): how a library
   makes an array whose elements are wiped when it is freed (Memory.xc's
   secret arrays), without reading the header itself. As rt.c's. */
void* _xtc_dealloc_get(void* p)
    {
    return *(void**)((uint8_t*)p - 24 + 12);
    }

void _xtc_dealloc_set(void* p, void (*fn)(void*))
    {
    *(void (**)(void*))((uint8_t*)p - 24 + 12) = fn;
    }

/* A block's usable size in bytes (#1957): its count times its element size.
   As rt.c's. */
unsigned long _xtc_alloc_usable(void* p)
    {
    return (unsigned long)*(uint32_t*)((uint8_t*)p - 24 + 8) * *(uint32_t*)((uint8_t*)p - 24 + 4);
    }

/* The class-array arena (#636): `new C[n]` of a class comes from here, so a
   pointer to one of its elements finds the array and counts it. arm9 has no
   MMU to reserve address space with: the arena is a few slices of the heap,
   the first taken the first time a program makes an array of instances, and
   another whenever an array does not fit (1 MB at least, or the array's own
   size), so it has no limit of its own. Small arrays share slab pages of one
   size class, a larger one takes a run of whole pages, and each slice's page
   map gives the block covering any address in O(1).
   The inline retain and release test the one range [lo, lo + span) that
   covers every slice, after their small-pointer test, and send a pointer
   inside it here. An ordinary object that lies between two slices comes here
   too, and is counted as the inline code would. The range is published as a
   pointer to an immutable pair: a growth writes a new pair, then the pointer,
   so a reader (which loads the pair through the pointer, an ordered address
   dependency) never sees one word old and the other new. As rt.c, in this
   target's 24-byte header. */
#define XT_CA_PAGE      4096u
#define XT_CA_PAGES     256u              /* a slice's least size: 1 MB */
#define XT_CA_SLICES    16
#define XT_CA_SLAB_MAX  2048u
#define XT_CA_MAP_SLAB  0x80000000u
static uint32_t xt_ca_pairs[XT_CA_SLICES + 1][2];   /* [0] the empty range */
/* Hidden, as the back end's own globals are: the program's references to it
   relocate as R_ARM_RELATIVE, which the loader applies itself. */
__attribute__((visibility("hidden"))) uint32_t* _xtc_ca_rangep = xt_ca_pairs[0];
static uint32_t xt_ca_lo[XT_CA_SLICES], xt_ca_span[XT_CA_SLICES], xt_ca_top[XT_CA_SLICES];
static uint32_t* xt_ca_map[XT_CA_SLICES];   /* 0 free, MAP_SLAB|size, or first page + 1 */
static int xt_ca_n;
static uint8_t* xt_ca_free[8];             /* 16 .. 2048 */
static uint8_t* xt_ca_runs;                /* [next, pages] at each free run's start */
static int xt_ca_lock;
static void xt_ca_take(void)
    {
    while (__atomic_exchange_n(&xt_ca_lock, 1, __ATOMIC_ACQUIRE))
        ;
    }
static void xt_ca_give(void)
    {
    __atomic_store_n(&xt_ca_lock, 0, __ATOMIC_RELEASE);
    }
/* The slice holding a, or XT_CA_SLICES. */
static int xt_ca_slice(uint32_t a)
    {
    int n = __atomic_load_n(&xt_ca_n, __ATOMIC_ACQUIRE);
    for (int s = 0; s < n; s++)
        if (a - xt_ca_lo[s] < xt_ca_span[s])
            return s;
    return XT_CA_SLICES;
    }
/* A new slice of at least `pages` pages, and the range widened over it. */
static int xt_ca_grow(uint32_t pages)
    {
    if (xt_ca_n >= XT_CA_SLICES)
        return XT_CA_SLICES;
    if (pages < XT_CA_PAGES)
        pages = XT_CA_PAGES;
    uint32_t* m = (uint32_t*)calloc(pages, sizeof(uint32_t));
    uint8_t* sl = (uint8_t*)calloc(1, pages * XT_CA_PAGE + XT_CA_PAGE);
    if (!m || !sl)
        {
        free(m);
        free(sl);
        return XT_CA_SLICES;
        }
    int s = xt_ca_n;
    xt_ca_lo[s] = ((uint32_t)sl + XT_CA_PAGE - 1u) & ~(XT_CA_PAGE - 1u);
    xt_ca_span[s] = pages * XT_CA_PAGE;
    xt_ca_map[s] = m;
    xt_ca_top[s] = 0;
    uint32_t lo = xt_ca_lo[s], hi = xt_ca_lo[s] + xt_ca_span[s];
    for (int t = 0; t < s; t++)
        {
        if (xt_ca_lo[t] < lo)
            lo = xt_ca_lo[t];
        if (xt_ca_lo[t] + xt_ca_span[t] > hi)
            hi = xt_ca_lo[t] + xt_ca_span[t];
        }
    volatile uint32_t* pr = xt_ca_pairs[s + 1];
    pr[0] = lo;
    pr[1] = hi - lo;
    __atomic_store_n(&xt_ca_n, s + 1, __ATOMIC_RELEASE);
    __atomic_store_n(&_xtc_ca_rangep, xt_ca_pairs[s + 1], __ATOMIC_RELEASE);
    return s;
    }
static int xt_ca_class(uint32_t size)
    {
    int c = 0;
    for (uint32_t s = 16u; s < size; s += s)
        c++;
    return c;
    }
static uint8_t* xt_ca_pages(uint32_t n)
    {
    uint8_t** pp = &xt_ca_runs;
    while (*pp)
        {
        uint8_t* r = *pp;
        uint32_t have = ((uint32_t*)r)[1];
        if (have >= n)
            {
            uint8_t* next = *(uint8_t**)r;
            if (have > n)
                {
                uint8_t* rest = r + n * XT_CA_PAGE;
                /* volatile: merged, gcc makes an stm the in-house assembler does not take */
                *(uint8_t* volatile*)rest = next;
                ((volatile uint32_t*)rest)[1] = have - n;
                next = rest;
                }
            *pp = next;
            for (uint32_t i = 0; i < n * XT_CA_PAGE; i++)
                r[i] = 0;
            return r;
            }
        pp = (uint8_t**)r;
        }
    for (int s = 0; s < xt_ca_n; s++)
        if (xt_ca_top[s] + n <= xt_ca_span[s] / XT_CA_PAGE)
            {
            uint8_t* p = (uint8_t*)xt_ca_lo[s] + xt_ca_top[s] * XT_CA_PAGE;
            xt_ca_top[s] += n;
            return p;
            }
    int g = xt_ca_grow(n);
    if (g == XT_CA_SLICES)
        return 0;
    xt_ca_top[g] = n;
    return (uint8_t*)xt_ca_lo[g];
    }
void* _xtc_alloc_classarray(unsigned long count, unsigned long stride, void (*dealloc)(void*))
    {
    uint32_t b = (uint32_t)(count * stride);
    if (b < 16u)
        b = 16u;
    uint32_t need = b + 24u;
    uint8_t* r = 0;
    xt_ca_take();
    if (need <= XT_CA_SLAB_MAX)
        {
        int c = xt_ca_class(need);
        uint32_t sz = 16u << c;
        r = xt_ca_free[c];
        if (r)
            {
            xt_ca_free[c] = *(uint8_t**)r;
            for (uint32_t i = 0; i < sz; i++)
                r[i] = 0;
            }
        else
            {
            uint8_t* pg = xt_ca_pages(1);
            if (pg)
                {
                int s = xt_ca_slice((uint32_t)pg);
                xt_ca_map[s][((uint32_t)pg - xt_ca_lo[s]) / XT_CA_PAGE] = XT_CA_MAP_SLAB | sz;
                for (uint8_t* q = pg + sz; q + sz <= pg + XT_CA_PAGE; q += sz)
                    {
                    *(uint8_t**)q = xt_ca_free[c];
                    xt_ca_free[c] = q;
                    }
                r = pg;
                }
            }
        }
    else
        {
        uint32_t n = (need + XT_CA_PAGE - 1u) / XT_CA_PAGE;
        r = xt_ca_pages(n);
        if (r)
            {
            int s = xt_ca_slice((uint32_t)r);
            uint32_t first = ((uint32_t)r - xt_ca_lo[s]) / XT_CA_PAGE;
            for (uint32_t i = 0; i < n; i++)
                xt_ca_map[s][first + i] = first + 1u;
            }
        }
    xt_ca_give();
    /* No room for another slice: an ordinary array, which works as any does;
       only a pointer to one of its elements is refused (_xtc_ca_elem_check). */
    if (!r)
        return _xtc_alloc(count, stride, dealloc);
    *(volatile uint32_t*)(r + 0) = 0x58544F42U;
    *(volatile uint32_t*)(r + 4) = (uint32_t)stride;
    *(volatile uint32_t*)(r + 8) = (uint32_t)count;
    *(void (* volatile*)(void*))(r + 12) = dealloc;
    *(void* volatile*)(r + 16) = 0;
    *(volatile uint16_t*)(r + 22) = 1;
    return r + 24;
    }
/* The array (its payload) that p points into, or 0. */
static uint8_t* xt_ca_array(const void* p)
    {
    uint32_t a = (uint32_t)p;
    int s = xt_ca_slice(a);
    if (s == XT_CA_SLICES)
        return 0;
    uint32_t pg = (a - xt_ca_lo[s]) / XT_CA_PAGE;
    uint32_t e = xt_ca_map[s][pg];
    if (!e)
        return 0;
    uint32_t blk;
    if (e & XT_CA_MAP_SLAB)
        {
        uint32_t sz = e & ~XT_CA_MAP_SLAB;
        uint32_t base = xt_ca_lo[s] + pg * XT_CA_PAGE;
        blk = base + ((a - base) / sz) * sz;
        }
    else
        blk = xt_ca_lo[s] + (e - 1u) * XT_CA_PAGE;
    return (uint8_t*)blk + 24;
    }
/* For a checked build's checks (Checked.xc). */
void* _xtc_classarray_block(void* p)
    {
    return xt_ca_array(p);
    }
/* Before `&arr[i]` of an array of instances: the array must be in the arena,
   or a pointer to its element would count the wrong word. */
void _xtc_ca_elem_check(void* arr)
    {
    if (!arr || xt_ca_array(arr))
        return;
    fprintf(stderr, "xcc: a pointer into this array of instances is not supported: the array is larger than the class-array arena\n");
    abort();
    }
static int xt_ca_release_block(uint8_t* b)
    {
    int s = xt_ca_slice((uint32_t)b);
    if (s == XT_CA_SLICES)
        return 0;
    xt_ca_take();
    uint32_t pg = ((uint32_t)b - xt_ca_lo[s]) / XT_CA_PAGE;
    uint32_t e = xt_ca_map[s][pg];
    if (e & XT_CA_MAP_SLAB)
        {
        int c = xt_ca_class(e & ~XT_CA_MAP_SLAB);
        *(uint8_t**)b = xt_ca_free[c];
        xt_ca_free[c] = b;
        }
    else
        {
        uint32_t n = 1;
        while (pg + n < xt_ca_top[s] && xt_ca_map[s][pg + n] == e)
            n++;
        for (uint32_t i = 0; i < n; i++)
            xt_ca_map[s][pg + i] = 0;
        *(uint8_t* volatile*)b = xt_ca_runs;
        ((volatile uint32_t*)b)[1] = n;
        xt_ca_runs = b;
        }
    xt_ca_give();
    return 1;
    }

#define _XT_WH(o) (*(void***)((uint8_t*)(o) - 8))
void _xtc_weak_unregister(void** slot)
    {
    void*** pp = (void***)slot[-2];
    if (!pp)
        return;
    /* Back-pointer invariant: *pprev == slot for a validly-linked slot. Stale
       union bytes can leave a non-null but bogus pprev; writing through it
       faults (bug 176). Verify before unlinking. */
    if (*pp != slot)
        {
        slot[-2] = 0;
        slot[-1] = 0;
        return;
        }
    void** nx = (void**)slot[-1];
    *pp = nx;
    if (nx)
        nx[-2] = (void*)pp;
    slot[-2] = 0;
    slot[-1] = 0;
    }
static uint8_t* xt_fwd_owner(uint8_t* p);
void _xtc_weak_register(void** slot, void* obj)
    {
    _xtc_weak_unregister(slot);
    if (!obj)
        return;
    uint8_t* ca = xt_ca_array(obj);
    if (ca)
        obj = ca;   /* an element of an array of instances: its array's list (#636) */
    if (*(uint16_t*)((uint8_t*)obj - 2) == 0xC000u)
        obj = xt_fwd_owner((uint8_t*)obj);   /* an inner instance: its owner's list (#636) */
    if (*(uint32_t*)((uint8_t*)obj - 24) != 0x58544F42U)
        return;
    void** nx = _XT_WH(obj);
    slot[-2] = (void*)&_XT_WH(obj);
    slot[-1] = (void*)nx;
    if (nx)
        nx[-2] = (void*)&slot[-1];
    _XT_WH(obj) = slot;
    }
void* _xtc_weak_load(void** slot)
    {
    return *slot;
    }
void _xtc_weak_zero_for(void* obj)
    {
    if (!obj)
        return;
    void** s = _XT_WH(obj);
    while (s)
        {
        void** nx = (void**)s[-1];
        *s = 0;
        s[-2] = 0;
        s[-1] = 0;
        s = nx;
        }
    _XT_WH(obj) = 0;
    }

void _xtc_dealloc(void* o)
    {
    _xtc_weak_zero_for(o);
    uint8_t* base = (uint8_t*)o - 24;
    unsigned long stride = *(uint32_t*)(base + 4);
    unsigned long count = *(uint32_t*)(base + 8);
    void (*d)(void*) = *(void (**)(void*))(base + 12);
    if (d)
        {
        *(unsigned short*)((uint8_t*)o - 2) = 0x8000u;
        for (unsigned long i = 0; i < count; i++)
            d((uint8_t*)o + i * stride);
        }
    if (xt_ca_release_block(base))
        return;   /* an arena block: back to the arena (#636) */
    free(base);
    }

/* An instance held inside another (a class-typed field held by value) or an
   element of an array of instances has an 8-byte header that FORWARDS to its
   owner (#636). The count here is 16 bits at -2, so the header is: the
   distance back to the owner in bytes, u32 at -8; a u16 at -4 unused; and at
   -2 the marker 0xC000 exactly: not a dying count (0x8000), nor an immortal
   one (0xFFFF, a global instance's), and a live one never gets that far:
   retain and release stop counting at 0xBFFF (saturated, bug 261).
   The owner is the enclosing instance (which may forward again: a chain) or
   the array block. The inline retain and release send such a count here,
   and the outermost owner is retained or released. As rt.c, in this
   target's header. */
static uint8_t* xt_fwd_owner(uint8_t* p)
    {
    for (int i = 0; i < 256; i++)
        {
        uint16_t c = __atomic_load_n((uint16_t*)(p - 2), __ATOMIC_RELAXED);
        if (c != 0xC000u)
            return p;
        p -= *(uint32_t*)(p - 8);
        }
    return p;
    }
void _xtc_fwd_init(void* p, void* owner)
    {
    uint8_t* q = (uint8_t*)p;
    /* Every target's one header word, 0xC000C000 (0xC000 at -2), as two
       halves, and volatile: merged, gcc makes one stmdb of the pair and a
       movt for the word, neither of which the in-house assembler takes. */
    *(volatile uint32_t*)(q - 8) = (uint32_t)(q - (uint8_t*)owner);
    *(volatile uint16_t*)(q - 4) = 0xC000u;
    *(volatile uint16_t*)(q - 2) = 0xC000u;
    }
void _xtc_fwd_init_n(void* first, uint64_t count, uint64_t stride, void* owner)
    {
    for (uint64_t i = 0; i < count; i++)
        _xtc_fwd_init((uint8_t*)first + i * stride, owner);
    }
void _xtc_retain_fwd(void* p)
    {
    uint16_t* rc = (uint16_t*)(xt_fwd_owner((uint8_t*)p) - 2);
    uint16_t c = __atomic_load_n(rc, __ATOMIC_RELAXED);
    if (c == 0 || c >= 0xBFFFu)
        return;   /* dying, saturated or immortal: as the inline retain */
    __atomic_fetch_add(rc, 1, __ATOMIC_RELEASE);
    }
void _xtc_release_fwd(void* p)
    {
    uint8_t* o = xt_fwd_owner((uint8_t*)p);
    uint16_t* rc = (uint16_t*)(o - 2);
    uint16_t c = __atomic_load_n(rc, __ATOMIC_RELAXED);
    if (c == 0 || c >= 0xBFFFu)
        return;
    if (__atomic_fetch_sub(rc, 1, __ATOMIC_ACQ_REL) == 1)
        _xtc_dealloc(o);
    }

/* A pointer inside the class-array arena, sent here by the inline retain and
   release (#636): an element counts its array. */
void _xtc_retain_ca(void* p)
    {
    uint8_t* a = xt_ca_array(p);
    _xtc_retain_fwd(a ? a : p);
    }
void _xtc_release_ca(void* p)
    {
    uint8_t* a = xt_ca_array(p);
    _xtc_release_fwd(a ? a : p);
    }

static void* _xtc_bank_regions[3][256] = {{0}};
void* _xtc_bank(uint8_t type, uint8_t idx)
    {
    if (type > 1)
        return 0;
    if (!_xtc_bank_regions[type][idx])
        _xtc_bank_regions[type][idx] = calloc(1, 12288);
    return _xtc_bank_regions[type][idx];
    }
