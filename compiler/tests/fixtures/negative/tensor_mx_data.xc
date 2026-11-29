// A block-scaled tensor has two areas, and no data().
// xtc: error "the block-scaled tensor 'tensor<mxfp8, 1>' keeps its elements and its scales apart, so it has no data()"
#import "Stdio.xc"
i32 main(void)
{
    tensor<mxfp8, 1> q = new tensor<mxfp8, 1>(32);
    f8* p = q.data();
    return 0;
}
