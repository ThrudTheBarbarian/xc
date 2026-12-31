// math_deterministic.xc — Math.exp, Math.ln, Math.pow, Math.tanh, Math.sin,
// Math.cos, Math.atan and Math.atan2 give the same bits on every CPU target,
// in float and double (#2107, #2145). Each function hashes its result over
// special values, subnormals, overflow and underflow boundaries, values near
// 1, negative bases, multiples of pi/2, large arguments and pseudorandom
// inputs; every target prints the same sixteen hashes. The routines are
// MathDet.xc's (xcFdetExp, xcFdetLn, xcFdetPow, xcFdetTanh, xcFdetSin,
// xcFdetCos, xcFdetAtan, xcFdetAtan2 and their double forms); a NaN result
// hashes as the canonical quiet NaN, since its payload is the hardware's own.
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
u32 t32v[32];
u64 t64v[32];

void initTrig(void)
    {
    // boundaries and near-multiples of pi/2 for sin, cos, atan and atan2
    t32v[0] = (u32)0x3F490FD8; t32v[1] = (u32)0x3F490FD9; t32v[2] = (u32)0x3FC90FDB; t32v[3] = (u32)0x3FC90FDC;
    t32v[4] = (u32)0x3FC90FE0; t32v[5] = (u32)0x3FC90F00; t32v[6] = (u32)0x40490FDB; t32v[7] = (u32)0x40C90FDB;
    t32v[8] = (u32)0x42235D01; t32v[9] = (u32)0xC2235D01; t32v[10] = (u32)0x426EC3A7; t32v[11] = (u32)0x43490F80;
    t32v[12] = (u32)0x43490F81; t32v[13] = (u32)0x501502F9; t32v[14] = (u32)0x545004D2; t32v[15] = (u32)0x6F000000;
    t32v[16] = (u32)0x7F7FFFFF; t32v[17] = (u32)0x7F7FFFFE; t32v[18] = (u32)0x00800000; t32v[19] = (u32)0x007FFFFF;
    t32v[20] = (u32)0x00000001; t32v[21] = (u32)0x80000001; t32v[22] = (u32)0x3EE00000; t32v[23] = (u32)0x3EDFFFFF;
    t32v[24] = (u32)0x3F300000; t32v[25] = (u32)0x3F980000; t32v[26] = (u32)0x401C0000; t32v[27] = (u32)0x31000000;
    t32v[28] = (u32)0x30FFFFFF; t32v[29] = (u32)0x50800000; t32v[30] = (u32)0x507FFFFF; t32v[31] = (u32)0x4B000000;
    t64v[0] = (u64)0x3FE921FB54442D18; t64v[1] = (u64)0x3FE921FB54442D19; t64v[2] = (u64)0x3FF921FB54442D18; t64v[3] = (u64)0x3FF921FB54442D19;
    t64v[4] = (u64)0x400921FB54442D18; t64v[5] = (u64)0x401921FB54442D18; t64v[6] = (u64)0x413921FB54442D18; t64v[7] = (u64)0x413921FB54442D19;
    t64v[8] = (u64)0x4330000000000000; t64v[9] = (u64)0x43E0000000000000; t64v[10] = (u64)0xC1EEC30000000000; t64v[11] = (u64)0x7FEFFFFFFFFFFFFF;
    t64v[12] = (u64)0x0080000000000000; t64v[13] = (u64)0x0000000000000001; t64v[14] = (u64)0x8000000000000001; t64v[15] = (u64)0x3E3FFFFF00000000;
    t64v[16] = (u64)0x3E40000000000000; t64v[17] = (u64)0x3C90000000000000; t64v[18] = (u64)0x3C8FFFFF00000000; t64v[19] = (u64)0x3FDC000000000000;
    t64v[20] = (u64)0x3FDBFFFFFFFFFFFF; t64v[21] = (u64)0x3FF3000000000000; t64v[22] = (u64)0x4003800000000000; t64v[23] = (u64)0x4410000000000000;
    t64v[24] = (u64)0x440FFFFFFFFFFFFF; t64v[25] = (u64)0x3D00000000000000; t64v[26] = (u64)0x3E7FFFFFFFFFFFFF; t64v[27] = (u64)0x3EB0C6F7A0B5ED8D;
    t64v[28] = (u64)0x4000000000000000; t64v[29] = (u64)0xBFF0000000000000; t64v[30] = (u64)0x3FF0000000000000; t64v[31] = (u64)0x4024000000000000;
    }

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
    initTrig();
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

    // sin, float: edges, boundary values, then randoms over every exponent
    begin();
    for (u32 i = (u32)0; i < (u32)28; i++)
        mixf(Math.sin(f32b(e32v[i])));
    for (u32 i = (u32)0; i < (u32)32; i++)
        mixf(Math.sin(f32b(t32v[i])));
    for (u32 i = (u32)0; i < (u32)0x8000; i++)
        {
        u32 b = next();
        if ((i & (u32)3) == (u32)0) b = (b & (u32)0x80000000) | (((u32)100 + (b & (u32)30)) << (u32)23) | (b & (u32)0x7FFFFF);
        mixf(Math.sin(f32b(b)));
        }
    Stdio.printf("sin f32 %016llx\n", h);

    // cos, float
    begin();
    for (u32 i = (u32)0; i < (u32)28; i++)
        mixf(Math.cos(f32b(e32v[i])));
    for (u32 i = (u32)0; i < (u32)32; i++)
        mixf(Math.cos(f32b(t32v[i])));
    for (u32 i = (u32)0; i < (u32)0x8000; i++)
        {
        u32 b = next();
        if ((i & (u32)3) == (u32)0) b = (b & (u32)0x80000000) | (((u32)100 + (b & (u32)30)) << (u32)23) | (b & (u32)0x7FFFFF);
        mixf(Math.cos(f32b(b)));
        }
    Stdio.printf("cos f32 %016llx\n", h);

    // atan, float
    begin();
    for (u32 i = (u32)0; i < (u32)28; i++)
        mixf(Math.atan(f32b(e32v[i])));
    for (u32 i = (u32)0; i < (u32)32; i++)
        mixf(Math.atan(f32b(t32v[i])));
    for (u32 i = (u32)0; i < (u32)0x8000; i++)
        {
        u32 b = next();
        if ((i & (u32)3) == (u32)0) b = (b & (u32)0x807FFFFF) | (((u32)100 + (b & (u32)30)) << (u32)23);
        mixf(Math.atan(f32b(b)));
        }
    Stdio.printf("atan f32 %016llx\n", h);

    // atan2, float: the edge pairs, the boundary values paired, then randoms
    // with biased exponents so every ratio branch is taken
    begin();
    for (u32 i = (u32)0; i < (u32)28; i++)
        for (u32 j = (u32)0; j < (u32)28; j++)
            mixf(Math.atan2(f32b(e32v[i]), f32b(e32v[j])));
    for (u32 i = (u32)0; i < (u32)32; i++)
        for (u32 j = (u32)0; j < (u32)32; j++)
            mixf(Math.atan2(f32b(t32v[i]), f32b(t32v[j])));
    for (u32 i = (u32)0; i < (u32)0x8000; i++)
        {
        u32 yb = next();
        u32 xb = next();
        if ((i & (u32)7) == (u32)0) xb = (xb & (u32)0x807FFFFF) | (((u32)1 + (xb >> (u32)23) % (u32)8) << (u32)23);
        else if ((i & (u32)7) == (u32)1) xb = (xb & (u32)0x80000000) | ((xb & (u32)0x7FFFFF) + (u32)1);
        else if ((i & (u32)7) == (u32)2) yb = (yb & (u32)0x807FFFFF) | (((u32)1 + (yb >> (u32)23) % (u32)8) << (u32)23);
        else if ((i & (u32)7) == (u32)3) yb = (yb & (u32)0x80000000) | ((yb & (u32)0x7FFFFF) + (u32)1);
        else if ((i & (u32)7) == (u32)4) { xb = (xb & (u32)0x807FFFFF) | (((u32)120 + (xb >> (u32)23) % (u32)30) << (u32)23); yb = (yb & (u32)0x807FFFFF) | (((u32)120 + (yb >> (u32)23) % (u32)30) << (u32)23); }
        else if ((i & (u32)7) == (u32)5) { xb = (xb & (u32)0x80000000) | (((u32)1 + (xb >> (u32)23) % (u32)4) << (u32)23) | (xb & (u32)0x7FFFFF); yb = (yb & (u32)0x80000000) | (((u32)200 + (yb >> (u32)23) % (u32)50) << (u32)23); }
        else if ((i & (u32)7) == (u32)6) { yb = (yb & (u32)0x80000000) | (((u32)1 + (yb >> (u32)23) % (u32)4) << (u32)23) | (yb & (u32)0x7FFFFF); xb = (xb & (u32)0x80000000) | (((u32)180 + (xb >> (u32)23) % (u32)70) << (u32)23); }
        else { yb = (yb & (u32)0x80000000) | (((u32)134 + (yb >> (u32)23) % (u32)120) << (u32)23) | (yb & (u32)0x7FFFFF); xb = (xb & (u32)0x80000000) | (((u32)100 + (xb >> (u32)23) % (u32)150) << (u32)23) | (xb & (u32)0x7FFFFF); }
        mixf(Math.atan2(f32b(yb), f32b(xb)));
        }
    Stdio.printf("atan2 f32 %016llx\n", h);

    // sin, double
    begin();
    for (u32 i = (u32)0; i < (u32)28; i++)
        mixd(Math.sin(f64b(e64v[i])));
    for (u32 i = (u32)0; i < (u32)32; i++)
        mixd(Math.sin(f64b(t64v[i])));
    for (u32 i = (u32)0; i < (u32)0x8000; i++)
        {
        u64 b = next64();
        if ((i & (u32)3) == (u32)0) b = (b & (u64)0x8000000000000000) | (((u64)900 + (b & (u64)250)) << (u64)52) | (b & (u64)0xFFFFFFFFFFFFF);
        mixd(Math.sin(f64b(b)));
        }
    Stdio.printf("sin f64 %016llx\n", h);

    // cos, double
    begin();
    for (u32 i = (u32)0; i < (u32)28; i++)
        mixd(Math.cos(f64b(e64v[i])));
    for (u32 i = (u32)0; i < (u32)32; i++)
        mixd(Math.cos(f64b(t64v[i])));
    for (u32 i = (u32)0; i < (u32)0x8000; i++)
        {
        u64 b = next64();
        if ((i & (u32)3) == (u32)0) b = (b & (u64)0x8000000000000000) | (((u64)900 + (b & (u64)250)) << (u64)52) | (b & (u64)0xFFFFFFFFFFFFF);
        mixd(Math.cos(f64b(b)));
        }
    Stdio.printf("cos f64 %016llx\n", h);

    // atan, double
    begin();
    for (u32 i = (u32)0; i < (u32)28; i++)
        mixd(Math.atan(f64b(e64v[i])));
    for (u32 i = (u32)0; i < (u32)32; i++)
        mixd(Math.atan(f64b(t64v[i])));
    for (u32 i = (u32)0; i < (u32)0x8000; i++)
        {
        u64 b = next64();
        if ((i & (u32)3) == (u32)0) b = (b & (u64)0x800FFFFFFFFFFFFF) | (((u64)900 + (b & (u64)250)) << (u64)52);
        mixd(Math.atan(f64b(b)));
        }
    Stdio.printf("atan f64 %016llx\n", h);

    // atan2, double
    begin();
    for (u32 i = (u32)0; i < (u32)28; i++)
        for (u32 j = (u32)0; j < (u32)28; j++)
            mixd(Math.atan2(f64b(e64v[i]), f64b(e64v[j])));
    for (u32 i = (u32)0; i < (u32)32; i++)
        for (u32 j = (u32)0; j < (u32)32; j++)
            mixd(Math.atan2(f64b(t64v[i]), f64b(t64v[j])));
    for (u32 i = (u32)0; i < (u32)0x8000; i++)
        {
        u64 yb = next64();
        u64 xb = next64();
        if ((i & (u32)7) == (u32)0) xb = (xb & (u64)0x800FFFFFFFFFFFFF) | (((u64)1 + (xb >> (u64)52) % (u64)8) << (u64)52);
        else if ((i & (u32)7) == (u32)1) xb = (xb & (u64)0x8000000000000000) | ((xb & (u64)0xFFFFFFFFFFFFF) + (u64)1);
        else if ((i & (u32)7) == (u32)2) yb = (yb & (u64)0x800FFFFFFFFFFFFF) | (((u64)1 + (yb >> (u64)52) % (u64)8) << (u64)52);
        else if ((i & (u32)7) == (u32)3) yb = (yb & (u64)0x8000000000000000) | ((yb & (u64)0xFFFFFFFFFFFFF) + (u64)1);
        else if ((i & (u32)7) == (u32)4) { xb = (xb & (u64)0x800FFFFFFFFFFFFF) | (((u64)1016 + (xb >> (u64)52) % (u64)30) << (u64)52); yb = (yb & (u64)0x800FFFFFFFFFFFFF) | (((u64)1016 + (yb >> (u64)52) % (u64)30) << (u64)52); }
        else if ((i & (u32)7) == (u32)5) { xb = (xb & (u64)0x8000000000000000) | (((u64)1 + (xb >> (u64)52) % (u64)4) << (u64)52) | (xb & (u64)0xFFFFFFFFFFFFF); yb = (yb & (u64)0x8000000000000000) | (((u64)1060 + (yb >> (u64)52) % (u64)60) << (u64)52); }
        else if ((i & (u32)7) == (u32)6) { yb = (yb & (u64)0x8000000000000000) | (((u64)1 + (yb >> (u64)52) % (u64)4) << (u64)52) | (yb & (u64)0xFFFFFFFFFFFFF); xb = (xb & (u64)0x8000000000000000) | (((u64)1040 + (xb >> (u64)52) % (u64)70) << (u64)52); }
        else { yb = (yb & (u64)0x8000000000000000) | (((u64)980 + (yb >> (u64)52) % (u64)600) << (u64)52) | (yb & (u64)0xFFFFFFFFFFFFF); xb = (xb & (u64)0x8000000000000000) | (((u64)960 + (xb >> (u64)52) % (u64)900) << (u64)52) | (xb & (u64)0xFFFFFFFFFFFFF); }
        mixd(Math.atan2(f64b(yb), f64b(xb)));
        }
    Stdio.printf("atan2 f64 %016llx\n", h);

    // The same routines called from a :goal(speed) loop, where a multiply
    // may fuse into the add after it, give the same bits as plain calls: the
    // fusion never reaches inside them.
    u32 n = (u32)512;
    float* fx = new float[n];
    float* fy = new float[n];
    double* dx = new double[n];
    double* dy = new double[n];
    float* fo = new float[n * (u32)8];
    double* dout = new double[n * (u32)8];
    for (u32 i = (u32)0; i < n; i++)
        {
        fx[i] = f32b((next() & (u32)0x807FFFFF) | (((u32)118 + (next() & (u32)15)) << (u32)23));
        fy[i] = f32b((next() & (u32)0x007FFFFF) | (((u32)120 + (next() & (u32)15)) << (u32)23));
        dx[i] = f64b((next64() & (u64)0x800FFFFFFFFFFFFF) | (((u64)1018 + (next64() & (u64)15)) << (u64)52));
        dy[i] = f64b((next64() & (u64)0x000FFFFFFFFFFFFF) | (((u64)1020 + (next64() & (u64)15)) << (u64)52));
        }
    for (u32 i = (u32)0; i < n; i++) :goal(speed)
        {
        fo[i * (u32)8] = Math.exp(fx[i]);
        fo[i * (u32)8 + (u32)1] = Math.ln(fy[i]);
        fo[i * (u32)8 + (u32)2] = Math.tanh(fx[i]);
        fo[i * (u32)8 + (u32)3] = Math.pow(fy[i], fx[i]);
        fo[i * (u32)8 + (u32)4] = Math.sin(fx[i]);
        fo[i * (u32)8 + (u32)5] = Math.cos(fx[i]);
        fo[i * (u32)8 + (u32)6] = Math.atan(fx[i]);
        fo[i * (u32)8 + (u32)7] = Math.atan2(fy[i], fx[i]);
        dout[i * (u32)8] = Math.exp(dx[i]);
        dout[i * (u32)8 + (u32)1] = Math.ln(dy[i]);
        dout[i * (u32)8 + (u32)2] = Math.tanh(dx[i]);
        dout[i * (u32)8 + (u32)3] = Math.pow(dy[i], dx[i]);
        dout[i * (u32)8 + (u32)4] = Math.sin(dx[i]);
        dout[i * (u32)8 + (u32)5] = Math.cos(dx[i]);
        dout[i * (u32)8 + (u32)6] = Math.atan(dx[i]);
        dout[i * (u32)8 + (u32)7] = Math.atan2(dy[i], dx[i]);
        }
    u32 bad = (u32)0;
    for (u32 i = (u32)0; i < n; i++)
        {
        if (f32bits(fo[i * (u32)8]) != f32bits(Math.exp(fx[i]))) bad++;
        if (f32bits(fo[i * (u32)8 + (u32)1]) != f32bits(Math.ln(fy[i]))) bad++;
        if (f32bits(fo[i * (u32)8 + (u32)2]) != f32bits(Math.tanh(fx[i]))) bad++;
        if (f32bits(fo[i * (u32)8 + (u32)3]) != f32bits(Math.pow(fy[i], fx[i]))) bad++;
        if (f32bits(fo[i * (u32)8 + (u32)4]) != f32bits(Math.sin(fx[i]))) bad++;
        if (f32bits(fo[i * (u32)8 + (u32)5]) != f32bits(Math.cos(fx[i]))) bad++;
        if (f32bits(fo[i * (u32)8 + (u32)6]) != f32bits(Math.atan(fx[i]))) bad++;
        if (f32bits(fo[i * (u32)8 + (u32)7]) != f32bits(Math.atan2(fy[i], fx[i]))) bad++;
        if (f64bits(dout[i * (u32)8]) != f64bits(Math.exp(dx[i]))) bad++;
        if (f64bits(dout[i * (u32)8 + (u32)1]) != f64bits(Math.ln(dy[i]))) bad++;
        if (f64bits(dout[i * (u32)8 + (u32)2]) != f64bits(Math.tanh(dx[i]))) bad++;
        if (f64bits(dout[i * (u32)8 + (u32)3]) != f64bits(Math.pow(dy[i], dx[i]))) bad++;
        if (f64bits(dout[i * (u32)8 + (u32)4]) != f64bits(Math.sin(dx[i]))) bad++;
        if (f64bits(dout[i * (u32)8 + (u32)5]) != f64bits(Math.cos(dx[i]))) bad++;
        if (f64bits(dout[i * (u32)8 + (u32)6]) != f64bits(Math.atan(dx[i]))) bad++;
        if (f64bits(dout[i * (u32)8 + (u32)7]) != f64bits(Math.atan2(dy[i], dx[i]))) bad++;
        }
    Stdio.printf("speed loop: %u differ\n", bad);
    return 0;
    }
