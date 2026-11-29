// A :goal(accuracy) block computing sqrt(b)*a - c gives the CPU's bits on every
// GPU (#810): nothing is fused, on WebGPU too.
#import "Stdio.xc"
#import "Math.xc"
#import "Par.xc"
f32 a[77357];
f32 b[77357];
f32 c[257];
f32 o[77357];
i32 main(void)
{
    for (u32 i = 0; i < 77357; i++)
    {
        u32 r = i / 257;
        u32 j = i % 257;
        a[i] = (f32)((r * 7 + j * 3) % 101) * 0.125 - 3.0;
        b[i] = (f32)((r + j * 5) % 37) * 0.5 + 0.25;
    }
    for (u32 j = 0; j < 257; j++)
        c[j] = (f32)(j % 13) - 6.0;
    par p :goal(accuracy)
    {
        for (u32 i in 0..77357)
            o[i] = Math.sqrt(b[i]) * a[i] - c[i % 257];
    }
    u32 bad = 0;
    for (u32 i = 0; i < 77357; i++)
    {
        f32 w = Math.sqrt(b[i]) * a[i] - c[i % 257];
        if (*(u32*)&w != *(u32*)&o[i])
            bad++;
    }
    Stdio.printf("bad %u\n", bad);
    return 0;
}
