// mandel.xc — the Python tutorial's library: Mandelbrot escape counts over
// an image, one par block. Built with xcc --emit-python, it is a Python
// module, and the image comes back to Python as a numpy array, uncopied.
#import "Par.xc"

extern tensor<u16, 2> escapes(f32 x0, f32 y0, f32 step, u32 w, u32 h, u32 limit)
    {
    tensor<u16, 2> out = new tensor<u16, 2>((u64)h, (u64)w);
    // A par block in a library reaches a tensor's elements through its
    // pointer. One item for each pixel, written at its own index; the
    // arithmetic exactly as written, as numpy does it.
    u16* p = out.data();
    u64 count = (u64)w * (u64)h;
    par :goal(accuracy)
        {
        for (u64 i in 0..count)
            {
            f32 cr = x0 + (f32)(i % (u64)w) * step;
            f32 ci = y0 + (f32)(i / (u64)w) * step;
            f32 zr = 0.0;
            f32 zi = 0.0;
            u32 n = 0;
            while (n < limit && zr * zr + zi * zi <= 4.0)
                {
                f32 t = zr * zr - zi * zi + cr;
                zi = 2.0 * zr * zi + ci;
                zr = t;
                n++;
                }
            p[i] = (u16)n;
            }
        }
    return out;
    }
