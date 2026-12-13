// Running totals as blocks (#273), for scan-webgpu.sh: a + and a min scan
// over a range starting at 0 with a length known only at run time, each
// checked against the sequential loop.
#import "Stdio.xc"
#import "Par.xc"
i32 main(void)
    {
    u32 n = (u32)1000003;
    u32* x = new u32[n];
    u32* out = new u32[n];
    u32* lo = new u32[n];
    for (u32 i = 0; i < n; i++) : serial { x[i] = (i * (u32)2654435761) >> (u32)11; out[i] = (u32)0; lo[i] = (u32)0; }
    u32 acc = (u32)3;
    par total :scan(+ acc) { for (u32 i in 0..n) { acc += x[i]; out[i] = acc; } }
    u32 m = (u32)4294967295;
    par least :scan(min m) { for (u32 i in 0..n) { if (x[i] < m) m = x[i]; lo[i] = m; } }
    u32 r = (u32)3;
    u32 rm = (u32)4294967295;
    u32 bad = (u32)0;
    for (u32 i = 0; i < n; i++) : serial
        {
        r = r + x[i];
        if (x[i] < rm) rm = x[i];
        if (out[i] != r || lo[i] != rm) bad++;
        }
    Stdio.printf("bad=%u acc=%u m=%u\n", bad, acc, m);
    return 0;
    }
