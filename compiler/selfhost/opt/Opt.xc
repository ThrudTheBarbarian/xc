// Opt.xc — the IR optimiser, ported: the pipeline and the passes it runs.
// =========================================================================
//
// The optimiser is one class, Opt, in layers (2026-11-01: one file of 31,000
// lines made the split build wait ten minutes on its one object):
//
//   OptBase.xc            class Opt: every field, the target profile, and
//                         the helpers many passes share
//   OptVectorize{Parts,Shapes,Rewrite}.xc
//                         the vectoriser, which most loop passes build on,
//                         in three layers
//   Opt<Pass>.xc          a category per pass, named for its reference file
//                         (src/xtc/ir/XTIROpt<Pass>.m)
//   Opt.xc                this file: the pipeline, importing every pass, so
//                         importing Opt still sees all of it
//
// A file imports only what it calls, and the imports have no cycles (the
// split build refuses one). A helper a second pass needs moves down, into
// OptBase.xc or the vectoriser's layers; every field is declared in
// OptBase.xc, whichever pass owns it.

#import "Foundation.xc"
#import <Ir>
#import "IrDefs.xc"
#import <IrParse>
#import "Process.xc"
#import "OptDefs.xc"
#import <OptBase>
#import <OptAggExpand>
#import <OptVaArgExpand>
#import <OptArcSelfRetain>
#import <OptMem2Reg>
#import <OptBlockLayout>
#import <OptBlockMerge>
#import <OptParTensorFields>
#import <OptDeadCode>
#import <OptDevirt>
#import <OptReassociate>
#import <OptRedundantLoadCSE>
#import <OptVectorizeParts>
#import <OptBoundsElide>
#import <OptConstHoist>
#import <OptFpContract>
#import <OptGpuGlobals>
#import <OptIdiomMatMul>
#import <OptIdiomMemset>
#import <OptInline>
#import <OptLICM>
#import <OptLoopReductionCollapse>
#import <OptLoopRotate>
#import <OptLoopUnroll>
#import <OptLoopClone>
#import <OptOuterUnroll>
#import <OptLoopUnrollVarTrip>
#import <OptNarrow>
#import <OptStrengthReduce>
#import <OptNarrowIV>
#import <OptFloatRange>
#import <OptVectorizeShapes>
#import <OptVectorizeRewrite>
#import <OptOuterVectorize>
#import <OptOutline>
#import <OptParPropose>
#import <OptPointerIV>
#import <OptPowSquare>
#import <OptSimdClone>
#import <OptSelectBranch>
#import <OptSimplify>
#import <OptSqrtIntrinsic>
#import <OptPackNative>
#import <OptStaticInitGuard>
#import <OptTailRecursion>
#import <OptVecCombine>

    class Opt (Pipeline)
    {

    final void init(void)
        {
        _vecFnBytes = (u32)0;
        _level = (u32)0;
        _failed = false;
        _inlineChecks = false;
        }

    final void setStopAfter(String* n)
        {
        _stopAfter = n;
        }
    final void setKeepClassRoot(bool on)
        {
        _keepClassRoot = on;
        }
    final void setKeepAllFunctions(bool on)
        {
        _keepAllFunctions = on;
        }

    // True when the pipeline should stop here — the caller returns.
    final bool stopHere(String* passName)
        {
        // Every name the pipeline offers is collected as it goes, so the guard
        // below needs no second copy of the pass list to check a typo against —
        // a list that would drift the moment a pass is added or renamed.
        if (_seen == (Array*)0)
            _seen = new Array();
        _seen.add((Object*)passName);
        return _stopAfter != 0 && _stopAfter.equals(passName);
        }

    // A NAME THAT MATCHES NOTHING is refused, not ignored. run() returns the
    // moment a name matches, so reaching the end with _stopAfter still set
    // means it never did. A typo used to run the whole pipeline and look
    // exactly like a clean stop, so a bisection over pass names compared the
    // full build against itself at every point — which reads as "the fault is
    // before the first pass". Mirrors the reference. private:docs/bugs/237.
    final void refuseUnknownStop(void)
        {
        if (_stopAfter == 0)
            return;
        String* msg = String.withCString("xcc: XTIR_OPT_STOP_AFTER names no pass: '");
        msg.append(_stopAfter);
        msg.appendCString("'\n  the pipeline has: ");
        for (u32 i = (u32)0; _seen != (Array*)0 && i < _seen.count(); i = i + (u32)1)
            {
            msg.append((String*)_seen.get(i));
            msg.appendCString(" ");
            }
        msg.appendCString("\n");
        Stdio.error(msg);
        Process.exit((i32)2);
        }

    // `-Flu <n>` overrides the per-target unroll cap. A driver flag has to be
    // able to reach the profile, and the profile is chosen per target — so the
    // override is applied AFTER the target's defaults, or the target would win.
    static void setUnrollOverride(OptProfile* p, i32 n)
        {
        if (p == 0 || n < (i32)0)
            return;
        p._unrollMaxTrip = (u32)n;
        }

    // `-Fli <n>` replaces the inliner's size ceiling, and `-fdce-trace` asks
    // dead-function elimination to name what it removes. Applied to the
    // target's profile after its defaults, as the unroll override is.
    static void setInlineOverride(OptProfile* p, i32 n)
        {
        if (p == 0 || n < (i32)0)
            return;
        p._inlineMax = (u32)n;
        }
    static void setDceTrace(OptProfile* p, bool on)
        {
        if (p != 0)
            p._dceTrace = on;
        }

    static Opt* atLevel(u32 level, OptProfile* profile)
        {
        Opt* o = new Opt();
        o._level = level;
        o._profile = profile;
        // XTIR_OPT_STOP_AFTER, read HERE rather than at each of the eight
        // construction sites, so every caller gets it and the next one cannot
        // forget. Only the opt-diff harness used to set it, so a compiler run
        // from an INSTALL honoured it nowhere: bisecting an optimiser bug
        // against a release produced a table of stop points that were all the
        // full pipeline, which reads like "the fault is before the first pass"
        // and is worth nothing. docs/bugs/237.
        u8* sa = optGetenv("XTIR_OPT_STOP_AFTER");
        if (sa != (u8*)0 && sa[0] != (u8)0)
            o._stopAfter = String.withCString(sa);
        return o;
        }

    // The passes a par block's GPU kernel gets before it is printed (the
    // reference: XTIRParCheck kernelModuleFrom, bug 645), in its order.
    final void parKernels(IRModule* m)
        {
        // A sqrt call becomes the pure FSqrt first, as the main pipeline does
        // before it inlines: a call writes memory as far as licm knows, so a
        // kernel calling Math.sqrt kept every load in its loops (nbody's px[i]
        // reloaded per inner iteration on the GPU, issue #7).
        self.sqrtIntrinsic(m);
        self.inlineLeaves(m);
        if (_failed) return;
        // A block's tensors, their accessors inlined: hidden fields in place
        // of the header (the reference's XTIROptParTensorFields).
        self.parTensorFields(m);
        // An inlined Math.sqrt brings its class's init guard into the loop,
        // a Call that kept every load there and the body two blocks. A kernel
        // never runs an initialiser (the printers skip those calls), so every
        // guard folds (the reference's foldAll explains).
        _sgFoldAll = true;
        self.staticInitGuard(m);
        _sgFoldAll = false;
        _cseCrossBlock = true;
        self.redundantLoadCSE(m);
        _cseCrossBlock = false;
        // Not in the tensor copy (the reference explains).
        if (_ptfMap == (Map*)0)
            self.ifConvert(m);
        self.jumpThread(m);
        self.deadCode(m);
        self.strengthReduce(m);
        self.constOperandFold(m);
        self.redundantLoadCSE(m);
        self.licm(m);
        _cseCrossBlock = true;
        _cseLate = true;
        self.redundantLoadCSE(m);
        _cseCrossBlock = false;
        _cseLate = false;
        self.blockMerge(m);
        gpuEscapeTrips(m);
        // A counted inner loop whose constant trip is a whole number of
        // groups of four runs as four copies per back edge (issue #7): no
        // copy needs a guard, and a GPU pays for guards more than for the back
        // edge they save. Before loopRotate, whose shape it does not take.
        _vtExactOnly = true;
        self.loopUnrollVarTrip(m);
        _vtExactOnly = false;
        // The copies are a chain of blocks; one block again, so the rotate
        // below takes the loop.
        self.blockMerge(m);
        self.loopRotate(m);
        self.deadCode(m);
        // A conversion whose operand is known finite and in range drops its
        // range check, as in the main pipeline: on a GPU the check is a NaN
        // test and clamps per conversion (perlin's octave coordinates, 9% on
        // RADV). On the final loop shapes. As the reference.
        self.floatRange(m);
        }

    // Several trips of a GPU kernel's `while` per exit test (2026-11-01). A
    // GPU runs a group of lanes in step, and a loop whose lanes leave at
    // different trips (mandelbrot's escape test) pays for its per-lane control
    // on every trip: on the Pi 5's V3D some 25 of 33 instruction slots a trip.
    // Here the body is followed by trips-1 more trips, each the test and the
    // body over the values so far, a lane whose test fails keeping its values
    // by a select: the loop then tests once per `trips` trips and every lane
    // ends with exactly the values the plain loop gives it. Only a loop of one
    // test block (phis and pure work) and one body block, with no memory
    // access or call in either: a lane that has left still runs the copies.
    // The kernel copy only. XTGPU_ESC_TRIPS=<n> sets the trips (1: off). As
    // the reference's XTIROptGpuEscapeTrips.
    static bool escTripsPure(IRInsn* i)
        {
        if (i.memRes() != (IRValue*)0)
            return false;
        u16 o = i.opc();
        return o == opConst || o == opCopy || o == opAdd
            || o == opSub || o == opMul || o == opNeg
            || o == opAnd || o == opOr || o == opXor
            || o == opNot || o == opShl || o == opLShr
            || o == opAShr || o == opFAdd || o == opFSub
            || o == opFMul || o == opFNeg || o == opICmp
            || o == opFCmp || o == opSelect || o == opSExt
            || o == opZExt || o == opTrunc || o == opBitcast
            || o == opFpToSI || o == opFpToUI || o == opSIToFp
            || o == opUIToFp || o == opFpExt || o == opFpTrunc;
        }

    static IROperand* escTripsMap(IROperand* o, Map* m)
        {
        if (o.kind() != (u8)OPK_USE)
            return o;
        Object* v = m.get((Hashable*)o.val());
        return v == (Object*)0 ? o : IROperand.useVal((IRValue*)v);
        }

    static void escTripsClone(IRInsn* i, IRBlock* B, Map* m)
        {
        IRInsn* c = IRInsn.withOpOf(i);
        c.copyDbg(i);
        c.setPred(i.pred());
        for (u32 k = (u32)0; k < i.ops().count(); k = k + (u32)1)
            c.add(escTripsMap((IROperand*)i.ops().get(k), m));
        if (i.res() != (IRValue*)0)
            {
            c.setRes(new IRValue(i.res().ty()));
            m.set((Hashable*)i.res(), (Object*)c.res());
            }
        B.insns().add((Object*)c);
        }
    final void setEscTrips(u32 n)
        {
        _escTrips = n;
        }
    // The kernel module of the blocks with tensors: each block's tensor
    // fields for parTensorFields, the float bit casts kept as calls
    // (OptParTensorFields.xc).
    final void setTensorFields(Map* m)
        {
        _ptfMap = m;
        _ptfOK = new Map();
        _inlKeepBitCasts = m != (Map*)0;
        }

    final Map* tensorFieldsDone(void)
        {
        return _ptfOK;
        }

    final Array* escChanged(void)
        {
        return _escChanged == (Array*)0 ? new Array() : _escChanged;
        }

    final void gpuEscapeTrips(IRModule* mod)
        {
        i64 trips = (i64)_escTrips;
        if (trips < (i64)2)
            return;
        if (_escChanged == (Array*)0)
            _escChanged = new Array();
        for (u32 fi = (u32)0; fi < mod.funcs().count(); fi = fi + (u32)1)
            {
            IRFunc* fn = (IRFunc*)mod.funcs().get(fi);
            for (u32 hi = (u32)0; hi < fn.blocks().count(); hi = hi + (u32)1)
                {
                IRBlock* H = (IRBlock*)fn.blocks().get(hi);
                IRInsn* t = H.term();
                if (H.phis().count() == 0 || t == (IRInsn*)0 || !t.isOp(opCondBranch)
                    || t.ops().count() < (u32)3)
                    continue;
                IRBlock* B = (IRBlock*)0;
                for (u32 k = (u32)1; k <= (u32)2; k = k + (u32)1)
                    {
                    IRBlock* c = ((IROperand*)t.ops().get(k)).blk();
                    if (c != (IRBlock*)0 && c != H && c.phis().count() == (u32)0 && c.term() != (IRInsn*)0
                        && c.term().isOp(opBranch) && c.term().ops().count() >= 1
                        && ((IROperand*)c.term().ops().get((u32)0)).blk() == H)
                        B = c;
                    }
                if (B == (IRBlock*)0 || ((IROperand*)t.ops().get((u32)1)).blk() == ((IROperand*)t.ops().get((u32)2)).blk())
                    continue;
                // B has H alone before it.
                u32 toB = (u32)0;
                for (u32 bi = (u32)0; bi < fn.blocks().count(); bi = bi + (u32)1)
                    {
                    IRInsn* bt = ((IRBlock*)fn.blocks().get(bi)).term();
                    for (u32 k = (u32)0; bt != (IRInsn*)0 && k < bt.ops().count(); k = k + (u32)1)
                        {
                        IROperand* o = (IROperand*)bt.ops().get(k);
                        if (o.kind() == (u8)OPK_BLOCK && o.blk() == B)
                            toB = toB + (u32)1;
                        }
                    }
                bool ok = toB == (u32)1 && H.insns().count() + B.insns().count() <= (u32)64;
                Array* back = new Array();
                for (u32 q = (u32)0; ok && q < H.phis().count(); q = q + (u32)1)
                    {
                    IRInsn* p = (IRInsn*)H.phis().get(q);
                    if (p.res() == (IRValue*)0 || p.ops().count() != 4 || IRType.is(p.res().ty(), tyMem)
                        || IRType.isPtr(p.res().ty()))
                        {
                        ok = false;
                        continue;
                        }
                    IROperand* bv = ((IROperand*)p.ops().get((u32)0)).blk() == B ? (IROperand*)p.ops().get((u32)1)
                                  : ((IROperand*)p.ops().get((u32)2)).blk() == B ? (IROperand*)p.ops().get((u32)3) : (IROperand*)0;
                    // A value on the back edge (a constant there is not handled).
                    if (bv == (IROperand*)0 || bv.kind() != (u8)OPK_USE)
                        ok = false;
                    else
                        back.add((Object*)bv);
                    }
                for (u32 k = (u32)0; k < H.insns().count(); k = k + (u32)1)
                    if (!escTripsPure((IRInsn*)H.insns().get(k)))
                        ok = false;
                for (u32 k = (u32)0; k < B.insns().count(); k = k + (u32)1)
                    if (!escTripsPure((IRInsn*)B.insns().get(k)))
                        ok = false;
                if (!ok || ((IROperand*)t.ops().get((u32)0)).kind() != (u8)OPK_USE)
                    continue;
                bool stayOnTrue = ((IROperand*)t.ops().get((u32)1)).blk() == B;
                Array* cur = new Array();
                for (u32 q = (u32)0; q < back.count(); q = q + (u32)1)
                    cur.add(back.get(q));
                Array* hIns = new Array();
                for (u32 k = (u32)0; k < H.insns().count(); k = k + (u32)1)
                    hIns.add(H.insns().get(k));
                Array* bIns = new Array();
                for (u32 k = (u32)0; k < B.insns().count(); k = k + (u32)1)
                    bIns.add(B.insns().get(k));
                for (i64 j = (i64)1; j < trips; j = j + (i64)1)
                    {
                    Map* m = new Map();
                    for (u32 q = (u32)0; q < H.phis().count(); q = q + (u32)1)
                        m.set((Hashable*)((IRInsn*)H.phis().get(q)).res(), (Object*)((IROperand*)cur.get(q)).val());
                    for (u32 k = (u32)0; k < hIns.count(); k = k + (u32)1)
                        escTripsClone((IRInsn*)hIns.get(k), B, m);
                    for (u32 k = (u32)0; k < bIns.count(); k = k + (u32)1)
                        escTripsClone((IRInsn*)bIns.get(k), B, m);
                    IROperand* cond = escTripsMap((IROperand*)t.ops().get((u32)0), m);
                    for (u32 q = (u32)0; q < H.phis().count(); q = q + (u32)1)
                        {
                        IROperand* nv = escTripsMap((IROperand*)back.get(q), m);
                        IROperand* yes = stayOnTrue ? nv : (IROperand*)cur.get(q);
                        IROperand* no = stayOnTrue ? (IROperand*)cur.get(q) : nv;
                        IRInsn* sel = IRInsn.with(String.withCString("Select"));
                        sel.add(cond);
                        sel.add(yes);
                        sel.add(no);
                        sel.setRes(new IRValue(((IRInsn*)H.phis().get(q)).res().ty()));
                        B.insns().add((Object*)sel);
                        cur.set(q, (Object*)IROperand.useVal(sel.res()));
                        }
                    }
                for (u32 q = (u32)0; q < H.phis().count(); q = q + (u32)1)
                    {
                    IRInsn* p = (IRInsn*)H.phis().get(q);
                    p.ops().set(((IROperand*)p.ops().get((u32)0)).blk() == B ? (u32)1 : (u32)3, cur.get(q));
                    }
                bool listed = false;
                for (u32 k = (u32)0; k < _escChanged.count(); k = k + (u32)1)
                    if (((String*)_escChanged.get(k)).equals(fn.name()))
                        listed = true;
                if (!listed)
                    _escChanged.add((Object*)fn.name());
                }
            }
        }

    final bool failed(void)
        {
        return _failed;
        }
    final String* why(void)
        {
        return _why;
        }

    final void giveUp(String* w)
        {
        if (_failed)
            return;
        _failed = true;
        _why = w;
        }

    static bool ppReport(void)
        {
        u8* e = optGetenv("XC_PAR_PROPOSE");
        return e != (u8*)0 && String.withCString(e).equals(String.withCString("report"));
        }
    // XC_PAR_PROPOSE=outline: IR outlining, stage 1 (cpp-front-end.md, "B,
    // outlining in the IR"): each loop Propose would wrap becomes a function
    // of its own, called once in its place. Experimental, selfhost only.
    // Blocks that inlining made neighbours, back into loops, fused and made
    // blocks again (#147). Off with -fno-par-fuse, or with
    // XC_PAR_FUSE_INLINE=0, which leaves those blocks apart and keeps every
    // other fusion.
    static bool cpDeOutlineOn(void)
        {
        if (optNoParFuse())
            return false;
        u8* e = optGetenv("XC_PAR_FUSE_INLINE");
        return !(e != (u8*)0 && e[0] == (u8)'0' && e[1] == (u8)0);
        }

    static bool ppOutline(void)
        {
        if (optOutline())
            return true;
        u8* e = optGetenv("XC_PAR_PROPOSE");
        return e != (u8*)0 && String.withCString(e).equals(String.withCString("outline"));
        }

    // A function with an exception handler (an Invoke, a LandingPad: C++
    // read with its handlers) is held out of the module while the passes
    // run: most of them rewrite terminators as branches and know nothing of
    // an unwind edge. It then goes through the passes that a hot loop needs
    // and that have been made safe with unwind edges (handlerPasses).
    final void run(IRModule* m)
        {
        // Where each block was written, before inlining moves it: two
        // written in one function were judged by the parser (#147).
        if (_level >= (u32)2 && cpDeOutlineOn())
            self.cpRecordHomes(m);
        Array* held = new Array();
        Array* kept = new Array();
        for (u32 f = (u32)0; f < m.funcs().count(); f = f + (u32)1)
            {
            IRFunc* fn = (IRFunc*)m.funcs().get(f);
            if (Opt.hasHandler(fn)) held.add((Object*)fn);
            else kept.add((Object*)fn);
            }
        if (held.count() == (u32)0)
            {
            self.runPasses(m);
            return;
            }
        m.funcs().removeAll();
        m.funcs().addAll(kept);
        _held = held;
        self.runPasses(m);
        _held = (Array*)0;
        if (_level < (u32)2)
            {
            m.funcs().addAll(held);
            return;
            }
        Array* done = new Array();
        done.addAll(m.funcs());
        m.funcs().removeAll();
        m.funcs().addAll(held);
        self.handlerPasses(m);
        Array* heldOut = new Array();
        heldOut.addAll(m.funcs());
        m.funcs().removeAll();
        m.funcs().addAll(done);
        m.funcs().addAll(heldOut);
        }

    // The passes for the functions with handlers, alone in the module (#1034).
    // Each Invoke's normal edge is first given a block of its own, so every
    // loop is entered from a block that ends in a branch, as the loop passes
    // assume; the ones left empty are folded back at the end. LICM and the
    // vectoriser then run as in runPasses, with simplify between them, and
    // the CPU-level copies are made where the program has them (stage 1: so
    // a C++ function with a handler fuses on an FMA CPU as the rest of the
    // program does, #969). LICM counts an Invoke in a loop as the call it
    // is and never moves a LandingPad; the vectoriser's loops are a header
    // and one body block, so none of them holds an Invoke.
    final void handlerPasses(IRModule* m)
        {
        for (u32 f = (u32)0; f < m.funcs().count(); f = f + (u32)1)
            self.ehSplitNormalEdges((IRFunc*)m.funcs().get(f));
        self.licm(m);
        self.simplify(m);
        bool dispatch = _profile.simdDispatch() && _profile.vectorize();
        if (dispatch)
            self.simdClone(m);
        self.vectorize(m);
        if (_profile.bitSelect() || _profile.bitSelect512())
            self.vecCombine(m);
        if (dispatch)
            self.simdPrune(m);
        for (u32 f = (u32)0; f < m.funcs().count(); f = f + (u32)1)
            self.ehJoinNormalEdges((IRFunc*)m.funcs().get(f));
        }

    // An Invoke's normal block operand: the first block operand.
    static u32 ehNormalIndex(IRInsn* t)
        {
        for (u32 k = (u32)0; k < t.ops().count(); k = k + (u32)1)
            if (((IROperand*)t.ops().get(k)).kind() == (u8)OPK_BLOCK)
                return k;
        return t.ops().count();
        }

    // Every Invoke's normal edge through a new block that only branches on,
    // placed straight after the Invoke's block: the back ends' register
    // allocators read live ranges in block order, and a block at the end of
    // the function holding a value LICM moved there looked as if that value
    // were not live across the loop's calls (#1034).
    final void ehSplitNormalEdges(IRFunc* fn)
        {
        Array* inv = new Array();
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            {
            IRBlock* ib = (IRBlock*)fn.blocks().get(b);
            if (ib.term() != (IRInsn*)0 && ib.term().isInvoke())
                inv.add((Object*)ib);
            }
        for (u32 b = (u32)0; b < inv.count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)inv.get(b);
            IRInsn* t = bb.term();
            if (t == (IRInsn*)0 || !t.isInvoke())
                continue;
            u32 k = Opt.ehNormalIndex(t);
            if (k >= t.ops().count())
                continue;
            IRBlock* d = ((IROperand*)t.ops().get(k)).blk();
            if (d == (IRBlock*)0)
                continue;
            String* nm = String.withCString("ehn_");
            nm.append(bb.name() == (String*)0 ? String.withCString("b") : bb.name());
            IRBlock* e = new IRBlock(nm);
            IRInsn* br = IRInsn.with(String.withCString("Branch"));
            br.copyDbg(t);
            br.add(IROperand.block(d));
            e.setTerm(br);
            for (u32 pi = (u32)0; pi < d.phis().count(); pi = pi + (u32)1)
                {
                IRInsn* phi = (IRInsn*)d.phis().get(pi);
                for (u32 j = (u32)0; j < phi.ops().count(); j = j + (u32)1)
                    {
                    IROperand* po = (IROperand*)phi.ops().get(j);
                    if (po.kind() == (u8)OPK_BLOCK && po.blk() == bb)
                        phi.ops().set(j, (Object*)IROperand.block(e));
                    }
                }
            t.ops().set(k, (Object*)IROperand.block(e));
            fn.blocks().insert(self.blockIndex(fn, bb) + (u32)1, (Object*)e);
            }
        self.invalidateCfg(fn);
        }

    // Each loop entered from one block outside it that does not end in a
    // plain Branch (the exit test of the loop before it, a guard) is given
    // a block of its own on that edge, placed before the header, which only
    // branches on: the preheader the outliner needs. A C++ function read
    // with its handlers has these, as clang wrote it; the rest of a program
    // reaches the outliner through passes that leave its loops so. Those
    // still empty afterwards come out again (ehJoinLoopEntries).
    final void ehSplitLoopEntries(IRFunc* fn)
        {
        Array* loops = self.lrcLoops(fn);
        Map* preds = self.lrcPredMap(fn);
        Array* done = new Array();
        for (u32 i = (u32)0; i < loops.count(); i = i + (u32)1)
            {
            LRCLoop* L = (LRCLoop*)loops.get(i);
            IRBlock* H = L.header();
            if (done.indexOf((Object*)H) != (u32)$FFFFFFFF)
                continue;
            done.add((Object*)H);
            // The one block outside the loop that enters it, by one edge.
            Map* inBody = new Map();
            for (u32 b = (u32)0; b < L.body().count(); b = b + (u32)1)
                inBody.set((Hashable*)L.body().get(b), L.body().get(b));
            Array* hp = self.lrcPredsIn(preds, H);
            IRBlock* P = (IRBlock*)0;
            u32 edges = (u32)0;
            for (u32 p = (u32)0; p < hp.count(); p = p + (u32)1)
                {
                IRBlock* pb = (IRBlock*)hp.get(p);
                if (inBody.get((Hashable*)pb) != (Object*)0)
                    continue;
                edges = edges + (u32)1;
                P = pb;
                }
            if (edges != (u32)1 || P.term() == (IRInsn*)0 || P.term().isOp(opBranch))
                continue;
            String* nm = String.withCString("ehp_");
            nm.append(H.name() == (String*)0 ? String.withCString("h") : H.name());
            IRBlock* e = new IRBlock(nm);
            IRInsn* br = IRInsn.with(String.withCString("Branch"));
            br.copyDbg(P.term());
            br.add(IROperand.block(H));
            e.setTerm(br);
            IRInsn* t = P.term();
            for (u32 k = (u32)0; k < t.ops().count(); k = k + (u32)1)
                {
                IROperand* o = (IROperand*)t.ops().get(k);
                if (o.kind() == (u8)OPK_BLOCK && o.blk() == H)
                    t.ops().set(k, (Object*)IROperand.block(e));
                }
            for (u32 pi = (u32)0; pi < H.phis().count(); pi = pi + (u32)1)
                {
                IRInsn* phi = (IRInsn*)H.phis().get(pi);
                for (u32 j = (u32)0; j < phi.ops().count(); j = j + (u32)1)
                    {
                    IROperand* po = (IROperand*)phi.ops().get(j);
                    if (po.kind() == (u8)OPK_BLOCK && po.blk() == P)
                        phi.ops().set(j, (Object*)IROperand.block(e));
                    }
                }
            fn.blocks().insert(self.blockIndex(fn, H), (Object*)e);
            self.invalidateCfg(fn);
            }
        // And each way out of a loop into a block the code after it shares
        // (the next loop's header, whose phis take a value on the edge from
        // this one; a block with another way in) through a block of its own:
        // the exit the outliner needs, with nothing of the next loop's in it.
        loops = self.lrcLoops(fn);
        preds = self.lrcPredMap(fn);
        for (u32 i = (u32)0; i < loops.count(); i = i + (u32)1)
            {
            LRCLoop* L = (LRCLoop*)loops.get(i);
            Map* inBody = new Map();
            for (u32 b = (u32)0; b < L.body().count(); b = b + (u32)1)
                inBody.set((Hashable*)L.body().get(b), L.body().get(b));
            for (u32 b = (u32)0; b < L.body().count(); b = b + (u32)1)
                {
                IRBlock* B = (IRBlock*)L.body().get(b);
                IRInsn* t = B.term();
                if (t == (IRInsn*)0 || t.isInvoke() || !(t.isOp(opBranch) || t.isOp(opCondBranch)))
                    continue;
                for (u32 k = (u32)0; k < t.ops().count(); k = k + (u32)1)
                    {
                    IROperand* o = (IROperand*)t.ops().get(k);
                    if (o.kind() != (u8)OPK_BLOCK || o.blk() == (IRBlock*)0 || inBody.get((Hashable*)o.blk()) != (Object*)0)
                        continue;
                    IRBlock* E = o.blk();
                    if (E.name() != (String*)0 && E.name().hasPrefix(String.withCString("ehx_")))
                        continue;
                    u32 named = (u32)0;
                    for (u32 j = (u32)0; j < t.ops().count(); j = j + (u32)1)
                        if (((IROperand*)t.ops().get(j)).kind() == (u8)OPK_BLOCK && ((IROperand*)t.ops().get(j)).blk() == E)
                            named = named + (u32)1;
                    if (named != (u32)1 || (E.phis().count() == (u32)0 && self.lrcPredsIn(preds, E).count() == (u32)1))
                        continue;
                    String* nm = String.withCString("ehx_");
                    nm.append(B.name() == (String*)0 ? String.withCString("b") : B.name());
                    IRBlock* x = new IRBlock(nm);
                    IRInsn* br = IRInsn.with(String.withCString("Branch"));
                    br.copyDbg(t);
                    br.add(IROperand.block(E));
                    x.setTerm(br);
                    t.ops().set(k, (Object*)IROperand.block(x));
                    for (u32 pi = (u32)0; pi < E.phis().count(); pi = pi + (u32)1)
                        {
                        IRInsn* phi = (IRInsn*)E.phis().get(pi);
                        for (u32 j = (u32)0; j < phi.ops().count(); j = j + (u32)1)
                            {
                            IROperand* po = (IROperand*)phi.ops().get(j);
                            if (po.kind() == (u8)OPK_BLOCK && po.blk() == B)
                                phi.ops().set(j, (Object*)IROperand.block(x));
                            }
                        }
                    fn.blocks().insert(self.blockIndex(fn, B) + (u32)1, (Object*)x);
                    self.invalidateCfg(fn);
                    }
                }
            }
        }

    // A value a loop's blocks define that the code after it uses, and that
    // needs nothing the loop computes: a constant (the reader puts a phi's
    // constant in the block its edge leaves from, which may be the loop's
    // header), or the address of an element or field of values from before
    // the loop. Each use after the loop is given a copy of its own, made
    // where it is used (for a phi, at the end of the block its edge leaves
    // from, outside the loop now that ehSplitLoopEntries gave each loop exits
    // of their own), so the loop leaves nothing for the code after it.
    final void ehSinkLiveOuts(IRFunc* fn)
        {
        Array* loops = self.lrcLoops(fn);
        for (u32 i = (u32)0; i < loops.count(); i = i + (u32)1)
            {
            LRCLoop* L = (LRCLoop*)loops.get(i);
            Map* inBody = new Map();
            for (u32 b = (u32)0; b < L.body().count(); b = b + (u32)1)
                inBody.set((Hashable*)L.body().get(b), L.body().get(b));
            Map* defOf = self.defMapAll(fn);
            Map* defBlk = self.defBlockMap(fn);
            for (u32 u = (u32)0; u < fn.blocks().count(); u = u + (u32)1)
                {
                IRBlock* U = (IRBlock*)fn.blocks().get(u);
                if (inBody.get((Hashable*)U) != (Object*)0)
                    continue;
                for (u32 pi = (u32)0; pi < U.phis().count(); pi = pi + (u32)1)
                    {
                    IRInsn* phi = (IRInsn*)U.phis().get(pi);
                    for (u32 k = (u32)0; k + (u32)1 < phi.ops().count(); k = k + (u32)2)
                        {
                        IROperand* bo = (IROperand*)phi.ops().get(k);
                        IROperand* vo = (IROperand*)phi.ops().get(k + (u32)1);
                        if (bo.kind() != (u8)OPK_BLOCK || vo.kind() != (u8)OPK_USE || bo.blk() == (IRBlock*)0
                            || inBody.get((Hashable*)bo.blk()) != (Object*)0)
                            continue;
                        IRValue* nv = self.ehSinkCopy(vo.val(), inBody, defOf, defBlk, bo.blk(), true);
                        if (nv != (IRValue*)0)
                            phi.ops().set(k + (u32)1, (Object*)IROperand.useVal(nv));
                        }
                    }
                Array* all = new Array();
                all.addAll(U.insns());
                if (U.term() != (IRInsn*)0)
                    all.add((Object*)U.term());
                for (u32 n = (u32)0; n < all.count(); n = n + (u32)1)
                    {
                    IRInsn* x = (IRInsn*)all.get(n);
                    for (u32 k = (u32)0; k < x.ops().count(); k = k + (u32)1)
                        {
                        IROperand* o = (IROperand*)x.ops().get(k);
                        if (o.kind() != (u8)OPK_USE || o.val() == (IRValue*)0)
                            continue;
                        IRValue* nv = self.ehSinkCopy(o.val(), inBody, defOf, defBlk, U, false);
                        if (nv != (IRValue*)0)
                            x.ops().set(k, (Object*)IROperand.useVal(nv));
                        }
                    }
                }
            }
        }

    // A copy of v made in `at` (at its end, before the branch, or at its
    // start), when the loop defines v and v needs nothing else the loop
    // computes; else 0.
    final IRValue* ehSinkCopy(IRValue* v, Map* inBody, Map* defOf, Map* defBlk, IRBlock* at, bool atEnd)
        {
        IRBlock* db = (IRBlock*)defBlk.get((Hashable*)v);
        IRInsn* d = (IRInsn*)defOf.get((Hashable*)v);
        if (db == (IRBlock*)0 || d == (IRInsn*)0 || inBody.get((Hashable*)db) == (Object*)0 || d.memRes() != (IRValue*)0)
            return (IRValue*)0;
        if (!(d.isOp(opConst) || d.isOp(opElementAddr) || d.isOp(opFieldAddr)))
            return (IRValue*)0;
        // Its operands: from before the loop, or constants the loop makes
        // (copied too, before it).
        Map* vmap = new Map();
        Array* pre = new Array();
        for (u32 k = (u32)0; k < d.ops().count(); k = k + (u32)1)
            {
            IROperand* o = (IROperand*)d.ops().get(k);
            if (o.kind() != (u8)OPK_USE || o.val() == (IRValue*)0)
                continue;
            IRBlock* ob = (IRBlock*)defBlk.get((Hashable*)o.val());
            if (ob == (IRBlock*)0 || inBody.get((Hashable*)ob) == (Object*)0)
                continue;
            IRInsn* od = (IRInsn*)defOf.get((Hashable*)o.val());
            if (od == (IRInsn*)0 || !od.isOp(opConst))
                return (IRValue*)0;
            pre.add((Object*)self.vecCloneInsn(od, vmap, new Map()));
            }
        IRInsn* cl = self.vecCloneInsn(d, vmap, new Map());
        pre.add((Object*)cl);
        u32 pos = atEnd ? at.insns().count() : (u32)0;
        for (u32 k = (u32)0; k < pre.count(); k = k + (u32)1)
            at.insns().insert(pos + k, pre.get(k));
        return cl.res();
        }

    // The blocks ehSplitLoopEntries made that are still empty come out: the
    // block before goes straight to the loop again, or the loop straight to
    // what follows it.
    final void ehJoinLoopEntries(IRFunc* fn)
        {
        Array* gone = new Array();
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            {
            IRBlock* e = (IRBlock*)fn.blocks().get(b);
            if (e.name() == (String*)0 || !(e.name().hasPrefix(String.withCString("ehp_")) || e.name().hasPrefix(String.withCString("ehx_")))
                || e.phis().count() != (u32)0 || e.insns().count() != (u32)0 || e.term() == (IRInsn*)0
                || !e.term().isOp(opBranch) || e.term().ops().count() != (u32)1)
                continue;
            IRBlock* d = ((IROperand*)e.term().ops().get((u32)0)).blk();
            // Its one predecessor, by one edge, and one that does not reach
            // the target by another (a phi would have two entries for it).
            IRBlock* p = (IRBlock*)0;
            u32 edges = (u32)0;
            bool direct = false;
            for (u32 q = (u32)0; q < fn.blocks().count(); q = q + (u32)1)
                {
                IRBlock* qb = (IRBlock*)fn.blocks().get(q);
                IRInsn* qt = qb.term();
                if (qt == (IRInsn*)0)
                    continue;
                for (u32 j = (u32)0; j < qt.ops().count(); j = j + (u32)1)
                    {
                    IROperand* o = (IROperand*)qt.ops().get(j);
                    if (o.kind() == (u8)OPK_BLOCK && o.blk() == e)
                        {
                        edges = edges + (u32)1;
                        p = qb;
                        }
                    }
                }
            if (edges != (u32)1 || d == (IRBlock*)0)
                continue;
            IRInsn* pt = p.term();
            for (u32 j = (u32)0; j < pt.ops().count(); j = j + (u32)1)
                {
                IROperand* o = (IROperand*)pt.ops().get(j);
                if (o.kind() == (u8)OPK_BLOCK && o.blk() == d)
                    direct = true;
                }
            if (direct)
                continue;
            for (u32 j = (u32)0; j < pt.ops().count(); j = j + (u32)1)
                {
                IROperand* o = (IROperand*)pt.ops().get(j);
                if (o.kind() == (u8)OPK_BLOCK && o.blk() == e)
                    pt.ops().set(j, (Object*)IROperand.block(d));
                }
            for (u32 pi = (u32)0; pi < d.phis().count(); pi = pi + (u32)1)
                {
                IRInsn* phi = (IRInsn*)d.phis().get(pi);
                for (u32 j = (u32)0; j < phi.ops().count(); j = j + (u32)1)
                    {
                    IROperand* po = (IROperand*)phi.ops().get(j);
                    if (po.kind() == (u8)OPK_BLOCK && po.blk() == e)
                        phi.ops().set(j, (Object*)IROperand.block(p));
                    }
                }
            gone.add((Object*)e);
            }
        for (u32 i = (u32)0; i < gone.count(); i = i + (u32)1)
            fn.blocks().removeAt(self.blockIndex(fn, (IRBlock*)gone.get(i)));
        if (gone.count() != (u32)0)
            self.invalidateCfg(fn);
        }

    // The split blocks still empty (no phi, no instruction, a branch on)
    // come out again: the Invoke goes straight to the branch's target.
    final void ehJoinNormalEdges(IRFunc* fn)
        {
        Array* gone = new Array();
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            IRInsn* t = bb.term();
            if (t == (IRInsn*)0 || !t.isInvoke())
                continue;
            u32 k = Opt.ehNormalIndex(t);
            if (k >= t.ops().count())
                continue;
            IRBlock* e = ((IROperand*)t.ops().get(k)).blk();
            if (e == (IRBlock*)0 || e.name() == (String*)0 || !e.name().hasPrefix(String.withCString("ehn_"))
                || e.phis().count() != (u32)0 || e.insns().count() != (u32)0 || e.term() == (IRInsn*)0
                || !e.term().isOp(opBranch) || e.term().ops().count() != (u32)1)
                continue;
            // Only when the Invoke is its one predecessor.
            u32 preds = (u32)0;
            for (u32 q = (u32)0; q < fn.blocks().count(); q = q + (u32)1)
                {
                IRInsn* qt = ((IRBlock*)fn.blocks().get(q)).term();
                if (qt == (IRInsn*)0)
                    continue;
                for (u32 j = (u32)0; j < qt.ops().count(); j = j + (u32)1)
                    {
                    IROperand* o = (IROperand*)qt.ops().get(j);
                    if (o.kind() == (u8)OPK_BLOCK && o.blk() == e)
                        preds = preds + (u32)1;
                    }
                }
            if (preds != (u32)1)
                continue;
            IRBlock* d = ((IROperand*)e.term().ops().get((u32)0)).blk();
            if (d == (IRBlock*)0)
                continue;
            for (u32 pi = (u32)0; pi < d.phis().count(); pi = pi + (u32)1)
                {
                IRInsn* phi = (IRInsn*)d.phis().get(pi);
                for (u32 j = (u32)0; j < phi.ops().count(); j = j + (u32)1)
                    {
                    IROperand* po = (IROperand*)phi.ops().get(j);
                    if (po.kind() == (u8)OPK_BLOCK && po.blk() == e)
                        phi.ops().set(j, (Object*)IROperand.block(bb));
                    }
                }
            t.ops().set(k, (Object*)IROperand.block(d));
            gone.add((Object*)e);
            }
        for (u32 i = (u32)0; i < gone.count(); i = i + (u32)1)
            fn.blocks().removeAt(self.blockIndex(fn, (IRBlock*)gone.get(i)));
        if (gone.count() != (u32)0)
            self.invalidateCfg(fn);
        }

    static bool hasHandler(IRFunc* fn)
        {
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            {
            IRBlock* blk = (IRBlock*)fn.blocks().get(b);
            if (blk.term() != (IRInsn*)0 && (blk.term().isInvoke() || blk.term().isOp(opResume)))
                return true;
            for (u32 k = (u32)0; k < blk.insns().count(); k = k + (u32)1)
                if (((IRInsn*)blk.insns().get(k)).isOp(opLandingPad))
                    return true;
            }
        return false;
        }

    final void runPasses(IRModule* m)
        {
        // VaArgExpand is MANDATORY at every level and on every target: the xc
        // variadics read their tail through the pack pointer (#1315), and only
        // a C-convention variadic is left to a back end with a native va_list.
        self.vaArgExpand(m);
        if (stopHere(String.withCString("vaarg-expand")))
            return;
        self.gpuGlobals(m);
        if (stopHere(String.withCString("gpu-globals")))
            return;
        // Before dead-function elimination, so a block whose site's branch
        // goes takes its functions with it.
        if (_level >= (u32)1)
            self.constBranches(m);
        if (stopHere(String.withCString("const-branches")))
            return;
        if (_level >= (u32)1)
            deadFunctionElim(m);
        if (stopHere(String.withCString("dead-function-elim")))
            return;
        if (_level >= (u32)1)
            self.sqrtIntrinsic(m);
        if (stopHere(String.withCString("sqrt-intrinsic")))
            return;
        // Below -O2 a check on a pointer made by `a + k` becomes one on a here;
        // at -O2 it does just before bounds-elide.
        if (_level < (u32)2)
            self.boundsOrigin(m);
        if (_level >= (u32)2)
            self.powSquare(m);
        if (stopHere(String.withCString("pow-square")))
            return;
        if (_level >= (u32)2)
            self.arcSelfRetain(m);
        if (stopHere(String.withCString("arc-self-retain")))
            return;
        if (_level >= (u32)2)
            self.inlineLeaves(m);
        if (_failed)
            return;
        if (stopHere(String.withCString("inline")))
            return;
        // Inlining leaves callees with no remaining callers.
        if (_level >= (u32)2)
            deadFunctionElim(m);
        if (stopHere(String.withCString("dead-function-elim")))
            return;
        if (_level >= (u32)2)
            self.narrow(m);
        if (stopHere(String.withCString("narrow")))
            return;
        if (_level >= (u32)2)
            self.tailRecursion(m);
        if (_failed)
            return;
        if (stopHere(String.withCString("tail-recursion")))
            return;
        // CSE BEFORE if-conversion as well as after it. If-conversion refuses
        // to speculate a memory op, so a diamond whose arms each reload the
        // same element is refused — and the load CSE that would have made it
        // convertible otherwise runs long after the decision was taken.
        // Cross-block is ON for this instance only; see cseInFunc.
        // Gated on hoistLocalAddr: may an ADDRESS value be shared between
        // blocks? On a banked target it may not — an address there carries an
        // implicit bank context, so the same ElementAddr in two blocks is not
        // the same value. xt6502 lost foundation_sort and arc_weak_local_return
        // to exactly that.
        if (_level >= (u32)2)
            {
            _cseCrossBlock = _profile.hoistLocalAddr();
            self.redundantLoadCSE(m);
            _cseCrossBlock = false;
            }
        // XTIR_OPT_STOP_AFTER matches the FIRST pass of a repeated name, and
        // there are now two `redundant-load-cse` runs. Without this the two
        // sides stop at DIFFERENT points and the per-pass comparison reports a
        // divergence neither compiler has.
        if (stopHere(String.withCString("redundant-load-cse")))
            return;
        if (_level >= (u32)2)
            self.ifConvert(m);
        if (stopHere(String.withCString("if-convert")))
            return;
        if (_level >= (u32)2)
            self.jumpThread(m);
        if (stopHere(String.withCString("jump-thread")))
            return;
        if (_level >= (u32)2)
            self.aggExpand(m);
        if (stopHere(String.withCString("agg-expand")))
            return;
        if (_level >= (u32)2)
            self.mem2reg(m);
        // A C module's loops come from clang as test, body and step blocks
        // (for.cond, for.body, for.inc): folded into one body block, as an
        // xc loop is lowered, before the passes that look for that shape
        // (the vectoriser's).
        if (_level >= (u32)2 && optPromoteScalars())
            {
            self.cNarrowIndices(m);
            // C's `c ? a : b` and `if (c) x = y` are stores to a local in
            // two arms until mem2reg: only now are they the diamonds the
            // if-conversion makes selects of (and a helper made of them one
            // block, which the inlining below takes).
            self.ifConvert(m);
            self.blockMerge(m);
            }
        // Blocks back into loops (#147 PR 5, experimental).
        if (_level >= (u32)2 && cpDeOutlineOn() && _cpMay)
            {
            bool madeAny = self.cpDeOutline(m);
            _ppOutlined = true;
            // Nothing made: the runtime's entry points kept for it go now,
            // before any later pass sees them (the program is as without).
            if (!madeAny)
                deadFunctionElim(m);
            }
        if (ppReport())
            self.parProposeReport(m);
        if (ppOutline())
            {
            // A matrix-multiply nest goes to the kernel before the outliner
            // makes a function of each of its loops, which the recogniser
            // would no longer see as one nest (#973). The kernel runs on the
            // par runtime's threads itself.
            if (_level >= (u32)2)
                self.idiomMatMul(m);
            _ppMade = new Array();
            _cpFuseNames = new Map();
            _cpFuseChecked = new Map();
            _cpFuseCopies = new Map();
            self.cpFuseLoops(m);
            // The functions with handlers (held out, Opt.run) have their
            // loops judged too: each Invoke's normal edge through a block of
            // its own, so a loop after a call that may throw is entered from a
            // Branch, and so is every loop entered from another's exit test
            // (ehSplitLoopEntries); a loop with a handler inside it stays (ppHandlerIn). The
            // blocks made are the module's; the held functions go back out.
            Array* heldIn = _held;
            if (heldIn != (Array*)0)
                for (u32 h = (u32)0; h < heldIn.count(); h = h + (u32)1)
                    {
                    self.ehSplitNormalEdges((IRFunc*)heldIn.get(h));
                    self.ehSplitLoopEntries((IRFunc*)heldIn.get(h));
                    self.ehSinkLiveOuts((IRFunc*)heldIn.get(h));
                    m.funcs().add(heldIn.get(h));
                    }
            self.parProposeOutline(m);
            if (heldIn != (Array*)0)
                for (u32 h = (u32)0; h < heldIn.count(); h = h + (u32)1)
                    {
                    IRFunc* hf = (IRFunc*)heldIn.get(h);
                    m.funcs().removeAt(m.funcs().indexOf((Object*)hf));
                    self.ehJoinLoopEntries(hf);
                    self.ehJoinNormalEdges(hf);
                    }
            _ppOutlined = true;
            self.libFallback(m, true);
            // No block made: the runtime the C path lowered for the blocks
            // goes, so the program compiles its own code alone (#278).
            if (_ppMade.count() == (u32)0 && optDropBase() && m.baseNames() != (Map*)0)
                self.dropBase(m, false);
            // Blocks made, in an object that takes a shared runtime library:
            // what the stub brought and nothing reaches goes too (#1782).
            else if (_ppMade.count() > (u32)0 && optDropBaseLifted() && m.baseNames() != (Map*)0)
                self.dropBase(m, true);
            if (_ppMade.count() > (u32)0 && optParKernelHook() != (ParKernelHook*)0)
                optParKernelHook().print(m, _ppMade);
            // XC_PAR_OUTLINE_TRACE=ir: the functions the outliner made or cut.
            u8* tr = optGetenv("XC_PAR_OUTLINE_TRACE");
            if (tr != (u8*)0 && String.withCString(tr).equals(String.withCString("ir")))
                for (u32 f = (u32)0; f < m.funcs().count(); f = f + (u32)1)
                    {
                    IRFunc* fn = (IRFunc*)m.funcs().get(f);
                    if (fn.name().hasPrefix(String.withCString("ParOut$")) || fn.name().equals(String.withCString("main")))
                        Stdio.error(fn.text());
                    }
            // XC_PAR_OUTLINE_DUMP=<path>: the whole module after outlining.
            u8* dp = optGetenv("XC_PAR_OUTLINE_DUMP");
            if (ppEnvSet("XC_PAR_OUTLINE_DUMP"))
                Files.writeText(String.withCString(dp), m.text());
            }
        else
            {
            // Nothing lifted: a C++ function taken from the read build calls
            // clang's version (libc++'s parallel algorithms keep theirs).
            self.libFallback(m, false);
            }
        if (stopHere(String.withCString("mem2reg")))
            return;
        if (_level >= (u32)2)
            self.simplify(m);
        if (stopHere(String.withCString("simplify")))
            return;
        // SECOND inlining pass, after if-conversion has linearised the small
        // helpers that lowering gave as BRANCH DIAMONDS. A ternary lowers to a
        // two-block diamond with a join phi, so the first inline pass (which
        // refuses a callee with any phi) never touches a helper that is one —
        // the classic `a < b ? a : b`. Once if-conversion + mem2reg have turned
        // those diamonds into Selects the helper is a single-block leaf and
        // inlines here. perlin's grad() is exactly this shape.
        //
        // Devirtualisation first, so the direct calls it makes are inlined
        // here; the methods are single-block leaves by now.
        if (_level >= (u32)2)
            self.devirtualise(m);
        if (stopHere(String.withCString("devirtualise")))
            return;
        if (_level >= (u32)2)
            self.inlineLeaves(m);
        if (_failed)
            return;
        if (stopHere(String.withCString("inline")))
            return;
        if (_level >= (u32)2)
            deadFunctionElim(m);
        if (stopHere(String.withCString("dead-function-elim")))
            return;
        if (_level >= (u32)2)
            self.staticInitGuard(m);
        if (stopHere(String.withCString("static-init-guard-elim")))
            return;
        if (_level >= (u32)2)
            self.boundsOrigin(m);
        if (stopHere(String.withCString("bounds-origin")))
            return;
        if (_level >= (u32)2)
            self.boundsElide(m);
        if (stopHere(String.withCString("bounds-elide")))
            return;
        // A retain and its release with nothing between them that can free
        // or write anything go, pair by pair (arcPairElide); a check between
        // them frees nothing. Before bounds-hoist, so that a loop which only
        // looked at an element (`(Number*)a.get(i) == v`) is quiet.
        if (_level >= (u32)2)
            self.arcPairElide(m);
        if (stopHere(String.withCString("arc-pair")))
            return;
        if (_level >= (u32)2)
            self.boundsHoist(m);
        if (stopHere(String.withCString("bounds-hoist")))
            return;
        if (_level >= (u32)2)
            self.boundsVersion(m);
        if (stopHere(String.withCString("bounds-version")))
            return;
        // The checks bounds-elide could not prove stay calls. Under
        // -fbounds-check=light they inline here, only in loops (cyclicBlocks;
        // never before bounds-elide: then no call is left for it to find):
        // measured 2026-10-26, array_map 1.67x faster, sieve and mem_copy 3-4%
        // slower, checked binaries 1.43x larger. The debug build keeps calls.
        if (_level >= (u32)2 && _profile != (OptProfile*)0 && _profile.inlineChecks())
            {
            _inlineChecks = true;
            self.inlineLeaves(m);
            _inlineChecks = false;
            // The inlined checks' trap paths end where the trap is called, so
            // a loop holds no call for them (trapCut).
            self.trapCut(m);
            if (stopHere(String.withCString("inline-checks")))
                return;
            }
        if (_level >= (u32)2)
            self.idiomMemset(m);
        if (stopHere(String.withCString("idiom-memset")))
            return;
        if (_level >= (u32)2)
            self.idiomMatMul(m);
        if (stopHere(String.withCString("idiom-matmul")))
            return;
        if (_level >= (u32)2)
            self.deadCode(m);
        if (stopHere(String.withCString("dead-code")))
            return;
        if (_level >= (u32)2)
            self.loopReductionCollapse(m);
        if (stopHere(String.withCString("loop-reduction-collapse")))
            return;
        if (_level >= (u32)2)
            self.redundantLoadCSE(m);
        if (stopHere(String.withCString("redundant-load-cse")))
            return;
        // A run of LICM BEFORE the vectoriser: the reduction recogniser needs a
        // body free of loads that do not vary with the vectorised iv, and in a
        // NESTED loop a load indexed by the OUTER iv is exactly that (nbody's
        // px[i]). The post-vectoriser LICM below stays.
        if (_level >= (u32)2)
            self.licm(m);
        if (stopHere(String.withCString("licm")))
            return;
        // simplify again, for what the late inline pass made constant: its
        // `x <= K` to `x < K + 1` above all, since the vectoriser's
        // constant-trip paths read a bound as `<`.
        if (_level >= (u32)2)
            self.simplify(m);
        if (stopHere(String.withCString("simplify")))
            return;
        if (_level >= (u32)2)
            self.simdClone(m);
        if (stopHere(String.withCString("simd-clone")))
            return;
        if (_level >= (u32)2)
            self.outerVectorize(m);
        if (stopHere(String.withCString("outer-vectorize")))
            return;
        if (_level >= (u32)2)
            self.vectorize(m);
        if (stopHere(String.withCString("vectorize")))
            return;
        if (_level >= (u32)2 && (_profile.bitSelect() || _profile.bitSelect512()))
            self.vecCombine(m);
        if (stopHere(String.withCString("vec-combine")))
            return;
        if (_level >= (u32)2)
            self.simdPrune(m);
        if (stopHere(String.withCString("simd-prune")))
            return;
        if (_level >= (u32)2)
            self.loopUnroll(m);
        if (_failed)
            return;
        if (stopHere(String.withCString("loop-unroll")))
            return;
        // Dead code (including dead phis) comes out before the variable-trip
        // unroller, so a loop-carried value the lowering threads but never
        // reads cannot pin its source live and block the no-escape check.
        if (_level >= (u32)2)
            self.deadCode(m);
        if (stopHere(String.withCString("dead-code")))
            return;
        if (_level >= (u32)2)
            self.pointerIV(m);
        if (stopHere(String.withCString("pointer-iv")))
            return;
        if (_level >= (u32)2)
            self.loopUnrollVarTrip(m);
        if (stopHere(String.withCString("loop-unroll-vartrip")))
            return;
        if (_level >= (u32)2)
            self.unrollChainLoops(m);
        if (stopHere(String.withCString("unroll-chain-loops")))
            return;
        if (_level >= (u32)2)
            {
            _srFloatMul = _profile.floatMulToAdd();
            _srShared = true;
            self.strengthReduce(m);
            _srFloatMul = false;
            _srShared = false;
            }
        if (stopHere(String.withCString("strength-reduce")))
            return;
        if (_level >= (u32)2)
            self.constOperandFold(m);
        if (stopHere(String.withCString("const-operand-fold")))
            return;
        if (_level >= (u32)2)
            self.redundantLoadCSE(m);
        if (stopHere(String.withCString("redundant-load-cse")))
            return;
        if (_level >= (u32)2)
            self.licm(m);
        if (stopHere(String.withCString("licm")))
            return;
        if (_level >= (u32)2)
            self.constHoist(m);
        if (stopHere(String.withCString("const-hoist")))
            return;
        // Value-number again: LICM hoists each unrolled copy's invariant
        // arithmetic separately, so a preheader can hold several copies of the
        // same `i * 32`. This run is the late one (the reference's `late`).
        if (_level >= (u32)2)
            {
            _cseCrossBlock = _profile.hoistLocalAddr();
            _cseLate = true;
            self.redundantLoadCSE(m);
            _cseCrossBlock = false;
            _cseLate = false;
            }
        if (stopHere(String.withCString("redundant-load-cse")))
            return;
        // Fold each block into its only predecessor first, so an unrolled
        // body (copies chained by plain branches) is one block when the
        // rotation below looks at it.
        if (_level >= (u32)2)
            self.blockMerge(m);
        if (stopHere(String.withCString("block-merge")))
            return;
        if (_level >= (u32)2)
            self.reassociate(m);
        if (stopHere(String.withCString("reassociate")))
            return;
        if (_level >= (u32)2)
            self.loopRotate(m);
        if (stopHere(String.withCString("loop-rotate")))
            return;
        // On the rotated shapes: a counted loop around a data-exit inner loop
        // runs K copies per trip (#41).
        if (_level >= (u32)2)
            self.outerUnroll(m);
        if (stopHere(String.withCString("outer-unroll")))
            return;
        if (_level >= (u32)2)
            self.narrowIV(m);
        if (stopHere(String.withCString("narrow-iv")))
            return;
        // A float-to-integer conversion whose operand is known finite and in
        // range drops its range check (#23). On the final loop shapes.
        if (_level >= (u32)2)
            self.floatRange(m);
        if (stopHere(String.withCString("float-range")))
            return;
        if (_level >= (u32)2 && (_profile.bitSelect() || _profile.bitSelect512()))
            self.vecPool(m);
        if (stopHere(String.withCString("vec-pool")))
            return;
        // The final sweep: pure instructions orphaned by everything above.
        if (_level >= (u32)2)
            self.deadCode(m);
        if (stopHere(String.withCString("dead-code")))
            return;
        // Under `:goal(speed)`, a product and the add or subtract consuming it
        // may round once (owner, 2026-10-26). After everything that rebuilds
        // instructions, so the mark is not lost on the way.
        if (_level >= (u32)2)
            self.fpContract(m);
        if (stopHere(String.withCString("fp-contract")))
            return;
        // A float Select whose arm computes, on one bit, becomes a branch
        // again (#22); before the layout, which orders the blocks it makes.
        if (_level >= (u32)2)
            self.selectBranch(m);
        if (stopHere(String.withCString("select-branch")))
            return;
        // LAST: order the blocks so a conditional branch's expected successor
        // falls through. Nothing after this may reorder or add blocks, and
        // nothing before it is affected — it rewrites no instruction, only the
        // order fn.blocks holds them in.
        if (_level >= (u32)2)
            self.blockLayout(m);
        if (stopHere(String.withCString("block-layout")))
            return;
        // The 16-bit floats' FloatPack calls the target can do in its own
        // instructions, at every level and after everything else, so no pass
        // sees the half-precision forms it makes. It adds no block.
        self.packNative(m);
        if (stopHere(String.withCString("pack-native")))
            return;
        // Values that no surviving instruction defines are dropped. A pass that
        // deletes an instruction leaves its result registered — the function's
        // value table still holds it, nothing defines it, and the PRINTER
        // (which emits instructions) never mentions it again.
        //
        // The slot-per-value back ends then reserve a frame slot for every
        // registered value, so every optimised function carried dead stack. It
        // is invisible to every text-based differential, because they compare a
        // back end fed the PRINTED IR on both sides and the printed IR has only
        // the live values — it shows up only where a driver optimises and code
        // generates IN MEMORY, which is exactly what the shipped compiler does.
        // private:docs/bugs/090.
        for (u32 i = (u32)0; i < m.funcs().count(); i = i + (u32)1)
            pruneDeadValues((IRFunc*)m.funcs().get(i));
        refuseUnknownStop();
        }

    /************************************************************************\
    |* Drop every value the function still has registered that nothing defines.
    |*
    |* "Defines" is wider than an instruction's result, and the reference got it
    |* wrong in both directions it could:
    |*
    |*   * a MULTI-RESULT instruction (`%50:Agg, %51 = Load`) defines its memory
    |*     token as `memRes`, which walking `res` alone never sees;
    |*   * a FRAME-PINNED local is defined by the frame, not by any instruction —
    |*     dropping one removed the whole pinned area, and on one function that
    |*     single 32-byte aggregate WAS the entire frame discrepancy.
    |*
    |* Parameters are defined by the call, so they are never pruned either.
    \************************************************************************/
    void pruneDeadValues(IRFunc* fn)
        {
        Array* byId = fn.byId();
        u32 n = byId.count();
        if (n == (u32)0)
            return;
        Array* live = new Array();
        for (u32 i = (u32)0; i < n; i = i + (u32)1)
            live.add((Object*)Number.with((u32)0));
        for (u32 i = (u32)0; i < fn.params().count(); i = i + (u32)1)
            markLive(live, (IRValue*)fn.params().get(i), n);
        for (u32 i = (u32)0; i < fn.pinned().count(); i = i + (u32)1)
            markLive(live, ((IRPinned*)fn.pinned().get(i)).val(), n);
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            {
            IRBlock* blk = (IRBlock*)fn.blocks().get(b);
            markDefsIn(live, blk.phis(), n);
            markDefsIn(live, blk.insns(), n);
            if (blk.term() != 0)
                markDefsOf(live, (IRInsn*)blk.term(), n);
            }
        for (u32 v = (u32)0; v < n; v = v + (u32)1)
            if (byId.get(v) != (Object*)0 && ((Number*)live.get(v)).asU32() == (u32)0)
                byId.set(v, (Object*)0);
        }

    final void markDefsIn(Array* live, Array* insns, u32 n)
        {
        for (u32 i = (u32)0; i < insns.count(); i = i + (u32)1)
            markDefsOf(live, (IRInsn*)insns.get(i), n);
        }

    final void markDefsOf(Array* live, IRInsn* i, u32 n)
        {
        markLive(live, i.res(), n);
        markLive(live, i.memRes(), n);
        }

    final void markLive(Array* live, IRValue* v, u32 n)
        {
        if (v == (IRValue*)0)
            return;
        u32 id = v.pid();
        if (id < n)
            live.set(id, (Object*)Number.with((u32)1));
        }

    // ── dead-function-elim ───────────────────────────────────────────────
    //
    // Walk the call graph from the roots and drop every function body nothing
    // reaches. The SYMBOLS stay: the module's symbol table is referenced by id
    // elsewhere, so a stray entry whose body is gone is benign and renumbering
    // would not be. The bodies are the size driver anyway.
    final void deadFunctionElim(IRModule* m)
        {
        Array* reachable = new Array(); // String@ — names kept
        Array* work = new Array();
        _dfeFns = Map.withCapacity(m.funcs().count() + (u32)1);
        for (u32 i = (u32)0; i < m.funcs().count(); i = i + (u32)1)
            {
            IRFunc* f = (IRFunc*)m.funcs().get(i);
            String* fname = f.name();
            if (fname != 0 && _dfeFns.get((Hashable*)fname) == (Object*)0)
                _dfeFns.set((Hashable*)fname, (Object*)f);
            }
        _dfeSyms = Map.withCapacity(m.syms().count() + (u32)1);
        for (u32 i = (u32)0; i < m.syms().count(); i = i + (u32)1)
            {
            IRSymbol* s = (IRSymbol*)m.syms().get(i);
            String* sn = s.name();
            if (sn != 0 && _dfeSyms.get((Hashable*)sn) == (Object*)0)
                _dfeSyms.set((Hashable*)sn, (Object*)s);
            }
        _dfeReach = Map.withCapacity((u32)64);
        _dfeSlotsDone = new Map();
        // The functions with handlers, held out while the passes run
        // (Opt.run), are the program's too: what they call stays (a block the
        // outliner made of one of their loops).
        if (_held != (Array*)0)
            for (u32 i = (u32)0; i < _held.count(); i = i + (u32)1)
                {
                IRFunc* hf = (IRFunc*)_held.get(i);
                if (hf.name() != 0 && _dfeFns.get((Hashable*)hf.name()) == (Object*)0)
                    _dfeFns.set((Hashable*)hf.name(), (Object*)hf);
                if (hf.name() != 0)
                    self.seed(m, reachable, work, hf.name());
                }

        // `main` is the canonical entry, and a load-time constructor is a root
        // even though nothing calls it: the backend emits the constructor list
        // after this pass, so the reference does not exist yet.
        self.seed(m, reachable, work, String.withCString("main"));
        if (_keepClassRoot)
            self.seed(m, reachable, work, String.withCString("_xtc_class_new"));
        for (u32 i = (u32)0; i < m.modinits().count(); i = i + (u32)1)
            self.seed(m, reachable, work, (String*)m.modinits().get(i));
        // The matrix driver (ParGemm.xc), where the module has the par
        // runtime and the row a matrix kernel: idiom-matmul calls it after
        // this pass has run. As the reference.
        if (_level >= (u32)2 && _profile != (OptProfile*)0 && _profile.matMulPrefix() != (String*)0)
            self.seed(m, reachable, work, String.withCString("ParGemm$drive"));
        // IR outlining dispatches blocks it has not made yet, after mem2reg:
        // the runtime's entry points stay until then (the pass after removes
        // them if no block was made).
        if ((ppOutline() || (cpDeOutlineOn() && _cpMay)) && !_ppOutlined)
            {
            self.seed(m, reachable, work, String.withCString("ParFnChunk$make"));
            self.seed(m, reachable, work, String.withCString("ParFnChunk$ctx"));
            self.seed(m, reachable, work, String.withCString("Par$run"));
            self.seed(m, reachable, work, String.withCString("ParFnChunk$runOn"));
            // A running total's two passes (#272, #353).
            self.seed(m, reachable, work, String.withCString("ParFnChunk$runScanOn"));
            self.seed(m, reachable, work, String.withCString("ParFnChunk$fixRange"));
            self.seed(m, reachable, work, String.withCString("ParFnChunk$arrNew"));
            self.seed(m, reachable, work, String.withCString("ParFnChunk$arrMerge"));
            // A min or max array reduction's copies start from its identity (#143).
            self.seed(m, reachable, work, String.withCString("ParFnChunk$arrNewFor"));
            self.seed(m, reachable, work, String.withCString("parSameName"));
            self.seed(m, reachable, work, String.withCString("Par$spanOf"));
            }

        // Library mode: seed EVERY function — the module IS the API surface.
        if (_keepAllFunctions)
            for (u32 i = (u32)0; i < m.funcs().count(); i = i + (u32)1)
                self.seed(m, reachable, work, ((IRFunc*)m.funcs().get(i)).name());

        // A function symbol that ESCAPES may be called through a pointer, and
        // every vtable slot may be called through dispatch — neither is visible
        // at a call site.
        for (u32 i = (u32)0; i < m.syms().count(); i = i + (u32)1)
            {
            IRSymbol* s = (IRSymbol*)m.syms().get(i);
            if (s.kind() == (u8)SYM_FUNCTION)
                {
                if (s.escapes())
                    self.seed(m, reachable, work, s.name());
                // `extern`-on-a-definition = the module's public surface (a
                // wasm export): nothing in-module need call it — the HOST
                // does. A DFE-stripped export fails at instance.exports call
                // time, far from the build (wasm-target.md §6).
                if (s.attr(String.withCString("exported")))
                    self.seed(m, reachable, work, s.name());
                }
            else if (s.kind() == (u8)SYM_VTABLE)
                {
                seedSlots(m, reachable, work, s);
                }
            }

        while (work.count() > (u32)0)
            {
            String* name = (String*)work.get(work.count() - (u32)1);
            work.removeAt(work.count() - (u32)1);
            IRFunc* fn = (IRFunc*)_dfeFns.get((Hashable*)name);
            if (fn == 0)
                continue;
            // The bound a hoisted check compares against (bounds-hoist, which
            // drops it again when it hoists nothing).
            if (name.equals(String.withCString("_xt_check_bounds")))
                self.seed(m, reachable, work, String.withCString("_xt_check_limit"));
            for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
                {
                IRBlock* bb = (IRBlock*)fn.blocks().get(b);
                for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                    seedFromInsn(m, reachable, work, (IRInsn*)bb.insns().get(i));
                // A terminator can name a symbol too (a tail branch to one), and
                // a phi's operands are values, never symbols.
                if (bb.term() != 0)
                    seedFromInsn(m, reachable, work, bb.term());
                }
            }

        Array* survivors = new Array();
        for (u32 i = (u32)0; i < m.funcs().count(); i = i + (u32)1)
            {
            IRFunc* fn = (IRFunc*)m.funcs().get(i);
            if (fn.name() != 0 && _dfeReach.get((Hashable*)fn.name()) != (Object*)0)
                survivors.add((Object*)fn);
            else if (_profile != (OptProfile*)0 && _profile.dceTrace())
                Stdio.error(String.withFormat("xcc: dce: removed unreachable function '%s'\n",
                                              fn.name().cString()));
            }
        _dfeFns = (Map*)0;
        _dfeReach = (Map*)0;
        _dfeSlotsDone = (Map*)0;
        _dfeSyms = (Map*)0;
        if (survivors.count() == m.funcs().count())
            return;
        m.setFuncs(survivors);
        }

    // Every SYMBOL an instruction names is a reference: a call, an AddrOf, a
    // vtable — the pass does not distinguish, because any of them keeps the
    // function alive.
    final void seedFromInsn(IRModule* m, Array* reachable, Array* work, IRInsn* n)
        {
        for (u32 k = (u32)0; k < n.ops().count(); k = k + (u32)1)
            {
            IROperand* o = (IROperand*)n.ops().get(k);
            if (o.kind() != (u8)OPK_SYM || o.name() == 0)
                continue;
            IRSymbol* s = _dfeSyms != (Map*)0 ? (IRSymbol*)_dfeSyms.get((Hashable*)o.name()) : self.symNamed(m, o.name());
            if (s == 0)
                {
                self.seed(m, reachable, work, o.name());
                continue;
                }
            if (s.kind() == (u8)SYM_VTABLE)
                seedSlots(m, reachable, work, s);
            else
                self.seed(m, reachable, work, s.name());
            }
        }

    final void seedSlots(IRModule* m, Array* reachable, Array* work, IRSymbol* s)
        {
        if (s.slots() == 0)
            return;
        // Seeding is idempotent within a run, so a table already seeded adds
        // nothing: every instruction naming a vtable seeded all its slots.
        if (_dfeSlotsDone != (Map*)0 && s.name() != (String*)0)
            {
            Object* done = _dfeSlotsDone.get((Hashable*)s.name());
            if (done == (Object*)s)
                return;
            if (done == (Object*)0)
                _dfeSlotsDone.set((Hashable*)s.name(), (Object*)s);
            }
        for (u32 k = (u32)0; k < s.slots().count(); k = k + (u32)1)
            self.seed(m, reachable, work, (String*)s.slots().get(k));
        }

    // ── drop-base (#278) ─────────────────────────────────────────────────
    //
    // A C or C++ file under --par-style=auto is read into a module lowered
    // from a stub that imports the par runtime (CPath), so the outliner's
    // blocks have it to call. When the outliner made no block, the runtime
    // and the Foundation classes it uses are not the program's: their
    // vtables and load-time initialisers would keep them alive past
    // dead-function elimination, and every C file compiled them. Everything
    // the stub brought (IRModule.markBase) that the program's own functions
    // and initialisers do not reach is removed: function bodies, vtables,
    // data, strings and initialisers. Runtime helper declarations and
    // imports stay; they emit nothing. With lifted set, blocks were made (an
    // object that takes a shared runtime library, optDropBaseLifted): the
    // stub's load-time initialisers and its C entry points (`extern`, as
    // CAlloc's heap, which the link redirects the allocator to) are roots as
    // well.
    final void dropBase(IRModule* m, bool lifted)
        {
        Map* base = m.baseNames();
        // The functions with handlers, held out while the passes run
        // (Opt.run), are the program's too: what they call stays (the C
        // heap's operator new, which a C++ main's renamed call names).
        Array* all = new Array();
        all.addAll(m.funcs());
        if (_held != (Array*)0)
            all.addAll(_held);
        Map* fns = Map.withCapacity(all.count() + (u32)1);
        for (u32 i = (u32)0; i < all.count(); i = i + (u32)1)
            {
            IRFunc* f = (IRFunc*)all.get(i);
            if (f.name() != (String*)0 && fns.get((Hashable*)f.name()) == (Object*)0)
                fns.set((Hashable*)f.name(), (Object*)f);
            }
        Map* reach = Map.withCapacity((u32)64);
        Array* work = new Array();
        // The roots: the program's functions (main among them) and
        // initialisers, and the class-name root for an object the command
        // line joins (the C++ library's archive is not one).
        for (u32 i = (u32)0; i < all.count(); i = i + (u32)1)
            {
            String* n = ((IRFunc*)all.get(i)).name();
            if (n != (String*)0 && base.get((Hashable*)n) == (Object*)0)
                dropBaseMark(m, reach, work, n);
            }
        for (u32 i = (u32)0; i < m.modinits().count(); i = i + (u32)1)
            {
            String* n = (String*)m.modinits().get(i);
            if (base.get((Hashable*)n) == (Object*)0)
                dropBaseMark(m, reach, work, n);
            }
        if (optDropBaseClassRoot())
            dropBaseMark(m, reach, work, String.withCString("_xtc_class_new"));
        if (lifted)
            {
            for (u32 i = (u32)0; i < m.modinits().count(); i = i + (u32)1)
                dropBaseMark(m, reach, work, (String*)m.modinits().get(i));
            // The blocks' classes: what their vtables' slots name stays.
            for (u32 i = (u32)0; i < m.syms().count(); i = i + (u32)1)
                {
                IRSymbol* vs = (IRSymbol*)m.syms().get(i);
                if (vs.kind() == (u8)SYM_VTABLE && vs.name() != (String*)0 && base.get((Hashable*)vs.name()) == (Object*)0)
                    dropBaseMark(m, reach, work, vs.name());
                }
            for (u32 i = (u32)0; i < all.count(); i = i + (u32)1)
                {
                String* n = ((IRFunc*)all.get(i)).name();
                IRSymbol* fs = n != (String*)0 ? m.symNamed(n) : (IRSymbol*)0;
                if (fs != (IRSymbol*)0 && (fs.cabi() || fs.attr(String.withCString("exported"))))
                    dropBaseMark(m, reach, work, n);
                }
            }
        while (work.count() > (u32)0)
            {
            String* name = (String*)work.get(work.count() - (u32)1);
            work.removeAt(work.count() - (u32)1);
            IRFunc* fn = (IRFunc*)fns.get((Hashable*)name);
            if (fn == (IRFunc*)0)
                continue;
            for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
                {
                IRBlock* bb = (IRBlock*)fn.blocks().get(b);
                for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                    dropBaseInsn(m, reach, work, (IRInsn*)bb.insns().get(i));
                if (bb.term() != (IRInsn*)0)
                    dropBaseInsn(m, reach, work, bb.term());
                }
            }
        u32 before = m.funcs().count();
        Array* keptFns = new Array();
        for (u32 i = (u32)0; i < m.funcs().count(); i = i + (u32)1)
            {
            IRFunc* f = (IRFunc*)m.funcs().get(i);
            if (f.name() == (String*)0 || base.get((Hashable*)f.name()) == (Object*)0
                || reach.get((Hashable*)f.name()) != (Object*)0)
                keptFns.add((Object*)f);
            }
        m.setFuncs(keptFns);
        Array* keptSyms = new Array();
        for (u32 i = (u32)0; i < m.syms().count(); i = i + (u32)1)
            {
            IRSymbol* s = (IRSymbol*)m.syms().get(i);
            if (s.name() == (String*)0 || base.get((Hashable*)s.name()) == (Object*)0
                || reach.get((Hashable*)s.name()) != (Object*)0
                || s.kind() == (u8)SYM_RUNTIME || s.isExtern())
                keptSyms.add((Object*)s);
            }
        u32 symsBefore = m.syms().count();
        m.setSyms(keptSyms);
        Array* keptInits = new Array();
        for (u32 i = (u32)0; i < m.modinits().count(); i = i + (u32)1)
            {
            String* n = (String*)m.modinits().get(i);
            if (base.get((Hashable*)n) == (Object*)0 || reach.get((Hashable*)n) != (Object*)0)
                keptInits.add((Object*)n);
            }
        u32 initsBefore = m.modinits().count();
        m.modinits().removeAll();
        m.modinits().addAll(keptInits);
        if (ppEnvSet("XC_PAR_OUTLINE_TRACE"))
            Stdio.error(String.withFormat(lifted ? "xcc: par outline: what the runtime stub brought and nothing reaches dropped: %u of %u functions, %u of %u symbols, %u of %u initialisers kept\n"
                                                 : "xcc: par outline: no block made; the runtime dropped: %u of %u functions, %u of %u symbols, %u of %u initialisers kept\n",
                                          m.funcs().count(), before, m.syms().count(), symsBefore,
                                          m.modinits().count(), initsBefore));
        }

    // A name the program reaches: a function to walk, a vtable's slots too.
    final void dropBaseMark(IRModule* m, Map* reach, Array* work, String* n)
        {
        if (n == (String*)0 || reach.get((Hashable*)n) != (Object*)0)
            return;
        reach.set((Hashable*)n, (Object*)Number.with((u32)1));
        work.add((Object*)n);
        IRSymbol* s = m.symNamed(n);
        if (s != (IRSymbol*)0 && s.kind() == (u8)SYM_VTABLE && s.slots() != (Array*)0)
            for (u32 k = (u32)0; k < s.slots().count(); k = k + (u32)1)
                dropBaseMark(m, reach, work, (String*)s.slots().get(k));
        }

    final void dropBaseInsn(IRModule* m, Map* reach, Array* work, IRInsn* n)
        {
        for (u32 k = (u32)0; k < n.ops().count(); k = k + (u32)1)
            {
            IROperand* o = (IROperand*)n.ops().get(k);
            if (o.kind() == (u8)OPK_SYM && o.name() != (String*)0)
                dropBaseMark(m, reach, work, o.name());
            }
        }
    }
