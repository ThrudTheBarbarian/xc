// matmul needs the first tensor's columns to equal the second's rows; shapes
// known as it compiles are checked then, through transpose() too.
// xtc: error "matmul of a 4 x 3 tensor by a 4 x 2 one: the first's columns must equal the second's rows"
#import "Stdio.xc"
i32 main(void)
{
    tensor<f32, 2> a = new tensor<f32, 2>(3, 4);
    tensor<f32, 2> b = new tensor<f32, 2>(4, 2);
    tensor<f32, 2> c = a.transpose().matmul(b);
    return (i32)c.count;
}
