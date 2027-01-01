#import "XTIRParMSL_Private.h"
#import "XTIRParCheck.h"
#import "XTIROpcode.h"
#import "XTIRSymbol.h"
#import "XTIRSupport.h"

// A `par` block's kernel as PTX, for NVIDIA GPUs (par-blocks.md §6): the same
// kernel and the same header line as the Metal printer, from the same
// analysis. PTX takes arbitrary branches, so the CFG is printed as it is:
// every block a label, every phi a parallel move on each edge into it. SSA
// values are virtual registers; the block object's copy is a .local array.
// The driver compiles the text at run time (cuModuleLoadData), so a program
// needs no CUDA toolkit.
//
// Precise maths only: PTX has no precise sin, cos, exp, log or pow, so a block
// that calls one stays on the CPU (nil). 8- and 16-bit values live in 32-bit
// registers in one form: a signed one sign-extended, an unsigned one
// zero-extended, so a 32-bit compare of two of them is exact. Arithmetic on
// them is not printed (nil) in this first cut.

static NSString* ptxRegType(XTIRType* t)
    {
    switch (t.kind)
        {
        case XTIRTypeKindI8: case XTIRTypeKindU8: case XTIRTypeKindI16: case XTIRTypeKindU16:
        case XTIRTypeKindI32: case XTIRTypeKindU32:
            return @".b32";
        case XTIRTypeKindI64: case XTIRTypeKindU64: case XTIRTypeKindPtr:
            return @".b64";
        case XTIRTypeKindF32: return @".f32";
        case XTIRTypeKindF64: return @".f64";
        case XTIRTypeKindBool: return @".pred";
        default: return nil;
        }
    }

static BOOL ptxNarrow(XTIRType* t)
    {
    return t.kind == XTIRTypeKindI8 || t.kind == XTIRTypeKindU8 || t.kind == XTIRTypeKindI16 ||
           t.kind == XTIRTypeKindU16;
    }

static BOOL ptxSigned(XTIRType* t)
    {
    return t.kind == XTIRTypeKindI8 || t.kind == XTIRTypeKindI16 || t.kind == XTIRTypeKindI32 ||
           t.kind == XTIRTypeKindI64;
    }

// An array reduction's array fits a workgroup copy in shared memory: at most
// 16 KB of 32-bit elements, as on Metal (#143).
static BOOL ptxArrTg(NSString* w)
    {
    return w.length > 2 && XTParArrElems(w) * 4 <= 16384;
    }

static BOOL ptxWide(XTIRType* t)
    {
    return t.kind == XTIRTypeKindI64 || t.kind == XTIRTypeKindU64 || t.kind == XTIRTypeKindPtr;
    }

// The arithmetic suffix for an integer or float type: s32 u32 s64 u64 f32 f64.
static NSString* ptxArith(XTIRType* t)
    {
    switch (t.kind)
        {
        case XTIRTypeKindI32: return @"s32";
        case XTIRTypeKindU32: return @"u32";
        case XTIRTypeKindI64: return @"s64";
        case XTIRTypeKindU64: case XTIRTypeKindPtr: return @"u64";
        case XTIRTypeKindF32: return @"f32";
        case XTIRTypeKindF64: return @"f64";
        default: return nil;
        }
    }

// A float constant in t's PTX literal form: 0fXXXXXXXX (f32, the double
// rounded to float) or 0dXXXXXXXXXXXXXXXX (f64). As the port.
static NSString* ptxFloatLit(XTIRType* t, double d)
    {
    if (t && t.kind == XTIRTypeKindF64)
        {
        uint64_t raw;
        memcpy(&raw, &d, sizeof raw);
        return [NSString stringWithFormat:@"0d%016llX", (unsigned long long)raw];
        }
    float f = (float)d;
    uint32_t bits;
    memcpy(&bits, &f, sizeof bits);
    return [NSString stringWithFormat:@"0f%08X", bits];
    }

// A load or store's width suffix for a memory value of type t.
// One step of a device-side reduction (bug 645): d = a <op> b in t's PTX
// spelling, or nil for an operator t cannot take (a bitwise one on a float).
// A float is combined exactly rounded (.rn) whatever the block's goal: the
// tree's order is fixed, so the result is the same run to run.
static BOOL ptxIdentStart(unichar c)
    {
    return (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || c == '_';
    }

static BOOL ptxIdentChar(unichar c)
    {
    return ptxIdentStart(c) || (c >= '0' && c <= '9');
    }

/****************************************************************************\
|* A printed helper (`.func … { … }`) as a block inside the caller (bug 645):
|* every register it declares and every label it defines gets the prefix
|* h<serial>_, each `ld.param %aK, [pK]` becomes a mov from argument K, and a
|* `st.param [rv], X; ret;` becomes a mov to the result and a branch past the
|* end. A plain scan, not a regex, so the port's copy can match it exactly.
\****************************************************************************/
static NSString* ptxInline(NSString* text, NSUInteger serial, NSArray<NSString*>* args, NSString* _Nullable result)
    {
    NSString* pre = [NSString stringWithFormat:@"h%lu_", (unsigned long)serial];
    NSArray<NSString*>* lines = [text componentsSeparatedByString:@"\n"];
    NSMutableSet<NSString*>* regs = [NSMutableSet set];
    NSMutableSet<NSString*>* labels = [NSMutableSet set];
    for (NSString* ln in lines)
        {
        if ([ln hasPrefix:@"\t.reg "])
            {
            // `\t.reg .T %a, %b;`: the names after the type.
            NSUInteger at = 6;
            while (at < ln.length && [ln characterAtIndex:at] != ' ')
                at++;
            for (NSString* part in [[ln substringFromIndex:at] componentsSeparatedByString:@","])
                {
                NSString* nm = [[part stringByReplacingOccurrencesOfString:@";" withString:@""]
                    stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
                if ([nm hasPrefix:@"%"])
                    [regs addObject:[nm substringFromIndex:1]];
                }
            }
        else if (ln.length > 1 && [ln hasSuffix:@":"] && ptxIdentStart([ln characterAtIndex:0]))
            [labels addObject:[ln substringToIndex:ln.length - 1]];
        }
    // Every identifier in a line: a declared register after `%`, or a label.
    NSString* (^rename)(NSString*) = ^NSString*(NSString* ln) {
        NSMutableString* o = [NSMutableString string];
        NSUInteger i = 0;
        while (i < ln.length)
            {
            unichar c = [ln characterAtIndex:i];
            BOOL afterDot = i > 0 && [ln characterAtIndex:i - 1] == '.';
            if (c == '%' && i + 1 < ln.length && ptxIdentStart([ln characterAtIndex:i + 1]))
                {
                NSUInteger e = i + 1;
                while (e < ln.length && ptxIdentChar([ln characterAtIndex:e]))
                    e++;
                NSString* nm = [ln substringWithRange:NSMakeRange(i + 1, e - i - 1)];
                [o appendString:@"%"];
                if ([regs containsObject:nm])
                    [o appendString:pre];
                [o appendString:nm];
                i = e;
                }
            else if (ptxIdentStart(c) && !afterDot && (i == 0 || !ptxIdentChar([ln characterAtIndex:i - 1])))
                {
                NSUInteger e = i;
                while (e < ln.length && ptxIdentChar([ln characterAtIndex:e]))
                    e++;
                NSString* nm = [ln substringWithRange:NSMakeRange(i, e - i)];
                if ([labels containsObject:nm])
                    [o appendString:pre];
                [o appendString:nm];
                i = e;
                }
            else
                {
                [o appendFormat:@"%C", c];
                i++;
                }
            }
        return o;
    };
    NSMutableString* out = [NSMutableString stringWithString:@"\t{\n"];
    for (NSUInteger li = 0; li < lines.count; li++)
        {
        NSString* ln = lines[li];
        if (ln.length == 0 || [ln hasPrefix:@".func "] || [ln isEqualToString:@"{"] || [ln isEqualToString:@"}"])
            continue;
        if ([ln hasPrefix:@"\tld.param"] && [ln rangeOfString:@", [p"].location != NSNotFound)
            {
            // `\tld.param.T %aK, [pK];`
            NSRange sp = [ln rangeOfString:@" "];
            NSString* ty = [ln substringWithRange:NSMakeRange(9, sp.location - 9)];
            NSRange lb = [ln rangeOfString:@"[p"];
            NSUInteger k = (NSUInteger)[[ln substringFromIndex:lb.location + 2] integerValue];
            NSString* dst = [ln substringWithRange:NSMakeRange(sp.location + 1, lb.location - 2 - sp.location - 1)];
            [out appendFormat:@"\tmov%@ %@, %@;\n", ty, rename(dst), k < args.count ? args[k] : @"0"];
            continue;
            }
        if ([ln hasPrefix:@"\tst.param"] && [ln rangeOfString:@"[rv], "].location != NSNotFound)
            {
            // `\tst.param.T [rv], X;`
            NSRange sp = [ln rangeOfString:@" "];
            NSString* ty = [ln substringWithRange:NSMakeRange(9, sp.location - 9)];
            NSRange rv = [ln rangeOfString:@"[rv], "];
            NSString* val = [ln substringWithRange:NSMakeRange(rv.location + 6, ln.length - rv.location - 7)];
            if (result)
                [out appendFormat:@"\tmov%@ %@, %@;\n", ty, result, rename(val)];
            continue;
            }
        if ([ln isEqualToString:@"\tret;"])
            {
            [out appendFormat:@"\tbra.uni %@END;\n", pre];
            continue;
            }
        [out appendString:rename(ln)];
        [out appendString:@"\n"];
        }
    [out appendFormat:@"%@END:\n\t}\n", pre];
    return out;
    }

/****************************************************************************\
|* The register a field of type `t` lives in, as `.reg` wants it, and the mov
|* that copies one: nil for a width this pass leaves alone.
\****************************************************************************/
static NSString* ptxFieldReg(NSString* t)
    {
    if ([t isEqualToString:@"u64"] || [t isEqualToString:@"s64"] || [t isEqualToString:@"b64"])
        return @"b64";
    if ([t isEqualToString:@"u32"] || [t isEqualToString:@"s32"] || [t isEqualToString:@"b32"])
        return @"b32";
    if ([t isEqualToString:@"f32"] || [t isEqualToString:@"f64"])
        return t;
    return nil;
    }

// "[A]" in a load or store: the offset into the block object it names, or -1.
static NSInteger ptxFieldAt(NSString* a, NSDictionary<NSString*, NSNumber*>* addr)
    {
    if (addr[a])
        return addr[a].integerValue;
    if ([a hasPrefix:@"%stp+"])
        return [a substringFromIndex:5].integerValue;
    if ([a isEqualToString:@"%stp"])
        return 0;
    return -1;
    }

/****************************************************************************\
|* The block object's fields in registers (bug 645). The kernel copies the
|* object into a .local array and reads and writes its fields there: memory
|* traffic per item, and a stack frame per thread. When every use of that copy
|* is a load or store of a field at a constant offset, each field becomes a
|* register loaded once from the by-value parameter, the copy goes, and each
|* load or store becomes a mov. Anything else and the kernel is left as it is.
|* A scan of the printed text, as ptxInline, so the port's copy can match it.
\****************************************************************************/
static NSString* ptxScalarReplace(NSString* text)
    {
    NSArray<NSString*>* lines = [text componentsSeparatedByString:@"\n"];
    // `\tadd.u64 %vN, %stp, C;`: the addresses of fields.
    NSMutableDictionary<NSString*, NSNumber*>* addr = [NSMutableDictionary dictionary];
    for (NSString* ln in lines)
        if ([ln hasPrefix:@"\tadd.u64 %v"] && [ln hasSuffix:@";"])
            {
            NSRange c = [ln rangeOfString:@", %stp, "];
            if (c.location != NSNotFound)
                addr[[ln substringWithRange:NSMakeRange(9, c.location - 9)]] =
                    @([ln substringWithRange:NSMakeRange(c.location + 8, ln.length - c.location - 9)].integerValue);
            }
    // Each field's type; the copy of the object (`ld.param` from args, then
    // `st.local` to the same offset) is not a use.
    NSMutableDictionary<NSNumber*, NSString*>* type = [NSMutableDictionary dictionary];
    NSMutableSet<NSNumber*>* stored = [NSMutableSet set];
    NSMutableIndexSet* copyLines = [NSMutableIndexSet indexSet];
    NSMutableIndexSet* defLines = [NSMutableIndexSet indexSet];
    NSUInteger uses = 0;
    for (NSUInteger i = 0; i < lines.count; i++)
        {
        NSString* ln = lines[i];
        if ([ln hasPrefix:@"\tld.param."] && [ln rangeOfString:@", [args+"].location != NSNotFound && i + 1 < lines.count &&
            [lines[i + 1] hasPrefix:@"\tst.local."])
            {
            [copyLines addIndex:i];
            [copyLines addIndex:i + 1];
            i++;
            continue;
            }
        if ([ln hasPrefix:@"\tadd.u64 %v"] && [ln rangeOfString:@", %stp, "].location != NSNotFound)
            {
            [defLines addIndex:i];
            continue;
            }
        BOOL ld = [ln hasPrefix:@"\tld.local."], st = [ln hasPrefix:@"\tst.local."];
        if (!ld && !st)
            continue;
        NSRange sp = [ln rangeOfString:@" "];
        // No space after the type: not a form this pass knows (#333).
        if (sp.location == NSNotFound || sp.location < 10)
            return text;
        NSString* t = [ln substringWithRange:NSMakeRange(10, sp.location - 10)];
        NSRange lb = [ln rangeOfString:@"["], rb = [ln rangeOfString:@"]"];
        if (lb.location == NSNotFound || rb.location == NSNotFound || !ptxFieldReg(t))
            return text;
        NSInteger off = ptxFieldAt([ln substringWithRange:NSMakeRange(lb.location + 1, rb.location - lb.location - 1)], addr);
        if (off < 0)
            return text;
        if (type[@(off)] && ![type[@(off)] isEqualToString:t])
            return text;
        type[@(off)] = t;
        if (st)
            [stored addObject:@(off)];
        uses++;
        }
    // Every mention of %stp and of each field address must be one of those.
    NSUInteger stpSeen = 0, addrSeen = 0;
    for (NSUInteger i = 0; i < lines.count; i++)
        {
        NSString* ln = lines[i];
        // A declaration is not a use.
        if ([copyLines containsIndex:i] || [ln hasPrefix:@"\t.reg "] || [ln isEqualToString:@"\tmov.u64 %stp, st;"])
            continue;
        if ([ln rangeOfString:@"%stp"].location != NSNotFound)
            stpSeen++;
        for (NSString* a in addr)
            {
            NSRange r = [ln rangeOfString:a];
            while (r.location != NSNotFound)
                {
                NSUInteger e = r.location + r.length;
                if (e >= ln.length || !ptxIdentChar([ln characterAtIndex:e]))
                    addrSeen++;
                r = [ln rangeOfString:a options:0 range:NSMakeRange(e, ln.length - e)];
                }
            }
        }
    // stpSeen: each definition and each direct [%stp+C] access; addrSeen:
    // each definition and each access through it.
    NSUInteger direct = 0, through = 0;
    for (NSString* ln in lines)
        if ([ln hasPrefix:@"\tld.local."] || [ln hasPrefix:@"\tst.local."])
            {
            if ([ln rangeOfString:@"[%stp"].location != NSNotFound)
                direct++;
            else
                through++;
            }
    direct -= copyLines.count / 2;
    if (stpSeen != defLines.count + direct || addrSeen != defLines.count + through || uses != direct + through)
        return text;
    // Only a field the kernel writes (the range, the reductions) lives in a
    // register for the whole kernel; one it only reads is loaded from the
    // parameter at each use, which holds no register (a register per field
    // made nbody slower).
    NSMutableArray<NSNumber*>* offs = [NSMutableArray array];
    for (NSNumber* o in [type.allKeys sortedArrayUsingSelector:@selector(compare:)])
        if ([stored containsObject:o])
            [offs addObject:o];
    NSMutableString* out = [NSMutableString string];
    for (NSUInteger i = 0; i < lines.count; i++)
        {
        NSString* ln = lines[i];
        if ([copyLines containsIndex:i] || [defLines containsIndex:i])
            continue;
        if ([ln hasPrefix:@"\t.local .align 8 .b8 st["])
            {
            for (NSNumber* o in offs)
                [out appendFormat:@"\t.reg .%@ %%fd%@;\n", ptxFieldReg(type[o]), o];
            continue;
            }
        if ([ln isEqualToString:@"\tmov.u64 %stp, st;"])
            {
            for (NSNumber* o in offs)
                [out appendFormat:@"\tld.param.%@ %%fd%@, [args+%@];\n", type[o], o, o];
            continue;
            }
        BOOL ld = [ln hasPrefix:@"\tld.local."], st = [ln hasPrefix:@"\tst.local."];
        if (ld || st)
            {
            NSRange sp = [ln rangeOfString:@" "];
            NSString* t = [ln substringWithRange:NSMakeRange(10, sp.location - 10)];
            NSRange lb = [ln rangeOfString:@"["], rb = [ln rangeOfString:@"]"];
            NSInteger off = ptxFieldAt([ln substringWithRange:NSMakeRange(lb.location + 1, rb.location - lb.location - 1)], addr);
            NSString* mt = ptxFieldReg(t);
            if (ld)
                {
                // `\tld.local.T R, [A];`
                NSString* r = [ln substringWithRange:NSMakeRange(sp.location + 1, lb.location - 2 - sp.location - 1)];
                if ([stored containsObject:@(off)])
                    [out appendFormat:@"\tmov.%@ %@, %%fd%ld;\n", mt, r, (long)off];
                else
                    [out appendFormat:@"\tld.param.%@ %@, [args+%ld];\n", t, r, (long)off];
                }
            else
                {
                // `\tst.local.T [A], R;`
                NSString* r = [ln substringWithRange:NSMakeRange(rb.location + 3, ln.length - rb.location - 4)];
                [out appendFormat:@"\tmov.%@ %%fd%ld, %@;\n", mt, (long)off, r];
                }
            continue;
            }
        [out appendString:ln];
        if (i + 1 < lines.count)
            [out appendString:@"\n"];
        }
    return out;
    }

static NSString* ptxRedStep(NSString* op, XTIRType* t, NSString* d, NSString* a, NSString* b)
    {
    BOOL f = t.kind == XTIRTypeKindF32 || t.kind == XTIRTypeKindF64;
    BOOL w = t.kind == XTIRTypeKindI64 || t.kind == XTIRTypeKindU64 || t.kind == XTIRTypeKindF64;
    NSString* bits = w ? @"64" : @"32";
    NSString* ft = t.kind == XTIRTypeKindF64 ? @"f64" : @"f32";
    NSString* it = [NSString stringWithFormat:@"%@%@", (t.kind == XTIRTypeKindI8 || t.kind == XTIRTypeKindI16 ||
                                                         t.kind == XTIRTypeKindI32 || t.kind == XTIRTypeKindI64) ? @"s" : @"u", bits];
    NSString* ins = nil;
    if ([op isEqualToString:@"+"])
        ins = f ? [NSString stringWithFormat:@"add.rn.%@", ft] : [NSString stringWithFormat:@"add.s%@", bits];
    else if ([op isEqualToString:@"*"])
        ins = f ? [NSString stringWithFormat:@"mul.rn.%@", ft] : [NSString stringWithFormat:@"mul.lo.s%@", bits];
    else if ([op isEqualToString:@"&"] && !f)
        ins = [NSString stringWithFormat:@"and.b%@", bits];
    else if ([op isEqualToString:@"|"] && !f)
        ins = [NSString stringWithFormat:@"or.b%@", bits];
    else if ([op isEqualToString:@"^"] && !f)
        ins = [NSString stringWithFormat:@"xor.b%@", bits];
    else if ([op isEqualToString:@"min"])
        ins = f ? [NSString stringWithFormat:@"min.%@", ft] : [NSString stringWithFormat:@"min.%@", it];
    else if ([op isEqualToString:@"max"])
        ins = f ? [NSString stringWithFormat:@"max.%@", ft] : [NSString stringWithFormat:@"max.%@", it];
    if (!ins)
        return nil;
    return [NSString stringWithFormat:@"\t%@ %@, %@, %@;\n", ins, d, a, b];
    }

// A global's name as it is shown in the par-gpu warning.
static NSString* ptxShownName(NSString* irName)
    {
    NSRange r = [irName rangeOfString:@"__"];
    NSString* s = (r.location != NSNotFound && r.location > 0) ? [irName substringToIndex:r.location] : irName;
    return [s stringByReplacingOccurrencesOfString:@"$" withString:@"."];
    }

static NSString* ptxMem(XTIRType* t)
    {
    switch (t.kind)
        {
        case XTIRTypeKindI8: return @"s8";
        case XTIRTypeKindU8: case XTIRTypeKindBool: return @"u8";
        case XTIRTypeKindI16: return @"s16";
        case XTIRTypeKindU16: return @"u16";
        case XTIRTypeKindI32: case XTIRTypeKindU32: return @"u32";
        case XTIRTypeKindI64: case XTIRTypeKindU64: case XTIRTypeKindPtr: return @"u64";
        case XTIRTypeKindF32: return @"f32";
        case XTIRTypeKindF64: return @"f64";
        default: return nil;
        }
    }

// A read-only table's declaration: `.global .align <w> .<type> tbl_<ti>[<count>]
// = { ... };` at module scope, its values from the symbol's static initialiser.
static NSString* ptxTableDecl(XTIRSymbol* g, XTIRLayout* l, NSUInteger ti)
    {
    XTIRType* et = l.elementType;
    NSString* m = ptxMem(et);
    if (!m || !parTableElem(et))
        return nil;
    uint32_t ew = et.byteWidth;
    // Device memory, not `.const`: a warp indexing a constant-bank table
    // divergently serialises on it (16x slower for 256 entries, #2161).
    NSMutableString* out = [NSMutableString stringWithFormat:@".global .align %u .%@ tbl_%lu[%llu] = {", ew, m,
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
            case XTIRTypeKindU8: lit = [NSString stringWithFormat:@"%u", (unsigned)(uint8_t)bits]; break;
            case XTIRTypeKindU16: lit = [NSString stringWithFormat:@"%u", (unsigned)(uint16_t)bits]; break;
            case XTIRTypeKindI32: case XTIRTypeKindU32:
                lit = [NSString stringWithFormat:@"0x%08X", (unsigned)(uint32_t)bits]; break;
            case XTIRTypeKindI64: case XTIRTypeKindU64:
                lit = [NSString stringWithFormat:@"0x%016llX", (unsigned long long)bits]; break;
            case XTIRTypeKindF32:
                lit = [NSString stringWithFormat:@"0f%08X", (unsigned)(uint32_t)bits]; break;
            default: return nil;
            }
        if (k)
            [out appendString:@", "];
        [out appendString:lit];
        }
    [out appendString:@"};\n"];
    return out;
    }

// A constant of type t in its register form: a narrow one extended by its own
// signedness.
static long long ptxNarrowValue(XTIRType* t, long long v)
    {
    if (t.kind == XTIRTypeKindI8)
        return (long long)(int8_t)v;
    if (t.kind == XTIRTypeKindU8)
        return (long long)(uint8_t)v;
    if (t.kind == XTIRTypeKindI16)
        return (long long)(int16_t)v;
    if (t.kind == XTIRTypeKindU16)
        return (long long)(uint16_t)v;
    return v;
    }

// A float converted to a narrow integer: cvt.rzi saturated it to the 32-bit
// range (NaN 0), and LANGUAGE-SPEC 3.1 saturates it to the narrow one. As the
// port.
static NSString* ptxNarrowSat(XTIRType* t, NSString* r)
    {
    switch (t.kind)
        {
        case XTIRTypeKindU8: return [NSString stringWithFormat:@"\tmin.u32 %@, %@, 255;\n", r, r];
        case XTIRTypeKindU16: return [NSString stringWithFormat:@"\tmin.u32 %@, %@, 65535;\n", r, r];
        case XTIRTypeKindI8: return [NSString stringWithFormat:@"\tmax.s32 %@, %@, -128;\n\tmin.s32 %@, %@, 127;\n", r, r, r, r];
        case XTIRTypeKindI16: return [NSString stringWithFormat:@"\tmax.s32 %@, %@, -32768;\n\tmin.s32 %@, %@, 32767;\n", r, r, r, r];
        default: return @"";
        }
    }

// The line that puts a narrow result in r back in its register form.
static NSString* ptxNarrowFix(XTIRType* t, NSString* r)
    {
    switch (t.kind)
        {
        case XTIRTypeKindU8: return [NSString stringWithFormat:@"\tand.b32 %@, %@, 255;\n", r, r];
        case XTIRTypeKindU16: return [NSString stringWithFormat:@"\tand.b32 %@, %@, 65535;\n", r, r];
        case XTIRTypeKindI8: return [NSString stringWithFormat:@"\tbfe.s32 %@, %@, 0, 8;\n", r, r];
        case XTIRTypeKindI16: return [NSString stringWithFormat:@"\tbfe.s32 %@, %@, 0, 16;\n", r, r];
        default: return @"";
        }
    }

@interface XTIRParPTXState : NSObject
@property(nonatomic) NSMutableString* out;
@property(nonatomic) NSUInteger edgeLabels;
@end
@implementation XTIRParPTXState
@end

@implementation XTIRParMSL (PTX)

+ (nullable NSString*)ptxForKernel:(XTIRFunction*)run module:(XTIRModule*)module fast:(BOOL)fast
                                why:(NSString* _Nullable* _Nullable)why
    {
    return [self ptxForKernel:run module:module fast:fast redOps:nil why:why];
    }

+ (nullable NSString*)ptxForKernel:(XTIRFunction*)run module:(XTIRModule*)module fast:(BOOL)fast
                             redOps:(nullable NSDictionary<NSNumber*, NSString*>*)redOps
                                why:(NSString* _Nullable* _Nullable)why
    {
    XTIRParMSL* p = [XTIRParMSL new];
    p.redOps = redOps;
    p.module = module;
    p.fn = run;
    p.fast = fast;
    p.allowF64Locals = YES;
    p.helperText = [NSMutableArray array];
    p.helperNames = [NSMutableSet set];
    p.helperBodies = [NSMutableDictionary dictionary];
    p.helperCalled = [NSMutableSet set];
    p.inlineSerial = [NSMutableArray arrayWithObject:@0];
    NSString* out = [p ptxKernel];
    if (!out && why)
        *why = p.why;
    return out;
    }

- (NSString*)ptxReg:(XTIRValueId)v
    {
    if (self.helperMode && v + 1 < self.fn.paramTypes.count)
        return [NSString stringWithFormat:@"%%a%llu", (unsigned long long)v];
    return [NSString stringWithFormat:@"%%v%lu", (unsigned long)[self.ordinal[@(v)] unsignedIntegerValue]];
    }

// An operand as a register or an immediate in t's PTX spelling.
- (nullable NSString*)ptxOp:(XTIROperand*)op type:(nullable XTIRType*)t
    {
    if (op.kind == XTIROperandKindUse)
        return [self ptxReg:op.valueId];
    if (op.kind == XTIROperandKindImmI)
        {
        // An integer immediate where a float register's type is wanted (the
        // zero starting value of a float local) is a float constant: ptxas
        // refuses mov.f32 %r, 0.
        if (t && (t.kind == XTIRTypeKindF32 || t.kind == XTIRTypeKindF64))
            return ptxFloatLit(t, (double)op.intValue);
        return [NSString stringWithFormat:@"%lld", ptxNarrowValue(t, (long long)op.intValue)];
        }
    if (op.kind == XTIROperandKindImmF)
        {
        uint64_t raw = op.floatRawBytes;
        double d;
        memcpy(&d, &raw, sizeof d);
        return ptxFloatLit(t, d);
        }
    return nil;
    }

// Operand o as an integer of type t: its register or constant, or, for a bool
// (a predicate, which arithmetic cannot read: a `(u8)` of a comparison is no
// instruction), the register s holding its 1 or 0, set by a line appended to
// pre. As the port.
- (nullable NSString*)ptxInt:(XTIROperand*)o type:(XTIRType*)t scratch:(NSString*)s pre:(NSMutableString*)pre
    {
    NSString* v = [self ptxOp:o type:t];
    if (!v || o.kind != XTIROperandKindUse || [self typeOf:o.valueId].kind != XTIRTypeKindBool)
        return v;
    [pre appendFormat:@"\tselp.%@ %@, 1, 0, %@;\n", ptxWide(t) ? @"b64" : @"b32", s, v];
    return s;
    }

// Declare every value's register (and a copy register per phi).
- (nullable NSString*)ptxDecls
    {
    NSMutableString* d = [NSMutableString string];
    for (XTIRBlock* b in self.fn.blocks)
        {
        for (XTIRInsn* i in b.phiNodes)
            {
            if (!i.result || i.result.type.kind == XTIRTypeKindMemory)
                continue;
            NSString* rt = ptxRegType(i.result.type);
            if (!rt)
                return nil;
            NSUInteger o = [self.ordinal[@(i.result.valueId)] unsignedIntegerValue];
            [d appendFormat:@"\t.reg %@ %%v%lu, %%c%lu;\n", rt, (unsigned long)o, (unsigned long)o];
            }
        for (XTIRInsn* i in b.instructions)
            {
            if (!i.result || i.result.type.kind == XTIRTypeKindMemory)
                continue;
            NSString* rt = ptxRegType(i.result.type);
            if (!rt)
                return nil;
            [d appendFormat:@"\t.reg %@ %@;\n", rt, [self ptxReg:i.result.valueId]];
            }
        }
    return d;
    }

// The moves for the edge from -> target: through the copy registers, so a
// phi that reads another phi of the same block reads its old value.
- (nullable NSString*)ptxCopiesFrom:(XTIRBlock*)from to:(XTIRBlock*)target
    {
    NSMutableString* a = [NSMutableString string];
    NSMutableString* b = [NSMutableString string];
    for (XTIRInsn* phi in target.phiNodes)
        {
        if (!phi.result || phi.result.type.kind == XTIRTypeKindMemory)
            continue;
        XTIROperand* in = nil;
        for (NSUInteger k = 0; k + 1 < phi.operands.count; k += 2)
            if (phi.operands[k].blockRef == from)
                in = phi.operands[k + 1];
        NSString* src = in ? [self ptxOp:in type:phi.result.type] : nil;
        NSString* rt = ptxRegType(phi.result.type);
        if (!src || !rt)
            return nil;
        NSUInteger o = [self.ordinal[@(phi.result.valueId)] unsignedIntegerValue];
        NSString* mt = [rt isEqualToString:@".pred"] ? @".pred" : rt;
        // A bool incoming at a phi of bytes is 1 or 0 from its predicate; a
        // byte at a bool phi, not zero. As the port.
        XTIRType* it = in.kind == XTIROperandKindUse ? [self typeOf:in.valueId] : nil;
        if (it && it.kind == XTIRTypeKindBool && phi.result.type.kind != XTIRTypeKindBool)
            [a appendFormat:@"\tselp.%@ %%c%lu, 1, 0, %@;\n", ptxWide(phi.result.type) ? @"b64" : @"b32", (unsigned long)o, src];
        else if (it && it.kind != XTIRTypeKindBool && phi.result.type.kind == XTIRTypeKindBool)
            [a appendFormat:@"\tsetp.ne.%@ %%c%lu, %@, 0;\n", ptxWide(it) ? @"u64" : @"u32", (unsigned long)o, src];
        else
            [a appendFormat:@"\tmov%@ %%c%lu, %@;\n", mt, (unsigned long)o, src];
        [b appendFormat:@"\tmov%@ %%v%lu, %%c%lu;\n", mt, (unsigned long)o, (unsigned long)o];
        }
    [a appendString:b];
    return a;
    }

// An address: device pointers are global, the block's own copy local.
- (NSString*)ptxSpaceOf:(XTIROperand*)addr
    {
    XTParSpace sp = (XTParSpace)[self.space[@(addr.valueId)] unsignedIntegerValue];
    if (sp == XTParSpaceTable)
        return @"global";
    return sp == XTParSpaceDevice || sp == XTParSpaceConstant ? @"global" : @"local";
    }

// An update a[k] = a[k] op x of an array reduction (arrMatch: has just
// matched it, #143): one atomic on the array's element, its old value
// unused. As the port's ptxArrStore.
// The atomic for field k's array reduction: + | & ^, or a min or max, signed
// over i32 (#143). As the port's ptxArrOp.
- (NSString*)ptxArrOp:(NSInteger)k
    {
    NSString* w = [XTIRParMSL arrayReductionOf:(NSUInteger)k];
    unichar c = [w characterAtIndex:0];
    if (w.length > 2 && c == 'm')
        {
        BOOL sgn = self.objLayout.fields[(NSUInteger)k].type.pointeeType.kind == XTIRTypeKindI32;
        if ([w characterAtIndex:1] == 'i')
            return sgn ? @"min.s32" : @"min.u32";
        return sgn ? @"max.s32" : @"max.u32";
        }
    return c == '+' ? @"add.u32" : c == '|' ? @"or.b32" : c == '&' ? @"and.b32" : @"xor.b32";
    }

// The identity a workgroup copy starts from, as 32 bits (#143).
- (NSString*)ptxArrId:(NSInteger)k
    {
    NSString* w = [XTIRParMSL arrayReductionOf:(NSUInteger)k];
    if (w.length > 2 && [w characterAtIndex:0] == 'm')
        {
        BOOL sgn = self.objLayout.fields[(NSUInteger)k].type.pointeeType.kind == XTIRTypeKindI32;
        if ([w characterAtIndex:1] == 'i')
            return sgn ? @"0x7fffffff" : @"0xffffffff";
        return sgn ? @"0x80000000" : @"0";
        }
    return [w characterAtIndex:0] == '&' ? @"0xffffffff" : @"0";
    }

- (nullable NSString*)ptxArrayStore:(XTIRInsn*)st field:(NSInteger)k x:(XTIROperand*)xo
    {
    NSString* w = [XTIRParMSL arrayReductionOf:(NSUInteger)k];
    XTIROperand* a = st.operands[0];
    XTIRType* pt = [self typeOf:a.valueId].pointeeType;
    NSString* x = [self ptxOp:xo type:pt];
    if (!w.length || !x || a.kind != XTIROperandKindUse)
        return nil;
    NSString* op = [self ptxArrOp:k];
    NSMutableString* s = [NSMutableString stringWithFormat:@"\tmov.b32 %%k, %@;\n", x];
    // An array of at most 16 KB: the workgroup's copy of it in shared memory,
    // at the element's index (ptxArrTgText:).
    if (ptxArrTg(w))
        {
        XTIRInsn* ea = self.def[@(a.valueId)];
        if (!ea || ea.operands.count < 2)
            return nil;
        XTIROperand* io = ea.operands[1];
        if (io.kind == XTIROperandKindImmI)
            [s appendFormat:@"\tmov.u64 %%ap, %lld;\n", (long long)io.intValue * 4];
        else
            {
            XTIRType* it = io.kind == XTIROperandKindUse ? [self typeOf:io.valueId] : nil;
            NSString* iv = it ? [self ptxOp:io type:it] : nil;
            if (!iv)
                return nil;
            if (ptxWide(it))
                [s appendFormat:@"\tshl.b64 %%ap, %@, 2;\n", iv];
            else
                [s appendFormat:@"\tmul.wide.u32 %%ap, %@, 4;\n", iv];
            }
        [s appendFormat:@"\tmov.u64 %%ag, ta_%ld;\n\tadd.u64 %%ap, %%ap, %%ag;\n\tred.shared.%@ [%%ap], %%k;\n", (long)k, op];
        return s;
        }
    [s appendFormat:@"\tred.global.%@ [%@], %%k;\n", op, [self ptxReg:a.valueId]];
    return s;
    }

// The workgroup copies of the array reductions' arrays of at most 16 KB
// (#143): part 0 their declarations, 1 the fill before the body, 2 the fold
// after it. As the port's ptxArrTgText.
- (NSString*)ptxArrTgText:(int)part
    {
    NSMutableString* s = [NSMutableString string];
    BOOL any = NO;
    for (NSUInteger k = 0; self.arrUsed && k < self.objLayout.fields.count; k++)
        {
        NSString* aw = [self.arrUsed containsIndex:k] ? [XTIRParMSL arrayReductionOf:k] : nil;
        if (!aw || !ptxArrTg(aw))
            continue;
        long long n = XTParArrElems(aw);
        NSString* idv = [self ptxArrId:(NSInteger)k];
        NSString* op = [self ptxArrOp:(NSInteger)k];
        unsigned long ku = (unsigned long)k;
        any = YES;
        if (part == 0)
            [s appendFormat:@"\t.shared .align 4 .b32 ta_%lu[%lld];\n", ku, n];
        else if (part == 1)
            [s appendFormat:@"\tmov.u32 %%ai, %%tx;\nTAF_%lu:\n\tsetp.ge.u32 %%ae, %%ai, %lld;\n\t@%%ae bra TAFD_%lu;\n"
                            @"\tmul.wide.u32 %%ap, %%ai, 4;\n\tmov.u64 %%ag, ta_%lu;\n\tadd.u64 %%ap, %%ap, %%ag;\n"
                            @"\tst.shared.u32 [%%ap], %@;\n\tadd.u32 %%ai, %%ai, %%nt;\n\tbra.uni TAF_%lu;\nTAFD_%lu:\n",
                            ku, n, ku, ku, idv, ku, ku];
        else
            [s appendFormat:@"\tmov.u32 %%ai, %%tx;\nTAG_%lu:\n\tsetp.ge.u32 %%ae, %%ai, %lld;\n\t@%%ae bra TAGD_%lu;\n"
                            @"\tmul.wide.u32 %%ap, %%ai, 4;\n\tmov.u64 %%ag, ta_%lu;\n\tadd.u64 %%ag, %%ap, %%ag;\n"
                            @"\tld.shared.u32 %%av, [%%ag];\n\tsetp.eq.u32 %%ae, %%av, %@;\n\t@%%ae bra TAGN_%lu;\n"
                            @"\tld.param.u64 %%ag, [arr_%lu];\n\tcvta.to.global.u64 %%ag, %%ag;\n\tadd.u64 %%ag, %%ag, %%ap;\n"
                            @"\tred.global.%@ [%%ag], %%av;\nTAGN_%lu:\n\tadd.u32 %%ai, %%ai, %%nt;\n\tbra.uni TAG_%lu;\nTAGD_%lu:\n",
                            ku, n, ku, ku, idv, ku, ku, op, ku, ku, ku];
        }
    if (!any)
        return s;
    if (part == 0)
        [s appendString:@"\t.reg .b32 %ai, %av;\n\t.reg .b64 %ap, %ag;\n\t.reg .pred %ae;\n"];
    else if (part == 1)
        [s appendString:@"\tbar.sync 0;\n"];
    else
        return [@"\tbar.sync 0;\n" stringByAppendingString:s];
    return s;
    }

- (nullable NSString*)ptxStatement:(XTIRInsn*)i
    {
    XTIRType* rt = i.result.type;
    NSString* r = i.result ? [self ptxReg:i.result.valueId] : nil;
    NSArray<XTIROperand*>* o = i.operands;
    // An array reduction's update (arrayCheck, #143): its load and operation
    // print as nothing, its store as one atomic on the array.
    if (!self.helperMode && self.arrSkip)
        {
        if (i.result && [self.arrSkip containsObject:@(i.result.valueId)])
            return @"";
        NSInteger fk = 0;
        XTIRValueId ldv = 0, binv = 0;
        XTIROperand* x = nil;
        if (i.opcode == XTIROpStore && ([self arrMatch:i field:&fk load:&ldv op:&binv x:&x] || [self arrMinMaxStore:i field:&fk x:&x]))
            return [self ptxArrayStore:i field:fk x:x];
        }
    switch (i.opcode)
        {
        case XTIROpConst:
            {
            if (rt.kind == XTIRTypeKindBool)
                return [NSString stringWithFormat:@"\tmov.b32 %%k, %lld;\n\tsetp.ne.s32 %@, %%k, 0;\n",
                                                  (long long)o[0].intValue, r];
            NSString* v = [self ptxOp:o[0] type:rt];
            NSString* t = ptxRegType(rt);
            return (v && t) ? [NSString stringWithFormat:@"\tmov%@ %@, %@;\n", t, r, v] : nil;
            }
        case XTIROpAdd: case XTIROpSub: case XTIROpMul: case XTIROpUDiv: case XTIROpSDiv:
        case XTIROpURem: case XTIROpSRem: case XTIROpAnd: case XTIROpOr: case XTIROpXor:
        case XTIROpShl: case XTIROpLShr: case XTIROpAShr:
        case XTIROpFAdd: case XTIROpFSub: case XTIROpFMul: case XTIROpFDiv:
            {
            // A bool operand of integer arithmetic (a `(u8)` of a comparison is
            // dropped, a Bool being a byte) is a predicate, which arithmetic
            // cannot read: its 1 or 0 goes to %k first, a second one's to the
            // result's register (ptxInt:). A 64-bit operation never has one,
            // as a cast to 64 bits is a conversion, and is refused. As the port.
            NSMutableString* pre = [NSMutableString string];
            BOOL b0 = rt.kind != XTIRTypeKindBool && o[0].kind == XTIROperandKindUse
                   && [self typeOf:o[0].valueId].kind == XTIRTypeKindBool;
            BOOL b1 = rt.kind != XTIRTypeKindBool && o[1].kind == XTIROperandKindUse
                   && [self typeOf:o[1].valueId].kind == XTIRTypeKindBool;
            if ((b0 || b1) && ptxWide(rt))
                return nil;
            // Logic on predicates: what if-conversion makes of `a && b` (the
            // two tests of a loop such as mandelbrot's escape test). Register
            // operands only; a constant one still declines the block.
            if (rt.kind == XTIRTypeKindBool &&
                (i.opcode == XTIROpAnd || i.opcode == XTIROpOr || i.opcode == XTIROpXor) &&
                o[0].kind == XTIROperandKindUse && o[1].kind == XTIROperandKindUse)
                {
                NSString* a = [self ptxOp:o[0] type:rt];
                NSString* b = [self ptxOp:o[1] type:rt];
                if (!a || !b)
                    return nil;
                NSString* op = i.opcode == XTIROpAnd ? @"and" : i.opcode == XTIROpOr ? @"or" : @"xor";
                return [NSString stringWithFormat:@"\t%@.pred %@, %@, %@;\n", op, r, a, b];
                }
            if (ptxNarrow(rt))
                {
                // An 8- or 16-bit value sits in its 32-bit register extended
                // by its own signedness: the operation in 32 bits, and its
                // result put back in that form. A division, remainder or
                // right shift whose signedness is not the type's stays
                // refused.
                BOOL sg = ptxSigned(rt);
                BOOL uop = i.opcode == XTIROpUDiv || i.opcode == XTIROpURem || i.opcode == XTIROpLShr;
                BOOL sop = i.opcode == XTIROpSDiv || i.opcode == XTIROpSRem || i.opcode == XTIROpAShr;
                if ((uop && sg) || (sop && !sg))
                    return nil;
                if (o[1].kind == XTIROperandKindUse && ptxWide([self typeOf:o[1].valueId]))
                    return nil;
                NSString* na = [self ptxInt:o[0] type:rt scratch:@"%k" pre:pre];
                NSString* nb = [self ptxInt:o[1] type:rt scratch:b0 ? r : @"%k" pre:pre];
                if (!na || !nb)
                    return nil;
                NSString* n32 = sg ? @"s32" : @"u32";
                NSString* nl = nil;
                switch (i.opcode)
                    {
                    case XTIROpAdd: nl = [@"add." stringByAppendingString:n32]; break;
                    case XTIROpSub: nl = [@"sub." stringByAppendingString:n32]; break;
                    case XTIROpMul: nl = [@"mul.lo." stringByAppendingString:n32]; break;
                    case XTIROpUDiv: case XTIROpSDiv: nl = [@"div." stringByAppendingString:n32]; break;
                    case XTIROpURem: case XTIROpSRem: nl = [@"rem." stringByAppendingString:n32]; break;
                    case XTIROpAnd: nl = @"and.b32"; break;
                    case XTIROpOr: nl = @"or.b32"; break;
                    case XTIROpXor: nl = @"xor.b32"; break;
                    case XTIROpShl: nl = @"shl.b32"; break;
                    case XTIROpLShr: case XTIROpAShr: nl = [@"shr." stringByAppendingString:n32]; break;
                    default: break;
                    }
                if (!nl)
                    return nil;
                [pre appendFormat:@"\t%@ %@, %@, %@;\n", nl, r, na, nb];
                return [pre stringByAppendingString:ptxNarrowFix(rt, r)];
                }
            if (rt.kind == XTIRTypeKindBool)
                return nil; // no bool arithmetic
            NSString* a = [self ptxInt:o[0] type:rt scratch:@"%k" pre:pre];
            NSString* b = [self ptxInt:o[1] type:rt scratch:b0 ? r : @"%k" pre:pre];
            NSString* sfx = ptxArith(rt);
            if (!a || !b || !sfx)
                return nil;
            NSString* bits = ptxWide(rt) ? @"b64" : @"b32";
            NSString* us = ptxWide(rt) ? @"u64" : @"u32";
            NSString* ss = ptxWide(rt) ? @"s64" : @"s32";
            BOOL fl = rt.kind == XTIRTypeKindF32 || rt.kind == XTIRTypeKindF64;
            NSString* line = nil;
            switch (i.opcode)
                {
                case XTIROpAdd: line = [NSString stringWithFormat:@"add.%@", sfx]; break;
                case XTIROpSub: line = [NSString stringWithFormat:@"sub.%@", sfx]; break;
                case XTIROpMul: line = [NSString stringWithFormat:@"mul.lo.%@", sfx]; break;
                case XTIROpUDiv: line = [NSString stringWithFormat:@"div.%@", us]; break;
                case XTIROpSDiv: line = [NSString stringWithFormat:@"div.%@", ss]; break;
                case XTIROpURem: line = [NSString stringWithFormat:@"rem.%@", us]; break;
                case XTIROpSRem: line = [NSString stringWithFormat:@"rem.%@", ss]; break;
                case XTIROpAnd: line = [NSString stringWithFormat:@"and.%@", bits]; break;
                case XTIROpOr: line = [NSString stringWithFormat:@"or.%@", bits]; break;
                case XTIROpXor: line = [NSString stringWithFormat:@"xor.%@", bits]; break;
                // Bug 643: `.rn` pins every float op to its exact result, so
                // ptxas may not contract a mul and an add into an FMA and a
                // divide takes the correctly rounded sequence. A block whose
                // goal is speed drops the modifier (plain add/mul contract)
                // and divides approximately; f64 keeps .rn, PTX has no
                // approximate f64 divide. :goal(accuracy) is unchanged.
                case XTIROpFAdd: line = [NSString stringWithFormat:self.fast ? @"add.%@" : @"add.rn.%@", sfx]; break;
                case XTIROpFSub: line = [NSString stringWithFormat:self.fast ? @"sub.%@" : @"sub.rn.%@", sfx]; break;
                case XTIROpFMul: line = [NSString stringWithFormat:self.fast ? @"mul.%@" : @"mul.rn.%@", sfx]; break;
                case XTIROpFDiv:
                    line = (self.fast && rt.kind == XTIRTypeKindF32) ? @"div.approx.ftz.f32"
                                                                      : [NSString stringWithFormat:@"div.rn.%@", sfx];
                    break;
                case XTIROpShl: case XTIROpLShr: case XTIROpAShr:
                    {
                    // The shift count is a u32 operand.
                    NSString* op = i.opcode == XTIROpShl ? [NSString stringWithFormat:@"shl.%@", bits]
                                 : i.opcode == XTIROpLShr ? [NSString stringWithFormat:@"shr.%@", us]
                                                          : [NSString stringWithFormat:@"shr.%@", ss];
                    // A 64-bit count is narrowed first; a 32-bit one is already the operand.
                    if (ptxWide(rt) && o[1].kind == XTIROperandKindUse && ptxWide([self typeOf:o[1].valueId]))
                        return [NSString stringWithFormat:@"\tcvt.u32.u64 %%k, %@;\n\t%@ %@, %@, %%k;\n", b, op, r, a];
                    return [pre stringByAppendingFormat:@"\t%@ %@, %@, %@;\n", op, r, a, b];
                    }
                default: break;
                }
            (void)fl;
            return line ? [pre stringByAppendingFormat:@"\t%@ %@, %@, %@;\n", line, r, a, b] : nil;
            }
        case XTIROpNot:
            {
            if (rt.kind == XTIRTypeKindBool)
                {
                NSString* p = [self ptxOp:o[0] type:rt];
                return p ? [NSString stringWithFormat:@"\tnot.pred %@, %@;\n", r, p] : nil;
                }
            // A bool operand: its 1 or 0 in the result's register first.
            NSMutableString* pre = [NSMutableString string];
            NSString* a = [self ptxInt:o[0] type:rt scratch:r pre:pre];
            if (!a)
                return nil;
            if (ptxNarrow(rt))
                {
                // In 32 bits, then back in the register form.
                if (o[0].kind == XTIROperandKindImmI)
                    return [NSString stringWithFormat:@"\tmov.b32 %@, %lld;\n", r, ptxNarrowValue(rt, ~(long long)o[0].intValue)];
                [pre appendFormat:@"\tnot.b32 %@, %@;\n", r, a];
                return [pre stringByAppendingString:ptxNarrowFix(rt, r)];
                }
            return [pre stringByAppendingFormat:@"\tnot.%@ %@, %@;\n", ptxWide(rt) ? @"b64" : @"b32", r, a];
            }
        case XTIROpNeg:
        case XTIROpFNeg:
            {
            // A bool operand: its 1 or 0 in the result's register first.
            NSMutableString* pre = [NSMutableString string];
            NSString* a = [self ptxInt:o[0] type:rt scratch:r pre:pre];
            if (a && ptxNarrow(rt))
                {
                // In 32 bits, then back in the register form.
                if (o[0].kind == XTIROperandKindImmI)
                    return [NSString stringWithFormat:@"\tmov.b32 %@, %lld;\n", r, ptxNarrowValue(rt, -(long long)o[0].intValue)];
                [pre appendFormat:@"\tneg.s32 %@, %@;\n", r, a];
                return [pre stringByAppendingString:ptxNarrowFix(rt, r)];
                }
            NSString* sfx = ptxArith(rt);
            if (!a || !sfx)
                return nil;
            if (rt.kind == XTIRTypeKindU32)
                sfx = @"s32";
            if (rt.kind == XTIRTypeKindU64)
                sfx = @"s64";
            return [pre stringByAppendingFormat:@"\tneg.%@ %@, %@;\n", sfx, r, a];
            }
        case XTIROpFSqrt:
            {
            NSString* a = [self ptxOp:o[0] type:rt];
            if (!a)
                return nil;
            // bug 643: approximate under :goal(speed), for f32
            if (self.fast && rt.kind == XTIRTypeKindF32)
                return [NSString stringWithFormat:@"\tsqrt.approx.ftz.f32 %@, %@;\n", r, a];
            return [NSString stringWithFormat:@"\tsqrt.rn.%@ %@, %@;\n", ptxArith(rt), r, a];
            }
        case XTIROpICmp:
        case XTIROpFCmp:
            {
            XTIRType* t = o[0].kind == XTIROperandKindUse ? [self typeOf:o[0].valueId]
                                                          : [self typeOf:o[1].valueId];
            // A constant result: false is a predicate's exclusive or with itself.
            int bk = XTIRParBoolImmCompare(i, t);
            if (bk >= 0)
                {
                XTIRValueId pv = o[0].kind == XTIROperandKindUse ? o[0].valueId : o[1].valueId;
                NSString* z = [NSString stringWithFormat:@"\txor.pred %@, %@, %@;\n", r, [self ptxReg:pv], [self ptxReg:pv]];
                return bk ? [z stringByAppendingFormat:@"\tnot.pred %@, %@;\n", r, r] : z;
                }
            // A bool compared with an integer, or by order: its 1 or 0 in %k,
            // or, for two bools, theirs in %x and %y as 64-bit values. As the port.
            XTIRType* t0 = o[0].kind == XTIROperandKindUse ? [self typeOf:o[0].valueId] : nil;
            XTIRType* t1 = o[1].kind == XTIROperandKindUse ? [self typeOf:o[1].valueId] : nil;
            XTIRType* bt = XTIRParBoolCompareType(i, t0, t1);
            NSMutableString* pre = [NSMutableString string];
            NSString* a = nil;
            NSString* b = nil;
            if (bt)
                {
                BOOL both = t0.kind == XTIRTypeKindBool && t1.kind == XTIRTypeKindBool;
                t = both ? [XTIRType u64Type] : bt;
                a = [self ptxInt:o[0] type:t scratch:ptxWide(t) ? @"%x" : @"%k" pre:pre];
                b = [self ptxInt:o[1] type:t scratch:ptxWide(t) ? @"%y" : @"%k" pre:pre];
                }
            // Two predicates are equal when their exclusive or is false; one
            // against a constant is itself or its negation.
            else if (t && t.kind == XTIRTypeKindBool && i.opcode == XTIROpICmp &&
                (i.predicate == XTIRICmpEQ || i.predicate == XTIRICmpNE))
                {
                BOOL eq = i.predicate == XTIRICmpEQ;
                if (o[0].kind == XTIROperandKindUse && o[1].kind == XTIROperandKindUse)
                    {
                    NSString* x = [NSString stringWithFormat:@"\txor.pred %@, %@, %@;\n", r, [self ptxReg:o[0].valueId],
                                                             [self ptxReg:o[1].valueId]];
                    return eq ? [x stringByAppendingFormat:@"\tnot.pred %@, %@;\n", r, r] : x;
                    }
                XTIROperand* pv = o[0].kind == XTIROperandKindUse ? o[0] : o[1];
                XTIROperand* pk = o[0].kind == XTIROperandKindUse ? o[1] : o[0];
                if (pv.kind != XTIROperandKindUse || pk.kind != XTIROperandKindImmI)
                    return nil;
                return [NSString stringWithFormat:@"\t%@ %@, %@;\n", (pk.intValue != 0) == eq ? @"mov.pred" : @"not.pred", r,
                                                  [self ptxReg:pv.valueId]];
                }
            // An 8- or 16-bit value sits in its 32-bit register extended by its
            // own signedness, so it compares as a 32-bit one.
            if (!t || t.kind == XTIRTypeKindBool)
                return nil;
            if (!bt)
                {
                a = [self ptxOp:o[0] type:t];
                b = [self ptxOp:o[1] type:t];
                }
            if (!a || !b)
                return nil;
            NSString* cmp = nil;
            NSString* ty = nil;
            if (i.opcode == XTIROpFCmp)
                {
                static NSString* f[] = { @"eq", @"ne", @"lt", @"gt", @"le", @"ge" };
                if (i.predicate > XTIRFCmpOGE)
                    return nil;
                cmp = f[i.predicate];
                ty = ptxArith(t);
                }
            else
                {
                static NSString* c[] = { @"eq", @"ne", @"lt", @"gt", @"le", @"ge", @"lt", @"gt", @"le", @"ge" };
                if (i.predicate > XTIRICmpUGE)
                    return nil;
                cmp = c[i.predicate];
                BOOL sg = i.predicate >= XTIRICmpSLT && i.predicate <= XTIRICmpSGE;
                ty = ptxWide(t) ? (sg ? @"s64" : @"u64") : (sg ? @"s32" : @"u32");
                }
            return [pre stringByAppendingFormat:@"\tsetp.%@.%@ %@, %@, %@;\n", cmp, ty, r, a, b];
            }
        case XTIROpZExt:
        case XTIROpSExt:
        case XTIROpTrunc:
        case XTIROpCopy:
            {
            XTIRType* st = o[0].kind == XTIROperandKindUse ? [self typeOf:o[0].valueId] : rt;
            NSString* a = [self ptxOp:o[0] type:st];
            if (!a || !st)
                return nil;
            if (st.kind == XTIRTypeKindBool)
                {
                if (rt.kind == XTIRTypeKindBool)
                    return [NSString stringWithFormat:@"\tmov.pred %@, %@;\n", r, a];
                return [NSString stringWithFormat:@"\tselp.%@ %@, 1, 0, %@;\n", ptxWide(rt) ? @"b64" : @"b32", r, a];
                }
            if (rt.kind == XTIRTypeKindBool)
                return [NSString stringWithFormat:@"\tsetp.ne.%@ %@, %@, 0;\n", ptxWide(st) ? @"u64" : @"u32", r, a];
            BOOL sw = ptxWide(st), rw = ptxWide(rt);
            if (i.opcode == XTIROpTrunc)
                {
                NSString* lo = sw ? [NSString stringWithFormat:@"\tcvt.u32.u64 %@, %@;\n", r, a]
                                  : [NSString stringWithFormat:@"\tmov.b32 %@, %@;\n", r, a];
                if (rw)
                    return [NSString stringWithFormat:@"\tmov.b64 %@, %@;\n", r, a];
                if (rt.kind == XTIRTypeKindU8)
                    return [lo stringByAppendingFormat:@"\tand.b32 %@, %@, 255;\n", r, r];
                if (rt.kind == XTIRTypeKindU16)
                    return [lo stringByAppendingFormat:@"\tand.b32 %@, %@, 65535;\n", r, r];
                if (rt.kind == XTIRTypeKindI8)
                    return [lo stringByAppendingFormat:@"\tbfe.s32 %@, %@, 0, 8;\n", r, r];
                if (rt.kind == XTIRTypeKindI16)
                    return [lo stringByAppendingFormat:@"\tbfe.s32 %@, %@, 0, 16;\n", r, r];
                return lo;
                }
            if (i.opcode == XTIROpSExt && ptxNarrow(st))
                {
                NSString* bits = (st.kind == XTIRTypeKindI8 || st.kind == XTIRTypeKindU8) ? @"8" : @"16";
                NSString* x = [NSString stringWithFormat:@"\tbfe.s32 %%k, %@, 0, %@;\n", a, bits];
                if (rw)
                    return [x stringByAppendingFormat:@"\tcvt.s64.s32 %@, %%k;\n", r];
                x = [x stringByAppendingFormat:@"\tmov.b32 %@, %%k;\n", r];
                // A narrow unsigned result is zero-extended in its register:
                // an i8 sign-extended to u16 keeps only its low 16 bits (#918).
                if (rt.kind == XTIRTypeKindU8 || rt.kind == XTIRTypeKindU16)
                    x = [x stringByAppendingFormat:@"\tand.b32 %@, %@, %@;\n", r, r,
                                                   rt.kind == XTIRTypeKindU8 ? @"255" : @"65535"];
                return x;
                }
            if (i.opcode == XTIROpZExt && (st.kind == XTIRTypeKindI8 || st.kind == XTIRTypeKindI16))
                {
                // A signed narrow value is sign-extended in its register:
                // zero-extending it clears those bits first.
                NSString* x = [NSString stringWithFormat:@"\tand.b32 %%k, %@, %@;\n", a,
                                                         st.kind == XTIRTypeKindI8 ? @"255" : @"65535"];
                if (rw)
                    return [x stringByAppendingFormat:@"\tcvt.u64.u32 %@, %%k;\n", r];
                return [x stringByAppendingFormat:@"\tmov.b32 %@, %%k;\n", r];
                }
            if (!sw && rw)
                return [NSString stringWithFormat:@"\tcvt.%@64.%@32 %@, %@;\n",
                                                  i.opcode == XTIROpSExt ? @"s" : @"u",
                                                  i.opcode == XTIROpSExt ? @"s" : @"u", r, a];
            return [NSString stringWithFormat:@"\tmov.%@ %@, %@;\n", rw ? @"b64" : @"b32", r, a];
            }
        case XTIROpBitcast:
            {
            // The same bits under another type: a move, and a narrow result
            // put back in its register form (an i8 read as a u8).
            XTIRType* st = o[0].kind == XTIROperandKindUse ? [self typeOf:o[0].valueId] : rt;
            NSString* a = [self ptxOp:o[0] type:st];
            // A bool's byte as an integer: 1 or 0 from its predicate, as a
            // conversion makes it (a predicate has no bits to move). As the port.
            if (a && st && st.kind == XTIRTypeKindBool && rt.kind != XTIRTypeKindBool)
                return [NSString stringWithFormat:@"\tselp.%@ %@, 1, 0, %@;\n", ptxWide(rt) ? @"b64" : @"b32", r, a];
            // And an integer as a bool: not zero.
            if (a && st && rt.kind == XTIRTypeKindBool && st.kind != XTIRTypeKindBool)
                return [NSString stringWithFormat:@"\tsetp.ne.%@ %@, %@, 0;\n", ptxWide(st) ? @"u64" : @"u32", r, a];
            if (!a || !st || rt.kind == XTIRTypeKindBool || st.kind == XTIRTypeKindBool)
                return nil;
            BOOL w = ptxWide(rt) || rt.kind == XTIRTypeKindF64;
            NSString* mv = [NSString stringWithFormat:@"\tmov.b%@ %@, %@;\n", w ? @"64" : @"32", r, a];
            return [mv stringByAppendingString:ptxNarrowFix(rt, r)];
            }
        case XTIROpSIToFp:
        case XTIROpUIToFp:
        case XTIROpFpToSI:
        case XTIROpFpToUI:
        case XTIROpFpExt:
        case XTIROpFpTrunc:
            {
            XTIRType* st = o[0].kind == XTIROperandKindUse ? [self typeOf:o[0].valueId] : rt;
            NSString* a = [self ptxOp:o[0] type:st];
            if (!a)
                return nil;
            // A narrow integer sits in its 32-bit register extended by its own
            // signedness, so an int-to-float conversion reads it in the u32/s32
            // form below, and a narrow float-to-int result is masked back the
            // way Trunc does (ptxNarrowFix). Without this a `(float)<u16>` — a
            // `1.5f / (float)W` with a `#define W` that fits in 16 bits — sank
            // the whole PTX kernel to a silent SPIR-V fallback, so the CUDA
            // cards could not run or tile the block. FpExt/FpTrunc are float to
            // float, never narrow.
            NSString* d = ptxArith(rt);
            NSString* s = ptxArith(st);
            if (i.opcode == XTIROpUIToFp)
                s = ptxWide(st) ? @"u64" : @"u32";
            if (i.opcode == XTIROpFpToUI)
                d = ptxWide(rt) ? @"u64" : @"u32";
            if (i.opcode == XTIROpSIToFp)
                s = ptxWide(st) ? @"s64" : @"s32";
            if (i.opcode == XTIROpFpToSI)
                d = ptxWide(rt) ? @"s64" : @"s32";
            if (!d || !s)
                return nil;
            NSString* mode = (i.opcode == XTIROpFpToSI || i.opcode == XTIROpFpToUI) ? @".rzi"
                           : i.opcode == XTIROpFpExt ? @"" : @".rn";
            NSString* cvt = [NSString stringWithFormat:@"\tcvt%@.%@.%@ %@, %@;\n", mode, d, s, r, a];
            // A conversion float-range proved in range (`unchecked`): cvt.rzi
            // alone, a narrow result put back in its register form. As the
            // port.
            if ((i.opcode == XTIROpFpToSI || i.opcode == XTIROpFpToUI) && i.predicate == XTIRConvUnchecked)
                return ptxNarrow(rt) ? [cvt stringByAppendingString:ptxNarrowFix(rt, r)] : cvt;
            // cvt.rzi saturates, but NaN gives 0 only from f32 to 32 bits (a
            // 64-bit result, or an f64 source, gives the minimum), so every
            // conversion tests for NaN (%pz is every kernel's scratch
            // predicate). As the port.
            if (i.opcode == XTIROpFpToSI || i.opcode == XTIROpFpToUI)
                cvt = [cvt stringByAppendingFormat:@"\tsetp.nan.%@ %%pz, %@, %@;\n\tselp.b%@ %@, 0, %@, %%pz;\n", s, a, a, ptxWide(rt) ? @"64" : @"32", r, r];
            if ((i.opcode == XTIROpFpToSI || i.opcode == XTIROpFpToUI) && ptxNarrow(rt))
                cvt = [cvt stringByAppendingString:ptxNarrowSat(rt, r)];
            return cvt;
            }
        case XTIROpSelect:
            {
            if (rt.kind == XTIRTypeKindBool)
                return nil;
            // selp takes a predicate: an integer condition (a `(bool)` of a byte
            // folded into its Select) is not one; the kernel is refused. As the
            // port.
            if (o[0].kind == XTIROperandKindUse && [self typeOf:o[0].valueId].kind != XTIRTypeKindBool)
                return nil;
            // A bool arm (a predicate) of a Select of bytes: its 1 or 0 in %k,
            // a second one's in the result's register. As the port.
            BOOL ba = o[1].kind == XTIROperandKindUse && [self typeOf:o[1].valueId].kind == XTIRTypeKindBool;
            if ((ba || (o[2].kind == XTIROperandKindUse && [self typeOf:o[2].valueId].kind == XTIRTypeKindBool))
                && (ptxWide(rt) || rt.kind == XTIRTypeKindF32 || rt.kind == XTIRTypeKindF64))
                return nil;
            NSMutableString* pre = [NSMutableString string];
            NSString* c = [self ptxOp:o[0] type:nil];
            NSString* a = [self ptxInt:o[1] type:rt scratch:@"%k" pre:pre];
            NSString* b = [self ptxInt:o[2] type:rt scratch:ba ? r : @"%k" pre:pre];
            NSString* t = ptxNarrow(rt) ? @"b32" : (ptxWide(rt) ? @"b64" : ptxArith(rt));
            return (c && a && b && t) ? [pre stringByAppendingFormat:@"\tselp.%@ %@, %@, %@, %@;\n", t, r, a, b, c] : nil;
            }
        case XTIROpFieldAddr:
            {
            NSInteger k = [self selfFieldOf:[XTIROperand useWithValueId:i.result.valueId]];
            if (k >= 0 && self.objLayout.fields[(NSUInteger)k].type.kind == XTIRTypeKindPtr)
                return @""; // a captured array's slot: only ever loaded, as the buffer
            if (k >= 0)
                return [NSString stringWithFormat:@"\tadd.u64 %@, %%stp, %u;\n", r,
                                                  self.objLayout.fields[(NSUInteger)k].byteOffset];
            XTIRType* bt = [self typeOf:o[0].valueId];
            XTIRLayout* l = bt.pointeeType.layout;
            NSInteger f = (NSInteger)o[1].intValue;
            if (!l || f < 0 || (NSUInteger)f >= l.fields.count)
                return nil;
            return [NSString stringWithFormat:@"\tadd.u64 %@, %@, %u;\n", r, [self ptxReg:o[0].valueId],
                                              l.fields[(NSUInteger)f].byteOffset];
            }
        case XTIROpElementAddr:
            {
            XTIRType* pt = [self typeOf:o[0].valueId];
            uint32_t size = pt.pointeeType.byteWidth;
            NSString* base = [self ptxReg:o[0].valueId];
            if (o[1].kind == XTIROperandKindImmI)
                return [NSString stringWithFormat:@"\tadd.u64 %@, %@, %lld;\n", r, base, (long long)o[1].intValue * size];
            XTIRType* it = [self typeOf:o[1].valueId];
            NSString* idx = [self ptxReg:o[1].valueId];
            NSMutableString* s = [NSMutableString string];
            if (ptxWide(it))
                [s appendFormat:@"\tmov.b64 %%x, %@;\n", idx];
            else
                [s appendFormat:@"\tcvt.%@64.%@32 %%x, %@;\n", ptxSigned(it) ? @"s" : @"u", ptxSigned(it) ? @"s" : @"u", idx];
            [s appendFormat:@"\tmad.lo.u64 %@, %%x, %u, %@;\n", r, size, base];
            return s;
            }
        case XTIROpAddrOf:
            {
            if (self.sinitOf[@(i.result.valueId)])
                return @"";
            if (self.dzSites[@(i.result.valueId)])
                return @"";
            // A work item's own array: a .local array of the thread's.
            NSNumber* loc = self.localOf[@(i.result.valueId)];
            if (loc)
                return [NSString stringWithFormat:@"\tmov.u64 %@, loc_%@;\n", r, loc];
            NSString* tn = self.tableOf[@(i.result.valueId)];
            if (tn)
                return [NSString stringWithFormat:@"\tmov.u64 %@, tbl_%lu;\n", r,
                                                  (unsigned long)[self.tables indexOfObject:tn]];
            NSString* g = self.globalOf[@(i.result.valueId)];
            if (!g)
                return nil;
            return [NSString stringWithFormat:@"\tld.param.u64 %@, [glob_%lu];\n\tcvta.to.global.u64 %@, %@;\n", r,
                                              (unsigned long)[self.globals indexOfObject:g], r, r];
            }
        case XTIROpLoad:
            {
            NSNumber* buf = self.bufferOf[@(i.result.valueId)];
            if (buf)
                return [NSString stringWithFormat:@"\tld.param.u64 %@, [buf_%@];\n\tcvta.to.global.u64 %@, %@;\n", r, buf, r, r];
            // An array reduction's array: a parameter of its own (#143).
            NSNumber* arr = self.helperMode ? nil : self.arrOf[@(i.result.valueId)];
            if (arr)
                return [NSString stringWithFormat:@"\tld.param.u64 %@, [arr_%@];\n\tcvta.to.global.u64 %@, %@;\n", r, arr, r, r];
            NSString* m = ptxMem(rt);
            if (!m)
                return nil;
            if ([self.sinitOf[@(o[0].valueId)] boolValue]) // a static-init flag: done
                return [NSString stringWithFormat:@"\tmov.b32 %@, 2;\n", r];
            NSString* sp = [self ptxSpaceOf:o[0]];
            NSString* a = [self ptxReg:o[0].valueId];
            if (rt.kind == XTIRTypeKindBool)
                return [NSString stringWithFormat:@"\tld.%@.u8 %%k, [%@];\n\tsetp.ne.u32 %@, %%k, 0;\n", sp, a, r];
            return [NSString stringWithFormat:@"\tld.%@.%@ %@, [%@];\n", sp, m, r, a];
            }
        case XTIROpStore:
            {
            if (o[0].kind != XTIROperandKindUse)
                return nil;
            XTIRType* pt = [self typeOf:o[0].valueId].pointeeType;
            NSString* m = ptxMem(pt);
            NSString* v = [self ptxOp:o[1] type:pt];
            if (!m || !v)
                return nil;
            NSString* sp = [self ptxSpaceOf:o[0]];
            NSString* a = [self ptxReg:o[0].valueId];
            if (pt.kind == XTIRTypeKindBool && o[1].kind != XTIROperandKindUse)
                return [NSString stringWithFormat:@"\tmov.b32 %%k, %@;\n\tst.%@.u8 [%@], %%k;\n", v, sp, a];
            if (pt.kind == XTIRTypeKindBool)
                return [NSString stringWithFormat:@"\tselp.b32 %%k, 1, 0, %@;\n\tst.%@.u8 [%@], %%k;\n", v, sp, a];
            // A bool value (a predicate) stored as a byte or wider (a `(u8)b`
            // the lowering leaves as the bool itself): its 0 or 1 in a register
            // first, as `st` takes no predicate.
            if (o[1].kind == XTIROperandKindUse && [self typeOf:o[1].valueId].kind == XTIRTypeKindBool)
                {
                BOOL wide = [ptxRegType(pt) isEqualToString:@".b64"];
                return [NSString stringWithFormat:@"\tselp.%@ %@, 1, 0, %@;\n\tst.%@.%@ [%@], %@;\n",
                                                  wide ? @"b64" : @"b32", wide ? @"%x" : @"%k", v, sp, m, a, wide ? @"%x" : @"%k"];
                }
            if (o[1].kind != XTIROperandKindUse)
                {
                NSString* t = ptxRegType(pt);
                NSString* tmp = [t isEqualToString:@".b64"] ? @"%x" : [t isEqualToString:@".f32"] ? @"%fk"
                              : [t isEqualToString:@".f64"] ? @"%dk" : @"%k";
                return [NSString stringWithFormat:@"\tmov%@ %@, %@;\n\tst.%@.%@ [%@], %@;\n", t, tmp, v, sp, m, a, tmp];
                }
            return [NSString stringWithFormat:@"\tst.%@.%@ [%@], %@;\n", sp, m, a, v];
            }
        case XTIROpCall:
            {
            XTIRSymbol* sym = [self.module symbolForId:o[0].symbolId];
            NSString* callee = sym.name;
            if ([callee isEqualToString:@"_xtc_sinit_run"] || [callee hasSuffix:@"$init"])
                return @"";
            // An integer divide by zero: raise the flag word with the site's
            // code; the host reports the error after the dispatch. As the port.
            if ([callee isEqualToString:@"_xt_div_zero"] && self.usesDz && !self.helperMode)
                {
                NSString* code = (o.count > 1 && o[1].kind == XTIROperandKindUse) ? self.dzSites[@(o[1].valueId)] : nil;
                if (!code)
                    return nil;
                // The thread's first lowers its site's word to the low 32 bits
                // of its first item (%dzk; %dzh: it has) (#1926). As the port.
                NSInteger k = [self dzIndexOf:o[1].valueId];
                if (k < 0)
                    return nil;
                return [NSString stringWithFormat:@"\tld.param.u64 %%dzp, [xflag];\n\tcvta.to.global.u64 %%dzp, %%dzp;\n"
                                                  @"\t@!%%dzh atom.global.min.u32 %%dzr, [%%dzp+%ld], %%dzk;\n\tsetp.eq.u32 %%dzh, %%dzk, %%dzk;\n",
                                                  (long)(k * 4)];
                }
            // Under :goal(accuracy) an accuracy block's exp, ln, pow and tanh
            // are the deterministic routines (#2107).
            if (!self.fast)
                {
                NSString* det = XTIRParDetMathName(callee, rt);
                if (det)
                    callee = det;
                }
            BOOL isVoid = !rt || rt.kind == XTIRTypeKindMemory;
            NSMutableArray<NSString*>* args = [NSMutableArray array];
            NSMutableArray<XTIRType*>* argTypes = [NSMutableArray array];
            for (NSUInteger k = 1; k < o.count; k++)
                {
                XTIRType* at = o[k].kind == XTIROperandKindUse ? [self typeOf:o[k].valueId] : rt;
                if (at.kind == XTIRTypeKindMemory)
                    continue;
                NSString* e = [self ptxOp:o[k] type:at];
                if (!e)
                    return nil;
                [args addObject:e];
                [argTypes addObject:at];
                }
            // A float's or double's bits and back (FloatPack.xc,
            // ParSoftFloat.xc, MathDet.xc): a move.
            if (([callee isEqualToString:@"_xt_fpk_bits"] || [callee isEqualToString:@"_xt_fpk_float"]
                 || [callee isEqualToString:@"_xt_fpk_bits64"] || [callee isEqualToString:@"xcF32Bits"]
                 || [callee isEqualToString:@"xcF32FromBits"] || [callee isEqualToString:@"xcSf64Bits"]
                 || [callee isEqualToString:@"xcSf64FromBits"]) && args.count == 1)
                {
                BOOL w64 = [callee isEqualToString:@"_xt_fpk_bits64"] || [callee isEqualToString:@"xcSf64Bits"]
                    || [callee isEqualToString:@"xcSf64FromBits"];
                return [NSString stringWithFormat:@"\tmov.b%@ %@, %@;\n", w64 ? @"64" : @"32", r, args[0]];
                }
            // The precise maths PTX has as instructions. A function of the
            // program spelled like one is not (XTIRParIsMathCallee).
            NSString* m = XTIRParIsMathCallee(callee) ? callee : @"";
            if ([m hasPrefix:@"Math$"])
                m = [m substringFromIndex:5];
            NSRange cut = [m rangeOfString:@"__"];
            if (cut.location != NSNotFound)
                m = [m substringToIndex:cut.location];
            if ([m hasPrefix:@"_xm_"])
                m = [m substringFromIndex:4];
            if ([m hasSuffix:@"f"] && m.length > 3)
                m = [m substringToIndex:m.length - 1];
            BOOL fl = rt.kind == XTIRTypeKindF32 || rt.kind == XTIRTypeKindF64;
            if (!isVoid && fl && [m isEqualToString:@"sqrt"] && args.count == 1)
                {
                if (self.fast && rt.kind == XTIRTypeKindF32) // bug 643
                    return [NSString stringWithFormat:@"\tsqrt.approx.ftz.f32 %@, %@;\n", r, args[0]];
                return [NSString stringWithFormat:@"\tsqrt.rn.%@ %@, %@;\n", ptxArith(rt), r, args[0]];
                }
            if (!isVoid && fl && [m isEqualToString:@"fma"] && args.count == 3)
                return [NSString stringWithFormat:@"\tfma.rn.%@ %@, %@, %@, %@;\n", ptxArith(rt), r, args[0], args[1], args[2]];
            if (!isVoid && fl && [m isEqualToString:@"floor"] && args.count == 1)
                return [NSString stringWithFormat:@"\tcvt.rmi.%@.%@ %@, %@;\n", ptxArith(rt), ptxArith(rt), r, args[0]];
            if (!isVoid && ([m isEqualToString:@"abs"] || [m isEqualToString:@"fabs"]) && args.count == 1 && ptxArith(rt))
                return [NSString stringWithFormat:@"\tabs.%@ %@, %@;\n", fl ? ptxArith(rt) : (ptxWide(rt) ? @"s64" : @"s32"), r, args[0]];
            if (!isVoid && ([m isEqualToString:@"min"] || [m isEqualToString:@"max"]) && args.count == 2 && ptxArith(rt))
                return [NSString stringWithFormat:@"\t%@.%@ %@, %@, %@;\n", m, ptxArith(rt), r, args[0], args[1]];
            if ([@[ @"sin", @"cos", @"exp", @"ln", @"log", @"pow" ] containsObject:m])
                {
                // No precise PTX instruction: the CPU runs this block, unless
                // its goal is speed and it is single precision, where the
                // GPU's own approximations will do (exp through ex2, ln
                // through lg2).
                if (!self.fast || isVoid || rt.kind != XTIRTypeKindF32)
                    return nil;
                if (([m isEqualToString:@"sin"] || [m isEqualToString:@"cos"]) && args.count == 1)
                    return [NSString stringWithFormat:@"\t%@.approx.f32 %@, %@;\n", m, r, args[0]];
                if ([m isEqualToString:@"exp"] && args.count == 1)
                    return [NSString stringWithFormat:@"\tmul.f32 %%fk, %@, 0f3FB8AA3B;\n\tex2.approx.f32 %@, %%fk;\n",
                                                      args[0], r];
                if (([m isEqualToString:@"ln"] || [m isEqualToString:@"log"]) && args.count == 1)
                    return [NSString stringWithFormat:@"\tlg2.approx.f32 %%fk, %@;\n\tmul.f32 %@, %%fk, 0f3F317218;\n",
                                                      args[0], r];
                if ([m isEqualToString:@"pow"] && args.count == 2)
                    return [NSString stringWithFormat:@"\tlg2.approx.f32 %%fk, %@;\n\tmul.f32 %%fk, %%fk, %@;\n"
                                                      @"\tex2.approx.f32 %@, %%fk;\n",
                                                      args[0], args[1], r];
                return nil;
                }
            // A function of the program: printed once, before the kernel.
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
                h.allowF64Locals = self.allowF64Locals;
                h.helperText = self.helperText;
                h.helperNames = self.helperNames;
                h.helperBodies = self.helperBodies;
                h.helperCalled = self.helperCalled;
                h.inlineSerial = self.inlineSerial;
                h.tables = self.tables;
                NSString* text = [h ptxHelper:fn];
                if (!text)
                    {
                    [self because:[self callFailed:callee helper:h]];
                    return nil;
                    }
                self.helperBodies[callee] = text;
                // Called while it was being printed: it is recursive, and
                // keeps a real .func for that call.
                if ([self.helperCalled containsObject:callee])
                    [self.helperText addObject:text];
                }
            // Inlined (bug 645): a .func call passes every argument and the
            // result through parameter memory, and the JIT does not always
            // inline it back; nvcc inlines a __device__ helper as a rule.
            NSString* body = self.helperBodies[callee];
            if (body)
                {
                NSUInteger serial = self.inlineSerial[0].unsignedIntegerValue;
                self.inlineSerial[0] = @(serial + 1);
                return ptxInline(body, serial, args, isVoid ? nil : r);
                }
            [self.helperCalled addObject:callee];
            NSMutableString* s = [NSMutableString stringWithString:@"\t{\n"];
            NSMutableArray<NSString*>* pnames = [NSMutableArray array];
            for (NSUInteger k = 0; k < args.count; k++)
                {
                NSString* pt = ptxRegType(argTypes[k]);
                if (!pt || [pt isEqualToString:@".pred"])
                    return nil;
                [s appendFormat:@"\t.param %@ q%lu;\n\tst.param%@ [q%lu], %@;\n", pt, (unsigned long)k, pt,
                                (unsigned long)k, args[k]];
                [pnames addObject:[NSString stringWithFormat:@"q%lu", (unsigned long)k]];
                }
            if (isVoid)
                [s appendFormat:@"\tcall.uni %@, (%@);\n", fn, [pnames componentsJoinedByString:@", "]];
            else
                {
                NSString* pt = ptxRegType(rt);
                if (!pt || [pt isEqualToString:@".pred"])
                    return nil;
                [s appendFormat:@"\t.param %@ rq;\n\tcall.uni (rq), %@, (%@);\n\tld.param%@ %@, [rq];\n", pt, fn,
                                [pnames componentsJoinedByString:@", "], pt, r];
                }
            [s appendString:@"\t}\n"];
            return s;
            }
        case XTIROpDbgValue:
            return @"";
        default:
            return nil;
        }
    }

// The blocks as labels: statements, then the edge moves and the branch.
- (nullable NSString*)ptxBody:(NSString*)endLabel
    {
    NSMutableString* s = [NSMutableString string];
    NSUInteger edge = 0;
    for (NSUInteger bi = 0; bi < self.fn.blocks.count; bi++)
        {
        XTIRBlock* b = self.fn.blocks[bi];
        [s appendFormat:@"BB%lu:\n", (unsigned long)bi];
        for (XTIRInsn* i in b.instructions)
            {
            NSString* st = [self ptxStatement:i];
            if (!st)
                {
                [self because:[self whyFor:i ptx:YES]];
                return nil;
                }
            [s appendString:st];
            }
        XTIRInsn* t = b.terminator;
        if (t.opcode == XTIROpBranch)
            {
            XTIRBlock* to = t.operands[0].blockRef;
            NSString* c = [self ptxCopiesFrom:b to:to];
            if (!c)
                return nil;
            [s appendFormat:@"%@\tbra.uni BB%lu;\n", c, (unsigned long)[self.blockIndex[to.name] unsignedIntegerValue]];
            }
        else if (t.opcode == XTIROpCondBranch)
            {
            XTIRBlock* tt = t.operands[1].blockRef;
            XTIRBlock* ff = t.operands[2].blockRef;
            NSString* c = [self ptxOp:t.operands[0] type:nil];
            NSString* ct = [self ptxCopiesFrom:b to:tt];
            NSString* cf = [self ptxCopiesFrom:b to:ff];
            if (!c || !ct || !cf)
                return nil;
            NSUInteger e = edge++;
            [s appendFormat:@"\t@%@ bra E%lu;\n%@\tbra.uni BB%lu;\nE%lu:\n%@\tbra.uni BB%lu;\n", c, (unsigned long)e, cf,
                            (unsigned long)[self.blockIndex[ff.name] unsignedIntegerValue], (unsigned long)e, ct,
                            (unsigned long)[self.blockIndex[tt.name] unsignedIntegerValue]];
            }
        else if (t.opcode == XTIROpReturn)
            {
            if (self.helperMode)
                {
                XTIROperand* rv = t.operands.count ? t.operands[0] : nil;
                XTIRType* rvt = !rv ? nil : rv.kind == XTIROperandKindUse ? [self typeOf:rv.valueId] : self.fn.returnType;
                if (rvt && rvt.kind != XTIRTypeKindMemory && rvt.kind != XTIRTypeKindVoid)
                    {
                    NSString* v = [self ptxOp:rv type:rvt];
                    NSString* pt = ptxRegType(rvt);
                    if (!v || !pt)
                        return nil;
                    [s appendFormat:@"\tst.param%@ [rv], %@;\n", pt, v];
                    }
                [s appendString:@"\tret;\n"];
                }
            else
                [s appendFormat:@"\tbra.uni %@;\n", endLabel];
            }
        // After a divide by zero has raised the flag: this work item stops, as
        // at its end, so the barriers and the reduction still run.
        else if (t.opcode == XTIROpUnreachable && self.usesDz && !self.helperMode)
            [s appendFormat:@"\tbra.uni %@;\n", endLabel];
        else
            return nil;
        }
    return s;
    }

- (void)ptxOrdinals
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
    }

- (void)ptxReset
    {
    self.def = [NSMutableDictionary dictionary];
    self.space = [NSMutableDictionary dictionary];
    self.bufferOf = [NSMutableDictionary dictionary];
    self.bufferFields = [NSMutableIndexSet indexSet];
    self.reductionFields = [NSMutableIndexSet indexSet];
    self.blockIndex = [NSMutableDictionary dictionary];
    self.globals = [NSMutableArray array];
    self.globalOf = [NSMutableDictionary dictionary];
    }

// A helper as a .func: scalars in and out, as .param values.
- (nullable NSString*)ptxHelper:(NSString*)name
    {
    [self ptxReset];
    if (![self analyse])
        return nil;
    [self ptxOrdinals];
    NSMutableArray<NSString*>* params = [NSMutableArray array];
    NSMutableString* loads = [NSMutableString string];
    for (NSUInteger k = 0; k + 1 < self.fn.paramTypes.count; k++)
        {
        NSString* t = ptxRegType(self.fn.paramTypes[k]);
        if (!t || [t isEqualToString:@".pred"])
            return nil;
        [params addObject:[NSString stringWithFormat:@".param %@ p%lu", t, (unsigned long)k]];
        [loads appendFormat:@"\t.reg %@ %%a%lu;\n\tld.param%@ %%a%lu, [p%lu];\n", t, (unsigned long)k, t,
                            (unsigned long)k, (unsigned long)k];
        }
    XTIRType* rt = self.fn.returnType;
    BOOL isVoid = !rt || rt.kind == XTIRTypeKindVoid || rt.kind == XTIRTypeKindMemory;
    NSString* rtt = isVoid ? nil : ptxRegType(rt);
    if (!isVoid && (!rtt || [rtt isEqualToString:@".pred"]))
        return nil;
    NSString* decls = [self ptxDecls];
    NSString* body = [self ptxBody:@""];
    if (!decls || !body || self.failed)
        return nil;
    NSMutableString* out = [NSMutableString string];
    [out appendFormat:@".func %@%@(%@)\n{\n", isVoid ? @"" : [NSString stringWithFormat:@"(.param %@ rv) ", rtt], name,
                      [params componentsJoinedByString:@", "]];
    [out appendString:@"\t.reg .b32 %k;\n\t.reg .b64 %x;\n\t.reg .f32 %fk;\n\t.reg .f64 %dk;\n"];
    [out appendString:loads];
    // A helper's own local arrays (a work item's array, #2161 era): declared
    // in its own frame, as the kernel's are at the top of par_kernel.
    for (NSNumber* k in [self.localBytes.allKeys sortedArrayUsingSelector:@selector(compare:)])
        [out appendFormat:@"\t.local .align 8 .b8 loc_%@[%@];\n", k, self.localBytes[k]];
    [out appendString:decls];
    [out appendString:body];
    [out appendString:@"}\n"];
    return out;
    }

- (nullable NSString*)ptxKernel
    {
    [self ptxReset];
    XTIRType* selfT = self.fn.paramTypes.count ? self.fn.paramTypes[0] : nil;
    self.objLayout = selfT.kind == XTIRTypeKindPtr ? selfT.pointeeType.layout : nil;
    if (!self.objLayout || self.objLayout.fields.count < 3 ||
        self.objLayout.fields[1].type.kind != XTIRTypeKindI64 || self.objLayout.fields[2].type.kind != XTIRTypeKindI64)
        return nil;
    if (![self analyse])
        return nil;
    [self ptxOrdinals];
    NSString* decls = [self ptxDecls];
    NSString* body = [self ptxBody:@"BODY_END"];
    if (!decls || !body || self.failed)
        return nil;

    NSArray<XTIRLayoutField*>* fl = self.objLayout.fields;
    NSMutableString* meta = [NSMutableString stringWithFormat:@"// xcpar ptx size=%u lo=%u hi=%u", self.objLayout.size,
                                                              fl[1].byteOffset, fl[2].byteOffset];
    // The block object and the range by value, as the launch's own
    // parameters (bug 645): two fewer copies to the device, each a blocking
    // call, on every run. Parameter space is 4 KB in all, so a large object
    // still goes the old way, through device memory.
    BOOL byval = self.objLayout.size <= 3072;
    NSMutableArray<NSString*>* params = byval
        ? [NSMutableArray arrayWithObjects:[NSString stringWithFormat:@".param .align 8 .b8 args[%u]", self.objLayout.size],
                                           @".param .align 8 .b8 span[24]", nil]
        : [NSMutableArray arrayWithObjects:@".param .u64 args", @".param .u64 span", nil];
    __block BOOL bad = NO;
    [self.bufferFields enumerateIndexesUsingBlock:^(NSUInteger k, BOOL* stop) {
        XTIRType* et = fl[k].type.pointeeType;
        if (!ptxMem(et))
            {
            bad = YES;
            *stop = YES;
            return;
            }
        [meta appendFormat:@" buf=%u:%lu:%u", fl[k].byteOffset, (unsigned long)(k - 3), et.byteWidth];
        [params addObject:[NSString stringWithFormat:@".param .u64 buf_%lu", (unsigned long)k]];
    }];
    for (NSUInteger gi = 0; gi < self.globals.count; gi++)
        {
        XTIRSymbol* g = [self.module symbolForName:self.globals[gi]];
        XTIRType* gt = g.globalType;
        XTIRType* et = gt.kind == XTIRTypeKindAgg ? gt.layout.fields.firstObject.type : gt;
        // An array of structs: the word it is held in (XTParWordStructs).
        if (XTParWordOf(et))
            et = XTParWordOf(et);
        if (!ptxMem(et))
            return nil;
        [meta appendFormat:@" glob=%@:%u", self.globals[gi], et.byteWidth];
        [params addObject:[NSString stringWithFormat:@".param .u64 glob_%lu", (unsigned long)gi]];
        }
    [meta appendString:[XTIRParMSL extraMeta]];
    NSMutableString* tail = [NSMutableString string];
    NSMutableString* dtail = [NSMutableString string];
    NSMutableString* ftail = [NSMutableString string];
    __block BOOL devred = self.redOps != nil && self.reductionFields.count > 0;
    // The fixed order (#2118): under accuracy, a float + or * reduction's
    // partials are folded 256 at a time, level by level, by the last
    // workgroup, as the CPU and the other GPUs do; one item a thread (the
    // header word `tree`). Other reductions keep their fold: their result is
    // exact in any order. As the port.
    __block BOOL tree = NO;
    if (devred && !self.fast)
        [self.reductionFields enumerateIndexesUsingBlock:^(NSUInteger k, BOOL* stop) {
          NSString* rop = self.redOps[@(k)];
          if ((fl[k].type.kind == XTIRTypeKindF32 || fl[k].type.kind == XTIRTypeKindF64) &&
              ([rop isEqualToString:@"+"] || [rop isEqualToString:@"*"]))
              tree = YES;
        }];
    [self.reductionFields enumerateIndexesUsingBlock:^(NSUInteger k, BOOL* stop) {
        XTIRType* t = fl[k].type;
        NSString* m = ptxMem(t);
        NSString* rt = ptxRegType(t);
        if (!m || !rt || [rt isEqualToString:@".pred"])
            {
            bad = YES;
            *stop = YES;
            return;
            }
        [meta appendFormat:@" red=%u:%u", fl[k].byteOffset, t.byteWidth];
        [params addObject:[NSString stringWithFormat:@".param .u64 red_%lu", (unsigned long)k]];
        NSString* tmp = [rt isEqualToString:@".b64"] ? @"%y" : [rt isEqualToString:@".f32"] ? @"%fk"
                      : [rt isEqualToString:@".f64"] ? @"%dk" : @"%k";
        // On the device (bug 645): this field's value from every thread of the
        // workgroup, through shared memory, combined in a fixed tree; thread 0
        // writes the workgroup's one partial at red_k + ctaid * width.
        NSString* rop = self.redOps[@(k)];
        NSString* tmp2 = [tmp stringByAppendingString:@"2"];
        NSString* step = rop ? ptxRedStep(rop, t, tmp, tmp, tmp2) : nil;
        if (!step)
            devred = NO;
        else
            {
            [dtail appendFormat:@"\tld.local.%@ %@, [%%stp+%u];\n\tst.shared.%@ [%%sha], %@;\n\tbar.sync 0;\n", m, tmp,
                                fl[k].byteOffset, m, tmp];
            for (unsigned sw = 128; sw >= 1; sw /= 2)
                [dtail appendFormat:@"\tsetp.ge.u32 %%pz, %%tx, %u;\n\t@%%pz bra RS_%lu_%u;\n"
                                    @"\tld.shared.%@ %@, [%%sha];\n\tld.shared.%@ %@, [%%sha+%u];\n%@"
                                    @"\tst.shared.%@ [%%sha], %@;\nRS_%lu_%u:\n\tbar.sync 0;\n",
                                    sw, (unsigned long)k, sw, m, tmp, m, tmp2, sw * 8, step, m, tmp,
                                    (unsigned long)k, sw];
            [dtail appendFormat:@"\tsetp.ne.u32 %%pz, %%tx, 0;\n\t@%%pz bra RN_%lu;\n\tld.shared.%@ %@, [%%shb];\n"
                                @"\tld.param.u64 %%x, [red_%lu];\n\tcvta.to.global.u64 %%x, %%x;\n"
                                @"\tmad.lo.u64 %%x, %%cta64, %u, %%x;\n\tst.global.%@ [%%x], %@;\nRN_%lu:\n\tbar.sync 0;\n",
                                (unsigned long)k, m, tmp, (unsigned long)k, t.byteWidth, m, tmp, (unsigned long)k];
            BOOL treeField = tree && (t.kind == XTIRTypeKindF32 || t.kind == XTIRTypeKindF64) &&
                             ([rop isEqualToString:@"+"] || [rop isEqualToString:@"*"]);
            if (treeField)
                {
                // The fixed order: while n > 1, each 256 partials (a missing
                // one the identity, -0.0 for + and 1.0 for *) by the tree into
                // slot b, level after level; slot 0 then holds the result.
                // bar.sync orders the block's global writes as well.
                BOOL f64 = t.kind == XTIRTypeKindF64;
                NSString* idv = [rop isEqualToString:@"+"] ? (f64 ? @"0d8000000000000000" : @"0f80000000")
                                                           : (f64 ? @"0d3FF0000000000000" : @"0f3F800000");
                unsigned long kk = (unsigned long)k;
                [ftail appendFormat:@"\tld.param.u64 %%x, [red_%lu];\n\tcvta.to.global.u64 %%x, %%x;\n\tmov.u32 %%tn, %%nc;\n"
                                    @"TL_%lu:\n\tsetp.le.u32 %%pz, %%tn, 1;\n\t@%%pz bra TE_%lu;\n"
                                    @"\tadd.u32 %%tm, %%tn, 255;\n\tshr.u32 %%tm, %%tm, 8;\n\tmov.u32 %%tb, 0;\n"
                                    @"TB_%lu:\n\tsetp.ge.u32 %%pz, %%tb, %%tm;\n\t@%%pz bra TN_%lu;\n"
                                    @"\tshl.b32 %%j, %%tb, 8;\n\tadd.u32 %%j, %%j, %%tx;\n"
                                    @"\tsetp.ge.u32 %%pz, %%j, %%tn;\n\t@%%pz bra TI_%lu;\n"
                                    @"\tmul.wide.u32 %%fa, %%j, %u;\n\tadd.u64 %%fa, %%fa, %%x;\n\tld.global.cg.%@ %@, [%%fa];\n"
                                    @"\tbra.uni TS_%lu;\nTI_%lu:\n\tmov%@ %@, %@;\nTS_%lu:\n\tst.shared.%@ [%%sha], %@;\n\tbar.sync 0;\n",
                                    kk, kk, kk, kk, kk, kk, t.byteWidth, m, tmp, kk, kk, rt, tmp, idv, kk, m, tmp];
                for (unsigned sw = 128; sw >= 1; sw /= 2)
                    [ftail appendFormat:@"\tsetp.ge.u32 %%pz, %%tx, %u;\n\t@%%pz bra TR_%lu_%u;\n"
                                        @"\tld.shared.%@ %@, [%%sha];\n\tld.shared.%@ %@, [%%sha+%u];\n%@"
                                        @"\tst.shared.%@ [%%sha], %@;\nTR_%lu_%u:\n\tbar.sync 0;\n",
                                        sw, kk, sw, m, tmp, m, tmp2, sw * 8, step, m, tmp, kk, sw];
                [ftail appendFormat:@"\tsetp.ne.u32 %%pz, %%tx, 0;\n\t@%%pz bra TW_%lu;\n\tld.shared.%@ %@, [%%shb];\n"
                                    @"\tmul.wide.u32 %%fa, %%tb, %u;\n\tadd.u64 %%fa, %%fa, %%x;\n\tst.global.%@ [%%fa], %@;\n"
                                    @"TW_%lu:\n\tbar.sync 0;\n\tadd.u32 %%tb, %%tb, 1;\n\tbra.uni TB_%lu;\n"
                                    @"TN_%lu:\n\tmov.u32 %%tn, %%tm;\n\tbra.uni TL_%lu;\nTE_%lu:\n\tbar.sync 0;\n",
                                    kk, m, tmp, t.byteWidth, m, tmp, kk, kk, kk, kk, kk];
                }
            else
                {
            // The last workgroup's fold of this field (bug 645): thread tx
            // combines partials tx, tx+256, … in that order, then the
            // threads holding one combine in the same fixed tree as above,
            // so the result does not depend on which workgroup came last.
            // The partials are other workgroups' writes, so they are read
            // past the L1 (ld.global.cg).
            [ftail appendFormat:@"\tld.param.u64 %%x, [red_%lu];\n\tcvta.to.global.u64 %%x, %%x;\n"
                                @"\tsetp.ge.u32 %%pz, %%tx, %%nc;\n\t@%%pz bra FA_%lu;\n"
                                @"\tmul.wide.u32 %%fa, %%tx, %u;\n\tadd.u64 %%fa, %%fa, %%x;\n\tld.global.cg.%@ %@, [%%fa];\n"
                                @"\tadd.u32 %%j, %%tx, 256;\nFL_%lu:\n\tsetp.ge.u32 %%pz, %%j, %%nc;\n\t@%%pz bra FS_%lu;\n"
                                @"\tmul.wide.u32 %%fa, %%j, %u;\n\tadd.u64 %%fa, %%fa, %%x;\n\tld.global.cg.%@ %@, [%%fa];\n%@"
                                @"\tadd.u32 %%j, %%j, 256;\n\tbra.uni FL_%lu;\nFS_%lu:\n\tst.shared.%@ [%%sha], %@;\nFA_%lu:\n\tbar.sync 0;\n",
                                (unsigned long)k, (unsigned long)k, t.byteWidth, m, tmp, (unsigned long)k,
                                (unsigned long)k, t.byteWidth, m, tmp2, step, (unsigned long)k, (unsigned long)k, m, tmp,
                                (unsigned long)k];
            for (unsigned sw = 128; sw >= 1; sw /= 2)
                [ftail appendFormat:@"\tsetp.ge.u32 %%pz, %%tx, %u;\n\t@%%pz bra FR_%lu_%u;\n"
                                    @"\tadd.u32 %%j, %%tx, %u;\n\tsetp.ge.u32 %%pz, %%j, %%nv;\n\t@%%pz bra FR_%lu_%u;\n"
                                    @"\tld.shared.%@ %@, [%%sha];\n\tld.shared.%@ %@, [%%sha+%u];\n%@"
                                    @"\tst.shared.%@ [%%sha], %@;\nFR_%lu_%u:\n\tbar.sync 0;\n",
                                    sw, (unsigned long)k, sw, sw, (unsigned long)k, sw, m, tmp, m, tmp2, sw * 8, step, m,
                                    tmp, (unsigned long)k, sw];
            [ftail appendFormat:@"\tsetp.ne.u32 %%pz, %%tx, 0;\n\t@%%pz bra FN_%lu;\n\tld.shared.%@ %@, [%%shb];\n"
                                @"\tst.global.%@ [%%x], %@;\nFN_%lu:\n\tbar.sync 0;\n",
                                (unsigned long)k, m, tmp, m, tmp, (unsigned long)k];
                }
            }
        [tail appendFormat:@"\tld.local.%@ %@, [%%stp+%u];\n\tld.param.u64 %%x, [red_%lu];\n\tcvta.to.global.u64 %%x, %%x;\n"
                           @"\tmad.lo.u64 %%x, %%tid64, %u, %%x;\n\tst.global.%@ [%%x], %@;\n",
                           m, tmp, fl[k].byteOffset, (unsigned long)k, t.byteWidth, m, tmp];
    }];
    if (bad)
        return nil;

    // The array reductions (#143): `arr=<off>:<bytes>:0` each, the array a
    // parameter after the reductions', updated in place with device atomics.
    for (NSUInteger k = 0; self.arrUsed && k < fl.count; k++)
        {
        if (![self.arrUsed containsIndex:k])
            continue;
        NSString* aw = [XTIRParMSL arrayReductionOf:k];
        if (!aw)
            return nil;
        long long count = XTParArrElems(aw);
        [meta appendFormat:@" arr=%u:%lld:%u", fl[k].byteOffset, count * 4, ptxArrTg(aw) ? 1u : 0u];
        [params addObject:[NSString stringWithFormat:@".param .u64 arr_%lu", (unsigned long)k]];
        }
    // The divide-by-zero flag word: the last parameter, so no other moves. The
    // host zeroes it, reads it after the launch, and stops the program when an
    // item raised it. As the port.
    if (self.usesDz)
        {
        [meta appendFormat:@" dz=%@", self.dzFile ?: @"?"];
        [meta appendString:[self dzList]];
        [params addObject:@".param .u64 xflag"];
        }
    NSMutableString* out = [NSMutableString string];
    if (devred)
        [meta appendString:tree ? @" devred devlast tree" : @" devred devlast"];
    if (byval)
        [meta appendString:@" byval"];
    if (self.fast)
        [meta appendString:@" fast"];
    [out appendFormat:@"%@\n.version 7.0\n.target sm_52\n.address_size 64\n", meta];
    // How many workgroups have finished: the last to arrive folds them all,
    // then puts it back to 0 for the next launch (a module global starts at 0).
    if (devred)
        [out appendString:@".global .align 4 .u32 par_done;\n"];
    for (NSUInteger ti = 0; ti < self.tables.count; ti++)
        {
        XTIRLayout* tl = nil;
        XTIRSymbol* g = [self tableSymbolNamed:self.tables[ti] layout:&tl];
        NSString* decl = g && tl ? ptxTableDecl(g, tl, ti) : nil;
        if (!decl)
            {
            [self because:[NSString stringWithFormat:@"it uses the global %@", ptxShownName(self.tables[ti])]];
            return nil;
            }
        [out appendString:decl];
        }
    for (NSString* h in self.helperText)
        [out appendString:h];
    [out appendFormat:@".visible .entry par_kernel(%@)\n{\n", [params componentsJoinedByString:@", "]];
    [out appendFormat:@"\t.local .align 8 .b8 st[%u];\n", self.objLayout.size];
    // The work item's own arrays, in the order first met.
    for (NSNumber* k in [self.localBytes.allKeys sortedArrayUsingSelector:@selector(compare:)])
        [out appendFormat:@"\t.local .align 8 .b8 loc_%@[%@];\n", k, self.localBytes[k]];
    if (devred)
        [out appendString:@"\t.shared .align 8 .b8 sh[2056];\n\t.reg .b64 %sha, %shb, %cta64, %y2, %fa;\n"
                          @"\t.reg .b32 %k2, %nc, %nv, %j;\n\t.reg .f32 %fk2;\n\t.reg .f64 %dk2;\n\t.reg .pred %pl;\n"];
    if (devred && tree)
        [out appendString:@"\t.reg .b32 %tn, %tm, %tb;\n"];
    [out appendString:@"\t.reg .b64 %stp, %ga, %gs, %lo, %hi, %end, %per, %tid64, %x, %y;\n"
                      @"\t.reg .b32 %gid, %k, %nt, %ct, %tx;\n\t.reg .f32 %fk;\n\t.reg .f64 %dk;\n\t.reg .pred %pz;\n"];
    [out appendString:[self ptxArrTgText:0]];
    if (self.usesDz)
        [out appendString:@"\t.reg .b64 %dzp;\n\t.reg .b32 %dzr, %dzk;\n\t.reg .pred %dzh;\n"];
    [out appendString:decls];
    [out appendString:byval ? @"\tmov.u64 %stp, st;\n"
                             : @"\tmov.u64 %stp, st;\n\tld.param.u64 %ga, [args];\n\tcvta.to.global.u64 %ga, %ga;\n"];
    // The block object into the thread's copy, eight bytes at a time (both
    // sides are 8-byte aligned: a device allocation and `.align 8`), then any
    // tail byte by byte. It was every byte singly: 32 load/store pairs a
    // thread for a typical block (bug 645).
    uint32_t q = 0;
    NSString* from = byval ? @"param" : @"global";
    NSString* base = byval ? @"args" : @"%ga";
    for (; q + 8 <= self.objLayout.size; q += 8)
        [out appendFormat:@"\tld.%@.u64 %%x, [%@+%u];\n\tst.local.u64 [%%stp+%u], %%x;\n", from, base, q, q];
    for (; q < self.objLayout.size; q++)
        [out appendFormat:@"\tld.%@.u8 %%k, [%@+%u];\n\tst.local.u8 [%%stp+%u], %%k;\n", from, base, q, q];
    if (byval)
        [out appendString:@"\tmov.u32 %ct, %ctaid.x;\n\tmov.u32 %nt, %ntid.x;\n\tmov.u32 %tx, %tid.x;\n"
                          @"\tmad.lo.u32 %gid, %ct, %nt, %tx;\n\tcvt.u64.u32 %tid64, %gid;\n"
                          @"\tld.param.u64 %lo, [span];\n\tld.param.u64 %end, [span+8];\n\tld.param.u64 %per, [span+16];\n"
                          @"\tmad.lo.u64 %lo, %tid64, %per, %lo;\n\tadd.s64 %hi, %lo, %per;\n\tmin.s64 %hi, %hi, %end;\n"];
    else
        [out appendString:@"\tld.param.u64 %gs, [span];\n\tcvta.to.global.u64 %gs, %gs;\n"
                          @"\tmov.u32 %ct, %ctaid.x;\n\tmov.u32 %nt, %ntid.x;\n\tmov.u32 %tx, %tid.x;\n"
                          @"\tmad.lo.u32 %gid, %ct, %nt, %tx;\n\tcvt.u64.u32 %tid64, %gid;\n"
                          @"\tld.global.u64 %lo, [%gs];\n\tld.global.u64 %end, [%gs+8];\n\tld.global.u64 %per, [%gs+16];\n"
                          @"\tmad.lo.u64 %lo, %tid64, %per, %lo;\n\tadd.s64 %hi, %lo, %per;\n\tmin.s64 %hi, %hi, %end;\n"];
    // No divide by zero yet in this thread (#1926). As the port.
    if (self.usesDz)
        [out appendString:@"\tcvt.u32.u64 %dzk, %lo;\n\tsetp.ne.u32 %dzh, %dzk, %dzk;\n"];
    [out appendFormat:@"\tst.local.u64 [%%stp+%u], %%lo;\n\tst.local.u64 [%%stp+%u], %%hi;\n", fl[1].byteOffset,
                      fl[2].byteOffset];
    [out appendString:[self ptxArrTgText:1]];
    [out appendString:@"\tsetp.ge.s64 %pz, %lo, %hi;\n\t@%pz bra BODY_END;\n"];
    [out appendString:body];
    if (devred)
        {
        // Every thread reaches every barrier: one past the range holds its
        // reductions' starting values, which leave the result unchanged.
        [out appendString:@"BODY_END:\n"];
        [out appendString:[self ptxArrTgText:2]];
        [out appendString:@"\tmov.u64 %shb, sh;\n\tmul.wide.u32 %sha, %tx, 8;\n\tadd.u64 %sha, %sha, %shb;\n"
                          @"\tcvt.u64.u32 %cta64, %ct;\n"];
        [out appendString:dtail];
        // Thread 0 makes its workgroup's partials visible, then counts it in;
        // the workgroup that brings the count to the total is the last, and
        // says so to its threads through the word after the tree's slots.
        [out appendString:@"\tmov.u32 %nc, %nctaid.x;\n\tmin.u32 %nv, %nc, 256;\n"
                          @"\tsetp.ne.u32 %pz, %tx, 0;\n\t@%pz bra FW;\n\tmembar.gl;\n"
                          @"\tmov.u64 %fa, par_done;\n\tatom.global.add.u32 %k, [%fa], 1;\n\tsub.u32 %j, %nc, 1;\n"
                          @"\tsetp.eq.u32 %pl, %k, %j;\n\tselp.u32 %k, 1, 0, %pl;\n\tst.shared.u32 [%shb+2048], %k;\n"
                          @"FW:\n\tbar.sync 0;\n\tld.shared.u32 %k, [%shb+2048];\n\tsetp.eq.u32 %pz, %k, 0;\n\t@%pz bra DONE;\n"
                          @"\tmembar.gl;\n"];
        [out appendString:ftail];
        [out appendString:@"\tsetp.ne.u32 %pz, %tx, 0;\n\t@%pz bra DONE;\n\tmov.u64 %fa, par_done;\n"
                          @"\tst.global.u32 [%fa], 0;\n"];
        }
    else
        {
        [out appendString:@"BODY_END:\n"];
        [out appendString:[self ptxArrTgText:2]];
        [out appendString:@"\tsetp.ge.s64 %pz, %lo, %end;\n\t@%pz bra DONE;\n"];
        [out appendString:tail];
        }
    [out appendString:@"DONE:\n\tret;\n}\n"];
    return byval ? ptxScalarReplace(out) : out;
    }

@end
