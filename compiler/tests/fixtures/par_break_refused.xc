//xtc-flags: expect=sema-error
// A `break` that leaves a par block's loop would end only the work item, or
// the chunk of items a thread runs as the range is cut, not the loop: 15 on
// one thread, 500019 on four (#2209). It is refused, as a par :grid body
// refuses one; `continue` ends a work item, and a break inside a loop or a
// switch of the body's own is its own.
// Refused: 'break' would leave the 'par' block's loop, whose work items run in parallel; 'continue' ends a work item
#import "Foundation.xc"
#import "Par.xc"

i32 main()
    {
    i64 n = 1000;
    i64* a = new i64[n];
    for (i64 i = 0; i < n; i++)
        a[i] = i + 1;
    i64 s = 0;
    par p1 :reduce(+ s)
        {
        for (i64 i in 0..n)
            {
            s += a[i];
            if (i == 4)
                break;
            }
        }
    Stdio.printf("%ld\n", s);
    return 0;
    }
