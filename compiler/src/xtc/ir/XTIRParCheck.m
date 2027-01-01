#import "XTIRParCheck.h"
#import "XTIRRuntimeRoles.h"
#import "XTIRType.h"
#import "XTIRLayout.h"
#import "XTIRModule.h"
#import "XTIRFunction.h"
#import "XTIRBlock.h"
#import "XTIRInsn.h"
#import "XTIROperand.h"
#import "XTIROpcode.h"
#import "XTIRValue.h"
#import "XTIRSymbol.h"
#import "XTDeclNodes.h"
#import "XTIRPrinter.h"
#import "XTIRParser.h"
#import "XTIROptPipeline.h"
#import "XTIROptTargetProfile.h"
#import "XTIROptInline.h"
#import "XTIROptRedundantLoadCSE.h"
#import "XTIROptIfConvert.h"
#import "XTIROptJumpThread.h"
#import "XTIROptDeadCode.h"
#import "XTIROptStrengthReduce.h"
#import "XTIROptConstOperandFold.h"
#import "XTIROptLICM.h"
#import "XTIROptStaticInitGuard.h"
#import "XTIROptSqrtIntrinsic.h"
#import "XTIROptBlockMerge.h"
#import "XTIROptFloatRange.h"
#import "XTIROptLoopRotate.h"
#import "XTIROptLoopUnrollVarTrip.h"

@interface XTIROptPipeline (ParKernels)
- (instancetype)initAtLevel:(NSInteger)level;
@end
#import "XTDiagnosticEngine.h"
#import "XTIRParMSL.h"

// What a kernel may call outside the program: the static-init once (the host
// has run it before any block starts), the bounds checks of a -fbounds-check
// build, block copies, and the maths every GPU has natively.
// A Trunc to 32 bits or more: the loop variable's own width. A cut to 8 or
// 16 bits wraps inside the range ((u8)i repeats every 256 items), so the
// index is not affine in i (#280). Mirrored in the port.
static BOOL parTruncWide(XTIRInsn* d)
    {
    XTIRType* t = d.result.type;
    return t.kind == XTIRTypeKindI32 || t.kind == XTIRTypeKindU32 || t.kind == XTIRTypeKindI64 || t.kind == XTIRTypeKindU64;
    }

// a * b fits comfortably in an int64: both under 2^31 in magnitude (#280).
static BOOL parMulOk(long long a, long long b)
    {
    long long lim = 2147483647LL;
    return a == 0 || b == 0 || (a <= lim && a >= -lim && b <= lim && b >= -lim);
    }

static NSSet<NSString*>* allowedExternals(void)
    {
    static NSSet<NSString*>* s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        s = [NSSet setWithArray:@[
            @"_xtc_sinit_run", @"_xt_check_bounds", @"_xt_check_bounds_end", @"_xt_check_bounds_n", @"_xt_check_object", @"_xt_check_vtbl", @"_xt_div_zero",
            @"memcpy", @"memmove", @"memset",
            @"sqrt", @"sqrtf", @"sin", @"sinf", @"cos", @"cosf", @"exp", @"expf",
            @"log", @"logf", @"pow", @"powf", @"floor", @"floorf", @"fma", @"fmaf",
            @"fabs", @"fabsf", @"abs", @"tanh", @"tanhf",
            @"atan", @"atanf", @"atan2", @"atan2f",
            @"_xm_sqrt", @"_xm_sqrtf", @"_xm_sin", @"_xm_sinf", @"_xm_cos", @"_xm_cosf",
            @"_xm_atan", @"_xm_atanf", @"_xm_atan2", @"_xm_atan2f",
            @"_xm_exp", @"_xm_expf", @"_xm_ln", @"_xm_lnf", @"_xm_pow", @"_xm_powf",
            @"_xm_tanh", @"_xm_tanhf"
        ]];
    });
    return s;
    }

BOOL XTIRParIsMathCallee(NSString* callee)
    {
    if ([callee hasPrefix:@"Math$"] || [callee hasPrefix:@"_xm_"])
        return YES;
    static NSSet<NSString*>* c;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        c = [NSSet setWithArray:@[
            @"sqrt", @"sqrtf", @"sin", @"sinf", @"cos", @"cosf", @"exp", @"expf",
            @"log", @"logf", @"pow", @"powf", @"floor", @"floorf", @"fma", @"fmaf",
            @"fabs", @"fabsf", @"abs", @"tanh", @"tanhf",
            @"atan", @"atanf", @"atan2", @"atan2f"
        ]];
    });
    return [c containsObject:callee];
    }

// The deterministic routine a maths call is printed as under
// :goal(accuracy) (#2107, #2145): Math.exp, ln, pow, tanh, sin, cos, atan and
// atan2 (and the C names exp/expf, log/logf, pow/powf, tanh/tanhf, sin/sinf,
// cos/cosf, atan/atanf, atan2/atan2f) for a float result as xcFdetExp,
// xcFdetLn, xcFdetPow, xcFdetTanh, xcFdetSin, xcFdetCos, xcFdetAtan,
// xcFdetAtan2, and for a double as xcFdetExp64 etc. (atan2's double routine
// is xcFdetAtan264; a GPU without double cannot print it, and the block
// stays on the CPU, which runs the same routine). nil for any other call,
// and for a pow or atan2 overload whose arguments are not two of the same
// float type: its wrapper body calls the routine with a converted argument.
// As the port's parDetMathName.
NSString* XTIRParDetMathName(NSString* callee, XTIRType* rt)
    {
    if (!rt || !XTIRParIsMathCallee(callee))
        return nil;
    BOOL d = rt.kind == XTIRTypeKindF64;
    BOOL f = rt.kind == XTIRTypeKindF32;
    if (!d && !f)
        return nil;
    NSString* m = callee;
    NSString* tail = @"";
    if ([m hasPrefix:@"Math$"])
        {
        m = [m substringFromIndex:5];
        NSRange r = [m rangeOfString:@"__"];
        if (r.location != NSNotFound)
            {
            tail = [m substringFromIndex:r.location + 2];
            m = [m substringToIndex:r.location];
            }
        }
    if ([m hasPrefix:@"_xm_"])
        m = [m substringFromIndex:4];
    if ([m hasSuffix:@"f"] && m.length > 3)
        m = [m substringToIndex:m.length - 1];
    BOOL oneOK = tail.length == 0 || [tail isEqualToString:(d ? @"double" : @"f")];
    if ([m isEqualToString:@"exp"])
        return oneOK ? (d ? @"xcFdetExp64" : @"xcFdetExp") : nil;
    if ([m isEqualToString:@"ln"] || [m isEqualToString:@"log"])
        return oneOK ? (d ? @"xcFdetLn64" : @"xcFdetLn") : nil;
    if ([m isEqualToString:@"tanh"])
        return oneOK ? (d ? @"xcFdetTanh64" : @"xcFdetTanh") : nil;
    if ([m isEqualToString:@"pow"])
        {
        if (tail.length > 0 && ![tail isEqualToString:(d ? @"double_double" : @"f_f")])
            return nil;
        return d ? @"xcFdetPow64" : @"xcFdetPow";
        }
    if ([m isEqualToString:@"sin"])
        return oneOK ? (d ? @"xcFdetSin64" : @"xcFdetSin") : nil;
    if ([m isEqualToString:@"cos"])
        return oneOK ? (d ? @"xcFdetCos64" : @"xcFdetCos") : nil;
    if ([m isEqualToString:@"atan"])
        return oneOK ? (d ? @"xcFdetAtan64" : @"xcFdetAtan") : nil;
    if ([m isEqualToString:@"atan2"])
        {
        if (tail.length > 0 && ![tail isEqualToString:(d ? @"double_double" : @"f_f")])
            return nil;
        return d ? @"xcFdetAtan264" : @"xcFdetAtan2";
        }
    return nil;
    }

// The maths intrinsics (par-blocks.md §2), as Math's methods: allowed by name
// without looking inside, because each target implements them its own way (in
// assembly on the 6502 and the 68000) and a GPU has every one natively.
static BOOL isMathIntrinsic(NSString* irName)
    {
    if (![irName hasPrefix:@"Math$"])
        return NO;
    NSString* m = [irName substringFromIndex:5];
    NSRange r = [m rangeOfString:@"__"];
    if (r.location != NSNotFound)
        m = [m substringToIndex:r.location];
    static NSSet<NSString*>* ok;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        ok = [NSSet setWithArray:@[ @"sqrt", @"sin", @"cos", @"exp", @"ln", @"pow", @"min", @"max",
                                    @"abs", @"floor", @"fma", @"atan", @"atan2" ]];
    });
    return [ok containsObject:m];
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

// A data global the block's kernel would name (glob=) that the block's
// gpuGlobal() cannot locate, or nil. That method knows only the globals the
// body names itself; one a helper uses arrives with the helper once the
// kernel's optimiser inlines it, and the run then refused the kernel ("a
// global the block cannot locate") with no warning at compile time.
// Compared as the run compares: the IR name against the method's string
// literals. The method is in the program's module (`module`); the kernel may
// be in the kernels' copy (`runModule`), which holds only what they need.
static NSString* _Nullable unlocatedGlobal(XTIRFunction* run, XTIRModule* runModule, XTIRModule* module, NSString* cls)
    {
    XTIRFunction* lookup = nil;
    NSString* want = [cls stringByAppendingString:@"$gpuGlobal"];
    for (XTIRFunction* g in module.functions)
        if ([g.name isEqualToString:want])
            lookup = g;
    if (!lookup)
        return nil;
    NSMutableSet<NSString*>* known = [NSMutableSet set];
    for (XTIRBlock* bb in lookup.blocks)
        for (XTIRInsn* i in bb.instructions)
            for (XTIROperand* op in i.operands)
                {
                XTIRSymbol* s = op.kind == XTIROperandKindSym ? [module symbolForId:op.symbolId] : nil;
                if (s.kind != XTIRSymbolKindStringLit)
                    continue;
                NSString* t = [[NSString alloc] initWithData:s.stringBytes ?: [NSData data] encoding:NSUTF8StringEncoding];
                while ([t hasSuffix:@"\0"])
                    t = [t substringToIndex:t.length - 1];
                if (t)
                    [known addObject:t];
                }
    for (XTIRBlock* bb in run.blocks)
        for (XTIRInsn* i in bb.instructions)
            {
            if (i.opcode != XTIROpAddrOf || !i.operands.count || i.operands[0].kind != XTIROperandKindSym)
                continue;
            XTIRSymbol* g = [runModule symbolForId:i.operands[0].symbolId];
            if (g.kind != XTIRSymbolKindDataGlobal || [g.name hasPrefix:@"__sinit_"] || [g.name hasPrefix:@"__sdata_"] ||
                [g.name hasSuffix:@"$init"])
                continue;
            if (![known containsObject:g.name])
                return g.name;
            }
    return nil;
    }

@interface XTIRParCheck ()
@property(nonatomic) XTIRModule* module;
// The block's fields holding tensors that are each a storage of their own
// (XTClassDeclNode parFreshTensors), for tensorDependenceIn:.
@property(nonatomic, nullable) NSSet<NSString*>* freshTensors;
@property(nonatomic) NSMutableDictionary<NSString*, XTIRFunction*>* fnByName;
@property(nonatomic) NSMutableSet<NSString*>* onStack;
@property(nonatomic) NSMutableDictionary<NSString*, NSString*>* verdict; // fn -> reason, @"" = clean
@end

// A grid's constant width and height for the block being checked (its
// placeholder's `gw=`/`gh=` words), read by readGridWords: below.
// An integer operand's value: an immediate, or a Const through any width
// changes. -1 when it is not one. As the port's parConstOperand.
static int64_t parConstOperand(XTIROperand* o, NSDictionary<NSNumber*, XTIRInsn*>* defs)
    {
    for (int depth = 0; depth < 8; depth++)
        {
        if (o.kind == XTIROperandKindImmI)
            return o.intValue;
        if (o.kind != XTIROperandKindUse)
            return -1;
        XTIRInsn* d = defs[@(o.valueId)];
        if (!d || d.operands.count != 1)
            return -1;
        if (d.opcode != XTIROpConst && d.opcode != XTIROpZExt && d.opcode != XTIROpSExt && d.opcode != XTIROpTrunc)
            return -1;
        o = d.operands[0];
        }
    return -1;
    }

// Every use of value `old` in fn becomes `to`.
static void parRewriteUses(XTIRFunction* fn, XTIRValueId old, XTIROperand* to)
    {
    void (^fix)(XTIRInsn*) = ^(XTIRInsn* n) {
      BOOL hit = NO;
      NSMutableArray<XTIROperand*>* ops = [NSMutableArray arrayWithCapacity:n.operands.count];
      for (XTIROperand* o in n.operands)
          {
          BOOL use = o.kind == XTIROperandKindUse && o.valueId == old;
          hit = hit || use;
          [ops addObject:use ? to : o];
          }
      if (hit)
          [n replaceOperands:ops];
    };
    for (XTIRBlock* b in fn.blocks)
        {
        for (XTIRInsn* n in b.phiNodes)
            fix(n);
        for (XTIRInsn* n in b.instructions)
            fix(n);
        if (b.terminator)
            fix(b.terminator);
        }
    }

// Each `Par.kept(n)` the parser put at a lifted loop's site becomes the
// answer: true where block n stays a block, false where par-check demoted it,
// so the branch not taken is dead code and goes. The call's memory result is
// its memory input. n is the site's number among the unit's par blocks, which
// each block's class records (parSite); the class's name ends in its number
// among its own file's blocks (#1795), another count once a unit has blocks
// from more than one file. As the port's parResolveKept.
static void parResolveKept(XTIRModule* module, NSSet<NSString*>* serial,
                           NSDictionary<NSString*, XTClassDeclNode*>* classDecls)
    {
    NSMutableSet<NSNumber*>* demoted = [NSMutableSet set];
    for (NSString* sn in serial)
        {
        NSUInteger site = classDecls[sn].parSite;
        if (site > 0)
            [demoted addObject:@(site - 1)];
        }
    for (XTIRFunction* fn in module.functions)
        {
        NSMutableDictionary<NSNumber*, XTIRInsn*>* defs = nil;
        for (XTIRBlock* b in fn.blocks)
            for (NSUInteger i = 0; i < b.instructions.count; i++)
                {
                XTIRInsn* c = b.instructions[i];
                if (c.opcode != XTIROpCall || c.operands.count != 3 || c.operands[0].kind != XTIROperandKindSym)
                    continue;
                if (![[module symbolForId:c.operands[0].symbolId].name isEqualToString:@"Par$kept"])
                    continue;
                if (!defs)
                    {
                    defs = [NSMutableDictionary dictionary];
                    for (XTIRBlock* db in fn.blocks)
                        for (XTIRInsn* d in db.instructions)
                            if (d.result)
                                defs[@(d.result.valueId)] = d;
                    }
                int64_t n = parConstOperand(c.operands[1], defs);
                if (n < 0)
                    continue;
                // Kept unless site n's block is one par-check made serial.
                BOOL keep = ![demoted containsObject:@(n)];
                XTIRInsn* k = [[XTIRInsn alloc] initWithOpcode:XTIROpConst
                                                        result:c.result
                                                      operands:@[ [XTIROperand immIWithType:[XTIRType boolType] value:keep ? 1 : 0] ]
                                                        dbgLoc:c.dbgLoc];
                b.instructions[i] = k;
                if (c.result)
                    defs[@(c.result.valueId)] = k;
                if (c.memoryResult)
                    parRewriteUses(fn, c.memoryResult.valueId, c.operands[2]);
                }
        }
    }

static int64_t gParGridW = 0;
static int64_t gParGridH = 0;
// The array reductions' fields (`a<field>=<op>;` words), read by
// readGridWords: below for the dependence test.
static NSMutableIndexSet* gParArrFields = nil;

/****************************************************************************\
|* Several trips of a GPU kernel's `while` per exit test (2026-11-01). A GPU
|* runs a group of lanes in step, and a loop whose lanes leave at different
|* trips (mandelbrot's escape test) pays for its per-lane control on every
|* trip: on the Pi 5's V3D some 25 of 33 instruction slots a trip. Here the
|* body is followed by trips-1 more trips, each the test and the body over
|* the values so far, a lane whose test fails keeping its values by a select:
|* the loop then tests once per `trips` trips and every lane ends with exactly
|* the values the plain loop gives it. Only a loop of one test block (phis and
|* pure work) and one body block, with no memory access or call in either: a
|* lane that has left still runs the copies. The kernel copy only; the CPU's
|* code is not touched. XTGPU_ESC_TRIPS=<n> sets the trips (1: off). As the
|* port's gpuEscapeTrips.
\****************************************************************************/
@interface XTIROptGpuEscapeTrips : NSObject <XTIROptPass>
@property(nonatomic) NSInteger trips;
// The functions whose loops it changed: a block's variant kernel is carried
// only when its run function is one of them.
@property(nonatomic, readonly) NSMutableSet<NSString*>* changed;
@end

/****************************************************************************\
|* A block's tensors in its kernel (the kernel module only, after inlining).
|* The CPU's run() indexes a captured tensor through its header: the
|* accessor, inlined, loads the storage from the tensor's field, the elements
|* from the storage, and the offset and strides from the header. No GPU can
|* follow the first two pointers, so the parser gives each captured tensor
|* hidden fields set at the site (XTParser+Blocks: `__par_<t>_d` the storage's
|* elements, `_n` its bytes, `_o` the offset, `_s<k>` the strides), and here
|* each load through the tensor's field becomes a load of its hidden field:
|* the elements are a buffer, the offset and strides scalars, and the kernel
|* indexes base[offset + sum of i_k * stride_k] as the CPU does. A use of the
|* header this does not know (the shape, under -fbounds-check; the tensor
|* passed to a call) leaves the kernel unprintable, and the block keeps the
|* CPU. The map, per run function: a tensor field's index -> its `_d`
|* field's. Mirrored in the port (Opt.parTensorFields).
\****************************************************************************/
@interface XTIROptParTensorFields : NSObject <XTIROptPass>
@end
static NSDictionary<NSString*, NSDictionary<NSNumber*, NSNumber*>*>* gParTensorFieldMap = nil;
// Per run function with tensor fields: YES when every use was rewritten.
static NSMutableDictionary<NSString*, NSNumber*>* gParTensorFieldOK = nil;
// #16: per block class, its rows' length K where every row buffer has one
// (gParRowsK), and K where its kernel walks the rows' elements (gParXGrid,
// the header's xgrid= word). The port's _parRowsK / _parXGrid.
static NSMutableDictionary<NSString*, NSNumber*>* gParRowsK = nil;
static NSMutableDictionary<NSString*, NSNumber*>* gParXGrid = nil;
// #143 3f: per block class, its narrow array reductions, "<field>:<bytes>:<s|u>"
// each, for the header's arrw= words. The port's _parArrW.
static NSMutableDictionary<NSString*, NSString*>* gParArrW = nil;



// Does the function, or one it calls, convert a 16-bit float (a call of
// FloatPack.xc's _xt_fpk_*)?
static BOOL XTParUsesFloatPack(XTIRModule* module, XTIRFunction* f, NSMutableSet<NSString*>* seen)
    {
    if (!f || [seen containsObject:f.name])
        return NO;
    [seen addObject:f.name];
    for (XTIRBlock* b in f.blocks)
        for (XTIRInsn* i in b.instructions)
            {
            if (i.opcode != XTIROpCall || !i.operands.count || i.operands[0].kind != XTIROperandKindSym)
                continue;
            XTIRSymbol* sym = [module symbolForId:i.operands[0].symbolId];
            if ([sym.name hasPrefix:@"_xt_fpk_"])
                return YES;
            if (sym.function && XTParUsesFloatPack(module, sym.function, seen))
                return YES;
            }
    return NO;
    }

// Does the function, or one it calls, compute in a pack whose values reach
// below float's normal range: a FloatPack call with 7 or more exponent bits
// (bf16, f16:pack(e7m8))? Its products and quotients, and bf16's own values,
// are subnormal floats there, which a GPU may flush to zero; such a block's
// kernels keep them (XTIRParMSL setKeepSubnormals:).
static BOOL XTParPackKeepsSubnormals(XTIRModule* module, XTIRFunction* f, NSMutableSet<NSString*>* seen)
    {
    if (!f || [seen containsObject:f.name])
        return NO;
    [seen addObject:f.name];
    NSMutableDictionary<NSNumber*, XTIRInsn*>* def = [NSMutableDictionary dictionary];
    for (XTIRBlock* b in f.blocks)
        for (XTIRInsn* i in b.instructions)
            if (i.result)
                def[@(i.result.valueId)] = i;
    for (XTIRBlock* b in f.blocks)
        for (XTIRInsn* i in b.instructions)
            {
            if (i.opcode != XTIROpCall || i.operands.count < 4 || i.operands[0].kind != XTIROperandKindSym)
                continue;
            XTIRSymbol* sym = [module symbolForId:i.operands[0].symbolId];
            if ([sym.name hasPrefix:@"_xt_fpk_"])
                {
                // [callee, value, e, m, ...]: the exponent bits, a constant.
                XTIROperand* e = i.operands[2];
                XTIRInsn* d = e.kind == XTIROperandKindUse ? def[@(e.valueId)] : nil;
                int64_t v = e.kind == XTIROperandKindImmI ? e.intValue
                          : (d && d.opcode == XTIROpConst && d.operands.count && d.operands[0].kind == XTIROperandKindImmI)
                              ? d.operands[0].intValue : 0;
                if (v >= 7)
                    return YES;
                continue;
                }
            if (sym.function && XTParPackKeepsSubnormals(module, sym.function, seen))
                return YES;
            }
    return NO;
    }

// A pack's spelling from the (e, m) or (e, m, k) a FloatPack call takes, as
// diagnostics write it: f16, bf16, f8, f4, or T:pack(eXmY[, kind]).
static NSString* XTParPackName(int64_t e, int64_t m, int64_t k)
    {
    if (k & 4)
        return @"f8:pack(ue8m0)";
    int64_t kind = k & 3;
    int64_t w = 1 + e + m;
    if (kind == 0 && e == 5 && m == 10)
        return @"f16";
    if (kind == 0 && e == 8 && m == 7)
        return @"bf16";
    if (kind == 1 && e == 4 && m == 3)
        return @"f8";
    if (kind == 2 && e == 2 && m == 1)
        return @"f4";
    // The kind is written when it is not the split's default: finite for f8's
    // e4m3, ieee for every other.
    int64_t def = (w == 8 && e == 4 && m == 3) ? 1 : 0;
    NSString* kn = kind == def ? @"" : kind == 0 ? @",ieee" : kind == 1 ? @",finite" : @",none";
    return [NSString stringWithFormat:@"f%lld:pack(e%lldm%lld%@)", (long long)w, (long long)e, (long long)m, kn];
    }

// The packs a block computes in, first met first (the function, then each
// one it calls where it calls it), into `names`.
static void XTParPackNames(XTIRModule* module, XTIRFunction* f, NSMutableSet<NSString*>* seen,
                           NSMutableArray<NSString*>* names)
    {
    if (!f || [seen containsObject:f.name])
        return;
    [seen addObject:f.name];
    NSMutableDictionary<NSNumber*, XTIRInsn*>* def = [NSMutableDictionary dictionary];
    for (XTIRBlock* b in f.blocks)
        for (XTIRInsn* i in b.instructions)
            if (i.result)
                def[@(i.result.valueId)] = i;
    int64_t (^num)(XTIROperand*) = ^int64_t(XTIROperand* o) {
        if (o.kind == XTIROperandKindImmI)
            return o.intValue;
        XTIRInsn* d = o.kind == XTIROperandKindUse ? def[@(o.valueId)] : nil;
        if (d && d.opcode == XTIROpConst && d.operands.count && d.operands[0].kind == XTIROperandKindImmI)
            return d.operands[0].intValue;
        return -1;
    };
    for (XTIRBlock* b in f.blocks)
        for (XTIRInsn* i in b.instructions)
            {
            if (i.opcode != XTIROpCall || !i.operands.count || i.operands[0].kind != XTIROperandKindSym)
                continue;
            XTIRSymbol* sym = [module symbolForId:i.operands[0].symbolId];
            NSString* nm = sym.name;
            if ([nm hasPrefix:@"_xt_fpk_unpack"] || [nm hasPrefix:@"_xt_fpk_pack_"])
                {
                // [callee, value, e, m, (k,) ...]; k for the kinds' routines.
                BOOL kinds = [nm hasSuffix:@"k"] && ![nm isEqualToString:@"_xt_fpk_unpack"];
                if (i.operands.count < (kinds ? 5u : 4u))
                    continue;
                int64_t e = num(i.operands[2]), m = num(i.operands[3]), k = kinds ? num(i.operands[4]) : 0;
                if (e < 0 || m < 0 || k < 0)
                    continue;
                NSString* n = XTParPackName(e, m, k);
                if (![names containsObject:n])
                    [names addObject:n];
                continue;
                }
            if (sym.function)
                XTParPackNames(module, sym.function, seen, names);
            }
    }

// ` packs=<a>+<b>`, the packs a block's kernels compute in by converting in
// the kernel (XC_PAR_REPORT says so when it runs on the GPU), or "".
static NSString* XTParPackWords(XTIRModule* module, XTIRFunction* f)
    {
    NSMutableArray<NSString*>* names = [NSMutableArray array];
    XTParPackNames(module, f, [NSMutableSet set], names);
    return names.count ? [@" packs=" stringByAppendingString:[names componentsJoinedByString:@"+"]] : @"";
    }

/****************************************************************************\
|* A matrix product, one element of C per work item (T4b). A block whose run
|* is exactly
|*
|*     s = 0.0;  for (k = 0; k < K; k++) s = s + A[..] * B[..];  C[..] = s;
|*
|* over a grid (x = i % W, y = i / W, or (i / W) % H), with each index an
|* offset plus x, y and k times captured integers or constants, gets the word
|*
|*     mm=<esz>,<A>,<B>,<C>,<W>,<H>,<K>,<oA>,<yA>,<kA>,<oB>,<kB>,<xB>,<oC>,<yC>,<xC>
|*
|* on every kernel's header line: the element size (4 or 8), the byte offsets
|* of the three pointer fields in the block object, then the grid width and
|* height (`-` when the block does not wrap y), the trip count, and each
|* array's offset and strides. A scalar is `@<offset>.<width>` for a captured
|* integer the object holds, or a decimal constant. The runtime then runs its
|* own tiled kernel over the block's buffers in place of the block's kernel
|* (ParGemmGpu.xc), computing each element as the same chain in k order from
|* +0.0. Anything else (another statement, a call, a second store, a
|* negative constant) leaves the word off and the block's own kernel runs.
|* Read from the function as lowered, before any pass. Mirrored in the port
|* (LowerPar.xc, parMatMulWords).
\****************************************************************************/
@interface XTParMM : NSObject
@property(nonatomic, strong) NSMutableDictionary<NSNumber*, XTIRInsn*>* def;
@property(nonatomic, strong) NSArray<XTIRLayoutField*>* fields;
@property(nonatomic) XTIRValueId kv;
@property(nonatomic) XTIRValueId iv;
@property(nonatomic) BOOL haveIv;
@property(nonatomic, copy, nullable) NSString* W;
@property(nonatomic, copy, nullable) NSString* H;
@property(nonatomic) BOOL yWraps;
@property(nonatomic) BOOL haveY;
@end
@implementation XTParMM

- (XTIROperand*)strip:(XTIROperand*)o
    {
    while (o.kind == XTIROperandKindUse)
        {
        XTIRInsn* d = self.def[@(o.valueId)];
        if (!d || d.operands.count != 1 || d.operands[0].kind != XTIROperandKindUse ||
            !(d.opcode == XTIROpZExt || d.opcode == XTIROpSExt || d.opcode == XTIROpTrunc || d.opcode == XTIROpBitcast))
            break;
        o = d.operands[0];
        }
    return o;
    }

// An integer constant in [0, 2^31 - 1), or -1.
- (int64_t)constOf:(XTIROperand*)o
    {
    o = [self strip:o];
    int64_t v = -1;
    if (o.kind == XTIROperandKindImmI)
        v = o.intValue;
    XTIRInsn* d = o.kind == XTIROperandKindUse ? self.def[@(o.valueId)] : nil;
    if (d && d.opcode == XTIROpConst && d.operands.count == 1 && d.operands[0].kind == XTIROperandKindImmI)
        v = d.operands[0].intValue;
    return v >= 0 && v < 2147483647 ? v : -1;
    }

// The field number k of `Load (FieldAddr self, #k)`, or -1.
- (NSInteger)fieldLoaded:(XTIROperand*)o
    {
    XTIRInsn* ld = o.kind == XTIROperandKindUse ? self.def[@(o.valueId)] : nil;
    if (!ld || ld.opcode != XTIROpLoad || ld.operands.count < 1 || ld.operands[0].kind != XTIROperandKindUse)
        return -1;
    XTIRInsn* fa = self.def[@(ld.operands[0].valueId)];
    if (!fa || fa.opcode != XTIROpFieldAddr || fa.operands.count < 2 || fa.operands[0].kind != XTIROperandKindUse ||
        fa.operands[0].valueId != 0 || fa.operands[1].kind != XTIROperandKindImmI)
        return -1;
    NSInteger k = (NSInteger)fa.operands[1].intValue;
    return k >= 0 && k < (NSInteger)self.fields.count ? k : -1;
    }

// A scalar the kernel can read: `@<offset>.<width>` for a captured integer,
// a decimal for a constant, or nil.
- (nullable NSString*)scalarOf:(XTIROperand*)o
    {
    o = [self strip:o];
    int64_t c = [self constOf:o];
    if (c >= 0)
        return [NSString stringWithFormat:@"%lld", (long long)c];
    NSInteger k = [self fieldLoaded:o];
    if (k < 0)
        return nil;
    XTIRTypeKind t = self.def[@(o.valueId)].result.type.kind;
    if (!(t == XTIRTypeKindI32 || t == XTIRTypeKindU32 || t == XTIRTypeKindI64 || t == XTIRTypeKindU64))
        return nil;
    return [NSString stringWithFormat:@"@%u.%u", self.fields[k].byteOffset, XTIRTypeKindByteWidth(t)];
    }

// The work item's index the grid's x and y come from: the same value and the
// same width (and height) everywhere they are spelled.
- (BOOL)gridFrom:(XTIROperand*)i width:(XTIROperand*)w height:(nullable XTIROperand*)h y:(BOOL)y
    {
    i = [self strip:i];
    NSString* ws = [self scalarOf:w];
    NSString* hs = h ? [self scalarOf:h] : nil;
    if (i.kind != XTIROperandKindUse || !ws || (h && !hs))
        return NO;
    XTIRInsn* p = self.def[@(i.valueId)];
    if (!p || p.opcode != XTIROpPhi)
        return NO;
    if (self.haveIv && (self.iv != i.valueId || ![self.W isEqualToString:ws]))
        return NO;
    self.haveIv = YES;
    self.iv = i.valueId;
    self.W = ws;
    if (y)
        {
        if (self.haveY && (self.yWraps != (h != nil) || (h && ![self.H isEqualToString:hs])))
            return NO;
        self.haveY = YES;
        self.yWraps = h != nil;
        self.H = hs;
        }
    return YES;
    }

// 'k', 'x' or 'y' for the loop's counter and the grid's coordinates, else 0.
- (unichar)varOf:(XTIROperand*)o
    {
    o = [self strip:o];
    if (o.kind != XTIROperandKindUse)
        return 0;
    if (o.valueId == self.kv)
        return 'k';
    XTIRInsn* d = self.def[@(o.valueId)];
    if (d && d.opcode == XTIROpURem && d.operands.count == 2)
        {
        XTIROperand* a = [self strip:d.operands[0]];
        XTIRInsn* q = a.kind == XTIROperandKindUse ? self.def[@(a.valueId)] : nil;
        if (q && q.opcode == XTIROpUDiv && q.operands.count == 2)
            return [self gridFrom:q.operands[0] width:q.operands[1] height:d.operands[1] y:YES] ? 'y' : 0;
        return [self gridFrom:d.operands[0] width:d.operands[1] height:nil y:NO] ? 'x' : 0;
        }
    if (d && d.opcode == XTIROpUDiv && d.operands.count == 2)
        return [self gridFrom:d.operands[0] width:d.operands[1] height:nil y:YES] ? 'y' : 0;
    return 0;
    }

// An index as an offset plus x, y and k each times a scalar, into terms
// ("k" to its scalar, "o" to the offset). NO for anything else.
- (BOOL)linear:(XTIROperand*)o into:(NSMutableDictionary<NSString*, NSString*>*)terms
    {
    o = [self strip:o];
    unichar v = [self varOf:o];
    if (v)
        {
        NSString* key = [NSString stringWithCharacters:&v length:1];
        if (terms[key])
            return NO;
        terms[key] = @"1";
        return YES;
        }
    NSString* s = [self scalarOf:o];
    if (s)
        {
        if (terms[@"o"])
            return NO;
        terms[@"o"] = s;
        return YES;
        }
    XTIRInsn* d = o.kind == XTIROperandKindUse ? self.def[@(o.valueId)] : nil;
    if (!d || d.operands.count != 2)
        return NO;
    if (d.opcode == XTIROpAdd)
        return [self linear:d.operands[0] into:terms] && [self linear:d.operands[1] into:terms];
    unichar v0 = [self varOf:d.operands[0]];
    unichar v1 = [self varOf:d.operands[1]];
    NSString* scale = nil;
    unichar var = 0;
    if (d.opcode == XTIROpMul)
        {
        if (v0 && !v1)
            {
            var = v0;
            scale = [self scalarOf:d.operands[1]];
            }
        else if (v1 && !v0)
            {
            var = v1;
            scale = [self scalarOf:d.operands[0]];
            }
        }
    else if (d.opcode == XTIROpShl && v0)
        {
        int64_t n = [self constOf:d.operands[1]];
        var = v0;
        scale = n >= 0 && n < 31 ? [NSString stringWithFormat:@"%lld", 1LL << n] : nil;
        }
    if (!var || !scale)
        return NO;
    NSString* key = [NSString stringWithCharacters:&var length:1];
    if (terms[key])
        return NO;
    terms[key] = scale;
    return YES;
    }

// The pointer field an element address is into, its index as terms, or -1.
- (NSInteger)array:(XTIROperand*)addr elem:(XTIRTypeKind)fk terms:(NSMutableDictionary<NSString*, NSString*>*)terms
    {
    XTIRInsn* ea = addr.kind == XTIROperandKindUse ? self.def[@(addr.valueId)] : nil;
    if (!ea || ea.opcode != XTIROpElementAddr || ea.operands.count != 2)
        return -1;
    NSInteger k = [self fieldLoaded:ea.operands[0]];
    if (k < 0)
        return -1;
    XTIRType* t = self.fields[k].type;
    if (t.kind != XTIRTypeKindPtr || t.pointeeType.kind != fk)
        return -1;
    return [self linear:ea.operands[1] into:terms] ? k : -1;
    }

@end

static NSString* XTParMatMulWords(XTIRFunction* f)
    {
    XTIRType* selfT = f.paramTypes.count ? f.paramTypes[0] : nil;
    XTIRLayout* lay = selfT.kind == XTIRTypeKindPtr ? selfT.pointeeType.layout : nil;
    if (!lay || lay.fields.count < 3)
        return @"";
    XTParMM* m = [XTParMM new];
    m.def = [NSMutableDictionary dictionary];
    m.fields = lay.fields;
    NSMutableDictionary<NSNumber*, XTIRBlock*>* blockOf = [NSMutableDictionary dictionary];
    XTIRInsn* store = nil;
    XTIRBlock* storeBlk = nil;
    NSUInteger stores = 0, conds = 0;
    for (XTIRBlock* b in f.blocks)
        {
        NSMutableArray<XTIRInsn*>* all = [NSMutableArray arrayWithArray:b.phiNodes];
        [all addObjectsFromArray:b.instructions];
        if (b.terminator)
            [all addObject:b.terminator];
        for (XTIRInsn* i in all)
            {
            switch (i.opcode)
                {
                case XTIROpPhi: case XTIROpConst: case XTIROpFieldAddr: case XTIROpLoad: case XTIROpElementAddr:
                case XTIROpZExt: case XTIROpSExt: case XTIROpTrunc: case XTIROpBitcast: case XTIROpAdd:
                case XTIROpMul: case XTIROpShl: case XTIROpURem: case XTIROpUDiv: case XTIROpFMul: case XTIROpFAdd:
                case XTIROpICmp: case XTIROpBranch: case XTIROpReturn: case XTIROpFpExt:
                    break;
                case XTIROpStore:
                    stores++;
                    store = i;
                    storeBlk = b;
                    break;
                case XTIROpCondBranch:
                    conds++;
                    break;
                default:
                    return @"";
                }
            if (i.result)
                {
                m.def[@(i.result.valueId)] = i;
                blockOf[@(i.result.valueId)] = b;
                }
            }
        }
    if (stores != 1 || conds != 2 || store.operands.count != 3 || store.operands[1].kind != XTIROperandKindUse)
        return @"";
    // The stored value: the k loop's sum, a phi of +0.0 and the add.
    XTIRInsn* sPhi = m.def[@(store.operands[1].valueId)];
    XTIRTypeKind fk = sPhi.result.type.kind;
    if (!sPhi || sPhi.opcode != XTIROpPhi || sPhi.operands.count != 4 || !(fk == XTIRTypeKindF32 || fk == XTIRTypeKindF64))
        return @"";
    XTIRBlock* zBlk = nil;
    XTIRBlock* lBlk = nil;
    XTIRInsn* fadd = nil;
    for (NSUInteger q = 0; q < 4; q += 2)
        {
        XTIROperand* v = sPhi.operands[q + 1];
        XTIRInsn* d = v.kind == XTIROperandKindUse ? m.def[@(v.valueId)] : nil;
        // `double s = 0.0` is the f32 constant widened.
        XTIRInsn* z = d;
        if (z && z.opcode == XTIROpFpExt && z.result.type.kind == fk && z.operands.count == 1 &&
            z.operands[0].kind == XTIROperandKindUse)
            z = m.def[@(z.operands[0].valueId)];
        BOOL zero = v.kind == XTIROperandKindImmF ? v.floatRawBytes == 0
                  : (z && z.opcode == XTIROpConst && (z == d ? z.result.type.kind == fk : YES) && z.operands.count == 1 &&
                     z.operands[0].kind == XTIROperandKindImmF && z.operands[0].floatRawBytes == 0);
        if (zero && !zBlk)
            zBlk = sPhi.operands[q].blockRef;
        else if (d && d.opcode == XTIROpFAdd && !fadd)
            {
            fadd = d;
            lBlk = sPhi.operands[q].blockRef;
            }
        }
    if (!zBlk || !fadd || fadd.operands.count != 2)
        return @"";
    XTIROperand* prod = nil;
    for (NSUInteger q = 0; q < 2; q++)
        if (fadd.operands[q].kind == XTIROperandKindUse && fadd.operands[q].valueId == sPhi.result.valueId &&
            fadd.operands[1 - q].kind == XTIROperandKindUse)
            prod = fadd.operands[1 - q];
    XTIRInsn* mul = prod ? m.def[@(prod.valueId)] : nil;
    if (!mul || mul.opcode != XTIROpFMul || mul.operands.count != 2 || mul.result.type.kind != fk)
        return @"";
    XTIRInsn* ld[2];
    for (NSUInteger q = 0; q < 2; q++)
        {
        XTIROperand* o = mul.operands[q];
        ld[q] = o.kind == XTIROperandKindUse ? m.def[@(o.valueId)] : nil;
        if (!ld[q] || ld[q].opcode != XTIROpLoad || ld[q].result.type.kind != fk || ld[q].operands.count < 1)
            return @"";
        }
    // The k loop: its header holds the sum's phi and the counter's, and
    // tests the counter against K; the body adds and branches back; the store
    // follows the loop.
    XTIRBlock* H = blockOf[@(sPhi.result.valueId)];
    if (!H || H.phiNodes.count != 2)
        return @"";
    XTIRInsn* kPhi = H.phiNodes[0] == sPhi ? H.phiNodes[1] : H.phiNodes[0];
    if (kPhi.operands.count != 4)
        return @"";
    XTIROperand* kInit = nil;
    XTIROperand* kNext = nil;
    for (NSUInteger q = 0; q < 4; q += 2)
        {
        if (kPhi.operands[q].blockRef == zBlk)
            kInit = kPhi.operands[q + 1];
        else if (kPhi.operands[q].blockRef == lBlk)
            kNext = kPhi.operands[q + 1];
        }
    if (!kInit || !kNext || [m constOf:kInit] != 0)
        return @"";
    m.kv = kPhi.result.valueId;
    XTIROperand* kn = [m strip:kNext];
    XTIRInsn* inc = kn.kind == XTIROperandKindUse ? m.def[@(kn.valueId)] : nil;
    if (!inc || inc.opcode != XTIROpAdd || inc.operands.count != 2)
        return @"";
    BOOL incOk = NO;
    for (NSUInteger q = 0; q < 2; q++)
        {
        XTIROperand* a = [m strip:inc.operands[q]];
        if (a.kind == XTIROperandKindUse && a.valueId == m.kv && [m constOf:inc.operands[1 - q]] == 1)
            incOk = YES;
        }
    XTIRInsn* br = H.terminator;
    if (!incOk || !br || br.opcode != XTIROpCondBranch || br.operands.count != 3 ||
        br.operands[0].kind != XTIROperandKindUse || br.operands[1].blockRef != lBlk || br.operands[2].blockRef != storeBlk)
        return @"";
    XTIRInsn* cmp = m.def[@(br.operands[0].valueId)];
    if (!cmp || cmp.opcode != XTIROpICmp || cmp.operands.count != 2 ||
        !(cmp.predicate == XTIRICmpULT || cmp.predicate == XTIRICmpSLT))
        return @"";
    XTIROperand* c0 = [m strip:cmp.operands[0]];
    NSString* K = [m scalarOf:cmp.operands[1]];
    XTIRInsn* back = lBlk.terminator;
    if (c0.kind != XTIROperandKindUse || c0.valueId != m.kv || !K || !back || back.opcode != XTIROpBranch ||
        back.operands.count != 1 || back.operands[0].blockRef != H)
        return @"";
    // The three arrays and their indices.
    NSMutableDictionary<NSString*, NSString*>* P = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString*, NSString*>* Q = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString*, NSString*>* C = [NSMutableDictionary dictionary];
    NSInteger fp = [m array:ld[0].operands[0] elem:fk terms:P];
    NSInteger fq = [m array:ld[1].operands[0] elem:fk terms:Q];
    NSInteger fc = [m array:store.operands[0] elem:fk terms:C];
    if (fp < 0 || fq < 0 || fc < 0 || !m.haveIv)
        return @"";
    // A is the one without x.
    if (P[@"x"] && !Q[@"x"])
        {
        NSMutableDictionary<NSString*, NSString*>* tq = P;
        P = Q;
        Q = tq;
        NSInteger tf = fp;
        fp = fq;
        fq = tf;
        }
    if (P[@"x"] || Q[@"y"] || !P[@"k"] || !Q[@"k"] || C[@"k"] || !C[@"x"] || !C[@"y"] || fc == fp || fc == fq)
        return @"";
    // The work item's counter starts at the run's lo and steps by one.
    XTIRInsn* ivPhi = m.def[@(m.iv)];
    if (ivPhi.operands.count != 4)
        return @"";
    BOOL fromLo = NO, steps = NO;
    for (NSUInteger q = 0; q < 4; q += 2)
        {
        XTIROperand* v = [m strip:ivPhi.operands[q + 1]];
        if ([m fieldLoaded:v] == 1)
            fromLo = YES;
        XTIRInsn* a = v.kind == XTIROperandKindUse ? m.def[@(v.valueId)] : nil;
        if (a && a.opcode == XTIROpAdd && a.operands.count == 2)
            for (NSUInteger r = 0; r < 2; r++)
                {
                XTIROperand* x = [m strip:a.operands[r]];
                if (x.kind == XTIROperandKindUse && x.valueId == m.iv && [m constOf:a.operands[1 - r]] == 1)
                    steps = YES;
                }
        }
    if (!fromLo || !steps)
        return @"";
    NSString* (^t)(NSDictionary<NSString*, NSString*>*, NSString*) =
        ^NSString*(NSDictionary<NSString*, NSString*>* d, NSString* key) {
            return d[key] ?: @"0";
        };
    return [NSString stringWithFormat:@" mm=%u,%u,%u,%u,%@,%@,%@,%@,%@,%@,%@,%@,%@,%@,%@,%@",
                                      XTIRTypeKindByteWidth(fk), lay.fields[fp].byteOffset, lay.fields[fq].byteOffset,
                                      lay.fields[fc].byteOffset, m.W, m.yWraps ? m.H : @"-", K, t(P, @"o"), t(P, @"y"),
                                      t(P, @"k"), t(Q, @"o"), t(Q, @"k"), t(Q, @"x"), t(C, @"o"), t(C, @"y"), t(C, @"x")];
    }

// The f4 element addresses the lowering formed: each ElementAddr instruction
// to the element index it came from.
static NSMapTable<XTIRInsn*, XTIRValue*>* XTIRF4Elements(void)
    {
    static NSMapTable* m;
    static dispatch_once_t o;
    dispatch_once(&o, ^{
      m = [NSMapTable mapTableWithKeyOptions:NSPointerFunctionsStrongMemory | NSPointerFunctionsObjectPointerPersonality
                                valueOptions:NSPointerFunctionsStrongMemory];
    });
    return m;
    }

XTIRValue* _Nullable XTIRF4ElementIndex(XTIRInsn* ea)
    {
    NSMapTable* m = XTIRF4Elements();
    @synchronized(m)
        {
        return m.count ? [m objectForKey:ea] : nil;
        }
    }

void XTIRF4NoteElement(XTIRInsn* ea, XTIRValue* idx)
    {
    NSMapTable* m = XTIRF4Elements();
    @synchronized(m)
        {
        [m setObject:idx forKey:ea];
        }
    }

// Does the function, or one it calls, use a tensor (a call of one of the
// tensor classes' methods, `__tensor_<T>_<R>$…`, XTParser+Tensors.m)? GPU
// kernels take no tensor yet, so such a block runs on the CPU. Mirrored in
// the port (parTouchesTensor).
static BOOL XTParTouchesTensor(XTIRModule* module, XTIRFunction* f, NSMutableSet<NSString*>* seen)
    {
    if (!f || [seen containsObject:f.name])
        return NO;
    [seen addObject:f.name];
    for (XTIRBlock* b in f.blocks)
        for (XTIRInsn* i in b.instructions)
            {
            if (i.opcode != XTIROpCall || !i.operands.count || i.operands[0].kind != XTIROperandKindSym)
                continue;
            XTIRSymbol* sym = [module symbolForId:i.operands[0].symbolId];
            if ([sym.name hasPrefix:@"__tensor_"])
                return YES;
            if (sym.function && XTParTouchesTensor(module, sym.function, seen))
                return YES;
            }
    return NO;
    }

// The block-scaled tensor class (`__tensor_mx_…`, XTParser+Tensors.m) the
// function, or one it calls, writes elements of (its `_set` or
// `__putBlock`); "" when only the routines that write (`_xt_mx_write`,
// `_xt_mx_put`, `_xt_mx_store`, TensorStorage.xc) show; nil for none. A
// write re-rounds a whole block, which two work items could share, so a par
// block that writes one runs serially; reading one is a block's own
// business. Mirrored in the port (parMxTensorIn).
static NSString* _Nullable XTParMxTensorIn(XTIRModule* module, XTIRFunction* f, NSMutableSet<NSString*>* seen)
    {
    if (!f || [seen containsObject:f.name])
        return nil;
    [seen addObject:f.name];
    NSString* found = nil;
    for (XTIRBlock* b in f.blocks)
        for (XTIRInsn* i in b.instructions)
            {
            if (i.opcode != XTIROpCall || !i.operands.count || i.operands[0].kind != XTIROperandKindSym)
                continue;
            XTIRSymbol* sym = [module symbolForId:i.operands[0].symbolId];
            NSString* nm = sym.name;
            NSRange d = [nm rangeOfString:@"$"];
            if ([nm hasPrefix:@"__tensor_mx_"] && d.location != NSNotFound &&
                ([nm hasSuffix:@"$_set"] || [nm hasSuffix:@"$__putBlock"]))
                return [nm substringToIndex:d.location];
            if ([nm isEqualToString:@"_xt_mx_write"] || [nm isEqualToString:@"_xt_mx_put"] || [nm isEqualToString:@"_xt_mx_store"])
                found = @"";
            else if (!found && sym.function)
                found = XTParMxTensorIn(module, sym.function, seen);
            if (found.length)
                return found;
            }
    return found;
    }

// The first maths function f calls whose GPU versions differ from the CPU's
// library (now only tan, any overload), shown as the source names it, or nil.
// exp, ln, pow, sin, cos, atan and atan2 are no longer here: under
// :goal(accuracy) a GPU runs the deterministic routines (#2107, #2145), and
// the printers say when they cannot.
// Mirrored in the port (parTranscendentalIn).
static NSString* _Nullable XTParTranscendentalIn(XTIRModule* module, XTIRFunction* f)
    {
    for (XTIRBlock* b in f.blocks)
        for (XTIRInsn* i in b.instructions)
            {
            if (i.opcode != XTIROpCall || !i.operands.count || i.operands[0].kind != XTIROperandKindSym)
                continue;
            NSString* n = [module symbolForId:i.operands[0].symbolId].name;
            if (![n hasPrefix:@"Math$"])
                continue;
            NSString* m = [n substringFromIndex:5];
            NSRange r = [m rangeOfString:@"__"];
            if (r.location != NSNotFound)
                m = [m substringToIndex:r.location];
            if ([@[ @"tan" ] containsObject:m])
                return [@"Math." stringByAppendingString:m];
            }
    return nil;
    }

// Does the function write f4 tensor elements (a call of an f4 tensor class's
// `_set`)? Mirrored in the port (parWritesF4Tensor).
static BOOL XTParWritesF4Tensor(XTIRModule* module, XTIRFunction* f)
    {
    for (XTIRBlock* b in f.blocks)
        for (XTIRInsn* i in b.instructions)
            {
            if (i.opcode != XTIROpCall || !i.operands.count || i.operands[0].kind != XTIROperandKindSym)
                continue;
            NSString* n = [module symbolForId:i.operands[0].symbolId].name;
            if ([n hasPrefix:@"__tensor_f4_"] && [n hasSuffix:@"$_set"])
                return YES;
            }
    return NO;
    }

// The parity each chunk of a block writing f4 arrays starts on, so that no
// two threads share a byte (`pairs=<p>` on its header line, Par.cut): 0 for
// the work items k * i + c, k odd and c even, 1 for c odd; 2 to run on one
// thread, where the writes cannot be placed; -1 when no write constrains it.
// Set by dependenceIn:, by block in checkModule:.
static NSInteger gParF4Pair = -1;
static NSString* const XTParSmallFloatWhy = @"it writes f4 array elements, two to a byte, at places its work items cannot keep to whole bytes";
static NSMutableDictionary<NSString*, NSNumber*>* gParPairs = nil;

@implementation XTIROptParTensorFields

- (NSString*)passName
    {
    return @"par-tensor-fields";
    }

- (NSInteger)minOptLevel
    {
    return 0;
    }

// The instructions (phis, body, terminator) that use value v.
static NSArray<XTIRInsn*>* ptfUsers(XTIRFunction* fn, XTIRValueId v)
    {
    NSMutableArray<XTIRInsn*>* out = [NSMutableArray array];
    for (XTIRBlock* b in fn.blocks)
        {
        NSMutableArray<XTIRInsn*>* all = [NSMutableArray arrayWithArray:b.phiNodes];
        [all addObjectsFromArray:b.instructions];
        if (b.terminator)
            [all addObject:b.terminator];
        for (XTIRInsn* i in all)
            for (XTIROperand* o in i.operands)
                if (o.kind == XTIROperandKindUse && o.valueId == v)
                    {
                    [out addObject:i];
                    break;
                    }
        }
    return out;
    }

// Every use of value from, in every instruction, becomes a use of to.
static void ptfReplaceUses(XTIRFunction* fn, XTIRValueId from, XTIRValueId to)
    {
    for (XTIRBlock* b in fn.blocks)
        {
        NSMutableArray<XTIRInsn*>* all = [NSMutableArray arrayWithArray:b.phiNodes];
        [all addObjectsFromArray:b.instructions];
        if (b.terminator)
            [all addObject:b.terminator];
        for (XTIRInsn* i in all)
            {
            BOOL hit = NO;
            NSMutableArray<XTIROperand*>* ops = [NSMutableArray array];
            for (XTIROperand* o in i.operands)
                {
                if (o.kind == XTIROperandKindUse && o.valueId == from)
                    {
                    [ops addObject:[XTIROperand useWithValueId:to]];
                    hit = YES;
                    }
                else
                    [ops addObject:o];
                }
            if (hit)
                [i replaceOperands:ops];
            }
        }
    }

// The block holding instruction i.
static XTIRBlock* _Nullable ptfBlockOf(XTIRFunction* fn, XTIRInsn* i)
    {
    for (XTIRBlock* b in fn.blocks)
        if ([b.instructions indexOfObjectIdenticalTo:i] != NSNotFound)
            return b;
    return nil;
    }

// v's constant value, through Const and integer widenings and narrowings.
static BOOL ptfConst(NSDictionary<NSNumber*, XTIRInsn*>* defs, XTIROperand* o, int64_t* out)
    {
    if (o.kind == XTIROperandKindImmI)
        {
        *out = o.intValue;
        return YES;
        }
    if (o.kind != XTIROperandKindUse)
        return NO;
    XTIRInsn* d = defs[@(o.valueId)];
    if (!d || !d.operands.count)
        return NO;
    if (d.opcode == XTIROpConst)
        return ptfConst(defs, d.operands[0], out);
    if (d.opcode == XTIROpZExt || d.opcode == XTIROpSExt || d.opcode == XTIROpTrunc)
        return ptfConst(defs, d.operands[0], out);
    return NO;
    }

// `H = FieldAddr self, #field`, of type ptrType, inserted before `before`.
static XTIRValueId ptfFieldBefore(XTIRFunction* fn, XTIRInsn* before, NSInteger field, XTIRType* ptrType)
    {
    XTIRBlock* b = ptfBlockOf(fn, before);
    NSUInteger at = [b.instructions indexOfObjectIdenticalTo:before];
    XTIRValue* v = [[XTIRValue alloc] initWithValueId:[fn allocateValueId]
                                                 type:ptrType
                                              defSite:[[XTIRDefSite alloc] initWithBlock:b insnIndex:at]];
    [fn registerValue:v];
    XTIRInsn* fa = [[XTIRInsn alloc] initWithOpcode:XTIROpFieldAddr
                                             result:v
                                           operands:@[ [XTIROperand useWithValueId:0],
                                                       [XTIROperand immIWithType:[XTIRType u8Type] value:field] ]
                                             dbgLoc:before.dbgLoc];
    [b.instructions insertObject:fa atIndex:at];
    return v.valueId;
    }

static BOOL ptfIsField(XTIRInsn* i, XTIRValueId base, int64_t* field)
    {
    if (i.opcode != XTIROpFieldAddr || i.operands.count != 2 || i.operands[0].kind != XTIROperandKindUse ||
        i.operands[0].valueId != base || i.operands[1].kind != XTIROperandKindImmI)
        return NO;
    *field = i.operands[1].intValue;
    return YES;
    }

// A Load whose address is value a: its memory input.
static XTIROperand* _Nullable ptfLoadOf(XTIRInsn* i, XTIRValueId a)
    {
    if (i.opcode != XTIROpLoad || i.operands.count != 2 || i.operands[0].kind != XTIROperandKindUse ||
        i.operands[0].valueId != a)
        return nil;
    return i.operands[1];
    }

// One tensor field x (`FieldAddr self, #k`) whose hidden fields start at kd:
// every use rewritten, the dead instructions in `gone`. NO for a use it does
// not know.
static BOOL ptfRewrite(XTIRFunction* fn, XTIRInsn* x, NSInteger kd, NSDictionary<NSNumber*, XTIRInsn*>* defs,
                       NSMutableSet<NSValue*>* gone)
    {
    for (XTIRInsn* u in ptfUsers(fn, x.result.valueId))
        {
        int64_t j = 0;
        if (!ptfIsField(u, x.result.valueId, &j))
            return NO;
        if (j == 1)
            {
            // The storage, then its elements, then a cast to the elements'
            // type: the cast's value is now a load of the `_d` field.
            for (XTIRInsn* l in ptfUsers(fn, u.result.valueId))
                {
                XTIROperand* m0 = ptfLoadOf(l, u.result.valueId);
                if (!m0 || !l.result)
                    return NO;
                for (XTIRInsn* z in ptfUsers(fn, l.result.valueId))
                    {
                    int64_t zf = 0;
                    if (!ptfIsField(z, l.result.valueId, &zf) || zf != 1)
                        return NO;
                    for (XTIRInsn* d in ptfUsers(fn, z.result.valueId))
                        {
                        XTIROperand* m1 = ptfLoadOf(d, z.result.valueId);
                        if (!m1 || !d.result)
                            return NO;
                        NSArray<XTIRInsn*>* casts = ptfUsers(fn, d.result.valueId);
                        for (XTIRInsn* c in casts)
                            if (c.opcode != XTIROpBitcast || !c.result)
                                return NO;
                        if (!casts.count)
                            {
                            [gone addObject:[NSValue valueWithNonretainedObject:d]];
                            if (d.memoryResult && m1.kind == XTIROperandKindUse)
                                ptfReplaceUses(fn, d.memoryResult.valueId, m1.valueId);
                            continue;
                            }
                        XTIRType* et = casts[0].result.type;
                        XTIRValueId h = ptfFieldBefore(fn, d, kd, [XTIRType ptrToType:et window:x.result.type.windowId]);
                        XTIRBlock* db = ptfBlockOf(fn, d);
                        NSUInteger at = [db.instructions indexOfObjectIdenticalTo:d];
                        XTIRValue* nv = [[XTIRValue alloc] initWithValueId:[fn allocateValueId]
                                                                      type:et
                                                                   defSite:[[XTIRDefSite alloc] initWithBlock:db insnIndex:at]];
                        [fn registerValue:nv];
                        XTIRInsn* ld = [[XTIRInsn alloc] initWithOpcode:XTIROpLoad
                                                                 result:nv
                                                               operands:@[ [XTIROperand useWithValueId:h], m1 ]
                                                                 dbgLoc:d.dbgLoc];
                        ld.memoryResult = d.memoryResult;
                        db.instructions[at] = ld;
                        for (XTIRInsn* c in casts)
                            {
                            ptfReplaceUses(fn, c.result.valueId, nv.valueId);
                            [gone addObject:[NSValue valueWithNonretainedObject:c]];
                            }
                        }
                    [gone addObject:[NSValue valueWithNonretainedObject:z]];
                    }
                // The storage's load goes; its memory output is its input.
                if (l.memoryResult && m0.kind == XTIROperandKindUse)
                    ptfReplaceUses(fn, l.memoryResult.valueId, m0.valueId);
                [gone addObject:[NSValue valueWithNonretainedObject:l]];
                }
            }
        else if (j == 2)
            {
            // The offset: a load of the `_o` field.
            for (XTIRInsn* l in ptfUsers(fn, u.result.valueId))
                {
                XTIROperand* m = ptfLoadOf(l, u.result.valueId);
                if (!m)
                    return NO;
                XTIRValueId h = ptfFieldBefore(fn, l, kd + 2, u.result.type);
                [l replaceOperands:@[ [XTIROperand useWithValueId:h], m ]];
                }
            }
        else if (j == 4)
            {
            // The strides: element c a load of the `_s<c>` field.
            for (XTIRInsn* e in ptfUsers(fn, u.result.valueId))
                {
                XTIROperand* m = ptfLoadOf(e, u.result.valueId);
                if (m)
                    {
                    XTIRValueId h = ptfFieldBefore(fn, e, kd + 3, u.result.type);
                    [e replaceOperands:@[ [XTIROperand useWithValueId:h], m ]];
                    continue;
                    }
                int64_t c = 0;
                if (e.opcode != XTIROpElementAddr || e.operands.count != 2 || e.operands[0].kind != XTIROperandKindUse ||
                    e.operands[0].valueId != u.result.valueId || !ptfConst(defs, e.operands[1], &c) || c < 0 || c > 7)
                    return NO;
                for (XTIRInsn* l in ptfUsers(fn, e.result.valueId))
                    {
                    XTIROperand* lm = ptfLoadOf(l, e.result.valueId);
                    if (!lm)
                        return NO;
                    XTIRValueId h = ptfFieldBefore(fn, l, kd + 3 + c, e.result.type);
                    [l replaceOperands:@[ [XTIROperand useWithValueId:h], lm ]];
                    }
                [gone addObject:[NSValue valueWithNonretainedObject:e]];
                }
            }
        else
            return NO;
        [gone addObject:[NSValue valueWithNonretainedObject:u]];
        }
    [gone addObject:[NSValue valueWithNonretainedObject:x]];
    return YES;
    }

- (BOOL)runOnModule:(XTIRModule*)mod errors:(NSMutableArray<NSString*>* _Nullable* _Nullable)outErrors
    {
    (void)outErrors;
    for (XTIRFunction* fn in mod.functions)
        {
        NSDictionary<NSNumber*, NSNumber*>* map = fn.parKernel != XTIRParKernelNone ? gParTensorFieldMap[fn.name] : nil;
        if (!map.count)
            continue;
        NSMutableDictionary<NSNumber*, XTIRInsn*>* defs = [NSMutableDictionary dictionary];
        NSMutableArray<XTIRInsn*>* xs = [NSMutableArray array];
        for (XTIRBlock* b in fn.blocks)
            for (XTIRInsn* i in b.instructions)
                {
                if (i.result)
                    defs[@(i.result.valueId)] = i;
                int64_t k = 0;
                if (ptfIsField(i, 0, &k) && map[@(k)])
                    [xs addObject:i];
                }
        BOOL ok = YES;
        NSMutableSet<NSValue*>* gone = [NSMutableSet set];
        for (XTIRInsn* x in xs)
            if (!ptfRewrite(fn, x, map[@(x.operands[1].intValue)].integerValue, defs, gone))
                {
                ok = NO;
                break;
                }
        if (ok)
            for (XTIRBlock* b in fn.blocks)
                {
                NSMutableArray<XTIRInsn*>* keep = [NSMutableArray array];
                for (XTIRInsn* i in b.instructions)
                    if (![gone containsObject:[NSValue valueWithNonretainedObject:i]])
                        [keep addObject:i];
                [b.instructions setArray:keep];
                }
        if (!gParTensorFieldOK)
            gParTensorFieldOK = [NSMutableDictionary dictionary];
        gParTensorFieldOK[fn.name] = @(ok);
        }
    return YES;
    }

@end

@implementation XTIROptGpuEscapeTrips

- (instancetype)init
    {
    if ((self = [super init]))
        _changed = [NSMutableSet set];
    return self;
    }

- (NSString*)passName
    {
    return @"gpu-escape-trips";
    }

- (NSInteger)minOptLevel
    {
    return 0;
    }

static BOOL escTripsPure(XTIRInsn* i)
    {
    if (i.memoryResult)
        return NO;
    switch (i.opcode)
        {
    case XTIROpConst: case XTIROpCopy: case XTIROpAdd: case XTIROpSub: case XTIROpMul: case XTIROpNeg:
    case XTIROpAnd: case XTIROpOr: case XTIROpXor: case XTIROpNot: case XTIROpShl: case XTIROpLShr:
    case XTIROpAShr: case XTIROpFAdd: case XTIROpFSub: case XTIROpFMul: case XTIROpFNeg: case XTIROpICmp:
    case XTIROpFCmp: case XTIROpSelect: case XTIROpSExt: case XTIROpZExt: case XTIROpTrunc: case XTIROpBitcast:
    case XTIROpFpToSI: case XTIROpFpToUI: case XTIROpSIToFp: case XTIROpUIToFp: case XTIROpFpExt: case XTIROpFpTrunc:
        return YES;
    default:
        return NO;
        }
    }

static XTIROperand* escTripsMap(XTIROperand* o, NSDictionary<NSNumber*, NSNumber*>* m)
    {
    if (o.kind != XTIROperandKindUse)
        return o;
    NSNumber* n = m[@(o.valueId)];
    return n ? [XTIROperand useWithValueId:(XTIRValueId)n.unsignedLongLongValue] : o;
    }

static XTIRValue* escTripsVal(XTIRFunction* fn, XTIRType* t, XTIRBlock* b)
    {
    XTIRValue* v = [[XTIRValue alloc] initWithValueId:[fn allocateValueId]
                                                 type:t
                                              defSite:[[XTIRDefSite alloc] initWithBlock:b insnIndex:b.instructions.count]];
    [fn registerValue:v];
    return v;
    }

static void escTripsClone(XTIRInsn* i, XTIRBlock* B, XTIRFunction* fn, NSMutableDictionary<NSNumber*, NSNumber*>* m)
    {
    NSMutableArray<XTIROperand*>* ops = [NSMutableArray array];
    for (XTIROperand* o in i.operands)
        [ops addObject:escTripsMap(o, m)];
    XTIRValue* r = i.result ? escTripsVal(fn, i.result.type, B) : nil;
    XTIRInsn* c = XTIROpCarriesPredicate(i.opcode)
                      ? [[XTIRInsn alloc] initWithOpcode:i.opcode result:r operands:ops predicate:i.predicate dbgLoc:i.dbgLoc]
                      : [[XTIRInsn alloc] initWithOpcode:i.opcode result:r operands:ops dbgLoc:i.dbgLoc];
    [B.instructions addObject:c];
    if (i.result)
        m[@(i.result.valueId)] = @(r.valueId);
    }

- (BOOL)runOnModule:(XTIRModule*)mod errors:(NSMutableArray<NSString*>* _Nullable* _Nullable)outErrors
    {
    (void)outErrors;
    NSInteger trips = self.trips;
    if (trips < 2)
        return YES;
    for (XTIRFunction* fn in mod.functions)
        for (XTIRBlock* H in fn.blocks)
            {
            XTIRInsn* t = H.terminator;
            if (H.phiNodes.count == 0 || !t || t.opcode != XTIROpCondBranch || t.operands.count < 3)
                continue;
            XTIRBlock* B = nil;
            for (NSUInteger k = 1; k <= 2; k++)
                {
                XTIRBlock* c = t.operands[k].blockRef;
                if (c && c != H && c.phiNodes.count == 0 && c.terminator && c.terminator.opcode == XTIROpBranch
                    && c.terminator.operands.count >= 1 && c.terminator.operands[0].blockRef == H)
                    B = c;
                }
            if (!B || t.operands[1].blockRef == t.operands[2].blockRef)
                continue;
            // B has H alone before it, and H is entered from one block besides B.
            NSUInteger toB = 0;
            for (XTIRBlock* b in fn.blocks)
                for (XTIROperand* o in b.terminator.operands)
                    if (o.kind == XTIROperandKindBlock && o.blockRef == B)
                        toB++;
            BOOL ok = toB == 1 && H.instructions.count + B.instructions.count <= 64;
            NSMutableArray<XTIROperand*>* back = [NSMutableArray array];
            for (XTIRInsn* p in H.phiNodes)
                {
                if (!ok)
                    break;
                if (!p.result || p.operands.count != 4 || p.result.type.kind == XTIRTypeKindMemory
                    || p.result.type.kind == XTIRTypeKindPtr)
                    {
                    ok = NO;
                    break;
                    }
                XTIROperand* bv = p.operands[0].blockRef == B ? p.operands[1] : p.operands[2].blockRef == B ? p.operands[3] : nil;
                if (!bv)
                    ok = NO;
                else
                    [back addObject:bv];
                }
            for (XTIRInsn* i in H.instructions)
                if (!escTripsPure(i))
                    ok = NO;
            for (XTIRInsn* i in B.instructions)
                if (!escTripsPure(i))
                    ok = NO;
            if (!ok || t.operands[0].kind != XTIROperandKindUse)
                continue;
            BOOL stayOnTrue = t.operands[1].blockRef == B;
            NSMutableArray<XTIROperand*>* cur = [back mutableCopy];
            NSArray<XTIRInsn*>* hIns = [H.instructions copy];
            NSArray<XTIRInsn*>* bIns = [B.instructions copy];
            for (NSInteger j = 1; j < trips; j++)
                {
                NSMutableDictionary<NSNumber*, NSNumber*>* m = [NSMutableDictionary dictionary];
                for (NSUInteger q = 0; q < H.phiNodes.count; q++)
                    if (cur[q].kind == XTIROperandKindUse)
                        m[@(H.phiNodes[q].result.valueId)] = @(cur[q].valueId);
                    // A constant on the back edge: the phi is that constant now.
                NSMutableDictionary<NSNumber*, XTIROperand*>* imm = [NSMutableDictionary dictionary];
                for (NSUInteger q = 0; q < H.phiNodes.count; q++)
                    if (cur[q].kind != XTIROperandKindUse)
                        imm[@(H.phiNodes[q].result.valueId)] = cur[q];
                if (imm.count)
                    break;
                for (XTIRInsn* i in hIns)
                    escTripsClone(i, B, fn, m);
                for (XTIRInsn* i in bIns)
                    escTripsClone(i, B, fn, m);
                XTIROperand* cond = escTripsMap(t.operands[0], m);
                for (NSUInteger q = 0; q < H.phiNodes.count; q++)
                    {
                    XTIROperand* nv = escTripsMap(back[q], m);
                    XTIROperand* yes = stayOnTrue ? nv : cur[q];
                    XTIROperand* no = stayOnTrue ? cur[q] : nv;
                    XTIRValue* r = escTripsVal(fn, H.phiNodes[q].result.type, B);
                    [B.instructions addObject:[[XTIRInsn alloc] initWithOpcode:XTIROpSelect result:r
                                                                      operands:@[ cond, yes, no ] dbgLoc:nil]];
                    cur[q] = [XTIROperand useWithValueId:r.valueId];
                    }
                }
            for (NSUInteger q = 0; q < H.phiNodes.count; q++)
                {
                XTIRInsn* p = H.phiNodes[q];
                NSMutableArray<XTIROperand*>* ops = [p.operands mutableCopy];
                ops[p.operands[0].blockRef == B ? 1 : 3] = cur[q];
                [p replaceOperands:ops];
                }
            [_changed addObject:fn.name];
            }
    return YES;
    }

@end

/****************************************************************************\
|* Arrays of structs in a kernel copy (a global's, or a captured pointer's),
|* as the arrays of words they are in memory, so the printers hold them as any
|* array of numbers. The word is the struct's one number type when its fields
|* are all that type, packed; else a 32-bit word (16- or 8-bit when no field
|* is wider). Element i starts at word i * (size / word), and a field at byte
|* offset o is read from word o / word: a field of the word's width
|* reinterpreted, a narrower one shifted out of its word (and written back
|* into it with the bytes around it kept), an 8-byte one as two 32-bit words.
|* The host's layout is kept as it is, padding and nested structs included.
|* An array whose element or field addresses are used any other way stays as
|* it is, and the kernel declines it. As the port's parWordStructs, which
|* makes the same instructions in the same order.
\****************************************************************************/

// A number a struct's field may hold in a kernel's words.
static BOOL pwLeaf(XTIRType* t)
    {
    switch (t.kind)
        {
    case XTIRTypeKindI8: case XTIRTypeKindU8: case XTIRTypeKindI16: case XTIRTypeKindU16:
    case XTIRTypeKindI32: case XTIRTypeKindU32: case XTIRTypeKindI64: case XTIRTypeKindU64:
    case XTIRTypeKindF32: case XTIRTypeKindF64: case XTIRTypeKindBool:
        return YES;
    default:
        return NO;
        }
    }

static uint32_t pwWidth(XTIRType* t)
    {
    switch (t.kind)
        {
    case XTIRTypeKindI8: case XTIRTypeKindU8: case XTIRTypeKindBool: return 1;
    case XTIRTypeKindI16: case XTIRTypeKindU16: return 2;
    case XTIRTypeKindI32: case XTIRTypeKindU32: case XTIRTypeKindF32: return 4;
    default: return 8;
        }
    }

static BOOL pwSame(XTIRType* a, XTIRType* b)
    {
    return a.kind == b.kind && pwLeaf(a);
    }

// A struct type whose fields are all one number type, packed: that type (U32
// for a struct of mixed 4-byte numbers), else nil. As the port's parFlatField.
static XTIRType* _Nullable pwFlatField(XTIRType* t)
    {
    XTIRLayout* l = t.kind == XTIRTypeKindAgg ? t.layout : nil;
    if (!l || !l.fieldCount)
        return nil;
    XTIRType* ft = [l fieldTypeAt:0];
    uint32_t w = pwWidth(ft);
    if (!pwLeaf(ft) || ft.kind == XTIRTypeKindF64 || l.size != w * l.fieldCount)
        return nil;
    BOOL mixed = NO;
    for (NSUInteger k = 0; k < l.fieldCount; k++)
        {
        XTIRType* fk = [l fieldTypeAt:k];
        if ([l fieldOffsetAt:k] != w * k)
            return nil;
        if (!pwSame(fk, ft))
            {
            if (w != 4 || pwWidth(fk) != 4 || !pwLeaf(fk) || fk.kind == XTIRTypeKindF64 || fk.kind == XTIRTypeKindBool)
                return nil;
            mixed = YES;
            }
        }
    if (mixed)
        return ft.kind == XTIRTypeKindBool ? nil : [XTIRType u32Type];
    return ft;
    }

// The widest number in t (a number, or a struct or array of them), 0 when it
// holds anything else.
static uint32_t pwLeafWidth(XTIRType* t, unsigned depth)
    {
    if (!t || depth > 8)
        return 0;
    if (pwLeaf(t))
        return pwWidth(t);
    XTIRLayout* l = t.kind == XTIRTypeKindAgg ? t.layout : nil;
    if (!l || !l.fieldCount)
        return 0;
    if (l.isArray)
        return pwLeafWidth(l.elementType, depth + 1);
    uint32_t mw = 0;
    for (NSUInteger k = 0; k < l.fieldCount; k++)
        {
        uint32_t w = pwLeafWidth([l fieldTypeAt:k], depth + 1);
        if (!w)
            return 0;
        if (w > mw)
            mw = w;
        }
    return mw;
    }

XTIRType* _Nullable XTParWordOf(XTIRType* _Nullable t)
    {
    if (!t)
        return nil;
    XTIRType* fe = pwFlatField(t);
    if (fe)
        return fe;
    XTIRLayout* l = t.kind == XTIRTypeKindAgg ? t.layout : nil;
    if (!l || l.isArray || !l.fieldCount)
        return nil;
    uint32_t mw = pwLeafWidth(t, 0);
    if (!mw)
        return nil;
    uint32_t w = mw > 4 ? 4 : mw;
    if (l.size % w)
        return nil;
    return w == 4 ? [XTIRType u32Type] : w == 2 ? [XTIRType u16Type] : [XTIRType u8Type];
    }

// Whether a word of type wt holds a field of type t at byte offset off.
static BOOL pwHolds(XTIRType* wt, XTIRType* t, uint32_t off)
    {
    if (!pwLeaf(t))
        return NO;
    uint32_t w = pwWidth(t);
    uint32_t ww = pwWidth(wt);
    if (off % w)
        return NO;
    if (w <= ww)
        return off % ww + w <= ww;
    return w == 8 && ww == 4;
    }

static XTIRType* pwPtr(XTIRType* p, XTIRType* to)
    {
    return [XTIRType ptrToType:to window:p.windowId];
    }

static XTIRValue* pwNew(XTIRFunction* fn, XTIRType* t, XTIRBlock* b)
    {
    XTIRValue* v = [[XTIRValue alloc] initWithValueId:[fn allocateValueId]
                                                 type:t
                                              defSite:[[XTIRDefSite alloc] initWithBlock:b insnIndex:b.instructions.count]];
    [fn registerValue:v];
    return v;
    }

// The same value with another type.
static XTIRValue* pwRetyped(XTIRFunction* fn, XTIRValue* v, XTIRType* t)
    {
    XTIRValue* n = [[XTIRValue alloc] initWithValueId:v.valueId type:t defSite:v.defSite];
    fn.values[@(v.valueId)] = n;
    return n;
    }

static XTIRInsn* pwOp(XTIROpcode op, XTIRValue* _Nullable res, NSArray<XTIROperand*>* ops)
    {
    return [[XTIRInsn alloc] initWithOpcode:op result:res operands:ops dbgLoc:nil];
    }

// insn with another result (and the same operands, unless ops is given).
static XTIRInsn* pwRebuilt(XTIRInsn* i, XTIRValue* _Nullable res, NSArray<XTIROperand*>* _Nullable ops)
    {
    NSArray<XTIROperand*>* o = ops ?: i.operands;
    XTIRInsn* n = XTIROpCarriesPredicate(i.opcode)
                      ? [[XTIRInsn alloc] initWithOpcode:i.opcode result:res operands:o predicate:i.predicate dbgLoc:i.dbgLoc]
                      : [[XTIRInsn alloc] initWithOpcode:i.opcode result:res operands:o dbgLoc:i.dbgLoc];
    n.memoryResult = i.memoryResult;
    return n;
    }

static XTIROperand* pwUse(XTIRValue* v)
    {
    return [XTIROperand useWithValueId:v.valueId];
    }

static XTIROperand* pwImm(int64_t v, XTIRType* t)
    {
    return [XTIROperand immIWithType:t value:v];
    }

// A stored value as a value of type t: a constant gets its own Const before
// instructions[*at].
static XTIROperand* pwValue(XTIRFunction* fn, XTIRBlock* bb, NSUInteger* at, XTIROperand* v, XTIRType* t)
    {
    if (v.kind == XTIROperandKindUse)
        return v;
    XTIRValue* c = pwNew(fn, t, bb);
    [bb.instructions insertObject:pwOp(XTIROpConst, c, @[ v ]) atIndex:*at];
    *at = *at + 1;
    return pwUse(c);
    }

// A load or store at instructions[i] of a field of type t, `off` bytes into
// the element at `root`, through words of type wt: the instructions that do it
// in words. The index after them.
static NSUInteger pwAccess(XTIRFunction* fn, XTIRBlock* bb, NSUInteger i, XTIRInsn* ip, XTIRType* t, uint32_t off,
                           XTIRType* wt, XTIRValueId root)
    {
    uint32_t w = pwWidth(t);
    uint32_t ww = pwWidth(wt);
    BOOL load = ip.opcode == XTIROpLoad;
    XTIRType* u32 = [XTIRType u32Type];
    XTIRType* u64 = [XTIRType u64Type];
    XTIRType* mem = [XTIRType memoryType];
    if (w == ww && t.kind != XTIRTypeKindBool)
        {
        if (pwSame(t, wt))
            return i + 1;
        if (load)
            {
            XTIRValue* orig = ip.result;
            XTIRValue* word = pwNew(fn, wt, bb);
            bb.instructions[i] = pwRebuilt(ip, word, nil);
            [bb.instructions insertObject:pwOp(XTIROpBitcast, orig, @[ pwUse(word) ]) atIndex:i + 1];
            return i + 2;
            }
        XTIROperand* v = pwValue(fn, bb, &i, ip.operands[1], t);
        XTIRValue* word = pwNew(fn, wt, bb);
        [bb.instructions insertObject:pwOp(XTIROpBitcast, word, @[ v ]) atIndex:i];
        NSMutableArray<XTIROperand*>* ops = [ip.operands mutableCopy];
        ops[1] = pwUse(word);
        [ip replaceOperands:ops];
        return i + 2;
        }
    XTIROperand* addr = ip.operands[0];
    XTIROperand* memIn = ip.operands[load ? 1 : 2];
    if (w == 8)
        {
        // Two 32-bit words, the low one first.
        XTIRValue* a2 = pwNew(fn, pwPtr([fn valueForId:addr.valueId].type, u32), bb);
        [bb.instructions insertObject:pwOp(XTIROpElementAddr, a2, @[ [XTIROperand useWithValueId:root], pwImm(off / 4 + 1, u32) ])
                              atIndex:i];
        i++;
        XTIRValue* m1 = pwNew(fn, mem, bb);
        if (load)
            {
            XTIRValue* orig = ip.result;
            XTIRValue* lo = pwNew(fn, u32, bb);
            XTIRInsn* l1 = pwOp(XTIROpLoad, lo, @[ addr, memIn ]);
            l1.memoryResult = m1;
            [bb.instructions insertObject:l1 atIndex:i];
            i++;
            XTIRValue* hi = pwNew(fn, u32, bb);
            bb.instructions[i] = pwRebuilt(ip, hi, @[ pwUse(a2), pwUse(m1) ]);
            i++;
            XTIRValue* zl = pwNew(fn, u64, bb);
            XTIRValue* zh = pwNew(fn, u64, bb);
            XTIRValue* sh = pwNew(fn, u64, bb);
            XTIRValue* both = t.kind == XTIRTypeKindU64 ? orig : pwNew(fn, u64, bb);
            [bb.instructions insertObject:pwOp(XTIROpZExt, zl, @[ pwUse(lo) ]) atIndex:i];
            [bb.instructions insertObject:pwOp(XTIROpZExt, zh, @[ pwUse(hi) ]) atIndex:i + 1];
            [bb.instructions insertObject:pwOp(XTIROpShl, sh, @[ pwUse(zh), pwImm(32, u64) ]) atIndex:i + 2];
            [bb.instructions insertObject:pwOp(XTIROpOr, both, @[ pwUse(zl), pwUse(sh) ]) atIndex:i + 3];
            i += 4;
            if (both != orig)
                {
                [bb.instructions insertObject:pwOp(XTIROpBitcast, orig, @[ pwUse(both) ]) atIndex:i];
                i++;
                }
            return i;
            }
        XTIROperand* v = pwValue(fn, bb, &i, ip.operands[1], t);
        if (t.kind != XTIRTypeKindU64)
            {
            XTIRValue* u = pwNew(fn, u64, bb);
            [bb.instructions insertObject:pwOp(XTIROpBitcast, u, @[ v ]) atIndex:i];
            i++;
            v = pwUse(u);
            }
        XTIRValue* lo = pwNew(fn, u32, bb);
        XTIRValue* s = pwNew(fn, u64, bb);
        XTIRValue* hi = pwNew(fn, u32, bb);
        [bb.instructions insertObject:pwOp(XTIROpTrunc, lo, @[ v ]) atIndex:i];
        [bb.instructions insertObject:pwOp(XTIROpLShr, s, @[ v, pwImm(32, u64) ]) atIndex:i + 1];
        [bb.instructions insertObject:pwOp(XTIROpTrunc, hi, @[ pwUse(s) ]) atIndex:i + 2];
        i += 3;
        XTIRInsn* s1 = pwOp(XTIROpStore, nil, @[ addr, pwUse(lo), memIn ]);
        s1.memoryResult = m1;
        [bb.instructions insertObject:s1 atIndex:i];
        i++;
        [ip replaceOperands:@[ pwUse(a2), pwUse(hi), pwUse(m1) ]];
        return i + 1;
        }
    // A narrower field: its bits in the word.
    uint32_t shift = (off % ww) * 8;
    int64_t mask = ((int64_t)1 << (w * 8)) - 1;
    if (load)
        {
        XTIRValue* orig = ip.result;
        XTIRValue* word = pwNew(fn, wt, bb);
        bb.instructions[i] = pwRebuilt(ip, word, nil);
        i++;
        XTIROperand* x = pwUse(word);
        if (shift)
            {
            XTIRValue* sv = pwNew(fn, wt, bb);
            [bb.instructions insertObject:pwOp(XTIROpLShr, sv, @[ x, pwImm(shift, wt) ]) atIndex:i];
            i++;
            x = pwUse(sv);
            }
        if (t.kind == XTIRTypeKindBool)
            {
            XTIRValue* bv = pwNew(fn, wt, bb);
            [bb.instructions insertObject:pwOp(XTIROpAnd, bv, @[ x, pwImm(mask, wt) ]) atIndex:i];
            [bb.instructions insertObject:[[XTIRInsn alloc] initWithOpcode:XTIROpICmp result:orig
                                                                  operands:@[ pwUse(bv), pwImm(0, wt) ]
                                                                 predicate:XTIRICmpNE dbgLoc:nil]
                                  atIndex:i + 1];
            return i + 2;
            }
        [bb.instructions insertObject:pwOp(XTIROpTrunc, orig, @[ x ]) atIndex:i];
        return i + 1;
        }
    // Written back into its word with the other bytes kept.
    XTIROperand* v = pwValue(fn, bb, &i, ip.operands[1], t);
    XTIRValue* m1 = pwNew(fn, mem, bb);
    XTIRValue* old = pwNew(fn, wt, bb);
    XTIRInsn* l1 = pwOp(XTIROpLoad, old, @[ addr, memIn ]);
    l1.memoryResult = m1;
    XTIRValue* z = pwNew(fn, wt, bb);
    XTIRValue* zm = pwNew(fn, wt, bb);
    XTIRValue* kept = pwNew(fn, wt, bb);
    XTIRValue* nw = pwNew(fn, wt, bb);
    [bb.instructions insertObject:l1 atIndex:i];
    [bb.instructions insertObject:pwOp(XTIROpZExt, z, @[ v ]) atIndex:i + 1];
    [bb.instructions insertObject:pwOp(XTIROpAnd, zm, @[ pwUse(z), pwImm(mask, wt) ]) atIndex:i + 2];
    i += 3;
    XTIROperand* bits = pwUse(zm);
    if (shift)
        {
        XTIRValue* sv = pwNew(fn, wt, bb);
        [bb.instructions insertObject:pwOp(XTIROpShl, sv, @[ bits, pwImm(shift, wt) ]) atIndex:i];
        i++;
        bits = pwUse(sv);
        }
    int64_t wmask = ww == 4 ? (int64_t)0xFFFFFFFF : ((int64_t)1 << (ww * 8)) - 1;
    [bb.instructions insertObject:pwOp(XTIROpAnd, kept, @[ pwUse(old), pwImm(wmask ^ (mask << shift), wt) ]) atIndex:i];
    [bb.instructions insertObject:pwOp(XTIROpOr, nw, @[ pwUse(kept), bits ]) atIndex:i + 1];
    i += 2;
    [ip replaceOperands:@[ ip.operands[0], pwUse(nw), pwUse(m1) ]];
    return i + 1;
    }

static NSArray<XTIRInsn*>* pwAll(XTIRBlock* bb)
    {
    NSMutableArray<XTIRInsn*>* all = [NSMutableArray arrayWithArray:bb.phiNodes];
    [all addObjectsFromArray:bb.instructions];
    if (bb.terminator)
        [all addObject:bb.terminator];
    return all;
    }

// `FieldAddr self, #k`'s k, else -1.
static int64_t pwSelfField(XTIRInsn* _Nullable fa, XTIRValueId selfId)
    {
    if (!fa || fa.opcode != XTIROpFieldAddr || fa.operands.count != 2 || fa.operands[0].kind != XTIROperandKindUse
        || fa.operands[0].valueId != selfId || fa.operands[1].kind != XTIROperandKindImmI)
        return -1;
    return fa.operands[1].intValue;
    }

// v without the extensions and truncations around it.
static XTIRValueId pwStripExt(XTIRValueId v, NSDictionary<NSNumber*, XTIRInsn*>* def)
    {
    for (int n = 0; n < 4; n++)
        {
        XTIRInsn* d = def[@(v)];
        if (!d || d.operands.count != 1 || d.operands[0].kind != XTIROperandKindUse
            || !(d.opcode == XTIROpZExt || d.opcode == XTIROpSExt || d.opcode == XTIROpTrunc))
            return v;
        v = d.operands[0].valueId;
        }
    return v;
    }

// A constant above zero (an immediate, or a Const, extended maybe).
static BOOL pwPositive(XTIROperand* o, NSDictionary<NSNumber*, XTIRInsn*>* def)
    {
    if (o.kind == XTIROperandKindImmI)
        return o.intValue > 0;
    if (o.kind != XTIROperandKindUse)
        return NO;
    XTIRInsn* d = def[@(pwStripExt(o.valueId, def))];
    return d && d.opcode == XTIROpConst && d.operands.count == 1 && d.operands[0].kind == XTIROperandKindImmI
           && d.operands[0].intValue > 0;
    }

// Whether an element index is the work item's own: the block's loop counter,
// from lo (field 1 of the block's object) and stepping up by a constant, so
// no two items reach the same element. As the port's parOwnIndex.
static BOOL pwOwnIndex(XTIROperand* o, XTIRValueId selfId, NSDictionary<NSNumber*, XTIRInsn*>* def,
                       NSDictionary<NSNumber*, XTIRInsn*>* phiDef)
    {
    if (o.kind != XTIROperandKindUse)
        return NO;
    XTIRValueId v = pwStripExt(o.valueId, def);
    XTIRInsn* phi = phiDef[@(v)];
    if (!phi)
        return NO;
    NSUInteger uses = 0;
    for (XTIROperand* po in phi.operands)
        {
        if (po.kind != XTIROperandKindUse)
            continue;
        uses++;
        XTIRInsn* d = def[@(pwStripExt(po.valueId, def))];
        if (!d)
            return NO;
        if (d.opcode == XTIROpLoad && d.operands[0].kind == XTIROperandKindUse)
            {
            XTIRInsn* fa = def[@(d.operands[0].valueId)];
            if (fa && fa.opcode == XTIROpFieldAddr && fa.operands.count == 2 && fa.operands[0].kind == XTIROperandKindUse
                && fa.operands[0].valueId == selfId && fa.operands[1].kind == XTIROperandKindImmI && fa.operands[1].intValue == 1)
                continue;
            return NO;
            }
        if (d.opcode != XTIROpAdd || d.operands.count != 2)
            return NO;
        XTIROperand* a0 = d.operands[0];
        XTIROperand* a1 = d.operands[1];
        BOOL step = (a0.kind == XTIROperandKindUse && a0.valueId == v && pwPositive(a1, def))
                    || (a1.kind == XTIROperandKindUse && a1.valueId == v && pwPositive(a0, def));
        if (!step)
            return NO;
        }
    return uses > 0;
    }

// -Wpar-fields (#146): the struct each module layout is (layout index ->
// [struct name, field names...]), from the lowering; the module the word
// rewrite runs in (its layout indices); and the report the rewrite of the
// block just checked made (one line per array of structs), which
// fillSourcesIn says and clears. As the port's parFieldReport and friends.
static NSDictionary<NSNumber*, NSArray<NSString*>*>* gParStructNames;
static XTIRModule* gParWordModule;
static NSArray<NSString*>* gParFieldReport;

// What one use of an address into an array of structs does with the
// element: loads or stores the field at that offset, or (the element's own
// address, or a field's address passed on) uses the element whole.
static void pwNoteFieldUse(XTIRInsn* ip, NSUInteger k, BOOL root, NSString* key, uint32_t off, XTIRType* t,
                           NSMutableDictionary* rd, NSMutableDictionary* wr, NSMutableSet* whole)
    {
    BOOL load = ip.opcode == XTIROpLoad;
    BOOL store = ip.opcode == XTIROpStore && ip.operands.count >= 2;
    if (root || k != 0 || (!load && !store))
        {
        [whole addObject:key];
        return;
        }
    NSMutableDictionary* m = load ? rd : wr;
    NSMutableDictionary* fm = m[key];
    if (!fm)
        {
        fm = [NSMutableDictionary dictionary];
        m[key] = fm;
        }
    fm[@(off)] = @[ @(off), t ];
    }

static NSArray<NSString*>* _Nullable pwStructNames(XTIRLayout* l)
    {
    if (!gParWordModule || !gParStructNames)
        return nil;
    NSUInteger ix = [gParWordModule.layoutTable indexOfObjectIdenticalTo:l];
    return ix == NSNotFound ? nil : gParStructNames[@(ix)];
    }

// The name of the field at byte offset off of layout l (a nested one as
// `outer.inner`), from the struct's declaration; else `+<offset>`.
static NSString* pwFieldName(XTIRLayout* l, uint32_t off, unsigned depth)
    {
    NSArray<NSString*>* names = pwStructNames(l);
    if (!names || names.count - 1 != l.fieldCount || depth > 8)
        return [NSString stringWithFormat:@"+%u", off];
    for (NSUInteger i = 0; i < l.fieldCount; i++)
        {
        uint32_t lo = l.fields[i].byteOffset;
        uint32_t hi = i + 1 < l.fieldCount ? l.fields[i + 1].byteOffset : l.size;
        if (off < lo || off >= hi)
            continue;
        NSMutableString* nm = [names[i + 1] mutableCopy];
        XTIRType* ft = l.fields[i].type;
        XTIRLayout* inner = ft.kind == XTIRTypeKindAgg ? ft.layout : nil;
        if (inner && !inner.isArray)
            [nm appendFormat:@".%@", pwFieldName(inner, off - lo, depth + 1)];
        else if (inner || off != lo)
            [nm appendFormat:@"+%u", off - lo];
        return nm;
        }
    return [NSString stringWithFormat:@"+%u", off];
    }

static uint32_t pwStorageBytes(XTIRType* t)
    {
    if (t.kind == XTIRTypeKindPtr)
        return 8;
    if (t.kind == XTIRTypeKindAgg)
        return 0;
    return t.byteWidth;
    }

// A field list, `x, y`, in offset order, and the bytes those fields cover.
static NSString* pwFieldList(XTIRLayout* l, NSDictionary<NSNumber*, NSArray*>* _Nullable fm, uint32_t* bytes)
    {
    NSMutableString* out = [NSMutableString string];
    if (!fm)
        return out;
    NSArray<NSNumber*>* offs = [fm.allKeys sortedArrayUsingSelector:@selector(compare:)];
    for (NSUInteger i = 0; i < offs.count; i++)
        {
        NSArray* e = fm[offs[i]];
        if (i > 0)
            [out appendString:@", "];
        NSString* nm = pwFieldName(l, [e[0] unsignedIntValue], 0);
        [out appendString:nm];
        // An unnamed one (a C struct's) says its type.
        if ([nm hasPrefix:@"+"])
            [out appendFormat:@" %@", [XTIRPrinter stringFromType:e[1] module:gParWordModule]];
        *bytes += pwStorageBytes(e[1]);
        }
    return out;
    }

// The report for one block, a line for each array of structs it uses. As
// the port's parFieldReport, word for word.
static NSArray<NSString*>* _Nullable pwFieldReport(NSArray<NSString*>* keys, NSDictionary<NSString*, XTIRType*>* sty,
                                                   NSDictionary* rd, NSDictionary* wr, NSSet* whole)
    {
    NSMutableArray<NSString*>* out = [NSMutableArray array];
    for (NSString* key in keys)
        {
        XTIRLayout* l = sty[key].kind == XTIRTypeKindAgg ? sty[key].layout : nil;
        if (!l || l.size == 0)
            continue;
        NSString* sn = pwStructNames(l).firstObject;
        NSString* arr = sn ? [NSString stringWithFormat:@"its array of %@ (%u bytes an element)", sn, l.size]
                           : [NSString stringWithFormat:@"its array of %u-byte structs", l.size];
        if ([whole containsObject:key])
            {
            [out addObject:[NSString stringWithFormat:@"uses whole elements of %@, so only the in-place copy applies", arr]];
            continue;
            }
        NSDictionary* r = rd[key];
        NSDictionary* w = wr[key];
        NSMutableDictionary* used = [NSMutableDictionary dictionary];
        if (r)
            [used addEntriesFromDictionary:r];
        if (w)
            [used addEntriesFromDictionary:w];
        uint32_t rb = 0, wb = 0, ub = 0;
        NSString* rl = pwFieldList(l, r, &rb);
        NSString* wl = pwFieldList(l, w, &wb);
        pwFieldList(l, used, &ub);
        NSMutableString* line = [NSMutableString string];
        if (rl.length)
            [line appendFormat:@"reads %@", rl];
        if (wl.length)
            [line appendFormat:@"%@%@", rl.length ? @" and writes " : @"writes ", wl];
        [line appendFormat:@" of %@: %u of %u bytes an element; ", arr, ub, l.size];
        if (ub * 2 <= l.size)
            [line appendFormat:@"a copy of those fields alone would move %u bytes an element to the GPU and %u back, "
                               @"where whole elements move %u and %u",
                               rb, wb, l.size, wb > 0 ? l.size : 0];
        else
            [line appendString:@"it uses most of each element, so the in-place copy stays"];
        [out addObject:line];
        }
    return out.count ? out : nil;
    }

// Every use of value `from` (an operand) becomes `to`.
static void pwReplaceUses(XTIRFunction* f, XTIRValueId from, XTIROperand* to)
    {
    for (XTIRBlock* bb in f.blocks)
        for (XTIRInsn* ip in pwAll(bb))
            {
            BOOL hit = NO;
            for (XTIROperand* o in ip.operands)
                if (o.kind == XTIROperandKindUse && o.valueId == from)
                    hit = YES;
            if (!hit)
                continue;
            NSMutableArray<XTIROperand*>* ops = [ip.operands mutableCopy];
            for (NSUInteger k = 0; k < ops.count; k++)
                if (ops[k].kind == XTIROperandKindUse && ops[k].valueId == from)
                    ops[k] = to;
            [ip replaceOperands:ops];
            }
    }

NSString* _Nullable XTParWordStructs(XTIRFunction* f)
    {
    return XTParStructsRewrite(f, nil);
    }

// The word rewrite, and in the sliced copy (#146: `slices` given) the slice
// rewrite first: each captured array of structs the block uses by fields
// alone, at its items' own elements, in fewer bytes than an element, gets
// one pointer field per field it touches, appended to the block's object in
// this copy, and each access reads that field's slice at the element's index
// instead. `slices` gets the header words. As the port's parSliceStructs.
NSString* _Nullable XTParStructsRewrite(XTIRFunction* f, NSMutableString* _Nullable slices)
    {
    if (!f.paramTypes.count)
        return nil;
    NSString* why = nil;
    // The block's object is parameter 0, value 0.
    XTIRValueId selfId = 0;
    if (![f valueForId:selfId])
        return why;
    NSMutableDictionary<NSNumber*, XTIRInsn*>* def = [NSMutableDictionary dictionary];
    for (XTIRBlock* bb in f.blocks)
        for (XTIRInsn* ip in bb.instructions)
            if (ip.result)
                def[@(ip.result.valueId)] = ip;
    NSMutableDictionary<NSNumber*, XTIRInsn*>* phiDef = [NSMutableDictionary dictionary];
    for (XTIRBlock* bb in f.blocks)
        for (XTIRInsn* ip in bb.phiNodes)
            if (ip.result)
                phiDef[@(ip.result.valueId)] = ip;
    // The arrays: a global's address, or a captured pointer loaded from the
    // block's object, whose element is a struct with a word.
    NSMutableDictionary<NSNumber*, NSString*>* baseOf = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString*, XTIRType*>* sty = [NSMutableDictionary dictionary];
    NSMutableSet<NSString*>* bad = [NSMutableSet set];
    NSMutableArray<NSString*>* keys = [NSMutableArray array];
    for (XTIRBlock* bb in f.blocks)
        for (XTIRInsn* ip in bb.instructions)
            {
            if (!ip.result || !ip.operands.count || ip.result.type.kind != XTIRTypeKindPtr)
                continue;
            XTIRType* st = ip.result.type.pointeeType;
            XTIRLayout* sl = st.kind == XTIRTypeKindAgg ? st.layout : nil;
            if (!sl || sl.isArray || !XTParWordOf(st))
                continue;
            XTIROperand* o0 = ip.operands[0];
            NSString* key = nil;
            if (ip.opcode == XTIROpAddrOf && ip.operands.count == 1 && o0.kind == XTIROperandKindSym)
                key = [NSString stringWithFormat:@"g%u", (unsigned)o0.symbolId];
            else if (ip.opcode == XTIROpLoad && o0.kind == XTIROperandKindUse)
                {
                int64_t k = pwSelfField(def[@(o0.valueId)], selfId);
                if (k >= 0)
                    key = [NSString stringWithFormat:@"b%lld", (long long)k];
                }
            if (!key)
                continue;
            if (!sty[key])
                {
                sty[key] = st;
                [keys addObject:key];
                }
            else if (sty[key].layout != st.layout)
                [bad addObject:key];
            baseOf[@(ip.result.valueId)] = key;
            }
    if (!keys.count)
        return why;
    // The addresses into them: an element's (the root), and a field's or a
    // nested field's, each at a byte offset from its element.
    NSMutableDictionary<NSNumber*, NSString*>* cKey = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber*, NSNumber*>* cOff = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber*, XTIRType*>* cTy = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber*, NSNumber*>* cRoot = [NSMutableDictionary dictionary];
    // -Wpar-fields (#146): the fields each array's element is read and
    // written at (key -> byte offset -> [offset, type]), and the arrays an
    // element is used whole in. As the port.
    NSMutableDictionary* fuRead = [NSMutableDictionary dictionary];
    NSMutableDictionary* fuWrite = [NSMutableDictionary dictionary];
    NSMutableSet<NSString*>* fuWhole = [NSMutableSet set];
    for (int pass = 0; pass < 4; pass++)
        for (XTIRBlock* bb in f.blocks)
            for (XTIRInsn* ip in bb.instructions)
                {
                if (!ip.result || ip.operands.count != 2)
                    continue;
                NSNumber* rk = @(ip.result.valueId);
                if (cKey[rk])
                    continue;
                XTIROperand* o0 = ip.operands[0];
                XTIROperand* o1 = ip.operands[1];
                if (o0.kind != XTIROperandKindUse)
                    continue;
                NSNumber* vk = @(o0.valueId);
                NSString* bk = baseOf[vk];
                if (bk)
                    {
                    if (ip.opcode == XTIROpElementAddr)
                        {
                        cKey[rk] = bk;
                        cOff[rk] = @0;
                        cTy[rk] = sty[bk];
                        cRoot[rk] = rk;
                        }
                    continue;
                    }
                NSString* ck = cKey[vk];
                if (!ck || o1.kind != XTIROperandKindImmI || o1.intValue < 0)
                    continue;
                XTIRType* vt = cTy[vk];
                XTIRLayout* l = vt.kind == XTIRTypeKindAgg ? vt.layout : nil;
                uint32_t off = cOff[vk].unsignedIntValue;
                BOOL isRoot = [cRoot[vk] isEqualToNumber:vk];
                BOOL field = ip.opcode == XTIROpFieldAddr && l && !l.isArray;
                BOOL inner = ip.opcode == XTIROpElementAddr && l && l.isArray && !isRoot;
                if ((!field && !inner) || o1.intValue >= (int64_t)l.fieldCount)
                    continue;
                cKey[rk] = ck;
                cOff[rk] = @(off + [l fieldOffsetAt:(NSUInteger)o1.intValue]);
                cTy[rk] = [l fieldTypeAt:(NSUInteger)o1.intValue];
                cRoot[rk] = cRoot[vk];
                }
    // Every use of them must be one of those, or a load or store of a field
    // the word holds; a field of the word's own type is a pointer to a word
    // and may be used as any.
    for (XTIRBlock* bb in f.blocks)
        for (XTIRInsn* ip in pwAll(bb))
            {
            BOOL resIn = ip.result && cKey[@(ip.result.valueId)];
            for (NSUInteger k = 0; k < ip.operands.count; k++)
                {
                XTIROperand* o = ip.operands[k];
                if (o.kind != XTIROperandKindUse)
                    continue;
                NSNumber* vk = @(o.valueId);
                NSString* bk = baseOf[vk];
                NSString* ck = cKey[vk];
                if (bk)
                    {
                    if (!(k == 0 && resIn && ip.opcode == XTIROpElementAddr))
                        {
                        [bad addObject:bk];
                        [fuWhole addObject:bk];
                        }
                    continue;
                    }
                if (!ck)
                    continue;
                if (k == 0 && resIn)
                    continue;
                XTIRType* t = cTy[vk];
                XTIRType* wt = XTParWordOf(sty[ck]);
                BOOL root = [cRoot[vk] isEqualToNumber:vk];
                pwNoteFieldUse(ip, k, root, ck, cOff[vk].unsignedIntValue, t, fuRead, fuWrite, fuWhole);
                if (!root && pwSame(t, wt) && cOff[vk].unsignedIntValue % pwWidth(wt) == 0)
                    continue;
                BOOL access = k == 0 && !root && (ip.opcode == XTIROpLoad || (ip.opcode == XTIROpStore && ip.operands.count >= 2));
                if (!access || !pwHolds(wt, t, cOff[vk].unsignedIntValue))
                    [bad addObject:ck];
                // A field narrower than its word is written with the bytes
                // around it, which another work item writing another field of
                // the element would lose: only at the item's own index, which
                // no other item writes.
                else if (ip.opcode == XTIROpStore && (pwWidth(t) < pwWidth(wt) || t.kind == XTIRTypeKindBool))
                    {
                    XTIRInsn* re = def[cRoot[vk]];
                    if (!re || re.operands.count != 2 || !pwOwnIndex(re.operands[1], selfId, def, phiDef))
                        {
                        [bad addObject:ck];
                        why = @"it writes a field of an array of structs narrower than the word its GPU version writes, "
                              @"at an element another work item may write";
                        }
                    }
                }
            }
    // The captured pointers: their field in the object must be loaded only,
    // so the object's layout can say it points to words.
    for (XTIRBlock* bb in f.blocks)
        for (XTIRInsn* ip in pwAll(bb))
            for (NSUInteger k = 0; k < ip.operands.count; k++)
                {
                XTIROperand* o = ip.operands[k];
                if (o.kind != XTIROperandKindUse)
                    continue;
                int64_t fk = pwSelfField(def[@(o.valueId)], selfId);
                if (fk < 0)
                    continue;
                NSString* key = [NSString stringWithFormat:@"b%lld", (long long)fk];
                if (!sty[key])
                    continue;
                BOOL isBase = ip.result && baseOf[@(ip.result.valueId)];
                if (!(k == 0 && ip.opcode == XTIROpLoad && isBase))
                    [bad addObject:key];
                }
    if (!gParFieldReport)
        gParFieldReport = pwFieldReport(keys, sty, fuRead, fuWrite, fuWhole);
    // The slices (#146).
    NSMutableArray<XTIRLayoutField*>* sliceFields = [NSMutableArray array];
    if (slices)
        {
        XTIRType* selfT0 = f.paramTypes[0];
        XTIRLayout* ol0 = selfT0.kind == XTIRTypeKindPtr && selfT0.pointeeType.kind == XTIRTypeKindAgg
                              ? selfT0.pointeeType.layout : nil;
        // The buffers the block has already: its captured pointers to numbers.
        NSUInteger bufs = 0;
        for (NSUInteger k = 3; ol0 && k < ol0.fieldCount; k++)
            {
            XTIRType* t = [ol0 fieldTypeAt:k];
            if (t.kind == XTIRTypeKindPtr && t.pointeeType.kind != XTIRTypeKindAgg && t.pointeeType.byteWidth)
                bufs++;
            }
        uint32_t nextOff = ol0 ? (ol0.size + 7) & ~7u : 0;
        // key -> field offset -> [slice field index, type, read, written]
        NSMutableDictionary<NSString*, NSMutableDictionary<NSNumber*, NSMutableArray*>*>* plan = [NSMutableDictionary dictionary];
        for (NSString* key in keys)
            {
            if (!ol0 || ![key hasPrefix:@"b"] || [bad containsObject:key] || [fuWhole containsObject:key])
                continue;
            NSDictionary* rd = fuRead[key];
            NSDictionary* wr = fuWrite[key];
            NSMutableDictionary<NSNumber*, XTIRType*>* used = [NSMutableDictionary dictionary];
            BOOL ok = YES;
            for (NSDictionary* m in @[ rd ?: @{}, wr ?: @{} ])
                for (NSNumber* off in m)
                    {
                    XTIRType* t = m[off][1];
                    if (!pwLeaf(t) || (used[off] && !pwSame(used[off], t)))
                        ok = NO;
                    used[off] = t;
                    }
            uint32_t ub = 0;
            for (NSNumber* off in used)
                ub += pwWidth(used[off]);
            uint32_t size = sty[key].layout.size;
            if (!ok || !used.count || ub >= size || bufs + used.count > 8)
                continue;
            bufs += used.count;
            NSMutableDictionary<NSNumber*, NSMutableArray*>* kp = [NSMutableDictionary dictionary];
            for (NSNumber* off in [used.allKeys sortedArrayUsingSelector:@selector(compare:)])
                {
                XTIRType* t = used[off];
                XTIRType* pt = pwPtr(selfT0, t);
                kp[off] = [@[ @(ol0.fieldCount + sliceFields.count), t, @(rd[off] != nil), @(wr[off] != nil) ] mutableCopy];
                [sliceFields addObject:[[XTIRLayoutField alloc] initWithOffset:nextOff type:pt]];
                nextOff += 8;
                [slices appendFormat:@" slice=%lu:%lld:%u:%u:%u:%@", (unsigned long)(ol0.fieldCount + sliceFields.count - 1 - 3),
                                     [[key substringFromIndex:1] longLongValue] - 3, size, off.unsignedIntValue, pwWidth(t),
                                     rd[off] && wr[off] ? @"rw" : rd[off] ? @"r" : @"w"];
                }
            plan[key] = kp;
            }
        if (plan.count)
            {
            [slices appendString:@" sliced"];
            // Each base load of a sliced array: its slices' pointers loaded
            // beside it, from the object's new fields.
            NSMutableDictionary<NSString*, XTIRValue*>* sliceOf = [NSMutableDictionary dictionary];   // "<base id>:<off>"
            for (XTIRBlock* bb in f.blocks)
                for (NSUInteger i = 0; i < bb.instructions.count; i++)
                    {
                    XTIRInsn* ip = bb.instructions[i];
                    NSString* bk = ip.result ? baseOf[@(ip.result.valueId)] : nil;
                    if (!bk || !plan[bk] || ip.opcode != XTIROpLoad || ip.operands.count < 2)
                        continue;
                    NSUInteger at = i + 1;
                    for (NSNumber* off in [plan[bk].allKeys sortedArrayUsingSelector:@selector(compare:)])
                        {
                        NSArray* e = plan[bk][off];
                        XTIRType* pt = pwPtr(selfT0, e[1]);
                        XTIRValue* fa = pwNew(f, pwPtr(selfT0, pt), bb);
                        XTIRValue* sp = pwNew(f, pt, bb);
                        [bb.instructions insertObject:pwOp(XTIROpFieldAddr, fa, @[ [XTIROperand useWithValueId:selfId],
                                                                                    pwImm([e[0] longLongValue], [XTIRType u32Type]) ])
                                              atIndex:at++];
                        [bb.instructions insertObject:pwOp(XTIROpLoad, sp, @[ pwUse(fa), ip.operands[1] ]) atIndex:at++];
                        sliceOf[[NSString stringWithFormat:@"%llu:%@", (unsigned long long)ip.result.valueId, off]] = sp;
                        }
                    i = at - 1;
                    }
            // Each access through a sliced array's field: through its slice.
            for (XTIRBlock* bb in f.blocks)
                for (NSUInteger i = 0; i < bb.instructions.count; i++)
                    {
                    XTIRInsn* ip = bb.instructions[i];
                    if (!(ip.opcode == XTIROpLoad || (ip.opcode == XTIROpStore && ip.operands.count >= 2)))
                        continue;
                    XTIROperand* a = ip.operands[0];
                    if (a.kind != XTIROperandKindUse)
                        continue;
                    NSString* lk = cKey[@(a.valueId)];
                    if (!lk || !plan[lk] || [cRoot[@(a.valueId)] isEqualToNumber:@(a.valueId)])
                        continue;
                    XTIRInsn* re = def[cRoot[@(a.valueId)]];
                    XTIRValue* sp = sliceOf[[NSString stringWithFormat:@"%llu:%@", (unsigned long long)re.operands[0].valueId,
                                                                       cOff[@(a.valueId)]]];
                    if (!re || re.operands.count != 2 || !sp)
                        continue;
                    XTIRValue* ea = pwNew(f, sp.type, bb);
                    [bb.instructions insertObject:pwOp(XTIROpElementAddr, ea, @[ pwUse(sp), re.operands[1] ]) atIndex:i];
                    i++;
                    NSMutableArray<XTIROperand*>* ops = [ip.operands mutableCopy];
                    ops[0] = pwUse(ea);
                    [ip replaceOperands:ops];
                    }
            // What the sliced arrays' addresses were is dead now: dropped,
            // a base load's memory token handed on to its users.
            BOOL more = YES;
            while (more)
                {
                more = NO;
                NSMutableSet<NSNumber*>* usedIds = [NSMutableSet set];
                for (XTIRBlock* bb in f.blocks)
                    for (XTIRInsn* ip in pwAll(bb))
                        for (XTIROperand* o in ip.operands)
                            if (o.kind == XTIROperandKindUse)
                                [usedIds addObject:@(o.valueId)];
                for (XTIRBlock* bb in f.blocks)
                    for (NSInteger i = (NSInteger)bb.instructions.count - 1; i >= 0; i--)
                        {
                        XTIRInsn* ip = bb.instructions[(NSUInteger)i];
                        NSNumber* rk = ip.result ? @(ip.result.valueId) : nil;
                        NSString* k = rk ? (baseOf[rk] ?: cKey[rk]) : nil;
                        if (!k || !plan[k] || [usedIds containsObject:rk])
                            continue;
                        if (ip.memoryResult && ip.operands.count >= 2)
                            pwReplaceUses(f, ip.memoryResult.valueId, ip.operands[1]);
                        [bb.instructions removeObjectAtIndex:(NSUInteger)i];
                        more = YES;
                        }
                }
            for (NSString* k in plan)
                [bad addObject:k];   // the word rewrite leaves them be
            }
        }
    BOOL any = NO;
    for (NSString* key in keys)
        if (![bad containsObject:key])
            any = YES;
    if (!any && !sliceFields.count)
        return why;
    // The rewrite.
    NSMutableDictionary<NSNumber*, XTIRType*>* fieldRetyped = [NSMutableDictionary dictionary];
    for (XTIRBlock* bb in f.blocks)
        {
        NSUInteger i = 0;
        while (i < bb.instructions.count)
            {
            XTIRInsn* ip = bb.instructions[i];
            XTIRValue* r = ip.result;
            XTIROperand* o0 = ip.operands.count ? ip.operands[0] : nil;
            NSNumber* rk = r ? @(r.valueId) : nil;
            NSString* bk = rk ? baseOf[rk] : nil;
            NSString* ck = rk ? cKey[rk] : nil;
            NSNumber* ak = o0 && o0.kind == XTIROperandKindUse ? @(o0.valueId) : nil;
            NSString* lk = ak ? cKey[ak] : nil;
            if (lk && ![bad containsObject:lk] && (ip.opcode == XTIROpLoad || ip.opcode == XTIROpStore))
                {
                i = pwAccess(f, bb, i, ip, cTy[ak], cOff[ak].unsignedIntValue, XTParWordOf(sty[lk]),
                             (XTIRValueId)cRoot[ak].unsignedLongLongValue);
                continue;
                }
            if (bk && ![bad containsObject:bk])
                {
                XTIRType* wt = XTParWordOf(sty[bk]);
                XTIRType* pt = pwPtr(r.type, wt);
                bb.instructions[i] = pwRebuilt(ip, pwRetyped(f, r, pt), nil);
                if (ip.opcode == XTIROpLoad)
                    {
                    // Its field in the object points to words now.
                    XTIRInsn* fa = def[ak];
                    XTIRValue* fr = pwRetyped(f, fa.result, pwPtr(fa.result.type, pt));
                    XTIRBlock* fb = nil;
                    NSUInteger fi = NSNotFound;
                    for (XTIRBlock* b2 in f.blocks)
                        {
                        NSUInteger q = [b2.instructions indexOfObjectIdenticalTo:fa];
                        if (q != NSNotFound)
                            {
                            fb = b2;
                            fi = q;
                            }
                        }
                    XTIRInsn* nfa = pwRebuilt(fa, fr, nil);
                    if (fb)
                        fb.instructions[fi] = nfa;
                    def[ak] = nfa;
                    fieldRetyped[@(fa.operands[1].intValue)] = pt;
                    }
                i++;
                continue;
                }
            if (!ck || [bad containsObject:ck])
                {
                i++;
                continue;
                }
            XTIRType* wt = XTParWordOf(sty[ck]);
            XTIRType* pt = pwPtr(r.type, wt);
            XTIRValueId root = (XTIRValueId)cRoot[rk].unsignedLongLongValue;
            if (root == r.valueId)
                {
                // [i] of the struct: [i * (size / word)] of the word.
                uint32_t n = sty[ck].layout.size / pwWidth(wt);
                XTIROperand* io = ip.operands[1];
                XTIROperand* scaled = nil;
                if (io.kind == XTIROperandKindImmI)
                    scaled = pwImm(io.intValue * (int64_t)n, io.type);
                else if (io.kind == XTIROperandKindUse)
                    {
                    XTIRType* it = [f valueForId:io.valueId].type;
                    XTIRValue* mv = pwNew(f, it, bb);
                    [bb.instructions insertObject:pwOp(XTIROpMul, mv, @[ pwUse([f valueForId:io.valueId]), pwImm(n, it) ])
                                          atIndex:i];
                    i++;
                    scaled = pwUse(mv);
                    }
                bb.instructions[i] = pwRebuilt(ip, pwRetyped(f, r, pt), scaled ? @[ ip.operands[0], scaled ] : nil);
                }
            else
                {
                // A field: the word it starts in.
                uint32_t off = cOff[rk].unsignedIntValue;
                bb.instructions[i] = pwOp(XTIROpElementAddr, pwRetyped(f, r, pt),
                                          @[ [XTIROperand useWithValueId:root], pwImm(off / pwWidth(wt), [XTIRType u32Type]) ]);
                }
            i++;
            }
        }
    // The object's layout, in this copy: each captured pointer's field points
    // to words, and the slices' fields follow the others.
    if (!fieldRetyped.count && !sliceFields.count)
        return why;
    XTIRType* selfT = f.paramTypes[0];
    XTIRLayout* ol = selfT.kind == XTIRTypeKindPtr && selfT.pointeeType.kind == XTIRTypeKindAgg ? selfT.pointeeType.layout : nil;
    if (!ol)
        return why;
    NSMutableArray<XTIRLayoutField*>* fields = [NSMutableArray array];
    for (NSUInteger k = 0; k < ol.fieldCount; k++)
        [fields addObject:[[XTIRLayoutField alloc] initWithOffset:[ol fieldOffsetAt:k]
                                                             type:fieldRetyped[@(k)] ?: [ol fieldTypeAt:k]]];
    [fields addObjectsFromArray:sliceFields];
    uint32_t nsize = sliceFields.count ? sliceFields.lastObject.byteOffset + 8 : ol.size;
    XTIRLayout* nl = [[XTIRLayout alloc] initWithSize:nsize alignment:1 fields:fields];
    XTIRType* nt = pwPtr(selfT, [XTIRType aggWithLayout:nl]);
    [f setParamType:nt atIndex:0];
    pwRetyped(f, [f valueForId:selfId], nt);
        return why;
    }

@implementation XTIRParCheck

static BOOL gEmitsMetal = NO;
static BOOL gEmitsPTX = NO;
static BOOL gEmitsSPIRV = NO;
static BOOL gEmitsWGSL = NO;
static BOOL gParBoundsCheck = NO;

+ (void)setStructNames:(nullable NSDictionary<NSNumber*, NSArray<NSString*>*>*)names
    {
    gParStructNames = names;
    }

+ (void)setEmitsMetal:(BOOL)on
    {
    gEmitsMetal = on;
    }

+ (void)setEmitsPTX:(BOOL)on
    {
    gEmitsPTX = on;
    }

+ (void)setEmitsWGSL:(BOOL)on
    {
    gEmitsWGSL = on;
    }

+ (void)setEmitsSPIRV:(BOOL)on
    {
    gEmitsSPIRV = on;
    }

static BOOL gParAllAutoDemoted;
+ (BOOL)allAutoDemoted
    {
    return gParAllAutoDemoted;
    }

+ (void)setBoundsCheck:(BOOL)on
    {
    gParBoundsCheck = on;
    }

// Library effect summaries (#1589): an imported function's symbol -> the
// marker its library defines while the function stays pure, and the markers a
// par block here relied on (each referenced at load, so a library rebuilt
// with that function impure is refused). `gParFns`: the module's functions by
// name when checkModule began, as the port's _parFns. Mirrored in the port.
static NSDictionary<NSString*, NSString*>* gPureImports = nil;
static NSString* gPureTag = nil;
static NSMutableSet<NSString*>* gPureUsed = nil;
static NSDictionary<NSString*, XTIRFunction*>* gParFns = nil;

+ (void)setPureImports:(NSDictionary<NSString*, NSString*>*)imports tag:(NSString*)tag
    {
    gPureImports = imports.count ? [imports copy] : nil;
    gPureTag = [tag copy];
    }

// Own-index writers (#1774): an imported function's symbol -> the marker its
// library defines while the function writes through its pointer arguments
// only at the element its index argument names, and the pairs (pointer
// argument, index argument) it does so for, flat. The pairs this module's
// functions have (empty: none), as asked; the pure functions and string
// constants that summary asks about; and whether the block being checked is
// one the compiler lifted by itself. Mirrored in the port.
static NSDictionary<NSString*, NSString*>* gOwnIdxImports = nil;
static NSDictionary<NSString*, NSArray<NSNumber*>*>* gOwnIdxSums = nil;
static NSMutableDictionary<NSString*, NSArray<NSNumber*>*>* gOwnIdxMemo = nil;
static NSMutableDictionary<NSString*, NSNumber*>* gOwnIdxPure = nil;
static NSMutableSet<NSString*>* gOwnIdxLits = nil;
static BOOL gParDepAuto = NO;

+ (void)setOwnIdxImports:(NSDictionary<NSString*, NSString*>*)markers sums:(NSDictionary<NSString*, NSArray<NSNumber*>*>*)sums
    {
    gOwnIdxImports = markers.count ? [markers copy] : nil;
    gOwnIdxSums = markers.count ? [sums copy] : nil;
    }

// The first pure library function (#1589) or own-index writer (#1774) f or
// a function it calls here calls, or nil. As the port's parLibraryCall.
static NSString* _Nullable parLibraryCall(XTIRModule* module, NSDictionary<NSString*, XTIRFunction*>* fns, XTIRFunction* f,
                                          NSMutableSet<NSString*>* seen)
    {
    if ((!gPureImports && !gOwnIdxImports) || [seen containsObject:f.name])
        return nil;
    [seen addObject:f.name];
    for (XTIRBlock* bb in f.blocks)
        for (XTIRInsn* n in bb.instructions)
            {
            if (n.opcode != XTIROpCall || n.operands.count == 0)
                continue;
            XTIROperand* c = n.operands[0];
            if (c.kind != XTIROperandKindSym)
                continue;
            NSString* name = [module symbolForId:c.symbolId].name;
            if (!name)
                continue;
            if (gPureImports[name])
                return name;
            if (gOwnIdxImports[name])
                return name;
            XTIRFunction* callee = fns[name];
            if (callee)
                {
                NSString* inner = parLibraryCall(module, fns, callee, seen);
                if (inner)
                    return inner;
                }
            }
    return nil;
    }

// The markers the par blocks relied on (#1589), each referenced from a
// load-time function as the class layout's symbol is (#1572): the loader then
// refuses a library rebuilt with one of those functions impure, rather than
// the program racing on it. As the port's parPureRefs.
static void parPureRefs(XTIRModule* module)
    {
    if (gPureUsed.count == 0)
        return;
    NSArray<NSString*>* mks = [gPureUsed.allObjects sortedArrayUsingComparator:^NSComparisonResult(NSString* a, NSString* b) {
      int c = strcmp(a.UTF8String, b.UTF8String);
      return c < 0 ? NSOrderedAscending : c > 0 ? NSOrderedDescending : NSOrderedSame;
    }];
    uint32_t h = 2166136261u;
    NSMutableString* seed = [NSMutableString stringWithString:gPureTag ?: @""];
    for (NSString* mk in mks)
        [seed appendString:mk];
    const char* sb = seed.UTF8String;
    for (size_t i = 0; sb[i]; i++)
        {
        h ^= (uint32_t)(uint8_t)sb[i];
        h *= 16777619u;
        }
    NSString* fname = [NSString stringWithFormat:@"__xc_pure_refs_%08x", h];
    XTIRType* vp = [XTIRType ptrToType:[XTIRType voidType] window:XTIRWindowUnbanked];
    XTIRType* vpp = [XTIRType ptrToType:vp window:XTIRWindowUnbanked];
    XTIRBlock* b = [[XTIRBlock alloc] init];
    b.name = @"bb_entry";
    XTIRFunction* fn = [[XTIRFunction alloc] initWithName:fname
                                               returnType:[XTIRType voidType]
                                               paramTypes:@[ [XTIRType memoryType] ]
                                               entryBlock:b];
    XTIRValue* mem = [[XTIRValue alloc] initWithValueId:[fn allocateValueId]
                                                   type:[XTIRType memoryType]
                                                defSite:[XTIRDefSite parameterDef]];
    [fn registerValue:mem];
    for (NSString* mk in mks)
        {
        // The marker, `i32 <marker>(void)`, defined by the library.
        XTIRBlock* me = [[XTIRBlock alloc] init];
        me.name = @"bb_entry";
        XTIRFunction* mf = [[XTIRFunction alloc] initWithName:mk
                                                   returnType:[XTIRType i32Type]
                                                   paramTypes:@[ [XTIRType memoryType] ]
                                                   entryBlock:me];
        XTIRSymbol* ms = [XTIRSymbol functionWithName:mk function:mf type:nil];
        ms.attributes = @{@"banked" : @NO, @"cabi" : @NO, @"cloaked" : @NO, @"variadic" : @NO, @"extern" : @YES};
        XTIRSymbolId mid = [module addSymbol:ms];
        NSString* rn = [@"__xcc_pure_ref_" stringByAppendingString:mk];
        XTIRSymbolId rid = [module addSymbol:[XTIRSymbol dataGlobalWithName:rn type:vp volatile:NO escapes:YES taskLocal:NO]];
        XTIRValue* av = [[XTIRValue alloc] initWithValueId:[fn allocateValueId]
                                                      type:vp
                                                   defSite:[[XTIRDefSite alloc] initWithBlock:b insnIndex:b.instructions.count]];
        [fn registerValue:av];
        [b.instructions addObject:[[XTIRInsn alloc] initWithOpcode:XTIROpAddrOf
                                                            result:av
                                                          operands:@[ [XTIROperand symWithSymbolId:mid] ]
                                                            dbgLoc:nil]];
        XTIRValue* rv = [[XTIRValue alloc] initWithValueId:[fn allocateValueId]
                                                      type:vpp
                                                   defSite:[[XTIRDefSite alloc] initWithBlock:b insnIndex:b.instructions.count]];
        [fn registerValue:rv];
        [b.instructions addObject:[[XTIRInsn alloc] initWithOpcode:XTIROpAddrOf
                                                            result:rv
                                                          operands:@[ [XTIROperand symWithSymbolId:rid] ]
                                                            dbgLoc:nil]];
        XTIRInsn* st = [[XTIRInsn alloc] initWithOpcode:XTIROpStore
                                                 result:nil
                                               operands:@[ [XTIROperand useWithValueId:rv.valueId], [XTIROperand useWithValueId:av.valueId],
                                                           [XTIROperand useWithValueId:mem.valueId] ]
                                                 dbgLoc:nil];
        XTIRValue* nm = [[XTIRValue alloc] initWithValueId:[fn allocateValueId]
                                                      type:[XTIRType memoryType]
                                                   defSite:[[XTIRDefSite alloc] initWithBlock:b insnIndex:b.instructions.count]];
        [fn registerValue:nm];
        st.memoryResult = nm;
        [b.instructions addObject:st];
        mem = nm;
        }
    [b setTerminator:[[XTIRInsn alloc] initWithOpcode:XTIROpReturn
                                               result:nil
                                             operands:@[ [XTIROperand useWithValueId:mem.valueId] ]
                                               dbgLoc:nil]];
    [module addFunction:fn];
    XTIRSymbol* fs = [XTIRSymbol functionWithName:fname function:fn type:nil];
    fs.attributes = @{@"banked" : @NO, @"cabi" : @NO, @"cloaked" : @NO, @"variadic" : @NO};
    [module addSymbol:fs];
    [module.moduleInitFunctionNames addObject:fname];
    }

// The opcodes the port marks OPF_PURE: a value computed from operands alone.
static BOOL parPureOpcode(XTIROpcode oc)
    {
    switch (oc)
        {
        case XTIROpConst: case XTIROpCopy: case XTIROpAdd: case XTIROpSub: case XTIROpMul: case XTIROpNeg:
        case XTIROpFAdd: case XTIROpFSub: case XTIROpFMul: case XTIROpFNeg: case XTIROpFSqrt:
        case XTIROpAnd: case XTIROpOr: case XTIROpXor: case XTIROpNot: case XTIROpShl: case XTIROpLShr:
        case XTIROpAShr: case XTIROpRol: case XTIROpRor: case XTIROpSExt: case XTIROpZExt: case XTIROpTrunc:
        case XTIROpBitcast: case XTIROpIntToPtr: case XTIROpPtrToInt: case XTIROpFpToSI: case XTIROpFpToUI:
        case XTIROpSIToFp: case XTIROpUIToFp: case XTIROpFpExt: case XTIROpFpTrunc: case XTIROpICmp:
        case XTIROpFCmp: case XTIROpSelect: case XTIROpAddrOf: case XTIROpFieldAddr: case XTIROpElementAddr:
            return YES;
        default:
            return NO;
        }
    }

// Whether any instruction, phi or terminator of f uses v. As the port's
// libValueUsed.
static BOOL libValueUsed(XTIRFunction* f, XTIRValue* v)
    {
    for (XTIRBlock* bb in f.blocks)
        {
        NSMutableArray<XTIRInsn*>* all = [NSMutableArray array];
        [all addObjectsFromArray:bb.phiNodes];
        [all addObjectsFromArray:bb.instructions];
        if (bb.terminator)
            [all addObject:bb.terminator];
        for (XTIRInsn* n in all)
            for (XTIROperand* o in n.operands)
                if (o.kind == XTIROperandKindUse && o.valueId == v.valueId)
                    return YES;
        }
    return NO;
    }

// Whether the function named returns a value that depends on its arguments'
// values alone (#1589): no memory touched (no load or store, no address but a
// string constant's), and no call but to such a function here, a maths
// intrinsic, or a trap (a check that stops the program). What a library's
// interface calls pure, for its clients' par blocks. As the port's libPureFn.
static BOOL libPureFn(XTIRModule* module, NSString* name, NSUInteger depth, NSMutableDictionary<NSString*, NSNumber*>* memo,
                      NSSet<NSString*>* lits)
    {
    NSNumber* had = memo[name];
    if (had)
        return had.boolValue;
    if (depth > 4)
        return NO;
    XTIRFunction* f = gParFns[name];
    if (!f || f.blocks.count == 0)
        return NO;
    memo[name] = @NO; // recursion: not pure
    BOOL ok = YES;
    for (NSUInteger b = 0; ok && b < f.blocks.count; b++)
        {
        XTIRBlock* bb = f.blocks[b];
        for (NSUInteger i = 0; ok && i < bb.instructions.count; i++)
            {
            XTIRInsn* n = bb.instructions[i];
            XTIROpcode oc = n.opcode;
            XTIROperand* c = n.operands.count > 0 ? n.operands[0] : nil;
            if (oc == XTIROpCall)
                {
                NSString* cn = c && c.kind == XTIROperandKindSym ? [module symbolForId:c.symbolId].name : nil;
                if (!c || c.kind != XTIROperandKindSym)
                    ok = NO;
                else if (!XTIRRuntimeIsTrap(cn) && !isMathIntrinsic(cn) && !libPureFn(module, cn, depth + 1, memo, lits))
                    ok = NO;
                continue;
                }
            // An address nothing uses (a static method's class data's)
            // touches nothing; a string constant's is read-only.
            if (oc == XTIROpAddrOf)
                {
                BOOL lit = c && c.kind == XTIROperandKindSym && [lits containsObject:[module symbolForId:c.symbolId].name ?: @""];
                if (!lit && (!n.result || libValueUsed(f, n.result)))
                    ok = NO;
                continue;
                }
            if (!parPureOpcode(oc))
                ok = NO;
            }
        }
    memo[name] = @(ok);
    return ok;
    }

+ (NSSet<NSString*>*)pureFunctionsIn:(XTIRModule*)module
    {
    NSMutableSet<NSString*>* out = [NSMutableSet set];
    if (!gParFns)
        return out;
    NSMutableSet<NSString*>* lits = [NSMutableSet set];
    for (XTIRSymbol* s in module.symbols)
        if (s.kind == XTIRSymbolKindStringLit && s.name)
            [lits addObject:s.name];
    NSMutableDictionary<NSString*, NSNumber*>* memo = [NSMutableDictionary dictionary];
    for (XTIRFunction* f in module.functions)
        if (libPureFn(module, f.name, 0, memo, lits))
            [out addObject:f.name];
    return out;
    }

// The parameter a value is (#1774), by its index, or -1: the parameter, a
// widening or copy of one, or a load of a slot that holds one. As the port's
// parParamOf.
static int64_t parParamOf(XTIROperand* o, NSDictionary<NSNumber*, NSNumber*>* pidx, NSDictionary<NSNumber*, XTIRInsn*>* def,
                          NSDictionary<NSNumber*, NSNumber*>* slotParam, NSUInteger depth)
    {
    if (depth > 16 || o.kind != XTIROperandKindUse)
        return -1;
    NSNumber* q = pidx[@(o.valueId)];
    if (q)
        return (int64_t)q.unsignedIntValue;
    XTIRInsn* d = def[@(o.valueId)];
    if (!d || d.operands.count == 0)
        return -1;
    if (d.opcode == XTIROpZExt || d.opcode == XTIROpSExt || d.opcode == XTIROpCopy)
        return parParamOf(d.operands[0], pidx, def, slotParam, depth + 1);
    if (d.opcode != XTIROpLoad && d.opcode != XTIROpLoadVolatile)
        return -1;
    XTIROperand* a = d.operands[0];
    XTIRInsn* ad = a.kind == XTIROperandKindUse ? def[@(a.valueId)] : nil;
    if (!ad || ad.opcode != XTIROpAddrOf || ad.operands[0].kind != XTIROperandKindUse)
        return -1;
    NSNumber* sp = slotParam[@(ad.operands[0].valueId)];
    return sp ? sp.longLongValue : -1;
    }

// Whether an address is an AddrOf of the slot named. As the port's parSlotIs.
static BOOL parSlotIs(XTIROperand* a, NSNumber* skey, NSDictionary<NSNumber*, XTIRInsn*>* def)
    {
    if (a.kind != XTIROperandKindUse)
        return NO;
    XTIRInsn* ad = def[@(a.valueId)];
    if (!ad || ad.opcode != XTIROpAddrOf || ad.operands.count == 0)
        return NO;
    XTIROperand* s = ad.operands[0];
    return s.kind == XTIROperandKindUse && s.valueId == skey.unsignedIntValue;
    }

static BOOL parMemAccess(XTIRInsn* n)
    {
    return n.opcode == XTIROpLoad || n.opcode == XTIROpLoadVolatile || n.opcode == XTIROpStore || n.opcode == XTIROpStoreVolatile;
    }

// The pairs (p, k), flat and in order, for which the function named is an
// own-index writer (#1774), or nil: every access through a pointer parameter
// p is a read or write of p[k], k an integer parameter (through a widening or
// a copy, and through the slots a -g build spills parameters to: a local
// whose first access in the entry block stores the parameter, and every store
// the parameter again); p goes nowhere else (not stored, passed, compared or
// offset). Otherwise the function is as libPureFn asks: no other memory
// touched, and no call but to a pure function, a maths intrinsic or a trap.
// A pointer parameter on no pair is not dereferenced at all. A cut (a Trunc)
// of k is no k: (u8)k names the same element for k and k + 256. As the
// port's parOwnIdxOf.
static NSArray<NSNumber*>* _Nullable parOwnIdxOf(XTIRModule* module, NSString* name)
    {
    XTIRFunction* g = gParFns[name];
    if (!g || g.blocks.count == 0 || g.paramTypes.count < 2)
        return nil;
    NSUInteger np = g.paramTypes.count - 1;
    if (np > 1000 || g.paramTypes[np].kind != XTIRTypeKindMemory)
        return nil;
    if (!gOwnIdxPure)
        {
        gOwnIdxPure = [NSMutableDictionary dictionary];
        gOwnIdxLits = [NSMutableSet set];
        for (XTIRSymbol* s in module.symbols)
            if (s.kind == XTIRSymbolKindStringLit && s.name)
                [gOwnIdxLits addObject:s.name];
        }
    // Parameter q is value q.
    NSMutableDictionary<NSNumber*, NSNumber*>* pidx = [NSMutableDictionary dictionary];
    for (NSUInteger q = 0; q < np; q++)
        pidx[@(q)] = @(q);
    BOOL (^isPtrParam)(int64_t) = ^BOOL(int64_t v) {
      return v >= 0 && g.paramTypes[(NSUInteger)v].kind == XTIRTypeKindPtr;
    };
    NSMutableDictionary<NSNumber*, XTIRInsn*>* def = [NSMutableDictionary dictionary];
    NSMutableArray<XTIRInsn*>* all = [NSMutableArray array];
    NSMutableArray<XTIRInsn*>* terms = [NSMutableArray array];
    for (XTIRBlock* bb in g.blocks)
        {
        [all addObjectsFromArray:bb.phiNodes];
        [all addObjectsFromArray:bb.instructions];
        if (bb.terminator)
            [terms addObject:bb.terminator];
        }
    // Each value's uses: [instruction, operand index], flat.
    NSMutableDictionary<NSNumber*, NSMutableArray*>* uses = [NSMutableDictionary dictionary];
    NSUInteger nAll = all.count;
    [all addObjectsFromArray:terms];
    for (XTIRInsn* n in all)
        {
        if (n.result)
            def[@(n.result.valueId)] = n;
        for (NSUInteger k = 0; k < n.operands.count; k++)
            {
            XTIROperand* o = n.operands[k];
            if (o.kind != XTIROperandKindUse)
                continue;
            NSMutableArray* us = uses[@(o.valueId)];
            if (!us)
                {
                us = [NSMutableArray array];
                uses[@(o.valueId)] = us;
                }
            [us addObject:n];
            [us addObject:@(k)];
            }
        }
    // The locals whose address is taken (the -g slots): an address used only
    // to load or store through.
    NSMutableArray<NSNumber*>* sk = [NSMutableArray array];
    NSMutableSet<NSNumber*>* slots = [NSMutableSet set];
    for (XTIRInsn* n in all)
        {
        if (n.opcode != XTIROpAddrOf || n.operands.count == 0 || n.operands[0].kind != XTIROperandKindUse)
            continue;
        NSNumber* skey = @(n.operands[0].valueId);
        if (def[skey] || pidx[skey] || !n.result)
            return nil;
        NSArray* us = uses[@(n.result.valueId)];
        for (NSUInteger u = 0; u < us.count; u += 2)
            if (!parMemAccess(us[u]) || [us[u + 1] unsignedIntegerValue] != 0)
                return nil;
        if (![slots containsObject:skey])
            {
            [slots addObject:skey];
            [sk addObject:skey];
            }
        }
    // The slots that hold a parameter wherever they are read.
    NSMutableDictionary<NSNumber*, NSNumber*>* slotParam = [NSMutableDictionary dictionary];
    XTIRBlock* entry = g.blocks[0];
    for (NSUInteger pass = 0; pass < 4; pass++)
        for (NSNumber* skey in sk)
            {
            int64_t held = -1;
            BOOL one = YES;
            BOOL firstStore = NO;
            BOOL seenEntry = NO;
            for (XTIRInsn* n in entry.instructions)
                {
                BOOL isSt = n.opcode == XTIROpStore || n.opcode == XTIROpStoreVolatile;
                if (!isSt && n.opcode != XTIROpLoad && n.opcode != XTIROpLoadVolatile)
                    continue;
                if (n.operands.count == 0 || !parSlotIs(n.operands[0], skey, def))
                    continue;
                firstStore = isSt;
                seenEntry = YES;
                break;
                }
            for (XTIRInsn* n in all)
                {
                if ((n.opcode != XTIROpStore && n.opcode != XTIROpStoreVolatile) || n.operands.count < 2 ||
                    !parSlotIs(n.operands[0], skey, def))
                    continue;
                int64_t v = parParamOf(n.operands[1], pidx, def, slotParam, 0);
                if (v < 0 || (held >= 0 && held != v))
                    one = NO;
                held = v;
                }
            if (one && held >= 0 && seenEntry && firstStore)
                slotParam[skey] = @(held);
            }
    // Every instruction, against the rules above.
    NSMutableDictionary<NSNumber*, NSNumber*>* eaOf = [NSMutableDictionary dictionary]; // address -> p * 65536 + k
    NSMutableSet<NSNumber*>* pairs = [NSMutableSet set];                               // p * 65536 + k
    for (NSUInteger i = 0; i < all.count; i++)
        {
        BOOL term = i >= nAll;
        XTIRInsn* n = all[i];
        XTIROpcode oc = n.opcode;
        if (!term && oc == XTIROpElementAddr && n.operands.count == 2 && n.result)
            {
            int64_t bp = parParamOf(n.operands[0], pidx, def, slotParam, 0);
            if (isPtrParam(bp))
                {
                int64_t kp = parParamOf(n.operands[1], pidx, def, slotParam, 0);
                if (kp < 0 || !XTIRTypeKindIsInteger(g.paramTypes[(NSUInteger)kp].kind))
                    return nil;
                // Used only as the address a load or store goes through.
                NSArray* us = uses[@(n.result.valueId)];
                for (NSUInteger u = 0; u < us.count; u += 2)
                    if (!parMemAccess(us[u]) || [us[u + 1] unsignedIntegerValue] != 0)
                        return nil;
                eaOf[@(n.result.valueId)] = @(bp * 65536 + kp);
                continue;
                }
            }
        BOOL isLd = !term && (oc == XTIROpLoad || oc == XTIROpLoadVolatile);
        BOOL isSt = !term && (oc == XTIROpStore || oc == XTIROpStoreVolatile);
        if (isLd || isSt)
            {
            if (n.operands.count < (isSt ? 2u : 1u))
                return nil;
            XTIROperand* a0 = n.operands[0];
            NSNumber* at = a0.kind == XTIROperandKindUse ? eaOf[@(a0.valueId)] : nil;
            NSNumber* slot = nil;
            if (!at)
                {
                XTIRInsn* ad = a0.kind == XTIROperandKindUse ? def[@(a0.valueId)] : nil;
                if (!ad || ad.opcode != XTIROpAddrOf || ad.operands[0].kind != XTIROperandKindUse)
                    return nil;
                slot = @(ad.operands[0].valueId);
                }
            else
                [pairs addObject:at];
            // What a store writes: a pointer parameter only into a slot that
            // holds it; an element's address nowhere.
            for (NSUInteger k = 1; k < n.operands.count; k++)
                {
                XTIROperand* o = n.operands[k];
                if (o.kind != XTIROperandKindUse)
                    continue;
                if (eaOf[@(o.valueId)])
                    return nil;
                int64_t vp = parParamOf(o, pidx, def, slotParam, 0);
                if (isPtrParam(vp))
                    {
                    NSNumber* sp = slot ? slotParam[slot] : nil;
                    if (!isSt || k != 1 || !sp || sp.longLongValue != vp)
                        return nil;
                    }
                }
            continue;
            }
        // Anything else may not take a pointer parameter or an element's
        // address, but through a widening or a copy, whose result is checked
        // where it is used.
        BOOL pass = !term && (oc == XTIROpZExt || oc == XTIROpSExt || oc == XTIROpCopy);
        for (NSUInteger k = 0; !pass && k < n.operands.count; k++)
            {
            XTIROperand* o = n.operands[k];
            if (o.kind != XTIROperandKindUse)
                continue;
            if (eaOf[@(o.valueId)])
                return nil;
            if (isPtrParam(parParamOf(o, pidx, def, slotParam, 0)))
                return nil;
            }
        if (pass && n.operands.count > 0)
            {
            XTIROperand* o = n.operands[0];
            if (o.kind == XTIROperandKindUse && eaOf[@(o.valueId)])
                return nil;
            continue;
            }
        if (term || oc == XTIROpPhi)
            continue;
        XTIROperand* c = n.operands.count > 0 ? n.operands[0] : nil;
        if (oc == XTIROpCall)
            {
            if (!c || c.kind != XTIROperandKindSym)
                return nil;
            NSString* cn = [module symbolForId:c.symbolId].name;
            if (!cn || (!XTIRRuntimeIsTrap(cn) && !isMathIntrinsic(cn) && !libPureFn(module, cn, 1, gOwnIdxPure, gOwnIdxLits)))
                return nil;
            continue;
            }
        if (oc == XTIROpAddrOf)
            {
            if (c && c.kind == XTIROperandKindUse)
                continue; // a slot, checked above
            BOOL lit = c && c.kind == XTIROperandKindSym && [gOwnIdxLits containsObject:[module symbolForId:c.symbolId].name ?: @""];
            if (!lit && (!n.result || uses[@(n.result.valueId)]))
                return nil;
            continue;
            }
        if (!parPureOpcode(oc))
            return nil;
        }
    if (pairs.count == 0)
        return nil;
    NSMutableArray<NSNumber*>* out = [NSMutableArray array];
    for (NSNumber* pk in [pairs.allObjects sortedArrayUsingSelector:@selector(compare:)])
        {
        [out addObject:@(pk.longLongValue / 65536)];
        [out addObject:@(pk.longLongValue % 65536)];
        }
    return out;
    }

// The own-index summary of the program's function named (#1774), as
// parOwnIdxOf finds it, asked once; nil for none. As the port's parOwnIdx.
static NSArray<NSNumber*>* _Nullable parOwnIdx(XTIRModule* module, NSString* name)
    {
    if (!gOwnIdxMemo)
        gOwnIdxMemo = [NSMutableDictionary dictionary];
    NSArray<NSNumber*>* had = gOwnIdxMemo[name];
    if (!had)
        {
        had = parOwnIdxOf(module, name) ?: @[];
        gOwnIdxMemo[name] = had;
        }
    return had.count ? had : nil;
    }

+ (NSDictionary<NSString*, NSArray<NSNumber*>*>*)ownIndexFunctionsIn:(XTIRModule*)module
    {
    NSMutableDictionary<NSString*, NSArray<NSNumber*>*>* out = [NSMutableDictionary dictionary];
    if (!gParFns)
        return out;
    NSSet<NSString*>* pure = [self pureFunctionsIn:module];
    for (XTIRFunction* f in module.functions)
        {
        if ([pure containsObject:f.name])
            continue;
        NSArray<NSNumber*>* s = parOwnIdx(module, f.name);
        if (s)
            out[f.name] = s;
        }
    return out;
    }

// Whether f checks a subscript: it names a check site, the string a checked
// build's subscript check reports (`file:line:col`). As the port's
// parChecksSubscripts.
static BOOL parChecksSubscripts(XTIRModule* module, XTIRFunction* f)
    {
    NSMutableSet<NSString*>* lits = [NSMutableSet set];
    for (XTIRSymbol* g in module.symbols)
        {
        if (g.kind != XTIRSymbolKindStringLit)
            continue;
        NSString* t = [[NSString alloc] initWithData:g.stringBytes ?: [NSData data] encoding:NSUTF8StringEncoding];
        while ([t hasSuffix:@"\0"])
            t = [t substringToIndex:t.length - 1];
        if (t && [t rangeOfString:@"^.+:[0-9]+:[0-9]+$" options:NSRegularExpressionSearch].location != NSNotFound)
            [lits addObject:g.name];
        }
    if (!lits.count)
        return NO;
    for (XTIRBlock* b in f.blocks)
        for (XTIRInsn* i in b.instructions)
            for (XTIROperand* o in i.operands)
                if (o.kind == XTIROperandKindSym && [lits containsObject:[module symbolForId:o.symbolId].name ?: @""])
                    return YES;
    return NO;
    }

// Each block's gpuSource() returns a placeholder literal, `__XC_PAR_MSL_<n>__`;
// give it the kernel's source for the target's GPU (Metal on macOS, PTX for
// NVIDIA on Windows), or "" when the block stays on the CPU.
/****************************************************************************\
|* #16 step 2: a row block's kernel over its rows' elements. g, the kernel copy
|* of a block whose rows are K long, made to walk the elements: the counter
|* runs over [lo * K, hi * K), item i = counter / K, element j = counter % K,
|* and the inner loop runs its body once, for j, when j is below its bound.
|* Only when the item is that inner loop alone (see the port's parGridRewrite,
|* which this follows step for step). NO, and g untouched, otherwise.
\****************************************************************************/
static BOOL gridConst(XTIROperand* op, NSDictionary<NSNumber*, XTIRInsn*>* def, int64_t* v)
    {
    XTIROperand* o = op;
    for (int g = 0; g < 4; g++)
        {
        if (o.kind == XTIROperandKindImmI)
            {
            *v = o.intValue;
            return YES;
            }
        if (o.kind != XTIROperandKindUse)
            return NO;
        XTIRInsn* d = def[@(o.valueId)];
        if (d && d.opcode == XTIROpConst && d.operands.count && d.operands[0].kind == XTIROperandKindImmI)
            {
            *v = d.operands[0].intValue;
            return YES;
            }
        if (!d || !(d.opcode == XTIROpZExt || d.opcode == XTIROpSExt) || d.operands.count != 1)
            return NO;
        o = d.operands[0];
        }
    return NO;
    }

static BOOL gridStep(XTIRInsn* d, XTIRValueId v, NSDictionary<NSNumber*, XTIRInsn*>* def)
    {
    if (d.opcode != XTIROpAdd || d.operands.count != 2)
        return NO;
    for (NSUInteger s = 0; s < 2; s++)
        {
        XTIROperand* a = d.operands[s];
        int64_t c = 0;
        if (a.kind == XTIROperandKindUse && a.valueId == v && gridConst(d.operands[1 - s], def, &c) && c == 1)
            return YES;
        }
    return NO;
    }

static NSSet<XTIRBlock*>* gridLoop(XTIRFunction* g, XTIRBlock* header, XTIRBlock* latch)
    {
    NSMapTable<XTIRBlock*, NSMutableArray<XTIRBlock*>*>* preds = [NSMapTable strongToStrongObjectsMapTable];
    for (XTIRBlock* bb in g.blocks)
        for (XTIROperand* o in bb.terminator.operands)
            {
            if (o.kind != XTIROperandKindBlock || !o.blockRef)
                continue;
            NSMutableArray* ps = [preds objectForKey:o.blockRef];
            if (!ps)
                {
                ps = [NSMutableArray array];
                [preds setObject:ps forKey:o.blockRef];
                }
            [ps addObject:bb];
            }
    NSMutableSet<XTIRBlock*>* members = [NSMutableSet setWithObject:header];
    NSMutableArray<XTIRBlock*>* work = [NSMutableArray array];
    if (latch != header)
        {
        [members addObject:latch];
        [work addObject:latch];
        }
    while (work.count)
        {
        XTIRBlock* bb = work.lastObject;
        [work removeLastObject];
        for (XTIRBlock* p in [preds objectForKey:bb])
            {
            if ([members containsObject:p])
                continue;
            [members addObject:p];
            [work addObject:p];
            }
        }
    return members;
    }

static void gridSubst(XTIRInsn* ip, XTIRValueId from, XTIRValueId to)
    {
    BOOL any = NO;
    NSMutableArray<XTIROperand*>* ops = [NSMutableArray arrayWithCapacity:ip.operands.count];
    for (XTIROperand* o in ip.operands)
        {
        if (o.kind == XTIROperandKindUse && o.valueId == from)
            {
            [ops addObject:[XTIROperand useWithValueId:to]];
            any = YES;
            }
        else
            [ops addObject:o];
        }
    if (any)
        [ip replaceOperands:ops];
    }

+ (BOOL)gridRewrite:(XTIRFunction*)g K:(int64_t)K
    {
    if (K <= 0 || !g.blocks.count)
        return NO;
    NSMutableDictionary<NSNumber*, XTIRInsn*>* def = [NSMutableDictionary dictionary];
    XTIRInsn* ivPhi = nil;
    XTIRBlock* H = nil;
    for (XTIRBlock* bb in g.blocks)
        {
        for (XTIRInsn* ph in bb.phiNodes)
            {
            if (!ph.result)
                continue;
            def[@(ph.result.valueId)] = ph;
            if (!ivPhi)
                {
                ivPhi = ph;
                H = bb;
                }
            }
        for (XTIRInsn* ip in bb.instructions)
            if (ip.result)
                def[@(ip.result.valueId)] = ip;
        }
    if (!ivPhi || H.phiNodes.count != 1 || ivPhi.operands.count != 4)
        return NO;
    XTIRValueId iv = ivPhi.result.valueId;
    XTIRType* ivT = ivPhi.result.type;
    XTIRBlock* latchO = nil;
    XTIRInsn* ivInc = nil;
    for (NSUInteger e = 0; e < 2; e++)
        {
        XTIROperand* bo = ivPhi.operands[e * 2];
        XTIROperand* vo = ivPhi.operands[e * 2 + 1];
        XTIRInsn* d = vo.kind == XTIROperandKindUse ? def[@(vo.valueId)] : nil;
        if (d && gridStep(d, iv, def))
            {
            latchO = bo.blockRef;
            ivInc = d;
            }
        }
    XTIRInsn* hT = H.terminator;
    if (!latchO || !hT || hT.opcode != XTIROpCondBranch || hT.operands.count != 3)
        return NO;
    XTIRBlock* T = hT.operands[1].blockRef;
    XTIROperand* hc = hT.operands[0];
    XTIRInsn* hCmp = hc.kind == XTIROperandKindUse ? def[@(hc.valueId)] : nil;
    NSSet<XTIRBlock*>* outer = gridLoop(g, H, latchO);
    if (!T || ![outer containsObject:T])
        return NO;
    // The inner loop: a header in the outer loop with one phi j, from 0
    // stepped by 1, whose loop holds every other block of the outer loop that
    // has phis.
    XTIRBlock* H2 = nil;
    XTIRInsn* jPhi = nil;
    XTIRBlock* latch2 = nil;
    NSSet<XTIRBlock*>* inner = nil;
    for (XTIRBlock* cb in g.blocks)
        {
        if (cb == H || cb.phiNodes.count != 1 || ![outer containsObject:cb])
            continue;
        XTIRInsn* cp = cb.phiNodes[0];
        if (cp.operands.count != 4 || !cp.result)
            continue;
        XTIRBlock* cl2 = nil;
        BOOL zero = NO;
        for (NSUInteger e = 0; e < 2; e++)
            {
            XTIROperand* bo = cp.operands[e * 2];
            XTIROperand* vo = cp.operands[e * 2 + 1];
            int64_t cv = -1;
            if (gridConst(vo, def, &cv) && cv == 0)
                zero = YES;
            else
                {
                XTIRInsn* d = vo.kind == XTIROperandKindUse ? def[@(vo.valueId)] : nil;
                if (d && gridStep(d, cp.result.valueId, def))
                    cl2 = bo.blockRef;
                }
            }
        if (!zero || !cl2)
            continue;
        NSSet<XTIRBlock*>* lp = gridLoop(g, cb, cl2);
        BOOL holds = YES;
        for (XTIRBlock* ob in g.blocks)
            if (ob != H && ob != cb && ob.phiNodes.count && [outer containsObject:ob] && ![lp containsObject:ob])
                {
                holds = NO;
                break;
                }
        if (!holds)
            continue;
        if (H2)
            return NO;
        H2 = cb;
        jPhi = cp;
        latch2 = cl2;
        inner = lp;
        }
    XTIRInsn* t2 = H2.terminator;
    if (!H2 || !t2 || t2.opcode != XTIROpCondBranch || t2.operands.count != 3)
        return NO;
    XTIRValueId jv = jPhi.result.valueId;
    XTIRType* jT = jPhi.result.type;
    XTIRBlock* body2 = t2.operands[1].blockRef;
    XTIRBlock* exit2 = t2.operands[2].blockRef;
    if (!body2 || !exit2 || ![inner containsObject:body2] || [inner containsObject:exit2] || exit2.phiNodes.count)
        return NO;
    XTIROperand* c2 = t2.operands[0];
    XTIRInsn* cmp2 = c2.kind == XTIROperandKindUse ? def[@(c2.valueId)] : nil;
    if (!cmp2 || cmp2.opcode != XTIROpICmp || cmp2.operands.count != 2
        || (cmp2.predicate != XTIRICmpULT && cmp2.predicate != XTIRICmpSLT))
        return NO;
    XTIROperand* cl = cmp2.operands[0];
    // The counter walks [lo * K, hi * K): it must hold that (the port explains).
    XTIROperand* cb2 = cmp2.operands[1];
    BOOL tri = cb2.kind == XTIROperandKindUse && cb2.valueId == iv;
    BOOL wide = ivT.kind == XTIRTypeKindI64 || ivT.kind == XTIRTypeKindU64;
    BOOL signedCtr = ivT.kind == XTIRTypeKindI32;
    if (!wide && !(tri && (K + 1) * K < (signedCtr ? (int64_t)2147483647 : (int64_t)4294967295)))
        return NO;
    if (cl.kind != XTIROperandKindUse || cl.valueId != jv)
        return NO;
    for (XTIRBlock* bb in g.blocks)
        {
        if (![outer containsObject:bb] || [inner containsObject:bb])
            continue;
        for (XTIRInsn* ip in bb.instructions)
            if (XTIROpcodeMayWriteMemory(ip.opcode))
                return NO;
        }
    // The rewrite: i and j at the outer body's top.
    XTIRValue* (^fresh)(XTIRType*, NSUInteger) = ^XTIRValue*(XTIRType* ty, NSUInteger at) {
        XTIRValue* v = [[XTIRValue alloc] initWithValueId:[g allocateValueId]
                                                     type:ty
                                                  defSite:[[XTIRDefSite alloc] initWithBlock:T insnIndex:at]];
        [g registerValue:v];
        return v;
    };
    XTIRValue* kv = fresh(ivT, 0);
    XTIRInsn* kc = [[XTIRInsn alloc] initWithOpcode:XTIROpConst result:kv
                                           operands:@[ [XTIROperand immIWithType:ivT value:K] ] dbgLoc:nil];
    XTIRValue* iV = fresh(ivT, 1);
    XTIRInsn* di = [[XTIRInsn alloc] initWithOpcode:XTIROpUDiv result:iV
                                           operands:@[ [XTIROperand useWithValueId:iv], [XTIROperand useWithValueId:kv.valueId] ]
                                             dbgLoc:nil];
    XTIRValue* rV = fresh(ivT, 2);
    XTIRInsn* rj = [[XTIRInsn alloc] initWithOpcode:XTIROpURem result:rV
                                           operands:@[ [XTIROperand useWithValueId:iv], [XTIROperand useWithValueId:kv.valueId] ]
                                             dbgLoc:nil];
    [T.instructions insertObject:rj atIndex:0];
    [T.instructions insertObject:di atIndex:0];
    [T.instructions insertObject:kc atIndex:0];
    XTIRValueId jNew = rV.valueId;
    if (jT.kind != ivT.kind)
        {
        XTIRValue* cvV = fresh(jT, 3);
        XTIRInsn* cv = [[XTIRInsn alloc] initWithOpcode:(jT.byteWidth < ivT.byteWidth ? XTIROpTrunc : XTIROpZExt)
                                                 result:cvV
                                               operands:@[ [XTIROperand useWithValueId:rV.valueId] ]
                                                 dbgLoc:nil];
        [T.instructions insertObject:cv atIndex:3];
        jNew = cvV.valueId;
        }
    for (XTIRBlock* bb in g.blocks)
        {
        BOOL inLoop = [outer containsObject:bb] && bb != H;
        for (XTIRInsn* ip in bb.instructions)
            {
            if (ip == di || ip == rj || ip == ivInc || ip == hCmp)
                continue;
            if (inLoop)
                gridSubst(ip, iv, iV.valueId);
            gridSubst(ip, jv, jNew);
            }
        if (bb.terminator)
            {
            if (inLoop)
                gridSubst(bb.terminator, iv, iV.valueId);
            gridSubst(bb.terminator, jv, jNew);
            }
        }
    // One trip of the inner loop: its latch goes to its exit, and j's phi goes.
    XTIRInsn* lt = latch2.terminator;
    if (lt)
        {
        NSMutableArray<XTIROperand*>* ops = [NSMutableArray array];
        for (XTIROperand* o in lt.operands)
            [ops addObject:(o.kind == XTIROperandKindBlock && o.blockRef == H2) ? [XTIROperand blockWithRef:exit2] : o];
        [lt replaceOperands:ops];
        }
    [H2.phiNodes removeObjectAtIndex:0];
    return YES;
    }

/****************************************************************************\
|* #143 3f: an array reduction over 8- or 16-bit elements on a GPU. In g, the
|* kernel copy of block cls, each such array works on a 32-bit copy (the runtime
|* widens it on the way in and narrows it on the way out, told by arrw=): the
|* layout's field, the array's pointer and its element addresses become 32-bit
|* (I32 for signed elements); an update h[k] = h[k] op x has its load and op made
|* 32-bit and x widened; any other read of an element is narrowed back; any
|* other store widens its value. The port's parNarrowArrays, step for step.
\****************************************************************************/
// Each use of `from` among ip's operands becomes `to`.
static void narrowSubst(XTIRInsn* ip, XTIRValueId from, XTIRValueId to)
    {
    BOOL any = NO;
    NSMutableArray<XTIROperand*>* ops = [NSMutableArray arrayWithCapacity:ip.operands.count];
    for (XTIROperand* o in ip.operands)
        {
        if (o.kind == XTIROperandKindUse && o.valueId == from)
            {
            [ops addObject:[XTIROperand useWithValueId:to]];
            any = YES;
            }
        else
            [ops addObject:o];
        }
    if (any)
        [ip replaceOperands:ops];
    }

static XTIRValue* narrowValue(XTIRFunction* g, XTIRType* ty, XTIRBlock* bb)
    {
    XTIRValue* v = [[XTIRValue alloc] initWithValueId:[g allocateValueId]
                                                 type:ty
                                              defSite:[[XTIRDefSite alloc] initWithBlock:bb insnIndex:0]];
    [g registerValue:v];
    return v;
    }

// ip with result r instead (an instruction's result is fixed when it is made).
static XTIRInsn* narrowWithResult(XTIRInsn* ip, XTIRValue* r)
    {
    XTIRInsn* n = [[XTIRInsn alloc] initWithOpcode:ip.opcode result:r operands:ip.operands callConv:ip.callConv dbgLoc:ip.dbgLoc];
    n.predicate = ip.predicate;
    n.memoryResult = ip.memoryResult;
    return n;
    }

static void narrowSubstAll(XTIRFunction* g, XTIRValueId from, XTIRValueId to)
    {
    for (XTIRBlock* bb in g.blocks)
        {
        for (XTIRInsn* ip in bb.phiNodes)
            narrowSubst(ip, from, to);
        for (XTIRInsn* ip in bb.instructions)
            narrowSubst(ip, from, to);
        if (bb.terminator)
            narrowSubst(bb.terminator, from, to);
        }
    }

+ (void)narrowArrays:(XTIRFunction*)g module:(XTIRModule*)module cls:(NSString*)cls
    {
    [self readGridWords:module number:[cls substringFromIndex:8]];
    if (!gParArrFields.count || !g.paramTypes.count)
        return;
    XTIRType* st = g.paramTypes[0];
    if (st.kind != XTIRTypeKindPtr || st.pointeeType.kind != XTIRTypeKindAgg || !st.pointeeType.layout)
        return;
    XTIRLayout* lay = st.pointeeType.layout;
    NSMutableString* words = [NSMutableString string];
    for (NSUInteger k = 0; k < lay.fieldCount; k++)
        {
        if (![gParArrFields containsIndex:k])
            continue;
        XTIRType* ft = [lay fieldTypeAt:k];
        if (ft.kind != XTIRTypeKindPtr || !ft.pointeeType)
            continue;
        XTIRType* T = ft.pointeeType;
        BOOL sgn = T.kind == XTIRTypeKindI8 || T.kind == XTIRTypeKindI16;
        if (!(sgn || T.kind == XTIRTypeKindU8 || T.kind == XTIRTypeKindU16))
            continue;
        XTIRType* W = sgn ? [XTIRType i32Type] : [XTIRType u32Type];
        XTIRType* ptrW = [XTIRType ptrToType:W window:ft.windowId];
        NSMutableArray<XTIRLayoutField*>* fs = [lay.fields mutableCopy];
        fs[k] = [[XTIRLayoutField alloc] initWithOffset:fs[k].byteOffset type:ptrW];
        [lay fillWithSize:lay.size fields:fs];
        [self narrowField:g field:k ptrW:ptrW elem:T wide:W signed:sgn];
        [words appendFormat:@"%@%lu:%u:%@", words.length ? @"," : @"", (unsigned long)k, T.byteWidth, sgn ? @"s" : @"u"];
        }
    if (words.length)
        gParArrW[cls] = words;
    }

+ (void)narrowField:(XTIRFunction*)g field:(NSUInteger)k ptrW:(XTIRType*)ptrW elem:(XTIRType*)T wide:(XTIRType*)W
             signed:(BOOL)sgn
    {
    XTIRValueId selfId = 0;   // the block's own object, parameter 0
    NSMutableDictionary<NSNumber*, NSNumber*>* uses = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber*, XTIRInsn*>* userOf = [NSMutableDictionary dictionary];
    for (XTIRBlock* bb in g.blocks)
        {
        NSMutableArray<XTIRInsn*>* all = [NSMutableArray arrayWithArray:bb.phiNodes];
        [all addObjectsFromArray:bb.instructions];
        if (bb.terminator)
            [all addObject:bb.terminator];
        for (XTIRInsn* ip in all)
            for (XTIROperand* o in ip.operands)
                {
                if (o.kind != XTIROperandKindUse)
                    continue;
                uses[@(o.valueId)] = @(uses[@(o.valueId)].unsignedIntegerValue + 1);
                userOf[@(o.valueId)] = ip;
                }
        }
    // The pointer: FieldAddr(self, #k), its Load, every ElementAddr off it.
    NSMutableSet<NSNumber*>* fas = [NSMutableSet set];
    NSMutableSet<NSNumber*>* bps = [NSMutableSet set];
    for (XTIRBlock* bb in g.blocks)
        for (NSUInteger i = 0; i < bb.instructions.count; i++)
            {
            XTIRInsn* ip = bb.instructions[i];
            if (!ip.result || !ip.operands.count)
                continue;
            XTIROperand* o0 = ip.operands[0];
            XTIRType* nt = nil;
            NSMutableSet<NSNumber*>* into = nil;
            if (ip.opcode == XTIROpFieldAddr && o0.kind == XTIROperandKindUse && o0.valueId == selfId && ip.operands.count > 1
                && ip.operands[1].kind == XTIROperandKindImmI && ip.operands[1].intValue == (int64_t)k)
                {
                nt = [XTIRType ptrToType:ptrW window:ip.result.type.windowId];
                into = fas;
                }
            else if (ip.opcode == XTIROpLoad && o0.kind == XTIROperandKindUse && [fas containsObject:@(o0.valueId)])
                {
                nt = ptrW;
                into = bps;
                }
            else if (ip.opcode == XTIROpElementAddr && o0.kind == XTIROperandKindUse && [bps containsObject:@(o0.valueId)])
                {
                nt = ptrW;
                into = bps;
                }
            if (!nt)
                continue;
            XTIRValue* nv = narrowValue(g, nt, bb);
            XTIRValueId old = ip.result.valueId;
            bb.instructions[i] = narrowWithResult(ip, nv);
            narrowSubstAll(g, old, nv.valueId);
            [into addObject:@(nv.valueId)];
            uses[@(nv.valueId)] = uses[@(old)];
            userOf[@(nv.valueId)] = userOf[@(old)];
            }
    // The update ops: a load of an element whose one use is an op whose one use
    // is a store to an element.
    BOOL (^onArr)(XTIRInsn*) = ^BOOL(XTIRInsn* ip) {
        return ip.operands.count && ip.operands[0].kind == XTIROperandKindUse && [bps containsObject:@(ip.operands[0].valueId)];
    };
    NSMutableSet<NSNumber*>* upd = [NSMutableSet set];
    for (XTIRBlock* bb in g.blocks)
        for (XTIRInsn* ld in bb.instructions)
            {
            if (ld.opcode != XTIROpLoad || !ld.result || !onArr(ld))
                continue;
            NSNumber* lk = @(ld.result.valueId);
            XTIRInsn* op = userOf[lk];
            if (uses[lk].unsignedIntegerValue != 1 || !op || !op.result
                || !(op.opcode == XTIROpAdd || op.opcode == XTIROpOr || op.opcode == XTIROpAnd || op.opcode == XTIROpXor)
                || op.result.type.kind != T.kind)
                continue;
            NSNumber* ok = @(op.result.valueId);
            XTIRInsn* stv = userOf[ok];
            if (uses[ok].unsignedIntegerValue != 1 || !stv || stv.opcode != XTIROpStore || !onArr(stv))
                continue;
            [upd addObject:lk];
            [upd addObject:ok];
            }
    // The rewrite, block by block.
    for (XTIRBlock* bb in g.blocks)
        {
        NSMutableArray<XTIRInsn*>* out = [NSMutableArray array];
        XTIROperand* (^widen)(XTIROperand*, XTIRInsn*) = ^XTIROperand*(XTIROperand* o, XTIRInsn* at) {
            if (o.kind == XTIROperandKindImmI)
                return [XTIROperand immIWithType:W value:o.intValue];
            if (o.kind != XTIROperandKindUse)
                return o;
            XTIRValue* ov = [g valueForId:o.valueId];
            if (!ov || ov.type.kind == W.kind)
                return o;
            XTIRValue* xv = narrowValue(g, W, bb);
            [out addObject:[[XTIRInsn alloc] initWithOpcode:sgn ? XTIROpSExt : XTIROpZExt result:xv operands:@[ o ] dbgLoc:at.dbgLoc]];
            return [XTIROperand useWithValueId:xv.valueId];
        };
        for (XTIRInsn* ip in [bb.instructions copy])
            {
            if (ip.opcode == XTIROpLoad && ip.result && onArr(ip))
                {
                XTIRValue* old = ip.result;
                XTIRValue* wide = narrowValue(g, W, bb);
                [out addObject:narrowWithResult(ip, wide)];
                if ([upd containsObject:@(old.valueId)])
                    {
                    narrowSubstAll(g, old.valueId, wide.valueId);
                    for (XTIRInsn* q in out)
                        narrowSubst(q, old.valueId, wide.valueId);
                    [upd addObject:@(wide.valueId)];
                    continue;
                    }
                // Read back narrowed: the load is 32-bit, a Trunc gives its
                // users the element.
                [out addObject:[[XTIRInsn alloc] initWithOpcode:XTIROpTrunc result:old
                                                       operands:@[ [XTIROperand useWithValueId:wide.valueId] ] dbgLoc:ip.dbgLoc]];
                continue;
                }
            if (ip.result && [upd containsObject:@(ip.result.valueId)])
                {
                // The update's op: 32-bit, its other operand widened.
                NSMutableArray<XTIROperand*>* ops = [NSMutableArray array];
                for (XTIROperand* o in ip.operands)
                    {
                    if (o.kind == XTIROperandKindUse && [upd containsObject:@(o.valueId)])
                        [ops addObject:o];
                    else
                        [ops addObject:widen(o, ip)];
                    }
                XTIRValue* wv = narrowValue(g, W, bb);
                XTIRInsn* nop = narrowWithResult(ip, wv);
                [nop replaceOperands:ops];
                XTIRValueId old = ip.result.valueId;
                [out addObject:nop];
                narrowSubstAll(g, old, wv.valueId);
                [upd addObject:@(wv.valueId)];
                continue;
                }
            if (ip.opcode == XTIROpStore && onArr(ip) && ip.operands.count > 1)
                {
                XTIROperand* v = ip.operands[1];
                BOOL already = v.kind == XTIROperandKindUse && [upd containsObject:@(v.valueId)];
                if (!already)
                    {
                    NSMutableArray<XTIROperand*>* ops = [ip.operands mutableCopy];
                    ops[1] = widen(v, ip);
                    [ip replaceOperands:ops];
                    }
                }
            [out addObject:ip];
            }
        [bb.instructions setArray:out];
        }
    }

// The arrw= words for f's narrow array reductions ("<field>:<bytes>:<s|u>" each
// in words): the field's offset in the block, as arr= gives it. As the port.
+ (NSString*)arrWWordsIn:(XTIRFunction*)f words:(nullable NSString*)words
    {
    if (!words.length || !f.paramTypes.count)
        return @"";
    XTIRLayout* lay = f.paramTypes[0].pointeeType.layout;
    if (!lay)
        return @"";
    NSMutableString* out = [NSMutableString string];
    for (NSString* part in [words componentsSeparatedByString:@","])
        {
        NSArray<NSString*>* p = [part componentsSeparatedByString:@":"];
        if (p.count != 3)
            continue;
        NSUInteger k = (NSUInteger)p[0].integerValue;
        if (k >= lay.fieldCount)
            continue;
        [out appendFormat:@" arrw=%u:%@%@", [lay fieldOffsetAt:k], p[1], p[2]];
        }
    return out;
    }

/****************************************************************************\
|* The kernels as the optimiser leaves them (bug 645). A kernel is printed in
|* the front end, before the code generator's optimiser runs, so it got none
|* of it: mandelbrot's escape test computed x*x and y*y twice an iteration.
|* This is a copy of the module, by the IR's own print-and-parse round trip
|* (as XTIROptSimdClone takes its clones), cut down to the run functions and
|* what they call, with the passes that suit a kernel run over it: inlining,
|* CSE, if-conversion, jump threading, strength reduction, constant folding,
|* LICM, block merging, rotation and dead code. No vectorising, cloning or
|* unrolling. The module itself, and so the CPU path, is not touched. nil when
|* the round trip is not exact or a pass fails: the kernels print as before.
\****************************************************************************/
+ (nullable XTIRModule*)kernelModuleFrom:(XTIRModule*)module
                                  printed:(NSString* _Nullable* _Nullable)printedIO
                                    trips:(NSInteger)trips
                                  changed:(NSSet<NSString*>* _Nullable* _Nullable)changed
                                   tensor:(BOOL)tensor
    {
    // Nothing to render without a block: the round trip prints and reparses
    // the whole module, and a program with a 64M-element global took two
    // minutes and 23 GB in it for no kernel at all.
    BOOL any = NO;
    for (XTIRFunction* f in module.functions)
        if (f.parKernel != XTIRParKernelNone)
            {
            any = YES;
            break;
            }
    if (!any)
        return nil;
    // The module printed once: a second copy (the variant's) is a parse only.
    BOOL again = printedIO && *printedIO;
    NSString* printed = again ? *printedIO : [XTIRPrinter stringFromModule:module];
    XTIRModule* copy = [XTIRParser moduleFromString:printed sharingLayoutsOf:module error:NULL];
    if (!copy || (!again && ![[XTIRPrinter stringFromModule:copy] isEqualToString:printed]))
        return nil;
    if (printedIO)
        *printedIO = printed;
    NSMutableDictionary<NSString*, XTIRFunction*>* byName = [NSMutableDictionary dictionary];
    for (XTIRFunction* f in copy.functions)
        byName[f.name] = f;
    NSMutableArray<XTIRFunction*>* keep = [NSMutableArray array];
    NSMutableSet<NSString*>* seen = [NSMutableSet set];
    NSMutableArray<XTIRFunction*>* work = [NSMutableArray array];
    for (XTIRFunction* f in copy.functions)
        if (f.parKernel != XTIRParKernelNone)
            {
            [work addObject:f];
            [seen addObject:f.name];
            }
    if (!work.count)
        return nil;
    // The tensor copy keeps ParSoftFloat's routines, which the printers put
    // in place of a float operation (an accuracy block's division and square
    // root on Vulkan and WebGPU, every operation of a block keeping
    // subnormals): the plain kernel finds them in the module, and a block
    // with tensors has only this copy.
    if (tensor)
        for (XTIRFunction* f in copy.functions)
            if (([f.name hasPrefix:@"xcF"] || [f.name hasPrefix:@"xcSf"]) && ![seen containsObject:f.name])
                {
                [work addObject:f];
                [seen addObject:f.name];
                }
    while (work.count)
        {
        XTIRFunction* f = work.lastObject;
        [work removeLastObject];
        [keep addObject:f];
        for (XTIRBlock* b in f.blocks)
            for (XTIRInsn* i in b.instructions)
                {
                if (i.opcode != XTIROpCall || !i.operands.count || i.operands[0].kind != XTIROperandKindSym)
                    continue;
                NSString* nm = [copy symbolForId:i.operands[0].symbolId].name;
                // Not the standard output library: no kernel calls it, and
                // its functions do not pass the verifier when run alone.
                if (nm && byName[nm] && ![seen containsObject:nm] && ![nm hasPrefix:@"Stdio$"])
                    {
                    [seen addObject:nm];
                    [work addObject:byName[nm]];
                    }
                }
        }
    [copy.functions setArray:keep];
    // A row block whose item is one inner loop of independent elements: its
    // kernel walks the elements, one a thread (#16). The CPU keeps the row
    // form. As the port.
    for (XTIRFunction* kfn in keep)
        {
        if (kfn.parKernel == XTIRParKernelNone || kfn.name.length <= 4)
            continue;
        NSString* cls = [kfn.name substringToIndex:kfn.name.length - 4];
        NSNumber* kk = gParRowsK[cls];
        if (kk && [self gridRewrite:kfn K:kk.longLongValue])
            gParXGrid[cls] = kk;
        }
    // An array reduction over 8- or 16-bit elements: the kernel works on a
    // 32-bit copy of the array, which the runtime widens and narrows (#143 3f).
    // As the port.
    for (XTIRFunction* kfn in keep)
        {
        if (kfn.parKernel == XTIRParKernelNone || ![kfn.name hasPrefix:@"ParImpl$"] || ![kfn.name hasSuffix:@"$run"])
            continue;
        NSString* cls = [kfn.name substringToIndex:kfn.name.length - 4];
        [self narrowArrays:kfn module:module cls:cls];
        }
    XTIROptTargetProfile* prof = [XTIRArm64TargetProfile new];
    XTIROptPipeline* p = [[XTIROptPipeline alloc] initAtLevel:3];
    // A sqrt call becomes the pure FSqrt first, as the main pipeline does
    // before it inlines: a call writes memory as far as LICM knows, so a
    // kernel calling Math.sqrt kept every load in its loops (nbody's px[i]
    // reloaded per inner iteration on the GPU, issue #7).
    XTIROptSqrtIntrinsic* sqrtIn = [XTIROptSqrtIntrinsic new];
    sqrtIn.profile = prof;
    [p addPass:sqrtIn];
    XTIROptInline* inl = [XTIROptInline new];
    inl.profile = prof;
    // The copy the blocks with tensors are printed from: the float bit casts
    // stay calls (a kernel module inlines them into FloatPack's routines,
    // where the GPU printers no longer see them, and a block with tensors has
    // no plain kernel to fall back on), and the tensors' accessors, inlined,
    // read hidden fields in place of the header (XTIROptParTensorFields).
    inl.keepBitCasts = tensor;
    [p addPass:inl];
    if (tensor)
        [p addPass:[XTIROptParTensorFields new]];
    // An inlined Math.sqrt brings its class's init guard into the loop, a call
    // that kept every load there and the body two blocks. A kernel never runs
    // an initialiser (the printers skip those calls), so every guard folds.
    XTIROptStaticInitGuard* sig = [XTIROptStaticInitGuard new];
    sig.profile = prof;
    sig.foldAll = YES;
    [p addPass:sig];
    XTIROptRedundantLoadCSE* cse1 = [XTIROptRedundantLoadCSE new];
    cse1.crossBlock = YES;
    [p addPass:cse1];
    // Not in the tensor copy: the selects it makes of FloatPack's branches
    // (a bool select in an f8 routine) are what the PTX printer cannot
    // print, and that copy has no plain kernel to fall back on.
    XTIROptIfConvert* ifc = [XTIROptIfConvert new];
    ifc.profile = prof;
    if (!tensor)
        [p addPass:ifc];
    [p addPass:[XTIROptJumpThread new]];
    [p addPass:[XTIROptDeadCode new]];
    [p addPass:[XTIROptStrengthReduce new]];
    [p addPass:[XTIROptConstOperandFold new]];
    [p addPass:[XTIROptRedundantLoadCSE new]];
    XTIROptLICM* licm = [XTIROptLICM new];
    licm.profile = prof;
    [p addPass:licm];
    XTIROptRedundantLoadCSE* cse2 = [XTIROptRedundantLoadCSE new];
    cse2.crossBlock = YES;
    cse2.late = YES;
    [p addPass:cse2];
    [p addPass:[XTIROptBlockMerge new]];
    // The variant's copy only: several trips of an escape loop per exit test.
    XTIROptGpuEscapeTrips* esc = nil;
    if (trips >= 2)
        {
        esc = [XTIROptGpuEscapeTrips new];
        esc.trips = trips;
        [p addPass:esc];
        }
    // A counted inner loop whose constant trip is a whole number of groups of
    // four runs as four copies per back edge (issue #7): no copy needs a
    // guard, and a GPU pays for guards more than for the back edge they save.
    // Before the rotate, whose shape it does not take.
    XTIROptLoopUnrollVarTrip* unr = [XTIROptLoopUnrollVarTrip new];
    unr.profile = prof;
    unr.exactOnly = YES;
    [p addPass:unr];
    // The copies are a chain of blocks; one block again, so the rotate below
    // takes the loop.
    [p addPass:[XTIROptBlockMerge new]];
    XTIROptLoopRotate* rot = [XTIROptLoopRotate new];
    rot.profile = prof;
    [p addPass:rot];
    [p addPass:[XTIROptDeadCode new]];
    // A conversion whose operand is known finite and in range drops its
    // range check, as in the main pipeline: on a GPU the check is a NaN test
    // and clamps per conversion (perlin's octave coordinates, 9% on RADV). On
    // the final loop shapes. As the port.
    [p addPass:[[XTIROptFloatRange alloc] init]];
    if (![p runOnModule:copy errors:NULL])
        return nil;
    if (changed)
        *changed = esc ? [esc.changed copy] : [NSSet set];
    return copy;
    }

+ (void)fillSourcesIn:(XTIRModule*)module
              classDecls:(NSDictionary<NSString*, XTClassDeclNode*>*)classDecls
             diagnostics:(XTDiagnosticEngine*)diag
                  serial:(NSSet<NSString*>*)serial
    {
    NSString* printedModule = nil;
    // Each block's tensor fields, by their hidden fields' names (the parser's
    // `__par_<t>_d` and the rest follow it): field i + 1 is ivar i, field 0
    // the object header.
    NSMutableDictionary<NSString*, NSDictionary<NSNumber*, NSNumber*>*>* tensorFields = [NSMutableDictionary dictionary];
    for (XTIRFunction* f in module.functions)
        {
        if (f.parKernel != XTIRParKernelBlock || ![f.name hasSuffix:@"$run"])
            continue;
        XTClassDeclNode* decl = classDecls[[f.name substringToIndex:f.name.length - 4]];
        NSMutableArray<XTClassDeclNode*>* chain = [NSMutableArray array];
        for (XTClassDeclNode* d = decl; d; d = d.parentName ? classDecls[d.parentName] : nil)
            [chain insertObject:d atIndex:0];
        NSMutableArray<NSString*>* names = [NSMutableArray array];
        for (XTClassDeclNode* d in chain)
            for (XTVariableDeclNode* v in d.ivars)
                [names addObject:v.varName];
        NSMutableDictionary<NSNumber*, NSNumber*>* m = [NSMutableDictionary dictionary];
        for (NSUInteger i = 0; i < names.count; i++)
            {
            NSUInteger d = [names indexOfObject:[NSString stringWithFormat:@"__par_%@_d", names[i]]];
            if (d != NSNotFound)
                m[@(i + 1)] = @(d + 1);
            }
        if (m.count)
            tensorFields[f.name] = m;
        }
    gParTensorFieldMap = tensorFields;
    gParTensorFieldOK = [NSMutableDictionary dictionary];
    XTIRModule* kmod = [self kernelModuleFrom:module printed:&printedModule trips:0 changed:NULL tensor:NO];
    NSMutableDictionary<NSString*, XTIRFunction*>* kfns = [NSMutableDictionary dictionary];
    for (XTIRFunction* g in kmod.functions)
        kfns[g.name] = g;
    // A second kernel per form, carried beside the plain one, for a block whose
    // escape loop runs several trips per exit test (XTIROptGpuEscapeTrips):
    // the runtime picks one per device (ParDevice.variantFor), since it helps
    // one GPU and hurts another (gpu-kernel-variants.md). XTGPU_ESC_TRIPS=<n>
    // sets the trips, 0 or 1 for none. Not for a module whose printed text is
    // past 64 MB: the copy is a parse of it.
    NSInteger vtrips = 8;
    const char* et = getenv("XTGPU_ESC_TRIPS");
    if (et && *et)
        vtrips = atoi(et);
    NSSet<NSString*>* vchanged = nil;
    XTIRModule* kvmod = nil;
    if (kmod && vtrips >= 2 && printedModule.length <= (NSUInteger)64 << 20)
        kvmod = [self kernelModuleFrom:module printed:&printedModule trips:vtrips changed:&vchanged tensor:NO];
    else if (kmod && vtrips >= 2)
        {
        // Skipping it looks the same from outside as a module with no escape
        // loop; XC_OPT_CAPS says so (#334), as the optimiser's caps do.
        const char* caps = getenv("XC_OPT_CAPS");
        if (caps && *caps)
            fprintf(stderr, "xcc: note: the GPU escape-trip kernel variants were skipped: the kernel module's text is %lu MB, past 64 MB\n",
                    (unsigned long)(printedModule.length >> 20));
        }
    NSMutableDictionary<NSString*, XTIRFunction*>* kvfns = [NSMutableDictionary dictionary];
    for (XTIRFunction* g in kvmod.functions)
        if ([vchanged containsObject:g.name])
            kvfns[g.name] = g;
    // The sliced copy (#146): made when a block first uses an array of
    // structs, its kernels each a third form (par-fields.md). As the port.
    __block XTIRModule* kslmod = nil;
    NSMutableDictionary<NSString*, XTIRFunction*>* kslfns = [NSMutableDictionary dictionary];
    // The blocks with tensors, from a copy of their own.
    XTIRModule* ktmod = kmod && tensorFields.count
                            ? [self kernelModuleFrom:module printed:&printedModule trips:0 changed:NULL tensor:YES] : nil;
    NSMutableDictionary<NSString*, XTIRFunction*>* ktfns = [NSMutableDictionary dictionary];
    for (XTIRFunction* g in ktmod.functions)
        ktfns[g.name] = g;
    for (XTIRFunction* f in module.functions)
        {
        if (f.parKernel != XTIRParKernelBlock)
            continue;
        // Each printer tries the optimised kernel first and the plain one if
        // that declines, so the optimiser never costs a block its GPU path. A
        // block with tensors is printed from the tensor copy.
        BOOL tblock = ktmod && tensorFields[f.name];
        XTIRModule* km = tblock ? ktmod : kmod;
        XTIRFunction* kf = tblock ? ktfns[f.name] : kfns[f.name];
        // Its arrays of structs as arrays of words, in the copies the kernels
        // are printed from (XTParWordStructs).
        gParFieldReport = nil;
        gParWordModule = km;
        NSString* wordWhy = kf ? XTParWordStructs(kf) : nil;
        // Whether the block uses an array of structs at all (the report has
        // a line for each): only then is a sliced form worth trying.
        BOOL fieldReportBefore = gParFieldReport != nil;
        gParWordModule = kvmod;
        if (kvfns[f.name])
            XTParWordStructs(kvfns[f.name]);
        gParWordModule = nil;
        NSString* n = [f.name substringWithRange:NSMakeRange(8, f.name.length - 12)];
        NSData* plain = [[NSString stringWithFormat:@"__XC_PAR_MSL_%@__", n] dataUsingEncoding:NSUTF8StringEncoding];
        NSData* fastTag = [[NSString stringWithFormat:@"__XC_PAR_FAST_%@__", n] dataUsingEncoding:NSUTF8StringEncoding];
        // Which placeholder the block has says whether its goal is speed.
        NSData* tag = plain;
        NSData* lit = nil;
        for (XTIRSymbol* sym in module.symbols)
            {
            NSData* b = sym.stringBytes;
            if (sym.kind != XTIRSymbolKindStringLit)
                continue;
            if (b.length >= fastTag.length && memcmp(b.bytes, fastTag.bytes, fastTag.length) == 0)
                {
                tag = fastTag;
                lit = b;
                }
            else if (b.length >= plain.length && memcmp(b.bytes, plain.bytes, plain.length) == 0)
                lit = b;
            }
        BOOL fast = tag == fastTag;
        BOOL speedGoal = fast;
        // A block that computes in a pack rounds each operation to it, its
        // goal speed or not (as on the CPU): its kernels take the precise
        // forms of the float operations (correctly rounded division, no
        // flushing), which that one rounding relies on.
        if (fast && XTParUsesFloatPack(module, f, [NSMutableSet set]))
            fast = NO;
        [XTIRParMSL setKeepSubnormals:XTParPackKeepsSubnormals(module, f, [NSMutableSet set])];
        // The block's reductions, after the tag: `<field>=<op>;` each (bug 645).
        NSMutableDictionary<NSNumber*, NSString*>* redOps = nil;
        NSMutableIndexSet* constFields = [NSMutableIndexSet indexSet];
        NSMutableIndexSet* arrFields = [NSMutableIndexSet indexSet];
        NSMutableDictionary<NSNumber*, NSString*>* arrWords = [NSMutableDictionary dictionary];
        gParGridW = 0;
        gParGridH = 0;
        NSUInteger litEnd = lit.length;
        while (litEnd > tag.length && ((const uint8_t*)lit.bytes)[litEnd - 1] == 0)
            litEnd--;
        if (litEnd > tag.length)
            {
            NSString* rest = [[NSString alloc] initWithBytes:(const char*)lit.bytes + tag.length
                                                      length:litEnd - tag.length
                                                    encoding:NSUTF8StringEncoding];
            redOps = [NSMutableDictionary dictionary];
            for (NSString* pair in [rest componentsSeparatedByString:@";"])
                {
                // `c<field>`: a :constant capture (par-blocks.md §3, storage hints).
                if (pair.length > 1 && [pair hasPrefix:@"c"] && [pair rangeOfString:@"="].location == NSNotFound)
                    {
                    [constFields addIndex:(NSUInteger)[pair substringFromIndex:1].integerValue];
                    continue;
                    }
                // `gw=<n>` / `gh=<n>`: a grid's constant width and height.
                if ([pair hasPrefix:@"gw="]) { gParGridW = [pair substringFromIndex:3].longLongValue; continue; }
                if ([pair hasPrefix:@"gh="]) { gParGridH = [pair substringFromIndex:3].longLongValue; continue; }
                // `a<field>=<op>:<elements>`: an array reduction, not a scalar one.
                if (pair.length > 1 && [pair hasPrefix:@"a"] && [pair rangeOfString:@"="].location != NSNotFound)
                    {
                    NSUInteger fk = (NSUInteger)[pair substringFromIndex:1].integerValue;
                    [arrFields addIndex:fk];
                    arrWords[@(fk)] = [pair substringFromIndex:[pair rangeOfString:@"="].location + 1];
                    continue;
                    }
                NSRange eq = [pair rangeOfString:@"="];
                if (eq.location == NSNotFound || eq.location == 0)
                    continue;
                redOps[@([pair substringToIndex:eq.location].integerValue)] = [pair substringFromIndex:eq.location + 1];
                }
            }
        [XTIRParMSL setConstantFields:constFields];
        [XTIRParMSL setArrayReductions:arrWords];
        // The buffers' footprints, as words on the header line every printer
        // writes (step 1 of par-tiles-and-devices.md).
        XTIRParCheck* fc = [XTIRParCheck new];
        fc.module = module;
        // The helpers by name, so the cost words count a called helper's
        // work as the port's do (without them a `mix` with a loop read as 3
        // ops and no loop).
        fc.fnByName = [NSMutableDictionary dictionary];
        for (XTIRFunction* hf in module.functions)
            fc.fnByName[hf.name] = hf;
        NSString* fcls = [f.name substringToIndex:f.name.length - 4];
        // The optimised kernel can name a global the block cannot locate (a
        // helper's, inlined): the plain one then speaks for the block, and
        // its helper says why it stays on the CPU.
        if (kf && unlocatedGlobal(kf, km, module, fcls))
            kf = nil;
        NSString* meta = [[[fc footprintWordsIn:f ivarNames:[fc ivarNamesOf:classDecls[fcls] in:classDecls]]
                            stringByAppendingString:[fc costWordsIn:f]]
                            stringByAppendingString:[[[[fc guardWordsIn:f guards:gParGuards[fcls]]
                                                        stringByAppendingString:gParXGrid[fcls]
                                                            ? [NSString stringWithFormat:@" xgrid=%lld", gParXGrid[fcls].longLongValue] : @""]
                                                        stringByAppendingString:[self arrWWordsIn:f words:gParArrW[fcls]]]
                                                        stringByAppendingString:[fc mergeWordsIn:f redOps:redOps fast:fast]]];
        meta = [meta stringByAppendingString:XTParPackWords(module, f)];
        meta = [meta stringByAppendingString:XTParMatMulWords(f)];
        // A block writing f4 arrays: the parity its threads' first items take.
        if (gParPairs[fcls] && gParPairs[fcls].integerValue < 2)
            meta = [meta stringByAppendingFormat:@" pairs=%ld", (long)gParPairs[fcls].integerValue];
        // A block with tensors has a form only from the kernel module, where
        // its tensors are buffers and scalars (XTIROptParTensorFields): the
        // plain kernel's accessors cannot be printed, so that copy alone
        // speaks for it. Each tensor's elements are marked `tz=<ivar>`: two
        // tensors over one storage are the run-time guard's to order
        // (parTensorGuardFor), not the overlap test's.
        BOOL touches = XTParTouchesTensor(module, f, [NSMutableSet set]);
        BOOL tensorK = touches && kf && [gParTensorFieldOK[f.name] boolValue];
        if (tensorK)
            {
            NSDictionary<NSNumber*, NSNumber*>* tm = gParTensorFieldMap[f.name];
            for (NSNumber* k in [tm.allKeys sortedArrayUsingSelector:@selector(compare:)])
                meta = [meta stringByAppendingFormat:@" tz=%ld", (long)(tm[k].integerValue - 3)];
            }
        [XTIRParMSL setExtraMeta:meta];
        NSString* (^ptxOf)(NSString* _Nullable* _Nullable) = ^NSString*(NSString* _Nullable* _Nullable w) {
            if (tensorK)
                return [XTIRParMSL ptxForKernel:kf module:km fast:fast redOps:redOps why:w];
            NSString* t = kf ? [XTIRParMSL ptxForKernel:kf module:km fast:fast redOps:redOps why:NULL] : nil;
            return t ?: [XTIRParMSL ptxForKernel:f module:module fast:fast redOps:redOps why:w];
        };
        NSData* (^spirvOf)(NSString* _Nullable* _Nullable) = ^NSData*(NSString* _Nullable* _Nullable w) {
            if (tensorK)
                return [XTIRParMSL spirvForKernel:kf module:km fast:fast redOps:redOps why:w];
            NSData* d = kf ? [XTIRParMSL spirvForKernel:kf module:km fast:fast redOps:redOps why:NULL] : nil;
            return d ?: [XTIRParMSL spirvForKernel:f module:module fast:fast redOps:redOps why:w];
        };
        NSString* (^metalOf)(NSString* _Nullable* _Nullable) = ^NSString*(NSString* _Nullable* _Nullable w) {
            if (tensorK)
                return [XTIRParMSL sourceForKernel:kf module:km fast:fast redOps:redOps why:w];
            NSString* t = kf ? [XTIRParMSL sourceForKernel:kf module:km fast:fast redOps:redOps why:NULL] : nil;
            return t ?: [XTIRParMSL sourceForKernel:f module:module fast:fast redOps:redOps why:w];
        };
        NSString* (^wgslOf)(NSString* _Nullable* _Nullable) = ^NSString*(NSString* _Nullable* _Nullable w) {
            if (tensorK)
                return [XTIRParMSL wgslForKernel:kf module:km fast:fast redOps:redOps why:w];
            NSString* t = kf ? [XTIRParMSL wgslForKernel:kf module:km fast:fast redOps:redOps why:NULL] : nil;
            return t ?: [XTIRParMSL wgslForKernel:f module:module fast:fast redOps:redOps why:w];
        };
        NSString* why = nil;
        NSData* kernel = nil;
        // The forms this target asked for (every one under -fpar-kernels=all,
        // so a worker on another machine finds its own: ParRemote.xc), in a
        // fixed order — the MSL, PTX and WGSL text sections, each ended by a
        // NUL with the next on a 4-byte boundary, and the SPIR-V module last.
        // Each header names its kind (`// xcpar ptx …`), and a runtime finds
        // its section by that (ParDevice.sectionOf). A block with no form at
        // all stays on the CPU, with the first printer's reason.
        NSString* mslWhy = nil;
        NSString* ptxWhy = nil;
        NSString* wgslWhy = nil;
        NSString* spvWhy = nil;
        // A demoted auto block gets the serial marker instead of a kernel:
        // Par.run then runs it on one thread, and no GPU sees it.
        BOOL serialBlock = [serial containsObject:fcls];
        // A global its run could not locate: no form at all, and that reason.
        NSString* lost = serialBlock ? nil : unlocatedGlobal(f, module, module, fcls);
        if (lost)
            mslWhy = ptxWhy = wgslWhy = spvWhy = [@"it uses the global " stringByAppendingString:shownName(lost)];
        // An array reduction has a form for every GPU (its atomics, in
        // arrayStore:, ptxArrayStore:, spvArrayStore: and wgArrayStore:, #143).
        // Mirrored in the port.
        BOOL arrRed = !serialBlock && !lost && arrFields.count > 0;
        // A pass of a :scan block has its kernels like any block (#273): its
        // chunks own disjoint slices or items. Mirrored in the port.
        // A block writing f4 array elements whose writes could not be placed
        // (`pairs=2`, it runs on one thread) has no form: a kernel's threads
        // would rewrite bytes they share. Any other f4 block has: its threads
        // own whole bytes (the runtime gives each an even number of items,
        // the first on the block's parity: `pairs=<p>`).
        BOOL f4Pass = !serialBlock && !lost && !arrRed && gParPairs[fcls].integerValue == 2;
        if (f4Pass)
            mslWhy = ptxWhy = wgslWhy = spvWhy = XTParSmallFloatWhy;
        // A block that uses a tensor its kernel could not take as buffers and
        // scalars (a tensor passed to a call, its shape read) has no form,
        // nor one that writes f4 tensor elements: a view's elements need not
        // pair up into the bytes one thread owns.
        BOOL tensorF4 = touches && XTParWritesF4Tensor(module, f);
        BOOL tensorPass = !serialBlock && !lost && !arrRed && !f4Pass && touches && (!tensorK || tensorF4);
        if (tensorPass)
            mslWhy = ptxWhy = wgslWhy = spvWhy = tensorF4
                ? @"it writes f4 tensor elements, two to a byte, which its GPU threads cannot keep to whole bytes"
                : @"it uses a tensor other than by its elements (passed to a call, or its shape read), which GPU kernels do not take";
        // A tensor expression's kernel that calls sin, cos, tan, atan, exp,
        // ln or pow keeps the CPU unless its goal is speed: each GPU's
        // versions of those differ from the CPU's library, and accuracy means
        // the CPU's answer, bit for bit.
        BOOL tensorKernel = [classDecls[fcls].parFreshTensors containsObject:@"*"];
        NSString* transc = tensorKernel && !speedGoal && !serialBlock && !lost && !arrRed && !f4Pass && !tensorPass
                               ? XTParTranscendentalIn(module, f) : nil;
        if (transc)
            mslWhy = ptxWhy = wgslWhy = spvWhy = [NSString stringWithFormat:@"it calls %@, whose GPU versions differ from the "
                                                                            @"CPU's, and its goal is accuracy", transc];
        // A pure library function has no GPU version: the block keeps the CPU
        // (#1589). Mirrored in the port.
        NSString* libCall = !serialBlock && !lost && !arrRed && !f4Pass && !tensorPass && !transc
                                ? parLibraryCall(module, gParFns, f, [NSMutableSet set]) : nil;
        if (libCall)
            mslWhy = ptxWhy = wgslWhy = spvWhy = [NSString stringWithFormat:@"it calls '%@' from a library, whose code has "
                                                                            @"no GPU version", shownName(libCall)];
        // A block that holds a secret (#1605) has no GPU form: a secret is
        // never copied to a device. An array reduction's forms too. Mirrored
        // in the port.
        NSString* secretWhy = !serialBlock && !lost && !f4Pass && !tensorPass && !transc && !libCall &&
                                      classDecls[fcls].parHoldsSecret
                                  ? @"it holds a secret, and a secret is never copied to a device"
                                  : nil;
        if (secretWhy)
            mslWhy = ptxWhy = wgslWhy = spvWhy = secretWhy;
        BOOL noForms = serialBlock || lost || f4Pass || tensorPass || transc || libCall || secretWhy;
        NSString* msl = gEmitsMetal && !noForms ? metalOf(&mslWhy) : nil;
        NSString* ptx = gEmitsPTX && !noForms ? ptxOf(&ptxWhy) : nil;
        NSString* wgsl = gEmitsWGSL && !noForms ? wgslOf(&wgslWhy) : nil;
        NSData* spv = gEmitsSPIRV && !noForms ? spirvOf(&spvWhy) : nil;
        // The variant of each form there is (`trips=<n>` on its header line),
        // from the copy whose escape loop runs several trips per exit test, for
        // the runtime to choose (gpu-kernel-variants.md). Only where the plain
        // form exists and the variant's printer takes the kernel too.
        XTIRFunction* kvf = noForms || tensorK ? nil : kvfns[f.name];
        NSString *vmsl = nil, *vptx = nil, *vwgsl = nil;
        NSData* vspv = nil;
        if (kvf)
            {
            [XTIRParMSL setExtraMeta:[meta stringByAppendingFormat:@" trips=%ld", (long)vtrips]];
            if (msl)
                vmsl = [XTIRParMSL sourceForKernel:kvf module:kvmod fast:fast redOps:redOps why:NULL];
            if (ptx)
                vptx = [XTIRParMSL ptxForKernel:kvf module:kvmod fast:fast redOps:redOps why:NULL];
            if (wgsl)
                vwgsl = [XTIRParMSL wgslForKernel:kvf module:kvmod fast:fast redOps:redOps why:NULL];
            if (spv)
                vspv = [XTIRParMSL spirvForKernel:kvf module:kvmod fast:fast redOps:redOps why:NULL];
            [XTIRParMSL setExtraMeta:meta];
            }
        // The sliced form (#146): from the sliced copy, where the block's
        // arrays of structs used by fields alone become one array a field.
        // Its header words say which (slice=...), and `sliced` keeps a runtime
        // that knows no slicing from taking it. Only where the plain form
        // exists and no tensor is involved.
        NSString *smsl = nil, *sptx = nil, *swgsl = nil;
        NSData* sspv = nil;
        if (!noForms && !tensorK && (msl || ptx || wgsl || spv) && fieldReportBefore && kmod)
            {
            if (!kslmod && printedModule.length <= (NSUInteger)64 << 20)
                {
                kslmod = [self kernelModuleFrom:module printed:&printedModule trips:0 changed:NULL tensor:NO];
                for (XTIRFunction* g in kslmod.functions)
                    kslfns[g.name] = g;
                }
            XTIRFunction* kslf = kslfns[f.name];
            NSMutableString* sw = [NSMutableString string];
            if (kslf)
                {
                NSArray<NSString*>* keepReport = gParFieldReport;
                gParWordModule = kslmod;
                XTParStructsRewrite(kslf, sw);
                gParWordModule = nil;
                gParFieldReport = keepReport;
                }
            if ([sw hasSuffix:@" sliced"])
                {
                NSMutableArray<NSString*>* ivs = [[fc ivarNamesOf:classDecls[fcls] in:classDecls] mutableCopy];
                XTIRType* sT = kslf.paramTypes.count ? kslf.paramTypes[0] : nil;
                NSUInteger nf = sT.kind == XTIRTypeKindPtr ? sT.pointeeType.layout.fieldCount : 0;
                while (ivs.count + 1 < nf)
                    [ivs addObject:[NSString stringWithFormat:@"$slice%lu", (unsigned long)ivs.count]];
                NSString* smeta = [[[fc footprintWordsIn:kslf ivarNames:ivs] stringByAppendingString:[fc costWordsIn:kslf]]
                                      stringByAppendingString:sw];
                [XTIRParMSL setExtraMeta:smeta];
                if (msl)
                    smsl = [XTIRParMSL sourceForKernel:kslf module:kslmod fast:fast redOps:redOps why:NULL];
                if (ptx)
                    sptx = [XTIRParMSL ptxForKernel:kslf module:kslmod fast:fast redOps:redOps why:NULL];
                if (wgsl)
                    swgsl = [XTIRParMSL wgslForKernel:kslf module:kslmod fast:fast redOps:redOps why:NULL];
                if (spv)
                    sspv = [XTIRParMSL spirvForKernel:kslf module:kslmod fast:fast redOps:redOps why:NULL];
                [XTIRParMSL setExtraMeta:meta];
                }
            }
        NSMutableData* all = [NSMutableData data];
        if (serialBlock)
            [all appendData:[@"// xcpar serial\n" dataUsingEncoding:NSUTF8StringEncoding]];
        uint8_t zero = 0;
        // The plain forms' text, then the variants', then the SPIR-V modules
        // in the same order: a runtime that knows no variant stops at the first
        // module it finds, the plain one.
        for (NSString* text in @[ msl ?: @"", ptx ?: @"", wgsl ?: @"", vmsl ?: @"", vptx ?: @"", vwgsl ?: @"",
                                  smsl ?: @"", sptx ?: @"", swgsl ?: @"" ])
            {
            if (!text.length)
                continue;
            while (all.length % 4)
                [all appendBytes:&zero length:1];
            [all appendData:[text dataUsingEncoding:NSUTF8StringEncoding]];
            [all appendBytes:&zero length:1];
            }
        for (NSData* mod in @[ spv ?: [NSData data], vspv ?: [NSData data], sspv ?: [NSData data] ])
            {
            if (!mod.length)
                continue;
            while (all.length % 4)
                [all appendBytes:&zero length:1];
            [all appendData:mod];
            }
        // A block the run must check (guard= words) and no form to carry the
        // check runs serially: its threads could otherwise meet.
        BOOL serialMarked = serialBlock;
        if (!all.length && gParGuards[fcls].count)
            {
            [all appendData:[@"// xcpar serial\n" dataUsingEncoding:NSUTF8StringEncoding]];
            serialMarked = YES;
            }
        // A block with the serial marker runs as its loop does, one run over
        // the range on one thread (Par.run): its run() is no kernel, so the
        // vectoriser does not take its items as independent and run them as
        // lanes (#942). As the port.
        if (serialMarked)
            f.parKernel = XTIRParKernelNone;
        if (all.length)
            kernel = all;
        else
            {
            // The first form's reason, of those the target has: Vulkan's before
            // CUDA's, so a Linux build that carries both (2026-10-28) still says
            // what Vulkan could not do. As the port.
            why = nil;
            if (gEmitsMetal) why = mslWhy;
            if (!why && gEmitsSPIRV) why = spvWhy;
            if (!why && gEmitsPTX) why = ptxWhy;
            if (!why && gEmitsWGSL) why = wgslWhy;
            // An array reduction CUDA could take but did not says why, rather
            // than the printers with no form for any (#143).
            if (arrRed && [why isEqualToString:@"it has an array reduction (:reduce(op a[])), which has no GPU version yet"]
                && gEmitsPTX && ptxWhy)
                why = ptxWhy;
            // An array of structs left as it was says why itself.
            if (wordWhy)
                why = wordWhy;
            }
        // XC_PAR_SPIRV_DUMP=<dir>: every block's SPIR-V module, on any target,
        // as <dir>/<block>.spv (for spirv-val), or <block>.why when it has none.
        const char* dump = getenv("XC_PAR_SPIRV_DUMP");
        if (dump && *dump)
            {
            NSString* dwhy = nil;
            NSData* d = gEmitsSPIRV ? spv : spirvOf(&dwhy);
            if (gEmitsSPIRV)
                dwhy = spvWhy;
            NSString* base = [[NSString stringWithUTF8String:dump] stringByAppendingPathComponent:n];
            if (d)
                {
                // The module alone: the words after the header line's NUL and padding.
                const uint8_t* b = d.bytes;
                NSUInteger at = 0;
                while (at < d.length && b[at])
                    at++;
                at = (at + 4) & ~(NSUInteger)3;
                [[d subdataWithRange:NSMakeRange(at, d.length - at)] writeToFile:[base stringByAppendingString:@".spv"]
                                                                       atomically:NO];
                }
            else
                [(dwhy ?: @"(no reason)") writeToFile:[base stringByAppendingString:@".why"] atomically:NO
                                             encoding:NSUTF8StringEncoding error:nil];
            }
        [XTIRParMSL setKeepSubnormals:NO];
        if (!kernel)
            {
            // On a target with a GPU, say why this block stays on the CPU.
            NSString* cls = [f.name substringToIndex:f.name.length - 4];
            // A loop the compiler lifted by itself says so only under
            // -Wpar-auto: a plain program is not told about a block it never
            // wrote. Mirrored in the port.
            BOOL lifted = [self isAutoBlock:module number:[cls substringFromIndex:8]];
            // A :scan's passes are the compiler's, not written blocks: they
            // say nothing (#144), nor do a tensor expression's kernels.
            if (![self isScanBlock:module number:[cls substringFromIndex:8]] && !tensorKernel)
            [diag emitWarning:[NSString stringWithFormat:lifted ? @"this loop runs on the CPU only (--par-style), because %@"
                                                                : @"this 'par' block runs on the CPU only, because %@",
                                                         why ?: @"its GPU version cannot express something it uses yet"]
                     category:lifted ? XTWarnParAuto : XTWarnParGpu
                           at:classDecls[cls].location];
            // No form to run, but the run still checks the block's arrays
            // against each other (ParDevice.bufferOverlap): two captured
            // pointers that are one block, one written, make it a scan, and it
            // must run serially. The check reads the buffers from the header
            // line, so a block with no form gets that line alone, `// xcpar
            // cpu`, with every captured pointer to numbers. Empty, an aliased
            // block ran in parallel and gave wrong answers on any target
            // without a GPU form for it.
            NSMutableString* hdr = [NSMutableString stringWithString:@"// xcpar cpu"];
            XTIRType* selfT = f.paramTypes.count ? f.paramTypes[0] : nil;
            NSArray<XTIRLayoutField*>* fl = selfT.kind == XTIRTypeKindPtr ? selfT.pointeeType.layout.fields : nil;
            for (NSUInteger k = 3; k < fl.count; k++)
                {
                XTIRType* t = fl[k].type;
                XTIRType* e = t.kind == XTIRTypeKindPtr ? t.pointeeType : nil;
                if (!e || e.kind == XTIRTypeKindAgg || e.kind == XTIRTypeKindPtr || e.kind == XTIRTypeKindVec
                    || e.kind == XTIRTypeKindVoid || e.byteWidth == 0)
                    continue;
                // An array reduction's pointer is a chunk's own copy, or the
                // array itself, which no other buffer names.
                if ([arrFields containsIndex:k])
                    continue;
                [hdr appendFormat:@" buf=%u:%lu:%u", fl[k].byteOffset, (unsigned long)(k - 3), e.byteWidth];
                }
            // …and their footprints, the words a printed form's header has
            // (#1875): without them the overlap test cannot bound a buffer's
            // span, so it answered "overlap" and every such block with two
            // arrays, one written, ran on one thread. Mirrored in the port.
            [hdr appendString:[fc footprintWordsIn:f ivarNames:[fc ivarNamesOf:classDecls[fcls] in:classDecls]]];
            // A tensor's matrix product: its arrays and strides, which the
            // CPU's tiles read (ParGemm.tensorRun) when no GPU form takes it.
            if (tensorKernel)
                [hdr appendString:XTParMatMulWords(f)];
            // A block writing f4 arrays: the parity its chunks start on.
            if (gParPairs[cls])
                [hdr appendFormat:@" pairs=%ld", (long)gParPairs[cls].integerValue];
            [hdr appendString:@"\n"];
            kernel = [hdr dataUsingEncoding:NSUTF8StringEncoding];
            }
        // -Wpar-fields (#146): on a target with a GPU, the fields of each
        // array of structs the block uses (pwFieldReport). As the port.
        if (gParFieldReport && (gEmitsMetal || gEmitsPTX || gEmitsSPIRV || gEmitsWGSL))
            {
            NSString* bn = [fcls substringFromIndex:8];
            if (![self isScanBlock:module number:bn])
                for (NSString* line in gParFieldReport)
                    [diag emitWarning:[([self isAutoBlock:module number:bn] ? @"this loop (--par-style) " : @"this 'par' block ")
                                          stringByAppendingString:line]
                             category:XTWarnParFields
                                   at:classDecls[fcls].location];
            }
        gParFieldReport = nil;
        for (XTIRSymbol* sym in module.symbols)
            {
            NSData* b = sym.stringBytes;
            if (sym.kind != XTIRSymbolKindStringLit || b.length < tag.length ||
                memcmp(b.bytes, tag.bytes, tag.length) != 0)
                continue;
            NSMutableData* nb = [kernel mutableCopy];
            // Keep the terminator the literal had — its trailing NULs only:
            // the reductions listed after the tag (bug 645) are not the kernel's.
            NSUInteger z = b.length;
            while (z > tag.length && ((const uint8_t*)b.bytes)[z - 1] == 0)
                z--;
            if (b.length > z)
                [nb appendBytes:(const uint8_t*)b.bytes + z length:b.length - z];
            [sym setValue:nb forKey:@"stringBytes"];
            }
        }
    }

+ (BOOL)checkModule:(XTIRModule*)module
         classDecls:(NSDictionary<NSString*, XTClassDeclNode*>*)classDecls
        diagnostics:(XTDiagnosticEngine*)diag
    {
    gParAllAutoDemoted = NO;
    XTIRParCheck* c = [XTIRParCheck new];
    c.module = module;
    c.fnByName = [NSMutableDictionary dictionary];
    c.onStack = [NSMutableSet set];
    c.verdict = [NSMutableDictionary dictionary];
    for (XTIRFunction* f in module.functions)
        c.fnByName[f.name] = f;
    gParFns = [c.fnByName copy];
    gPureUsed = nil;
    gOwnIdxMemo = nil;
    gOwnIdxPure = nil;
    gOwnIdxLits = nil;

    BOOL ok = YES;
    gParGuards = [NSMutableDictionary dictionary];
    gParRowsK = [NSMutableDictionary dictionary];
    gParXGrid = [NSMutableDictionary dictionary];
    gParArrW = [NSMutableDictionary dictionary];
    gParPairs = [NSMutableDictionary dictionary];
    // The auto blocks (--par-style=auto made them from plain loops) par-check would
    // refuse: demoted to a serial run instead, with a warning (par-auto).
    NSMutableSet<NSString*>* serial = [NSMutableSet set];
    for (XTIRFunction* f in module.functions)
        {
        if (f.parKernel != XTIRParKernelBlock)
            continue;
        NSString* cls = [f.name substringToIndex:f.name.length - 4];
        BOOL isAuto = [self isAutoBlock:module number:[cls substringFromIndex:8]];
        [self readGridWords:module number:[cls substringFromIndex:8]];
        NSString* why = nil;
        // A captured class instance, String, Array, Map or block is an owned
        // ivar of the block's class, so its dealloc releases it.
        XTIRFunction* dealloc = c.fnByName[[cls stringByAppendingString:@"$dealloc"]];
        if (dealloc && [c releasesSomething:dealloc])
            why = @"captures an ARC'd value (a class instance, String, Array, Map or block); "
                  @"capture plain values, structs and sized arrays";
        if (!why)
            {
            NSString* r = [c reasonFor:f];
            if (r.length)
                why = r;
            }
        XTClassDeclNode* decl = classDecls[cls];
        // A block that writes a block-scaled tensor's elements runs serially
        // (a tensor expression's kernel writes whole blocks, one an item).
        NSString* mx = why || [decl.parFreshTensors containsObject:@"*"] ? nil : XTParMxTensorIn(module, f, [NSMutableSet set]);
        if (mx)
            {
            NSString* what = mx.length ? [NSString stringWithFormat:@"the block-scaled tensor '%@'", mx] : @"a block-scaled tensor";
            [serial addObject:cls];
            if (isAuto)
                [diag emitWarning:[NSString stringWithFormat:@"this loop runs serially, not as a 'par' block (--par-style): it "
                                                             @"writes elements of %@, and a write re-rounds a whole block, "
                                                             @"which two work items could share",
                                                             what]
                         category:XTWarnParAuto
                               at:decl.location];
            else
                [diag emitWarning:[NSString stringWithFormat:@"this 'par' block runs serially: it writes elements of %@, and a "
                                                             @"write re-rounds a whole block, which two work items could share; "
                                                             @"a tensor expression writes whole blocks in parallel",
                                                             what]
                         category:XTWarnParScatter
                               at:decl.location];
            continue;
            }
        // A :scan pass: its chunks own disjoint slices (#144).
        if (!why && [self isScanBlock:module number:[cls substringFromIndex:8]])
            continue;
        // A tensor expression's kernel that no GPU can run (it calls Math.tan,
        // which is outside the program) runs on the CPU, unannounced.
        if (why && [decl.parFreshTensors containsObject:@"*"])
            {
            // Its CPU threads still cut the work into chunks: a kernel writing
            // f4 elements needs the parity its chunks start on, or two threads
            // could write the halves of one byte.
            NSString* scatter = nil;
            NSMutableArray<NSString*>* guards = [NSMutableArray array];
            c.freshTensors = decl.parFreshTensors;
            if (![c dependenceIn:f ivarNames:[c ivarNamesOf:decl in:classDecls] scatter:&scatter guards:guards] && gParF4Pair >= 0)
                gParPairs[cls] = @(gParF4Pair);
            continue;
            }
        if (!why)
            {
            // §4: the work items must not touch each other's data.
            NSString* scatter = nil;
            NSMutableArray<NSString*>* guards = [NSMutableArray array];
            c.freshTensors = decl.parFreshTensors;
            gParDepAuto = isAuto;
            NSString* dep = [c dependenceIn:f ivarNames:[c ivarNamesOf:decl in:classDecls] scatter:&scatter guards:guards];
            gParDepAuto = NO;
            if (!dep && gParF4Pair >= 0)
                gParPairs[cls] = @(gParF4Pair);
            // A loop the compiler lifted by itself is a block only when its
            // items are PROVED apart: a write the shapes do not cover (every
            // item writing one element, or an index from data) keeps it serial.
            // A written block's scatter stays a warning, the developer's call.
            // for (r) { for (i) c[i] = … } wrote all of c from every r at once.
            if (!dep && isAuto && scatter)
                dep = [NSString stringWithFormat:@"writes %@, and two of them could write the same element", scatter];
            // A checked build's loop that checks its subscripts stays a loop:
            // a failed check stops it on the failing iteration, after every one
            // before it, which threads cannot promise. Mirrored in the port.
            if (!dep && isAuto && gParBoundsCheck && parChecksSubscripts(module, f))
                dep = @"checks its subscripts (a -fbounds-check build), and a failed check must stop the loop on its own iteration";
            if (!dep && guards.count)
                gParGuards[cls] = guards;
            // A tensor expression's kernel: independent by construction.
            if ([decl.parFreshTensors containsObject:@"*"])
                continue;
            if (!dep)
                {
                // A written block's call that may write a buffer from every
                // item says so the same way (#513). Its code is unchanged.
                NSString* passes = !scatter && !isAuto ? [c callScatterIn:f ivarNames:[c ivarNamesOf:decl in:classDecls]] : nil;
                if (scatter || passes)
                    [diag emitWarning:[NSString stringWithFormat:@"a 'par' block %@ %@, so the compiler "
                                                                 @"cannot prove two work items never write the "
                                                                 @"same element; if they can, the result depends "
                                                                 @"on which runs last", scatter ? @"writes" : @"passes",
                                                                 scatter ?: passes]
                             category:XTWarnParScatter
                                   at:decl.location];
                // -Wpar-auto says what was wrapped as well as what was demoted.
                if (isAuto)
                    [diag emitWarning:@"this loop became a 'par' block (--par-style)"
                             category:XTWarnParAuto
                                   at:decl.location];
                continue;
                }
            if (isAuto)
                {
                [serial addObject:cls];
                [diag emitWarning:[NSString stringWithFormat:@"this loop runs serially, not as a 'par' block (--par-style): "
                                                             @"its work items are not independent, since it %@", dep]
                         category:XTWarnParAuto
                               at:decl.location];
                continue;
                }
            ok = NO;
            [diag emitError:[NSString stringWithFormat:@"a 'par' block's work items must be independent, "
                                                       @"but this one %@", dep]
                         at:decl.location];
            continue;
            }
        if (isAuto)
            {
            [serial addObject:cls];
            // No par form at all, on the CPU or a GPU: the wording says so
            // (it read as "only the GPU form is out"). The CPU-only verdict
            // is "runs on the CPU only". Mirrored in the port.
            [diag emitWarning:[NSString stringWithFormat:@"this loop runs serially, not as a 'par' block (--par-style): "
                                                         @"no par form can run it, on the CPU or a GPU, since it %@", why]
                     category:XTWarnParAuto
                           at:decl.location];
            continue;
            }
        ok = NO;
        NSString* msg = [NSString stringWithFormat:@"a 'par' block must be able to run on a GPU, "
                                                   @"but this one %@", why];
        [diag emitError:msg at:decl.location];
        }
    if (ok)
        {
        // Every block --par-style=auto's, and every one demoted: the driver
        // builds the unit again without the runtime (#1709). Mirrored in the
        // port.
        NSUInteger blocks = 0, demoted = 0;
        for (XTIRFunction* f in module.functions)
            {
            if (f.parKernel != XTIRParKernelBlock || ![f.name hasSuffix:@"$run"])
                continue;
            NSString* cls = [f.name substringToIndex:f.name.length - 4];
            blocks++;
            if ([self isAutoBlock:module number:[cls substringFromIndex:8]] && [serial containsObject:cls])
                demoted++;
            }
        gParAllAutoDemoted = blocks > 0 && demoted == blocks;
        parResolveKept(module, serial, classDecls);
        parPureRefs(module);
        [self fillSourcesIn:module classDecls:classDecls diagnostics:diag serial:serial];
        }
    return ok;
    }

// The grid's constant width and height for block <n>, from its placeholder's
// `gw=`/`gh=` words (0 when absent): set for the dependence test, which runs
// before the printers' pass reads the words again.
+ (void)readGridWords:(XTIRModule*)module number:(NSString*)n
    {
    gParGridW = 0;
    gParGridH = 0;
    gParArrFields = [NSMutableIndexSet indexSet];
    NSData* plain = [[NSString stringWithFormat:@"__XC_PAR_MSL_%@__", n] dataUsingEncoding:NSUTF8StringEncoding];
    NSData* fastTag = [[NSString stringWithFormat:@"__XC_PAR_FAST_%@__", n] dataUsingEncoding:NSUTF8StringEncoding];
    for (XTIRSymbol* sym in module.symbols)
        {
        NSData* b = sym.stringBytes;
        if (sym.kind != XTIRSymbolKindStringLit)
            continue;
        NSData* tag = nil;
        if (b.length >= fastTag.length && memcmp(b.bytes, fastTag.bytes, fastTag.length) == 0)
            tag = fastTag;
        else if (b.length >= plain.length && memcmp(b.bytes, plain.bytes, plain.length) == 0)
            tag = plain;
        if (!tag)
            continue;
        NSUInteger end = b.length;
        while (end > tag.length && ((const uint8_t*)b.bytes)[end - 1] == 0)
            end--;
        NSString* rest = end > tag.length ? [[NSString alloc] initWithBytes:(const char*)b.bytes + tag.length
                                                                      length:end - tag.length
                                                                    encoding:NSUTF8StringEncoding] : @"";
        for (NSString* pair in [rest componentsSeparatedByString:@";"])
            {
            if ([pair hasPrefix:@"gw="]) gParGridW = [pair substringFromIndex:3].longLongValue;
            if ([pair hasPrefix:@"gh="]) gParGridH = [pair substringFromIndex:3].longLongValue;
            // `a<field>=<op>`: an array reduction's field.
            if (pair.length > 1 && [pair hasPrefix:@"a"] && [pair rangeOfString:@"="].location != NSNotFound)
                [gParArrFields addIndex:(NSUInteger)[pair substringFromIndex:1].integerValue];
            }
        return;
        }
    }

// Whether block <n> (its class ParImpl$<n>) is one --par-style=auto made from a
// plain loop: its GPU placeholder literal carries `auto;` after the tag.
// A pass of a rewritten :scan (#144): its placeholder's words hold `scan;`.
// Its chunks own disjoint slices of what it writes, so the dependence test
// does not apply, and it has no GPU form. Mirrored in the port.
+ (BOOL)isScanBlock:(XTIRModule*)module number:(NSString*)n
    {
    NSData* plain = [[NSString stringWithFormat:@"__XC_PAR_MSL_%@__", n] dataUsingEncoding:NSUTF8StringEncoding];
    NSData* fastTag = [[NSString stringWithFormat:@"__XC_PAR_FAST_%@__", n] dataUsingEncoding:NSUTF8StringEncoding];
    for (XTIRSymbol* sym in module.symbols)
        {
        NSData* b = sym.stringBytes;
        if (sym.kind != XTIRSymbolKindStringLit)
            continue;
        NSData* tag = nil;
        if (b.length >= fastTag.length && memcmp(b.bytes, fastTag.bytes, fastTag.length) == 0)
            tag = fastTag;
        else if (b.length >= plain.length && memcmp(b.bytes, plain.bytes, plain.length) == 0)
            tag = plain;
        if (!tag)
            continue;
        const char* p = (const char*)b.bytes + tag.length;
        NSUInteger len = 0;
        while (tag.length + len < b.length && p[len] != 0)
            len++;
        NSString* rest = [[NSString alloc] initWithBytes:p length:len encoding:NSUTF8StringEncoding];
        for (NSString* w in [rest componentsSeparatedByString:@";"])
            if ([w isEqualToString:@"scan"])
                return YES;
        return NO;
        }
    return NO;
    }

+ (BOOL)isAutoBlock:(XTIRModule*)module number:(NSString*)n
    {
    NSData* plain = [[NSString stringWithFormat:@"__XC_PAR_MSL_%@__", n] dataUsingEncoding:NSUTF8StringEncoding];
    NSData* fastTag = [[NSString stringWithFormat:@"__XC_PAR_FAST_%@__", n] dataUsingEncoding:NSUTF8StringEncoding];
    for (XTIRSymbol* sym in module.symbols)
        {
        NSData* b = sym.stringBytes;
        if (sym.kind != XTIRSymbolKindStringLit)
            continue;
        NSData* tag = nil;
        if (b.length >= fastTag.length && memcmp(b.bytes, fastTag.bytes, fastTag.length) == 0)
            tag = fastTag;
        else if (b.length >= plain.length && memcmp(b.bytes, plain.bytes, plain.length) == 0)
            tag = plain;
        if (!tag)
            continue;
        NSString* rest = [[NSString alloc] initWithBytes:(const char*)b.bytes + tag.length
                                                  length:b.length - tag.length
                                                encoding:NSUTF8StringEncoding];
        return [rest hasPrefix:@"auto;"];
        }
    return NO;
    }

// The block class's ivars in field order (its parents' first), so field #k of
// the object is name k-1: field 0 is the object header.
- (NSArray<NSString*>*)ivarNamesOf:(XTClassDeclNode*)decl
                                in:(NSDictionary<NSString*, XTClassDeclNode*>*)classDecls
    {
    NSMutableArray<XTClassDeclNode*>* chain = [NSMutableArray array];
    for (XTClassDeclNode* d = decl; d; d = d.parentName ? classDecls[d.parentName] : nil)
        [chain insertObject:d atIndex:0];
    NSMutableArray<NSString*>* names = [NSMutableArray array];
    for (XTClassDeclNode* d in chain)
        for (XTVariableDeclNode* v in d.ivars)
            [names addObject:v.varName];
    return names;
    }

// A buffer access's address, `ElementAddr base, index`, split into the buffer
// (a captured array is a pointer ivar of the block's object; a global array is
// its symbol) and the index as k*i + c in the work item's index i.
typedef struct
    {
    BOOL affine;
    int64_t k, c;
    } XTParIndex;

// Per block class: the runtime checks par-check left it (parGuardFor), as
// "slot:m:d0:k" strings, for its header's guard= words.
static NSMutableDictionary<NSString*, NSArray<NSString*>*>* gParGuards = nil;

// An index with up to two symbolic terms besides i: k*i + c + m*v + m2*v2,
// where v and v2 are captured integers of the block (fields `slot` and
// `slot2` of its object). `a[i + off]` is such a form; the plain test above
// cannot say whether it meets `a[i]`, but the run can, once it knows off.
// The terms are kept in field order. Mirrored in the port.
typedef struct
    {
    BOOL affine;
    int64_t k, c;
    NSInteger slot;   // the field, or -1 when there is no symbolic term
    int64_t m;
    NSInteger slot2;  // a second field, valid when m2 != 0
    int64_t m2;
    } XTParSym;

// The same symbolic terms: the two indexes differ by a constant only.
static BOOL parSameTerms(XTParSym a, XTParSym b)
    {
    BOOL first = (a.slot < 0 && b.slot < 0) || (a.slot == b.slot && a.m == b.m);
    BOOL second = (a.m2 == 0 && b.m2 == 0) || (a.slot2 == b.slot2 && a.m2 == b.m2);
    return first && second;
    }

static BOOL parIntKind(XTIRType* t)
    {
    switch (t.kind)
        {
        case XTIRTypeKindI8: case XTIRTypeKindU8: case XTIRTypeKindI16: case XTIRTypeKindU16:
        case XTIRTypeKindI32: case XTIRTypeKindU32: case XTIRTypeKindI64: case XTIRTypeKindU64:
            return YES;
        default:
            return NO;
        }
    }


- (XTParIndex)indexOf:(XTIROperand*)op iv:(XTIRValueId)iv defs:(NSDictionary<NSNumber*, XTIRInsn*>*)def depth:(int)depth
    {
    XTParIndex no = { NO, 0, 0 };
    if (depth > 32)
        return no;
    if (op.kind == XTIROperandKindImmI)
        return (XTParIndex){ YES, 0, op.intValue };
    if (op.kind != XTIROperandKindUse)
        return no;
    if (op.valueId == iv)
        return (XTParIndex){ YES, 1, 0 };
    XTIRInsn* d = def[@(op.valueId)];
    if (!d)
        return no;
    switch (d.opcode)
        {
        case XTIROpConst:
            return d.operands.count && d.operands[0].kind == XTIROperandKindImmI
                       ? (XTParIndex){ YES, 0, d.operands[0].intValue }
                       : no;
        case XTIROpTrunc:
            if (!parTruncWide(d))
                return no;
            return d.operands.count ? [self indexOf:d.operands[0] iv:iv defs:def depth:depth + 1] : no;
        case XTIROpZExt:
        case XTIROpSExt:
        case XTIROpCopy:
            return d.operands.count ? [self indexOf:d.operands[0] iv:iv defs:def depth:depth + 1] : no;
        case XTIROpAdd:
        case XTIROpSub:
        case XTIROpMul:
            {
            if (d.operands.count < 2)
                return no;
            XTParIndex a = [self indexOf:d.operands[0] iv:iv defs:def depth:depth + 1];
            XTParIndex b = [self indexOf:d.operands[1] iv:iv defs:def depth:depth + 1];
            if (!a.affine || !b.affine)
                return no;
            if (d.opcode == XTIROpAdd)
                return (XTParIndex){ YES, a.k + b.k, a.c + b.c };
            if (d.opcode == XTIROpSub)
                return (XTParIndex){ YES, a.k - b.k, a.c - b.c };
            if (a.k == 0 && parMulOk(a.c, b.k) && parMulOk(a.c, b.c))
                return (XTParIndex){ YES, a.c * b.k, a.c * b.c };
            if (b.k == 0 && parMulOk(b.c, a.k) && parMulOk(b.c, a.c))
                return (XTParIndex){ YES, b.c * a.k, b.c * a.c };
            return no;
            }
        default:
            return no;
        }
    }

- (XTParSym)symIndexOf:(XTIROperand*)op iv:(XTIRValueId)iv self:(XTIRValueId)selfId
                  defs:(NSDictionary<NSNumber*, XTIRInsn*>*)def depth:(int)depth
    {
    XTParSym no = { NO, 0, 0, -1, 0 };
    if (depth > 32)
        return no;
    if (op.kind == XTIROperandKindImmI)
        return (XTParSym){ YES, 0, op.intValue, -1, 0 };
    if (op.kind != XTIROperandKindUse)
        return no;
    if (op.valueId == iv)
        return (XTParSym){ YES, 1, 0, -1, 0 };
    XTIRInsn* d = def[@(op.valueId)];
    if (!d || !d.operands.count)
        return no;
    switch (d.opcode)
        {
        case XTIROpConst:
            return d.operands[0].kind == XTIROperandKindImmI ? (XTParSym){ YES, 0, d.operands[0].intValue, -1, 0 } : no;
        case XTIROpTrunc:
            if (!parTruncWide(d))
                return no;
            return [self symIndexOf:d.operands[0] iv:iv self:selfId defs:def depth:depth + 1];
        case XTIROpZExt:
        case XTIROpSExt:
        case XTIROpCopy:
            return [self symIndexOf:d.operands[0] iv:iv self:selfId defs:def depth:depth + 1];
        case XTIROpLoad:
            {
            // A captured integer: a load of one of the block object's fields.
            if (d.operands[0].kind != XTIROperandKindUse || !d.result || !parIntKind(d.result.type))
                return no;
            XTIRInsn* fa = def[@(d.operands[0].valueId)];
            if (fa.opcode != XTIROpFieldAddr || fa.operands.count < 2 || fa.operands[0].kind != XTIROperandKindUse ||
                fa.operands[0].valueId != selfId || fa.operands[1].kind != XTIROperandKindImmI || fa.operands[1].intValue < 3)
                return no;
            return (XTParSym){ YES, 0, 0, (NSInteger)fa.operands[1].intValue, 1 };
            }
        case XTIROpAdd:
        case XTIROpSub:
        case XTIROpMul:
            {
            if (d.operands.count < 2)
                return no;
            XTParSym a = [self symIndexOf:d.operands[0] iv:iv self:selfId defs:def depth:depth + 1];
            XTParSym b = [self symIndexOf:d.operands[1] iv:iv self:selfId defs:def depth:depth + 1];
            if (!a.affine || !b.affine)
                return no;
            XTParSym r = no;
            r.affine = YES;
            if (d.opcode == XTIROpMul)
                {
                // Only by a constant: k*i times v is not a form.
                BOOL aConst = a.k == 0 && a.slot < 0;
                BOOL bConst = b.k == 0 && b.slot < 0;
                if (!aConst && !bConst)
                    return no;
                XTParSym s = aConst ? b : a;
                int64_t f = aConst ? a.c : b.c;
                if (!parMulOk(s.k, f) || !parMulOk(s.c, f) || !parMulOk(s.m, f) || !parMulOk(s.m2, f))
                    return no;
                r = (XTParSym){ YES, s.k * f, s.c * f, s.slot, s.m * f, s.slot2, s.m2 * f };
                }
            else
                {
                // The terms of both sides, merged by field: two at most.
                int64_t sign = d.opcode == XTIROpSub ? -1 : 1;
                NSInteger sl[4];
                int64_t mm[4];
                int n = 0;
                NSInteger tsl[4] = { a.slot, a.slot2, b.slot, b.slot2 };
                int64_t tm[4] = { a.slot >= 0 ? a.m : 0, a.m2, sign * (b.slot >= 0 ? b.m : 0), sign * b.m2 };
                for (int t = 0; t < 4; t++)
                    {
                    if (tm[t] == 0)
                        continue;
                    int at = -1;
                    for (int q = 0; q < n; q++)
                        if (sl[q] == tsl[t])
                            at = q;
                    if (at < 0)
                        {
                        sl[n] = tsl[t];
                        mm[n] = 0;
                        at = n++;
                        }
                    mm[at] += tm[t];
                    }
                int kept = 0;
                for (int q = 0; q < n; q++)
                    if (mm[q] != 0)
                        {
                        sl[kept] = sl[q];
                        mm[kept] = mm[q];
                        kept++;
                        }
                if (kept > 2)
                    return no;
                if (kept == 2 && sl[1] < sl[0])
                    {
                    NSInteger ts = sl[0]; sl[0] = sl[1]; sl[1] = ts;
                    int64_t tv = mm[0]; mm[0] = mm[1]; mm[1] = tv;
                    }
                r.k = a.k + sign * b.k;
                r.c = a.c + sign * b.c;
                r.slot = kept > 0 ? sl[0] : -1;
                r.m = kept > 0 ? mm[0] : 0;
                r.slot2 = kept > 1 ? sl[1] : 0;
                r.m2 = kept > 1 ? mm[1] : 0;
                }
            if (r.m == 0)
                r.slot = -1;
            return r;
            }
        default:
            return no;
        }
    }

// A `par :grid` block's index as a polynomial over its point and size: the
// atoms are i (the flat index), W and H (the par$w and par$h ivars), x (i % W),
// q (i / W), y ((i / W) % H) and z (i / (W*H)); a monomial is its atoms sorted
// and joined by '.', "" the constant. nil when the index is anything else. A
// captured integer (another field of the block's object, as symIndexOf: takes
// it) is the atom "#<field>", and only ever times a constant, so
// `o[plane + par.y * par.width + par.x]` is the loop form's `o[plane + i]`.
- (nullable NSMutableDictionary<NSString*, NSNumber*>*)gridPoly:(XTIROperand*)op
                                                             iv:(XTIRValueId)iv
                                                           self:(XTIRValueId)selfId
                                                          ivars:(NSArray<NSString*>*)ivars
                                                           defs:(NSDictionary<NSNumber*, XTIRInsn*>*)def
                                                          depth:(int)depth
    {
    if (depth > 32)
        return nil;
    if (op.kind == XTIROperandKindImmI)
        return [@{@"" : @(op.intValue)} mutableCopy];
    if (op.kind != XTIROperandKindUse)
        return nil;
    if (op.valueId == iv)
        return [@{@"i" : @1} mutableCopy];
    XTIRInsn* d = def[@(op.valueId)];
    if (!d || !d.operands.count)
        return nil;
    NSMutableDictionary<NSString*, NSNumber*>* (^sub)(NSUInteger) = ^NSMutableDictionary<NSString*, NSNumber*>*(NSUInteger k) {
      return k < d.operands.count ? [self gridPoly:d.operands[k] iv:iv self:selfId ivars:ivars defs:def depth:depth + 1]
                                  : nil;
    };
    BOOL (^isAtom)(NSDictionary*, NSString*) = ^BOOL(NSDictionary* p, NSString* a) {
      return p.count == 1 && [p[a] longLongValue] == 1;
    };
    switch (d.opcode)
        {
        case XTIROpConst:
            return d.operands[0].kind == XTIROperandKindImmI ? [@{@"" : @(d.operands[0].intValue)} mutableCopy] : nil;
        case XTIROpTrunc:
            if (!parTruncWide(d))
                return nil;
            return sub(0);
        case XTIROpZExt:
        case XTIROpSExt:
        case XTIROpCopy:
            return sub(0);
        case XTIROpLoad:
            {
            // An ivar of the block's object: the grid's width or height.
            XTIRInsn* fa = d.operands[0].kind == XTIROperandKindUse ? def[@(d.operands[0].valueId)] : nil;
            if (fa.opcode != XTIROpFieldAddr || fa.operands.count < 2 || fa.operands[0].kind != XTIROperandKindUse
                || fa.operands[0].valueId != selfId || fa.operands[1].kind != XTIROperandKindImmI)
                return nil;
            int64_t k = fa.operands[1].intValue;
            NSString* n = (k >= 1 && (NSUInteger)k <= ivars.count) ? ivars[(NSUInteger)k - 1] : nil;
            if ([n isEqualToString:@"par$w"])
                return [@{@"W" : @1} mutableCopy];
            if ([n isEqualToString:@"par$h"])
                return [@{@"H" : @1} mutableCopy];
            if (k >= 3 && d.result && parIntKind(d.result.type))
                return [@{[NSString stringWithFormat:@"#%lld", (long long)k] : @1} mutableCopy];
            return nil;
            }
        case XTIROpURem:
        case XTIROpUDiv:
            {
            NSDictionary* a = sub(0);
            NSDictionary* b = sub(1);
            if (!a || !b)
                return nil;
            if (d.opcode == XTIROpURem && isAtom(a, @"i") && isAtom(b, @"W"))
                return [@{@"x" : @1} mutableCopy];
            if (d.opcode == XTIROpURem && isAtom(a, @"q") && isAtom(b, @"H"))
                return [@{@"y" : @1} mutableCopy];
            if (d.opcode == XTIROpUDiv && isAtom(a, @"i") && isAtom(b, @"W"))
                return [@{@"q" : @1} mutableCopy];
            if (d.opcode == XTIROpUDiv && isAtom(a, @"i") && isAtom(b, @"H.W"))
                return [@{@"z" : @1} mutableCopy];
            return nil;
            }
        case XTIROpAdd:
        case XTIROpSub:
        case XTIROpMul:
            {
            NSDictionary<NSString*, NSNumber*>* a = sub(0);
            NSDictionary<NSString*, NSNumber*>* b = sub(1);
            if (!a || !b)
                return nil;
            NSMutableDictionary<NSString*, NSNumber*>* r = [NSMutableDictionary dictionary];
            if (d.opcode == XTIROpMul)
                {
                // A captured integer only times a constant.
                BOOL (^hasCap)(NSDictionary*) = ^BOOL(NSDictionary* p) {
                  for (NSString* m in p)
                      if ([m hasPrefix:@"#"])
                          return YES;
                  return NO;
                };
                BOOL (^isConst)(NSDictionary*) = ^BOOL(NSDictionary* p) {
                  return p.count == 0 || (p.count == 1 && p[@""] != nil);
                };
                if ((hasCap(a) && !isConst(b)) || (hasCap(b) && !isConst(a)))
                    return nil;
                for (NSString* ma in a)
                    for (NSString* mb in b)
                        {
                        NSMutableArray* atoms = [NSMutableArray array];
                        if (ma.length)
                            [atoms addObjectsFromArray:[ma componentsSeparatedByString:@"."]];
                        if (mb.length)
                            [atoms addObjectsFromArray:[mb componentsSeparatedByString:@"."]];
                        NSString* m = [[atoms sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@"."];
                        if (!parMulOk([a[ma] longLongValue], [b[mb] longLongValue]))
                            return nil;
                        r[m] = @([r[m] longLongValue] + [a[ma] longLongValue] * [b[mb] longLongValue]);
                        }
                }
            else
                {
                for (NSString* m in a)
                    r[m] = a[m];
                int64_t sign = d.opcode == XTIROpSub ? -1 : 1;
                for (NSString* m in b)
                    r[m] = @([r[m] longLongValue] + sign * [b[m] longLongValue]);
                }
            for (NSString* m in r.allKeys)
                if ([r[m] longLongValue] == 0 && m.length)
                    [r removeObjectForKey:m];
            return r;
            }
        default:
            return nil;
        }
    }

// A grid's width and height when the block's placeholder says they are
// constants (`gw=`, `gh=`): `640 * y + x` is then the point's flat index as
// `W * y + x` with the captured width is, so the term is renamed before the
// forms are matched. Mirrored in the port.
static void parRenameConstantGrid(NSMutableDictionary<NSString*, NSNumber*>* p, BOOL threeD)
    {
    if (gParGridW <= 0)
        return;
    for (NSArray<NSString*>* m in @[ @[ @"y", @"W.y" ], @[ @"q", @"W.q" ] ])
        {
        int64_t c = [p[m[0]] longLongValue];
        if (c != 0 && c % gParGridW == 0)
            {
            p[m[1]] = @([p[m[1]] longLongValue] + c / gParGridW);
            [p removeObjectForKey:m[0]];
            }
        }
    int64_t cz = [p[@"z"] longLongValue];
    if (threeD && gParGridH > 0 && cz != 0 && cz % (gParGridW * gParGridH) == 0)
        {
        p[@"H.W.z"] = @([p[@"H.W.z"] longLongValue] + cz / (gParGridW * gParGridH));
        [p removeObjectForKey:@"z"];
        }
    }

// The index as k*i + c when its polynomial is k times the flat index of the
// point, plus a constant: i itself, or x + W*q, and x + W*y in a 2-D grid
// (y == q there) or x + W*y + W*H*z in a 3-D one (q == y + H*z). A block with
// a par$d ivar is 3-D.
- (XTParIndex)gridIndexOf:(XTIROperand*)op iv:(XTIRValueId)iv self:(XTIRValueId)selfId
                    ivars:(NSArray<NSString*>*)ivars defs:(NSDictionary<NSNumber*, XTIRInsn*>*)def
    {
    XTParIndex no = { NO, 0, 0 };
    if (![ivars containsObject:@"par$w"])
        return no;
    NSMutableDictionary<NSString*, NSNumber*>* p = [self gridPoly:op iv:iv self:selfId ivars:ivars defs:def depth:0];
    if (!p)
        return no;
    // A captured integer in it: not k*i + c (gridSymIndexOf: takes it).
    for (NSString* m in p)
        if ([m hasPrefix:@"#"])
            return no;
    int64_t c = [p[@""] longLongValue];
    [p removeObjectForKey:@""];
    BOOL threeD = [ivars containsObject:@"par$d"];
    parRenameConstantGrid(p, threeD);
    NSArray<NSArray<NSString*>*>* forms = threeD ? @[ @[ @"i" ], @[ @"W.q", @"x" ], @[ @"H.W.z", @"W.y", @"x" ] ]
                                                 : @[ @[ @"i" ], @[ @"W.q", @"x" ], @[ @"W.y", @"x" ] ];
    for (NSArray<NSString*>* form in forms)
        {
        if (p.count != form.count)
            continue;
        int64_t k = [p[form[0]] longLongValue];
        BOOL match = k != 0;
        for (NSString* m in form)
            if ([p[m] longLongValue] != k)
                match = NO;
        if (match)
            return (XTParIndex){ YES, k, c };
        }
    return no;
    }

// The grid index with up to two captured integers in it, as symIndexOf: gives
// the loop form's: k*i + c + m*field (+ m2*field2), the fields in order. Not
// affine when the rest is not k times a form of the flat index.
- (XTParSym)gridSymIndexOf:(XTIROperand*)op iv:(XTIRValueId)iv self:(XTIRValueId)selfId
                     ivars:(NSArray<NSString*>*)ivars defs:(NSDictionary<NSNumber*, XTIRInsn*>*)def
    {
    XTParSym no = { NO, 0, 0, -1, 0 };
    if (![ivars containsObject:@"par$w"])
        return no;
    NSMutableDictionary<NSString*, NSNumber*>* p = [self gridPoly:op iv:iv self:selfId ivars:ivars defs:def depth:0];
    if (!p)
        return no;
    NSMutableArray<NSNumber*>* slots = [NSMutableArray array];
    for (NSString* m in p.allKeys)
        if ([m hasPrefix:@"#"])
            {
            [slots addObject:@([m substringFromIndex:1].longLongValue)];
            }
    if (slots.count == 0 || slots.count > 2)
        return no;
    [slots sortUsingSelector:@selector(compare:)];
    int64_t m1 = [p[[NSString stringWithFormat:@"#%lld", slots[0].longLongValue]] longLongValue];
    int64_t m2 = slots.count > 1 ? [p[[NSString stringWithFormat:@"#%lld", slots[1].longLongValue]] longLongValue] : 0;
    for (NSNumber* sl in slots)
        [p removeObjectForKey:[NSString stringWithFormat:@"#%lld", sl.longLongValue]];
    int64_t c = [p[@""] longLongValue];
    [p removeObjectForKey:@""];
    BOOL threeD = [ivars containsObject:@"par$d"];
    parRenameConstantGrid(p, threeD);
    NSArray<NSArray<NSString*>*>* forms = threeD ? @[ @[ @"i" ], @[ @"W.q", @"x" ], @[ @"H.W.z", @"W.y", @"x" ] ]
                                                 : @[ @[ @"i" ], @[ @"W.q", @"x" ], @[ @"W.y", @"x" ] ];
    for (NSArray<NSString*>* form in forms)
        {
        if (p.count != form.count)
            continue;
        int64_t k = [p[form[0]] longLongValue];
        BOOL match = k != 0;
        for (NSString* m in form)
            if ([p[m] longLongValue] != k)
                match = NO;
        if (match)
            return (XTParSym){ YES, k, c, (NSInteger)slots[0].longLongValue, m1,
                               slots.count > 1 ? (NSInteger)slots[1].longLongValue : 0, m2 };
        }
    return no;
    }

// Whether a read at r and a write at w (k*i + c each) can meet across two
// work items: the same element of the same item (r == w) is fine; otherwise
// k1*i1 + c1 == k2*i2 + c2 has an integer solution iff gcd(k1, k2) divides
// c2 - c1 (the GCD test), so `a[2*i]` written and `a[2*i + 1]` read are
// independent where equal strides with a nonzero offset are not. An index
// that is not affine in i is taken as able to meet anything.
static int64_t parGcd(int64_t a, int64_t b)
    {
    if (a < 0) a = -a;
    if (b < 0) b = -b;
    while (b != 0)
        {
        int64_t t = a % b;
        a = b;
        b = t;
        }
    return a;
    }

static BOOL parDependent(XTParIndex r, XTParIndex w)
    {
    if (!r.affine || !w.affine)
        return YES;
    if (r.k == w.k && r.c == w.c)
        return NO;
    int64_t g = parGcd(r.k, w.k);
    int64_t d = w.c - r.c;
    if (g == 0)
        return NO;
    return d % g == 0;
    }

// Whether a read at r and a write at w (symbolic forms) can be settled by the
// run: the same stride k != 0 both sides and one captured integer between
// them. Then items i1 != i2 meet iff k*(i1 - i2) == d, where d = d0 + m*v is
// the write's offset less the read's, so the run checks d == 0, or d not a
// multiple of k, or |d| >= |k|*n. Writes the guard as "slot:m:d0:k".
static BOOL parGuardFor(XTParSym r, XTParSym w, NSString* _Nullable* _Nonnull guard)
    {
    if (!r.affine || !w.affine || r.k != w.k || r.k == 0 || r.m2 != 0 || w.m2 != 0)
        return NO;
    if (r.slot >= 0 && w.slot >= 0 && r.slot != w.slot)
        return NO;
    NSInteger slot = w.slot >= 0 ? w.slot : r.slot;
    int64_t m = (w.slot >= 0 ? w.m : 0) - (r.slot >= 0 ? r.m : 0);
    if (slot < 0 || m == 0)
        return NO;
    *guard = [NSString stringWithFormat:@"%ld:%lld:%lld:%lld", (long)slot, (long long)m, (long long)(w.c - r.c), (long long)r.k];
    return YES;
    }

// The general form, where parGuardFor cannot settle a pair (unequal strides,
// or a captured integer on each side): the run checks that the elements the
// tile's items write and the elements they read are two disjoint ranges —
// each index is affine in i, so its range over [lo, hi) runs between its
// values at lo and hi - 1 — or, with one stride, the parGuardFor test.
// Writes "x:<kw>:<cw>:<slotw>:<mw>:<kr>:<cr>:<slotr>:<mr>", slot -1 (m 0)
// where a side has no captured integer, and, where a side has a second,
// ":<slotw2>:<mw2>:<slotr2>:<mr2>" after it.
static BOOL parIntervalGuardFor(XTParSym r, XTParSym w, NSString* _Nullable* _Nonnull guard)
    {
    if (!r.affine || !w.affine || (r.k == 0 && w.k == 0))
        return NO;
    // One stride and no captured integer: the static test has decided (a
    // scan stays a scan, reported where it is written).
    if (r.k == w.k && r.slot < 0 && w.slot < 0)
        return NO;
    // …nor where both sides carry the same captured integers, which cancel
    // (the caller has decided that pair statically).
    if (r.k == w.k && parSameTerms(r, w))
        return NO;
    NSString* g = [NSString stringWithFormat:@"x:%lld:%lld:%ld:%lld:%lld:%lld:%ld:%lld",
                                             (long long)w.k, (long long)w.c, (long)(w.slot >= 0 ? w.slot : -1),
                                             (long long)(w.slot >= 0 ? w.m : 0), (long long)r.k, (long long)r.c,
                                             (long)(r.slot >= 0 ? r.slot : -1), (long long)(r.slot >= 0 ? r.m : 0)];
    if (r.m2 != 0 || w.m2 != 0)
        g = [g stringByAppendingFormat:@":%ld:%lld:%ld:%lld", (long)(w.m2 != 0 ? w.slot2 : -1), (long long)w.m2,
                                       (long)(r.m2 != 0 ? r.slot2 : -1), (long long)r.m2];
    *guard = g;
    return YES;
    }

static NSString* shownIndex(XTParIndex x)
    {
    if (!x.affine)
        return @" at an index computed from data";
    NSMutableString* s = [NSMutableString string];
    if (x.k == 1)
        [s appendString:@"i"];
    else if (x.k != 0)
        [s appendFormat:@"%lld*i", (long long)x.k];
    if (x.k == 0)
        [s appendFormat:@"%lld", (long long)x.c];
    else if (x.c > 0)
        [s appendFormat:@" + %lld", (long long)x.c];
    else if (x.c < 0)
        [s appendFormat:@" - %lld", (long long)-x.c];
    return [NSString stringWithFormat:@"[%@]", s];
    }

// The buffer an address indexes into, by name, or nil when it is not one.
- (nullable NSString*)bufferOf:(XTIROperand*)base self:(XTIRValueId)selfId ivars:(NSArray<NSString*>*)ivars
                          defs:(NSDictionary<NSNumber*, XTIRInsn*>*)def
    {
    if (base.kind != XTIROperandKindUse)
        return nil;
    XTIRInsn* d = def[@(base.valueId)];
    if (d.opcode == XTIROpAddrOf && d.operands.count && d.operands[0].kind == XTIROperandKindSym)
        {
        XTIRSymbol* s = [self.module symbolForId:d.operands[0].symbolId];
        return s.kind == XTIRSymbolKindDataGlobal ? s.name : nil;
        }
    if (d.opcode != XTIROpLoad || !d.operands.count || d.operands[0].kind != XTIROperandKindUse)
        return nil;
    XTIRInsn* fa = def[@(d.operands[0].valueId)];
    if (fa.opcode != XTIROpFieldAddr || fa.operands.count < 2 || fa.operands[0].kind != XTIROperandKindUse ||
        fa.operands[0].valueId != selfId || fa.operands[1].kind != XTIROperandKindImmI)
        return nil;
    int64_t k = fa.operands[1].intValue;
    return (k >= 1 && (NSUInteger)k <= ivars.count) ? ivars[(NSUInteger)k - 1] : nil;
    }

// The buffer an element access's base names for the dependence check
// (#1510): what bufferOf: names, and also a pointer loaded from a data
// global (`u8* gDeg`), or from a field of an object whose pointer this
// names in turn, through pointer casts. Reads and writes through such a
// pointer are then checked like a global array's; without it a data-index
// read and write of `gDeg[a]` went unchecked and the loop became a racing
// par. Footprints and placement keep bufferOf:. Mirrored in the port.
- (nullable NSString*)depBufferOf:(XTIROperand*)base self:(XTIRValueId)selfId ivars:(NSArray<NSString*>*)ivars
                             defs:(NSDictionary<NSNumber*, XTIRInsn*>*)def depth:(int)depth
    {
    NSString* buf = [self bufferOf:base self:selfId ivars:ivars defs:def];
    if (buf || depth > 4 || base.kind != XTIROperandKindUse)
        return buf;
    XTIRInsn* d = def[@(base.valueId)];
    while (d.opcode == XTIROpBitcast && d.operands.count == 1 && d.operands[0].kind == XTIROperandKindUse)
        d = def[@(d.operands[0].valueId)];
    if (d.opcode != XTIROpLoad || !d.operands.count || d.operands[0].kind != XTIROperandKindUse)
        return nil;
    XTIRInsn* a = def[@(d.operands[0].valueId)];
    if (a.opcode == XTIROpAddrOf && a.operands.count && a.operands[0].kind == XTIROperandKindSym)
        {
        XTIRSymbol* s = [self.module symbolForId:a.operands[0].symbolId];
        return s.kind == XTIRSymbolKindDataGlobal ? s.name : nil;
        }
    if (a.opcode != XTIROpFieldAddr || a.operands.count < 2 || a.operands[1].kind != XTIROperandKindImmI)
        return nil;
    NSString* obj = [self depBufferOf:a.operands[0] self:selfId ivars:ivars defs:def depth:depth + 1];
    // Named for the message as the field's place: field 1 is the first
    // field the class declares (field 0 is the object's header).
    return obj ? [NSString stringWithFormat:@"%@'s field %lld", obj, (long long)a.operands[1].intValue] : nil;
    }

// The buffer an address is derived from by element addresses and pointer
// casts of any type, or nil. As the port's parRootBufferOf.
- (nullable NSString*)rootBufferOf:(XTIROperand*)base self:(XTIRValueId)selfId ivars:(NSArray<NSString*>*)ivars
                              defs:(NSDictionary<NSNumber*, XTIRInsn*>*)def
    {
    XTIROperand* at = base;
    for (int g = 0; g < 16 && at.kind == XTIROperandKindUse; g++)
        {
        NSString* buf = [self bufferOf:at self:selfId ivars:ivars defs:def];
        if (buf)
            return buf;
        XTIRInsn* d = def[@(at.valueId)];
        if ((d.opcode != XTIROpElementAddr && d.opcode != XTIROpBitcast) || !d.operands.count)
            return nil;
        at = d.operands[0];
        }
    return nil;
    }

// A tensor accessor's element type, from its symbol `__tensor_<T>_<R>$_get`:
// `<T>` (the rank and method cut off). Mirrored in the port.
static NSString* XTTensorElemOf(NSString* sym)
    {
    NSRange d = [sym rangeOfString:@"$"];
    NSString* cls = d.location == NSNotFound ? sym : [sym substringToIndex:d.location];
    NSRange us = [cls rangeOfString:@"_" options:NSBackwardsSearch];
    return us.location == NSNotFound || us.location < 9 ? cls : [cls substringWithRange:NSMakeRange(9, us.location - 9)];
    }

// The captured tensor whose address `base` is (the block object's field k,
// or a pointer loaded from it): its name, or nil. Mirrored in the port.
- (nullable NSString*)tensorOf:(XTIROperand*)base self:(XTIRValueId)selfId ivars:(NSArray<NSString*>*)ivars
                          defs:(NSDictionary<NSNumber*, XTIRInsn*>*)def
    {
    if (base.kind != XTIROperandKindUse)
        return nil;
    XTIRInsn* d = def[@(base.valueId)];
    if (d.opcode == XTIROpLoad && d.operands.count && d.operands[0].kind == XTIROperandKindUse)
        d = def[@(d.operands[0].valueId)];
    if (d.opcode != XTIROpFieldAddr || d.operands.count < 2 || d.operands[0].kind != XTIROperandKindUse ||
        d.operands[0].valueId != selfId || d.operands[1].kind != XTIROperandKindImmI)
        return nil;
    int64_t k = d.operands[1].intValue;
    return (k >= 1 && (NSUInteger)k <= ivars.count) ? ivars[(NSUInteger)k - 1] : nil;
    }

/****************************************************************************\
|* Tensor elements in a block (XTParser+Tensors.m): `t[i, j]` is a call of the
|* tensor class's _get or _set, the tensor's address first and its first
|* index next. Two tensor values may share one storage, so a block writes
|* through one tensor only, and each work item keeps to its own first index:
|* every write's, and every read's of the written tensor, is the one
|* k * i + c with k != 0. The dependence, or nil. Mirrored in the port.
\****************************************************************************/
- (nullable NSString*)tensorDependenceIn:(XTIRFunction*)f
                                      iv:(XTIRValueId)iv
                                    self:(XTIRValueId)selfId
                                   ivars:(NSArray<NSString*>*)ivars
                                    defs:(NSDictionary<NSNumber*, XTIRInsn*>*)def
    {
    NSString* wbuf = nil;
    NSString* wsym = nil;
    int64_t wk = 0, wc = 0;
    // A second written tensor: a slice of the same tensor as the first,
    // split at the same place (`a&b` in freshTensors, parTensorDisjoint).
    NSString* wbuf2 = nil;
    int64_t wk2 = 0, wc2 = 0;
    // Two tensors that cannot share a storage: both fresh locals, or views
    // of two fresh locals (`a|b`).
    BOOL (^distinct)(NSString*, NSString*) = ^BOOL(NSString* x, NSString* y) {
      if (!x || !y)
          return NO;
      if ([self.freshTensors containsObject:x] && [self.freshTensors containsObject:y])
          return YES;
      return [self.freshTensors containsObject:[NSString stringWithFormat:@"%@|%@", x, y]];
    };
    for (int pass = 0; pass < 2; pass++)
        for (XTIRBlock* b in f.blocks)
            for (XTIRInsn* i in b.instructions)
                {
                if (i.opcode != XTIROpCall || i.operands.count < 3 || i.operands[0].kind != XTIROperandKindSym)
                    continue;
                NSString* sn = [self.module symbolForId:i.operands[0].symbolId].name;
                if (![sn hasPrefix:@"__tensor_"] || ![sn hasSuffix:(pass == 0 ? @"$_set" : @"$_get")])
                    continue;
                NSString* buf = [self tensorOf:i.operands[1] self:selfId ivars:ivars defs:def];
                XTParIndex x = [self indexOf:i.operands[2] iv:iv defs:def depth:0];
                if (pass == 0)
                    {
                    if (!buf)
                        return @"writes a tensor it cannot name, which may share a storage with another, so two work items "
                               @"could write one element";
                    if (wbuf && ![buf isEqualToString:wbuf])
                        {
                        BOOL second = wbuf2 ? [buf isEqualToString:wbuf2]
                                            : [self.freshTensors containsObject:[NSString stringWithFormat:@"%@&%@", wbuf, buf]];
                        if (!second)
                            return [NSString stringWithFormat:@"writes the tensors '%@' and '%@', which may share one storage, "
                                                              @"so two work items could write one element; write one tensor in "
                                                              @"a block",
                                                              shownName(wbuf), shownName(buf)];
                        if (!x.affine || x.k == 0)
                            return [NSString stringWithFormat:@"writes the tensor '%@' at a first index that is not k * i + c, "
                                                              @"so two work items could write one element",
                                                              shownName(buf)];
                        if (wbuf2 && (x.k != wk2 || x.c != wc2))
                            return [NSString stringWithFormat:@"writes the tensor '%@' at two first indices, so two work items "
                                                              @"could write one element",
                                                              shownName(buf)];
                        wbuf2 = buf;
                        wk2 = x.k;
                        wc2 = x.c;
                        continue;
                        }
                    if (!x.affine || x.k == 0)
                        return [NSString stringWithFormat:@"writes the tensor '%@' at a first index that is not k * i + c, "
                                                          @"so two work items could write one element",
                                                          shownName(buf)];
                    if (wbuf && (x.k != wk || x.c != wc))
                        return [NSString stringWithFormat:@"writes the tensor '%@' at two first indices, so two work items "
                                                          @"could write one element",
                                                          shownName(buf)];
                    wbuf = buf;
                    wk = x.k;
                    wc = x.c;
                    wsym = XTTensorElemOf(sn);
                    continue;
                    }
                if (!wbuf)
                    continue;
                BOOL at1 = x.affine && x.k == wk && x.c == wc;
                BOOL at2 = wbuf2 && x.affine && x.k == wk2 && x.c == wc2;
                if (buf && ([buf isEqualToString:wbuf] || (wbuf2 && [buf isEqualToString:wbuf2])))
                    {
                    BOOL first = [buf isEqualToString:wbuf];
                    if (first ? !at1 : !at2)
                        return [NSString stringWithFormat:@"reads the tensor '%@' at a first index other than the one it "
                                                          @"writes, so a work item could read an element another one writes",
                                                          shownName(buf)];
                    continue;
                    }
                // A read of another tensor elsewhere than a written row: of
                // any tensor that may share a written one's storage (the same
                // element type, unless the two are distinct).
                if (![XTTensorElemOf(sn) isEqualToString:wsym])
                    continue;
                for (int w = 0; w < 2; w++)
                    {
                    NSString* wb = w == 0 ? wbuf : wbuf2;
                    if (!wb || (w == 0 ? at1 : at2) || distinct(buf, wb))
                        continue;
                    return [NSString stringWithFormat:@"writes the tensor '%@' and reads the tensor '%@' at a different "
                                                      @"row; they may share storage: read '%@' at the same row, or copy "
                                                      @"it first",
                                                      shownName(wb), buf ? shownName(buf) : @"?", buf ? shownName(buf) : @"?"];
                    }
                }
    return nil;
    }

// The work item's index: the phi the loop's guard compares (not simply the
// first phi, which may be a reduction's accumulator). Mirrored in the port.
- (XTIRValueId)inductionVariableOf:(XTIRFunction*)f defs:(NSDictionary<NSNumber*, XTIRInsn*>*)def first:(XTIRValueId)firstPhi
    {
    XTIRValueId iv = firstPhi;
    for (XTIRBlock* b in f.blocks)
        {
        BOOL done = NO;
        for (XTIRInsn* ci in b.instructions)
            {
            if (ci.opcode != XTIROpICmp)
                continue;
            for (XTIROperand* o in ci.operands)
                {
                if (o.kind != XTIROperandKindUse)
                    continue;
                XTIRInsn* dd = def[@(o.valueId)];
                if (dd && dd.opcode == XTIROpPhi)
                    {
                    iv = o.valueId;
                    done = YES;
                    break;
                    }
                }
            if (done)
                break;
            }
        if (done)
            break;
        }
    return iv;
    }

// Each buffer's footprint, for the runtime's header line: the elements work
// item i touches, as `fp=<captured-array>:<k>:<lo>:<hi>` (item i touches
// elements [k*i + lo, k*i + hi)) for a captured array and `gfp=<name>:…` for
// a global, when every access to it is affine in i with the same k. A
// buffer any access indexes from data, or at one element for every item,
// gets no word: the runtime treats it as all of it. A tile of the range can
// then move only its slice of each buffer (par-tiles-and-devices.md step 1).
// The guards as header words, `guard=<offset>:<bytes>:<m>:<d0>:<k>`: the
// captured integer v at <offset> in the block's object (<bytes> wide,
// signed), and the run is parallel only when d = d0 + m*v is 0, or not a
// multiple of k, or |d| >= |k|*n (ParDevice.guardsHold).
- (NSString*)guardWordsIn:(XTIRFunction*)f guards:(nullable NSArray<NSString*>*)guards
    {
    if (!guards.count)
        return @"";
    XTIRType* selfT = f.paramTypes.count ? f.paramTypes[0] : nil;
    XTIRLayout* lay = selfT.kind == XTIRTypeKindPtr ? selfT.pointeeType.layout : nil;
    NSMutableString* words = [NSMutableString string];
    for (NSString* g in guards)
        {
        NSArray<NSString*>* p = [g componentsSeparatedByString:@":"];
        // `guardx=<kw>:<cw>:<offw>:<bytesw>:<mw>:<kr>:<cr>:<offr>:<bytesr>:<mr>`,
        // offset -1 (bytes 0) for a side with no captured integer.
        if ([p[0] isEqualToString:@"x"] && (p.count == 9 || p.count == 13))
            {
            NSString* (^side)(NSString*, NSString*, NSString*, NSString*) =
                ^NSString*(NSString* k, NSString* c, NSString* sl, NSString* m) {
                  NSInteger q = sl.integerValue;
                  if (!lay || q < 0 || (NSUInteger)q >= lay.fieldCount)
                      return [NSString stringWithFormat:@"%@:%@:-1:0:0", k, c];
                  return [NSString stringWithFormat:@"%@:%@:%u:%u:%@", k, c, [lay fieldOffsetAt:(NSUInteger)q],
                                                    [lay fieldTypeAt:(NSUInteger)q].byteWidth, m];
                };
            [words appendFormat:@" guardx=%@:%@", side(p[1], p[2], p[3], p[4]), side(p[5], p[6], p[7], p[8])];
            // A second captured integer a side: offset:bytes:m, after both.
            if (p.count == 13)
                {
                NSString* (^term)(NSString*, NSString*) = ^NSString*(NSString* sl, NSString* m) {
                  NSInteger q = sl.integerValue;
                  if (!lay || q < 0 || (NSUInteger)q >= lay.fieldCount)
                      return @"-1:0:0";
                  return [NSString stringWithFormat:@"%u:%u:%@", [lay fieldOffsetAt:(NSUInteger)q],
                                                    [lay fieldTypeAt:(NSUInteger)q].byteWidth, m];
                };
                [words appendFormat:@":%@:%@", term(p[9], p[10]), term(p[11], p[12])];
                }
            continue;
            }
        // `guardhi=<most items a run may end at>` (#16).
        if ([p[0] isEqualToString:@"r"] && p.count == 2)
            {
            [words appendFormat:@" guardhi=%@", p[1]];
            continue;
            }
        NSInteger slot = p[0].integerValue;
        if (!lay || slot < 0 || (NSUInteger)slot >= lay.fieldCount)
            continue;
        [words appendFormat:@" guard=%u:%u:%@:%@:%@", [lay fieldOffsetAt:(NSUInteger)slot],
                            [lay fieldTypeAt:(NSUInteger)slot].byteWidth, p[1], p[2], p[3]];
        }
    return words;
    }

// The instruction behind op, through width changes; nil for none. As the
// port's parStripExt.
static XTIRInsn* parStripExt(XTIROperand* op, NSDictionary<NSNumber*, XTIRInsn*>* def)
    {
    XTIROperand* at = op;
    for (int g = 0; g < 4; g++)
        {
        if (at.kind != XTIROperandKindUse)
            return nil;
        XTIRInsn* d = def[@(at.valueId)];
        if (!d)
            return nil;
        if ((d.opcode != XTIROpZExt && d.opcode != XTIROpSExt) || d.operands.count == 0)
            return d;
        at = d.operands[0];
        }
    return nil;
    }

// The field of a polynomial that is one captured integer, else -1.
static long long parCapAtom(NSDictionary<NSString*, NSNumber*>* p)
    {
    if (p.count != 1)
        return -1;
    NSString* k = p.allKeys[0];
    if (![k hasPrefix:@"#"] || [p[k] longLongValue] != 1)
        return -1;
    long long v = 0;
    for (NSUInteger j = 1; j < k.length; j++)
        v = v * 10 + ([k characterAtIndex:j] - '0');
    return v;
    }

// fpr=<k>:<woff>:<koff> for captured array buf when its rows are its
// footprint (field the field of K, else -1). As the port's parRowWord.
- (NSString*)rowWordIn:(XTIRFunction*)f buffer:(NSString*)buf ivars:(NSArray<NSString*>*)ivars field:(long long)field
    {
    if (field < 0 || f.paramTypes.count == 0)
        return @"";
    NSUInteger at = [ivars indexOfObject:buf];
    NSUInteger wAt = [ivars indexOfObject:@"par$w"];
    if (at == NSNotFound || at < 2 || wAt == NSNotFound)
        return @"";
    XTIRType* selfT = f.paramTypes[0];
    NSArray<XTIRLayoutField*>* fl = selfT.kind == XTIRTypeKindPtr ? selfT.pointeeType.layout.fields : nil;
    if (!fl || (NSUInteger)field >= fl.count || wAt + 1 >= fl.count)
        return @"";
    return [NSString stringWithFormat:@" fpr=%lu:%u:%u", (unsigned long)(at - 2), fl[wAt + 1].byteOffset, fl[(NSUInteger)field].byteOffset];
    }

// The field of K when op is y * K + k in a 2-D grid, else -1. As the port's
// parRowField.
- (long long)rowFieldOf:(XTIROperand*)op iv:(XTIRValueId)iv self:(XTIRValueId)selfId ivars:(NSArray<NSString*>*)ivars
                   defs:(NSDictionary<NSNumber*, XTIRInsn*>*)def phiBlocks:(NSDictionary<NSNumber*, XTIRBlock*>*)phiBlk
                   head:(XTIRBlock* __strong _Nullable*)head step:(long long*)step
    {
    *head = nil;
    *step = 0;
    if (![ivars containsObject:@"par$w"] || [ivars containsObject:@"par$d"])
        return -1;
    XTIRInsn* d = parStripExt(op, def);
    if (!d || d.opcode != XTIROpAdd || d.operands.count != 2)
        return -1;
    for (NSUInteger s = 0; s < 2; s++)
        {
        XTIRInsn* m = parStripExt(d.operands[s], def);
        if (!m || m.opcode != XTIROpMul || m.operands.count != 2)
            continue;
        for (NSUInteger t = 0; t < 2; t++)
            {
            NSDictionary<NSString*, NSNumber*>* py = [self gridPoly:m.operands[t] iv:iv self:selfId ivars:ivars defs:def depth:0];
            NSDictionary<NSString*, NSNumber*>* pk = [self gridPoly:m.operands[1 - t] iv:iv self:selfId ivars:ivars defs:def depth:0];
            BOOL isY = py && py.count == 1 && ([py[@"y"] longLongValue] == 1 || [py[@"q"] longLongValue] == 1);
            if (!isY || !pk)
                continue;
            long long fld = parCapAtom(pk);
            if (fld < 0)
                continue;
            if ([self counterBelow:d.operands[1 - s] field:fld iv:iv self:selfId ivars:ivars defs:def phiBlocks:phiBlk
                              head:head step:step])
                return fld;
            }
        }
    return -1;
    }

// Whether op is an inner loop's counter from 0, stepped by a positive
// constant, its header's test `op < K` (K captured field fld). As the port's
// parCounterBelow.
- (BOOL)counterBelow:(XTIROperand*)op field:(long long)fld iv:(XTIRValueId)iv self:(XTIRValueId)selfId
               ivars:(NSArray<NSString*>*)ivars defs:(NSDictionary<NSNumber*, XTIRInsn*>*)def
           phiBlocks:(NSDictionary<NSNumber*, XTIRBlock*>*)phiBlk
                head:(XTIRBlock* __strong _Nullable*)head step:(long long*)step
    {
    XTIRInsn* ph = parStripExt(op, def);
    if (!ph || ph.opcode != XTIROpPhi || ph.operands.count != 4 || !ph.result || ph.result.valueId == iv)
        return NO;
    XTIRValueId pv = ph.result.valueId;
    XTIRBlock* H = phiBlk[@(pv)];
    if (!H)
        return NO;
    BOOL zero = NO;
    BOOL stepped = NO;
    long long stepBy = 0;
    for (NSUInteger e = 0; e < 2; e++)
        {
        XTIROperand* ev = ph.operands[e * 2 + 1];
        if (ev.kind == XTIROperandKindImmI)
            {
            zero = zero || ev.intValue == 0;
            continue;
            }
        XTIRInsn* ed = parStripExt(ev, def);
        if (!ed)
            return NO;
        if (ed.opcode == XTIROpConst && ed.operands.count && ed.operands[0].kind == XTIROperandKindImmI)
            {
            zero = zero || ed.operands[0].intValue == 0;
            continue;
            }
        XTIROperand* a0 = ed.operands.count == 2 ? ed.operands[0] : nil;
        XTIROperand* a1 = ed.operands.count == 2 ? ed.operands[1] : nil;
        long long st = 0;
        if (a1.kind == XTIROperandKindImmI)
            st = a1.intValue;
        else if (a1.kind == XTIROperandKindUse)
            {
            XTIRInsn* sd = parStripExt(a1, def);
            if (sd.opcode == XTIROpConst && sd.operands.count && sd.operands[0].kind == XTIROperandKindImmI)
                st = sd.operands[0].intValue;
            }
        if (ed.opcode == XTIROpAdd && a0 && a0.kind == XTIROperandKindUse && a0.valueId == pv && st > 0)
            {
            stepped = YES;
            stepBy = st;
            continue;
            }
        return NO;
        }
    if (!zero || !stepped)
        return NO;
    XTIRInsn* t = H.terminator;
    if (!t || t.opcode != XTIROpCondBranch || t.operands.count < 3 || t.operands[0].kind != XTIROperandKindUse)
        return NO;
    XTIRInsn* g = def[@(t.operands[0].valueId)];
    if (!g || g.opcode != XTIROpICmp || g.operands.count < 2)
        return NO;
    if (g.predicate != XTIRICmpULT && g.predicate != XTIRICmpSLT)
        return NO;
    if (g.operands[0].kind != XTIROperandKindUse || g.operands[0].valueId != pv)
        return NO;
    NSDictionary<NSString*, NSNumber*>* pb = [self gridPoly:g.operands[1] iv:iv self:selfId ivars:ivars defs:def depth:0];
    if (!pb || parCapAtom(pb) != fld)
        return NO;
    *head = H;
    *step = stepBy;
    return YES;
    }

// The blocks of f's loop through H that run once for every pass: those on
// every path from H to the loop's one back edge, when the loop is left only
// from H or from that back edge's block. nil for any other shape. As the
// port's parEveryItemBlocks.
- (nullable NSSet<XTIRBlock*>*)everyItemBlocksIn:(XTIRFunction*)f head:(XTIRBlock*)H
    {
    NSMutableSet<XTIRBlock*>* fwd = [NSMutableSet setWithObject:H];
    NSMutableArray<XTIRBlock*>* work = [NSMutableArray arrayWithObject:H];
    for (NSUInteger w = 0; w < work.count; w++)
        {
        XTIRInsn* t = work[w].terminator;
        for (XTIROperand* o in t.operands)
            if (o.kind == XTIROperandKindBlock && o.blockRef && ![fwd containsObject:o.blockRef])
                {
                [fwd addObject:o.blockRef];
                [work addObject:o.blockRef];
                }
        }
    // The blocks that reach H, among those H reaches: the loop.
    NSMutableSet<XTIRBlock*>* loop = [NSMutableSet setWithObject:H];
    BOOL grew = YES;
    while (grew)
        {
        grew = NO;
        for (XTIRBlock* bb in f.blocks)
            {
            if (![fwd containsObject:bb] || [loop containsObject:bb] || !bb.terminator)
                continue;
            for (XTIROperand* o in bb.terminator.operands)
                if (o.kind == XTIROperandKindBlock && [loop containsObject:o.blockRef])
                    {
                    [loop addObject:bb];
                    grew = YES;
                    break;
                    }
            }
        }
    // One back edge (its block, the latch) and every way out from H or the latch.
    XTIRBlock* latch = nil;
    NSUInteger latches = 0;
    XTIRBlock* exitFrom = nil;
    for (XTIRBlock* bb in f.blocks)
        {
        if (![loop containsObject:bb])
            continue;
        XTIRInsn* t = bb.terminator;
        if (!t || (t.opcode != XTIROpBranch && t.opcode != XTIROpCondBranch))
            return nil;
        for (XTIROperand* o in t.operands)
            {
            if (o.kind != XTIROperandKindBlock)
                continue;
            if (o.blockRef == H)
                {
                if (latch != bb)
                    latches++;
                latch = bb;
                }
            else if (![loop containsObject:o.blockRef])
                {
                if (exitFrom && exitFrom != bb)
                    return nil;
                exitFrom = bb;
                }
            }
        }
    if (latches != 1 || !exitFrom || (exitFrom != H && exitFrom != latch))
        return nil;
    // A block runs for every pass when the latch cannot be reached from H
    // without passing through it.
    NSMutableSet<XTIRBlock*>* once = [NSMutableSet set];
    for (XTIRBlock* cand in f.blocks)
        {
        if (![loop containsObject:cand])
            continue;
        if (cand == H || cand == latch)
            {
            [once addObject:cand];
            continue;
            }
        NSMutableSet<XTIRBlock*>* seen = [NSMutableSet setWithObject:H];
        NSMutableArray<XTIRBlock*>* q = [NSMutableArray arrayWithObject:H];
        BOOL reached = NO;
        for (NSUInteger w = 0; w < q.count && !reached; w++)
            for (XTIROperand* o in q[w].terminator.operands)
                {
                if (reached)
                    break;
                if (o.kind != XTIROperandKindBlock || o.blockRef == cand || o.blockRef == H || ![loop containsObject:o.blockRef]
                    || [seen containsObject:o.blockRef])
                    continue;
                if (o.blockRef == latch)
                    reached = YES;
                [seen addObject:o.blockRef];
                [q addObject:o.blockRef];
                }
        if (!reached)
            [once addObject:cand];
        }
    return once;
    }

// A pointer type's scalar pointee's width; 0 for any other type. As the
// port's parPointeeWidth.
static uint32_t parPointeeWidth(XTIRType* _Nullable t)
    {
    XTIRType* p = t.kind == XTIRTypeKindPtr ? t.pointeeType : nil;
    if (!p || p.kind == XTIRTypeKindVec)
        return 0;
    return XTIRTypeKindByteWidth(p.kind);
    }

// Whether every path from f's entry to b passes through t, and t's one
// predecessor is h: a value h tests is known on t's side of the test in b.
// As the port's parOnlyThrough.
static BOOL parOnlyThrough(XTIRFunction* f, XTIRBlock* t, XTIRBlock* h, XTIRBlock* b)
    {
    if (!f.blocks.count || !b || t == h)
        return NO;
    NSUInteger preds = 0;
    for (XTIRBlock* bb in f.blocks)
        for (XTIROperand* o in bb.terminator.operands)
            if (o.kind == XTIROperandKindBlock && o.blockRef == t)
                {
                if (bb != h)
                    return NO;
                preds++;
                }
    if (preds != 1)
        return NO;
    if (b == t)
        return YES;
    XTIRBlock* entry = f.blocks[0];
    if (entry == t || entry == b)
        return NO;
    NSMutableSet<XTIRBlock*>* seen = [NSMutableSet setWithObject:entry];
    NSMutableArray<XTIRBlock*>* work = [NSMutableArray arrayWithObject:entry];
    for (NSUInteger w = 0; w < work.count; w++)
        for (XTIROperand* o in work[w].terminator.operands)
            {
            if (o.kind != XTIROperandKindBlock || !o.blockRef || o.blockRef == t || [seen containsObject:o.blockRef])
                continue;
            if (o.blockRef == b)
                return NO;
            [seen addObject:o.blockRef];
            [work addObject:o.blockRef];
            }
    return YES;
    }

// The immediate value of op (an immediate or a Const), in *v.
static BOOL parImmOf(XTIROperand* op, NSDictionary<NSNumber*, XTIRInsn*>* def, long long* v)
    {
    if (op.kind == XTIROperandKindImmI)
        {
        *v = op.intValue;
        return YES;
        }
    if (op.kind != XTIROperandKindUse)
        return NO;
    XTIRInsn* d = def[@(op.valueId)];
    // A constant widened (`ZExt` of `Const #256:U16`, as the lowering writes a
    // literal of a narrower type): the same value, where a zero extension keeps
    // a non-negative one (#1445). Mirrored in the port.
    if (d && (d.opcode == XTIROpZExt || d.opcode == XTIROpSExt) && d.operands.count == 1)
        {
        long long w = 0;
        if (!parImmOf(d.operands[0], def, &w) || (d.opcode == XTIROpZExt && w < 0))
            return NO;
        *v = w;
        return YES;
        }
    if (d.opcode != XTIROpConst || !d.operands.count || d.operands[0].kind != XTIROperandKindImmI)
        return NO;
    *v = d.operands[0].intValue;
    return YES;
    }

// The values an inner counting loop's induction phi takes where block `at`
// uses it, in [*lo, *hi]: from a constant, by a positive constant step,
// while below a constant. Its header tests it (pv < bound, `at` reached only
// on the true side) or, rotated, tests the next value at the bottom of the
// one-block body (pv + c < bound, c no less than the step, looping back to
// the phi's own block). As the port's parPhiRange.
static BOOL parPhiRange(XTIRFunction* f, XTIRInsn* phi, NSDictionary<NSNumber*, XTIRInsn*>* def,
                        NSDictionary<NSNumber*, XTIRBlock*>* phiBlk, XTIRBlock* at, long long* lo, long long* hi)
    {
    if (!phi.result)
        return NO;
    XTIRValueId pv = phi.result.valueId;
    XTIRBlock* H = phiBlk[@(pv)];
    if (!H)
        return NO;
    long long start = 0;
    long long step = 0;
    BOOL haveStart = NO;
    for (NSUInteger e = 0; e < 2; e++)
        {
        XTIROperand* ev = phi.operands[e * 2 + 1];
        long long v = 0;
        if (parImmOf(ev, def, &v))
            {
            start = v;
            haveStart = YES;
            continue;
            }
        if (ev.kind != XTIROperandKindUse)
            return NO;
        XTIRInsn* ed = def[@(ev.valueId)];
        if (!ed)
            return NO;
        XTIROperand* a0 = ed.operands.count == 2 ? ed.operands[0] : nil;
        XTIROperand* a1 = ed.operands.count == 2 ? ed.operands[1] : nil;
        long long sv = 0;
        if (ed.opcode == XTIROpAdd && a0 && a0.kind == XTIROperandKindUse && a0.valueId == pv && a1 && parImmOf(a1, def, &sv)
            && sv > 0 && step == 0)
            {
            step = sv;
            continue;
            }
        return NO;
        }
    if (!haveStart || step == 0 || start < 0)
        return NO;
    XTIRInsn* t = H.terminator;
    if (!t || t.opcode != XTIROpCondBranch || t.operands.count < 3 || t.operands[0].kind != XTIROperandKindUse)
        return NO;
    XTIRInsn* g = def[@(t.operands[0].valueId)];
    if (!g || g.opcode != XTIROpICmp || g.operands.count < 2)
        return NO;
    XTIROperand* g0 = g.operands[0];
    XTIROperand* t1 = t.operands[1];
    if (g0.kind != XTIROperandKindUse || t1.kind != XTIROperandKindBlock || !t1.blockRef)
        return NO;
    BOOL rotated = NO;
    if (g0.valueId != pv)
        {
        XTIRInsn* nd = def[@(g0.valueId)];
        long long c = 0;
        if (!nd || nd.opcode != XTIROpAdd || nd.operands.count != 2 || nd.operands[0].kind != XTIROperandKindUse
            || nd.operands[0].valueId != pv || !parImmOf(nd.operands[1], def, &c) || c < step || t1.blockRef != H)
            return NO;
        rotated = YES;
        }
    else if (!parOnlyThrough(f, t1.blockRef, H, at))
        return NO;
    long long bound = 0;
    if (!parImmOf(g.operands[1], def, &bound))
        return NO;
    BOOL lt = g.predicate == XTIRICmpSLT || g.predicate == XTIRICmpULT;
    BOOL le = g.predicate == XTIRICmpSLE || g.predicate == XTIRICmpULE;
    if (!lt && !le)
        return NO;
    *lo = start;
    *hi = le ? bound : bound - 1;
    // A rotated loop runs its body once before its first test.
    if (rotated && *hi < start)
        *hi = start;
    return *hi >= *lo;
    }

// An index term as k * i plus a value in [*lo, *hi], where block `at` uses
// it: a constant, i, an extension or sum or difference of such, a product
// with a constant, or an inner counting loop's induction phi. As the port's
// parRangeIndex.
static BOOL parRangeIndex(XTIRFunction* f, XTIROperand* op, XTIRValueId iv, NSDictionary<NSNumber*, XTIRInsn*>* def,
                          NSDictionary<NSNumber*, XTIRBlock*>* phiBlk, XTIRBlock* at, int depth, long long* k,
                          long long* lo, long long* hi)
    {
    *k = 0;
    if (depth > 16)
        return NO;
    if (op.kind == XTIROperandKindImmI)
        {
        *lo = op.intValue;
        *hi = op.intValue;
        return YES;
        }
    if (op.kind != XTIROperandKindUse)
        return NO;
    if (op.valueId == iv)
        {
        *k = 1;
        *lo = 0;
        *hi = 0;
        return YES;
        }
    XTIRInsn* d = def[@(op.valueId)];
    if (!d || !d.operands.count)
        return NO;
    XTIROperand* o0 = d.operands[0];
    switch (d.opcode)
        {
        case XTIROpConst:
            if (o0.kind != XTIROperandKindImmI)
                return NO;
            *lo = o0.intValue;
            *hi = o0.intValue;
            return YES;
        case XTIROpZExt:
        case XTIROpSExt:
        case XTIROpCopy:
            if (!parRangeIndex(f, o0, iv, def, phiBlk, at, depth + 1, k, lo, hi))
                return NO;
            return d.opcode != XTIROpZExt || (*lo >= 0 && *k == 0);
        case XTIROpAdd:
        case XTIROpSub:
        case XTIROpMul:
            {
            if (d.operands.count != 2)
                return NO;
            long long ak = 0, al = 0, ah = 0, bk = 0, bl = 0, bh = 0;
            if (!parRangeIndex(f, o0, iv, def, phiBlk, at, depth + 1, &ak, &al, &ah)
                || !parRangeIndex(f, d.operands[1], iv, def, phiBlk, at, depth + 1, &bk, &bl, &bh))
                return NO;
            if (d.opcode == XTIROpAdd)
                {
                *k = ak + bk;
                *lo = al + bl;
                *hi = ah + bh;
                return YES;
                }
            if (d.opcode == XTIROpSub)
                {
                *k = ak - bk;
                *lo = al - bh;
                *hi = ah - bl;
                return YES;
                }
            // A product with a constant (one side a single value, no i),
            // none of it overflowing.
            long long m = 0;
            if (bk == 0 && bl == bh && parMulOk(bl, ak) && parMulOk(bl, al) && parMulOk(bl, ah))
                {
                m = bl;
                *k = ak * m;
                *lo = al * m;
                *hi = ah * m;
                }
            else if (ak == 0 && al == ah && parMulOk(al, bk) && parMulOk(al, bl) && parMulOk(al, bh))
                {
                m = al;
                *k = bk * m;
                *lo = bl * m;
                *hi = bh * m;
                }
            else
                return NO;
            if (m < 0)
                {
                long long s = *lo;
                *lo = *hi;
                *hi = s;
                }
            return YES;
            }
        case XTIROpShl:
            {
            // A multiply by a power of two, as the optimiser leaves it.
            long long n = -1;
            if (d.operands.count != 2 || !parImmOf(d.operands[1], def, &n) || n < 0 || n > 30)
                return NO;
            if (!parRangeIndex(f, o0, iv, def, phiBlk, at, depth + 1, k, lo, hi))
                return NO;
            long long m = 1LL << n;
            if (!parMulOk(*k, m) || !parMulOk(*lo, m) || !parMulOk(*hi, m))
                return NO;
            *k = *k * m;
            *lo = *lo * m;
            *hi = *hi * m;
            return YES;
            }
        case XTIROpPhi:
            return d.operands.count == 4 && parPhiRange(f, d, def, phiBlk, at, lo, hi);
        default:
            return NO;
        }
    }

// The guard `vo < bound` (ULT or SLT) that every path into block cur passes
// on its true edge (#1445): each edge into cur is that edge, or comes from a
// block it guards in turn. The same compare on every edge; nil when an edge
// has none (the entry, a loop's back edge past the depth). Mirrored in the
// port.
static XTIRInsn* _Nullable parGuardOf(XTIRFunction* f, XTIRBlock* cur, XTIROperand* vo,
                                      NSDictionary<NSNumber*, XTIRInsn*>* def, int depth)
    {
    if (depth >= 8)
        return nil;
    XTIRInsn* g = nil;
    NSUInteger edges = 0;
    for (XTIRBlock* pb in f.blocks)
        {
        XTIRInsn* t = pb.terminator;
        NSArray<XTIROperand*>* ops = t.operands;
        for (NSUInteger q = 0; q < ops.count; q++)
            {
            XTIROperand* o = ops[q];
            if (o.kind != XTIROperandKindBlock || o.blockRef != cur)
                continue;
            edges++;
            XTIRInsn* e = nil;
            if (q == 1 && t.opcode == XTIROpCondBranch && ops[0].kind == XTIROperandKindUse)
                {
                XTIRInsn* c = def[@(ops[0].valueId)];
                if (c && c.opcode == XTIROpICmp && c.operands.count >= 2
                    && (c.predicate == XTIRICmpULT || c.predicate == XTIRICmpSLT)
                    && c.operands[0].kind == XTIROperandKindUse && c.operands[0].valueId == vo.valueId)
                    e = c;
                }
            if (!e)
                e = parGuardOf(f, pb, vo, def, depth + 1);
            if (!e || (g && g != e))
                return nil;
            g = e;
            }
        }
    return edges ? g : nil;
    }

// The field of the block's object that bounds every access in block bb at
// index vo (#1445): every path into bb passes the true edge of `vo < bound`
// (ULT or SLT), and bound is loaded from that field. The access is the program's
// own guarded one, so no element at or past bound is touched. The field's
// index, or -1. Mirrored in the port.
static int64_t parGuardFieldOf(XTIRFunction* f, XTIRBlock* bb, XTIROperand* vo, XTIRValueId selfId,
                               NSDictionary<NSNumber*, XTIRInsn*>* def)
    {
    if (vo.kind != XTIROperandKindUse)
        return -1;
    XTIRInsn* g = parGuardOf(f, bb, vo, def, 0);
    if (!g)
        return -1;
    XTIROperand* g0 = g.operands[0];
    XTIROperand* g1 = g.operands[1];
    if (g0.kind != XTIROperandKindUse || g0.valueId != vo.valueId || g1.kind != XTIROperandKindUse)
        return -1;
    XTIRInsn* ld = def[@(g1.valueId)];
    if (!ld || ld.opcode != XTIROpLoad || !ld.operands.count || ld.operands[0].kind != XTIROperandKindUse)
        return -1;
    return pwSelfField(def[@(ld.operands[0].valueId)], selfId);
    }

- (NSString*)footprintWordsIn:(XTIRFunction*)f ivarNames:(NSArray<NSString*>*)ivars
    {
    NSMutableDictionary<NSNumber*, XTIRInsn*>* def = [NSMutableDictionary dictionary];
    XTIRValueId firstPhi = 0;
    BOOL haveIV = NO;
    for (XTIRBlock* b in f.blocks)
        {
        for (XTIRInsn* i in b.phiNodes)
            {
            if (!i.result)
                continue;
            def[@(i.result.valueId)] = i;
            if (!haveIV)
                {
                firstPhi = i.result.valueId;
                haveIV = YES;
                }
            }
        for (XTIRInsn* i in b.instructions)
            if (i.result)
                def[@(i.result.valueId)] = i;
        }
    if (!haveIV || f.paramTypes.count == 0)
        return @"";
    XTIRValueId iv = [self inductionVariableOf:f defs:def first:firstPhi];
    XTIRValueId selfId = (XTIRValueId)0;
    // Per buffer: k, the lowest and highest c seen, and whether every access
    // was affine with that k.
    NSMutableArray<NSString*>* order = [NSMutableArray array];
    NSMutableDictionary<NSString*, NSMutableArray<NSNumber*>*>* fp = [NSMutableDictionary dictionary];
    // The field bounding every access to a buffer (fpcap=, #1445), or -1.
    NSMutableDictionary<NSString*, NSNumber*>* capFld = [NSMutableDictionary dictionary];
    // A grid's rows (#776): per buffer, the field of K when every access is
    // y * K + k (k counting over [0, K)), else -1. As the port.
    NSMutableDictionary<NSString*, NSNumber*>* rowFld = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber*, XTIRBlock*>* phiBlk = [NSMutableDictionary dictionary];
    for (XTIRBlock* b in f.blocks)
        for (XTIRInsn* i in b.phiNodes)
            if (i.result)
                phiBlk[@(i.result.valueId)] = b;
    // whole=<k> (#776): accesses that run for every item reach both ends of
    // an array's footprint, so the program touches all of it and a GPU may
    // size the array from it. As the port.
    XTIRBlock* itemHead = phiBlk[@(iv)];
    NSSet<XTIRBlock*>* every = itemHead ? [self everyItemBlocksIn:f head:itemHead] : nil;
    NSMutableDictionary<NSString*, NSNumber*>* onceLo = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString*, NSNumber*>* onceHi = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString*, NSNumber*>* rowWhole = [NSMutableDictionary dictionary];
    // An array of structs the GPU holds as words: its footprint, counted in
    // elements, is that many words an element (#146 follow-up). Per buffer,
    // the words an element, -1 where its accesses disagree. As the port.
    NSMutableDictionary<NSString*, NSNumber*>* perElem = [NSMutableDictionary dictionary];
    for (XTIRBlock* b in f.blocks)
        {
        for (XTIRInsn* i in b.instructions)
            {
            BOOL isStore = (i.opcode == XTIROpStore || i.opcode == XTIROpStoreVolatile);
            BOOL isLoad = (i.opcode == XTIROpLoad || i.opcode == XTIROpLoadVolatile);
            if ((!isStore && !isLoad) || !i.operands.count || i.operands[0].kind != XTIROperandKindUse)
                continue;
            XTIRInsn* ea = def[@(i.operands[0].valueId)];
            // A field (a nested one too) of an element of an array of
            // structs: the element's address, counted in structs.
            long long elWords = 1;
            for (int d = 0; d < 4 && ea.opcode == XTIROpFieldAddr && ea.operands.count >= 1
                            && ea.operands[0].kind == XTIROperandKindUse; d++)
                {
                XTIRInsn* up = def[@(ea.operands[0].valueId)];
                XTIRType* st = up.result.type.kind == XTIRTypeKindPtr ? up.result.type.pointeeType : nil;
                if (up.opcode == XTIROpElementAddr && st.kind == XTIRTypeKindAgg && !st.layout.isArray && XTParWordOf(st))
                    {
                    uint32_t ww = pwWidth(XTParWordOf(st));
                    elWords = ww && st.layout.size % ww == 0 ? (long long)(st.layout.size / ww) : -1;
                    ea = up;
                    break;
                    }
                ea = up;
                }
            if (ea.opcode != XTIROpElementAddr || ea.operands.count < 2 || elWords < 0)
                continue;
            // Element addresses of one type nested (a row of C's a[R][C],
            // then its element; a flattened struct's element, then its
            // field; an element of a pointer to an element): their indices
            // summed, into the array outermost. As the port.
            XTIROperand* baseOp = ea.operands[0];
            NSMutableArray<XTIROperand*>* terms = [NSMutableArray arrayWithObject:ea.operands[1]];
            for (int dd = 0; dd < 4 && baseOp.kind == XTIROperandKindUse; dd++)
                {
                XTIRInsn* inner = def[@(baseOp.valueId)];
                if (inner.opcode != XTIROpElementAddr || inner.operands.count < 2 || !inner.result || !ea.result
                    || ![inner.result.type isEqual:ea.result.type])
                    break;
                [terms addObject:inner.operands[1]];
                baseOp = inner.operands[0];
                }
            // Through pointer casts that keep the element's width (the C
            // path casts its untyped pointers where they are used); through
            // one to another width, the indices count other units.
            XTIROperand* at = baseOp;
            BOOL castOk = YES;
            for (int g = 0; g < 8 && castOk && at.kind == XTIROperandKindUse; g++)
                {
                XTIRInsn* c = def[@(at.valueId)];
                if (c.opcode != XTIROpBitcast)
                    break;
                XTIRInsn* src = c.operands.count == 1 && c.operands[0].kind == XTIROperandKindUse ? def[@(c.operands[0].valueId)] : nil;
                uint32_t wd = parPointeeWidth(c.result.type);
                castOk = src && wd != 0 && wd == parPointeeWidth(src.result.type);
                at = c.operands.count ? c.operands[0] : at;
                }
            if (at.kind == XTIROperandKindUse && def[@(at.valueId)].opcode == XTIROpBitcast)
                castOk = NO;
            NSString* buf = castOk ? [self bufferOf:at self:selfId ivars:ivars defs:def] : nil;
            if (!buf)
                {
                // An element of an array reached some other way (deeper,
                // through an element of another type, or a cast to another
                // width): that array has no footprint.
                NSString* root = [self rootBufferOf:baseOp self:selfId ivars:ivars defs:def];
                if (root && !fp[root])
                    {
                    fp[root] = [NSMutableArray arrayWithObjects:@0, @0, @0, @NO, nil];
                    rowFld[root] = @(-1);
                    rowWhole[root] = @NO;
                    [order addObject:root];
                    }
                else if (root)
                    {
                    fp[root][3] = @NO;
                    rowFld[root] = @(-1);
                    }
                continue;
                }
            XTParIndex x = { NO, 0, 0 };
            long long rlo = 0;
            long long rhi = 0;
            if (terms.count == 1)
                {
                x = [self indexOf:ea.operands[1] iv:iv defs:def depth:0];
                if (!x.affine)
                    x = [self gridIndexOf:ea.operands[1] iv:iv self:selfId ivars:ivars defs:def];
                rlo = x.c;
                rhi = x.c;
                }
            // Else, or where that is not affine: k * i plus terms whose range
            // is known (an inner counting loop's counter).
            if (!x.affine)
                {
                long long rk = 0;
                BOOL ok = YES;
                rlo = 0;
                rhi = 0;
                for (NSUInteger q = 0; q < terms.count && ok; q++)
                    {
                    long long tk = 0, tl = 0, th = 0;
                    ok = parRangeIndex(f, terms[q], iv, def, phiBlk, b, 0, &tk, &tl, &th);
                    rk += tk;
                    rlo += tl;
                    rhi += th;
                    }
                x = (XTParIndex){ ok, rk, rlo };
                }
            if (every && [every containsObject:b] && x.affine && x.k != 0)
                {
                NSString* kk = [NSString stringWithFormat:@"%@:%lld", buf, (long long)x.k];
                if (!onceLo[kk] || rlo < onceLo[kk].longLongValue)
                    onceLo[kk] = @(rlo);
                if (!onceHi[kk] || rhi > onceHi[kk].longLongValue)
                    onceHi[kk] = @(rhi);
                }
            long long rowF = -1;
            XTIRBlock* rowHead = nil;
            long long rowStep = 0;
            if (terms.count == 1 && !x.affine)
                rowF = [self rowFieldOf:ea.operands[1] iv:iv self:selfId ivars:ivars defs:def phiBlocks:phiBlk
                                   head:&rowHead step:&rowStep];
            BOOL rw = rowF >= 0 && every && rowHead && rowStep == 1 && [every containsObject:rowHead];
            // The inner loop's body is one block, the header's true edge,
            // straight back to the header: the access runs every pass.
            if (rw)
                {
                XTIRInsn* ht = rowHead.terminator;
                XTIRInsn* bt = b.terminator;
                rw = ht && ht.opcode == XTIROpCondBranch && ht.operands.count >= 3
                     && ht.operands[1].kind == XTIROperandKindBlock && ht.operands[1].blockRef == b
                     && bt && bt.opcode == XTIROpBranch && bt.operands.count == 1
                     && bt.operands[0].kind == XTIROperandKindBlock && bt.operands[0].blockRef == rowHead;
                }
            if (!rowFld[buf])
                {
                rowFld[buf] = @(rowF);
                rowWhole[buf] = @(rw);
                }
            else
                {
                if (rowFld[buf].longLongValue != rowF)
                    rowFld[buf] = @(-1);
                if (rw)
                    rowWhole[buf] = @YES;
                }
            int64_t gf = terms.count == 1 ? parGuardFieldOf(f, b, ea.operands[1], selfId, def) : -1;
            if (!capFld[buf])
                capFld[buf] = @(gf);
            else if (capFld[buf].longLongValue != gf)
                capFld[buf] = @(-1);
            if (!perElem[buf])
                perElem[buf] = @(elWords);
            else if (perElem[buf].longLongValue != elWords)
                perElem[buf] = @(-1);
            NSMutableArray<NSNumber*>* e = fp[buf];
            if (!e)
                {
                e = [NSMutableArray arrayWithObjects:@(x.k), @(rlo), @(rhi), @(x.affine && x.k != 0), nil];
                fp[buf] = e;
                [order addObject:buf];
                continue;
                }
            if (!x.affine || x.k == 0 || x.k != e[0].longLongValue)
                e[3] = @NO;
            else
                {
                if (rlo < e[1].longLongValue)
                    e[1] = @(rlo);
                if (rhi > e[2].longLongValue)
                    e[2] = @(rhi);
                }
            }
        }
    NSMutableString* words = [NSMutableString string];
    NSMutableString* wholes = [NSMutableString string];
    for (NSString* buf in order)
        {
        NSArray<NSNumber*>* e = fp[buf];
        long long pe = perElem[buf] ? perElem[buf].longLongValue : 1;
        // Accesses that count the array in structs and in words both, or a
        // struct that is not whole words: no footprint.
        if (pe < 0)
            continue;
        if (pe > 1)
            {
            if (!e[3].boolValue)
                continue;
            NSUInteger sat = [ivars indexOfObject:buf];
            if (sat != NSNotFound && sat >= 2)
                [words appendFormat:@" fp=%lu:%lld:%lld:%lld", (unsigned long)(sat - 2), e[0].longLongValue * pe,
                                    e[1].longLongValue * pe, (e[2].longLongValue + 1) * pe];
            continue;
            }
        if (!e[3].boolValue)
            {
            NSString* rw = [self rowWordIn:f buffer:buf ivars:ivars field:rowFld[buf].longLongValue];
            [words appendString:rw];
            if (rw.length && rowWhole[buf].boolValue)
                [wholes appendFormat:@" whole=%lu", (unsigned long)([ivars indexOfObject:buf] - 2)];
            continue;
            }
        NSUInteger at = [ivars indexOfObject:buf];
        NSString* kk = [NSString stringWithFormat:@"%@:%lld", buf, e[0].longLongValue];
        if (at != NSNotFound && at >= 2 && onceLo[kk] && onceHi[kk] && onceLo[kk].longLongValue == e[1].longLongValue
            && onceHi[kk].longLongValue == e[2].longLongValue)
            [wholes appendFormat:@" whole=%lu", (unsigned long)(at - 2)];
        // A captured array is ivar 2 + <index> (after lo and hi); a global
        // is named as the glob= word names it.
        if (at != NSNotFound && at >= 2)
            {
            [words appendFormat:@" fp=%lu:%lld:%lld:%lld", (unsigned long)(at - 2), (long long)e[0].longLongValue,
                                (long long)e[1].longLongValue, (long long)(e[2].longLongValue + 1)];
            // Every access behind `index < bound`, bound a field of the
            // block's object: the footprint ends at bound (#1445).
            XTIRType* selfT = f.paramTypes.count ? f.paramTypes[0] : nil;
            XTIRLayout* clay = selfT.kind == XTIRTypeKindPtr ? selfT.pointeeType.layout : nil;
            long long cf = capFld[buf] ? capFld[buf].longLongValue : -1;
            if (clay && cf >= 0 && (NSUInteger)cf < clay.fieldCount)
                [words appendFormat:@" fpcap=%lu:%u:%u", (unsigned long)(at - 2), [clay fieldOffsetAt:(NSUInteger)cf],
                                    [clay fieldTypeAt:(NSUInteger)cf].byteWidth];
            }
        else if (at == NSNotFound)
            [words appendFormat:@" gfp=%@:%lld:%lld:%lld", buf, (long long)e[0].longLongValue,
                                (long long)e[1].longLongValue, (long long)(e[2].longLongValue + 1)];
        }
    [words appendString:wholes];
    return words;
    }

// The block's per-item cost, for par-auto's static classifier
// (par-auto-parallelisation.md): `ops=<n>` the compute-op count and `loop`
// when the body has an inner loop (a branch back to an earlier block). The
// runtime has bytes-per-item from the footprints, so intensity is ops/byte; a
// `loop` makes the item compute-heavy whatever the straight-line count. Mirrors
// the port's parCostWords exactly — the same IR and the same op set.
static BOOL parIsComputeOp(XTIROpcode op)
    {
    switch (op)
        {
        case XTIROpAdd: case XTIROpSub: case XTIROpMul: case XTIROpUDiv:
        case XTIROpSDiv: case XTIROpURem: case XTIROpSRem: case XTIROpShl:
        case XTIROpLShr: case XTIROpAShr: case XTIROpAnd: case XTIROpOr:
        case XTIROpXor: case XTIROpNeg: case XTIROpNot: case XTIROpFAdd:
        case XTIROpFSub: case XTIROpFMul: case XTIROpFDiv: case XTIROpFNeg:
        case XTIROpFSqrt: case XTIROpICmp: case XTIROpFCmp: case XTIROpSelect:
        case XTIROpSIToFp: case XTIROpUIToFp: case XTIROpFpToSI: case XTIROpFpToUI:
        case XTIROpFpExt: case XTIROpFpTrunc:
            return YES;
        default:
            return NO;
        }
    }
// The cost of f and of every function of the program it calls, once each
// (a kernel inlines its helpers, so their work is the item's work): ops
// summed, and `loop` when f has a nested loop (its outer parallel loop is
// one back edge, so a second is a nested one) or any helper has a loop at
// all (a helper has no outer loop of its own). A block whose work sat in a
// called helper counted as a few ops and no loop, and auto kept it off a
// discrete GPU as bandwidth-bound (par_pin_free). Intrinsics and runtime
// calls add nothing. Mirrors the port's parCostOf.
- (void)costOf:(XTIRFunction*)f
       visited:(NSMutableSet<NSString*>*)visited
           ops:(long long*)ops
          loop:(BOOL*)loop
           top:(BOOL)top
    {
    [visited addObject:f.name];
    long long backEdges = 0;
    NSArray<XTIRBlock*>* blocks = f.blocks;
    for (NSUInteger b = 0; b < blocks.count; b++)
        {
        XTIRBlock* bb = blocks[b];
        for (XTIRInsn* i in bb.instructions)
            {
            if (parIsComputeOp(i.opcode))
                (*ops)++;
            if ((i.opcode == XTIROpCall || i.opcode == XTIROpCallBanked || i.opcode == XTIROpCallCloaked) &&
                i.operands.count > 0 && i.operands[0].kind == XTIROperandKindSym)
                {
                XTIRSymbol* sym = [self.module symbolForId:i.operands[0].symbolId];
                XTIRFunction* callee = sym.name ? self.fnByName[sym.name] : nil;
                // A small float's conversion (FloatPack.xc) is a few
                // instructions in a kernel, whatever its routine's loops: it
                // counts as the call alone, as a maths function does.
                if (callee && ![visited containsObject:sym.name] && ![sym.name hasPrefix:@"_xt_fpk_"])
                    [self costOf:callee visited:visited ops:ops loop:loop top:NO];
                }
            }
        XTIRInsn* t = bb.terminator;
        if (t)
            for (XTIROperand* o in t.operands)
                {
                if (o.kind != XTIROperandKindBlock)
                    continue;
                for (NSUInteger j = 0; j < blocks.count; j++)
                    if (blocks[j] == o.blockRef && j <= b)
                        backEdges++;
                }
        }
    if (backEdges >= (top ? 2 : 1))
        *loop = YES;
    }

// ` merge=<n>,…` (or nothing; n counts the red= words from 0): the
// reductions a node may fold before
// the coordinator does, because the order cannot change the bits — integer
// + * & | ^, min and max always; float + and * only under :goal(speed);
// float min and max always. In field order. The coordinator folds every
// tile's partial itself today; the word is there for a daemon that merges.
- (NSString*)mergeWordsIn:(XTIRFunction*)f redOps:(nullable NSDictionary<NSNumber*, NSString*>*)redOps fast:(BOOL)fast
    {
    XTIRType* selfT = f.paramTypes.count ? f.paramTypes[0] : nil;
    XTIRLayout* lay = selfT.kind == XTIRTypeKindPtr ? selfT.pointeeType.layout : nil;
    if (!lay || redOps.count == 0)
        return @"";
    NSMutableArray<NSString*>* ok = [NSMutableArray array];
    NSUInteger ord = 0;
    for (NSNumber* k in [redOps.allKeys sortedArrayUsingSelector:@selector(compare:)])
        {
        if (k.unsignedIntegerValue >= lay.fieldCount)
            continue;
        NSUInteger at = ord++;
        XTIRType* t = lay.fields[k.unsignedIntegerValue].type;
        BOOL isFloat = t.kind == XTIRTypeKindF32 || t.kind == XTIRTypeKindF64;
        NSString* op = redOps[k];
        BOOL m = [op isEqualToString:@"min"] || [op isEqualToString:@"max"];
        if (!isFloat)
            m = m || [op isEqualToString:@"+"] || [op isEqualToString:@"*"] || [op isEqualToString:@"&"] ||
                [op isEqualToString:@"|"] || [op isEqualToString:@"^"];
        else if (fast)
            m = m || [op isEqualToString:@"+"] || [op isEqualToString:@"*"];
        if (m)
            [ok addObject:[NSString stringWithFormat:@"%lu", (unsigned long)at]];
        }
    return ok.count ? [@" merge=" stringByAppendingString:[ok componentsJoinedByString:@","]] : @"";
    }

- (NSString*)costWordsIn:(XTIRFunction*)f
    {
    long long ops = 0;
    BOOL loop = NO;
    [self costOf:f visited:[NSMutableSet set] ops:&ops loop:&loop top:YES];
    NSMutableString* w = [NSMutableString stringWithFormat:@" ops=%lld", ops];
    if (loop)
        [w appendString:@" loop"];
    return w;
    }

// Whether block b's terminator can go to t.
static BOOL parBranchesTo(XTIRBlock* b, XTIRBlock* t)
    {
    for (XTIROperand* o in b.terminator.operands)
        if (o.kind == XTIROperandKindBlock && o.blockRef == t)
            return YES;
    return NO;
    }

// Whether target is reached from start by a path that does not enter avoid
// (start itself counts; a start that is avoid reaches nothing).
static BOOL parReachesAvoiding(XTIRBlock* start, XTIRBlock* avoid, XTIRBlock* target)
    {
    if (start == avoid || target == avoid)
        return NO;
    NSMutableArray<XTIRBlock*>* work = [NSMutableArray arrayWithObject:start];
    NSHashTable<XTIRBlock*>* seen = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    [seen addObject:start];
    for (NSUInteger w = 0; w < work.count; w++)
        {
        XTIRBlock* b = work[w];
        if (b == target)
            return YES;
        for (XTIROperand* o in b.terminator.operands)
            {
            if (o.kind != XTIROperandKindBlock || !o.blockRef || o.blockRef == avoid || [seen containsObject:o.blockRef])
                continue;
            [seen addObject:o.blockRef];
            [work addObject:o.blockRef];
            }
        }
    return NO;
    }

// A constant, through width changes (xc writes 1 as a byte, widened).
static BOOL parImmExt(XTIROperand* op, NSDictionary<NSNumber*, XTIRInsn*>* def, long long* v)
    {
    if (parImmOf(op, def, v))
        return YES;
    XTIRInsn* d = parStripExt(op, def);
    if (!d || d.opcode != XTIROpConst || !d.operands.count || d.operands[0].kind != XTIROperandKindImmI)
        return NO;
    *v = d.operands[0].intValue;
    return YES;
    }

// Whether op is v, through width changes and copies.
static BOOL parIsValue(XTIROperand* op, XTIRValueId v, NSDictionary<NSNumber*, XTIRInsn*>* def)
    {
    XTIROperand* o = op;
    for (int g = 0; g < 4; g++)
        {
        if (o.kind != XTIROperandKindUse)
            return NO;
        if (o.valueId == v)
            return YES;
        XTIRInsn* d = def[@(o.valueId)];
        if (!d || !(d.opcode == XTIROpZExt || d.opcode == XTIROpSExt || d.opcode == XTIROpCopy) || !d.operands.count)
            return NO;
        o = d.operands[0];
        }
    return NO;
    }

// Whether op is an inner loop's counter in [0, K) wherever block at uses it
// (#16): a phi of its loop's header, from a constant no less than 0, stepped
// by a positive constant, the header's test `phi < B` with B a constant no
// more than K, or the item itself; at reached only through the test's true
// edge. -1 when not; 0 for a constant B; K + 1 for B the item, the most a
// run's end may be. As the port's parRowCounter.
- (long long)rowCounter:(XTIROperand*)op iv:(XTIRValueId)iv in:(XTIRFunction*)f
                   defs:(NSDictionary<NSNumber*, XTIRInsn*>*)def phiBlocks:(NSDictionary<NSNumber*, XTIRBlock*>*)phiBlk
                     at:(XTIRBlock*)at row:(long long)K
    {
    XTIRInsn* ph = parStripExt(op, def);
    if (!ph || ph.opcode != XTIROpPhi || ph.operands.count != 4 || !ph.result || ph.result.valueId == iv)
        return -1;
    XTIRValueId pv = ph.result.valueId;
    XTIRBlock* H = phiBlk[@(pv)];
    if (!H)
        return -1;
    BOOL started = NO;
    BOOL stepped = NO;
    for (NSUInteger e = 0; e < 2; e++)
        {
        XTIROperand* ev = ph.operands[e * 2 + 1];
        long long sv = 0;
        if (parImmOf(ev, def, &sv))
            {
            if (sv < 0)
                return -1;
            started = YES;
            continue;
            }
        XTIRInsn* ed = parStripExt(ev, def);
        if (ed && ed.opcode == XTIROpConst && ed.operands.count && ed.operands[0].kind == XTIROperandKindImmI)
            {
            if (ed.operands[0].intValue < 0)
                return -1;
            started = YES;
            continue;
            }
        long long st = 0;
        if (ed && ed.opcode == XTIROpAdd && ed.operands.count == 2 && ed.operands[0].kind == XTIROperandKindUse
            && ed.operands[0].valueId == pv && parImmExt(ed.operands[1], def, &st) && st > 0)
            {
            stepped = YES;
            continue;
            }
        return -1;
        }
    if (!started || !stepped)
        return -1;
    XTIRInsn* t = H.terminator;
    if (!t || t.opcode != XTIROpCondBranch || t.operands.count < 3)
        return -1;
    XTIROperand* c0 = t.operands[0];
    XTIROperand* tOp = t.operands[1];
    XTIROperand* fOp = t.operands[2];
    if (c0.kind != XTIROperandKindUse || tOp.kind != XTIROperandKindBlock || fOp.kind != XTIROperandKindBlock)
        return -1;
    XTIRInsn* g = def[@(c0.valueId)];
    if (!g || g.opcode != XTIROpICmp || g.operands.count < 2)
        return -1;
    if (g.predicate != XTIRICmpULT && g.predicate != XTIRICmpSLT)
        return -1;
    if (g.operands[0].kind != XTIROperandKindUse || g.operands[0].valueId != pv)
        return -1;
    XTIROperand* bo = g.operands[1];
    long long res = -1;
    long long bc = 0;
    if (parImmOf(bo, def, &bc))
        {
        if (bc > K)
            return -1;
        res = 0;
        }
    else if (bo.kind == XTIROperandKindUse && bo.valueId == iv)
        res = K + 1;
    else
        {
        XTIRInsn* bd = parStripExt(bo, def);
        if (bd && bd.opcode == XTIROpConst && bd.operands.count && bd.operands[0].kind == XTIROperandKindImmI)
            {
            if (bd.operands[0].intValue > K)
                return -1;
            res = 0;
            }
        else if (parIsValue(bo, iv, def))
            res = K + 1;
        else
            return -1;
        }
    XTIRBlock* T = tOp.blockRef;
    XTIRBlock* F = fOp.blockRef;
    if (!T || !F || T == H || F == T)
        return -1;
    for (XTIRBlock* bb in f.blocks)
        if (bb != H && parBranchesTo(bb, T))
            return -1;
    if (parReachesAvoiding(f.blocks[0], T, at) || parReachesAvoiding(F, T, at))
        return -1;
    return res;
    }

// Rows (#16): whether op indexes K * i + j, j an inner counter in [0, K)
// wherever block at uses it. K (above 0), else 0; *needHi as the port's
// parRowStripe.
- (long long)rowStripe:(XTIROperand*)op iv:(XTIRValueId)iv in:(XTIRFunction*)f
                  defs:(NSDictionary<NSNumber*, XTIRInsn*>*)def phiBlocks:(NSDictionary<NSNumber*, XTIRBlock*>*)phiBlk
                    at:(XTIRBlock*)at needHi:(long long*)needHi
    {
    *needHi = 0;
    XTIRInsn* d = parStripExt(op, def);
    if (!d || d.opcode != XTIROpAdd || d.operands.count != 2)
        return 0;
    for (NSUInteger s = 0; s < 2; s++)
        {
        XTParIndex b = [self indexOf:d.operands[s] iv:iv defs:def depth:0];
        if (!b.affine || b.k <= 0 || b.c != 0)
            continue;
        long long hiMax = [self rowCounter:d.operands[1 - s] iv:iv in:f defs:def phiBlocks:phiBlk at:at row:b.k];
        if (hiMax < 0)
            continue;
        *needHi = hiMax;
        return b.k;
        }
    return 0;
    }

// The buffers of a one-dimensional block every access of which stays in the
// item's own row (#16), buffer -> K, and the guardhi= the rows need, into
// guards. As the port's parRowBuffers.
- (NSDictionary<NSString*, NSNumber*>*)rowBuffersIn:(XTIRFunction*)f iv:(XTIRValueId)iv self:(XTIRValueId)selfId
                                              ivars:(NSArray<NSString*>*)ivars defs:(NSDictionary<NSNumber*, XTIRInsn*>*)def
                                            arrBufs:(NSSet<NSString*>*)arrBufs guards:(nullable NSMutableArray<NSString*>*)guards
    {
    NSMutableDictionary<NSString*, NSNumber*>* rows = [NSMutableDictionary dictionary];
    if ([ivars containsObject:@"par$w"] || [ivars containsObject:@"par$d"])
        return rows;
    NSMutableDictionary<NSNumber*, XTIRBlock*>* phiBlk = [NSMutableDictionary dictionary];
    for (XTIRBlock* b in f.blocks)
        for (XTIRInsn* ph in b.phiNodes)
            if (ph.result)
                phiBlk[@(ph.result.valueId)] = b;
    NSMutableDictionary<NSString*, NSNumber*>* kOf = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString*, NSNumber*>* hiOf = [NSMutableDictionary dictionary];
    NSMutableSet<NSString*>* striped = [NSMutableSet set];
    NSMutableArray<NSString*>* order = [NSMutableArray array];
    for (XTIRBlock* b in f.blocks)
        for (XTIRInsn* i in b.instructions)
            {
            BOOL acc = i.opcode == XTIROpStore || i.opcode == XTIROpStoreVolatile || i.opcode == XTIROpLoad
                       || i.opcode == XTIROpLoadVolatile;
            if (!acc || !i.operands.count || i.operands[0].kind != XTIROperandKindUse)
                continue;
            XTIRInsn* ea = def[@(i.operands[0].valueId)];
            if (ea.opcode != XTIROpElementAddr || ea.operands.count < 2)
                continue;
            NSString* buf = [self bufferOf:ea.operands[0] self:selfId ivars:ivars defs:def];
            if (!buf || [arrBufs containsObject:buf])
                continue;
            NSNumber* had = kOf[buf];
            if (had && had.longLongValue == 0)
                continue;
            long long k = 0;
            long long hi = 0;
            BOOL stripe = NO;
            if (!XTIRF4ElementIndex(ea))
                {
                XTIROperand* idx = ea.operands[1];
                k = [self rowStripe:idx iv:iv in:f defs:def phiBlocks:phiBlk at:b needHi:&hi];
                stripe = k > 0;
                if (!stripe)
                    {
                    XTParIndex px = [self indexOf:idx iv:iv defs:def depth:0];
                    if (px.affine && px.k > 0 && px.c >= 0 && px.c < px.k)
                        k = px.k;
                    }
                }
            if (!had)
                [order addObject:buf];
            if (k <= 0 || (had && had.longLongValue != k))
                {
                kOf[buf] = @0;
                continue;
                }
            kOf[buf] = @(k);
            if (stripe)
                [striped addObject:buf];
            if (hi > 0 && (!hiOf[buf] || hi < hiOf[buf].longLongValue))
                hiOf[buf] = @(hi);
            }
    if (!striped.count)
        return rows;
    long long runHi = 0;
    for (NSString* buf in order)
        {
        long long k = kOf[buf].longLongValue;
        if (k <= 0 || ![striped containsObject:buf])
            continue;
        NSNumber* h = hiOf[buf];
        if (h)
            {
            if (!guards)
                continue;
            if (runHi == 0 || h.longLongValue < runHi)
                runHi = h.longLongValue;
            }
        rows[buf] = @(k);
        }
    if (runHi > 0)
        {
        NSString* g = [NSString stringWithFormat:@"r:%lld", runHi];
        NSUInteger at = [guards indexOfObjectPassingTest:^BOOL(NSString* s, NSUInteger idx, BOOL* stop) {
          return [s hasPrefix:@"r:"];
        }];
        if (at == NSNotFound)
            [guards addObject:g];
        else
            guards[at] = g;
        }
    return rows;
    }

// §4: a read of a buffer the block also writes must be at the element this
// work item writes. `b[i] = b[i - 1] + …` reads another item's result: that
// is a scan, not a par. Returns the complaint, or nil.
- (nullable NSString*)dependenceIn:(XTIRFunction*)f
                          ivarNames:(NSArray<NSString*>*)ivars
                            scatter:(NSString* _Nullable* _Nonnull)scatter
    {
    return [self dependenceIn:f ivarNames:ivars scatter:scatter guards:nil];
    }

// The same, collecting into `guards` the pairs the run can settle (a captured
// integer in the offset, parGuardFor) rather than calling them dependent; a
// nil `guards` keeps the plain test.
- (nullable NSString*)dependenceIn:(XTIRFunction*)f
                          ivarNames:(NSArray<NSString*>*)ivars
                            scatter:(NSString* _Nullable* _Nonnull)scatter
                             guards:(nullable NSMutableArray<NSString*>*)guards
    {
    gParF4Pair = -1;
    NSMutableDictionary<NSNumber*, XTIRInsn*>* def = [NSMutableDictionary dictionary];
    XTIRValueId firstPhi = 0;
    BOOL haveIV = NO;
    for (XTIRBlock* b in f.blocks)
        {
        for (XTIRInsn* i in b.phiNodes)
            {
            if (!i.result)
                continue;
            def[@(i.result.valueId)] = i;
            if (!haveIV)
                {
                firstPhi = i.result.valueId;
                haveIV = YES;
                }
            }
        for (XTIRInsn* i in b.instructions)
            if (i.result)
                def[@(i.result.valueId)] = i;
        }
    if (!haveIV || f.paramTypes.count == 0)
        {
        // No induction variable to place its writes by (under -g the loop's
        // counter lives in a slot): a block writing an f4 array runs on one
        // thread (pairs=2), since its chunks could not be cut safely.
        for (XTIRBlock* b in f.blocks)
            for (XTIRInsn* i in b.instructions)
                if ((i.opcode == XTIROpStore || i.opcode == XTIROpStoreVolatile) && i.operands.count &&
                    i.operands[0].kind == XTIROperandKindUse)
                    {
                    XTIRInsn* ea = def[@(i.operands[0].valueId)];
                    if (ea.opcode == XTIROpElementAddr && XTIRF4ElementIndex(ea))
                        gParF4Pair = 2;
                    }
        return nil;
        }
    // The induction variable is the phi the loop's GUARD compares, not only
    // the first phi: a reduction's accumulator is a phi too, and a block with
    // reductions lists one of those first, so "the first phi" reads an
    // accumulator and every array the loop indexes looks data-indexed. An ICmp
    // taking a phi is the guard (or a min/max test, but the guard comes first
    // in block order); its phi operand is the iv. Mirrored in the port.
    XTIRValueId iv = [self inductionVariableOf:f defs:def first:firstPhi];
    XTIRValueId selfId = (XTIRValueId)0; // parameter n is value n; self is the first
    NSString* tensorWhy = [self tensorDependenceIn:f iv:iv self:selfId ivars:ivars defs:def];
    if (tensorWhy)
        return tensorWhy;
    // An array reduction's array: each chunk updates its own copy, so its
    // accesses meet no other item's (readGridWords: read the fields).
    NSMutableSet<NSString*>* arrBufs = [NSMutableSet set];
    for (NSUInteger k = 1; k <= ivars.count; k++)
        if ([gParArrFields containsIndex:k])
            [arrBufs addObject:ivars[k - 1]];
    NSMutableDictionary<NSString*, NSMutableArray<NSValue*>*>* writes = [NSMutableDictionary dictionary];
    NSMutableArray<NSArray*>* reads = [NSMutableArray array]; // [buffer, NSValue(index)]
    // f4 arrays: their elements are tested, not their bytes; a write the
    // chunks cannot keep apart (two to a byte) is a dependence.
    NSString* f4Why = nil;
    NSDictionary<NSString*, NSNumber*>* rowsOf = [self rowBuffersIn:f iv:iv self:selfId ivars:ivars defs:def
                                                            arrBufs:arrBufs guards:guards];
    // One row length for every row buffer: the kernel may walk the rows'
    // elements instead (gridRewrite:, #16). As the port.
    {
        int64_t oneK = 0;
        for (NSString* rb in rowsOf.allKeys)
            {
            int64_t k = rowsOf[rb].longLongValue;
            oneK = (oneK == 0 || oneK == k) ? k : -1;
            }
        if (oneK > 0 && f.name.length > 4)
            gParRowsK[[f.name substringToIndex:f.name.length - 4]] = @(oneK);
    }
    for (XTIRBlock* b in f.blocks)
        {
        for (XTIRInsn* i in b.instructions)
            {
            BOOL isStore = (i.opcode == XTIROpStore || i.opcode == XTIROpStoreVolatile);
            BOOL isLoad = (i.opcode == XTIROpLoad || i.opcode == XTIROpLoadVolatile);
            // A call to an own-index writer (#1774), in a loop the compiler
            // lifted by itself: for each pointer argument it writes through at
            // the element its index argument names, a write and a read of that
            // element, checked as the block's own would be. Mirrored in the port.
            NSArray<NSNumber*>* sum = nil;
            if (gParDepAuto && XTIROpcodeCallsOut(i.opcode))
                {
                sum = [self ownIdxCall:i in:f self:selfId ivars:ivars defs:def arrBufs:arrBufs rows:rowsOf scatter:scatter];
                if (!sum)
                    continue;
                }
            else if ((!isStore && !isLoad) || !i.operands.count)
                continue;
            NSUInteger nAcc = sum ? sum.count : 1;
            for (NSUInteger ai = 0; ai < nAcc; ai++)
                {
                XTIROperand* baseOp = nil;
                XTIROperand* rawIdx = nil;
                XTIRInsn* ea = nil;
                if (sum)
                    {
                    // The pairs (p, k), flat: a write at an even ai, a read at
                    // the odd one after it.
                    NSUInteger pk = ai - ai % 2;
                    isStore = ai % 2 == 0;
                    baseOp = i.operands[sum[pk].unsignedIntegerValue + 1];
                    rawIdx = i.operands[sum[pk + 1].unsignedIntegerValue + 1];
                    }
                else
                    {
                    if (i.operands[0].kind != XTIROperandKindUse)
                        continue;
                    ea = def[@(i.operands[0].valueId)];
                    if (ea.opcode != XTIROpElementAddr || ea.operands.count < 2)
                        continue;
                    baseOp = ea.operands[0];
                    rawIdx = ea.operands[1];
                    }
                NSString* buf = [self depBufferOf:baseOp self:selfId ivars:ivars defs:def depth:0];
                if (!buf || [arrBufs containsObject:buf])
                    continue;
                XTIRValue* f4i = ea ? XTIRF4ElementIndex(ea) : nil;
                XTIROperand* idxOp = f4i ? [XTIROperand useWithValueId:f4i.valueId] : rawIdx;
                XTParIndex x = [self indexOf:idxOp iv:iv defs:def depth:0];
                if (!x.affine)
                    x = [self gridIndexOf:idxOp iv:iv self:selfId ivars:ivars defs:def];
                // A buffer every access of which stays in the item's row of K
                // elements (#16): each access counts as the row's start.
                NSNumber* rowK = f4i ? nil : rowsOf[buf];
                if (rowK)
                    x = (XTParIndex){ YES, rowK.longLongValue, 0 };
                // An f4 write: two elements share each byte, so the chunks must
                // start on one parity of k * i + c (k odd); one every item writes
                // (k 0) or an index from data cannot be kept apart.
                if (f4i && isStore && !f4Why)
                    {
                    if (!x.affine || x.k == 0)
                        f4Why = [NSString stringWithFormat:@"writes the f4 array '%@' at an index that is not k * i + c, "
                                                           @"so two work items could write the two halves of one byte",
                                                           shownName(buf)];
                    else if (x.k % 2 != 0)
                        {
                        NSInteger p = (NSInteger)(((x.c % 2) + 2) % 2);
                        if (gParF4Pair >= 0 && gParF4Pair != p)
                            f4Why = @"writes f4 arrays at offsets of both parities (as a[i] and a[i + 1]), so no split of "
                                    @"its items keeps each byte on one thread";
                        gParF4Pair = p;
                        }
                    }
                NSValue* xv = [NSValue valueWithBytes:&x objCType:@encode(XTParIndex)];
                XTParSym sx = { NO, 0, 0, -1, 0 };
                if (guards)
                    sx = x.affine ? (XTParSym){ YES, x.k, x.c, -1, 0 }
                                  : [self symIndexOf:idxOp iv:iv self:selfId defs:def depth:0];
                // …and in a grid, the point's flat index plus captured integers.
                if (guards && !sx.affine)
                    sx = [self gridSymIndexOf:idxOp iv:iv self:selfId ivars:ivars defs:def];
                NSValue* sv = [NSValue valueWithBytes:&sx objCType:@encode(XTParSym)];
                // A symbolic write with stride k != 0 is no scatter: items write
                // distinct elements, and the guard settles it against the reads.
                BOOL symStrided = sx.affine && sx.k != 0;
                // §4: a write the shapes above do not cover (a scatter, or every
                // item writing one element) is legal but unprovable: a warning,
                // the first one per block.
                if (isStore && !*scatter && !symStrided && (!x.affine || x.k == 0))
                    *scatter = x.affine
                                   ? [NSString stringWithFormat:@"'%@%@' from every work item", shownName(buf), shownIndex(x)]
                                   : [NSString stringWithFormat:@"'%@' at an index computed from data", shownName(buf)];
                if (isStore)
                    {
                    if (!writes[buf])
                        writes[buf] = [NSMutableArray array];
                    [writes[buf] addObject:@[ xv, sv ]];
                    }
                else
                    [reads addObject:@[ buf, xv, sv ]];
                }
            }
        }
    if (f4Why)
        return f4Why;
    for (NSArray* r in reads)
        {
        NSArray<NSArray*>* ws = writes[r[0]];
        if (!ws.count)
            continue;
        XTParIndex rx;
        [(NSValue*)r[1] getValue:&rx];
        XTParSym rs;
        [(NSValue*)r[2] getValue:&rs];
        XTParIndex wx = { NO, 0, 0 };
        BOOL dependent = NO;
        for (NSArray* wp in ws)
            {
            [(NSValue*)wp[0] getValue:&wx];
            if (!parDependent(rx, wx))
                continue;
            XTParSym wsx;
            [(NSValue*)wp[1] getValue:&wsx];
            // The same captured integers on both sides: they differ by a
            // constant, which the plain test settles (a[i + off] read and
            // written by the same item meets no other).
            if (guards && rs.affine && wsx.affine && parSameTerms(rs, wsx)
                && !parDependent((XTParIndex){ YES, rs.k, rs.c }, (XTParIndex){ YES, wsx.k, wsx.c }))
                continue;
            NSString* g = nil;
            if (guards && (parGuardFor(rs, wsx, &g) || parIntervalGuardFor(rs, wsx, &g)))
                {
                if (![guards containsObject:g])
                    [guards addObject:g];
                continue;
                }
            dependent = YES;
            }
        if (!dependent)
            continue;
        [(NSValue*)ws[0][0] getValue:&wx];
        NSString* name = shownName(r[0]);
        return [NSString stringWithFormat:@"reads %@%@ while writing %@%@, so an item would read another "
                                          @"item's result; that is a scan, not a par",
                                          name, shownIndex(rx), name, shownIndex(wx)];
        }
    return nil;
    }

// The pairs (p, k), flat, by which the call `ci` writes and reads its pointer
// argument p at the element its index argument k names (#1774), when the
// callee is an own-index writer, of the program or of a library, and each
// such argument is a buffer this check can place: the buffer itself, of the
// callee's own pointer type. Else nil. A writer whose buffer cannot be
// placed, or a function of the program that is no such writer and is passed a
// buffer of numbers, makes the block a scatter, so a lifted loop stays a
// loop. As the port's parOwnIdxCall.
- (nullable NSArray<NSNumber*>*)ownIdxCall:(XTIRInsn*)ci
                                         in:(XTIRFunction*)f
                                       self:(XTIRValueId)selfId
                                      ivars:(NSArray<NSString*>*)ivars
                                       defs:(NSDictionary<NSNumber*, XTIRInsn*>*)def
                                    arrBufs:(NSSet<NSString*>*)arrBufs
                                       rows:(NSDictionary<NSString*, NSNumber*>*)rowsOf
                                    scatter:(NSString* _Nullable* _Nonnull)scatter
    {
    if ((ci.opcode != XTIROpCall && ci.opcode != XTIROpCallBanked && ci.opcode != XTIROpCallCloaked) || ci.operands.count < 2)
        return nil;
    XTIROperand* c = ci.operands[0];
    if (c.kind != XTIROperandKindSym)
        return nil;
    NSString* name = [self.module symbolForId:c.symbolId].name;
    if (!name)
        return nil;
    NSUInteger nArgs = ci.operands.count - 2; // less the callee and the memory
    XTIRFunction* g = gParFns[name];
    NSArray<NSNumber*>* sum = nil;
    if (g)
        sum = parOwnIdx(self.module, name);
    else if (gOwnIdxImports && gOwnIdxSums && gOwnIdxImports[name])
        sum = gOwnIdxSums[name];
    if (!sum)
        {
        // A free function of the program that is no own-index writer, passed
        // a buffer of numbers, may write it from every item: the parser
        // lifted the loop on its own summary of the callee, which this one
        // does not confirm, or saw the buffer only through a pointer the body
        // declared (`u32* q = a; f(q, 0)`). The check runtime (a checked
        // build's _xt_check_bounds, passed the buffer it checks) writes
        // nothing the program reads.
        if (!g || g.blocks.count == 0 || [name rangeOfString:@"$"].location != NSNotFound || XTIRRuntimeIsRuntime(name))
            return nil;
        for (NSUInteger j = 0; j < nArgs; j++)
            {
            XTIROperand* o = ci.operands[j + 1];
            if (o.kind != XTIROperandKindUse)
                continue;
            XTIRType* t = [f valueForId:o.valueId].type;
            if (t.kind != XTIRTypeKindPtr)
                continue;
            XTIRType* pt = t.pointeeType;
            if (!pt || (!XTIRTypeKindIsInteger(pt.kind) && pt.kind != XTIRTypeKindF32 && pt.kind != XTIRTypeKindF64))
                continue;
            NSString* buf = [self depBufferOf:o self:selfId ivars:ivars defs:def depth:0];
            if (!buf)
                continue;
            if (!*scatter)
                *scatter = [NSString stringWithFormat:@"'%@' through '%@'", shownName(buf), shownName(name)];
            return nil;
            }
        return nil;
        }
    NSString* bad = nil;
    BOOL placed = YES;
    for (NSUInteger q = 0; placed && q + 1 < sum.count; q += 2)
        {
        NSUInteger p = sum[q].unsignedIntegerValue;
        NSUInteger k = sum[q + 1].unsignedIntegerValue;
        if (p >= nArgs || k >= nArgs)
            {
            placed = NO;
            continue;
            }
        XTIROperand* bo = ci.operands[p + 1];
        if (bo.kind != XTIROperandKindUse)
            {
            placed = NO;
            continue;
            }
        // The buffer itself, not a cast of it: the callee's elements are the
        // buffer's.
        XTIRInsn* d = def[@(bo.valueId)];
        if (d && d.opcode == XTIROpBitcast)
            placed = NO;
        XTIRType* bt = [f valueForId:bo.valueId].type;
        if (g && (p >= g.paramTypes.count || !bt || ![g.paramTypes[p] isEqual:bt]))
            placed = NO;
        NSString* buf = [self depBufferOf:bo self:selfId ivars:ivars defs:def depth:0];
        if (!buf)
            {
            placed = NO;
            continue;
            }
        if (!placed || [arrBufs containsObject:buf] || rowsOf[buf] || [self f4Buffer:buf in:f self:selfId ivars:ivars defs:def])
            {
            placed = NO;
            bad = buf;
            }
        }
    if (placed)
        return sum;
    if (!*scatter)
        *scatter = bad ? [NSString stringWithFormat:@"'%@' through '%@'", shownName(bad), shownName(name)]
                       : [NSString stringWithFormat:@"through a pointer passed to '%@'", shownName(name)];
    return nil;
    }

// Whether f reaches the buffer named as an f4 array (two elements to a
// byte), whose elements a callee's own-index summary does not describe. As
// the port's parF4Buffer.
- (BOOL)f4Buffer:(NSString*)buf
              in:(XTIRFunction*)f
            self:(XTIRValueId)selfId
           ivars:(NSArray<NSString*>*)ivars
            defs:(NSDictionary<NSNumber*, XTIRInsn*>*)def
    {
    for (XTIRBlock* bb in f.blocks)
        for (XTIRInsn* ip in bb.instructions)
            {
            if (ip.opcode != XTIROpElementAddr || ip.operands.count < 2 || !XTIRF4ElementIndex(ip))
                continue;
            NSString* fb = [self depBufferOf:ip.operands[0] self:selfId ivars:ivars defs:def depth:0];
            if (fb && [fb isEqualToString:buf])
                return YES;
            }
    return NO;
    }

// Whether the call `ci` may write through its argument `j`: a function of
// the program that stores through that parameter, or through a pointer made
// from it (an element, a member, a cast, a pointer loaded from what it points
// to, or one kept in a local and read back), or passes such a pointer to a
// call that may; a call to a function outside the program or through a
// pointer; and an argument after the parameters a function declares.
// `seen` holds the function:argument pairs already asked. Mirrored in the
// port (parCallMayWrite).
- (BOOL)call:(XTIRInsn*)ci mayWriteArg:(NSUInteger)j seen:(NSMutableSet<NSString*>*)seen
    {
    if ((ci.opcode != XTIROpCall && ci.opcode != XTIROpCallBanked && ci.opcode != XTIROpCallCloaked) ||
        !ci.operands.count || ci.operands[0].kind != XTIROperandKindSym)
        return YES;
    XTIRSymbol* sym = [self.module symbolForId:ci.operands[0].symbolId];
    XTIRFunction* g = sym.name ? self.fnByName[sym.name] : nil;
    if (!g || !g.blocks.count || j + 1 >= g.paramTypes.count)
        return YES;
    NSString* key = [NSString stringWithFormat:@"%@:%lu", g.name, (unsigned long)j];
    if ([seen containsObject:key])
        return NO;
    [seen addObject:key];
    // The pointers made from parameter j (parameter n is value n), and the
    // locals that hold one.
    NSMutableSet<NSNumber*>* from = [NSMutableSet setWithObject:@(j)];
    NSMutableSet<NSNumber*>* held = [NSMutableSet set];
    NSMutableDictionary<NSNumber*, XTIRInsn*>* def = [NSMutableDictionary dictionary];
    for (XTIRBlock* bb in g.blocks)
        for (XTIRInsn* i in pwAll(bb))
            if (i.result)
                def[@(i.result.valueId)] = i;
    // A local is named by the value it is pinned to, whichever AddrOf of it
    // the access goes through.
    NSNumber* (^slotOf)(XTIROperand*) = ^NSNumber*(XTIROperand* a) {
        if (a.kind != XTIROperandKindUse)
            return nil;
        XTIRInsn* d = def[@(a.valueId)];
        if (d.opcode == XTIROpAddrOf && d.operands.count && d.operands[0].kind == XTIROperandKindUse)
            return @(d.operands[0].valueId);
        return @(a.valueId);
    };
    BOOL grew = YES;
    while (grew)
        {
        grew = NO;
        for (XTIRBlock* bb in g.blocks)
            for (XTIRInsn* i in pwAll(bb))
                {
                NSUInteger n = i.operands.count;
                if ((i.opcode == XTIROpStore || i.opcode == XTIROpStoreVolatile) && n >= 2 &&
                    i.operands[1].kind == XTIROperandKindUse && [from containsObject:@(i.operands[1].valueId)])
                    {
                    NSNumber* s = slotOf(i.operands[0]);
                    if (s && ![held containsObject:s])
                        {
                        [held addObject:s];
                        grew = YES;
                        }
                    continue;
                    }
                if (!i.result || i.result.type.kind != XTIRTypeKindPtr || [from containsObject:@(i.result.valueId)])
                    continue;
                BOOL base = i.opcode == XTIROpElementAddr || i.opcode == XTIROpFieldAddr || i.opcode == XTIROpLoad ||
                            i.opcode == XTIROpLoadVolatile;
                BOOL hit = NO;
                if (i.opcode == XTIROpLoad || i.opcode == XTIROpLoadVolatile)
                    {
                    NSNumber* s = n ? slotOf(i.operands[0]) : nil;
                    hit = s && [held containsObject:s];
                    }
                for (NSUInteger k = 0; k < (base ? MIN(n, (NSUInteger)1) : n) && !hit; k++)
                    hit = i.operands[k].kind == XTIROperandKindUse && [from containsObject:@(i.operands[k].valueId)];
                if (hit)
                    {
                    [from addObject:@(i.result.valueId)];
                    grew = YES;
                    }
                }
        }
    for (XTIRBlock* bb in g.blocks)
        for (XTIRInsn* i in pwAll(bb))
            {
            NSUInteger n = i.operands.count;
            XTIROpcode op = i.opcode;
            BOOL store = op == XTIROpStore || op == XTIROpStoreVolatile || op == XTIROpAggStore || op == XTIROpVStore ||
                         op == XTIROpMemCopy || op == XTIROpMemSet;
            if (store)
                {
                if (n && i.operands[0].kind == XTIROperandKindUse && [from containsObject:@(i.operands[0].valueId)])
                    return YES;
                continue;
                }
            BOOL call = XTIROpcodeCallsOut(op);
            if (!call && op != XTIROpAsm)
                continue;
            for (NSUInteger k = call ? 1 : 0; k + (call ? 1 : 0) < n; k++)
                {
                XTIROperand* a = i.operands[k];
                if (a.kind != XTIROperandKindUse || ![from containsObject:@(a.valueId)])
                    continue;
                if (!call || [self call:i mayWriteArg:k - 1 seen:seen])
                    return YES;
                }
            }
    return NO;
    }

// A written block that passes a buffer (a captured array or pointer, or a
// global array) to a call that may write through it (call:mayWriteArg:),
// as the pointer itself, at one element for every work item, or at an index
// computed from data: two items' calls may write the same element. An
// element at the item's own index (`&c[i]`) is the item's. The first such
// argument, as the warning words it, or nil. Mirrored in the port
// (parCallScatter).
- (nullable NSString*)callScatterIn:(XTIRFunction*)f ivarNames:(NSArray<NSString*>*)ivars
    {
    NSMutableDictionary<NSNumber*, XTIRInsn*>* def = [NSMutableDictionary dictionary];
    XTIRValueId firstPhi = 0;
    BOOL haveIV = NO;
    for (XTIRBlock* b in f.blocks)
        {
        for (XTIRInsn* i in b.phiNodes)
            if (i.result)
                {
                def[@(i.result.valueId)] = i;
                if (!haveIV)
                    {
                    firstPhi = i.result.valueId;
                    haveIV = YES;
                    }
                }
        for (XTIRInsn* i in b.instructions)
            if (i.result)
                def[@(i.result.valueId)] = i;
        }
    if (!haveIV || f.paramTypes.count == 0)
        return nil;
    XTIRValueId iv = [self inductionVariableOf:f defs:def first:firstPhi];
    XTIRValueId selfId = (XTIRValueId)0;
    NSMutableSet<NSString*>* seen = [NSMutableSet set];
    for (XTIRBlock* b in f.blocks)
        for (XTIRInsn* ci in b.instructions)
            {
            if (!XTIROpcodeCallsOut(ci.opcode))
                continue;
            for (NSUInteger k = 1; k + 1 < ci.operands.count; k++)
                {
                // The buffer the argument points into, and the index of the
                // element of it, when that is the last step to the argument.
                XTIROperand* o = ci.operands[k];
                XTIROperand* idx = nil;
                NSString* buf = nil;
                for (int step = 0; step < 32 && o.kind == XTIROperandKindUse; step++)
                    {
                    buf = [self bufferOf:o self:selfId ivars:ivars defs:def];
                    if (buf)
                        break;
                    XTIRInsn* d = def[@(o.valueId)];
                    if (!d.operands.count)
                        break;
                    if (d.opcode == XTIROpElementAddr && d.operands.count >= 2)
                        idx = d.operands[1];
                    else if (d.opcode == XTIROpFieldAddr || d.opcode == XTIROpAdd || d.opcode == XTIROpSub)
                        idx = nil;
                    else if (d.opcode != XTIROpBitcast)
                        break;
                    if (d.result.type.kind != XTIRTypeKindPtr)
                        break;
                    o = d.operands[0];
                    }
                // The compiler's own globals: a static initialiser's guard
                // (`_xtc_sinit_run`) and a class's static data.
                if (!buf || [buf hasPrefix:@"__sinit_"] || [buf hasPrefix:@"__sdata_"] || [buf hasSuffix:@"$init"])
                    continue;
                NSString* shown = nil;
                if (idx)
                    {
                    XTParIndex x = [self indexOf:idx iv:iv defs:def depth:0];
                    if (!x.affine)
                        x = [self gridIndexOf:idx iv:iv self:selfId ivars:ivars defs:def];
                    XTParSym sx = x.affine ? (XTParSym){ YES, x.k, x.c, -1, 0 }
                                           : [self symIndexOf:idx iv:iv self:selfId defs:def depth:0];
                    if (!sx.affine)
                        sx = [self gridSymIndexOf:idx iv:iv self:selfId ivars:ivars defs:def];
                    if (sx.affine && sx.k != 0)
                        continue;
                    shown = x.affine ? [NSString stringWithFormat:@"'%@%@' to a call that may write through it, from "
                                                                  @"every work item",
                                                                  shownName(buf), shownIndex(x)]
                                     : [NSString stringWithFormat:@"'%@' at an index computed from data to a call "
                                                                  @"that may write through it",
                                                                  shownName(buf)];
                    }
                else
                    shown = [NSString stringWithFormat:@"'%@' to a call that may write through it, from every work "
                                                       @"item",
                                                       shownName(buf)];
                if ([self call:ci mayWriteArg:k - 1 seen:seen])
                    return shown;
                }
            }
    return nil;
    }

- (BOOL)releasesSomething:(XTIRFunction*)f
    {
    for (XTIRBlock* b in f.blocks)
        for (XTIRInsn* i in b.instructions)
            if (i.opcode == XTIROpRelease)
                return YES;
    return NO;
    }

// The first rule `f` breaks, directly or through a call, or @"".
- (NSString*)reasonFor:(XTIRFunction*)f
    {
    NSString* known = self.verdict[f.name];
    if (known)
        return known;
    [self.onStack addObject:f.name];
    NSString* why = [self scan:f];
    [self.onStack removeObject:f.name];
    self.verdict[f.name] = why;
    return why;
    }

- (NSString*)scan:(XTIRFunction*)f
    {
    NSMutableDictionary<NSNumber*, XTIRInsn*>* def = [NSMutableDictionary dictionary];
    for (XTIRBlock* b in f.blocks)
        {
        for (XTIRInsn* i in b.phiNodes)
            if (i.result)
                def[@(i.result.valueId)] = i;
        for (XTIRInsn* i in b.instructions)
            if (i.result)
                def[@(i.result.valueId)] = i;
        }
    for (XTIRBlock* b in f.blocks)
        {
        for (XTIRInsn* i in b.instructions)
            {
            switch (i.opcode)
                {
                case XTIROpRetain:
                case XTIROpRelease:
                case XTIROpAutorelease:
                case XTIROpWeakLoad:
                case XTIROpWeakRegister:
                case XTIROpWeakUnregister:
                    return @"uses an ARC'd value (a class instance, String, Array, Map or block)";
                case XTIROpCallIndirect:
                case XTIROpCallBankedIndirect:
                case XTIROpVTblDispatch:
                case XTIROpVTblLoad:
                case XTIROpProtoDispatch:
                case XTIROpProtoLoad:
                    return @"makes a dynamic call (a virtual or protocol call, a function pointer or a callback)";
                case XTIROpVaStart:
                case XTIROpVaArg:
                    return @"uses varargs";
                case XTIROpAsm:
                    return @"contains inline assembly";
                case XTIROpStore:
                case XTIROpStoreVolatile:
                case XTIROpAggStore:
                    {
                    NSString* g = [self globalWrittenBy:i defs:def];
                    // A class's static-init guard (inlined where there are no
                    // threads) is the host's business: it has run before any
                    // block starts.
                    if (g && ![g hasPrefix:@"__sinit_"])
                        return [NSString stringWithFormat:@"writes the global '%@' (a global can be "
                                                          @"read, and a global array written element by element)",
                                                          shownName(g)];
                    break;
                    }
                case XTIROpCall:
                case XTIROpCallBanked:
                case XTIROpCallCloaked:
                    {
                    if (i.operands.count == 0 || i.operands[0].kind != XTIROperandKindSym)
                        return @"makes a dynamic call (a virtual or protocol call, a function pointer or a callback)";
                    XTIRSymbol* sym = [self.module symbolForId:i.operands[0].symbolId];
                    NSString* name = sym.name;
                    if ([name isEqualToString:@"_xtc_alloc"] || [name isEqualToString:@"_xtc_alloc_object"] || [name hasPrefix:@"_xtc_new"])
                        return @"allocates on the heap ('new')";
                    if (isMathIntrinsic(name))
                        break;
                    // A class's static initialiser, behind its `__sinit_` guard:
                    // the host has run it before any block starts.
                    if ([name hasSuffix:@"$init"] &&
                        [self.module symbolForName:[@"__sinit_" stringByAppendingString:
                                                       [name substringToIndex:name.length - 5]]])
                        break;
                    // A subscript check is allowed by name: outside the program in
                    // a -fbounds-check build, Checked.xc's own body (which writes
                    // to stderr) under -fbounds-check=light.
                    if (XTIRRuntimeIsRuntime(name) && [allowedExternals() containsObject:name])
                        break;
                    XTIRFunction* callee = self.fnByName[name];
                    if (!callee)
                        {
                        if ([allowedExternals() containsObject:name])
                            break;
                        // A library function its interface says is pure
                        // (#1589): its result depends on its arguments' values
                        // alone, so a call is like arithmetic here. The block
                        // keeps the CPU (parLibraryCall), and the program refers
                        // to the library's marker for it (parPureRefs).
                        NSString* mk = gPureImports[name];
                        // A library's own-index writer (#1774): it writes
                        // through a pointer argument only at the element its
                        // index argument names, which dependenceIn: places as
                        // the block's own accesses. Its marker likewise.
                        if (!mk && gOwnIdxImports)
                            mk = gOwnIdxImports[name];
                        if (mk)
                            {
                            if (!gPureUsed)
                                gPureUsed = [NSMutableSet set];
                            [gPureUsed addObject:mk];
                            break;
                            }
                        return [NSString stringWithFormat:@"calls '%@', which is outside the program "
                                                          @"and cannot run on a GPU", shownName(name)];
                        }
                    if ([self.onStack containsObject:name])
                        return [NSString stringWithFormat:@"calls '%@' recursively; a GPU has no call "
                                                          @"stack for recursion", shownName(name)];
                    NSString* r = [self reasonFor:callee];
                    if (r.length)
                        return [NSString stringWithFormat:@"calls '%@', which %@", shownName(name), r];
                    break;
                    }
                default:
                    break;
                }
            }
        }
    return @"";
    }

// The global a store writes, when its address is the global itself or a field
// of it. An element of a global ARRAY is a buffer write, which is allowed.
- (nullable NSString*)globalWrittenBy:(XTIRInsn*)store defs:(NSDictionary<NSNumber*, XTIRInsn*>*)def
    {
    if (store.operands.count == 0 || store.operands[0].kind != XTIROperandKindUse)
        return nil;
    XTIRInsn* d = def[@(store.operands[0].valueId)];
    for (int hops = 0; d && hops < 64; hops++)
        {
        if (d.opcode == XTIROpAddrOf)
            {
            if (d.operands.count && d.operands[0].kind == XTIROperandKindSym)
                {
                XTIRSymbol* s = [self.module symbolForId:d.operands[0].symbolId];
                if (s.kind == XTIRSymbolKindDataGlobal)
                    return s.name;
                }
            return nil;
            }
        if (d.opcode != XTIROpFieldAddr && d.opcode != XTIROpBitcast)
            return nil;
        if (d.operands.count == 0 || d.operands[0].kind != XTIROperandKindUse)
            return nil;
        d = def[@(d.operands[0].valueId)];
        }
    return nil;
    }

@end

int XTIRParBoolImmCompare(XTIRInsn* i, XTIRType* _Nullable t)
    {
    if (!t || t.kind != XTIRTypeKindBool || i.opcode != XTIROpICmp)
        return -1;
    XTIROperand* o0 = i.operands[0];
    XTIROperand* o1 = i.operands[1];
    BOOL left = o1.kind == XTIROperandKindImmI && o1.intValue != 0 && o1.intValue != 1;
    if (!left && !(o0.kind == XTIROperandKindImmI && o0.intValue != 0 && o0.intValue != 1))
        return -1;
    int64_t k = left ? o1.intValue : o0.intValue;
    if (i.predicate == XTIRICmpEQ)
        return 0;
    if (i.predicate == XTIRICmpNE)
        return 1;
    BOOL sg = i.predicate >= XTIRICmpSLT && i.predicate <= XTIRICmpSGE;
    BOOL below = k > 1 || (k < 0 && !sg);
    BOOL lt = i.predicate == XTIRICmpSLT || i.predicate == XTIRICmpSLE
           || i.predicate == XTIRICmpULT || i.predicate == XTIRICmpULE;
    return lt == (left == below) ? 1 : 0;
    }

XTIRType* _Nullable XTIRParBoolCompareType(XTIRInsn* i, XTIRType* _Nullable t0, XTIRType* _Nullable t1)
    {
    if (i.opcode != XTIROpICmp)
        return nil;
    BOOL b0 = t0 && t0.kind == XTIRTypeKindBool;
    BOOL b1 = t1 && t1.kind == XTIRTypeKindBool;
    if (!b0 && !b1)
        return nil;
    BOOL eq = i.predicate == XTIRICmpEQ || i.predicate == XTIRICmpNE;
    if (b0 && b1)
        return eq ? nil : [XTIRType u32Type];
    XTIROperand* other = i.operands[b0 ? 1 : 0];
    XTIRType* ot = b0 ? t1 : t0;
    if (other.kind == XTIROperandKindUse)
        return ot && XTIRTypeKindIsInteger(ot.kind) ? ot : nil;
    if (eq || other.kind != XTIROperandKindImmI)
        return nil;
    return other.type && XTIRTypeKindIsInteger(other.type.kind) ? other.type : [XTIRType u32Type];
    }
