// par_tensor_resident.xc — one storage written and read through different
// views, alternately on the GPU and the CPU, so a stale copy on either side
// shows. Every view of a storage is one buffer on the device, and the
// runtime copies it only when the other side has changed it. A block writes
// the transpose of t on the GPU and the CPU reads t; the CPU writes t and a
// block reads a slice of it on the GPU; the GPU writes again and reads back
// through a second view; tensor expressions do the same with a result the
// CPU changes between them. The storages are 512 KB, so the runtime keeps
// track of their copies (XC_PAR_RESIDENT=1 keeps outputs on the device
// too: tests/par/tensor-resident.sh). On a target with no GPU every block
// runs on the CPU, and the output is the same.
//xtc-na: xt6502, m68k — par has no threads there
#import "Stdio.xc"
#import "Par.xc"

#define R 512
#define C 256

i32 main(void)
{
    tensor<f32, 2> t = new tensor<f32, 2>(R, C);
    tensor<f32, 2> v = t.transpose();
    u64 bad = 0;
    // The GPU writes t through its transpose; the CPU reads t.
    par writeview :device(gpu)
        {
        for (u64 i in 0..C)
            for (u64 j in 0..R)
                v[i, j] = (f32)(i * 3 + j);
        }
    for (u64 i = 0; i < R; i++)
        for (u64 j = 0; j < C; j++)
            if (t[i, j] != (f32)(j * 3 + i))
                bad++;
    Stdio.printf("GPU writes the view, CPU reads the base: %lu wrong\n", bad);
    // The CPU writes t; the GPU reads a slice of it.
    for (u64 i = 0; i < R; i++)
        for (u64 j = 0; j < C; j++)
            t[i, j] = t[i, j] + 1.0;
    tensor<f32, 2> w = t[.., 64..192];
    tensor<f32, 2> o = new tensor<f32, 2>(R, 128);
    par readslice :device(gpu)
        {
        for (u64 i in 0..R)
            for (u64 j in 0..128)
                o[i, j] = w[i, j] * 2.0;
        }
    bad = 0;
    for (u64 i = 0; i < R; i++)
        for (u64 j = 0; j < 128; j++)
            if (o[i, j] != ((f32)((j + 64) * 3 + i) + 1.0) * 2.0)
                bad++;
    Stdio.printf("CPU writes the base, GPU reads a slice: %lu wrong\n", bad);
    // The GPU writes the slice, the CPU changes one row, the GPU reads the
    // transpose.
    par writeslice :device(gpu)
        {
        for (u64 i in 0..R)
            for (u64 j in 0..128)
                w[i, j] = (f32)i - (f32)j;
        }
    for (u64 j = 0; j < C; j++)
        t[7, j] = 1000.0;
    tensor<f32, 2> o2 = new tensor<f32, 2>(C, R);
    par readview :device(gpu)
        {
        for (u64 i in 0..C)
            for (u64 j in 0..R)
                o2[i, j] = v[i, j] + 0.5;
        }
    bad = 0;
    for (u64 i = 0; i < R; i++)
        for (u64 j = 0; j < C; j++)
            {
            f32 e = i == 7 ? 1000.0 : (j >= 64 && j < 192 ? (f32)i - (f32)(j - 64) : (f32)(j * 3 + i) + 1.0);
            if (o2[j, i] != e + 0.5)
                bad++;
            }
    Stdio.printf("GPU writes a slice, CPU a row, GPU reads the transpose: %lu wrong\n", bad);
    // Tensor expressions: a result changed by the CPU between two of them.
    tensor<f32, 2> a = new tensor<f32, 2>(R, C);
    for (u64 i = 0; i < R; i++)
        for (u64 j = 0; j < C; j++)
            a[i, j] = (f32)((i + j) % 17);
    tensor<f32, 2> b = a * 2.0 + 1.0;
    tensor<f32, 2> bt = b.transpose();
    for (u64 j = 0; j < C; j++)
        b[3, j] = -1.0;
    tensor<f32, 2> d = bt * 3.0;
    b[.., 0..8] = a[.., 0..8] - 1.0;
    tensor<f32, 2> e2 = b + bt.transpose();
    bad = 0;
    for (u64 i = 0; i < R; i++)
        for (u64 j = 0; j < C; j++)
            {
            f32 bv = i == 3 ? -1.0 : (f32)((i + j) % 17) * 2.0 + 1.0;
            if (d[j, i] != bv * 3.0)
                bad++;
            f32 nb = j < 8 ? (f32)((i + j) % 17) - 1.0 : bv;
            if (e2[i, j] != nb + nb)
                bad++;
            }
    Stdio.printf("tensor expressions around a CPU write: %lu wrong\n", bad);
    return 0;
}
