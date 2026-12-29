// The Crypto framework's internal __xc_aes_ctr takes the rounds as an integer (#1794).
// xtc: error "argument 2 of '__xc_aes_ctr' must be an integer"
i32 main(void)
    {
    u8 b[64];
    __xc_aes_ctr(&b[0], &b[8], &b[16], &b[32], &b[48], (u32)1);
    return 0;
    }
