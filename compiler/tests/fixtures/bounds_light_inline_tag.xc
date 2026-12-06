//xtc-flags: -fbounds-check=light
// Light bounds checks inline their helpers in a second inline run, after
// passes that removed blocks, so the caller's block count, which tags an
// inlined copy's block names, came back to a tag already used: two
// il69_bb_1_then blocks in CoderInflate$_dynamic, and the assembler refused
// the program (#1059). It builds and prints the inflated length.
#import "Foundation.xc"
#import "Deflate.xc"
#import "Stdio.xc"
i32 main(void)
    {
    Data* z = new Data();
    u8 src[64];
    for (u32 i = (u32)0; i < (u32)64; i = i + (u32)1) src[i] = (u8)(i & (u32)7);
    CoderDeflate.deflate(&src[0], (u32)64, (u8)6, z);
    CoderInflate* inf = new CoderInflate();
    inf.run(z.bytes(), z.length());
    Stdio.printf("%u\n", inf._len);
    return (i32)0;
    }
