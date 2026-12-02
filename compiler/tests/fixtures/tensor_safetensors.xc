// tensor_safetensors.xc — Tensor and safetensors files: the fixture writes
// each file's bytes itself, then loads it.
//
//   D  every dtype: its values through as<T, R>(), dtype(), elementType(),
//      rank, shapes and strides; a scalar, empty tensors, the dtypes with no
//      element type
//   M  the metadata map, shared by every tensor of a file
//   W  a write to a loaded tensor changes the program's copy, not the file
//   R  round trips: Tensor.of + save + load gives the values back (a
//      transposed view and an f4 view at an odd offset among them), and a
//      file saved, loaded and saved again is the same bytes; a file in the
//      reference writer's layout saves back byte for byte
//   X  block-scaled tensors from `_blocks` / `_scales` pairs (Tensor.mx)
//   H  hostile and broken files, each refused with a TensorError naming
//      what is wrong, and save's refusals
//
// Files go in tmp/ (ignored by git) and are overwritten on every run.
//
//xtc-na: xt6502 — a tensor value is wider than the 16 bytes it returns by value
#import "Stdio.xc"
#import "Files.xc"
#import "Tensor.xc"

// ── Writing files ────────────────────────────────────────────────────────

// A safetensors file: the header's length, the header, the data.
bool writeFile(u8* path, u8* header, Data* data)
    {
    Data* f = new Data();
    u64 n = 0;
    while (header[n] != 0)
        n = n + 1;
    for (u32 k = 0; k < 8; k++)
        f.appendByte((u8)((n >> (8 * k)) & $FF));
    f.appendBytes(header, (u32)n);
    if (data != (Data*)0)
        f.append(data);
    return Files.writeData(String.withCString(path), f);
    }

// The raw bytes of a file.
bool writeRaw(u8* path, u8* bytes, u32 n)
    {
    return Files.writeData(String.withCString(path), Data.withBytes(bytes, n));
    }

void putLE(Data* d, u64 v, u32 bytes)
    {
    for (u32 k = 0; k < bytes; k++)
        d.appendByte((u8)((v >> (8 * k)) & $FF));
    }

void putF32(Data* d, f32 v)
    {
    f32 x = v;
    putLE(d, (u64)*(u32*)&x, 4);
    }

void putF64(Data* d, f64 v)
    {
    f64 x = v;
    putLE(d, *(u64*)&x, 8);
    }

Map<String, Tensor>* loadOrNull(u8* path)
    {
    try
        {
        return Tensor.load(path);
        }
    catch (TensorError e)
        {
        Stdio.printf("  error: %s\n", e.message().cString());
        }
    return (Map<String, Tensor>*)0;
    }

Tensor* get(Map<String, Tensor>* w, u8* name)
    {
    return w.get(String.withCString(name));
    }

void describe(Tensor* t)
    {
    String* et = t.elementType();
    Stdio.printf("%s: %s %s rank %d [", t.name().cString(), t.dtype().cString(), et == (String*)0 ? "-" : et.cString(),
                 (i32)t.rank);
    for (u64 k = 0; k < t.rank; k++)
        Stdio.printf(k == 0 ? "%d" : ", %d", (i32)t.shape(k));
    Stdio.printf("] strides [");
    for (u64 k = 0; k < t.rank; k++)
        Stdio.printf(k == 0 ? "%d" : ", %d", (i32)t.stride(k));
    Stdio.printf("] count %d bytes %d\n", (i32)t.count(), (i32)t.byteCount());
    }

bool sameFiles(u8* a, u8* b)
    {
    Data* x = Files.readData(String.withCString(a));
    Data* y = Files.readData(String.withCString(b));
    return x != (Data*)0 && y != (Data*)0 && x.equals(y);
    }

// ── D: every dtype ───────────────────────────────────────────────────────

void dtypes(void)
    {
    Stdio.printf("D: every dtype\n");
    Data* d = new Data();
    String* h = String.withCString("{");
    u64 at = 0;
    // name, dtype, shape, bytes: each tensor's data follows the last.
    putF64(d, 1.5);
    putF64(d, -2.25);
    putF64(d, 1.0e300);
    putF64(d, 0.0);
    h.appendCString("\"f64\":{\"dtype\":\"F64\",\"shape\":[4],\"data_offsets\":[0,32]},");
    putF32(d, 0.5);
    putF32(d, -3.0);
    putF32(d, 1.0e30);
    putF32(d, 7.0);
    putF32(d, 8.0);
    putF32(d, 9.0);
    h.appendCString("\"f32\":{\"dtype\":\"F32\",\"shape\":[2,3],\"data_offsets\":[32,56]},");
    putLE(d, $3C00, 2);
    putLE(d, $C000, 2);
    putLE(d, $7BFF, 2);
    putLE(d, $0001, 2);
    h.appendCString("\"f16\":{\"dtype\":\"F16\",\"shape\":[4],\"data_offsets\":[56,64]},");
    putLE(d, $3F80, 2);
    putLE(d, $C040, 2);
    putLE(d, $4120, 2);
    putLE(d, $0000, 2);
    h.appendCString("\"bf16\":{\"dtype\":\"BF16\",\"shape\":[4],\"data_offsets\":[64,72]},");
    putLE(d, $38, 1);
    putLE(d, $C0, 1);
    putLE(d, $7E, 1);
    putLE(d, $01, 1);
    h.appendCString("\"e4m3\":{\"dtype\":\"F8_E4M3\",\"shape\":[4],\"data_offsets\":[72,76]},");
    putLE(d, $3C, 1);
    putLE(d, $C0, 1);
    putLE(d, $7B, 1);
    putLE(d, $01, 1);
    h.appendCString("\"e5m2\":{\"dtype\":\"F8_E5M2\",\"shape\":[4],\"data_offsets\":[76,80]},");
    putLE(d, $FFFFFFFFFFFFFFFF, 8);
    putLE(d, $10000000000, 8);
    h.appendCString("\"i64\":{\"dtype\":\"I64\",\"shape\":[2],\"data_offsets\":[80,96]},");
    putLE(d, $FFFFFFFE, 4);
    putLE(d, $7FFFFFFF, 4);
    h.appendCString("\"i32\":{\"dtype\":\"I32\",\"shape\":[2],\"data_offsets\":[96,104]},");
    putLE(d, $8000, 2);
    putLE(d, $0102, 2);
    h.appendCString("\"i16\":{\"dtype\":\"I16\",\"shape\":[2],\"data_offsets\":[104,108]},");
    putLE(d, $80, 1);
    putLE(d, $7F, 1);
    h.appendCString("\"i8\":{\"dtype\":\"I8\",\"shape\":[2],\"data_offsets\":[108,110]},");
    putLE(d, $FF, 1);
    putLE(d, $10, 1);
    h.appendCString("\"u8\":{\"dtype\":\"U8\",\"shape\":[2],\"data_offsets\":[110,112]},");
    putLE(d, $FFFF, 2);
    putLE(d, $1234, 2);
    h.appendCString("\"u16\":{\"dtype\":\"U16\",\"shape\":[2],\"data_offsets\":[112,116]},");
    putLE(d, $FFFFFFFF, 4);
    putLE(d, $12345678, 4);
    h.appendCString("\"u32\":{\"dtype\":\"U32\",\"shape\":[2],\"data_offsets\":[116,124]},");
    putLE(d, $FFFFFFFFFFFFFFFF, 8);
    putLE(d, $123456789ABCDEF0, 8);
    h.appendCString("\"u64\":{\"dtype\":\"U64\",\"shape\":[2],\"data_offsets\":[124,140]},");
    putLE(d, 0, 1);
    putLE(d, 1, 1);
    putLE(d, 1, 1);
    h.appendCString("\"bool\":{\"dtype\":\"BOOL\",\"shape\":[3],\"data_offsets\":[140,143]},");
    // f4: 0.5 and 1 in the first byte (low nibble first), 6 and -6 in the second.
    putLE(d, $21, 1);
    putLE(d, $F7, 1);
    h.appendCString("\"f4\":{\"dtype\":\"F4\",\"shape\":[4],\"data_offsets\":[143,145]},");
    putLE(d, 127, 1);
    putLE(d, 130, 1);
    h.appendCString("\"e8m0\":{\"dtype\":\"F8_E8M0\",\"shape\":[2],\"data_offsets\":[145,147]},");
    putLE(d, $FFFFFF, 3);
    h.appendCString("\"f6\":{\"dtype\":\"F6_E2M3\",\"shape\":[4],\"data_offsets\":[147,150]},");
    putF32(d, 1.0);
    putF32(d, -1.0);
    h.appendCString("\"c64\":{\"dtype\":\"C64\",\"shape\":[1],\"data_offsets\":[150,158]},");
    putF32(d, 42.0);
    h.appendCString("\"scalar\":{\"dtype\":\"F32\",\"shape\":[],\"data_offsets\":[158,162]},");
    h.appendCString("\"empty\":{\"dtype\":\"F32\",\"shape\":[0],\"data_offsets\":[162,162]},");
    h.appendCString("\"empty2\":{\"dtype\":\"I32\",\"shape\":[2,0],\"data_offsets\":[162,162]}}");
    at = 162;
    if (!writeFile("tmp/st_dtypes.safetensors", h.cString(), d) || d.length() != (u32)at)
        Stdio.printf("  cannot write the file\n");
    Map<String, Tensor>* w = loadOrNull("tmp/st_dtypes.safetensors");
    if (w == (Map<String, Tensor>*)0)
        return;
    Stdio.printf("  %d tensors, in the order of their data:", (i32)w.count());
    Array* keys = w.allKeys();
    for (u32 k = 0; k < keys.count(); k++)
        Stdio.printf(" %s", ((String*)keys.get(k)).cString());
    Stdio.printf("\n");
    for (u32 k = 0; k < keys.count(); k++)
        {
        Stdio.printf("  ");
        describe(w.get((String*)keys.get(k)));
        }
    tensor<f64, 1> a = get(w, "f64").as<f64, 1>();
    Stdio.printf("  f64 %f %f %d %f\n", a[0], a[1], a[2] == 1.0e300 ? 1 : 0, a[3]);
    tensor<f32, 2> b = get(w, "f32").as<f32, 2>();
    Stdio.printf("  f32 %f %f %d %f %f %f\n", (f64)b[0, 0], (f64)b[0, 1], b[0, 2] == (f32)1.0e30 ? 1 : 0, (f64)b[1, 0],
                 (f64)b[1, 1], (f64)b[1, 2]);
    tensor<f16, 1> c = get(w, "f16").as<f16, 1>();
    Stdio.printf("  f16 %f %f %f %d\n", (f64)c[0], (f64)c[1], (f64)c[2], (f64)c[3] == 5.9604644775390625e-8 ? 1 : 0);
    tensor<bf16, 1> e = get(w, "bf16").as<bf16, 1>();
    Stdio.printf("  bf16 %f %f %f %f\n", (f64)e[0], (f64)e[1], (f64)e[2], (f64)e[3]);
    tensor<f8, 1> f = get(w, "e4m3").as<f8, 1>();
    Stdio.printf("  e4m3 %f %f %f %d\n", (f64)f[0], (f64)f[1], (f64)f[2], (f64)f[3] == 0.001953125 ? 1 : 0);
    tensor<f8:pack(e5m2), 1> g = get(w, "e5m2").as<f8:pack(e5m2), 1>();
    Stdio.printf("  e5m2 %f %f %f %d\n", (f64)g[0], (f64)g[1], (f64)g[2], (f64)g[3] == 0.0000152587890625 ? 1 : 0);
    tensor<i64, 1> i = get(w, "i64").as<i64, 1>();
    Stdio.printf("  i64 %s %s\n", String.withI64(i[0]).cString(), String.withI64(i[1]).cString());
    tensor<i32, 1> j = get(w, "i32").as<i32, 1>();
    Stdio.printf("  i32 %s %s\n", String.withI64((i64)j[0]).cString(), String.withI64((i64)j[1]).cString());
    tensor<i16, 1> l = get(w, "i16").as<i16, 1>();
    Stdio.printf("  i16 %d %d\n", (i32)l[0], (i32)l[1]);
    tensor<i8, 1> m = get(w, "i8").as<i8, 1>();
    Stdio.printf("  i8 %d %d\n", (i32)m[0], (i32)m[1]);
    tensor<u8, 1> n = get(w, "u8").as<u8, 1>();
    Stdio.printf("  u8 %d %d\n", (i32)n[0], (i32)n[1]);
    tensor<u16, 1> o = get(w, "u16").as<u16, 1>();
    Stdio.printf("  u16 %d %d\n", (i32)o[0], (i32)o[1]);
    tensor<u32, 1> p = get(w, "u32").as<u32, 1>();
    Stdio.printf("  u32 %s %s\n", String.withU64((u64)p[0]).cString(), String.withU64((u64)p[1]).cString());
    tensor<u64, 1> q = get(w, "u64").as<u64, 1>();
    Stdio.printf("  u64 %s %s\n", String.withU64(q[0]).cString(), String.withU64(q[1]).cString());
    tensor<bool, 1> r = get(w, "bool").as<bool, 1>();
    Stdio.printf("  bool %d %d %d\n", r[0] ? 1 : 0, r[1] ? 1 : 0, r[2] ? 1 : 0);
    tensor<f4, 1> s = get(w, "f4").as<f4, 1>();
    Stdio.printf("  f4 %f %f %f %f\n", (f64)s[0], (f64)s[1], (f64)s[2], (f64)s[3]);
    tensor<u8, 1> u = get(w, "e8m0").as<u8, 1>();
    Stdio.printf("  e8m0 %d %d\n", (i32)u[0], (i32)u[1]);
    tensor<f32, 1> z = get(w, "empty").as<f32, 1>();
    tensor<i32, 2> z2 = get(w, "empty2").as<i32, 2>();
    Stdio.printf("  empty %d, %d x %d\n", (i32)z.count, (i32)z2.shape(0), (i32)z2.shape(1));
    u8* sb = get(w, "scalar").bytes();
    Stdio.printf("  scalar %f\n", (f64)*(f32*)sb);
    u8* f6 = get(w, "f6").bytes();
    Stdio.printf("  f6 bytes %d %d %d\n", (i32)f6[0], (i32)f6[1], (i32)f6[2]);
    }

// ── M and W: metadata, writes ────────────────────────────────────────────

void metadataAndWrites(void)
    {
    Stdio.printf("M: metadata\n");
    Data* d = new Data();
    putF32(d, 1.0);
    putF32(d, 2.0);
    putF32(d, 3.0);
    putF32(d, 4.0);
    writeFile("tmp/st_meta.safetensors",
              "{\"x\":{\"dtype\":\"F32\",\"shape\":[2],\"data_offsets\":[0,8]},\"__metadata__\":{\"format\":\"pt\","
              "\"note\":\"tab\\there, \\\"quoted\\\", \\u00e9 \\ud83d\\ude00\"},"
              "\"y\":{\"dtype\":\"F32\",\"shape\":[2],\"data_offsets\":[8,16],\"extra\":[1,{\"a\":null}]}}",
              d);
    Map<String, Tensor>* w = loadOrNull("tmp/st_meta.safetensors");
    if (w == (Map<String, Tensor>*)0)
        return;
    Tensor* x = get(w, "x");
    Map<String, String>* m = x.metadata();
    Stdio.printf("  %d keys, format %s, shared %d\n", (i32)m.count(), m.get(String.withCString("format")).cString(),
                 m == get(w, "y").metadata() ? 1 : 0);
    String* note = m.get(String.withCString("note"));
    Stdio.printf("  note:");
    for (u32 k = 0; k < note.byteLength(); k++)
        Stdio.printf(" %d", (i32)note.byteAt(k));
    Stdio.printf("\n");

    Stdio.printf("W: writes\n");
    tensor<f32, 1> y = get(w, "y").as<f32, 1>();
    y[1] = 40.0;
    tensor<f32, 1> y2 = get(w, "y").as<f32, 1>();
    Map<String, Tensor>* again = loadOrNull("tmp/st_meta.safetensors");
    tensor<f32, 1> y3 = get(again, "y").as<f32, 1>();
    Stdio.printf("  written %f, seen through another view %f, in the file %f\n", (f64)y[1], (f64)y2[1], (f64)y3[1]);
    }

// ── R: round trips ───────────────────────────────────────────────────────

void roundTrips(void)
    {
    Stdio.printf("R: round trips\n");
    tensor<f32, 2> m = new tensor<f32, 2>(3, 4);
    for (u64 i = 0; i < 3; i++)
        for (u64 j = 0; j < 4; j++)
            m[i, j] = (f32)(i * 10 + j);
    tensor<i16, 1> v = new tensor<i16, 1>(5);
    for (u64 i = 0; i < 5; i++)
        v[i] = (i16)(i * i) - 7;
    tensor<f4, 1> q = new tensor<f4, 1>(9);
    q[1] = 0.5;
    q[2] = 1.0;
    q[3] = -6.0;
    q[4] = 3.0;
    tensor<bf16, 2> e = new tensor<bf16, 2>(2, 2);
    e[1, 0] = 2.5;
    Map<String, Tensor>* out = new Map();
    out.set(String.withCString("m"), Tensor.of(m));
    out.set(String.withCString("mt"), Tensor.of(m.transpose()));
    out.set(String.withCString("v"), Tensor.of(v));
    out.set(String.withCString("q"), Tensor.of(q[1..5]));
    out.set(String.withCString("e"), Tensor.of(e));
    Tensor* tm = out.get(String.withCString("m"));
    tm.metadata().set(String.withCString("made by"), String.withCString("tensor_safetensors"));
    try
        {
        Tensor.save(out, "tmp/st_round1.safetensors");
        Map<String, Tensor>* back = Tensor.load("tmp/st_round1.safetensors");
        Array* keys = back.allKeys();
        Stdio.printf("  saved in the order");
        for (u32 k = 0; k < keys.count(); k++)
            Stdio.printf(" %s", ((String*)keys.get(k)).cString());
        Stdio.printf("\n");
        tensor<f32, 2> mt = get(back, "mt").as<f32, 2>();
        Stdio.printf("  mt %d x %d: %f %f %f\n", (i32)mt.shape(0), (i32)mt.shape(1), (f64)mt[0, 2], (f64)mt[3, 1],
                     (f64)mt[2, 0]);
        tensor<i16, 1> vb = get(back, "v").as<i16, 1>();
        Stdio.printf("  v %d %d %d\n", (i32)vb[0], (i32)vb[3], (i32)vb[4]);
        tensor<f4, 1> qb = get(back, "q").as<f4, 1>();
        Stdio.printf("  q %d: %f %f %f %f\n", (i32)qb.count, (f64)qb[0], (f64)qb[1], (f64)qb[2], (f64)qb[3]);
        tensor<bf16, 2> eb = get(back, "e").as<bf16, 2>();
        Stdio.printf("  e %f, metadata %s\n", (f64)eb[1, 0],
                     get(back, "e").metadata().get(String.withCString("made by")).cString());
        Tensor.save(back, "tmp/st_round2.safetensors");
        Map<String, Tensor>* back2 = Tensor.load("tmp/st_round2.safetensors");
        Tensor.save(back2, "tmp/st_round3.safetensors");
        Stdio.printf("  saved, loaded and saved again: %s\n",
                     sameFiles("tmp/st_round1.safetensors", "tmp/st_round2.safetensors") &&
                             sameFiles("tmp/st_round2.safetensors", "tmp/st_round3.safetensors")
                         ? "the same bytes"
                         : "DIFFERENT");
        // The reference writer's layout: the larger elements first, then by
        // name; the metadata first, its keys in order; spaces to a multiple
        // of 8.
        Data* d = new Data();
        putF64(d, 1.0);
        putF32(d, 2.0);
        putF32(d, 3.0);
        putLE(d, 9, 1);
        writeFile("tmp/st_reference.safetensors",
                  "{\"__metadata__\":{\"a\":\"1\",\"b\":\"2\"},\"d\":{\"dtype\":\"F64\",\"shape\":[1],\"data_offsets\":[0,8]},"
                  "\"a\":{\"dtype\":\"F32\",\"shape\":[1],\"data_offsets\":[8,12]},\"b\":{\"dtype\":\"F32\",\"shape\":[1],"
                  "\"data_offsets\":[12,16]},\"c\":{\"dtype\":\"U8\",\"shape\":[1],\"data_offsets\":[16,17]}}      ",
                  d);
        Tensor.save(Tensor.load("tmp/st_reference.safetensors"), "tmp/st_reference2.safetensors");
        Stdio.printf("  the reference layout saved back: %s\n",
                     sameFiles("tmp/st_reference.safetensors", "tmp/st_reference2.safetensors") ? "the same bytes"
                                                                                               : "DIFFERENT");
        }
    catch (TensorError err)
        {
        Stdio.printf("  error: %s\n", err.message().cString());
        }
    }

// ── X: block-scaled tensors ──────────────────────────────────────────────

void blockScaled(void)
    {
    Stdio.printf("X: block-scaled tensors\n");
    // Two rows of two blocks: the f4 codes 0..15 twice, then 1s; scales
    // 2^0, 2^1, 2^-1, 2^3.
    Data* d = new Data();
    for (u32 b = 0; b < 4; b++)
        for (u32 k = 0; k < 16; k++)
            d.appendByte(b == 3 ? (u8)$22 : (u8)(((2 * k + 1) % 16) << 4 | (2 * k) % 16));
    d.appendByte(127);
    d.appendByte(128);
    d.appendByte(126);
    d.appendByte(130);
    for (u32 k = 0; k < 64; k++)
        d.appendByte((u8)k);
    d.appendByte(127);
    d.appendByte(129);
    // An MXFP8 checkpoint's pair, `u` and `u_scale_inv` (U8, one per 32):
    // combined. A block-FP8 pair, `b` with a BF16 `b_scale_inv` of one scale
    // per tile: combined into tiles, the tile the shapes say (64 x 64).
    for (u32 k = 0; k < 64; k++)
        d.appendByte((u8)k);
    d.appendByte(128);
    d.appendByte(125);
    for (u32 k = 0; k < 128; k++)
        d.appendByte((u8)(k % 64));
    d.appendByte($80);
    d.appendByte($3F);
    writeFile("tmp/st_mx.safetensors",
              "{\"w_blocks\":{\"dtype\":\"U8\",\"shape\":[2,2,16],\"data_offsets\":[0,64]},"
              "\"w_scales\":{\"dtype\":\"U8\",\"shape\":[2,2],\"data_offsets\":[64,68]},"
              "\"v\":{\"dtype\":\"F8_E4M3\",\"shape\":[1,64],\"data_offsets\":[68,132]},"
              "\"v_scales\":{\"dtype\":\"F8_E8M0\",\"shape\":[1,2],\"data_offsets\":[132,134]},"
              "\"u\":{\"dtype\":\"F8_E4M3\",\"shape\":[1,64],\"data_offsets\":[134,198]},"
              "\"u_scale_inv\":{\"dtype\":\"U8\",\"shape\":[1,2],\"data_offsets\":[198,200]},"
              "\"b\":{\"dtype\":\"F8_E4M3\",\"shape\":[2,64],\"data_offsets\":[200,328]},"
              "\"b_scale_inv\":{\"dtype\":\"BF16\",\"shape\":[1,1],\"data_offsets\":[328,330]}}",
              d);
    try
        {
        Map<String, Tensor>* raw = Tensor.load("tmp/st_mx.safetensors");
        Map<String, Tensor>* w = Tensor.combineMx(raw);
        Array* keys = w.allKeys();
        Stdio.printf("  combined:");
        for (u32 k = 0; k < keys.count(); k++)
            Stdio.printf(" %s", ((String*)keys.get(k)).cString());
        Stdio.printf("\n  ");
        describe(get(w, "w"));
        tensor<mxfp4, 2> q = get(w, "w").as<mxfp4, 2>();
        Stdio.printf("  w[0, 1] %f w[0, 15] %f w[0, 47] %f w[1, 7] %f w[1, 63] %f\n", (f64)q[0, 1], (f64)q[0, 15],
                     (f64)q[0, 47], (f64)q[1, 7], (f64)q[1, 63]);
        tensor<f32, 2> wf = (tensor<f32, 2>)q;
        Stdio.printf("  as f32: %f %f\n", (f64)wf[0, 6], (f64)wf[1, 33]);
        Tensor* v = Tensor.mx(get(raw, "v"), get(raw, "v_scales"));
        tensor<mxfp8, 2> v8 = v.as<mxfp8, 2>();
        Stdio.printf("  %s %s: v[0, 8] %f v[0, 40] %f\n", v.name().cString(), v.elementType().cString(), (f64)v8[0, 8],
                     (f64)v8[0, 40]);
        tensor<mxfp8, 2> uq = get(w, "u").as<mxfp8, 2>();
        tensor<mx<f8, 64 x 64, scale: bf16>, 2> bq = get(w, "b").as<mx<f8, 64 x 64, scale: bf16>, 2>();
        Stdio.printf("  u %s: u[0, 8] %f u[0, 40] %f; b %s: b[1, 44] %f\n", get(w, "u").elementType().cString(), (f64)uq[0, 8],
                     (f64)uq[0, 40], get(w, "b").elementType().cString(), (f64)bq[1, 44]);
        }
    catch (TensorError err)
        {
        Stdio.printf("  error: %s\n", err.message().cString());
        }
    // (A throw out of a try block leaves the block's locals alive, so the
    // refusals run in functions of their own.)
    try
        {
        saveBlockScaled();
        }
    catch (TensorError err)
        {
        Stdio.printf("  error: %s\n", err.message().cString());
        }
    try
        {
        mismatchedScales();
        }
    catch (TensorError err)
        {
        Stdio.printf("  error: %s\n", err.message().cString());
        }
    }

void saveBlockScaled(void) throws
    {
    Map<String, Tensor>* bad = new Map();
    bad.set(String.withCString("w"), get(Tensor.combineMx(Tensor.load("tmp/st_mx.safetensors")), "w"));
    Tensor.save(bad, "tmp/st_mx_out.safetensors");
    }

void mismatchedScales(void) throws
    {
    Map<String, Tensor>* raw = Tensor.load("tmp/st_mx.safetensors");
    // Locals, not call results: an argument a throw passes through stays
    // alive.
    Tensor* e = get(raw, "w_blocks");
    Tensor* s = get(raw, "v_scales");
    Tensor.mx(e, s);
    }

// ── H: hostile files ─────────────────────────────────────────────────────

void refused(u8* what, u8* header, u32 dataBytes)
    {
    Data* d = new Data();
    for (u32 k = 0; k < dataBytes; k++)
        d.appendByte((u8)k);
    writeFile("tmp/st_bad.safetensors", header, d);
    Stdio.printf("  %s\n", what);
    Map<String, Tensor>* w = loadOrNull("tmp/st_bad.safetensors");
    if (w != (Map<String, Tensor>*)0)
        Stdio.printf("  LOADED %d tensors\n", (i32)w.count());
    }

void hostile(void)
    {
    Stdio.printf("H: hostile files\n");
    u8 b[16];
    for (u32 k = 0; k < 16; k++)
        b[k] = 0;
    writeRaw("tmp/st_bad.safetensors", &b[0], 5);
    Stdio.printf("  truncated\n");
    loadOrNull("tmp/st_bad.safetensors");
    b[0] = 200;
    writeRaw("tmp/st_bad.safetensors", &b[0], 16);
    Stdio.printf("  header past the end\n");
    loadOrNull("tmp/st_bad.safetensors");
    b[0] = 0;
    b[3] = 64;
    writeRaw("tmp/st_bad.safetensors", &b[0], 16);
    Stdio.printf("  header too large\n");
    loadOrNull("tmp/st_bad.safetensors");
    Stdio.printf("  missing file\n");
    loadOrNull("tmp/st_none.safetensors");
    refused("not an object", "[1, 2]", 0);
    refused("bad JSON", "{\"a\":{\"dtype\":\"F32\",}}", 0);
    refused("unclosed", "{\"a\":{\"dtype\":\"F32\",\"shape\":[1],\"data_offsets\":[0,4]}", 4);
    refused("text after the object", "{} x", 0);
    refused("offsets out of range", "{\"a\":{\"dtype\":\"F32\",\"shape\":[2],\"data_offsets\":[0,8]}}", 4);
    refused("overlap",
            "{\"a\":{\"dtype\":\"F32\",\"shape\":[2],\"data_offsets\":[0,8]},\"b\":{\"dtype\":\"F32\",\"shape\":[1],"
            "\"data_offsets\":[4,8]}}",
            8);
    refused("gap",
            "{\"a\":{\"dtype\":\"F32\",\"shape\":[1],\"data_offsets\":[0,4]},\"b\":{\"dtype\":\"F32\",\"shape\":[1],"
            "\"data_offsets\":[8,12]}}",
            12);
    refused("first tensor not at 0", "{\"a\":{\"dtype\":\"U8\",\"shape\":[1],\"data_offsets\":[2,3]}}", 3);
    refused("bytes after the tensors", "{\"a\":{\"dtype\":\"U8\",\"shape\":[2],\"data_offsets\":[0,2]}}", 3);
    refused("wrong size", "{\"a\":{\"dtype\":\"F32\",\"shape\":[2,2],\"data_offsets\":[0,24]}}", 24);
    refused("end before begin", "{\"a\":{\"dtype\":\"U8\",\"shape\":[0],\"data_offsets\":[4,0]}}", 4);
    refused("huge shape",
            "{\"a\":{\"dtype\":\"F32\",\"shape\":[4294967296,4294967296,16],\"data_offsets\":[0,0]}}", 0);
    refused("shape times bits overflows", "{\"a\":{\"dtype\":\"F64\",\"shape\":[1152921504606846976],\"data_offsets\":[0,0]}}",
            0);
    refused("huge number", "{\"a\":{\"dtype\":\"U8\",\"shape\":[18446744073709551616],\"data_offsets\":[0,0]}}", 0);
    refused("negative", "{\"a\":{\"dtype\":\"U8\",\"shape\":[-1],\"data_offsets\":[0,0]}}", 0);
    refused("unknown dtype", "{\"a\":{\"dtype\":\"F12\",\"shape\":[1],\"data_offsets\":[0,4]}}", 4);
    refused("no dtype", "{\"a\":{\"shape\":[1],\"data_offsets\":[0,4]}}", 4);
    refused("two shapes", "{\"a\":{\"dtype\":\"U8\",\"shape\":[1],\"shape\":[1],\"data_offsets\":[0,1]}}", 1);
    refused("rank 9", "{\"a\":{\"dtype\":\"U8\",\"shape\":[1,1,1,1,1,1,1,1,1],\"data_offsets\":[0,1]}}", 1);
    refused("half a byte", "{\"a\":{\"dtype\":\"F4\",\"shape\":[3],\"data_offsets\":[0,1]}}", 1);
    refused("duplicate name",
            "{\"a\":{\"dtype\":\"U8\",\"shape\":[1],\"data_offsets\":[0,1]},\"a\":{\"dtype\":\"U8\",\"shape\":[1],"
            "\"data_offsets\":[1,2]}}",
            2);
    refused("metadata not strings", "{\"__metadata__\":{\"n\":1}}", 0);
    refused("metadata twice", "{\"__metadata__\":{},\"__metadata__\":{}}", 0);
    refused("a lone surrogate", "{\"\\udc00\":{\"dtype\":\"U8\",\"shape\":[0],\"data_offsets\":[0,0]}}", 0);
    // Byte 2 becomes $FF, which no UTF-8 text holds.
    u8* nu = String.withCString("{\"#\":{\"dtype\":\"U8\",\"shape\":[0],\"data_offsets\":[0,0]}}").copyCString();
    nu[2] = $FF;
    refused("not UTF-8", nu, 0);
    refused("nested too deep",
            "{\"a\":{\"dtype\":\"U8\",\"shape\":[0],\"data_offsets\":[0,0],\"x\":"
            "[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[1]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]}}",
            0);
    refused("the empty header is fine", "{}", 0);

    Stdio.printf("  save refuses\n");
    Map<String, Tensor>* out = new Map();
    tensor<f8:pack(e4m3, ieee), 1> odd = new tensor<f8:pack(e4m3, ieee), 1>(2);
    out.set(String.withCString("odd"), Tensor.of(odd));
    try
        {
        Tensor.save(out, "tmp/st_out.safetensors");
        }
    catch (TensorError err)
        {
        Stdio.printf("  error: %s\n", err.message().cString());
        }
    Map<String, Tensor>* clash = new Map();
    tensor<u8, 1> u = new tensor<u8, 1>(1);
    Tensor* a = Tensor.of(u);
    Tensor* c = Tensor.of(u);
    a.metadata().set(String.withCString("k"), String.withCString("1"));
    c.metadata().set(String.withCString("k"), String.withCString("2"));
    clash.set(String.withCString("a"), a);
    clash.set(String.withCString("c"), c);
    try
        {
        Tensor.save(clash, "tmp/st_out.safetensors");
        }
    catch (TensorError err)
        {
        Stdio.printf("  error: %s\n", err.message().cString());
        }
    Map<String, Tensor>* named = new Map();
    named.set(String.withCString("__metadata__"), a);
    try
        {
        Tensor.save(named, "tmp/st_out.safetensors");
        }
    catch (TensorError err)
        {
        Stdio.printf("  error: %s\n", err.message().cString());
        }
    }

i32 main(void)
    {
    Files.createDirectory(String.withCString("tmp"));
    u64 live = TensorStorage.live();
    dtypes();
    metadataAndWrites();
    roundTrips();
    blockScaled();
    hostile();
    Stdio.printf("storages left: %d\n", (i32)(TensorStorage.live() - live));
    return 0;
    }
