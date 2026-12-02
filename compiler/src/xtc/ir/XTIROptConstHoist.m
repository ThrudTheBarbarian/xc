#import "XTIROptConstHoist.h"
#import "XTIROptTargetProfile.h"
#import "XTIRModule.h"
#import "XTIRFunction.h"
#import "XTIRBlock.h"
#import "XTIRInsn.h"
#import "XTIROperand.h"
#import "XTIROpcode.h"
#import "XTIRValue.h"
#import "XTIRType.h"
#import "XTIRLayout.h"


// Does `a` dominate `b`? By definition: every path from the entry to `b` goes
// through `a`, i.e. `b` is unreachable from the entry once `a` is removed.
//
// Written out here rather than taken from XTIRDominators because the PORT has
// a different dominator implementation, and the two disagreed on real
// functions — which showed up as five new opt-diff divergences. One definition,
// spelled the same way on both sides, is worth more here than a shared one
// that is only nearly shared.
static BOOL chDominates(XTIRFunction* fn, XTIRBlock* a, XTIRBlock* b)
    {
    if (a == b)
        return YES;
    if (fn.blocks.count == 0)
        return NO;
    XTIRBlock* entry = fn.blocks[0];
    if (a == entry)
        return YES;
    NSMutableSet<NSValue*>* seen = [NSMutableSet set];
    NSMutableArray<XTIRBlock*>* work = [NSMutableArray arrayWithObject:entry];
    [seen addObject:[NSValue valueWithNonretainedObject:entry]];
    while (work.count)
        {
        XTIRBlock* n = work.lastObject;
        [work removeLastObject];
        if (n == a)
            continue;                    // removed: do not go through it
        if (!n.terminator)
            continue;
        for (XTIROperand* o in n.terminator.operands)
            {
            if (o.kind != XTIROperandKindBlock || !o.blockRef)
                continue;
            NSValue* k = [NSValue valueWithNonretainedObject:o.blockRef];
            if ([seen containsObject:k])
                continue;
            [seen addObject:k];
            [work addObject:o.blockRef];
            }
        }
    return ![seen containsObject:[NSValue valueWithNonretainedObject:b]];
    }

// Is `b` on a cycle: can it reach itself through its successors?
static BOOL chOnCycle(XTIRBlock* b)
    {
    if (!b.terminator)
        return NO;
    NSMutableSet<NSValue*>* seen = [NSMutableSet set];
    NSMutableArray<XTIRBlock*>* work = [NSMutableArray array];
    for (XTIROperand* o in b.terminator.operands)
        {
        if (o.kind != XTIROperandKindBlock || !o.blockRef)
            continue;
        NSValue* k = [NSValue valueWithNonretainedObject:o.blockRef];
        if ([seen containsObject:k])
            continue;
        [seen addObject:k];
        [work addObject:o.blockRef];
        }
    while (work.count)
        {
        XTIRBlock* n = work.lastObject;
        [work removeLastObject];
        if (n == b)
            return YES;
        if (!n.terminator)
            continue;
        for (XTIROperand* o in n.terminator.operands)
            {
            if (o.kind != XTIROperandKindBlock || !o.blockRef)
                continue;
            NSValue* k = [NSValue valueWithNonretainedObject:o.blockRef];
            if ([seen containsObject:k])
                continue;
            [seen addObject:k];
            [work addObject:o.blockRef];
            }
        }
    return NO;
    }

@implementation XTIROptConstHoist

- (NSString*)passName
    {
    return @"const-hoist";
    }
- (NSInteger)minOptLevel
    {
    return 2;
    }

- (BOOL)runOnModule:(XTIRModule*)mod
             errors:(NSMutableArray<NSString*>* _Nullable* _Nullable)outErrors
    {
    (void)outErrors;
    for (XTIRFunction* fn in mod.functions)
        {
        if (!getenv("XTNODEDUPE")) [self runOnFunction:fn module:mod];
        if (!getenv("XTNOMULHOIST")) [self hoistMulImmediates:fn];
        if (self.profile.hoistsWideCmpImm) [self hoistCmpImmediates:fn];
        }
    return YES;
    }

// arm64 has no immediate form of `mul`, so every `x * K` in a loop body pays a
// `mov wS, #K` to put the constant somewhere the multiply can read — every
// iteration, once per multiply. call_depth's inlined body does four of them for
// the same literal 3.
//
// Turning the immediate into a Const in the PREHEADER gives it a value the
// allocator can home, and the multiply then reads that register directly. One
// register for a constant used four times in the hottest loop is a good trade;
// if the allocator cannot spare one, `loadValue` rematerialises it and we are
// back where we started.
//
// Loops are recognised by the structural shape every pass here uses: a header
// whose CondBranch goes to a body that branches back to it, with a single other
// predecessor as the preheader.
- (void)hoistMulImmediates:(XTIRFunction*)fn
    {
    NSSet<XTIRBlock*>* bodyBlocks = nil;
    for (XTIRBlock* H in fn.blocks)
        {
        XTIRInsn* term = H.terminator;
        if (!term || term.opcode != XTIROpCondBranch || term.operands.count < 3)
            continue;
        XTIRBlock* t0 = term.operands[1].blockRef;
        XTIRBlock* t1 = term.operands[2].blockRef;
        // The body is every block reachable from the loop-entry successor
        // without going through the exit — NOT just the latch. By the time this
        // runs the unroller has already turned one body into a chain
        // vu0 -> vu1 -> vu2 -> vu3 -> H, and only the last of those branches
        // back to the header; hoisting from that one alone left three quarters
        // of the multiplies still rebuilding their constant.
        XTIRBlock* B = nil;
        XTIRBlock* E = nil;
        for (NSUInteger pick = 0; pick < 2 && !B; pick++)
            {
            XTIRBlock* entry = pick ? t1 : t0;
            XTIRBlock* other = pick ? t0 : t1;
            if (!entry) continue;
            NSMutableSet<XTIRBlock*>* seen = [NSMutableSet set];
            NSMutableArray<XTIRBlock*>* work = [NSMutableArray arrayWithObject:entry];
            BOOL closes = NO, escaped = NO;
            while (work.count && !escaped)
                {
                XTIRBlock* b = work.lastObject;
                [work removeLastObject];
                if (b == H) { closes = YES; continue; }
                if (b == other || [seen containsObject:b]) continue;
                [seen addObject:b];
                if (!b.terminator) { escaped = YES; break; }
                // A terminator with no operands that is not a Branch or an
                // Unreachable (a failed check's trap, XTIROptTrapCut) leaves
                // the loop. A Return carries its value and memory, so it does
                // not stop the walk: the region can take in the code after the
                // loop, and the rewrite touches only the blocks the preheader
                // dominates.
                if (b.terminator.operands.count == 0 &&
                    b.terminator.opcode != XTIROpBranch &&
                    b.terminator.opcode != XTIROpUnreachable) { escaped = YES; break; }
                for (XTIROperand* o in b.terminator.operands)
                    if (o.kind == XTIROperandKindBlock && o.blockRef)
                        [work addObject:o.blockRef];
                }
            if (closes && !escaped && seen.count && seen.count <= 8)
                { B = entry; E = other; bodyBlocks = [seen copy]; }
            }
        if (!B)
            continue;

        // The preheader: H's one predecessor that is not the latch.
        XTIRBlock* PH = nil;
        NSUInteger preds = 0, inBody = 0;
        (void)E;
        for (XTIRBlock* p in fn.blocks)
            {
            if (!p.terminator) continue;
            for (XTIROperand* o in p.terminator.operands)
                if (o.kind == XTIROperandKindBlock && o.blockRef == H)
                    {
                    preds++;
                    // NOT simply "p != B": B is the loop's ENTRY block, while
                    // the other predecessor of the header is the LATCH, which
                    // is inside the loop. Excluding only B picked the latch as
                    // the preheader and planted the constant after its own
                    // uses — a definition that never runs, and two benchmarks
                    // silently computed the wrong answer.
                    // The preheader is the predecessor OUTSIDE the loop
                    // body, and the latch is the one inside it. Counting both
                    // is what matters: the body walk is capped, a nested loop
                    // overruns the cap, and then NEITHER predecessor is in the
                    // body — both look like preheaders and the last in block
                    // order won, which is the latch. The Const landed inside
                    // the loop with its uses outside it, and the value was
                    // read where it was never defined: sieve on x86-64
                    // computed `ts.sec * ts.sec` for `ts.sec * 1000000` and
                    // printed 1.9e11 microseconds (bug 224).
                    if ([bodyBlocks containsObject:p])
                        inBody++;
                    else if (chDominates(fn, p, H))
                        PH = p;
                    }
            }
        // Exactly one predecessor inside the loop (the latch) and one outside
        // (the preheader). Anything else means the body walk did not describe
        // this loop, and the block it would pick is not a preheader.
        if (!PH || preds != 2 || PH == H)
            continue;

        NSMutableDictionary<NSString*, NSNumber*>* made = [NSMutableDictionary dictionary];
        // FUNCTION BLOCK ORDER, not the order the body walk or a set happens to
        // hold. The Consts are appended to the preheader as they are first met,
        // so the walk order IS the emitted order — and bodyBlocks is a set, so
        // it was NSSet hash order. The self-hosted pass walks its own body list
        // in DFS order, and the two emitted the same constants with different
        // value numbers: identical code, different IR text, and a differential
        // that cannot tell that from a real divergence. private:docs/bugs/242.
        for (XTIRBlock* body in fn.blocks)
            {
            // A block the preheader does not dominate cannot read its Const: the
            // body walk can take in the code after the loop, which a path around
            // the loop also reaches.
            if (![bodyBlocks containsObject:body] || !chDominates(fn, PH, body))
                continue;
        for (NSUInteger i = 0; i < body.instructions.count; i++)
            {
            XTIRInsn* insn = body.instructions[i];
            if (insn.opcode != XTIROpMul || !insn.result || insn.operands.count < 2)
                continue;
            NSUInteger side = NSNotFound;
            if (insn.operands[1].kind == XTIROperandKindImmI) side = 1;
            else if (insn.operands[0].kind == XTIROperandKindImmI) side = 0;
            if (side == NSNotFound)
                continue;
            XTIROperand* imm = insn.operands[side];
            XTIRType* ity = imm.type ?: insn.result.type;
            if (!ity)
                continue;
            NSString* key = [NSString stringWithFormat:@"%lld|%u",
                                                       (long long)imm.intValue, (unsigned)ity.kind];
            NSNumber* have = made[key];
            if (!have)
                {
                XTIRValueId cid = [fn allocateValueId];
                XTIRValue* cv = [[XTIRValue alloc] initWithValueId:cid
                                                              type:ity
                                                           defSite:[[XTIRDefSite alloc] initWithBlock:PH
                                                                                            insnIndex:PH.instructions.count]];
                [fn registerValue:cv];
                [PH.instructions addObject:[[XTIRInsn alloc] initWithOpcode:XTIROpConst
                                                                     result:cv
                                                                   operands:@[ imm ]
                                                                     dbgLoc:insn.dbgLoc]];
                have = @(cid);
                made[key] = have;
                }
            NSMutableArray<XTIROperand*>* ops = [insn.operands mutableCopy];
            ops[side] = [XTIROperand useWithValueId:(XTIRValueId)have.unsignedLongLongValue];
            [insn replaceOperands:ops];
            }
            }
        }
    }

// Can arm64's cmp (or cmn, for the negation) take `v` as an immediate? A
// 12-bit value, optionally shifted left by 12, of the operand's width.
static BOOL chArm64CmpImm(int64_t v, uint32_t width)
    {
    uint64_t mask = width >= 8 ? ~(uint64_t)0 : (((uint64_t)1 << (width * 8)) - 1);
    uint64_t u = (uint64_t)v & mask, n = (uint64_t)(-v) & mask;
    BOOL (^fits)(uint64_t) = ^BOOL(uint64_t x) { return x <= 0xfff || ((x & 0xfff) == 0 && x <= 0xfff000); };
    return fits(u) || fits(n);
    }

// A compare against an immediate the target's compare cannot take, in a loop,
// rebuilds that immediate every turn: on arm64 `i < 2200000000` is movz + movk +
// cmp in struct_copy's one-block loop, where clang keeps the bound in a
// register (2026-10-31; Pi 5 1.42x clang). The immediate becomes a Const in the
// preheader, as hoistMulImmediates does for multiplies. A loop here is the
// header's region (header and body), or a one-block loop that branches to
// itself, which the multiply rule's walk does not take.
- (void)hoistCmpImmediates:(XTIRFunction*)fn
    {
    for (XTIRBlock* H in fn.blocks)
        {
        XTIRInsn* term = H.terminator;
        if (!term || term.opcode != XTIROpCondBranch || term.operands.count < 3)
            continue;
        XTIRBlock* t0 = term.operands[1].blockRef;
        XTIRBlock* t1 = term.operands[2].blockRef;
        NSMutableSet<XTIRBlock*>* loop = nil;
        if (t0 == H || t1 == H)
            loop = [NSMutableSet setWithObject:H];
        else
            {
            for (NSUInteger pick = 0; pick < 2 && !loop; pick++)
                {
                XTIRBlock* entry = pick ? t1 : t0;
                XTIRBlock* other = pick ? t0 : t1;
                if (!entry) continue;
                NSMutableSet<XTIRBlock*>* seen = [NSMutableSet set];
                NSMutableArray<XTIRBlock*>* work = [NSMutableArray arrayWithObject:entry];
                BOOL closes = NO, escaped = NO;
                while (work.count && !escaped)
                    {
                    XTIRBlock* b = work.lastObject;
                    [work removeLastObject];
                    if (b == H) { closes = YES; continue; }
                    if (b == other || [seen containsObject:b]) continue;
                    if (!b.terminator) { escaped = YES; break; }
                    [seen addObject:b];
                    if (seen.count > 8) { escaped = YES; break; }
                    for (XTIROperand* o in b.terminator.operands)
                        if (o.kind == XTIROperandKindBlock && o.blockRef)
                            [work addObject:o.blockRef];
                    }
                if (closes && !escaped && seen.count)
                    {
                    loop = seen;
                    [loop addObject:H];
                    }
                }
            }
        if (!loop)
            continue;
        // The preheader: the one predecessor outside the loop, dominating H.
        XTIRBlock* PH = nil;
        NSUInteger preds = 0;
        for (XTIRBlock* p in fn.blocks)
            {
            if (!p.terminator) continue;
            for (XTIROperand* o in p.terminator.operands)
                if (o.kind == XTIROperandKindBlock && o.blockRef == H)
                    {
                    preds++;
                    if (![loop containsObject:p] && chDominates(fn, p, H))
                        PH = p;
                    }
            }
        if (!PH || preds != 2 || PH == H)
            continue;
        NSMutableDictionary<NSString*, NSNumber*>* made = [NSMutableDictionary dictionary];
        // Function block order, as hoistMulImmediates (private:docs/bugs/242).
        for (XTIRBlock* b in fn.blocks)
            {
            // Only where the preheader's Const is defined, as hoistMulImmediates.
            if (![loop containsObject:b] || !chDominates(fn, PH, b))
                continue;
            for (XTIRInsn* insn in b.instructions)
                {
                if (insn.opcode != XTIROpICmp || insn.operands.count != 2)
                    continue;
                NSUInteger side = NSNotFound;
                if (insn.operands[1].kind == XTIROperandKindImmI) side = 1;
                else if (insn.operands[0].kind == XTIROperandKindImmI) side = 0;
                if (side == NSNotFound)
                    continue;
                XTIROperand* imm = insn.operands[side];
                XTIROperand* other = insn.operands[1 - side];
                XTIRType* ity = imm.type;
                if (!ity && other.kind == XTIROperandKindUse)
                    ity = [fn valueForId:other.valueId].type;
                if (!ity || ity.byteWidth == 0 || chArm64CmpImm(imm.intValue, ity.byteWidth))
                    continue;
                NSString* key = [NSString stringWithFormat:@"%lld|%u", (long long)imm.intValue, (unsigned)ity.kind];
                NSNumber* have = made[key];
                if (!have)
                    {
                    XTIRValueId cid = [fn allocateValueId];
                    XTIRValue* cv = [[XTIRValue alloc] initWithValueId:cid
                                                                  type:ity
                                                               defSite:[[XTIRDefSite alloc] initWithBlock:PH
                                                                                                insnIndex:PH.instructions.count]];
                    [fn registerValue:cv];
                    [PH.instructions addObject:[[XTIRInsn alloc] initWithOpcode:XTIROpConst
                                                                         result:cv
                                                                       operands:@[ imm ]
                                                                         dbgLoc:insn.dbgLoc]];
                    have = @(cid);
                    made[key] = have;
                    }
                NSMutableArray<XTIROperand*>* ops = [insn.operands mutableCopy];
                ops[side] = [XTIROperand useWithValueId:(XTIRValueId)have.unsignedLongLongValue];
                [insn replaceOperands:ops];
                }
            }
        }
    }

// A key for the pointee shape the backend keys element/field strides off — two
// `AddrOf @sym` are mergeable only when these match (same symbol, window, and
// pointee), or a Ptr(U8) base would mis-size a Ptr(Agg) access after the merge.
static NSString* addrPointeeKey(XTIRType* ptrType, XTIRModule* mod)
    {
    XTIRType* p = ptrType.pointeeType;
    if (!p)
        return @"void";
    if (p.kind == XTIRTypeKindAgg)
        {
        NSUInteger idx = [mod.layoutTable indexOfObjectIdenticalTo:p.layout];
        return [NSString stringWithFormat:@"agg%lu", (unsigned long)idx];
        }
    if (p.kind == XTIRTypeKindPtr)
        return [NSString stringWithFormat:@"ptr:%@", addrPointeeKey(p, mod)];
    return [NSString stringWithFormat:@"k%d.w%u", (int)p.kind, p.byteWidth];
    }

// Rebuild an insn with new operands, preserving result/memResult/callConv/pred.
static XTIRInsn* rebuilt(XTIRInsn* insn, NSArray<XTIROperand*>* ops)
    {
    XTIRInsn* r;
    if (insn.callConv)
        r = [[XTIRInsn alloc] initWithOpcode:insn.opcode
                                      result:insn.result
                                    operands:ops
                                    callConv:insn.callConv
                                      dbgLoc:insn.dbgLoc];
    else if (XTIROpCarriesPredicate(insn.opcode))
        r = [[XTIRInsn alloc] initWithOpcode:insn.opcode
                                      result:insn.result
                                    operands:ops
                                   predicate:insn.predicate
                                      dbgLoc:insn.dbgLoc];
    else
        r = [[XTIRInsn alloc] initWithOpcode:insn.opcode
                                      result:insn.result
                                    operands:ops
                                      dbgLoc:insn.dbgLoc];
    r.memoryResult = insn.memoryResult;
    return r;
    }

- (void)runOnFunction:(XTIRFunction*)fn module:(XTIRModule*)mod
    {
    if (fn.blocks.count == 0)
        return;
    XTIRBlock* entry = fn.blocks[0];
    BOOL hoistAddr = self.profile.hoistsGlobalAddr;
    BOOL hoistLocal = self.profile.hoistsLocalAddr;

    // A pinned local IS a frame slot, so its address is one value for the
    // whole function however many times it is taken. The unrollers clone the
    // AddrOf with the rest of the body: matrix_mul's k loop unrolls 32 times
    // and ends up with 32 copies of `AddrOf a` and 32 of `AddrOf b`, 64 live
    // values where two would do, which exhausts the register pool and pushes
    // every intermediate in the loop into memory.
    NSMutableSet<NSNumber*>* pinned = [NSMutableSet set];
    for (XTIRPinnedLocal* pl in fn.frameInfo.pinnedLocals)
        [pinned addObject:@(pl.valueId)];

    // Group repeatable defs by a value-equivalence key, in program order:
    //   float Const  → "f:<typekind>:<rawbits>"
    //   AddrOf @sym  → "a:<symbolId>:<windowId>:<pointeeKey>"  (profile-gated)
    // Iterated in FIRST-APPEARANCE order, not the dictionary's: the group
    // order fixes the order the canonicals are inserted at the entry front, so
    // enumerating the dictionary would make the emitted IR a function of
    // NSString hash bucket layout — the same leak fixed in XTIROptPointerIV.
    NSMutableDictionary<NSString*, NSMutableArray<XTIRInsn*>*>* groups =
        [NSMutableDictionary dictionary];
    NSMutableArray<NSString*>* groupOrder = [NSMutableArray array];
    NSMutableDictionary<NSString*, XTIRBlock*>* firstBlk = [NSMutableDictionary dictionary];
    for (XTIRBlock* bb in fn.blocks)
        {
        for (XTIRInsn* insn in bb.instructions)
            {
            NSString* key = nil;
            if (insn.opcode == XTIROpConst && insn.result &&
                XTIRTypeKindIsFloating(insn.result.type.kind) &&
                insn.operands.count >= 1 && insn.operands[0].kind == XTIROperandKindImmF)
                {
                key = [NSString stringWithFormat:@"f:%d:%llu",
                                                 (int)insn.result.type.kind,
                                                 (unsigned long long)insn.operands[0].floatRawBytes];
                }
            else if (hoistAddr && insn.opcode == XTIROpAddrOf && insn.result &&
                     insn.result.type.kind == XTIRTypeKindPtr &&
                     insn.operands.count >= 1 &&
                     insn.operands[0].kind == XTIROperandKindSym)
                {
                key = [NSString stringWithFormat:@"a:%llu:%d:%@",
                                                 (unsigned long long)insn.operands[0].symbolId,
                                                 (int)insn.result.type.windowId,
                                                 addrPointeeKey(insn.result.type, mod)];
                }
            else if (hoistLocal && insn.opcode == XTIROpAddrOf && insn.result &&
                     insn.result.type.kind == XTIRTypeKindPtr &&
                     insn.operands.count >= 1 &&
                     insn.operands[0].kind == XTIROperandKindUse &&
                     [pinned containsObject:@(insn.operands[0].valueId)])
                {
                key = [NSString stringWithFormat:@"l:%llu:%d:%@",
                                                 (unsigned long long)insn.operands[0].valueId,
                                                 (int)insn.result.type.windowId,
                                                 addrPointeeKey(insn.result.type, mod)];
                }
            if (!key)
                continue;
            NSMutableArray* g = groups[key];
            if (!g)
                {
                g = [NSMutableArray array];
                groups[key] = g;
                [groupOrder addObject:key];
                firstBlk[key] = bb;
                }
            [g addObject:insn];
            }
        }

    NSMutableDictionary<NSNumber*, NSNumber*>* replace = [NSMutableDictionary dictionary];
    NSMutableSet<XTIRInsn*>* remove = [NSMutableSet set];
    NSMutableArray<XTIRInsn*>* hoist = [NSMutableArray array];
    for (NSString* key in groupOrder)
        {
        NSArray<XTIRInsn*>* g = groups[key];
        // A float constant used once is moved too when it sits on a loop: x86
        // builds one with a mov and a movd (arm64 with up to three instructions
        // for a value fmov cannot encode) EVERY iteration, where from the entry
        // it is a register or a folded slot read. Positive zero stays: xorps /
        // movi make it in one.
        BOOL loopConst = NO;
        if (g.count == 1)
            {
            XTIRInsn* only = g[0];
            if (only.opcode == XTIROpConst && only.operands[0].kind == XTIROperandKindImmF &&
                only.operands[0].floatRawBytes != 0 && firstBlk[key] != entry &&
                chOnCycle(firstBlk[key]))
                loopConst = YES;
            }
        if (g.count < 2 && !loopConst)
            continue;            // only dedupe repeats
        XTIRInsn* canon = g[0];  // earliest occurrence
        [hoist addObject:canon]; // relocate to entry front
        for (NSUInteger i = 1; i < g.count; i++)
            {
            replace[@(g[i].result.valueId)] = @(canon.result.valueId);
            [remove addObject:g[i]];
            }
        }
    if (hoist.count == 0)
        return;

    // Drop the duplicates and pull the canonicals out of their blocks.
    [remove addObjectsFromArray:hoist];
    for (XTIRBlock* bb in fn.blocks)
        {
        for (NSInteger i = (NSInteger)bb.instructions.count - 1; i >= 0; i--)
            if ([remove containsObject:bb.instructions[i]])
                [bb.instructions removeObjectAtIndex:(NSUInteger)i];
        }
    // Insert the canonicals at the front of the entry block (dominates all).
    [entry.instructions insertObjects:hoist
                            atIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, hoist.count)]];

    // Rewrite every use of a removed duplicate to its canonical.
    NSArray<XTIROperand*>* (^rew)(XTIRInsn*) = ^NSArray*(XTIRInsn* insn) {
      NSMutableArray<XTIROperand*>* out = nil;
      for (NSUInteger i = 0; i < insn.operands.count; i++)
          {
          XTIROperand* o = insn.operands[i];
          if (o.kind != XTIROperandKindUse)
              continue;
          NSNumber* c = replace[@(o.valueId)];
          if (!c)
              continue;
          if (!out)
              out = [insn.operands mutableCopy];
          out[i] = [XTIROperand useWithValueId:(XTIRValueId)c.unsignedLongLongValue];
          }
      return out;
    };
    for (XTIRBlock* bb in fn.blocks)
        {
        for (NSUInteger i = 0; i < bb.phiNodes.count; i++)
            {
            NSArray* no = rew(bb.phiNodes[i]);
            if (no)
                bb.phiNodes[i] = rebuilt(bb.phiNodes[i], no);
            }
        for (NSUInteger i = 0; i < bb.instructions.count; i++)
            {
            NSArray* no = rew(bb.instructions[i]);
            if (no)
                bb.instructions[i] = rebuilt(bb.instructions[i], no);
            }
        if (bb.terminator)
            {
            NSArray* no = rew(bb.terminator);
            if (no)
                {
                XTIRInsn* nt = rebuilt(bb.terminator, no);
                [bb resetTerminator];
                [bb setTerminator:nt];
                }
            }
        }
    }

@end
