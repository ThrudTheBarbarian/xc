//xtc-na: xt6502 — no par runtime on this target (no ParDevice)
// par_gpu_math_accuracy.xc — Math.exp, Math.ln, Math.pow, Math.tanh,
// Math.sin, Math.cos, Math.atan and Math.atan2 in `par` blocks whose goal is
// accuracy (#2107, #2145). Every result must be the CPU's, bit for bit, on
// every GPU: Metal, CUDA, Vulkan and WebGPU print the same deterministic
// routines as helpers, and the CPU runs the same ones. The inputs cover
// zeros, subnormals, infinities and NaNs (a NaN comes out as the canonical
// quiet NaN), signs and magnitudes that overflow or underflow, pow's integer
// and fractional exponents, and for the trig functions multiples of pi/2,
// the argument-reduction and atan/atan2 cutoffs, huge and tiny ratios; the
// rest are spread over the ranges each function meets.
//
// tests/par/math-accuracy-gpu.sh runs this with XC_PAR=gpu on each GPU.
#import "Stdio.xc"
#import "Math.xc"
#import "Par.xc"

#define N 4096

float in0[N];
float in1[N];
float outv[N];

float pbase[N];
float pexp[N];
float pout[N];

float trig0[N];
float trig1[N];

u32 seed = (u32)0x2107C0DE;
u32 rnd(void)
    {
    seed = seed ^ (seed << (u32)13);
    seed = seed ^ (seed >> (u32)17);
    seed = seed ^ (seed << (u32)5);
    return seed;
    }

i32 main(void)
    {
    u32 edge[24];
    edge[0] = (u32)0x00000000; edge[1] = (u32)0x80000000;
    edge[2] = (u32)0x00000001; edge[3] = (u32)0x80000001;
    edge[4] = (u32)0x007FFFFF; edge[5] = (u32)0x807FFFFF;
    edge[6] = (u32)0x00800000; edge[7] = (u32)0x80800000;
    edge[8] = (u32)0x3F800000; edge[9] = (u32)0xBF800000;
    edge[10] = (u32)0x3F800001; edge[11] = (u32)0x3F7FFFFF;
    edge[12] = (u32)0x7F7FFFFF; edge[13] = (u32)0xFF7FFFFF;
    edge[14] = (u32)0x7F800000; edge[15] = (u32)0xFF800000;
    edge[16] = (u32)0x7FC00000; edge[17] = (u32)0xFFC12345;
    edge[18] = (u32)0x7FA00001; edge[19] = (u32)0xFFA00001;
    edge[20] = (u32)0x42B00000; edge[21] = (u32)0xC2D00000;
    edge[22] = (u32)0x3F000000; edge[23] = (u32)0xC2D20000;
    for (u32 i = (u32)0; i < (u32)N; i++)
        {
        u32 b = (u32)0;
        if (i < (u32)144)
            b = edge[i % (u32)24];
        else
            {
            u32 h = rnd();
            u32 k = i & (u32)3;
            if (k == (u32)0)
                b = h;
            else if (k == (u32)1)
                b = (h & (u32)0x807FFFFF) | (((u32)126 + (h % (u32)6)) << (u32)23);
            else if (k == (u32)2)
                b = (h & (u32)0x80000000) | (((h >> (u32)2) % (u32)260) << (u32)23) | (h & (u32)0x7FFFFF);
            else
                b = ((h & (u32)1) << (u32)31) | (((u32)100 + ((h >> (u32)2) % (u32)56)) << (u32)23) | (h & (u32)0x7FFFFF);
            }
        in0[i] = *(float*)&b;
        }
    // pow pairs: Annex F special values first, then random bases and
    // exponents over the ranges pow sees.
    u32 xb[24];
    u32 yb[24];
    xb[0]  = (u32)0x00000000; yb[0]  = (u32)0x3F800000; // 0^1
    xb[1]  = (u32)0x00000000; yb[1]  = (u32)0xBF800000; // 0^-1
    xb[2]  = (u32)0x00000000; yb[2]  = (u32)0x00000000; // 0^0
    xb[3]  = (u32)0x80000000; yb[3]  = (u32)0x40400000; // -0^3
    xb[4]  = (u32)0x80000000; yb[4]  = (u32)0x40000000; // -0^2
    xb[5]  = (u32)0x3F800000; yb[5]  = (u32)0x7FC00000; // 1^NaN
    xb[6]  = (u32)0x3F800000; yb[6]  = (u32)0x7F800000; // 1^inf
    xb[7]  = (u32)0x7FC00000; yb[7]  = (u32)0x00000000; // NaN^0
    xb[8]  = (u32)0xBF800000; yb[8]  = (u32)0x7F800000; // -1^inf
    xb[9]  = (u32)0xBF800000; yb[9]  = (u32)0xFF800000; // -1^-inf
    xb[10] = (u32)0xC0000000; yb[10] = (u32)0x40400000; // -2^3
    xb[11] = (u32)0xC0000000; yb[11] = (u32)0x40000000; // -2^2
    xb[12] = (u32)0xC0000000; yb[12] = (u32)0x3F000000; // -2^0.5
    xb[13] = (u32)0x40000000; yb[13] = (u32)0xC0000000; // 2^-2
    xb[14] = (u32)0x3F000000; yb[14] = (u32)0x7F800000; // 0.5^inf
    xb[15] = (u32)0x40000000; yb[15] = (u32)0x43000000; // 2^128
    xb[16] = (u32)0x40000000; yb[16] = (u32)0x42FE0000; // 2^127
    xb[17] = (u32)0x40000000; yb[17] = (u32)0xC3150000; // 2^-149
    xb[18] = (u32)0x40000000; yb[18] = (u32)0xC3160000; // 2^-150
    xb[19] = (u32)0xC0000000; yb[19] = (u32)0x42FE0000; // -2^127
    xb[20] = (u32)0x00000001; yb[20] = (u32)0x3F000000; // min sub^0.5
    xb[21] = (u32)0x7F7FFFFF; yb[21] = (u32)0x40000000; // max^2
    xb[22] = (u32)0x7F800000; yb[22] = (u32)0xBF800000; // inf^-1
    xb[23] = (u32)0xFF800000; yb[23] = (u32)0x40400000; // -inf^3
    for (u32 i = (u32)0; i < (u32)N; i++)
        {
        if (i < (u32)96)
            {
            pbase[i] = *(float*)&xb[i % (u32)24];
            pexp[i] = *(float*)&yb[(i + (u32)5) % (u32)24];
            continue;
            }
        u32 h = rnd();
        u32 kb = i & (u32)3;
        u32 bb = (u32)0;
        if (kb == (u32)0)
            bb = (h & (u32)0x807FFFFF) | (((u32)120 + ((h >> (u32)3) % (u32)16)) << (u32)23);
        else if (kb == (u32)1)
            bb = (h & (u32)0x80000000) | ((h & (u32)0x7FFFFF) + (u32)1);
        else if (kb == (u32)2)
            bb = (h & (u32)0x807FFFFF) | (((u32)100 + ((h >> (u32)2) % (u32)60)) << (u32)23);
        else
            bb = (h & (u32)0x807FFFFF) | (((h >> (u32)2) % (u32)260) << (u32)23);
        u32 ke = (i >> (u32)2) & (u32)3;
        u32 be = (u32)0;
        if (ke == (u32)0)
            {
            // a small integer exponent
            i32 e = (i32)(h % (u32)9) - (i32)4;
            float ef = (float)e;
            be = *(u32*)&ef;
            }
        else if (ke == (u32)1)
            be = (h & (u32)0x80000000) | (((u32)125 + ((h >> (u32)4) % (u32)5)) << (u32)23) | (h & (u32)0x7FFFFF);
        else if (ke == (u32)2)
            be = (h & (u32)0x80000000) | (((u32)100 + ((h >> (u32)4) % (u32)60)) << (u32)23) | (h & (u32)0x7FFFFF);
        else
            be = (h & (u32)0x3F800000) | (h & (u32)0x80000000);
        pbase[i] = *(float*)&bb;
        pexp[i] = *(float*)&be;
        }
    // trig inputs: all 32 x 32 pairs of edge values (for atan2 as (y, x)),
    // then random values over the exponents each trig function meets.
    u32 tedge[32];
    tedge[0]  = (u32)0x00000000; tedge[1]  = (u32)0x80000000; // +-0
    tedge[2]  = (u32)0x00000001; tedge[3]  = (u32)0x80000001; // min subnormal
    tedge[4]  = (u32)0x007FFFFF; tedge[5]  = (u32)0x807FFFFF; // max subnormal
    tedge[6]  = (u32)0x3F490FDB; tedge[7]  = (u32)0x3FC90FDB; // pi/4, pi/2
    tedge[8]  = (u32)0x3F800000; tedge[9]  = (u32)0xBF800000; // +-1
    tedge[10] = (u32)0x3F800001; tedge[11] = (u32)0x3F7FFFFF; // 1 +- ulp
    tedge[12] = (u32)0x40490FDB; tedge[13] = (u32)0x42B00000; // pi, 88
    tedge[14] = (u32)0xC2D00000; tedge[15] = (u32)0x43490F80; // -104, medium edge
    tedge[16] = (u32)0x43490F81; tedge[17] = (u32)0x4B000000; // 2^23, 2^23
    tedge[18] = (u32)0x50000000; tedge[19] = (u32)0x7F7FFFFF; // 2^33, max
    tedge[20] = (u32)0x7F800000; tedge[21] = (u32)0xFF800000; // +-inf
    tedge[22] = (u32)0x7FC00000; tedge[23] = (u32)0xFFC12345; // NaNs
    tedge[24] = (u32)0x7FA00001; tedge[25] = (u32)0x3E800000; // sNaN, 0.25
    tedge[26] = (u32)0xBF000000; tedge[27] = (u32)0x31000000; // -0.5, atan tiny
    tedge[28] = (u32)0x31000001; tedge[29] = (u32)0x507FFFFF; // atan tiny +, large edge
    tedge[30] = (u32)0x40400000; tedge[31] = (u32)0x3EAAAAAB; // 3, 1/3
    for (u32 i = (u32)0; i < (u32)N; i++)
        {
        if (i < (u32)1024)
            {
            trig0[i] = *(float*)&tedge[i / (u32)32];
            trig1[i] = *(float*)&tedge[((i / (u32)32) + (i % (u32)32)) % (u32)32];
            continue;
            }
        u32 h = rnd();
        u32 k0 = i & (u32)7;
        u32 b0 = (u32)0;
        if (k0 == (u32)0)
            b0 = h;                                        // any bits: huge, NaN, inf
        else if (k0 == (u32)1)
            b0 = (h & (u32)0x807FFFFF) | (((u32)120 + ((h >> (u32)3) % (u32)16)) << (u32)23);
        else if (k0 == (u32)2)
            b0 = (h & (u32)0x807FFFFF) | (((u32)130 + ((h >> (u32)4) % (u32)20)) << (u32)23);
        else if (k0 == (u32)3)
            b0 = (h & (u32)0x807FFFFF) | ((u32)127 << (u32)23);
        else if (k0 == (u32)4)
            b0 = (h & (u32)0x80000000) | ((h & (u32)0x7FFFFF) | (((u32)100 + ((h >> (u32)8) % (u32)28)) << (u32)23));
        else if (k0 == (u32)5)
            b0 = (h & (u32)0x80000000) | (h & (u32)0x7FFFFF);     // subnormals
        else if (k0 == (u32)6)
            b0 = (h & (u32)0x807FFFFF) | (((u32)115 + ((h >> (u32)5) % (u32)30)) << (u32)23);
        else
            b0 = (h & (u32)0x80000000) | ((h & (u32)0x7FFFFF) | ((u32)128 << (u32)23));
        u32 h1 = rnd();
        u32 k1 = (i >> (u32)3) & (u32)7;
        u32 b1 = (u32)0;
        if (k1 == (u32)0)
            b1 = h1;
        else if (k1 == (u32)1)
            b1 = (h1 & (u32)0x807FFFFF) | (((u32)120 + ((h1 >> (u32)3) % (u32)16)) << (u32)23);
        else if (k1 == (u32)2)
            b1 = (h1 & (u32)0x807FFFFF) | (((u32)100 + ((h1 >> (u32)4) % (u32)40)) << (u32)23);
        else if (k1 == (u32)3)
            b1 = (h1 & (u32)0x807FFFFF) | ((u32)127 << (u32)23);
        else if (k1 == (u32)4)
            b1 = (h1 & (u32)0x80000000) | (h1 & (u32)0x7FFFFF);
        else if (k1 == (u32)5)
            b1 = (h1 & (u32)0x807FFFFF) | (((u32)115 + ((h1 >> (u32)5) % (u32)30)) << (u32)23);
        else if (k1 == (u32)6)
            b1 = (h1 & (u32)0x80000000) | ((h1 & (u32)0x7FFFFF) | ((u32)129 << (u32)23));
        else
            b1 = (h1 & (u32)0x807FFFFF) | (((u32)60 + ((h1 >> (u32)6) % (u32)60)) << (u32)23);
        trig0[i] = *(float*)&b0;
        trig1[i] = *(float*)&b1;
        }

    par pexp_k :goal(accuracy)
        {
        for (u32 i in 0..N)
            outv[i] = Math.exp(in0[i]);
        }
    u32 bad = (u32)0; u64 h = (u64)0xcbf29ce484222325;
    for (u32 i = (u32)0; i < (u32)N; i++)
        {
        float r = Math.exp(in0[i]);
        if (*(u32*)&outv[i] != *(u32*)&r) bad = bad + (u32)1;
        h = h ^ (u64)*(u32*)&outv[i]; h = h * (u64)0x100000001B3;
        }
    Stdio.printf("exp bad %u hash %016llx\n", bad, h);

    par pln_k :goal(accuracy)
        {
        for (u32 i in 0..N)
            outv[i] = Math.ln(in0[i]);
        }
    bad = (u32)0; h = (u64)0xcbf29ce484222325;
    for (u32 i = (u32)0; i < (u32)N; i++)
        {
        float r = Math.ln(in0[i]);
        if (*(u32*)&outv[i] != *(u32*)&r) bad = bad + (u32)1;
        h = h ^ (u64)*(u32*)&outv[i]; h = h * (u64)0x100000001B3;
        }
    Stdio.printf("ln bad %u hash %016llx\n", bad, h);

    par ptanh_k :goal(accuracy)
        {
        for (u32 i in 0..N)
            outv[i] = Math.tanh(in0[i]);
        }
    bad = (u32)0; h = (u64)0xcbf29ce484222325;
    for (u32 i = (u32)0; i < (u32)N; i++)
        {
        float r = Math.tanh(in0[i]);
        if (*(u32*)&outv[i] != *(u32*)&r) bad = bad + (u32)1;
        h = h ^ (u64)*(u32*)&outv[i]; h = h * (u64)0x100000001B3;
        }
    Stdio.printf("tanh bad %u hash %016llx\n", bad, h);

    par ppow_k :goal(accuracy)
        {
        for (u32 i in 0..N)
            pout[i] = Math.pow(pbase[i], pexp[i]);
        }
    bad = (u32)0; h = (u64)0xcbf29ce484222325;
    for (u32 i = (u32)0; i < (u32)N; i++)
        {
        float r = Math.pow(pbase[i], pexp[i]);
        if (*(u32*)&pout[i] != *(u32*)&r) bad = bad + (u32)1;
        h = h ^ (u64)*(u32*)&pout[i]; h = h * (u64)0x100000001B3;
        }
    Stdio.printf("pow bad %u hash %016llx\n", bad, h);

    par psin_k :goal(accuracy)
        {
        for (u32 i in 0..N)
            outv[i] = Math.sin(trig0[i]);
        }
    bad = (u32)0; h = (u64)0xcbf29ce484222325;
    for (u32 i = (u32)0; i < (u32)N; i++)
        {
        float r = Math.sin(trig0[i]);
        if (*(u32*)&outv[i] != *(u32*)&r) bad = bad + (u32)1;
        h = h ^ (u64)*(u32*)&outv[i]; h = h * (u64)0x100000001B3;
        }
    Stdio.printf("sin bad %u hash %016llx\n", bad, h);

    par pcos_k :goal(accuracy)
        {
        for (u32 i in 0..N)
            outv[i] = Math.cos(trig0[i]);
        }
    bad = (u32)0; h = (u64)0xcbf29ce484222325;
    for (u32 i = (u32)0; i < (u32)N; i++)
        {
        float r = Math.cos(trig0[i]);
        if (*(u32*)&outv[i] != *(u32*)&r) bad = bad + (u32)1;
        h = h ^ (u64)*(u32*)&outv[i]; h = h * (u64)0x100000001B3;
        }
    Stdio.printf("cos bad %u hash %016llx\n", bad, h);

    par patan_k :goal(accuracy)
        {
        for (u32 i in 0..N)
            outv[i] = Math.atan(trig0[i]);
        }
    bad = (u32)0; h = (u64)0xcbf29ce484222325;
    for (u32 i = (u32)0; i < (u32)N; i++)
        {
        float r = Math.atan(trig0[i]);
        if (*(u32*)&outv[i] != *(u32*)&r) bad = bad + (u32)1;
        h = h ^ (u64)*(u32*)&outv[i]; h = h * (u64)0x100000001B3;
        }
    Stdio.printf("atan bad %u hash %016llx\n", bad, h);

    par patan2_k :goal(accuracy)
        {
        for (u32 i in 0..N)
            outv[i] = Math.atan2(trig0[i], trig1[i]);
        }
    bad = (u32)0; h = (u64)0xcbf29ce484222325;
    for (u32 i = (u32)0; i < (u32)N; i++)
        {
        float r = Math.atan2(trig0[i], trig1[i]);
        if (*(u32*)&outv[i] != *(u32*)&r) bad = bad + (u32)1;
        h = h ^ (u64)*(u32*)&outv[i]; h = h * (u64)0x100000001B3;
        }
    Stdio.printf("atan2 bad %u hash %016llx\n", bad, h);
    return (i32)0;
    }
