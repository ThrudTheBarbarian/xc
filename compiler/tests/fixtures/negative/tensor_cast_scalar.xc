// A cast to a number type does not convert a tensor; the tensor form does.
// xtc: error "a cast to 'f4' does not convert the tensor"
#import "Stdio.xc"
i32 main(void)
{
    tensor<f32, 1> x = new tensor<f32, 1>(16);
    tensor<f4, 1> q = (f4)x;
    Stdio.printf("%f\n", (f64)(f32)q[3]);
    return 0;
}
