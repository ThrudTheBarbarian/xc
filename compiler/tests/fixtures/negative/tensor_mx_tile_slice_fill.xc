// A written slice of a tile-scaled tensor must keep whole tiles.
// xtc: error "this slice of 'tensor<mx<f8, 4 x 3, scale: bf16>, 2>' is written, but it does not start and end on its tiles of 4 x 3: a write re-rounds whole tiles, so write a slice of whole tiles"
#import "Stdio.xc"
i32 main(void)
{
    tensor<mx<f8, 4 x 3, scale: bf16>, 2> q = new tensor<mx<f8, 4 x 3, scale: bf16>, 2>(8, 9);
    tensor<f32, 2> a = new tensor<f32, 2>(4, 4);
    q[0..4, 1..5] = a;
    Stdio.printf("%f\n", (f64)q[1, 1]);
    return 0;
}
