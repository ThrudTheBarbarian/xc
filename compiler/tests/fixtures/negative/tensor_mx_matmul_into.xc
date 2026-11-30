// c.matmul(a, b) into a block-scaled tensor is refused; the message names the spelling that encodes the product.
// xtc: error "c.matmul(a, b) does not write into the block-scaled tensor 'tensor<mxfp8, 2>' yet: c[.., ..] = a.matmul(b) encodes the product block by block"
#import "Stdio.xc"
i32 main(void)
{
    tensor<mxfp8, 2> c = new tensor<mxfp8, 2>(4, 32);
    tensor<f32, 2> a = new tensor<f32, 2>(4, 8);
    tensor<mxfp8, 2> b = new tensor<mxfp8, 2>(8, 32);
    c.matmul(a, b);
    Stdio.printf("%f\n", (f64)c[0, 0]);
    return 0;
}
