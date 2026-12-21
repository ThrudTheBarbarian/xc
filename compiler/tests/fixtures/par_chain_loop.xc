// par_chain_loop.xc — time-step loops and chains (#862). In a loop whose
// body is only par blocks, and whose condition and step touch no array, the
// last block runs on into the next iteration's first as a chain, and the
// chain ends where the loop exits. Where host code between iterations reads
// an array (in the body, or in the loop's condition), the chain must end
// there instead. The sums are the same however the blocks run.
// tests/par/chain-loop.sh checks which loops the compiler links.
//
//xtc-na: xt6502 — no par runtime on this target (no ParDevice)
#import "Stdio.xc"
#import "Par.xc"

#define N 65537

u64 total(u32* x, u32* y)
{
    u64 s = 0;
    for (u32 i = 0; i < N; i++) s = s + (u64)x[i] * 3 + (u64)y[i];
    return s;
}

i32 main(void)
{
    u32* a = new u32[N];
    u32* b = new u32[N];
    for (u32 i = 0; i < N; i++)
    {
        a[i] = (i * 2654435761) % 1000;
        b[i] = 0;
    }

    // Linked: the body is two blocks, the header only the counter.
    for (u32 t = 0; t < 30; t++)
    {
        par linkStep
        {
            for (u32 i in 1..N)
                b[i] = (a[i - 1] + a[i] + t) % 10007;
        }
        par linkBack
        {
            for (u32 i in 0..N - 1)
                a[i] = (b[i + 1] * 3) % 10009;
        }
    }
    Stdio.printf("linked: %lu\n", total(a, b));

    // Not linked: the host reads a between iterations, in the body.
    u64 seen = 0;
    for (u32 t in 0..30)
    {
        par readStep
        {
            for (u32 i in 1..N)
                b[i] = (a[i - 1] + a[i] + t) % 10007;
        }
        par readBack
        {
            for (u32 i in 0..N - 1)
                a[i] = (b[i + 1] * 3) % 10009;
        }
        seen = seen + (u64)a[t * 7];
    }
    Stdio.printf("read in the body: %lu %lu\n", total(a, b), seen);

    // Not linked: the loop's condition reads a.
    u32 t2 = 0;
    for (t2 = 0; t2 < 30 && a[5] != 4294967295; t2++)
    {
        par condStep
        {
            for (u32 i in 1..N)
                b[i] = (a[i - 1] + a[i] + t2) % 10007;
        }
        par condBack
        {
            for (u32 i in 0..N - 1)
                a[i] = (b[i + 1] * 3) % 10009;
        }
    }
    Stdio.printf("read in the condition: %lu %u\n", total(a, b), t2);

    // Not linked: a block under an `if` is not a statement of the body.
    for (u32 t = 0; t < 30; t++)
    {
        par ifStep
        {
            for (u32 i in 1..N)
                b[i] = (a[i - 1] + a[i] + t) % 10007;
        }
        if (t % 2 == 0)
        {
            par ifBack
            {
                for (u32 i in 0..N - 1)
                    a[i] = (b[i + 1] * 3) % 10009;
            }
        }
    }
    Stdio.printf("a block under an if: %lu\n", total(a, b));
    return 0;
}
