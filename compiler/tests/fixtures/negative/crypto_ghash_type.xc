// The Crypto framework's internal __xc_ghash takes its table as a pointer (#1794).
// xtc: error "argument 1 of '__xc_ghash' must be a pointer"
i32 main(void)
    {
    u8 b[64];
    __xc_ghash((u32)0, &b[16], &b[32], (u32)1);
    return 0;
    }
