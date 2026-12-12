// par_defer.xc — GPU blocks run one after another without the host waiting
// for each (#1322), and every way the host can come back to their arrays
// waits for them first: a read of an output, a write to an input, Par.sync,
// a block that reduces (which cannot defer), and the program's end. Each
// chain is three blocks, each reading the one before. The answers are
// recomputed here on the host, so an array read before its GPU run ended
// shows as bad. Exact integer work: the same wherever the blocks run.
//
//xtc-na: xt6502, m68k, arm9, wasm32 — no page-aligned arrays there
#import "Stdio.xc"
#import "Par.xc"

#define SIZE (256 * 1024)

u32 step(u32 x, u32 k)
{
    x = x ^ (x >> (u32)13);
    x = x * (u32)0x9e3779b1 + k;
    return x ^ (x << (u32)7);
}

// The three blocks of a chain: b from a, c from b, d from c.
void chain(u32* a, u32* b, u32* c, u32* d, u32 k)
{
    par defer_one
    {
        for (u32 i in 0..SIZE)
            b[i] = step(a[i], k);
    }
    par defer_two
    {
        for (u32 i in 0..SIZE)
            c[i] = step(b[i], k + (u32)1);
    }
    par defer_three
    {
        for (u32 i in 0..SIZE)
            d[i] = step(c[i], k + (u32)2);
    }
}

// How many of d's elements the host's own recomputation disagrees with.
u32 bad(u32* a, u32* d, u32 k)
{
    u32 n = 0;
    for (u32 i in 0..SIZE)
        if (d[i] != step(step(step(a[i], k), k + (u32)1), k + (u32)2))
            n = n + (u32)1;
    return n;
}

i32 main(void)
{
    u32* a = new u32[SIZE];
    u32* b = new u32[SIZE];
    u32* c = new u32[SIZE];
    u32* d = new u32[SIZE];
    for (u32 i in 0..SIZE)
        a[i] = i * (u32)2654435761;

    // A read of the last output.
    chain(a, b, c, d, (u32)1);
    Stdio.printf("read: %u bad\n", bad(a, d, (u32)1));

    // A write to the first input while the chain may still read it: the
    // chain ran on the old values.
    chain(a, b, c, d, (u32)10);
    a[0] = (u32)12345;
    a[0] = (u32)0;
    Stdio.printf("write: %u bad\n", bad(a, d, (u32)10));

    // Par.sync on the output, then a read.
    chain(a, b, c, d, (u32)20);
    Par.sync((pointer)d);
    Stdio.printf("sync: %u bad\n", bad(a, d, (u32)20));

    // A block that reduces: it cannot defer, so the chain before it ends.
    chain(a, b, c, d, (u32)30);
    u64 total = 0;
    par defer_sum :reduce(+ total)
    {
        for (u32 i in 0..SIZE)
            total += (u64)d[i];
    }
    u64 want = 0;
    for (u32 i in 0..SIZE)
        want = want + (u64)step(step(step(a[i], (u32)30), (u32)31), (u32)32);
    Stdio.printf("reduce: %s\n", total == want ? "right" : "WRONG");

    // A chain the program never reads before it ends: the end waits for it.
    chain(a, b, c, d, (u32)40);
    Stdio.printf("end\n");
    return 0;
}
