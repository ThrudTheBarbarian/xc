// edges.xc — f16 weights at the edges of the format through Inference.linear
// in k order (#1363): subnormals (smallest and largest), signed zeros, the
// smallest normals and the largest finite values, among ordinary ones. Each
// is widened exactly wherever the product runs (an f16 subnormal is a normal
// f32), so the GPU's skinny kernel and fallback give the CPU's bits. Printed
// as hashes of the result's bits, m = 1 and 3, k order and 64 lanes.
#import "Stdio.xc"
#import "Inference.xc"

u32 gSeed;
f32 rnd(void)
    {
    gSeed = gSeed * (u32)1664525 + (u32)1013904223;
    return (f32)(gSeed >> 8) / 16777216.0 - 0.5;
    }
u64 bitsHash(tensor<f32, 2> c, u64 m, u64 n)
    {
    u64 h = (u64)1469598103934665603;
    for (u64 i = (u64)0; i < m; i = i + (u64)1)
        for (u64 j = (u64)0; j < n; j = j + (u64)1)
            {
            f32 v = c[i, j];
            u32 b = *(u32*)&v;
            h = (h ^ (u64)b) * (u64)1099511628211;
            }
    return h;
    }
i32 main(void)
    {
    gSeed = (u32)7;
    u16 edge[10] = {$0001, $03FF, $8001, $83FF, $0000, $8000, $0400, $8400, $7BFF, $FBFF};
    u64 k = (u64)67;
    u64 n = (u64)1200;
    tensor<f16, 2> w = new tensor<f16, 2>(n, k);
    u16* wb = (u16*)w.data();
    for (u64 i = (u64)0; i < n * k; i = i + (u64)1)
        {
        if (i % (u64)3 == (u64)0)
            wb[i] = edge[(i / (u64)3) % (u64)10];
        else
            {
            f16 v = (f16)rnd();
            wb[i] = *(u16*)&v;
            }
        }
    for (u64 m = (u64)1; m <= (u64)3; m = m + (u64)2)
        {
        tensor<f32, 2> x = new tensor<f32, 2>(m, k);
        for (u64 i = (u64)0; i < m; i = i + (u64)1)
            for (u64 j = (u64)0; j < k; j = j + (u64)1)
                x[i, j] = rnd() * 0.001;
        tensor<f32, 2> c = new tensor<f32, 2>(m, n);
        Inference.linear(c, x, w, false);
        Stdio.printf("m=%d k order: %016llx\n", (i32)m, bitsHash(c, m, n));
        Inference.linear(c, x, w, true);
        Stdio.printf("m=%d 64 lanes: %016llx\n", (i32)m, bitsHash(c, m, n));
        }
    return 0;
    }
