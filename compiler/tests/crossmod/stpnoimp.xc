// stpnoimp.xc — a client of libStpLib that names Sha512 without importing
// Sha512.xc (std-private.sh, #1674): refused, and the error says which file
// to import.
#import "Stdio.xc"
#import <StpLib>
i32 main(void)
    {
    u8* out = new u8[64];
    Sha512.into(out, out, (u32)0);
    Stdio.printf("%u\n", StpLib.first((u32)100));
    return 0;
    }
