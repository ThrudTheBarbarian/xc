// A GPU block divides by zero, and the host goes on to print and then to
// divide by zero itself: the block's error came first, so it is the one
// reported (#1597), once, naming the block's line, and the program ends with
// status 70. On the CPU the block's lanes all divide by zero, and the error is
// still reported once (#1596).
#import "Stdio.xc"
#import "Par.xc"

#define SIZE (256 * 1024)

i32 main(void)
{
    u32* a = new u32[SIZE];
    u32* b = new u32[SIZE];
    for (u32 i in 0..SIZE)
        a[i] = i % (u32)1000;
    par defer_div
    {
        for (u32 i in 0..SIZE)
            b[i] = (u32)100000 / a[i];
    }
    Stdio.printf("after the block\n");
    u32 q = (u32)5 / a[0];
    Stdio.printf("%u\n", q);
    return 0;
}
