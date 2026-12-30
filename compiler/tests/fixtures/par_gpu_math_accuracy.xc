//xtc-na: xt6502 — no par runtime on this target (no ParDevice)
// par_gpu_math_accuracy.xc — Math.exp, Math.ln, Math.pow and Math.tanh in
// `par` blocks whose goal is accuracy (#2107). Every result must be the CPU's,
// bit for bit, on every GPU: Metal, CUDA, Vulkan and WebGPU print the same
// deterministic routines as helpers, and the CPU runs the same ones. The
// inputs cover zeros, subnormals, infinities and NaNs (a NaN comes out as the
// canonical quiet NaN), signs and magnitudes that overflow or underflow, and
// pow's integer and fractional exponents; the rest are spread over the
// ranges each function meets.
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
    return (i32)0;
    }
