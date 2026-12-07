// A par block in a :constantTime function is refused (#1040): when and where
// its work runs depends on the machine's load and on earlier runs.
// xtc: error "a 'par' block cannot be in a :constantTime function"
#import "Stdio.xc"
#import "Par.xc"
u32 out[64];
void mask(u32 m) :constantTime
{
    par pb
    {
        for (u32 i in 0..64)
            out[i] = out[i] & m;
    }
}
i32 main(void)
{
    mask((u32)7);
    Stdio.printf("%u\n", out[3]);
    return 0;
}
