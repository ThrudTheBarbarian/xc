// The blocked axis is a dimension of the tensor.
// xtc: error "the blocked axis of a tensor of rank 2 is a dimension from 0 to 1, not 2"
#import "Stdio.xc"
i32 main(void)
{
    tensor<mx<f4, 32, axis: 2>, 2> t = new tensor<mx<f4, 32, axis: 2>, 2>(4, 32);
    return 0;
}
