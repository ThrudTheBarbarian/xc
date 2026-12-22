// inputs.xc — a chain's inputs (#862): `a` is read by the chain's blocks and
// never written by them. Its length (N + 1024 elements) is its own, so a
// report line that names its bytes is about it alone. The host reads `a`
// after each round (that read must not fetch anything: the host's copy is
// current), and writes a[5] before every other round (the next round must
// see the new value). One line a round.
#import "Stdio.xc"
#import "Par.xc"

#define N 1048576

i32 main(void)
{
    u32* a = new u32[N + 1024];
    u32* b = new u32[N];
    u32* c = new u32[N];
    // On the host (`: serial`): written by a GPU run, `a` would be an
    // output kept there once, and the first read would fetch it.
    for (u32 i = 0; i < N + 1024; i++) : serial
        a[i] = (i * 2654435761) % 1000;
    for (u32 r = 0; r < 8; r++)
    {
        if (r % 2 == 1)
            a[5] = 5000 + r;
        par useA
        {
            for (u32 i in 0..N)
                b[i] = a[i] * 3 + r;
        }
        par nextB
        {
            for (u32 i in 0..N - 1)
                c[i] = b[i + 1] + a[i + 1];
        }
        u64 s = 0;
        for (u32 i = 0; i < N + 1024; i = i + 97) s = s + (u64)a[i];
        Stdio.printf("round %u: c[4] %u, c[N-2] %u, a-sum %lu\n", r, c[4], c[N - 2], s);
    }
    return 0;
}
