//xtc-na: arm9,m68k,xt6502,wasm32 — clobber lists are arm64 and x86-64
// asm_clobbers.xc — an asm block's `: clobbers(...)` list (#834). work's
// block writes callee-saved registers it names, and the function's prologue
// saves them and its epilogue restores them, so the values main keeps in
// those registers across the calls (t, f and i, homed at -O2) survive.
//
//   arm64: x19, x20 and d8      x86-64: rbx and r12 (rdi, rsi and xmm6-xmm15
//   are callee-saved on Windows only; tests/driver/asm-clobbers.sh has them)
#import "Stdio.xc"

u64 work(u64 a)
    {
    u64 r = (u64)0;
#if ARCH_arm64
    asm {
        mov x19, #7
        mov x20, #9
        fmov d8, #1.0
    } : clobbers(x19, x20, d8)
#elif ARCH_x86_64
    asm {
        mov rbx, 7
        mov r12, 9
    } : clobbers(rbx, r12)
#endif
    r = a + (u64)1;
    return r;
    }

// v8 names d8's register too.
u64 work2(u64 a)
    {
#if ARCH_arm64
    asm {
        fmov d8, #2.0
        mov x21, #1
    } : clobbers(v8, x21)
#endif
    return a * (u64)2;
    }

i32 main(void)
    {
    u64 t = (u64)0;
    double f = 0.5;
    for (u64 i = (u64)0; i < (u64)1000; i = i + (u64)1)
        {
        t = t + work(i) * i + work2(i);
        f = f * 1.0001;
        }
    Stdio.printf("%lu %d\n", t, (i32)(f * 1000.0));
    return 0;
    }
