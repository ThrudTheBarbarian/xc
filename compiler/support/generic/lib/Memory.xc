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

// Memory.xc — wiping and comparing memory whose contents are secret (#1605).
//
// Memory.wipe(p, n) zeroes n bytes at p, and the optimiser keeps every one of
// its stores: it is a `:constantTime` function, so dead-store elimination
// leaves its body alone and it is never inlined into a caller that is not
// constant-time itself, where stores before a free could be dropped. Use it
// for a key or password in a buffer that is about to be released or reused.
//
// Memory.equal(a, b, n) compares n bytes in a time that depends on n alone:
// it reads every byte of both and never branches on what it reads, so how
// long it takes says nothing about where the first difference is. Use it for
// MACs, tokens and password hashes.
//
// xt6502 has its own Memory.xc (support/xt6502/lib), which carries the same
// two methods beside its 6502 fill primitives.
//
// Secret arrays (#1605): a number array whose element-dealloc slot holds a
// wipe for its element size. Every runtime calls that slot on each element
// before it frees the block, so freeing a secret array wipes it, through the
// ordinary release path. `new` into a `secret:` local allocates one
// (Memory._secretNew), and Memory.secretBytes gives one to library code.

// A heap array's element-dealloc slot, read and set (every runtime has the
// pair: the C runtimes, and the wasm32 and m68k back ends emit them): how a
// secret array gets its wipe, with no read of the header here, which a
// checked build would take for an access outside the array, and no
// declaration of the runtime's allocator, which a program or framework may
// declare its own way.
#if ARCH_arm64 || ARCH_x86_64 || ARCH_armv7 || ARCH_m68k || ARCH_wasm32
pointer _xtc_dealloc_get(pointer p);
void _xtc_dealloc_set(pointer p, pointer fn);
#endif
// A block's usable size in bytes (#1957), every runtime's: its count times its
// element size, as the allocator made it. The width of a size_t.
#if ARCH_arm64 || ARCH_x86_64
u64 _xtc_alloc_usable(pointer p);
#elif ARCH_armv7 || ARCH_m68k || ARCH_wasm32
u32 _xtc_alloc_usable(pointer p);
#endif

typedef void xtSecretWipe_t(pointer p);

// The arena (#1605): on the hosts, a secret array's pages are locked in
// memory (kept out of swap) and, on Linux and Android, left out of core
// dumps. A page two secret blocks share is counted, and unlocked when the
// last of them goes. Locking may be refused (RLIMIT_MEMLOCK on Linux and
// macOS, the working set on Windows): the block is still wiped when freed,
// and the program says so once (XC_SECRET_QUIET=1 keeps it quiet).
#if ARCH_arm64 || ARCH_x86_64
i32 _xt_atomic_cas_i32(pointer slot, i32 expected, i32 desired);
void _xt_atomic_store_i32(pointer slot, i32 v);
u8* _xt_getenv(u8* name);
#if OS_windows
i32 VirtualLock(pointer addr, u64 len);
i32 VirtualUnlock(pointer addr, u64 len);
#else
i32 mlock(pointer addr, u64 len);
i32 munlock(pointer addr, u64 len);
i32 getpagesize(void);
i32 write(i32 fd, u8* buf, i32 len);     // as Stdio declares it
#if !OS_macos && !OS_ios
i32 madvise(pointer addr, u64 len, i32 advice);
#endif
#endif

#define XT_SEC_BLOCKS 512
// 32768 pages of 4 KB: 128 MB of locked pages can be tracked at once (secret
// arrays and secret SharedBuffer regions share the table).
#define XT_SEC_PAGES 32768
i32 gXtSecLock;                         // a spinlock over the tables
u32 gXtSecLive;                         // blocks recorded now
pointer gXtSecBlk[XT_SEC_BLOCKS];       // a secret block's payload, or 0
u64 gXtSecLen[XT_SEC_BLOCKS];           // …its length in bytes
u64 gXtSecPg[XT_SEC_PAGES];             // a page some secret block is on, + 1
u32 gXtSecPgN[XT_SEC_PAGES];            // …how many
bool gXtSecSaid;                        // the refusal has been reported

u64 _xtSecPage(void)
{
#if OS_windows
    return (u64)4096;
#else
    return (u64)getpagesize();
#endif
}

void _xtSecTake(void)
{
    while (_xt_atomic_cas_i32((pointer)&gXtSecLock, (i32)0, (i32)1) == (i32)0)
    {
    }
}

void _xtSecGive(void)
{
    _xt_atomic_store_i32((pointer)&gXtSecLock, (i32)0);
}

void _xtSecRefused(void)
{
    if (gXtSecSaid)
        return;
    gXtSecSaid = true;
    u8* q = _xt_getenv("XC_SECRET_QUIET");
    if (q != (u8*)0 && q[0] != (u8)0)
        return;
#if !OS_windows
    u8* m = "xcc: some secret storage could not be locked in memory; it is still wiped when freed\n";
    i32 n = (i32)0;
    while (m[n] != (u8)0)
        n = n + (i32)1;
    write((i32)2, m, n);
#endif
}

// Count page pg in (by +1) or out (by -1); true when it is the first in or
// the last out, so the caller locks or unlocks it.
bool _xtSecPageCount(u64 pg, i32 by)
{
    u32 h = (u32)((pg >> (u64)12) % (u64)XT_SEC_PAGES);
    for (u32 i = (u32)0; i < (u32)XT_SEC_PAGES; i = i + (u32)1)
    {
        u32 k = (h + i) % (u32)XT_SEC_PAGES;
        if (gXtSecPg[k] == pg + (u64)1)
        {
            if (by > (i32)0)
            {
                gXtSecPgN[k] = gXtSecPgN[k] + (u32)1;
                return false;
            }
            gXtSecPgN[k] = gXtSecPgN[k] - (u32)1;
            if (gXtSecPgN[k] != (u32)0)
                return false;
            gXtSecPg[k] = (u64)1;           // a tombstone: the probe goes on past it
            return true;
        }
        if (gXtSecPg[k] == (u64)0)
        {
            if (by < (i32)0)
                return false;
            gXtSecPg[k] = pg + (u64)1;
            gXtSecPgN[k] = (u32)1;
            return true;
        }
    }
    return false;                           // full: the page goes unlocked
}

bool _xtSecLockPage(u64 pg, u64 size)
{
#if OS_windows
    return VirtualLock((pointer)pg, size) != (i32)0;
#else
    bool ok = mlock((pointer)pg, size) == (i32)0;
#if !OS_macos && !OS_ios
    madvise((pointer)pg, size, (i32)16);    // MADV_DONTDUMP
#endif
    return ok;
#endif
}

void _xtSecUnlockPage(u64 pg, u64 size)
{
#if OS_windows
    VirtualUnlock((pointer)pg, size);
#else
#if !OS_macos && !OS_ios
    madvise((pointer)pg, size, (i32)17);    // MADV_DODUMP
#endif
    munlock((pointer)pg, size);
#endif
}

// Whether p is a recorded secret block right now. A program that shares the
// runtime with libRuntime (#1695) may grow or check a secret array in the
// other copy's code: there each copy's wipe functions have their own address,
// so the dealloc slot alone cannot name it. The block table is a global of
// the shared runtime, and both copies record there.
bool _xtSecIsRegistered(pointer p)
{
    if (p == (pointer)0 || gXtSecLive == (u32)0)
        return false;
    _xtSecTake();
    u32 h = (u32)(((u64)p >> (u64)4) % (u64)XT_SEC_BLOCKS);
    bool found = false;
    for (u32 i = (u32)0; i < (u32)XT_SEC_BLOCKS; i = i + (u32)1)
    {
        u32 k = (h + i) % (u32)XT_SEC_BLOCKS;
        if (gXtSecBlk[k] == p)
        {
            found = true;
            break;
        }
        if (gXtSecBlk[k] == (pointer)0)
            break;
    }
    _xtSecGive();
    return found;
}

// A secret block just allocated: record it and lock its pages.
void _xtSecRegister(pointer p, u64 len)
{
    if (p == (pointer)0 || len == (u64)0)
        return;
    u64 size = _xtSecPage();
    u64 first = (u64)p & ~(size - (u64)1);
    u64 last = ((u64)p + len - (u64)1) & ~(size - (u64)1);
    bool refused = false;
    _xtSecTake();
    u32 h = (u32)(((u64)p >> (u64)4) % (u64)XT_SEC_BLOCKS);
    bool placed = false;
    for (u32 i = (u32)0; i < (u32)XT_SEC_BLOCKS && !placed; i = i + (u32)1)
    {
        u32 k = (h + i) % (u32)XT_SEC_BLOCKS;
        if (gXtSecBlk[k] == (pointer)0)
        {
            gXtSecBlk[k] = p;
            gXtSecLen[k] = len;
            placed = true;
        }
    }
    if (placed)
    {
        gXtSecLive = gXtSecLive + (u32)1;
        for (u64 pg = first; pg <= last; pg = pg + size)
            if (_xtSecPageCount(pg, (i32)1) && !_xtSecLockPage(pg, size))
                refused = true;
    }
    _xtSecGive();
    if (refused || !placed)
        _xtSecRefused();
}

// Element p of a secret array is being freed: when it is a recorded block's
// first, the whole block is wiped now and its pages unlocked as their
// counts reach zero. Any other element is not in the table.
void _xtSecRelease(pointer p)
{
    if (gXtSecLive == (u32)0)
        return;
    u64 size = _xtSecPage();
    _xtSecTake();
    u32 h = (u32)(((u64)p >> (u64)4) % (u64)XT_SEC_BLOCKS);
    for (u32 i = (u32)0; i < (u32)XT_SEC_BLOCKS; i = i + (u32)1)
    {
        u32 k = (h + i) % (u32)XT_SEC_BLOCKS;
        if (gXtSecBlk[k] == p)
        {
            u64 len = gXtSecLen[k];
            u8* b = (u8*)p;
            for (u64 j = (u64)0; j < len; j = j + (u64)1)
                b[j] = (u8)0;
            gXtSecBlk[k] = (pointer)0;
            gXtSecLive = gXtSecLive - (u32)1;
            u64 first = (u64)p & ~(size - (u64)1);
            u64 last = ((u64)p + len - (u64)1) & ~(size - (u64)1);
            for (u64 pg = first; pg <= last; pg = pg + size)
                if (_xtSecPageCount(pg, (i32)-1))
                    _xtSecUnlockPage(pg, size);
            break;
        }
        if (gXtSecBlk[k] == (pointer)0)
            break;
    }
    _xtSecGive();
}

// A region outside the heap's allocator blocks (a secret SharedBuffer's
// mapping, #1605): its pages counted like a secret array's, locked and left
// out of core dumps on the first, unlocked on the last. The caller wipes
// and unmaps the region itself.
void _xtSecLockRange(pointer p, u64 len)
{
    if (p == (pointer)0 || len == (u64)0)
        return;
    u64 size = _xtSecPage();
    u64 first = (u64)p & ~(size - (u64)1);
    u64 last = ((u64)p + len - (u64)1) & ~(size - (u64)1);
    bool refused = false;
    _xtSecTake();
    for (u64 pg = first; pg <= last; pg = pg + size)
        if (_xtSecPageCount(pg, (i32)1) && !_xtSecLockPage(pg, size))
            refused = true;
    _xtSecGive();
    if (refused)
        _xtSecRefused();
}

void _xtSecUnlockRange(pointer p, u64 len)
{
    if (p == (pointer)0 || len == (u64)0)
        return;
    u64 size = _xtSecPage();
    u64 first = (u64)p & ~(size - (u64)1);
    u64 last = ((u64)p + len - (u64)1) & ~(size - (u64)1);
    _xtSecTake();
    for (u64 pg = first; pg <= last; pg = pg + size)
        if (_xtSecPageCount(pg, (i32)-1))
            _xtSecUnlockPage(pg, size);
    _xtSecGive();
}
#endif

// The element wipes: each zeroes one element of its size. `:constantTime`, so
// the stores stay.
void _xtSecretWipe1(pointer p) : constantTime
{
    ((u8*)p)[0] = (u8)0;
#if ARCH_arm64 || ARCH_x86_64
    _xtSecRelease(p);
#endif
}

void _xtSecretWipe2(pointer p) : constantTime
{
    ((u16*)p)[0] = (u16)0;
#if ARCH_arm64 || ARCH_x86_64
    _xtSecRelease(p);
#endif
}

void _xtSecretWipe4(pointer p) : constantTime
{
    ((u32*)p)[0] = (u32)0;
#if ARCH_arm64 || ARCH_x86_64
    _xtSecRelease(p);
#endif
}

void _xtSecretWipe8(pointer p) : constantTime
{
    ((u64*)p)[0] = (u64)0;
#if ARCH_arm64 || ARCH_x86_64
    _xtSecRelease(p);
#endif
}

void _xtSecretWipe16(pointer p) : constantTime
{
    ((u64*)p)[0] = (u64)0;
    ((u64*)p)[1] = (u64)0;
#if ARCH_arm64 || ARCH_x86_64
    _xtSecRelease(p);
#endif
}

class Memory
{
    // The usable size in bytes of a block the runtime's allocator made (a
    // `new T[n]`, or malloc through it): its count times its element size.
    // For code that grows a block itself, such as a realloc (#1957).
#if ARCH_arm64 || ARCH_x86_64 || ARCH_armv7 || ARCH_m68k || ARCH_wasm32
    static u64 usableSize(pointer p)
    {
        if (p == (pointer)0)
            return (u64)0;
        return (u64)_xtc_alloc_usable(p);
    }
#endif

    static void wipe(pointer p, u64 n) : constantTime
    {
        u8* b = (u8*)p;
#if ARCH_arm64 || ARCH_x86_64 || ARCH_wasm32
        // Eight bytes at a time where an unaligned store is legal and cheap,
        // the tail a byte at a time (#2234).
        u64 i = (u64)0;
        while (n - i >= (u64)8)
            {
            ((u64*)(b + i))[0] = (u64)0;
            i = i + (u64)8;
            }
        while (i < n)
            {
            b[i] = (u8)0;
            i = i + (u64)1;
            }
#else
        for (u64 i = (u64)0; i < n; i = i + (u64)1)
            b[i] = (u8)0;
#endif
    }

#if ARCH_arm64 || ARCH_x86_64 || ARCH_armv7 || ARCH_m68k || ARCH_wasm32
    // A secret array of count elements of stride bytes each, zeroed: freed,
    // it is wiped. Element sizes of 1, 2, 4, 8 and 16 bytes have a wipe; any
    // other size gets a plain array (0 is never returned for that reason).
    static pointer _secretNew(u64 count, u64 stride)
    {
        xtSecretWipe_t* w = (xtSecretWipe_t*)0;
        if (stride == (u64)1)
            w = &_xtSecretWipe1;
        else if (stride == (u64)2)
            w = &_xtSecretWipe2;
        else if (stride == (u64)4)
            w = &_xtSecretWipe4;
        else if (stride == (u64)8)
            w = &_xtSecretWipe8;
        else if (stride == (u64)16)
            w = &_xtSecretWipe16;
        // An ordinary array of the element's width (a 16-byte element as two
        // of 8), its element-dealloc slot then given the wipe.
        pointer p = (pointer)0;
        if (stride == (u64)1)
            p = (pointer)new u8[count];
        else if (stride == (u64)2)
            p = (pointer)new u16[count];
        else if (stride == (u64)4)
            p = (pointer)new u32[count];
        else if (stride == (u64)8)
            p = (pointer)new u64[count];
        else if (stride == (u64)16)
            {
            p = (pointer)new u64[count * (u64)2];
            w = &_xtSecretWipe8;
            }
        else
            p = (pointer)new u8[count * stride];
        if (w != (xtSecretWipe_t*)0 && p != (pointer)0)
            {
            _xtc_dealloc_set(p, (pointer)w);
#if ARCH_arm64 || ARCH_x86_64
            _xtSecRegister(p, count * stride);
#endif
            }
        return p;
    }

    // n bytes of secret storage, zeroed, wiped when the last reference goes.
    static u8* secretBytes(u64 n)
    {
        return (u8*)Memory._secretNew(n, (u64)1);
    }

    // Whether p, a heap array, is a secret one: its element-dealloc slot
    // holds one of the wipes. Its owner keeps a buffer secret through growth
    // and copies with this.
    static bool isSecretArray(pointer p)
    {
        if (p == (pointer)0)
            return false;
        pointer d = _xtc_dealloc_get(p);
        if (d == (pointer)0)
            return false;
        if (d == (pointer)&_xtSecretWipe1 || d == (pointer)&_xtSecretWipe2 || d == (pointer)&_xtSecretWipe4
            || d == (pointer)&_xtSecretWipe8 || d == (pointer)&_xtSecretWipe16)
            return true;
#if ARCH_arm64 || ARCH_x86_64
        // The same array may have been made by the runtime's copy of this
        // code (a program that shares libRuntime): its wipe has another
        // address, and the shared block table names it.
        return _xtSecIsRegistered(p);
#else
        return false;
#endif
    }
#endif

    // Keeps a region of pages locked in memory and, on Linux and Android,
    // out of core dumps (a secret SharedBuffer, #1605). A page shared with a
    // secret array or another region stays locked until the last one lets it
    // go. A refusal is reported once, as for secret arrays.
    static void lockSecret(pointer p, u64 n)
    {
#if ARCH_arm64 || ARCH_x86_64
        _xtSecLockRange(p, n);
#endif
    }

    static void unlockSecret(pointer p, u64 n)
    {
#if ARCH_arm64 || ARCH_x86_64
        _xtSecUnlockRange(p, n);
#endif
    }

    static bool equal(pointer a, pointer b, u64 n) : constantTime
    {
        u8* x = (u8*)a;
        u8* y = (u8*)b;
        u8 diff = (u8)0;
        for (u64 i = (u64)0; i < n; i = i + (u64)1)
            diff = diff | (x[i] ^ y[i]);
        return diff == (u8)0;
    }
}
