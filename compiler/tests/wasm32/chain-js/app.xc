// app.xc — a page's script reads the arrays of a chain (#862): every round,
// a time-step loop of two blocks writes b (each element the round number,
// then one more step) and c. The program prints the address of b once, then
// a line a round; the page's script reads b straight from memory when each
// line comes, and on a timer while the GPU works. Under WebGPU a chain keeps
// its arrays' buffers on the device, but every result still comes back at
// once, so what the script reads must always be a finished round's.
// A second chain binds one array at two lengths (one block reads d over N,
// the other writes it over N - 1): a buffer held for one length must not
// keep bytes the other wrote. Its sums are checked against a serial copy.
#use Stdio
#import "Par.xc"

#define N 262144

i32 main(void)
{
    u32* a = new u32[N];
    u32* b = new u32[N];
    u32* c = new u32[N];
    for (u32 i = 0; i < N; i++) : serial
        a[i] = i % 7;
    Stdio.printf("b at %u\n", (u32)(pointer)b);
    for (u32 r = 1; r <= 12; r++)
    {
        for (u32 t = 0; t < 4; t++)
        {
            par setB
            {
                for (u32 i in 0..N)
                    b[i] = r * 1000 + t;
            }
            par addC
            {
                for (u32 i in 0..N - 1)
                    c[i] = b[i + 1] + a[i];
            }
        }
        Stdio.printf("round %u: c[5] %u\n", r, c[5]);
    }
    u32* d = new u32[N];
    u32* e = new u32[N];
    u32* sd = new u32[N];
    u32* se = new u32[N];
    for (u32 i = 0; i < N; i++) : serial
    {
        d[i] = i % 5;
        sd[i] = i % 5;
    }
    for (u32 t = 0; t < 8; t++)
    {
        par step
        {
            for (u32 i in 0..N)
                e[i] = d[i] * 3 + t;
        }
        par back
        {
            for (u32 i in 0..N - 1)
                d[i] = e[i + 1] % 1009;
        }
    }
    for (u32 t = 0; t < 8; t++) : serial
    {
        for (u32 i = 0; i < N; i++) : serial
            se[i] = sd[i] * 3 + t;
        for (u32 i = 0; i < N - 1; i++) : serial
            sd[i] = se[i + 1] % 1009;
    }
    u64 sum = 0;
    u64 want = 0;
    for (u32 i = 0; i < N; i++) : serial
    {
        sum += d[i] + e[i];
        want += sd[i] + se[i];
    }
    Stdio.printf("lengths: %s\n", sum == want ? "same" : "differ");
    return 0;
}
