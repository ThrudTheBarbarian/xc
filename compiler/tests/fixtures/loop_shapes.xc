// loop_shapes.xc — the loop shapes the loop passes must leave alone or handle
// whole (#1713, #1719): each of them breaks an assumption a loop transform could
// make about entries or exits. A triangular nest (the inner trip count follows
// the outer counter), a repeat loop that breaks out after a few rounds, a map
// loop under a branch with a value joined after it, a loop whose counter steps
// on two paths, a loop with an early exit, and one with two latches.
#import "Stdio.xc"
i32 arr[300];
i32 tri(i32 n)
    {
    i32 s = 0;
    for (i32 i = 0; i < n; i = i + 1)
        for (i32 j = 0; j < i; j = j + 1)
            s = s + j;
    return s;
    }
i32 repbreak(i32 n)
    {
    i32 acc = 0;
    for (i32 rep = 0; rep < n; rep = rep + 1)
        {
        for (i32 i = 0; i < 16; i = i + 1)
            acc = acc + arr[i];
        if (rep == 3)
            break;
        }
    return acc;
    }
i32 mapjoin(bool p, i32 n)
    {
    i32 a[64];
    for (i32 i = 0; i < 64; i = i + 1)
        a[i] = 0;
    i32 r = 1;
    if (p)
        {
        r = 7;
        for (i32 i = 0; i < n; i = i + 1)
            a[i] = arr[i] + 1;
        }
    return r + a[0] + a[n - 1];
    }
i32 twoinc(i32 n)
    {
    i32 s = 0;
    u8 i = (u8)0;
    while ((i32)i < n)
        {
        s = s + arr[i];
        if ((arr[i] & 1) != 0)
            {
            i = i + (u8)1;
            continue;
            }
        i = i + (u8)1;
        }
    return s;
    }
i32 earlyexit(i32 n)
    {
    i32 s = 0;
    for (i32 i = 0; i < n; i = i + 1)
        {
        if (arr[i] > 240)
            break;
        s = s + arr[i];
        }
    return s;
    }
i64 multilatch(i32 n)
    {
    i64 s = (i64)0;
    i32 i = 0;
    while (true)
        {
        if (i >= n)
            break;
        s = s + (i64)arr[i];
        if ((s & (i64)4) != (i64)0)
            {
            i = i + 2;
            continue;
            }
        i = i + 1;
        }
    return s;
    }
i32 main(void)
    {
    for (i32 i = 0; i < 300; i = i + 1)
        arr[i] = (i * 7) % 256;
    Stdio.printf("tri %d\n", tri(10));
    Stdio.printf("repbreak %d\n", repbreak(10));
    Stdio.printf("mapjoin %d %d\n", mapjoin(true, 37), mapjoin(false, 37));
    Stdio.printf("twoinc %d\n", twoinc(200));
    Stdio.printf("earlyexit %d\n", earlyexit(290));
    Stdio.printf("multilatch %ld\n", multilatch(290));
    return 0;
    }
