// An mx element is f8 (E4M3), f8:pack(e5m2), f4 or i8.
// xtc: error "an mx element type is f8:pack(e4m3), f8:pack(e5m2), f4 or i8, not 'f16'"
#import "Stdio.xc"
i32 main(void)
{
    tensor<mx<f16, 32>, 1> t = new tensor<mx<f16, 32>, 1>(32);
    return 0;
}
