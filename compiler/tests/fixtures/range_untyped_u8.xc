// An untyped range loop whose ends are literals from 0 to 255 still takes a
// one-byte counter (#2018): ascending, inclusive, descending, and a step.
#import "Stdio.xc"

i32 main(void)
{
    u32 a = 0;
    for (i in 250...255) { a = a + (u32)i; }
    u32 b = 0;
    for (i in 10..0) { b = b + (u32)i; }
    u32 c = 0;
    for (i in 0..200 step 50) { c = c + (u32)i; }
    u32 w = 0;
    for (i in 0..3) { w = (u32)sizeof(i); }
    Stdio.printf("%u %u %u %u\n", a, b, c, w);
    return 0;
}
