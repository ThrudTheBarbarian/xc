// X86AsmDefs.xc — the constants of X86Asm.xc.xc, apart from its code so a file
// compiled against its interface (the split build) can still see them.
#define X86FIX_REL32 0
#define X86FIX_PC32 1
#define X86FIX_ABS64 2
#define X86FIX_PC32DATA 3 // a PC-relative slot in DATA — musl's vfprintf
#define X86FIX_GOTLOAD 4  // [REX_]GOTPCRELX: a RELAXABLE GOT load. When the
#define X86FIX_GOTREF 5   // plain GOTPCREL: NOT relaxable, because the slot
#define X86FIX_RVA32 7    // a 32-bit image-relative address in DATA (COFF ADDR32NB: .pdata, .xdata)
#define X86FIX_SECREL32 8 // a thread-local's offset in the PE TLS template (COFF SECREL), in TEXT
#define X86FIX_TPOFF32 6  // local-exec TLS: the addend IS the final
#define OP_NONE 0
#define OP_REG 1
#define OP_MEM 2
#define OP_IMM 3
#define XK_SIZE 99
#define XTMM_SIZE 98 // an AMX tile register (tmm0-7), at a size no other operand has
// Mnemonic numbers past X86Mnemonic (#154). Not enum members: an enum's
// members are u8 constants to a compiler before #1874's fix, and the compiler
// that builds this assembler may be such a one, so these are plain numbers.
#define X86MN_VPMOVSXBD 300
#define X86MN_VPMOVZXBD 301
#define X86MN_PUNPCKHBW 302
#define X86MN_PUNPCKLWD 303
#define X86MN_PUNPCKHWD 304
// The Crypto framework's kernels (#1794): SSSE3's byte shuffle, AES-NI's
// rounds, the carry-less multiply and the whole-register byte shifts.
#define X86MN_PSHUFB 305
#define X86MN_AESENC 306
#define X86MN_AESENCLAST 307
#define X86MN_PCLMULQDQ 308
#define X86MN_PSLLDQ 309
#define X86MN_PSRLDQ 310
