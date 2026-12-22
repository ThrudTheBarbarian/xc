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

class Memory
{
    static void wipe(pointer p, u64 n) : constantTime
    {
        u8* b = (u8*)p;
        for (u64 i = (u64)0; i < n; i = i + (u64)1)
            b[i] = (u8)0;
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
