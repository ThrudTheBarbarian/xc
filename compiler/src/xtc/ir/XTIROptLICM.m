#import "XTIROptLICM.h"
#import "XTIROptTargetProfile.h"
#import "XTIRModule.h"
#import "XTIRFunction.h"
#import "XTIRBlock.h"
#import "XTIRInsn.h"
#import "XTIROperand.h"
#import "XTIROpcode.h"
#import "XTIRValue.h"
#import "XTIRType.h"

@implementation XTIROptLICM

- (NSString*)passName
    {
    return @"licm";
    }
- (NSInteger)minOptLevel
    {
    return 2;
    }

- (BOOL)runOnModule:(XTIRModule*)mod
             errors:(NSMutableArray<NSString*>* _Nullable* _Nullable)outErrors
    {
    (void)outErrors;
    XTIROptTargetProfile* prof = self.profile ?: [XTIROptTargetProfile conservativeProfile];
    if (!prof.hoistsLoopInvariants)
        return YES;
    for (XTIRFunction* fn in mod.functions)
        [self runOnFunction:fn];
    return YES;
    }

// Opcodes that write memory or have side effects; their presence in a loop makes
// loads in that loop non-invariant.
static BOOL writesMemory(XTIROpcode op)
    {
    return XTIROpcodeMayWriteMemory(op) || op == XTIROpLoadVolatile;
    }

// Clobbers the caller-saved registers, the vector ones among them.
static BOOL licmIsCall(XTIROpcode op)
    {
    return XTIROpcodeClobbersCallerSaved(op);
    }

// A pure, speculation-safe op (no memory result, no side effect, no trap).
static BOOL pureHoistable(XTIRInsn* insn)
    {
    if (insn.memoryResult)
        return NO;
    switch (insn.opcode)
        {
    case XTIROpConst: // rematerialised cheaply; leave to const passes
    case XTIROpPhi:
    case XTIROpSDiv:
    case XTIROpUDiv:
    case XTIROpSRem:
    case XTIROpURem: // may trap
        return NO;
    default:
        // Terminators / memory / calls all carry a memoryResult or are
        // handled above; everything else (AddrOf, Field/ElementAddr, casts,
        // integer/float arithmetic, ICmp/FCmp, Select, …) is pure.
        return !XTIROpcodeIsTerminator(insn.opcode);
        }
    }

- (void)runOnFunction:(XTIRFunction*)fn
    {
    NSUInteger pass = 0;
    for (; pass < 32; pass++)
        {
        if (![self hoistOnce:fn])
            break;
        }
    if (pass == 32)
        XTIROptRoundCap("LICM", 32, fn.name);
    }

- (BOOL)hoistOnce:(XTIRFunction*)fn
    {
    NSArray<XTIRBlock*>* blocks = fn.blocks;
    NSUInteger nb = blocks.count;
    if (nb == 0)
        return NO;

    NSMutableDictionary<NSNumber*, XTIRInsn*>* defOf = [NSMutableDictionary dictionary];
    // Values that are an incoming of a vector phi (see isHoistable).
    NSMutableSet<NSNumber*>* vecPhiIns = [NSMutableSet set];
    for (XTIRBlock* pb in blocks)
        for (XTIRInsn* p in pb.phiNodes)
            if (p.result && p.result.type.kind == XTIRTypeKindVec)
                for (XTIROperand* o in p.operands)
                    if (o.kind == XTIROperandKindUse)
                        [vecPhiIns addObject:@(o.valueId)];
    NSMutableDictionary<NSNumber*, NSNumber*>* defBlk = [NSMutableDictionary dictionary];
    NSMutableArray<NSMutableArray<NSNumber*>*>* preds = [NSMutableArray array];
    NSMutableArray<NSMutableArray<NSNumber*>*>* succs = [NSMutableArray array];
    for (NSUInteger i = 0; i < nb; i++)
        {
        [preds addObject:[NSMutableArray array]];
        [succs addObject:[NSMutableArray array]];
        }
    for (NSUInteger bi = 0; bi < nb; bi++)
        {
        XTIRBlock* bb = blocks[bi];
        for (XTIRInsn* insn in bb.instructions)
            {
            if (insn.result)
                {
                defOf[@(insn.result.valueId)] = insn;
                defBlk[@(insn.result.valueId)] = @(bi);
                }
            if (insn.memoryResult)
                defBlk[@(insn.memoryResult.valueId)] = @(bi);
            }
        for (XTIRInsn* phi in bb.phiNodes)
            if (phi.result)
                defBlk[@(phi.result.valueId)] = @(bi);
        XTIRInsn* t = bb.terminator;
        if (t)
            for (XTIROperand* o in t.operands)
                if (o.kind == XTIROperandKindBlock && o.blockRef)
                    {
                    NSUInteger ti = [blocks indexOfObjectIdenticalTo:o.blockRef];
                    if (ti != NSNotFound)
                        {
                        [succs[bi] addObject:@(ti)];
                        [preds[ti] addObject:@(bi)];
                        }
                    }
        }

    // Dominators (iterative data-flow over the CFG, block 0 = entry). A real
    // loop back-edge is an edge latch→header where the header *dominates* the
    // latch; without this dominance test, a forward edge into an earlier block
    // (irreducible / shared-boundary regions, which inlining and unrolling can
    // produce) masquerades as a back-edge and the loop-body walk below either
    // escapes upward into an outer preheader or stops short of a real body
    // block — both corrupt the IR (infinite ping-pong, or hoisting a live
    // induction update out of its loop). dom[n] = {n} ∪ ⋂ dom[p].
    NSMutableArray<NSMutableIndexSet*>* dom = [NSMutableArray array];
    NSMutableIndexSet* universe = [NSMutableIndexSet indexSetWithIndexesInRange:NSMakeRange(0, nb)];
    for (NSUInteger i = 0; i < nb; i++)
        [dom addObject:(i == 0 ? [NSMutableIndexSet indexSetWithIndex:0]
                               : [universe mutableCopy])];
    BOOL domChanged = YES;
    while (domChanged)
        {
        domChanged = NO;
        for (NSUInteger n = 1; n < nb; n++)
            {
            NSMutableIndexSet* inter = nil;
            for (NSNumber* p in preds[n])
                {
                if (!inter)
                    inter = [dom[p.unsignedIntegerValue] mutableCopy];
                else
                    [inter removeIndexes:({
                    NSMutableIndexSet *diff = [inter mutableCopy];
                    [diff removeIndexes:dom[p.unsignedIntegerValue]]; diff; })];
                }
            if (!inter)
                inter = [NSMutableIndexSet indexSet]; // unreachable
            [inter addIndex:n];
            if (![inter isEqualToIndexSet:dom[n]])
                {
                dom[n] = inter;
                domChanged = YES;
                }
            }
        }

    BOOL changed = NO;
    for (NSUInteger li = 0; li < nb; li++)
        {
        for (NSNumber* hn in succs[li])
            {
            NSUInteger hi = hn.unsignedIntegerValue;
            if (![dom[li] containsIndex:hi])
                continue; // not a real back-edge
            // Natural loop body: every block that reaches the latch without
            // passing through the header, plus the header. Because the header
            // dominates the latch (real back-edge), no path into a body block
            // bypasses the header, so this backward walk provably stays within
            // the loop — it can neither escape up to an outer preheader nor miss
            // an inlined/non-contiguous body block.
            NSMutableSet<NSNumber*>* body = [NSMutableSet setWithObject:@(hi)];
            NSMutableArray<NSNumber*>* wl = [NSMutableArray arrayWithObject:@(li)];
            while (wl.count)
                {
                NSNumber* n = wl.lastObject;
                [wl removeLastObject];
                if ([body containsObject:n])
                    continue;
                [body addObject:n];
                if (n.unsignedIntegerValue != hi)
                    for (NSNumber* p in preds[n.unsignedIntegerValue])
                        [wl addObject:p];
                }
            // Unique preheader: the header's one predecessor outside the loop,
            // which (being the sole entry to a natural loop) dominates the header.
            NSMutableArray<NSNumber*>* outside = [NSMutableArray array];
            for (NSNumber* p in preds[hi])
                if (![body containsObject:p])
                    [outside addObject:p];
            if (outside.count != 1)
                continue;
            if (![dom[hi] containsIndex:outside[0].unsignedIntegerValue])
                continue;
            // Termination: each hoist moves instructions from the loop body into
            // the preheader, which strictly dominates the header — i.e. strictly
            // closer to the entry in the dominator tree. An instruction can only
            // ever move toward the root, so it can never re-enter a block it left;
            // the per-function pass loop converges (the 32-cap is a backstop).
            XTIRBlock* preheader = blocks[outside[0].unsignedIntegerValue];

            BOOL hasMemWrite = NO;
            // A large loop keeps its vector splats where they are used:
            // hoisted, each is a vector register held across a body that
            // needs them for its own values (MD5's rounds; the vectoriser
            // holds none there).
            NSUInteger bodySize = 0;
            for (NSNumber* bn in body)
                bodySize += blocks[bn.unsignedIntegerValue].instructions.count;
            BOOL keepSplats = bodySize > XTIR_VEC_SPLAT_BIG_BODY;
            for (NSNumber* bn in body)
                {
                for (XTIRInsn* insn in blocks[bn.unsignedIntegerValue].instructions)
                    if (writesMemory(insn.opcode))
                        {
                        hasMemWrite = YES;
                        break;
                        }
                if (hasMemWrite)
                    break;
                }

            // A loop that calls keeps its vectors: hoisted, one is live across
            // the call, and every vector register is the caller's to save,
            // which no back end does. The lane-index load of an inner loop,
            // hoisted out of an outer one that called a function, came back
            // from the call as whatever the callee left in ymm15 (an AVX2
            // clone's reduction).
            BOOL hasCall = NO;
            for (NSNumber* bn in body)
                {
                for (XTIRInsn* insn in blocks[bn.unsignedIntegerValue].instructions)
                    if (licmIsCall(insn.opcode))
                        {
                        hasCall = YES;
                        break;
                        }
                if (hasCall)
                    break;
                }

            // Is value `vid` invariant for this loop (defined outside, or already
            // marked to hoist)? Memory tokens are advisory (loose model) — ignore.
            NSMutableSet<NSNumber*>* invariant = [NSMutableSet set];
            BOOL (^opInvariant)(XTIROperand*) = ^BOOL(XTIROperand* o) {
              if (o.kind != XTIROperandKindUse)
                  return YES; // imm / sym / block
              XTIRValue* v = [fn valueForId:o.valueId];
              if (v && v.type.kind == XTIRTypeKindMemory)
                  return YES;
              NSNumber* db = defBlk[@(o.valueId)];
              if (!db || ![body containsObject:db])
                  return YES; // defined outside
              return [invariant containsObject:@(o.valueId)];
            };
            BOOL (^isHoistable)(XTIRInsn*) = ^BOOL(XTIRInsn* insn) {
              // A vector feeding a phi is an accumulator's seed. The back ends
              // give it the accumulator's register, which the loop then
              // updates in place, so it must be recomputed on every entry —
              // hoisted out of an enclosing loop, the second entry started
              // from the first one's final sum.
              if (insn.result && insn.result.type.kind == XTIRTypeKindVec &&
                  [vecPhiIns containsObject:@(insn.result.valueId)])
                  return NO;
              if (insn.opcode == XTIROpLoad)
                  {
                  if (hasMemWrite || insn.operands.count < 1 ||
                      insn.operands[0].kind != XTIROperandKindUse)
                      return NO;
                  XTIRInsn* pd = defOf[@(insn.operands[0].valueId)];
                  // A field load, or an ELEMENT load whose address is invariant
                  // — the address is one of the operands, so opInvariant below
                  // checks that it does not depend on this loop's iv. nbody's
                  // inner loop reads px[i] with i the OUTER loop's iv: that load
                  // is invariant here and was never hoisted, which kept a
                  // non-iv load in the body and stopped the reduction
                  // recogniser from vectorising it.
                  return pd && (pd.opcode == XTIROpFieldAddr ||
                                pd.opcode == XTIROpElementAddr);
                  }
              return pureHoistable(insn);
            };

            // The blocks that leave the loop: a branch from one goes outside
            // the body (to the code after the loop, or to a block that returns).
            NSMutableIndexSet* exiting = [NSMutableIndexSet indexSet];
            for (NSUInteger s = 0; s < blocks.count; s++)
                if (![body containsObject:@(s)])
                    for (NSNumber* p in preds[s])
                        if ([body containsObject:p])
                            [exiting addIndex:p.unsignedIntegerValue];
            // Does block b run on every trip through the loop: does it dominate
            // the latch and each block that leaves the loop? Mirrored in the port.
            BOOL (^everyTrip)(NSUInteger) = ^BOOL(NSUInteger b) {
                if (![dom[li] containsIndex:b])
                    return NO;
                __block BOOL all = YES;
                [exiting enumerateIndexesUsingBlock:^(NSUInteger e, BOOL* stop) {
                    if (![dom[e] containsIndex:b]) { all = NO; *stop = YES; }
                }];
                return all;
            };
            // The pointer an address is reached through: the object of a
            // field's or an element's address, else the address itself.
            NSInteger (^baseOf)(NSInteger) = ^NSInteger(NSInteger v) {
                XTIRInsn* d = defOf[@(v)];
                if (d && (d.opcode == XTIROpFieldAddr || d.opcode == XTIROpElementAddr) && d.operands.count > 0
                    && d.operands[0].kind == XTIROperandKindUse)
                    return (NSInteger)d.operands[0].valueId;
                return v;
            };
            // The pointers a load or store dereferences on every path into the
            // loop or on every trip through it: a load through one of them, from
            // a field or an element, is safe to run before the loop.
            NSUInteger preIdx = outside[0].unsignedIntegerValue;
            NSMutableSet<NSNumber*>* known = [NSMutableSet set];
            for (NSUInteger kb = 0; kb < blocks.count; kb++)
                {
                BOOL always = [body containsObject:@(kb)] ? everyTrip(kb) : [dom[preIdx] containsIndex:kb];
                if (!always)
                    continue;
                for (XTIRInsn* k in blocks[kb].instructions)
                    if ((k.opcode == XTIROpLoad || k.opcode == XTIROpStore) && k.operands.count > 0
                        && k.operands[0].kind == XTIROperandKindUse)
                        [known addObject:@(baseOf((NSInteger)k.operands[0].valueId))];
                }

            // Does the loop's own test, in the header, let the first trip in?
            // It does when it compares values known on entry: constants, and
            // the header's phis by what they bring from the preheader
            // (`r < 1600000000` with r starting at 0). Then no trip leaves at
            // the header before the body has run once. Mirrored in the port.
            XTIRBlock* hdr = blocks[hi];
            __block BOOL (^entryConst)(XTIROperand*, NSUInteger, int64_t*);
            BOOL (^entryConstImpl)(XTIROperand*, NSUInteger, int64_t*) = ^BOOL(XTIROperand* o, NSUInteger depth, int64_t* out) {
                if (depth > 4)
                    return NO;
                if (o.kind == XTIROperandKindImmI) { *out = o.intValue; return YES; }
                if (o.kind != XTIROperandKindUse)
                    return NO;
                for (XTIRInsn* ph in hdr.phiNodes)
                    {
                    if (!ph.result || ph.result.valueId != o.valueId)
                        continue;
                    for (NSUInteger k = 0; k + 1 < ph.operands.count; k += 2)
                        if (ph.operands[k].blockRef == preheader)
                            return entryConst(ph.operands[k + 1], depth + 1, out);
                    return NO;
                    }
                XTIRInsn* d = defOf[@(o.valueId)];
                if (!d || d.operands.count < 1)
                    return NO;
                if (d.opcode == XTIROpConst)
                    return entryConst(d.operands[0], depth + 1, out);
                if (d.opcode == XTIROpZExt)
                    return entryConst(d.operands[0], depth + 1, out) && *out >= 0;
                return NO;
            };
            entryConst = entryConstImpl;
            BOOL hEnters = NO;
            XTIRInsn* ht = hdr.terminator;
            if (ht && ht.opcode == XTIROpCondBranch && ht.operands.count >= 3
                && ht.operands[0].kind == XTIROperandKindUse && ht.operands[1].kind == XTIROperandKindBlock
                && ht.operands[2].kind == XTIROperandKindBlock)
                {
                NSUInteger ti = [blocks indexOfObjectIdenticalTo:ht.operands[1].blockRef];
                NSUInteger fi = [blocks indexOfObjectIdenticalTo:ht.operands[2].blockRef];
                BOOL tIn = ti != NSNotFound && [body containsObject:@(ti)];
                BOOL fIn = fi != NSNotFound && [body containsObject:@(fi)];
                XTIRInsn* c = defOf[@(ht.operands[0].valueId)];
                int64_t a = 0, b = 0;
                if (tIn != fIn && c && c.opcode == XTIROpICmp && c.operands.count >= 2
                    && entryConst(c.operands[0], 0, &a) && entryConst(c.operands[1], 0, &b))
                    {
                    BOOL r = NO, known = YES;
                    switch ((XTIRICmpPredicate)c.predicate)
                        {
                        case XTIRICmpEQ:  r = a == b; break;
                        case XTIRICmpNE:  r = a != b; break;
                        case XTIRICmpSLT: r = a < b; break;
                        case XTIRICmpSLE: r = a <= b; break;
                        case XTIRICmpSGT: r = a > b; break;
                        case XTIRICmpSGE: r = a >= b; break;
                        case XTIRICmpULT: r = (uint64_t)a < (uint64_t)b; break;
                        case XTIRICmpULE: r = (uint64_t)a <= (uint64_t)b; break;
                        case XTIRICmpUGT: r = (uint64_t)a > (uint64_t)b; break;
                        case XTIRICmpUGE: r = (uint64_t)a >= (uint64_t)b; break;
                        default: known = NO; break;
                        }
                    if (known)
                        hEnters = tIn ? r : !r;
                    }
                }
            // Would block b run on the loop's first trip: is every exit it
            // does not dominate the header's own test, known to let that trip
            // in? Mirrored in the port.
            BOOL (^firstTrip)(NSUInteger) = ^BOOL(NSUInteger b) {
                __block BOOL ok = YES;
                [exiting enumerateIndexesUsingBlock:^(NSUInteger e, BOOL* stop) {
                    if ([dom[e] containsIndex:b])
                        return;
                    if (e == hi && hEnters)
                        return;
                    ok = NO; *stop = YES;
                }];
                return ok;
            };

            NSMutableArray<XTIRInsn*>* hoist = [NSMutableArray array];
            NSMutableSet<XTIRInsn*>* hoistSet = [NSMutableSet set];
            BOOL progress = YES;
            while (progress)
                {
                progress = NO;
                for (NSNumber* bn in [body.allObjects sortedArrayUsingSelector:@selector(compare:)])
                    {
                    XTIRBlock* bb = blocks[bn.unsignedIntegerValue];
                    for (XTIRInsn* insn in bb.instructions)
                        {
                        if ([hoistSet containsObject:insn] || !isHoistable(insn))
                            continue;
                        // A load runs in the preheader only if its block runs
                        // at every iteration (dominates the latch): one under
                        // an `if` may be the guard's whole point (`if (p !=
                        // null) s += p.x`), and hoisted it loads through null.
                        // It runs before the loop, so it must be one the loop
                        // would have run on its first trip: no exit may be taken
                        // before it. So may a test before it in the loop's
                        // condition be the guard (`p != nil && i < p.count()`,
                        // #1112; `n > 0 && …`, #1139), or the loop's own test
                        // when the loop may run no trips at all. Each exit the
                        // load's block does not dominate must be the header's
                        // test, known to let the first trip in. Otherwise it may
                        // still load through a pointer the code dereferences
                        // anyway, on every path into the loop or every trip
                        // through it. Mirrored in the port.
                        if (insn.opcode == XTIROpLoad)
                            {
                            NSUInteger me = bn.unsignedIntegerValue;
                            if (![dom[li] containsIndex:me])
                                continue;
                            if (!firstTrip(me) && ![known containsObject:@(baseOf((NSInteger)insn.operands[0].valueId))])
                                continue;
                            }
                        if (keepSplats && insn.opcode == XTIROpVSplat)
                            continue;
                        if (hasCall && insn.result && insn.result.type.kind == XTIRTypeKindVec)
                            continue;
                        BOOL inv = YES;
                        for (XTIROperand* o in insn.operands)
                            if (!opInvariant(o))
                                {
                                inv = NO;
                                break;
                                }
                        if (!inv)
                            continue;
                        [hoistSet addObject:insn];
                        [hoist addObject:insn];
                        if (insn.result)
                            [invariant addObject:@(insn.result.valueId)];
                        if (insn.memoryResult)
                            [invariant addObject:@(insn.memoryResult.valueId)];
                        progress = YES;
                        }
                    }
                }
            if (hoist.count == 0)
                continue;

            // Remove from their blocks, append (in dependency order) to the
            // preheader before its terminator.
            for (XTIRInsn* insn in hoist)
                {
                NSNumber* bn = defBlk[insn.result ? @(insn.result.valueId)
                                                  : @(insn.memoryResult.valueId)];
                [blocks[bn.unsignedIntegerValue].instructions removeObjectIdenticalTo:insn];
                }
            // The round goes on to the next loop (#334), which reads where each
            // value is defined: the hoisted ones now are in the preheader.
            NSUInteger pi = [blocks indexOfObjectIdenticalTo:preheader];
            for (XTIRInsn* insn in hoist)
                {
                [preheader.instructions addObject:insn];
                if (insn.result)
                    defBlk[@(insn.result.valueId)] = @(pi);
                if (insn.memoryResult)
                    defBlk[@(insn.memoryResult.valueId)] = @(pi);
                }
            changed = YES;
            }
        }
    return changed;
    }

@end
