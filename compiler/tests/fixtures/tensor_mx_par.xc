// tensor_mx_par.xc — par blocks that touch block-scaled (mx) tensors. A block
// that reads mx elements runs on the CPU's threads (an element read follows
// the storage's scale bytes, which a GPU version cannot follow); its sums
// equal a serial loop's. A block that writes mx elements runs serially, as
// its warning says (a write re-rounds a whole block, which two work items
// could share), and gives what the loop gives; a tensor expression writes
// whole blocks in parallel.
//xtc-na: xt6502, m68k — par has no threads there (and a tensor value is wider than xt6502 returns)
//xtc-warn: this 'par' block runs on the CPU only, because it reads a pointer from memory
//xtc-warn: this 'par' block runs serially: it writes elements of the block-scaled tensor
#import "Stdio.xc"
#import "Par.xc"

i32 main(void)
    {
    u64 R = 300;
    u64 C = 96;
    tensor<f32, 2> a = new tensor<f32, 2>(R, C);
    for (u64 i = 0; i < R; i++)
        for (u64 j = 0; j < C; j++)
            a[i, j] = (f32)(i32)((i * 31 + j * 17) % 101) * 0.1 - 5.0;
    tensor<mxfp4, 2> q = (tensor<mxfp4, 2>)a;
    tensor<mx<f8, 16, axis: 0>, 2> q0 = (tensor<mx<f8, 16, axis: 0>, 2>)a;

    // Reads: each work item sums a row of each.
    tensor<f32, 1> out = new tensor<f32, 1>(R);
    par rows
        {
        for (u64 i in 0..R)
            {
            f32 s = 0.0;
            for (u64 j = 0; j < C; j++)
                s = s + q[i, j] * 2.0 - q0[i, j];
            out[i] = s;
            }
        }
    u32 bad = 0;
    for (u64 i = 0; i < R; i++)
        {
        f32 s = 0.0;
        for (u64 j = 0; j < C; j++)
            s = s + q[i, j] * 2.0 - q0[i, j];
        if (s != out[i])
            bad = bad + 1;
        }
    Stdio.printf("reads: %d mismatches, out[7] %f\n", (i32)bad, (f64)out[7]);

    // Writes: one element of each row, each a write of its whole block.
    tensor<mxfp4, 2> w = (tensor<mxfp4, 2>)a;
    par marks
        {
        for (u64 i in 0..R)
            w[i, i % C] = 100.0;
        }
    tensor<mxfp4, 2> v = (tensor<mxfp4, 2>)a;
    for (u64 i = 0; i < R; i++)
        v[i, i % C] = 100.0;
    bad = 0;
    for (u64 i = 0; i < R; i++)
        for (u64 j = 0; j < C; j++)
            if (w[i, j] != v[i, j])
                bad = bad + 1;
    for (u64 i = 0; i < R; i++)
        for (u64 j = 0; j < C / 32; j++)
            if (w.scales()[i, j] != v.scales()[i, j])
                bad = bad + 1;
    Stdio.printf("writes: %d mismatches, w[3, 3] %f\n", (i32)bad, (f64)w[3, 3]);
    return 0;
    }
