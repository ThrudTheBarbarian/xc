#import "Foundation.xc"
#import "Stdio.xc"

// par_auto_nest_break.xc — a nest whose inner loop ends early (#2151). The
// outer loop may become a par block (--par-style=auto), but the inner one
// stays a loop: a `break` leaves only it and a `continue` skips one of its
// turns. Made a grid level, the 8 x 16 nest ran as 128 work items and the
// break ended the chunk's whole run of them: 1 instead of 4 on one thread.
// tests/driver/par-auto-nest-break.sh runs it at -O0 to -O3, under both
// goals, on 1 and 3 threads.

// How many of next[0..8) occur in set[0..16): break at the first match.
f64 hits(tensor<i32, 1> set, tensor<i32, 3> top, u64 layer, u64 t, u64 topK)
    {
    u64 found = 0;
    for (u64 j = 0; j < topK; j++)
        {
        for (u64 s = 0; s < 16; s++)
            {
            if (set[s] == top[layer, t, j])
                {
                found++;
                break;
                }
            }
        }
    return (f64)found;
    }

// The same over arrays.
u64 hitsArr(i32* set, i32* top, u64 topK)
    {
    u64 found = 0;
    for (u64 j = 0; j < topK; j++)
        for (u64 s = 0; s < 16; s++)
            if (set[s] == top[j])
                {
                found++;
                break;
                }
    return found;
    }

// continue: the odd elements of set are skipped; the sum of the even ones
// equal to some top[j], for every j.
i64 evenMatches(i32* set, i32* top, u64 topK)
    {
    i64 total = 0;
    for (u64 j = 0; j < topK; j++)
        for (u64 s = 0; s < 16; s++)
            {
            if ((s & 1) == 1)
                continue;
            if (set[s] == top[j])
                total += (i64)set[s];
            }
    return total;
    }

i32 main()
    {
    i32 a[16] = { 21, 31, 13, 25, 33, 49, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9 };
    i32 b[8] = { 25, 1, 9, 13, 54, 15, 57, 14 };
    tensor<i32, 1> set = new tensor<i32, 1>(16);
    tensor<i32, 3> top = new tensor<i32, 3>(1, 1, 8);
    for (u64 i = 0; i < 16; i++)
        set[i] = a[i];
    for (u64 i = 0; i < 8; i++)
        top[0, 0, i] = b[i];
    Stdio.printf("found %.0f (expected 4)\n", hits(set, top, 0, 0, 8));
    Stdio.printf("found %lu (expected 4)\n", hitsArr(&a[0], &b[0], (u64)8));
    Stdio.printf("even matches %ld (expected 13)\n", evenMatches(&a[0], &b[0], (u64)8));
    return 0;
    }
