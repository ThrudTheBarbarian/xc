// as<T, R>() takes a tensor's element type.
// xtc: error "a tensor's elements are integers, bool, f64, f32, f16, bf16, f8, f4 or a pack of these, not 'Point'"
#import "Tensor.xc"
class Point
{
    i32 x;
}
i32 main(void)
{
    Tensor* t = new Tensor();
    t.as<Point, 2>();
    return 0;
}
