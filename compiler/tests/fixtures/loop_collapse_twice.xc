// A nest whose outer loop is collapsed to one trip, then the accumulator read
// twice in one expression: both reads see the value after the whole nest.
#import "Stdio.xc"
i32 main(void)
{
    i32 v = 0;
    for (i32 i = 0; i < 2; i = i + (i32)1) {
        for (i32 j = 0; j < 3; j = j + 1) { v = v + 1; }
    }
    v ^= v;
    Stdio.printf("xor %d\n", v);

    i32 w = 5;
    for (i32 i = 0; i < 4; i = i + (i32)1) {
        for (i32 j = 0; j < 2; j = j + 1) { w = w + 3; }
    }
    Stdio.printf("sub %d add %d\n", w - w, w + w);
    return 0;
}
