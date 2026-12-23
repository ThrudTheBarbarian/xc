// XTIROptTargetProfile.h — per-architecture optimisation tuning.
//
// An opt pass that can be safely more aggressive on one target than another
// asks the target for its limits / capabilities instead of hard-coding a
// single conservative constant. The base class supplies conservative
// defaults (sized for the 6502: small code-growth caps, single induction
// variable, no calls in an unrolled body); a target subclass overrides only
// the knobs it can relax. The pipeline carries one profile and hands it to
// the passes that consult it.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface XTIROptTargetProfile : NSObject

// ── Loop unrolling ──────────────────────────────────────────────────────
// Largest trip count to fully unroll.
- (NSUInteger)unrollMaxTrip;
// Cap on trip x body for a FULL unroll — the size of the single block that
// results, which is what decides whether the allocator can hold it. 0 = none.
- (NSUInteger)unrollMaxTotalInsns;
// Reorder blocks so a conditional branch's expected successor falls through.
- (BOOL)laysOutHotPath;
// Largest straight-line body (instruction count) eligible to unroll.
- (NSUInteger)unrollMaxBodyInsns;
// A loop of four trips or fewer may unroll whole with a body of up to this
// many instructions (#24, #22); 0: no exception. As the port's
// unrollSmallTripBody.
- (NSUInteger)unrollSmallTripBodyInsns;
// Per-function instruction ceiling above which unrolling is skipped.
- (NSUInteger)unrollFnInsnBudget;
// YES to unroll loops that carry more than the induction variable across
// iterations (accumulators / reductions — extra header phis).
- (BOOL)unrollAllowsMultipleCarriedValues;
// YES to unroll a body that contains calls (each copy re-issues the call,
// which is exactly what the trip executions did — safe only where the
// backend emits in program order and doesn't reorder on the memory token).
- (BOOL)unrollAllowsCallsInBody;
// Frame-addressability ceiling for CALL-bearing unrolls: skip a call-body
// unroll that would push the function's total SSA value-id count past this.
// arm64 gives every value an 8-byte slot from sp+16 and a 32-bit slot load/
// store reaches only off ≤ 16380, so > ~2045 ids has unaddressable slots.
- (NSUInteger)unrollMaxFrameValueIds;

// ── Static-init-guard elimination ───────────────────────────────────────
// YES to remove a class's `if(!__sinit_X){…init…}` guard when it is
// dominated by another guard for the same class (the flag is provably
// already set). Pure CFG/SSA redundancy, but the fold leaves the dead
// guard's memory tokens dangling, which is harmless only where the backend
// treats the memory token as advisory (emits loads/stores in program order)
// — so it is opt-in per target.
- (BOOL)eliminatesRedundantInitGuards;

// YES to hoist a class's init guard to the function entry (a conditional
// `if(!__sinit_X){init}` placed once at entry), which dominates — and so
// folds away (see above) — every in-body guard for X. This runs the guard
// once per call instead of per use/iteration and single-blocks loop bodies
// (so the unroller can then reach them). It initialises X eagerly on entry
// rather than at first use; equivalent for an idempotent class init that the
// function unconditionally reaches, so it is opt-in per target.
- (BOOL)hoistsInitGuardsToEntry;

// YES to strength-reduce a library pow(x, 2) call to x*x. Mathematically
// exact, but x*x is not guaranteed bit-identical to a given pow
// implementation for every input, so a target opts in only where it holds
// (the libm sqrt/pow path on arm64 matches; a software float pow may not).
- (BOOL)foldsPowSquare;

// YES if the target has a hardware square-root instruction, so a library
// sqrt[f] call (the `_xm_sqrt[f]` intrinsic) is canonicalised to the IR `FSqrt`
// op and instruction-selected (arm64 `fsqrt`, arm9 VFP `vsqrt`) instead of a
// runtime call. Targets without one (6502, soft-float m68k) keep the call.
- (BOOL)lowersSqrtToHardware;

// YES when the backend lowers the abstract VaStart/VaArg ops to a native AAPCS
// va_list (arm9). The default XTIROptVaArgExpand pass then SKIPS this target,
// leaving the ops for the backend. NO elsewhere → the pack-buffer expansion runs.
- (BOOL)usesNativeVarargs;

// The width of C's `int` in bytes: what a narrow vararg is promoted to in the
// pack buffer, and so the width XTIROptVaArgExpand reads a narrow va_arg at.
// 2 on the 6502, 4 elsewhere. A profile property, not the type system's
// pointer width: this pass runs in the code generator, where the front end's
// width settings were never made.
- (NSUInteger)intBytes;

// YES to hoist & dedup loop-invariant global-symbol addresses (`AddrOf @sym`)
// to the function entry, so a global accessed across several loops computes its
// base once (homed in a register) instead of re-materialising adrp/add per
// occurrence. Safe anywhere, but only worthwhile where a flat host address is a
// cheap register value and the backend keys element/field strides off the base
// *value's* pointee type (so merges must preserve that type) — i.e. arm64. The
// 6502 AbsSym fast path materialises globals differently and opts out.
- (BOOL)hoistsGlobalAddr;
// Dedupe a repeated `AddrOf <pinned local>` to one definition in the entry
// block. Separate from hoistsGlobalAddr because it regresses xt6502 — see
// private:docs/bugs.
- (BOOL)hoistsLocalAddr;
// A compare immediate the target's compare cannot encode, inside a loop, moves
// into a Const before the loop, so the loop reads it from a register instead
// of rebuilding it every turn: arm64, whose cmp takes a 12-bit immediate
// (optionally shifted by 12) and rebuilds anything else with movz/movk.
- (BOOL)hoistsWideCmpImm;
// x*2 -> x+x and (x*-2) + c -> c - (x+x) in strength reduction: a target that
// fuses no plain multiply-add (x86-64, where only :goal(speed) code fuses).
- (BOOL)floatMulToAdd;

// YES to partially unroll a *variable*-trip loop (unknown iteration count) by
// replicating its single-block body N times in sequence, each copy guarded by a
// clone of the loop test (so the tail is handled inline — no separate remainder).
// Sound by construction: the copies run the original body / increment / compare
// in the original order, just regrouped so the back-edge fires once per N bodies.
// Worthwhile where the per-iteration branch/increment overhead is a real share
// of a short body (arm64); the 6502 keeps loops rolled to save code space.
- (BOOL)unrollsVariableTrip;

// YES to unroll, twice, a rotated loop of independent vector chains (v = v*k +
// c per chain) with a constant even trip, its copies ordered chain by chain:
// each fmla then writes a register other than its multiplicand (#8). arm64.
- (BOOL)unrollsChainLoops;

// YES to rewrite a byte-fill loop `for(i=0; i<cmp>bound; i++) arr[i] = C` into a
// single MemSet (→ `bl _memset`, internally vectorised) instead of a scalar
// store loop. arm64 only: the xt6502 memset runtime caps a *runtime* count at
// one byte and a banked-pointer dst has bank-window subtleties, so that target
// keeps its scalar loop (the two backends still fill identically).
- (BOOL)recognisesMemsetIdiom;

// YES to convert self-recursion in tail position into a loop.
//
// Tier 1 (`convertsTailRecursion`) rewrites a true tail self-call
// (`return f(args)`) to a back-edge that reassigns the parameters — the call
// frame for that path disappears. A large measured win on arm64: a linear tail
// recursion of depth N becomes a tight loop, eliminating N call/return pairs and
// stack traffic the OoO core cannot hide (~13× on a depth-4000 accumulator-
// parameter loop). On for arm64, off for the 6502 (its hidden hardware stack
// already makes the call cheap, and the loop form needs phi-resident parameters
// the ZP pin pool doesn't model). Soundness: the new args are a straight
// parameter reassignment (a parameter permutation, which the sequential phi-edge
// copies can't realise, is detected and skipped).
- (BOOL)convertsTailRecursion;

// Tier 2 (`convertsAccumulatorRecursion`) rewrites accumulator recursion
// (`return g ⊕ f(args)` with ⊕ an associative, commutative integer op: +, *, |,
// ^) into a loop that threads an accumulator, so each level makes one recursive
// call instead of two (the classic `fib` transform). OFF everywhere by default:
// on Apple Silicon it measured a ~6% *regression* on naive `fib` — the return-
// address predictor and out-of-order execution already hide the call overhead,
// so trading half the calls for loop/accumulator bookkeeping plus the unrolled
// recursive body is a net loss (the same "instruction count ≠ wall-clock" effect
// behind the reverted arg-mov / loop-rotation tries). The transform is correct
// (oracle-validated) and kept behind this knob for a core whose call overhead is
// NOT hidden. Soundness rests on integer-op associativity (float excluded) and
// the iterated call being the last memory op before the return.
- (BOOL)convertsAccumulatorRecursion;

// YES to auto-vectorise a simple elementwise map loop — a constant-trip
// (multiple of the vector width) loop whose body loads from arrays at the
// induction index, applies pure elementwise integer arithmetic, and stores back
// at the same index — into 128-bit NEON SIMD (4×i32/lane), processing four
// elements per iteration. arm64 only (the SIMD lowering is NEON); sound because
// each element/lane is independent (same-index access ⇒ no cross-lane hazard,
// aliasing-immune) and integer 2's-complement lane ops match the scalar result.
- (BOOL)vectorizesLoops;

/// Can the back end lower VMulHi (the HIGH half of a lane product) and
/// VLShr? Constant division vectorises through a magic multiply, which
/// needs both. arm64 has umull/umull2/uzp2 and ushr; the other vectorising
/// back ends have no lowering yet, so the pass leaves those loops scalar
/// rather than emitting an opcode they would drop.
- (BOOL)vectorizesHighMultiply;
/// May the vectoriser reassociate a FLOAT reduction (`acc += f(a[i])`, e.g.
/// nbody's `ax += mass[j]*dx/(d2*sqrt(d2))`)? It changes the order of the
/// additions, so it is refused unless the SOURCE grants it: a `par` block
/// defaults to :goal(speed) and its run function carries the loop header in
/// `speedLoopHeaders`, and the vectoriser requires BOTH that and this knob.
/// Only the targets that lower VDiv/VSqrt and a float VReduceAdd say yes.
- (BOOL)vectorizesFloatReduce;
/// An ORDERED float sum at the default goal: the elements computed lane-wise
/// and each vector's lanes added to the scalar sum in order (VExtract), so
/// nothing is reassociated. The back end lowers VExtract (arm64).
- (BOOL)vectorizesOrderedFloat;
/// The back end lowers VBsl (a bitwise select, `(m & a) | (~m & b)`) and
/// VRotl (a lane rotate by a constant): bsl/bit/bif and shl+usra on arm64.
- (BOOL)vectorizesBitSelect;
/// The bit select and lane rotate at 64 bytes only (x86: vpternlogd, vprold;
/// the AVX2 and SSE copies have neither as one instruction).
- (BOOL)vectorizesWideBitSelect;
/// The back end can build the lane-index vector <0,1,2,3>, so a reduction
/// whose per-lane value is the INDUCTION VARIABLE rather than a loaded
/// element can vectorise (`acc += f(i)` with no array in sight).
- (BOOL)vectorizesIota;
/// The back end lowers VLShr (lane-wise shift right by a constant). Separate
/// from vectorizesHighMultiply because a back end can have the shift without
/// the widening multiply the magic divide needs.
- (BOOL)vectorizesLaneShift;
/// The back end lowers VMul on 8-bit integer lanes: mul.16b on arm64,
/// vmul.i8 on arm9, a widened i16x8.mul on wasm32. x86 has no byte-lane
/// multiply, so a map multiplying bytes stays scalar there.
- (BOOL)vectorizesByteMultiply;
/// The back end lowers VFCmp and VSIToFp, which escape-time loops need
/// (mandelbrot): fcm*/scvtf on arm64, cmpps/cvtdq2ps on x86.
- (BOOL)vectorizesEscapeLoops;
/// How many vectors an escape-time loop with a counted inner loop and no
/// reduction runs side by side (each a run of VF items): their chains
/// interleave, hiding the latency of one serial chain (a par body's rounds).
/// 1 is one vector. 4 on arm64 (32 vector registers), 2 on x86-64.
- (NSUInteger)escapeInterleave;

// YES to rotate a top-tested loop into a bottom-tested one: the loop's exit test
// is peeled into the preheader (run once) and duplicated at the bottom of the
// body, so the back-edge becomes a single conditional branch (cbnz) instead of a
// header cbz-to-exit plus an unconditional `b` back to the header — one fewer
// branch instruction per iteration, matching clang's loop shape (measured ~2× on
// a tight strlen/counted loop). arm64 only: a flat ISA where the extra branch is
// the cost; the 6502's loops are dominated by other overheads. Sound: the peeled
// test reads exactly what the original header read on entry, and the guard is
// duplicated only when side-effect-free.
- (BOOL)rotatesLoops;

// YES to rotate a loop whose test is a short-circuit chain as well (`while (j >
// 0 && a[j-1] > v)`): the whole chain is copied to the bottom of the body, and
// the values it computes that the body reads are threaded into the body. On
// x86-64 the inner step of an insertion sort went from three taken branches to
// one (sort_small 1.90 s -> 0.92 s). On arm64 the same shape measured 1.9x
// SLOWER: its allocator gives the threaded values fresh registers and the back
// edge becomes a run of moves, so it stays off there until that is fixed.
- (BOOL)rotatesChainLoops;
// YES to devirtualise a virtual call in a loop: test the receiver's class
// against the few classes with a method in the slot, call that method
// directly where one matches (XTIROptDevirtualise). The 64-bit targets.
- (BOOL)devirtualises;
// YES to run K copies of a counted loop's body per trip when it holds one
// inner loop that exits on data it loads (XTIROptOuterUnroll, #41). The
// 64-bit targets.
- (BOOL)unrollsOuterLoops;

// YES to turn a float Select whose arm computes, on one bit, back into a
// branch (XTIROptSelectBranch, #22). arm64.
- (BOOL)selectsBranch;

// YES to if-convert a short-circuit / predicate diamond into branchless
// straight-line boolean algebra. A header CondBranch whose taken arm is a
// single, provably side-effect-free block that only computes values and falls
// through to the join (the shape that `a && b`, `a || b`, and `if (c) x = v;`
// lower to) collapses to a `Select` per join phi — removing the branches and,
// critically, the cross-block boolean temporaries that otherwise spill/reload
// every iteration. arm64 only: it has `csel` and a flat register file where
// branchless wins; the 6502 has neither and keeps the branches. Soundness rests
// on the speculated arm being pure and trap-free (no load/store/call/div).
- (BOOL)ifConvertsPredicates;

// May a callee taking an aggregate BY VALUE be inlined? Such a parameter is
// only read through AddrOf(param), which after inlining becomes AddrOf of the
// caller's LOADED Agg temp. That is not reliably addressable on the 6502 — it
// once harvested zeros (struct_return_field) — so the base answer is NO, and a
// target whose aggregates are ordinary addressable memory overrides it.
- (BOOL)inlinesAggregateParams;

// YES to hoist loop-invariant instructions to the loop preheader (pure address /
// arithmetic always; a field Load only when the loop writes no memory, so the
// hoisted load is bounds-safe and reads unchanged memory). arm64 only — the
// 6502's banked-memory loads carry bank-register context that this IR-level move
// doesn't model, so that target keeps loads in place.
- (BOOL)hoistsLoopInvariants;

// YES to form pointer induction variables: replace a loop array access
// `base + iv·scale` with an advancing pointer phi (p += step·scale per
// iteration), so unrolled copies become immediate-offset loads and the address
// recurrence is one pointer bump. arm64 only — relies on the flat host-pointer
// model and the backend folding the constant element offset into the load.
- (BOOL)formsPointerInductionVars;

// YES to collapse an invariant reduction nest: an outer counted loop (constant
// trip T) whose only loop-carried value (beside its induction variable) is an
// accumulator `acc += delta` where `delta` is invariant across the outer loop —
// including a `delta` produced by a nested inner reduction loop reading only
// outer-invariant arrays. The outer loop is replaced by computing `delta` once
// and closing the form `acc += T·delta` (clang hoists the whole invariant inner
// loop out of such a rep loop; xtc otherwise recomputes it every outer
// iteration). arm64 only during bring-up. Soundness rests on the accumulate op
// being associative/commutative over 2's-complement integers (+, so T·delta
// mod 2^w equals T repeated adds) and the outer body writing no memory the
// outer loop re-reads (a distinct-symbol read/write-set check).
- (BOOL)collapsesInvariantReductions;

// Narrow a counted loop's induction variable to the smallest width that holds
// its range (bound + step), when every direct use is the guard compare, the
// increment, an ElementAddr index, or a width cast. Turns a 4-byte compare +
// increment into 1-byte ops on the 8-bit target; a no-op where the IV is
// already minimal. Semantics-preserving on every backend; biggest on xt6502.
- (BOOL)narrowsInductionVars;

// The conservative profile (the base defaults). Used by the 6502 / generic
// pipeline and anywhere a target hasn't been specified.
// Bytes in one vector register the vectoriser may use: 16 (SSE2 / NEON /
// simd128, the default) or 32 (AVX2, `-mavx2`). The lane count, the remainder
// loop and the unroll factor key off it (SIMD step 1, S2); set by the x86-64
// code generators from `--simd`.
@property(nonatomic) NSUInteger vectorLaneBytes;
// Runtime SIMD dispatch (`-msimd=auto`): the vectorised functions are built
// twice, at 16 bytes and as `<name>$avx2` clones at 32, and the runtime picks
// one per function at load. vectorLaneBytes stays 16 for the base code.
@property(nonatomic) BOOL simdDispatch;
// C and C++ under dispatch (`--simd-clone-contract`): a function with a
// multiply-add marked to fuse is copied though it has no loop, so the whole
// program fuses on an FMA CPU and nothing does on an older one (#969).
@property(nonatomic) BOOL simdContractClone;
// Float dispatch on arm64 (`--simd=auto`): each function whose f16 code would
// differ with FEAT_FP16 arithmetic is built twice, the base at ARMv8.0 and a
// `<name>$fp16` clone, and the runtime picks one at load. pack-native keeps a
// clone only where a half operation results.
@property(nonatomic) BOOL simdF16Clone;
// Matrix kernels: idiom-matmul puts a call to the back end's kernel in front of
// a recognised matrix-multiply nest, which stays as the fallback. The kernel is
// matMulPrefix + "f32"/"f64" + matMulSuffix: arm64 `__xt_sme_gemm_` (SME),
// x86-64 `__xt_x86_gemm_` with `_auto`/`_base`/`_avx2`/`_avx512` for the vector
// tier. nil prefix: off. Set by xcc-cg-arm64 / xcc-cg-x86_64 from `--matmul`,
// which the driver passes at -O2+ unless -fno-matmul.
@property(nonatomic, copy, nullable) NSString* matMulPrefix;
@property(nonatomic, copy, nullable) NSString* matMulSuffix;
// Appended for a nest under `:goal(speed)`, when the target has a kernel that
// may skip an exactness check: arm64 `_fast` (no NaN check of C). nil: none.
@property(nonatomic, copy, nullable) NSString* matMulFastSuffix;
// The target has integer kernels too (prefix + "u32"/"i32" + suffix): arm64,
// whose SME kernel packs the values to bytes or halves when they fit.
@property(nonatomic) BOOL matMulInts;
// The target has int8 kernels: an i32 sum of i8/u8 products (prefix +
// "s8s8"/"s8u8"/"u8s8"/"u8u8" + suffix): x86-64 (#154).
@property(nonatomic) BOOL matMulInt8;
// The target has bf16 kernels: an f32 sum of bf16 products (prefix + "bf16"
// + suffix, `_fast` under :goal(speed)): x86-64 (#154).
@property(nonatomic) BOOL matMulBf16;
// A recognised float matrix-multiply nest fuses as the SME kernel does,
// kernel or not (no SME row, -fno-matmul): every arm64 row (#569), so an arm64
// answer does not depend on the OS, the flag or a par block. Not under an
// explicit `:goal(accuracy)`, which is strict ISO.
@property(nonatomic) BOOL matMulContract;
// -fbounds-check=light (the driver's --inline-checks): the subscript checks that
// bounds-elide could not prove inline, in loops only. NO: they stay calls.
@property(nonatomic) BOOL inlineChecks;
// The 16-bit floats' conversions in the target's own instructions (pack-native,
// float sizes F5a). packF16Hardware: f16 to and from f32 (arm64 `fcvt`, every
// row; x86-64 F16C, set by the code generator under a fixed -mavx2/-mavx512
// level, every AVX2 CPU having F16C). packF16FromF64: and from f64 in one
// rounding (arm64). packF16Arith: f16 arithmetic and comparisons (arm64
// FEAT_FP16; the code generator sets it on a row with LSE, the ARMv8.1+ cores).
// packBF16Inline: bf16 by integer operations (arm64, x86-64, win64).
// packNaNPrecedence: f32 arithmetic prefers a signalling NaN operand over a
// quiet one (arm64), so a widened signalling half must stay signalling where
// it reaches one. packF8Inline: the 8- and 4-bit packs widen to f32 by a load
// from a table of their 256 or 16 values, and narrow from f32 by integer
// operations and one f32 addition (arm64, x86-64, win64, wasm32; float sizes
// P2).
@property(nonatomic) BOOL packF16Hardware;
@property(nonatomic) BOOL packF16FromF64;
@property(nonatomic) BOOL packF16Arith;
@property(nonatomic) BOOL packBF16Inline;
@property(nonatomic) BOOL packNaNPrecedence;
@property(nonatomic) BOOL packF8Inline;

+ (instancetype)conservativeProfile;

@end

// arm64 has 31 registers, a clean ISA and no 16 KB code-bank limit, so it
// relaxes every unroll knob the 6502 keeps tight.
@interface XTIRArm64TargetProfile : XTIROptTargetProfile
// Loops whose test is a short-circuit chain rotate: the target row's
// rotateChain (arm64 Linux and Android; not Apple's cores).
@property(nonatomic) BOOL rotateChains;
@end

// m68k (Atari ST/TT) has 16 registers and no 16 KB code-bank limit, so it can
// relax the unroll knobs the 6502 keeps tight. It stays conservative on the
// arm64-only transforms (vectorisation, if-conversion, pointer-IV) until the
// 68k backend can lower the IR they produce.
@interface XTIRM68kTargetProfile : XTIROptTargetProfile
@end

// arm9 (ARMv7-A / Cortex-A9): conservative like the base during bring-up, but its
// VFP has a hardware `vsqrt`, so it opts into the FSqrt instruction-selection path.
@interface XTIRArm9TargetProfile : XTIROptTargetProfile
@end

// x86-64 (System V AMD64, Linux/musl): conservative base during bring-up. Has a
// hardware sqrt (SSE `sqrtsd`), so it opts into the FSqrt path; native AAPCS-style
// va_list (System V register save area), so it uses native varargs.
@interface XTIRX86_64TargetProfile : XTIROptTargetProfile
@end

// wasm32 (WebAssembly). The ENGINE does register allocation and instruction
// selection, so the profile keeps the semantic transforms (LICM, if-convert →
// `select`, memset → `memory.fill`, sqrt → `f32/f64.sqrt`, tail-recursion →
// loop — wasm has no growable native stack) and skips the machine-level ones
// (register homing has no registers to home; a data address is already an i32
// constant, so no global-addr hoist). Unroll caps stay modest: code size is
// download size. private:docs/Design/wasm-target.md §9 is the decision table.
@interface XTIRWasm32TargetProfile : XTIROptTargetProfile
@end

// xt6502 (banked 6502). The default is -O3, so this profile turns ON the
// size-reducing transforms that help code fit the tight unbanked region —
// static-init-guard hoist/dedup (34 inlined guards -> one per class at entry)
// and global-address hoist (kills repeated `&__sdata` materialisation). It
// keeps the conservative unroll caps (a 16 KB code bank can't absorb large
// unrolls) and leaves the arm64-only transforms (vectorise / pointer-IV) off.
@interface XTIRXt6502TargetProfile : XTIROptTargetProfile
@end

NS_ASSUME_NONNULL_END
