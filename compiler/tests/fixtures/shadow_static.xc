// shadow_static.xc — #1604. A `static` local array and an ordinary local array
// of the same name in nested blocks are two variables: the inner local does
// not write the static's storage, an inner static does not take the outer
// local's, and after a static's block the name is the outer variable again,
// a module global included.
#import "Stdio.xc"
i32 g[2];
u8 counter(void)
    {
    static u8 hits[2];
    hits[0] = hits[0] + (u8)1;
    if (true) { u8 hits[2]; hits[0] = (u8)50; hits[1] = (u8)51; Stdio.printf("inner hits %u %u\n", (u32)hits[0], (u32)hits[1]); }
    return hits[0];
    }
i32 bump(void)
    {
    i32 w[2]; w[0] = 7; w[1] = 8;
        {
        static i32 w[2];
        w[0] = w[0] + 1; w[1] = 99;
        Stdio.printf("inner static w %d %d\n", w[0], w[1]);
        }
    Stdio.printf("outer w %d %d\n", w[0], w[1]);
        {
        static i32 g[2];
        g[0] = g[0] + 10;
        Stdio.printf("static g %d\n", g[0]);
        }
    g[1] = g[1] + 1;
    return g[1];
    }
i32 main(void)
    {
    Stdio.printf("static %u\n", (u32)counter());
    Stdio.printf("static %u\n", (u32)counter());
    Stdio.printf("global g %d\n", bump());
    Stdio.printf("global g %d\n", bump());
    return 0;
    }
