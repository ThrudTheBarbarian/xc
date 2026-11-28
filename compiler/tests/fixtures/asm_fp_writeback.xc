//xtc-na: arm9,m68k,xt6502,x86_64,win64 — uses inline arm64 assembly
// asm_fp_writeback.xc — floating-point and vector loads and stores with a
// post-index, a pre-index and a negative (unscaled) offset. xcc's assembler
// encoded them as the unsigned-offset form (bit 24 kept, and size 10 for a q
// register), so `str s0, [x2], #4` stored at a wrong offset and left x2 alone.
#import "Stdio.xc"

i32 main()
    {
    float a[4] = { 1.0, 2.0, 3.0, 4.0 };
    float b[4] = { 0.0, 0.0, 0.0, 0.0 };
    float c[4] = { 0.0, 0.0, 0.0, 0.0 };
    pointer pa = &a[0];
    pointer pb = &b[0];
    pointer pc = &c[0];
    asm {
        ldr x1, [pa]
        ldr x2, [pb]
        ldr s0, [x1], #4
        str s0, [x2], #4
        ldr s1, [x1, #4]!
        str s1, [x2, #4]!
        ldr s2, [x1, #-4]
        str s2, [x2, #-4]
        ldr x3, [pa]
        ldr x4, [pc]
        ldr q4, [x3], #16
        str q4, [x4], #16
    }
    Stdio.printf("%d %d %d %d\n", (i32)b[0], (i32)b[1], (i32)b[2], (i32)b[3]);
    Stdio.printf("%d %d %d %d\n", (i32)c[0], (i32)c[1], (i32)c[2], (i32)c[3]);
    return 0;
    }
