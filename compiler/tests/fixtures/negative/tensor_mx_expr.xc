// A block-scaled destination encodes float values: an integer tensor needs a cast.
// xtc: error "'tensor<mxfp4, 2>' does not hold every value of 'tensor<i32, 2>': cast it, as in (tensor<f32, 2>)x"
#import "Stdio.xc"
i32 main(void)
{
    tensor<mxfp4, 2> q = new tensor<mxfp4, 2>(2, 32);
    tensor<i32, 2> a = new tensor<i32, 2>(2, 32);
    q[.., ..] = a;
    Stdio.printf("%f\n", (f64)q[0, 0]);
    return 0;
}
