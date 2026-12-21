// swap.xc — a block kept on the GPU that the next block binds at another
// parameter (#862): `fill` writes c, its first array, and keeps it there;
// `twice` writes d and reads c (a neighbour, so the two do not fuse) as its
// second array. Twenty rounds of the two,
// then the host reads both. The kept copy must move to the slot `twice`
// binds it at, not come back to the host and go up again.
#import "Stdio.xc"
#import "Par.xc"

#define N 1048576

i32 main(void)
{
    u32* a = new u32[N];
    u32* c = new u32[N];
    u32* d = new u32[N];
    for (u32 i = 0; i < N; i++)
        a[i] = (i * 2654435761) % 1000;
    for (u32 r = 0; r < 20; r++)
    {
        par fill
        {
            for (u32 i in 0..N)
                c[i] = a[i] + r;
        }
        par twice
        {
            for (u32 i in 0..N - 1)
                d[i] = (c[i + 1] * 2) % 10007 + a[i];
        }
    }
    u64 s = 0;
    for (u32 i = 0; i < N; i++)
        s = s + (u64)c[i] * 3 + (u64)d[i];
    Stdio.printf("%lu\n", s);
    return 0;
}
