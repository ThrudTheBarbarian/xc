// Elf64Defs.xc — the constants of Elf64.xc.xc, apart from its code so a file
// compiled against its interface (the split build) can still see them.
#define ELF_PAGE $1000
// A static executable's load base: above the class-array arena
// (0x10000000-0x70000000, #636), so the brk heap that follows the image never
// grows into it, and below 2 GB, where the small code model's sign-extended
// 32-bit addresses reach.
#define ELF_VBASE $71000000
#define EHDR_SZ 64
#define PHDR_SZ 56
#define SHDR_SZ 64
#define DT_NULL 0
#define DT_NEEDED 1
#define DT_HASH 4
#define DT_STRTAB 5
#define DT_SYMTAB 6
#define DT_RELA 7
#define DT_RELASZ 8
#define DT_RELAENT 9
#define DT_STRSZ 10
#define DT_SYMENT 11
#define DT_SONAME 14
#define DT_RUNPATH 29
#define DT_INIT_ARRAY 25
#define DT_INIT_ARRAYSZ 27
#define R_X86_64_64 1
#define R_X86_64_PC32 2
#define R_X86_64_PLT32 4
#define R_X86_64_GLOB_DAT 6
#define R_X86_64_RELATIVE 8
#define STB_GLOBAL 1
#define STT_NOTYPE 0
#define STT_OBJECT 1
#define STT_FUNC 2
#define SYM_SZ 24
#define RELA_SZ 24
#define DYN_SZ 16
#define THUNK_SZ 6 // ff 25 <rel32> = jmp qword ptr [rip + got]
#define PT_LOAD 1
#define PT_DYNAMIC 2
#define PT_INTERP 3
#define PT_PHDR 6
#define PT_GNU_STACK $6474E551
#define PF_X 1
#define PF_W 2
#define PF_R 4
#define ET_DYN 3
#define EM_X86_64 62
