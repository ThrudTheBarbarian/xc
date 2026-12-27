//xtc-flags: expect=sema-error
// A range loop whose step is a variable: the step must be a literal, so the direction is known. (#2018)
// Refused: for-in range step must be a compile-time integer literal (e.g. `step 2`, `step -1`)
#import "Stdio.xc"

i32 main(void)
{
    u32 k = 2;
    u32 sum = 0;
    for (u32 i in 0..10 step k) { sum = sum + i; }
    Stdio.printf("%u\n", sum);
    return 0;
}
