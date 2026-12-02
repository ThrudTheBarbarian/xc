// A 1-D block keeps the OCP scale; other scale types need tiles.
// xtc: error "a block of B elements, mx<E, B>, takes the OCP scale e8m0; a scale of type bf16 needs R x C tiles, as in mx<f8, 128 x 128, scale: bf16>"
#import "Stdio.xc"
i32 main(void)
{
    tensor<mx<f8, 32, scale: bf16>, 2> q = new tensor<mx<f8, 32, scale: bf16>, 2>(8, 64);
    Stdio.printf("%f\n", (f64)q[3, 3]);
    return 0;
}
