// A par block does not take a block-scaled tensor yet: its writes re-round whole blocks.
// xtc: error "a 'par' block does not take the block-scaled tensor 'tensor<mxfp4, 2>' yet"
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
    return 0;
}
