// A software-stack frame larger than the xt layout's whole [stack] region
// (768 bytes) is refused (#1127): past the region is memory the program uses
// for other things, which the frame would overwrite.
// xtc: error "frame:softstack"
// xtc: target xt6502
#import "Stdio.xc"
u32 sumBig(u32 seed)
{
    u16 big[4000];
    for (u32 i = (u32)0; i < (u32)4000; i = i + (u32)1)
        big[i] = (u16)(seed * i + (u32)7);
    u32 s = (u32)0;
    for (u32 i = (u32)0; i < (u32)4000; i = i + (u32)1)
        s = s * (u32)31 + (u32)big[i];
    Stdio.printf("%lu\n", s);
    return s;
}
void main(void)
{
    sumBig((u32)4296);
}
