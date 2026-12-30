// math_deterministic.xc — Math.exp, Math.ln, Math.pow and Math.tanh give the
// same bits on every CPU target, in float and double (#2107). Each function
// hashes its result over special values, subnormals, overflow and underflow
// boundaries, values near 1, negative bases, and pseudorandom inputs; every
// target prints the same eight hashes. The routines are MathDet.xc's
// (xcFdetExp, xcFdetLn, xcFdetPow, xcFdetTanh and their double forms); a NaN
// result hashes as the canonical quiet NaN, since its payload is the
// hardware's own.
//
//xtc-na: xt6502, m68k — their size-first Math stays outside the guarantee
#import "Stdio.xc"
#import "Math.xc"

u64 h = 0;
u32 r = (u32)0x9E3779B9;

u32 next(void)
    {
    r = r ^ (r << (u32)13);
    r = r ^ (r >> (u32)17);
    r = r ^ (r << (u32)5);
    return r;
    }

u64 next64(void)
    {
    u64 hi = (u64)next();
    u64 lo = (u64)next();
    return (hi << (u64)32) | lo;
    }

void begin(void) { h = 1469598103934665603; }
void mix(u64 v)
    {
    for (u32 i = (u32)0; i < (u32)8; i++)
        {
        h = h ^ ((v >> (i * (u32)8)) & (u64)255);
        h = h * 1099511628211;
        }
    }
u32 f32bits(float f) { return *(u32*)&f; }
u64 f64bits(double d) { return *(u64*)&d; }
void mixf(float f)
    {
    u32 b = f32bits(f);
    if ((b & (u32)0x7FFFFFFF) > (u32)0x7F800000)
        b = (u32)0x7FC00000;
    mix((u64)b);
    }
void mixd(double d)
    {
    u64 b = f64bits(d);
    if ((b & (u64)0x7FFFFFFFFFFFFFFF) > (u64)0x7FF0000000000000)
        b = (u64)0x7FF8000000000000;
    mix(b);
    }
float f32b(u32 b) { return *(float*)&b; }
double f64b(u64 b) { return *(double*)&b; }

u32 e32v[28];
u64 e64v[28];

void initEdges(void)
    {
    e32v[0] = (u32)0x00000000; e32v[1] = (u32)0x80000000; e32v[2] = (u32)0x3F800000; e32v[3] = (u32)0xBF800000;
    e32v[4] = (u32)0x7F800000; e32v[5] = (u32)0xFF800000; e32v[6] = (u32)0x7FC00000; e32v[7] = (u32)0x7FA00000;
    e32v[8] = (u32)0x00000001; e32v[9] = (u32)0x007FFFFF; e32v[10] = (u32)0x00800000; e32v[11] = (u32)0x807FFFFF;
    e32v[12] = (u32)0x7F7FFFFF; e32v[13] = (u32)0xFF7FFFFF; e32v[14] = (u32)0x3F7FFFFF; e32v[15] = (u32)0x3F800001;
    e32v[16] = (u32)0x40000000; e32v[17] = (u32)0xC0000000; e32v[18] = (u32)0x3F000000; e32v[19] = (u32)0xBF000000;
    e32v[20] = (u32)0x42B17217; e32v[21] = (u32)0x42B17218; e32v[22] = (u32)0xC2CFF1B4; e32v[23] = (u32)0xC2CFF1B5;
    e32v[24] = (u32)0x32800000; e32v[25] = (u32)0x33000000; e32v[26] = (u32)0x41700000; e32v[27] = (u32)0x40E00000;
    e64v[0] = (u64)0x0000000000000000; e64v[1] = (u64)0x8000000000000000; e64v[2] = (u64)0x3FF0000000000000;
    e64v[3] = (u64)0xBFF0000000000000; e64v[4] = (u64)0x7FF0000000000000; e64v[5] = (u64)0xFFF0000000000000;
    e64v[6] = (u64)0x7FF8000000000000; e64v[7] = (u64)0x7FF4000000000000; e64v[8] = (u64)0x0000000000000001;
    e64v[9] = (u64)0x000FFFFFFFFFFFFF; e64v[10] = (u64)0x0010000000000000; e64v[11] = (u64)0x800FFFFFFFFFFFFF;
    e64v[12] = (u64)0x7FEFFFFFFFFFFFFF; e64v[13] = (u64)0xFFEFFFFFFFFFFFFF; e64v[14] = (u64)0x3FEFFFFFFFFFFFFF;
    e64v[15] = (u64)0x3FF0000000000001; e64v[16] = (u64)0x4000000000000000; e64v[17] = (u64)0xC000000000000000;
    e64v[18] = (u64)0x3FE0000000000000; e64v[19] = (u64)0xBFE0000000000000; e64v[20] = (u64)0x40862E42FEFA39EF;
    e64v[21] = (u64)0x40862E42FEFA39F0; e64v[22] = (u64)0xC0874910D52D3051; e64v[23] = (u64)0xC0874910D52D3052;
    e64v[24] = (u64)0x3C90000000000000; e64v[25] = (u64)0x3CA0000000000000; e64v[26] = (u64)0x4024000000000000;
    e64v[27] = (u64)0x401C000000000000;
    }

i32 main(void)
    {
    initEdges();
    // exp, float: all edges, then randoms with exponents spanning overflow and underflow
    begin();
    for (u32 i = (u32)0; i < (u32)28; i++)
        mixf(Math.exp(f32b(e32v[i])));
    for (u32 i = (u32)0; i < (u32)0x6000; i++)
        {
        u32 b = next();
        if ((i & (u32)3) == (u32)0) b = (b & (u32)0x80000000) | (((u32)90 + (b & (u32)30)) << (u32)23) | (b & (u32)0x7FFFFF);
        else if ((i & (u32)3) == (u32)1) b = (b & (u32)0x80000000) | (((u32)90 + (b & (u32)30)) << (u32)23) | (b & (u32)0x7FFFFF);
        mixf(Math.exp(f32b(b)));
        }
    Stdio.printf("exp f32 %016llx\n", h);

    // ln, float
    begin();
    for (u32 i = (u32)0; i < (u32)28; i++)
        mixf(Math.ln(f32b(e32v[i])));
    for (u32 i = (u32)0; i < (u32)0x6000; i++)
        {
        u32 b = next();
        if ((i & (u32)3) == (u32)0) b = (b & (u32)0x807FFFFF) | ((b & (u32)255) << (u32)23);
        else if ((i & (u32)3) == (u32)1) b = (b & (u32)0x80000000) | (u32)0x3F800000 | (b & (u32)0x7FFFFF);
        mixf(Math.ln(f32b(b)));
        }
    Stdio.printf("ln f32 %016llx\n", h);

    // tanh, float
    begin();
    for (u32 i = (u32)0; i < (u32)28; i++)
        mixf(Math.tanh(f32b(e32v[i])));
    for (u32 i = (u32)0; i < (u32)0x6000; i++)
        {
        u32 b = next();
        if ((i & (u32)3) == (u32)0) b = (b & (u32)0x80000000) | (((u32)110 + (b & (u32)24)) << (u32)23) | (b & (u32)0x7FFFFF);
        else if ((i & (u32)3) == (u32)1) b = (b & (u32)0x807FFFFF) | ((b & (u32)255) << (u32)23);
        mixf(Math.tanh(f32b(b)));
        }
    Stdio.printf("tanh f32 %016llx\n", h);

    // pow, float: the edge pairs and randoms
    begin();
    for (u32 i = (u32)0; i < (u32)28; i++)
        for (u32 j = (u32)0; j < (u32)28; j++)
            mixf(Math.pow(f32b(e32v[i]), f32b(e32v[j])));
    for (u32 i = (u32)0; i < (u32)0x6000; i++)
        {
        u32 xb = next();
        u32 yb = next();
        if ((i & (u32)3) == (u32)0) yb = (yb & (u32)0x807FFFFF) | (((u32)118 + (yb & (u32)16)) << (u32)23);
        else if ((i & (u32)3) == (u32)1) xb = (xb & (u32)0x80000000) | (u32)0x3F800000 | (xb & (u32)0x7FFFFF);
        mixf(Math.pow(f32b(xb), f32b(yb)));
        mixf(Math.pow(f32b(xb), (i16)((i32)(i & (u32)15) - (i32)7)));
        }
    Stdio.printf("pow f32 %016llx\n", h);

    // exp, double
    begin();
    for (u32 i = (u32)0; i < (u32)28; i++)
        mixd(Math.exp(f64b(e64v[i])));
    for (u32 i = (u32)0; i < (u32)0x6000; i++)
        {
        u64 b = next64();
        if ((i & (u32)3) == (u32)0) b = (b & (u64)0x8000000000000000) | (((u64)800 + (b & (u64)250)) << (u64)52) | (b & (u64)0xFFFFFFFFFFFFF);
        mixd(Math.exp(f64b(b)));
        }
    Stdio.printf("exp f64 %016llx\n", h);

    // ln, double
    begin();
    for (u32 i = (u32)0; i < (u32)28; i++)
        mixd(Math.ln(f64b(e64v[i])));
    for (u32 i = (u32)0; i < (u32)0x6000; i++)
        {
        u64 b = next64();
        if ((i & (u32)3) == (u32)0) b = (b & (u64)0x800FFFFFFFFFFFFF) | ((b & (u64)0x2047) << (u64)52);
        else if ((i & (u32)3) == (u32)1) b = (b & (u64)0x8000000000000000) | (u64)0x3FF0000000000000 | (b & (u64)0xFFFFFFFFFFFFF);
        mixd(Math.ln(f64b(b)));
        }
    Stdio.printf("ln f64 %016llx\n", h);

    // tanh, double
    begin();
    for (u32 i = (u32)0; i < (u32)28; i++)
        mixd(Math.tanh(f64b(e64v[i])));
    for (u32 i = (u32)0; i < (u32)0x6000; i++)
        {
        u64 b = next64();
        if ((i & (u32)3) == (u32)0) b = (b & (u64)0x8000000000000000) | (((u64)990 + (b & (u64)66)) << (u64)52) | (b & (u64)0xFFFFFFFFFFFFF);
        else if ((i & (u32)3) == (u32)1) b = (b & (u64)0x800FFFFFFFFFFFFF) | ((b & (u64)0x2047) << (u64)52);
        mixd(Math.tanh(f64b(b)));
        }
    Stdio.printf("tanh f64 %016llx\n", h);

    // pow, double
    begin();
    for (u32 i = (u32)0; i < (u32)28; i++)
        for (u32 j = (u32)0; j < (u32)28; j++)
            mixd(Math.pow(f64b(e64v[i]), f64b(e64v[j])));
    for (u32 i = (u32)0; i < (u32)0x6000; i++)
        {
        u64 xb = next64();
        u64 yb = next64();
        if ((i & (u32)3) == (u32)0) yb = (yb & (u64)0x800FFFFFFFFFFFFF) | (((u64)0x1015 + (yb & (u64)16)) << (u64)52);
        else if ((i & (u32)3) == (u32)1) xb = (xb & (u64)0x8000000000000000) | (u64)0x3FF0000000000000 | (xb & (u64)0xFFFFFFFFFFFFF);
        mixd(Math.pow(f64b(xb), f64b(yb)));
        mixd(Math.pow(f64b(xb), (i32)((i & (u32)15) - (u32)7)));
        }
    Stdio.printf("pow f64 %016llx\n", h);

    // The same routines called from a :goal(speed) loop, where a multiply
    // may fuse into the add after it, give the same bits as plain calls: the
    // fusion never reaches inside them.
    u32 n = (u32)512;
    float* fx = new float[n];
    float* fy = new float[n];
    double* dx = new double[n];
    double* dy = new double[n];
    float* fo = new float[n * (u32)4];
    double* dout = new double[n * (u32)4];
    for (u32 i = (u32)0; i < n; i++)
        {
        fx[i] = f32b((next() & (u32)0x807FFFFF) | (((u32)118 + (next() & (u32)15)) << (u32)23));
        fy[i] = f32b((next() & (u32)0x007FFFFF) | (((u32)120 + (next() & (u32)15)) << (u32)23));
        dx[i] = f64b((next64() & (u64)0x800FFFFFFFFFFFFF) | (((u64)1018 + (next64() & (u64)15)) << (u64)52));
        dy[i] = f64b((next64() & (u64)0x000FFFFFFFFFFFFF) | (((u64)1020 + (next64() & (u64)15)) << (u64)52));
        }
    for (u32 i = (u32)0; i < n; i++) :goal(speed)
        {
        fo[i * (u32)4] = Math.exp(fx[i]);
        fo[i * (u32)4 + (u32)1] = Math.ln(fy[i]);
        fo[i * (u32)4 + (u32)2] = Math.tanh(fx[i]);
        fo[i * (u32)4 + (u32)3] = Math.pow(fy[i], fx[i]);
        dout[i * (u32)4] = Math.exp(dx[i]);
        dout[i * (u32)4 + (u32)1] = Math.ln(dy[i]);
        dout[i * (u32)4 + (u32)2] = Math.tanh(dx[i]);
        dout[i * (u32)4 + (u32)3] = Math.pow(dy[i], dx[i]);
        }
    u32 bad = (u32)0;
    for (u32 i = (u32)0; i < n; i++)
        {
        if (f32bits(fo[i * (u32)4]) != f32bits(Math.exp(fx[i]))) bad++;
        if (f32bits(fo[i * (u32)4 + (u32)1]) != f32bits(Math.ln(fy[i]))) bad++;
        if (f32bits(fo[i * (u32)4 + (u32)2]) != f32bits(Math.tanh(fx[i]))) bad++;
        if (f32bits(fo[i * (u32)4 + (u32)3]) != f32bits(Math.pow(fy[i], fx[i]))) bad++;
        if (f64bits(dout[i * (u32)4]) != f64bits(Math.exp(dx[i]))) bad++;
        if (f64bits(dout[i * (u32)4 + (u32)1]) != f64bits(Math.ln(dy[i]))) bad++;
        if (f64bits(dout[i * (u32)4 + (u32)2]) != f64bits(Math.tanh(dx[i]))) bad++;
        if (f64bits(dout[i * (u32)4 + (u32)3]) != f64bits(Math.pow(dy[i], dx[i]))) bad++;
        }
    Stdio.printf("speed loop: %u differ\n", bad);
    return 0;
    }
