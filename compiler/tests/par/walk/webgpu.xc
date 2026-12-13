// A par block whose work items each walk a run of elements, behind a test
// of the index against the array's length (#1445), for walk-webgpu.sh. The
// arrays' lengths are known only at run time.
#import "Stdio.xc"
#import "Par.xc"
i32 main(void)
    {
    u32 n = (u32)1000003;
    u32* x = new u32[n];
    u32* out = new u32[n];
    for (u32 i = 0; i < n; i++) : serial { x[i] = i * (u32)7; out[i] = (u32)1; }
    par walk { for (u32 c in 0..(n + (u32)255) / (u32)256) { for (u32 j in 0..(u32)256) { u32 i = c * (u32)256 + j; if (i < n) out[i] = out[i] + x[i] * (u32)3; } } }
    u32 bad = (u32)0;
    for (u32 i = 0; i < n; i++) : serial if (out[i] != (u32)1 + i * (u32)21) bad++;
    Stdio.printf("bad=%u\n", bad);
    return 0;
    }
