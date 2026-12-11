// Homing.xc — which values live in registers, and which stay in their slots.
// =========================================================================
//
// self-hosting M8. The port of XTHomingAllocator, shared by every backend that
// homes SSA values in registers. It is not a graph-colouring allocator: every
// value already HAS a frame slot, and this decides which of them additionally
// live in a register so the common case never touches memory. A value that
// misses out simply stays in its slot, which is why the answer can be
// approximate without being wrong.
//
// The shape, in order:
//   * number every instruction, and record where each value is defined, last
//     read, and how often;
//   * backward liveness over the blocks, with the SSA phi rule (a phi's operand
//     is live out of the PREDECESSOR, not into the phi's own block);
//   * live intervals in DOUBLED positions, so a definition at p and a use at p
//     do not look like they overlap;
//   * assign, most-used first, reusing a register for non-overlapping
//     intervals. A value whose interval spans a call may only take a
//     callee-saved register; a phi result takes one exclusively, because the
//     edge copies write it outside the interval model.
//
// Sets are BITSETS over value ids rather than hash sets: liveness is a fixpoint
// over whole-block sets, and one allocation per id per iteration is the
// difference between a compiler that runs on the A9 and one that does not.

#import "Foundation.xc"
#import <Ir>
#import "IrDefs.xc"

class BitSet
    {
    u8* _bits;
    u32 _n; // capacity in BITS

    void init(void)
        {
        _n = (u32)0;
        }

    // The bits are a raw array, which releasing the set does not free:
    // liveness makes several sets per block per round, and every one of them
    // was kept until the compiler exited.
    void dealloc(void)
        {
        if (_bits != (u8*)0)
            delete _bits;
        }

    static BitSet* withCapacity(u32 n)
        {
        BitSet* b = new BitSet();
        b._n = n;
        b._bits = new u8[(n >> 3) + (u32)1];
        for (u32 i = (u32)0; i < (n >> 3) + (u32)1; i = i + (u32)1)
            b._bits[i] = (u8)0;
        return b;
        }

    bool has(u32 i)
        {
        if (i >= _n)
            return false;
        return (_bits[i >> 3] & ((u8)1 << (u8)(i & (u32)7))) != (u8)0;
        }

    void add(u32 i)
        {
        if (i >= _n)
            return;
        _bits[i >> 3] = _bits[i >> 3] | ((u8)1 << (u8)(i & (u32)7));
        }

    void remove(u32 i)
        {
        if (i >= _n)
            return;
        _bits[i >> 3] = _bits[i >> 3] & ~((u8)1 << (u8)(i & (u32)7));
        }

    u32 capacity(void)
        {
        return _n;
        }

    // The first member at or after i, or $FFFF_FFFF: how a walk visits the
    // members without asking about every value (#331).
    u32 nextFrom(u32 i)
        {
        while (i < _n)
            {
            u8 w = _bits[i >> 3];
            if (w == (u8)0)
                {
                i = (i | (u32)7) + (u32)1;
                continue;
                }
            if ((w & ((u8)1 << (u8)(i & (u32)7))) != (u8)0)
                return i;
            i = i + (u32)1;
            }
        return (u32)$FFFF_FFFF;
        }

    void unionWith(BitSet* o)
        {
        for (u32 i = (u32)0; i < (_n >> 3) + (u32)1; i = i + (u32)1)
            _bits[i] = _bits[i] | o._bits[i];
        }

    void minusWith(BitSet* o)
        {
        for (u32 i = (u32)0; i < (_n >> 3) + (u32)1; i = i + (u32)1)
            _bits[i] = _bits[i] & ~o._bits[i];
        }

    void intersectWith(BitSet* o)
        {
        for (u32 i = (u32)0; i < (_n >> 3) + (u32)1; i = i + (u32)1)
            _bits[i] = _bits[i] & o._bits[i];
        }

    void copyFrom(BitSet* o)
        {
        for (u32 i = (u32)0; i < (_n >> 3) + (u32)1; i = i + (u32)1)
            _bits[i] = o._bits[i];
        }

    bool sameAs(BitSet* o)
        {
        for (u32 i = (u32)0; i < (_n >> 3) + (u32)1; i = i + (u32)1)
            if (_bits[i] != o._bits[i])
                return false;
        return true;
        }
    }

    // One piece of a value's liveness, in doubled positions. `allow` is the
    // one value it may overlap: a phi's edge-copy point allows the value that
    // edge copies in (-1: none).
    class Seg
    {
    u32 _lo;
    u32 _hi;
    i64 _allow;
    void init(void)
        {
        }
    static Seg* with(u32 lo, u32 hi, i64 allow)
        {
        Seg* g = new Seg();
        g._lo = lo;
        g._hi = hi;
        g._allow = allow;
        return g;
        }
    }

    class Homing
    {
    IRFunc* _fn;
    Map* _rank; // pid -> position in print order (the tie-break)
    u32 _nv;    // value ids are 0.._nv-1
    u32 _nb;

    Array* _defPos; // Number@ per value, or 0
    Array* _lastUse;
    Array* _useCount;
    Array* _usePos;   // per value: Number@ positions of its uses
    Array* _blkStart; // Number@ per block: its first position
    Array* _weight;   // Number@ per value: uses weighted by loop depth
    BitSet* _excluded;
    Array* _callPos; // Number@

    Array* _defSet; // BitSet@ per block
    Array* _ueUse;
    Array* _phiResAt;
    Array* _phiEdge;
    Array* _blkEnd; // Number@ per block
    Array* _succ;   // Array@ of Number@ per block
    Array* _liveIn;
    Array* _liveOut;

    Array* _start; // Number@ per value, doubled
    Array* _end;
    BitSet* _crossesCall;
    Array* _segs;    // per value: Seg@ list, or 0
    Array* _segLo;   // per value: span of its segments
    Array* _segHi;
    Array* _related; // per value: Number@ phis it feeds / values it is fed
    Map* _home;          // value id (as Number@ key) -> register name
    Array* _usedCallee;  // callee-saved registers actually homed in
    Array* _preExcluded; // ids a BACK END rules out before the run

    void init(void)
        {
        _preExcluded = new Array();
        }

    Map* homes(void)
        {
        return _home;
        }
    // A back end that gives a value a register of its own after the run
    // (x86-64's float constants in xmm16-31, #24).
    void setHome(u32 vid, String* reg)
        {
        _home.set((Hashable*)Number.with(vid), (Object*)reg);
        }

    // The callee-saved registers this function actually homed a value in, in
    // the order the pool offered them. A back end reserves one frame slot per
    // entry and saves/restores them around the body.
    Array* usedCalleeSaved(void)
        {
        return _usedCallee;
        }

    // A back end can rule a value out before the run — an ICmp fused into its
    // branch, an address op folded into a memory operand, a pointer-IV homed in
    // an address register. Each of those is either never emitted or lives
    // somewhere the general allocator does not know about, so a home for it
    // would be a register reserved for nothing.
    void exclude(u32 vid)
        {
        _preExcluded.add((Object*)Number.with(vid));
        }

    // A back end that FOLDS an address op into a Load/Store's memory operand
    // must say so: the folded op is elided, and its base and index are read at
    // the LOAD's position instead of its own. Without extending those live
    // ranges the allocator sees the index die at the elided op and reuses its
    // register for the load's own result, corrupting the base.
    // Keyed by the pointer value's id -> the address instruction.
    Map* _foldInfo;
    void setFoldInfo(Map* m)
        {
        _foldInfo = m;
        }

    // A back end that FUSES an ICmp into a Select must say so for the same
    // reason, and the window is wider: the compare is re-issued AT the Select,
    // several instructions after the ICmp the allocator sees, so its source
    // operands look dead and their registers go to the Select's own arms —
    // which then compare whichever arm landed there. Keyed by the Select's
    // CONDITION value id -> the ICmp instruction.
    Map* _selInfo;
    void setSelInfo(Map* m)
        {
        _selInfo = m;
        }

    // An opcode that emits a runtime call, so a value live across it cannot sit
    // in a caller-saved register. The hidden ones count too — bulk memory ops
    // and the ARC helpers are calls on some backends — and being generous here
    // only nudges a value to callee-saved.
    static bool isCallOp(u16 op)
        {
        return IROp.has(op, OPF_CLOBBERS);
        }

    static bool isFloatTy(String* t)
        {
        return IRType.isFloat(t);
        }

    // The one entry point: assign homes for `fn` out of the two tiers.
    void run(IRFunc* fn, Array* gpCallee, Array* gpCaller,
             Array* fpCallee, Array* fpCaller)
        {
        _fn = fn;
        // Ties broken by PRINT order, not id. In this compiler's own pipeline
        // a pass-created value's pid is appended in creation order, which is
        // not where it prints; the reference ranks by print order for the
        // same reason (bug 090). Both sides must sort by the one sequence
        // both can see.
        _rank = new Map();
        Array* order = fn.valuesInPrintOrder();
        for (u32 i = (u32)0; i < order.count(); i = i + (u32)1)
            _rank.set((Hashable*)Number.with(((IRValue*)order.get(i)).pid()), (Object*)Number.with(i));
        _home = new Map();
        _usedCallee = new Array();
        _nb = fn.blocks().count();
        if (_nb == (u32)0)
            return;
        _nv = fn.byId().count() + (u32)1;
        prepare();
        scan();
        phiEdges();
        liveness();
        intervals();
        weights();
        Array* gp = new Array();
        Array* fp = new Array();
        candidates(gp, fp);
        assign(gp, gpCallee, gpCaller);
        assign(fp, fpCallee, fpCaller);
        }

    void prepare(void)
        {
        _defPos = new Array();
        _lastUse = new Array();
        _useCount = new Array();
        _usePos = new Array();
        _weight = new Array();
        for (u32 i = (u32)0; i < _nv; i = i + (u32)1)
            {
            _defPos.add((Object*)0);
            _lastUse.add((Object*)0);
            _useCount.add((Object*)Number.with((u32)0));
            _usePos.add((Object*)new Array());
            _weight.add((Object*)Number.with((u32)0));
            }
        _excluded = BitSet.withCapacity(_nv);
        for (u32 i = (u32)0; i < _preExcluded.count(); i = i + (u32)1)
            {
            u32 v = ((Number*)_preExcluded.get(i)).asU32();
            if (v < _nv)
                _excluded.add(v);
            }
        _callPos = new Array();
        _defSet = new Array();
        _ueUse = new Array();
        _phiResAt = new Array();
        _phiEdge = new Array();
        _blkEnd = new Array();
        _succ = new Array();
        _liveIn = new Array();
        _liveOut = new Array();
        // Each block's index, once (#331): blockIndexOf scanned the block list
        // for every edge and phi operand, quadratic in a function's blocks.
        _blkIdx = new Map();
        for (u32 i = (u32)0; i < _nb; i = i + (u32)1)
            _blkIdx.set((Hashable*)_fn.blocks().get(i), (Object*)Number.with(i));
        for (u32 i = (u32)0; i < _nb; i = i + (u32)1)
            {
            _defSet.add((Object*)BitSet.withCapacity(_nv));
            _ueUse.add((Object*)BitSet.withCapacity(_nv));
            _phiResAt.add((Object*)BitSet.withCapacity(_nv));
            _phiEdge.add((Object*)BitSet.withCapacity(_nv));
            _liveIn.add((Object*)BitSet.withCapacity(_nv));
            _liveOut.add((Object*)BitSet.withCapacity(_nv));
            _blkEnd.add((Object*)Number.with((u32)0));
            }
        }

    void bumpUse(u32 v, u32 pos, BitSet* defs, BitSet* ue)
        {
        if (v >= _nv)
            return;
        if (!defs.has(v))
            ue.add(v);
        _lastUse.set(v, (Object*)Number.with(pos));
        u32 c = ((Number*)_useCount.get(v)).asU32();
        _useCount.set(v, (Object*)Number.with(c + (u32)1));
        ((Array*)_usePos.get(v)).add((Object*)Number.with(pos));
        }

    void recordUses(IRInsn* insn, u32 pos, BitSet* defs, BitSet* ue)
        {
        for (u32 i = (u32)0; i < insn.ops().count(); i = i + (u32)1)
            {
            IROperand* o = (IROperand*)insn.ops().get(i);
            if (o.kind() != (u8)OPK_USE || o.val() == 0)
                continue;
            bumpUse(o.val().pid(), pos, defs, ue);
            }
        }

    // A folded address whose index is a ZExt the x86-64 back end leaves
    // unemitted (_zxIdx, registered in the fold info): the address reads the
    // ZExt's source, so the source is used here too.
    void recordFoldedIndex(IRInsn* ea, u32 pos, BitSet* defs, BitSet* ue)
        {
        for (u32 i = (u32)0; i < ea.ops().count(); i = i + (u32)1)
            {
            IROperand* o = (IROperand*)ea.ops().get(i);
            if (o.kind() != (u8)OPK_USE || o.val() == 0)
                continue;
            Object* z = _foldInfo.get((Hashable*)Number.with(o.val().pid()));
            if (z != 0 && ((IRInsn*)z).isOp(opZExt))
                recordUses((IRInsn*)z, pos, defs, ue);
            }
        }

    void scan(void)
        {
        u32 pos = (u32)0;
        _blkStart = new Array();
        for (u32 bi = (u32)0; bi < _nb; bi = bi + (u32)1)
            {
            _blkStart.add((Object*)Number.with(pos));
            IRBlock* b = (IRBlock*)_fn.blocks().get(bi);
            BitSet* defs = (BitSet*)_defSet.get(bi);
            BitSet* ue = (BitSet*)_ueUse.get(bi);
            for (u32 i = (u32)0; i < b.phis().count(); i = i + (u32)1)
                {
                IRInsn* phi = (IRInsn*)b.phis().get(i);
                if (phi.res() != 0)
                    {
                    u32 v = phi.res().pid();
                    _defPos.set(v, (Object*)Number.with(pos));
                    defs.add(v);
                    ((BitSet*)_phiResAt.get(bi)).add(v);
                    }
                pos = pos + (u32)1;
                }
            for (u32 i = (u32)0; i < b.insns().count(); i = i + (u32)1)
                {
                IRInsn* insn = (IRInsn*)b.insns().get(i);
                recordUses(insn, pos, defs, ue);
                // A Load folded into a VSplat is elided too, so the splat reads
                // the Load's pointer, and through it the base and index of an
                // address folded into that Load.
                if (_foldInfo != 0 && insn.ops().count() >= 1 && (insn.isOp(opLoad) || insn.isOp(opStore) || insn.isOp(opVLoad) || insn.isOp(opVStore) || insn.isOp(opVSplat)))
                    {
                    IROperand* p0 = (IROperand*)insn.ops().get((u32)0);
                    if (p0.kind() == (u8)OPK_USE && p0.val() != 0)
                        {
                        Object* fea = _foldInfo.get((Hashable*)Number.with(p0.val().pid()));
                        if (fea != 0)
                            {
                            recordUses((IRInsn*)fea, pos, defs, ue);
                            recordFoldedIndex((IRInsn*)fea, pos, defs, ue);
                            IRInsn* fi = (IRInsn*)fea;
                            if (fi.isOp(opLoad) && fi.ops().count() >= 1)
                                {
                                IROperand* q0 = (IROperand*)fi.ops().get((u32)0);
                                if (q0.kind() == (u8)OPK_USE && q0.val() != 0)
                                    {
                                    Object* fea2 = _foldInfo.get((Hashable*)Number.with(q0.val().pid()));
                                    if (fea2 != 0)
                                        { recordUses((IRInsn*)fea2, pos, defs, ue); recordFoldedIndex((IRInsn*)fea2, pos, defs, ue); }
                                    }
                                }
                            }
                        }
                    }
                // A VLoad folded into a vector binop is read there: its
                // pointer, and the base and index of an address folded into it.
                if (_foldInfo != 0 && insn.ops().count() == (u32)2)
                    {
                    for (u32 k = (u32)0; k < (u32)2; k = k + (u32)1)
                        {
                        IROperand* vo = (IROperand*)insn.ops().get(k);
                        if (vo.kind() != (u8)OPK_USE || vo.val() == 0)
                            continue;
                        Object* fv = _foldInfo.get((Hashable*)Number.with(vo.val().pid()));
                        if (fv == 0 || !((IRInsn*)fv).isOp(opVLoad))
                            continue;
                        recordUses((IRInsn*)fv, pos, defs, ue);
                        IROperand* q0 = (IROperand*)((IRInsn*)fv).ops().get((u32)0);
                        if (q0.kind() == (u8)OPK_USE && q0.val() != 0)
                            {
                            Object* fea = _foldInfo.get((Hashable*)Number.with(q0.val().pid()));
                            if (fea != 0)
                                {
                                recordUses((IRInsn*)fea, pos, defs, ue);
                                recordFoldedIndex((IRInsn*)fea, pos, defs, ue);
                                }
                            }
                        }
                    }
                if (_selInfo != 0 && insn.ops().count() >= 1 && insn.isOp(opSelect))
                    {
                    IROperand* c0 = (IROperand*)insn.ops().get((u32)0);
                    if (c0.kind() == (u8)OPK_USE && c0.val() != 0)
                        {
                        Object* sc = _selInfo.get((Hashable*)Number.with(c0.val().pid()));
                        if (sc != 0)
                            recordUses((IRInsn*)sc, pos, defs, ue);
                        }
                    // ...and a true value computed after the Select's branch
                    // (the x86 back end's _selSink): its operands are read
                    // here too. As the reference.
                    if (insn.ops().count() >= (u32)2)
                        {
                        IROperand* t1 = (IROperand*)insn.ops().get((u32)1);
                        if (t1.kind() == (u8)OPK_USE && t1.val() != 0)
                            {
                            Object* st = _selInfo.get((Hashable*)Number.with(t1.val().pid()));
                            if (st != 0)
                                recordUses((IRInsn*)st, pos, defs, ue);
                            }
                        }
                    }
                if (Homing.isCallOp(insn.opc()))
                    _callPos.add((Object*)Number.with(pos));
                // An AddrOf operand is address-TAKEN: it must live at a real
                // slot, so it never gets a home.
                if (insn.isOp(opAddrOf))
                    for (u32 k = (u32)0; k < insn.ops().count(); k = k + (u32)1)
                        {
                        IROperand* o = (IROperand*)insn.ops().get(k);
                        if (o.kind() == (u8)OPK_USE && o.val() != 0)
                            _excluded.add(o.val().pid());
                        }
                if (insn.res() != 0)
                    {
                    _defPos.set(insn.res().pid(), (Object*)Number.with(pos));
                    defs.add(insn.res().pid());
                    }
                pos = pos + (u32)1;
                }
            if (b.term() != 0)
                {
                recordUses(b.term(), pos, defs, ue);
                if (Homing.isCallOp(b.term().opc()))
                    _callPos.add((Object*)Number.with(pos));
                // An Invoke's result is defined where it ends its block (it
                // lives on into its normal successor).
                if (b.term().res() != 0)
                    {
                    _defPos.set(b.term().res().pid(), (Object*)Number.with(pos));
                    defs.add(b.term().res().pid());
                    }
                pos = pos + (u32)1;
                }
            _blkEnd.set(bi, (Object*)Number.with(pos - (u32)1));
            }
        }

    Map* _blkIdx;   // IRBlock -> its index in _fn.blocks()

    i32 blockIndexOf(IRBlock* b)
        {
        Object* o = _blkIdx.get((Hashable*)b);
        return o == (Object*)0 ? (i32)-1 : (i32)((Number*)o).asU32();
        }

    // A phi operand is a use on the PREDECESSOR's edge, which is what makes the
    // liveness rule an SSA one.
    void phiEdges(void)
        {
        for (u32 bi = (u32)0; bi < _nb; bi = bi + (u32)1)
            {
            IRBlock* b = (IRBlock*)_fn.blocks().get(bi);
            Array* s = new Array();
            if (b.term() != 0)
                for (u32 i = (u32)0; i < b.term().ops().count(); i = i + (u32)1)
                    {
                    IROperand* o = (IROperand*)b.term().ops().get(i);
                    if (o.kind() != (u8)OPK_BLOCK || o.blk() == 0)
                        continue;
                    i32 si = blockIndexOf(o.blk());
                    if (si >= (i32)0)
                        s.add((Object*)Number.with((u32)si));
                    }
            _succ.add((Object*)s);
            }
        for (u32 si = (u32)0; si < _nb; si = si + (u32)1)
            {
            IRBlock* b = (IRBlock*)_fn.blocks().get(si);
            for (u32 i = (u32)0; i < b.phis().count(); i = i + (u32)1)
                {
                IRInsn* phi = (IRInsn*)b.phis().get(i);
                for (u32 k = (u32)0; k + (u32)1 < phi.ops().count(); k = k + (u32)2)
                    {
                    IROperand* bo = (IROperand*)phi.ops().get(k);
                    IROperand* vo = (IROperand*)phi.ops().get(k + (u32)1);
                    if (bo.kind() != (u8)OPK_BLOCK || bo.blk() == 0)
                        continue;
                    if (vo.kind() != (u8)OPK_USE || vo.val() == 0)
                        continue;
                    i32 pbi = blockIndexOf(bo.blk());
                    if (pbi < (i32)0)
                        continue;
                    u32 v = vo.val().pid();
                    ((BitSet*)_phiEdge.get((u32)pbi)).add(v);
                    u32 c = ((Number*)_useCount.get(v)).asU32();
                    _useCount.set(v, (Object*)Number.with(c + (u32)1));
                    ((Array*)_usePos.get(v)).add(_blkEnd.get((u32)pbi));
                    }
                }
            }
        }

    void liveness(void)
        {
        bool changed = true;
        while (changed)
            {
            changed = false;
            u32 bi = _nb;
            while (bi > (u32)0)
                {
                bi = bi - (u32)1;
                BitSet* out = BitSet.withCapacity(_nv);
                out.copyFrom((BitSet*)_phiEdge.get(bi));
                Array* succ = (Array*)_succ.get(bi);
                for (u32 i = (u32)0; i < succ.count(); i = i + (u32)1)
                    {
                    u32 sn = ((Number*)succ.get(i)).asU32();
                    BitSet* sin = BitSet.withCapacity(_nv);
                    sin.copyFrom((BitSet*)_liveIn.get(sn));
                    sin.minusWith((BitSet*)_phiResAt.get(sn));
                    out.unionWith(sin);
                    }
                BitSet* live = BitSet.withCapacity(_nv);
                live.copyFrom((BitSet*)_ueUse.get(bi));
                BitSet* od = BitSet.withCapacity(_nv);
                od.copyFrom(out);
                od.minusWith((BitSet*)_defSet.get(bi));
                live.unionWith(od);
                if (!out.sameAs((BitSet*)_liveOut.get(bi)) || !live.sameAs((BitSet*)_liveIn.get(bi)))
                    {
                    _liveOut.set(bi, (Object*)out);
                    _liveIn.set(bi, (Object*)live);
                    changed = true;
                    }
                }
            }
        }

    // Positions are DOUBLED so that a value defined at p and one last read at p
    // do not overlap: the definition starts at 2p+1, a use ends at 2p.
    void intervals(void)
        {
        _start = new Array();
        _end = new Array();
        for (u32 i = (u32)0; i < _nv; i = i + (u32)1)
            {
            _start.add((Object*)0);
            _end.add((Object*)0);
            }
        Array* endByVal = new Array();
        for (u32 i = (u32)0; i < _nv; i = i + (u32)1)
            endByVal.add((Object*)0);
        for (u32 bi = (u32)0; bi < _nb; bi = bi + (u32)1)
            {
            u32 be = (u32)2 * ((Number*)_blkEnd.get(bi)).asU32() + (u32)2;
            BitSet* lo = (BitSet*)_liveOut.get(bi);
            for (u32 v = lo.nextFrom((u32)0); v < _nv; v = lo.nextFrom(v + (u32)1))
                {
                Object* cur = endByVal.get(v);
                if (cur == 0 || be > ((Number*)cur).asU32())
                    endByVal.set(v, (Object*)Number.with(be));
                }
            }
        for (u32 v = (u32)0; v < _nv; v = v + (u32)1)
            {
            Object* dp = _defPos.get(v);
            Object* lu = _lastUse.get(v);
            Object* eb = endByVal.get(v);
            if (dp == 0 && lu == 0 && eb == 0)
                continue;
            u32 st = dp == 0 ? (u32)0 : (u32)2 * ((Number*)dp).asU32() + (u32)1;
            u32 en = st;
            if (lu != 0)
                {
                u32 e2 = (u32)2 * ((Number*)lu).asU32();
                if (e2 > en)
                    en = e2;
                }
            if (eb != 0)
                {
                u32 e3 = ((Number*)eb).asU32();
                if (e3 > en)
                    en = e3;
                }
            _start.set(v, (Object*)Number.with(st));
            _end.set(v, (Object*)Number.with(en));
            }
        segments();
        // A value crosses a call when some call position lies in one of its
        // segments. The positions, doubled as the segments are, sorted once;
        // each segment asks for the first position at or after its start
        // (#331: every value tested every call against every segment).
        _crossesCall = BitSet.withCapacity(_nv);
        u32 nc = _callPos.count();
        if (nc == (u32)0)
            return;
        u32* calls = new u32[nc];
        for (u32 i = (u32)0; i < nc; i = i + (u32)1)
            calls[i] = (u32)2 * ((Number*)_callPos.get(i)).asU32();
        for (u32 i = (u32)1; i < nc; i = i + (u32)1)
            {
            u32 c = calls[i];
            u32 j = i;
            while (j > (u32)0 && calls[j - (u32)1] > c)
                {
                calls[j] = calls[j - (u32)1];
                j = j - (u32)1;
                }
            calls[j] = c;
            }
        for (u32 v = (u32)0; v < _nv; v = v + (u32)1)
            {
            Array* sg = (Array*)_segs.get(v);
            if (sg == (Array*)0)
                continue;
            for (u32 k = (u32)0; k < sg.count(); k = k + (u32)1)
                {
                Seg* g = (Seg*)sg.get(k);
                u32 lo = (u32)0;
                u32 hi = nc;
                while (lo < hi)
                    {
                    u32 mid = (lo + hi) / (u32)2;
                    if (calls[mid] < g._lo)
                        lo = mid + (u32)1;
                    else
                        hi = mid;
                    }
                if (lo < nc && calls[lo] <= g._hi)
                    {
                    _crossesCall.add(v);
                    k = sg.count();
                    }
                }
            }
        delete calls;
        }

    // The hull [start,end] is filled by a loop-carried value from its phi to
    // the back edge. Two values conflict only where BOTH are live, so each
    // value also gets one segment per block it is live in: from the block's
    // start (live-in) or its definition, to the block's end (live-out) or its
    // last use there. A phi additionally occupies a point at the end of each
    // predecessor, where its edge copy writes it; that point may overlap the
    // value copied in on that edge, so the two can share a register and the
    // copy disappears. `_related` pairs a phi with its incoming values, so
    // each prefers the other's register. Mirrors the original.
    void segments(void)
        {
        _segs = new Array();
        _related = new Array();
        _segLo = new Array();
        _segHi = new Array();
        // Each block's first and last position, unboxed once (#331): the loop
        // below reads them for every value and every block.
        u32* blkS = new u32[_nb + (u32)1];
        u32* blkE = new u32[_nb + (u32)1];
        for (u32 bi = (u32)0; bi < _nb; bi = bi + (u32)1)
            {
            blkS[bi] = ((Number*)_blkStart.get(bi)).asU32();
            blkE[bi] = ((Number*)_blkEnd.get(bi)).asU32();
            }
        // Each value's live-in blocks, in block order, gathered from the sets
        // once; and the block holding each position (the blocks' positions run
        // in order and do not overlap). The loop below visits only a value's
        // live-in blocks and the one it is defined in, where it asked every
        // block about every value (#331).
        Array* inBlocks = new Array();
        for (u32 v = (u32)0; v < _nv; v = v + (u32)1)
            inBlocks.add((Object*)0);
        for (u32 bi = (u32)0; bi < _nb; bi = bi + (u32)1)
            {
            BitSet* li = (BitSet*)_liveIn.get(bi);
            for (u32 v = li.nextFrom((u32)0); v < _nv; v = li.nextFrom(v + (u32)1))
                {
                Array* l = (Array*)inBlocks.get(v);
                if (l == (Array*)0)
                    {
                    l = new Array();
                    inBlocks.set(v, (Object*)l);
                    }
                l.add((Object*)Number.with(bi));
                }
            }
        for (u32 v = (u32)0; v < _nv; v = v + (u32)1)
            {
            _related.add((Object*)0);
            _segLo.add((Object*)0);
            _segHi.add((Object*)0);
            if (_start.get(v) == 0)
                {
                _segs.add((Object*)0);
                continue;
                }
            Array* list = new Array();
            Object* dpo = _defPos.get(v);
            bool hasDef = dpo != 0;
            u32 dp = hasDef ? ((Number*)dpo).asU32() : (u32)0;
            // The block the definition is in, if any: block starts never
            // decrease, so it is the last block starting at or before dp, when
            // that block's range holds dp (an empty block's holds nothing).
            u32 defBlk = (u32)$FFFF_FFFF;
            if (hasDef && _nb > (u32)0 && blkS[0] <= dp)
                {
                u32 lo = (u32)0;
                u32 hi = _nb - (u32)1;
                while (lo < hi)
                    {
                    u32 mid = lo + (hi - lo + (u32)1) / (u32)2;
                    if (blkS[mid] <= dp)
                        lo = mid;
                    else
                        hi = mid - (u32)1;
                    }
                if (dp <= blkE[lo] && blkE[lo] + (u32)1 > blkS[lo])
                    defBlk = lo;
                }
            Array* il = (Array*)inBlocks.get(v);
            u32 ilN = il == (Array*)0 ? (u32)0 : il.count();
            u32 ii = (u32)0;
            bool defDone = defBlk == (u32)$FFFF_FFFF;
            while (ii < ilN || !defDone)
                {
                u32 nextIn = ii < ilN ? ((Number*)il.get(ii)).asU32() : (u32)$FFFF_FFFF;
                u32 bi = nextIn;
                if (!defDone && defBlk <= nextIn)
                    {
                    bi = defBlk;
                    defDone = true;
                    if (defBlk == nextIn)
                        ii = ii + (u32)1;
                    }
                else
                    ii = ii + (u32)1;
                u32 bs = blkS[bi];
                u32 be = blkE[bi];
                bool inL = ((BitSet*)_liveIn.get(bi)).has(v);
                bool outL = ((BitSet*)_liveOut.get(bi)).has(v);
                bool defHere = hasDef && dp >= bs && dp <= be;
                if (!inL && !defHere)
                    continue;
                u32 lo = inL ? (u32)2 * bs : (u32)2 * dp + (u32)1;
                u32 hi = lo;
                if (outL)
                    hi = (u32)2 * be + (u32)2;
                else
                    {
                    Array* ps = (Array*)_usePos.get(v);
                    for (u32 i = (u32)0; i < ps.count(); i = i + (u32)1)
                        {
                        u32 p = ((Number*)ps.get(i)).asU32();
                        if (p >= bs && p <= be && (u32)2 * p > hi)
                            hi = (u32)2 * p;
                        }
                    }
                list.add((Object*)Seg.with(lo, hi, (i64)-1));
                }
            _segs.add((Object*)list);
            }
        delete blkS;
        delete blkE;
        for (u32 bi = (u32)0; bi < _nb; bi = bi + (u32)1)
            {
            IRBlock* b = (IRBlock*)_fn.blocks().get(bi);
            for (u32 i = (u32)0; i < b.phis().count(); i = i + (u32)1)
                {
                IRInsn* phi = (IRInsn*)b.phis().get(i);
                if (phi.res() == 0)
                    continue;
                u32 pv = phi.res().pid();
                Array* pl = (Array*)_segs.get(pv);
                if (pl == (Array*)0)
                    continue;
                for (u32 k = (u32)0; k + (u32)1 < phi.ops().count(); k = k + (u32)2)
                    {
                    IROperand* bo = (IROperand*)phi.ops().get(k);
                    IROperand* vo = (IROperand*)phi.ops().get(k + (u32)1);
                    if (bo.kind() != (u8)OPK_BLOCK || bo.blk() == 0)
                        continue;
                    i32 pbi = blockIndexOf(bo.blk());
                    if (pbi < (i32)0)
                        continue;
                    u32 c = (u32)2 * ((Number*)_blkEnd.get((u32)pbi)).asU32();
                    i64 allow = (vo.kind() == (u8)OPK_USE && vo.val() != 0) ? (i64)vo.val().pid() : (i64)-1;
                    pl.add((Object*)Seg.with(c, c, allow));
                    if (allow >= (i64)0)
                        {
                        // A back edge's value first: its copy runs on every
                        // trip, the entry's once (array_map, 2026-11-02). As
                        // the original.
                        if (pbi >= (i32)bi)
                            relateFirst(pv, (u32)allow);
                        else
                            relate(pv, (u32)allow);
                        relate((u32)allow, pv);
                        }
                    }
                }
            }
        // A float op is two-address on x86 (`addss d, s` overwrites d), so a
        // result in the register of a first operand that dies here needs no
        // copy. A use ends at 2p and a definition starts at 2p+1, so the pair
        // never conflicts there; this only says which register to prefer.
        // Either operand for + and *, which the back end may swap.
        for (u32 bi = (u32)0; bi < _nb; bi = bi + (u32)1)
            {
            IRBlock* b = (IRBlock*)_fn.blocks().get(bi);
            for (u32 i = (u32)0; i < b.insns().count(); i = i + (u32)1)
                {
                IRInsn* fi = (IRInsn*)b.insns().get(i);
                if (fi.res() == 0 || fi.ops().count() < (u32)2)
                    continue;
                u16 fo = fi.opc();
                bool comm = fo == opFAdd || fo == opFMul;
                if (!comm && fo != opFSub && fo != opFDiv)
                    continue;
                u32 rv = fi.res().pid();
                for (u32 k = (u32)0; k < (comm ? (u32)2 : (u32)1); k = k + (u32)1)
                    {
                    IROperand* fop = (IROperand*)fi.ops().get(k);
                    if (fop.kind() != (u8)OPK_USE || fop.val() == 0 || fop.val().pid() >= _nv)
                        continue;
                    relate(rv, fop.val().pid());
                    relate(fop.val().pid(), rv);
                    }
                }
            }
        // x86's float Select (the only caller that passes selection info)
        // loads its false value into the result's register and then branches
        // to the true value: a result in the register of a false value that
        // dies there needs no copy (C perlin's `g & 1 ? 0 - u : u`, #24).
        // Not a Select beside another on the same condition: that pair is one
        // branch only while neither result is where an arm lives.
        if (_selInfo != 0)
            for (u32 bi = (u32)0; bi < _nb; bi = bi + (u32)1)
                {
                Array* si = ((IRBlock*)_fn.blocks().get(bi)).insns();
                for (u32 i = (u32)0; i < si.count(); i = i + (u32)1)
                    {
                    IRInsn* sn = (IRInsn*)si.get(i);
                    if (!sn.isOp(opSelect) || sn.res() == 0 || sn.ops().count() != 3)
                        continue;
                    String* sty = sn.res().ty();
                    if (!IRType.is(sty, tyF32) && !IRType.is(sty, tyF64))
                        continue;
                    if ((i > (u32)0 && selSameCond(sn, (IRInsn*)si.get(i - (u32)1)))
                        || (i + (u32)1 < si.count() && selSameCond(sn, (IRInsn*)si.get(i + (u32)1))))
                        continue;
                    IROperand* sf = (IROperand*)sn.ops().get((u32)2);
                    if (sf.kind() != (u8)OPK_USE || sf.val() == 0 || sf.val().pid() >= _nv)
                        continue;
                    relate(sn.res().pid(), sf.val().pid());
                    relate(sf.val().pid(), sn.res().pid());
                    }
                }
        for (u32 v = (u32)0; v < _nv; v = v + (u32)1)
            {
            Array* sg = (Array*)_segs.get(v);
            if (sg == (Array*)0 || sg.count() == (u32)0)
                continue;
            u32 lo = ((Seg*)sg.get((u32)0))._lo;
            u32 hi = ((Seg*)sg.get((u32)0))._hi;
            for (u32 k = (u32)1; k < sg.count(); k = k + (u32)1)
                {
                Seg* g = (Seg*)sg.get(k);
                if (g._lo < lo) lo = g._lo;
                if (g._hi > hi) hi = g._hi;
                }
            _segLo.set(v, (Object*)Number.with(lo));
            _segHi.set(v, (Object*)Number.with(hi));
            }
        }

    // Is o a Select on the same condition value as s?
    static bool selSameCond(IRInsn* s, IRInsn* o)
        {
        if (!o.isOp(opSelect) || o.ops().count() != 3)
            return false;
        IROperand* a = (IROperand*)s.ops().get((u32)0);
        IROperand* b = (IROperand*)o.ops().get((u32)0);
        return a.kind() == (u8)OPK_USE && b.kind() == (u8)OPK_USE && a.val() != 0 && a.val() == b.val();
        }

    void relateFirst(u32 a, u32 b)
        {
        if (a >= _nv)
            return;
        Array* l = (Array*)_related.get(a);
        if (l == (Array*)0)
            {
            l = new Array();
            _related.set(a, (Object*)l);
            }
        l.insert((u32)0, (Object*)Number.with(b));
        }

    void relate(u32 a, u32 b)
        {
        if (a >= _nv)
            return;
        Array* l = (Array*)_related.get(a);
        if (l == (Array*)0)
            {
            l = new Array();
            _related.set(a, (Object*)l);
            }
        l.add((Object*)Number.with(b));
        }

    // Do x and y need different registers? Only where both are live, and a
    // phi's edge copy does not collide with the value it copies.
    bool conflict(u32 x, u32 y)
        {
        Array* sx = (Array*)_segs.get(x);
        Array* sy = (Array*)_segs.get(y);
        if (sx == (Array*)0 || sy == (Array*)0 || sx.count() == (u32)0 || sy.count() == (u32)0)
            return false;
        if (((Number*)_segHi.get(x)).asU32() < ((Number*)_segLo.get(y)).asU32()
            || ((Number*)_segHi.get(y)).asU32() < ((Number*)_segLo.get(x)).asU32())
            return false;
        for (u32 i = (u32)0; i < sx.count(); i = i + (u32)1)
            {
            Seg* a = (Seg*)sx.get(i);
            for (u32 j = (u32)0; j < sy.count(); j = j + (u32)1)
                {
                Seg* b = (Seg*)sy.get(j);
                if (a._lo > b._hi || b._lo > a._hi)
                    continue;
                if (a._allow == (i64)y || b._allow == (i64)x)
                    continue;
                return true;
                }
            }
        return false;
        }

    // Every value that could take a register, split by class and ordered by how
    // often it is read — most-used first, ties by id so the answer is a property
    // of the program and not of a hash order.
    void candidates(Array* gp, Array* fp)
        {
        for (u32 v = (u32)0; v < _nv; v = v + (u32)1)
            {
            if (_start.get(v) == 0)
                continue;
            if (_excluded.has(v))
                continue;
            if (((Number*)_useCount.get(v)).asU32() == (u32)0)
                continue; // never read
            IRValue* val = _fn.valueWithId(v);
            if (val == 0 || val.ty() == 0)
                continue;
            String* t = val.ty();
            // A vector value lives in the back end's own vector registers and
            // never reads a GP home. Offered one, a vectorised loop's splats
            // and lanes (dense, short, heavily weighted) took every GP
            // register, and the loop's counter went to a frame slot:
            // int_muldiv loaded, added and stored it every pass (5% on Zen 5).
            if (IRType.is(t, tyMem) || IRType.is(t, tyVoid) || IRType.isAgg(t)
                || IRType.isVec(t))
                continue;
            if (Homing.isFloatTy(t))
                fp.add((Object*)Number.with(v));
            else
                gp.add((Object*)Number.with(v));
            }
        sortByUses(gp);
        sortByUses(fp);
        }

    // Each use weighted by the loops around it: 1 outside any loop, 8 in one,
    // 64 in two, capped at four deep. A loop is found from the block layout
    // alone — a branch from block j back to block i (i <= j) makes the
    // positions from i's start to j's end its body. Without the weight, a
    // value read on every iteration of an inner loop but live across the
    // whole function (an array's base) ranked as rarely used.
    void weights(void)
        {
        Array* lo = new Array();
        Array* hi = new Array();
        for (u32 bi = (u32)0; bi < _nb; bi = bi + (u32)1)
            {
            Array* s = (Array*)_succ.get(bi);
            for (u32 k = (u32)0; k < s.count(); k = k + (u32)1)
                {
                u32 si = ((Number*)s.get(k)).asU32();
                if (si <= bi)
                    {
                    lo.add(_blkStart.get(si));
                    hi.add(_blkEnd.get(bi));
                    }
                }
            }
        for (u32 v = (u32)0; v < _nv; v = v + (u32)1)
            {
            Array* ps = (Array*)_usePos.get(v);
            u32 w = (u32)0;
            for (u32 i = (u32)0; i < ps.count(); i = i + (u32)1)
                {
                u32 p = ((Number*)ps.get(i)).asU32();
                u32 depth = (u32)0;
                for (u32 r = (u32)0; r < lo.count(); r = r + (u32)1)
                    if (((Number*)lo.get(r)).asU32() <= p && p <= ((Number*)hi.get(r)).asU32())
                        depth = depth + (u32)1;
                if (depth > (u32)4)
                    depth = (u32)4;
                w = w + ((u32)1 << ((u32)3 * depth));
                }
            _weight.set(v, (Object*)Number.with(w));
            }
        }

    // Stable, in the order the insertion sort gave, on keys read once per
    // value (#331): the comparator (keyLess, below) read three boxed arrays
    // and a map for both sides of every comparison.
    void sortByUses(Array* a)
        {
        u32 n = a.count();
        if (n < (u32)2)
            return;
        u64* wt = new u64[n];
        u64* ln = new u64[n];
        u32* rk = new u32[n];
        for (u32 i = (u32)0; i < n; i = i + (u32)1)
            {
            Number* v = (Number*)a.get(i);
            wt[i] = (u64)((Number*)_weight.get(v.asU32())).asU32();
            ln[i] = (u64)(((Number*)_end.get(v.asU32())).asU32() - ((Number*)_start.get(v.asU32())).asU32()) + (u64)1;
            Object* r = _rank.get((Hashable*)v);
            rk[i] = r == (Object*)0 ? v.asU32() + (u32)1000000 : ((Number*)r).asU32();
            }
        // A bottom-up merge sort of the indices (#335): it takes from the
        // right run only when that element is strictly less, so equal keys
        // keep the order the insertion sort it replaces left them in.
        u32* src = new u32[n];
        u32* dst = new u32[n];
        for (u32 i = 0; i < n; i = i + 1)
            src[i] = i;
        u32 width = 1;
        while (width < n)
            {
            u32 lo = 0;
            while (lo < n)
                {
                u32 mid = lo + width < n ? lo + width : n;
                u32 hi = mid + width < n ? mid + width : n;
                u32 x = lo;
                u32 y = mid;
                for (u32 k = lo; k < hi; k = k + 1)
                    {
                    bool takeY = x >= mid
                        || (y < hi && keyLess(wt[src[y]], ln[src[y]], rk[src[y]], wt[src[x]], ln[src[x]], rk[src[x]]));
                    if (takeY)
                        {
                        dst[k] = src[y];
                        y = y + 1;
                        }
                    else
                        {
                        dst[k] = src[x];
                        x = x + 1;
                        }
                    }
                lo = hi;
                }
            u32* t = src; src = dst; dst = t;
            width = width + width;
            }
        Array* orig = new Array();
        for (u32 i = 0; i < n; i = i + 1)
            orig.add(a.get(i));
        for (u32 i = 0; i < n; i = i + 1)
            a.set(i, orig.get(src[i]));
        delete src;
        delete dst;
        delete wt;
        delete ln;
        delete rk;
        }

    // Densest first: loop-weighted uses (see weights) per unit of live range,
    // compared cross-multiplied so it stays in integers. Raw use count let
    // values that live across a whole loop body take every register and left
    // the loop's short-lived temporaries — the ones on its critical path — in
    // stack slots. Mirrors the original. On keys sortByUses reads once:
    // weight, live length, rank.
    static bool keyLess(u64 ua, u64 la, u32 ka, u64 ub, u64 lb, u32 kb)
        {
        u64 da = ua * lb;
        u64 db = ub * la;
        if (da != db)
            return da > db;
        return ka < kb;
        }

    // Caller-saved first (no prologue cost), then callee-saved. A value that
    // crosses a call may only take the callee tier; a phi result takes a
    // register exclusively, because its edge copies write it outside the range
    // the interval model knows about.
    static bool hasReg(Array* a, String* r)
        {
        for (u32 i = (u32)0; i < a.count(); i = i + (u32)1)
            if (((String*)a.get(i)).equals(r))
                return true;
        return false;
        }

    // Values whose segments do not conflict share a register, and a value
    // first tries the registers of the values it is copied to or from at a
    // phi, so the copy disappears. Mirrors the original.
    bool fits(u32 v, u32 r, Array* regVals, bool mayUseCaller, u32 nCaller)
        {
        if (!mayUseCaller && r < nCaller)
            return false; // needs callee-saved
        Array* occ = (Array*)regVals.get(r);
        for (u32 k = (u32)0; k < occ.count(); k = k + (u32)1)
            if (conflict(v, ((Number*)occ.get(k)).asU32()))
                return false;
        return true;
        }

    // fits, and keeps out of a register held for partners still to come that v
    // would conflict with (array_map, 2026-11-02). Mirrors the original.
    bool fitsHeld(u32 v, u32 r, Array* regVals, Array* heldFor, bool mayUseCaller, u32 nCaller)
        {
        if (!fits(v, r, regVals, mayUseCaller, nCaller))
            return false;
        Array* held = (Array*)heldFor.get(r);
        for (u32 k = (u32)0; k < held.count(); k = k + (u32)1)
            {
            u32 w = ((Number*)held.get(k)).asU32();
            if (w != v && homeOf(w) == (String*)0 && conflict(v, w))
                return false;
            }
        return true;
        }

    void assign(Array* cands, Array* callee, Array* caller)
        {
        Array* pool = new Array();
        for (u32 i = (u32)0; i < caller.count(); i = i + (u32)1)
            pool.add(caller.get(i));
        for (u32 i = (u32)0; i < callee.count(); i = i + (u32)1)
            pool.add(callee.get(i));
        u32 nr = pool.count();
        if (nr == (u32)0)
            return;
        Array* regVals = new Array();
        // A register taken for partners still to come is held for them (see
        // fitsHeld).
        Array* heldFor = new Array();
        for (u32 i = (u32)0; i < nr; i = i + (u32)1)
            {
            regVals.add((Object*)new Array());
            heldFor.add((Object*)new Array());
            }
        BitSet* candSet = BitSet.withCapacity(_nv);
        for (u32 ci = (u32)0; ci < cands.count(); ci = ci + (u32)1)
            candSet.add(((Number*)cands.get(ci)).asU32());
        for (u32 ci = (u32)0; ci < cands.count(); ci = ci + (u32)1)
            {
            u32 v = ((Number*)cands.get(ci)).asU32();
            bool mayUseCaller = !_crossesCall.has(v);
            i32 chosen = (i32)-1;
            Array* rel = (Array*)_related.get(v);
            for (u32 k = (u32)0; rel != (Array*)0 && k < rel.count() && chosen < (i32)0; k = k + (u32)1)
                {
                String* hr = homeOf(((Number*)rel.get(k)).asU32());
                if (hr == (String*)0)
                    continue;
                for (u32 r = (u32)0; r < nr; r = r + (u32)1)
                    if (((String*)pool.get(r)).equals(hr))
                        {
                        if (fitsHeld(v, r, regVals, heldFor, mayUseCaller, caller.count()))
                            chosen = (i32)r;
                        r = nr;
                        }
                }
            // No partner homed yet: take a register its partners will fit too
            // (the ones still to come, in this class, that it does not
            // conflict with), so the phi's copy can still disappear when they
            // come. Greedy order alone gave a loop's `i` and `i + 1` two
            // registers and a copy on every back edge (sieve, array_map,
            // 2026-11-01). Mirrors the original.
            Array* waiting = new Array();
            for (u32 k = (u32)0; rel != (Array*)0 && k < rel.count(); k = k + (u32)1)
                {
                u32 w = ((Number*)rel.get(k)).asU32();
                if (homeOf(w) != (String*)0 || !candSet.has(w) || conflict(v, w))
                    continue;
                bool seen = false;
                for (u32 q = (u32)0; q < waiting.count(); q = q + (u32)1)
                    if (((Number*)waiting.get(q)).asU32() == w)
                        seen = true;
                if (!seen)
                    waiting.add((Object*)Number.with(w));
                }
            for (u32 r = (u32)0; r < nr && chosen < (i32)0 && waiting.count() > (u32)0; r = r + (u32)1)
                {
                if (!fitsHeld(v, r, regVals, heldFor, mayUseCaller, caller.count()))
                    continue;
                bool all = true;
                for (u32 q = (u32)0; q < waiting.count() && all; q = q + (u32)1)
                    {
                    u32 w = ((Number*)waiting.get(q)).asU32();
                    if (_crossesCall.has(w) && r < caller.count())
                        all = false;
                    Array* occ = (Array*)regVals.get(r);
                    for (u32 y = (u32)0; y < occ.count() && all; y = y + (u32)1)
                        if (conflict(w, ((Number*)occ.get(y)).asU32()))
                            all = false;
                    }
                if (all)
                    {
                    chosen = (i32)r;
                    ((Array*)heldFor.get(r)).addAll(waiting);
                    }
                }
            for (u32 r = (u32)0; r < nr && chosen < (i32)0; r = r + (u32)1)
                if (fitsHeld(v, r, regVals, heldFor, mayUseCaller, caller.count()))
                    chosen = (i32)r;
            for (u32 r = (u32)0; r < nr && chosen < (i32)0; r = r + (u32)1)
                if (fits(v, r, regVals, mayUseCaller, caller.count()))
                    chosen = (i32)r;
            if (chosen < (i32)0)
                continue; // unhomed: stays in its slot
            String* reg = (String*)pool.get((u32)chosen);
            _home.set((Hashable*)Number.with(v), (Object*)reg);
            ((Array*)regVals.get((u32)chosen)).add((Object*)Number.with(v));
            // A caller-saved home needs no prologue save; a callee-saved one is
            // recorded once, in pool order.
            if ((u32)chosen >= caller.count() && !hasReg(_usedCallee, reg))
                _usedCallee.add((Object*)reg);
            }
        }

    // The register a value was homed in, or 0.
    String* homeOf(u32 v)
        {
        Object* o = _home.get((Hashable*)Number.with(v));
        return o == 0 ? (String*)0 : (String*)o;
        }
    }
