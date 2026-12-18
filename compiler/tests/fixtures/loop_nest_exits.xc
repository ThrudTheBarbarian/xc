// loop_nest_exits.xc — #1713, #1719. A loop nest whose innermost loop leaves
// through `break` as well as through its test. At -O2 an inner loop that
// leaves from its body was hoisted ahead of the outer loop as if it had one
// exit (hoisted: 24000020, not 20), and a one-block loop body that the
// break also enters was unrolled and spliced out from under that branch
// (unrolled: 2070, not 27).
#import "Stdio.xc"
i32 calls;
i32 touch(i32 v) { calls = calls + v; return calls; }
i32 hoisted(u32 a, u32 b)
    {
    i32 x = 0;
    i32 l[5]; l[0] = 1; l[1] = 1; l[2] = 1; l[3] = 1; l[4] = 1;
    for (b = (u32)0; b <= (u32)6; b = b + (u32)1)
        for (a = (u32)0; a <= (u32)6; a = a + (u32)1)
            for (x = 6; x >= 0; x = x - 1)
                {
                if (l[4] != 0)
                    break;
                }
    return x + (i32)a + (i32)b;
    }
i32 unrolled(u32 a, u32 b)
    {
    i32 x = 0;
    i32 l[5]; l[0] = 1; l[1] = 1; l[2] = 1; l[3] = 1; l[4] = 1;
    for (b = (u32)0; b <= (u32)6; b = b + (u32)1)
        {
        touch(1);
        for (a = (u32)0; a <= (u32)6; a = a + (u32)1)
            for (x = 6; x >= 0; x = x - 1)
                {
                if (l[4] != 0)
                    break;
                }
        }
    return x + (i32)a + (i32)b + calls;
    }
i32 main(void)
    {
    Stdio.printf("hoisted %d\n", hoisted((u32)0, (u32)0));
    Stdio.printf("unrolled %d\n", unrolled((u32)0, (u32)0));
    return 0;
    }
