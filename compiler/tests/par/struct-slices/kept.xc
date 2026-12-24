// Sliced copies kept on the GPU between runs (#146): a particle array whose
// blocks use some fields each. Integer arithmetic, so every device, form and
// residency must print the CPU's sums.
#import "Stdio.xc"
#import "Par.xc"
#define N 200000
struct P { i32 x; i32 y; i32 vx; i32 vy; i32 m; i32 t; i64 id; }
i64 sum(P* ps)
    {
    i64 s = 0;
    for (u32 i = 0; i < N; i++)
        s = s + (i64)ps[i].x * 3 + (i64)ps[i].y * 5 + (i64)ps[i].vx + (i64)ps[i].t;
    return s;
    }
i32 main(void)
    {
    P* ps = new P[N];
    for (u32 i = 0; i < N; i++)
        {
        ps[i].x = (i32)(i % 1000); ps[i].y = (i32)(i % 777); ps[i].vx = (i32)(i % 5) - 2; ps[i].vy = (i32)(i % 3) - 1;
        ps[i].m = (i32)(i % 9) + 1; ps[i].t = 0; ps[i].id = (i64)i;
        }
    // Runs with nothing on the host between them: x stays on the GPU.
    for (u32 r = 0; r < 6; r++)
        {
        par drift
        {
            for (u32 i in 0..N)
                ps[i].x = ps[i].x + ps[i].vx;
        }
        }
    // A host read of the field kept: it must come back first.
    Stdio.printf("x[4] %d\n", ps[4].x);
    // A host write to a field read: the next run must gather it.
    ps[11].vx = ps[11].vx + 100;
    for (u32 r = 0; r < 3; r++)
        {
        par drift2
        {
            for (u32 i in 0..N)
                ps[i].x = ps[i].x + ps[i].vx;
        }
        }
    // A chain of two sliced blocks: y written by the first, read by the
    // second, with x kept from above.
    for (u32 r = 0; r < 3; r++)
        {
        par fall
        {
            for (u32 i in 0..N)
                ps[i].y = ps[i].y + ps[i].vy;
        }
        par tick
        {
            for (u32 i in 0..N)
                if ((ps[i].y & 1) == 0)
                    ps[i].t = ps[i].t + ps[i].m;
        }
        }
    // A block that uses most of each element (no sliced form): it binds the
    // array whole, so every field kept comes back first.
    par whole
    {
        for (u32 i in 0..N)
            ps[i].vx = ps[i].x + ps[i].y + ps[i].vx + ps[i].vy + ps[i].m + ps[i].t + (i32)ps[i].id;
    }
    Stdio.printf("sum %lld\n", sum(ps));
    return 0;
    }
