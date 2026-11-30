// A block-scaled tensor's elements read as f32, which '%' does not take.
// xtc: error "'%' takes integer elements, not 'f32'"
#import "Stdio.xc"
i32 main(void)
{
    tensor<mxint8, 1> q = new tensor<mxint8, 1>(32);
    q %= 2.0;
    Stdio.printf("%f\n", (f64)q[0]);
    return 0;
}
