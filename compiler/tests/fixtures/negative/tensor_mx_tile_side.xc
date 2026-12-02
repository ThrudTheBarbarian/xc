// A tile side is a constant from 1 to 256.
// xtc: error "an mx tile's rows and columns are constants from 1 to 256, not '300'"
#import "Stdio.xc"
i32 main(void)
{
    tensor<mx<f8, 300 x 4>, 2> q = new tensor<mx<f8, 300 x 4>, 2>(8, 8);
    Stdio.printf("%f\n", (f64)q[3, 3]);
    return 0;
}
