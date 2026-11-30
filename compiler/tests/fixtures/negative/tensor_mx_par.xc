// A par block that writes block-scaled elements runs serially: a write re-rounds a whole block, which two work items could share.
// xtc: warn "this 'par' block runs serially: it writes elements of the block-scaled tensor 'tensor<mxfp4, 2>', and a write re-rounds a whole block"
#import "Stdio.xc"
#import "Par.xc"
i32 main(void)
{
    tensor<mxfp4, 2> q = new tensor<mxfp4, 2>(8, 32);
    par
    {
        for (u64 i in 0..8)
            q[i, 0] = 1.0;
    }
    Stdio.printf("%f\n", (f64)q[3, 0]);
    return 0;
}
