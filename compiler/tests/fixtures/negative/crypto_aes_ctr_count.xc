// The Crypto framework's internal __xc_aes_ctr takes six arguments (#1794).
// xtc: error "'__xc_aes_ctr' takes exactly 6 arguments (u8* roundKeys, u32 rounds, u8* counter, u8* src, u8* dst, u32 blocks)"
i32 main(void)
    {
    u8 b[64];
    __xc_aes_ctr(&b[0], (u32)10, &b[16], &b[32], &b[48]);
    return 0;
    }
