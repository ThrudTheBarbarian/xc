// par_chain.xc — par blocks that cannot be fused, with nothing between them,
// run as a chain (#862): each block reads its neighbour's output at i - 1 or
// i + 1, so none fuses with the next. A time-step loop repeats the chain. The
// sums are the same however the blocks run: as a chain, apart
// (-fno-par-chain), on the CPU or on the GPU.
//
//xtc-na: xt6502 — no par runtime on this target (no ParDevice)
#import "Stdio.xc"
#import "Par.xc"

#define N 65537

i32 main(void)
{
    u32* a = new u32[N];
    u32* b = new u32[N];
    u32* c = new u32[N];
    for (u32 i = 0; i < N; i++)
    {
        a[i] = (i * 2654435761) % 1000;
        b[i] = 0;
        c[i] = 0;
    }

    // Three links: b from a, c from b's neighbour, a from c's neighbour.
    par first
    {
        for (u32 i in 0..N)
            b[i] = a[i] * 3 + 1;
    }
    par second
    {
        for (u32 i in 1..N)
            c[i] = b[i - 1] + b[i];
    }
    par third
    {
        for (u32 i in 0..N - 1)
            a[i] = c[i + 1] % 997;
    }
    u64 s = 0;
    for (u32 i = 0; i < N; i++) s = s + (u64)a[i] + (u64)b[i] + (u64)c[i];
    Stdio.printf("chain: %lu\n", s);

    // A time-step loop: the two blocks run 50 times, read back once at the end.
    for (u32 t = 0; t < 50; t++)
    {
        par step
        {
            for (u32 i in 1..N)
                c[i] = (a[i - 1] + b[i]) % 10007;
        }
        par back
        {
            for (u32 i in 0..N - 1)
                b[i] = (c[i + 1] + t) % 10009;
        }
    }
    s = 0;
    for (u32 i = 0; i < N; i++) s = s + (u64)b[i] + (u64)c[i];
    Stdio.printf("steps: %lu\n", s);
    return 0;
}
