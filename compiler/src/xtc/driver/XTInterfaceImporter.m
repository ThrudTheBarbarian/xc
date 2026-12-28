#import "XTInterfaceImporter.h"
#import "XTDiagnosticEngine.h"
#import "XTASTNode.h"
#import "XTDeclNodes.h"
#import "XTType.h"
#import "XTPointerType.h"
#import "XTTypeTable.h"
#import "XTFunctionType.h"
#import "XTStructType.h"
#import "XTArrayType.h"
#import "XTEnumType.h"
#import "XTSourceLocation.h"

// Depth of pointer types being read (typeFromString:): a name met behind one
// is an opaque class, not an unresolved type.
static NSUInteger sUnderPointer = 0;
// The standard-library files a library provides that the unit imports
// (#1674), for every interface read after.
static NSSet<NSString*>* sRequestedStd = nil;
static NSMutableSet<NSString*>* sHiddenFiles;   // the standard-library files a library hides from this pass (#1823)
// The standard-library files a library imported before this one provides
// (#1810). As the port's _providedBefore.
static NSMutableSet<NSString*>* sProvidedBefore = nil;
// …as each library first saw it, by its interface text: the passes that read
// a library (its notes, its slots, its declarations) each ask, and must all
// get its own answer. As the port's _beforeByIface.
static NSMutableDictionary<NSString*, NSSet<NSString*>*>* sBeforeByIface = nil;

@implementation XTInterfaceImporter

// A record's "access" (#943): an interface written before access levels has
// none, and its members are public. As the port.
+ (NSUInteger)accessOf:(NSDictionary*)r
    {
    NSString* a = r[@"access"];
    if (![a isKindOfClass:[NSString class]])
        return XTAccessNone;
    if ([a isEqualToString:@"internal"])
        return XTAccessInternal;
    if ([a isEqualToString:@"protected"])
        return XTAccessProtected;
    if ([a isEqualToString:@"private"])
        return XTAccessPrivate;
    return XTAccessNone;
    }

#pragma mark - ELF section extraction

// Pull the bytes of a named section out of an ELF object (32- or 64-bit, the only
// two the toolchain emits). Minimal parse: header → section table → .shstrtab →
// match by name. Returns nil if absent or malformed. Little-endian (arm/x86).
+ (nullable NSData*)section:(NSString*)want fromELF:(NSData*)d
    {
    const uint8_t* b = d.bytes;
    NSUInteger n = d.length;
    if (n < 64 || b[0] != 0x7f || b[1] != 'E' || b[2] != 'L' || b[3] != 'F')
        return nil;
    BOOL is64 = (b[4] == 2);
    uint16_t (^u16)(NSUInteger) = ^uint16_t(NSUInteger o) {
      return o + 2 <= n ? (uint16_t)(b[o] | (b[o + 1] << 8)) : 0;
    };
    uint32_t (^u32)(NSUInteger) = ^uint32_t(NSUInteger o) {
      return o + 4 <= n ? (uint32_t)(b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | ((uint32_t)b[o + 3] << 24)) : 0;
    };
    uint64_t (^u64)(NSUInteger) = ^uint64_t(NSUInteger o) {
      return (uint64_t)u32(o) | ((uint64_t)u32(o + 4) << 32);
    };

    uint64_t shoff = is64 ? u64(0x28) : u32(0x20);
    NSUInteger eShent = is64 ? 0x3a : 0x2e;
    uint16_t shentsize = u16(eShent), shnum = u16(eShent + 2), shstrndx = u16(eShent + 4);
    if (shoff == 0 || shnum == 0 || shoff + (uint64_t)shentsize * shnum > n)
        return nil;

    // Section record field offsets (sh_name@0 always; sh_offset/sh_size differ).
    uint64_t (^shOff)(NSUInteger) = ^uint64_t(NSUInteger rec) {
      return is64 ? u64(rec + 0x18) : u32(rec + 0x10);
    };
    uint64_t (^shSize)(NSUInteger) = ^uint64_t(NSUInteger rec) {
      return is64 ? u64(rec + 0x20) : u32(rec + 0x14);
    };

    if (shstrndx >= shnum)
        return nil;
    NSUInteger strRec = (NSUInteger)(shoff + (uint64_t)shstrndx * shentsize);
    uint64_t strOff = shOff(strRec), strSize = shSize(strRec);
    if (strOff + strSize > n)
        return nil;

    for (uint16_t i = 0; i < shnum; i++)
        {
        NSUInteger rec = (NSUInteger)(shoff + (uint64_t)i * shentsize);
        uint32_t nameIdx = u32(rec);
        if (strOff + nameIdx >= n)
            continue;
        const char* nm = (const char*)(b + strOff + nameIdx);
        if (strncmp(nm, want.UTF8String, want.length + 1) != 0)
            continue;
        uint64_t off = shOff(rec), size = shSize(rec);
        if (off + size > n)
            return nil;
        return [d subdataWithRange:NSMakeRange((NSUInteger)off, (NSUInteger)size)];
        }
    return nil;
    }

#pragma mark - Mach-O section extraction

// Pull the bytes of a `SEGMENT,SECTION` out of a 64-bit Mach-O (macOS .dylib).
// The section name is capped at 16 chars, so a `.dylib` carries the interface in
// `__XTC,__iface` (vs the ELF `.xtc.iface`). Minimal parse mirroring the DWARF
// reader's segment/section walk. Little-endian only (arm64/x86-64 hosts).
+ (nullable NSData*)section:(const char*)wantSect
                    segment:(const char*)wantSeg
                  fromMachO:(NSData*)d
    {
    const uint8_t* b = d.bytes;
    NSUInteger n = d.length;
    if (n < 32)
        return nil;
    uint32_t magic = (uint32_t)(b[0] | (b[1] << 8) | (b[2] << 16) | ((uint32_t)b[3] << 24));
    if (magic != 0xFEEDFACFU)
        return nil; // MH_MAGIC_64 only
    uint32_t (^u32)(NSUInteger) = ^uint32_t(NSUInteger o) {
      return o + 4 <= n ? (uint32_t)(b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | ((uint32_t)b[o + 3] << 24)) : 0;
    };
    uint64_t (^u64)(NSUInteger) = ^uint64_t(NSUInteger o) {
      return (uint64_t)u32(o) | ((uint64_t)u32(o + 4) << 32);
    };

    uint32_t ncmds = u32(16);
    uint64_t lcOff = 32; // load commands follow the 32-byte header
    for (uint32_t i = 0; i < ncmds && lcOff + 8 <= n; i++)
        {
        uint32_t cmd = u32((NSUInteger)lcOff), cmdsize = u32((NSUInteger)lcOff + 4);
        if (cmdsize < 8 || lcOff + cmdsize > n)
            break;
        // LC_SEGMENT_64
        if (cmd == 0x19)
            {
            // nsects sits after segname(16) + 4×u64 + 2×u32 from the cmd body.
            uint32_t nsects = u32((NSUInteger)(lcOff + 8 + 16 + 4 * 8 + 2 * 4));
            uint64_t secBase = lcOff + 72; // section_64 array follows the 72-byte segment cmd
            for (uint32_t s = 0; s < nsects; s++)
                {
                uint64_t rec = secBase + (uint64_t)s * 80; // section_64 = 80 bytes
                if (rec + 80 > n)
                    break;
                char sect[17] = {0}, ssg[17] = {0};
                memcpy(sect, b + rec, 16);
                memcpy(ssg, b + rec + 16, 16);
                if (strncmp(sect, wantSect, 16) != 0 || strncmp(ssg, wantSeg, 16) != 0)
                    continue;
                uint64_t size = u64((NSUInteger)(rec + 40));
                uint32_t off = u32((NSUInteger)(rec + 48));
                if ((uint64_t)off + size > n)
                    return nil;
                return [d subdataWithRange:NSMakeRange((NSUInteger)off, (NSUInteger)size)];
                }
            }
        lcOff += cmdsize;
        }
    return nil;
    }

#pragma mark - PE/COFF section extraction

// Pull a named section's bytes out of a 64-bit PE (win64 .dll). DOS header 'MZ'
// → e_lfanew@0x3C → 'PE\0\0' → COFF header (nSections, optHdrSize) → optional
// header → section table (40-byte records: name[8], vsize, vaddr, rawSize@16,
// rawPtr@20). COFF section names cap at 8 chars, so `wantSect` must be ≤8.
+ (nullable NSData*)section:(const char*)wantSect fromPE:(NSData*)d
    {
    const uint8_t* b = d.bytes;
    NSUInteger n = d.length;
    if (n < 0x40 || b[0] != 'M' || b[1] != 'Z')
        return nil;
    uint32_t (^u32)(NSUInteger) = ^uint32_t(NSUInteger o) {
      return o + 4 <= n ? (uint32_t)(b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | ((uint32_t)b[o + 3] << 24)) : 0;
    };
    uint16_t (^u16)(NSUInteger) = ^uint16_t(NSUInteger o) {
      return o + 2 <= n ? (uint16_t)(b[o] | (b[o + 1] << 8)) : 0;
    };
    uint32_t peOff = u32(0x3C);
    if (peOff + 24 > n || u32(peOff) != 0x00004550U)
        return nil; // 'PE\0\0'
    uint16_t nSections = u16(peOff + 6);
    uint16_t optSize = u16(peOff + 20);
    NSUInteger secTab = (NSUInteger)peOff + 24 + optSize; // section table follows opt header
    for (uint16_t i = 0; i < nSections; i++)
        {
        NSUInteger rec = secTab + (NSUInteger)i * 40;
        if (rec + 40 > n)
            break;
        char nm[9] = {0};
        memcpy(nm, b + rec, 8);
        if (strncmp(nm, wantSect, 8) != 0)
            continue;
        uint32_t rawSize = u32(rec + 16), rawPtr = u32(rec + 20);
        if ((uint64_t)rawPtr + rawSize > n)
            return nil;
        return [d subdataWithRange:NSMakeRange(rawPtr, rawSize)];
        }
    return nil;
    }

// Pull the `xtc.iface` CUSTOM section out of a .wasm library (W2). Custom
// sections are id 0: [id, size LEB, nameLen LEB, name, payload…]; the
// payload after the name is the JSON.
+ (nullable NSData*)ifaceFromWasm:(NSData*)d
    {
    const uint8_t* b = d.bytes;
    NSUInteger n = d.length;
    if (n < 8 || b[0] != 0x00 || b[1] != 'a' || b[2] != 's' || b[3] != 'm')
        return nil;
    NSUInteger off = 8;
    while (off < n)
        {
        uint8_t id = b[off++];
        uint64_t size = 0;
        int shift = 0;
        // LEB128 section size
        while (off < n)
            {
            uint8_t byte = b[off++];
            size |= (uint64_t)(byte & 0x7F) << shift;
            shift += 7;
            if (!(byte & 0x80))
                break;
            }
        if (off + size > n)
            return nil;
        if (id == 0)
            {
            NSUInteger p = off;
            uint64_t nameLen = 0;
            shift = 0;
            while (p < off + size)
                {
                uint8_t byte = b[p++];
                nameLen |= (uint64_t)(byte & 0x7F) << shift;
                shift += 7;
                if (!(byte & 0x80))
                    break;
                }
            if (p + nameLen <= off + size && nameLen == 9 && memcmp(b + p, "xtc.iface", 9) == 0)
                {
                NSUInteger body = p + (NSUInteger)nameLen;
                return [d subdataWithRange:NSMakeRange(body, off + (NSUInteger)size - body)];
                }
            }
        off += (NSUInteger)size;
        }
    return nil;
    }

// An interface's parsed root, kept by its text: a unit reads a library's
// interface a dozen times (its state, hashes, defines, declarations…), and
// the same text always parses to the same immutable root. As the port's
// ifaceRoot.
+ (nullable id)rootFromJSON:(nullable NSString*)json
    {
    static NSMutableDictionary<NSString*, id>* roots;
    if (!json.length)
        return nil;
    if (!roots)
        roots = [NSMutableDictionary dictionary];
    id had = roots[json];
    if (had)
        return had == [NSNull null] ? nil : had;
    NSData* jd = [json dataUsingEncoding:NSUTF8StringEncoding];
    id root = jd ? [NSJSONSerialization JSONObjectWithData:jd options:0 error:NULL] : nil;
    roots[[json copy]] = root ?: [NSNull null];
    return root;
    }

+ (nullable NSString*)interfaceJSONFromLibrary:(NSString*)path
    {

    // A BARE `.xtc.iface` IS the JSON — there is no container to dig it out of.
    // `xcc -c` writes one beside its object, and it plays exactly the role the
    // embedded section plays for a built library.
    if ([path.lastPathComponent hasSuffix:@".xtc.iface"])
        return [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:NULL];
    NSData* d = [NSData dataWithContentsOfFile:path];
    if (!d)
        return nil;
    // ELF (.so on arm9 / x86-64 Linux) carries `.xtc.iface`; Mach-O (.dylib on
    // macOS arm64) carries `__XTC,__iface`; PE (.dll on win64) carries `xtciface`
    // (COFF section names cap at 8 chars); a .wasm library (W2) carries the
    // `xtc.iface` custom section.
    NSData* sec = [self section:@".xtc.iface" fromELF:d];
    if (!sec)
        sec = [self section:"__iface" segment:"__XTC" fromMachO:d];
    if (!sec)
        sec = [self section:"xtciface" fromPE:d];
    if (!sec)
        sec = [self ifaceFromWasm:d];
    if (!sec)
        return nil;
    // The section is the JSON text plus the trailing NUL we padded it with.
    NSUInteger len = sec.length;
    const uint8_t* sb = sec.bytes;
    while (len > 0 && sb[len - 1] == 0)
        len--;
    return [[NSString alloc] initWithBytes:sb length:len encoding:NSUTF8StringEncoding];
    }

#pragma mark - Declaration reconstruction

// Resolve a serialised type string (XTType.displayName form) back to an XTType.
// Handles scalars / class+protocol names (looked up in `tt`) and a trailing `@`
// pointer suffix. `protos` is the set of protocol names so a pointer to a protocol
// carries the protocolConstraint sema's conformance checks expect.
/****************************************************************************\
|* Parse an XTFunctionType displayName — `<rets>(<params>)`, e.g. `u16()`,
|* `void(u16,u8)`, `i32(u8,...)`. Used both by the `^` rebuild below and by a
|* plain `typedef u16 cb_t(void);` whose target type IS a function type.
\****************************************************************************/
+ (nullable XTFunctionType*)functionTypeFromString:(NSString*)sig
                                                tt:(XTTypeTable*)tt
                                            protos:(NSSet<NSString*>*)protos
    {
    NSRange lp = [sig rangeOfString:@"("];
    if (lp.location == NSNotFound || ![sig hasSuffix:@")"])
        return nil;

    NSString* retStr = [sig substringToIndex:lp.location];
    NSString* parStr = [sig substringWithRange:
                                NSMakeRange(lp.location + 1, sig.length - lp.location - 2)];

    BOOL varArgs = NO;
    NSMutableArray<XTType*>* rets = [NSMutableArray array];
    NSMutableArray<XTType*>* pars = [NSMutableArray array];
    for (NSString* r in [retStr componentsSeparatedByString:@","])
        {
        if (r.length == 0)
            continue;
        [rets addObject:[self typeFromString:r tt:tt protos:protos]];
        }
    for (NSString* pp in [parStr componentsSeparatedByString:@","])
        {
        if (pp.length == 0)
            continue;
        if ([pp isEqualToString:@"..."])
            {
            varArgs = YES;
            continue;
            }
        [pars addObject:[self typeFromString:pp tt:tt protos:protos]];
        }
    if (rets.count == 0)
        [rets addObject:[XTType voidType]];
    return [XTFunctionType functionWithReturnTypes:rets paramTypes:pars isVarArgs:varArgs];
    }

/****************************************************************************\
|* Rebuild a `^` (bound-method) type from its interned name, `$bound_<sig>`
|* where <sig> is an XTFunctionType displayName (`u16()`, `void(u16,u8)`, …).
|*
|* Without this, typeFromString: fell through to typeForName:, got nil, and
|* handed back VOID — so an imported `void setAction(act_t^ a)` looked like it
|* took a void parameter. The caller then had no signature to widen `&fn`
|* against, emitted NO trampoline, and the `^` crossed the .so boundary with a
|* ZERO code word. Calling it jumped to 0. (Reproduced on the XTOS loader as a
|* PREFETCH-ABORT at PC=0.)
|*
|* Must build exactly what XTParser and sema's boundMethodTypeForSignature:
|* intern — same name, same {recv, code} fields, same boundMethodSignature —
|* so the type the library DECLARES and the type the caller PRODUCES are the
|* same object.
\****************************************************************************/
+ (nullable XTType*)boundTypeFromString:(NSString*)s
                                     tt:(XTTypeTable*)tt
                                 protos:(NSSet<NSString*>*)protos
    {
    XTType* cached = [tt typeForName:s];
    if (cached)
        return cached;

    // `$bound_<sig>` and `$wbound_<sig>` — the weak form interns a DISTINCT type
    // object (the type is shared across every use, so the flag cannot be stamped on
    // the common one). Handling only `$bound_` meant `weak: act_t^` — a weak bound
    // method — could not cross an interface, even though `act_t^` alone and
    // `weak: T@` alone both could. It is the combination that was missing, and it is
    // the one a UI toolkit leans on hardest: it is target/action.
    BOOL weakBound = [s hasPrefix:@"$wbound_"];
    NSString* sig = [s substringFromIndex:(weakBound ? [@"$wbound_" length]
                                                     : [@"$bound_" length])];
    XTFunctionType* fn = [self functionTypeFromString:sig tt:tt protos:protos];
    if (!fn)
        return nil;

    XTStructField* recv = [[XTStructField alloc]
        initWithName:@"recv"
                type:[XTPointerType pointerToType:[XTType u8Type]]];
    XTStructField* code = [[XTStructField alloc]
        initWithName:@"code"
                type:[XTPointerType pointerToType:fn]];
    XTStructType* st = [XTStructType structNamed:s fields:@[ recv, code ]];
    st.boundMethodSignature = fn;
    st.isWeakBound = weakBound;
    [tt registerType:st forName:s];
    return st;
    }

+ (XTType*)typeFromString:(NSString*)s
                       tt:(XTTypeTable*)tt
                   protos:(NSSet<NSString*>*)protos
    {
    if (s.length == 0)
        return [XTType voidType];
    // A small float's pack by its canonical name (`f8:pack(e5m2)`), which
    // would otherwise read as a function type.
    XTType* pack = [XTType packTypeNamed:s];
    if (pack)
        return pack;
    if ([s hasPrefix:@"$bound_"] || [s hasPrefix:@"$wbound_"])
        {
        XTType* bm = [self boundTypeFromString:s tt:tt protos:protos];
        if (bm)
            return bm;
        }
    if ([s hasSuffix:@"*"] || [s hasSuffix:@"@"])
        {
        // A pointer's displayName is `<weak:><placement:><pointee>*`, so the
        // QUALIFIERS are baked into the name. Strip them back off and rebuild the
        // pointer with them, rather than looking up the whole decorated string.
        //
        // Without this, `weak:Node@` had its `@` removed and then `weak:Node` was
        // looked up as a type name — which of course does not exist. So a weak field
        // could not cross the interface at ALL. That is structural, not incidental:
        // `weak:` is what stops a view hierarchy being one enormous retain cycle
        // (the responder chain, owner/superview, target/action), and every one of
        // those edges has to cross.
        NSString* body = [s substringToIndex:s.length - 1];
        BOOL isWeak = NO;
        XTPointerPlacement placement = XTPointerPlacementHeap;
        if ([body hasPrefix:@"weak:"])
            {
            isWeak = YES;
            body = [body substringFromIndex:5];
            }
        if ([body hasPrefix:@"shadow:"])
            {
            placement = XTPointerPlacementShadow;
            body = [body substringFromIndex:7];
            }
        else if ([body hasPrefix:@"banked:"])
            {
            placement = XTPointerPlacementBanked;
            body = [body substringFromIndex:7];
            }
        else if ([body hasPrefix:@"raw:"])
            {
            placement = XTPointerPlacementRaw;
            body = [body substringFromIndex:4];
            }
        // …and `simd:` after them (page-aligned storage): a library that
        // provides TensorStorage.xc has `simd:u8*` fields in its interface
        // (#1695).
        BOOL isSimd = NO;
        if ([body hasPrefix:@"simd:"])
            {
            isSimd = YES;
            body = [body substringFromIndex:5];
            }
        sUnderPointer++;
        XTType* pointee = [self typeFromString:body tt:tt protos:protos];
        sUnderPointer--;
        return [XTPointerType pointerToType:pointee placement:placement isWeak:isWeak isSimd:isSimd];
        }
    if ([protos containsObject:s])
        {
        XTType* c = [[XTType alloc] initWithKind:XTTypeKindClass displayName:s];
        c.protocolConstraint = s;
        return c;
        }
    // A typed collection, `Array<String>` or `Map<String,Item>` (#1668): the
    // class, annotated with its arguments on a clone, as the parser makes it
    // for `C<T>`. Only a full spelling (`generic`, `genericReturns`) has one;
    // the writer keeps those to names the interface already resolves.
    if ([s hasSuffix:@">"])
        {
        NSRange lt = [s rangeOfString:@"<"];
        if (lt.location != NSNotFound && lt.location > 0)
            {
            NSString* inner = [s substringWithRange:NSMakeRange(lt.location + 1, s.length - lt.location - 2)];
            NSMutableArray<NSString*>* args = [NSMutableArray array];
            NSUInteger depth = 0, from = 0;
            for (NSUInteger i = 0; i <= inner.length; i++)
                {
                unichar c = i < inner.length ? [inner characterAtIndex:i] : ',';
                if (c == '<' || c == '(' || c == '[')
                    depth++;
                else if ((c == '>' || c == ')' || c == ']') && depth > 0)
                    depth--;
                else if (c == ',' && depth == 0)
                    {
                    [args addObject:[inner substringWithRange:NSMakeRange(from, i - from)]];
                    from = i + 1;
                    }
                }
            XTType* base = [self typeFromString:[s substringToIndex:lt.location] tt:tt protos:protos];
            if (base.kind == XTTypeKindClass && (args.count == 1 || args.count == 2))
                {
                XTType* annotated = [[XTType alloc] initWithKind:XTTypeKindClass displayName:base.displayName];
                annotated.protocolConstraint = base.protocolConstraint;
                annotated.collectionElementType = [self typeFromString:args.lastObject tt:tt protos:protos];
                if (args.count == 2)
                    annotated.collectionKeyType = [self typeFromString:args.firstObject tt:tt protos:protos];
                return annotated;
                }
            }
        }
    // A bare FUNCTION type — `u16()`, `void(u16,u8)`. `typedef u16 cb_t(void);` in a
    // library serialises its target as exactly this.
    if ([s hasSuffix:@")"] && [s rangeOfString:@"("].location != NSNotFound)
        {
        XTFunctionType* ft = [self functionTypeFromString:s tt:tt protos:protos];
        if (ft)
            return ft;
        }

    // An ARRAY — `u8[32]`, `Point[4]`, or the unsized `u8[]`. XTArrayType's
    // displayName is `<element>[<count>]`, so it round-trips by taking the
    // element spelling from the left of the bracket.
    //
    // Without this, a class with an array ivar could not be exported AT ALL:
    // `--emit-lib` wrote `u8[32]` into the interface and the import failed with
    // "names the type 'u8[32]', which could not be resolved". That made the
    // failure reachable from anything importing Foundation the moment
    // CharacterSet — a 256-bit bitmap held as `u8 _bits[32]` — joined it.
    if ([s hasSuffix:@"]"])
        {
        NSRange lb = [s rangeOfString:@"[" options:NSBackwardsSearch];
        if (lb.location != NSNotFound && lb.location > 0)
            {
            NSString* elemName = [s substringToIndex:lb.location];
            NSString* countStr = [s substringWithRange:
                                        NSMakeRange(lb.location + 1, s.length - lb.location - 2)];
            XTType* elem = [self typeFromString:elemName tt:tt protos:protos];
            if (elem)
                {
                NSUInteger count = countStr.length ? (NSUInteger)countStr.integerValue : 0;
                return [XTArrayType arrayOfType:elem count:count];
                }
            }
        }
    XTType* t = [tt typeForName:s];
    if (t)
        return t;

    // A type the library's interface NAMES but that we could not reconstruct. This
    // used to fall through to VOID, in silence — which is exactly how an imported
    // struct that was never serialised looked like it worked: `u16 area(XGRect r)`
    // imported as `area(void)`, and the caller happily truncated the argument.
    //
    // Collected, not printed: the driver turns these into FATAL diagnostics. An
    // "error:" on stderr that still emits a binary is the same bug wearing a
    // warning's clothes — it built `gapp.so` with OBJECT@ silently degraded to void@.

    // An identifier-shaped name gets a NAMED class placeholder, not void: when
    // the unit itself declares the class (the ambient prelude surface — every
    // module's interface legitimately says `String*` now, task #36), sema's
    // source/metadata merge binds it by name and lowering lays it out for
    // real. The driver still hard-errors when the unit never declares the
    // name, so nothing silently degrades; void remains only for spellings
    // that are not identifiers at all.
    BOOL identShaped = s.length > 0;
    for (NSUInteger ci = 0; ci < s.length && identShaped; ci++)
        {
        unichar c = [s characterAtIndex:ci];
        if (!isalnum(c) && c != '_' && c != '$')
            identShaped = NO;
        if (ci == 0 && isdigit(c))
            identShaped = NO;
        }
    // Behind a pointer, an identifier-shaped name is an opaque class: a
    // library may name a class of a third library the client never imports
    // (each file of a split build names its neighbours' classes), and a
    // pointer to it needs no layout until the client uses one, which then
    // fails where it is used. As the port's reader. A name by VALUE is the
    // silent-void hazard above, and stays fatal.
    if (!(identShaped && sUnderPointer > 0))
        {
        if (!sUnresolved)
            sUnresolved = [NSMutableSet set];
        [sUnresolved addObject:s];
        }
    if (identShaped)
        return [[XTType alloc] initWithKind:XTTypeKindClass displayName:s];
    return [XTType voidType];
    }

// A record's type: its full spelling where the interface gives one (#1668),
// else the erased `type`.
+ (NSString*)spellingOf:(NSDictionary*)r
    {
    return [r[@"generic"] isKindOfClass:[NSString class]] ? r[@"generic"] : r[@"type"];
    }

// A record's returns: `genericReturns` where given, one per return (#1668).
+ (NSArray*)returnsOf:(NSDictionary*)r
    {
    NSArray* rets = [r[@"returns"] isKindOfClass:[NSArray class]] ? r[@"returns"] : @[];
    NSArray* g = r[@"genericReturns"];
    return ([g isKindOfClass:[NSArray class]] && g.count == rets.count) ? g : rets;
    }

+ (XTMethodDeclNode*)methodFrom:(NSDictionary*)m
                             tt:(XTTypeTable*)tt
                         protos:(NSSet<NSString*>*)protos
                       location:(XTSourceLocation*)loc
    {
    NSMutableArray<XTType*>* rets = [NSMutableArray array];
    for (NSString* r in [self returnsOf:m])
        [rets addObject:[self typeFromString:r tt:tt protos:protos]];
    if (rets.count == 0)
        [rets addObject:[XTType voidType]];
    NSMutableArray<XTParamNode*>* params = [NSMutableArray array];
    for (NSDictionary* p in (m[@"params"] ?: @[]))
        {
        XTType* pt = [self typeFromString:[self spellingOf:p] tt:tt protos:protos];
        XTParamNode* pn = [[XTParamNode alloc] initWithType:pt name:(p[@"name"] ?: @"")location:loc];
        pn.isSecret = [p[@"secret"] boolValue];   // `secret:` (#1605)
        [params addObject:pn];
        }
    XTMethodDeclNode* md =
        [[XTMethodDeclNode alloc] initWithName:(m[@"name"] ?: @"")
                                   returnTypes:rets
                                    parameters:params
                                      isStatic:[m[@"static"] boolValue]
                                     isVarArgs:[m[@"varargs"] boolValue]
                                          body:nil // external: lives in the .so
                                      location:loc];
    // Round-trip the protocol `optional` flag — else the conformance re-check on
    // import demands a method a class may legally omit (e.g. Object <Comparable>
    // implements the required `equals` but omits the optional `compare`).
    md.isOptional = [m[@"optional"] boolValue];
    // Returns its class by value: the library decided it from the body.
    md.byValueReturn = [m[@"byValue"] boolValue];
    md.throwsError = [m[@"throws"] boolValue];
    md.isSecretResult = [m[@"secretResult"] boolValue];   // `secret:` (#1605)
    md.accessLevel = [XTInterfaceImporter accessOf:m];     // #943; none = public
    md.isImported = YES;
    // §4.3b: a chain-dispatched method stays marked, so a client subclass
    // trying to override it is refused rather than silently mis-slotted.
    md.isChainMethod = [m[@"chain"] boolValue];
    // A category's method on an imported class (2026-11-01): exported only
    // when final, so a client calls its symbol directly and cannot override it.
    md.isFinal = [m[@"final"] boolValue];
    // `:operator(pattern)`: "<shape> <names…>".
    NSString* opPat = m[@"operator"];
    if ([opPat isKindOfClass:[NSString class]] && opPat.length)
        {
        NSArray<NSString*>* parts = [opPat componentsSeparatedByString:@" "];
        md.operatorShape = parts[0];
        md.operatorOperands = [parts subarrayWithRange:NSMakeRange(1, parts.count - 1)];
        }
    // `:precedence(...)`: its spec (">*,right").
    NSString* opPrec = m[@"precedence"];
    if ([opPrec isKindOfClass:[NSString class]] && opPrec.length)
        md.operatorPrecedence = opPrec;
    // The serialised `symbol` is the full export Class$method; lowering re-adds
    // the `Class$` prefix, so store only the bare (possibly overload-mangled)
    // method part here.
    NSString* sym = m[@"symbol"];
    NSRange dollar = [sym rangeOfString:@"$"];
    if (sym.length && dollar.location != NSNotFound)
        md.mangledName = [sym substringFromIndex:dollar.location + 1];
    return md;
    }

static NSMutableSet<NSString*>* sUnresolved = nil;

+ (NSArray<NSString*>*)drainUnresolvedTypeNames
    {
    NSArray* a = sUnresolved.allObjects ?: @[];
    sUnresolved = nil;
    return [a sortedArrayUsingSelector:@selector(compare:)];
    }

+ (NSArray<NSString*>*)cImportsFromJSON:(NSString*)json
    {
    NSDictionary* root = [XTInterfaceImporter rootFromJSON:json];
    if (![root isKindOfClass:[NSDictionary class]])
        return @[];
    NSArray* a = root[@"cImports"];
    return [a isKindOfClass:[NSArray class]] ? a : @[];
    }

+ (nullable NSString*)classTableFromJSON:(NSString*)json
    {
    NSDictionary* root = [XTInterfaceImporter rootFromJSON:json];
    if (![root isKindOfClass:[NSDictionary class]])
        return nil;
    NSString* t = root[@"classTable"];
    return [t isKindOfClass:[NSString class]] && t.length ? t : nil;
    }

+ (nullable NSString*)abiFromJSON:(NSString*)json
    {
    NSDictionary* root = [XTInterfaceImporter rootFromJSON:json];
    if (![root isKindOfClass:[NSDictionary class]])
        return nil;
    NSString* t = root[@"abi"];
    return [t isKindOfClass:[NSString class]] && t.length ? t : nil;
    }

// An entry's effect summary (#1589): "pure" puts its symbol on the list.
static void notePure(id e, NSMutableArray<NSString*>* out)
    {
    if (![e isKindOfClass:[NSDictionary class]])
        return;
    id ef = e[@"effects"];
    id sym = e[@"symbol"];
    if ([ef isKindOfClass:[NSString class]] && [ef isEqualToString:@"pure"] && [sym isKindOfClass:[NSString class]] &&
        [sym length] > 0)
        [out addObject:sym];
    }

+ (NSArray<NSString*>*)pureSymbolsFromJSON:(NSString*)json
    {
    NSDictionary* root = [XTInterfaceImporter rootFromJSON:json];
    if (![root isKindOfClass:[NSDictionary class]])
        return @[];
    NSSet<NSString*>* hidden = [self hiddenStdIn:root key:json];
    NSMutableArray<NSString*>* out = [NSMutableArray array];
    // The records the reader turns into declarations, in its order: classes,
    // categories and protocols (their methods), functions, block signatures.
    for (NSString* key in @[ @"classes", @"categories", @"protocols" ])
        for (NSDictionary* c in [self shown:root[key] key:([key isEqualToString:@"categories"] ? @"host" : @"name") hidden:hidden])
            {
            id ms = [c isKindOfClass:[NSDictionary class]] ? c[@"methods"] : nil;
            if ([ms isKindOfClass:[NSArray class]])
                for (id m in (NSArray*)ms)
                    notePure(m, out);
            }
    for (id f in [self shown:root[@"functions"] key:@"name" hidden:hidden])
        notePure(f, out);
    id bs = root[@"blocks"];
    if ([bs isKindOfClass:[NSArray class]])
        for (id b in (NSArray*)bs)
            if ([b isKindOfClass:[NSDictionary class]] && [b[@"name"] isKindOfClass:[NSString class]] && [b[@"name"] hasPrefix:@"Blk$"])
                notePure(b, out);
    return out;
    }

// An entry's own-index summary (#1774), `"writes": [[p, k], ...]`: the
// pairs, flat, or nil for none or a malformed one. A pure entry has none. As
// the port's IfaceImport.ownIdxOf.
static NSArray<NSNumber*>* _Nullable ownIdxOf(id e)
    {
    if (![e isKindOfClass:[NSDictionary class]])
        return nil;
    id w = e[@"writes"];
    if (![w isKindOfClass:[NSArray class]] || [w count] == 0)
        return nil;
    id ef = e[@"effects"];
    if ([ef isKindOfClass:[NSString class]] && [ef isEqualToString:@"pure"])
        return nil;
    NSMutableArray<NSNumber*>* out = [NSMutableArray array];
    for (id pr in (NSArray*)w)
        {
        if (![pr isKindOfClass:[NSArray class]] || [pr count] != 2)
            return nil;
        for (id x in (NSArray*)pr)
            {
            // A JSON boolean is no index. Foundation reads one as a number of
            // type char, GNUstep as unsigned char (its integers are int or
            // long long), so a char-typed number is a boolean on either.
            if (![x isKindOfClass:[NSNumber class]])
                return nil;
            const char* xt = [(NSNumber*)x objCType];
            if (xt[0] == 'c' || xt[0] == 'C' || xt[0] == 'B')
                return nil;
            long long v = [x longLongValue];
            if (v < 0 || v > 1000)
                return nil;
            [out addObject:@((unsigned)v)];
            }
        }
    return out;
    }

static void noteOwnIdx(id e, NSMutableDictionary<NSString*, NSArray<NSNumber*>*>* out)
    {
    NSArray<NSNumber*>* pk = ownIdxOf(e);
    id sym = pk ? e[@"symbol"] : nil;
    if (pk && [sym isKindOfClass:[NSString class]] && [sym length] > 0)
        out[sym] = pk;
    }

+ (NSDictionary<NSString*, NSArray<NSNumber*>*>*)ownIndexSymbolsFromJSON:(NSString*)json
    {
    NSDictionary* root = [XTInterfaceImporter rootFromJSON:json];
    if (![root isKindOfClass:[NSDictionary class]])
        return @{};
    NSSet<NSString*>* hidden = [self hiddenStdIn:root key:json];
    NSMutableDictionary<NSString*, NSArray<NSNumber*>*>* out = [NSMutableDictionary dictionary];
    // The records the reader turns into declarations, as pureSymbolsFromJSON.
    for (NSString* key in @[ @"classes", @"categories", @"protocols" ])
        for (NSDictionary* c in [self shown:root[key] key:([key isEqualToString:@"categories"] ? @"host" : @"name") hidden:hidden])
            {
            id ms = [c isKindOfClass:[NSDictionary class]] ? c[@"methods"] : nil;
            if ([ms isKindOfClass:[NSArray class]])
                for (id m in (NSArray*)ms)
                    noteOwnIdx(m, out);
            }
    for (id f in [self shown:root[@"functions"] key:@"name" hidden:hidden])
        noteOwnIdx(f, out);
    id bs = root[@"blocks"];
    if ([bs isKindOfClass:[NSArray class]])
        for (id b in (NSArray*)bs)
            if ([b isKindOfClass:[NSDictionary class]] && [b[@"name"] isKindOfClass:[NSString class]] && [b[@"name"] hasPrefix:@"Blk$"])
                noteOwnIdx(b, out);
    return out;
    }

+ (NSDictionary<NSString*, NSArray<NSNumber*>*>*)ownIndexNamedFromJSON:(NSString*)json
                                                            summarised:(NSMutableSet<NSString*>*)summarised
    {
    NSDictionary* root = [XTInterfaceImporter rootFromJSON:json];
    if (![root isKindOfClass:[NSDictionary class]])
        return @{};
    NSSet<NSString*>* hidden = [self hiddenStdIn:root key:json];
    NSMutableDictionary<NSString*, NSArray<NSNumber*>*>* named = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString*, NSNumber*>* one = [NSMutableDictionary dictionary];
    for (id f in [self shown:root[@"functions"] key:@"name" hidden:hidden])
        {
        if (![f isKindOfClass:[NSDictionary class]])
            continue;
        id name = f[@"name"];
        if (![name isKindOfClass:[NSString class]] || [name length] == 0)
            continue;
        NSArray<NSNumber*>* pk = ownIdxOf(f);
        id ef = f[@"effects"];
        BOOL sum = pk || ([ef isKindOfClass:[NSString class]] && [ef isEqualToString:@"pure"]);
        BOOL two = one[name] != nil;
        one[name] = @(sum && !two);
        if (!pk)
            pk = @[];
        NSArray<NSNumber*>* had = named[name];
        if (had && ![had isEqualToArray:pk])
            pk = @[];
        named[name] = pk;
        }
    for (NSString* name in one)
        if (one[name].boolValue)
            [summarised addObject:name];
    return named;
    }

+ (NSSet<NSString*>*)globalNamesFromJSON:(NSString*)json
    {
    NSDictionary* root = [XTInterfaceImporter rootFromJSON:json];
    if (![root isKindOfClass:[NSDictionary class]])
        return [NSSet set];
    NSMutableSet<NSString*>* names = [NSMutableSet set];
    for (NSDictionary* g in (root[@"globals"] ?: @[]))
        if ([g isKindOfClass:[NSDictionary class]] && [g[@"name"] length])
            [names addObject:g[@"name"]];
    return names;
    }

+ (void)setRequestedStdFiles:(NSSet<NSString*>*)files
    {
    sRequestedStd = [files copy];
    sHiddenFiles = [NSMutableSet set];
    // A new unit: no library imported yet (#1810).
    sProvidedBefore = [NSMutableSet set];
    sBeforeByIface = [NSMutableDictionary dictionary];
    }

// The identifiers in the types a record names: its `parent`, `type` and
// `target`, its `protocols` and `returns`, and those of its `ivars`,
// `methods`, `params` and `fields`. As the port.
+ (void)typeNamesOf:(id)r into:(NSMutableArray<NSString*>*)out
    {
    if (![r isKindOfClass:[NSDictionary class]])
        return;
    for (NSString* k in (NSDictionary*)r)
        {
        id v = ((NSDictionary*)r)[k];
        if ([k isEqualToString:@"parent"] || [k isEqualToString:@"type"] || [k isEqualToString:@"target"])
            {
            if ([v isKindOfClass:[NSString class]])
                [self identifiersIn:v into:out];
            }
        else if ([k isEqualToString:@"protocols"] || [k isEqualToString:@"returns"])
            {
            if ([v isKindOfClass:[NSArray class]])
                for (id s in (NSArray*)v)
                    if ([s isKindOfClass:[NSString class]])
                        [self identifiersIn:s into:out];
            }
        else if ([k isEqualToString:@"ivars"] || [k isEqualToString:@"methods"] || [k isEqualToString:@"params"]
                 || [k isEqualToString:@"fields"] || [k isEqualToString:@"statics"])
            {
            if ([v isKindOfClass:[NSArray class]])
                for (id e in (NSArray*)v)
                    [self typeNamesOf:e into:out];
            }
        }
    }

// Each run of letters, digits and `_` in a type's spelling that does not
// start with a digit.
+ (void)identifiersIn:(NSString*)s into:(NSMutableArray<NSString*>*)out
    {
    NSData* d = [s dataUsingEncoding:NSUTF8StringEncoding];
    const unsigned char* b = d.bytes;
    NSUInteger n = d.length, i = 0;
    while (i < n)
        {
        unsigned char c = b[i];
        if (!((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_'))
            {
            i++;
            continue;
            }
        NSUInteger j = i;
        while (j < n && ((b[j] >= 'a' && b[j] <= 'z') || (b[j] >= 'A' && b[j] <= 'Z') || (b[j] >= '0' && b[j] <= '9')
                         || b[j] == '_'))
            j++;
        [out addObject:[[NSString alloc] initWithBytes:b + i length:j - i encoding:NSUTF8StringEncoding]];
        i = j;
        }
    }

// What a library's interface keeps from this unit (#1674): each declaration
// of a standard-library file it provides (`stdDecls`), unless the unit
// imports that file, or a declaration it sees names it, as a superclass,
// protocol, field, parameter, result or typedef target, followed to a
// fixpoint. As the port's hiddenStd.
+ (NSSet<NSString*>*)hiddenStdIn:(NSDictionary*)root key:(NSString*)key
    {
    NSDictionary* sd = [root[@"stdDecls"] isKindOfClass:[NSDictionary class]] ? root[@"stdDecls"] : nil;
    NSMutableSet<NSString*>* hidden = [NSMutableSet set];
    for (NSString* n in sd)
        if ([sd[n] isKindOfClass:[NSString class]] && ![sRequestedStd containsObject:sd[n]])
            [hidden addObject:n];
    if (!hidden.count)
        {
        [self hideProvidedBefore:sd key:key into:hidden];
        return hidden;
        }
    NSMutableSet<NSString*>* shown = [NSMutableSet set];
    NSMutableDictionary<NSString*, NSMutableArray*>* byName = [NSMutableDictionary dictionary];
    NSMutableArray* work = [NSMutableArray array];
    for (NSString* list in @[@"classes", @"protocols", @"functions", @"structs", @"typedefs", @"enums", @"categories"])
        {
        NSString* key = [list isEqualToString:@"categories"] ? @"host" : @"name";
        for (NSDictionary* r in ([root[list] isKindOfClass:[NSArray class]] ? root[list] : @[]))
            {
            NSString* n = [r isKindOfClass:[NSDictionary class]] ? r[key] : nil;
            if (![n isKindOfClass:[NSString class]] || ![hidden containsObject:n])
                {
                [work addObject:r];
                continue;
                }
            if (!byName[n])
                byName[n] = [NSMutableArray array];
            [byName[n] addObject:r];
            }
        }
    // A library's public globals are API too (#1635): a class one names is
    // shown. As the port.
    if ([root[@"globalsExported"] boolValue])
        for (id r in (root[@"globals"] ?: @[]))
            [work addObject:r];
    while (work.count)
        {
        id r = work.lastObject;
        [work removeLastObject];
        NSMutableArray<NSString*>* names = [NSMutableArray array];
        [self typeNamesOf:r into:names];
        for (NSString* t in names)
            {
            if (![hidden containsObject:t] || [shown containsObject:t])
                continue;
            [shown addObject:t];
            [work addObjectsFromArray:byName[t] ?: @[]];
            }
        }
    [hidden minusSet:shown];
    [self hideProvidedBefore:sd key:key into:hidden];
    return hidden;
    }

// A declaration of a standard-library file a library imported EARLIER
// provides too stays hidden, whatever names it: that library's is the one the
// unit sees, as its copy is the one the process uses (#1696). Two libraries
// both declaring it were two definitions of one class (#1810). Then this
// library's provided files join the set. As the port.
+ (void)hideProvidedBefore:(nullable NSDictionary*)sd key:(NSString*)key into:(NSMutableSet<NSString*>*)hidden
    {
    if (!sd)
        return;
    if (!sProvidedBefore)
        sProvidedBefore = [NSMutableSet set];
    if (!sBeforeByIface)
        sBeforeByIface = [NSMutableDictionary dictionary];
    // A library is asked by each pass that reads it; the set it is compared
    // with is the one it first saw. As the port.
    NSSet<NSString*>* before = sBeforeByIface[key];
    if (!before)
        {
        before = [sProvidedBefore copy];
        sBeforeByIface[key] = before;
        for (NSString* n in sd)
            if ([sd[n] isKindOfClass:[NSString class]])
                [sProvidedBefore addObject:sd[n]];
        }
    for (NSString* n in sd)
        if ([sd[n] isKindOfClass:[NSString class]] && [before containsObject:sd[n]])
            [hidden addObject:n];
    }

// The records of `list` this unit sees.
+ (NSArray*)shown:(id)list key:(NSString*)key hidden:(NSSet<NSString*>*)hidden
    {
    if (![list isKindOfClass:[NSArray class]])
        return @[];
    if (!hidden.count)
        return list;
    NSMutableArray* out = [NSMutableArray array];
    for (NSDictionary* r in (NSArray*)list)
        {
        NSString* n = [r isKindOfClass:[NSDictionary class]] ? r[key] : nil;
        if (![n isKindOfClass:[NSString class]] || ![hidden containsObject:n])
            [out addObject:r];
        }
    return out;
    }

// The class a slot label (`_cls_<C>_<m>`) belongs to: the longest of the
// interface's class names that fits, since a name may hold `_`.
+ (nullable NSString*)slotOwner:(NSString*)key classes:(NSArray<NSString*>*)classNames
    {
    NSString* best = nil;
    for (NSString* c in classNames)
        if ([key hasPrefix:[NSString stringWithFormat:@"_cls_%@_", c]] && (!best || c.length > best.length))
            best = c;
    return best;
    }

+ (void)noteHiddenFromJSON:(NSString*)json library:(NSString*)library
    {
    NSDictionary* root = [XTInterfaceImporter rootFromJSON:json];
    if (![root isKindOfClass:[NSDictionary class]])
        return;
    NSSet<NSString*>* hidden = [self hiddenStdIn:root key:json];
    if (!hidden.count)
        return;
    NSDictionary* sd = [root[@"stdDecls"] isKindOfClass:[NSDictionary class]] ? root[@"stdDecls"] : @{};
    NSString* lib = library.length ? library.stringByDeletingPathExtension : @"a library";
    // A name comes once in an interface, so the order here does not matter;
    // across libraries the first one read keeps it.
    for (NSString* n in [sd.allKeys sortedArrayUsingSelector:@selector(compare:)])
        if ([hidden containsObject:n] && [sd[n] isKindOfClass:[NSString class]])
            {
            [sHiddenFiles addObject:sd[n]];
            [XTDiagnosticEngine noteHiddenName:n file:sd[n] library:lib];
            }
    }

// A library this pass imports keeps declarations of standard-library file
// `file` to itself (#1823).
+ (BOOL)hidesStdFile:(NSString*)file
    {
    return [sHiddenFiles containsObject:file];
    }

// A plugin host (#1853): adopts the slots of libRuntime's classes for plugin
// hosts and their plugins. As the port's IfaceImport.setPluginUnit.
static BOOL sPluginUnit = NO;
+ (void)setPluginUnit:(BOOL)b
    {
    sPluginUnit = b;
    }

+ (NSDictionary*)slotsFromJSON:(NSString*)json
    {
    NSDictionary* root = [XTInterfaceImporter rootFromJSON:json];
    if (![root isKindOfClass:[NSDictionary class]])
        return @{};
    // Not a hidden class's or protocol's (#1674): a class of the unit's own of
    // that name numbers its own slots.
    NSSet<NSString*>* hidden = [self hiddenStdIn:root key:json];
    NSDictionary* methodSlots = root[@"methodSlots"] ?: @{};
    NSDictionary* protocolSlots = root[@"protocolSlots"] ?: @{};
    if (hidden.count)
        {
        NSMutableArray<NSString*>* classNames = [NSMutableArray array];
        for (NSDictionary* c in (root[@"classes"] ?: @[]))
            if ([c[@"name"] isKindOfClass:[NSString class]])
                [classNames addObject:c[@"name"]];
        NSMutableDictionary* ms = [NSMutableDictionary dictionary];
        for (NSString* k in methodSlots)
            {
            NSString* owner = [self slotOwner:k classes:classNames];
            if (!owner || ![hidden containsObject:owner])
                ms[k] = methodSlots[k];
            }
        methodSlots = ms;
        NSMutableDictionary* ps = [NSMutableDictionary dictionary];
        for (NSString* k in protocolSlots)
            if (![hidden containsObject:k])
                ps[k] = protocolSlots[k];
        protocolSlots = ps;
        }
    // libRuntime's classes for plugin hosts and their plugins (#1853): their
    // slots are adopted by such a unit alone; any other numbers its own
    // copies' slots, as before. As the port.
    NSDictionary* ambientSlots = root[@"ambientSlots"] ?: @{};
    NSArray* forPlugins = sPluginUnit ? @[] : ([root[@"pluginSharedClasses"] isKindOfClass:[NSArray class]]
                                               ? root[@"pluginSharedClasses"] : @[]);
    if (forPlugins.count)
        {
        NSMutableDictionary* as = [NSMutableDictionary dictionary];
        for (NSString* k in ambientSlots)
            if (![self slotOwner:k classes:forPlugins])
                as[k] = ambientSlots[k];
        ambientSlots = as;
        NSMutableDictionary* ps = [NSMutableDictionary dictionary];
        for (NSString* k in protocolSlots)
            if (![forPlugins containsObject:k])
                ps[k] = protocolSlots[k];
        protocolSlots = ps;
        }
    return @{@"protocolSlots" : protocolSlots,
             @"methodSlots" : methodSlots,
             // The slots the library assumed for classes it does NOT export
             // — the ambient prelude ones. Absent in an interface written
             // before 091, which simply means no assumption to honour.
             @"ambientSlots" : ambientSlots};
    }

+ (NSArray<XTASTNode*>*)declarationsFromJSON:(NSString*)json
                               intoTypeTable:(XTTypeTable*)tt
    {
    NSDictionary* root = [XTInterfaceImporter rootFromJSON:json];
    if (![root isKindOfClass:[NSDictionary class]])
        return @[];

    // What the library keeps to itself is not declared here (#1674).
    NSSet<NSString*>* hidden = [self hiddenStdIn:root key:json];
    NSArray* jClasses = [self shown:root[@"classes"] key:@"name" hidden:hidden];
    NSArray* jProtocols = [self shown:root[@"protocols"] key:@"name" hidden:hidden];
    NSArray* jEnums = [self shown:root[@"enums"] key:@"name" hidden:hidden];
    NSArray* jStructs = [self shown:root[@"structs"] key:@"name" hidden:hidden];
    NSArray* jFunctions = [self shown:root[@"functions"] key:@"name" hidden:hidden];
    NSArray* jGlobals = root[@"globals"] ?: @[];
    NSArray* jTypedefs = [self shown:root[@"typedefs"] key:@"name" hidden:hidden];
    NSArray* jCategories = [self shown:root[@"categories"] key:@"host" hidden:hidden];
    // The block signatures the interface's types name (#1622), absent from
    // an interface that names none.
    NSArray* jBlocks = root[@"blocks"] ?: @[];

    // Collect protocol names up front (typeFromString needs them).
    NSMutableSet<NSString*>* protos = [NSMutableSet set];
    for (NSDictionary* p in jProtocols)
        if (p[@"name"])
            [protos addObject:p[@"name"]];

    // Pass 1 — register class/protocol type markers so every name resolves while we
    // build the declarations (and so the importing source can name them).
    for (NSDictionary* c in jClasses)
        {
        NSString* nm = c[@"name"];
        if (nm.length && ![tt isTypeName:nm])
            [tt registerType:[[XTType alloc] initWithKind:XTTypeKindClass displayName:nm] forName:nm];
        }
    // A block's per-signature base class is a class to every type that names
    // it (`Blk$void$K$P*`), whether or not this unit spells the signature.
    for (NSDictionary* b in jBlocks)
        {
        NSString* nm = b[@"name"];
        if ([nm hasPrefix:@"Blk$"] && ![tt isTypeName:nm])
            [tt registerType:[[XTType alloc] initWithKind:XTTypeKindClass displayName:nm] forName:nm];
        }
    for (NSString* pn in protos)
        {
        if (![tt isTypeName:pn])
            {
            XTType* marker = [[XTType alloc] initWithKind:XTTypeKindClass displayName:pn];
            marker.protocolConstraint = pn;
            [tt registerType:marker forName:pn];
            }
        }

    // Structs, in two passes. Shells FIRST, with no fields, so a field whose type
    // is another imported struct (or a pointer back to this one) resolves while we
    // are still building them — otherwise the order of the JSON would decide whether
    // a library's types imported correctly.
    NSMutableDictionary<NSString*, XTStructType*>* shells = [NSMutableDictionary dictionary];
    for (NSDictionary* sd in jStructs)
        {
        NSString* nm = sd[@"name"];
        if (nm.length == 0)
            continue;
        XTType* existing = [tt typeForName:nm];
        if ([existing isKindOfClass:[XTStructType class]])
            continue; // source wins
        XTStructType* shell = [XTStructType structNamed:nm fields:@[]];
        [tt registerType:shell forName:nm];
        shells[nm] = shell;
        }
    for (NSDictionary* sd in jStructs)
        {
        XTStructType* shell = shells[sd[@"name"] ?: @""];
        if (!shell)
            continue;
        NSMutableArray<XTStructField*>* fs = [NSMutableArray array];
        for (NSDictionary* f in (sd[@"fields"] ?: @[]))
            {
            XTType* ft = [self typeFromString:f[@"type"] tt:tt protos:protos];
            [fs addObject:[[XTStructField alloc] initWithName:(f[@"name"] ?: @"")
                                                         type:ft]];
            }
        [shell replaceFields:fs];                 // recomputes byteOffsets at the target's widths
        shell.packed = [sd[@"packed"] boolValue]; // absent (older iface) -> NO
        }

    // The enum TYPE, not just its constants. The constants imported (as a synthesised
    // enum decl) but the type name did not, so `MColor c = M_RED;` could not be spelled
    // — the parser had never heard of MColor.
    for (NSDictionary* e in jEnums)
        {
        NSString* nm = e[@"name"];
        if (nm.length == 0 || [tt isTypeName:nm])
            continue;
        [tt registerType:[XTEnumType enumNamed:nm members:@{}] forName:nm];
        }
    // Type aliases.
    for (NSDictionary* td in jTypedefs)
        {
        NSString* nm = td[@"name"];
        if (nm.length == 0 || [tt isTypeName:nm])
            continue;
        XTType* target = [self typeFromString:td[@"target"] tt:tt protos:protos];
        if (target)
            [tt registerType:target forName:nm];
        }

    XTSourceLocation* loc = [XTSourceLocation locationWithFilename:@"<imported>" line:0 column:0];
    NSMutableArray<XTASTNode*>* decls = [NSMutableArray array];

    // Each block signature, for the parser to make its base class from (the
    // base is per unit, as for a signature the unit spells; see
    // XTParser+Blocks). Once every type it may name is registered.
    for (NSDictionary* b in jBlocks)
        {
        NSString* nm = b[@"name"];
        if (![nm hasPrefix:@"Blk$"] || tt.importedBlockBases[nm])
            continue;
        XTMethodDeclNode* sig = [self methodFrom:b tt:tt protos:protos location:loc];
        tt.importedBlockBases[nm] = @[ sig.returnTypes.firstObject ?: [XTType voidType], sig.parameters ];
        }

    // Free functions and globals: body-less / initialiser-less declarations, which the
    // backend emits as external symbols for the linker to resolve against the .so.
    for (NSDictionary* f in jFunctions)
        {
        NSString* nm = f[@"name"];
        if (nm.length == 0)
            continue;
        // One that returns a block (#1622): `auto b = f();` binds a block.
        NSString* r0 = [(f[@"returns"] ?: @[]) firstObject];
        if ([r0 hasPrefix:@"Blk$"] && [r0 hasSuffix:@"*"] && !tt.importedBlockFnRets[nm])
            tt.importedBlockFnRets[nm] = [self typeFromString:r0 tt:tt protos:protos];
        NSMutableArray<XTParamNode*>* params = [NSMutableArray array];
        for (NSDictionary* pd in (f[@"params"] ?: @[]))
            {
            XTType* pt = [self typeFromString:[self spellingOf:pd] tt:tt protos:protos];
            XTParamNode* pn = [[XTParamNode alloc] initWithType:pt name:(pd[@"name"] ?: @"") location:loc];
            pn.isSecret = [pd[@"secret"] boolValue];   // `secret:` (#1605)
            [params addObject:pn];
            }
        NSMutableArray<XTType*>* rets = [NSMutableArray array];
        for (NSString* r in [self returnsOf:f])
            [rets addObject:[self typeFromString:r tt:tt protos:protos]];
        if (rets.count == 0)
            [rets addObject:[XTType voidType]];
        XTFunctionDeclNode* proto =
            [[XTFunctionDeclNode alloc] initWithName:nm
                                         returnTypes:rets
                                          parameters:params
                                           isVarArgs:[f[@"varargs"] boolValue]
                                                body:nil
                                            location:loc];
        proto.mangledName = f[@"symbol"] ?: nm;
        proto.isExtern = [f[@"extern"] boolValue];
        proto.isInterfaceImport = YES;
        proto.byValueReturn = [f[@"byValue"] boolValue];
        proto.throwsError = [f[@"throws"] boolValue];
        proto.isSecretResult = [f[@"secretResult"] boolValue];   // `secret:` (#1605)
        [decls addObject:proto];
        }
    // The library's public globals (#1635): an external declaration of each,
    // with the type the library gives it, where the library exports every one
    // it lists (`globalsExported`). An older library's list named globals it
    // did not export, and declares nothing. As the port's readGlobals.
    if ([root[@"globalsExported"] boolValue])
        for (NSDictionary* g in jGlobals)
            {
            NSString* nm = g[@"name"];
            if (nm.length == 0)
                continue;
            XTVariableDeclNode* vd =
                [[XTVariableDeclNode alloc] initWithName:nm
                                                    type:[self typeFromString:[self spellingOf:g] tt:tt protos:protos]
                                             initialiser:nil
                                                location:loc];
            vd.isGlobal = YES;
            vd.isExternalGlobal = YES;
            vd.isInterfaceImport = YES;
            [decls addObject:vd];
            }

    // Pass 2 — build the declaration nodes.
    for (NSDictionary* p in jProtocols)
        {
        NSMutableArray<XTMethodDeclNode*>* methods = [NSMutableArray array];
        for (NSDictionary* m in (p[@"methods"] ?: @[]))
            [methods addObject:[self methodFrom:m tt:tt protos:protos location:loc]];
        XTProtocolDeclNode* pd = [[XTProtocolDeclNode alloc] initWithName:(p[@"name"] ?: @"") methods:methods location:loc];
        pd.isExternal = YES;
        [decls addObject:pd];
        }
    for (NSDictionary* e in jEnums)
        {
        NSMutableArray<XTEnumMemberNode*>* members = [NSMutableArray array];
        for (NSDictionary* mem in (e[@"members"] ?: @[]))
            {
            NSNumber* v = mem[@"value"];
            XTEnumMemberNode* em = [[XTEnumMemberNode alloc] initWithName:(mem[@"name"] ?: @"")
                                                            explicitValue:v
                                                                 location:loc];
            // resolvedValue too, NOT just explicitValue. The C-library import path sets
            // both; this one set only the latter, so every imported xtc enum constant
            // evaluated to 0 — and did so quietly, because 0 is a perfectly good u16.
            em.resolvedValue = v.longLongValue;
            [members addObject:em];
            }
        [decls addObject:[[XTEnumDeclNode alloc] initWithName:(e[@"name"] ?: @"") members:members location:loc]];
        }
    for (NSDictionary* c in jClasses)
        {
        NSMutableArray<XTVariableDeclNode*>* ivars = [NSMutableArray array];
        for (NSDictionary* v in (c[@"ivars"] ?: @[]))
            {
            XTType* vt = [self typeFromString:[self spellingOf:v] tt:tt protos:protos];
            XTVariableDeclNode* vd = [[XTVariableDeclNode alloc] initWithName:(v[@"name"] ?: @"")
                                                                         type:vt
                                                                  initialiser:nil
                                                                     location:loc];
            vd.accessLevel = [XTInterfaceImporter accessOf:v]; // #943; none = public
            vd.isReadonly = [v[@"readonly"] boolValue];
            vd.isImported = YES;
            [ivars addObject:vd];
            }
        // Its public static fields (#1991), each the library's global, as
        // `Class.field`. An interface written before them has none. As the port.
        for (NSDictionary* v in (c[@"statics"] ?: @[]))
            {
            XTType* vt = [self typeFromString:[self spellingOf:v] tt:tt protos:protos];
            XTVariableDeclNode* vd = [[XTVariableDeclNode alloc] initWithName:(v[@"name"] ?: @"")
                                                                         type:vt
                                                                  initialiser:nil
                                                                     location:loc];
            vd.isStatic = YES;
            vd.accessLevel = XTAccessPublic;
            vd.isImported = YES;
            [ivars addObject:vd];
            }
        NSMutableArray<XTMethodDeclNode*>* methods = [NSMutableArray array];
        for (NSDictionary* m in (c[@"methods"] ?: @[]))
            [methods addObject:[self methodFrom:m tt:tt protos:protos location:loc]];
        NSString* parent = c[@"parent"];
        if (parent.length == 0)
            parent = nil;
        XTClassDeclNode* cd = [[XTClassDeclNode alloc] initWithName:(c[@"name"] ?: @"")
                                                         parentName:parent
                                                      protocolNames:(c[@"protocols"] ?: @[])
                                                      ivars:ivars
                                                            methods:methods
                                                           location:loc];
        cd.isExternal = YES; // bodies live in the .so — register externs, don't emit
        // Instantiated where it is defined: no static-init guard for it here.
        if ([c[@"instantiated"] boolValue])
            cd.usedByNew = YES;
        // Its library defines its $dealloc (#1707).
        if ([c[@"dealloc"] boolValue])
            cd.hasDealloc = YES;
        [decls addObject:cd];
        }
    // What the module added to classes it imported (2026-11-01): each record
    // becomes an external category on its host, merged by sema like any
    // other — so the host's own module must be imported too, which sema says
    // in so many words when it is not.
    for (NSDictionary* g in jCategories)
        {
        NSMutableArray<XTMethodDeclNode*>* methods = [NSMutableArray array];
        for (NSDictionary* m in (g[@"methods"] ?: @[]))
            [methods addObject:[self methodFrom:m tt:tt protos:protos location:loc]];
        XTClassDeclNode* cd = [[XTClassDeclNode alloc] initWithName:(g[@"host"] ?: @"")
                                                         parentName:nil
                                                      protocolNames:@[]
                                                      ivars:@[]
                                                            methods:methods
                                                           location:loc];
        cd.categoryName = @"";
        cd.isExternal = YES;
        [decls addObject:cd];
        }
    return decls;
    }

+ (NSString*)globalAbiSymbol:(NSString*)name type:(NSString*)type
    {
    uint32_t h = 2166136261u;
    const char* t = type.UTF8String ?: "";
    for (; *t; t++)
        h = (h ^ (uint8_t)*t) * 16777619u;
    return [NSString stringWithFormat:@"__xcc_global_abi_%@_%08x", name, h];
    }

+ (NSDictionary<NSString*, NSString*>*)globalTypesFromJSON:(NSString*)json
    {
    NSDictionary* root = [XTInterfaceImporter rootFromJSON:json];
    NSMutableDictionary<NSString*, NSString*>* out = [NSMutableDictionary dictionary];
    if (![root isKindOfClass:[NSDictionary class]] || ![root[@"globalsExported"] boolValue])
        return out;
    for (NSDictionary* g in (root[@"globals"] ?: @[]))
        if ([g[@"name"] length])
            out[g[@"name"]] = g[@"type"] ?: @"";
    return out;
    }

// A class's layout, as text, from its own record alone: its name and its
// parent's name; its fields, name and type, in order; its methods, static or
// not, with their parameter and result types, in order, which with the
// parent's fix its method slots. Not the parent's layout: the parent's record
// is in some interfaces and not others, and one class has one check, whichever
// interface or object it is read from. A client refers to the check of each
// ancestor of a class it names too (injectGlobalAbi), so a changed parent is
// still refused. Not the slot numbers the interface lists: an interface
// written on its own (--emit-iface) lists fewer than one an object writes, for
// the same class. `byName`, `slots` and `depth` are unused. As the port's
// classLayoutSig.
static NSString* classLayoutSig(NSDictionary* c, NSDictionary* byName, NSDictionary* slots, unsigned depth)
    {
    NSString* n = [c[@"name"] isKindOfClass:[NSString class]] ? c[@"name"] : @"";
    NSString* parent = [c[@"parent"] isKindOfClass:[NSString class]] ? c[@"parent"] : @"";
    NSMutableString* out = [NSMutableString stringWithFormat:@"%@(%@){", n, parent];
    for (NSDictionary* iv in (c[@"ivars"] ?: @[]))
        [out appendFormat:@"%@:%@;", iv[@"name"] ?: @"", iv[@"type"] ?: @""];
    [out appendString:@"}["];
    for (NSDictionary* m in (c[@"methods"] ?: @[]))
        {
        [out appendFormat:@"%@%@(", [m[@"static"] boolValue] ? @"static " : @"", m[@"name"] ?: @""];
        NSArray* ps = m[@"params"] ?: @[];
        for (NSUInteger j = 0; j < ps.count; j++)
            [out appendFormat:@"%@%@", j ? @"," : @"", ps[j][@"type"] ?: @""];
        [out appendString:@")"];
        NSArray* rs = m[@"returns"] ?: @[];
        for (NSUInteger j = 0; j < rs.count; j++)
            if ([rs[j] isKindOfClass:[NSString class]])
                [out appendFormat:@"%@%@", j ? @"," : @"", rs[j]];
        [out appendString:@";"];
        }
    [out appendString:@"]"];
    return out;
    }

+ (NSDictionary<NSString*, NSString*>*)classLayoutSymbolsFromRoot:(NSDictionary*)root
    {
    NSArray* cs = [root isKindOfClass:[NSDictionary class]] ? root[@"classes"] : nil;
    return [self classLayoutSymbolsOf:([cs isKindOfClass:[NSArray class]] ? cs : @[])];
    }

// libRuntime's layout checks (#1784, #1782): its own classes' and those of
// the standard-library files it carries (its interface's `bindable`
// records), which a C or C++ object compiled for libRuntimeSupport refers to
// in a program that takes libRuntime. As the port's runtimeLayoutSymbols.
+ (NSDictionary<NSString*, NSString*>*)runtimeLayoutSymbolsFromRoot:(NSDictionary*)root
    {
    if (![root isKindOfClass:[NSDictionary class]])
        return @{};
    NSMutableArray* all = [NSMutableArray array];
    if ([root[@"classes"] isKindOfClass:[NSArray class]])
        [all addObjectsFromArray:root[@"classes"]];
    NSDictionary* bd = [root[@"bindable"] isKindOfClass:[NSDictionary class]] ? root[@"bindable"] : nil;
    for (NSString* f in [bd.allKeys sortedArrayUsingSelector:@selector(compare:)])
        {
        NSDictionary* e = bd[f];
        if ([e isKindOfClass:[NSDictionary class]] && [e[@"classes"] isKindOfClass:[NSArray class]])
            [all addObjectsFromArray:e[@"classes"]];
        }
    return [self classLayoutSymbolsOf:all];
    }

// Each class's layout check, by name, for the class records `cs` (a parent
// among them is part of its layout; of two records of one name, the later
// counts). As the port's classLayoutSymbolsOf.
+ (NSDictionary<NSString*, NSString*>*)classLayoutSymbolsOf:(NSArray*)cs
    {
    NSMutableDictionary<NSString*, NSString*>* out = [NSMutableDictionary dictionary];
    NSMutableDictionary* byName = [NSMutableDictionary dictionary];
    for (NSDictionary* c in cs)
        if ([c[@"name"] length])
            byName[c[@"name"]] = c;
    for (NSDictionary* c in cs)
        {
        NSString* n = c[@"name"];
        if (!n.length)
            continue;
        const char* sig = classLayoutSig(c, byName, nil, 0).UTF8String;
        uint64_t h = 14695981039346656037ull;
        for (; *sig; sig++)
            h = (h ^ (uint8_t)*sig) * 1099511628211ull;
        out[n] = [NSString stringWithFormat:@"__xcc_class_layout_%@_%016llx", n, (unsigned long long)h];
        }
    return out;
    }

@end
