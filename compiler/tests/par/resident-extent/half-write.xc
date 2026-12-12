// A block writes all of b and leaves it on the GPU (array residency); the
// next block writes only the first half of b; the host reads all of b. The
// second half must still hold the first block's values.
#import "Stdio.xc"
#import "Par.xc"

#define SIZE 524288

i32 main(void)
{
    u32* a = new u32[SIZE];
    u32* b = new u32[SIZE];
    for (u32 i = 0; i < SIZE; i++) : serial
    {
        a[i] = i;
        b[i] = (u32)0;
    }
    par whole
    {
        for (u32 i in 0..SIZE)
            b[i] = a[i] + (u32)1;
    }
    par half
    {
        for (u32 i in 0..SIZE / 2)
            b[i] = a[i] + (u32)2;
    }
    u32 bad = 0;
    for (u32 i = 0; i < SIZE; i++) : serial
        if (b[i] != a[i] + (i < SIZE / 2 ? (u32)2 : (u32)1))
            bad = bad + (u32)1;
    Stdio.printf("%u of %u wrong\n", bad, (u32)SIZE);
    return 0;
}
