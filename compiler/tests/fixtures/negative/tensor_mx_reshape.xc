// A block-scaled tensor takes no reshape: transpose() and permute(…) move its blocks, a reshape could split them.
// xtc: error "the block-scaled tensor 'tensor<mxfp4, 2>' takes no reshape() yet: copy() it, or convert it first, as in (tensor<f32, 2>)x"
#import "Stdio.xc"
i32 main(void)
{
    tensor<mxfp4, 2> q = new tensor<mxfp4, 2>(32, 32);
    tensor<mxfp4, 1> t = q.reshape(1024);
    Stdio.printf("%f\n", (f64)t[3]);
    return 0;
}
