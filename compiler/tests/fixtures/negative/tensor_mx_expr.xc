// An element-wise expression over a block-scaled tensor is not built yet.
// xtc: error "an element-wise expression does not take the block-scaled tensor 'tensor<mxfp4, 2>' yet: convert it first, as in (tensor<f32, 2>)x"
#import "Stdio.xc"
i32 main(void)
{
    tensor<mxfp4, 2> q = new tensor<mxfp4, 2>(2, 32);
    tensor<f32, 2> a = new tensor<f32, 2>(2, 32);
    tensor<f32, 2> b = q * a;
    return 0;
}
