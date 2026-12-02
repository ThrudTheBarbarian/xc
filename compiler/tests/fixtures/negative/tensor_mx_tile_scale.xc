// A tile's scale is one of four types.
// xtc: error "an mx scale is e8m0 (ue8m0), bf16, f16 or f32, not 'f64'"
#import "Stdio.xc"
i32 main(void)
{
    tensor<mx<f8, 4 x 4, scale: f64>, 2> q = new tensor<mx<f8, 4 x 4, scale: f64>, 2>(8, 8);
    Stdio.printf("%f\n", (f64)q[3, 3]);
    return 0;
}
