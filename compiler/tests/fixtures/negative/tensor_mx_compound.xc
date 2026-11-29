// Compound assignment on a block-scaled tensor is an element-wise expression.
// xtc: error "an element-wise expression does not take the block-scaled tensor 'tensor<mxint8, 1>' yet"
#import "Stdio.xc"
i32 main(void)
{
    tensor<mxint8, 1> q = new tensor<mxint8, 1>(32);
    q += 1.0;
    return 0;
}
