// lifted.xc — a loop --par-style=auto makes a par block with a WebGPU kernel,
// run on a plain browser page (no cross-origin isolation, so no shared
// memory and no worker threads). main runs it twice and prints the sums. The
// block's first run asks for the GPU; a request that never answered (a
// headless page) held main for good, and the page never finished (#1178).
#use Stdio
i32 t[96];
i32 a[64];
i32 b[32];
// The inner bound is a run-time value, so the outer loop becomes the block.
i32 mix(i32 m)
    {
    for (i32 k = 0; k < 96; k++) t[k] = 0;
    // Small, as the loops of a page are: the block stays on the CPU, but its
    // first run still asks for the GPU (for the hardware key).
    for (i32 i = 0; i < 64; i++)
        for (i32 j = 0; j < m; j++)
            t[i + j] = t[i + j] + a[i] * b[j];
    i32 s = 0;
    for (i32 k = 0; k < 96; k++) s = s + t[k];
    return s;
    }
i32 main(i32 argc, u8** argv)
    {
    for (i32 k = 0; k < 64; k++) a[k] = k % 97 + 1;
    for (i32 k = 0; k < 32; k++) b[k] = 2 * k + 3;
    Stdio.printf("first %d\n", mix(31 + argc));
    Stdio.printf("second %d\n", mix(32));
    return 0;
    }
