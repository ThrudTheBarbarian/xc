//xtc-na: xt6502,m68k — no par runtime on this target (no ParDevice)
// par_gpu_bool_byte.xc — a comparison converted to a byte inside a par body.
// The IR carries the bool → i8 conversion as a Bitcast, and the Metal kernel
// spelled it `as_type<char>(b)`, which MSL refuses ("as_type cast from 'bool'
// to 'char' is not allowed"): the kernel did not compile and the block fell
// back to the CPU with an error on stderr. A bool and a byte are the same
// value, so it converts. Where there is a GPU, a block that still ran on the
// CPU says so (the answer alone cannot tell: the CPU's is right too); where
// there is none, both run on the CPU and print the same. Found by the
// fuzzer's par tier.

#import "Stdio.xc"
#import "Par.xc"

u32 src[1000];
u8 dst[1000];
i8 sdst[1000];

i32 main(void)
{
    for (u32 i in 0..1000) src[i] = i * (u32)7;
    par pm :device(gpu) {
        for (u32 i in 0..1000) dst[i] = (u8)((i8)((src[i] & (u32)3) == (u32)1) + (i8)3);
    }
    par pn :device(gpu) {
        for (u32 i in 0..1000) sdst[i] = (i8)(src[i] > (u32)3000) - (i8)((src[i] & (u32)1) != (u32)0);
    }
    u32 s = (u32)0;
    i32 t = (i32)0;
    for (u32 i in 0..1000) { s = s + (u32)dst[i]; t = t + (i32)sdst[i]; }
    Stdio.printf("%lu %ld\n", s, t);
#if (ARCH_arm64 && !OS_ios) || ARCH_x86_64 || ARCH_wasm32
    if (Par.gpuIdentity().byteLength() > (u32)0)
        {
        Array* a = Par.ranOn("pm");
        Array* b = Par.ranOn("pn");
        if (a.count() == (u32)0 || ((String*)a.get((u32)0)).equals(String.withCString("cpu")))
            Stdio.printf("pm ran on the CPU beside a GPU\n");
        if (b.count() == (u32)0 || ((String*)b.get((u32)0)).equals(String.withCString("cpu")))
            Stdio.printf("pn ran on the CPU beside a GPU\n");
        }
#endif
    return 0;
}
