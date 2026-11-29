// An mx block length is a constant from 1 to 256.
// xtc: error "an mx block length is a constant from 1 to 256, not '512'"
#import "Stdio.xc"
i32 main(void)
{
    tensor<mx<i8, 512>, 1> t = new tensor<mx<i8, 512>, 1>(512);
    return 0;
}
