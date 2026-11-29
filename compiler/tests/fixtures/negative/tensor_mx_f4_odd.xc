// An f4 block holds an even number of elements, so each starts on a byte.
// xtc: error "an f4 block holds an even number of elements, so each block starts on a byte, not 15"
#import "Stdio.xc"
i32 main(void)
{
    tensor<mx<f4, 15>, 1> t = new tensor<mx<f4, 15>, 1>(30);
    return 0;
}
