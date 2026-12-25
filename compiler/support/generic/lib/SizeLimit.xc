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

// SizeLimit.xc — the limits String, Data, Array, Map, Set, Bag and
// BinaryHeap check before they grow (#1906). A length that is the sum of two
// lengths, or a capacity that doubles, can pass what a u32 (u16 on the 6502)
// can say. Wrapped, it would reserve too little and the copy after it would
// write past the buffer, so a size that cannot be represented stops the
// program instead, the way a division by zero does: "xcc: <what>: size too
// large" on the error stream and exit status 70. The 6502 has no error
// stream: there the status alone says it.
//
// The limit is per buffer:
//   - 64-bit targets: what a u32 count can say, of any element (the runtime
//     multiplies the count by the element size in 64 bits);
//   - 32-bit targets: 2 GB, so the allocator's own byte count (count times
//     element size, plus its header) cannot wrap either;
//   - the 6502: $FF00, which leaves room for the heap's header in 16 bits.

#if ARCH_m68k || ARCH_wasm32
void _putc(u8 c);                      // as Checked.xc declares it
#elif !ARCH_6502
i32 write(i32 fd, u8* buf, i32 len);   // as Stdio declares it
#endif
#if !ARCH_6502
void _xt_exit(i32 code);
#endif

void _xt_size_put(u8* s)
{
#if ARCH_m68k || ARCH_wasm32
    for (u32 i = (u32)0; s[i] != (u8)0; i++)
        _putc(s[i]);
#elif !ARCH_6502
    i32 n = (i32)0;
    while (s[n] != (u8)0)
        n = n + (i32)1;
    write((i32)2, s, n);
#endif
}

// Stop the program: `what` names the operation, as "String.append".
void _xt_size_fail(u8* what)
{
    _xt_size_put("xcc: ");
    _xt_size_put(what);
    _xt_size_put(": size too large\n");
#if ARCH_6502
    // As the runtime's __xt_div_zero ends it: the status where System.exit
    // leaves it, and the loop main's end takes, with the status in A.
    asm
    {
        LDA #0
        STA $02FE
        LDA #70
        STA $02FD
    .halt:
        JMP .halt
    }
#else
    _xt_exit((i32)70);
#endif
}

// The most bytes one buffer may hold.
u32 _xt_size_maxBytes(void)
{
#if ARCH_6502
    return (u32)$FF00;
#elif ARCH_wasm32 || ARCH_m68k || ARCH_armv7 || ARCH_arm9
    return (u32)$7FFF_FFFF;
#else
    return (u32)$FFFF_FFFF;
#endif
}

// The most elements of `elemBytes` bytes one buffer may hold: on 64-bit
// targets all a u32 count can say, elsewhere as many as fit the bytes.
u32 _xt_size_maxCount(u32 elemBytes)
{
#if ARCH_6502 || ARCH_wasm32 || ARCH_m68k || ARCH_armv7 || ARCH_arm9
    return _xt_size_maxBytes() / elemBytes;
#else
    return (u32)$FFFF_FFFF;
#endif
}

// The largest power of two, from 16, that is at most `maxCount`: the most
// slots a hash table (Map, Set, Bag) may have, its capacity being a power
// of two so that a mask finds a slot.
u32 _xt_size_maxTable(u32 maxCount)
{
    u32 c = (u32)16;
    while (c <= maxCount / (u32)2)
        c = c * (u32)2;
    return c;
}

// a + b, or stop when the sum passes `max`.
u32 _xt_size_add(u32 a, u32 b, u32 max, u8* what)
{
    if (a > max || b > max - a)
        _xt_size_fail(what);
    return a + b;
}

// The capacity to grow to for `need`: `cap` doubled until it holds `need`,
// and no more than `max`. Stops when `need` itself passes `max`.
u32 _xt_size_grow(u32 cap, u32 need, u32 max, u8* what)
{
    if (need > max)
        _xt_size_fail(what);
    if (cap == (u32)0)
        cap = (u32)1;
    while (cap < need)
        {
        if (cap > max / (u32)2)
            return max;
        cap = cap * (u32)2;
        }
    return cap;
}
