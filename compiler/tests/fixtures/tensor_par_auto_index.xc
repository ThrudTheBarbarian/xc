// tensor_par_auto_index — under --par-style=auto, an inner loop lifted to a
// par block whose only use of the outer loop's variable is a tensor's second
// index, y[j, i]. The block must capture i like any other use.
//xtc-na: xt6502 — tensors are not available there
#define ENABLE_64BIT 1
#import "Stdio.xc"
u32 next(u64 k)
{
    return (u32)(k * 2654435761) >> 7;
}
i32 main(void)
{
    tensor<u32, 2> y = new tensor<u32, 2>(48, 64);
    for (u64 i in 0..64) : serial
        for (u64 j = 0; j < 48; j++)
            y[j, i] = next(j);
    for (u64 i in 0..64) : serial
        for (u64 j = 0; j < 48; j++)
            y[j, i] += (u32)next(i + 1000);
    u32 h = 0;
    for (u64 j = 0; j < 48; j++)
        for (u64 i = 0; i < 64; i++)
            h = h * 31 + y[j, i];
    Stdio.printf("%u\n", h);
    return 0;
}
