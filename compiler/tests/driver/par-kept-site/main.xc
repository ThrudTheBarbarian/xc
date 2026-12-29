// main.xc: a loop --par-style=auto demotes (it captures a class instance),
// after a file whose blocks come first in the unit, for par-kept-site.sh.
#import "Stdio.xc"
#import "blocks.xc"

class Counter
    {
    u32 n;

    u32 get(void)
        {
        return n;
        }
    }

i32 main()
    {
    Counter* c = new Counter();
    c.n = 2;
    first(1.0f);
    u32 t = 0;
    for (u32 s in 0..3)
        {
        inner(0.5f);
        t = t + c.get();
        }
    Stdio.printf("%u %.1f\n", t, (double)gB[N - 1]);
    return 0;
    }
