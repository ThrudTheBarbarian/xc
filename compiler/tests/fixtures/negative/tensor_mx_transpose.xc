// A block-scaled tensor takes no transpose yet.
// xtc: error "the block-scaled tensor 'tensor<mxfp4, 2>' takes no transpose() yet"
#import "Stdio.xc"
i32 main(void)
{
    tensor<mxfp4, 2> q = new tensor<mxfp4, 2>(32, 32);
    tensor<mxfp4, 2> t = q.transpose();
    return 0;
}
