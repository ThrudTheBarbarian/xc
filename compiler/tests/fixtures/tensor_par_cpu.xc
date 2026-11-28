// tensor_par_cpu.xc — par blocks with tensors that keep the CPU, and say why.
// A block that writes f4 tensor elements: a view's elements need not pair up
// into the bytes one GPU thread owns. A block that reads a tensor's shape:
// its kernel takes each tensor as its elements, offset and strides only.
// Both still give the serial answer on the CPU's threads.
//xtc-na: xt6502, m68k, arm9 — par has no threads there
//xtc-warn: it writes f4 tensor elements, two to a byte
//xtc-warn: it uses a tensor other than by its elements
#import "Stdio.xc"
#import "Par.xc"

i32 main(void)
    {
    tensor<f4, 1> q = new tensor<f4, 1>(64);
    par f4write
        {
        for (u64 i in 0..64)
            q[i] = (f4)((f32)(i % 7) * 0.5);
        }
    f32 s = 0.0;
    for (u64 i = 0; i < 64; i++)
        s = s + (f32)q[i];
    Stdio.printf("f4 sum %f\n", (f64)s);
    tensor<i32, 2> t = new tensor<i32, 2>(16, 8);
    par shaped
        {
        for (u64 i in 0..16)
            for (u64 j in 0..8)
                t[i, j] = (i32)(i * t.shape(1) + j);
        }
    Stdio.printf("t[15, 7] %d\n", t[15, 7]);
    return 0;
    }
