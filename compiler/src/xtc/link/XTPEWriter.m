#import "XTPEWriter.h"
#import "XTArArchive.h"
#import "XTDwarfWriter.h"

// PE/COFF constants, defined in-house so the writer is host-independent (the
// same reason XTMachOWriter defines its own Mach-O constants rather than
// including <mach-o/loader.h>).
enum
    {
    PE_MACHINE_AMD64 = 0x8664,
    PE_CHAR_EXECUTABLE = 0x0002,
    PE_CHAR_LARGE_ADDRESS = 0x0020,
    PE_CHAR_DLL = 0x2000,
    // DYNAMIC_BASE | HIGH_ENTROPY_VA | NX_COMPAT: a DLL carries base
    // relocations and may be loaded anywhere.
    PE_DLLCHAR_DLL = 0x0160,
    PE_MAGIC_PE32PLUS = 0x20B,
    PE_SUBSYSTEM_CUI = 3, // console
    // Section characteristics.
    PE_SCN_CODE = 0x00000020,
    PE_SCN_INITIALIZED_DATA = 0x00000040,
    PE_SCN_UNINIT_DATA = 0x00000080,
    PE_SCN_MEM_DISCARDABLE = 0x02000000,
    PE_SCN_MEM_EXECUTE = 0x20000000,
    PE_SCN_MEM_READ = 0x40000000,
    PE_SCN_MEM_WRITE = 0x80000000,

    PE_FILE_ALIGN = 0x200,
    PE_SECT_ALIGN = 0x1000,
    PE_NUM_DIRECTORIES = 16,
    PE_DIR_EXPORT = 0,
    PE_DIR_IMPORT = 1,
    PE_DIR_BASERELOC = 5,
    PE_DIR_IAT = 12,
    PE_OPT_HDR_SIZE = 240, // PE32+ optional header incl. 16 directories
    PE_SECT_HDR_SIZE = 40,
    PE_THUNK_SZ = 6, // ff 25 <rel32>  =  jmp qword ptr [rip + IAT]
    };

// A default ImageBase with DYNAMIC_BASE left OFF, so the loader honours it and
// no .reloc section is needed. That is the simplest thing that is correct; the
// cost is no ASLR, which is a hardening property rather than a correctness one.
#define PE_IMAGE_BASE 0x140000000ull
// A DLL's preferred base. Two DLLs that both prefer it are fine: the second is
// moved, and its `.reloc` section says which words to adjust.
#define PE_DLL_IMAGE_BASE 0x180000000ull

static void p8(NSMutableData* d, uint8_t v)
    {
    [d appendBytes:&v length:1];
    }
static void p16(NSMutableData* d, uint16_t v)
    {
    for (int i = 0; i < 2; i++)
        p8(d, (uint8_t)(v >> (8 * i)));
    }
static void p32(NSMutableData* d, uint32_t v)
    {
    for (int i = 0; i < 4; i++)
        p8(d, (uint8_t)(v >> (8 * i)));
    }
static void p64(NSMutableData* d, uint64_t v)
    {
    for (int i = 0; i < 8; i++)
        p8(d, (uint8_t)(v >> (8 * i)));
    }
static uint64_t alignUp(uint64_t v, uint64_t a)
    {
    return (v + a - 1) & ~(a - 1);
    }

static NSError* peErr(NSString* fmt, ...)
    {
    va_list ap;
    va_start(ap, fmt);
    NSString* m = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    return [NSError errorWithDomain:@"XTPEWriter"
                               code:1
                           userInfo:@{NSLocalizedDescriptionKey : m}];
    }

// Trailing zeros need no file bytes: a section whose VirtualSize exceeds its
// SizeOfRawData is zero-filled by the loader, exactly as PT_LOAD's p_memsz is.
static uint64_t rawSizeOf(NSData* d)
    {
    const uint8_t* b = d.bytes;
    uint64_t n = d.length;
    while (n > 0 && b[n - 1] == 0)
        n--;
    return n;
    }

@implementation XTPEWriter

// ── COFF relocatable: the write direction ─────────────────────────────────
//
// The executable path RESOLVES the assembler's fixups against final RVAs. An
// object keeps the text verbatim and records every remaining fixup as a
// relocation. Stage 1 of private:docs/Design/separate-compilation.md, win64.
//
// COFF differs from ELF in one way that matters here: there is no explicit
// addend field. The addend lives INLINE in the patched bytes, and
// `IMAGE_REL_AMD64_REL32` means "relative to the byte four past the field". Our
// fixups mean `S + addend - P`, so the inline value is `addend + 4` and the
// relocation type is always plain REL32 — no need for the REL32_1..REL32_5
// variants, which exist precisely to express what an explicit addend already
// says. (That is why `mov [rip+x], imm32`, whose displacement sits eight bytes
// from the end of the instruction, needs no special case: its addend is -8, so
// the inline value is -4.)
//
// Layout: COFF header | 2 section headers | .text | .data | .text relocs
//         | .data relocs | symbol table | string table.
+ (nullable NSData*)objectFromText:(NSData*)text
                              data:(NSData*)dataIn
                           symbols:(NSDictionary<NSString*, NSNumber*>*)symbols
                       dataSymbols:(NSSet<NSString*>*)dataSymbols
                     globalSymbols:(NSSet<NSString*>*)globalSymbols
                            fixups:(NSArray<XAX86_64Fixup*>*)fixups
                             error:(NSError**)error
    {
    enum
        {
        REL_ADDR64 = 0x01,
        REL_REL32 = 0x04,
        SYM_CLASS_EXTERNAL = 2,
        SYM_CLASS_STATIC = 3,
        SEC_TEXT = 1,
        SEC_DATA = 2,
        SYM_SZ = 18,
        RELOC_SZ = 10,
        SCN_ALIGN_16 = 0x00500000,
        SCN_ALIGN_8 = 0x00400000
        };
    NSData* data = dataIn ?: [NSData data];
    // The module's load-time constructors (the back end's table between
    // __xt_ctors_start and __xt_ctors_end): in an object without main they
    // are its .CRT$XCU section, which a link adds to the program's table
    // after the program's own entries, in link order. The bounds are not
    // written, so they cannot stand in for the program's. The entry module
    // keeps its table in .data, where its start-up code finds it.
    NSMutableData* ctors = [NSMutableData data];
    NSMutableArray<XAX86_64Fixup*>* ctorFix = [NSMutableArray array];
    if (symbols[@"__xt_ctors_start"] && symbols[@"__xt_ctors_end"] && !symbols[@"main"])
        {
        uint64_t c0 = symbols[@"__xt_ctors_start"].unsignedLongLongValue;
        uint64_t c1 = symbols[@"__xt_ctors_end"].unsignedLongLongValue;
        [ctors appendData:[data subdataWithRange:NSMakeRange((NSUInteger)c0, (NSUInteger)(c1 - c0))]];
        // The table ends the data (the back end emits it last): cut it off.
        BOOL atEnd = c1 == data.length;
        NSMutableDictionary<NSString*, NSNumber*>* syms2 = [symbols mutableCopy];
        [syms2 removeObjectForKey:@"__xt_ctors_start"];
        [syms2 removeObjectForKey:@"__xt_ctors_end"];
        symbols = syms2;
        NSMutableArray<XAX86_64Fixup*>* fx2 = [NSMutableArray array];
        for (XAX86_64Fixup* f in fixups)
            {
            BOOL inTable = f.kind == XAX86FixupAbs64 && f.offset >= c0 && f.offset < c1;
            if (inTable)
                {
                XAX86_64Fixup* g = [XAX86_64Fixup new];
                g.offset = f.offset - c0;
                g.kind = f.kind;
                g.symbol = f.symbol;
                g.addend = f.addend;
                [ctorFix addObject:g];
                }
            if (!inTable || !atEnd)
                [fx2 addObject:f];
            }
        fixups = fx2;
        if (atEnd)
            data = [data subdataWithRange:NSMakeRange(0, (NSUInteger)c0)];
        }
    NSMutableData *mtext = [text mutableCopy], *mdata = [data mutableCopy];

    // Symbols: defined (text then data) and then undefined, sorted within each
    // group so two builds of one input cannot differ by enumeration order.
    NSMutableArray<NSString*>* defText = [NSMutableArray array];
    NSMutableArray<NSString*>* defData = [NSMutableArray array];
    for (NSString* n in [symbols.allKeys sortedArrayUsingSelector:@selector(compare:)])
        {
        if ([n hasPrefix:@".L"])
            continue; // assembler-local, already resolved
        [([dataSymbols containsObject:n] ? defData : defText) addObject:n];
        }
    NSMutableSet<NSString*>* undefSet = [NSMutableSet set];
    for (XAX86_64Fixup* f in fixups)
        if (f.symbol && !symbols[f.symbol])
            [undefSet addObject:f.symbol];
    NSMutableArray<NSString*>* order = [NSMutableArray array];
    [order addObjectsFromArray:defText];
    [order addObjectsFromArray:defData];
    [order addObjectsFromArray:[undefSet.allObjects
                                   sortedArrayUsingSelector:@selector(compare:)]];
    NSMutableDictionary<NSString*, NSNumber*>* symIndex = [NSMutableDictionary dictionary];
    for (NSUInteger i = 0; i < order.count; i++)
        symIndex[order[i]] = @(i);

    // Relocations. The addend goes INTO the section bytes, so this patches the
    // blobs as it goes — which is why they were copied mutable above.
    NSMutableData *textRel = [NSMutableData data], *dataRel = [NSMutableData data];
    uint32_t nTextRel = 0, nDataRel = 0;
    uint8_t *tp = mtext.mutableBytes, *dp = mdata.mutableBytes;
    for (XAX86_64Fixup* f in fixups)
        {
        NSNumber* si = symIndex[f.symbol];
        if (!si)
            continue; // nothing names it
        if (f.kind == XAX86FixupAbs64)
            {
            if (f.offset + 8 > mdata.length)
                {
                if (error)
                    *error = peErr(@"abs64 fixup for '%@' past end of data", f.symbol);
                return nil;
                }
            uint64_t v = (uint64_t)f.addend; // S is added by the linker
            for (int i = 0; i < 8; i++)
                dp[f.offset + i] = (uint8_t)(v >> (8 * i));
            p32(dataRel, (uint32_t)f.offset);
            p32(dataRel, si.unsignedIntValue);
            p16(dataRel, REL_ADDR64);
            nDataRel++;
            continue;
            }
        if (f.offset + 4 > mtext.length)
            {
            if (error)
                *error = peErr(@"rel32 fixup for '%@' past end of text", f.symbol);
            return nil;
            }
        int32_t inl = (int32_t)(f.addend + 4);
        for (int i = 0; i < 4; i++)
            tp[f.offset + i] = (uint8_t)((uint32_t)inl >> (8 * i));
        p32(textRel, (uint32_t)f.offset);
        p32(textRel, si.unsignedIntValue);
        p16(textRel, REL_REL32);
        nTextRel++;
        }

    // String table: COFF inlines a name of 8 bytes or fewer and puts anything
    // longer here. xtc's mangled names are almost all longer.
    NSMutableData* strtab = [NSMutableData data];
    p32(strtab, 0); // size, patched at the end
    NSMutableArray<NSNumber*>* strx = [NSMutableArray array];
    for (NSString* n in order)
        {
        if (n.length <= 8)
            {
            [strx addObject:@0];
            continue;
            }
        [strx addObject:@(strtab.length)];
        [strtab appendData:[n dataUsingEncoding:NSUTF8StringEncoding]];
        p8(strtab, 0);
        }
        {
        uint32_t sz = (uint32_t)strtab.length;
        uint8_t* sb = strtab.mutableBytes;
        for (int i = 0; i < 4; i++)
            sb[i] = (uint8_t)(sz >> (8 * i));
        }

    // The constructors' pointers, each an ADDR64 against its function with
    // the addend in place.
    NSMutableData* initRel = [NSMutableData data];
    uint32_t nInitRel = 0;
    uint8_t* ip = ctors.mutableBytes;
    for (XAX86_64Fixup* f in ctorFix)
        {
        NSNumber* si = symIndex[f.symbol];
        if (!si)
            continue;
        uint64_t v = (uint64_t)f.addend;
        for (int i = 0; i < 8; i++)
            ip[f.offset + i] = (uint8_t)(v >> (8 * i));
        p32(initRel, (uint32_t)f.offset);
        p32(initRel, si.unsignedIntValue);
        p16(initRel, REL_ADDR64);
        nInitRel++;
        }
    BOOL hasInit = ctors.length > 0;
    uint16_t nsect = hasInit ? 3 : 2;
    // More than 65535 relocations in one section: the count field holds
    // $FFFF, the section is flagged IMAGE_SCN_LNK_NRELOC_OVFL, and a first
    // record carries the real count, itself included (#1209).
    NSMutableData* (^ovfl)(NSMutableData*, uint32_t) = ^NSMutableData*(NSMutableData* rel, uint32_t n) {
      if (n <= 0xFFFF)
          return rel;
      NSMutableData* o = [NSMutableData data];
      p32(o, n + 1);
      p32(o, 0);
      p16(o, 0);
      [o appendData:rel];
      return o;
    };
    textRel = ovfl(textRel, nTextRel);
    dataRel = ovfl(dataRel, nDataRel);
    initRel = ovfl(initRel, nInitRel);

    uint64_t off = 20 + nsect * PE_SECT_HDR_SIZE;
    uint64_t textOff = off;
    off += mtext.length;
    uint64_t dataOff = off;
    off += mdata.length;
    uint64_t trelOff = off;
    off += textRel.length;
    uint64_t drelOff = off;
    off += dataRel.length;
    uint64_t initOff = off;
    off += ctors.length;
    uint64_t irelOff = off;
    off += initRel.length;
    uint64_t symOff = off;
    off += order.count * SYM_SZ;

    NSMutableData* out = [NSMutableData data];
    p16(out, PE_MACHINE_AMD64);
    p16(out, nsect /*NumberOfSections*/);
    p32(out, 0 /*TimeDateStamp — zero keeps the object reproducible*/);
    p32(out, (uint32_t)symOff);
    p32(out, (uint32_t)order.count);
    p16(out, 0 /*SizeOfOptionalHeader — an object has none*/);
    p16(out, 0 /*Characteristics*/);

    void (^sect)(const char*, uint64_t, uint64_t, uint64_t, uint32_t, uint32_t) =
        ^(const char* nm, uint64_t sz, uint64_t raw, uint64_t rel, uint32_t nrel, uint32_t chars) {
          char nb[8] = {0};
          strncpy(nb, nm, 8);
          [out appendBytes:nb length:8];
          p32(out, 0 /*VirtualSize*/);
          p32(out, 0 /*VirtualAddress — 0 in an object*/);
          p32(out, (uint32_t)sz);
          p32(out, (uint32_t)(sz ? raw : 0));
          p32(out, (uint32_t)(nrel ? rel : 0));
          p32(out, 0 /*Linenumbers*/);
          if (nrel > 0xFFFF)
              {
              chars |= 0x01000000; // IMAGE_SCN_LNK_NRELOC_OVFL
              nrel = 0xFFFF;
              }
          p16(out, (uint16_t)nrel);
          p16(out, 0);
          p32(out, chars);
        };
    sect(".text", mtext.length, textOff, trelOff, nTextRel,
         PE_SCN_CODE | PE_SCN_MEM_EXECUTE | PE_SCN_MEM_READ | SCN_ALIGN_16);
    sect(".data", mdata.length, dataOff, drelOff, nDataRel,
         PE_SCN_INITIALIZED_DATA | PE_SCN_MEM_READ | PE_SCN_MEM_WRITE | SCN_ALIGN_8);
    if (hasInit)
        sect(".CRT$XCU", ctors.length, initOff, irelOff, nInitRel,
             PE_SCN_INITIALIZED_DATA | PE_SCN_MEM_READ | SCN_ALIGN_8);

    [out appendData:mtext];
    [out appendData:mdata];
    [out appendData:textRel];
    [out appendData:dataRel];
    [out appendData:ctors];
    [out appendData:initRel];
    for (NSUInteger i = 0; i < order.count; i++)
        {
        NSString* n = order[i];
        BOOL isUndef = (symbols[n] == nil);
        BOOL inData = [dataSymbols containsObject:n];
        if (strx[i].unsignedIntValue == 0)
            {
            char nb[8] = {0};
            strncpy(nb, n.UTF8String, 8);
            [out appendBytes:nb length:8];
            }
        else
            {
            p32(out, 0);
            p32(out, strx[i].unsignedIntValue);
            }
        p32(out, isUndef ? 0 : symbols[n].unsignedIntValue);    // Value
        p16(out, isUndef ? 0 : (inData ? SEC_DATA : SEC_TEXT)); // SectionNumber
        p16(out, 0 /*Type*/);
        // A defined name that was never `.globl` stays STATIC, so two objects
        // with a same-named static helper do not collide at link.
        p8(out, (isUndef || [globalSymbols containsObject:n])
                    ? SYM_CLASS_EXTERNAL
                    : SYM_CLASS_STATIC);
        p8(out, 0 /*NumberOfAuxSymbols*/);
        }
    [out appendData:strtab];
    return out;
    }

// ── COFF relocatable: the read direction ──────────────────────────────────
// Same dictionary shape XTMachOWriter/XTElfWriter's readers return, so all
// three linkers' merge loops stay recognisably the same code. `addend` is read
// back OUT of the section bytes, since COFF keeps it there — and normalised to
// the assembler's convention (`S + addend - P`) by subtracting the 4 that
// REL32 implies, so the caller never has to know which container it came from.
+ (nullable NSDictionary*)objectAtPath:(NSString*)path
    {
    NSData* d = [NSData dataWithContentsOfFile:path];
    if (!d)
        return nil;
    return [self objectFromData:d];
    }

// The `ar` container is XTArArchive's job; this adds only "decode each member
// as a COFF object". A member that is not one is skipped rather than refused —
// mingw's import libraries carry `.idata` stub members and a linker-directive
// member alongside the real objects.
+ (nullable NSArray<NSDictionary*>*)objectsInArchive:(NSString*)path
    {
    NSArray<NSDictionary*>* members = [XTArArchive membersOfArchive:path];
    if (!members)
        return nil;
    NSMutableArray<NSDictionary*>* out = [NSMutableArray array];
    for (NSDictionary* mem in members)
        {
        NSDictionary* obj = [self objectFromData:mem[@"data"]];
        if (!obj)
            continue;
        NSMutableDictionary* m = [obj mutableCopy];
        m[@"member"] = mem[@"name"];
        [out addObject:m];
        }
    return out;
    }

+ (nullable NSDictionary*)objectFromData:(NSData*)d
    {
    enum
        {
        REL_ADDR64 = 0x01,
        REL_REL32 = 0x04,
        SYM_SZ = 18,
        RELOC_SZ = 10
        };
    if (d.length < 20)
        return nil;
    const uint8_t* b = d.bytes;
    uint16_t (^r16)(uint64_t) = ^uint16_t(uint64_t o) {
      return (uint16_t)(b[o] | (b[o + 1] << 8));
    };
    uint32_t (^r32)(uint64_t) = ^uint32_t(uint64_t o) {
      return b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | ((uint32_t)b[o + 3] << 24);
    };
    uint64_t (^r64)(uint64_t) = ^uint64_t(uint64_t o) {
      uint64_t v = 0;
      for (int i = 0; i < 8; i++)
          v |= (uint64_t)b[o + i] << (8 * i);
      return v;
    };
    if (r16(0) != PE_MACHINE_AMD64 || r16(16) != 0)
        return nil; // not a bare COFF object
    uint16_t nsect = r16(2);
    uint32_t symOff = r32(8), nsym = r32(12);
    if (!nsect || symOff + (uint64_t)nsym * SYM_SZ > d.length)
        return nil;
    uint64_t strOff = symOff + (uint64_t)nsym * SYM_SZ;

    NSMutableArray<NSDictionary*>* secs = [NSMutableArray arrayWithObject:@{}]; // 1-based
    for (uint16_t i = 0; i < nsect; i++)
        {
        uint64_t s = 20 + (uint64_t)i * PE_SECT_HDR_SIZE;
        char nm[9] = {0};
        memcpy(nm, b + s, 8);
        // A name longer than eight bytes is `/<decimal offset>` into the
        // string table: gcc's .pdata.unlikely is `/35`, and read as is it was
        // not recognised as unwind data to drop.
        NSString* sname = @(nm);
        if (nm[0] == '/' && nm[1])
            {
            uint64_t v = 0;
            BOOL digits = YES;
            for (int k = 1; nm[k]; k++)
                {
                if (nm[k] < '0' || nm[k] > '9')
                    digits = NO;
                else
                    v = v * 10 + (uint64_t)(nm[k] - '0');
                }
            if (digits && strOff + v < d.length)
                sname = [NSString stringWithUTF8String:(const char*)(b + strOff + v)] ?: sname;
            }
        uint32_t relOff = r32(s + 24), nrel = r16(s + 32), chars = r32(s + 36);
        // IMAGE_SCN_LNK_NRELOC_OVFL: the first record's VirtualAddress is
        // the real count, that record included (#1209).
        if ((chars & 0x01000000) && nrel == 0xFFFF && relOff + 10 <= d.length)
            {
            uint32_t real = r32(relOff);
            if (real == 0)
                return nil;
            nrel = real - 1;
            relOff += 10;
            }
        [secs addObject:@{@"name" : sname, @"size" : @(r32(s + 16)), @"raw" : @(r32(s + 20)), @"rel" : @(relOff), @"nrel" : @(nrel), @"chars" : @(chars)}];
        }
    // Sections a real toolchain's objects carry that this linker must NOT take.
    // Measured across mingw's libmingwex.a + libmsvcrt.a: every SECREL
    // relocation lives in a DISCARDABLE section (the DWARF `.debug_*` group,
    // which COFF names `/<offset>`), and every ADDR32NB lives in `.idata` or
    // `.pdata`. Dropping these is not a shortcut — it is what makes those two
    // relocation types unreachable, so the reader needs neither.
    //
    //   .idata  a DLL import descriptor. We build our own import table from the
    //           import map, so mingw's would be a second, conflicting one.
    //   .pdata  SEH unwind info, and .xdata its payload. Optional metadata;
    //           nothing we emit unwinds through it.
    BOOL (^skippable)(NSDictionary*) = ^BOOL(NSDictionary* s) {
      if ([s[@"chars"] unsignedIntValue] & PE_SCN_MEM_DISCARDABLE)
          return YES;
      NSString* n = s[@"name"];
      return [n hasPrefix:@".idata"] || [n hasPrefix:@".pdata"] ||
             [n hasPrefix:@".xdata"] || [n hasPrefix:@".debug"];
    };

    // A COFF object may hold MANY code sections — one per COMDAT function is
    // ordinary in a real libc. Taking only the first left the rest of the
    // member's code out of the image while still claiming its symbols.
    NSMutableData* textBlob = [NSMutableData data];
    NSMutableDictionary<NSNumber*, NSNumber*>* textOff = [NSMutableDictionary dictionary];
    NSUInteger textIdx = 0;
    for (NSUInteger i = 1; i < secs.count; i++)
        {
        if (!([secs[i][@"chars"] unsignedIntValue] & PE_SCN_CODE))
            continue;
        if (skippable(secs[i]))
            continue;
        while (textBlob.length & 15)
            {
            uint8_t z = 0;
            [textBlob appendBytes:&z length:1];
            }
        textOff[@(i)] = @(textBlob.length);
        if (!textIdx)
            textIdx = i;
        [textBlob appendBytes:b + [secs[i][@"raw"] unsignedLongLongValue]
                       length:[secs[i][@"size"] unsignedIntValue]];
        }
    if (!textIdx)
        return nil;
    NSData* text = textBlob;

    NSMutableData* data = [NSMutableData data];
    NSMutableDictionary<NSNumber*, NSNumber*>* blobOff = [NSMutableDictionary dictionary];
    // The constructors an object asks the program to run before main
    // (.CRT$XCU, 8-byte pointers): an xc module built without main.
    NSMutableData* init = [NSMutableData data];
    NSMutableDictionary<NSNumber*, NSNumber*>* initOff = [NSMutableDictionary dictionary];
    uint32_t dataAlign = 8; // the strictest alignment a data section asks for
    NSMutableSet<NSNumber*>* bssSects = [NSMutableSet set];   // uninitialised (.bss) sections
    for (NSUInteger i = 1; i < secs.count; i++)
        {
        if (textOff[@(i)])
            continue;
        uint32_t ch = [secs[i][@"chars"] unsignedIntValue];
        if (ch & PE_SCN_CODE)
            continue;
        if (skippable(secs[i]))
            continue;
        if ([secs[i][@"name"] isEqualToString:@".CRT$XCU"])
            {
            while (init.length & 7)
                {
                uint8_t z = 0;
                [init appendBytes:&z length:1];
                }
            initOff[@(i)] = @(init.length);
            [init appendBytes:b + [secs[i][@"raw"] unsignedLongLongValue]
                       length:[secs[i][@"size"] unsignedIntValue]];
            continue;
            }
        if (!(ch & (PE_SCN_INITIALIZED_DATA | PE_SCN_UNINIT_DATA)))
            continue;
        // The header's IMAGE_SCN_ALIGN field (bits 20-23, 2^(n-1) bytes).
        // gcc's .rdata asks for 32 and loads SSE constants from it with
        // aligned moves, which fault at an address that is only 8-aligned.
        uint32_t an = (ch >> 20) & 0xF;
        uint32_t al = an ? 1u << (an - 1) : 8;
        if (al < 8)
            al = 8;
        if (al > dataAlign)
            dataAlign = al;
        while (data.length & (al - 1))
            {
            uint8_t z = 0;
            [data appendBytes:&z length:1];
            }
        blobOff[@(i)] = @(data.length);
        uint32_t sz = [secs[i][@"size"] unsignedIntValue];
        if (ch & PE_SCN_UNINIT_DATA)
            {
            [data appendData:[NSMutableData dataWithLength:sz]];
            [bssSects addObject:@(i)];
            }
        else
            [data appendBytes:b + [secs[i][@"raw"] unsignedLongLongValue] length:sz];
        }

    NSMutableDictionary<NSString*, NSNumber*>* syms = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString*, NSNumber*>* dsyms = [NSMutableDictionary dictionary];
    NSMutableArray<NSString*>* symnames = [NSMutableArray array];
    NSMutableArray<NSDictionary*>* symdefs = [NSMutableArray array];
    for (uint32_t i = 0; i < nsym; i++)
        {
        uint64_t e = symOff + (uint64_t)i * SYM_SZ;
        NSString* n;
        if (r32(e) == 0)
            n = [NSString stringWithUTF8String:(const char*)(b + strOff + r32(e + 4))] ?: @"";
        else
            {
            char nb[9] = {0};
            memcpy(nb, b + e, 8);
            n = @(nb);
            }
        uint32_t val = r32(e + 8);
        int16_t sect = (int16_t)r16(e + 12);
        uint8_t cls = b[e + 16], naux = b[e + 17];
        BOOL ext = (cls == 2);
        int where = 0;
        uint64_t off = 0;
        if (sect > 0 && textOff[@(sect)])
            {
            where = 1;
            off = textOff[@(sect)].unsignedLongLongValue + val;
            }
        else if (sect > 0 && blobOff[@(sect)])
            {
            where = 2;
            off = blobOff[@(sect)].unsignedLongLongValue + val;
            }
        // A definition in .bss is a TENTATIVE one (win64 emits `i32 g;`
        // there): an initialised definition of the name beats it (#686).
        BOOL tentative = where == 2 && [bssSects containsObject:@(sect)];
        [symnames addObject:n];
        [symdefs addObject:@{@"ext" : @(ext), @"where" : @(where), @"off" : @(off),
                             @"tentative" : @(tentative)}];
        if (n.length && ext && where == 1)
            syms[n] = @(off);
        else if (n.length && ext && where == 2)
            dsyms[n] = @(off);
        // Auxiliary records occupy symbol-table slots and are indexed by
        // relocations, so they must be kept as placeholders, not skipped.
        for (uint8_t a = 0; a < naux; a++)
            {
            i++;
            [symnames addObject:@""];
            [symdefs addObject:@{@"ext" : @NO, @"where" : @0, @"off" : @0}];
            }
        }

    NSMutableArray<NSDictionary*>* relocs = [NSMutableArray array];
    NSMutableArray<NSDictionary*>* datarelocs = [NSMutableArray array];
    NSMutableArray<NSDictionary*>* initrelocs = [NSMutableArray array];
    for (NSUInteger i = 1; i < secs.count; i++)
        {
        uint32_t nrel = [secs[i][@"nrel"] unsignedIntValue];
        if (!nrel)
            continue;
        NSNumber* tOff = textOff[@(i)];
        BOOL toText = (tOff != nil);
        NSNumber* dOff = blobOff[@(i)];
        NSNumber* iOff = initOff[@(i)];
        if (!toText && !dOff && !iOff)
            continue; // a skipped section relocates nothing
        uint64_t rbase = [secs[i][@"rel"] unsignedLongLongValue];
        uint64_t sraw = [secs[i][@"raw"] unsignedLongLongValue];
        for (uint32_t r = 0; r < nrel; r++)
            {
            uint64_t e = rbase + (uint64_t)r * RELOC_SZ;
            uint32_t roff = r32(e);
            uint32_t rsym = r32(e + 4);
            uint16_t rt = r16(e + 8);
            int64_t addend;
            if (rt == REL_ADDR64)
                addend = (int64_t)r64(sraw + roff);
            else
                addend = (int32_t)r32(sraw + roff) - 4; // undo REL32's implied +4
            [(toText ? relocs : dOff ? datarelocs : initrelocs) addObject:
                                                @{@"off" : @(roff + (toText ? tOff.unsignedLongLongValue
                                                                     : dOff ? dOff.unsignedLongLongValue
                                                                            : iOff.unsignedLongLongValue)),
                                                  @"sym" : @(rsym),
                                                  @"type" : @(rt),
                                                  @"addend" : @(addend)}];
            }
        }
    return @{@"text" : text, @"data" : data, @"symbols" : syms, @"datasyms" : dsyms, @"symnames" : symnames, @"symdefs" : symdefs, @"relocs" : relocs, @"datarelocs" : datarelocs, @"dataAlign" : @(dataAlign), @"init" : init, @"initrelocs" : initrelocs};
    }

+ (nullable NSData*)executableFromText:(NSData*)textIn
                                  data:(NSData*)dataIn
                               symbols:(NSDictionary<NSString*, NSNumber*>*)symbols
                           dataSymbols:(NSSet<NSString*>*)dataSymbols
                                fixups:(NSArray<XAX86_64Fixup*>*)fixups
                           entrySymbol:(NSString*)entrySymbol
                               imports:(NSDictionary<NSString*, NSArray<NSString*>*>*)imports
                                 error:(NSError**)error
    {
    return [self imageFromText:textIn
                          data:dataIn
                       symbols:symbols
                   dataSymbols:dataSymbols
                        fixups:fixups
                   entrySymbol:entrySymbol
                       imports:imports
                       dllName:nil
                       exports:nil
                         iface:nil
                         error:error];
    }

+ (nullable NSData*)dllFromText:(NSData*)textIn
                           data:(NSData*)dataIn
                        symbols:(NSDictionary<NSString*, NSNumber*>*)symbols
                    dataSymbols:(NSSet<NSString*>*)dataSymbols
                         fixups:(NSArray<XAX86_64Fixup*>*)fixups
                    entrySymbol:(NSString*)entrySymbol
                        imports:(NSDictionary<NSString*, NSArray<NSString*>*>*)imports
                        dllName:(NSString*)dllName
                        exports:(NSSet<NSString*>*)exports
                          iface:(nullable NSData*)iface
                          error:(NSError**)error
    {
    return [self imageFromText:textIn
                          data:dataIn
                       symbols:symbols
                   dataSymbols:dataSymbols
                        fixups:fixups
                   entrySymbol:entrySymbol
                       imports:imports
                       dllName:dllName
                       exports:exports ?: [NSSet set]
                         iface:iface
                         error:error];
    }

// Byte order, as the loader's binary search over the name pointer table
// expects — not NSString's ordering.
static NSInteger byteOrder(id x, id y, void* ctx)
    {
    (void)ctx;
    int c = strcmp([x UTF8String], [y UTF8String]);
    return c < 0 ? NSOrderedAscending : (c > 0 ? NSOrderedDescending : NSOrderedSame);
    }

// The image writer behind both entry points. `dllName` nil means an executable,
// and every DLL-only piece below is then skipped, so an executable's bytes do
// not depend on any of it.
// The class tables' run (#34): the back end puts every vtable and itable of a
// module between `__xt_vtbl_lo` and `__xt_vtbl_hi`; a merged object's labels
// carry its tag (`__xt_vtbl_lo$o<n>`). The run is the span of them all, as
// data offsets; NO when the image has none. The image describes it in an
// `.xtvt` section of two RVAs (the run's start and end inside .data), which a
// checked build's vtable check reads. The port's Pe.vtblRun.
static BOOL peVtblRun(NSDictionary<NSString*, NSNumber*>* symbols, uint64_t* outLo, uint64_t* outHi)
    {
    NSString *lo = @"__xt_vtbl_lo", *hi = @"__xt_vtbl_hi";
    BOOL any = NO;
    uint64_t a = 0, b = 0;
    for (NSString* n in symbols)
        {
        NSString* h = nil;
        if ([n isEqualToString:lo])
            h = hi;
        else if ([n hasPrefix:[lo stringByAppendingString:@"$"]])
            h = [hi stringByAppendingString:[n substringFromIndex:lo.length]];
        else if ([n hasSuffix:[@"$" stringByAppendingString:lo]])
            h = [[n substringToIndex:n.length - lo.length] stringByAppendingString:hi];
        if (!h || !symbols[h])
            continue;
        uint64_t x = symbols[n].unsignedLongLongValue, y = symbols[h].unsignedLongLongValue;
        if (y <= x)
            continue;
        if (!any || x < a)
            a = x;
        if (!any || y > b)
            b = y;
        any = YES;
        }
    *outLo = a;
    *outHi = b;
    return any;
    }

+ (nullable NSData*)imageFromText:(NSData*)textIn
                             data:(NSData*)dataIn
                          symbols:(NSDictionary<NSString*, NSNumber*>*)symbols
                      dataSymbols:(NSSet<NSString*>*)dataSymbols
                           fixups:(NSArray<XAX86_64Fixup*>*)fixups
                      entrySymbol:(NSString*)entrySymbol
                          imports:(NSDictionary<NSString*, NSArray<NSString*>*>*)imports
                          dllName:(nullable NSString*)dllName
                          exports:(nullable NSSet<NSString*>*)exportSet
                            iface:(nullable NSData*)iface
                            error:(NSError**)error
    {
    BOOL isDll = (dllName != nil);
    // A DLL's preferred base sits above the executable's. It is only a
    // preference: the image carries base relocations and the loader moves it
    // when two DLLs want the same address.
    uint64_t imageBase = isDll ? PE_DLL_IMAGE_BASE : PE_IMAGE_BASE;
    NSNumber* entry = symbols[entrySymbol];
    if (!entry || [dataSymbols containsObject:entrySymbol])
        {
        if (error)
            *error = peErr(@"entry symbol '%@' is not defined in the text section", entrySymbol);
        return nil;
        }

    // ── 1. which imports does this program actually use? ──
    // Only emit descriptors for what is referenced: an unused DLL in the import
    // table is a load-time dependency the program does not need.
    // An entry `close=_close` binds the program's `close` to the DLL's export
    // `_close` (an import library's alias, from the map's third column): the
    // program refers to the first name, the import table names the second.
    NSMutableDictionary<NSString*, NSString*>* ownerOf = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString*, NSString*>* exportAs = [NSMutableDictionary dictionary];
    for (NSString* dll in imports)
        for (NSString* entry in imports[dll])
            {
            NSRange eq = [entry rangeOfString:@"="];
            NSString* sym = eq.location == NSNotFound ? entry : [entry substringToIndex:eq.location];
            ownerOf[sym] = dll;
            exportAs[sym] = eq.location == NSNotFound ? nil : [entry substringFromIndex:eq.location + 1];
            }

    NSMutableArray<NSString*>* dllOrder = [NSMutableArray array];
    NSMutableDictionary<NSString*, NSMutableArray<NSString*>*>* used = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString*, NSNumber*>* iatIndex = [NSMutableDictionary dictionary];
    NSMutableArray<NSString*>* stubSym = [NSMutableArray array]; // stub i → its symbol
    // One descriptor per DLL, matched case-INSENSITIVELY. Windows loads a DLL
    // once however it is spelled, and two descriptors for `kernel32.dll` and
    // `KERNEL32.dll` (which is what an imports map and a hand-written extern
    // between them produce) doubles the IAT for no gain.
    NSMutableDictionary<NSString*, NSString*>* canonDll = [NSMutableDictionary dictionary];
    // `__imp_X` is not a symbol in its own right — it is the ADDRESS OF X's IAT
    // slot, which is how a real toolchain's objects reference an import they
    // mean to call indirectly (`call [rip + __imp_X]`) or store. It therefore
    // needs X imported, but resolves to the slot rather than to a call stub, and
    // is legitimately a DATA reference — which is why the "function imports
    // only" rule below must not fire on it.
    NSString* (^impTarget)(NSString*) = ^NSString*(NSString* n) {
      return [n hasPrefix:@"__imp_"] ? [n substringFromIndex:6] : nil;
    };
    NSUInteger nImports = 0;
    for (XAX86_64Fixup* f in fixups)
        {
        NSString* viaImp = impTarget(f.symbol);
        NSString* want = viaImp ?: f.symbol;
        if (symbols[f.symbol] || iatIndex[want])
            continue;
        NSString* dll = ownerOf[want];
        if (!dll)
            {
            if (error)
                *error = peErr(@"undefined symbol '%@' — it is neither defined here "
                               @"nor listed as a DLL import",
                               f.symbol);
            return nil;
            }
        // A call reaches an import through its stub; a `lea` through its IAT
        // slot, and a data word through a pseudo-relocation (both below).
        // Nothing else can reach one.
        if (f.kind != XAX86FixupRel32 && f.kind != XAX86FixupPC32
            && f.kind != XAX86FixupAbs64 && !viaImp)
            {
            if (error)
                *error = peErr(@"'%@' is an undefined DATA symbol; only function "
                               @"imports are supported (a data import would need the "
                               @"referencing instruction rewritten to an indirection)",
                               f.symbol);
            return nil;
            }
        NSString* key = dll.lowercaseString;
        if (!canonDll[key])
            canonDll[key] = dll; // first spelling wins
        dll = canonDll[key];
        if (!used[dll])
            {
            used[dll] = [NSMutableArray array];
            [dllOrder addObject:dll];
            }
        [used[dll] addObject:want];
        iatIndex[want] = @(nImports++);
        [stubSym addObject:want];
        }

    // A symbol's IAT SLOT is not its stub index. The IAT is written per DLL with
    // a null terminator after each, so slot n of the whole array is not import
    // n — every symbol of the second DLL sits one slot further on than its
    // discovery order suggests. Indexing by the stub number was invisible while
    // programs imported a single DLL, and made the FIRST import of the second
    // DLL resolve to the first DLL's terminator: a `call` straight through a
    // null IAT entry, i.e. to address 0.
    NSMutableDictionary<NSString*, NSNumber*>* iatSlot = [NSMutableDictionary dictionary];
        {
        NSUInteger slot = 0;
        for (NSString* dll in dllOrder)
            {
            for (NSString* sym in used[dll])
                iatSlot[sym] = @(slot++);
            slot++; // this DLL's terminator
            }
        }

    // Data words naming an import: each is filled at startup from the import's
    // IAT slot by the stub in front of the entry point (pseudo-relocations).
    NSMutableArray<XAX86_64Fixup*>* pseudo = [NSMutableArray array];
    for (XAX86_64Fixup* f in fixups)
        if (f.kind == XAX86FixupAbs64 && !symbols[f.symbol] && !impTarget(f.symbol))
            [pseudo addObject:f];

    // ── 2. sizes, then addresses ──
    // Nothing below depends on an address, so the whole layout is fixed before a
    // byte is written.
    NSMutableData* text = [textIn mutableCopy];
    NSMutableData* data = [dataIn mutableCopy];
    NSUInteger thunkOff = text.length; // stubs append to .text
    // The pseudo-relocation stub: in a DLL `cmp edx, 1; jne entry` first (the
    // loader calls the entry again for every thread and at unload), then per
    // word `mov rax, [rip + slot]; add [rip + word], rax`, then `jmp entry`.
    uint64_t prStubOff = thunkOff + nImports * PE_THUNK_SZ;
    uint64_t prStubSz = pseudo.count ? (isDll ? 9 : 0) + pseudo.count * 14 + 5 : 0;
    uint64_t textLen = text.length + nImports * PE_THUNK_SZ + prStubSz;

    // .rdata holds the import machinery: descriptors, then per-DLL ILT and IAT
    // (two identical arrays — the loader overwrites the IAT), then the hint/name
    // entries, then the DLL name strings.
    NSUInteger nDesc = dllOrder.count + 1; // + the null terminator
    uint64_t descSz = nDesc * 20;
    uint64_t thunkArraySz = 0; // one ILT + one IAT per DLL
    for (NSString* dll in dllOrder)
        thunkArraySz += (used[dll].count + 1) * 8;
    uint64_t iltSz = thunkArraySz, iatSz = thunkArraySz;

    // A DLL's exports: every defined `.globl` name, in byte order. The
    // constructor-table bounds stay private, as they do in an ELF library.
    NSMutableArray<NSString*>* exportNames = [NSMutableArray array];
    if (isDll)
        for (NSString* n in [exportSet.allObjects sortedArrayUsingFunction:byteOrder context:NULL])
            if (symbols[n] && ![n isEqualToString:@"__xt_ctors_start"]
                && ![n isEqualToString:@"__xt_ctors_end"])
                [exportNames addObject:n];

    // Base relocations: every absolute data word whose target is in this image.
    // A word filled by a pseudo-relocation is not one — the IAT value it takes
    // is already the final address.
    NSMutableArray<NSNumber*>* relocOffs = [NSMutableArray array];
    if (isDll)
        {
        for (XAX86_64Fixup* f in fixups)
            if (f.kind == XAX86FixupAbs64 && (symbols[f.symbol] || impTarget(f.symbol)))
                [relocOffs addObject:@(f.offset)];
        [relocOffs sortUsingSelector:@selector(compare:)];
        }

    // -g: the DWARF the assembler recorded becomes five more sections, named
    // through the COFF string table (".debug_abbrev" does not fit in eight bytes).
    XTDwarfWriter* dwarf = isDll ? nil : [XTDwarfWriter pending];
    if (dwarf)
        [XTDwarfWriter setPending:nil];
    NSArray<NSString*>* dwarfOrder = @[ @"debug_line", @"debug_info", @"debug_abbrev", @"debug_str", @"debug_frame" ];
    uint64_t vtLo = 0, vtHi = 0;
    BOOL hasVtbl = data.length && peVtblRun(symbols, &vtLo, &vtHi);
    uint32_t nSect = (data.length ? 3 : 2) + (hasVtbl ? 1 : 0) + (isDll && iface.length ? 1 : 0)
                     + (relocOffs.count ? 1 : 0) + (dwarf ? (uint32_t)dwarfOrder.count : 0);
    uint64_t hdrSz = alignUp(0x40 + 0x40 + 4 + 20 + PE_OPT_HDR_SIZE + (uint64_t)nSect * PE_SECT_HDR_SIZE, PE_FILE_ALIGN);

    uint64_t textRVA = PE_SECT_ALIGN;
    uint64_t textRaw = hdrSz;
    uint64_t rdataRVA = alignUp(textRVA + textLen, PE_SECT_ALIGN);
    uint64_t rdataRaw = alignUp(textRaw + textLen, PE_FILE_ALIGN);
    uint64_t descRVA = rdataRVA;
    uint64_t iltRVA = descRVA + descSz;
    uint64_t iatRVA = iltRVA + iltSz;
    uint64_t namesRVA = iatRVA + iatSz;

    // Hint/name entries: u16 hint then the NUL-terminated name, 2-byte aligned.
    NSMutableDictionary<NSString*, NSNumber*>* nameRVA = [NSMutableDictionary dictionary];
    uint64_t cur = namesRVA;
    for (NSString* dll in dllOrder)
        for (NSString* sym in used[dll])
            {
            nameRVA[sym] = @(cur);
            NSString* name = exportAs[sym] ?: sym;
            cur = alignUp(cur + 2 + [name lengthOfBytesUsingEncoding:NSUTF8StringEncoding] + 1, 2);
            }
    NSMutableDictionary<NSString*, NSNumber*>* dllNameRVA = [NSMutableDictionary dictionary];
    for (NSString* dll in dllOrder)
        {
        dllNameRVA[dll] = @(cur);
        cur += [dll lengthOfBytesUsingEncoding:NSUTF8StringEncoding] + 1;
        }
    // The export directory follows, 4-aligned: the directory table, the address
    // table, the name pointer table, the ordinal table, the names, and the
    // DLL's own name. Address i and name i are the same symbol, so ordinal i is
    // simply i.
    uint64_t expRVA = 0, expEnd = 0, eatRVA = 0, nptRVA = 0, ordRVA = 0, expNamesRVA = 0,
             expDllNameRVA = 0;
    if (isDll)
        {
        expRVA = alignUp(cur, 4);
        eatRVA = expRVA + 40;
        nptRVA = eatRVA + exportNames.count * 4;
        ordRVA = nptRVA + exportNames.count * 4;
        expNamesRVA = ordRVA + exportNames.count * 2;
        uint64_t e = expNamesRVA;
        for (NSString* n in exportNames)
            e += [n lengthOfBytesUsingEncoding:NSUTF8StringEncoding] + 1;
        expDllNameRVA = e;
        expEnd = e + [dllName lengthOfBytesUsingEncoding:NSUTF8StringEncoding] + 1;
        cur = expEnd;
        }
    uint64_t rdataLen = cur - rdataRVA;

    uint64_t dataRVA = alignUp(rdataRVA + rdataLen, PE_SECT_ALIGN);
    uint64_t dataRaw = alignUp(rdataRaw + rdataLen, PE_FILE_ALIGN);

    uint64_t textAddr = imageBase + textRVA;
    uint64_t dataAddr = imageBase + dataRVA;
    uint64_t thunkAddr = textAddr + thunkOff;

    // ── 3. import stubs ──
    for (NSUInteger i = 0; i < nImports; i++)
        {
        uint64_t here = thunkAddr + i * PE_THUNK_SZ;
        uint64_t slot = iatSlot[stubSym[i]].unsignedLongLongValue;
        int64_t rel = (int64_t)(imageBase + iatRVA + slot * 8) - (int64_t)(here + PE_THUNK_SZ);
        p8(text, 0xFF);
        p8(text, 0x25); // jmp qword ptr [rip + disp32]
        p32(text, (uint32_t)(int32_t)rel);
        }

    // ── 3b. the pseudo-relocation stub ──
    uint64_t entryRVA = textRVA + entry.unsignedLongLongValue;
    if (pseudo.count)
        {
        void (^ripRel)(uint64_t) = ^(uint64_t targetRVA) {
          int64_t r = (int64_t)targetRVA - (int64_t)(textRVA + text.length + 4);
          p32(text, (uint32_t)(int32_t)r);
        };
        if (isDll)
            {
            p8(text, 0x83);
            p8(text, 0xFA);
            p8(text, 0x01); // cmp edx, 1   (DLL_PROCESS_ATTACH)
            p8(text, 0x0F);
            p8(text, 0x85); // jne entry
            ripRel(entryRVA);
            }
        for (XAX86_64Fixup* f in pseudo)
            {
            p8(text, 0x48);
            p8(text, 0x8B);
            p8(text, 0x05); // mov rax, [rip + slot]
            ripRel(iatRVA + iatSlot[f.symbol].unsignedLongLongValue * 8);
            p8(text, 0x48);
            p8(text, 0x01);
            p8(text, 0x05); // add [rip + word], rax
            ripRel(dataRVA + f.offset);
            }
        p8(text, 0xE9); // jmp entry
        ripRel(entryRVA);
        }

    // ── 4. resolve fixups ──
    uint8_t *tp = text.mutableBytes, *dp = data.mutableBytes;
    for (XAX86_64Fixup* f in fixups)
        {
        NSNumber* off = symbols[f.symbol];
        NSString* viaImp = impTarget(f.symbol);
        uint64_t target;
        if (off)
            target = ([dataSymbols containsObject:f.symbol] ? dataAddr : textAddr) + off.unsignedLongLongValue;
        else if (viaImp)
            target = imageBase + iatRVA + iatSlot[viaImp].unsignedLongLongValue * 8;
        else if (f.kind == XAX86FixupAbs64)
            {
            // A pseudo-relocation: the word holds the addend until the stub
            // adds the import's address to it.
            if (f.offset + 8 > data.length)
                {
                if (error)
                    *error = peErr(@"abs64 fixup for '%@' past end of data", f.symbol);
                return nil;
                }
            for (int i = 0; i < 8; i++)
                dp[f.offset + i] = (uint8_t)((uint64_t)f.addend >> (8 * i));
            continue;
            }
        else if (f.kind == XAX86FixupPC32)
            {
            // `lea reg, [rip + import]` becomes `mov reg, [rip + slot]`: REX.W,
            // 8D → 8B, and a ModRM of [rip + disp32]. Anything else would need
            // a longer instruction.
            BOOL isLea = f.offset >= 3 && f.offset + 4 <= text.length
                         && (tp[f.offset - 3] & 0xF8) == 0x48 && tp[f.offset - 2] == 0x8D
                         && (tp[f.offset - 1] & 0xC7) == 0x05 && f.addend == -4;
            if (!isLea)
                {
                if (error)
                    *error = peErr(@"'%@' is an imported symbol reached by an instruction "
                                   @"other than `lea` (only a `lea` can be rewritten to "
                                   @"load the address from the import table)",
                                   f.symbol);
                return nil;
                }
            tp[f.offset - 2] = 0x8B;
            target = imageBase + iatRVA + iatSlot[f.symbol].unsignedLongLongValue * 8;
            }
        else
            target = thunkAddr + iatIndex[f.symbol].unsignedIntegerValue * PE_THUNK_SZ;

        if (f.kind == XAX86FixupAbs64)
            {
            if (f.offset + 8 > data.length)
                {
                if (error)
                    *error = peErr(@"abs64 fixup for '%@' past end of data", f.symbol);
                return nil;
                }
            uint64_t v = target + (uint64_t)f.addend;
            for (int i = 0; i < 8; i++)
                dp[f.offset + i] = (uint8_t)(v >> (8 * i));
            continue;
            }
        // A slot in data holding the distance from itself to the target (a C
        // switch's jump table). Relative, so a DLL needs no base relocation.
        if (f.kind == XAX86FixupPC32Data)
            {
            if (f.offset + 4 > data.length)
                {
                if (error)
                    *error = peErr(@"pc32 fixup for '%@' past end of data", f.symbol);
                return nil;
                }
            int64_t drel = (int64_t)target - (int64_t)(dataAddr + f.offset) + f.addend;
            for (int i = 0; i < 4; i++)
                dp[f.offset + i] = (uint8_t)((uint64_t)drel >> (8 * i));
            continue;
            }
        if (f.offset + 4 > text.length)
            {
            if (error)
                *error = peErr(@"pc32 fixup for '%@' past end of text", f.symbol);
            return nil;
            }
        int64_t rel = (int64_t)target - (int64_t)(textAddr + f.offset) + f.addend;
        if (rel < INT32_MIN || rel > INT32_MAX)
            {
            if (error)
                *error = peErr(@"'%@' is %lld bytes away — out of rel32 range",
                               f.symbol, (long long)rel);
            return nil;
            }
        for (int i = 0; i < 4; i++)
            tp[f.offset + i] = (uint8_t)((uint64_t)rel >> (8 * i));
        }
    // An abs64 in .data holds a full VA, which is only correct if the image
    // really loads at ImageBase. An executable keeps DYNAMIC_BASE off so the
    // loader honours it; a DLL carries a base relocation for each such word.

    // Measure the file size AFTER patching: a vtable slot that held a symbolic
    // .quad was zero until the abs64 fixup above wrote its VA. Measuring before
    // would count it as a trailing zero, drop it from the file, and the slot
    // would read back null — a virtual call straight to address 0.
    uint64_t dataFileSz = rawSizeOf(data);

    // The DLL-only sections after .data: the interface, then the relocations.
    uint64_t afterRVA = data.length ? dataRVA + data.length : rdataRVA + rdataLen;
    uint64_t afterRaw = data.length ? dataRaw + alignUp(dataFileSz, PE_FILE_ALIGN)
                                    : rdataRaw + alignUp(rdataLen, PE_FILE_ALIGN);
    // The class tables' run (#34), right after .data.
    uint64_t vtRVA = 0, vtRaw = 0;
    if (hasVtbl)
        {
        vtRVA = alignUp(afterRVA, PE_SECT_ALIGN);
        vtRaw = afterRaw;
        afterRVA = vtRVA + 8;
        afterRaw = vtRaw + alignUp(8, PE_FILE_ALIGN);
        }
    BOOL hasIface = isDll && iface.length;
    uint64_t ifaceRVA = 0, ifaceRaw = 0;
    if (hasIface)
        {
        ifaceRVA = alignUp(afterRVA, PE_SECT_ALIGN);
        ifaceRaw = afterRaw;
        afterRVA = ifaceRVA + iface.length;
        afterRaw = ifaceRaw + alignUp(iface.length, PE_FILE_ALIGN);
        }
    // One block per 4 KB page: {page RVA, block size}, then a u16 per word —
    // type 10 (DIR64) in the top four bits, the offset in the page below —
    // padded to a multiple of four with an absolute (type 0) entry.
    NSMutableData* reloc = [NSMutableData data];
    for (NSUInteger i = 0; i < relocOffs.count;)
        {
        uint64_t page = (dataRVA + relocOffs[i].unsignedLongLongValue) & ~0xFFFull;
        NSUInteger j = i;
        while (j < relocOffs.count
               && ((dataRVA + relocOffs[j].unsignedLongLongValue) & ~0xFFFull) == page)
            j++;
        NSUInteger n = j - i;
        p32(reloc, (uint32_t)page);
        p32(reloc, (uint32_t)(8 + (n + (n & 1)) * 2));
        for (NSUInteger k = i; k < j; k++)
            p16(reloc, (uint16_t)(0xA000 | ((dataRVA + relocOffs[k].unsignedLongLongValue) & 0xFFF)));
        if (n & 1)
            p16(reloc, 0);
        i = j;
        }
    uint64_t relocRVA = 0, relocRaw = 0;
    if (reloc.length)
        {
        relocRVA = alignUp(afterRVA, PE_SECT_ALIGN);
        relocRaw = afterRaw;
        afterRVA = relocRVA + reloc.length;
        afterRaw = relocRaw + alignUp(reloc.length, PE_FILE_ALIGN);
        }

    // The symbol table: every function and data symbol, so a debugger and a
    // crash report name what they show. With -g, also the debug sections, laid
    // out after everything the loader maps; their long names live in the
    // string table that follows the symbols.
    NSMutableData* coffStr = [NSMutableData data];
    uint32_t (^coffName)(NSString*) = ^uint32_t(NSString* n) {
      uint32_t at = 4 + (uint32_t)coffStr.length;
      [coffStr appendData:[n dataUsingEncoding:NSUTF8StringEncoding]];
      [coffStr appendBytes:"" length:1];
      return at;
    };
    NSDictionary<NSString*, NSData*>* dwarfSecs = nil;
    NSMutableArray<NSNumber*>* dwarfRVA = [NSMutableArray array];
    NSMutableArray<NSNumber*>* dwarfRaw = [NSMutableArray array];
    NSMutableArray<NSNumber*>* dwarfNameOff = [NSMutableArray array];
    if (dwarf)
        {
        NSMutableDictionary<NSString*, NSNumber*>* fns = [NSMutableDictionary dictionary];
        for (NSString* nm in symbols)
            if (![nm hasPrefix:@"."] && ![dataSymbols containsObject:nm])
                fns[nm] = symbols[nm];
        dwarfSecs = [dwarf sectionsForTextAddress:imageBase + textRVA
                                         textSize:textLen
                                        functions:fns
                                    minInsnLength:1
                                    frameRegister:6];
        for (NSString* k in dwarfOrder)
            {
            uint64_t rva = alignUp(afterRVA, PE_SECT_ALIGN);
            [dwarfRVA addObject:@(rva)];
            [dwarfRaw addObject:@(afterRaw)];
            [dwarfNameOff addObject:@(coffName([@"." stringByAppendingString:k]))];
            afterRVA = rva + dwarfSecs[k].length;
            afterRaw += alignUp(dwarfSecs[k].length, PE_FILE_ALIGN);
            }
        }
    NSMutableData* coffSyms = [NSMutableData data];
    uint32_t nCoffSyms = 0;
    for (NSString* nm in [symbols.allKeys sortedArrayUsingSelector:@selector(compare:)])
        {
        BOOL inData = [dataSymbols containsObject:nm];
        if ([nm hasPrefix:@"."] || (inData && !data.length))
            continue;
        NSData* nb = [nm dataUsingEncoding:NSUTF8StringEncoding];
        if (nb.length <= 8)
            {
            [coffSyms appendData:nb];
            for (NSUInteger i = nb.length; i < 8; i++)
                p8(coffSyms, 0);
            }
        else
            {
            p32(coffSyms, 0);
            p32(coffSyms, coffName(nm));
            }
        p32(coffSyms, symbols[nm].unsignedIntValue);
        p16(coffSyms, inData ? 3 : 1); // .data is the third section when present
        p16(coffSyms, inData ? 0 : 0x20); // DT_FUNCTION
        p8(coffSyms, 2);                  // IMAGE_SYM_CLASS_EXTERNAL
        p8(coffSyms, 0);
        nCoffSyms++;
        }
    uint64_t symTabRaw = afterRaw;

    // ── 5. the file ──
    NSMutableData* out = [NSMutableData data];
    // DOS header. Windows does not care about the stub, but it must be present
    // and e_lfanew must point at the PE signature.
    p8(out, 'M');
    p8(out, 'Z');
    for (int i = 2; i < 0x3C; i++)
        p8(out, 0);
    // e_lfanew points PAST the stub, which occupies 0x40..0x7F. Pointing it at
    // 0x40 puts the stub where the PE header is claimed to be, and the loader
    // spins on the garbage it finds.
    p32(out, 0x80);
    // A stub that prints the usual message if run under DOS.
    const uint8_t stub[] = {
        0x0E, 0x1F, 0xBA, 0x0E, 0x00, 0xB4, 0x09, 0xCD, 0x21, 0xB8, 0x01, 0x4C, 0xCD, 0x21,
        'T', 'h', 'i', 's', ' ', 'p', 'r', 'o', 'g', 'r', 'a', 'm', ' ', 'c', 'a', 'n', 'n', 'o', 't',
        ' ', 'b', 'e', ' ', 'r', 'u', 'n', ' ', 'i', 'n', ' ', 'D', 'O', 'S', ' ', 'm', 'o', 'd', 'e', '.',
        '\r', '\r', '\n', '$'};
    [out appendBytes:stub length:sizeof stub];
    while (out.length < 0x80)
        p8(out, 0);

    p32(out, 0x00004550); // "PE\0\0"
    p16(out, PE_MACHINE_AMD64);
    p16(out, (uint16_t)nSect);
    p32(out, 0); // TimeDateStamp — 0 keeps the output reproducible
    p32(out, nCoffSyms ? (uint32_t)symTabRaw : 0); // PointerToSymbolTable
    p32(out, nCoffSyms); // NumberOfSymbols
    p16(out, PE_OPT_HDR_SIZE);
    p16(out, PE_CHAR_EXECUTABLE | PE_CHAR_LARGE_ADDRESS | (isDll ? PE_CHAR_DLL : 0));

    // Optional header (PE32+).
    p16(out, PE_MAGIC_PE32PLUS);
    p8(out, 14);
    p8(out, 0);                                          // linker version
    p32(out, (uint32_t)alignUp(textLen, PE_FILE_ALIGN)); // SizeOfCode
    p32(out, (uint32_t)alignUp(rdataLen + dataFileSz + (hasVtbl ? 8 : 0) + (hasIface ? iface.length : 0) + reloc.length,
                               PE_FILE_ALIGN));
    p32(out, 0);                                                 // SizeOfUninitializedData
    p32(out, (uint32_t)(pseudo.count ? textRVA + prStubOff : entryRVA)); // AddressOfEntryPoint
    p32(out, (uint32_t)textRVA);                                 // BaseOfCode
    p64(out, imageBase);
    p32(out, PE_SECT_ALIGN);
    p32(out, PE_FILE_ALIGN);
    p16(out, 6);
    p16(out, 0); // OS version 6.0
    p16(out, 0);
    p16(out, 0); // image version
    p16(out, 6);
    p16(out, 0); // subsystem version 6.0
    p32(out, 0); // Win32VersionValue
    uint64_t sizeOfImage = alignUp(afterRVA, PE_SECT_ALIGN);
    p32(out, (uint32_t)sizeOfImage);
    p32(out, (uint32_t)hdrSz);
    p32(out, 0); // CheckSum — only drivers and boot-time DLLs need one
    p16(out, PE_SUBSYSTEM_CUI);
    // An executable leaves DYNAMIC_BASE off, so the loader honours ImageBase. A
    // DLL is relocatable (DYNAMIC_BASE, with HIGH_ENTROPY_VA and NX_COMPAT).
    p16(out, isDll ? PE_DLLCHAR_DLL : 0);
    p64(out, 0x100000);
    p64(out, 0x1000); // stack reserve / commit
    p64(out, 0x100000);
    p64(out, 0x1000); // heap  reserve / commit
    p32(out, 0);      // LoaderFlags
    p32(out, PE_NUM_DIRECTORIES);
    for (int i = 0; i < PE_NUM_DIRECTORIES; i++)
        {
        if (i == PE_DIR_EXPORT && isDll)
            {
            p32(out, (uint32_t)expRVA);
            p32(out, (uint32_t)(expEnd - expRVA));
            }
        else if (i == PE_DIR_IMPORT && nImports)
            {
            p32(out, (uint32_t)descRVA);
            p32(out, (uint32_t)descSz);
            }
        else if (i == PE_DIR_BASERELOC && reloc.length)
            {
            p32(out, (uint32_t)relocRVA);
            p32(out, (uint32_t)reloc.length);
            }
        else if (i == PE_DIR_IAT && nImports)
            {
            p32(out, (uint32_t)iatRVA);
            p32(out, (uint32_t)iatSz);
            }
        else
            {
            p32(out, 0);
            p32(out, 0);
            }
        }

    // Section headers.
    void (^sect)(const char*, uint64_t, uint64_t, uint64_t, uint64_t, uint32_t) =
        ^(const char* nm, uint64_t vsize, uint64_t rva, uint64_t rawsz, uint64_t rawptr, uint32_t chars) {
          for (int i = 0; i < 8; i++)
              p8(out, (uint8_t)(nm[i] ? nm[i] : 0));
          p32(out, (uint32_t)vsize);
          p32(out, (uint32_t)rva);
          p32(out, (uint32_t)alignUp(rawsz, PE_FILE_ALIGN));
          p32(out, (uint32_t)rawptr);
          p32(out, 0);
          p32(out, 0);
          p16(out, 0);
          p16(out, 0);
          p32(out, chars);
        };
    sect(".text\0\0\0", textLen, textRVA, textLen, textRaw,
         PE_SCN_CODE | PE_SCN_MEM_EXECUTE | PE_SCN_MEM_READ);
    sect(".rdata\0\0", rdataLen, rdataRVA, rdataLen, rdataRaw,
         PE_SCN_INITIALIZED_DATA | PE_SCN_MEM_READ);
    if (data.length)
        sect(".data\0\0\0", data.length, dataRVA, dataFileSz, dataRaw,
             PE_SCN_INITIALIZED_DATA | PE_SCN_MEM_READ | PE_SCN_MEM_WRITE);
    if (hasVtbl)
        sect(".xtvt\0\0\0", 8, vtRVA, 8, vtRaw, PE_SCN_INITIALIZED_DATA | PE_SCN_MEM_READ);
    // The interface is read out of the FILE by a compiler, never by the program,
    // so the loader may discard it.
    if (hasIface)
        sect("xtciface", iface.length, ifaceRVA, iface.length, ifaceRaw,
             PE_SCN_INITIALIZED_DATA | PE_SCN_MEM_READ | PE_SCN_MEM_DISCARDABLE);
    if (reloc.length)
        sect(".reloc\0\0", reloc.length, relocRVA, reloc.length, relocRaw,
             PE_SCN_INITIALIZED_DATA | PE_SCN_MEM_READ | PE_SCN_MEM_DISCARDABLE);
    for (NSUInteger di = 0; dwarf && di < dwarfOrder.count; di++)
        {
        char nm[9] = {0};
        snprintf(nm, sizeof nm, "/%u", dwarfNameOff[di].unsignedIntValue);
        sect(nm, dwarfSecs[dwarfOrder[di]].length, dwarfRVA[di].unsignedLongLongValue,
             dwarfSecs[dwarfOrder[di]].length, dwarfRaw[di].unsignedLongLongValue,
             PE_SCN_INITIALIZED_DATA | PE_SCN_MEM_READ | PE_SCN_MEM_DISCARDABLE);
        }

    while (out.length < textRaw)
        p8(out, 0);
    [out appendData:text];

    while (out.length < rdataRaw)
        p8(out, 0);
    // Import Directory Table, then the null terminator.
    uint64_t iltCur = iltRVA, iatCur = iatRVA;
    for (NSString* dll in dllOrder)
        {
        p32(out, (uint32_t)iltCur); // OriginalFirstThunk (ILT)
        p32(out, 0);
        p32(out, 0);                                // TimeDateStamp, ForwarderChain
        p32(out, dllNameRVA[dll].unsignedIntValue); // Name
        p32(out, (uint32_t)iatCur);                 // FirstThunk (IAT)
        iltCur += (used[dll].count + 1) * 8;
        iatCur += (used[dll].count + 1) * 8;
        }
    for (int i = 0; i < 5; i++)
        p32(out, 0); // null descriptor

    // ILT and IAT are identical on disk; the loader replaces the IAT in memory.
    for (int pass = 0; pass < 2; pass++)
        for (NSString* dll in dllOrder)
            {
            for (NSString* sym in used[dll])
                p64(out, nameRVA[sym].unsignedLongLongValue);
            p64(out, 0); // terminator
            }

    for (NSString* dll in dllOrder)
        for (NSString* sym in used[dll])
            {
            p16(out, 0); // hint — 0 means "search by name"
            [out appendData:[(exportAs[sym] ?: sym) dataUsingEncoding:NSUTF8StringEncoding]];
            p8(out, 0);
            if (out.length & 1)
                p8(out, 0); // entries are 2-byte aligned
            }
    for (NSString* dll in dllOrder)
        {
        [out appendData:[dll dataUsingEncoding:NSUTF8StringEncoding]];
        p8(out, 0);
        }

    if (isDll)
        {
        while (out.length < rdataRaw + (expRVA - rdataRVA))
            p8(out, 0);
        // Export Directory Table.
        p32(out, 0); // ExportFlags
        p32(out, 0); // TimeDateStamp
        p16(out, 0);
        p16(out, 0); // version
        p32(out, (uint32_t)expDllNameRVA);
        p32(out, 1); // OrdinalBase
        p32(out, (uint32_t)exportNames.count);
        p32(out, (uint32_t)exportNames.count);
        p32(out, (uint32_t)eatRVA);
        p32(out, (uint32_t)nptRVA);
        p32(out, (uint32_t)ordRVA);
        for (NSString* n in exportNames)
            p32(out, (uint32_t)(([dataSymbols containsObject:n] ? dataRVA : textRVA)
                                + symbols[n].unsignedLongLongValue));
        uint64_t nm = expNamesRVA;
        for (NSString* n in exportNames)
            {
            p32(out, (uint32_t)nm);
            nm += [n lengthOfBytesUsingEncoding:NSUTF8StringEncoding] + 1;
            }
        for (NSUInteger i = 0; i < exportNames.count; i++)
            p16(out, (uint16_t)i);
        for (NSString* n in exportNames)
            {
            [out appendData:[n dataUsingEncoding:NSUTF8StringEncoding]];
            p8(out, 0);
            }
        [out appendData:[dllName dataUsingEncoding:NSUTF8StringEncoding]];
        p8(out, 0);
        }

    if (data.length)
        {
        while (out.length < dataRaw)
            p8(out, 0);
        [out appendData:[data subdataWithRange:NSMakeRange(0, (NSUInteger)dataFileSz)]];
        }
    if (hasVtbl)
        {
        while (out.length < vtRaw)
            p8(out, 0);
        p32(out, (uint32_t)(dataRVA + vtLo));
        p32(out, (uint32_t)(dataRVA + vtHi));
        }
    if (hasIface)
        {
        while (out.length < ifaceRaw)
            p8(out, 0);
        [out appendData:iface];
        }
    if (reloc.length)
        {
        while (out.length < relocRaw)
            p8(out, 0);
        [out appendData:reloc];
        }
    for (NSUInteger di = 0; dwarf && di < dwarfOrder.count; di++)
        {
        while (out.length < dwarfRaw[di].unsignedLongLongValue)
            p8(out, 0);
        [out appendData:dwarfSecs[dwarfOrder[di]]];
        }
    // Every section's raw data is FileAlignment-padded; a short final section
    // makes some loaders reject the image.
    while (out.length % PE_FILE_ALIGN)
        p8(out, 0);
    if (nCoffSyms)
        {
        while (out.length < symTabRaw)
            p8(out, 0);
        [out appendData:coffSyms];
        p32(out, 4 + (uint32_t)coffStr.length);
        [out appendData:coffStr];
        }
    return out;
    }

// ── reading a DLL's export names ──────────────────────────────────────────
// The client side of a DLL link. The export directory's name pointer table is
// all a linker needs: which names the DLL provides. Walked through the section
// table because the directory is given as an RVA, not a file offset.
+ (nullable NSString*)exportedNameOfDLL:(NSString*)path
    {
    NSData* d = [NSData dataWithContentsOfFile:path];
    if (!d)
        return nil;
    const uint8_t* b = d.bytes;
    NSUInteger n = d.length;
    uint32_t (^r32)(uint64_t) = ^uint32_t(uint64_t o) {
      return o + 4 <= n ? (uint32_t)(b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | ((uint32_t)b[o + 3] << 24)) : 0;
    };
    uint16_t (^r16)(uint64_t) = ^uint16_t(uint64_t o) {
      return o + 2 <= n ? (uint16_t)(b[o] | (b[o + 1] << 8)) : 0;
    };
    if (n < 0x40 || b[0] != 'M' || b[1] != 'Z')
        return nil;
    uint32_t pe = r32(0x3C);
    if (r32(pe) != 0x00004550 || r16(pe + 24) != PE_MAGIC_PE32PLUS)
        return nil;
    uint16_t nsect = r16(pe + 6);
    uint64_t opt = pe + 24;
    uint64_t secTab = opt + r16(pe + 20);
    uint32_t expRVA = r32(opt + 112);
    if (!expRVA)
        return nil;
    int64_t (^fileOff)(uint32_t) = ^int64_t(uint32_t rva) {
      for (uint16_t i = 0; i < nsect; i++)
          {
          uint64_t s = secTab + (uint64_t)i * PE_SECT_HDR_SIZE;
          uint32_t va = r32(s + 12), vsz = r32(s + 8), raw = r32(s + 20);
          if (rva >= va && rva < va + vsz)
              return (int64_t)raw + (rva - va);
          }
      return -1;
    };
    int64_t e = fileOff(expRVA);
    if (e < 0 || !r32(e + 12))
        return nil;
    int64_t s = fileOff(r32(e + 12));
    if (s < 0)
        return nil;
    uint64_t k = s;
    while (k < n && b[k])
        k++;
    return k > (uint64_t)s ? [[NSString alloc] initWithBytes:b + s length:k - s encoding:NSUTF8StringEncoding] : nil;
    }

+ (nullable NSArray<NSString*>*)exportNamesOfDLL:(NSString*)path
    {
    NSData* d = [NSData dataWithContentsOfFile:path];
    if (!d)
        return nil;
    const uint8_t* b = d.bytes;
    NSUInteger n = d.length;
    uint32_t (^r32)(uint64_t) = ^uint32_t(uint64_t o) {
      return o + 4 <= n ? (uint32_t)(b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | ((uint32_t)b[o + 3] << 24)) : 0;
    };
    uint16_t (^r16)(uint64_t) = ^uint16_t(uint64_t o) {
      return o + 2 <= n ? (uint16_t)(b[o] | (b[o + 1] << 8)) : 0;
    };
    if (n < 0x40 || b[0] != 'M' || b[1] != 'Z')
        return nil;
    uint32_t pe = r32(0x3C);
    if (r32(pe) != 0x00004550 || r16(pe + 24) != PE_MAGIC_PE32PLUS)
        return nil;
    uint16_t nsect = r16(pe + 6);
    uint64_t opt = pe + 24;
    uint64_t secTab = opt + r16(pe + 20);
    uint32_t expRVA = r32(opt + 112); // data directory 0 in a PE32+ header
    if (!expRVA)
        return nil;
    int64_t (^fileOff)(uint32_t) = ^int64_t(uint32_t rva) {
      for (uint16_t i = 0; i < nsect; i++)
          {
          uint64_t s = secTab + (uint64_t)i * PE_SECT_HDR_SIZE;
          uint32_t va = r32(s + 12), vsz = r32(s + 8), raw = r32(s + 20);
          if (rva >= va && rva < va + vsz)
              return (int64_t)raw + (rva - va);
          }
      return -1;
    };
    int64_t e = fileOff(expRVA);
    if (e < 0)
        return nil;
    uint32_t nNames = r32(e + 24);
    int64_t npt = fileOff(r32(e + 32));
    if (npt < 0)
        return nil;
    NSMutableArray<NSString*>* out = [NSMutableArray array];
    for (uint32_t i = 0; i < nNames; i++)
        {
        int64_t s = fileOff(r32(npt + 4ull * i));
        if (s < 0)
            return nil;
        uint64_t k = s;
        while (k < n && b[k])
            k++;
        [out addObject:[[NSString alloc] initWithBytes:b + s length:k - s encoding:NSUTF8StringEncoding] ?: @""];
        }
    return out;
    }

@end
