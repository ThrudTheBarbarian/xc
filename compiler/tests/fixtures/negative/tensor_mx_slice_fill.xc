// A slice of a block-scaled tensor filled by an expression is not built yet.
// xtc: error "an element-wise expression does not take the block-scaled tensor 'tensor<mxfp8e5, 1>' yet"
#import "Stdio.xc"
i32 main(void)
{
    tensor<mxfp8e5, 1> q = new tensor<mxfp8e5, 1>(64);
    q[32..] = 2.0;
    return 0;
}
