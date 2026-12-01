// tensor_gguf.xc — Tensor and GGUF files: the fixture writes each file's
// bytes itself, then loads it.
//
//   P  every plain ggml type: values through as<T, R>() (GGUF lists the
//      innermost dimension first; the shapes come out reversed), a scalar,
//      an empty tensor, dequantize() of each; a version 2 file
//   M  metadata of every value type, arrays and arrays of arrays, through
//      Tensor.loadGGUF's typed values and Tensor.load's metadata map
//   A  general.alignment: 64, and 1 (tensors at odd addresses are copied)
//   Q  Q4_0 Q4_1 Q5_0 Q5_1 Q8_0 Q2_K Q3_K Q4_K Q5_K Q6_K Q8_K: dequantize()
//      against values the fixture computes from the block layouts, element
//      by element; MXFP4 as mxfp4; a type kept as raw blocks
//   H  hostile and broken files, each refused with a TensorError naming the
//      file and the key or tensor; every truncation of a file; one-byte
//      corruptions of a header
//
// Files go in tmp/ (ignored by git) and are overwritten on every run.
//
//xtc-na: xt6502 — a tensor value is wider than the 16 bytes it returns by value
#import "Stdio.xc"
#import "Files.xc"
#import "Tensor.xc"

// ── Writing files ────────────────────────────────────────────────────────

void putLE(Data* d, u64 v, u32 bytes)
    {
    for (u32 k = 0; k < bytes; k++)
        d.appendByte((u8)((v >> (8 * k)) & $FF));
    }

void putStr(Data* d, u8* s)
    {
    u64 n = 0;
    while (s[n] != 0)
        n = n + 1;
    putLE(d, n, 8);
    d.appendBytes(s, (u32)n);
    }

// A GGUF file being built: metadata, tensor infos and data, each appended
// in order; build() lays them out.
class GG
    {
    Data* kv;
    Data* info;
    Data* data;
    u64 nkv;
    u64 nt;
    u64 align;
    u32 version;
    bool padLast;    // pad the data after the last tensor too

    void init(void)
        {
        kv = new Data();
        info = new Data();
        data = new Data();
        align = 32;
        version = 3;
        padLast = true;
        }

    void key(u8* k, u32 type)
        {
        putStr(kv, k);
        putLE(kv, type, 4);
        nkv = nkv + 1;
        }

    void kvU32(u8* k, u32 v)
        {
        key(k, 4);
        putLE(kv, v, 4);
        }

    void kvStr(u8* k, u8* v)
        {
        key(k, 8);
        putStr(kv, v);
        }

    void padData(void)
        {
        while ((u64)data.length() % align != 0)
            data.appendByte(0);
        }

    // A tensor info at the data's end (padded), then its bytes.
    void tensorAt(u8* name, u32 g, u32 nd, u64 d0, u64 d1, u64 d2, u64 offset)
        {
        putStr(info, name);
        putLE(info, nd, 4);
        if (nd > 0) putLE(info, d0, 8);
        if (nd > 1) putLE(info, d1, 8);
        if (nd > 2) putLE(info, d2, 8);
        putLE(info, g, 4);
        putLE(info, offset, 8);
        nt = nt + 1;
        }

    void tensor(u8* name, u32 g, u32 nd, u64 d0, u64 d1, u64 d2, Data* bytes)
        {
        padData();
        tensorAt(name, g, nd, d0, d1, d2, (u64)data.length());
        data.append(bytes);
        }

    Data* build(void)
        {
        Data* f = new Data();
        f.appendBytes("GGUF", 4);
        putLE(f, version, 4);
        putLE(f, nt, 8);
        putLE(f, nkv, 8);
        f.append(kv);
        f.append(info);
        while ((u64)f.length() % align != 0)
            f.appendByte(0);
        if (padLast)
            padData();
        f.append(data);
        return f;
        }

    bool write(u8* path)
        {
        return Files.writeData(String.withCString(path), build());
        }
    }

bool writeData(u8* path, Data* d)
    {
    return Files.writeData(String.withCString(path), d);
    }

u32 seed;

u32 rnd(void)
    {
    seed = seed * 1103515245 + 12345;
    return (seed >> 8) & $FFFFFF;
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

GGUFFile* ggufOrNull(u8* path)
    {
    try
        {
        return Tensor.loadGGUF(path);
        }
    catch (TensorError e)
        {
        Stdio.printf("  error: %s\n", e.message().cString());
        }
    return (GGUFFile*)0;
    }

// Whether the file loads, without a word.
bool loads(u8* path)
    {
    try
        {
        Tensor.load(path);
        return true;
        }
    catch (TensorError e)
        {
        }
    return false;
    }

Tensor* get(Map<String, Tensor>* w, u8* name)
    {
    return w.get(String.withCString(name));
    }

void describe(Tensor* t)
    {
    String* et = t.elementType();
    Stdio.printf("%s: %s %s ggml %d rank %d [", t.name().cString(), t.dtype().cString(), et == (String*)0 ? "-" : et.cString(),
                 t.ggmlType(), (i32)t.rank);
    for (u64 k = 0; k < t.rank; k++)
        Stdio.printf(k == 0 ? "%d" : ", %d", (i32)t.shape(k));
    Stdio.printf("] strides [");
    for (u64 k = 0; k < t.rank; k++)
        Stdio.printf(k == 0 ? "%d" : ", %d", (i32)t.stride(k));
    Stdio.printf("] count %d bytes %d\n", (i32)t.count(), (i32)t.byteCount());
    }

u32 bitsOf(f32 v)
    {
    f32 x = v;
    return *(u32*)&x;
    }

// A dequantized tensor's values, as their bits.
void showF32(Tensor* t)
    {
    try
        {
        Tensor* d = t.dequantize();
        u64 n = d.count();
        f32* p = (f32*)d.bytes();
        Stdio.printf("  dequantize:");
        for (u64 i = 0; i < n; i++)
            Stdio.printf(" %08x", bitsOf(p[i]));
        Stdio.printf("\n");
        }
    catch (TensorError e)
        {
        Stdio.printf("  error: %s\n", e.message().cString());
        }
    }

Data* bytesOf(u64 a, u64 b, u64 c, u64 d, u32 size, u32 n)
    {
    Data* x = new Data();
    if (n > 0) putLE(x, a, size);
    if (n > 1) putLE(x, b, size);
    if (n > 2) putLE(x, c, size);
    if (n > 3) putLE(x, d, size);
    return x;
    }

// ── P: plain types ───────────────────────────────────────────────────────

void plainTypes(void)
    {
    Stdio.printf("P: plain types\n");
    GG* g = new GG();
    g.kvStr("general.architecture", "test");
    Data* f32s = new Data();
    for (u32 k = 0; k < 6; k++)
        putLE(f32s, (u64)bitsOf((f32)k * 0.5 - 1.0), 4);
    g.tensor("f32", 0, 2, 3, 2, 0, f32s);
    // 1.0, -2.5, 65504, the smallest subnormal.
    g.tensor("f16", 1, 1, 4, 0, 0, bytesOf($3C00, $C100, $7BFF, $0001, 2, 4));
    // 1.0, -3.0, 3.140625, 0.
    g.tensor("bf16", 30, 2, 2, 2, 0, bytesOf($3F80, $C040, $4049, 0, 2, 4));
    f64 big = 1.0e300;
    f64 eighth = -0.125;
    g.tensor("f64", 28, 1, 2, 0, 0, bytesOf(*(u64*)&big, *(u64*)&eighth, 0, 0, 8, 2));
    g.tensor("i8", 24, 1, 3, 0, 0, bytesOf($80, 0, $7F, 0, 1, 3));
    g.tensor("i16", 25, 1, 2, 0, 0, bytesOf($8000, 1234, 0, 0, 2, 2));
    g.tensor("i32", 26, 3, 2, 1, 2, bytesOf($80000000, 7, $FFFFFFFF, 100000, 4, 4));
    g.tensor("i64", 27, 1, 1, 0, 0, bytesOf($8000000000000000, 0, 0, 0, 8, 1));
    g.tensor("scalar", 0, 0, 0, 0, 0, bytesOf((u64)bitsOf(42.0), 0, 0, 0, 4, 1));
    g.tensor("empty", 0, 2, 0, 4, 0, new Data());
    g.write("tmp/gg_plain.gguf");
    Map<String, Tensor>* w = loadOrNull("tmp/gg_plain.gguf");
    if (w == (Map<String, Tensor>*)0)
        return;
    Array* keys = w.allKeys();
    for (u32 j = 0; j < keys.count(); j++)
        describe(w.get((String*)keys.get(j)));
    tensor<f32, 2> a = get(w, "f32").as<f32, 2>();
    Stdio.printf("f32 [1, 2] %d, [0, 1] %d\n", (i32)(a[1, 2] * 10.0), (i32)(a[0, 1] * 10.0));
    tensor<f16, 1> h = get(w, "f16").as<f16, 1>();
    Stdio.printf("f16 %d %d %d %d\n", (i32)((f32)h[0] * 10.0), (i32)((f32)h[1] * 10.0), (i32)(f32)h[2],
                 (i32)((f32)h[3] * 16777216.0));
    tensor<bf16, 2> b = get(w, "bf16").as<bf16, 2>();
    Stdio.printf("bf16 %d %d %d\n", (i32)(f32)b[0, 0], (i32)(f32)b[0, 1], (i32)((f32)b[1, 0] * 1000000.0));
    tensor<f64, 1> d = get(w, "f64").as<f64, 1>();
    Stdio.printf("f64 %d %d\n", d[0] == 1.0e300 ? 1 : 0, (i32)(d[1] * 1000.0));
    tensor<i8, 1> i8s = get(w, "i8").as<i8, 1>();
    tensor<i16, 1> i16s = get(w, "i16").as<i16, 1>();
    tensor<i32, 3> i32s = get(w, "i32").as<i32, 3>();
    tensor<i64, 1> i64s = get(w, "i64").as<i64, 1>();
    Stdio.printf("ints %d %d %d | %d %d | %d %d %d %d | %d\n", (i32)i8s[0], (i32)i8s[1], (i32)i8s[2], (i32)i16s[0],
                 (i32)i16s[1], i32s[0, 0, 0], i32s[0, 0, 1], i32s[1, 0, 0], i32s[1, 0, 1], i64s[0] < 0 ? 1 : 0);
    Stdio.printf("scalar %d\n", (i32)*(f32*)get(w, "scalar").bytes());
    Stdio.printf("metadata general.architecture = %s\n",
                 get(w, "f32").metadata().get(String.withCString("general.architecture")).cString());
    for (u32 j = 0; j < keys.count(); j++)
        {
        Tensor* t = w.get((String*)keys.get(j));
        Stdio.printf("%s", t.name().cString());
        showF32(t);
        }

    // Version 2 lays out the same.
    g.version = 2;
    g.write("tmp/gg_v2.gguf");
    GGUFFile* v2 = ggufOrNull("tmp/gg_v2.gguf");
    if (v2 != (GGUFFile*)0)
        Stdio.printf("version %d: %d tensors, f16[1] %08x\n", (i32)v2.version(), (i32)v2.tensors().count(),
                     bitsOf((f32)v2.tensors().get(String.withCString("f16")).as<f16, 1>()[1]));
    }

// ── M: metadata ──────────────────────────────────────────────────────────

void metadata(void)
    {
    Stdio.printf("M: metadata\n");
    GG* g = new GG();
    g.key("u8", 0);
    putLE(g.kv, 200, 1);
    g.key("i8", 1);
    putLE(g.kv, $FB, 1);
    g.key("u16", 2);
    putLE(g.kv, 60000, 2);
    g.key("i16", 3);
    putLE(g.kv, $FED4, 2);
    g.kvU32("u32", 4000000000);
    g.key("i32", 5);
    putLE(g.kv, $FFFEEE90, 4);
    g.key("f32", 6);
    putLE(g.kv, (u64)bitsOf(0.000001), 4);
    g.key("bool", 7);
    putLE(g.kv, 1, 1);
    g.kvStr("general.architecture", "llama");
    g.key("u64", 10);
    putLE(g.kv, $8000000000000005, 8);
    g.key("i64", 11);
    putLE(g.kv, $FFFFFF0000000000, 8);
    f64 tenth = 0.1;
    g.key("f64", 12);
    putLE(g.kv, *(u64*)&tenth, 8);
    g.key("tokens", 9);
    putLE(g.kv, 8, 4);
    putLE(g.kv, 3, 8);
    putStr(g.kv, "a");
    putStr(g.kv, "b c");
    putStr(g.kv, "\"q\"\n");
    g.key("ids", 9);
    putLE(g.kv, 4, 4);
    putLE(g.kv, 3, 8);
    putLE(g.kv, 1, 4);
    putLE(g.kv, 2, 4);
    putLE(g.kv, 4294967295, 4);
    g.key("scores", 9);
    putLE(g.kv, 6, 4);
    putLE(g.kv, 2, 8);
    putLE(g.kv, (u64)bitsOf(0.5), 4);
    putLE(g.kv, (u64)bitsOf(-1.25), 4);
    g.key("flags", 9);
    putLE(g.kv, 7, 4);
    putLE(g.kv, 2, 8);
    putLE(g.kv, 1, 1);
    putLE(g.kv, 0, 1);
    // [[1, -2], [3]] of i16, and [["x"], []] of strings.
    g.key("nested", 9);
    putLE(g.kv, 9, 4);
    putLE(g.kv, 2, 8);
    putLE(g.kv, 3, 4);
    putLE(g.kv, 2, 8);
    putLE(g.kv, 1, 2);
    putLE(g.kv, $FFFE, 2);
    putLE(g.kv, 3, 4);
    putLE(g.kv, 1, 8);
    putLE(g.kv, 3, 2);
    g.key("nested strings", 9);
    putLE(g.kv, 9, 4);
    putLE(g.kv, 2, 8);
    putLE(g.kv, 8, 4);
    putLE(g.kv, 1, 8);
    putStr(g.kv, "x");
    putLE(g.kv, 8, 4);
    putLE(g.kv, 0, 8);
    g.key("empty", 9);
    putLE(g.kv, 8, 4);
    putLE(g.kv, 0, 8);
    g.tensor("w", 0, 1, 1, 0, 0, bytesOf((u64)bitsOf(1.0), 0, 0, 0, 4, 1));
    g.write("tmp/gg_meta.gguf");
    GGUFFile* f = ggufOrNull("tmp/gg_meta.gguf");
    if (f == (GGUFFile*)0)
        return;
    Stdio.printf("version %d alignment %d data at %d, %d keys\n", (i32)f.version(), (i32)f.alignment(),
                 (i32)f.dataOffset(), (i32)f.keys().count());
    Array* keys = f.keys();
    for (u32 j = 0; j < keys.count(); j++)
        {
        String* k = (String*)keys.get(j);
        GGUFValue* v = f.get(k);
        Stdio.printf("  %s: %s", k.cString(), v.typeName().cString());
        if (v.isArray())
            Stdio.printf(" of %s, %d", _gguf_type_name(v.elementType()), (i32)v.count());
        Stdio.printf(" = %s\n", v.text().cString());
        }
    Stdio.printf("u8 %d i8 %d u16 %d i16 %d u32 %d i32 %d\n", (i32)f.get("u8").intValue(), (i32)f.get("i8").intValue(),
                 (i32)f.get("u16").intValue(), (i32)f.get("i16").intValue(), f.get("u32").uintValue() == 4000000000 ? 1 : 0,
                 (i32)f.get("i32").intValue());
    Stdio.printf("u64 %d i64 %d f32 %d f64 %d bool %d str %s\n", f.get("u64").uintValue() == $8000000000000005 ? 1 : 0,
                 f.get("i64").intValue() == -1099511627776 ? 1 : 0, (f32)f.get("f32").floatValue() == 0.000001 ? 1 : 0,
                 f.get("f64").floatValue() == 0.1 ? 1 : 0, f.get("bool").boolValue() ? 1 : 0,
                 f.get("general.architecture").stringValue().cString());
    GGUFValue* tok = f.get("tokens");
    GGUFValue* ids = f.get("ids");
    GGUFValue* nest = f.get("nested");
    Stdio.printf("tokens[1] '%s' ids[2] %d scores[1] %d flags %d %d nested[0][1] %d nested[1].count %d\n",
                 tok.stringAt(1).cString(), ids.uintAt(2) == 4294967295 ? 1 : 0,
                 (i32)(f.get("scores").floatAt(1) * 100.0), f.get("flags").boolAt(0) ? 1 : 0,
                 f.get("flags").boolAt(1) ? 1 : 0, (i32)nest.at(0).intAt(1), (i32)nest.at(1).count());
    Stdio.printf("past the end: %d %d %s, absent key %d, string as number %d\n", (i32)ids.intAt(3),
                 tok.stringAt(3) == (String*)0 ? 1 : 0, tok.at(5) == (GGUFValue*)0 ? "null" : "?",
                 f.get("nope") == (GGUFValue*)0 ? 1 : 0, (i32)f.get("general.architecture").intValue());
    // Tensor.load: the scalars, as text, in every tensor's metadata map.
    Map<String, Tensor>* w = loadOrNull("tmp/gg_meta.gguf");
    if (w == (Map<String, Tensor>*)0)
        return;
    Map<String, String>* m = get(w, "w").metadata();
    Array* mk = m.allKeys();
    Stdio.printf("metadata map, %d keys:", (i32)mk.count());
    for (u32 j = 0; j < mk.count(); j++)
        Stdio.printf(" %s=%s", ((String*)mk.get(j)).cString(), m.get((String*)mk.get(j)).cString());
    Stdio.printf("\n");
    }

// ── A: alignment ─────────────────────────────────────────────────────────

void alignment(void)
    {
    Stdio.printf("A: alignment\n");
    GG* g = new GG();
    g.align = 64;
    g.kvU32("general.alignment", 64);
    g.tensor("a", 0, 1, 3, 0, 0, bytesOf((u64)bitsOf(1.0), (u64)bitsOf(2.0), (u64)bitsOf(3.0), 0, 4, 3));
    g.tensor("b", 26, 1, 1, 0, 0, bytesOf(77, 0, 0, 0, 4, 1));
    g.write("tmp/gg_align64.gguf");
    GGUFFile* f = ggufOrNull("tmp/gg_align64.gguf");
    if (f != (GGUFFile*)0)
        {
        Map<String, Tensor>* w = f.tensors();
        Stdio.printf("alignment %d data at %d: a[2] %d b %d\n", (i32)f.alignment(), (i32)f.dataOffset(),
                     (i32)get(w, "a").as<f32, 1>()[2], get(w, "b").as<i32, 1>()[0]);
        }
    // Alignment 1: an f16 and an f32 at odd offsets.
    GG* h = new GG();
    h.align = 1;
    h.kvU32("general.alignment", 1);
    h.tensor("odd", 24, 1, 1, 0, 0, bytesOf(5, 0, 0, 0, 1, 1));
    h.tensor("half", 1, 1, 2, 0, 0, bytesOf($3C00, $4000, 0, 0, 2, 2));
    h.tensor("single", 0, 1, 1, 0, 0, bytesOf((u64)bitsOf(-7.5), 0, 0, 0, 4, 1));
    h.write("tmp/gg_align1.gguf");
    f = ggufOrNull("tmp/gg_align1.gguf");
    if (f != (GGUFFile*)0)
        {
        Map<String, Tensor>* w = f.tensors();
        tensor<f16, 1> hf = get(w, "half").as<f16, 1>();
        Stdio.printf("alignment %d: odd %d half %d %d single %d\n", (i32)f.alignment(), (i32)get(w, "odd").as<i8, 1>()[0],
                     (i32)(f32)hf[0], (i32)(f32)hf[1], (i32)(get(w, "single").as<f32, 1>()[0] * 10.0));
        }
    }

// ── Q: block types ───────────────────────────────────────────────────────

f64 pow2(i32 e)
    {
    f64 v = 1.0;
    for (i32 k = 0; k < e; k++)
        v = v * 2.0;
    for (i32 k = 0; k > e; k--)
        v = v * 0.5;
    return v;
    }

// A half's value, from IEEE 754's definition.
f32 halfRef(u8* p)
    {
    u32 h = (u32)p[0] | ((u32)p[1] << 8);
    u32 e = (h >> 10) & 31;
    u32 m = h & 1023;
    f64 v = e == 0 ? (f64)m * pow2(-24) : (f64)(1024 + m) * pow2((i32)e - 25);
    return (f32)((h & $8000) != 0 ? 0.0 - v : v);
    }

// A half that is a plain number between 2^-8 and 2^2, either sign.
void putHalf(u8* p)
    {
    u32 h = (rnd() & $83FF) | ((7 + rnd() % 10) << 10);
    p[0] = (u8)(h & $FF);
    p[1] = (u8)(h >> 8);
    }

u32 nib(u8 b, bool high)
    {
    return high ? (u32)(b >> 4) : (u32)(b & 15);
    }

// Element j of a block of type g, as ggml's block definitions give it: each
// element found by its own index arithmetic, not by walking the block.
f32 expect(u32 g, u8* b, u32 j)
    {
    if (g == 2)
        return (f32)((i32)nib(b[2 + j % 16], j >= 16) - 8) * halfRef(b);
    if (g == 3)
        return (f32)nib(b[4 + j % 16], j >= 16) * halfRef(b) + halfRef(b + 2);
    if (g == 6 || g == 7)
        {
        u8* qh = b + (g == 6 ? 2 : 4);
        u32 hb = ((u32)qh[j / 8] >> (j % 8)) & 1;
        i32 q = (i32)(nib(b[(g == 6 ? 6 : 8) + j % 16], j >= 16) | (hb << 4));
        if (g == 6)
            return (f32)(q - 16) * halfRef(b);
        return (f32)q * halfRef(b) + halfRef(b + 2);
        }
    if (g == 8)
        return (f32)(i32)(i8)b[2 + j] * halfRef(b);
    if (g == 10)
        {
        u32 sc = (u32)b[j / 16];
        u32 q = ((u32)b[16 + (j / 128) * 32 + j % 32] >> (2 * ((j % 128) / 32))) & 3;
        f32 dl = halfRef(b + 80) * (f32)(sc & 15);
        f32 ml = halfRef(b + 82) * (f32)(sc >> 4);
        return dl * (f32)q - ml;
        }
    if (g == 11)
        {
        u32 k = j / 16;
        u8* s = b + 96;
        u32 lo = k < 8 ? (u32)s[k] & 15 : (u32)s[k - 8] >> 4;
        u32 hi = ((u32)s[8 + k % 4] >> (2 * (k / 4))) & 3;
        i32 q = (i32)(((u32)b[32 + (j / 128) * 32 + j % 32] >> (2 * ((j % 128) / 32))) & 3);
        if ((((u32)b[j % 32] >> (j / 32)) & 1) == 0)
            q = q - 4;
        f32 dl = halfRef(b + 108) * (f32)((i32)(lo | (hi << 4)) - 32);
        return dl * (f32)q;
        }
    if (g == 12 || g == 13)
        {
        u32 c = j / 64;
        u32 w = j % 64;
        u32 sub = 2 * c + w / 32;
        u8* s = b + 4;
        u32 sc = 0;
        u32 mn = 0;
        if (sub < 4)
            {
            sc = (u32)s[sub] & 63;
            mn = (u32)s[sub + 4] & 63;
            }
        else
            {
            sc = ((u32)s[sub + 4] & 15) | (((u32)s[sub - 4] >> 6) << 4);
            mn = ((u32)s[sub + 4] >> 4) | (((u32)s[sub] >> 6) << 4);
            }
        u32 q = nib(b[(g == 12 ? 16 : 48) + 32 * c + w % 32], w >= 32);
        if (g == 13 && (((u32)b[16 + w % 32] >> sub) & 1) != 0)
            q = q + 16;
        return halfRef(b) * (f32)sc * (f32)q - halfRef(b + 2) * (f32)mn;
        }
    if (g == 14)
        {
        u32 n = j / 128;
        u32 w = j % 128;
        u32 qq = w / 32;
        u32 l = w % 32;
        u32 lo = nib(b[64 * n + l + 32 * (qq & 1)], qq >= 2);
        u32 h = ((u32)b[128 + 32 * n + l] >> (2 * qq)) & 3;
        i32 q = (i32)(lo | (h << 4)) - 32;
        return halfRef(b + 208) * (f32)(i32)(i8)b[192 + j / 16] * (f32)q;
        }
    if (g == 15)
        {
        u32 bits = (u32)b[0] | ((u32)b[1] << 8) | ((u32)b[2] << 16) | ((u32)b[3] << 24);
        return *(f32*)&bits * (f32)(i32)(i8)b[4 + j];
        }
    if (g == 39)
        {
        u32 code = j < 16 ? nib(b[1 + j], false) : nib(b[1 + j - 16], true);
        f64 v = 0.0;
        u32 m = code & 7;
        if (m == 1) v = 0.5;
        if (m == 2) v = 1.0;
        if (m == 3) v = 1.5;
        if (m == 4) v = 2.0;
        if (m == 5) v = 3.0;
        if (m == 6) v = 4.0;
        if (m == 7) v = 6.0;
        if (code >= 8)
            v = v * -1.0;
        return (f32)(v * pow2((i32)b[0] - 127));
        }
    return 0.0;
    }

// Random blocks of type g, with every half (and Q8_K's f32 scale) a plain
// number, and MXFP4's scales 0, 1 and 100..150.
Data* blocks(u32 g, u32 nb)
    {
    u32 size = (u32)_ggml_bytes(g);
    Data* d = new Data();
    u8 b[292];
    for (u32 i = 0; i < nb; i++)
        {
        for (u32 k = 0; k < size; k++)
            b[k] = (u8)rnd();
        if (g >= 2 && g <= 8)
            {
            putHalf(&b[0]);
            if (g == 3 || g == 7)
                putHalf(&b[2]);
            }
        else if (g == 10)
            {
            putHalf(&b[80]);
            putHalf(&b[82]);
            }
        else if (g == 11)
            putHalf(&b[108]);
        else if (g == 12 || g == 13)
            {
            putHalf(&b[0]);
            putHalf(&b[2]);
            }
        else if (g == 14)
            putHalf(&b[208]);
        else if (g == 15)
            {
            u32 bits = bitsOf((f32)(i32)(rnd() % 2000 - 1000) / 4096.0);
            b[0] = (u8)bits;
            b[1] = (u8)(bits >> 8);
            b[2] = (u8)(bits >> 16);
            b[3] = (u8)(bits >> 24);
            }
        else if (g == 39)
            b[0] = (u8)(i == 0 ? 0 : i == 1 ? 1 : 100 + rnd() % 51);
        d.appendBytes(&b[0], size);
        }
    return d;
    }

void blockTypes(void) throws
    {
    Stdio.printf("Q: block types\n");
    u32 types[12];
    types[0] = 2;
    types[1] = 3;
    types[2] = 6;
    types[3] = 7;
    types[4] = 8;
    types[5] = 10;
    types[6] = 11;
    types[7] = 12;
    types[8] = 13;
    types[9] = 14;
    types[10] = 15;
    types[11] = 39;
    seed = 2026;
    GG* g = new GG();
    Array* raws = new Array();
    for (u32 t = 0; t < 12; t++)
        {
        u32 ty = types[t];
        u64 blk = _ggml_block(ty);
        // Two rows of two blocks for the 32-element types, of one for the
        // 256-element ones.
        u64 per = blk == 32 ? 2 : 1;
        Data* raw = blocks(ty, (u32)(2 * per));
        raws.add(raw);
        g.tensor(_ggml_name(ty), ty, 2, blk * per, 2, 0, raw);
        }
    g.tensor("IQ2_XXS", 16, 1, 256, 0, 0, blocks(16, 1));
    g.write("tmp/gg_blocks.gguf");
    Map<String, Tensor>* w = loadOrNull("tmp/gg_blocks.gguf");
    if (w == (Map<String, Tensor>*)0)
        return;
    for (u32 t = 0; t < 12; t++)
        {
        u32 ty = types[t];
        Tensor* x = get(w, _ggml_name(ty));
        describe(x);
        Data* raw = (Data*)raws.get(t);
        u64 blk = _ggml_block(ty);
        u64 size = _ggml_bytes(ty);
        u64 n = x.count();
        Stdio.printf("  bits %d blockLength %d blockBytes %d", (i32)x.bits(), (i32)x.blockLength(), (i32)x.blockBytes());
        if (ty != 39)
            {
            u8* p = x.bytes();
            bool same = true;
            for (u32 k = 0; k < raw.length(); k++)
                if (p[k] != raw.byteAt(k))
                    same = false;
            Stdio.printf(" blocks as in the file %d", same ? 1 : 0);
            }
        Stdio.printf("\n");
        Tensor* d = x.dequantize();
        f32* y = (f32*)d.bytes();
        u32 differ = 0;
        u32 hash = 0;
        for (u64 i = 0; i < n; i++)
            {
            f32 e = expect(ty, raw.bytes() + (i / blk) * size, (u32)(i % blk));
            if (bitsOf(e) != bitsOf(y[i]))
                {
                if (differ < 3)
                    Stdio.printf("  element %d: %08x, expected %08x\n", (i32)i, bitsOf(y[i]), bitsOf(e));
                differ = differ + 1;
                }
            hash = (hash << 5 | hash >> 27) ^ bitsOf(y[i]);
            }
        Stdio.printf("  dequantize: %d values, %d differ, hash %08x, [0] %08x [%d] %08x\n", (i32)n, (i32)differ, hash,
                     bitsOf(y[0]), (i32)(n - 1), bitsOf(y[n - 1]));
        if (ty == 39)
            {
            // Through the language's own mxfp4 element reads.
            tensor<mxfp4, 2> q = x.as<mxfp4, 2>();
            u32 bad = 0;
            for (u64 r = 0; r < 2; r++)
                for (u64 c = 0; c < 64; c++)
                    {
                    f32 e = expect(39, raw.bytes() + (r * 2 + c / 32) * 17, (u32)(c % 32));
                    if (bitsOf((f32)q[r, c]) != bitsOf(e))
                        bad = bad + 1;
                    }
            Stdio.printf("  as<mxfp4, 2>: %d of 128 differ\n", (i32)bad);
            }
        }
    Tensor* iq = get(w, "IQ2_XXS");
    describe(iq);
    Stdio.printf("  bits %d blockLength %d blockBytes %d\n", (i32)iq.bits(), (i32)iq.blockLength(), (i32)iq.blockBytes());
    showF32(iq);
    Map<String, Tensor>* out = new Map();
    out.set(String.withCString("q"), get(w, "Q4_0"));
    try
        {
        Tensor.save(out, "tmp/gg_out.safetensors");
        }
    catch (TensorError e)
        {
        Stdio.printf("  error: %s\n", e.message().cString());
        }
    // A dequantized tensor saves.
    out.set(String.withCString("q"), get(w, "Q4_0").dequantize());
    try
        {
        Tensor.save(out, "tmp/gg_out.safetensors");
        Map<String, Tensor>* back = Tensor.load("tmp/gg_out.safetensors");
        Tensor* sq = get(back, "q");
        Stdio.printf("saved dequantized Q4_0: %s [%d, %d]\n", sq.dtype().cString(), (i32)sq.shape(0), (i32)sq.shape(1));
        }
    catch (TensorError e)
        {
        Stdio.printf("  error: %s\n", e.message().cString());
        }
    }

// ── H: hostile files ─────────────────────────────────────────────────────

// A header with these counts, then the bytes in `rest`.
void raw(u8* path, u32 version, u64 nt, u64 nkv, Data* rest)
    {
    Data* f = new Data();
    f.appendBytes("GGUF", 4);
    putLE(f, version, 4);
    putLE(f, nt, 8);
    putLE(f, nkv, 8);
    if (rest != (Data*)0)
        f.append(rest);
    writeData(path, f);
    }

void refuse(u8* what, u8* path)
    {
    Stdio.printf("%s\n", what);
    if (loadOrNull(path) != (Map<String, Tensor>*)0)
        Stdio.printf("  LOADED\n");
    }

GG* oneTensor(u32 g, u64 d0, u64 d1, u32 nd)
    {
    GG* x = new GG();
    x.tensorAt("t", g, nd, d0, d1, 0, 0);
    return x;
    }

void hostile(void)
    {
    Stdio.printf("H: hostile files\n");
    Data* f = new Data();
    f.appendBytes("GGUF", 4);
    putLE(f, 3, 4);
    writeData("tmp/gg_h.gguf", f);
    refuse("the header cut short", "tmp/gg_h.gguf");
    raw("tmp/gg_h.gguf", 1, 0, 0, (Data*)0);
    refuse("version 1", "tmp/gg_h.gguf");
    raw("tmp/gg_h.gguf", 4, 0, 0, (Data*)0);
    refuse("version 4", "tmp/gg_h.gguf");
    raw("tmp/gg_h.gguf", $03000000, 0, 0, (Data*)0);
    refuse("big-endian", "tmp/gg_h.gguf");
    raw("tmp/gg_h.gguf", 3, 0, $10000000000, (Data*)0);
    refuse("a key count the file cannot hold", "tmp/gg_h.gguf");
    raw("tmp/gg_h.gguf", 3, $10000000000, 0, (Data*)0);
    refuse("a tensor count the file cannot hold", "tmp/gg_h.gguf");
    Data* r = new Data();
    putLE(r, 1000, 8);
    r.appendBytes("abcdefghijklmnopqrstuvwxyz", 26);
    raw("tmp/gg_h.gguf", 3, 0, 1, r);
    refuse("a key longer than the file", "tmp/gg_h.gguf");
    r = new Data();
    putStr(r, "k");
    putLE(r, 13, 4);
    putLE(r, 0, 8);
    raw("tmp/gg_h.gguf", 3, 0, 1, r);
    refuse("a value of unknown type", "tmp/gg_h.gguf");
    r = new Data();
    putStr(r, "k");
    putLE(r, 7, 4);
    putLE(r, 2, 1);
    putLE(r, 0, 8);
    raw("tmp/gg_h.gguf", 3, 0, 1, r);
    refuse("a bool of 2", "tmp/gg_h.gguf");
    r = new Data();
    putStr(r, "k");
    putLE(r, 8, 4);
    putLE(r, $FFFFFFFFFFFFFFF0, 8);
    raw("tmp/gg_h.gguf", 3, 0, 1, r);
    refuse("a string length near 2^64", "tmp/gg_h.gguf");
    r = new Data();
    putStr(r, "k");
    putLE(r, 9, 4);
    putLE(r, 13, 4);
    putLE(r, 0, 8);
    raw("tmp/gg_h.gguf", 3, 0, 1, r);
    refuse("an array of unknown type", "tmp/gg_h.gguf");
    r = new Data();
    putStr(r, "k");
    putLE(r, 9, 4);
    putLE(r, 4, 4);
    putLE(r, $4000000000000000, 8);
    putLE(r, 0, 8);
    raw("tmp/gg_h.gguf", 3, 0, 1, r);
    refuse("an array longer than the file", "tmp/gg_h.gguf");
    r = new Data();
    putStr(r, "k");
    putLE(r, 9, 4);
    putLE(r, 8, 4);
    putLE(r, 2, 8);
    putStr(r, "a");
    putLE(r, 500, 8);
    putLE(r, 0, 8);
    raw("tmp/gg_h.gguf", 3, 0, 1, r);
    refuse("a string in an array longer than the file", "tmp/gg_h.gguf");
    r = new Data();
    putStr(r, "k");
    putLE(r, 9, 4);
    putLE(r, 7, 4);
    putLE(r, 3, 8);
    putLE(r, 1, 1);
    putLE(r, 0, 1);
    putLE(r, 3, 1);
    raw("tmp/gg_h.gguf", 3, 0, 1, r);
    refuse("an array holding a bool of 3", "tmp/gg_h.gguf");
    r = new Data();
    putStr(r, "deep");
    putLE(r, 9, 4);
    for (u32 k = 0; k < 17; k++)
        {
        putLE(r, 9, 4);
        putLE(r, 1, 8);
        }
    putLE(r, 0, 4);
    putLE(r, 0, 8);
    raw("tmp/gg_h.gguf", 3, 0, 1, r);
    refuse("arrays nested 17 deep", "tmp/gg_h.gguf");
    GG* g = new GG();
    g.kvU32("k", 1);
    g.kvU32("k", 2);
    g.write("tmp/gg_h.gguf");
    refuse("a key twice", "tmp/gg_h.gguf");
    g = new GG();
    g.key("general.alignment", 10);
    putLE(g.kv, 32, 8);
    g.write("tmp/gg_h.gguf");
    refuse("general.alignment as a u64", "tmp/gg_h.gguf");
    g = new GG();
    g.kvU32("general.alignment", 48);
    g.write("tmp/gg_h.gguf");
    refuse("general.alignment 48", "tmp/gg_h.gguf");
    g = new GG();
    g.kvU32("general.alignment", 0);
    g.write("tmp/gg_h.gguf");
    refuse("general.alignment 0", "tmp/gg_h.gguf");
    r = new Data();
    putLE(r, 500, 8);
    r.appendBytes("abcdefghijklmnopqrstuvwxyz", 26);
    raw("tmp/gg_h.gguf", 3, 1, 0, r);
    refuse("a tensor name longer than the file", "tmp/gg_h.gguf");
    r = new Data();
    putStr(r, "t");
    putLE(r, 9, 4);
    for (u32 k = 0; k < 10; k++)
        putLE(r, 1, 8);
    raw("tmp/gg_h.gguf", 3, 1, 0, r);
    refuse("9 dimensions", "tmp/gg_h.gguf");
    oneTensor(0, $8000000000000000, 0, 1).write("tmp/gg_h.gguf");
    refuse("a dimension of 2^63", "tmp/gg_h.gguf");
    oneTensor(0, $100000000, $100000000, 2).write("tmp/gg_h.gguf");
    refuse("dimensions whose product overflows", "tmp/gg_h.gguf");
    oneTensor(15, $7FFFFFFFFFFFFF00, 2, 2).write("tmp/gg_h.gguf");
    refuse("Q8_K blocks whose bytes overflow", "tmp/gg_h.gguf");
    oneTensor(0, $1000000000000000, 1, 2).write("tmp/gg_h.gguf");
    refuse("data larger than the file", "tmp/gg_h.gguf");
    oneTensor(12, 100, 1, 2).write("tmp/gg_h.gguf");
    refuse("Q4_K rows of 100", "tmp/gg_h.gguf");
    oneTensor(4, 32, 1, 2).write("tmp/gg_h.gguf");
    refuse("ggml type 4, which ggml retired", "tmp/gg_h.gguf");
    oneTensor(99, 32, 1, 2).write("tmp/gg_h.gguf");
    refuse("ggml type 99", "tmp/gg_h.gguf");
    g = new GG();
    g.tensorAt("t", 0, 1, 1, 0, 0, 4);
    g.data = bytesOf(0, 0, 0, 0, 4, 4);
    g.write("tmp/gg_h.gguf");
    refuse("an offset off the alignment", "tmp/gg_h.gguf");
    g = new GG();
    g.tensorAt("t", 0, 1, 4, 0, 0, 0);
    g.data = bytesOf(0, 0, 0, 0, 4, 2);
    g.padLast = false;
    g.write("tmp/gg_h.gguf");
    refuse("data past the end of the file", "tmp/gg_h.gguf");
    g = new GG();
    g.tensorAt("a", 0, 1, 4, 0, 0, 0);
    g.tensorAt("b", 0, 1, 4, 0, 0, 0);
    g.data = bytesOf(0, 0, 0, 0, 4, 4);
    g.write("tmp/gg_h.gguf");
    refuse("two tensors at one offset", "tmp/gg_h.gguf");
    g = new GG();
    g.tensorAt("a", 0, 1, 4, 0, 0, 0);
    g.tensorAt("b", 0, 1, 4, 0, 0, 64);
    g.data = new Data();
    for (u32 k = 0; k < 80; k++)
        g.data.appendByte(0);
    g.write("tmp/gg_h.gguf");
    refuse("a gap between tensors", "tmp/gg_h.gguf");
    g = new GG();
    g.tensorAt("a", 0, 1, 4, 0, 0, 32);
    g.data = new Data();
    for (u32 k = 0; k < 48; k++)
        g.data.appendByte(0);
    g.write("tmp/gg_h.gguf");
    refuse("the first tensor not at 0", "tmp/gg_h.gguf");
    g = new GG();
    g.tensor("a", 0, 1, 1, 0, 0, bytesOf(0, 0, 0, 0, 4, 1));
    g.tensor("a", 0, 1, 1, 0, 0, bytesOf(0, 0, 0, 0, 4, 1));
    g.write("tmp/gg_h.gguf");
    refuse("a tensor name twice", "tmp/gg_h.gguf");
    g = new GG();
    g.tensor("a", 0, 1, 1, 0, 0, bytesOf(0, 0, 0, 0, 4, 1));
    g.padData();
    g.data.appendByte(1);
    g.write("tmp/gg_h.gguf");
    refuse("bytes after the last tensor's padding", "tmp/gg_h.gguf");
    g = new GG();
    g.kvStr("k", "v");
    g.padLast = false;
    Data* nt = g.build();
    nt.appendByte(9);
    for (u32 k = 0; k < 40; k++)
        nt.appendByte(0);
    writeData("tmp/gg_h.gguf", nt);
    refuse("bytes after a header with no tensors", "tmp/gg_h.gguf");
    raw("tmp/gg_h.gguf", 3, 1, 0, (Data*)0);
    refuse("a tensor count with nothing after it", "tmp/gg_h.gguf");
    Stdio.printf("loadGGUF of a file that does not exist\n");
    ggufOrNull("tmp/gg_none.gguf");
    Files.writeData(String.withCString("tmp/gg_h.gguf"), Data.withBytes("GGUX0000", 8));
    Stdio.printf("loadGGUF of another kind of file\n");
    ggufOrNull("tmp/gg_h.gguf");

    // Every truncation of a file with metadata and tensors: refused while it
    // cuts the header or the data, loaded when it cuts only the padding after
    // the last tensor (4 bytes at 640, padded to 672).
    Data* whole = Files.readData(String.withCString("tmp/gg_meta.gguf"));
    u32 len = whole.length();
    u32 refused = 0;
    u32 padOnly = 0;
    for (u32 n = 8; n < len; n++)
        {
        writeData("tmp/gg_h.gguf", whole.subdata(0, n));
        bool ok = loads("tmp/gg_h.gguf");
        if (!ok && n < 644)
            refused = refused + 1;
        if (ok && n >= 644)
            padOnly = padOnly + 1;
        }
    Stdio.printf("truncations of %d bytes: %d of %d refused, %d of %d loaded\n", (i32)len, (i32)refused, 644 - 8,
                 (i32)padOnly, (i32)(len - 644));

    // One byte of the header changed at random, many times: each load ends
    // in a tensor map or a TensorError.
    seed = 77;
    GGUFFile* mf = ggufOrNull("tmp/gg_meta.gguf");
    u32 hdr = (u32)mf.dataOffset();
    u32 ok = 0;
    u32 bad = 0;
    for (u32 n = 0; n < 400; n++)
        {
        Data* c = whole.copy();
        u32 at = 4 + rnd() % (hdr - 4);
        c.setByteAt(at, (u8)rnd());
        writeData("tmp/gg_h.gguf", c);
        if (loads("tmp/gg_h.gguf"))
            ok = ok + 1;
        else
            bad = bad + 1;
        }
    Stdio.printf("corruptions: %d loaded, %d refused\n", (i32)ok, (i32)bad);
    }

i32 main(void)
    {
    Files.createDirectory(String.withCString("tmp"));
    u64 live = TensorStorage.live();
    plainTypes();
    metadata();
    alignment();
    try
        {
        blockTypes();
        }
    catch (TensorError e)
        {
        Stdio.printf("  error: %s\n", e.message().cString());
        }
    hostile();
    Stdio.printf("storages left: %d\n", (i32)(TensorStorage.live() - live));
    return 0;
    }
