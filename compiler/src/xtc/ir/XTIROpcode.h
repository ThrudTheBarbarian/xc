// XTIROpcode.h — xtc new-IR opcode catalogue (IR-SPEC §6.1-§6.13)
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// The constant splats a vectorised loop holds in registers before it splats
// the rest where they are used, and the loop body size (instructions) above
// which it holds none: the vector register pool must keep room for the body's
// own values (MD5's rounds). The port's VEC_SPLAT_HOIST_MAX / VEC_SPLAT_BIG_BODY.
#define XTIR_VEC_SPLAT_HOIST_MAX 8
#define XTIR_VEC_SPLAT_BIG_BODY 96

typedef NS_ENUM(uint16_t, XTIROpcode) {
    // ── 6.1 Constants and moves ──────────────────────────────────────
    XTIROpConst, // %r:T <- ImmI/ImmF/ConstAgg
    XTIROpCopy,  // %r:T <- %x:T

    // ── 6.2 Integer arithmetic ───────────────────────────────────────
    XTIROpAdd,
    XTIROpSub,
    XTIROpMul,
    XTIROpSDiv,
    XTIROpUDiv,
    XTIROpSRem,
    XTIROpURem,
    XTIROpNeg,

    // ── 6.2a Floating-point arithmetic ───────────────────────────────
    XTIROpFAdd,
    XTIROpFSub,
    XTIROpFMul,
    XTIROpFDiv,
    XTIROpFNeg,
    XTIROpFSqrt,

    // ── 6.3 Integer bitwise and shifts ───────────────────────────────
    XTIROpAnd,
    XTIROpOr,
    XTIROpXor,
    XTIROpNot,
    XTIROpShl,
    XTIROpLShr,
    XTIROpAShr,
    XTIROpRol,
    XTIROpRor,

    // ── 6.4 Widening, narrowing, casts ───────────────────────────────
    XTIROpSExt,
    XTIROpZExt,
    XTIROpTrunc,
    XTIROpBitcast,
    XTIROpIntToPtr,
    XTIROpPtrToInt,
    XTIROpFpToSI,
    XTIROpFpToUI,
    XTIROpSIToFp,
    XTIROpUIToFp,
    XTIROpFpExt,
    XTIROpFpTrunc,
    XTIROpClassDowncast,
    XTIROpClassDowncastFailable,

    // ── 6.5 Comparisons and selects ──────────────────────────────────
    XTIROpICmp,
    XTIROpFCmp,
    XTIROpSelect,

    // ── 6.6 Memory operations ────────────────────────────────────────
    XTIROpLoad,
    XTIROpStore,
    XTIROpLoadVolatile,
    XTIROpStoreVolatile,
    XTIROpMemCopy,
    XTIROpMemSet,
    XTIROpAddrOf,

    // ── 6.7 Aggregate operations ─────────────────────────────────────
    XTIROpAggBuild,
    XTIROpAggExtract,
    XTIROpAggInsert,
    XTIROpAggLoad,
    XTIROpAggStore,
    XTIROpFieldAddr,
    XTIROpElementAddr,

    // ── 6.8 Control flow (terminators) ───────────────────────────────
    XTIROpBranch,
    XTIROpCondBranch,
    XTIROpSwitch,
    XTIROpReturn,
    XTIROpIndirectBranch,
    XTIROpUnreachable,

    // ── 6.9 Calls ────────────────────────────────────────────────────
    XTIROpCall,
    XTIROpCallIndirect,
    XTIROpCallCloaked,
    XTIROpCallBanked,
    XTIROpCallBankedIndirect,
    XTIROpVTblDispatch,
    /************************************************************************\
    |* ProtoDispatch (recv, ImmI protoId, ImmI methodIndex, args…, mem)
    |*
    |* Dispatch through a PROTOCOL, without a global slot number.
    |*
    |* Slots are numbered per compilation unit, so two independently built
    |* libraries — neither knowing the other exists — hand the same slot to
    |* different protocol methods, and a class conforming to both cannot satisfy
    |* either. That is not fixable by renumbering: a library's vtables are already
    |* emitted and its own dispatch sites already bake its numbers in.
    |*
    |* So protocols leave the flat slot space entirely. `methodIndex` is the
    |* method's position in the protocol's OWN declaration, which depends on
    |* nothing but that declaration — every module derives it identically, with no
    |* coordination. `protoId` is a 32-bit FNV-1a hash of the protocol's name: a
    |* VALUE, not an address, so it survives a .so boundary (the loader binds a
    |* defined symbol locally — see bound-methods-across-modules.md — which is why
    |* an address-based id could not work).
    |*
    |* The receiver's vtable holds its itable at entry 0: pairs of
    |* (protoId, &Class$Proto$itab) terminated by a zero id. Dispatch scans it.
    \************************************************************************/
    XTIROpProtoDispatch,
    /************************************************************************\
    |* ProtoLoad (recv, ImmI protoId, ImmI methodIndex, mem) -> fnptr
    |*
    |* ProtoDispatch's address computation without the call — `&delegate.method`
    |* on a protocol-typed receiver. A NULL result means the class did not
    |* implement an `optional` method, which is exactly what makes `respondsTo`
    |* a plain null test on the `^`.
    \************************************************************************/
    XTIROpProtoLoad,
    // VTblLoad (recv, slot) -> fnptr — read a method out of the receiver's
    // vtable WITHOUT calling it. This is VTblDispatch's address computation
    // (vtable ptr at recv[0], method at vtbl[slot * stride]) minus the call,
    // and it is how `&obj.method` gets its code word.
    //
    // Two properties it must have, both load-bearing:
    //   - a null `recv` yields 0 rather than faulting, so `&nullDelegate.m`
    //     is falsy instead of a crash;
    //   - an empty slot yields 0, which is what makes an unimplemented
    //     `optional` protocol method come back falsy — every backend already
    //     emits an unfilled vtable slot as a null word.
    // See private:docs/Design/bound-methods.md.
    XTIROpVTblLoad,

    // ── 6.9b Variadic access (abstract) ──────────────────────────────
    // Emitted by the front end so the va_list mechanism is NOT baked into
    // the lowered IR; a per-target lowering (the default pack-buffer pass
    // for 6502/m68k, or native AAPCS in the arm9/arm64 backends) expands
    // them. Both are memory-effecting (carry a mem input, produce a mem
    // result) so they're never reordered, CSE'd, or dead-stripped.
    XTIROpVaStart, // %mem      <- VaStart cursorSlot, memIn   (reset cursor → 0)
    XTIROpVaArg,   // %val:T,%m <- VaArg   cursorSlot, memIn   (read T, advance cursor)

    // ── 6.10 Phi ─────────────────────────────────────────────────────
    XTIROpPhi,

    // ── 6.11 ARC operations ──────────────────────────────────────────
    XTIROpRetain,
    XTIROpRelease,
    XTIROpAutorelease,
    XTIROpWeakRegister,
    XTIROpWeakUnregister,
    XTIROpWeakLoad,

    // ── 6.12 Banking and bank state ──────────────────────────────────
    XTIROpBankSave,
    XTIROpBankRestore,
    XTIROpBankSelectFor,

    // ── 6.13 Inline assembly ─────────────────────────────────────────
    XTIROpAsm,

    // ── 6.14 Debug ───────────────────────────────────────────────────
    XTIROpDbgValue,

    // ── 6.15 SIMD (internal: created by the arm64 vectorizer, never
    //          round-tripped through the IR text — produced and consumed
    //          within xtcg's pipeline+backend) ───────────────────────────
    XTIROpVLoad,  // %v:Vec <- ptr, mem        (load 128 bits)
    XTIROpVStore, // %mem <- ptr, %v:Vec, mem  (store 128 bits)
    XTIROpVSplat, // %v:Vec <- scalar          (broadcast lane value)
    XTIROpVAdd,
    XTIROpVSub,
    XTIROpVMul,
    XTIROpVDiv,       // %v:Vec <- a, b   (lane-wise float divide; f32/f64 lanes only)
    XTIROpVSqrt,      // %v:Vec <- a      (lane-wise float square root)
    XTIROpVAnd,
    XTIROpVOr,
    XTIROpVXor,
    XTIROpVMax,       // %v:Vec <- a, b   (lane-wise max; u/s from lane type)
    XTIROpVMin,       // %v:Vec <- a, b   (lane-wise min; u/s from lane type)
    XTIROpVICmp,      // %v:Vec <- a, b   (lane-wise compare → 0/-1 mask; predicate)
    XTIROpVAddLP,     // %v:Vec(2W) <- a:Vec(W)  (unsigned add-long-pairwise/uaddlp)
    XTIROpVMulHi,     // %v:Vec(W) <- a:Vec(W), b:Vec(W)  (HIGH half of the lane product)
    XTIROpVLShr,      // %v:Vec(W) <- a:Vec(W), #imm  (logical shift right by a constant)
    XTIROpVShl,       // %v:Vec(W) <- a:Vec(W), #imm  (shift left by a constant)
    XTIROpVNot,       // %v:Vec(W) <- a:Vec(W)        (bitwise not)
    XTIROpVExtract,   // scalar <- a:Vec(W), #lane    (one lane, as a scalar)
    XTIROpVBsl,       // %v:Vec(W) <- m, a, b  (bitwise select: (m & a) | (~m & b))
    XTIROpVRotl,      // %v:Vec(W) <- a, #imm  (lane rotate left by a constant)
    XTIROpVReduceAdd, // scalar <- %v:Vec  (horizontal add of all lanes)
    XTIROpVReduceMax, // scalar <- %v:Vec  (horizontal max; u/s from result type)
    XTIROpVReduceMin, // scalar <- %v:Vec  (horizontal min; u/s from result type)
    XTIROpVFCmp,      // %v:Vec(I32) <- a:Vec(F32), b  (lane-wise float compare -> 0/-1 mask)
    XTIROpVSIToFp,    // %v:Vec(F32) <- a:Vec(I32)     (signed lanes to float)
    XTIROpVFpToSI,    // %v:Vec(I32) <- a:Vec(F32)     (float lanes to signed, truncating; #27)
    // The 16-bit floats' lanes (float sizes P1). A Vec(U16) holds f16 or bf16
    // patterns, at half the width of the Vec(F32) it widens to: the lane counts
    // agree. VFpExt / VFpTrunc: f16 to f32 and back, rounding to nearest even.
    // VWiden: each u16 lane zero-extended to 32 bits and shifted left by #imm
    // (16: bf16 to f32). VNarrow: each 32-bit lane's low half. VHAdd .. VHSqrt:
    // f16 arithmetic, one rounding per lane (FEAT_FP16).
    XTIROpVFpExt,     // %v:Vec(F32) <- a:Vec(U16)
    XTIROpVFpTrunc,   // %v:Vec(U16) <- a:Vec(F32)
    XTIROpVWiden,     // %v:Vec(32-bit) <- a:Vec(U16), #imm
    XTIROpVNarrow,    // %v:Vec(U16) <- a:Vec(32-bit)
    XTIROpVHAdd,      // %v:Vec(U16) <- a, b   (f16 lanes)
    XTIROpVHSub,
    XTIROpVHMul,
    XTIROpVHDiv,
    XTIROpVHSqrt,     // %v:Vec(U16) <- a
};

/// Returns YES for terminator opcodes (Branch, CondBranch, Switch,
/// Return, IndirectBranch, Unreachable).
BOOL XTIROpcodeIsTerminator(XTIROpcode op);

/// Returns YES for opcodes that take/return a memory token.
BOOL XTIROpcodeTouchesMemory(XTIROpcode op);

/// Returns YES for opcodes that may write memory: every store (vector and
/// aggregate ones too), every call and dispatch, the ARC and weak ops, Asm,
/// VaStart and VaArg.
BOOL XTIROpcodeMayWriteMemory(XTIROpcode op);

/// Returns YES for opcodes that run code a pass cannot see: every call, direct
/// or not, and a method dispatch.
BOOL XTIROpcodeCallsOut(XTIROpcode op);

/// Returns YES for opcodes that clobber the caller-saved registers: the calls,
/// the dispatches, and the ops the back ends make into calls (the homing list).
BOOL XTIROpcodeClobbersCallerSaved(XTIROpcode op);

/// Opcodes whose instruction carries a predicate a copy must keep: the
/// compares' operator, FpToSI / FpToUI's XTIRConvUnchecked (C's casts), and
/// FAdd / FSub's XTIRFpContract (a copy of a fused add fuses too, as in the
/// port: the unrolled copies of a matrix nest's accumulator, #351), and a
/// vectorised one's VAdd / VSub (its lanes fuse as the scalar add did).
static inline BOOL XTIROpCarriesPredicate(XTIROpcode op)
    {
    return op == XTIROpICmp || op == XTIROpFCmp || op == XTIROpVICmp || op == XTIROpVFCmp
        || op == XTIROpFpToSI || op == XTIROpFpToUI || op == XTIROpFAdd || op == XTIROpFSub
        || op == XTIROpVAdd || op == XTIROpVSub;
    }

NS_ASSUME_NONNULL_END
