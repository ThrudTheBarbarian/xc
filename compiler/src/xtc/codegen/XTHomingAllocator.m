#import "XTHomingAllocator.h"
#import "XTIR.h"

@interface XTHomingResult ()
@property(nonatomic, readwrite) NSDictionary<NSNumber*, NSString*>* homeReg;
@property(nonatomic, readwrite) NSArray<NSString*>* usedCalleeSaved;
@end

@implementation XTHomingResult
@end

@implementation XTHomingAllocator

// Values that are read as an operand somewhere (used for the never-read
// exclusion and the priority sort).
+ (BOOL)isFloatType:(XTIRType*)t
    {
    return t && (t.kind == XTIRTypeKindF32 || t.kind == XTIRTypeKindF64);
    }

// Opcodes that emit a runtime `bl`/`jsr` (clobbering caller-saved registers) —
// the direct calls PLUS the hidden ones some backends lower to a call (bulk
// memory ops, ARC/weak helpers). A value whose range spans any of these can't
// live in a caller-saved register; treating them all as calls is conservative
// (a backend that inlines memcpy just gets a value nudged to callee-saved).
// ProtoDispatch is a call through the itable: leaving it out let x86-64 keep a
// value in r8 across `b.bee()`, and the callee's r8 came back instead (bug 255).
+ (BOOL)isCallOpcode:(XTIROpcode)op
    {
    return op == XTIROpCall || op == XTIROpCallBanked || op == XTIROpCallCloaked || op == XTIROpCallIndirect || op == XTIROpCallBankedIndirect || op == XTIROpVTblDispatch || op == XTIROpProtoDispatch || op == XTIROpMemCopy || op == XTIROpMemSet || op == XTIROpRelease || op == XTIROpAutorelease || op == XTIROpWeakRegister || op == XTIROpWeakUnregister || op == XTIROpWeakLoad;
    }

+ (XTHomingResult*)assignHomesForFunction:(XTIRFunction*)fn
                                 gpCallee:(NSArray<NSString*>*)gpCallee
                                 gpCaller:(NSArray<NSString*>*)gpCaller
                                 fpCallee:(NSArray<NSString*>*)fpCallee
                                 fpCaller:(NSArray<NSString*>*)fpCaller
                                 excluded:(NSSet<NSNumber*>*)excludedIn
    {
    return [self assignHomesForFunction:fn
                               gpCallee:gpCallee
                               gpCaller:gpCaller
                               fpCallee:fpCallee
                               fpCaller:fpCaller
                               excluded:excludedIn
                               foldInfo:nil];
    }

+ (XTHomingResult*)assignHomesForFunction:(XTIRFunction*)fn
                                 gpCallee:(NSArray<NSString*>*)gpCallee
                                 gpCaller:(NSArray<NSString*>*)gpCaller
                                 fpCallee:(NSArray<NSString*>*)fpCallee
                                 fpCaller:(NSArray<NSString*>*)fpCaller
                                 excluded:(NSSet<NSNumber*>*)excludedIn
                                 foldInfo:(NSDictionary<NSNumber*, id>*)foldInfo
    {
    return [self assignHomesForFunction:fn gpCallee:gpCallee gpCaller:gpCaller
                               fpCallee:fpCallee fpCaller:fpCaller
                               excluded:excludedIn foldInfo:foldInfo selInfo:nil];
    }

+ (XTHomingResult*)assignHomesForFunction:(XTIRFunction*)fn
                                 gpCallee:(NSArray<NSString*>*)gpCallee
                                 gpCaller:(NSArray<NSString*>*)gpCaller
                                 fpCallee:(NSArray<NSString*>*)fpCallee
                                 fpCaller:(NSArray<NSString*>*)fpCaller
                                 excluded:(NSSet<NSNumber*>*)excludedIn
                                 foldInfo:(NSDictionary<NSNumber*, id>*)foldInfo
                                  selInfo:(NSDictionary<NSNumber*, id>*)selInfo
    {
    XTHomingResult* result = [[XTHomingResult alloc] init];
    NSMutableDictionary<NSNumber*, NSString*>* homeReg = [NSMutableDictionary dictionary];
    result.homeReg = homeReg;
    result.usedCalleeSaved = @[];

    NSArray<XTIRBlock*>* blocks = fn.blocks;
    NSUInteger nb = blocks.count;
    if (nb == 0)
        {
        return result;
        }

    NSMutableSet<NSNumber*>* excluded = [NSMutableSet setWithSet:excludedIn ?: [NSSet set]];

    // ── Position assignment + defs/uses/use-count/call-positions ──────────
    NSMutableArray<NSMutableSet<NSNumber*>*>* defSet = [NSMutableArray array];
    NSMutableArray<NSMutableSet<NSNumber*>*>* ueUse = [NSMutableArray array];
    NSMutableArray<NSMutableSet<NSNumber*>*>* phiResAt = [NSMutableArray array];
    NSMutableArray<NSMutableSet<NSNumber*>*>* phiEdge = [NSMutableArray array];
    NSMutableArray<NSNumber*>* blkEnd = [NSMutableArray array];
    NSMutableArray<NSNumber*>* blkStart = [NSMutableArray array];
    NSMutableDictionary<NSNumber*, NSMutableArray<NSNumber*>*>* usePos = [NSMutableDictionary dictionary];
    for (NSUInteger i = 0; i < nb; i++)
        {
        [defSet addObject:[NSMutableSet set]];
        [ueUse addObject:[NSMutableSet set]];
        [phiResAt addObject:[NSMutableSet set]];
        [phiEdge addObject:[NSMutableSet set]];
        [blkEnd addObject:@0];
        [blkStart addObject:@0];
        }
    NSMutableDictionary<NSNumber*, NSNumber*>* defPos = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber*, NSNumber*>* lastUse = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber*, NSNumber*>* useCount = [NSMutableDictionary dictionary];
    NSMutableArray<NSNumber*>* callPositions = [NSMutableArray array];

    __block NSInteger pos = 0;
    for (NSUInteger bi = 0; bi < nb; bi++)
        {
        XTIRBlock* b = blocks[bi];
        blkStart[bi] = @(pos);
        NSMutableSet<NSNumber*>*defs = defSet[bi], *ue = ueUse[bi];
        for (XTIRInsn* phi in b.phiNodes)
            {
            if (phi.result)
                {
                defPos[@(phi.result.valueId)] = @(pos);
                [defs addObject:@(phi.result.valueId)];
                [phiResAt[bi] addObject:@(phi.result.valueId)];
                }
            pos++;
            }
        void (^recordUse)(XTIROperand*) = ^(XTIROperand* o) {
          if (o.kind != XTIROperandKindUse)
              return;
          NSNumber* v = @(o.valueId);
          if (![defs containsObject:v])
              [ue addObject:v];
          lastUse[v] = @(pos);
          useCount[v] = @(useCount[v].integerValue + 1);
          if (!usePos[v])
              usePos[v] = [NSMutableArray array];
          [usePos[v] addObject:@(pos)];
        };
        // A folded address whose index is a ZExt the x86-64 back end leaves
        // unemitted (registered in foldInfo): the address reads the ZExt's
        // source, so the source is used here too. As the port.
        void (^recordFolded)(XTIRInsn*) = ^(XTIRInsn* ea) {
          for (XTIROperand* fo in ea.operands)
              {
              recordUse(fo);
              XTIRInsn* z = fo.kind == XTIROperandKindUse ? foldInfo[@(fo.valueId)] : nil;
              if (z && z.opcode == XTIROpZExt)
                  for (XTIROperand* zo in z.operands)
                      recordUse(zo);
              }
        };
        for (XTIRInsn* insn in b.instructions)
            {
            for (XTIROperand* o in insn.operands)
                recordUse(o);
            // A folded ElementAddr/FieldAddr is elided: its base/index are read at
            // THIS Load/Store, so extend their live ranges here (else the allocator
            // reuses their register for the Load result and corrupts the base).
            // A Load folded into a VSplat is elided too, so the splat reads the
            // Load's pointer, and through it the base and index of an address
            // folded into that Load.
            if (foldInfo.count && (insn.opcode == XTIROpLoad || insn.opcode == XTIROpStore || insn.opcode == XTIROpVLoad || insn.opcode == XTIROpVStore || insn.opcode == XTIROpVSplat) && insn.operands.count >= 1 && insn.operands[0].kind == XTIROperandKindUse)
                {
                XTIRInsn* fea = foldInfo[@(insn.operands[0].valueId)];
                if (fea)
                    recordFolded(fea);
                if (fea && fea.opcode == XTIROpLoad && fea.operands.count >= 1 && fea.operands[0].kind == XTIROperandKindUse)
                    {
                    XTIRInsn* fea2 = foldInfo[@(fea.operands[0].valueId)];
                    if (fea2)
                        recordFolded(fea2);
                    }
                }
            // A VLoad folded into a vector binop (the x86 back end's
            // computeVecLoadFolds) is read there: its pointer, and the base and
            // index of an address folded into it.
            if (foldInfo.count && insn.operands.count == 2)
                for (XTIROperand* vo in insn.operands)
                    {
                    if (vo.kind != XTIROperandKindUse)
                        continue;
                    XTIRInsn* fv = foldInfo[@(vo.valueId)];
                    if (!fv || fv.opcode != XTIROpVLoad)
                        continue;
                    for (XTIROperand* fo in fv.operands)
                        recordUse(fo);
                    if (fv.operands.count >= 1 && fv.operands[0].kind == XTIROperandKindUse)
                        {
                        XTIRInsn* fea = foldInfo[@(fv.operands[0].valueId)];
                        if (fea)
                            recordFolded(fea);
                        }
                    }
            // A Select-fused ICmp is elided and its compare re-issued AT the
            // Select, so the compare's operands are read here — extend them,
            // or the Select's own arms take their registers and the compare
            // reads whichever arm landed there.
            if (selInfo.count && insn.opcode == XTIROpSelect && insn.operands.count >= 1 && insn.operands[0].kind == XTIROperandKindUse)
                {
                XTIRInsn* sc = selInfo[@(insn.operands[0].valueId)];
                if (sc)
                    for (XTIROperand* so in sc.operands)
                        recordUse(so);
                // ...and a true value computed after the Select's branch (the
                // x86 back end's sSelSink): its operands are read here too.
                if (insn.operands.count >= 2 && insn.operands[1].kind == XTIROperandKindUse)
                    {
                    XTIRInsn* st = selInfo[@(insn.operands[1].valueId)];
                    if (st)
                        for (XTIROperand* so in st.operands)
                            recordUse(so);
                    }
                }
            if ([self isCallOpcode:insn.opcode])
                [callPositions addObject:@(pos)];
            // AddrOf operand ⇒ address-taken ⇒ must live at a real slot, never home.
            if (insn.opcode == XTIROpAddrOf)
                for (XTIROperand* o in insn.operands)
                    if (o.kind == XTIROperandKindUse)
                        [excluded addObject:@(o.valueId)];
            if (insn.result)
                {
                defPos[@(insn.result.valueId)] = @(pos);
                [defs addObject:@(insn.result.valueId)];
                }
            pos++;
            }
        if (b.terminator)
            {
            for (XTIROperand* o in b.terminator.operands)
                recordUse(o);
            if ([self isCallOpcode:b.terminator.opcode])
                [callPositions addObject:@(pos)];
            pos++;
            }
        blkEnd[bi] = @(pos - 1);
        }

    // ── phi-edge uses + successor lists ──────────────────────────────────
    NSMutableArray<NSArray<NSNumber*>*>* succIdx = [NSMutableArray array];
    for (NSUInteger bi = 0; bi < nb; bi++)
        {
        NSMutableArray<NSNumber*>* s = [NSMutableArray array];
        XTIRInsn* t = blocks[bi].terminator;
        if (t)
            for (XTIROperand* o in t.operands)
                if (o.kind == XTIROperandKindBlock && o.blockRef)
                    {
                    NSUInteger si = [blocks indexOfObjectIdenticalTo:o.blockRef];
                    if (si != NSNotFound)
                        [s addObject:@(si)];
                    }
        [succIdx addObject:s];
        }
    for (NSUInteger si = 0; si < nb; si++)
        for (XTIRInsn* phi in blocks[si].phiNodes)
            for (NSUInteger k = 0; k + 1 < phi.operands.count; k += 2)
                {
                XTIROperand *bo = phi.operands[k], *vo = phi.operands[k + 1];
                if (bo.kind != XTIROperandKindBlock || !bo.blockRef)
                    continue;
                if (vo.kind != XTIROperandKindUse)
                    continue;
                NSUInteger predBi = [blocks indexOfObjectIdenticalTo:bo.blockRef];
                if (predBi != NSNotFound)
                    {
                    [phiEdge[predBi] addObject:@(vo.valueId)];
                    useCount[@(vo.valueId)] = @(useCount[@(vo.valueId)].integerValue + 1);
                    if (!usePos[@(vo.valueId)])
                        usePos[@(vo.valueId)] = [NSMutableArray array];
                    [usePos[@(vo.valueId)] addObject:blkEnd[predBi]];
                    }
                }

    // ── backward-dataflow liveness (SSA phi rule) ────────────────────────
    NSMutableArray<NSMutableSet<NSNumber*>*>* liveIn = [NSMutableArray array];
    NSMutableArray<NSMutableSet<NSNumber*>*>* liveOut = [NSMutableArray array];
    for (NSUInteger i = 0; i < nb; i++)
        {
        [liveIn addObject:[NSMutableSet set]];
        [liveOut addObject:[NSMutableSet set]];
        }
    BOOL changed = YES;
    while (changed)
        {
        changed = NO;
        for (NSInteger bi = (NSInteger)nb - 1; bi >= 0; bi--)
            {
            NSMutableSet<NSNumber*>* out = [phiEdge[bi] mutableCopy];
            for (NSNumber* sn in succIdx[bi])
                {
                NSMutableSet* sin = [liveIn[sn.unsignedIntegerValue] mutableCopy];
                [sin minusSet:phiResAt[sn.unsignedIntegerValue]];
                [out unionSet:sin];
                }
            NSMutableSet<NSNumber*>* in = [ueUse[bi] mutableCopy];
            NSMutableSet* od = [out mutableCopy];
            [od minusSet:defSet[bi]];
            [in unionSet:od];
            if (![out isEqualToSet:liveOut[bi]] || ![in isEqualToSet:liveIn[bi]])
                {
                liveOut[bi] = out;
                liveIn[bi] = in;
                changed = YES;
                }
            }
        }

    // ── intervals (doubled positions) ────────────────────────────────────
    NSMutableDictionary<NSNumber*, NSNumber*>* endByVal = [NSMutableDictionary dictionary];
    for (NSUInteger bi = 0; bi < nb; bi++)
        {
        NSInteger be = 2 * blkEnd[bi].integerValue + 2;
        for (NSNumber* v in liveOut[bi])
            {
            NSNumber* cur = endByVal[v];
            if (!cur || be > cur.integerValue)
                endByVal[v] = @(be);
            }
        }
    NSMutableSet<NSNumber*>* allVals = [NSMutableSet setWithArray:defPos.allKeys];
    [allVals addObjectsFromArray:lastUse.allKeys];
    [allVals addObjectsFromArray:endByVal.allKeys];
    NSMutableDictionary<NSNumber*, NSNumber*>* startOf = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber*, NSNumber*>* endOf = [NSMutableDictionary dictionary];
    for (NSNumber* v in allVals)
        {
        NSInteger st = defPos[v] ? 2 * defPos[v].integerValue + 1 : 0;
        NSInteger en = st;
        if (lastUse[v])
            en = MAX(en, 2 * lastUse[v].integerValue);
        if (endByVal[v])
            en = MAX(en, endByVal[v].integerValue);
        startOf[v] = @(st);
        endOf[v] = @(en);
        }

    // ── live segments ────────────────────────────────────────────────────
    // [start,end] above is the HULL, which a loop-carried value fills from its
    // phi to the back edge. Two values conflict only where they are both live,
    // so each value also gets one segment per block it is live in: from the
    // block's start (live-in) or its definition, to the block's end (live-out)
    // or its last use there. A phi additionally occupies a point at the end of
    // each predecessor, where its edge copy writes it; that point may overlap
    // the value copied in on that edge (seg[2]) — they can share a register,
    // which turns the copy into nothing. `related` pairs a phi with its
    // incoming values, so each prefers the other's register.
    NSMutableDictionary<NSNumber*, NSMutableArray<NSArray<NSNumber*>*>*>* segs = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber*, NSMutableArray<NSNumber*>*>* related = [NSMutableDictionary dictionary];
    for (NSNumber* v in allVals)
        {
        NSMutableArray<NSArray<NSNumber*>*>* list = [NSMutableArray array];
        NSInteger dp = defPos[v] ? defPos[v].integerValue : -1;
        for (NSUInteger bi = 0; bi < nb; bi++)
            {
            NSInteger bs = blkStart[bi].integerValue, be = blkEnd[bi].integerValue;
            BOOL inL = [liveIn[bi] containsObject:v], outL = [liveOut[bi] containsObject:v];
            BOOL defHere = dp >= bs && dp <= be;
            if (!inL && !defHere)
                continue;
            NSInteger lo = inL ? 2 * bs : 2 * dp + 1;
            NSInteger hi = lo;
            if (outL)
                hi = 2 * be + 2;
            else
                for (NSNumber* pn in usePos[v])
                    {
                    NSInteger p = pn.integerValue;
                    if (p >= bs && p <= be && 2 * p > hi)
                        hi = 2 * p;
                    }
            [list addObject:@[ @(lo), @(hi), @(-1) ]];
            }
        segs[v] = list;
        }
    for (NSUInteger bi = 0; bi < nb; bi++)
        for (XTIRInsn* phi in blocks[bi].phiNodes)
            {
            if (!phi.result || !segs[@(phi.result.valueId)])
                continue;
            NSNumber* pv = @(phi.result.valueId);
            for (NSUInteger k = 0; k + 1 < phi.operands.count; k += 2)
                {
                XTIROperand *bo = phi.operands[k], *vo = phi.operands[k + 1];
                if (bo.kind != XTIROperandKindBlock || !bo.blockRef)
                    continue;
                NSUInteger predBi = [blocks indexOfObjectIdenticalTo:bo.blockRef];
                if (predBi == NSNotFound)
                    continue;
                NSInteger c = 2 * blkEnd[predBi].integerValue;
                NSInteger allow = vo.kind == XTIROperandKindUse ? (NSInteger)vo.valueId : -1;
                [segs[pv] addObject:@[ @(c), @(c), @(allow) ]];
                if (allow >= 0)
                    {
                    if (!related[pv])
                        related[pv] = [NSMutableArray array];
                    // A back edge's value first: its copy runs on every trip,
                    // the entry's once. In operand order the phi took the
                    // entry value's register and left `i + 64` a copy on the
                    // back edge (array_map's vector loop, 2026-11-02).
                    if (predBi >= bi)
                        [related[pv] insertObject:@(allow) atIndex:0];
                    else
                        [related[pv] addObject:@(allow)];
                    if (!related[@(allow)])
                        related[@(allow)] = [NSMutableArray array];
                    [related[@(allow)] addObject:pv];
                    }
                }
            }
    // A float op is two-address on x86 (`addss d, s` overwrites d), so a result
    // in the register of a first operand that dies here needs no copy. A use
    // ends at 2p and a definition starts at 2p+1, so the pair never conflicts
    // there; this only says which register to prefer. Either operand for + and
    // *, which the back end may swap.
    for (NSUInteger bi = 0; bi < nb; bi++)
        for (XTIRInsn* fi in blocks[bi].instructions)
            {
            if (!fi.result || fi.operands.count < 2)
                continue;
            BOOL comm = fi.opcode == XTIROpFAdd || fi.opcode == XTIROpFMul;
            if (!comm && fi.opcode != XTIROpFSub && fi.opcode != XTIROpFDiv)
                continue;
            NSNumber* rv = @(fi.result.valueId);
            for (NSUInteger k = 0; k < (comm ? 2u : 1u); k++)
                {
                XTIROperand* fop = fi.operands[k];
                if (fop.kind != XTIROperandKindUse)
                    continue;
                NSNumber* ov = @(fop.valueId);
                if (!related[rv])
                    related[rv] = [NSMutableArray array];
                [related[rv] addObject:ov];
                if (!related[ov])
                    related[ov] = [NSMutableArray array];
                [related[ov] addObject:rv];
                }
            }
    // x86's float Select (the only caller that passes selection info) loads
    // its false value into the result's register and then branches to the
    // true value: a result in the register of a false value that dies there
    // needs no copy (C perlin's `g & 1 ? 0 - u : u`, #24). Not a Select beside
    // another on the same condition: that pair is one branch only while
    // neither result is where an arm lives. As the port.
    BOOL (^sameCond)(XTIRInsn*, XTIRInsn*) = ^BOOL(XTIRInsn* a, XTIRInsn* b) {
      if (b.opcode != XTIROpSelect || b.operands.count != 3)
          return NO;
      XTIROperand *x = a.operands[0], *y = b.operands[0];
      return x.kind == XTIROperandKindUse && y.kind == XTIROperandKindUse && x.valueId == y.valueId;
    };
    if (selInfo)
        for (NSUInteger bi = 0; bi < nb; bi++)
            {
            NSArray<XTIRInsn*>* si = blocks[bi].instructions;
            for (NSUInteger i = 0; i < si.count; i++)
                {
                XTIRInsn* sn = si[i];
                if (sn.opcode != XTIROpSelect || !sn.result || sn.operands.count != 3)
                    continue;
                XTIRTypeKind sk = sn.result.type.kind;
                if (sk != XTIRTypeKindF32 && sk != XTIRTypeKindF64)
                    continue;
                if ((i > 0 && sameCond(sn, si[i - 1])) || (i + 1 < si.count && sameCond(sn, si[i + 1])))
                    continue;
                XTIROperand* sf = sn.operands[2];
                if (sf.kind != XTIROperandKindUse)
                    continue;
                NSNumber *rv = @(sn.result.valueId), *ov = @(sf.valueId);
                if (!related[rv])
                    related[rv] = [NSMutableArray array];
                [related[rv] addObject:ov];
                if (!related[ov])
                    related[ov] = [NSMutableArray array];
                [related[ov] addObject:rv];
                }
            }
    // The span of each value's segments, to skip pairs that cannot meet.
    NSMutableDictionary<NSNumber*, NSNumber*>*segLo = [NSMutableDictionary dictionary], *segHi = [NSMutableDictionary dictionary];
    for (NSNumber* v in segs)
        {
        NSInteger lo = NSIntegerMax, hi = NSIntegerMin;
        for (NSArray<NSNumber*>* sg in segs[v])
            {
            lo = MIN(lo, sg[0].integerValue);
            hi = MAX(hi, sg[1].integerValue);
            }
        segLo[v] = @(lo);
        segHi[v] = @(hi);
        }
    BOOL (^conflict)(NSNumber*, NSNumber*) = ^BOOL(NSNumber* x, NSNumber* y) {
      if (segHi[x].integerValue < segLo[y].integerValue || segHi[y].integerValue < segLo[x].integerValue)
          return NO;
      for (NSArray<NSNumber*>* a in segs[x])
          for (NSArray<NSNumber*>* b in segs[y])
              {
              if (a[0].integerValue > b[1].integerValue || b[0].integerValue > a[1].integerValue)
                  continue;
              if (a[2].integerValue == y.integerValue || b[2].integerValue == x.integerValue)
                  continue; // a phi's edge copy meeting the value it copies
              return YES;
              }
      return NO;
    };

    // crosses-a-call: any call's doubled position lies within one of its segments.
    NSMutableSet<NSNumber*>* crossesCall = [NSMutableSet set];
    for (NSNumber* v in allVals)
        {
        for (NSNumber* cp in callPositions)
            {
            NSInteger c = 2 * cp.integerValue;
            BOOL hit = NO;
            for (NSArray<NSNumber*>* sg in segs[v])
                if (sg[0].integerValue <= c && c <= sg[1].integerValue)
                    hit = YES;
            if (hit)
                {
                [crossesCall addObject:v];
                break;
                }
            }
        }

    // ── candidates, split by register class, sorted by use count ─────────
    NSMutableArray<NSNumber*>* gp = [NSMutableArray array];
    NSMutableArray<NSNumber*>* fp = [NSMutableArray array];
    for (NSNumber* v in allVals)
        {
        if ([excluded containsObject:v])
            continue;
        if (useCount[v].integerValue == 0)
            continue; // never read
        XTIRValue* val = fn.values[v];
        XTIRType* t = val.type;
        if (!t)
            continue;
        // A vector value lives in the back end's own vector registers and never
        // reads a GP home. Offered one, a vectorised loop's splats and lanes
        // (dense, short, heavily weighted) took every GP register, and the
        // loop's counter went to a frame slot: int_muldiv loaded, added and
        // stored it every pass (5% on Zen 5). As the port.
        if (t.kind == XTIRTypeKindMemory || t.kind == XTIRTypeKindVoid || t.kind == XTIRTypeKindAgg
            || t.kind == XTIRTypeKindVec)
            continue;
        if ([self isFloatType:t])
            [fp addObject:v];
        else
            [gp addObject:v];
        }
    // Ties broken by PRINT order, not value id. An id is creation order, and
    // a pass that moves or remakes an instruction leaves the two out of step;
    // the self-hosted allocator reads the printed numbering, so an id
    // tie-break gave the same value r14 on one side and r13 on the other
    // (bug 090's last residue). Print order is the one sequence both see.
    // Each use weighted by the loops around it: 1 outside any loop, 8 in one,
    // 64 in two, capped at four deep. A loop is found from the block layout
    // alone — a branch from block j back to block i (i <= j) makes the
    // positions from i's start to j's end its body. Without the weight, a
    // value read on every iteration of an inner loop but live across the
    // whole function (an array's base) ranked as rarely used.
    NSMutableArray<NSNumber*>*loopLo = [NSMutableArray array], *loopHi = [NSMutableArray array];
    for (NSUInteger bi = 0; bi < nb; bi++)
        for (NSNumber* sn in succIdx[bi])
            if (sn.unsignedIntegerValue <= bi)
                {
                [loopLo addObject:blkStart[sn.unsignedIntegerValue]];
                [loopHi addObject:blkEnd[bi]];
                }
    NSMutableDictionary<NSNumber*, NSNumber*>* weight = [NSMutableDictionary dictionary];
    for (NSNumber* v in usePos)
        {
        NSUInteger w = 0;
        for (NSNumber* pn in usePos[v])
            {
            NSInteger p = pn.integerValue;
            NSUInteger depth = 0;
            for (NSUInteger r = 0; r < loopLo.count; r++)
                if (loopLo[r].integerValue <= p && p <= loopHi[r].integerValue)
                    depth++;
            w += (NSUInteger)1 << (3 * MIN(depth, (NSUInteger)4));
            }
        weight[v] = @(w);
        }
    NSArray<XTIRValue*>* printOrder = [fn valuesInPrintOrder];
    NSMutableDictionary<NSNumber*, NSNumber*>* rank = [NSMutableDictionary dictionary];
    for (NSUInteger i = 0; i < printOrder.count; i++)
        rank[@(printOrder[i].valueId)] = @(i);
    // Densest first: loop-weighted uses per unit of live range, compared
    // cross-multiplied so it stays in integers. Raw use count let values that live across a
    // whole loop body take every register and left the loop's short-lived
    // temporaries — the ones on its critical path — in stack slots.
    NSComparator byUsesDesc = ^NSComparisonResult(NSNumber* a, NSNumber* b) {
      NSInteger ua = weight[a].integerValue, ub = weight[b].integerValue;
      NSInteger la = endOf[a].integerValue - startOf[a].integerValue + 1;
      NSInteger lb = endOf[b].integerValue - startOf[b].integerValue + 1;
      NSInteger da = ua * lb, db = ub * la;
      if (da != db)
          return da > db ? NSOrderedAscending : NSOrderedDescending;
      NSInteger ra = rank[a] ? rank[a].integerValue : (NSInteger)a.integerValue + 1000000;
      NSInteger rb = rank[b] ? rank[b].integerValue : (NSInteger)b.integerValue + 1000000;
      return ra < rb ? NSOrderedAscending : NSOrderedDescending; // stable
    };
    [gp sortUsingComparator:byUsesDesc];
    [fp sortUsingComparator:byUsesDesc];

    // ── two-tier assignment with live-range reuse ────────────────────────
    NSMutableArray<NSString*>* usedCallee = [NSMutableArray array];
    NSMutableSet<NSString*>* usedCalleeSet = [NSMutableSet set];
    // assign one register class. `callee`/`caller` are the two tiers; a value is
    // offered caller-saved first when it crosses no call (no prologue save), else
    // only callee-saved. Values whose segments do not conflict share a register,
    // and a value first tries the registers of the values it is copied to or
    // from at a phi, so the copy disappears.
    void (^assign)(NSArray<NSNumber*>*, NSArray<NSString*>*, NSArray<NSString*>*) =
        ^(NSArray<NSNumber*>* cands, NSArray<NSString*>* callee, NSArray<NSString*>* caller) {
          // Build a combined pool: caller-saved first (preferred), then callee-saved.
          NSMutableArray<NSString*>* pool = [NSMutableArray arrayWithArray:caller];
          [pool addObjectsFromArray:callee];
          NSSet<NSString*>* callerSet = [NSSet setWithArray:caller];
          NSSet<NSNumber*>* candSet = [NSSet setWithArray:cands];
          NSUInteger nr = pool.count;
          NSMutableArray<NSMutableArray<NSNumber*>*>* regVals = [NSMutableArray array];
          // A register taken for partners still to come is held for them: a
          // later value that would conflict with one keeps out unless no
          // other register fits. Without it, values allocated between `i + 64`
          // and its phi filled the register the two were to share, and the
          // copy stayed on the back edge (array_map, 2026-11-02).
          NSMutableArray<NSMutableArray<NSNumber*>*>* heldFor = [NSMutableArray array];
          for (NSUInteger i = 0; i < nr; i++)
              {
              [regVals addObject:[NSMutableArray array]];
              [heldFor addObject:[NSMutableArray array]];
              }
          for (NSNumber* v in cands)
              {
              BOOL mayUseCaller = ![crossesCall containsObject:v];
              BOOL (^fitsAny)(NSUInteger) = ^BOOL(NSUInteger r) {
                if (!mayUseCaller && [callerSet containsObject:pool[r]])
                    return NO; // needs callee-saved
                for (NSNumber* y in regVals[r])
                    if (conflict(v, y))
                        return NO;
                return YES;
              };
              BOOL (^fits)(NSUInteger) = ^BOOL(NSUInteger r) {
                if (!fitsAny(r))
                    return NO;
                for (NSNumber* w in heldFor[r])
                    if (![w isEqual:v] && !homeReg[w] && conflict(v, w))
                        return NO;
                return YES;
              };
              NSInteger chosen = -1;
              for (NSNumber* rv in related[v])
                  {
                  NSString* hr = homeReg[rv];
                  NSUInteger r = hr ? [pool indexOfObject:hr] : NSNotFound;
                  if (r != NSNotFound && fits(r))
                      {
                      chosen = (NSInteger)r;
                      break;
                      }
                  }
              // No partner homed yet: take a register its partners will fit
              // too (the ones still to come, in this class, that it does not
              // conflict with), so the phi's copy can still disappear when
              // they come. Greedy order alone gave a loop's `i` and `i + 1`
              // two registers and a copy on every back edge (sieve, array_map,
              // 2026-11-01). As the port.
              NSMutableArray<NSNumber*>* waiting = [NSMutableArray array];
              for (NSNumber* rv in related[v])
                  if (!homeReg[rv] && [candSet containsObject:rv] && !conflict(v, rv) && ![waiting containsObject:rv])
                      [waiting addObject:rv];
              for (NSUInteger r = 0; chosen < 0 && waiting.count && r < nr; r++)
                  {
                  if (!fits(r))
                      continue;
                  BOOL all = YES;
                  for (NSNumber* w in waiting)
                      {
                      if ([crossesCall containsObject:w] && [callerSet containsObject:pool[r]])
                          all = NO;
                      for (NSNumber* y in regVals[r])
                          if (all && conflict(w, y))
                              all = NO;
                      if (!all)
                          break;
                      }
                  if (all)
                      {
                      chosen = (NSInteger)r;
                      [heldFor[r] addObjectsFromArray:waiting];
                      }
                  }
              for (NSUInteger r = 0; chosen < 0 && r < nr; r++)
                  if (fits(r))
                      chosen = (NSInteger)r;
              for (NSUInteger r = 0; chosen < 0 && r < nr; r++)
                  if (fitsAny(r))
                      chosen = (NSInteger)r;
              if (chosen < 0)
                  continue; // unhomed → stays in its slot
              NSString* reg = pool[chosen];
              homeReg[v] = reg;
              [regVals[chosen] addObject:v];
              if (![callerSet containsObject:reg] && ![usedCalleeSet containsObject:reg])
                  {
                  [usedCalleeSet addObject:reg];
                  [usedCallee addObject:reg];
                  }
              }
        };
    assign(gp, gpCallee, gpCaller);
    assign(fp, fpCallee, fpCaller);

    result.usedCalleeSaved = usedCallee;
    return result;
    }

@end
