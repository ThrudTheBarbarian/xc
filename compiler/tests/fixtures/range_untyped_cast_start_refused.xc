//xtc-flags: expect=sema-error
// An untyped range loop whose start is a cast: a cast is not a literal, so the
// counter takes no type from it, and the loop needs one written (#2018). It
// was a one-byte counter, so 0..70000 never ended or counted wrong.
// Refused: the range loop's variable 'i' needs a type unless a u8 counter covers it (literal ends from 0 to 255, an inclusive end below 255): write for (u32 i in ...)
#import "Stdio.xc"

i32 main(void)
{
    u32 big = (u32)70000;
    u32 k = (u32)0;
    for (i in (u32)0..big)
        k = k + (u32)1;
    Stdio.printf("range %u\n", k);
    return 0;
}
