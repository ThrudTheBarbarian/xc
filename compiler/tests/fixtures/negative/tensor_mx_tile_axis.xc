// Tiles cover the last two dimensions; they take no axis.
// xtc: error "R x C tiles cover a tensor's last two dimensions, so mx<E, R x C> takes no axis"
#import "Stdio.xc"
i32 main(void)
{
    tensor<mx<f8, 4 x 4, axis: 0>, 2> q = new tensor<mx<f8, 4 x 4, axis: 0>, 2>(8, 8);
    Stdio.printf("%f\n", (f64)q[3, 3]);
    return 0;
}
