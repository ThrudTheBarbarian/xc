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

// CMem.xc — the C library's memcpy and memset, for every program.
//
// Foundation.xc imports this file, so a program that imports Foundation can
// call memcpy and memset whatever --par-style it is built with (#1526: they
// used to be visible only through the par runtime's own modules, which a
// --par-style=cpu build does not bring in). The par runtime imports it too,
// so every declaration of the two is this one.
//
// Where the target has a C library (macOS, Linux, Android, Windows, the
// arm9 device), these declare its functions. Where it has none (wasm32,
// xt6502, the Atari ST), they are defined here, a byte at a time.

#if ARCH_wasm32 || ARCH_6502 || ARCH_m68k
// Copies n bytes from src to dst, which must not overlap; returns dst.
pointer memcpy(pointer dst, pointer src, u64 n)
    {
    u8* d = (u8*)dst;
    u8* s = (u8*)src;
    for (u64 i = (u64)0; i < n; i = i + (u64)1)
        d[i] = s[i];
    return dst;
    }
// Sets n bytes at dst to (u8)c; returns dst.
pointer memset(pointer dst, i32 c, u64 n)
    {
    u8* d = (u8*)dst;
    for (u64 i = (u64)0; i < n; i = i + (u64)1)
        d[i] = (u8)c;
    return dst;
    }
#else
pointer memcpy(pointer dst, pointer src, u64 n);
pointer memset(pointer dst, i32 c, u64 n);
#endif
