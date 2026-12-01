//xtc-flags: target=arm64
//xtc-na: xt6502, m68k — on the ST the double sum differs in its last bits (the 68881 rounds a double division and square root twice, through extended precision)
// lanes_plain.xc: a loop around a counted inner loop, in plain code, runs as
// SIMD lanes across its items on one thread (the escape-time vectoriser),
// with a constant bound read as ZExt(Const) as well as a variable one. Each
// lane keeps its own accumulator in source order, so every result must be
// the scalar loop's bit for bit: f32 sums with square roots and divisions,
// a conditional integer count across items, constant trips 64..80 (every
// remainder for 4, 8 and 16 lanes), f64 and integer accumulators, an inner
// trip that depends on i, and a loop the pass must refuse (its store is read
// by a later item). The expected output is the scalar build's (-O0). The
// accuracy goal keeps every loop unfused, so the result is the same on every
// target (a lifted loop defaults to speed, which may fuse).
#goal accuracy
#import "Stdio.xc"
#import "Math.xc"
#define M 96
float px[M];
float py[M];
float pm[M];
float fx[M];
double dx[M];
double dfx[M];
u32 iv[M];
u32 ifx[M];
u32 hashf(u32 n)
    {
    u32 h = (u32)2166136261;
    u32* b = (u32*)&fx[0];
    for (u32 i = (u32)0; i < n; i++)
        h = (h ^ b[i]) * (u32)16777619;
    return h;
    }
u32 f64(void)
    {
    u32 right = (u32)0;
    for (u32 i in 0..64)
        {
        float ax = 0.0f;
        for (u32 j in 0..M)
            {
            float ddx = px[j] - px[i];
            float ddy = py[j] - py[i];
            float d2 = ddx * ddx + ddy * ddy + 0.01f;
            ax = ax + pm[j] * ddx / (d2 * Math.sqrt(d2));
            }
        fx[i] = ax;
        if (ax > 0.0f)
            right = right + (u32)1;
        }
    return right;
    }
u32 f65(void)
    {
    u32 right = (u32)0;
    for (u32 i in 0..65)
        {
        float ax = 0.0f;
        for (u32 j in 0..M)
            {
            float ddx = px[j] - px[i];
            float ddy = py[j] - py[i];
            float d2 = ddx * ddx + ddy * ddy + 0.01f;
            ax = ax + pm[j] * ddx / (d2 * Math.sqrt(d2));
            }
        fx[i] = ax;
        if (ax > 0.0f)
            right = right + (u32)1;
        }
    return right;
    }
u32 f66(void)
    {
    u32 right = (u32)0;
    for (u32 i in 0..66)
        {
        float ax = 0.0f;
        for (u32 j in 0..M)
            {
            float ddx = px[j] - px[i];
            float ddy = py[j] - py[i];
            float d2 = ddx * ddx + ddy * ddy + 0.01f;
            ax = ax + pm[j] * ddx / (d2 * Math.sqrt(d2));
            }
        fx[i] = ax;
        if (ax > 0.0f)
            right = right + (u32)1;
        }
    return right;
    }
u32 f67(void)
    {
    u32 right = (u32)0;
    for (u32 i in 0..67)
        {
        float ax = 0.0f;
        for (u32 j in 0..M)
            {
            float ddx = px[j] - px[i];
            float ddy = py[j] - py[i];
            float d2 = ddx * ddx + ddy * ddy + 0.01f;
            ax = ax + pm[j] * ddx / (d2 * Math.sqrt(d2));
            }
        fx[i] = ax;
        if (ax > 0.0f)
            right = right + (u32)1;
        }
    return right;
    }
u32 f68(void)
    {
    u32 right = (u32)0;
    for (u32 i in 0..68)
        {
        float ax = 0.0f;
        for (u32 j in 0..M)
            {
            float ddx = px[j] - px[i];
            float ddy = py[j] - py[i];
            float d2 = ddx * ddx + ddy * ddy + 0.01f;
            ax = ax + pm[j] * ddx / (d2 * Math.sqrt(d2));
            }
        fx[i] = ax;
        if (ax > 0.0f)
            right = right + (u32)1;
        }
    return right;
    }
u32 f69(void)
    {
    u32 right = (u32)0;
    for (u32 i in 0..69)
        {
        float ax = 0.0f;
        for (u32 j in 0..M)
            {
            float ddx = px[j] - px[i];
            float ddy = py[j] - py[i];
            float d2 = ddx * ddx + ddy * ddy + 0.01f;
            ax = ax + pm[j] * ddx / (d2 * Math.sqrt(d2));
            }
        fx[i] = ax;
        if (ax > 0.0f)
            right = right + (u32)1;
        }
    return right;
    }
u32 f70(void)
    {
    u32 right = (u32)0;
    for (u32 i in 0..70)
        {
        float ax = 0.0f;
        for (u32 j in 0..M)
            {
            float ddx = px[j] - px[i];
            float ddy = py[j] - py[i];
            float d2 = ddx * ddx + ddy * ddy + 0.01f;
            ax = ax + pm[j] * ddx / (d2 * Math.sqrt(d2));
            }
        fx[i] = ax;
        if (ax > 0.0f)
            right = right + (u32)1;
        }
    return right;
    }
u32 f71(void)
    {
    u32 right = (u32)0;
    for (u32 i in 0..71)
        {
        float ax = 0.0f;
        for (u32 j in 0..M)
            {
            float ddx = px[j] - px[i];
            float ddy = py[j] - py[i];
            float d2 = ddx * ddx + ddy * ddy + 0.01f;
            ax = ax + pm[j] * ddx / (d2 * Math.sqrt(d2));
            }
        fx[i] = ax;
        if (ax > 0.0f)
            right = right + (u32)1;
        }
    return right;
    }
u32 f72(void)
    {
    u32 right = (u32)0;
    for (u32 i in 0..72)
        {
        float ax = 0.0f;
        for (u32 j in 0..M)
            {
            float ddx = px[j] - px[i];
            float ddy = py[j] - py[i];
            float d2 = ddx * ddx + ddy * ddy + 0.01f;
            ax = ax + pm[j] * ddx / (d2 * Math.sqrt(d2));
            }
        fx[i] = ax;
        if (ax > 0.0f)
            right = right + (u32)1;
        }
    return right;
    }
u32 f73(void)
    {
    u32 right = (u32)0;
    for (u32 i in 0..73)
        {
        float ax = 0.0f;
        for (u32 j in 0..M)
            {
            float ddx = px[j] - px[i];
            float ddy = py[j] - py[i];
            float d2 = ddx * ddx + ddy * ddy + 0.01f;
            ax = ax + pm[j] * ddx / (d2 * Math.sqrt(d2));
            }
        fx[i] = ax;
        if (ax > 0.0f)
            right = right + (u32)1;
        }
    return right;
    }
u32 f74(void)
    {
    u32 right = (u32)0;
    for (u32 i in 0..74)
        {
        float ax = 0.0f;
        for (u32 j in 0..M)
            {
            float ddx = px[j] - px[i];
            float ddy = py[j] - py[i];
            float d2 = ddx * ddx + ddy * ddy + 0.01f;
            ax = ax + pm[j] * ddx / (d2 * Math.sqrt(d2));
            }
        fx[i] = ax;
        if (ax > 0.0f)
            right = right + (u32)1;
        }
    return right;
    }
u32 f75(void)
    {
    u32 right = (u32)0;
    for (u32 i in 0..75)
        {
        float ax = 0.0f;
        for (u32 j in 0..M)
            {
            float ddx = px[j] - px[i];
            float ddy = py[j] - py[i];
            float d2 = ddx * ddx + ddy * ddy + 0.01f;
            ax = ax + pm[j] * ddx / (d2 * Math.sqrt(d2));
            }
        fx[i] = ax;
        if (ax > 0.0f)
            right = right + (u32)1;
        }
    return right;
    }
u32 f76(void)
    {
    u32 right = (u32)0;
    for (u32 i in 0..76)
        {
        float ax = 0.0f;
        for (u32 j in 0..M)
            {
            float ddx = px[j] - px[i];
            float ddy = py[j] - py[i];
            float d2 = ddx * ddx + ddy * ddy + 0.01f;
            ax = ax + pm[j] * ddx / (d2 * Math.sqrt(d2));
            }
        fx[i] = ax;
        if (ax > 0.0f)
            right = right + (u32)1;
        }
    return right;
    }
u32 f77(void)
    {
    u32 right = (u32)0;
    for (u32 i in 0..77)
        {
        float ax = 0.0f;
        for (u32 j in 0..M)
            {
            float ddx = px[j] - px[i];
            float ddy = py[j] - py[i];
            float d2 = ddx * ddx + ddy * ddy + 0.01f;
            ax = ax + pm[j] * ddx / (d2 * Math.sqrt(d2));
            }
        fx[i] = ax;
        if (ax > 0.0f)
            right = right + (u32)1;
        }
    return right;
    }
u32 f78(void)
    {
    u32 right = (u32)0;
    for (u32 i in 0..78)
        {
        float ax = 0.0f;
        for (u32 j in 0..M)
            {
            float ddx = px[j] - px[i];
            float ddy = py[j] - py[i];
            float d2 = ddx * ddx + ddy * ddy + 0.01f;
            ax = ax + pm[j] * ddx / (d2 * Math.sqrt(d2));
            }
        fx[i] = ax;
        if (ax > 0.0f)
            right = right + (u32)1;
        }
    return right;
    }
u32 f79(void)
    {
    u32 right = (u32)0;
    for (u32 i in 0..79)
        {
        float ax = 0.0f;
        for (u32 j in 0..M)
            {
            float ddx = px[j] - px[i];
            float ddy = py[j] - py[i];
            float d2 = ddx * ddx + ddy * ddy + 0.01f;
            ax = ax + pm[j] * ddx / (d2 * Math.sqrt(d2));
            }
        fx[i] = ax;
        if (ax > 0.0f)
            right = right + (u32)1;
        }
    return right;
    }
u32 f80(void)
    {
    u32 right = (u32)0;
    for (u32 i in 0..80)
        {
        float ax = 0.0f;
        for (u32 j in 0..M)
            {
            float ddx = px[j] - px[i];
            float ddy = py[j] - py[i];
            float d2 = ddx * ddx + ddy * ddy + 0.01f;
            ax = ax + pm[j] * ddx / (d2 * Math.sqrt(d2));
            }
        fx[i] = ax;
        if (ax > 0.0f)
            right = right + (u32)1;
        }
    return right;
    }
// A variable bound, every count from 0 to 17.
u32 fvar(u32 n)
    {
    u32 right = (u32)0;
    for (u32 i in 0..n)
        {
        float ax = 0.0f;
        for (u32 j in 0..M)
            ax = ax + pm[j] * (px[j] - px[i]) / (1.0f + py[j] * py[i]);
        fx[i] = ax;
        if (ax > 0.0f)
            right = right + (u32)1;
        }
    return right;
    }
// f64: not a 32-bit lane, so scalar; the same result either way.
u32 fdouble(void)
    {
    u32 right = (u32)0;
    for (u32 i in 0..77)
        {
        double ax = 0.0;
        for (u32 j in 0..M)
            ax = ax + (dx[j] - dx[i]) / (1.0 + dx[j] * dx[j]);
        dfx[i] = ax;
        if (ax > 0.0)
            right = right + (u32)1;
        }
    return right;
    }
// An integer accumulator.
u32 fint(void)
    {
    u32 c = (u32)0;
    for (u32 i in 0..75)
        {
        u32 s = (u32)0;
        for (u32 j in 0..M)
            s = s + ((iv[j] >> (u32)7) ^ iv[i]) * (u32)2654435761;
        ifx[i] = s;
        if (((s >> (u32)3) & (u32)1) == (u32)1)
            c = c + (u32)1;
        }
    return c;
    }
// The inner trip depends on i.
u32 ftri(void)
    {
    u32 right = (u32)0;
    for (u32 i in 0..71)
        {
        float ax = 0.0f;
        for (u32 j in 0..i)
            ax = ax + pm[j] * (px[j] - px[i]);
        fx[i] = ax;
        if (ax > 0.0f)
            right = right + (u32)1;
        }
    return right;
    }
// A loop that says it is serial: never a par block, still lanes.
u32 fser(void)
    {
    u32 right = (u32)0;
    for (u32 i in 0..69) : serial
        {
        float ax = 0.0f;
        for (u32 j in 0..M)
            ax = ax + pm[j] * (px[j] - px[i]) / (2.0f + py[j] * py[j]);
        fx[i] = ax;
        if (ax > 0.0f)
            right = right + (u32)1;
        }
    return right;
    }
// Item i stores fx[i], and item i + 1 reads it: not independent.
u32 fdep(void)
    {
    u32 right = (u32)0;
    for (u32 i in 1..70)
        {
        float ax = fx[i - (u32)1];
        for (u32 j in 0..M)
            ax = ax + pm[j] * (px[j] - px[i]);
        fx[i] = ax * 0.5f;
        if (ax > 0.0f)
            right = right + (u32)1;
        }
    return right;
    }
i32 main(void)
    {
    u32 seed = (u32)12345;
    for (u32 i in 0..M)
        {
        seed = seed * (u32)1664525 + (u32)1013904223;
        px[i] = (float)(seed >> (u32)8) / 16777216.0f - 0.5f;
        seed = seed * (u32)1664525 + (u32)1013904223;
        py[i] = (float)(seed >> (u32)8) / 16777216.0f - 0.5f;
        pm[i] = 1.0f + (float)(i % (u32)5);
        dx[i] = (double)px[i] * 3.0 + (double)py[i];
        iv[i] = seed;
        }
    for (u32 i in 0..M)
        fx[i] = 0.0f;
    u32 r64 = f64();
    Stdio.printf("trip 64: right %u fx %u\n", r64, hashf((u32)M));
    for (u32 i in 0..M)
        fx[i] = 0.0f;
    u32 r65 = f65();
    Stdio.printf("trip 65: right %u fx %u\n", r65, hashf((u32)M));
    for (u32 i in 0..M)
        fx[i] = 0.0f;
    u32 r66 = f66();
    Stdio.printf("trip 66: right %u fx %u\n", r66, hashf((u32)M));
    for (u32 i in 0..M)
        fx[i] = 0.0f;
    u32 r67 = f67();
    Stdio.printf("trip 67: right %u fx %u\n", r67, hashf((u32)M));
    for (u32 i in 0..M)
        fx[i] = 0.0f;
    u32 r68 = f68();
    Stdio.printf("trip 68: right %u fx %u\n", r68, hashf((u32)M));
    for (u32 i in 0..M)
        fx[i] = 0.0f;
    u32 r69 = f69();
    Stdio.printf("trip 69: right %u fx %u\n", r69, hashf((u32)M));
    for (u32 i in 0..M)
        fx[i] = 0.0f;
    u32 r70 = f70();
    Stdio.printf("trip 70: right %u fx %u\n", r70, hashf((u32)M));
    for (u32 i in 0..M)
        fx[i] = 0.0f;
    u32 r71 = f71();
    Stdio.printf("trip 71: right %u fx %u\n", r71, hashf((u32)M));
    for (u32 i in 0..M)
        fx[i] = 0.0f;
    u32 r72 = f72();
    Stdio.printf("trip 72: right %u fx %u\n", r72, hashf((u32)M));
    for (u32 i in 0..M)
        fx[i] = 0.0f;
    u32 r73 = f73();
    Stdio.printf("trip 73: right %u fx %u\n", r73, hashf((u32)M));
    for (u32 i in 0..M)
        fx[i] = 0.0f;
    u32 r74 = f74();
    Stdio.printf("trip 74: right %u fx %u\n", r74, hashf((u32)M));
    for (u32 i in 0..M)
        fx[i] = 0.0f;
    u32 r75 = f75();
    Stdio.printf("trip 75: right %u fx %u\n", r75, hashf((u32)M));
    for (u32 i in 0..M)
        fx[i] = 0.0f;
    u32 r76 = f76();
    Stdio.printf("trip 76: right %u fx %u\n", r76, hashf((u32)M));
    for (u32 i in 0..M)
        fx[i] = 0.0f;
    u32 r77 = f77();
    Stdio.printf("trip 77: right %u fx %u\n", r77, hashf((u32)M));
    for (u32 i in 0..M)
        fx[i] = 0.0f;
    u32 r78 = f78();
    Stdio.printf("trip 78: right %u fx %u\n", r78, hashf((u32)M));
    for (u32 i in 0..M)
        fx[i] = 0.0f;
    u32 r79 = f79();
    Stdio.printf("trip 79: right %u fx %u\n", r79, hashf((u32)M));
    for (u32 i in 0..M)
        fx[i] = 0.0f;
    u32 r80 = f80();
    Stdio.printf("trip 80: right %u fx %u\n", r80, hashf((u32)M));
    for (u32 n in 0..18)
        {
        for (u32 i in 0..M)
            fx[i] = 0.0f;
        u32 r = fvar(n);
        Stdio.printf("var %u: right %u fx %u\n", n, r, hashf((u32)M));
        }
    u32 rd = fdouble();
    u32 dh = (u32)2166136261;
    u32* db = (u32*)&dfx[0];
    for (u32 i in 0..(u32)(2 * M))
        dh = (dh ^ db[i]) * (u32)16777619;
    Stdio.printf("double: right %u dfx %u\n", rd, dh);
    u32 ri = fint();
    u32 ih = (u32)0;
    for (u32 i in 0..M)
        ih = ih * (u32)31 + ifx[i];
    Stdio.printf("int: odd %u ifx %u\n", ri, ih);
    for (u32 i in 0..M)
        fx[i] = 0.0f;
    u32 rt = ftri();
    Stdio.printf("triangle: right %u fx %u\n", rt, hashf((u32)M));
    for (u32 i in 0..M)
        fx[i] = 0.0f;
    u32 rs = fser();
    Stdio.printf("serial: right %u fx %u\n", rs, hashf((u32)M));
    for (u32 i in 0..M)
        fx[i] = 1.0f;
    u32 rp = fdep();
    Stdio.printf("dependent: right %u fx %u\n", rp, hashf((u32)M));
    return 0;
    }
