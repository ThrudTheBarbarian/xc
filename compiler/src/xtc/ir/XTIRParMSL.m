#import "XTIRParMSL.h"
#import "XTIRPrinter.h"
#import "XTIRModule.h"
#import "XTIRFunction.h"
#import "XTIRBlock.h"
#import "XTIRInsn.h"
#import "XTIROperand.h"
#import "XTIROpcode.h"
#import "XTIRValue.h"
#import "XTIRType.h"
#import "XTIRLayout.h"
#import "XTIRSymbol.h"
#import "XTIRSupport.h"

#import "XTIRParMSL_Private.h"
#import "XTIRParCheck.h"


// Per-thread lane width while emitting a vectorised body (0/1 scalar, 2 uint2);
// widens the three type helpers so `uint` prints as `uint2`. The emission is
// serial, and laneEmit sets it only around the body statements, so other
// callers (buffer and reduction types) see 0.
static NSUInteger gLaneVecW = 0;

static NSString* scalarName(XTIRType* t)
    {
    NSString* b;
    switch (t.kind)
        {
        case XTIRTypeKindI8: b = @"char"; break;
        case XTIRTypeKindU8: b = @"uchar"; break;
        case XTIRTypeKindI16: b = @"short"; break;
        case XTIRTypeKindU16: b = @"ushort"; break;
        case XTIRTypeKindI32: b = @"int"; break;
        case XTIRTypeKindU32: b = @"uint"; break;
        case XTIRTypeKindI64: b = @"long"; break;
        case XTIRTypeKindU64: b = @"ulong"; break;
        case XTIRTypeKindF32: b = @"float"; break;
        case XTIRTypeKindBool: return @"bool";
        default: return nil; // f64 (refused on Metal, §7), aggregates, vectors
        }
    return gLaneVecW == 2 ? [b stringByAppendingString:@"2"] : b;
    }

// A float to an integer, saturating (LANGUAGE-SPEC 3.1): NaN 0 (tested by its
// bits, which fast math cannot fold away), the low end by max, and the high
// end by min where the type's maximum is a float (8 and 16 bits); wider, by
// min to the largest float below the end and a select of the maximum from the
// end up. No out-of-range value is ever converted. select() serves both
// scalars and the vectorised body's lanes. As the port.
static NSString* mslFpToInt(XTIRType* rt, NSString* a, BOOL sgn)
    {
    NSString* R = scalarName(rt);
    BOOL v2 = gLaneVecW == 2;
    NSString* F = v2 ? @"float2" : @"float";
    NSString* U = v2 ? @"uint2" : @"uint";
    NSUInteger w = rt.byteWidth;
    NSString* lo = sgn ? (w == 1 ? @"-128.0" : w == 2 ? @"-32768.0" : w == 4 ? @"-2147483648.0" : @"-9223372036854775808.0") : @"0.0";
    NSString* t = [NSString stringWithFormat:@"max(select(%@, %@(0.0), (as_type<%@>(%@) & 0x7fffffffu) > 0x7f800000u), %@(%@))",
                                             a, F, U, a, F, lo];
    if (w <= 2)
        {
        NSString* hi = sgn ? (w == 1 ? @"127.0" : @"32767.0") : (w == 1 ? @"255.0" : @"65535.0");
        return [NSString stringWithFormat:@"%@(min(%@, %@(%@)))", R, t, F, hi];
        }
    NSString* hm = sgn ? (w == 4 ? @"2147483520.0" : @"9223371487098961920.0") : (w == 4 ? @"4294967040.0" : @"18446742974197923840.0");
    NSString* he = sgn ? (w == 4 ? @"2147483648.0" : @"9223372036854775808.0") : (w == 4 ? @"4294967296.0" : @"18446744073709551616.0");
    NSString* mx = sgn ? (w == 4 ? @"0x7fffffff" : @"0x7fffffffffffffff") : (w == 4 ? @"0xffffffffu" : @"0xffffffffffffffffu");
    return [NSString stringWithFormat:@"select(%@(min(%@, %@(%@))), %@(%@), %@ >= %@(%@))", R, t, F, hm, R, mx, a, F, he];
    }

static NSString* signedName(XTIRType* t)
    {
    NSString* b;
    switch (t.kind)
        {
        case XTIRTypeKindI8: case XTIRTypeKindU8: b = @"char"; break;
        case XTIRTypeKindI16: case XTIRTypeKindU16: b = @"short"; break;
        case XTIRTypeKindI32: case XTIRTypeKindU32: b = @"int"; break;
        case XTIRTypeKindI64: case XTIRTypeKindU64: b = @"long"; break;
        default: return scalarName(t);
        }
    return gLaneVecW == 2 ? [b stringByAppendingString:@"2"] : b;
    }

static BOOL isSignedInt(XTIRType* t)
    {
    return t.kind == XTIRTypeKindI8 || t.kind == XTIRTypeKindI16 || t.kind == XTIRTypeKindI32 || t.kind == XTIRTypeKindI64;
    }

static NSString* unsignedName(XTIRType* t)
    {
    NSString* b;
    switch (t.kind)
        {
        case XTIRTypeKindI8: case XTIRTypeKindU8: b = @"uchar"; break;
        case XTIRTypeKindI16: case XTIRTypeKindU16: b = @"ushort"; break;
        case XTIRTypeKindI32: case XTIRTypeKindU32: b = @"uint"; break;
        case XTIRTypeKindI64: case XTIRTypeKindU64: b = @"ulong"; break;
        default: return scalarName(t);
        }
    return gLaneVecW == 2 ? [b stringByAppendingString:@"2"] : b;
    }

static NSString* gParExtraMeta = nil;
static BOOL gParKeepSubnormals = NO;
// The block's :constant captures, by field index (par-check reads them from
// the placeholder's `c<field>;` words): bound in Metal's constant address
// space, which is read-only and broadcast to every thread.
static NSIndexSet* gParConstFields = nil;
// The block's array reductions by field index, `<op>:<elements>` each
// (par-check reads them from the placeholder's `a<field>=` words).
static NSDictionary<NSNumber*, NSString*>* gParArrWords = nil;
// An array of at most this many bytes of 32-bit elements is updated in a
// threadgroup copy: half of what a Metal threadgroup has on Apple silicon.
static const int64_t kParArrTgBytes = 16384;
// How a pointer's address space is spelt.
static NSString* spaceName(XTParSpace s)
    {
    return s == XTParSpaceDevice ? @"device"
         : (s == XTParSpaceConstant || s == XTParSpaceTable) ? @"constant" : @"thread";
    }

// ── read-only tables ────────────────────────────────────────────────────────
// A helper may read a data global array of numeric scalars that no function
// in the module writes and whose address never escapes: the kernel's compiler
// then knows the values and embeds them as constant data, rather than the
// runtime binding a buffer (par-blocks.md, #2161). A table too large stays a
// buffer on the CPU-only path. Mirrored in the port (parTableOk).
static const uint64_t kParTableMaxBytes = 16384;
static const uint64_t kParTableMaxElems = 4096;

// Whether no function of the module writes through, or lets escape, the
// address of the global g: every AddrOf of it is only element-indexed,
// copied, or read as a scalar.
static BOOL parTableUntouched(XTIRModule* module, XTIRSymbol* g)
    {
    for (XTIRFunction* f in module.functions)
        {
        // The lowering's generated chunk accessor for the runtime's buffer
        // binding returns the address (it is not called when the table is
        // not bound, and never writes).
        if ([f.name hasSuffix:@"$gpuGlobal"])
            continue;
        NSMutableSet<NSNumber*>* taint = [NSMutableSet set];
        for (XTIRBlock* b in f.blocks)
            {
            for (XTIRInsn* i in b.instructions)
                {
                BOOL refs = NO;
                for (XTIROperand* o in i.operands)
                    if (o.kind == XTIROperandKindSym && [module symbolForId:o.symbolId] == g)
                        refs = YES;
                if (!refs)
                    continue;
                if (i.opcode != XTIROpAddrOf || !i.result || i.result.type.kind != XTIRTypeKindPtr ||
                    i.operands.count != 1)
                    return NO;
                [taint addObject:@(i.result.valueId)];
                }
            }
        if (!taint.count)
            continue;
        BOOL changed = YES;
        while (changed)
            {
            changed = NO;
            for (XTIRBlock* b in f.blocks)
                {
                for (XTIRInsn* i in b.phiNodes)
                    for (XTIROperand* o in i.operands)
                        if (o.kind == XTIROperandKindUse && [taint containsObject:@(o.valueId)])
                            return NO;
                for (XTIRInsn* i in b.instructions)
                    {
                    BOOL any = NO;
                    for (XTIROperand* o in i.operands)
                        if (o.kind == XTIROperandKindUse && [taint containsObject:@(o.valueId)])
                            any = YES;
                    if (!any)
                        continue;
                    if (i.opcode == XTIROpCopy && i.result && i.operands.count == 1)
                        {
                        if (i.result.type.kind != XTIRTypeKindPtr)
                            return NO;
                        if (![taint containsObject:@(i.result.valueId)])
                            {
                            [taint addObject:@(i.result.valueId)];
                            changed = YES;
                            }
                        continue;
                        }
                    if (i.opcode == XTIROpElementAddr && i.result && i.operands.count == 2 &&
                        i.operands[0].kind == XTIROperandKindUse &&
                        [taint containsObject:@(i.operands[0].valueId)] &&
                        !(i.operands[1].kind == XTIROperandKindUse &&
                          [taint containsObject:@(i.operands[1].valueId)]))
                        {
                        if (i.result.type.kind != XTIRTypeKindPtr)
                            return NO;
                        if (![taint containsObject:@(i.result.valueId)])
                            {
                            [taint addObject:@(i.result.valueId)];
                            changed = YES;
                            }
                        continue;
                        }
                    if (i.opcode == XTIROpLoad && i.result && i.operands.count >= 1 &&
                        i.operands[0].kind == XTIROperandKindUse &&
                        [taint containsObject:@(i.operands[0].valueId)])
                        {
                        if (i.result.type.kind == XTIRTypeKindPtr || i.result.type.kind == XTIRTypeKindMemory)
                            return NO;
                        BOOL other = NO;
                        for (NSUInteger k = 1; k < i.operands.count; k++)
                            if (i.operands[k].kind == XTIROperandKindUse &&
                                [taint containsObject:@(i.operands[k].valueId)])
                                other = YES;
                        if (!other)
                            continue;
                        }
                    return NO;
                    }
                }
            }
        }
    return YES;
    }

// Whether g is a read-only table, and its array layout.
static BOOL parTableInfo(XTIRModule* module, XTIRSymbol* g, XTIRLayout** _Nullable layoutOut)
    {
    if (!g || g.kind != XTIRSymbolKindDataGlobal || g.isExternalGlobal || g.volatileAccess || g.taskLocal)
        return NO;
    XTIRType* gt = g.globalType;
    if (!gt || gt.kind != XTIRTypeKindAgg)
        return NO;
    XTIRLayout* l = gt.layout;
    if (!l || !l.isArray || !parTableElem(l.elementType))
        return NO;
    uint64_t count = l.elementCount64;
    uint32_t ew = l.elementType.byteWidth;
    if (!count || !ew || count > kParTableMaxElems || count > kParTableMaxBytes / ew ||
        l.elementStride != ew || l.size64 != count * (uint64_t)ew)
        return NO;
    NSData* init = g.initialBytes;
    if (init && (uint64_t)init.length > l.size64)
        return NO;
    if (!parTableUntouched(module, g))
        return NO;
    if (layoutOut)
        *layoutOut = l;
    return YES;
    }

@implementation XTIRParMSL

+ (void)setExtraMeta:(nullable NSString*)words
    {
    gParExtraMeta = words;
    }
+ (void)setConstantFields:(nullable NSIndexSet*)fields
    {
    gParConstFields = fields;
    }
+ (void)setArrayReductions:(nullable NSDictionary<NSNumber*, NSString*>*)words
    {
    gParArrWords = words;
    }
+ (nullable NSString*)arrayReductionOf:(NSUInteger)field
    {
    return gParArrWords[@(field)];
    }
+ (NSString*)extraMeta
    {
    return gParExtraMeta ?: @"";
    }
+ (void)setKeepSubnormals:(BOOL)keep
    {
    gParKeepSubnormals = keep;
    }
+ (BOOL)keepSubnormals
    {
    return gParKeepSubnormals;
    }

+ (nullable NSString*)sourceForKernel:(XTIRFunction*)run module:(XTIRModule*)module fast:(BOOL)fast
                                   why:(NSString* _Nullable* _Nullable)why
    {
    return [self sourceForKernel:run module:module fast:fast redOps:nil why:why];
    }

+ (nullable NSString*)sourceForKernel:(XTIRFunction*)run module:(XTIRModule*)module fast:(BOOL)fast
                                redOps:(nullable NSDictionary<NSNumber*, NSString*>*)redOps
                                   why:(NSString* _Nullable* _Nullable)why
    {
    XTIRParMSL* p = [XTIRParMSL new];
    p.module = module;
    p.fn = run;
    p.fast = fast;
    p.redOps = redOps;
    NSString* out = [p print];
    if (!out && why)
        *why = p.why;
    return out;
    }

// `Stdio$printf` reads as `Stdio.printf`, and an overload's `__double` tail goes.
static NSString* shownName(NSString* irName)
    {
    // A capture renamed for the block's own names (`__par_lo`) is shown as
    // the source spells it.
    if ([irName hasPrefix:@"__par_"] && irName.length > 6)
        irName = [irName substringFromIndex:6];
    NSRange r = [irName rangeOfString:@"__"];
    NSString* s = (r.location != NSNotFound && r.location > 0) ? [irName substringToIndex:r.location] : irName;
    return [s stringByReplacingOccurrencesOfString:@"$" withString:@"."];
    }

// The maths a GPU has only approximately (NVIDIA), by its bare name.
static BOOL isTranscendental(NSString* callee)
    {
    if (!XTIRParIsMathCallee(callee))
        return NO;
    NSString* m = callee;
    if ([m hasPrefix:@"Math$"])
        m = [m substringFromIndex:5];
    NSRange r = [m rangeOfString:@"__"];
    if (r.location != NSNotFound)
        m = [m substringToIndex:r.location];
    if ([m hasPrefix:@"_xm_"])
        m = [m substringFromIndex:4];
    if ([m hasSuffix:@"f"] && m.length > 3)
        m = [m substringToIndex:m.length - 1];
    return [@[ @"sin", @"cos", @"exp", @"ln", @"log", @"pow" ] containsObject:m];
    }

- (void)because:(NSString*)why
    {
    if (!self.why)
        self.why = why;
    }

// The reason an instruction could not be printed.
- (NSString*)whyFor:(XTIRInsn*)i ptx:(BOOL)ptx
    {
    if (i.opcode == XTIROpCall && i.operands.count && i.operands[0].kind == XTIROperandKindSym)
        {
        NSString* callee = [self.module symbolForId:i.operands[0].symbolId].name;
        if (ptx && isTranscendental(callee))
            return self.fast
                ? [NSString stringWithFormat:@"it calls %@ on a double, which this GPU has in a fast form only for float",
                                             shownName(callee)]
                : [NSString stringWithFormat:@"it calls %@, which this GPU has only in an approximate form, and the "
                                             @"block's goal is accuracy",
                                             shownName(callee)];
        return [self callFailed:callee helper:nil];
        }
    if (!ptx && i.result.type.kind == XTIRTypeKindF64)
        return @"it uses double, which Apple GPUs do not have";
    // Named, so the warning says what to change (astronomancy, 2026-10-24).
    return [NSString stringWithFormat:@"it uses an operation its GPU version cannot express yet (IR op %@)",
                                      [XTIRPrinter mnemonicForOpcode:i.opcode]];
    }

// A call that could not be printed: the helper's own reason, when there is one.
- (NSString*)callFailed:(NSString*)callee helper:(nullable XTIRParMSL*)h
    {
    if (h.why)
        return [NSString stringWithFormat:@"it calls %@, which cannot run on the GPU (%@)", shownName(callee), h.why];
    return [NSString stringWithFormat:@"it calls %@, which cannot run on the GPU", shownName(callee)];
    }

@synthesize sinitOf = _sinitOf;
@synthesize dzSites = _dzSites;
@synthesize dzOrder = _dzOrder;

- (NSMutableDictionary<NSNumber*, NSString*>*)dzSites
    {
    if (!_dzSites)
        _dzSites = [NSMutableDictionary dictionary];
    return _dzSites;
    }

- (NSMutableArray<NSNumber*>*)dzOrder
    {
    if (!_dzOrder)
        _dzOrder = [NSMutableArray array];
    return _dzOrder;
    }

// A divide-by-zero call's site value: its k (its flag word), or -1 (#1926).
// As the port's mslDzIndex.
- (NSInteger)dzIndexOf:(XTIRValueId)v
    {
    NSUInteger k = [self.dzOrder indexOfObject:@(v)];
    return k == NSNotFound ? -1 : (NSInteger)k;
    }

// The header's ` dzc=<c0>.<c1>…`: each site's code in site order (#1926). As
// the port's mslDzList.
- (NSString*)dzList
    {
    NSMutableString* out = [NSMutableString stringWithString:@" dzc="];
    for (NSUInteger k = 0; k < self.dzOrder.count; k++)
        [out appendFormat:@"%@%@", k ? @"." : @"", self.dzSites[self.dzOrder[k]]];
    return out;
    }

// A site's flag value: (line << 12) | column, the column capped at 4095, which
// the host turns back into `file:line:col` with the file the header names
// (`dz=<file>`). The first site's file is the block's. As the port.
- (NSString*)dzCode:(NSData*)bytes
    {
    const uint8_t* b = bytes.bytes;
    NSUInteger n = bytes.length;
    if (n > 0 && b[n - 1] == 0)
        n--;
    NSUInteger c2 = n;
    while (c2 > 0 && b[c2 - 1] != ':')
        c2--;
    NSUInteger c1 = c2 > 0 ? c2 - 1 : 0;
    while (c1 > 0 && b[c1 - 1] != ':')
        c1--;
    uint32_t line = 0;
    for (NSUInteger i = c1; i + 1 < c2; i++)
        line = line * 10 + (uint32_t)(b[i] - '0');
    uint32_t col = 0;
    for (NSUInteger i = c2; i < n; i++)
        col = col * 10 + (uint32_t)(b[i] - '0');
    if (col > 4095)
        col = 4095;
    if (!self.dzFile && c1 > 0)
        self.dzFile = [[NSString alloc] initWithBytes:b length:c1 - 1 encoding:NSUTF8StringEncoding];
    return [NSString stringWithFormat:@"%u", (line << 12) | col];
    }

// Is value r used by nothing but `_xt_div_zero` calls (as their site)? Then it
// is a divide-by-zero site and the kernel raises its flag word instead.
- (BOOL)dzSiteOnly:(XTIRValueId)r
    {
    BOOL any = NO;
    for (XTIRBlock* b in self.fn.blocks)
        {
        NSMutableArray<XTIRInsn*>* all = [NSMutableArray arrayWithArray:b.instructions];
        if (b.terminator)
            [all addObject:b.terminator];
        for (XTIRInsn* i in all)
            {
            BOOL uses = NO;
            for (XTIROperand* o in i.operands)
                if (o.kind == XTIROperandKindUse && o.valueId == r)
                    uses = YES;
            if (!uses)
                continue;
            if (![self isDzCall:i])
                return NO;
            any = YES;
            }
        }
    return any;
    }

- (BOOL)isDzCall:(XTIRInsn*)i
    {
    return i.opcode == XTIROpCall && i.operands.count > 0 && i.operands[0].kind == XTIROperandKindSym
           && [[self.module symbolForId:i.operands[0].symbolId].name isEqualToString:@"_xt_div_zero"];
    }

- (NSMutableDictionary<NSNumber*, NSNumber*>*)sinitOf
    {
    if (!_sinitOf)
        _sinitOf = [NSMutableDictionary dictionary];
    return _sinitOf;
    }

@synthesize localOf = _localOf;
@synthesize localDecl = _localDecl;
@synthesize localIndex = _localIndex;
@synthesize localBytes = _localBytes;
@synthesize localElem = _localElem;

- (NSMutableDictionary<NSNumber*, NSNumber*>*)localBytes
    {
    if (!_localBytes)
        _localBytes = [NSMutableDictionary dictionary];
    return _localBytes;
    }

- (NSMutableDictionary<NSNumber*, XTIRType*>*)localElem
    {
    if (!_localElem)
        _localElem = [NSMutableDictionary dictionary];
    return _localElem;
    }

- (NSMutableDictionary<NSNumber*, NSNumber*>*)localIndex
    {
    if (!_localIndex)
        _localIndex = [NSMutableDictionary dictionary];
    return _localIndex;
    }

- (NSMutableDictionary<NSNumber*, NSNumber*>*)localOf
    {
    if (!_localOf)
        _localOf = [NSMutableDictionary dictionary];
    return _localOf;
    }

- (NSMutableDictionary<NSNumber*, NSString*>*)localDecl
    {
    if (!_localDecl)
        _localDecl = [NSMutableDictionary dictionary];
    return _localDecl;
    }

- (nullable XTIRType*)typeOf:(XTIRValueId)v
    {
    return [self.fn valueForId:v].type;
    }

// The symbol and array layout of a read-only table by name (nil if none).
- (nullable XTIRSymbol*)tableSymbolNamed:(NSString*)name layout:(XTIRLayout* _Nullable* _Nullable)layoutOut
    {
    XTIRSymbol* g = [self.module symbolForName:name];
    if (!g)
        return nil;
    XTIRType* gt = g.globalType;
    XTIRLayout* l = gt && gt.kind == XTIRTypeKindAgg ? gt.layout : nil;
    if (!l || !l.isArray)
        return nil;
    if (layoutOut)
        *layoutOut = l;
    return g;
    }

// Add to `globals` every read-only table of kParTableBufBytes or more a
// helper this kernel calls, transitively, reads (#2161). As the port.
- (void)addLargeHelperTables
    {
    if (!self.globals)
        self.globals = [NSMutableArray array];
    NSMutableOrderedSet<NSString*>* seen = [NSMutableOrderedSet orderedSet];
    NSMutableArray<NSString*>* queue = [NSMutableArray array];
    for (XTIRBlock* b in self.fn.blocks)
        for (XTIRInsn* i in b.instructions)
            if (i.opcode == XTIROpCall && i.operands.count && i.operands[0].kind == XTIROperandKindSym)
                {
                XTIRSymbol* s = [self.module symbolForId:i.operands[0].symbolId];
                if (s && s.name.length)
                    [queue addObject:s.name];
                }
    while (queue.count)
        {
        NSString* name = queue.firstObject;
        [queue removeObjectAtIndex:0];
        if ([seen containsObject:name])
            continue;
        [seen addObject:name];
        XTIRFunction* f = nil;
        for (XTIRFunction* g in self.module.functions)
            if ([g.name isEqualToString:name])
                {
                f = g;
                break;
                }
        if (!f)
            continue;
        for (XTIRBlock* b in f.blocks)
            for (XTIRInsn* i in b.instructions)
                {
                if (i.opcode == XTIROpAddrOf && i.result && i.result.type.kind == XTIRTypeKindPtr &&
                    i.operands.count && i.operands[0].kind == XTIROperandKindSym)
                    {
                    XTIRSymbol* g = [self.module symbolForId:i.operands[0].symbolId];
                    XTIRLayout* tl = nil;
                    if (g && parTableInfo(self.module, g, &tl) && parTableElem(i.result.type.pointeeType) &&
                        i.result.type.pointeeType.kind == tl.elementType.kind &&
                        i.result.type.pointeeType.byteWidth == tl.elementType.byteWidth &&
                        tl.elementCount64 * (uint64_t)tl.elementType.byteWidth >= kParTableBufBytes &&
                        ![self.globals containsObject:g.name])
                        [self.globals addObject:g.name];
                    }
                else if (i.opcode == XTIROpCall && i.operands.count && i.operands[0].kind == XTIROperandKindSym)
                    {
                    XTIRSymbol* s = [self.module symbolForId:i.operands[0].symbolId];
                    if (s && ![seen containsObject:s.name])
                        [queue addObject:s.name];
                    }
                }
        }
    }

// Values are named by their order in the walk (each block's phis, then its
// instructions), not by id: the port numbers its values differently, and both
// compilers must print the same kernel.
- (NSString*)name:(XTIRValueId)v
    {
    // A helper's parameters: parameter n is value n (the memory token last).
    if (self.helperMode && v + 1 < self.fn.paramTypes.count)
        return [NSString stringWithFormat:@"p%llu", (unsigned long long)v];
    return [NSString stringWithFormat:@"v%lu", (unsigned long)[self.ordinal[@(v)] unsignedIntegerValue]];
    }

// An operand as an MSL expression.
- (nullable NSString*)expr:(XTIROperand*)op type:(nullable XTIRType*)want
    {
    switch (op.kind)
        {
        case XTIROperandKindUse:
            return [self name:op.valueId];
        case XTIROperandKindImmI:
            {
            NSString* t = want ? scalarName(want) : @"long";
            if (!t)
                return nil;
            if (want.kind == XTIRTypeKindBool)
                return op.intValue ? @"true" : @"false";
            return [NSString stringWithFormat:@"%@(%lldL)", t, (long long)op.intValue];
            }
        case XTIROperandKindImmF:
            {
            if (want.kind != XTIRTypeKindF32)
                return nil;
            uint64_t raw = op.floatRawBytes;
            double d;
            memcpy(&d, &raw, sizeof d);
            float f = (float)d;
            uint32_t bits;
            memcpy(&bits, &f, sizeof bits);
            return [NSString stringWithFormat:@"as_type<float>(0x%08xu)", bits];
            }
        default:
            return nil;
        }
    }

- (nullable NSString*)pointerType:(XTIRType*)t space:(XTParSpace)s
    {
    if (t.kind != XTIRTypeKindPtr)
        return nil;
    NSString* inner = scalarName(t.pointeeType);
    if (!inner)
        return nil;
    return [NSString stringWithFormat:@"%@ %@*", spaceName(s), inner];
    }

// The field of the block object an address names, when it is `FieldAddr self, #k`.
- (NSInteger)selfFieldOf:(XTIROperand*)op
    {
    if (self.helperMode || op.kind != XTIROperandKindUse)
        return -1;
    XTIRInsn* d = self.def[@(op.valueId)];
    if (d.opcode != XTIROpFieldAddr || d.operands.count < 2 || d.operands[0].kind != XTIROperandKindUse ||
        d.operands[0].valueId != 0 || d.operands[1].kind != XTIROperandKindImmI)
        return -1;
    return (NSInteger)d.operands[1].intValue;
    }

// Classify every pointer value, and find the buffers and the reductions.
- (BOOL)analyse
    {
    self.arrOf = [NSMutableDictionary dictionary];
    self.arrEl = [NSMutableDictionary dictionary];
    self.arrSkip = [NSMutableSet set];
    self.arrUses = [NSMutableDictionary dictionary];
    self.arrUsed = [NSMutableIndexSet indexSet];
    self.tableOf = [NSMutableDictionary dictionary];
    if (!self.tables)
        self.tables = [NSMutableArray array];
    for (XTIRBlock* b in self.fn.blocks)
        {
        for (XTIRInsn* i in b.phiNodes)
            if (i.result)
                self.def[@(i.result.valueId)] = i;
        for (XTIRInsn* i in b.instructions)
            if (i.result)
                self.def[@(i.result.valueId)] = i;
        }
    NSArray<XTIRLayoutField*>* fields = self.objLayout.fields;
    for (XTIRBlock* b in self.fn.blocks)
        {
        for (XTIRInsn* i in b.instructions)
            {
            XTIRValueId r = i.result ? i.result.valueId : 0;
            switch (i.opcode)
                {
                case XTIROpFieldAddr:
                    {
                    NSInteger k = [self selfFieldOf:[XTIROperand useWithValueId:r]];
                    if (k >= 0)
                        {
                        if ((NSUInteger)k >= fields.count)
                            {
                            [self because:@"it uses an operation its GPU version cannot express yet (IR op FieldAddr)"];
                            return NO;
                            }
                        self.space[@(r)] = @(XTParSpaceThread);
                        }
                    else if (i.operands.count && i.operands[0].kind == XTIROperandKindUse)
                        self.space[@(r)] = self.space[@(i.operands[0].valueId)] ?: @(XTParSpaceNone);
                    break;
                    }
                case XTIROpLoad:
                    {
                    if (i.result.type.kind != XTIRTypeKindPtr)
                        break;
                    // A pointer ivar of the block object: a captured array.
                    NSInteger k = [self selfFieldOf:i.operands[0]];
                    if (k <= 0)
                        {
                        // a pointer read from anywhere else
                        [self because:@"it reads a pointer from memory, which its GPU version cannot follow"];
                        return NO;
                        }
                    // An array reduction's array (:reduce(op a[])): updated
                    // with 32-bit atomics (arrayCheck), not a captured array.
                    // An 8- or 16-bit one is 32-bit here already
                    // (narrowArrays:); a 64-bit one stays on the CPU.
                    if (gParArrWords[@(k)])
                        {
                        XTIRType* pe = i.result.type.pointeeType;
                        if (pe.kind != XTIRTypeKindU32 && pe.kind != XTIRTypeKindI32)
                            {
                            [self because:[NSString stringWithFormat:@"its array reduction (:reduce(op a[])) is over "
                                                                      @"%u-bit integers, and its GPU version takes 8-, 16- and 32-bit ones",
                                                                      (unsigned)(pe.byteWidth * 8)]];
                            return NO;
                            }
                        self.arrOf[@(r)] = @(k);
                        [self.arrUsed addIndex:(NSUInteger)k];
                        self.space[@(r)] = @(XTParSpaceDevice);
                        break;
                        }
                    [self.bufferFields addIndex:(NSUInteger)k];
                    self.space[@(r)] = @([gParConstFields containsIndex:(NSUInteger)k] ? XTParSpaceConstant : XTParSpaceDevice);
                    self.bufferOf[@(r)] = @(k);
                    break;
                    }
                case XTIROpElementAddr:
                case XTIROpBitcast:
                    if (i.result.type.kind == XTIRTypeKindPtr && i.operands.count &&
                        i.operands[0].kind == XTIROperandKindUse)
                        self.space[@(r)] = self.space[@(i.operands[0].valueId)] ?: @(XTParSpaceNone);
                    break;
                case XTIROpStore:
                    {
                    NSInteger k = [self selfFieldOf:i.operands[0]];
                    if (k > 2) // a write to the block object past lo/hi: a reduction
                        [self.reductionFields addIndex:(NSUInteger)k];
                    break;
                    }
                case XTIROpAddrOf:
                    {
                    // A work item's own array: a pinned frame value of
                    // scalars, a `thread` array in the kernel. Anything else
                    // in the frame stays on the CPU.
                    if (i.operands.count && i.operands[0].kind == XTIROperandKindUse)
                        {
                        XTIRPinnedLocal* pl = nil;
                        for (XTIRPinnedLocal* p in self.fn.frameInfo.pinnedLocals)
                            if (p.valueId == i.operands[0].valueId)
                                pl = p;
                        XTIRType* et = i.result.type.kind == XTIRTypeKindPtr ? i.result.type.pointeeType : nil;
                        NSString* en = et ? scalarName(et) : nil;
                        NSUInteger ew = et ? et.byteWidth : 0;
                        NSUInteger total = pl.type.kind == XTIRTypeKindAgg ? pl.type.layout.size : 0;
                        if (!pl || !en || !ew || !total || total % ew)
                            {
                            [self because:@"it uses a local value its GPU version cannot place"];
                            return NO;
                            }
                        // Numbered in the order first met, as the port numbers them.
                        NSNumber* k = self.localIndex[@(pl.valueId)];
                        if (!k)
                            {
                            k = @(self.localIndex.count);
                            self.localIndex[@(pl.valueId)] = k;
                            self.localDecl[k] = [NSString stringWithFormat:@"    thread %@ loc_%@[%lu];\n", en, k,
                                                                          (unsigned long)(total / ew)];
                            // The PTX, WGSL and SPIR-V printers declare it from these.
                            self.localBytes[k] = @(total);
                            self.localElem[k] = et;
                            }
                        self.localOf[@(r)] = k;
                        self.space[@(r)] = @(XTParSpaceThread);
                        break;
                        }
                    // A static-init guard's parts (see sinitOf).
                    XTIRSymbol* g = (i.operands.count && i.operands[0].kind == XTIROperandKindSym)
                                        ? [self.module symbolForId:i.operands[0].symbolId]
                                        : nil;
                    if ([g.name hasPrefix:@"__sinit_"] || [g.name hasPrefix:@"__sdata_"] || [g.name hasSuffix:@"$init"])
                        {
                        self.sinitOf[@(r)] = @([g.name hasPrefix:@"__sinit_"]);
                        self.space[@(r)] = @(XTParSpaceThread);
                        break;
                        }
                    // A data global of scalars (an array, or one value): a
                    // device buffer. Anything else stays on the CPU.
                    if (!g)
                        {
                        [self because:@"it uses an operation its GPU version cannot express yet (IR op AddrOf)"];
                        return NO;
                        }
                    if (self.helperMode)
                        {
                        // A read-only table: constant data in the kernel,
                        // no buffer from the host (#2161).
                        XTIRLayout* tl = nil;
                        if (i.result.type.kind == XTIRTypeKindPtr && parTableInfo(self.module, g, &tl) &&
                            parTableElem(i.result.type.pointeeType) &&
                            i.result.type.pointeeType.kind == tl.elementType.kind &&
                            i.result.type.pointeeType.byteWidth == tl.elementType.byteWidth)
                            {
                            // A large table the kernel chose to bind as a
                            // storage buffer (addLargeHelperTables): the
                            // kernel-mode global path below (#2161).
                            if ([self.globals containsObject:g.name])
                                {
                                self.space[@(r)] = @(XTParSpaceDevice);
                                self.globalOf[@(r)] = g.name;
                                break;
                                }
                            if (![self.tables containsObject:g.name])
                                [self.tables addObject:g.name];
                            self.space[@(r)] = @(XTParSpaceTable);
                            self.tableOf[@(r)] = g.name;
                            break;
                            }
                        [self because:[NSString stringWithFormat:@"it uses the global %@", shownName(g.name)]];
                        return NO;
                        }
                    // A string: the site a checked build's subscript check
                    // reports (`file:line:col`), or one the body names. Said
                    // as that, not as the literal's internal name (str_2060).
                    if (g.kind == XTIRSymbolKindStringLit && [self dzSiteOnly:r])
                        {
                        self.dzSites[@(r)] = [self dzCode:g.stringBytes ?: [NSData data]];
                        // Site k, in the order the sites are met (#1926).
                        if (![self.dzOrder containsObject:@(r)])
                            [self.dzOrder addObject:@(r)];
                        self.space[@(r)] = @(XTParSpaceThread);
                        self.usesDz = YES;
                        break;
                        }
                    if (g.kind == XTIRSymbolKindStringLit)
                        {
                        NSString* t = [[NSString alloc] initWithData:g.stringBytes ?: [NSData data] encoding:NSUTF8StringEncoding];
                        // The literal keeps its C string's NUL.
                        while ([t hasSuffix:@"\0"])
                            t = [t substringToIndex:t.length - 1];
                        BOOL site = t && [t rangeOfString:@"^.+:[0-9]+:[0-9]+$" options:NSRegularExpressionSearch].location != NSNotFound;
                        [self because:site ? @"it checks its subscripts (a -fbounds-check build), and its GPU version has no checks"
                                           : @"it uses a string literal"];
                        return NO;
                        }
                    if (g.kind != XTIRSymbolKindDataGlobal || i.result.type.kind != XTIRTypeKindPtr ||
                        !scalarName(i.result.type.pointeeType))
                        {
                        XTIRType* pt = i.result.type.kind == XTIRTypeKindPtr ? i.result.type.pointeeType : nil;
                        [self because:[NSString stringWithFormat:pt.kind == XTIRTypeKindF64
                                           ? @"it uses %@, an array of double; the GPU holds arrays of float and integers"
                                           : @"it uses %@, which is not a global array of numbers",
                                           shownName(g.name)]];
                        return NO;
                        }
                    if (![self.globals containsObject:g.name])
                        [self.globals addObject:g.name];
                    self.space[@(r)] = @(XTParSpaceDevice);
                    self.globalOf[@(r)] = g.name;
                    break;
                    }
                default:
                    break;
                }
            }
        }
    // Every pointer value needs a known space.
    for (NSNumber* v in self.def)
        {
        XTIRInsn* d = self.def[v];
        if (d.result.type.kind == XTIRTypeKindPtr && d.opcode != XTIROpPhi &&
            [self.space[v] unsignedIntegerValue] == XTParSpaceNone)
            {
            [self because:@"it uses a pointer its GPU version cannot place"];
            return NO;
            }
        }
    if (!self.helperMode && self.arrOf.count && ![self arrayCheck])
        {
        [self because:@"its GPU version cannot express its array reduction's updates (a[k] op= x)"];
        return NO;
        }
    return YES;
    }

// ── an array reduction in the Metal kernel (:reduce(op a[])) ──────────────
// The body may use the array only as a[k] = a[k] op x: an element address
// taken from the loaded pointer, a load from it whose one use is op, and a
// store of op's result (its one use) to the same element. The store prints
// as one atomic (arrayStore:); the load and op print as nothing. Anything
// else keeps the block on the CPU. Mirrored in the port.
static XTIROpcode arrOpcode(unichar c)
    {
    return c == '+' ? XTIROpAdd : c == '|' ? XTIROpOr : c == '&' ? XTIROpAnd : XTIROpXor;
    }

- (NSUInteger)arrUseCount:(XTIRValueId)v
    {
    return [self.arrUses[@(v)] unsignedIntegerValue];
    }

- (void)arrCount:(XTIROperand*)o
    {
    if (o.kind == XTIROperandKindUse)
        self.arrUses[@(o.valueId)] = @([self arrUseCount:o.valueId] + 1);
    }

// Two element addresses alike: one value, or the same index from the same
// loaded pointer.
- (BOOL)arrSame:(XTIROperand*)p as:(XTIROperand*)q
    {
    if (p.kind != XTIROperandKindUse || q.kind != XTIROperandKindUse)
        return NO;
    if (p.valueId == q.valueId)
        return YES;
    XTIRInsn* a = self.def[@(p.valueId)];
    XTIRInsn* b = self.def[@(q.valueId)];
    if (a.opcode != XTIROpElementAddr || b.opcode != XTIROpElementAddr || a.operands.count < 2 || b.operands.count < 2)
        return NO;
    XTIROperand *a0 = a.operands[0], *b0 = b.operands[0], *a1 = a.operands[1], *b1 = b.operands[1];
    if (a0.kind != XTIROperandKindUse || b0.kind != XTIROperandKindUse || a0.valueId != b0.valueId || a1.kind != b1.kind)
        return NO;
    if (a1.kind == XTIROperandKindUse)
        return a1.valueId == b1.valueId;
    return a1.kind == XTIROperandKindImmI && a1.intValue == b1.intValue;
    }

// A store that is an update a[k] = a[k] op x: its field, load, op and x.
- (BOOL)arrMatch:(XTIRInsn*)st field:(NSInteger*)fk load:(XTIRValueId*)ldv op:(XTIRValueId*)binv
               x:(XTIROperand* _Nullable* _Nullable)x
    {
    if (st.operands.count < 2 || st.operands[0].kind != XTIROperandKindUse)
        return NO;
    XTIROperand* a = st.operands[0];
    NSNumber* k = self.arrEl[@(a.valueId)];
    NSString* w = k ? gParArrWords[k] : nil;
    if (!w.length || st.operands[1].kind != XTIROperandKindUse)
        return NO;
    XTIRInsn* b = self.def[@(st.operands[1].valueId)];
    if (!b || b.opcode != arrOpcode([w characterAtIndex:0]) || b.operands.count < 2 || !b.result)
        return NO;
    for (NSUInteger side = 0; side < 2; side++)
        {
        XTIROperand* lo = b.operands[side];
        XTIRInsn* ld = lo.kind == XTIROperandKindUse ? self.def[@(lo.valueId)] : nil;
        if (!ld || ld.opcode != XTIROpLoad || ld.operands.count < 1 || !ld.result)
            continue;
        if (![self arrSame:ld.operands[0] as:a])
            continue;
        if ([self arrUseCount:ld.result.valueId] != 1 || [self arrUseCount:b.result.valueId] != 1)
            return NO;
        *fk = k.integerValue;
        *ldv = ld.result.valueId;
        *binv = b.result.valueId;
        *x = b.operands[1 - side];
        return YES;
        }
    return NO;
    }

- (BOOL)arrayCheck
    {
    // The element addresses, and every value's uses.
    for (XTIRBlock* b in self.fn.blocks)
        {
        for (XTIRInsn* i in b.phiNodes)
            for (XTIROperand* o in i.operands)
                [self arrCount:o];
        for (XTIRInsn* i in b.instructions)
            {
            if (i.opcode == XTIROpDbgValue)
                continue;
            for (XTIROperand* o in i.operands)
                [self arrCount:o];
            if (i.opcode == XTIROpElementAddr && i.result && i.operands.count && i.operands[0].kind == XTIROperandKindUse
                && self.arrOf[@(i.operands[0].valueId)])
                self.arrEl[@(i.result.valueId)] = self.arrOf[@(i.operands[0].valueId)];
            }
        for (XTIROperand* o in b.terminator.operands)
            [self arrCount:o];
        }
    // Each use of the array's pointer or of an element address is one the
    // kernel prints: the pointer indexed, an element loaded by an update, an
    // update's store.
    BOOL (^isArr)(XTIROperand*) = ^BOOL(XTIROperand* o) {
        return o.kind == XTIROperandKindUse && (self.arrOf[@(o.valueId)] || self.arrEl[@(o.valueId)]);
    };
    for (XTIRBlock* b in self.fn.blocks)
        {
        for (XTIRInsn* i in b.phiNodes)
            for (XTIROperand* o in i.operands)
                if (isArr(o))
                    return NO;
        for (XTIROperand* o in b.terminator.operands)
            if (isArr(o))
                return NO;
        for (XTIRInsn* i in b.instructions)
            {
            if (i.opcode == XTIROpDbgValue)
                continue;
            NSInteger fk = 0;
            XTIRValueId ldv = 0, binv = 0;
            XTIROperand* x = nil;
            if (i.opcode == XTIROpStore && [self arrMatch:i field:&fk load:&ldv op:&binv x:&x])
                {
                [self.arrSkip addObject:@(ldv)];
                [self.arrSkip addObject:@(binv)];
                continue;
                }
            // A min or max update: the store, its value no element of the
            // array (#143).
            if (i.opcode == XTIROpStore && [self arrMinMaxStore:i field:&fk x:&x])
                {
                if (isArr(x))
                    return NO;
                continue;
                }
            for (NSUInteger q = 0; q < i.operands.count; q++)
                {
                XTIROperand* o = i.operands[q];
                if (!isArr(o))
                    continue;
                if (q == 0 && self.arrOf[@(o.valueId)] && i.opcode == XTIROpElementAddr)
                    continue;
                if (q == 0 && self.arrEl[@(o.valueId)] && i.opcode == XTIROpLoad)
                    continue;
                return NO;
                }
            }
        }
    // And every element load is one an update replaces.
    for (XTIRBlock* b in self.fn.blocks)
        for (XTIRInsn* i in b.instructions)
            if (i.opcode == XTIROpLoad && i.result && i.operands.count && i.operands[0].kind == XTIROperandKindUse
                && self.arrEl[@(i.operands[0].valueId)] && ![self.arrSkip containsObject:@(i.result.valueId)]
                && !arrIsMinMax(gParArrWords[self.arrEl[@(i.operands[0].valueId)]]))
                return NO;
    return YES;
    }

// An array reduction's array fits the kernel's threadgroup copy.
static BOOL arrTg(NSString* w)
    {
    return w && XTParArrElems(w) * 4 <= kParArrTgBytes;
    }

// The atomic that folds x into an element for an operator.
static NSString* arrFn(unichar c)
    {
    return c == '+' ? @"atomic_fetch_add_explicit(" : c == '|' ? @"atomic_fetch_or_explicit("
           : c == '&' ? @"atomic_fetch_and_explicit(" : @"atomic_fetch_xor_explicit(";
    }

// An update a[k] = a[k] op x (arrMatch: has matched it): one atomic on the
// threadgroup's copy of the array, or on the array itself.
// Whether an array reduction's word keeps a min or a max (#143).
static BOOL arrIsMinMax(NSString* _Nullable w)
    {
    return w.length > 2 && [w characterAtIndex:0] == 'm';
    }

// The atomic that folds a value into an element, by the reduction's word.
static NSString* arrFnW(NSString* w)
    {
    if (arrIsMinMax(w))
        return [w characterAtIndex:1] == 'i' ? @"atomic_fetch_min_explicit(" : @"atomic_fetch_max_explicit(";
    return arrFn([w characterAtIndex:0]);
    }

// Whether field k's array reduction compares its elements as signed: a min
// or max over i32 (#143). As the port's mslArrSigned.
- (BOOL)arrSigned:(NSInteger)k
    {
    return arrIsMinMax(gParArrWords[@(k)]) && self.objLayout.fields[(NSUInteger)k].type.pointeeType.kind == XTIRTypeKindI32;
    }

// The identity an array reduction's threadgroup copy starts from.
- (NSString*)arrIdentity:(NSInteger)k
    {
    NSString* w = gParArrWords[@(k)];
    BOOL sgn = [self arrSigned:k];
    if (arrIsMinMax(w))
        return [w characterAtIndex:1] == 'i' ? (sgn ? @"2147483647" : @"0xffffffffu") : (sgn ? @"(-2147483647 - 1)" : @"0u");
    return [w characterAtIndex:0] == '&' ? @"0xffffffffu" : @"0u";
    }

// A min or max array reduction's update (#143): a store of x to one of its
// elements, every such store being the body of `if (x cmp h[k]) h[k] = x` (the
// parser saw to that). As the port's mslArrMinMaxStore.
- (BOOL)arrMinMaxStore:(XTIRInsn*)st field:(NSInteger*)fk x:(XTIROperand* _Nullable* _Nullable)x
    {
    if (st.operands.count < 2 || st.operands[0].kind != XTIROperandKindUse)
        return NO;
    NSNumber* k = self.arrEl[@(st.operands[0].valueId)];
    if (!k || !arrIsMinMax(gParArrWords[k]))
        return NO;
    *fk = k.integerValue;
    if (x)
        *x = st.operands[1];
    return YES;
    }

- (nullable NSString*)arrayStore:(XTIRInsn*)st field:(NSInteger)k x:(XTIROperand*)xo
    {
    NSString* w = gParArrWords[@(k)];
    XTIROperand* a = st.operands[0];
    NSString* x = [self expr:xo type:[self typeOf:a.valueId].pointeeType];
    if (!x)
        return nil;
    BOOL sgn = [self arrSigned:k];
    NSString* at;
    if (arrTg(w))
        {
        XTIRInsn* ea = self.def[@(a.valueId)];
        NSString* idx = [self expr:ea.operands[1] type:nil];
        if (!idx)
            return nil;
        at = [NSString stringWithFormat:@"&ta_%ld[%@]", (long)k, idx];
        }
    else
        at = [NSString stringWithFormat:@"%@%@", sgn ? @"(device atomic_int*)" : @"(device atomic_uint*)", [self name:a.valueId]];
    return [NSString stringWithFormat:@"%@%@, %@(%@), memory_order_relaxed);", arrFnW(w), at, sgn ? @"int" : @"uint", x];
    }

- (nullable NSString*)declOf:(XTIRValue*)v
    {
    XTIRType* t = v.type;
    if (t.kind == XTIRTypeKindMemory)
        return nil;
    if (t.kind == XTIRTypeKindPtr)
        {
        XTParSpace s = (XTParSpace)[self.space[@(v.valueId)] unsignedIntegerValue];
        NSString* pt = [self pointerType:t space:s == XTParSpaceNone ? XTParSpaceThread : s];
        return pt ? [NSString stringWithFormat:@"    %@ %@ = 0;\n", pt, [self name:v.valueId]] : @"";
        }
    NSString* n = scalarName(t);
    if (!n)
        {
        [self because:t.kind == XTIRTypeKindF64 ? @"it uses double, which Apple GPUs do not have"
                                                : @"it uses a value its GPU version cannot hold yet"];
        self.failed = YES;
        return @"";
        }
    return [NSString stringWithFormat:@"    %@ %@ = %@(0);\n", n, [self name:v.valueId], n];
    }

// Assign the phis of `target` for the edge from `from`, as a parallel copy.
- (NSString*)edgeFrom:(XTIRBlock*)from to:(XTIRBlock*)target indent:(NSString*)ind
    {
    NSMutableString* s = [NSMutableString stringWithString:[self copiesFrom:from to:target indent:ind]];
    [s appendFormat:@"%@pc = %lu; continue;\n", ind,
                    (unsigned long)[self.blockIndex[target.name] unsignedIntegerValue]];
    return s;
    }

// The phi copies for the edge from -> target, as a parallel copy in its own
// braces (so two edges' temporaries never share a scope); "" when target has
// no phis.
- (NSString*)copiesFrom:(XTIRBlock*)from to:(XTIRBlock*)target indent:(NSString*)ind
    {
    NSMutableString* s = [NSMutableString string];
    NSMutableArray<NSString*>* tmps = [NSMutableArray array];
    NSUInteger n = 0;
    for (XTIRInsn* phi in target.phiNodes)
        {
        if (!phi.result || phi.result.type.kind == XTIRTypeKindMemory)
            continue;
        XTIROperand* in = nil;
        for (NSUInteger k = 0; k + 1 < phi.operands.count; k += 2)
            if (phi.operands[k].blockRef == from)
                in = phi.operands[k + 1];
        if (!in)
            {
            self.failed = YES;
            return @"";
            }
        NSString* e = [self expr:in type:phi.result.type];
        NSString* d = [self declOf:phi.result];
        if (!e || !d.length)
            {
            self.failed = YES;
            return @"";
            }
        // `    T vN = T(0);` -> `T t<n> = <e>;`
        NSString* ty = [[d stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet]
            componentsSeparatedByString:@" v"][0];
        [s appendFormat:@"%@%@ t%lu = %@;\n", ind, ty, (unsigned long)n, e];
        [tmps addObject:[NSString stringWithFormat:@"%@%@ = t%lu;\n", ind, [self name:phi.result.valueId],
                                                   (unsigned long)n]];
        n++;
        }
    for (NSString* t in tmps)
        [s appendString:t];
    if (n == 0)
        return @"";
    return [NSString stringWithFormat:@"%@{\n%@%@}\n", ind, s, ind];
    }


// ── structured control flow ─────────────────────────────────────────────────
// The dispatch loop is correct for any CFG, but on a GPU the threads of a
// SIMD group that take different arms never reconverge inside it, and the
// cases run one after another. So a kernel whose CFG is structured — loops
// with one exit, ifs that rejoin — is printed as while/if/else instead:
// a back edge is `continue`, the loop's exit `break`, the join of an if the
// fall-through after it, and any other target is printed in place when this
// edge is its only way in. A CFG that does not fit returns nil and keeps the
// dispatch loop. Every walk here is over arrays in block order, so the port
// reproduces it.

- (NSUInteger)indexOf:(XTIRBlock*)b
    {
    return [self.blockIndex[b.name] unsignedIntegerValue];
    }

- (NSArray<NSNumber*>*)succsOf:(NSUInteger)u
    {
    XTIRInsn* t = self.fn.blocks[u].terminator;
    NSMutableArray<NSNumber*>* out = [NSMutableArray array];
    if (t.opcode == XTIROpBranch)
        [out addObject:@([self indexOf:t.operands[0].blockRef])];
    else if (t.opcode == XTIROpCondBranch)
        {
        [out addObject:@([self indexOf:t.operands[1].blockRef])];
        [out addObject:@([self indexOf:t.operands[2].blockRef])];
        }
    return out;
    }

// Reverse postorder, loops (header -> its blocks, and its single exit),
// forward-predecessor counts and immediate post-dominators. NO when the CFG
// is not one this printer structures.
- (BOOL)planStructure
    {
    NSUInteger n = self.fn.blocks.count;
    NSMutableArray<NSArray<NSNumber*>*>* succ = [NSMutableArray array];
    for (NSUInteger u = 0; u < n; u++)
        {
        XTIRInsn* t = self.fn.blocks[u].terminator;
        if (t.opcode != XTIROpBranch && t.opcode != XTIROpCondBranch && t.opcode != XTIROpReturn)
            return NO;
        [succ addObject:[self succsOf:u]];
        }
    self.succ = succ;
    // RPO by an explicit DFS in successor order.
    NSMutableArray<NSNumber*>* rpo = [NSMutableArray array];
    NSMutableArray<NSNumber*>* state = [NSMutableArray array]; // 0 new, 1 on stack, 2 done
    for (NSUInteger u = 0; u < n; u++)
        [state addObject:@0];
    NSMutableArray<NSArray<NSNumber*>*>* stack = [NSMutableArray arrayWithObject:@[ @0, @0 ]];
    state[0] = @1;
    while (stack.count)
        {
        NSUInteger u = [stack.lastObject[0] unsignedIntegerValue];
        NSUInteger k = [stack.lastObject[1] unsignedIntegerValue];
        if (k < succ[u].count)
            {
            stack[stack.count - 1] = @[ @(u), @(k + 1) ];
            NSUInteger v = [succ[u][k] unsignedIntegerValue];
            if ([state[v] integerValue] == 0)
                {
                state[v] = @1;
                [stack addObject:@[ @(v), @0 ]];
                }
            continue;
            }
        state[u] = @2;
        [rpo insertObject:@(u) atIndex:0];
        [stack removeLastObject];
        }
    NSMutableArray<NSNumber*>* rpoIndex = [NSMutableArray array];
    for (NSUInteger u = 0; u < n; u++)
        [rpoIndex addObject:@(-1)];
    for (NSUInteger i = 0; i < rpo.count; i++)
        rpoIndex[[rpo[i] unsignedIntegerValue]] = @(i);
    self.rpoIndex = rpoIndex;
    // Back edges (u -> v with v no later in RPO) name the loop headers; a
    // header's loop is every block that reaches a back-edge source without
    // passing the header.
    NSMutableArray<NSNumber*>* fwdPreds = [NSMutableArray array];
    for (NSUInteger u = 0; u < n; u++)
        [fwdPreds addObject:@0];
    self.loopOf = [NSMutableDictionary dictionary];
    self.loopExit = [NSMutableDictionary dictionary];
    for (NSUInteger u = 0; u < n; u++)
        {
        if ([rpoIndex[u] integerValue] < 0)
            continue;
        for (NSNumber* vn in succ[u])
            {
            NSUInteger v = vn.unsignedIntegerValue;
            if ([rpoIndex[v] integerValue] > [rpoIndex[u] integerValue])
                {
                fwdPreds[v] = @([fwdPreds[v] unsignedIntegerValue] + 1);
                continue;
                }
            // a back edge u -> v
            NSMutableIndexSet* body = self.loopOf[@(v)];
            if (!body)
                self.loopOf[@(v)] = body = [NSMutableIndexSet indexSetWithIndex:v];
            NSMutableArray<NSNumber*>* work = [NSMutableArray arrayWithObject:@(u)];
            while (work.count)
                {
                NSUInteger w = [work.lastObject unsignedIntegerValue];
                [work removeLastObject];
                if ([body containsIndex:w])
                    continue;
                [body addIndex:w];
                for (NSUInteger p = 0; p < n; p++)
                    for (NSNumber* q in succ[p])
                        if (q.unsignedIntegerValue == w && [rpoIndex[p] integerValue] >= 0)
                            [work addObject:@(p)];
                }
            }
        }
    self.fwdPreds = fwdPreds;
    // Each loop leaves to one block. A loop that leaves to more than one
    // fits when each of the others only passes control on to that block
    // (one way in, an unconditional branch out), as the edge a `break`
    // takes does: those blocks join the loop, and their branch out is
    // printed as its `break`.
    for (NSNumber* h in [self.loopOf.allKeys sortedArrayUsingSelector:@selector(compare:)])
        {
        NSMutableIndexSet* body = self.loopOf[h];
        NSMutableArray<NSNumber*>* outs = [NSMutableArray array];
        [body enumerateIndexesUsingBlock:^(NSUInteger w, BOOL* stop) {
            for (NSNumber* q in succ[w])
                if (![body containsIndex:q.unsignedIntegerValue] && ![outs containsObject:q])
                    [outs addObject:q];
        }];
        if (outs.count == 0)
            return NO;
        NSInteger exitTo = -1;
        if (outs.count == 1)
            exitTo = outs[0].integerValue;
        else
            {
            NSMutableIndexSet* pass = [NSMutableIndexSet indexSet];
            for (NSNumber* t in outs)
                {
                NSUInteger x = t.unsignedIntegerValue;
                for (NSUInteger guard = 0; guard < n; guard++)
                    {
                    if (self.loopOf[@(x)] || [fwdPreds[x] unsignedIntegerValue] != 1
                        || [body containsIndex:x] || succ[x].count != 1)
                        break;
                    [pass addIndex:x];
                    x = succ[x][0].unsignedIntegerValue;
                    }
                if (exitTo >= 0 && exitTo != (NSInteger)x)
                    return NO;
                exitTo = (NSInteger)x;
                }
            [body addIndexes:pass];
            }
        self.loopExit[h] = @(exitTo);
        }
    // Immediate post-dominators over the CFG, to a virtual exit after every
    // Return (Cooper-Harvey-Kennedy on the reverse graph, in postorder of
    // the reverse graph = the order blocks' RPO indices fall).
    NSMutableArray<NSNumber*>* ipdom = [NSMutableArray array];
    for (NSUInteger u = 0; u <= n; u++)
        [ipdom addObject:@(-1)];
    ipdom[n] = @(n);
    // Process in reverse RPO (a good order for a post-dominator problem).
    BOOL changed = YES;
    while (changed)
        {
        changed = NO;
        for (NSInteger i = (NSInteger)rpo.count - 1; i >= 0; i--)
            {
            NSUInteger u = [rpo[(NSUInteger)i] unsignedIntegerValue];
            NSArray<NSNumber*>* ss = succ[u].count ? succ[u] : @[ @(n) ];
            NSInteger best = -1;
            for (NSNumber* sn in ss)
                {
                NSUInteger sv = sn.unsignedIntegerValue;
                if ([ipdom[sv] integerValue] < 0)
                    continue;
                if (best < 0)
                    best = (NSInteger)sv;
                else
                    best = [self pdomMeet:(NSUInteger)best with:sv ipdom:ipdom count:n];
                }
            if (best >= 0 && [ipdom[u] integerValue] != best)
                {
                ipdom[u] = @(best);
                changed = YES;
                }
            }
        }
    self.ipdom = ipdom;
    return YES;
    }

// The nearest common post-dominator of a and b (n is the virtual exit),
// walking up by "post-order rank": the exit ranks highest.
- (NSUInteger)pdomMeet:(NSUInteger)a with:(NSUInteger)b ipdom:(NSArray<NSNumber*>*)ipdom count:(NSUInteger)n
    {
    NSMutableIndexSet* up = [NSMutableIndexSet indexSet];
    NSUInteger x = a;
    for (NSUInteger guard = 0; guard <= n + 1; guard++)
        {
        [up addIndex:x];
        if (x == n || [ipdom[x] integerValue] < 0)
            break;
        x = [ipdom[x] unsignedIntegerValue];
        }
    x = b;
    for (NSUInteger guard = 0; guard <= n + 1; guard++)
        {
        if ([up containsIndex:x])
            return x;
        if (x == n || [ipdom[x] integerValue] < 0)
            break;
        x = [ipdom[x] unsignedIntegerValue];
        }
    return n;
    }

// One edge, structured: the phi copies, then continue / break / nothing /
// the target in place. NO when the target cannot be reached this way.
- (BOOL)jumpFrom:(NSUInteger)u to:(NSUInteger)v loop:(NSInteger)h exit:(NSInteger)e follow:(NSInteger)f
          indent:(NSString*)ind out:(NSMutableString*)out
    {
    [out appendString:[self copiesFrom:self.fn.blocks[u] to:self.fn.blocks[v] indent:ind]];
    if ((NSInteger)v == h)
        {
        [out appendFormat:@"%@continue;\n", ind];
        return YES;
        }
    if ((NSInteger)v == e)
        {
        [out appendFormat:@"%@break;\n", ind];
        return YES;
        }
    if ((NSInteger)v == f)
        return YES;
    if (self.loopOf[@(v)])
        return [self emitLoop:v exit:e follow:f outerLoop:h indent:ind out:out];
    if ([self.fwdPreds[v] unsignedIntegerValue] != 1)
        return NO; // a join this edge does not own
    return [self emitBlock:v loop:h exit:e follow:f indent:ind out:out];
    }

- (BOOL)emitLoop:(NSUInteger)x exit:(NSInteger)oe follow:(NSInteger)of outerLoop:(NSInteger)oh
          indent:(NSString*)ind out:(NSMutableString*)out
    {
    if ([self.fwdPreds[x] unsignedIntegerValue] != 1)
        return NO;
    NSUInteger ex = [self.loopExit[@(x)] unsignedIntegerValue];
    // The loop's exit must stay inside the enclosing loop (or be its exit or
    // the follow), or leaving it would need a multi-level break.
    if (oh >= 0 && ![self.loopOf[@(oh)] containsIndex:ex] && (NSInteger)ex != oe && (NSInteger)ex != of)
        return NO;
    [out appendFormat:@"%@while (true) {\n", ind];
    if (![self emitBlock:x loop:(NSInteger)x exit:(NSInteger)ex follow:-1
                  indent:[ind stringByAppendingString:@"    "] out:out])
        return NO;
    [out appendFormat:@"%@}\n", ind];
    // After the loop: its exit, reached by `break`.
    if ((NSInteger)ex == of)
        return YES;
    if ((NSInteger)ex == oh)
        {
        [out appendFormat:@"%@continue;\n", ind];
        return YES;
        }
    if ((NSInteger)ex == oe)
        {
        [out appendFormat:@"%@break;\n", ind];
        return YES;
        }
    if (self.loopOf[@(ex)])
        return NO;
    return [self emitBlock:ex loop:oh exit:oe follow:of indent:ind out:out];
    }

- (BOOL)emitBlock:(NSUInteger)x loop:(NSInteger)h exit:(NSInteger)e follow:(NSInteger)f
           indent:(NSString*)ind out:(NSMutableString*)out
    {
    XTIRBlock* b = self.fn.blocks[x];
    for (XTIRInsn* i in b.instructions)
        {
        NSString* st = [self statement:i];
        if (!st)
            {
            [self because:[self whyFor:i ptx:NO]];
            return NO;
            }
        if (st.length)
            [out appendFormat:@"%@%@\n", ind, st];
        }
    XTIRInsn* t = b.terminator;
    if (t.opcode == XTIROpReturn)
        {
        if (self.helperMode)
            {
            XTIROperand* rv = t.operands.count ? t.operands[0] : nil;
            XTIRType* rvt = (rv && rv.kind == XTIROperandKindUse) ? [self typeOf:rv.valueId] : nil;
            if (rvt && rvt.kind != XTIRTypeKindMemory)
                {
                NSString* ex = [self expr:rv type:rvt];
                if (!ex)
                    return NO;
                [out appendFormat:@"%@return %@;\n", ind, ex];
                }
            else
                [out appendFormat:@"%@return;\n", ind];
            return YES;
            }
        // The kernel's work ends: leave the do/while(false) around the body,
        // which only works from outside any loop.
        if (h >= 0)
            return NO;
        [out appendFormat:@"%@break;\n", ind];
        return YES;
        }
    if (t.opcode == XTIROpBranch)
        return [self jumpFrom:x to:[self indexOf:t.operands[0].blockRef] loop:h exit:e follow:f indent:ind out:out];
    // CondBranch: if/else that rejoin at x's immediate post-dominator.
    NSUInteger n = self.fn.blocks.count;
    NSInteger j = [self.ipdom[x] integerValue];
    if (j < 0)
        return NO;
    NSInteger join = (j == (NSInteger)n) ? f : j; // the virtual exit: nothing after
    if (join >= 0 && join != h && join != e && join != f)
        {
        // The join is printed after the if: it must lie in this loop.
        if (h >= 0 && ![self.loopOf[@(h)] containsIndex:(NSUInteger)join])
            return NO;
        }
    NSString* c = [self expr:t.operands[0] type:nil];
    if (!c)
        return NO;
    NSString* in2 = [ind stringByAppendingString:@"    "];
    [out appendFormat:@"%@if (%@) {\n", ind, c];
    if (![self jumpFrom:x to:[self indexOf:t.operands[1].blockRef] loop:h exit:e follow:join indent:in2 out:out])
        return NO;
    [out appendFormat:@"%@} else {\n", ind];
    if (![self jumpFrom:x to:[self indexOf:t.operands[2].blockRef] loop:h exit:e follow:join indent:in2 out:out])
        return NO;
    [out appendFormat:@"%@}\n", ind];
    if (join < 0 || join == f)
        return YES;
    if (join == h)
        {
        [out appendFormat:@"%@continue;\n", ind];
        return YES;
        }
    if (join == e)
        {
        [out appendFormat:@"%@break;\n", ind];
        return YES;
        }
    if (self.loopOf[@(join)])
        return [self emitLoop:(NSUInteger)join exit:e follow:f outerLoop:h indent:ind out:out];
    return [self emitBlock:(NSUInteger)join loop:h exit:e follow:f indent:ind out:out];
    }

// The structured body, or nil (then the dispatch loop prints it).
- (nullable NSString*)structuredBodyIndent:(NSString*)ind
    {
    if (![self planStructure])
        return nil;
    NSMutableString* out = [NSMutableString string];
    BOOL ok = self.loopOf[@0] ? [self emitLoop:0 exit:-1 follow:-1 outerLoop:-1 indent:ind out:out]
                              : [self emitBlock:0 loop:-1 exit:-1 follow:-1 indent:ind out:out];
    return (ok && !self.failed) ? out : nil;
    }

// An operand's integer constant (an immediate, or a Use of a Const), or -1.
- (int64_t)packConst:(XTIROperand*)o
    {
    if (o.kind == XTIROperandKindImmI)
        return o.intValue;
    XTIRInsn* d = o.kind == XTIROperandKindUse ? self.def[@(o.valueId)] : nil;
    if (d && d.opcode == XTIROpConst && d.operands.count && d.operands[0].kind == XTIROperandKindImmI)
        return d.operands[0].intValue;
    return -1;
    }

// The name a function of the program prints under, printed once before the
// kernel (the subset check has walked it), or nil with the reason.
- (nullable NSString*)helperNamed:(NSString*)callee
    {
    XTIRFunction* target = nil;
    for (XTIRFunction* g in self.module.functions)
        if ([g.name isEqualToString:callee])
            target = g;
    if (!target)
        return nil;
    NSString* fn = [@"h_" stringByAppendingString:[callee stringByReplacingOccurrencesOfString:@"$" withString:@"_"]];
    if (![self.helperNames containsObject:callee])
        {
        [self.helperNames addObject:callee];
        XTIRParMSL* h = [XTIRParMSL new];
        h.module = self.module;
        h.fn = target;
        h.helperMode = YES;
        h.fast = self.fast;
        h.helperText = self.helperText;
        h.helperNames = self.helperNames;
        h.tables = self.tables;
        NSString* text = [h printHelper:fn];
        if (!text)
            {
            [self because:[self callFailed:callee helper:h]];
            return nil;
            }
        [self.helperText addObject:text];
        }
    return fn;
    }

// A float operation of a block that keeps subnormals (setKeepSubnormals:):
// its ParSoftFloat.xc routine, or nil with the reason.
- (nullable NSString*)softFloat:(NSString*)routine
    {
    NSString* fn = [self helperNamed:routine];
    if (!fn)
        [self because:@"it computes in bf16 or another pack whose values reach below float's normal range, and its GPU "
                      @"version has no float arithmetic that keeps them"];
    return fn;
    }

// Two operands that name the same value or the same immediate.
static BOOL sameOperand(XTIROperand* a, XTIROperand* b)
    {
    if (a.kind != b.kind)
        return NO;
    if (a.kind == XTIROperandKindUse)
        return a.valueId == b.valueId;
    if (a.kind == XTIROperandKindImmI)
        return a.intValue == b.intValue;
    return NO;
    }

// Whether b is (w - a) & (w - 1): the other half of a w-bit rotate.
- (BOOL)rotateComplement:(XTIROperand*)a of:(XTIROperand*)b width:(uint32_t)w
    {
    XTIRInsn* m = b.kind == XTIROperandKindUse ? self.def[@(b.valueId)] : nil;
    if (!m || m.opcode != XTIROpAnd || m.operands.count < 2)
        return NO;
    XTIROperand* sub = m.operands[0];
    XTIROperand* mask = m.operands[1];
    if ([self packConst:mask] != (int64_t)(w - 1))
        {
        sub = m.operands[1];
        mask = m.operands[0];
        if ([self packConst:mask] != (int64_t)(w - 1))
            return NO;
        }
    XTIRInsn* d = sub.kind == XTIROperandKindUse ? self.def[@(sub.valueId)] : nil;
    if (!d || d.opcode != XTIROpSub || d.operands.count < 2)
        return NO;
    return [self packConst:d.operands[0]] == (int64_t)w && sameOperand(d.operands[1], a);
    }

// x >> s | x << ((w - s) & (w - 1)), or the same with the shifts the other way
// round, on an unsigned 8- to 64-bit value: rotate(x, k), k the left shift's
// amount. Metal's shader compiler stops with an internal error on the shifts
// for some 16-bit values (#1497); its rotate does not. As the port's mslRotate.
- (nullable NSString*)rotate:(XTIRInsn*)i type:(XTIRType*)t name:(NSString*)n
    {
    uint32_t w = t.kind == XTIRTypeKindU8 ? 8 : t.kind == XTIRTypeKindU16 ? 16
               : t.kind == XTIRTypeKindU32 ? 32 : t.kind == XTIRTypeKindU64 ? 64 : 0;
    if (!w || i.operands.count < 2)
        return nil;
    XTIRInsn* d0 = i.operands[0].kind == XTIROperandKindUse ? self.def[@(i.operands[0].valueId)] : nil;
    XTIRInsn* d1 = i.operands[1].kind == XTIROperandKindUse ? self.def[@(i.operands[1].valueId)] : nil;
    if (!d0 || !d1)
        return nil;
    XTIRInsn* sr = d0.opcode == XTIROpLShr ? d0 : (d1.opcode == XTIROpLShr ? d1 : nil);
    XTIRInsn* sl = d0.opcode == XTIROpShl ? d0 : (d1.opcode == XTIROpShl ? d1 : nil);
    if (!sr || !sl || sr.operands.count < 2 || sl.operands.count < 2)
        return nil;
    if (!sr.result || !sl.result || ![sr.result.type isEqual:t] || ![sl.result.type isEqual:t])
        return nil;
    if (!sameOperand(sr.operands[0], sl.operands[0]))
        return nil;
    XTIROperand* rs = sr.operands[1];
    XTIROperand* ls = sl.operands[1];
    if (![self rotateComplement:rs of:ls width:w] && ![self rotateComplement:ls of:rs width:w])
        return nil;
    NSString* x = [self expr:sl.operands[0] type:t];
    NSString* k = [self expr:ls type:t];
    if (!x || !k)
        return nil;
    return [NSString stringWithFormat:@"%@(rotate(%@(%@), %@(%@)))", n, n, x, n, k];
    }

- (nullable NSString*)binary:(XTIRInsn*)i
    {
    XTIRType* t = i.result.type;
    NSString* a = [self expr:i.operands[0] type:t];
    NSString* b = [self expr:i.operands[1] type:t];
    if (!a || !b)
        return nil;
    NSString* n = scalarName(t);
    if (i.opcode == XTIROpOr)
        {
        NSString* rot = [self rotate:i type:t name:n];
        if (rot)
            return rot;
        }
    if (gParKeepSubnormals && t.kind == XTIRTypeKindF32
        && (i.opcode == XTIROpFAdd || i.opcode == XTIROpFSub || i.opcode == XTIROpFMul || i.opcode == XTIROpFDiv))
        {
        NSString* fn = [self softFloat:i.opcode == XTIROpFAdd ? @"xcFaddRn" : i.opcode == XTIROpFSub ? @"xcFsubRn"
                                     : i.opcode == XTIROpFMul ? @"xcFmulRn" : @"xcFdivRn"];
        return fn ? [NSString stringWithFormat:@"%@(%@, %@)", fn, a, b] : nil;
        }
    switch (i.opcode)
        {
        // Signed overflow is undefined in MSL (as in C++): a signed + - * <<
        // is done in the unsigned type, which wraps, and converted back.
        case XTIROpAdd: case XTIROpSub: case XTIROpMul:
            if (isSignedInt(t))
                {
                NSString* u = unsignedName(t);
                NSString* sym = i.opcode == XTIROpAdd ? @"+" : i.opcode == XTIROpSub ? @"-" : @"*";
                return [NSString stringWithFormat:@"%@(%@(%@) %@ %@(%@))", n, u, a, sym, u, b];
                }
            return [NSString stringWithFormat:@"%@(%@ %@ %@)", n, a,
                    i.opcode == XTIROpAdd ? @"+" : i.opcode == XTIROpSub ? @"-" : @"*", b];
        case XTIROpFAdd: return [NSString stringWithFormat:@"%@(%@ + %@)", n, a, b];
        case XTIROpFSub: return [NSString stringWithFormat:@"%@(%@ - %@)", n, a, b];
        case XTIROpFMul: return [NSString stringWithFormat:@"%@(%@ * %@)", n, a, b];
        case XTIROpFDiv: return [NSString stringWithFormat:@"%@(%@ / %@)", n, a, b];
        case XTIROpUDiv: case XTIROpURem:
            {
            NSString* u = unsignedName(t);
            NSString* sym = i.opcode == XTIROpUDiv ? @"/" : @"%";
            // Metal's compiler divides a constant from 0xFFFFFF80 to
            // 0xFFFFFFFF (a byte's sign extended) by a value it does not know
            // wrongly, as though the constant were a float: 0xFFFFFFA2 / 1
            // gave 0xFFFFFFFF. The constant can be its own folding of the
            // kernel, so a 32- or 64-bit division by a value that is not a
            // constant halves the dividend first, which is never in that
            // range, and corrects the quotient by one: q = (a / 2 / b) * 2 is
            // the quotient or one less, and a - q * b says which (#918).
            BOOL wide = t.kind == XTIRTypeKindI32 || t.kind == XTIRTypeKindU32
                     || t.kind == XTIRTypeKindI64 || t.kind == XTIRTypeKindU64;
            if (wide && [self packConst:i.operands[1]] == -1)
                {
                NSString* q = [NSString stringWithFormat:@"(((%@(%@) >> 1) / %@(%@)) << 1)", u, a, u, b];
                NSString* r = [NSString stringWithFormat:@"(%@(%@) - %@ * %@(%@))", u, a, q, u, b];
                if (i.opcode == XTIROpUDiv)
                    return [NSString stringWithFormat:@"%@(%@ + %@(%@ >= %@(%@)))", n, q, u, r, u, b];
                return [NSString stringWithFormat:@"%@(%@ - %@(%@ >= %@(%@)) * %@(%@))", n, r, u, r, u, b, u, b];
                }
            return [NSString stringWithFormat:@"%@(%@(%@) %@ %@(%@))", n, u, a, sym, u, b];
            }
        case XTIROpSDiv: case XTIROpSRem:
            {
            // The most negative value divided by -1 wraps: the quotient is
            // the dividend and the remainder 0. MSL leaves it undefined, so
            // the division never sees -1: it divides by 1 instead, and the
            // quotient is then the negation, done unsigned. select, not ?:,
            // serves vectors. As the port.
            NSString* c = signedName(t);
            NSString* cb = [NSString stringWithFormat:@"%@(%@)", c, b];
            NSString* m1 = [NSString stringWithFormat:@"%@ == %@(-1)", cb, c];
            // The quotient is cast back to its type: short / short is an
            // int, and select's operands must agree.
            NSString* d = [NSString stringWithFormat:@"%@(%@(%@) %@ select(%@, %@(1), %@))", c, c, a,
                           i.opcode == XTIROpSDiv ? @"/" : @"%", cb, c, m1];
            if (i.opcode == XTIROpSRem)
                return [NSString stringWithFormat:@"%@(%@)", n, d];
            NSString* u = unsignedName(t);
            return [NSString stringWithFormat:@"%@(select(%@, %@(%@(0) - %@(%@)), %@))", n, d, c, u, u, a, m1];
            }
        case XTIROpAnd: return [NSString stringWithFormat:@"%@(%@ & %@)", n, a, b];
        case XTIROpOr: return [NSString stringWithFormat:@"%@(%@ | %@)", n, a, b];
        case XTIROpXor: return [NSString stringWithFormat:@"%@(%@ ^ %@)", n, a, b];
        case XTIROpShl:
            if (isSignedInt(t))
                return [NSString stringWithFormat:@"%@(%@(%@) << %@)", n, unsignedName(t), a, b];
            return [NSString stringWithFormat:@"%@(%@ << %@)", n, a, b];
        case XTIROpLShr: return [NSString stringWithFormat:@"%@(%@(%@) >> %@)", n, unsignedName(t), a, b];
        case XTIROpAShr: return [NSString stringWithFormat:@"%@(%@(%@) >> %@)", n, signedName(t), a, b];
        default: return nil;
        }
    }

- (nullable NSString*)comparisonOf:(XTIRInsn*)i
    {
    XTIRType* t = [self typeOf:i.operands[0].kind == XTIROperandKindUse ? i.operands[0].valueId
                                                                        : i.operands[1].valueId];
    if (!t)
        return nil;
    int bk = XTIRParBoolImmCompare(i, t);
    if (bk >= 0)
        return bk ? @"true" : @"false";
    NSString* a = [self expr:i.operands[0] type:t];
    NSString* b = [self expr:i.operands[1] type:t];
    if (!a || !b)
        return nil;
    if (i.opcode == XTIROpFCmp)
        {
        static NSString* fops[] = { @"==", @"!=", @"<", @">", @"<=", @">=" };
        if (i.predicate > XTIRFCmpOGE)
            return nil;
        if (gParKeepSubnormals && t.kind == XTIRTypeKindF32)
            {
            // > and >= are < and <= the other way round.
            static NSString* sops[] = { @"xcFeqRn", @"xcFneRn", @"xcFltRn", @"xcFltRn", @"xcFleRn", @"xcFleRn" };
            NSString* fn = [self softFloat:sops[i.predicate]];
            BOOL swap = i.predicate == XTIRFCmpOGT || i.predicate == XTIRFCmpOGE;
            return fn ? [NSString stringWithFormat:@"%@(%@, %@)", fn, swap ? b : a, swap ? a : b] : nil;
            }
        return [NSString stringWithFormat:@"(%@ %@ %@)", a, fops[i.predicate], b];
        }
    static NSString* iops[] = { @"==", @"!=", @"<", @">", @"<=", @">=", @"<", @">", @"<=", @">=" };
    if (i.predicate > XTIRICmpUGE)
        return nil;
    BOOL isSigned = (i.predicate >= XTIRICmpSLT && i.predicate <= XTIRICmpSGE);
    BOOL isUnsigned = (i.predicate >= XTIRICmpULT);
    NSString* cast = isSigned ? signedName(t) : isUnsigned ? unsignedName(t) : nil;
    if (cast && t.kind != XTIRTypeKindBool)
        return [NSString stringWithFormat:@"(%@(%@) %@ %@(%@))", cast, a, iops[i.predicate], cast, b];
    return [NSString stringWithFormat:@"(%@ %@ %@)", a, iops[i.predicate], b];
    }

// The maths intrinsics, by the callee's name, as precise Metal functions (§7).
static NSString* intrinsicFor(NSString* callee)
    {
    if (!XTIRParIsMathCallee(callee))
        return nil;
    NSString* m = callee;
    if ([m hasPrefix:@"Math$"])
        m = [m substringFromIndex:5];
    NSRange r = [m rangeOfString:@"__"];
    if (r.location != NSNotFound)
        m = [m substringToIndex:r.location];
    if ([m hasPrefix:@"_xm_"])
        m = [m substringFromIndex:4];
    if ([m hasSuffix:@"f"] && m.length > 3)
        m = [m substringToIndex:m.length - 1];
    NSDictionary<NSString*, NSString*>* map = @{
        @"sqrt" : @"precise::sqrt", @"sin" : @"precise::sin", @"cos" : @"precise::cos",
        @"exp" : @"precise::exp", @"ln" : @"precise::log", @"log" : @"precise::log",
        @"pow" : @"precise::pow", @"floor" : @"floor", @"fma" : @"fma", @"abs" : @"abs",
        @"fabs" : @"abs", @"min" : @"min", @"max" : @"max"
    };
    return map[m];
    }

// Whether t is f32 or a vector of f32 lanes.
static BOOL mslIsF32(XTIRType* _Nullable t)
    {
    return t && (t.kind == XTIRTypeKindF32 || (t.kind == XTIRTypeKindVec && t.pointeeType.kind == XTIRTypeKindF32));
    }

// Whether i computes on f32 values in a way an Apple GPU flushes below the
// normal range: arithmetic, a comparison, a square root, or a call that takes
// or gives one (#2118 part 4). Loads, stores, copies, selects and the
// conversions from integers keep the bits.
- (BOOL)flushes:(XTIRInsn*)i
    {
    switch (i.opcode)
        {
    case XTIROpFAdd: case XTIROpFSub: case XTIROpFMul: case XTIROpFDiv: case XTIROpFNeg: case XTIROpFCmp:
    case XTIROpFSqrt: case XTIROpCall:
    case XTIROpVAdd: case XTIROpVSub: case XTIROpVMul: case XTIROpVDiv: case XTIROpVFCmp: case XTIROpVSqrt:
    case XTIROpVReduceAdd: case XTIROpVMax: case XTIROpVMin: case XTIROpVReduceMax: case XTIROpVReduceMin:
        break;
    default:
        return NO;
        }
    if (mslIsF32(i.result.type))
        return YES;
    for (XTIROperand* o in i.operands)
        if ((o.kind == XTIROperandKindUse && mslIsF32([self typeOf:o.valueId])) ||
            (o.kind == XTIROperandKindImmF && mslIsF32(o.type)))
            return YES;
    return NO;
    }

- (nullable NSString*)statement:(XTIRInsn*)i
    {
    XTIRType* rt = i.result.type;
    // An Apple GPU flushes float subnormals to zero, as values it reads, makes
    // and passes on, even in the safe maths mode (measured on an M4 Max): a
    // block whose goal is accuracy and that computes in float stays on the
    // CPU (#2118 part 4). One computing in a pack already keeps them
    // (setKeepSubnormals:, ParSoftFloat.xc).
    if (!self.fast && !self.helperMode && ![XTIRParMSL keepSubnormals] && [self flushes:i])
        {
        [self because:@"it computes in float, and an Apple GPU flushes float values below the normal range to zero, "
                      @"and the block's goal is accuracy"];
        return nil;
        }
    NSString* r = i.result ? [self name:i.result.valueId] : nil;
    // An array reduction's update (arrayCheck): its load and operation print
    // as nothing, its store as one atomic.
    if (!self.helperMode && self.arrSkip)
        {
        if (i.result && [self.arrSkip containsObject:@(i.result.valueId)])
            return @"";
        NSInteger fk = 0;
        XTIRValueId ldv = 0, binv = 0;
        XTIROperand* x = nil;
        if (i.opcode == XTIROpStore && ([self arrMatch:i field:&fk load:&ldv op:&binv x:&x] || [self arrMinMaxStore:i field:&fk x:&x]))
            return [self arrayStore:i field:fk x:x];
        }
    switch (i.opcode)
        {
        case XTIROpConst:
            {
            NSString* e = [self expr:i.operands[0] type:rt];
            return e ? [NSString stringWithFormat:@"%@ = %@;", r, e] : nil;
            }
        case XTIROpAdd: case XTIROpSub: case XTIROpMul: case XTIROpUDiv: case XTIROpSDiv:
        case XTIROpURem: case XTIROpSRem: case XTIROpAnd: case XTIROpOr: case XTIROpXor:
        case XTIROpShl: case XTIROpLShr: case XTIROpAShr:
        case XTIROpFAdd: case XTIROpFSub: case XTIROpFMul: case XTIROpFDiv:
            {
            NSString* e = [self binary:i];
            return e ? [NSString stringWithFormat:@"%@ = %@;", r, e] : nil;
            }
        case XTIROpNot:
            {
            NSString* a = [self expr:i.operands[0] type:rt];
            if (!a)
                return nil;
            return rt.kind == XTIRTypeKindBool ? [NSString stringWithFormat:@"%@ = !%@;", r, a]
                                               : [NSString stringWithFormat:@"%@ = %@(~%@);", r, scalarName(rt), a];
            }
        case XTIROpNeg:
        case XTIROpFNeg:
            {
            NSString* a = [self expr:i.operands[0] type:rt];
            if (!a)
                return nil;
            if (isSignedInt(rt))
                return [NSString stringWithFormat:@"%@ = %@(-%@(%@));", r, scalarName(rt), unsignedName(rt), a];
            return [NSString stringWithFormat:@"%@ = %@(-%@);", r, scalarName(rt), a];
            }
        case XTIROpFSqrt:
            {
            NSString* a = [self expr:i.operands[0] type:rt];
            if (a && gParKeepSubnormals && rt.kind == XTIRTypeKindF32)
                {
                NSString* fn = [self softFloat:@"xcFsqrtRn"];
                return fn ? [NSString stringWithFormat:@"%@ = %@(%@);", r, fn, a] : nil;
                }
            return a ? [NSString stringWithFormat:@"%@ = %@::sqrt(%@);", r, self.fast ? @"fast" : @"precise", a] : nil;
            }
        case XTIROpICmp:
        case XTIROpFCmp:
            {
            NSString* e = [self comparisonOf:i];
            return e ? [NSString stringWithFormat:@"%@ = %@;", r, e] : nil;
            }
        case XTIROpZExt:
        case XTIROpSExt:
        case XTIROpTrunc:
        case XTIROpSIToFp:
        case XTIROpUIToFp:
        case XTIROpFpToSI:
        case XTIROpFpToUI:
        case XTIROpCopy:
            {
            XTIRType* st = i.operands[0].kind == XTIROperandKindUse ? [self typeOf:i.operands[0].valueId] : rt;
            NSString* a = [self expr:i.operands[0] type:st];
            if (!a || !scalarName(rt))
                return nil;
            // Widen through the source's own signedness, as the CPU does.
            if (i.opcode == XTIROpZExt)
                a = [NSString stringWithFormat:@"%@(%@)", unsignedName(st), a];
            else if (i.opcode == XTIROpSExt)
                a = [NSString stringWithFormat:@"%@(%@)", signedName(st), a];
            // A conversion float-range proved in range (`unchecked`) is the
            // plain cast, as on the CPU. As the port.
            if ((i.opcode == XTIROpFpToSI || i.opcode == XTIROpFpToUI) && st.kind == XTIRTypeKindF32 && !(i.predicate == XTIRConvUnchecked))
                return [NSString stringWithFormat:@"%@ = %@;", r, mslFpToInt(rt, a, i.opcode == XTIROpFpToSI)];
            return [NSString stringWithFormat:@"%@ = %@(%@);", r, scalarName(rt), a];
            }
        case XTIROpSelect:
            {
            NSString* c = [self expr:i.operands[0] type:nil];
            NSString* a = [self expr:i.operands[1] type:rt];
            NSString* b = [self expr:i.operands[2] type:rt];
            return (c && a && b) ? [NSString stringWithFormat:@"%@ = %@ ? %@ : %@;", r, c, a, b] : nil;
            }
        case XTIROpFieldAddr:
            {
            NSInteger k = [self selfFieldOf:[XTIROperand useWithValueId:i.result.valueId]];
            // The slot of a captured array: only ever loaded, and that load is
            // the buffer itself, so the slot's address needs no code.
            if (k >= 0 && self.objLayout.fields[(NSUInteger)k].type.kind == XTIRTypeKindPtr)
                return @"";
            XTParSpace s = (XTParSpace)[self.space[@(i.result.valueId)] unsignedIntegerValue];
            NSString* pt = [self pointerType:rt space:s];
            if (!pt)
                return nil;
            if (k >= 0)
                return [NSString stringWithFormat:@"%@ = (%@)(st + %u);", r, pt,
                                                  self.objLayout.fields[(NSUInteger)k].byteOffset];
            // A field of a struct element in a buffer: by its byte offset.
            XTIRType* bt = [self typeOf:i.operands[0].valueId];
            XTIRLayout* l = bt.pointeeType.layout;
            NSInteger f = (NSInteger)i.operands[1].intValue;
            if (!l || f < 0 || (NSUInteger)f >= l.fields.count)
                return nil;
            return [NSString stringWithFormat:@"%@ = (%@)((%@ uchar*)%@ + %u);", r, pt,
                                              spaceName(s),
                                              [self name:i.operands[0].valueId], l.fields[(NSUInteger)f].byteOffset];
            }
        case XTIROpElementAddr:
            {
            NSString* idx = [self expr:i.operands[1] type:nil];
            return idx ? [NSString stringWithFormat:@"%@ = %@ + %@;", r, [self name:i.operands[0].valueId], idx] : nil;
            }
        case XTIROpBitcast:
            {
            XTParSpace s = (XTParSpace)[self.space[@(i.result.valueId)] unsignedIntegerValue];
            NSString* pt = rt.kind == XTIRTypeKindPtr ? [self pointerType:rt space:s] : scalarName(rt);
            if (!pt)
                return nil;
            // A pointer cast to another element type: Metal refuses as_type
            // of a pointer, and a pointer converted to a wider or narrower
            // element reaches elements the block's footprint does not name,
            // so the block keeps the CPU, as on Vulkan and WebGPU. As the port.
            if (rt.kind == XTIRTypeKindPtr)
                return nil;
            // MSL's as_type refuses bool on either side ("as_type cast from
            // 'bool' to 'char' is not allowed"); a bool and a byte are the same
            // value, so it converts. As the port.
            XTIRType* st = i.operands[0].kind == XTIROperandKindUse ? [self typeOf:i.operands[0].valueId] : i.operands[0].type;
            if (rt.kind == XTIRTypeKindBool || (st && st.kind == XTIRTypeKindBool))
                return [NSString stringWithFormat:@"%@ = %@(%@);", r, pt, [self expr:i.operands[0] type:nil]];
            return [NSString stringWithFormat:@"%@ = as_type<%@>(%@);", r, pt,
                                              [self expr:i.operands[0] type:nil]];
            }
        case XTIROpLoad:
            {
            NSNumber* buf = self.bufferOf[@(i.result.valueId)];
            if (buf)
                return [NSString stringWithFormat:@"%@ = buf_%@;", r, buf];
            NSNumber* arr = self.helperMode ? nil : self.arrOf[@(i.result.valueId)];
            if (arr)
                return [NSString stringWithFormat:@"%@ = arr_%@;", r, arr];
            if (!scalarName(rt))
                return nil;
            if ([self.sinitOf[@(i.operands[0].valueId)] boolValue])
                return [NSString stringWithFormat:@"%@ = %@(2);", r, scalarName(rt)];
            return [NSString stringWithFormat:@"%@ = *%@;", r, [self name:i.operands[0].valueId]];
            }
        case XTIROpStore:
            {
            if (i.operands[0].kind != XTIROperandKindUse)
                return nil;
            XTIRType* pt = [self typeOf:i.operands[0].valueId];
            NSString* v = [self expr:i.operands[1] type:pt.pointeeType];
            return v ? [NSString stringWithFormat:@"*%@ = %@;", [self name:i.operands[0].valueId], v] : nil;
            }
        case XTIROpCall:
            {
            XTIRSymbol* sym = [self.module symbolForId:i.operands[0].symbolId];
            NSString* callee = sym.name;
            // The static-init machinery: the host has run it.
            if ([callee isEqualToString:@"_xtc_sinit_run"] || [callee hasSuffix:@"$init"])
                return @"";
            // An integer divide by zero: raise the flag word; the host reports
            // the error after the dispatch. Every writer stores the same 1.
            if ([callee isEqualToString:@"_xt_div_zero"] && self.usesDz && !self.helperMode)
                {
                NSString* code = (i.operands.count > 1 && i.operands[1].kind == XTIROperandKindUse)
                                     ? self.dzSites[@(i.operands[1].valueId)] : nil;
                // The thread's first lowers its site's flag word to the low
                // 32 bits of its first item (#1926). As the port.
                NSInteger k = (i.operands.count > 1 && i.operands[1].kind == XTIROperandKindUse)
                                  ? [self dzIndexOf:i.operands[1].valueId] : -1;
                return code && k >= 0 ? [NSString stringWithFormat:@"if (!dzhit) { dzhit = true; atomic_fetch_min_explicit((device atomic_uint*)xflag + %ld, uint(lo), memory_order_relaxed); }", (long)k] : nil;
                }
            // A float's bits and back (FloatPack.xc, ParSoftFloat.xc): Metal's bit cast.
            BOOL toBits = [callee isEqualToString:@"_xt_fpk_bits"] || [callee isEqualToString:@"xcF32Bits"];
            if ((toBits || [callee isEqualToString:@"_xt_fpk_float"] || [callee isEqualToString:@"xcF32FromBits"])
                && i.operands.count >= 2)
                {
                XTIROperand* o = i.operands[1];
                NSString* e = [self expr:o type:(o.kind == XTIROperandKindUse ? [self typeOf:o.valueId] : rt)];
                if (!e)
                    return nil;
                return [NSString stringWithFormat:@"%@ = as_type<%@>(%@);", r, toBits ? @"uint" : @"float", e];
                }
            // f16 to and from float in Metal's own half, which is IEEE binary16
            // and converts every value exactly both ways (checked for every
            // pattern): the FloatPack call with (5, 10). Apple GPUs give the
            // default NaN for any NaN, so a NaN takes FloatPack's bits instead:
            // the payload as it is, signalling or quiet (widening), and its top
            // ten bits made quiet (rounding).
            BOOL unpack16 = [callee isEqualToString:@"_xt_fpk_unpack"];
            if ((unpack16 || [callee isEqualToString:@"_xt_fpk_pack_f32"]) && i.operands.count >= 4
                && [self packConst:i.operands[2]] == 5 && [self packConst:i.operands[3]] == 10)
                {
                XTIROperand* o = i.operands[1];
                NSString* e = [self expr:o type:(o.kind == XTIROperandKindUse ? [self typeOf:o.valueId] : rt)];
                if (!e)
                    return nil;
                if (unpack16)
                    return [NSString stringWithFormat:@"%@ = (ushort(%@) & 0x7FFFu) > 0x7C00u ? as_type<float>(((uint(ushort(%@)) & 0x8000u) << 16) | "
                                                      @"0x7F800000u | ((uint(ushort(%@)) & 0x3FFu) << 13)) : float(as_type<half>(ushort(%@)));",
                                                      r, e, e, e, e];
                return [NSString stringWithFormat:@"%@ = (as_type<uint>(%@) & 0x7FFFFFFFu) > 0x7F800000u ? ushort(((as_type<uint>(%@) >> 16) & 0x8000u) | "
                                                  @"0x7E00u | ((as_type<uint>(%@) >> 13) & 0x3FFu)) : as_type<ushort>(half(%@));",
                                                  r, e, e, e, e];
                }
            // Under :goal(accuracy) an accuracy block's exp, ln, pow and tanh
            // are the deterministic routines (#2107).
            if (!self.fast)
                {
                NSString* det = XTIRParDetMathName(callee, rt);
                // pow(float, i16): the routine takes a float, and Metal
                // converts the short argument as the wrapper does (#2107).
                if (!det && rt.kind == XTIRTypeKindF32 && [callee isEqualToString:@"Math$pow__f_i16"])
                    det = @"xcFdetPow";
                if (det)
                    callee = det;
                }
            NSString* fn = intrinsicFor(callee);
            // The speed goal: Metal's fast versions, in place of the precise ones.
            if (self.fast && [fn hasPrefix:@"precise::"])
                fn = [@"fast::" stringByAppendingString:[fn substringFromIndex:9]];
            BOOL isVoid = !rt || rt.kind == XTIRTypeKindMemory;
            if (!fn)
                {
                // A function of the program: printed once, before the kernel.
                fn = [self helperNamed:callee];
                if (!fn)
                    return nil;
                }
            else if (isVoid)
                return nil;
            NSMutableArray<NSString*>* args = [NSMutableArray array];
            for (NSUInteger k = 1; k < i.operands.count; k++)
                {
                XTIROperand* o = i.operands[k];
                if (o.kind == XTIROperandKindUse && [self typeOf:o.valueId].kind == XTIRTypeKindMemory)
                    continue;
                NSString* e = [self expr:o type:(o.kind == XTIROperandKindUse ? [self typeOf:o.valueId] : rt)];
                if (!e)
                    return nil;
                [args addObject:e];
                }
            if (isVoid)
                return [NSString stringWithFormat:@"%@(%@);", fn, [args componentsJoinedByString:@", "]];
            return [NSString stringWithFormat:@"%@ = %@(%@);", r, fn, [args componentsJoinedByString:@", "]];
            }
        case XTIROpAddrOf:
            {
            if (self.sinitOf[@(i.result.valueId)])
                return @"";
            if (self.dzSites[@(i.result.valueId)])
                return @"";
            NSNumber* loc = self.localOf[@(i.result.valueId)];
            if (loc)
                return [NSString stringWithFormat:@"%@ = loc_%@;", r, loc];
            NSString* tn = self.tableOf[@(i.result.valueId)];
            if (tn)
                return [NSString stringWithFormat:@"%@ = tbl_%lu;", r,
                                                  (unsigned long)[self.tables indexOfObject:tn]];
            NSString* g = self.globalOf[@(i.result.valueId)];
            if (!g)
                return nil;
            return [NSString stringWithFormat:@"%@ = glob_%lu;", r, (unsigned long)[self.globals indexOfObject:g]];
            }
        case XTIROpDbgValue:
            return @"";
        default:
            return nil;
        }
    }

// The declarations and the dispatch-loop body of self.fn (a kernel or a
// helper): YES when every instruction printed.
- (BOOL)declarations:(NSMutableString*)decls body:(NSMutableString*)body
    {
    NSUInteger bi = 0;
    for (XTIRBlock* b in self.fn.blocks)
        self.blockIndex[b.name] = @(bi++);
    self.ordinal = [NSMutableDictionary dictionary];
    NSUInteger ord = 0;
    for (XTIRBlock* b in self.fn.blocks)
        {
        for (XTIRInsn* i in b.phiNodes)
            if (i.result && i.result.type.kind != XTIRTypeKindMemory)
                self.ordinal[@(i.result.valueId)] = @(ord++);
        for (XTIRInsn* i in b.instructions)
            if (i.result && i.result.type.kind != XTIRTypeKindMemory)
                self.ordinal[@(i.result.valueId)] = @(ord++);
        }

    for (XTIRBlock* b in self.fn.blocks)
        {
        for (XTIRInsn* phi in b.phiNodes)
            if (phi.result && phi.result.type.kind != XTIRTypeKindMemory)
                {
                // A phi of pointers takes its incomings' space.
                if (phi.result.type.kind == XTIRTypeKindPtr)
                    for (NSUInteger k = 1; k < phi.operands.count; k += 2)
                        if (phi.operands[k].kind == XTIROperandKindUse && self.space[@(phi.operands[k].valueId)])
                            self.space[@(phi.result.valueId)] = self.space[@(phi.operands[k].valueId)];
                [decls appendString:[self declOf:phi.result]];
                }
        for (XTIRInsn* i in b.instructions)
            if (i.result && i.result.type.kind != XTIRTypeKindMemory)
                [decls appendString:[self declOf:i.result]];
        }
    // The work item's own arrays, in the order first met.
    for (NSNumber* v in [self.localDecl.allKeys sortedArrayUsingSelector:@selector(compare:)])
        [decls appendString:self.localDecl[v]];
    if (self.failed)
        return NO;

    for (XTIRBlock* b in self.fn.blocks)
        {
        [body appendFormat:@"        case %lu: {\n", (unsigned long)[self.blockIndex[b.name] unsignedIntegerValue]];
        for (XTIRInsn* i in b.instructions)
            {
            NSString* s = [self statement:i];
            if (!s)
                {
                [self because:[self whyFor:i ptx:NO]];
                return NO;
                }
            if (s.length)
                [body appendFormat:@"            %@\n", s];
            }
        XTIRInsn* t = b.terminator;
        switch (t.opcode)
            {
            case XTIROpBranch:
                [body appendString:[self edgeFrom:b to:t.operands[0].blockRef indent:@"            "]];
                break;
            case XTIROpCondBranch:
                {
                NSString* c = [self expr:t.operands[0] type:nil];
                if (!c)
                    return NO;
                [body appendFormat:@"            if (%@) {\n", c];
                [body appendString:[self edgeFrom:b to:t.operands[1].blockRef indent:@"                "]];
                [body appendString:@"            }\n"];
                [body appendString:[self edgeFrom:b to:t.operands[2].blockRef indent:@"            "]];
                break;
                }
            case XTIROpReturn:
                {
                // A helper returns its value; the kernel just stops.
                XTIROperand* rv = t.operands.count ? t.operands[0] : nil;
                XTIRType* rvt = (rv && rv.kind == XTIROperandKindUse) ? [self typeOf:rv.valueId] : nil;
                if (self.helperMode && rvt && rvt.kind != XTIRTypeKindMemory)
                    {
                    NSString* e = [self expr:rv type:rvt];
                    if (!e)
                        return NO;
                    [body appendFormat:@"            return %@;\n", e];
                    }
                else if (self.helperMode)
                    [body appendString:@"            return;\n"];
                else
                    [body appendString:@"            pc = 0xffffffffu; continue;\n"];
                break;
                }
            // After a divide by zero has raised the flag: this work item stops,
            // as at its end, so the barriers and the reduction still run.
            case XTIROpUnreachable:
                if (!self.usesDz || self.helperMode)
                    return NO;
                [body appendString:@"            pc = 0xffffffffu; continue;\n"];
                break;
            default:
                return NO;
            }
        [body appendString:@"        }\n"];
        }
    return !self.failed;
    }

// A helper the kernel calls: `static <ret> <name>(<params>)`, its body the
// same dispatch loop. Scalars only, in and out.
- (nullable NSString*)printHelper:(NSString*)name
    {
    self.def = [NSMutableDictionary dictionary];
    self.space = [NSMutableDictionary dictionary];
    self.bufferOf = [NSMutableDictionary dictionary];
    self.bufferFields = [NSMutableIndexSet indexSet];
    self.reductionFields = [NSMutableIndexSet indexSet];
    self.blockIndex = [NSMutableDictionary dictionary];
    if (![self analyse])
        return nil;
    NSMutableArray<NSString*>* params = [NSMutableArray array];
    for (NSUInteger k = 0; k + 1 < self.fn.paramTypes.count; k++)
        {
        NSString* t = scalarName(self.fn.paramTypes[k]);
        if (!t)
            return nil;
        [params addObject:[NSString stringWithFormat:@"%@ p%lu", t, (unsigned long)k]];
        }
    XTIRType* rt = self.fn.returnType;
    NSString* ret = (!rt || rt.kind == XTIRTypeKindVoid || rt.kind == XTIRTypeKindMemory) ? @"void" : scalarName(rt);
    if (!ret)
        return nil;
    NSMutableString* decls = [NSMutableString string];
    NSMutableString* body = [NSMutableString string];
    if (![self declarations:decls body:body])
        return nil;
    NSMutableString* out = [NSMutableString string];
    [out appendFormat:@"static %@ %@(%@)\n{\n", ret, name, [params componentsJoinedByString:@", "]];
    [out appendString:decls];
    NSString* structured = [self structuredBodyIndent:@"    "];
    if (structured)
        [out appendString:structured];
    else
        {
        [out appendString:@"    uint pc = 0;\n    while (pc != 0xffffffffu) {\n        switch (pc) {\n"];
        [out appendString:body];
        [out appendString:@"        default: pc = 0xffffffffu; continue;\n        }\n    }\n"];
        }
    if (![ret isEqualToString:@"void"])
        [out appendFormat:@"    return %@(0);\n", ret];
    [out appendString:@"}\n"];
    return out;
    }

// ── per-thread lane vectorisation ──────────────────────────────────────────
// Mirrors Lower.xc's laneDetect + mslLaneBody: the canonical reduce loop (one
// straight-line body that reads the item index and folds one u32 with +, no
// memory and no branches inside) runs two items per thread as uint2 lanes,
// summing the lanes at the end. Anything else prints scalar.

- (BOOL)isLaneOp:(XTIROpcode)op
    {
    switch (op)
        {
        case XTIROpConst: case XTIROpAdd: case XTIROpSub: case XTIROpMul:
        case XTIROpAnd: case XTIROpOr: case XTIROpXor: case XTIROpNot:
        case XTIROpShl: case XTIROpLShr: case XTIROpAShr:
            return YES;
        default:
            return NO;
        }
    }
// A value the body may use: one of the two phis, or defined by a body
// instruction. A use of anything else is not available in the lane scaffold.
- (BOOL)laneBody:(XTIRBlock*)body has:(XTIRValueId)v indPhi:(XTIRInsn*)indPhi redPhi:(XTIRInsn*)redPhi
    {
    if (v == indPhi.result.valueId || v == redPhi.result.valueId)
        return YES;
    for (XTIRInsn* ip in body.instructions)
        if (ip.result && ip.result.valueId == v)
            return YES;
    return NO;
    }
// The phi's incoming value from `blk` (match YES) or from the other
// predecessor (match NO); nil when it is not a plain value.
- (nullable XTIROperand*)phi:(XTIRInsn*)ph block:(XTIRBlock*)blk match:(BOOL)match
    {
    for (NSUInteger k = 0; k + 1 < ph.operands.count; k += 2)
        if ((ph.operands[k].blockRef == blk) == match)
            {
            XTIROperand* v = ph.operands[k + 1];
            return v.kind == XTIROperandKindUse ? v : nil;
            }
    return nil;
    }
// The ParChunk field a value loads, following one optional Trunc, else -1.
- (NSInteger)laneFieldVia:(XTIRValueId)v
    {
    XTIRInsn* d = self.def[@(v)];
    if (!d)
        return -1;
    if (d.opcode == XTIROpTrunc)
        {
        if (d.operands[0].kind != XTIROperandKindUse)
            return -1;
        d = self.def[@(d.operands[0].valueId)];
        if (!d)
            return -1;
        }
    if (d.opcode != XTIROpLoad || d.operands[0].kind != XTIROperandKindUse)
        return -1;
    return [self selfFieldOf:[XTIROperand useWithValueId:d.operands[0].valueId]];
    }
// Emit the body's kept instructions (all but the induction increment and the
// loop compare) at `w` lanes into `out`.
- (BOOL)laneEmit:(XTIRBlock*)body skipA:(XTIRValueId)skA skipB:(XTIRValueId)skB width:(NSUInteger)w into:(NSMutableString*)out
    {
    gLaneVecW = w;
    for (XTIRInsn* ip in body.instructions)
        {
        if (!ip.result || ip.result.valueId == skA || ip.result.valueId == skB)
            continue;
        [out appendString:@"    "];
        [out appendString:[self declOf:ip.result]];
        }
    for (XTIRInsn* ip in body.instructions)
        {
        if (ip.result && (ip.result.valueId == skA || ip.result.valueId == skB))
            continue;
        NSString* st = [self statement:ip];
        if (!st)
            {
            gLaneVecW = 0;
            return NO;
            }
        if (st.length)
            {
            [out appendString:@"            "];
            [out appendString:st];
            [out appendString:@"\n"];
            }
        }
    gLaneVecW = 0;
    return YES;
    }
- (nullable NSString*)laneBodyOf:(XTIRFunction*)f
    {
    XTIRBlock* body = nil;
    for (XTIRBlock* bb in f.blocks)
        {
        XTIRInsn* t = bb.terminator;
        if (!t || t.opcode != XTIROpCondBranch || t.operands.count < 3)
            continue;
        if (t.operands[1].blockRef == bb || t.operands[2].blockRef == bb)
            {
            body = bb;
            break;
            }
        }
    if (!body || body.phiNodes.count != 2)
        return nil;
    XTIRInsn* term = body.terminator;
    if (term.operands[1].blockRef != body)
        return nil;
    XTIROperand* condOp = term.operands[0];
    if (condOp.kind != XTIROperandKindUse)
        return nil;
    XTIRInsn* cmp = self.def[@(condOp.valueId)];
    if (!cmp || cmp.opcode != XTIROpICmp || cmp.predicate != XTIRICmpULT)
        return nil;
    XTIROperand* icA = cmp.operands[0];
    XTIROperand* icB = cmp.operands[1];
    if (icA.kind != XTIROperandKindUse || icB.kind != XTIROperandKindUse)
        return nil;
    XTIRValueId indNext = icA.valueId;
    XTIRValueId bound = icB.valueId;
    XTIRInsn* incr = self.def[@(indNext)];
    if (!incr || incr.opcode != XTIROpAdd)
        return nil;
    XTIROperand* a0 = incr.operands[0];
    XTIROperand* a1 = incr.operands[1];
    XTIRValueId indPhiVal = 0;
    if (a0.kind == XTIROperandKindUse && a1.kind == XTIROperandKindImmI && a1.intValue == 1)
        indPhiVal = a0.valueId;
    else if (a1.kind == XTIROperandKindUse && a0.kind == XTIROperandKindImmI && a0.intValue == 1)
        indPhiVal = a1.valueId;
    else
        return nil;
    XTIRInsn* p0 = body.phiNodes[0];
    XTIRInsn* p1 = body.phiNodes[1];
    XTIRInsn* indPhi; XTIRInsn* redPhi;
    if (p0.result.valueId == indPhiVal) { indPhi = p0; redPhi = p1; }
    else if (p1.result.valueId == indPhiVal) { indPhi = p1; redPhi = p0; }
    else return nil;
    if (indPhi.result.type.kind != XTIRTypeKindU32 || redPhi.result.type.kind != XTIRTypeKindU32)
        return nil;
    XTIROperand* indStart = [self phi:indPhi block:body match:NO];
    XTIROperand* redNextOp = [self phi:redPhi block:body match:YES];
    XTIROperand* redInit = [self phi:redPhi block:body match:NO];
    if (!indStart || [self laneFieldVia:indStart.valueId] != 1)
        return nil;
    if ([self laneFieldVia:bound] != 2)
        return nil;
    if (!redNextOp)
        return nil;
    XTIRValueId redNext = redNextOp.valueId;
    if (!redInit)
        return nil;
    NSInteger redFld = [self laneFieldVia:redInit.valueId];
    if (redFld < 0 || ![self.redOps[@(redFld)] isEqualToString:@"+"])
        return nil;
    for (XTIRInsn* ip in body.instructions)
        {
        if (ip.result && (ip.result.valueId == indNext || ip.result.valueId == cmp.result.valueId))
            continue;
        if (![self isLaneOp:ip.opcode])
            return nil;
        // Every input must be a lane value (a phi or a body result); a use of a
        // value defined outside the body (a captured loop-invariant loaded in
        // the preheader) cannot be vectorised here (bug: par_loop_capture).
        for (XTIROperand* o in ip.operands)
            if (o.kind == XTIROperandKindUse &&
                ![self laneBody:body has:o.valueId indPhi:indPhi redPhi:redPhi])
                return nil;
        }
    uint32_t redOff = self.objLayout.fields[(NSUInteger)redFld].byteOffset;
    NSString* indName = [self name:indPhi.result.valueId];
    NSString* accName = [self name:redPhi.result.valueId];
    NSString* nextName = [self name:redNext];
    NSMutableString* out = [NSMutableString string];
    [out appendString:@"    uint2 _vacc = uint2(0);\n"];
    [out appendString:@"    long _vb = lo;\n"];
    [out appendString:@"    for (; _vb + 1 < hi; _vb += 2) {\n"];
    [out appendFormat:@"        uint2 %@ = uint2(uint(_vb), uint(_vb + 1));\n", indName];
    [out appendFormat:@"        uint2 %@ = _vacc;\n", accName];
    if (![self laneEmit:body skipA:indNext skipB:cmp.result.valueId width:2 into:out])
        return nil;
    [out appendFormat:@"        _vacc = %@;\n    }\n", nextName];
    [out appendFormat:@"    uint _vtot = *(thread uint*)(st + %u) + _vacc.x + _vacc.y;\n", redOff];
    [out appendString:@"    if (_vb < hi) {\n"];
    [out appendFormat:@"        uint %@ = uint(_vb);\n", indName];
    [out appendFormat:@"        uint %@ = _vtot;\n", accName];
    if (![self laneEmit:body skipA:indNext skipB:cmp.result.valueId width:1 into:out])
        return nil;
    [out appendFormat:@"        _vtot = %@;\n    }\n", nextName];
    [out appendFormat:@"    *(thread uint*)(st + %u) = _vtot;\n", redOff];
    return out;
    }

// A finite float's exact C hex literal, as `0x1.99999ap-4f` (six fraction
// digits: all 24 bits, no rounding), `0x0.<6>p-126f` for a subnormal and
// `0x0p+0f` for zero; the sign first. Deterministic, as the port's too.
static NSString* mslHexFloat(uint32_t u)
    {
    NSString* sign = (u & 0x80000000u) ? @"-" : @"";
    uint32_t e = (u >> 23) & 0xff;
    uint32_t f = (u << 1) & 0xffffff;   // the 24-bit significand below its leading 1
    if (e == 0 && f == 0)
        return [NSString stringWithFormat:@"%@0x0p+0", sign];
    if (e == 0)
        return [NSString stringWithFormat:@"%@0x0.%06xp-126", sign, f];
    int ex = (int)e - 127;
    return [NSString stringWithFormat:@"%@0x1.%06xp%@%d", sign, f, ex >= 0 ? @"+" : @"", ex];
    }

// A read-only table's declaration: `constant <type> tbl_<ti>[<count>] = {...};`,
// its values from the symbol's static initialiser.
- (nullable NSString*)mslTableDecl:(NSUInteger)ti
    {
    XTIRLayout* l = nil;
    XTIRSymbol* g = [self tableSymbolNamed:self.tables[ti] layout:&l];
    if (!g || !l || !l.isArray)
        return nil;
    XTIRType* et = l.elementType;
    NSString* tn = scalarName(et);
    if (!tn || !parTableElem(et))
        return nil;
    uint32_t ew = et.byteWidth;
    NSMutableString* out = [NSMutableString stringWithFormat:@"constant %@ tbl_%lu[%llu] = {", tn,
                                                              (unsigned long)ti,
                                                              (unsigned long long)l.elementCount64];
    for (uint64_t k = 0; k < l.elementCount64; k++)
        {
        uint64_t bits = parTableBits(g, k, ew);
        NSString* lit = nil;
        switch (et.kind)
            {
            case XTIRTypeKindI8: lit = [NSString stringWithFormat:@"%d", (int)(int8_t)bits]; break;
            case XTIRTypeKindI16: lit = [NSString stringWithFormat:@"%d", (int)(int16_t)bits]; break;
            case XTIRTypeKindI32: lit = [NSString stringWithFormat:@"%d", (int)(int32_t)bits]; break;
            case XTIRTypeKindU8: lit = [NSString stringWithFormat:@"%u", (unsigned)(uint8_t)bits]; break;
            case XTIRTypeKindU16: lit = [NSString stringWithFormat:@"%u", (unsigned)(uint16_t)bits]; break;
            case XTIRTypeKindU32: lit = [NSString stringWithFormat:@"%uu", (unsigned)(uint32_t)bits]; break;
            case XTIRTypeKindI64:
                lit = bits == 0x8000000000000000ull ? @"(-9223372036854775807LL - 1LL)"
                                                    : [NSString stringWithFormat:@"%lldLL", (long long)(int64_t)bits];
                break;
            case XTIRTypeKindU64: lit = [NSString stringWithFormat:@"%lluULL", (unsigned long long)bits]; break;
            case XTIRTypeKindF32:
                {
                uint32_t u = (uint32_t)bits;
                if (((u >> 23) & 0xff) == 0xff)
                    return nil;   // infinity or NaN: no MSL literal; keep it on the CPU
                lit = [mslHexFloat(u) stringByAppendingString:@"f"];
                break;
                }
            default: return nil;
            }
        if (k)
            [out appendString:@", "];
        [out appendString:lit];
        }
    [out appendString:@"};\n"];
    return out;
    }

- (nullable NSString*)print
    {
    self.def = [NSMutableDictionary dictionary];
    self.space = [NSMutableDictionary dictionary];
    self.bufferOf = [NSMutableDictionary dictionary];
    self.bufferFields = [NSMutableIndexSet indexSet];
    self.reductionFields = [NSMutableIndexSet indexSet];
    self.blockIndex = [NSMutableDictionary dictionary];

    XTIRType* selfT = self.fn.paramTypes.count ? self.fn.paramTypes[0] : nil;
    self.objLayout = selfT.kind == XTIRTypeKindPtr ? selfT.pointeeType.layout : nil;
    // lo and hi are ParChunk's two i64 ivars, fields 1 and 2 (field 0 is the vtable).
    self.globals = [NSMutableArray array];
    self.globalOf = [NSMutableDictionary dictionary];
    self.tables = [NSMutableArray array];
    if (!self.objLayout || self.objLayout.fields.count < 3 ||
        self.objLayout.fields[1].type.kind != XTIRTypeKindI64 || self.objLayout.fields[2].type.kind != XTIRTypeKindI64)
        return nil;
    if (![self analyse])
        return nil;

    NSMutableString* decls = [NSMutableString string];
    NSMutableString* body = [NSMutableString string];
    self.helperText = [NSMutableArray array];
    self.helperNames = [NSMutableSet set];
    if (![self declarations:decls body:body])
        return nil;
    if (self.failed)
        return nil;
    // Two items per thread as uint2 lanes where the body allows it; the header
    // line, parameters and reduction tail below stay the same.
    NSString* laneBody = [self laneBodyOf:self.fn];

    // The header line the runtime reads, and the kernel's parameters.
    NSArray<XTIRLayoutField*>* fl = self.objLayout.fields;
    NSMutableString* meta = [NSMutableString stringWithFormat:@"// xcpar msl size=%u lo=%u hi=%u", self.objLayout.size,
                                                              fl[1].byteOffset, fl[2].byteOffset];
    NSMutableString* params = [NSMutableString stringWithString:
        @"constant uchar* args [[buffer(0)]], constant long* span [[buffer(1)]]"];
    __block NSUInteger slot = 2;
    __block BOOL bad = NO;
    [self.bufferFields enumerateIndexesUsingBlock:^(NSUInteger k, BOOL* stop) {
        NSString* et = scalarName(fl[k].type.pointeeType);
        if (!et)
            {
            bad = YES;
            *stop = YES;
            return;
            }
        [meta appendFormat:@" buf=%u:%lu:%u", fl[k].byteOffset, (unsigned long)(k - 3), fl[k].type.pointeeType.byteWidth];
        [params appendFormat:@", %@ %@* buf_%lu [[buffer(%lu)]]", [gParConstFields containsIndex:k] ? @"constant" : @"device",
                             et, (unsigned long)k, (unsigned long)slot++];
    }];
    for (NSUInteger gi = 0; gi < self.globals.count; gi++)
        {
        XTIRSymbol* g = [self.module symbolForName:self.globals[gi]];
        XTIRType* gt = g.globalType;
        XTIRType* et = gt.kind == XTIRTypeKindAgg ? gt.layout.fields.firstObject.type : gt;
        // An array of structs: the word it is held in (XTParWordStructs).
        if (XTParWordOf(et))
            et = XTParWordOf(et);
        NSString* en = scalarName(et);
        if (!en)
            return nil;
        [meta appendFormat:@" glob=%@:%u", self.globals[gi], et.byteWidth];
        [params appendFormat:@", device %@* glob_%lu [[buffer(%lu)]]", en, (unsigned long)gi, (unsigned long)slot++];
        }
    [meta appendString:[XTIRParMSL extraMeta]];
    NSMutableString* tail = [NSMutableString string];
    NSMutableString* dtail = [NSMutableString string];
    NSMutableString* shared = [NSMutableString string];
    __block BOOL devred = self.redOps != nil && self.reductionFields.count > 0;
    [self.reductionFields enumerateIndexesUsingBlock:^(NSUInteger k, BOOL* stop) {
        NSString* et = scalarName(fl[k].type);
        if (!et)
            {
            bad = YES;
            *stop = YES;
            return;
            }
        [meta appendFormat:@" red=%u:%u", fl[k].byteOffset, fl[k].type.byteWidth];
        [params appendFormat:@", device %@* red_%lu [[buffer(%lu)]]", et, (unsigned long)k, (unsigned long)slot++];
        [tail appendFormat:@"    red_%lu[tid] = *(thread %@*)(st + %u);\n", (unsigned long)k, et, fl[k].byteOffset];
        // On the device (bug 645): the workgroup's values through threadgroup
        // memory, combined in a fixed tree; thread 0 writes its one partial.
        NSString* rop = self.redOps[@(k)];
        BOOL isFloat = fl[k].type.kind == XTIRTypeKindF32 || fl[k].type.kind == XTIRTypeKindF64;
        NSString* comb = nil;
        if ([rop isEqualToString:@"min"] || [rop isEqualToString:@"max"])
            comb = [NSString stringWithFormat:@"%@(sh_%lu[lid], sh_%lu[lid + s])", rop, (unsigned long)k, (unsigned long)k];
        else if ([rop isEqualToString:@"+"] || [rop isEqualToString:@"*"] ||
                 (!isFloat && ([rop isEqualToString:@"&"] || [rop isEqualToString:@"|"] || [rop isEqualToString:@"^"])))
            comb = [NSString stringWithFormat:@"sh_%lu[lid] %@ sh_%lu[lid + s]", (unsigned long)k, rop, (unsigned long)k];
        if (!comb)
            devred = NO;
        else
            {
            [shared appendFormat:@"    threadgroup %@ sh_%lu[256];\n", et, (unsigned long)k];
            [dtail appendFormat:@"    sh_%lu[lid] = *(thread %@*)(st + %u);\n"
                                @"    threadgroup_barrier(mem_flags::mem_threadgroup);\n"
                                @"    for (uint s = 128; s > 0; s >>= 1) {\n"
                                @"        if (lid < s) sh_%lu[lid] = %@;\n"
                                @"        threadgroup_barrier(mem_flags::mem_threadgroup);\n"
                                @"    }\n"
                                @"    if (lid == 0) red_%lu[gid] = sh_%lu[0];\n",
                                (unsigned long)k, et, fl[k].byteOffset, (unsigned long)k, comb, (unsigned long)k,
                                (unsigned long)k];
            }
    }];
    if (bad)
        return nil;
    // The fixed order (#2118): an accuracy-goal block with a float + or *
    // reduction the device combines. One item a thread (the runtime's plan,
    // told by the header word `tree`), so each threadgroup of 256 is one
    // 256-item group of the range, combined by the tree above; par_fold then
    // takes the groups' partials 256 at a time, level by level. As the port.
    __block BOOL tree = NO;
    if (devred && !self.fast)
        [self.reductionFields enumerateIndexesUsingBlock:^(NSUInteger k, BOOL* stop) {
          NSString* rop = self.redOps[@(k)];
          if ((fl[k].type.kind == XTIRTypeKindF32 || fl[k].type.kind == XTIRTypeKindF64) &&
              ([rop isEqualToString:@"+"] || [rop isEqualToString:@"*"]))
              tree = YES;
        }];
    if (tree)
        laneBody = nil;

    // The array reductions (arrayCheck), each bound after the reductions'
    // partials as `arr_<k>`, which the GPU updates in place: `arr=<off>:
    // <bytes>:<1 a threadgroup copy | 0 atomics on the array>`. A threadgroup
    // copy starts as the operator's identity and is folded into the array
    // with one atomic per bin it changed. Mirrored in the port.
    BOOL tgAny = NO;
    NSMutableString* arrShared = [NSMutableString string];
    NSMutableString* arrInit = [NSMutableString string];
    NSMutableString* arrMerge = [NSMutableString string];
    for (NSUInteger k = 0; k < fl.count; k++)
        {
        if (![self.arrUsed containsIndex:k])
            continue;
        NSString* aw = gParArrWords[@(k)];
        NSString* et = scalarName(fl[k].type.pointeeType);
        if (!aw || !et)
            return nil;
        long long count = XTParArrElems(aw);
        BOOL tg = arrTg(aw);
        NSString* idv = [self arrIdentity:(NSInteger)k];
        NSString* atT = [self arrSigned:(NSInteger)k] ? @"atomic_int" : @"atomic_uint";
        NSString* vT = [self arrSigned:(NSInteger)k] ? @"int" : @"uint";
        [meta appendFormat:@" arr=%u:%lld:%u", fl[k].byteOffset, count * 4, tg ? 1u : 0u];
        [params appendFormat:@", device %@* arr_%lu [[buffer(%lu)]]", et, (unsigned long)k, (unsigned long)slot++];
        if (!tg)
            continue;
        tgAny = YES;
        [arrShared appendFormat:@"    threadgroup %@ ta_%lu[%lld];\n", atT, (unsigned long)k, count];
        [arrInit appendFormat:@"    for (uint q = lid; q < %lldu; q += lsz) atomic_store_explicit(&ta_%lu[q], %@, memory_order_relaxed);\n",
                              count, (unsigned long)k, idv];
        [arrMerge appendFormat:@"    for (uint q = lid; q < %lldu; q += lsz) {\n"
                               @"        %@ w = atomic_load_explicit(&ta_%lu[q], memory_order_relaxed);\n"
                               @"        if (w != %@) %@(device %@*)arr_%lu + q, w, memory_order_relaxed);\n    }\n",
                               count, vT, (unsigned long)k, idv, arrFnW(aw), atT, (unsigned long)k];
        }
    // The divide-by-zero flag word: the last buffer, so no other slot moves.
    // The host zeroes it, reads it after the dispatch, and stops the program
    // when an item raised it. As the port.
    if (self.usesDz)
        {
        [meta appendFormat:@" dz=%@", self.dzFile ?: @"?"];
        [meta appendString:[self dzList]];
        [params appendFormat:@", device uint* xflag [[buffer(%lu)]]", (unsigned long)slot++];
        }
    if (tgAny)
        {
        [arrInit appendString:@"    threadgroup_barrier(mem_flags::mem_threadgroup);\n"];
        [arrMerge insertString:@"    threadgroup_barrier(mem_flags::mem_threadgroup);\n" atIndex:0];
        }

    NSMutableString* out = [NSMutableString string];
    if (devred)
        // devlast: the module carries a fold kernel the host dispatches after
        // this one, so one partial comes back instead of nparts (bug 645).
        [meta appendString:tree ? @" devred devlast tree" : @" devred devlast"];
    // A speed-goal block's runtime compiles it with fast maths (MTLMathModeFast).
    if (self.fast)
        [meta appendString:@" fast"];
    [out appendFormat:@"%@\n", meta];
    [out appendString:@"#include <metal_stdlib>\nusing namespace metal;\n"];
    for (NSUInteger ti = 0; ti < self.tables.count; ti++)
        {
        NSString* decl = [self mslTableDecl:ti];
        if (!decl)
            {
            [self because:[NSString stringWithFormat:@"it uses the global %@", shownName(self.tables[ti])]];
            return nil;
            }
        [out appendString:decl];
        }
    for (NSString* h in self.helperText)
        [out appendString:h];
    if (devred)
        [out appendFormat:@"kernel void par_kernel(%@, uint tid [[thread_position_in_grid]], "
                          @"uint lid [[thread_position_in_threadgroup]], uint gid [[threadgroup_position_in_grid]]",
                          params];
    else if (tgAny)
        [out appendFormat:@"kernel void par_kernel(%@, uint tid [[thread_position_in_grid]], "
                          @"uint lid [[thread_position_in_threadgroup]]", params];
    else
        [out appendFormat:@"kernel void par_kernel(%@, uint tid [[thread_position_in_grid]]", params];
    if (tgAny)
        [out appendString:@", uint lsz [[threads_per_threadgroup]]"];
    [out appendString:@")\n{\n"];
    [out appendString:shared];
    [out appendString:arrShared];
    [out appendFormat:@"    thread uchar st[%u];\n", self.objLayout.size];
    [out appendFormat:@"    for (uint q = 0; q < %uu; q++) st[q] = args[q];\n", self.objLayout.size];
    [out appendString:@"    long lo = span[0] + long(tid) * span[2];\n"];
    [out appendString:@"    long hi = min(lo + span[2], span[1]);\n"];
    [out appendFormat:@"    *(thread long*)(st + %u) = lo;\n    *(thread long*)(st + %u) = hi;\n",
                      fl[1].byteOffset, fl[2].byteOffset];
    [out appendString:arrInit];
    // A thread's first divide by zero alone lowers a flag word: its range runs
    // in item order, so that one is its range's first (#1926). As the port.
    if (self.usesDz)
        [out appendString:@"    bool dzhit = false;\n"];
    if (laneBody)
        [out appendString:laneBody];
    else
        {
        [out appendString:decls];
        NSString* structured = [self structuredBodyIndent:@"        "];
        if (structured)
            {
            [out appendString:@"    if (lo < hi) do {\n"];
            [out appendString:structured];
            [out appendString:@"    } while (false);\n"];
            }
        else
            {
            [out appendString:@"    uint pc = 0;\n    while (lo < hi && pc != 0xffffffffu) {\n        switch (pc) {\n"];
            [out appendString:body];
            [out appendString:@"        default: pc = 0xffffffffu; continue;\n        }\n    }\n"];
            }
        }
    [out appendString:arrMerge];
    if (devred)
        // Every thread reaches every barrier: one past the range holds its
        // reductions' starting values, which leave the result unchanged.
        [out appendString:dtail];
    else
        {
        [out appendString:@"    if (lo >= span[1]) return;\n"];
        [out appendString:tail];
        }
    [out appendString:@"}\n"];
    // A device-side fold (bug 645), the same shape as the Vulkan path's second
    // entry point: one workgroup of 256 reads the workgroups' partials, each
    // lane accumulating the strided ones from the identity the block object
    // holds, then the same tree the kernel runs, leaving the result in slot 0.
    // The host dispatches it after the kernel with a buffer barrier between, so
    // the dispatch boundary is the synchronisation — the cross-workgroup
    // counter Vulkan first tried is not dependable on these drivers either.
    if (devred)
        {
        [out appendFormat:@"kernel void par_fold(%@, uint lid [[thread_position_in_threadgroup]])\n{\n",
                          params];
        [out appendString:shared];
        [out appendString:@"    long nparts = span[3];\n"];
        [self.reductionFields enumerateIndexesUsingBlock:^(NSUInteger k, BOOL* stop) {
            NSString* et = scalarName(fl[k].type);
            NSString* rop = self.redOps[@(k)];
            BOOL isF = fl[k].type.kind == XTIRTypeKindF32 || fl[k].type.kind == XTIRTypeKindF64;
            NSString* cmb = nil;
            NSString* accop = nil;
            if ([rop isEqualToString:@"min"] || [rop isEqualToString:@"max"])
                {
                cmb = [NSString stringWithFormat:@"%@(sh_%lu[lid], sh_%lu[lid + s])",
                       rop, (unsigned long)k, (unsigned long)k];
                accop = [NSString stringWithFormat:@"%@(acc_%lu, red_%lu[j])",
                         rop, (unsigned long)k, (unsigned long)k];
                }
            else if ([rop isEqualToString:@"+"] || [rop isEqualToString:@"*"] ||
                     (!isF && ([rop isEqualToString:@"&"] || [rop isEqualToString:@"|"] || [rop isEqualToString:@"^"])))
                {
                cmb = [NSString stringWithFormat:@"sh_%lu[lid] %@ sh_%lu[lid + s]",
                       (unsigned long)k, rop, (unsigned long)k];
                accop = [NSString stringWithFormat:@"acc_%lu %@ red_%lu[j]",
                         (unsigned long)k, rop, (unsigned long)k];
                }
            if (!accop)
                return;
            // The fixed order: level by level, each 256 partials (the missing
            // ones the starting value, the identity) by the tree into slot b,
            // until one is left in slot 0. Slot b is written after the block
            // that holds it was read, and read only at the next level.
            if (tree)
                {
                [out appendFormat:@"    {\n"
                                  @"    %@ idv_%lu = *(constant %@*)(args + %u);\n"
                                  @"    for (long n = nparts; n > 1; n = (n + 255) / 256) {\n"
                                  @"        long m = (n + 255) / 256;\n"
                                  @"        for (long b = 0; b < m; b++) {\n"
                                  @"            long j = b * 256 + (long)lid;\n"
                                  @"            sh_%lu[lid] = j < n ? red_%lu[j] : idv_%lu;\n"
                                  @"            threadgroup_barrier(mem_flags::mem_threadgroup | mem_flags::mem_device);\n"
                                  @"            for (uint s = 128; s > 0; s >>= 1) {\n"
                                  @"                if (lid < s) sh_%lu[lid] = %@;\n"
                                  @"                threadgroup_barrier(mem_flags::mem_threadgroup);\n"
                                  @"            }\n"
                                  @"            if (lid == 0) red_%lu[b] = sh_%lu[0];\n"
                                  @"            threadgroup_barrier(mem_flags::mem_threadgroup | mem_flags::mem_device);\n"
                                  @"        }\n"
                                  @"    }\n"
                                  @"    }\n",
                                  et, (unsigned long)k, et, fl[k].byteOffset,
                                  (unsigned long)k, (unsigned long)k, (unsigned long)k,
                                  (unsigned long)k, cmb, (unsigned long)k, (unsigned long)k];
                return;
                }
            [out appendFormat:@"    %@ acc_%lu = *(constant %@*)(args + %u);\n"
                              @"    for (long j = (long)lid; j < nparts; j += 256) acc_%lu = %@;\n"
                              @"    sh_%lu[lid] = acc_%lu;\n"
                              @"    threadgroup_barrier(mem_flags::mem_threadgroup);\n"
                              @"    for (uint s = 128; s > 0; s >>= 1) {\n"
                              @"        if (lid < s) sh_%lu[lid] = %@;\n"
                              @"        threadgroup_barrier(mem_flags::mem_threadgroup);\n"
                              @"    }\n"
                              @"    if (lid == 0) red_%lu[0] = sh_%lu[0];\n",
                              et, (unsigned long)k, et, fl[k].byteOffset,
                              (unsigned long)k, accop,
                              (unsigned long)k, (unsigned long)k,
                              (unsigned long)k, cmb, (unsigned long)k, (unsigned long)k];
        }];
        [out appendString:@"}\n"];
        }
    return out;
    }

@end
