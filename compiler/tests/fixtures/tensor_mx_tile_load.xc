// tensor_mx_tile_load.xc — tile-scaled tensors from safetensors files, as
// the block-FP8 checkpoints keep them: an F8_E4M3 weight `<x>` beside a
// `<x>_scale_inv` (BF16 or F32) of one scale per 128 x 128 tile, rounded up
// at the edges, and DeepSeek's naming, `<y>.weight` beside `<y>.scale`
// (F8_E8M0 here as U8, 32 x 32 tiles). Tensor.combineMx pairs them, from the
// shapes or from config.json's weight_block_size; each element is its F8
// value times its tile's scale (the checkpoints' scale_inv multiplies),
// checked against a loop over the two saved tensors. An MXFP8 pair (blocks
// of 32 along the last dimension) still combines as mxfp8, and Tensor.mx
// says what it wants when the shapes fit neither.
//xtc-na: xt6502 — a tensor value is wider than the 16 bytes it returns by value
#import "Stdio.xc"
#import "Tensor.xc"

u32 gSeed;
u32 gBad;

f32 next(void)
    {
    gSeed = gSeed * 1103515245 + 12345;
    return (f32)((i32)((gSeed >> 8) & 1023) - 512) / 128.0;
    }

tensor<f32, 2> source(u64 r, u64 c)
    {
    tensor<f32, 2> a = new tensor<f32, 2>(r, c);
    for (u64 i = 0; i < r; i++) : serial
        for (u64 j = 0; j < c; j++) : serial
            a[i, j] = next();
    return a;
    }

// The loaded tensor's values against elements times their tiles' scales.
void check(tensor<f32, 2> got, tensor<f32, 2> el, tensor<f32, 2> sc, u64 tr, u64 tc)
    {
    for (u64 i = 0; i < got.shape(0); i++) : serial
        for (u64 j = 0; j < got.shape(1); j++) : serial
            if (got[i, j] != el[i, j] * sc[i / tr, j / tc])
                gBad = gBad + 1;
    }

void run(void) throws
    {
    gSeed = 77;
    // The parts as a checkpoint has them: quantised here, saved apart.
    tensor<fp8block, 2> qa = (tensor<fp8block, 2>)source(300, 200);
    tensor<fp8block32, 2> qb = (tensor<fp8block32, 2>)source(130, 260);
    tensor<mx<f8, 32 x 32>, 2> qc = (tensor<mx<f8, 32 x 32>, 2>)source(70, 96);
    tensor<mxfp8, 2> qd = (tensor<mxfp8, 2>)source(4, 64);
    Map<String, Tensor>* m = new Map();
    m.set(String.withCString("a"), Tensor.of(qa.elements()));
    m.set(String.withCString("a_scale_inv"), Tensor.of(qa.scales()));
    m.set(String.withCString("b"), Tensor.of(qb.elements()));
    m.set(String.withCString("b_scale_inv"), Tensor.of(qb.scales()));
    m.set(String.withCString("c.weight"), Tensor.of(qc.elements()));
    m.set(String.withCString("c.scale"), Tensor.of(qc.scales()));
    m.set(String.withCString("d"), Tensor.of(qd.elements()));
    m.set(String.withCString("d_scale_inv"), Tensor.of(qd.scales()));
    m.set(String.withCString("norm"), Tensor.of(source(1, 8)));
    Tensor.save(m, String.withCString("tmp/mx_tile.safetensors"));
    Files.writeText(String.withCString("tmp/mx_tile_config.json"),
                    String.withCString("{\"quantization_config\": {\"quant_method\": \"fp8\", \"weight_block_size\": [128, 128]}}"));

    Map<String, Tensor>* raw = Tensor.load("tmp/mx_tile.safetensors");
    Map<String, Tensor>* t = Tensor.combineMx(raw);
    Array* keys = t.allKeys();
    Stdio.printf("%d tensors, %d after combining\n", (i32)raw.count(), (i32)t.count());
    for (u32 k = 0; k < keys.count(); k++)
        {
        Tensor* x = t.get((String*)keys.get(k));
        Stdio.printf("  %s: %s [%d, %d]\n", x.name().cString(), x.elementType().cString(), (i32)x.shape(0), (i32)x.shape(1));
        }
    check((tensor<f32, 2>)t.get(String.withCString("a")).as<fp8block, 2>(), (tensor<f32, 2>)qa.elements(),
          (tensor<f32, 2>)qa.scales(), 128, 128);
    check((tensor<f32, 2>)t.get(String.withCString("b")).as<fp8block32, 2>(), (tensor<f32, 2>)qb.elements(),
          (tensor<f32, 2>)qb.scales(), 128, 128);
    tensor<f32, 2> cs = new tensor<f32, 2>(3, 3);
    tensor<u8, 2> cb = qc.scales();
    for (u64 i = 0; i < 3; i++) : serial
        for (u64 j = 0; j < 3; j++) : serial
            {
            f32 p = 1.0;
            for (i32 e = 127; e < (i32)cb[i, j]; e++) : serial
                p = p * 2.0;
            for (i32 e = (i32)cb[i, j]; e < 127; e++) : serial
                p = p / 2.0;
            cs[i, j] = p;
            }
    check((tensor<f32, 2>)t.get(String.withCString("c.weight")).as<mx<f8, 32 x 32>, 2>(), (tensor<f32, 2>)qc.elements(), cs, 32, 32);
    tensor<f32, 2> dd = (tensor<f32, 2>)t.get(String.withCString("d")).as<mxfp8, 2>();
    tensor<f32, 2> dw = (tensor<f32, 2>)qd;
    for (u64 i = 0; i < 4; i++) : serial
        for (u64 j = 0; j < 64; j++) : serial
            if (dd[i, j] != dw[i, j])
                gBad = gBad + 1;
    Stdio.printf("combined: %d mismatches\n", (i32)gBad);
    gBad = 0;

    // The tile from config.json, and from the shapes by Tensor.mx.
    String* cfg = String.withCString("tmp/mx_tile_config.json");
    Stdio.printf("weight_block_size [%d, %d]\n", (i32)Tensor.weightBlockSize(cfg, 0), (i32)Tensor.weightBlockSize(cfg, 1));
    Map<String, Tensor>* t2 = Tensor.combineMx(raw, String.withCString("tmp/mx_tile_config.json"));
    Stdio.printf("with the config: %s\n", t2.get(String.withCString("a")).elementType().cString());
    Tensor* direct = Tensor.mx(raw.get(String.withCString("b")), raw.get(String.withCString("b_scale_inv")));
    Stdio.printf("Tensor.mx: %s\n", direct.elementType().cString());
    Tensor* t3 = Tensor.mxTiles(raw.get(String.withCString("c.weight")), raw.get(String.withCString("c.scale")), 32, 32);
    Stdio.printf("Tensor.mxTiles: %s\n", t3.elementType().cString());
    try
        {
        Tensor.mxTiles(raw.get(String.withCString("a")), raw.get(String.withCString("a_scale_inv")), 64, 64);
        }
    catch (TensorError e)
        {
        Stdio.printf("error: %s\n", e.message().cString());
        }
    }

i32 main(void)
    {
    try
        {
        run();
        }
    catch (TensorError e)
        {
        Stdio.printf("error: %s\n", e.message().cString());
        }
    Stdio.printf("storages left: %d\n", (i32)TensorStorage.live());
    return 0;
    }
