// A slice of a tile-scaled tensor off its tile boundaries is a copy, and says so.
// xtc: warn "this slice of 'tensor<mx<f8, 4 x 3, scale: f16>, 2>' does not start and end on its tiles of 4 x 3, so it copies the elements into new tiles"
#import "Stdio.xc"
i32 main(void)
{
    tensor<mx<f8, 4 x 3, scale: f16>, 2> q = new tensor<mx<f8, 4 x 3, scale: f16>, 2>(8, 9);
    tensor<mx<f8, 4 x 3, scale: f16>, 2> c = q[1..5, ..];
    tensor<mx<f8, 4 x 3, scale: f16>, 2> v = q[4.., 3..6];
    Stdio.printf("%d %d\n", (i32)c.shape(0), (i32)v.shape(1));
    return 0;
}
