// A weight freed and another of its size made at once (most likely at the
// same address), with different data: each product on the GPU must use the
// data its weight holds then, not a buffer kept from the freed one (#927).
#import "Stdio.xc"

f32 expect(tensor<f32, 2> a, tensor<f32, 2> b, u64 j)
    {
    f32 s = 0.0;
    for (u64 k = (u64)0; k < (u64)a.shape(1); k = k + (u64)1)
        {
        f32 p = a[0, k] * b[k, j];
        s = s + p;
        }
    return s;
    }

u32 round(tensor<f32, 2> a, u64 kk, u64 n, f32 scale, u64* where)
    {
    tensor<f32, 2> b = new tensor<f32, 2>(kk, n);
    for (u64 k = (u64)0; k < kk; k = k + (u64)1)
        for (u64 j = (u64)0; j < n; j = j + (u64)1)
            b[k, j] = (f32)((k + j * (u64)3) % (u64)11) * scale;
    *where = (u64)b.data();
    tensor<f32, 2> c = a.matmul(b);
    u32 bad = (u32)0;
    for (u64 j = (u64)0; j < n; j = j + (u64)1)
        if (c[0, j] != expect(a, b, j))
            bad = bad + (u32)1;
    return bad;
    }

i32 main(void)
    {
    u64 kk = (u64)512;
    u64 n = (u64)512;
    tensor<f32, 2> a = new tensor<f32, 2>(1, kk);
    for (u64 k = (u64)0; k < kk; k = k + (u64)1)
        a[0, k] = (f32)(k % (u64)5) * 0.25;
    u64 seen[16];
    u32 bad = (u32)0;
    u32 again = (u32)0;
    f32 scale = 0.5;
    for (u32 r = (u32)0; r < (u32)16; r = r + (u32)1)
        {
        bad = bad + round(a, kk, n, scale, &seen[r]);
        for (u32 q = (u32)0; q < r; q = q + (u32)1)
            if (seen[q] == seen[r])
                {
                again = again + (u32)1;
                break;
                }
        scale = scale + 0.75;
        }
    Stdio.printf("wrong elements %u\n", bad);
    Stdio.error(String.withFormat("weights at an address used before: %u of 16\n", again));
    return 0;
    }
