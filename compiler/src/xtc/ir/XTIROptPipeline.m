#import "XTIROptPipeline.h"
#import "XTIR.h"
#import "XTIROptDeadFunctionElim.h"
#import "XTIROptVaArgExpand.h"
#import "XTIROptGpuGlobals.h"
#import "XTIROptInline.h"
#import "XTIROptConstOperandFold.h"
#import "XTIROptStrengthReduce.h"
#import "XTIROptLoopUnroll.h"
#import "XTIROptLoopUnrollVarTrip.h"
#import "XTIROptIdiomMemset.h"
#import "XTIROptBoundsElide.h"
#import "XTIROptBoundsOrigin.h"
#import "XTIROptBoundsHoist.h"
#import "XTIROptIdiomMatMul.h"
#import "XTIROptRedundantLoadCSE.h"
#import "XTIROptDeadCode.h"
#import "XTIROptStaticInitGuard.h"
#import "XTIROptDevirtualise.h"
#import "XTIROptPowSquare.h"
#import "XTIROptSqrtIntrinsic.h"
#import "XTIROptPackNative.h"
#import "XTIROptConstHoist.h"
#import "XTIROptLICM.h"
#import "XTIROptArcSelfRetain.h"
#import "XTIROptTailRecursion.h"
#import "XTIROptIfConvert.h"
#import "XTIROptJumpThread.h"
#import "XTIROptAggExpand.h"
#import "XTIROptMem2Reg.h"
#import "XTIROptSimplify.h"
#import "XTIROptVecCombine.h"
#import "XTIROptFpContract.h"
#import "XTIROptSelectBranch.h"
#import "XTIROptBlockLayout.h"
#import "XTIROptTrapCut.h"
#import "XTIROptArcPair.h"
#import "XTIROptLoopRotate.h"
#import "XTIROptOuterUnroll.h"
#import "XTIROptBlockMerge.h"
#import "XTIROptReassociate.h"
#import "XTIROptVectorize.h"
#import "XTIROptSimdClone.h"
#import "XTIROptOuterVectorize.h"
#import "XTIROptPointerIV.h"
#import "XTIROptLoopReductionCollapse.h"
#import "XTIROptNarrow.h"
#import "XTIROptNarrowIV.h"
#import "XTIROptFloatRange.h"
#import "XTIROptTargetProfile.h"

@implementation XTIROptPipeline
    {
    NSMutableArray<id<XTIROptPass>>* _passes;
    NSInteger _level;
    }

+ (instancetype)standardPipelineAtLevel:(NSInteger)level
    {
    return [self standardPipelineAtLevel:level
                                 profile:[XTIROptTargetProfile conservativeProfile]];
    }

+ (instancetype)standardPipelineAtLevel:(NSInteger)level
                                profile:(XTIROptTargetProfile*)profile
    {
    if (!profile)
        profile = [XTIROptTargetProfile conservativeProfile];
    XTIROptPipeline* p = [[XTIROptPipeline alloc] initAtLevel:level];
    // The matrix driver stays for idiom-matmul, which runs after the
    // dead-function passes (-O2, a row with a matrix kernel).
    [XTIROptDeadFunctionElim setKeepMatMulDriver:(level >= 2 && profile.matMulPrefix != nil)];
    // Lowering for the abstract VaStart/VaArg ops of an xc variadic, which
    // reads its tail through its caller's pack pointer (#1315). Runs
    // UNCONDITIONALLY (even at -O0) on every target: the backend has no case
    // for the abstract ops, so they must be gone. Only a C-convention variadic
    // is left to a back end with a native va_list.
    XTIROptVaArgExpand* vaExpand = [[XTIROptVaArgExpand alloc] init];
    vaExpand.profile = profile;
    [p addPass:vaExpand];
    // Pages of their own for the numeric global arrays a GPU may share
    // (gpu-globals); at every level, as the layout must not depend on -O.
    XTIROptGpuGlobals* gpuGlobals = [[XTIROptGpuGlobals alloc] init];
    gpuGlobals.profile = profile;
    [p addPass:gpuGlobals];
    if (level >= 1)
        {
        // Before dead-function elimination, so a block whose site's branch
        // goes takes its functions with it.
        [p addPass:[[XTIROptConstBranches alloc] init]];
        [p addPass:[[XTIROptDeadFunctionElim alloc] init]];
        // Canonicalise a library sqrt call → the FSqrt op, so the backend
        // instruction-selects it (fsqrt/vsqrt) instead of name-matching the call.
        // Lives in Math$sqrt's body, so it converts before/through inlining; the
        // now-callerless _xm_sqrt[f] extern is then dropped by DFE.
        XTIROptSqrtIntrinsic* sqrtIn = [[XTIROptSqrtIntrinsic alloc] init];
        sqrtIn.profile = profile;
        [p addPass:sqrtIn];
        }
    // Below -O2 a check on a pointer made by `a + k` becomes one on a here; at
    // -O2 it does just before bounds-elide.
    if (level < 2)
        [p addPass:[[XTIROptBoundsOrigin alloc] init]];
    if (level >= 2)
        {
        // Strength-reduce pow(x,2)→x*x before inlining (matches the library
        // pow wrapper call while it's still present); the now-dead wrapper +
        // libm pow are dropped by the DFE after inline.
        XTIROptPowSquare* powSq = [[XTIROptPowSquare alloc] init];
        powSq.profile = profile;
        [p addPass:powSq];
        [p addPass:[[XTIROptArcSelfRetain alloc] init]];
        // Inline small single-block leaves first, then re-run DFE to drop
        // callees that inlining left with no remaining callers; the
        // arithmetic/memory passes then clean up the spliced bodies (e.g.
        // CSE'ing the repeated AddrOf @__sdata_* a wrapper carried in).
        XTIROptInline* inl = [[XTIROptInline alloc] init];
        inl.profile = profile;
        [p addPass:inl];
        [p addPass:[[XTIROptDeadFunctionElim alloc] init]];
        // Demanded-width narrowing: recompute a wide arithmetic result at the
        // narrower width it is immediately truncated to (`u16 y = a*b` → 16-bit
        // multiply), so C-style integer promotion costs nothing where the result
        // is narrowed. Runs before the arithmetic passes; the DeadCode sweep
        // below removes the orphaned wide ops + their Ext feeders.
        [p addPass:[[XTIROptNarrow alloc] init]];
        // Convert self-recursion in tail position to a loop (profile-gated).
        // Runs after inlining (so leaves are folded and the self-call set is
        // settled) and before the loop unrollers / CSE / DCE, which then clean
        // up the loop body it produces.
        XTIROptTailRecursion* tailrec = [[XTIROptTailRecursion alloc] init];
        tailrec.profile = profile;
        [p addPass:tailrec];
        // CSE BEFORE if-conversion, as well as after it.
        //
        // If-conversion refuses to speculate a memory op, so a diamond whose
        // arms each reload the same element is refused — and then the load CSE
        // that could have made it convertible runs twenty-five passes later,
        // when the decision has already been taken. `if (a[i] & 1) acc += a[i];
        // else acc ^= a[i];` loaded a[i] three times, in three different
        // blocks, and stayed a diamond forever: branch_mix ran fifteen
        // instructions with three branches where clang runs eight with one.
        //
        // The run AFTER if-conversion still earns its place — it cleans up the
        // straight-line code if-conversion produces, which is what the comment
        // below is about. This is an addition, not a move.
        // Gated on hoistsLocalAddr, which is the exact property this needs: may
        // an ADDRESS value be shared between blocks? On a banked target it may
        // not — an address there carries an implicit bank context, so the same
        // ElementAddr in two blocks is not the same value, and merging them
        // changes what it points at. xt6502 lost foundation_sort and
        // arc_weak_local_return to precisely that. The knob already existed for
        // the same question (a repeated AddrOf of a pinned local), which is why
        // it is the right gate rather than a target name.
        XTIROptRedundantLoadCSE* preIfCSE = [[XTIROptRedundantLoadCSE alloc] init];
        preIfCSE.crossBlock = profile.hoistsLocalAddr;
        [p addPass:preIfCSE];
        // If-convert short-circuit / predicate diamonds to branchless Selects
        // (profile-gated). Runs before the unrollers so a body it linearises is
        // simpler for them, and before CSE / const-fold, which then clean up the
        // straight-line code it produces.
        XTIROptIfConvert* ifconv = [[XTIROptIfConvert alloc] init];
        ifconv.profile = profile;
        [p addPass:ifconv];
        [p addPass:[[XTIROptJumpThread alloc] init]];
        [p addPass:[[XTIROptAggExpand alloc] init]];
        [p addPass:[[XTIROptMem2Reg alloc] init]];
        [p addPass:[[XTIROptSimplify alloc] init]];
        // SECOND inlining pass, after if-conversion has linearised the small
        // helpers that lowering gave as BRANCH DIAMONDS. A ternary lowers to a
        // two-block diamond with a join phi, so the first inline pass (which
        // refuses a callee that has any phi) never touches a helper that is one
        // — the classic `a < b ? a : b`. Once if-conversion + mem2reg have
        // turned those diamonds into Selects the helper is a single-block leaf
        // and inlines here. perlin's grad() is exactly this shape: four
        // ternaries, called sixteen times per pixel, and it stayed a real call
        // through the whole pipeline, which is most of perlin's gap to clang.
        // A virtual call in a loop with few implementations becomes class
        // tests and direct calls, which the late inliner below then inlines.
        XTIROptDevirtualise* devirt = [[XTIROptDevirtualise alloc] init];
        devirt.profile = profile;
        [p addPass:devirt];
        XTIROptInline* inlLate = [[XTIROptInline alloc] init];
        inlLate.profile = profile;
        [p addPass:inlLate];
        [p addPass:[[XTIROptDeadFunctionElim alloc] init]];
        // Drop redundant static-init guards (profile-gated) before unrolling,
        // so the guard's load/compare/branch is gone from hot bodies.
        XTIROptStaticInitGuard* guards = [[XTIROptStaticInitGuard alloc] init];
        guards.profile = profile;
        [p addPass:guards];
        // A checked build's subscript checks that cannot fail come out, before
        // the idioms and the vectoriser look at the loops.
        // A check on a pointer made by `a + k` is a check on a (every level).
        [p addPass:[[XTIROptBoundsOrigin alloc] init]];
        XTIROptBoundsElide* belide = [[XTIROptBoundsElide alloc] init];
        belide.profile = profile;
        [p addPass:belide];
        // A retain and its release with nothing between them that can free or
        // write anything go, pair by pair; a check between them frees nothing.
        // Before bounds-hoist, so that a loop which only looked at an element
        // is quiet.
        [p addPass:[[XTIROptArcPair alloc] init]];
        // A check on a pointer a quiet loop does not change compares against
        // a bound computed before the loop, and is called only past it.
        [p addPass:[[XTIROptBoundsHoist alloc] init]];
        // A counted loop within its bounds runs an unchecked copy.
        [p addPass:[[XTIROptBoundsVersion alloc] init]];
        // The checks it could not prove stay calls. Under -fbounds-check=light
        // they inline here, only in loops (checksOnly; never before it: then no
        // call is left for it to find): measured 2026-10-26, array_map 1.67x
        // faster, sieve and mem_copy 3-4% slower, checked binaries 1.43x
        // larger. The debug build keeps calls. The port's pipeline is the same.
        if (profile.inlineChecks) {
            XTIROptInline* checks = [[XTIROptInline alloc] init];
            checks.profile = profile;
            checks.checksOnly = YES;
            [p addPass:checks];
            // The inlined checks' trap paths end where the trap is called, so
            // a loop holds no call for them.
            [p addPass:[[XTIROptTrapCut alloc] init]];
        }
        // Recognise byte-fill loops as memset BEFORE unrolling (else the fill
        // loop gets unrolled instead of collapsed to a call).
        XTIROptIdiomMemset* memset = [[XTIROptIdiomMemset alloc] init];
        memset.profile = profile;
        [p addPass:memset];
        // A dense matrix-multiply nest gets a call to the SME kernel in front
        // of it, while the nest still has the shape lowering gave it.
        XTIROptIdiomMatMul* matmul = [[XTIROptIdiomMatMul alloc] init];
        matmul.profile = profile;
        [p addPass:matmul];
        // Drop dead code (incl. dead phis) before vectorising, so a nested
        // loop's inner counter carried into the outer header (dead) doesn't
        // make the inner iv look escaping and block vectorisation.
        [p addPass:[[XTIROptDeadCode alloc] init]];
        // Collapse an invariant reduction nest (outer rep loop whose only
        // carried value besides its IV is an accumulator fed by an inner
        // reduction over outer-invariant arrays) to `acc += T·delta`, computing
        // the inner delta once — clang's hoist. Profile-gated
        // (collapsesInvariantReductions — arm64). Runs after DCE (so dead outer
        // carries are gone) and before vectorise/unroll (so the single surviving
        // inner-loop copy still gets vectorised).
        XTIROptLoopReductionCollapse* redCollapse = [[XTIROptLoopReductionCollapse alloc] init];
        redCollapse.profile = profile;
        [p addPass:redCollapse];
        // CSE redundant loads/address arithmetic BEFORE vectorising, so a body
        // that reloads the same element (e.g. `c[i]=a[i]*b[i]+a[i]`) issues one
        // vector load, not two. (CSE also runs after, for the scalar paths.)
        [p addPass:[[XTIROptRedundantLoadCSE alloc] init]];
        // A run of LICM BEFORE the vectoriser. The reduction recogniser needs a
        // body free of loads that do not vary with the vectorised iv, and in a
        // NESTED loop a load indexed by the OUTER loop's iv is exactly that:
        // nbody's inner loop reads px[i] (i the outer iv) alongside px[j] (j the
        // inner iv), and the px[i] load alone made the recogniser refuse the
        // loop, so its float reduction never vectorised. LICM hoists the
        // invariant one into the outer body. (The post-vectoriser LICM below
        // stays: it cleans the spliced vector bodies.)
        XTIROptLICM* licmPre = [[XTIROptLICM alloc] init];
        licmPre.profile = profile;
        [p addPass:licmPre];
        // simplify again, for what the late inline pass made constant: its
        // `x <= K` to `x < K + 1` above all, since the vectoriser's
        // constant-trip paths read a bound as `<`.
        [p addPass:[[XTIROptSimplify alloc] init]];
        // Auto-vectorise elementwise map loops to NEON SIMD (profile-gated),
        // BEFORE the unrollers (which would otherwise replicate the scalar body
        // and defeat recognition). The unrollers skip vector-op bodies.
        // A loop around a reduction loop: vectorise across the outer loop's
        // neighbouring iterations (matrix multiply's j), before the ordinary
        // vectoriser looks at the inner loops.
        // Runtime SIMD dispatch (-msimd=auto): clone the functions with loops at
        // the wider level here, and keep only the clones that vectorised.
        XTIROptSimdClone* simdClone = [[XTIROptSimdClone alloc] init];
        simdClone.profile = profile;
        [p addPass:simdClone];
        XTIROptOuterVectorize* outerVec = [[XTIROptOuterVectorize alloc] init];
        outerVec.profile = profile;
        [p addPass:outerVec];
        XTIROptVectorize* vectorize = [[XTIROptVectorize alloc] init];
        vectorize.profile = profile;
        [p addPass:vectorize];
        XTIROptVecCombine* vecCombine = [[XTIROptVecCombine alloc] init];
        vecCombine.profile = profile;
        [p addPass:vecCombine];
        XTIROptSimdClone* simdPrune = [[XTIROptSimdClone alloc] init];
        simdPrune.profile = profile;
        simdPrune.prune = YES;
        [p addPass:simdPrune];
        XTIROptLoopUnroll* unroll = [[XTIROptLoopUnroll alloc] init];
        unroll.profile = profile; // target-tuned caps / capabilities
        [p addPass:unroll];
        // Drop dead code (incl. dead phis) before the variable-trip unroller, so
        // a loop-carried value the lowering threads but never reads — e.g. a
        // nested loop's inner counter carried into the outer header — doesn't
        // pin its source "live" and block the unroller's no-escape check.
        [p addPass:[[XTIROptDeadCode alloc] init]];
        // Strength-reduce loop array addressing to advancing pointer phis BEFORE
        // the variable-trip unroller (profile-gated) — the unroller then threads
        // each pointer phi through the unrolled copies, so every copy loads from
        // its own advanced pointer (no per-copy address recompute at all).
        XTIROptPointerIV* ptriv = [[XTIROptPointerIV alloc] init];
        ptriv.profile = profile;
        [p addPass:ptriv];
        // Partial-unroll the remaining variable-trip loops (profile-gated),
        // threading any reduction/accumulator (and pointer IV) alongside the iv.
        XTIROptLoopUnrollVarTrip* unrollVT = [[XTIROptLoopUnrollVarTrip alloc] init];
        unrollVT.profile = profile;
        [p addPass:unrollVT];
        // A rotated loop of independent vector chains, twice, chain by chain (#8).
        XTIROptChainUnroll* chainU = [[XTIROptChainUnroll alloc] init];
        chainU.profile = profile;
        [p addPass:chainU];
        XTIROptStrengthReduce* sr = [[XTIROptStrengthReduce alloc] init];
        sr.profile = profile;
        [p addPass:sr];
        [p addPass:[[XTIROptConstOperandFold alloc] init]];
        [p addPass:[[XTIROptRedundantLoadCSE alloc] init]];
        // Hoist loop-invariant address arithmetic / field loads to the preheader
        // (e.g. a container's reloaded backing-buffer pointer). Profile-gated.
        XTIROptLICM* licm = [[XTIROptLICM alloc] init];
        licm.profile = profile;
        [p addPass:licm];
        // Dedupe replicated float constants (unroll/inline copies) so each is
        // materialised once and the allocator homes it across the loop.
        XTIROptConstHoist* constHoist = [[XTIROptConstHoist alloc] init];
        constHoist.profile = profile; // enables global-addr hoist on arm64
        [p addPass:constHoist];
        // Value-number again: LICM hoists each unrolled copy's invariant
        // arithmetic separately, so a preheader can hold several copies of the
        // same `i * 32` — four registers for one value in matrix_mul.
        XTIROptRedundantLoadCSE* lateCSE = [[XTIROptRedundantLoadCSE alloc] init];
        lateCSE.crossBlock = profile.hoistsLocalAddr;
        lateCSE.late = YES;
        [p addPass:lateCSE];
        // Rotate top-tested loops to bottom-tested (profile-gated), so the
        // back-edge is a single conditional branch. Runs after the unrollers
        // (which expect the canonical top-tested shape) and the arithmetic passes
        // (so the guard it duplicates is in final form).
        // Fold each block into its only predecessor first, so an unrolled
        // body (copies chained by plain branches) is one block when the
        // rotation below looks at it.
        [p addPass:[[XTIROptBlockMerge alloc] init]];
        // With the unrolled body one block, shorten its loop-carried
        // reduction chains to one op per iteration.
        [p addPass:[[XTIROptReassociate alloc] init]];
        XTIROptLoopRotate* rotate = [[XTIROptLoopRotate alloc] init];
        rotate.profile = profile;
        [p addPass:rotate];
        // On the rotated shapes: a counted loop around a data-exit inner loop
        // runs K copies per trip (#41).
        XTIROptOuterUnroll* outer = [[XTIROptOuterUnroll alloc] init];
        outer.profile = profile;
        [p addPass:outer];
        // Narrow counted-loop induction variables to the smallest width holding
        // their range (profile-gated). Runs last, on the final loop shape, so a
        // 4-byte compare/increment becomes 1-byte on the 8-bit target; the DCE
        // below drops the now-dead wide bound cast/const.
        XTIROptNarrowIV* narrowIV = [[XTIROptNarrowIV alloc] init];
        narrowIV.profile = profile;
        [p addPass:narrowIV];
        // A float-to-integer conversion whose operand is known finite and in
        // range drops its range check (#23). On the final loop shapes.
        [p addPass:[[XTIROptFloatRange alloc] init]];
        XTIROptVecCombine* vecPool = [[XTIROptVecCombine alloc] init];
        vecPool.profile = profile;
        vecPool.pool = YES;
        [p addPass:vecPool];
        // Final sweep: drop pure instructions orphaned by inlining and the
        // value-rewriting passes above (e.g. an inlined nullary call's
        // unused receiver AddrOf).
[p addPass:[[XTIROptDeadCode alloc] init]];
        // Under :goal(speed), a product and the add or subtract consuming it
        // may round once (owner, 2026-10-26). After everything that rebuilds
        // instructions, so the mark is not lost on the way.
        [p addPass:[[XTIROptFpContract alloc] init]];
        // A float Select whose arm computes, on one bit, becomes a branch
        // again (#22); before the layout, which orders the blocks it makes.
        XTIROptSelectBranch* sb = [[XTIROptSelectBranch alloc] init];
        sb.profile = profile;
        [p addPass:sb];
        // LAST: order the blocks so a conditional branch's expected successor
        // falls through. Nothing after this may reorder or add blocks, and
        // nothing before it is affected — the pass rewrites no instruction,
        // only the order fn.blocks holds them in.
        XTIROptBlockLayout* layout = [[XTIROptBlockLayout alloc] init];
        layout.profile = profile;
        [p addPass:layout];
        }
    // The 16-bit floats' FloatPack calls the target can do in its own
    // instructions, at every level and after everything else, so no pass
    // sees the half-precision forms it makes. It adds no block.
    XTIROptPackNative* packNative = [[XTIROptPackNative alloc] init];
    packNative.profile = profile;
    [p addPass:packNative];
    return p;
    }

- (instancetype)initAtLevel:(NSInteger)level
    {
    self = [super init];
    if (self)
        {
        _passes = [NSMutableArray array];
        _level = level;
        }
    return self;
    }

- (void)addPass:(id<XTIROptPass>)pass
    {
    [_passes addObject:pass];
    }

- (BOOL)runOnModule:(XTIRModule*)mod
             errors:(NSMutableArray<NSString*>* _Nullable* _Nullable)outErrors
    {
    // NOTE: do NOT early-return at -O0. Passes with minOptLevel 0 are MANDATORY
    // LOWERING, not optimisations — chiefly VaArgExpand, which turns the abstract
    // VaStart/VaArg ops into pack-area reads the backend can lower. Skipping it
    // at -O0 left every variadic callee (printf, …) reading unlowered ops → args
    // arrived as 0 (bug 014). The per-pass `minOptLevel > _level` filter below
    // still keeps the real optimisations (minOptLevel ≥ 1) off at -O0.
    // XTIR_OPT_STOP_AFTER=<pass name>: run the pipeline up to and including
    // that pass, then stop. It exists for the ported optimiser's differential
    // harness (selfhost/tools/opt-diff.sh): without it a pass can only be
    // compared once EVERY pass ahead of it in the pipeline is ported, which
    // makes a twenty-pass level all-or-nothing. Unset in every normal build.
    const char* stopAfter = getenv("XTIR_OPT_STOP_AFTER");
    // SET BUT EMPTY is unset. getenv returns a pointer to "" for `VAR=` in the
    // environment, which is truthy — and opt-diff.sh passes the variable on
    // every invocation whether or not it has a pass to stop at, so the refusal
    // below fired on every file of both opt-diffs and the harness compared
    // nothing. The self-hosted pipeline already tested the first byte.
    if (stopAfter && !*stopAfter) stopAfter = NULL;
    // A NAME THAT MATCHES NOTHING is refused, not ignored. A typo used to run
    // the whole pipeline and look exactly like a clean stop, so a bisection
    // over pass names silently compared the full build against itself at every
    // point — which reads as "the fault is before the first pass". docs/bugs/237.
    if (stopAfter)
        {
        BOOL known = NO;
        for (id<XTIROptPass> p2 in _passes)
            if ([p2.passName isEqualToString:@(stopAfter)])
                { known = YES; break; }
        if (!known)
            {
            fprintf(stderr, "xcc: XTIR_OPT_STOP_AFTER names no pass: '%s'\n", stopAfter);
            fprintf(stderr, "  the pipeline has: ");
            for (id<XTIROptPass> p2 in _passes)
                fprintf(stderr, "%s ", p2.passName.UTF8String);
            fprintf(stderr, "\n");
            exit(2);
            }
        }
    // The loop unroller's note on a loop it leaves alone is informational:
    // -q (no trace) silences it.
    [XTIROptLoopUnroll setNotes:_traceToStderr];
    for (id<XTIROptPass> pass in _passes)
        {
        if (pass.minOptLevel > _level)
            continue;
        NSUInteger fnBefore = mod.functions.count;
        NSUInteger symBefore = mod.symbols.count;
        NSMutableArray<NSString*>* errs = nil;
        if (![pass runOnModule:mod errors:&errs])
            {
            if (outErrors)
                *outErrors = errs;
            return NO;
            }
        if (stopAfter && [pass.passName isEqualToString:@(stopAfter)])
            return YES;
        if (_traceToStderr)
            {
            NSUInteger fnAfter = mod.functions.count;
            NSUInteger symAfter = mod.symbols.count;
            if (fnBefore != fnAfter || symBefore != symAfter)
                {
                fprintf(stderr,
                        "xcc: ir-opt pass '%s': functions %lu→%lu, symbols %lu→%lu\n",
                        pass.passName.UTF8String,
                        (unsigned long)fnBefore, (unsigned long)fnAfter,
                        (unsigned long)symBefore, (unsigned long)symAfter);
                }
            }
        }
    // Values that no surviving instruction defines are dropped. A pass that
    // deletes an instruction leaves its result registered — the function's
    // value table still holds it, nothing defines it, and the printer (which
    // emits instructions) never mentions it again.
    //
    // The slot-per-value back ends then reserve a frame slot for every
    // registered value, so every optimised function carried dead stack; and
    // the -O3 differentials compare a back end fed the IN-MEMORY module
    // against one fed the PRINTED IR, which has only the live values, so the
    // two saw different sets and disagreed about frames for no reason a reader
    // could see. private:docs/bugs/090.
    for (XTIRFunction* fn in mod.functions)
        [self pruneDeadValues:fn];
    return YES;
    }

/****************************************************************************\
|* Drop every value the function still has registered that nothing defines.
|*
|* "Defines" is wider than `insn.result`, and the first attempt at this got it
|* wrong in both directions it could:
|*
|*   * a MULTI-RESULT instruction (`%50:Agg, %51 = Load`) defines its memory
|*     token as `memoryResult`, which walking `result` alone never sees;
|*   * a FRAME-PINNED local is defined by the frame, not by any instruction —
|*     dropping one removed the whole pinned area, and on `_array_natural_cmp`
|*     that single 32-byte aggregate WAS the entire frame discrepancy.
|*
|* Parameters are defined by the call, so they are never pruned either.
|* @param fn  The function to prune.
\****************************************************************************/
- (void)pruneDeadValues:(XTIRFunction*)fn
    {
    NSMutableSet<NSNumber*>* live = [NSMutableSet set];
    for (NSUInteger i = 0; i < fn.paramTypes.count; i++)
        [live addObject:@(i)];
    for (XTIRPinnedLocal* p in fn.frameInfo.pinnedLocals)
        [live addObject:@(p.valueId)];
    for (XTIRBlock* b in fn.blocks)
        {
        for (XTIRInsn* p in b.phiNodes)
            {
            if (p.result)
                [live addObject:@(p.result.valueId)];
            if (p.memoryResult)
                [live addObject:@(p.memoryResult.valueId)];
            }
        for (XTIRInsn* i in b.instructions)
            {
            if (i.result)
                [live addObject:@(i.result.valueId)];
            if (i.memoryResult)
                [live addObject:@(i.memoryResult.valueId)];
            }
        if (b.terminator.result)
            [live addObject:@(b.terminator.result.valueId)];
        if (b.terminator.memoryResult)
            [live addObject:@(b.terminator.memoryResult.valueId)];
        }
    NSArray<NSNumber*>* ids = fn.values.allKeys;
    for (NSNumber* k in ids)
        if (![live containsObject:k])
            [fn.values removeObjectForKey:k];
    }

@end
