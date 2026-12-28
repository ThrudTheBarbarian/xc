//xtc-flags: expect=sema-error
// An untyped range loop with a variable end: the counter would be one byte, and 0..700 would wrap at 255 and never end. (#2018)
// Refused: the range loop's variable 'i' needs a type unless a u8 counter covers it (literal ends from 0 to 255, an inclusive end below 255): write for (u32 i in ...)
#import "Stdio.xc"

i32 main(void)
{
    u32 n = 700;
    u32 sum = 0;
    for (i in 0..n) { sum = sum + (u32)i; }
    Stdio.printf("%u\n", sum);
    return 0;
}
