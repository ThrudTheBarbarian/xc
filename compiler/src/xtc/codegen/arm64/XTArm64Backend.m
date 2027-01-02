// XTArm64Backend.m
//
// One 8-byte stack slot per IR value (covers both 32-bit integers and
// 64-bit pointers; ARM64 strictly requires the latter, and the
// integer ops still use the low 4 bytes via str w / ldr w). Caller-
// saved scratch registers (w16/x16, w17/x17) are the universal "load
// operand → op → store result" temporaries; arg registers x0..x7 hold
// parameters at function entry and call arguments at call sites. The
// mapping:
//
//   slot offset = 16 + 8 * value_id     (16-byte prologue saves
//                                        x29/x30 at offsets 0/8)
//   frame_size  = round_up_16(16 + 8 * fn.nextValueId)
//
// Memory tokens consume a slot but never get loaded from / stored to.
//
// AAPCS64 trivia we rely on:
//   - SP must stay 16-byte aligned across calls.
//   - Integer params 0..7 enter in x0..x7 (w-views for ≤32-bit).
//   - Pointer params 0..7 also enter in x0..x7 (full 64-bit view).
//   - Integer / pointer return goes in x0.
//   - x29/x30 are FP/LR; standard prologue stp's them.
//   - w16/w17 (x16/x17) are caller-saved scratch (IP0/IP1) —
//     safe to clobber.
#import <objc/runtime.h>
#import "XTArm64Backend.h"
#import "XTAggInitRelay.h"
#import "XTIR.h"
#import "XTIRPrinter.h"

#pragma mark - Per-function context

// The module's stack-canary check labels, numbered from 1 (reset per module).
static NSUInteger sArm64CanaryN = 0;
static NSUInteger sArm64DitN = 0;     // the DIT guards' label numbers (#1040)
static NSUInteger sArm64ScrubN = 0;   // the frame scrubs' loop labels (#1605)
// Loop heads aligned to 2^n bytes, 0 none: the target row's loop-align (5 on
// Apple's cores), from --loop-align.
static NSUInteger sArm64LoopAlign = 0;
static BOOL sArm64MatMulSelect = NO;  // the row's matrix kernels choose at run time (arm64 macOS)

@interface XTArm64FnCtx : NSObject
@property (nonatomic) XTIRFunction *fn;
@property (nonatomic) XTIRModule *module;
@property (nonatomic) NSMutableString *out;
// The block emitted after the current one, for a branch that can fall into
// it; and the out-of-line stubs of the function being emitted, written after
// its last block.
@property (nonatomic, nullable) XTIRBlock *nextBlock;
@property (nonatomic) NSMutableString *coldStubs;
@property (nonatomic) NSArray<NSSet<NSNumber *> *> *innerBody;   // per block: its innermost loop's body
@property (nonatomic) NSUInteger frameSize;   // bytes, multiple of 16
@property (nonatomic) NSUInteger labelCounter;
@property (nonatomic) NSArray<NSNumber *> *slotOffsets;  // valueId → sp offset
// Register allocation (op-site homing). homeReg maps a homed SSA
// value-id → its dedicated callee-saved register in *canonical* form
// ("x19".."x27" for GP, "d8".."d15" for FP); the actual width used at
// a site is derived per the value's type (homeView:forType:). A value
// absent from homeReg lives in its stack slot as before. savedRegs is
// the ordered list of callee-saved registers to spill in the prologue /
// reload in every epilogue; saveAreaOffset is the sp offset where that
// save area begins (just past the value slots). valueSlotEnd is the
// end of the value-slot region (before the save area), recorded by
// buildSlotTableForCtx: so the save area can be laid out after.
@property (nonatomic) NSMutableDictionary<NSNumber *, NSString *> *homeReg;
@property (nonatomic) NSArray<NSString *> *savedRegs;
// v8-v15 the vector allocator took (a function with no float scalars, past
// the 14 of v18-v31): their d halves are callee-saved, so homing adds them to
// savedRegs.
@property (nonatomic) NSMutableSet<NSString *> *vecCalleeUsed;
@property (nonatomic) NSUInteger saveAreaOffset;
// Base offset held in x28 for a frame too large for sp-relative slot access,
// or 0 when unused. x28 is in no home pool (homes are x19-x27 and x10-x14; x9
// stages, x15-x17 scratch, x8 the indirect result), so it is reserved as a
// second frame base covering the TOP of the frame, where the scalar value slots
// sit once large aggregates have been laid out first.
@property (nonatomic) NSUInteger frameBase;
@property (nonatomic) NSUInteger valueSlotEnd;
// Bug 065: value id -> its position in the IR TEXT's dense per-function
// numbering. The ported back end assigns from that text, so every place this
// one observes id ORDER has to observe the same one.
@property (nonatomic) NSDictionary<NSNumber *, NSNumber *> *denseIdx;
// SP offset of the saved x8 sret pointer, for a function that RETURNS a >16-byte
// non-HFA aggregate: the caller passes the result address in x8, the prologue
// stows it here, and each `return` writes the struct through it. 0 = none.
@property (nonatomic) NSUInteger sretSaveOffset;
@property (nonatomic) NSUInteger canaryOff;   // the stack canary's slot, or 0 when the frame has none
@property (nonatomic) NSUInteger ditOff;      // a `:constantTime` function's saved DIT slot, or 0 (#1040)
// AAPCS outgoing-stack-argument area, reserved at the BOTTOM of the frame
// ([sp, #0 .. maxOutStack)) for calls that pass more than 8 GP / 8 FP arguments.
// 0 for any function that makes no such call — then the frame is byte-identical
// to before and x29/x30 sit at [sp,#0] (see buildSlotTableForCtx / the prologue).
// When non-zero, x29/x30 move up to [sp, #maxOutStack] and every value slot
// starts above them.
@property (nonatomic) NSUInteger maxOutStack;
// Instruction fusion (computed after allocation). `fusedAway` = value-ids whose
// defining insn is folded into a successor and must NOT be emitted; `fuseAt` =
// result-id → fusion descriptor emitted in place of the normal op.
@property (nonatomic) NSMutableSet<NSNumber *> *fusedAway;
@property (nonatomic) NSMutableDictionary<NSNumber *, NSDictionary *> *fuseAt;
// The homing intervals, for the shared-product FMA fusion: each value's end and
// its start before the loop extension (nil when nothing was homed).
@property (nonatomic, nullable) NSDictionary<NSNumber *, NSNumber *> *fuseEnd;
@property (nonatomic, nullable) NSDictionary<NSNumber *, NSNumber *> *fuseLinStart;
// Address-mode folding: `foldedAddr` = FieldAddr/ElementAddr value-ids folded
// into their single Load/Store consumer (their own emit is skipped). `foldInfo`
// = pointer-value-id of a foldable Load/Store → the FieldAddr/ElementAddr insn
// whose base+offset/index it should address directly.
@property (nonatomic) NSMutableSet<NSNumber *> *foldedAddr;
@property (nonatomic) NSMutableDictionary<NSNumber *, XTIRInsn *> *foldInfo;
// Value-id → defining insn, and use multiplicity, for the whole function.
// Built by computeAddrFoldForCtx (it needs both); reused by the emit to spot a
// single-use `Const #0` store value (→ store the zero register, elide the const).
@property (nonatomic) NSMutableDictionary<NSNumber *, XTIRInsn *> *defOf;
// Each value's place in the function's definition order (1, 2, ...; a
// parameter 0): which of a VBsl's inputs was ready first.
@property (nonatomic) NSMutableDictionary<NSNumber *, NSNumber *> *defSeq;
@property (nonatomic) NSCountedSet<NSNumber *> *useCount;
// Value-ids whose narrow-int (U8/U16) result provably can't overflow its width,
// so the backend may skip the uxtb/uxth canonicalisation (masked == unmasked
// bit-for-bit). Computed by computeNoWrapForCtx from induction-variable loop
// bounds + forward range propagation.
@property (nonatomic) NSMutableSet<NSNumber *> *noCanon;
// ICmp result value-ids whose only use is their block's CondBranch terminator:
// the ICmp's emit is skipped and the branch emits `cmp …; b.<cond>` directly
// (instead of materialising a 0/1 bool and a `cbnz`).
@property (nonatomic) NSMutableSet<NSNumber *> *fusedCmps;
// A fused ICmp of (x & 2^k) against 0 -> its And: tbz/tbnz on x (#22), and
// those Ands, which are not emitted.
@property (nonatomic) NSMutableDictionary<NSNumber *, XTIRInsn *> *bitTests;
@property (nonatomic) NSMutableSet<NSNumber *> *btAnds;
// Phis of forward joins, whose intervals are ordinary (computeLiveIntervals).
@property (nonatomic) NSMutableSet<NSNumber *> *fwdPhis;
// A short-circuit `&&`: the And's result value -> its two comparisons. The And
// and both comparisons are never materialised; the branch emits each comparison
// and jumps to the FALSE edge on its inverse.
@property (nonatomic) NSMutableDictionary<NSNumber *, NSArray<XTIRInsn *> *> *fusedAnds;
// An FDiv emitted as `scvtf #k` -> the convert it reads (#1986). Decided before
// liveness, which keeps the convert's source alive to the divide.
@property (nonatomic) NSMutableDictionary<NSNumber *, XTIRInsn *> *fixedCvts;
// The same for `||`: the Or's result value -> its two comparisons, and the
// branch jumps to the TRUE edge on each condition.
@property (nonatomic) NSMutableDictionary<NSNumber *, NSArray<XTIRInsn *> *> *fusedOrs;
// SIMD: vector value-id → NEON v-register name ("v0".."v15"). Assigned on first
// def in definition order; vector values are produced and consumed within a
// single straight-line vectorized loop body (no cross-iteration/-call vector
// liveness), so caller-saved v0..v15 suffice and need no spill.
@property (nonatomic) NSMutableDictionary<NSNumber *, NSString *> *vecReg;
// Constant splats the vector allocator gave no register: value -> the constant,
// made again into v31, v30, v29 at each instruction that reads it.
@property (nonatomic) NSMutableDictionary<NSNumber *, XTIROperand *> *vRemat;
// A vector the allocator gave no register that is not a constant: a 16-byte
// frame slot of its own after the value slots, stored where it is defined and
// loaded into v31/v30/v29 where it is read (the port's _vSpill).
@property (nonatomic) NSSet<NSNumber *> *vSpillOf;
@property (nonatomic) NSMutableDictionary<NSNumber *, NSNumber *> *vSpill;   // value -> frame offset
@property (nonatomic) NSMutableArray<NSNumber *> *vSpillOrder;
// A spilled phi class's other members (the values coalesced onto the phi):
// member -> the phi, whose slot they share as they would share its register.
@property (nonatomic) NSMutableDictionary<NSNumber *, NSNumber *> *vSpillAlias;
@property (nonatomic) NSUInteger vScratch;
// The lowest spill scratch register: v29 (v29-v31), or v27 once a phi class
// may be given up (#307): a phi member's multiply-add can read its slot, a
// splat and a constant and write its slot through a fourth.
@property (nonatomic) NSUInteger vScratchLo;
// Lane groups: four broadcasts of adjacent 32-bit loads (a[k..k+3]) become one
// `ldr q` and by-lane multiplies. Each member broadcast → its lane and its
// group's leader (the first in the block); each leader → @[base operand,
// byte offset]; laneSkip holds the scalar loads and member broadcasts that
// are not emitted.
@property (nonatomic) NSMutableDictionary<NSNumber *, NSNumber *> *laneOf;
@property (nonatomic) NSMutableDictionary<NSNumber *, NSNumber *> *laneLeader;
@property (nonatomic) NSMutableDictionary<NSNumber *, NSArray *> *laneAddr;
@property (nonatomic) NSMutableSet<NSNumber *> *laneSkip;
@property (nonatomic) NSUInteger vecNext;
@end
// The `fmov` immediate's text for a float: +-(16..31)/16 x 2^(-3..4), in exact
// decimal (every one is a whole number of 1/128ths), or nil. As the port's
// fpImmText.
static NSString *XTArm64FpImmText(BOOL neg, uint32_t m, int e) {
    if (e < -3 || e > 4) return nil;
    uint32_t n = m << (uint32_t)(e + 3);
    NSString *frac = [NSString stringWithFormat:@"%07u", (n % 128u) * 78125u];
    NSUInteger len = frac.length;
    while (len > 1 && [frac characterAtIndex:len - 1] == '0') len--;
    return [NSString stringWithFormat:@"%@%u.%@", neg ? @"-" : @"", n / 128u, [frac substringToIndex:len]];
}

// The port's innermostLoopBodies and edgeLeavesLoop: for each block, the body
// of the innermost natural loop holding it (the smallest; the earliest header
// on a tie), and whether an edge leaves it. A cold stub is for a loop's exit:
// on an edge within the loop (an if-else's join) its jump out and back runs
// every pass (sieve on an M3 Max: 1.23 s to 1.58 s; on a Pi 5 4.40 s to 4.76 s).
static NSArray<NSSet<NSNumber *> *> *innermostLoopBodies(XTIRFunction *fn) {
    NSUInteger nb = fn.blocks.count;
    NSMutableArray<NSMutableArray<NSNumber *> *> *preds = [NSMutableArray arrayWithCapacity:nb];
    NSMutableArray<NSMutableArray<NSNumber *> *> *succs = [NSMutableArray arrayWithCapacity:nb];
    for (NSUInteger i = 0; i < nb; i++) { [preds addObject:[NSMutableArray array]]; [succs addObject:[NSMutableArray array]]; }
    for (NSUInteger si = 0; si < nb; si++) {
        XTIRInsn *t = fn.blocks[si].terminator;
        for (XTIROperand *o in t.operands) {
            if (o.kind != XTIROperandKindBlock || !o.blockRef) continue;
            NSUInteger ti = [fn.blocks indexOfObjectIdenticalTo:o.blockRef];
            if (ti == NSNotFound) continue;
            [succs[si] addObject:@(ti)];
            [preds[ti] addObject:@(si)];
        }
    }
    NSMutableArray<NSSet<NSNumber *> *> *inner = [NSMutableArray arrayWithCapacity:nb];
    for (NSUInteger i = 0; i < nb; i++) [inner addObject:[NSSet set]];
    for (NSUInteger hi = 0; hi < nb; hi++) {
        NSMutableSet<NSNumber *> *body = nil;
        for (NSUInteger li = 0; li < nb; li++) {
            if (hi > li || ![succs[li] containsObject:@(hi)]) continue;
            if (!body) body = [NSMutableSet setWithObject:@(hi)];
            NSMutableArray<NSNumber *> *wl = [NSMutableArray arrayWithObject:@(li)];
            while (wl.count) {
                NSNumber *n = wl.lastObject; [wl removeLastObject];
                if ([body containsObject:n]) continue;
                [body addObject:n];
                if (n.unsignedIntegerValue == hi) continue;
                [wl addObjectsFromArray:preds[n.unsignedIntegerValue]];
            }
        }
        if (!body) continue;
        for (NSNumber *b in body) {
            NSSet *had = inner[b.unsignedIntegerValue];
            if (had.count == 0 || body.count < had.count) inner[b.unsignedIntegerValue] = [body copy];
        }
    }
    return inner;
}

static BOOL edgeLeavesLoop(XTIRFunction *fn, NSArray<NSSet<NSNumber *> *> *inner, XTIRBlock *b, XTIRBlock *t) {
    NSUInteger bi = [fn.blocks indexOfObjectIdenticalTo:b];
    NSUInteger ti = [fn.blocks indexOfObjectIdenticalTo:t];
    if (bi == NSNotFound || ti == NSNotFound || !inner) return YES;
    NSSet *body = inner[bi];
    return body.count == 0 || ![body containsObject:@(ti)];
}


// An asm block's lines, each cut at a `;` outside a string literal: a `;`
// ends the statement and the rest of the line is a comment (the port's
// asmStatements). A line with no `;` stays as it is.
static NSArray<NSString *> *XTAsmStatements(NSString *text) {
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    NSCharacterSet *ws = [NSCharacterSet whitespaceCharacterSet];
    for (NSString *l in [text componentsSeparatedByString:@"\n"]) {
        if ([l rangeOfString:@";"].location == NSNotFound) { [out addObject:l]; continue; }
        BOOL quoted = NO; NSUInteger k = 0;
        while (k < l.length && (quoted || [l characterAtIndex:k] != ';')) {
            if ([l characterAtIndex:k] == '"') quoted = !quoted;
            k++;
        }
        NSString *part = [[l substringToIndex:k] stringByTrimmingCharactersInSet:ws];
        if (part.length) [out addObject:part];
    }
    return out;
}

@implementation XTArm64FnCtx
@end

@interface XTArm64Backend (SlotColouringForward)
+ (void)computeLiveIntervalsForCtx:(XTArm64FnCtx *)ctx
                           startOf:(NSMutableDictionary<NSNumber *, NSNumber *> *)startOf
                             endOf:(NSMutableDictionary<NSNumber *, NSNumber *> *)endOf
                        phiResults:(NSMutableSet<NSNumber *> *)phiResults
                       crossesCall:(nullable NSMutableSet<NSNumber *> *)crossesCall;
@end

// log2 of a global's alignment: its natural alignment, capped at 8 — the same
// cap the front end uses for struct fields on this target (#1084). Derived from
// SIZE rather than from a type walk because that is all the emit site has, and
// it gives the right answer for every scalar and a safe one for an aggregate:
// anything 8 bytes or larger may contain a pointer, and 8 is what a pointer
// needs. Over-aligning a small aggregate costs padding, never correctness.
// The SME matrix kernel, emitted once per module that calls it (idiom-matmul
// puts the call in front of a recognised matrix-multiply nest; private:
// docs/Design/simd-sme-plan.md). A function of its own because smstart zeroes
// every Z register, so it cannot run in the middle of a caller with live
// floating-point values; d8-d15 are saved for the same reason.
//
//   bool __xt_sme_gemm_<f32|f64>(T* A, T* B, T* C, u64 M | N << 32,
//                                u32 K, u32 lda, u32 ldb, u32 ldc)
//
// C[i*ldc + j] = sum over k of A[i*lda + k] * B[k*ldb + j], in k order, one
// FMOPA (a fused multiply-add per element) per k: bit-identical to the loop,
// whose `s + a*b` the back end fuses into fmadd. Returns 0 when C comes out
// holding a NaN (FMOPA returns the default NaN where the loop keeps an input
// NaN's payload; the loop then writes all of C again), and 0 without touching
// memory when the CPU has no SME (sysctl hw.optional.arm.FEAT_SME, probed once
// into __xt_sme_state: 0 unknown, 1 yes, 2 no), when an index the loop
// computes would wrap 32 bits, when the rows of C overlap (ldc < N), or when C
// overlaps A or B; the caller then runs the loop.
//
// The `_fast` kernel (a nest under `:goal(speed)`) leaves out the NaN check of
// C: a NaN still comes out a NaN, in the same places, but as the default NaN
// where the loop would keep an input's payload. Nothing else differs.
static NSString *xtArm64SmeGemmKernel(BOOL f64, BOOL check) {
    // The checked entry is `:goal(accuracy)`'s, ISO with nothing fused (#844):
    // SME's outer product and AMX's fma32 fuse, so it is the unfused NEON
    // kernel, on every Mac. As the port.
    if (check) {
        NSString *nm = f64 ? @"f64" : @"f32";
        return [NSString stringWithFormat:@"\n// matrix kernel (%@): ISO, the unfused NEON kernel\n    .p2align 2\n___xt_sme_gemm_%@:\n    b ___xt_neon_gemm_%@\n",
                                          nm, nm, nm];
    }
    NSString *T = f64 ? @"d" : @"s";          // element suffix
    NSString *LD = f64 ? @"ld1d" : @"ld1w";
    NSString *ST = f64 ? @"st1d" : @"st1w";
    NSString *CNT = f64 ? @"cntd" : @"cntw";
    int sh = f64 ? 3 : 2;                     // log2 element bytes
    NSString *L = f64 ? (check ? @"Lsme64_" : @"Lsme64f_") : (check ? @"Lsme32_" : @"Lsme32f_");
    NSString *fast = check ? @"" : @"_fast";
    NSMutableString *o = [NSMutableString string];
    [o appendFormat:@"\n// SME matrix kernel (%@%@)\n    .p2align 2\n", f64 ? @"f64" : @"f32", fast];
    [o appendFormat:@"___xt_sme_gemm_%@%@:\n", f64 ? @"f64" : @"f32", fast];
    // frame: fp/lr, x19-x28, d8-d15
    [o appendString:@"    stp x29, x30, [sp, #-160]!\n    mov x29, sp\n"
                     "    stp x19, x20, [sp, #16]\n    stp x21, x22, [sp, #32]\n"
                     "    stp x23, x24, [sp, #48]\n    stp x25, x26, [sp, #64]\n"
                     "    stp x27, x28, [sp, #80]\n    stp d8, d9, [sp, #96]\n"
                     "    stp d10, d11, [sp, #112]\n    stp d12, d13, [sp, #128]\n"
                     "    stp d14, d15, [sp, #144]\n"];
    // x19 A, x20 B, x21 C, x22 M, x23 N, x24 K, x25 lda, x26 ldb, x27 ldc
    [o appendString:@"    mov x19, x0\n    mov x20, x1\n    mov x21, x2\n"
                     "    mov w22, w3\n    lsr x23, x3, #32\n    mov w24, w4\n"
                     "    mov w25, w5\n    mov w26, w6\n    mov w27, w7\n"];
    // Where the selection says (#799): SME, else the AMX kernel or the NEON
    // one, with these arguments. As the port.
    [o appendFormat:@"    bl ___xt_mm_select\n    cmp w0, #1\n    b.eq %@sme\n", L];
    [o appendFormat:@"    cmp w0, #2\n    b.eq %@amx\n", L];
    [o appendFormat:@"    b %@neon\n%@sme:\n    mov w0, #0\n", L, L];
    // nothing to compute
    [o appendFormat:@"    cbz x22, %@done\n    cbz x23, %@done\n", L, L];
    // rows of C must not overlap: ldc >= N
    [o appendFormat:@"    cmp x27, x23\n    b.lo %@ret\n", L];
    // x10 = (M-1)*ldc + N, then C's end
    [o appendString:@"    sub x9, x22, #1\n    madd x10, x9, x27, x23\n"];
    // the last index, (M-1)*ldc + N - 1, must fit 32 bits
    [o appendFormat:@"    sub x11, x10, #1\n    lsr x11, x11, #32\n    cbnz x11, %@ret\n", L];
    [o appendFormat:@"    add x10, x21, x10, lsl #%d\n", sh];
    // with K == 0 nothing is read: only C is written (zeros)
    [o appendFormat:@"    cbz x24, %@go\n", L];
    // A: (M-1)*lda + K - 1 < 2^32; A end = A + ((M-1)*lda + K) * size
    [o appendString:@"    madd x11, x9, x25, x24\n    sub x12, x11, #1\n    lsr x12, x12, #32\n"];
    [o appendFormat:@"    cbnz x12, %@ret\n", L];
    [o appendFormat:@"    add x11, x19, x11, lsl #%d\n", sh];
    [o appendFormat:@"    cmp x21, x11\n    ccmp x19, x10, #2, lo\n    b.lo %@ret\n", L];
    // B: (K-1)*ldb + N - 1 < 2^32; B end = B + ((K-1)*ldb + N) * size
    [o appendString:@"    sub x12, x24, #1\n    madd x11, x12, x26, x23\n    sub x12, x11, #1\n    lsr x12, x12, #32\n"];
    [o appendFormat:@"    cbnz x12, %@ret\n", L];
    [o appendFormat:@"    add x11, x20, x11, lsl #%d\n", sh];
    [o appendFormat:@"    cmp x21, x11\n    ccmp x20, x10, #2, lo\n    b.lo %@ret\n", L];
    // The panel of A for each block of rows is transposed once into a scratch
    // buffer (K rows of 2 vectors), so the inner loop reads A's columns with
    // plain loads: reading them back out of ZA between outer products costs
    // far more on M4. No buffer when K == 0 (nothing is read); none at all,
    // and back to the loop, if malloc fails.
    [o appendFormat:@"%@go:\n    mov x28, #0\n    cbz x24, %@go2\n    rdsvl x0, #2\n    mul x0, x0, x24\n    bl _malloc\n    cbz x0, %@ret\n    mov x28, x0\n", L, L, L];
    [o appendFormat:@"%@go2:\n    smstart\n    %@ x9\n", L, CNT];
    [o appendFormat:@"%@mm:\n    rdsvl x17, #2\n    mov x10, #0\n", L];
    // Blocks of C two tiles tall and two wide: za0 takes rows i0.. and columns
    // j0.., za1 rows i0+vl.., za2 and za3 the same rows at columns j0+vl... Per
    // k, two columns of A and two pieces of B's row make four outer products
    // from four loads, on four independent accumulators (two tiles left the
    // kernel short of loads and waiting on FMOPA's latency: 54.5 against 31.5
    // ms on M4, matrix_mul_f32). Per element the k order is the loop's, so the
    // result is unchanged. za2 / za3 stage the transpose of A first.
    [o appendFormat:@"%@i:\n    whilelt p0.%@, x10, x22\n    add x8, x10, x9\n    whilelt p3.%@, x8, x22\n    mov x12, #0\n", L, T, T];
    // transpose this block's rows of A into the buffer, vl columns at a time:
    // rows into za2 / za3 horizontally, out again as columns
    [o appendFormat:@"%@t:\n    cmp x12, x24\n    b.hs %@td\n    whilelt p2.%@, x12, x24\n    zero {za2.%@, za3.%@}\n", L, L, T, T, T];
    [o appendString:@"    sub x14, x22, x10\n    cmp x14, x9\n    csel x14, x14, x9, lo\n"];
    [o appendFormat:@"    madd x15, x10, x25, x12\n    add x15, x19, x15, lsl #%d\n    mov w13, #0\n", sh];
    [o appendFormat:@"%@a:\n    %@ {za2h.%@[w13, 0]}, p2/z, [x15]\n", L, LD, T];
    [o appendFormat:@"    add x15, x15, x25, lsl #%d\n    add w13, w13, #1\n    cmp x13, x14\n    b.lo %@a\n", sh, L];
    [o appendFormat:@"    add x8, x10, x9\n    cmp x8, x22\n    b.hs %@tc0\n", L];
    [o appendString:@"    sub x14, x22, x8\n    cmp x14, x9\n    csel x14, x14, x9, lo\n"];
    [o appendFormat:@"    madd x15, x8, x25, x12\n    add x15, x19, x15, lsl #%d\n    mov w13, #0\n", sh];
    [o appendFormat:@"%@a2:\n    %@ {za3h.%@[w13, 0]}, p2/z, [x15]\n", L, LD, T];
    [o appendFormat:@"    add x15, x15, x25, lsl #%d\n    add w13, w13, #1\n    cmp x13, x14\n    b.lo %@a2\n", sh, L];
    [o appendFormat:@"%@tc0:\n    sub x14, x24, x12\n    cmp x14, x9\n    csel x14, x14, x9, lo\n    madd x15, x12, x17, x28\n    mov w13, #0\n", L];
    [o appendFormat:@"%@tc:\n    %@ {za2v.%@[w13, 0]}, p0, [x15]\n    %@ {za3v.%@[w13, 0]}, p3, [x15, x9, lsl #%d]\n", L, ST, T, ST, T, sh];
    [o appendFormat:@"    add x15, x15, x17\n    add w13, w13, #1\n    cmp x13, x14\n    b.lo %@tc\n", L];
    [o appendFormat:@"    add x12, x12, x9\n    b %@t\n", L];
    // j0 loop: K outer-product pairs from the buffer and B
    [o appendFormat:@"%@td:\n    mov x11, #0\n%@j:\n    whilelt p1.%@, x11, x23\n    add x8, x11, x9\n    whilelt p4.%@, x8, x23\n"
                     "    zero {za0.%@, za1.%@, za2.%@, za3.%@}\n", L, L, T, T, T, T, T, T];
    [o appendFormat:@"    cbz x24, %@st\n    mov x15, x28\n    add x16, x20, x11, lsl #%d\n    mov x12, #0\n", L, sh];
    [o appendFormat:@"%@kk:\n    %@ {z0.%@}, p0/z, [x15]\n    %@ {z2.%@}, p3/z, [x15, x9, lsl #%d]\n    %@ {z1.%@}, p1/z, [x16]\n"
                     "    %@ {z3.%@}, p4/z, [x16, x9, lsl #%d]\n",
                     L, LD, T, LD, T, sh, LD, T, LD, T, sh];
    [o appendFormat:@"    fmopa za0.%@, p0/m, p1/m, z0.%@, z1.%@\n    fmopa za1.%@, p3/m, p1/m, z2.%@, z1.%@\n", T, T, T, T, T, T];
    [o appendFormat:@"    fmopa za2.%@, p0/m, p4/m, z0.%@, z3.%@\n    fmopa za3.%@, p3/m, p4/m, z2.%@, z3.%@\n", T, T, T, T, T, T];
    [o appendFormat:@"    add x15, x15, x17\n    add x16, x16, x26, lsl #%d\n    add x12, x12, #1\n    cmp x12, x24\n    b.lo %@kk\n", sh, L];
    // store the four tiles' rows to C
    [o appendFormat:@"%@st:\n    sub x14, x22, x10\n    cmp x14, x9\n    csel x14, x14, x9, lo\n", L];
    [o appendFormat:@"    madd x15, x10, x27, x11\n    add x15, x21, x15, lsl #%d\n    mov w13, #0\n", sh];
    [o appendFormat:@"%@s:\n    %@ {za0h.%@[w13, 0]}, p1, [x15]\n    %@ {za2h.%@[w13, 0]}, p4, [x15, x9, lsl #%d]\n", L, ST, T, ST, T, sh];
    [o appendFormat:@"    add x15, x15, x27, lsl #%d\n    add w13, w13, #1\n    cmp x13, x14\n    b.lo %@s\n", sh, L];
    [o appendFormat:@"    add x8, x10, x9\n    cmp x8, x22\n    b.hs %@jn\n", L];
    [o appendString:@"    sub x14, x22, x8\n    cmp x14, x9\n    csel x14, x14, x9, lo\n"];
    [o appendFormat:@"    madd x15, x8, x27, x11\n    add x15, x21, x15, lsl #%d\n    mov w13, #0\n", sh];
    [o appendFormat:@"%@s2:\n    %@ {za1h.%@[w13, 0]}, p1, [x15]\n    %@ {za3h.%@[w13, 0]}, p4, [x15, x9, lsl #%d]\n", L, ST, T, ST, T, sh];
    [o appendFormat:@"    add x15, x15, x27, lsl #%d\n    add w13, w13, #1\n    cmp x13, x14\n    b.lo %@s2\n", sh, L];
    [o appendFormat:@"%@jn:\n    add x11, x11, x9, lsl #1\n    cmp x11, x23\n    b.lo %@j\n", L, L];
    [o appendFormat:@"    add x10, x10, x9, lsl #1\n    cmp x10, x22\n    b.lo %@i\n", L];
    // A NaN in C: hand back to the loop, which writes all of C again. FMOPA
    // returns the default NaN where the loop's fmadd carries an input NaN's
    // payload, so those results would differ in their bits; every other value,
    // infinities, signed zeros and denormals included, comes out the same. A
    // NaN in A or B always reaches C, so checking C (M x N, read once) covers
    // them, at half the reads of checking A and B. With K == 0 C is zeros.
    // A NaN is an element whose bits, sign cleared, exceed infinity's; the
    // scan keeps the unsigned maximum of those in z4 and compares once at the
    // end. No predicate or flag work in the loop: a chain through a predicate
    // register, or an SME instruction that sets the flags (whilelt, ptest),
    // runs far slower on M4 than the vector work. Whole vectors run under p5
    // (all lanes); the row's last partial vector under p6, the same for every
    // row, so it is made once.
    NSString *mask = f64 ? @"#0x7fffffffffffffff" : @"#0x7fffffff";
    NSString *inf = f64 ? @"#0x7ff0000000000000" : @"#0x7f800000";
    if (check) {
    [o appendFormat:@"    cbz x24, %@ok\n    ptrue p5.%@\n    mov z4.%@, #0\n    mov z5.%@, %@\n", L, T, T, T, inf];
    [o appendFormat:@"    udiv x16, x23, x9\n    mul x16, x16, x9\n    whilelt p6.%@, x16, x23\n    mov x10, #0\n", T];
    [o appendFormat:@"%@ncr:\n    mul x15, x10, x27\n    add x15, x21, x15, lsl #%d\n    mov x12, #0\n    cmp x12, x16\n    b.hs %@nct\n", L, sh, L];
    [o appendFormat:@"%@ncc:\n    %@ {z0.%@}, p5/z, [x15, x12, lsl #%d]\n    and z0.%@, z0.%@, %@\n    umax z4.%@, p5/m, z4.%@, z0.%@\n",
                     L, LD, T, sh, T, T, mask, T, T, T];
    [o appendFormat:@"    add x12, x12, x9\n    cmp x12, x16\n    b.lo %@ncc\n", L];
    [o appendFormat:@"%@nct:\n    %@ {z0.%@}, p6/z, [x15, x12, lsl #%d]\n    and z0.%@, z0.%@, %@\n    umax z4.%@, p6/m, z4.%@, z0.%@\n",
                     L, LD, T, sh, T, T, mask, T, T, T];
    [o appendFormat:@"    add x10, x10, #1\n    cmp x10, x22\n    b.lo %@ncr\n", L];
    [o appendFormat:@"    cmphi p3.%@, p5/z, z4.%@, z5.%@\n    ptest p5, p3.b\n    b.ne %@nan\n", T, T, T, L];
    }
    [o appendFormat:@"%@ok:\n    smstop\n    mov w22, #1\n    b %@free\n", L, L];
    [o appendFormat:@"%@nan:\n    smstop\n    mov w22, #0\n%@free:\n    cbz x28, %@freed\n    mov x0, x28\n    bl _free\n", L, L, L];
    [o appendFormat:@"%@freed:\n    mov w0, w22\n    b %@ret\n%@done:\n    mov w0, #1\n%@ret:\n", L, L, L, L];
    [o appendString:@"    ldp d14, d15, [sp, #144]\n    ldp d12, d13, [sp, #128]\n"
                     "    ldp d10, d11, [sp, #112]\n    ldp d8, d9, [sp, #96]\n"
                     "    ldp x27, x28, [sp, #80]\n    ldp x25, x26, [sp, #64]\n"
                     "    ldp x23, x24, [sp, #48]\n    ldp x21, x22, [sp, #32]\n"
                     "    ldp x19, x20, [sp, #16]\n    ldp x29, x30, [sp], #160\n    ret\n"];
    // No SME (M1-M3): the NEON kernel computes it instead, with the same
    // arguments, once this frame is gone.
    [o appendFormat:@"%@neon:\n    mov x0, x19\n    mov x1, x20\n    mov x2, x21\n    orr x3, x22, x23, lsl #32\n"
                     "    mov w4, w24\n    mov w5, w25\n    mov w6, w26\n    mov w7, w27\n", L];
    [o appendString:@"    ldp d14, d15, [sp, #144]\n    ldp d12, d13, [sp, #128]\n"
                     "    ldp d10, d11, [sp, #112]\n    ldp d8, d9, [sp, #96]\n"
                     "    ldp x27, x28, [sp, #80]\n    ldp x25, x26, [sp, #64]\n"
                     "    ldp x23, x24, [sp, #48]\n    ldp x21, x22, [sp, #32]\n"
                     "    ldp x19, x20, [sp, #16]\n    ldp x29, x30, [sp], #160\n"];
    [o appendFormat:@"    b ___xt_neon_gemm_%@%@\n", f64 ? @"f64" : @"f32", fast];
    // AMX (M1-M3): likewise.
    {
        [o appendFormat:@"%@amx:\n    mov x0, x19\n    mov x1, x20\n    mov x2, x21\n    orr x3, x22, x23, lsl #32\n"
                         "    mov w4, w24\n    mov w5, w25\n    mov w6, w26\n    mov w7, w27\n", L];
        [o appendString:@"    ldp d14, d15, [sp, #144]\n    ldp d12, d13, [sp, #128]\n"
                         "    ldp d10, d11, [sp, #112]\n    ldp d8, d9, [sp, #96]\n"
                         "    ldp x27, x28, [sp, #80]\n    ldp x25, x26, [sp, #64]\n"
                         "    ldp x23, x24, [sp, #48]\n    ldp x21, x22, [sp, #32]\n"
                         "    ldp x19, x20, [sp, #16]\n    ldp x29, x30, [sp], #160\n"];
        [o appendFormat:@"    b ___xt_amx_gemm_%@\n", f64 ? (check ? @"f64" : @"f64_fast") : (check ? @"f32" : @"f32_fast")];
    }
    return o;
}

// The NEON matrix kernel (arm64 without SME: M1-M3 Macs, arm64 Linux, the
// Pi 5): the SME kernel's contract, the same arguments, checks and return,
// and C's elements the loops' bit for bit. Each element is fused with k in
// order from +0.0, as the nest fuses on every arm64 row (#569); fmla (by
// element) and scalar fmadd round once. K is taken 256 at a time: per
// k-block the panels of a group of 8 column blocks (8 floats or 4 doubles
// each, 256 x 32 bytes) are packed into a 64 KB buffer (malloc; none, and the
// loop runs) and read by blocks of C 8 rows tall held in v16-v31 (per k: the
// panel's two vectors, eight of A's column, sixteen fmla by element), C
// started from +0.0 and read back between k-blocks, which is exact; the columns past the last block, for those rows,
// an element at a time with fmadd. The rows left over (all of them when M <
// 8) start from +0.0 in C and are updated in place per k, B's rows read as
// they lie. Every path keeps each element's k order. A NaN in C
// hands back to the loop (`check`), which keeps an input NaN's payload as
// written; the `_fast` kernel (`:goal(speed)`) leaves the scan out. Never
// called under `:goal(accuracy)`: that nest stays the loops, unfused.
// private:docs/Design/neon-matmul.md.
static NSString *xtArm64NeonGemmKernel(BOOL f64, BOOL check) {
    NSString *S = f64 ? @"d" : @"s";              // scalar register
    NSString *V = f64 ? @"2d" : @"4s";            // vector arrangement
    int sh = f64 ? 3 : 2;       // log2 element bytes
    int cols = f64 ? 4 : 8;     // columns per block
    NSString *L = f64 ? (check ? @"Lneon64_" : @"Lneon64f_") : (check ? @"Lneon32_" : @"Lneon32f_");
    NSString *name = f64 ? (check ? @"f64" : @"f64_fast") : (check ? @"f32" : @"f32_fast");
    NSMutableString *o = [NSMutableString string];
    [o appendFormat:@"\n// NEON matrix kernel (%@)\n    .p2align 2\n", name];
    [o appendFormat:@"___xt_neon_gemm_%@:\n", name];
    [o appendString:@"    stp x29, x30, [sp, #-176]!\n    mov x29, sp\n"
                     @"    stp x19, x20, [sp, #16]\n    stp x21, x22, [sp, #32]\n"
                     @"    stp x23, x24, [sp, #48]\n    stp x25, x26, [sp, #64]\n"
                     @"    stp x27, x28, [sp, #80]\n    stp d8, d9, [sp, #96]\n"
                     @"    stp d10, d11, [sp, #112]\n    stp d12, d13, [sp, #128]\n"
                     @"    stp d14, d15, [sp, #144]\n"];
    [o appendString:@"    mov x19, x0\n    mov x20, x1\n    mov x21, x2\n"
                     @"    mov w22, w3\n    lsr x23, x3, #32\n    mov w24, w4\n"
                     @"    mov w25, w5\n    mov w26, w6\n    mov w27, w7\n    mov w0, #0\n"];
    // the SME kernel's checks
    [o appendFormat:@"    cbz x22, %@done\n    cbz x23, %@done\n", L, L];
    [o appendFormat:@"    cmp x27, x23\n    b.lo %@ret\n", L];
    [o appendString:@"    sub x9, x22, #1\n    madd x10, x9, x27, x23\n"];
    [o appendFormat:@"    sub x11, x10, #1\n    lsr x11, x11, #32\n    cbnz x11, %@ret\n", L];
    [o appendFormat:@"    add x10, x21, x10, lsl #%d\n", sh];
    [o appendFormat:@"    cbz x24, %@go\n", L];
    [o appendString:@"    madd x11, x9, x25, x24\n    sub x12, x11, #1\n    lsr x12, x12, #32\n"];
    [o appendFormat:@"    cbnz x12, %@ret\n", L];
    [o appendFormat:@"    add x11, x19, x11, lsl #%d\n", sh];
    [o appendFormat:@"    cmp x21, x11\n    ccmp x19, x10, #2, lo\n    b.lo %@ret\n", L];
    [o appendString:@"    sub x12, x24, #1\n    madd x11, x12, x26, x23\n    sub x12, x11, #1\n    lsr x12, x12, #32\n"];
    [o appendFormat:@"    cbnz x12, %@ret\n", L];
    [o appendFormat:@"    add x11, x20, x11, lsl #%d\n", sh];
    [o appendFormat:@"    cmp x21, x11\n    ccmp x20, x10, #2, lo\n    b.lo %@ret\n", L];
    // strides in bytes; M rounded down to the 8-row blocks, N to the columns'
    [o appendFormat:@"%@go:\n    lsl x27, x27, #%d\n    mov x28, #0\n", L, sh];
    // K is taken 256 at a time. For each k-block, the panels of a group of
    // 8 column blocks (256 rows of 32 bytes each, 64 KB) are packed once and
    // read by every 8-row block, whose rows of A over the k-block stay in
    // L1. C starts from +0.0 on the first k-block and is read back on the
    // later ones: a stored partial sum is exact, so each element still
    // sees its k in order. (Nothing to read, or no 8-row block: no panel.
    // No allocation: the loop runs.)
    [o appendFormat:@"    cbz x24, %@go2\n    cmp x22, #8\n    b.lo %@go2\n    movz x0, #1, lsl #16\n    bl _malloc\n    cbz x0, %@bail\n    mov x28, x0\n", L, L, L];
    [o appendFormat:@"%@go2:\n    lsl x13, x25, #%d\n    lsl x14, x26, #%d\n    and x17, x22, #0xfffffffffffffff8\n", L, sh, sh];
    [o appendFormat:@"    and x9, x23, #%@\n    cbz x17, %@ir\n    stp x22, x23, [sp, #160]\n    mov x25, #0\n", f64 ? @"0xfffffffffffffffc" : @"0xfffffffffffffff8", L];
    // x25: the k-block's start; x26: its length, min(K - x25, 256)
    [o appendFormat:@"%@kb:\n    sub x26, x24, x25\n    mov x8, #256\n    cmp x26, x8\n    csel x26, x26, x8, lo\n    mov x11, #0\n", L];
    // x11: the group's first column; x22: past its last, min(x11 + 8 blocks,
    // x9). x0-x7 hold A's rows in the loop below, so M and N sit in the
    // frame's spare pair meanwhile and x22, x23 serve as the group's end and
    // column.
    [o appendFormat:@"%@jg:\n    cmp x11, x9\n    b.hs %@kn\n    add x22, x11, #%d\n    cmp x22, x9\n    csel x22, x22, x9, lo\n", L, L, cols * (int)8];
    [o appendFormat:@"    mov x15, x28\n    mov x23, x11\n%@pj:\n    cmp x23, x22\n    b.hs %@p8\n", L, L];
    [o appendFormat:@"    madd x16, x25, x14, x20\n    add x16, x16, x23, lsl #%d\n    mov x12, #0\n    cbz x26, %@pn\n", sh, L];
    [o appendFormat:@"%@pk:\n    ldp q0, q1, [x16]\n    add x16, x16, x14\n    stp q0, q1, [x15], #32\n", L];
    [o appendFormat:@"    add x12, x12, #1\n    cmp x12, x26\n    b.lo %@pk\n", L];
    [o appendFormat:@"%@pn:\n    add x23, x23, #%d\n    b %@pj\n", L, cols, L];
    // x10: the 8-row block
    [o appendFormat:@"%@p8:\n    mov x10, #0\n%@i8:\n    cmp x10, x17\n    b.hs %@jn\n", L, L, L];
    // x0-x7: the block's eight rows of A from the k-block's start
    [o appendFormat:@"    madd x0, x10, x13, x19\n    add x0, x0, x25, lsl #%d\n", sh];
    for (int r = 1; r < 8; r++)
        [o appendFormat:@"    add x%d, x%d, x13\n", r, r - 1];
    // x23: the column block; x15: C's block; x16: its panel, the panels
    // being packed one after another and read in order
    [o appendFormat:@"    mov x23, x11\n    mov x16, x28\n%@pb:\n    cmp x23, x22\n    b.hs %@nb\n", L, L];
    [o appendFormat:@"    madd x15, x10, x27, x21\n    add x15, x15, x23, lsl #%d\n    cbnz x25, %@ld\n", sh, L];
    for (int v = 16; v < 32; v++)
        [o appendFormat:@"    eor v%d.16b, v%d.16b, v%d.16b\n", v, v, v];
    [o appendFormat:@"    b %@k0\n%@ld:\n    mov x8, x15\n", L, L];
    for (int r = 0; r < 8; r++) {
        [o appendFormat:@"    ldp q%d, q%d, [x8]\n", 16 + r * 2, 17 + r * 2];
        if (r < 7)
            [o appendString:@"    add x8, x8, x27\n"];
    }
    [o appendFormat:@"%@k0:\n    mov x12, #0\n    cbz x26, %@st\n", L, L];
    [o appendFormat:@"%@k:\n    ldp q0, q1, [x16], #32\n", L];
    for (int r = 0; r < 8; r++)
        [o appendFormat:@"    ldr %@%d, [x%d, x12, lsl #%d]\n", S, 8 + r, r, sh];
    // Fused under speed; under accuracy (`check`) the product is rounded
    // before the add, as the loop's fmul then fadd (#844), the temporaries
    // v2-v7 taken in turn. As the port.
    for (int r = 0; r < 8; r++) {
        int a0 = 16 + r * 2, av = 8 + r;
        if (!check) {
            [o appendFormat:@"    fmla v%d.%@, v0.%@, v%d.%@[0]\n", a0, V, V, av, S];
            [o appendFormat:@"    fmla v%d.%@, v1.%@, v%d.%@[0]\n", a0 + 1, V, V, av, S];
        } else {
            int t0 = 2 + (r % 3) * 2;
            [o appendFormat:@"    fmul v%d.%@, v0.%@, v%d.%@[0]\n    fmul v%d.%@, v1.%@, v%d.%@[0]\n",
                            t0, V, V, av, S, t0 + 1, V, V, av, S];
            [o appendFormat:@"    fadd v%d.%@, v%d.%@, v%d.%@\n    fadd v%d.%@, v%d.%@, v%d.%@\n",
                            a0, V, a0, V, t0, V, a0 + 1, V, a0 + 1, V, t0 + 1, V];
        }
    }
    [o appendFormat:@"    add x12, x12, #1\n    cmp x12, x26\n    b.lo %@k\n%@st:\n", L, L];
    for (int r = 0; r < 8; r++) {
        [o appendFormat:@"    stp q%d, q%d, [x15]\n", 16 + r * 2, 17 + r * 2];
        if (r < 7)
            [o appendString:@"    add x15, x15, x27\n"];
    }
    [o appendFormat:@"    add x23, x23, #%d\n    b %@pb\n", cols, L];
    [o appendFormat:@"%@nb:\n    add x10, x10, #8\n    b %@i8\n", L, L];
    [o appendFormat:@"%@jn:\n    mov x11, x22\n    b %@jg\n", L, L];
    [o appendFormat:@"%@kn:\n    add x25, x25, #256\n    cmp x25, x24\n    b.lo %@kb\n    ldp x22, x23, [sp, #160]\n", L, L];
    // the columns past the last block, for the 8-row blocks' rows, an
    // element at a time
    [o appendFormat:@"%@jr:\n    mov x3, x9\n%@jc:\n    cmp x3, x23\n    b.hs %@ir\n    mov x2, #0\n", L, L, L];
    [o appendFormat:@"%@jrr:\n    bl %@el\n    add x2, x2, #1\n    cmp x2, x17\n    b.lo %@jrr\n", L, L, L];
    [o appendFormat:@"    add x3, x3, #1\n    b %@jc\n", L];
    // The rows past the last 8-row block, every column: C's row from
    // +0.0, then per k in order C[i][j] = fma(A[i][k], B[k][j], C[i][j]),
    // B's row read as it lies.
    [o appendFormat:@"%@ir:\n    mov x10, x17\n%@irr:\n    cmp x10, x22\n    b.hs %@fin\n", L, L, L];
    [o appendFormat:@"    madd x15, x10, x27, x21\n    mov x6, #0\n%@iz:\n    str %@, [x15, x6, lsl #%d]\n", L, f64 ? @"xzr" : @"wzr", sh];
    [o appendFormat:@"    add x6, x6, #1\n    cmp x6, x23\n    b.lo %@iz\n", L];
    [o appendFormat:@"    madd x0, x10, x13, x19\n    mov x16, x20\n    mov x12, #0\n    cbz x24, %@irn\n", L];
    [o appendFormat:@"%@ik:\n    ldr %@8, [x0, x12, lsl #%d]\n    mov x4, x16\n    mov x5, x15\n    mov x6, #0\n    cbz x9, %@it\n", L, S, sh, L];
    [o appendFormat:@"%@iv:\n    ldp q0, q1, [x4], #32\n    ldp q2, q3, [x5]\n", L];
    if (!check)
        [o appendFormat:@"    fmla v2.%@, v0.%@, v8.%@[0]\n    fmla v3.%@, v1.%@, v8.%@[0]\n", V, V, S, V, V, S];
    else
        [o appendFormat:@"    fmul v4.%@, v0.%@, v8.%@[0]\n    fmul v5.%@, v1.%@, v8.%@[0]\n"
                        @"    fadd v2.%@, v2.%@, v4.%@\n    fadd v3.%@, v3.%@, v5.%@\n", V, V, S, V, V, S, V, V, V, V, V, V];
    [o appendFormat:@"    stp q2, q3, [x5], #32\n    add x6, x6, #%d\n    cmp x6, x9\n    b.lo %@iv\n", cols, L];
    [o appendFormat:@"%@it:\n    cmp x6, x23\n    b.hs %@in\n    ldr %@1, [x16, x6, lsl #%d]\n    ldr %@2, [x15, x6, lsl #%d]\n", L, L, S, sh, S, sh];
    if (!check)
        [o appendFormat:@"    fmadd %@2, %@8, %@1, %@2\n", S, S, S, S];
    else
        [o appendFormat:@"    fmul %@3, %@8, %@1\n    fadd %@2, %@2, %@3\n", S, S, S, S, S, S];
    [o appendFormat:@"    str %@2, [x15, x6, lsl #%d]\n    add x6, x6, #1\n    b %@it\n", S, sh, L];
    [o appendFormat:@"%@in:\n    add x16, x16, x14\n    add x12, x12, #1\n    cmp x12, x24\n    b.lo %@ik\n", L, L];
    [o appendFormat:@"%@irn:\n    add x10, x10, #1\n    b %@irr\n", L, L];
    // A NaN in C: back to the loop. The elements' bits, sign cleared,
    // above infinity's.
    [o appendFormat:@"%@fin:\n", L];
    if (check) {
        [o appendFormat:@"    cbz x24, %@ok\n", L];
        [o appendString:f64 ? @"    movz x7, #0x7ff0, lsl #48\n" : @"    movz w7, #0x7f80, lsl #16\n"];
        [o appendFormat:@"    mov x2, #0\n%@ncr:\n    madd x15, x2, x27, x21\n    mov x3, #0\n", L];
        if (f64)
            [o appendFormat:@"%@ncc:\n    ldr x5, [x15, x3, lsl #3]\n    and x5, x5, #0x7fffffffffffffff\n    cmp x5, x7\n    b.hi %@bail\n", L, L];
        else
            [o appendFormat:@"%@ncc:\n    ldr w5, [x15, x3, lsl #2]\n    and w5, w5, #0x7fffffff\n    cmp w5, w7\n    b.hi %@bail\n", L, L];
        [o appendFormat:@"    add x3, x3, #1\n    cmp x3, x23\n    b.lo %@ncc\n    add x2, x2, #1\n    cmp x2, x22\n    b.lo %@ncr\n", L, L];
    }
    // the panel freed, then 1 (computed) or 0 (the loop runs)
    [o appendFormat:@"%@ok:\n    mov w22, #1\n    b %@free\n%@bail:\n    mov w22, #0\n", L, L, L];
    [o appendFormat:@"%@free:\n    cbz x28, %@freed\n    mov x0, x28\n    bl _free\n", L, L];
    [o appendFormat:@"%@freed:\n    mov w0, w22\n    b %@ret\n", L, L];
    [o appendFormat:@"%@done:\n    mov w0, #1\n%@ret:\n", L, L];
    [o appendString:@"    ldp d14, d15, [sp, #144]\n    ldp d12, d13, [sp, #128]\n"
                     @"    ldp d10, d11, [sp, #112]\n    ldp d8, d9, [sp, #96]\n"
                     @"    ldp x27, x28, [sp, #80]\n    ldp x25, x26, [sp, #64]\n"
                     @"    ldp x23, x24, [sp, #48]\n    ldp x21, x22, [sp, #32]\n"
                     @"    ldp x19, x20, [sp, #16]\n    ldp x29, x30, [sp], #176\n    ret\n"];
    // One element, C[x2][x3]: the k loop's fused chain from +0.0.
    [o appendFormat:@"%@el:\n    madd x4, x2, x13, x19\n    add x5, x20, x3, lsl #%d\n    fmov %@0, %@\n    mov x6, #0\n    cbz x24, %@elst\n",
                               L, sh, S, f64 ? @"xzr" : @"wzr", L];
    [o appendFormat:@"%@elk:\n    ldr %@1, [x4, x6, lsl #%d]\n    ldr %@2, [x5]\n    add x5, x5, x14\n", L, S, sh, S];
    if (!check)
        [o appendFormat:@"    fmadd %@0, %@1, %@2, %@0\n", S, S, S, S];
    else
        [o appendFormat:@"    fmul %@3, %@1, %@2\n    fadd %@0, %@0, %@3\n", S, S, S, S, S, S];
    [o appendFormat:@"    add x6, x6, #1\n    cmp x6, x24\n    b.lo %@elk\n", L];
    [o appendFormat:@"%@elst:\n    madd x7, x2, x27, x21\n    str %@0, [x7, x3, lsl #%d]\n    ret\n", L, S, sh];
    return o;
}

// The skinny product's kernels (#927): ParSkinny's outputs for m <= 8 rows
// of x and a row-contiguous weight of f32, bf16 or f16 (`t` 0, 1, 2). The
// port's neonSkinnyKernel (selfhost/codegen/Arm64.xc) says the interface;
// the text is the same.
static int xtSkGp(unsigned i) {
    if (i == 0) return 4;
    if (i == 1) return 9;
    if (i < 4) return (int)(i + 9);
    if (i < 7) return (int)(i + 11);
    if (i < 17) return (int)(i + 12);
    return 30;
}

static void xtSkWiden(NSMutableString *o, unsigned t, int d, int s, BOOL hi) {
    if (t == 1)
        [o appendFormat:@"    shll%s v%d.4s, v%d.%s, #16\n", hi ? "2" : "", d, s, hi ? "8h" : "4h"];
    else
        [o appendFormat:@"    fcvtl%s v%d.4s, v%d.%s\n", hi ? "2" : "", d, s, hi ? "8h" : "4h"];
}

static void xtSkParams(NSMutableString *o) {
    [o appendString:@"    ldp x1, x2, [x0]\n    ldr x3, [x0, #16]\n    ldp x5, x6, [x0, #32]\n    ldp x7, x8, [x0, #48]\n    mov x10, #0\n"];
}

static void xtSkRowsMath(NSMutableString *o, unsigned t, unsigned m, unsigned k, BOOL tail) {
    for (unsigned i = 0; i < m; i++)
        [o appendFormat:@"    ldr s%d, [x%d], #4\n    dup v%d.4s, v%d.s[0]\n", (int)(28 + i), xtSkGp(16 + i), (int)(28 + i), (int)(28 + i)];
    for (unsigned g = 0; g < 4; g++) {
        int src = (int)(4 * g + (tail ? 0 : k % 4));
        int wf = src;
        if (t != 0) {
            wf = (int)(28 + m);
            xtSkWiden(o, t, wf, src, !tail && k >= 4);
        }
        for (unsigned i = 0; i < m; i++) {
            int a = (int)(16 + i * 4 + g);
            int pr = (int)(29 + m);
            [o appendFormat:@"    fmul v%d.4s, v%d.4s, v%d.4s\n    fadd v%d.4s, v%d.4s, v%d.4s\n",
                            pr, (int)(28 + i), wf, a, a, pr];
        }
    }
}

static void xtSkRows(NSMutableString *o, unsigned t, unsigned m, const char *L, const char *name) {
    unsigned ks = t == 0 ? 4 : 8;
    const char *a = t == 0 ? "4s" : "8h";
    const char *b = t == 0 ? "2d" : "4s";
    xtSkParams(o);
    [o appendFormat:@"    lsl x13, x6, #2\n%sb:\n    sub x0, x5, x10\n    cmp x0, #16\n    b.lo %sd\n", L, L];
    [o appendFormat:@"    madd x%d, x10, x7, x2\n", xtSkGp(0)];
    for (unsigned r = 1; r < 16; r++)
        [o appendFormat:@"    add x%d, x%d, x7\n", xtSkGp(r), xtSkGp(r - 1)];
    [o appendFormat:@"    mov x%d, x1\n", xtSkGp(16)];
    if (m > 1)
        [o appendFormat:@"    add x%d, x%d, x13\n", xtSkGp(17), xtSkGp(16)];
    for (unsigned v = 0; v < m * 4; v++)
        [o appendFormat:@"    eor v%d.16b, v%d.16b, v%d.16b\n", (int)(16 + v), (int)(16 + v), (int)(16 + v)];
    [o appendFormat:@"    mov x14, x6\n%sk:\n    cmp x14, #%d\n    b.lo %st\n", L, (int)ks, L];
    for (unsigned r = 0; r < 16; r++)
        [o appendFormat:@"    ldr q%d, [x%d], #16\n", (int)r, xtSkGp(r)];
    for (unsigned g = 0; g < 4; g++) {
        int r0 = (int)(4 * g);
        [o appendFormat:@"    trn1 v24.%s, v%d.%s, v%d.%s\n    trn2 v25.%s, v%d.%s, v%d.%s\n", a, r0, a, r0 + 1, a, a, r0, a, r0 + 1, a];
        [o appendFormat:@"    trn1 v26.%s, v%d.%s, v%d.%s\n    trn2 v27.%s, v%d.%s, v%d.%s\n", a, r0 + 2, a, r0 + 3, a, a, r0 + 2, a, r0 + 3, a];
        [o appendFormat:@"    trn1 v%d.%s, v24.%s, v26.%s\n    trn1 v%d.%s, v25.%s, v27.%s\n", r0, b, b, b, r0 + 1, b, b, b];
        [o appendFormat:@"    trn2 v%d.%s, v24.%s, v26.%s\n    trn2 v%d.%s, v25.%s, v27.%s\n", r0 + 2, b, b, b, r0 + 3, b, b, b];
    }
    for (unsigned k = 0; k < ks; k++)
        xtSkRowsMath(o, t, m, k, NO);
    [o appendFormat:@"    sub x14, x14, #%d\n    b %sk\n%st:\n    cbz x14, %ss\n", (int)ks, L, L, L];
    for (unsigned g = 0; g < 4; g++) {
        int r0 = (int)(4 * g);
        for (unsigned r = 0; r < 4; r++)
            [o appendFormat:@"    ldr %s%d, [x%d], #%d\n", t == 0 ? "s" : "h", r0 + (int)r,
                            xtSkGp(4 * g + r), t == 0 ? 4 : 2];
        [o appendFormat:@"    zip1 v24.%s, v%d.%s, v%d.%s\n    zip1 v25.%s, v%d.%s, v%d.%s\n", a, r0, a, r0 + 1, a, a, r0 + 2, a, r0 + 3, a];
        [o appendFormat:@"    zip1 v%d.%s, v24.%s, v25.%s\n", r0, b, b, b];
    }
    xtSkRowsMath(o, t, m, 0, YES);
    [o appendFormat:@"    sub x14, x14, #1\n    b %st\n%ss:\n    add x0, x3, x10, lsl #2\n", L, L];
    for (unsigned i = 0; i < m; i++) {
        for (unsigned g = 0; g < 4; g++)
            [o appendFormat:@"    str q%d, [x0, #%d]\n", (int)(16 + i * 4 + g), (int)(16 * g)];
        if (i + 1 < m)
            [o appendString:@"    add x0, x0, x8\n"];
    }
    [o appendFormat:@"    add x10, x10, #16\n    b %sb\n%sd:\n    mov x0, x10\n    b Lnsk%s_ret\n", L, L, name];
}

static void xtSkLanesMath(NSMutableString *o, unsigned bo, unsigned av, unsigned kv, unsigned e) {
    for (unsigned j = 0; j < bo; j++)
        for (unsigned a = 0; a < av; a++) {
            int s = (int)(16 + j * av + a);
            [o appendFormat:@"    fmul v8.4s, v%d.4s, v%d.s[%d]\n    fadd v%d.4s, v%d.4s, v8.4s\n",
                            (int)(24 + kv * av + a), (int)j, (int)e, s, s];
        }
}

static void xtSkLanes(NSMutableString *o, unsigned t, unsigned m, const char *L, const char *name) {
    unsigned av = m <= 4 ? 1 : 2;
    unsigned bo = av == 1 ? 8 : 4;
    int xp = xtSkGp(bo);
    xtSkParams(o);
    [o appendFormat:@"%sb:\n    sub x0, x5, x10\n    cmp x0, #%d\n    b.lo %sd\n", L, (int)bo, L];
    [o appendFormat:@"    madd x%d, x10, x7, x2\n", xtSkGp(0)];
    for (unsigned j = 1; j < bo; j++)
        [o appendFormat:@"    add x%d, x%d, x7\n", xtSkGp(j), xtSkGp(j - 1)];
    [o appendFormat:@"    mov x%d, x1\n", xp];
    for (unsigned v = 0; v < bo * av; v++)
        [o appendFormat:@"    eor v%d.16b, v%d.16b, v%d.16b\n", (int)(16 + v), (int)(16 + v), (int)(16 + v)];
    [o appendFormat:@"    mov x14, x6\n%sk:\n    cmp x14, #4\n    b.lo %st\n", L, L];
    for (unsigned k = 0; k < 4; k++) {
        if (av == 1)
            [o appendFormat:@"    ldr q%d, [x%d], #16\n", (int)(24 + k), xp];
        else
            [o appendFormat:@"    ldp q%d, q%d, [x%d], #32\n", (int)(24 + k * 2), (int)(25 + k * 2), xp];
    }
    for (unsigned j = 0; j < bo; j++)
        [o appendFormat:@"    ldr %s%d, [x%d], #%d\n", t == 0 ? "q" : "d", (int)j, xtSkGp(j), t == 0 ? 16 : 8];
    if (t != 0)
        for (unsigned j = 0; j < bo; j++)
            xtSkWiden(o, t, (int)j, (int)j, NO);
    for (unsigned k = 0; k < 4; k++)
        xtSkLanesMath(o, bo, av, k, k);
    [o appendFormat:@"    sub x14, x14, #4\n    b %sk\n%st:\n    cbz x14, %ss\n", L, L, L];
    if (av == 1)
        [o appendFormat:@"    ldr q24, [x%d], #16\n", xp];
    else
        [o appendFormat:@"    ldp q24, q25, [x%d], #32\n", xp];
    for (unsigned j = 0; j < bo; j++) {
        if (t == 0)
            [o appendFormat:@"    ldr s%d, [x%d], #4\n", (int)j, xtSkGp(j)];
        else {
            [o appendFormat:@"    ldr h%d, [x%d], #2\n", (int)j, xtSkGp(j)];
            xtSkWiden(o, t, (int)j, (int)j, NO);
        }
    }
    xtSkLanesMath(o, bo, av, 0, 0);
    [o appendFormat:@"    sub x14, x14, #1\n    b %st\n%ss:\n    add x0, x3, x10, lsl #2\n", L, L];
    for (unsigned q = 0; q < bo / 4; q++)
        for (unsigned a = 0; a < av; a++) {
            int s0 = (int)(16 + 4 * q * av + a);
            int sv = (int)av;
            int d = (int)(av == 1 ? 4 * q : 4 * a);
            [o appendFormat:@"    trn1 v24.4s, v%d.4s, v%d.4s\n    trn2 v25.4s, v%d.4s, v%d.4s\n", s0, s0 + sv, s0, s0 + sv];
            [o appendFormat:@"    trn1 v26.4s, v%d.4s, v%d.4s\n    trn2 v27.4s, v%d.4s, v%d.4s\n", s0 + 2 * sv, s0 + 3 * sv, s0 + 2 * sv, s0 + 3 * sv];
            [o appendFormat:@"    trn1 v%d.2d, v24.2d, v26.2d\n    trn1 v%d.2d, v25.2d, v27.2d\n", d, d + 1];
            [o appendFormat:@"    trn2 v%d.2d, v24.2d, v26.2d\n    trn2 v%d.2d, v25.2d, v27.2d\n", d + 2, d + 3];
        }
    for (unsigned i = 0; i < m; i++) {
        for (unsigned q = 0; q < bo / 4; q++)
            [o appendFormat:@"    str q%d, [x0, #%d]\n", (int)(av == 1 ? 4 * q + i : i), (int)(16 * q)];
        if (i + 1 < m)
            [o appendString:@"    add x0, x0, x8\n"];
    }
    [o appendFormat:@"    add x10, x10, #%d\n    b %sb\n%sd:\n    mov x0, x10\n    b Lnsk%s_ret\n", (int)bo, L, L, name];
}

static NSString *xtArm64NeonSkinnyKernel(unsigned t) {
    const char *name = t == 0 ? "f32" : (t == 1 ? "bf16" : "f16");
    NSMutableString *o = [NSMutableString string];
    [o appendFormat:@"\n// NEON skinny kernel (%s)\n    .p2align 2\n___xt_neon_skinny_%s:\n", name, name];
    [o appendString:@"    stp x29, x30, [sp, #-160]!\n    mov x29, sp\n"
                     @"    stp x19, x20, [sp, #16]\n    stp x21, x22, [sp, #32]\n"
                     @"    stp x23, x24, [sp, #48]\n    stp x25, x26, [sp, #64]\n"
                     @"    stp x27, x28, [sp, #80]\n    stp d8, d9, [sp, #96]\n"
                     @"    stp d10, d11, [sp, #112]\n    stp d12, d13, [sp, #128]\n"
                     @"    stp d14, d15, [sp, #144]\n    ldr x9, [x0, #24]\n"];
    for (unsigned m = 1; m <= 8; m++)
        [o appendFormat:@"    cmp x9, #%d\n    b.eq Lnsk%s_m%d\n", (int)m, name, (int)m];
    [o appendFormat:@"    mov x0, #0\n    b Lnsk%s_ret\n", name];
    for (unsigned m = 1; m <= 8; m++) {
        char L[32];
        snprintf(L, sizeof L, "Lnsk%s_%d", name, (int)m);
        [o appendFormat:@"    .p2align 4\nLnsk%s_m%d:\n", name, (int)m];
        if (m <= 2)
            xtSkRows(o, t, m, L, name);
        else
            xtSkLanes(o, t, m, L, name);
    }
    [o appendFormat:@"Lnsk%s_ret:\n", name];
    [o appendString:@"    ldp x19, x20, [sp, #16]\n    ldp x21, x22, [sp, #32]\n"
                     @"    ldp x23, x24, [sp, #48]\n    ldp x25, x26, [sp, #64]\n"
                     @"    ldp x27, x28, [sp, #80]\n    ldp d8, d9, [sp, #96]\n"
                     @"    ldp d10, d11, [sp, #112]\n    ldp d12, d13, [sp, #128]\n"
                     @"    ldp d14, d15, [sp, #144]\n    ldp x29, x30, [sp], #160\n    ret\n"];
    return o;
}

// The skinny product's kernel for a column-contiguous f32 weight (#927). The
// port's neonSkinnyColKernel says the interface; the text is the same.
static void xtSkCols(NSMutableString *o, unsigned m, const char *L) {
    unsigned vv = m <= 2 ? 8 : (m <= 6 ? 4 : 2);
    int wb = (int)(m * vv), bc = wb + (int)vv, pr = bc + 1, vx = pr + 1, run = (int)(vv * 4);
    xtSkParams(o);
    [o appendFormat:@"    mov x15, #0\n%skb:\n    sub x16, x6, x15\n    cmp x16, #8\n    b.ls %skc\n    mov x16, #8\n%skc:\n    mov x10, #0\n", L, L, L];
    [o appendFormat:@"%sb:\n    sub x0, x5, x10\n    cmp x0, #%d\n    b.lo %sbe\n    madd x11, x15, x7, x2\n    add x11, x11, x10, lsl #2\n", L, run, L];
    if (m <= 2)
        [o appendString:@"    add x12, x1, x15, lsl #2\n"];
    else
        [o appendFormat:@"    add x12, x1, x15, lsl #%d\n", m <= 4 ? 4 : 5];
    if (m == 2)
        [o appendString:@"    add x13, x12, x6, lsl #2\n"];
    [o appendFormat:@"    add x0, x3, x10, lsl #2\n    cbnz x15, %sl\n", L];
    for (unsigned v = 0; v < m * vv; v++)
        [o appendFormat:@"    eor v%d.16b, v%d.16b, v%d.16b\n", (int)v, (int)v, (int)v];
    [o appendFormat:@"    b %sz\n%sl:\n", L, L];
    for (unsigned i = 0; i < m; i++) {
        for (unsigned v = 0; v < vv; v++)
            [o appendFormat:@"    ldr q%d, [x0, #%d]\n", (int)(i * vv + v), (int)(16 * v)];
        if (i + 1 < m)
            [o appendString:@"    add x0, x0, x8\n"];
    }
    [o appendFormat:@"%sz:\n    mov x14, x16\n%sk:\n    cbz x14, %ss\n", L, L, L];
    for (unsigned v = 0; v < vv; v++) {
        if (v == 0)
            [o appendFormat:@"    ldr q%d, [x11]\n", wb];
        else
            [o appendFormat:@"    ldr q%d, [x11, #%d]\n", wb + (int)v, (int)(16 * v)];
    }
    [o appendString:@"    add x11, x11, x7\n"];
    if (m > 4)
        [o appendFormat:@"    ldp q%d, q%d, [x12], #32\n", vx, vx + 1];
    else if (m > 2)
        [o appendFormat:@"    ldr q%d, [x12], #16\n", vx];
    for (unsigned i = 0; i < m; i++) {
        if (m <= 2)
            [o appendFormat:@"    ldr s%d, [x%d], #4\n    dup v%d.4s, v%d.s[0]\n", bc, i == 0 ? 12 : 13, bc, bc];
        else
            [o appendFormat:@"    dup v%d.4s, v%d.s[%d]\n", bc, vx + (int)(i / 4), (int)(i % 4)];
        for (unsigned v = 0; v < vv; v++) {
            int a = (int)(i * vv + v);
            [o appendFormat:@"    fmul v%d.4s, v%d.4s, v%d.4s\n    fadd v%d.4s, v%d.4s, v%d.4s\n", pr, bc, wb + (int)v, a, a, pr];
        }
    }
    [o appendFormat:@"    sub x14, x14, #1\n    b %sk\n%ss:\n    add x0, x3, x10, lsl #2\n", L, L];
    for (unsigned i = 0; i < m; i++) {
        for (unsigned v = 0; v < vv; v++)
            [o appendFormat:@"    str q%d, [x0, #%d]\n", (int)(i * vv + v), (int)(16 * v)];
        if (i + 1 < m)
            [o appendString:@"    add x0, x0, x8\n"];
    }
    [o appendFormat:@"    add x10, x10, #%d\n    b %sb\n%sbe:\n    add x15, x15, x16\n    cmp x15, x6\n    b.lo %skb\n    mov x0, x10\n    b Lnskc_ret\n", run, L, L, L];
}

static NSString *xtArm64NeonSkinnyColKernel(void) {
    NSMutableString *o = [NSMutableString string];
    [o appendString:@"\n// NEON skinny kernel (column-contiguous f32)\n    .p2align 2\n___xt_neon_skinnyc_f32:\n"];
    [o appendString:@"    stp x29, x30, [sp, #-80]!\n    mov x29, sp\n"
                     @"    stp d8, d9, [sp, #16]\n    stp d10, d11, [sp, #32]\n"
                     @"    stp d12, d13, [sp, #48]\n    stp d14, d15, [sp, #64]\n    ldr x9, [x0, #24]\n"];
    for (unsigned m = 1; m <= 8; m++)
        [o appendFormat:@"    cmp x9, #%d\n    b.eq Lnskc_m%d\n", (int)m, (int)m];
    [o appendString:@"    mov x0, #0\n    b Lnskc_ret\n"];
    for (unsigned m = 1; m <= 8; m++) {
        char L[32];
        snprintf(L, sizeof L, "Lnskc_%d", (int)m);
        [o appendFormat:@"    .p2align 4\nLnskc_m%d:\n", (int)m];
        xtSkCols(o, m, L);
    }
    [o appendString:@"Lnskc_ret:\n    ldp d8, d9, [sp, #16]\n    ldp d10, d11, [sp, #32]\n"
                     @"    ldp d12, d13, [sp, #48]\n    ldp d14, d15, [sp, #64]\n    ldp x29, x30, [sp], #80\n    ret\n"];
    return o;
}

// The skinny product's speed order (#2188): ParSkinny's 64 lanes for m rows
// of x and a row-contiguous weight of f32, bf16 or f16 (`t` 0, 1, 2). The
// port's neonLanesKernel (selfhost/codegen/Arm64.xc) says the interface; the
// text is the same.
static void xtLnWeight(NSMutableString *o, unsigned t, const char *adv) {
    if (t == 0)
        [o appendFormat:@"    ldp q4, q5, [x13]\n    ldp q6, q7, [x13, #32]\n    add x13, x13, #%s\n", adv];
    else {
        [o appendFormat:@"    ldp q0, q1, [x13], #%s\n", adv];
        xtSkWiden(o, t, 4, 0, NO);
        xtSkWiden(o, t, 5, 0, YES);
        xtSkWiden(o, t, 6, 1, NO);
        xtSkWiden(o, t, 7, 1, YES);
    }
}

static void xtLnRowMath(NSMutableString *o, int p, int a) {
    [o appendFormat:@"    ldp q0, q1, [x%d]\n    ldp q2, q3, [x%d, #32]\n    add x%d, x%d, #256\n", p, p, p, p];
    for (int i = 0; i < 4; i++)
        [o appendFormat:@"    fmul v%d.4s, v%d.4s, v%d.4s\n", i, i, i + 4];
    for (int i = 0; i < 4; i++)
        [o appendFormat:@"    fadd v%d.4s, v%d.4s, v%d.4s\n", a + i, a + i, i];
}

static void xtLnTail(NSMutableString *o, unsigned t, const char *L, const char *lab) {
    [o appendFormat:@"%s%s:\n    ldr s0, [x12], #4\n", L, lab];
    if (t == 0)
        [o appendString:@"    ldr s1, [x13], #4\n"];
    else {
        [o appendString:@"    ldr h1, [x13], #2\n"];
        xtSkWiden(o, t, 1, 1, NO);
    }
    [o appendFormat:@"    ldr s2, [x19]\n    fmul s0, s0, s1\n    fadd s2, s2, s0\n    str s2, [x19], #4\n    subs x14, x14, #1\n    b.ne %s%s\n", L, lab];
}

static NSString *xtArm64NeonLanesKernel(unsigned t) {
    const char *name = t == 0 ? "f32" : (t == 1 ? "bf16" : "f16");
    char L[32];
    snprintf(L, sizeof L, "Lnln%s_", name);
    int es = t == 0 ? 4 : 2;
    const char *blk = t == 0 ? "256" : "128";
    int wsh = t == 0 ? 8 : 7;
    NSMutableString *o = [NSMutableString string];
    [o appendFormat:@"\n// NEON skinny lanes kernel (%s)\n    .p2align 2\n___xt_neon_lanes_%s:\n", name, name];
    [o appendString:@"    stp x29, x30, [sp, #-48]!\n    stp x19, x20, [sp, #16]\n    stp x21, x22, [sp, #32]\n    mov x29, sp\n"
                     @"    sub sp, sp, #2048\n    sub sp, sp, #2048\n"];
    [o appendString:@"    ldp x1, x2, [x0]\n    ldp x3, x9, [x0, #16]\n    ldp x5, x6, [x0, #32]\n    ldp x7, x8, [x0, #48]\n"];
    [o appendString:@"    lsl x0, x6, #2\n    lsr x4, x6, #6\n    mov x10, #0\n"];
    [o appendFormat:@"%sb:\n    sub x11, x5, x10\n    cmp x11, #4\n    b.lo %sd\n    mov x11, #0\n", L, L];
    [o appendFormat:@"%sg:\n    sub x14, x9, x11\n    cmp x14, #4\n    b.lo %sr\n    mov x15, sp\n    madd x16, x10, x7, x2\n    mov x17, #0\n", L, L];
    [o appendFormat:@"%sgq:\n    madd x22, x11, x0, x1\n", L];
    for (unsigned p = 0; p < 4; p++) {
        [o appendFormat:@"    add x12, x22, #%d\n    add x19, x12, x0\n    add x20, x19, x0\n    add x21, x20, x0\n", (int)(64 * p)];
        [o appendFormat:@"    add x13, x16, #%d\n", (int)(16 * p) * es];
        for (unsigned v = 16; v < 32; v++)
            [o appendFormat:@"    eor v%d.16b, v%d.16b, v%d.16b\n", (int)v, (int)v, (int)v];
        [o appendFormat:@"    mov x14, x4\n    cbz x14, %sq%de\n%sq%dk:\n", L, (int)p, L, (int)p];
        xtLnWeight(o, t, blk);
        xtLnRowMath(o, 12, 16);
        xtLnRowMath(o, 19, 20);
        xtLnRowMath(o, 20, 24);
        xtLnRowMath(o, 21, 28);
        [o appendFormat:@"    subs x14, x14, #1\n    b.ne %sq%dk\n%sq%de:\n", L, (int)p, L, (int)p];
        for (unsigned r = 0; r < 4; r++) {
            int off = (int)(256 * r + 64 * p);
            int a = (int)(16 + 4 * r);
            [o appendFormat:@"    stp q%d, q%d, [x15, #%d]\n    stp q%d, q%d, [x15, #%d]\n", a, a + 1, off, a + 2, a + 3, off + 32];
        }
    }
    [o appendFormat:@"    and x14, x6, #63\n    cbz x14, %sgt\n    add x20, x22, x4, lsl #8\n    add x21, x16, x4, lsl #%d\n", L, wsh];
    for (unsigned r = 0; r < 4; r++) {
        [o appendFormat:@"    mov x12, x20\n    mov x13, x21\n    add x19, x15, #%d\n    and x14, x6, #63\n", (int)(256 * r)];
        char lab[16];
        snprintf(lab, sizeof lab, "gt%d", (int)r);
        xtLnTail(o, t, L, lab);
        if (r < 3)
            [o appendString:@"    add x20, x20, x0\n"];
    }
    [o appendFormat:@"%sgt:\n    add x15, x15, #1024\n    add x16, x16, x7\n    add x17, x17, #1\n    cmp x17, #4\n    b.lo %sgq\n", L, L];
    [o appendString:@"    eor v16.16b, v16.16b, v16.16b\n    eor v17.16b, v17.16b, v17.16b\n"
                     @"    eor v18.16b, v18.16b, v18.16b\n    eor v19.16b, v19.16b, v19.16b\n    mov x19, sp\n    mov x14, #16\n"];
    [o appendFormat:@"%sgf:\n", L];
    for (unsigned r = 0; r < 4; r++) {
        int b = (int)(256 * r);
        [o appendFormat:@"    ldr q0, [x19, #%d]\n    ldr q1, [x19, #%d]\n    ldr q2, [x19, #%d]\n    ldr q3, [x19, #%d]\n",
                        b, b + 1024, b + 2048, b + 3072];
        [o appendString:@"    trn1 v4.4s, v0.4s, v1.4s\n    trn2 v5.4s, v0.4s, v1.4s\n    trn1 v6.4s, v2.4s, v3.4s\n    trn2 v7.4s, v2.4s, v3.4s\n"];
        [o appendString:@"    trn1 v0.2d, v4.2d, v6.2d\n    trn1 v1.2d, v5.2d, v7.2d\n    trn2 v2.2d, v4.2d, v6.2d\n    trn2 v3.2d, v5.2d, v7.2d\n"];
        int sv = (int)(16 + r);
        for (int i = 0; i < 4; i++)
            [o appendFormat:@"    fadd v%d.4s, v%d.4s, v%d.4s\n", sv, sv, i];
    }
    [o appendFormat:@"    add x19, x19, #16\n    subs x14, x14, #1\n    b.ne %sgf\n", L];
    [o appendString:@"    madd x19, x11, x8, x3\n    add x19, x19, x10, lsl #2\n    str q16, [x19]\n    add x19, x19, x8\n    str q17, [x19]\n"
                     @"    add x19, x19, x8\n    str q18, [x19]\n    add x19, x19, x8\n    str q19, [x19]\n"];
    [o appendFormat:@"    add x11, x11, #4\n    b %sg\n", L];
    [o appendFormat:@"%sr:\n    cmp x11, x9\n    b.hs %srn\n    mov x15, sp\n    madd x16, x10, x7, x2\n    mov x17, #0\n", L, L];
    [o appendFormat:@"%sq:\n    madd x12, x11, x0, x1\n    mov x13, x16\n", L];
    for (unsigned v = 16; v < 32; v++)
        [o appendFormat:@"    eor v%d.16b, v%d.16b, v%d.16b\n", (int)v, (int)v, (int)v];
    [o appendFormat:@"    mov x14, x4\n    cbz x14, %skt\n%sk:\n", L, L];
    for (unsigned g = 0; g < 4; g++) {
        if (t == 0)
            [o appendString:@"    ldp q4, q5, [x13]\n    ldp q6, q7, [x13, #32]\n    add x13, x13, #64\n"];
        else {
            [o appendString:@"    ldp q0, q1, [x13], #32\n"];
            xtSkWiden(o, t, 4, 0, NO);
            xtSkWiden(o, t, 5, 0, YES);
            xtSkWiden(o, t, 6, 1, NO);
            xtSkWiden(o, t, 7, 1, YES);
        }
        [o appendString:@"    ldp q0, q1, [x12]\n    ldp q2, q3, [x12, #32]\n    add x12, x12, #64\n"];
        for (int i = 0; i < 4; i++)
            [o appendFormat:@"    fmul v%d.4s, v%d.4s, v%d.4s\n", i, i, i + 4];
        for (int i = 0; i < 4; i++) {
            int a = (int)(16 + 4 * g) + i;
            [o appendFormat:@"    fadd v%d.4s, v%d.4s, v%d.4s\n", a, a, i];
        }
    }
    [o appendFormat:@"    subs x14, x14, #1\n    b.ne %sk\n%skt:\n", L, L];
    for (unsigned v = 0; v < 8; v++)
        [o appendFormat:@"    stp q%d, q%d, [x15, #%d]\n", (int)(16 + 2 * v), (int)(17 + 2 * v), (int)(32 * v)];
    [o appendFormat:@"    and x14, x6, #63\n    cbz x14, %sqd\n    mov x19, x15\n", L];
    xtLnTail(o, t, L, "tl");
    [o appendFormat:@"%sqd:\n    add x15, x15, #1024\n    add x16, x16, x7\n    add x17, x17, #1\n    cmp x17, #4\n    b.lo %sq\n", L, L];
    [o appendFormat:@"    eor v16.16b, v16.16b, v16.16b\n    mov x19, sp\n    mov x14, #16\n%sf:\n", L];
    [o appendString:@"    ldr q0, [x19]\n    ldr q1, [x19, #1024]\n    ldr q2, [x19, #2048]\n    ldr q3, [x19, #3072]\n    add x19, x19, #16\n"];
    [o appendString:@"    trn1 v4.4s, v0.4s, v1.4s\n    trn2 v5.4s, v0.4s, v1.4s\n    trn1 v6.4s, v2.4s, v3.4s\n    trn2 v7.4s, v2.4s, v3.4s\n"];
    [o appendString:@"    trn1 v0.2d, v4.2d, v6.2d\n    trn1 v1.2d, v5.2d, v7.2d\n    trn2 v2.2d, v4.2d, v6.2d\n    trn2 v3.2d, v5.2d, v7.2d\n"];
    [o appendString:@"    fadd v16.4s, v16.4s, v0.4s\n    fadd v16.4s, v16.4s, v1.4s\n    fadd v16.4s, v16.4s, v2.4s\n    fadd v16.4s, v16.4s, v3.4s\n"];
    [o appendFormat:@"    subs x14, x14, #1\n    b.ne %sf\n", L];
    [o appendFormat:@"    madd x19, x11, x8, x3\n    add x19, x19, x10, lsl #2\n    str q16, [x19]\n    add x11, x11, #1\n    b %sr\n", L];
    [o appendFormat:@"%srn:\n    add x10, x10, #4\n    b %sb\n%sd:\n    mov x0, x10\n", L, L, L];
    [o appendString:@"    mov sp, x29\n    ldp x21, x22, [sp, #32]\n    ldp x19, x20, [sp, #16]\n    ldp x29, x30, [sp], #48\n    ret\n"];
    return o;
}

// The linear kernel (#2212): ParLinGemmT's block of a weight's rows in the
// SME unit, with an f32, bf16 or f16 weight (`t` 0, 1, 2). The port's
// smeLinKernel (selfhost/codegen/Arm64.xc) says the interface; the text is
// the same.
static const char *const xtSlVl[4] = {"", "x9", "x6", "x7"};

// dst = base + g vector lengths (x9 vl, x6 2vl, x7 3vl)
static void xtSlAddVl(NSMutableString *o, const char *dst, const char *base, int g) {
    if (g == 0)
        [o appendFormat:@"    mov %s, %s\n", dst, base];
    else
        [o appendFormat:@"    add %s, %s, %s\n", dst, base, xtSlVl[g]];
}

// z`s`'s words hold pairs of the weight's elements: the first of each pair,
// widened, into z`d`, the second widened in place.
static void xtSlWiden(NSMutableString *o, unsigned t, int d, int s) {
    if (t == 1)
        [o appendFormat:@"    lsl z%d.s, z%d.s, #16\n    and z%d.s, z%d.s, #0xffff0000\n", d, s, s, s];
    else
        [o appendFormat:@"    fcvt z%d.s, p7/m, z%d.h\n    lsr z%d.s, z%d.s, #16\n    fcvt z%d.s, p7/m, z%d.h\n", d, s, s, s, s, s];
}

// Rows [x8, x8 + vl) of C from tiles za`ta` (columns x11..) and za`tb`
// (the next vl columns, when `tb` >= 0), each row of C under p4 (p5).
static void xtSlStore(NSMutableString *o, const char *lab, int ta, int tb) {
    [o appendFormat:@"    cmp x8, x22\n    b.hs %se\n    sub x14, x22, x8\n    cmp x14, x9\n    csel x14, x14, x9, lo\n"
                    @"    madd x15, x8, x27, x21\n    add x15, x15, x11, lsl #2\n    mov w12, #0\n%s:\n    st1w {za%dh.s[w12, 0]}, p4, [x15]\n",
                    lab, lab, ta];
    if (tb >= 0)
        [o appendFormat:@"    st1w {za%dh.s[w12, 0]}, p5, [x15, x9, lsl #2]\n", tb];
    [o appendFormat:@"    add x15, x15, x27\n    add w12, w12, #1\n    cmp x12, x14\n    b.lo %s\n%se:\n", lab, lab];
}

static NSString *xtArm64SmeLinKernel(unsigned t) {
    const char *name = t == 0 ? "f32" : (t == 1 ? "bf16" : "f16");
    char L[32];
    snprintf(L, sizeof L, "Lsmel%s_", name);
    NSMutableString *o = [NSMutableString string];
    [o appendFormat:@"\n// SME linear kernel (%s)\n    .p2align 2\n___xt_sme_lint_%s:\n", name, name];
    [o appendString:@"    stp x29, x30, [sp, #-160]!\n    mov x29, sp\n    stp x19, x20, [sp, #16]\n    stp x21, x22, [sp, #32]\n"
                     @"    stp x23, x24, [sp, #48]\n    stp x25, x26, [sp, #64]\n    stp x27, x28, [sp, #80]\n    stp d8, d9, [sp, #96]\n"
                     @"    stp d10, d11, [sp, #112]\n    stp d12, d13, [sp, #128]\n    stp d14, d15, [sp, #144]\n"];
    // the selection's kernel SME, else 0
    [o appendFormat:@"    mov x19, x0\n    bl ___xt_mm_select\n    mov w8, w0\n    mov x0, #0\n    cmp w8, #1\n    b.ne %sret\n", L];
    [o appendString:@"    ldp x20, x21, [x19, #8]\n    ldr x28, [x19, #24]\n    ldp x22, x23, [x19, #32]\n    ldp x24, x25, [x19, #48]\n"
                     @"    ldp x26, x27, [x19, #64]\n    ldr x3, [x19, #80]\n    ldr x19, [x19]\n"];
    [o appendFormat:@"    mov x0, #1\n    cbz x22, %sret\n    cbz x23, %sret\n    mov x0, #0\n    cbz x24, %sret\n", L, L, L];
    // x5: the words of a row of the weight read (k, or k's pairs)
    if (t == 0)
        [o appendString:@"    mov x5, x24\n"];
    else
        [o appendFormat:@"    tbnz x24, #0, %sret\n    lsr x5, x24, #1\n", L];
    [o appendFormat:@"    orr x8, x19, x25\n    tst x8, #3\n    b.ne %sret\n", L];
    // the buffer: (x5 + 4vl) rows of 4vl words
    [o appendFormat:@"    rdsvl x8, #1\n    add x8, x8, x5\n    rdsvl x17, #4\n    mul x8, x8, x17\n    cmp x3, x8\n    b.lo %sret\n", L];
    [o appendString:@"    smstart\n    cntw x9\n    add x6, x9, x9\n    add x7, x6, x9\n    mul x1, x9, x17\n    lsr x1, x1, #2\n"
                     @"    add x2, x1, x1\n    add x3, x2, x1\n    mov x10, #0\n"];
    // each block of 4vl rows (x10 the first): p0-p3 its groups' rows
    [o appendFormat:@"%si:\n    whilelt p0.s, x10, x22\n    add x8, x10, x9\n    whilelt p1.s, x8, x22\n    add x8, x10, x6\n"
                    @"    whilelt p2.s, x8, x22\n    add x8, x10, x7\n    whilelt p3.s, x8, x22\n", L];
    // the block's rows into the buffer, transposed: a group of vl rows, 4vl
    // words of each at a time, in the four tiles (x14 the group's first row,
    // x13 its last, which stands in for the rows past it); out again as
    // columns, word x4 + c of the rows to the buffer's row x4 + c
    for (int g = 0; g < 4; g++) {
        xtSlAddVl(o, "x8", "x10", g);
        [o appendFormat:@"    cmp x8, x22\n    b.hs %sg%de\n    add x14, x8, x9\n    cmp x14, x22\n    csel x14, x14, x22, lo\n    sub x14, x14, #1\n"
                        @"    madd x13, x14, x25, x19\n    madd x14, x8, x25, x19\n    mov x4, #0\n", L, g];
        [o appendFormat:@"%st%d:\n    whilelt p4.s, x4, x5\n    add x8, x4, x9\n    whilelt p5.s, x8, x5\n    add x8, x4, x6\n"
                        @"    whilelt p6.s, x8, x5\n    add x8, x4, x7\n    whilelt p7.s, x8, x5\n", L, g];
        [o appendFormat:@"    add x15, x14, x4, lsl #2\n    add x16, x13, x4, lsl #2\n    mov w12, #0\n%sr%d:\n", L, g];
        for (int off = 0; off < 4; off++)
            [o appendFormat:@"    ld1w {za0h.s[w12, %d]}, p4/z, [x15]\n    ld1w {za1h.s[w12, %d]}, p5/z, [x15, x9, lsl #2]\n"
                            @"    ld1w {za2h.s[w12, %d]}, p6/z, [x15, x6, lsl #2]\n    ld1w {za3h.s[w12, %d]}, p7/z, [x15, x7, lsl #2]\n"
                            @"    add x15, x15, x25\n    cmp x15, x16\n    csel x15, x15, x16, ls\n", off, off, off, off];
        [o appendFormat:@"    add w12, w12, #4\n    cmp x12, x9\n    b.lo %sr%d\n    madd x15, x4, x17, x28\n", L, g];
        if (g)
            [o appendFormat:@"    add x15, x15, %s, lsl #2\n", xtSlVl[g]];
        [o appendFormat:@"    mov w12, #0\n%sv%d:\n", L, g];
        for (int off = 0; off < 4; off++)
            [o appendFormat:@"    st1w {za0v.s[w12, %d]}, p%d, [x15]\n    st1w {za1v.s[w12, %d]}, p%d, [x15, x1, lsl #2]\n"
                            @"    st1w {za2v.s[w12, %d]}, p%d, [x15, x2, lsl #2]\n    st1w {za3v.s[w12, %d]}, p%d, [x15, x3, lsl #2]\n"
                            @"    add x15, x15, x17\n", off, g, off, g, off, g, off, g];
        [o appendFormat:@"    add w12, w12, #4\n    cmp x12, x9\n    b.lo %sv%d\n    add x4, x4, x9, lsl #2\n    cmp x4, x5\n    b.lo %st%d\n%sg%de:\n",
                        L, g, L, g, L, g];
    }
    if (t == 2)
        [o appendString:@"    ptrue p7.s\n"];
    // C's columns (x11 the first): 2vl at a time, two tiles by two for each
    // half of the block's rows, while more than vl are left; then four
    // tiles by one
    [o appendFormat:@"    mov x11, #0\n%sj:\n    sub x8, x23, x11\n    cmp x8, x9\n    b.ls %sq\n    whilelt p4.s, x11, x23\n"
                    @"    add x8, x11, x9\n    whilelt p5.s, x8, x23\n", L, L];
    for (int hh = 0; hh < 2; hh++) {
        int pa = 2 * hh, pb = 2 * hh + 1;
        if (hh)
            [o appendFormat:@"    add x8, x10, x6\n    cmp x8, x22\n    b.hs %sh1e\n", L];
        [o appendString:hh ? @"    zero {za}\n    add x15, x28, x6, lsl #2\n" : @"    zero {za}\n    mov x15, x28\n"];
        [o appendFormat:@"    add x16, x20, x11, lsl #2\n    mov x4, x5\n%sk2%d:\n", L, hh];
        [o appendFormat:@"    ld1w {z0.s}, p%d/z, [x15]\n    ld1w {z1.s}, p%d/z, [x15, x9, lsl #2]\n    ld1w {z2.s}, p4/z, [x16]\n"
                        @"    ld1w {z3.s}, p5/z, [x16, x9, lsl #2]\n    add x16, x16, x26\n", pa, pb];
        int src[2][4] = {{0, 1, 2, 3}, {0, 1, 4, 5}};
        int ns = 1;
        if (t) {
            [o appendString:@"    ld1w {z4.s}, p4/z, [x16]\n    ld1w {z5.s}, p5/z, [x16, x9, lsl #2]\n    add x16, x16, x26\n"];
            xtSlWiden(o, t, 8, 0);
            xtSlWiden(o, t, 9, 1);
            src[0][0] = 8;
            src[0][1] = 9;
            ns = 2;
        }
        for (int s = 0; s < ns; s++)
            [o appendFormat:@"    fmopa za0.s, p%d/m, p4/m, z%d.s, z%d.s\n    fmopa za1.s, p%d/m, p4/m, z%d.s, z%d.s\n"
                            @"    fmopa za2.s, p%d/m, p5/m, z%d.s, z%d.s\n    fmopa za3.s, p%d/m, p5/m, z%d.s, z%d.s\n",
                            pa, src[s][0], src[s][2], pb, src[s][1], src[s][2], pa, src[s][0], src[s][3], pb, src[s][1], src[s][3]];
        [o appendFormat:@"    add x15, x15, x17\n    subs x4, x4, #1\n    b.ne %sk2%d\n", L, hh];
        char lab[40];
        xtSlAddVl(o, "x8", "x10", pa);
        snprintf(lab, sizeof lab, "%ss%d", L, pa);
        xtSlStore(o, lab, 0, 2);
        xtSlAddVl(o, "x8", "x10", pb);
        snprintf(lab, sizeof lab, "%ss%d", L, pb);
        xtSlStore(o, lab, 1, 3);
    }
    [o appendFormat:@"%sh1e:\n    add x11, x11, x6\n    b %sjn\n", L, L];
    [o appendFormat:@"%sq:\n    whilelt p4.s, x11, x23\n    zero {za}\n    mov x15, x28\n    add x16, x20, x11, lsl #2\n    mov x4, x5\n%sk4:\n", L, L];
    [o appendString:@"    ld1w {z0.s}, p0/z, [x15]\n    ld1w {z1.s}, p1/z, [x15, x9, lsl #2]\n    ld1w {z2.s}, p2/z, [x15, x6, lsl #2]\n"
                     @"    ld1w {z3.s}, p3/z, [x15, x7, lsl #2]\n    ld1w {z4.s}, p4/z, [x16]\n    add x16, x16, x26\n"];
    int qa[2] = {0, 8}, qb[2] = {4, 5};
    int nq = 1;
    if (t) {
        [o appendString:@"    ld1w {z5.s}, p4/z, [x16]\n    add x16, x16, x26\n"];
        for (int i = 0; i < 4; i++)
            xtSlWiden(o, t, 8 + i, i);
        qa[0] = 8;
        qa[1] = 0;
        nq = 2;
    }
    for (int s = 0; s < nq; s++)
        for (int i = 0; i < 4; i++)
            [o appendFormat:@"    fmopa za%d.s, p%d/m, p4/m, z%d.s, z%d.s\n", i, i, qa[s] + i, qb[s]];
    [o appendFormat:@"    add x15, x15, x17\n    subs x4, x4, #1\n    b.ne %sk4\n", L];
    for (int g = 0; g < 4; g++) {
        char lab[40];
        xtSlAddVl(o, "x8", "x10", g);
        snprintf(lab, sizeof lab, "%sq%d", L, g);
        xtSlStore(o, lab, g, -1);
    }
    [o appendFormat:@"    add x11, x11, x9\n%sjn:\n    cmp x11, x23\n    b.lo %sj\n    add x10, x10, x9, lsl #2\n    cmp x10, x22\n    b.lo %si\n", L, L, L];
    [o appendFormat:@"    smstop\n    mov x0, #1\n%sret:\n", L];
    [o appendString:@"    ldp d14, d15, [sp, #144]\n    ldp d12, d13, [sp, #128]\n    ldp d10, d11, [sp, #112]\n    ldp d8, d9, [sp, #96]\n"
                     @"    ldp x27, x28, [sp, #80]\n    ldp x25, x26, [sp, #64]\n    ldp x23, x24, [sp, #48]\n    ldp x21, x22, [sp, #32]\n"
                     @"    ldp x19, x20, [sp, #16]\n    ldp x29, x30, [sp], #160\n    ret\n"];
    return o;
}

// The integer SME matrix kernel (idiom-matmul, u32 and i32 nests):
//
//   bool __xt_sme_gemm_<u32|i32>(T* A, T* B, T* C, u64 M | N << 32,
//                                u32 K, u32 lda, u32 ldb, u32 ldc)
//
// SME has no 32-bit integer outer product, only 8-bit (four to a word,
// FEAT_SME) and 16-bit (two to a word, FEAT_SME2) inputs into 32-bit
// tiles. So the kernel first scans A and B for their largest (and, signed,
// smallest) value: when every value fits a byte, A and B are packed four
// to a word and multiplied with UMOPA/SMOPA; when every value fits a half
// and the CPU has SME2, two to a word; otherwise it returns 0 and the loop
// runs. The 32-bit tile wraps exactly as the loop's u32 arithmetic does,
// whatever K, so the result is the loop's bit for bit and no accumulator
// test is needed. The same checks and the same shape as the float kernel
// (overlap, 32-bit indices, the transposed panel of A); B is packed once
// into the scratch buffer, kq-major, and read with plain loads.
static NSString *xtArm64SmeIntLoads(NSString *p) {
    // The packed words of one row of A, 4 (b) or 2 (h) elements to a word,
    // from k0 (x8): the loads zero-fill past K, uzp1 keeps the low bytes.
    if ([p isEqualToString:@"b"])
        return @"    whilelt p6.s, x8, x24\n    ld1w {z0.s}, p6/z, [x15]\n"
                "    add x16, x8, x9\n    whilelt p6.s, x16, x24\n    ld1w {z1.s}, p6/z, [x15, x9, lsl #2]\n"
                "    add x11, x15, x9, lsl #3\n    add x16, x16, x9\n    whilelt p6.s, x16, x24\n    ld1w {z2.s}, p6/z, [x11]\n"
                "    add x16, x16, x9\n    whilelt p6.s, x16, x24\n    ld1w {z3.s}, p6/z, [x11, x9, lsl #2]\n"
                "    uzp1 z0.h, z0.h, z1.h\n    uzp1 z1.h, z2.h, z3.h\n    uzp1 z0.b, z0.b, z1.b\n";
    return @"    whilelt p6.s, x8, x24\n    ld1w {z0.s}, p6/z, [x15]\n"
            "    add x16, x8, x9\n    whilelt p6.s, x16, x24\n    ld1w {z1.s}, p6/z, [x15, x9, lsl #2]\n"
            "    uzp1 z0.h, z0.h, z1.h\n";
}

static NSString *xtArm64SmeIntMainLoop(NSString *L, NSString *p, NSString *MOPA) {
    int sh = [p isEqualToString:@"b"] ? 2 : 1;
    NSMutableString *o = [NSMutableString string];
    [o appendFormat:@"%@main%@:\n    rdsvl x17, #2\n    mov x10, #0\n", L, p];
    // Row predicates at the element width of the outer product: 4 (2) bits
    // per row of the 32-bit tile; ld1w and st1w read the first of each group.
    [o appendFormat:@"%@i%@:\n    lsl x8, x10, #%d\n    lsl x14, x22, #%d\n    whilelt p0.%@, x8, x14\n    add x8, x8, x9, lsl #%d\n    whilelt p3.%@, x8, x14\n    mov x12, #0\n",
                    L, p, sh, sh, p, sh, p];
    [o appendFormat:@"%@t%@:\n    cmp x12, x26\n    b.hs %@td%@\n    whilelt p2.s, x12, x26\n    zero {za2.s, za3.s}\n", L, p, L, p];
    [o appendString:@"    sub x14, x22, x10\n    cmp x14, x9\n    csel x14, x14, x9, lo\n"];
    [o appendFormat:@"    lsl x8, x12, #%d\n    madd x15, x10, x25, x8\n    add x15, x19, x15, lsl #2\n    mov w13, #0\n", sh];
    [o appendFormat:@"%@a%@:\n", L, p];
    [o appendString:xtArm64SmeIntLoads(p)];
    [o appendString:@"    mova za2h.s[w13, 0], p2/m, z0.s\n"];
    [o appendFormat:@"    add x15, x15, x25, lsl #2\n    add w13, w13, #1\n    cmp x13, x14\n    b.lo %@a%@\n", L, p];
    [o appendFormat:@"    add x11, x10, x9\n    cmp x11, x22\n    b.hs %@tc0%@\n", L, p];
    [o appendString:@"    sub x14, x22, x11\n    cmp x14, x9\n    csel x14, x14, x9, lo\n"];
    [o appendString:@"    madd x15, x11, x25, x8\n    add x15, x19, x15, lsl #2\n    mov w13, #0\n"];
    [o appendFormat:@"%@a2%@:\n", L, p];
    [o appendString:xtArm64SmeIntLoads(p)];
    [o appendString:@"    mova za3h.s[w13, 0], p2/m, z0.s\n"];
    [o appendFormat:@"    add x15, x15, x25, lsl #2\n    add w13, w13, #1\n    cmp x13, x14\n    b.lo %@a2%@\n", L, p];
    [o appendFormat:@"%@tc0%@:\n    sub x14, x26, x12\n    cmp x14, x9\n    csel x14, x14, x9, lo\n    madd x15, x12, x17, x28\n    mov w13, #0\n", L, p];
    [o appendFormat:@"%@tc%@:\n    st1w {za2v.s[w13, 0]}, p0, [x15]\n    st1w {za3v.s[w13, 0]}, p3, [x15, x9, lsl #2]\n", L, p];
    [o appendFormat:@"    add x15, x15, x17\n    add w13, w13, #1\n    cmp x13, x14\n    b.lo %@tc%@\n", L, p];
    [o appendFormat:@"    add x12, x12, x9\n    b %@t%@\n", L, p];
    [o appendFormat:@"%@td%@:\n    mov x11, #0\n%@j%@:\n    lsl x8, x11, #%d\n    lsl x14, x23, #%d\n    whilelt p1.%@, x8, x14\n    add x8, x8, x9, lsl #%d\n    whilelt p4.%@, x8, x14\n"
                     "    zero {za0.s, za1.s, za2.s, za3.s}\n", L, p, L, p, sh, sh, p, sh, p];
    [o appendFormat:@"    cbz x26, %@st%@\n    mov x15, x28\n    add x16, x20, x11, lsl #2\n    mov x12, #0\n", L, p];
    [o appendFormat:@"%@kk%@:\n    ld1w {z0.s}, p0/z, [x15]\n    ld1w {z2.s}, p3/z, [x15, x9, lsl #2]\n    ld1w {z1.s}, p1/z, [x16]\n"
                     "    ld1w {z3.s}, p4/z, [x16, x9, lsl #2]\n", L, p];
    [o appendFormat:@"    %@ za0.s, p0/m, p1/m, z0.%@, z1.%@\n    %@ za1.s, p3/m, p1/m, z2.%@, z1.%@\n", MOPA, p, p, MOPA, p, p];
    [o appendFormat:@"    %@ za2.s, p0/m, p4/m, z0.%@, z3.%@\n    %@ za3.s, p3/m, p4/m, z2.%@, z3.%@\n", MOPA, p, p, MOPA, p, p];
    [o appendFormat:@"    add x15, x15, x17\n    add x16, x16, x23, lsl #2\n    add x12, x12, #1\n    cmp x12, x26\n    b.lo %@kk%@\n", L, p];
    [o appendFormat:@"%@st%@:\n    sub x14, x22, x10\n    cmp x14, x9\n    csel x14, x14, x9, lo\n", L, p];
    [o appendString:@"    madd x15, x10, x27, x11\n    add x15, x21, x15, lsl #2\n    mov w13, #0\n"];
    [o appendFormat:@"%@s%@:\n    st1w {za0h.s[w13, 0]}, p1, [x15]\n    st1w {za2h.s[w13, 0]}, p4, [x15, x9, lsl #2]\n", L, p];
    [o appendFormat:@"    add x15, x15, x27, lsl #2\n    add w13, w13, #1\n    cmp x13, x14\n    b.lo %@s%@\n", L, p];
    [o appendFormat:@"    add x8, x10, x9\n    cmp x8, x22\n    b.hs %@jn%@\n", L, p];
    [o appendString:@"    sub x14, x22, x8\n    cmp x14, x9\n    csel x14, x14, x9, lo\n"];
    [o appendString:@"    madd x15, x8, x27, x11\n    add x15, x21, x15, lsl #2\n    mov w13, #0\n"];
    [o appendFormat:@"%@s2%@:\n    st1w {za1h.s[w13, 0]}, p1, [x15]\n    st1w {za3h.s[w13, 0]}, p4, [x15, x9, lsl #2]\n", L, p];
    [o appendFormat:@"    add x15, x15, x27, lsl #2\n    add w13, w13, #1\n    cmp x13, x14\n    b.lo %@s2%@\n", L, p];
    [o appendFormat:@"%@jn%@:\n    add x11, x11, x9, lsl #1\n    cmp x11, x23\n    b.lo %@j%@\n", L, p, L, p];
    [o appendFormat:@"    add x10, x10, x9, lsl #1\n    cmp x10, x22\n    b.lo %@i%@\n    b %@ok\n", L, p, L];
    return o;
}

static NSString *xtArm64SmeIntPackB(NSString *L, NSString *p, BOOL signedK) {
    // Bq[kq][j] = the 4 (2) rows of B at kq, a row to a byte (half); rows past
    // K read as zeros (whilelt against a bound of 0). ldb is in x1.
    NSMutableString *o = [NSMutableString string];
    if ([p isEqualToString:@"b"]) {
        [o appendFormat:@"%@pb%@:\n    lsl x12, x10, #2\n    mul x14, x12, x1\n    add x14, x20, x14, lsl #2\n    add x15, x14, x1, lsl #2\n"
                         "    add x0, x15, x1, lsl #2\n    add x3, x0, x1, lsl #2\n", L, p];
        [o appendString:@"    add x8, x12, #1\n    cmp x8, x24\n    csel x2, x23, xzr, lo\n    add x8, x12, #2\n    cmp x8, x24\n    csel x4, x23, xzr, lo\n"
                         "    add x8, x12, #3\n    cmp x8, x24\n    csel x5, x23, xzr, lo\n    mov x11, #0\n"];
        [o appendFormat:@"%@pb%@j:\n    whilelt p1.s, x11, x23\n    ld1w {z0.s}, p1/z, [x14, x11, lsl #2]\n"
                         "    whilelt p2.s, x11, x2\n    ld1w {z1.s}, p2/z, [x15, x11, lsl #2]\n"
                         "    whilelt p2.s, x11, x4\n    ld1w {z2.s}, p2/z, [x0, x11, lsl #2]\n"
                         "    whilelt p2.s, x11, x5\n    ld1w {z3.s}, p2/z, [x3, x11, lsl #2]\n", L, p];
        if (signedK)
            [o appendString:@"    and z0.s, z0.s, #0xff\n    and z1.s, z1.s, #0xff\n    and z2.s, z2.s, #0xff\n    and z3.s, z3.s, #0xff\n"];
        [o appendString:@"    lsl z1.s, z1.s, #8\n    lsl z2.s, z2.s, #16\n    lsl z3.s, z3.s, #24\n"
                         "    orr z0.d, z0.d, z1.d\n    orr z2.d, z2.d, z3.d\n    orr z0.d, z0.d, z2.d\n"];
    } else {
        [o appendFormat:@"%@pb%@:\n    lsl x12, x10, #1\n    mul x14, x12, x1\n    add x14, x20, x14, lsl #2\n    add x15, x14, x1, lsl #2\n", L, p];
        [o appendString:@"    add x8, x12, #1\n    cmp x8, x24\n    csel x2, x23, xzr, lo\n    mov x11, #0\n"];
        [o appendFormat:@"%@pb%@j:\n    whilelt p1.s, x11, x23\n    ld1w {z0.s}, p1/z, [x14, x11, lsl #2]\n"
                         "    whilelt p2.s, x11, x2\n    ld1w {z1.s}, p2/z, [x15, x11, lsl #2]\n", L, p];
        if (signedK)
            [o appendString:@"    and z0.s, z0.s, #0xffff\n    and z1.s, z1.s, #0xffff\n"];
        [o appendString:@"    lsl z1.s, z1.s, #16\n    orr z0.d, z0.d, z1.d\n"];
    }
    [o appendFormat:@"    st1w {z0.s}, p1, [x16, x11, lsl #2]\n    add x11, x11, x9\n    cmp x11, x23\n    b.lo %@pb%@j\n", L, p];
    [o appendFormat:@"    add x16, x16, x23, lsl #2\n    add x10, x10, #1\n    cmp x10, x26\n    b.lo %@pb%@\n", L, p];
    [o appendString:@"    rdsvl x17, #2\n    madd x20, x17, x26, x28\n"];
    return o;
}

// The sysctl probe of one feature into its state byte: 0 unknown, 1 yes, 2 no.
static NSString *xtArm64SmeProbe(NSString *which) {
    return [NSString stringWithFormat:
        @"    sub sp, sp, #16\n    str wzr, [sp]\n    mov x9, #4\n    str x9, [sp, #8]\n"
         "    adrp x0, ___xt_%@_feat@PAGE\n    add x0, x0, ___xt_%@_feat@PAGEOFF\n"
         "    mov x1, sp\n    add x2, sp, #8\n    mov x3, #0\n    mov x4, #0\n"
         "    bl _sysctlbyname\n    ldr w9, [sp]\n    add sp, sp, #16\n"
         "    cmp w0, #0\n    ccmp w9, #0, #4, eq\n"
         "    mov w9, #2\n    mov w10, #1\n    csel w9, w10, w9, ne\n"
         "    adrp x8, ___xt_%@_state@PAGE\n"
         "    strb w9, [x8, ___xt_%@_state@PAGEOFF]\n", which, which, which, which];
}

// ── The Crypto framework's kernels (#1794) ───────────────────────────────
// On the arm64 rows __xc_crypto_caps(), __xc_aes_ctr(...) and __xc_ghash(...)
// are calls of these (XTIRLowering lowerIntrinsicCall:), and each is emitted
// once in a module that calls it, under a module-private label, as the matrix
// kernels are. The AES and GHASH kernels are AAPCS64 leaves on v0-v7 and
// v16-v31 (nothing callee-saved); no branch or address depends on a key or the
// data, and the vector registers that held either are cleared before they
// return. As the port.

// One sysctl question: its value (an int) nonzero sets bit `bit` of w19.
static NSString *xtArm64CryptoProbe(NSString *which, unsigned bit) {
    return [NSString stringWithFormat:
        @"    sub sp, sp, #16\n    str wzr, [sp]\n    mov x9, #4\n    str x9, [sp, #8]\n"
         "    adrp x0, ___xc_crypto_%@@PAGE\n    add x0, x0, ___xc_crypto_%@@PAGEOFF\n"
         "    mov x1, sp\n    add x2, sp, #8\n    mov x3, #0\n    mov x4, #0\n"
         "    bl _sysctlbyname\n    ldr w9, [sp]\n    add sp, sp, #16\n"
         "    cmp w0, #0\n    ccmp w9, #0, #4, eq\n    cset w9, ne\n"
         "    orr w19, w19, w9, lsl #%u\n", which, which, bit];
}

// caps: bit 0 AES, bit 1 PMULL, bit 2 SHA-256, asked once and kept in
// ___xc_crypto_state (0 not asked yet, else 0x80 | the bits). Apple's rows ask
// sysctlbyname for hw.optional.arm.FEAT_AES, FEAT_PMULL and FEAT_SHA256; arm64
// Linux and Android (`hwcap`) read getauxval(AT_HWCAP) bits 3, 4 and 6. A
// question that fails leaves its bit 0. As the port.
static NSString *xtArm64CryptoCapsKernel(BOOL hwcap) {
    NSMutableString *o = [NSMutableString string];
    [o appendString:@"\n// crypto kernel: caps\n    .p2align 2\n___xc_k_crypto_caps:\n"
                     "    adrp x8, ___xc_crypto_state@PAGE\n    ldrb w0, [x8, ___xc_crypto_state@PAGEOFF]\n"
                     "    cbz w0, Lxccaps_ask\n    and w0, w0, #7\n    ret\nLxccaps_ask:\n"];
    if (hwcap) {
        [o appendString:@"    stp x29, x30, [sp, #-16]!\n    mov x29, sp\n"
                         "    mov x0, #16\n    bl _getauxval\n"
                         "    lsr x9, x0, #3\n    and w10, w9, #3\n"
                         "    lsr x9, x0, #6\n    and w9, w9, #1\n    orr w10, w10, w9, lsl #2\n"
                         "    orr w10, w10, #0x80\n"
                         "    adrp x8, ___xc_crypto_state@PAGE\n    strb w10, [x8, ___xc_crypto_state@PAGEOFF]\n"
                         "    and w0, w10, #7\n    ldp x29, x30, [sp], #16\n    ret\n"];
        return o;
    }
    [o appendString:@"    stp x29, x30, [sp, #-32]!\n    mov x29, sp\n    str x19, [sp, #16]\n    mov w19, #0x80\n"];
    [o appendString:xtArm64CryptoProbe(@"aes", 0)];
    [o appendString:xtArm64CryptoProbe(@"pmull", 1)];
    [o appendString:xtArm64CryptoProbe(@"sha256", 2)];
    [o appendString:@"    adrp x8, ___xc_crypto_state@PAGE\n    strb w19, [x8, ___xc_crypto_state@PAGEOFF]\n"
                     "    and w0, w19, #7\n    ldr x19, [sp, #16]\n    ldp x29, x30, [sp], #32\n    ret\n"];
    return o;
}

static NSString *xtArm64CryptoName(NSString *which, const char *feat) {
    NSMutableString *o = [NSMutableString stringWithFormat:@"___xc_crypto_%@:\n", which];
    for (const char *c = feat; ; c++) {
        [o appendFormat:@"    .byte 0x%02X\n", (unsigned)(unsigned char)*c];
        if (!*c) break;
    }
    return o;
}

// The caps kernel's state byte and, on Apple's rows, its sysctl names.
static NSString *xtArm64CryptoCapsData(BOOL hwcap) {
    NSMutableString *o = [NSMutableString string];
    [o appendString:@"\n    .section __DATA,__data\n___xc_crypto_state:\n    .byte 0x00\n"];
    if (!hwcap) {
        [o appendString:xtArm64CryptoName(@"aes", "hw.optional.arm.FEAT_AES")];
        [o appendString:xtArm64CryptoName(@"pmull", "hw.optional.arm.FEAT_PMULL")];
        [o appendString:xtArm64CryptoName(@"sha256", "hw.optional.arm.FEAT_SHA256")];
    }
    [o appendString:@"    .text\n"];
    return o;
}

// AES rounds on blocks v0..v(nb-1) with the keys v<from>..v<to>: AESE then
// AESMC for each key, block by block (each pair fuses).
static NSString *xtArm64AesRounds(unsigned nb, unsigned from, unsigned to) {
    NSMutableString *o = [NSMutableString string];
    for (unsigned k = from; k <= to; k++)
        for (unsigned b = 0; b < nb; b++)
            [o appendFormat:@"    aese v%u.16b, v%u.16b\n    aesmc v%u.16b, v%u.16b\n", b, k, b, b];
    return o;
}

// Encrypt blocks v0..v(nb-1) under the schedule in v16-v30: 14 rounds from
// v16, 12 from v18, 10 from v20 (w1 the rounds; public, so a branch on it is
// fine). The last two keys are always v29 (AESE without AESMC) and v30 (EOR).
static NSString *xtArm64AesBlocks(unsigned nb, NSString *L) {
    NSMutableString *o = [NSMutableString stringWithFormat:@"    cmp w1, #12\n    b.lo Lxcaes_%@10\n    b.eq Lxcaes_%@12\n", L, L];
    [o appendString:xtArm64AesRounds(nb, 16, 17)];
    [o appendFormat:@"Lxcaes_%@12:\n", L];
    [o appendString:xtArm64AesRounds(nb, 18, 19)];
    [o appendFormat:@"Lxcaes_%@10:\n", L];
    [o appendString:xtArm64AesRounds(nb, 20, 28)];
    for (unsigned b = 0; b < nb; b++)
        [o appendFormat:@"    aese v%u.16b, v29.16b\n", b];
    for (unsigned b = 0; b < nb; b++)
        [o appendFormat:@"    eor v%u.16b, v%u.16b, v30.16b\n", b, b];
    return o;
}

// Clear the vector registers v<from>..v<to>.
static NSString *xtArm64CryptoClear(unsigned from, unsigned to) {
    NSMutableString *o = [NSMutableString string];
    for (unsigned r = from; r <= to; r++)
        [o appendFormat:@"    eor v%u.16b, v%u.16b, v%u.16b\n", r, r, r];
    return o;
}

// aes_ctr(x0 roundKeys, w1 rounds, x2 counter, x3 src, x4 dst, w5 blocks): the
// FIPS 197 byte schedule into v16-v30 (as xtArm64AesBlocks wants it); the
// counter in v31 with each 32-bit lane in host order (REV32), so the last lane
// steps by ADD of v6 = {0, 0, 0, 1}, mod 2^32, and REV32 gives each block. Four
// blocks at a time, then one; every block's source is read before its output
// is written, so src == dst is fine. The next counter is stored back.
static NSString *xtArm64CryptoAesCtrKernel(void) {
    NSMutableString *o = [NSMutableString string];
    [o appendString:@"\n// crypto kernel: AES-CTR\n    .p2align 2\n___xc_k_aes_ctr:\n"
                     "    cbz w5, Lxcaes_ret\n"
                     "    ldr q31, [x2]\n    rev32 v31.16b, v31.16b\n"
                     "    mov w10, #1\n    dup v6.4s, w10\n    eor v7.16b, v7.16b, v7.16b\n"
                     "    ext v6.16b, v7.16b, v6.16b, #4\n"
                     "    cmp w1, #12\n    b.lo Lxcaes_k10\n    b.eq Lxcaes_k12\n"
                     "    ldp q16, q17, [x0], #32\nLxcaes_k12:\n    ldp q18, q19, [x0], #32\nLxcaes_k10:\n"
                     "    ldp q20, q21, [x0], #32\n    ldp q22, q23, [x0], #32\n    ldp q24, q25, [x0], #32\n"
                     "    ldp q26, q27, [x0], #32\n    ldp q28, q29, [x0], #32\n    ldr q30, [x0]\n"
                     "    cmp w5, #4\n    b.lo Lxcaes_tail\nLxcaes_four:\n"];
    for (unsigned b = 0; b < 4; b++)
        [o appendFormat:@"    rev32 v%u.16b, v31.16b\n    add v31.4s, v31.4s, v6.4s\n", b];
    [o appendString:xtArm64AesBlocks(4, @"f")];
    [o appendString:@"    ldp q4, q5, [x3]\n    eor v0.16b, v0.16b, v4.16b\n    eor v1.16b, v1.16b, v5.16b\n"
                     "    ldp q4, q5, [x3, #32]\n    eor v2.16b, v2.16b, v4.16b\n    eor v3.16b, v3.16b, v5.16b\n"
                     "    add x3, x3, #64\n    stp q0, q1, [x4]\n    stp q2, q3, [x4, #32]\n    add x4, x4, #64\n"
                     "    sub w5, w5, #4\n    cmp w5, #4\n    b.hs Lxcaes_four\n"
                     "Lxcaes_tail:\n    cbz w5, Lxcaes_end\nLxcaes_one:\n"
                     "    rev32 v0.16b, v31.16b\n    add v31.4s, v31.4s, v6.4s\n"];
    [o appendString:xtArm64AesBlocks(1, @"o")];
    [o appendString:@"    ldr q4, [x3], #16\n    eor v0.16b, v0.16b, v4.16b\n    str q0, [x4], #16\n"
                     "    subs w5, w5, #1\n    b.ne Lxcaes_one\n"
                     "Lxcaes_end:\n    rev32 v31.16b, v31.16b\n    str q31, [x2]\n"];
    [o appendString:xtArm64CryptoClear(0, 7)];
    [o appendString:xtArm64CryptoClear(16, 31)];
    [o appendString:@"Lxcaes_ret:\n    ret\n"];
    return o;
}

// ghash(x0 hTable, x1 y, x2 data, w3 blocks): y = (y ^ block) * H for each
// block. RBIT on each byte turns GCM's bit order into the plain one (the
// vector's bit i is the coefficient of x^i), where PMULL is the polynomial
// product: four of them give the 256-bit product p3:p2:p1:p0 of 64-bit words
// (v5 = p3:p2, v4 = p1:p0). Modulo x^128 + x^7 + x^2 + x + 1, x^128 is 0x87:
// p3 * 0x87 folds into p2:p1, then p2 * 0x87 into p1:p0. Y stays in the plain
// order between blocks. As the port.
static NSString *xtArm64CryptoGhashKernel(void) {
    NSMutableString *o = [NSMutableString string];
    [o appendString:@"\n// crypto kernel: GHASH\n    .p2align 2\n___xc_k_ghash:\n"
                     "    cbz w3, Lxcgh_ret\n"
                     "    ldr q1, [x0]\n    rbit v1.16b, v1.16b\n    ext v3.16b, v1.16b, v1.16b, #8\n"
                     "    ldr q0, [x1]\n    rbit v0.16b, v0.16b\n"
                     "    mov x9, #0x87\n    dup v7.2d, x9\n    eor v6.16b, v6.16b, v6.16b\n"
                     "Lxcgh_loop:\n    ldr q2, [x2], #16\n    rbit v2.16b, v2.16b\n    eor v0.16b, v0.16b, v2.16b\n"
                     "    pmull v4.1q, v0.1d, v1.1d\n    pmull2 v5.1q, v0.2d, v1.2d\n"
                     "    pmull v16.1q, v0.1d, v3.1d\n    pmull2 v17.1q, v0.2d, v3.2d\n"
                     "    eor v16.16b, v16.16b, v17.16b\n"
                     "    ext v17.16b, v6.16b, v16.16b, #8\n    eor v4.16b, v4.16b, v17.16b\n"
                     "    ext v17.16b, v16.16b, v6.16b, #8\n    eor v5.16b, v5.16b, v17.16b\n"
                     "    pmull2 v16.1q, v5.2d, v7.2d\n"
                     "    ext v17.16b, v6.16b, v16.16b, #8\n    eor v4.16b, v4.16b, v17.16b\n"
                     "    ext v17.16b, v16.16b, v6.16b, #8\n    eor v5.16b, v5.16b, v17.16b\n"
                     "    pmull v16.1q, v5.1d, v7.1d\n    eor v0.16b, v4.16b, v16.16b\n"
                     "    subs w3, w3, #1\n    b.ne Lxcgh_loop\n"
                     "    rbit v0.16b, v0.16b\n    str q0, [x1]\n"];
    [o appendString:xtArm64CryptoClear(0, 5)];
    [o appendString:xtArm64CryptoClear(16, 17)];
    [o appendString:@"Lxcgh_ret:\n    ret\n"];
    return o;
}

static NSString *xtArm64SmeGemmIntKernel(BOOL signedK) {
    NSString *T = signedK ? @"i32" : @"u32";
    NSString *L = signedK ? @"Lsmei32_" : @"Lsmeu32_";
    NSString *MOPA = signedK ? @"smopa" : @"umopa";
    NSMutableString *o = [NSMutableString string];
    [o appendFormat:@"\n// SME matrix kernel (%@)\n    .p2align 2\n", T];
    [o appendFormat:@"___xt_sme_gemm_%@:\n", T];
    [o appendString:@"    stp x29, x30, [sp, #-160]!\n    mov x29, sp\n"
                     "    stp x19, x20, [sp, #16]\n    stp x21, x22, [sp, #32]\n"
                     "    stp x23, x24, [sp, #48]\n    stp x25, x26, [sp, #64]\n"
                     "    stp x27, x28, [sp, #80]\n    stp d8, d9, [sp, #96]\n"
                     "    stp d10, d11, [sp, #112]\n    stp d12, d13, [sp, #128]\n"
                     "    stp d14, d15, [sp, #144]\n"];
    [o appendString:@"    mov x19, x0\n    mov x20, x1\n    mov x21, x2\n"
                     "    mov w22, w3\n    lsr x23, x3, #32\n    mov w24, w4\n"
                     "    mov w25, w5\n    mov w26, w6\n    mov w27, w7\n"];
    // SME present? probed once, as the float kernel does
    [o appendString:@"    adrp x8, ___xt_sme_state@PAGE\n    ldrb w9, [x8, ___xt_sme_state@PAGEOFF]\n"];
    [o appendFormat:@"    cbnz w9, %@known\n", L];
    [o appendString:xtArm64SmeProbe(@"sme")];
    [o appendFormat:@"%@known:\n    mov w0, #0\n    cmp w9, #1\n    b.ne %@ret\n", L, L];
    // SME2 (the 16-bit form) too, before streaming mode: sysctlbyname cannot
    // be called from inside it
    [o appendString:@"    adrp x8, ___xt_sme2_state@PAGE\n    ldrb w9, [x8, ___xt_sme2_state@PAGEOFF]\n"];
    [o appendFormat:@"    cbnz w9, %@known2\n", L];
    [o appendString:xtArm64SmeProbe(@"sme2")];
    [o appendFormat:@"%@known2:\n", L];
    [o appendFormat:@"    cbz x22, %@done\n    cbz x23, %@done\n", L, L];
    [o appendFormat:@"    cmp x27, x23\n    b.lo %@ret\n", L];
    [o appendString:@"    sub x9, x22, #1\n    madd x10, x9, x27, x23\n"];
    [o appendFormat:@"    sub x11, x10, #1\n    lsr x11, x11, #32\n    cbnz x11, %@ret\n", L];
    [o appendString:@"    add x10, x21, x10, lsl #2\n"];
    [o appendFormat:@"    cbz x24, %@go\n", L];
    [o appendString:@"    madd x11, x9, x25, x24\n    sub x12, x11, #1\n    lsr x12, x12, #32\n"];
    [o appendFormat:@"    cbnz x12, %@ret\n", L];
    [o appendString:@"    add x11, x19, x11, lsl #2\n"];
    [o appendFormat:@"    cmp x21, x11\n    ccmp x19, x10, #2, lo\n    b.lo %@ret\n", L];
    [o appendString:@"    sub x12, x24, #1\n    madd x11, x12, x26, x23\n    sub x12, x11, #1\n    lsr x12, x12, #32\n"];
    [o appendFormat:@"    cbnz x12, %@ret\n", L];
    [o appendString:@"    add x11, x20, x11, lsl #2\n"];
    [o appendFormat:@"    cmp x21, x11\n    ccmp x20, x10, #2, lo\n    b.lo %@ret\n", L];
    // One buffer: A's panel (Kq rows of 2 vectors) then all of B packed (Kq
    // rows of N words), sized for the 16-bit form's Kq = (K + 1) / 2, the
    // larger. None when K == 0 (nothing is read).
    [o appendFormat:@"%@go:\n    mov x28, #0\n    cbz x24, %@go2\n", L, L];
    [o appendFormat:@"    add x8, x24, #1\n    lsr x8, x8, #1\n    rdsvl x0, #2\n    mul x0, x0, x8\n"
                     "    mul x1, x8, x23\n    add x0, x0, x1, lsl #2\n    bl _malloc\n    cbz x0, %@ret\n    mov x28, x0\n", L];
    // K == 0: nothing to scan or pack; Kq = 0 and the loop writes zeros
    [o appendFormat:@"%@go2:\n    smstart\n    cntw x9\n    cbnz x24, %@scan\n    mov x26, #0\n    b %@mainb\n%@scan:\n", L, L, L, L];
    // ── the width: the largest (and, signed, the smallest) value in A and B ──
    if (signedK)
        [o appendString:@"    mov w8, #0x80000000\n    dup z4.s, w8\n    mvn w8, w8\n    dup z5.s, w8\n"];
    else
        [o appendString:@"    mov z4.s, #0\n"];
    NSArray *scans = @[ @[ @"sa", @"x22", @"x24", @"x19", @"x25" ], @[ @"sb", @"x24", @"x23", @"x20", @"x26" ] ];
    for (NSArray *sc in scans) {
        NSString *lab = sc[0], *rows = sc[1], *cols = sc[2], *base = sc[3], *ld = sc[4];
        [o appendString:@"    mov x10, #0\n"];
        [o appendFormat:@"%@%@r:\n    mul x15, x10, %@\n    add x15, %@, x15, lsl #2\n    mov x12, #0\n", L, lab, ld, base];
        [o appendFormat:@"%@%@c:\n    whilelt p0.s, x12, %@\n    ld1w {z0.s}, p0/z, [x15, x12, lsl #2]\n", L, lab, cols];
        if (signedK)
            [o appendString:@"    smax z4.s, p0/m, z4.s, z0.s\n    smin z5.s, p0/m, z5.s, z0.s\n"];
        else
            [o appendString:@"    umax z4.s, p0/m, z4.s, z0.s\n"];
        [o appendFormat:@"    add x12, x12, x9\n    cmp x12, %@\n    b.lo %@%@c\n", cols, L, lab];
        [o appendFormat:@"    add x10, x10, #1\n    cmp x10, %@\n    b.lo %@%@r\n", rows, L, lab];
    }
    [o appendString:@"    ptrue p5.s\n    mov x1, x26\n"];   // ldb, kept for the packing of B
    if (signedK) {
        [o appendString:@"    smaxv s0, p5, z4.s\n    sminv s1, p5, z5.s\n    fmov w10, s0\n    fmov w11, s1\n"];
        [o appendFormat:@"    cmp w10, #127\n    b.gt %@wide\n    cmn w11, #128\n    b.ge %@pathb\n%@wide:\n", L, L, L];
    } else {
        [o appendFormat:@"    umaxv s0, p5, z4.s\n    fmov w10, s0\n    cmp w10, #256\n    b.lo %@pathb\n", L];
    }
    // 16-bit values: SME2's two-way form
    [o appendFormat:@"    adrp x8, ___xt_sme2_state@PAGE\n    ldrb w8, [x8, ___xt_sme2_state@PAGEOFF]\n    cmp w8, #1\n    b.ne %@fail\n", L];
    if (signedK)
        [o appendFormat:@"    mov w8, #32767\n    cmp w10, w8\n    b.gt %@fail\n    mov w8, #-32768\n    cmp w11, w8\n    b.lt %@fail\n", L, L];
    else
        [o appendFormat:@"    cmp w10, #0x10000\n    b.hs %@fail\n", L];
    [o appendString:@"    add x26, x24, #1\n    lsr x26, x26, #1\n    rdsvl x17, #2\n    madd x16, x17, x26, x28\n    mov x10, #0\n"];
    [o appendString:xtArm64SmeIntPackB(L, @"h", signedK)];
    [o appendFormat:@"    b %@mainh\n", L];
    // 8-bit values: four to a word
    [o appendFormat:@"%@pathb:\n    add x26, x24, #3\n    lsr x26, x26, #2\n    rdsvl x17, #2\n    madd x16, x17, x26, x28\n    mov x10, #0\n", L];
    [o appendString:xtArm64SmeIntPackB(L, @"b", signedK)];
    [o appendString:xtArm64SmeIntMainLoop(L, @"b", MOPA)];
    [o appendString:xtArm64SmeIntMainLoop(L, @"h", MOPA)];
    [o appendFormat:@"%@ok:\n    smstop\n    mov w22, #1\n    b %@free\n", L, L];
    [o appendFormat:@"%@fail:\n    smstop\n    mov w22, #0\n%@free:\n    cbz x28, %@freed\n    mov x0, x28\n    bl _free\n", L, L, L];
    [o appendFormat:@"%@freed:\n    mov w0, w22\n    b %@ret\n%@done:\n    mov w0, #1\n%@ret:\n", L, L, L, L];
    [o appendString:@"    ldp d14, d15, [sp, #144]\n    ldp d12, d13, [sp, #128]\n"
                     "    ldp d10, d11, [sp, #112]\n    ldp d8, d9, [sp, #96]\n"
                     "    ldp x27, x28, [sp, #80]\n    ldp x25, x26, [sp, #64]\n"
                     "    ldp x23, x24, [sp, #48]\n    ldp x21, x22, [sp, #32]\n"
                     "    ldp x19, x20, [sp, #16]\n    ldp x29, x30, [sp], #160\n    ret\n"];
    return o;
}

// The 64-bit integer SME matrix kernel (idiom-matmul, u64 and i64 nests):
//
//   bool __xt_sme_gemm_<u64|i64>(T* A, T* B, T* C, u64 M | N << 32,
//                                u32 K, u32 lda, u32 ldb, u32 ldc)
//
// SME's only outer product into 64-bit tiles takes 16-bit inputs, four to a
// doubleword (FEAT_SME_I16I64). So the kernel runs when every value of A and
// B fits a half (u16, or i16 for i64) and the CPU has the feature, and
// otherwise returns 0 and the loop runs. The 64-bit tile wraps as the loop's
// arithmetic does, whatever K. The 32-bit kernel's shape with doublewords:
// .d tiles, ld1d/st1d, Kq = (K + 3) / 4, and A's row packed by two uzp1
// steps (the low word of each doubleword, then the low half of each word).
static NSString *xtArm64SmeI64Loads(void) {
    return @"    whilelt p6.d, x8, x24\n    ld1d {z0.d}, p6/z, [x15]\n"
            "    add x16, x8, x9\n    whilelt p6.d, x16, x24\n    ld1d {z1.d}, p6/z, [x15, x9, lsl #3]\n"
            "    add x11, x15, x9, lsl #4\n    add x16, x16, x9\n    whilelt p6.d, x16, x24\n    ld1d {z2.d}, p6/z, [x11]\n"
            "    add x16, x16, x9\n    whilelt p6.d, x16, x24\n    ld1d {z3.d}, p6/z, [x11, x9, lsl #3]\n"
            "    uzp1 z0.s, z0.s, z1.s\n    uzp1 z1.s, z2.s, z3.s\n    uzp1 z0.h, z0.h, z1.h\n";
}

static NSString *xtArm64SmeI64MainLoop(NSString *L, NSString *MOPA) {
    NSMutableString *o = [NSMutableString string];
    [o appendFormat:@"%@main:\n    rdsvl x17, #2\n    mov x10, #0\n", L];
    // Row predicates at the input width: 4 bits (halves) per row of the
    // 64-bit tile; ld1d and st1d read the first of each group.
    [o appendFormat:@"%@i:\n    lsl x8, x10, #2\n    lsl x14, x22, #2\n    whilelt p0.h, x8, x14\n    add x8, x8, x9, lsl #2\n    whilelt p3.h, x8, x14\n    mov x12, #0\n", L];
    [o appendFormat:@"%@t:\n    cmp x12, x26\n    b.hs %@td\n    whilelt p2.d, x12, x26\n    zero {za2.d, za3.d}\n", L, L];
    [o appendString:@"    sub x14, x22, x10\n    cmp x14, x9\n    csel x14, x14, x9, lo\n"];
    [o appendString:@"    lsl x8, x12, #2\n    madd x15, x10, x25, x8\n    add x15, x19, x15, lsl #3\n    mov w13, #0\n"];
    [o appendFormat:@"%@a:\n", L];
    [o appendString:xtArm64SmeI64Loads()];
    [o appendString:@"    mova za2h.d[w13, 0], p2/m, z0.d\n"];
    [o appendFormat:@"    add x15, x15, x25, lsl #3\n    add w13, w13, #1\n    cmp x13, x14\n    b.lo %@a\n", L];
    [o appendFormat:@"    add x11, x10, x9\n    cmp x11, x22\n    b.hs %@tc0\n", L];
    [o appendString:@"    sub x14, x22, x11\n    cmp x14, x9\n    csel x14, x14, x9, lo\n"];
    [o appendString:@"    madd x15, x11, x25, x8\n    add x15, x19, x15, lsl #3\n    mov w13, #0\n"];
    [o appendFormat:@"%@a2:\n", L];
    [o appendString:xtArm64SmeI64Loads()];
    [o appendString:@"    mova za3h.d[w13, 0], p2/m, z0.d\n"];
    [o appendFormat:@"    add x15, x15, x25, lsl #3\n    add w13, w13, #1\n    cmp x13, x14\n    b.lo %@a2\n", L];
    [o appendFormat:@"%@tc0:\n    sub x14, x26, x12\n    cmp x14, x9\n    csel x14, x14, x9, lo\n    madd x15, x12, x17, x28\n    mov w13, #0\n", L];
    [o appendFormat:@"%@tc:\n    st1d {za2v.d[w13, 0]}, p0, [x15]\n    st1d {za3v.d[w13, 0]}, p3, [x15, x9, lsl #3]\n", L];
    [o appendFormat:@"    add x15, x15, x17\n    add w13, w13, #1\n    cmp x13, x14\n    b.lo %@tc\n", L];
    [o appendFormat:@"    add x12, x12, x9\n    b %@t\n", L];
    [o appendFormat:@"%@td:\n    mov x11, #0\n%@j:\n    lsl x8, x11, #2\n    lsl x14, x23, #2\n    whilelt p1.h, x8, x14\n    add x8, x8, x9, lsl #2\n    whilelt p4.h, x8, x14\n"
                     "    zero {za0.d, za1.d, za2.d, za3.d}\n", L, L];
    [o appendFormat:@"    cbz x26, %@st\n    mov x15, x28\n    add x16, x20, x11, lsl #3\n    mov x12, #0\n", L];
    [o appendFormat:@"%@kk:\n    ld1d {z0.d}, p0/z, [x15]\n    ld1d {z2.d}, p3/z, [x15, x9, lsl #3]\n    ld1d {z1.d}, p1/z, [x16]\n"
                     "    ld1d {z3.d}, p4/z, [x16, x9, lsl #3]\n", L];
    [o appendFormat:@"    %@ za0.d, p0/m, p1/m, z0.h, z1.h\n    %@ za1.d, p3/m, p1/m, z2.h, z1.h\n", MOPA, MOPA];
    [o appendFormat:@"    %@ za2.d, p0/m, p4/m, z0.h, z3.h\n    %@ za3.d, p3/m, p4/m, z2.h, z3.h\n", MOPA, MOPA];
    [o appendFormat:@"    add x15, x15, x17\n    add x16, x16, x23, lsl #3\n    add x12, x12, #1\n    cmp x12, x26\n    b.lo %@kk\n", L];
    [o appendFormat:@"%@st:\n    sub x14, x22, x10\n    cmp x14, x9\n    csel x14, x14, x9, lo\n", L];
    [o appendString:@"    madd x15, x10, x27, x11\n    add x15, x21, x15, lsl #3\n    mov w13, #0\n"];
    [o appendFormat:@"%@s:\n    st1d {za0h.d[w13, 0]}, p1, [x15]\n    st1d {za2h.d[w13, 0]}, p4, [x15, x9, lsl #3]\n", L];
    [o appendFormat:@"    add x15, x15, x27, lsl #3\n    add w13, w13, #1\n    cmp x13, x14\n    b.lo %@s\n", L];
    [o appendFormat:@"    add x8, x10, x9\n    cmp x8, x22\n    b.hs %@jn\n", L];
    [o appendString:@"    sub x14, x22, x8\n    cmp x14, x9\n    csel x14, x14, x9, lo\n"];
    [o appendString:@"    madd x15, x8, x27, x11\n    add x15, x21, x15, lsl #3\n    mov w13, #0\n"];
    [o appendFormat:@"%@s2:\n    st1d {za1h.d[w13, 0]}, p1, [x15]\n    st1d {za3h.d[w13, 0]}, p4, [x15, x9, lsl #3]\n", L];
    [o appendFormat:@"    add x15, x15, x27, lsl #3\n    add w13, w13, #1\n    cmp x13, x14\n    b.lo %@s2\n", L];
    [o appendFormat:@"%@jn:\n    add x11, x11, x9, lsl #1\n    cmp x11, x23\n    b.lo %@j\n", L, L];
    [o appendFormat:@"    add x10, x10, x9, lsl #1\n    cmp x10, x22\n    b.lo %@i\n    b %@ok\n", L, L];
    return o;
}

static NSString *xtArm64SmeI64PackB(NSString *L, BOOL signedK) {
    // Bq[kq][j] = the 4 rows of B at kq, a row to a half; rows past K read
    // as zeros (whilelt against a bound of 0). ldb is in x1.
    NSMutableString *o = [NSMutableString string];
    [o appendFormat:@"%@pb:\n    lsl x12, x10, #2\n    mul x14, x12, x1\n    add x14, x20, x14, lsl #3\n    add x15, x14, x1, lsl #3\n"
                     "    add x0, x15, x1, lsl #3\n    add x3, x0, x1, lsl #3\n", L];
    [o appendString:@"    add x8, x12, #1\n    cmp x8, x24\n    csel x2, x23, xzr, lo\n    add x8, x12, #2\n    cmp x8, x24\n    csel x4, x23, xzr, lo\n"
                     "    add x8, x12, #3\n    cmp x8, x24\n    csel x5, x23, xzr, lo\n    mov x11, #0\n"];
    [o appendFormat:@"%@pbj:\n    whilelt p1.d, x11, x23\n    ld1d {z0.d}, p1/z, [x14, x11, lsl #3]\n"
                     "    whilelt p2.d, x11, x2\n    ld1d {z1.d}, p2/z, [x15, x11, lsl #3]\n"
                     "    whilelt p2.d, x11, x4\n    ld1d {z2.d}, p2/z, [x0, x11, lsl #3]\n"
                     "    whilelt p2.d, x11, x5\n    ld1d {z3.d}, p2/z, [x3, x11, lsl #3]\n", L];
    if (signedK)
        [o appendString:@"    and z0.d, z0.d, #0xffff\n    and z1.d, z1.d, #0xffff\n    and z2.d, z2.d, #0xffff\n    and z3.d, z3.d, #0xffff\n"];
    [o appendString:@"    lsl z1.d, z1.d, #16\n    lsl z2.d, z2.d, #32\n    lsl z3.d, z3.d, #48\n"
                     "    orr z0.d, z0.d, z1.d\n    orr z2.d, z2.d, z3.d\n    orr z0.d, z0.d, z2.d\n"];
    [o appendFormat:@"    st1d {z0.d}, p1, [x16, x11, lsl #3]\n    add x11, x11, x9\n    cmp x11, x23\n    b.lo %@pbj\n", L];
    [o appendFormat:@"    add x16, x16, x23, lsl #3\n    add x10, x10, #1\n    cmp x10, x26\n    b.lo %@pb\n", L];
    [o appendString:@"    rdsvl x17, #2\n    madd x20, x17, x26, x28\n"];
    return o;
}

static NSString *xtArm64SmeGemmI64Kernel(BOOL signedK) {
    NSString *T = signedK ? @"i64" : @"u64";
    NSString *L = signedK ? @"Lsmei64_" : @"Lsmeu64_";
    NSString *MOPA = signedK ? @"smopa" : @"umopa";
    NSMutableString *o = [NSMutableString string];
    [o appendFormat:@"\n// SME matrix kernel (%@)\n    .p2align 2\n", T];
    [o appendFormat:@"___xt_sme_gemm_%@:\n", T];
    [o appendString:@"    stp x29, x30, [sp, #-160]!\n    mov x29, sp\n"
                     "    stp x19, x20, [sp, #16]\n    stp x21, x22, [sp, #32]\n"
                     "    stp x23, x24, [sp, #48]\n    stp x25, x26, [sp, #64]\n"
                     "    stp x27, x28, [sp, #80]\n    stp d8, d9, [sp, #96]\n"
                     "    stp d10, d11, [sp, #112]\n    stp d12, d13, [sp, #128]\n"
                     "    stp d14, d15, [sp, #144]\n"];
    [o appendString:@"    mov x19, x0\n    mov x20, x1\n    mov x21, x2\n"
                     "    mov w22, w3\n    lsr x23, x3, #32\n    mov w24, w4\n"
                     "    mov w25, w5\n    mov w26, w6\n    mov w27, w7\n"];
    [o appendString:@"    adrp x8, ___xt_sme_state@PAGE\n    ldrb w9, [x8, ___xt_sme_state@PAGEOFF]\n"];
    [o appendFormat:@"    cbnz w9, %@known\n", L];
    [o appendString:xtArm64SmeProbe(@"sme")];
    [o appendFormat:@"%@known:\n    mov w0, #0\n    cmp w9, #1\n    b.ne %@ret\n", L, L];
    // FEAT_SME_I16I64 too, before streaming mode
    [o appendString:@"    adrp x8, ___xt_smei64_state@PAGE\n    ldrb w9, [x8, ___xt_smei64_state@PAGEOFF]\n"];
    [o appendFormat:@"    cbnz w9, %@known2\n", L];
    [o appendString:xtArm64SmeProbe(@"smei64")];
    [o appendFormat:@"%@known2:\n    mov w0, #0\n    cmp w9, #1\n    b.ne %@ret\n", L, L];
    [o appendFormat:@"    cbz x22, %@done\n    cbz x23, %@done\n", L, L];
    [o appendFormat:@"    cmp x27, x23\n    b.lo %@ret\n", L];
    [o appendString:@"    sub x9, x22, #1\n    madd x10, x9, x27, x23\n"];
    [o appendFormat:@"    sub x11, x10, #1\n    lsr x11, x11, #32\n    cbnz x11, %@ret\n", L];
    [o appendString:@"    add x10, x21, x10, lsl #3\n"];
    [o appendFormat:@"    cbz x24, %@go\n", L];
    [o appendString:@"    madd x11, x9, x25, x24\n    sub x12, x11, #1\n    lsr x12, x12, #32\n"];
    [o appendFormat:@"    cbnz x12, %@ret\n", L];
    [o appendString:@"    add x11, x19, x11, lsl #3\n"];
    [o appendFormat:@"    cmp x21, x11\n    ccmp x19, x10, #2, lo\n    b.lo %@ret\n", L];
    [o appendString:@"    sub x12, x24, #1\n    madd x11, x12, x26, x23\n    sub x12, x11, #1\n    lsr x12, x12, #32\n"];
    [o appendFormat:@"    cbnz x12, %@ret\n", L];
    [o appendString:@"    add x11, x20, x11, lsl #3\n"];
    [o appendFormat:@"    cmp x21, x11\n    ccmp x20, x10, #2, lo\n    b.lo %@ret\n", L];
    // One buffer: A's panel (Kq rows of 2 vectors) then B packed (Kq rows of
    // N doublewords). None when K == 0.
    [o appendFormat:@"%@go:\n    mov x28, #0\n    cbz x24, %@go2\n", L, L];
    [o appendFormat:@"    add x8, x24, #3\n    lsr x8, x8, #2\n    rdsvl x0, #2\n    mul x0, x0, x8\n"
                     "    mul x1, x8, x23\n    add x0, x0, x1, lsl #3\n    bl _malloc\n    cbz x0, %@ret\n    mov x28, x0\n", L];
    [o appendFormat:@"%@go2:\n    smstart\n    cntd x9\n    cbnz x24, %@scan\n    mov x26, #0\n    b %@main\n%@scan:\n", L, L, L, L];
    // ── the largest (and, signed, the smallest) value in A and B ──
    if (signedK)
        [o appendString:@"    mov x8, #1\n    lsl x8, x8, #63\n    dup z4.d, x8\n    mvn x8, x8\n    dup z5.d, x8\n"];
    else
        [o appendString:@"    mov z4.d, #0\n"];
    NSArray *scans = @[ @[ @"sa", @"x22", @"x24", @"x19", @"x25" ], @[ @"sb", @"x24", @"x23", @"x20", @"x26" ] ];
    for (NSArray *sc in scans) {
        NSString *lab = sc[0], *rows = sc[1], *cols = sc[2], *base = sc[3], *ld = sc[4];
        [o appendString:@"    mov x10, #0\n"];
        [o appendFormat:@"%@%@r:\n    mul x15, x10, %@\n    add x15, %@, x15, lsl #3\n    mov x12, #0\n", L, lab, ld, base];
        [o appendFormat:@"%@%@c:\n    whilelt p0.d, x12, %@\n    ld1d {z0.d}, p0/z, [x15, x12, lsl #3]\n", L, lab, cols];
        if (signedK)
            [o appendString:@"    smax z4.d, p0/m, z4.d, z0.d\n    smin z5.d, p0/m, z5.d, z0.d\n"];
        else
            [o appendString:@"    umax z4.d, p0/m, z4.d, z0.d\n"];
        [o appendFormat:@"    add x12, x12, x9\n    cmp x12, %@\n    b.lo %@%@c\n", cols, L, lab];
        [o appendFormat:@"    add x10, x10, #1\n    cmp x10, %@\n    b.lo %@%@r\n", rows, L, lab];
    }
    [o appendString:@"    ptrue p5.d\n    mov x1, x26\n"];   // ldb, kept for the packing of B
    if (signedK) {
        [o appendString:@"    smaxv d0, p5, z4.d\n    sminv d1, p5, z5.d\n    fmov x10, d0\n    fmov x11, d1\n"];
        [o appendFormat:@"    mov x8, #32767\n    cmp x10, x8\n    b.gt %@fail\n    mov x8, #-32768\n    cmp x11, x8\n    b.lt %@fail\n", L, L];
    } else {
        [o appendFormat:@"    umaxv d0, p5, z4.d\n    fmov x10, d0\n    cmp x10, #0x10000\n    b.hs %@fail\n", L];
    }
    [o appendString:@"    add x26, x24, #3\n    lsr x26, x26, #2\n    rdsvl x17, #2\n    madd x16, x17, x26, x28\n    mov x10, #0\n"];
    [o appendString:xtArm64SmeI64PackB(L, signedK)];
    [o appendString:xtArm64SmeI64MainLoop(L, MOPA)];
    [o appendFormat:@"%@ok:\n    smstop\n    mov w22, #1\n    b %@free\n", L, L];
    [o appendFormat:@"%@fail:\n    smstop\n    mov w22, #0\n%@free:\n    cbz x28, %@freed\n    mov x0, x28\n    bl _free\n", L, L, L];
    [o appendFormat:@"%@freed:\n    mov w0, w22\n    b %@ret\n%@done:\n    mov w0, #1\n%@ret:\n", L, L, L, L];
    [o appendString:@"    ldp d14, d15, [sp, #144]\n    ldp d12, d13, [sp, #128]\n"
                     "    ldp d10, d11, [sp, #112]\n    ldp d8, d9, [sp, #96]\n"
                     "    ldp x27, x28, [sp, #80]\n    ldp x25, x26, [sp, #64]\n"
                     "    ldp x23, x24, [sp, #48]\n    ldp x21, x22, [sp, #32]\n"
                     "    ldp x19, x20, [sp, #16]\n    ldp x29, x30, [sp], #160\n    ret\n"];
    return o;
}

static unsigned xtArm64GlobalP2Align(uint32_t size) {
    if (size >= 8) return 3;
    if (size >= 4) return 2;
    if (size >= 2) return 1;
    return 0;
}

// The matrix-kernel selection's notes on stderr (#799): s (SME asked for,
// none), a (AMX asked for on a CPU with SME), t (AMX's self-test failed).
// As the port's mmNoteText / mmNote.
static NSString *xtArm64MatMulNoteText(NSString *which) {
    if ([which isEqualToString:@"s"])
        return @"xc: XC_MATMUL_KERNEL=sme, but this machine has no SME; using the best kernel it has\n";
    if ([which isEqualToString:@"a"])
        return @"xc: XC_MATMUL_KERNEL=amx, but this machine has SME, and AMX is used only without it; using SME\n";
    return @"xc: XC_MATMUL_KERNEL=amx, but the AMX self-test failed; using NEON\n";
}

static NSString *xtArm64MatMulNote(NSString *which) {
    NSUInteger len = [xtArm64MatMulNoteText(which) lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
    return [NSString stringWithFormat:@"    mov x0, #2\n    adrp x1, ___xt_mm_note_%@@PAGE\n    add x1, x1, ___xt_mm_note_%@@PAGEOFF\n    mov x2, #%d\n    bl _write\n",
                                      which, which, (int)len];
}

// The AMX self-test's inputs, A 32x8 and B 8x32. As the port's amxTestA/B.
static uint32_t xtArm64AmxTestA(uint32_t i, uint32_t k) {
    if (k == 0) return 0xBF801000u;
    if (k == 1) return 0x3F800800u;
    if (k == 2) return 0x00000123u + i;
    if (k == 3) return 0x80000000u;
    return 0x3F800000u + (i * 7 + k * 13) * 0x1000u;
}

static uint32_t xtArm64AmxTestB(uint32_t k, uint32_t j) {
    if (k == 0) return 0x3F800000u;
    if (k == 1) return 0x3F800800u;
    if (k == 2) return 0x3F000000u + j * 0x800u;
    if (k == 3) return 0x00000400u + j;
    return 0x3E800000u + (j * 5 + k * 11) * 0x2000u;
}

// The selection's data: the choice, the variable's name, the notes and the
// self-test's inputs. As the port's mmData.
// The f64 test's inputs, A 16x8 and B 8x16, each double's high or low word.
// As the port's amxTestA64/amxTestB64.
static uint32_t xtArm64AmxTestA64(uint32_t i, uint32_t k, BOOL hi) {
    if (k == 0) return hi ? 0xBFF00000u : 0x04000000u;
    if (k == 1) return hi ? 0x3FF00000u : 0x02000000u;
    if (k == 2) return hi ? 0u : 0x00000123u + i;
    if (k == 3) return hi ? 0x80000000u : 0u;
    return hi ? 0x3FF00000u + (i * 7 + k * 13) * 0x100u : 0u;
}

static uint32_t xtArm64AmxTestB64(uint32_t k, uint32_t j, BOOL hi) {
    if (k == 0) return hi ? 0x3FF00000u : 0u;
    if (k == 1) return hi ? 0x3FF00000u : 0x02000000u;
    if (k == 2) return hi ? 0x3FE00000u + j * 0x100u : 0u;
    if (k == 3) return hi ? 0u : 0x00000400u + j;
    return hi ? 0x3FD00000u + (j * 5 + k * 11) * 0x200u : 0u;
}

static NSString *xtArm64MatMulData(void) {
    NSMutableString *o = [NSMutableString stringWithString:@"___xt_mm_choice:\n    .byte 0x00\n___xt_mm_env:\n"];
    const char *env = "XC_MATMUL_KERNEL";
    for (size_t i = 0; i <= strlen(env); i++)
        [o appendFormat:@"    .byte 0x%02X\n", (unsigned)(i < strlen(env) ? (unsigned char)env[i] : 0)];
    for (NSString *n in @[ @"s", @"a", @"t" ]) {
        const char *t = xtArm64MatMulNoteText(n).UTF8String;
        [o appendFormat:@"___xt_mm_note_%@:\n", n];
        for (size_t i = 0; i < strlen(t); i++)
            [o appendFormat:@"    .byte 0x%02X\n", (unsigned)(unsigned char)t[i]];
    }
    [o appendString:@"    .p2align 2\n___xt_amx_ta:\n"];
    for (uint32_t i = 0; i < 32; i++)
        for (uint32_t k = 0; k < 8; k++)
            [o appendFormat:@"    .long 0x%08X\n", xtArm64AmxTestA(i, k)];
    [o appendString:@"___xt_amx_tb:\n"];
    for (uint32_t k = 0; k < 8; k++)
        for (uint32_t j = 0; j < 32; j++)
            [o appendFormat:@"    .long 0x%08X\n", xtArm64AmxTestB(k, j)];
    [o appendString:@"    .p2align 3\n___xt_amx_ta64:\n"];
    for (uint32_t i = 0; i < 16; i++)
        for (uint32_t k = 0; k < 8; k++)
            [o appendFormat:@"    .long 0x%08X\n    .long 0x%08X\n", xtArm64AmxTestA64(i, k, NO), xtArm64AmxTestA64(i, k, YES)];
    [o appendString:@"___xt_amx_tb64:\n"];
    for (uint32_t k = 0; k < 8; k++)
        for (uint32_t j = 0; j < 16; j++)
            [o appendFormat:@"    .long 0x%08X\n    .long 0x%08X\n", xtArm64AmxTestB64(k, j, NO), xtArm64AmxTestB64(k, j, YES)];
    return o;
}

static NSString *xtArm64AmxGemmKernel(BOOL f64, BOOL check) {
    NSString *L = f64 ? (check ? @"Lamx64_" : @"Lamx64f_") : (check ? @"Lamx32_" : @"Lamx32f_");
    NSString *name = f64 ? (check ? @"f64" : @"f64_fast") : (check ? @"f32" : @"f32_fast");
    int sh = f64 ? 3 : 2;                 // log2 element bytes
    int bs = f64 ? 16 : 32;               // the block's rows and columns
    int th = f64 ? 8 : 16;                // a tile's
    NSString *mask = f64 ? @"#0xfffffffffffffff0" : @"#0xffffffffffffffe0";
    NSString *fma = f64 ? @".word 0x00201151" : @".word 0x00201191";
    NSString *er = f64 ? @"d0" : @"s0";
    NSMutableString *o = [NSMutableString string];
    [o appendFormat:@"\n// AMX matrix kernel (%@)\n    .p2align 2\n", name];
    [o appendFormat:@"___xt_amx_gemm_%@:\n", name];
    // frame: fp/lr, x19-x28, d8-d15, a 64-byte zero row at 176, and the
    // blocked rows and columns at 240/248
    [o appendString:@"    stp x29, x30, [sp, #-256]!\n    mov x29, sp\n"
                     @"    stp x19, x20, [sp, #16]\n    stp x21, x22, [sp, #32]\n"
                     @"    stp x23, x24, [sp, #48]\n    stp x25, x26, [sp, #64]\n"
                     @"    stp x27, x28, [sp, #80]\n    stp d8, d9, [sp, #96]\n"
                     @"    stp d10, d11, [sp, #112]\n    stp d12, d13, [sp, #128]\n"
                     @"    stp d14, d15, [sp, #144]\n"];
    [o appendString:@"    mov x19, x0\n    mov x20, x1\n    mov x21, x2\n"
                     @"    mov w22, w3\n    lsr x23, x3, #32\n    mov w24, w4\n"
                     @"    mov w25, w5\n    mov w26, w6\n    mov w27, w7\n    mov w0, #0\n"];
    // the SME kernel's checks
    [o appendFormat:@"    cbz x22, %@done\n    cbz x23, %@done\n", L, L];
    [o appendFormat:@"    cmp x27, x23\n    b.lo %@ret\n", L];
    [o appendString:@"    sub x9, x22, #1\n    madd x10, x9, x27, x23\n"];
    [o appendFormat:@"    sub x11, x10, #1\n    lsr x11, x11, #32\n    cbnz x11, %@ret\n", L];
    [o appendFormat:@"    add x10, x21, x10, lsl #%d\n", sh];
    [o appendFormat:@"    cbz x24, %@go\n", L];
    [o appendString:@"    madd x11, x9, x25, x24\n    sub x12, x11, #1\n    lsr x12, x12, #32\n"];
    [o appendFormat:@"    cbnz x12, %@ret\n", L];
    [o appendFormat:@"    add x11, x19, x11, lsl #%d\n", sh];
    [o appendFormat:@"    cmp x21, x11\n    ccmp x19, x10, #2, lo\n    b.lo %@ret\n", L];
    [o appendString:@"    sub x12, x24, #1\n    madd x11, x12, x26, x23\n    sub x12, x11, #1\n    lsr x12, x12, #32\n"];
    [o appendFormat:@"    cbnz x12, %@ret\n", L];
    [o appendFormat:@"    add x11, x20, x11, lsl #%d\n", sh];
    [o appendFormat:@"    cmp x21, x11\n    ccmp x20, x10, #2, lo\n    b.lo %@ret\n", L];
    // No block, or nothing to read: the NEON kernel does it all.
    [o appendFormat:@"%@go:\n    and x9, x22, %@\n    and x10, x23, %@\n", L, mask, mask];
    [o appendFormat:@"    cbz x24, %@all\n    cbz x9, %@all\n    cbz x10, %@all\n", L, L, L];
    [o appendString:@"    stp x9, x10, [sp, #240]\n"];
    [o appendFormat:@"    lsl x0, x24, #7\n    bl _malloc\n    cbz x0, %@all\n    mov x28, x0\n", L];
    [o appendString:@"    stp xzr, xzr, [sp, #176]\n    stp xzr, xzr, [sp, #192]\n"
                     @"    stp xzr, xzr, [sp, #208]\n    stp xzr, xzr, [sp, #224]\n"];
    // x13 lda, x14 ldb, x7 ldc in bytes; x9 the blocked rows, x10 i0; x3-x6 the tiles' fma operands
    [o appendFormat:@"    ldp x9, x6, [sp, #240]\n    lsl x13, x25, #%d\n    lsl x14, x26, #%d\n    lsl x7, x27, #%d\n", sh, sh, sh];
    [o appendString:@"    movz x4, #0x11, lsl #16\n    movz x5, #0x40\n    movk x5, #0x20, lsl #16\n"
                     @"    movz x3, #0x40\n    movk x3, #0x31, lsl #16\n"];
    [o appendString:@"    nop\n    nop\n    nop\n    .word 0x00201220\n    mov x10, #0\n"];
    [o appendFormat:@"%@i:\n    cmp x10, x9\n    b.hs %@in\n", L, L];
    // pack A's block rows from i0, per k their values one after another
    [o appendFormat:@"    madd x0, x10, x13, x19\n    mov x16, x28\n    mov x12, #0\n%@pk:\n    add x15, x0, x12, lsl #%d\n    mov x11, #0\n", L, sh];
    [o appendFormat:@"%@pr:\n    ldr %@, [x15]\n    add x15, x15, x13\n    str %@, [x16], #%d\n    add x11, x11, #1\n    cmp x11, #%d\n    b.lo %@pr\n",
                    L, er, er, 1 << sh, bs, L];
    [o appendFormat:@"    add x12, x12, #1\n    cmp x12, x24\n    b.lo %@pk\n    mov x11, #0\n", L];
    [o appendFormat:@"%@j:\n    ldr x6, [sp, #248]\n    cmp x11, x6\n    b.hs %@jn\n", L, L];
    // Z from zero rows (an fma skipping Z would make a -0 product -0)
    [o appendFormat:@"    add x16, sp, #176\n    mov x8, #0\n%@z:\n    orr x17, x16, x8, lsl #56\n    .word 0x00201091\n    add x8, x8, #1\n    cmp x8, #64\n    b.lo %@z\n", L, L];
    [o appendFormat:@"    add x15, x20, x11, lsl #%d\n    mov x16, x28\n    mov x12, #0\n%@k:\n", sh, L];
    [o appendString:@"    orr x17, x15, #0x4000000000000000\n    .word 0x00201011\n"
                     @"    orr x17, x16, #0x4000000000000000\n    .word 0x00201031\n"];
    [o appendFormat:@"    mov x17, xzr\n    %@\n    mov x17, x4\n    %@\n"
                    @"    mov x17, x5\n    %@\n    mov x17, x3\n    %@\n", fma, fma, fma, fma];
    [o appendString:@"    add x15, x15, x14\n    add x16, x16, #128\n    add x12, x12, #1\n    cmp x12, x24\n"];
    [o appendFormat:@"    b.lo %@k\n", L];
    // C's block rows: row r of tile (r / th, xa) is Z row
    // 2 * (r / th) + xa + (64 / th) * (r % th)
    [o appendFormat:@"    madd x16, x10, x7, x21\n    add x16, x16, x11, lsl #%d\n", sh];
    for (int r = 0; r < bs; r++) {
        int z0 = (r / th) * 2 + (64 / th) * (r % th);
        [o appendFormat:@"    mov x8, #%d\n    orr x17, x16, x8, lsl #56\n    .word 0x002010B1\n", (int)z0];
        [o appendFormat:@"    add x2, x16, #64\n    mov x8, #%d\n    orr x17, x2, x8, lsl #56\n    .word 0x002010B1\n", z0 + 1];
        if (r + 1 < bs)
            [o appendString:@"    add x16, x16, x7\n"];
    }
    [o appendFormat:@"    add x11, x11, #%d\n    b %@j\n%@jn:\n    add x10, x10, #%d\n    b %@i\n", bs, L, L, bs, L];
    [o appendFormat:@"%@in:\n    nop\n    nop\n    nop\n    .word 0x00201221\n    mov x0, x28\n    bl _free\n    mov w28, #1\n", L];
    // the strips past the blocks, by the NEON kernel: right (the blocked
    // rows, columns from the blocked ones), then below (the rows from the
    // blocked ones, every column)
    NSString *nk = name;
    [o appendFormat:@"    ldp x9, x10, [sp, #240]\n    cmp x10, x23\n    b.hs %@r2\n", L];
    [o appendFormat:@"    mov x0, x19\n    add x1, x20, x10, lsl #%d\n    add x2, x21, x10, lsl #%d\n", sh, sh];
    [o appendString:@"    sub x3, x23, x10\n    orr x3, x9, x3, lsl #32\n"
                     @"    mov w4, w24\n    mov w5, w25\n    mov w6, w26\n    mov w7, w27\n"];
    [o appendFormat:@"    bl ___xt_neon_gemm_%@\n    cmp w0, #0\n    csel w28, wzr, w28, eq\n", nk];
    [o appendFormat:@"%@r2:\n    ldp x9, x10, [sp, #240]\n    cmp x9, x22\n    b.hs %@scan\n", L, L];
    [o appendFormat:@"    madd x0, x9, x25, xzr\n    add x0, x19, x0, lsl #%d\n    mov x1, x20\n"
                    @"    madd x2, x9, x27, xzr\n    add x2, x21, x2, lsl #%d\n", sh, sh];
    [o appendString:@"    sub x3, x22, x9\n    orr x3, x3, x23, lsl #32\n"
                     @"    mov w4, w24\n    mov w5, w25\n    mov w6, w26\n    mov w7, w27\n"];
    [o appendFormat:@"    bl ___xt_neon_gemm_%@\n    cmp w0, #0\n    csel w28, wzr, w28, eq\n", nk];
    // A NaN in AMX's part of C: back to the loop.
    [o appendFormat:@"%@scan:\n", L];
    if (check) {
        [o appendFormat:@"    cbz w28, %@out\n    ldp x9, x10, [sp, #240]\n    lsl x7, x27, #%d\n    %@\n    mov x2, #0\n",
                        L, sh, f64 ? @"movz x8, #0x7ff0, lsl #48" : @"movz w8, #0x7f80, lsl #16"];
        if (f64)
            [o appendFormat:@"%@ncr:\n    madd x15, x2, x7, x21\n    mov x3, #0\n%@ncc:\n    ldr x5, [x15, x3, lsl #3]\n    and x5, x5, #0x7fffffffffffffff\n    cmp x5, x8\n    b.hi %@nan\n", L, L, L];
        else
            [o appendFormat:@"%@ncr:\n    madd x15, x2, x7, x21\n    mov x3, #0\n%@ncc:\n    ldr w5, [x15, x3, lsl #2]\n    and w5, w5, #0x7fffffff\n    cmp w5, w8\n    b.hi %@nan\n", L, L, L];
        [o appendFormat:@"    add x3, x3, #1\n    cmp x3, x10\n    b.lo %@ncc\n    add x2, x2, #1\n    cmp x2, x9\n    b.lo %@ncr\n    b %@out\n", L, L, L];
        [o appendFormat:@"%@nan:\n    mov w28, #0\n", L];
    }
    [o appendFormat:@"%@out:\n    mov w0, w28\n    b %@ret\n%@done:\n    mov w0, #1\n%@ret:\n", L, L, L, L];
    [o appendString:@"    ldp d14, d15, [sp, #144]\n    ldp d12, d13, [sp, #128]\n"
                     @"    ldp d10, d11, [sp, #112]\n    ldp d8, d9, [sp, #96]\n"
                     @"    ldp x27, x28, [sp, #80]\n    ldp x25, x26, [sp, #64]\n"
                     @"    ldp x23, x24, [sp, #48]\n    ldp x21, x22, [sp, #32]\n"
                     @"    ldp x19, x20, [sp, #16]\n    ldp x29, x30, [sp], #256\n    ret\n"];
    // No block: the NEON kernel takes the call, with this frame gone.
    [o appendFormat:@"%@all:\n    mov x0, x19\n    mov x1, x20\n    mov x2, x21\n    orr x3, x22, x23, lsl #32\n"
                               @"    mov w4, w24\n    mov w5, w25\n    mov w6, w26\n    mov w7, w27\n", L];
    [o appendString:@"    ldp d14, d15, [sp, #144]\n    ldp d12, d13, [sp, #128]\n"
                     @"    ldp d10, d11, [sp, #112]\n    ldp d8, d9, [sp, #96]\n"
                     @"    ldp x27, x28, [sp, #80]\n    ldp x25, x26, [sp, #64]\n"
                     @"    ldp x23, x24, [sp, #48]\n    ldp x21, x22, [sp, #32]\n"
                     @"    ldp x19, x20, [sp, #16]\n    ldp x29, x30, [sp], #256\n"];
    [o appendFormat:@"    b ___xt_neon_gemm_%@\n", nk];
    return o;
}


static NSString *xtArm64MatMulSelect(BOOL notes) {
    NSString *L = @"Lmms_";
    NSMutableString *o = [NSMutableString string];
    [o appendString:@"\n// matrix kernel selection\n    .p2align 2\n___xt_mm_select:\n"];
    [o appendString:@"    adrp x8, ___xt_mm_choice@PAGE\n    ldrb w0, [x8, ___xt_mm_choice@PAGEOFF]\n"];
    [o appendFormat:@"    cbz w0, %@go\n    ret\n%@go:\n", L, L];
    [o appendString:@"    stp x29, x30, [sp, #-32]!\n    mov x29, sp\n    stp x19, x20, [sp, #16]\n"];
    [o appendString:@"    adrp x8, ___xt_sme_state@PAGE\n    ldrb w9, [x8, ___xt_sme_state@PAGEOFF]\n"];
    [o appendFormat:@"    cbnz w9, %@sk\n", L];
    [o appendString:xtArm64SmeProbe(@"sme")];
    [o appendFormat:@"%@sk:\n    cmp w9, #1\n    cset w19, eq\n", L];
    [o appendString:@"    adrp x0, ___xt_mm_env@PAGE\n    add x0, x0, ___xt_mm_env@PAGEOFF\n    bl _getenv\n    mov w20, #0\n"];
    [o appendFormat:@"    cbz x0, %@ch\n    ldrb w20, [x0]\n%@ch:\n", L, L];
    [o appendFormat:@"    cmp w20, #0x6e\n    b.eq %@neon\n    cmp w20, #0x73\n    b.ne %@a\n    cbnz w19, %@sme\n", L, L, L];
    if (notes) [o appendString:xtArm64MatMulNote(@"s")];
    [o appendFormat:@"    b %@try\n%@a:\n    cmp w20, #0x61\n    b.ne %@def\n    cbz w19, %@try\n", L, L, L, L];
    if (notes) [o appendString:xtArm64MatMulNote(@"a")];
    [o appendFormat:@"    b %@sme\n%@def:\n    cbnz w19, %@sme\n%@try:\n    bl ___xt_amx_selftest\n    cbnz w0, %@amx\n", L, L, L, L, L];
    [o appendFormat:@"    cmp w20, #0x61\n    b.ne %@neon\n", L];
    if (notes) [o appendString:xtArm64MatMulNote(@"t")];
    [o appendFormat:@"    b %@neon\n%@sme:\n    mov w0, #1\n    b %@st\n%@amx:\n    mov w0, #2\n    b %@st\n%@neon:\n    mov w0, #3\n%@st:\n", L, L, L, L, L, L, L];
    [o appendString:@"    adrp x8, ___xt_mm_choice@PAGE\n    strb w0, [x8, ___xt_mm_choice@PAGEOFF]\n"
                     @"    ldp x19, x20, [sp, #16]\n    ldp x29, x30, [sp], #32\n    ret\n"];
    return o;
}


static NSString *xtArm64AmxSelftest(void) {
    NSString *L = @"Lamxt_";
    NSMutableString *o = [NSMutableString string];
    [o appendString:@"\n// AMX self-test\n    .p2align 2\n___xt_amx_selftest:\n"];
    [o appendString:@"    stp x29, x30, [sp, #-32]!\n    mov x29, sp\n    stp x19, x20, [sp, #16]\n    sub sp, sp, #8192\n"];
    [o appendString:@"    adrp x0, ___xt_amx_ta@PAGE\n    add x0, x0, ___xt_amx_ta@PAGEOFF\n"
                     @"    adrp x1, ___xt_amx_tb@PAGE\n    add x1, x1, ___xt_amx_tb@PAGEOFF\n"
                     @"    mov x2, sp\n    mov x3, #32\n    orr x3, x3, x3, lsl #32\n"
                     @"    mov w4, #8\n    mov w5, #8\n    mov w6, #32\n    mov w7, #32\n"
                     @"    bl ___xt_amx_gemm_f32_fast\n    mov w19, w0\n"];
    [o appendString:@"    adrp x0, ___xt_amx_ta@PAGE\n    add x0, x0, ___xt_amx_ta@PAGEOFF\n"
                     @"    adrp x1, ___xt_amx_tb@PAGE\n    add x1, x1, ___xt_amx_tb@PAGEOFF\n"
                     @"    add x2, sp, #4096\n    mov x3, #32\n    orr x3, x3, x3, lsl #32\n"
                     @"    mov w4, #8\n    mov w5, #8\n    mov w6, #32\n    mov w7, #32\n"
                     @"    bl ___xt_neon_gemm_f32_fast\n    and w19, w19, w0\n"];
    [o appendFormat:@"    mov x8, #0\n    add x9, sp, #4096\n%@cmp:\n    ldr w10, [sp, x8, lsl #2]\n    ldr w11, [x9, x8, lsl #2]\n", L];
    [o appendFormat:@"    cmp w10, w11\n    csel w19, wzr, w19, ne\n    add x8, x8, #1\n    cmp x8, #1024\n    b.lo %@cmp\n", L];
    // f64: one 16x16x8 product of ___xt_amx_ta64/tb64 likewise
    [o appendString:@"    adrp x0, ___xt_amx_ta64@PAGE\n    add x0, x0, ___xt_amx_ta64@PAGEOFF\n"
                     @"    adrp x1, ___xt_amx_tb64@PAGE\n    add x1, x1, ___xt_amx_tb64@PAGEOFF\n"
                     @"    mov x2, sp\n    mov x3, #16\n    orr x3, x3, x3, lsl #32\n"
                     @"    mov w4, #8\n    mov w5, #8\n    mov w6, #16\n    mov w7, #16\n"
                     @"    bl ___xt_amx_gemm_f64_fast\n    and w19, w19, w0\n"];
    [o appendString:@"    adrp x0, ___xt_amx_ta64@PAGE\n    add x0, x0, ___xt_amx_ta64@PAGEOFF\n"
                     @"    adrp x1, ___xt_amx_tb64@PAGE\n    add x1, x1, ___xt_amx_tb64@PAGEOFF\n"
                     @"    add x2, sp, #4096\n    mov x3, #16\n    orr x3, x3, x3, lsl #32\n"
                     @"    mov w4, #8\n    mov w5, #8\n    mov w6, #16\n    mov w7, #16\n"
                     @"    bl ___xt_neon_gemm_f64_fast\n    and w19, w19, w0\n"];
    [o appendFormat:@"    mov x8, #0\n    add x9, sp, #4096\n%@c64:\n    ldr x10, [sp, x8, lsl #3]\n    ldr x11, [x9, x8, lsl #3]\n", L];
    [o appendFormat:@"    cmp x10, x11\n    csel w19, wzr, w19, ne\n    add x8, x8, #1\n    cmp x8, #256\n    b.lo %@c64\n", L];
    [o appendString:@"    mov w0, w19\n    add sp, sp, #8192\n    ldp x19, x20, [sp, #16]\n    ldp x29, x30, [sp], #32\n    ret\n"];
    return o;
}


// The tile sizes of the matrix kernel a program uses, for a blocking driver
// (T4a): w0 0 for f32, 1 for f64; x0 back is MR | NR << 16 | rows << 32 |
// columns << 48. As the port's mmTiles.
static NSString *xtArm64MatMulTiles(BOOL select) {
    NSString *L = @"Lmmt_";
    NSMutableString *o = [NSMutableString string];
    [o appendString:@"\n// matrix kernel tiles\n    .p2align 2\n___xt_mm_tiles:\n"];
    if (select) {
        [o appendString:@"    stp x29, x30, [sp, #-32]!\n    mov x29, sp\n    str x19, [sp, #16]\n    mov w19, w0\n    bl ___xt_mm_select\n"];
        // SME: 32 x 32 (f32), 16 x 16 (f64)
        [o appendFormat:@"    cmp w0, #1\n    b.ne %@ns\n    cbnz w19, %@s64\n", L, L];
        [o appendFormat:@"    movz x0, #32\n    movk x0, #32, lsl #16\n    movk x0, #32, lsl #32\n    movk x0, #64, lsl #48\n    b %@out\n", L];
        [o appendFormat:@"%@s64:\n    movz x0, #16\n    movk x0, #16, lsl #16\n    movk x0, #32, lsl #32\n    movk x0, #64, lsl #48\n    b %@out\n", L, L];
        // AMX: 32 x 32 (f32), 16 x 16 (f64)
        [o appendFormat:@"%@ns:\n    cmp w0, #2\n    b.ne %@neon\n    cbnz w19, %@s64\n", L, L, L];
        [o appendFormat:@"    movz x0, #32\n    movk x0, #32, lsl #16\n    movk x0, #32, lsl #32\n    movk x0, #64, lsl #48\n    b %@out\n", L];
        [o appendFormat:@"%@neon:\n    mov w0, w19\n", L];
    }
    // NEON: 8 x 8 (f32), 8 x 4 (f64)
    [o appendFormat:@"    cbnz w0, %@n64\n    movz x0, #8\n    movk x0, #8, lsl #16\n    movk x0, #32, lsl #32\n    movk x0, #64, lsl #48\n    b %@out\n", L, L];
    [o appendFormat:@"%@n64:\n    movz x0, #8\n    movk x0, #4, lsl #16\n    movk x0, #32, lsl #32\n    movk x0, #64, lsl #48\n%@out:\n", L, L];
    if (select)
        [o appendString:@"    ldr x19, [sp, #16]\n    ldp x29, x30, [sp], #32\n"];
    [o appendString:@"    ret\n"];
    return o;
}


// The registers fn's asm blocks name in `: clobbers(...)`, as the parser's
// target-neutral mask (asmClobberBit): an Asm's operand 1, I64 when a list
// was given, I16 -1 when not (#834).
static int64_t XTAsmClobberMask(XTIRFunction *fn)
{
    int64_t m = 0;
    for (XTIRBlock *bb in fn.blocks)
        for (XTIRInsn *n in bb.instructions) {
            if (n.opcode != XTIROpAsm || n.operands.count < 2) continue;
            XTIROperand *o = n.operands[1];
            if (o.kind == XTIROperandKindImmI && o.intValue >= 0) m |= o.intValue;
        }
    return m;
}

// A zero-filled data global of 1 GiB or more on Mach-O (#646): it lives in
// pages mmap reserves at start-up, reached through an 8-byte cell,
// `_<name>$xl`, that ___xt_large_init fills before any other constructor of
// this object. As the port's symbolIsHeapLarge.
static BOOL sArm64Aapcs64Abi;
static BOOL arm64SymbolIsHeapLarge(XTIRSymbol *s)
{
    if (sArm64Aapcs64Abi || !s || s.kind != XTIRSymbolKindDataGlobal || !s.globalType) return NO;
    if ([s.attributes[@"instance"] boolValue]) return NO;
    if (s.initialBytes.length > 0) return NO;
    return s.globalType.kind == XTIRTypeKindAgg && s.globalType.layout.size64 >= 0x40000000ull;
}

@implementation XTArm64Backend

#pragma mark - Frame / slot helpers

// Build the per-value slot-offset table and frame size on ctx. Each
// value gets max(8, round8(arm64FieldWidth)) bytes — 8 for every
// scalar/pointer (so a function with no Agg values lays out identically
// to the old `16 + 8*vid`, zero codegen drift) and arm64AggSize
// (rounded to 8) for an aggregate value, so a multi-field tuple /
// >8-byte struct fits its slot instead of spilling into the next one.
+ (void)buildSlotTableForCtx:(XTArm64FnCtx *)ctx {
    NSUInteger n = ctx.fn.nextValueId;
    NSMutableArray<NSNumber *> *offs = [NSMutableArray arrayWithCapacity:n];
    // AAPCS outgoing-stack-argument area, reserved at the bottom of the frame for
    // any call that passes args past x0..x7 / v0..v7. 0 (the common case) leaves
    // the frame byte-identical: cur starts at 16 and x29/x30 stay at [sp,#0].
    NSUInteger maxOut = 0;
    for (XTIRBlock *blk in ctx.fn.blocks)
        for (XTIRInsn *ins in blk.instructions) {
            NSUInteger b = [self arm64OutStackBytesForInsn:ins ctx:ctx];
            if (b > maxOut) maxOut = b;
        }
    ctx.maxOutStack = maxOut;

    // ── Stack-slot COLOURING ────────────────────────────────────────────
    //
    // A slot used to be handed to every value id in order, so the frame was the
    // SUM of everything the function ever defined — a temporary dead after three
    // instructions cost as much as one live throughout. That is what puts real
    // functions against the 16 KB budget (this compiler's own vecReduxExit and
    // the settings handler both hit it), and it is pure waste: the live-interval
    // analysis that would let slots be REUSED is already computed, for register
    // homing, and simply never consulted here.
    //
    // Values whose live ranges do not overlap now share a slot, exactly as
    // registers already do. Assignment is greedy over intervals sorted by start,
    // with a free list keyed by slot WIDTH so an 8-byte value never lands in a
    // narrower hole.
    //
    // REFUSED, because a shared slot would be silent corruption:
    //   * any function containing inline asm — an asm body may name a slot
    //     directly, and nothing here can see that reference;
    //   * an ADDRESS-TAKEN value — the pointer outlives the interval by
    //     definition, and may be stored, passed or compared;
    //   * an AGGREGATE — its slot is read through field offsets, so a later
    //     occupant would alias the fields;
    //   * a value with no interval, which means the analysis did not see it.
    // Each of those keeps a private slot, exactly as before.
    NSMutableDictionary<NSNumber *, NSNumber *> *ivStart = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber *, NSNumber *> *ivEnd   = [NSMutableDictionary dictionary];
    NSMutableSet<NSNumber *> *ivPhis = [NSMutableSet set];
    NSMutableArray<NSNumber *> *blkEndPos = [NSMutableArray array];
    [self computeLiveIntervalsForCtx:ctx startOf:ivStart endOf:ivEnd
                          phiResults:ivPhis crossesCall:nil blockEnds:blkEndPos];

    // Loop-aware extension — without this the colouring is UNSOUND, and that is
    // what made the first attempt miscompile rather than merely under-perform.
    //
    // The intervals above are LINEAR and the CFG is not. A value defined
    // mid-loop and live across the BACK EDGE is live again at EARLIER positions
    // on the next iteration, which [def..end] never covers — so a value confined
    // to that earlier region looks disjoint and would be handed the same slot.
    //
    // A loop-carried value is exactly one the pass already pushed out to the
    // latch's end, because it is live-out there. Pulling its START back to the
    // loop header therefore makes its interval span the whole loop, and nothing
    // inside can share it. Only lengthens intervals, so it can remove reuse but
    // never introduce a clobber. Nested loops fall out by applying this per back
    // edge, innermost first.
    NSArray<XTIRBlock *> *cblocks = ctx.fn.blocks;
    for (NSUInteger li = 0; li < cblocks.count && li < blkEndPos.count; li++) {
        XTIRInsn *t = cblocks[li].terminator;
        if (!t) continue;
        for (XTIROperand *o in t.operands) {
            if (o.kind != XTIROperandKindBlock || !o.blockRef) continue;
            NSUInteger hb = [cblocks indexOfObjectIdenticalTo:o.blockRef];
            if (hb == NSNotFound || hb > li) continue;          // forward edge, not a loop
            NSInteger loopLo = 2 * (hb == 0 ? 0 : blkEndPos[hb - 1].integerValue + 1);
            NSInteger latchEnd = 2 * blkEndPos[li].integerValue + 2;
            for (NSNumber *v in ivStart.allKeys) {
                if (ivEnd[v].integerValue < latchEnd) continue;  // not live out of the latch
                if (ivStart[v].integerValue <= loopLo) continue; // already spans the header
                // ...and it must be DEFINED IN THIS LOOP — the same guard the
                // register-homing copy below carries, and for the same reason.
                // The port implements both from ONE shared loopExtendStarts, so
                // a guard added to only one of these two makes the compilers
                // disagree about every frame in the program.
                if (ivStart[v].integerValue > latchEnd) continue;
                ivStart[v] = @(loopLo);
            }
        }
    }

    // A function with inline asm is refused outright: an asm body can name a
    // local's slot directly ({{XTLOCAL}}), and nothing here can see that use.
    // Address-taken values and DECLARED PINNED LOCALS keep private slots for the
    // same reason — the slot address escapes the interval.
    BOOL hasAsmBody = NO;
    NSMutableSet<NSNumber *> *noShare = [NSMutableSet set];
    for (XTIRBlock *blk in ctx.fn.blocks) {
        for (XTIRInsn *ins in blk.instructions) {
            if (ins.opcode == XTIROpAsm) hasAsmBody = YES;
            if (ins.opcode == XTIROpAddrOf && ins.operands.count >= 1
                && ins.operands[0].kind == XTIROperandKindUse)
                [noShare addObject:@(ins.operands[0].valueId)];
        }
    }
    for (XTIRPinnedLocal *pl in ctx.fn.frameInfo.pinnedLocals)
        if (pl.valueId) [noShare addObject:@(pl.valueId)];
    // PHI results and their inputs never share.
    //
    // A phi is realised as a COPY at the end of each predecessor: the incoming
    // value is read there and the phi's slot written there, both at a point
    // where SSA liveness says the phi result is not yet live. So a slot shared
    // with anything live on that edge is clobbered by the copy, and no amount of
    // interval reasoning about the phi result sees it — an independent liveness
    // verifier over this colouring reports ZERO conflicts while the code is
    // still wrong, which is what pointed here. Same shape as the lost-copy bug
    // the homing allocator hit in #683.
    for (XTIRBlock *blk in ctx.fn.blocks)
        for (XTIRInsn *phi in blk.phiNodes) {
            if (phi.result) [noShare addObject:@(phi.result.valueId)];
            for (XTIROperand *o in phi.operands)
                if (o.kind == XTIROperandKindUse) [noShare addObject:@(o.valueId)];
        }
    // Only a value still DEFINED in this function may be coloured. Passes run
    // before codegen (VaArgExpand runs unconditionally, even at -O0) rewrite
    // instructions away and leave their result ids registered with no remaining
    // def -- 29 of them in Stdio$printf alone. Those keep private slots, and
    // "defined" is derived from the IR rather than from whether the interval
    // pass happens to hold a key for them: the two compilers agree on every
    // interval they COMPUTE but not on which dead ids they carry, and using map
    // presence as the test let that difference decide the frame layout.
    NSMutableSet<NSNumber *> *definedVals = [NSMutableSet set];
    for (XTIRBlock *blk in ctx.fn.blocks) {
        for (XTIRInsn *p in blk.phiNodes)     if (p.result) [definedVals addObject:@(p.result.valueId)];
        for (XTIRInsn *i in blk.instructions) if (i.result) [definedVals addObject:@(i.result.valueId)];
        if (blk.terminator && blk.terminator.result)
            [definedVals addObject:@(blk.terminator.result.valueId)];
    }
    // Bug 065. Two facts about the ported back end decide this function's
    // layout, and both come from the same place: the port reads IR TEXT, and
    // XTIRPrintContext renumbers value ids DENSELY PER FUNCTION.
    //
    //  (a) the text has no HOLES. An id whose defining instruction a pass
    //      deleted stays registered here but is never printed, so the port does
    //      not know it exists. Giving it a private slot made this frame bigger
    //      than the port's by exactly the dead count.
    //  (b) the text is renumbered in the order values are FIRST WRITTEN, which
    //      is not the order they were CREATED. A pass that makes a new
    //      instruction with a high id and inserts it early flips the two.
    //      Every tie-break on the raw id therefore breaks the other way in the
    //      port — 37 such inversions in Array$_grow alone.
    //
    // So the id space is filtered to what the function CONTAINS, and everything
    // that observes id ORDER uses the printer's numbering instead of the raw
    // one. (SSA variable space only: vtable slots are positional and a `_`
    // entry is load-bearing for respondsTo / optional protocol methods.)
    NSMutableSet<NSNumber *> *presentVals = [NSMutableSet set];
    NSMutableDictionary<NSNumber *, NSNumber *> *denseIdx = [NSMutableDictionary dictionary];
    __block NSUInteger denseNext = 0;
    void (^see)(NSUInteger) = ^(NSUInteger vid) {
        [presentVals addObject:@(vid)];
        if (!denseIdx[@(vid)]) denseIdx[@(vid)] = @(denseNext++);
    };
    for (NSUInteger p = 0; p < ctx.fn.paramTypes.count; p++) see(p);
    for (XTIRPinnedLocal *lo in ctx.fn.frameInfo.pinnedLocals) see(lo.valueId);
    for (XTIRBlock *blk in ctx.fn.blocks) {
        NSMutableArray<XTIRInsn *> *all = [blk.phiNodes mutableCopy] ?: [NSMutableArray array];
        [all addObjectsFromArray:blk.instructions];
        if (blk.terminator) [all addObject:blk.terminator];
        for (XTIRInsn *ins in all) {
            if (ins.result) see(ins.result.valueId);
            // The memory token is a SECOND result, beside `result`, and printed
            // like one. Omitting it drops LIVE ids and shrinks frames at -O0 —
            // how three earlier attempts at this bug went wrong.
            if (ins.memoryResult) see(ins.memoryResult.valueId);
        }
    }
    // Operand-only ids last, so a dangling use still gets a deterministic place.
    for (XTIRBlock *blk in ctx.fn.blocks) {
        NSMutableArray<XTIRInsn *> *all = [blk.phiNodes mutableCopy] ?: [NSMutableArray array];
        [all addObjectsFromArray:blk.instructions];
        if (blk.terminator) [all addObject:blk.terminator];
        for (XTIRInsn *ins in all)
            for (XTIROperand *o in ins.operands)
                if (o.kind == XTIROperandKindUse) see(o.valueId);
    }
    ctx.denseIdx = denseIdx;
    NSComparisonResult (^byDense)(NSNumber *, NSNumber *) = ^(NSNumber *a, NSNumber *b) {
        NSNumber *da = denseIdx[a], *db = denseIdx[b];
        if (da && db) return [da compare:db];
        return [a compare:b];
    };

    BOOL colourable = !hasAsmBody;
    NSMutableArray<NSNumber *> *order = [NSMutableArray array];
    for (NSUInteger vid = 0; vid < n; vid++) {
        XTIRValue *v = [ctx.fn valueForId:vid];
        BOOL agg = (v && v.type && v.type.kind == XTIRTypeKindAgg);
        BOOL taken = [noShare containsObject:@(vid)];
        if (colourable && !agg && !taken && [definedVals containsObject:@(vid)]
            && ivStart[@(vid)] && ivEnd[@(vid)])
            [order addObject:@(vid)];
    }
    [order sortUsingComparator:^NSComparisonResult(NSNumber *a, NSNumber *b) {
        NSInteger sa = ivStart[a].integerValue, sb = ivStart[b].integerValue;
        if (sa != sb) return sa < sb ? NSOrderedAscending : NSOrderedDescending;
        return byDense(a, b);                     // 065: the printer's order
    }];
    NSMutableSet<NSNumber *> *shared = [NSMutableSet setWithArray:order];

    NSUInteger cur = maxOut + 16;              // [0..maxOut)=outgoing args, then x29/x30
    for (NSUInteger vid = 0; vid < n; vid++) [offs addObject:@(0)];

    // Pass 1: every value that cannot share keeps its own slot, in the order
    // the IR TEXT numbers them (065) — the port assigns from that text, so any
    // other order lays the frame out differently for the same program.
    NSArray<NSNumber *> *pass1 = [[presentVals allObjects] sortedArrayUsingComparator:
        ^NSComparisonResult(NSNumber *a, NSNumber *b) { return byDense(a, b); }];
    // The aggregates wait for the top of the frame (below).
    NSMutableArray<NSNumber *> *aggs = [NSMutableArray array];
    for (NSNumber *vidN in pass1) {
        NSUInteger vid = vidN.unsignedIntegerValue;
        if (vid >= n) continue;
        if ([shared containsObject:@(vid)]) continue;
        XTIRValue *v = [ctx.fn valueForId:vid];
        if (v && v.type && v.type.kind == XTIRTypeKindAgg) { [aggs addObject:vidN]; continue; }
        NSUInteger w = 8;
        if (v && v.type && v.type.kind == XTIRTypeKindAgg) {
            NSUInteger agg = [self arm64AggSize:v.type.layout];
            w = (agg + 7) & ~(NSUInteger)7;
            if (w < 8) w = 8;
            // An aggregate of 16 bytes or more starts on a 16-byte boundary
            // (sp is 16-aligned), so a 16-byte access to it never straddles a
            // cache line. A local array 8 bytes off was what a vectorised loop
            // over it paid for: mem_copy ran 1.6 s against 0.9 s aligned.
            if (w >= 16)
                cur = (cur + 15) & ~(NSUInteger)15;
        }
        offs[vid] = @(cur);
        cur += w;
    }

    // Pass 2: colour the rest. A slot is reusable once its previous occupant's
    // interval has ENDED — strictly before this one starts, never equal, since
    // doubled positions make a def and a last-use at the same instruction share
    // a number.
    NSMutableArray<NSNumber *> *freeSlots = [NSMutableArray array];   // offsets
    NSMutableArray<NSNumber *> *freeUntil = [NSMutableArray array];   // their end
    for (NSNumber *vn in order) {
        NSInteger st = ivStart[vn].integerValue;
        NSInteger en = ivEnd[vn].integerValue;
        NSInteger pick = -1;
        for (NSUInteger i = 0; i < freeSlots.count; i++) {
            if (freeUntil[i].integerValue < st) {
                pick = freeSlots[i].integerValue;
                [freeSlots removeObjectAtIndex:i];
                [freeUntil removeObjectAtIndex:i];
                break;
            }
        }
        if (pick < 0) { pick = (NSInteger)cur; cur += 8; }
        offs[vn.unsignedIntegerValue] = @(pick);
        [freeSlots addObject:@(pick)];
        [freeUntil addObject:@(en)];
    }
    ctx.slotOffsets = offs;
    [self verifySlotsForCtx:ctx];

    // Reserve a slot for the incoming x8 sret pointer when this function returns
    // a >16-byte non-HFA aggregate (an HFA returns in v-registers and needs none).
    ctx.sretSaveOffset = 0;
    XTIRType *rt = ctx.fn.returnType;
    if (rt && rt.kind == XTIRTypeKindAgg
        && [self arm64AggHFA:rt.layout elemKind:NULL] == 0
        && [self arm64AggSize:rt.layout] > 16) {
        ctx.sretSaveOffset = cur;
        cur += 8;
    }
    // The spilled vectors' 16-byte slots, in the order they were given up,
    // after the value slots (the port's buildSlots).
    if (ctx.vSpillOrder.count) {
        cur = (cur + 15) & ~(NSUInteger)15;
        for (NSNumber *v in ctx.vSpillOrder) {
            ctx.vSpill[v] = @(cur);
            cur += 16;
        }
        for (NSNumber *m in ctx.vSpillAlias)
            ctx.vSpill[m] = ctx.vSpill[ctx.vSpillAlias[m]];
    }
    // The aggregates last (#35), just under the canary: a write that runs off
    // the end of a local array meets the guard before it meets another value, a
    // spilled vector or the saved result pointer, as GCC lays its arrays out. A
    // frame with an aggregate always has the canary. As the port.
    for (NSNumber *vidN in aggs) {
        XTIRValue *v = [ctx.fn valueForId:vidN.unsignedIntegerValue];
        NSUInteger agg = [self arm64AggSize:v.type.layout];
        NSUInteger w = (agg + 7) & ~(NSUInteger)7;
        if (w < 8) w = 8;
        if (w >= 16)
            cur = (cur + 15) & ~(NSUInteger)15;
        offs[vidN.unsignedIntegerValue] = @(cur);
        cur += w;
    }
    // The stack canary: a frame with an aggregate or a taken address (what a
    // write can run along) gets a guard word just above its value slots, under
    // the save area and the caller's frame that such a write would reach next.
    // Stored on entry, compared on every return.
    ctx.canaryOff = 0;
    {
        NSUInteger alo = 0, ahi = 0;
        [[self class] aliasableRangeForCtx:ctx lo:&alo hi:&ahi];
        if (ahi > alo) {
            cur = (cur + 7) & ~(NSUInteger)7;
            ctx.canaryOff = cur;
            cur += 16;
        }
    }
    // A `:constantTime` function saves the caller's DIT here (#1040, rule 6).
    ctx.ditOff = 0;
    if (ctx.fn.constantTime) {
        cur = (cur + 7) & ~(NSUInteger)7;
        ctx.ditOff = cur;
        cur += 8;
    }
    ctx.valueSlotEnd = cur;                   // save area (if any) starts here
    NSUInteger bytes = (cur + 15) & ~(NSUInteger)15;   // round up to 16
    if (bytes < 16) bytes = 16;
    // Frame ceiling. The old 16 KB budget existed because a frame-slot access
    // was a bare `str/ldr <reg>, [sp, #off]` whose scaled immediate tops out
    // at 16380 (w/s view); every slot access now routes through spMemForOff,
    // which stages an out-of-range offset in x9 and goes register-indirect —
    // so a big frame is merely slower at its far end, not a compile error
    // (fuzz seeds 95/165/267: valid programs refused at the DEFAULT -O3, or
    // at -O0 outright). What remains is a sanity ceiling far above anything a
    // real program should reach — 4 MB, half a typical 8 MB thread stack —
    // failing loudly rather than emitting a frame that faults the guard page.
    if (bytes > 4u * 1024u * 1024u) {
        [NSException raise:@"XTFrameBudgetExceeded"
                    format:@"function '%@' needs %lu frame bytes, exceeding the "
                           @"4 MB arm64 frame ceiling — split it into smaller "
                           @"functions or reduce large locals",
                           ctx.fn.name, (unsigned long)bytes];
    }
    ctx.frameSize = bytes;
}

// AAPCS argument classification — the SINGLE source of truth for where each arg
// lives, shared by maxOutStack sizing, caller marshalling, and callee param
// loading so their stack offsets can never drift. Walk `argTypes` (an NSNull
// entry means an untyped immediate → a 4-byte GP scalar) assigning each to a GP
// or FP register while the bank has room, else to the outgoing stack area
// (natural size, naturally aligned — Apple packs stack args to their real size,
// not 8-byte slots). Returns a parallel array of stack offsets: -1 for a
// register arg, else its byte offset within the outgoing area. *total (if given)
// gets the 16-rounded total stack bytes. Aggregates consume registers like
// marshalAggArg and are never stacked here (an overflowing aggregate is left in
// no-home, matching the pre-existing "stack-passed aggregate unsupported").
+ (NSArray<NSNumber *> *)arm64ArgStackOffsets:(NSArray *)argTypes
                                       startGP:(int)gpIdx startFP:(int)fpIdx
                                    totalBytes:(NSUInteger *)total {
    return [self arm64ArgStackOffsets:argTypes startGP:gpIdx startFP:fpIdx
                           totalBytes:total variadicFrom:-1];
}

// `variadicFrom` >= 0 marks the first C-VARIADIC tail argument: on Darwin the
// entire tail goes on the STACK in 8-byte slots however many registers remain
// (Apple's AAPCS deviation — a register-passed tail is what printf reads as
// garbage). -1 = no C-variadic tail (every existing caller). The xtc
// pack-buffer convention never reaches this: its callees take the buffer
// pointer as an ordinary named argument.
+ (NSArray<NSNumber *> *)arm64ArgStackOffsets:(NSArray *)argTypes
                                       startGP:(int)gpIdx startFP:(int)fpIdx
                                    totalBytes:(NSUInteger *)total
                                  variadicFrom:(NSInteger)vfrom {
    NSMutableArray<NSNumber *> *offs = [NSMutableArray arrayWithCapacity:argTypes.count];
    NSUInteger stackOff = 0;
    NSInteger argIdx = -1;
    // One overflow slot. Darwin packs the argument to its natural size; AAPCS64
    // rounds every one up to 8 bytes and aligns it to 8. Both the marshalling
    // site and the parameter-reading site come through here, so they cannot
    // disagree about which rule is in force.
    NSUInteger (^slot)(NSUInteger) = ^NSUInteger(NSUInteger sz) {
        return sArm64Aapcs64Abi ? 8 : sz;
    };
    for (id entry in argTypes) {
        argIdx++;
        if (vfrom >= 0 && argIdx >= vfrom) {
            stackOff = (stackOff + 7) & ~(NSUInteger)7;   // 8-byte slots, 8-aligned
            [offs addObject:@((NSInteger)stackOff)];
            stackOff += 8;
            continue;
        }
        // A half (arm64HalfTypes) is a float packed in two bytes.
        BOOL isHalf = [entry isKindOfClass:[NSString class]];
        XTIRType *ty = (entry == [NSNull null] || isHalf) ? nil : (XTIRType *)entry;
        BOOL isFloat = isHalf || (ty && XTIRTypeKindIsFloating(ty.kind));
        BOOL isAgg   = ty && ty.kind == XTIRTypeKindAgg;
        if (isAgg) {
            XTIRTypeKind ek = XTIRTypeKindVoid;
            NSUInteger hfa = [self arm64AggHFA:ty.layout elemKind:&ek];
            BOOL fits;
            if (hfa > 0) { fits = (fpIdx + (int)hfa <= 8); if (fits) fpIdx += (int)hfa; }
            else { NSUInteger nr = [self gpRegsForAgg:ty];
                   fits = (gpIdx + (int)nr <= 8); if (fits) gpIdx += (int)nr; }
            if (fits) {
                [offs addObject:@(-1)];
            } else {
                // Overflow: once an aggregate does not fit the remaining
                // registers it is passed ENTIRELY on the stack (AAPCS C.13),
                // 8-aligned, at its natural size — and the register bank is
                // then closed (NGRN/NSRN → 8) so no later arg backfills the
                // gap. Both the caller and the callee reach this, so their
                // offsets cannot drift. Was silently left in no-home before:
                // a struct past x7 (bug 20) and a callback pair past x7
                // (bug 21) read frame litter.
                if (hfa > 0) fpIdx = 8; else gpIdx = 8;
                NSUInteger sz = ([self arm64AggSize:ty.layout] + 7) & ~(NSUInteger)7;
                stackOff = (stackOff + 7) & ~(NSUInteger)7;
                [offs addObject:@((NSInteger)stackOff)]; stackOff += sz;
            }
        } else if (isFloat) {
            if (fpIdx < 8) { fpIdx++; [offs addObject:@(-1)]; }
            else {
                NSUInteger sz = slot(isHalf ? 2 : (ty.kind == XTIRTypeKindF64) ? 8 : 4);
                stackOff = (stackOff + sz - 1) & ~(sz - 1);
                [offs addObject:@((NSInteger)stackOff)]; stackOff += sz;
            }
        } else {
            if (gpIdx < 8) { gpIdx++; [offs addObject:@(-1)]; }
            else {
                NSUInteger sz = ty ? [self arm64FieldWidth:ty] : 4;
                if (sz == 0) sz = 4;
                sz = slot(sz);
                stackOff = (stackOff + sz - 1) & ~(sz - 1);
                [offs addObject:@((NSInteger)stackOff)]; stackOff += sz;
            }
        }
    }
    if (total) *total = (stackOff + 15) & ~(NSUInteger)15;
    return offs;
}


// A call straight to a named symbol, whatever the callee's placement. A banked
// or cloaked callee takes the same arguments in the same places; on arm64 the
// placement changes nothing, so a variadic one needs its tail on the stack like
// any other.
static BOOL arm64IsDirectCallOpcode(XTIROpcode op) {
    return op == XTIROpCall || op == XTIROpCallBanked || op == XTIROpCallCloaked;
}

// The first C-variadic TAIL index for a call insn, or -1. Only a direct call
// to a symbol marked variadic AND cabi qualifies (a bodyless `...` source
// declaration or a DWARF C import); the fixed count is the declared parameter
// list, whose IR signature carries a trailing Mem.
+ (NSInteger)arm64CVariadicFromForInsn:(XTIRInsn *)insn ctx:(XTArm64FnCtx *)ctx {
    // A dispatch to a variadic method says where its tail starts in its
    // calling convention (`CallConv::Va<N>`, N counting the receiver). A
    // protocol dispatch has no static class to ask, so without it its tail
    // stayed in registers, where the callee's va_start never looks (#664).
    if ((insn.opcode == XTIROpVTblDispatch || insn.opcode == XTIROpProtoDispatch) && insn.callConv.vaStart > 0)
        return (NSInteger)insn.callConv.vaStart - 1;
    if (insn.opcode == XTIROpVTblDispatch) {
        // An xc method: its tail goes on the stack, like any xc variadic. The
        // index is into the args AFTER the receiver, so self is not counted.
        XTIRSymbol *m = [self arm64VirtualCalleeForInsn:insn ctx:ctx];
        if (!m.attributes[@"variadic"].boolValue) return -1;
        NSInteger fixed = (NSInteger)m.function.paramTypes.count - 2;   // drop self and Mem
        return fixed >= 0 ? fixed : -1;
    }
    if (!arm64IsDirectCallOpcode(insn.opcode) || insn.operands.count < 2) return -1;
    XTIROperand *callee = insn.operands[0];
    if (callee.kind != XTIROperandKindSym) return -1;
    XTIRSymbol *sym = [ctx.module symbolForId:callee.symbolId];
    if (!sym || !sym.attributes[@"variadic"].boolValue) return -1;
    // Under plain AAPCS64 a C-VARIADIC argument is placed exactly like a named
    // one — in a register while registers remain — and the tail is not marked.
    // That is true of a callee that is NOT ours (bionic's printf was compiled
    // by clang and reads its variadic arguments out of its own register save
    // area), and only of one: an xtc-BODIED variadic is our function, and our
    // va_list is this back end's — the first incoming STACK argument. Leaving
    // ITS tail in registers pointed va_start at an address the caller never
    // wrote, which is why android printed garbage where arm64 did not.
    if (sArm64Aapcs64Abi && sym.attributes[@"cabi"].boolValue) return -1;
    // Every other variadic call places its tail on the stack under that
    // convention — not just a C import. Since arm64 uses the native AAPCS
    // va_list (bug 179), an xc variadic (marked `variadic`, not `cabi`) is
    // called the same way, so its callee's va_start finds the tail where the
    // caller wrote it.
    NSInteger fixed = (NSInteger)sym.function.paramTypes.count - 1;   // drop Mem
    return fixed >= 0 ? fixed : -1;
}

// Bytes the current function's FIXED params spilled to the incoming stack — the
// gap between sp+frameSize and the first variadic arg for va_start (bug 179).
// Lays the fixed (non-Memory) param types out through the same arg-slot rule the
// caller marshalled with, so the two cannot disagree. Usually 0: a handful of
// fixed args ride x0-x7 / v0-v7.
+ (NSUInteger)arm64FixedParamStackBytes:(XTArm64FnCtx *)ctx {
    NSMutableArray *fixedTypes = [NSMutableArray array];
    for (XTIRType *t in ctx.fn.paramTypes) {
        if (t && t.kind == XTIRTypeKindMemory) continue;
        [fixedTypes addObject:t ?: (id)[NSNull null]];
    }
    NSUInteger bytes = 0;
    [self arm64ArgStackOffsets:fixedTypes startGP:0 startFP:0
                    totalBytes:&bytes variadicFrom:-1];
    return bytes;
}

// Words of variadic tail a forwarder relays into a callee's outgoing slots
// (bug 179). The count can't be known (the format decides at run time), so it
// is capped — 16 words / 128 bytes, exactly as the pack-buffer targets cap it.
static const NSUInteger kArm64VaForwardWords = 16;

// An xc variadic: its tail arrives through a pack pointer, its last parameter,
// so a call to it is an ordinary fixed-argument call (#1315). As the port.
static BOOL arm64PackedSym(XTIRSymbol *s) {
    return s && s.attributes[@"variadic"].boolValue && !s.attributes[@"cabi"].boolValue &&
           !s.attributes[@"exported"].boolValue;
}

// YES if this is a DIRECT call, inside a `vaforward` function, to a variadic
// callee — i.e. a `void say(fmt, ...) { fmt2(fmt, ...); }` forward. Such a call
// re-passes this function's own incoming variadic tail; with no shared buffer
// on arm64 that means copying the tail into the callee's outgoing slots.
// Only between C-convention variadics: an xc variadic forwards by passing its
// pack pointer on, an ordinary argument (#1315).
+ (BOOL)arm64VaForwardRelayForInsn:(XTIRInsn *)insn ctx:(XTArm64FnCtx *)ctx {
    XTIRSymbol *own = [ctx.module symbolForName:ctx.fn.name];
    if (!own.attributes[@"vaforward"].boolValue || arm64PackedSym(own)) return NO;
    if (insn.opcode == XTIROpVTblDispatch) {
        XTIRSymbol *m = [self arm64VirtualCalleeForInsn:insn ctx:ctx];
        return m.attributes[@"variadic"].boolValue && !arm64PackedSym(m);
    }
    if (!arm64IsDirectCallOpcode(insn.opcode) || insn.operands.count < 2) return NO;
    XTIROperand *callee = insn.operands[0];
    if (callee.kind != XTIROperandKindSym) return NO;
    XTIRSymbol *cs = [ctx.module symbolForId:callee.symbolId];
    return cs.attributes[@"variadic"].boolValue && !arm64PackedSym(cs);
}

// The method a VTblDispatch reaches through its receiver's STATIC class, or
// nil. The IR names no callee on a virtual call, but the receiver's type is a
// pointer to the class's layout, every method of that class takes `self` of
// that type, and the slot indexes `<Class>$vtbl`. Every override of a method
// has its shape, so the static class's entry answers whether the call is
// variadic and how many arguments are fixed (bug 572: a variadic method called
// virtually had its tail left in registers, where its va_start never looks).
static char kArm64VtblForSelfKey, kArm64VtblForSelfCountKey;
+ (nullable XTIRSymbol *)arm64VirtualCalleeForInsn:(XTIRInsn *)insn ctx:(XTArm64FnCtx *)ctx {
    if (insn.opcode != XTIROpVTblDispatch || insn.operands.count < 2) return nil;
    XTIROperand *recv = insn.operands[0], *slot = insn.operands[1];
    if (recv.kind != XTIROperandKindUse || slot.kind != XTIROperandKindImmI) return nil;
    XTIRType *rt = [ctx.fn valueForId:recv.valueId].type;
    if (rt.kind != XTIRTypeKindPtr || rt.pointeeType.kind != XTIRTypeKindAgg) return nil;
    // Types compare by their printed spelling, which is what the xc compiler's
    // back end reads — the two must pick the same method.
    NSString *want = [XTIRPrinter stringFromType:rt module:ctx.module];
    // The vtable depends only on `want`: the first instance method (in symbol
    // order) whose self is that type names it. Found once per type and module:
    // the scan below, run for every virtual call and printing every function's
    // first parameter type, was most of a big module's arm64 compile
    // (xcc.xc, 2026-11-02).
    NSMutableDictionary *cache = objc_getAssociatedObject(ctx.module, &kArm64VtblForSelfKey);
    NSNumber *cachedN = objc_getAssociatedObject(ctx.module, &kArm64VtblForSelfCountKey);
    if (!cache || cachedN.unsignedIntegerValue != ctx.module.symbols.count) {
        cache = [NSMutableDictionary dictionary];
        objc_setAssociatedObject(ctx.module, &kArm64VtblForSelfKey, cache, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(ctx.module, &kArm64VtblForSelfCountKey, @(ctx.module.symbols.count),
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    id hit = cache[want];
    if (!hit) {
        hit = [NSNull null];
        for (XTIRSymbol *s in ctx.module.symbols) {
            if (s.kind != XTIRSymbolKindFunction || s.function.paramTypes.count == 0) continue;
            NSRange d = [s.name rangeOfString:@"$"];
            if (d.location == NSNotFound || d.location == 0) continue;
            XTIRType *self0 = s.function.paramTypes.firstObject;
            if (![[XTIRPrinter stringFromType:self0 module:ctx.module] isEqualToString:want]) continue;
            // An INSTANCE method of the class: one its vtable lists. A static
            // method whose first parameter happens to be the same class (a
            // `Log.warning(String*)`) is not one.
            NSString *cls = [s.name substringToIndex:d.location];
            XTIRSymbol *vt = [ctx.module symbolForName:[cls stringByAppendingString:@"$vtbl"]];
            if (!vt || vt.kind != XTIRSymbolKindVTable || ![vt.vtableEntryNames containsObject:s.name]) continue;
            hit = vt;
            break;
        }
        cache[want] = hit;
    }
    if (hit == [NSNull null]) return nil;
    XTIRSymbol *vt = hit;
    int64_t k = slot.intValue;
    if (k < 0 || (NSUInteger)k >= vt.vtableEntryNames.count) return nil;
    return [ctx.module symbolForName:vt.vtableEntryNames[(NSUInteger)k]];
}

// The arg IR types of a call insn, in order — NSNull for an untyped immediate.
// `first` is the operand index of the first arg; `argCount` how many; the last
// operand (Memory token) is excluded by the caller's argCount.
+ (NSArray *)arm64ArgTypesForInsn:(XTIRInsn *)insn from:(NSUInteger)first
                            count:(NSUInteger)argCount ctx:(XTArm64FnCtx *)ctx {
    NSMutableArray *types = [NSMutableArray arrayWithCapacity:argCount];
    XTIRSymbol *hs = [self arm64HalfCalleeForInsn:insn from:first ctx:ctx];
    for (NSUInteger i = 0; i < argCount; i++) {
        XTIROperand *a = insn.operands[first + i];
        XTIRValue *av = (a.kind == XTIROperandKindUse) ? [ctx.fn valueForId:a.valueId] : nil;
        if ([self arm64Half:hs at:i])
            [types addObject:@"half"];
        else
            [types addObject:(av && av.type) ? (id)av.type : (id)[NSNull null]];
    }
    return types;
}

// A 16-bit float the C ABI passes travels as an F32 holding its bits (the
// lowering's carrier), and its symbol marks it `half_<i>`. In a register that
// is all there is to it; on the stack Darwin packs one in two bytes, as clang
// does, where a float takes four. Plain AAPCS64 gives every stack argument
// eight bytes, so only Darwin reads the marks, and the classifier sees such an
// argument as the string "half" in place of its type. As the port.
+ (BOOL)arm64Half:(nullable XTIRSymbol *)sym at:(NSUInteger)i {
    return sym && [sym.attributes[[NSString stringWithFormat:@"half_%lu", (unsigned long)i]] boolValue];
}

// The symbol whose marks a call's arguments take: a direct call's, under
// Darwin's packing. nil otherwise.
+ (nullable XTIRSymbol *)arm64HalfCalleeForInsn:(XTIRInsn *)insn from:(NSUInteger)first
                                            ctx:(XTArm64FnCtx *)ctx {
    if (sArm64Aapcs64Abi || first != 1 || !arm64IsDirectCallOpcode(insn.opcode)) return nil;
    XTIROperand *c = insn.operands[0];
    return c.kind == XTIROperandKindSym ? [ctx.module symbolForId:c.symbolId] : nil;
}

// Outgoing stack bytes a single call insn needs (0 for non-calls / all-register
// calls). Mirrors each call opcode's arg range + starting GP index so the size
// computed here matches what the marshalling actually emits.
+ (NSUInteger)arm64OutStackBytesForInsn:(XTIRInsn *)insn ctx:(XTArm64FnCtx *)ctx {
    NSUInteger first, argCount; int startGP;
    switch (insn.opcode) {
        case XTIROpCall: case XTIROpCallBanked: case XTIROpCallCloaked:
        case XTIROpCallIndirect:
            if (insn.operands.count < 2) return 0;
            first = 1; argCount = insn.operands.count - 2; startGP = 0;
            break;
        case XTIROpVTblDispatch:
            if (insn.operands.count < 3) return 0;
            first = 2; argCount = insn.operands.count - 3; startGP = 1;  // receiver in x0
            break;
        case XTIROpProtoDispatch:
            if (insn.operands.count < 4) return 0;
            first = 3; argCount = insn.operands.count - 4; startGP = 1;  // receiver in x0
            break;
        default:
            return 0;
    }
    NSArray *types = [self arm64ArgTypesForInsn:insn from:first count:argCount ctx:ctx];
    NSUInteger total = 0;
    [self arm64ArgStackOffsets:types startGP:startGP startFP:0 totalBytes:&total
                  variadicFrom:[self arm64CVariadicFromForInsn:insn ctx:ctx]];
    // A forwarding call re-passes 128 bytes of the incoming tail into the
    // outgoing slots after the explicit args, so the frame must reserve them.
    if ([self arm64VaForwardRelayForInsn:insn ctx:ctx])
        total += kArm64VaForwardWords * 8;
    return total;
}

// Marshal one scalar/pointer/float call argument to its AAPCS home. `stackOff < 0`
// → a register (advancing gpIdx/fpIdx); else → the outgoing stack area at
// [sp, #stackOff] (the area sits at the frame bottom, so sp-relative == area
// offset at the `bl`). Stack args use x9/w9 (GP) or s16/d16 (FP) as scratch —
// caller-saved temporaries free at the call boundary and distinct from the arg
// registers and the indirect-call fn pointer in x16.
+ (void)marshalArgOperand:(XTIROperand *)a value:(XTIRValue *)av
              stackOffset:(NSInteger)stackOff
                    gpIdx:(int *)gpIdx fpIdx:(int *)fpIdx ctx:(XTArm64FnCtx *)ctx {
    if (av && XTIRTypeKindIsFloating(av.type.kind)) {
        if (stackOff < 0) {
            [self loadValue:a.valueId intoReg:[self fregName:*fpIdx forType:av.type] ctx:ctx];
            (*fpIdx)++;
        } else {
            NSString *scratch = [self fregName:16 forType:av.type];   // s16/d16
            [self loadValue:a.valueId intoReg:scratch ctx:ctx];
            [ctx.out appendFormat:@"    str %@, [sp, #%ld]\n", scratch, (long)stackOff];
        }
    } else {
        if (stackOff < 0) {
            NSString *reg = av ? [self regName:*gpIdx forType:av.type]
                               : [NSString stringWithFormat:@"w%d", *gpIdx];
            // A narrow value whose home a 32-bit instruction wrote has a clear
            // top half, so it moves as `mov x, x`: the same bits, but the core
            // eliminates a 64-bit move at rename and a 32-bit one costs a
            // cycle — on the argument chain of every call (poly_dispatch's
            // accumulator, 1.2x). Writers that may leave the top half stale
            // (Trunc, a same-width cast, a call result, a parameter) keep `mov w`.
            NSString *home = (a.kind == XTIROperandKindUse) ? ctx.homeReg[@(a.valueId)] : nil;
            if (home && av && [reg hasPrefix:@"w"] && [home hasPrefix:@"x"]
                && [self writesW32:ctx.defOf[@(a.valueId)]]) {
                [self emitMove:[NSString stringWithFormat:@"x%d", *gpIdx] from:home ctx:ctx];
                (*gpIdx)++;
                return;
            }
            [self materialiseOperand:a intoReg:reg ctx:ctx];
            (*gpIdx)++;
        } else {
            NSString *scratch = (av && [self irTypeNeedsXReg:av.type]) ? @"x9" : @"w9";
            [self materialiseOperand:a intoReg:scratch ctx:ctx];
            [ctx.out appendFormat:@"    str %@, [sp, #%ld]\n", scratch, (long)stackOff];
        }
    }
}

// Whether `d` always writes its (narrow) result with a 32-bit instruction,
// which clears the register's top half.
+ (BOOL)writesW32:(XTIRInsn *)d {
    if (!d || !d.result) return NO;
    switch (d.opcode) {
        case XTIROpAdd: case XTIROpSub: case XTIROpMul:
        case XTIROpAnd: case XTIROpOr: case XTIROpXor:
        case XTIROpShl: case XTIROpLShr: case XTIROpAShr:
        case XTIROpLoad:
            return YES;
        default:
            return NO;
    }
}

+ (NSUInteger)slotOffsetForValue:(XTIRValueId)vid ctx:(XTArm64FnCtx *)ctx {
    if (ctx.slotOffsets && (NSUInteger)vid < ctx.slotOffsets.count) {
        return ctx.slotOffsets[(NSUInteger)vid].unsignedIntegerValue;
    }
    return 16 + 8 * (NSUInteger)vid;          // fallback (table not built)
}

#pragma mark - Register allocation (op-site homing)

// Whole-function "v1" allocator: give the most-used eligible SSA values
// a dedicated callee-saved register for the entire function. No liveness
// analysis is needed — each homed value owns its register, SSA dominance
// guarantees the def precedes every use, and callee-saved registers
// survive `bl` automatically (so a value homed across a call needs no
// spill). The result is that op sites read and write the home register
// directly (`add w19, w19, w20`) instead of the load/op/store stack-
// machine churn.
//
// Eligibility: a value is excluded when it is a Memory token, an
// aggregate, Void, never read, has its address taken (operand of AddrOf
// — it must live at a real stack address), or is a declared pinned local
// (its slot is what AddrOf computes, and inline-asm {{XTLOCAL}} planters
// reference that slot directly). A function containing inline asm is
// skipped entirely: an `asm { }` block can name a local that lowering
// resolved to a fixed sp-relative slot, and homing that value would make
// the asm read a stale slot.
//
// Compute SSA live intervals (for register reuse). Fills `startOf`/`endOf`
// (valueId → DOUBLED program point) and `phiResults` (ids defined by a Phi).
//
// Positions are doubled: a value's interval is [2·defPos+1, 2·lastLivePoint].
// The +1 on the def means a value whose last *read* and the def that *consumes*
// it land on the same instruction (`a₁ = fsqrt(a₀)` — reads a₀ then writes a₁
// into the same reg) get touching-but-non-overlapping intervals, so a serial
// chain may share one register (`fsqrt s8,s8 …`) instead of one-reg-per-value.
//
// Liveness is a textbook backward dataflow with the SSA phi rule: a phi operand
// (pred, v) is a use of v at the END of pred (live-out of pred), not a use in
// the phi's block; the phi result is a def in its block. The interval is a
// conservative OVER-approximation (it ignores lifetime holes and spans whole
// blocks a value is live-out of), so two values judged non-overlapping are
// provably never simultaneously live — the soundness condition for sharing.
+ (BOOL)opcodeEmitsCall:(XTIROpcode)op {
    // Direct calls plus the opcodes arm64 lowers to a hidden runtime bl — a
    // value live across any of these cannot survive in a caller-saved register.
    return op == XTIROpCall || op == XTIROpCallBanked || op == XTIROpCallCloaked
        || op == XTIROpCallIndirect || op == XTIROpCallBankedIndirect
        || op == XTIROpVTblDispatch || op == XTIROpProtoDispatch
        || op == XTIROpMemCopy || op == XTIROpMemSet
        || op == XTIROpRelease || op == XTIROpAutorelease
        || op == XTIROpWeakRegister || op == XTIROpWeakUnregister || op == XTIROpWeakLoad;
}

+ (void)computeLiveIntervalsForCtx:(XTArm64FnCtx *)ctx
                           startOf:(NSMutableDictionary<NSNumber *, NSNumber *> *)startOf
                             endOf:(NSMutableDictionary<NSNumber *, NSNumber *> *)endOf
                        phiResults:(NSMutableSet<NSNumber *> *)phiResults
                       crossesCall:(nullable NSMutableSet<NSNumber *> *)crossesCall {
    [self computeLiveIntervalsForCtx:ctx startOf:startOf endOf:endOf
                          phiResults:phiResults crossesCall:crossesCall blockEnds:nil];
}

// Independent check of the one invariant slot colouring must hold: at NO program
// point may two distinct values sharing a frame slot both be live. Deliberately
// shares nothing with the interval code it checks — plain backward dataflow,
// walked instruction by instruction — because the interval reasoning is exactly
// what has been wrong. Gated on XTC_VERIFY_SLOTS so it costs nothing normally.
+ (void)verifySlotsForCtx:(XTArm64FnCtx *)ctx {
    if (!getenv("XTC_VERIFY_SLOTS")) return;
    XTIRFunction *fn = ctx.fn;
    NSArray<XTIRBlock *> *blocks = fn.blocks;
    NSUInteger nb = blocks.count;
    if (nb == 0) return;

    NSMutableDictionary<NSValue *, NSNumber *> *idxOf = [NSMutableDictionary dictionary];
    for (NSUInteger i = 0; i < nb; i++)
        idxOf[[NSValue valueWithNonretainedObject:blocks[i]]] = @(i);

    NSMutableArray<NSMutableSet<NSNumber *> *> *useB = [NSMutableArray array];
    NSMutableArray<NSMutableSet<NSNumber *> *> *defB = [NSMutableArray array];
    NSMutableArray<NSMutableSet<NSNumber *> *> *liveIn = [NSMutableArray array];
    NSMutableArray<NSMutableSet<NSNumber *> *> *liveOut = [NSMutableArray array];
    for (NSUInteger i = 0; i < nb; i++) {
        [useB addObject:[NSMutableSet set]];  [defB addObject:[NSMutableSet set]];
        [liveIn addObject:[NSMutableSet set]]; [liveOut addObject:[NSMutableSet set]];
    }

    void (^scan)(XTIRInsn *, NSUInteger) = ^(XTIRInsn *insn, NSUInteger bi) {
        for (XTIROperand *o in insn.operands)
            if (o.kind == XTIROperandKindUse && ![defB[bi] containsObject:@(o.valueId)])
                [useB[bi] addObject:@(o.valueId)];
        if (insn.result) [defB[bi] addObject:@(insn.result.valueId)];
    };
    for (NSUInteger bi = 0; bi < nb; bi++) {
        for (XTIRInsn *p in blocks[bi].phiNodes) if (p.result) [defB[bi] addObject:@(p.result.valueId)];
        for (XTIRInsn *i in blocks[bi].instructions) scan(i, bi);
        if (blocks[bi].terminator) scan(blocks[bi].terminator, bi);
        // A phi operand is an EDGE use: live-out of the NAMED predecessor, not of
        // this block. Missing this is the classic way to under-report liveness.
        for (XTIRInsn *p in blocks[bi].phiNodes)
            for (NSUInteger k = 0; k + 1 < p.operands.count; k += 2) {
                XTIROperand *pb = p.operands[k], *pv = p.operands[k + 1];
                if (pb.kind != XTIROperandKindBlock || pv.kind != XTIROperandKindUse) continue;
                NSNumber *pi = idxOf[[NSValue valueWithNonretainedObject:pb.blockRef]];
                if (pi) [liveOut[pi.unsignedIntegerValue] addObject:@(pv.valueId)];
            }
    }

    BOOL changed = YES;
    while (changed) {
        changed = NO;
        for (NSInteger bi = (NSInteger)nb - 1; bi >= 0; bi--) {
            NSMutableSet<NSNumber *> *out = [liveOut[bi] mutableCopy];
            XTIRInsn *t = blocks[bi].terminator;
            if (t) for (XTIROperand *o in t.operands) {
                if (o.kind != XTIROperandKindBlock || !o.blockRef) continue;
                NSNumber *si = idxOf[[NSValue valueWithNonretainedObject:o.blockRef]];
                if (si) [out unionSet:liveIn[si.unsignedIntegerValue]];
            }
            NSMutableSet<NSNumber *> *in = [out mutableCopy];
            [in minusSet:defB[bi]];
            [in unionSet:useB[bi]];
            if (![out isEqualToSet:liveOut[bi]] || ![in isEqualToSet:liveIn[bi]]) {
                liveOut[bi] = out; liveIn[bi] = in; changed = YES;
            }
        }
    }

    // Walk each block backwards from its live-out set, checking the invariant at
    // every point.
    for (NSUInteger bi = 0; bi < nb; bi++) {
        NSMutableSet<NSNumber *> *live = [liveOut[bi] mutableCopy];
        NSMutableArray<XTIRInsn *> *body = [NSMutableArray array];
        [body addObjectsFromArray:blocks[bi].instructions];
        if (blocks[bi].terminator) [body addObject:blocks[bi].terminator];
        for (NSInteger ii = (NSInteger)body.count - 1; ii >= 0; ii--) {
            XTIRInsn *insn = body[ii];
            if (insn.result) [live removeObject:@(insn.result.valueId)];
            for (XTIROperand *o in insn.operands)
                if (o.kind == XTIROperandKindUse) [live addObject:@(o.valueId)];
            NSMutableDictionary<NSNumber *, NSNumber *> *bySlot = [NSMutableDictionary dictionary];
            for (NSNumber *v in live) {
                if (v.unsignedIntegerValue >= ctx.slotOffsets.count) continue;
                NSNumber *slot = ctx.slotOffsets[v.unsignedIntegerValue];
                NSNumber *other = bySlot[slot];
                if (other && ![other isEqual:v]) {
                    fprintf(stderr,
                        "SLOTCONFLICT fn=%s blk=%lu insn=%ld slot=%ld v%llu vs v%llu\n",
                        ctx.fn.name.UTF8String, (unsigned long)bi, (long)ii,
                        (long)slot.integerValue,
                        (unsigned long long)other.unsignedLongLongValue,
                        (unsigned long long)v.unsignedLongLongValue);
                }
                bySlot[slot] = v;
            }
        }
    }
}

static BOOL sameArm64Reg(NSString *a, NSString *b);

// The register a home names, whatever its view (sameArm64Reg): w19 and x19
// are one, s8, d8 and v8 another.
static NSString *armRegKey(NSString *r) {
    unichar c = [r characterAtIndex:0];
    return [NSString stringWithFormat:@"%@%@", (c == 'w' || c == 'x') ? @"g" : @"f", [r substringFromIndex:1]];
}

+ (BOOL)armPhiOkFn:(XTIRFunction *)fn join:(XTIRBlock *)J arm:(XTIRBlock *)A from:(XTIRBlock *)B
               phi:(XTIRInsn *)P u:(XTIRValueId)u w:(XTIRValueId)w reg:(NSString *)R
              phis:(NSSet<NSNumber *> *)phiResults addrTaken:(NSSet<NSNumber *> *)addrTaken
       crossesCall:(NSSet<NSNumber *> *)crossesCall gp:(NSArray<NSString *> *)gpRegs fp:(NSArray<NSString *> *)fpRegs
           startOf:(NSDictionary<NSNumber *, NSNumber *> *)startOf endOf:(NSDictionary<NSNumber *, NSNumber *> *)endOf
              uses:(NSCountedSet *)cnt refs:(NSCountedSet *)refs
             byReg:(NSDictionary<NSString *, NSMutableArray<NSNumber *> *> *)byReg
               ctx:(XTArm64FnCtx *)ctx {
    // A: one predecessor, B, and one successor, J.
    XTIRInsn *at = A.terminator;
    if (!at || at.opcode != XTIROpBranch || at.operands.count < 1 || at.operands[0].blockRef != J
        || A.phiNodes.count != 0) return NO;
    XTIRInsn *bt = B.terminator;
    if (!bt || bt.opcode != XTIROpCondBranch) return NO;
    BOOL bToA = NO;
    for (NSUInteger k = 1; k < bt.operands.count; k++)
        if (bt.operands[k].blockRef == A) bToA = YES;
    if (!bToA) return NO;
    // A has one predecessor: every branch to it is B's (or A's own).
    NSUInteger toA = 0;
    for (XTIROperand *op in bt.operands) if (op.blockRef == A) toA++;
    for (XTIROperand *op in at.operands) if (op.blockRef == A) toA++;
    if ([refs countForObject:[NSValue valueWithNonretainedObject:A]] != toA) return NO;
    BOOL homeFP = [R hasPrefix:@"d"] || [R hasPrefix:@"s"];
    for (NSUInteger q = 0; q < 2; q++) {
        XTIRValueId vid = q == 0 ? u : w;
        XTIRValue *vv = [fn valueForId:vid];
        if (!vv || !vv.type) return NO;
        XTIRTypeKind vk = vv.type.kind;
        if (vk == XTIRTypeKindMemory || vk == XTIRTypeKindAgg || vk == XTIRTypeKindVec) return NO;
        if (homeFP != XTIRTypeKindIsFloating(vk)) return NO;
        if ([phiResults containsObject:@(vid)] || [addrTaken containsObject:@(vid)]
            || !startOf[@(vid)] || !endOf[@(vid)]) return NO;
        if ([crossesCall containsObject:@(vid)] && !([gpRegs containsObject:R] || [fpRegs containsObject:R])) return NO;
    }
    // w is made in A; u is read only in B, in A up to w's def, and by P.
    NSInteger wAt = -1;
    for (NSUInteger i = 0; i < A.instructions.count; i++)
        if (A.instructions[i].result && A.instructions[i].result.valueId == w) wAt = (NSInteger)i;
    if (wAt < 0) return NO;
    // Counted, not searched: every read of u is in B, in A up to w's def,
    // or P's; every read of w is in A or P's.
    NSUInteger (^usesOf)(XTIRInsn *, XTIRValueId) = ^NSUInteger(XTIRInsn *n, XTIRValueId v) {
        NSUInteger c = 0;
        for (XTIROperand *op in n.operands) if (op.kind == XTIROperandKindUse && op.valueId == v) c++;
        return c;
    };
    NSUInteger uIn = usesOf(P, u), wIn = usesOf(P, w);
    for (XTIRInsn *n in B.instructions) uIn += usesOf(n, u);
    if (B.terminator) uIn += usesOf(B.terminator, u);
    for (NSUInteger i = 0; i < A.instructions.count; i++) {
        if ((NSInteger)i <= wAt) uIn += usesOf(A.instructions[i], u);
        wIn += usesOf(A.instructions[i], w);
    }
    if (A.terminator) wIn += usesOf(A.terminator, w);
    if ([cnt countForObject:@(u)] != uIn || [cnt countForObject:@(w)] != wIn) return NO;
    // Nothing else in R over the hull of u, w and P.
    XTIRValueId pv = P.result.valueId;
    if (!startOf[@(pv)] || !endOf[@(pv)]) return NO;
    NSInteger lo = startOf[@(u)].integerValue, hi = endOf[@(u)].integerValue;
    lo = MIN(lo, MIN(startOf[@(w)].integerValue, startOf[@(pv)].integerValue));
    hi = MAX(hi, MAX(endOf[@(w)].integerValue, endOf[@(pv)].integerValue));
    for (NSNumber *v in byReg[armRegKey(R)]) {
        XTIRValueId vid = (XTIRValueId)v.unsignedIntegerValue;
        if (vid == u || vid == w || vid == pv) continue;
        if (!startOf[v] || !endOf[v]) return NO;
        if (startOf[v].integerValue <= hi && lo <= endOf[v].integerValue) return NO;
    }
    return YES;
}

// `blockEnds` (optional) receives each block's LAST undoubled position, which is
// what slot colouring needs to find loop spans. Passing nil keeps the previous
// behaviour exactly, so the register allocator is unaffected.
+ (void)computeLiveIntervalsForCtx:(XTArm64FnCtx *)ctx
                           startOf:(NSMutableDictionary<NSNumber *, NSNumber *> *)startOf
                             endOf:(NSMutableDictionary<NSNumber *, NSNumber *> *)endOf
                        phiResults:(NSMutableSet<NSNumber *> *)phiResults
                       crossesCall:(nullable NSMutableSet<NSNumber *> *)crossesCall
                         blockEnds:(nullable NSMutableArray<NSNumber *> *)blockEndsOut {
    XTIRFunction *fn = ctx.fn;
    NSArray<XTIRBlock *> *blocks = fn.blocks;
    NSMutableArray<NSNumber *> *callPos = [NSMutableArray array];   // undoubled positions
    NSUInteger nb = blocks.count;
    if (nb == 0) return;

    NSMutableArray<NSMutableSet<NSNumber *> *> *defSet   = [NSMutableArray array];
    NSMutableArray<NSMutableSet<NSNumber *> *> *ueUse    = [NSMutableArray array]; // upward-exposed uses
    NSMutableArray<NSMutableSet<NSNumber *> *> *phiResAt = [NSMutableArray array];
    NSMutableArray<NSMutableSet<NSNumber *> *> *phiEdge  = [NSMutableArray array]; // by PRED index
    NSMutableArray<NSNumber *> *blkEnd = [NSMutableArray array];
    for (NSUInteger i = 0; i < nb; i++) {
        [defSet addObject:[NSMutableSet set]];   [ueUse addObject:[NSMutableSet set]];
        [phiResAt addObject:[NSMutableSet set]]; [phiEdge addObject:[NSMutableSet set]];
        [blkEnd addObject:@0];
    }
    NSMutableDictionary<NSNumber *, NSNumber *> *defPos  = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber *, NSNumber *> *lastUse = [NSMutableDictionary dictionary];

    // `pos` is __block so the bodyUse closure below reads the live value (a
    // by-value capture would freeze it at the block-start position, collapsing
    // every interval in the block to a single point).
    __block NSInteger pos = 0;
    for (NSUInteger bi = 0; bi < nb; bi++) {
        XTIRBlock *b = blocks[bi];
        NSMutableSet<NSNumber *> *defs = defSet[bi], *ue = ueUse[bi];
        for (XTIRInsn *phi in b.phiNodes) {
            if (phi.result) {
                defPos[@(phi.result.valueId)] = @(pos);
                [defs addObject:@(phi.result.valueId)];
                [phiResAt[bi] addObject:@(phi.result.valueId)];
                [phiResults addObject:@(phi.result.valueId)];
            }
            pos++;                                 // phi operands are edge uses (below)
        }
        void (^recordUse)(XTIROperand *) = ^(XTIROperand *o) {
            if (o.kind != XTIROperandKindUse) return;
            NSNumber *v = @(o.valueId);
            if (![defs containsObject:v]) [ue addObject:v];
            lastUse[v] = @(pos);
        };
        void (^bodyUse)(XTIRInsn *) = ^(XTIRInsn *insn) {
            for (XTIROperand *o in insn.operands) recordUse(o);
            // A Load/Store that folds its FieldAddr/ElementAddr pointer reads
            // that addr op's base (and index) directly at *this* position — the
            // address computation moves down to here. Extend those operands'
            // live ranges accordingly, or the allocator (seeing the index die at
            // the now-elided addr op) would reuse its register for a value
            // defined before the load/store and clobber the index.
            if (insn.operands.count >= 1 && insn.operands[0].kind == XTIROperandKindUse) {
                XTIRInsn *fa = ctx.foldInfo[@(insn.operands[0].valueId)];
                if (fa) for (XTIROperand *o in fa.operands) recordUse(o);
            }
            // A CondBranch that fuses its ICmp re-emits the `cmp` here, so the
            // ICmp's operands are read at *this* position (not the elided ICmp's)
            // — extend their live ranges, else the allocator reuses an operand's
            // register for a value defined between the ICmp and the branch (e.g.
            // a short-circuit's false constant) and clobbers it before the cmp.
            // A Select that fuses one does the same, for the same reason.
            if (((insn.opcode == XTIROpCondBranch && insn.operands.count >= 1) ||
                 (insn.opcode == XTIROpSelect && insn.operands.count >= 1)) &&
                insn.operands[0].kind == XTIROperandKindUse &&
                [ctx.fusedCmps containsObject:@(insn.operands[0].valueId)]) {
                XTIRInsn *icmp = ctx.defOf[@(insn.operands[0].valueId)];
                if (icmp) for (XTIROperand *o in icmp.operands) recordUse(o);
            }
            // A divide emitted as a fixed-point convert (`scvtf #k`) reads the
            // convert's integer source *here*, not where the elided convert
            // was: the convert may be far before it, hoisted out of the loop
            // the divide is in, and a value defined in between would take the
            // source's register (#1986).
            if (insn.opcode == XTIROpFDiv && insn.result && ctx.fixedCvts[@(insn.result.valueId)]) {
                for (XTIROperand *o in ctx.fixedCvts[@(insn.result.valueId)].operands) recordUse(o);
            }
            // A bit test reads the And's x at the branch (tbz/tbnz).
            if (insn.opcode == XTIROpCondBranch && insn.operands.count >= 1 &&
                insn.operands[0].kind == XTIROperandKindUse &&
                ctx.bitTests[@(insn.operands[0].valueId)]) {
                for (XTIROperand *o in ctx.bitTests[@(insn.operands[0].valueId)].operands) recordUse(o);
            }
            // And the same for a fused short-circuit `&&`: both comparisons are
            // emitted at the branch, so THEIR operands are read there too.
            if (insn.opcode == XTIROpCondBranch && insn.operands.count >= 1 &&
                insn.operands[0].kind == XTIROperandKindUse &&
                ctx.fusedAnds[@(insn.operands[0].valueId)]) {
                for (XTIRInsn *d in ctx.fusedAnds[@(insn.operands[0].valueId)])
                    for (XTIROperand *o in d.operands) recordUse(o);
            }
            // ...and for a fused `||`, whose two comparisons are emitted there too.
            if (insn.opcode == XTIROpCondBranch && insn.operands.count >= 1 &&
                insn.operands[0].kind == XTIROperandKindUse &&
                ctx.fusedOrs[@(insn.operands[0].valueId)]) {
                for (XTIRInsn *d in ctx.fusedOrs[@(insn.operands[0].valueId)])
                    for (XTIROperand *o in d.operands) recordUse(o);
            }
        };
        for (XTIRInsn *insn in b.instructions) {
            bodyUse(insn);
            if ([self opcodeEmitsCall:insn.opcode]) [callPos addObject:@(pos)];
            if (insn.result) { defPos[@(insn.result.valueId)] = @(pos); [defs addObject:@(insn.result.valueId)]; }
            pos++;
        }
        if (b.terminator) {
            bodyUse(b.terminator);
            if ([self opcodeEmitsCall:b.terminator.opcode]) [callPos addObject:@(pos)];
            pos++;
        }
        blkEnd[bi] = @(pos - 1);
    }

    // phi-edge uses + successor index lists.
    NSMutableArray<NSArray<NSNumber *> *> *succIdx = [NSMutableArray array];
    for (NSUInteger bi = 0; bi < nb; bi++) {
        NSMutableArray<NSNumber *> *s = [NSMutableArray array];
        XTIRInsn *t = blocks[bi].terminator;
        if (t) for (XTIROperand *o in t.operands)
            if (o.kind == XTIROperandKindBlock && o.blockRef) {
                NSUInteger si = [blocks indexOfObjectIdenticalTo:o.blockRef];
                if (si != NSNotFound) [s addObject:@(si)];
            }
        [succIdx addObject:s];
    }
    for (NSUInteger si = 0; si < nb; si++)
        for (XTIRInsn *phi in blocks[si].phiNodes)
            for (NSUInteger k = 0; k + 1 < phi.operands.count; k += 2) {
                XTIROperand *bo = phi.operands[k], *vo = phi.operands[k + 1];
                if (bo.kind != XTIROperandKindBlock || !bo.blockRef) continue;
                if (vo.kind != XTIROperandKindUse) continue;
                NSUInteger predBi = [blocks indexOfObjectIdenticalTo:bo.blockRef];
                if (predBi != NSNotFound) [phiEdge[predBi] addObject:@(vo.valueId)];
            }

    // Backward dataflow to a fixpoint.
    NSMutableArray<NSMutableSet<NSNumber *> *> *liveIn = [NSMutableArray array];
    NSMutableArray<NSMutableSet<NSNumber *> *> *liveOut = [NSMutableArray array];
    for (NSUInteger i = 0; i < nb; i++) { [liveIn addObject:[NSMutableSet set]]; [liveOut addObject:[NSMutableSet set]]; }
    BOOL changed = YES;
    while (changed) {
        changed = NO;
        for (NSInteger bi = (NSInteger)nb - 1; bi >= 0; bi--) {
            NSMutableSet<NSNumber *> *out = [phiEdge[bi] mutableCopy];
            for (NSNumber *sn in succIdx[bi]) {
                NSMutableSet *sin = [liveIn[sn.unsignedIntegerValue] mutableCopy];
                [sin minusSet:phiResAt[sn.unsignedIntegerValue]];
                [out unionSet:sin];
            }
            NSMutableSet<NSNumber *> *in = [ueUse[bi] mutableCopy];
            NSMutableSet *od = [out mutableCopy]; [od minusSet:defSet[bi]];
            [in unionSet:od];
            if (![out isEqualToSet:liveOut[bi]] || ![in isEqualToSet:liveIn[bi]]) {
                liveOut[bi] = out; liveIn[bi] = in; changed = YES;
            }
        }
    }

    // Interval end = max(last read, end of any block the value is live-out of).
    NSMutableDictionary<NSNumber *, NSNumber *> *endByVal = [NSMutableDictionary dictionary];
    for (NSUInteger bi = 0; bi < nb; bi++) {
        NSInteger be = 2 * blkEnd[bi].integerValue + 2;
        for (NSNumber *v in liveOut[bi]) {
            NSNumber *cur = endByVal[v];
            if (!cur || be > cur.integerValue) endByVal[v] = @(be);
        }
    }
    if (blockEndsOut) [blockEndsOut setArray:blkEnd];
    NSMutableSet<NSNumber *> *allVals = [NSMutableSet setWithArray:defPos.allKeys];
    [allVals addObjectsFromArray:lastUse.allKeys];
    // A value whose only consumer is a phi-edge operand has no body def-pos and
    // no body last-use, but it IS live-out of the predecessor (recorded in
    // endByVal). Without this it would default to the point interval [0,0] and
    // be judged non-overlapping with a value defined in that same predecessor
    // (e.g. an accumulator's identity Const), so the two would share a register
    // and the Const's def would clobber the param before the edge copy reads
    // it. Including the live-out keys gives such a param its true [0, live-out]
    // interval. (Surfaced by tail-recursion → loop, where a parameter flows
    // into the header phi as the preheader incoming with no other use.)
    [allVals addObjectsFromArray:endByVal.allKeys];
    for (NSNumber *v in allVals) {
        NSInteger st = defPos[v] ? 2 * defPos[v].integerValue + 1 : 0;  // 0 = param/entry-live
        NSInteger en = st;
        if (lastUse[v]) en = MAX(en, 2 * lastUse[v].integerValue);
        if (endByVal[v]) en = MAX(en, endByVal[v].integerValue);
        startOf[v] = @(st); endOf[v] = @(en);
    }
    // A phi whose predecessors all come before its block is written by their
    // edge copies, at their terminators: its interval starts at the first of
    // them and it shares registers like any other value (#22; the port's
    // forwardPhiStart). At the terminator's reads, not after: a branch whose
    // taken edge has copies makes them before it reads its condition.
    ctx.fwdPhis = [NSMutableSet set];
    // It crosses a call only from its own block on (the port's
    // finishIntervals explains), so the call test below keeps its own start.
    NSMutableDictionary<NSNumber *, NSNumber *> *callStart = [NSMutableDictionary dictionary];
    NSMapTable<XTIRBlock *, NSNumber *> *blkIdx = [NSMapTable strongToStrongObjectsMapTable];
    for (NSUInteger bi = 0; bi < nb; bi++) [blkIdx setObject:@(bi) forKey:blocks[bi]];
    for (NSUInteger bi = 0; bi < nb; bi++) {
        for (XTIRInsn *ph in blocks[bi].phiNodes) {
            if (!ph.result || ph.result.type.kind == XTIRTypeKindMemory) continue;
            NSNumber *v = @(ph.result.valueId);
            if (!startOf[v] || !defPos[v]) continue;
            NSInteger first = -1; BOOL fwd = YES;
            for (NSUInteger k = 0; k + 1 < ph.operands.count; k += 2) {
                XTIRBlock *pb = ph.operands[k].blockRef;
                NSNumber *pio = pb ? [blkIdx objectForKey:pb] : nil;
                NSUInteger pi = pio ? pio.unsignedIntegerValue : NSNotFound;
                if (pi == NSNotFound || pi >= bi) { fwd = NO; break; }
                NSInteger at = 2 * blkEnd[pi].integerValue;
                if (first < 0 || at < first) first = at;
            }
            if (fwd && first >= 0) { callStart[v] = startOf[v]; startOf[v] = @(first); [ctx.fwdPhis addObject:v]; }
        }
    }
    // A value crosses a call when a call's doubled position lies in its interval;
    // such a value may not use a caller-saved home. Conservative (over-approx
    // intervals only push more values to callee-saved).
    if (crossesCall)
        for (NSNumber *v in allVals) {
            NSInteger s = (callStart[v] ?: startOf[v]).integerValue, e = endOf[v].integerValue;
            for (NSNumber *cp in callPos) {
                NSInteger c = 2 * cp.integerValue;
                if (s <= c && c <= e) { [crossesCall addObject:v]; break; }
            }
        }
}

// Thread-safe ARC (private:docs/Design/threading.md §4.1). Class-level rather than
// per-call because the backend's entry point is a class method and the choice
// is a whole-module property: a program either can have two threads or cannot.
// Per-function parameter descriptors for a CHECKED build: the trap reporter
// walks frames and reads each function's arguments out of them, and only the
// back end knows where they sit. Accumulated during codegen, emitted once at
// the end of the module. Reset per module in assemblyFromModule — the back end
// has two callers (the xtcg process and the in-process corpus sweep), and state
// that survives between them is state one of them gets wrong.
static NSMutableArray<NSDictionary *> *sArm64MSFns = nil;

// Registers: GP values (integer / pointer) take x19..x27 (9 slots), FP
// values (F32/F64) take d8..d15 (8 slots, callee-saved low 64). When more
// values are eligible than registers, the most-used win — and now, when their
// live ranges don't overlap, several share one register (live-range reuse).
+ (void)recordMSFnForCtx:(XTArm64FnCtx *)ctx {
    if (sArm64MSFns) {
        NSMutableArray *ps = [NSMutableArray array];
        NSUInteger np = ctx.fn.paramTypes.count;
        for (NSUInteger p = 0; p < np; p++) {
            XTIRType *t = ctx.fn.paramTypes[p];
            if (t && t.kind == XTIRTypeKindMemory) continue;      // the memory token
            BOOL inReg = (ctx.homeReg[@(p)] != nil);
            NSArray *so = ctx.slotOffsets;
            NSUInteger off = (!inReg && p < so.count) ? [so[p] unsignedIntegerValue] : 0;
            NSUInteger width = t ? [self arm64FieldWidth:t] : 0;
            NSUInteger kind = 1;                               // 1 int, 2 ptr, 3 float
            if (t && t.kind == XTIRTypeKindPtr) kind = 2;
            else if (t && XTIRTypeKindIsFloating(t.kind)) kind = 3;
            // The home REGISTER number when there is one: a parameter in x19 is
            // recoverable from the frame chain (the callee-save area of any
            // frame inside this one holds it), which is the only way arguments
            // are ever visible here — the allocator homes essentially every
            // parameter in a register and spills none. A float home is in the
            // d bank, numbered from 64 as in the saved list below; a float
            // parameter can be homed outside a loop too.
            NSUInteger regNo = NSUIntegerMax;
            if (inReg) {
                NSString *rn = ctx.homeReg[@(p)];
                if ([rn hasPrefix:@"x"] || [rn hasPrefix:@"w"])
                    regNo = (NSUInteger)[[rn substringFromIndex:1] integerValue];
                else if ([rn hasPrefix:@"d"])
                    regNo = (NSUInteger)[[rn substringFromIndex:1] integerValue] + 64;
            }
            [ps addObject:@{ @"off": @(inReg ? NSUIntegerMax : off),
                             @"kw":  @((kind << 8) | (width & 0xFF)),
                             @"reg": @(regNo) }];
        }
        // The callee-save layout, so the walk can recover the registers of the
        // frames further out: emitCalleeSaves lays savedRegs down as pairs from
        // saveAreaOffset, so register k sits at saveAreaOffset + k*8.
        NSMutableArray *sr = [NSMutableArray array];
        for (NSString *rn in ctx.savedRegs) {
            if ([rn hasPrefix:@"x"] || [rn hasPrefix:@"d"])
                [sr addObject:@([[rn substringFromIndex:1] integerValue]
                                + ([rn hasPrefix:@"d"] ? 64 : 0))];
            else [sr addObject:@(-1)];
        }
        [sArm64MSFns addObject:@{ @"name": ctx.fn.name ?: @"?", @"params": ps,
                                  @"saveBase": @(ctx.valueSlotEnd),   // saveAreaOffset is assigned FROM this during prologue emission, i.e. after this point
                                  @"saved": sr }];
    }
}

// In a loop of several blocks, may the back-edge value v take its phi P's
// register? Yes when, within an iteration, nothing reads P after v is written:
// no read later in v's block, none in a block reachable from it without passing
// the header (which is where P becomes v anyway). A read includes one made at a
// consumer: a fused or folded instruction reads its producer's operands where it
// is emitted (a shared fmadd, an address fold into a load, a compare fused into
// a branch), so the readers of P's readers, two levels down, count too. A phi
// reading P itself is refused outright (its edge copy reads P late); one reading
// a value made from P reads that value's own register, so it does not count. So
// is an inner cycle through v's block that does not pass the header. mandelbrot's y = 2*x*y + cy
// is the case: its copy at the bottom of the loop was 11% of the loop.
static BOOL a64InsnReads(XTIRInsn *n, XTIRValueId x) {
    for (XTIROperand *o in n.operands)
        if (o.kind == XTIROperandKindUse && o.valueId == x) return YES;
    return NO;
}

+ (BOOL)coalesceAcrossFn:(XTIRFunction *)fn phi:(XTIRValueId)P value:(XTIRValueId)v
                  header:(NSUInteger)ti {
    NSArray<XTIRBlock *> *blocks = fn.blocks;
    NSUInteger nb = blocks.count;
    NSMapTable<XTIRInsn *, NSNumber *> *posOf = [NSMapTable strongToStrongObjectsMapTable];
    NSMapTable<XTIRInsn *, NSNumber *> *blkOf = [NSMapTable strongToStrongObjectsMapTable];
    NSInteger pos = 0, dBlk = -1, dPos = -1;
    for (NSUInteger bi = 0; bi < nb; bi++) {
        XTIRBlock *b = blocks[bi];
        for (XTIRInsn *ph in b.phiNodes) {
            if (ph.result && ph.result.valueId == v) return NO;   // v a phi: not this case
            if (a64InsnReads(ph, P)) return NO;
            pos++;
        }
        for (XTIRInsn *n in b.instructions) {
            [posOf setObject:@(pos) forKey:n];
            [blkOf setObject:@(bi) forKey:n];
            if (n.result && n.result.valueId == v) { dBlk = (NSInteger)bi; dPos = pos; }
            pos++;
        }
        if (b.terminator) {
            [posOf setObject:@(pos) forKey:b.terminator];
            [blkOf setObject:@(bi) forKey:b.terminator];
            pos++;
        }
    }
    if (dBlk < 0) return NO;
    // The values read from P one level down (v aside: its readers read v).
    NSMutableArray<NSNumber *> *lvl = [NSMutableArray arrayWithObject:@(P)];
    NSMutableArray<XTIRInsn *> *readers = [NSMutableArray array];
    for (NSUInteger depth = 0; depth < 3; depth++) {
        NSMutableArray<NSNumber *> *next = [NSMutableArray array];
        for (XTIRBlock *b in blocks) {
            NSMutableArray<XTIRInsn *> *all = [b.instructions mutableCopy];
            if (b.terminator) [all addObject:b.terminator];
            for (XTIRInsn *n in all) {
                BOOL hit = NO;
                for (NSNumber *x in lvl)
                    if (a64InsnReads(n, (XTIRValueId)x.unsignedLongLongValue)) { hit = YES; break; }
                if (!hit) continue;
                if ([readers indexOfObjectIdenticalTo:n] == NSNotFound) [readers addObject:n];
                if (n.result && n.result.valueId != v && depth < 2 && ![next containsObject:@(n.result.valueId)])
                    [next addObject:@(n.result.valueId)];
            }
        }
        lvl = next;
        if (lvl.count == 0) break;
    }
    // Blocks reachable from v's block without entering the header.
    NSMutableArray<NSNumber *> *reach = [NSMutableArray array];
    NSMutableArray<NSNumber *> *work = [NSMutableArray arrayWithObject:@(dBlk)];
    while (work.count) {
        NSInteger c = work.lastObject.integerValue;
        [work removeLastObject];
        XTIRInsn *t = blocks[(NSUInteger)c].terminator;
        if (!t) continue;
        for (XTIROperand *o in t.operands) {
            if (o.kind != XTIROperandKindBlock || !o.blockRef) continue;
            NSUInteger si = [blocks indexOfObjectIdenticalTo:o.blockRef];
            if (si == NSNotFound || si == ti) continue;
            if ((NSInteger)si == dBlk) return NO;          // a cycle missing the header
            if ([reach containsObject:@(si)]) continue;
            [reach addObject:@(si)];
            [work addObject:@(si)];
        }
    }
    for (XTIRInsn *n in readers) {
        NSNumber *po = [posOf objectForKey:n];
        if (!po) return NO;
        NSInteger rb = [blkOf objectForKey:n].integerValue;
        if (rb == dBlk && po.integerValue > dPos) return NO;
        if ([reach containsObject:@(rb)]) return NO;
    }
    return YES;
}

+ (void)allocateRegistersForCtx:(XTArm64FnCtx *)ctx {
    XTIRFunction *fn = ctx.fn;
    ctx.homeReg = [NSMutableDictionary dictionary];
    ctx.savedRegs = @[];

    NSArray<XTIRBlock *> *blocks = fn.blocks;
    NSUInteger nb = blocks.count;

    // Loop detection (structured-CFG heuristic): a terminator edge whose
    // target block sits at or before the source in declaration order is a
    // back-edge, and the contiguous block range [target .. source] is its
    // loop body. This front-end emits loop bodies as contiguous block
    // ranges, so the approximation is tight. We home values *used inside a
    // loop* — those are the ones whose per-iteration loads dominate
    // retired-instruction count. A static use-count threshold would
    // wrongly drop a loop-carried value read just once per iteration
    // (static count 1, dynamic count huge); loop membership is the signal
    // that tracks the actual runtime cost, and it also leaves cold,
    // loop-free leaf functions homing nothing (no added frame overhead).
    //
    // A block's *depth* is the number of nested back-edge ranges covering it,
    // so a value used in a doubly-nested inner loop (depth 2) outranks one used
    // in the enclosing loop (depth 1) for a home register — its per-iteration
    // cost is multiplied by the outer trip count, dwarfing the outer value's
    // even when the outer value has a higher static use count. (A flat "in a
    // loop" boolean would let a once-per-outer-iteration value squeeze the
    // hot inner-loop value out of the pool — exactly the LICM-hoisted backing
    // pointer that motivated this.)
    NSMutableArray<NSNumber *> *blkDepth = [NSMutableArray array];
    for (NSUInteger i = 0; i < nb; i++) [blkDepth addObject:@0];
    for (NSUInteger si = 0; si < nb; si++) {
        XTIRInsn *term = blocks[si].terminator;
        if (!term) continue;
        for (XTIROperand *o in term.operands) {
            if (o.kind == XTIROperandKindBlock && o.blockRef) {
                NSUInteger ti = [blocks indexOfObjectIdenticalTo:o.blockRef];
                if (ti != NSNotFound && ti <= si) {
                    for (NSUInteger b = ti; b <= si; b++)
                        blkDepth[b] = @(blkDepth[b].unsignedIntegerValue + 1);
                }
            }
        }
    }

    NSCountedSet *uses = [NSCountedSet set];
    NSMutableSet<NSNumber *> *addrTaken = [NSMutableSet set];
    NSMutableSet<NSNumber *> *hot = [NSMutableSet set];  // value used in a loop
    NSMutableDictionary<NSNumber *, NSNumber *> *hotDepth =
        [NSMutableDictionary dictionary];               // value → max loop depth
    __block BOOL hasAsm = NO;
    void (^scan)(XTIRInsn *, NSUInteger) = ^(XTIRInsn *insn, NSUInteger depth) {
        if (insn.opcode == XTIROpAsm) hasAsm = YES;
        if (insn.opcode == XTIROpAddrOf && insn.operands.count >= 1) {
            XTIROperand *o = insn.operands[0];
            if (o.kind == XTIROperandKindUse) [addrTaken addObject:@(o.valueId)];
        }
        for (XTIROperand *o in insn.operands) {
            if (o.kind == XTIROperandKindUse) {
                [uses addObject:@(o.valueId)];
                if (depth > 0) {
                    [hot addObject:@(o.valueId)];
                    NSNumber *cur = hotDepth[@(o.valueId)];
                    if (!cur || cur.unsignedIntegerValue < depth)
                        hotDepth[@(o.valueId)] = @(depth);
                }
            }
        }
    };
    for (NSUInteger si = 0; si < nb; si++) {
        XTIRBlock *b = blocks[si];
        NSUInteger depth = blkDepth[si].unsignedIntegerValue;
        for (XTIRInsn *p in b.phiNodes)     scan(p, depth);
        for (XTIRInsn *i in b.instructions) scan(i, depth);
        if (b.terminator)                   scan(b.terminator, depth);
    }
    if (hasAsm) return;                       // home nothing (slot-ref safety)

    // The callee-save area sits just past the value slots, and a 64-bit scaled
    // immediate reaches 32760, so a big value-slot region pushes it out of
    // range. This used to give up on homing entirely at that point — which
    // meant a function holding a few large arrays on the stack got NO register
    // allocation at all, and reloaded even a loop-invariant base pointer from
    // its slot on every iteration. emitCalleeSaves already stages an
    // out-of-range save/restore through x9, so there is nothing left to
    // protect against; the 4 MB frame ceiling in buildSlotTableForCtx is the
    // real bound.

    for (XTIRPinnedLocal *pl in fn.frameInfo.pinnedLocals) {
        [addrTaken addObject:@(pl.valueId)];
    }

    NSMutableArray<NSNumber *> *gp = [NSMutableArray array];
    NSMutableArray<NSNumber *> *fp = [NSMutableArray array];
    for (NSUInteger vid = 0; vid < fn.nextValueId; vid++) {
        XTIRValue *v = [fn valueForId:vid];
        if (!v || !v.type) continue;
        if ([addrTaken containsObject:@(vid)]) continue;
        XTIRTypeKind k = v.type.kind;
        if (k == XTIRTypeKindMemory || k == XTIRTypeKindAgg ||
            k == XTIRTypeKindVoid || k == XTIRTypeKindVec) continue;  // Vec → NEON v-regs
        if ([uses countForObject:@(vid)] == 0) continue;   // never read
        if (XTIRTypeKindIsFloating(k)) {
            // Every float is a candidate, in a loop or not. Floats were once
            // homed only when used in a loop, when the only homes were the
            // callee-saved d8-d15 and straight-line code was thought cheaper
            // in slots. With the caller-saved tiers below, a straight-line
            // float function kept every value in the frame: each operation
            // was a load, the operation and a store, and a chain of them
            // waited on store-to-load forwarding at every step (the maths
            // routines of MathDet.xc ran several times slower than on
            // x86-64, which homes them). The rank below still puts loop
            // values first.
            [fp addObject:@(vid)];
        } else {
            [gp addObject:@(vid)];
        }
    }

    // Rank: deepest-nested loop use first (a value read once per inner
    // iteration of a doubly-nested loop dominates one read several times in
    // the enclosing loop — its dynamic count is multiplied by the outer trip),
    // then by static use count, then vid. When more values are eligible than
    // registers, this spends the 9 GP / 8 FP homes on the runtime-hottest
    // values — including an LICM-hoisted backing pointer used once per
    // innermost iteration, which a flat use-count rank would lose.
    NSComparator byUsesDesc = ^NSComparisonResult(NSNumber *a, NSNumber *b) {
        NSUInteger da = hotDepth[a].unsignedIntegerValue;
        NSUInteger db = hotDepth[b].unsignedIntegerValue;
        if (da != db) return da > db ? NSOrderedAscending : NSOrderedDescending;
        NSUInteger ca = [uses countForObject:a], cb = [uses countForObject:b];
        if (ca > cb) return NSOrderedAscending;
        if (ca < cb) return NSOrderedDescending;
        // 065: tie-break in the IR TEXT's order, not the creation order. A pass
        // that makes a high-id instruction and inserts it early flips the two,
        // and the port — which reads that text — would tie the other way.
        NSDictionary<NSNumber *, NSNumber *> *di = ctx.denseIdx;
        NSNumber *ta = di[a], *tb = di[b];
        if (ta && tb) return [ta compare:tb];
        return [a compare:b];
    };
    [gp sortUsingComparator:byUsesDesc];
    [fp sortUsingComparator:byUsesDesc];

    NSArray<NSString *> *gpRegs = @[@"x19", @"x20", @"x21", @"x22", @"x23",
                                    @"x24", @"x25", @"x26", @"x27"];
    NSArray<NSString *> *fpRegs = @[@"d8", @"d9", @"d10", @"d11",
                                    @"d12", @"d13", @"d14", @"d15"];
    // Caller-saved GP tier: a value whose range crosses no call may home here
    // with no prologue save. x10-x14 are free (x9 is the large-frame sp-adjust
    // temp; x15-x17 are the load/op/store scratch; x8 is the indirect-result
    // reg). There is no FP caller-saved tier — v0-v15 are FP scratch and v16-v31
    // are the auto-vectoriser's register pool.
    // ...and the ARGUMENT registers on top of that. x0-x7 are dead between
    // calls, and `crossesCall` is computed inclusively (`s <= c && c <= e`), so
    // a value live AT a call — an outgoing argument included — is already
    // excluded from every caller-saved tier. That is what makes these safe
    // despite argument marshalling writing them.
    //
    // PARAMETERS are held out: they arrive in x0-x7, so homing one there makes
    // the prologue's copies a parallel move (param0 in x1 homed to x0 while
    // param1 in x0 homes to x1 clobbers), and the memory-safety trap reporter
    // recovers a parameter's home from the callee-save area, where a
    // caller-saved register never appears.
    //
    // This roughly doubles the GP pool, 14 -> 22. It matters because the top of
    // the remaining benchmark gap is not missing instructions but values that
    // should be in registers and are not: bit_ops spilled both shift results,
    // sort_small round-trips its `&&` result, its index AND its array base
    // through slots on every iteration of the hot loop.
    NSArray<NSString *> *gpCallerRegs = @[@"x10", @"x11", @"x12", @"x13", @"x14"];
    // d16-d31 are caller-saved and belong to the AUTO-VECTORISER's pool — but
    // only in a function that vectorises. One that does not leaves sixteen FP
    // registers unused while its own FP values spill: float_math unrolls four
    // copies of `acc += (double)(a[i] * b[i])`, wants more than the eight
    // callee-saved d8-d15, and the overflow does not merely spill — an unhomed
    // f32 load has no FP scratch at all, so it lands in w17 and bounces through
    // the frame to reach an FP register. Three instructions for one load.
    //
    // The vector registers are given out before this
    // (allocateVectorRegistersForCtx:), so in a function with vector values the
    // floats take the ones it left: a map loop over its index that vectorised
    // used to put every float in C perlin's main in a slot. crossesCall keeps
    // these off anything live across a call, as it does for x0-x7.
    //
    // d16/d17 stay OUT: they are the FP scratch the load path above uses, and
    // homing a value there produced `fcvt s8, x16` — the scratch was handed to
    // a home and the operand fell back to a GP register. Same split the vector
    // pool uses: v18-v31 home, v16/v17 scratch.
    BOOL fnHasVector = NO;
    for (XTIRBlock *vb in fn.blocks) {
        for (XTIRInsn *vi in vb.instructions)
            if (vi.result && vi.result.type && vi.result.type.kind == XTIRTypeKindVec) { fnHasVector = YES; break; }
        if (fnHasVector) break;
        for (XTIRInsn *vp in vb.phiNodes)
            if (vp.result && vp.result.type && vp.result.type.kind == XTIRTypeKindVec) { fnHasVector = YES; break; }
        if (fnHasVector) break;
    }
    NSArray<NSString *> *fpCallerRegs = @[@"d18", @"d19", @"d20", @"d21", @"d22", @"d23",
            @"d24", @"d25", @"d26", @"d27", @"d28", @"d29", @"d30", @"d31"];
    NSArray<NSString *> *fpArgTier = @[@"d3", @"d4", @"d5", @"d6"];
    // Tried LAST, after both existing tiers. Ordering is not cosmetic: the
    // preference list is caller-then-callee, so folding these in beside
    // x10-x14 put them ahead of x19-x27 and re-shuffled every allocation the
    // compiler already made. That is a change of a different kind from adding
    // registers, and it cost branch_mix 20% while the extra registers were
    // winning 45% on sieve. Appended at the end, an existing allocation is
    // unchanged and only values that would otherwise get NO register see these.
    NSArray<NSString *> *gpArgTier = @[@"x0", @"x1", @"x2", @"x3",
                                       @"x4", @"x5", @"x6", @"x7"];
    NSUInteger nParams = ctx.fn.paramTypes.count;
    // A parameter's OWN arrival register. Parameters are held out of x0-x7
    // (above) because homing one in ANOTHER argument register turns the
    // prologue into a parallel move; homed in the register it arrives in, the
    // prologue move is `mov x0, x0` and vanishes. That matters most in a small
    // method: `return v + k` copied self and v out to x10/x11 on entry, and
    // each copy is a cycle on the caller's dependency chain — poly_dispatch's
    // accumulator ran through four such copies per call. Only when every
    // parameter is a GP scalar or pointer, so parameter k arrives in xk, and
    // not in a checked build, whose trap reporter finds parameters in the
    // frame. crossesCall still keeps one live across a call out of it.
    NSMutableDictionary<NSNumber *, NSString *> *ownArgReg = [NSMutableDictionary dictionary];
    if (!sArm64MSFns) {
        NSUInteger nUser = nParams;
        if (nUser > 0 && [ctx.fn.paramTypes.lastObject kind] == XTIRTypeKindMemory) nUser--;
        BOOL allGP = nUser <= 8;
        for (NSUInteger p = 0; p < nUser && allGP; p++) {
            XTIRTypeKind k = [ctx.fn.paramTypes[p] kind];
            if (k == XTIRTypeKindAgg || k == XTIRTypeKindVec || k == XTIRTypeKindVoid
                || k == XTIRTypeKindMemory || XTIRTypeKindIsFloating(k)) allGP = NO;
        }
        if (allGP)
            for (NSUInteger p = 0; p < nUser; p++)
                ownArgReg[@(p)] = [NSString stringWithFormat:@"x%lu", (unsigned long)p];
    }
    // The same for the two other values that ARRIVE in or LEAVE through a
    // fixed register: a call's integer result is in x0 when the call returns,
    // and a returned value must be in x0 at the `ret`. Homed anywhere else each
    // costs a copy — the caller's `mov w11, w0` after every dispatch, the
    // method's `mov w0, w10` before every return. Preferences only: the
    // interval test still decides, and a value live across a call still cannot
    // take a caller-saved register at all.
    BOOL (^gpScalar)(XTIRType *) = ^BOOL(XTIRType *t) {
        if (!t) return NO;
        XTIRTypeKind k = t.kind;
        return !(k == XTIRTypeKindAgg || k == XTIRTypeKindVec || k == XTIRTypeKindVoid
                 || k == XTIRTypeKindMemory || XTIRTypeKindIsFloating(k));
    };
    for (XTIRBlock *pb in fn.blocks) {
        for (XTIRInsn *pi in pb.instructions) {
            XTIROpcode op = pi.opcode;
            if ((op == XTIROpCall || op == XTIROpCallIndirect || op == XTIROpVTblDispatch
                 || op == XTIROpProtoDispatch) && pi.result && gpScalar(pi.result.type)
                && !ownArgReg[@(pi.result.valueId)])
                ownArgReg[@(pi.result.valueId)] = @"x0";
        }
        XTIRInsn *rt = pb.terminator;
        if (rt && rt.opcode == XTIROpReturn)
            for (XTIROperand *o in rt.operands) {
                if (o.kind != XTIROperandKindUse) continue;
                XTIRValue *rv = [fn valueForId:o.valueId];
                if (rv && gpScalar(rv.type) && !ownArgReg[@(o.valueId)])
                    ownArgReg[@(o.valueId)] = @"x0";
                break;
            }
    }

    // ── Live-range reuse assignment ──────────────────────────────────
    // Compute live intervals, then assign registers greedily in priority
    // order, letting non-overlapping values SHARE a register. A phi result
    // takes a dedicated (exclusive) register — its register is written by the
    // predecessor-edge copies, whose timing the interval model doesn't track,
    // and the phi-input coalescing pass below threads the back-edge value onto
    // it. A non-phi value may reuse any non-exclusive register whose already-
    // assigned intervals don't overlap its own. This lets an unrolled serial
    // chain (a₀→a₁→…, each dead once the next is computed) pack onto one or two
    // callee-saved registers instead of spilling around the calls between them.
    NSMutableDictionary<NSNumber *, NSNumber *> *startOf = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber *, NSNumber *> *endOf   = [NSMutableDictionary dictionary];
    NSMutableSet<NSNumber *> *phiResults = [NSMutableSet set];
    NSMutableSet<NSNumber *> *crossesCall = [NSMutableSet set];
    NSMutableArray<NSNumber *> *rhBlkEnd = [NSMutableArray array];
    [self computeLiveIntervalsForCtx:ctx startOf:startOf endOf:endOf
                          phiResults:phiResults crossesCall:crossesCall
                           blockEnds:rhBlkEnd];

    // The starts as computed, before the extension below. The phi-input
    // coalescing further down asks a narrower question than register sharing
    // in general — whether the back-edge value v can live in its own phi's
    // register — and for that the linear start is the right one: see there.
    NSDictionary<NSNumber *, NSNumber *> *linearStart = [startOf copy];
    ctx.fuseEnd = endOf;
    ctx.fuseLinStart = linearStart;

    // Loop-aware START extension, the same soundness fix slot-colouring applies
    // to its own intervals. The intervals above are LINEAR and the CFG is not: a
    // value defined mid-loop and live across the BACK EDGE is live again at
    // EARLIER positions on the next iteration, which [def..end] never covers — so
    // a value confined to that earlier region looks disjoint and would be handed
    // the same register, clobbering the loop-carried one on the next iteration.
    // Register HOMING previously skipped this (only slot colouring did it), so in
    // a large frame a value held across calls (bug 203: the receiver `r` reused
    // across `sample`/`nearest`) was clobbered by a loop-body reuse of its home.
    // Pulling the START back to the loop header makes the interval span the whole
    // loop; only lengthens intervals, so it can remove reuse but never add a
    // clobber. Nested loops fall out by applying it per back edge.
    for (NSUInteger li = 0; li < nb && li < rhBlkEnd.count; li++) {
        XTIRInsn *t = blocks[li].terminator;
        if (!t) continue;
        for (XTIROperand *o in t.operands) {
            if (o.kind != XTIROperandKindBlock || !o.blockRef) continue;
            NSUInteger hb = [blocks indexOfObjectIdenticalTo:o.blockRef];
            if (hb == NSNotFound || hb > li) continue;          // forward edge
            NSInteger loopLo = 2 * (hb == 0 ? 0 : rhBlkEnd[hb - 1].integerValue + 1);
            NSInteger latchEnd = 2 * rhBlkEnd[li].integerValue + 2;
            for (NSNumber *v in startOf.allKeys) {
                if (endOf[v].integerValue < latchEnd) continue;   // not live out of latch
                if (startOf[v].integerValue <= loopLo) continue;  // already spans header
                // ...and it must be DEFINED IN THIS LOOP. Without this a value
                // defined entirely AFTER the loop still matched — its end is
                // past the latch and its start is past the header — and had its
                // start dragged back across a loop it has nothing to do with.
                // With several loops in a function the earliest small one won,
                // so in matrix_mul EVERY value in main started at the same
                // position: every interval overlapped every other, no register
                // could ever be reused, and the allocator degenerated to
                // "the first 22 by rank win, the rest spill".
                if (startOf[v].integerValue > latchEnd) continue;
                startOf[v] = @(loopLo);
            }
        }
    }

    // The float homes and the vector registers (#20). The vector registers are
    // given out first (allocateVectorRegistersForCtx:); a float may then take
    // one over any stretch where no vector value holds it. A register goes
    // from the float pool altogether when a vector phi or anything coalesced
    // with one holds it (written by edge copies, as a scalar phi's), a lane
    // group fills it (its members are read past their own intervals), a value
    // on it has no interval, or it is the remat and spill scratch v29-v31 once
    // anything was given up. On any other the vector values' intervals are
    // placed first (seedIvls), so the floats fit around them. As the port.
    NSMutableDictionary<NSString *, NSMutableArray<NSValue *> *> *seedIvls = [NSMutableDictionary dictionary];
    if (fnHasVector) {
        NSMutableSet<NSNumber *> *phiVal = [NSMutableSet set];
        for (XTIRBlock *bb in fn.blocks)
            for (XTIRInsn *p in bb.phiNodes) {
                if (!p.result || p.result.type.kind != XTIRTypeKindVec) continue;
                [phiVal addObject:@(p.result.valueId)];
                for (XTIROperand *o in p.operands)
                    if (o.kind == XTIROperandKindUse) [phiVal addObject:@(o.valueId)];
            }
        NSMutableSet<NSString *> *bad = [NSMutableSet set];
        if (ctx.vRemat.count > 0 || ctx.vSpill.count > 0) [bad addObjectsFromArray:@[@"d29", @"d30", @"d31"]];
        if ((ctx.vRemat.count > 0 || ctx.vSpill.count > 0) && ctx.vScratchLo < 29)
            [bad addObjectsFromArray:@[@"d27", @"d28"]];
        for (NSNumber *v in ctx.vecReg) {
            NSString *g = ctx.vecReg[v];
            if (g.length < 2) continue;
            NSString *d = [@"d" stringByAppendingString:[g substringFromIndex:1]];
            if ([phiVal containsObject:v] || ctx.laneLeader[v] || [ctx.laneSkip containsObject:v]
                || !startOf[v] || !endOf[v]) {
                [bad addObject:d];
                continue;
            }
            if (!seedIvls[d]) seedIvls[d] = [NSMutableArray array];
            NSInteger s = startOf[v].integerValue, e = endOf[v].integerValue;
            [seedIvls[d] addObject:[NSValue valueWithRange:NSMakeRange((NSUInteger)s, (NSUInteger)(e - s))]];
        }
        [seedIvls removeObjectsForKeys:bad.allObjects];
        NSMutableArray<NSString *> *left = [NSMutableArray array];
        for (NSString *d in fpCallerRegs) if (![bad containsObject:d]) [left addObject:d];
        fpCallerRegs = left;
        NSMutableArray<NSString *> *leftArg = [NSMutableArray array];
        for (NSString *d in fpArgTier) if (![bad containsObject:d]) [leftArg addObject:d];
        fpArgTier = leftArg;
    }

    NSMutableArray<NSString *> *saved = [NSMutableArray array];
    NSMutableSet<NSString *> *savedSet = [NSMutableSet set];
    // Two tiers: caller-saved first (no prologue save), then callee-saved. A
    // value that crosses a call may only use callee-saved. Only callee-saved
    // homes are recorded in `saved` for prologue/epilogue.
    void (^assign)(NSArray<NSNumber *> *, NSArray<NSString *> *, NSArray<NSString *> *,
                   NSArray<NSString *> *) =
        ^(NSArray<NSNumber *> *cands, NSArray<NSString *> *callee, NSArray<NSString *> *caller,
          NSArray<NSString *> *argTier) {
        NSMutableArray<NSString *> *regs = [NSMutableArray arrayWithArray:caller];
        [regs addObjectsFromArray:argTier];
        [regs addObjectsFromArray:callee];
        NSMutableArray<NSString *> *callerAll = [NSMutableArray arrayWithArray:caller];
        [callerAll addObjectsFromArray:argTier];
        NSSet<NSString *> *callerSet = [NSSet setWithArray:callerAll];
        NSSet<NSString *> *gpArgRegs = [NSSet setWithArray:argTier];
        NSUInteger nr = regs.count;
        NSMutableArray<NSMutableArray<NSValue *> *> *regIvls = [NSMutableArray array];
        NSMutableArray<NSNumber *> *exclusive = [NSMutableArray array];
        for (NSUInteger i = 0; i < nr; i++) { [regIvls addObject:[NSMutableArray array]]; [exclusive addObject:@NO]; }
        // The vector values on the float registers (seedIvls above).
        for (NSUInteger i = 0; i < nr; i++)
            if (seedIvls[regs[i]]) [regIvls[i] addObjectsFromArray:seedIvls[regs[i]]];
        for (NSNumber *v in cands) {
            NSInteger s = startOf[v] ? startOf[v].integerValue : 0;
            NSInteger e = endOf[v]   ? endOf[v].integerValue   : s;
            BOOL isPhi = [phiResults containsObject:v] && ![ctx.fwdPhis containsObject:v];
            BOOL mayUseCaller = ![crossesCall containsObject:v];
            BOOL isParam = v.integerValue >= 0 && (NSUInteger)v.integerValue < nParams;
            NSInteger chosen = -1;
            NSString *own = mayUseCaller && !isPhi ? ownArgReg[v] : nil;
            if (own) {
                NSUInteger r = [regs indexOfObject:own];
                if (r != NSNotFound && !exclusive[r].boolValue) {
                    BOOL ok = YES;
                    for (NSValue *iv in regIvls[r]) {
                        NSRange rg = iv.rangeValue;
                        NSInteger s2 = (NSInteger)rg.location, e2 = s2 + (NSInteger)rg.length;
                        if (s <= e2 && s2 <= e) { ok = NO; break; }
                    }
                    if (ok) chosen = (NSInteger)r;
                }
            }
            for (NSUInteger r = 0; r < nr && chosen < 0; r++) {
                if (!mayUseCaller && [callerSet containsObject:regs[r]]) continue;
                if (isParam && [gpArgRegs containsObject:regs[r]]) continue;
                if (exclusive[r].boolValue) continue;
                if (isPhi) { if (regIvls[r].count == 0) { chosen = (NSInteger)r; break; } continue; }
                BOOL ok = YES;
                for (NSValue *iv in regIvls[r]) {
                    NSRange rg = iv.rangeValue;
                    NSInteger s2 = (NSInteger)rg.location, e2 = s2 + (NSInteger)rg.length;
                    if (s <= e2 && s2 <= e) { ok = NO; break; }
                }
                if (ok) { chosen = (NSInteger)r; break; }
            }
            if (chosen < 0) {
                if (getenv("XTREGDBG") && hotDepth[v].unsignedIntegerValue >= (NSUInteger)atoi(getenv("XTREGDBG")))
                    fprintf(stderr, "  UNHOMED %%%ld depth=%lu uses=%lu ivl=[%ld,%ld]\n",
                            (long)v.integerValue,
                            (unsigned long)hotDepth[v].unsignedIntegerValue,
                            (unsigned long)[uses countForObject:v], (long)s, (long)e);
                continue;              // unhomed → stays in its slot
            }
            if (getenv("XTREGDBG") && hotDepth[v].unsignedIntegerValue >= (NSUInteger)atoi(getenv("XTREGDBG")))
                fprintf(stderr, "  homed   %%%ld -> %s depth=%lu uses=%lu ivl=[%ld,%ld]\n",
                        (long)v.integerValue, regs[chosen].UTF8String,
                        (unsigned long)hotDepth[v].unsignedIntegerValue,
                        (unsigned long)[uses countForObject:v], (long)s, (long)e);
            ctx.homeReg[v] = regs[chosen];
            [regIvls[chosen] addObject:[NSValue valueWithRange:NSMakeRange((NSUInteger)s, (NSUInteger)(e - s))]];
            if (isPhi) exclusive[chosen] = @YES;
            if (![callerSet containsObject:regs[chosen]] && ![savedSet containsObject:regs[chosen]]) {
                [savedSet addObject:regs[chosen]]; [saved addObject:regs[chosen]];
            }
        }
    };
    if (getenv("XTREGDBG")) fprintf(stderr, "== %s\n", ctx.fn.name.UTF8String);
    assign(gp, gpRegs, gpCallerRegs, gpArgTier);
    // The float argument registers, as x0-x7: d0-d2 are the float scratch
    // and d7 the phi-cycle scratch, so d3-d6 (#22: perlin's octave loop
    // spilled around its fcsels with these free).
    assign(fp, fpRegs, fpCallerRegs, fpArgTier);
    // Stable callee-save order (prologue/epilogue iterate this array together).
    [saved sortUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        NSUInteger ia = [gpRegs indexOfObject:a]; if (ia == NSNotFound) ia = 100 + [fpRegs indexOfObject:a];
        NSUInteger ib = [gpRegs indexOfObject:b]; if (ib == NSNotFound) ib = 100 + [fpRegs indexOfObject:b];
        return ia < ib ? NSOrderedAscending : (ia > ib ? NSOrderedDescending : NSOrderedSame);
    }];
    ctx.savedRegs = saved;

    // ── Phi-input coalescing ─────────────────────────────────────────
    // A loop-carried accumulator (`v = phi op x`) computes the new value v in
    // scratch, spills it, and the back-edge phi copy reloads it into the
    // phi's home R — a spill + reload every iteration (and, when v crosses a
    // call, a spill across the call too). Assign v the SAME home R as its
    // phi: v is produced directly into R, and the back-edge copy `R = v`
    // collapses to the no-op emitMove R,R the phi emitter already elides.
    // Pure allocation — no emit change.
    //
    // Soundness rests on register liveness, not SSA liveness. Within the loop
    // body, R holds the current-iteration value P up to the instruction that
    // makes v (`v = P op x`, reading P then writing R), after which P must not
    // be read again IN THE BODY — else the new value in R would be seen as P.
    // A use of P OUTSIDE the body is a loop-exit read of the carried value;
    // after the loop R holds the final v (== the SSA loop-closed value, or the
    // entry value on a zero-trip loop), so those reads are satisfied by R too.
    // Hence the gate is: P's last use *within blocks [ti..si]* <= def(v), with
    // v defined inside the body, unhomed, scalar, same register class, not
    // address-taken. (The earlier whole-function lastUse(P) check wrongly
    // counted the loop-exit use and so missed call-crossing accumulators.)
    NSMutableDictionary<NSNumber *, NSNumber *> *defPos = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber *, NSNumber *> *defBlk = [NSMutableDictionary dictionary];
    // value → list of @[blockIndex, pos] for each use.
    NSMutableDictionary<NSNumber *, NSMutableArray<NSArray<NSNumber *> *> *> *uloc =
        [NSMutableDictionary dictionary];
    __block NSInteger pos = 0;
    for (NSUInteger bi = 0; bi < nb; bi++) {
        XTIRBlock *b = blocks[bi];
        void (^rec)(XTIRInsn *) = ^(XTIRInsn *insn) {
            if (insn.result) {
                defPos[@(insn.result.valueId)] = @(pos);
                defBlk[@(insn.result.valueId)] = @(bi);
            }
            for (XTIROperand *o in insn.operands) {
                if (o.kind != XTIROperandKindUse) continue;
                NSMutableArray *a = uloc[@(o.valueId)];
                if (!a) { a = [NSMutableArray array]; uloc[@(o.valueId)] = a; }
                [a addObject:@[@(bi), @(pos)]];
            }
            pos++;
        };
        for (XTIRInsn *phi in b.phiNodes) rec(phi);
        for (XTIRInsn *insn in b.instructions) rec(insn);
        if (b.terminator) rec(b.terminator);
    }
    NSMutableSet<NSNumber *> *coalesced = [NSMutableSet set];
    for (NSUInteger si = 0; si < nb; si++) {
        XTIRInsn *term = blocks[si].terminator;
        if (!term) continue;
        for (XTIROperand *toOp in term.operands) {
            if (toOp.kind != XTIROperandKindBlock || !toOp.blockRef) continue;
            NSUInteger ti = [blocks indexOfObjectIdenticalTo:toOp.blockRef];
            if (ti == NSNotFound || ti > si) continue;   // not a back-edge
            XTIRBlock *header = blocks[ti], *backSrc = blocks[si];
            for (XTIRInsn *phi in header.phiNodes) {
                if (!phi.result) continue;
                if ([coalesced containsObject:@(phi.result.valueId)]) continue;
                NSString *R = ctx.homeReg[@(phi.result.valueId)];
                if (!R) continue;                          // phi not homed
                // The phi operand value paired with the back-edge source.
                XTIRValueId vIn = 0; BOOL found = NO;
                for (NSUInteger k = 0; k + 1 < phi.operands.count; k += 2) {
                    XTIROperand *bo = phi.operands[k], *vo = phi.operands[k + 1];
                    if (bo.kind == XTIROperandKindBlock && bo.blockRef == backSrc
                        && vo.kind == XTIROperandKindUse) {
                        vIn = vo.valueId; found = YES; break;
                    }
                }
                if (!found || vIn == phi.result.valueId) continue;
                // v may already hold its own home register: re-home it onto the
                // phi's R (R is exclusive to the phi, so nothing else contends).
                // Skip if it is already R, or if v is itself a phi result — that
                // is a nested loop-carried accumulator (the outer phi's back-edge
                // value is the inner phi), and stealing its register just pushes
                // the copy inward.
                NSString *vHome = ctx.homeReg[@(vIn)];
                if (vHome) {
                    if ([vHome isEqualToString:R]) continue;
                    if ([phiResults containsObject:@(vIn)]) continue;
                }
                if ([addrTaken containsObject:@(vIn)]) continue;
                XTIRValue *vv = [fn valueForId:vIn];
                if (!vv || !vv.type) continue;
                XTIRTypeKind vk = vv.type.kind;
                if (vk == XTIRTypeKindMemory || vk == XTIRTypeKindAgg
                    || vk == XTIRTypeKindVoid) continue;
                BOOL homeFP = [R hasPrefix:@"d"] || [R hasPrefix:@"s"];
                if (homeFP != XTIRTypeKindIsFloating(vk)) continue;
                NSNumber *db = defBlk[@(vIn)];
                if (!db) continue;
                // v must be defined inside the loop body [ti..si].
                if (db.unsignedIntegerValue < ti || db.unsignedIntegerValue > si) continue;
                // PRECISE interference: v may share the phi's register iff their
                // SSA live intervals do not overlap. With the doubled-position
                // model (interval [2·def+1, 2·lastUse]), the back-edge value
                // `v = P op x` is defined exactly at P's last read, so v.start =
                // 2p+1 > P.end = 2p → disjoint → the induction / accumulator
                // coalesces; a value still live past the step (a pointer whose
                // OLD value is dereferenced after `p = p.next`) overlaps P and is
                // rejected — which the earlier coarse block-position gate missed,
                // mis-coalescing pointer-walker / for-in loops.
                // In a SINGLE-BLOCK loop (header == latch, as rotation leaves
                // a simple loop) v's LINEAR start, not the loop-extended one.
                // The extension drags every value live out of the latch back
                // to the header, so that a register shared with some other
                // value is not clobbered on the next iteration. Here nothing
                // else shares — the phi's register is exclusive to it — and in
                // one block linear order IS execution order, so the only
                // question is whether P is read after v is written: the linear
                // test. With the extended start every back-edge value overlapped
                // its phi and none coalesced, a copy per carried value at the
                // bottom of every rotated loop. Across several blocks linear
                // order is not execution order (an inner loop runs its earlier
                // positions again after v is written), and taking the linear
                // start there miscompiled the self-hosted compiler.
                NSNumber *pS = startOf[@(phi.result.valueId)], *pE = endOf[@(phi.result.valueId)];
                NSNumber *vS = (ti == si ? linearStart[@(vIn)] : nil) ?: startOf[@(vIn)], *vE = endOf[@(vIn)];
                if (!pS || !pE || !vS || !vE) continue;
                NSInteger ps = pS.integerValue, pe = pE.integerValue;
                NSInteger vs = vS.integerValue, ve = vE.integerValue;
                // Across several blocks the extended start always overlaps;
                // there the question is asked of the CFG instead (see
                // coalesceAcross).
                if (vs <= pe && ps <= ve
                    && (ti == si || ![self coalesceAcrossFn:fn phi:phi.result.valueId value:vIn header:ti]))
                    continue;                                 // intervals overlap → unsafe
                // A caller-saved phi home is only safe for v if v also crosses no
                // call — a call after the phi's last body use (so the phi is
                // caller-saved) can still sit inside v's [def..back-edge] range.
                // Any register outside the callee-saved sets is clobbered by a
                // call — the argument tier x0-x7 included, which the caller-
                // saved list above does not name.
                if ([crossesCall containsObject:@(vIn)]
                    && !([gpRegs containsObject:R] || [fpRegs containsObject:R])) continue;
                ctx.homeReg[@(vIn)] = R;                       // coalesce
                [coalesced addObject:@(phi.result.valueId)];
            }
        }
    }
    // An arm's phi, coalesced (#22; the port's coalesceArmPhis explains):
    // B: ...; branch to A or J. A: w = f(u); J. J: P = phi(u from B, w from A)
    // -> u and w take P's register, and both copies go.
    if (ctx.fwdPhis.count) {
        // Once per function, so the test per phi is linear in its blocks (the
        // port's coalesceArmPhis): the reads of each value, the branches to
        // each block, and the values homed in each register.
        NSCountedSet *cnt = [NSCountedSet set];
        NSCountedSet *refs = [NSCountedSet set];
        for (XTIRBlock *o in blocks) {
            NSMutableArray<XTIRInsn *> *all = [NSMutableArray arrayWithArray:o.phiNodes];
            [all addObjectsFromArray:o.instructions];
            if (o.terminator) [all addObject:o.terminator];
            for (XTIRInsn *n in all)
                for (XTIROperand *op in n.operands)
                    if (op.kind == XTIROperandKindUse) [cnt addObject:@(op.valueId)];
            for (XTIROperand *op in o.terminator.operands)
                if (op.blockRef) [refs addObject:[NSValue valueWithNonretainedObject:op.blockRef]];
        }
        NSMutableDictionary<NSString *, NSMutableArray<NSNumber *> *> *byReg = [NSMutableDictionary dictionary];
        for (NSNumber *v in ctx.homeReg) {
            NSString *k = armRegKey(ctx.homeReg[v]);
            if (!byReg[k]) byReg[k] = [NSMutableArray array];
            [byReg[k] addObject:v];
        }
        for (XTIRBlock *J in blocks) {
            for (XTIRInsn *P in J.phiNodes) {
                if (!P.result || ![ctx.fwdPhis containsObject:@(P.result.valueId)] || P.operands.count != 4) continue;
                NSString *R = ctx.homeReg[@(P.result.valueId)];
                if (!R) continue;
                for (NSUInteger side = 0; side < 2; side++) {
                    XTIRBlock *A = P.operands[2 * side].blockRef, *B = P.operands[2 * (1 - side)].blockRef;
                    XTIROperand *wo = P.operands[2 * side + 1], *uo = P.operands[2 * (1 - side) + 1];
                    if (!A || !B || A == B) continue;
                    if (wo.kind != XTIROperandKindUse || uo.kind != XTIROperandKindUse) continue;
                    XTIRValueId w = wo.valueId, u = uo.valueId, pv = P.result.valueId;
                    if (w == u || u == pv || w == pv) continue;
                    if ([self armPhiOkFn:fn join:J arm:A from:B phi:P u:u w:w reg:R phis:phiResults
                               addrTaken:addrTaken crossesCall:crossesCall gp:gpRegs fp:fpRegs
                                 startOf:startOf endOf:endOf uses:cnt refs:refs byReg:byReg ctx:ctx]) {
                        for (NSNumber *v in @[@(u), @(w)]) {
                            NSString *old = ctx.homeReg[v];
                            if (old) [byReg[armRegKey(old)] removeObject:v];
                            ctx.homeReg[v] = R;
                            NSString *k = armRegKey(R);
                            if (!byReg[k]) byReg[k] = [NSMutableArray array];
                            [byReg[k] addObject:v];
                        }
                    }
                    break;
                }
            }
        }
    }
    // Checked build: record where this function's PARAMETERS live.
    //
    // HERE, at the end of register allocation — not in buildSlotTableForCtx,
    // where this started. homeReg is created and filled by THIS method, so
    // sampling it earlier saw an empty map: every parameter looked
    // frame-resident, and the reporter printed whatever else happened to be at
    // that offset. readAt keeps both of its parameters in x19/x20 and spills
    // neither, so the trace confidently said arg0=0x0 arg1=0., so the trap
    // reporter can read them back out of a walked frame. A param the allocator
    // homed in a register has no frame slot to read — recorded as unavailable
    // rather than as a stale slot value, because a confident wrong argument is
    // worse than an absent one (private:docs/Design/memory-safety.md §4).
}

// Emit the callee-saved register save (or restore) block, pairing adjacent
// same-class registers into a single stp/ldp the way clang does — one memory
// instruction for two registers instead of two. The save area lays each reg at
// saveAreaOffset + 8*i (8-byte slots, 8-aligned), exactly the stp/ldp two-slot
// layout. Pairing needs both regs the same class (two X or two D — stp can't mix)
// and the base offset within the stp/ldp scaled-imm7 reach (≤ 504); otherwise the
// reg falls back to a single str/ldr. On every prologue/epilogue, so it pays off
// most in call-heavy / recursive code.
+ (void)emitCalleeSaves:(NSArray<NSString *> *)regs
                   base:(NSUInteger)base
                 toBuf:(NSMutableString *)out
                restore:(BOOL)restore {
    NSString *pair = restore ? @"ldp" : @"stp";
    NSString *one  = restore ? @"ldr" : @"str";
    NSUInteger n = regs.count;
    for (NSUInteger i = 0; i < n; ) {
        NSString *r0 = regs[i];
        NSUInteger off = base + 8 * i;
        BOOL r0fp = [r0 hasPrefix:@"d"] || [r0 hasPrefix:@"s"];
        if (i + 1 < n && off <= 504) {
            NSString *r1 = regs[i + 1];
            BOOL r1fp = [r1 hasPrefix:@"d"] || [r1 hasPrefix:@"s"];
            if (r0fp == r1fp) {
                [out appendFormat:@"    %@ %@, %@, [sp, #%lu]\n", pair, r0, r1, (unsigned long)off];
                i += 2; continue;
            }
        }
        // Past the pair range — and, in a big frame, possibly past the single
        // scaled range too (the save area sits ABOVE the value slots; x/d
        // scaled immediates reach 32760). Stage the address in x9 then, the
        // same materialisation emitSpAddr uses — inline because this function
        // writes to its own buffer, not ctx.out.
        if (off <= 32760) {
            [out appendFormat:@"    %@ %@, [sp, #%lu]\n", one, r0, (unsigned long)off];
        } else {
            if ((off & 0xFFF) == 0 && (off >> 12) <= 4095) {
                [out appendFormat:@"    add x9, sp, #%lu, lsl #12\n", (unsigned long)(off >> 12)];
            } else {
                [out appendFormat:@"    mov w9, #%lu\n", (unsigned long)(off & 0xFFFF)];
                if (off > 0xFFFF)
                    [out appendFormat:@"    movk w9, #%lu, lsl #16\n", (unsigned long)(off >> 16)];
                [out appendString:@"    add x9, sp, x9\n"];
            }
            [out appendFormat:@"    %@ %@, [x9]\n", one, r0];
        }
        i += 1;
    }
}

// The width-correct view of a homed value's canonical register, sized to
// the value's IR type. GP home ("x19") → "x19" for pointers (8 bytes) /
// "w19" for ≤4-byte integers; FP home ("d8") → "d8" for F64 / "s8" for F32.
+ (NSString *)homeView:(NSString *)canon forType:(XTIRType *)ty {
    NSString *num = [canon substringFromIndex:1];
    if ([canon hasPrefix:@"d"] || [canon hasPrefix:@"s"]) {   // FP home
        BOOL dbl = ty && ty.kind == XTIRTypeKindF64;
        return [(dbl ? @"d" : @"s") stringByAppendingString:num];
    }
    return [([self irTypeNeedsXReg:ty] ? @"x" : @"w") stringByAppendingString:num];
}

// Move src → dst, picking the right mnemonic from the register classes:
// GP↔GP `mov`, FP↔FP / GP↔FP `fmov` (the assembler's fmov covers d↔x and
// s↔w when widths match — callers ensure the width pairing). A no-op when
// the registers are identical.
+ (void)emitMove:(NSString *)dst from:(NSString *)src ctx:(XTArm64FnCtx *)ctx {
    if ([dst isEqualToString:src]) return;
    BOOL dFP = [dst hasPrefix:@"s"] || [dst hasPrefix:@"d"];
    BOOL sFP = [src hasPrefix:@"s"] || [src hasPrefix:@"d"];
    if (dFP || sFP) { [ctx.out appendFormat:@"    fmov %@, %@\n", dst, src]; return; }
    // GP move. `mov x,w` / `mov w,x` are illegal; when the home widths differ
    // (a narrow value read into a wide scratch, or a wide value into a narrow
    // dest — both arise now that more values are register-homed) move in
    // w-form: writing w<n> zero-extends the low 32 bits into the full x<n>,
    // which is the right semantics for an unsigned-narrow→wide widen and for a
    // wide→narrow low-word read.
    BOOL dX = [dst hasPrefix:@"x"], sX = [src hasPrefix:@"x"];
    if (dX != sX) {
        NSString *wd = dX ? [@"w" stringByAppendingString:[dst substringFromIndex:1]] : dst;
        NSString *ws = sX ? [@"w" stringByAppendingString:[src substringFromIndex:1]] : src;
        if ([wd isEqualToString:ws]) return;
        [ctx.out appendFormat:@"    mov %@, %@\n", wd, ws];
    } else {
        [ctx.out appendFormat:@"    mov %@, %@\n", dst, src];
    }
}

// Return the register that, after this call, holds `op`'s value WITHOUT a
// load when possible: a homed Use returns its home register directly (no
// instruction emitted); anything else is materialised into `scratch` and
// `scratch` is returned. Op sites use the returned register as a source
// operand, so a homed value is read in-place (`add w16, w19, ...`).
+ (NSString *)operandReg:(XTIROperand *)op
             intoScratch:(NSString *)scratch
                     ctx:(XTArm64FnCtx *)ctx {
    if (op.kind == XTIROperandKindUse) {
        NSString *canon = ctx.homeReg[@(op.valueId)];
        if (canon) {
            return [self homeView:canon
                          forType:[ctx.fn valueForId:op.valueId].type];
        }
    }
    [self materialiseOperand:op intoReg:scratch ctx:ctx];
    return scratch;
}

// If `op` is an immediate (or a use of a Const integer value) whose value v
// fits the arm64 unsigned imm12 form 0 ≤ v ≤ 4095 used by add/sub/cmp, return
// @(v); else nil. Lets an `i + 1` / `i < 1000` fold its constant straight into
// the instruction instead of materialising it into a scratch register first
// (saves the per-iteration `mov #imm` — and on a loop-control compare, shortens
// the dependency feeding the branch). The constant is rematerialised per use by
// the backend anyway, so eliding it here has no liveness effect.
// The `#N, lsl #12` form of the same imm12 field: add/sub/cmp can take a
// 12-bit immediate shifted left by 12, so a constant that is a multiple of 4096
// and no wider than 24 bits is still a single instruction. Without this a loop
// bound of exactly 4096 — the common case, an array length — fell off the imm12
// cliff at 4095 and materialised through `mov` into a register on the
// loop-control path. Returns the operand text ("1, lsl #12") or nil.
+ (NSString *)imm12ShiftedForOperand:(XTIROperand *)op ctx:(XTArm64FnCtx *)ctx {
    int64_t v;
    if (op.kind == XTIROperandKindImmI) {
        v = op.intValue;
    } else if (op.kind == XTIROperandKindUse) {
        XTIRInsn *d = ctx.defOf[@(op.valueId)];
        if (!d || d.opcode != XTIROpConst || d.operands.count < 1 ||
            d.operands[0].kind != XTIROperandKindImmI) return nil;
        v = d.operands[0].intValue;
    } else {
        return nil;
    }
    if (v <= 4095 || (v & 0xFFF) != 0) return nil;
    int64_t hi = v >> 12;
    if (hi > 4095) return nil;
    return [NSString stringWithFormat:@"%lld, lsl #12", (long long)hi];
}

// Is `v` encodable as an AArch64 logical immediate (the and/orr/eor bitmask
// form)? The field encodes a value that repeats with some period e in
// {2,4,8,16,32,64}, where one period is a rotation of a contiguous run of ones.
// 0x0F0F0F0F is such a value — e = 8, four ones — and clang emits it as
// `eor w0, w1, #0xf0f0f0f`, where this backend materialised the constant with
// movz/movk into a register first. All-zeros and all-ones are not encodable.
static BOOL arm64LogicalImm(uint64_t v, int width) {
    if (width != 32 && width != 64) return NO;
    uint64_t wmask = (width == 64) ? ~0ULL : 0xFFFFFFFFULL;
    v &= wmask;
    if (v == 0 || v == wmask) return NO;
    for (int e = 2; e <= width; e <<= 1) {
        uint64_t emask = (e == 64) ? ~0ULL : ((1ULL << e) - 1);
        uint64_t lo = v & emask;
        // v must be `lo` repeated at period e.
        BOOL repeats = YES;
        for (int off = e; off < width; off += e)
            if (((v >> off) & emask) != lo) { repeats = NO; break; }
        if (!repeats) continue;
        if (lo == 0 || lo == emask) continue;           // not encodable at this e
        // Rotate lo so its ones start at bit 0, then require a contiguous run.
        int tz = 0;
        while (((lo >> tz) & 1ULL) == 0) tz++;
        uint64_t rot = ((lo >> tz) | (lo << (e - tz))) & emask;
        if (((rot + 1) & rot) == 0) return YES;         // rot is 0b0..01..1
    }
    return NO;
}

+ (NSNumber *)imm12ForOperand:(XTIROperand *)op ctx:(XTArm64FnCtx *)ctx {
    int64_t v;
    if (op.kind == XTIROperandKindImmI) {
        v = op.intValue;
    } else if (op.kind == XTIROperandKindUse) {
        XTIRInsn *d = ctx.defOf[@(op.valueId)];
        if (!d || d.opcode != XTIROpConst || d.operands.count < 1 ||
            d.operands[0].kind != XTIROperandKindImmI) return nil;
        v = d.operands[0].intValue;
    } else {
        return nil;
    }
    if (v < 0 || v > 4095) return nil;
    return @(v);
}

// The register an op should write its result into: the result's home
// register if homed (so the op emits straight into it, no store), else
// `scratch` (which the caller then stores via storeReg:).
+ (NSString *)resultReg:(XTIRValueId)vid
                scratch:(NSString *)scratch
                    ctx:(XTArm64FnCtx *)ctx {
    NSString *canon = ctx.homeReg[@(vid)];
    if (canon) return [self homeView:canon forType:[ctx.fn valueForId:vid].type];
    return scratch;
}

// Adjust SP by `delta` bytes (negative = grow the frame). `sub`/`add`
// take an imm12 (≤ 4095); beyond that, build the amount in scratch
// x9 (free at prologue/epilogue — params are still in their argument
// registers, the return value is already in x0/s0). delta is always
// a multiple of 16.
+ (void)emitSpAdjust:(NSInteger)delta ctx:(XTArm64FnCtx *)ctx {
    NSString *mnem = delta < 0 ? @"sub" : @"add";
    NSUInteger mag = (NSUInteger)(delta < 0 ? -delta : delta);
    if (mag <= 4095) {
        [ctx.out appendFormat:@"    %@ sp, sp, #%lu\n", mnem, (unsigned long)mag];
    } else {
        [self materialiseImm64:(uint64_t)mag intoXReg:@"x9" ctx:ctx];
        [ctx.out appendFormat:@"    %@ sp, sp, x9\n", mnem];
    }
}

// Returns YES when the IR type is wider than 4 bytes (Ptr on arm64
// is 8 bytes) and therefore needs x-register access. Memory tokens
// also report YES so that the parameter-spill loop skips them
// cleanly — they never get loaded / stored anyway.
+ (BOOL)irTypeNeedsXReg:(XTIRType *)ty {
    if (!ty) return NO;
    switch (ty.kind) {
        case XTIRTypeKindPtr:
        case XTIRTypeKindMemory:
        // A 64-bit integer occupies a full X register, and the arithmetic
        // mnemonics are the same at both widths — so naming the register `x`
        // is most of what i64/u64 need on this target.
        case XTIRTypeKindI64:
        case XTIRTypeKindU64:
            return YES;
        default:
            return NO;
    }
}

// The scratch a branch or select condition is tested in: x16 for a pointer
// or a 64-bit integer, w16 otherwise. A condition is true when ANY of its bits
// is set, so a 64-bit one tested in w16 read `1 << 32`, or a pointer whose low
// 32 bits are zero, as false (bug 293).
+ (NSString *)condRegForOperand:(XTIROperand *)c ctx:(XTArm64FnCtx *)ctx {
    XTIRType *vt = (c.kind == XTIROperandKindUse)
        ? [ctx.fn valueForId:c.valueId].type : c.type;
    return [self irTypeNeedsXReg:vt] ? @"x16" : @"w16";
}

// Pick the integer-register name for `scratch` (16 or 17) sized to
// `ty`. Returns w16/w17 for narrow integers, x16/x17 for pointers.
+ (NSString *)regName:(int)scratch forType:(XTIRType *)ty {
    return [self irTypeNeedsXReg:ty]
        ? [NSString stringWithFormat:@"x%d", scratch]
        : [NSString stringWithFormat:@"w%d", scratch];
}

// arm64-native width of an aggregate FIELD. The shared XTIRLayout
// sizes fields with AST/Atari widths (pointer = 2 bytes), but arm64
// uses 64-bit host pointers — storing one into a 2-byte ivar slot
// truncates it. So arm64 owns its own field widths: pointer = 8,
// F32 = 4 (IEEE single), F64 = 8, integers natural, Agg recursive.
+ (NSUInteger)arm64FieldWidth:(XTIRType *)t {
    if (!t) return 0;
    switch (t.kind) {
        case XTIRTypeKindPtr:   return 8;   // host pointer
        case XTIRTypeKindF64:   return 8;
        case XTIRTypeKindF32:   return 4;
        case XTIRTypeKindI32:
        case XTIRTypeKindU32:   return 4;
        case XTIRTypeKindI64:
        case XTIRTypeKindU64:   return 8;
        case XTIRTypeKindI16:
        case XTIRTypeKindU16:   return 2;
        case XTIRTypeKindI8:
        case XTIRTypeKindU8:
        case XTIRTypeKindBool:  return 1;
        case XTIRTypeKindAgg:   return [self arm64AggSize:t.layout];
        default:                return 0;   // Void / Memory
    }
}

// arm64-native total size of an aggregate layout (sum of its fields'
// arm64 widths). Used wherever arm64 needs an Agg's byte size
// (FieldAddr offsets, struct-global data emission, MemCopy).
+ (NSUInteger)arm64AggSize:(XTIRLayout *)layout {
    if (!layout) return 0;
    if (layout.isArray)
        return MAX((NSUInteger)layout.elementCount * [self arm64FieldWidth:layout.elementType], (NSUInteger)layout.size);
    NSUInteger total = 0;
    for (XTIRLayoutField *f in layout.fields) {
        total += [self arm64FieldWidth:f.type];
    }
    // A field-less aggregate (e.g. the varargs buffer `__xtc_va_buf`, or
    // any opaque byte buffer) carries its byte count in layout.size with
    // no fields to sum — so never size below the declared layout size.
    // For a pointer-bearing struct the arm64 field sum (8-byte pointers)
    // exceeds the shared 2-byte-pointer layout.size, so the sum still wins.
    if (total < layout.size) total = layout.size;
    return total;
}

// AAPCS homogeneous floating-point aggregate (HFA): a struct whose every leaf —
// recursing through nested aggregates — is the SAME float or double type, with 1
// to 4 leaves total. Such a return/arg travels in consecutive v-registers
// (d0..d3 / s0..s3), NOT x0:x1 or an x8 sret. NSPoint/NSSize (2 doubles) and
// NSRect (4 doubles) are HFAs; that is how Cocoa hands back `-frame` &c.
// Returns the leaf count (1-4) and writes the leaf kind to *outKind, or 0 if the
// layout is not an HFA (a non-float leaf, mixed float widths, or >4 leaves).
+ (NSUInteger)arm64AggHFA:(XTIRLayout *)layout elemKind:(XTIRTypeKind *)outKind {
    if (!layout || layout.fields.count == 0) return 0;
    XTIRTypeKind ek = XTIRTypeKindVoid;
    NSUInteger count = 0;
    for (XTIRLayoutField *f in layout.fields) {
        XTIRType *ft = f.type;
        XTIRTypeKind leaf;
        NSUInteger n;
        if (ft.kind == XTIRTypeKindAgg) {
            n = [self arm64AggHFA:ft.layout elemKind:&leaf];
            if (n == 0) return 0;                       // nested non-HFA → not an HFA
        } else if (XTIRTypeKindIsFloating(ft.kind)) {
            leaf = ft.kind; n = 1;
        } else {
            return 0;                                   // a non-float leaf → not an HFA
        }
        if (ek == XTIRTypeKindVoid) ek = leaf;
        else if (ek != leaf) return 0;                  // mixed float/double → not an HFA
        count += n;
        if (count > 4) return 0;
    }
    if (count == 0 || count > 4) return 0;
    // Guard against trailing padding that would break the register mapping: the
    // element count must account for the whole aggregate.
    NSUInteger esz = XTIRTypeKindIsFloating(ek) && ek == XTIRTypeKindF64 ? 8 : 4;
    if ([self arm64AggSize:layout] != count * esz) return 0;
    if (outKind) *outKind = ek;
    return count;
}

// Byte offset of field `idx` within `layout` — the RECORDED offset. The
// front end lays fields out once (with the per-target field-alignment cap,
// blewit #5) and every backend reads the same offsets, so FE and backend
// cannot disagree. The historical prefix-sum of arm64 widths only ever
// matched because both sides packed tightly; with natural alignment the
// recorded offset is the single source of truth. Leaf widths still must
// match the FE's (the type-width invariant) or loads/stores are mis-sized.
+ (NSUInteger)arm64FieldOffset:(XTIRLayout *)layout index:(NSUInteger)idx {
    if (idx >= layout.fields.count) return [self arm64AggSize:layout];
    return layout.fields[idx].byteOffset;
}

#pragma mark - Block labels

+ (NSString *)blockLabelForFn:(XTIRFunction *)fn block:(XTIRBlock *)block {
    return [NSString stringWithFormat:@"L%@_%@", fn.name, block.name ?: @"bb_?"];
}

#pragma mark - Type canonicalization

// After a 32-bit op produces `wN`, re-canonicalise its bits so the
// in-memory representation matches the IR type's range.
+ (void)canonicaliseReg:(NSString *)reg toType:(XTIRType *)ty ctx:(XTArm64FnCtx *)ctx {
    if (!ty) return;
    switch (ty.kind) {
        case XTIRTypeKindI8:    [ctx.out appendFormat:@"    sxtb %@, %@\n", reg, reg]; break;
        case XTIRTypeKindU8:
        case XTIRTypeKindBool:  [ctx.out appendFormat:@"    uxtb %@, %@\n", reg, reg]; break;
        case XTIRTypeKindI16:   [ctx.out appendFormat:@"    sxth %@, %@\n", reg, reg]; break;
        case XTIRTypeKindU16:   [ctx.out appendFormat:@"    uxth %@, %@\n", reg, reg]; break;
        default: break;        // I32/U32: no extra; everything else unsupported
    }
}

// The single AArch64 extend instruction that canonicalises a value to
// `ty` (combining a move with the sign/zero-extension), or nil for I32/U32
// where no extension is needed (a plain move suffices). Lets a cast emit
// `uxth Wd, Wn` straight from source to destination instead of a separate
// `mov`+`uxth` pair.
+ (nullable NSString *)integerExtendMnemonicForType:(XTIRType *)ty {
    if (!ty) return nil;
    switch (ty.kind) {
        case XTIRTypeKindI8:    return @"sxtb";
        case XTIRTypeKindU8:
        case XTIRTypeKindBool:  return @"uxtb";
        case XTIRTypeKindI16:   return @"sxth";
        case XTIRTypeKindU16:   return @"uxth";
        default:                return nil;   // I32/U32: no extend
    }
}

// FP register name for an IR float type: single (s) for F32,
// double (d) for F64. The 8-byte stack slot holds either.
+ (NSString *)fregName:(int)n forType:(XTIRType *)ty {
    BOOL isDouble = ty && ty.kind == XTIRTypeKindF64;
    return [NSString stringWithFormat:@"%@%d", isDouble ? @"d" : @"s", n];
}

// YES if `insn` is an integer/bool `Const #0` — i.e. its value is the zero
// register (wzr/xzr), so a consumer can store it without materialising a reg.
+ (BOOL)isIntZeroConst:(nullable XTIRInsn *)insn {
    if (!insn || insn.opcode != XTIROpConst || !insn.result) return NO;
    if (XTIRTypeKindIsFloating(insn.result.type.kind)) return NO;
    if (insn.operands.count < 1 || insn.operands[0].kind != XTIROperandKindImmI) return NO;
    return insn.operands[0].intValue == 0;
}

#pragma mark - Load / store helpers

// Read a value into `reg`. A homed value is moved from its home register
// (the slot is never written for homed values, so a slot load would be
// stale); an unhomed value is loaded from its stack slot. GP↔FP and width
// pairing is handled by emitMove:/homeView:.
// A non-homed integer `Const` whose value materialises in a single `mov #imm`
// that is already canonical for its (unsigned) type — so a use can rematerialise
// it inline instead of round-tripping through a stack slot, and its slot def can
// be elided. Unsigned-only: `mov w,#v` with v ≤ typeMax needs no uxt, whereas a
// signed type's sxt could differ from the raw immediate. Returns the immediate
// in *outImm (NULL to just test).
+ (BOOL)rematConst:(XTIRValueId)vid imm:(nullable int64_t *)outImm ctx:(XTArm64FnCtx *)ctx {
    if (ctx.homeReg[@(vid)]) return NO;                 // homed → read the home reg
    XTIRInsn *d = ctx.defOf[@(vid)];
    if (!d || d.opcode != XTIROpConst || !d.result) return NO;
    XTIRTypeKind k = d.result.type.kind;
    if (k != XTIRTypeKindU8 && k != XTIRTypeKindU16 &&
        k != XTIRTypeKindU32 && k != XTIRTypeKindBool) return NO;
    if (d.operands.count < 1 || d.operands[0].kind != XTIROperandKindImmI) return NO;
    int64_t v = d.operands[0].intValue;
    uint64_t max = MIN(0xFFFFULL, [self unsignedTypeMax:d.result.type]);   // single-mov & in-range
    if (v < 0 || (uint64_t)v > max) return NO;
    if (outImm) *outImm = v;
    return YES;
}

+ (void)loadValue:(XTIRValueId)vid intoReg:(NSString *)reg ctx:(XTArm64FnCtx *)ctx {
    NSString *canon = ctx.homeReg[@(vid)];
    if (canon) {
        [self emitMove:reg
                  from:[self homeView:canon forType:[ctx.fn valueForId:vid].type]
                   ctx:ctx];
        return;
    }
    int64_t imm;
    if ([self rematConst:vid imm:&imm ctx:ctx]) {
        [ctx.out appendFormat:@"    mov %@, #%lld\n", reg, imm];
        return;
    }
    [ctx.out appendFormat:@"    ldr %@, %@\n",
     reg, [self spMemForOff:[self slotOffsetForValue:vid ctx:ctx] reg:reg ctx:ctx]];
}

// Commit `reg` as the value's definition. A homed value's result lives in
// its home register: move `reg` there (a no-op when the op already emitted
// straight into the home via resultReg:). An unhomed value spills to its
// slot. This is the chokepoint that makes every result site correct
// regardless of whether the op was rewritten to target the home directly.
+ (void)storeReg:(NSString *)reg intoValue:(XTIRValueId)vid ctx:(XTArm64FnCtx *)ctx {
    NSString *canon = ctx.homeReg[@(vid)];
    if (canon) {
        [self emitMove:[self homeView:canon forType:[ctx.fn valueForId:vid].type]
                  from:reg ctx:ctx];
        return;
    }
    [ctx.out appendFormat:@"    str %@, %@\n",
     reg, [self spMemForOff:[self slotOffsetForValue:vid ctx:ctx] reg:reg ctx:ctx]];
}

// Number of consecutive 64-bit GP registers an aggregate argument
// occupies under AAPCS (one per 8 bytes, rounded up). Used by both the
// caller arg-marshal and callee param-spill so a by-value struct ≤16
// bytes rides x{n}..x{n+1} consistently on both sides.
+ (NSUInteger)gpRegsForAgg:(XTIRType *)ty {
    NSUInteger sz = [self arm64AggSize:ty.layout];
    return (sz + 7) / 8;
}

// Store GP register `reg` into the value's stack slot at `+off` bytes.
+ (void)storeReg:(NSString *)reg intoValue:(XTIRValueId)vid
          offset:(NSUInteger)off ctx:(XTArm64FnCtx *)ctx {
    NSUInteger o = [self slotOffsetForValue:vid ctx:ctx] + off;
    [ctx.out appendFormat:@"    str %@, %@\n",
     reg, [self spMemForOff:o reg:reg ctx:ctx]];
}

// Load GP register `reg` from the value's stack slot at `+off` bytes.
+ (void)loadValue:(XTIRValueId)vid offset:(NSUInteger)off
          intoReg:(NSString *)reg ctx:(XTArm64FnCtx *)ctx {
    NSUInteger o = [self slotOffsetForValue:vid ctx:ctx] + off;
    [ctx.out appendFormat:@"    ldr %@, %@\n",
     reg, [self spMemForOff:o reg:reg ctx:ctx]];
}

// The frame-slot addressing operand for a load/store of `reg` at [sp + off].
// `ldr/str <reg>, [sp, #off]`'s scaled immediate tops out at 16380 for a w/s
// view and 32760 for x/d — which is what the old 16 KB FRAME BUDGET protected.
// Past the encodable range the address is STAGED (the same materialisation
// emitSpAddr does) and the access goes register-indirect, so a large frame is
// merely slower at its far end rather than a compile error (fuzz seeds
// 95/165/267: valid programs refused at the DEFAULT -O3, or at -O0 outright).
// x9 is the staging register — the prologue's large-frame temp, free during
// body emission — except when x9/w9 itself carries the data, where x16 (never
// a data register at these chokepoints' call sites) stands in.
+ (NSString *)spMemForOff:(NSUInteger)off reg:(NSString *)reg ctx:(XTArm64FnCtx *)ctx {
    NSUInteger max = ([reg hasPrefix:@"w"] || [reg hasPrefix:@"s"]) ? 16380 : 32760;
    if (off <= max) return [NSString stringWithFormat:@"[sp, #%lu]", (unsigned long)off];
    // Out of range stays sp-relative HERE on purpose: the peepholes parse
    // `[sp, #off]` and nothing else, so emitting another base register now
    // would hide the slot from store-to-load forwarding and dead-store removal
    // (measured: doing that made int_accum and bit_ops worse, not better).
    // expandStagedSlots picks the real form once the peepholes have run.
    return [NSString stringWithFormat:@"[sp, #%lu]", (unsigned long)off];
}

// Emit `add <reg>, sp, #<off>` safely. The add immediate is 12-bit (0-4095,
// optionally <<12), so a slot high in a big frame needs the offset materialised
// into the (scratch) reg first. Used for every frame-slot address computation.
// Zero the whole frame, [sp, sp + frameSize), before the epilogue lets it go
// (#1605). Up to 1 KB as straight-line stores, so a `:constantTime` function
// gains no branch; past that, a loop whose trip count is the frame's size, a
// constant. x16 walks the frame and x17 holds its end. As the port.
+ (void)emitFrameScrubCtx:(XTArm64FnCtx *)ctx {
    NSUInteger n = ctx.frameSize;
    [ctx.out appendString:@"    mov x16, sp\n"];
    if (n <= 1024) {
        for (NSUInteger o = 0; o < n; o += 16)
            [ctx.out appendString:@"    stp xzr, xzr, [x16], #16\n"];
        return;
    }
    sArm64ScrubN++;
    [self emitSpAddr:n into:@"x17" ctx:ctx];
    [ctx.out appendFormat:@"L%@_scrub_%lu:\n", ctx.fn.name, (unsigned long)sArm64ScrubN];
    [ctx.out appendString:@"    stp xzr, xzr, [x16], #16\n"];
    [ctx.out appendString:@"    cmp x16, x17\n"];
    [ctx.out appendFormat:@"    b.lo L%@_scrub_%lu\n", ctx.fn.name, (unsigned long)sArm64ScrubN];
}

+ (void)emitSpAddr:(NSUInteger)off into:(NSString *)reg ctx:(XTArm64FnCtx *)ctx {
    if (off <= 4095) {
        [ctx.out appendFormat:@"    add %@, sp, #%lu\n", reg, (unsigned long)off];
    } else if ((off & 0xFFF) == 0 && (off >> 12) <= 4095) {
        [ctx.out appendFormat:@"    add %@, sp, #%lu, lsl #12\n", reg, (unsigned long)(off >> 12)];
    } else {
        NSString *w = [@"w" stringByAppendingString:[reg substringFromIndex:1]];
        [ctx.out appendFormat:@"    mov %@, #%lu\n", w, (unsigned long)(off & 0xFFFF)];
        if (off > 0xFFFF)
            [ctx.out appendFormat:@"    movk %@, #%lu, lsl #16\n", w, (unsigned long)(off >> 16)];
        [ctx.out appendFormat:@"    add %@, sp, %@\n", reg, reg];
    }
}

// Emit `add <dest>, <base>, #<off>` safely. The add immediate is 12-bit
// (0-4095, optionally <<12), so a large object-field offset — an ivar sitting
// behind a 32KB array ivar (finding #13; `add x10, x16, #32796` failed to
// encode) — splits into `hi, lsl #12` + `lo`, or materialises through x17 past
// 16MB. Same family as the emitSpAddr frame-offset fix, at the FIELD site:
// heap objects are not bounded by the 16KB frame budget. `dest` may alias
// `base` (both forms add onto dest last); neither is ever x17 (the operand
// scratch is x16), so x17 is free for the wide case.
+ (void)emitAddImm:(NSString *)dest base:(NSString *)base
            offset:(NSUInteger)off ctx:(XTArm64FnCtx *)ctx {
    if (off <= 4095) {
        [ctx.out appendFormat:@"    add %@, %@, #%lu\n", dest, base, (unsigned long)off];
    } else if (off <= 0xFFFFFF) {
        [ctx.out appendFormat:@"    add %@, %@, #%lu, lsl #12\n",
                              dest, base, (unsigned long)(off >> 12)];
        if (off & 0xFFF)
            [ctx.out appendFormat:@"    add %@, %@, #%lu\n",
                                  dest, dest, (unsigned long)(off & 0xFFF)];
    } else {
        [self materialiseImm64:(uint64_t)off intoXReg:@"x17" ctx:ctx];
        [ctx.out appendFormat:@"    add %@, %@, x17\n", dest, base];
    }
}

// AAPCS indirect result (x8 sret): a struct return larger than 16 bytes is
// written by the callee through a hidden pointer the caller passes in x8, not
// returned in x0:x1. If this call's result is such an aggregate, point x8 at the
// caller's (correctly-sized) result slot before the branch and return YES so the
// caller's copy-back is skipped — the callee has already filled the slot. x8 is
// the reserved indirect-result temp and is not an argument register, so this is
// safe to emit last, after every arg is loaded. (≤16-byte returns → NO, x0:x1.)
+ (BOOL)emitSretSetupIfNeeded:(XTIRInsn *)insn ctx:(XTArm64FnCtx *)ctx {
    if (!insn.result || insn.result.type.kind != XTIRTypeKindAgg) return NO;
    // An HFA (e.g. NSRect = 4 doubles) is returned in v0..v3, not via x8 — even
    // though it is >16 bytes. Only a >16-byte NON-float aggregate uses the sret.
    if ([self arm64AggHFA:insn.result.type.layout elemKind:NULL] > 0) return NO;
    if ([self arm64AggSize:insn.result.type.layout] <= 16) return NO;
    [self emitSpAddr:[self slotOffsetForValue:insn.result.valueId ctx:ctx] into:@"x8" ctx:ctx];
    return YES;
}

// Capture an aggregate return into its result slot after a call: an HFA comes
// back in v0..v(n-1) (d/s per element), a ≤16-byte aggregate in x0:x1, and a
// >16-byte non-float aggregate was already written to the slot through the x8
// sret the caller set (`sretUsed`). Shared by the Call/CallIndirect/VTblDispatch
// result paths.
+ (void)captureAggResult:(XTIRInsn *)insn sretUsed:(BOOL)sretUsed ctx:(XTArm64FnCtx *)ctx {
    XTIRTypeKind ek = XTIRTypeKindVoid;
    NSUInteger hfa = [self arm64AggHFA:insn.result.type.layout elemKind:&ek];
    if (hfa > 0) {
        NSUInteger esz = (ek == XTIRTypeKindF64) ? 8 : 4;
        NSString *pfx = (ek == XTIRTypeKindF64) ? @"d" : @"s";
        for (NSUInteger k = 0; k < hfa; k++) {
            [self storeReg:[NSString stringWithFormat:@"%@%lu", pfx, (unsigned long)k]
                 intoValue:insn.result.valueId offset:esz * k ctx:ctx];
        }
        return;
    }
    if (sretUsed) return;   // >16-byte non-HFA: callee filled the slot via x8.
    NSUInteger base = [self slotOffsetForValue:insn.result.valueId ctx:ctx];
    NSUInteger sz = [self arm64AggSize:insn.result.type.layout];
    // Past #4095 straight to [sp, #off] while it encodes: the staged form
    // (mov/add x16, then [x16]) was folded back by canonicaliseStagedSlots for
    // its FIRST store only, leaving `str x1, [x16, #8]` on an x16 nothing set.
    // Mirrored in the port.
    if (base > 4095 && base + 8 <= 32760) {
        [ctx.out appendFormat:@"    str x0, [sp, #%lu]\n", (unsigned long)base];
        if (sz > 8) [ctx.out appendFormat:@"    str x1, [sp, #%lu]\n", (unsigned long)(base + 8)];
        return;
    }
    [self emitSpAddr:base into:@"x16" ctx:ctx];
    [ctx.out appendString:@"    str x0, [x16]\n"];
    if (sz > 8) [ctx.out appendString:@"    str x1, [x16, #8]\n"];
}

// Marshal a by-value aggregate ARGUMENT from value `vid`'s slot into registers,
// AAPCS: an HFA fills consecutive v-registers (fpIdx), any other aggregate fills
// consecutive GP registers (gpIdx); the matching counter is advanced. Returns NO
// without emitting anything if it doesn't fit its bank (stack-passed — unsupported,
// rare). Shared by every call path so an HFA arg (e.g. -setFrame:(NSRect)) lands
// in v-registers rather than being truncated into GP.
+ (BOOL)marshalAggArg:(XTIRValueId)vid type:(XTIRType *)aty
                gpIdx:(int *)gpIdx fpIdx:(int *)fpIdx ctx:(XTArm64FnCtx *)ctx {
    XTIRTypeKind ek = XTIRTypeKindVoid;
    NSUInteger hfa = [self arm64AggHFA:aty.layout elemKind:&ek];
    if (hfa > 0) {
        if (*fpIdx + (int)hfa > 8) return NO;
        NSUInteger esz = (ek == XTIRTypeKindF64) ? 8 : 4;
        NSString *pfx = (ek == XTIRTypeKindF64) ? @"d" : @"s";
        for (NSUInteger k = 0; k < hfa; k++)
            [self loadValue:vid offset:esz * k
                    intoReg:[NSString stringWithFormat:@"%@%d", pfx, *fpIdx + (int)k] ctx:ctx];
        *fpIdx += (int)hfa;
        return YES;
    }
    NSUInteger nregs = [self gpRegsForAgg:aty];
    if (*gpIdx + (int)nregs > 8) return NO;
    for (NSUInteger k = 0; k < nregs; k++)
        [self loadValue:vid offset:8 * k
                intoReg:[NSString stringWithFormat:@"x%d", *gpIdx + (int)k] ctx:ctx];
    *gpIdx += (int)nregs;
    return YES;
}

// Copy `sz` bytes between memory [x16, #0..] and a frame slot [sp, #slot..] in
// 8/4/2/1-byte chunks (a single `ldr x17` would drop everything past 8 bytes).
// `toFrame` = direction (YES: mem→frame, NO: frame→mem). The transfer rides
// w17/x17, the memory side stays in x16. A narrow strb/strh's scaled immediate
// caps at 4095/8190, so a struct staged high in a big frame overflows it —
// when the slot is out of range we stage the frame base in x15 (a free
// transient scratch here) and address the frame at small offsets.
+ (void)emitAggCopy:(NSUInteger)sz frameSlot:(NSUInteger)slot
            toFrame:(BOOL)toFrame ctx:(XTArm64FnCtx *)ctx {
    NSString *fb = @"sp"; NSUInteger fbias = slot;
    if (slot + sz > 4095) {                 // beyond the strb/strh immediate
        [self emitSpAddr:slot into:@"x15" ctx:ctx];
        fb = @"x15"; fbias = 0;
    }
    NSArray<NSArray *> *chunks = @[@[@8, @"ldr", @"str", @"x17"],
                                   @[@4, @"ldr", @"str", @"w17"],
                                   @[@2, @"ldrh", @"strh", @"w17"],
                                   @[@1, @"ldrb", @"strb", @"w17"]];
    // The tail (<8-byte chunks) of a >4KB aggregate can sit past the narrow
    // load/store immediates (strb tops out at #4095 — finding #13's family).
    // Rebase BOTH pointers once at the first such chunk; `reb` is subtracted
    // from every subsequent offset. The 8-byte chunks never need it (frame
    // aggregates are under the 16KB budget; ldr/str x reach #32760).
    NSUInteger off = 0, reb = 0;
    for (NSArray *c in chunks) {
        NSUInteger w = [c[0] unsignedIntegerValue];
        while (sz - off >= w) {
            if (w < 8 && reb == 0 && off > 4095) {
                [self emitAddImm:@"x16" base:@"x16" offset:off ctx:ctx];
                [self emitSpAddr:slot + off into:@"x15" ctx:ctx];
                fb = @"x15"; fbias = 0; reb = off;
            }
            if (toFrame) {            // mem [x16] → frame
                [ctx.out appendFormat:@"    %@ %@, [x16, #%lu]\n", c[1], c[3], (unsigned long)(off - reb)];
                [ctx.out appendFormat:@"    %@ %@, [%@, #%lu]\n", c[2], c[3], fb, (unsigned long)(fbias + off - reb)];
            } else {                  // frame → mem [x16]
                [ctx.out appendFormat:@"    %@ %@, [%@, #%lu]\n", c[1], c[3], fb, (unsigned long)(fbias + off - reb)];
                [ctx.out appendFormat:@"    %@ %@, [x16, #%lu]\n", c[2], c[3], (unsigned long)(off - reb)];
            }
            off += w;
        }
    }
}

#pragma mark - Operand evaluation

// Materialise `op` into register `reg`. For Use operands: load from
// the slot. For ImmI: emit mov. Other operand kinds are not used in
// the trivial subset.
// Build a 32-bit immediate into a w-register via movz/movk.
+ (void)materialiseImm32:(uint32_t)bits intoWReg:(NSString *)reg ctx:(XTArm64FnCtx *)ctx {
    [ctx.out appendFormat:@"    movz %@, #%u\n", reg, bits & 0xFFFF];
    if ((bits >> 16) != 0) {
        [ctx.out appendFormat:@"    movk %@, #%u, lsl #16\n", reg, (bits >> 16) & 0xFFFF];
    }
}

// Build a 64-bit immediate into an x-register via movz/movk.
+ (void)materialiseImm64:(uint64_t)bits intoXReg:(NSString *)reg ctx:(XTArm64FnCtx *)ctx {
    [ctx.out appendFormat:@"    movz %@, #%u\n", reg, (unsigned)(bits & 0xFFFF)];
    for (int shift = 16; shift < 64; shift += 16) {
        unsigned chunk = (unsigned)((bits >> shift) & 0xFFFF);
        if (chunk != 0) {
            [ctx.out appendFormat:@"    movk %@, #%u, lsl #%d\n", reg, chunk, shift];
        }
    }
}

// Put a deref's effective address in x16. arm64 is a flat host: a pointer
// is dereferenced directly, with no address remapping. (xtc programs that
// poke absolute Atari addresses — hardware registers, ZP — are 6502-only;
// they are never compiled for this backend, so no value reaching a deref
// is an Atari address. A genuinely bad pointer faults, as it should on the
// host.) `src` may be a homed callee-saved register, so move it into x16
// only when it is not already there.
+ (void)emitDerefAddrFor:(XTIROperand *)ptrOp ctx:(XTArm64FnCtx *)ctx {
    NSString *p = [self operandReg:ptrOp intoScratch:@"x16" ctx:ctx];
    if (![p isEqualToString:@"x16"]) [self emitMove:@"x16" from:p ctx:ctx];
}

// Load one operand into an FP register. A use goes through loadValue, which
// already knows the FP form; an immediate has to be built in a GP scratch and
// moved across with `fmov`, since movz/movk cannot target the FP bank.
+ (void)loadFPOperand:(XTIROperand *)op intoReg:(NSString *)reg
               double:(BOOL)dbl ctx:(XTArm64FnCtx *)ctx {
    if (op.kind == XTIROperandKindUse) {
        [self loadValue:op.valueId intoReg:reg ctx:ctx];
        return;
    }
    NSString *gp = dbl ? @"x14" : @"w14";
    [self materialiseOperand:op intoReg:gp ctx:ctx];
    [ctx.out appendFormat:@"    fmov %@, %@\n", reg, gp];
}

+ (void)materialiseOperand:(XTIROperand *)op intoReg:(NSString *)reg ctx:(XTArm64FnCtx *)ctx {
    switch (op.kind) {
        case XTIROperandKindUse: {
            // A constant is cheaper to REBUILD here than to fetch. Otherwise it
            // goes wherever the allocator put it — a home register, or a frame
            // slot — and arrives by a copy, so passing three constants to a
            // call cost eight instructions in arc_alloc's hot loop: three to
            // materialise, one to mask a constant zero back into its width, and
            // four to copy them into x0-x2. Rebuilding makes that three movs.
            //
            // The defining Const is still emitted if anything else reads it;
            // when nothing does, it is dead and goes the usual way.
            XTIRInsn *d = ctx.defOf[@(op.valueId)];
            if (d && d.opcode == XTIROpConst && d.operands.count >= 1 &&
                d.operands[0].kind == XTIROperandKindImmI) {
                [self materialiseOperand:d.operands[0] intoReg:reg ctx:ctx];
                break;
            }
            [self loadValue:op.valueId intoReg:reg ctx:ctx];
            break;
        }
        case XTIROperandKindImmI: {
            int64_t v = op.intValue;
            // Use `mov w<n>, #imm` for small immediates, else `movz`/`movk`.
            if (v >= 0 && v <= 0xFFFF) {
                [ctx.out appendFormat:@"    mov %@, #%lld\n", reg, v];
            } else if ([reg hasPrefix:@"x"]) {
                // An X destination takes the FULL 64 bits. This used to cast to
                // uint32_t unconditionally, which was invisible while nothing
                // wider than 32 bits existed — `(u64)1000000000000` arrived as
                // its low half and every later result was quietly wrong.
                [self materialiseImm64:(uint64_t)v intoXReg:reg ctx:ctx];
            } else {
                uint32_t bits = (uint32_t)v;
                [ctx.out appendFormat:@"    movz %@, #%u\n", reg, bits & 0xFFFF];
                if ((bits >> 16) != 0) {
                    [ctx.out appendFormat:@"    movk %@, #%u, lsl #16\n", reg, (bits >> 16) & 0xFFFF];
                }
            }
            break;
        }
        case XTIROperandKindImmF: {
            // Float immediate — the encoded bytes are packed
            // little-endian into floatRawBytes (5 bytes for F40,
            // 8 for F64). Build the full 64-bit value in the
            // x-form of the target register via movz/movk so the
            // bytes survive; the Const handler stores the slot.
            // NOTE: arm64 float load/store remains 4-byte-truncated
            // (the integer width logic), so float correctness on
            // arm64 awaits the float-arithmetic task; this just
            // avoids emitting an "unsupported operand" stub.
            uint64_t bits = op.floatRawBytes;
            NSString *xreg = [reg hasPrefix:@"w"]
                ? [@"x" stringByAppendingString:[reg substringFromIndex:1]]
                : reg;
            [ctx.out appendFormat:@"    movz %@, #%u\n", xreg, (unsigned)(bits & 0xFFFF)];
            for (int shift = 16; shift < 64; shift += 16) {
                unsigned chunk = (unsigned)((bits >> shift) & 0xFFFF);
                if (chunk != 0) {
                    [ctx.out appendFormat:@"    movk %@, #%u, lsl #%d\n", xreg, chunk, shift];
                }
            }
            break;
        }
        default:
            [ctx.out appendFormat:@"    // unsupported operand kind %d\n", (int)op.kind];
            break;
    }
}

#pragma mark - Phi-edge copies

// Before emitting a terminator that targets `successor`, copy each
// phi's predecessor-operand value into the phi-result's slot.
// Emit one phi's edge copy: incoming value `vop` -> phi result (home reg or slot).
+ (void)emitOnePhiCopy:(XTIRInsn *)phi source:(XTIROperand *)vop ctx:(XTArm64FnCtx *)ctx
{
    // Size the copy register to the phi's type: a Ptr/Memory phi is 8 bytes
    // (a hardcoded w16 would truncate a loop-carried pointer); a float phi
    // needs an FP scratch (a w16 integer view garbles it).
    XTIRType *pty = phi.result.type;

    // An AGGREGATE phi is a slot-to-slot copy, not a register move.
    //
    // Aggregates are never homed (see the `k == XTIRTypeKindAgg` skip in the homing
    // pass) — a struct value always lives in a frame slot. Sizing a register from the
    // phi's type therefore fell back to a 32-bit view and copied the FIRST FOUR BYTES,
    // silently dropping the rest: an 8-byte Rect through a ternary kept its x,y and
    // zeroed its w,h. Compiles clean, naturally.
    //
    // (The same class of bug was already fixed for an aggregate Load — "a single
    // `ldr x17` dropped every byte past the first 8". The phi was missed.)
    if (pty && pty.kind == XTIRTypeKindAgg && vop.kind == XTIROperandKindUse) {
        NSUInteger sz = [self arm64AggSize:pty.layout];
        [self emitSpAddr:[self slotOffsetForValue:vop.valueId ctx:ctx]
                    into:@"x16" ctx:ctx];
        [self emitAggCopy:sz
                frameSlot:[self slotOffsetForValue:phi.result.valueId ctx:ctx]
                  toFrame:YES ctx:ctx];
        return;
    }

    BOOL fp = pty && XTIRTypeKindIsFloating(pty.kind);
    NSString *phiHome = ctx.homeReg[@(phi.result.valueId)];
    if (phiHome && vop.kind == XTIROperandKindUse) {
        // Phi homed + value is an SSA use: materialise directly into the home.
        NSString *dest = [self homeView:phiHome forType:pty];
        // A narrow value a 32-bit instruction wrote copies as `mov x, x`, as a
        // call argument does (marshalArgOperand): free at rename, where a
        // 32-bit copy costs a cycle on the loop-carried chain.
        NSString *srcHome = ctx.homeReg[@(vop.valueId)];
        if (!fp && [dest hasPrefix:@"w"] && [phiHome hasPrefix:@"x"] && [srcHome hasPrefix:@"x"]
            && [self writesW32:ctx.defOf[@(vop.valueId)]]) {
            [self emitMove:phiHome from:srcHome ctx:ctx];
            return;
        }
        [self loadValue:vop.valueId intoReg:dest ctx:ctx];
    } else {
        // Unhomed result, or a Const/Sym operand (a float immediate must build
        // through a GP reg) — stage via scratch and let storeReg settle it.
        NSString *scratch = (fp && vop.kind == XTIROperandKindUse)
            ? [self fregName:16 forType:pty]
            : [self regName:16 forType:pty];
        NSString *src = [self operandReg:vop intoScratch:scratch ctx:ctx];
        [self storeReg:src intoValue:phi.result.valueId ctx:ctx];
    }
}

+ (void)emitPhiCopiesFrom:(XTIRBlock *)predBlock
                     to:(XTIRBlock *)successor
                    ctx:(XTArm64FnCtx *)ctx
{
    // Collect this edge's copies (each phi's incoming value for predBlock).
    NSMutableArray<XTIRInsn *> *phis = [NSMutableArray array];
    NSMutableArray<XTIROperand *> *srcs = [NSMutableArray array];
    for (XTIRInsn *phi in successor.phiNodes) {
        if (phi.opcode != XTIROpPhi) continue;
        // A memory token orders effects and holds no value: no copy (a
        // devirtualised call's join had one, copied through the frame).
        if (phi.result && phi.result.type.kind == XTIRTypeKindMemory) continue;
        // Vector phis (reduction accumulators) are usually coalesced onto one
        // v-register at function-emit start (same register ⇒ no-op), and must
        // never route through the w16 scalar scratch below. But a SHARED
        // preheader incoming — one init splat feeding U accumulator phis
        // (#1198) — can coalesce with only ONE of them; the others need a real
        // full-width edge copy. srcs are all the one shared register and dests
        // are distinct classes, so in-order emission cannot lose a copy.
        if (phi.result && phi.result.type.kind == XTIRTypeKindVec) {
            for (NSUInteger i = 0; i + 1 < phi.operands.count; i += 2) {
                XTIROperand *bop = phi.operands[i];
                if (bop.kind != XTIROperandKindBlock || bop.blockRef != predBlock) continue;
                XTIROperand *inc = phi.operands[i + 1];
                NSString *dst = ctx.vecReg[@(phi.result.valueId)];
                NSString *src = inc.kind == XTIROperandKindUse ? ctx.vecReg[@(inc.valueId)] : nil;
                if (dst && src && ![dst isEqualToString:src])   // orr = the v-to-v move
                    [ctx.out appendFormat:@"    orr %@.16b, %@.16b, %@.16b\n", dst, src, src];
                break;
            }
            continue;
        }
        for (NSUInteger i = 0; i + 1 < phi.operands.count; i += 2) {
            XTIROperand *bop = phi.operands[i];
            if (bop.kind == XTIROperandKindBlock && bop.blockRef == predBlock) {
                [phis addObject:phi]; [srcs addObject:phi.operands[i + 1]]; break;
            }
        }
    }
    NSUInteger n = phis.count;
    if (n == 0) return;
    // Phi copies are a PARALLEL assignment. The old code copied them in phi
    // order assuming no phi's incoming value is a SIBLING phi on the same edge
    // — but the loop unroller breaks that: an outer header gets `v <- i` next
    // to `i <- i+1`, and copying `i` first makes `v` read the new i (a nested
    // loop's counter came out one too high). Emit in dependency order: a copy
    // whose result is read by another pending copy goes LAST. (#402 fixed the
    // same lost-copy hazard for m68k/xt6502.)
    NSMutableIndexSet *pending = [NSMutableIndexSet indexSetWithIndexesInRange:NSMakeRange(0, n)];
    while (pending.count) {
        NSInteger pick = -1;
        for (NSUInteger idx = pending.firstIndex; idx != NSNotFound;
             idx = [pending indexGreaterThanIndex:idx]) {
            XTIRValueId did = phis[idx].result.valueId;
            BOOL blocked = NO;
            for (NSUInteger o = pending.firstIndex; o != NSNotFound;
                 o = [pending indexGreaterThanIndex:o]) {
                if (o == idx) continue;
                if (srcs[o].kind == XTIROperandKindUse && srcs[o].valueId == did) {
                    blocked = YES; break;
                }
            }
            if (!blocked) { pick = (NSInteger)idx; break; }
        }
        if (pick >= 0) {
            [self emitOnePhiCopy:phis[(NSUInteger)pick] source:srcs[(NSUInteger)pick] ctx:ctx];
            [pending removeIndex:(NSUInteger)pick];
            continue;
        }
        // Only cycles are left: every pending copy's destination is read by
        // exactly one other pending copy. Break one (emitPhiCycle) and go round
        // again for the next.
        NSMutableArray<NSNumber *> *cyc = [NSMutableArray array];
        NSUInteger first = pending.firstIndex;
        NSUInteger cur = first;
        while (YES) {
            [cyc addObject:@(cur)];
            XTIRValueId want = srcs[cur].valueId;
            NSUInteger next = NSNotFound;
            for (NSUInteger j = pending.firstIndex; j != NSNotFound && next == NSNotFound;
                 j = [pending indexGreaterThanIndex:j])
                if (phis[j].result.valueId == want) next = j;
            if (next == NSNotFound || next == first) break;
            cur = next;
        }
        [self emitPhiCycle:cyc phis:phis srcs:srcs ctx:ctx];
        for (NSNumber *c in cyc) [pending removeIndex:c.unsignedIntegerValue];
    }
}

// One phi-copy cycle, c0 <- c1 <- ... <- ck-1 <- c0 (copy c(i) reads the
// destination of c(i+1)). The first destination is saved, the chain runs, and
// the saved value goes into the last destination, so a cycle of any length
// needs one register and SP never moves. Every member has the same type. A
// scalar is saved in x15/w15 or d17/s17: neither is a home, and emitOnePhiCopy
// stages through x16/d16, with x9 as the address temp for a far slot. (The old
// scheme read every member into its own scratch first; with three per class it
// fell back to an in-place copy for a longer cycle or an aggregate one, and a
// rotation of eight ints or five doubles came out wrong.) An aggregate lives in
// a slot and goes chunk by chunk (8, 4, 2, then 1 bytes), each chunk a cycle of
// its own through x15 with x17 carrying the data and x9 the address.
+ (void)emitPhiCycle:(NSArray<NSNumber *> *)cyc phis:(NSArray<XTIRInsn *> *)phis
                srcs:(NSArray<XTIROperand *> *)srcs ctx:(XTArm64FnCtx *)ctx
{
    NSUInteger k = cyc.count;
    NSUInteger last = cyc[k - 1].unsignedIntegerValue;
    XTIRType *pty = phis[last].result.type;
    if (pty && pty.kind == XTIRTypeKindAgg) {
        NSUInteger sz = [self arm64AggSize:pty.layout];
        NSUInteger off = 0;
        off = [self phiCycleChunks:cyc phis:phis srcs:srcs size:sz off:off width:8 ld:@"ldr" st:@"str" view:@"x" ctx:ctx];
        off = [self phiCycleChunks:cyc phis:phis srcs:srcs size:sz off:off width:4 ld:@"ldr" st:@"str" view:@"w" ctx:ctx];
        off = [self phiCycleChunks:cyc phis:phis srcs:srcs size:sz off:off width:2 ld:@"ldrh" st:@"strh" view:@"w" ctx:ctx];
        off = [self phiCycleChunks:cyc phis:phis srcs:srcs size:sz off:off width:1 ld:@"ldrb" st:@"strb" view:@"w" ctx:ctx];
        return;
    }
    NSString *save = (pty && XTIRTypeKindIsFloating(pty.kind))
        ? [self fregName:17 forType:pty]
        : [self regName:15 forType:pty];
    [self materialiseOperand:srcs[last] intoReg:save ctx:ctx];
    for (NSUInteger i = 0; i + 1 < k; i++) {
        NSUInteger c = cyc[i].unsignedIntegerValue;
        [self emitOnePhiCopy:phis[c] source:srcs[c] ctx:ctx];
    }
    [self storeReg:save intoValue:phis[last].result.valueId ctx:ctx];
}

// The `width`-byte chunks of an aggregate cycle from `off` while they fit;
// returns the offset after them.
+ (NSUInteger)phiCycleChunks:(NSArray<NSNumber *> *)cyc phis:(NSArray<XTIRInsn *> *)phis
                        srcs:(NSArray<XTIROperand *> *)srcs size:(NSUInteger)sz
                         off:(NSUInteger)off width:(NSUInteger)w
                          ld:(NSString *)ld st:(NSString *)st view:(NSString *)view
                         ctx:(XTArm64FnCtx *)ctx
{
    NSUInteger k = cyc.count;
    NSUInteger last = cyc[k - 1].unsignedIntegerValue;
    NSString *save = [view stringByAppendingString:@"15"];
    NSString *data = [view stringByAppendingString:@"17"];
    while (sz - off >= w) {
        [self emitSpAddr:[self slotOffsetForValue:srcs[last].valueId ctx:ctx] + off into:@"x9" ctx:ctx];
        [ctx.out appendFormat:@"    %@ %@, [x9]\n", ld, save];
        for (NSUInteger i = 0; i + 1 < k; i++) {
            NSUInteger c = cyc[i].unsignedIntegerValue;
            [self emitSpAddr:[self slotOffsetForValue:srcs[c].valueId ctx:ctx] + off into:@"x9" ctx:ctx];
            [ctx.out appendFormat:@"    %@ %@, [x9]\n", ld, data];
            [self emitSpAddr:[self slotOffsetForValue:phis[c].result.valueId ctx:ctx] + off into:@"x9" ctx:ctx];
            [ctx.out appendFormat:@"    %@ %@, [x9]\n", st, data];
        }
        [self emitSpAddr:[self slotOffsetForValue:phis[last].result.valueId ctx:ctx] + off into:@"x9" ctx:ctx];
        [ctx.out appendFormat:@"    %@ %@, [x9]\n", st, save];
        off += w;
    }
    return off;
}

#pragma mark - ICmp predicate → AArch64 condition

+ (NSString *)condStringForICmpPredicate:(uint8_t)pred {
    switch (pred) {
        case XTIRICmpEQ:  return @"eq";
        case XTIRICmpNE:  return @"ne";
        case XTIRICmpSLT: return @"lt";
        case XTIRICmpSGT: return @"gt";
        case XTIRICmpSLE: return @"le";
        case XTIRICmpSGE: return @"ge";
        case XTIRICmpULT: return @"lo";
        case XTIRICmpUGT: return @"hi";
        case XTIRICmpULE: return @"ls";
        case XTIRICmpUGE: return @"hs";
        default:          return @"eq";
    }
}

// Materialise an ICmp's operands and emit the `cmp` (setting the flags), then
// return its AArch64 condition string. Shared by the standalone ICmp (→ cset)
// and the fused CondBranch (→ b.<cond>).
// YES if `target` has a phi with an incoming edge from `from` — i.e. branching
// from `from` to `target` requires edge copies. Used to gate the `cbz`/`cbnz`
// fusion (which reads a register, not flags) to edges with no intervening copy.
// A goes only to J, has no phis, and every phi of J taking a value from B
// takes one from A: so J's copies from B may run before B's branch, as the
// path through A writes each of them again.
static BOOL armRejoins(XTIRBlock *a, XTIRBlock *j, XTIRBlock *b) {
    XTIRInsn *at = a.terminator;
    if (!at || at.opcode != XTIROpBranch || at.operands.count < 1 || at.operands[0].blockRef != j
        || a.phiNodes.count != 0) return NO;
    for (XTIRInsn *ph in j.phiNodes) {
        BOOL fromB = NO, fromA = NO;
        for (NSUInteger q = 0; q + 1 < ph.operands.count; q += 2) {
            if (ph.operands[q].blockRef == b) fromB = YES;
            if (ph.operands[q].blockRef == a) fromA = YES;
        }
        if (fromB && !fromA) return NO;
    }
    return YES;
}

static BOOL sameArm64Reg(NSString *a, NSString *b);

// Whether the copies on the edge from `from` to `to` write the register `home`.
static BOOL copiesWrite(XTIRBlock *to, XTIRBlock *from, NSString *home, XTArm64FnCtx *ctx) {
    for (XTIRInsn *phi in to.phiNodes) {
        if (!phi.result || phi.result.type.kind == XTIRTypeKindMemory) continue;
        BOOL fromHere = NO;
        for (NSUInteger k = 0; k + 1 < phi.operands.count; k += 2)
            if (phi.operands[k].kind == XTIROperandKindBlock && phi.operands[k].blockRef == from) fromHere = YES;
        if (!fromHere) continue;
        NSString *h = ctx.homeReg[@(phi.result.valueId)];
        if (h && sameArm64Reg(h, home)) return YES;
    }
    return NO;
}

static BOOL phiCopiesNeeded(XTIRBlock *target, XTIRBlock *from) {
    if (!target) return NO;
    for (XTIRInsn *phi in target.phiNodes) {
        if (phi.opcode != XTIROpPhi) continue;
        if (phi.result && phi.result.type.kind == XTIRTypeKindMemory) continue;
        for (NSUInteger k = 0; k + 1 < phi.operands.count; k += 2)
            if (phi.operands[k].kind == XTIROperandKindBlock &&
                phi.operands[k].blockRef == from) return YES;
    }
    return NO;
}

// The taken-edge phi copies are emitted UNCONDITIONALLY before the conditional
// branch (so they also run down the fall-through path, which then overwrites its
// own phi slots). That is safe only if no taken-edge copy DESTINATION is a
// fall-edge copy SOURCE — otherwise the taken copy clobbers a value the fall
// copy still needs (e.g. a rotated loop's `pb_i <- i+1` back-edge copy destroys
// pb_i, which the exit edge's `last <- pb_i` copy reads). When they overlap the
// taken copies must go on the taken path only.
static BOOL takenPhiClobbersFallSrc(XTIRBlock *t, XTIRBlock *f, XTIRBlock *from) {
    if (!t || !f) return NO;
    NSMutableSet<NSNumber *> *takenDests = [NSMutableSet set];
    for (XTIRInsn *phi in t.phiNodes) {
        if (phi.opcode != XTIROpPhi || !phi.result) continue;
        for (NSUInteger k = 0; k + 1 < phi.operands.count; k += 2)
            if (phi.operands[k].kind == XTIROperandKindBlock && phi.operands[k].blockRef == from) {
                [takenDests addObject:@(phi.result.valueId)]; break;
            }
    }
    if (takenDests.count == 0) return NO;
    for (XTIRInsn *phi in f.phiNodes) {
        if (phi.opcode != XTIROpPhi) continue;
        for (NSUInteger k = 0; k + 1 < phi.operands.count; k += 2)
            if (phi.operands[k].kind == XTIROperandKindBlock && phi.operands[k].blockRef == from) {
                XTIROperand *src = phi.operands[k + 1];
                if (src.kind == XTIROperandKindUse && [takenDests containsObject:@(src.valueId)])
                    return YES;
                break;
            }
    }
    return NO;
}

// The bit width tbz/tbnz may test in a value of this integer type, or 0.
static NSUInteger bitTestWidth(XTIRType *t) {
    if (!t) return 0;
    switch (t.kind) {
        case XTIRTypeKindI8: case XTIRTypeKindU8: return 8;
        case XTIRTypeKindI16: case XTIRTypeKindU16: return 16;
        case XTIRTypeKindI32: case XTIRTypeKindU32: return 32;
        case XTIRTypeKindI64: case XTIRTypeKindU64: return 64;
        default: return 0;
    }
}

// The bit an integer constant 2^k sets (an immediate or a Const), or -1.
static NSInteger powerOfTwoBit(XTIROperand *o, XTArm64FnCtx *ctx) {
    int32_t v;
    if (o.kind == XTIROperandKindImmI) v = (int32_t)o.intValue;
    else if (o.kind == XTIROperandKindUse) {
        XTIRInsn *d = ctx.defOf[@(o.valueId)];
        if (!d || d.opcode != XTIROpConst || !d.result || XTIRTypeKindIsFloating(d.result.type.kind)
            || d.operands.count < 1 || d.operands[0].kind != XTIROperandKindImmI) return -1;
        v = (int32_t)d.operands[0].intValue;
    } else return -1;
    if (v <= 0 || (v & (v - 1)) != 0) return -1;
    NSInteger k = 0;
    while (v > 1) { v >>= 1; k++; }
    return k;
}

// If `icmp` is an `x == 0` / `x != 0` test (EQ/NE predicate against an
// integer/pointer zero — either an ImmI 0 or a Use of a `Const #0`), return the
// non-zero operand `x` (suitable for `cbz`/`cbnz`); otherwise nil.
static XTIROperand *icmpZeroTestValue(XTIRInsn *icmp, XTArm64FnCtx *ctx) {
    if (!icmp || icmp.opcode != XTIROpICmp || icmp.operands.count < 2) return nil;
    BOOL (^isZero)(XTIROperand *) = ^BOOL(XTIROperand *o) {
        if (o.kind == XTIROperandKindImmI) return o.intValue == 0;
        if (o.kind == XTIROperandKindUse) {
            XTIRInsn *d = ctx.defOf[@(o.valueId)];
            return d && d.opcode == XTIROpConst && d.operands.count >= 1 &&
                   d.operands[0].kind == XTIROperandKindImmI && d.operands[0].intValue == 0;
        }
        return NO;
    };
    XTIROperand *o0 = icmp.operands[0], *o1 = icmp.operands[1];
    // An unsigned test against zero is one too: x > 0 and 0 < x are x != 0,
    // x <= 0 and 0 >= x are x == 0 (sort_small's `j > 0`).
    XTIRICmpPredicate pr = icmp.predicate;
    BOOL eqne = pr == XTIRICmpEQ || pr == XTIRICmpNE;
    XTIROperand *val = nil;
    if (isZero(o1) && (eqne || pr == XTIRICmpUGT || pr == XTIRICmpULE)) val = o0;
    else if (isZero(o0) && (eqne || pr == XTIRICmpULT || pr == XTIRICmpUGE)) val = o1;
    if (!val) return nil;
    // cbz/cbnz are GP-register only; ICmp never has float operands, but guard.
    XTIRType *vt = (val.kind == XTIROperandKindUse) ? [ctx.fn valueForId:val.valueId].type
                                                    : val.type;
    if (vt && XTIRTypeKindIsFloating(vt.kind)) return nil;
    return val;
}

// NEON v-register index for a vector value (assigned in def order; q<n>/v<n> are
// the same physical register).
+ (NSUInteger)vecIndexForValue:(XTIRValueId)vid ctx:(XTArm64FnCtx *)ctx {
    NSString *e = ctx.vecReg[@(vid)];
    if (e) return (NSUInteger)[[e substringFromIndex:1] integerValue];
    NSUInteger n = ctx.vecNext++;
    if (n > 15) n = 15;                    // backstop; vectorized bodies are tiny
    ctx.vecReg[@(vid)] = [NSString stringWithFormat:@"v%lu", (unsigned long)n];
    return n;
}

// Lane-arrangement suffix for arithmetic on a vector of `lane`.
+ (NSString *)neonArrFor:(XTIRType *)lane {
    uint32_t w = lane ? XTIRTypeKindByteWidth(lane.kind) : 4;
    if (w == 1) return @"16b";
    if (w == 2) return @"8h";
    if (w == 8) return @"2d";
    return @"4s";
}

+ (NSString *)emitCompareForICmp:(XTIRInsn *)insn ctx:(XTArm64FnCtx *)ctx {
    // Pointers are 8 bytes on arm64; comparing them through 32-bit w-registers
    // truncates to the low word (two distinct heap pointers whose low 32 bits
    // collide would read equal, breaking p==null tests), so size the compare to
    // the operand type: x-regs for Ptr/Memory, w-regs for narrow integers.
    XTIRType *t0 = (insn.operands[0].kind == XTIROperandKindUse)
        ? [ctx.fn valueForId:insn.operands[0].valueId].type : insn.operands[0].type;
    XTIRType *t1 = (insn.operands[1].kind == XTIROperandKindUse)
        ? [ctx.fn valueForId:insn.operands[1].valueId].type : insn.operands[1].type;
    NSString *r0, *r1;
    if ([self irTypeNeedsXReg:t0] || [self irTypeNeedsXReg:t1]) {
        r0 = @"x16"; r1 = @"x17";
        [self materialiseOperand:insn.operands[0] intoReg:r0 ctx:ctx];
        [self materialiseOperand:insn.operands[1] intoReg:r1 ctx:ctx];
    } else {
        // Fold a small constant right-hand side into `cmp r0, #imm` (the imm12
        // form), eliding the `mov #imm` that otherwise feeds the compare — this
        // sits on the loop-control critical path that gates the back-edge branch.
        NSNumber *imm = [self imm12ForOperand:insn.operands[1] ctx:ctx];
        if (imm) {
            r0 = [self operandReg:insn.operands[0] intoScratch:@"w16" ctx:ctx];
            [ctx.out appendFormat:@"    cmp %@, #%@\n", r0, imm];
            return [self condStringForICmpPredicate:insn.predicate];
        }
        NSString *immS = [self imm12ShiftedForOperand:insn.operands[1] ctx:ctx];
        if (immS) {
            r0 = [self operandReg:insn.operands[0] intoScratch:@"w16" ctx:ctx];
            [ctx.out appendFormat:@"    cmp %@, #%@\n", r0, immS];
            return [self condStringForICmpPredicate:insn.predicate];
        }
        r0 = [self operandReg:insn.operands[0] intoScratch:@"w16" ctx:ctx];
        r1 = [self operandReg:insn.operands[1] intoScratch:@"w17" ctx:ctx];
    }
    [ctx.out appendFormat:@"    cmp %@, %@\n", r0, r1];
    return [self condStringForICmpPredicate:insn.predicate];
}

// The same for a float/double compare: emit the `fcmp` and return the
// condition it leaves in the flags. A fused FCmp (its only reader a branch or a
// select in the same block) is emitted HERE instead of at its own site, so the
// reader can branch or select on the flags directly.
// The AArch64 condition that holds when `cc` does NOT: what a `b.` needs to
// branch the other way. A FLAG inversion, not a relation inversion — which is
// what a short-circuit `&&` needs, and why `mi`/`pl` and `ls`/`hi` (the float
// pairs) are not the obvious ones.
+ (NSString *)invertCond:(NSString *)cc {
    if ([cc isEqualToString:@"eq"]) return @"ne";
    if ([cc isEqualToString:@"ne"]) return @"eq";
    if ([cc isEqualToString:@"mi"]) return @"pl";
    if ([cc isEqualToString:@"pl"]) return @"mi";
    if ([cc isEqualToString:@"gt"]) return @"le";
    if ([cc isEqualToString:@"le"]) return @"gt";
    if ([cc isEqualToString:@"ls"]) return @"hi";
    if ([cc isEqualToString:@"hi"]) return @"ls";
    if ([cc isEqualToString:@"ge"]) return @"lt";
    if ([cc isEqualToString:@"lt"]) return @"ge";
    if ([cc isEqualToString:@"lo"]) return @"hs";
    if ([cc isEqualToString:@"hs"]) return @"lo";
    return @"eq";
}

+ (NSString *)emitCompareForFCmp:(XTIRInsn *)insn ctx:(XTArm64FnCtx *)ctx {    XTIRValue *av = [ctx.fn valueForId:insn.operands[0].valueId];
    // Two f16 patterns (U16s): compared in half precision (FEAT_FP16), which
    // orders them as their f32 values do. As the port.
    if (av.type.kind == XTIRTypeKindU16) {
        NSString *a = [self operandReg:insn.operands[0] intoScratch:@"w16" ctx:ctx];
        [ctx.out appendFormat:@"    fmov s0, %@\n", a];
        NSString *b = [self operandReg:insn.operands[1] intoScratch:@"w16" ctx:ctx];
        [ctx.out appendFormat:@"    fmov s1, %@\n", b];
        [ctx.out appendString:@"    fcmp h0, h1\n"];
    } else {
        NSString *s0 = [self fregName:0 forType:av.type];
        NSString *s1 = [self fregName:1 forType:av.type];
        NSString *a = [self operandReg:insn.operands[0] intoScratch:s0 ctx:ctx];
        NSString *b = [self operandReg:insn.operands[1] intoScratch:s1 ctx:ctx];
        [ctx.out appendFormat:@"    fcmp %@, %@\n", a, b];
    }
    switch (insn.predicate) {
        case XTIRFCmpOEQ: return @"eq";
        case XTIRFCmpONE: return @"ne";
        case XTIRFCmpOLT: return @"mi";
        case XTIRFCmpOGT: return @"gt";
        case XTIRFCmpOLE: return @"ls";
        case XTIRFCmpOGE: return @"ge";
        default:          return @"eq";
    }
}

#pragma mark - Single instruction emission

// If `c` is a Const whose float value is exactly 2^k (k≥1), return k, else 0.
+ (int)pow2FbitsOfConst:(XTIRInsn *)c {
    if (!c || c.opcode != XTIROpConst || c.operands.count < 1) return 0;
    if (c.operands[0].kind != XTIROperandKindImmF) return 0;
    uint64_t raw = c.operands[0].floatRawBytes;   // IEEE-754 double bits
    uint64_t mant = raw & (((uint64_t)1 << 52) - 1);
    uint64_t expf = (raw >> 52) & 0x7FF;
    uint64_t sign = raw >> 63;
    if (sign || mant != 0 || expf == 0 || expf == 0x7FF) return 0;
    int e = (int)expf - 1023;
    return e >= 1 ? e : 0;
}

// The divides that become `scvtf #k` (computeFusionsForCtx emits them): an
// FDiv of a single-use SIToFp/UIToFp by a const 2^k, k in 1..32 (f32) or
// 1..64 (f64). Decided before liveness so it can keep the convert's source
// alive to the divide (#1986).
+ (void)findFixedPointConvertsForCtx:(XTArm64FnCtx *)ctx {
    ctx.fixedCvts = [NSMutableDictionary dictionary];
    XTIRFunction *fn = ctx.fn;
    NSCountedSet<NSNumber *> *uses = [NSCountedSet set];
    NSMutableDictionary<NSNumber *, XTIRInsn *> *defOf = [NSMutableDictionary dictionary];
    for (XTIRBlock *bb in fn.blocks) {
        NSMutableArray<XTIRInsn *> *all = [NSMutableArray array];
        [all addObjectsFromArray:bb.phiNodes];
        [all addObjectsFromArray:bb.instructions];
        if (bb.terminator) [all addObject:bb.terminator];
        for (XTIRInsn *insn in all) {
            if (insn.result) defOf[@(insn.result.valueId)] = insn;
            for (XTIROperand *o in insn.operands)
                if (o.kind == XTIROperandKindUse) [uses addObject:@(o.valueId)];
        }
    }
    for (XTIRBlock *bb in fn.blocks) {
        for (XTIRInsn *insn in bb.instructions) {
            if (insn.opcode != XTIROpFDiv || !insn.result || insn.operands.count < 2) continue;
            XTIROperand *o0 = insn.operands[0], *o1 = insn.operands[1];
            if (o0.kind != XTIROperandKindUse || o1.kind != XTIROperandKindUse) continue;
            if ([uses countForObject:@(o0.valueId)] != 1) continue;   // convert single-use
            XTIRInsn *cvt = defOf[@(o0.valueId)];
            if (!cvt || (cvt.opcode != XTIROpSIToFp && cvt.opcode != XTIROpUIToFp)) continue;
            if (cvt.operands.count < 1 || cvt.operands[0].kind != XTIROperandKindUse) continue;
            int fbits = [self pow2FbitsOfConst:defOf[@(o1.valueId)]];
            if (fbits < 1) continue;
            int maxb = (insn.result.type.kind == XTIRTypeKindF64) ? 64 : 32;
            if (fbits > maxb) continue;
            ctx.fixedCvts[@(insn.result.valueId)] = cvt;
        }
    }
}

// Recognise op chains the backend can emit as a single fused instruction:
//   • `FDiv(SIToFp(x), 2^k)`  → `scvtf Sd, Wn, #k`  (fixed-point convert; the
//     int→float convert and the power-of-two divide collapse, bit-exact when
//     the quotient can't underflow — k≤31/63 here). Removes the fdiv and the
//     2^k constant.
// Only fuses when the consumed intermediates have a single use.
+ (void)computeFusionsForCtx:(XTArm64FnCtx *)ctx {
    ctx.fusedAway = [NSMutableSet set];
    // The And of a fused short-circuit && is not materialised either. The
    // decision is made in computeAddrFoldForCtx, because the liveness pass --
    // which must extend both comparisons' operands to the branch -- runs BEFORE
    // this one; this pass owns fusedAway, so the skip lands here.
    for (NSNumber *av in ctx.fusedAnds) [ctx.fusedAway addObject:av];
    for (NSNumber *ov in ctx.fusedOrs) [ctx.fusedAway addObject:ov];
    ctx.fuseAt = [NSMutableDictionary dictionary];
    XTIRFunction *fn = ctx.fn;

    NSCountedSet<NSNumber *> *uses = [NSCountedSet set];
    NSMutableDictionary<NSNumber *, XTIRInsn *> *defOf = [NSMutableDictionary dictionary];
    for (XTIRBlock *bb in fn.blocks) {
        NSMutableArray<XTIRInsn *> *all = [NSMutableArray array];
        [all addObjectsFromArray:bb.phiNodes];
        [all addObjectsFromArray:bb.instructions];
        if (bb.terminator) [all addObject:bb.terminator];
        for (XTIRInsn *insn in all) {
            if (insn.result) defOf[@(insn.result.valueId)] = insn;
            for (XTIROperand *o in insn.operands)
                if (o.kind == XTIROperandKindUse) [uses addObject:@(o.valueId)];
        }
    }

    // The divisor `scvtf #k` doesn't read — only the convert is consumed, so a
    // multi-use 2^k divisor (e.g. one const-hoisted across the loop) is fine.
    // Track how many of each divisor's uses fuse, to drop it only when dead.
    // Which divides fuse was decided before liveness (fixedCvts).
    NSCountedSet<NSNumber *> *divFused = [NSCountedSet set];
    for (XTIRBlock *bb in fn.blocks) {
        for (XTIRInsn *insn in bb.instructions) {
            if (insn.opcode != XTIROpFDiv || !insn.result) continue;
            XTIRInsn *cvt = ctx.fixedCvts[@(insn.result.valueId)];
            if (!cvt) continue;
            XTIROperand *o0 = insn.operands[0], *o1 = insn.operands[1];
            int fbits = [self pow2FbitsOfConst:defOf[@(o1.valueId)]];
            ctx.fuseAt[@(insn.result.valueId)] = @{
                @"kind": @"scvtf",
                @"src": cvt.operands[0],
                @"signed": @(cvt.opcode == XTIROpSIToFp),
                @"fbits": @(fbits),
            };
            [ctx.fusedAway addObject:@(o0.valueId)];   // the standalone convert
            [divFused addObject:@(o1.valueId)];
        }
    }
    // A divisor whose every use was fused away is now dead — skip emitting it.
    for (NSNumber *cid in divFused)
        if ([divFused countForObject:cid] == [uses countForObject:cid])
            [ctx.fusedAway addObject:cid];

    // ── Fused multiply-add: FAdd/FSub with a single-use FMul operand ──
    // a*b+c → fmadd, c-a*b → fmsub, a*b-c → fnmsub. One IEEE rounding instead
    // of two, so only where the IR marks the add `contract` (fp-contract: code
    // under :goal(speed), and C built with -ffp-contract=fast), as on x86-64:
    // code whose goal is accuracy rounds each operation on its own, on every
    // CPU and GPU (owner, 2026-11-07).
    NSCountedSet<NSNumber *> *sharedFused = [NSCountedSet set];
    NSMutableArray<NSNumber *> *sharedMuls = [NSMutableArray array];
    for (XTIRBlock *bb in fn.blocks) {
        XTIRInsn *prevInsn = nil;   // the instruction immediately before `insn`
        for (XTIRInsn *insn in bb.instructions) {
            if ((insn.opcode != XTIROpFAdd && insn.opcode != XTIROpFSub)
                || !insn.result || insn.operands.count < 2 || insn.predicate != XTIRFpContract) { prevInsn = insn; continue; }
            XTIROperand *o0 = insn.operands[0], *o1 = insn.operands[1];
            // The fused FMul must be the instruction IMMEDIATELY before the
            // FAdd/FSub. Register allocation runs BEFORE fusion and ends the
            // multiply operands' live ranges at the (soon-elided) FMul, so it
            // can hand their registers to a value computed between the FMul and
            // the add — and the fused `fmadd`, reaching back for those
            // operands, then reads clobbered registers. That is exactly what
            // broke a sum of two products, `a*a + b*b` (c2xc bug 34): the FAR
            // product was fused while the NEAR product's loads reused its
            // operand registers. Requiring adjacency keeps the fused operands
            // live (nothing runs between) and leaves the addend — the add's
            // other operand, whose liveness already reaches the add — as the
            // NON-adjacent product, emitted normally. A non-adjacent multiply
            // is left un-fused (a separate fmul+fadd, correct if less tight).
            XTIRInsn *localPrev = prevInsn;
            XTIRInsn *(^mulOf)(XTIROperand *) = ^XTIRInsn *(XTIROperand *o) {
                if (o.kind != XTIROperandKindUse) return nil;
                if ([uses countForObject:@(o.valueId)] != 1) return nil;
                if ([ctx.fusedAway containsObject:@(o.valueId)]) return nil;
                XTIRInsn *d = defOf[@(o.valueId)];
                if (!(d && d.opcode == XTIROpFMul && d.operands.count >= 2)) return nil;
                return (d == localPrev) ? d : nil;   // adjacency (bug 34)
            };
            XTIRInsn *mul = nil; XTIROperand *addend = nil; NSString *mnem = nil;
            if (insn.opcode == XTIROpFAdd) {
                if ((mul = mulOf(o0))) { addend = o1; mnem = @"fmadd"; }
                else if ((mul = mulOf(o1))) { addend = o0; mnem = @"fmadd"; }
            } else {                                    // FSub(o0, o1)
                if ((mul = mulOf(o1))) { addend = o0; mnem = @"fmsub"; }      // c - a*b
                else if ((mul = mulOf(o0))) { addend = o1; mnem = @"fnmsub"; } // a*b - c
            }
            // A product with other uses (x*x read by two sums, as mandelbrot's
            // x*x + y*y and x*x - y*y) fuses too when its operands are still in
            // their homes at the add: an operand's interval reaching the add's
            // read position means nothing else took its register or slot in
            // between (bug 34 was a fused read past that point). This is the
            // contraction clang's llvm.fmuladd asks for; the product stays for
            // its other uses, and goes once every use is fused.
            BOOL shared = NO;
            if (!mul && ctx.fuseEnd && ctx.fuseLinStart[@(insn.result.valueId)]) {
                NSInteger rp = ctx.fuseLinStart[@(insn.result.valueId)].integerValue - 1;
                XTIRInsn *(^sharedOf)(XTIROperand *) = ^XTIRInsn *(XTIROperand *o) {
                    if (o.kind != XTIROperandKindUse) return nil;
                    if ([uses countForObject:@(o.valueId)] < 2) return nil;
                    if ([ctx.fusedAway containsObject:@(o.valueId)]) return nil;
                    XTIRInsn *d = defOf[@(o.valueId)];
                    if (!(d && d.opcode == XTIROpFMul && d.operands.count >= 2)) return nil;
                    for (NSUInteger k = 0; k < 2; k++) {
                        XTIROperand *m = d.operands[k];
                        if (m.kind != XTIROperandKindUse) continue;
                        NSNumber *e = ctx.fuseEnd[@(m.valueId)];
                        if (!e || e.integerValue < rp) return nil;
                        // A phi whose register its back-edge value was coalesced
                        // onto holds that value from its definition on, whatever
                        // the phi's interval says: not safe to read late.
                        XTIRInsn *md = defOf[@(m.valueId)];
                        NSString *mh = ctx.homeReg[@(m.valueId)];
                        if (md && md.opcode == XTIROpPhi && mh) {
                            for (NSNumber *hk in ctx.homeReg)
                                if (hk.unsignedLongLongValue != m.valueId && [ctx.homeReg[hk] isEqualToString:mh])
                                    return nil;
                        }
                    }
                    return d;
                };
                // The LEFT product first, as C contraction pairs them (clang's
                // fmuladd(x, x, y*y) for x*x + y*y): in mandelbrot that keeps
                // y*y apart, off x's chain, and is 8 cycles an iteration where
                // fusing y*y was 10.
                if (insn.opcode == XTIROpFAdd) {
                    if ((mul = sharedOf(o0))) { addend = o1; mnem = @"fmadd"; }
                    else if ((mul = sharedOf(o1))) { addend = o0; mnem = @"fmadd"; }
                } else {
                    if ((mul = sharedOf(o0))) { addend = o1; mnem = @"fnmsub"; }
                    else if ((mul = sharedOf(o1))) { addend = o0; mnem = @"fmsub"; }
                }
                shared = mul != nil;
            }
            if (!mul) { prevInsn = insn; continue; }
            ctx.fuseAt[@(insn.result.valueId)] = @{
                @"kind": @"fma", @"mnem": mnem,
                @"a": mul.operands[0], @"b": mul.operands[1], @"c": addend,
            };
            if (shared) {
                if (![sharedFused countForObject:@(mul.result.valueId)])
                    [sharedMuls addObject:@(mul.result.valueId)];
                [sharedFused addObject:@(mul.result.valueId)];
            } else
                [ctx.fusedAway addObject:@(mul.result.valueId)];
            prevInsn = insn;
        }
    }
    for (NSNumber *mv in sharedMuls)
        if ([sharedFused countForObject:mv] == [uses countForObject:mv])
            [ctx.fusedAway addObject:mv];

    // ── Integer multiply-add: Add/Sub with a single-use Mul operand ──
    // a*b+c → madd, c-a*b → msub. Exact (integer arithmetic wraps the same
    // either way), and it takes the multiply off its own instruction: a dot
    // product such as matrix_mul's inner loop is one madd per element. The Mul
    // must be IMMEDIATELY before the Add/Sub, for the reason the FMA fusion
    // above documents. 32- and 64-bit only: a narrow result is canonicalised
    // after the op, and the fused form would have to do that too.
    for (XTIRBlock *bb in fn.blocks) {
        XTIRInsn *prevInsn = nil;
        for (XTIRInsn *insn in bb.instructions) {
            XTIRInsn *localPrev = prevInsn;
            prevInsn = insn;
            if ((insn.opcode != XTIROpAdd && insn.opcode != XTIROpSub)
                || !insn.result || insn.operands.count < 2) continue;
            XTIRType *ty = insn.result.type;
            if (!ty || !XTIRTypeKindIsInteger(ty.kind) || (ty.byteWidth != 4 && ty.byteWidth != 8)) continue;
            if (ctx.fuseAt[@(insn.result.valueId)]) continue;
            XTIROperand *o0 = insn.operands[0], *o1 = insn.operands[1];
            XTIRInsn *(^mulOf)(XTIROperand *) = ^XTIRInsn *(XTIROperand *o) {
                if (o.kind != XTIROperandKindUse) return nil;
                if ([uses countForObject:@(o.valueId)] != 1) return nil;
                if ([ctx.fusedAway containsObject:@(o.valueId)]) return nil;
                XTIRInsn *d = defOf[@(o.valueId)];
                if (!(d && d.opcode == XTIROpMul && d.operands.count >= 2 && d.result)) return nil;
                if (d.result.type.byteWidth != ty.byteWidth) return nil;
                return (d == localPrev) ? d : nil;
            };
            XTIRInsn *mul = nil; XTIROperand *addend = nil; NSString *mnem = nil;
            if (insn.opcode == XTIROpAdd) {
                if ((mul = mulOf(o0))) { addend = o1; mnem = @"madd"; }
                else if ((mul = mulOf(o1))) { addend = o0; mnem = @"madd"; }
            } else if ((mul = mulOf(o1))) { addend = o0; mnem = @"msub"; }   // c - a*b
            if (!mul) continue;
            ctx.fuseAt[@(insn.result.valueId)] = @{
                @"kind": @"ima", @"mnem": mnem,
                @"a": mul.operands[0], @"b": mul.operands[1], @"c": addend,
            };
            [ctx.fusedAway addObject:@(mul.result.valueId)];
        }
    }

    // ── Vector multiply-accumulate: VAdd/VSub with a single-use VMul ──
    // acc + a*b → mla (integer lanes) or fmla (f32/f64 lanes), c - a*b → fmls,
    // a*b - c → fmls then fneg (exact). The VMul must be IMMEDIATELY before the
    // add, for the FMA fusion's reason. Float lanes fuse as scalar code does
    // (one rounding), so a loop's answer does not depend on whether it was
    // vectorised (owner, 2026-10-29). A dot product vectorised across its
    // outer loop is one mla per step.
    for (XTIRBlock *bb in fn.blocks) {
        XTIRInsn *prevInsn = nil;
        for (XTIRInsn *insn in bb.instructions) {
            XTIRInsn *localPrev = prevInsn;
            prevInsn = insn;
            if ((insn.opcode != XTIROpVAdd && insn.opcode != XTIROpVSub) || !insn.result || insn.operands.count < 2) continue;
            XTIRType *lane = insn.result.type.pointeeType;
            BOOL flt = lane && (lane.kind == XTIRTypeKindF32 || lane.kind == XTIRTypeKindF64);
            if (!lane || !(flt || XTIRTypeKindIsInteger(lane.kind))) continue;
            if (insn.opcode == XTIROpVSub && !flt) continue;
            // Float lanes fuse only where the add is marked `contract`, as
            // scalar code; integer lanes are exact either way.
            if (flt && insn.predicate != XTIRFpContract) continue;
            if (ctx.fuseAt[@(insn.result.valueId)]) continue;
            XTIROperand *o0 = insn.operands[0], *o1 = insn.operands[1];
            if (o0.kind != XTIROperandKindUse || o1.kind != XTIROperandKindUse) continue;
            XTIRInsn *(^vmulOf)(XTIROperand *) = ^XTIRInsn *(XTIROperand *o) {
                if ([uses countForObject:@(o.valueId)] != 1) return nil;
                if ([ctx.fusedAway containsObject:@(o.valueId)]) return nil;
                XTIRInsn *d = defOf[@(o.valueId)];
                if (!(d && d.opcode == XTIROpVMul && d.operands.count >= 2 && d.result &&
                      d.operands[0].kind == XTIROperandKindUse && d.operands[1].kind == XTIROperandKindUse)) return nil;
                return (d == localPrev) ? d : nil;
            };
            XTIRInsn *mul = nil; XTIROperand *addend = nil;
            NSString *mnem = flt ? @"fmla" : @"mla", *neg = @"";
            if ((mul = vmulOf(o1))) { addend = o0; if (insn.opcode == XTIROpVSub) mnem = @"fmls"; }
            else if ((mul = vmulOf(o0))) { addend = o1; if (insn.opcode == XTIROpVSub) { mnem = @"fmls"; neg = @"fneg"; } }
            if (!mul) continue;
            ctx.fuseAt[@(insn.result.valueId)] = @{
                @"kind": @"vmla", @"a": mul.operands[0], @"b": mul.operands[1], @"c": addend,
                @"mnem": mnem, @"neg": neg,
            };
            [ctx.fusedAway addObject:@(mul.result.valueId)];
        }
    }

    // ── Shifted register operand: `orr Rd, Rn, Rm, lsr #k` ──
    // arm64 lets a data-processing instruction shift its SECOND source for
    // free, so a constant shift feeding one of these never needs to exist. It
    // is not only the shift that goes: in bit_ops the two shift results were
    // both live at the `orr`, the pool was exhausted, and each one round-tripped
    // through a frame slot — a store and a reload apiece. Folding one of them
    // removes five instructions from a nine-instruction body, because the
    // pressure that forced the spill goes with it.
    //
    // The shift must be the instruction IMMEDIATELY BEFORE its consumer, for
    // the reason the FMA fusion above documents: allocation runs BEFORE fusion,
    // so it may hand the shift's source register to anything computed in
    // between, and the fused form reaches back for that source.
    //
    // Only the second operand can carry the shift, and only at 32 or 64 bits:
    // narrow values live sign-extended in their registers, and the shift would
    // then act on the extension rather than the value (the trap the LShr paths
    // below spell out).
    for (XTIRBlock *bb in fn.blocks) {
        XTIRInsn *prev = nil;
        for (XTIRInsn *insn in bb.instructions) {
            NSString *mn = nil;
            switch (insn.opcode) {
                case XTIROpAdd: mn = @"add"; break;
                case XTIROpSub: mn = @"sub"; break;
                case XTIROpAnd: mn = @"and"; break;
                case XTIROpOr:  mn = @"orr"; break;
                case XTIROpXor: mn = @"eor"; break;
                default: break;
            }
            if (!mn || !insn.result || insn.operands.count < 2 ||
                !insn.result.type || insn.result.type.byteWidth < 4) { prev = insn; continue; }
            XTIROperand *o1 = insn.operands[1];
            if (o1.kind != XTIROperandKindUse || !prev || !prev.result ||
                prev.result.valueId != o1.valueId ||
                [uses countForObject:@(o1.valueId)] != 1) { prev = insn; continue; }
            NSString *sh = prev.opcode == XTIROpShl  ? @"lsl"
                         : prev.opcode == XTIROpLShr ? @"lsr"
                         : prev.opcode == XTIROpAShr ? @"asr" : nil;
            if (!sh || prev.operands.count < 2 ||
                prev.operands[0].kind != XTIROperandKindUse ||
                !prev.result.type || prev.result.type.byteWidth != insn.result.type.byteWidth) {
                prev = insn; continue;
            }
            // A LOGICAL right shift of a SIGNED value needs the zero-extension
            // dance below; keep those out of the fold entirely.
            if (prev.opcode == XTIROpLShr && XTIRTypeKindIsSigned(prev.result.type.kind)) {
                prev = insn; continue;
            }
            int64_t k = -1;
            if (prev.operands[1].kind == XTIROperandKindImmI)
                k = prev.operands[1].intValue;
            else if (prev.operands[1].kind == XTIROperandKindUse) {
                XTIRInsn *kd = defOf[@(prev.operands[1].valueId)];
                if (kd && kd.opcode == XTIROpConst && kd.operands.count >= 1 &&
                    kd.operands[0].kind == XTIROperandKindImmI)
                    k = kd.operands[0].intValue;
            }
            NSUInteger dw = insn.result.type.byteWidth == 8 ? 64 : 32;
            if (k < 0 || k >= (int64_t)dw) { prev = insn; continue; }
            ctx.fuseAt[@(insn.result.valueId)] = @{
                @"kind": @"shiftop", @"mnem": mn,
                @"a": insn.operands[0], @"src": prev.operands[0],
                @"sh": sh, @"amt": @(k),
            };
            [ctx.fusedAway addObject:@(prev.result.valueId)];
            prev = insn;
        }
    }

}

// The element stride for an ElementAddr (arm64-native: 8-byte host pointers,
// arm64FieldOffset-based aggregate sizes). Shared by the standalone emit and
// the address-mode fold.
+ (uint32_t)arm64ElemSizeForElementAddr:(XTIRInsn *)a ctx:(XTArm64FnCtx *)ctx {
    uint32_t elemSize = 1;
    XTIROperand *baseOp = a.operands[0];
    if (baseOp.kind == XTIROperandKindUse) {
        XTIRValue *bv = [ctx.fn valueForId:baseOp.valueId];
        XTIRType *pte = bv.type.pointeeType;
        if (pte) {
            if (pte.kind == XTIRTypeKindAgg && pte.layout)
                elemSize = (uint32_t)[self arm64AggSize:pte.layout];
            else if (pte.kind == XTIRTypeKindPtr)
                elemSize = 8;               // arm64 host pointer
            else
                elemSize = pte.byteWidth ?: 1;
        }
    }
    return elemSize;
}

// The byte offset of a FieldAddr's field (arm64-native widths). Shared by the
// standalone emit and the address-mode fold.
+ (uint32_t)arm64FieldByteOffsetForFieldAddr:(XTIRInsn *)a ctx:(XTArm64FnCtx *)ctx {
    uint32_t byteOffset = 0;
    XTIROperand *baseOp = a.operands[0];
    if (baseOp.kind == XTIROperandKindUse) {
        XTIRValue *bv = [ctx.fn valueForId:baseOp.valueId];
        XTIRType *pte = bv.type.pointeeType;
        if (pte && pte.kind == XTIRTypeKindAgg && pte.layout) {
            NSUInteger idx = (NSUInteger)a.operands[1].intValue;
            byteOffset = (uint32_t)[self arm64FieldOffset:pte.layout index:idx];
        }
    }
    return byteOffset;
}

// Address-mode folding. A scalar Load/Store whose pointer is a *single-use*
// FieldAddr/ElementAddr can address that op's base+offset/index directly via
// arm64's `[base, #off]` / `[base, idx, lsl #s]` forms — saving the separate
// address-computation op and the x16 staging move. `foldedAddr` records the
// addr ops to skip emitting; `foldInfo` maps the consuming Load/Store's pointer
// value-id to the addr insn it should inline. Aggregate loads/stores keep their
// multi-chunk x16 path (the fold is for the scalar ldr/str only).
+ (void)computeAddrFoldForCtx:(XTArm64FnCtx *)ctx {
    ctx.foldedAddr = [NSMutableSet set];
    ctx.foldInfo = [NSMutableDictionary dictionary];
    XTIRFunction *fn = ctx.fn;

    NSCountedSet<NSNumber *> *uses = [NSCountedSet set];
    NSMutableDictionary<NSNumber *, XTIRInsn *> *defOf = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber *, NSNumber *> *defSeq = [NSMutableDictionary dictionary];
    for (XTIRBlock *bb in fn.blocks) {
        NSMutableArray<XTIRInsn *> *all = [NSMutableArray array];
        [all addObjectsFromArray:bb.phiNodes];
        [all addObjectsFromArray:bb.instructions];
        if (bb.terminator) [all addObject:bb.terminator];
        for (XTIRInsn *insn in all) {
            if (insn.result) {
                defOf[@(insn.result.valueId)] = insn;
                defSeq[@(insn.result.valueId)] = @(defSeq.count + 1);
            }
            for (XTIROperand *o in insn.operands)
                if (o.kind == XTIROperandKindUse) [uses addObject:@(o.valueId)];
        }
    }
    ctx.defOf = defOf;
    ctx.defSeq = defSeq;
    ctx.useCount = uses;

    // A single-use ICmp feeding its own block's CondBranch fuses into the branch.
    ctx.fusedCmps = [NSMutableSet set];
    // A short-circuit `&&` fuses as well. If-conversion turns `if (a && b)` into
    // `And(c1, c2)` — which is the shape of every `while (i < n && a[i] != x)`,
    // mandelbrot's escape header included — and the And is then materialised
    // with `and`/`uxtb` and tested with `cmp #0` on top of both comparisons'
    // own `cset`s. Decided HERE, not at the branch: emission runs in program
    // order, so the And and both `cset`s are already out by the time the branch
    // is reached, and marking them there leaves the whole chain in place beside
    // the fused branches.
    ctx.fusedAnds = [NSMutableDictionary dictionary];
    ctx.fusedOrs = [NSMutableDictionary dictionary];
    for (XTIRBlock *bb in fn.blocks) {
        XTIRInsn *t = bb.terminator;
        if (!t || t.opcode != XTIROpCondBranch || t.operands.count < 3) continue;
        if (t.operands[0].kind != XTIROperandKindUse) continue;
        NSNumber *av = @(t.operands[0].valueId);
        XTIRInsn *an = defOf[av];
        BOOL isOr = (an != nil) && an.opcode == XTIROpOr;
        if (!an || (an.opcode != XTIROpAnd && !isOr) || !an.result) continue;
        if ([ctx.fn valueForId:an.result.valueId].type.kind != XTIRTypeKindBool) continue;
        if (![bb.instructions containsObject:an]) continue;
        if ([uses countForObject:av] != 1) continue;
        if (an.operands.count < 2) continue;
        NSMutableArray<XTIRInsn *> *both = [NSMutableArray array];
        for (XTIROperand *o in an.operands) {
            if (o.kind != XTIROperandKindUse) { [both removeAllObjects]; break; }
            XTIRInsn *d = defOf[@(o.valueId)];
            if (!d || (d.opcode != XTIROpICmp && d.opcode != XTIROpFCmp) || !d.result ||
                ![bb.instructions containsObject:d] ||
                [uses countForObject:@(o.valueId)] != 1) { [both removeAllObjects]; break; }
            [both addObject:d];
        }
        if (both.count != 2) continue;
        if (isOr) ctx.fusedOrs[av] = both; else ctx.fusedAnds[av] = both;
        for (XTIRInsn *d in both) [ctx.fusedCmps addObject:@(d.result.valueId)];
        [ctx.fusedAway addObject:@(an.result.valueId)];
    }
    // A comparison whose readers are ALL the condition operand of a CondBranch
    // or a Select in its own block is never materialised: each reader emits the
    // `cmp`/`fcmp` itself and consumes the flags. Every other Bool is built 0/1
    // by `cset` and re-tested with `cmp reg,#0` — three instructions per select
    // and per branch spent re-deriving flags the comparison already set, and in
    // perlin's inner body one `t < 0.5` feeds TWO selects, so requiring a single
    // reader left half of them paying it.
    for (XTIRBlock *bb in fn.blocks) {
        NSMutableArray<NSNumber *> *conds = [NSMutableArray array];
        XTIRInsn *t = bb.terminator;
        if (t && t.opcode == XTIROpCondBranch && t.operands.count >= 1 &&
            t.operands[0].kind == XTIROperandKindUse)
            [conds addObject:@(t.operands[0].valueId)];
        for (XTIRInsn *ins in bb.instructions) {
            if (ins.opcode != XTIROpSelect || ins.operands.count < 1) continue;
            if (ins.operands[0].kind != XTIROperandKindUse) continue;
            [conds addObject:@(ins.operands[0].valueId)];
        }
        for (NSNumber *cv in conds) {
            XTIRInsn *cmp = defOf[cv];
            if (!cmp || (cmp.opcode != XTIROpICmp && cmp.opcode != XTIROpFCmp) || !cmp.result) continue;
            if (![bb.instructions containsObject:cmp]) continue;
            // Every reference to it in this block must be one of those select
            // conditions, and there must be no reference anywhere else. A
            // branch's condition is the terminator, so a comparison read by a
            // branch lands on zero in-block references and one total use.
            NSUInteger inBlock = 0; BOOL allConds = YES;
            for (XTIRInsn *ins in bb.instructions) {
                for (NSUInteger k = 0; k < ins.operands.count; k++) {
                    if (ins.operands[k].kind != XTIROperandKindUse) continue;
                    if (ins.operands[k].valueId != cv.unsignedIntValue) continue;
                    if (!((k == 0) && ins.opcode == XTIROpSelect)) allConds = NO;
                    inBlock++;
                }
            }
            NSUInteger all = [uses countForObject:cv];
            if (allConds && all == inBlock && inBlock > 0)
                [ctx.fusedCmps addObject:cv];               // selects only
            else if (all == 1 && inBlock == 0)
                [ctx.fusedCmps addObject:cv];               // the terminator's
            // A terminator's FCmp takes its own path in the CondBranch: no zero
            // test, and its inverse by condition code (invertCond), not by
            // negating the predicate. An FCmp fuses into a SELECT, where the flags are read
            // directly and none of it applies.
        }
    }
    // A branch on one bit, `(x & 2^k) == 0` or `!= 0`, is tbz/tbnz on x (the
    // port's computeAddrFold explains).
    ctx.bitTests = [NSMutableDictionary dictionary];
    ctx.btAnds = [NSMutableSet set];
    for (XTIRBlock *bb in fn.blocks) {
        XTIRInsn *bt = bb.terminator;
        if (!bt || bt.opcode != XTIROpCondBranch || bt.operands.count < 3) continue;
        XTIROperand *bc = bt.operands[0];
        if (bc.kind != XTIROperandKindUse) continue;
        if (![ctx.fusedCmps containsObject:@(bc.valueId)]) continue;
        XTIRInsn *cmp = defOf[@(bc.valueId)];
        if (!cmp || cmp.opcode != XTIROpICmp) continue;
        if (cmp.predicate != XTIRICmpEQ && cmp.predicate != XTIRICmpNE) continue;
        XTIROperand *zv = icmpZeroTestValue(cmp, ctx);
        if (!zv || zv.kind != XTIROperandKindUse) continue;
        if ([uses countForObject:@(zv.valueId)] != 1) continue;
        XTIRInsn *an = defOf[@(zv.valueId)];
        if (!an || an.opcode != XTIROpAnd || an.operands.count != 2 || !an.result) continue;
        if (![bb.instructions containsObject:an]) continue;
        NSUInteger w = bitTestWidth(an.result.type);
        if (w == 0) continue;
        NSInteger k = -1; XTIROperand *x = nil;
        for (NSUInteger q = 0; q < 2; q++) {
            NSInteger kk = powerOfTwoBit(an.operands[q], ctx);
            if (kk >= 0 && k < 0) { k = kk; x = an.operands[1 - q]; }
        }
        if (k < 0 || (NSUInteger)k >= w || !x || x.kind != XTIROperandKindUse) continue;
        XTIRType *xt = [fn valueForId:x.valueId].type;
        if (xt && XTIRTypeKindIsFloating(xt.kind)) continue;
        ctx.bitTests[@(bc.valueId)] = an;
        [ctx.btAnds addObject:@(an.result.valueId)];
    }

    for (XTIRBlock *bb in fn.blocks) {
        for (XTIRInsn *insn in bb.instructions) {
            BOOL isLoad  = (insn.opcode == XTIROpLoad  || insn.opcode == XTIROpLoadVolatile);
            BOOL isStore = (insn.opcode == XTIROpStore || insn.opcode == XTIROpStoreVolatile);
            // Lever 2: a Store whose value is a single-use integer `Const #0`
            // stores the zero register directly — elide the const's
            // mov/extend/spill. (Multi-use zero consts still store xzr/wzr below
            // but keep their def for the other users.)
            if (isStore && insn.operands.count >= 3 &&
                insn.operands[1].kind == XTIROperandKindUse) {
                NSNumber *vid = @(insn.operands[1].valueId);
                XTIRInsn *d = defOf[vid];
                if ([self isIntZeroConst:d] && [uses countForObject:vid] == 1)
                    [ctx.foldedAddr addObject:vid];
            }
            // Vector load/store (128-bit q) whose address is ElementAddr(base,
            // CONSTANT index) — a pointer-IV unrolled copy's `p + k·vw`. Fold the
            // constant element offset into the `ldr/str q, [base, #imm]` immediate
            // (scaled-imm range: multiple of 16, ≤ 65520).
            if (insn.opcode == XTIROpVLoad || insn.opcode == XTIROpVStore) {
                XTIROperand *vptr = insn.operands[0];
                if (vptr.kind != XTIROperandKindUse || [uses countForObject:@(vptr.valueId)] != 1) continue;
                XTIRInsn *ea = defOf[@(vptr.valueId)];
                if (!ea || ea.opcode != XTIROpElementAddr || ea.operands.count < 2) continue;
                int64_t k;
                if (![self constIndexForElementAddr:ea ctx:ctx value:&k]) continue;
                uint32_t scale = [self arm64ElemSizeForElementAddr:ea ctx:ctx];
                int64_t off = k * (int64_t)scale;
                // A half vector (a 16-bit float map's, P1) is a d register.
                int64_t accV = [self vecAccessBytes:insn ctx:ctx];
                if (off < 0 || off % accV != 0 || off > 4095 * accV) continue;
                ctx.foldInfo[@(vptr.valueId)] = ea;
                [ctx.foldedAddr addObject:@(ea.result.valueId)];
                continue;
            }
            if (!isLoad && !isStore) continue;
            if (isLoad  && (insn.operands.count < 2 || !insn.result)) continue;
            if (isStore && insn.operands.count < 3) continue;
            // Transfer type drives the scalar/aggregate split and (for the
            // FieldAddr immediate) the scale/alignment range.
            XTIRType *xferTy = nil;
            if (isLoad) {
                xferTy = insn.result.type;
            } else {
                XTIROperand *vop = insn.operands[1];
                xferTy = (vop.kind == XTIROperandKindUse)
                    ? [ctx.fn valueForId:vop.valueId].type : vop.type;
            }
            if (xferTy && xferTy.kind == XTIRTypeKindAgg) continue;   // multi-chunk path
            XTIROperand *ptr = insn.operands[0];
            if (ptr.kind != XTIROperandKindUse) continue;
            if ([uses countForObject:@(ptr.valueId)] != 1) continue;  // addr single-use
            XTIRInsn *a = defOf[@(ptr.valueId)];
            if (!a || !a.result || a.operands.count < 2) continue;
            uint32_t w = 1;
            if (xferTy) {
                if (xferTy.kind == XTIRTypeKindPtr || xferTy.byteWidth >= 8) w = 8;
                else if (xferTy.byteWidth >= 4) w = 4;
                else if (xferTy.byteWidth == 2) w = 2;
                else w = 1;
            }
            if (a.opcode == XTIROpElementAddr) {
                uint32_t elemSize = [self arm64ElemSizeForElementAddr:a ctx:ctx];
                // Register-offset addressing needs a pow2 element ≤ 8 whose
                // lsl-shift equals the transfer-size log2 (the array case:
                // elemSize == access width).
                if (elemSize == 0 || (elemSize & (elemSize - 1)) != 0) continue;
                if (elemSize > 8 || elemSize != w) continue;
                ctx.foldInfo[@(ptr.valueId)] = a;
                [ctx.foldedAddr addObject:@(a.result.valueId)];
            } else if (a.opcode == XTIROpFieldAddr) {
                uint32_t off = [self arm64FieldByteOffsetForFieldAddr:a ctx:ctx];
                // Scaled unsigned-immediate range: off must be a multiple of
                // the access width and fit the 12-bit scaled field.
                if (w == 0 || off % w != 0 || off / w > 4095) continue;
                ctx.foldInfo[@(ptr.valueId)] = a;
                [ctx.foldedAddr addObject:@(a.result.valueId)];
            }
        }
    }
}

// Materialise a foldable Load/Store's base (and, for ElementAddr, its index)
// and return the fused arm64 addressing operand. Base lands in x16 (or its home);
// the ElementAddr index is zero-extended into x17. Callers must keep x16/x17 off
// the value/dest register when folding an ElementAddr.
// A value's compile-time constant through the ZExt/SExt/Trunc the lowering
// wraps a narrowed literal in, each conversion APPLIED at its result type
// (#308): `(i32)(i8)300` is 44, where returning the Const's 300 made the
// magic-number division divide by the wrong constant at -O0/-O1. As the
// port's constThrough.
static int64_t xtFitConst(int64_t v, XTIRType* t, BOOL sgn)
    {
    uint32_t b = (t && XTIRTypeKindIsInteger(t.kind)) || (t && t.kind == XTIRTypeKindBool) ? t.byteWidth : 8;
    if (b == 0 || b >= 8)
        return v;
    unsigned sh = 64 - b * 8;
    if (sgn)
        return (int64_t)((uint64_t)v << sh) >> sh;
    return (int64_t)(((uint64_t)v << sh) >> sh);
    }

static BOOL xtConstThrough(XTIRValueId v, XTIRInsn* (^defOf)(XTIRValueId), int depth,
                           int64_t* out, XTIRType** outTy)
    {
    if (depth >= 8)
        return NO;
    XTIRInsn* d = defOf(v);
    if (!d || d.operands.count < 1 || !d.result)
        return NO;
    XTIROperand* a0 = d.operands[0];
    XTIRType* rt = d.result.type;
    BOOL rs = rt && XTIRTypeKindIsSigned(rt.kind);
    if (d.opcode == XTIROpConst)
        {
        if (a0.kind != XTIROperandKindImmI)
            return NO;
        *out = xtFitConst(a0.intValue, rt, rs);
        *outTy = rt;
        return YES;
        }
    BOOL sx = d.opcode == XTIROpSExt, zx = d.opcode == XTIROpZExt;
    if (!(sx || zx || d.opcode == XTIROpTrunc) || a0.kind != XTIROperandKindUse)
        return NO;
    int64_t s = 0;
    XTIRType* st = nil;
    if (!xtConstThrough(a0.valueId, defOf, depth + 1, &s, &st))
        return NO;
    // An extension reads its source at the source's width: sign bits for
    // SExt, zero bits for ZExt, whatever the source's own signedness.
    if (sx || zx)
        s = xtFitConst(s, st, sx);
    *out = xtFitConst(s, rt, rs);
    *outTy = rt;
    return YES;
    }

// Resolve an ElementAddr's index to a compile-time constant (immI, or a Const
// reached through ZExt/SExt/Trunc — the widened-literal form). Used to fold a
// pointer-IV copy's constant element offset into an immediate addressing mode.
+ (BOOL)constIndexForElementAddr:(XTIRInsn *)ea ctx:(XTArm64FnCtx *)ctx value:(int64_t *)out {
    if (ea.operands.count < 2) return NO;
    XTIROperand *idx = ea.operands[1];
    if (idx.kind == XTIROperandKindImmI) { *out = idx.intValue; return YES; }
    if (idx.kind != XTIROperandKindUse) return NO;
    XTIRType *ct = nil;
    return xtConstThrough(idx.valueId, ^XTIRInsn *(XTIRValueId v) { return ctx.defOf[@(v)]; }, 0, out, &ct);
}

// The bytes a VLoad or VStore moves: 8 for a half vector (a 16-bit float
// map's U16 lanes, P1), else 16.
+ (int64_t)vecAccessBytes:(XTIRInsn *)insn ctx:(XTArm64FnCtx *)ctx {
    XTIRType *t = nil;
    if (insn.opcode == XTIROpVLoad)
        t = insn.result.type;
    else if (insn.opcode == XTIROpVStore && insn.operands.count >= 2 && insn.operands[1].kind == XTIROperandKindUse)
        t = [ctx.fn valueForId:insn.operands[1].valueId].type;
    return t && t.kind == XTIRTypeKindVec && t.byteWidth == 8 ? 8 : 16;
}

+ (NSString *)foldedAddrOperandFor:(XTIRInsn *)insn ctx:(XTArm64FnCtx *)ctx {
    XTIRInsn *a = ctx.foldInfo[@(insn.operands[0].valueId)];
    NSString *base = [self operandReg:a.operands[0] intoScratch:@"x16" ctx:ctx];
    if (a.opcode == XTIROpFieldAddr) {
        uint32_t off = [self arm64FieldByteOffsetForFieldAddr:a ctx:ctx];
        return [NSString stringWithFormat:@"[%@, #%u]", base, (unsigned)off];
    }
    // ElementAddr with a constant index → immediate-offset addressing
    // (the pointer-IV unrolled-copy case: `[p, #k·scale]`), but ONLY when the
    // byte offset fits the access's unsigned scaled-immediate range (multiple of
    // the access width, quotient ≤ 4095). Otherwise fall through to the
    // extended-register form below, which has no such limit.
    int64_t k;
    if ([self constIndexForElementAddr:a ctx:ctx value:&k] && k >= 0) {
        uint32_t scale = [self arm64ElemSizeForElementAddr:a ctx:ctx];
        int64_t off = k * (int64_t)scale;
        // Access width: 16 for a vector q load/store (8 for a d one), else the
        // scalar transfer size.
        uint32_t accW = (uint32_t)[self vecAccessBytes:insn ctx:ctx];
        if (insn.opcode != XTIROpVLoad && insn.opcode != XTIROpVStore) {
            XTIRType *xt = (insn.opcode == XTIROpStore || insn.opcode == XTIROpStoreVolatile)
                ? (insn.operands[1].kind == XTIROperandKindUse ? [ctx.fn valueForId:insn.operands[1].valueId].type : insn.operands[1].type)
                : insn.result.type;
            accW = (xt && ([self irTypeNeedsXReg:xt] || xt.byteWidth >= 8)) ? 8
                 : (xt && xt.byteWidth >= 4) ? 4 : (xt && xt.byteWidth == 2) ? 2 : 1;
        }
        if (off % accW == 0 && off / accW <= 4095)
            return [NSString stringWithFormat:@"[%@, #%lld]", base, (long long)off];
    }
    // ElementAddr: address the index via the extended-register form
    // `[base, Wm, ext #shift]`, which extends the 32-bit index in place — so a
    // homed index is read straight from its register with no `mov w17,…` staging,
    // and an unhomed one loads into w17. A SIGNED index (the negated offset from
    // `@(p - N)`) must SIGN-extend (`sxtw`) — `uxtw` would turn -4 into +0xFFFC
    // and address a wild page (segfault). An unsigned index zero-extends (the
    // no-wrap analysis keeps it ≤ typeMax, so its high 16 bits are zero).
    XTIRValue *idxV = (a.operands[1].kind == XTIROperandKindUse)
        ? [ctx.fn valueForId:a.operands[1].valueId] : nil;
    // A 64-BIT index is already address-width: its home view is an X register,
    // and `uxtw`/`sxtw` are W-index-only forms — `[x, xM, uxtw #3]` is invalid
    // AArch64 (blewit finding #8; the reference assembler rejects it, and the
    // hardware would silently read only Wm). Use the LSL form with the X
    // register instead; extension is meaningless at full width.
    BOOL idx64 = idxV && (idxV.type.kind == XTIRTypeKindI64
                          || idxV.type.kind == XTIRTypeKindU64
                          || idxV.type.kind == XTIRTypeKindPtr);
    NSString *idx = [self operandReg:a.operands[1]
                         intoScratch:idx64 ? @"x17" : @"w17" ctx:ctx];
    NSString *ext = idx64 ? @"lsl"
                  : (idxV && XTIRTypeKindIsSigned(idxV.type.kind)) ? @"sxtw" : @"uxtw";
    uint32_t elemSize = [self arm64ElemSizeForElementAddr:a ctx:ctx];
    unsigned shift = 0;
    for (uint32_t v = elemSize; v > 1; v >>= 1) shift++;
    return [NSString stringWithFormat:@"[%@, %@, %@ #%u]", base, idx, ext, shift];
}

#pragma mark - No-wrap (induction-bound) analysis  — Lever 1

// The unsigned upper bound a value of type `t` can hold once canonicalised, or
// UINT64_MAX for types we don't range-bound (signed ints — a negative value's
// unsigned interpretation is huge — pointers, memory, floats). Only U8/U16/U32
// (and Bool, byte-wide) are bounded; the analysis is purely unsigned.
+ (uint64_t)unsignedTypeMax:(nullable XTIRType *)t {
    if (!t) return UINT64_MAX;
    switch (t.kind) {
        case XTIRTypeKindBool:
        case XTIRTypeKindU8:  return 0xFFULL;
        case XTIRTypeKindU16: return 0xFFFFULL;
        case XTIRTypeKindU32: return 0xFFFFFFFFULL;
        default:              return UINT64_MAX;     // signed / ptr / etc.
    }
}

static uint64_t satAdd64(uint64_t a, uint64_t b) {
    uint64_t s = a + b; return (s < a) ? UINT64_MAX : s;
}
static uint64_t satMul64(uint64_t a, uint64_t b) {
    if (a == 0 || b == 0) return 0;
    uint64_t p = a * b; return (p / a != b) ? UINT64_MAX : p;
}

// Forward range propagation. ubClean(v) = min(typeMax(v), ubRaw(v)) is the value
// v holds AFTER canonicalisation (memoised); ubRaw(v) is its pre-mask arithmetic
// magnitude, derived from the SAFE ops only (Const ≥ 0, Add, Mul, Shl-by-const,
// And, ZExt) plus loop-guard bounds for induction phis — everything else is the
// full type range. Cycles resolve to the type max. Skipping a U8/U16 value's
// mask is sound exactly when ubRaw(v) ≤ typeMax(v): no bit lands above the width,
// so masked == unmasked. Deciding to skip never changes any bound (the skip
// condition is precisely ubRaw ≤ typeMax = ubClean), so the analysis is stable.
+ (uint64_t)ubCleanForValue:(XTIRValueId)vid
                        ctx:(XTArm64FnCtx *)ctx
                 guardBound:(NSDictionary<NSNumber *, NSNumber *> *)guardBound
                       memo:(NSMutableDictionary<NSNumber *, NSNumber *> *)memo
                   visiting:(NSMutableSet<NSNumber *> *)visiting {
    NSNumber *m = memo[@(vid)];
    if (m) return m.unsignedLongLongValue;
    XTIRValue *val = [ctx.fn valueForId:vid];
    uint64_t tmax = [self unsignedTypeMax:val.type];
    if ([visiting containsObject:@(vid)]) return tmax;        // cycle → conservative
    [visiting addObject:@(vid)];
    uint64_t raw = [self ubRawForValue:vid ctx:ctx guardBound:guardBound
                                  memo:memo visiting:visiting tmax:tmax
                             ignoreGuard:NO];
    [visiting removeObject:@(vid)];
    uint64_t r = MIN(tmax, raw);
    memo[@(vid)] = @(r);
    return r;
}

+ (uint64_t)ubRawForValue:(XTIRValueId)vid
                      ctx:(XTArm64FnCtx *)ctx
               guardBound:(NSDictionary<NSNumber *, NSNumber *> *)guardBound
                     memo:(NSMutableDictionary<NSNumber *, NSNumber *> *)memo
                 visiting:(NSMutableSet<NSNumber *> *)visiting
                     tmax:(uint64_t)tmax
              ignoreGuard:(BOOL)ignoreGuard {
    XTIRInsn *d = ctx.defOf[@(vid)];
    // A param / entry-live narrow value is canonicalised on entry, so it is
    // ≤ typeMax — a SOUND bound. (Give-ups for *arithmetic* below must instead
    // return UINT64_MAX: an op that might overflow the width must NOT report a
    // bound ≤ typeMax, or the caller would wrongly drop its mask.)
    if (!d) return tmax;
    // A guard — a loop-header test or an in-loop exit check `v <ult/ule B` —
    // proves v ≤ B at every use it dominates. The populating pass records a
    // bound only when ALL of v's (non-guard) uses are so dominated, so returning
    // it for any consumer here is sound; it also CAPS the recursion, which is
    // what lets a chain of guarded increments (an unrolled `k += prime` whose
    // every step is re-checked `k ≤ bound`) stay bounded instead of compounding
    // the stride N times and tripping the width.
    //
    // BUT this bound holds only at uses DOMINATED by the guard, not at the guard
    // comparison itself. When deciding whether THIS value's own definition may
    // skip its mask, we must not trust its own guard bound: the compare that
    // establishes `v ≤ B` reads v's raw, pre-mask value, so a `v` whose
    // arithmetic overflows the type (e.g. u16*u16 ≈ 4.3e9) would compare wrong
    // if left unmasked. `ignoreGuard` is YES only for that root decision; nested
    // operand bounds still use their guards (sound — they ARE dominated).
    NSNumber *gbTop = guardBound[@(vid)];
    if (!ignoreGuard && gbTop) return gbTop.unsignedLongLongValue;
    uint64_t (^ub)(XTIROperand *) = ^uint64_t(XTIROperand *o) {
        if (o.kind == XTIROperandKindImmI)
            return (o.intValue >= 0) ? (uint64_t)o.intValue : UINT64_MAX;
        if (o.kind == XTIROperandKindUse)
            return [self ubCleanForValue:o.valueId ctx:ctx guardBound:guardBound
                                    memo:memo visiting:visiting];
        return UINT64_MAX;
    };
    switch (d.opcode) {
        case XTIROpConst:
            if (d.operands.count >= 1 && d.operands[0].kind == XTIROperandKindImmI &&
                d.operands[0].intValue >= 0)
                return (uint64_t)d.operands[0].intValue;
            return UINT64_MAX;
        case XTIROpAdd:
            if (d.operands.count >= 2) return satAdd64(ub(d.operands[0]), ub(d.operands[1]));
            return UINT64_MAX;
        case XTIROpMul:
            if (d.operands.count >= 2) return satMul64(ub(d.operands[0]), ub(d.operands[1]));
            return UINT64_MAX;
        case XTIROpShl:
            // Only a *constant* shift amount has a known multiplier; a variable
            // shift can push bits arbitrarily high → unbounded (keep the mask).
            if (d.operands.count >= 2 && d.operands[1].kind == XTIROperandKindImmI &&
                d.operands[1].intValue >= 0 && d.operands[1].intValue < 64)
                return satMul64(ub(d.operands[0]), 1ULL << d.operands[1].intValue);
            return UINT64_MAX;
        case XTIROpAnd:
            if (d.operands.count >= 2) return MIN(ub(d.operands[0]), ub(d.operands[1]));
            return UINT64_MAX;
        case XTIROpZExt:
            if (d.operands.count >= 1) return ub(d.operands[0]);
            return UINT64_MAX;
        case XTIROpPhi: {
            // A phi's inputs are each ≤ their own typeMax, so the phi is ≤ typeMax
            // (a sound bound); a loop guard may tighten it further.
            NSNumber *gb = guardBound[@(vid)];
            return gb ? gb.unsignedLongLongValue : tmax;
        }
        default:
            return UINT64_MAX;  // Sub (unsigned underflow), Or/Xor, calls, loads…
    }
}

// Mark narrow-int (U8/U16) op results whose value provably fits the type width,
// so the backend can drop their uxtb/uxth. The only nontrivial bound is the
// loop-guard one: a header-phi compared `phi <ult/ule> B` on the edge that
// enters the loop body is ≤ B inside the body (SSA-immutable, body dominated by
// the guard), so every in-body use — including the increment add — is bounded.
+ (void)computeNoWrapForCtx:(XTArm64FnCtx *)ctx {
    ctx.noCanon = [NSMutableSet set];
    XTIRFunction *fn = ctx.fn;
    NSArray<XTIRBlock *> *blocks = fn.blocks;
    NSUInteger nb = blocks.count;
    if (nb == 0) return;

    // CFG successor / predecessor index lists.
    NSMutableArray<NSMutableArray<NSNumber *> *> *succs = [NSMutableArray array];
    NSMutableArray<NSMutableArray<NSNumber *> *> *preds = [NSMutableArray array];
    for (NSUInteger i = 0; i < nb; i++) {
        [succs addObject:[NSMutableArray array]]; [preds addObject:[NSMutableArray array]];
    }
    for (NSUInteger si = 0; si < nb; si++) {
        XTIRInsn *t = blocks[si].terminator;
        if (!t) continue;
        for (XTIROperand *o in t.operands)
            if (o.kind == XTIROperandKindBlock && o.blockRef) {
                NSUInteger ti = [blocks indexOfObjectIdenticalTo:o.blockRef];
                if (ti != NSNotFound) { [succs[si] addObject:@(ti)]; [preds[ti] addObject:@(si)]; }
            }
    }

    // Natural loop body per header. A back-edge L→H (H index ≤ L) makes H a
    // header; its body is H plus every block that reaches the latch L without
    // passing through H (backward reachability). Using the precise body — rather
    // than the [header..latch] index span — keeps a sibling exit block that
    // merely *sits* inside that span (e.g. a for-exit placed before the join)
    // out of the loop, so the guard's exit edge is correctly seen to leave it.
    NSMutableDictionary<NSNumber *, NSMutableSet<NSNumber *> *> *loopBody = [NSMutableDictionary dictionary];
    for (NSUInteger li = 0; li < nb; li++) {
        for (NSNumber *hn in succs[li]) {
            NSUInteger hidx = hn.unsignedIntegerValue;
            if (hidx > li) continue;                  // not a back-edge
            NSMutableSet<NSNumber *> *body = loopBody[@(hidx)];
            if (!body) { body = [NSMutableSet setWithObject:@(hidx)]; loopBody[@(hidx)] = body; }
            NSMutableArray<NSNumber *> *wl = [NSMutableArray arrayWithObject:@(li)];
            while (wl.count) {
                NSNumber *n = wl.lastObject; [wl removeLastObject];
                if ([body containsObject:n]) continue;
                [body addObject:n];
                if (n.unsignedIntegerValue != hidx)
                    for (NSNumber *p in preds[n.unsignedIntegerValue]) [wl addObject:p];
            }
        }
    }

    // Loop-guard bounds: for each loop header whose terminator is a CondBranch on
    // an `ICmp <less> (phi, B)` taking the in-loop edge, bound that phi by B.
    NSMutableDictionary<NSNumber *, NSNumber *> *guardBound = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber *, NSNumber *> *memo = [NSMutableDictionary dictionary];
    for (NSUInteger hi = 0; hi < nb; hi++) {
        NSMutableSet<NSNumber *> *body = loopBody[@(hi)];
        if (!body) continue;                          // not a loop header
        XTIRBlock *H = blocks[hi];
        XTIRInsn *term = H.terminator;
        if (!term || term.opcode != XTIROpCondBranch || term.operands.count < 3) continue;
        if (term.operands[0].kind != XTIROperandKindUse) continue;
        XTIRInsn *cmp = ctx.defOf[@(term.operands[0].valueId)];
        if (!cmp || cmp.opcode != XTIROpICmp || cmp.operands.count < 2) continue;
        // Which side is a header phi?
        XTIROperand *o0 = cmp.operands[0], *o1 = cmp.operands[1];
        BOOL phiIs0 = NO, phiIs1 = NO;
        for (XTIRInsn *p in H.phiNodes) {
            if (p.result && o0.kind == XTIROperandKindUse && o0.valueId == p.result.valueId) phiIs0 = YES;
            if (p.result && o1.kind == XTIROperandKindUse && o1.valueId == p.result.valueId) phiIs1 = YES;
        }
        if (phiIs0 == phiIs1) continue;               // need exactly one side a phi
        XTIROperand *phiOp = phiIs0 ? o0 : o1;
        XTIROperand *boundOp = phiIs0 ? o1 : o0;
        XTIRICmpPredicate pred = cmp.predicate;
        // Determine the in-loop edge. SOUNDNESS: the guard bounds the phi only if
        // every in-loop block is reached *through* this branch — i.e. exactly one
        // target stays in the loop (the body) and the other exits. Then the only
        // way past the header into the loop is the body edge, so the predicate
        // holds at every in-loop use of the phi (back-edges re-enter via here).
        NSUInteger trueIdx  = [blocks indexOfObjectIdenticalTo:term.operands[1].blockRef];
        NSUInteger falseIdx = [blocks indexOfObjectIdenticalTo:term.operands[2].blockRef];
        BOOL trueInLoop  = (trueIdx  != NSNotFound && [body containsObject:@(trueIdx)]);
        BOOL falseInLoop = (falseIdx != NSNotFound && [body containsObject:@(falseIdx)]);
        if (trueInLoop == falseInLoop) continue;     // need exactly one body edge
        // Predicate as seen with the phi on the left, on the body edge.
        XTIRICmpPredicate eff = phiIs0 ? pred : [self swapICmpOperands:pred];
        if (!trueInLoop) eff = [self negateICmpPredicate:eff];   // body on the false edge
        // Only unsigned upper-bounds give a sound zero-extend bound.
        if (eff != XTIRICmpULT && eff != XTIRICmpULE) continue;
        NSMutableSet<NSNumber *> *visiting = [NSMutableSet set];
        uint64_t b = [self ubCleanForValue:boundOp.valueId ctx:ctx guardBound:guardBound
                                      memo:memo visiting:visiting];
        if (boundOp.kind == XTIROperandKindImmI)
            b = boundOp.intValue >= 0 ? (uint64_t)boundOp.intValue : UINT64_MAX;
        if (b == UINT64_MAX) continue;
        // `phi < b` ⟹ phi ≤ b too (b is a safe over-estimate for both ult/ule).
        guardBound[@(phiOp.valueId)] = @(b);
        [memo removeAllObjects];                       // bounds changed → recompute clean
    }

    // Intermediate (non-header) exit guards. A var-trip-unrolled loop re-checks
    // `k ≤ bound` before every replicated body, so the increment feeding the next
    // step (or the loop-back phi) is bounded by that check even though it is not a
    // loop-header phi. Generalise the guard bound to ANY `CondBranch ICmp <ult/ule>
    // (v, B)` whose v ≤ B edge dominates EVERY (non-guard) use of v — then v ≤ B
    // holds soundly at all those uses (SSA-immutable, dominance-checked), capping
    // the otherwise-compounding `k += stride` chain so its uxtb/uxth can drop.
    {
        // Iterative dominators over the CFG (block 0 = entry). dom[n] = {n} ∪ ⋂dom[p].
        NSMutableArray<NSMutableIndexSet *> *dom = [NSMutableArray array];
        NSMutableIndexSet *uni = [NSMutableIndexSet indexSetWithIndexesInRange:NSMakeRange(0, nb)];
        for (NSUInteger i = 0; i < nb; i++)
            [dom addObject:(i == 0 ? [NSMutableIndexSet indexSetWithIndex:0] : [uni mutableCopy])];
        BOOL dc = YES;
        while (dc) {
            dc = NO;
            for (NSUInteger n = 1; n < nb; n++) {
                NSMutableIndexSet *it = nil;
                for (NSNumber *p in preds[n]) {
                    if (!it) it = [dom[p.unsignedIntegerValue] mutableCopy];
                    else {
                        NSMutableIndexSet *keep = [NSMutableIndexSet indexSet];
                        [it enumerateIndexesUsingBlock:^(NSUInteger x, BOOL *s){
                            if ([dom[p.unsignedIntegerValue] containsIndex:x]) [keep addIndex:x]; }];
                        it = keep;
                    }
                }
                if (!it) it = [NSMutableIndexSet indexSet];
                [it addIndex:n];
                if (![it isEqualToIndexSet:dom[n]]) { dom[n] = it; dc = YES; }
            }
        }
        // value → block indices where it is used (and the insns, to skip the guard).
        NSMutableDictionary<NSNumber *, NSMutableArray<NSNumber *> *> *useBlk = [NSMutableDictionary dictionary];
        NSMutableDictionary<NSNumber *, NSMutableArray<XTIRInsn *> *> *useIn = [NSMutableDictionary dictionary];
        for (NSUInteger bi = 0; bi < nb; bi++) {
            XTIRBlock *bb = blocks[bi];
            void (^rec)(XTIRInsn *) = ^(XTIRInsn *ins){
                for (XTIROperand *o in ins.operands)
                    if (o.kind == XTIROperandKindUse) {
                        NSMutableArray *a = useBlk[@(o.valueId)];
                        if (!a) { a = [NSMutableArray array]; useBlk[@(o.valueId)] = a;
                                  useIn[@(o.valueId)] = [NSMutableArray array]; }
                        [a addObject:@(bi)];
                        [useIn[@(o.valueId)] addObject:ins];
                    }
            };
            for (XTIRInsn *p in bb.phiNodes) rec(p);
            for (XTIRInsn *ins in bb.instructions) rec(ins);
            if (bb.terminator) rec(bb.terminator);
        }
        for (NSUInteger bg = 0; bg < nb; bg++) {
            XTIRInsn *term = blocks[bg].terminator;
            if (!term || term.opcode != XTIROpCondBranch || term.operands.count < 3) continue;
            if (term.operands[0].kind != XTIROperandKindUse) continue;
            XTIRInsn *cmp = ctx.defOf[@(term.operands[0].valueId)];
            if (!cmp || cmp.opcode != XTIROpICmp || cmp.operands.count < 2) continue;
            XTIROperand *o0 = cmp.operands[0], *o1 = cmp.operands[1];
            // Exactly one side a value v we can bound; the other the bound B.
            XTIROperand *vOp = (o0.kind == XTIROperandKindUse) ? o0 : nil;
            XTIROperand *bOp = o1;
            BOOL vIs0 = YES;
            if (!vOp && o1.kind == XTIROperandKindUse) { vOp = o1; bOp = o0; vIs0 = NO; }
            if (!vOp) continue;
            // Effective predicate with v on the left for the TRUE edge.
            XTIRICmpPredicate eff = vIs0 ? cmp.predicate : [self swapICmpOperands:cmp.predicate];
            NSUInteger ctIdx;
            if (eff == XTIRICmpULT || eff == XTIRICmpULE) {
                ctIdx = [blocks indexOfObjectIdenticalTo:term.operands[1].blockRef];     // true edge
            } else {
                XTIRICmpPredicate ne = [self negateICmpPredicate:eff];
                if (ne != XTIRICmpULT && ne != XTIRICmpULE) continue;
                ctIdx = [blocks indexOfObjectIdenticalTo:term.operands[2].blockRef];     // false edge
            }
            if (ctIdx == NSNotFound) continue;
            // SOUNDNESS: ct's ONLY predecessor must be the guard block, so the
            // only way to reach ct (and the uses below) is across the guard's
            // v ≤ B edge. A multi-pred ct could be entered on a path that skips
            // the guard, where v may exceed B — dominance of the uses by ct is
            // not enough on its own. (The unrolled `k ≤ bound` checks each fall
            // straight through to the next single-pred body block, so this holds.)
            if (preds[ctIdx].count != 1) continue;
            // Bound B must be a known non-negative upper bound.
            uint64_t B;
            if (bOp.kind == XTIROperandKindImmI) {
                if (bOp.intValue < 0) continue;
                B = (uint64_t)bOp.intValue;
            } else if (bOp.kind == XTIROperandKindUse) {
                NSMutableSet<NSNumber *> *vis = [NSMutableSet set];
                B = [self ubCleanForValue:bOp.valueId ctx:ctx guardBound:guardBound memo:memo visiting:vis];
                if (B == UINT64_MAX) continue;
            } else continue;
            // SOUND iff every use of v — except the guard's own ICmp — is in a
            // block dominated by the continue target ct (so v ≤ B holds there).
            NSArray<NSNumber *> *ubs = useBlk[@(vOp.valueId)];
            NSArray<XTIRInsn *> *uin = useIn[@(vOp.valueId)];
            BOOL ok = YES;
            for (NSUInteger u = 0; u < ubs.count; u++) {
                if (uin[u] == cmp) continue;                     // the guard test itself
                if (![dom[ubs[u].unsignedIntegerValue] containsIndex:ctIdx]) { ok = NO; break; }
            }
            if (!ok) continue;
            NSNumber *cur = guardBound[@(vOp.valueId)];
            if (!cur || cur.unsignedLongLongValue > B) {
                guardBound[@(vOp.valueId)] = @(B);
                [memo removeAllObjects];
            }
        }
    }

    // Decide no-canon for every U8/U16 arithmetic result.
    for (XTIRBlock *bb in blocks) {
        for (XTIRInsn *insn in bb.instructions) {
            if (!insn.result) continue;
            XTIRTypeKind k = insn.result.type.kind;
            if (k != XTIRTypeKindU8 && k != XTIRTypeKindU16) continue;
            switch (insn.opcode) {
                case XTIROpAdd: case XTIROpMul: case XTIROpShl:
                case XTIROpAnd: case XTIROpZExt:
                case XTIROpConst:           // a literal already in range needs no mask
                    break;
                default: continue;          // only ops whose ubRaw we model
            }
            NSMutableSet<NSNumber *> *visiting = [NSMutableSet set];
            // ignoreGuard:YES — this value's OWN guard bound must not let its
            // definition drop its mask (the guard compare reads it pre-mask).
            uint64_t raw = [self ubRawForValue:insn.result.valueId ctx:ctx
                                    guardBound:guardBound memo:memo visiting:visiting
                                          tmax:[self unsignedTypeMax:insn.result.type]
                                   ignoreGuard:YES];
            if (raw <= [self unsignedTypeMax:insn.result.type])
                [ctx.noCanon addObject:@(insn.result.valueId)];
        }
    }
}

// ULT↔UGT, ULE↔UGE, SLT↔SGT, SLE↔SGE, EQ/NE fixed — predicate when the operands
// are swapped.
+ (XTIRICmpPredicate)swapICmpOperands:(XTIRICmpPredicate)p {
    switch (p) {
        case XTIRICmpULT: return XTIRICmpUGT;  case XTIRICmpUGT: return XTIRICmpULT;
        case XTIRICmpULE: return XTIRICmpUGE;  case XTIRICmpUGE: return XTIRICmpULE;
        case XTIRICmpSLT: return XTIRICmpSGT;  case XTIRICmpSGT: return XTIRICmpSLT;
        case XTIRICmpSLE: return XTIRICmpSGE;  case XTIRICmpSGE: return XTIRICmpSLE;
        default: return p;
    }
}

// The predicate that holds on the complementary edge.
+ (XTIRICmpPredicate)negateICmpPredicate:(XTIRICmpPredicate)p {
    switch (p) {
        case XTIRICmpULT: return XTIRICmpUGE;  case XTIRICmpUGE: return XTIRICmpULT;
        case XTIRICmpULE: return XTIRICmpUGT;  case XTIRICmpUGT: return XTIRICmpULE;
        case XTIRICmpSLT: return XTIRICmpSGE;  case XTIRICmpSGE: return XTIRICmpSLT;
        case XTIRICmpSLE: return XTIRICmpSGT;  case XTIRICmpSGT: return XTIRICmpSLE;
        case XTIRICmpEQ:  return XTIRICmpNE;   case XTIRICmpNE:  return XTIRICmpEQ;
        default: return p;
    }
}

// Emit a fused instruction recorded by computeFusionsForCtx in place of `insn`.
+ (void)emitFused:(NSDictionary *)fz forInsn:(XTIRInsn *)insn ctx:(XTArm64FnCtx *)ctx {
    NSString *kind = fz[@"kind"];
    if ([kind isEqualToString:@"scvtf"]) {
        // At the source's width, as SIToFp/UIToFp (a 64-bit one in a slot).
        XTIROperand *fso = fz[@"src"];
        XTIRType *fst = fso.kind == XTIROperandKindUse ? [ctx.fn valueForId:fso.valueId].type : fso.type;
        NSString *src = [self operandReg:fso intoScratch:(fst.byteWidth >= 8 ? @"x16" : @"w16") ctx:ctx];
        NSString *dst = [self resultReg:insn.result.valueId
                                scratch:[self fregName:0 forType:insn.result.type] ctx:ctx];
        [ctx.out appendFormat:@"    %@ %@, %@, #%@\n",
         [fz[@"signed"] boolValue] ? @"scvtf" : @"ucvtf", dst, src, fz[@"fbits"]];
        [self storeReg:dst intoValue:insn.result.valueId ctx:ctx];
    } else if ([kind isEqualToString:@"shiftop"]) {
        XTIRType *ty = insn.result.type;
        NSString *ra = [self operandReg:fz[@"a"] intoScratch:[self regName:16 forType:ty] ctx:ctx];
        NSString *rs = [self operandReg:fz[@"src"] intoScratch:[self regName:17 forType:ty] ctx:ctx];
        NSString *d  = [self resultReg:insn.result.valueId
                               scratch:[self regName:16 forType:ty] ctx:ctx];
        [ctx.out appendFormat:@"    %@ %@, %@, %@, %@ #%@\n",
         fz[@"mnem"], d, ra, rs, fz[@"sh"], fz[@"amt"]];
        if (![ctx.noCanon containsObject:@(insn.result.valueId)])
            [self canonicaliseReg:d toType:ty ctx:ctx];
        [self storeReg:d intoValue:insn.result.valueId ctx:ctx];
    } else if ([kind isEqualToString:@"fma"]) {
        XTIRType *ty = insn.result.type;
        NSString *ra = [self operandReg:fz[@"a"] intoScratch:[self fregName:0 forType:ty] ctx:ctx];
        NSString *rb = [self operandReg:fz[@"b"] intoScratch:[self fregName:1 forType:ty] ctx:ctx];
        NSString *rc = [self operandReg:fz[@"c"] intoScratch:[self fregName:2 forType:ty] ctx:ctx];
        NSString *d  = [self resultReg:insn.result.valueId scratch:[self fregName:0 forType:ty] ctx:ctx];
        [ctx.out appendFormat:@"    %@ %@, %@, %@, %@\n", fz[@"mnem"], d, ra, rb, rc];
        [self storeReg:d intoValue:insn.result.valueId ctx:ctx];
    } else if ([kind isEqualToString:@"vmla"]) {
        // d = c + a*b (mla/fmla) or c - a*b (fmls). It accumulates IN PLACE, so
        // d must hold c first; when d is one of the multiplicands that copy
        // would destroy it, and the product goes through the v16 scratch
        // instead (for float lanes c is accumulated there, so it still rounds
        // once). a*b - c is fmls, then fneg.
        NSString *arr = [self neonArrFor:insn.result.type.pointeeType];
        NSString *mn = fz[@"mnem"];
        BOOL flt = ![mn isEqualToString:@"mla"];
        NSString *el = insn.result.type.pointeeType.kind == XTIRTypeKindF64 ? @"d" : @"s";
        NSUInteger a = [self vecIndexForValue:[fz[@"a"] valueId] ctx:ctx];
        NSUInteger b = [self vecIndexForValue:[fz[@"b"] valueId] ctx:ctx];
        NSUInteger c = [self vecIndexForValue:[fz[@"c"] valueId] ctx:ctx];
        NSUInteger d = [self vecIndexForValue:insn.result.valueId ctx:ctx];
        // A lane of a group's vector as one factor: the by-element forms.
        NSNumber *la = ctx.laneOf[@([fz[@"a"] valueId])], *lb = ctx.laneOf[@([fz[@"b"] valueId])];
        NSString *fb = (lb || la) ? [NSString stringWithFormat:@"v%lu.%@[%@]", (unsigned long)(lb ? b : a), flt ? el : @"s", lb ?: la]
                                  : [NSString stringWithFormat:@"v%lu.%@", (unsigned long)b, arr];
        if (lb || la) a = lb ? a : b;
        if (d != c && (d == a || d == b) && !flt) {
            [ctx.out appendFormat:@"    mul v16.%@, v%lu.%@, %@\n", arr, (unsigned long)a, arr, fb];
            [ctx.out appendFormat:@"    add v%lu.%@, v%lu.%@, v16.%@\n", (unsigned long)d, arr, (unsigned long)c, arr, arr];
        } else {
            NSUInteger acc = (d != c && (d == a || d == b)) ? 16 : d;
            if (acc != c)
                [ctx.out appendFormat:@"    orr v%lu.16b, v%lu.16b, v%lu.16b\n", (unsigned long)acc, (unsigned long)c, (unsigned long)c];
            [ctx.out appendFormat:@"    %@ v%lu.%@, v%lu.%@, %@\n", mn, (unsigned long)acc, arr, (unsigned long)a, arr, fb];
            if (acc != d)
                [ctx.out appendFormat:@"    orr v%lu.16b, v%lu.16b, v%lu.16b\n", (unsigned long)d, (unsigned long)acc, (unsigned long)acc];
        }
        if ([fz[@"neg"] length])
            [ctx.out appendFormat:@"    fneg v%lu.%@, v%lu.%@\n", (unsigned long)d, arr, (unsigned long)d, arr];
    } else if ([kind isEqualToString:@"ima"]) {
        XTIRType *ty = insn.result.type;
        NSString *ra = [self operandReg:fz[@"a"] intoScratch:[self regName:15 forType:ty] ctx:ctx];
        NSString *rb = [self operandReg:fz[@"b"] intoScratch:[self regName:16 forType:ty] ctx:ctx];
        NSString *rc = [self operandReg:fz[@"c"] intoScratch:[self regName:17 forType:ty] ctx:ctx];
        NSString *d  = [self resultReg:insn.result.valueId scratch:[self regName:16 forType:ty] ctx:ctx];
        [ctx.out appendFormat:@"    %@ %@, %@, %@, %@\n", fz[@"mnem"], d, ra, rb, rc];
        [self storeReg:d intoValue:insn.result.valueId ctx:ctx];
    }
}

// Unsigned magic-number division (Hacker's Delight §10-9), W ∈ {8,16,32}.
// x/d == (a==0) ? mulhu(x,M) >>u s : (t + ((x-t)>>u 1)) >>u (s-1), t=mulhu(x,M).
// A 64-bit pattern into an x-register (the port's emitImm64).
static void xtArm64Imm64(NSMutableString* out, uint64_t bits, NSString* reg)
    {
    [out appendFormat:@"    movz %@, #%llu\n", reg, (unsigned long long)(bits & 0xffff)];
    for (unsigned k = 1; k < 4; k++)
        {
        uint64_t c = (bits >> (k * 16)) & 0xffff;
        if (c)
            [out appendFormat:@"    movk %@, #%llu, lsl #%u\n", reg, (unsigned long long)c, k * 16];
        }
    }

// The unsigned and signed magic numbers at W = 64 (#309), as the port's
// magicU64/magicS64: 64-bit arithmetic with q1's overflow flagged, where
// the reference would need 128 bits.
static void xtMagicU64(uint64_t d, uint64_t* Mout, int* aout, int* sout)
    {
    uint64_t twoWm1 = 0x8000000000000000ull, maxu = ~0ull;
    int a = 0, p = 63;
    uint64_t nc = maxu - ((maxu % d) + 1) % d;
    uint64_t q1 = twoWm1 / nc, r1 = twoWm1 - q1 * nc;
    BOOL q1over = NO;
    uint64_t q2 = (twoWm1 - 1) / d, r2 = (twoWm1 - 1) - q2 * d;
    uint64_t delta;
    BOOL again = YES;
    while (again)
        {
        p++;
        if (q1 >= twoWm1)
            q1over = YES;
        if (r1 >= nc - r1) { q1 = q1 + q1 + 1; r1 = r1 - (nc - r1); }
        else               { q1 = q1 + q1;     r1 = r1 + r1; }
        if (r2 + 1 >= d - r2) { if (q2 >= twoWm1 - 1) a = 1; q2 = q2 + q2 + 1; r2 = r2 - (d - r2 - 1); }
        else                  { if (q2 >= twoWm1)     a = 1; q2 = q2 + q2;     r2 = r2 + r2 + 1; }
        delta = d - 1 - r2;
        again = p < 128 && !q1over && (q1 < delta || (q1 == delta && r1 == 0));
        }
    *Mout = q2 + 1;
    *aout = a;
    *sout = p - 64;
    }

static void xtMagicS64(int64_t dIn, int64_t* Mout, int* sout)
    {
    uint64_t twoWm1 = 0x8000000000000000ull;
    uint64_t ad = dIn < 0 ? 0 - (uint64_t)dIn : (uint64_t)dIn;
    uint64_t t = twoWm1 + (dIn < 0 ? 1 : 0);
    uint64_t anc = t - 1 - t % ad;
    int p = 63;
    uint64_t q1 = twoWm1 / anc, r1 = twoWm1 - q1 * anc;
    BOOL q1over = NO;
    uint64_t q2 = twoWm1 / ad, r2 = twoWm1 - q2 * ad;
    uint64_t delta;
    BOOL again = YES;
    while (again)
        {
        p++;
        if (q1 >= twoWm1)
            q1over = YES;
        q1 = q1 + q1; r1 = r1 + r1;
        if (r1 >= anc) { q1++; r1 -= anc; }
        q2 = q2 + q2; r2 = r2 + r2;
        if (r2 >= ad) { q2++; r2 -= ad; }
        delta = ad - r2;
        again = !q1over && (q1 < delta || (q1 == delta && r1 == 0));
        }
    int64_t M = (int64_t)(q2 + 1);
    if (dIn < 0)
        M = (int64_t)(0 - (uint64_t)M);
    *Mout = M;
    *sout = p - 64;
    }

static void xtMagicU(uint64_t d, int W, uint64_t *Mout, int *aout, int *sout) {
    uint64_t twoWm1 = (uint64_t)1 << (W - 1);
    uint64_t maxu   = ((uint64_t)1 << W) - 1;
    uint64_t twoW   = (uint64_t)1 << W;
    int a = 0, p = W - 1;
    uint64_t nc = maxu - (twoW % d);
    uint64_t q1 = twoWm1 / nc,        r1 = twoWm1 - q1 * nc;
    uint64_t q2 = (twoWm1 - 1) / d,   r2 = (twoWm1 - 1) - q2 * d;
    uint64_t delta;
    do {
        p++;
        if (r1 >= nc - r1) { q1 = 2*q1 + 1; r1 = 2*r1 - nc; }
        else               { q1 = 2*q1;     r1 = 2*r1; }
        if (r2 + 1 >= d - r2) { if (q2 >= twoWm1 - 1) a = 1; q2 = 2*q2 + 1; r2 = 2*r2 + 1 - d; }
        else                  { if (q2 >= twoWm1)     a = 1; q2 = 2*q2;     r2 = 2*r2 + 1; }
        delta = d - 1 - r2;
    } while (p < 2*W && (q1 < delta || (q1 == delta && r1 == 0)));
    *Mout = (q2 + 1) & maxu;
    *aout = a;
    *sout = p - W;
}

// Signed magic-number division (Hacker's Delight §10-3), W ∈ {8,16,32}, d != 0,
// |d| not a power of two. x/d == ((mulhs(x,M) [+x if M<0] [-x if d<0]) >>s s)
// + (logical sign bit). M is the signed magic, s the post-shift.
static void xtMagicS(int64_t dIn, int W, int64_t *Mout, int *sout) {
    uint64_t two_wm1 = (uint64_t)1 << (W - 1);          // 2^(W-1)
    uint64_t mask    = ((uint64_t)1 << W) - 1;
    int64_t  d  = dIn;
    uint64_t ad = (uint64_t)(d < 0 ? -d : d);           // |d|
    uint64_t t  = two_wm1 + ((uint64_t)d >> (W - 1) & 1);
    uint64_t anc = t - 1 - t % ad;
    int p = W - 1;
    uint64_t q1 = two_wm1 / anc, r1 = two_wm1 - q1 * anc;
    uint64_t q2 = two_wm1 / ad,  r2 = two_wm1 - q2 * ad;
    uint64_t delta;
    do {
        p++;
        q1 = 2*q1; r1 = 2*r1;
        if (r1 >= anc) { q1++; r1 -= anc; }
        q2 = 2*q2; r2 = 2*r2;
        if (r2 >= ad)  { q2++; r2 -= ad; }
        delta = ad - r2;
    } while (q1 < delta || (q1 == delta && r1 == 0));
    int64_t M = (int64_t)((q2 + 1) & mask);
    // sign-extend M from W bits, then negate for a negative divisor.
    if (M & (int64_t)two_wm1) M |= ~(int64_t)mask;
    if (d < 0) M = -M;
    *Mout = M;
    *sout = p - W;
}

// Protocol dispatch through the conformance ITABLE: vtable header word 1 points
// at (protoId, &table) pairs ending in a zero id, and each table lists the
// protocol's methods in declaration order. Both follow from the protocol alone,
// so a library and its client agree on them without agreeing on vtable slot
// numbers, which they cannot do for a protocol the library does not declare
// (Comparable, Hashable). The walk starts with the itable in x16 and leaves the
// matching pair's address there; x17 holds each id and x15 the one sought. The
// arguments are already placed by then, and x15-x17 are never home registers.
+ (void)emitItableWalkFor:(uint32_t)pid hit:(NSString *)hit miss:(NSString *)miss
                      ctx:(XTArm64FnCtx *)ctx {
    [ctx.out appendFormat:@"    mov w15, #%u\n", pid & 0xFFFFu];
    [ctx.out appendFormat:@"    movk w15, #%u, lsl #16\n", (pid >> 16) & 0xFFFFu];
    NSString *fnl = ctx.fn.name;
    NSUInteger loop = ctx.labelCounter++;
    [ctx.out appendFormat:@".L%@_itab_walk_%lu:\n", fnl, (unsigned long)loop];
    [ctx.out appendString:@"    ldr x17, [x16]\n"];
    [ctx.out appendString:@"    cmp w17, w15\n"];
    [ctx.out appendFormat:@"    b.eq %@\n", hit];
    [ctx.out appendString:@"    add x16, x16, #16\n"];
    [ctx.out appendFormat:@"    cbnz x17, .L%@_itab_walk_%lu\n", fnl, (unsigned long)loop];
    [ctx.out appendFormat:@"    b %@\n", miss];
}

+ (void)emitInsn:(XTIRInsn *)insn
        inBlock:(XTIRBlock *)block
            ctx:(XTArm64FnCtx *)ctx
{
    // A phi moves nothing here: its edges do (and a spilled phi class's edges
    // move nothing at all, its members sharing one slot).
    if ((ctx.vRemat.count == 0 && ctx.vSpill.count == 0) || insn.opcode == XTIROpPhi) {
        [self emitInsn1:insn inBlock:block ctx:ctx];
        return;
    }
    // What is never emitted on its own is skipped first, as emitInsn1 does.
    if (insn.result && ([ctx.fusedAway containsObject:@(insn.result.valueId)]
                        || [ctx.laneSkip containsObject:@(insn.result.valueId)]
                        || [ctx.foldedAddr containsObject:@(insn.result.valueId)]
                        || [ctx.fusedCmps containsObject:@(insn.result.valueId)]))
        return;
    // A constant splat the vector allocator gave no register is made where it
    // is read, not here (the port's emitInsn).
    if (insn.result && ctx.vRemat[@(insn.result.valueId)])
        return;
    NSMutableArray<NSNumber *> *made = [NSMutableArray array];
    NSMutableArray<XTIROperand *> *reads = [NSMutableArray arrayWithArray:insn.operands];
    NSDictionary *fz = insn.result ? ctx.fuseAt[@(insn.result.valueId)] : nil;
    for (NSString *key in @[ @"a", @"b", @"c" ])
        if ([fz[key] isKindOfClass:[XTIROperand class]]) [reads addObject:fz[key]];
    NSUInteger scratch = 31;
    for (XTIROperand *o in reads) {
        if (o.kind != XTIROperandKindUse || [made containsObject:@(o.valueId)]) continue;
        BOOL rm = ctx.vRemat[@(o.valueId)] != nil;
        BOOL sp = !rm && ctx.vSpill[@(o.valueId)] != nil;
        if (!rm && !sp) continue;
        if (scratch < ctx.vScratchLo) {
            fprintf(stderr, "xcc-cg-arm64: error: vector register pressure exceeded "
                            "the 14-register pool (v18-v31) in '%s'\n", ctx.fn.name.UTF8String);
            exit(1);
        }
        ctx.vecReg[@(o.valueId)] = [NSString stringWithFormat:@"v%lu", (unsigned long)scratch];
        XTIROperand *ko = rm ? ctx.vRemat[@(o.valueId)] : nil;
        XTIRValue *rv = rm ? [ctx.fn valueForId:o.valueId] : nil;
        if (rm && ko.kind == XTIROperandKindImmF && rv.type.pointeeType.kind == XTIRTypeKindF32) {
            // An f32 constant is its float's own 32 bits: the immediate holds a
            // double's, whose low half a `dup .4s` would take (0.0001 came out
            // as 0xE0000000).
            uint64_t raw = ko.floatRawBytes;
            double dv;
            memcpy(&dv, &raw, sizeof dv);
            float fv = (float)dv;
            uint32_t fb;
            memcpy(&fb, &fv, sizeof fb);
            [ctx.out appendFormat:@"    movz w16, #%u\n", fb & 0xFFFFu];
            if (fb >> 16)
                [ctx.out appendFormat:@"    movk w16, #%u, lsl #16\n", (fb >> 16) & 0xFFFFu];
            [ctx.out appendFormat:@"    dup v%lu.4s, w16\n", (unsigned long)scratch];
        } else if (rm) {
            XTIRValue *v = [ctx.fn valueForId:o.valueId];
            XTIRInsn *spl = [[XTIRInsn alloc] initWithOpcode:XTIROpVSplat result:v operands:@[ ctx.vRemat[@(o.valueId)] ] dbgLoc:nil];
            [self emitInsn1:spl inBlock:block ctx:ctx];
        } else
            [ctx.out appendFormat:@"    ldr q%lu, [sp, #%@]\n", (unsigned long)scratch, ctx.vSpill[@(o.valueId)]];
        scratch--;
        [made addObject:@(o.valueId)];
    }
    // A spilled result: written in the next scratch, then stored to its slot.
    NSNumber *sv = insn.result && ctx.vSpill[@(insn.result.valueId)] ? @(insn.result.valueId) : nil;
    if (sv) {
        if (scratch < ctx.vScratchLo) {
            fprintf(stderr, "xcc-cg-arm64: error: vector register pressure exceeded "
                            "the 14-register pool (v18-v31) in '%s'\n", ctx.fn.name.UTF8String);
            exit(1);
        }
        ctx.vecReg[sv] = [NSString stringWithFormat:@"v%lu", (unsigned long)scratch];
        [made addObject:sv];
    }
    [self emitInsn1:insn inBlock:block ctx:ctx];
    if (sv)
        [ctx.out appendFormat:@"    str q%lu, [sp, #%@]\n", (unsigned long)scratch, ctx.vSpill[sv]];
    for (NSNumber *v in made)
        [ctx.vecReg removeObjectForKey:v];
}

+ (void)emitInsn1:(XTIRInsn *)insn
         inBlock:(XTIRBlock *)block
             ctx:(XTArm64FnCtx *)ctx
{
    // Skip defs folded into a fused successor (their result is never read).
    if (insn.result && [ctx.fusedAway containsObject:@(insn.result.valueId)]) return;
    // Skip a lane group's scalar loads and member broadcasts (its leader loads all four).
    if (insn.result && [ctx.laneSkip containsObject:@(insn.result.valueId)]) return;
    // Skip FieldAddr/ElementAddr folded into a Load/Store's addressing mode.
    if (insn.result && [ctx.foldedAddr containsObject:@(insn.result.valueId)]) return;
    // Skip an ICmp fused into its block's CondBranch (emitted there as cmp+b.cond).
    if (insn.result && [ctx.fusedCmps containsObject:@(insn.result.valueId)]) return;
    // A bit test's And is tbz/tbnz at the branch, unless the fusions made the
    // And a site or subsumed its x: then it is emitted, and the branch
    // compares as before.
    if (insn.result && [ctx.btAnds containsObject:@(insn.result.valueId)]) {
        BOOL ok = ctx.fuseAt[@(insn.result.valueId)] == nil;
        for (XTIROperand *o in insn.operands)
            if (o.kind == XTIROperandKindUse && powerOfTwoBit(o, ctx) < 0 && ([ctx.fusedAway containsObject:@(o.valueId)]
                || [ctx.foldedAddr containsObject:@(o.valueId)] || [ctx.laneSkip containsObject:@(o.valueId)])) ok = NO;
        if (ok) return;
        [ctx.btAnds removeObject:@(insn.result.valueId)];
        for (NSNumber *key in [ctx.bitTests allKeys])
            if (ctx.bitTests[key] == insn) [ctx.bitTests removeObjectForKey:key];
    }
    // Emit the fused form in place of the normal op at a fusion site.
    if (insn.result && ctx.fuseAt[@(insn.result.valueId)]) {
        [self emitFused:ctx.fuseAt[@(insn.result.valueId)] forInsn:insn ctx:ctx];
        return;
    }
    switch (insn.opcode) {
        // ── Const ──────────────────────────────────────────────────
        case XTIROpConst: {
            if (insn.operands.count < 1 || !insn.result) break;
            // A non-homed small unsigned int Const is rematerialised at each use
            // (loadValue), so its slot def is dead — skip emitting it.
            if ([self rematConst:insn.result.valueId imm:NULL ctx:ctx]) break;
            XTIROperand *imm = insn.operands[0];
            // Float Const: the immF carries the abstract value as raw
            // IEEE-754 double bits. arm64 uses native IEEE, so store
            // the single/double bit pattern straight into the slot.
            if (XTIRTypeKindIsFloating(insn.result.type.kind)) {
                double dv = 0.0;
                uint64_t draw = imm.floatRawBytes;
                memcpy(&dv, &draw, sizeof(dv));
                // A value homed in a float register, of the form +-(16..31)/16
                // x 2^(-3..4) (4.0, 2.0, 0.5): one `fmov` immediate, not three
                // instructions through a general register.
                if (ctx.homeReg[@(insn.result.valueId)]) {
                    NSString *fh = [self resultReg:insn.result.valueId scratch:@"w16" ctx:ctx];
                    if ([fh hasPrefix:@"s"] || [fh hasPrefix:@"d"]) {
                        NSString *ft = nil;
                        if (insn.result.type.kind == XTIRTypeKindF64) {
                            if ((draw & 0xFFFFFFFFFFFFull) == 0)
                                ft = XTArm64FpImmText((draw >> 63) != 0, 16u + (uint32_t)((draw >> 48) & 0xF),
                                                      (int)((draw >> 52) & 0x7FF) - 1023);
                        } else {
                            float fv0 = (float)dv;
                            uint32_t fb = 0;
                            memcpy(&fb, &fv0, sizeof(fb));
                            if ((fb & 0x7FFFFu) == 0)
                                ft = XTArm64FpImmText((fb >> 31) != 0, 16u + ((fb >> 19) & 0xFu),
                                                      (int)((fb >> 23) & 0xFF) - 127);
                        }
                        if (ft) {
                            [ctx.out appendFormat:@"    fmov %@, #%@\n", fh, ft];
                            break;
                        }
                    }
                }
                if (insn.result.type.kind == XTIRTypeKindF64) {
                    [self materialiseImm64:draw intoXReg:@"x16" ctx:ctx];
                    [self storeReg:@"x16" intoValue:insn.result.valueId ctx:ctx];
                } else {
                    float fv = (float)dv;
                    uint32_t fbits = 0;
                    memcpy(&fbits, &fv, sizeof(fbits));
                    [self materialiseImm32:fbits intoWReg:@"w16" ctx:ctx];
                    [self storeReg:@"w16" intoValue:insn.result.valueId ctx:ctx];
                }
                break;
            }
            // The scratch is sized to the RESULT. Hardcoding w16 meant an
            // UNHOMED 64-bit constant materialised only its low half —
            // materialiseOperand picks its 32-bit path from the register name —
            // and storeReg then wrote four bytes where the value is eight, so
            // the next 8-byte load pulled the top half out of frame garbage.
            // Invisible at -O2+, where the constant folds away; the fuzzer found
            // it at -O0, where nothing folds (seed 960291). Same family as the
            // Neg/Not scratch bug in this file.
            NSString *sc = [self regName:16 forType:insn.result.type];
            NSString *d = [self resultReg:insn.result.valueId scratch:sc ctx:ctx];
            [self materialiseOperand:imm intoReg:d ctx:ctx];
            // A literal already inside its type's range needs no mask — the
            // arithmetic paths consult noCanon, this one used to mask
            // unconditionally, so `u16 n = 16` emitted `mov w0,#16; uxth w0,w0`.
            if (![ctx.noCanon containsObject:@(insn.result.valueId)])
                [self canonicaliseReg:d toType:insn.result.type ctx:ctx];
            [self storeReg:d intoValue:insn.result.valueId ctx:ctx];
            break;
        }
        // ── Binary integer arith / bitwise ────────────────────────
        case XTIROpAdd: case XTIROpSub: case XTIROpMul:
        case XTIROpSDiv: case XTIROpUDiv:
        case XTIROpAnd: case XTIROpOr: case XTIROpXor:
        case XTIROpShl: case XTIROpLShr: case XTIROpAShr:
        case XTIROpSRem: case XTIROpURem:
        {
            if (insn.operands.count < 2 || !insn.result) break;
            // Unsigned division / remainder by a compile-time constant → magic
            // reciprocal multiply (umull + shifts), avoiding the slow `udiv`.
            if (insn.opcode == XTIROpUDiv || insn.opcode == XTIROpURem) {
                int64_t dC = 0; BOOL haveD = NO;
                XTIROperand *dv = insn.operands[1];
                if (dv.kind == XTIROperandKindImmI) { dC = dv.intValue; haveD = YES; }
                else if (dv.kind == XTIROperandKindUse) {
                    // Walk through the ZExt/SExt/Trunc of a Const (the widened-
                    // literal form the lowering emits for `x / 7`).
                    XTIRType *ct = nil;
                    haveD = xtConstThrough(dv.valueId, ^XTIRInsn *(XTIRValueId v) { return ctx.defOf[@(v)]; }, 0, &dC, &ct);
                }
                int W = (int)(insn.result.type.byteWidth * 8);
                // 64 bits (#309): umulh gives the high half directly.
                if (haveD && W == 64 && dC >= 2 && ((uint64_t)dC & ((uint64_t)dC - 1)) != 0) {
                    uint64_t M; int aa, s;
                    xtMagicU64((uint64_t)dC, &M, &aa, &s);
                    NSString *x = [self operandReg:insn.operands[0] intoScratch:@"x16" ctx:ctx];
                    NSString *dst = [self resultReg:insn.result.valueId scratch:@"x16" ctx:ctx];
                    xtArm64Imm64(ctx.out, M, @"x17");
                    [ctx.out appendFormat:@"    umulh x15, %@, x17\n", x];
                    NSString *q = (insn.opcode == XTIROpUDiv) ? dst : @"x15";
                    if (aa == 0) {
                        [ctx.out appendFormat:@"    lsr %@, x15, #%d\n", q, s];
                    } else {
                        [ctx.out appendFormat:@"    sub x17, %@, x15\n", x];
                        [ctx.out appendString:@"    lsr x17, x17, #1\n"];
                        [ctx.out appendString:@"    add x15, x15, x17\n"];
                        [ctx.out appendFormat:@"    lsr %@, x15, #%d\n", q, s - 1];
                    }
                    if (insn.opcode == XTIROpURem) {
                        xtArm64Imm64(ctx.out, (uint64_t)dC, @"x17");
                        [ctx.out appendFormat:@"    msub %@, %@, x17, %@\n", dst, q, x];
                    }
                    [self storeReg:dst intoValue:insn.result.valueId ctx:ctx];
                    break;
                }
                if (haveD && dC >= 2 && ((uint64_t)dC & ((uint64_t)dC - 1)) != 0 &&
                    (W == 8 || W == 16 || W == 32)) {
                    uint64_t M; int aa, s;
                    xtMagicU((uint64_t)dC, W, &M, &aa, &s);
                    NSString *x = [self operandReg:insn.operands[0] intoScratch:@"w16" ctx:ctx];
                    NSString *dst = [self resultReg:insn.result.valueId scratch:@"w16" ctx:ctx];
                    // M → w17 (movz + optional movk for the high half).
                    [ctx.out appendFormat:@"    movz w17, #%llu\n", (unsigned long long)(M & 0xffff)];
                    if (M >> 16) [ctx.out appendFormat:@"    movk w17, #%llu, lsl #16\n", (unsigned long long)((M >> 16) & 0xffff)];
                    // t = mulhu(x, M) = (x*M) >> W, in w15.
                    [ctx.out appendFormat:@"    umull x15, %@, w17\n", x];
                    [ctx.out appendFormat:@"    lsr x15, x15, #%d\n", W];
                    NSString *q;                            // the quotient register
                    if (aa == 0) {
                        q = (insn.opcode == XTIROpUDiv) ? dst : @"w15";
                        [ctx.out appendFormat:@"    lsr %@, w15, #%d\n", q, s];
                    } else {                                 // t + ((x - t) >> 1), then >> (s-1)
                        [ctx.out appendFormat:@"    sub w17, %@, w15\n", x];
                        [ctx.out appendString:@"    lsr w17, w17, #1\n"];
                        [ctx.out appendString:@"    add w15, w15, w17\n"];
                        q = (insn.opcode == XTIROpUDiv) ? dst : @"w15";
                        [ctx.out appendFormat:@"    lsr %@, w15, #%d\n", q, s - 1];
                    }
                    if (insn.opcode == XTIROpURem) {        // r = x - q*d
                        [ctx.out appendFormat:@"    movz w17, #%llu\n", (unsigned long long)((uint64_t)dC & 0xffff)];
                        if ((uint64_t)dC >> 16) [ctx.out appendFormat:@"    movk w17, #%llu, lsl #16\n", (unsigned long long)(((uint64_t)dC >> 16) & 0xffff)];
                        [ctx.out appendFormat:@"    msub %@, %@, w17, %@\n", dst, q, x];
                    }
                    if (![ctx.noCanon containsObject:@(insn.result.valueId)])
                        [self canonicaliseReg:dst toType:insn.result.type ctx:ctx];
                    [self storeReg:dst intoValue:insn.result.valueId ctx:ctx];
                    break;
                }
            }
            // Signed division / remainder by a 32-bit compile-time constant →
            // signed magic multiply (smull + shifts + sign correction).
            if (insn.opcode == XTIROpSDiv || insn.opcode == XTIROpSRem) {
                int64_t dC = 0; BOOL haveD = NO;
                XTIROperand *dv = insn.operands[1];
                if (dv.kind == XTIROperandKindImmI) { dC = dv.intValue; haveD = YES; }
                else if (dv.kind == XTIROperandKindUse) {
                    XTIRType *ct = nil;
                    haveD = xtConstThrough(dv.valueId, ^XTIRInsn *(XTIRValueId v) { return ctx.defOf[@(v)]; }, 0, &dC, &ct);
                }
                int W = (int)(insn.result.type.byteWidth * 8);
                uint64_t adC = dC < 0 ? 0 - (uint64_t)dC : (uint64_t)dC;
                // 64 bits (#309), with smulh.
                if (haveD && W == 64 && adC >= 2 && (adC & (adC - 1)) != 0) {
                    int64_t M; int s;
                    xtMagicS64(dC, &M, &s);
                    NSString *x = [self operandReg:insn.operands[0] intoScratch:@"x16" ctx:ctx];
                    NSString *dst = [self resultReg:insn.result.valueId scratch:@"x16" ctx:ctx];
                    xtArm64Imm64(ctx.out, (uint64_t)M, @"x17");
                    [ctx.out appendFormat:@"    smulh x15, %@, x17\n", x];
                    if (dC > 0 && M < 0) [ctx.out appendFormat:@"    add x15, x15, %@\n", x];
                    if (dC < 0 && M > 0) [ctx.out appendFormat:@"    sub x15, x15, %@\n", x];
                    [ctx.out appendFormat:@"    asr x15, x15, #%d\n", s];
                    NSString *q = (insn.opcode == XTIROpSDiv) ? dst : @"x15";
                    [ctx.out appendFormat:@"    add %@, x15, x15, lsr #63\n", q];
                    if (insn.opcode == XTIROpSRem) {
                        xtArm64Imm64(ctx.out, (uint64_t)dC, @"x17");
                        [ctx.out appendFormat:@"    msub %@, %@, x17, %@\n", dst, q, x];
                    }
                    [self storeReg:dst intoValue:insn.result.valueId ctx:ctx];
                    break;
                }
                if (haveD && W == 32 && adC >= 2 && (adC & (adC - 1)) != 0) {
                    int64_t M; int s;
                    xtMagicS(dC, W, &M, &s);
                    uint32_t Mu = (uint32_t)M;
                    NSString *x = [self operandReg:insn.operands[0] intoScratch:@"w16" ctx:ctx];
                    NSString *dst = [self resultReg:insn.result.valueId scratch:@"w16" ctx:ctx];
                    [ctx.out appendFormat:@"    movz w17, #%u\n", Mu & 0xffff];
                    if (Mu >> 16) [ctx.out appendFormat:@"    movk w17, #%u, lsl #16\n", (Mu >> 16) & 0xffff];
                    // q = mulhs(x, M) = (x*M) >>s 32, in w15.
                    [ctx.out appendFormat:@"    smull x15, %@, w17\n", x];
                    [ctx.out appendString:@"    asr x15, x15, #32\n"];
                    if (dC > 0 && M < 0) [ctx.out appendFormat:@"    add w15, w15, %@\n", x];
                    if (dC < 0 && M > 0) [ctx.out appendFormat:@"    sub w15, w15, %@\n", x];
                    [ctx.out appendFormat:@"    asr w15, w15, #%d\n", s];   // arithmetic post-shift
                    NSString *q = (insn.opcode == XTIROpSDiv) ? dst : @"w15";
                    [ctx.out appendFormat:@"    add %@, w15, w15, lsr #31\n", q];   // + sign bit
                    if (insn.opcode == XTIROpSRem) {        // r = x - q*d
                        uint32_t du = (uint32_t)dC;
                        [ctx.out appendFormat:@"    movz w17, #%u\n", du & 0xffff];
                        if (du >> 16) [ctx.out appendFormat:@"    movk w17, #%u, lsl #16\n", (du >> 16) & 0xffff];
                        [ctx.out appendFormat:@"    msub %@, %@, w17, %@\n", dst, q, x];
                    }
                    if (![ctx.noCanon containsObject:@(insn.result.valueId)])
                        [self canonicaliseReg:dst toType:insn.result.type ctx:ctx];
                    [self storeReg:dst intoValue:insn.result.valueId ctx:ctx];
                    break;
                }
            }
            // Fold a small constant addend/subtrahend into the imm12 form
            // (`add d, a, #imm` / `sub d, a, #imm`) instead of materialising it.
            if (insn.opcode == XTIROpAdd || insn.opcode == XTIROpSub) {
                NSString *immSh = [self imm12ShiftedForOperand:insn.operands[1] ctx:ctx];
                if (immSh) {
                    NSString *sc = [self regName:16 forType:insn.result.type];
                    NSString *ar = [self operandReg:insn.operands[0] intoScratch:sc ctx:ctx];
                    NSString *dr = [self resultReg:insn.result.valueId scratch:sc ctx:ctx];
                    [ctx.out appendFormat:@"    %@ %@, %@, #%@\n",
                        insn.opcode == XTIROpAdd ? @"add" : @"sub", dr, ar, immSh];
                    if (![ctx.noCanon containsObject:@(insn.result.valueId)])
                        [self canonicaliseReg:dr toType:insn.result.type ctx:ctx];
                    [self storeReg:dr intoValue:insn.result.valueId ctx:ctx];
                    break;
                }
                NSNumber *imm = [self imm12ForOperand:insn.operands[1] ctx:ctx];
                if (imm) {
                    // The scratch is SIZED BY THE RESULT TYPE, like the
                    // register-register path below. Hard-coded w16 was
                    // invisible while the u64 loop variable stayed homed
                    // (operandReg returns the X-view home) — but an UNHOMED
                    // one materialised into w16 (truncating it) and emitted
                    // `add x10, w16, #1`, invalid AArch64 that the in-house
                    // assembler used to encode as the silently-wrong X view
                    // (blewit F10's emission half; rd_spike's u32 dodge).
                    NSString *sc = [self regName:16 forType:insn.result.type];
                    NSString *ar = [self operandReg:insn.operands[0] intoScratch:sc ctx:ctx];
                    NSString *dr = [self resultReg:insn.result.valueId scratch:sc ctx:ctx];
                    [ctx.out appendFormat:@"    %@ %@, %@, #%@\n",
                        insn.opcode == XTIROpAdd ? @"add" : @"sub", dr, ar, imm];
                    if (![ctx.noCanon containsObject:@(insn.result.valueId)])
                        [self canonicaliseReg:dr toType:insn.result.type ctx:ctx];
                    [self storeReg:dr intoValue:insn.result.valueId ctx:ctx];
                    break;
                }
            }
            // Fold a bitmask constant into the logical-immediate form
            // (`and/orr/eor d, a, #imm`) instead of building it in a register.
            // A mask like 0x0F0F0F0F cost movz + movk + the op; it is one
            // instruction here.
            if (insn.opcode == XTIROpAnd || insn.opcode == XTIROpOr ||
                insn.opcode == XTIROpXor) {
                int64_t kv = 0;
                BOOL haveK = NO;
                XTIROperand *ro = insn.operands[1];
                if (ro.kind == XTIROperandKindImmI) { kv = ro.intValue; haveK = YES; }
                else if (ro.kind == XTIROperandKindUse) {
                    XTIRInsn *d = ctx.defOf[@(ro.valueId)];
                    if (d && d.opcode == XTIROpConst && d.operands.count >= 1 &&
                        d.operands[0].kind == XTIROperandKindImmI) {
                        kv = d.operands[0].intValue; haveK = YES;
                    }
                }
                int dw = (insn.result.type && insn.result.type.byteWidth == 8) ? 64 : 32;
                if (haveK && arm64LogicalImm((uint64_t)kv, dw)) {
                    NSString *sc = [self regName:16 forType:insn.result.type];
                    NSString *ar = [self operandReg:insn.operands[0] intoScratch:sc ctx:ctx];
                    NSString *dr = [self resultReg:insn.result.valueId scratch:sc ctx:ctx];
                    NSString *mn = insn.opcode == XTIROpAnd ? @"and"
                                 : insn.opcode == XTIROpOr  ? @"orr" : @"eor";
                    uint64_t mask = (dw == 64) ? ~0ULL : 0xFFFFFFFFULL;
                    // Decimal, not hex: the two compilers must emit the same
                    // TEXT, and their printf implementations disagree on how
                    // %llx pads. all-diff caught it as 793/793 arm64 files
                    // differing by `#0x7` against `#0x0000000000000007`.
                    [ctx.out appendFormat:@"    %@ %@, %@, #%llu\n", mn, dr, ar,
                     (unsigned long long)((uint64_t)kv & mask)];
                    if (![ctx.noCanon containsObject:@(insn.result.valueId)])
                        [self canonicaliseReg:dr toType:insn.result.type ctx:ctx];
                    [self storeReg:dr intoValue:insn.result.valueId ctx:ctx];
                    break;
                }
            }
            // Fold a constant shift count into the immediate form
            // (`lsl d, a, #k`). The count's own type is narrow, so the
            // register path below materialised it, homed it to a frame slot
            // and zero-extended it — four instructions for what the hardware
            // takes as one operand. The immediate range is the DESTINATION
            // width: 0..31 for a w view, 0..63 for an x view; anything else
            // falls through to the register path unchanged.
            if (insn.opcode == XTIROpShl || insn.opcode == XTIROpLShr ||
                insn.opcode == XTIROpAShr) {
                // The count is narrowed by lowering, so it usually arrives as a
                // ZExt/SExt/Trunc of the literal rather than a bare Const —
                // follow that chain before giving up.
                NSNumber *cntN = [self imm12ForOperand:insn.operands[1] ctx:ctx];
                if (!cntN) {
                    XTIROperand *co = insn.operands[1];
                    for (int hops = 0; hops < 4 && co && co.kind == XTIROperandKindUse; hops++) {
                        XTIRInsn *cd = ctx.defOf[@(co.valueId)];
                        if (!cd || cd.operands.count < 1) break;
                        if (cd.opcode != XTIROpZExt && cd.opcode != XTIROpSExt &&
                            cd.opcode != XTIROpTrunc) break;
                        co = cd.operands[0];
                        cntN = [self imm12ForOperand:co ctx:ctx];
                        if (cntN) break;
                    }
                }
                NSUInteger dw = (insn.result.type && insn.result.type.byteWidth == 8) ? 64 : 32;
                int64_t k = cntN ? cntN.longLongValue : -1;
                if (cntN && k >= 0 && k < (int64_t)dw) {
                    NSString *sc = [self regName:16 forType:insn.result.type];
                    NSString *ar = [self operandReg:insn.operands[0] intoScratch:sc ctx:ctx];
                    NSString *dr = [self resultReg:insn.result.valueId scratch:sc ctx:ctx];
                    // Same narrow-signed guard the register path carries: a
                    // LOGICAL right shift of a narrow SIGNED value must shift
                    // the value, not the sign-extended register.
                    if (insn.opcode == XTIROpLShr && insn.result.type
                        && XTIRTypeKindIsSigned(insn.result.type.kind)
                        && insn.result.type.byteWidth < 4 && [ar hasPrefix:@"w"]) {
                        NSString *ext = insn.result.type.byteWidth == 1 ? @"uxtb" : @"uxth";
                        [ctx.out appendFormat:@"    %@ w16, %@\n", ext, ar];
                        ar = @"w16";
                    }
                    NSString *mn = insn.opcode == XTIROpShl  ? @"lsl"
                                 : insn.opcode == XTIROpLShr ? @"lsr" : @"asr";
                    [ctx.out appendFormat:@"    %@ %@, %@, #%lld\n", mn, dr, ar, (long long)k];
                    if (![ctx.noCanon containsObject:@(insn.result.valueId)])
                        [self canonicaliseReg:dr toType:insn.result.type ctx:ctx];
                    [self storeReg:dr intoValue:insn.result.valueId ctx:ctx];
                    break;
                }
            }
            // Read operands directly from their home registers when homed
            // (no load); the result targets its home register when homed
            // (no store). w15 is the rem quotient scratch — never a home.
            // (NOT x18: x18 is the platform-reserved register on Darwin and
            // may be clobbered by the kernel at any instruction boundary.)
            // The scratch names are SIZED BY THE RESULT TYPE. They used to be
            // hard-coded w16/w17, which was invisible while every integer was
            // 32-bit or narrower — but a homed i64 value is named `x19`, so the
            // pair emitted `lsl x10, w10, w11`: an X destination fed by W
            // sources, which drops the top half of the operands.
            NSString *scratchA = [self regName:16 forType:insn.result.type];
            NSString *scratchB = [self regName:17 forType:insn.result.type];
            NSString *a = [self operandReg:insn.operands[0] intoScratch:scratchA ctx:ctx];
            NSString *b = [self operandReg:insn.operands[1] intoScratch:scratchB ctx:ctx];
            NSString *d = [self resultReg:insn.result.valueId scratch:scratchA ctx:ctx];
            NSString *mnem;
            switch (insn.opcode) {
                case XTIROpAdd:  mnem = @"add";  break;
                case XTIROpSub:  mnem = @"sub";  break;
                case XTIROpMul:  mnem = @"mul";  break;
                case XTIROpSDiv: mnem = @"sdiv"; break;
                case XTIROpUDiv: mnem = @"udiv"; break;
                case XTIROpAnd:  mnem = @"and";  break;
                case XTIROpOr:   mnem = @"orr";  break;
                case XTIROpXor:  mnem = @"eor";  break;
                case XTIROpShl:  mnem = @"lsl";  break;
                case XTIROpLShr: mnem = @"lsr";  break;
                case XTIROpAShr: mnem = @"asr";  break;
                default: mnem = nil; break;
            }
            if (insn.opcode == XTIROpSRem || insn.opcode == XTIROpURem) {
                // rem = a - (a / b) * b — needs a temp for the quotient.
                NSString *divOp = (insn.opcode == XTIROpSRem) ? @"sdiv" : @"udiv";
                NSString *q = [self regName:15 forType:insn.result.type];
                [ctx.out appendFormat:@"    %@ %@, %@, %@\n", divOp, q, a, b];
                [ctx.out appendFormat:@"    msub %@, %@, %@, %@\n", d, q, b, a];
            } else if (mnem) {
                // A SHIFT names its count in the destination's width: `lsr x0,
                // x1, x2`, never `lsr x0, x1, w2`. The count's own type is
                // narrow (u8), so a homed count arrives as `w19` and the pair
                // assembles only because our own assembler is lax about it —
                // clang rejects it outright. Move it into the X scratch, which
                // also zeroes the top half, exactly what a 0..63 count wants.
                BOOL isShift = (insn.opcode == XTIROpShl ||
                                insn.opcode == XTIROpLShr ||
                                insn.opcode == XTIROpAShr);
                if (isShift && [d hasPrefix:@"x"] && [b hasPrefix:@"w"]) {
                    [ctx.out appendFormat:@"    mov w17, %@\n", b];
                    b = @"x17";
                }
                // A LOGICAL right shift of a narrow SIGNED value must shift the
                // value, not the register. A narrow value is kept sign-extended
                // in its w register (canonicaliseReg), so `lsr` on i16 -28820
                // shifted 0xFFFF8F6C and pulled the extension bits down into the
                // result. Zero-extend to the type's width first. `>>` on a signed
                // type is an AShr, so the only producer of this shape is the
                // rotate expansion (XTIRLowering synthesises `x rol n` as
                // `(x << rn) | (x LShr rev)`) — which is why every i16/i8 rotate
                // disagreed with the other four back ends while u16/u32 were right.
                if (insn.opcode == XTIROpLShr && insn.result.type
                    && XTIRTypeKindIsSigned(insn.result.type.kind)
                    && insn.result.type.byteWidth < 4 && [a hasPrefix:@"w"]) {
                    NSString *ext = insn.result.type.byteWidth == 1 ? @"uxtb" : @"uxth";
                    [ctx.out appendFormat:@"    %@ w16, %@\n", ext, a];
                    a = @"w16";
                }
                [ctx.out appendFormat:@"    %@ %@, %@, %@\n", mnem, d, a, b];
            }
            // Skip the uxtb/uxth when the no-wrap analysis proved this result
            // can't overflow its width (e.g. a loop induction `i += c` bounded by
            // the loop guard) — masked == unmasked, and the mask is off the
            // loop-carried critical path.
            if (![ctx.noCanon containsObject:@(insn.result.valueId)])
                [self canonicaliseReg:d toType:insn.result.type ctx:ctx];
            [self storeReg:d intoValue:insn.result.valueId ctx:ctx];
            break;
        }
        // ── Unary ─────────────────────────────────────────────────
        case XTIROpNeg: {
            if (insn.operands.count < 1 || !insn.result) break;
            // The scratch must be sized to the RESULT: an i64 negate whose
            // result is unhomed used to take `w16` as its destination while its
            // operand arrived in an x register, and `neg w16, x10` is not a
            // legal pair. (The homed case had the mirror of this bug.)
            NSString *s = [self regName:16 forType:insn.result.type];
            NSString *a = [self operandReg:insn.operands[0] intoScratch:s ctx:ctx];
            NSString *d = [self resultReg:insn.result.valueId scratch:s ctx:ctx];
            [ctx.out appendFormat:@"    neg %@, %@\n", d, a];
            [self canonicaliseReg:d toType:insn.result.type ctx:ctx];
            [self storeReg:d intoValue:insn.result.valueId ctx:ctx];
            break;
        }
        case XTIROpNot: {
            if (insn.operands.count < 1 || !insn.result) break;
            NSString *s = [self regName:16 forType:insn.result.type];   // as Neg above
            NSString *a = [self operandReg:insn.operands[0] intoScratch:s ctx:ctx];
            NSString *d = [self resultReg:insn.result.valueId scratch:s ctx:ctx];
            [ctx.out appendFormat:@"    mvn %@, %@\n", d, a];
            [self canonicaliseReg:d toType:insn.result.type ctx:ctx];
            [self storeReg:d intoValue:insn.result.valueId ctx:ctx];
            break;
        }
        // ── Casts ─────────────────────────────────────────────────
        case XTIROpSExt:
        case XTIROpZExt:
        case XTIROpTrunc:
        case XTIROpBitcast: {
            if (insn.operands.count < 1 || !insn.result) break;
            // A pointer is 8 bytes on arm64, so a Ptr→Ptr bitcast
            // (`(Object@)keyPtr`, `(pointer)key`) must move the full
            // 64-bit value — using the 32-bit `w16` truncates the
            // pointer (high word lost), so casts of heap pointers turn
            // into wild addresses (segfault) or, when the truncated
            // value still looks live, a stale/garbage object that gets
            // double-freed. Integer bitcasts (same-width signedness
            // reinterpretation) stay in `w16`.
            BOOL isPtr = (insn.result.type.kind == XTIRTypeKindPtr);
            // …and the SAME argument applies to an i64/u64 result. Scratching a
            // 64-bit widening through `w16` emitted `mov w16, w<src>`, which
            // neither sign-extends nor carries a high half — so the value was
            // SPILLED as four bytes and reloaded as eight, taking whatever sat
            // in the next slot as its top word. `(i64)-5` read back as
            // 4294967291, and an `i32` 1 stored into an i64 ivar read back as
            // 4294967297 when the adjacent word happened to hold 1.
            BOOL wide = isPtr || [self irTypeNeedsXReg:insn.result.type];
            NSString *reg = wide ? @"x16" : @"w16";
            // The SOURCE is loaded at the source's width, not the result's.
            // Sharing one scratch name meant a widening read its operand with
            // `ldr x16` out of a FOUR-byte slot and took the neighbouring word
            // as the high half — a `u32` 2 arrived as 4294967298.
            XTIRType *srcTy0 = (insn.operands[0].kind == XTIROperandKindUse)
                ? [ctx.fn valueForId:insn.operands[0].valueId].type
                : insn.operands[0].type;
            BOOL srcWide = srcTy0 && ([self irTypeNeedsXReg:srcTy0] || srcTy0.byteWidth >= 8);
            NSString *sreg = srcWide ? @"x16" : @"w16";
            // Read the source from its home (or scratch) and write the
            // result into its home (or scratch), fusing the value move with
            // the canonicalising extend into one instruction: a narrow cast
            // becomes `uxth Wd, Wsrc` rather than `mov Wd, Wsrc` + `uxth`.
            NSString *src = [self operandReg:insn.operands[0] intoScratch:sreg ctx:ctx];
            NSString *d = [self resultReg:insn.result.valueId scratch:reg ctx:ctx];
            // Pointers need no canonicalisation (the IR Ptr type carries no
            // scalar width); an integer result either extends (sxtb/uxth/…)
            // or, for I32/U32 / same-width bitcast, is a plain move.
            NSString *ext = isPtr ? nil
                          : [self integerExtendMnemonicForType:insn.result.type];
            // Widening a SIGNED 32-bit value into 64 bits is `sxtw Xd, Wn`.
            // There is no narrower mnemonic for it — the table above answers
            // nil for I32/U32 because at 32 bits no extend is needed — so
            // without this the sign was simply dropped.
            XTIRType *srcTy = srcTy0;
            if (!ext && insn.opcode == XTIROpSExt
                && [self irTypeNeedsXReg:insn.result.type]) {
                if (srcTy && srcTy.byteWidth <= 4 && XTIRTypeKindIsSigned(srcTy.kind))
                    ext = @"sxtw";
            }
            // ZERO-extending 32→64 is a 32-bit `mov`: writing a W register
            // clears the top half of its X, and that IS the zero extension.
            // A 64-bit `mov x,x` copies the source register's stale high bits
            // instead — which is what widening the scratch above did on its
            // own, turning a `u8` mask of 0 into 4294967296.
            BOOL zx32to64 = (!ext && wide && !isPtr
                             && insn.opcode != XTIROpSExt
                             && srcTy && !srcWide && srcTy.byteWidth <= 4
                             && !XTIRTypeKindIsFloating(srcTy.kind));
            // A W destination is the RIGHT instruction here and the WRONG name
            // to spill from: writing Wn zeroes the top of Xn (which is the
            // zero-extension), but `storeReg` sizes the spill from the register
            // name, so `str w16` wrote four bytes into an eight-byte slot that
            // was then reloaded with `ldr x17`. Keep the X name for the store.
            NSString *dStore = d;
            if (zx32to64) {
                if ([d hasPrefix:@"x"]) d = [@"w" stringByAppendingString:[d substringFromIndex:1]];
                if ([src hasPrefix:@"x"]) src = [@"w" stringByAppendingString:[src substringFromIndex:1]];
            }
            // uxtb/uxth only take a W destination (and zeroing it clears the
            // whole X); sxtb/sxth/sxtw take either, and a 64-bit result wants X.
            if (ext && wide && [ext hasPrefix:@"u"] && [d hasPrefix:@"x"])
                d = [@"w" stringByAppendingString:[d substringFromIndex:1]];
            if (ext) {
                // sxtb/uxtb/sxth/uxth read a 32-bit Wn source. When the source
                // value is wider than 4 bytes and homed in an x-register (a
                // pointer / 8-byte value being truncated, e.g. `(u16)&arr[i]`),
                // use its w-view (low 32 bits) — `uxth w,x` is not a legal form.
                if ([src hasPrefix:@"x"])
                    src = [@"w" stringByAppendingString:[src substringFromIndex:1]];
                [ctx.out appendFormat:@"    %@ %@, %@\n", ext, d, src];
            } else if (!ext && insn.opcode == XTIROpTrunc && !wide && srcTy && srcWide) {
                // A 64-bit value truncated to 32 bits is a 32-bit `mov`, written
                // even onto its own register: a 32-bit value's register has a
                // clear top half (a zero extension and the argument moves rely on
                // it), and leaving the source's high word there made
                // `i64 - (u32)x` subtract the whole 64-bit x at -O0. As the port.
                NSString *wd = [d hasPrefix:@"x"] ? [@"w" stringByAppendingString:[d substringFromIndex:1]] : d;
                NSString *ws = [src hasPrefix:@"x"] ? [@"w" stringByAppendingString:[src substringFromIndex:1]] : src;
                [ctx.out appendFormat:@"    mov %@, %@\n", wd, ws];
            } else {
                [self emitMove:d from:src ctx:ctx];
            }
            [self storeReg:dStore intoValue:insn.result.valueId ctx:ctx];
            break;
        }
        // ── Comparison ────────────────────────────────────────────
        case XTIROpICmp: {
            if (insn.operands.count < 2 || !insn.result) break;
            NSString *cond = [self emitCompareForICmp:insn ctx:ctx];
            NSString *d = [self resultReg:insn.result.valueId scratch:@"w16" ctx:ctx];
            [ctx.out appendFormat:@"    cset %@, %@\n", d, cond];
            // Result is Bool — already 0/1, no canonicalisation needed.
            [self storeReg:d intoValue:insn.result.valueId ctx:ctx];
            break;
        }
        // ── Select (cond ? t : f) ─────────────────────────────────
        case XTIROpSelect: {
            if (insn.operands.count < 3 || !insn.result) break;
            // Match register width to the value type — `w` for 1/2/4-byte
            // scalars, `x` for pointers (8 bytes on arm64) and 8-byte
            // integers. A pointer-selecting csel through `w` registers
            // truncates the address to 32 bits and the subsequent deref
            // crashes (the printf `%e` enum-name lookup hit this — a
            // chain of Selects over u8@ values returned bogus pointers).
            // A float/double Select needs the FP bank and `fcsel`: the integer
            // path loaded both candidates with `ldr w…` and selected into a `d`
            // register, which is not even a legal instruction — it failed as
            // "bad reg d9" at assembly. If-conversion produces these from an
            // `if (x < 0.0) x = -x;`, so any float code with a conditional
            // could hit it. Found by the self-hosted float encoder (M5).
            if (XTIRTypeKindIsFloating(insn.result.type.kind)) {
                BOOL dbl = (insn.result.type.kind == XTIRTypeKindF64);
                // d16/d17 ONLY. d15 was used here as the second operand's
                // scratch, and d15 is in the FP HOME pool (d8-d15) — so an
                // F64 Select silently clobbered whatever value was homed
                // there. The note above the pool says d16/d17 stay out
                // because they are the FP scratch; d15 was overlooked, and
                // this is the one site that used it.
                //
                // Three values fit in two registers because fcsel reads both
                // operands before writing: load op2 into d16 and let the
                // result land on top of it.
                NSString *s1 = dbl ? @"d17" : @"s17";
                NSString *s2 = dbl ? @"d16" : @"s16";
                NSString *s0 = dbl ? @"d16" : @"s16";
                // Both candidates in registers already: `fcsel` takes any two FP
                // registers and reads BOTH before writing, so there is nothing to
                // stage — read them where they are and select straight into the
                // result's home. The old form copied both through the fixed
                // s16/s17 scratch and moved the result out: three `fmov` per
                // select, and perlin's octave body has 16 of them, which is most
                // of the 73 extra instructions its inner loop carried against
                // clang's. An operand that is NOT in a register (an immediate, or
                // a value the allocator left in its slot) keeps the old path,
                // which knows the FP immediate forms and owns the scratch.
                NSString *h1 = (insn.operands[1].kind == XTIROperandKindUse &&
                                ctx.homeReg[@(insn.operands[1].valueId)])
                    ? [self homeView:ctx.homeReg[@(insn.operands[1].valueId)]
                             forType:[ctx.fn valueForId:insn.operands[1].valueId].type] : nil;
                NSString *h2 = (insn.operands[2].kind == XTIROperandKindUse &&
                                ctx.homeReg[@(insn.operands[2].valueId)])
                    ? [self homeView:ctx.homeReg[@(insn.operands[2].valueId)]
                             forType:[ctx.fn valueForId:insn.operands[2].valueId].type] : nil;
                BOOL inPlace = (h1 && h2);
                // A fused comparison is emitted HERE, and the select reads its
                // flags: no `cset` at the comparison, no `cmp reg,#0` here. The
                // operand loads below are movz/movk/ldr/fmov, none of which touch
                // the flags, so the `fcsel` still sees them.
                NSString *fcond = nil;
                if (insn.operands[0].kind == XTIROperandKindUse &&
                    [ctx.fusedCmps containsObject:@(insn.operands[0].valueId)]) {
                    XTIRInsn *cmp = ctx.defOf[@(insn.operands[0].valueId)];
                    if (cmp)
                        fcond = (cmp.opcode == XTIROpFCmp) ? [self emitCompareForFCmp:cmp ctx:ctx]
                                                           : [self emitCompareForICmp:cmp ctx:ctx];
                }
                if (fcond && inPlace) {
                    NSString *z0 = [self resultReg:insn.result.valueId scratch:s0 ctx:ctx];
                    [ctx.out appendFormat:@"    fcsel %@, %@, %@, %@\n", z0, h1, h2, fcond];
                    [self storeReg:z0 intoValue:insn.result.valueId ctx:ctx];
                    break;
                }
                if (fcond) {
                    [self loadFPOperand:insn.operands[1] intoReg:s1 double:dbl ctx:ctx];
                    [self loadFPOperand:insn.operands[2] intoReg:s2 double:dbl ctx:ctx];
                    [ctx.out appendFormat:@"    fcsel %@, %@, %@, %@\n", s0, s1, s2, fcond];
                    [self storeReg:s0 intoValue:insn.result.valueId ctx:ctx];
                    break;
                }
                NSString *cr = [self condRegForOperand:insn.operands[0] ctx:ctx];
                [self materialiseOperand:insn.operands[0] intoReg:cr ctx:ctx];
                if (inPlace) {
                    NSString *z0 = [self resultReg:insn.result.valueId scratch:s0 ctx:ctx];
                    [ctx.out appendFormat:@"    cmp %@, #0\n", cr];
                    [ctx.out appendFormat:@"    fcsel %@, %@, %@, ne\n", z0, h1, h2];
                    [self storeReg:z0 intoValue:insn.result.valueId ctx:ctx];
                    break;
                }
                [self loadFPOperand:insn.operands[1] intoReg:s1 double:dbl ctx:ctx];
                [self loadFPOperand:insn.operands[2] intoReg:s2 double:dbl ctx:ctx];
                [ctx.out appendFormat:@"    cmp %@, #0\n", cr];
                [ctx.out appendFormat:@"    fcsel %@, %@, %@, ne\n", s0, s1, s2];
                [self storeReg:s0 intoValue:insn.result.valueId ctx:ctx];
                break;
            }
            BOOL needX = [self irTypeNeedsXReg:insn.result.type];
            // As for the FP select above: a fused comparison is emitted here and
            // the csel reads its flags directly.
            NSString *icond = nil;
            if (insn.operands[0].kind == XTIROperandKindUse &&
                [ctx.fusedCmps containsObject:@(insn.operands[0].valueId)]) {
                XTIRInsn *cmp = ctx.defOf[@(insn.operands[0].valueId)];
                if (cmp)
                    icond = (cmp.opcode == XTIROpFCmp) ? [self emitCompareForFCmp:cmp ctx:ctx]
                                                       : [self emitCompareForICmp:cmp ctx:ctx];
            }
            if (icond) {
                NSString *q1 = [self operandReg:insn.operands[1]
                                    intoScratch:(needX ? @"x17" : @"w17") ctx:ctx];
                NSString *q2 = [self operandReg:insn.operands[2]
                                    intoScratch:(needX ? @"x15" : @"w15") ctx:ctx];
                NSString *q0 = [self resultReg:insn.result.valueId
                                       scratch:(needX ? @"x16" : @"w16") ctx:ctx];
                [ctx.out appendFormat:@"    csel %@, %@, %@, %@\n", q0, q1, q2, icond];
                [self canonicaliseReg:q0 toType:insn.result.type ctx:ctx];
                [self storeReg:q0 intoValue:insn.result.valueId ctx:ctx];
                break;
            }
            NSString *cr = [self condRegForOperand:insn.operands[0] ctx:ctx];
            [self materialiseOperand:insn.operands[0] intoReg:cr ctx:ctx];
            NSString *r1 = [self operandReg:insn.operands[1]
                                intoScratch:(needX ? @"x17" : @"w17") ctx:ctx];
            NSString *r2 = [self operandReg:insn.operands[2]
                                intoScratch:(needX ? @"x15" : @"w15") ctx:ctx];
            [ctx.out appendFormat:@"    cmp %@, #0\n", cr];
            NSString *r0 = [self resultReg:insn.result.valueId
                                   scratch:(needX ? @"x16" : @"w16") ctx:ctx];
            [ctx.out appendFormat:@"    csel %@, %@, %@, ne\n", r0, r1, r2];
            [self canonicaliseReg:r0 toType:insn.result.type ctx:ctx];
            [self storeReg:r0 intoValue:insn.result.valueId ctx:ctx];
            break;
        }
        // ── Phi: realised by predecessor-edge copies; nothing to
        //         emit at the phi's own location.
        case XTIROpPhi:
            break;

        // ── Call (includes banked/cloaked — no-op on arm64) ─────────
        case XTIROpCall:
        case XTIROpCallBanked:
        case XTIROpCallCloaked: {
            if (insn.operands.count < 2) break;
            XTIROperand *callee = insn.operands[0];
            if (callee.kind != XTIROperandKindSym) break;
            XTIRSymbol *sym = [ctx.module symbolForId:callee.symbolId];
            if (!sym) break;
            // Operands: [callee, arg0, arg1, ..., memInput]. AAPCS64:
            // integer/pointer args fill x0..x7 (gpIdx), float/double
            // args fill the independent v0..v7 bank (fpIdx).
            NSUInteger argCount = insn.operands.count >= 2 ? insn.operands.count - 2 : 0;

            // (Hardware sqrt is no longer a name-matched call here — the
            // SqrtIntrinsic IR pass canonicalises sqrt[f] to the FSqrt op, which
            // the case above instruction-selects to a bare `fsqrt`.)

            NSArray *aTypes = [self arm64ArgTypesForInsn:insn from:1 count:argCount ctx:ctx];
            NSInteger vfrom = [self arm64CVariadicFromForInsn:insn ctx:ctx];
            NSArray<NSNumber *> *stkOff = [self arm64ArgStackOffsets:aTypes startGP:0 startFP:0 totalBytes:NULL variadicFrom:vfrom];
            int gpIdx = 0, fpIdx = 0;
            for (NSUInteger i = 0; i < argCount; i++) {
                XTIROperand *a = insn.operands[i + 1];
                XTIRValue *av = (a.kind == XTIROperandKindUse)
                    ? [ctx.fn valueForId:a.valueId] : nil;
                if (av && av.type.kind == XTIRTypeKindAgg) {
                    // By-value aggregate arg (AAPCS): an HFA in v-registers, any
                    // other aggregate in consecutive GP registers — OR, when it
                    // overflows its register bank, copied ENTIRELY onto the
                    // outgoing stack area at its classified offset (bug 20/21).
                    if (stkOff[i].integerValue >= 0) {
                        NSUInteger sz = [self arm64AggSize:av.type.layout];
                        [self emitSpAddr:(NSUInteger)stkOff[i].integerValue into:@"x16" ctx:ctx];
                        [self emitAggCopy:sz
                                frameSlot:[self slotOffsetForValue:a.valueId ctx:ctx]
                                  toFrame:NO ctx:ctx];
                    } else if (![self marshalAggArg:a.valueId type:av.type
                                        gpIdx:&gpIdx fpIdx:&fpIdx ctx:ctx]) continue;
                } else if ([aTypes[i] isKindOfClass:[NSString class]] && stkOff[i].integerValue >= 0) {
                    // A packed half (arm64Half:at:): its two bytes.
                    [self loadValue:a.valueId intoReg:@"s16" ctx:ctx];
                    [ctx.out appendFormat:@"    str h16, [sp, #%ld]\n", (long)stkOff[i].integerValue];
                } else {
                    [self marshalArgOperand:a value:av stackOffset:stkOff[i].integerValue
                                      gpIdx:&gpIdx fpIdx:&fpIdx ctx:ctx];
                }
            }
            // Vararg forward relay (bug 179): a `vaforward` function calling a
            // variadic callee re-passes its OWN incoming tail. Copy a bounded
            // window from the incoming va_list (above this frame) into the
            // outgoing slots that start just past the explicit args. Runs AFTER
            // arg marshalling (x9 free); sema guarantees a forwarder reads no
            // varargs of its own, so its incoming tail is intact.
            if ([self arm64VaForwardRelayForInsn:insn ctx:ctx]) {
                NSUInteger inVa = ctx.frameSize + [self arm64FixedParamStackBytes:ctx];
                NSUInteger tailBase = 0;
                [self arm64ArgStackOffsets:aTypes startGP:0 startFP:0
                                totalBytes:&tailBase variadicFrom:vfrom];
                [ctx.out appendFormat:@"    // vararg forward: relay %lu words #%lu -> #%lu\n",
                 (unsigned long)kArm64VaForwardWords, (unsigned long)inVa, (unsigned long)tailBase];
                for (NSUInteger i = 0; i < kArm64VaForwardWords; i++)
                    [ctx.out appendFormat:@"    ldr x9, [sp, #%lu]\n    str x9, [sp, #%lu]\n",
                     (unsigned long)(inVa + i * 8), (unsigned long)(tailBase + i * 8)];
            }
            // (The fsqrt intrinsic is handled above, before arg marshalling.)
            // >16-byte struct return: pass the result slot in x8 before the call.
            BOOL callSret = [self emitSretSetupIfNeeded:insn ctx:ctx];
            [ctx.out appendFormat:@"    bl _%@\n", sym.name];
            if (insn.result) {
                // AAPCS returns FP in s0/d0; integers/pointers in w0/x0; an
                // aggregate: HFA in v0.., ≤16 B in x0:x1, >16 B non-float via x8.
                if (insn.result.type.kind == XTIRTypeKindAgg) {
                    [self captureAggResult:insn sretUsed:callSret ctx:ctx];
                } else
                if (XTIRTypeKindIsFloating(insn.result.type.kind)) {
                    NSString *fr = [self fregName:0 forType:insn.result.type];
                    [self storeReg:fr intoValue:insn.result.valueId ctx:ctx];
                } else {
                    NSString *destReg = [self regName:0 forType:insn.result.type];
                    if (!([self irTypeNeedsXReg:insn.result.type])) {
                        [self canonicaliseReg:destReg toType:insn.result.type ctx:ctx];
                    }
                    [self storeReg:destReg intoValue:insn.result.valueId ctx:ctx];
                }
            }
            break;
        }
        // ── Branch ───────────────────────────────────────────────
        case XTIROpBranch: {
            if (insn.operands.count < 1) break;
            XTIROperand *tgt = insn.operands[0];
            if (tgt.kind != XTIROperandKindBlock) break;
            [self emitPhiCopiesFrom:block to:tgt.blockRef ctx:ctx];
            [ctx.out appendFormat:@"    b %@\n",
             [self blockLabelForFn:ctx.fn block:tgt.blockRef]];
            break;
        }
        case XTIROpCondBranch: {
            if (insn.operands.count < 3) break;
            XTIROperand *c = insn.operands[0];
            XTIROperand *t = insn.operands[1];
            XTIROperand *f = insn.operands[2];
            // The same for `||` (computeFusionsForCtx decided it): each
            // comparison jumps to the TRUE edge on its own condition, and the
            // FALSE path — reached from both — runs its copies once, on its own
            // stub.
            if (c.kind == XTIROperandKindUse && ctx.fusedOrs[@(c.valueId)]) {
                NSArray<XTIRInsn *> *both = ctx.fusedOrs[@(c.valueId)];
                NSUInteger lbl = ctx.labelCounter++;
                NSString *fnl = ctx.fn.name;
                NSString *L1 = [NSString stringWithFormat:@".L%@_so1_%lu", fnl, (unsigned long)lbl];
                NSString *L2 = [NSString stringWithFormat:@".L%@_so2_%lu", fnl, (unsigned long)lbl];
                for (NSUInteger k = 0; k < 2; k++) {
                    XTIRInsn *d = both[k];
                    NSString *cc = (d.opcode == XTIROpFCmp) ? [self emitCompareForFCmp:d ctx:ctx]
                                                            : [self emitCompareForICmp:d ctx:ctx];
                    [ctx.out appendFormat:@"    b.%@ %@\n", cc, (k == 0 ? L1 : L2)];
                }
                [self emitPhiCopiesFrom:block to:f.blockRef ctx:ctx];
                [ctx.out appendFormat:@"    b %@\n", [self blockLabelForFn:ctx.fn block:f.blockRef]];
                [ctx.out appendFormat:@"%@:\n", L1];
                [self emitPhiCopiesFrom:block to:t.blockRef ctx:ctx];
                [ctx.out appendFormat:@"    b %@\n", [self blockLabelForFn:ctx.fn block:t.blockRef]];
                [ctx.out appendFormat:@"%@:\n", L2];
                [self emitPhiCopiesFrom:block to:t.blockRef ctx:ctx];
                [ctx.out appendFormat:@"    b %@\n", [self blockLabelForFn:ctx.fn block:t.blockRef]];
                break;
            }
            // A fused short-circuit `&&` (computeFusionsForCtx decided it): emit
            // each comparison here and jump to the FALSE edge on its inverse, so
            // the `and`/`uxtb` and the `cmp #0` re-test all go, and the flag test
            // each comparison already made is the one used. The FALSE edge is
            // reached from two places, so its phi copies get their own stub —
            // they run on the false path only, and the hot path pays nothing.
            if (c.kind == XTIROperandKindUse && ctx.fusedAnds[@(c.valueId)]) {
                NSArray<XTIRInsn *> *both = ctx.fusedAnds[@(c.valueId)];
                NSUInteger lbl = ctx.labelCounter++;
                // Namespaced by function: the label counter restarts per function
                // and one assembly unit carries them all, which the assembler
                // (rightly) rejects as a duplicate label rather than silently
                // retargeting a branch.
                NSString *fnl = ctx.fn.name;
                NSString *L1 = [NSString stringWithFormat:@".L%@_sc1_%lu", fnl, (unsigned long)lbl];
                NSString *L2 = [NSString stringWithFormat:@".L%@_sc2_%lu", fnl, (unsigned long)lbl];
                // The comparisons and both edges' copies are built aside
                // first: when neither edge has a copy to make, the stubs would
                // be bare jumps, so the first test goes straight to the FALSE
                // block and the second straight to the TRUE one. A loop's back
                // edge is then one conditional branch, not a conditional exit
                // and a `b` (on a Pi 5 mandel_deep's vector loop runs 21
                // instructions, not 22, and it no longer runs at two speeds by
                // the code laid out before it).
                NSMutableString *hot = ctx.out;
                NSMutableArray<NSString *> *cmps = [NSMutableArray array];
                NSMutableArray<NSString *> *ccs = [NSMutableArray array];
                for (NSUInteger k = 0; k < 2; k++) {
                    XTIRInsn *d = both[k];
                    ctx.out = [NSMutableString string];
                    [ccs addObject:(d.opcode == XTIROpFCmp) ? [self emitCompareForFCmp:d ctx:ctx]
                                                            : [self emitCompareForICmp:d ctx:ctx]];
                    [cmps addObject:ctx.out];
                }
                ctx.out = [NSMutableString string];
                [self emitPhiCopiesFrom:block to:t.blockRef ctx:ctx];
                NSString *tCopies = ctx.out;
                ctx.out = [NSMutableString string];
                [self emitPhiCopiesFrom:block to:f.blockRef ctx:ctx];
                NSString *fCopies = ctx.out;
                ctx.out = hot;
                if (tCopies.length == 0 && fCopies.length == 0) {
                    [ctx.out appendString:cmps[0]];
                    [ctx.out appendFormat:@"    b.%@ %@\n", [self invertCond:ccs[0]],
                     [self blockLabelForFn:ctx.fn block:f.blockRef]];
                    [ctx.out appendString:cmps[1]];
                    [ctx.out appendFormat:@"    b.%@ %@\n", ccs[1],
                     [self blockLabelForFn:ctx.fn block:t.blockRef]];
                    [ctx.out appendFormat:@"    b %@\n", [self blockLabelForFn:ctx.fn block:f.blockRef]];
                    break;
                }
                for (NSUInteger k = 0; k < 2; k++) {
                    [ctx.out appendString:cmps[k]];
                    [ctx.out appendFormat:@"    b.%@ %@\n", [self invertCond:ccs[k]], (k == 0 ? L1 : L2)];
                }
                [ctx.out appendString:tCopies];
                [ctx.out appendFormat:@"    b %@\n", [self blockLabelForFn:ctx.fn block:t.blockRef]];
                [ctx.out appendFormat:@"%@:\n", L1];
                [ctx.out appendString:fCopies];
                [ctx.out appendFormat:@"    b %@\n", [self blockLabelForFn:ctx.fn block:f.blockRef]];
                [ctx.out appendFormat:@"%@:\n", L2];
                [self emitPhiCopiesFrom:block to:f.blockRef ctx:ctx];
                [ctx.out appendFormat:@"    b %@\n", [self blockLabelForFn:ctx.fn block:f.blockRef]];
                break;
            }
            // Fused: the condition is a single-use ICmp from this block — emit
            // the `cmp` (setting the flags) and branch on the condition directly,
            // skipping the materialised 0/1 bool + `cbnz`. The cmp runs first;
            // the phi copies (mov/ldr) don't touch the flags, so they may clobber
            // the cmp's operand scratch afterwards and the b.<cond> still reads
            // the right flags.
            if (c.kind == XTIROperandKindUse &&
                [ctx.fusedCmps containsObject:@(c.valueId)]) {
                XTIRInsn *icmp = ctx.defOf[@(c.valueId)];
                // A float compare: `fcmp`, then the branch on its condition, the
                // inverse (where needed) by condition code, which is exact for
                // the unordered case too (mi/pl, ls/hi, gt/le, ge/lt).
                if (icmp.opcode == XTIROpFCmp) {
                    NSString *fc = [self emitCompareForFCmp:icmp ctx:ctx];
                    if (takenPhiClobbersFallSrc(t.blockRef, f.blockRef, block)) {
                        NSUInteger lbl = ctx.labelCounter++;
                        NSString *Lf = [NSString stringWithFormat:@".L%@_pc_%lu", ctx.fn.name, (unsigned long)lbl];
                        [ctx.out appendFormat:@"    b.%@ %@\n", [self invertCond:fc], Lf];
                        [self emitPhiCopiesFrom:block to:t.blockRef ctx:ctx];
                        [ctx.out appendFormat:@"    b %@\n",
                         [self blockLabelForFn:ctx.fn block:t.blockRef]];
                        [ctx.out appendFormat:@"%@:\n", Lf];
                        [self emitPhiCopiesFrom:block to:f.blockRef ctx:ctx];
                        [ctx.out appendFormat:@"    b %@\n",
                         [self blockLabelForFn:ctx.fn block:f.blockRef]];
                        break;
                    }
                    [self emitPhiCopiesFrom:block to:t.blockRef ctx:ctx];
                    [ctx.out appendFormat:@"    b.%@ %@\n", fc,
                     [self blockLabelForFn:ctx.fn block:t.blockRef]];
                    [self emitPhiCopiesFrom:block to:f.blockRef ctx:ctx];
                    [ctx.out appendFormat:@"    b %@\n",
                     [self blockLabelForFn:ctx.fn block:f.blockRef]];
                    break;
                }
                // `x == 0` / `x != 0` (EQ/NE against an integer/pointer zero) →
                // `cbz`/`cbnz reg, target` directly, eliding the `cmp #0` that
                // gates the branch (the hot loop-control / null-check path). Only
                // when neither out-edge needs phi copies: cbz reads a register
                // (not flags), so an intervening copy could clobber the operand,
                // and the absence also lets the fall-through/inversion peephole
                // collapse it cleanly. Other edges keep the flags-based path.
                NSString *btCond = nil;
                if (ctx.bitTests[@(c.valueId)]) {
                    XTIRInsn *an = ctx.bitTests[@(c.valueId)];
                    NSInteger k = -1; XTIROperand *x = nil;
                    for (NSUInteger q = 0; q < 2; q++) {
                        NSInteger kk = powerOfTwoBit(an.operands[q], ctx);
                        if (kk >= 0 && k < 0) { k = kk; x = an.operands[1 - q]; }
                    }
                    XTIRType *xt = [ctx.fn valueForId:x.valueId].type;
                    BOOL eq = icmp.predicate == XTIRICmpEQ;
                    if (!phiCopiesNeeded(t.blockRef, block) && !phiCopiesNeeded(f.blockRef, block)) {
                        NSString *reg = [self operandReg:x
                            intoScratch:([self irTypeNeedsXReg:xt] ? @"x16" : @"w16") ctx:ctx];
                        [ctx.out appendFormat:@"    %@ %@, #%ld, %@\n", eq ? @"tbz" : @"tbnz", reg, (long)k,
                         [self blockLabelForFn:ctx.fn block:t.blockRef]];
                        [ctx.out appendFormat:@"    b %@\n",
                         [self blockLabelForFn:ctx.fn block:f.blockRef]];
                        break;
                    }
                    // An arm that rejoins: the join's copies first, then the
                    // inverse test to the join, when x has a register those
                    // copies do not write.
                    NSString *xh = ctx.homeReg[@(x.valueId)];
                    if (xh && t.blockRef && t.blockRef == ctx.nextBlock && !phiCopiesNeeded(t.blockRef, block)
                        && armRejoins(t.blockRef, f.blockRef, block) && !copiesWrite(f.blockRef, block, xh, ctx)) {
                        [self emitPhiCopiesFrom:block to:f.blockRef ctx:ctx];
                        [ctx.out appendFormat:@"    %@ %@, #%ld, %@\n", eq ? @"tbnz" : @"tbz",
                         [self homeView:xh forType:xt], (long)k, [self blockLabelForFn:ctx.fn block:f.blockRef]];
                        break;
                    }
                    // Otherwise the flags: tst, and the branch below as for a cmp.
                    NSString *tr = [self operandReg:x
                        intoScratch:([self irTypeNeedsXReg:xt] ? @"x16" : @"w16") ctx:ctx];
                    [ctx.out appendFormat:@"    tst %@, #%llu\n", tr, (unsigned long long)1 << k];
                    btCond = [self condStringForICmpPredicate:icmp.predicate];
                }
                XTIROperand *zval = btCond ? nil : icmpZeroTestValue(icmp, ctx);
                if (zval &&
                    !phiCopiesNeeded(t.blockRef, block) &&
                    !phiCopiesNeeded(f.blockRef, block)) {
                    XTIRType *vt = (zval.kind == XTIROperandKindUse)
                        ? [ctx.fn valueForId:zval.valueId].type : zval.type;
                    NSString *reg = [self operandReg:zval
                        intoScratch:([self irTypeNeedsXReg:vt] ? @"x16" : @"w16") ctx:ctx];
                    XTIRICmpPredicate zp = icmp.predicate;
                    BOOL zeq = zp == XTIRICmpEQ || zp == XTIRICmpULE || zp == XTIRICmpUGE;
                    NSString *mnem = zeq ? @"cbz" : @"cbnz";  // x == 0 → cbz
                    [ctx.out appendFormat:@"    %@ %@, %@\n", mnem, reg,
                     [self blockLabelForFn:ctx.fn block:t.blockRef]];
                    [ctx.out appendFormat:@"    b %@\n",
                     [self blockLabelForFn:ctx.fn block:f.blockRef]];
                    break;
                }
                // A zero test whose other edge leaves the loop through a cold
                // stub: cbz/cbnz to the stub, which makes the copies after the
                // branch has read the register, so no cmp #0 (sort_small's
                // rotated `j > 0` on the Pi 5, 8 instructions an iteration to 7).
                if (zval && t.blockRef && t.blockRef == ctx.nextBlock && !phiCopiesNeeded(t.blockRef, block)
                    && phiCopiesNeeded(f.blockRef, block) && !takenPhiClobbersFallSrc(t.blockRef, f.blockRef, block)
                    && !armRejoins(t.blockRef, f.blockRef, block)
                    && edgeLeavesLoop(ctx.fn, ctx.innerBody, block, f.blockRef)) {
                    XTIRType *vt = (zval.kind == XTIROperandKindUse)
                        ? [ctx.fn valueForId:zval.valueId].type : zval.type;
                    NSString *reg = [self operandReg:zval
                        intoScratch:([self irTypeNeedsXReg:vt] ? @"x16" : @"w16") ctx:ctx];
                    XTIRICmpPredicate zp = icmp.predicate;
                    BOOL zeq = zp == XTIRICmpEQ || zp == XTIRICmpULE || zp == XTIRICmpUGE;
                    NSString *fnl = ctx.fn.name;
                    NSString *Ls = [NSString stringWithFormat:@".L%@_cold_%lu", fnl, (unsigned long)ctx.labelCounter++];
                    // The branch is to f, taken when the test fails.
                    [ctx.out appendFormat:@"    %@ %@, %@\n", zeq ? @"cbnz" : @"cbz", reg, Ls];
                    NSMutableString *hot = ctx.out;
                    ctx.out = [NSMutableString string];
                    [ctx.out appendFormat:@"%@:\n", Ls];
                    [self emitPhiCopiesFrom:block to:f.blockRef ctx:ctx];
                    [ctx.out appendFormat:@"    b %@\n",
                     [self blockLabelForFn:ctx.fn block:f.blockRef]];
                    [ctx.coldStubs appendString:ctx.out];
                    ctx.out = hot;
                    break;
                }
                NSString *cond = btCond ?: [self emitCompareForICmp:icmp ctx:ctx];
                if (takenPhiClobbersFallSrc(t.blockRef, f.blockRef, block)) {
                    // Taken copies would clobber a value the fall copies read;
                    // emit them on the taken path only (invert to skip to fall).
                    XTIRICmpPredicate invp =
                        [self negateICmpPredicate:(XTIRICmpPredicate)icmp.predicate];
                    NSUInteger lbl = ctx.labelCounter++;
                    NSString *Lf = [NSString stringWithFormat:@".L%@_pc_%lu", ctx.fn.name, (unsigned long)lbl];
                    [ctx.out appendFormat:@"    b.%@ %@\n",
                     [self condStringForICmpPredicate:(uint8_t)invp], Lf];
                    [self emitPhiCopiesFrom:block to:t.blockRef ctx:ctx];
                    [ctx.out appendFormat:@"    b %@\n",
                     [self blockLabelForFn:ctx.fn block:t.blockRef]];
                    [ctx.out appendFormat:@"%@:\n", Lf];
                    [self emitPhiCopiesFrom:block to:f.blockRef ctx:ctx];
                    [ctx.out appendFormat:@"    b %@\n",
                     [self blockLabelForFn:ctx.fn block:f.blockRef]];
                    break;
                }
                // The next block is an arm that rejoins the other edge's
                // target (a Select made a branch again, #22): the other
                // edge's copies go before the branch. The phi's register is
                // its own, and the arm's own copy rewrites it, so the arm
                // falls through with no stub.
                if (t.blockRef && t.blockRef == ctx.nextBlock && !phiCopiesNeeded(t.blockRef, block)
                    && phiCopiesNeeded(f.blockRef, block) && armRejoins(t.blockRef, f.blockRef, block)) {
                    [self emitPhiCopiesFrom:block to:f.blockRef ctx:ctx];
                    XTIRICmpPredicate invp =
                        [self negateICmpPredicate:(XTIRICmpPredicate)icmp.predicate];
                    [ctx.out appendFormat:@"    b.%@ %@\n",
                     [self condStringForICmpPredicate:(uint8_t)invp],
                     [self blockLabelForFn:ctx.fn block:f.blockRef]];
                    break;
                }
                // The taken edge is the next block and needs no copies, the
                // other edge does: branch out on the inverse to a stub that
                // makes them, and fall through. A rotated loop's back edge is
                // then the only branch it takes (sort_small's insertion loop
                // on the Pi 5).
                if (t.blockRef && t.blockRef == ctx.nextBlock &&
                    !phiCopiesNeeded(t.blockRef, block) && phiCopiesNeeded(f.blockRef, block)
                    && edgeLeavesLoop(ctx.fn, ctx.innerBody, block, f.blockRef)) {
                    NSString *fnl = ctx.fn.name;
                    NSString *Ls = [NSString stringWithFormat:@".L%@_cold_%lu", fnl, (unsigned long)ctx.labelCounter++];
                    XTIRICmpPredicate invp =
                        [self negateICmpPredicate:(XTIRICmpPredicate)icmp.predicate];
                    [ctx.out appendFormat:@"    b.%@ %@\n",
                     [self condStringForICmpPredicate:(uint8_t)invp], Ls];
                    NSMutableString *hot = ctx.out;
                    ctx.out = [NSMutableString string];
                    [ctx.out appendFormat:@"%@:\n", Ls];
                    [self emitPhiCopiesFrom:block to:f.blockRef ctx:ctx];
                    [ctx.out appendFormat:@"    b %@\n",
                     [self blockLabelForFn:ctx.fn block:f.blockRef]];
                    [ctx.coldStubs appendString:ctx.out];
                    ctx.out = hot;
                    break;
                }
                [self emitPhiCopiesFrom:block to:t.blockRef ctx:ctx];
                [ctx.out appendFormat:@"    b.%@ %@\n", cond,
                 [self blockLabelForFn:ctx.fn block:t.blockRef]];
                [self emitPhiCopiesFrom:block to:f.blockRef ctx:ctx];
                [ctx.out appendFormat:@"    b %@\n",
                 [self blockLabelForFn:ctx.fn block:f.blockRef]];
                break;
            }
            // Phi copies for both successors. Each successor's phi
            // only references this block if it's an immediate
            // predecessor — emitPhiCopiesFrom handles the absence
            // gracefully by finding no matching pair.
            //
            // The taken-edge phi copies use w16/w17 as scratch, so they
            // MUST run before the branch condition is materialised — else
            // the copy clobbers w16 and the `cbnz` tests a stale value.
            // (This is the short-circuit `||`/`&&`/`?:` pattern, where the
            // taken edge feeds a phi a constant; a plain `if` has no edge
            // phi and was unaffected.) Emitting the taken-edge copies
            // unconditionally here is safe UNLESS a taken-edge copy destination
            // is a fall-edge copy source (takenPhiClobbersFallSrc) — then the
            // taken copy must run on the taken path only. Materialise the branch
            // condition into w16 FIRST (so the post-branch copies can clobber
            // w16 freely) and skip to the fall path when the condition is false.
            if (takenPhiClobbersFallSrc(t.blockRef, f.blockRef, block)) {
                NSString *cr = [self condRegForOperand:c ctx:ctx];
                [self materialiseOperand:c intoReg:cr ctx:ctx];
                NSUInteger lbl = ctx.labelCounter++;
                NSString *Lf = [NSString stringWithFormat:@".L%@_pc_%lu", ctx.fn.name, (unsigned long)lbl];
                [ctx.out appendFormat:@"    cbz %@, %@\n", cr, Lf];
                [self emitPhiCopiesFrom:block to:t.blockRef ctx:ctx];
                [ctx.out appendFormat:@"    b %@\n",
                 [self blockLabelForFn:ctx.fn block:t.blockRef]];
                [ctx.out appendFormat:@"%@:\n", Lf];
                [self emitPhiCopiesFrom:block to:f.blockRef ctx:ctx];
                [ctx.out appendFormat:@"    b %@\n",
                 [self blockLabelForFn:ctx.fn block:f.blockRef]];
                break;
            }
            [self emitPhiCopiesFrom:block to:t.blockRef ctx:ctx];
            NSString *cr = [self condRegForOperand:c ctx:ctx];
            [self materialiseOperand:c intoReg:cr ctx:ctx];
            [ctx.out appendFormat:@"    cbnz %@, %@\n", cr,
             [self blockLabelForFn:ctx.fn block:t.blockRef]];
            [self emitPhiCopiesFrom:block to:f.blockRef ctx:ctx];
            [ctx.out appendFormat:@"    b %@\n",
             [self blockLabelForFn:ctx.fn block:f.blockRef]];
            break;
        }
        // ── Return ───────────────────────────────────────────────
        case XTIROpReturn: {
            // Operands: [value, memInput] (value optional). Load
            // the return value into x0/w0 (depending on type) if
            // present, then epilogue.
            BOOL hasValue = insn.operands.count > 1;
            if (hasValue) {
                XTIROperand *vop = insn.operands[0];
                XTIRValue *vv = (vop.kind == XTIROperandKindUse)
                    ? [ctx.fn valueForId:vop.valueId] : nil;
                // AAPCS returns FP in s0/d0. Load the value's slot
                // into the FP return register.
                if (vv && vv.type.kind == XTIRTypeKindAgg) {
                    // Aggregate return, AAPCS: an HFA in v0..v(n-1); a ≤16-byte
                    // aggregate in x0:x1; a >16-byte non-HFA written through the x8
                    // sret pointer the caller passed (stowed in the prologue).
                    XTIRTypeKind ek = XTIRTypeKindVoid;
                    NSUInteger hfa = [self arm64AggHFA:vv.type.layout elemKind:&ek];
                    NSUInteger sz = [self arm64AggSize:vv.type.layout];
                    if (hfa > 0) {
                        NSUInteger esz = (ek == XTIRTypeKindF64) ? 8 : 4;
                        NSString *pfx = (ek == XTIRTypeKindF64) ? @"d" : @"s";
                        for (NSUInteger k = 0; k < hfa; k++)
                            [self loadValue:vop.valueId offset:esz * k
                                    intoReg:[NSString stringWithFormat:@"%@%lu", pfx, (unsigned long)k]
                                        ctx:ctx];
                    } else if (sz > 16 && ctx.sretSaveOffset) {
                        [ctx.out appendFormat:@"    ldr x16, %@\n",
                         [self spMemForOff:ctx.sretSaveOffset reg:@"x16" ctx:ctx]];
                        [self emitAggCopy:sz frameSlot:[self slotOffsetForValue:vop.valueId ctx:ctx]
                                  toFrame:NO ctx:ctx];
                    } else {
                        NSUInteger base = [self slotOffsetForValue:vop.valueId ctx:ctx];
                        [self emitSpAddr:base into:@"x16" ctx:ctx];
                        [ctx.out appendString:@"    ldr x0, [x16]\n"];
                        if (sz > 8) [ctx.out appendString:@"    ldr x1, [x16, #8]\n"];
                    }
                } else if (vv && XTIRTypeKindIsFloating(vv.type.kind)) {
                    NSString *fr = [self fregName:0 forType:vv.type];
                    [self loadValue:vop.valueId intoReg:fr ctx:ctx];
                } else {
                    NSString *reg = vv ? [self regName:0 forType:vv.type] : @"w0";
                    [self materialiseOperand:vop intoReg:reg ctx:ctx];
                }
            }
            // The canary first, while sp still addresses the frame: x16 and
            // x17 are the scratch pair, and the return value is already in
            // x0/d0.
            if (ctx.canaryOff) {
                sArm64CanaryN++;
                [ctx.out appendFormat:@"    ldr x16, %@\n", [self spMemForOff:ctx.canaryOff reg:@"x16" ctx:ctx]];
                [ctx.out appendString:@"    adrp x17, ___xt_stack_guard@PAGE\n"];
                [ctx.out appendString:@"    ldr x17, [x17, ___xt_stack_guard@PAGEOFF]\n"];
                [ctx.out appendString:@"    cmp x16, x17\n"];
                [ctx.out appendFormat:@"    b.eq L%@_canary_%lu\n", ctx.fn.name, (unsigned long)sArm64CanaryN];
                [ctx.out appendString:@"    bl ___xt_stack_fail\n"];
                [ctx.out appendFormat:@"L%@_canary_%lu:\n", ctx.fn.name, (unsigned long)sArm64CanaryN];
            }
            // The caller's DIT back (#1040, rule 6). As the port.
            if (ctx.ditOff) {
                sArm64DitN++;
                [ctx.out appendString:@"    adrp x16, ___xt_has_dit@PAGE\n"];
                [ctx.out appendString:@"    ldrb w16, [x16, ___xt_has_dit@PAGEOFF]\n"];
                [ctx.out appendFormat:@"    cbz w16, L%@_dit_%lu\n", ctx.fn.name, (unsigned long)sArm64DitN];
                [ctx.out appendFormat:@"    ldr x16, %@\n", [self spMemForOff:ctx.ditOff reg:@"x17" ctx:ctx]];
                [ctx.out appendString:@"    msr DIT, x16\n"];
                [ctx.out appendFormat:@"L%@_dit_%lu:\n", ctx.fn.name, (unsigned long)sArm64DitN];
            }
            // Reload the callee-saved registers. This must come AFTER the
            // return value is read (it may itself be homed in one of these
            // registers) and BEFORE the frame teardown.
            [self emitCalleeSaves:ctx.savedRegs base:ctx.saveAreaOffset
                            toBuf:ctx.out restore:YES];
            if (ctx.fn.constantTime || ctx.fn.scrubFrame) {
                // The frame zeroed before it is let go (#1605): a function
                // holding a secret, or a `:constantTime` one, leaves nothing it
                // spilled or stored behind. x29/x30 are read back first; the
                // result is already in x0/x1/d0 and the scrub uses x16/x17.
                if (ctx.maxOutStack <= 504) {
                    [ctx.out appendFormat:@"    ldp x29, x30, [sp, #%lu]\n",
                     (unsigned long)ctx.maxOutStack];
                } else {
                    [ctx.out appendFormat:@"    add x9, sp, #%lu\n", (unsigned long)ctx.maxOutStack];
                    [ctx.out appendString:@"    ldp x29, x30, [x9]\n"];
                }
                [self emitFrameScrubCtx:ctx];
                [self emitSpAdjust:(NSInteger)ctx.frameSize ctx:ctx];
            } else if (ctx.maxOutStack == 0) {
                if (ctx.frameSize <= 504) {
                    [ctx.out appendFormat:@"    ldp x29, x30, [sp], #%lu\n",
                     (unsigned long)ctx.frameSize];
                } else {
                    [ctx.out appendString:@"    ldp x29, x30, [sp]\n"];
                    [self emitSpAdjust:(NSInteger)ctx.frameSize ctx:ctx];
                }
            } else {
                // x29/x30 sit at [sp, #maxOutStack], above the outgoing-args area.
                if (ctx.maxOutStack <= 504) {
                    [ctx.out appendFormat:@"    ldp x29, x30, [sp, #%lu]\n",
                     (unsigned long)ctx.maxOutStack];
                } else {
                    [ctx.out appendFormat:@"    add x9, sp, #%lu\n", (unsigned long)ctx.maxOutStack];
                    [ctx.out appendString:@"    ldp x29, x30, [x9]\n"];
                }
                [self emitSpAdjust:(NSInteger)ctx.frameSize ctx:ctx];
            }
            [ctx.out appendString:@"    ret\n"];
            break;
        }
        case XTIROpUnreachable: {
            [ctx.out appendString:@"    brk #0\n"];
            break;
        }

        // ── Memory primitives ─────────────────────────────────────
        case XTIROpLoad:
        case XTIROpLoadVolatile: {
            // Operands: [pointer, memInput]. Loads sized by the
            // pointer's pointee width.
            if (insn.operands.count < 2 || !insn.result) break;
            // Effective address: a single-use FieldAddr/ElementAddr pointer folds
            // into a fused `[base, #off]` / `[base, idx, lsl #s]` (set below);
            // otherwise the flat-host deref stages it into x16.
            BOOL ldFolded = ctx.foldInfo[@(insn.operands[0].valueId)] != nil;
            if (!ldFolded) [self emitDerefAddrFor:insn.operands[0] ctx:ctx];
            XTIRType *pteType = insn.result.type;
            // Aggregate load: a struct value can't ride a single register.
            // Copy the full arm64-native size from [x16] into the result's
            // slot in 8/4/2/1-byte chunks (a single `ldr x17` dropped every
            // byte past the first 8 — e.g. a 12-byte struct returned only
            // its first 8 bytes).
            if (pteType && pteType.kind == XTIRTypeKindAgg) {
                [self emitAggCopy:[self arm64AggSize:pteType.layout]
                        frameSlot:[self slotOffsetForValue:insn.result.valueId ctx:ctx]
                          toFrame:YES ctx:ctx];
                break;
            }
            NSString *ldrMnem;
            NSString *destReg;
            uint32_t pteWidth = pteType ? pteType.byteWidth : 4;
            BOOL pteSigned = pteType ? XTIRTypeKindIsSigned(pteType.kind) : NO;
            if (pteType && pteType.kind == XTIRTypeKindPtr) {
                ldrMnem = @"ldr"; destReg = @"x17";
            } else if (pteType && XTIRTypeKindIsFloating(pteType.kind)) {
                // An FP load needs an FP scratch. Falling through to w17/x17
                // put the value in a GP register, and the only way back out is
                // through the frame — `ldr w17,[p]; str w17,[slot]; ldr s0,[slot]`
                // where `ldr s0,[p]` was wanted.
                ldrMnem = @"ldr"; destReg = [self fregName:16 forType:pteType];
            } else if (pteWidth >= 8) {
                ldrMnem = @"ldr"; destReg = @"x17";   // F64 / 8-byte
            } else if (pteWidth >= 4) {
                ldrMnem = @"ldr"; destReg = @"w17";
            } else if (pteWidth == 2) {
                ldrMnem = pteSigned ? @"ldrsh" : @"ldrh"; destReg = @"w17";
            } else {
                ldrMnem = pteSigned ? @"ldrsb" : @"ldrb"; destReg = @"w17";
            }
            // Load straight into the result's home register when homed (no
            // store). A float result homed in an FP register turns into a
            // direct `ldr s8/d8, [x16]`; the narrow-int ldrsb/ldrsh paths
            // only fire for GP-homed integers, so the width stays valid.
            // Fold the address first (materialises base→x16, index→x17), then
            // pick the dest. A scratch dest of x17 reuses the index register: the
            // load reads x16/x17 to form the address before writing the result.
            NSString *ldAddr = ldFolded ? [self foldedAddrOperandFor:insn ctx:ctx] : @"[x16]";
            destReg = [self resultReg:insn.result.valueId scratch:destReg ctx:ctx];
            [ctx.out appendFormat:@"    %@ %@, %@\n", ldrMnem, destReg, ldAddr];
            [self storeReg:destReg intoValue:insn.result.valueId ctx:ctx];
            break;
        }
        case XTIROpStore:
        case XTIROpStoreVolatile: {
            // Operands: [pointer, value, memInput].
            if (insn.operands.count < 3) break;
            // Effective address: fold a single-use FieldAddr/ElementAddr pointer
            // into the str's addressing mode (set below), else stage into x16.
            BOOL stFolded = ctx.foldInfo[@(insn.operands[0].valueId)] != nil;
            if (!stFolded) [self emitDerefAddrFor:insn.operands[0] ctx:ctx];
            // Pick the value register width from the value operand's
            // resolved IR type.
            XTIRType *vty = nil;
            XTIROperand *vop = insn.operands[1];
            if (vop.kind == XTIROperandKindUse) {
                XTIRValue *vv = [ctx.fn valueForId:vop.valueId];
                vty = vv.type;
            }
            // Aggregate store: copy the value's full slot to [x16] in
            // 8/4/2/1-byte chunks (a single `str x17` truncated to 8 bytes).
            if (vty && vty.kind == XTIRTypeKindAgg && vop.kind == XTIROperandKindUse) {
                [self emitAggCopy:[self arm64AggSize:vty.layout]
                        frameSlot:[self slotOffsetForValue:vop.valueId ctx:ctx]
                          toFrame:NO ctx:ctx];
                break;
            }
            NSString *valReg;
            NSString *strMnem;
            uint32_t valWidth = vty ? vty.byteWidth : 4;
            if (vty && vty.kind == XTIRTypeKindPtr) {
                valReg = @"x17"; strMnem = @"str";
            } else if (valWidth >= 8) {
                valReg = @"x17"; strMnem = @"str";   // F64 / 8-byte
            } else if (valWidth >= 4) {
                valReg = @"w17"; strMnem = @"str";
            } else if (valWidth == 2) {
                valReg = @"w17"; strMnem = @"strh";
            } else {
                valReg = @"w17"; strMnem = @"strb";
            }
            // Store the value's home register directly when homed (a float
            // home yields a direct `str s8/d8`; strh/strb only fire for
            // narrow GP-homed integers, whose w-view is the right width).
            // When folding, base→x16 and index→x17 are live for the addressing
            // mode, so stage the value in x15/w15 instead to avoid clobbering it.
            // (NOT x18: x18 is the platform-reserved register on Darwin and the
            // kernel may clobber it between the mov and the str.)
            NSString *stAddr = @"[x16]";
            if (stFolded) stAddr = [self foldedAddrOperandFor:insn ctx:ctx];
            // Lever 2: store the zero register for an integer `Const #0` value —
            // no mov/extend/spill, and (when single-use) its def is elided too.
            BOOL valIsZero = insn.operands[1].kind == XTIROperandKindUse &&
                [self isIntZeroConst:ctx.defOf[@(insn.operands[1].valueId)]];
            if (valIsZero) {
                valReg = ((vty && vty.kind == XTIRTypeKindPtr) || valWidth >= 8)
                    ? @"xzr" : @"wzr";
            } else {
                // base→x16 and index→x17 are live for a folded addressing mode,
                // so stage the value in x15/w15 to avoid clobbering it.
                if (stFolded) valReg = [valReg stringByReplacingOccurrencesOfString:@"17" withString:@"15"];
                valReg = [self operandReg:insn.operands[1] intoScratch:valReg ctx:ctx];
            }
            [ctx.out appendFormat:@"    %@ %@, %@\n", strMnem, valReg, stAddr];
            break;
        }
        case XTIROpMemCopy: {
            // Operands: [dst, src, size:ImmI, memInput]. Always route
            // to libc memcpy — saves us from worrying about size
            // categorisation. The IR's caller can introduce a more
            // efficient unrolled form via the optimiser.
            if (insn.operands.count < 4) break;
            [self materialiseOperand:insn.operands[0] intoReg:@"x0" ctx:ctx];
            [self materialiseOperand:insn.operands[1] intoReg:@"x1" ctx:ctx];
            // Count into w2 (zero-extends to x2): a narrow runtime size value
            // would mis-read 8 bytes from its 4-byte slot via x2.
            [self materialiseOperand:insn.operands[2] intoReg:@"w2" ctx:ctx];
            [ctx.out appendString:@"    bl _memcpy\n"];
            break;
        }
        case XTIROpMemSet: {
            // Operands: [dst, byte:U8, size:ImmI, memInput].
            if (insn.operands.count < 4) break;
            [self materialiseOperand:insn.operands[0] intoReg:@"x0" ctx:ctx];
            [self materialiseOperand:insn.operands[1] intoReg:@"w1" ctx:ctx];
            // Count into w2 (zero-extends to x2): see MemCopy.
            [self materialiseOperand:insn.operands[2] intoReg:@"w2" ctx:ctx];
            [ctx.out appendString:@"    bl _memset\n"];
            break;
        }
        case XTIROpAddrOf: {
            // Two operand kinds — symbols (use adrp/add Mach-O dance)
            // and pinned-local Uses (compute sp + slot-offset). The
            // verifier's §12.7 enforces that only these two land
            // here; if a fresh kind appears, fall through to the
            // default "unsupported" comment so triage spots it.
            if (insn.operands.count < 1 || !insn.result) break;
            XTIROperand *op = insn.operands[0];
            // Compute the address straight into the result's home register
            // (no store) when homed.
            NSString *dest = [self resultReg:insn.result.valueId scratch:@"x16" ctx:ctx];
            if (op.kind == XTIROperandKindSym && arm64SymbolIsHeapLarge([ctx.module symbolForId:op.symbolId])) {
                // Its storage's address is in its cell (#646). As the port.
                XTIRSymbol *sym = [ctx.module symbolForId:op.symbolId];
                if (sym.isExternalGlobal) {
                    [ctx.out appendFormat:@"    adrp %@, _%@$xl@GOTPAGE\n", dest, sym.name];
                    [ctx.out appendFormat:@"    ldr %@, [%@, _%@$xl@GOTPAGEOFF]\n", dest, dest, sym.name];
                    [ctx.out appendFormat:@"    ldr %@, [%@]\n", dest, dest];
                } else {
                    [ctx.out appendFormat:@"    adrp %@, _%@$xl@PAGE\n", dest, sym.name];
                    [ctx.out appendFormat:@"    ldr %@, [%@, _%@$xl@PAGEOFF]\n", dest, dest, sym.name];
                }
                [self storeReg:dest intoValue:insn.result.valueId ctx:ctx];
            } else if (op.kind == XTIROperandKindSym) {
                XTIRSymbol *sym = [ctx.module symbolForId:op.symbolId];
                if (!sym) break;
                BOOL external = sym.isExternalGlobal;
                // An external FUNCTION — a body-less prototype resolved at link
                // (objc_msgSend, any -framework/-l symbol) — likewise has no
                // link-time address, so `&fn` must go through the GOT. It's
                // external iff no function of this name is defined in the module
                // (a local function's `&` keeps the direct adrp/add, which works).
                if (!external && sym.kind == XTIRSymbolKindFunction) {
                    BOOL defined = NO;
                    for (XTIRFunction *fn in ctx.module.functions)
                        if ([fn.name isEqualToString:sym.name]) { defined = YES; break; }
                    external = !defined;
                }
                // A large data global (#646): the ELF link lays these after all
                // other data, past where adrp reaches from the code, so its
                // address comes from its GOT slot: over 4 GB (the lowering lets
                // one through only where the target does this), or 1 GiB or more
                // on the ELF targets. As the port's symbolIsLarge.
                // A library's standard-library state another library may carry
                // too (#1696): used through its GOT slot, which dyld points at
                // the copy that wins. As the port's symbolIsExternal.
                if (!external && [sym.attributes[@"interpose"] boolValue])
                    external = YES;
                if (!external && sym.kind == XTIRSymbolKindDataGlobal && sym.globalType.kind == XTIRTypeKindAgg
                    && (sym.globalType.layout.size64 > 0xFFFFFFFFull
                        || (sArm64Aapcs64Abi && sym.globalType.layout.size64 >= 0x40000000ull)))
                    external = YES;
                if (external) {
                    // Defined in ANOTHER module (dylib import — e.g. an imported class's
                    // vtable) or an external function: its address isn't fixed at
                    // static-link time, so take it through the GOT. A direct adrp/add
                    // fails with "target does not have address".
                    [ctx.out appendFormat:@"    adrp %@, _%@@GOTPAGE\n", dest, sym.name];
                    [ctx.out appendFormat:@"    ldr %@, [%@, _%@@GOTPAGEOFF]\n", dest, dest, sym.name];
                } else {
                    [ctx.out appendFormat:@"    adrp %@, _%@@PAGE\n", dest, sym.name];
                    [ctx.out appendFormat:@"    add %@, %@, _%@@PAGEOFF\n", dest, dest, sym.name];
                }
                [self storeReg:dest intoValue:insn.result.valueId ctx:ctx];
            } else if (op.kind == XTIROperandKindUse) {
                // Pinned local: its slot is at sp + slotOffset.
                // `add dest, sp, #<offset>` produces the address.
                NSUInteger offset = [self slotOffsetForValue:op.valueId ctx:ctx];
                [self emitSpAddr:offset into:dest ctx:ctx];
                [self storeReg:dest intoValue:insn.result.valueId ctx:ctx];
            } else {
                [ctx.out appendFormat:@"    // unsupported AddrOf operand kind %d\n",
                 (int)op.kind];
            }
            break;
        }

        // ── Aggregate / field machinery ───────────────────────────
        case XTIROpAggBuild: {
            // Assemble an aggregate value from its field operands: store
            // each field into the result's slot at its arm64FieldOffset.
            // (Multi-return tuples and by-value struct construction.)
            if (!insn.result) break;
            XTIRType *aggTy = insn.result.type;
            if (!aggTy || aggTy.kind != XTIRTypeKindAgg || !aggTy.layout) break;
            NSUInteger base = [self slotOffsetForValue:insn.result.valueId ctx:ctx];
            for (NSUInteger i = 0; i < insn.operands.count; i++) {
                XTIROperand *f = insn.operands[i];
                XTIRValue *fv = (f.kind == XTIROperandKindUse)
                    ? [ctx.fn valueForId:f.valueId] : nil;
                XTIRType *fty = fv ? fv.type : f.type;
                BOOL isPtr = fty && fty.kind == XTIRTypeKindPtr;
                NSUInteger fw = fty ? [self arm64FieldWidth:fty] : 8;
                NSString *reg, *str;
                if (isPtr || fw >= 8)   { reg = @"x17"; str = @"str"; }
                else if (fw >= 4)       { reg = @"w17"; str = @"str"; }
                else if (fw == 2)       { reg = @"w17"; str = @"strh"; }
                else                    { reg = @"w17"; str = @"strb"; }
                [self materialiseOperand:f intoReg:reg ctx:ctx];
                NSUInteger foff = [self arm64FieldOffset:aggTy.layout index:i];
                [self emitSpAddr:base into:@"x16" ctx:ctx];
                // A field past #4095 in a >4KB aggregate overflows the narrow
                // store immediates (finding #13's family) — fold it into x16.
                if (foff > 4095) { [self emitAddImm:@"x16" base:@"x16" offset:foff ctx:ctx]; foff = 0; }
                [ctx.out appendFormat:@"    %@ %@, [x16, #%lu]\n",
                 str, reg, (unsigned long)foff];
            }
            break;
        }
        case XTIROpAggExtract: {
            // Read field #idx out of a source aggregate value's slot.
            if (insn.operands.count < 2 || !insn.result) break;
            XTIROperand *srcOp = insn.operands[0];
            XTIRValue *srcV = (srcOp.kind == XTIROperandKindUse)
                ? [ctx.fn valueForId:srcOp.valueId] : nil;
            XTIRType *aggTy = srcV ? srcV.type : nil;
            if (!aggTy || aggTy.kind != XTIRTypeKindAgg || !aggTy.layout) break;
            NSUInteger idx = (NSUInteger)insn.operands[1].intValue;
            NSUInteger sbase = [self slotOffsetForValue:srcOp.valueId ctx:ctx];
            NSUInteger foff = [self arm64FieldOffset:aggTy.layout index:idx];
            XTIRType *rty = insn.result.type;
            BOOL isPtr = rty && rty.kind == XTIRTypeKindPtr;
            BOOL sgn = rty && XTIRTypeKindIsSigned(rty.kind);
            NSUInteger fw = rty ? [self arm64FieldWidth:rty] : 8;
            NSString *reg, *ld;
            if (isPtr || fw >= 8)   { reg = @"x17"; ld = @"ldr"; }
            else if (fw >= 4)       { reg = @"w17"; ld = @"ldr"; }
            else if (fw == 2)       { reg = @"w17"; ld = sgn ? @"ldrsh" : @"ldrh"; }
            else                    { reg = @"w17"; ld = sgn ? @"ldrsb" : @"ldrb"; }
            [self emitSpAddr:sbase into:@"x16" ctx:ctx];
            // A field past #4095 in a >4KB aggregate overflows the narrow
            // load immediates (finding #13's family) — fold it into x16.
            if (foff > 4095) { [self emitAddImm:@"x16" base:@"x16" offset:foff ctx:ctx]; foff = 0; }
            [ctx.out appendFormat:@"    %@ %@, [x16, #%lu]\n",
             ld, reg, (unsigned long)foff];
            [self storeReg:reg intoValue:insn.result.valueId ctx:ctx];
            break;
        }
        case XTIROpFieldAddr: {
            // Operands: [base:Ptr(Agg(L)), ImmI(field_index)]. Read
            // the field's byteOffset from the layout and emit
            // `add %r, %base, #<offset>`.
            if (insn.operands.count < 2 || !insn.result) break;
            NSString *base = [self operandReg:insn.operands[0] intoScratch:@"x16" ctx:ctx];
            // arm64-native offset: the shared layout's byteOffset is
            // 2-byte-pointer (Atari) based; arm64 uses 8-byte host pointers,
            // so recompute from arm64 field widths (shared helper).
            uint32_t byteOffset = [self arm64FieldByteOffsetForFieldAddr:insn ctx:ctx];
            NSString *dest = [self resultReg:insn.result.valueId scratch:@"x16" ctx:ctx];
            // Safe add: an ivar behind a 32KB array ivar overflows the 12-bit
            // immediate (finding #13).
            [self emitAddImm:dest base:base offset:byteOffset ctx:ctx];
            [self storeReg:dest intoValue:insn.result.valueId ctx:ctx];
            break;
        }
        case XTIROpElementAddr: {
            // Operands: [base:Ptr(T), idx:I16/U16]. Scale idx by
            // sizeof(T) and add to base.
            if (insn.operands.count < 2 || !insn.result) break;
            uint32_t elemSize = [self arm64ElemSizeForElementAddr:insn ctx:ctx];
            // Constant index (e.g. the pointer-IV advance `p + step`, or `p - N`
            // whose negated index folds to a negative constant) → a single
            // immediate add/sub, when the byte offset magnitude fits imm12.
            int64_t kConst;
            if ([self constIndexForElementAddr:insn ctx:ctx value:&kConst] &&
                llabs(kConst) * (int64_t)elemSize <= 4095) {
                int64_t off = kConst * (int64_t)elemSize;
                NSString *base = [self operandReg:insn.operands[0] intoScratch:@"x16" ctx:ctx];
                NSString *dest = [self resultReg:insn.result.valueId scratch:@"x16" ctx:ctx];
                if (off >= 0)
                    [ctx.out appendFormat:@"    add %@, %@, #%lld\n", dest, base, (long long)off];
                else
                    [ctx.out appendFormat:@"    sub %@, %@, #%lld\n", dest, base, (long long)(-off)];
                [self storeReg:dest intoValue:insn.result.valueId ctx:ctx];
                break;
            }
            NSString *base = [self operandReg:insn.operands[0] intoScratch:@"x16" ctx:ctx];
            // The index is a 32-bit (16-bit-valued) subscript. Read it from its
            // home w-register when homed (else load into w17) and fold it into
            // the address with `uxtw` — `add Xd, Xn, Wm, uxtw #shift` both
            // zero-extends the index and scales it, so a homed index needs NO
            // separate `mov`/materialise (the hot-loop case: the index is the
            // induction variable, already in a register).
            // A SIGNED index (e.g. the negated offset from `p - N`) must be
            // SIGN-extended into the 64-bit address — `uxtw` would turn -2 into
            // +0xFFFFFFFE and walk off into a wild address (segfault). A 64-BIT
            // index needs neither: its home view IS an X register, and the
            // W-only `uxtw`/`sxtw` forms are invalid with it (blewit finding
            // #8) — the shifted-register `lsl` form takes the X index whole.
            XTIRValue *idxV = (insn.operands[1].kind == XTIROperandKindUse)
                ? [ctx.fn valueForId:insn.operands[1].valueId] : nil;
            BOOL idx64 = idxV && (idxV.type.kind == XTIRTypeKindI64
                                  || idxV.type.kind == XTIRTypeKindU64
                                  || idxV.type.kind == XTIRTypeKindPtr);
            NSString *idx = [self operandReg:insn.operands[1]
                                 intoScratch:idx64 ? @"x17" : @"w17" ctx:ctx];
            NSString *dest = [self resultReg:insn.result.valueId scratch:@"x16" ctx:ctx];
            NSString *ext = idx64 ? @"lsl"
                          : (idxV && XTIRTypeKindIsSigned(idxV.type.kind)) ? @"sxtw" : @"uxtw";
            if (elemSize == 1) {
                if (idx64)
                    [ctx.out appendFormat:@"    add %@, %@, %@\n", dest, base, idx];
                else
                    [ctx.out appendFormat:@"    add %@, %@, %@, %@\n", dest, base, idx, ext];
            } else if ((elemSize & (elemSize - 1)) == 0) {
                // Power of two — extend and scale.
                unsigned shift = 0;
                for (unsigned v = elemSize; v > 1; v >>= 1) shift++;
                if (shift <= 4 || idx64) {
                    // Extend + scale fused in one add. The extended-register
                    // form's shift field is only valid for [0,4] (×1…×16);
                    // the X-index lsl form reaches 63, so it never splits.
                    [ctx.out appendFormat:@"    add %@, %@, %@, %@ #%u\n", dest, base, idx, ext, shift];
                } else {
                    // Stride ≥ 32 (shift ≥ 5): the fused extend-shift is out of
                    // range, so extend the index into x17 first, then use the
                    // shifted-register add whose lsl reaches 63.
                    [ctx.out appendFormat:@"    %@ x17, %@\n", ext, idx];
                    [ctx.out appendFormat:@"    add %@, %@, x17, lsl #%u\n", dest, base, shift];
                }
            } else {
                // Non-power-of-2 stride: needs a multiply, so widen the index to
                // x17 (sign- or zero-extended per the index type) and madd.
                if (idx64)
                    [ctx.out appendFormat:@"    mov x17, %@\n", idx];
                else
                    [ctx.out appendFormat:@"    %@ x17, %@\n", ext, idx];
                [ctx.out appendFormat:@"    mov x15, #%u\n", (unsigned)elemSize];
                [ctx.out appendFormat:@"    madd %@, x17, x15, %@\n", dest, base];
            }
            [self storeReg:dest intoValue:insn.result.valueId ctx:ctx];
            break;
        }

        // ── IntToPtr / PtrToInt ───────────────────────────────────
        case XTIROpIntToPtr: {
            if (insn.operands.count < 1 || !insn.result) break;
            // The result is the full 64-bit pointer (bug 360). A 64-bit
            // source is read whole. A narrower one is read 32-bit, because
            // its slot's upper 4 bytes are stale, and then extended as its
            // signedness says: a signed source is sign-extended, an unsigned
            // one zero-extended (a write to w<n> clears the top half of
            // x<n>). The Map/Set sentinels `(pointer)0` and `(pointer)1` are
            // small integers and come out as 0 and 1 either way.
            XTIROperand *op = insn.operands[0];
            XTIRType *st = (op.kind == XTIROperandKindUse)
                ? [ctx.fn valueForId:op.valueId].type : op.type;
            BOOL full = st && (st.kind == XTIRTypeKindI64 || st.kind == XTIRTypeKindU64
                               || st.kind == XTIRTypeKindF64 || st.kind == XTIRTypeKindPtr
                               || st.kind == XTIRTypeKindVec);
            NSString *r = full ? @"x16" : @"w16";
            if (op.kind == XTIROperandKindUse) {
                [self loadValue:op.valueId intoReg:r ctx:ctx];
            } else {
                [self materialiseOperand:op intoReg:r ctx:ctx];
            }
            if (!full && st) {
                switch (st.kind) {
                    case XTIRTypeKindI8:   [ctx.out appendString:@"    sxtb x16, w16\n"]; break;
                    case XTIRTypeKindI16:  [ctx.out appendString:@"    sxth x16, w16\n"]; break;
                    case XTIRTypeKindI32:  [ctx.out appendString:@"    sxtw x16, w16\n"]; break;
                    case XTIRTypeKindU8:
                    case XTIRTypeKindBool: [ctx.out appendString:@"    uxtb w16, w16\n"]; break;
                    case XTIRTypeKindU16:  [ctx.out appendString:@"    uxth w16, w16\n"]; break;
                    default: break;
                }
            }
            [self storeReg:@"x16" intoValue:insn.result.valueId ctx:ctx];
            break;
        }
        case XTIROpPtrToInt: {
            if (insn.operands.count < 1 || !insn.result) break;
            [self materialiseOperand:insn.operands[0] intoReg:@"x16" ctx:ctx];
            // No sandbox to un-bias — the pointer value is used as-is, so
            // `(u16)(pointer)N == N` round-trips and the Map/Set tag scheme
            // reads `(pointer)0` as 0 (empty) / `(pointer)1` as 1 (tombstone).
            NSString *destReg = [self regName:16 forType:insn.result.type];
            // Canonicalise to the result width: `(u16)ptr` keeps only the
            // low 16 bits, etc. Without this the result is the full low
            // 32 bits — usually harmless because a call/param boundary
            // re-canonicalises, but when the value is consumed directly
            // (e.g. an inlined comparison `(u16)&p->y == base+2`, where the
            // RHS is uxth'd but the LHS was not) the high bits make an
            // equal pair miscompare.
            [self canonicaliseReg:destReg toType:insn.result.type ctx:ctx];
            [self storeReg:destReg intoValue:insn.result.valueId ctx:ctx];
            break;
        }

        // ── ARC ops (inline refcount sequences) ───────────────────
        //
        // The class instance layout puts the vtable pointer at slot
        // 0 and ivars after; the refcount byte sits one byte before
        // the object pointer (legacy convention — task #18 leaves
        // the explicit allocation to the runtime-support task).
        // Sequence guards against saturating wraparound at 255.
        case XTIROpVTblLoad: {
            // Operands: [receiver, ImmI(slot), memInput] -> fn pointer.
            // Same address computation as VTblDispatch (vtable ptr at
            // [recv, #0]; method at vtbl[slot * 8]) but WITHOUT the call —
            // this is the code word of `&obj.method`.
            //
            // A null receiver must yield 0, not fault: `&nullDelegate.m` has
            // to be falsy rather than a crash, so one `if (h)` covers both
            // "no delegate" and "delegate doesn't implement it". An empty
            // slot already reads back as 0 (the vtable emits `.quad 0`),
            // which is what makes an unimplemented `optional` method falsy.
            if (insn.operands.count < 2 || !insn.result) break;
            XTIROperand *slotOp = insn.operands[1];
            if (slotOp.kind != XTIROperandKindImmI) break;
            [self materialiseOperand:insn.operands[0] intoReg:@"x16" ctx:ctx];
            NSString *fnl = ctx.fn.name;
            NSUInteger lbl = ctx.labelCounter++;
            // x17 = 0, and stays 0 if recv is null.
            [ctx.out appendString:@"    mov x17, #0\n"];
            [ctx.out appendFormat:@"    cbz x16, .L%@_vtblload_done_%lu\n",
                                  fnl, (unsigned long)lbl];
            [ctx.out appendString:@"    ldr x17, [x16]\n"];
            [ctx.out appendFormat:@"    ldr x17, [x17, #%lld]\n",
                                  (long long)(slotOp.intValue * 8)];
            [ctx.out appendFormat:@".L%@_vtblload_done_%lu:\n",
                                  fnl, (unsigned long)lbl];
            [[self class] storeReg:@"x17" intoValue:insn.result.valueId ctx:ctx];
            break;
        }
        case XTIROpProtoLoad: {
            // Operands: [receiver, ImmI(protoId), ImmI(index), memInput] -> fn
            // pointer. `&p.method` through a protocol: the ProtoDispatch walk
            // without the call. A null receiver, a class with no itable and an
            // unimplemented `optional` all give 0, which is what the null test
            // on the result relies on.
            if (insn.operands.count < 3 || !insn.result) break;
            XTIROperand *pidOp = insn.operands[1];
            XTIROperand *idxOp = insn.operands[2];
            if (pidOp.kind != XTIROperandKindImmI || idxOp.kind != XTIROperandKindImmI) break;
            [self materialiseOperand:insn.operands[0] intoReg:@"x16" ctx:ctx];
            NSString *fnl = ctx.fn.name;
            NSUInteger hit = ctx.labelCounter++;
            NSUInteger done = ctx.labelCounter++;
            NSString *doneL = [NSString stringWithFormat:@".L%@_itab_done_%lu", fnl, (unsigned long)done];
            [ctx.out appendString:@"    mov x17, #0\n"];
            [ctx.out appendFormat:@"    cbz x16, %@\n", doneL];
            [ctx.out appendString:@"    ldr x16, [x16]\n"];
            [ctx.out appendString:@"    ldr x16, [x16, #8]\n"];
            [ctx.out appendFormat:@"    cbz x16, %@\n", doneL];
            [self emitItableWalkFor:(uint32_t)pidOp.intValue
                                hit:[NSString stringWithFormat:@".L%@_itab_hit_%lu", fnl, (unsigned long)hit]
                               miss:doneL
                                ctx:ctx];
            [ctx.out appendFormat:@".L%@_itab_hit_%lu:\n", fnl, (unsigned long)hit];
            [ctx.out appendString:@"    ldr x16, [x16, #8]\n"];
            [ctx.out appendFormat:@"    ldr x17, [x16, #%lld]\n", (long long)(idxOp.intValue * 8)];
            [ctx.out appendFormat:@"%@:\n", doneL];
            [[self class] storeReg:@"x17" intoValue:insn.result.valueId ctx:ctx];
            break;
        }
        case XTIROpRetain: {
            // Operands: [pointer, memInput].
            if (insn.operands.count < 2) break;
            [self materialiseOperand:insn.operands[0] intoReg:@"x16" ctx:ctx];
            // Per-function label prefix: ctx.labelCounter resets per
            // function, so a bare `.Lretain_done_N` collides across
            // functions (Mach-O `.L` labels are file-scoped). Qualify
            // with the function name, as the block labels do.
            NSString *fnl = ctx.fn.name;
            NSUInteger lbl = ctx.labelCounter++;
            // Null is one of the small values below: the < 0x10000 test is the
            // null test too.
            // Skip small pointer values (< 64 KB): `(pointer)0`/`(pointer)1`
            // Map/Set sentinels and any non-heap address are not refcounted
            // objects, so touching `[ptr-1]` would fault / corrupt unrelated
            // memory. A real heap object (malloc/`_xtc_new`) is far above
            // 64 KB on the host, so this never skips a live object.
            // Android and arm64 Linux (aapcs64): no tag, an arena below 4 GB,
            // and any pointer below 4 GB out of line. As the port.
            if (sArm64Aapcs64Abi)
                [ctx.out appendFormat:@"    mov x17, #4294967296\n    cmp x16, x17\n    b.lo .L%@_retain_tag_%lu\n", fnl, (unsigned long)lbl];
            else
            {
            [ctx.out appendString:@"    cmp x16, #0x10000\n"];
            [ctx.out appendFormat:@"    b.lo .L%@_retain_done_%lu\n", fnl, (unsigned long)lbl];
            // Bit 63 marks an element of an array of instances (#636 3b): out
            // of line, the runtime finds its array through the arena and counts
            // that. A retain is not a call, so _xtc_retain_tagged_regs keeps
            // every register but x0, which carries the pointer, and x30: both
            // are saved here. Not x16: a call into the runtime dylib goes
            // through a stub, which may use x16 and x17. As the port.
            [ctx.out appendFormat:@"    tbnz x16, #63, .L%@_retain_tag_%lu\n", fnl, (unsigned long)lbl];
            }
            [ctx.coldStubs appendFormat:@".L%@_retain_tag_%lu:\n    str x0, [sp, #-16]!\n    str x30, [sp, #-16]!\n    mov x0, x16\n    bl __xtc_retain_tagged_regs\n    ldr x30, [sp], #16\n    ldr x0, [sp], #16\n    b .L%@_retain_done_%lu\n",
                                        fnl, (unsigned long)lbl, fnl, (unsigned long)lbl];
            // A refcount of ZERO means the object is being DESTROYED: the release
            // that took it to 0 is running dealloc right now. Retaining it here
            // would let the matching release take it back to 0 and dispatch dealloc
            // AGAIN, forever — which is what ANY strong binding of `self` inside a
            // dealloc used to cause (bug 038). A live object always holds at least
            // one reference, so 0 can only mean "already dying", and release has
            // always had the mirror-image guard. This makes the pair symmetric.
            [ctx.out appendString:@"    ldur w17, [x16, #-4]\n"];
            // A count with its top two bits set forwards to an owner (#636): an
            // instance held inside another, or an array element. Out of line,
            // the object becomes the owner (its header holds the distance back
            // at -8) and the tests run again on its count, so the owner is
            // retained. x15 to x17 only, and no call. As the port.
            [ctx.out appendFormat:@".L%@_retain_again_%lu:\n", fnl, (unsigned long)lbl];
            [ctx.out appendFormat:@"    cbz w17, .L%@_retain_done_%lu\n", fnl, (unsigned long)lbl];
            [ctx.out appendString:@"    and w15, w17, w17, lsl #1\n"];
            [ctx.out appendFormat:@"    tbnz w15, #31, .L%@_retain_fwd_%lu\n", fnl, (unsigned long)lbl];
            [ctx.coldStubs appendFormat:@".L%@_retain_fwd_%lu:\n", fnl, (unsigned long)lbl];
            [ctx.coldStubs appendString:@"    ldur w15, [x16, #-8]\n    sub x16, x16, x15\n    ldur w17, [x16, #-4]\n"];
            [ctx.coldStubs appendFormat:@"    b .L%@_retain_again_%lu\n", fnl, (unsigned long)lbl];
            // 32-bit refcount at obj-4, matching the allocator's 40-byte header
            // in src/xtc/support-src/rt.c. It was 16-bit at obj-2, and a u16
            // WRAPS at 65,536 — bugs 025 and 079 were both an object freed
            // while still live because its count went round. That ceiling is
            // reachable: one String retained per lexer token hit it in an
            // ordinary compile. (Before that it was 8-bit and saturated at
            // 255, so an object retained more than 255 times could never be
            // freed at all — heap_retain_wide.)
            if (sArm64ThreadSafeARC) {
                // Threading: the load/add/store below is a data race the moment
                // two threads hold the same object — one increment is lost and
                // the object is freed while still referenced. LDADDLH does the
                // whole read-modify-write atomically; the increment itself needs
                // no ordering (nothing is published BY a retain), but the
                // release bit pairs with the acquire on the release side so a
                // dealloc cannot be reordered ahead of a retain it must observe.
                // The old value is discarded into wzr.
                [ctx.out appendString:@"    sub x16, x16, #4\n"];
                if (sArm64LseAtomics) {
                    [ctx.out appendString:@"    mov w17, #1\n"];
                    [ctx.out appendString:@"    ldaddl w17, wzr, [x16]\n"];
                } else {
                    // No LSE (Android's armv8-a baseline): the same atomic
                    // increment as an exclusive load/store loop. x15/x16/x17
                    // are all reserved scratch, so this needs no spill.
                    [ctx.out appendFormat:@".L%@_rcas_%lu:\n", fnl, (unsigned long)lbl];
                    [ctx.out appendString:@"    ldaxr w17, [x16]\n"];
                    [ctx.out appendString:@"    add w17, w17, #1\n"];
                    [ctx.out appendString:@"    stlxr w15, w17, [x16]\n"];
                    [ctx.out appendFormat:@"    cbnz w15, .L%@_rcas_%lu\n", fnl, (unsigned long)lbl];
                }
            } else {
                [ctx.out appendString:@"    add w17, w17, #1\n"];
                [ctx.out appendString:@"    stur w17, [x16, #-4]\n"];
            }
            [ctx.out appendFormat:@".L%@_retain_done_%lu:\n", fnl, (unsigned long)lbl];
            break;
        }
        case XTIROpRelease:
        case XTIROpAutorelease: {
            // Operands: [pointer, memInput]. Autorelease degrades to
            // immediate Release per IR-SPEC §9.4 — the distinct
            // opcode lets a proper pool land later without retouching
            // every emit site.
            if (insn.operands.count < 2) break;
            [self materialiseOperand:insn.operands[0] intoReg:@"x0" ctx:ctx];
            NSString *fnl = ctx.fn.name;
            NSUInteger lbl = ctx.labelCounter++;
            // Skip small pointer values (< 64 KB) (see Retain): sentinels
            // and non-heap addresses are not refcounted heap objects. Null is
            // one of them.
            if (sArm64Aapcs64Abi)
                [ctx.out appendFormat:@"    mov x17, #4294967296\n    cmp x0, x17\n    b.lo .L%@_release_tag_%lu\n", fnl, (unsigned long)lbl];
            else
            {
            [ctx.out appendString:@"    cmp x0, #0x10000\n"];
            [ctx.out appendFormat:@"    b.lo .L%@_release_done_%lu\n", fnl, (unsigned long)lbl];
            // Bit 63 marks an element of an array of instances (#636 3b): out
            // of line, the runtime releases its array. A release is a call
            // already (it may dealloc), so the pointer goes in x0. As the port.
            [ctx.out appendFormat:@"    tbnz x0, #63, .L%@_release_tag_%lu\n", fnl, (unsigned long)lbl];
            }
            [ctx.coldStubs appendFormat:@".L%@_release_tag_%lu:\n    bl __xtc_release_tagged\n    b .L%@_release_done_%lu\n",
                                        fnl, (unsigned long)lbl, fnl, (unsigned long)lbl];
            // A forwarding count (#636): out of line, the object becomes its
            // owner and the test runs again, so the owner is released. The
            // plain path reads the count anyway; the atomic one reads it first
            // here. As the port.
            [ctx.out appendFormat:@".L%@_release_again_%lu:\n", fnl, (unsigned long)lbl];
            [ctx.out appendString:@"    ldur w17, [x0, #-4]\n"];
            [ctx.out appendString:@"    and w15, w17, w17, lsl #1\n"];
            [ctx.out appendFormat:@"    tbnz w15, #31, .L%@_release_fwd_%lu\n", fnl, (unsigned long)lbl];
            [ctx.coldStubs appendFormat:@".L%@_release_fwd_%lu:\n", fnl, (unsigned long)lbl];
            [ctx.coldStubs appendString:@"    ldur w15, [x0, #-8]\n    sub x0, x0, x15\n"];
            [ctx.coldStubs appendFormat:@"    b .L%@_release_again_%lu\n", fnl, (unsigned long)lbl];
            // 32-bit refcount at obj-4 (see Retain). subs sets the flags;
            // free when it reaches 0.
            if (sArm64ThreadSafeARC) {
                // Threading: atomic decrement, and the dealloc decision is made
                // from the value THIS thread took the count down from, not from
                // a re-read (two threads re-reading would both see 0 and both
                // free). LDADDAL returns the OLD count, so "I was the last
                // reference" is old == 1. It is the whole 32-bit count: a
                // halfword decrement saw the teardown marker 0x80000000,
                // retained to 0x80000001, as old == 1 and ran dealloc again
                // from inside dealloc (bug 608).
                //
                // The acquire half is what makes the dealloc safe: it orders
                // every other thread's writes to the object — made before ITS
                // release — ahead of the destructor's reads. The release half
                // publishes this thread's own writes to whoever frees it.
                [ctx.out appendString:@"    sub x16, x0, #4\n"];
                if (sArm64LseAtomics) {
                    [ctx.out appendString:@"    movn w17, #0\n"];   // -1
                    [ctx.out appendString:@"    ldaddal w17, w17, [x16]\n"];
                    [ctx.out appendString:@"    cmp w17, #1\n"];
                    [ctx.out appendFormat:@"    b.ne .L%@_release_done_%lu\n", fnl, (unsigned long)lbl];
                } else {
                    // No LSE: an exclusive load/store loop. It keeps the NEW
                    // count rather than the old one and tests it against zero —
                    // "I was the last reference" is old == 1, which is new == 0,
                    // and that needs one register fewer than holding both.
                    [ctx.out appendFormat:@".L%@_rcas_%lu:\n", fnl, (unsigned long)lbl];
                    [ctx.out appendString:@"    ldaxr w17, [x16]\n"];
                    [ctx.out appendString:@"    sub w17, w17, #1\n"];
                    [ctx.out appendString:@"    stlxr w15, w17, [x16]\n"];
                    [ctx.out appendFormat:@"    cbnz w15, .L%@_rcas_%lu\n", fnl, (unsigned long)lbl];
                    [ctx.out appendFormat:@"    cbnz w17, .L%@_release_done_%lu\n", fnl, (unsigned long)lbl];
                }
            } else {
            [ctx.out appendString:@"    subs w17, w17, #1\n"];
            [ctx.out appendString:@"    stur w17, [x0, #-4]\n"];
            [ctx.out appendFormat:@"    b.ne .L%@_release_done_%lu\n", fnl, (unsigned long)lbl];
            }
            // Refcount hit zero — dispatch to dealloc helper. The
            // runtime stub (or test harness) provides the body. The
            // double-underscore reflects Mach-O's C-symbol prefix
            // convention: the C function `_xtc_dealloc(void *)`
            // lands as the Mach-O symbol `__xtc_dealloc`.
            [ctx.out appendString:@"    bl __xtc_dealloc\n"];
            [ctx.out appendFormat:@".L%@_release_done_%lu:\n", fnl, (unsigned long)lbl];
            break;
        }

        // ── Weak references — runtime calls ───────────────────────
        case XTIROpWeakRegister: {
            // Operands: [slot, obj, memInput].
            if (insn.operands.count < 3) break;
            [self materialiseOperand:insn.operands[0] intoReg:@"x0" ctx:ctx];
            [self materialiseOperand:insn.operands[1] intoReg:@"x1" ctx:ctx];
            [ctx.out appendString:@"    bl __xtc_weak_register\n"];
            break;
        }
        case XTIROpWeakUnregister: {
            // Operands: [slot, memInput].
            if (insn.operands.count < 2) break;
            [self materialiseOperand:insn.operands[0] intoReg:@"x0" ctx:ctx];
            [ctx.out appendString:@"    bl __xtc_weak_unregister\n"];
            break;
        }
        case XTIROpWeakLoad: {
            // Operands: [slot, memInput]. Result: pointer.
            if (insn.operands.count < 2 || !insn.result) break;
            [self materialiseOperand:insn.operands[0] intoReg:@"x0" ctx:ctx];
            [ctx.out appendString:@"    bl __xtc_weak_load\n"];
            [self storeReg:@"x0" intoValue:insn.result.valueId ctx:ctx];
            break;
        }

        // ── VTable dispatch / indirect call ───────────────────────
        case XTIROpVTblDispatch:
        case XTIROpProtoDispatch: {
            // Operands: [receiver, ImmI(slot), arg0, ..., memInput], or for
            // ProtoDispatch [receiver, ImmI(protoId), ImmI(index), arg0, ...,
            // memInput]. Receiver goes in x0 (the implicit self). Other args
            // follow in x1..x7. Vtable ptr lives at [recv, #0]; the
            // function pointer at vtbl[slot * 8], or for a protocol call in
            // the protocol's table found through the itable.
            BOOL viaItable = (insn.opcode == XTIROpProtoDispatch);
            NSUInteger first = viaItable ? 3 : 2;
            if (insn.operands.count < (viaItable ? 3 : 2)) break;
            XTIROperand *recv = insn.operands[0];
            XTIROperand *slotOp = insn.operands[1];
            if (slotOp.kind != XTIROperandKindImmI) break;
            if (viaItable && insn.operands[2].kind != XTIROperandKindImmI) break;
            [self materialiseOperand:recv intoReg:@"x0" ctx:ctx];
            NSUInteger argCount = insn.operands.count >= first + 1 ? insn.operands.count - (first + 1) : 0;
            // Receiver consumed x0, so the GP counter starts at 1; the
            // FP bank (v0..v7) is independent and starts at 0.
            NSArray *vaTypes = [self arm64ArgTypesForInsn:insn from:first count:argCount ctx:ctx];
            // A protocol call to a variadic requirement says where its tail
            // starts in its calling convention, as a virtual call does (#664);
            // a library build cannot devirtualise one, so it reaches here.
            NSInteger vFrom = [self arm64CVariadicFromForInsn:insn ctx:ctx];
            NSArray<NSNumber *> *vStk = [self arm64ArgStackOffsets:vaTypes startGP:1 startFP:0
                                                         totalBytes:NULL variadicFrom:vFrom];
            int gpIdx = 1, fpIdx = 0;
            for (NSUInteger i = 0; i < argCount; i++) {
                XTIROperand *a = insn.operands[i + first];
                XTIRValue *av = (a.kind == XTIROperandKindUse)
                    ? [ctx.fn valueForId:a.valueId] : nil;
                if (av && av.type.kind == XTIRTypeKindAgg) {
                    // By-value aggregate — a 2-word bound-method `^` (recv, code)
                    // or a struct — in consecutive GP registers, or an HFA in
                    // consecutive v-registers. (A `^` is a pointer pair, never an
                    // HFA, so it stays GP.) One that overflows its register bank
                    // is copied entirely onto the outgoing stack area at its
                    // classified offset, as the direct-call path does.
                    if (vStk[i].integerValue >= 0) {
                        NSUInteger sz = [self arm64AggSize:av.type.layout];
                        [self emitSpAddr:(NSUInteger)vStk[i].integerValue into:@"x16" ctx:ctx];
                        [self emitAggCopy:sz
                                frameSlot:[self slotOffsetForValue:a.valueId ctx:ctx]
                                  toFrame:NO ctx:ctx];
                    } else if (![self marshalAggArg:a.valueId type:av.type
                                               gpIdx:&gpIdx fpIdx:&fpIdx ctx:ctx]) continue;
                } else {
                    [self marshalArgOperand:a value:av stackOffset:vStk[i].integerValue
                                      gpIdx:&gpIdx fpIdx:&fpIdx ctx:ctx];
                }
            }
            // A forwarding method calling a variadic method virtually relays
            // its incoming tail, as the direct-call path does (bug 572).
            if (!viaItable && [self arm64VaForwardRelayForInsn:insn ctx:ctx]) {
                NSUInteger inVa = ctx.frameSize + [self arm64FixedParamStackBytes:ctx];
                NSUInteger tailBase = 0;
                [self arm64ArgStackOffsets:vaTypes startGP:1 startFP:0
                                totalBytes:&tailBase variadicFrom:vFrom];
                [ctx.out appendFormat:@"    // vararg forward: relay %lu words #%lu -> #%lu\n",
                 (unsigned long)kArm64VaForwardWords, (unsigned long)inVa, (unsigned long)tailBase];
                for (NSUInteger i = 0; i < kArm64VaForwardWords; i++)
                    [ctx.out appendFormat:@"    ldr x9, [sp, #%lu]\n    str x9, [sp, #%lu]\n",
                     (unsigned long)(inVa + i * 8), (unsigned long)(tailBase + i * 8)];
            }
            int64_t slotIdx = slotOp.intValue;
            // >16-byte struct return: pass the result slot in x8 before the call.
            BOOL vtSret = [self emitSretSetupIfNeeded:insn ctx:ctx];
            if (viaItable) {
                // A receiver whose class does not answer to the protocol
                // calls 0, as an empty vtable slot does.
                NSString *fnl = ctx.fn.name;
                NSUInteger hit = ctx.labelCounter++;
                NSUInteger miss = ctx.labelCounter++;
                NSUInteger call = ctx.labelCounter++;
                [ctx.out appendString:@"    ldr x16, [x0]\n"];
                [ctx.out appendString:@"    ldr x16, [x16, #8]\n"];
                [ctx.out appendFormat:@"    cbz x16, .L%@_itab_call_%lu\n", fnl, (unsigned long)call];
                [self emitItableWalkFor:(uint32_t)slotOp.intValue
                                    hit:[NSString stringWithFormat:@".L%@_itab_hit_%lu", fnl, (unsigned long)hit]
                                   miss:[NSString stringWithFormat:@".L%@_itab_miss_%lu", fnl, (unsigned long)miss]
                                    ctx:ctx];
                [ctx.out appendFormat:@".L%@_itab_miss_%lu:\n", fnl, (unsigned long)miss];
                [ctx.out appendString:@"    mov x16, #0\n"];
                [ctx.out appendFormat:@"    b .L%@_itab_call_%lu\n", fnl, (unsigned long)call];
                [ctx.out appendFormat:@".L%@_itab_hit_%lu:\n", fnl, (unsigned long)hit];
                [ctx.out appendString:@"    ldr x16, [x16, #8]\n"];
                [ctx.out appendFormat:@"    ldr x16, [x16, #%lld]\n", (long long)(insn.operands[2].intValue * 8)];
                [ctx.out appendFormat:@".L%@_itab_call_%lu:\n", fnl, (unsigned long)call];
            } else {
                [ctx.out appendString:@"    ldr x16, [x0]\n"];
                [ctx.out appendFormat:@"    ldr x16, [x16, #%lld]\n", slotIdx * 8];
            }
            [ctx.out appendString:@"    blr x16\n"];
            if (insn.result) {
                if (insn.result.type.kind == XTIRTypeKindAgg) {
                    // HFA in v0.., ≤16 B in x0:x1, >16 B non-float via the x8 sret.
                    [self captureAggResult:insn sretUsed:vtSret ctx:ctx];
                } else if (XTIRTypeKindIsFloating(insn.result.type.kind)) {
                    [self storeReg:[self fregName:0 forType:insn.result.type]
                          intoValue:insn.result.valueId ctx:ctx];
                } else {
                    NSString *destReg = [self regName:0 forType:insn.result.type];
                    if (!([self irTypeNeedsXReg:insn.result.type])) {
                        [self canonicaliseReg:destReg toType:insn.result.type ctx:ctx];
                    }
                    [self storeReg:destReg intoValue:insn.result.valueId ctx:ctx];
                }
            }
            break;
        }
        case XTIROpCallIndirect: {
            // Operands: [fnPtr, arg0, ..., memInput].
            if (insn.operands.count < 2) break;
            XTIROperand *fp = insn.operands[0];
            [self materialiseOperand:fp intoReg:@"x16" ctx:ctx];
            NSUInteger argCount = insn.operands.count >= 2 ? insn.operands.count - 2 : 0;
            // AAPCS marshalling, mirroring the direct-Call path: GP args in x0..x7,
            // float/double in the independent v0..v7 bank, a by-value aggregate in
            // consecutive GP registers, and an HFA (NSPoint/NSRect passed to a
            // setter) in consecutive v-registers. The fn pointer sits in x16, which
            // no arg touches. (The old loop put every arg in x{i}, so a float arg
            // or an NSRect landed in GP — wrong for a cast msgSend.)
            NSArray *iaTypes = [self arm64ArgTypesForInsn:insn from:1 count:argCount ctx:ctx];
            NSArray<NSNumber *> *iStk = [self arm64ArgStackOffsets:iaTypes startGP:0 startFP:0 totalBytes:NULL];
            int gpIdx = 0, fpIdx = 0;
            for (NSUInteger i = 0; i < argCount; i++) {
                XTIROperand *a = insn.operands[i + 1];
                XTIRValue *av = (a.kind == XTIROperandKindUse)
                    ? [ctx.fn valueForId:a.valueId] : nil;
                if (av && av.type.kind == XTIRTypeKindAgg) {
                    // On the outgoing stack when it overflows its register
                    // bank, as the direct-call path does.
                    if (iStk[i].integerValue >= 0) {
                        NSUInteger sz = [self arm64AggSize:av.type.layout];
                        [self emitSpAddr:(NSUInteger)iStk[i].integerValue into:@"x16" ctx:ctx];
                        [self emitAggCopy:sz
                                frameSlot:[self slotOffsetForValue:a.valueId ctx:ctx]
                                  toFrame:NO ctx:ctx];
                    } else if (![self marshalAggArg:a.valueId type:av.type
                                               gpIdx:&gpIdx fpIdx:&fpIdx ctx:ctx]) continue;
                } else {
                    [self marshalArgOperand:a value:av stackOffset:iStk[i].integerValue
                                      gpIdx:&gpIdx fpIdx:&fpIdx ctx:ctx];
                }
            }
            // >16-byte struct return: pass the result slot in x8 before the call.
            BOOL indSret = [self emitSretSetupIfNeeded:insn ctx:ctx];
            [ctx.out appendString:@"    blr x16\n"];
            if (insn.result) {
                if (insn.result.type.kind == XTIRTypeKindAgg) {
                    // HFA in v0.., ≤16 B in x0:x1, >16 B non-float via the x8 sret.
                    [self captureAggResult:insn sretUsed:indSret ctx:ctx];
                } else if (XTIRTypeKindIsFloating(insn.result.type.kind)) {
                    // AAPCS returns FP in s0/d0, as for a direct Call.
                    [self storeReg:[self fregName:0 forType:insn.result.type]
                         intoValue:insn.result.valueId ctx:ctx];
                } else {
                    NSString *destReg = [self regName:0 forType:insn.result.type];
                    if (!([self irTypeNeedsXReg:insn.result.type])) {
                        [self canonicaliseReg:destReg toType:insn.result.type ctx:ctx];
                    }
                    [self storeReg:destReg intoValue:insn.result.valueId ctx:ctx];
                }
            }
            break;
        }

        // ── Class downcast ────────────────────────────────────────
        //
        // Lowering encodes class_id as the source layout's index in
        // the module's layoutTable. We don't have a "class id" header
        // byte yet (a follow-up task adds one); for now read the
        // vtable pointer and compare against the expected class's
        // vtable address. Matching = same class; failable returns
        // null on mismatch, non-failable traps.
        case XTIROpClassDowncast:
        case XTIROpClassDowncastFailable: {
            if (insn.operands.count < 2 || !insn.result) break;
            [self materialiseOperand:insn.operands[0] intoReg:@"x16" ctx:ctx];
            XTIROperand *idOp = insn.operands[1];
            if (idOp.kind != XTIROperandKindImmI) break;
            NSUInteger lbl = ctx.labelCounter++;
            // For now the downcast is a pass-through: the pointer
            // type carries the target layout, so the verifier and
            // lowering agree on the shape. A proper runtime check
            // lands once the class-header allocator pins the
            // class-id byte.
            (void)idOp;
            if (insn.opcode == XTIROpClassDowncastFailable) {
                NSString *fnl = ctx.fn.name;
                [ctx.out appendFormat:@"    cbz x16, .L%@_downcast_done_%lu\n",
                 fnl, (unsigned long)lbl];
                [ctx.out appendFormat:@".L%@_downcast_done_%lu:\n", fnl, (unsigned long)lbl];
            }
            [self storeReg:@"x16" intoValue:insn.result.valueId ctx:ctx];
            break;
        }

        // ── Inline asm — emit body verbatim ───────────────────────
        // The asm body is whatever the user wrote; on arm64 that means
        // it has to be valid arm64 assembly (clang's integrated
        // assembler is downstream and rejects anything else). Fixtures
        // whose asm is 6502-specific tag `target=xt6502` via xtc-flags
        // so arm64 never sees them.
        //
        // Identifier references planted by lowerAsmBlock as
        // `{{XTLOCAL:<vid>}}` resolve to the local's SP-relative slot
        // (`sp, #N`, without enclosing brackets — the user writes
        // `str w0, [result]` and it becomes `str w0, [sp, #N]`,
        // matching the natural arm64 memory-operand syntax). The xt6502
        // path does the equivalent substitution to a ZP byte address;
        // both backends just plug in wherever the pinned local lives.
        case XTIROpAsm: {
            XTIRConstantId cid = NSNotFound;
            for (XTIROperand *op in insn.operands) {
                if (op.kind == XTIROperandKindConstAgg) {
                    cid = op.constantId; break;
                }
            }
            if (cid == NSNotFound) break;
            XTIRConstant *c = [ctx.module constantForId:cid];
            if (!c.stringBytes) break;
            NSString *text = [[NSString alloc] initWithData:c.stringBytes
                                                    encoding:NSUTF8StringEncoding];
            if (!text) break;
            if ([text containsString:@"{{XTLOCAL:"]) {
                NSRegularExpression *re =
                    [NSRegularExpression regularExpressionWithPattern:@"\\{\\{XTLOCAL:(\\d+)\\}\\}"
                                                              options:0 error:NULL];
                NSMutableString *resolved = [text mutableCopy];
                NSArray<NSTextCheckingResult *> *ms =
                    [re matchesInString:text options:0 range:NSMakeRange(0, text.length)];
                for (NSTextCheckingResult *m in [ms reverseObjectEnumerator]) {
                    XTIRValueId vid = (XTIRValueId)[[text substringWithRange:[m rangeAtIndex:1]] integerValue];
                    NSUInteger off = [self slotOffsetForValue:vid ctx:ctx];
                    // A marker naming no value, or one with no slot (offset 0
                    // is never a local's), would come out as `sp, #0`: the
                    // saved frame pointer and link register, under the user's
                    // asm. Only pinned locals and __self make markers, so this
                    // guards against a compiler bug.
                    if (!ctx.fn.values[@(vid)] || off == 0) {
                        fprintf(stderr, "xcc-cg-arm64: error: unsupported: inline asm local "
                                        "with no slot in '%s'\n", ctx.fn.name.UTF8String);
                        exit(1);
                    }
                    NSString *repl = [NSString stringWithFormat:@"sp, #%lu",
                                       (unsigned long)off];
                    [resolved replaceCharactersInRange:m.range withString:repl];
                }
                text = resolved;
            }
            [ctx.out appendString:@"    // inline asm\n"];
            // A `;` ends a statement (XTAsmStatements); the rest of its line is a comment.
            for (NSString *line in XTAsmStatements(text)) {
                if (line.length == 0) continue;
                [ctx.out appendFormat:@"    %@\n", line];
            }
            [ctx.out appendString:@"    // end inline asm\n"];
            break;
        }

        // ── Banking — no-op on arm64 (single flat address space) ──
        case XTIROpBankSelectFor:
        case XTIROpBankSave:
        case XTIROpBankRestore: {
            // The IR carries banking intent so the 6502 target can
            // act on it; arm64 has nothing to do.
            [ctx.out appendString:@"    nop\n"];
            break;
        }

        // ── Native floating-point ─────────────────────────────────
        // arm64 uses IEEE single (s-reg, F32) / double (d-reg, F64)
        // and native instructions. Operands are SSA Use values held
        // in 8-byte stack slots; ldr/str with an s/d register view
        // copies the right width.
        case XTIROpFAdd: case XTIROpFSub:
        case XTIROpFMul: case XTIROpFDiv: {
            if (insn.operands.count < 2 || !insn.result) break;
            // Half precision (FEAT_FP16): the operands and the result are f16
            // patterns, U16s in core registers (pack-native, float sizes F5a).
            // As the port.
            if (insn.result.type.kind == XTIRTypeKindU16) {
                NSString *mn = insn.opcode == XTIROpFAdd ? @"fadd" : insn.opcode == XTIROpFSub ? @"fsub"
                             : insn.opcode == XTIROpFMul ? @"fmul" : @"fdiv";
                NSString *a = [self operandReg:insn.operands[0] intoScratch:@"w16" ctx:ctx];
                [ctx.out appendFormat:@"    fmov s0, %@\n", a];
                NSString *b = [self operandReg:insn.operands[1] intoScratch:@"w16" ctx:ctx];
                [ctx.out appendFormat:@"    fmov s1, %@\n", b];
                [ctx.out appendFormat:@"    %@ h0, h0, h1\n", mn];
                NSString *d = [self resultReg:insn.result.valueId scratch:@"w16" ctx:ctx];
                [ctx.out appendFormat:@"    fmov %@, s0\n", d];
                [self storeReg:d intoValue:insn.result.valueId ctx:ctx];
                break;
            }
            NSString *s0 = [self fregName:0 forType:insn.result.type];
            NSString *s1 = [self fregName:1 forType:insn.result.type];
            NSString *a = [self operandReg:insn.operands[0] intoScratch:s0 ctx:ctx];
            NSString *b = [self operandReg:insn.operands[1] intoScratch:s1 ctx:ctx];
            NSString *d = [self resultReg:insn.result.valueId scratch:s0 ctx:ctx];
            NSString *mnem;
            switch (insn.opcode) {
                case XTIROpFAdd: mnem = @"fadd"; break;
                case XTIROpFSub: mnem = @"fsub"; break;
                case XTIROpFMul: mnem = @"fmul"; break;
                default:         mnem = @"fdiv"; break;
            }
            [ctx.out appendFormat:@"    %@ %@, %@, %@\n", mnem, d, a, b];
            [self storeReg:d intoValue:insn.result.valueId ctx:ctx];
            break;
        }
        case XTIROpFNeg: {
            if (insn.operands.count < 1 || !insn.result) break;
            NSString *s0 = [self fregName:0 forType:insn.result.type];
            NSString *a = [self operandReg:insn.operands[0] intoScratch:s0 ctx:ctx];
            NSString *d = [self resultReg:insn.result.valueId scratch:s0 ctx:ctx];
            [ctx.out appendFormat:@"    fneg %@, %@\n", d, a];
            [self storeReg:d intoValue:insn.result.valueId ctx:ctx];
            break;
        }
        case XTIROpFSqrt: {
            // Hardware square root — reads/writes the fp register directly, no
            // ABI marshalling. The SqrtIntrinsic IR pass canonicalised the libm
            // sqrt[f] call to this op; the backend just selects the instruction.
            if (insn.operands.count < 1 || !insn.result) break;
            if (insn.result.type.kind == XTIRTypeKindU16) {   // an f16 pattern
                NSString *a = [self operandReg:insn.operands[0] intoScratch:@"w16" ctx:ctx];
                [ctx.out appendFormat:@"    fmov s0, %@\n", a];
                [ctx.out appendString:@"    fsqrt h0, h0\n"];
                NSString *d = [self resultReg:insn.result.valueId scratch:@"w16" ctx:ctx];
                [ctx.out appendFormat:@"    fmov %@, s0\n", d];
                [self storeReg:d intoValue:insn.result.valueId ctx:ctx];
                break;
            }
            NSString *s0 = [self fregName:0 forType:insn.result.type];
            NSString *a = [self operandReg:insn.operands[0] intoScratch:s0 ctx:ctx];
            NSString *d = [self resultReg:insn.result.valueId scratch:s0 ctx:ctx];
            [ctx.out appendFormat:@"    fsqrt %@, %@\n", d, a];
            [self storeReg:d intoValue:insn.result.valueId ctx:ctx];
            break;
        }
        case XTIROpFCmp: {
            if (insn.operands.count < 2 || !insn.result) break;
            NSString *cond = [self emitCompareForFCmp:insn ctx:ctx];
            NSString *d = [self resultReg:insn.result.valueId scratch:@"w16" ctx:ctx];
            [ctx.out appendFormat:@"    cset %@, %@\n", d, cond];
            [self storeReg:d intoValue:insn.result.valueId ctx:ctx];
            break;
        }
        case XTIROpSIToFp: case XTIROpUIToFp: {
            if (insn.operands.count < 1 || !insn.result) break;
            // The scratch at the operand's width: a 64-bit operand in a frame
            // slot was loaded into w16, and only its low half converted
            // (2026-10-25: a u64 total of 8779000000 printed as 189065408,
            // once a par block in the loop spilled it).
            XTIROperand *so = insn.operands[0];
            XTIRType *st = so.kind == XTIROperandKindUse ? [ctx.fn valueForId:so.valueId].type : so.type;
            NSString *a = [self operandReg:so intoScratch:(st.byteWidth >= 8 ? @"x16" : @"w16") ctx:ctx];
            NSString *dst = [self resultReg:insn.result.valueId
                                    scratch:[self fregName:0 forType:insn.result.type]
                                        ctx:ctx];
            [ctx.out appendFormat:@"    %@ %@, %@\n",
             (insn.opcode == XTIROpSIToFp) ? @"scvtf" : @"ucvtf", dst, a];
            [self storeReg:dst intoValue:insn.result.valueId ctx:ctx];
            break;
        }
        case XTIROpFpToSI: case XTIROpFpToUI: {
            if (insn.operands.count < 1 || !insn.result) break;
            XTIRValue *av = [ctx.fn valueForId:insn.operands[0].valueId];
            NSString *src = [self operandReg:insn.operands[0]
                                 intoScratch:[self fregName:0 forType:av.type] ctx:ctx];
            BOOL toSigned = (insn.opcode == XTIROpFpToSI);
            // UNCHECKED (C's casts, and xc's conversions the float-range pass
            // proved in range, #23): the convert writes the result's own
            // register at its width (#22: perlin's (unsigned)x was fcvtzu x16
            // then a copy). As the port.
            if (insn.predicate == XTIRConvUnchecked) {
                NSUInteger uw = insn.result.type.byteWidth;
                NSString *d = [self resultReg:insn.result.valueId
                                      scratch:(uw >= 8 ? @"x16" : @"w16") ctx:ctx];
                [ctx.out appendFormat:@"    %@ %@, %@\n", toSigned ? @"fcvtzs" : @"fcvtzu", d, src];
                [self canonicaliseReg:d toType:insn.result.type ctx:ctx];
                [self storeReg:d intoValue:insn.result.valueId ctx:ctx];
                break;
            }
            NSUInteger w = insn.result.type.byteWidth;
            // An out-of-range conversion saturates to the type's end, NaN gives
            // 0 (owner, 2026-12-01): fcvtz does exactly that at 32 and 64 bits;
            // an 8- or 16-bit result clamps the 32-bit one to its range. As the
            // port.
            BOOL narrow = w < 8;
            [ctx.out appendFormat:@"    %@ %@, %@\n",
             toSigned ? @"fcvtzs" : @"fcvtzu", narrow ? @"w16" : @"x16", src];
            if (narrow && w < 4) {
                int hi = toSigned ? (w == 1 ? 127 : 32767) : (w == 1 ? 255 : 65535);
                [ctx.out appendFormat:@"    mov w17, #%d\n    cmp w16, w17\n    csel w16, w17, w16, %@\n", hi, toSigned ? @"gt" : @"hi"];
                if (toSigned)
                    [ctx.out appendFormat:@"    mov w17, #%d\n    cmp w16, w17\n    csel w16, w17, w16, lt\n", w == 1 ? -128 : -32768];
            }
            // A 64-bit result must be STORED from x16 — passing w16 for it wrote
            // only the low 32 bits, which is the other half of bug 173.
            NSString *outReg = (w >= 8) ? @"x16" : @"w16";
            [self canonicaliseReg:outReg toType:insn.result.type ctx:ctx];
            [self storeReg:outReg intoValue:insn.result.valueId ctx:ctx];
            break;
        }
        case XTIROpFpExt: case XTIROpFpTrunc: {
            if (insn.operands.count < 1 || !insn.result) break;
            XTIRValue *av = [ctx.fn valueForId:insn.operands[0].valueId];
            // An f16 pattern (a U16) to or from f32/f64: the half-precision
            // fcvt, through h0/h1 (pack-native, float sizes F5a). As the port.
            if (av.type.kind == XTIRTypeKindU16) {
                NSString *a = [self operandReg:insn.operands[0] intoScratch:@"w16" ctx:ctx];
                [ctx.out appendFormat:@"    fmov s0, %@\n", a];
                NSString *dst = [self resultReg:insn.result.valueId
                                        scratch:[self fregName:1 forType:insn.result.type]
                                            ctx:ctx];
                [ctx.out appendFormat:@"    fcvt %@, h0\n", dst];
                [self storeReg:dst intoValue:insn.result.valueId ctx:ctx];
                break;
            }
            if (insn.result.type.kind == XTIRTypeKindU16) {
                NSString *src = [self operandReg:insn.operands[0]
                                     intoScratch:[self fregName:0 forType:av.type] ctx:ctx];
                [ctx.out appendFormat:@"    fcvt h1, %@\n", src];
                NSString *d = [self resultReg:insn.result.valueId scratch:@"w16" ctx:ctx];
                [ctx.out appendFormat:@"    fmov %@, s1\n", d];
                [self storeReg:d intoValue:insn.result.valueId ctx:ctx];
                break;
            }
            NSString *src = [self operandReg:insn.operands[0]
                                 intoScratch:[self fregName:0 forType:av.type] ctx:ctx];
            NSString *dst = [self resultReg:insn.result.valueId
                                    scratch:[self fregName:1 forType:insn.result.type]
                                        ctx:ctx];
            [ctx.out appendFormat:@"    fcvt %@, %@\n", dst, src];
            [self storeReg:dst intoValue:insn.result.valueId ctx:ctx];
            break;
        }

        // ── SIMD (arm64 vectorizer) ───────────────────────────────
        case XTIROpVLoad: {       // operands: [ptr, mem]
            if (insn.operands.count < 1 || !insn.result) break;
            // Fold a constant-index ElementAddr base into `[base, #imm]` (pointer-IV
            // unrolled copy); else address through the materialised pointer.
            NSString *addr = ctx.foldInfo[@(insn.operands[0].valueId)]
                ? [self foldedAddrOperandFor:insn ctx:ctx]
                : [NSString stringWithFormat:@"[%@]", [self operandReg:insn.operands[0] intoScratch:@"x16" ctx:ctx]];
            NSUInteger n = [self vecIndexForValue:insn.result.valueId ctx:ctx];
            [ctx.out appendFormat:@"    ldr %@%lu, %@\n", [self vecAccessBytes:insn ctx:ctx] == 8 ? @"d" : @"q",
             (unsigned long)n, addr];
            break;
        }
        case XTIROpVStore: {      // operands: [ptr, vec, mem]
            if (insn.operands.count < 2 || insn.operands[1].kind != XTIROperandKindUse) break;
            NSString *addr = ctx.foldInfo[@(insn.operands[0].valueId)]
                ? [self foldedAddrOperandFor:insn ctx:ctx]
                : [NSString stringWithFormat:@"[%@]", [self operandReg:insn.operands[0] intoScratch:@"x16" ctx:ctx]];
            NSUInteger v = [self vecIndexForValue:insn.operands[1].valueId ctx:ctx];
            [ctx.out appendFormat:@"    str %@%lu, %@\n", [self vecAccessBytes:insn ctx:ctx] == 8 ? @"d" : @"q",
             (unsigned long)v, addr];
            break;
        }
        case XTIROpVSplat: {      // operands: [scalar] — broadcast to all lanes
            if (insn.operands.count < 1 || !insn.result) break;
            NSString *arr = [self neonArrFor:insn.result.type.pointeeType];
            NSUInteger n = [self vecIndexForValue:insn.result.valueId ctx:ctx];
            NSArray *la = ctx.laneAddr[@(insn.result.valueId)];
            if (la) {
                // A lane group's leader: the four elements in one load.
                NSString *b = [self operandReg:la[0] intoScratch:@"x16" ctx:ctx];
                long off = [la[1] longValue];
                if (off >= 0 && off % 16 == 0)
                    [ctx.out appendFormat:@"    ldr q%lu, [%@, #%ld]\n", (unsigned long)n, b, off];
                else
                    [ctx.out appendFormat:@"    ldur q%lu, [%@, #%ld]\n", (unsigned long)n, b, off];
                break;
            }
            NSString *s = [self operandReg:insn.operands[0] intoScratch:@"w16" ctx:ctx];
            // A FLOAT scalar has no `dup <Vd>.<T>, <Sn>` form — the DUP element
            // encoding takes a VECTOR element source, so it is `dup vN.4s,
            // vM.s[0]`. (The in-house assembler refused the s-register form.)
            XTIRType* lane = insn.result.type.pointeeType;
            if (lane && XTIRTypeKindIsFloating(lane.kind) &&
                ([s hasPrefix:@"s"] || [s hasPrefix:@"d"]))
                {
                NSString* vn = [@"v" stringByAppendingString:[s substringFromIndex:1]];
                NSString* elt = [s hasPrefix:@"d"] ? @"d" : @"s";
                [ctx.out appendFormat:@"    dup v%lu.%@, %@.%@[0]\n",
                 (unsigned long)n, arr, vn, elt];
                break;
                }
            [ctx.out appendFormat:@"    dup v%lu.%@, %@\n", (unsigned long)n, arr, s];
            break;
        }
        case XTIROpVAdd: case XTIROpVSub: case XTIROpVMul:
        case XTIROpVAnd: case XTIROpVOr:  case XTIROpVXor: {
            if (insn.operands.count < 2 || !insn.result ||
                insn.operands[0].kind != XTIROperandKindUse ||
                insn.operands[1].kind != XTIROperandKindUse) break;
            BOOL bitwise = (insn.opcode == XTIROpVAnd || insn.opcode == XTIROpVOr ||
                            insn.opcode == XTIROpVXor);
            XTIRType *lane = insn.result.type.pointeeType;
            BOOL flt = lane && XTIRTypeKindIsFloating(lane.kind);
            NSString *arr = bitwise ? @"16b" : [self neonArrFor:lane];
            NSString *mnem = (insn.opcode == XTIROpVAdd) ? (flt ? @"fadd" : @"add") :
                             (insn.opcode == XTIROpVSub) ? (flt ? @"fsub" : @"sub") :
                             (insn.opcode == XTIROpVMul) ? (flt ? @"fmul" : @"mul") :
                             (insn.opcode == XTIROpVAnd) ? @"and" :
                             (insn.opcode == XTIROpVOr)  ? @"orr" : @"eor";
            NSUInteger a = [self vecIndexForValue:insn.operands[0].valueId ctx:ctx];
            NSUInteger b = [self vecIndexForValue:insn.operands[1].valueId ctx:ctx];
            NSUInteger d = [self vecIndexForValue:insn.result.valueId ctx:ctx];
            NSNumber *la = insn.opcode == XTIROpVMul ? ctx.laneOf[@(insn.operands[0].valueId)] : nil;
            NSNumber *lb = insn.opcode == XTIROpVMul ? ctx.laneOf[@(insn.operands[1].valueId)] : nil;
            if (lb || la) {
                // One factor is a lane of a group's vector: multiply by element.
                NSUInteger v = lb ? a : b, g = lb ? b : a;
                [ctx.out appendFormat:@"    %@ v%lu.%@, v%lu.%@, v%lu.s[%@]\n",
                 mnem, (unsigned long)d, arr, (unsigned long)v, arr, (unsigned long)g, lb ?: la];
                break;
            }
            [ctx.out appendFormat:@"    %@ v%lu.%@, v%lu.%@, v%lu.%@\n",
             mnem, (unsigned long)d, arr, (unsigned long)a, arr, (unsigned long)b, arr];
            break;
        }
        case XTIROpVDiv: {   // lane-wise float divide (f32/f64 lanes)
            if (insn.operands.count < 2 || !insn.result ||
                insn.operands[0].kind != XTIROperandKindUse ||
                insn.operands[1].kind != XTIROperandKindUse) break;
            XTIRType *lane = insn.result.type.pointeeType;
            if (!lane || !XTIRTypeKindIsFloating(lane.kind)) break;
            NSString *arr = [self neonArrFor:lane];
            NSUInteger a = [self vecIndexForValue:insn.operands[0].valueId ctx:ctx];
            NSUInteger b = [self vecIndexForValue:insn.operands[1].valueId ctx:ctx];
            NSUInteger d = [self vecIndexForValue:insn.result.valueId ctx:ctx];
            [ctx.out appendFormat:@"    fdiv v%lu.%@, v%lu.%@, v%lu.%@\n",
             (unsigned long)d, arr, (unsigned long)a, arr, (unsigned long)b, arr];
            break;
        }
        case XTIROpVSqrt: {  // lane-wise float square root
            if (insn.operands.count < 1 || !insn.result ||
                insn.operands[0].kind != XTIROperandKindUse) break;
            XTIRType *lane = insn.result.type.pointeeType;
            if (!lane || !XTIRTypeKindIsFloating(lane.kind)) break;
            NSString *arr = [self neonArrFor:lane];
            NSUInteger a = [self vecIndexForValue:insn.operands[0].valueId ctx:ctx];
            NSUInteger d = [self vecIndexForValue:insn.result.valueId ctx:ctx];
            [ctx.out appendFormat:@"    fsqrt v%lu.%@, v%lu.%@\n",
             (unsigned long)d, arr, (unsigned long)a, arr];
            break;
        }
        case XTIROpVMax: case XTIROpVMin: {   // lane-wise max/min (u/s from lane)
            if (insn.operands.count < 2 || !insn.result ||
                insn.operands[0].kind != XTIROperandKindUse ||
                insn.operands[1].kind != XTIROperandKindUse) break;
            XTIRType *lane = insn.result.type.pointeeType;
            BOOL sgn = lane && XTIRTypeKindIsSigned(lane.kind);
            NSString *mnem = (insn.opcode == XTIROpVMax)
                ? (sgn ? @"smax" : @"umax") : (sgn ? @"smin" : @"umin");
            NSString *arr = [self neonArrFor:lane];
            NSUInteger a = [self vecIndexForValue:insn.operands[0].valueId ctx:ctx];
            NSUInteger b = [self vecIndexForValue:insn.operands[1].valueId ctx:ctx];
            NSUInteger d = [self vecIndexForValue:insn.result.valueId ctx:ctx];
            [ctx.out appendFormat:@"    %@ v%lu.%@, v%lu.%@, v%lu.%@\n",
             mnem, (unsigned long)d, arr, (unsigned long)a, arr, (unsigned long)b, arr];
            break;
        }
        case XTIROpVAddLP: {      // unsigned add-long-pairwise (widen ×2)
            if (insn.operands.count < 1 || insn.operands[0].kind != XTIROperandKindUse ||
                !insn.result) break;
            NSString *inArr = [self neonArrFor:[ctx.fn valueForId:insn.operands[0].valueId].type.pointeeType];
            NSString *outArr = [self neonArrFor:insn.result.type.pointeeType];
            NSUInteger a = [self vecIndexForValue:insn.operands[0].valueId ctx:ctx];
            NSUInteger d = [self vecIndexForValue:insn.result.valueId ctx:ctx];
            [ctx.out appendFormat:@"    uaddlp v%lu.%@, v%lu.%@\n",
             (unsigned long)d, outArr, (unsigned long)a, inArr];
            break;
        }
        case XTIROpVMulHi: {      // HIGH half of the lane product
            // No single NEON instruction gives the high half of a 32x32
            // product. umull does the low two lanes into 2xu64 and umull2 the
            // high two, then uzp2 takes the ODD 32-bit word of each 64-bit
            // result — which is the high half of each product. v16/v17 are the
            // FP scratch pair, outside the v18-v31 vector pool, and both are
            // written and read within this one expansion; a vectorised body
            // contains no calls and no FP scalars, so nothing else holds them.
            // uzp2 reads only the scratch, so a destination that aliases either
            // source is safe.
            if (insn.operands.count < 2 || !insn.result ||
                insn.operands[0].kind != XTIROperandKindUse ||
                insn.operands[1].kind != XTIROperandKindUse) break;
            NSUInteger a = [self vecIndexForValue:insn.operands[0].valueId ctx:ctx];
            NSUInteger b = [self vecIndexForValue:insn.operands[1].valueId ctx:ctx];
            NSUInteger d = [self vecIndexForValue:insn.result.valueId ctx:ctx];
            [ctx.out appendFormat:@"    umull v16.2d, v%lu.2s, v%lu.2s\n",
             (unsigned long)a, (unsigned long)b];
            [ctx.out appendFormat:@"    umull2 v17.2d, v%lu.4s, v%lu.4s\n",
             (unsigned long)a, (unsigned long)b];
            [ctx.out appendFormat:@"    uzp2 v%lu.4s, v16.4s, v17.4s\n", (unsigned long)d];
            break;
        }
        case XTIROpVLShr: {       // lane-wise logical shift right by a constant
            if (insn.operands.count < 2 || !insn.result ||
                insn.operands[0].kind != XTIROperandKindUse ||
                insn.operands[1].kind != XTIROperandKindImmI) break;
            NSString *arr = [self neonArrFor:insn.result.type.pointeeType];
            NSUInteger a = [self vecIndexForValue:insn.operands[0].valueId ctx:ctx];
            NSUInteger d = [self vecIndexForValue:insn.result.valueId ctx:ctx];
            int64_t sh = insn.operands[1].intValue;
            // ushr cannot encode a shift of zero (immh:immb holds 2*esize-shift),
            // and a zero shift is just the value.
            if (sh == 0)
                [ctx.out appendFormat:@"    mov v%lu.16b, v%lu.16b\n",
                 (unsigned long)d, (unsigned long)a];
            else
                [ctx.out appendFormat:@"    ushr v%lu.%@, v%lu.%@, #%lld\n",
                 (unsigned long)d, arr, (unsigned long)a, arr, (long long)sh];
            break;
        }
        case XTIROpVShl: {        // lane-wise shift left by a constant (a zero shift is a move)
            if (insn.operands.count < 2 || !insn.result ||
                insn.operands[0].kind != XTIROperandKindUse ||
                insn.operands[1].kind != XTIROperandKindImmI) break;
            NSString *arr = [self neonArrFor:insn.result.type.pointeeType];
            NSUInteger a = [self vecIndexForValue:insn.operands[0].valueId ctx:ctx];
            NSUInteger d = [self vecIndexForValue:insn.result.valueId ctx:ctx];
            int64_t sh = insn.operands[1].intValue;
            if (sh == 0)
                [ctx.out appendFormat:@"    mov v%lu.16b, v%lu.16b\n",
                 (unsigned long)d, (unsigned long)a];
            else
                [ctx.out appendFormat:@"    shl v%lu.%@, v%lu.%@, #%lld\n",
                 (unsigned long)d, arr, (unsigned long)a, arr, (long long)sh];
            break;
        }
        case XTIROpVExtract: {    // one 32-bit float lane as a scalar (an ordered float sum)
            // Lane 0 is the vector register's own s view; lane k is shifted
            // down by `ext` into v16 (emission scratch) and read from s16.
            if (insn.operands.count < 2 || !insn.result ||
                insn.operands[0].kind != XTIROperandKindUse ||
                insn.operands[1].kind != XTIROperandKindImmI) break;
            NSUInteger a = [self vecIndexForValue:insn.operands[0].valueId ctx:ctx];
            NSString *s0 = [self fregName:0 forType:insn.result.type];
            NSString *d = [self resultReg:insn.result.valueId scratch:s0 ctx:ctx];
            int64_t k = insn.operands[1].intValue;
            if (k == 0)
                [ctx.out appendFormat:@"    fmov %@, s%lu\n", d, (unsigned long)a];
            else {
                [ctx.out appendFormat:@"    ext v16.16b, v%lu.16b, v%lu.16b, #%lld\n",
                 (unsigned long)a, (unsigned long)a, (long long)(k * 4)];
                [ctx.out appendFormat:@"    fmov %@, s16\n", d];
            }
            [self storeReg:d intoValue:insn.result.valueId ctx:ctx];
            break;
        }
        case XTIROpVRotl: {       // lane rotate left by a constant
            // shl then usra (the right shift ADDED in, which is an or, the two
            // halves' bits being disjoint). Into the source's own register it
            // is built in v16 (emission scratch) with ushr then sli.
            if (insn.operands.count < 2 || !insn.result ||
                insn.operands[0].kind != XTIROperandKindUse ||
                insn.operands[1].kind != XTIROperandKindImmI) break;
            NSString *arr = [self neonArrFor:insn.result.type.pointeeType];
            NSUInteger a = [self vecIndexForValue:insn.operands[0].valueId ctx:ctx];
            NSUInteger d = [self vecIndexForValue:insn.result.valueId ctx:ctx];
            int64_t c = insn.operands[1].intValue;
            int64_t w = (int64_t)insn.operands[1].type.byteWidth * 8;
            if (d != a) {
                [ctx.out appendFormat:@"    shl v%lu.%@, v%lu.%@, #%lld\n",
                 (unsigned long)d, arr, (unsigned long)a, arr, (long long)c];
                [ctx.out appendFormat:@"    usra v%lu.%@, v%lu.%@, #%lld\n",
                 (unsigned long)d, arr, (unsigned long)a, arr, (long long)(w - c)];
            } else {
                [ctx.out appendFormat:@"    ushr v16.%@, v%lu.%@, #%lld\n",
                 arr, (unsigned long)a, arr, (long long)(w - c)];
                [ctx.out appendFormat:@"    sli v16.%@, v%lu.%@, #%lld\n",
                 arr, (unsigned long)a, arr, (long long)c];
                [ctx.out appendFormat:@"    mov v%lu.16b, v16.16b\n", (unsigned long)d];
            }
            break;
        }
        case XTIROpVBsl: {        // bitwise select, (m & a) | (~m & b)
            // bsl when the result's register is the mask's, bit when it is
            // b's, bif when it is a's. Otherwise the input defined EARLIEST is
            // copied in and the matching form takes the other two straight
            // from their registers: the one computed last (MD5's F has its
            // mask from the round before) is then one instruction from the
            // result, not two.
            if (insn.operands.count < 3 || !insn.result ||
                insn.operands[0].kind != XTIROperandKindUse ||
                insn.operands[1].kind != XTIROperandKindUse ||
                insn.operands[2].kind != XTIROperandKindUse) break;
            NSUInteger m = [self vecIndexForValue:insn.operands[0].valueId ctx:ctx];
            NSUInteger a = [self vecIndexForValue:insn.operands[1].valueId ctx:ctx];
            NSUInteger b = [self vecIndexForValue:insn.operands[2].valueId ctx:ctx];
            NSUInteger d = [self vecIndexForValue:insn.result.valueId ctx:ctx];
            if (d == m)
                [ctx.out appendFormat:@"    bsl v%lu.16b, v%lu.16b, v%lu.16b\n",
                 (unsigned long)d, (unsigned long)a, (unsigned long)b];
            else if (d == b)
                [ctx.out appendFormat:@"    bit v%lu.16b, v%lu.16b, v%lu.16b\n",
                 (unsigned long)d, (unsigned long)a, (unsigned long)m];
            else if (d == a)
                [ctx.out appendFormat:@"    bif v%lu.16b, v%lu.16b, v%lu.16b\n",
                 (unsigned long)d, (unsigned long)b, (unsigned long)m];
            else {
                NSUInteger sm = ctx.defSeq[@(insn.operands[0].valueId)].unsignedIntegerValue;
                NSUInteger sa = ctx.defSeq[@(insn.operands[1].valueId)].unsignedIntegerValue;
                NSUInteger sb = ctx.defSeq[@(insn.operands[2].valueId)].unsignedIntegerValue;
                if (sb < sm && sb <= sa) {
                    [ctx.out appendFormat:@"    mov v%lu.16b, v%lu.16b\n", (unsigned long)d, (unsigned long)b];
                    [ctx.out appendFormat:@"    bit v%lu.16b, v%lu.16b, v%lu.16b\n",
                     (unsigned long)d, (unsigned long)a, (unsigned long)m];
                } else if (sa < sm && sa < sb) {
                    [ctx.out appendFormat:@"    mov v%lu.16b, v%lu.16b\n", (unsigned long)d, (unsigned long)a];
                    [ctx.out appendFormat:@"    bif v%lu.16b, v%lu.16b, v%lu.16b\n",
                     (unsigned long)d, (unsigned long)b, (unsigned long)m];
                } else {
                    [ctx.out appendFormat:@"    mov v%lu.16b, v%lu.16b\n", (unsigned long)d, (unsigned long)m];
                    [ctx.out appendFormat:@"    bsl v%lu.16b, v%lu.16b, v%lu.16b\n",
                     (unsigned long)d, (unsigned long)a, (unsigned long)b];
                }
            }
            break;
        }
        case XTIROpVNot: {        // lane-wise bitwise not (mvn, on the whole register)
            if (insn.operands.count < 1 || !insn.result ||
                insn.operands[0].kind != XTIROperandKindUse) break;
            NSUInteger a = [self vecIndexForValue:insn.operands[0].valueId ctx:ctx];
            NSUInteger d = [self vecIndexForValue:insn.result.valueId ctx:ctx];
            [ctx.out appendFormat:@"    mvn v%lu.16b, v%lu.16b\n", (unsigned long)d, (unsigned long)a];
            break;
        }
        case XTIROpVICmp: {       // lane-wise compare → 0/-1 mask
            if (insn.operands.count < 2 || !insn.result ||
                insn.operands[0].kind != XTIROperandKindUse ||
                insn.operands[1].kind != XTIROperandKindUse) break;
            NSString *arr = [self neonArrFor:insn.result.type.pointeeType];
            NSUInteger a = [self vecIndexForValue:insn.operands[0].valueId ctx:ctx];
            NSUInteger b = [self vecIndexForValue:insn.operands[1].valueId ctx:ctx];
            NSUInteger d = [self vecIndexForValue:insn.result.valueId ctx:ctx];
            // cmhi/cmhs (unsigned), cmgt/cmge (signed), cmeq; the `<`/`<=` forms
            // reuse the `>`/`>=` instruction with operands swapped. NE = EQ then
            // bitwise-not the mask.
            NSString *cm = nil; BOOL swap = NO, invert = NO;
            switch (insn.predicate) {
                case XTIRICmpUGT: cm = @"cmhi"; break;
                case XTIRICmpUGE: cm = @"cmhs"; break;
                case XTIRICmpULT: cm = @"cmhi"; swap = YES; break;
                case XTIRICmpULE: cm = @"cmhs"; swap = YES; break;
                case XTIRICmpSGT: cm = @"cmgt"; break;
                case XTIRICmpSGE: cm = @"cmge"; break;
                case XTIRICmpSLT: cm = @"cmgt"; swap = YES; break;
                case XTIRICmpSLE: cm = @"cmge"; swap = YES; break;
                case XTIRICmpEQ:  cm = @"cmeq"; break;
                case XTIRICmpNE:  cm = @"cmeq"; invert = YES; break;
                default: break;
            }
            if (!cm) break;
            NSUInteger lhs = swap ? b : a, rhs = swap ? a : b;
            [ctx.out appendFormat:@"    %@ v%lu.%@, v%lu.%@, v%lu.%@\n",
             cm, (unsigned long)d, arr, (unsigned long)lhs, arr, (unsigned long)rhs, arr];
            if (invert) [ctx.out appendFormat:@"    not v%lu.16b, v%lu.16b\n", (unsigned long)d, (unsigned long)d];
            break;
        }
        case XTIROpVFCmp: {       // lane-wise float compare → 0/-1 mask
            // `<`/`<=` are `>`/`>=` with the operands swapped (NaN fails both
            // ways round, as the ordered predicates require).
            if (insn.operands.count < 2 || !insn.result ||
                insn.operands[0].kind != XTIROperandKindUse ||
                insn.operands[1].kind != XTIROperandKindUse) break;
            NSUInteger a = [self vecIndexForValue:insn.operands[0].valueId ctx:ctx];
            NSUInteger b = [self vecIndexForValue:insn.operands[1].valueId ctx:ctx];
            NSUInteger d = [self vecIndexForValue:insn.result.valueId ctx:ctx];
            NSString *cm = nil; BOOL swap = NO;
            switch (insn.predicate) {
                case XTIRFCmpOGT: cm = @"fcmgt"; break;
                case XTIRFCmpOGE: cm = @"fcmge"; break;
                case XTIRFCmpOLT: cm = @"fcmgt"; swap = YES; break;
                case XTIRFCmpOLE: cm = @"fcmge"; swap = YES; break;
                case XTIRFCmpOEQ: cm = @"fcmeq"; break;
                default: break;
            }
            if (!cm) break;
            NSUInteger lhs = swap ? b : a, rhs = swap ? a : b;
            [ctx.out appendFormat:@"    %@ v%lu.4s, v%lu.4s, v%lu.4s\n",
             cm, (unsigned long)d, (unsigned long)lhs, (unsigned long)rhs];
            break;
        }
        case XTIROpVSIToFp: {     // signed 32-bit lanes to float ones
            if (insn.operands.count < 1 || !insn.result ||
                insn.operands[0].kind != XTIROperandKindUse) break;
            NSUInteger a = [self vecIndexForValue:insn.operands[0].valueId ctx:ctx];
            NSUInteger d = [self vecIndexForValue:insn.result.valueId ctx:ctx];
            [ctx.out appendFormat:@"    scvtf v%lu.4s, v%lu.4s\n", (unsigned long)d, (unsigned long)a];
            break;
        }
        case XTIROpVFpToSI: {     // float lanes to signed 32-bit ones, truncating (#27)
            if (insn.operands.count < 1 || !insn.result ||
                insn.operands[0].kind != XTIROperandKindUse) break;
            NSUInteger a = [self vecIndexForValue:insn.operands[0].valueId ctx:ctx];
            NSUInteger d = [self vecIndexForValue:insn.result.valueId ctx:ctx];
            [ctx.out appendFormat:@"    fcvtzs v%lu.4s, v%lu.4s\n", (unsigned long)d, (unsigned long)a];
            break;
        }
        // The 16-bit floats' lanes (P1): four f16, bf16 or u16 lanes in a d
        // register beside the four 32-bit ones in a q register, or eight
        // halves in a q register for the f16 arithmetic.
        case XTIROpVFpExt: case XTIROpVFpTrunc: case XTIROpVWiden: case XTIROpVNarrow: {
            if (insn.operands.count < 1 || !insn.result || insn.operands[0].kind != XTIROperandKindUse) break;
            NSUInteger a = [self vecIndexForValue:insn.operands[0].valueId ctx:ctx];
            NSUInteger d = [self vecIndexForValue:insn.result.valueId ctx:ctx];
            if (insn.opcode == XTIROpVFpExt)
                [ctx.out appendFormat:@"    fcvtl v%lu.4s, v%lu.4h\n", (unsigned long)d, (unsigned long)a];
            else if (insn.opcode == XTIROpVFpTrunc)
                [ctx.out appendFormat:@"    fcvtn v%lu.4h, v%lu.4s\n", (unsigned long)d, (unsigned long)a];
            else if (insn.opcode == XTIROpVNarrow)
                [ctx.out appendFormat:@"    xtn v%lu.4h, v%lu.4s\n", (unsigned long)d, (unsigned long)a];
            else {
                int64_t sh = insn.operands.count > 1 ? insn.operands[1].intValue : 0;
                if (sh == 16)
                    [ctx.out appendFormat:@"    shll v%lu.4s, v%lu.4h, #16\n", (unsigned long)d, (unsigned long)a];
                else
                    [ctx.out appendFormat:@"    ushll v%lu.4s, v%lu.4h, #%lld\n", (unsigned long)d,
                     (unsigned long)a, (long long)sh];
            }
            break;
        }
        case XTIROpVHAdd: case XTIROpVHSub: case XTIROpVHMul: case XTIROpVHDiv: case XTIROpVHSqrt: {
            if (insn.operands.count < 1 || !insn.result || insn.operands[0].kind != XTIROperandKindUse) break;
            NSString *arr = insn.result.type.byteWidth == 8 ? @"4h" : @"8h";
            NSUInteger a = [self vecIndexForValue:insn.operands[0].valueId ctx:ctx];
            NSUInteger d = [self vecIndexForValue:insn.result.valueId ctx:ctx];
            if (insn.opcode == XTIROpVHSqrt) {
                [ctx.out appendFormat:@"    fsqrt v%lu.%@, v%lu.%@\n", (unsigned long)d, arr, (unsigned long)a, arr];
                break;
            }
            if (insn.operands.count < 2 || insn.operands[1].kind != XTIROperandKindUse) break;
            NSUInteger b = [self vecIndexForValue:insn.operands[1].valueId ctx:ctx];
            NSString *mnem = insn.opcode == XTIROpVHAdd ? @"fadd" : insn.opcode == XTIROpVHSub ? @"fsub"
                           : insn.opcode == XTIROpVHMul ? @"fmul" : @"fdiv";
            [ctx.out appendFormat:@"    %@ v%lu.%@, v%lu.%@, v%lu.%@\n", mnem, (unsigned long)d, arr,
             (unsigned long)a, arr, (unsigned long)b, arr];
            break;
        }
        case XTIROpVReduceMax: case XTIROpVReduceMin: {  // horizontal max/min
            // .4s-only (i32/u32 lanes) by construction, like VReduceAdd.
            if (insn.operands.count < 1 || insn.operands[0].kind != XTIROperandKindUse ||
                !insn.result) break;
            BOOL sgn = XTIRTypeKindIsSigned(insn.result.type.kind);
            NSString *mnem = (insn.opcode == XTIROpVReduceMax)
                ? (sgn ? @"smaxv" : @"umaxv") : (sgn ? @"sminv" : @"uminv");
            NSUInteger v = [self vecIndexForValue:insn.operands[0].valueId ctx:ctx];
            [ctx.out appendFormat:@"    %@ s%lu, v%lu.4s\n", mnem, (unsigned long)v, (unsigned long)v];
            NSString *d = [self resultReg:insn.result.valueId scratch:@"w16" ctx:ctx];
            [ctx.out appendFormat:@"    fmov %@, s%lu\n", d, (unsigned long)v];
            [self storeReg:d intoValue:insn.result.valueId ctx:ctx];
            break;
        }
        case XTIROpVReduceAdd: {  // scalar <- horizontal add of all lanes
            // Only i32/u32 lanes (.4s) are produced by the reduction vectorizer;
            // `addv` has no .2d form, so this path is .4s-only by construction.
            if (insn.operands.count < 1 || insn.operands[0].kind != XTIROperandKindUse ||
                !insn.result) break;
            NSUInteger v = [self vecIndexForValue:insn.operands[0].valueId ctx:ctx];
            // FLOAT lanes (an nbody-style reduction): `faddp` pairs, twice.
            // There is no fadd-vector-across, so the first folds <v0,v1> and
            // <v2,v3> into the low two lanes and the second adds those. The
            // result lands in the low s-element of the result home, which is an
            // FP register, so no fmov is needed.
            XTIRValue* src = [ctx.fn valueForId:insn.operands[0].valueId];
            XTIRType* lane = src.type.pointeeType;
            if (lane && XTIRTypeKindIsFloating(lane.kind))
                {
                NSString* s0 = [self fregName:0 forType:insn.result.type];
                NSString* d = [self resultReg:insn.result.valueId scratch:s0 ctx:ctx];
                NSString* sd = [d hasPrefix:@"d"]
                                   ? [@"s" stringByAppendingString:[d substringFromIndex:1]]
                                   : d;
                [ctx.out appendFormat:@"    faddp v%lu.4s, v%lu.4s, v%lu.4s\n",
                 (unsigned long)v, (unsigned long)v, (unsigned long)v];
                [ctx.out appendFormat:@"    faddp v%lu.4s, v%lu.4s, v%lu.4s\n",
                 (unsigned long)v, (unsigned long)v, (unsigned long)v];
                [ctx.out appendFormat:@"    fmov %@, s%lu\n", sd, (unsigned long)v];
                [self storeReg:sd intoValue:insn.result.valueId ctx:ctx];
                break;
                }
            // addv folds the four lanes into the low s-element of the same
            // register; fmov then moves it into the GP result register.
            [ctx.out appendFormat:@"    addv s%lu, v%lu.4s\n", (unsigned long)v, (unsigned long)v];
            NSString *d = [self resultReg:insn.result.valueId scratch:@"w16" ctx:ctx];
            [ctx.out appendFormat:@"    fmov %@, s%lu\n", d, (unsigned long)v];
            [self storeReg:d intoValue:insn.result.valueId ctx:ctx];
            break;
        }

        case XTIROpVaStart: {
            // Native AAPCS va_list (bug 179). ap = the FIRST incoming variadic
            // stack arg. Under Darwin's rule every variadic arg is on the stack,
            // above this callee's frame: at sp + frameSize + (bytes any FIXED
            // params spilled to the stack, usually 0 — a few fixed args ride
            // x0-x7). Store ap into the cursor slot (operand 0 = &cursor).
            if (insn.operands.count < 1) break;
            NSUInteger off = ctx.frameSize + [self arm64FixedParamStackBytes:ctx];
            [self emitSpAddr:off into:@"x17" ctx:ctx];           // x17 = ap
            [self emitDerefAddrFor:insn.operands[0] ctx:ctx];    // x16 = &cursor
            [ctx.out appendString:@"    str x17, [x16]\n"];
            break;
        }
        case XTIROpVaArg: {
            // Read the next AAPCS arg from the va_list and advance the cursor by
            // one 8-byte slot (Darwin strides every scalar vararg at 8; a struct
            // occupies its 8-rounded size, inline). The caller (cVarargPromote)
            // widened narrow ints to i32 and f32 to f64, so a float result reads
            // the promoted double back and converts.
            if (insn.operands.count < 1 || !insn.result) break;
            [self emitDerefAddrFor:insn.operands[0] ctx:ctx];    // x16 = &cursor
            [ctx.out appendString:@"    ldr x17, [x16]\n"];       // x17 = cursor
            XTIRType *rt = insn.result.type;
            // struct-by-value vararg — the aggregate sits INLINE in the list, so
            // hand back a POINTER to it (the cursor) and advance by its size.
            if (rt && rt.kind == XTIRTypeKindPtr && rt.pointeeType
                && rt.pointeeType.kind == XTIRTypeKindAgg) {
                NSUInteger sz  = [self arm64AggSize:rt.pointeeType.layout];
                NSUInteger adv = (sz + 7) & ~(NSUInteger)7; if (adv == 0) adv = 8;
                [ctx.out appendFormat:@"    add x9, x17, #%lu\n    str x9, [x16]\n",
                 (unsigned long)adv];
                [self storeReg:@"x17" intoValue:insn.result.valueId ctx:ctx];
                break;
            }
            [ctx.out appendString:@"    add x9, x17, #8\n    str x9, [x16]\n"];  // one slot
            if (rt && rt.kind == XTIRTypeKindF32) {
                // Promoted to double in the list; read it and narrow to single.
                [ctx.out appendString:@"    ldr d0, [x17]\n    fcvt s0, d0\n"
                                       "    fmov w16, s0\n"];
                [self storeReg:@"w16" intoValue:insn.result.valueId ctx:ctx];
                break;
            }
            uint32_t w = rt ? rt.byteWidth : 4;
            NSString *dst = ((rt && rt.kind == XTIRTypeKindPtr) || w >= 8) ? @"x16" : @"w16";
            [ctx.out appendFormat:@"    ldr %@, [x17]\n", dst];   // F64 rides GP bits like a Load
            [self canonicaliseReg:dst toType:rt ctx:ctx];
            [self storeReg:dst intoValue:insn.result.valueId ctx:ctx];
            break;
        }

        default:
            [ctx.out appendFormat:@"    // unsupported opcode %d\n", (int)insn.opcode];
            break;
    }
}

#pragma mark - Function emission

// ── Spill peephole ───────────────────────────────────────────────────────
//
// The emit model materialises every unhomed SSA value to a stack slot:
// a result is `str`'d to [sp,#N] and each use is `ldr`'d back. For a
// short-lived temp used once right after its def this round-trips a
// register through memory (in ahl's hot loop ~40% of instructions are
// such spill traffic). This pass runs per function and rewrites:
//
//   (always) Store→load forward — `str R,[sp,#N]` immediately followed by
//     `ldr R2,[sp,#N]` (same register class) → keep the store, replace the
//     load with `R2 ← R` (dropped if R2==R). Unconditionally safe: R holds
//     the value across the adjacent pair and the store still writes memory.
//
// The next two REDUCE instruction count, but are only sound when the
// function never materialises a stack address — i.e. there is no
// `add/sub Rd, sp` and no non-frame `stp/ldp`. In that "clean" case ALL
// spill memory is reached through literal single `[sp,#N]` str/ldr, so a
// per-offset load count is exact:
//
//   (clean) Dead spill store — `str R,[sp,#N]` whose slot is never loaded
//     → drop. (Removes e.g. an inlined nullary call's unused receiver.)
//   (clean) Forward + drop — in the store→load-forward case, if that load
//     is the slot's only load, drop the store too.
//
// In an "unclean" function spill memory can be re-read through a base
// pointer as `[xR,#K]`, invisible to a literal-`[sp,#N]` scan, so removing
// a store there is unsafe — only the always-safe forward runs.

// Parse `<mnem> <reg>, [sp, #<off>]` (or `[sp]`); fill *mnem/*reg/*off and
// return YES. Returns the raw offset string ("0" for a bare `[sp]`).
+ (BOOL)parseSpLine:(NSString *)line
               mnem:(NSString **)mnem
                reg:(NSString **)reg
                off:(NSString **)off {
    NSString *s = [line stringByTrimmingCharactersInSet:
                   [NSCharacterSet whitespaceCharacterSet]];
    NSRange sp = [s rangeOfString:@", [sp"];
    if (sp.location == NSNotFound) return NO;
    NSString *head = [s substringToIndex:sp.location];   // "<mnem> <reg>"
    NSRange spc = [head rangeOfString:@" "];
    if (spc.location == NSNotFound) return NO;
    *mnem = [head substringToIndex:spc.location];
    *reg = [[head substringFromIndex:spc.location + 1]
            stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    NSString *tail = [s substringFromIndex:sp.location];  // ", [sp...]"
    // A write-back form, `[sp, #-16]!` or `[sp], #16`, is a push or a pop,
    // never a frame slot: scored as one, a push nothing reloads by its offset
    // was deleted as a dead store. As the port.
    if ([tail hasSuffix:@"!"] || [tail rangeOfString:@"], #"].location != NSNotFound) return NO;
    NSRange hash = [tail rangeOfString:@"#"];
    if (hash.location == NSNotFound) {                    // bare "[sp]"
        if ([tail hasSuffix:@"[sp]"]) { *off = @"0"; return YES; }
        return NO;
    }
    NSRange close = [tail rangeOfString:@"]"];
    if (close.location == NSNotFound || close.location < hash.location) return NO;
    *off = [[tail substringWithRange:NSMakeRange(hash.location + 1,
              close.location - hash.location - 1)]
            stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    return YES;
}

// ── Staged frame-slot canonicalisation ───────────────────────────────────
//
// A frame slot past the encodable range (16380 for a w/s view, 32760 for x/d)
// cannot be reached by `ldr/str <reg>, [sp, #off]`, so spMemForOff stages the
// address and the access goes register-indirect:
//
//     mov w9, #16840            (+ movk w9, #hi, lsl #16 past 64 KB)
//     add x9, sp, x9
//     str w17, [x9]
//
// The spill peephole cannot see through that. It parses `[sp, #off]` only, so
// it never forwards a store to the load that follows it, and `add x9, sp, x9`
// trips its aliasing check and turns dead-store removal off for the whole
// function. A frame over 16 KB therefore loses BOTH optimisations, and every
// slot access costs three instructions instead of one — which is what any loop
// over a stack array hits. Measured on int_accum's inner loop: 21 instructions
// over the cliff against 10 under it, for the same source.
//
// Canonicalising the idiom back to `[sp, #off]` before the peepholes run lets
// their existing logic apply unchanged; expandStagedSlots re-expands whatever
// is still out of range afterwards.
+ (NSString *)canonicaliseStagedSlots:(NSString *)text {
    NSArray<NSString *> *lines = [text componentsSeparatedByString:@"\n"];
    NSMutableArray<NSString *> *out = [NSMutableArray arrayWithCapacity:lines.count];
    NSUInteger i = 0;
    while (i < lines.count) {
        NSString *t0 = [lines[i] stringByTrimmingCharactersInSet:
                        [NSCharacterSet whitespaceCharacterSet]];
        NSString *stageReg = nil;           // "x9" / "x16"
        int64_t off = -1;
        NSUInteger consumed = 0;

        // Form A: mov wN, #lo [; movk wN, #hi, lsl #16] ; add xN, sp, xN
        if ([t0 hasPrefix:@"mov w9, #"] || [t0 hasPrefix:@"mov w16, #"]) {
            NSString *wreg = [t0 hasPrefix:@"mov w9, #"] ? @"w9" : @"w16";
            NSString *xreg = [wreg isEqualToString:@"w9"] ? @"x9" : @"x16";
            int64_t lo = [[t0 substringFromIndex:[t0 rangeOfString:@"#"].location + 1] longLongValue];
            NSUInteger j = i + 1;
            int64_t hi = 0;
            NSString *movk = [NSString stringWithFormat:@"movk %@, #", wreg];
            if (j < lines.count) {
                NSString *tj = [lines[j] stringByTrimmingCharactersInSet:
                                [NSCharacterSet whitespaceCharacterSet]];
                if ([tj hasPrefix:movk] && [tj hasSuffix:@", lsl #16"]) {
                    NSString *mid = [tj substringFromIndex:movk.length];
                    hi = [[mid componentsSeparatedByString:@","][0] longLongValue];
                    j++;
                }
            }
            NSString *addForm = [NSString stringWithFormat:@"add %@, sp, %@", xreg, xreg];
            if (j < lines.count) {
                NSString *tj = [lines[j] stringByTrimmingCharactersInSet:
                                [NSCharacterSet whitespaceCharacterSet]];
                if ([tj isEqualToString:addForm]) {
                    off = lo + (hi << 16);
                    stageReg = xreg;
                    consumed = j + 1 - i;
                }
            }
        }
        // Form B: add xN, sp, #M, lsl #12
        if (!stageReg) {
            for (NSString *xreg in @[@"x9", @"x16"]) {
                NSString *pre = [NSString stringWithFormat:@"add %@, sp, #", xreg];
                if ([t0 hasPrefix:pre] && [t0 hasSuffix:@", lsl #12"]) {
                    NSString *mid = [t0 substringFromIndex:pre.length];
                    off = [[mid componentsSeparatedByString:@","][0] longLongValue] << 12;
                    stageReg = xreg;
                    consumed = 1;
                    break;
                }
            }
        }

        // The access must be the very next line and use exactly [xN].
        if (stageReg && off >= 0 && i + consumed < lines.count) {
            NSString *acc = [lines[i + consumed] stringByTrimmingCharactersInSet:
                             [NSCharacterSet whitespaceCharacterSet]];
            NSString *needle = [NSString stringWithFormat:@", [%@]", stageReg];
            NSRange nr = [acc rangeOfString:needle];
            if (nr.location != NSNotFound && [acc hasSuffix:needle]) {
                NSString *head = [acc substringToIndex:nr.location];   // "<mnem> <reg>"
                NSRange spc = [head rangeOfString:@" "];
                if (spc.location != NSNotFound) {
                    NSString *mnem = [head substringToIndex:spc.location];
                    NSString *reg = [[head substringFromIndex:spc.location + 1]
                        stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
                    // Only the plain word/dword loads and stores spMemForOff emits,
                    // and never when the data register IS the staging register.
                    BOOL simple = [mnem isEqualToString:@"ldr"] || [mnem isEqualToString:@"str"];
                    if (simple && ![reg isEqualToString:stageReg]
                        && ![reg isEqualToString:[@"w" stringByAppendingString:
                                                  [stageReg substringFromIndex:1]]]) {
                        [out addObject:[NSString stringWithFormat:@"    %@ %@, [sp, #%lld]",
                                        mnem, reg, off]];
                        i += consumed + 1;
                        continue;
                    }
                }
            }
        }
        [out addObject:lines[i]];
        i++;
    }
    return [out componentsJoinedByString:@"\n"];
}

// Re-expand any `[sp, #off]` the hardware cannot encode, using the same staging
// spMemForOff uses. Runs after the peepholes, so anything they forwarded or
// dropped never pays the staging cost.
+ (NSString *)expandStagedSlots:(NSString *)text
                     frameBase:(NSUInteger)frameBase
                  saveAreaFrom:(NSUInteger)saveAreaStart
                            to:(NSUInteger)saveAreaEnd {
    NSArray<NSString *> *lines = [text componentsSeparatedByString:@"\n"];
    NSMutableArray<NSString *> *out = [NSMutableArray arrayWithCapacity:lines.count];
    NSString *m = nil, *r = nil, *o = nil;
    // Two exclusions, and they cannot be a running on/off flag: block bodies are
    // laid out in declaration order, so a loop body often sits AFTER the block
    // holding the epilogue, and a flag cleared at the epilogue would switch the
    // base off for the hottest code in the function.
    //
    //   - Anything emitted BEFORE the setup line (the sret spill) has no x28
    //     yet, so the bound is positional.
    //   - The callee-save area itself is off limits wherever it appears: those
    //     stores run before the setup, and the epilogue's reloads overwrite x28
    //     partway through. Excluding the offset RANGE covers both ends.
    //
    // Getting this wrong is what made array_map, mem_copy, float_math and
    // arc_array compute wrong answers on the first attempt.
    NSInteger setupIdx = -1;
    for (NSUInteger i = 0; i < lines.count; i++) {
        NSString *t = [lines[i] stringByTrimmingCharactersInSet:
                       [NSCharacterSet whitespaceCharacterSet]];
        if ([t hasPrefix:@"add x28, sp, #"]) { setupIdx = (NSInteger)i; break; }
    }
    NSInteger lineIdx = -1;
    for (NSString *ln in lines) {
        lineIdx++;
        BOOL baseLive = (setupIdx >= 0 && lineIdx > setupIdx);
        if (([self parseSpLine:ln mnem:&m reg:&r off:&o])
            && ([m isEqualToString:@"ldr"] || [m isEqualToString:@"str"])) {
            long long off = [o longLongValue];
            NSUInteger max = ([r hasPrefix:@"w"] || [r hasPrefix:@"s"]) ? 16380 : 32760;
            if (off > (long long)max) {
                // One instruction through the frame base when it reaches.
                BOOL inSaveArea = (saveAreaEnd > saveAreaStart
                                   && off >= (long long)saveAreaStart
                                   && off < (long long)saveAreaEnd);
                if (baseLive && frameBase && !inSaveArea
                    && off >= (long long)frameBase
                    && (off - (long long)frameBase) <= (long long)max
                    && ![r isEqualToString:@"x28"]) {
                    [out addObject:[NSString stringWithFormat:@"    %@ %@, [x28, #%lld]",
                                    m, r, off - (long long)frameBase]];
                    continue;
                }
                NSString *stage = ([r isEqualToString:@"x9"] || [r isEqualToString:@"w9"])
                                  ? @"x16" : @"x9";
                NSString *w = [@"w" stringByAppendingString:[stage substringFromIndex:1]];
                if ((off & 0xFFF) == 0 && (off >> 12) <= 4095) {
                    [out addObject:[NSString stringWithFormat:@"    add %@, sp, #%lld, lsl #12",
                                    stage, off >> 12]];
                } else {
                    [out addObject:[NSString stringWithFormat:@"    mov %@, #%lld", w, off & 0xFFFF]];
                    if (off > 0xFFFF)
                        [out addObject:[NSString stringWithFormat:@"    movk %@, #%lld, lsl #16",
                                        w, off >> 16]];
                    [out addObject:[NSString stringWithFormat:@"    add %@, sp, %@", stage, stage]];
                }
                [out addObject:[NSString stringWithFormat:@"    %@ %@, [%@]", m, r, stage]];
                continue;
            }
        }
        [out addObject:ln];
    }
    return [out componentsJoinedByString:@"\n"];
}

// The frame byte RANGE a taken address could reach: for every value whose
// address is taken (AddrOf), and every aggregate — which is only ever touched
// through one — the span from its slot offset to slot + size.
//
// An aggregate occupies ONE slot but spans thousands of bytes, so marking bare
// slot offsets is not enough: a pointer walking it reaches addresses the offset
// set never mentions. Ranges are what the aliasing question is about.
+ (void)aliasableRangeForCtx:(XTArm64FnCtx *)ctx
                          lo:(NSUInteger *)outLo
                          hi:(NSUInteger *)outHi {
    NSUInteger lo = NSUIntegerMax, hi = 0;
    if (!ctx.fn || !ctx.slotOffsets) { *outLo = 0; *outHi = NSUIntegerMax; return; }
    NSMutableSet<NSNumber *> *taken = [NSMutableSet set];
    for (XTIRBlock *bb in ctx.fn.blocks) {
        NSMutableArray<XTIRInsn *> *all = [NSMutableArray array];
        [all addObjectsFromArray:bb.phiNodes];
        [all addObjectsFromArray:bb.instructions];
        if (bb.terminator) [all addObject:bb.terminator];
        for (XTIRInsn *in in all)
            if (in.opcode == XTIROpAddrOf)
                for (XTIROperand *o in in.operands)
                    if (o.kind == XTIROperandKindUse) [taken addObject:@(o.valueId)];
    }
    for (XTIRPinnedLocal *pl in ctx.fn.frameInfo.pinnedLocals)
        [taken addObject:@(pl.valueId)];
    for (NSUInteger vid = 0; vid < ctx.slotOffsets.count; vid++) {
        XTIRValue *v = [ctx.fn valueForId:vid];
        BOOL agg = (v && v.type && v.type.kind == XTIRTypeKindAgg);
        if (!agg && ![taken containsObject:@(vid)]) continue;
        NSUInteger off = ctx.slotOffsets[vid].unsignedIntegerValue;
        NSUInteger sz = 8;
        if (agg) {
            sz = [self arm64AggSize:v.type.layout];
            sz = (sz + 7) & ~(NSUInteger)7;
            if (sz < 8) sz = 8;
        }
        if (off < lo) lo = off;
        if (off + sz > hi) hi = off + sz;
    }
    if (lo == NSUIntegerMax) { lo = 0; hi = 0; }
    *outLo = lo; *outHi = hi;
}

+ (NSString *)peepholeSpills:(NSString *)text
                 aliasLo:(NSUInteger)aliasLo
                 aliasHi:(NSUInteger)aliasHi
                 argArea:(NSUInteger)argArea {
    NSArray<NSString *> *lines = [text componentsSeparatedByString:@"\n"];
    NSString *m = nil, *r = nil, *o = nil;

    // Cleanliness scan + (if clean) per-offset load count.
    BOOL clean = YES;            // no non-frame stp/ldp
    BOOL spAddrTaken = NO;       // some frame address escaped
    NSCountedSet<NSString *> *loads = [NSCountedSet set];
    for (NSString *ln in lines) {
        NSString *t = [ln stringByTrimmingCharactersInSet:
                       [NSCharacterSet whitespaceCharacterSet]];
        // Stack-address materialisation `add/sub Rd, sp, ...` (Rd != sp),
        // or a non-frame stp/ldp, means spill memory may alias via [xR,#K].
        // The frame adjust `add/sub sp, sp, #N` (Rd == sp) is not a base
        // pointer and must not disqualify the function.
        if (([t hasPrefix:@"add "] || [t hasPrefix:@"sub "])
            && ![t hasPrefix:@"add sp,"] && ![t hasPrefix:@"sub sp,"]
            && [t rangeOfString:@", sp,"].location != NSNotFound) {
            spAddrTaken = YES;      // only the aliasable RANGE is at risk
        }
        if (([t hasPrefix:@"stp "] || [t hasPrefix:@"ldp "])
            && [t rangeOfString:@"x29, x30"].location == NSNotFound) {
            clean = NO;
        }
        // An inline-asm body may read any slot in its own spelling
        // (`ldr x9,[ sp, #16 ]`), which the load count does not see: a store
        // it reads was deleted as never loaded (#305). Mirrored in the port.
        if ([t isEqualToString:@"// inline asm"]) {
            clean = NO;
        }
        if ([self parseSpLine:ln mnem:&m reg:&r off:&o]
            && ([m hasPrefix:@"ldr"])) {
            [loads addObject:o];
        }
    }

    NSMutableArray<NSString *> *outLines = [NSMutableArray arrayWithCapacity:lines.count];
    NSUInteger i = 0;
    while (i < lines.count) {
        NSString *ln = lines[i];
        NSString *sm = nil, *sr = nil, *so = nil;
        if ([self parseSpLine:ln mnem:&sm reg:&sr off:&so]
            && [sm isEqualToString:@"str"]) {
            // (clean) dead store — slot never loaded → drop.
            // Outgoing arguments live at [sp, #0 .. maxOutStack) and are read by
            // the CALLEE, so no `ldr` in THIS function ever names them. Treating
            // them as dead deletes the arguments to every stack-passing call —
            // which is what broke 14 of 19 benchmarks on two earlier attempts.
            long long soff = [so longLongValue];
            BOOL isArg = soff < (long long)argArea;
            BOOL reachable = spAddrTaken
                && soff >= (long long)aliasLo && soff < (long long)aliasHi;
            if (clean && !isArg && !reachable && [loads countForObject:so] == 0) { i++; continue; }
            // store→load forward (load on the very next line, same class).
            NSString *lm = nil, *lr = nil, *lo = nil;
            if (i + 1 < lines.count
                && [self parseSpLine:lines[i + 1] mnem:&lm reg:&lr off:&lo]
                && [lm isEqualToString:@"ldr"] && [lo isEqualToString:so]
                && [self regClass:lr] == [self regClass:sr]) {
                BOOL dropStore = clean && !isArg && !reachable && [loads countForObject:so] == 1;
                if (!dropStore) [outLines addObject:ln];  // keep the store
                if (![lr isEqualToString:sr]) {            // skip a no-op move
                    BOOL fp = ([self regClass:lr] == 'd' || [self regClass:lr] == 's');
                    [outLines addObject:[NSString stringWithFormat:@"    %@ %@, %@",
                                         fp ? @"fmov" : @"mov", lr, sr]];
                }
                i += 2;
                continue;
            }
        }
        [outLines addObject:ln];
        i++;
    }
    return [outLines componentsJoinedByString:@"\n"];
}

// First letter of a register name ('w','x','s','d','q','b','h') — the
// register class. Identical-class str/ldr move losslessly via mov/fmov.
+ (unichar)regClass:(NSString *)reg {
    return reg.length ? [reg characterAtIndex:0] : 0;
}

// ── Copy-propagation peephole ────────────────────────────────────────────
//
// The spill peephole forwards a `str sX,[N]; ldr sY,[N]` spill round-trip into
// `fmov sY, sX`. When sY is a SCRATCH register (never live across a block edge)
// and the very next instruction reads sY, that move can vanish: rewrite the
// consumer's source(s) sY→sX and drop the `fmov`, provided sY's value is dead
// after that instruction (it overwrites sY, or sY isn't read again before being
// rewritten / a branch). Removes the `fmov sX→sY` staging short-lived FP temps
// that don't fit the callee-saved homes leave in ahl's hot loop.

// Mnemonics whose first operand is NOT a written register (so reading the value
// onward must continue past them) — stores, compares, branches, returns.
static BOOL mnemWritesReg0(NSString *m) {
    static NSSet *no;
    if (!no) no = [NSSet setWithArray:@[@"str", @"strb", @"strh", @"stp", @"stur",
        @"cmp", @"cmn", @"fcmp", @"tst", @"b", @"bl", @"br", @"blr", @"ret",
        @"cbz", @"cbnz", @"tbz", @"tbnz"]];
    return ![no containsObject:m];
}

// Split a trimmed asm line into (mnemonic, comma-separated operand tokens).
// Returns nil for labels/directives/comments/blanks.
+ (NSArray *)parseAsmLine:(NSString *)line mnem:(NSString **)mnemOut {
    NSString *t = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if (t.length == 0 || [t hasSuffix:@":"] || [t hasPrefix:@"."] || [t hasPrefix:@"//"]) return nil;
    NSRange sp = [t rangeOfString:@" "];
    if (sp.location == NSNotFound) { if (mnemOut) *mnemOut = t; return @[]; }   // bare mnem (e.g. ret)
    if (mnemOut) *mnemOut = [t substringToIndex:sp.location];
    NSArray *raw = [[t substringFromIndex:sp.location + 1] componentsSeparatedByString:@","];
    NSMutableArray *ops = [NSMutableArray arrayWithCapacity:raw.count];
    for (NSString *o in raw) [ops addObject:[o stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]]];
    return ops;
}

// Does `reg` appear as a whole-word token anywhere in `line` (incl. inside a
// `[base, #off]` memory operand)?
static BOOL lineMentionsReg(NSString *line, NSString *reg) {
    NSRange r = [line rangeOfString:reg];
    while (r.location != NSNotFound) {
        NSUInteger b = r.location, e = r.location + r.length;
        unichar before = b > 0 ? [line characterAtIndex:b - 1] : ' ';
        unichar after  = e < line.length ? [line characterAtIndex:e] : ' ';
        BOOL alnumB = (before >= '0' && before <= '9') || (before >= 'a' && before <= 'z');
        BOOL alnumA = (after  >= '0' && after  <= '9') || (after  >= 'a' && after  <= 'z');
        if (!alnumB && !alnumA) return YES;
        NSRange rest = NSMakeRange(e, line.length - e);
        r = [line rangeOfString:reg options:0 range:rest];
    }
    return NO;
}

// Only these throwaway scratch registers are safe as the move destination — they
// are never homed and never carry a value across a block boundary.
static BOOL isScratchDst(NSString *reg) {
    if (reg.length < 2) return NO;
    unichar c = [reg characterAtIndex:0];
    NSString *num = [reg substringFromIndex:1];
    if (c == 's' || c == 'd') return [@[@"0", @"1", @"2", @"16"] containsObject:num];
    if (c == 'w' || c == 'x') return [@[@"9", @"16", @"17"] containsObject:num];
    return NO;
}

// Branch fall-through / inversion. The block walker always emits a conditional
// branch as `b.<c> LT` followed by `b LF`, never using layout fall-through. When
// the block laid out next is one of the two targets, one branch is redundant:
//   • next == LF  → drop the `b LF` (fall straight through to it).
//   • next == LT  → invert the condition to `b.<!c> LF` and fall through to LT,
//     turning the loop-entry's *taken* forward branch into a not-taken one and
//     dropping the `b LF`. (A loop header `cmp; b.<c> body; b exit` with body laid
//     out next becomes `cmp; b.<!c> exit` + fall-through — one fewer taken branch
//     per iteration.) A lone `b L` with L laid out next is likewise dropped.
// Safe by construction: the two branch lines must be ADJACENT for the pattern to
// match, so there are no edge phi-copy `mov`s between them (those would break an
// inversion); the taken-edge copies the walker emits *before* the conditional run
// on both paths already, which inversion preserves.
// ── Redundant-reload peephole ────────────────────────────────────────────
//
// The spill peephole forwards a STORE to the load that follows it. It does not
// notice a slot being LOADED twice into the same register with nothing changing
// in between, which is what an index or a loop-invariant base looks like when
// it is slot-homed and read once per use:
//
//     ldr w17, [sp, #16624]     ; index
//     add x16, x16, w17, uxtw #2
//     ldr x16, [sp, #16640]
//     ldr w17, [sp, #16624]     ; same slot, same register, still live
//
// Within one basic block, a reload is redundant when the slot has not been
// stored to, the destination register has not been written, and no call has
// intervened. Conservative on every count: any label, branch, call or write to
// the register drops the fact.
// Same physical register, whatever view names it: writing `w16` zeroes the top
// half of `x16`, so a fact recorded about one view must die with the other.
// A register's number as written, without its view letter and without an
// arrangement or lane suffix.
static NSString *arm64RegNumText(NSString *r) {
    NSUInteger e = 1;
    while (e < r.length && [r characterAtIndex:e] != '.' && [r characterAtIndex:e] != '[')
        e++;
    return [r substringWithRange:NSMakeRange(1, e - 1)];
}

static BOOL sameArm64Reg(NSString *a, NSString *b) {
    if (!a || !b) return NO;
    if ([a isEqualToString:b]) return YES;
    unichar ca = [a characterAtIndex:0], cb = [b characterAtIndex:0];
    // Two views alias when they name the same physical register: w/x in the
    // general file, and b/h/s/d/q/v in the VECTOR file — writing `s8` zeroes
    // the rest of `d8` exactly as `w16` zeroes the top of `x16`. Knowing only
    // about w/x let a `d8` fact survive an `s8` write, and the next reload was
    // wrongly dropped (auto_cloak's Math.pow tests, caught by the corpus).
    BOOL gpA = (ca == 'w' || ca == 'x'), gpB = (cb == 'w' || cb == 'x');
    BOOL fpA = (ca=='b'||ca=='h'||ca=='s'||ca=='d'||ca=='q'||ca=='v');
    BOOL fpB = (cb=='b'||cb=='h'||cb=='s'||cb=='d'||cb=='q'||cb=='v');
    if (!((gpA && gpB) || (fpA && fpB))) return NO;
    // A vector instruction names its register with an arrangement or a lane
    // (`v31.4s`, `v31.s[1]`): that is still register 31. Comparing the whole
    // text let a `str q31` fact survive `dup v31.4s, w20`, and the next
    // `ldr q31` from that slot was dropped, so a spilled vector read whatever
    // v31 last held (#601).
    return [arm64RegNumText(a) isEqualToString:arm64RegNumText(b)];
}

// ── usra: a shifted term folded into its accumulator (#25) ─────────────
// The port's peepholeUsra explains: `acc + ((x >> k1) + (y >> k2))` in
// integer lanes becomes two usra/ssra into acc where the shifts stand.
static NSInteger simdRegNum(NSString *op) {
    NSString *t = [op stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if (t.length < 2) return -1;
    unichar c = [t characterAtIndex:0];
    if (c != 'v' && c != 'q' && c != 'd' && c != 's' && c != 'h' && c != 'b') return -1;
    NSInteger n = 0;
    NSUInteger i = 1;
    while (i < t.length && [t characterAtIndex:i] >= '0' && [t characterAtIndex:i] <= '9') {
        n = n * 10 + ([t characterAtIndex:i] - '0');
        i++;
    }
    if (i == 1) return -1;
    if (i < t.length && [t characterAtIndex:i] != '.' && [t characterAtIndex:i] != '[') return -1;
    return n;
}
static BOOL simdAccumulates(NSString *m) {
    static NSSet<NSString *> *acc = nil;
    if (!acc)
        acc = [NSSet setWithArray:@[@"usra", @"ssra", @"mla", @"mls", @"fmla", @"fmls", @"bsl", @"bit", @"bif",
                                    @"ins", @"sli", @"sri", @"umlal", @"umlal2", @"smlal", @"smlal2"]];
    return [acc containsObject:m];
}
static BOOL simdBranchy(NSString *m) {
    if ([m hasPrefix:@"b."]) return YES;
    return [@[@"b", @"bl", @"br", @"blr", @"ret", @"cbz", @"cbnz", @"tbz", @"tbnz"] containsObject:m];
}
static BOOL simdBarrier(NSString *ln) {
    NSString *t = [ln stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    return t.length == 0 || [t hasSuffix:@":"] || [t hasPrefix:@"."] || [t hasPrefix:@"//"];
}
// 1: the line reads SIMD register r; 2: it writes r without reading it; 0: neither.
static NSUInteger simdUse(NSArray *ops, NSString *m, NSInteger r) {
    if (!ops) return 1;
    BOOL w0 = mnemWritesReg0(m) && !simdAccumulates(m) && ops.count >= 1
              && [ops[0] rangeOfString:@"["].location == NSNotFound;
    for (NSUInteger k = 0; k < ops.count; k++) {
        if (k == 0 && w0) continue;
        if (simdRegNum(ops[k]) == r) return 1;
    }
    if (w0 && simdRegNum(ops[0]) == r) return 2;
    return 0;
}

+ (BOOL)simdDead:(NSArray<NSString *> *)lines after:(NSUInteger)j reg:(NSInteger)r {
    for (NSUInteger k = j + 1; k < lines.count; k++) {
        NSString *l = lines[k];
        if (simdBarrier(l)) return NO;
        NSString *m = nil;
        NSArray *o = [self parseAsmLine:l mnem:&m];
        if (!m || simdBranchy(m)) return NO;
        NSUInteger u = simdUse(o, m, r);
        if (u == 1) return NO;
        if (u == 2) return YES;
    }
    return NO;
}

+ (NSString *)peepholeUsra:(NSString *)text {
    NSMutableArray<NSString *> *lines = [[text componentsSeparatedByString:@"\n"] mutableCopy];
    for (NSUInteger i = 0; i + 1 < lines.count; i++) {
        NSString *m3 = nil, *m4 = nil;
        NSArray *o3 = simdBarrier(lines[i]) ? nil : [self parseAsmLine:lines[i] mnem:&m3];
        NSArray *o4 = simdBarrier(lines[i + 1]) ? nil : [self parseAsmLine:lines[i + 1] mnem:&m4];
        if (!o3 || !o4 || ![m3 isEqualToString:@"add"] || ![m4 isEqualToString:@"add"] || o3.count != 3 || o4.count != 3)
            continue;
        NSString *arr = o3[0];
        NSRange dot = [arr rangeOfString:@"."];
        if (![arr hasPrefix:@"v"] || dot.location == NSNotFound) continue;
        NSString *lanes = [arr substringFromIndex:dot.location];
        NSInteger rc = simdRegNum(o3[0]), rp = simdRegNum(o3[1]), rq = simdRegNum(o3[2]);
        NSInteger rd = simdRegNum(o4[0]), r41 = simdRegNum(o4[1]), r42 = simdRegNum(o4[2]);
        if (rc < 0 || rp < 0 || rq < 0 || rd < 0 || rp == rq) continue;
        if (!((r41 == rd && r42 == rc) || (r42 == rd && r41 == rc)) || rd == rc || rd == rp || rd == rq) continue;
        if (![o4[0] hasSuffix:lanes]) continue;
        NSInteger at[2] = {-1, -1};
        NSInteger want[2] = {rp, rq};
        BOOL ok = YES;
        for (NSUInteger s = 0; s < 2 && ok; s++) {
            for (NSInteger k = (NSInteger)i - 1; k >= 0; k--) {
                NSString *l = lines[(NSUInteger)k];
                if (simdBarrier(l)) { ok = NO; break; }
                NSString *m = nil;
                NSArray *o = [self parseAsmLine:l mnem:&m];
                if (!m || simdBranchy(m)) { ok = NO; break; }
                NSUInteger u = simdUse(o, m, want[s]);
                if (u == 2) {
                    if (([m isEqualToString:@"ushr"] || [m isEqualToString:@"sshr"]) && o.count == 3
                        && [o[0] hasSuffix:lanes] && [o[1] hasSuffix:lanes])
                        at[s] = k;
                    else
                        ok = NO;
                    break;
                }
                if (u == 1) { ok = NO; break; }
            }
            if (at[s] < 0) ok = NO;
        }
        if (!ok) continue;
        NSInteger first = at[0] < at[1] ? at[0] : at[1];
        for (NSUInteger k = (NSUInteger)first + 1; k < i && ok; k++) {
            if ((NSInteger)k == at[0] || (NSInteger)k == at[1]) continue;
            NSString *m = nil;
            NSArray *o = [self parseAsmLine:lines[k] mnem:&m];
            if (!m || simdUse(o, m, rd) != 0) ok = NO;
        }
        if (!ok || ![self simdDead:lines after:i + 1 reg:rc] || ![self simdDead:lines after:i + 1 reg:rp]
            || ![self simdDead:lines after:i + 1 reg:rq])
            continue;
        NSString *dn = o4[0];
        for (NSUInteger s = 0; s < 2; s++) {
            NSString *m = nil;
            NSArray *o = [self parseAsmLine:lines[(NSUInteger)at[s]] mnem:&m];
            lines[(NSUInteger)at[s]] = [NSString stringWithFormat:@"    %@ %@, %@, %@",
                                        [m isEqualToString:@"ushr"] ? @"usra" : @"ssra", dn, o[1], o[2]];
        }
        [lines removeObjectAtIndex:i + 1];
        [lines removeObjectAtIndex:i];
        i = (NSUInteger)first;
    }
    return [lines componentsJoinedByString:@"\n"];
}

// `and D, S, #c` then `cmp D, #0` is `ands D, S, #c`, and a later
// `cmp D, #0` while D holds goes too, when every flag reader up to the next
// flag write reads Z alone (eq/ne): ands clears C where cmp #0 sets it (#22:
// perlin's grad tests three bits of a hash, each per fcsel).
+ (NSString *)peepholeAndsFold:(NSString *)text {
    static NSSet<NSString *> *condSel = nil, *writers = nil, *neutral = nil;
    if (!condSel) {
        condSel = [NSSet setWithArray:@[@"fcsel", @"csel", @"csinc", @"csinv", @"csneg", @"cset", @"csetm", @"cinc", @"cneg"]];
        writers = [NSSet setWithArray:@[@"cmn", @"tst", @"adds", @"subs", @"ands", @"bics", @"negs", @"fcmp", @"fcmpe",
                                        @"ccmp", @"ccmn", @"fccmp", @"bl", @"blr", @"b", @"ret", @"br"]];
        neutral = [NSSet setWithArray:@[@"fcsel", @"csel", @"csinc", @"csinv", @"csneg", @"cset", @"csetm", @"fadd", @"fsub", @"fmul", @"fdiv", @"fmadd", @"fmsub", @"fnmadd", @"fnmsub", @"fnmul", @"fneg", @"fabs", @"fmov", @"mov", @"movz", @"movk", @"and", @"orr", @"eor", @"add", @"sub", @"lsl", @"lsr", @"asr", @"mul", @"madd", @"msub", @"ldr", @"ldrb", @"ldrh", @"ldrsw", @"str", @"strb", @"strh", @"ucvtf", @"scvtf", @"fcvtzu", @"fcvtzs", @"fcvt", @"sxtw", @"uxtw", @"ubfx", @"sbfx", @"tbz", @"tbnz"]];
    }
    BOOL (^eqNe)(NSString *) = ^BOOL(NSString *c) { return [c isEqualToString:@"eq"] || [c isEqualToString:@"ne"]; };
    BOOL (^barrier)(NSString *) = ^BOOL(NSString *t) {
        return t.length == 0 || [t hasSuffix:@":"] || [t hasPrefix:@"."] || [t hasPrefix:@"//"];
    };
    NSArray<NSString *> *lines = [text componentsSeparatedByString:@"\n"];
    NSMutableIndexSet *skip = [NSMutableIndexSet indexSet];
    NSMutableArray<NSString *> *out = [NSMutableArray arrayWithCapacity:lines.count];
    NSCharacterSet *ws = [NSCharacterSet whitespaceCharacterSet];
    for (NSUInteger i = 0; i < lines.count; i++) {
        NSString *ln = lines[i];
        if ([skip containsIndex:i]) continue;
        NSString *jm = nil;
        NSArray *jo = barrier([ln stringByTrimmingCharactersInSet:ws]) ? nil : [self parseAsmLine:ln mnem:&jm];
        BOOL done = NO;
        if (jo && [jm isEqualToString:@"and"] && jo.count == 3 && [jo[2] hasPrefix:@"#"] && i + 1 < lines.count) {
            NSString *D = jo[0];
            NSString *cm = nil;
            NSString *l1 = lines[i + 1];
            NSArray *co = barrier([l1 stringByTrimmingCharactersInSet:ws]) ? nil : [self parseAsmLine:l1 mnem:&cm];
            if (co && [cm isEqualToString:@"cmp"] && co.count == 2 && [co[0] isEqualToString:D] && [co[1] isEqualToString:@"#0"]) {
                NSMutableArray<NSNumber *> *drop = [NSMutableArray array];
                BOOL ok = YES, dHeld = YES;
                for (NSUInteger j = i + 2; j < lines.count; j++) {
                    NSString *l2 = lines[j];
                    if (barrier([l2 stringByTrimmingCharactersInSet:ws])) break;
                    NSString *m2 = nil;
                    NSArray *o2 = [self parseAsmLine:l2 mnem:&m2];
                    if (!o2 || !m2) { ok = NO; break; }
                    if ([m2 isEqualToString:@"cmp"]) {
                        if (dHeld && o2.count == 2 && [o2[0] isEqualToString:D] && [o2[1] isEqualToString:@"#0"]) {
                            [drop addObject:@(j)];
                            continue;
                        }
                        break;
                    }
                    if ([m2 hasPrefix:@"b."]) {
                        if (!eqNe([m2 substringFromIndex:2])) { ok = NO; break; }
                        continue;
                    }
                    if ([condSel containsObject:m2]) {
                        if (o2.count < 1 || !eqNe(o2.lastObject)) { ok = NO; break; }
                        if (sameArm64Reg(o2[0], D)) dHeld = NO;
                        continue;
                    }
                    if ([writers containsObject:m2]) break;
                    if (![neutral containsObject:m2]) { ok = NO; break; }
                    if (o2.count >= 1 && mnemWritesReg0(m2) && sameArm64Reg(o2[0], D)) dHeld = NO;
                }
                if (ok) {
                    // The mnemonic is the first word: keep the indent before it.
                    NSUInteger at = 0;
                    while (at < ln.length && ([ln characterAtIndex:at] == ' ' || [ln characterAtIndex:at] == '\t')) at++;
                    [out addObject:[NSString stringWithFormat:@"%@ands %@", [ln substringToIndex:at],
                                    [ln substringFromIndex:at + 4]]];
                    [skip addIndex:i + 1];
                    for (NSNumber *k in drop) [skip addIndex:k.unsignedIntegerValue];
                    done = YES;
                }
            }
        }
        if (!done) [out addObject:ln];
    }
    return [out componentsJoinedByString:@"\n"];
}

// A compare the flags already hold: `cmp w2, #0` again, after only
// instructions that leave the flags and both its registers alone (the fcsels
// of one condition, each re-testing it: #22, perlin's grad).
// ── Inline asm is the user's ──────────────────────────────────────────
//
// emitInsn brackets an asm body with `// inline asm` and `// end inline asm`.
// The rewriting peepholes never see the body (#306): XTArm64HideAsm takes each
// body out into `bodies`, leaving the two markers side by side, and
// XTArm64RestoreAsm puts them back. Every peephole treats a comment line as a
// barrier, so the pair drops what each knows about registers, slots and flags;
// peepholeSpills keeps every store in a function with a body (#305). The slot
// passes after the chain (expandStagedSlots, elideLeafFrame, tbzInRange) see
// the restored text. Mirrored in the port (hideAsm/restoreAsm).
static NSString *XTArm64HideAsm(NSString *text, NSMutableArray<NSArray<NSString *> *> *bodies) {
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    NSMutableArray<NSString *> *body = nil;
    NSCharacterSet *ws = [NSCharacterSet whitespaceCharacterSet];
    for (NSString *ln in [text componentsSeparatedByString:@"\n"]) {
        NSString *t = [ln stringByTrimmingCharactersInSet:ws];
        if (body) {
            if (![t isEqualToString:@"// end inline asm"]) { [body addObject:ln]; continue; }
            [bodies addObject:body];
            body = nil;
        } else if ([t isEqualToString:@"// inline asm"]) {
            body = [NSMutableArray array];
        }
        [out addObject:ln];
    }
    if (body) [bodies addObject:body];      // unterminated: to the end
    return [out componentsJoinedByString:@"\n"];
}

// The peepholed text with each body back after its opening marker; the text
// as emitted (`orig`) when a marker went missing on the way.
static NSString *XTArm64RestoreAsm(NSString *text, NSArray<NSArray<NSString *> *> *bodies, NSString *orig) {
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    NSUInteger k = 0;
    NSCharacterSet *ws = [NSCharacterSet whitespaceCharacterSet];
    for (NSString *ln in [text componentsSeparatedByString:@"\n"]) {
        [out addObject:ln];
        if ([[ln stringByTrimmingCharactersInSet:ws] isEqualToString:@"// inline asm"]) {
            if (k >= bodies.count) return orig;
            [out addObjectsFromArray:bodies[k]];
            k++;
        }
    }
    if (k != bodies.count) return orig;
    return [out componentsJoinedByString:@"\n"];
}

// The base register a writeback address writes: `[xN, #i]!` (pre-index) and
// `[xN], #i` / `[xN], xM` (post-index). nil for any other line.
static NSString *XTArm64WritebackBase(NSString *line) {
    NSCharacterSet *ws = [NSCharacterSet whitespaceCharacterSet];
    NSString *t = [line stringByTrimmingCharactersInSet:ws];
    NSRange lb = [t rangeOfString:@"["];
    if (lb.location == NSNotFound) return nil;
    NSRange rb = [t rangeOfString:@"]"];
    if (rb.location == NSNotFound || rb.location < lb.location) return nil;
    NSString *after = [[t substringFromIndex:rb.location + 1] stringByTrimmingCharactersInSet:ws];
    if (![after hasPrefix:@"!"] && ![after hasPrefix:@","]) return nil;
    NSString *inner = [t substringWithRange:NSMakeRange(lb.location + 1, rb.location - lb.location - 1)];
    NSRange c = [inner rangeOfString:@","];
    return [(c.location == NSNotFound ? inner : [inner substringToIndex:c.location]) stringByTrimmingCharactersInSet:ws];
}

+ (NSString *)peepholeRedundantCmp:(NSString *)text {
    static NSSet<NSString *> *neutral = nil;
    if (!neutral)
        neutral = [NSSet setWithArray:@[@"fcsel", @"csel", @"csinc", @"csinv", @"csneg", @"cset", @"csetm", @"fadd", @"fsub", @"fmul", @"fdiv", @"fmadd", @"fmsub", @"fnmadd", @"fnmsub", @"fnmul", @"fneg", @"fabs", @"fmov", @"mov", @"movz", @"movk", @"and", @"orr", @"eor", @"add", @"sub", @"lsl", @"lsr", @"asr", @"mul", @"madd", @"msub", @"ldr", @"ldrb", @"ldrh", @"ldrsw", @"str", @"strb", @"strh", @"ucvtf", @"scvtf", @"fcvtzu", @"fcvtzs", @"fcvt", @"sxtw", @"uxtw", @"ubfx", @"sbfx", @"tbz", @"tbnz"]];
    NSArray<NSString *> *lines = [text componentsSeparatedByString:@"\n"];
    NSMutableArray<NSString *> *out = [NSMutableArray arrayWithCapacity:lines.count];
    NSString *last = nil, *ra = nil, *rb = nil;
    for (NSString *ln in lines) {
        NSString *t = [ln stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if (t.length == 0 || [t hasSuffix:@":"] || [t hasPrefix:@"."] || [t hasPrefix:@"//"]) {
            last = nil;
            [out addObject:ln];
            continue;
        }
        NSString *jm = nil;
        NSArray *jo = [self parseAsmLine:ln mnem:&jm];
        if (!jo || !jm) {
            last = nil;
            [out addObject:ln];
            continue;
        }
        if ([jm isEqualToString:@"cmp"] && jo.count == 2) {
            if (last && [last isEqualToString:t])
                continue;                           // the flags hold it already
            last = t;
            ra = jo[0];
            rb = jo[1];
            [out addObject:ln];
            continue;
        }
        if (last) {
            if (![neutral containsObject:jm])
                last = nil;
            else if (jo.count >= 1 && mnemWritesReg0(jm)) {
                NSString *w = jo[0];
                if (sameArm64Reg(w, ra) || sameArm64Reg(w, rb))
                    last = nil;
            }
            // A writeback address writes its base too (#306).
            NSString *wb = XTArm64WritebackBase(ln);
            if (last && wb && (sameArm64Reg(wb, ra) || sameArm64Reg(wb, rb)))
                last = nil;
        }
        [out addObject:ln];
    }
    return [out componentsJoinedByString:@"\n"];
}

+ (NSString *)peepholeRedundantReloads:(NSString *)text {
    NSArray<NSString *> *lines = [text componentsSeparatedByString:@"\n"];
    NSMutableArray<NSString *> *out = [NSMutableArray arrayWithCapacity:lines.count];
    NSMutableDictionary<NSString *, NSString *> *held = [NSMutableDictionary dictionary];  // off -> reg
    NSString *m = nil, *r = nil, *o = nil;
    for (NSString *ln in lines) {
        NSString *t = [ln stringByTrimmingCharactersInSet:
                       [NSCharacterSet whitespaceCharacterSet]];
        if (t.length == 0 || [t hasSuffix:@":"] || [t hasPrefix:@"."] || [t hasPrefix:@"//"]) {
            [held removeAllObjects];                      // block boundary / directive
            [out addObject:ln];
            continue;
        }
        NSString *jm = nil;
        NSArray *jo = [self parseAsmLine:ln mnem:&jm];
        if (!jm) { [held removeAllObjects]; [out addObject:ln]; continue; }
        if ([@[@"b", @"bl", @"br", @"blr", @"ret", @"cbz", @"cbnz",
               @"tbz", @"tbnz"] containsObject:jm]
            || [jm hasPrefix:@"b."]) {
            [held removeAllObjects];                      // call/branch: registers gone
            [out addObject:ln];
            continue;
        }
        // A pair op touches TWO registers and `mnemWritesReg0` only names the
        // first, so never try to track through one.
        if ([jm isEqualToString:@"ldp"] || [jm isEqualToString:@"stp"]) {
            [held removeAllObjects];
            [out addObject:ln];
            continue;
        }
        if ([self parseSpLine:ln mnem:&m reg:&r off:&o]) {
            if ([m isEqualToString:@"ldr"]) {
                NSString *cur = held[o];
                if (cur && [cur isEqualToString:r]) continue;   // already there — drop
                // This load redefines r; anything else believed to be in r is stale.
                for (NSString *k in held.allKeys)
                    if (sameArm64Reg(held[k], r)) [held removeObjectForKey:k];
                held[o] = r;
                [out addObject:ln];
                continue;
            }
            if ([m isEqualToString:@"str"]) {
                // An sp-relative store writes exactly this slot, so only this
                // slot's fact changes. (strb/strh write PART of it — the record
                // would be a lie for a later full-width load, so drop it.)
                held[o] = r;
                [out addObject:ln];
                continue;
            }
            [held removeAllObjects];
            [out addObject:ln];
            continue;
        }
        // A store through any other base could land anywhere in the frame —
        // c[i] = … writes through a pointer into a stack array — so nothing
        // believed about any slot survives it.
        if ([jm hasPrefix:@"st"]) {
            [held removeAllObjects];
            [out addObject:ln];
            continue;
        }
        // A plain instruction: whatever it writes invalidates that register.
        if (jo.count >= 1 && mnemWritesReg0(jm)) {
            NSString *w = jo[0];
            for (NSString *k in held.allKeys)
                if (sameArm64Reg(held[k], w)) [held removeObjectForKey:k];
        }
        // A writeback address writes its base too (#306).
        NSString *wb = XTArm64WritebackBase(ln);
        if (wb)
            for (NSString *k in held.allKeys)
                if (sameArm64Reg(held[k], wb)) [held removeObjectForKey:k];
        [out addObject:ln];
    }
    return [out componentsJoinedByString:@"\n"];
}

// A LEAF that never touches its frame needs no frame. Every function opens
// with `stp x29, x30, [sp, #-N]!; mov x29, sp`, which for a method such as
// `return v + k` is four instructions of overhead around two of work, paid on
// every call — poly_dispatch makes 768 million of them. Decided on the FINAL
// text, after every peephole, because only then is it known that no slot
// access survived: the function is frameless when nothing but the prologue and
// its matching `ldp x29, x30, [sp], #N` epilogues names sp, x29, x30 or the
// frame base x28, and nothing calls (a call needs x30 saved). Then those lines
// go and x29/x30 stay the caller's, which is what a frameless leaf is under
// AAPCS64. A checked build keeps every frame: its trap reporter walks the x29
// chain and recovers parameters from the frame.
static BOOL arm64TokByte(unichar c) {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9')
        || c == '_' || c == '$' || c == '.';
}

static BOOL arm64NamesFrameReg(NSString *t) {
    static NSSet *frameRegs;
    if (!frameRegs) frameRegs = [NSSet setWithArray:@[@"sp", @"wsp", @"x29", @"w29", @"fp",
                                                      @"x30", @"w30", @"lr", @"x28", @"w28"]];
    NSUInteger n = t.length, i = 0;
    while (i < n) {
        if (!arm64TokByte([t characterAtIndex:i])) { i++; continue; }
        NSUInteger j = i;
        while (j < n && arm64TokByte([t characterAtIndex:j])) j++;
        if ([frameRegs containsObject:[t substringWithRange:NSMakeRange(i, j - i)]]) return YES;
        i = j;
    }
    return NO;
}

+ (NSString *)elideLeafFrame:(NSString *)text {
    if (sArm64MSFns) return text;
    NSArray<NSString *> *lines = [text componentsSeparatedByString:@"\n"];
    NSCharacterSet *ws = [NSCharacterSet whitespaceCharacterSet];
    NSString *pre = @"stp x29, x30, [sp, #-";
    NSInteger pro = -1;
    NSString *size = nil;
    for (NSUInteger i = 0; i < lines.count; i++) {
        NSString *t = [lines[i] stringByTrimmingCharactersInSet:ws];
        if ([t hasPrefix:pre] && [t hasSuffix:@"]!"]) {
            pro = (NSInteger)i;
            size = [t substringWithRange:NSMakeRange(pre.length, t.length - pre.length - 2)];
            break;
        }
    }
    if (pro < 0 || (NSUInteger)pro + 1 >= lines.count) return text;
    if (![[lines[pro + 1] stringByTrimmingCharactersInSet:ws] isEqualToString:@"mov x29, sp"])
        return text;
    NSString *epi = [NSString stringWithFormat:@"ldp x29, x30, [sp], #%@", size];
    static NSSet *calls;
    if (!calls) calls = [NSSet setWithArray:@[@"bl", @"blr", @"blraa", @"blraaz", @"blrab",
                                              @"blrabz", @"svc", @"hvc", @"smc"]];
    NSMutableIndexSet *drop = [NSMutableIndexSet indexSet];
    [drop addIndex:(NSUInteger)pro];
    [drop addIndex:(NSUInteger)pro + 1];
    for (NSUInteger i = 0; i < lines.count; i++) {
        if ([drop containsIndex:i]) continue;
        NSString *t = [lines[i] stringByTrimmingCharactersInSet:ws];
        if ([t isEqualToString:epi]) { [drop addIndex:i]; continue; }
        NSRange sp = [t rangeOfCharacterFromSet:ws];
        NSString *mnem = sp.location == NSNotFound ? t : [t substringToIndex:sp.location];
        if ([calls containsObject:mnem]) return text;
        if (arm64NamesFrameReg(t)) return text;
    }
    NSMutableArray<NSString *> *kept = [NSMutableArray array];
    for (NSUInteger i = 0; i < lines.count; i++)
        if (![drop containsIndex:i]) [kept addObject:lines[i]];
    return [kept componentsJoinedByString:@"\n"];
}

+ (NSString *)peepholeFallthrough:(NSString *)text {
    static NSDictionary *inv;
    if (!inv) inv = @{@"eq":@"ne",@"ne":@"eq",@"lo":@"hs",@"hs":@"lo",
                      @"ls":@"hi",@"hi":@"ls",@"lt":@"ge",@"ge":@"lt",
                      @"le":@"gt",@"gt":@"le",@"mi":@"pl",@"pl":@"mi",
                      @"cc":@"cs",@"cs":@"cc",@"vs":@"vc",@"vc":@"vs",
                      @"cbz":@"cbnz",@"cbnz":@"cbz",@"tbz":@"tbnz",@"tbnz":@"tbz"};
    NSMutableArray<NSString *> *lines = [[text componentsSeparatedByString:@"\n"] mutableCopy];
    NSString *(^labelOf)(NSString *) = ^NSString *(NSString *ln){
        NSString *t = [ln stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        return ([t hasSuffix:@":"] && t.length > 1) ? [t substringToIndex:t.length - 1] : nil;
    };
    NSInteger (^nextReal)(NSUInteger) = ^NSInteger(NSUInteger i){
        for (NSUInteger j = i + 1; j < lines.count; j++)
            if ([[lines[j] stringByTrimmingCharactersInSet:
                  [NSCharacterSet whitespaceCharacterSet]] length]) return (NSInteger)j;
        return -1;
    };
    BOOL again = YES;
    while (again) {
        again = NO;
        for (NSUInteger i = 0; i < lines.count; i++) {
            NSString *t = [lines[i] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
            // Lone unconditional `b L` immediately before `L:` → fall through.
            if ([t hasPrefix:@"b "]) {
                NSString *tgt = [t substringFromIndex:2];
                NSInteger j = nextReal(i);
                if (j >= 0 && [labelOf(lines[j]) isEqualToString:tgt]) {
                    [lines removeObjectAtIndex:i]; again = YES; break;
                }
                continue;
            }
            // Conditional `b.<c> LT` or `cb(n)z reg, LT`, then `b LF`, then a label.
            BOOL isDot = [t hasPrefix:@"b."];
            BOOL isTb  = [t hasPrefix:@"tbz "] || [t hasPrefix:@"tbnz "];
            BOOL isCb  = isTb || [t hasPrefix:@"cbz "] || [t hasPrefix:@"cbnz "];
            if (!isDot && !isCb) continue;
            NSInteger j = nextReal(i);
            if (j < 0) continue;
            NSString *jt = [lines[j] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
            if (![jt hasPrefix:@"b "]) continue;          // need an adjacent uncond branch
            NSString *LF = [jt substringFromIndex:2];
            NSInteger k = nextReal(j);
            if (k < 0) continue;
            NSString *nextLbl = labelOf(lines[k]);
            if (!nextLbl) continue;
            // Parse the conditional's mnemonic, register (cb only), and target LT.
            NSString *mnem, *reg = nil, *LT;
            if (isDot) {
                NSRange sp = [t rangeOfString:@" "];
                mnem = [t substringToIndex:sp.location];               // "b.lo"
                LT = [[t substringFromIndex:sp.location + 1]
                       stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
            } else {
                NSRange sp = [t rangeOfString:@" "];
                mnem = [t substringToIndex:sp.location];               // "cbz"/"cbnz"
                NSArray *ops = [[t substringFromIndex:sp.location + 1] componentsSeparatedByString:@","];
                if (ops.count != (isTb ? 3 : 2)) continue;
                // tbz/tbnz: the register and the bit, which stay as they are.
                reg = [ops[0] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
                if (isTb) reg = [NSString stringWithFormat:@"%@, %@", reg,
                    [ops[1] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]]];
                LT  = [ops.lastObject stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
            }
            if ([nextLbl isEqualToString:LF]) {
                // Uncond target is laid out next → drop the `b LF`.
                [lines removeObjectAtIndex:j]; again = YES; break;
            }
            if ([nextLbl isEqualToString:LT]) {
                // Cond target is next → invert condition, branch to LF, drop `b LF`.
                NSString *cc = isDot ? [mnem substringFromIndex:2] : mnem;
                NSString *ic = inv[cc];
                if (!ic) continue;
                lines[i] = isDot
                    ? [NSString stringWithFormat:@"    b.%@ %@", ic, LF]
                    : [NSString stringWithFormat:@"    %@ %@, %@", ic, reg, LF];
                [lines removeObjectAtIndex:j]; again = YES; break;
            }
        }
    }
    return [lines componentsJoinedByString:@"\n"];
}

// `reg` (x16 or w16 and so on) or the other width of the same register.
static BOOL mentionsEitherWidth(NSString *line, NSString *reg) {
    if (lineMentionsReg(line, reg)) return YES;
    if (reg.length < 2) return NO;
    unichar c = [reg characterAtIndex:0];
    if (c != 'x' && c != 'w') return NO;
    NSString *other = [(c == 'x' ? @"w" : @"x") stringByAppendingString:[reg substringFromIndex:1]];
    return lineMentionsReg(line, other);
}

// Whether `dst` is dead from line `start` on. A conditional branch does not
// end its life (#1350): it is live if the branch reads it, or if either path
// reads it before writing it, the fall-through scanned on and the taken path
// from its label (a few branches deep). An unconditional transfer, a label or
// a directive ends the scan dead. As the port's scratchDeadFrom.
+ (BOOL)scratchDeadFrom:(NSArray<NSString *> *)lines start:(NSUInteger)start reg:(NSString *)dst depth:(NSUInteger)depth {
    for (NSUInteger j = start; j < lines.count; j++) {
        NSString *t = [lines[j] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if (t.length == 0) continue;
        if ([t hasSuffix:@":"]) return YES;                // block boundary: scratch dead-out
        NSString *jm = nil; NSArray *jo = [self parseAsmLine:lines[j] mnem:&jm];
        if (!jo) return YES;
        BOOL cond = [jm hasPrefix:@"b."] || [@[@"cbz", @"cbnz", @"tbz", @"tbnz"] containsObject:jm];
        if (cond) {
            if (mentionsEitherWidth(lines[j], dst)) return NO;
            if (depth < 4 && jo.count > 0) {
                NSString *want = [[jo.lastObject stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]]
                                  stringByAppendingString:@":"];
                for (NSUInteger k = 0; k < lines.count; k++) {
                    NSString *lk = [lines[k] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
                    if ([lk isEqualToString:want]) {
                        if (![self scratchDeadFrom:lines start:k + 1 reg:dst depth:depth + 1]) return NO;
                        break;
                    }
                }
            }
            continue;
        }
        if (!mnemWritesReg0(jm)) {                          // branch/ret/store/cmp
            if ([@[@"b", @"bl", @"br", @"blr", @"ret"] containsObject:jm]) return YES;   // dead-out
            if (mentionsEitherWidth(lines[j], dst)) return NO;
            continue;
        }
        if (mentionsEitherWidth(lines[j], dst)) {
            // pure overwrite of dst (def, no read) → dead; else live. Writing
            // either width replaces the whole register, except for the
            // instructions that keep part of their destination.
            for (NSUInteger k = 1; k < jo.count; k++)
                if (mentionsEitherWidth(jo[k], dst)) return NO;
            if ([@[@"movk", @"bfi", @"bfxil", @"bfm"] containsObject:jm]) return NO;
            return mentionsEitherWidth(jo[0], dst);
        }
    }
    return YES;
}

+ (NSString *)peepholeCopyProp:(NSString *)text {
    NSMutableArray<NSString *> *lines = [[text componentsSeparatedByString:@"\n"] mutableCopy];
    BOOL again = YES;
    while (again) {
        again = NO;
        for (NSUInteger i = 0; i + 1 < lines.count; i++) {
            NSString *mm = nil;
            NSArray *mo = [self parseAsmLine:lines[i] mnem:&mm];
            if (!mo || mo.count != 2) continue;
            if (![mm isEqualToString:@"fmov"] && ![mm isEqualToString:@"mov"]) continue;
            NSString *dst = mo[0], *src = mo[1];
            if ([dst isEqualToString:src] || !isScratchDst(dst)) continue;
            // src must be a plain register (not an immediate / shifted form).
            if ([src hasPrefix:@"#"] || [src rangeOfString:@" "].location != NSNotFound) continue;

            NSString *cm = nil;
            NSArray *co = [self parseAsmLine:lines[i + 1] mnem:&cm];
            if (!co || co.count == 0) continue;
            // An FP register source (`s27`/`d5`/`v3` — NOT `sp`) may only be
            // propagated into a reg-reg move, and that move must then be an
            // `fmov`: substituting it into a GP `mov` leaves the invalid
            // `mov w0, s27`, and into any GP arithmetic op an unassemblable
            // operand. Exposed when a `fmov wS, sN; mov w0, wS` reduction-return
            // pair collapsed (bug 203 follow-up). GP↔GP propagation is unchanged.
            BOOL srcFP = src.length > 1
                && ([src hasPrefix:@"s"] || [src hasPrefix:@"d"] || [src hasPrefix:@"v"])
                && [[NSCharacterSet decimalDigitCharacterSet] characterIsMember:[src characterAtIndex:1]];
            if (srcFP && !(([cm isEqualToString:@"mov"] || [cm isEqualToString:@"fmov"])
                           && co.count == 2))
                continue;
            // Substitute dst→src in the consumer's SOURCE operands (1..) that are
            // exactly dst; operand 0 (the write target) is left alone.
            BOOL used = NO;
            NSMutableArray *no = [co mutableCopy];
            for (NSUInteger k = 1; k < no.count; k++)
                if ([no[k] isEqualToString:dst]) { no[k] = src; used = YES; }
            // A memory operand names its base inside brackets, so an exact
            // match never fires for `mov x16, x12; ldr w17, [x16]` — the copy
            // survived in front of essentially every load in a hot loop. Rewrite
            // the base of the simple forms `[dst]` and `[dst, #imm]` too, and
            // only when the operand is last and the line has no writeback (`!`),
            // so a pre/post-indexed form — which WRITES the base — is left alone.
            if (!used && !srcFP && [src hasPrefix:@"x"]
                && [lines[i + 1] rangeOfString:@"!"].location == NSNotFound) {
                NSUInteger last = no.count - 1;
                if (no.count >= 2) {
                    NSString *opnd = no[last];
                    NSString *plain = [NSString stringWithFormat:@"[%@]", dst];
                    NSString *pre = [NSString stringWithFormat:@"[%@, #", dst];
                    if ([opnd isEqualToString:plain]) {
                        no[last] = [NSString stringWithFormat:@"[%@]", src];
                        used = YES;
                    } else if ([opnd hasPrefix:pre] && [opnd hasSuffix:@"]"]) {
                        no[last] = [NSString stringWithFormat:@"[%@, #%@",
                                    src, [opnd substringFromIndex:pre.length]];
                        used = YES;
                    }
                }
            }
            if (!used) continue;
            NSString *outMnem = srcFP ? @"fmov" : cm;  // GP←FP reg move is fmov, never mov
            // dst must be dead after the consumer.
            BOOL dstWrittenByCons = mnemWritesReg0(cm) && [co[0] isEqualToString:dst];
            BOOL dead = dstWrittenByCons;
            if (!dead)
                dead = [self scratchDeadFrom:lines start:i + 2 reg:dst depth:0];
            if (!dead) continue;
            // Apply: rebuild the consumer, drop the move.
            NSString *lead = [lines[i + 1] substringToIndex:
                [lines[i + 1] rangeOfString:cm].location];   // preserve indentation
            lines[i + 1] = [NSString stringWithFormat:@"%@%@ %@", lead, outMnem,
                            [no componentsJoinedByString:@", "]];
            [lines removeObjectAtIndex:i];
            again = YES;
            break;
        }
    }
    return [lines componentsJoinedByString:@"\n"];
}

// ── Vector register allocation (linear-scan with reuse) ──────────────────
//
// Vector (NEON) values are loop-local: a reduction accumulator phi is reduced
// to a scalar at its loop exit, and the per-iteration body temps die each
// iteration. So disjoint vectorised loops can REUSE the same v-registers — a
// naive "assign sequentially, cap at 15" scheme exhausts and collides once a
// function has more than a handful of vectorised loops.
//
// Each vector phi result is coalesced with its incoming values onto ONE
// register: the reduction accumulator is associative and updated in place, so
// the back-edge needs no copy. Registers come from a pool DISJOINT from the FP
// allocator's home registers (d8-d15) and its d0-d7/d16-d17 scratch — v18..v31
// — so a function mixing float scalars and an int reduction can't alias. A
// vectorised loop body contains no calls (the recogniser forbids them), so
// these caller-saved registers are safe across the loop.
// Lane groups (see laneOf). A broadcast qualifies when it splats a 32-bit
// scalar Load in its block that nothing else reads, every use of the
// broadcast is a vector multiply, and the vector is four lanes. Four of them
// whose loads read `base`, `base+1`, `base+2`, `base+3` (elements) from one
// memory state (so no store comes between) form a group; the vector load
// replaces the four scalar ones at the first broadcast, and each multiply
// reads its lane: the dup and three of every four loads go.
+ (void)computeLaneGroupsForCtx:(XTArm64FnCtx *)ctx {
    XTIRFunction *fn = ctx.fn;
    ctx.laneOf = [NSMutableDictionary dictionary];
    ctx.laneLeader = [NSMutableDictionary dictionary];
    ctx.laneAddr = [NSMutableDictionary dictionary];
    ctx.laneSkip = [NSMutableSet set];
    NSCountedSet<NSNumber *> *uses = [NSCountedSet set];
    NSMutableDictionary<NSNumber *, NSMutableArray<XTIRInsn *> *> *usersOf = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber *, XTIRInsn *> *defOf = [NSMutableDictionary dictionary];
    for (XTIRBlock *bb in fn.blocks) {
        NSMutableArray<XTIRInsn *> *all = [NSMutableArray arrayWithArray:bb.phiNodes];
        [all addObjectsFromArray:bb.instructions];
        if (bb.terminator) [all addObject:bb.terminator];
        for (XTIRInsn *insn in all) {
            if (insn.result) defOf[@(insn.result.valueId)] = insn;
            for (XTIROperand *o in insn.operands)
                if (o.kind == XTIROperandKindUse) {
                    [uses addObject:@(o.valueId)];
                    NSMutableArray *a = usersOf[@(o.valueId)];
                    if (!a) { a = [NSMutableArray array]; usersOf[@(o.valueId)] = a; }
                    [a addObject:insn];
                }
        }
    }
    for (XTIRBlock *bb in fn.blocks) {
        // Candidates in block order: @[splat, base value id, element offset, memory id].
        NSMutableArray<NSArray *> *cands = [NSMutableArray array];
        NSMutableSet<XTIRInsn *> *inBlock = [NSMutableSet setWithArray:bb.instructions];
        for (XTIRInsn *sp in bb.instructions) {
            if (sp.opcode != XTIROpVSplat || !sp.result || sp.operands.count < 1) continue;
            if (sp.result.type.vecBytes != 16) continue;
            XTIRType *lane = sp.result.type.pointeeType;
            if (!lane || lane.byteWidth != 4) continue;
            XTIROperand *so = sp.operands[0];
            if (so.kind != XTIROperandKindUse || [uses countForObject:@(so.valueId)] != 1) continue;
            XTIRInsn *ld = defOf[@(so.valueId)];
            if (!ld || ld.opcode != XTIROpLoad || ![inBlock containsObject:ld] || ld.operands.count < 2) continue;
            if (ld.operands[0].kind != XTIROperandKindUse || ld.operands[1].kind != XTIROperandKindUse) continue;
            BOOL allMul = [uses countForObject:@(sp.result.valueId)] > 0;
            for (XTIRInsn *u in usersOf[@(sp.result.valueId)])
                if (u.opcode != XTIROpVMul) allMul = NO;
            if (!allMul) continue;
            XTIRValueId base = ld.operands[0].valueId;
            int64_t off = 0;
            XTIRInsn *ad = defOf[@(base)];
            if (ad && ad.opcode == XTIROpElementAddr && ad.operands.count == 2 &&
                ad.operands[0].kind == XTIROperandKindUse && ad.operands[1].kind == XTIROperandKindImmI &&
                ad.result.type.pointeeType.byteWidth == 4) {
                base = ad.operands[0].valueId;
                off = ad.operands[1].intValue;
            }
            [cands addObject:@[ sp, @(base), @(off), @(ld.operands[1].valueId) ]];
        }
        NSMutableSet<NSNumber *> *taken = [NSMutableSet set];
        for (NSUInteger i = 0; i < cands.count; i++) {
            XTIRInsn *lead = cands[i][0];
            if ([taken containsObject:@(lead.result.valueId)]) continue;
            int64_t o0 = [cands[i][2] longLongValue];
            if (o0 * 4 < -256 || o0 * 4 + 16 > 4096 || (o0 * 4 > 255 && (o0 * 4) % 16 != 0)) continue;
            XTIRInsn *mem[4] = { nil, nil, nil, nil };
            for (NSUInteger j = i; j < cands.count; j++) {
                if (![cands[j][1] isEqual:cands[i][1]] || ![cands[j][3] isEqual:cands[i][3]]) continue;
                int64_t d = [cands[j][2] longLongValue] - o0;
                XTIRInsn *spj = cands[j][0];
                if (d < 0 || d > 3 || mem[d] || [taken containsObject:@(spj.result.valueId)]) continue;
                mem[d] = spj;
            }
            if (!mem[0] || !mem[1] || !mem[2] || !mem[3] || mem[0] != lead) continue;
            for (int k = 0; k < 4; k++) {
                NSNumber *v = @(mem[k].result.valueId);
                [taken addObject:v];
                ctx.laneOf[v] = @(k);
                ctx.laneLeader[v] = @(lead.result.valueId);
                [ctx.laneSkip addObject:@(mem[k].operands[0].valueId)];      // its scalar load
                if (k) [ctx.laneSkip addObject:v];                             // a member broadcast
            }
            ctx.laneAddr[@(lead.result.valueId)] = @[ [XTIROperand useWithValueId:(XTIRValueId)[cands[i][1] unsignedLongLongValue]],
                                                      @(o0 * 4) ];
        }
    }
}

// Whether a vector phi's incoming value must keep its own register (#220): it
// is made before the phi's block (index h) and something other than the phi
// reads it in that block or after (a loop's bound, read on every pass).
// Coalesced, the phi's updates would overwrite it. As the port.
static BOOL vecPhiInLive(XTIRFunction* fn, XTIRInsn* p, NSUInteger h, XTIRValueId v)
    {
    NSInteger dv = -1;
    NSUInteger nb = fn.blocks.count;
    for (NSUInteger b = 0; b < nb && dv < 0; b++)
        {
        XTIRBlock* bb = fn.blocks[b];
        for (XTIRInsn* q in bb.phiNodes)
            if (dv < 0 && q.result && q.result.valueId == v)
                dv = (NSInteger)b;
        for (XTIRInsn* q in bb.instructions)
            if (dv < 0 && q.result && q.result.valueId == v)
                dv = (NSInteger)b;
        }
    if (dv >= (NSInteger)h)
        return NO;
    for (NSUInteger b = h; b < nb; b++)
        {
        XTIRBlock* bb = fn.blocks[b];
        NSMutableArray<XTIRInsn*>* all = [NSMutableArray arrayWithArray:bb.phiNodes];
        [all addObjectsFromArray:bb.instructions];
        if (bb.terminator)
            [all addObject:bb.terminator];
        for (XTIRInsn* u in all)
            {
            if (u == p)
                continue;
            for (XTIROperand* o in u.operands)
                if (o.kind == XTIROperandKindUse && o.valueId == v)
                    return YES;
            }
        }
    return NO;
    }

+ (void)allocateVectorRegistersForCtx:(XTArm64FnCtx *)ctx {
    XTIRFunction *fn = ctx.fn;
    // All vector-typed SSA values (phi results + vector-op results).
    NSMutableSet<NSNumber *> *vecVals = [NSMutableSet set];
    for (XTIRBlock *bb in fn.blocks) {
        for (XTIRInsn *p in bb.phiNodes)
            if (p.result && p.result.type.kind == XTIRTypeKindVec) [vecVals addObject:@(p.result.valueId)];
        for (XTIRInsn *i in bb.instructions)
            if (i.result && i.result.type.kind == XTIRTypeKindVec) [vecVals addObject:@(i.result.valueId)];
    }
    if (vecVals.count == 0) return;

    // Coalesce: each vector phi's incoming values share the phi result's class.
    NSMutableDictionary<NSNumber *, NSNumber *> *canon = [NSMutableDictionary dictionary];
    for (NSUInteger hb = 0; hb < fn.blocks.count; hb++)
        for (XTIRInsn *p in fn.blocks[hb].phiNodes) {
            if (!p.result || p.result.type.kind != XTIRTypeKindVec) continue;
            for (XTIROperand *o in p.operands)
                if (o.kind == XTIROperandKindUse && !vecPhiInLive(fn, p, hb, o.valueId))
                    canon[@(o.valueId)] = @(p.result.valueId);
        }
    // A lane group's broadcasts share the one register the vector load fills.
    for (NSNumber *v in ctx.laneLeader)
        if (![ctx.laneLeader[v] isEqual:v]) canon[v] = ctx.laneLeader[v];
    XTIRValueId (^classOf)(XTIRValueId) = ^XTIRValueId(XTIRValueId v) {
        NSNumber *c = canon[@(v)];
        return c ? c.unsignedIntegerValue : v;
    };

    // Live interval per class = [min, max] over the linear positions where any
    // member is defined or used (block order: phis, instructions, terminator).
    NSMutableDictionary<NSNumber *, NSNumber *> *lo = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber *, NSNumber *> *hi = [NSMutableDictionary dictionary];
    void (^touch)(XTIRValueId, NSInteger) = ^(XTIRValueId v, NSInteger pos) {
        if (![vecVals containsObject:@(v)]) return;
        NSNumber *cls = @(classOf(v));
        if (!lo[cls] || pos < lo[cls].integerValue) lo[cls] = @(pos);
        if (!hi[cls] || pos > hi[cls].integerValue) hi[cls] = @(pos);
    };
    NSInteger pos = 0;
    NSMutableDictionary<NSNumber *, XTIRInsn *> *vecDef = [NSMutableDictionary dictionary];
    // Per VALUE (not class): where it is defined and last used; and per phi
    // class, where its first non-phi member (the back-edge value) is written.
    NSMutableDictionary<NSNumber *, NSNumber *> *valDef = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber *, NSNumber *> *valLast = [NSMutableDictionary dictionary];
    NSMutableSet<NSNumber *> *vecPhis = [NSMutableSet set];
    NSMutableArray<NSNumber *> *blkPosStart = [NSMutableArray array];   // per-block first linear pos
    NSMutableArray<NSNumber *> *blkPosEnd = [NSMutableArray array];     // per-block last linear pos
    for (XTIRBlock *bb in fn.blocks) {
        [blkPosStart addObject:@(pos)];
        NSMutableArray<XTIRInsn *> *all = [NSMutableArray array];
        [all addObjectsFromArray:bb.phiNodes];
        [all addObjectsFromArray:bb.instructions];
        if (bb.terminator) [all addObject:bb.terminator];
        for (XTIRInsn *insn in all) {
            if (insn.result) touch(insn.result.valueId, pos);
            if (insn.result && insn.result.type.kind == XTIRTypeKindVec) {
                vecDef[@(insn.result.valueId)] = insn;
                valDef[@(insn.result.valueId)] = @(pos);
                if (insn.opcode == XTIROpPhi) [vecPhis addObject:@(insn.result.valueId)];
            }
            for (XTIROperand *o in insn.operands)
                if (o.kind == XTIROperandKindUse) {
                    touch(o.valueId, pos);
                    valLast[@(o.valueId)] = @(pos);
                }
            pos++;
        }
        [blkPosEnd addObject:@(pos > 0 ? pos - 1 : 0)];
    }

    // Back-edge-aware interval extension. The naive [min,max] scan above ends a
    // class's interval at its last textual use — but a loop-INVARIANT vector
    // value materialised ONCE before a loop (e.g. a preheader `dup`/VSplat of a
    // loop-invariant scalar) is read on every iteration and must stay live
    // across the back-edge. Without this its register is freed at its last
    // in-body use and reused by a later in-loop vector op (the redundant
    // `&0xFFFF` VAnd under the u16 map's ×4 unroll), corrupting the splat on the
    // next iteration. For each natural loop [header..latch] — a terminator edge
    // to an earlier/equal block in declaration order; this front end emits loop
    // bodies as contiguous block ranges — any class defined before the loop and
    // last-used inside it has its interval extended to the loop's end. This only
    // ever lengthens intervals (fewer reuses), so it cannot introduce a new
    // clobber; the coalesced phi accumulators already span header→latch.
    NSUInteger nblk = fn.blocks.count;
    for (NSUInteger bi = 0; bi < nblk; bi++) {
        XTIRInsn *t = fn.blocks[bi].terminator;
        if (!t) continue;
        for (XTIROperand *o in t.operands) {
            if (o.kind != XTIROperandKindBlock || !o.blockRef) continue;
            NSUInteger tgt = [fn.blocks indexOfObjectIdenticalTo:o.blockRef];
            if (tgt == NSNotFound || tgt > bi) continue;              // forward edge, not a loop
            NSInteger loopStart = blkPosStart[tgt].integerValue;
            NSInteger loopEnd = blkPosEnd[bi].integerValue;
            for (NSNumber *cls in lo.allKeys) {
                if (lo[cls].integerValue < loopStart &&               // defined before the loop
                    hi[cls].integerValue >= loopStart &&              // used within the loop...
                    hi[cls].integerValue <= loopEnd)                  // ...and not already live past it
                    hi[cls] = @(loopEnd);
            }
        }
    }

    // Linear-scan assignment with reuse.
    NSArray<NSNumber *> *classes = [lo.allKeys sortedArrayUsingComparator:^NSComparisonResult(NSNumber *a, NSNumber *b) {
        return [lo[a] compare:lo[b]];
    }];
    BOOL fpFree = YES;
    for (XTIRBlock *bb in fn.blocks) {
        NSMutableArray<XTIRInsn *> *all = [NSMutableArray arrayWithArray:bb.phiNodes];
        [all addObjectsFromArray:bb.instructions];
        for (XTIRInsn *insn in all) {
            if (insn.result && XTIRTypeKindIsFloating(insn.result.type.kind)) { fpFree = NO; break; }
            for (XTIROperand *o in insn.operands) {
                XTIRValue *ov = o.kind == XTIROperandKindUse ? [fn valueForId:o.valueId] : nil;
                if (ov && XTIRTypeKindIsFloating(ov.type.kind)) { fpFree = NO; break; }
            }
            if (!fpFree) break;
        }
        if (!fpFree) break;
    }
    // Where each phi class's back-edge value is written: the first position,
    // after the phi, at which a non-phi member of the class is defined.
    NSMutableDictionary<NSNumber *, NSNumber *> *backDef = [NSMutableDictionary dictionary];
    for (NSNumber *v in valDef) {
        NSNumber *c = @(classOf(v.unsignedIntegerValue));
        if ([vecPhis containsObject:v] || ![vecPhis containsObject:c]) continue;
        // After the phi: the initial value (written before the loop) is a
        // member too.
        if (!valDef[c] || valDef[v].integerValue <= valDef[c].integerValue) continue;
        if (!backDef[c] || valDef[v].integerValue < backDef[c].integerValue) backDef[c] = valDef[v];
    }
    // Out of registers: again with v29-v31 held back as scratch, and the
    // constant splat that ends last given up whenever the pool is empty (made
    // again at each read; the port's vecScan). Still out: a third time with
    // the phi classes that may live in a slot among the candidates (#307), so
    // a function that fitted before is allocated as before.
    ctx.vRemat = [NSMutableDictionary dictionary];
    ctx.vSpill = [NSMutableDictionary dictionary];
    ctx.vSpillOrder = [NSMutableArray array];
    ctx.vSpillAlias = [NSMutableDictionary dictionary];
    ctx.vSpillOf = [NSSet set];
    NSMutableDictionary<NSNumber *, XTIROperand *> *rematOf = [NSMutableDictionary dictionary];
    NSSet<NSNumber *> *phiSpillOf = [NSSet set];
    NSMutableDictionary<NSNumber *, NSNumber *> *regOfClass = nil;
    ctx.vScratchLo = 29;
    for (int attempt = 0; attempt < 3 && !regOfClass; attempt++) {
        BOOL remat = attempt >= 1;
        if (remat) {
            rematOf = [self vecRematCandidates:fn vecVals:vecVals canon:canon vecPhis:vecPhis ctx:ctx];
            ctx.vRemat = [NSMutableDictionary dictionary];
            ctx.vSpill = [NSMutableDictionary dictionary];
            ctx.vSpillOrder = [NSMutableArray array];
            ctx.vSpillAlias = [NSMutableDictionary dictionary];
            ctx.vSpillOf = [self vecSpillCandidates:fn canon:canon vecPhis:vecPhis rematOf:rematOf ctx:ctx];
        }
        if (attempt == 2) {
            phiSpillOf = [self vecPhiSpillCandidates:fn canon:canon vecPhis:vecPhis ctx:ctx];
            ctx.vScratchLo = 27;
        }
        NSMutableArray<NSNumber *> *freePool = [NSMutableArray array];
        if (fpFree)
            for (int r = 8; r <= 15; r++) [freePool addObject:@(r)];
        for (int r = 18; r <= (remat ? (int)ctx.vScratchLo - 1 : 31); r++) [freePool addObject:@(r)];
        ctx.vecCalleeUsed = [NSMutableSet set];
        NSMutableArray<NSNumber *> *active = [NSMutableArray array];   // class ids, by ascending end
        NSMutableDictionary<NSNumber *, NSNumber *> *roc = [NSMutableDictionary dictionary];
        NSMutableDictionary<NSNumber *, NSNumber *> *regOfClassAttempt = roc;
        // Classes running in a phi class's register between the phi's last read
        // and the back-edge value's write (the partial sums of an unrolled
        // reduction): the register is the phi class's, so their expiry does not
        // free it.
        NSMutableSet<NSNumber *> *borrowed = [NSMutableSet set];
        // The phi classes that lent their register so: never given up, since
        // the borrowers keep running in it.
        NSMutableSet<NSNumber *> *lent = [NSMutableSet set];
        BOOL failed = NO;
        for (NSNumber *cls in classes) {
            NSInteger start = lo[cls].integerValue;
            // Expire classes whose interval ended before this one starts.
            NSMutableArray<NSNumber *> *stillActive = [NSMutableArray array];
            for (NSNumber *a in active) {
                if (hi[a].integerValue < start) {
                    if (![borrowed containsObject:a]) [freePool addObject:roc[a]];
                }
                else [stillActive addObject:a];
            }
            [active setArray:stillActive];
            // Exhaustion is a HARD error: the old `@(31)` backstop silently reused
            // a live register, which is a miscompile, not degraded code (#1198 —
            // the x86-64/arm9 twins' 8-register pools actually overflowed).
            if (freePool.count == 0) {
                if (!remat) { failed = YES; break; }
                // The candidate that ends last (then starts last) among the live
                // and this one; the port's vecScan.
                NSNumber *victim = nil;
                NSInteger far = -1, farLo = -1;
                if (rematOf[cls] || [ctx.vSpillOf containsObject:cls] || [phiSpillOf containsObject:cls]) { victim = cls; far = hi[cls].integerValue; farLo = lo[cls].integerValue; }
                for (NSNumber *av in active) {
                    if ((!rematOf[av] && ![ctx.vSpillOf containsObject:av] && ![phiSpillOf containsObject:av])
                        || [borrowed containsObject:av] || [lent containsObject:av]) continue;
                    NSInteger h = hi[av].integerValue, l = lo[av].integerValue;
                    if (h > far || (h == far && l > farLo)) { far = h; farLo = l; victim = av; }
                }
                if (!victim) { failed = YES; break; }
                // A constant is made again where it is read; anything else lives
                // in a frame slot of its own (the port's vecScan).
                // A phi class's members share its slot: each is stored where it
                // is defined, and the edges, which move nothing between members
                // of one class, need no copy.
                if (rematOf[victim])
                    ctx.vRemat[victim] = rematOf[victim];
                else {
                    ctx.vSpill[victim] = @0;
                    [ctx.vSpillOrder addObject:victim];
                    if ([phiSpillOf containsObject:victim])
                        for (NSNumber *m in canon)
                            if ([canon[m] isEqual:victim]) {
                                ctx.vSpill[m] = @0;
                                ctx.vSpillAlias[m] = victim;
                            }
                }
                if ([victim isEqual:cls]) continue;
                [freePool addObject:roc[victim]];
                [roc removeObjectForKey:victim];
                [active removeObject:victim];
            }
            // A VAdd may take the register of an operand that dies AT it: emitted
            // plain it is one `add` (both read before the write), fused it is an
            // `mla` accumulating in place — which is the point: an unrolled dot
            // product's chain of partial sums then stays in one register, and
            // every step is a single mla. The operand that is not a product is
            // preferred, since that is the accumulator.
            NSNumber *reg = nil;
            XTIRInsn *def = vecDef[cls];
            if (def && def.opcode == XTIROpVAdd && def.operands.count == 2 &&
                def.operands[0].kind == XTIROperandKindUse && def.operands[1].kind == XTIROperandKindUse) {
                for (int pass = 0; pass < 2 && !reg; pass++) {
                    for (XTIROperand *o in def.operands) {
                        XTIRInsn *od = vecDef[@(o.valueId)];
                        BOOL isProduct = od && od.opcode == XTIROpVMul;
                        if ((pass == 0) == isProduct) continue;
                        NSNumber *ocls = @(classOf(o.valueId));
                        if ([ocls isEqual:cls] || !roc[ocls] || ![active containsObject:ocls]) continue;
                        if (hi[ocls].integerValue != start) {
                            // The accumulator phi itself, read for the last time
                            // here: its register is free until the back-edge value
                            // is written, so a chain that ends by then can run in it.
                            if ([vecPhis containsObject:@(o.valueId)] && [ocls isEqual:@(o.valueId)] &&
                                valLast[@(o.valueId)].integerValue == start && backDef[ocls] &&
                                hi[cls].integerValue <= backDef[ocls].integerValue) {
                                reg = roc[ocls];
                                [borrowed addObject:cls];
                                [lent addObject:ocls];
                                break;
                            }
                            continue;
                        }
                        reg = roc[ocls];
                        [active removeObject:ocls];
                        if ([borrowed containsObject:ocls]) [borrowed addObject:cls];
                        break;
                    }
                }
            }
            if (!reg) {
                reg = freePool.lastObject;
                [freePool removeLastObject];
            }
            roc[cls] = reg;
            if (reg.intValue >= 8 && reg.intValue <= 15)
                [ctx.vecCalleeUsed addObject:[NSString stringWithFormat:@"d%@", reg]];
            [active addObject:cls];
            [active sortUsingComparator:^NSComparisonResult(NSNumber *a, NSNumber *b) { return [hi[a] compare:hi[b]]; }];
        }
        if (!failed) regOfClass = regOfClassAttempt;
    }
    if (!regOfClass) {
        fprintf(stderr, "xcc-cg-arm64: error: vector register pressure exceeded "
                        "the 14-register pool (v18-v31) in '%s'\n",
                        fn.name.UTF8String);
        exit(1);
    }
    // Publish: every vector value maps to its class's register (a constant
    // splat given up has none).
    for (NSNumber *v in vecVals) {
        NSNumber *r = regOfClass[@(classOf(v.unsignedIntegerValue))];
        if (r) ctx.vecReg[v] = [NSString stringWithFormat:@"v%@", r];
    }
}

// The classes that are one constant's splat and nothing else: no phi, no lane
// group, no other member; each mapped to the constant operand (the port's
// vecRematCandidates).
// The classes that may be spilled: one member (the value itself), defined by
// an instruction, not a phi or a phi's incoming value (the edge copies
// registers), not in a lane group, not a constant's splat, and read by no
// terminator (the port's vecSpillCandidates).
+ (NSSet<NSNumber *> *)vecSpillCandidates:(XTIRFunction *)fn
                                    canon:(NSDictionary<NSNumber *, NSNumber *> *)canon
                                  vecPhis:(NSSet<NSNumber *> *)vecPhis
                                  rematOf:(NSDictionary<NSNumber *, XTIROperand *> *)rematOf
                                      ctx:(XTArm64FnCtx *)ctx {
    NSMutableSet<NSNumber *> *r = [NSMutableSet set];
    NSSet<NSNumber *> *members = [NSSet setWithArray:canon.allValues];
    NSMutableSet<NSNumber *> *barred = [NSMutableSet set];
    for (XTIRBlock *bb in fn.blocks) {
        for (XTIRInsn *p in bb.phiNodes)
            for (XTIROperand *o in p.operands)
                if (o.kind == XTIROperandKindUse) [barred addObject:@(o.valueId)];
        for (XTIROperand *o in bb.terminator.operands)
            if (o.kind == XTIROperandKindUse) [barred addObject:@(o.valueId)];
    }
    for (XTIRBlock *bb in fn.blocks)
        for (XTIRInsn *n in bb.instructions) {
            if (!n.result || n.result.type.kind != XTIRTypeKindVec) continue;
            NSNumber *v = @(n.result.valueId);
            if (canon[v] || [members containsObject:v] || [vecPhis containsObject:v] || rematOf[v]
                || [barred containsObject:v] || ctx.laneAddr[v] || ctx.laneLeader[v]) continue;
            [r addObject:v];
        }
    return r;
}

// The phi classes that may live in a frame slot (#307): those whose edges move
// nothing between registers, so that with the whole class in one slot no edge
// needs a copy. The phi heads its own class, every value it takes is a member,
// every member is an instruction's result (not a phi, not in a lane group),
// and neither the phi nor a member is read by another phi or a terminator. As
// the port's vecPhiSpillCandidates.
+ (NSSet<NSNumber *> *)vecPhiSpillCandidates:(XTIRFunction *)fn
                                       canon:(NSDictionary<NSNumber *, NSNumber *> *)canon
                                     vecPhis:(NSSet<NSNumber *> *)vecPhis
                                         ctx:(XTArm64FnCtx *)ctx {
    NSMutableSet<NSNumber *> *r = [NSMutableSet set];
    NSMutableSet<NSNumber *> *defined = [NSMutableSet set];
    NSMutableSet<NSNumber *> *termRead = [NSMutableSet set];
    for (XTIRBlock *bb in fn.blocks) {
        for (XTIRInsn *n in bb.instructions)
            if (n.result) [defined addObject:@(n.result.valueId)];
        for (XTIROperand *o in bb.terminator.operands)
            if (o.kind == XTIROperandKindUse) [termRead addObject:@(o.valueId)];
    }
    for (XTIRBlock *pb in fn.blocks)
        for (XTIRInsn *p in pb.phiNodes) {
            if (!p.result || p.result.type.kind != XTIRTypeKindVec) continue;
            NSNumber *c = @(p.result.valueId);
            if (canon[c] || [termRead containsObject:c] || ctx.laneAddr[c] || ctx.laneLeader[c]) continue;
            BOOL ok = YES;
            for (XTIROperand *o in p.operands) {
                if (o.kind == XTIROperandKindBlock) continue;
                if (o.kind != XTIROperandKindUse || ![canon[@(o.valueId)] isEqual:c]) { ok = NO; break; }
            }
            for (NSNumber *m in canon) {
                if (!ok) break;
                if (![canon[m] isEqual:c]) continue;
                if (![defined containsObject:m] || [vecPhis containsObject:m] || [termRead containsObject:m]
                    || ctx.laneAddr[m] || ctx.laneLeader[m]) ok = NO;
            }
            for (XTIRBlock *qb in fn.blocks) {
                if (!ok) break;
                for (XTIRInsn *q in qb.phiNodes) {
                    if (q == p) continue;
                    for (XTIROperand *o in q.operands)
                        if (o.kind == XTIROperandKindUse
                            && (o.valueId == p.result.valueId || [canon[@(o.valueId)] isEqual:c])) ok = NO;
                }
            }
            if (ok) [r addObject:c];
        }
    return r;
}

+ (NSMutableDictionary<NSNumber *, XTIROperand *> *)vecRematCandidates:(XTIRFunction *)fn
                                                                vecVals:(NSSet<NSNumber *> *)vecVals
                                                                  canon:(NSDictionary<NSNumber *, NSNumber *> *)canon
                                                                vecPhis:(NSSet<NSNumber *> *)vecPhis
                                                                    ctx:(XTArm64FnCtx *)ctx {
    NSMutableDictionary<NSNumber *, XTIROperand *> *r = [NSMutableDictionary dictionary];
    NSSet<NSNumber *> *members = [NSSet setWithArray:canon.allValues];
    // A value a vector phi reads keeps a register: the edge copy moves it from
    // one (#220: an entry value kept apart from its phi, made again where
    // read, was never copied in). As the port.
    NSMutableSet<NSNumber*>* phiIn = [NSMutableSet set];
    for (XTIRBlock* pb in fn.blocks)
        for (XTIRInsn* p in pb.phiNodes)
            if (p.result && p.result.type.kind == XTIRTypeKindVec)
                for (XTIROperand* o in p.operands)
                    if (o.kind == XTIROperandKindUse)
                        [phiIn addObject:@(o.valueId)];
    NSMutableDictionary<NSNumber *, XTIRInsn *> *consts = [NSMutableDictionary dictionary];
    for (XTIRBlock *bb in fn.blocks)
        for (XTIRInsn *n in bb.instructions)
            if (n.opcode == XTIROpConst && n.result && n.operands.count >= 1
                && (n.operands[0].kind == XTIROperandKindImmI || n.operands[0].kind == XTIROperandKindImmF))
                consts[@(n.result.valueId)] = n;
    for (XTIRBlock *bb in fn.blocks)
        for (XTIRInsn *n in bb.instructions) {
            if (n.opcode != XTIROpVSplat || !n.result || n.operands.count < 1) continue;
            NSNumber *v = @(n.result.valueId);
            if (canon[v] || [members containsObject:v] || [vecPhis containsObject:v] || [phiIn containsObject:v] || ctx.laneAddr[v]
                || ctx.laneLeader[v]) continue;
            XTIROperand *o = n.operands[0];
            XTIROperand *k = nil;
            if (o.kind == XTIROperandKindImmI || o.kind == XTIROperandKindImmF)
                k = o;
            else if (o.kind == XTIROperandKindUse && consts[@(o.valueId)])
                k = consts[@(o.valueId)].operands[0];
            if (k) r[v] = k;
        }
    return r;
}

+ (void)emitFunction:(XTIRFunction *)fn module:(XTIRModule *)mod into:(NSMutableString *)out {
    XTArm64FnCtx *ctx = [[XTArm64FnCtx alloc] init];
    ctx.fn = fn;
    ctx.module = mod;
    ctx.vecReg = [NSMutableDictionary dictionary];
    ctx.vecNext = 0;
    [self computeLaneGroupsForCtx:ctx];
    [self allocateVectorRegistersForCtx:ctx];
    // Emit into a per-function buffer so the spill peephole can run over
    // this function's text in isolation (slot offsets are per-function),
    // then append the optimised text to the real module output.
    NSMutableString *moduleOut = out;
    NSMutableString *body = [NSMutableString string];
    out = body;          // every `out`/ctx.out append below targets the buffer
    ctx.out = body;
    // Folds are computed FIRST, before slots: slot colouring runs the live-
    // interval analysis, and that analysis extends a folded address op's base
    // and index to the Load/Store that re-materialises them (see noteUses). A
    // colouring built on unextended intervals would reuse a slot while a folded
    // address still had to read it — the same hazard the register allocator hit,
    // one level down. computeAddrFold reads no slot state, so this order is free.
    [self computeAddrFoldForCtx:ctx];         // sets ctx.foldedAddr + foldInfo + defOf
    [self findFixedPointConvertsForCtx:ctx];  // sets ctx.fixedCvts (liveness reads it)
    [self buildSlotTableForCtx:ctx];          // sets ctx.slotOffsets + frameSize
    [self computeNoWrapForCtx:ctx];           // sets ctx.noCanon (needs defOf)
    [self allocateRegistersForCtx:ctx];       // liveness sees folds (run after)
    [self computeFusionsForCtx:ctx];          // sets ctx.fusedAway + fuseAt

    // Grow the frame to hold the callee-saved register save area, laid
    // out just past the value slots so value-slot offsets (and AddrOf
    // addresses) are unchanged. Functions that home nothing keep the
    // original byte-identical frame.
    // Reserve x28 as a high frame base when the frame outgrows sp-relative slot
    // addressing. base = ceil((frameSize - 16380) / 4096) * 4096 so that
    // [base, base+16380] covers the top of the frame and the setup stays a
    // single `add x28, sp, #N, lsl #12`. Added to savedRegs so the save area
    // sizes itself and every epilogue restores it like any other home.
    // The vector allocator's v8-v15 (a function with no float scalars): their
    // d halves are callee-saved. After every GP and FP home, so the order
    // (GP, then d8..d15) is the one homing sorts to; before x28. Here rather
    // than in homing, which returns early for some functions (inline asm).
    if (ctx.vecCalleeUsed.count > 0) {
        NSMutableArray *sr = [ctx.savedRegs mutableCopy] ?: [NSMutableArray array];
        for (int r = 8; r <= 15; r++) {
            NSString *d = [NSString stringWithFormat:@"d%d", r];
            if ([ctx.vecCalleeUsed containsObject:d] && ![sr containsObject:d]) [sr addObject:d];
        }
        ctx.savedRegs = sr;
    }
    // An asm block's `: clobbers(...)` (#834): the callee-saved registers it
    // names join the save area, in the order homing sorts to (x19..x28, then
    // d8..d15), so the prologue saves them and every epilogue restores them.
    int64_t clob = XTAsmClobberMask(ctx.fn);
    if (clob != 0) {
        if ((clob >> 18) != 0) {
            fprintf(stderr, "xcc-cg-arm64: error: unsupported: inline asm clobbers(...) names an x86-64 register in '%s'\n",
                    ctx.fn.name.UTF8String);
            exit(1);
        }
        NSMutableArray *sorted = [NSMutableArray array];
        for (int r = 19; r <= 28; r++) {
            NSString *x = [NSString stringWithFormat:@"x%d", r];
            if ([ctx.savedRegs containsObject:x] || ((clob >> (r - 19)) & 1)) [sorted addObject:x];
        }
        for (int r = 8; r <= 15; r++) {
            NSString *d = [NSString stringWithFormat:@"d%d", r];
            if ([ctx.savedRegs containsObject:d] || ((clob >> (r + 2)) & 1)) [sorted addObject:d];
        }
        for (NSString *s in ctx.savedRegs)
            if (![sorted containsObject:s]) [sorted addObject:s];
        ctx.savedRegs = sorted;
    }
    ctx.frameBase = 0;
    if (ctx.frameSize > 16380) {
        NSUInteger base = ((ctx.frameSize - 16380 + 4095) / 4096) * 4096;
        if (clob & ((int64_t)1 << 9)) {
            fprintf(stderr, "xcc-cg-arm64: error: unsupported: inline asm clobbers(x28) in a function whose frame needs x28 as its base ('%s')\n",
                    ctx.fn.name.UTF8String);
            exit(1);
        }
        if ((base >> 12) <= 4095) {
            ctx.frameBase = base;
            NSMutableArray *sr = [ctx.savedRegs mutableCopy] ?: [NSMutableArray array];
            [sr addObject:@"x28"];
            ctx.savedRegs = sr;
        }
    }
    ctx.saveAreaOffset = ctx.valueSlotEnd;
    // Checked build: record the parameter map HERE, not at the end of
    // allocation. Two things are only final at this point. x28 joins
    // savedRegs just above when the frame outgrows sp-relative addressing, so
    // a map taken earlier described a save area one register short and the
    // trap reporter recovered the outer frames from the wrong offsets. And a
    // function containing inline asm returns early from allocation, which used
    // to skip the record entirely — a hole in the walk, not merely a frame
    // with poorer arguments, because every outer frame is reached through it.
    [self recordMSFnForCtx:ctx];
    if (ctx.savedRegs.count) {
        NSUInteger end = ctx.saveAreaOffset + 8 * ctx.savedRegs.count;
        ctx.frameSize = (end + 15) & ~(NSUInteger)15;
        if (ctx.frameSize < 16) ctx.frameSize = 16;
    }

    // Function label + prologue. Mach-O underscore convention so
    // a C stub linking against `add` finds `_add`.
    [out appendFormat:@".globl _%@\n", fn.name];
    // Every function on a 64-byte line (2026-10-18): placed on 16, a
    // function's hot loops moved against the cache lines whenever code ahead
    // of it changed size (sieve: 8% slower in 0.85 than in 0.8, from identical
    // code). On 64: sieve -10%, sort_small and array_map -2%, the rest of the
    // suite within noise.
    [out appendFormat:@".p2align 6\n_%@:\n", fn.name];
    // -g: the prologue belongs to the function's first line, not to whatever
    // line the previous function ended on.
    NSArray<NSString *> *dbgFiles = [XTIRDbgLoc files];
    for (NSUInteger fi = 0; fi < dbgFiles.count; fi++)
        [out appendFormat:@"    .file %lu \"%@\"\n", (unsigned long)fi + 1, dbgFiles[fi]];
    XTIRDbgLoc *firstLoc = fn.dbgLoc;
    for (XTIRBlock *b in (firstLoc ? @[] : fn.blocks)) {
        for (XTIRInsn *i in b.instructions) if (i.dbgLoc) { firstLoc = i.dbgLoc; break; }
        if (firstLoc) break;
    }
    if (firstLoc)
        [out appendFormat:@"    .loc %u %u %u\n", firstLoc.fileId + 1, firstLoc.line, firstLoc.column];
    // -g: the frame, and each variable's slot, for the debug information. Both
    // are given from x29 (DWARF register 29), which a debugger restores in every
    // frame: x29 sits `fpAbove` bytes above sp, and the caller's sp (the call
    // frame) is frameSize above sp.
    if (firstLoc) {
        NSUInteger fpAbove = ctx.maxOutStack;
        [out appendFormat:@"    .xc_frame %lu\n", (unsigned long)(ctx.frameSize - fpAbove)];
        for (XTIRPinnedLocal *pl in fn.frameInfo.pinnedLocals)
            if (pl.sourceName)
                [out appendFormat:@"    %@ \"%@\" 29 %ld \"%@\"\n", pl.isParameter ? @".xc_param" : @".xc_var", pl.sourceName,
                    (long)[self slotOffsetForValue:pl.valueId ctx:ctx] - (long)fpAbove,
                    [XTIRPrinter stringFromType:pl.type module:ctx.module]];
    }
    // Prologue. The pre-indexed `stp [sp, #-N]!` immediate caps at
    // 504 bytes; for larger frames adjust SP separately (sub allows
    // imm12 up to 4095, or a temp-register-built value beyond that).
    if (ctx.maxOutStack == 0) {
        if (ctx.frameSize <= 504) {
            [out appendFormat:@"    stp x29, x30, [sp, #-%lu]!\n", (unsigned long)ctx.frameSize];
        } else {
            [self emitSpAdjust:-(NSInteger)ctx.frameSize ctx:ctx];
            [out appendString:@"    stp x29, x30, [sp]\n"];
        }
        [out appendString:@"    mov x29, sp\n"];
    } else {
        // Reserve the outgoing-args area at [sp, #0 .. maxOutStack); x29/x30 above it.
        [self emitSpAdjust:-(NSInteger)ctx.frameSize ctx:ctx];
        if (ctx.maxOutStack <= 504) {
            [out appendFormat:@"    stp x29, x30, [sp, #%lu]\n", (unsigned long)ctx.maxOutStack];
        } else {
            [out appendFormat:@"    add x9, sp, #%lu\n", (unsigned long)ctx.maxOutStack];
            [out appendString:@"    stp x29, x30, [x9]\n"];
        }
        [out appendFormat:@"    add x29, sp, #%lu\n", (unsigned long)ctx.maxOutStack];
    }

    // Stow the incoming x8 sret pointer (a >16-byte non-HFA struct return) before
    // any arg-marshal or body code can clobber x8; each `return` writes through it.
    if (ctx.sretSaveOffset) {
        [out appendFormat:@"    str x8, %@\n",
         [self spMemForOff:ctx.sretSaveOffset reg:@"x8" ctx:ctx]];
    }

    // Save the callee-saved registers we home values in, BEFORE the param
    // spill (a param may be homed in one of these registers — overwriting
    // it before the save would lose the caller's value). They are reloaded
    // in every epilogue.
    [self emitCalleeSaves:ctx.savedRegs base:ctx.saveAreaOffset toBuf:out restore:NO];
    // x28 is saved above; point it at the high frame base now sp is final.
    // Everything emitted from here to the epilogue's restore may address slots
    // through it — expandStagedSlots keys off exactly this line.
    if (ctx.frameBase)
        [out appendFormat:@"    add x28, sp, #%lu, lsl #12\n",
         (unsigned long)(ctx.frameBase >> 12)];
    if (ctx.canaryOff) {
        [out appendString:@"    adrp x16, ___xt_stack_guard@PAGE\n"];
        [out appendString:@"    ldr x16, [x16, ___xt_stack_guard@PAGEOFF]\n"];
        [out appendFormat:@"    str x16, %@\n", [self spMemForOff:ctx.canaryOff reg:@"x16" ctx:ctx]];
    }
    // FEAT_DIT for a `:constantTime` function (#1040, rule 6): where the CPU
    // has it, save the caller's DIT and set it. As the port.
    if (ctx.ditOff) {
        sArm64DitN++;
        [out appendString:@"    adrp x16, ___xt_has_dit@PAGE\n"];
        [out appendString:@"    ldrb w16, [x16, ___xt_has_dit@PAGEOFF]\n"];
        [out appendFormat:@"    cbz w16, L%@_dit_%lu\n", ctx.fn.name, (unsigned long)sArm64DitN];
        [out appendString:@"    mrs x16, DIT\n"];
        [out appendFormat:@"    str x16, %@\n", [self spMemForOff:ctx.ditOff reg:@"x17" ctx:ctx]];
        [out appendString:@"    msr DIT, #1\n"];
        [out appendFormat:@"L%@_dit_%lu:\n", ctx.fn.name, (unsigned long)sArm64DitN];
    }

    // Spill parameters into their stack slots. The last param is the
    // Mem phantom — it has a slot but no register, so skip it. AAPCS64:
    // integer/pointer params arrive in x0..x7 (gpIdx); float/double
    // params in the independent v0..v7 bank (fpIdx). Pointer-typed
    // params use the full 64-bit x view; integers w (canonicalised to
    // the IR type's range).
    NSUInteger paramCount = fn.paramTypes.count;
    NSUInteger userParams = (paramCount > 0 && [fn.paramTypes.lastObject kind] == XTIRTypeKindMemory)
        ? paramCount - 1 : paramCount;
    // Incoming stack params: the caller's outgoing-args area sits just above this
    // frame, so a param spilled to the stack lives at [sp, #frameSize + <off>].
    // Same classifier as the caller, so the offsets match exactly.
    NSMutableArray *pTypes = [[fn.paramTypes subarrayWithRange:NSMakeRange(0, userParams)] mutableCopy];
    // A float-dispatch clone (`m1$fp16`) has no symbol of its own: its callers
    // call the base, and the base's symbol carries the half marks the
    // arguments were packed by. As the port.
    XTIRSymbol *hs = sArm64Aapcs64Abi ? nil : [ctx.module symbolForName:(fn.simdBaseName ?: fn.name)];
    for (NSUInteger i = 0; i < userParams; i++)
        if ([self arm64Half:hs at:i])
            pTypes[i] = @"half";
    NSArray<NSNumber *> *pStk = [self arm64ArgStackOffsets:pTypes startGP:0 startFP:0 totalBytes:NULL];
    int gpIdx = 0, fpIdx = 0;
    for (NSUInteger i = 0; i < userParams; i++) {
        XTIRType *pty = fn.paramTypes[i];
        NSInteger soff = pStk[i].integerValue;
        if (XTIRTypeKindIsFloating(pty.kind)) {
            if (soff >= 0) {   // arrived on the stack (above a possibly-big frame)
                NSString *sc = [self fregName:16 forType:pty];
                NSUInteger po = ctx.frameSize + (NSUInteger)soff;
                // A packed half (arm64Half:at:) loads its two bytes, zero-extended.
                NSString *ld = [pTypes[i] isKindOfClass:[NSString class]] ? @"h16" : sc;
                [out appendFormat:@"    ldr %@, %@\n", ld,
                 [self spMemForOff:po reg:ld ctx:ctx]];
                [self storeReg:sc intoValue:(XTIRValueId)i ctx:ctx];
                continue;
            }
            if (fpIdx >= 8) continue;
            [self storeReg:[self fregName:fpIdx forType:pty]
                  intoValue:(XTIRValueId)i ctx:ctx];
            fpIdx++;
        } else if (pty.kind == XTIRTypeKindAgg) {
            // By-value aggregate param (AAPCS): an HFA arrives in consecutive
            // v-registers, any other aggregate in consecutive GP registers x{gpIdx}
            // (8 bytes each); spill each into the param's slot. Mirrors the caller's
            // marshalAggArg so a struct/HFA param round-trips intact.
            if (soff >= 0) {
                // Overflowed the register bank: the whole aggregate arrived on
                // the stack, in the caller's outgoing area just above this
                // frame. Copy it into the param's own slot (bug 20/21).
                NSUInteger sz = [self arm64AggSize:pty.layout];
                [self emitSpAddr:ctx.frameSize + (NSUInteger)soff into:@"x16" ctx:ctx];
                [self emitAggCopy:sz
                        frameSlot:[self slotOffsetForValue:(XTIRValueId)i ctx:ctx]
                          toFrame:YES ctx:ctx];
                continue;
            }
            XTIRTypeKind ek = XTIRTypeKindVoid;
            NSUInteger hfa = [self arm64AggHFA:pty.layout elemKind:&ek];
            if (hfa > 0) {
                if (fpIdx + hfa > 8) continue;   // stack-passed: unsupported (rare)
                NSUInteger esz = (ek == XTIRTypeKindF64) ? 8 : 4;
                NSString *pfx = (ek == XTIRTypeKindF64) ? @"d" : @"s";
                for (NSUInteger k = 0; k < hfa; k++)
                    [self storeReg:[NSString stringWithFormat:@"%@%d", pfx, fpIdx + (int)k]
                         intoValue:(XTIRValueId)i offset:esz * k ctx:ctx];
                fpIdx += (int)hfa;
            } else {
                NSUInteger nregs = [self gpRegsForAgg:pty];
                if (gpIdx + nregs > 8) continue;   // stack-passed: unsupported (rare)
                for (NSUInteger k = 0; k < nregs; k++) {
                    [self storeReg:[NSString stringWithFormat:@"x%d", gpIdx + (int)k]
                         intoValue:(XTIRValueId)i offset:8 * k ctx:ctx];
                }
                gpIdx += (int)nregs;
            }
        } else {
            BOOL needX = [self irTypeNeedsXReg:pty];
            if (soff >= 0) {   // arrived on the stack (above a possibly-big frame)
                NSString *sc = needX ? @"x9" : @"w9";
                NSUInteger po = ctx.frameSize + (NSUInteger)soff;
                // Darwin packs a stacked argument at its own size, so a bool or
                // a byte is read as one byte and a 16-bit one as two (#845). As
                // the port.
                // A narrow load's scaled offset reaches 4095 (a byte) or 8190 (a
                // halfword); past that the address is formed first. As the port.
                NSUInteger nb = pty.byteWidth;
                if (nb == 1 || nb == 2) {
                    NSString *ld = nb == 1 ? @"ldrb" : @"ldrh";
                    if (po <= 4095 * nb)
                        [out appendFormat:@"    %@ %@, [sp, #%lu]\n", ld, sc, (unsigned long)po];
                    else {
                        [self emitSpAddr:po into:@"x16" ctx:ctx];
                        [out appendFormat:@"    %@ %@, [x16]\n", ld, sc];
                    }
                } else
                    [out appendFormat:@"    ldr %@, %@\n", sc, [self spMemForOff:po reg:sc ctx:ctx]];
                if (!needX) [self canonicaliseReg:sc toType:pty ctx:ctx];
                [self storeReg:sc intoValue:(XTIRValueId)i ctx:ctx];
                continue;
            }
            if (gpIdx >= 8) continue;
            NSString *reg = [NSString stringWithFormat:@"%@%d", needX ? @"x" : @"w", gpIdx];
            if (!needX) {
                [self canonicaliseReg:reg toType:pty ctx:ctx];
            }
            [self storeReg:reg intoValue:(XTIRValueId)i ctx:ctx];
            gpIdx++;
        }
    }

    // Walk blocks in declaration order. Each block label, then phi
    // (no emission), then regular insns, then terminator.
    // -g: a `.loc` before the first instruction of each new source line (the
    // assembler turns them into the line table). Only on a change, because a
    // directive is a barrier to the text peepholes.
    __block XTIRDbgLoc *lastLoc = nil;
    void (^loc)(XTIRInsn *) = ^(XTIRInsn *insn) {
        XTIRDbgLoc *d = insn.dbgLoc;
        if (!d || (lastLoc && d.line == lastLoc.line && d.fileId == lastLoc.fileId)) return;
        [out appendFormat:@"    .loc %u %u %u\n", d.fileId + 1, d.line, d.column];
        lastLoc = d;
    };
    // A loop head is a block some later (or the same) block branches back
    // to, as the x86-64 back end finds it; each is aligned when the row says.
    NSMutableSet<NSValue *> *loopHeads = [NSMutableSet set];
    for (NSUInteger bi = 0; sArm64LoopAlign && bi < fn.blocks.count; bi++) {
        XTIRInsn *t = fn.blocks[bi].terminator;
        for (XTIROperand *o in t.operands) {
            if (o.kind != XTIROperandKindBlock || !o.blockRef) continue;
            NSUInteger hb = [fn.blocks indexOfObjectIdenticalTo:o.blockRef];
            if (hb != NSNotFound && hb <= bi)
                [loopHeads addObject:[NSValue valueWithNonretainedObject:o.blockRef]];
        }
    }
    ctx.coldStubs = [NSMutableString string];
    ctx.innerBody = innermostLoopBodies(fn);
    for (NSUInteger bix = 0; bix < fn.blocks.count; bix++) {
        XTIRBlock *block = fn.blocks[bix];
        ctx.nextBlock = bix + 1 < fn.blocks.count ? fn.blocks[bix + 1] : nil;
        if ([loopHeads containsObject:[NSValue valueWithNonretainedObject:block]])
            [out appendFormat:@"    .p2align %lu\n", (unsigned long)sArm64LoopAlign];
        [out appendFormat:@"%@:\n", [self blockLabelForFn:fn block:block]];
        for (XTIRInsn *phi in block.phiNodes) {
            [self emitInsn:phi inBlock:block ctx:ctx];
        }
        for (XTIRInsn *insn in block.instructions) {
            loc(insn);
            [self emitInsn:insn inBlock:block ctx:ctx];
        }
        if (block.terminator) {
            loc(block.terminator);
            [self emitInsn:block.terminator inBlock:block ctx:ctx];
        }
    }
    ctx.nextBlock = nil;
    [out appendString:ctx.coldStubs];
    ctx.coldStubs = [NSMutableString string];
    [out appendString:@"\n"];
    NSUInteger aliasLo = 0, aliasHi = NSUIntegerMax;
    [self aliasableRangeForCtx:ctx lo:&aliasLo hi:&aliasHi];
    // An inline-asm body is the user's: out of the peepholes' sight (#306),
    // canonicaliseStagedSlots among them, as the port (which has no such pass).
    NSMutableArray<NSArray<NSString *> *> *asmBodies = [NSMutableArray array];
    BOOL hasAsm = [body rangeOfString:@"    // inline asm\n"].location != NSNotFound;
    NSString *pp =
            [self peepholeFallthrough:[self peepholeUsra:[self peepholeRedundantCmp:[self peepholeAndsFold:[self peepholeCopyProp:
             [self peepholeRedundantReloads:
              [self peepholeSpills:[self canonicaliseStagedSlots:hasAsm ? XTArm64HideAsm(body, asmBodies) : body]
                                  aliasLo:aliasLo aliasHi:aliasHi
                                  argArea:ctx.maxOutStack]]]]]]];
    if (hasAsm) pp = XTArm64RestoreAsm(pp, asmBodies, body);
    [moduleOut appendString:[self tbzInRange:
        [self elideLeafFrame:[self expandStagedSlots:pp
                       frameBase:ctx.frameBase
                    saveAreaFrom:ctx.saveAreaOffset
                              to:ctx.saveAreaOffset + 8 * ctx.savedRegs.count]] ctx:ctx]];
}

// tbz/tbnz reach +/-32 KB and the assembler does not relax them (the port's
// tbzInRange explains): a test whose target may lie further than 24 KB away
// becomes the inverse test over a `b`.
static NSUInteger asmLineBytes(NSString *t) {
    if (!t.length || [t hasSuffix:@":"] || [t hasPrefix:@"//"]) return 0;
    if (![t hasPrefix:@"."]) return 4;
    NSString *d = [[t componentsSeparatedByString:@" "][0]
                   stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    NSString *rest = [[t substringFromIndex:d.length]
                      stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    NSUInteger n = 0;
    for (NSUInteger i = 0; i < rest.length; i++) {
        unichar c = [rest characterAtIndex:i];
        if (c < '0' || c > '9') break;
        n = n * 10 + (NSUInteger)(c - '0');
    }
    if ([d isEqualToString:@".p2align"] || [d isEqualToString:@".align"]) return n < 16 ? ((NSUInteger)1 << n) : 65536;
    if ([d isEqualToString:@".balign"]) return n;
    if ([d isEqualToString:@".space"] || [d isEqualToString:@".zero"] || [d isEqualToString:@".skip"]) return n;
    NSUInteger items = [rest componentsSeparatedByString:@","].count;
    if ([@[@".quad", @".xword", @".8byte", @".double"] containsObject:d]) return items * 8;
    if ([@[@".word", @".long", @".4byte", @".inst", @".float", @".int"] containsObject:d]) return items * 4;
    if ([@[@".hword", @".short", @".2byte"] containsObject:d]) return items * 2;
    if ([d isEqualToString:@".byte"]) return items;
    if ([d hasPrefix:@".asci"] || [d isEqualToString:@".string"]) return rest.length;
    return 0;
}

+ (NSString *)tbzInRange:(NSString *)text ctx:(XTArm64FnCtx *)ctx {
    if ([text rangeOfString:@"tbz "].location == NSNotFound && [text rangeOfString:@"tbnz "].location == NSNotFound)
        return text;
    NSCharacterSet *ws = [NSCharacterSet whitespaceCharacterSet];
    NSArray<NSString *> *lines = [text componentsSeparatedByString:@"\n"];
    NSMutableDictionary<NSString *, NSNumber *> *at = [NSMutableDictionary dictionary];
    NSMutableArray<NSNumber *> *off = [NSMutableArray array];
    NSUInteger pos = 0;
    for (NSString *ln in lines) {
        NSString *t = [ln stringByTrimmingCharactersInSet:ws];
        [off addObject:@(pos)];
        if (t.length > 1 && [t hasSuffix:@":"]) at[[t substringToIndex:t.length - 1]] = @(pos);
        pos += asmLineBytes(t);
    }
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (NSUInteger i = 0; i < lines.count; i++) {
        NSString *t = [lines[i] stringByTrimmingCharactersInSet:ws];
        if ([t hasPrefix:@"tbz "] || [t hasPrefix:@"tbnz "]) {
            NSRange sp = [t rangeOfString:@" "];
            NSArray<NSString *> *ops = [[t substringFromIndex:sp.location + 1] componentsSeparatedByString:@","];
            if (ops.count == 3) {
                NSString *L = [ops[2] stringByTrimmingCharactersInSet:ws];
                NSNumber *to = at[L];
                NSUInteger here = off[i].unsignedIntegerValue;
                BOOL near = to && (to.unsignedIntegerValue > here ? to.unsignedIntegerValue - here
                                                                  : here - to.unsignedIntegerValue) <= 24576;
                if (!near) {
                    NSString *mn = [t substringToIndex:sp.location];
                    NSString *inv = [mn isEqualToString:@"tbz"] ? @"tbnz" : @"tbz";
                    NSString *fnl = ctx.fn.name;
                    NSString *skip = [NSString stringWithFormat:@".L%@_tbr_%lu", fnl, (unsigned long)ctx.labelCounter++];
                    [out addObject:[NSString stringWithFormat:@"    %@ %@, %@, %@", inv,
                        [ops[0] stringByTrimmingCharactersInSet:ws], [ops[1] stringByTrimmingCharactersInSet:ws], skip]];
                    [out addObject:[NSString stringWithFormat:@"    b %@", L]];
                    [out addObject:[NSString stringWithFormat:@"%@:", skip]];
                    continue;
                }
            }
        }
        [out addObject:lines[i]];
    }
    return [out componentsJoinedByString:@"\n"];
}

#pragma mark - Public


static BOOL sArm64ThreadSafeARC = NO;        // what this module resolved to
static NSInteger sArm64ThreadSafeARCOverride = -1;   // -1 auto, 0 off, 1 on
static BOOL sArm64Aapcs64Abi = NO;   // Darwin's deviations unless told otherwise
static BOOL sArm64LseAtomics = YES;  // Apple Silicon is ARMv8.5; Android's floor is not

+ (void)setThreadSafeARCOverride:(NSInteger)mode { sArm64ThreadSafeARCOverride = mode; }
+ (void)setAapcs64Abi:(BOOL)on { sArm64Aapcs64Abi = on; }
+ (void)setLseAtomics:(BOOL)on { sArm64LseAtomics = on; }
+ (void)setLoopAlign:(NSUInteger)p2 { sArm64LoopAlign = p2; }
+ (void)setMatMulSelect:(BOOL)on { sArm64MatMulSelect = on; }
+ (BOOL)threadSafeARC { return sArm64ThreadSafeARC; }

+ (NSString *)assemblyFromModule:(XTIRModule *)mod {
    sArm64CanaryN = 0;
    sArm64ScrubN = 0;
    // Resolve thread-safe ARC HERE rather than in xtcg's main, because the
    // backend has two callers: the xtcg-arm64 process and the corpus sweep,
    // which lowers and codegens in-process. A decision made in only one of them
    // is a decision the other silently gets wrong — and "wrong" here means a
    // threading fixture that races instead of failing to build.
    // A CHECKED build is detected from the module, not from a flag — for the
    // same reason thread-safe ARC is: the back end has two callers and a flag
    // plumbed to one is a decision the other gets wrong.
    // The parameter map (and every frame kept) is for the backtracing reporter
    // of -fbounds-check, linked separately; a module that brings its own
    // checker (Checked.xc, -fbounds-check=light) needs neither.
    BOOL ownChecker = NO;
    for (XTIRFunction *f in mod.functions)
        if ([f.name isEqualToString:@"_xt_check_bounds"] && f.blocks.count > 0)
            ownChecker = YES;
    sArm64MSFns = [mod referencesSymbolNamed:@"_xt_check_bounds"] && !ownChecker
                ? [NSMutableArray array] : nil;

    // Atomic reference counts (the security review, 2026-10-21): an object two
    // threads retain and release with plain loads and stores can be freed
    // twice. Always on with the LSE atomics, where they cost nothing
    // measurable. Elsewhere on when the module spawns a thread, has no main (a
    // library or plugin, whose caller may have threads), or loads a plugin.
    // Mirrors the self-hosted arcAtomic.
    BOOL hasMain = NO;
    for (XTIRFunction *f in mod.functions)
        if ([f.name isEqualToString:@"main"]) hasMain = YES;
    sArm64ThreadSafeARC = sArm64ThreadSafeARCOverride >= 0
        ? (sArm64ThreadSafeARCOverride != 0)
        : (sArm64LseAtomics || [mod referencesSymbolNamed:@"_xt_thread_create"]
           || [mod referencesSymbolNamed:@"CBlock$make"] || !hasMain
           || [mod referencesSymbolNamed:@"Plugin$load"]);

    NSMutableString *out = [NSMutableString string];
    [out appendString:@"// Generated by XTArm64Backend — DO NOT EDIT\n"];
    [out appendString:@".text\n\n"];
    // Float dispatch (--simd=auto): a dispatched function's NAME is a stub
    // that branches through its slot, and its body is `<name>$base`; the
    // `<name>$fp16` clone is an ordinary function. The slots start at the
    // base bodies, so the program is correct before _xt_simd_select runs.
    NSMutableArray<NSString *> *simdNames = [NSMutableArray array];
    for (XTIRFunction *fn in mod.functions) {
        if (fn.blocks.count > 0 && fn.simdDispatch) {
            NSString *nm = fn.name;
            [out appendFormat:@".globl _%@\n.p2align 2\n_%@:\n    adrp x16, ___simd_%@@PAGE\n"
                              @"    ldr x16, [x16, ___simd_%@@PAGEOFF]\n    br x16\n",
                              nm, nm, nm, nm];
            [simdNames addObject:nm];
            [fn renameTo:[nm stringByAppendingString:@"$base"]];
        }
        @autoreleasepool { [self emitFunction:fn module:mod into:out]; }
    }
    // ___xt_large_init (#646): each zero-filled global of 1 GiB or more this
    // object defines or refers to gets mmap'd pages in its cell, if no other
    // object (or library) has filled it. As the port's emitHeapLargeInit.
    NSMutableArray<XTIRSymbol *> *heapLarge = [NSMutableArray array];
    for (XTIRSymbol *s in mod.symbols)
        if (arm64SymbolIsHeapLarge(s))
            [heapLarge addObject:s];
    if (heapLarge.count) {
        [out appendString:@"\n.p2align 2\n___xt_large_init:\n    stp x29, x30, [sp, #-16]!\n    mov x29, sp\n"];
        unsigned long i = 0;
        for (XTIRSymbol *s in heapLarge) {
            uint64_t sz = s.globalType.layout.size64;
            if (s.isExternalGlobal)
                [out appendFormat:@"    adrp x8, _%@$xl@GOTPAGE\n    ldr x8, [x8, _%@$xl@GOTPAGEOFF]\n", s.name, s.name];
            else
                [out appendFormat:@"    adrp x8, _%@$xl@PAGE\n    add x8, x8, _%@$xl@PAGEOFF\n", s.name, s.name];
            [out appendFormat:@"    ldr x9, [x8]\n    cbnz x9, ___xt_large_ok%lu\n    str x8, [sp, #-16]!\n    mov x0, #0\n", i];
            [out appendFormat:@"    movz x1, #%lu\n    movk x1, #%lu, lsl #16\n    movk x1, #%lu, lsl #32\n    movk x1, #%lu, lsl #48\n",
                              (unsigned long)(sz & 0xFFFF), (unsigned long)((sz >> 16) & 0xFFFF),
                              (unsigned long)((sz >> 32) & 0xFFFF), (unsigned long)((sz >> 48) & 0xFFFF)];
            [out appendFormat:@"    mov w2, #3\n    mov w3, #4098\n    movn w4, #0\n    mov x5, #0\n    bl _mmap\n"
                              @"    ldr x8, [sp], #16\n    cmn x0, #1\n    b.eq ___xt_large_fail%lu\n    str x0, [x8]\n___xt_large_ok%lu:\n", i, i];
            i++;
        }
        [out appendString:@"    ldp x29, x30, [sp], #16\n    ret\n"];
        i = 0;
        for (XTIRSymbol *s in heapLarge) {
            NSString *msg = [NSString stringWithFormat:@"xc: cannot reserve %llu bytes for the global '%@'\n",
                                                        (unsigned long long)s.globalType.layout.size64, s.name];
            [out appendFormat:@"___xt_large_fail%lu:\n    mov x0, #2\n    adrp x1, ___xt_large_msg%lu@PAGE\n"
                              @"    add x1, x1, ___xt_large_msg%lu@PAGEOFF\n    mov x2, #%lu\n    bl _write\n"
                              @"    mov w0, #70\n    bl __exit\n", i, i, i, (unsigned long)[msg lengthOfBytesUsingEncoding:NSUTF8StringEncoding]];
            i++;
        }
        [out appendString:@"    .section __DATA,__data\n"];
        i = 0;
        for (XTIRSymbol *s in heapLarge) {
            NSString *msg = [NSString stringWithFormat:@"xc: cannot reserve %llu bytes for the global '%@'\n",
                                                        (unsigned long long)s.globalType.layout.size64, s.name];
            [out appendFormat:@"___xt_large_msg%lu:\n", i];
            NSData *mb = [msg dataUsingEncoding:NSUTF8StringEncoding];
            const uint8_t *p = mb.bytes;
            for (NSUInteger k = 0; k < mb.length; k++)
                [out appendFormat:@"    .byte %u\n", (unsigned)p[k]];
            i++;
        }
        [out appendString:@"    .text\n"];
    }
    // The selection: one table of {slot, base, fp16} and a load-time
    // constructor that hands it to the runtime, which fills each slot for the
    // level this machine (or XC_SIMD) picks. First in the constructor list, so
    // no other initialiser calls a function before its slot is set.
    if (simdNames.count) {
        [out appendFormat:@"\n.p2align 2\n___xt_simd_init:\n    adrp x0, ___xt_simd_table@PAGE\n"
                          @"    add x0, x0, ___xt_simd_table@PAGEOFF\n    mov w1, #%lu\n    b __xt_simd_select\n",
                          (unsigned long)simdNames.count];
        [out appendString:@"    .section __DATA,__data\n    .p2align 3\n"];
        for (NSString *nm in simdNames)
            [out appendFormat:@"___simd_%@:\n    .quad _%@$base\n", nm, nm];
        [out appendString:@"___xt_simd_table:\n"];
        NSMutableSet<NSString *> *have = [NSMutableSet set];
        for (XTIRFunction *fn in mod.functions)
            [have addObject:fn.name];
        for (NSString *nm in simdNames) {
            NSString *b = [nm stringByAppendingString:@"$base"];
            NSString *h = [nm stringByAppendingString:@"$fp16"];
            [out appendFormat:@"    .quad ___simd_%@\n    .quad _%@\n    .quad _%@\n", nm, b, [have containsObject:h] ? h : b];
        }
        [out appendString:@"    .text\n"];
    }
    // The SME matrix kernels the module calls (idiom-matmul), and the state
    // byte and sysctl name they share. Module-private labels: each object that
    // calls a kernel carries its own copy.
    BOOL smeF32 = [mod referencesSymbolNamed:@"__xt_sme_gemm_f32"];
    BOOL smeF64 = [mod referencesSymbolNamed:@"__xt_sme_gemm_f64"];
    BOOL smeF32f = [mod referencesSymbolNamed:@"__xt_sme_gemm_f32_fast"];
    BOOL smeF64f = [mod referencesSymbolNamed:@"__xt_sme_gemm_f64_fast"];
    if (smeF32) [out appendString:xtArm64SmeGemmKernel(NO, YES)];
    if (smeF64) [out appendString:xtArm64SmeGemmKernel(YES, YES)];
    if (smeF32f) [out appendString:xtArm64SmeGemmKernel(NO, NO)];
    if (smeF64f) [out appendString:xtArm64SmeGemmKernel(YES, NO)];
    // The NEON kernels: the SME float kernels fall back to them without SME,
    // and an arm64 row without SME calls them itself.
    // An SME float kernel brings the selection, the AMX kernels and the NEON
    // kernels they fall back to and test against (#799). As the port.
    // Only the `_fast` entries choose a kernel (SME, AMX or NEON); the checked
    // ones are the unfused NEON kernel (#844). As the port.
    // The linear kernels (#2212) run in the selection's SME too.
    BOOL slF32 = [mod referencesSymbolNamed:@"__xt_sme_lint_f32"];
    BOOL slBf16 = [mod referencesSymbolNamed:@"__xt_sme_lint_bf16"];
    BOOL slF16 = [mod referencesSymbolNamed:@"__xt_sme_lint_f16"];
    BOOL mmF = smeF32f || smeF64f || slF32 || slBf16 || slF16;
    // An object that asks for the tiles but calls no kernel (libRuntime's
    // blocking driver, handed the kernel by address) still asks the selection
    // on a Mac: a quiet copy of it, with no notes, and the self-test and the
    // kernels that runs. As the port.
    BOOL mmTilesRef = [mod referencesSymbolNamed:@"__xt_mm_tiles"];
    BOOL mmQuiet = !mmF && sArm64MatMulSelect && mmTilesRef;
    BOOL mmSel = mmF || mmQuiet;
    if (smeF32 || [mod referencesSymbolNamed:@"__xt_neon_gemm_f32"]) [out appendString:xtArm64NeonGemmKernel(NO, YES)];
    if (smeF64 || [mod referencesSymbolNamed:@"__xt_neon_gemm_f64"]) [out appendString:xtArm64NeonGemmKernel(YES, YES)];
    if (smeF32f || mmSel || [mod referencesSymbolNamed:@"__xt_neon_gemm_f32_fast"]) [out appendString:xtArm64NeonGemmKernel(NO, NO)];
    if (smeF64f || mmSel || [mod referencesSymbolNamed:@"__xt_neon_gemm_f64_fast"]) [out appendString:xtArm64NeonGemmKernel(YES, NO)];
    if (mmSel) {
        [out appendString:xtArm64AmxGemmKernel(NO, NO)];
        [out appendString:xtArm64AmxGemmKernel(YES, NO)];
        [out appendString:xtArm64MatMulSelect(mmF)];
        [out appendString:xtArm64AmxSelftest()];
    }
    // The skinny product's kernels (#927), for ParSkinny.
    if ([mod referencesSymbolNamed:@"__xt_neon_skinny_f32"]) [out appendString:xtArm64NeonSkinnyKernel(0)];
    if ([mod referencesSymbolNamed:@"__xt_neon_skinny_bf16"]) [out appendString:xtArm64NeonSkinnyKernel(1)];
    if ([mod referencesSymbolNamed:@"__xt_neon_skinny_f16"]) [out appendString:xtArm64NeonSkinnyKernel(2)];
    if ([mod referencesSymbolNamed:@"__xt_neon_skinnyc_f32"]) [out appendString:xtArm64NeonSkinnyColKernel()];
    if ([mod referencesSymbolNamed:@"__xt_neon_lanes_f32"]) [out appendString:xtArm64NeonLanesKernel(0)];
    if ([mod referencesSymbolNamed:@"__xt_neon_lanes_bf16"]) [out appendString:xtArm64NeonLanesKernel(1)];
    if ([mod referencesSymbolNamed:@"__xt_neon_lanes_f16"]) [out appendString:xtArm64NeonLanesKernel(2)];
    if (slF32) [out appendString:xtArm64SmeLinKernel(0)];
    if (slBf16) [out appendString:xtArm64SmeLinKernel(1)];
    if (slF16) [out appendString:xtArm64SmeLinKernel(2)];
    // A blocking driver's question (T4a): on a Mac, through the selection.
    if (mmTilesRef)
        [out appendString:xtArm64MatMulTiles(mmSel)];
    // The integer kernels probe SME2 as well, for their 16-bit form.
    BOOL smeU32 = [mod referencesSymbolNamed:@"__xt_sme_gemm_u32"];
    BOOL smeI32 = [mod referencesSymbolNamed:@"__xt_sme_gemm_i32"];
    if (smeU32) [out appendString:xtArm64SmeGemmIntKernel(NO)];
    if (smeI32) [out appendString:xtArm64SmeGemmIntKernel(YES)];
    // The 64-bit ones probe FEAT_SME_I16I64.
    BOOL smeU64 = [mod referencesSymbolNamed:@"__xt_sme_gemm_u64"];
    BOOL smeI64 = [mod referencesSymbolNamed:@"__xt_sme_gemm_i64"];
    if (smeU64) [out appendString:xtArm64SmeGemmI64Kernel(NO)];
    if (smeI64) [out appendString:xtArm64SmeGemmI64Kernel(YES)];
    if (smeF32 || smeF64 || smeF32f || smeF64f || smeU32 || smeI32 || smeU64 || smeI64 || mmQuiet || mmF) {
        [out appendString:@"\n    .section __DATA,__data\n___xt_sme_state:\n    .byte 0x00\n___xt_sme_feat:\n"];
        const char *feat = "hw.optional.arm.FEAT_SME";
        for (const char *c = feat; ; c++) {
            [out appendFormat:@"    .byte 0x%02X\n", (unsigned)(unsigned char)*c];
            if (!*c) break;
        }
        if (mmSel)
            [out appendString:xtArm64MatMulData()];
        if (smeU32 || smeI32) {
            [out appendString:@"___xt_sme2_state:\n    .byte 0x00\n___xt_sme2_feat:\n"];
            const char *feat2 = "hw.optional.arm.FEAT_SME2";
            for (const char *c = feat2; ; c++) {
                [out appendFormat:@"    .byte 0x%02X\n", (unsigned)(unsigned char)*c];
                if (!*c) break;
            }
        }
        if (smeU64 || smeI64) {
            [out appendString:@"___xt_smei64_state:\n    .byte 0x00\n___xt_smei64_feat:\n"];
            const char *feat3 = "hw.optional.arm.FEAT_SME_I16I64";
            for (const char *c = feat3; ; c++) {
                [out appendFormat:@"    .byte 0x%02X\n", (unsigned)(unsigned char)*c];
                if (!*c) break;
            }
        }
        [out appendString:@"    .text\n"];
    }
    // The Crypto framework's kernels the module calls (#1794). The caps probe
    // reads AT_HWCAP on the aapcs64 rows (arm64 Linux, Android) and asks sysctl
    // on Apple's. As the port.
    BOOL cryCaps = [mod referencesSymbolNamed:@"__xc_k_crypto_caps"];
    if (cryCaps) [out appendString:xtArm64CryptoCapsKernel(sArm64Aapcs64Abi)];
    if ([mod referencesSymbolNamed:@"__xc_k_aes_ctr"]) [out appendString:xtArm64CryptoAesCtrKernel()];
    if ([mod referencesSymbolNamed:@"__xc_k_ghash"]) [out appendString:xtArm64CryptoGhashKernel()];
    if (cryCaps) [out appendString:xtArm64CryptoCapsData(sArm64Aapcs64Abi)];
    // Module-level data. Uninit globals → `.lcomm _name, size, 1`
    // (Mach-O treats arg 3 as power-of-two alignment, 1 = 2 bytes).
    // Initialised globals → `.section __DATA,__data` + `.globl _name`
    // + `_name:` + `.byte` payload list.
    BOOL emittedUninitHeader = NO;
    BOOL emittedInitHeader = NO;
    for (XTIRSymbol *sym in mod.symbols) {
        if (sym.kind != XTIRSymbolKindDataGlobal) continue;
        if (!sym.globalType) continue;
        // `extern` — this global is DEFINED IN ANOTHER MODULE. Reserve no storage;
        // the reference to its label is all we emit, and the linker resolves it.
        // Defining it here would give this module a SECOND COPY, whose writes would
        // never reach the defining module's — silently.
        if (sym.isExternalGlobal) continue;
        // Reserved at start-up (#646): here only its 8-byte cell. As the port.
        if (arm64SymbolIsHeapLarge(sym)) {
            [out appendFormat:@"    .comm _%@$xl, 8, 3\n", sym.name];
            continue;
        }
        // Agg globals (e.g. struct globals, or __sdata once static
        // fields land) size in arm64-native widths (8-byte pointers),
        // not the shared 2-byte-pointer layout size.
        // Size the global slot with arm64-native widths, not the shared
        // XTIRLayout/Atari widths: a pointer is 8 bytes here (the backend
        // ldr/str a 64-bit host pointer), so a 2-byte .comm slot would let
        // an 8-byte store/load spill into the adjacent global — and an ARC
        // release's load-old then reads a garbage neighbour as a pointer.
        // arm64FieldWidth handles Agg (recursive), Ptr=8, F32=4, F64=8.
        uint32_t size = (uint32_t)[self arm64FieldWidth:sym.globalType];
        if (size == 0) size = 8;
        // A numeric array the optimiser gave pages of its own (gpu-globals):
        // on a 16 KB boundary, padded to whole pages, as it registered it.
        BOOL page = [sym.attributes[@"gpupage"] boolValue];
        unsigned p2 = page ? 14u : xtArm64GlobalP2Align(size);
        if (page)
            size = (size + 16383u) & ~16383u;
        BOOL isFloat = XTIRTypeKindIsFloating(sym.globalType.kind);
        // A global instance (#641): the object header a heap instance has,
        // magic and count, before the label, which names the fields as a heap
        // reference does. The count is immortal: 0x40000000 is so far from 0
        // and from the teardown marker 0x80000000 that no run's retains and
        // releases reach either, and retain and release stay as they are.
        if ([sym.attributes[@"instance"] boolValue]) {
            if (!emittedInitHeader) {
                [out appendString:@"\n// Module data (initialised)\n"];
                [out appendString:@"    .section __DATA,__data\n"];
                emittedInitHeader = YES;
            }
            unsigned ip2 = p2 > 3u ? p2 : 3u;
            [out appendFormat:@"    .p2align %u\n", ip2];
            if (ip2 > 3u)
                [out appendFormat:@"    .space %u\n", (1u << ip2) - 8u];
            [out appendString:@"    .long 0x58544F4E\n    .long 0x40000000\n"];
            // A `static` global is the module's own: no `.globl` (#1635).
            if (![sym.attributes[@"local"] boolValue]) {
                if ([sym.attributes[@"interpose"] boolValue])
                    [out appendFormat:@"    .weak_definition _%@\n", sym.name];
                [out appendFormat:@"    .globl _%@\n", sym.name];
            }
            [out appendFormat:@"_%@:\n", sym.name];
            [out appendFormat:@"    .space %u\n", (unsigned)size];
            continue;
        }
        if (sym.initialBytes.length > 0) {
            if (!emittedInitHeader) {
                [out appendString:@"\n// Module data (initialised)\n"];
                [out appendString:@"    .section __DATA,__data\n"];
                emittedInitHeader = YES;
            }
            NSData *bytes = sym.initialBytes;
            // The image ends with the last element its initialiser gives; the
            // rest of the slot is one zero fill (#1509).
            NSUInteger full = size;
            if (sym.globalType.kind == XTIRTypeKindAgg && sym.globalType.layout) {
                NSUInteger ext = [XTAggInitRelay extentOf:sym.globalType.layout
                                              widthOfLeaf:^NSUInteger(XTIRType *t) {
                                                  return [XTArm64Backend arm64FieldWidth:t];
                                              }];
                if (ext > full)
                    full = ext;
                // The image is laid out per the IR layout (Ptr 2, xtc floats);
                // arm64 uses Ptr 8 and IEEE. Re-lay it into our layout.
                bytes = [XTAggInitRelay relay:bytes
                                       layout:sym.globalType.layout
                                  widthOfLeaf:^NSUInteger(XTIRType *t) {
                                      return [XTArm64Backend arm64FieldWidth:t];
                                  }
                                    bigEndian:NO];
            }
            if (isFloat && bytes.length != size) {
                // Float globals carry the abstract value as 8 IEEE
                // double bits; arm64 uses native IEEE — emit single
                // (F32) or double (F64) bytes. Byte-list inits
                // (`float f = [b0,b1,b2,b3];`) already match the
                // target slot size — bypass the re-encode.
                double v = 0.0;
                uint64_t raw = 0;
                [bytes getBytes:&raw length:MIN((NSUInteger)8, bytes.length)];
                memcpy(&v, &raw, sizeof(v));
                if (sym.globalType.kind == XTIRTypeKindF64) {
                    NSMutableData *m = [NSMutableData dataWithBytes:&raw length:8];
                    bytes = m;
                } else {
                    float fv = (float)v;
                    uint32_t fb = 0;
                    memcpy(&fb, &fv, sizeof(fb));
                    bytes = [NSMutableData dataWithBytes:&fb length:4];
                }
            }
            // Natural alignment, capped at 8 (uxkit/029). Globals were emitted
            // with NO alignment directive at all, so a pointer-bearing one
            // landed wherever the previous global left the cursor. The
            // in-house linker tolerates that; Apple's ld does not —
            // "pointer not aligned in '__log_logger'+0x3FA50" — which made
            // every `-c` object unusable in a mixed clang link, the exact
            // interop surface `-c` exists for.
            [out appendFormat:@"    .p2align %u\n", p2];
            if (![sym.attributes[@"local"] boolValue]) {
                if ([sym.attributes[@"interpose"] boolValue])
                    [out appendFormat:@"    .weak_definition _%@\n", sym.name];
                [out appendFormat:@"    .globl _%@\n", sym.name];
            }
            [out appendFormat:@"_%@:\n", sym.name];
            const uint8_t *p = bytes.bytes;
            NSUInteger len = bytes.length;
            for (NSUInteger i = 0; i < len; i++) {
                [out appendFormat:@"    .byte 0x%02X\n", p[i]];
            }
            // Zero to the end of the slot when the image falls short.
            if (full > len)
                [out appendFormat:@"    .space %lu\n", (unsigned long)(full - len)];
        } else {
            if (!emittedUninitHeader) {
                [out appendString:@"\n// Module data (zero-init)\n"];
                emittedUninitHeader = YES;
            }
            // `.comm` (not `.lcomm`) so the symbol is global —
            // xtc globals escape (visible across translation units
            // and to a linking C stub). Arg 3 is log2 alignment.
            // Mach-O `.comm` takes LOG2 alignment, so the old `1` meant two
            // bytes — not "none", and not enough for a pointer (uxkit/029).
            // A library's standard-library state (`exported`) is named by
            // `.globl` too, which is what puts it in a dylib's exports.
            if ([sym.attributes[@"exported"] boolValue])
                [out appendFormat:@"    .globl _%@\n", sym.name];
            // A library's standard-library state another library may carry
            // too (#1696): a weak definition, so dyld binds every image's uses
            // to one copy. As the port's weakDefLine.
            if ([sym.attributes[@"interpose"] boolValue])
                [out appendFormat:@"    .weak_definition _%@\n", sym.name];

            // Over 4 GB the 32-bit width wrapped: the layout's whole size, on
            // the 8-byte alignment the cap gives any large array (#646). As the port.
            unsigned long long csize = size;
            unsigned cp2 = p2;
            if (sym.globalType.kind == XTIRTypeKindAgg && sym.globalType.layout.size64 > 0xFFFFFFFFull) {
                csize = sym.globalType.layout.size64;
                cp2 = 3;
            }
            [out appendFormat:@"    .comm _%@, %llu, %u\n", sym.name, csize, cp2];
        }
    }
    // String literals: NUL-terminated bytes in __data. AddrOf of the
    // symbol (kind-agnostic Sym path) resolves to `_<name>`.
    for (XTIRSymbol *sym in mod.symbols) {
        if (sym.kind != XTIRSymbolKindStringLit) continue;
        if (!emittedInitHeader) {
            [out appendString:@"\n// Module data (initialised)\n"];
            [out appendString:@"    .section __DATA,__data\n"];
            emittedInitHeader = YES;
        }
        // LOCAL, like x86-64's: a literal is module-private, and a global
        // `_str_N` collided with the next object's `_str_N` in a multi-object
        // link — the client's format string came out as the library's class
        // name (bug 136). The object writer now honours `.globl`, so a bare
        // label is an object-local symbol the linker tags per object.
        // A table of 32-bit words (pack-native's decode tables) starts on a
        // 4-byte boundary.
        if ([sym.attributes[@"align4"] boolValue])
            [out appendString:@"    .p2align 2\n"];
        [out appendFormat:@"_%@:\n", sym.name];
        const uint8_t *p = sym.stringBytes.bytes;
        NSUInteger len = sym.stringBytes.length;
        if (len == 0) {
            [out appendString:@"    .byte 0x00\n"];
            continue;
        }
        for (NSUInteger i = 0; i < len; i++) {
            [out appendFormat:@"    .byte 0x%02X\n", p[i]];
        }
    }
    // VTables (task #58): one 8-byte method-function pointer per slot.
    // Emitted so the `<Class>$vtbl` symbol the `new` vtable-init
    // references resolves at link time. (arm64 virtual dispatch through
    // these is a follow-up — the 2-byte instance-layout vtable slot
    // can't hold a native 8-byte pointer; see the lowering note.)
    // Every table (the vtables and the conformance itables) goes in one run, in
    // its own section, __DATA,__xt_vtbl, between the labels ___xt_vtbl_lo and
    // ___xt_vtbl_hi. The in-house linkers find the run by those labels and
    // describe it in the image (a Mach-O section, an ELF program header, a PE
    // section); a checked build's vtable check (CheckedVtbl.xc) reads each
    // loaded image's range from there.
    BOOL vtblRun = NO;
    for (XTIRSymbol *sym in mod.symbols) {
        if (sym.kind != XTIRSymbolKindVTable) continue;
        // `extern` — an imported class's vtable lives in its library; emit no local
        // copy (a second table at a different address would break RTTI identity, which
        // compares vtable addresses). The AddrOf reference resolves to the one table.
        if (sym.isExternalGlobal) continue;
        if (!emittedInitHeader) {
            [out appendString:@"\n// Module data (initialised)\n"];
            [out appendString:@"    .section __DATA,__data\n"];
            emittedInitHeader = YES;
        }
        if (!vtblRun) {
            [out appendString:@"    .section __DATA,__xt_vtbl\n    .p2align 3\n___xt_vtbl_lo:\n"];
            vtblRun = YES;
        }
        [out appendFormat:@"    .globl _%@\n", sym.name];
        if ([sym.attributes[@"interpose"] boolValue])
            [out appendFormat:@"    .weak_definition _%@\n", sym.name];
        [out appendFormat:@"    .p2align 3\n_%@:\n", sym.name];
        NSArray<NSString *> *entries = sym.vtableEntryNames;
        if (entries.count == 0) {
            [out appendString:@"    .quad 0\n"];
            continue;
        }
        for (NSString *e in entries) {
            if (!e.length) { [out appendString:@"    .quad 0\n"]; continue; }
            // A conformance itable is (protoId, &table) pairs. The id is a VALUE (a
            // hash of the protocol name), emitted as a literal quad, not a label.
            if ([e hasPrefix:@"__protoid_"])
                [out appendFormat:@"    .quad %@\n", [e substringFromIndex:[@"__protoid_" length]]];
            else
                [out appendFormat:@"    .quad _%@\n", e];
        }
    }
    if (vtblRun)
        [out appendString:@"___xt_vtbl_hi:\n    .section __DATA,__data\n"];
    // Load-time constructors: a pointer to each in the Mach-O __mod_init_func
    // section, which dyld (and the XTOS loader's equivalent scan) runs before
    // main. Drives XG-NIB object-factory self-registration with no per-app code.
    if (mod.moduleInitFunctionNames.count > 0 || simdNames.count > 0 || heapLarge.count > 0) {
        [out appendString:@"\n// Load-time constructors\n"];
        [out appendString:@"    .section __DATA,__mod_init_func,mod_init_funcs\n"];
        [out appendString:@"    .p2align 3\n"];
        // The large globals' storage first: every later constructor may
        // touch them (#646). As the port.
        if (heapLarge.count > 0)
            [out appendString:@"    .quad ___xt_large_init\n"];
        if (simdNames.count > 0)
            [out appendString:@"    .quad ___xt_simd_init\n"];
        for (NSString *initName in mod.moduleInitFunctionNames) {
            [out appendFormat:@"    .quad _%@\n", initName];
        }
    }
    // Checked build: the parameter map the trap reporter reads. One record per
    // function — code address, count, pointer to its parameter array — and two
    // words per parameter: frame offset from x29 (~0 when the allocator kept it
    // in a register and there is nothing to read) and (kind<<8)|width.
    // Emitted whenever this is a CHECKED module, even with zero records. The
    // runtime used to declare it weak and test it for null — but the address of
    // an array is never null, so the compiler folded the guard away and the
    // reporter dereferenced an unresolved symbol. Always defining it removes
    // the question: rt-checked.s and this table are linked together or not at
    // all.
    if (sArm64MSFns != nil) {
        [out appendString:@"\n// Checked-build parameter map (private:docs/Design/memory-safety.md)\n"];
        [out appendString:@"    .section __DATA,__data\n    .p2align 3\n"];
        for (NSUInteger i = 0; i < sArm64MSFns.count; i++) {
            NSDictionary *f = sArm64MSFns[i];
            [out appendFormat:@"___xt_ms_p_%lu:\n", (unsigned long)i];
            // SIGNED, because these fields carry a -1 sentinel for "no home"
            // and the runtime reads them signed. Printed unsigned the sentinel
            // came out as 18446744073709551615 — the same quad, but a different
            // string, and the port spells it -1. The end-of-list marker below
            // was always -1 in both, so one map had two spellings of one value.
            for (NSDictionary *pd in f[@"params"]) {
                [out appendFormat:@"    .quad %lld\n",
                    (long long)[pd[@"off"] longLongValue]];
                [out appendFormat:@"    .quad %lld\n",
                    (long long)[pd[@"kw"] longLongValue]];
                [out appendFormat:@"    .quad %lld\n",
                    (long long)[pd[@"reg"] longLongValue]];
            }
            [out appendFormat:@"___xt_ms_s_%lu:\n", (unsigned long)i];
            for (NSNumber *rn in f[@"saved"])
                [out appendFormat:@"    .quad %lld\n",
                    (long long)rn.longLongValue];
            [out appendString:@"    .quad -1\n"];      // end of the saved list
        }
        [out appendString:@"    .globl ___xt_ms_fns\n___xt_ms_fns:\n"];
        [out appendFormat:@"    .quad %lu\n", (unsigned long)sArm64MSFns.count];
        for (NSUInteger i = 0; i < sArm64MSFns.count; i++) {
            NSDictionary *f = sArm64MSFns[i];
            [out appendFormat:@"    .quad _%@\n", f[@"name"]];
            [out appendFormat:@"    .quad %lu\n",
                (unsigned long)[f[@"params"] count]];
            [out appendFormat:@"    .quad ___xt_ms_p_%lu\n", (unsigned long)i];
            [out appendFormat:@"    .quad %lu\n",
                (unsigned long)[f[@"saveBase"] unsignedLongValue]];
            [out appendFormat:@"    .quad ___xt_ms_s_%lu\n", (unsigned long)i];
        }
    }
    return out;
}

@end
