//xtc-flags: expect=sema-error
// A range loop whose step is zero would never end. (#2018)
// Refused: for-in range step cannot be zero — the loop would never make progress
#import "Stdio.xc"

i32 main(void)
{
    u32 sum = 0;
    for (u32 i in 0..10 step 0) { sum = sum + i; }
    Stdio.printf("%u\n", sum);
    return 0;
}
