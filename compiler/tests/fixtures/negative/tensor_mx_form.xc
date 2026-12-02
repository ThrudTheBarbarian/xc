// mx takes an element type and a block length, and perhaps an axis.
// xtc: error "a block-scaled format is written mx<E, B>, mx<E, B, axis: n> or mx<E, R x C, scale: S>, as in mx<f4, 32>"
#import "Stdio.xc"
i32 main(void)
{
    tensor<mx<f4>, 1> t;
    return 0;
}
