#import "XTIROptIdiomMatMul.h"
#import "XTIROptTargetProfile.h"
#import "XTIRModule.h"
#import "XTIRFunction.h"
#import "XTIRBlock.h"
#import "XTIRInsn.h"
#import "XTIROperand.h"
#import "XTIROpcode.h"
#import "XTIRValue.h"
#import "XTIRType.h"
#import "XTIRSymbol.h"
#import "XTIRSupport.h"

// One recognised nest. Operands are kept as the IR has them (a value or an
// integer immediate) and materialised in the preheader when rewritten.
@interface XTMatMulCand : NSObject
@property(nonatomic) XTIRBlock* preheader; // Pi: branches to Hi
@property(nonatomic) XTIRBlock* header;    // Hi
@property(nonatomic) XTIRBlock* exit;      // Ei
// The k loop's FAdd (nil for an integer nest): marked `contract` by apply.
@property(nonatomic) XTIRInsn* acc;
// The k loop's header: a nest left as a loop is not recognised again (#569).
@property(nonatomic, copy) NSString* kHeader;
@property(nonatomic) BOOL f64;
// "f32", "f64", "u32" or "i32": the element type, and the kernel's name.
@property(nonatomic, copy) NSString* elem;
@property(nonatomic) XTIROperand* M;
@property(nonatomic) XTIROperand* N;
@property(nonatomic) XTIROperand* K;
@property(nonatomic) XTIROperand* lda;
@property(nonatomic) XTIROperand* ldb;
@property(nonatomic) XTIROperand* ldc;
@property(nonatomic) XTIROperand* A;
@property(nonatomic) XTIROperand* B;
@property(nonatomic) XTIROperand* C;
// A base that is a global's address taken INSIDE the nest (AddrOf @A in the
// k body): the call in the preheader takes its own AddrOf, or nil.
@property(nonatomic, nullable) XTIRInsn* addrA;
@property(nonatomic, nullable) XTIRInsn* addrB;
@property(nonatomic, nullable) XTIRInsn* addrC;
// The C/C++ shape: a base's Bitcast made in the nest, re-made in the
// preheader after its source (addrA/B/C, else the Bitcast's operand), or nil.
// addrA/B/C may then be a frame slot's AddrOf as well as a global's.
@property(nonatomic, nullable) XTIRInsn* castA;
@property(nonatomic, nullable) XTIRInsn* castB;
@property(nonatomic, nullable) XTIRInsn* castC;
// Where the i loop starts when that is not 0 (a par tile's lo), else nil; the
// element pointer type, for advancing A and C to that row.
@property(nonatomic, nullable) XTIROperand* start;
@property(nonatomic) XTIRType* ptrType;
@property(nonatomic) XTIRValueId memIn;
// The constant value of each of M, N, K, lda, ldb, ldc, or -1 (a value).
@property(nonatomic, copy) NSArray<NSNumber*>* consts;
@end
@implementation XTMatMulCand
@end

// The value/def tables recognise reads.
@interface XTMatMulDefs : NSObject
@property(nonatomic) NSMutableDictionary<NSNumber*, XTIRInsn*>* defOf;
@property(nonatomic) NSMutableDictionary<NSNumber*, XTIRBlock*>* defBlk;
// The values some instruction, phi or terminator reads.
@property(nonatomic) NSMutableSet<NSNumber*>* used;
// The function's values, for a value's type.
@property(nonatomic) NSDictionary<NSNumber*, XTIRValue*>* values;
@end

// The type kind of a Use operand's value.
static XTIRTypeKind useKind(XTIROperand* o, XTMatMulDefs* d)
    {
    if (o.kind != XTIROperandKindUse)
        return XTIRTypeKindVoid;
    XTIRValue* v = d.values[@(o.valueId)];
    return v ? v.type.kind : XTIRTypeKindVoid;
    }
@implementation XTMatMulDefs
@end

@interface XTIROptIdiomMatMul ()
// The k loop headers of the nests left as loops in the function being run (#569).
@property(nonatomic, strong, nullable) NSMutableSet<NSString*>* leftHeaders;
// The module being run: the callee names recognise reads (operator new).
@property(nonatomic, weak, nullable) XTIRModule* curModule;
@end

@implementation XTIROptIdiomMatMul

- (NSString*)passName
    {
    return @"idiom-matmul";
    }

- (NSInteger)minOptLevel
    {
    return 2;
    }

- (BOOL)runOnModule:(XTIRModule*)mod
             errors:(NSMutableArray<NSString*>* _Nullable* _Nullable)outErrors
    {
    (void)outErrors;
    // Under `:goal(speed)` an arm64 float nest fuses, kernel or not
    // (matMulContract, #569), so its answer does not depend on the OS,
    // -fno-matmul or which kernel ran. Under accuracy, the default, it is ISO
    // with nothing fused, kernel or not (#844; owner: accuracy means ISO): the
    // checked kernels multiply and then add. As the port.
    BOOL kernel = self.profile && self.profile.matMulPrefix;
    if (!self.profile || (!kernel && !self.profile.matMulContract))
        return YES;
    self.curModule = mod;
    for (XTIRFunction* fn in mod.functions)
        {
        // Each rewrite leaves the nest in place behind the call, so a nest
        // that has been given its call is skipped by the preheader check
        // (its preheader no longer ends in a plain Branch). One left as a
        // loop is skipped by its k loop's header.
        self.leftHeaders = [NSMutableSet set];
        for (NSUInteger iter = 0; iter < 64; iter++)
            {
            XTMatMulCand* c = [self recognise:fn];
            if (!c)
                break;
            BOOL speed = c.header.name && [fn.speedLoopHeaders containsObject:c.header.name];
            if (kernel)
                {
                // C's multiply-adds (clang's llvm.fmuladd, read as an FMul and
                // a `contract` FAdd) go to a kernel only where it fuses as
                // well: arm64's `_fast` entry. x86-64's kernel multiplies and
                // then adds, so there such a nest stays a loop, fused. As the
                // port.
                if (!speed && c.acc && c.acc.predicate == XTIRFpContract && !self.profile.matMulFastSuffix)
                    {
                    [self.leftHeaders addObject:c.kHeader];
                    continue;
                    }
                [self apply:c inFunction:fn module:mod];
                continue;
                }
            // Left as a loop: fused under speed, and not recognised again.
            if (speed && self.profile.matMulContract && c.acc)
                c.acc.predicate = XTIRFpContract;
            [self.leftHeaders addObject:c.kHeader];
            }
        self.leftHeaders = nil;
        }
    return YES;
    }

#pragma mark - Matching helpers

static BOOL isUse(XTIROperand* o, XTIRValueId v)
    {
    return o.kind == XTIROperandKindUse && o.valueId == v;
    }

// Integer constant value of an operand: an ImmI, or a Use of `Const ImmI`,
// seen through ZExt (lowering spells `(u32)0` as ZExt(Const #0:U8)).
static BOOL intConst(XTIROperand* o, XTMatMulDefs* d, int64_t* out)
    {
    if (o.kind == XTIROperandKindImmI)
        {
        *out = o.intValue;
        return YES;
        }
    if (o.kind != XTIROperandKindUse)
        return NO;
    XTIRInsn* def = d.defOf[@(o.valueId)];
    if (!def || def.operands.count < 1)
        return NO;
    if (def.opcode == XTIROpConst && def.operands[0].kind == XTIROperandKindImmI)
        {
        *out = def.operands[0].intValue;
        return YES;
        }
    if (def.opcode == XTIROpZExt)
        {
        int64_t v;
        if (intConst(def.operands[0], d, &v) && v >= 0)
            {
            *out = v;
            return YES;
            }
        }
    return NO;
    }

// A use of `Const +0.0` of the given float type.
static BOOL isPlusZero(XTIROperand* o, XTMatMulDefs* d, XTIRTypeKind fk)
    {
    if (o.kind == XTIROperandKindImmF)
        return o.floatRawBytes == 0;
    if (o.kind != XTIROperandKindUse)
        return NO;
    XTIRInsn* def = d.defOf[@(o.valueId)];
    return def && def.opcode == XTIROpConst && def.result.type.kind == fk && def.operands.count == 1 &&
           def.operands[0].kind == XTIROperandKindImmF && def.operands[0].floatRawBytes == 0;
    }

// The defining insn of a Use operand, when it has the given opcode.
static XTIRInsn* defWith(XTIROperand* o, XTIROpcode op, XTMatMulDefs* d)
    {
    if (o.kind != XTIROperandKindUse)
        return nil;
    XTIRInsn* def = d.defOf[@(o.valueId)];
    return (def && def.opcode == op) ? def : nil;
    }

// The same integer width, the other signedness.
static BOOL otherSign(XTIRTypeKind a, XTIRTypeKind b)
    {
    return (a == XTIRTypeKindI32 && b == XTIRTypeKindU32) || (a == XTIRTypeKindU32 && b == XTIRTypeKindI32)
           || (a == XTIRTypeKindI64 && b == XTIRTypeKindU64) || (a == XTIRTypeKindU64 && b == XTIRTypeKindI64);
    }

// A Bitcast to the integer kind fk of a value of the other signedness at the
// same width, else nil.
static XTIRInsn* sameWidthBitcast(XTIROperand* o, XTIRTypeKind fk, XTMatMulDefs* d)
    {
    XTIRInsn* bc = defWith(o, XTIROpBitcast, d);
    if (!bc || bc.operands.count != 1 || bc.result.type.kind != fk || bc.operands[0].kind != XTIROperandKindUse)
        return nil;
    XTIRInsn* src = d.defOf[@(bc.operands[0].valueId)];
    return (src && src.result && otherSign(fk, src.result.type.kind)) ? bc : nil;
    }

// Such a Bitcast of a load (I32 of a U32, U64 of an I64, …), else nil.
static XTIRInsn* sameWidthCast(XTIROperand* o, XTIRTypeKind fk, XTMatMulDefs* d)
    {
    XTIRInsn* bc = sameWidthBitcast(o, fk, d);
    return (bc && defWith(bc.operands[0], XTIROpLoad, d)) ? bc : nil;
    }

// A byte load widened to the i32 sum: SExt (i8) or ZExt (u8) of a Load of
// that type (the int8 kernels, #154). nil: none. As the port.
static XTIRInsn* byteExt(XTIROperand* o, XTIRTypeKind fk, XTMatMulDefs* d)
    {
    XTIRInsn* e = defWith(o, XTIROpSExt, d);
    BOOL sx = e != nil;
    if (!sx)
        e = defWith(o, XTIROpZExt, d);
    if (!e || !e.result || e.result.type.kind != fk || e.operands.count != 1)
        return nil;
    XTIRInsn* l = defWith(e.operands[0], XTIROpLoad, d);
    if (!l || !l.result || l.result.type.kind != (sx ? XTIRTypeKindI8 : XTIRTypeKindU8))
        return nil;
    return e;
    }

// A bf16 load widened to the f32 sum: `Call @_xt_fpk_unpack(h, 8, 7)` of a
// Load of U16 (the bf16 kernels, #154). nil: none. As the port.
static XTIRInsn* bf16Unpack(XTIROperand* o, XTMatMulDefs* d, XTIRModule* mod)
    {
    XTIRInsn* c = defWith(o, XTIROpCall, d);
    if (!c || !c.result || c.operands.count != 5 || c.result.type.kind != XTIRTypeKindF32)
        return nil;
    XTIROperand* f = c.operands[0];
    if (f.kind != XTIROperandKindSym || f.symbolId >= mod.symbols.count
        || ![mod.symbols[f.symbolId].name isEqualToString:@"_xt_fpk_unpack"])
        return nil;
    int64_t e = 0, m = 0;
    if (!intConst(c.operands[2], d, &e) || e != 8 || !intConst(c.operands[3], d, &m) || m != 7)
        return nil;
    XTIRInsn* l = defWith(c.operands[1], XTIROpLoad, d);
    if (!l || !l.result || l.result.type.kind != XTIRTypeKindU16)
        return nil;
    return c;
    }

// Phi incoming from block b (operands alternate block, value).
static XTIROperand* incoming(XTIRInsn* phi, XTIRBlock* b)
    {
    for (NSUInteger i = 0; i + 1 < phi.operands.count; i += 2)
        if (phi.operands[i].blockRef == b)
            return phi.operands[i + 1];
    return nil;
    }

// `x + 1` where x is the given value.
static BOOL isIncOf(XTIROperand* o, XTIRValueId x, XTMatMulDefs* d)
    {
    XTIRInsn* add = defWith(o, XTIROpAdd, d);
    if (!add || add.operands.count != 2)
        return NO;
    int64_t one;
    if (isUse(add.operands[0], x) && intConst(add.operands[1], d, &one) && one == 1)
        return YES;
    if (isUse(add.operands[1], x) && intConst(add.operands[0], d, &one) && one == 1)
        return YES;
    return NO;
    }

// `AddrOf @g` of a global symbol: invariant wherever it is taken.
static XTIRInsn* globalAddr(XTIROperand* o, XTMatMulDefs* d)
    {
    XTIRInsn* a = defWith(o, XTIROpAddrOf, d);
    return (a && a.operands.count == 1 && a.operands[0].kind == XTIROperandKindSym) ? a : nil;
    }

// Mul(p, q), or Shl(p, #n) — a constant stride that is a power of two, as
// `i << 10` spells it.
static XTIRInsn* scaleOf(XTIROperand* o, XTMatMulDefs* d)
    {
    XTIRInsn* m = defWith(o, XTIROpMul, d);
    return m ? m : defWith(o, XTIROpShl, d);
    }

// index = Add(Mul(p, q), r) in any operand order. Returns the Mul and the
// addend; the caller decides which Mul operand is which.
static BOOL splitIndex(XTIROperand* idx, XTMatMulDefs* d, XTIRInsn** mulOut, XTIROperand** addendOut, BOOL* sawZExt)
    {
    // clang's `zext nneg` of an I32 index: seen through, and noted, so the
    // caller proves the index expression non-negative (below 2^31, from the
    // counters' bounds and constant strides) before it is the U32 index the
    // kernel computes.
    XTIRInsn* z = defWith(idx, XTIROpZExt, d);
    if (z && z.operands.count == 1 && z.operands[0].kind == XTIROperandKindUse
        && useKind(z.operands[0], d) == XTIRTypeKindI32)
        {
        idx = z.operands[0];
        *sawZExt = YES;
        }
    XTIRInsn* add = defWith(idx, XTIROpAdd, d);
    if (!add || add.operands.count != 2)
        return NO;
    XTIRInsn* m0 = scaleOf(add.operands[0], d);
    XTIRInsn* m1 = scaleOf(add.operands[1], d);
    if (m0 && m0.operands.count == 2)
        {
        *mulOut = m0;
        *addendOut = add.operands[1];
        return YES;
        }
    if (m1 && m1.operands.count == 2)
        {
        *mulOut = m1;
        *addendOut = add.operands[0];
        return YES;
        }
    return NO;
    }

// Mul(v, other) in either order: the operand that is not v, or nil. For
// Shl(v, #n) the stride 1 << n, as a U32 immediate.
static XTIROperand* mulOther(XTIRInsn* mul, XTIRValueId v, XTMatMulDefs* d)
    {
    if (mul.opcode == XTIROpShl)
        {
        int64_t n;
        // The amount is a constant, possibly narrowed (`i << 9` lowers it as
        // Trunc(ZExt(Const)) to the shift's U8).
        XTIRInsn* tr = defWith(mul.operands[1], XTIROpTrunc, d);
        BOOL amt = tr ? intConst(tr.operands[0], d, &n) : intConst(mul.operands[1], d, &n);
        if (isUse(mul.operands[0], v) && amt && n >= 0 && n < 32)
            return [XTIROperand immIWithType:[XTIRType u32Type] value:(1LL << n)];
        return nil;
        }
    if (isUse(mul.operands[0], v) && !isUse(mul.operands[1], v))
        return mul.operands[1];
    if (isUse(mul.operands[1], v) && !isUse(mul.operands[0], v))
        return mul.operands[0];
    return nil;
    }

// An instruction nothing reads that touches no memory: clang's -O0 IR leaves
// a local's address taken where the local was (dead-code removes it after
// this pass). It changes nothing the nest computes.
static BOOL isDead(XTIRInsn* insn, XTMatMulDefs* d)
    {
    return !insn.memoryResult && insn.result && ![d.used containsObject:@(insn.result.valueId)];
    }

// A U32 operand: an immediate in range, or a value whose type is U32.
static BOOL u32Operand(XTIROperand* o, XTMatMulDefs* d)
    {
    int64_t v;
    if (intConst(o, d, &v))
        return v >= 0 && v <= 0xFFFFFFFFLL;
    return o.kind == XTIROperandKindUse && useKind(o, d) == XTIRTypeKindU32;
    }

// A counted loop header: one integer phi (plus `extra` more phis), guard
// `ICmp ULT iv, bound` as the only instruction, CondBranch guard, body, exit.
// Fills the iv phi, the bound operand, the body and exit blocks, and the
// preheader (the phi's non-latch incoming block, whose init must be 0).
// accInit, when not nil, is the sum's init: a float Const the header may hold
// (a j header that is also the k loop's preheader, as clang's -O1 IR has it).
// *i32Out: the counter is I32.
static BOOL countedHeader(XTIRBlock* H, NSUInteger extraPhis, XTIRBlock* latch, XTMatMulDefs* d,
                          XTIRInsn** ivOut, XTIROperand** boundOut, XTIRBlock** bodyOut,
                          XTIRBlock** exitOut, XTIRBlock** preOut, XTIROperand** startOut,
                          XTIROperand* _Nullable accInit, BOOL* i32Out)
    {
    if (H.phiNodes.count != 1 + extraPhis || H.instructions.count < 1)
        return NO;
    // The guard is the last instruction; anything before it is a constant
    // (a literal bound is materialised in the header: Const, ZExt). Or the
    // compare the CondBranch tests, constants after it (clang's -O1 IR hoists
    // the inner loop's inits there).
    XTIRInsn* guard = H.instructions.lastObject;
    XTIRInsn* ht = H.terminator;
    if (ht && ht.opcode == XTIROpCondBranch && ht.operands.count == 3)
        for (XTIRInsn* insn in H.instructions)
            if (insn.result && isUse(ht.operands[0], insn.result.valueId))
                guard = insn;
    for (XTIRInsn* insn in H.instructions)
        {
        if (insn == guard)
            continue;
        int64_t v;
        if (insn.memoryResult || !insn.result)
            return NO;
        // A float Const only as the sum's init.
        BOOL acc = accInit && isUse(accInit, insn.result.valueId) && insn.opcode == XTIROpConst
                   && insn.operands.count == 1 && insn.operands[0].kind == XTIROperandKindImmF;
        if (!(insn.opcode == XTIROpConst && insn.operands.count == 1 && insn.operands[0].kind == XTIROperandKindImmI) &&
            !acc && !isDead(insn, d) && !(insn.opcode == XTIROpZExt && intConst(insn.operands[0], d, &v)))
            return NO;
        }
    XTIRInsn* t = H.terminator;
    if (guard.opcode != XTIROpICmp || guard.predicate != XTIRICmpULT || guard.operands.count != 2 || !guard.result)
        return NO;
    if (!t || t.opcode != XTIROpCondBranch || t.operands.count != 3 || !isUse(t.operands[0], guard.result.valueId))
        return NO;
    XTIRInsn* iv = nil;
    for (XTIRInsn* phi in H.phiNodes)
        if (phi.result && isUse(guard.operands[0], phi.result.valueId))
            iv = phi;
    BOOL ivI32 = iv && iv.result.type.kind == XTIRTypeKindI32;
    if (!iv || (iv.result.type.kind != XTIRTypeKindU32 && !ivI32) || iv.operands.count != 4)
        return NO;
    XTIRBlock* body = t.operands[1].blockRef;
    XTIRBlock* exitB = t.operands[2].blockRef;
    if (!body || !exitB || body == H || exitB == H)
        return NO;
    // Exactly two incomings: the latch and the preheader.
    XTIRBlock* pre = nil;
    for (NSUInteger i = 0; i < 4; i += 2)
        if (iv.operands[i].blockRef != latch)
            pre = iv.operands[i].blockRef;
    if (!pre || !incoming(iv, latch))
        return NO;
    // The init is 0, or — where the caller takes a start — any value, which
    // the caller checks is made outside the nest.
    int64_t init;
    BOOL zero = intConst(incoming(iv, pre), d, &init) && init == 0;
    if (!zero && !startOut)
        return NO;
    if (startOut)
        *startOut = zero ? nil : incoming(iv, pre);
    if (!isIncOf(incoming(iv, latch), iv.result.valueId, d))
        return NO;
    // An I32 counter (the C/C++ reader types LLVM's i32 as I32) under the ULT
    // guard, by +1, from 0 (or from a U32 start made outside the nest) and
    // below a bound that fits U32, takes the values [start, bound): the same
    // as a U32 counter's, so the kernel's U32 indexing and the loop's I32
    // arithmetic agree (the caller proves the indices stay below 2^31).
    if (ivI32 && !u32Operand(guard.operands[1], d))
        return NO;
    if (ivI32 && !zero && useKind(incoming(iv, pre), d) != XTIRTypeKindU32)
        return NO;
    *i32Out = ivI32;
    *ivOut = iv;
    *boundOut = guard.operands[1];
    *bodyOut = body;
    *exitOut = exitB;
    *preOut = pre;
    return YES;
    }

// The successors named by a block's terminator.
static NSArray<XTIRBlock*>* succs(XTIRBlock* b)
    {
    NSMutableArray* out = [NSMutableArray array];
    for (XTIROperand* o in b.terminator.operands)
        if (o.kind == XTIROperandKindBlock && o.blockRef)
            [out addObject:o.blockRef];
    return out;
    }

// A block whose terminator is `Branch to`.
static BOOL branchesTo(XTIRBlock* b, XTIRBlock* to)
    {
    XTIRInsn* t = b.terminator;
    return t && t.opcode == XTIROpBranch && t.operands.count == 1 && t.operands[0].blockRef == to;
    }

// Every instruction in b is a Const or a ZExt of a constant (loop inits),
// apart from the ones listed.
// Unread instructions too; where scaled is given (a counter), also its
// product with a constant (the row offset i * M clang hoists into the j
// loop's preheader).
static BOOL onlyConstsBesides(XTIRBlock* b, NSArray<XTIRInsn*>* allowed, XTMatMulDefs* d, XTIRInsn* _Nullable scaled)
    {
    for (XTIRInsn* insn in b.instructions)
        {
        if ([allowed indexOfObjectIdenticalTo:insn] != NSNotFound)
            continue;
        if (insn.opcode == XTIROpConst && !insn.memoryResult)
            continue;
        if (isDead(insn, d))
            continue;
        int64_t v;
        if (insn.opcode == XTIROpZExt && !insn.memoryResult && intConst(insn.operands[0], d, &v))
            continue;
        if (scaled && !insn.memoryResult && (insn.opcode == XTIROpShl || insn.opcode == XTIROpMul)
            && insn.operands.count == 2 && isUse(insn.operands[0], scaled.result.valueId)
            && intConst(insn.operands[1], d, &v))
            continue;
        return NO;
        }
    return YES;
    }

// A base reached through a Bitcast (C++'s `float*` from operator new's
// `void*`, or from a std::array's address): the Bitcast, else nil.
static XTIRInsn* baseCast(XTIROperand* o, XTMatMulDefs* d)
    {
    XTIRInsn* bc = defWith(o, XTIROpBitcast, d);
    return (bc && bc.operands.count == 1 && bc.operands[0].kind == XTIROperandKindUse) ? bc : nil;
    }

// `AddrOf %slot` of one of fn's frame slots (a C/C++ local array): the same
// address wherever it is taken.
static XTIRInsn* slotAddr(XTIRFunction* fn, XTIROperand* o, XTMatMulDefs* d)
    {
    XTIRInsn* a = defWith(o, XTIROpAddrOf, d);
    if (!a || a.operands.count != 1 || a.operands[0].kind != XTIROperandKindUse)
        return nil;
    for (XTIRPinnedLocal* p in fn.frameInfo.pinnedLocals)
        if (p.valueId == a.operands[0].valueId)
            return a;
    return nil;
    }

#pragma mark - Recognition

- (nullable XTMatMulCand*)recognise:(XTIRFunction*)fn
    {
    XTMatMulDefs* d = [XTMatMulDefs new];
    d.defOf = [NSMutableDictionary dictionary];
    d.defBlk = [NSMutableDictionary dictionary];
    d.used = [NSMutableSet set];
    d.values = fn.values;
    NSMapTable<XTIRBlock*, NSMutableArray<XTIRBlock*>*>* predsOf =
        [NSMapTable mapTableWithKeyOptions:NSPointerFunctionsObjectPointerPersonality
                              valueOptions:NSPointerFunctionsStrongMemory];
    for (XTIRBlock* bb in fn.blocks)
        {
        NSMutableArray<XTIRInsn*>* all = [NSMutableArray arrayWithArray:bb.phiNodes];
        [all addObjectsFromArray:bb.instructions];
        if (bb.terminator)
            [all addObject:bb.terminator];
        for (XTIRInsn* insn in all)
            {
            if (insn.result)
                {
                d.defOf[@(insn.result.valueId)] = insn;
                d.defBlk[@(insn.result.valueId)] = bb;
                }
            if (insn.memoryResult)
                {
                d.defOf[@(insn.memoryResult.valueId)] = insn;
                d.defBlk[@(insn.memoryResult.valueId)] = bb;
                }
            for (XTIROperand* o in insn.operands)
                if (o.kind == XTIROperandKindUse)
                    [d.used addObject:@(o.valueId)];
            }
        for (XTIRBlock* s in succs(bb))
            {
            NSMutableArray* ps = [predsOf objectForKey:s];
            if (!ps)
                {
                ps = [NSMutableArray array];
                [predsOf setObject:ps forKey:s];
                }
            if (ps.lastObject != bb) // once per predecessor, however many edges
                [ps addObject:bb];
            }
        }
    NSArray<XTIRBlock*>* (^preds)(XTIRBlock*) = ^NSArray<XTIRBlock*>*(XTIRBlock* b) {
      return [predsOf objectForKey:b] ?: @[];
    };
    // A U32 operand: an immediate in range, or a value whose type is U32.
    BOOL (^u32Op)(XTIROperand*) = ^BOOL(XTIROperand* o) {
      int64_t v;
      if (intConst(o, d, &v))
          return v >= 0 && v <= 0xFFFFFFFFLL;
      return o.kind == XTIROperandKindUse && fn.values[@(o.valueId)].type.kind == XTIRTypeKindU32;
    };

    NSUInteger hkIndex = 0;
    for (XTIRBlock* Hk in fn.blocks)
        {
        NSUInteger hb = hkIndex++;
        // ── innermost: k loop with the accumulator phi ──
        if (Hk.phiNodes.count != 2)
            continue;
        // A nest the pass left as a loop (#569).
        NSString* leftKey = Hk.name ?: [NSString stringWithFormat:@"#%lu", (unsigned long)hb];
        if ([self.leftHeaders containsObject:leftKey])
            continue;
        // the latch is the block that loops back; find it from the phis
        XTIRBlock* Bk = nil;
        for (XTIRBlock* p in preds(Hk))
            if (branchesTo(p, Hk) && p != Hk && [succs(p) count] == 1)
                {
                // body: its single successor is Hk and Hk's CondBranch names it
                XTIRInsn* t = Hk.terminator;
                if (t && t.opcode == XTIROpCondBranch && t.operands.count == 3 && t.operands[1].blockRef == p)
                    Bk = p;
                }
        if (!Bk)
            continue;
        XTIRInsn* kPhi;
        XTIROperand* K;
        XTIRBlock *bodyK, *Ek, *Pk;
        BOOL ivI32 = NO;
        if (!countedHeader(Hk, 1, Bk, d, &kPhi, &K, &bodyK, &Ek, &Pk, NULL, nil, &ivI32) || bodyK != Bk)
            continue;
        // Any counter of the nest I32: the C/C++ shape, whose indices and
        // bases are proved below.
        BOOL i32s = ivI32;
        BOOL sawZExt = NO;
        if (preds(Hk).count != 2 || preds(Ek).count != 1 || Ek.phiNodes.count != 0 || Bk.phiNodes.count != 0)
            continue;
        XTIRInsn* sPhi = (Hk.phiNodes[0] == kPhi) ? Hk.phiNodes[1] : Hk.phiNodes[0];
        if (!sPhi.result || sPhi.operands.count != 4)
            continue;
        XTIRTypeKind fk = sPhi.result.type.kind;
        // An integer nest (u32, i32, u64 or i64 elements, Add and Mul) goes
        // to the target's integer kernel, where it has one: arm64's packs the
        // values to bytes or halves when they fit (XTArm64Backend, the integer
        // kernels). The float nest is the original.
        BOOL isInt = (fk == XTIRTypeKindU32 || fk == XTIRTypeKindI32 || fk == XTIRTypeKindU64 || fk == XTIRTypeKindI64);
        if (fk != XTIRTypeKindF32 && fk != XTIRTypeKindF64 && !isInt)
            continue;
        // An i32 sum of i8/u8 products goes to the int8 kernel where the
        // target has one (#154); other integer nests need the integer ones.
        // As the port.
        BOOL byteOk = self.profile.matMulInt8 && fk == XTIRTypeKindI32;
        if (isInt && !self.profile.matMulInts && !byteOk)
            continue;
        int64_t zero;
        if (!incoming(sPhi, Pk) || !incoming(sPhi, Bk))
            continue;
        if (isInt ? !(intConst(incoming(sPhi, Pk), d, &zero) && zero == 0) : !isPlusZero(incoming(sPhi, Pk), d, fk))
            continue;
        // s' = FAdd(s, FMul(x, y)) in either order, in Bk (Add and Mul for ints)
        XTIRInsn* fadd = defWith(incoming(sPhi, Bk), isInt ? XTIROpAdd : XTIROpFAdd, d);
        // An unsigned sum of a mixed-signedness product is added in the
        // signed type: s' = Bitcast(Add(Bitcast(s), Mul)). The bits are the
        // same, so it is the nest of the sum's type.
        XTIRInsn *sumOut = nil, *sumIn = nil;
        XTIRTypeKind mk = fk;
        if (!fadd && isInt)
            {
            sumOut = sameWidthBitcast(incoming(sPhi, Bk), fk, d);
            fadd = sumOut ? defWith(sumOut.operands[0], XTIROpAdd, d) : nil;
            if (fadd)
                mk = fadd.result.type.kind;
            }
        if (!fadd || fadd.operands.count != 2 || d.defBlk[@(fadd.result.valueId)] != Bk)
            continue;
        if (sumOut && d.defBlk[@(sumOut.result.valueId)] != Bk)
            continue;
        XTIROperand* prodOp = nil;
        for (NSUInteger q = 0; q < 2 && !prodOp; q++)
            {
            XTIROperand* sOp = fadd.operands[q];
            XTIRInsn* in = sumOut ? defWith(sOp, XTIROpBitcast, d) : nil;
            if (in && (in.operands.count != 1 || in.result.type.kind != mk))
                in = nil;
            if (sumOut ? (in && isUse(in.operands[0], sPhi.result.valueId) && d.defBlk[@(in.result.valueId)] == Bk)
                       : isUse(sOp, sPhi.result.valueId))
                {
                prodOp = fadd.operands[1 - q];
                sumIn = in;
                }
            }
        XTIRInsn* fmul = prodOp ? defWith(prodOp, isInt ? XTIROpMul : XTIROpFMul, d) : nil;
        if (!fmul || fmul.operands.count != 2 || d.defBlk[@(fmul.result.valueId)] != Bk)
            continue;
        // A load of the other signedness at the same width arrives through a
        // Bitcast (u32 × i32): the product's low 32 (64) bits are the same
        // either way, so the nest is the kernel of the sum's type.
        XTIRInsn* cast0 = isInt ? sameWidthCast(fmul.operands[0], mk, d) : nil;
        XTIRInsn* cast1 = isInt ? sameWidthCast(fmul.operands[1], mk, d) : nil;
        // Both factors byte loads widened to the i32 sum: the int8 kernel,
        // named by each one's signedness (A's first).
        XTIRInsn* ext0 = byteOk && !sumOut ? byteExt(fmul.operands[0], mk, d) : nil;
        XTIRInsn* ext1 = byteOk && !sumOut ? byteExt(fmul.operands[1], mk, d) : nil;
        BOOL bytes = ext0 && ext1;
        if (bytes)
            {
            cast0 = ext0;
            cast1 = ext1;
            }
        else if (!self.profile.matMulInts && isInt)
            continue;
        // Both factors bf16 loads widened to the f32 sum: the bf16 kernel. The
        // unpack's value is its operand 1 (0 is the callee).
        BOOL halves = NO;
        if (!isInt && fk == XTIRTypeKindF32 && self.profile.matMulBf16)
            {
            XTIRInsn* u0 = bf16Unpack(fmul.operands[0], d, self.curModule);
            XTIRInsn* u1 = bf16Unpack(fmul.operands[1], d, self.curModule);
            if (u0 && u1)
                {
                cast0 = u0;
                cast1 = u1;
                halves = YES;
                }
            }
        NSUInteger srcAt = halves ? 1 : 0;
        XTIRInsn* l0 = defWith(cast0 ? cast0.operands[srcAt] : fmul.operands[0], XTIROpLoad, d);
        XTIRInsn* l1 = defWith(cast1 ? cast1.operands[srcAt] : fmul.operands[1], XTIROpLoad, d);
        if (!l0 || !l1 || l0 == l1 || d.defBlk[@(l0.result.valueId)] != Bk || d.defBlk[@(l1.result.valueId)] != Bk)
            continue;
        if ((cast0 && d.defBlk[@(cast0.result.valueId)] != Bk) || (cast1 && d.defBlk[@(cast1.result.valueId)] != Bk))
            continue;
        if ((!cast0 && l0.result.type.kind != mk) || (!cast1 && l1.result.type.kind != mk))
            continue;
        XTIRInsn* ea0 = defWith(l0.operands[0], XTIROpElementAddr, d);
        XTIRInsn* ea1 = defWith(l1.operands[0], XTIROpElementAddr, d);
        if (!ea0 || !ea1 || ea0.operands.count != 2 || ea1.operands.count != 2)
            continue;
        // A-like: index = Mul(row, lda) + k.  B-like: index = Mul(k, ldb) + col.
        XTIRValueId kv = kPhi.result.valueId;
        XTIRInsn *mul0, *mul1;
        XTIROperand *add0, *add1;
        if (!splitIndex(ea0.operands[1], d, &mul0, &add0, &sawZExt) || !splitIndex(ea1.operands[1], d, &mul1, &add1, &sawZExt))
            continue;
        XTIRInsn *eaA, *eaB, *mulA, *mulB, *loadA, *loadB;
        XTIROperand* bCol;
        if (isUse(add0, kv) && mulOther(mul1, kv, d) && !isUse(add1, kv))
            {
            eaA = ea0, mulA = mul0, loadA = l0;
            eaB = ea1, mulB = mul1, loadB = l1, bCol = add1;
            }
        else if (isUse(add1, kv) && mulOther(mul0, kv, d) && !isUse(add0, kv))
            {
            eaA = ea1, mulA = mul1, loadA = l1;
            eaB = ea0, mulB = mul0, loadB = l0, bCol = add0;
            }
        else
            continue;
        XTIROperand* ldb = mulOther(mulB, kv, d);
        // A base's Bitcast may sit in the k body (C++: the vector's data
        // pointer cast at each access); its source is checked below.
        XTIRInsn* bcA = baseCast(eaA.operands[0], d);
        XTIRInsn* bcB = baseCast(eaB.operands[0], d);
        // Bk holds exactly: the two loads, their ElementAddrs, the products and
        // the k increment, plus index arithmetic and constants (nothing that
        // writes memory or calls).
        BOOL bkClean = YES;
        for (XTIRInsn* insn in Bk.instructions)
            {
            if (insn == loadA || insn == loadB || (cast0 && insn == cast0) || (cast1 && insn == cast1)
                || (sumIn && insn == sumIn) || (sumOut && insn == sumOut) || (bcA && insn == bcA) || (bcB && insn == bcB))
                continue;
            if (insn.memoryResult)
                {
                bkClean = NO;
                break;
                }
            switch (insn.opcode)
                {
            case XTIROpConst:
            case XTIROpZExt:
            case XTIROpAdd:
            case XTIROpMul:
            case XTIROpShl:
            case XTIROpTrunc:
            case XTIROpAddrOf:
            case XTIROpElementAddr:
            case XTIROpFMul:
            case XTIROpFAdd:
                break;
            default:
                bkClean = NO;
                break;
                }
            if (!bkClean)
                break;
            }
        if (!bkClean || !branchesTo(Bk, Hk))
            continue;
        // Ek: Store s to C[Mul(row, ldc) + col]; then the j increment; Branch Hj.
        XTIRInsn* store = nil;
        for (XTIRInsn* insn in Ek.instructions)
            if (insn.opcode == XTIROpStore)
                {
                if (store)
                    {
                    store = nil;
                    break;
                    }
                store = insn;
                }
        if (!store || store.operands.count != 3 || !isUse(store.operands[1], sPhi.result.valueId))
            continue;
        XTIRInsn* eaC = defWith(store.operands[0], XTIROpElementAddr, d);
        XTIRInsn* mulC;
        XTIROperand* cCol;
        if (!eaC || eaC.operands.count != 2 || !splitIndex(eaC.operands[1], d, &mulC, &cCol, &sawZExt))
            continue;
        XTIRBlock* Hj = succs(Ek).count == 1 ? succs(Ek)[0] : nil;
        if (!Hj || !branchesTo(Ek, Hj))
            continue;
        // Everything else in Ek is index arithmetic / constants / the j increment.
        XTIRInsn* bcC = baseCast(eaC.operands[0], d);
        BOOL ekClean = YES;
        for (XTIRInsn* insn in Ek.instructions)
            {
            if (insn == store || (bcC && insn == bcC))
                continue;
            if (insn.memoryResult ||
                !(insn.opcode == XTIROpConst || insn.opcode == XTIROpZExt || insn.opcode == XTIROpAdd ||
                  insn.opcode == XTIROpMul || insn.opcode == XTIROpShl || insn.opcode == XTIROpTrunc ||
                  insn.opcode == XTIROpAddrOf ||
                  insn.opcode == XTIROpElementAddr))
                {
                ekClean = NO;
                break;
                }
            }
        if (!ekClean)
            continue;

        // ── middle: j loop ──
        XTIRInsn* jPhi;
        XTIROperand* N;
        XTIRBlock *Bj, *Ej, *Pj;
        // The j header may be the k loop's preheader too (clang's -O1 IR): then
        // it holds the sum's init.
        XTIROperand* accIn = incoming(sPhi, Pk);
        if (!countedHeader(Hj, 0, Ek, d, &jPhi, &N, &Bj, &Ej, &Pj, NULL,
                           (Pk == Hj && accIn.kind == XTIROperandKindUse) ? accIn : nil, &ivI32))
            continue;
        i32s = i32s || ivI32;
        // No k preheader: the j header branches straight into the k header.
        BOOL direct = Pk == Hj && Bj == Hk;
        if (!direct && (Bj != Pk || !branchesTo(Bj, Hk) || Bj.phiNodes.count != 0 || preds(Bj).count != 1))
            continue;
        if (preds(Hj).count != 2 || preds(Ej).count != 1 || Ej.phiNodes.count != 0)
            continue;
        if (!direct && !onlyConstsBesides(Bj, @[], d, nil))
            continue;
        if (!isUse(bCol, jPhi.result.valueId) || !isUse(cCol, jPhi.result.valueId))
            continue;

        // ── outer: i loop ──
        XTIRBlock* Hi = succs(Ej).count == 1 ? succs(Ej)[0] : nil;
        if (!Hi || !branchesTo(Ej, Hi))
            continue;
        // The i loop may start anywhere: a matrix product in a `par` block
        // runs rows lo..hi of it.
        XTIRInsn* iPhi;
        XTIROperand* M;
        XTIROperand* iStart = nil;
        XTIRBlock *Bi, *Ei, *Pi;
        if (!countedHeader(Hi, 0, Ej, d, &iPhi, &M, &Bi, &Ei, &Pi, &iStart, nil, &ivI32))
            continue;
        i32s = i32s || ivI32;
        if (Bi != Pj || !branchesTo(Bi, Hj) || Bi.phiNodes.count != 0 || preds(Bi).count != 1 ||
            preds(Hi).count != 2 || preds(Ei).count != 1 || Ei.phiNodes.count != 0)
            continue;
        if (!onlyConstsBesides(Bi, @[], d, iPhi) || !branchesTo(Pi, Hi) || Pi == Hi)
            continue;
        // Ej: only the i increment (and constants, and unread instructions).
        BOOL ejClean = YES;
        for (XTIRInsn* insn in Ej.instructions)
            if (!isDead(insn, d) && (insn.memoryResult || !(insn.opcode == XTIROpConst || insn.opcode == XTIROpZExt || insn.opcode == XTIROpAdd)))
                ejClean = NO;
        if (!ejClean)
            continue;
        XTIRValueId iv = iPhi.result.valueId;
        XTIROperand* lda = mulOther(mulA, iv, d);
        XTIROperand* ldc = mulOther(mulC, iv, d);
        if (!lda || !ldc || !ldb)
            continue;

        // ── invariance: every input is defined outside the nest ──
        NSArray<XTIRBlock*>* nest = @[ Hi, Bi, Hj, Bj, Hk, Bk, Ek, Ej ];
        BOOL (^outside)(XTIROperand*) = ^BOOL(XTIROperand* o) {
          int64_t v;
          if (intConst(o, d, &v))
              return YES; // a constant is invariant wherever it is spelled
          if (globalAddr(o, d))
              return YES; // so is a global's address; the call takes its own
          if (o.kind != XTIROperandKindUse)
              return NO;
          XTIRBlock* b = d.defBlk[@(o.valueId)];
          return !b || [nest indexOfObjectIdenticalTo:b] == NSNotFound;
        };
        XTIROperand *Aop = eaA.operands[0], *Bop = eaB.operands[0], *Cop = eaC.operands[0];
        // In the C/C++ shape a base may be a Bitcast made in the nest (of a
        // value made outside it, or of a global's or a frame slot's address,
        // taken anywhere): the call re-makes it.
        XTIROperand* rA = (i32s && bcA) ? bcA.operands[0] : Aop;
        XTIROperand* rB = (i32s && bcB) ? bcB.operands[0] : Bop;
        XTIROperand* rC = (i32s && bcC) ? bcC.operands[0] : Cop;
        NSArray<XTIROperand*>* inputs = @[ M, N, K, lda, ldb, ldc, rA, rB, rC ];
        BOOL inv = YES;
        for (NSUInteger q = 0; q < inputs.count; q++)
            if (!outside(inputs[q]) && !(i32s && q >= 6 && slotAddr(fn, inputs[q], d)))
                inv = NO;
        if (iStart && (!outside(iStart) || !u32Op(iStart)))
            inv = NO;
        if (!inv)
            continue;
        BOOL u32s = YES;
        for (XTIROperand* o in @[ M, N, K, lda, ldb, ldc ])
            if (!u32Op(o))
                u32s = NO;
        if (!u32s)
            continue;
        // The three bases point at the element type (A and B at their loads',
        // which differs from C's only in signedness).
        BOOL ptrs = YES;
        NSArray<XTIRInsn*>* eas = @[ eaA, eaB, eaC ];
        XTIRTypeKind kinds[3] = { loadA.result.type.kind, loadB.result.type.kind, fk };
        for (NSUInteger q = 0; q < 3; q++)
            if (eas[q].result.type.kind != XTIRTypeKindPtr || eas[q].result.type.pointeeType.kind != kinds[q])
                ptrs = NO;
        if (!ptrs)
            continue;

        if ((i32s || sawZExt) && ![self cShapeProved:fn inputs:inputs defs:d])
            continue;

        // ── no value made in the nest is read outside it (memory aside) ──
        NSMutableSet<NSNumber*>* made = [NSMutableSet set];
        for (XTIRBlock* b in nest)
            {
            for (XTIRInsn* insn in b.phiNodes)
                if (insn.result)
                    [made addObject:@(insn.result.valueId)];
            for (XTIRInsn* insn in b.instructions)
                if (insn.result)
                    [made addObject:@(insn.result.valueId)];
            }
        BOOL escapes = NO;
        for (XTIRBlock* b in fn.blocks)
            {
            if ([nest indexOfObjectIdenticalTo:b] != NSNotFound)
                continue;
            NSMutableArray<XTIRInsn*>* all = [NSMutableArray arrayWithArray:b.phiNodes];
            [all addObjectsFromArray:b.instructions];
            if (b.terminator)
                [all addObject:b.terminator];
            for (XTIRInsn* insn in all)
                for (XTIROperand* o in insn.operands)
                    if (o.kind == XTIROperandKindUse && [made containsObject:@(o.valueId)])
                        escapes = YES;
            }
        if (escapes)
            continue;

        XTMatMulCand* c = [XTMatMulCand new];
        c.kHeader = leftKey;
        c.acc = fadd && fadd.opcode == XTIROpFAdd ? fadd : nil;
        c.preheader = Pi;
        c.header = Hi;
        c.exit = Ei;
        c.f64 = (fk == XTIRTypeKindF64);
        c.elem = fk == XTIRTypeKindF64 ? @"f64" : fk == XTIRTypeKindF32 ? @"f32" : fk == XTIRTypeKindU32 ? @"u32"
               : fk == XTIRTypeKindI32 ? @"i32" : fk == XTIRTypeKindU64 ? @"u64" : @"i64";
        if (halves)
            c.elem = @"bf16";
        else if (bytes)
            {
            XTIRInsn* extA = loadA == l0 ? cast0 : cast1;
            XTIRInsn* extB = loadA == l0 ? cast1 : cast0;
            c.elem = [NSString stringWithFormat:@"%@%@", extA.opcode == XTIROpSExt ? @"s8" : @"u8",
                                                         extB.opcode == XTIROpSExt ? @"s8" : @"u8"];
            }
        c.M = M, c.N = N, c.K = K;
        c.lda = lda, c.ldb = ldb, c.ldc = ldc;
        c.A = Aop, c.B = Bop, c.C = Cop;
        c.addrA = globalAddr(rA, d);
        c.addrB = globalAddr(rB, d);
        c.addrC = globalAddr(rC, d);
        if (i32s && !c.addrA)
            c.addrA = slotAddr(fn, rA, d);
        if (i32s && !c.addrB)
            c.addrB = slotAddr(fn, rB, d);
        if (i32s && !c.addrC)
            c.addrC = slotAddr(fn, rC, d);
        c.castA = i32s ? bcA : nil;
        c.castB = i32s ? bcB : nil;
        c.castC = i32s ? bcC : nil;
        c.start = iStart;
        c.ptrType = eaA.result.type;
        NSMutableArray<NSNumber*>* cv = [NSMutableArray array];
        for (XTIROperand* o in @[ M, N, K, lda, ldb, ldc ])
            {
            int64_t v;
            [cv addObject:@(intConst(o, d, &v) ? v : -1)];
            }
        c.consts = cv;
        // The memory state on entry: the last memory result in the preheader,
        // else what the A load reads.
        BOOL haveMem = loadA.operands.count > 1 && loadA.operands[1].kind == XTIROperandKindUse;
        XTIRValueId mem = haveMem ? loadA.operands[1].valueId : 0;
        for (XTIRInsn* insn in Pi.instructions)
            if (insn.memoryResult)
                {
                mem = insn.memoryResult.valueId;
                haveMem = YES;
                }
        if (!haveMem)
            continue;
        c.memIn = mem;
        return c;
        }
    return nil;
    }

// The object a base points into, for telling C's from A's and B's: 1 a global
// (key: its symbol), 2 a frame slot (its value), 3 the result of its own
// operator new call (that value); 0 anything else.
- (NSUInteger)objectOf:(XTIROperand*)root fn:(XTIRFunction*)fn defs:(XTMatMulDefs*)d key:(int64_t*)key
    {
    XTIRInsn* g = globalAddr(root, d);
    if (g)
        {
        *key = (int64_t)g.operands[0].symbolId;
        return 1;
        }
    XTIRInsn* sl = slotAddr(fn, root, d);
    if (sl)
        {
        *key = sl.operands[0].valueId;
        return 2;
        }
    if (root.kind != XTIROperandKindUse)
        return 0;
    XTIRInsn* c = d.defOf[@(root.valueId)];
    if (!c || c.opcode != XTIROpCall || !c.result || c.result.valueId != root.valueId || c.operands.count < 1)
        return 0;
    XTIROperand* callee = c.operands[0];
    if (callee.kind != XTIROperandKindSym || callee.symbolId >= self.curModule.symbols.count)
        return 0;
    NSString* name = self.curModule.symbols[callee.symbolId].name;
    if (![name isEqualToString:@"_Znwm"] && ![name isEqualToString:@"_Znam"])
        return 0;
    *key = root.valueId;
    return 3;
    }

// Two bases into distinct objects: two different globals, two different frame
// slots, two operator new results (separate allocations while both live), or
// objects of two different kinds.
static BOOL distinctObjects(NSUInteger ka, int64_t a, NSUInteger kb, int64_t b)
    {
    if (ka == 0 || kb == 0)
        return NO;
    return ka != kb || a != b;
    }

// The C/C++ shape (I32 counters, I32 indices, clang's `zext nneg`) is the
// kernel's U32 one only when every index stays below 2^31: then no I32 step
// wraps and each index is non-negative, so its ZExt (or its I32 value) is the
// U32 index the kernel computes. With [0, bound) counters the largest is
// (rows - 1) * stride + cols - 1, so the sizes and strides must be constants.
// The bases must point into objects the nest provably does not write through
// A or B: C's object distinct from A's and from B's (globals, frame slots,
// operator new results). As the port.
- (BOOL)cShapeProved:(XTIRFunction*)fn inputs:(NSArray<XTIROperand*>*)inputs defs:(XTMatMulDefs*)d
    {
    int64_t v[6];
    for (NSUInteger i = 0; i < 6; i++)
        {
        int64_t c;
        if (!intConst(inputs[i], d, &c) || c < 0 || c >= 0x80000000LL)
            return NO;
        v[i] = c;
        }
    int64_t lim = 0x80000000LL;
    if (v[0] > 0 && v[1] > 0 && v[2] > 0
        && ((v[0] - 1) * v[3] + v[2] - 1 >= lim || (v[2] - 1) * v[4] + v[1] - 1 >= lim
            || (v[0] - 1) * v[5] + v[1] - 1 >= lim))
        return NO;
    int64_t oA = 0, oB = 0, oC = 0;
    NSUInteger kA = [self objectOf:inputs[6] fn:fn defs:d key:&oA];
    NSUInteger kB = [self objectOf:inputs[7] fn:fn defs:d key:&oB];
    NSUInteger kC = [self objectOf:inputs[8] fn:fn defs:d key:&oC];
    return kA != 0 && kB != 0 && distinctObjects(kC, oC, kA, oA) && distinctObjects(kC, oC, kB, oB);
    }

#pragma mark - Rewrite

- (XTIRValueId)value:(XTIRType*)ty in:(XTIRBlock*)P fn:(XTIRFunction*)fn
                  op:(XTIROpcode)op operands:(NSArray<XTIROperand*>*)ops
    {
    XTIRValueId rid = [fn allocateValueId];
    XTIRValue* res = [[XTIRValue alloc] initWithValueId:rid
                                                   type:ty
                                                defSite:[[XTIRDefSite alloc] initWithBlock:P insnIndex:P.instructions.count]];
    [fn registerValue:res];
    [P.instructions addObject:[[XTIRInsn alloc] initWithOpcode:op result:res operands:ops dbgLoc:nil]];
    return rid;
    }

// A U32 operand as a value in P: a constant (an immediate, or a Const however
// it is spelled and wherever it is defined) becomes a fresh `Const #v:U32`
// here; any other value is used as it is.
- (XTIROperand*)u32Value:(XTIROperand*)o konst:(NSNumber*)k in:(XTIRBlock*)P fn:(XTIRFunction*)fn
    {
    if (k.longLongValue < 0)
        return o;
    XTIRType* u32 = [XTIRType u32Type];
    return [XTIROperand useWithValueId:[self value:u32 in:P fn:fn op:XTIROpConst
                                          operands:@[ [XTIROperand immIWithType:u32 value:k.longLongValue] ]]];
    }

- (XTIROperand*)addrOf:(XTIRInsn*)a in:(XTIRBlock*)P fn:(XTIRFunction*)fn
    {
    return [XTIROperand useWithValueId:[self value:a.result.type in:P fn:fn op:XTIROpAddrOf operands:@[ a.operands[0] ]]];
    }

// A base as a value in P: the address re-taken, else the Bitcast's source,
// else the base as it is; then the Bitcast re-made.
- (XTIROperand*)retake:(nullable XTIRInsn*)addr cast:(nullable XTIRInsn*)cast base:(XTIROperand*)base
                    in:(XTIRBlock*)P fn:(XTIRFunction*)fn
    {
    XTIROperand* x = addr ? [self addrOf:addr in:P fn:fn] : (cast ? cast.operands[0] : base);
    if (cast)
        x = [XTIROperand useWithValueId:[self value:cast.result.type in:P fn:fn op:XTIROpBitcast operands:@[ x ]]];
    return x;
    }

- (void)apply:(XTMatMulCand*)c inFunction:(XTIRFunction*)fn module:(XTIRModule*)mod
    {
    XTIRBlock* P = c.preheader;
    // Under speed the `_fast` kernel fuses each multiply into its add (FMOPA,
    // fma32, fmla), and the nest it stands in for is its fallback (a NaN in
    // C): the nest fuses too, so the two give one answer. Under accuracy the
    // checked kernel multiplies and then adds, and the nest does not fuse
    // (#844). arm64's kernels only: x86-64's multiplies then adds, as its loop
    // does.
    BOOL speed = c.header.name && [fn.speedLoopHeaders containsObject:c.header.name];
    // C's `contract` sum asks for the fused kernel, as speed does.
    BOOL fused = speed || (c.acc && c.acc.predicate == XTIRFpContract);
    if (speed && c.acc && ([self.profile.matMulPrefix hasPrefix:@"__xt_sme_"]
                           || [self.profile.matMulPrefix hasPrefix:@"__xt_neon_"]
                           || [self.profile.matMulPrefix hasPrefix:@"__xt_x86_"]))
        c.acc.predicate = XTIRFpContract;
    XTIRType* u64 = [XTIRType u64Type];
    NSString* name = [NSString stringWithFormat:@"%@%@%@", self.profile.matMulPrefix, c.elem,
                                                 self.profile.matMulSuffix ?: @""];
    // Under `:goal(speed)` (the i loop's header was lowered as one), the
    // target's kernel that may skip its exactness check, where it has one:
    // arm64's skips the NaN check of C (only NaN payloads can differ). An
    // integer kernel has no check to skip.
    BOOL isFloat = [c.elem hasPrefix:@"f"] || [c.elem hasPrefix:@"b"];
    if (isFloat && self.profile.matMulFastSuffix && fused)
        name = [name stringByAppendingString:self.profile.matMulFastSuffix];
    XTIRSymbol* sym = [mod symbolForName:name];
    if (!sym)
        {
        sym = [XTIRSymbol runtimeHelperWithName:name
                                     clobberSet:[[XTIRClobberSet alloc] initWithClobberedNames:@[]]
                                       mayAlloc:NO
                                       mayThrow:NO];
        sym.attributes = @{@"cloaked" : @NO, @"banked" : @NO, @"variadic" : @NO};
        [mod addSymbol:sym];
        }
    XTIRSymbolId sid = [mod.symbols indexOfObjectIdenticalTo:sym];

    // M | N << 32 as one U64.
    XTIROperand* M = [self u32Value:c.M konst:c.consts[0] in:P fn:fn];
    // An i loop from `s`: the kernel runs its M - s rows (none when s >= M),
    // from A and C advanced by s rows (below).
    XTIROperand* S = c.start;
    if (S)
        {
        XTIRType* u32 = [XTIRType u32Type];
        XTIRValueId lt = [fn allocateValueId];
        XTIRValue* ltv = [[XTIRValue alloc] initWithValueId:lt
                                                       type:[XTIRType boolType]
                                                    defSite:[[XTIRDefSite alloc] initWithBlock:P insnIndex:P.instructions.count]];
        [fn registerValue:ltv];
        [P.instructions addObject:[[XTIRInsn alloc] initWithOpcode:XTIROpICmp
                                                            result:ltv
                                                          operands:@[ S, M ]
                                                         predicate:(uint8_t)XTIRICmpULT
                                                            dbgLoc:nil]];
        XTIRValueId rows = [self value:u32 in:P fn:fn op:XTIROpSub operands:@[ M, S ]];
        XTIRValueId none = [self value:u32 in:P fn:fn op:XTIROpConst
                              operands:@[ [XTIROperand immIWithType:u32 value:0] ]];
        M = [XTIROperand useWithValueId:[self value:u32 in:P fn:fn op:XTIROpSelect
                                              operands:@[ [XTIROperand useWithValueId:lt], [XTIROperand useWithValueId:rows],
                                                          [XTIROperand useWithValueId:none] ]]];
        }
    XTIROperand* N = [self u32Value:c.N konst:c.consts[1] in:P fn:fn];
    XTIRValueId zm = [self value:u64 in:P fn:fn op:XTIROpZExt operands:@[ M ]];
    XTIRValueId zn = [self value:u64 in:P fn:fn op:XTIROpZExt operands:@[ N ]];
    XTIRValueId sh = [self value:u64 in:P fn:fn op:XTIROpShl
                        operands:@[ [XTIROperand useWithValueId:zn], [XTIROperand immIWithType:u64 value:32] ]];
    XTIRValueId mn = [self value:u64 in:P fn:fn op:XTIROpOr
                        operands:@[ [XTIROperand useWithValueId:zm], [XTIROperand useWithValueId:sh] ]];
    // One at a time, in this order: value ids are allocated as they are made,
    // and the port has to make them in the same order.
    XTIROperand* K = [self u32Value:c.K konst:c.consts[2] in:P fn:fn];
    XTIROperand* lda = [self u32Value:c.lda konst:c.consts[3] in:P fn:fn];
    XTIROperand* ldb = [self u32Value:c.ldb konst:c.consts[4] in:P fn:fn];
    XTIROperand* ldc = [self u32Value:c.ldc konst:c.consts[5] in:P fn:fn];
    // A global's address taken inside the nest is taken again here, A then B
    // then C, so the call reads no value the nest defines.
    // A base's Bitcast made in the nest is made again here after it.
    XTIROperand* A = [self retake:c.addrA cast:c.castA base:c.A in:P fn:fn];
    XTIROperand* B = [self retake:c.addrB cast:c.castB base:c.B in:P fn:fn];
    XTIROperand* Cb = [self retake:c.addrC cast:c.castC base:c.C in:P fn:fn];
    if (S)
        {
        XTIRType* u32 = [XTIRType u32Type];
        XTIRValueId offA = [self value:u32 in:P fn:fn op:XTIROpMul operands:@[ S, lda ]];
        A = [XTIROperand useWithValueId:[self value:c.ptrType in:P fn:fn op:XTIROpElementAddr
                                              operands:@[ A, [XTIROperand useWithValueId:offA] ]]];
        XTIRValueId offC = [self value:u32 in:P fn:fn op:XTIROpMul operands:@[ S, ldc ]];
        // C's elements are A's, except in an int8 nest: i32 sums of bytes.
        XTIRType* cPtr = [c.elem characterAtIndex:1] == '8' ? [XTIRType ptrToType:[XTIRType i32Type] window:XTIRWindowUnbanked]
                       : [c.elem hasPrefix:@"b"] ? [XTIRType ptrToType:[XTIRType f32Type] window:XTIRWindowUnbanked]
                                                 : c.ptrType;
        Cb = [XTIROperand useWithValueId:[self value:cPtr in:P fn:fn op:XTIROpElementAddr
                                               operands:@[ Cb, [XTIROperand useWithValueId:offC] ]]];
        }
    // A float nest from row 0 in a module that has the par runtime goes
    // through its matrix driver (ParGemm.xc), given the kernel's address: it
    // calls the kernel on tiles of C, on the par runtime's threads. A nest
    // that starts at a par tile's row is already one thread's share.
    // Its symbol is there when the program has the runtime: compiled in (and
    // kept by dead-function-elim for this pass) or in libRuntime.
    XTIRSymbol* driver = ([c.elem hasPrefix:@"f"] && !S) ? [mod symbolForName:@"ParGemm$drive"] : nil;
    NSArray<XTIROperand*>* args;
    if (driver)
        {
        XTIRType* vp = [XTIRType ptrToType:[XTIRType voidType] window:XTIRWindowUnbanked];
        XTIROperand* kaddr = [XTIROperand useWithValueId:[self value:vp in:P fn:fn op:XTIROpAddrOf
                                                              operands:@[ [XTIROperand symWithSymbolId:sid] ]]];
        // The element's bytes; plus 512 (the driver's `vec`, bit 1 above the
        // size) where the kernel is arm64's checked, accuracy entry: that is
        // the unfused NEON kernel on the cores' own vector units (#844), so
        // the driver sizes its threads and tiles for NEON, not for the matrix
        // unit the fast entry selects. As the port.
        NSString* kname = mod.symbols[sid].name;
        BOOL vecK = ([kname hasPrefix:@"__xt_sme_gemm_"] || [kname hasPrefix:@"__xt_neon_gemm_"]) && ![kname hasSuffix:@"_fast"];
        XTIROperand* esz = [self u32Value:[XTIROperand immIWithType:[XTIRType u32Type] value:0]
                                    konst:@(([c.elem isEqualToString:@"f64"] ? 8 : 4) + (vecK ? 512 : 0)) in:P fn:fn];
        args = @[
            [XTIROperand symWithSymbolId:[mod.symbols indexOfObjectIdenticalTo:driver]], kaddr, A, B, Cb,
            [XTIROperand useWithValueId:mn], K, lda, ldb, ldc, esz, [XTIROperand useWithValueId:c.memIn]
        ];
        }
    else
        args = @[
            [XTIROperand symWithSymbolId:sid], A, B, Cb, [XTIROperand useWithValueId:mn], K, lda, ldb, ldc,
            [XTIROperand useWithValueId:c.memIn]
        ];
    XTIRValueId doneId = [fn allocateValueId];
    XTIRValue* done = [[XTIRValue alloc] initWithValueId:doneId
                                                    type:[XTIRType boolType]
                                                 defSite:[[XTIRDefSite alloc] initWithBlock:P insnIndex:P.instructions.count]];
    [fn registerValue:done];
    XTIRValueId memId = [fn allocateValueId];
    XTIRValue* memRes = [[XTIRValue alloc] initWithValueId:memId
                                                      type:[XTIRType memoryType]
                                                   defSite:[[XTIRDefSite alloc] initWithBlock:P insnIndex:P.instructions.count]];
    [fn registerValue:memRes];
    XTIRInsn* call = [[XTIRInsn alloc] initWithOpcode:XTIROpCall
                                               result:done
                                             operands:args
                                             callConv:[XTIRCallConv standard]
                                               dbgLoc:nil];
    call.memoryResult = memRes;
    [P.instructions addObject:call];

    // Branch to the nest's exit when the kernel did the work, else into the nest.
    XTIRInsn* br = [[XTIRInsn alloc] initWithOpcode:XTIROpCondBranch
                                             result:nil
                                           operands:@[ [XTIROperand useWithValueId:doneId], [XTIROperand blockWithRef:c.exit],
                                                       [XTIROperand blockWithRef:c.header] ]
                                             dbgLoc:nil];
    [P resetTerminator];
    [P setTerminator:br];
    }

@end
