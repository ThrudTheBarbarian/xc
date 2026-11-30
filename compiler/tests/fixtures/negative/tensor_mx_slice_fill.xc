// A written slice of a block-scaled tensor must hold whole blocks: a write re-rounds every block it touches.
// xtc: error "this slice of 'tensor<mxfp8e5, 1>' is written, but it does not start and end on its blocks of 32 along dimension 0: a write re-rounds whole blocks, so write a slice of whole blocks"
#import "Stdio.xc"
i32 main(void)
{
    tensor<mxfp8e5, 1> q = new tensor<mxfp8e5, 1>(64);
    q[3..40] = 2.0;
    Stdio.printf("%f\n", (f64)q[3]);
    return 0;
}
