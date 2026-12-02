// A slice of a tile-scaled tensor keeps its last two dimensions as ranges.
// xtc: error "a slice of the tile-scaled tensor 'tensor<fp8block, 2>' keeps its last two dimensions as ranges, which its tiles cover; convert it first, as in (tensor<f32, 2>)x"
#import "Stdio.xc"
i32 main(void)
{
    tensor<fp8block, 2> q = new tensor<fp8block, 2>(256, 256);
    Stdio.printf("%d\n", (i32)q[3, ..].shape(0));
    return 0;
}
