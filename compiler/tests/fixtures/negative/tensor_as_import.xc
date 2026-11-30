// as<T, R>() is Tensor's method: a unit without Tensor.xc is told to import it.
// xtc: error "as<T, R>() is a method of Tensor, which this unit does not import"
#import "Foundation.xc"
i32 main(void)
{
    Object* o = new Object();
    tensor<f32, 1> v = o.as<f32, 1>();
    return 0;
}
