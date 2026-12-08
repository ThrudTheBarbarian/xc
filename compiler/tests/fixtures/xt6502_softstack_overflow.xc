// xt6502_softstack_overflow.xc — on xt6502 each call of depth() takes a
// software-stack frame for its 100-byte buffer, and the layout's [stack]
// region holds 768 bytes. Twenty nested calls overflow it: the push checks
// the stack pointer against the region's end and stops the program (status
// 70), instead of the frames overwriting the memory past it (#1127). So
// xt6502 prints only the first line (its own oracle); every other target,
// whose frames are on a stack that is not this small, prints all three.
#import "Stdio.xc"
u32 depth(u32 n)
{
    u8 buf[100];
    for (u32 i = (u32)0; i < (u32)100; i = i + (u32)1)
        buf[i] = (u8)(n + i);
    if (n == (u32)0)
        return (u32)buf[7];
    u32 r = depth(n - (u32)1);
    return r + (u32)buf[n % (u32)100];
}
void main(void)
{
    Stdio.printf("shallow %lu\n", depth((u32)3));
    Stdio.printf("deep %lu\n", depth((u32)20));
    Stdio.printf("done\n");
}
