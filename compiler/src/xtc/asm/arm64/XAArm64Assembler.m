#import "XAArm64Assembler.h"
#import "XAGasString.h"
#import "XTRegexCompat.h"
#import "XTDwarfWriter.h"
#include <stdlib.h>
#include <errno.h>

@implementation XAArm64Fixup
@end

// ─────────────────────────── small parse helpers ───────────────────────────

static NSError *asmErr(NSString *fmt, ...) {
    va_list ap; va_start(ap, fmt);
    NSString *m = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    return [NSError errorWithDomain:@"XAArm64" code:1
                           userInfo:@{NSLocalizedDescriptionKey: m}];
}

/****************************************************************************\
|* Reject a data-processing instruction whose register operands are not all
|* the same width.
|*
|* arm64 has no `lsr x0, x1, w2` — the operands of a plain register form share
|* the destination's width, and `sf` is encoded once for the whole
|* instruction. Parsing each operand's width and then encoding only the
|* destination's silently produced that instruction anyway: the backend emitted
|* it for a 64-bit shift whose count was a `u8`, this assembler accepted it, and
|* clang rejected the same text outright. An assembler that is laxer than the
|* one people cross-check against is a place bugs hide.
|*
|* NOT applied to the extended-register form (`add x0, x1, w2, uxtw`), where a
|* narrower Rm is the entire point, nor to the SP forms that imply uxtx/uxtw.
|* @return YES when the widths agree; fills `error` and returns NO otherwise.
\****************************************************************************/
static BOOL xaSameWidth(NSString *mn, BOOL a, BOOL b, NSError **error) {
    if (a == b) return YES;
    if (error) *error = asmErr(@"%@: operand width mismatch — %@ and %@ registers "
                               @"cannot be mixed in this form", mn,
                               a ? @"x" : @"w", b ? @"x" : @"w");
    return NO;
}


// Register: returns YES on success; *num 0-31, *is64 for X, *isSP for sp/wsp.
static BOOL parseReg(NSString *s, int *num, BOOL *is64, BOOL *isSP) {
    s = [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    *isSP = NO;
    if ([s isEqualToString:@"sp"])  { *num = 31; *is64 = YES; *isSP = YES; return YES; }
    if ([s isEqualToString:@"wsp"]) { *num = 31; *is64 = NO;  *isSP = YES; return YES; }
    if ([s isEqualToString:@"xzr"]) { *num = 31; *is64 = YES; return YES; }
    if ([s isEqualToString:@"wzr"]) { *num = 31; *is64 = NO;  return YES; }
    if ([s isEqualToString:@"fp"])  { *num = 29; *is64 = YES; return YES; }
    if ([s isEqualToString:@"lr"])  { *num = 30; *is64 = YES; return YES; }
    if (s.length < 2) return NO;
    unichar c = [s characterAtIndex:0];
    if (c != 'w' && c != 'x') return NO;
    NSString *rest = [s substringFromIndex:1];
    NSScanner *sc = [NSScanner scannerWithString:rest];
    int n; if (![sc scanInt:&n] || ![sc isAtEnd] || n < 0 || n > 30) return NO;
    *num = n; *is64 = (c == 'x'); return YES;
}

// Immediate "#..." (also bare number). Handles 0x hex, negatives, '_' digit seps.
static BOOL parseImm(NSString *s, int64_t *out) {
    s = [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if ([s hasPrefix:@"#"]) s = [s substringFromIndex:1];
    s = [s stringByReplacingOccurrencesOfString:@"_" withString:@""];
    if (s.length == 0) return NO;
    BOOL neg = NO;
    if ([s hasPrefix:@"-"]) { neg = YES; s = [s substringFromIndex:1]; }
    // strtoull rather than NSScanner: scanUnsignedLongLong: / the atEnd property
    // differ between Apple Foundation and GNUstep; the C library parses integers
    // identically on both.
    const char *cs = s.UTF8String;
    int base = ([s hasPrefix:@"0x"] || [s hasPrefix:@"0X"]) ? 16 : 10;
    char *endp = NULL;
    errno = 0;
    unsigned long long v = strtoull(base == 16 ? cs + 2 : cs, &endp, base);
    if (errno != 0 || (base == 16 && endp == cs + 2) || endp == cs || *endp != '\0') return NO;
    *out = neg ? -(int64_t)v : (int64_t)v;
    return YES;
}

// Scalar FP/SIMD register: s/d (also b/h/q). *sz: 0=b 1=h 2=s 3=d 4=q.
static BOOL parseFReg(NSString *s, int *num, int *sz) {
    s = [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if (s.length < 2) return NO;
    unichar c = [s characterAtIndex:0];
    int z; switch (c) { case 'b':z=0;break; case 'h':z=1;break; case 's':z=2;break;
                        case 'd':z=3;break; case 'q':z=4;break; default: return NO; }
    NSScanner *sc = [NSScanner scannerWithString:[s substringFromIndex:1]];
    int n; if (![sc scanInt:&n] || ![sc isAtEnd] || n < 0 || n > 31) return NO;
    *num = n; *sz = z; return YES;
}

// Vector register `vN.<arr>` (NEON). *size: 0=b 1=h 2=s 3=d; *q: 1 for the
// 128-bit arrangements (16b/8h/4s/2d). Returns NO if not a vN.arr operand.
static BOOL parseVReg(NSString *s, int *num, int *size, int *q) {
    s = [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if (![s hasPrefix:@"v"]) return NO;
    NSArray *p = [s componentsSeparatedByString:@"."]; if (p.count!=2) return NO;
    NSScanner *sc=[NSScanner scannerWithString:[p[0] substringFromIndex:1]];
    int n; if(![sc scanInt:&n]||![sc isAtEnd]||n<0||n>31) return NO;
    static NSDictionary *A; if(!A) A=@{@"8b":@[@0,@0],@"16b":@[@0,@1],@"4h":@[@1,@0],@"8h":@[@1,@1],
        @"2s":@[@2,@0],@"4s":@[@2,@1],@"1d":@[@3,@0],@"2d":@[@3,@1]};
    NSArray *a=A[p[1]]; if(!a) return NO;
    *num=n; *size=[a[0] intValue]; *q=[a[1] intValue]; return YES;
}

// Vector element `vN.<t>[i]` (a lane of one register), e.g. `v2.s[1]`. *size:
// 0=b 1=h 2=s 3=d; *idx the lane index. Returns NO if not a vN.<t>[i] operand.
static BOOL parseVElem(NSString *s, int *num, int *size, int *idx) {
    s = [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if (![s hasPrefix:@"v"]) return NO;
    NSRange dot=[s rangeOfString:@"."], lb=[s rangeOfString:@"["], rb=[s rangeOfString:@"]"];
    if (dot.location==NSNotFound||lb.location==NSNotFound||rb.location==NSNotFound
        || !(dot.location<lb.location && lb.location<rb.location)) return NO;
    NSScanner *sc=[NSScanner scannerWithString:[s substringWithRange:NSMakeRange(1,dot.location-1)]];
    int n; if(![sc scanInt:&n]||![sc isAtEnd]||n<0||n>31) return NO;
    NSString *ty=[s substringWithRange:NSMakeRange(dot.location+1,lb.location-dot.location-1)];
    int sz; if([ty isEqualToString:@"b"])sz=0; else if([ty isEqualToString:@"h"])sz=1;
    else if([ty isEqualToString:@"s"])sz=2; else if([ty isEqualToString:@"d"])sz=3; else return NO;
    NSScanner *ic=[NSScanner scannerWithString:[s substringWithRange:NSMakeRange(lb.location+1,rb.location-lb.location-1)]];
    int i; if(![ic scanInt:&i]||![ic isAtEnd]||i<0) return NO;
    *num=n; *size=sz; *idx=i; return YES;
}

// Strip an end-of-line comment (`//` — our backend, or `;` — clang's arm64
// output), respecting double-quoted strings so a `;`/`//` inside .asciz survives.
// A pair's offset is a signed 7-bit count of access-sized units: a multiple of
// the access size, within -64..63 of them. Masking it wrapped
// `stp x29, x30, [sp, #-528]!` round to a small positive offset.
static BOOL pairOffsetOk(int64_t off, int scale, NSError **error) {
    if (off & ((1LL << scale) - 1)) { if(error)*error=asmErr(@"ldp/stp offset is not a multiple of the access size"); return NO; }
    int64_t n = off >> scale;
    if (n < -64 || n > 63) { if(error)*error=asmErr(@"ldp/stp offset out of range (reaches -64..63 times the access size)"); return NO; }
    return YES;
}

static NSString *stripComment(NSString *l) {
    BOOL inStr = NO;
    for (NSUInteger i=0;i<l.length;i++) {
        unichar c=[l characterAtIndex:i];
        if (inStr && c=='\\') { i++; continue; }   // \" stays inside the string
        if (c=='"') inStr=!inStr;
        else if (!inStr) {
            if (c==';') return [l substringToIndex:i];
            if (c=='/' && i+1<l.length && [l characterAtIndex:i+1]=='/') return [l substringToIndex:i];
        }
    }
    return l;
}

// Split "op1, op2, [x, #y]" on commas at bracket-depth 0.
// Collapse whitespace around the `@` of a `sym@PAGE` / `sym@PAGEOFF` modifier.
// xtc's inline-asm capture re-tokenises the body and, because `@` is the language's
// pointer operator, re-emits `_g@PAGE` as `_g @ PAGE`. clang tolerates the spaces;
// we must too — otherwise `bare` (the symbol before `@`) keeps a trailing space,
// never matches the defined symbol, and the adrp/add resolve to 0 (a wild store).
static NSString *normPageMod(NSString *op) {
    if ([op rangeOfString:@"@"].location == NSNotFound) return op;
    static NSRegularExpression *re; static dispatch_once_t once;
    dispatch_once(&once, ^{
        re = [NSRegularExpression regularExpressionWithPattern:@"\\s*@\\s*PAGE" options:0 error:NULL];
    });
    return XTRegexReplace(re, op, @"@PAGE");
}

static NSArray<NSString *> *splitOperands(NSString *s) {
    NSMutableArray *out = [NSMutableArray array];
    int depth = 0; NSUInteger start = 0;
    for (NSUInteger i = 0; i < s.length; i++) {
        unichar c = [s characterAtIndex:i];
        if (c == '[') depth++;
        else if (c == ']') depth--;
        else if (c == ',' && depth == 0) {
            [out addObject:normPageMod([[s substringWithRange:NSMakeRange(start, i - start)]
                stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]])];
            start = i + 1;
        }
    }
    NSString *last = normPageMod([[s substringFromIndex:start]
        stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]]);
    if (last.length) [out addObject:last];
    return out;
}

// condition mnemonic (after "b.") -> 4-bit code
static int condCode(NSString *cc) {
    static NSDictionary *m; static dispatch_once_t once;
    dispatch_once(&once, ^{ m = @{@"eq":@0,@"ne":@1,@"cs":@2,@"hs":@2,@"cc":@3,@"lo":@3,
        @"mi":@4,@"pl":@5,@"vs":@6,@"vc":@7,@"hi":@8,@"ls":@9,@"ge":@10,@"lt":@11,
        @"gt":@12,@"le":@13,@"al":@14}; });
    NSNumber *n = m[cc]; return n ? n.intValue : -1;
}

// ─────────────────────────── the assembler ───────────────────────────

@implementation XAArm64Assembler {
    NSMutableArray<XAArm64Fixup *> *_fixups;
    NSMutableDictionary<NSString *, NSNumber *> *_symbols;
    NSMutableData *_data;
    NSMutableSet<NSString *> *_dataSymbolNames;
    NSMutableSet<NSString *> *_globalNames;
    NSMutableSet<NSString *> *_weakDefNames;   // `.weak_definition` names (#1696)
    // Bug 066: the __DATA,__mod_init_func pointer array, kept SEPARATE from
    // `_data` rather than folded into it. The writer describes it with its own
    // S_MOD_INIT_FUNC_POINTERS section — which is the whole mechanism: the same
    // bytes under a regular section are inert and dyld runs nothing.
    //
    // Separate rather than "the tail of _data" because the LINKER appends every
    // object's and archive's data after ours, so a tail range recorded here
    // would stop being the tail the moment anything else contributes data. The
    // linker appends this last and shifts these fixups to match.
    NSMutableData *_modInit;
    NSMutableArray<XAArm64Fixup *> *_modInitFixups;
    // `.comm` COMMON (tentative) symbols: name → @[size, log2align]. Unlike a
    // `.globl`+label these carry NO storage in THIS object — they are external
    // undefined-with-size, so the linker gives ONE zero-filled slot and every
    // unit binds to it (bug 169). A `.comm` used to become a private LOCAL def
    // in every unit, which is why shared globals read back zero cross-unit.
    NSMutableDictionary<NSString *, NSArray<NSNumber *> *> *_commonSymbols;
    NSMutableArray<NSArray *> *_largeCommons;   // over 4 GB, kept out of the data: @[name, size, align] (#646)
}

- (NSArray<XAArm64Fixup *> *)fixups { return _fixups ?: @[]; }
- (NSDictionary<NSString *, NSNumber *> *)symbols { return _symbols ?: @{}; }
- (NSData *)data { return _data ?: [NSData data]; }
- (NSSet<NSString *> *)dataSymbols { return _dataSymbolNames ?: [NSSet set]; }
- (NSSet<NSString *> *)globalSymbols { return _globalNames ?: [NSSet set]; }
- (NSSet<NSString *> *)weakDefinitionSymbols { return _weakDefNames ?: [NSSet set]; }
- (NSDictionary<NSString *, NSArray<NSNumber *> *> *)commonSymbols { return _commonSymbols ?: @{}; }
- (NSData *)modInitData { return _modInit ?: [NSData data]; }

// A single-unit IMAGE (executable/dylib) has no separate link stage, so its
// COMMON (`.comm`) symbols must be given real storage HERE — exactly the slot the
// final linker would allocate for a `-c` object's commons. Allocate each in
// __data and define it locally, then drop it from the common set. Called by every
// image path but `--object` (which keeps them as true commons). Sorted order so
// the reference and the self-hosted assembler lay them out identically.
- (NSArray<NSArray *> *)largeCommons {
    return _largeCommons ?: @[];
}
- (void)demoteCommonsToLocalData {
    if (!_commonSymbols.count) return;
    NSArray<NSString *> *names = [_commonSymbols.allKeys
        sortedArrayUsingSelector:@selector(compare:)];
    // arm64 code reaches its data with adrp, a page offset of ±4 GB, so the
    // data stays within 3.75 GB, the rest left for the code. Counted before
    // any is laid out (#1519). As the port's.
    // A common of 1 GiB or more is not counted: it goes after all other data,
    // reached through its GOT slot (#646).
    uint64_t total = _data.length;
    for (NSString *nm in names) {
        NSArray<NSNumber *> *info = _commonSymbols[nm];
        if (info[0].unsignedLongLongValue >= 0x40000000ull)
            continue;
        uint64_t al = 1ull << info[1].unsignedLongLongValue;
        total = ((total + al - 1) & ~(al - 1)) + info[0].unsignedLongLongValue;
    }
    if (total > 0xF0000000ull) {
        _demoteError = [NSString stringWithFormat:@"the program's global data is %llu bytes; arm64 code reaches its data within 4 GB, so it must stay under 3.75 GB: allocate the largest arrays with new T[n]",
                                                  (unsigned long long)total];
        return;
    }
    for (NSString *nm in names) {
        NSArray<NSNumber *> *info = _commonSymbols[nm];
        uint64_t sz = info[0].unsignedLongLongValue, alg = info[1].unsignedLongLongValue;
        uint64_t al = 1ull << alg;
        // 1 GiB or more: not data bytes; the ELF writer lays it after all
        // other data, reached through its GOT slot (#646). As the port's.
        if (sz >= 0x40000000ull) {
            if (!_largeCommons) _largeCommons = [NSMutableArray array];
            [_largeCommons addObject:@[nm, @(sz), @(al)]];
            continue;
        }
        if (al > _dataAlignment) _dataAlignment = (NSUInteger)al;
        while (_data.length % al) { uint8_t z = 0; [_data appendBytes:&z length:1]; }
        _symbols[nm] = @(_data.length); [_dataSymbolNames addObject:nm];
        [_data increaseLengthBy:(NSUInteger)sz];
    }
    [_commonSymbols removeAllObjects];
}
// The Mach-O image paths' alternative (bug 642): hand the COMMON symbols over
// as a list, @{name, size, align (log2)} in sorted order, and forget them. The
// link driver gives them zero-fill storage AFTER the mod-init tail — outside
// the data bytes, so the writer can describe them as __bss and the file does
// not carry them. Sorted for the same reason as above.
- (NSArray<NSDictionary *> *)takeCommons {
    NSMutableArray<NSDictionary *> *out = [NSMutableArray array];
    NSArray<NSString *> *names = [_commonSymbols.allKeys
        sortedArrayUsingSelector:@selector(compare:)];
    for (NSString *nm in names) {
        NSArray<NSNumber *> *info = _commonSymbols[nm];
        [out addObject:@{@"name": nm, @"size": info[0], @"align": info[1]}];
    }
    [_commonSymbols removeAllObjects];
    return out;
}
- (NSArray<XAArm64Fixup *> *)modInitFixups { return _modInitFixups ?: @[]; }

// Encode a memory addressing tail "[Xn]" / "[Xn, #imm]" / "[Xn, #imm]!" / "[Xn], #imm".
// Returns base reg in *rn, immediate in *imm, and index mode in *mode
// (0 = offset, 1 = pre-index, 2 = post-index).
static BOOL parseMem(NSArray<NSString *> *ops, NSUInteger memIdx,
                     int *rn, int64_t *imm, int *mode, NSError **err) {
    *imm = 0; *mode = 0;
    NSString *m = ops[memIdx];
    // `] !` is `]!` (#359): inline asm arrives re-spaced token by token, so a
    // pre-index operand written `[x1, #8]!` is `[ x1,#8 ] !`. As the port's.
    if ([m hasSuffix:@"!"]) {
        NSString *core = [[m substringToIndex:m.length - 1]
            stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if ([core hasSuffix:@"]"]) m = [core stringByAppendingString:@"!"];
    }
    BOOL is64, isSP;
    // post-index: "[Xn]" is one operand, "#imm" the next
    if (![m hasPrefix:@"["]) { if (err) *err = asmErr(@"expected [ in %@", m); return NO; }
    if ([m hasSuffix:@"]"] && memIdx + 1 < ops.count) {
        // "[Xn], #imm"  (post-index)
        NSString *inner = [m substringWithRange:NSMakeRange(1, m.length - 2)];
        if (!parseReg(inner, rn, &is64, &isSP)) { if (err) *err = asmErr(@"bad base %@", inner); return NO; }
        if (!parseImm(ops[memIdx + 1], imm)) { if (err) *err = asmErr(@"bad post imm"); return NO; }
        *mode = 2; return YES;
    }
    BOOL pre = NO;
    NSString *body = m;
    if ([body hasSuffix:@"]!"]) { pre = YES; body = [body substringToIndex:body.length - 2]; body = [body substringFromIndex:1]; }
    else if ([body hasSuffix:@"]"]) { body = [body substringWithRange:NSMakeRange(1, body.length - 2)]; }
    else { if (err) *err = asmErr(@"unterminated mem %@", m); return NO; }
    NSArray *parts = splitOperands(body);
    if (parts.count < 1) { if (err) *err = asmErr(@"empty mem"); return NO; }
    if (!parseReg(parts[0], rn, &is64, &isSP)) { if (err) *err = asmErr(@"bad base %@", parts[0]); return NO; }
    if (parts.count >= 2) { if (!parseImm(parts[1], imm)) { if (err) *err = asmErr(@"bad offset %@", parts[1]); return NO; } }
    *mode = pre ? 1 : 0;
    return YES;
}

// add/sub/adds/subs immediate (handles LSL #12 for values that are n<<12)
static BOOL encAddSubImm(uint32_t base, NSArray *ops, uint32_t *out, NSError **err) {
    int rd, rn; BOOL d64, n64, dSP, nSP;
    if (!parseReg(ops[0], &rd, &d64, &dSP) || !parseReg(ops[1], &rn, &n64, &nSP)) {
        if (err) *err = asmErr(@"bad reg"); return NO; }
    // The immediate form has ONE width bit (sf), taken from Rd — a mixed
    // spelling like `add x10, w16, #1` is invalid AArch64, and encoding it
    // from Rd alone silently reads the X view of the source (blewit's #8
    // followup). Reject, as the reference assembler does. (SP registers
    // parse with their neighbour's width, so the SP forms pass unchanged.)
    if (d64 != n64) {
        if (err) *err = asmErr(@"add/sub width mismatch: %@ vs %@", ops[0], ops[1]);
        return NO;
    }
    int64_t imm; if (!parseImm(ops[2], &imm)) { if (err) *err = asmErr(@"bad imm %@", ops[2]); return NO; }
    uint32_t sh = 0;
    if (ops.count >= 4) {
        // EXPLICIT shift: `add Rd, Rn, #imm, lsl #12`. The immediate is then the
        // UNSHIFTED value — `#1, lsl #12` is 4096, not 1 — so it is taken as
        // written and the shift bit set, rather than divided down as the bare
        // spelling below is. Getting that backwards would encode 1 for 4096:
        // silently wrong code instead of a rejection, which is the worse bug.
        NSString *mod = [ops[3] stringByTrimmingCharactersInSet:
                            [NSCharacterSet whitespaceCharacterSet]];
        NSRange h = [mod rangeOfString:@"#"];
        int64_t amt = 0;
        if (![[mod lowercaseString] hasPrefix:@"lsl"] || h.location == NSNotFound
            || !parseImm([mod substringFromIndex:h.location], &amt)) {
            if (err) *err = asmErr(@"bad add/sub shift %@", ops[3]); return NO; }
        if (amt == 12) sh = 1;
        else if (amt != 0) {
            if (err) *err = asmErr(@"add/sub shift must be 0 or 12, got %lld", (long long)amt);
            return NO; }
        if (imm < 0 || imm > 0xFFF) {
            if (err) *err = asmErr(@"imm out of range %lld", (long long)imm); return NO; }
    } else if (imm < 0 || imm > 0xFFF) {
        if ((imm & 0xFFF) == 0 && (imm >> 12) >= 0 && (imm >> 12) <= 0xFFF) { sh = 1; imm >>= 12; }
        else { if (err) *err = asmErr(@"imm out of range %lld", (long long)imm); return NO; }
    }
    uint32_t sf = d64 ? 0x80000000u : 0;
    *out = base | sf | (sh << 22) | ((uint32_t)(imm & 0xFFF) << 10) | ((uint32_t)rn << 5) | (uint32_t)rd;
    return YES;
}

// AArch64 logical-immediate (bitmask) encoding -> N:immr:imms (13 bits). Ported
// from LLVM AArch64_AM::processLogicalImmediate. Returns NO if not encodable.
static BOOL isMask64(uint64_t v){ return v && (((v+1)&v)==0); }
static BOOL isShiftedMask64(uint64_t v){ return v && isMask64(((v-1)|v)); }
static BOOL encodeLogImm(uint64_t imm, int regSize, uint32_t *enc) {
    if (imm==0ULL || imm==~0ULL) return NO;
    if (regSize!=64 && (imm>>regSize!=0 || imm==(~0ULL>>(64-regSize)))) return NO;
    unsigned size=regSize;
    do { size/=2; uint64_t m=(1ULL<<size)-1; if((imm&m)!=((imm>>size)&m)){size*=2;break;} } while(size>2);
    uint64_t mask = ((uint64_t)-1LL) >> (64-size);
    imm &= mask;
    uint32_t cto, i;
    if (isShiftedMask64(imm)) { i=(uint32_t)__builtin_ctzll(imm); cto=(uint32_t)__builtin_ctzll(~(imm>>i)); }
    else { imm |= ~mask; if(!isShiftedMask64(~imm)) return NO;
        unsigned clo=(unsigned)__builtin_clzll(~imm); i=64-clo; cto=clo+(unsigned)__builtin_ctzll(~imm)-(64-size); }
    unsigned immr=(size-i)&(size-1);
    uint64_t nimms=~(uint64_t)(size-1)<<1; nimms|=(cto-1);
    uint32_t N=((nimms>>6)&1)^1;
    *enc=(N<<12)|(immr<<6)|(uint32_t)(nimms&0x3f);
    return YES;
}

// data-processing 3-source (madd/msub/umaddl/smaddl); mul/umull/smull pass ra=31
// Split an atomic mnemonic into (operation, ordering, width): `ldaddalh` is
// prefix "ld" + op "add" + acquire-release + halfword. The width suffix is
// peeled BEFORE the ordering, because `l` (release) and `b`/`h` can both end the
// mnemonic and only that order is unambiguous. Returns NO if `mn` doesn't start
// with `prefix`; *body is then untouched, so a non-atomic `ldr`/`ldp` falls
// through to the ordinary load handlers.
//   *sizeBits: 0=byte, 1=halfword, left at -1 when the width comes from the
//   register (w→2, x→3) instead of the mnemonic.
static BOOL xaSplitAtomic(NSString *mn, NSString *prefix, NSString **body,
                          uint32_t *A, uint32_t *R, int *sizeBits) {
    if (![mn hasPrefix:prefix]) return NO;
    NSString *t = [mn substringFromIndex:prefix.length];
    if      ([t hasSuffix:@"b"]) { *sizeBits = 0; t = [t substringToIndex:t.length-1]; }
    else if ([t hasSuffix:@"h"]) { *sizeBits = 1; t = [t substringToIndex:t.length-1]; }
    if      ([t hasSuffix:@"al"]) { *A = 1; *R = 1; t = [t substringToIndex:t.length-2]; }
    else if ([t hasSuffix:@"a"])  { *A = 1;         t = [t substringToIndex:t.length-1]; }
    else if ([t hasSuffix:@"l"])  { *R = 1;         t = [t substringToIndex:t.length-1]; }
    *body = t;
    return YES;
}

static uint32_t encMul(uint32_t base, int rd, int rn, int rm, int ra) {
    return base | ((uint32_t)rm << 16) | ((uint32_t)ra << 10) | ((uint32_t)rn << 5) | (uint32_t)rd;
}

// ── SME / streaming SVE: exactly the instructions the matrix kernel is built from
//    (docs: simd-sme-plan). Base opcodes from clang's assembler, fields OR'd in.
//    Returns 1 with *out set, 0 when the line is not one of these, -1 on a bad
//    operand (with *error set).  ──
// all-digits, non-empty, at most 3 digits -> 1 with *v set
static int xaDigits(NSString *s, int *v) {
    if (s.length == 0 || s.length > 3) return 0;
    int n = 0;
    for (NSUInteger i = 0; i < s.length; i++) {
        unichar c = [s characterAtIndex:i];
        if (c < '0' || c > '9') return 0;
        n = n * 10 + (c - '0');
    }
    *v = n;
    return 1;
}
static int xaPReg(NSString *s, int *num, int *size) {
    // p<n>[.b|.h|.s|.d] or p<n>/z|/m; size -1 when absent
    NSString *t = [s lowercaseString];
    if (![t hasPrefix:@"p"] || t.length < 2) return 0;
    NSUInteger i = 1; int n = 0, digits = 0;
    while (i < t.length && isdigit([t characterAtIndex:i])) { n = n * 10 + ([t characterAtIndex:i] - '0'); i++; digits++; }
    if (!digits || n > 15) return 0;
    NSString *tail = [t substringFromIndex:i];
    int sz = -1;
    if ([tail isEqualToString:@".b"]) sz = 0; else if ([tail isEqualToString:@".h"]) sz = 1;
    else if ([tail isEqualToString:@".s"]) sz = 2; else if ([tail isEqualToString:@".d"]) sz = 3;
    else if (!([tail isEqualToString:@""] || [tail isEqualToString:@"/z"] || [tail isEqualToString:@"/m"])) return 0;
    *num = n; if (size) *size = sz;
    return 1;
}
static int xaZReg(NSString *s, int *num, int *size) {
    // z<n>.<b|h|s|d>
    NSString *t = [[s lowercaseString] stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"{} "]];
    if (![t hasPrefix:@"z"] || t.length < 4 || [t hasPrefix:@"za"]) return 0;
    NSRange dot = [t rangeOfString:@"."];
    if (dot.location == NSNotFound) return 0;
    int n;
    if (!xaDigits([t substringWithRange:NSMakeRange(1, dot.location - 1)], &n)) return 0;
    NSString *e = [t substringFromIndex:dot.location + 1];
    int sz = [e isEqualToString:@"b"] ? 0 : [e isEqualToString:@"h"] ? 1 : [e isEqualToString:@"s"] ? 2 : [e isEqualToString:@"d"] ? 3 : -1;
    if (sz < 0 || n > 31) return 0;
    *num = n; *size = sz;
    return 1;
}
// za<t><h|v>.<s|d>[w<12..15>, <off>]  (braces optional)
static int xaZASlice(NSString *s, int *tile, int *vert, int *size, int *rs, int *off) {
    NSString *t = [[s lowercaseString] stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"{} "]];
    if (![t hasPrefix:@"za"] || t.length < 6) return 0;
    NSUInteger i = 2; int n = 0, d = 0;
    while (i < t.length && isdigit([t characterAtIndex:i])) { n = n * 10 + ([t characterAtIndex:i] - '0'); i++; d++; }
    if (!d || i >= t.length) return 0;
    unichar hv = [t characterAtIndex:i++];
    if (hv != 'h' && hv != 'v') return 0;
    if (i + 2 > t.length || [t characterAtIndex:i] != '.') return 0;
    unichar e = [t characterAtIndex:i + 1];
    int sz = e == 's' ? 2 : e == 'd' ? 3 : -1;
    if (sz < 0) return 0;
    NSRange lb = [t rangeOfString:@"["], rb = [t rangeOfString:@"]"];
    if (lb.location != i + 2 || rb.location != t.length - 1) return 0;
    NSArray *parts = [[t substringWithRange:NSMakeRange(lb.location + 1, rb.location - lb.location - 1)] componentsSeparatedByString:@","];
    if (parts.count != 2) return 0;
    NSString *w = [parts[0] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    NSString *o = [parts[1] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if ([o hasPrefix:@"#"]) o = [o substringFromIndex:1];
    int wn, ov;
    if (![w hasPrefix:@"w"] || !xaDigits([w substringFromIndex:1], &wn) || !xaDigits(o, &ov)) return 0;
    if (wn < 12 || wn > 15) return 0;
    int maxTile = sz == 2 ? 3 : 7, maxOff = sz == 2 ? 3 : 1;
    if (n > maxTile || ov > maxOff) return 0;
    *tile = n; *vert = hv == 'v'; *size = sz; *rs = wn - 12; *off = ov;
    return 1;
}
// [xn] or [xn, xm, lsl #k]; *rm = -1 for the first form
static int xaSveMem(NSString *s, int *rn, int *rm, int *lsl) {
    if (![s hasPrefix:@"["] || ![s hasSuffix:@"]"]) return 0;
    NSArray *parts = [[s substringWithRange:NSMakeRange(1, s.length - 2)] componentsSeparatedByString:@","];
    int n, m; BOOL w64, sp;
    if (!parseReg([parts[0] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]], &n, &w64, &sp) || !w64) return 0;
    *rn = n; *rm = -1; *lsl = 0;
    if (parts.count == 1) return 1;
    if (parts.count != 3) return 0;
    if (!parseReg([parts[1] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]], &m, &w64, &sp) || !w64 || sp) return 0;
    NSString *sh = [[parts[2] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] lowercaseString];
    if (![sh hasPrefix:@"lsl"]) return 0;
    sh = [[sh substringFromIndex:3] stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" #"]];
    int k;
    if (!xaDigits(sh, &k)) return 0;
    *rm = m; *lsl = k;
    return 1;
}
static int xaEncodeSME(NSString *mn, NSArray<NSString *> *ops, uint32_t *out, NSError **error) {
    #define SMEBAD(...) do { if (error) *error = asmErr(__VA_ARGS__); return -1; } while (0)
    // `mrs Xt, DIT`, `msr DIT, Xt`, `msr DIT, #0|1`: FEAT_DIT, which a
    // `:constantTime` function sets (#1040, rule 6). As the port.
    if (ops.count == 2 && ([mn isEqualToString:@"mrs"] || [mn isEqualToString:@"msr"])) {
        BOOL rd = [mn isEqualToString:@"mrs"];
        NSString *sr = [[ops[rd ? 1 : 0] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] lowercaseString];
        if ([sr isEqualToString:@"dit"]) {
            NSString *o = [ops[rd ? 0 : 1] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
            if (!rd && [o hasPrefix:@"#"]) {
                NSString *v = [[o substringFromIndex:1] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
                if ([v isEqualToString:@"0"] || [v isEqualToString:@"1"]) {
                    *out = 0xD503405Fu | ((uint32_t)([v isEqualToString:@"1"] ? 1 : 0) << 8);
                    return 1;
                }
                SMEBAD(@"%@: DIT takes #0 or #1", mn);
            }
            int r; BOOL is64, isSP;
            if (!parseReg(o, &r, &is64, &isSP) || !is64 || isSP) SMEBAD(@"%@: DIT moves through an x register", mn);
            *out = (rd ? 0xD53B42A0u : 0xD51B42A0u) | (uint32_t)r;
            return 1;
        }
    }
    if ([mn isEqualToString:@"smstart"] || [mn isEqualToString:@"smstop"]) {
        // msr svcr: CRm = (sm|za mask)<<1 | on
        int on = [mn isEqualToString:@"smstart"];
        int mask = 3;
        if (ops.count == 1) {
            NSString *o = [ops[0] lowercaseString];
            if ([o isEqualToString:@"sm"]) mask = 1; else if ([o isEqualToString:@"za"]) mask = 2; else SMEBAD(@"%@: bad operand %@", mn, ops[0]);
        } else if (ops.count) SMEBAD(@"%@ takes at most one operand", mn);
        *out = 0xD503407Fu | ((uint32_t)(mask << 1 | on) << 8);
        return 1;
    }
    if ([mn isEqualToString:@"ptrue"]) {
        int pd, sz;
        if (ops.count != 1 || !xaPReg(ops[0], &pd, &sz) || sz < 0 || pd > 15) SMEBAD(@"ptrue: bad operands");
        *out = 0x2518E3E0u | ((uint32_t)sz << 22) | (uint32_t)pd;
        return 1;
    }
    if ([mn isEqualToString:@"whilelt"] || [mn isEqualToString:@"whilelo"]) {
        int pd, sz, rn, rm; BOOL n64, m64, sp;
        if (ops.count != 3 || !xaPReg(ops[0], &pd, &sz) || sz < 0 || pd > 15
            || !parseReg(ops[1], &rn, &n64, &sp) || !parseReg(ops[2], &rm, &m64, &sp) || n64 != m64)
            SMEBAD(@"%@: bad operands", mn);
        uint32_t u = [mn isEqualToString:@"whilelo"] ? 0x800u : 0;
        *out = 0x25200400u | u | ((uint32_t)sz << 22) | ((uint32_t)rm << 16) | ((uint32_t)(n64 ? 1 : 0) << 12)
             | ((uint32_t)rn << 5) | (uint32_t)pd;
        return 1;
    }
    if ([mn isEqualToString:@"cntb"] || [mn isEqualToString:@"cnth"] || [mn isEqualToString:@"cntw"] || [mn isEqualToString:@"cntd"]) {
        int rd; BOOL d64, sp;
        if (ops.count != 1 || !parseReg(ops[0], &rd, &d64, &sp) || !d64 || sp) SMEBAD(@"%@: bad operand", mn);
        uint32_t sz = [mn isEqualToString:@"cntb"] ? 0 : [mn isEqualToString:@"cnth"] ? 1 : [mn isEqualToString:@"cntw"] ? 2 : 3;
        *out = 0x0420E3E0u | (sz << 22) | (uint32_t)rd;
        return 1;
    }
    if ([mn isEqualToString:@"zero"]) {
        // zero {za} / {zaN.s, …} / {zaN.d, …}: an 8-bit mask of 64-bit tiles
        NSString *all = [[[ops componentsJoinedByString:@","] lowercaseString]
            stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"{} "]];
        uint32_t mask = 0;
        for (NSString *raw in [all componentsSeparatedByString:@","]) {
            NSString *t = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
            if ([t isEqualToString:@"za"]) { mask |= 0xFF; continue; }
            NSRange dot = [t rangeOfString:@"."];
            if (![t hasPrefix:@"za"] || dot.location == NSNotFound) SMEBAD(@"zero: bad tile %@", t);
            int n;
            if (!xaDigits([t substringWithRange:NSMakeRange(2, dot.location - 2)], &n)) SMEBAD(@"zero: bad tile %@", t);
            NSString *e = [t substringFromIndex:dot.location + 1];
            if ([e isEqualToString:@"d"] && n <= 7) mask |= 1u << n;
            else if ([e isEqualToString:@"s"] && n <= 3) mask |= 0x11u << n;
            else if ([e isEqualToString:@"h"] && n <= 1) mask |= 0x55u << n;
            else if ([e isEqualToString:@"b"] && n == 0) mask |= 0xFF;
            else SMEBAD(@"zero: bad tile %@", t);
        }
        *out = 0xC0080000u | mask;
        return 1;
    }
    BOOL isLd = [mn isEqualToString:@"ld1w"] || [mn isEqualToString:@"ld1d"];
    BOOL isSt = [mn isEqualToString:@"st1w"] || [mn isEqualToString:@"st1d"];
    if (isLd || isSt) {
        BOOL dw = [mn hasSuffix:@"d"];
        int pg, psz, rn, rm, lsl;
        if (ops.count != 3 || !xaPReg(ops[1], &pg, &psz) || pg > 7 || !xaSveMem(ops[2], &rn, &rm, &lsl))
            SMEBAD(@"%@: bad operands", mn);
        if (isLd != [[ops[1] lowercaseString] hasSuffix:@"/z"]) SMEBAD(@"%@: predicate must be %@", mn, isLd ? @"/z" : @"plain");
        if (rm >= 0 && lsl != (dw ? 3 : 2)) SMEBAD(@"%@: index must be lsl #%d", mn, dw ? 3 : 2);
        int tile, vert, tsz, rs, off;
        if (xaZASlice(ops[0], &tile, &vert, &tsz, &rs, &off)) {
            if (tsz != (dw ? 3 : 2)) SMEBAD(@"%@: tile element size", mn);
            uint32_t base = dw ? (isLd ? 0xE0C00000u : 0xE0E00000u) : (isLd ? 0xE0800000u : 0xE0A00000u);
            uint32_t za = dw ? ((uint32_t)tile << 1 | (uint32_t)off) : ((uint32_t)tile << 2 | (uint32_t)off);
            *out = base | ((uint32_t)(rm < 0 ? 31 : rm) << 16) | ((uint32_t)vert << 15) | ((uint32_t)rs << 13)
                 | ((uint32_t)pg << 10) | ((uint32_t)rn << 5) | za;
            return 1;
        }
        int zt, zsz;
        if (!xaZReg(ops[0], &zt, &zsz) || zsz != (dw ? 3 : 2)) SMEBAD(@"%@: bad register list %@", mn, ops[0]);
        uint32_t base;
        if (rm < 0) base = dw ? (isLd ? 0xA5E0A000u : 0xE5E0E000u) : (isLd ? 0xA540A000u : 0xE540E000u);
        else base = (dw ? (isLd ? 0xA5E04000u : 0xE5E04000u) : (isLd ? 0xA5404000u : 0xE5404000u)) | ((uint32_t)rm << 16);
        *out = base | ((uint32_t)pg << 10) | ((uint32_t)rn << 5) | (uint32_t)zt;
        return 1;
    }
    if (([mn isEqualToString:@"mov"] || [mn isEqualToString:@"mova"]) && ops.count == 3
        && [[ops[2] lowercaseString] hasPrefix:@"za"]) {
        // mov Zd.T, Pg/m, ZA<t><h|v>.T[Ws, off]  (tile slice to vector)
        int zd, zsz, pg, psz, tile, vert, tsz, rs, off;
        if (!xaZReg(ops[0], &zd, &zsz) || !xaPReg(ops[1], &pg, &psz) || pg > 7
            || ![[ops[1] lowercaseString] hasSuffix:@"/m"] || !xaZASlice(ops[2], &tile, &vert, &tsz, &rs, &off) || zsz != tsz)
            SMEBAD(@"%@: bad operands", mn);
        uint32_t za = tsz == 3 ? ((uint32_t)tile << 1 | (uint32_t)off) : ((uint32_t)tile << 2 | (uint32_t)off);
        *out = 0xC0020000u | ((uint32_t)tsz << 22) | ((uint32_t)vert << 15) | ((uint32_t)rs << 13) | ((uint32_t)pg << 10)
             | (za << 5) | (uint32_t)zd;
        return 1;
    }
    if ([mn isEqualToString:@"fcmuo"]) {
        // fcmuo Pd.T, Pg/z, Zn.T, Zm.T  (T = s or d): lanes where either is NaN
        int pd, sd, pg, sg, zn, zm, s1, s2;
        if (ops.count != 4 || !xaPReg(ops[0], &pd, &sd) || !xaPReg(ops[1], &pg, &sg) || pg > 7
            || ![[ops[1] lowercaseString] hasSuffix:@"/z"] || !xaZReg(ops[2], &zn, &s1) || !xaZReg(ops[3], &zm, &s2)
            || (sd != 2 && sd != 3) || s1 != sd || s2 != sd)
            SMEBAD(@"fcmuo: bad operands");
        *out = 0x6500C000u | ((uint32_t)sd << 22) | ((uint32_t)zm << 16) | ((uint32_t)pg << 10) | ((uint32_t)zn << 5)
             | (uint32_t)pd;
        return 1;
    }
    // SVE integer forms the NaN scan uses. Each is taken only when its first
    // operand is a Z (or P) register, so the scalar and NEON and/mov/umax are
    // untouched.
    {
        int z0n, z0s;
        BOOL firstZ = ops.count >= 2 && xaZReg(ops[0], &z0n, &z0s) && ![[ops[0] lowercaseString] hasPrefix:@"za"];
        // and Zdn.T, Zdn.T, #bitmask  /  mov|dupm Zd.T, #imm
        BOOL isAnd = [mn isEqualToString:@"and"] && firstZ && ops.count == 3 && [ops[2] hasPrefix:@"#"];
        BOOL isMovI = ([mn isEqualToString:@"mov"] || [mn isEqualToString:@"dupm"]) && firstZ && ops.count == 2
                      && [ops[1] hasPrefix:@"#"];
        if (isAnd || isMovI) {
            int64_t v;
            if (!parseImm(isAnd ? ops[2] : ops[1], &v) || (z0s != 2 && z0s != 3))
                SMEBAD(@"%@: bad immediate", mn);
            if (isAnd) {
                int zn, zs;
                if (!xaZReg(ops[1], &zn, &zs) || zn != z0n || zs != z0s) SMEBAD(@"and: Zdn must repeat");
            }
            if (isMovI && [mn isEqualToString:@"mov"] && v >= -128 && v <= 127) {
                // DUP (immediate), unshifted
                *out = 0x2538C000u | ((uint32_t)z0s << 22) | (((uint32_t)v & 0xFFu) << 5) | (uint32_t)z0n;
                return 1;
            }
            uint64_t u = (uint64_t)v;
            if (z0s == 2) {
                if (v < 0 || v > 0xFFFFFFFFLL) SMEBAD(@"%@: immediate out of range", mn);
                u = (u & 0xFFFFFFFFULL) | (u << 32); // the 32-bit pattern, replicated
            }
            uint32_t bm;
            if (!encodeLogImm(u, 64, &bm)) SMEBAD(@"%@: not a bitmask immediate", mn);
            *out = (isAnd ? 0x05800000u : 0x05C00000u) | (bm << 5) | (uint32_t)z0n;
            return 1;
        }
        if ([mn isEqualToString:@"umax"] && firstZ && ops.count == 4) {
            // umax Zdn.T, Pg/m, Zdn.T, Zm.T
            int pg, ps, zn, zs, zm, ms;
            if (!xaPReg(ops[1], &pg, &ps) || pg > 7 || ![[ops[1] lowercaseString] hasSuffix:@"/m"]
                || !xaZReg(ops[2], &zn, &zs) || zn != z0n || zs != z0s || !xaZReg(ops[3], &zm, &ms) || ms != z0s)
                SMEBAD(@"umax: bad operands");
            *out = 0x04090000u | ((uint32_t)z0s << 22) | ((uint32_t)pg << 10) | ((uint32_t)zm << 5) | (uint32_t)z0n;
            return 1;
        }
    }
    if ([mn isEqualToString:@"cmphi"]) {
        // cmphi Pd.T, Pg/z, Zn.T, Zm.T
        int pd, sd, pg, sg, zn, s1, zm, s2;
        if (ops.count != 4 || !xaPReg(ops[0], &pd, &sd) || sd < 0 || !xaPReg(ops[1], &pg, &sg) || pg > 7
            || ![[ops[1] lowercaseString] hasSuffix:@"/z"] || !xaZReg(ops[2], &zn, &s1) || !xaZReg(ops[3], &zm, &s2)
            || s1 != sd || s2 != sd)
            SMEBAD(@"cmphi: bad operands");
        *out = 0x24001010u | ((uint32_t)sd << 22) | ((uint32_t)zm << 16) | ((uint32_t)pg << 10) | ((uint32_t)zn << 5)
             | (uint32_t)pd;
        return 1;
    }
    if ([mn isEqualToString:@"rdsvl"]) {
        // rdsvl Xd, #imm (-32..31): imm times the streaming vector length in bytes
        // the immediate is `#` and an optional `-` before plain digits
        int rd, mag; BOOL d64, sp;
        NSString *im = ops.count == 2 ? ops[1] : @"";
        BOOL neg = [im hasPrefix:@"#-"];
        if (ops.count != 2 || !parseReg(ops[0], &rd, &d64, &sp) || !d64 || sp || ![im hasPrefix:@"#"]
            || !xaDigits([im substringFromIndex:neg ? 2 : 1], &mag) || mag > (neg ? 32 : 31))
            SMEBAD(@"rdsvl: bad operands");
        int64_t imm = neg ? -(int64_t)mag : mag;
        *out = 0x04BF5800u | ((uint32_t)(imm & 0x3F) << 5) | (uint32_t)rd;
        return 1;
    }
    if ([mn isEqualToString:@"pfalse"]) {
        // pfalse Pd.B
        int pd, sd;
        if (ops.count != 1 || !xaPReg(ops[0], &pd, &sd) || sd != 0)
            SMEBAD(@"pfalse: bad operand");
        *out = 0x2518E400u | (uint32_t)pd;
        return 1;
    }
    if ([mn isEqualToString:@"orr"] && ops.count == 4 && [[ops[0] lowercaseString] hasPrefix:@"p"]) {
        // orr Pd.B, Pg/z, Pn.B, Pm.B (the predicate form; the scalar and NEON
        // forms never name a p register)
        int pd, sd, pg, sg, pn, sn, pm, sm;
        if (!xaPReg(ops[0], &pd, &sd) || sd != 0 || !xaPReg(ops[1], &pg, &sg) || ![[ops[1] lowercaseString] hasSuffix:@"/z"]
            || !xaPReg(ops[2], &pn, &sn) || sn != 0 || !xaPReg(ops[3], &pm, &sm) || sm != 0)
            SMEBAD(@"orr: bad predicate operands");
        *out = 0x25804000u | ((uint32_t)pm << 16) | ((uint32_t)pg << 10) | ((uint32_t)pn << 5) | (uint32_t)pd;
        return 1;
    }
    if ([mn isEqualToString:@"ptest"]) {
        // ptest Pg, Pn.B: Z clear when any lane of Pn active under Pg is set
        int pg, sg, pn, sn;
        if (ops.count != 2 || !xaPReg(ops[0], &pg, &sg) || sg != -1 || !xaPReg(ops[1], &pn, &sn) || sn != 0
            || [[ops[0] lowercaseString] hasSuffix:@"/z"] || [[ops[0] lowercaseString] hasSuffix:@"/m"])
            SMEBAD(@"ptest: bad operands");
        *out = 0x2550C000u | ((uint32_t)pg << 10) | ((uint32_t)pn << 5);
        return 1;
    }
    // The integer kernel's forms (private:docs/Design/simd-sme-plan.md).
    // Base opcodes from clang's assembler, fields OR'd in.
    {
        // smopa/umopa/usmopa/sumopa ZAda.s, Pn/m, Pm/m, Zn.b, Zm.b (four to a
        // word); smopa/umopa ZAda.s, …, Zn.h, Zm.h (SME2, two to a word);
        // smopa/umopa ZAda.d, …, Zn.h, Zm.h (I16I64)
        NSDictionary *mopa = @{@"smopa":@0, @"umopa":@1, @"usmopa":@2, @"sumopa":@3};
        if (mopa[mn]) {
            if (ops.count != 5) SMEBAD(@"%@ needs 5 operands", mn);
            NSString *t = [ops[0] lowercaseString];
            NSRange dot = [t rangeOfString:@"."];
            if (![t hasPrefix:@"za"] || dot.location == NSNotFound) SMEBAD(@"%@: bad tile %@", mn, ops[0]);
            int tile;
            if (!xaDigits([t substringWithRange:NSMakeRange(2, dot.location - 2)], &tile)) SMEBAD(@"%@: bad tile %@", mn, ops[0]);
            NSString *te = [t substringFromIndex:dot.location + 1];
            int tsz = [te isEqualToString:@"d"] ? 3 : [te isEqualToString:@"s"] ? 2 : -1;
            int pn, pm, zn, zm, s1, s2, s3, s4;
            if (tsz < 0 || tile > (tsz == 2 ? 3 : 7) || !xaPReg(ops[1], &pn, &s1) || !xaPReg(ops[2], &pm, &s2) || pn > 7 || pm > 7
                || !xaZReg(ops[3], &zn, &s3) || !xaZReg(ops[4], &zm, &s4) || s3 != s4)
                SMEBAD(@"%@: bad operands", mn);
            int kind = [mopa[mn] intValue];
            uint32_t base;
            if (tsz == 2 && s3 == 0) base = (uint32_t[]){0xA0800000u, 0xA1A00000u, 0xA1800000u, 0xA0A00000u}[kind];
            else if (tsz == 2 && s3 == 1 && kind < 2) base = kind ? 0xA1800008u : 0xA0800008u;
            else if (tsz == 3 && s3 == 1 && kind < 2) base = kind ? 0xA1E00000u : 0xA0C00000u;
            else SMEBAD(@"%@: no such form", mn);
            *out = base | ((uint32_t)zm << 16) | ((uint32_t)pm << 13) | ((uint32_t)pn << 10) | ((uint32_t)zn << 5) | (uint32_t)tile;
            return 1;
        }
        int z0n, z0s;
        BOOL firstZ = ops.count >= 2 && xaZReg(ops[0], &z0n, &z0s) && ![[ops[0] lowercaseString] hasPrefix:@"za"];
        // uzp1/uzp2/zip1/zip2 Zd.T, Zn.T, Zm.T (the SVE forms; NEON's name v registers)
        NSDictionary *perm = @{@"uzp1":@0x05206800u, @"uzp2":@0x05206C00u, @"zip1":@0x05206000u, @"zip2":@0x05206400u};
        if (perm[mn] && firstZ && ops.count == 3) {
            int zn, zm, s1, s2;
            if (!xaZReg(ops[1], &zn, &s1) || !xaZReg(ops[2], &zm, &s2) || s1 != z0s || s2 != z0s) SMEBAD(@"%@: bad operands", mn);
            *out = [perm[mn] unsignedIntValue] | ((uint32_t)z0s << 22) | ((uint32_t)zm << 16) | ((uint32_t)zn << 5) | (uint32_t)z0n;
            return 1;
        }
        // orr Zd.d, Zn.d, Zm.d (unpredicated, bitwise)
        if ([mn isEqualToString:@"orr"] && firstZ && ops.count == 3) {
            int zn, zm, s1, s2;
            if (!xaZReg(ops[1], &zn, &s1) || !xaZReg(ops[2], &zm, &s2) || z0s != 3 || s1 != 3 || s2 != 3) SMEBAD(@"orr: bad vector operands");
            *out = 0x04603000u | ((uint32_t)zm << 16) | ((uint32_t)zn << 5) | (uint32_t)z0n;
            return 1;
        }
        // lsl Zd.T, Zn.T, #shift (unpredicated)
        if ([mn isEqualToString:@"lsl"] && firstZ && ops.count == 3 && [ops[2] hasPrefix:@"#"]) {
            int zn, s1; int64_t v;
            if (!xaZReg(ops[1], &zn, &s1) || s1 != z0s || !parseImm(ops[2], &v) || v < 0 || v >= (8 << z0s)) SMEBAD(@"lsl: bad vector operands");
            uint32_t tsz = (uint32_t)((8 << z0s) + v);  // tszh:tszl:imm3 = element size + shift
            *out = 0x04209C00u | ((tsz >> 5) << 22) | (((tsz >> 3) & 3u) << 19) | ((tsz & 7u) << 16) | ((uint32_t)zn << 5) | (uint32_t)z0n;
            return 1;
        }
        // lsr Zd.T, Zn.T, #shift (unpredicated, 1..element bits)
        if ([mn isEqualToString:@"lsr"] && firstZ && ops.count == 3 && [ops[2] hasPrefix:@"#"]) {
            int zn, s1; int64_t v;
            if (!xaZReg(ops[1], &zn, &s1) || s1 != z0s || !parseImm(ops[2], &v) || v < 1 || v > (8 << z0s)) SMEBAD(@"lsr: bad vector operands");
            uint32_t tsz = (uint32_t)((16 << z0s) - v);  // tszh:tszl:imm3 = twice the element size - shift
            *out = 0x04209400u | ((tsz >> 5) << 22) | (((tsz >> 3) & 3u) << 19) | ((tsz & 7u) << 16) | ((uint32_t)zn << 5) | (uint32_t)z0n;
            return 1;
        }
        // fcvt Zd.S, Pg/m, Zn.H (the half in the low half of each word, widened)
        if ([mn isEqualToString:@"fcvt"] && firstZ && ops.count == 3) {
            int pg, ps, zn, zs;
            if (z0s != 2 || !xaPReg(ops[1], &pg, &ps) || pg > 7 || ![[ops[1] lowercaseString] hasSuffix:@"/m"]
                || !xaZReg(ops[2], &zn, &zs) || zs != 1)
                SMEBAD(@"fcvt: bad vector operands");
            *out = 0x6589A000u | ((uint32_t)pg << 10) | ((uint32_t)zn << 5) | (uint32_t)z0n;
            return 1;
        }
        // smax/smin Zdn.T, Pg/m, Zdn.T, Zm.T (umax is below, with the NaN scan's forms)
        if (([mn isEqualToString:@"smax"] || [mn isEqualToString:@"smin"]) && firstZ && ops.count == 4) {
            int pg, ps, zn, zs, zm, ms;
            if (!xaPReg(ops[1], &pg, &ps) || pg > 7 || ![[ops[1] lowercaseString] hasSuffix:@"/m"]
                || !xaZReg(ops[2], &zn, &zs) || zn != z0n || zs != z0s || !xaZReg(ops[3], &zm, &ms) || ms != z0s)
                SMEBAD(@"%@: bad operands", mn);
            *out = ([mn isEqualToString:@"smax"] ? 0x04080000u : 0x040A0000u) | ((uint32_t)z0s << 22) | ((uint32_t)pg << 10) | ((uint32_t)zm << 5) | (uint32_t)z0n;
            return 1;
        }
        // umaxv/smaxv/sminv Vd, Pg, Zn.T: the reduction to a scalar
        NSDictionary *redv = @{@"umaxv":@0x04092000u, @"smaxv":@0x04082000u, @"sminv":@0x040A2000u};
        if (redv[mn] && ops.count == 3) {
            NSString *vd = [ops[0] lowercaseString];
            int pg, ps, zn, zs, rd, vs;
            vs = [vd hasPrefix:@"b"] ? 0 : [vd hasPrefix:@"h"] ? 1 : [vd hasPrefix:@"s"] ? 2 : [vd hasPrefix:@"d"] ? 3 : -1;
            if (vs < 0 || !xaDigits([vd substringFromIndex:1], &rd) || rd > 31 || !xaPReg(ops[1], &pg, &ps) || ps != -1 || pg > 7
                || !xaZReg(ops[2], &zn, &zs) || zs != vs)
                SMEBAD(@"%@: bad operands", mn);
            *out = [redv[mn] unsignedIntValue] | ((uint32_t)zs << 22) | ((uint32_t)pg << 10) | ((uint32_t)zn << 5) | (uint32_t)rd;
            return 1;
        }
        // dup Zd.T, Wn|Xn (a scalar broadcast)
        if ([mn isEqualToString:@"dup"] && firstZ && ops.count == 2 && ![ops[1] hasPrefix:@"#"]) {
            int rn; BOOL r64, sp;
            if (!parseReg(ops[1], &rn, &r64, &sp) || sp) SMEBAD(@"dup: bad scalar operand");
            *out = 0x05203800u | ((uint32_t)z0s << 22) | ((uint32_t)rn << 5) | (uint32_t)z0n;
            return 1;
        }
        // mov|mova ZA<t><h|v>.T[Ws, off], Pg/m, Zn.T  (vector to tile slice)
        if (([mn isEqualToString:@"mov"] || [mn isEqualToString:@"mova"]) && ops.count == 3 && [[ops[0] lowercaseString] hasPrefix:@"za"]) {
            int tile, vert, tsz, rs, off, pg, psz, zn, zsz;
            if (!xaZASlice(ops[0], &tile, &vert, &tsz, &rs, &off) || !xaPReg(ops[1], &pg, &psz) || pg > 7
                || ![[ops[1] lowercaseString] hasSuffix:@"/m"] || !xaZReg(ops[2], &zn, &zsz) || zsz != tsz)
                SMEBAD(@"%@: bad operands", mn);
            uint32_t za = tsz == 3 ? ((uint32_t)tile << 1 | (uint32_t)off) : ((uint32_t)tile << 2 | (uint32_t)off);
            *out = 0xC0800000u | ((uint32_t)tsz << 22) | ((uint32_t)vert << 15) | ((uint32_t)rs << 13) | ((uint32_t)pg << 10)
                 | ((uint32_t)zn << 5) | za;
            return 1;
        }
    }
    if ([mn isEqualToString:@"fmopa"]) {
        // fmopa ZAda.T, Pn/m, Pm/m, Zn.T, Zm.T  (T = s or d)
        if (ops.count != 5) SMEBAD(@"fmopa needs 5 operands");
        NSString *t = [ops[0] lowercaseString];
        NSRange dot = [t rangeOfString:@"."];
        if (![t hasPrefix:@"za"] || dot.location == NSNotFound) SMEBAD(@"fmopa: bad tile %@", ops[0]);
        int tile;
        if (!xaDigits([t substringWithRange:NSMakeRange(2, dot.location - 2)], &tile)) SMEBAD(@"fmopa: bad tile %@", ops[0]);
        int tsz = [[t substringFromIndex:dot.location + 1] isEqualToString:@"d"] ? 3 : [[t substringFromIndex:dot.location + 1] isEqualToString:@"s"] ? 2 : -1;
        int pn, pm, zn, zm, s1, s2, s3, s4;
        if (tsz < 0 || tile > (tsz == 2 ? 3 : 7) || !xaPReg(ops[1], &pn, &s1) || !xaPReg(ops[2], &pm, &s2) || pn > 7 || pm > 7
            || !xaZReg(ops[3], &zn, &s3) || !xaZReg(ops[4], &zm, &s4) || s3 != tsz || s4 != tsz)
            SMEBAD(@"fmopa: bad operands");
        *out = (tsz == 2 ? 0x80800000u : 0x80C00000u) | ((uint32_t)zm << 16) | ((uint32_t)pm << 13) | ((uint32_t)pn << 10)
             | ((uint32_t)zn << 5) | (uint32_t)tile;
        return 1;
    }
    return 0;
    #undef SMEBAD
}

// The register number of `vN.<arr>` for exactly that arrangement, or -1.
static int vNumAs(NSString *s, NSString *arr) {
    s = [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if (![s hasPrefix:@"v"]) return -1;
    NSArray *p = [s componentsSeparatedByString:@"."];
    if (p.count != 2 || ![p[1] isEqualToString:arr] || [p[0] length] < 2) return -1;
    NSScanner *sc = [NSScanner scannerWithString:[p[0] substringFromIndex:1]];
    int n; if (![sc scanInt:&n] || ![sc isAtEnd] || n < 0 || n > 31) return -1;
    return n;
}

// The cryptography extension (FEAT_AES, FEAT_PMULL, FEAT_SHA256). Returns 1
// and the word for one of its mnemonics, -1 (with *error) for a bad operand,
// 0 for any other mnemonic.
//   aese/aesd/aesmc/aesimc Vd.16b, Vn.16b
//   pmull Vd.1q, Vn.1d, Vm.1d   pmull2 Vd.1q, Vn.2d, Vm.2d   (and .8h from .8b/.16b)
//   sha256h/sha256h2 Qd, Qn, Vm.4s   sha256su0 Vd.4s, Vn.4s   sha256su1 Vd.4s, Vn.4s, Vm.4s
static int xaEncodeCrypto(NSString *mn, NSArray<NSString *> *ops, uint32_t *w, NSError **error) {
    static NSDictionary *aes;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        aes = @{@"aese":@0x4E284800u,@"aesd":@0x4E285800u,@"aesmc":@0x4E286800u,@"aesimc":@0x4E287800u};
    });
    NSNumber *b = aes[mn];
    if (b) {
        int d = ops.count == 2 ? vNumAs(ops[0], @"16b") : -1;
        int n = ops.count == 2 ? vNumAs(ops[1], @"16b") : -1;
        if (d < 0 || n < 0) { if (error) *error = asmErr(@"aes takes Vd.16b, Vn.16b"); return -1; }
        *w = b.unsignedIntValue | ((uint32_t)n << 5) | (uint32_t)d;
        return 1;
    }
    BOOL p1 = [mn isEqualToString:@"pmull"], p2 = [mn isEqualToString:@"pmull2"];
    if (p1 || p2) {
        if (ops.count != 3) { if (error) *error = asmErr(@"pmull takes three registers"); return -1; }
        int d = vNumAs(ops[0], @"1q");
        uint32_t sz = 3;
        NSString *src = p2 ? @"2d" : @"1d";
        if (d < 0) { d = vNumAs(ops[0], @"8h"); sz = 0; src = p2 ? @"16b" : @"8b"; }
        int n = vNumAs(ops[1], src), m = vNumAs(ops[2], src);
        if (d < 0 || n < 0 || m < 0) { if (error) *error = asmErr(@"bad pmull arrangement"); return -1; }
        *w = 0x0E20E000u | ((uint32_t)(p2 ? 1 : 0) << 30) | (sz << 22) | ((uint32_t)m << 16) | ((uint32_t)n << 5) | (uint32_t)d;
        return 1;
    }
    BOOL h1 = [mn isEqualToString:@"sha256h"], h2 = [mn isEqualToString:@"sha256h2"];
    if (h1 || h2) {
        int d, dz, n, nz;
        int m = ops.count == 3 ? vNumAs(ops[2], @"4s") : -1;
        if (ops.count != 3 || !parseFReg(ops[0], &d, &dz) || !parseFReg(ops[1], &n, &nz) || dz != 4 || nz != 4 || m < 0) {
            if (error) *error = asmErr(@"sha256h takes Qd, Qn, Vm.4s");
            return -1;
        }
        *w = (h1 ? 0x5E004000u : 0x5E005000u) | ((uint32_t)m << 16) | ((uint32_t)n << 5) | (uint32_t)d;
        return 1;
    }
    if ([mn isEqualToString:@"sha256su0"]) {
        int d = ops.count == 2 ? vNumAs(ops[0], @"4s") : -1;
        int n = ops.count == 2 ? vNumAs(ops[1], @"4s") : -1;
        if (d < 0 || n < 0) { if (error) *error = asmErr(@"sha256su0 takes Vd.4s, Vn.4s"); return -1; }
        *w = 0x5E282800u | ((uint32_t)n << 5) | (uint32_t)d;
        return 1;
    }
    if ([mn isEqualToString:@"sha256su1"]) {
        int d = ops.count == 3 ? vNumAs(ops[0], @"4s") : -1;
        int n = ops.count == 3 ? vNumAs(ops[1], @"4s") : -1;
        int m = ops.count == 3 ? vNumAs(ops[2], @"4s") : -1;
        if (d < 0 || n < 0 || m < 0) { if (error) *error = asmErr(@"sha256su1 takes Vd.4s, Vn.4s, Vm.4s"); return -1; }
        *w = 0x5E006000u | ((uint32_t)m << 16) | ((uint32_t)n << 5) | (uint32_t)d;
        return 1;
    }
    return 0;
}

- (uint32_t)encodeLine:(NSString *)line
                    pc:(uint64_t)pc
               resolve:(uint32_t (^)(NSString *, BOOL *))resolve
                 error:(NSError **)error {
    // strip comment
    line = stripComment(line);
    line = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if (line.length == 0) { if (error) *error = asmErr(@"empty"); return 0; }

    // mnemonic = up to first whitespace
    NSRange sp = [line rangeOfCharacterFromSet:[NSCharacterSet whitespaceCharacterSet]];
    NSString *mn, *rest;
    if (sp.location == NSNotFound) { mn = line; rest = @""; }
    else { mn = [line substringToIndex:sp.location]; rest = [[line substringFromIndex:sp.location]
        stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]]; }
    NSArray<NSString *> *ops = splitOperands(rest);
    int rd, rn, rm, ra; BOOL d64, n64, m64, dSP, nSP, mSP;

    #define NEED(n) do { if (ops.count < (n)) { if(error)*error=asmErr(@"%@ needs %d ops",mn,(n)); return 0; } } while(0)
    #define REG(i,rr,w,ss) do { if(!parseReg(ops[i],&rr,&w,&ss)){if(error)*error=asmErr(@"bad reg %@",ops[i]);return 0;} } while(0)

    if ([mn isEqualToString:@".word"] || [mn isEqualToString:@".inst"]) {
        int64_t v = 0;
        if (ops.count != 1 || !parseImm(ops[0], &v) || v < 0 || v > 0xFFFFFFFFll) {
            if (error) *error = asmErr(@"%@ needs one 32-bit constant", mn);
            return 0;
        }
        return (uint32_t)v;
    }
    { uint32_t w = 0; int h = xaEncodeCrypto(mn, ops, &w, error); if (h < 0) return 0; if (h > 0) return w; }
    { uint32_t w = 0; int h = xaEncodeSME(mn, ops, &w, error); if (h < 0) return 0; if (h > 0) return w; }

    // ── NEON (Advanced SIMD) — dispatch before the scalar handlers, which share
    //    add/mul/f* mnemonics but take non-vector operands. Base opcodes derived
    //    byte-exact from clang (tests/asm-arm64/oracle-diff). Fields OR'd in:
    //    Q<<30, size<<22 (element size 0=b/1=h/2=s/3=d, or the 1-bit float sz),
    //    Rm<<16, Rn<<5, Rd.  ──
    {
        static NSDictionary *int3, *logic3, *float3, *misc2i, *misc2f, *red, *perm, *pairlp;
        static NSDictionary *widen3, *shrimm;
        static dispatch_once_t nonce;
        dispatch_once(&nonce, ^{
            // 3-same, element size from the arrangement (size<<22):
            int3 = @{@"add":@0x0E208400u,@"sub":@0x2E208400u,@"mul":@0x0E209C00u,
                     @"mla":@0x0E209400u,@"mls":@0x2E209400u,
                     @"smax":@0x0E206400u,@"smin":@0x0E206C00u,@"umax":@0x2E206400u,@"umin":@0x2E206C00u,
                     @"cmeq":@0x2E208C00u,@"cmgt":@0x0E203400u,@"cmge":@0x0E203C00u,
                     @"cmhi":@0x2E203400u,@"cmhs":@0x2E203C00u,
                     @"sshl":@0x0E204400u,@"ushl":@0x2E204400u,
                     @"saba":@0x0E207C00u,@"uaba":@0x2E207C00u,@"sabd":@0x0E207400u,@"uabd":@0x2E207400u};
            // logical 3-same — no size field (arrangement must be 8b/16b):
            logic3 = @{@"and":@0x0E201C00u,@"bic":@0x0E601C00u,@"orr":@0x0EA01C00u,
                       @"orn":@0x0EE01C00u,@"eor":@0x2E201C00u,
                       // bitwise select: bsl takes the mask in Vd, bit/bif in
                       // Vm (insert Vn's bits where the mask is set / clear).
                       @"bsl":@0x2E601C00u,@"bit":@0x2EA01C00u,@"bif":@0x2EE01C00u};
            // float 3-same — 1-bit sz at bit22 (0 for .2s/.4s, 1 for .2d):
            float3 = @{@"fadd":@0x0E20D400u,@"fsub":@0x0EA0D400u,@"fmul":@0x2E20DC00u,@"fdiv":@0x2E20FC00u,
                       @"fmla":@0x0E20CC00u,@"fmls":@0x0EA0CC00u,@"fmax":@0x0E20F400u,@"fmin":@0x0EA0F400u,
                       @"fcmeq":@0x0E20E400u,@"fcmgt":@0x2EA0E400u,@"fcmge":@0x2E20E400u,
                       // FADDP (vector): the P form is the base with bit 29 set,
                       // so its .4s is 0x6E20D400 (verified against the host
                       // assembler). Used by the float horizontal reduction.
                       @"faddp":@0x2E20D400u};
            // 2-reg misc, integer (size<<22):
            misc2i = @{@"neg":@0x2E20B800u,@"abs":@0x0E20B800u,@"not":@0x2E205800u,@"mvn":@0x2E205800u,
                       @"cnt":@0x0E205800u,@"rev64":@0x0E200800u,@"rev16":@0x0E201800u,@"rev32":@0x2E200800u,
                       // RBIT (vector): NOT with size 01, so .8b/.16b only, as NOT is.
                       @"rbit":@0x2E605800u};
            // 2-reg misc, float (1-bit sz at bit22):
            misc2f = @{@"fneg":@0x2EA0F800u,@"fabs":@0x0EA0F800u,@"scvtf":@0x0E21D800u,@"ucvtf":@0x2E21D800u,
                       @"fcvtzs":@0x0EA1B800u,@"fcvtzu":@0x2EA1B800u,@"frintz":@0x0EA19800u,
                       // FSQRT (vector): the P form (bit 29 set). Its .4s is
                       // 0x6EA1F800, verified against the host assembler.
                       @"fsqrt":@0x2EA1F800u};
            // across-lanes reduction (scalar Vd, vector Vn.T; size<<22):
            red = @{@"addv":@0x0E31B800u,@"saddlv":@0x0E303800u,@"uaddlv":@0x2E303800u,
                    @"smaxv":@0x0E30A800u,@"sminv":@0x0E31A800u,@"umaxv":@0x2E30A800u,@"uminv":@0x2E31A800u};
            // permute 3-same (size<<22):
            perm = @{@"zip1":@0x0E003800u,@"zip2":@0x0E007800u,@"uzp1":@0x0E001800u,
                     @"uzp2":@0x0E005800u,@"trn1":@0x0E002800u,@"trn2":@0x0E006800u};
            // pairwise add long: adds ADJACENT lanes of Vn and widens, so the
            // destination arrangement is HALF the lane count at twice the width
            // (`uaddlp v0.4s, v1.8h`). Both Q and size therefore come from the
            // SOURCE operand, not the destination as every table above takes
            // them — the one exception, and the reason this is its own case.
            // The vectoriser's widening-sum reduction emits it (bug 028).
            pairlp = @{@"saddlp":@0x0E202800u, @"uaddlp":@0x2E202800u};
            // widening 3-different: multiplies the lanes of Vn and Vm and
            // writes a destination of HALF the lane count at twice the width
            // (`umull v0.2d, v1.2s, v2.2s`). The `2` suffix is the same
            // instruction reading the HIGH half of its sources, which is
            // exactly what Q selects — so Q and size both come from the SOURCE,
            // as they do for pairlp, and the suffix must agree with Q.
            // The vectoriser's VMulHi emits the pair to build a 32x32 high half.
            widen3 = @{@"smull":@0x0E20C000u, @"umull":@0x2E20C000u,
                       @"smull2":@0x0E20C000u,@"umull2":@0x2E20C000u};
            // shift right by immediate. immh:immb holds (2*esize - shift), so
            // the encoded field GROWS as the shift shrinks, and a shift of 0 is
            // not encodable at all — callers emit a move instead.
            // usra: shift right and accumulate into Vd (a rotate's second half).
            shrimm = @{@"ushr":@0x2F000400u, @"sshr":@0x0F000400u, @"usra":@0x2F001400u};
        });
        int vd,vs,vq,vn2,vm2,t;
        BOOL op0vec = ops.count>=1 && parseVReg(ops[0],&vd,&vs,&vq);
        // dup Vd.T, Rn  (duplicate a GP reg across lanes)
        if (op0vec && [mn isEqualToString:@"dup"] && ops.count==2 && ![ops[1] hasPrefix:@"v"]) {
            BOOL w,sp; if(!parseReg(ops[1],&rn,&w,&sp)){if(error)*error=asmErr(@"bad dup src");return 0;}
            return 0x0E000C00u | ((uint32_t)vq<<30) | ((1u<<vs)<<16) | ((uint32_t)rn<<5) | (uint32_t)vd;
        }
        // mov Vd.T, Vn.T: the alias of orr Vd.T, Vn.T, Vn.T.
        if (op0vec && [mn isEqualToString:@"mov"] && ops.count==2 && parseVReg(ops[1],&vn2,&t,&t) && t == vq)
            return 0x0EA01C00u | ((uint32_t)vq<<30) | ((uint32_t)vn2<<16) | ((uint32_t)vn2<<5) | (uint32_t)vd;
        NSNumber *b;
        // The 16-bit floats' lanes (float sizes P1), byte-exact from clang.
        // FP16 arithmetic (three-same FP16, FEAT_FP16) on .4h/.8h: its own
        // encoding, which the float3 table's 1-bit size cannot spell.
        if (op0vec && vs == 1 && ops.count == 3 && parseVReg(ops[1],&vn2,&t,&t) && parseVReg(ops[2],&vm2,&t,&t)) {
            uint32_t hb = [mn isEqualToString:@"fadd"] ? 0x0E401400u : [mn isEqualToString:@"fsub"] ? 0x0EC01400u
                        : [mn isEqualToString:@"fmul"] ? 0x2E401C00u : [mn isEqualToString:@"fdiv"] ? 0x2E403C00u : 0;
            if (hb)
                return hb | ((uint32_t)vq<<30) | ((uint32_t)vm2<<16) | ((uint32_t)vn2<<5) | (uint32_t)vd;
        }
        if (op0vec && vs == 1 && ops.count == 2 && [mn isEqualToString:@"fsqrt"] && parseVReg(ops[1],&vn2,&t,&t))
            return 0x2EF9F800u | ((uint32_t)vq<<30) | ((uint32_t)vn2<<5) | (uint32_t)vd;
        // Widen and narrow between .4h/.8h and .4s: the `2` forms take or
        // write the high half, so Q comes from the 8-lane operand and must
        // agree with the suffix.
        if (op0vec && ops.count >= 2 && ([mn isEqualToString:@"fcvtl"] || [mn isEqualToString:@"fcvtl2"]
                                         || [mn isEqualToString:@"fcvtn"] || [mn isEqualToString:@"fcvtn2"]
                                         || [mn isEqualToString:@"xtn"] || [mn isEqualToString:@"xtn2"]
                                         || [mn isEqualToString:@"ushll"] || [mn isEqualToString:@"ushll2"]
                                         || [mn isEqualToString:@"shll"] || [mn isEqualToString:@"shll2"])) {
            int ss, sq;
            if (!parseVReg(ops[1],&vn2,&ss,&sq)) {
                if (error) *error = asmErr(@"bad %@ source", mn);
                return 0;
            }
            BOOL two = [mn hasSuffix:@"2"];
            BOOL widen = [mn hasPrefix:@"fcvtl"] || [mn hasPrefix:@"ushll"] || [mn hasPrefix:@"shll"];
            // The wide side is .4s, the narrow side .4h (or .8h for the 2 form).
            int wq = widen ? vq : sq, ws = widen ? vs : ss, nq = widen ? sq : vq, ns = widen ? ss : vs;
            if (ws != 2 || wq != 1 || ns != 1 || (nq == 1) != two) {
                if (error) *error = asmErr(@"%@: unsupported arrangement", mn);
                return 0;
            }
            uint32_t q = (uint32_t)nq << 30;
            if ([mn hasPrefix:@"fcvtl"])
                return 0x0E217800u | q | ((uint32_t)vn2<<5) | (uint32_t)vd;
            if ([mn hasPrefix:@"fcvtn"])
                return 0x0E216800u | q | ((uint32_t)vn2<<5) | (uint32_t)vd;
            if ([mn hasPrefix:@"xtn"])
                return 0x0E612800u | q | ((uint32_t)vn2<<5) | (uint32_t)vd;
            int64_t sh = 0;
            if (ops.count != 3 || !parseImm(ops[2],&sh)) {
                if (error) *error = asmErr(@"%@ needs a shift", mn);
                return 0;
            }
            if ([mn hasPrefix:@"shll"]) {
                if (sh != 16) {
                    if (error) *error = asmErr(@"shll shift must be 16");
                    return 0;
                }
                return 0x2E613800u | q | ((uint32_t)vn2<<5) | (uint32_t)vd;
            }
            if (sh < 0 || sh > 15) {
                if (error) *error = asmErr(@"ushll shift %lld out of range 0..15", (long long)sh);
                return 0;
            }
            return 0x2F00A400u | q | ((uint32_t)(16 + sh)<<16) | ((uint32_t)vn2<<5) | (uint32_t)vd;
        }
        if (op0vec && (b=int3[mn]) && ops.count==3 && parseVReg(ops[1],&vn2,&t,&t) && parseVReg(ops[2],&vm2,&t,&t))
            return b.unsignedIntValue | ((uint32_t)vq<<30) | ((uint32_t)vs<<22) | ((uint32_t)vm2<<16) | ((uint32_t)vn2<<5) | (uint32_t)vd;
        if (op0vec && (b=logic3[mn]) && ops.count==3 && parseVReg(ops[1],&vn2,&t,&t) && parseVReg(ops[2],&vm2,&t,&t))
            return b.unsignedIntValue | ((uint32_t)vq<<30) | ((uint32_t)vm2<<16) | ((uint32_t)vn2<<5) | (uint32_t)vd;
        if (op0vec && (b=float3[mn]) && ops.count==3 && parseVReg(ops[1],&vn2,&t,&t) && parseVReg(ops[2],&vm2,&t,&t))
            return b.unsignedIntValue | ((uint32_t)vq<<30) | ((uint32_t)(vs==3?1:0)<<22) | ((uint32_t)vm2<<16) | ((uint32_t)vn2<<5) | (uint32_t)vd;
        if (op0vec && (b=perm[mn]) && ops.count==3 && parseVReg(ops[1],&vn2,&t,&t) && parseVReg(ops[2],&vm2,&t,&t))
            return b.unsignedIntValue | ((uint32_t)vq<<30) | ((uint32_t)vs<<22) | ((uint32_t)vm2<<16) | ((uint32_t)vn2<<5) | (uint32_t)vd;
        if (op0vec && (b=widen3[mn]) && ops.count==3) {
            int sq, ss, mq, ms, rm;
            if (!parseVReg(ops[1],&vn2,&ss,&sq) || !parseVReg(ops[2],&rm,&ms,&mq)) {
                if (error) *error = asmErr(@"bad %@ source arrangement", mn);
                return 0;
            }
            if (ss != ms || sq != mq) {
                if (error) *error = asmErr(@"%@ sources disagree", mn);
                return 0;
            }
            // The suffix IS the half-selector; a mismatch would silently encode
            // the other half of the register.
            if ((sq == 1) != [mn hasSuffix:@"2"]) {
                if (error) *error = asmErr(@"%@ needs %@ sources", mn,
                                           [mn hasSuffix:@"2"] ? @"128-bit" : @"64-bit");
                return 0;
            }
            if (vs != ss + 1) {
                if (error) *error = asmErr(@"%@ destination must be twice the source width", mn);
                return 0;
            }
            return b.unsignedIntValue | ((uint32_t)sq<<30) | ((uint32_t)ss<<22)
                 | ((uint32_t)rm<<16) | ((uint32_t)vn2<<5) | (uint32_t)vd;
        }
        if (op0vec && (b=shrimm[mn]) && ops.count==3) {
            int ss, sq;
            int64_t sh;
            if (!parseVReg(ops[1],&vn2,&ss,&sq) || !parseImm(ops[2],&sh)) {
                if (error) *error = asmErr(@"bad %@ operands", mn);
                return 0;
            }
            if (ss != vs || sq != vq) {
                if (error) *error = asmErr(@"%@ arrangements disagree", mn);
                return 0;
            }
            int esize = 8 << ss;
            if (sh < 1 || sh > esize) {
                if (error) *error = asmErr(@"%@ shift %lld out of range 1..%d", mn,
                                           (long long)sh, esize);
                return 0;
            }
            return b.unsignedIntValue | ((uint32_t)vq<<30)
                 | ((uint32_t)(2*esize - (int)sh)<<16) | ((uint32_t)vn2<<5) | (uint32_t)vd;
        }
        // shift left by immediate: immh:immb holds (esize + shift), shift
        // 0 .. esize - 1. sli (shift left and insert, keeping Vd's low bits)
        // has the same field with U set.
        if (op0vec && ([mn isEqualToString:@"shl"] || [mn isEqualToString:@"sli"]) && ops.count==3) {
            int ss, sq;
            int64_t sh;
            if (!parseVReg(ops[1],&vn2,&ss,&sq) || !parseImm(ops[2],&sh)) {
                if (error) *error = asmErr(@"bad shl operands");
                return 0;
            }
            if (ss != vs || sq != vq) {
                if (error) *error = asmErr(@"shl arrangements disagree");
                return 0;
            }
            int esize = 8 << ss;
            if (sh < 0 || sh >= esize) {
                if (error) *error = asmErr(@"shl shift %lld out of range 0..%d", (long long)sh, esize - 1);
                return 0;
            }
            uint32_t base = [mn isEqualToString:@"sli"] ? 0x2F005400u : 0x0F005400u;
            return base | ((uint32_t)vq<<30) | ((uint32_t)(esize + (int)sh)<<16)
                 | ((uint32_t)vn2<<5) | (uint32_t)vd;
        }
        if (op0vec && (b=pairlp[mn]) && ops.count==2) {
            int srcVs, srcQ;
            if (!parseVReg(ops[1],&vn2,&srcVs,&srcQ)) {
                if (error) *error = asmErr(@"bad %@ source arrangement", mn);
                return 0;
            }
            return b.unsignedIntValue | ((uint32_t)srcQ<<30) | ((uint32_t)srcVs<<22)
                 | ((uint32_t)vn2<<5) | (uint32_t)vd;
        }
        if (op0vec && (b=misc2i[mn]) && ops.count==2 && parseVReg(ops[1],&vn2,&t,&t))
            return b.unsignedIntValue | ((uint32_t)vq<<30) | ((uint32_t)vs<<22) | ((uint32_t)vn2<<5) | (uint32_t)vd;
        if (op0vec && (b=misc2f[mn]) && ops.count==2 && parseVReg(ops[1],&vn2,&t,&t))
            return b.unsignedIntValue | ((uint32_t)vq<<30) | ((uint32_t)(vs==3?1:0)<<22) | ((uint32_t)vn2<<5) | (uint32_t)vd;
        // ext Vd.16b, Vn.16b, Vm.16b, #imm4  (byte extract)
        if (op0vec && [mn isEqualToString:@"ext"] && ops.count==4 && parseVReg(ops[1],&vn2,&t,&t) && parseVReg(ops[2],&vm2,&t,&t)) {
            int64_t idx=0; parseImm(ops[3],&idx);
            return 0x2E000000u | ((uint32_t)vq<<30) | ((uint32_t)vm2<<16) | (((uint32_t)idx&0xF)<<11) | ((uint32_t)vn2<<5) | (uint32_t)vd;
        }
        // across-lanes reduction:  <mn> <scalar Vd>, Vn.T
        if ((b=red[mn]) && ops.count==2 && !op0vec && parseVReg(ops[1],&vn2,&vs,&vq)) {
            int rd0,rz; if(!parseFReg(ops[0],&rd0,&rz)){if(error)*error=asmErr(@"bad reduce dst");return 0;}
            return b.unsignedIntValue | ((uint32_t)vq<<30) | ((uint32_t)vs<<22) | ((uint32_t)vn2<<5) | (uint32_t)rd0;
        }
        // by-element: Vd.T, Vn.T, Vm.Ts[i].  H:L:M hold the lane; for .s the index
        // is L(bit21):H(bit11), for .d it is H(bit11); Vm is 4-bit (v0-v15) + M(bit20).
        static NSDictionary *elem; static dispatch_once_t eonce;
        dispatch_once(&eonce, ^{
            elem = @{@"fmla":@0x0F801000u,@"fmls":@0x0F805000u,@"fmul":@0x0F809000u,
                     @"mul":@0x0F808000u,@"mla":@0x2F800000u,@"mls":@0x6F804000u};
        });
        int ei,esz;
        if (op0vec && (b=elem[mn]) && ops.count==3 && parseVReg(ops[1],&vn2,&t,&t) && parseVElem(ops[2],&vm2,&esz,&ei)) {
            uint32_t L,H,sz;
            if (esz==2) { sz=0; L=(uint32_t)(ei&1); H=(uint32_t)((ei>>1)&1); }   // .s
            else        { sz=1; L=0; H=(uint32_t)(ei&1); }                        // .d
            uint32_t M=(uint32_t)((vm2>>4)&1);
            return b.unsignedIntValue | ((uint32_t)vq<<30) | (sz<<22) | (L<<21)
                 | (M<<20) | (((uint32_t)vm2&0xF)<<16) | (H<<11) | ((uint32_t)vn2<<5) | (uint32_t)vd;
        }
        // dup Vd.T, Vn.Ts[i]  (duplicate one lane across all lanes).
        if (op0vec && [mn isEqualToString:@"dup"] && ops.count==2 && parseVElem(ops[1],&vn2,&esz,&ei)) {
            uint32_t imm5 = ((uint32_t)ei << (esz+1)) | (1u << esz);
            return 0x0E000400u | ((uint32_t)vq<<30) | (imm5<<16) | ((uint32_t)vn2<<5) | (uint32_t)vd;
        }
        // ld1/st1 { Vt.T }, [Xn]  (single-register, no offset). The `{ Vt.T }` list
        // arrives as one operand (splitOperands doesn't break on the inner comma of
        // a single-reg list); strip the braces and parse the arrangement.
        if (([mn isEqualToString:@"ld1"]||[mn isEqualToString:@"st1"]) && ops.count==2
            && [ops[0] hasPrefix:@"{"]) {
            NSString *inner=[[ops[0] stringByTrimmingCharactersInSet:
                [NSCharacterSet characterSetWithCharactersInString:@"{} "]] stringByTrimmingCharactersInSet:
                [NSCharacterSet whitespaceCharacterSet]];
            int vt,vsz,vqq;
            if (parseVReg(inner,&vt,&vsz,&vqq) && [ops[1] hasPrefix:@"["] && [ops[1] hasSuffix:@"]"]) {
                NSString *bn=[[ops[1] substringWithRange:NSMakeRange(1,ops[1].length-2)]
                    stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
                BOOL w,sp; if(!parseReg(bn,&rn,&w,&sp)){if(error)*error=asmErr(@"bad ld1/st1 base");return 0;}
                uint32_t base=[mn isEqualToString:@"ld1"]?0x0C407000u:0x0C007000u;
                return base | ((uint32_t)vqq<<30) | ((uint32_t)vsz<<10) | ((uint32_t)rn<<5) | (uint32_t)vt;
            }
        }
    }

    // ── moves ──
    if ([mn isEqualToString:@"mov"]) {
        NEED(2); REG(0, rd, d64, dSP);
        int64_t imm;
        if ([ops[1] hasPrefix:@"#"] && parseImm(ops[1], &imm)) {
            // mov reg,#imm — single-instruction only (clang emits movz/movk
            // explicitly for wider constants): try MOVZ (imm16<<hw) then MOVN (~).
            int nsh = d64 ? 4 : 2;
            uint64_t u = (uint64_t)imm; if (!d64) u &= 0xFFFFFFFFu;
            for (int sft=0; sft<nsh; sft++) {
                uint64_t mask = 0xFFFFull << (16*sft);
                if ((u & ~mask) == 0)
                    return (d64?0xD2800000u:0x52800000u) | ((uint32_t)sft<<21) | ((uint32_t)((u>>(16*sft))&0xFFFF)<<5) | (uint32_t)rd;
            }
            uint64_t nv = (~u) & (d64 ? ~0ull : 0xFFFFFFFFu);
            for (int sft=0; sft<nsh; sft++) {
                uint64_t mask = 0xFFFFull << (16*sft);
                if ((nv & ~mask) == 0)
                    return (d64?0x92800000u:0x12800000u) | ((uint32_t)sft<<21) | ((uint32_t)((nv>>(16*sft))&0xFFFF)<<5) | (uint32_t)rd;
            }
            uint32_t bm;   // ORR Rd,ZR,#bitmask — clang's `mov` for a logical immediate
            if (encodeLogImm(u, d64?64:32, &bm))
                return (d64?0xB2000000u:0x32000000u) | (bm<<10) | (31u<<5) | (uint32_t)rd;
            if(error)*error=asmErr(@"mov imm %lld needs >1 instruction",(long long)imm); return 0;
        }
        REG(1, rm, m64, mSP);
        if (dSP || mSP) {                                          // mov involving sp -> add Rd,Rm,#0
            return (d64?0x91000000u:0x11000000u) | ((uint32_t)rm << 5) | (uint32_t)rd;
        }
        return (d64?0xAA0003E0u:0x2A0003E0u) | ((uint32_t)rm << 16) | (uint32_t)rd; // orr Rd,ZR,Rm
    }

    // ── scalar floating-point ──  ('ty' bit22: 0=single,1=double)
    if ([mn hasPrefix:@"f"] || [mn isEqualToString:@"scvtf"] || [mn isEqualToString:@"ucvtf"]) {
        int fd,fdz,fn,fnz,fm,fmz,fa,faz;
        // 3-source: fmadd/fmsub/fnmadd/fnmsub Fd,Fn,Fm,Fa. One encoding group;
        // o1 (bit 21) and o0 (bit 15) select which.
        if (([mn isEqualToString:@"fmadd"]||[mn isEqualToString:@"fmsub"]
             ||[mn isEqualToString:@"fnmadd"]||[mn isEqualToString:@"fnmsub"]) && ops.count==4
            && parseFReg(ops[0],&fd,&fdz)) {
            parseFReg(ops[1],&fn,&fnz); parseFReg(ops[2],&fm,&fmz); parseFReg(ops[3],&fa,&faz);
            uint32_t ty=(fdz==3)?0x00400000u:0; uint32_t base=0x1F000000u;
            if ([mn isEqualToString:@"fmsub"])  base=0x1F008000u;
            if ([mn isEqualToString:@"fnmadd"]) base=0x1F200000u;
            if ([mn isEqualToString:@"fnmsub"]) base=0x1F208000u;
            return base|ty|((uint32_t)fm<<16)|((uint32_t)fa<<10)|((uint32_t)fn<<5)|(uint32_t)fd;
        }
        // arithmetic: fadd/fsub/fmul/fdiv Fd,Fn,Fm
        static NSDictionary *f3; if(!f3) f3=@{@"fadd":@0x1E202800,@"fsub":@0x1E203800,@"fmul":@0x1E200800,@"fdiv":@0x1E201800};
        // ftype (bits 23:22): 00 single, 01 double, 11 half (FEAT_FP16).
        if (f3[mn] && ops.count==3 && parseFReg(ops[0],&fd,&fdz)) {
            parseFReg(ops[1],&fn,&fnz); parseFReg(ops[2],&fm,&fmz);
            uint32_t ty=(fdz==3)?0x00400000u:(fdz==1)?0x00C00000u:0;
            return [f3[mn] unsignedIntValue]|ty|((uint32_t)fm<<16)|((uint32_t)fn<<5)|(uint32_t)fd;
        }
        // fcsel Fd,Fn,Fm,cond — the FP conditional select. The integer csel
        // cannot take an FP destination ("bad reg d9"), so a float `?:` or an
        // if-converted `if (x < 0) x = -x` needs this one.
        if ([mn isEqualToString:@"fcsel"] && ops.count==4 && parseFReg(ops[0],&fd,&fdz)) {
            parseFReg(ops[1],&fn,&fnz); parseFReg(ops[2],&fm,&fmz);
            int cc=condCode(ops[3]);
            if(cc<0){if(error)*error=asmErr(@"bad cond %@",ops[3]);return 0;}
            uint32_t ty=(fdz==3)?0x00400000u:0;          // 3 == d (double)
            return 0x1E200C00u|ty|((uint32_t)fm<<16)|((uint32_t)cc<<12)
                 |((uint32_t)fn<<5)|(uint32_t)fd;
        }
        // 2-reg fp: fneg/fsqrt Fd,Fn ; fcvt Fd,Fn (precision) ; fcmp Fn,Fm
        if ([mn isEqualToString:@"fneg"]||[mn isEqualToString:@"fsqrt"]) {
            parseFReg(ops[0],&fd,&fdz); parseFReg(ops[1],&fn,&fnz);
            uint32_t ty=(fdz==3)?0x00400000u:(fdz==1)?0x00C00000u:0; uint32_t base=[mn isEqualToString:@"fneg"]?0x1E214000u:0x1E21C000u;
            return base|ty|((uint32_t)fn<<5)|(uint32_t)fd;
        }
        if ([mn isEqualToString:@"fcmp"]) {
            parseFReg(ops[0],&fn,&fnz); parseFReg(ops[1],&fm,&fmz);
            uint32_t ty=(fnz==3)?0x00400000u:(fnz==1)?0x00C00000u:0;
            return 0x1E202000u|ty|((uint32_t)fm<<16)|((uint32_t)fn<<5);
        }
        if ([mn isEqualToString:@"fcvt"]) {   // precision convert; encode by src/dst size
            // ftype (bits 23:22) the source's size, opc (bits 16:15) the
            // destination's: 00 single, 01 double, 11 half.
            BOOL okd = ops.count==2 && parseFReg(ops[0],&fd,&fdz) && fdz>=1 && fdz<=3;
            BOOL okn = ops.count==2 && parseFReg(ops[1],&fn,&fnz) && fnz>=1 && fnz<=3;
            if(!okd||!okn||fdz==fnz){if(error)*error=asmErr(@"unsupported fcvt");return 0;}
            uint32_t ft = fnz==1 ? 3u : (uint32_t)(fnz-2), opc = fdz==1 ? 3u : (uint32_t)(fdz-2);
            return 0x1E224000u|(ft<<22)|(opc<<15)|((uint32_t)fn<<5)|(uint32_t)fd;
        }
        // fmov: reg-reg, gpr->fp, fp->gpr, immediate
        if ([mn isEqualToString:@"fmov"]) {
            int rn2; BOOL w2,s2;
            if (ops.count>=2 && parseFReg(ops[0],&fd,&fdz) && [ops[1] hasPrefix:@"#"]) {  // fmov Fd, #<float>
                double val = atof([ops[1] substringFromIndex:1].UTF8String);
                BOOL dbl = (fdz==3); int found=-1;
                for (int i=0;i<256;i++) {                     // brute-force the 8-bit fp immediate (VFPExpandImm)
                    int b6=(i>>6)&1;
                    if (!dbl) {
                        uint32_t exp=((b6?0u:1u)<<7)|((b6?0x1Fu:0u)<<2)|(((uint32_t)i>>4)&3);
                        uint32_t bits=(((uint32_t)i>>7)<<31)|(exp<<23)|(((uint32_t)i&0xF)<<19);
                        float f; memcpy(&f,&bits,4); if ((double)f==val){found=i;break;}
                    } else {
                        uint64_t exp=((b6?0ull:1ull)<<10)|((b6?0xFFull:0ull)<<2)|(((uint64_t)i>>4)&3);
                        uint64_t bits=(((uint64_t)i>>7)<<63)|(exp<<52)|(((uint64_t)i&0xF)<<48);
                        double d; memcpy(&d,&bits,8); if (d==val){found=i;break;}
                    }
                }
                if (found<0){if(error)*error=asmErr(@"fmov #%@ not an 8-bit fp immediate",ops[1]);return 0;}
                return (dbl?0x1E601000u:0x1E201000u) | ((uint32_t)found<<13) | (uint32_t)fd;
            }
            if (parseFReg(ops[0],&fd,&fdz) && parseFReg(ops[1],&fn,&fnz)) {   // FMOV reg
                uint32_t ty=(fdz==3)?0x00400000u:0; return 0x1E204000u|ty|((uint32_t)fn<<5)|(uint32_t)fd;
            }
            if (parseFReg(ops[0],&fd,&fdz) && parseReg(ops[1],&rn2,&w2,&s2)) { // GPR -> FP
                uint32_t base=(fdz==3)?0x9E670000u:0x1E270000u; return base|((uint32_t)rn2<<5)|(uint32_t)fd;
            }
            if (parseReg(ops[0],&rd,&d64,&dSP) && parseFReg(ops[1],&fn,&fnz)) { // FP -> GPR
                uint32_t base=(fnz==3)?0x9E660000u:0x1E260000u; return base|((uint32_t)fn<<5)|(uint32_t)rd;
            }
            if(error)*error=asmErr(@"unsupported fmov"); return 0;
        }
        // SIMD-scalar FP<->FP round-trip forms (both operands d/s): scvtf/ucvtf
        // Fd,Fn (int-in-fp-reg -> fp) and fcvtzs/fcvtzu Fd,Fn (fp -> int-in-fp-reg).
        // clang uses these to compute trunc()/(double)(long)x without leaving the
        // FP file. Distinguished from the GPR forms by ops.lastObject being an FP reg.
        // scvtf/ucvtf take an int-in-fp source (ops[1]); fcvtzs/fcvtzu produce an
        // int-in-fp dest (ops[0]). The SIMD-scalar form is selected by that operand
        // being an FP (d/s) reg rather than a GPR.
        BOOL toFP = [mn isEqualToString:@"scvtf"]||[mn isEqualToString:@"ucvtf"];
        NSString *discr = toFP ? (ops.count>1?ops[1]:@"") : (ops.count>0?ops[0]:@"");
        BOOL discrIsFP = discr.length && ({ unichar c=[discr characterAtIndex:0]; c=='d'||c=='s'; });
        if (discrIsFP && (toFP || [mn isEqualToString:@"fcvtzs"]||[mn isEqualToString:@"fcvtzu"])) {
            int fdz2; parseFReg(ops[0],&fd,&fdz); parseFReg(ops[1],&fn,&fdz2);
            uint32_t dbl=(fdz==3)?0x00400000u:0;   // sz bit22: double vs single
            uint32_t base;
            if ([mn isEqualToString:@"scvtf"])      base=0x5E21D800u|dbl;
            else if ([mn isEqualToString:@"ucvtf"]) base=0x7E21D800u|dbl;
            else if ([mn isEqualToString:@"fcvtzs"])base=0x5EA1B800u|dbl;
            else                                    base=0x7EA1B800u|dbl;
            return base|((uint32_t)fn<<5)|(uint32_t)fd;
        }
        // int -> fp: scvtf/ucvtf Fd, Wn[, #fbits] ; fp -> int: fcvtzs/fcvtzu Xd, Fn
        if ([mn isEqualToString:@"scvtf"]||[mn isEqualToString:@"ucvtf"]) {
            int rn2; BOOL w2,s2; parseFReg(ops[0],&fd,&fdz); parseReg(ops[1],&rn2,&w2,&s2);
            if (ops.count>=3 && [ops[2] hasPrefix:@"#"]) { // fixed-point variant
                int64_t fb; parseImm(ops[2],&fb);
                uint32_t base=[mn isEqualToString:@"scvtf"]?0x1E020000u:0x1E030000u;
                uint32_t sf=w2?0x80000000u:0; uint32_t ty=(fdz==3)?0x00400000u:0;
                uint32_t scale=(uint32_t)(64-fb);
                return base|sf|ty|(scale<<10)|((uint32_t)rn2<<5)|(uint32_t)fd;
            }
            uint32_t base=[mn isEqualToString:@"scvtf"]
                ?((fdz==3)?0x1E620000u:0x1E220000u):((fdz==3)?0x1E630000u:0x1E230000u);
            uint32_t sf=w2?0x80000000u:0;
            return base|sf|((uint32_t)rn2<<5)|(uint32_t)fd;
        }
        if ([mn isEqualToString:@"fcvtzs"]||[mn isEqualToString:@"fcvtzu"]) {
            BOOL w2,s2; parseReg(ops[0],&rd,&w2,&s2); parseFReg(ops[1],&fn,&fnz);
            uint32_t base=[mn isEqualToString:@"fcvtzs"]
                ?((fnz==3)?0x1E780000u:0x1E380000u):((fnz==3)?0x1E790000u:0x1E390000u);
            uint32_t sf=w2?0x80000000u:0;   // x-dest sets sf (bit31) -> 0x9E..
            return base|sf|((uint32_t)fn<<5)|(uint32_t)rd;
        }
        // fall through to integer handling if not a recognised FP form (none currently)
    }

    if ([mn isEqualToString:@"movz"] || [mn isEqualToString:@"movk"] || [mn isEqualToString:@"movn"]) {
        NEED(2); REG(0, rd, d64, dSP);
        int64_t imm; if (!parseImm(ops[1], &imm)) { if(error)*error=asmErr(@"bad imm"); return 0; }
        // The immediate is 16 bits and the shift a multiple of 16 inside the
        // register; both used to be masked (`movz x0, #0x12345` became #0x2345).
        if ((uint64_t)imm > 0xFFFF) { if(error)*error=asmErr(@"movz/movk/movn immediate is wider than 16 bits"); return 0; }
        uint32_t hw = 0;
        if (ops.count >= 3) { // lsl #s
            int64_t s; NSString *sh = ops[2];
            NSRange r = [sh rangeOfString:@"#"];
            if (r.location != NSNotFound && parseImm([sh substringFromIndex:r.location], &s)) {
                if (s < 0 || s % 16 != 0 || s / 16 > (d64 ? 3 : 1)) {
                    if(error)*error=asmErr(@"movz/movk/movn shift must be lsl #0, 16, 32 or 48 (0 or 16 for a W register)");
                    return 0;
                }
                hw = (uint32_t)(s / 16);
            }
        }
        uint32_t base = [mn isEqualToString:@"movk"] ? (d64?0xF2800000u:0x72800000u)
                     : [mn isEqualToString:@"movn"] ? (d64?0x92800000u:0x12800000u)
                                                     : (d64?0xD2800000u:0x52800000u);
        return base | (hw << 21) | ((uint32_t)(imm & 0xFFFF) << 5) | (uint32_t)rd;
    }

    // ── add/sub family ──
    NSDictionary *asImm = @{@"add":@0x11000000,@"sub":@0x51000000,@"adds":@0x31000000,@"subs":@0x71000000};
    NSDictionary *asReg = @{@"add":@0x0B000000,@"sub":@0x4B000000,@"adds":@0x2B000000,@"subs":@0x6B000000};
    // add Xd, Xn, sym@PAGEOFF  ->  ADD imm, imm12=0 + PAGEOFF12 fixup
    if (([mn isEqualToString:@"add"]) && ops.count>=3 && [ops[2] rangeOfString:@"@"].location!=NSNotFound) {
        REG(0,rd,d64,dSP); REG(1,rn,n64,nSP);
        NSString *sym=ops[2]; NSRange at=[sym rangeOfString:@"@"]; NSString *bare=[sym substringToIndex:at.location];
        XAArm64Fixup *f=[XAArm64Fixup new]; f.offset=pc; f.symbol=bare; f.kind=XAArm64FixupPageOff12;
        if(_fixups)[_fixups addObject:f];
        return (d64?0x91000000u:0x11000000u) | ((uint32_t)rn<<5) | (uint32_t)rd;
    }
    if (asImm[mn] || [mn isEqualToString:@"cmp"] || [mn isEqualToString:@"cmn"] || [mn isEqualToString:@"neg"]) {
        BOOL isCmp = [mn isEqualToString:@"cmp"] || [mn isEqualToString:@"cmn"];
        BOOL isNeg = [mn isEqualToString:@"neg"];
        NSString *key = isCmp ? ([mn isEqualToString:@"cmp"]?@"subs":@"adds")
                     : isNeg ? @"sub" : mn;
        // build a normalized operand list with an explicit Rd
        NSMutableArray *o = [ops mutableCopy];
        if (isCmp) [o insertObject:@"wzr" atIndex:0];      // cmp Rn,X -> subs wzr,Rn,X (width fixed below)
        if (isNeg) [o insertObject:(([ops[0] hasPrefix:@"x"])?@"xzr":@"wzr") atIndex:1]; // neg Rd,Rm -> sub Rd,ZR,Rm
        // Immediate vs register is decided by operand 2, NOT by the last one.
        // The shifted spelling `add Rd, Rn, #imm, lsl #12` ends in a shift, so
        // testing the last operand sent it down the REGISTER path, which then
        // tried to parse `#1` as a register and reported "bad rm #1". That form
        // is valid AArch64 and emitSpAddr emits it for any frame-slot address at
        // a 4096-aligned offset, so it was a hard build failure on big frames.
        // A register shift (`add x0, x1, x2, lsl #3`) still has a register at
        // operand 2 and is unaffected.
        BOOL lastImm = (o.count > 2) && [o[2] hasPrefix:@"#"];
        if (isCmp) { // fix zero-reg width to match Rn
            BOOL w64,ss; int t; parseReg(ops[0], &t, &w64, &ss); o[0] = w64?@"xzr":@"wzr";
        }
        if (lastImm && !isNeg) {
            uint32_t out; if (!encAddSubImm([asImm[key] unsignedIntValue], o, &out, error)) return 0; return out;
        }
        // register form (incl neg, and extended register "Rm, uxtw") — parse from `o`
        if(!parseReg(o[0],&rd,&d64,&dSP)||!parseReg(o[1],&rn,&n64,&nSP)){if(error)*error=asmErr(@"bad reg");return 0;}
        BOOL wm,ms; int rmn; if(!parseReg(o[2], &rmn,&wm,&ms)){if(error)*error=asmErr(@"bad rm %@",o[2]);return 0;}
        rm = rmn;
        uint32_t base = [asReg[key] unsignedIntValue];
        if (o.count >= 4) {
            NSString *mod = [o[3] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
            NSString *mkw = [[mod componentsSeparatedByString:@" "] firstObject];
            uint32_t sf = d64?0x80000000u:0;
            NSDictionary *shk = @{@"lsl":@0,@"lsr":@1,@"asr":@2};
            if (shk[mkw]) { // shifted register: shift(23:22), imm6(15:10)
                int64_t amt=0; NSRange h=[mod rangeOfString:@"#"]; if(h.location!=NSNotFound) parseImm([mod substringFromIndex:h.location],&amt);
                return base | sf | ((uint32_t)[shk[mkw] unsignedIntValue]<<22) | ((uint32_t)rm<<16) | ((uint32_t)(amt&0x3F)<<10) | ((uint32_t)rn<<5) | (uint32_t)rd;
            }
            static NSDictionary *em; if(!em) em=@{@"uxtb":@0,@"uxth":@1,@"uxtw":@2,@"uxtx":@3,@"sxtb":@4,@"sxth":@5,@"sxtw":@6,@"sxtx":@7};
            NSNumber *opt = em[mkw]; if(!opt){if(error)*error=asmErr(@"bad extend %@",mod);return 0;}
            // The extend names IMPLY the index width — uxtb/uxth/uxtw/sxtb/
            // sxth/sxtw take Wm, uxtx/sxtx take Xm. The encoding has no
            // separate width bit, so accepting the wrong spelling silently
            // encodes an instruction that reads a DIFFERENT register view
            // (`add x0, x1, x2, uxtw` executes as `…, w2, uxtw` — blewit
            // finding #8's other half). Reject, like the reference assembler.
            {
                uint32_t ov = (uint32_t)opt.intValue;
                BOOL wantsX = (ov == 3u || ov == 7u);
                if (wantsX != (BOOL)wm) {
                    if(error)*error=asmErr(@"extend %@ requires %s index register (got %@)",
                                           mkw, wantsX?"an X":"a W", o[2]);
                    return 0;
                }
            }
            int64_t amt=0; NSRange h=[mod rangeOfString:@"#"]; if(h.location!=NSNotFound) parseImm([mod substringFromIndex:h.location],&amt);
            return base | 0x00200000u | sf | ((uint32_t)rm<<16) | ((uint32_t)opt.intValue<<13) | ((uint32_t)(amt&7)<<10) | ((uint32_t)rn<<5) | (uint32_t)rd;
        }
        uint32_t sf = d64?0x80000000u:0;
        if (!dSP && !nSP) {   // the SP forms below imply an extend, which may narrow
            if (!xaSameWidth(mn, d64, n64, error)) return 0;
            if (!xaSameWidth(mn, d64, wm,  error)) return 0;
        }
        if (dSP || nSP) { // SP can't use shifted-reg form -> extended reg, uxtx/uxtw, imm3=0
            uint32_t opt = d64 ? 3u : 2u;
            return base | 0x00200000u | sf | ((uint32_t)rm<<16) | (opt<<13) | ((uint32_t)rn<<5) | (uint32_t)rd;
        }
        return base | sf | ((uint32_t)rm<<16) | ((uint32_t)rn<<5) | (uint32_t)rd; // shift=0,imm6=0
    }
    if (asReg[mn] && (ops.count>=3) && ![[ops lastObject] hasPrefix:@"#"] && ![ops[2] hasPrefix:@"#"]) {
        // add/sub/subs pure register form when third op is a register (handled above for imm)
    }

    // ── logical (shifted reg) ──
    // The N-bit forms (bic/orn/eon/bics — "op with the inverted second operand")
    // sit at +0x200000 from their plain siblings. clang emits `bic Wd,Wn,Wm,asr
    // #31` for a signed-max idiom, which is also the first shifted-register
    // logical operand in the runtime, hence the optional 4th operand below.
    NSDictionary *logReg = @{@"and":@0x0A000000,@"orr":@0x2A000000,@"eor":@0x4A000000,@"ands":@0x6A000000,
                             @"bic":@0x0A200000,@"orn":@0x2A200000,@"eon":@0x4A200000,@"bics":@0x6A200000};
    NSDictionary *logImm = @{@"and":@0x12000000,@"orr":@0x32000000,@"eor":@0x52000000,@"ands":@0x72000000};
    // `tst Rn, op` is `ands ZR, Rn, op`. Rewriting it into the alias it stands
    // for reuses the bitmask-immediate encoder below; a second copy of that is
    // the kind that drifts.
    if ([mn isEqualToString:@"tst"] && ops.count >= 2) {
        BOOL wide = [ops[0] hasPrefix:@"x"] || [ops[0] hasPrefix:@"X"];
        NSMutableArray<NSString *> *a2 = [@[wide ? @"xzr" : @"wzr"] mutableCopy];
        [a2 addObjectsFromArray:ops];
        mn = @"ands"; ops = a2;
    }
    if (logReg[mn]) {
        NEED(3); REG(0,rd,d64,dSP); REG(1,rn,n64,nSP);
        if ([ops[2] hasPrefix:@"#"]) {               // logical immediate (bitmask)
            if (!logImm[mn]) { if(error)*error=asmErr(@"%@ has no immediate form",mn); return 0; }
            int64_t v; if(!parseImm(ops[2],&v)){if(error)*error=asmErr(@"bad imm");return 0;}
            uint32_t bm; if(!encodeLogImm((uint64_t)v, d64?64:32, &bm)){if(error)*error=asmErr(@"bad bitmask #%llx",(unsigned long long)v);return 0;}
            uint32_t sf=d64?0x80000000u:0;
            return [logImm[mn] unsignedIntValue] | sf | (bm<<10) | ((uint32_t)rn<<5) | (uint32_t)rd;
        }
        REG(2,rm,m64,mSP);
        if (!xaSameWidth(mn, d64, n64, error)) return 0;
        if (!xaSameWidth(mn, d64, m64, error)) return 0;
        uint32_t sf=d64?0x80000000u:0, shTy=0, shAmt=0;
        if (ops.count >= 4) {                        // `, <lsl|lsr|asr|ror> #imm`
            NSArray<NSString *> *sw = [ops[3] componentsSeparatedByString:@"#"];
            NSString *kind = [sw[0] stringByTrimmingCharactersInSet:
                                 [NSCharacterSet whitespaceCharacterSet]];
            NSDictionary *shk = @{@"lsl":@0,@"lsr":@1,@"asr":@2,@"ror":@3};
            if (sw.count != 2 || !shk[kind]) { if(error)*error=asmErr(@"bad shift '%@'",ops[3]); return 0; }
            int64_t amt=0; if(!parseImm([@"#" stringByAppendingString:sw[1]],&amt)){if(error)*error=asmErr(@"bad shift amount");return 0;}
            shTy = [shk[kind] unsignedIntValue];
            shAmt = (uint32_t)(amt & (d64 ? 63 : 31));
        }
        return [logReg[mn] unsignedIntValue] | sf | (shTy<<22) | ((uint32_t)rm<<16)
             | (shAmt<<10) | ((uint32_t)rn<<5) | (uint32_t)rd;
    }

    // ── atomics: acquire/release loads-stores, and the LSE read-modify-writes ──
    // Threading (private:docs/Design/threading.md) puts these in the toolchain's path in
    // two ways: the runtime's C atomics compile to them, and the backend emits
    // `ldaddh`/`ldaddalh` inline for the ARC refcount under -fthread-safe-arc.
    //
    //   LDAR/STLR   size 001000 1 L 0 11111 1 11111 Rn Rt
    //   LD<op>/SWP  size 111000 A R 1 Rs  o3 opc 00 Rn Rt
    //   CAS         size 0010001 A 1 Rs  R  11111    Rn Rt
    //
    // The suffix carries BOTH the width (b/h/none/x-from-register) and the
    // ordering (a=acquire, l=release, al=both), so the mnemonic is split rather
    // than tabulated: `ldaddalh` is add + acquire-release + halfword.
    {
        static NSDictionary *lseOpc;   // opc field (bits 14:12) of the LSE RMW group
        static dispatch_once_t lonce;
        dispatch_once(&lonce, ^{
            lseOpc = @{@"add":@0u,@"clr":@1u,@"eor":@2u,@"set":@3u,
                       @"smax":@4u,@"smin":@5u,@"umax":@6u,@"umin":@7u};
        });
        NSString *body = nil; uint32_t A=0, R=0; int sizeBits = -1;
        // ── load/store EXCLUSIVE ──────────────────────────────────────────
        //   size 001000 o2 L o1 Rs o0 Rt2 Rn Rt
        // L picks load vs store, o0 the acquire/release ordering. The runtime's
        // compare-and-swap loops are built from these: without LSE (Android's
        // armv8-a baseline has no `cas`) an atomic RMW *is* an ldaxr/stlxr pair,
        // so this is not an optional corner of the encoding.
        if (([mn hasPrefix:@"ldxr"] || [mn hasPrefix:@"ldaxr"] ||
             [mn hasPrefix:@"stxr"] || [mn hasPrefix:@"stlxr"])) {
            BOOL isLoad = [mn hasPrefix:@"ld"];
            uint32_t o0 = ([mn hasPrefix:@"ldaxr"] || [mn hasPrefix:@"stlxr"]) ? 1 : 0;
            NSString *sfx = [mn substringFromIndex:
                (isLoad ? (o0 ? 5 : 4) : (o0 ? 5 : 4))];
            int sz;
            if      (sfx.length == 0)            sz = -1;   // width from the register
            else if ([sfx isEqualToString:@"b"]) sz = 0;
            else if ([sfx isEqualToString:@"h"]) sz = 1;
            else sz = -2;
            if (sz != -2 && ops.count == (isLoad ? 2u : 3u)) {
                NSUInteger ti = isLoad ? 0 : 1;             // index of Rt
                int rt; BOOL t64, tSP;
                if (!parseReg(ops[ti], &rt, &t64, &tSP)) {
                    if(error)*error=asmErr(@"bad %@ operand",mn); return 0; }
                if (sz < 0) sz = t64 ? 3 : 2;
                uint32_t rs = 31;
                if (!isLoad) {
                    int rsr; BOOL w3, s3;
                    if (!parseReg(ops[0], &rsr, &w3, &s3)) {
                        if(error)*error=asmErr(@"bad %@ status register",mn); return 0; }
                    rs = (uint32_t)rsr;
                }
                NSString *mem = [ops[ops.count-1] stringByTrimmingCharactersInSet:
                                    [NSCharacterSet characterSetWithCharactersInString:@"[] "]];
                BOOL w2, s2;
                if (!parseReg(mem, &rn, &w2, &s2)) { if(error)*error=asmErr(@"bad %@ base",mn); return 0; }
                return ((uint32_t)sz<<30) | 0x08000000u | ((isLoad?1u:0u)<<22)
                     | (rs<<16) | (o0<<15) | (31u<<10) | ((uint32_t)rn<<5) | (uint32_t)rt;
            }
        }
        // clrex — drop the exclusive monitor on the failure path of such a loop.
        if ([mn isEqualToString:@"clrex"]) return 0xD5033F5Fu;
        // ldar / ldarb / ldarh / stlr / stlrb / stlrh — Rt, [Xn]
        if (([mn hasPrefix:@"ldar"] || [mn hasPrefix:@"stlr"]) && ops.count == 2) {
            BOOL isLoad = [mn hasPrefix:@"ldar"];
            NSString *sfx = [mn substringFromIndex:4];
            int sz;
            if      (sfx.length == 0)              sz = -1;   // width from the register
            else if ([sfx isEqualToString:@"b"])   sz = 0;
            else if ([sfx isEqualToString:@"h"])   sz = 1;
            else sz = -2;
            if (sz != -2) {
                REG(0, rd, d64, dSP);
                if (sz < 0) sz = d64 ? 3 : 2;
                NSString *mem = [ops[1] stringByTrimmingCharactersInSet:
                                    [NSCharacterSet characterSetWithCharactersInString:@"[] "]];
                BOOL w2, s2;
                if (!parseReg(mem, &rn, &w2, &s2)) { if(error)*error=asmErr(@"bad %@ base",mn); return 0; }
                return ((uint32_t)sz<<30) | 0x08000000u | (1u<<23) | ((isLoad?1u:0u)<<22)
                     | (31u<<16) | (1u<<15) | (31u<<10) | ((uint32_t)rn<<5) | (uint32_t)rd;
            }
        }
        // ld<op>{a}{l}{b|h} Rs, Rt, [Xn]   /   swp{a}{l}{b|h} Rs, Rt, [Xn]
        BOOL isSwp = [mn hasPrefix:@"swp"];
        if (xaSplitAtomic(mn, isSwp ? @"swp" : @"ld", &body, &A, &R, &sizeBits)
            && (isSwp ? body.length == 0 : lseOpc[body] != nil)) {
            if (ops.count == 3) {
                uint32_t opc = isSwp ? 0u : [lseOpc[body] unsignedIntValue];
                int rs, rt; BOOL s64, t64, sSP2, tSP2;
                if (!parseReg(ops[0], &rs, &s64, &sSP2) || !parseReg(ops[1], &rt, &t64, &tSP2)) {
                    if (error) *error = asmErr(@"bad %@ operands", mn); return 0;
                }
                if (sizeBits < 0) sizeBits = s64 ? 3 : 2;
                NSString *mem = [ops[2] stringByTrimmingCharactersInSet:
                                    [NSCharacterSet characterSetWithCharactersInString:@"[] "]];
                BOOL w2, sp2;
                if (!parseReg(mem, &rn, &w2, &sp2)) { if(error)*error=asmErr(@"bad %@ base",mn); return 0; }
                return ((uint32_t)sizeBits<<30) | 0x38000000u | (A<<23) | (R<<22) | (1u<<21)
                     | ((uint32_t)rs<<16) | ((isSwp?1u:0u)<<15) | (opc<<12)
                     | ((uint32_t)rn<<5) | (uint32_t)rt;
            }
        }
        // cas{a}{l}{b|h} Rs, Rt, [Xn]
        body = nil; A = 0; R = 0; sizeBits = -1;
        if (xaSplitAtomic(mn, @"cas", &body, &A, &R, &sizeBits) && body.length == 0 && ops.count == 3) {
            int rs, rt; BOOL s64, t64, sSP2, tSP2;
            if (!parseReg(ops[0], &rs, &s64, &sSP2) || !parseReg(ops[1], &rt, &t64, &tSP2)) {
                if (error) *error = asmErr(@"bad %@ operands", mn); return 0;
            }
            if (sizeBits < 0) sizeBits = s64 ? 3 : 2;
            NSString *mem = [ops[2] stringByTrimmingCharactersInSet:
                                [NSCharacterSet characterSetWithCharactersInString:@"[] "]];
            BOOL w2, sp2;
            if (!parseReg(mem, &rn, &w2, &sp2)) { if(error)*error=asmErr(@"bad %@ base",mn); return 0; }
            return ((uint32_t)sizeBits<<30) | 0x08A00000u | (A<<22) | ((uint32_t)rs<<16)
                 | (R<<15) | (31u<<10) | ((uint32_t)rn<<5) | (uint32_t)rt;
        }
        // dmb/dsb/isb <option> — barriers, in case a runtime path needs one.
        if (([mn isEqualToString:@"dmb"] || [mn isEqualToString:@"dsb"]) && ops.count == 1) {
            static NSDictionary *bopt;
            static dispatch_once_t bonce;
            dispatch_once(&bonce, ^{
                bopt = @{@"oshld":@1u,@"oshst":@2u,@"osh":@3u,@"nshld":@5u,@"nshst":@6u,@"nsh":@7u,
                         @"ishld":@9u,@"ishst":@10u,@"ish":@11u,@"ld":@13u,@"st":@14u,@"sy":@15u};
            });
            NSNumber *o = bopt[ops[0]];
            if (!o) { if(error)*error=asmErr(@"bad barrier option '%@'",ops[0]); return 0; }
            uint32_t opc2 = [mn isEqualToString:@"dmb"] ? 5u : 4u;   // CRm-op2: dmb=101, dsb=100
            return 0xD503309Fu | ([o unsignedIntValue]<<8) | (opc2<<5);
        }
        if ([mn isEqualToString:@"isb"]) return 0xD5033FDFu;
    }
    if ([mn isEqualToString:@"mvn"]) { // orn Rd,ZR,Rm
        NEED(2); REG(0,rd,d64,dSP); REG(1,rm,m64,mSP);
        uint32_t sf=d64?0x80000000u:0;
        return 0x2A200000u | sf | ((uint32_t)rm<<16) | (31u<<5) | (uint32_t)rd;
    }

    // ── bitfield: uxtb/uxth/uxtw/sxtb/sxth/sxtw, lsl/lsr/asr (imm) ──
    if ([mn isEqualToString:@"uxtb"]||[mn isEqualToString:@"uxth"]||[mn isEqualToString:@"uxtw"]||
        [mn isEqualToString:@"sxtb"]||[mn isEqualToString:@"sxth"]||[mn isEqualToString:@"sxtw"]) {
        NEED(2); REG(0,rd,d64,dSP); REG(1,rn,n64,nSP);
        BOOL sign = [mn hasPrefix:@"s"];
        int imms = ([mn hasSuffix:@"b"])?7 : ([mn hasSuffix:@"h"])?15 : 31;
        // dest width (d64) picks 32- vs 64-bit BFM; SBFM/UBFM base per sign.
        uint32_t base = sign ? (d64?0x93400000u:0x13000000u) : (d64?0xD3400000u:0x53000000u);
        return base | (0u<<16) | ((uint32_t)imms<<10) | ((uint32_t)rn<<5) | (uint32_t)rd; // immr=0
    }
    if ([mn isEqualToString:@"lsl"]||[mn isEqualToString:@"lsr"]||[mn isEqualToString:@"asr"]||[mn isEqualToString:@"ror"]) {
        NEED(3); REG(0,rd,d64,dSP); REG(1,rn,n64,nSP);
        int64_t s;
        if (![ops[2] hasPrefix:@"#"]) {   // variable shift: LSLV/LSRV/ASRV/RORV
            BOOL w,ss; if(!parseReg(ops[2],&rm,&w,&ss)){if(error)*error=asmErr(@"bad shift reg");return 0;}
            if (!xaSameWidth(mn, d64, n64, error)) return 0;
            if (!xaSameWidth(mn, d64, w,   error)) return 0;
            uint32_t sf=d64?0x80000000u:0;
            uint32_t base=[mn isEqualToString:@"lsl"]?0x1AC02000u:[mn isEqualToString:@"lsr"]?0x1AC02400u:
                          [mn isEqualToString:@"asr"]?0x1AC02800u:0x1AC02C00u;
            return base|sf|((uint32_t)rm<<16)|((uint32_t)rn<<5)|(uint32_t)rd;
        }
        if (!parseImm(ops[2], &s)) { if(error)*error=asmErr(@"bad shift imm"); return 0; }
        int W = d64?64:32;
        if ([mn isEqualToString:@"lsl"]) {
            uint32_t immr=(uint32_t)((W - s)%W), imms=(uint32_t)(W-1-s);
            uint32_t base=d64?0xD3400000u:0x53000000u;
            return base | (immr<<16) | (imms<<10) | ((uint32_t)rn<<5)|(uint32_t)rd;
        } else if ([mn isEqualToString:@"lsr"]) {
            uint32_t base=d64?0xD3400000u:0x53000000u;
            return base | ((uint32_t)s<<16) | ((uint32_t)(W-1)<<10) | ((uint32_t)rn<<5)|(uint32_t)rd;
        } else {
            uint32_t base=d64?0x93400000u:0x13000000u;
            return base | ((uint32_t)s<<16) | ((uint32_t)(W-1)<<10) | ((uint32_t)rn<<5)|(uint32_t)rd;
        }
    }

    // ── mul family ──
    if ([mn isEqualToString:@"mul"]) { NEED(3); REG(0,rd,d64,dSP);REG(1,rn,n64,nSP);REG(2,rm,m64,mSP);
        return encMul(d64?0x9B000000u:0x1B000000u, rd,rn,rm,31); }
    if ([mn isEqualToString:@"madd"]||[mn isEqualToString:@"msub"]) { NEED(4);
        REG(0,rd,d64,dSP);REG(1,rn,n64,nSP);REG(2,rm,m64,mSP); BOOL w;BOOL s;REG(3,ra,w,s);
        uint32_t base = [mn isEqualToString:@"msub"] ? (d64?0x9B008000u:0x1B008000u):(d64?0x9B000000u:0x1B000000u);
        return encMul(base, rd,rn,rm,ra); }
    if ([mn isEqualToString:@"umull"]||[mn isEqualToString:@"smull"]) { NEED(3);
        BOOL w; REG(0,rd,w,dSP); REG(1,rn,w,nSP); REG(2,rm,w,mSP);
        return encMul([mn isEqualToString:@"umull"]?0x9BA00000u:0x9B200000u, rd,rn,rm,31); }
    // The high 64 bits of a 64x64 product (#309); Ra is 31.
    if ([mn isEqualToString:@"umulh"]||[mn isEqualToString:@"smulh"]) { NEED(3);
        BOOL w; REG(0,rd,w,dSP); REG(1,rn,w,nSP); REG(2,rm,w,mSP);
        return encMul([mn isEqualToString:@"umulh"]?0x9BC00000u:0x9B400000u, rd,rn,rm,31); }
    if ([mn isEqualToString:@"umaddl"]||[mn isEqualToString:@"smaddl"]||[mn isEqualToString:@"msubl"]) { NEED(4);
        BOOL w;BOOL s; REG(0,rd,w,dSP);REG(1,rn,w,nSP);REG(2,rm,w,mSP);REG(3,ra,w,s);
        return encMul([mn isEqualToString:@"smaddl"]?0x9B200000u:0x9BA00000u, rd,rn,rm,ra); }
    if ([mn isEqualToString:@"sdiv"]||[mn isEqualToString:@"udiv"]) { NEED(3);
        REG(0,rd,d64,dSP);REG(1,rn,n64,nSP);REG(2,rm,m64,mSP); uint32_t sf=d64?0x80000000u:0;
        uint32_t base=[mn isEqualToString:@"sdiv"]?0x1AC00C00u:0x1AC00800u;
        return base|sf|((uint32_t)rm<<16)|((uint32_t)rn<<5)|(uint32_t)rd; }

    // ── conditional select / cset ──
    if ([mn isEqualToString:@"cset"]) { NEED(2); REG(0,rd,d64,dSP);
        int cc=condCode(ops[1]); if(cc<0){if(error)*error=asmErr(@"bad cond %@",ops[1]);return 0;}
        uint32_t sf=d64?0x80000000u:0;
        return 0x1A800400u|sf|(31u<<16)|((uint32_t)(cc^1)<<12)|(31u<<5)|(uint32_t)rd; } // csinc Rd,ZR,ZR,inv
    // ── conditional compare ──
    // ccmp/ccmn Rn, #imm5|Rm, #nzcv, cond — compare when `cond` holds, otherwise
    // just set the flags to #nzcv. clang emits it for short-circuit comparisons
    // (`i < 0 || i >= n`), so the self-hosted runtime hit it as soon as a host C
    // file with a compound condition was assembled here.
    if ([mn isEqualToString:@"ccmp"]||[mn isEqualToString:@"ccmn"]) { NEED(4);
        REG(0,rn,n64,nSP);
        int cc=condCode(ops[3]); if(cc<0){if(error)*error=asmErr(@"bad cond %@",ops[3]);return 0;}
        int64_t nz; if(!parseImm(ops[2],&nz)||nz<0||nz>15){
            if(error)*error=asmErr(@"bad nzcv %@",ops[2]); return 0; }
        uint32_t sf=n64?0x80000000u:0;
        uint32_t op =[mn isEqualToString:@"ccmp"]?0x40000000u:0;   // bit 30
        uint32_t base=0x3A400000u|op|sf|((uint32_t)cc<<12)|((uint32_t)rn<<5)|(uint32_t)nz;
        if ([ops[1] hasPrefix:@"#"]) {
            int64_t imm; if(!parseImm(ops[1],&imm)||imm<0||imm>31){
                if(error)*error=asmErr(@"bad ccmp imm %@",ops[1]); return 0; }
            return base|0x800u|((uint32_t)imm<<16);              // immediate form
        }
        REG(1,rm,m64,mSP);
        return base|((uint32_t)rm<<16); }

    // csetm Rd,cond — csinv Rd,ZR,ZR,inv: all-ones on the condition, 0 otherwise.
    if ([mn isEqualToString:@"csetm"]) { NEED(2); REG(0,rd,d64,dSP);
        int cc=condCode(ops[1]); if(cc<0){if(error)*error=asmErr(@"bad cond %@",ops[1]);return 0;}
        uint32_t sf=d64?0x80000000u:0;
        return 0x5A800000u|sf|(31u<<16)|((uint32_t)(cc^1)<<12)|(31u<<5)|(uint32_t)rd; }
    // The four conditional selects differ only in bit 30 (invert) and bits 11:10
    // (increment). csinv/csneg turned up the first time a host C file was
    // compiled into the self-hosted runtime — clang emits csinv for a `?:` that
    // yields -1 — and the link failed with "unhandled mnemonic" rather than
    // wrong code, which is the good failure mode.
    // The two-operand conditional aliases clang emits for `c ? x+1 : x` and
    // friends: cinc/cinv/cneg Rd, Rn, cond == csinc/csinv/csneg Rd, Rn, Rn,
    // invert(cond). Found by the iOS platform shim (xtios.c, iOS.md stage 4)
    // — the first C the in-house link took that clang compiled to a cinc.
    if ([mn isEqualToString:@"cinc"]||[mn isEqualToString:@"cinv"]||[mn isEqualToString:@"cneg"]) { NEED(3);
        REG(0,rd,d64,dSP);REG(1,rn,n64,nSP);
        int cc=condCode(ops[2]); if(cc<0){if(error)*error=asmErr(@"bad cond");return 0;}
        uint32_t sf=d64?0x80000000u:0;
        uint32_t inv=([mn isEqualToString:@"cinv"]||[mn isEqualToString:@"cneg"])?0x40000000u:0;
        uint32_t op2=([mn isEqualToString:@"cinc"]||[mn isEqualToString:@"cneg"])?0x400u:0;
        return 0x1A800000u|inv|op2|sf|((uint32_t)rn<<16)|((uint32_t)(cc^1)<<12)|((uint32_t)rn<<5)|(uint32_t)rd; }
    if ([mn isEqualToString:@"csel"]||[mn isEqualToString:@"csinc"]
        ||[mn isEqualToString:@"csinv"]||[mn isEqualToString:@"csneg"]) { NEED(4);
        REG(0,rd,d64,dSP);REG(1,rn,n64,nSP);REG(2,rm,m64,mSP);
        int cc=condCode(ops[3]); if(cc<0){if(error)*error=asmErr(@"bad cond");return 0;}
        uint32_t sf=d64?0x80000000u:0;
        uint32_t inv=([mn isEqualToString:@"csinv"]||[mn isEqualToString:@"csneg"])?0x40000000u:0;
        uint32_t op2=([mn isEqualToString:@"csinc"]||[mn isEqualToString:@"csneg"])?0x400u:0;
        return 0x1A800000u|inv|op2|sf|((uint32_t)rm<<16)|((uint32_t)cc<<12)|((uint32_t)rn<<5)|(uint32_t)rd; }

    // ── loads/stores (single) ──
    // mnemonic -> @[uoff-base, unscaled-base, log2scale]; ldur/stur force unscaled.
    static NSDictionary *ldst, *unsc_only; if(!ldst){ ldst=@{
        @"str": @[@0xB9000000,@0xB8000000,@2], @"ldr": @[@0xB9400000,@0xB8400000,@2],
        @"strb":@[@0x39000000,@0x38000000,@0], @"ldrb":@[@0x39400000,@0x38400000,@0],
        @"strh":@[@0x79000000,@0x78000000,@1], @"ldrh":@[@0x79400000,@0x78400000,@1],
        @"ldrsb":@[@0x39C00000,@0x38C00000,@0], @"ldrsh":@[@0x79C00000,@0x78C00000,@1],
        @"ldrsw":@[@0xB9800000,@0xB8800000,@2],
    }; unsc_only=@{
        @"stur":@[@0xB8000000,@0xB8000000,@2], @"ldur":@[@0xB8400000,@0xB8400000,@2],
        @"sturb":@[@0x38000000,@0x38000000,@0],@"ldurb":@[@0x38400000,@0x38400000,@0],
        @"sturh":@[@0x78000000,@0x78000000,@1],@"ldurh":@[@0x78400000,@0x78400000,@1],
        @"ldursb":@[@0x38C00000,@0x38C00000,@0],@"ldursh":@[@0x78C00000,@0x78C00000,@1],
        @"ldursw":@[@0xB8800000,@0xB8800000,@2],
    }; }
    NSArray *info = ldst[mn] ?: unsc_only[mn];
    // FP load/store: ldr/str of an s/d register (V=1 forms)
    if (([mn isEqualToString:@"ldr"]||[mn isEqualToString:@"str"]) && ops.count>=2) {
        int ft,fz; if (parseFReg(ops[0],&ft,&fz)) {
            BOOL isL=[mn isEqualToString:@"ldr"]; int fscale=fz; // s->2, d->3, q->4
            // b and h (fz 0, 1) carry their size in bits 31:30 as s and d do.
            uint32_t fbase = (fz==4)?(isL?0x3DC00000u:0x3D800000u)  // 128-bit q (NEON)
                           : (fz==3)?(isL?0xFD400000u:0xFD000000u)
                           : (fz==2)?(isL?0xBD400000u:0xBD000000u)
                           : ((uint32_t)fz<<30)|(isL?0x3D400000u:0x3D000000u);
            NSString *fmem=ops[1];
            NSString *fin=([fmem hasPrefix:@"["]&&[fmem hasSuffix:@"]"])?[fmem substringWithRange:NSMakeRange(1,fmem.length-2)]:fmem;
            if ([fin rangeOfString:@"@PAGEOFF"].location!=NSNotFound) {   // [Xn, sym@PAGEOFF]
                NSArray *fp2=splitOperands(fin); int fbn2; BOOL w,s;
                if (fp2.count>=2 && parseReg(fp2[0],&fbn2,&w,&s)) {
                    NSString *sy=fp2[1]; NSString *bare=[sy substringToIndex:[sy rangeOfString:@"@"].location];
                    XAArm64Fixup *f=[XAArm64Fixup new]; f.offset=pc; f.symbol=bare; f.kind=XAArm64FixupPageOff12; f.scale=(uint32_t)fscale;
                    if(_fixups)[_fixups addObject:f];
                    return fbase | ((uint32_t)fbn2<<5) | (uint32_t)ft;
                }
            }
            // register-offset form:  [Xn, Wm, uxtw #s] / [Xn, Xm, lsl #s].
            // The immediate paths below (via parseMem) cannot express it, so a
            // scaled double store `str d8, [x11, w10, uxtw #3]` was rejected as
            // "bad offset w10" (c2xc bug 34). The V=1 register-offset word is
            // the scaled-immediate base with bit 24 (the unsigned-offset flag)
            // cleared and bits 21 and 11-10 set — mirroring the GP path below.
            {
                NSArray *fmp = splitOperands(fin);
            // NB: `frm2` would be a local here, but mingw's dlgs.h
            // #defines frm1..frm4 as dialog-control ids, so the name
            // expands to 0x0435 and `make win64` fails to parse this
            // declaration. Renamed rather than #undef'd.
                int frn2, frmr2; BOOL fw1,fw2,fs1,fs2;
                if (fmp.count>=2 && parseReg(fmp[0],&frn2,&fw1,&fs1)
                                 && parseReg(fmp[1],&frmr2,&fw2,&fs2)) {
                    uint32_t regBase = (fbase & ~0x01000000u) | 0x00200000u | 0x00000800u;
                    uint32_t option = fw2 ? 3u : 2u;   // Xm -> uxtx, Wm -> uxtw
                    uint32_t S = 0;
                    for (NSUInteger k=2;k<fmp.count;k++){
                        NSString *e=[fmp[k] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
                        static NSDictionary *fem; if(!fem) fem=@{@"uxtb":@0,@"uxth":@1,@"uxtw":@2,@"uxtx":@3,@"lsl":@3,@"sxtb":@4,@"sxth":@5,@"sxtw":@6,@"sxtx":@7};
                        NSString *ew=[[e componentsSeparatedByString:@" "] firstObject]; NSNumber *o=fem[ew]; if(o) option=o.unsignedIntValue;
                        NSRange h=[e rangeOfString:@"#"]; if(h.location!=NSNotFound) S=1;
                    }
                    // The option field IMPLIES the index width (uxtw/sxtw ↔ Wm,
                    // lsl/uxtx/sxtx ↔ Xm); a mismatched spelling would read the
                    // other view of the register, so reject it like the GP path.
                    if ((option == 3u || option == 7u) != (BOOL)fw2) {
                        if(error)*error=asmErr(@"%@ index extend requires %s register (got %@)",
                                               mn, (option==3u||option==7u)?"an X":"a W", fmp[1]);
                        return 0;
                    }
                    return regBase | ((uint32_t)frmr2<<16) | (option<<13) | (S<<12)
                                   | ((uint32_t)frn2<<5) | (uint32_t)ft;
                }
            }
            int fbn; int64_t foff; int fmode; NSError *fe=nil;
            if(!parseMem(ops,1,&fbn,&foff,&fmode,&fe)){if(error)*error=fe;return 0;}
            if (fmode==0 && foff>=0 && (foff%(1<<fscale))==0 && (foff>>fscale)<=0xFFF)
                return fbase | ((uint32_t)(foff>>fscale)<<10) | ((uint32_t)fbn<<5) | (uint32_t)ft;
            if (foff < -256 || foff > 255) { if(error)*error=asmErr(@"load/store offset out of range (the unscaled and indexed forms reach -256..255)"); return 0; }
            uint32_t imm9=(uint32_t)(foff&0x1FF);
            // The unscaled, pre- and post-index forms are the unsigned-offset
            // opcode with bit 24 clear, and the size field from the register:
            // b 00, h 01, s 10, d 11, and q 00 (its opc says 128 bits). Bit 24
            // was kept and q took size 10, so `str s0, [x1], #4` encoded an
            // unsigned-offset store. As the port.
            uint32_t unscBase=(fbase&0x3EFFFFFFu)|((fz==4)?0u:((uint32_t)fz<<30));
            uint32_t idx=(fmode==1)?0xC00u:(fmode==2)?0x400u:0x000u;
            return (unscBase & ~0x00000C00u) | (imm9<<12) | idx | ((uint32_t)fbn<<5) | (uint32_t)ft;
        }
    }
    if (info) {
        BOOL forceUnscaled = (unsc_only[mn] != nil);
        NEED(2); BOOL t64,tSP; REG(0,rd,t64,tSP);
        int scale=[info[2] intValue];
        uint32_t uoff=[info[0] unsignedIntValue], unsc=[info[1] unsignedIntValue];
        BOOL isLDR = [mn isEqualToString:@"ldr"]||[mn isEqualToString:@"str"]
                   ||[mn isEqualToString:@"ldur"]||[mn isEqualToString:@"stur"];
        if (isLDR) {   // width from Rt sets size field + scale
            uint32_t sizeBits = t64 ? 0xC0000000u : 0x80000000u;
            scale = t64 ? 3 : 2;
            uoff = (uoff & 0x3FFFFFFFu) | sizeBits;
            unsc = (unsc & 0x3FFFFFFFu) | sizeBits;
        }
        // register-offset form?  "[Xn, Wm, uxtw #s]" / "[Xn, Xm, lsl #s]"
        NSString *mem = ops[1];
        NSString *inner = ([mem hasPrefix:@"["]&&[mem hasSuffix:@"]"]) ? [mem substringWithRange:NSMakeRange(1,mem.length-2)] : mem;
        // scaled ld/st with a symbol page-offset:  [Xn, sym@PAGEOFF]  (adrp + ld/st)
        BOOL innerIsGot = [inner rangeOfString:@"@GOTPAGEOFF"].location != NSNotFound;
        if (innerIsGot || [inner rangeOfString:@"@PAGEOFF"].location!=NSNotFound) {
            NSArray *sp2=splitOperands(inner); int bn; BOOL w,s;
            if (sp2.count>=2 && parseReg(sp2[0],&bn,&w,&s)) {
                NSString *sy=sp2[1]; NSString *bare=[sy substringToIndex:[sy rangeOfString:@"@"].location];
                XAArm64Fixup *f=[XAArm64Fixup new]; f.offset=pc; f.symbol=bare;
                // A GOT slot is always 8 bytes, so the writer scales the
                // displacement by 8 itself; the access size is irrelevant here.
                f.kind = innerIsGot ? XAArm64FixupGotPageOff12 : XAArm64FixupPageOff12;
                f.scale = innerIsGot ? 0 : (uint32_t)scale;
                if(_fixups)[_fixups addObject:f];
                return uoff | ((uint32_t)bn<<5) | (uint32_t)rd;   // imm12=0, patched by the linker
            }
        }
        NSArray *mp = splitOperands(inner);
        int trn,trm; BOOL w1,w2,s1,s2;
        if (mp.count>=2 && parseReg(mp[0],&trn,&w1,&s1) && parseReg(mp[1],&trm,&w2,&s2)) {
            uint32_t regBase = (unsc & 0x3FFFFFFFu) | (isLDR?(t64?0xC0000000u:0x80000000u):(unsc&0xC0000000u)) | 0x00200800u;
            uint32_t option = w2 ? 3u : 2u;   // Xm -> uxtx(3 via lsl), Wm -> uxtw(2)
            uint32_t S = 0;
            for (NSUInteger k=2;k<mp.count;k++){
                NSString *e=[mp[k] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
                static NSDictionary *em; if(!em) em=@{@"uxtb":@0,@"uxth":@1,@"uxtw":@2,@"uxtx":@3,@"lsl":@3,@"sxtb":@4,@"sxth":@5,@"sxtw":@6,@"sxtx":@7};
                NSString *w=[[e componentsSeparatedByString:@" "] firstObject]; NSNumber *o=em[w]; if(o) option=o.unsignedIntValue;
                NSRange h=[e rangeOfString:@"#"]; if(h.location!=NSNotFound) S=1; // explicit amount -> S=1
            }
            // The option field IMPLIES the index width (uxtw/sxtw ↔ Wm,
            // lsl/sxtx ↔ Xm); there is no separate bit, so a mismatched
            // spelling would encode an instruction reading the OTHER view
            // of the register — `[x1, x2, uxtw #3]` executed as w2 (blewit
            // finding #8). Reject it, like the reference assembler does.
            if ((option == 3u || option == 7u) != (BOOL)w2) {
                if(error)*error=asmErr(@"%@ index extend requires %s register (got %@)",
                                       mn, (option==3u||option==7u)?"an X":"a W", mp[1]);
                return 0;
            }
            return regBase | ((uint32_t)trm<<16) | (option<<13) | (S<<12) | ((uint32_t)trn<<5) | (uint32_t)rd;
        }
        int base; int64_t offv; int mode; NSError *e=nil;
        if(!parseMem(ops,1,&base,&offv,&mode,&e)){ if(error)*error=e; return 0; }
        if (!forceUnscaled && mode==0 && offv>=0 && (offv % (1<<scale))==0 && (offv>>scale)<=0xFFF) {
            return uoff | ((uint32_t)(offv>>scale)<<10) | ((uint32_t)base<<5) | (uint32_t)rd;
        }
        // The unscaled, pre- and post-index forms carry a signed 9-bit byte
        // offset; masking a wider one gave a different address in silence.
        if (offv < -256 || offv > 255) { if(error)*error=asmErr(@"load/store offset out of range (the unscaled and indexed forms reach -256..255)"); return 0; }
        uint32_t imm9 = (uint32_t)(offv & 0x1FF);
        uint32_t idx = (mode==1)?0xC00u : (mode==2)?0x400u : 0x000u; // pre=11,post=01,unscaled=00
        return unsc | (imm9<<12) | idx | ((uint32_t)base<<5) | (uint32_t)rd;
    }

    // ── load/store pair (GPR and FP/SIMD) ──
    if ([mn isEqualToString:@"stp"]||[mn isEqualToString:@"ldp"]) {
        NEED(3); BOOL a64,b64,aSP,bSP; int rt,rt2,fz,fz2; BOOL L=[mn isEqualToString:@"ldp"];
        int base; int64_t off; int mode; NSError *e=nil;
        if (parseFReg(ops[0],&rt,&fz) && parseFReg(ops[1],&rt2,&fz2)) {   // FP pair: s/d/q
            if(!parseMem(ops,2,&base,&off,&mode,&e)){if(error)*error=e;return 0;}
            int scale=fz; int64_t imm7=off>>scale;                       // s->2,d->3,q->4
            if (!pairOffsetOk(off, scale, error)) return 0;
            uint32_t fb = (fz==4)?(mode==1?0xAD800000u:mode==2?0xAC800000u:0xAD000000u)
                        : (fz==3)?(mode==1?0x6D800000u:mode==2?0x6C800000u:0x6D000000u)
                                 :(mode==1?0x2D800000u:mode==2?0x2C800000u:0x2D000000u);
            if (L) fb |= 0x00400000u;
            return fb | ((uint32_t)(imm7 & 0x7F)<<15) | ((uint32_t)rt2<<10) | ((uint32_t)base<<5) | (uint32_t)rt;
        }
        if(!parseReg(ops[0],&rt,&a64,&aSP)||!parseReg(ops[1],&rt2,&b64,&bSP)){if(error)*error=asmErr(@"bad pair reg");return 0;}
        if(!parseMem(ops,2,&base,&off,&mode,&e)){if(error)*error=e;return 0;}
        int scale=a64?3:2; int64_t imm7=off>>scale;
        if (!pairOffsetOk(off, scale, error)) return 0;
        uint32_t base32;   // 32-bit: offset 0x29.., pre 0x29800000, post 0x28800000; 64-bit: 0xA9../0xA9800000/0xA8800000
        if (mode==0) base32 = a64?0xA9000000u:0x29000000u;
        else if (mode==1) base32 = a64?0xA9800000u:0x29800000u;
        else base32 = a64?0xA8800000u:0x28800000u;
        if (L) base32 |= 0x00400000u;
        return base32 | ((uint32_t)(imm7 & 0x7F)<<15) | ((uint32_t)rt2<<10) | ((uint32_t)base<<5) | (uint32_t)rt;
    }

    // ── adrp / adr ──
    if ([mn isEqualToString:@"adrp"]||[mn isEqualToString:@"adr"]) {
        NEED(2); REG(0,rd,d64,dSP);
        // symbol operand (possibly @PAGE/@PAGEOFF) -> imm 0 + fixup for adrp
        NSString *sym=ops[1]; NSString *bare=sym;
        NSRange at=[sym rangeOfString:@"@"]; if(at.location!=NSNotFound) bare=[sym substringToIndex:at.location];
        unichar c0 = bare.length ? [bare characterAtIndex:0] : 0;   // _, ., or any letter (incl clang's l_.str)
        if (c0=='_'||c0=='.'||(c0>='A'&&c0<='Z')||(c0>='a'&&c0<='z')) {
            // `sym@GOTPAGE` is the page of the symbol's __got SLOT, not of the
            // symbol — the target is an imported DATA symbol (libSystem's
            // ___stderrp is the one that matters here) which has no in-image
            // address to take. Without this the whole self-host link fell back
            // to clang for every program that touches stderr, which is every
            // program that links the host runtime.
            BOOL isGot = (at.location != NSNotFound)
                && [[sym substringFromIndex:at.location] hasPrefix:@"@GOTPAGE"];
            XAArm64Fixup *f=[XAArm64Fixup new]; f.offset=pc; f.symbol=bare;
            if ([mn isEqualToString:@"adrp"])
                f.kind = isGot ? XAArm64FixupGotPage21 : XAArm64FixupPage21;
            else
                f.kind = isGot ? XAArm64FixupGotPageOff12 : XAArm64FixupPageOff12;
            if(_fixups) [_fixups addObject:f];
            return ([mn isEqualToString:@"adrp"]?0x90000000u:0x10000000u) | (uint32_t)rd;
        }
        if(error)*error=asmErr(@"adr needs symbol"); return 0;
    }

    // ── branches ──
    if ([mn isEqualToString:@"b"]||[mn isEqualToString:@"bl"]) {
        NEED(1); NSString *tgt=ops[0]; BOOL isLocal=NO; uint32_t addr=0;
        if (resolve) addr=resolve(tgt,&isLocal);
        uint32_t base=[mn isEqualToString:@"bl"]?0x94000000u:0x14000000u;
        if (isLocal) {
            int32_t rel=((int32_t)addr-(int32_t)pc)>>2;
            if (rel < -(1 << 25) || rel >= (1 << 25)) { if(error)*error=asmErr(@"b/bl out of range (reaches +/-128MB)"); return 0; }
            return base | ((uint32_t)rel & 0x03FFFFFFu);
        }
        XAArm64Fixup *f=[XAArm64Fixup new]; f.offset=pc; f.symbol=tgt; f.kind=XAArm64FixupBranch26;
        if(_fixups)[_fixups addObject:f];
        return base;
    }
    // Conditional branches carry a SIGNED offset in a narrow field — 19 bits
    // (±1 MB) for b.cond/cbz/cbnz, 14 (±32 KB) for tbz/tbnz. Masking an
    // out-of-range displacement into the field produces a valid-looking
    // instruction that jumps somewhere else entirely, and the program dies far
    // away with a PC in the middle of nothing. So each one is CHECKED: an
    // over-long branch is an assembly error, not a silent miscompile.
    //
    // The check exists because it fired: a self-hosted link of a program with
    // the Foundation plus the self-hosted preprocessor crashed with the PC on
    // the stack, and the cause was a truncated conditional branch.
    if ([mn hasPrefix:@"b."]) {
        NEED(1); int cc=condCode([mn substringFromIndex:2]); if(cc<0){if(error)*error=asmErr(@"bad cond %@",mn);return 0;}
        BOOL isLocal=NO; uint32_t addr=resolve?resolve(ops[0],&isLocal):0;
        int32_t rel=isLocal?(((int32_t)addr-(int32_t)pc)>>2):0;
        if (rel < -(1<<18) || rel >= (1<<18)) {
            if(error)*error=asmErr(@"conditional branch out of range (%d instructions to '%@'; "
                                    @"b.cond reaches ±1MB)", rel, ops[0]);
            return 0;
        }
        return 0x54000000u | (((uint32_t)rel & 0x7FFFF)<<5) | (uint32_t)cc;
    }
    if ([mn isEqualToString:@"cbz"]||[mn isEqualToString:@"cbnz"]) {
        NEED(2); REG(0,rd,d64,dSP); BOOL isLocal=NO; uint32_t addr=resolve?resolve(ops[1],&isLocal):0;
        int32_t rel=isLocal?(((int32_t)addr-(int32_t)pc)>>2):0;
        if (rel < -(1<<18) || rel >= (1<<18)) {
            if(error)*error=asmErr(@"%@ out of range (%d instructions to '%@'; reaches ±1MB)",
                                   mn, rel, ops[1]);
            return 0;
        }
        uint32_t base=[mn isEqualToString:@"cbnz"]?0x35000000u:0x34000000u; if(d64) base|=0x80000000u;
        return base | (((uint32_t)rel & 0x7FFFF)<<5) | (uint32_t)rd;
    }
    if ([mn isEqualToString:@"tbz"]||[mn isEqualToString:@"tbnz"]) {   // test bit & branch (imm14)
        NEED(3); BOOL w,sp; REG(0,rd,w,sp);
        int64_t bit; if(!parseImm(ops[1],&bit)){if(error)*error=asmErr(@"bad tb bit");return 0;}
        BOOL isLocal=NO; uint32_t addr=resolve?resolve(ops[2],&isLocal):0;
        int32_t rel=isLocal?(((int32_t)addr-(int32_t)pc)>>2):0;
        if (rel < -(1<<13) || rel >= (1<<13)) {
            if(error)*error=asmErr(@"%@ out of range (%d instructions to '%@'; reaches ±32KB)",
                                   mn, rel, ops[2]);
            return 0;
        }
        uint32_t op=[mn isEqualToString:@"tbnz"]?1u:0u;
        return 0x36000000u | (((uint32_t)(bit>>5)&1)<<31) | (op<<24) | (((uint32_t)bit&0x1F)<<19)
             | (((uint32_t)rel & 0x3FFF)<<5) | (uint32_t)rd;
    }
    if ([mn isEqualToString:@"ret"]) { int r=30; if(ops.count){BOOL w,s;REG(0,r,w,s);} return 0xD65F0000u|((uint32_t)r<<5); }
    // system: svc/brk #imm16 (syscall / breakpoint — the self-host crt svc-exits)
    if (([mn isEqualToString:@"svc"]||[mn isEqualToString:@"brk"]||[mn isEqualToString:@"hlt"]) && ops.count==1) {
        int64_t imm=0; parseImm(ops[0],&imm);
        uint32_t base = [mn isEqualToString:@"svc"]?0xD4000001u : [mn isEqualToString:@"brk"]?0xD4200000u : 0xD4400000u;
        return base | (((uint32_t)imm & 0xFFFF)<<5);
    }
    if ([mn isEqualToString:@"blr"]||[mn isEqualToString:@"br"]) { NEED(1); BOOL w,s;REG(0,rn,w,s);
        return ([mn isEqualToString:@"blr"]?0xD63F0000u:0xD61F0000u)|((uint32_t)rn<<5); }
    if ([mn isEqualToString:@"brk"]) { NEED(1); int64_t imm;parseImm(ops[0],&imm); return 0xD4200000u|(((uint32_t)imm&0xFFFF)<<5); }
    if ([mn isEqualToString:@"nop"]) return 0xD503201Fu;

    if (error) *error = asmErr(@"unhandled mnemonic: %@", mn);
    return 0;
}

// Emit the bytes of a data directive (.byte/.hword/.short/.word/.long/.quad/
// .ascii/.asciz/.space/.zero) into `out`; returns NO if `l` is not one. Numeric
// operands only (a symbol-valued .quad would need a rebase — not emitted here).
static BOOL emitDataDirective(NSString *l, NSMutableData *out, NSError **err) {
    NSRange sp = [l rangeOfCharacterFromSet:[NSCharacterSet whitespaceCharacterSet]];
    NSString *mn = sp.location==NSNotFound ? l : [l substringToIndex:sp.location];
    NSString *rest = sp.location==NSNotFound ? @"" :
        [[l substringFromIndex:sp.location] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    int width = 0;
    if ([mn isEqualToString:@".byte"]) width=1;
    else if ([mn isEqualToString:@".hword"]||[mn isEqualToString:@".short"]||[mn isEqualToString:@".2byte"]) width=2;
    else if ([mn isEqualToString:@".word"]||[mn isEqualToString:@".long"]||[mn isEqualToString:@".4byte"]) width=4;
    else if ([mn isEqualToString:@".quad"]||[mn isEqualToString:@".8byte"]
             ||[mn isEqualToString:@".xword"]) width=8;   // .xword: the ELF spelling
    else if ([mn isEqualToString:@".ascii"]||[mn isEqualToString:@".asciz"]||[mn isEqualToString:@".string"]) {
        NSData *sd=XAGasStringDecode(rest, ![mn isEqualToString:@".ascii"]);
        if (!sd) { if(err)*err=asmErr(@"bad string %@",l); return NO; }
        [out appendData:sd];
        return YES;
    }
    else if ([mn isEqualToString:@".space"]||[mn isEqualToString:@".zero"]) {
        NSArray *a=splitOperands(rest); int64_t n=0,fill=0; parseImm(a[0],&n);
        if (a.count>1) parseImm(a[1],&fill);
        // A zero run is one length change, not one append per byte.
        if ((uint8_t)fill == 0) { if (n > 0) [out increaseLengthBy:(NSUInteger)n]; return YES; }
        for (int64_t i=0;i<n;i++){ uint8_t b=(uint8_t)fill; [out appendBytes:&b length:1]; } return YES;
    }
    else return NO;
    // width-based comma list
    for (NSString *tok in splitOperands(rest)) {
        int64_t v; if(!parseImm(tok,&v)){ if(err)*err=asmErr(@"bad data value '%@' in %@",tok,l); return NO; }
        for (int i=0;i<width;i++){ uint8_t b=(uint8_t)(v>>(8*i)); [out appendBytes:&b length:1]; }
    }
    return YES;
}

// If `l` is `.quad <symbol>` / `.8byte <symbol>` (a symbol-valued pointer, not a
// number), return the bare symbol name; else nil. These become an 8-byte rebased
// pointer in __data (e.g. a vtable's method-pointer slot).
static NSString *quadSymbolOperand(NSString *l) {
    NSRange sp = [l rangeOfCharacterFromSet:[NSCharacterSet whitespaceCharacterSet]];
    if (sp.location == NSNotFound) return nil;
    NSString *mn = [l substringToIndex:sp.location];
    if (![mn isEqualToString:@".quad"] && ![mn isEqualToString:@".8byte"]
        && ![mn isEqualToString:@".xword"]) return nil;
    NSString *rest = [[l substringFromIndex:sp.location] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if ([rest rangeOfString:@","].location != NSNotFound) return nil;   // a list -> numeric path
    int64_t v; if (parseImm(rest, &v)) return nil;                       // parses as a number -> numeric
    unichar c = rest.length ? [rest characterAtIndex:0] : 0;
    return (c=='_'||c=='.'||c=='L'||(c>='A'&&c<='Z')||(c>='a'&&c<='z')) ? rest : nil;
}

// An ELF `.comm name,size,align` gives the alignment in BYTES, Mach-O's in
// log2 (#788). clang's ELF output, which the generated runtimes are, writes it
// tab-separated; the code generator writes Mach-O's, space-separated. So a
// tab-separated `.comm` with a power-of-two alignment is rewritten to Mach-O's
// spelling with the log2, space-separated, which the pass leaves alone the
// second time round. As the port.
static NSString *elfCommToMacho(NSString *l) {
    if (![l hasPrefix:@"\t.comm\t"]) return l;
    NSArray<NSString *> *p = [[l substringFromIndex:7] componentsSeparatedByString:@","];
    if (p.count != 3) return l;
    NSCharacterSet *ws = [NSCharacterSet whitespaceCharacterSet];
    NSString *a = [p[2] stringByTrimmingCharactersInSet:ws];
    if (a.length == 0) return l;
    uint64_t v = 0;
    for (NSUInteger i = 0; i < a.length; i++) {
        unichar ch = [a characterAtIndex:i];
        if (ch < '0' || ch > '9') return l;
        v = v * 10 + (uint64_t)(ch - '0');
    }
    if (v == 0 || (v & (v - 1)) != 0) return l;
    int lg = 0;
    while ((1ull << lg) < v) lg++;
    return [NSString stringWithFormat:@"    .comm %@, %@, %d",
                                      [p[0] stringByTrimmingCharactersInSet:ws],
                                      [p[1] stringByTrimmingCharactersInSet:ws], lg];
}

+ (NSString *)machoDialectFromElf:(NSString *)elfAsm {
    if (!elfAsm) return @"";
    NSRegularExpression *(^rx)(NSString *) = ^(NSString *p){
        return [NSRegularExpression regularExpressionWithPattern:p options:0 error:NULL];
    };
    // `:got_lo12:` before `:got:` and `:lo12:` is not strictly required (neither
    // shorter pattern can match inside it), but the order states the intent.
    NSRegularExpression *gotLo = rx(@":got_lo12:([A-Za-z_$.][A-Za-z0-9_$.]*)");
    NSRegularExpression *got   = rx(@":got:([A-Za-z_$.][A-Za-z0-9_$.]*)");
    NSRegularExpression *lo12  = rx(@":lo12:([A-Za-z_$.][A-Za-z0-9_$.]*)");
    // A bare symbol operand on adrp. Anything already carrying an `@` modifier
    // is left alone, which is what makes this idempotent.
    NSRegularExpression *adrp  = rx(@"^(\\s*adrp\\s+[A-Za-z0-9]+\\s*,\\s*)"
                                    "([A-Za-z_$.][A-Za-z0-9_$.]*)\\s*$");
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (NSString *lineIn in [elfAsm componentsSeparatedByString:@"\n"]) {
        // Through XTRegexReplace: GNUstep returns nil for a blank line, and
        // assigning that back would discard the rest of the line's rewriting
        // silently. See XTRegexCompat.h.
        NSString *l = lineIn;
        l = XTRegexReplace(gotLo, l, @"$1@GOTPAGEOFF");
        l = XTRegexReplace(got,   l, @"$1@GOTPAGE");
        l = XTRegexReplace(lo12,  l, @"$1@PAGEOFF");
        l = elfCommToMacho(l);
        l = XTRegexReplace(adrp,  l, @"$1$2@PAGE");
        [out addObject:l];
    }
    return [out componentsJoinedByString:@"\n"];
}

- (NSData *)assemble:(NSString *)asmText error:(NSError **)error {
    _fixups=[NSMutableArray array]; _symbols=[NSMutableDictionary dictionary];
    _data=[NSMutableData data]; _dataAlignment=1; _dataSymbolNames=[NSMutableSet set]; _globalNames=[NSMutableSet set];
    _commonSymbols=[NSMutableDictionary dictionary];
    _modInit=[NSMutableData data]; _modInitFixups=[NSMutableArray array];
    NSArray<NSString *> *rawLines=[asmText componentsSeparatedByString:@"\n"];
    // section 0 = __text (code), 1 = __DATA,__data. Each has its own address
    // space (section-relative); the linker assigns final bases.
    // Pass 1: assign section-relative addresses to labels; collect text insns
    // and data directives in program order per section.
    NSMutableArray<NSString *> *insns=[NSMutableArray array];
    uint64_t textAddr=0, dataAddr=0; int section=0;
    BOOL inModInit=NO;   // bug 066: inside __DATA,__mod_init_func
    XTDwarfWriter *dwarf = nil;   // -g: the line table, if the text has one
    long long pendingFrame = 16;  // -g: the call frame's distance above x29 (.xc_frame)
    for (NSString *raw in rawLines) {
        NSString *l=stripComment(raw);
        l=[l stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if(l.length==0) continue;
        // A line starting with '.' is a directive UNLESS it ends with ':' — then
        // it is a local label like `.Lmain_retain_done_0:` (clang / our ARC
        // guards), which must be recorded, not skipped as an unknown directive.
        // `.word` / `.inst` <constant> in the text is an instruction given by
        // its encoding (the AMX kernel's, #799): a word of the code, counted
        // and placed like any other. It was taken for a directive and dropped.
        if(section==0 && ([l hasPrefix:@".word "] || [l hasPrefix:@".word\t"] || [l hasPrefix:@".inst "] || [l hasPrefix:@".inst\t"])) {
            [insns addObject:l]; textAddr+=4; continue;
        }
        if([l hasPrefix:@"."] && ![l hasSuffix:@":"]) {
            if([l hasPrefix:@".text"]) { section=0; inModInit=NO; continue; }
            if([l hasPrefix:@".section"]) {   // __text stays code; __cstring/__const/__DATA -> data
                section=([l rangeOfString:@"__text"].location!=NSNotFound)?0:1;
                // Bug 066: __mod_init_func's pointers are ordinary __DATA bytes
                // — but dyld runs them only if a SECTION says what they are, and
                // folding them anonymously into __data is exactly why load-time
                // constructors never ran. The bytes still go to `_data`; only
                // the RANGE is remembered, for the writer to describe.
                // Bug 124: match the section name WITHOUT its leading
                // underscores, and accept the ELF spelling too.
                //
                // The android driver runs the whole unit through
                // stripSymbolUnderscoreArm64, whose regex strips one `_` after a
                // comma — so `.section __DATA,__mod_init_func,mod_init_funcs`
                // arrives here as `.section _DATA,_mod_init_func,...` and a
                // needle of `__mod_init_func` misses. The pointers then folded
                // anonymously into `_data`, which is exactly the state bug 066
                // fixed for Mach-O, so no load-time constructor ever ran on
                // android. `.init_array` covers the other route in, where
                // XTMachOToElfArm64 renames the directive instead; the leading
                // dot keeps `.preinit_array` from matching.
                inModInit = (section==1 &&
                    ([l rangeOfString:@"mod_init_func"].location!=NSNotFound ||
                     [l rangeOfString:@".init_array"].location!=NSNotFound));
                continue; }
            if([l hasPrefix:@".data"]) { section=1; inModInit=NO; continue; }
            // ELF spelling. Zero bytes emitted here are still the LAST thing in
            // the image's data, and the writers drop a trailing zero run from
            // the file, so .bss costs nothing on disk.
            if([l hasPrefix:@".bss"]) { section=1; continue; }
            // NOTE (bug 066): a `.p2align` seen INSIDE __mod_init_func pads
            // `_data`, not `_modInit` — it aligns the buffer the pointers are
            // not in. Harmless, because the linker 8-aligns the merged __data
            // before appending the array, so the pointers land aligned however
            // this directive falls; it costs at most 7 bytes of __data padding.
            // Left as is rather than "fixed" because changing it moves the
            // bytes of every linked arm64 image for no behavioural gain — but
            // anything ELSE ever emitted into that section would need this
            // sorted out first.
            if([l hasPrefix:@".align"]||[l hasPrefix:@".p2align"]){
                int64_t a; NSScanner*s=[NSScanner scannerWithString:[l substringFromIndex:([l hasPrefix:@".p2align"]?8:6)]];
                [s scanInteger:(NSInteger*)&a]; uint64_t al=1ull<<a;
                // In text the padding is NOPS, emitted as instructions: an
                // alignment there only ever falls between whole instructions,
                // and moving the address without emitting anything would put
                // every later label out of step with the bytes.
                if(section==0){ while(textAddr%al){ [insns addObject:@"nop"]; textAddr+=4; } } else { if(al>_dataAlignment) _dataAlignment=(NSUInteger)al; while(dataAddr%al){ uint8_t z=0;[_data appendBytes:&z length:1]; dataAddr++; } }
                continue;
            }
            if([l hasPrefix:@".comm"]||[l hasPrefix:@".zerofill"]||[l hasPrefix:@".lcomm"]) {
                // Zero-init global (BSS), allocated in __data:
                //   .comm/.lcomm  name, size, align            (name at operand 0)
                //   .zerofill     SEG, SECT, name, size, align  (name at operand 2)
                // The mnemonic may be separated from its operands by a TAB —
                // clang's ELF output is tab-separated where its Mach-O output is
                // not, and splitting on a literal space threw NSRangeException
                // on the first `.comm` of an NDK-generated runtime.
                NSRange ws = [l rangeOfCharacterFromSet:[NSCharacterSet whitespaceCharacterSet]];
                if (ws.location == NSNotFound) continue;
                NSArray *a = splitOperands([l substringFromIndex:ws.location + 1]);
                NSUInteger ni = [l hasPrefix:@".zerofill"] ? 2 : 0;   // index of the name operand
                if (a.count > ni+1) {
                    NSString *nm = [a[ni] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
                    int64_t sz=0, alg=0; parseImm(a[ni+1],&sz); if(a.count>ni+2) parseImm(a[ni+2],&alg);
                    // `.comm` is a COMMON (external tentative def): NO storage in
                    // this object, so the linker gives it one shared zero-filled
                    // slot and every unit binds to it (bug 169). `.lcomm` and
                    // `.zerofill` stay a private LOCAL zero-init in __data.
                    if ([l hasPrefix:@".comm"]) {
                        _commonSymbols[nm] = @[@(sz), @(alg)];
                    } else {
                        uint64_t al=1ull<<alg; if(al>_dataAlignment) _dataAlignment=(NSUInteger)al; while(dataAddr%al){ uint8_t z=0;[_data appendBytes:&z length:1]; dataAddr++; }
                        _symbols[nm]=@(dataAddr); [_dataSymbolNames addObject:nm];
                        if(sz>0) [_data increaseLengthBy:(NSUInteger)sz]; dataAddr+=sz;
                    }
                }
                continue;
            }
            // -g: `.file <n> "<path>"` and `.loc <n> <line> [<col>]` are the
            // line table, recorded against the text offset they precede.
            // -g: `.xc_var "<name>" <reg> <offset> "<type>"` — a variable of the
            // function being assembled, for the debug information.
            // -g: `.xc_frame <n>` — the next frame setup leaves the call frame n
            // bytes above the frame pointer, with x29/x30 saved at its bottom.
            if([l hasPrefix:@".xc_frame"]) {
                NSScanner *sc = [NSScanner scannerWithString:[l substringFromIndex:9]];
                long long n = 16;
                if ([sc scanLongLong:&n]) pendingFrame = n;
                continue;
            }
            // `.xc_saves <dwarfreg>:<cfa-offset> ...` — the callee-saved
            // registers of the frame, for the unwind tables of C and C++
            // input. Accepted here and recorded by nothing yet.
            if([l hasPrefix:@".xc_saves"]) continue;
            if([l hasPrefix:@".xc_var"] || [l hasPrefix:@".xc_param"]) {
                NSArray<NSString *> *q = [l componentsSeparatedByString:@"\""];
                if (q.count >= 5) {
                    NSScanner *sc = [NSScanner scannerWithString:q[2]];
                    int reg = 0; long long off = 0;
                    if ([sc scanInt:&reg] && [sc scanLongLong:&off]) {
                        if (!dwarf) dwarf = [[XTDwarfWriter alloc] init];
                        [dwarf addVariable:q[1] atOffset:textAddr register:(uint8_t)reg offset:off type:q[3]
                                 parameter:[l hasPrefix:@".xc_param"]];
                    }
                }
                continue;
            }
            if([l hasPrefix:@".file"] || [l hasPrefix:@".loc"]) {
                BOOL isFile = [l hasPrefix:@".file"];
                NSScanner *sc = [NSScanner scannerWithString:[l substringFromIndex:isFile ? 5 : 4]];
                int fileNo = 0, lineNo = 0, colNo = 0;
                if (![sc scanInt:&fileNo]) continue;
                if (!dwarf) dwarf = [[XTDwarfWriter alloc] init];
                if (isFile) {
                    NSRange q1 = [l rangeOfString:@"\""], q2 = [l rangeOfString:@"\"" options:NSBackwardsSearch];
                    if (q1.location != NSNotFound && q2.location > q1.location)
                        [dwarf setFile:(uint32_t)fileNo
                                  path:[l substringWithRange:NSMakeRange(q1.location + 1, q2.location - q1.location - 1)]];
                } else if (section == 0 && [sc scanInt:&lineNo]) {
                    [sc scanInt:&colNo];
                    [dwarf addRowAtOffset:textAddr file:(uint32_t)fileNo line:(uint32_t)lineNo column:(uint32_t)colNo];
                }
                continue;
            }
            // A library's standard-library state another library may carry
            // too (#1696): the dylib writer binds its uses to the copy dyld
            // finds first. As the port.
            if([l hasPrefix:@".weak_definition"]) {
                NSString *wn=[[l substringFromIndex:16] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
                if(!_weakDefNames) _weakDefNames=[NSMutableSet set];
                if(wn.length) [_weakDefNames addObject:wn];
                continue;
            }
            if([l hasPrefix:@".globl"]) {
                // Visibility: the object writer exports exactly these; every
                // other defined symbol is a local, private to its object. (It
                // used to export everything, so two objects' `_str_N` literals
                // collided at link — bug 136.)
                NSString *nm=[[l substringFromIndex:6] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
                if(nm.length) [_globalNames addObject:nm];
                continue;
            }
            // a data directive (only meaningful in the data section)
            if(section==1){
                NSString *qsym = quadSymbolOperand(l);
                if (qsym) {   // .quad <symbol> -> 8-byte rebased pointer + fixup
                    // Bug 066: a constructor pointer goes to its own buffer, with
                    // its fixup offset relative to that buffer; the linker places
                    // both once it knows where the array lands.
                    NSMutableData *dst = inModInit ? _modInit : _data;
                    XAArm64Fixup *f=[XAArm64Fixup new];
                    f.offset = inModInit ? _modInit.length : dataAddr;
                    f.symbol=qsym; f.kind=XAArm64FixupPointer64;
                    [(inModInit ? _modInitFixups : _fixups) addObject:f];
                    for(int i=0;i<8;i++){ uint8_t z=0;[dst appendBytes:&z length:1]; }
                    if (!inModInit) dataAddr+=8;
                    continue;
                }
                NSError*e=nil; NSUInteger before=_data.length;
                if(emitDataDirective(l,_data,&e)){ dataAddr+=(_data.length-before); continue; }
                if(e){ if(error)*error=e; return nil; } }
            continue; // unknown/ignored directive (.subsections_via_symbols, etc.)
        }
        if([l hasSuffix:@":"]) { NSString*lbl=[l substringToIndex:l.length-1];
            // A label defined TWICE in one translation unit is an error, not a
            // last-one-wins. The symbol table is flat, so a second definition
            // silently retargets every branch to the first — and two
            // clang-generated files concatenated together both spell their
            // local labels `.LBB0_1`, which is how a NativeActivity library
            // ended up branching out of its own glue into the middle of the
            // runtime. Nothing about that failed to assemble or link.
            // `Lloh<N>` is exempt: Mach-O linker-optimization-hint markers,
            // which Darwin's clang numbers per FUNCTION and scopes with
            // .subsections_via_symbols, so rt-macos.s legitimately defines
            // Lloh5 twice. They are only ever operands of a `.loh` directive,
            // which this assembler ignores, so they are never branch targets
            // and a collision between them cannot mislead anything.
            if(_symbols[lbl] && ![lbl hasPrefix:@"Lloh"]) {
                if(error)*error=asmErr(@"duplicate label '%@' — two definitions in one "
                                        @"assembly unit; local labels from separately "
                                        @"generated files must be namespaced", lbl);
                return nil;
            }
            if(section==0) _symbols[lbl]=@(textAddr);
            else { _symbols[lbl]=@(dataAddr); [_dataSymbolNames addObject:lbl]; }
            continue; }
        if(section==0){
            [insns addObject:l]; textAddr+=4;
            // -g: the frame pointer now addresses the saved {x29, x30} pair, so
            // the call frame is x29 + 16 from here (the CFI's one rule change).
            if([l hasPrefix:@"add x29, sp"] || [l isEqualToString:@"mov x29, sp"]) {
                if (!dwarf) dwarf = [[XTDwarfWriter alloc] init];
                [dwarf addFrameSetupAtOffset:textAddr frameSize:pendingFrame];
                pendingFrame = 16;
            }
        }
        else { NSError*e=nil; NSUInteger before=_data.length;   // stray non-label data line
            if(emitDataDirective(l,_data,&e)){ dataAddr+=(_data.length-before); } else if(e){ if(error)*error=e; return nil; } }
    }
    // -g: hand the line table to whichever writer places this text.
    if (dwarf.hasRows) [XTDwarfWriter setPending:dwarf];
    // Pass 2: encode text. Only TEXT symbols resolve as local (relative
    // branches); data symbols reach code via adrp/add fixups, never branches.
    NSMutableData *out=[NSMutableData data]; uint64_t pc=0;
    NSDictionary *syms=_symbols; NSSet *dataSyms=_dataSymbolNames;
    uint32_t(^resolve)(NSString*,BOOL*)=^uint32_t(NSString*n,BOOL*local){
        NSNumber*a=syms[n]; if(a && ![dataSyms containsObject:n]){ *local=YES; return a.unsignedIntValue; }
        *local=NO; return 0; };
    for (NSString *insn in insns) {
        NSError *e=nil; uint32_t w=[self encodeLine:insn pc:pc resolve:resolve error:&e];
        if(e){ if(error)*error=asmErr(@"line '%@': %@",insn,e.localizedDescription); return nil; }
        uint8_t b[4]={(uint8_t)w,(uint8_t)(w>>8),(uint8_t)(w>>16),(uint8_t)(w>>24)};
        [out appendBytes:b length:4]; pc+=4;
    }
    return out;
}
@end
