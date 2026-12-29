// crypto_builtins.xc — the Crypto framework's internal hardware hooks
// (#1794): __xc_crypto_caps() reports no instructions on any target yet, so
// a caller takes its software path and never reaches __xc_aes_ctr or
// __xc_ghash, which stop the program until a target has their kernels.
#import "Stdio.xc"

i32 main(void)
    {
    u8 b[64];
    u32 caps = __xc_crypto_caps();
    if ((caps & (u32)3) == (u32)3)
        {
        __xc_aes_ctr(&b[0], (u32)10, &b[16], &b[32], &b[48], (u32)1);
        __xc_ghash(&b[0], &b[16], &b[32], (u32)1);
        }
    Stdio.printf("caps %lu\n", caps);
    return 0;
    }
