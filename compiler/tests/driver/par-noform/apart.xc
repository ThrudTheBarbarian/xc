// A par block with no GPU form (it uses double, which Apple GPUs lack; a
// static x86-64 program loads no GPU at all), two arrays, one written, apart:
// it runs in parallel on the CPU (#1875). `shift`'s arrays are one buffer,
// offset by one element, so it must still run serially.
#import "Stdio.xc"
#import "Par.xc"
i32 main(void)
    {
    u32* a = new u32[4096];
    u32* out = new u32[4096];
    for (u32 i = 0; i < 4096; i++) a[i] = i;
    par apart
    {
        for (u32 i in 0..4096)
            out[i] = (u32)((double)a[i] * 2.0) + 1;
    }
    u32* b = a + 1;
    par shift
    {
        for (u32 i in 0..4095)
            b[i] = a[i] + 1;
    }
    u32 s = 0;
    for (u32 i = 0; i < 4096; i++) s = s + out[i] + a[i];
    Stdio.printf("%u\n", s);
    return 0;
    }
