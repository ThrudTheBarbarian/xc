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

// CBlock.xc — xc blocks passed where C expects a block of the Blocks ABI.
// =====================================================================
//
// Apple's C APIs (Dispatch, XPC, Security, …) take blocks laid out as clang
// lays them out, which xc blocks are not: an xc block is a class instance
// with a virtual `invoke`. A C declaration says which parameters are such
// blocks with the `cblock` type, and a call then passes an ordinary xc block:
//
//     void dispatch_async(pointer queue, cblock work void(void));
//     dispatch_async(q, block void(void) { Stdio.printf("on the queue\n"); });
//
// The compiler turns each such argument into `__xt_cbwrap_<sig>(arg).lit()`.
// The wrapper (one per signature, generated beside a trampoline) calls
// CBlock.make below, which builds a heap block whose `invoke` is the
// trampoline and whose one capture is the xc block, retained. The CBlock it
// returns is a temporary, released at the end of the full expression: after
// the C function has taken its own reference with _Block_copy if it keeps the
// block. The last _Block_release, by whoever holds it, runs the dispose
// helper, which releases the xc block and with it the block's captures.
//
// The literal and its descriptor are one malloc'd region (the Blocks runtime
// frees it with free()):
//
//      0  isa         &_NSConcreteMallocBlock
//      8  flags       NEEDS_FREE | HAS_COPY_DISPOSE | HAS_SIGNATURE, refcount 1
//     16  invoke      the per-signature trampoline
//     24  descriptor  -> offset 40
//     32  the xc block, retained
//     40  descriptor  { 0, 40, copy helper, dispose helper, type encoding }
//
// ── Availability ────────────────────────────────────────────────────────────
//
// Where the platform has the Blocks runtime: macOS and iOS, in libSystem.
// Importing this file anywhere else is an error that names the target, at
// compile time, rather than a link that fails on _Block_release.

#if ARCH_6502
#error "cblock: xt6502 has no Blocks runtime; C blocks are for macOS and iOS"
#elif ARCH_m68k
#error "cblock: m68k has no Blocks runtime; C blocks are for macOS and iOS"
#elif ARCH_arm9
#error "cblock: arm9 has no Blocks runtime; C blocks are for macOS and iOS"
#elif ARCH_wasm32
#error "cblock: wasm32 has no Blocks runtime; C blocks are for macOS and iOS"
#elif OS_windows
#error "cblock: Windows has no Blocks runtime; C blocks are for macOS and iOS"
#elif OS_android
#error "cblock: Android has no Blocks runtime; C blocks are for macOS and iOS"
#elif OS_linux
#error "cblock: Linux has no Blocks runtime; C blocks are for macOS and iOS"
#elif !OS_darwin
#error "cblock: this target has no Blocks runtime; C blocks are for macOS and iOS"
#endif

#import "Foundation.xc"

pointer malloc(u64 n);
void _Block_release(pointer b);
extern pointer _NSConcreteMallocBlock;

// The copy and dispose helpers, the same for every signature because the
// capture area always has the same shape: one xc block at offset 32.
void __xt_cblock_copy(pointer dst, pointer src)
    {
    __arc_retain(((pointer*)src)[4]);
    }

void __xt_cblock_dispose(pointer lit)
    {
    __arc_release(((pointer*)lit)[4]);
    }

class CBlock
    {
    pointer _lit;

    // A heap block for `blk`, called through `invoke`, with `encoding` as
    // its type signature. A null block gives a null literal.
    static CBlock* make(Object* blk, pointer invoke, u8* encoding)
        {
        CBlock* c = new CBlock();
        c._lit = (pointer)0;
        if (blk == (Object*)0)
            return c;
        pointer* w = (pointer*)malloc((u64)80);
        w[0] = (pointer)&_NSConcreteMallocBlock;
        // BLOCK_NEEDS_FREE (1<<24) | BLOCK_HAS_COPY_DISPOSE (1<<25) |
        // BLOCK_HAS_SIGNATURE (1<<30); the refcount field counts in twos.
        ((u32*)w)[2] = (u32)$43000002;
        ((u32*)w)[3] = (u32)0;
        w[2] = invoke;
        w[3] = (pointer)&w[5];
        __arc_retain((pointer)blk);
        w[4] = (pointer)blk;
        ((u64*)w)[5] = (u64)0;
        ((u64*)w)[6] = (u64)40;
        w[7] = (pointer)(&__xt_cblock_copy);
        w[8] = (pointer)(&__xt_cblock_dispose);
        w[9] = (pointer)encoding;
        c._lit = (pointer)w;
        return c;
        }

    // The literal, for a C function's parameter.
    pointer lit(void)
        {
        return _lit;
        }

    void dealloc(void)
        {
        if (_lit != (pointer)0)
            _Block_release(_lit);
        }
    }
