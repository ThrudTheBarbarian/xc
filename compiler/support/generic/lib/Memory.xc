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

// The runtime's array allocator: its count and stride are the target's
// `unsigned long` (64-bit on the hosts, 32 elsewhere).
#if ARCH_arm64 || ARCH_x86_64
pointer _xtc_alloc(u64 count, u64 stride, pointer dealloc);
#elif ARCH_arm9 || ARCH_m68k || ARCH_wasm32
pointer _xtc_alloc(u32 count, u32 stride, pointer dealloc);
#endif

typedef void xtSecretWipe_t(pointer p);
#if ARCH_m68k
typedef pointer xtAlloc_t(u32 count, u32 stride, pointer dealloc);
#endif

// The element wipes: each zeroes one element of its size. `:constantTime`, so
// the stores stay.
void _xtSecretWipe1(pointer p) : constantTime
{
    ((u8*)p)[0] = (u8)0;
}

void _xtSecretWipe2(pointer p) : constantTime
{
    ((u16*)p)[0] = (u16)0;
}

void _xtSecretWipe4(pointer p) : constantTime
{
    ((u32*)p)[0] = (u32)0;
}

void _xtSecretWipe8(pointer p) : constantTime
{
    ((u64*)p)[0] = (u64)0;
}

void _xtSecretWipe16(pointer p) : constantTime
{
    ((u64*)p)[0] = (u64)0;
    ((u64*)p)[1] = (u64)0;
}

class Memory
{
    static void wipe(pointer p, u64 n) : constantTime
    {
        u8* b = (u8*)p;
        for (u64 i = (u64)0; i < n; i = i + (u64)1)
            b[i] = (u8)0;
    }

#if ARCH_arm64 || ARCH_x86_64 || ARCH_arm9 || ARCH_m68k || ARCH_wasm32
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
#if ARCH_arm64 || ARCH_x86_64
        return _xtc_alloc(count, stride, (pointer)w);
#elif ARCH_m68k
        // Through a pointer: the m68k back end rewrites a direct call of
        // _xtc_alloc to pass its result type's size as the stride (for the
        // compiler's own `new`), which is 1 for this `pointer` result.
        xtAlloc_t* a = &_xtc_alloc;
        return a((u32)count, (u32)stride, (pointer)w);
#else
        return _xtc_alloc((u32)count, (u32)stride, (pointer)w);
#endif
    }

    // n bytes of secret storage, zeroed, wiped when the last reference goes.
    static u8* secretBytes(u64 n)
    {
        return (u8*)Memory._secretNew(n, (u64)1);
    }
#endif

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
