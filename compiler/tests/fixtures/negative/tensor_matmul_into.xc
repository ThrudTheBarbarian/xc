// c.matmul(a, b) writes the product into c, which must have its shape.
// xtc: error "c.matmul(a, b) of a 3 x 2 product into a 2 x 3 tensor: the destination must have the product's shape"
#import "Stdio.xc"
i32 main(void)
{
    tensor<f64, 2> a = new tensor<f64, 2>(3, 4);
    tensor<f64, 2> b = new tensor<f64, 2>(4, 2);
    tensor<f64, 2> c = new tensor<f64, 2>(2, 3);
    c.matmul(a, b);
    return (i32)c.count;
}
