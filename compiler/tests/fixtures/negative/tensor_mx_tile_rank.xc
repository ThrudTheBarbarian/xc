// R x C tiles need two dimensions to tile.
// xtc: error "mx<f8, 4 x 4, scale: e8m0> tiles a tensor's last two dimensions, so the tensor's rank is 2 or more, not 1"
#import "Stdio.xc"
i32 main(void)
{
    tensor<mx<f8, 4 x 4>, 1> q = new tensor<mx<f8, 4 x 4>, 1>(16);
    Stdio.printf("%f\n", (f64)q[3]);
    return 0;
}
