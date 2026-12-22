// par_chain_partial.xc — a chain whose first block writes all of b but its
// last element (#862). The host changes b[N - 1] between the rounds, so a
// device copy of b that is kept whole must take that element from the host:
// the next block reads it (c[N - 2] uses b[N - 1]), and the host reads it
// after the chain. Each round prints what the host sees; the values are the
// same however the blocks run.
//
//xtc-na: xt6502, m68k — no par runtime on xt6502 (no ParDevice); on m68k its arrays (12 MB) are larger than the machine's memory
#import "Stdio.xc"
#import "Par.xc"

#define N 1048576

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
    for (u32 r = 0; r < 6; r++)
    {
        // Host code between the rounds: the last element only.
        b[N - 1] = 1000 + r * 7;
        par writeMost
        {
            for (u32 i in 0..N - 1)
                b[i] = a[i] * 3 + r;
        }
        par readAll
        {
            for (u32 i in 0..N - 1)
                c[i] = b[i] + b[i + 1];
        }
        u64 s = 0;
        for (u32 i = 0; i < N; i++) s = s + (u64)c[i];
        Stdio.printf("round %u: b[N-1] %u, c[N-2] %u, sum %lu\n", r, b[N - 1], c[N - 2], s);
    }
    return 0;
}
