// opt_const_hoist_dominance.xc — const-hoist moves a loop's multiply
// immediate into the preheader only for the blocks the preheader dominates.
// The loop-body walk runs on through the Return after the loop, so the tail's
// `i * 37`, which the `c != 0` branch reaches around the preheader, read a
// value nothing had written.
#import "Stdio.xc"

i32 vc;
i32 calls;

i32 h(i32 r)
    {
    calls = calls + 1;
    if (calls > 100)
        Stdio.printf("runaway\n");
    return r & 1;
    }

i64 f(i32 c, i64 i)
    {
    i32 r = 0;
    if (c != 0)
        r = 7;
    else
        {
        while (true)
            {
            if (vc > 0)
                r = r + h(r);
            vc = vc - 1;
            if (vc <= 0)
                break;
            }
        }
    return (i64)r + i * 37;
    }

void main(void)
    {
    vc = 3;
    Stdio.printf("%ld\n", f(1, 2));
    Stdio.printf("%ld\n", f(0, 2));
    }
