// A tile-scaled tensor takes no transpose yet: its scales cover tiles of the last two dimensions.
// xtc: error "the tile-scaled tensor 'tensor<fp8block32, 2>' takes no transpose() yet: its scales cover tiles of its last two dimensions; convert it first, as in (tensor<f32, 2>)x"
#import "Stdio.xc"
i32 main(void)
{
    tensor<fp8block32, 2> q = new tensor<fp8block32, 2>(256, 256);
    tensor<fp8block32, 2> t = q.transpose();
    Stdio.printf("%f\n", (f64)t[3, 3]);
    return 0;
}
