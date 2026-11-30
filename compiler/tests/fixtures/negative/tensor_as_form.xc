// as<T, R>() names an element type and a rank.
// xtc: error "as<T, R>() names an element type T and a rank R from 1 to 8, as in t.as<f32, 2>()"
#import "Tensor.xc"
i32 main(void)
{
    Tensor* t = new Tensor();
    tensor<f32, 2> m = t.as<f32>();
    return 0;
}
