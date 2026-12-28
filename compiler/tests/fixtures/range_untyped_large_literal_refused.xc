//xtc-flags: expect=sema-error
// An untyped range loop whose literal end is past 255, which a one-byte counter cannot reach. (#2018)
// Refused: the range loop's variable 'i' needs a type unless a u8 counter covers it (literal ends from 0 to 255, an inclusive end below 255): write for (u32 i in ...)
#import "Stdio.xc"

i32 main(void)
{
    u32 sum = 0;
    for (i in 0..300) { sum = sum + (u32)i; }
    Stdio.printf("%u\n", sum);
    return 0;
}
