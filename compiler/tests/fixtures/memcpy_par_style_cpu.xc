//xtc-flags: --par-style=cpu
// memcpy_par_style_cpu — memcpy and memset come from Foundation (CMem.xc)
// whatever --par-style a program is built with; with --par-style=cpu, which
// brings in no par module, they used to be undeclared (#1526).
#import "Foundation.xc"

i32 main(void)
    {
    u8 a[8];
    u8 b[8];
    for (u32 i = 0; i < 8; i++)
        a[i] = (u8)i;
    memset(b, 0, 8);
    memcpy(b, a, 8);
    Stdio.printf("%u %u\n", (u32)b[0], (u32)b[7]);
    return 0;
    }
