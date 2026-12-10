// A weight saved to a safetensors file and loaded (mapped) again: a product
// on the GPU binds it where it lies in the mapping (#927), and its result is
// the CPU loop's.
#import "Stdio.xc"
#import "Tensor.xc"

i32 run(void) throws
    {
    u64 kk = (u64)512;
    u64 n = (u64)2048;
    tensor<f32, 2> b = new tensor<f32, 2>(kk, n);
    for (u64 k = (u64)0; k < kk; k = k + (u64)1)
        for (u64 j = (u64)0; j < n; j = j + (u64)1)
            b[k, j] = (f32)((k * (u64)7 + j) % (u64)13) * 0.125;
    Map<String, Tensor>* out = new Map();
    out.set(String.withCString("w"), Tensor.of(b));
    Tensor.save(out, "mapped_weight.safetensors");
    Map<String, Tensor>* m = Tensor.load("mapped_weight.safetensors");
    tensor<f32, 2> w = m.get(String.withCString("w")).as<f32, 2>();
    tensor<f32, 2> a = new tensor<f32, 2>(1, kk);
    for (u64 k = (u64)0; k < kk; k = k + (u64)1)
        a[0, k] = (f32)(k % (u64)5) * 0.25;
    tensor<f32, 2> c = a.matmul(w);
    u32 bad = (u32)0;
    for (u64 j = (u64)0; j < n; j = j + (u64)1)
        {
        f32 s = 0.0;
        for (u64 k = (u64)0; k < kk; k = k + (u64)1)
            {
            f32 p = a[0, k] * b[k, j];
            s = s + p;
            }
        if (c[0, j] != s)
            bad = bad + (u32)1;
        }
    Stdio.printf("wrong elements %u\n", bad);
    return 0;
    }

i32 main(void)
    {
    try
        {
        return run();
        }
    catch (e)
        {
        Stdio.printf("the weight could not be saved or loaded\n");
        }
    return 1;
    }
