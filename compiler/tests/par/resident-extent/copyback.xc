// A generated chain of par blocks over six arrays, some writing or reading
// half of an array and some all of it (a random test of #1322 found it).
// Run on CUDA with array residency, it once aborted with "an array kept on
// the GPU could not be copied back": an array kept again had two registry
// entries, and a fetch cleared one. The GPU's output must be the CPU's.
#import "Stdio.xc"
#import "Par.xc"

#define SIZE 524288

u32 step(u32 x, u32 k)
{
    x = x ^ (x >> (u32)13);
    x = x * (u32)0x9e3779b1 + k;
    return x ^ (x << (u32)7);
}

u32 hsh(u32* a)
{
    u32 h = (u32)2166136261;
    for (u32 i = 0; i < SIZE; i++) : serial
        h = (h ^ a[i]) * (u32)16777619;
    return h;
}

void seg0(u32* A0, u32* A1, u32* A2, u32* A3, u32* A4, u32 flag)
{
    par b1
    {
        for (u32 i in 0..SIZE / 2)
            A1[i] = ((A0[i] - A2[i]) ^ A3[i]) * (u32)0x9e3779b1 + i;
    }
    if (flag == (u32)1)
        return;
    par b2
    {
        for (u32 i in 0..SIZE)
            A1[i] = ((A0[i] + A1[i]) >> (u32)4) + (u32)530862;
    }
}

void seg1(u32* A0, u32* A1, u32* A2, u32* A3, u32* A4, u32 flag)
{
    par b3
    {
        for (u32 i in 0..SIZE)
            A0[i] = (A1[i] + A3[i]) * (u32)0x9e3779b1 + i;
    }
    par b4
    {
        for (u32 i in 0..SIZE)
            A3[i] = (A1[i] + A0[i]);
    }
    if (flag == (u32)1)
        return;
    par b5
    {
        for (u32 i in 0..SIZE)
            A2[i] = (A0[i] - A2[i]);
    }
    Stdio.printf("seg1 A3[97955] %u\n", A3[97955]);
}

i32 main(void)
{
    u32* A0 = new u32[SIZE];
    u32* A1 = new u32[SIZE];
    u32* A2 = new u32[SIZE];
    u32* A3 = new u32[SIZE];
    u32* A4 = new u32[SIZE];
    for (u32 i = 0; i < SIZE; i++) : serial
    {
        A0[i] = i * (u32)2654435761 + (u32)19474;
        A1[i] = i * (u32)2654435763 + (u32)50605;
        A2[i] = i * (u32)2654435765 + (u32)62683;
        A3[i] = i * (u32)2654435767 + (u32)18075;
        A4[i] = i * (u32)2654435769 + (u32)13924;
    }
    par b6
    {
        for (u32 i in 0..SIZE / 2)
            A1[i] = step((A0[i] + A4[i]), (u32)635837);
    }
    seg0(A0, A1, A2, A3, A4, (u32)1);
    par b7
    {
        for (u32 i in 0..SIZE)
            A4[i] = ((A0[i] - A1[i ^ (u32)1]) ^ A4[i]);
    }
    par b8
    {
        for (u32 i in 0..SIZE)
            A3[i] = (((A2[i ^ (u32)1] * A0[i]) * A1[i]) + A3[i]);
    }
    par b9
    {
        for (u32 i in 0..SIZE)
            A0[i] = ((A4[i] - A3[i]) / ((A3[i] & (u32)7) | (u32)1));
    }
    A4[387302] = A4[387302] + (u32)143;
    par b10
    {
        for (u32 i in 0..SIZE)
            A2[i] = (A0[i] >> (u32)3) + (u32)848913;
    }
    Stdio.printf("s2 hash A1 %08x\n", hsh(A1));
    Stdio.printf("s2 hash A0 %08x\n", hsh(A0));
    par b11
    {
        for (u32 i in 0..SIZE / 2)
            A2[i] = step(((A0[i] * A1[i]) + A2[i]), (u32)589229);
    }
    par b12
    {
        for (u32 i in 0..SIZE)
            A3[i] = (A4[i] >> (u32)8) + (u32)401606;
    }
    par b13
    {
        for (u32 i in 0..SIZE)
            A4[i] = (A1[i] / ((A1[i] & (u32)7) | (u32)1));
    }
    par b14
    {
        for (u32 i in 0..SIZE)
            A0[i] = step(A1[i ^ (u32)1], (u32)620258);
    }
    u64 t15 = 0;
    par b15 :reduce(+ t15)
    {
        for (u32 i in 0..SIZE)
            t15 += (u64)A3[i];
    }
    Stdio.printf("s4 sum A3 %llu\n", t15);
    for (u32 i = 0; i < SIZE; i++) : serial
        A2[i] = A2[i] ^ (A0[i] >> (u32)3);
    par b16
    {
        for (u32 i in 0..SIZE)
            A4[i] = ((A3[i] + A2[i]) / ((A2[i] & (u32)7) | (u32)1));
    }
    seg1(A0, A1, A2, A3, A4, (u32)1);
    par b17
    {
        for (u32 i in 0..SIZE)
            A3[i] = ((A0[i] ^ A4[i]) + A1[i ^ (u32)1]);
    }
    A0[426431] = A0[426431] + (u32)603;
    Stdio.printf("s6 hash A0 %08x\n", hsh(A0));
    seg0(A0, A1, A2, A3, A4, (u32)0);
    par b18
    {
        for (u32 i in 0..SIZE)
            A0[i] = step((A4[i] * A3[i]), (u32)497681);
    }
    Stdio.printf("end hash A0 %08x\n", hsh(A0));
    Stdio.printf("end hash A1 %08x\n", hsh(A1));
    Stdio.printf("end hash A2 %08x\n", hsh(A2));
    Stdio.printf("end hash A3 %08x\n", hsh(A3));
    Stdio.printf("end hash A4 %08x\n", hsh(A4));
    return 0;
}
