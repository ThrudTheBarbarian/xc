// A slice along the blocked dimension off its block boundaries is a copy, and says so.
// xtc: warn "this slice of 'tensor<mxfp4, 2>' does not start and end on its blocks of 32 along dimension 1, so it copies the elements into new blocks"
#import "Stdio.xc"
i32 main(void)
{
    tensor<mxfp4, 2> q = new tensor<mxfp4, 2>(2, 64);
    tensor<mxfp4, 2> c = q[.., 8..40];
    tensor<mxfp4, 1> d = q[.., 3];
    tensor<mxfp4, 2> v = q[.., 32..];
    Stdio.printf("%d %d %d\n", (i32)c.shape(1), (i32)d.shape(0), (i32)v.shape(1));
    return 0;
}
