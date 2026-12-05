// An inner loop that only stores is hoisted out of its outer loop only when
// the outer loop runs at least once (#1012): `i == 16` from 0 runs zero
// times, so g keeps 6. The outer loops that do run (a counted one, a
// one-trip one) still get their store.
#import "Stdio.xc"
i32 g = 6;
i32 h = 1;
i32 k = 2;
i32 main(void)
{
    for (i32 i = 0; i == 16; i = i + 1)
        for (i32 j = 5; j >= 0; j = j - 1)
            g = 7;
    for (i32 i = 0; i < 4; i = i + 1)
        for (i32 j = 5; j >= 0; j = j - 1)
            h = 9;
    for (i32 i = 3; i < 4; i = i + 1)
        for (i32 j = 0; j < 2; j = j + 1)
            k = 5;
    Stdio.printf("%d %d %d\n", g, h, k);
    return 0;
}
