// matmul is a method of tensor<f32, 2> and tensor<f64, 2> only.
// xtc: error "No method 'matmul' on class 'tensor<i32, 2>'"
#import "Stdio.xc"
i32 main(void)
{
    tensor<i32, 2> a = new tensor<i32, 2>(3, 4);
    tensor<i32, 2> b = new tensor<i32, 2>(4, 2);
    tensor<i32, 2> c = a.matmul(b);
    return (i32)c.count;
}
