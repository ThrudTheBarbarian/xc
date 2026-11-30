// as<T, R>() takes a tensor's rank, from 1 to 8.
// xtc: error "a tensor's rank is an integer from 1 to 8, not '9'"
#import "Tensor.xc"
i32 main(void)
{
    Tensor* t = new Tensor();
    t.as<f32, 9>();
    return 0;
}
