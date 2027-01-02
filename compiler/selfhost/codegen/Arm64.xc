// Arm64.xc — the IR, as AArch64 assembly.
// =========================================================================
//
// self-hosting M14. The port of XTArm64Backend. The A9's back end went first
// (M9) because that is the machine the compiler has to RUN on; this one is the
// machine the compiler is BUILT on, so it is what closes the loop: with it,
// every stage on the host — preprocessor, lexer, parser, sema, IR lowering,
// optimiser, code generator — exists in xtc.
//
// The oracle is `xtcg-arm64 -O0`: same IR in, and the assembly text has to
// come out byte for byte the same. `-O0` because the optimiser is a separate
// port and already at parity — at -O0 the pipeline is a pass-through, so this
// compares the CODE GENERATOR and nothing else. `selfhost/tools/arm64-diff.sh`
// is the harness.
//
// AArch64 is a 64-bit machine: pointers are 8 bytes and every scalar value
// gets an 8-byte frame slot. As with every other backend, aggregate sizes and
// field offsets are recomputed here in the target's own widths rather than
// taken from the IR's layout table — the type-width invariant
// (private:docs/Design/type-width-invariant.md) is exactly about the two agreeing.
//
// An opcode this slice does not emit yet is recorded BY NAME and the whole
// file is refused (exit 3). A back end that quietly skipped an instruction
// would emit assembly that assembles cleanly and computes the wrong thing,
// which is the one failure this harness exists to prevent.

#import "Foundation.xc"
#import <MsFn>
#import "Stdio.xc"
#import "Process.xc"
#import <Ir>
#import "IrDefs.xc"
#import <CgCommon>
#import <Homing>
#import <SortStable>

// C and C++ input (the driver sets it): each function's callee saves go out
// as `.xc_saves`, from which the assembler builds the unwind tables a C++
// exception passing an xcc frame needs. Off for xc, whose output it leaves
// as it was.
bool gArm64EhTables;
void arm64SetEhTables(bool on) { gArm64EhTables = on; }

// A growable list of u32 on the heap, freed explicitly (release). The liveness
// run keeps its per-block member lists and its per-value tables in these: the
// sets of boxed values it used to build allocated and hashed on every add and
// copy, and that was most of the arm64 back end's time on a large module.
class LiveVec
    {
    u32* _v;
    u32 _n;
    u32 _cap;

    void init(void)
        {
        _n = 0;
        _cap = 0;
        }
    u32 count(void)
        {
        return _n;
        }
    u32 get(u32 i)
        {
        return _v[i];
        }
    void set(u32 i, u32 x)
        {
        _v[i] = x;
        }
    // The entry at i, or 0 past the end.
    u32 at(u32 i)
        {
        return i < _n ? _v[i] : 0;
        }
    void push(u32 x)
        {
        if (_n == _cap)
            grow(_n + 1);
        _v[_n] = x;
        _n = _n + 1;
        }
    // Sets entry i, first extending the list with zeros to reach it.
    // The fill is :serial. Written as a counted while loop, --par-style=auto
    // made a par block of it: a par run for every put, a few words each, and
    // on Linux every run pins its caller to the first CPU.
    void put(u32 i, u32 x)
        {
        if (i >= _cap)
            grow(i + 1);
        for (u32 k = _n; k <= i; k = k + (u32)1) : serial
            _v[k] = 0;
        if (_n <= i)
            _n = i + 1;
        _v[i] = x;
        }
    void grow(u32 need)
        {
        u32 c = _cap == 0 ? 64 : _cap;
        while (c < need)
            c = c * 2;
        u32* nv = new u32[c];
        for (u32 k = (u32)0; k < _n; k = k + (u32)1)
            nv[k] = _v[k];
        if (_cap > 0)
            delete _v;
        _v = nv;
        _cap = c;
        }
    void release(void)
        {
        if (_cap > 0)
            delete _v;
        _cap = 0;
        _n = 0;
        }
    }

class Arm64
{
    IRModule* _m;
    // name -> the FIRST symbol of that name (symbolNamed), built on first use
    // and rebuilt if the module's table grew; a linear scan per call was
    // quadratic in a module that imports most of the tree (2026-11-02).
    Map* _symIdx;
    u32 _symIdxN;
    IRModule* _symIdxM;
    // receiver type -> the vtable virtualCallee reads, or _vcNone (2026-11-02)
    Map* _vcIdx;
    u32 _vcIdxN;
    IRModule* _vcIdxM;
    String* _vcNone;
    // Thread-safe ARC (private:docs/Design/threading.md §4.1): the refcount update as an
    // ATOMIC read-modify-write. Decided per module in assembly(), on exactly
    // when the module spawns a thread — two threads sharing an object race on a
    // plain load/add/store and either leak it or free it while it is live.
    bool       _atomicArc;
    // -fthread-safe-arc / -fno-thread-safe-arc: 1 forces atomic refcounts, 0
    // forces plain ones, -1 (the default) leaves the per-module decision above.
    i32        _arcOverride;
    // Plain AAPCS64 instead of Darwin's two deviations: the C-variadic tail is
    // placed like a named argument, and every overflow argument gets an 8-byte
    // slot rather than being packed to its natural size. Set for `-A android`.
    bool       _aapcs64Abi;
    // Whether ARMv8.1 LSE is guaranteed. Apple Silicon is ARMv8.5; Android's
    // minSdk floor is plain armv8-a, where `ldaddl`/`ldaddal` do not exist —
    // the NDK assembler refuses them and a device without them takes SIGILL.
    bool       _lseAtomics;
    u32        _loopAlign;      // loop heads on 2^n bytes, 0 none (the row's loop-align)
    bool       _matMulSelect;   // the row's matrix kernels choose at run time (arm64 macOS)
    IRFunc*   _fn;
    Array*    _innerBody;       // per block index: its innermost loop's body (indices), empty outside loops
    String*   _out;
    // The block emitted after the current one, for a branch that can fall
    // into it; and the out-of-line stubs of the function being emitted,
    // written after its last block.
    IRBlock*  _nextBB;
    String*   _coldStubs;
    Map*      _slot;            // value -> byte offset in the frame
    Map*      _defOf;           // value -> the instruction that defines it
    Map*      _defSeq;          // value -> its place in definition order (1, 2, ...)
    Map*      _vecCalleeUsed;   // "d8".."d15" the vector allocator took (float-free functions)
    Map*      _useCount;        // value -> how many operands read it
    Map*      _foldedAddr;      // values whose def is folded away (never emitted)
    Map*      _foldInfo;        // a Load/Store's pointer -> the addr insn to inline
    Map*      _fusedCmps;       // ICmps emitted as part of their block's branch
    Map*      _bitTests;        // a fused ICmp of (x & 2^k) against 0 -> its And: tbz/tbnz (#22)
    Map*      _btAnds;          // those Ands, which are not emitted
    Map*      _fusedAnds;       // a short-circuit And's value -> its two comparisons
    Map*      _fixedCvts;       // an FDiv emitted as `scvtf #k` -> the convert it reads (#1986)
    Map*      _fusedOrs;        // the same for a short-circuit Or
    u32       _frame;           // the frame size the prologue reserves
    u32       _maxOutStack;     // AAPCS64 outgoing-argument area, at the bottom
    bool      _failed;          // an opcode this slice does not emit yet
    String*   _why;
    Array*    _missing;         // …every distinct one, for the work queue

    void init(void)
    {
        _out = new String();
        _slot = new Map();
        _missing = new Array();
        _failed = false;
        _frame = (u32)0;
        _canaryOff = (u32)0;
        _canaryN = (u32)0;
        _ditOff = (u32)0;
        _ditN = (u32)0;
        _scrubFrame = false;
        _scrubN = (u32)0;
        _maxOutStack = (u32)0;
        _aapcs64Abi = false;      // Darwin's deviations unless told otherwise
        _lseAtomics = true;       // Apple Silicon always has them
        _arcOverride = (i32)-1;
    }

    void setAapcs64Abi(bool on) { _aapcs64Abi = on; }
    void setLseAtomics(bool on) { _lseAtomics = on; }
    void setLoopAlign(u32 p2) { _loopAlign = p2; }
    // The row's matrix kernels choose at run time (arm64 macOS: SME, AMX or
    // NEON): ___xt_mm_tiles answers through the selection in every object.
    void setMatMulSelect(bool b) { _matMulSelect = b; }
    void setThreadSafeArcOverride(i32 mode) { _arcOverride = mode; }

    bool   failed(void)  { return _failed; }
    String* why(void)    { return _why; }
    Array* missing(void) { return _missing; }

    // Record an opcode this slice cannot emit. Recorded once each, so the
    // harness's report is the distinct work queue rather than a frequency
    // count of one file's instructions.
    void unsupported(String* op)
    {
        _failed = true;
        if (_why == (String*)0) _why = op;
        for (u32 i = (u32)0; i < _missing.count(); i = i + (u32)1)
            if (((String*)_missing.get(i)).equals(op)) return;
        _missing.add((Object*)op);
    }

    // ── Type sizing, AArch64-native ──────────────────────────────────────
    // A type is its SPELLING here, so these read the text rather than a kind.
    static bool isPtrTy(String* t)
    { return IRType.isPtr(t); }

    static bool isAggTy(String* t)
    { return IRType.isAgg(t); }

    static bool isMemTy(String* t)
    { return IRType.is(t, tyMem); }

    static bool isVecTy(String* t)
    { return IRType.isVec(t); }

    // The width a scalar leaf occupies. Pointers are 8 on this target — the
    // half of the type-width invariant the BACK END owns.
    static u32 width(String* t)
    {
        u32 w = IRType.bytes(t);
        if (w != 0) return w;
        if (isPtrTy(t)) return (u32)8;
        if (isVecTy(t)) return (u32)16;
        return (u32)0;
    }

    // log2 of a global's alignment: natural, capped at 8 — the cap the front
    // end already uses for struct fields on this target. Derived from SIZE
    // because that is all the emit site has; right for every scalar, and safe
    // for an aggregate, since anything 8 bytes or larger may hold a pointer.
    static u32 globalP2Align(u32 size)
    {
        if (size >= (u32)8) return (u32)3;
        if (size >= (u32)4) return (u32)2;
        if (size >= (u32)2) return (u32)1;
        return (u32)0;
    }

    // ── Entry point ──────────────────────────────────────────────────────
    String* assembly(IRModule* m)
    {
        _m = m;
        _atomicArc = _arcOverride >= (i32)0 ? _arcOverride != (i32)0 : CgCommon.arcAtomic(m, _lseAtomics);
        // The parameter map (and every frame kept) is for the backtracing
        // reporter of -fbounds-check, which is linked separately; a module
        // that brings its own checker (Checked.xc, -fbounds-check=light) needs neither.
        _msFns = CgCommon.referencesSymbol(m, String.withCString("_xt_check_bounds"))
                 && !definesFunction(m, String.withCString("_xt_check_bounds"))
               ? new Array() : (Array*)0;
        _out = new String();
        _out.appendCString("// Generated by XTArm64Backend — DO NOT EDIT\n");
        _out.appendCString(".text\n\n");
        // Float dispatch (--simd=auto): a dispatched function's NAME is a stub
        // that branches through its slot, and its body is `<name>$base`; the
        // `<name>$fp16` clone is an ordinary function. The slots start at the
        // base bodies, so the program is correct before _xt_simd_select runs.
        // As the reference.
        _simdNames = new Array();
        for (u32 f = (u32)0; f < m.funcs().count(); f = f + (u32)1) {
            IRFunc* sf = (IRFunc*)m.funcs().get(f);
            if (sf.blocks().count() > (u32)0 && sf.simdDispatch()) {
                String* nm = sf.name();
                _out.appendFormat(".globl _%s\n.p2align 2\n_%s:\n    adrp x16, ___simd_%s@PAGE\n"
                                  "    ldr x16, [x16, ___simd_%s@PAGEOFF]\n    br x16\n",
                                  nm.cString(), nm.cString(), nm.cString(), nm.cString());
                _simdNames.add((Object*)nm);
                String* bn = String.withString(nm);
                bn.appendCString("$base");
                sf.setName(bn);
            }
            // Each function is peepholed in ISOLATION — slot offsets are
            // per-function, so a scan across a boundary would compare offsets
            // from two different frames.
            String* module = _out;
            _out = new String();
            emitFunction((IRFunc*)m.funcs().get(f));
            _out.appendCString("\n");   // the blank line before the next function
            // An inline-asm body is the user's: out of the peepholes' sight (#306).
            Array* asmBodies = new Array();
            String* emitted = _out;
            bool hasAsm = emitted.contains(String.withCString("    // inline asm\n"));
            // The text passes take and give lines: split once here, joined
            // once after (#333).
            Array* pl = linesOf(emitted);
            if (hasAsm) pl = hideAsm(pl, asmBodies);
            _parseMemo = new Map();
            if (_parseNone == (Array*)0)
                _parseNone = new Array();
            pl = peepholeFallthroughLines(peepholeUsraLines(peepholeRedundantCmpLines(peepholeAndsFoldLines(
                    peepholeCopyPropLines(peepholeRedundantReloadsLines(peepholeSpillsLines(pl)))))));
            _parseMemo = (Map*)0;
            if (hasAsm) pl = restoreAsm(pl, asmBodies, emitted);
            module.append(joinLines(tbzInRange(elideLeafFrame(expandStagedSlots(pl)))));
            _out = module;
        }
        emitHeapLargeInit(m);
        // The selection: one table of {slot, base, fp16} and a load-time
        // constructor that hands it to the runtime, which fills each slot for
        // the level this machine (or XC_SIMD) picks. First in the constructor
        // list. As the reference.
        if (_simdNames.count() > (u32)0) {
            _out.appendFormat("\n.p2align 2\n___xt_simd_init:\n    adrp x0, ___xt_simd_table@PAGE\n"
                              "    add x0, x0, ___xt_simd_table@PAGEOFF\n    mov w1, #%u\n    b __xt_simd_select\n",
                              _simdNames.count());
            _out.appendCString("    .section __DATA,__data\n    .p2align 3\n");
            for (u32 i = (u32)0; i < _simdNames.count(); i = i + (u32)1) {
                String* nm = (String*)_simdNames.get(i);
                _out.appendFormat("___simd_%s:\n    .quad _%s$base\n", nm.cString(), nm.cString());
            }
            _out.appendCString("___xt_simd_table:\n");
            for (u32 i = (u32)0; i < _simdNames.count(); i = i + (u32)1) {
                String* nm = (String*)_simdNames.get(i);
                String* b = String.withString(nm);
                b.appendCString("$base");
                String* h = String.withString(nm);
                h.appendCString("$fp16");
                if (!definesFunction(m, h))
                    h = b;
                _out.appendFormat("    .quad ___simd_%s\n    .quad _%s\n    .quad _%s\n", nm.cString(), b.cString(), h.cString());
            }
            _out.appendCString("    .text\n");
        }
        // The SME matrix kernels the module calls (idiom-matmul), and the state
        // byte and sysctl name they share. Module-private labels: each object
        // that calls a kernel carries its own copy.
        bool smeF32 = CgCommon.referencesSymbol(m, String.withCString("__xt_sme_gemm_f32"));
        bool smeF64 = CgCommon.referencesSymbol(m, String.withCString("__xt_sme_gemm_f64"));
        bool smeF32f = CgCommon.referencesSymbol(m, String.withCString("__xt_sme_gemm_f32_fast"));
        bool smeF64f = CgCommon.referencesSymbol(m, String.withCString("__xt_sme_gemm_f64_fast"));
        if (smeF32) _out.append(smeGemmKernel(false, true));
        if (smeF64) _out.append(smeGemmKernel(true, true));
        if (smeF32f) _out.append(smeGemmKernel(false, false));
        if (smeF64f) _out.append(smeGemmKernel(true, false));
        // The NEON kernels: the SME float kernels fall back to them without
        // SME, and an arm64 row without SME calls them itself.
        // An SME float kernel brings the selection, the AMX kernels and the
        // NEON kernels they fall back to and test against (#799).
        // Only the `_fast` entries choose a kernel (SME, AMX or NEON); the
        // checked ones are the unfused NEON kernel (#844).
        // The linear kernels (#2212) run in the selection's SME too.
        bool slF32 = CgCommon.referencesSymbol(m, String.withCString("__xt_sme_lint_f32"));
        bool slBf16 = CgCommon.referencesSymbol(m, String.withCString("__xt_sme_lint_bf16"));
        bool slF16 = CgCommon.referencesSymbol(m, String.withCString("__xt_sme_lint_f16"));
        bool mmF = smeF32f || smeF64f || slF32 || slBf16 || slF16;
        // An object that asks for the tiles but calls no kernel (libRuntime's
        // blocking driver, which is handed the kernel by address) still asks
        // the selection on a Mac: a quiet copy of it, with no notes (the
        // program's own copy says them), and the self-test and the kernels
        // that runs.
        bool mmTilesRef = CgCommon.referencesSymbol(m, String.withCString("__xt_mm_tiles"));
        bool mmQuiet = !mmF && _matMulSelect && mmTilesRef;
        bool mmSel = mmF || mmQuiet;
        if (smeF32 || CgCommon.referencesSymbol(m, String.withCString("__xt_neon_gemm_f32"))) _out.append(neonGemmKernel(false, true));
        if (smeF64 || CgCommon.referencesSymbol(m, String.withCString("__xt_neon_gemm_f64"))) _out.append(neonGemmKernel(true, true));
        if (smeF32f || mmSel || CgCommon.referencesSymbol(m, String.withCString("__xt_neon_gemm_f32_fast"))) _out.append(neonGemmKernel(false, false));
        if (smeF64f || mmSel || CgCommon.referencesSymbol(m, String.withCString("__xt_neon_gemm_f64_fast"))) _out.append(neonGemmKernel(true, false));
        if (mmSel)
            {
            _out.append(amxGemmKernel(false, false));
            _out.append(amxGemmKernel(true, false));
            _out.append(mmSelect(mmF));
            _out.append(amxSelftest());
            }
        // The skinny product's kernels (#927), for ParSkinny.
        if (CgCommon.referencesSymbol(m, String.withCString("__xt_neon_skinny_f32"))) _out.append(neonSkinnyKernel((u32)0));
        if (CgCommon.referencesSymbol(m, String.withCString("__xt_neon_skinny_bf16"))) _out.append(neonSkinnyKernel((u32)1));
        if (CgCommon.referencesSymbol(m, String.withCString("__xt_neon_skinny_f16"))) _out.append(neonSkinnyKernel((u32)2));
        if (CgCommon.referencesSymbol(m, String.withCString("__xt_neon_skinnyc_f32"))) _out.append(neonSkinnyColKernel());
        if (CgCommon.referencesSymbol(m, String.withCString("__xt_neon_lanes_f32"))) _out.append(neonLanesKernel((u32)0));
        if (CgCommon.referencesSymbol(m, String.withCString("__xt_neon_lanes_bf16"))) _out.append(neonLanesKernel((u32)1));
        if (CgCommon.referencesSymbol(m, String.withCString("__xt_neon_lanes_f16"))) _out.append(neonLanesKernel((u32)2));
        if (slF32) _out.append(smeLinKernel((u32)0));
        if (slBf16) _out.append(smeLinKernel((u32)1));
        if (slF16) _out.append(smeLinKernel((u32)2));
        // A blocking driver's question (T4a): on a Mac, through the selection.
        if (mmTilesRef)
            _out.append(mmTiles(mmSel));
        // The integer kernels probe SME2 as well, for their 16-bit form.
        bool smeU32 = CgCommon.referencesSymbol(m, String.withCString("__xt_sme_gemm_u32"));
        bool smeI32 = CgCommon.referencesSymbol(m, String.withCString("__xt_sme_gemm_i32"));
        if (smeU32) _out.append(smeGemmIntKernel(false));
        if (smeI32) _out.append(smeGemmIntKernel(true));
        // The 64-bit ones probe FEAT_SME_I16I64.
        bool smeU64 = CgCommon.referencesSymbol(m, String.withCString("__xt_sme_gemm_u64"));
        bool smeI64 = CgCommon.referencesSymbol(m, String.withCString("__xt_sme_gemm_i64"));
        if (smeU64) _out.append(smeGemmI64Kernel(false));
        if (smeI64) _out.append(smeGemmI64Kernel(true));
        if (smeF32 || smeF64 || smeF32f || smeF64f || smeU32 || smeI32 || smeU64 || smeI64 || mmQuiet || mmF) {
            _out.appendCString("\n    .section __DATA,__data\n___xt_sme_state:\n    .byte 0x00\n___xt_sme_feat:\n");
            String* feat = String.withCString("hw.optional.arm.FEAT_SME");
            for (u32 i = (u32)0; i <= feat.byteLength(); i = i + (u32)1) {
                u32 c = i < feat.byteLength() ? (u32)feat.byteAt(i) : (u32)0;
                _out.append(String.withFormat("    .byte 0x%02X\n", c));
            }
            if (mmSel)
                _out.append(mmData());
            if (smeU32 || smeI32) {
                _out.appendCString("___xt_sme2_state:\n    .byte 0x00\n___xt_sme2_feat:\n");
                String* feat2 = String.withCString("hw.optional.arm.FEAT_SME2");
                for (u32 i = (u32)0; i <= feat2.byteLength(); i = i + (u32)1) {
                    u32 c = i < feat2.byteLength() ? (u32)feat2.byteAt(i) : (u32)0;
                    _out.append(String.withFormat("    .byte 0x%02X\n", c));
                }
            }
            if (smeU64 || smeI64) {
                _out.appendCString("___xt_smei64_state:\n    .byte 0x00\n___xt_smei64_feat:\n");
                String* feat3 = String.withCString("hw.optional.arm.FEAT_SME_I16I64");
                for (u32 i = (u32)0; i <= feat3.byteLength(); i = i + (u32)1) {
                    u32 c = i < feat3.byteLength() ? (u32)feat3.byteAt(i) : (u32)0;
                    _out.append(String.withFormat("    .byte 0x%02X\n", c));
                }
            }
            _out.appendCString("    .text\n");
        }
        // The Crypto framework's kernels the module calls (#1794). The caps
        // probe reads AT_HWCAP on the aapcs64 rows (arm64 Linux, Android) and
        // asks sysctl on Apple's.
        bool cryCaps = CgCommon.referencesSymbol(m, String.withCString("__xc_k_crypto_caps"));
        if (cryCaps) _out.append(cryptoCapsKernel(_aapcs64Abi));
        if (CgCommon.referencesSymbol(m, String.withCString("__xc_k_aes_ctr"))) _out.append(cryptoAesCtrKernel());
        if (CgCommon.referencesSymbol(m, String.withCString("__xc_k_ghash"))) _out.append(cryptoGhashKernel());
        if (cryCaps) _out.append(cryptoCapsData(_aapcs64Abi));
        emitModuleData(m);
        emitMsMap();
        return _out;
    }

    // The three SME matrix kernels' shared parts (#336). The entry: the
    // header, the frame (fp/lr, x19-x28, d8-d15), the arguments into x19 A,
    // x20 B, x21 C, x22 M, x23 N, x24 K, x25 lda, x26 ldb, x27 ldc, and the
    // probe for SME itself, once; without it the kernel returns 0.
    // `neon`: a float kernel, which without SME hands its arguments to the
    // NEON kernel; an integer one returns 0 and the loop runs.
    String* smeGemmEntry(u8* name, u8* L, bool neon)
    {
        String* o = new String();
        o.append(String.withFormat("\n// SME matrix kernel (%s)\n    .p2align 2\n", name));
        o.append(String.withFormat("___xt_sme_gemm_%s:\n", name));
        o.appendCString("    stp x29, x30, [sp, #-160]!\n    mov x29, sp\n"
                         "    stp x19, x20, [sp, #16]\n    stp x21, x22, [sp, #32]\n"
                         "    stp x23, x24, [sp, #48]\n    stp x25, x26, [sp, #64]\n"
                         "    stp x27, x28, [sp, #80]\n    stp d8, d9, [sp, #96]\n"
                         "    stp d10, d11, [sp, #112]\n    stp d12, d13, [sp, #128]\n"
                         "    stp d14, d15, [sp, #144]\n");
        o.appendCString("    mov x19, x0\n    mov x20, x1\n    mov x21, x2\n"
                         "    mov w22, w3\n    lsr x23, x3, #32\n    mov w24, w4\n"
                         "    mov w25, w5\n    mov w26, w6\n    mov w27, w7\n");
        // A float kernel runs where the selection says (#799): SME, else the
        // AMX kernel or the NEON one, with these arguments.
        if (neon)
            {
            o.append(String.withFormat("    bl ___xt_mm_select\n    cmp w0, #1\n    b.eq %ssme\n", L));
            o.append(String.withFormat("    cmp w0, #2\n    b.eq %samx\n", L));
            o.append(String.withFormat("    b %sneon\n%ssme:\n    mov w0, #0\n", L, L));
            return o;
            }
        o.appendCString("    adrp x8, ___xt_sme_state@PAGE\n"
                         "    ldrb w9, [x8, ___xt_sme_state@PAGEOFF]\n");
        o.append(String.withFormat("    cbnz w9, %sknown\n", L));
        o.append(smeProbe("sme"));
        o.append(String.withFormat("%sknown:\n    mov w0, #0\n    cmp w9, #1\n    b.ne %sret\n", L, L));
        return o;
    }

    // The bounds checks, elements of 1 << sh bytes: nothing to compute when M
    // or N is 0; rows of C must not overlap (ldc >= N); every last index must
    // fit 32 bits; and C must not overlap A or B (none read when K == 0).
    String* smeGemmBounds(u8* L, i32 sh)
    {
        String* o = new String();
        o.append(String.withFormat("    cbz x22, %sdone\n    cbz x23, %sdone\n", L, L));
        o.append(String.withFormat("    cmp x27, x23\n    b.lo %sret\n", L));
        // x10 = (M-1)*ldc + N, then C's end
        o.appendCString("    sub x9, x22, #1\n    madd x10, x9, x27, x23\n");
        o.append(String.withFormat("    sub x11, x10, #1\n    lsr x11, x11, #32\n    cbnz x11, %sret\n", L));
        o.append(String.withFormat("    add x10, x21, x10, lsl #%d\n", sh));
        o.append(String.withFormat("    cbz x24, %sgo\n", L));
        // A: (M-1)*lda + K - 1 < 2^32; A end = A + ((M-1)*lda + K) * size
        o.appendCString("    madd x11, x9, x25, x24\n    sub x12, x11, #1\n    lsr x12, x12, #32\n");
        o.append(String.withFormat("    cbnz x12, %sret\n", L));
        o.append(String.withFormat("    add x11, x19, x11, lsl #%d\n", sh));
        o.append(String.withFormat("    cmp x21, x11\n    ccmp x19, x10, #2, lo\n    b.lo %sret\n", L));
        // B: (K-1)*ldb + N - 1 < 2^32; B end = B + ((K-1)*ldb + N) * size
        o.appendCString("    sub x12, x24, #1\n    madd x11, x12, x26, x23\n    sub x12, x11, #1\n    lsr x12, x12, #32\n");
        o.append(String.withFormat("    cbnz x12, %sret\n", L));
        o.append(String.withFormat("    add x11, x20, x11, lsl #%d\n", sh));
        o.append(String.withFormat("    cmp x21, x11\n    ccmp x20, x10, #2, lo\n    b.lo %sret\n", L));
        return o;
    }

    // The way out: `ok` returns 1, `bail` (the loop must run) 0; the buffer
    // freed, then `done` (nothing to compute: 1) and `ret` restore the frame.
    String* smeGemmExit(u8* L, u8* bail)
    {
        String* o = new String();
        o.append(String.withFormat("%sok:\n    smstop\n    mov w22, #1\n    b %sfree\n", L, L));
        o.append(String.withFormat("%s%s:\n    smstop\n    mov w22, #0\n%sfree:\n    cbz x28, %sfreed\n    mov x0, x28\n    bl _free\n", L, bail, L, L));
        o.append(String.withFormat("%sfreed:\n    mov w0, w22\n    b %sret\n%sdone:\n    mov w0, #1\n%sret:\n", L, L, L, L));
        o.appendCString("    ldp d14, d15, [sp, #144]\n    ldp d12, d13, [sp, #128]\n"
                         "    ldp d10, d11, [sp, #112]\n    ldp d8, d9, [sp, #96]\n"
                         "    ldp x27, x28, [sp, #80]\n    ldp x25, x26, [sp, #64]\n"
                         "    ldp x23, x24, [sp, #48]\n    ldp x21, x22, [sp, #32]\n"
                         "    ldp x19, x20, [sp, #16]\n    ldp x29, x30, [sp], #160\n    ret\n");
        return o;
    }

    // The SME matrix kernel, emitted once per module that calls it: a function
    // of its own because smstart zeroes every Z register (so d8-d15 are saved).
    // Text identical to the reference's xtArm64SmeGemmKernel, which carries the
    // full contract. private:docs/Design/simd-sme-plan.md.
    // The `_fast` kernel (`:goal(speed)`) leaves out the NaN check of C.
    String* smeGemmKernel(bool f64, bool check)
    {
        // The checked entry is `:goal(accuracy)`'s, ISO with nothing fused
        // (#844): SME's outer product and AMX's fma32 fuse, so it is the
        // unfused NEON kernel, on every Mac. As the reference.
        if (check)
            {
            u8* nm = f64 ? "f64" : "f32";
            return String.withFormat("\n// matrix kernel (%s): ISO, the unfused NEON kernel\n    .p2align 2\n___xt_sme_gemm_%s:\n    b ___xt_neon_gemm_%s\n",
                                     nm, nm, nm);
            }
        u8* T = f64 ? "d" : "s";          // element suffix
        u8* LD = f64 ? "ld1d" : "ld1w";
        u8* ST = f64 ? "st1d" : "st1w";
        u8* CNT = f64 ? "cntd" : "cntw";
        i32 sh = f64 ? (i32)3 : (i32)2;                     // log2 element bytes
        u8* L = f64 ? (check ? "Lsme64_" : "Lsme64f_") : (check ? "Lsme32_" : "Lsme32f_");
        String* o = smeGemmEntry(f64 ? (check ? "f64" : "f64_fast") : (check ? "f32" : "f32_fast"), L, true);
        o.append(smeGemmBounds(L, sh));
        // The panel of A for each block of rows is transposed once into a scratch
        // buffer (K rows of 2 vectors), so the inner loop reads A's columns with
        // plain loads: reading them back out of ZA between outer products costs
        // far more on M4. No buffer when K == 0 (nothing is read); none at all,
        // and back to the loop, if malloc fails.
        o.append(String.withFormat("%sgo:\n    mov x28, #0\n    cbz x24, %sgo2\n    rdsvl x0, #2\n    mul x0, x0, x24\n    bl _malloc\n    cbz x0, %sret\n    mov x28, x0\n", L, L, L));
        o.append(String.withFormat("%sgo2:\n    smstart\n    %s x9\n", L, CNT));
        o.append(String.withFormat("%smm:\n    rdsvl x17, #2\n    mov x10, #0\n", L));
        // Blocks of C two tiles tall and two wide: za0 takes rows i0.. and
        // columns j0.., za1 rows i0+vl.., za2 and za3 the same rows at columns
        // j0+vl... Per k, two columns of A and two pieces of B's row make four
        // outer products from four loads, on four independent accumulators.
        // Per element the k order is the loop's, so the result is unchanged.
        // za2 / za3 stage the transpose of A first. As the reference.
        o.append(String.withFormat("%si:\n    whilelt p0.%s, x10, x22\n    add x8, x10, x9\n    whilelt p3.%s, x8, x22\n    mov x12, #0\n", L, T, T));
        // transpose this block's rows of A into the buffer, vl columns at a time:
        // rows into za2 / za3 horizontally, out again as columns
        o.append(String.withFormat("%st:\n    cmp x12, x24\n    b.hs %std\n    whilelt p2.%s, x12, x24\n    zero {za2.%s, za3.%s}\n", L, L, T, T, T));
        o.appendCString("    sub x14, x22, x10\n    cmp x14, x9\n    csel x14, x14, x9, lo\n");
        o.append(String.withFormat("    madd x15, x10, x25, x12\n    add x15, x19, x15, lsl #%d\n    mov w13, #0\n", sh));
        o.append(String.withFormat("%sa:\n    %s {za2h.%s[w13, 0]}, p2/z, [x15]\n", L, LD, T));
        o.append(String.withFormat("    add x15, x15, x25, lsl #%d\n    add w13, w13, #1\n    cmp x13, x14\n    b.lo %sa\n", sh, L));
        o.append(String.withFormat("    add x8, x10, x9\n    cmp x8, x22\n    b.hs %stc0\n", L));
        o.appendCString("    sub x14, x22, x8\n    cmp x14, x9\n    csel x14, x14, x9, lo\n");
        o.append(String.withFormat("    madd x15, x8, x25, x12\n    add x15, x19, x15, lsl #%d\n    mov w13, #0\n", sh));
        o.append(String.withFormat("%sa2:\n    %s {za3h.%s[w13, 0]}, p2/z, [x15]\n", L, LD, T));
        o.append(String.withFormat("    add x15, x15, x25, lsl #%d\n    add w13, w13, #1\n    cmp x13, x14\n    b.lo %sa2\n", sh, L));
        o.append(String.withFormat("%stc0:\n    sub x14, x24, x12\n    cmp x14, x9\n    csel x14, x14, x9, lo\n    madd x15, x12, x17, x28\n    mov w13, #0\n", L));
        o.append(String.withFormat("%stc:\n    %s {za2v.%s[w13, 0]}, p0, [x15]\n    %s {za3v.%s[w13, 0]}, p3, [x15, x9, lsl #%d]\n", L, ST, T, ST, T, sh));
        o.append(String.withFormat("    add x15, x15, x17\n    add w13, w13, #1\n    cmp x13, x14\n    b.lo %stc\n", L));
        o.append(String.withFormat("    add x12, x12, x9\n    b %st\n", L));
        // j0 loop: K outer-product pairs from the buffer and B
        o.append(String.withFormat("%std:\n    mov x11, #0\n%sj:\n    whilelt p1.%s, x11, x23\n    add x8, x11, x9\n    whilelt p4.%s, x8, x23\n", L, L, T, T));
        o.append(String.withFormat("    zero {za0.%s, za1.%s, za2.%s, za3.%s}\n", T, T, T, T));
        o.append(String.withFormat("    cbz x24, %sst\n    mov x15, x28\n    add x16, x20, x11, lsl #%d\n    mov x12, #0\n", L, sh));
        o.append(String.withFormat("%skk:\n    %s {z0.%s}, p0/z, [x15]\n    %s {z2.%s}, p3/z, [x15, x9, lsl #%d]\n    %s {z1.%s}, p1/z, [x16]\n",
                         L, LD, T, LD, T, sh, LD, T));
        o.append(String.withFormat("    %s {z3.%s}, p4/z, [x16, x9, lsl #%d]\n", LD, T, sh));
        o.append(String.withFormat("    fmopa za0.%s, p0/m, p1/m, z0.%s, z1.%s\n    fmopa za1.%s, p3/m, p1/m, z2.%s, z1.%s\n", T, T, T, T, T, T));
        o.append(String.withFormat("    fmopa za2.%s, p0/m, p4/m, z0.%s, z3.%s\n    fmopa za3.%s, p3/m, p4/m, z2.%s, z3.%s\n", T, T, T, T, T, T));
        o.append(String.withFormat("    add x15, x15, x17\n    add x16, x16, x26, lsl #%d\n    add x12, x12, #1\n    cmp x12, x24\n    b.lo %skk\n", sh, L));
        // store the four tiles' rows to C
        o.append(String.withFormat("%sst:\n    sub x14, x22, x10\n    cmp x14, x9\n    csel x14, x14, x9, lo\n", L));
        o.append(String.withFormat("    madd x15, x10, x27, x11\n    add x15, x21, x15, lsl #%d\n    mov w13, #0\n", sh));
        o.append(String.withFormat("%ss:\n    %s {za0h.%s[w13, 0]}, p1, [x15]\n", L, ST, T));
        o.append(String.withFormat("    %s {za2h.%s[w13, 0]}, p4, [x15, x9, lsl #%d]\n", ST, T, sh));
        o.append(String.withFormat("    add x15, x15, x27, lsl #%d\n    add w13, w13, #1\n    cmp x13, x14\n    b.lo %ss\n", sh, L));
        o.append(String.withFormat("    add x8, x10, x9\n    cmp x8, x22\n    b.hs %sjn\n", L));
        o.appendCString("    sub x14, x22, x8\n    cmp x14, x9\n    csel x14, x14, x9, lo\n");
        o.append(String.withFormat("    madd x15, x8, x27, x11\n    add x15, x21, x15, lsl #%d\n    mov w13, #0\n", sh));
        o.append(String.withFormat("%ss2:\n    %s {za1h.%s[w13, 0]}, p1, [x15]\n", L, ST, T));
        o.append(String.withFormat("    %s {za3h.%s[w13, 0]}, p4, [x15, x9, lsl #%d]\n", ST, T, sh));
        o.append(String.withFormat("    add x15, x15, x27, lsl #%d\n    add w13, w13, #1\n    cmp x13, x14\n    b.lo %ss2\n", sh, L));
        o.append(String.withFormat("%sjn:\n    add x11, x11, x9, lsl #1\n    cmp x11, x23\n    b.lo %sj\n", L, L));
        o.append(String.withFormat("    add x10, x10, x9, lsl #1\n    cmp x10, x22\n    b.lo %si\n", L));
        // A NaN in C: hand back to the loop, which writes all of C again (FMOPA
        // returns the default NaN where the loop keeps an input NaN's payload).
        // A NaN in A or B always reaches C, so checking C covers them. The
        // unsigned maximum of the elements' bits, sign cleared, against
        // infinity's, compared once; no predicate or flag work in the loop.
        // As the reference.
        u8* mask = f64 ? "#0x7fffffffffffffff" : "#0x7fffffff";
        u8* inf = f64 ? "#0x7ff0000000000000" : "#0x7f800000";
        if (check) {
        o.append(String.withFormat("    cbz x24, %sok\n    ptrue p5.%s\n    mov z4.%s, #0\n    mov z5.%s, %s\n", L, T, T, T, inf));
        o.append(String.withFormat("    udiv x16, x23, x9\n    mul x16, x16, x9\n    whilelt p6.%s, x16, x23\n    mov x10, #0\n", T));
        o.append(String.withFormat("%sncr:\n    mul x15, x10, x27\n    add x15, x21, x15, lsl #%d\n    mov x12, #0\n    cmp x12, x16\n    b.hs %snct\n", L, sh, L));
        o.append(String.withFormat("%sncc:\n    %s {z0.%s}, p5/z, [x15, x12, lsl #%d]\n    and z0.%s, z0.%s, %s\n", L, LD, T, sh, T, T, mask));
        o.append(String.withFormat("    umax z4.%s, p5/m, z4.%s, z0.%s\n", T, T, T));
        o.append(String.withFormat("    add x12, x12, x9\n    cmp x12, x16\n    b.lo %sncc\n", L));
        o.append(String.withFormat("%snct:\n    %s {z0.%s}, p6/z, [x15, x12, lsl #%d]\n    and z0.%s, z0.%s, %s\n", L, LD, T, sh, T, T, mask));
        o.append(String.withFormat("    umax z4.%s, p6/m, z4.%s, z0.%s\n", T, T, T));
        o.append(String.withFormat("    add x10, x10, #1\n    cmp x10, x22\n    b.lo %sncr\n", L));
        o.append(String.withFormat("    cmphi p3.%s, p5/z, z4.%s, z5.%s\n    ptest p5, p3.b\n    b.ne %snan\n", T, T, T, L));
        }
        o.append(smeGemmExit(L, "nan"));
        // No SME (M1-M3): the NEON kernel computes it instead, with the same
        // arguments, once this frame is gone.
        o.append(String.withFormat("%sneon:\n    mov x0, x19\n    mov x1, x20\n    mov x2, x21\n    orr x3, x22, x23, lsl #32\n"
                                   "    mov w4, w24\n    mov w5, w25\n    mov w6, w26\n    mov w7, w27\n", L));
        o.appendCString("    ldp d14, d15, [sp, #144]\n    ldp d12, d13, [sp, #128]\n"
                         "    ldp d10, d11, [sp, #112]\n    ldp d8, d9, [sp, #96]\n"
                         "    ldp x27, x28, [sp, #80]\n    ldp x25, x26, [sp, #64]\n"
                         "    ldp x23, x24, [sp, #48]\n    ldp x21, x22, [sp, #32]\n"
                         "    ldp x19, x20, [sp, #16]\n    ldp x29, x30, [sp], #160\n");
        o.append(String.withFormat("    b ___xt_neon_gemm_%s\n", f64 ? (check ? "f64" : "f64_fast") : (check ? "f32" : "f32_fast")));
        // AMX (M1-M3): likewise.
            {
            o.append(String.withFormat("%samx:\n    mov x0, x19\n    mov x1, x20\n    mov x2, x21\n    orr x3, x22, x23, lsl #32\n"
                                       "    mov w4, w24\n    mov w5, w25\n    mov w6, w26\n    mov w7, w27\n", L));
            o.appendCString("    ldp d14, d15, [sp, #144]\n    ldp d12, d13, [sp, #128]\n"
                             "    ldp d10, d11, [sp, #112]\n    ldp d8, d9, [sp, #96]\n"
                             "    ldp x27, x28, [sp, #80]\n    ldp x25, x26, [sp, #64]\n"
                             "    ldp x23, x24, [sp, #48]\n    ldp x21, x22, [sp, #32]\n"
                             "    ldp x19, x20, [sp, #16]\n    ldp x29, x30, [sp], #160\n");
            o.append(String.withFormat("    b ___xt_amx_gemm_%s\n", f64 ? (check ? "f64" : "f64_fast") : (check ? "f32" : "f32_fast")));
            }
        return o;
    }

    // The AMX matrix kernels (#799): Apple's matrix coprocessor on M1-M3. The
    // SME and NEON kernels' contract: the same arguments, checks and return,
    // and C's elements the loops' bit for bit (AMX's fma32 and fma64 are
    // fused, keep denormals and sign zeros by IEEE; private:docs/Design/
    // amx-feasibility.md). The part of C in blocks (32x32 f32, 16x16 f64) is
    // AMX's: per row block A is packed transposed (K x 128 bytes), then per
    // column block Z is cleared from a zero row in the frame, and per k one
    // pair load of B's row piece and one of A's packed column feed four fmas
    // (a 16x16 f32 or 8x8 f64 tile each). The strips past the blocks go to the
    // NEON kernel with their sub-matrices, the same chain per element. A NaN
    // in C hands back to the loop (`check`). The instructions are emitted as
    // words, the operand in x17. Text identical to the reference's
    // xtArm64AmxGemmKernel.
    String* amxGemmKernel(bool f64, bool check)
    {
        u8* L = f64 ? (check ? "Lamx64_" : "Lamx64f_") : (check ? "Lamx32_" : "Lamx32f_");
        u8* name = f64 ? (check ? "f64" : "f64_fast") : (check ? "f32" : "f32_fast");
        i32 sh = f64 ? (i32)3 : (i32)2;       // log2 element bytes
        u32 bs = f64 ? (u32)16 : (u32)32;     // the block's rows and columns
        u32 th = f64 ? (u32)8 : (u32)16;      // a tile's
        u8* mask = f64 ? "#0xfffffffffffffff0" : "#0xffffffffffffffe0";
        u8* fma = f64 ? ".word 0x00201151" : ".word 0x00201191";
        u8* er = f64 ? "d0" : "s0";
        String* o = new String();
        o.append(String.withFormat("\n// AMX matrix kernel (%s)\n    .p2align 2\n", name));
        o.append(String.withFormat("___xt_amx_gemm_%s:\n", name));
        // frame: fp/lr, x19-x28, d8-d15, a 64-byte zero row at 176, and the
        // blocked rows and columns at 240/248
        o.appendCString("    stp x29, x30, [sp, #-256]!\n    mov x29, sp\n"
                         "    stp x19, x20, [sp, #16]\n    stp x21, x22, [sp, #32]\n"
                         "    stp x23, x24, [sp, #48]\n    stp x25, x26, [sp, #64]\n"
                         "    stp x27, x28, [sp, #80]\n    stp d8, d9, [sp, #96]\n"
                         "    stp d10, d11, [sp, #112]\n    stp d12, d13, [sp, #128]\n"
                         "    stp d14, d15, [sp, #144]\n");
        o.appendCString("    mov x19, x0\n    mov x20, x1\n    mov x21, x2\n"
                         "    mov w22, w3\n    lsr x23, x3, #32\n    mov w24, w4\n"
                         "    mov w25, w5\n    mov w26, w6\n    mov w27, w7\n    mov w0, #0\n");
        o.append(smeGemmBounds(L, sh));
        // No block, or nothing to read: the NEON kernel does it all.
        o.append(String.withFormat("%sgo:\n    and x9, x22, %s\n    and x10, x23, %s\n", L, mask, mask));
        o.append(String.withFormat("    cbz x24, %sall\n    cbz x9, %sall\n    cbz x10, %sall\n", L, L, L));
        o.appendCString("    stp x9, x10, [sp, #240]\n");
        o.append(String.withFormat("    lsl x0, x24, #7\n    bl _malloc\n    cbz x0, %sall\n    mov x28, x0\n", L));
        o.appendCString("    stp xzr, xzr, [sp, #176]\n    stp xzr, xzr, [sp, #192]\n"
                         "    stp xzr, xzr, [sp, #208]\n    stp xzr, xzr, [sp, #224]\n");
        // x13 lda, x14 ldb, x7 ldc in bytes; x9 the blocked rows, x10 i0; x3-x6 the tiles' fma operands
        o.append(String.withFormat("    ldp x9, x6, [sp, #240]\n    lsl x13, x25, #%d\n    lsl x14, x26, #%d\n    lsl x7, x27, #%d\n", sh, sh, sh));
        o.appendCString("    movz x4, #0x11, lsl #16\n    movz x5, #0x40\n    movk x5, #0x20, lsl #16\n"
                         "    movz x3, #0x40\n    movk x3, #0x31, lsl #16\n");
        o.appendCString("    nop\n    nop\n    nop\n    .word 0x00201220\n    mov x10, #0\n");
        o.append(String.withFormat("%si:\n    cmp x10, x9\n    b.hs %sin\n", L, L));
        // pack A's block rows from i0, per k their values one after another
        o.append(String.withFormat("    madd x0, x10, x13, x19\n    mov x16, x28\n    mov x12, #0\n%spk:\n    add x15, x0, x12, lsl #%d\n    mov x11, #0\n", L, sh));
        o.append(String.withFormat("%spr:\n    ldr %s, [x15]\n    add x15, x15, x13\n    str %s, [x16], #%d\n    add x11, x11, #1\n    cmp x11, #%d\n    b.lo %spr\n",
                                   L, er, er, (i32)1 << sh, (i32)bs, L));
        o.append(String.withFormat("    add x12, x12, #1\n    cmp x12, x24\n    b.lo %spk\n    mov x11, #0\n", L));
        o.append(String.withFormat("%sj:\n    ldr x6, [sp, #248]\n    cmp x11, x6\n    b.hs %sjn\n", L, L));
        // Z from zero rows (an fma skipping Z would make a -0 product -0)
        o.append(String.withFormat("    add x16, sp, #176\n    mov x8, #0\n%sz:\n    orr x17, x16, x8, lsl #56\n    .word 0x00201091\n    add x8, x8, #1\n    cmp x8, #64\n    b.lo %sz\n", L, L));
        o.append(String.withFormat("    add x15, x20, x11, lsl #%d\n    mov x16, x28\n    mov x12, #0\n%sk:\n", sh, L));
        o.appendCString("    orr x17, x15, #0x4000000000000000\n    .word 0x00201011\n"
                         "    orr x17, x16, #0x4000000000000000\n    .word 0x00201031\n");
        o.append(String.withFormat("    mov x17, xzr\n    %s\n    mov x17, x4\n    %s\n"
                                   "    mov x17, x5\n    %s\n    mov x17, x3\n    %s\n", fma, fma, fma, fma));
        o.appendCString("    add x15, x15, x14\n    add x16, x16, #128\n    add x12, x12, #1\n    cmp x12, x24\n");
        o.append(String.withFormat("    b.lo %sk\n", L));
        // C's block rows: row r of tile (r / th, xa) is Z row
        // 2 * (r / th) + xa + (64 / th) * (r % th)
        o.append(String.withFormat("    madd x16, x10, x7, x21\n    add x16, x16, x11, lsl #%d\n", sh));
        for (u32 r = (u32)0; r < bs; r = r + (u32)1)
            {
            u32 z0 = (r / th) * (u32)2 + ((u32)64 / th) * (r % th);
            o.append(String.withFormat("    mov x8, #%d\n    orr x17, x16, x8, lsl #56\n    .word 0x002010B1\n", (i32)z0));
            o.append(String.withFormat("    add x2, x16, #64\n    mov x8, #%d\n    orr x17, x2, x8, lsl #56\n    .word 0x002010B1\n", (i32)(z0 + (u32)1)));
            if (r + (u32)1 < bs)
                o.appendCString("    add x16, x16, x7\n");
            }
        o.append(String.withFormat("    add x11, x11, #%d\n    b %sj\n%sjn:\n    add x10, x10, #%d\n    b %si\n", (i32)bs, L, L, (i32)bs, L));
        o.append(String.withFormat("%sin:\n    nop\n    nop\n    nop\n    .word 0x00201221\n    mov x0, x28\n    bl _free\n    mov w28, #1\n", L));
        // the strips past the blocks, by the NEON kernel: right (the blocked
        // rows, columns from the blocked ones), then below (the rows from the
        // blocked ones, every column)
        u8* nk = name;
        o.append(String.withFormat("    ldp x9, x10, [sp, #240]\n    cmp x10, x23\n    b.hs %sr2\n", L));
        o.append(String.withFormat("    mov x0, x19\n    add x1, x20, x10, lsl #%d\n    add x2, x21, x10, lsl #%d\n", sh, sh));
        o.appendCString("    sub x3, x23, x10\n    orr x3, x9, x3, lsl #32\n"
                         "    mov w4, w24\n    mov w5, w25\n    mov w6, w26\n    mov w7, w27\n");
        o.append(String.withFormat("    bl ___xt_neon_gemm_%s\n    cmp w0, #0\n    csel w28, wzr, w28, eq\n", nk));
        o.append(String.withFormat("%sr2:\n    ldp x9, x10, [sp, #240]\n    cmp x9, x22\n    b.hs %sscan\n", L, L));
        o.append(String.withFormat("    madd x0, x9, x25, xzr\n    add x0, x19, x0, lsl #%d\n    mov x1, x20\n"
                                   "    madd x2, x9, x27, xzr\n    add x2, x21, x2, lsl #%d\n", sh, sh));
        o.appendCString("    sub x3, x22, x9\n    orr x3, x3, x23, lsl #32\n"
                         "    mov w4, w24\n    mov w5, w25\n    mov w6, w26\n    mov w7, w27\n");
        o.append(String.withFormat("    bl ___xt_neon_gemm_%s\n    cmp w0, #0\n    csel w28, wzr, w28, eq\n", nk));
        // A NaN in AMX's part of C: back to the loop.
        o.append(String.withFormat("%sscan:\n", L));
        if (check)
            {
            o.append(String.withFormat("    cbz w28, %sout\n    ldp x9, x10, [sp, #240]\n    lsl x7, x27, #%d\n    %s\n    mov x2, #0\n",
                                       L, sh, f64 ? "movz x8, #0x7ff0, lsl #48" : "movz w8, #0x7f80, lsl #16"));
            if (f64)
                o.append(String.withFormat("%sncr:\n    madd x15, x2, x7, x21\n    mov x3, #0\n%sncc:\n    ldr x5, [x15, x3, lsl #3]\n    and x5, x5, #0x7fffffffffffffff\n    cmp x5, x8\n    b.hi %snan\n", L, L, L));
            else
                o.append(String.withFormat("%sncr:\n    madd x15, x2, x7, x21\n    mov x3, #0\n%sncc:\n    ldr w5, [x15, x3, lsl #2]\n    and w5, w5, #0x7fffffff\n    cmp w5, w8\n    b.hi %snan\n", L, L, L));
            o.append(String.withFormat("    add x3, x3, #1\n    cmp x3, x10\n    b.lo %sncc\n    add x2, x2, #1\n    cmp x2, x9\n    b.lo %sncr\n    b %sout\n", L, L, L));
            o.append(String.withFormat("%snan:\n    mov w28, #0\n", L));
            }
        o.append(String.withFormat("%sout:\n    mov w0, w28\n    b %sret\n%sdone:\n    mov w0, #1\n%sret:\n", L, L, L, L));
        o.appendCString("    ldp d14, d15, [sp, #144]\n    ldp d12, d13, [sp, #128]\n"
                         "    ldp d10, d11, [sp, #112]\n    ldp d8, d9, [sp, #96]\n"
                         "    ldp x27, x28, [sp, #80]\n    ldp x25, x26, [sp, #64]\n"
                         "    ldp x23, x24, [sp, #48]\n    ldp x21, x22, [sp, #32]\n"
                         "    ldp x19, x20, [sp, #16]\n    ldp x29, x30, [sp], #256\n    ret\n");
        // No block: the NEON kernel takes the call, with this frame gone.
        o.append(String.withFormat("%sall:\n    mov x0, x19\n    mov x1, x20\n    mov x2, x21\n    orr x3, x22, x23, lsl #32\n"
                                   "    mov w4, w24\n    mov w5, w25\n    mov w6, w26\n    mov w7, w27\n", L));
        o.appendCString("    ldp d14, d15, [sp, #144]\n    ldp d12, d13, [sp, #128]\n"
                         "    ldp d10, d11, [sp, #112]\n    ldp d8, d9, [sp, #96]\n"
                         "    ldp x27, x28, [sp, #80]\n    ldp x25, x26, [sp, #64]\n"
                         "    ldp x23, x24, [sp, #48]\n    ldp x21, x22, [sp, #32]\n"
                         "    ldp x19, x20, [sp, #16]\n    ldp x29, x30, [sp], #256\n");
        o.append(String.withFormat("    b ___xt_neon_gemm_%s\n", nk));
        return o;
    }

    // The matrix kernel a Mac uses, chosen once (#799): 1 SME, 2 AMX, 3 NEON,
    // cached in ___xt_mm_choice. SME where the CPU has it; otherwise AMX if
    // its self-test agrees with the NEON kernel, else NEON. XC_MATMUL_KERNEL
    // (sme, amx or neon, by its first letter) forces one; a kernel the
    // machine lacks falls back to the best it has, with a note on stderr.
    // AMX is never tried on a CPU with SME, so forcing it there cannot fault.
    // `notes` false: the same choice, said by another object. Text identical
    // to the reference's xtArm64MatMulSelect.
    String* mmSelect(bool notes)
    {
        u8* L = "Lmms_";
        String* o = new String();
        o.appendCString("\n// matrix kernel selection\n    .p2align 2\n___xt_mm_select:\n");
        o.appendCString("    adrp x8, ___xt_mm_choice@PAGE\n    ldrb w0, [x8, ___xt_mm_choice@PAGEOFF]\n");
        o.append(String.withFormat("    cbz w0, %sgo\n    ret\n%sgo:\n", L, L));
        o.appendCString("    stp x29, x30, [sp, #-32]!\n    mov x29, sp\n    stp x19, x20, [sp, #16]\n");
        o.appendCString("    adrp x8, ___xt_sme_state@PAGE\n    ldrb w9, [x8, ___xt_sme_state@PAGEOFF]\n");
        o.append(String.withFormat("    cbnz w9, %ssk\n", L));
        o.append(smeProbe("sme"));
        o.append(String.withFormat("%ssk:\n    cmp w9, #1\n    cset w19, eq\n", L));
        o.appendCString("    adrp x0, ___xt_mm_env@PAGE\n    add x0, x0, ___xt_mm_env@PAGEOFF\n    bl _getenv\n    mov w20, #0\n");
        o.append(String.withFormat("    cbz x0, %sch\n    ldrb w20, [x0]\n%sch:\n", L, L));
        o.append(String.withFormat("    cmp w20, #0x6e\n    b.eq %sneon\n    cmp w20, #0x73\n    b.ne %sa\n    cbnz w19, %ssme\n", L, L, L));
        if (notes) o.append(mmNote("s"));
        o.append(String.withFormat("    b %stry\n%sa:\n    cmp w20, #0x61\n    b.ne %sdef\n    cbz w19, %stry\n", L, L, L, L));
        if (notes) o.append(mmNote("a"));
        o.append(String.withFormat("    b %ssme\n%sdef:\n    cbnz w19, %ssme\n%stry:\n    bl ___xt_amx_selftest\n    cbnz w0, %samx\n", L, L, L, L, L));
        o.append(String.withFormat("    cmp w20, #0x61\n    b.ne %sneon\n", L));
        if (notes) o.append(mmNote("t"));
        o.append(String.withFormat("    b %sneon\n%ssme:\n    mov w0, #1\n    b %sst\n%samx:\n    mov w0, #2\n    b %sst\n%sneon:\n    mov w0, #3\n%sst:\n", L, L, L, L, L, L, L));
        o.appendCString("    adrp x8, ___xt_mm_choice@PAGE\n    strb w0, [x8, ___xt_mm_choice@PAGEOFF]\n"
                         "    ldp x19, x20, [sp, #16]\n    ldp x29, x30, [sp], #32\n    ret\n");
        return o;
    }

    // The selection's notes on stderr: s (SME asked for, none), a (AMX asked
    // for on a CPU with SME), t (AMX asked for, its self-test failed).
    String* mmNote(u8* which)
    {
        String* msg = String.withCString(mmNoteText(which));
        return String.withFormat("    mov x0, #2\n    adrp x1, ___xt_mm_note_%s@PAGE\n    add x1, x1, ___xt_mm_note_%s@PAGEOFF\n    mov x2, #%d\n    bl _write\n",
                                 which, which, (i32)msg.byteLength());
    }

    u8* mmNoteText(u8* which)
    {
        if (which[0] == (u8)'s')
            return "xc: XC_MATMUL_KERNEL=sme, but this machine has no SME; using the best kernel it has\n";
        if (which[0] == (u8)'a')
            return "xc: XC_MATMUL_KERNEL=amx, but this machine has SME, and AMX is used only without it; using SME\n";
        return "xc: XC_MATMUL_KERNEL=amx, but the AMX self-test failed; using NEON\n";
    }

    // AMX's self-test: one 32x32x8 f32 product of the table ___xt_amx_ta/tb
    // and one 16x16x8 f64 product of ___xt_amx_ta64/tb64 (each with a
    // fused-versus-unfused pair and denormals) by the AMX and by the NEON
    // kernels, word for word the same, or AMX is not used. Text identical to
    // the reference's xtArm64AmxSelftest.
    String* amxSelftest(void)
    {
        u8* L = "Lamxt_";
        String* o = new String();
        o.appendCString("\n// AMX self-test\n    .p2align 2\n___xt_amx_selftest:\n");
        o.appendCString("    stp x29, x30, [sp, #-32]!\n    mov x29, sp\n    stp x19, x20, [sp, #16]\n    sub sp, sp, #8192\n");
        o.appendCString("    adrp x0, ___xt_amx_ta@PAGE\n    add x0, x0, ___xt_amx_ta@PAGEOFF\n"
                         "    adrp x1, ___xt_amx_tb@PAGE\n    add x1, x1, ___xt_amx_tb@PAGEOFF\n"
                         "    mov x2, sp\n    mov x3, #32\n    orr x3, x3, x3, lsl #32\n"
                         "    mov w4, #8\n    mov w5, #8\n    mov w6, #32\n    mov w7, #32\n"
                         "    bl ___xt_amx_gemm_f32_fast\n    mov w19, w0\n");
        o.appendCString("    adrp x0, ___xt_amx_ta@PAGE\n    add x0, x0, ___xt_amx_ta@PAGEOFF\n"
                         "    adrp x1, ___xt_amx_tb@PAGE\n    add x1, x1, ___xt_amx_tb@PAGEOFF\n"
                         "    add x2, sp, #4096\n    mov x3, #32\n    orr x3, x3, x3, lsl #32\n"
                         "    mov w4, #8\n    mov w5, #8\n    mov w6, #32\n    mov w7, #32\n"
                         "    bl ___xt_neon_gemm_f32_fast\n    and w19, w19, w0\n");
        o.append(String.withFormat("    mov x8, #0\n    add x9, sp, #4096\n%scmp:\n    ldr w10, [sp, x8, lsl #2]\n    ldr w11, [x9, x8, lsl #2]\n", L));
        o.append(String.withFormat("    cmp w10, w11\n    csel w19, wzr, w19, ne\n    add x8, x8, #1\n    cmp x8, #1024\n    b.lo %scmp\n", L));
        // f64: one 16x16x8 product of ___xt_amx_ta64/tb64 likewise
        o.appendCString("    adrp x0, ___xt_amx_ta64@PAGE\n    add x0, x0, ___xt_amx_ta64@PAGEOFF\n"
                         "    adrp x1, ___xt_amx_tb64@PAGE\n    add x1, x1, ___xt_amx_tb64@PAGEOFF\n"
                         "    mov x2, sp\n    mov x3, #16\n    orr x3, x3, x3, lsl #32\n"
                         "    mov w4, #8\n    mov w5, #8\n    mov w6, #16\n    mov w7, #16\n"
                         "    bl ___xt_amx_gemm_f64_fast\n    and w19, w19, w0\n");
        o.appendCString("    adrp x0, ___xt_amx_ta64@PAGE\n    add x0, x0, ___xt_amx_ta64@PAGEOFF\n"
                         "    adrp x1, ___xt_amx_tb64@PAGE\n    add x1, x1, ___xt_amx_tb64@PAGEOFF\n"
                         "    add x2, sp, #4096\n    mov x3, #16\n    orr x3, x3, x3, lsl #32\n"
                         "    mov w4, #8\n    mov w5, #8\n    mov w6, #16\n    mov w7, #16\n"
                         "    bl ___xt_neon_gemm_f64_fast\n    and w19, w19, w0\n");
        o.append(String.withFormat("    mov x8, #0\n    add x9, sp, #4096\n%sc64:\n    ldr x10, [sp, x8, lsl #3]\n    ldr x11, [x9, x8, lsl #3]\n", L));
        o.append(String.withFormat("    cmp x10, x11\n    csel w19, wzr, w19, ne\n    add x8, x8, #1\n    cmp x8, #256\n    b.lo %sc64\n", L));
        o.appendCString("    mov w0, w19\n    add sp, sp, #8192\n    ldp x19, x20, [sp, #16]\n    ldp x29, x30, [sp], #32\n    ret\n");
        return o;
    }

    // The test's inputs, A 32x8 and B 8x32 as words: per row of A, -(1 + 2^-11),
    // 1 + 2^-12, a denormal, -0, then values near 1; per row of B, 1, 1 + 2^-12,
    // values near 0.5, a denormal, then values near 0.25.
    u32 amxTestA(u32 i, u32 k)
    {
        if (k == (u32)0) return (u32)$BF801000;
        if (k == (u32)1) return (u32)$3F800800;
        if (k == (u32)2) return (u32)$00000123 + i;
        if (k == (u32)3) return (u32)$80000000;
        return (u32)$3F800000 + (i * (u32)7 + k * (u32)13) * (u32)$1000;
    }

    // The f64 test's inputs, A 16x8 and B 8x16, each double's high (`hi`) or
    // low word: per row of A, -(1 + 2^-26), 1 + 2^-27, a denormal, -0, then
    // values near 1; per row of B, 1, 1 + 2^-27, values near 0.5, a denormal,
    // then values near 0.25.
    u32 amxTestA64(u32 i, u32 k, bool hi)
    {
        if (k == (u32)0) return hi ? (u32)$BFF00000 : (u32)$04000000;
        if (k == (u32)1) return hi ? (u32)$3FF00000 : (u32)$02000000;
        if (k == (u32)2) return hi ? (u32)0 : (u32)$00000123 + i;
        if (k == (u32)3) return hi ? (u32)$80000000 : (u32)0;
        return hi ? (u32)$3FF00000 + (i * (u32)7 + k * (u32)13) * (u32)$100 : (u32)0;
    }

    u32 amxTestB64(u32 k, u32 j, bool hi)
    {
        if (k == (u32)0) return hi ? (u32)$3FF00000 : (u32)0;
        if (k == (u32)1) return hi ? (u32)$3FF00000 : (u32)$02000000;
        if (k == (u32)2) return hi ? (u32)$3FE00000 + j * (u32)$100 : (u32)0;
        if (k == (u32)3) return hi ? (u32)0 : (u32)$00000400 + j;
        return hi ? (u32)$3FD00000 + (j * (u32)5 + k * (u32)11) * (u32)$200 : (u32)0;
    }

    u32 amxTestB(u32 k, u32 j)
    {
        if (k == (u32)0) return (u32)$3F800000;
        if (k == (u32)1) return (u32)$3F800800;
        if (k == (u32)2) return (u32)$3F000000 + j * (u32)$800;
        if (k == (u32)3) return (u32)$00000400 + j;
        return (u32)$3E800000 + (j * (u32)5 + k * (u32)11) * (u32)$2000;
    }

    // The selection's data: the choice, the variable's name, the notes and the
    // self-test's inputs.
    String* mmData(void)
    {
        String* o = String.withCString("___xt_mm_choice:\n    .byte 0x00\n___xt_mm_env:\n");
        String* env = String.withCString("XC_MATMUL_KERNEL");
        for (u32 i = (u32)0; i <= env.byteLength(); i = i + (u32)1)
            o.append(String.withFormat("    .byte 0x%02X\n", i < env.byteLength() ? (u32)env.byteAt(i) : (u32)0));
        u8* notes[3] = {"s", "a", "t"};
        for (u32 n = (u32)0; n < (u32)3; n = n + (u32)1)
            {
            String* t = String.withCString(mmNoteText(notes[n]));
            o.append(String.withFormat("___xt_mm_note_%s:\n", notes[n]));
            for (u32 i = (u32)0; i < t.byteLength(); i = i + (u32)1)
                o.append(String.withFormat("    .byte 0x%02X\n", (u32)t.byteAt(i)));
            }
        o.appendCString("    .p2align 2\n___xt_amx_ta:\n");
        for (u32 i = (u32)0; i < (u32)32; i = i + (u32)1)
            for (u32 k = (u32)0; k < (u32)8; k = k + (u32)1)
                o.append(String.withFormat("    .long 0x%08X\n", amxTestA(i, k)));
        o.appendCString("___xt_amx_tb:\n");
        for (u32 k = (u32)0; k < (u32)8; k = k + (u32)1)
            for (u32 j = (u32)0; j < (u32)32; j = j + (u32)1)
                o.append(String.withFormat("    .long 0x%08X\n", amxTestB(k, j)));
        o.appendCString("    .p2align 3\n___xt_amx_ta64:\n");
        for (u32 i = (u32)0; i < (u32)16; i = i + (u32)1)
            for (u32 k = (u32)0; k < (u32)8; k = k + (u32)1)
                o.append(String.withFormat("    .long 0x%08X\n    .long 0x%08X\n", amxTestA64(i, k, false), amxTestA64(i, k, true)));
        o.appendCString("___xt_amx_tb64:\n");
        for (u32 k = (u32)0; k < (u32)8; k = k + (u32)1)
            for (u32 j = (u32)0; j < (u32)16; j = j + (u32)1)
                o.append(String.withFormat("    .long 0x%08X\n    .long 0x%08X\n", amxTestB64(k, j, false), amxTestB64(k, j, true)));
        return o;
    }

    // The tile sizes of the matrix kernel a program uses, for a blocking
    // driver (T4a; private:docs/Design/neon-matmul.md): w0 0 for f32, 1 for
    // f64; x0 back is MR | NR << 16 | rows << 32 | columns << 48, the kernel's
    // register block and the tile it prefers. `select`: an arm64 Mac, where
    // the selection picks SME, AMX or NEON; otherwise NEON's. Text identical
    // to the reference's xtArm64MatMulTiles.
    String* mmTiles(bool select)
    {
        u8* L = "Lmmt_";
        String* o = new String();
        o.appendCString("\n// matrix kernel tiles\n    .p2align 2\n___xt_mm_tiles:\n");
        if (select)
            {
            o.appendCString("    stp x29, x30, [sp, #-32]!\n    mov x29, sp\n    str x19, [sp, #16]\n    mov w19, w0\n    bl ___xt_mm_select\n");
            // SME: 32 x 32 (f32), 16 x 16 (f64)
            o.append(String.withFormat("    cmp w0, #1\n    b.ne %sns\n    cbnz w19, %ss64\n", L, L));
            o.append(String.withFormat("    movz x0, #32\n    movk x0, #32, lsl #16\n    movk x0, #32, lsl #32\n    movk x0, #64, lsl #48\n    b %sout\n", L));
            o.append(String.withFormat("%ss64:\n    movz x0, #16\n    movk x0, #16, lsl #16\n    movk x0, #32, lsl #32\n    movk x0, #64, lsl #48\n    b %sout\n", L, L));
            // AMX: 32 x 32 (f32), 16 x 16 (f64)
            o.append(String.withFormat("%sns:\n    cmp w0, #2\n    b.ne %sneon\n    cbnz w19, %ss64\n", L, L, L));
            o.append(String.withFormat("    movz x0, #32\n    movk x0, #32, lsl #16\n    movk x0, #32, lsl #32\n    movk x0, #64, lsl #48\n    b %sout\n", L));
            o.append(String.withFormat("%sneon:\n    mov w0, w19\n", L));
            }
        // NEON: 8 x 8 (f32), 8 x 4 (f64)
        o.append(String.withFormat("    cbnz w0, %sn64\n    movz x0, #8\n    movk x0, #8, lsl #16\n    movk x0, #32, lsl #32\n    movk x0, #64, lsl #48\n    b %sout\n", L, L));
        o.append(String.withFormat("%sn64:\n    movz x0, #8\n    movk x0, #4, lsl #16\n    movk x0, #32, lsl #32\n    movk x0, #64, lsl #48\n%sout:\n", L, L));
        if (select)
            o.appendCString("    ldr x19, [sp, #16]\n    ldp x29, x30, [sp], #32\n");
        o.appendCString("    ret\n");
        return o;
    }

    // The NEON matrix kernel (arm64 without SME: M1-M3 Macs, arm64 Linux, the
    // Pi 5). The SME kernel's contract: the same arguments, checks and return,
    // and C's elements the loops' bit for bit, each one fused with k in order
    // from +0.0 (the nest fuses on every arm64 row, #569). K is taken 256 at
    // a time: per k-block the panels of 8 column blocks (8 floats or 4
    // doubles each) are packed once and read by blocks of C 8 rows tall in
    // v16-v31, C read back between k-blocks; the last columns of those rows go
    // an element at a time with scalar fmadd; the rows left over are updated
    // in place per k, in the same order. A NaN in C hands back to the loop (`check`), which keeps an input
    // NaN's payload as written. Text identical to the reference's
    // xtArm64NeonGemmKernel. private:docs/Design/neon-matmul.md.
    String* neonGemmKernel(bool f64, bool check)
    {
        u8* S = f64 ? "d" : "s";              // scalar register
        u8* V = f64 ? "2d" : "4s";            // vector arrangement
        i32 sh = f64 ? (i32)3 : (i32)2;       // log2 element bytes
        i32 cols = f64 ? (i32)4 : (i32)8;     // columns per block
        u8* L = f64 ? (check ? "Lneon64_" : "Lneon64f_") : (check ? "Lneon32_" : "Lneon32f_");
        u8* name = f64 ? (check ? "f64" : "f64_fast") : (check ? "f32" : "f32_fast");
        String* o = new String();
        o.append(String.withFormat("\n// NEON matrix kernel (%s)\n    .p2align 2\n", name));
        o.append(String.withFormat("___xt_neon_gemm_%s:\n", name));
        o.appendCString("    stp x29, x30, [sp, #-176]!\n    mov x29, sp\n"
                         "    stp x19, x20, [sp, #16]\n    stp x21, x22, [sp, #32]\n"
                         "    stp x23, x24, [sp, #48]\n    stp x25, x26, [sp, #64]\n"
                         "    stp x27, x28, [sp, #80]\n    stp d8, d9, [sp, #96]\n"
                         "    stp d10, d11, [sp, #112]\n    stp d12, d13, [sp, #128]\n"
                         "    stp d14, d15, [sp, #144]\n");
        o.appendCString("    mov x19, x0\n    mov x20, x1\n    mov x21, x2\n"
                         "    mov w22, w3\n    lsr x23, x3, #32\n    mov w24, w4\n"
                         "    mov w25, w5\n    mov w26, w6\n    mov w27, w7\n    mov w0, #0\n");
        o.append(smeGemmBounds(L, sh));
        // strides in bytes; M rounded down to the 8-row blocks, N to the columns'
        o.append(String.withFormat("%sgo:\n    lsl x27, x27, #%d\n    mov x28, #0\n", L, sh));
        // K is taken 256 at a time. For each k-block, the panels of a group of
        // 8 column blocks (256 rows of 32 bytes each, 64 KB) are packed once and
        // read by every 8-row block, whose rows of A over the k-block stay in
        // L1. C starts from +0.0 on the first k-block and is read back on the
        // later ones: a stored partial sum is exact, so each element still
        // sees its k in order. (Nothing to read, or no 8-row block: no panel.
        // No allocation: the loop runs.)
        o.append(String.withFormat("    cbz x24, %sgo2\n    cmp x22, #8\n    b.lo %sgo2\n    movz x0, #1, lsl #16\n    bl _malloc\n    cbz x0, %sbail\n    mov x28, x0\n", L, L, L));
        o.append(String.withFormat("%sgo2:\n    lsl x13, x25, #%d\n    lsl x14, x26, #%d\n    and x17, x22, #0xfffffffffffffff8\n", L, sh, sh));
        o.append(String.withFormat("    and x9, x23, #%s\n    cbz x17, %sir\n    stp x22, x23, [sp, #160]\n    mov x25, #0\n", f64 ? "0xfffffffffffffffc" : "0xfffffffffffffff8", L));
        // x25: the k-block's start; x26: its length, min(K - x25, 256)
        o.append(String.withFormat("%skb:\n    sub x26, x24, x25\n    mov x8, #256\n    cmp x26, x8\n    csel x26, x26, x8, lo\n    mov x11, #0\n", L));
        // x11: the group's first column; x22: past its last, min(x11 + 8 blocks,
        // x9). x0-x7 hold A's rows in the loop below, so M and N sit in the
        // frame's spare pair meanwhile and x22, x23 serve as the group's end and
        // column.
        o.append(String.withFormat("%sjg:\n    cmp x11, x9\n    b.hs %skn\n    add x22, x11, #%d\n    cmp x22, x9\n    csel x22, x22, x9, lo\n", L, L, cols * (i32)8));
        o.append(String.withFormat("    mov x15, x28\n    mov x23, x11\n%spj:\n    cmp x23, x22\n    b.hs %sp8\n", L, L));
        o.append(String.withFormat("    madd x16, x25, x14, x20\n    add x16, x16, x23, lsl #%d\n    mov x12, #0\n    cbz x26, %spn\n", sh, L));
        o.append(String.withFormat("%spk:\n    ldp q0, q1, [x16]\n    add x16, x16, x14\n    stp q0, q1, [x15], #32\n", L));
        o.append(String.withFormat("    add x12, x12, #1\n    cmp x12, x26\n    b.lo %spk\n", L));
        o.append(String.withFormat("%spn:\n    add x23, x23, #%d\n    b %spj\n", L, cols, L));
        // x10: the 8-row block
        o.append(String.withFormat("%sp8:\n    mov x10, #0\n%si8:\n    cmp x10, x17\n    b.hs %sjn\n", L, L, L));
        // x0-x7: the block's eight rows of A from the k-block's start
        o.append(String.withFormat("    madd x0, x10, x13, x19\n    add x0, x0, x25, lsl #%d\n", sh));
        for (u32 r = (u32)1; r < (u32)8; r = r + (u32)1)
            o.append(String.withFormat("    add x%d, x%d, x13\n", (i32)r, (i32)(r - (u32)1)));
        // x23: the column block; x15: C's block; x16: its panel, the panels
        // being packed one after another and read in order
        o.append(String.withFormat("    mov x23, x11\n    mov x16, x28\n%spb:\n    cmp x23, x22\n    b.hs %snb\n", L, L));
        o.append(String.withFormat("    madd x15, x10, x27, x21\n    add x15, x15, x23, lsl #%d\n    cbnz x25, %sld\n", sh, L));
        for (u32 v = (u32)16; v < (u32)32; v = v + (u32)1)
            o.append(String.withFormat("    eor v%d.16b, v%d.16b, v%d.16b\n", (i32)v, (i32)v, (i32)v));
        o.append(String.withFormat("    b %sk0\n%sld:\n    mov x8, x15\n", L, L));
        for (u32 r = (u32)0; r < (u32)8; r = r + (u32)1)
            {
            o.append(String.withFormat("    ldp q%d, q%d, [x8]\n", (i32)((u32)16 + r * (u32)2), (i32)((u32)17 + r * (u32)2)));
            if (r < (u32)7)
                o.appendCString("    add x8, x8, x27\n");
            }
        o.append(String.withFormat("%sk0:\n    mov x12, #0\n    cbz x26, %sst\n", L, L));
        o.append(String.withFormat("%sk:\n    ldp q0, q1, [x16], #32\n", L));
        for (u32 r = (u32)0; r < (u32)8; r = r + (u32)1)
            o.append(String.withFormat("    ldr %s%d, [x%d, x12, lsl #%d]\n", S, (i32)((u32)8 + r), (i32)r, sh));
        // Fused under speed; under accuracy (`check`) the product is rounded
        // before the add, as the loop's fmul then fadd (#844), the temporaries
        // v2-v7 taken in turn.
        for (u32 r = (u32)0; r < (u32)8; r = r + (u32)1)
            {
            i32 a0 = (i32)((u32)16 + r * (u32)2);
            i32 av = (i32)((u32)8 + r);
            if (!check)
                {
                o.append(String.withFormat("    fmla v%d.%s, v0.%s, v%d.%s[0]\n", a0, V, V, av, S));
                o.append(String.withFormat("    fmla v%d.%s, v1.%s, v%d.%s[0]\n", a0 + (i32)1, V, V, av, S));
                }
            else
                {
                i32 t0 = (i32)2 + (i32)((r % (u32)3) * (u32)2);
                o.append(String.withFormat("    fmul v%d.%s, v0.%s, v%d.%s[0]\n    fmul v%d.%s, v1.%s, v%d.%s[0]\n",
                                           t0, V, V, av, S, t0 + (i32)1, V, V, av, S));
                o.append(String.withFormat("    fadd v%d.%s, v%d.%s, v%d.%s\n    fadd v%d.%s, v%d.%s, v%d.%s\n",
                                           a0, V, a0, V, t0, V, a0 + (i32)1, V, a0 + (i32)1, V, t0 + (i32)1, V));
                }
            }
        o.append(String.withFormat("    add x12, x12, #1\n    cmp x12, x26\n    b.lo %sk\n%sst:\n", L, L));
        for (u32 r = (u32)0; r < (u32)8; r = r + (u32)1)
            {
            o.append(String.withFormat("    stp q%d, q%d, [x15]\n", (i32)((u32)16 + r * (u32)2), (i32)((u32)17 + r * (u32)2)));
            if (r < (u32)7)
                o.appendCString("    add x15, x15, x27\n");
            }
        o.append(String.withFormat("    add x23, x23, #%d\n    b %spb\n", cols, L));
        o.append(String.withFormat("%snb:\n    add x10, x10, #8\n    b %si8\n", L, L));
        o.append(String.withFormat("%sjn:\n    mov x11, x22\n    b %sjg\n", L, L));
        o.append(String.withFormat("%skn:\n    add x25, x25, #256\n    cmp x25, x24\n    b.lo %skb\n    ldp x22, x23, [sp, #160]\n", L, L));
        // the columns past the last block, for the 8-row blocks' rows, an
        // element at a time
        o.append(String.withFormat("%sjr:\n    mov x3, x9\n%sjc:\n    cmp x3, x23\n    b.hs %sir\n    mov x2, #0\n", L, L, L));
        o.append(String.withFormat("%sjrr:\n    bl %sel\n    add x2, x2, #1\n    cmp x2, x17\n    b.lo %sjrr\n", L, L, L));
        o.append(String.withFormat("    add x3, x3, #1\n    b %sjc\n", L));
        // The rows past the last 8-row block, every column: C's row from
        // +0.0, then per k in order C[i][j] = fma(A[i][k], B[k][j], C[i][j]),
        // B's row read as it lies.
        o.append(String.withFormat("%sir:\n    mov x10, x17\n%sirr:\n    cmp x10, x22\n    b.hs %sfin\n", L, L, L));
        o.append(String.withFormat("    madd x15, x10, x27, x21\n    mov x6, #0\n%siz:\n    str %s, [x15, x6, lsl #%d]\n", L, f64 ? "xzr" : "wzr", sh));
        o.append(String.withFormat("    add x6, x6, #1\n    cmp x6, x23\n    b.lo %siz\n", L));
        o.append(String.withFormat("    madd x0, x10, x13, x19\n    mov x16, x20\n    mov x12, #0\n    cbz x24, %sirn\n", L));
        o.append(String.withFormat("%sik:\n    ldr %s8, [x0, x12, lsl #%d]\n    mov x4, x16\n    mov x5, x15\n    mov x6, #0\n    cbz x9, %sit\n", L, S, sh, L));
        o.append(String.withFormat("%siv:\n    ldp q0, q1, [x4], #32\n    ldp q2, q3, [x5]\n", L));
        if (!check)
            o.append(String.withFormat("    fmla v2.%s, v0.%s, v8.%s[0]\n    fmla v3.%s, v1.%s, v8.%s[0]\n", V, V, S, V, V, S));
        else
            o.append(String.withFormat("    fmul v4.%s, v0.%s, v8.%s[0]\n    fmul v5.%s, v1.%s, v8.%s[0]\n"
                                       "    fadd v2.%s, v2.%s, v4.%s\n    fadd v3.%s, v3.%s, v5.%s\n", V, V, S, V, V, S, V, V, V, V, V, V));
        o.append(String.withFormat("    stp q2, q3, [x5], #32\n    add x6, x6, #%d\n    cmp x6, x9\n    b.lo %siv\n", cols, L));
        o.append(String.withFormat("%sit:\n    cmp x6, x23\n    b.hs %sin\n    ldr %s1, [x16, x6, lsl #%d]\n    ldr %s2, [x15, x6, lsl #%d]\n", L, L, S, sh, S, sh));
        if (!check)
            o.append(String.withFormat("    fmadd %s2, %s8, %s1, %s2\n", S, S, S, S));
        else
            o.append(String.withFormat("    fmul %s3, %s8, %s1\n    fadd %s2, %s2, %s3\n", S, S, S, S, S, S));
        o.append(String.withFormat("    str %s2, [x15, x6, lsl #%d]\n    add x6, x6, #1\n    b %sit\n", S, sh, L));
        o.append(String.withFormat("%sin:\n    add x16, x16, x14\n    add x12, x12, #1\n    cmp x12, x24\n    b.lo %sik\n", L, L));
        o.append(String.withFormat("%sirn:\n    add x10, x10, #1\n    b %sirr\n", L, L));
        // A NaN in C: back to the loop. The elements' bits, sign cleared,
        // above infinity's.
        o.append(String.withFormat("%sfin:\n", L));
        if (check)
            {
            o.append(String.withFormat("    cbz x24, %sok\n", L));
            o.appendCString(f64 ? "    movz x7, #0x7ff0, lsl #48\n" : "    movz w7, #0x7f80, lsl #16\n");
            o.append(String.withFormat("    mov x2, #0\n%sncr:\n    madd x15, x2, x27, x21\n    mov x3, #0\n", L));
            if (f64)
                o.append(String.withFormat("%sncc:\n    ldr x5, [x15, x3, lsl #3]\n    and x5, x5, #0x7fffffffffffffff\n    cmp x5, x7\n    b.hi %sbail\n", L, L));
            else
                o.append(String.withFormat("%sncc:\n    ldr w5, [x15, x3, lsl #2]\n    and w5, w5, #0x7fffffff\n    cmp w5, w7\n    b.hi %sbail\n", L, L));
            o.append(String.withFormat("    add x3, x3, #1\n    cmp x3, x23\n    b.lo %sncc\n    add x2, x2, #1\n    cmp x2, x22\n    b.lo %sncr\n", L, L));
            }
        // the panel freed, then 1 (computed) or 0 (the loop runs)
        o.append(String.withFormat("%sok:\n    mov w22, #1\n    b %sfree\n%sbail:\n    mov w22, #0\n", L, L, L));
        o.append(String.withFormat("%sfree:\n    cbz x28, %sfreed\n    mov x0, x28\n    bl _free\n", L, L));
        o.append(String.withFormat("%sfreed:\n    mov w0, w22\n    b %sret\n", L, L));
        o.append(String.withFormat("%sdone:\n    mov w0, #1\n%sret:\n", L, L));
        o.appendCString("    ldp d14, d15, [sp, #144]\n    ldp d12, d13, [sp, #128]\n"
                         "    ldp d10, d11, [sp, #112]\n    ldp d8, d9, [sp, #96]\n"
                         "    ldp x27, x28, [sp, #80]\n    ldp x25, x26, [sp, #64]\n"
                         "    ldp x23, x24, [sp, #48]\n    ldp x21, x22, [sp, #32]\n"
                         "    ldp x19, x20, [sp, #16]\n    ldp x29, x30, [sp], #176\n    ret\n");
        // One element, C[x2][x3]: the k loop's fused chain from +0.0.
        o.append(String.withFormat("%sel:\n    madd x4, x2, x13, x19\n    add x5, x20, x3, lsl #%d\n    fmov %s0, %s\n    mov x6, #0\n    cbz x24, %selst\n",
                                   L, sh, S, f64 ? "xzr" : "wzr", L));
        o.append(String.withFormat("%selk:\n    ldr %s1, [x4, x6, lsl #%d]\n    ldr %s2, [x5]\n    add x5, x5, x14\n", L, S, sh, S));
        if (!check)
            o.append(String.withFormat("    fmadd %s0, %s1, %s2, %s0\n", S, S, S, S));
        else
            o.append(String.withFormat("    fmul %s3, %s1, %s2\n    fadd %s0, %s0, %s3\n", S, S, S, S, S, S));
        o.append(String.withFormat("    add x6, x6, #1\n    cmp x6, x24\n    b.lo %selk\n", L));
        o.append(String.withFormat("%selst:\n    madd x7, x2, x27, x21\n    str %s0, [x7, x3, lsl #%d]\n    ret\n", L, S, sh));
        return o;
    }

    // The skinny product's kernels (#927): ParSkinny's outputs for m <= 8
    // rows of x and a row-contiguous weight of f32, bf16 or f16 (`t` 0, 1,
    // 2), widened in the registers. x0 points to eight words: x, w at the
    // first output's row, c at the first output of row 0, m, the outputs n,
    // k, the weight's row stride in bytes and c's row stride in bytes (c's
    // outputs contiguous). Each output is the k-ordered chain from +0.0, a
    // multiply and an add each rounded, x the multiply's first operand and
    // the sum the add's: the scalar loop's results, bit for bit. m 1 or 2:
    // x row-major (m x k); 16 outputs a pass as the lanes of four vectors,
    // a 4 x 4 block of the weight's rows transposed in the registers. m 3 to
    // 8: x k-major (k x mp, mp 4 for m <= 4 else 8, the padding zero); the
    // lanes are x's rows, one vector of sums (two for m > 4) per output, 8
    // outputs a pass (4 for m > 4), the weight's element taken by lane. The
    // result is the outputs done (a multiple of the pass); the rest are the
    // caller's.
    i32 skGp(u32 i)
    {
        if (i == (u32)0)
            return (i32)4;
        if (i == (u32)1)
            return (i32)9;
        if (i < (u32)4)
            return (i32)(i + (u32)9);
        if (i < (u32)7)
            return (i32)(i + (u32)11);
        if (i < (u32)17)
            return (i32)(i + (u32)12);
        return (i32)30;
    }

    // The weight's element widened: bf16 by a shift, f16 converted (exact).
    void skWiden(String* o, u32 t, i32 d, i32 s, bool hi)
    {
        if (t == (u32)1)
            o.append(String.withFormat("    shll%s v%d.4s, v%d.%s, #16\n", hi ? "2" : "", d, s, hi ? "8h" : "4h"));
        else
            o.append(String.withFormat("    fcvtl%s v%d.4s, v%d.%s\n", hi ? "2" : "", d, s, hi ? "8h" : "4h"));
    }

    void skParams(String* o)
    {
        o.appendCString("    ldp x1, x2, [x0]\n    ldr x3, [x0, #16]\n    ldp x5, x6, [x0, #32]\n    ldp x7, x8, [x0, #48]\n    mov x10, #0\n");
    }

    // One rows step at k (tail: the one element in lane 0's register).
    void skRowsMath(String* o, u32 t, u32 m, u32 k, bool tail)
    {
        for (u32 i = (u32)0; i < m; i++)
            o.append(String.withFormat("    ldr s%d, [x%d], #4\n    dup v%d.4s, v%d.s[0]\n", (i32)((u32)28 + i), skGp((u32)16 + i), (i32)((u32)28 + i), (i32)((u32)28 + i)));
        for (u32 g = (u32)0; g < (u32)4; g++)
        {
            i32 src = (i32)((u32)4 * g + (tail ? (u32)0 : k % (u32)4));
            i32 wf = src;
            if (t != (u32)0)
            {
                wf = (i32)((u32)28 + m);
                skWiden(o, t, wf, src, !tail && k >= (u32)4);
            }
            for (u32 i = (u32)0; i < m; i++)
            {
                i32 a = (i32)((u32)16 + i * (u32)4 + g);
                i32 pr = (i32)((u32)29 + m);
                o.append(String.withFormat("    fmul v%d.4s, v%d.4s, v%d.4s\n    fadd v%d.4s, v%d.4s, v%d.4s\n",
                                           pr, (i32)((u32)28 + i), wf, a, a, pr));
            }
        }
    }

    void skRows(String* o, u32 t, u32 m, u8* L, u8* name)
    {
        u32 ks = t == (u32)0 ? (u32)4 : (u32)8;
        u8* a = t == (u32)0 ? "4s" : "8h";
        u8* b = t == (u32)0 ? "2d" : "4s";
        skParams(o);
        o.append(String.withFormat("    lsl x13, x6, #2\n%sb:\n    sub x0, x5, x10\n    cmp x0, #16\n    b.lo %sd\n", L, L));
        o.append(String.withFormat("    madd x%d, x10, x7, x2\n", skGp((u32)0)));
        for (u32 r = (u32)1; r < (u32)16; r++)
            o.append(String.withFormat("    add x%d, x%d, x7\n", skGp(r), skGp(r - (u32)1)));
        o.append(String.withFormat("    mov x%d, x1\n", skGp((u32)16)));
        if (m > (u32)1)
            o.append(String.withFormat("    add x%d, x%d, x13\n", skGp((u32)17), skGp((u32)16)));
        for (u32 v = (u32)0; v < m * (u32)4; v++)
            o.append(String.withFormat("    eor v%d.16b, v%d.16b, v%d.16b\n", (i32)((u32)16 + v), (i32)((u32)16 + v), (i32)((u32)16 + v)));
        o.append(String.withFormat("    mov x14, x6\n%sk:\n    cmp x14, #%d\n    b.lo %st\n", L, (i32)ks, L));
        for (u32 r = (u32)0; r < (u32)16; r++)
            o.append(String.withFormat("    ldr q%d, [x%d], #16\n", (i32)r, skGp(r)));
        for (u32 g = (u32)0; g < (u32)4; g++)
        {
            i32 r0 = (i32)((u32)4 * g);
            o.append(String.withFormat("    trn1 v24.%s, v%d.%s, v%d.%s\n    trn2 v25.%s, v%d.%s, v%d.%s\n", a, r0, a, r0 + (i32)1, a, a, r0, a, r0 + (i32)1, a));
            o.append(String.withFormat("    trn1 v26.%s, v%d.%s, v%d.%s\n    trn2 v27.%s, v%d.%s, v%d.%s\n", a, r0 + (i32)2, a, r0 + (i32)3, a, a, r0 + (i32)2, a, r0 + (i32)3, a));
            o.append(String.withFormat("    trn1 v%d.%s, v24.%s, v26.%s\n    trn1 v%d.%s, v25.%s, v27.%s\n", r0, b, b, b, r0 + (i32)1, b, b, b));
            o.append(String.withFormat("    trn2 v%d.%s, v24.%s, v26.%s\n    trn2 v%d.%s, v25.%s, v27.%s\n", r0 + (i32)2, b, b, b, r0 + (i32)3, b, b, b));
        }
        for (u32 k = (u32)0; k < ks; k++)
            skRowsMath(o, t, m, k, false);
        o.append(String.withFormat("    sub x14, x14, #%d\n    b %sk\n%st:\n    cbz x14, %ss\n", (i32)ks, L, L, L));
        // the tail's element of each row, the four rows of a group zipped
        // into lanes 0-3 of its first register
        for (u32 g = (u32)0; g < (u32)4; g++)
        {
            i32 r0 = (i32)((u32)4 * g);
            for (u32 r = (u32)0; r < (u32)4; r++)
                o.append(String.withFormat("    ldr %s%d, [x%d], #%d\n", t == (u32)0 ? "s" : "h", r0 + (i32)r,
                                           skGp((u32)4 * g + r), t == (u32)0 ? (i32)4 : (i32)2));
            o.append(String.withFormat("    zip1 v24.%s, v%d.%s, v%d.%s\n    zip1 v25.%s, v%d.%s, v%d.%s\n", a, r0, a, r0 + (i32)1, a, a, r0 + (i32)2, a, r0 + (i32)3, a));
            o.append(String.withFormat("    zip1 v%d.%s, v24.%s, v25.%s\n", r0, b, b, b));
        }
        skRowsMath(o, t, m, (u32)0, true);
        o.append(String.withFormat("    sub x14, x14, #1\n    b %st\n%ss:\n    add x0, x3, x10, lsl #2\n", L, L));
        for (u32 i = (u32)0; i < m; i++)
        {
            for (u32 g = (u32)0; g < (u32)4; g++)
                o.append(String.withFormat("    str q%d, [x0, #%d]\n", (i32)((u32)16 + i * (u32)4 + g), (i32)((u32)16 * g)));
            if (i + (u32)1 < m)
                o.appendCString("    add x0, x0, x8\n");
        }
        o.append(String.withFormat("    add x10, x10, #16\n    b %sb\n%sd:\n    mov x0, x10\n    b Lnsk%s_ret\n", L, L, name));
    }

    // One lanes step: x's vectors for k in v24-v31 (kv the first), the
    // weights' elements in v0-v7 lane e.
    void skLanesMath(String* o, u32 bo, u32 av, u32 kv, u32 e)
    {
        for (u32 j = (u32)0; j < bo; j++)
            for (u32 a = (u32)0; a < av; a++)
            {
                i32 s = (i32)((u32)16 + j * av + a);
                o.append(String.withFormat("    fmul v8.4s, v%d.4s, v%d.s[%d]\n    fadd v%d.4s, v%d.4s, v8.4s\n",
                                           (i32)((u32)24 + kv * av + a), (i32)j, (i32)e, s, s));
            }
    }

    void skLanes(String* o, u32 t, u32 m, u8* L, u8* name)
    {
        u32 av = m <= (u32)4 ? (u32)1 : (u32)2;
        u32 bo = av == (u32)1 ? (u32)8 : (u32)4;
        i32 xp = skGp(bo);
        skParams(o);
        o.append(String.withFormat("%sb:\n    sub x0, x5, x10\n    cmp x0, #%d\n    b.lo %sd\n", L, (i32)bo, L));
        o.append(String.withFormat("    madd x%d, x10, x7, x2\n", skGp((u32)0)));
        for (u32 j = (u32)1; j < bo; j++)
            o.append(String.withFormat("    add x%d, x%d, x7\n", skGp(j), skGp(j - (u32)1)));
        o.append(String.withFormat("    mov x%d, x1\n", xp));
        for (u32 v = (u32)0; v < bo * av; v++)
            o.append(String.withFormat("    eor v%d.16b, v%d.16b, v%d.16b\n", (i32)((u32)16 + v), (i32)((u32)16 + v), (i32)((u32)16 + v)));
        o.append(String.withFormat("    mov x14, x6\n%sk:\n    cmp x14, #4\n    b.lo %st\n", L, L));
        for (u32 k = (u32)0; k < (u32)4; k++)
        {
            if (av == (u32)1)
                o.append(String.withFormat("    ldr q%d, [x%d], #16\n", (i32)((u32)24 + k), xp));
            else
                o.append(String.withFormat("    ldp q%d, q%d, [x%d], #32\n", (i32)((u32)24 + k * (u32)2), (i32)((u32)25 + k * (u32)2), xp));
        }
        for (u32 j = (u32)0; j < bo; j++)
            o.append(String.withFormat("    ldr %s%d, [x%d], #%d\n", t == (u32)0 ? "q" : "d", (i32)j, skGp(j), t == (u32)0 ? (i32)16 : (i32)8));
        if (t != (u32)0)
            for (u32 j = (u32)0; j < bo; j++)
                skWiden(o, t, (i32)j, (i32)j, false);
        for (u32 k = (u32)0; k < (u32)4; k++)
            skLanesMath(o, bo, av, k, k);
        o.append(String.withFormat("    sub x14, x14, #4\n    b %sk\n%st:\n    cbz x14, %ss\n", L, L, L));
        if (av == (u32)1)
            o.append(String.withFormat("    ldr q24, [x%d], #16\n", xp));
        else
            o.append(String.withFormat("    ldp q24, q25, [x%d], #32\n", xp));
        for (u32 j = (u32)0; j < bo; j++)
        {
            if (t == (u32)0)
                o.append(String.withFormat("    ldr s%d, [x%d], #4\n", (i32)j, skGp(j)));
            else
            {
                o.append(String.withFormat("    ldr h%d, [x%d], #2\n", (i32)j, skGp(j)));
                skWiden(o, t, (i32)j, (i32)j, false);
            }
        }
        skLanesMath(o, bo, av, (u32)0, (u32)0);
        o.append(String.withFormat("    sub x14, x14, #1\n    b %st\n%ss:\n    add x0, x3, x10, lsl #2\n", L, L));
        // back to rows: each 4 x 4 block of sums (4 outputs by 4 rows)
        // transposed, row i of output group q in v(4q + i) (v(i) for m > 4)
        for (u32 q = (u32)0; q < bo / (u32)4; q++)
            for (u32 a = (u32)0; a < av; a++)
            {
                i32 s0 = (i32)((u32)16 + (u32)4 * q * av + a);
                i32 sv = (i32)av;
                i32 d = (i32)(av == (u32)1 ? (u32)4 * q : (u32)4 * a);
                o.append(String.withFormat("    trn1 v24.4s, v%d.4s, v%d.4s\n    trn2 v25.4s, v%d.4s, v%d.4s\n", s0, s0 + sv, s0, s0 + sv));
                o.append(String.withFormat("    trn1 v26.4s, v%d.4s, v%d.4s\n    trn2 v27.4s, v%d.4s, v%d.4s\n", s0 + (i32)2 * sv, s0 + (i32)3 * sv, s0 + (i32)2 * sv, s0 + (i32)3 * sv));
                o.append(String.withFormat("    trn1 v%d.2d, v24.2d, v26.2d\n    trn1 v%d.2d, v25.2d, v27.2d\n", d, d + (i32)1));
                o.append(String.withFormat("    trn2 v%d.2d, v24.2d, v26.2d\n    trn2 v%d.2d, v25.2d, v27.2d\n", d + (i32)2, d + (i32)3));
            }
        for (u32 i = (u32)0; i < m; i++)
        {
            for (u32 q = (u32)0; q < bo / (u32)4; q++)
                o.append(String.withFormat("    str q%d, [x0, #%d]\n", (i32)(av == (u32)1 ? (u32)4 * q + i : i), (i32)((u32)16 * q)));
            if (i + (u32)1 < m)
                o.appendCString("    add x0, x0, x8\n");
        }
        o.append(String.withFormat("    add x10, x10, #%d\n    b %sb\n%sd:\n    mov x0, x10\n    b Lnsk%s_ret\n", (i32)bo, L, L, name));
    }

    String* neonSkinnyKernel(u32 t)
    {
        u8* name = t == (u32)0 ? "f32" : (t == (u32)1 ? "bf16" : "f16");
        String* o = new String();
        o.append(String.withFormat("\n// NEON skinny kernel (%s)\n    .p2align 2\n___xt_neon_skinny_%s:\n", name, name));
        o.appendCString("    stp x29, x30, [sp, #-160]!\n    mov x29, sp\n"
                         "    stp x19, x20, [sp, #16]\n    stp x21, x22, [sp, #32]\n"
                         "    stp x23, x24, [sp, #48]\n    stp x25, x26, [sp, #64]\n"
                         "    stp x27, x28, [sp, #80]\n    stp d8, d9, [sp, #96]\n"
                         "    stp d10, d11, [sp, #112]\n    stp d12, d13, [sp, #128]\n"
                         "    stp d14, d15, [sp, #144]\n    ldr x9, [x0, #24]\n");
        for (u32 m = (u32)1; m <= (u32)8; m++)
            o.append(String.withFormat("    cmp x9, #%d\n    b.eq Lnsk%s_m%d\n", (i32)m, name, (i32)m));
        o.append(String.withFormat("    mov x0, #0\n    b Lnsk%s_ret\n", name));
        for (u32 m = (u32)1; m <= (u32)8; m++)
        {
            String* ls = String.withFormat("Lnsk%s_%d", name, (i32)m);
            u8* L = ls.cString();
            o.append(String.withFormat("    .p2align 4\nLnsk%s_m%d:\n", name, (i32)m));
            if (m <= (u32)2)
                skRows(o, t, m, L, name);
            else
                skLanes(o, t, m, L, name);
        }
        o.append(String.withFormat("Lnsk%s_ret:\n", name));
        o.appendCString("    ldp x19, x20, [sp, #16]\n    ldp x21, x22, [sp, #32]\n"
                         "    ldp x23, x24, [sp, #48]\n    ldp x25, x26, [sp, #64]\n"
                         "    ldp x27, x28, [sp, #80]\n    ldp d8, d9, [sp, #96]\n"
                         "    ldp d10, d11, [sp, #112]\n    ldp d12, d13, [sp, #128]\n"
                         "    ldp d14, d15, [sp, #144]\n    ldp x29, x30, [sp], #160\n    ret\n");
        return o;
    }

    // The skinny product's kernel for a column-contiguous f32 weight
    // (#927): w[k][j] at w + k * (the row stride in bytes, the args' seventh
    // word) + j, the same eight words as neonSkinnyKernel's otherwise; x
    // row-major for m <= 2, else k-major (k x mp). The lanes are outputs:
    // for each k in order a run of outputs (32 for m <= 2, 16 to m 6, else
    // 8) is loaded and multiplied by x's element broadcast, x the multiply's
    // first operand and the sum the add's. k goes in blocks of 8 rows, each
    // block over every run, the sums kept in c between blocks: each of the
    // block's rows is then read straight along (W's rows lie far apart, and
    // a run down all of k touches a page a row, past what the prefetchers
    // follow). The result
    // is the outputs done (a multiple of the run); the rest are the caller's.
    void skCols(String* o, u32 m, u8* L)
    {
        u32 vv = m <= (u32)2 ? (u32)8 : (m <= (u32)6 ? (u32)4 : (u32)2);
        i32 wb = (i32)(m * vv);
        i32 bc = wb + (i32)vv;
        i32 pr = bc + (i32)1;
        i32 vx = pr + (i32)1;
        i32 run = (i32)(vv * (u32)4);
        skParams(o);
        // k in blocks of 8 rows (x15 the block's first k, x16 its rows), every
        // run of the outputs a block, the sums kept in c between blocks
        o.append(String.withFormat("    mov x15, #0\n%skb:\n    sub x16, x6, x15\n    cmp x16, #8\n    b.ls %skc\n    mov x16, #8\n%skc:\n    mov x10, #0\n", L, L, L));
        o.append(String.withFormat("%sb:\n    sub x0, x5, x10\n    cmp x0, #%d\n    b.lo %sbe\n    madd x11, x15, x7, x2\n    add x11, x11, x10, lsl #2\n", L, run, L));
        if (m <= (u32)2)
            o.appendCString("    add x12, x1, x15, lsl #2\n");
        else
            o.append(String.withFormat("    add x12, x1, x15, lsl #%d\n", m <= (u32)4 ? (i32)4 : (i32)5));
        if (m == (u32)2)
            o.appendCString("    add x13, x12, x6, lsl #2\n");
        o.append(String.withFormat("    add x0, x3, x10, lsl #2\n    cbnz x15, %sl\n", L));
        for (u32 v = (u32)0; v < m * vv; v++)
            o.append(String.withFormat("    eor v%d.16b, v%d.16b, v%d.16b\n", (i32)v, (i32)v, (i32)v));
        o.append(String.withFormat("    b %sz\n%sl:\n", L, L));
        for (u32 i = (u32)0; i < m; i++)
        {
            for (u32 v = (u32)0; v < vv; v++)
                o.append(String.withFormat("    ldr q%d, [x0, #%d]\n", (i32)(i * vv + v), (i32)((u32)16 * v)));
            if (i + (u32)1 < m)
                o.appendCString("    add x0, x0, x8\n");
        }
        o.append(String.withFormat("%sz:\n    mov x14, x16\n%sk:\n    cbz x14, %ss\n", L, L, L));
        for (u32 v = (u32)0; v < vv; v++)
        {
            if (v == (u32)0)
                o.append(String.withFormat("    ldr q%d, [x11]\n", wb));
            else
                o.append(String.withFormat("    ldr q%d, [x11, #%d]\n", wb + (i32)v, (i32)((u32)16 * v)));
        }
        o.appendCString("    add x11, x11, x7\n");
        if (m > (u32)4)
            o.append(String.withFormat("    ldp q%d, q%d, [x12], #32\n", vx, vx + (i32)1));
        else if (m > (u32)2)
            o.append(String.withFormat("    ldr q%d, [x12], #16\n", vx));
        for (u32 i = (u32)0; i < m; i++)
        {
            if (m <= (u32)2)
                o.append(String.withFormat("    ldr s%d, [x%d], #4\n    dup v%d.4s, v%d.s[0]\n", bc, i == (u32)0 ? (i32)12 : (i32)13, bc, bc));
            else
                o.append(String.withFormat("    dup v%d.4s, v%d.s[%d]\n", bc, vx + (i32)(i / (u32)4), (i32)(i % (u32)4)));
            for (u32 v = (u32)0; v < vv; v++)
            {
                i32 a = (i32)(i * vv + v);
                o.append(String.withFormat("    fmul v%d.4s, v%d.4s, v%d.4s\n    fadd v%d.4s, v%d.4s, v%d.4s\n", pr, bc, wb + (i32)v, a, a, pr));
            }
        }
        o.append(String.withFormat("    sub x14, x14, #1\n    b %sk\n%ss:\n    add x0, x3, x10, lsl #2\n", L, L));
        for (u32 i = (u32)0; i < m; i++)
        {
            for (u32 v = (u32)0; v < vv; v++)
                o.append(String.withFormat("    str q%d, [x0, #%d]\n", (i32)(i * vv + v), (i32)((u32)16 * v)));
            if (i + (u32)1 < m)
                o.appendCString("    add x0, x0, x8\n");
        }
        o.append(String.withFormat("    add x10, x10, #%d\n    b %sb\n%sbe:\n    add x15, x15, x16\n    cmp x15, x6\n    b.lo %skb\n    mov x0, x10\n    b Lnskc_ret\n", run, L, L, L));
    }

    String* neonSkinnyColKernel(void)
    {
        String* o = new String();
        o.appendCString("\n// NEON skinny kernel (column-contiguous f32)\n    .p2align 2\n___xt_neon_skinnyc_f32:\n");
        o.appendCString("    stp x29, x30, [sp, #-80]!\n    mov x29, sp\n"
                         "    stp d8, d9, [sp, #16]\n    stp d10, d11, [sp, #32]\n"
                         "    stp d12, d13, [sp, #48]\n    stp d14, d15, [sp, #64]\n    ldr x9, [x0, #24]\n");
        for (u32 m = (u32)1; m <= (u32)8; m++)
            o.append(String.withFormat("    cmp x9, #%d\n    b.eq Lnskc_m%d\n", (i32)m, (i32)m));
        o.appendCString("    mov x0, #0\n    b Lnskc_ret\n");
        for (u32 m = (u32)1; m <= (u32)8; m++)
        {
            String* ls = String.withFormat("Lnskc_%d", (i32)m);
            o.append(String.withFormat("    .p2align 4\nLnskc_m%d:\n", (i32)m));
            skCols(o, m, ls.cString());
        }
        o.appendCString("Lnskc_ret:\n    ldp d8, d9, [sp, #16]\n    ldp d10, d11, [sp, #32]\n"
                         "    ldp d12, d13, [sp, #48]\n    ldp d14, d15, [sp, #64]\n    ldp x29, x30, [sp], #80\n    ret\n");
        return o;
    }

    // The skinny product's speed order (#2188): ParSkinny's lanes for m rows
    // of x (row-major, m x k) and a row-contiguous weight of f32, bf16 or f16
    // (`t` 0, 1, 2), widened in the registers; the same eight words as
    // neonSkinnyKernel's. Per output and row the sum runs in 64 lanes, lane l
    // the chain from +0.0 of x[k] * w[k] for k = l modulo 64 below the last
    // whole 64, the rest of k added to lanes 0, 1, ... in order, then the 64
    // lanes added in order from +0.0; x the multiply's first operand and the
    // sum the add's, each multiply and add rounded: the loops' results, bit
    // for bit. Four outputs a pass. Rows four at a time: a quarter of the
    // lanes at a time (sixteen, v16-v31 four rows' worth), so each widened
    // piece of the weight serves four rows; the rest of the rows one at a
    // time, all 64 lanes in v16-v31. Each output's lanes go to a frame buffer
    // (four outputs by four rows by 64), the rest of k is added there, then
    // a row's four outputs are added up in one vector, their lanes in order,
    // a 4 x 4 block of the buffer transposed at a time. The result is the
    // outputs done (a multiple of 4); the rest are the caller's.
    void lnWeight(String* o, u32 t, u8* adv)
    {
        if (t == (u32)0)
            o.append(String.withFormat("    ldp q4, q5, [x13]\n    ldp q6, q7, [x13, #32]\n    add x13, x13, #%s\n", adv));
        else
        {
            o.append(String.withFormat("    ldp q0, q1, [x13], #%s\n", adv));
            skWiden(o, t, (i32)4, (i32)0, false);
            skWiden(o, t, (i32)5, (i32)0, true);
            skWiden(o, t, (i32)6, (i32)1, false);
            skWiden(o, t, (i32)7, (i32)1, true);
        }
    }

    // x's sixteen lanes from x`p` (then 64 on) times the weight's, into
    // accumulators v`a`..v`a`+3.
    void lnRowMath(String* o, i32 p, i32 a)
    {
        o.append(String.withFormat("    ldp q0, q1, [x%d]\n    ldp q2, q3, [x%d, #32]\n    add x%d, x%d, #256\n", p, p, p, p));
        for (i32 i = (i32)0; i < (i32)4; i++)
            o.append(String.withFormat("    fmul v%d.4s, v%d.4s, v%d.4s\n", i, i, i + (i32)4));
        for (i32 i = (i32)0; i < (i32)4; i++)
            o.append(String.withFormat("    fadd v%d.4s, v%d.4s, v%d.4s\n", a + i, a + i, i));
    }

    // The rest of k for one row: x from x12, the weight from x13, into the
    // buffer at x19, x14 elements.
    void lnTail(String* o, u32 t, u8* L, u8* lab)
    {
        o.append(String.withFormat("%s%s:\n    ldr s0, [x12], #4\n", L, lab));
        if (t == (u32)0)
            o.appendCString("    ldr s1, [x13], #4\n");
        else
        {
            o.appendCString("    ldr h1, [x13], #2\n");
            skWiden(o, t, (i32)1, (i32)1, false);
        }
        o.append(String.withFormat("    ldr s2, [x19]\n    fmul s0, s0, s1\n    fadd s2, s2, s0\n    str s2, [x19], #4\n    subs x14, x14, #1\n    b.ne %s%s\n", L, lab));
    }

    String* neonLanesKernel(u32 t)
    {
        u8* name = t == (u32)0 ? "f32" : (t == (u32)1 ? "bf16" : "f16");
        String* ls = String.withFormat("Lnln%s_", name);
        u8* L = ls.cString();
        i32 es = t == (u32)0 ? (i32)4 : (i32)2;
        u8* blk = t == (u32)0 ? "256" : "128";        // a block of 64 of the weight, in bytes
        i32 wsh = t == (u32)0 ? (i32)8 : (i32)7;
        String* o = new String();
        o.append(String.withFormat("\n// NEON skinny lanes kernel (%s)\n    .p2align 2\n___xt_neon_lanes_%s:\n", name, name));
        o.appendCString("    stp x29, x30, [sp, #-48]!\n    stp x19, x20, [sp, #16]\n    stp x21, x22, [sp, #32]\n    mov x29, sp\n"
                         "    sub sp, sp, #2048\n    sub sp, sp, #2048\n");
        o.appendCString("    ldp x1, x2, [x0]\n    ldp x3, x9, [x0, #16]\n    ldp x5, x6, [x0, #32]\n    ldp x7, x8, [x0, #48]\n");
        o.appendCString("    lsl x0, x6, #2\n    lsr x4, x6, #6\n    mov x10, #0\n");
        // four outputs a pass (x10 the first)
        o.append(String.withFormat("%sb:\n    sub x11, x5, x10\n    cmp x11, #4\n    b.lo %sd\n    mov x11, #0\n", L, L));
        // rows four at a time (x11 the first): each output (x17 of the pass)
        // in four passes of sixteen lanes, x12 and x19-x21 the rows
        o.append(String.withFormat("%sg:\n    sub x14, x9, x11\n    cmp x14, #4\n    b.lo %sr\n    mov x15, sp\n    madd x16, x10, x7, x2\n    mov x17, #0\n", L, L));
        o.append(String.withFormat("%sgq:\n    madd x22, x11, x0, x1\n", L));
        for (u32 p = (u32)0; p < (u32)4; p++)
        {
            o.append(String.withFormat("    add x12, x22, #%d\n    add x19, x12, x0\n    add x20, x19, x0\n    add x21, x20, x0\n", (i32)((u32)64 * p)));
            o.append(String.withFormat("    add x13, x16, #%d\n", (i32)((u32)16 * p) * es));
            for (u32 v = (u32)16; v < (u32)32; v++)
                o.append(String.withFormat("    eor v%d.16b, v%d.16b, v%d.16b\n", (i32)v, (i32)v, (i32)v));
            o.append(String.withFormat("    mov x14, x4\n    cbz x14, %sq%de\n%sq%dk:\n", L, (i32)p, L, (i32)p));
            lnWeight(o, t, blk);
            lnRowMath(o, (i32)12, (i32)16);
            lnRowMath(o, (i32)19, (i32)20);
            lnRowMath(o, (i32)20, (i32)24);
            lnRowMath(o, (i32)21, (i32)28);
            o.append(String.withFormat("    subs x14, x14, #1\n    b.ne %sq%dk\n%sq%de:\n", L, (i32)p, L, (i32)p));
            for (u32 r = (u32)0; r < (u32)4; r++)
            {
                i32 off = (i32)((u32)256 * r + (u32)64 * p);
                i32 a = (i32)((u32)16 + (u32)4 * r);
                o.append(String.withFormat("    stp q%d, q%d, [x15, #%d]\n    stp q%d, q%d, [x15, #%d]\n", a, a + (i32)1, off, a + (i32)2, a + (i32)3, off + (i32)32));
            }
        }
        // the rest of k, each row's into its lanes 0, 1, ... in the buffer
        o.append(String.withFormat("    and x14, x6, #63\n    cbz x14, %sgt\n    add x20, x22, x4, lsl #8\n    add x21, x16, x4, lsl #%d\n", L, wsh));
        for (u32 r = (u32)0; r < (u32)4; r++)
        {
            o.append(String.withFormat("    mov x12, x20\n    mov x13, x21\n    add x19, x15, #%d\n    and x14, x6, #63\n", (i32)((u32)256 * r)));
            String* lab = String.withFormat("gt%d", (i32)r);
            lnTail(o, t, L, lab.cString());
            if (r < (u32)3)
                o.appendCString("    add x20, x20, x0\n");
        }
        o.append(String.withFormat("%sgt:\n    add x15, x15, #1024\n    add x16, x16, x7\n    add x17, x17, #1\n    cmp x17, #4\n    b.lo %sgq\n", L, L));
        // each row's four outputs: their lanes in order, four at a time
        o.appendCString("    eor v16.16b, v16.16b, v16.16b\n    eor v17.16b, v17.16b, v17.16b\n"
                         "    eor v18.16b, v18.16b, v18.16b\n    eor v19.16b, v19.16b, v19.16b\n    mov x19, sp\n    mov x14, #16\n");
        o.append(String.withFormat("%sgf:\n", L));
        for (u32 r = (u32)0; r < (u32)4; r++)
        {
            i32 b = (i32)((u32)256 * r);
            o.append(String.withFormat("    ldr q0, [x19, #%d]\n    ldr q1, [x19, #%d]\n    ldr q2, [x19, #%d]\n    ldr q3, [x19, #%d]\n",
                                       b, b + (i32)1024, b + (i32)2048, b + (i32)3072));
            o.appendCString("    trn1 v4.4s, v0.4s, v1.4s\n    trn2 v5.4s, v0.4s, v1.4s\n    trn1 v6.4s, v2.4s, v3.4s\n    trn2 v7.4s, v2.4s, v3.4s\n");
            o.appendCString("    trn1 v0.2d, v4.2d, v6.2d\n    trn1 v1.2d, v5.2d, v7.2d\n    trn2 v2.2d, v4.2d, v6.2d\n    trn2 v3.2d, v5.2d, v7.2d\n");
            i32 sv = (i32)((u32)16 + r);
            for (i32 i = (i32)0; i < (i32)4; i++)
                o.append(String.withFormat("    fadd v%d.4s, v%d.4s, v%d.4s\n", sv, sv, i));
        }
        o.append(String.withFormat("    add x19, x19, #16\n    subs x14, x14, #1\n    b.ne %sgf\n", L));
        o.appendCString("    madd x19, x11, x8, x3\n    add x19, x19, x10, lsl #2\n    str q16, [x19]\n    add x19, x19, x8\n    str q17, [x19]\n"
                         "    add x19, x19, x8\n    str q18, [x19]\n    add x19, x19, x8\n    str q19, [x19]\n");
        o.append(String.withFormat("    add x11, x11, #4\n    b %sg\n", L));
        // the rest of the rows one at a time (x11): each output all 64 lanes
        o.append(String.withFormat("%sr:\n    cmp x11, x9\n    b.hs %srn\n    mov x15, sp\n    madd x16, x10, x7, x2\n    mov x17, #0\n", L, L));
        o.append(String.withFormat("%sq:\n    madd x12, x11, x0, x1\n    mov x13, x16\n", L));
        for (u32 v = (u32)16; v < (u32)32; v++)
            o.append(String.withFormat("    eor v%d.16b, v%d.16b, v%d.16b\n", (i32)v, (i32)v, (i32)v));
        o.append(String.withFormat("    mov x14, x4\n    cbz x14, %skt\n%sk:\n", L, L));
        for (u32 g = (u32)0; g < (u32)4; g++)
        {
            if (t == (u32)0)
                o.appendCString("    ldp q4, q5, [x13]\n    ldp q6, q7, [x13, #32]\n    add x13, x13, #64\n");
            else
            {
                o.appendCString("    ldp q0, q1, [x13], #32\n");
                skWiden(o, t, (i32)4, (i32)0, false);
                skWiden(o, t, (i32)5, (i32)0, true);
                skWiden(o, t, (i32)6, (i32)1, false);
                skWiden(o, t, (i32)7, (i32)1, true);
            }
            o.appendCString("    ldp q0, q1, [x12]\n    ldp q2, q3, [x12, #32]\n    add x12, x12, #64\n");
            for (i32 i = (i32)0; i < (i32)4; i++)
                o.append(String.withFormat("    fmul v%d.4s, v%d.4s, v%d.4s\n", i, i, i + (i32)4));
            for (i32 i = (i32)0; i < (i32)4; i++)
            {
                i32 a = (i32)((u32)16 + (u32)4 * g) + i;
                o.append(String.withFormat("    fadd v%d.4s, v%d.4s, v%d.4s\n", a, a, i));
            }
        }
        o.append(String.withFormat("    subs x14, x14, #1\n    b.ne %sk\n%skt:\n", L, L));
        for (u32 v = (u32)0; v < (u32)8; v++)
            o.append(String.withFormat("    stp q%d, q%d, [x15, #%d]\n", (i32)((u32)16 + (u32)2 * v), (i32)((u32)17 + (u32)2 * v), (i32)((u32)32 * v)));
        o.append(String.withFormat("    and x14, x6, #63\n    cbz x14, %sqd\n    mov x19, x15\n", L));
        lnTail(o, t, L, "tl");
        o.append(String.withFormat("%sqd:\n    add x15, x15, #1024\n    add x16, x16, x7\n    add x17, x17, #1\n    cmp x17, #4\n    b.lo %sq\n", L, L));
        o.append(String.withFormat("    eor v16.16b, v16.16b, v16.16b\n    mov x19, sp\n    mov x14, #16\n%sf:\n", L));
        o.appendCString("    ldr q0, [x19]\n    ldr q1, [x19, #1024]\n    ldr q2, [x19, #2048]\n    ldr q3, [x19, #3072]\n    add x19, x19, #16\n");
        o.appendCString("    trn1 v4.4s, v0.4s, v1.4s\n    trn2 v5.4s, v0.4s, v1.4s\n    trn1 v6.4s, v2.4s, v3.4s\n    trn2 v7.4s, v2.4s, v3.4s\n");
        o.appendCString("    trn1 v0.2d, v4.2d, v6.2d\n    trn1 v1.2d, v5.2d, v7.2d\n    trn2 v2.2d, v4.2d, v6.2d\n    trn2 v3.2d, v5.2d, v7.2d\n");
        o.appendCString("    fadd v16.4s, v16.4s, v0.4s\n    fadd v16.4s, v16.4s, v1.4s\n    fadd v16.4s, v16.4s, v2.4s\n    fadd v16.4s, v16.4s, v3.4s\n");
        o.append(String.withFormat("    subs x14, x14, #1\n    b.ne %sf\n", L));
        o.append(String.withFormat("    madd x19, x11, x8, x3\n    add x19, x19, x10, lsl #2\n    str q16, [x19]\n    add x11, x11, #1\n    b %sr\n", L));
        o.append(String.withFormat("%srn:\n    add x10, x10, #4\n    b %sb\n%sd:\n    mov x0, x10\n", L, L, L));
        o.appendCString("    mov sp, x29\n    ldp x21, x22, [sp, #32]\n    ldp x19, x20, [sp, #16]\n    ldp x29, x30, [sp], #48\n    ret\n");
        return o;
    }

    // The linear kernel (#2212): ParLinGemmT's block of a weight's rows in
    // the SME unit, with an f32, bf16 or f16 weight (`t` 0, 1, 2):
    //
    //   i64 __xt_sme_lint_<f32|bf16|f16>(_XtLinArgs* q)
    //   { a, b, c, buf, m, n, kk, lda, ldb, ldc, bufBytes }
    //
    // C = A * B: A the weight's m rows of kk (row stride lda bytes), B kk
    // rows of n f32 (ldb), C m rows of n f32 (ldc). Each element is the fused
    // chain in k order from +0.0, one FMOPA per k, as in the matrix kernel,
    // so the bits are its. 1 when done (m or n 0 included); 0 without
    // writing C when the selection's kernel is not SME, kk is 0, kk is odd
    // with a 16-bit weight, A or lda is not a multiple of 4 bytes, or
    // bufBytes is short of (words + 4vl) rows of 4vl f32, words the 32-bit
    // words of a row of A read (kk, or kk / 2).
    //
    // A block of 4vl rows of A at a time is transposed into buf through ZA:
    // a group of vl rows, 4vl words of each in the four tiles, out again as
    // columns, so the buffer's row u holds word u of the block's rows. A row
    // past the last stands in for the rows past it, the loads zero the words
    // past the row, and a buffer row past the words is written and never
    // read, so no load or store passes the arrays. A 16-bit weight's word is
    // a pair of elements, widened from the buffer in the registers: bf16 by
    // shifting (the first) or masking (the second), f16 by FCVT, which reads
    // the low half of each word. Then the block's product, C's columns 2vl
    // at a time (two tiles by two, each half of the block's rows) while more
    // than vl are left, then vl (four tiles by one: the 4vl rows by vl
    // columns, all of ZA for the 16 rows of a small product).
    u8* slVl(i32 g)
    {
        return g == (i32)1 ? "x9" : (g == (i32)2 ? "x6" : "x7");
    }

    // dst = base + g vector lengths (x9 vl, x6 2vl, x7 3vl)
    void slAddVl(String* o, u8* dst, u8* base, i32 g)
    {
        if (g == (i32)0)
            o.append(String.withFormat("    mov %s, %s\n", dst, base));
        else
            o.append(String.withFormat("    add %s, %s, %s\n", dst, base, slVl(g)));
    }

    // z`s`'s words hold pairs of the weight's elements: the first of each
    // pair, widened, into z`d`, the second widened in place.
    void slWiden(String* o, u32 t, i32 d, i32 s)
    {
        if (t == (u32)1)
            o.append(String.withFormat("    lsl z%d.s, z%d.s, #16\n    and z%d.s, z%d.s, #0xffff0000\n", d, s, s, s));
        else
            o.append(String.withFormat("    fcvt z%d.s, p7/m, z%d.h\n    lsr z%d.s, z%d.s, #16\n    fcvt z%d.s, p7/m, z%d.h\n", d, s, s, s, s, s));
    }

    // Rows [x8, x8 + vl) of C from tiles za`ta` (columns x11..) and za`tb`
    // (the next vl columns, when `tb` >= 0), each row of C under p4 (p5).
    void slStore(String* o, u8* lab, i32 ta, i32 tb)
    {
        o.append(String.withFormat("    cmp x8, x22\n    b.hs %se\n    sub x14, x22, x8\n    cmp x14, x9\n    csel x14, x14, x9, lo\n    madd x15, x8, x27, x21\n    add x15, x15, x11, lsl #2\n    mov w12, #0\n%s:\n    st1w {za%dh.s[w12, 0]}, p4, [x15]\n",
                                   lab, lab, ta));
        if (tb >= (i32)0)
            o.append(String.withFormat("    st1w {za%dh.s[w12, 0]}, p5, [x15, x9, lsl #2]\n", tb));
        o.append(String.withFormat("    add x15, x15, x27\n    add w12, w12, #1\n    cmp x12, x14\n    b.lo %s\n%se:\n", lab, lab));
    }

    String* smeLinKernel(u32 t)
    {
        u8* name = t == (u32)0 ? "f32" : (t == (u32)1 ? "bf16" : "f16");
        String* ls = String.withFormat("Lsmel%s_", name);
        u8* L = ls.cString();
        String* o = new String();
        o.append(String.withFormat("\n// SME linear kernel (%s)\n    .p2align 2\n___xt_sme_lint_%s:\n", name, name));
        o.appendCString("    stp x29, x30, [sp, #-160]!\n    mov x29, sp\n    stp x19, x20, [sp, #16]\n    stp x21, x22, [sp, #32]\n"
                         "    stp x23, x24, [sp, #48]\n    stp x25, x26, [sp, #64]\n    stp x27, x28, [sp, #80]\n    stp d8, d9, [sp, #96]\n"
                         "    stp d10, d11, [sp, #112]\n    stp d12, d13, [sp, #128]\n    stp d14, d15, [sp, #144]\n");
        // the selection's kernel SME, else 0
        o.append(String.withFormat("    mov x19, x0\n    bl ___xt_mm_select\n    mov w8, w0\n    mov x0, #0\n    cmp w8, #1\n    b.ne %sret\n", L));
        o.appendCString("    ldp x20, x21, [x19, #8]\n    ldr x28, [x19, #24]\n    ldp x22, x23, [x19, #32]\n    ldp x24, x25, [x19, #48]\n"
                         "    ldp x26, x27, [x19, #64]\n    ldr x3, [x19, #80]\n    ldr x19, [x19]\n");
        o.append(String.withFormat("    mov x0, #1\n    cbz x22, %sret\n    cbz x23, %sret\n    mov x0, #0\n    cbz x24, %sret\n", L, L, L));
        // x5: the words of a row of the weight read (k, or k's pairs)
        if (t == (u32)0)
            o.appendCString("    mov x5, x24\n");
        else
            o.append(String.withFormat("    tbnz x24, #0, %sret\n    lsr x5, x24, #1\n", L));
        o.append(String.withFormat("    orr x8, x19, x25\n    tst x8, #3\n    b.ne %sret\n", L));
        // the buffer: (x5 + 4vl) rows of 4vl words
        o.append(String.withFormat("    rdsvl x8, #1\n    add x8, x8, x5\n    rdsvl x17, #4\n    mul x8, x8, x17\n    cmp x3, x8\n    b.lo %sret\n", L));
        o.appendCString("    smstart\n    cntw x9\n    add x6, x9, x9\n    add x7, x6, x9\n    mul x1, x9, x17\n    lsr x1, x1, #2\n"
                         "    add x2, x1, x1\n    add x3, x2, x1\n    mov x10, #0\n");
        // each block of 4vl rows (x10 the first): p0-p3 its groups' rows
        o.append(String.withFormat("%si:\n    whilelt p0.s, x10, x22\n    add x8, x10, x9\n    whilelt p1.s, x8, x22\n    add x8, x10, x6\n"
                                   "    whilelt p2.s, x8, x22\n    add x8, x10, x7\n    whilelt p3.s, x8, x22\n", L));
        // the block's rows into the buffer, transposed: a group of vl rows,
        // 4vl words of each at a time, in the four tiles (x14 the group's
        // first row, x13 its last, which stands in for the rows past it); out
        // again as columns, word x4 + c of the rows to the buffer's row x4 + c
        for (i32 g = (i32)0; g < (i32)4; g++)
        {
            slAddVl(o, "x8", "x10", g);
            o.append(String.withFormat("    cmp x8, x22\n    b.hs %sg%de\n    add x14, x8, x9\n    cmp x14, x22\n    csel x14, x14, x22, lo\n    sub x14, x14, #1\n"
                                       "    madd x13, x14, x25, x19\n    madd x14, x8, x25, x19\n    mov x4, #0\n", L, g));
            o.append(String.withFormat("%st%d:\n    whilelt p4.s, x4, x5\n    add x8, x4, x9\n    whilelt p5.s, x8, x5\n    add x8, x4, x6\n"
                                       "    whilelt p6.s, x8, x5\n    add x8, x4, x7\n    whilelt p7.s, x8, x5\n", L, g));
            o.append(String.withFormat("    add x15, x14, x4, lsl #2\n    add x16, x13, x4, lsl #2\n    mov w12, #0\n%sr%d:\n", L, g));
            for (i32 off = (i32)0; off < (i32)4; off++)
                o.append(String.withFormat("    ld1w {za0h.s[w12, %d]}, p4/z, [x15]\n    ld1w {za1h.s[w12, %d]}, p5/z, [x15, x9, lsl #2]\n"
                                           "    ld1w {za2h.s[w12, %d]}, p6/z, [x15, x6, lsl #2]\n    ld1w {za3h.s[w12, %d]}, p7/z, [x15, x7, lsl #2]\n"
                                           "    add x15, x15, x25\n    cmp x15, x16\n    csel x15, x15, x16, ls\n", off, off, off, off));
            o.append(String.withFormat("    add w12, w12, #4\n    cmp x12, x9\n    b.lo %sr%d\n    madd x15, x4, x17, x28\n", L, g));
            if (g != (i32)0)
                o.append(String.withFormat("    add x15, x15, %s, lsl #2\n", slVl(g)));
            o.append(String.withFormat("    mov w12, #0\n%sv%d:\n", L, g));
            for (i32 off = (i32)0; off < (i32)4; off++)
                o.append(String.withFormat("    st1w {za0v.s[w12, %d]}, p%d, [x15]\n    st1w {za1v.s[w12, %d]}, p%d, [x15, x1, lsl #2]\n"
                                           "    st1w {za2v.s[w12, %d]}, p%d, [x15, x2, lsl #2]\n    st1w {za3v.s[w12, %d]}, p%d, [x15, x3, lsl #2]\n"
                                           "    add x15, x15, x17\n", off, g, off, g, off, g, off, g));
            o.append(String.withFormat("    add w12, w12, #4\n    cmp x12, x9\n    b.lo %sv%d\n    add x4, x4, x9, lsl #2\n    cmp x4, x5\n    b.lo %st%d\n%sg%de:\n",
                                       L, g, L, g, L, g));
        }
        if (t == (u32)2)
            o.appendCString("    ptrue p7.s\n");
        // C's columns (x11 the first): 2vl at a time, two tiles by two for
        // each half of the block's rows, while more than vl are left; then
        // four tiles by one
        o.append(String.withFormat("    mov x11, #0\n%sj:\n    sub x8, x23, x11\n    cmp x8, x9\n    b.ls %sq\n    whilelt p4.s, x11, x23\n"
                                   "    add x8, x11, x9\n    whilelt p5.s, x8, x23\n", L, L));
        for (i32 hh = (i32)0; hh < (i32)2; hh++)
        {
            i32 pa = (i32)2 * hh;
            i32 pb = (i32)2 * hh + (i32)1;
            if (hh != (i32)0)
                o.append(String.withFormat("    add x8, x10, x6\n    cmp x8, x22\n    b.hs %sh1e\n", L));
            o.appendCString(hh != (i32)0 ? "    zero {za}\n    add x15, x28, x6, lsl #2\n" : "    zero {za}\n    mov x15, x28\n");
            o.append(String.withFormat("    add x16, x20, x11, lsl #2\n    mov x4, x5\n%sk2%d:\n", L, hh));
            o.append(String.withFormat("    ld1w {z0.s}, p%d/z, [x15]\n    ld1w {z1.s}, p%d/z, [x15, x9, lsl #2]\n    ld1w {z2.s}, p4/z, [x16]\n"
                                       "    ld1w {z3.s}, p5/z, [x16, x9, lsl #2]\n    add x16, x16, x26\n", pa, pb));
            // the products' A (first two) and B (last two) registers, per k
            i32 a0 = (i32)0;
            i32 a1 = (i32)1;
            i32 b0 = (i32)2;
            i32 b1 = (i32)3;
            i32 ns = (i32)1;
            if (t != (u32)0)
            {
                o.appendCString("    ld1w {z4.s}, p4/z, [x16]\n    ld1w {z5.s}, p5/z, [x16, x9, lsl #2]\n    add x16, x16, x26\n");
                slWiden(o, t, (i32)8, (i32)0);
                slWiden(o, t, (i32)9, (i32)1);
                a0 = (i32)8;
                a1 = (i32)9;
                ns = (i32)2;
            }
            for (i32 s = (i32)0; s < ns; s++)
            {
                if (s == (i32)1)
                {
                    a0 = (i32)0;
                    a1 = (i32)1;
                    b0 = (i32)4;
                    b1 = (i32)5;
                }
                o.append(String.withFormat("    fmopa za0.s, p%d/m, p4/m, z%d.s, z%d.s\n    fmopa za1.s, p%d/m, p4/m, z%d.s, z%d.s\n", pa, a0, b0, pb, a1, b0));
                o.append(String.withFormat("    fmopa za2.s, p%d/m, p5/m, z%d.s, z%d.s\n    fmopa za3.s, p%d/m, p5/m, z%d.s, z%d.s\n", pa, a0, b1, pb, a1, b1));
            }
            o.append(String.withFormat("    add x15, x15, x17\n    subs x4, x4, #1\n    b.ne %sk2%d\n", L, hh));
            String* la = String.withFormat("%ss%d", L, pa);
            slAddVl(o, "x8", "x10", pa);
            slStore(o, la.cString(), (i32)0, (i32)2);
            String* lb = String.withFormat("%ss%d", L, pb);
            slAddVl(o, "x8", "x10", pb);
            slStore(o, lb.cString(), (i32)1, (i32)3);
        }
        o.append(String.withFormat("%sh1e:\n    add x11, x11, x6\n    b %sjn\n", L, L));
        o.append(String.withFormat("%sq:\n    whilelt p4.s, x11, x23\n    zero {za}\n    mov x15, x28\n    add x16, x20, x11, lsl #2\n    mov x4, x5\n%sk4:\n", L, L));
        o.appendCString("    ld1w {z0.s}, p0/z, [x15]\n    ld1w {z1.s}, p1/z, [x15, x9, lsl #2]\n    ld1w {z2.s}, p2/z, [x15, x6, lsl #2]\n"
                         "    ld1w {z3.s}, p3/z, [x15, x7, lsl #2]\n    ld1w {z4.s}, p4/z, [x16]\n    add x16, x16, x26\n");
        if (t == (u32)0)
        {
            for (i32 i = (i32)0; i < (i32)4; i++)
                o.append(String.withFormat("    fmopa za%d.s, p%d/m, p4/m, z%d.s, z4.s\n", i, i, i));
        }
        else
        {
            o.appendCString("    ld1w {z5.s}, p4/z, [x16]\n    add x16, x16, x26\n");
            for (i32 i = (i32)0; i < (i32)4; i++)
                slWiden(o, t, (i32)8 + i, i);
            for (i32 i = (i32)0; i < (i32)4; i++)
                o.append(String.withFormat("    fmopa za%d.s, p%d/m, p4/m, z%d.s, z4.s\n", i, i, (i32)8 + i));
            for (i32 i = (i32)0; i < (i32)4; i++)
                o.append(String.withFormat("    fmopa za%d.s, p%d/m, p4/m, z%d.s, z5.s\n", i, i, i));
        }
        o.append(String.withFormat("    add x15, x15, x17\n    subs x4, x4, #1\n    b.ne %sk4\n", L));
        for (i32 g = (i32)0; g < (i32)4; g++)
        {
            String* lq = String.withFormat("%sq%d", L, g);
            slAddVl(o, "x8", "x10", g);
            slStore(o, lq.cString(), g, (i32)-1);
        }
        o.append(String.withFormat("    add x11, x11, x9\n%sjn:\n    cmp x11, x23\n    b.lo %sj\n    add x10, x10, x9, lsl #2\n    cmp x10, x22\n    b.lo %si\n", L, L, L));
        o.append(String.withFormat("    smstop\n    mov x0, #1\n%sret:\n", L));
        o.appendCString("    ldp d14, d15, [sp, #144]\n    ldp d12, d13, [sp, #128]\n    ldp d10, d11, [sp, #112]\n    ldp d8, d9, [sp, #96]\n"
                         "    ldp x27, x28, [sp, #80]\n    ldp x25, x26, [sp, #64]\n    ldp x23, x24, [sp, #48]\n    ldp x21, x22, [sp, #32]\n"
                         "    ldp x19, x20, [sp, #16]\n    ldp x29, x30, [sp], #160\n    ret\n");
        return o;
    }

    // One function: the slot table, then the body.
    // The integer SME matrix kernel (u32 and i32 nests). Text identical to
    // the reference's xtArm64SmeGemmIntKernel, which carries the contract:
    // the values are scanned, packed to bytes (four to a word, UMOPA/SMOPA)
    // or halves (two to a word, SME2) when they fit, else the loop runs; the
    // 32-bit tile wraps exactly as the loop's u32 arithmetic does.
    String* smeIntLoads(u8* p)
    {
        // The packed words of one row of A, 4 (b) or 2 (h) elements to a word,
        // from k0 (x8): the loads zero-fill past K, uzp1 keeps the low bytes.
        if (p[0] == (u8)'b')
            return String.withCString("    whilelt p6.s, x8, x24\n    ld1w {z0.s}, p6/z, [x15]\n"
                "    add x16, x8, x9\n    whilelt p6.s, x16, x24\n    ld1w {z1.s}, p6/z, [x15, x9, lsl #2]\n"
                "    add x11, x15, x9, lsl #3\n    add x16, x16, x9\n    whilelt p6.s, x16, x24\n    ld1w {z2.s}, p6/z, [x11]\n"
                "    add x16, x16, x9\n    whilelt p6.s, x16, x24\n    ld1w {z3.s}, p6/z, [x11, x9, lsl #2]\n"
                "    uzp1 z0.h, z0.h, z1.h\n    uzp1 z1.h, z2.h, z3.h\n    uzp1 z0.b, z0.b, z1.b\n");
        return String.withCString("    whilelt p6.s, x8, x24\n    ld1w {z0.s}, p6/z, [x15]\n"
            "    add x16, x8, x9\n    whilelt p6.s, x16, x24\n    ld1w {z1.s}, p6/z, [x15, x9, lsl #2]\n"
            "    uzp1 z0.h, z0.h, z1.h\n");
    }

    String* smeIntMainLoop(u8* L, u8* p, u8* MOPA)
    {
        i32 sh = p[0] == (u8)'b' ? (i32)2 : (i32)1;
        String* o = new String();
        o.append(String.withFormat("%smain%s:\n    rdsvl x17, #2\n    mov x10, #0\n", L, p));
        // Row predicates at the element width of the outer product: 4 (2) bits
        // per row of the 32-bit tile; ld1w and st1w read the first of each group.
        o.append(String.withFormat("%si%s:\n    lsl x8, x10, #%d\n    lsl x14, x22, #%d\n    whilelt p0.%s, x8, x14\n    add x8, x8, x9, lsl #%d\n    whilelt p3.%s, x8, x14\n    mov x12, #0\n",
                                   L, p, sh, sh, p, sh, p));
        o.append(String.withFormat("%st%s:\n    cmp x12, x26\n    b.hs %std%s\n    whilelt p2.s, x12, x26\n    zero {za2.s, za3.s}\n", L, p, L, p));
        o.appendCString("    sub x14, x22, x10\n    cmp x14, x9\n    csel x14, x14, x9, lo\n");
        o.append(String.withFormat("    lsl x8, x12, #%d\n    madd x15, x10, x25, x8\n    add x15, x19, x15, lsl #2\n    mov w13, #0\n", sh));
        o.append(String.withFormat("%sa%s:\n", L, p));
        o.append(smeIntLoads(p));
        o.appendCString("    mova za2h.s[w13, 0], p2/m, z0.s\n");
        o.append(String.withFormat("    add x15, x15, x25, lsl #2\n    add w13, w13, #1\n    cmp x13, x14\n    b.lo %sa%s\n", L, p));
        o.append(String.withFormat("    add x11, x10, x9\n    cmp x11, x22\n    b.hs %stc0%s\n", L, p));
        o.appendCString("    sub x14, x22, x11\n    cmp x14, x9\n    csel x14, x14, x9, lo\n");
        o.appendCString("    madd x15, x11, x25, x8\n    add x15, x19, x15, lsl #2\n    mov w13, #0\n");
        o.append(String.withFormat("%sa2%s:\n", L, p));
        o.append(smeIntLoads(p));
        o.appendCString("    mova za3h.s[w13, 0], p2/m, z0.s\n");
        o.append(String.withFormat("    add x15, x15, x25, lsl #2\n    add w13, w13, #1\n    cmp x13, x14\n    b.lo %sa2%s\n", L, p));
        o.append(String.withFormat("%stc0%s:\n    sub x14, x26, x12\n    cmp x14, x9\n    csel x14, x14, x9, lo\n    madd x15, x12, x17, x28\n    mov w13, #0\n", L, p));
        o.append(String.withFormat("%stc%s:\n    st1w {za2v.s[w13, 0]}, p0, [x15]\n    st1w {za3v.s[w13, 0]}, p3, [x15, x9, lsl #2]\n", L, p));
        o.append(String.withFormat("    add x15, x15, x17\n    add w13, w13, #1\n    cmp x13, x14\n    b.lo %stc%s\n", L, p));
        o.append(String.withFormat("    add x12, x12, x9\n    b %st%s\n", L, p));
        o.append(String.withFormat("%std%s:\n    mov x11, #0\n%sj%s:\n    lsl x8, x11, #%d\n    lsl x14, x23, #%d\n    whilelt p1.%s, x8, x14\n    add x8, x8, x9, lsl #%d\n    whilelt p4.%s, x8, x14\n"
                                   "    zero {za0.s, za1.s, za2.s, za3.s}\n", L, p, L, p, sh, sh, p, sh, p));
        o.append(String.withFormat("    cbz x26, %sst%s\n    mov x15, x28\n    add x16, x20, x11, lsl #2\n    mov x12, #0\n", L, p));
        o.append(String.withFormat("%skk%s:\n    ld1w {z0.s}, p0/z, [x15]\n    ld1w {z2.s}, p3/z, [x15, x9, lsl #2]\n    ld1w {z1.s}, p1/z, [x16]\n"
                                   "    ld1w {z3.s}, p4/z, [x16, x9, lsl #2]\n", L, p));
        o.append(String.withFormat("    %s za0.s, p0/m, p1/m, z0.%s, z1.%s\n    %s za1.s, p3/m, p1/m, z2.%s, z1.%s\n", MOPA, p, p, MOPA, p, p));
        o.append(String.withFormat("    %s za2.s, p0/m, p4/m, z0.%s, z3.%s\n    %s za3.s, p3/m, p4/m, z2.%s, z3.%s\n", MOPA, p, p, MOPA, p, p));
        o.append(String.withFormat("    add x15, x15, x17\n    add x16, x16, x23, lsl #2\n    add x12, x12, #1\n    cmp x12, x26\n    b.lo %skk%s\n", L, p));
        o.append(String.withFormat("%sst%s:\n    sub x14, x22, x10\n    cmp x14, x9\n    csel x14, x14, x9, lo\n", L, p));
        o.appendCString("    madd x15, x10, x27, x11\n    add x15, x21, x15, lsl #2\n    mov w13, #0\n");
        o.append(String.withFormat("%ss%s:\n    st1w {za0h.s[w13, 0]}, p1, [x15]\n    st1w {za2h.s[w13, 0]}, p4, [x15, x9, lsl #2]\n", L, p));
        o.append(String.withFormat("    add x15, x15, x27, lsl #2\n    add w13, w13, #1\n    cmp x13, x14\n    b.lo %ss%s\n", L, p));
        o.append(String.withFormat("    add x8, x10, x9\n    cmp x8, x22\n    b.hs %sjn%s\n", L, p));
        o.appendCString("    sub x14, x22, x8\n    cmp x14, x9\n    csel x14, x14, x9, lo\n");
        o.appendCString("    madd x15, x8, x27, x11\n    add x15, x21, x15, lsl #2\n    mov w13, #0\n");
        o.append(String.withFormat("%ss2%s:\n    st1w {za1h.s[w13, 0]}, p1, [x15]\n    st1w {za3h.s[w13, 0]}, p4, [x15, x9, lsl #2]\n", L, p));
        o.append(String.withFormat("    add x15, x15, x27, lsl #2\n    add w13, w13, #1\n    cmp x13, x14\n    b.lo %ss2%s\n", L, p));
        o.append(String.withFormat("%sjn%s:\n    add x11, x11, x9, lsl #1\n    cmp x11, x23\n    b.lo %sj%s\n", L, p, L, p));
        o.append(String.withFormat("    add x10, x10, x9, lsl #1\n    cmp x10, x22\n    b.lo %si%s\n    b %sok\n", L, p, L));
        return o;
    }

    String* smeIntPackB(u8* L, u8* p, bool signedK)
    {
        // Bq[kq][j] = the 4 (2) rows of B at kq, a row to a byte (half); rows past
        // K read as zeros (whilelt against a bound of 0). ldb is in x1.
        String* o = new String();
        if (p[0] == (u8)'b') {
            o.append(String.withFormat("%spb%s:\n    lsl x12, x10, #2\n    mul x14, x12, x1\n    add x14, x20, x14, lsl #2\n    add x15, x14, x1, lsl #2\n"
                                       "    add x0, x15, x1, lsl #2\n    add x3, x0, x1, lsl #2\n", L, p));
            o.appendCString("    add x8, x12, #1\n    cmp x8, x24\n    csel x2, x23, xzr, lo\n    add x8, x12, #2\n    cmp x8, x24\n    csel x4, x23, xzr, lo\n"
                            "    add x8, x12, #3\n    cmp x8, x24\n    csel x5, x23, xzr, lo\n    mov x11, #0\n");
            o.append(String.withFormat("%spb%sj:\n    whilelt p1.s, x11, x23\n    ld1w {z0.s}, p1/z, [x14, x11, lsl #2]\n"
                                       "    whilelt p2.s, x11, x2\n    ld1w {z1.s}, p2/z, [x15, x11, lsl #2]\n"
                                       "    whilelt p2.s, x11, x4\n    ld1w {z2.s}, p2/z, [x0, x11, lsl #2]\n"
                                       "    whilelt p2.s, x11, x5\n    ld1w {z3.s}, p2/z, [x3, x11, lsl #2]\n", L, p));
            if (signedK)
                o.appendCString("    and z0.s, z0.s, #0xff\n    and z1.s, z1.s, #0xff\n    and z2.s, z2.s, #0xff\n    and z3.s, z3.s, #0xff\n");
            o.appendCString("    lsl z1.s, z1.s, #8\n    lsl z2.s, z2.s, #16\n    lsl z3.s, z3.s, #24\n"
                            "    orr z0.d, z0.d, z1.d\n    orr z2.d, z2.d, z3.d\n    orr z0.d, z0.d, z2.d\n");
        } else {
            o.append(String.withFormat("%spb%s:\n    lsl x12, x10, #1\n    mul x14, x12, x1\n    add x14, x20, x14, lsl #2\n    add x15, x14, x1, lsl #2\n", L, p));
            o.appendCString("    add x8, x12, #1\n    cmp x8, x24\n    csel x2, x23, xzr, lo\n    mov x11, #0\n");
            o.append(String.withFormat("%spb%sj:\n    whilelt p1.s, x11, x23\n    ld1w {z0.s}, p1/z, [x14, x11, lsl #2]\n"
                                       "    whilelt p2.s, x11, x2\n    ld1w {z1.s}, p2/z, [x15, x11, lsl #2]\n", L, p));
            if (signedK)
                o.appendCString("    and z0.s, z0.s, #0xffff\n    and z1.s, z1.s, #0xffff\n");
            o.appendCString("    lsl z1.s, z1.s, #16\n    orr z0.d, z0.d, z1.d\n");
        }
        o.append(String.withFormat("    st1w {z0.s}, p1, [x16, x11, lsl #2]\n    add x11, x11, x9\n    cmp x11, x23\n    b.lo %spb%sj\n", L, p));
        o.append(String.withFormat("    add x16, x16, x23, lsl #2\n    add x10, x10, #1\n    cmp x10, x26\n    b.lo %spb%s\n", L, p));
        o.appendCString("    rdsvl x17, #2\n    madd x20, x17, x26, x28\n");
        return o;
    }

    // The sysctl probe of one feature into its state byte: 0 unknown, 1 yes, 2 no.
    String* smeProbe(u8* which)
    {
        return String.withFormat(
            "    sub sp, sp, #16\n    str wzr, [sp]\n    mov x9, #4\n    str x9, [sp, #8]\n"
            "    adrp x0, ___xt_%s_feat@PAGE\n    add x0, x0, ___xt_%s_feat@PAGEOFF\n"
            "    mov x1, sp\n    add x2, sp, #8\n    mov x3, #0\n    mov x4, #0\n"
            "    bl _sysctlbyname\n    ldr w9, [sp]\n    add sp, sp, #16\n"
            "    cmp w0, #0\n    ccmp w9, #0, #4, eq\n"
            "    mov w9, #2\n    mov w10, #1\n    csel w9, w10, w9, ne\n"
            "    adrp x8, ___xt_%s_state@PAGE\n"
            "    strb w9, [x8, ___xt_%s_state@PAGEOFF]\n", which, which, which, which);
    }

    // ── The Crypto framework's kernels (#1794) ───────────────────────────
    // On the arm64 rows __xc_crypto_caps(), __xc_aes_ctr(...) and
    // __xc_ghash(...) are calls of these (LowerBase.lowerCryptoBuiltin), and
    // each is emitted once in a module that calls it, under a module-private
    // label, as the matrix kernels are. The AES and GHASH kernels are AAPCS64
    // leaves on v0-v7 and v16-v31 (nothing callee-saved); no branch or
    // address depends on a key or the data, and the vector registers that held
    // either are cleared before they return.

    // caps: bit 0 AES, bit 1 PMULL, bit 2 SHA-256, asked once and kept in
    // ___xc_crypto_state (0 not asked yet, else 0x80 | the bits). Apple's rows
    // ask sysctlbyname for hw.optional.arm.FEAT_AES, FEAT_PMULL and
    // FEAT_SHA256; arm64 Linux and Android (`hwcap`) read getauxval(AT_HWCAP)
    // bits 3, 4 and 6. A question that fails leaves its bit 0.
    String* cryptoCapsKernel(bool hwcap)
    {
        String* o = new String();
        o.appendCString("\n// crypto kernel: caps\n    .p2align 2\n___xc_k_crypto_caps:\n"
                        "    adrp x8, ___xc_crypto_state@PAGE\n    ldrb w0, [x8, ___xc_crypto_state@PAGEOFF]\n"
                        "    cbz w0, Lxccaps_ask\n    and w0, w0, #7\n    ret\nLxccaps_ask:\n");
        if (hwcap) {
            o.appendCString("    stp x29, x30, [sp, #-16]!\n    mov x29, sp\n"
                            "    mov x0, #16\n    bl _getauxval\n"
                            "    lsr x9, x0, #3\n    and w10, w9, #3\n"
                            "    lsr x9, x0, #6\n    and w9, w9, #1\n    orr w10, w10, w9, lsl #2\n"
                            "    orr w10, w10, #0x80\n"
                            "    adrp x8, ___xc_crypto_state@PAGE\n    strb w10, [x8, ___xc_crypto_state@PAGEOFF]\n"
                            "    and w0, w10, #7\n    ldp x29, x30, [sp], #16\n    ret\n");
            return o;
        }
        o.appendCString("    stp x29, x30, [sp, #-32]!\n    mov x29, sp\n    str x19, [sp, #16]\n    mov w19, #0x80\n");
        o.append(cryptoProbe("aes", (u32)0));
        o.append(cryptoProbe("pmull", (u32)1));
        o.append(cryptoProbe("sha256", (u32)2));
        o.appendCString("    adrp x8, ___xc_crypto_state@PAGE\n    strb w19, [x8, ___xc_crypto_state@PAGEOFF]\n"
                        "    and w0, w19, #7\n    ldr x19, [sp, #16]\n    ldp x29, x30, [sp], #32\n    ret\n");
        return o;
    }

    // One sysctl question: its value (an int) nonzero sets bit `bit` of w19.
    String* cryptoProbe(u8* which, u32 bit)
    {
        return String.withFormat(
            "    sub sp, sp, #16\n    str wzr, [sp]\n    mov x9, #4\n    str x9, [sp, #8]\n"
            "    adrp x0, ___xc_crypto_%s@PAGE\n    add x0, x0, ___xc_crypto_%s@PAGEOFF\n"
            "    mov x1, sp\n    add x2, sp, #8\n    mov x3, #0\n    mov x4, #0\n"
            "    bl _sysctlbyname\n    ldr w9, [sp]\n    add sp, sp, #16\n"
            "    cmp w0, #0\n    ccmp w9, #0, #4, eq\n    cset w9, ne\n"
            "    orr w19, w19, w9, lsl #%u\n", which, which, bit);
    }

    // The caps kernel's state byte and, on Apple's rows, its sysctl names.
    String* cryptoCapsData(bool hwcap)
    {
        String* o = new String();
        o.appendCString("\n    .section __DATA,__data\n___xc_crypto_state:\n    .byte 0x00\n");
        if (!hwcap) {
            o.append(cryptoName("aes", "hw.optional.arm.FEAT_AES"));
            o.append(cryptoName("pmull", "hw.optional.arm.FEAT_PMULL"));
            o.append(cryptoName("sha256", "hw.optional.arm.FEAT_SHA256"));
        }
        o.appendCString("    .text\n");
        return o;
    }

    String* cryptoName(u8* which, u8* feat)
    {
        String* o = String.withFormat("___xc_crypto_%s:\n", which);
        String* f = String.withCString(feat);
        for (u32 i = (u32)0; i <= f.byteLength(); i = i + (u32)1) {
            u32 c = i < f.byteLength() ? (u32)f.byteAt(i) : (u32)0;
            o.append(String.withFormat("    .byte 0x%02X\n", c));
        }
        return o;
    }

    // AES rounds on blocks v0..v(nb-1) with the keys v<from>..v<to>: AESE
    // then AESMC for each key, block by block (each pair fuses).
    String* aesRounds(u32 nb, u32 from, u32 to)
    {
        String* o = new String();
        for (u32 k = from; k <= to; k = k + (u32)1)
            for (u32 b = (u32)0; b < nb; b = b + (u32)1)
                o.append(String.withFormat("    aese v%u.16b, v%u.16b\n    aesmc v%u.16b, v%u.16b\n", b, k, b, b));
        return o;
    }

    // Encrypt blocks v0..v(nb-1) under the schedule in v16-v30: 14 rounds
    // from v16, 12 from v18, 10 from v20 (w1 the rounds; public, so a branch
    // on it is fine). The last two keys are always v29 (AESE without
    // AESMC) and v30 (EOR).
    String* aesBlocks(u32 nb, u8* L)
    {
        String* o = String.withFormat("    cmp w1, #12\n    b.lo Lxcaes_%s10\n    b.eq Lxcaes_%s12\n", L, L);
        o.append(aesRounds(nb, (u32)16, (u32)17));
        o.append(String.withFormat("Lxcaes_%s12:\n", L));
        o.append(aesRounds(nb, (u32)18, (u32)19));
        o.append(String.withFormat("Lxcaes_%s10:\n", L));
        o.append(aesRounds(nb, (u32)20, (u32)28));
        for (u32 b = (u32)0; b < nb; b = b + (u32)1)
            o.append(String.withFormat("    aese v%u.16b, v29.16b\n", b));
        for (u32 b = (u32)0; b < nb; b = b + (u32)1)
            o.append(String.withFormat("    eor v%u.16b, v%u.16b, v30.16b\n", b, b));
        return o;
    }

    // Clear the vector registers v<from>..v<to>.
    String* cryptoClear(u32 from, u32 to)
    {
        String* o = new String();
        for (u32 r = from; r <= to; r = r + (u32)1)
            o.append(String.withFormat("    eor v%u.16b, v%u.16b, v%u.16b\n", r, r, r));
        return o;
    }

    // aes_ctr(x0 roundKeys, w1 rounds, x2 counter, x3 src, x4 dst, w5 blocks):
    // the FIPS 197 byte schedule into v16-v30 (as aesBlocks wants it); the
    // counter in v31 with each 32-bit lane in host order (REV32), so the
    // last lane steps by ADD of v6 = {0, 0, 0, 1}, mod 2^32, and REV32 gives
    // each block. Four blocks at a time, then one; every block's source is
    // read before its output is written, so src == dst is fine. The next
    // counter is stored back.
    String* cryptoAesCtrKernel(void)
    {
        String* o = new String();
        o.appendCString("\n// crypto kernel: AES-CTR\n    .p2align 2\n___xc_k_aes_ctr:\n"
                        "    cbz w5, Lxcaes_ret\n"
                        "    ldr q31, [x2]\n    rev32 v31.16b, v31.16b\n"
                        "    mov w10, #1\n    dup v6.4s, w10\n    eor v7.16b, v7.16b, v7.16b\n"
                        "    ext v6.16b, v7.16b, v6.16b, #4\n"
                        "    cmp w1, #12\n    b.lo Lxcaes_k10\n    b.eq Lxcaes_k12\n"
                        "    ldp q16, q17, [x0], #32\nLxcaes_k12:\n    ldp q18, q19, [x0], #32\nLxcaes_k10:\n"
                        "    ldp q20, q21, [x0], #32\n    ldp q22, q23, [x0], #32\n    ldp q24, q25, [x0], #32\n"
                        "    ldp q26, q27, [x0], #32\n    ldp q28, q29, [x0], #32\n    ldr q30, [x0]\n"
                        "    cmp w5, #4\n    b.lo Lxcaes_tail\nLxcaes_four:\n");
        for (u32 b = (u32)0; b < (u32)4; b = b + (u32)1)
            o.append(String.withFormat("    rev32 v%u.16b, v31.16b\n    add v31.4s, v31.4s, v6.4s\n", b));
        o.append(aesBlocks((u32)4, "f"));
        o.appendCString("    ldp q4, q5, [x3]\n    eor v0.16b, v0.16b, v4.16b\n    eor v1.16b, v1.16b, v5.16b\n"
                        "    ldp q4, q5, [x3, #32]\n    eor v2.16b, v2.16b, v4.16b\n    eor v3.16b, v3.16b, v5.16b\n"
                        "    add x3, x3, #64\n    stp q0, q1, [x4]\n    stp q2, q3, [x4, #32]\n    add x4, x4, #64\n"
                        "    sub w5, w5, #4\n    cmp w5, #4\n    b.hs Lxcaes_four\n"
                        "Lxcaes_tail:\n    cbz w5, Lxcaes_end\nLxcaes_one:\n"
                        "    rev32 v0.16b, v31.16b\n    add v31.4s, v31.4s, v6.4s\n");
        o.append(aesBlocks((u32)1, "o"));
        o.appendCString("    ldr q4, [x3], #16\n    eor v0.16b, v0.16b, v4.16b\n    str q0, [x4], #16\n"
                        "    subs w5, w5, #1\n    b.ne Lxcaes_one\n"
                        "Lxcaes_end:\n    rev32 v31.16b, v31.16b\n    str q31, [x2]\n");
        o.append(cryptoClear((u32)0, (u32)7));
        o.append(cryptoClear((u32)16, (u32)31));
        o.appendCString("Lxcaes_ret:\n    ret\n");
        return o;
    }

    // ghash(x0 hTable, x1 y, x2 data, w3 blocks): y = (y ^ block) * H for each
    // block. RBIT on each byte turns GCM's bit order into the plain one (the
    // vector's bit i is the coefficient of x^i), where PMULL is the
    // polynomial product: four of them give the 256-bit product p3:p2:p1:p0
    // of 64-bit words (v5 = p3:p2, v4 = p1:p0). Modulo
    // x^128 + x^7 + x^2 + x + 1, x^128 is 0x87: p3 * 0x87 folds into p2:p1,
    // then p2 * 0x87 into p1:p0. Y stays in the plain order between blocks.
    String* cryptoGhashKernel(void)
    {
        String* o = new String();
        o.appendCString("\n// crypto kernel: GHASH\n    .p2align 2\n___xc_k_ghash:\n"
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
                        "    rbit v0.16b, v0.16b\n    str q0, [x1]\n");
        o.append(cryptoClear((u32)0, (u32)5));
        o.append(cryptoClear((u32)16, (u32)17));
        o.appendCString("Lxcgh_ret:\n    ret\n");
        return o;
    }

    // One scan: the largest (and, signed, the smallest) value of a matrix.
    String* smeIntScan(u8* L, u8* lab, u8* rows, u8* cols, u8* base, u8* ld, bool signedK)
    {
        String* o = new String();
        o.appendCString("    mov x10, #0\n");
        o.append(String.withFormat("%s%sr:\n    mul x15, x10, %s\n    add x15, %s, x15, lsl #2\n    mov x12, #0\n", L, lab, ld, base));
        o.append(String.withFormat("%s%sc:\n    whilelt p0.s, x12, %s\n    ld1w {z0.s}, p0/z, [x15, x12, lsl #2]\n", L, lab, cols));
        if (signedK)
            o.appendCString("    smax z4.s, p0/m, z4.s, z0.s\n    smin z5.s, p0/m, z5.s, z0.s\n");
        else
            o.appendCString("    umax z4.s, p0/m, z4.s, z0.s\n");
        o.append(String.withFormat("    add x12, x12, x9\n    cmp x12, %s\n    b.lo %s%sc\n", cols, L, lab));
        o.append(String.withFormat("    add x10, x10, #1\n    cmp x10, %s\n    b.lo %s%sr\n", rows, L, lab));
        return o;
    }

    String* smeGemmIntKernel(bool signedK)
    {
        u8* T = signedK ? "i32" : "u32";
        u8* L = signedK ? "Lsmei32_" : "Lsmeu32_";
        u8* MOPA = signedK ? "smopa" : "umopa";
        String* o = smeGemmEntry(T, L, false);
        // SME2 (the 16-bit form) too, before streaming mode: sysctlbyname cannot
        // be called from inside it
        o.appendCString("    adrp x8, ___xt_sme2_state@PAGE\n    ldrb w9, [x8, ___xt_sme2_state@PAGEOFF]\n");
        o.append(String.withFormat("    cbnz w9, %sknown2\n", L));
        o.append(smeProbe("sme2"));
        o.append(String.withFormat("%sknown2:\n", L));
        o.append(smeGemmBounds(L, (i32)2));
        // One buffer: A's panel (Kq rows of 2 vectors) then all of B packed (Kq
        // rows of N words), sized for the 16-bit form's Kq = (K + 1) / 2, the
        // larger. None when K == 0 (nothing is read).
        o.append(String.withFormat("%sgo:\n    mov x28, #0\n    cbz x24, %sgo2\n", L, L));
        o.append(String.withFormat("    add x8, x24, #1\n    lsr x8, x8, #1\n    rdsvl x0, #2\n    mul x0, x0, x8\n"
                                   "    mul x1, x8, x23\n    add x0, x0, x1, lsl #2\n    bl _malloc\n    cbz x0, %sret\n    mov x28, x0\n", L));
        // K == 0: nothing to scan or pack; Kq = 0 and the loop writes zeros
        o.append(String.withFormat("%sgo2:\n    smstart\n    cntw x9\n    cbnz x24, %sscan\n    mov x26, #0\n    b %smainb\n%sscan:\n", L, L, L, L));
        // ── the width: the largest (and, signed, the smallest) value in A and B ──
        if (signedK)
            o.appendCString("    mov w8, #0x80000000\n    dup z4.s, w8\n    mvn w8, w8\n    dup z5.s, w8\n");
        else
            o.appendCString("    mov z4.s, #0\n");
        o.append(smeIntScan(L, "sa", "x22", "x24", "x19", "x25", signedK));
        o.append(smeIntScan(L, "sb", "x24", "x23", "x20", "x26", signedK));
        o.appendCString("    ptrue p5.s\n    mov x1, x26\n");   // ldb, kept for the packing of B
        if (signedK) {
            o.appendCString("    smaxv s0, p5, z4.s\n    sminv s1, p5, z5.s\n    fmov w10, s0\n    fmov w11, s1\n");
            o.append(String.withFormat("    cmp w10, #127\n    b.gt %swide\n    cmn w11, #128\n    b.ge %spathb\n%swide:\n", L, L, L));
        } else {
            o.append(String.withFormat("    umaxv s0, p5, z4.s\n    fmov w10, s0\n    cmp w10, #256\n    b.lo %spathb\n", L));
        }
        // 16-bit values: SME2's two-way form
        o.append(String.withFormat("    adrp x8, ___xt_sme2_state@PAGE\n    ldrb w8, [x8, ___xt_sme2_state@PAGEOFF]\n    cmp w8, #1\n    b.ne %sfail\n", L));
        if (signedK)
            o.append(String.withFormat("    mov w8, #32767\n    cmp w10, w8\n    b.gt %sfail\n    mov w8, #-32768\n    cmp w11, w8\n    b.lt %sfail\n", L, L));
        else
            o.append(String.withFormat("    cmp w10, #0x10000\n    b.hs %sfail\n", L));
        o.appendCString("    add x26, x24, #1\n    lsr x26, x26, #1\n    rdsvl x17, #2\n    madd x16, x17, x26, x28\n    mov x10, #0\n");
        o.append(smeIntPackB(L, "h", signedK));
        o.append(String.withFormat("    b %smainh\n", L));
        // 8-bit values: four to a word
        o.append(String.withFormat("%spathb:\n    add x26, x24, #3\n    lsr x26, x26, #2\n    rdsvl x17, #2\n    madd x16, x17, x26, x28\n    mov x10, #0\n", L));
        o.append(smeIntPackB(L, "b", signedK));
        o.append(smeIntMainLoop(L, "b", MOPA));
        o.append(smeIntMainLoop(L, "h", MOPA));
        o.append(smeGemmExit(L, "fail"));
        return o;
    }

    // The 64-bit integer SME matrix kernel (u64 and i64 nests). Text identical
    // to the reference's xtArm64SmeGemmI64Kernel:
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
    String* smeI64Loads(void)
    {
        return String.withCString("    whilelt p6.d, x8, x24\n    ld1d {z0.d}, p6/z, [x15]\n"
                "    add x16, x8, x9\n    whilelt p6.d, x16, x24\n    ld1d {z1.d}, p6/z, [x15, x9, lsl #3]\n"
                "    add x11, x15, x9, lsl #4\n    add x16, x16, x9\n    whilelt p6.d, x16, x24\n    ld1d {z2.d}, p6/z, [x11]\n"
                "    add x16, x16, x9\n    whilelt p6.d, x16, x24\n    ld1d {z3.d}, p6/z, [x11, x9, lsl #3]\n"
                "    uzp1 z0.s, z0.s, z1.s\n    uzp1 z1.s, z2.s, z3.s\n    uzp1 z0.h, z0.h, z1.h\n");
    }

    String* smeI64MainLoop(u8* L, u8* MOPA)
    {
        String* o = new String();
        o.append(String.withFormat("%smain:\n    rdsvl x17, #2\n    mov x10, #0\n", L));
        // Row predicates at the input width: 4 bits (halves) per row of the
        // 64-bit tile; ld1d and st1d read the first of each group.
        o.append(String.withFormat("%si:\n    lsl x8, x10, #2\n    lsl x14, x22, #2\n    whilelt p0.h, x8, x14\n    add x8, x8, x9, lsl #2\n    whilelt p3.h, x8, x14\n    mov x12, #0\n", L));
        o.append(String.withFormat("%st:\n    cmp x12, x26\n    b.hs %std\n    whilelt p2.d, x12, x26\n    zero {za2.d, za3.d}\n", L, L));
        o.appendCString("    sub x14, x22, x10\n    cmp x14, x9\n    csel x14, x14, x9, lo\n");
        o.appendCString("    lsl x8, x12, #2\n    madd x15, x10, x25, x8\n    add x15, x19, x15, lsl #3\n    mov w13, #0\n");
        o.append(String.withFormat("%sa:\n", L));
        o.append(smeI64Loads());
        o.appendCString("    mova za2h.d[w13, 0], p2/m, z0.d\n");
        o.append(String.withFormat("    add x15, x15, x25, lsl #3\n    add w13, w13, #1\n    cmp x13, x14\n    b.lo %sa\n", L));
        o.append(String.withFormat("    add x11, x10, x9\n    cmp x11, x22\n    b.hs %stc0\n", L));
        o.appendCString("    sub x14, x22, x11\n    cmp x14, x9\n    csel x14, x14, x9, lo\n");
        o.appendCString("    madd x15, x11, x25, x8\n    add x15, x19, x15, lsl #3\n    mov w13, #0\n");
        o.append(String.withFormat("%sa2:\n", L));
        o.append(smeI64Loads());
        o.appendCString("    mova za3h.d[w13, 0], p2/m, z0.d\n");
        o.append(String.withFormat("    add x15, x15, x25, lsl #3\n    add w13, w13, #1\n    cmp x13, x14\n    b.lo %sa2\n", L));
        o.append(String.withFormat("%stc0:\n    sub x14, x26, x12\n    cmp x14, x9\n    csel x14, x14, x9, lo\n    madd x15, x12, x17, x28\n    mov w13, #0\n", L));
        o.append(String.withFormat("%stc:\n    st1d {za2v.d[w13, 0]}, p0, [x15]\n    st1d {za3v.d[w13, 0]}, p3, [x15, x9, lsl #3]\n", L));
        o.append(String.withFormat("    add x15, x15, x17\n    add w13, w13, #1\n    cmp x13, x14\n    b.lo %stc\n", L));
        o.append(String.withFormat("    add x12, x12, x9\n    b %st\n", L));
        o.append(String.withFormat("%std:\n    mov x11, #0\n%sj:\n    lsl x8, x11, #2\n    lsl x14, x23, #2\n    whilelt p1.h, x8, x14\n    add x8, x8, x9, lsl #2\n    whilelt p4.h, x8, x14\n"
                         "    zero {za0.d, za1.d, za2.d, za3.d}\n", L, L));
        o.append(String.withFormat("    cbz x26, %sst\n    mov x15, x28\n    add x16, x20, x11, lsl #3\n    mov x12, #0\n", L));
        o.append(String.withFormat("%skk:\n    ld1d {z0.d}, p0/z, [x15]\n    ld1d {z2.d}, p3/z, [x15, x9, lsl #3]\n    ld1d {z1.d}, p1/z, [x16]\n"
                         "    ld1d {z3.d}, p4/z, [x16, x9, lsl #3]\n", L));
        o.append(String.withFormat("    %s za0.d, p0/m, p1/m, z0.h, z1.h\n    %s za1.d, p3/m, p1/m, z2.h, z1.h\n", MOPA, MOPA));
        o.append(String.withFormat("    %s za2.d, p0/m, p4/m, z0.h, z3.h\n    %s za3.d, p3/m, p4/m, z2.h, z3.h\n", MOPA, MOPA));
        o.append(String.withFormat("    add x15, x15, x17\n    add x16, x16, x23, lsl #3\n    add x12, x12, #1\n    cmp x12, x26\n    b.lo %skk\n", L));
        o.append(String.withFormat("%sst:\n    sub x14, x22, x10\n    cmp x14, x9\n    csel x14, x14, x9, lo\n", L));
        o.appendCString("    madd x15, x10, x27, x11\n    add x15, x21, x15, lsl #3\n    mov w13, #0\n");
        o.append(String.withFormat("%ss:\n    st1d {za0h.d[w13, 0]}, p1, [x15]\n    st1d {za2h.d[w13, 0]}, p4, [x15, x9, lsl #3]\n", L));
        o.append(String.withFormat("    add x15, x15, x27, lsl #3\n    add w13, w13, #1\n    cmp x13, x14\n    b.lo %ss\n", L));
        o.append(String.withFormat("    add x8, x10, x9\n    cmp x8, x22\n    b.hs %sjn\n", L));
        o.appendCString("    sub x14, x22, x8\n    cmp x14, x9\n    csel x14, x14, x9, lo\n");
        o.appendCString("    madd x15, x8, x27, x11\n    add x15, x21, x15, lsl #3\n    mov w13, #0\n");
        o.append(String.withFormat("%ss2:\n    st1d {za1h.d[w13, 0]}, p1, [x15]\n    st1d {za3h.d[w13, 0]}, p4, [x15, x9, lsl #3]\n", L));
        o.append(String.withFormat("    add x15, x15, x27, lsl #3\n    add w13, w13, #1\n    cmp x13, x14\n    b.lo %ss2\n", L));
        o.append(String.withFormat("%sjn:\n    add x11, x11, x9, lsl #1\n    cmp x11, x23\n    b.lo %sj\n", L, L));
        o.append(String.withFormat("    add x10, x10, x9, lsl #1\n    cmp x10, x22\n    b.lo %si\n    b %sok\n", L, L));
        return o;
    }

    String* smeI64PackB(u8* L, bool signedK)
    {
        // Bq[kq][j] = the 4 rows of B at kq, a row to a half; rows past K read
        // as zeros (whilelt against a bound of 0). ldb is in x1.
        String* o = new String();
        o.append(String.withFormat("%spb:\n    lsl x12, x10, #2\n    mul x14, x12, x1\n    add x14, x20, x14, lsl #3\n    add x15, x14, x1, lsl #3\n"
                         "    add x0, x15, x1, lsl #3\n    add x3, x0, x1, lsl #3\n", L));
        o.appendCString("    add x8, x12, #1\n    cmp x8, x24\n    csel x2, x23, xzr, lo\n    add x8, x12, #2\n    cmp x8, x24\n    csel x4, x23, xzr, lo\n"
                         "    add x8, x12, #3\n    cmp x8, x24\n    csel x5, x23, xzr, lo\n    mov x11, #0\n");
        o.append(String.withFormat("%spbj:\n    whilelt p1.d, x11, x23\n    ld1d {z0.d}, p1/z, [x14, x11, lsl #3]\n"
                         "    whilelt p2.d, x11, x2\n    ld1d {z1.d}, p2/z, [x15, x11, lsl #3]\n"
                         "    whilelt p2.d, x11, x4\n    ld1d {z2.d}, p2/z, [x0, x11, lsl #3]\n"
                         "    whilelt p2.d, x11, x5\n    ld1d {z3.d}, p2/z, [x3, x11, lsl #3]\n", L));
        if (signedK)
            o.appendCString("    and z0.d, z0.d, #0xffff\n    and z1.d, z1.d, #0xffff\n    and z2.d, z2.d, #0xffff\n    and z3.d, z3.d, #0xffff\n");
        o.appendCString("    lsl z1.d, z1.d, #16\n    lsl z2.d, z2.d, #32\n    lsl z3.d, z3.d, #48\n"
                         "    orr z0.d, z0.d, z1.d\n    orr z2.d, z2.d, z3.d\n    orr z0.d, z0.d, z2.d\n");
        o.append(String.withFormat("    st1d {z0.d}, p1, [x16, x11, lsl #3]\n    add x11, x11, x9\n    cmp x11, x23\n    b.lo %spbj\n", L));
        o.append(String.withFormat("    add x16, x16, x23, lsl #3\n    add x10, x10, #1\n    cmp x10, x26\n    b.lo %spb\n", L));
        o.appendCString("    rdsvl x17, #2\n    madd x20, x17, x26, x28\n");
        return o;
    }

    // One scan of the 64-bit kernel: the largest (and, signed, the smallest)
    // value of a matrix.
    String* smeI64Scan(u8* L, u8* lab, u8* rows, u8* cols, u8* base, u8* ld, bool signedK)
    {
        String* o = new String();
        o.appendCString("    mov x10, #0\n");
        o.append(String.withFormat("%s%sr:\n    mul x15, x10, %s\n    add x15, %s, x15, lsl #3\n    mov x12, #0\n", L, lab, ld, base));
        o.append(String.withFormat("%s%sc:\n    whilelt p0.d, x12, %s\n    ld1d {z0.d}, p0/z, [x15, x12, lsl #3]\n", L, lab, cols));
        if (signedK)
            o.appendCString("    smax z4.d, p0/m, z4.d, z0.d\n    smin z5.d, p0/m, z5.d, z0.d\n");
        else
            o.appendCString("    umax z4.d, p0/m, z4.d, z0.d\n");
        o.append(String.withFormat("    add x12, x12, x9\n    cmp x12, %s\n    b.lo %s%sc\n", cols, L, lab));
        o.append(String.withFormat("    add x10, x10, #1\n    cmp x10, %s\n    b.lo %s%sr\n", rows, L, lab));
        return o;
    }

    String* smeGemmI64Kernel(bool signedK)
    {
        u8* T = signedK ? "i64" : "u64";
        u8* L = signedK ? "Lsmei64_" : "Lsmeu64_";
        u8* MOPA = signedK ? "smopa" : "umopa";
        String* o = smeGemmEntry(T, L, false);
        // FEAT_SME_I16I64 too, before streaming mode
        o.appendCString("    adrp x8, ___xt_smei64_state@PAGE\n    ldrb w9, [x8, ___xt_smei64_state@PAGEOFF]\n");
        o.append(String.withFormat("    cbnz w9, %sknown2\n", L));
        o.append(smeProbe("smei64"));
        o.append(String.withFormat("%sknown2:\n    mov w0, #0\n    cmp w9, #1\n    b.ne %sret\n", L, L));
        o.append(smeGemmBounds(L, (i32)3));
        // One buffer: A's panel (Kq rows of 2 vectors) then B packed (Kq rows of
        // N doublewords). None when K == 0.
        o.append(String.withFormat("%sgo:\n    mov x28, #0\n    cbz x24, %sgo2\n", L, L));
        o.append(String.withFormat("    add x8, x24, #3\n    lsr x8, x8, #2\n    rdsvl x0, #2\n    mul x0, x0, x8\n"
                         "    mul x1, x8, x23\n    add x0, x0, x1, lsl #3\n    bl _malloc\n    cbz x0, %sret\n    mov x28, x0\n", L));
        o.append(String.withFormat("%sgo2:\n    smstart\n    cntd x9\n    cbnz x24, %sscan\n    mov x26, #0\n    b %smain\n%sscan:\n", L, L, L, L));
        // ── the largest (and, signed, the smallest) value in A and B ──
        if (signedK)
            o.appendCString("    mov x8, #1\n    lsl x8, x8, #63\n    dup z4.d, x8\n    mvn x8, x8\n    dup z5.d, x8\n");
        else
            o.appendCString("    mov z4.d, #0\n");
        o.append(smeI64Scan(L, "sa", "x22", "x24", "x19", "x25", signedK));
        o.append(smeI64Scan(L, "sb", "x24", "x23", "x20", "x26", signedK));
        o.appendCString("    ptrue p5.d\n    mov x1, x26\n");   // ldb, kept for the packing of B
        if (signedK)
        {
            o.appendCString("    smaxv d0, p5, z4.d\n    sminv d1, p5, z5.d\n    fmov x10, d0\n    fmov x11, d1\n");
            o.append(String.withFormat("    mov x8, #32767\n    cmp x10, x8\n    b.gt %sfail\n    mov x8, #-32768\n    cmp x11, x8\n    b.lt %sfail\n", L, L));
        }
        else
        {
            o.append(String.withFormat("    umaxv d0, p5, z4.d\n    fmov x10, d0\n    cmp x10, #0x10000\n    b.hs %sfail\n", L));
        }
        o.appendCString("    add x26, x24, #3\n    lsr x26, x26, #2\n    rdsvl x17, #2\n    madd x16, x17, x26, x28\n    mov x10, #0\n");
        o.append(smeI64PackB(L, signedK));
        o.append(smeI64MainLoop(L, MOPA));
        o.append(smeGemmExit(L, "fail"));
        return o;
    }

    void emitFunction(IRFunc* fn)
    {
        _fn = fn;
        // A `.L` label is file-scoped in Mach-O but the counter is per
        // function, exactly as the original's per-function context makes it.
        _labelCounter = (u32)0;
        computeLaneGroups(fn);
        allocateVectorRegisters(fn);
        collectDefs(fn);            // _defOf/_useCount/_maxOutStack; computeAddrFold reads defOf
        computeAddrFold(fn);        // liveness must see the folds, so this first
        findFixedPointConverts(fn); // likewise: the fused convert's source is read at the divide
        buildSlots(fn);             // colouring runs liveness, so it runs AFTER the folds
        computeNoWrap(fn);          // needs defOf, which computeAddrFold built
        scanUses(fn);
        computeIntervals(fn);
        _linearStart = new Map();
        Array* lsKeys = _start.allKeys();
        for (u32 q = (u32)0; q < lsKeys.count(); q = q + (u32)1)
            _linearStart.set((Hashable*)lsKeys.get(q), _start.get((Hashable*)lsKeys.get(q)));
        loopExtendStarts(fn);       // register homing needs the loop-aware
                                    // intervals too, not just slot colouring (bug 203)
        assignRegisters(fn);
        computeFusions(fn);         // after allocation, as the original does

        // The callee-save area sits just past the value slots, so value-slot
        // offsets (and therefore AddrOf addresses) are unchanged by homing. A
        // function that homes nothing keeps a byte-identical frame.
        // Reserve x28 as a high frame base when the frame outgrows sp-relative
        // slot addressing. base = ceil((frame - 16380) / 4096) * 4096 so that
        // [base, base+16380] covers the top of the frame and the setup stays a
        // single `add x28, sp, #N, lsl #12`. It joins _savedRegs, so the save
        // area sizes itself and every epilogue restores it.
        // The vector allocator's v8-v15 (a function with no float scalars):
        // their d halves are callee-saved. After every GP and FP home, so the
        // order (GP, then d8..d15) is the one homing sorts to; before x28.
        // Here rather than in homing, which returns early for some functions
        // (inline asm). As the reference.
        for (u32 r = (u32)8; r <= (u32)15; r = r + (u32)1) {
            String* d = String.withFormat("d%u", r);
            if (_vecCalleeUsed.get((Hashable*)d) != (Object*)0 && !hasStr(_savedRegs, d))
                _savedRegs.add((Object*)d);
        }
        // An asm block's `: clobbers(...)` (#834): the callee-saved registers
        // it names join the save area, in the order homing sorts to (x19..x28,
        // then d8..d15), so the prologue saves them and every epilogue
        // restores them. As the reference.
        i64 clob = asmClobberMask(fn);
        if (clob != (i64)0) {
            if ((clob >> (i64)18) != (i64)0)
                unsupported(String.withCString("inline asm clobbers(...) names an x86-64 register"));
            Array* sorted = new Array();
            for (u32 r = (u32)19; r <= (u32)28; r = r + (u32)1) {
                String* x = String.withFormat("x%u", r);
                if (hasStr(_savedRegs, x) || ((clob >> (i64)(r - (u32)19)) & (i64)1) != (i64)0)
                    sorted.add((Object*)x);
            }
            for (u32 r = (u32)8; r <= (u32)15; r = r + (u32)1) {
                String* d = String.withFormat("d%u", r);
                if (hasStr(_savedRegs, d) || ((clob >> (i64)(r + (u32)2)) & (i64)1) != (i64)0)
                    sorted.add((Object*)d);
            }
            for (u32 i = (u32)0; i < _savedRegs.count(); i = i + (u32)1)
                if (!hasStr(sorted, (String*)_savedRegs.get(i)))
                    sorted.add(_savedRegs.get(i));
            _savedRegs = sorted;
        }
        _frameBase = (u32)0;
        if (_frame > (u32)16380) {
            u32 base = ((_frame - (u32)16380 + (u32)4095) / (u32)4096) * (u32)4096;
            if ((clob & ((i64)1 << (i64)9)) != (i64)0)
                unsupported(String.withCString("inline asm clobbers(x28) in a function whose frame needs x28 as its base"));
            if ((base >> (u32)12) <= (u32)4095) {
                _frameBase = base;
                _savedRegs.add((Object*)String.withCString("x28"));
            }
        }
        _saveAreaOffset = _valueSlotEnd;
        if (_savedRegs.count() > (u32)0) {
            u32 end = _saveAreaOffset + (u32)8 * _savedRegs.count();
            _frame = (end + (u32)15) & ~(u32)15;
            if (_frame < (u32)16) _frame = (u32)16;
        }

        collectMsFn(fn);        // after allocation: homes and saves are decided,
                                //   and _saveAreaOffset is assigned just above
        emitPrologue(fn);
        // A loop head is a block some later (or the same) block branches
        // back to, as the x86-64 back end finds it; each is aligned to
        // 2^_loopAlign bytes when the row says (5 on Apple's cores).
        Array* head = new Array();
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            head.add((Object*)Number.with((u32)0));
        for (u32 bi = (u32)0; _loopAlign != (u32)0 && bi < fn.blocks().count(); bi = bi + (u32)1)
            {
            IRBlock* pb = (IRBlock*)fn.blocks().get(bi);
            if (pb.term() == (IRInsn*)0)
                continue;
            for (u32 q = (u32)0; q < pb.term().ops().count(); q = q + (u32)1)
                {
                IROperand* o = (IROperand*)pb.term().ops().get(q);
                if (o.kind() != (u8)OPK_BLOCK || o.blk() == (IRBlock*)0)
                    continue;
                for (u32 hb = (u32)0; hb <= bi; hb = hb + (u32)1)
                    if ((IRBlock*)fn.blocks().get(hb) == o.blk())
                        head.set(hb, (Object*)Number.with((u32)1));
                }
            }
        _coldStubs = String.withCString("");
        _innerBody = innermostLoopBodies(fn);
        ehPrepare(fn);
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            {
            if (((Number*)head.get(b)).asU32() != (u32)0)
                _out.appendFormat("    .p2align %u\n", _loopAlign);
            _nextBB = b + (u32)1 < fn.blocks().count() ? (IRBlock*)fn.blocks().get(b + (u32)1) : (IRBlock*)0;
            emitBlock(fn, (IRBlock*)fn.blocks().get(b));
            }
        _nextBB = (IRBlock*)0;
        _out.append(_coldStubs);
        _coldStubs = String.withCString("");
        ehFinish();
    }

    // The checked-build parameter map (private:docs/Design/memory-safety.md). Collected
    // only when the module references _xt_check_bounds — decided from the
    // MODULE, not from a flag, for the same reason atomic ARC is: this back end
    // has two callers and a flag plumbed to one is a decision the other gets
    // wrong.
    Array* _msFns;          // of MsFn@, or 0 when this is not a checked build
    Array* _simdNames;      // the dispatched functions (float dispatch), in module order

    u32 _saveAreaOffset;
    u32 _canaryOff;     // the stack canary's slot, or 0 when the frame has none
    u32 _canaryN;       // the next check's label number
    u32 _ditOff;        // a `:constantTime` function's saved PSTATE.DIT slot, or 0 (#1040)
    u32 _ditN;          // the next DIT guard's label number
    bool _scrubFrame;   // the frame is zeroed before each return (#1605)
    u32 _scrubN;        // the next frame scrub's loop label number
    String* _fnName;    // the function being emitted, for its labels

    // The frame byte range a taken address could reach; [lo, hi). Outside it, a
    // slot nothing loads really is dead.
    u32 _aliasLo;
    u32 _aliasHi;

    // Base offset held in x28 for a frame too large for sp-relative slot
    // access, or 0 when unused. x28 is in no home pool (homes are x19-x27 and
    // x10-x14; x9 stages, x15-x17 scratch, x8 the indirect result), so it is
    // reserved as a second frame base covering the TOP of the frame, where the
    // scalar value slots sit once large aggregates are laid out first.
    u32 _frameBase;

    // The Mach-O underscore convention: a C stub linking against `add` finds
    // `_add`.
    void emitPrologue(IRFunc* fn)
    {
        _out.appendFormat(".globl _%s\n", fn.name().cString());
        // Every function on a 64-byte line (2026-10-18): placed on 16, a
        // function's hot loops moved against the cache lines whenever code
        // ahead of it changed size (sieve: 8% slower in 0.85 than in 0.8, from
        // identical code). On 64: sieve -10%, sort_small and array_map -2%,
        // the rest of the suite within noise.
        _out.appendFormat(".p2align 6\n_%s:\n", fn.name().cString());
        // -g: the prologue belongs to the function's first line, not to
        // whatever line the previous function ended on.
        Array* dbgFiles = IRDbg.files();
        for (u32 fi = (u32)0; fi < dbgFiles.count(); fi = fi + (u32)1)
            _out.appendFormat("    .file %lu \"%s\"\n", fi + (u32)1, ((String*)dbgFiles.get(fi)).cString());
        bool haveLoc = fn.hasDbg();
        u32 lf = fn.dbgFile();
        u32 ll = fn.dbgLine();
        u32 lc = fn.dbgCol();
        if (!haveLoc) {
            for (u32 b = (u32)0; b < fn.blocks().count() && !haveLoc; b = b + (u32)1) {
                IRBlock* blk = (IRBlock*)fn.blocks().get(b);
                for (u32 k = (u32)0; k < blk.insns().count(); k = k + (u32)1) {
                    IRInsn* di = (IRInsn*)blk.insns().get(k);
                    if (di.hasDbg()) {
                        haveLoc = true;
                        lf = di.dbgFile(); ll = di.dbgLine(); lc = di.dbgCol();
                        break;
                    }
                }
            }
        }
        // C/C++ input without a line here (a wrapper xcc writes, a build
        // without -g): the frame for the unwind tables all the same.
        if (!haveLoc && gArm64EhTables)
            _out.appendFormat("    .xc_frame %lu\n", _frame - _maxOutStack);
        if (haveLoc) {
            _out.appendFormat("    .loc %lu %lu %lu\n", lf + (u32)1, ll, lc);
            // -g: the frame, and each variable's slot, for the debug
            // information. Both are given from x29 (DWARF register 29), which a
            // debugger restores in every frame: x29 sits `fpAbove` bytes above
            // sp, and the caller's sp (the call frame) is the frame size above sp.
            u32 fpAbove = _maxOutStack;
            _out.appendFormat("    .xc_frame %lu\n", _frame - fpAbove);
            for (u32 pi = (u32)0; pi < fn.pinned().count(); pi = pi + (u32)1) {
                IRPinned* pl = (IRPinned*)fn.pinned().get(pi);
                if (pl.srcName() == (String*)0) continue;
                _out.appendFormat("    %s \"%s\" 29 %ld \"%s\"\n",
                                  pl.isParam() ? ".xc_param" : ".xc_var", pl.srcName().cString(),
                                  (i64)slotOf(pl.val()) - (i64)fpAbove, pl.ty().cString());
            }
        }
        _lastDbg = false;
        // The pre-indexed `stp [sp, #-N]!` immediate caps at 504 bytes; a
        // larger frame adjusts sp separately.
        if (_maxOutStack == (u32)0) {
            if (_frame <= (u32)504) {
                _out.appendFormat("    stp x29, x30, [sp, #-%lu]!\n", _frame);
            } else {
                emitSpAdjust(_frame, true);
                _out.appendCString("    stp x29, x30, [sp]\n");
            }
            _out.appendCString("    mov x29, sp\n");
        } else {
            // The outgoing-argument area sits at [sp, #0 .. maxOutStack); the
            // frame record goes above it.
            emitSpAdjust(_frame, true);
            if (_maxOutStack <= (u32)504) {
                _out.appendFormat("    stp x29, x30, [sp, #%lu]\n", _maxOutStack);
            } else {
                _out.appendFormat("    add x9, sp, #%lu\n", _maxOutStack);
                _out.appendCString("    stp x29, x30, [x9]\n");
            }
            _out.appendFormat("    add x29, sp, #%lu\n", _maxOutStack);
        }
        // Stow the incoming x8 before any argument marshal or body code can
        // clobber it.
        if (_sretSaveOffset != (u32)0)
            _out.appendFormat("    str x8, %s\n",
                              spMemForOff(_sretSaveOffset, String.withCString("x8")).cString());
        emitCalleeSaves(false);
        // C/C++ input: where each callee-saved register (and x29/x30) sits,
        // as offsets from the call frame (the caller's sp, sp + frame), for
        // the unwind tables. DWARF numbers: x0-x30 0-30, v0-v31 64-95.
        if (gArm64EhTables) {
            String* sv = String.withFormat("    .xc_saves 29:%ld 30:%ld", (i64)_maxOutStack - (i64)_frame,
                                           (i64)_maxOutStack + (i64)8 - (i64)_frame);
            for (u32 si = (u32)0; si < _savedRegs.count(); si = si + (u32)1) {
                String* r = (String*)_savedRegs.get(si);
                i64 rn = (i64)0;
                for (u32 ci = (u32)1; ci < r.byteLength(); ci = ci + (u32)1)
                    rn = rn * (i64)10 + (i64)(r.byteAt(ci) - (u8)'0');
                if (isFPReg(r)) rn = rn + (i64)64;
                sv.appendFormat(" %ld:%ld", rn, (i64)(_saveAreaOffset + (u32)8 * si) - (i64)_frame);
            }
            sv.appendCString("\n");
            _out.append(sv);
        }
        // x28 is saved above; point it at the high frame base now sp is final.
        // Everything from here to the epilogue's restore may address slots
        // through it — expandStagedSlots keys off exactly this line.
        if (_frameBase != (u32)0)
            _out.appendFormat("    add x28, sp, #%lu, lsl #12\n", _frameBase >> (u32)12);
        _fnName = fn.name();
        if (_canaryOff != (u32)0)
            {
            _out.appendCString("    adrp x16, ___xt_stack_guard@PAGE\n");
            _out.appendCString("    ldr x16, [x16, ___xt_stack_guard@PAGEOFF]\n");
            _out.appendFormat("    str x16, %s\n", spMemForOff(_canaryOff, String.withCString("x16")).cString());
            }
        // FEAT_DIT, data independent timing, for a `:constantTime` function
        // (#1040, rule 6): where the CPU has it (the runtime's start sets
        // __xt_has_dit), the caller's DIT is saved and DIT set. The test is on
        // the CPU, not on data. x16 and x17 are free until the parameters are
        // spilled. As the reference.
        if (_ditOff != (u32)0)
            {
            _ditN = _ditN + (u32)1;
            _out.appendCString("    adrp x16, ___xt_has_dit@PAGE\n");
            _out.appendCString("    ldrb w16, [x16, ___xt_has_dit@PAGEOFF]\n");
            _out.appendFormat("    cbz w16, L%s_dit_%lu\n", _fnName.cString(), _ditN);
            _out.appendCString("    mrs x16, DIT\n");
            _out.appendFormat("    str x16, %s\n", spMemForOff(_ditOff, String.withCString("x17")).cString());
            _out.appendCString("    msr DIT, #1\n");
            _out.appendFormat("L%s_dit_%lu:\n", _fnName.cString(), _ditN);
            }
        spillParams(fn);
    }

    void emitSpAdjust(u32 mag, bool grow)
    {
        String* mnem = String.withCString(grow ? "sub" : "add");
        if (mag <= (u32)4095) {
            _out.appendFormat("    %s sp, sp, #%lu\n", mnem.cString(), mag);
        } else {
            // movz/movk, not `mov #imm`: the magnitude is built 16 bits at a
            // time in the x-form so a frame past 64 KB survives.
            _out.appendFormat("    movz x9, #%lu\n", mag & (u32)$FFFF);
            if ((mag >> (u32)16) != (u32)0)
                _out.appendFormat("    movk x9, #%lu, lsl #16\n", (mag >> (u32)16) & (u32)$FFFF);
            _out.appendFormat("    %s sp, sp, x9\n", mnem.cString());
        }
    }

    // Saved before the parameter spill: a parameter may be homed in one of
    // these registers, and overwriting it first would lose the caller's value.
    void emitCalleeSaves(bool restore)
    {
        String* pair = String.withCString(restore ? "ldp" : "stp");
        String* one  = String.withCString(restore ? "ldr" : "str");
        u32 n = _savedRegs.count();
        u32 i = (u32)0;
        while (i < n) {
            String* r0 = (String*)_savedRegs.get(i);
            u32 off = _saveAreaOffset + (u32)8 * i;
            bool r0fp = isFPReg(r0);
            // Two adjacent registers of the same bank pair into one stp/ldp,
            // which the pre-indexed form can only reach within 504 bytes.
            if (i + (u32)1 < n && off <= (u32)504) {
                String* r1 = (String*)_savedRegs.get(i + (u32)1);
                if (isFPReg(r1) == r0fp) {
                    _out.appendFormat("    %s %s, %s, [sp, #%lu]\n", pair.cString(),
                                      r0.cString(), r1.cString(), off);
                    i = i + (u32)2;
                    continue;
                }
            }
            // Past the pair range — and, in a big frame, possibly past the
            // single scaled range (the save area sits ABOVE the value slots).
            if (off <= (u32)32760) {
                _out.appendFormat("    %s %s, [sp, #%lu]\n", one.cString(), r0.cString(), off);
            } else {
                if ((off & (u32)$FFF) == (u32)0 && (off >> (u32)12) <= (u32)4095) {
                    _out.appendFormat("    add x9, sp, #%lu, lsl #12\n", off >> (u32)12);
                } else {
                    _out.appendFormat("    mov w9, #%lu\n", off & (u32)$FFFF);
                    if (off > (u32)$FFFF)
                        _out.appendFormat("    movk w9, #%lu, lsl #16\n", off >> (u32)16);
                    _out.appendCString("    add x9, sp, x9\n");
                }
                _out.appendFormat("    %s %s, [x9]\n", one.cString(), r0.cString());
            }
            i = i + (u32)1;
        }
    }

    static bool isFPReg(String* r)
    {
        return r.hasPrefix(String.withCString("d")) || r.hasPrefix(String.withCString("s"));
    }

    // AAPCS64: integer and pointer parameters arrive in x0..x7, floats in the
    // independent v0..v7 bank. The last parameter is the Mem phantom — it has a
    // slot but no register, so it is skipped.
    void spillParams(IRFunc* fn)
    {
        u32 n = fn.params().count();
        u32 user = n;
        if (n > (u32)0 && isMemTy(((IRValue*)fn.params().get(n - (u32)1)).ty()))
            user = n - (u32)1;
        // `abi: sret` (C's hidden result pointer): the first parameter is
        // x8, and the rest are laid out from x0 as if it were not there. It
        // is taken last, once the others have left x0..x7 (its home may be
        // one of them).
        u32 first = (u32)0;
        if (fn.sretParam() && user > (u32)0)
            first = (u32)1;
        Array* types = new Array();
        // A float-dispatch clone (`m1$fp16`) has no symbol of its own: its
        // callers call the base, and the base's symbol carries the half marks
        // the arguments were packed by. Read from the clone's own name, a half
        // on the stack was taken as four bytes and every later one was read
        // from the wrong place. As the reference.
        String* hn = fn.simdBaseName() != (String*)0 ? fn.simdBaseName() : fn.name();
        IRSymbol* hs = (_aapcs64Abi || first != (u32)0) ? (IRSymbol*)0 : symbolNamed(hn);
        for (u32 i = first; i < user; i = i + (u32)1)
            types.add(halfAt(hs, i) ? (Object*)String.withCString("H16") : (Object*)((IRValue*)fn.params().get(i)).ty());
        // A parameter that arrived on the stack lives in the CALLER's outgoing
        // area, which sits just above this frame — hence the frameSize bias.
        Array* offs = offsetsForTypes(types, (u32)0);
        u32 gp = (u32)0;
        u32 fp = (u32)0;
        for (u32 i = first; i < user; i = i + (u32)1) {
            IRValue* p = (IRValue*)fn.params().get(i);
            String* t = p.ty();
            i32 so = ((Number*)offs.get(i - first)).asI32();
            if (CgCommon.isFloatTy(t)) {
                if (so >= (i32)0) {
                    String* sc = fregName((u32)16, t);
                    // A packed half (halfAt) loads its two bytes, zero-extended.
                    String* ld = halfAt(hs, i) ? String.withCString("h16") : sc;
                    _out.appendFormat("    ldr %s, %s\n", ld.cString(),
                                      spMemForOff(_frame + (u32)so, ld).cString());
                    storeReg(sc, p);
                    continue;
                }
                if (fp >= (u32)8) continue;
                storeReg(fregName(fp, t), p);
                fp = fp + (u32)1;
                continue;
            }
            if (isAggTy(t)) {
                // Mirrors the caller's marshal exactly, so a struct or HFA
                // parameter round-trips intact.
                if (so >= (i32)0) {
                    // Overflowed the register bank: the whole aggregate
                    // arrived on the stack, in the caller's outgoing area just
                    // above this frame. Copy it into the param's own slot
                    // (bug 20/21).
                    u32 asz = aggSize(layoutOf(t));
                    emitSpAddr(_frame + (u32)so, String.withCString("x16"));
                    emitAggCopy(asz, slotOf(p), true);
                    continue;
                }
                IRLayout* l = layoutOf(t);
                bool dbl = false;
                u32 hfa = aggHFA(l, &dbl);
                if (hfa > (u32)0) {
                    if (fp + hfa > (u32)8) { unsupported(String.withCString("param:AggStack")); continue; }
                    for (u32 k = (u32)0; k < hfa; k = k + (u32)1) {
                        String* r = String.withCString(dbl ? "d" : "s");
                        r.appendFormat("%lu", fp + k);
                        storeSlotOffset(p, (dbl ? (u32)8 : (u32)4) * k, r);
                    }
                    fp = fp + hfa;
                } else {
                    u32 nregs = gpRegsForAgg(t);
                    if (gp + nregs > (u32)8) { unsupported(String.withCString("param:AggStack")); continue; }
                    for (u32 k = (u32)0; k < nregs; k = k + (u32)1) {
                        String* r = String.withCString("x");
                        r.appendFormat("%lu", gp + k);
                        storeSlotOffset(p, (u32)8 * k, r);
                    }
                    gp = gp + nregs;
                }
                continue;
            }
            bool x = needsXReg(t);
            if (so >= (i32)0) {
                String* sc = String.withCString(x ? "x9" : "w9");
                // Darwin packs a stacked argument at its own size, so a bool
                // or a byte is read as one byte and a 16-bit one as two (#845):
                // a word load took in the bytes after it, and at an odd offset
                // past 255 had no encoding. Canonicalised below as before.
                // A narrow load's scaled offset reaches 4095 (a byte) or 8190
                // (a halfword); past that the address is formed first.
                u32 nb = IRType.bytes(t);
                u32 po = _frame + (u32)so;
                if (nb == (u32)1 || nb == (u32)2) {
                    u8* ld = nb == (u32)1 ? "ldrb" : "ldrh";
                    if (po <= (u32)4095 * nb)
                        _out.appendFormat("    %s %s, [sp, #%lu]\n", ld, sc.cString(), po);
                    else {
                        emitSpAddr(po, String.withCString("x16"));
                        _out.appendFormat("    %s %s, [x16]\n", ld, sc.cString());
                    }
                } else
                    _out.appendFormat("    ldr %s, %s\n", sc.cString(), spMemForOff(po, sc).cString());
                if (!x) canonicalise(sc, t);
                storeReg(sc, p);
                continue;
            }
            if (gp >= (u32)8) continue;
            String* r = String.withCString(x ? "x" : "w");
            r.appendFormat("%lu", gp);
            // An incoming narrow integer is canonicalised to its own range here
            // rather than at every read.
            if (!x) canonicalise(r, t);
            storeReg(r, p);
            gp = gp + (u32)1;
        }
        if (first == (u32)1)
            storeReg(String.withCString("x8"), (IRValue*)fn.params().get((u32)0));
    }

    // -g: the line the last `.loc` named (file -1 = none yet, this function).
    bool _lastDbg;
    u32 _lastDbgFile;
    u32 _lastDbgLine;

    // -g: a `.loc` before the first instruction of each new source line (the
    // assembler turns them into the line table). Only on a change, because a
    // directive is a barrier to the text peepholes.
    void emitLoc(IRInsn* n)
    {
        if (!n.hasDbg()) return;
        if (_lastDbg && n.dbgLine() == _lastDbgLine && n.dbgFile() == _lastDbgFile) return;
        _out.appendFormat("    .loc %lu %lu %lu\n", n.dbgFile() + (u32)1, n.dbgLine(), n.dbgCol());
        _lastDbg = true;
        _lastDbgFile = n.dbgFile();
        _lastDbgLine = n.dbgLine();
    }

    // A block: its label, then its instructions and terminator.
    void emitBlock(IRFunc* fn, IRBlock* bb)
    {
        _bb = bb;
        _out.appendFormat("L%s_%s:\n", fn.name().cString(), bb.name().cString());
        for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1) {
            emitLoc((IRInsn*)bb.insns().get(i));
            emitInsn(fn, (IRInsn*)bb.insns().get(i));
        }
        if (bb.term() != (IRInsn*)0) {
            emitLoc(bb.term());
            emitInsn(fn, bb.term());
        }
    }

    IRBlock* _bb;               // the block currently being emitted
    u32      _labelCounter;     // .Lpc_N, for the split phi-copy paths
    u32      _valueSlotEnd;     // where the value slots stop and the saves begin
    u32      _sretSaveOffset;   // the stowed x8 indirect-result pointer, or 0

    void emitInsn(IRFunc* fn, IRInsn* n)
    {
        // A FieldAddr/ElementAddr folded into a Load/Store's addressing mode,
        // or a zero constant that stores as wzr, is never emitted on its own.
        if (n.res() != (IRValue*)0 && inMap(_foldedAddr, n.res())) return;
        // An ICmp fused into its block's CondBranch is emitted there instead.
        if (n.res() != (IRValue*)0 && inMap(_fusedCmps, n.res())) return;
        // A bit test's And is tbz/tbnz at the branch, unless the fusions made
        // the And a site or subsumed its x: then it is emitted, and the branch
        // compares as before.
        if (n.res() != (IRValue*)0 && inMap(_btAnds, n.res())) {
            if (btStillValid(n)) return;
            dropBitTest(n);
        }
        // A def subsumed by a fused consumer is never emitted; a fusion SITE
        // emits the combined form in place of its own opcode.
        if (n.res() != (IRValue*)0 && inMap(_fusedAway, n.res())) return;
        // A lane group's scalar loads and member broadcasts (its leader loads all four).
        if (n.res() != (IRValue*)0 && inMap(_laneSkip, n.res())) return;
        // A constant splat the vector allocator gave no register is made where
        // it is read (vecRematBefore), not here.
        // A spilled vector is loaded where it is read and stored where it is
        // defined, through the same scratch registers.
        if ((_vRemat != (Map*)0 && _vRemat.count() > (u32)0) || (_vSpill != (Map*)0 && _vSpill.count() > (u32)0)) {
            if (n.res() != (IRValue*)0 && inMap(_vRemat, n.res())) return;
            Array* made = vecRematBefore(n);
            IRValue* sv = n.res() != (IRValue*)0 && inMap(_vSpill, n.res()) ? n.res() : (IRValue*)0;
            if (sv != (IRValue*)0) {
                if (_vScratch < _vScratchLo) {
                    Stdio.printf("xcc-cg-arm64: error: vector register pressure "
                                 "exceeded the 14-register pool (v18-v31) in '%s'\n", fn.name().cString());
                    Process.exit((i32)1);
                }
                String* name = String.withCString("v");
                name.appendFormat("%lu", _vScratch);
                _vecReg.set((Hashable*)sv, (Object*)name);
                made.add((Object*)sv);
            }
            emitInsn1(fn, n);
            if (sv != (IRValue*)0)
                _out.appendFormat("    str q%lu, [sp, #%lu]\n", _vScratch, ((Number*)_vSpill.get((Hashable*)sv)).asU32());
            vecRematAfter(made);
            return;
        }
        emitInsn1(fn, n);
    }

    void emitInsn1(IRFunc* fn, IRInsn* n)
    {
        if (n.res() != (IRValue*)0 && _fuseKind.get((Hashable*)n.res()) != (Object*)0)
            { emitFused(n); return; }
        // The dispatch is split across four routines by kind of instruction.
        // (The split was first made for a 16 KB frame limit that is gone: a
        // large frame is reached through x28.)
        u16 op = n.opc();
        if (dispatchCore(n, op)) return;
        if (dispatchMemory(n, op)) return;
        if (dispatchRuntime(n, op)) return;
        if (dispatchFloat(n, op)) return;
        if (dispatchVector(n, op)) return;
        unsupported(n.op());
    }

    // Control flow, integer arithmetic, comparisons, casts.
    bool dispatchCore(IRInsn* n, u16 op)
    {
        if (op == opConst)  { emitConst(n);  return true; }
        if (op == opPhi)    { return true; }   // edge copies
        if (op == opReturn) { emitReturn(n); return true; }
        if (op == opBranch)     { emitBranch(n); return true; }
        if (op == opCondBranch) { emitCondBranch(n); return true; }
        if (op == opICmp)   { emitICmp(n);   return true; }
        if (op == opSelect) { emitSelect(n); return true; }
        if (op == opNeg)    { emitUnary(n, String.withCString("neg")); return true; }
        if (op == opNot)    { emitUnary(n, String.withCString("mvn")); return true; }
        if (op == opUnreachable) { _out.appendCString("    brk #0\n"); return true; }
        if (op == opInvoke)      { emitInvoke(n); return true; }
        if (op == opResume)      { emitResume(n); return true; }
        if (op == opLandingPad)  { emitLandingPad(n); return true; }
        if (op == opEhSelector)  {
            if (_ehSelDone == (Map*)0 || _ehSelDone.get((Hashable*)n) == (Object*)0)
                storeReg(String.withCString("w1"), n.res());
            return true;
        }
        if (op == opEhTypeId)    { emitEhTypeId(n); return true; }
        if (op == opSExt || op == opZExt
         || op == opTrunc || op == opBitcast)
            { emitCast(n); return true; }
        String* mn = intBinOpMnemonic(op);
        if (mn != (String*)0) { emitBinOp(n, mn); return true; }
        if (op == opSRem || op == opURem)
            { emitRem(n); return true; }
        return false;
    }

    // Memory, address arithmetic, pointer casts, direct calls.
    bool dispatchMemory(IRInsn* n, u16 op)
    {
        if (op == opLoad || op == opLoadVolatile)
            { emitLoad(n); return true; }
        if (op == opStore || op == opStoreVolatile)
            { emitStore(n); return true; }
        if (op == opVaStart)     { emitVaStart(n); return true; }
        if (op == opVaArg)       { emitVaArg(n);   return true; }
        if (op == opCall
         || op == opCallBanked
         || op == opCallCloaked) { emitCall(n); return true; }
        if (op == opAddrOf)      { emitAddrOf(n); return true; }
        if (op == opFieldAddr)   { emitFieldAddr(n); return true; }
        if (op == opElementAddr) { emitElementAddr(n); return true; }
        if (op == opIntToPtr)    { emitIntToPtr(n); return true; }
        if (op == opPtrToInt)    { emitPtrToInt(n); return true; }
        if (op == opAggBuild)   { emitAggBuild(n); return true; }
        if (op == opAggExtract) { emitAggExtract(n); return true; }
        if (op == opAtomicRMW || op == opCmpXchg || op == opAtomicLoad
         || op == opAtomicStore || op == opFence) {
            // Bracketed as an asm body is, out of the text peepholes'
            // sight: they read operand 0 as the one written, and an LSE
            // ldadd writes its second (and cas reads its first).
            _out.appendCString("    // inline asm\n");
            if (op == opAtomicRMW) emitAtomicRmw(n);
            else if (op == opCmpXchg) emitCmpXchg(n);
            else if (op == opAtomicLoad) emitAtomicLoad(n);
            else if (op == opAtomicStore) emitAtomicStore(n);
            else emitFence(n);
            _out.appendCString("    // end inline asm\n");
            return true;
        }
        if (op == opMemCopy) { emitMemHelper(n, String.withCString("_memcpy"), true); return true; }
        if (op == opMemSet)  { emitMemHelper(n, String.withCString("_memset"), false); return true; }
        return false;
    }

    // ARC, vtables, indirect calls, downcasts, inline asm, banking.
    bool dispatchRuntime(IRInsn* n, u16 op)
    {
        if (op == opRetain)  { emitRetain(n); return true; }
        if (op == opRelease || op == opAutorelease)
            { emitRelease(n); return true; }
        if (op == opWeakRegister)
            { emitWeakCall(n, String.withCString("__xtc_weak_register"), (u32)2, false); return true; }
        if (op == opWeakUnregister)
            { emitWeakCall(n, String.withCString("__xtc_weak_unregister"), (u32)1, false); return true; }
        if (op == opWeakLoad)
            { emitWeakCall(n, String.withCString("__xtc_weak_load"), (u32)1, true); return true; }
        if (op == opVTblLoad)     { emitVTblLoad(n); return true; }
        if (op == opVTblDispatch) { emitVTblDispatch(n); return true; }
        if (op == opProtoLoad)    { emitProtoLoad(n); return true; }
        if (op == opProtoDispatch) { emitProtoDispatch(n); return true; }
        if (op == opCallIndirect)  { emitCallIndirect(n); return true; }
        if (op == opClassDowncast
         || op == opClassDowncastFailable) { emitDowncast(n); return true; }
        if (op == opAsm)     { emitAsm(n); return true; }
        // The IR carries banking intent so the 6502 target can act on it; a
        // single flat address space has nothing to do.
        if (op == opBankSelectFor
         || op == opBankSave
         || op == opBankRestore) { _out.appendCString("    nop\n"); return true; }
        return false;
    }

    bool dispatchFloat(IRInsn* n, u16 op)
    {
        if (op == opFAdd) { emitFBin(n, String.withCString("fadd")); return true; }
        if (op == opFSub) { emitFBin(n, String.withCString("fsub")); return true; }
        if (op == opFMul) { emitFBin(n, String.withCString("fmul")); return true; }
        if (op == opFDiv) { emitFBin(n, String.withCString("fdiv")); return true; }
        if (op == opFNeg)  { emitFUnary(n, String.withCString("fneg")); return true; }
        if (op == opFSqrt) { emitFUnary(n, String.withCString("fsqrt")); return true; }
        if (op == opFCmp)  { emitFCmp(n); return true; }
        if (op == opSIToFp || op == opUIToFp)
            { emitIntToFp(n); return true; }
        if (op == opFpToSI || op == opFpToUI)
            { emitFpToInt(n); return true; }
        if (op == opFpExt || op == opFpTrunc)
            { emitFpConvert(n); return true; }
        return false;
    }

    // The integer binaries that are one AArch64 instruction, or null when the
    // opcode is not one of them.
    static String* intBinOpMnemonic(u16 op)
    {
        if (op == opAdd)  return String.withCString("add");
        if (op == opSub)  return String.withCString("sub");
        if (op == opMul)  return String.withCString("mul");
        if (op == opSDiv) return String.withCString("sdiv");
        if (op == opUDiv) return String.withCString("udiv");
        if (op == opAnd)  return String.withCString("and");
        if (op == opOr)   return String.withCString("orr");
        if (op == opXor)  return String.withCString("eor");
        if (op == opShl)  return String.withCString("lsl");
        if (op == opLShr) return String.withCString("lsr");
        if (op == opAShr) return String.withCString("asr");
        return (String*)0;
    }

    void emitBinOp(IRInsn* n, String* mnem)
    {
        if (n.res() == (IRValue*)0 || n.ops().count() < (u32)2) { unsupported(n.op()); return; }
        if (emitMagicDivide(n)) return;
        // A small constant addend folds into the imm12 form rather than being
        // materialised into a register first.
        u16 op = n.opc();
        bool addsub = op == opAdd || op == opSub;
        i32 k = (i32)0;
        bool isShiftImm = op == opShl || op == opLShr
                       || op == opAShr;
        bool isLogic = op == opAnd || op == opOr
                    || op == opXor;
        u32 dw = width(n.res().ty()) == (u32)8 ? (u32)64 : (u32)32;
        i32 ksh = (i32)0;
        if (addsub && imm12Shifted((IROperand*)n.ops().get((u32)1), &ksh)) {
            String* ar = operandReg((IROperand*)n.ops().get((u32)0), scratchName((u32)16, n.res().ty()));
            String* dr = resultReg(n.res(), scratchName((u32)16, n.res().ty()));
            _out.appendFormat("    %s %s, %s, #%ld, lsl #12\n", mnem.cString(), dr.cString(),
                              ar.cString(), ksh);
            canonicaliseUnlessProven(dr, n.res());
            storeReg(dr, n.res());
            return;
        }
        // A constant shift count belongs in the instruction, not a register:
        // its own type is narrow, so the register path materialised it, homed
        // it to a frame slot and zero-extended it — four instructions for one
        // operand. Range is the DESTINATION width.
        if (isShiftImm && shiftCountConst((IROperand*)n.ops().get((u32)1), &k)
         && k >= (i32)0 && (u32)k < dw) {
            String* ar = operandReg((IROperand*)n.ops().get((u32)0), scratchName((u32)16, n.res().ty()));
            String* dr = resultReg(n.res(), scratchName((u32)16, n.res().ty()));
            // A narrow signed value sits sign-extended in its w register, so
            // a logical shift zero-extends it to the type's width first, as
            // the register-count form below does (C's `(uint8_t)b >> 4` read
            // from clang's `lshr i8`: 0x80 shifted 0xFFFFFF80 and indexed far
            // past a 16-entry table).
            if (op == opLShr && isSignedTy(n.res().ty())
                && width(n.res().ty()) < (u32)4 && ar.hasPrefix(String.withCString("w"))) {
                _out.appendFormat("    %s w16, %s\n", width(n.res().ty()) == (u32)1 ? "uxtb" : "uxth", ar.cString());
                ar = String.withCString("w16");
            }
            _out.appendFormat("    %s %s, %s, #%ld\n", mnem.cString(), dr.cString(), ar.cString(), k);
            canonicaliseUnlessProven(dr, n.res());
            storeReg(dr, n.res());
            return;
        }
        // A bitmask constant encodes into and/orr/eor directly.
        if (isLogic) {
            i32 lk = (i32)0;
            if (imm12Operand((IROperand*)n.ops().get((u32)1), &lk) || true) {
                i64 lv = (i64)0;
                bool have = false;
                IROperand* ro = (IROperand*)n.ops().get((u32)1);
                if (ro.kind() == (u8)OPK_IMMI) { lv = ro.imm(); have = true; }
                else if (ro.kind() == (u8)OPK_USE) {
                    Object* d = _defOf.get((Hashable*)ro.val());
                    if (d != (Object*)0) {
                        IRInsn* dn = (IRInsn*)d;
                        if (dn.isOp(opConst) && dn.ops().count() >= 1) {
                            IROperand* a0 = (IROperand*)dn.ops().get((u32)0);
                            if (a0.kind() == (u8)OPK_IMMI) { lv = a0.imm(); have = true; }
                        }
                    }
                }
                if (have && logicalImm((u64)lv, dw)) {
                    u64 msk = dw == (u32)64 ? ~(u64)0 : (u64)$FFFF_FFFF;
                    String* ar = operandReg((IROperand*)n.ops().get((u32)0), scratchName((u32)16, n.res().ty()));
                    String* dr = resultReg(n.res(), scratchName((u32)16, n.res().ty()));
                    // Decimal, not hex: the two compilers must emit the same
                    // TEXT, and their printf implementations pad %llx
                    // differently — `#0x7` against `#0x0000000000000007`.
                    _out.appendFormat("    %s %s, %s, #%llu\n", mnem.cString(), dr.cString(),
                                      ar.cString(), (u64)lv & msk);
                    canonicaliseUnlessProven(dr, n.res());
                    storeReg(dr, n.res());
                    return;
                }
            }
        }
        if (addsub && imm12Operand((IROperand*)n.ops().get((u32)1), &k)) {
            String* ar = operandReg((IROperand*)n.ops().get((u32)0), scratchName((u32)16, n.res().ty()));
            String* dr = resultReg(n.res(), scratchName((u32)16, n.res().ty()));
            _out.appendFormat("    %s %s, %s, #%ld\n", mnem.cString(), dr.cString(),
                              ar.cString(), k);
            canonicaliseUnlessProven(dr, n.res());
            storeReg(dr, n.res());
            return;
        }
        // The scratches are named at the RESULT's width. Hard-coded w16/w17,
        // a 64-bit operand living in a slot was loaded with `ldr w16` and then
        // used as `mul x21, w16, x10` — an invalid mixed-width form, and four
        // bytes of an eight-byte value. Only slot-resident operands hit this;
        // a homed one is already named through homeView, which is why the
        // arithmetic fixtures passed while this was wrong.
        String* a = operandReg((IROperand*)n.ops().get((u32)0), scratchName((u32)16, n.res().ty()));
        String* b = operandReg((IROperand*)n.ops().get((u32)1), scratchName((u32)17, n.res().ty()));
        String* d = resultReg(n.res(), scratchName((u32)16, n.res().ty()));
        // A SHIFT names its count in the DESTINATION's width: `lsr x0, x1, x2`,
        // never `lsr x0, x1, w2`. The count's own type is narrow (u8), so a
        // homed count arrives as `w19` and the pair assembles only because our
        // own assembler used to be lax about it — clang rejects it outright.
        // Move it into the X scratch, which also zeroes the top half, exactly
        // what a 0..63 count wants.
        bool isShift = op == opShl
                    || op == opLShr
                    || op == opAShr;
        if (isShift && d.hasPrefix(String.withCString("x"))
                    && b.hasPrefix(String.withCString("w"))) {
            _out.appendFormat("    mov w17, %s\n", b.cString());
            b = String.withCString("x17");
        }
        // A LOGICAL right shift of a narrow SIGNED value must shift the value,
        // not the register. A narrow value is kept sign-extended in its w
        // register (canonicalise), so `lsr` on i16 -28820 shifted 0xFFFF8F6C
        // and pulled the extension bits down. Zero-extend to the type's width
        // first. `>>` on a signed type is an AShr, so the only producer of this
        // shape is the rotate expansion in the lowering — which is why every
        // i16/i8 rotate disagreed with the other back ends while u16/u32 were
        // right.
        if (op == opLShr && isSignedTy(n.res().ty())
            && width(n.res().ty()) < (u32)4
            && a.hasPrefix(String.withCString("w"))) {
            _out.appendFormat("    %s w16, %s\n",
                              width(n.res().ty()) == (u32)1 ? "uxtb" : "uxth",
                              a.cString());
            a = String.withCString("w16");
        }
        _out.appendFormat("    %s %s, %s, %s\n", mnem.cString(), d.cString(),
                          a.cString(), b.cString());
        canonicaliseUnlessProven(d, n.res());
        storeReg(d, n.res());
    }

    // Skip the uxtb/uxth when the no-wrap analysis proved the result cannot
    // overflow its width: masked and unmasked are the same value, and the mask
    // is off the loop-carried critical path.
    void canonicaliseUnlessProven(String* reg, IRValue* res)
    {
        if (_noCanon.get((Hashable*)res) != (Object*)0) return;
        canonicalise(reg, res.ty());
    }

    // ── Division by a constant → a reciprocal multiply ───────────────────
    //
    // udiv/sdiv are slow, and a divisor known at compile time can be replaced
    // by a multiply-high and a couple of shifts (Granlund-Montgomery). True
    // for every input by construction, not approximately.
    bool emitMagicDivide(IRInsn* n)
    {
        u16 op = n.opc();
        bool uns = op == opUDiv || op == opURem;
        bool sgn = op == opSDiv || op == opSRem;
        if (!uns && !sgn) return false;
        i64 dC64 = constDivisor(n);
        u32 W = width(n.res().ty()) * (u32)8;
        // 64 bits (#309): umulh/smulh give the high half directly.
        if (W == (u32)64) {
            if (uns) {
                if (dC64 < (i64)2 || ((u64)dC64 & ((u64)dC64 - (u64)1)) == (u64)0) return false;
                emitMagicUnsigned64(n, (u64)dC64);
                return true;
            }
            u64 ad64 = dC64 < (i64)0 ? (u64)0 - (u64)dC64 : (u64)dC64;
            if (ad64 < (u64)2 || (ad64 & (ad64 - (u64)1)) == (u64)0) return false;
            emitMagicSigned64(n, dC64);
            return true;
        }
        i32 dC = (i32)dC64;
        if (dC == (i32)0) return false;
        if (uns) {
            u32 d = (u32)dC;
            if (d < (u32)2 || (d & (d - (u32)1)) == (u32)0) return false;   // a power of two is a shift
            if (W != (u32)8 && W != (u32)16 && W != (u32)32) return false;
            emitMagicUnsigned(n, d, W);
            return true;
        }
        u32 ad = (u32)(dC < (i32)0 ? -dC : dC);
        if (W != (u32)32 || ad < (u32)2 || (ad & (ad - (u32)1)) == (u32)0) return false;
        emitMagicSigned(n, dC);
        return true;
    }

    void emitMagicUnsigned(IRInsn* n, u32 d, u32 W)
    {
        u32 M = (u32)0;
        u32 addIndicator = (u32)0;
        u32 sh = (u32)0;
        CgCommon.magicU(d, W, &M, &addIndicator, &sh);
        bool isDiv = n.isOp(opUDiv);
        String* x = operandReg((IROperand*)n.ops().get((u32)0), String.withCString("w16"));
        String* dst = resultReg(n.res(), String.withCString("w16"));
        emitImm32(M, String.withCString("w17"));
        // t = mulhu(x, M) = (x*M) >> W, in w15.
        _out.appendFormat("    umull x15, %s, w17\n", x.cString());
        _out.appendFormat("    lsr x15, x15, #%lu\n", W);
        String* q = isDiv ? dst : String.withCString("w15");
        if (addIndicator == (u32)0) {
            _out.appendFormat("    lsr %s, w15, #%lu\n", q.cString(), sh);
        } else {
            // The magic overflowed W bits, so the quotient is
            // t + ((x - t) >> 1), then shifted by s-1.
            _out.appendFormat("    sub w17, %s, w15\n", x.cString());
            _out.appendCString("    lsr w17, w17, #1\n");
            _out.appendCString("    add w15, w15, w17\n");
            _out.appendFormat("    lsr %s, w15, #%lu\n", q.cString(), sh - (u32)1);
        }
        if (!isDiv) {                       // r = x - q*d
            emitImm32(d, String.withCString("w17"));
            _out.appendFormat("    msub %s, %s, w17, %s\n", dst.cString(), q.cString(), x.cString());
        }
        canonicaliseUnlessProven(dst, n.res());
        storeReg(dst, n.res());
    }

    void emitMagicSigned(IRInsn* n, i32 d)
    {
        i32 M = (i32)0;
        u32 sh = (u32)0;
        CgCommon.magicS(d, &M, &sh);
        bool isDiv = n.isOp(opSDiv);
        String* x = operandReg((IROperand*)n.ops().get((u32)0), String.withCString("w16"));
        String* dst = resultReg(n.res(), String.withCString("w16"));
        emitImm32((u32)M, String.withCString("w17"));
        // q = mulhs(x, M) = (x*M) >>s 32, in w15.
        _out.appendFormat("    smull x15, %s, w17\n", x.cString());
        _out.appendCString("    asr x15, x15, #32\n");
        // The magic's sign disagreeing with the divisor's means the high part
        // came out one x short (or long) — correct it before the shift.
        if (d > (i32)0 && M < (i32)0) _out.appendFormat("    add w15, w15, %s\n", x.cString());
        if (d < (i32)0 && M > (i32)0) _out.appendFormat("    sub w15, w15, %s\n", x.cString());
        _out.appendFormat("    asr w15, w15, #%lu\n", sh);
        String* q = isDiv ? dst : String.withCString("w15");
        _out.appendFormat("    add %s, w15, w15, lsr #31\n", q.cString());   // + the sign bit
        if (!isDiv) {
            emitImm32((u32)d, String.withCString("w17"));
            _out.appendFormat("    msub %s, %s, w17, %s\n", dst.cString(), q.cString(), x.cString());
        }
        canonicaliseUnlessProven(dst, n.res());
        storeReg(dst, n.res());
    }

    // rem = a - (a / b) * b. Register 15 is the quotient scratch — never a
    // home — and it is named at the RESULT's width: a 64-bit remainder needs
    // `sdiv x15`, and `sdiv w15, x10, x11` is a mixed-width form clang rejects.
    void emitRem(IRInsn* n)
    {
        if (n.res() == (IRValue*)0 || n.ops().count() < (u32)2) { unsupported(n.op()); return; }
        if (emitMagicDivide(n)) return;
        String* a = operandReg((IROperand*)n.ops().get((u32)0), scratchName((u32)16, n.res().ty()));
        String* b = operandReg((IROperand*)n.ops().get((u32)1), scratchName((u32)17, n.res().ty()));
        String* d = resultReg(n.res(), scratchName((u32)16, n.res().ty()));
        String* dv = String.withCString(
            n.isOp(opSRem) ? "sdiv" : "udiv");
        String* q = scratchName((u32)15, n.res().ty());
        _out.appendFormat("    %s %s, %s, %s\n", dv.cString(), q.cString(),
                          a.cString(), b.cString());
        _out.appendFormat("    msub %s, %s, %s, %s\n", d.cString(), q.cString(),
                          b.cString(), a.cString());
        canonicalise(d, n.res().ty());
        storeReg(d, n.res());
    }

    // The divisor as a compile-time constant, looking through the ZExt/SExt/
    // Trunc of a Const that the lowering emits for a widened literal. Zero when
    // there isn't one (a zero divisor would trap anyway, so it is safe as the
    // "no constant" answer).
    i64 constDivisor(IRInsn* n)
    {
        IROperand* dv = (IROperand*)n.ops().get((u32)1);
        if (dv.kind() == (u8)OPK_IMMI) return dv.imm();
        if (dv.kind() != (u8)OPK_USE) return (i64)0;
        i64 c = (i64)0;
        return CgCommon.constThrough(_defOf, dv.val(), &c, (u32)0) ? c : (i64)0;
    }

    // A 64-bit pattern into an x-register: movz, then movk for each non-zero
    // higher 16 bits.
    void emitImm64(u64 bits, String* reg)
    {
        _out.appendFormat("    movz %s, #%llu\n", reg.cString(), bits & (u64)$FFFF);
        for (u32 k = (u32)1; k < (u32)4; k = k + (u32)1) {
            u64 c = (bits >> (u64)(k * (u32)16)) & (u64)$FFFF;
            if (c != (u64)0) _out.appendFormat("    movk %s, #%llu, lsl #%lu\n", reg.cString(), c, k * (u32)16);
        }
    }

    // Unsigned 64-bit division by a constant (#309): the 32-bit form with
    // umulh for the high half of the product.
    void emitMagicUnsigned64(IRInsn* n, u64 d)
    {
        u64 M = (u64)0;
        u32 addIndicator = (u32)0;
        u32 sh = (u32)0;
        CgCommon.magicU64(d, &M, &addIndicator, &sh);
        bool isDiv = n.isOp(opUDiv);
        String* x = operandReg((IROperand*)n.ops().get((u32)0), String.withCString("x16"));
        String* dst = resultReg(n.res(), String.withCString("x16"));
        emitImm64(M, String.withCString("x17"));
        _out.appendFormat("    umulh x15, %s, x17\n", x.cString());
        String* q = isDiv ? dst : String.withCString("x15");
        if (addIndicator == (u32)0) {
            _out.appendFormat("    lsr %s, x15, #%lu\n", q.cString(), sh);
        } else {
            _out.appendFormat("    sub x17, %s, x15\n", x.cString());
            _out.appendCString("    lsr x17, x17, #1\n");
            _out.appendCString("    add x15, x15, x17\n");
            _out.appendFormat("    lsr %s, x15, #%lu\n", q.cString(), sh - (u32)1);
        }
        if (!isDiv) {
            emitImm64(d, String.withCString("x17"));
            _out.appendFormat("    msub %s, %s, x17, %s\n", dst.cString(), q.cString(), x.cString());
        }
        storeReg(dst, n.res());
    }

    // Signed 64-bit division by a constant (#309), with smulh.
    void emitMagicSigned64(IRInsn* n, i64 d)
    {
        i64 M = (i64)0;
        u32 sh = (u32)0;
        CgCommon.magicS64(d, &M, &sh);
        bool isDiv = n.isOp(opSDiv);
        String* x = operandReg((IROperand*)n.ops().get((u32)0), String.withCString("x16"));
        String* dst = resultReg(n.res(), String.withCString("x16"));
        emitImm64((u64)M, String.withCString("x17"));
        _out.appendFormat("    smulh x15, %s, x17\n", x.cString());
        if (d > (i64)0 && M < (i64)0) _out.appendFormat("    add x15, x15, %s\n", x.cString());
        if (d < (i64)0 && M > (i64)0) _out.appendFormat("    sub x15, x15, %s\n", x.cString());
        _out.appendFormat("    asr x15, x15, #%lu\n", sh);
        String* q = isDiv ? dst : String.withCString("x15");
        _out.appendFormat("    add %s, x15, x15, lsr #63\n", q.cString());
        if (!isDiv) {
            emitImm64((u64)d, String.withCString("x17"));
            _out.appendFormat("    msub %s, %s, x17, %s\n", dst.cString(), q.cString(), x.cString());
        }
        storeReg(dst, n.res());
    }

    void emitUnary(IRInsn* n, String* mnem)
    {
        if (n.res() == (IRValue*)0 || n.ops().count() < (u32)1) { unsupported(n.op()); return; }
        // The scratch is sized to the RESULT: an i64 negate whose result is
        // unhomed used to take `w16` as its destination while its operand
        // arrived in an x register, and `neg w16, x10` is not a legal pair.
        String* sc = scratchName((u32)16, n.res().ty());
        String* a = operandReg((IROperand*)n.ops().get((u32)0), sc);
        String* d = resultReg(n.res(), sc);
        _out.appendFormat("    %s %s, %s\n", mnem.cString(), d.cString(), a.cString());
        canonicalise(d, n.res().ty());
        storeReg(d, n.res());
    }

    // SExt / ZExt / Trunc / Bitcast. A pointer result must move all 64 bits —
    // a w16 round trip truncates the address — so it rides x16. An integer
    // result fuses the move with its canonicalising extend into one
    // instruction: `uxth Wd, Wsrc`, not `mov` plus `uxth`.
    void emitCast(IRInsn* n)
    {
        // A cast with NO RESULT computes nothing anyone reads. The lowering
        // emits these — a dead cast whose result was dropped but whose
        // instruction stayed — and the reference back end silently emits
        // nothing for them, so this is a faithful no-op, not a skipped
        // instruction. (Same family as the dangling-%?N shapes the optimiser
        // port turned up: malformed IR the back ends happen to tolerate.)
        if (n.res() == (IRValue*)0) return;
        if (n.ops().count() < (u32)1) { unsupported(n.op()); return; }
        String* ty = n.res().ty();
        // A Bitcast to a float (a 16-bit float's carrier, its pattern in an
        // F32's bits) is the same move, into the float's home: as the reference.
        if ((CgCommon.isFloatTy(ty) && !n.isOp(opBitcast)) || isAggTy(ty) || isVecTy(ty)) { unsupported(n.op()); return; }
        // …and the same for an i64/u64 result. Scratching a 64-bit widening
        // through `w16` emitted `mov w16, w<src>`, which neither sign-extends
        // nor carries a high half — so the value was SPILLED as four bytes and
        // reloaded as eight, taking whatever sat in the next slot as its top
        // word. `(i64)-5` read back as 4294967291.
        bool ptr = isPtrTy(ty);
        bool wide = ptr || needsXReg(ty);
        String* reg = String.withCString(wide ? "x16" : "w16");
        // The SOURCE is loaded at the SOURCE's width, not the result's. Sharing
        // one scratch name meant a widening read its operand with `ldr x16` out
        // of a FOUR-byte slot and took the neighbouring word as the high half —
        // a `u32` 2 arrived as 4294967298.
        IROperand* so = (IROperand*)n.ops().get((u32)0);
        String* st = so.kind() == (u8)OPK_USE && so.val() != (IRValue*)0
                   ? so.val().ty() : so.ty();
        String* sreg = String.withCString((needsXReg(st) || width(st) >= (u32)8)
                                          ? "x16" : "w16");
        String* src = operandReg(so, sreg);
        String* d = resultReg(n.res(), reg);
        String* ext = ptr ? (String*)0 : extendMnemonic(ty);
        // Widening a SIGNED 32-bit value into 64 bits is `sxtw Xd, Wn`. The
        // table above answers null for I32/U32 because at 32 bits no extend is
        // needed, so without this the sign was simply dropped.
        if (ext == (String*)0 && n.isOp(opSExt) && needsXReg(ty)) {
            if (st != (String*)0 && !needsXReg(st) && isSignedTy(st))
                ext = String.withCString("sxtw");
        }
        // ZERO-extending into 64 bits is a 32-bit `mov`: writing a W register
        // clears the top half of its X, and that IS the zero extension. A
        // 64-bit `mov x,x` copies the source's stale high bits instead.
        //
        // A W destination is the right INSTRUCTION and the wrong name to spill
        // from — storeReg sizes the spill from the register name, so `str w16`
        // would write four bytes into an eight-byte slot. Keep the X name for
        // the store.
        String* dStore = d;
        bool zx = (ext == (String*)0) && wide && !ptr
               && !n.isOp(opSExt)
               && st != (String*)0 && width(st) <= (u32)4 && !CgCommon.isFloatTy(st);
        if (zx) {
            if (d.hasPrefix(String.withCString("x"))) d = wForm(d);
            if (src.hasPrefix(String.withCString("x"))) src = wForm(src);
        }
        // uxtb/uxth take only a W destination (and zeroing it clears the whole
        // X); sxtb/sxth/sxtw take either, and a 64-bit result wants X.
        if (ext != (String*)0 && wide && ext.hasPrefix(String.withCString("u"))
            && d.hasPrefix(String.withCString("x"))) d = wForm(d);
        // A 64-bit value truncated to 32 bits is a 32-bit `mov`, written even
        // onto its own register: a 32-bit value's register has a clear top
        // half (a zero extension and the argument moves rely on it), and
        // leaving the source's high word there made `i64 - (u32)x` subtract
        // the whole 64-bit x at -O0.
        bool tr32 = ext == (String*)0 && n.isOp(opTrunc) && !wide
                 && st != (String*)0 && (needsXReg(st) || width(st) >= (u32)8);
        if (ext != (String*)0) {
            // sxtb/uxth and friends read a 32-bit Wn source; a source homed in
            // an x-register (a pointer being truncated) uses its w-view.
            if (src.hasPrefix(String.withCString("x"))) src = wForm(src);
            _out.appendFormat("    %s %s, %s\n", ext.cString(), d.cString(), src.cString());
        } else if (tr32) {
            _out.appendFormat("    mov %s, %s\n", wForm(d).cString(), wForm(src).cString());
        } else {
            emitMove(d, src);
        }
        storeReg(dStore, n.res());
    }

    // The single extend instruction that canonicalises to `ty`, or null for
    // I32/U32 where a plain move suffices.
    static String* extendMnemonic(String* ty)
    {
        if (ty == (String*)0) return (String*)0;
        if (IRType.is(ty, tyI8))  return String.withCString("sxtb");
        if (IRType.is(ty, tyU8) || IRType.is(ty, tyBool))
            return String.withCString("uxtb");
        if (IRType.is(ty, tyI16)) return String.withCString("sxth");
        if (IRType.is(ty, tyU16)) return String.withCString("uxth");
        return (String*)0;
    }

    // ── ARC, vtables, indirect calls ─────────────────────────────────────
    //
    // A `.L` label is FILE-scoped (Mach-O and ELF), and the counter restarts
    // per function, so every internal label carries the function name as it
    // is, `$` included, as the block labels do: mapping `$` to `_` made
    // `Foo$bar_baz` and `Foo_bar$baz` share their labels.
    String* localLabel(String* kind)
    {
        String* o = labelFor(kind, _labelCounter);
        _labelCounter = _labelCounter + (u32)1;
        return o;
    }

    // The same label WITHOUT taking a fresh number. A retain/release emits two
    // labels — its done label and, without LSE, the retry label of the
    // exclusive loop — and the original spends ONE counter value on both. A
    // second number here is byte-identical nowhere.
    String* labelFor(String* kind, u32 n)
    {
        String* o = String.withCString(".L");
        o.append(_fn.name());
        o.appendCString("_");
        o.append(kind);
        o.appendCString("_");
        o.appendFormat("%lu", n);
        return o;
    }

    // Whether m defines a function named `want` (with a body).
    bool definesFunction(IRModule* m, String* want)
    {
        for (u32 f = (u32)0; f < m.funcs().count(); f = f + (u32)1) {
            IRFunc* fn = (IRFunc*)m.funcs().get(f);
            if (fn.name().equals(want) && fn.blocks().count() > (u32)0) return true;
        }
        return false;
    }

    // One function's entry in the checked-build map: where each parameter can
    // be read from, and which callee-saved registers this frame holds, so the
    // reporter can recover the arguments of frames further out.
    //
    // A parameter the allocator homed in a REGISTER has no frame slot, and is
    // recorded as such — the walk finds it in the callee-save area of an inner
    // frame, or reports it unavailable. A confident wrong argument is worse
    // than an absent one.
    void collectMsFn(IRFunc* fn)
    {
        if (_msFns == (Array*)0) return;
        MsFn* e = new MsFn();
        e.setName(fn.name());
        u32 n = fn.params().count();
        u32 user = n;
        if (n > (u32)0 && isMemTy(((IRValue*)fn.params().get(n - (u32)1)).ty()))
            user = n - (u32)1;
        for (u32 i = (u32)0; i < user; i = i + (u32)1) {
            IRValue* p = (IRValue*)fn.params().get(i);
            String* t = p.ty();
            Object* h = _home.get((Hashable*)p);
            u32 kind = (u32)1;                       // 1 int, 2 ptr, 3 float
            if (isPtrTy(t))          kind = (u32)2;
            else if (CgCommon.isFloatTy(t))   kind = (u32)3;
            u32 width = fieldWidth(t);
            i64 off = (i64)-1;                       // -1 = "in a register"
            i64 reg = (i64)-1;
            if (h == (Object*)0) off = (i64)slotOf(p);
            else                 reg = (i64)regNumberOf((String*)h);
            e.addParam(off, (i64)((kind << (u32)8) | (width & (u32)0xFF)), reg);
        }
        for (u32 i = (u32)0; i < _savedRegs.count(); i = i + (u32)1)
            e.addSaved((i64)regNumberOf((String*)_savedRegs.get(i)));
        e.setSaveBase((i64)_saveAreaOffset);
        _msFns.add((Object*)e);
    }

    // `x19` -> 19, `d8` -> 72 (the float bank offset by 64), anything else -1.
    i64 regNumberOf(String* r)
    {
        if (r == 0 || r.byteLength() < (u32)2) return (i64)-1;
        u8 c = r.byteAt((u32)0);
        if (c != (u8)'x' && c != (u8)'w' && c != (u8)'d') return (i64)-1;
        u32 v = (u32)0;
        for (u32 i = (u32)1; i < r.byteLength(); i = i + (u32)1) {
            u8 d = r.byteAt(i);
            if (d < (u8)'0' || d > (u8)'9') return (i64)-1;
            v = v * (u32)10 + (u32)(d - (u8)'0');
        }
        return (i64)v + (c == (u8)'d' ? (i64)64 : (i64)0);
    }

    // The map itself. ALWAYS DEFINED when this is a checked build, never weak:
    // the runtime used to declare it weak and test for null, but the address of
    // an array is never null, so the compiler folded the guard away and the
    // reporter dereferenced an unresolved symbol. The table and the checked
    // runtime link together or not at all.
    void emitMsMap(void)
    {
        if (_msFns == (Array*)0) return;
        _out.appendCString("\n// Checked-build parameter map (private:docs/Design/memory-safety.md)\n");
        _out.appendCString("    .section __DATA,__data\n    .p2align 3\n");
        for (u32 i = (u32)0; i < _msFns.count(); i = i + (u32)1) {
            MsFn* e = (MsFn*)_msFns.get(i);
            _out.appendFormat("___xt_ms_p_%ld:\n", (i32)i);
            for (u32 k = (u32)0; k < e.params().count(); k = k + (u32)3) {
                _out.appendFormat("    .quad %ld\n", (i32)((Number*)e.params().get(k)).asI32());
                _out.appendFormat("    .quad %ld\n", (i32)((Number*)e.params().get(k + (u32)1)).asI32());
                _out.appendFormat("    .quad %ld\n", (i32)((Number*)e.params().get(k + (u32)2)).asI32());
            }
            _out.appendFormat("___xt_ms_s_%ld:\n", (i32)i);
            for (u32 k = (u32)0; k < e.saved().count(); k = k + (u32)1)
                _out.appendFormat("    .quad %ld\n", (i32)((Number*)e.saved().get(k)).asI32());
            _out.appendCString("    .quad -1\n");     // end of the saved list
        }
        _out.appendCString("    .globl ___xt_ms_fns\n___xt_ms_fns:\n");
        _out.appendFormat("    .quad %ld\n", (i32)_msFns.count());
        for (u32 i = (u32)0; i < _msFns.count(); i = i + (u32)1) {
            MsFn* e = (MsFn*)_msFns.get(i);
            _out.appendFormat("    .quad _%s\n", e.name().cString());
            _out.appendFormat("    .quad %ld\n", (i32)(e.params().count() / (u32)3));
            _out.appendFormat("    .quad ___xt_ms_p_%ld\n", (i32)i);
            _out.appendFormat("    .quad %ld\n", (i32)e.saveBase());
            _out.appendFormat("    .quad ___xt_ms_s_%ld\n", (i32)i);
        }
    }

    void emitRetain(IRInsn* n)
    {
        if (n.ops().count() < (u32)2) { unsupported(n.op()); return; }
        materialise((IROperand*)n.ops().get((u32)0), String.withCString("x16"));
        u32 lbl = _labelCounter;          // shared with the rcas retry label
        String* done = localLabel(String.withCString("retain_done"));
        // Null is one of them: the < 0x10000 test is the null test too.
        // Skip small pointer values (< 64 KB): the Map/Set (pointer)0 and
        // (pointer)1 sentinels and any non-heap address are not refcounted
        // objects, and touching [ptr-2] would corrupt unrelated memory. A real
        // heap object sits far above 64 KB on this host.
        // Bit 63 marks an element of an array of instances (#636 3b): out of
        // line, the runtime finds its array through the arena and counts
        // that. A retain is not a call, so _xtc_retain_tagged_regs keeps
        // every register but x0, which carries the pointer, and x30: both are
        // saved here. Not x16: a call into the runtime dylib goes through a
        // stub, which may use x16 and x17.
        // Android and arm64 Linux (aapcs64) have no tag: their allocators set
        // the top byte of every heap pointer themselves. Their arena lies below
        // 4 GB, where nothing else these PIE images allocate does, so any
        // pointer below 4 GB (null, a small value, an element) goes out of line
        // and every heap object stays here. The pointer stays operand 0 of a
        // compare: as a source operand (`lsr x17, x16, #32`), the copy
        // peephole substituted the register it was moved from and, taking the
        // branch for the end of x16's life, deleted the move the code after
        // the branch reads.
        String* tag = labelFor(String.withCString("retain_tag"), lbl);
        if (_aapcs64Abi)
            {
            _out.appendCString("    mov x17, #4294967296\n    cmp x16, x17\n");
            _out.appendFormat("    b.lo %s\n", tag.cString());
            }
        else
            {
            _out.appendCString("    cmp x16, #0x10000\n");
            _out.appendFormat("    b.lo %s\n", done.cString());
            _out.appendFormat("    tbnz x16, #63, %s\n", tag.cString());
            }
        {
            String* hot = _out;
            _out = String.withCString("");
            _out.appendFormat("%s:\n", tag.cString());
            // Two pushes, not an stp: the spill peephole treats an stp other
            // than the frame's as a sign of aliased spill memory.
            _out.appendCString("    str x0, [sp, #-16]!\n    str x30, [sp, #-16]!\n    mov x0, x16\n    bl __xtc_retain_tagged_regs\n    ldr x30, [sp], #16\n    ldr x0, [sp], #16\n");
            _out.appendFormat("    b %s\n", done.cString());
            _coldStubs.append(_out);
            _out = hot;
        }
        // A refcount of ZERO means the object is being DESTROYED: the release
        // that took it to 0 is running dealloc right now. Retaining it here would
        // let the matching release take it back to 0 and dispatch dealloc AGAIN,
        // forever — which is what any strong binding of `self` inside a dealloc
        // used to cause (bug 038). A live object always holds at least one
        // reference, so 0 can only mean "already dying"; release has always had
        // the mirror-image guard, and this makes the pair symmetric.
        _out.appendCString("    ldur w17, [x16, #-4]\n");
        // A count with its top two bits set forwards to an owner (#636): an
        // instance held inside another, or an array element. Out of line,
        // the object becomes the owner (its header holds the distance back
        // at -8) and the tests run again on its count, so the owner is
        // retained. x15 to x17 only, and no call. As the reference.
        String* again = labelFor(String.withCString("retain_again"), lbl);
        String* fwd = labelFor(String.withCString("retain_fwd"), lbl);
        _out.appendFormat("%s:\n", again.cString());
        _out.appendFormat("    cbz w17, %s\n", done.cString());
        _out.appendCString("    and w15, w17, w17, lsl #1\n");
        _out.appendFormat("    tbnz w15, #31, %s\n", fwd.cString());
        {
            String* hot = _out;
            _out = String.withCString("");
            _out.appendFormat("%s:\n", fwd.cString());
            _out.appendCString("    ldur w15, [x16, #-8]\n    sub x16, x16, x15\n    ldur w17, [x16, #-4]\n");
            _out.appendFormat("    b %s\n", again.cString());
            _coldStubs.append(_out);
            _out = hot;
        }
        // A 32-bit refcount four bytes before the object. A 16-bit one
        // WRAPPED at 65,536 and freed live objects (bugs 025, 079); an 8-bit count
        // saturated at 255, so an object retained more than 255 times could
        // never be freed; strh wraps at 0x10000, which is unreachable in
        // practice, so no saturation guard is needed.
        if (_atomicArc) {
            // LDADDLH does the whole read-modify-write indivisibly. The
            // increment needs no ordering of its own (a retain publishes
            // nothing), but the release bit pairs with the acquire on the
            // release side. The old value is discarded into wzr.
            _out.appendCString("    sub x16, x16, #4\n");
            if (_lseAtomics) {
                _out.appendCString("    mov w17, #1\n");
                _out.appendCString("    ldaddl w17, wzr, [x16]\n");
            } else {
                // No LSE (Android's armv8-a baseline): the same atomic
                // increment as an exclusive load/store loop. x15/x16/x17 are
                // all reserved scratch, so it needs no spill.
                String* again = labelFor(String.withCString("rcas"), lbl);
                _out.appendFormat("%s:\n", again.cString());
                _out.appendCString("    ldaxr w17, [x16]\n");
                _out.appendCString("    add w17, w17, #1\n");
                _out.appendCString("    stlxr w15, w17, [x16]\n");
                _out.appendFormat("    cbnz w15, %s\n", again.cString());
            }
        } else {
            _out.appendCString("    add w17, w17, #1\n");
            _out.appendCString("    stur w17, [x16, #-4]\n");
        }
        _out.appendFormat("%s:\n", done.cString());
    }

    // Autorelease degrades to an immediate release; the distinct opcode is what
    // lets a real pool land later without retouching every emit site.
    void emitRelease(IRInsn* n)
    {
        if (n.ops().count() < (u32)2) { unsupported(n.op()); return; }
        materialise((IROperand*)n.ops().get((u32)0), String.withCString("x0"));
        u32 lbl = _labelCounter;          // shared with the rcas retry label
        String* done = localLabel(String.withCString("release_done"));
        // Bit 63 marks an element of an array of instances (#636 3b): out of
        // line, the runtime releases its array. A release is a call already
        // (it may dealloc), so the pointer goes in x0 as for _xtc_dealloc.
        // Android and arm64 Linux: any pointer below 4 GB, as emitRetain.
        String* rtag = labelFor(String.withCString("release_tag"), lbl);
        if (_aapcs64Abi)
            {
            _out.appendCString("    mov x17, #4294967296\n    cmp x0, x17\n");
            _out.appendFormat("    b.lo %s\n", rtag.cString());
            }
        else
            {
            _out.appendCString("    cmp x0, #0x10000\n");
            _out.appendFormat("    b.lo %s\n", done.cString());
            _out.appendFormat("    tbnz x0, #63, %s\n", rtag.cString());
            }
        {
            String* hot = _out;
            _out = String.withCString("");
            _out.appendFormat("%s:\n    bl __xtc_release_tagged\n    b %s\n", rtag.cString(), done.cString());
            _coldStubs.append(_out);
            _out = hot;
        }
        // A forwarding count (#636): out of line, the object becomes its
        // owner and the test runs again, so the owner is released. The plain
        // path reads the count anyway; the atomic one reads it first here.
        // As the reference.
        String* again = labelFor(String.withCString("release_again"), lbl);
        String* fwd = labelFor(String.withCString("release_fwd"), lbl);
        _out.appendFormat("%s:\n", again.cString());
        _out.appendCString("    ldur w17, [x0, #-4]\n");
        _out.appendCString("    and w15, w17, w17, lsl #1\n");
        _out.appendFormat("    tbnz w15, #31, %s\n", fwd.cString());
        {
            String* hot = _out;
            _out = String.withCString("");
            _out.appendFormat("%s:\n", fwd.cString());
            _out.appendCString("    ldur w15, [x0, #-8]\n    sub x0, x0, x15\n");
            _out.appendFormat("    b %s\n", again.cString());
            _coldStubs.append(_out);
            _out = hot;
        }
        if (_atomicArc) {
            // Atomic decrement, and the dealloc decision comes from the value
            // THIS thread took the count down from — LDADDAL returns the OLD
            // count, so "I was the last reference" is old == 1. Two threads
            // re-reading a zero would both free it. The acquire half orders
            // every other thread's writes ahead of the destructor's reads.
            // The whole 32-bit count: a halfword decrement saw the teardown
            // marker 0x80000000, retained to 0x80000001, as old == 1 and ran
            // dealloc again from inside dealloc (bug 608).
            _out.appendCString("    sub x16, x0, #4\n");
            if (_lseAtomics) {
                _out.appendCString("    movn w17, #0\n");
                _out.appendCString("    ldaddal w17, w17, [x16]\n");
                _out.appendCString("    cmp w17, #1\n");
                _out.appendFormat("    b.ne %s\n", done.cString());
            } else {
                // No LSE: an exclusive load/store loop. It keeps the NEW count
                // and tests it against zero rather than holding the old one —
                // "I was the last reference" is old == 1, which is new == 0,
                // and that needs one register fewer.
                String* again = labelFor(String.withCString("rcas"), lbl);
                _out.appendFormat("%s:\n", again.cString());
                _out.appendCString("    ldaxr w17, [x16]\n");
                _out.appendCString("    sub w17, w17, #1\n");
                _out.appendCString("    stlxr w15, w17, [x16]\n");
                _out.appendFormat("    cbnz w15, %s\n", again.cString());
                _out.appendFormat("    cbnz w17, %s\n", done.cString());
            }
        } else {
            _out.appendCString("    subs w17, w17, #1\n");
            _out.appendCString("    stur w17, [x0, #-4]\n");
            _out.appendFormat("    b.ne %s\n", done.cString());
        }
        // The C function _xtc_dealloc lands as the Mach-O symbol __xtc_dealloc.
        _out.appendCString("    bl __xtc_dealloc\n");
        _out.appendFormat("%s:\n", done.cString());
    }

    void emitWeakCall(IRInsn* n, String* sym, u32 nargs, bool hasResult)
    {
        if (n.ops().count() < nargs + (u32)1) { unsupported(n.op()); return; }
        for (u32 i = (u32)0; i < nargs; i = i + (u32)1) {
            String* r = String.withCString("x");
            r.appendFormat("%lu", i);
            materialise((IROperand*)n.ops().get(i), r);
        }
        _out.appendFormat("    bl %s\n", sym.cString());
        if (hasResult && n.res() != (IRValue*)0)
            storeReg(String.withCString("x0"), n.res());
    }

    // The code word of `&obj.method`: the same address computation as a vtable
    // dispatch, without the call. A null receiver must yield 0 rather than
    // fault, so `&nullDelegate.m` is falsy — one test covers both "no delegate"
    // and "delegate does not implement it", since an empty slot already reads
    // back as 0.
    void emitVTblLoad(IRInsn* n)
    {
        if (n.ops().count() < (u32)2 || n.res() == (IRValue*)0) { unsupported(n.op()); return; }
        IROperand* slot = (IROperand*)n.ops().get((u32)1);
        if (slot.kind() != (u8)OPK_IMMI) { unsupported(String.withCString("VTblLoad:slot")); return; }
        materialise((IROperand*)n.ops().get((u32)0), String.withCString("x16"));
        String* done = localLabel(String.withCString("vtblload_done"));
        _out.appendCString("    mov x17, #0\n");        // stays 0 for a null receiver
        _out.appendFormat("    cbz x16, %s\n", done.cString());
        _out.appendCString("    ldr x17, [x16]\n");
        _out.appendFormat("    ldr x17, [x17, #%ld]\n", slot.imm() * (i32)8);
        _out.appendFormat("%s:\n", done.cString());
        storeReg(String.withCString("x17"), n.res());
    }

    void emitVTblDispatch(IRInsn* n)
    {
        if (n.ops().count() < (u32)2) { unsupported(n.op()); return; }
        IROperand* slot = (IROperand*)n.ops().get((u32)1);
        if (slot.kind() != (u8)OPK_IMMI) { unsupported(String.withCString("VTblDispatch:slot")); return; }
        materialise((IROperand*)n.ops().get((u32)0), String.withCString("x0"));
        u32 argc = n.ops().count() >= (u32)3 ? n.ops().count() - (u32)3 : (u32)0;
        // The receiver consumed x0, so the GP counter starts at 1; the FP bank
        // is independent and starts at 0.
        if (!marshalArgs(n, (u32)2, argc, (u32)1)) return;
        // A forwarding method calling a variadic method virtually relays its
        // incoming tail, as emitCall does (bug 572).
        if (vaForwardRelay(n)) {
            u32 tailBase = _lastOutStack;
            u32 inVa = _frame + fixedParamStackBytes();
            _out.appendFormat("    // vararg forward: relay 16 words #%lu -> #%lu\n", inVa, tailBase);
            for (u32 i = (u32)0; i < (u32)16; i = i + (u32)1)
                _out.appendFormat("    ldr x9, [sp, #%lu]\n    str x9, [sp, #%lu]\n",
                                  inVa + i * (u32)8, tailBase + i * (u32)8);
        }
        bool sret = emitSretSetupIfNeeded(n);
        _out.appendCString("    ldr x16, [x0]\n");
        _out.appendFormat("    ldr x16, [x16, #%ld]\n", slot.imm() * (i32)8);
        _out.appendCString("    blr x16\n");
        captureResult(n, sret);
    }

    // Protocol dispatch through the conformance ITABLE: vtable header word 1
    // points at (protoId, &table) pairs ending in a zero id, and each table
    // lists the protocol's methods in declaration order. Both follow from the
    // protocol alone, so a library and its client agree on them without
    // agreeing on vtable slot numbers, which they cannot do for a protocol the
    // library does not declare (Comparable, Hashable). The walk starts with
    // the itable in x16 and leaves the matching pair's address there; x17
    // holds each id and x15 the one sought. The arguments are already placed
    // by then, and x15-x17 are never home registers.
    void emitItableWalk(u32 pid, String* hit, String* miss)
    {
        _out.appendFormat("    mov w15, #%lu\n", pid & (u32)$FFFF);
        _out.appendFormat("    movk w15, #%lu, lsl #16\n", (pid >> (u32)16) & (u32)$FFFF);
        String* loop = localLabel(String.withCString("itab_walk"));
        _out.appendFormat("%s:\n", loop.cString());
        _out.appendCString("    ldr x17, [x16]\n");
        _out.appendCString("    cmp w17, w15\n");
        _out.appendFormat("    b.eq %s\n", hit.cString());
        _out.appendCString("    add x16, x16, #16\n");
        _out.appendFormat("    cbnz x17, %s\n", loop.cString());
        _out.appendFormat("    b %s\n", miss.cString());
    }

    // Operands: [recv, protoId, index, args..., mem]. A receiver whose class
    // does not answer to the protocol calls 0, as an empty vtable slot does.
    void emitProtoDispatch(IRInsn* n)
    {
        if (n.ops().count() < (u32)3) { unsupported(n.op()); return; }
        IROperand* pid = (IROperand*)n.ops().get((u32)1);
        IROperand* idx = (IROperand*)n.ops().get((u32)2);
        if (pid.kind() != (u8)OPK_IMMI || idx.kind() != (u8)OPK_IMMI) { unsupported(String.withCString("ProtoDispatch:id")); return; }
        materialise((IROperand*)n.ops().get((u32)0), String.withCString("x0"));
        u32 argc = n.ops().count() >= (u32)4 ? n.ops().count() - (u32)4 : (u32)0;
        if (!marshalArgs(n, (u32)3, argc, (u32)1)) return;
        bool sret = emitSretSetupIfNeeded(n);
        String* hit = localLabel(String.withCString("itab_hit"));
        String* miss = localLabel(String.withCString("itab_miss"));
        String* call = localLabel(String.withCString("itab_call"));
        _out.appendCString("    ldr x16, [x0]\n");
        _out.appendCString("    ldr x16, [x16, #8]\n");
        _out.appendFormat("    cbz x16, %s\n", call.cString());
        emitItableWalk((u32)pid.imm(), hit, miss);
        _out.appendFormat("%s:\n", miss.cString());
        _out.appendCString("    mov x16, #0\n");
        _out.appendFormat("    b %s\n", call.cString());
        _out.appendFormat("%s:\n", hit.cString());
        _out.appendCString("    ldr x16, [x16, #8]\n");
        _out.appendFormat("    ldr x16, [x16, #%ld]\n", idx.imm() * (i32)8);
        _out.appendFormat("%s:\n", call.cString());
        _out.appendCString("    blr x16\n");
        captureResult(n, sret);
    }

    // `&p.method` through a protocol: the same walk without the call. A null
    // receiver, a class with no itable and an unimplemented `optional` all
    // give 0, which is what the null test on the result relies on.
    void emitProtoLoad(IRInsn* n)
    {
        if (n.ops().count() < (u32)3 || n.res() == (IRValue*)0) { unsupported(n.op()); return; }
        IROperand* pid = (IROperand*)n.ops().get((u32)1);
        IROperand* idx = (IROperand*)n.ops().get((u32)2);
        if (pid.kind() != (u8)OPK_IMMI || idx.kind() != (u8)OPK_IMMI) { unsupported(String.withCString("ProtoLoad:id")); return; }
        materialise((IROperand*)n.ops().get((u32)0), String.withCString("x16"));
        String* hit = localLabel(String.withCString("itab_hit"));
        String* done = localLabel(String.withCString("itab_done"));
        _out.appendCString("    mov x17, #0\n");
        _out.appendFormat("    cbz x16, %s\n", done.cString());
        _out.appendCString("    ldr x16, [x16]\n");
        _out.appendCString("    ldr x16, [x16, #8]\n");
        _out.appendFormat("    cbz x16, %s\n", done.cString());
        emitItableWalk((u32)pid.imm(), hit, done);
        _out.appendFormat("%s:\n", hit.cString());
        _out.appendCString("    ldr x16, [x16, #8]\n");
        _out.appendFormat("    ldr x17, [x16, #%ld]\n", idx.imm() * (i32)8);
        _out.appendFormat("%s:\n", done.cString());
        storeReg(String.withCString("x17"), n.res());
    }

    void emitCallIndirect(IRInsn* n)
    {
        if (n.ops().count() < (u32)2) { unsupported(n.op()); return; }
        // The function pointer sits in x16, which no argument register touches.
        materialise((IROperand*)n.ops().get((u32)0), String.withCString("x16"));
        if (!marshalArgs(n, (u32)1, n.ops().count() - (u32)2, (u32)0)) return;
        bool sret = emitSretSetupIfNeeded(n);
        _out.appendCString("    blr x16\n");
        captureResult(n, sret);
    }

    // The shared AAPCS64 argument marshal. Every call-shaped opcode goes
    // through this AND through outStackBytesFor, so the frame is sized by the
    // same rules the arguments are written by.
    bool marshalArgs(IRInsn* n, u32 first, u32 argc, u32 startGP)
    {
        Array* offs = argStackOffsets(n, first, argc, startGP);
        if (offs == (Array*)0) return false;
        IRSymbol* hs = halfCallee(n, first);
        if (isSretCall(n) && argc > (u32)0) {
            materialise((IROperand*)n.ops().get(first), String.withCString("x8"));
            first = first + (u32)1;
            argc = argc - (u32)1;
        }
        u32 gp = startGP;
        u32 fp = (u32)0;
        for (u32 i = (u32)0; i < argc; i = i + (u32)1) {
            IROperand* a = (IROperand*)n.ops().get(first + i);
            String* aty = argType(a);
            if (isAggTy(aty)) {
                // A by-value aggregate: an HFA in consecutive v-registers, any
                // other in consecutive GP registers. A `^` bound method is a
                // pointer pair, never an HFA, so it stays GP. When it overflows
                // its register bank it is copied ENTIRELY onto the outgoing
                // stack area at its classified offset (bug 20/21).
                i32 aso = ((Number*)offs.get(i)).asI32();
                if (aso >= (i32)0) {
                    u32 asz = aggSize(layoutOf(aty));
                    emitSpAddr((u32)aso, String.withCString("x16"));
                    emitAggCopy(asz, slotOf(a.val()), false);
                    continue;
                }
                if (!marshalAggArg(a.val(), aty, &gp, &fp)) continue;
                continue;
            }
            i32 so = ((Number*)offs.get(i)).asI32();
            if (CgCommon.isFloatTy(aty)) {
                if (so < (i32)0) { loadValue(a.val(), fregName(fp, aty)); fp = fp + (u32)1; }
                else {
                    String* sc = fregName((u32)16, aty);
                    loadValue(a.val(), sc);
                    _out.appendFormat("    str %s, [sp, #%ld]\n", halfAt(hs, i) ? "h16" : sc.cString(), so);
                }
                continue;
            }
            if (so < (i32)0) {
                String* r = String.withCString(needsXReg(aty) ? "x" : "w");
                r.appendFormat("%lu", gp);
                // A narrow value whose home a 32-bit instruction wrote moves as
                // `mov x, x` (the reference explains: a 64-bit move is free at
                // rename, a 32-bit one costs a cycle on the argument chain).
                if (a.kind() == (u8)OPK_USE && a.val() != (IRValue*)0 && !needsXReg(aty)) {
                    Object* h = _home.get((Hashable*)a.val());
                    if (h != (Object*)0 && ((String*)h).hasPrefix(String.withCString("x")) &&
                        writesW32((IRInsn*)_defOf.get((Hashable*)a.val()))) {
                        String* xd = String.withCString("x");
                        xd.appendFormat("%lu", gp);
                        emitMove(xd, (String*)h);
                        gp = gp + (u32)1;
                        continue;
                    }
                }
                materialise(a, r);
                gp = gp + (u32)1;
            } else {
                String* sc = String.withCString(needsXReg(aty) ? "x9" : "w9");
                materialise(a, sc);
                _out.appendFormat("    str %s, [sp, #%ld]\n", sc.cString(), so);
            }
        }
        return true;
    }

    // Whether `d` always writes its (narrow) result with a 32-bit
    // instruction, which clears the register's top half.
    static bool writesW32(IRInsn* d)
    {
        if (d == (IRInsn*)0 || d.res() == (IRValue*)0) return false;
        u16 op = d.opc();
        return op == opAdd || op == opSub
            || op == opMul || op == opAnd
            || op == opOr  || op == opXor
            || op == opShl || op == opLShr
            || op == opAShr || op == opLoad;
    }

    // The result of a call: FP in s0/d0, integers and pointers in w0/x0.
    void captureResult(IRInsn* n, bool sret)
    {
        if (n.res() == (IRValue*)0) return;
        String* rt = n.res().ty();
        if (isAggTy(rt)) { captureAggResult(n, sret); return; }
        if (CgCommon.isFloatTy(rt)) { storeReg(fregName((u32)0, rt), n.res()); return; }
        String* d = String.withCString(needsXReg(rt) ? "x0" : "w0");
        if (!needsXReg(rt)) canonicalise(d, rt);
        storeReg(d, n.res());
    }

    // The downcast is a pass-through: the pointer type carries the target
    // layout, so the verifier and the lowering already agree on the shape. The
    // failable form still emits its (currently empty) guard, because the label
    // is what a real runtime check will hang off.
    void emitDowncast(IRInsn* n)
    {
        if (n.ops().count() < (u32)2 || n.res() == (IRValue*)0) { unsupported(n.op()); return; }
        materialise((IROperand*)n.ops().get((u32)0), String.withCString("x16"));
        if (((IROperand*)n.ops().get((u32)1)).kind() != (u8)OPK_IMMI)
            { unsupported(String.withCString("Downcast:id")); return; }
        if (n.isOp(opClassDowncastFailable)) {
            String* done = localLabel(String.withCString("downcast_done"));
            _out.appendFormat("    cbz x16, %s\n", done.cString());
            _out.appendFormat("%s:\n", done.cString());
        }
        storeReg(String.withCString("x16"), n.res());
    }

    // memcpy / memset. The count goes in w2, which zero-extends into x2 — a
    // narrow runtime size read through x2 would pull eight bytes out of a
    // four-byte slot.
    void emitMemHelper(IRInsn* n, String* sym, bool srcIsPtr)
    {
        if (n.ops().count() < (u32)4) { unsupported(n.op()); return; }
        materialise((IROperand*)n.ops().get((u32)0), String.withCString("x0"));
        materialise((IROperand*)n.ops().get((u32)1), String.withCString(srcIsPtr ? "x1" : "w1"));
        materialise((IROperand*)n.ops().get((u32)2), String.withCString("w2"));
        _out.appendFormat("    bl %s\n", sym.cString());
    }

    // An inline-asm body is emitted verbatim — on this target it therefore has
    // to be valid AArch64, since the integrated assembler is downstream.
    // Identifier references the lowering planted as {{XTLOCAL:<vid>}} resolve
    // to the local's sp-relative slot WITHOUT enclosing brackets, so a user's
    // `str w0, [result]` becomes `str w0, [sp, #N]`.
    void emitAsm(IRInsn* n)
    {
        u32 cid = (u32)$FFFF_FFFF;
        for (u32 i = (u32)0; i < n.ops().count(); i = i + (u32)1) {
            IROperand* o = (IROperand*)n.ops().get(i);
            if (o.kind() == (u8)OPK_CPOOL) { cid = o.cid(); break; }
        }
        if (cid == (u32)$FFFF_FFFF || _m == (IRModule*)0
         || cid >= _m.consts().count()) { unsupported(String.withCString("Asm:body")); return; }
        String* text = resolveAsmLocals(bytesToString((Array*)_m.consts().get(cid)));
        _out.appendCString("    // inline asm\n");
        // A `;` ends a statement (asmStatements); the rest of its line is a comment.
        Array* lines = CgCommon.asmStatements(text);
        for (u32 i = (u32)0; i < lines.count(); i = i + (u32)1) {
            String* l = (String*)lines.get(i);
            if (l.byteLength() == (u32)0) continue;
            _out.appendFormat("    %s\n", l.cString());
        }
        _out.appendCString("    // end inline asm\n");
    }

    String* resolveAsmLocals(String* text)
    {
        String* marker = String.withCString("{{XTLOCAL:");
        if (text.byteIndexOf(marker) == (u32)$FFFF_FFFF) return text;
        String* out = String.withCString("");
        u32 i = (u32)0;
        while (i < text.byteLength()) {
            u32 at = text.byteIndexOf(marker, i);
            if (at == (u32)$FFFF_FFFF) { out.append(text.substringFromByte(i)); break; }
            out.append(text.substringBytes(i, at - i));
            u32 j = at + marker.byteLength();
            u32 vid = (u32)0;
            while (j < text.byteLength() && text.byteAt(j) >= (u8)'0' && text.byteAt(j) <= (u8)'9') {
                vid = vid * (u32)10 + (u32)(text.byteAt(j) - (u8)'0');
                j = j + (u32)1;
            }
            if (j + (u32)1 < text.byteLength() && text.byteAt(j) == (u8)'}') j = j + (u32)2;
            IRValue* v = _fn.valueWithId(vid);
            // A marker naming no value, or one with no slot (offset 0 is never a
            // local's), would come out as `sp, #0`: the saved frame pointer and
            // link register, under the user's asm. Only pinned locals and __self make markers, so this
            // guards against a compiler bug.
            if (v == (IRValue*)0 || slotOf(v) == (u32)0)
                unsupported(String.withCString("inline asm local with no slot"));
            out.appendFormat("sp, #%lu", v == (IRValue*)0 ? (u32)0 : slotOf(v));
            i = j;
        }
        return out;
    }

    static String* bytesToString(Array* bytes)
    {
        String* o = String.withCString("");
        for (u32 i = (u32)0; i < bytes.count(); i = i + (u32)1)
            o.appendByte((u8)((Number*)bytes.get(i)).asU32());
        return o;
    }

    // ── Instruction fusion ───────────────────────────────────────────────
    //
    // Two float shapes collapse into single instructions: an integer-to-float
    // convert feeding a divide by 2^k becomes the fixed-point `scvtf #k`, and a
    // multiply feeding an add or subtract becomes an fma.
    Map* _fusedAway;       // values whose defining op is subsumed by a consumer
    Map* _fuseKind;        // result -> "scvtf" or "fma"
    Map* _fuseA;           // fma: the multiplicand operands, and the addend
    Map* _fuseB;
    Map* _fuseC;
    Map* _fuseMnem;
    Map* _fuseNeg;         // vmla: a*b - c, an fneg after the fmls
    Map* _fuseSrc;         // scvtf: the integer source operand
    Map* _fuseSigned;
    Map* _fuseBits;
    Map* _fuseSh;          // shiftop: the shift mnemonic and its amount
    Map* _fuseAmt;

    void computeFusions(IRFunc* fn)
    {
        _fusedAway = new Map();
        // The And of a fused short-circuit && is not materialised either. The
        // decision is made in computeAddrFold, because the liveness pass -- which
        // must extend both comparisons' operands to the branch -- runs BEFORE
        // this one; this pass owns fusedAway, so the skip lands here.
        {
        Array* andKeys = _fusedAnds.allKeys();
        for (u32 i = (u32)0; i < andKeys.count(); i = i + (u32)1)
            _fusedAway.set((Hashable*)andKeys.get(i), andKeys.get(i));
        Array* orKeys = _fusedOrs.allKeys();
        for (u32 i = (u32)0; i < orKeys.count(); i = i + (u32)1)
            _fusedAway.set((Hashable*)orKeys.get(i), orKeys.get(i));
        }
        _fuseSh = new Map();
        _fuseAmt = new Map();
        _fuseKind = new Map();
        _fuseA = new Map(); _fuseB = new Map(); _fuseC = new Map();
        _fuseMnem = new Map(); _fuseSrc = new Map(); _fuseNeg = new Map();
        _fuseSigned = new Map(); _fuseBits = new Map();
        fuseFixedPointConverts(fn);
        fuseMultiplyAdds(fn);
    }

    // `(float)i / 2^k` is one fixed-point convert. Which divides fuse is
    // decided before liveness (findFixedPointConverts), so the liveness pass
    // can keep the convert's source alive to the divide; this records how
    // each is emitted. The divisor const is NOT read by the fused form, so a
    // multi-use one (const-hoisted across a loop) is fine; it is only dropped
    // when every one of its uses fused.
    void fuseFixedPointConverts(IRFunc* fn)
    {
        Map* divFused = new Map();
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1) {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1) {
                IRInsn* n = (IRInsn*)bb.insns().get(i);
                if (!n.isOp(opFDiv) || n.res() == (IRValue*)0 || !inMap(_fixedCvts, n.res())) continue;
                IRInsn* cvt = (IRInsn*)_fixedCvts.get((Hashable*)n.res());
                IROperand* o0 = (IROperand*)n.ops().get((u32)0);
                IROperand* o1 = (IROperand*)n.ops().get((u32)1);
                IROperand* src = (IROperand*)cvt.ops().get((u32)0);
                u32 fbits = pow2FbitsOfConst((IRInsn*)_defOf.get((Hashable*)o1.val()));
                _fuseKind.set((Hashable*)n.res(), (Object*)String.withCString("scvtf"));
                _fuseSrc.set((Hashable*)n.res(), (Object*)src);
                _fuseSigned.set((Hashable*)n.res(), (Object*)Number.with(cvt.isOp(opSIToFp) ? (i32)1 : (i32)0));
                _fuseBits.set((Hashable*)n.res(), (Object*)Number.withU32(fbits));
                _fusedAway.set((Hashable*)o0.val(), (Object*)o0.val());   // the standalone convert
                Object* c = divFused.get((Hashable*)o1.val());
                divFused.set((Hashable*)o1.val(),
                             (Object*)Number.withU32((c == (Object*)0 ? (u32)0 : ((Number*)c).asU32()) + (u32)1));
            }
        }
        // A divisor whose every use fused away is now dead.
        Array* keys = divFused.allKeys();
        for (u32 i = (u32)0; i < keys.count(); i = i + (u32)1) {
            IRValue* v = (IRValue*)keys.get(i);
            if (((Number*)divFused.get((Hashable*)v)).asU32() == useCountOf(v))
                _fusedAway.set((Hashable*)v, (Object*)v);
        }
    }

    // The divides that become `scvtf #k`: an FDiv of a single-use SIToFp or
    // UIToFp by a const 2^k, k in 1..32 (f32) or 1..64 (f64).
    void findFixedPointConverts(IRFunc* fn)
    {
        _fixedCvts = new Map();
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1) {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1) {
                IRInsn* n = (IRInsn*)bb.insns().get(i);
                if (!n.isOp(opFDiv)) continue;
                if (n.res() == (IRValue*)0 || n.ops().count() < (u32)2) continue;
                IROperand* o0 = (IROperand*)n.ops().get((u32)0);
                IROperand* o1 = (IROperand*)n.ops().get((u32)1);
                if (o0.kind() != (u8)OPK_USE || o1.kind() != (u8)OPK_USE) continue;
                if (useCountOf(o0.val()) != (u32)1) continue;      // the convert single-use
                Object* cd = _defOf.get((Hashable*)o0.val());
                if (cd == (Object*)0) continue;
                IRInsn* cvt = (IRInsn*)cd;
                if (!cvt.isOp(opSIToFp) && !cvt.isOp(opUIToFp)) continue;
                if (cvt.ops().count() < (u32)1) continue;
                IROperand* src = (IROperand*)cvt.ops().get((u32)0);
                if (src.kind() != (u8)OPK_USE) continue;
                Object* dv = _defOf.get((Hashable*)o1.val());
                u32 fbits = dv == (Object*)0 ? (u32)0 : pow2FbitsOfConst((IRInsn*)dv);
                if (fbits < (u32)1) continue;
                u32 maxb = IRType.is(n.res().ty(), tyF64) ? 64 : 32;
                if (fbits > maxb) continue;
                _fixedCvts.set((Hashable*)n.res(), (Object*)cvt);
            }
        }
    }

    // If `c` is a Const whose float value is exactly 2^k with k >= 1, that k;
    // else zero.
    static u32 pow2FbitsOfConst(IRInsn* c)
    {
        if (c == (IRInsn*)0 || !c.isOp(opConst)) return 0;
        if (c.ops().count() < (u32)1) return (u32)0;
        IROperand* o = (IROperand*)c.ops().get((u32)0);
        if (o.kind() != (u8)OPK_IMMF) return (u32)0;
        String* hex = o.fpHex();
        u32 hi = (hexChunk(hex, (u32)0) << (u32)16) | hexChunk(hex, (u32)1);
        u32 lo = (hexChunk(hex, (u32)2) << (u32)16) | hexChunk(hex, (u32)3);
        u32 sign = (hi >> (u32)31) & (u32)1;
        u32 expf = (hi >> (u32)20) & (u32)$7FF;
        u32 mant = (hi & (u32)$F_FFFF) | lo;          // any mantissa bit set at all
        if (sign != (u32)0 || mant != (u32)0 || expf == (u32)0 || expf == (u32)$7FF)
            return (u32)0;
        i32 e = (i32)expf - (i32)1023;
        return e >= (i32)1 ? (u32)e : (u32)0;
    }

    // a*b+c becomes fmadd, c-a*b fmsub, a*b-c fnmsub. One IEEE rounding instead
    // of two, so only where the IR marks the add `contract`, as on x86-64 (the
    // reference explains; owner, 2026-11-07).
    void fuseMultiplyAdds(IRFunc* fn)
    {
        Map* sharedFused = new Map();   // a shared FMul's result -> its fused uses
        Array* sharedMuls = new Array();
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1) {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1) {
                IRInsn* n = (IRInsn*)bb.insns().get(i);
                bool isAdd = n.isOp(opFAdd);
                bool isSub = n.isOp(opFSub);
                if (!isAdd && !isSub) continue;
                if (n.res() == (IRValue*)0 || n.ops().count() < (u32)2) continue;
                if (n.pred() == (String*)0 || !n.pred().equals(String.withCString("contract"))) continue;
                IROperand* o0 = (IROperand*)n.ops().get((u32)0);
                IROperand* o1 = (IROperand*)n.ops().get((u32)1);
                // The fused FMul must be the instruction IMMEDIATELY before the
                // add. Allocation runs BEFORE fusion and ends the multiply
                // operands' ranges at the (elided) FMul, so a value computed
                // between the FMul and the add can take their registers and the
                // fused fmadd then reads clobbered ones — which is what broke a
                // sum of two products, a*a + b*b (c2xc bug 34). Adjacency keeps
                // the fused operands live and leaves the addend (already live to
                // the add) as the non-adjacent product, emitted normally.
                IRInsn* prev = (i > (u32)0) ? (IRInsn*)bb.insns().get(i - (u32)1) : (IRInsn*)0;
                IRInsn* mul = (IRInsn*)0;
                IROperand* addend = (IROperand*)0;
                String* mnem = (String*)0;
                if (isAdd) {
                    mul = singleUseFMul(o0, prev);
                    if (mul != (IRInsn*)0) { addend = o1; mnem = String.withCString("fmadd"); }
                    else {
                        mul = singleUseFMul(o1, prev);
                        if (mul != (IRInsn*)0) { addend = o0; mnem = String.withCString("fmadd"); }
                    }
                } else {
                    mul = singleUseFMul(o1, prev);
                    if (mul != (IRInsn*)0) { addend = o0; mnem = String.withCString("fmsub"); }
                    else {
                        mul = singleUseFMul(o0, prev);
                        if (mul != (IRInsn*)0) { addend = o1; mnem = String.withCString("fnmsub"); }
                    }
                }
                // A product with other uses (x*x read by two sums, as
                // mandelbrot's x*x + y*y and x*x - y*y) fuses too when its
                // operands are still in their homes at the add: an operand's
                // interval reaching the add's read position means nothing else
                // took its register or slot in between (bug 34 was a fused
                // read past that point). This is the contraction clang's
                // llvm.fmuladd asks for; the product stays for its other uses,
                // and goes once every use is fused.
                bool shared = false;
                if (mul == (IRInsn*)0 && _linearStart.get((Hashable*)n.res()) != (Object*)0) {
                    i32 rp = linStartOf(n.res()) - (i32)1;
                    // The LEFT product first, as C contraction pairs them
                    // (clang's fmuladd(x, x, y*y) for x*x + y*y): in mandelbrot
                    // that keeps y*y apart, off x's chain, and is 8 cycles an
                    // iteration where fusing y*y was 10.
                    if (isAdd) {
                        mul = sharedFMul(o0, rp);
                        if (mul != (IRInsn*)0) { addend = o1; mnem = String.withCString("fmadd"); }
                        else {
                            mul = sharedFMul(o1, rp);
                            if (mul != (IRInsn*)0) { addend = o0; mnem = String.withCString("fmadd"); }
                        }
                    } else {
                        mul = sharedFMul(o0, rp);
                        if (mul != (IRInsn*)0) { addend = o1; mnem = String.withCString("fnmsub"); }
                        else {
                            mul = sharedFMul(o1, rp);
                            if (mul != (IRInsn*)0) { addend = o0; mnem = String.withCString("fmsub"); }
                        }
                    }
                    shared = mul != (IRInsn*)0;
                }
                if (mul == (IRInsn*)0) continue;
                _fuseKind.set((Hashable*)n.res(), (Object*)String.withCString("fma"));
                _fuseMnem.set((Hashable*)n.res(), (Object*)mnem);
                _fuseA.set((Hashable*)n.res(), (Object*)mul.ops().get((u32)0));
                _fuseB.set((Hashable*)n.res(), (Object*)mul.ops().get((u32)1));
                _fuseC.set((Hashable*)n.res(), (Object*)addend);
                if (shared) {
                    Object* c = sharedFused.get((Hashable*)mul.res());
                    if (c == (Object*)0) sharedMuls.add((Object*)mul.res());
                    sharedFused.set((Hashable*)mul.res(),
                                    (Object*)Number.withU32(c == (Object*)0 ? (u32)1 : ((Number*)c).asU32() + (u32)1));
                } else
                    _fusedAway.set((Hashable*)mul.res(), (Object*)mul.res());
            }
        }
        for (u32 i = (u32)0; i < sharedMuls.count(); i = i + (u32)1) {
            IRValue* mv = (IRValue*)sharedMuls.get(i);
            if (((Number*)sharedFused.get((Hashable*)mv)).asU32() == useCountOf(mv))
                _fusedAway.set((Hashable*)mv, (Object*)mv);
        }
        fuseIntMultiplyAdds(fn);
        fuseVectorMla(fn);
        computeShiftFusions(fn);
    }

    // a*b+c becomes madd, c-a*b msub (the reference explains). 32- and 64-bit
    // only, and the Mul must be immediately before its consumer.
    static bool isWordIntTy(String* t)
    {
        return t != (String*)0 && (IRType.is(t, tyI32) || IRType.is(t, tyU32)
                                || IRType.is(t, tyI64) || IRType.is(t, tyU64));
    }

    void fuseIntMultiplyAdds(IRFunc* fn)
    {
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1) {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1) {
                IRInsn* n = (IRInsn*)bb.insns().get(i);
                bool isAdd = n.isOp(opAdd);
                bool isSub = n.isOp(opSub);
                if (!isAdd && !isSub) continue;
                if (n.res() == (IRValue*)0 || n.ops().count() < (u32)2) continue;
                String* ty = n.res().ty();
                if (!isWordIntTy(ty)) continue;
                if (_fuseKind.get((Hashable*)n.res()) != (Object*)0) continue;
                IROperand* o0 = (IROperand*)n.ops().get((u32)0);
                IROperand* o1 = (IROperand*)n.ops().get((u32)1);
                IRInsn* prev = (i > (u32)0) ? (IRInsn*)bb.insns().get(i - (u32)1) : (IRInsn*)0;
                IRInsn* mul = (IRInsn*)0;
                IROperand* addend = (IROperand*)0;
                String* mnem = (String*)0;
                if (isAdd) {
                    mul = singleUseIMul(o0, prev, ty);
                    if (mul != (IRInsn*)0) { addend = o1; mnem = String.withCString("madd"); }
                    else {
                        mul = singleUseIMul(o1, prev, ty);
                        if (mul != (IRInsn*)0) { addend = o0; mnem = String.withCString("madd"); }
                    }
                } else {
                    mul = singleUseIMul(o1, prev, ty);
                    if (mul != (IRInsn*)0) { addend = o0; mnem = String.withCString("msub"); }
                }
                if (mul == (IRInsn*)0) continue;
                _fuseKind.set((Hashable*)n.res(), (Object*)String.withCString("ima"));
                _fuseMnem.set((Hashable*)n.res(), (Object*)mnem);
                _fuseA.set((Hashable*)n.res(), (Object*)mul.ops().get((u32)0));
                _fuseB.set((Hashable*)n.res(), (Object*)mul.ops().get((u32)1));
                _fuseC.set((Hashable*)n.res(), (Object*)addend);
                _fusedAway.set((Hashable*)mul.res(), (Object*)mul.res());
            }
        }
    }

    // acc + a*b becomes mla (integer lanes) or fmla (f32/f64 lanes), c - a*b
    // fmls, a*b - c fmls then fneg (the reference explains); the VMul must be
    // immediately before the add. Float lanes fuse as scalar code does.
    void fuseVectorMla(IRFunc* fn)
    {
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1) {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1) {
                IRInsn* n = (IRInsn*)bb.insns().get(i);
                bool isSub = n.isOp(opVSub);
                if ((!n.isOp(opVAdd) && !isSub) || n.res() == (IRValue*)0 || n.ops().count() < 2)
                    continue;
                String* lane = laneOf(n.res().ty());
                if (lane == (String*)0) continue;
                bool flt = CgCommon.isFloatTy(lane);
                if (isSub && !flt) continue;
                // Float lanes fuse only where the add is marked `contract`.
                if (flt && (n.pred() == (String*)0 || !n.pred().equals(String.withCString("contract")))) continue;
                if (_fuseKind.get((Hashable*)n.res()) != (Object*)0) continue;
                IROperand* o0 = (IROperand*)n.ops().get((u32)0);
                IROperand* o1 = (IROperand*)n.ops().get((u32)1);
                if (o0.kind() != (u8)OPK_USE || o1.kind() != (u8)OPK_USE) continue;
                IRInsn* prev = (i > (u32)0) ? (IRInsn*)bb.insns().get(i - (u32)1) : (IRInsn*)0;
                IRInsn* mul = singleUseVMul(o1, prev);
                IROperand* addend = o0;
                String* mnem = String.withCString(flt ? (isSub ? "fmls" : "fmla") : "mla");
                if (mul == (IRInsn*)0) {
                    mul = singleUseVMul(o0, prev);
                    addend = o1;
                    if (mul != (IRInsn*)0 && isSub)
                        _fuseNeg.set((Hashable*)n.res(), (Object*)n.res());
                }
                if (mul == (IRInsn*)0) continue;
                _fuseMnem.set((Hashable*)n.res(), (Object*)mnem);
                _fuseKind.set((Hashable*)n.res(), (Object*)String.withCString("vmla"));
                _fuseA.set((Hashable*)n.res(), (Object*)mul.ops().get((u32)0));
                _fuseB.set((Hashable*)n.res(), (Object*)mul.ops().get((u32)1));
                _fuseC.set((Hashable*)n.res(), (Object*)addend);
                _fusedAway.set((Hashable*)mul.res(), (Object*)mul.res());
            }
        }
    }

    IRInsn* singleUseVMul(IROperand* o, IRInsn* prev)
    {
        if (o.val() == (IRValue*)0 || useCountOf(o.val()) != (u32)1) return (IRInsn*)0;
        if (inMap(_fusedAway, o.val())) return (IRInsn*)0;
        Object* d = _defOf.get((Hashable*)o.val());
        if (d == (Object*)0) return (IRInsn*)0;
        IRInsn* n = (IRInsn*)d;
        if (!n.isOp(opVMul) || n.ops().count() < 2 || n.res() == (IRValue*)0)
            return (IRInsn*)0;
        if (((IROperand*)n.ops().get((u32)0)).kind() != (u8)OPK_USE || ((IROperand*)n.ops().get((u32)1)).kind() != (u8)OPK_USE)
            return (IRInsn*)0;
        if (n != prev) return (IRInsn*)0;
        return n;
    }

    IRInsn* singleUseIMul(IROperand* o, IRInsn* prev, String* ty)
    {
        if (o.kind() != (u8)OPK_USE || o.val() == (IRValue*)0) return (IRInsn*)0;
        if (useCountOf(o.val()) != (u32)1) return (IRInsn*)0;
        if (inMap(_fusedAway, o.val())) return (IRInsn*)0;
        Object* d = _defOf.get((Hashable*)o.val());
        if (d == (Object*)0) return (IRInsn*)0;
        IRInsn* n = (IRInsn*)d;
        if (!n.isOp(opMul) || n.ops().count() < 2 || n.res() == (IRValue*)0)
            return (IRInsn*)0;
        if (width(n.res().ty()) != width(ty)) return (IRInsn*)0;
        if (n != prev) return (IRInsn*)0;
        return n;
    }

    // Shifted register operand: `orr Rd, Rn, Rm, lsr #k`. arm64 lets a
    // data-processing instruction shift its SECOND source for free, so a
    // constant shift feeding one never needs to exist. It is not only the shift
    // that goes: in bit_ops both shift results were live at the `orr`, the pool
    // was exhausted, and each round-tripped through a frame slot — a store and a
    // reload apiece. Folding one removes five instructions from a fifteen-
    // instruction body, because the pressure that forced the spill goes too.
    //
    // The shift must be the instruction IMMEDIATELY BEFORE its consumer, for
    // the reason the FMA fusion documents: allocation runs BEFORE fusion, so it
    // may hand the shift's source register to something computed in between.
    //
    // Only the second operand can carry the shift, and only at 32 or 64 bits:
    // narrow values live sign-extended in their registers, so the shift would
    // act on the extension rather than on the value.
    void computeShiftFusions(IRFunc* fn)
    {
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1) {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1) {
                IRInsn* n = (IRInsn*)bb.insns().get(i);
                u16 op = n.opc();
                String* mn = (String*)0;
                if (op == opAdd) mn = String.withCString("add");
                else if (op == opSub) mn = String.withCString("sub");
                else if (op == opAnd) mn = String.withCString("and");
                else if (op == opOr)  mn = String.withCString("orr");
                else if (op == opXor) mn = String.withCString("eor");
                if (mn == (String*)0) continue;
                if (n.res() == (IRValue*)0 || n.ops().count() < (u32)2) continue;
                if (width(n.res().ty()) < (u32)4) continue;
                IROperand* o1 = (IROperand*)n.ops().get((u32)1);
                if (o1.kind() != (u8)OPK_USE || o1.val() == (IRValue*)0) continue;
                if (useCountOf(o1.val()) != (u32)1) continue;
                if (inMap(_fusedAway, o1.val())) continue;
                IRInsn* prev = (i > (u32)0) ? (IRInsn*)bb.insns().get(i - (u32)1) : (IRInsn*)0;
                if (prev == (IRInsn*)0 || prev.res() != o1.val()) continue;
                String* sh = (String*)0;
                if (prev.isOp(opShl))  sh = String.withCString("lsl");
                else if (prev.isOp(opLShr)) sh = String.withCString("lsr");
                else if (prev.isOp(opAShr)) sh = String.withCString("asr");
                if (sh == (String*)0 || prev.ops().count() < (u32)2) continue;
                if (((IROperand*)prev.ops().get((u32)0)).kind() != (u8)OPK_USE) continue;
                if (width(prev.res().ty()) != width(n.res().ty())) continue;
                // A LOGICAL right shift of a SIGNED value needs the
                // zero-extension dance the normal path does; keep it out.
                if (prev.isOp(opLShr) && isSignedTy(prev.res().ty()))
                    continue;
                i64 k = (i64)-1;
                IROperand* ko = (IROperand*)prev.ops().get((u32)1);
                if (ko.kind() == (u8)OPK_IMMI) k = ko.imm();
                else if (ko.kind() == (u8)OPK_USE) {
                    Object* kd = _defOf.get((Hashable*)ko.val());
                    if (kd != (Object*)0) {
                        IRInsn* kn = (IRInsn*)kd;
                        if (kn.isOp(opConst) && kn.ops().count() >= 1
                            && ((IROperand*)kn.ops().get((u32)0)).kind() == (u8)OPK_IMMI)
                            k = ((IROperand*)kn.ops().get((u32)0)).imm();
                    }
                }
                u32 dw = width(n.res().ty()) == (u32)8 ? (u32)64 : (u32)32;
                if (k < (i64)0 || k >= (i64)dw) continue;
                _fuseKind.set((Hashable*)n.res(), (Object*)String.withCString("shiftop"));
                _fuseMnem.set((Hashable*)n.res(), (Object*)mn);
                _fuseA.set((Hashable*)n.res(), (Object*)n.ops().get((u32)0));
                _fuseSrc.set((Hashable*)n.res(), (Object*)prev.ops().get((u32)0));
                _fuseSh.set((Hashable*)n.res(), (Object*)sh);
                _fuseAmt.set((Hashable*)n.res(), (Object*)Number.with((u32)k));
                _fusedAway.set((Hashable*)prev.res(), (Object*)prev.res());
            }
        }
    }

    // A scalar FMul with more than one use whose operands are both still live
    // at read position `rp` (see fuseMultiplyAdds), or null.
    IRInsn* sharedFMul(IROperand* o, i32 rp)
    {
        if (_hasAsm) return (IRInsn*)0;   // homed nothing: no intervals to trust, as the reference
        if (o.kind() != (u8)OPK_USE || o.val() == (IRValue*)0) return (IRInsn*)0;
        if (useCountOf(o.val()) < (u32)2) return (IRInsn*)0;
        if (inMap(_fusedAway, o.val())) return (IRInsn*)0;
        Object* d = _defOf.get((Hashable*)o.val());
        if (d == (Object*)0) return (IRInsn*)0;
        IRInsn* n = (IRInsn*)d;
        if (!n.isOp(opFMul) || n.ops().count() < 2)
            return (IRInsn*)0;
        for (u32 k = (u32)0; k < (u32)2; k = k + (u32)1) {
            IROperand* m = (IROperand*)n.ops().get(k);
            if (m.kind() != (u8)OPK_USE) continue;
            if (m.val() == (IRValue*)0 || _end.get((Hashable*)m.val()) == (Object*)0) return (IRInsn*)0;
            if (endOf(m.val()) < rp) return (IRInsn*)0;
            // A phi whose register its back-edge value was coalesced onto holds
            // that value from its definition on, whatever the phi's interval
            // says: not safe to read late.
            if (inSet(_phiRes, m.val()) && sharesHome(m.val())) return (IRInsn*)0;
        }
        return n;
    }

    // Does another value have v's home register?
    bool sharesHome(IRValue* v)
    {
        Object* h = _home.get((Hashable*)v);
        if (h == (Object*)0) return false;
        Array* ks = _home.allKeys();
        for (u32 i = (u32)0; i < ks.count(); i = i + (u32)1) {
            IRValue* k = (IRValue*)ks.get(i);
            if (k != v && ((String*)_home.get((Hashable*)k)).equals((String*)h)) return true;
        }
        return false;
    }

    i32 linStartOf(IRValue* v)
    { Object* o = _linearStart.get((Hashable*)v); return o == (Object*)0 ? (i32)0 : ((Number*)o).asI32(); }

    IRInsn* singleUseFMul(IROperand* o, IRInsn* prev)
    {
        if (o.kind() != (u8)OPK_USE || o.val() == (IRValue*)0) return (IRInsn*)0;
        if (useCountOf(o.val()) != (u32)1) return (IRInsn*)0;
        if (inMap(_fusedAway, o.val())) return (IRInsn*)0;
        Object* d = _defOf.get((Hashable*)o.val());
        if (d == (Object*)0) return (IRInsn*)0;
        IRInsn* n = (IRInsn*)d;
        if (!n.isOp(opFMul) || n.ops().count() < 2)
            return (IRInsn*)0;
        if (n != prev) return (IRInsn*)0;      // adjacency (bug 34)
        return n;
    }

    void emitFused(IRInsn* n)
    {
        String* kind = (String*)_fuseKind.get((Hashable*)n.res());
        String* ty = n.res().ty();
        if (kind.equals(String.withCString("scvtf"))) {
            IROperand* src = (IROperand*)_fuseSrc.get((Hashable*)n.res());
            // At the source's width, as emitIntToFp (a 64-bit one in a slot).
            String* s = operandReg(src, String.withCString(width(opType(src)) >= (u32)8 ? "x16" : "w16"));
            String* d = resultReg(n.res(), fregName((u32)0, ty));
            bool sgn = ((Number*)_fuseSigned.get((Hashable*)n.res())).asI32() != (i32)0;
            _out.appendFormat("    %s %s, %s, #%lu\n", sgn ? "scvtf" : "ucvtf",
                              d.cString(), s.cString(),
                              ((Number*)_fuseBits.get((Hashable*)n.res())).asU32());
            storeReg(d, n.res());
            return;
        }
        if (kind.equals(String.withCString("shiftop"))) {
            String* ra = operandReg((IROperand*)_fuseA.get((Hashable*)n.res()), scratchName((u32)16, ty));
            String* rs = operandReg((IROperand*)_fuseSrc.get((Hashable*)n.res()), scratchName((u32)17, ty));
            String* d = resultReg(n.res(), scratchName((u32)16, ty));
            _out.appendFormat("    %s %s, %s, %s, %s #%lu\n",
                              ((String*)_fuseMnem.get((Hashable*)n.res())).cString(),
                              d.cString(), ra.cString(), rs.cString(),
                              ((String*)_fuseSh.get((Hashable*)n.res())).cString(),
                              ((Number*)_fuseAmt.get((Hashable*)n.res())).asU32());
            canonicaliseUnlessProven(d, n.res());
            storeReg(d, n.res());
            return;
        }
        if (kind.equals(String.withCString("vmla"))) {
            String* arr = neonArr(laneOf(ty));
            u32 va = vecIndex(((IROperand*)_fuseA.get((Hashable*)n.res())).val());
            u32 vb = vecIndex(((IROperand*)_fuseB.get((Hashable*)n.res())).val());
            u32 vc = vecIndex(((IROperand*)_fuseC.get((Hashable*)n.res())).val());
            u32 vd = vecIndex(n.res());
            // A lane of a group's vector as one factor: the by-element forms.
            Object* la = _laneOf.get((Hashable*)((IROperand*)_fuseA.get((Hashable*)n.res())).val());
            Object* lb = _laneOf.get((Hashable*)((IROperand*)_fuseB.get((Hashable*)n.res())).val());
            bool lane = la != (Object*)0 || lb != (Object*)0;
            String* mn = (String*)_fuseMnem.get((Hashable*)n.res());
            bool flt = !mn.equals(String.withCString("mla"));
            String* fb = String.withCString("v");
            if (lane)
                fb.appendFormat("%lu.%s[%lu]", lb != (Object*)0 ? vb : va,
                                (flt && IRType.is(laneOf(ty), tyF64)) ? "d" : "s",
                                ((Number*)(lb != (Object*)0 ? lb : la)).asU32());
            else
                fb.appendFormat("%lu.%s", vb, arr.cString());
            if (lane && lb == (Object*)0) va = vb;
            if (vd != vc && (vd == va || vd == vb) && !flt) {
                _out.appendFormat("    mul v16.%s, v%lu.%s, %s\n", arr.cString(), va, arr.cString(), fb.cString());
                _out.appendFormat("    add v%lu.%s, v%lu.%s, v16.%s\n", vd, arr.cString(), vc, arr.cString(), arr.cString());
            } else {
                u32 acc = (vd != vc && (vd == va || vd == vb)) ? (u32)16 : vd;
                if (acc != vc)
                    _out.appendFormat("    orr v%lu.16b, v%lu.16b, v%lu.16b\n", acc, vc, vc);
                _out.appendFormat("    %s v%lu.%s, v%lu.%s, %s\n", mn.cString(), acc, arr.cString(), va, arr.cString(), fb.cString());
                if (acc != vd)
                    _out.appendFormat("    orr v%lu.16b, v%lu.16b, v%lu.16b\n", vd, acc, acc);
            }
            if (_fuseNeg.get((Hashable*)n.res()) != (Object*)0)
                _out.appendFormat("    fneg v%lu.%s, v%lu.%s\n", vd, arr.cString(), vd, arr.cString());
            return;
        }
        if (kind.equals(String.withCString("ima"))) {
            String* ia = operandReg((IROperand*)_fuseA.get((Hashable*)n.res()), scratchName((u32)15, ty));
            String* ib = operandReg((IROperand*)_fuseB.get((Hashable*)n.res()), scratchName((u32)16, ty));
            String* ic = operandReg((IROperand*)_fuseC.get((Hashable*)n.res()), scratchName((u32)17, ty));
            String* id = resultReg(n.res(), scratchName((u32)16, ty));
            _out.appendFormat("    %s %s, %s, %s, %s\n",
                              ((String*)_fuseMnem.get((Hashable*)n.res())).cString(),
                              id.cString(), ia.cString(), ib.cString(), ic.cString());
            storeReg(id, n.res());
            return;
        }
        String* ra = operandReg((IROperand*)_fuseA.get((Hashable*)n.res()), fregName((u32)0, ty));
        String* rb = operandReg((IROperand*)_fuseB.get((Hashable*)n.res()), fregName((u32)1, ty));
        String* rc = operandReg((IROperand*)_fuseC.get((Hashable*)n.res()), fregName((u32)2, ty));
        String* d = resultReg(n.res(), fregName((u32)0, ty));
        _out.appendFormat("    %s %s, %s, %s, %s\n",
                          ((String*)_fuseMnem.get((Hashable*)n.res())).cString(),
                          d.cString(), ra.cString(), rb.cString(), rc.cString());
        storeReg(d, n.res());
    }

    // ── No-wrap (induction-bound) analysis ───────────────────────────────
    //
    // A U8/U16 arithmetic result is masked back into its width after every op.
    // When the value provably cannot reach past that width, masked and unmasked
    // are the same value and the uxtb/uxth can go — which matters most on the
    // loop-carried critical path the mask otherwise sits on.
    //
    // Bounds are UNSIGNED upper bounds. The reference computes them in 64 bits;
    // there is no 64-bit integer here, so UNBOUNDED is the u32 sentinel
    // 0xFFFFFFFF. That coincides with a genuine U32 upper bound, which is
    // harmless: every place the two would differ, the bound is compared against
    // a U8 or U16 type max and fails either way, or it caps a recursion at a
    // value the default already supplies.
    Map* _noCanon;         // results whose canonicalising extend can be dropped
    Map* _guardBound;      // value -> the upper bound a dominating guard proves
    Map* _ubMemo;          // value -> its memoised clean bound

    static u32 UNBOUNDED(void) { return (u32)$FFFF_FFFF; }

    // The unsigned maximum a canonicalised value of this type can hold. Only
    // the unsigned narrow types are bounded — a negative signed value reads as
    // a huge unsigned one, and pointers, memory and floats are not ranged.
    static u32 typeMaxU(String* t)
    {
        if (t == (String*)0) return UNBOUNDED();
        if (IRType.is(t, tyBool) || IRType.is(t, tyU8))
            return (u32)$FF;
        if (IRType.is(t, tyU16)) return $FFFF;
        if (IRType.is(t, tyU32)) return $FFFF_FFFF;
        return UNBOUNDED();
    }

    static u32 satAdd(u32 a, u32 b)
    {
        u32 s = a + b;
        return s < a ? UNBOUNDED() : s;
    }

    static u32 satMul(u32 a, u32 b)
    {
        if (a == (u32)0 || b == (u32)0) return (u32)0;
        u32 p = a * b;
        return p / a != b ? UNBOUNDED() : p;
    }

    // The value a use holds AFTER canonicalisation, memoised. A cycle resolves
    // to the type maximum.
    u32 ubClean(IRValue* v, Array* visiting)
    {
        Object* m = _ubMemo.get((Hashable*)v);
        if (m != (Object*)0) return ((Number*)m).asU32();
        u32 tmax = typeMaxU(v.ty());
        if (hasVal(visiting, v)) return tmax;              // a cycle: be conservative
        visiting.add((Object*)v);
        u32 raw = ubRaw(v, visiting, tmax, false);
        removeVal(visiting, v);
        u32 r = raw < tmax ? raw : tmax;
        _ubMemo.set((Hashable*)v, (Object*)Number.withU32(r));
        return r;
    }

    static void removeVal(Array* a, IRValue* v)
    {
        for (u32 i = (u32)0; i < a.count(); i = i + (u32)1)
            if ((IRValue*)a.get(i) == v) { a.removeAt(i); return; }
    }

    // The PRE-mask arithmetic magnitude, from the safe ops only. Anything else
    // is unbounded — a give-up for ARITHMETIC must say unbounded, not typeMax,
    // or the caller would wrongly drop a mask that is doing real work.
    u32 ubRaw(IRValue* v, Array* visiting, u32 tmax, bool ignoreGuard)
    {
        Object* dd = _defOf.get((Hashable*)v);
        // A parameter or entry-live narrow value is canonicalised on entry, so
        // it is <= typeMax, and that IS a sound bound.
        if (dd == (Object*)0) return tmax;
        IRInsn* d = (IRInsn*)dd;
        // A guard proves v <= B at every use it dominates, and the pass that
        // records one only does so when ALL of v's non-guard uses are so
        // dominated. It also CAPS the recursion, which is what keeps a chain of
        // guarded increments bounded instead of compounding the stride.
        //
        // But the bound holds at uses DOMINATED by the guard, not at the guard
        // comparison itself: that compare reads v's raw, pre-mask value. So
        // when deciding whether v's OWN definition may skip its mask, v's own
        // guard bound is ignored — nested operands still use theirs, soundly,
        // because they are dominated.
        if (!ignoreGuard) {
            Object* gb = _guardBound.get((Hashable*)v);
            if (gb != (Object*)0) return ((Number*)gb).asU32();
        }
        u16 op = d.opc();
        if (op == opConst) {
            if (d.ops().count() < (u32)1) return UNBOUNDED();
            return immBound((IROperand*)d.ops().get((u32)0));
        }
        if (op == opAdd) {
            if (d.ops().count() < (u32)2) return UNBOUNDED();
            return satAdd(opBound(d, (u32)0, visiting), opBound(d, (u32)1, visiting));
        }
        if (op == opMul) {
            if (d.ops().count() < (u32)2) return UNBOUNDED();
            return satMul(opBound(d, (u32)0, visiting), opBound(d, (u32)1, visiting));
        }
        if (op == opShl) {
            // Only a CONSTANT shift has a known multiplier; a variable one can
            // push bits arbitrarily high, so it keeps its mask.
            if (d.ops().count() < (u32)2) return UNBOUNDED();
            IROperand* sh = (IROperand*)d.ops().get((u32)1);
            if (sh.kind() != (u8)OPK_IMMI || sh.imm() < (i32)0 || sh.imm() >= (i32)32)
                return UNBOUNDED();
            return satMul(opBound(d, (u32)0, visiting), (u32)1 << (u32)sh.imm());
        }
        if (op == opAnd) {
            if (d.ops().count() < (u32)2) return UNBOUNDED();
            u32 a = opBound(d, (u32)0, visiting);
            u32 b = opBound(d, (u32)1, visiting);
            return a < b ? a : b;
        }
        if (op == opZExt) {
            if (d.ops().count() < (u32)1) return UNBOUNDED();
            return opBound(d, (u32)0, visiting);
        }
        if (op == opPhi) {
            // Every input is <= its own type max, so the phi is too — and a
            // loop guard may tighten that further.
            Object* gb = _guardBound.get((Hashable*)v);
            return gb != (Object*)0 ? ((Number*)gb).asU32() : tmax;
        }
        // Sub (which can underflow), Or, Xor, calls, loads…
        return UNBOUNDED();
    }

    u32 opBound(IRInsn* d, u32 i, Array* visiting)
    {
        IROperand* o = (IROperand*)d.ops().get(i);
        if (o.kind() == (u8)OPK_IMMI) return immBound(o);
        if (o.kind() == (u8)OPK_USE && o.val() != (IRValue*)0) return ubClean(o.val(), visiting);
        return UNBOUNDED();
    }

    static u32 immBound(IROperand* o)
    {
        if (o.kind() != (u8)OPK_IMMI) return UNBOUNDED();
        if (o.uimm()) return (u32)o.imm();
        return o.imm() >= (i32)0 ? (u32)o.imm() : UNBOUNDED();
    }

    void computeNoWrap(IRFunc* fn)
    {
        _noCanon = new Map();
        _guardBound = new Map();
        _ubMemo = new Map();
        u32 nb = fn.blocks().count();
        if (nb == (u32)0) return;
        Array* succs = new Array();
        Array* preds = new Array();
        buildCFG(fn, succs, preds);
        headerGuards(fn, succs, preds);
        exitGuards(fn, preds);
        decideNoCanon(fn);
    }

    void buildCFG(IRFunc* fn, Array* succs, Array* preds)
    {
        u32 nb = fn.blocks().count();
        for (u32 i = (u32)0; i < nb; i = i + (u32)1) {
            succs.add((Object*)new Array());
            preds.add((Object*)new Array());
        }
        for (u32 si = (u32)0; si < nb; si = si + (u32)1) {
            IRInsn* t = ((IRBlock*)fn.blocks().get(si)).term();
            if (t == (IRInsn*)0) continue;
            for (u32 k = (u32)0; k < t.ops().count(); k = k + (u32)1) {
                IROperand* o = (IROperand*)t.ops().get(k);
                if (o.kind() != (u8)OPK_BLOCK || o.blk() == (IRBlock*)0) continue;
                i32 ti = blockIndexOf(fn, o.blk());
                if (ti < (i32)0) continue;
                ((Array*)succs.get(si)).add((Object*)Number.with((i32)ti));
                ((Array*)preds.get((u32)ti)).add((Object*)Number.with((i32)si));
            }
        }
    }

    // For each block, the body of the innermost loop holding it (the smallest
    // natural loop; the earliest header on a tie), or an empty array.
    Array* innermostLoopBodies(IRFunc* fn)
    {
        u32 nb = fn.blocks().count();
        Array* succs = new Array();
        Array* preds = new Array();
        buildCFG(fn, succs, preds);
        Array* inner = new Array();
        for (u32 i = (u32)0; i < nb; i = i + (u32)1)
            inner.add((Object*)new Array());
        for (u32 hi = (u32)0; hi < nb; hi = hi + (u32)1) {
            Array* body = loopBodyOf(fn, succs, preds, hi);
            if (body == (Array*)0) continue;
            for (u32 k = (u32)0; k < body.count(); k = k + (u32)1) {
                u32 b = (u32)((Number*)body.get(k)).asI32();
                Array* had = (Array*)inner.get(b);
                if (had.count() == (u32)0 || body.count() < had.count())
                    inner.set(b, (Object*)body);
            }
        }
        return inner;
    }

    // Does the edge from b to t leave b's innermost loop? A cold stub is for a
    // loop's exit, taken once: on an edge within the loop (an if-else's join)
    // its jump out and back runs every pass (sieve on an M3 Max: 1.23 s to
    // 1.58 s; on a Pi 5, linked against libRuntime as programs are, 4.40 s
    // to 4.76 s). An edge from outside any loop: yes.
    bool edgeLeavesLoop(IRBlock* b, IRBlock* t)
    {
        i32 bi = blockIndexOf(_fn, b);
        i32 ti = blockIndexOf(_fn, t);
        if (bi < (i32)0 || ti < (i32)0 || _innerBody == (Array*)0)
            return true;
        Array* body = (Array*)_innerBody.get((u32)bi);
        return body.count() == (u32)0 || !hasIdx(body, (u32)ti);
    }

    // A back edge L->H makes H a loop header; the body is H plus every block
    // that reaches L without passing through H. Using the PRECISE body rather
    // than the [header..latch] index span keeps a sibling exit block that merely
    // SITS inside that span out of the loop, so the guard's exit edge is
    // correctly seen to leave it.
    Array* loopBodyOf(IRFunc* fn, Array* succs, Array* preds, u32 hidx)
    {
        Array* body = (Array*)0;
        u32 nb = fn.blocks().count();
        for (u32 li = (u32)0; li < nb; li = li + (u32)1) {
            Array* ss = (Array*)succs.get(li);
            bool backEdge = false;
            for (u32 k = (u32)0; k < ss.count(); k = k + (u32)1)
                if ((u32)((Number*)ss.get(k)).asI32() == hidx && hidx <= li) backEdge = true;
            if (!backEdge) continue;
            if (body == (Array*)0) { body = new Array(); body.add((Object*)Number.with((i32)hidx)); }
            Array* wl = new Array();
            wl.add((Object*)Number.with((i32)li));
            while (wl.count() > (u32)0) {
                u32 n = (u32)((Number*)wl.get(wl.count() - (u32)1)).asI32();
                wl.removeAt(wl.count() - (u32)1);
                if (hasIdx(body, n)) continue;
                body.add((Object*)Number.with((i32)n));
                if (n == hidx) continue;
                Array* ps = (Array*)preds.get(n);
                for (u32 k = (u32)0; k < ps.count(); k = k + (u32)1) wl.add(ps.get(k));
            }
        }
        return body;
    }

    static bool hasIdx(Array* a, u32 v)
    {
        for (u32 i = (u32)0; i < a.count(); i = i + (u32)1)
            if ((u32)((Number*)a.get(i)).asI32() == v) return true;
        return false;
    }

    // A loop header whose terminator tests `phi <ult/ule B` on the in-loop edge
    // bounds that phi by B.
    void headerGuards(IRFunc* fn, Array* succs, Array* preds)
    {
        u32 nb = fn.blocks().count();
        for (u32 hi = (u32)0; hi < nb; hi = hi + (u32)1) {
            Array* body = loopBodyOf(fn, succs, preds, hi);
            if (body == (Array*)0) continue;                 // not a loop header
            IRBlock* H = (IRBlock*)fn.blocks().get(hi);
            IRInsn* term = H.term();
            if (term == (IRInsn*)0 || !term.isOp(opCondBranch)) continue;
            if (term.ops().count() < (u32)3) continue;
            IROperand* c = (IROperand*)term.ops().get((u32)0);
            if (c.kind() != (u8)OPK_USE || c.val() == (IRValue*)0) continue;
            Object* cd = _defOf.get((Hashable*)c.val());
            if (cd == (Object*)0) continue;
            IRInsn* cmp = (IRInsn*)cd;
            if (!cmp.isOp(opICmp) || cmp.ops().count() < 2) continue;
            IROperand* o0 = (IROperand*)cmp.ops().get((u32)0);
            IROperand* o1 = (IROperand*)cmp.ops().get((u32)1);
            bool phiIs0 = isHeaderPhi(H, o0);
            bool phiIs1 = isHeaderPhi(H, o1);
            if (phiIs0 == phiIs1) continue;                  // exactly one side a phi
            IROperand* phiOp = phiIs0 ? o0 : o1;
            IROperand* boundOp = phiIs0 ? o1 : o0;
            // SOUNDNESS: the guard bounds the phi only if every in-loop block is
            // reached THROUGH this branch — exactly one target stays in the loop
            // and the other exits. Then the only way past the header into the
            // loop is the body edge, so the predicate holds at every in-loop use.
            i32 trueIdx = blockIndexOf(fn, ((IROperand*)term.ops().get((u32)1)).blk());
            i32 falseIdx = blockIndexOf(fn, ((IROperand*)term.ops().get((u32)2)).blk());
            bool trueIn = trueIdx >= (i32)0 && hasIdx(body, (u32)trueIdx);
            bool falseIn = falseIdx >= (i32)0 && hasIdx(body, (u32)falseIdx);
            if (trueIn == falseIn) continue;
            String* eff = phiIs0 ? cmp.pred() : swapPred(cmp.pred());
            if (!trueIn) eff = negatePred(eff);               // the body is the false edge
            // Only an unsigned upper bound gives a sound zero-extended bound.
            if (!eff.equals(String.withCString("ULT")) && !eff.equals(String.withCString("ULE")))
                continue;
            u32 b;
            if (boundOp.kind() == (u8)OPK_IMMI) b = immBound(boundOp);
            else if (boundOp.kind() == (u8)OPK_USE) b = ubClean(boundOp.val(), new Array());
            else continue;
            if (b == UNBOUNDED()) continue;
            // `phi < b` implies `phi <= b`, so b is a safe over-estimate for both.
            _guardBound.set((Hashable*)phiOp.val(), (Object*)Number.withU32(b));
            _ubMemo = new Map();                              // bounds changed
        }
    }

    static bool isHeaderPhi(IRBlock* H, IROperand* o)
    {
        if (o.kind() != (u8)OPK_USE || o.val() == (IRValue*)0) return false;
        for (u32 i = (u32)0; i < H.phis().count(); i = i + (u32)1) {
            IRInsn* p = (IRInsn*)H.phis().get(i);
            if (p.res() == o.val()) return true;
        }
        return false;
    }

    static String* swapPred(String* p)
    {
        if (p == (String*)0) return p;
        if (p.equals(String.withCString("ULT"))) return String.withCString("UGT");
        if (p.equals(String.withCString("UGT"))) return String.withCString("ULT");
        if (p.equals(String.withCString("ULE"))) return String.withCString("UGE");
        if (p.equals(String.withCString("UGE"))) return String.withCString("ULE");
        if (p.equals(String.withCString("SLT"))) return String.withCString("SGT");
        if (p.equals(String.withCString("SGT"))) return String.withCString("SLT");
        if (p.equals(String.withCString("SLE"))) return String.withCString("SGE");
        if (p.equals(String.withCString("SGE"))) return String.withCString("SLE");
        return p;
    }

    // A var-trip-unrolled loop re-checks `k <= bound` before every replicated
    // body, so the increment feeding the next step is bounded by that check even
    // though it is not a loop-header phi. Generalise to ANY CondBranch on an
    // unsigned upper-bound compare whose continue edge dominates every non-guard
    // use of the value — which caps the otherwise-compounding `k += stride`
    // chain so its uxtb/uxth can drop.
    void exitGuards(IRFunc* fn, Array* preds)
    {
        u32 nb = fn.blocks().count();
        Array* dom = computeDominators(fn, preds);
        Map* useBlk = new Map();
        Map* useIn = new Map();
        collectUseSites(fn, useBlk, useIn);
        for (u32 bg = (u32)0; bg < nb; bg = bg + (u32)1) {
            IRInsn* term = ((IRBlock*)fn.blocks().get(bg)).term();
            if (term == (IRInsn*)0 || !term.isOp(opCondBranch)) continue;
            if (term.ops().count() < (u32)3) continue;
            IROperand* c = (IROperand*)term.ops().get((u32)0);
            if (c.kind() != (u8)OPK_USE || c.val() == (IRValue*)0) continue;
            Object* cd = _defOf.get((Hashable*)c.val());
            if (cd == (Object*)0) continue;
            IRInsn* cmp = (IRInsn*)cd;
            if (!cmp.isOp(opICmp) || cmp.ops().count() < 2) continue;
            IROperand* o0 = (IROperand*)cmp.ops().get((u32)0);
            IROperand* o1 = (IROperand*)cmp.ops().get((u32)1);
            // Exactly one side a value to bound; the other the bound.
            IROperand* vOp = (IROperand*)0;
            IROperand* bOp = (IROperand*)0;
            bool vIs0 = true;
            if (o0.kind() == (u8)OPK_USE) { vOp = o0; bOp = o1; }
            else if (o1.kind() == (u8)OPK_USE) { vOp = o1; bOp = o0; vIs0 = false; }
            if (vOp == (IROperand*)0) continue;
            String* eff = vIs0 ? cmp.pred() : swapPred(cmp.pred());
            i32 ct;
            if (eff.equals(String.withCString("ULT")) || eff.equals(String.withCString("ULE"))) {
                ct = blockIndexOf(fn, ((IROperand*)term.ops().get((u32)1)).blk());
            } else {
                String* ne = negatePred(eff);
                if (!ne.equals(String.withCString("ULT")) && !ne.equals(String.withCString("ULE")))
                    continue;
                ct = blockIndexOf(fn, ((IROperand*)term.ops().get((u32)2)).blk());
            }
            if (ct < (i32)0) continue;
            // SOUNDNESS: the continue target's ONLY predecessor must be the
            // guard block, so the only way to reach it is across the v <= B
            // edge. A multi-pred target could be entered on a path that skips
            // the guard entirely, where v may exceed B — dominance of the uses
            // is not enough on its own.
            if (((Array*)preds.get((u32)ct)).count() != (u32)1) continue;
            u32 B;
            if (bOp.kind() == (u8)OPK_IMMI) { B = immBound(bOp); }
            else if (bOp.kind() == (u8)OPK_USE) { B = ubClean(bOp.val(), new Array()); }
            else continue;
            if (B == UNBOUNDED()) continue;
            if (!allUsesDominated(useBlk, useIn, vOp.val(), cmp, dom, (u32)ct)) continue;
            Object* cur = _guardBound.get((Hashable*)vOp.val());
            if (cur == (Object*)0 || ((Number*)cur).asU32() > B) {
                _guardBound.set((Hashable*)vOp.val(), (Object*)Number.withU32(B));
                _ubMemo = new Map();
            }
        }
    }

    // Every use of v, except the guard's own compare, must sit in a block
    // dominated by the continue target — that is what makes v <= B hold there.
    static bool allUsesDominated(Map* useBlk, Map* useIn, IRValue* v, IRInsn* cmp,
                                 Array* dom, u32 ct)
    {
        Object* bs = useBlk.get((Hashable*)v);
        if (bs == (Object*)0) return true;
        Array* blocks = (Array*)bs;
        Array* insns = (Array*)useIn.get((Hashable*)v);
        for (u32 u = (u32)0; u < blocks.count(); u = u + (u32)1) {
            if ((IRInsn*)insns.get(u) == cmp) continue;       // the guard test itself
            u32 bi = (u32)((Number*)blocks.get(u)).asI32();
            if (!((BitSet*)dom.get(bi)).has(ct)) return false;
        }
        return true;
    }

    void collectUseSites(IRFunc* fn, Map* useBlk, Map* useIn)
    {
        for (u32 bi = (u32)0; bi < fn.blocks().count(); bi = bi + (u32)1) {
            IRBlock* bb = (IRBlock*)fn.blocks().get(bi);
            recUses(useBlk, useIn, bb.phis(), bi);
            recUses(useBlk, useIn, bb.insns(), bi);
            if (bb.term() != (IRInsn*)0) recUse(useBlk, useIn, bb.term(), bi);
        }
    }

    static void recUses(Map* useBlk, Map* useIn, Array* list, u32 bi)
    {
        for (u32 i = (u32)0; i < list.count(); i = i + (u32)1)
            recUse(useBlk, useIn, (IRInsn*)list.get(i), bi);
    }

    static void recUse(Map* useBlk, Map* useIn, IRInsn* n, u32 bi)
    {
        for (u32 k = (u32)0; k < n.ops().count(); k = k + (u32)1) {
            IROperand* o = (IROperand*)n.ops().get(k);
            if (o.kind() != (u8)OPK_USE || o.val() == (IRValue*)0) continue;
            Object* have = useBlk.get((Hashable*)o.val());
            Array* bs;
            Array* ins;
            if (have == (Object*)0) {
                bs = new Array(); ins = new Array();
                useBlk.set((Hashable*)o.val(), (Object*)bs);
                useIn.set((Hashable*)o.val(), (Object*)ins);
            } else {
                bs = (Array*)have;
                ins = (Array*)useIn.get((Hashable*)o.val());
            }
            bs.add((Object*)Number.with((i32)bi));
            ins.add((Object*)n);
        }
    }

    // Iterative dominators: dom[n] = {n} union the intersection of its
    // predecessors' sets, block 0 the entry. Bit sets: as arrays of block
    // numbers, each intersection scanned one array per element of the other,
    // cubic in the blocks, and a function of a few thousand blocks (a module
    // of 1,600 classes calls them all from main) spent most of its compile
    // here (issue #18).
    Array* computeDominators(IRFunc* fn, Array* preds)
    {
        u32 nb = fn.blocks().count();
        Array* dom = new Array();
        for (u32 i = (u32)0; i < nb; i = i + (u32)1) {
            BitSet* set = BitSet.withCapacity(nb);
            if (i == (u32)0) set.add((u32)0);
            else for (u32 k = (u32)0; k < nb; k = k + (u32)1) set.add(k);
            dom.add((Object*)set);
        }
        BitSet* it = BitSet.withCapacity(nb);
        bool changed = true;
        while (changed) {
            changed = false;
            for (u32 n = (u32)1; n < nb; n = n + (u32)1) {
                Array* ps = (Array*)preds.get(n);
                bool first = true;
                for (u32 k = (u32)0; k < ps.count(); k = k + (u32)1) {
                    u32 pi = (u32)((Number*)ps.get(k)).asI32();
                    if (first) it.copyFrom((BitSet*)dom.get(pi));
                    else it.intersectWith((BitSet*)dom.get(pi));
                    first = false;
                }
                if (first) it.minusWith(it);   // no predecessors: the empty set
                it.add(n);
                BitSet* cur = (BitSet*)dom.get(n);
                if (!it.sameAs(cur)) { cur.copyFrom(it); changed = true; }
            }
        }
        return dom;
    }

    void decideNoCanon(IRFunc* fn)
    {
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1) {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1) {
                IRInsn* n = (IRInsn*)bb.insns().get(i);
                if (n.res() == (IRValue*)0) continue;
                String* t = n.res().ty();
                if (!IRType.is(t, tyU8) && !IRType.is(t, tyU16))
                    continue;
                u16 op = n.opc();
                if (op != opAdd && op != opMul
                 && op != opShl && op != opAnd
                 && op != opZExt
                 && op != opConst) continue;   // a literal already in range
                // ignoreGuard: this value's OWN guard must not let its
                // definition drop the mask — the guard compare reads it
                // pre-mask.
                u32 raw = ubRaw(n.res(), new Array(), typeMaxU(t), true);
                if (raw <= typeMaxU(t)) _noCanon.set((Hashable*)n.res(), (Object*)n.res());
            }
        }
    }

    // ── Module-level data ────────────────────────────────────────────────
    //
    // Globals, string literals, vtables and load-time constructors. A global's
    // slot is sized in THIS target's widths, not the shared layout's: a pointer
    // is 8 bytes here, so a 2-byte reservation would let an 8-byte store spill
    // into the adjacent global — and an ARC release's load-old would then read
    // a garbage neighbour as a pointer.
    bool _initHeaderDone;
    bool _uninitHeaderDone;

    void emitModuleData(IRModule* m)
    {
        _initHeaderDone = false;
        _uninitHeaderDone = false;
        emitDataGlobals(m);
        emitStringLits(m);
        emitVTables(m);
        bool simdInit = _simdNames != (Array*)0 && _simdNames.count() > (u32)0;
        bool largeInit = _heapLarge != (Array*)0 && _heapLarge.count() > (u32)0;
        if (m.modinits().count() > (u32)0 || simdInit || largeInit) {
            // dyld (and the XTOS loader's equivalent scan) runs everything in
            // __mod_init_func before main, which is what drives the XG-NIB
            // object factories' self-registration with no per-app code.
            _out.appendCString("\n// Load-time constructors\n");
            _out.appendCString("    .section __DATA,__mod_init_func,mod_init_funcs\n");
            _out.appendCString("    .p2align 3\n");
            // The large globals' storage first: every later constructor may
            // touch them (#646).
            if (largeInit)
                _out.appendCString("    .quad ___xt_large_init\n");
            if (simdInit)
                _out.appendCString("    .quad ___xt_simd_init\n");
            for (u32 i = (u32)0; i < m.modinits().count(); i = i + (u32)1)
                _out.appendFormat("    .quad _%s\n", ((String*)m.modinits().get(i)).cString());
        }
    }

    void initHeader(void)
    {
        if (_initHeaderDone) return;
        _out.appendCString("\n// Module data (initialised)\n");
        _out.appendCString("    .section __DATA,__data\n");
        _initHeaderDone = true;
    }

    void emitDataGlobals(IRModule* m)
    {
        for (u32 i = (u32)0; i < m.syms().count(); i = i + (u32)1) {
            IRSymbol* sym = (IRSymbol*)m.syms().get(i);
            if (sym.kind() != (u8)SYM_DATAGLOBAL) continue;
            if (sym.globalTy() == (String*)0) continue;
            // An extern global is DEFINED IN ANOTHER MODULE: reserve nothing.
            // Defining it here would give this module a SECOND copy whose
            // writes never reach the defining module's — silently.
            if (sym.isExtern()) continue;
            // Reserved at start-up (#646): here only its 8-byte cell, a common,
            // so every object that defines the global shares one.
            if (symbolIsHeapLarge(sym)) {
                _out.appendFormat("    .comm _%s$xl, 8, 3\n", sym.name().cString());
                continue;
            }
            u32 size = fieldWidth(sym.globalTy());
            if (size == (u32)0) size = (u32)8;
            // A numeric array the optimiser gave pages of its own (gpu-globals):
            // on a 16 KB boundary, padded to whole pages, as it registered it.
            bool page = sym.attr(String.withCString("gpupage"));
            u32 p2 = page ? (u32)14 : (u32)globalP2Align(size);
            if (page)
                size = (size + (u32)16383) & ~(u32)16383;
            // A global instance (#641): the object header a heap instance
            // has, magic and count, before the label, which names the fields
            // as a heap reference does. The count is immortal: 0x40000000 is
            // so far from 0 and from the teardown marker 0x80000000 that no
            // run's retains and releases reach either, and retain and release
            // stay as they are.
            if (sym.attr(String.withCString("instance"))) {
                initHeader();
                u32 ip2 = p2 > (u32)3 ? p2 : (u32)3;
                _out.appendFormat("    .p2align %lu\n", ip2);
                if (ip2 > (u32)3)
                    _out.appendFormat("    .space %lu\n", ((u32)1 << ip2) - (u32)8);
                _out.appendCString("    .long 0x58544F4E\n    .long 0x40000000\n");
                // A `static` global is the module's own: no `.globl` (#1635).
                if (!sym.attr(String.withCString("local")))
                    {
                    weakDefLine(sym);
                    _out.appendFormat("    .globl _%s\n", sym.name().cString());
                    }
                _out.appendFormat("_%s:\n", sym.name().cString());
                _out.appendFormat("    .space %lu\n", size);
                continue;
            }
            Array* bytes = sym.bytes();
            if (bytes != (Array*)0 && bytes.count() > (u32)0) {
                initHeader();
                // The image ends with the last element its initialiser gives;
                // the rest of the slot is one zero fill (#1509).
                u32 full = size;
                if (isAggTy(sym.globalTy())) {
                    IRLayout* gl = layoutOf(sym.globalTy());
                    if (gl != (IRLayout*)0 && aggExtent(gl) > full)
                        full = aggExtent(gl);
                    bytes = relayAggInit(bytes, gl);
                }
                else if (CgCommon.isFloatTy(sym.globalTy()) && bytes.count() != size)
                    bytes = relayFloatInit(bytes, sym.globalTy());
                // Natural alignment, capped at 8 (uxkit/029) — see the
                // reference's xtArm64GlobalP2Align for why size decides it.
                _out.appendFormat("    .p2align %lu\n", p2);
                if (!sym.attr(String.withCString("local")))
                    {
                    weakDefLine(sym);
                    _out.appendFormat("    .globl _%s\n", sym.name().cString());
                    }
                _out.appendFormat("_%s:\n", sym.name().cString());
                IRSymbol.appendHexList(_out, bytes, "    .byte 0x", "\n");
                _out.appendByte((u8)10);
                // Zero to the end of the slot when the image falls short.
                if (full > bytes.count())
                    _out.appendFormat("    .space %lu\n", full - bytes.count());
            } else {
                if (!_uninitHeaderDone) {
                    _out.appendCString("\n// Module data (zero-init)\n");
                    _uninitHeaderDone = true;
                }
                // `.comm`, not `.lcomm`: an xtc global escapes — it is visible
                // across translation units and to a linking C stub. The third
                // argument is log2 alignment.
                // Mach-O `.comm` takes LOG2 alignment: the old `1` meant two
                // bytes, not "none", and not enough for a pointer.
                // A library's standard-library state (`exported`) is named by
                // `.globl` too, which is what puts it in a dylib's exports.
                if (sym.attr(String.withCString("exported")))
                    _out.appendFormat("    .globl _%s\n", sym.name().cString());
                weakDefLine(sym);
                // Over 4 GB the 32-bit width wrapped: the layout's whole size,
                // on the 8-byte alignment the cap gives any large array (#646).
                u64 csize = (u64)size;
                u32 cp2 = p2;
                IRLayout* cl = layoutOf(sym.globalTy());
                if (cl != (IRLayout*)0 && cl.size64() > (u64)$FFFFFFFF) {
                    csize = cl.size64();
                    cp2 = (u32)3;
                }
                _out.appendFormat("    .comm _%s, %llu, %lu\n", sym.name().cString(),
                                  csize, cp2);
            }
        }
    }

    // Re-lay an aggregate's initial image into this target's layout. The
    // DESTINATION is addressed at the SAME recorded field offsets as the
    // source (blewit #5: the front end lays out once and the backends read
    // the layout verbatim), so the relay's remaining jobs are width fixups —
    // a narrow source zero-extends into a wider slot — never placement.
    // The full layout footprint of an aggregate's image, tail pad included.
    u32 aggExtent(IRLayout* l)
    {
        u32 total = l.size();
        if (l.isArray()) {
            u32 a = l.elemCount() * fieldWidth(l.elemType());
            if (a > total) total = a;
        }
        for (u32 i = (u32)0; !l.isArray() && i < l.fieldCount(); i = i + (u32)1) {
            u32 fend = l.offsetAt(i) + fieldWidth(l.typeAt(i));
            if (fend > total) total = fend;
        }
        return total;
    }

    Array* relayAggInit(Array* src, IRLayout* l)
    {
        if (l == (IRLayout*)0) return src;
        u32 total = aggExtent(l);
        if (total == (u32)0) return src;
        // Only as far as the image goes: the offsets are the same in both,
        // and a leaf can be wider here than in the image (8 bytes at most),
        // so past a short image's end plus 8 there is only the zero tail
        // (#1509).
        if (total > src.count() + (u32)8) total = src.count() + (u32)8;
        Array* dst = new Array();
        for (u32 i = (u32)0; i < total; i = i + (u32)1) dst.add((Object*)Number.with((i32)0));
        relayInto(dst, (u32)0, src, (u32)0, l);
        return dst;
    }

    void relayInto(Array* dst, u32 dstOffset, Array* src, u32 srcOffset, IRLayout* l)
    {
        for (u32 i = (u32)0; i < l.fieldCount(); i = i + (u32)1) {
            String* t = l.typeAt(i);
            u32 srcOff = srcOffset + l.offsetAt(i);
            if (srcOff >= src.count()) break;      // the rest is the zero tail
            u32 cursor = dstOffset + l.offsetAt(i);
            u32 dstW = fieldWidth(t);
            if (isAggTy(t)) {
                relayInto(dst, cursor, src, srcOff, layoutOf(t));
                continue;
            }
            // The image span to the next field includes any inter-field
            // padding; copy only the leaf's real width so pad never smears.
            u32 srcW = irFieldWidth(l, i);
            u32 nb = srcW < dstW ? srcW : dstW;
            for (u32 b = (u32)0; b < nb; b = b + (u32)1) {
                if (srcOff + b >= src.count()) break;      // a short image: zero tail
                if (cursor + b >= dst.count()) break;
                dst.set(cursor + b, src.get(srcOff + b));
            }
        }
    }

    // A field's width in the SOURCE image: the gap to the next field's offset,
    // or to the layout's end for the last one.
    static u32 irFieldWidth(IRLayout* l, u32 idx)
    {
        u32 start = l.offsetAt(idx);
        u32 end = (idx + (u32)1 < l.fieldCount()) ? l.offsetAt(idx + (u32)1) : l.size();
        return end > start ? end - start : (u32)0;
    }

    // A float global carries the abstract value as 8 IEEE double bits; an F32
    // slot needs those narrowed. A byte-list initialiser already matches the
    // target slot size, so it bypasses this.
    Array* relayFloatInit(Array* src, String* ty)
    {
        if (IRType.is(ty, tyF64)) {
            Array* dst = new Array();
            for (u32 i = (u32)0; i < (u32)8; i = i + (u32)1)
                dst.add(i < src.count() ? src.get(i) : (Object*)Number.with((i32)0));
            return dst;
        }
        // The bits come in little-endian, and f32BitsOfDoubleHex reads a
        // big-endian hex spelling, so build the spelling from the top byte down.
        String* hex = String.withCString("");
        for (u32 i = (u32)0; i < (u32)8; i = i + (u32)1) {
            u32 idx = (u32)7 - i;
            u32 v = idx < src.count() ? ((Number*)src.get(idx)).asU32() : (u32)0;
            hex.append(IRSymbol.hex2(v));
        }
        u32 bits = f32BitsOfDoubleHex(hex);
        Array* dst = new Array();
        for (u32 i = (u32)0; i < (u32)4; i = i + (u32)1)
            dst.add((Object*)Number.with((i32)((bits >> ((u32)8 * i)) & (u32)$FF)));
        return dst;
    }

    // NUL-terminated bytes in __data. `.globl` so the @PAGE/@PAGEOFF relocation
    // anchors correctly — a bare local data symbol mis-resolves under adrp/add.
    void emitStringLits(IRModule* m)
    {
        for (u32 i = (u32)0; i < m.syms().count(); i = i + (u32)1) {
            IRSymbol* sym = (IRSymbol*)m.syms().get(i);
            if (sym.kind() != (u8)SYM_STRINGLIT) continue;
            initHeader();
            // A literal is object-LOCAL — no .globl (bug 136; mirrors the reference).
            // A table of 32-bit words (pack-native's decode tables) starts on a
            // 4-byte boundary.
            if (sym.attr(String.withCString("align4")))
                _out.appendCString("    .p2align 2\n");
            _out.appendFormat("_%s:\n", sym.name().cString());
            Array* b = sym.bytes();
            if (b == (Array*)0 || b.count() == (u32)0) {
                _out.appendCString("    .byte 0x00\n");
                continue;
            }
            IRSymbol.appendHexList(_out, b, "    .byte 0x", "\n");
            _out.appendByte((u8)10);
        }
    }

    // One 8-byte method pointer per slot, so the `<Class>$vtbl` symbol that a
    // `new` references resolves at link time.
    // Every table (the vtables and the conformance itables) goes in one run, in
    // its own section, __DATA,__xt_vtbl, between ___xt_vtbl_lo and
    // ___xt_vtbl_hi: the in-house linkers describe that run in the image, and a
    // checked build's vtable check reads each loaded image's range from there.
    void emitVTables(IRModule* m)
    {
        bool run = false;
        for (u32 i = (u32)0; i < m.syms().count(); i = i + (u32)1) {
            IRSymbol* sym = (IRSymbol*)m.syms().get(i);
            if (sym.kind() != (u8)SYM_VTABLE) continue;
            // An imported class's vtable lives in ITS library. A second table at
            // a different address would break RTTI identity, which compares
            // vtable addresses.
            if (sym.isExtern()) continue;
            initHeader();
            if (!run) {
                _out.appendCString("    .section __DATA,__xt_vtbl\n    .p2align 3\n___xt_vtbl_lo:\n");
                run = true;
            }
            _out.appendFormat("    .globl _%s\n", sym.name().cString());
            weakDefLine(sym);
            _out.appendFormat("    .p2align 3\n_%s:\n", sym.name().cString());
            Array* e = sym.slots();
            if (e == (Array*)0 || e.count() == (u32)0) {
                _out.appendCString("    .quad 0\n");
                continue;
            }
            for (u32 k = (u32)0; k < e.count(); k = k + (u32)1) {
                String* name = (String*)e.get(k);
                if (name.byteLength() == (u32)0) { _out.appendCString("    .quad 0\n"); continue; }
                // A conformance itable is (protoId, &table) pairs, and the id is
                // a VALUE — a hash of the protocol name — so it is a literal
                // quad, not a label.
                String* pfx = String.withCString("__protoid_");
                if (name.hasPrefix(pfx))
                    _out.appendFormat("    .quad %s\n", name.substringFromByte(pfx.byteLength()).cString());
                else
                    _out.appendFormat("    .quad _%s\n", name.cString());
            }
        }
        if (run)
            _out.appendCString("___xt_vtbl_hi:\n    .section __DATA,__data\n");
    }

    // ── SIMD (the auto-vectoriser's output) ──────────────────────────────
    //
    // Vector values are loop-local: a reduction accumulator is reduced to a
    // scalar at its loop exit and the body temps die each iteration. So
    // disjoint vectorised loops REUSE registers — assigning sequentially and
    // capping at 15 exhausts once a function has more than a handful of them.
    Map* _vecReg;               // vector value -> register name
    Map* _vecClass;             // vector value -> its coalescing class
    // Lane groups: four broadcasts of adjacent 32-bit loads (a[k..k+3]) become
    // one `ldr q` and by-lane multiplies. Each member broadcast -> its lane and
    // its group's leader (the first in the block); each leader -> its base
    // operand and byte offset; _laneSkip holds the scalar loads and member
    // broadcasts that are not emitted.
    Map* _laneOf;
    Map* _laneLeader;
    Map* _laneBase;
    Map* _laneOff;
    Map* _laneSkip;
    // allocateVectorRegisters' accumulator-borrowing state (see vecReuseFor).
    Map* _vValLast;
    Map* _vBackDef;
    Map* _vVecPhis;
    Map* _vBorrowed;
    // The phi classes that lent their register to borrowers: never given up.
    Map* _vLent;

    // emitAggCopy/aggChunk tail-rebase state (finding #13's family): the frame
    // base register, its bias, and the offset both pointers were rebased by.
    String* _aggFb;
    u32 _aggFbias;
    u32 _aggReb;

    // A splat of a constant the allocator gave no register (it ran out): made
    // again into a scratch register at each instruction that reads it.
    Map* _vRemat;       // value -> the constant operand its splat broadcasts
    u32 _vScratch;      // the next free scratch after vecRematBefore (31 down to 29)
    // The lowest spill scratch register: v29 (v29-v31), or v27 once a phi
    // class may be given up (#307): a phi member's multiply-add can read its
    // slot, a splat and a constant and write its slot through a fourth.
    u32 _vScratchLo;
    // The constant splats this instruction reads that have no register, made
    // into v31, v30, v29 for it (the fused multiply's operands included).
    Array* vecRematBefore(IRInsn* n)
    {
        Array* made = new Array();
        Array* reads = new Array();
        for (u32 k = (u32)0; k < n.ops().count(); k = k + (u32)1)
            reads.add(n.ops().get(k));
        if (n.res() != (IRValue*)0 && _fuseKind.get((Hashable*)n.res()) != (Object*)0) {
            Object* fa = _fuseA.get((Hashable*)n.res());
            Object* fb = _fuseB.get((Hashable*)n.res());
            Object* fc = _fuseC.get((Hashable*)n.res());
            if (fa != (Object*)0) reads.add(fa);
            if (fb != (Object*)0) reads.add(fb);
            if (fc != (Object*)0) reads.add(fc);
        }
        u32 scratch = (u32)31;
        for (u32 k = (u32)0; k < reads.count(); k = k + (u32)1) {
            IROperand* o = (IROperand*)reads.get(k);
            if (o.kind() != (u8)OPK_USE || o.val() == (IRValue*)0) continue;
            bool rm = inMap(_vRemat, o.val());
            bool sp = !rm && _vSpill != (Map*)0 && inMap(_vSpill, o.val());
            if (!rm && !sp) continue;
            if (made.contains((Object*)o.val())) continue;
            if (scratch < _vScratchLo) {
                Stdio.printf("xcc-cg-arm64: error: vector register pressure "
                             "exceeded the 14-register pool (v18-v31) in '%s'\n", _fn.name().cString());
                Process.exit((i32)1);
            }
            String* name = String.withCString("v");
            name.appendFormat("%lu", scratch);
            _vecReg.set((Hashable*)o.val(), (Object*)name);
            IROperand* ko = rm ? (IROperand*)_vRemat.get((Hashable*)o.val()) : (IROperand*)0;
            String* rl = rm ? laneOf(o.val().ty()) : (String*)0;
            if (rm && ko.kind() == OPK_IMMF && rl != (String*)0 && IRType.is(rl, tyF32)) {
                // An f32 constant is its float's own 32 bits: the immediate
                // holds a double's, whose low half a `dup .4s` would take
                // (0.0001 came out as 0xE0000000).
                u32 fb = f32BitsOfDoubleHex(ko.fpHex());
                _out.appendFormat("    movz w16, #%lu\n", fb & (u32)$FFFF);
                if ((fb >> (u32)16) != (u32)0)
                    _out.appendFormat("    movk w16, #%lu, lsl #16\n", (fb >> (u32)16) & (u32)$FFFF);
                _out.appendFormat("    dup v%lu.4s, w16\n", scratch);
            } else if (rm) {
                IRInsn* spl = IRInsn.with(String.withCString("VSplat"));
                spl.setRes(o.val());
                spl.add((IROperand*)_vRemat.get((Hashable*)o.val()));
                emitVSplat(spl);
            } else
                _out.appendFormat("    ldr q%lu, [sp, #%lu]\n", scratch, ((Number*)_vSpill.get((Hashable*)o.val())).asU32());
            scratch = scratch - (u32)1;
            made.add((Object*)o.val());
        }
        _vScratch = scratch;
        return made;
    }

    void vecRematAfter(Array* made)
    {
        for (u32 k = (u32)0; k < made.count(); k = k + (u32)1)
            _vecReg.remove((Hashable*)made.get(k));
    }

    bool dispatchVector(IRInsn* n, u16 op)
    {
        return dispatchVector0(n, op);
    }

    bool dispatchVector0(IRInsn* n, u16 op)
    {
        if (op == opVLoad)  { emitVLoad(n);  return true; }
        if (op == opVStore) { emitVStore(n); return true; }
        if (op == opVSplat) { emitVSplat(n); return true; }
        if (op == opVAdd || op == opVSub
         || op == opVMul || op == opVDiv
         || op == opVAnd
         || op == opVOr  || op == opVXor)
            { emitVBin(n); return true; }
        if (op == opVSqrt) { emitVSqrt(n); return true; }
        if (op == opVMax || op == opVMin)
            { emitVMinMax(n); return true; }
        if (op == opVAddLP) { emitVAddLP(n); return true; }
        if (op == opVMulHi) { emitVMulHi(n); return true; }
        if (op == opVLShr) { emitVLShr(n); return true; }
        if (op == opVShl) { emitVShl(n); return true; }
        if (op == opVNot) { emitVNot(n); return true; }
        if (op == opVBsl) { emitVBsl(n); return true; }
        if (op == opVRotl) { emitVRotl(n); return true; }
        if (op == opVExtract) { emitVExtract(n); return true; }
        if (op == opVICmp)  { emitVICmp(n);  return true; }
        if (op == opVFCmp)  { emitVFCmp(n);  return true; }
        if (op == opVSIToFp) { emitVSIToFp(n); return true; }
        if (op == opVFpToSI) { emitVFpToSI(n); return true; }
        if (op == opVFpExt || op == opVFpTrunc || op == opVWiden || op == opVNarrow) { emitVHalfConv(n); return true; }
        if (op == opVHAdd || op == opVHSub || op == opVHMul || op == opVHDiv || op == opVHSqrt) { emitVHalfOp(n); return true; }
        if (op == opVReduceAdd || op == opVReduceMax
         || op == opVReduceMin) { emitVReduce(n); return true; }
        return false;
    }

    // The lane type a Vec(T) carries — the port spells a vector as Vec(lane),
    // so the lane is what pointeeOf's brace-matching would find.
    static String* laneOf(String* t)
    {
        if (!isVecTy(t)) return (String*)0;
        u32 depth = (u32)0;
        for (u32 i = (u32)4; i < t.byteLength(); i = i + (u32)1) {
            u8 c = t.byteAt(i);
            if (c == (u8)'(') depth = depth + (u32)1;
            else if (c == (u8)')') { if (depth == (u32)0) return t.substringBytes((u32)4, i - (u32)4); depth = depth - (u32)1; }
            else if (c == (u8)',' && depth == (u32)0) return t.substringBytes((u32)4, i - (u32)4);
        }
        return (String*)0;
    }

    // The lane-arrangement suffix for arithmetic on a vector of `lane`.
    static String* neonArr(String* lane)
    {
        u32 w = lane == (String*)0 ? (u32)4 : width(lane);
        if (w == (u32)1) return String.withCString("16b");
        if (w == (u32)2) return String.withCString("8h");
        if (w == (u32)8) return String.withCString("2d");
        return String.withCString("4s");
    }

    u32 vecIndex(IRValue* v)
    {
        Object* r = _vecReg.get((Hashable*)v);
        if (r == (Object*)0) return (u32)31;      // the allocator's backstop
        String* name = (String*)r;
        u32 n = (u32)0;
        for (u32 i = (u32)1; i < name.byteLength(); i = i + (u32)1)
            n = n * (u32)10 + (u32)(name.byteAt(i) - (u8)'0');
        return n;
    }

    String* vecAddrOperand(IRInsn* n)
    {
        IROperand* p = (IROperand*)n.ops().get((u32)0);
        if (p.kind() == (u8)OPK_USE && p.val() != (IRValue*)0
         && _foldInfo.get((Hashable*)p.val()) != (Object*)0)
            return foldedAddrOperand(n);
        String* o = String.withCString("[");
        o.append(operandReg(p, String.withCString("x16")));
        o.appendCString("]");
        return o;
    }

    // The bytes a VLoad or VStore moves: 8 for a half vector (a 16-bit
    // float map's U16 lanes, P1), else 16.
    u32 vecAccessBytes(IRInsn* n)
    {
        String* t = (String*)0;
        if (n.isOp(opVLoad) && n.res() != (IRValue*)0)
            t = n.res().ty();
        else if (n.isOp(opVStore) && n.ops().count() >= (u32)2) {
            IROperand* v = (IROperand*)n.ops().get((u32)1);
            if (v.kind() == (u8)OPK_USE && v.val() != (IRValue*)0)
                t = v.val().ty();
        }
        return t != (String*)0 && isVecTy(t) && IRType.storageBytes(t, (u32)8) == (u32)8 ? (u32)8 : (u32)16;
    }

    void emitVLoad(IRInsn* n)
    {
        if (n.ops().count() < (u32)1 || n.res() == (IRValue*)0) { unsupported(n.op()); return; }
        String* addr = vecAddrOperand(n);
        _out.appendFormat("    ldr %s%lu, %s\n", vecAccessBytes(n) == (u32)8 ? "d" : "q", vecIndex(n.res()), addr.cString());
    }

    void emitVStore(IRInsn* n)
    {
        if (n.ops().count() < (u32)2) { unsupported(n.op()); return; }
        IROperand* v = (IROperand*)n.ops().get((u32)1);
        if (v.kind() != (u8)OPK_USE) { unsupported(n.op()); return; }
        String* addr = vecAddrOperand(n);
        _out.appendFormat("    str %s%lu, %s\n", vecAccessBytes(n) == (u32)8 ? "d" : "q", vecIndex(v.val()), addr.cString());
    }

    void emitVSplat(IRInsn* n)
    {
        if (n.ops().count() < (u32)1 || n.res() == (IRValue*)0) { unsupported(n.op()); return; }
        String* arr = neonArr(laneOf(n.res().ty()));
        Object* lb = _laneBase.get((Hashable*)n.res());
        if (lb != (Object*)0) {
            // A lane group's leader: the four elements in one load.
            String* b = operandReg((IROperand*)lb, String.withCString("x16"));
            i64 off = ((Number*)_laneOff.get((Hashable*)n.res())).asI64();
            if (off >= (i64)0 && off % (i64)16 == (i64)0)
                _out.appendFormat("    ldr q%lu, [%s, #%ld]\n", vecIndex(n.res()), b.cString(), off);
            else
                _out.appendFormat("    ldur q%lu, [%s, #%ld]\n", vecIndex(n.res()), b.cString(), off);
            return;
        }
        String* sc = operandReg((IROperand*)n.ops().get((u32)0), String.withCString("w16"));
        // A FLOAT scalar has no `dup <Vd>.<T>, <Sn>` form — the DUP element
        // encoding takes a VECTOR element source: `dup vN.4s, vM.s[0]`.
        String* lane = laneOf(n.res().ty());
        if (CgCommon.isFloatTy(lane) && (sc.hasPrefix(String.withCString("s")) || sc.hasPrefix(String.withCString("d"))))
            {
            String* vn = String.withCString("v");
            vn.append(sc.substringFromByte((u32)1));
            String* elt = sc.hasPrefix(String.withCString("d")) ? String.withCString("d") : String.withCString("s");
            _out.appendFormat("    dup v%lu.%s, %s.%s[0]\n", vecIndex(n.res()), arr.cString(),
                              vn.cString(), elt.cString());
            return;
            }
        _out.appendFormat("    dup v%lu.%s, %s\n", vecIndex(n.res()), arr.cString(), sc.cString());
    }

    void emitVBin(IRInsn* n)
    {
        if (n.ops().count() < (u32)2 || n.res() == (IRValue*)0) { unsupported(n.op()); return; }
        IROperand* o0 = (IROperand*)n.ops().get((u32)0);
        IROperand* o1 = (IROperand*)n.ops().get((u32)1);
        if (o0.kind() != (u8)OPK_USE || o1.kind() != (u8)OPK_USE) { unsupported(n.op()); return; }
        u16 op = n.opc();
        bool bitwise = op == opVAnd || op == opVOr
                    || op == opVXor;
        String* lane = laneOf(n.res().ty());
        bool flt = CgCommon.isFloatTy(lane);
        // A bitwise op is lane-agnostic, so it always spells .16b.
        String* arr = bitwise ? String.withCString("16b") : neonArr(lane);
        String* mnem;
        if (op == opVAdd) mnem = String.withCString(flt ? "fadd" : "add");
        else if (op == opVSub) mnem = String.withCString(flt ? "fsub" : "sub");
        else if (op == opVMul) mnem = String.withCString(flt ? "fmul" : "mul");
        else if (op == opVDiv) mnem = String.withCString("fdiv");
        else if (op == opVAnd) mnem = String.withCString("and");
        else if (op == opVOr)  mnem = String.withCString("orr");
        else mnem = String.withCString("eor");
        if (op == opVMul) {
            Object* la = _laneOf.get((Hashable*)o0.val());
            Object* lb = _laneOf.get((Hashable*)o1.val());
            if (la != (Object*)0 || lb != (Object*)0) {
                // One factor is a lane of a group's vector: multiply by element.
                u32 v = lb != (Object*)0 ? vecIndex(o0.val()) : vecIndex(o1.val());
                u32 g = lb != (Object*)0 ? vecIndex(o1.val()) : vecIndex(o0.val());
                u32 ln = ((Number*)(lb != (Object*)0 ? lb : la)).asU32();
                _out.appendFormat("    %s v%lu.%s, v%lu.%s, v%lu.s[%lu]\n", mnem.cString(),
                                  vecIndex(n.res()), arr.cString(), v, arr.cString(), g, ln);
                return;
            }
        }
        emitVec3(mnem, arr, vecIndex(n.res()), vecIndex(o0.val()), vecIndex(o1.val()));
    }

    void emitVec3(String* mnem, String* arr, u32 d, u32 a, u32 b)
    {
        _out.appendFormat("    %s v%lu.%s, v%lu.%s, v%lu.%s\n", mnem.cString(),
                          d, arr.cString(), a, arr.cString(), b, arr.cString());
    }

    // Lane-wise float square root, one source. Only the float reduction path
    // emits VSqrt.
    void emitVSqrt(IRInsn* n)
    {
        if (n.ops().count() < (u32)1 || n.res() == (IRValue*)0) { unsupported(n.op()); return; }
        IROperand* o0 = (IROperand*)n.ops().get((u32)0);
        if (o0.kind() != (u8)OPK_USE) { unsupported(n.op()); return; }
        String* lane = laneOf(n.res().ty());
        if (!CgCommon.isFloatTy(lane)) { unsupported(n.op()); return; }
        _out.appendFormat("    fsqrt v%lu.%s, v%lu.%s\n",
                          vecIndex(n.res()), neonArr(lane).cString(),
                          vecIndex(o0.val()), neonArr(lane).cString());
    }

    void emitVMinMax(IRInsn* n)
    {
        if (n.ops().count() < (u32)2 || n.res() == (IRValue*)0) { unsupported(n.op()); return; }
        IROperand* o0 = (IROperand*)n.ops().get((u32)0);
        IROperand* o1 = (IROperand*)n.ops().get((u32)1);
        if (o0.kind() != (u8)OPK_USE || o1.kind() != (u8)OPK_USE) { unsupported(n.op()); return; }
        String* lane = laneOf(n.res().ty());
        bool sgn = isSignedTy(lane);
        String* mnem = n.isOp(opVMax)
            ? String.withCString(sgn ? "smax" : "umax")
            : String.withCString(sgn ? "smin" : "umin");
        emitVec3(mnem, neonArr(lane), vecIndex(n.res()), vecIndex(o0.val()), vecIndex(o1.val()));
    }

    void emitVAddLP(IRInsn* n)
    {
        if (n.ops().count() < (u32)1 || n.res() == (IRValue*)0) { unsupported(n.op()); return; }
        IROperand* o0 = (IROperand*)n.ops().get((u32)0);
        if (o0.kind() != (u8)OPK_USE) { unsupported(n.op()); return; }
        String* inArr = neonArr(laneOf(o0.val().ty()));
        String* outArr = neonArr(laneOf(n.res().ty()));
        _out.appendFormat("    uaddlp v%lu.%s, v%lu.%s\n", vecIndex(n.res()), outArr.cString(),
                          vecIndex(o0.val()), inArr.cString());
    }

    // HIGH half of the lane product. No single NEON instruction gives it:
    // umull does the low two lanes into 2xu64 and umull2 the high two, then
    // uzp2 takes the ODD 32-bit word of each 64-bit result — which is the high
    // half of each product. v16/v17 are the FP scratch pair, outside the
    // v18-v31 vector pool, written and read within this one expansion; a
    // vectorised body contains no calls and no FP scalars, so nothing else
    // holds them. uzp2 reads only the scratch, so a destination aliasing either
    // source is safe.
    void emitVMulHi(IRInsn* n)
    {
        if (n.ops().count() < (u32)2 || n.res() == (IRValue*)0) { unsupported(n.op()); return; }
        IROperand* o0 = (IROperand*)n.ops().get((u32)0);
        IROperand* o1 = (IROperand*)n.ops().get((u32)1);
        if (o0.kind() != (u8)OPK_USE || o1.kind() != (u8)OPK_USE) { unsupported(n.op()); return; }
        u32 a = vecIndex(o0.val());
        u32 b = vecIndex(o1.val());
        _out.appendFormat("    umull v16.2d, v%lu.2s, v%lu.2s\n", a, b);
        _out.appendFormat("    umull2 v17.2d, v%lu.4s, v%lu.4s\n", a, b);
        _out.appendFormat("    uzp2 v%lu.4s, v16.4s, v17.4s\n", vecIndex(n.res()));
    }

    void emitVLShr(IRInsn* n)
    {
        if (n.ops().count() < (u32)2 || n.res() == (IRValue*)0) { unsupported(n.op()); return; }
        IROperand* o0 = (IROperand*)n.ops().get((u32)0);
        IROperand* o1 = (IROperand*)n.ops().get((u32)1);
        if (o0.kind() != (u8)OPK_USE || o1.kind() != (u8)OPK_IMMI) { unsupported(n.op()); return; }
        String* arr = neonArr(laneOf(n.res().ty()));
        u32 a = vecIndex(o0.val());
        u32 d = vecIndex(n.res());
        i64 sh = o1.imm();
        // ushr cannot encode a shift of zero (immh:immb holds 2*esize-shift),
        // and a zero shift is just the value.
        if (sh == (i64)0)
            _out.appendFormat("    mov v%lu.16b, v%lu.16b\n", d, a);
        else
            _out.appendFormat("    ushr v%lu.%s, v%lu.%s, #%lld\n", d, arr.cString(), a, arr.cString(), sh);
    }

    // Lane-wise shift left by a constant (`shl`; a zero shift is a move).
    void emitVShl(IRInsn* n)
    {
        if (n.ops().count() < (u32)2 || n.res() == (IRValue*)0) { unsupported(n.op()); return; }
        IROperand* o0 = (IROperand*)n.ops().get((u32)0);
        IROperand* o1 = (IROperand*)n.ops().get((u32)1);
        if (o0.kind() != (u8)OPK_USE || o1.kind() != (u8)OPK_IMMI) { unsupported(n.op()); return; }
        String* arr = neonArr(laneOf(n.res().ty()));
        u32 a = vecIndex(o0.val());
        u32 d = vecIndex(n.res());
        i64 sh = o1.imm();
        if (sh == (i64)0)
            _out.appendFormat("    mov v%lu.16b, v%lu.16b\n", d, a);
        else
            _out.appendFormat("    shl v%lu.%s, v%lu.%s, #%lld\n", d, arr.cString(), a, arr.cString(), sh);
    }

    // A lane rotate left by c: shl then usra (the right shift ADDED in, which
    // is an or, the two halves' bits being disjoint). Into the source's own
    // register it is built in v16 (emission scratch) with ushr then sli.
    void emitVRotl(IRInsn* n)
    {
        if (n.ops().count() < (u32)2 || n.res() == (IRValue*)0) { unsupported(n.op()); return; }
        IROperand* o0 = (IROperand*)n.ops().get((u32)0);
        IROperand* o1 = (IROperand*)n.ops().get((u32)1);
        if (o0.kind() != (u8)OPK_USE || o1.kind() != (u8)OPK_IMMI) { unsupported(n.op()); return; }
        String* arr = neonArr(laneOf(n.res().ty()));
        u32 a = vecIndex(o0.val());
        u32 d = vecIndex(n.res());
        i64 c = o1.imm();
        i64 w = (i64)(width(o1.ty()) * (u32)8);
        if (d != a) {
            _out.appendFormat("    shl v%lu.%s, v%lu.%s, #%lld\n", d, arr.cString(), a, arr.cString(), c);
            _out.appendFormat("    usra v%lu.%s, v%lu.%s, #%lld\n", d, arr.cString(), a, arr.cString(), w - c);
        } else {
            _out.appendFormat("    ushr v16.%s, v%lu.%s, #%lld\n", arr.cString(), a, arr.cString(), w - c);
            _out.appendFormat("    sli v16.%s, v%lu.%s, #%lld\n", arr.cString(), a, arr.cString(), c);
            _out.appendFormat("    mov v%lu.16b, v16.16b\n", d);
        }
    }

    u32 defSeqOf(IRValue* v)
    {
        Object* o = _defSeq.get((Hashable*)v);
        return o == (Object*)0 ? (u32)0 : ((Number*)o).asU32();
    }

    // A bitwise select, (m & a) | (~m & b): bsl when the result's register is
    // the mask's, bit when it is b's, bif when it is a's. Otherwise the input
    // defined EARLIEST is copied in and the matching form takes the other two
    // straight from their registers: the one computed last (MD5's F has its
    // mask from the round before) is then one instruction from the result,
    // not two.
    void emitVBsl(IRInsn* n)
    {
        if (n.ops().count() < (u32)3 || n.res() == (IRValue*)0) { unsupported(n.op()); return; }
        IROperand* om = (IROperand*)n.ops().get((u32)0);
        IROperand* oa = (IROperand*)n.ops().get((u32)1);
        IROperand* ob = (IROperand*)n.ops().get((u32)2);
        if (om.kind() != (u8)OPK_USE || oa.kind() != (u8)OPK_USE || ob.kind() != (u8)OPK_USE) { unsupported(n.op()); return; }
        u32 m = vecIndex(om.val());
        u32 a = vecIndex(oa.val());
        u32 b = vecIndex(ob.val());
        u32 d = vecIndex(n.res());
        if (d == m)
            _out.appendFormat("    bsl v%lu.16b, v%lu.16b, v%lu.16b\n", d, a, b);
        else if (d == b)
            _out.appendFormat("    bit v%lu.16b, v%lu.16b, v%lu.16b\n", d, a, m);
        else if (d == a)
            _out.appendFormat("    bif v%lu.16b, v%lu.16b, v%lu.16b\n", d, b, m);
        else {
            u32 sm = defSeqOf(om.val());
            u32 sa = defSeqOf(oa.val());
            u32 sb = defSeqOf(ob.val());
            if (sb < sm && sb <= sa) {
                _out.appendFormat("    mov v%lu.16b, v%lu.16b\n", d, b);
                _out.appendFormat("    bit v%lu.16b, v%lu.16b, v%lu.16b\n", d, a, m);
            } else if (sa < sm && sa < sb) {
                _out.appendFormat("    mov v%lu.16b, v%lu.16b\n", d, a);
                _out.appendFormat("    bif v%lu.16b, v%lu.16b, v%lu.16b\n", d, b, m);
            } else {
                _out.appendFormat("    mov v%lu.16b, v%lu.16b\n", d, m);
                _out.appendFormat("    bsl v%lu.16b, v%lu.16b, v%lu.16b\n", d, a, b);
            }
        }
    }

    // One 32-bit float lane of a vector, as a scalar (an ordered float sum's
    // lanes). Lane 0 is the vector register's own s view; lane k is shifted
    // down by `ext` into v16 (emission scratch) and read from s16.
    void emitVExtract(IRInsn* n)
    {
        if (n.ops().count() < (u32)2 || n.res() == (IRValue*)0) { unsupported(n.op()); return; }
        IROperand* o0 = (IROperand*)n.ops().get((u32)0);
        IROperand* o1 = (IROperand*)n.ops().get((u32)1);
        if (o0.kind() != (u8)OPK_USE || o1.kind() != (u8)OPK_IMMI) { unsupported(n.op()); return; }
        String* ty = n.res().ty();
        u32 a = vecIndex(o0.val());
        String* d = resultReg(n.res(), fregName((u32)0, ty));
        i64 k = o1.imm();
        if (k == (i64)0)
            _out.appendFormat("    fmov %s, s%lu\n", d.cString(), a);
        else {
            _out.appendFormat("    ext v16.16b, v%lu.16b, v%lu.16b, #%lld\n", a, a, k * (i64)4);
            _out.appendFormat("    fmov %s, s16\n", d.cString());
        }
        storeReg(d, n.res());
    }

    // Lane-wise bitwise not (`mvn`, on the whole register).
    void emitVNot(IRInsn* n)
    {
        if (n.ops().count() < (u32)1 || n.res() == (IRValue*)0) { unsupported(n.op()); return; }
        IROperand* o0 = (IROperand*)n.ops().get((u32)0);
        if (o0.kind() != (u8)OPK_USE) { unsupported(n.op()); return; }
        u32 a = vecIndex(o0.val());
        u32 d = vecIndex(n.res());
        _out.appendFormat("    mvn v%lu.16b, v%lu.16b\n", d, a);
    }

    void emitVICmp(IRInsn* n)
    {
        if (n.ops().count() < (u32)2 || n.res() == (IRValue*)0) { unsupported(n.op()); return; }
        IROperand* o0 = (IROperand*)n.ops().get((u32)0);
        IROperand* o1 = (IROperand*)n.ops().get((u32)1);
        if (o0.kind() != (u8)OPK_USE || o1.kind() != (u8)OPK_USE) { unsupported(n.op()); return; }
        String* arr = neonArr(laneOf(n.res().ty()));
        // The `<` and `<=` forms reuse the `>` and `>=` instructions with the
        // operands swapped; NE is EQ with the mask inverted.
        String* p = n.pred();
        String* cm = (String*)0;
        bool swap = false;
        bool invert = false;
        if (p != (String*)0) {
            if (p.equals(String.withCString("UGT")))      cm = String.withCString("cmhi");
            else if (p.equals(String.withCString("UGE"))) cm = String.withCString("cmhs");
            else if (p.equals(String.withCString("ULT"))) { cm = String.withCString("cmhi"); swap = true; }
            else if (p.equals(String.withCString("ULE"))) { cm = String.withCString("cmhs"); swap = true; }
            else if (p.equals(String.withCString("SGT"))) cm = String.withCString("cmgt");
            else if (p.equals(String.withCString("SGE"))) cm = String.withCString("cmge");
            else if (p.equals(String.withCString("SLT"))) { cm = String.withCString("cmgt"); swap = true; }
            else if (p.equals(String.withCString("SLE"))) { cm = String.withCString("cmge"); swap = true; }
            else if (p.equals(String.withCString("EQ")))  cm = String.withCString("cmeq");
            else if (p.equals(String.withCString("NE")))  { cm = String.withCString("cmeq"); invert = true; }
        }
        if (cm == (String*)0) { unsupported(String.withCString("VICmp:pred")); return; }
        u32 a = vecIndex(o0.val());
        u32 b = vecIndex(o1.val());
        u32 d = vecIndex(n.res());
        emitVec3(cm, arr, d, swap ? b : a, swap ? a : b);
        if (invert) _out.appendFormat("    not v%lu.16b, v%lu.16b\n", d, d);
    }

    // A lane-wise float compare, to the 0/-1 mask VICmp gives. `<` and `<=`
    // are `>` and `>=` with the operands swapped (NaN fails both ways round,
    // as the ordered predicates require); UNE is OEQ inverted.
    void emitVFCmp(IRInsn* n)
    {
        if (n.ops().count() < (u32)2 || n.res() == (IRValue*)0) { unsupported(n.op()); return; }
        IROperand* o0 = (IROperand*)n.ops().get((u32)0);
        IROperand* o1 = (IROperand*)n.ops().get((u32)1);
        if (o0.kind() != (u8)OPK_USE || o1.kind() != (u8)OPK_USE) { unsupported(n.op()); return; }
        String* p = n.pred();
        String* cm = (String*)0;
        bool swap = false;
        bool invert = false;
        if (p != (String*)0) {
            if (p.equals(String.withCString("OGT")))      cm = String.withCString("fcmgt");
            else if (p.equals(String.withCString("OGE"))) cm = String.withCString("fcmge");
            else if (p.equals(String.withCString("OLT"))) { cm = String.withCString("fcmgt"); swap = true; }
            else if (p.equals(String.withCString("OLE"))) { cm = String.withCString("fcmge"); swap = true; }
            else if (p.equals(String.withCString("OEQ"))) cm = String.withCString("fcmeq");
            else if (p.equals(String.withCString("UNE"))) { cm = String.withCString("fcmeq"); invert = true; }
        }
        if (cm == (String*)0) { unsupported(String.withCString("VFCmp:pred")); return; }
        u32 a = vecIndex(o0.val());
        u32 b = vecIndex(o1.val());
        u32 d = vecIndex(n.res());
        emitVec3(cm, String.withCString("4s"), d, swap ? b : a, swap ? a : b);
        if (invert) _out.appendFormat("    not v%lu.16b, v%lu.16b\n", d, d);
    }

    // The 16-bit floats' lanes (P1): four f16, bf16 or u16 lanes in a d
    // register beside the four 32-bit ones in a q register.
    void emitVHalfConv(IRInsn* n)
    {
        if (n.ops().count() < (u32)1 || n.res() == (IRValue*)0) { unsupported(n.op()); return; }
        IROperand* o0 = (IROperand*)n.ops().get((u32)0);
        if (o0.kind() != (u8)OPK_USE) { unsupported(n.op()); return; }
        u32 a = vecIndex(o0.val());
        u32 d = vecIndex(n.res());
        if (n.isOp(opVFpExt))
            _out.appendFormat("    fcvtl v%lu.4s, v%lu.4h\n", d, a);
        else if (n.isOp(opVFpTrunc))
            _out.appendFormat("    fcvtn v%lu.4h, v%lu.4s\n", d, a);
        else if (n.isOp(opVNarrow))
            _out.appendFormat("    xtn v%lu.4h, v%lu.4s\n", d, a);
        else {
            i64 sh = n.ops().count() > (u32)1 ? ((IROperand*)n.ops().get((u32)1)).imm() : (i64)0;
            if (sh == (i64)16)
                _out.appendFormat("    shll v%lu.4s, v%lu.4h, #16\n", d, a);
            else
                _out.appendFormat("    ushll v%lu.4s, v%lu.4h, #%lld\n", d, a, sh);
        }
    }

    // f16 arithmetic in lanes (FEAT_FP16): four halves in a d register, or
    // eight in a q register.
    void emitVHalfOp(IRInsn* n)
    {
        if (n.ops().count() < (u32)1 || n.res() == (IRValue*)0) { unsupported(n.op()); return; }
        IROperand* o0 = (IROperand*)n.ops().get((u32)0);
        if (o0.kind() != (u8)OPK_USE) { unsupported(n.op()); return; }
        string arr = IRType.storageBytes(n.res().ty(), (u32)8) == (u32)8 ? "4h" : "8h";
        u32 a = vecIndex(o0.val());
        u32 d = vecIndex(n.res());
        if (n.isOp(opVHSqrt)) {
            _out.appendFormat("    fsqrt v%lu.%s, v%lu.%s\n", d, arr, a, arr);
            return;
        }
        if (n.ops().count() < (u32)2) { unsupported(n.op()); return; }
        IROperand* o1 = (IROperand*)n.ops().get((u32)1);
        if (o1.kind() != (u8)OPK_USE) { unsupported(n.op()); return; }
        string mn = n.isOp(opVHAdd) ? "fadd" : n.isOp(opVHSub) ? "fsub" : n.isOp(opVHMul) ? "fmul" : "fdiv";
        _out.appendFormat("    %s v%lu.%s, v%lu.%s, v%lu.%s\n", mn, d, arr, a, arr, vecIndex(o1.val()), arr);
    }

    // Signed 32-bit lanes to float ones.
    void emitVSIToFp(IRInsn* n)
    {
        if (n.ops().count() < (u32)1 || n.res() == (IRValue*)0) { unsupported(n.op()); return; }
        IROperand* o0 = (IROperand*)n.ops().get((u32)0);
        if (o0.kind() != (u8)OPK_USE) { unsupported(n.op()); return; }
        _out.appendFormat("    scvtf v%lu.4s, v%lu.4s\n", vecIndex(n.res()), vecIndex(o0.val()));
    }

    // Float lanes to signed 32-bit ones, truncating (#27); saturating out of
    // range, which the vectoriser masks where xc gives 0.
    void emitVFpToSI(IRInsn* n)
    {
        if (n.ops().count() < (u32)1 || n.res() == (IRValue*)0) { unsupported(n.op()); return; }
        IROperand* o0 = (IROperand*)n.ops().get((u32)0);
        if (o0.kind() != (u8)OPK_USE) { unsupported(n.op()); return; }
        _out.appendFormat("    fcvtzs v%lu.4s, v%lu.4s\n", vecIndex(n.res()), vecIndex(o0.val()));
    }

    // A horizontal reduction. Only i32/u32 lanes reach here — the reduction
    // vectoriser produces nothing else, and addv has no .2d form — so the .4s
    // spelling is right by construction. The fold lands in the low s-element of
    // the same register, and fmov moves it across to the GP result.
    void emitVReduce(IRInsn* n)
    {
        if (n.ops().count() < (u32)1 || n.res() == (IRValue*)0) { unsupported(n.op()); return; }
        IROperand* o0 = (IROperand*)n.ops().get((u32)0);
        if (o0.kind() != (u8)OPK_USE) { unsupported(n.op()); return; }
        // FLOAT lanes (an nbody-style reduction): `faddp` pairs, twice. There is
        // no fadd-across, so the first folds <l0,l1> and <l2,l3> and the second
        // adds those — the p-ARING (l0+l1)+(l2+l3), which the x86-64 back end
        // mirrors so both round identically. The result lands in the low
        // s-element of the home, which is an FP register, so no fmov is needed.
        if (CgCommon.isFloatTy(n.res().ty()))
            {
            u32 v = vecIndex(o0.val());
            String* d = resultReg(n.res(), fregName((u32)0, n.res().ty()));
            String* sd = d;
            if (d.hasPrefix(String.withCString("d")))
                {
                sd = String.withCString("s");
                sd.append(d.substringFromByte((u32)1));
                }
            _out.appendFormat("    faddp v%lu.4s, v%lu.4s, v%lu.4s\n", v, v, v);
            _out.appendFormat("    faddp v%lu.4s, v%lu.4s, v%lu.4s\n", v, v, v);
            _out.appendFormat("    fmov %s, s%lu\n", sd.cString(), v);
            storeReg(sd, n.res());
            return;
            }
        bool sgn = isSignedTy(n.res().ty());
        u16 op = n.opc();
        String* mnem;
        if (op == opVReduceAdd)      mnem = String.withCString("addv");
        else if (op == opVReduceMax) mnem = String.withCString(sgn ? "smaxv" : "umaxv");
        else                                                  mnem = String.withCString(sgn ? "sminv" : "uminv");
        u32 v = vecIndex(o0.val());
        _out.appendFormat("    %s s%lu, v%lu.4s\n", mnem.cString(), v, v);
        String* d = resultReg(n.res(), String.withCString("w16"));
        _out.appendFormat("    fmov %s, s%lu\n", d.cString(), v);
        storeReg(d, n.res());
    }

    // Whether a vector phi's incoming value must keep its own register (#220):
    // it is made before the phi's block (index h) and something other than
    // the phi reads it in that block or after (a loop's bound, read on every
    // pass). Coalesced, the phi's updates would overwrite it: an escape loop
    // whose accumulator started from its trip bound ran each inner loop the
    // wrong number of times.
    static bool vecPhiInLive(IRFunc* fn, IRInsn* p, u32 h, IRValue* v)
        {
        i32 dv = (i32)-1;
        for (u32 b = (u32)0; b < fn.blocks().count() && dv < (i32)0; b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            for (u32 i = (u32)0; i < bb.phis().count() && dv < (i32)0; i = i + (u32)1)
                if (((IRInsn*)bb.phis().get(i)).res() == v)
                    dv = (i32)b;
            for (u32 i = (u32)0; i < bb.insns().count() && dv < (i32)0; i = i + (u32)1)
                if (((IRInsn*)bb.insns().get(i)).res() == v)
                    dv = (i32)b;
            }
        if (dv >= (i32)h)
            return false;
        for (u32 b = h; b < fn.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            for (u32 l = (u32)0; l < (u32)3; l = l + (u32)1)
                {
                Array* list = l == (u32)0 ? bb.phis() : bb.insns();
                u32 n = l == (u32)2 ? (bb.term() != (IRInsn*)0 ? (u32)1 : (u32)0) : list.count();
                for (u32 i = (u32)0; i < n; i = i + (u32)1)
                    {
                    IRInsn* u = l == (u32)2 ? bb.term() : (IRInsn*)list.get(i);
                    if (u == p)
                        continue;
                    for (u32 k = (u32)0; k < u.ops().count(); k = k + (u32)1)
                        {
                        IROperand* o = (IROperand*)u.ops().get(k);
                        if (o.kind() == (u8)OPK_USE && o.val() == v)
                            return true;
                        }
                    }
                }
            }
        return false;
        }

    // Assign v18..v31 by linear scan with reuse. The pool is DISJOINT from the
    // FP allocator's homes (d8-d15) and its d0-d7/d16-d17 scratch, so a
    // function mixing float scalars with an integer reduction cannot alias.
    void allocateVectorRegisters(IRFunc* fn)
    {
        _vecCalleeUsed = new Map();
        _vRemat = new Map();
        _vSpill = new Map();
        _vSpillOrder = new Array();
        _vSpillAlias = new Map();
        _vSpillOf = new Map();
        _vPhiSpillOf = new Map();
        _vScratchLo = (u32)29;
        _vLent = new Map();
        _vecReg = new Map();
        _vecClass = new Map();
        Array* vecVals = new Array();
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1) {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            collectVecs(vecVals, bb.phis());
            collectVecs(vecVals, bb.insns());
        }
        if (vecVals.count() == (u32)0) return;

        // Coalesce: a vector phi's incoming values join the phi result's class,
        // so the reduction accumulator is updated in place and the back edge
        // needs no copy.
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1) {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            for (u32 i = (u32)0; i < bb.phis().count(); i = i + (u32)1) {
                IRInsn* p = (IRInsn*)bb.phis().get(i);
                if (p.res() == (IRValue*)0 || !isVecTy(p.res().ty())) continue;
                for (u32 k = (u32)0; k < p.ops().count(); k = k + (u32)1) {
                    IROperand* o = (IROperand*)p.ops().get(k);
                    if (o.kind() == (u8)OPK_USE && o.val() != (IRValue*)0 && !vecPhiInLive(fn, p, b, o.val()))
                        _vecClass.set((Hashable*)o.val(), (Object*)p.res());
                }
            }
        }
        // A lane group's broadcasts share the one register the vector load fills.
        for (u32 i = (u32)0; i < vecVals.count(); i = i + (u32)1) {
            IRValue* v = (IRValue*)vecVals.get(i);
            Object* ld = _laneLeader.get((Hashable*)v);
            if (ld != (Object*)0 && (IRValue*)ld != v)
                _vecClass.set((Hashable*)v, ld);
        }

        // A class's interval is [min, max] over the linear positions at which
        // any member is defined or read.
        Array* classes = new Array();
        Map* lo = new Map();
        Map* hi = new Map();
        Array* blkStart = new Array();
        Array* blkEnd = new Array();
        i32 pos = (i32)0;
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1) {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            blkStart.add((Object*)Number.withI32(pos));
            pos = touchList(bb.phis(), vecVals, classes, lo, hi, pos);
            pos = touchList(bb.insns(), vecVals, classes, lo, hi, pos);
            if (bb.term() != (IRInsn*)0)
                pos = touchInsn(bb.term(), vecVals, classes, lo, hi, pos);
            blkEnd.add((Object*)Number.withI32(pos > (i32)0 ? pos - (i32)1 : (i32)0));
        }

        // Per VALUE (not class): where it is defined and last read, on the
        // same positions; and where each phi class's back-edge value (its
        // first non-phi member defined after the phi) is written.
        Map* valDef = new Map();
        _vValLast = new Map();
        _vVecPhis = new Map();
        _vBackDef = new Map();
        _vBorrowed = new Map();
        _vLent = new Map();
        i32 vp = (i32)0;
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1) {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            for (u32 part = (u32)0; part < (u32)3; part = part + (u32)1) {
                Array* list = part == (u32)0 ? bb.phis() : bb.insns();
                u32 cnt = part == (u32)2 ? (bb.term() != (IRInsn*)0 ? (u32)1 : (u32)0) : list.count();
                for (u32 i = (u32)0; i < cnt; i = i + (u32)1) {
                    IRInsn* n = part == (u32)2 ? bb.term() : (IRInsn*)list.get(i);
                    if (n.res() != (IRValue*)0 && isVecTy(n.res().ty())) {
                        valDef.set((Hashable*)n.res(), (Object*)Number.withI32(vp));
                        if (part == (u32)0) _vVecPhis.set((Hashable*)n.res(), (Object*)n.res());
                    }
                    for (u32 k = (u32)0; k < n.ops().count(); k = k + (u32)1) {
                        IROperand* o = (IROperand*)n.ops().get(k);
                        if (o.kind() == (u8)OPK_USE && o.val() != (IRValue*)0)
                            _vValLast.set((Hashable*)o.val(), (Object*)Number.withI32(vp));
                    }
                    vp = vp + (i32)1;
                }
            }
        }
        for (u32 i = (u32)0; i < vecVals.count(); i = i + (u32)1) {
            IRValue* v = (IRValue*)vecVals.get(i);
            IRValue* c = classOfVec(v);
            if (inMap(_vVecPhis, v) || !inMap(_vVecPhis, c)) continue;
            Object* dv = valDef.get((Hashable*)v);
            Object* dc = valDef.get((Hashable*)c);
            // After the phi: the initial value (written before the loop) is a
            // member too.
            if (dv == (Object*)0 || dc == (Object*)0 || ((Number*)dv).asI32() <= ((Number*)dc).asI32()) continue;
            Object* bd = _vBackDef.get((Hashable*)c);
            if (bd == (Object*)0 || ((Number*)dv).asI32() < ((Number*)bd).asI32())
                _vBackDef.set((Hashable*)c, dv);
        }

        // Back-edge-aware extension. A loop-INVARIANT vector materialised once
        // before the loop — a preheader dup of an invariant scalar — is read on
        // every iteration and must stay live across the back edge; the plain
        // [min, max] scan ends it at its last TEXTUAL use, after which a later
        // in-loop op takes its register and corrupts the splat next time round.
        // This only ever lengthens intervals, so it cannot introduce a clobber.
        for (u32 bi = (u32)0; bi < fn.blocks().count(); bi = bi + (u32)1) {
            IRInsn* t = ((IRBlock*)fn.blocks().get(bi)).term();
            if (t == (IRInsn*)0) continue;
            for (u32 k = (u32)0; k < t.ops().count(); k = k + (u32)1) {
                IROperand* o = (IROperand*)t.ops().get(k);
                if (o.kind() != (u8)OPK_BLOCK || o.blk() == (IRBlock*)0) continue;
                i32 tgt = blockIndexOf(fn, o.blk());
                if (tgt < (i32)0 || (u32)tgt > bi) continue;      // a forward edge
                i32 loopStart = ((Number*)blkStart.get((u32)tgt)).asI32();
                i32 loopEnd = ((Number*)blkEnd.get(bi)).asI32();
                for (u32 c = (u32)0; c < classes.count(); c = c + (u32)1) {
                    IRValue* cls = (IRValue*)classes.get(c);
                    i32 l = ((Number*)lo.get((Hashable*)cls)).asI32();
                    i32 h = ((Number*)hi.get((Hashable*)cls)).asI32();
                    if (l < loopStart && h >= loopStart && h <= loopEnd)
                        hi.set((Hashable*)cls, (Object*)Number.withI32(loopEnd));
                }
            }
        }

        // Linear scan. Classes in order of interval start — which is total,
        // since no two values are defined at the same position.
        sortByStart(classes, lo);
        _vRemat = new Map();
        Map* regOf = vecScan(fn, classes, lo, hi, false);
        if (regOf == (Map*)0) {
            // Out of registers: again with v29-v31 held back as scratch, and
            // the constant splat that ends last given up whenever the pool is
            // empty (made again at each read).
            _vecCalleeUsed = new Map();
            _vBorrowed = new Map();
            _vLent = new Map();
            _vRemat = new Map();
            Map* rematOf = vecRematCandidates(fn, vecVals);
            _vRematOf = rematOf;
            _vSpill = new Map();
            _vSpillOrder = new Array();
            _vSpillAlias = new Map();
            _vSpillOf = vecSpillCandidates(fn, vecVals, rematOf);
            regOf = vecScan(fn, classes, lo, hi, true);
        }
        if (regOf == (Map*)0) {
            // Still out: again with the phi classes that may live in a slot
            // among the candidates (#307), so a function that fitted before
            // is allocated as before. As the reference.
            _vecCalleeUsed = new Map();
            _vBorrowed = new Map();
            _vLent = new Map();
            _vRemat = new Map();
            Map* rematOf2 = vecRematCandidates(fn, vecVals);
            _vRematOf = rematOf2;
            _vSpill = new Map();
            _vSpillOrder = new Array();
            _vSpillAlias = new Map();
            _vSpillOf = vecSpillCandidates(fn, vecVals, rematOf2);
            _vPhiSpillOf = vecPhiSpillCandidates(fn, vecVals);
            _vScratchLo = (u32)27;
            regOf = vecScan(fn, classes, lo, hi, true);
        }
        if (regOf == (Map*)0) {
            Stdio.printf("xcc-cg-arm64: error: vector register pressure "
                         "exceeded the 14-register pool (v18-v31) in '%s'\n",
                         fn.name().cString());
            Process.exit((i32)1);
        }
        for (u32 i = (u32)0; i < vecVals.count(); i = i + (u32)1) {
            IRValue* v = (IRValue*)vecVals.get(i);
            Object* r = regOf.get((Hashable*)classOfVec(v));
            if (r == (Object*)0) continue;
            String* name = String.withCString("v");
            name.appendFormat("%ld", ((Number*)r).asI32());
            _vecReg.set((Hashable*)v, (Object*)name);
        }
    }

    Map* _vRematOf;     // the classes that may be given up: class -> its constant
    // A vector the allocator gave no register that is not a constant (it ran
    // out): it lives in a 16-byte frame slot of its own, stored where it is
    // defined and loaded into v31/v30/v29 where it is read. x86 spills to the
    // value's own slot; arm64's vector values have 8-byte colourable slots, so
    // these are laid out after the value slots (buildSlots). As the reference.
    Map* _vSpillOf;     // the classes that may be spilled (value -> value)
    Map* _vSpill;       // spilled value -> its frame offset (Number), set by buildSlots
    Array* _vSpillOrder; // the spilled values, in the order given up
    // A spilled phi class's other members (the values coalesced onto the
    // phi): member -> the phi, whose slot they share as they would share its
    // register. buildSlots gives them its offset.
    Map* _vSpillAlias;
    Map* _vPhiSpillOf;  // the phi classes that may live in a slot (phi -> phi)

    // The classes that are one constant's splat and nothing else: no phi, no
    // lane group, no other member. Each maps to the constant operand.
    Map* vecRematCandidates(IRFunc* fn, Array* vecVals)
    {
        Map* r = new Map();
        Map* members = new Map();
        Map* consts = new Map();
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1) {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1) {
                IRInsn* n = (IRInsn*)bb.insns().get(i);
                if (n.isOp(opConst) && n.res() != (IRValue*)0 && n.ops().count() >= 1) {
                    IROperand* k = (IROperand*)n.ops().get((u32)0);
                    if (k.kind() == (u8)OPK_IMMI || k.kind() == (u8)OPK_IMMF)
                        consts.set((Hashable*)n.res(), (Object*)n);
                }
            }
        }
        for (u32 i = (u32)0; i < vecVals.count(); i = i + (u32)1) {
            IRValue* v = (IRValue*)vecVals.get(i);
            IRValue* c = classOfVec(v);
            if (c != v) members.set((Hashable*)c, (Object*)c);
        }
        // A value a vector phi reads keeps a register: the edge copy moves it
        // from one (#220: an entry value kept apart from its phi, made again
        // where read, was never copied in, and the phi started from whatever
        // its register held).
        Map* phiIn = new Map();
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1) {
            Array* ps = ((IRBlock*)fn.blocks().get(b)).phis();
            for (u32 i = (u32)0; i < ps.count(); i = i + (u32)1) {
                IRInsn* p = (IRInsn*)ps.get(i);
                if (p.res() == (IRValue*)0 || !isVecTy(p.res().ty())) continue;
                for (u32 k = (u32)0; k < p.ops().count(); k = k + (u32)1) {
                    IROperand* o = (IROperand*)p.ops().get(k);
                    if (o.kind() == (u8)OPK_USE && o.val() != (IRValue*)0) phiIn.set((Hashable*)o.val(), (Object*)o.val());
                }
            }
        }
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1) {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1) {
                IRInsn* n = (IRInsn*)bb.insns().get(i);
                if (!n.isOp(opVSplat) || n.res() == (IRValue*)0 || n.ops().count() < 1) continue;
                IRValue* v = n.res();
                if (classOfVec(v) != v || inMap(members, v) || inMap(_vVecPhis, v) || inMap(phiIn, v)
                    || _laneBase.get((Hashable*)v) != (Object*)0 || _laneLeader.get((Hashable*)v) != (Object*)0) continue;
                IROperand* o = (IROperand*)n.ops().get((u32)0);
                IROperand* k = (IROperand*)0;
                if (o.kind() == (u8)OPK_IMMI || o.kind() == (u8)OPK_IMMF)
                    k = o;
                else if (o.kind() == (u8)OPK_USE && o.val() != (IRValue*)0) {
                    IRInsn* d = (IRInsn*)consts.get((Hashable*)o.val());
                    if (d != (IRInsn*)0) k = (IROperand*)d.ops().get((u32)0);
                }
                if (k != (IROperand*)0) r.set((Hashable*)v, (Object*)k);
            }
        }
        return r;
    }

    // The classes that may be spilled: one member (the value itself), defined
    // by an instruction, not a phi or a phi's incoming value (the edge copies
    // registers), not in a lane group, not a constant's splat (those are made
    // again instead), and read by no terminator. As the reference.
    Map* vecSpillCandidates(IRFunc* fn, Array* vecVals, Map* rematOf)
    {
        Map* r = new Map();
        Map* members = new Map();
        for (u32 i = (u32)0; i < vecVals.count(); i = i + (u32)1) {
            IRValue* v = (IRValue*)vecVals.get(i);
            IRValue* c = classOfVec(v);
            if (c != v) members.set((Hashable*)c, (Object*)c);
        }
        Map* barred = new Map();
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1) {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            for (u32 i = (u32)0; i < bb.phis().count(); i = i + (u32)1) {
                IRInsn* p = (IRInsn*)bb.phis().get(i);
                for (u32 k = (u32)0; k < p.ops().count(); k = k + (u32)1) {
                    IROperand* o = (IROperand*)p.ops().get(k);
                    if (o.kind() == (u8)OPK_USE && o.val() != (IRValue*)0) barred.set((Hashable*)o.val(), (Object*)o.val());
                }
            }
            IRInsn* t = bb.term();
            for (u32 k = (u32)0; t != (IRInsn*)0 && k < t.ops().count(); k = k + (u32)1) {
                IROperand* o = (IROperand*)t.ops().get(k);
                if (o.kind() == (u8)OPK_USE && o.val() != (IRValue*)0) barred.set((Hashable*)o.val(), (Object*)o.val());
            }
        }
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1) {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1) {
                IRInsn* n = (IRInsn*)bb.insns().get(i);
                IRValue* v = n.res();
                if (v == (IRValue*)0 || !isVecTy(v.ty())) continue;
                if (classOfVec(v) != v || inMap(members, v) || inMap(_vVecPhis, v) || inMap(rematOf, v)
                    || inMap(barred, v)
                    || _laneBase.get((Hashable*)v) != (Object*)0 || _laneLeader.get((Hashable*)v) != (Object*)0) continue;
                r.set((Hashable*)v, (Object*)v);
            }
        }
        return r;
    }

    // The phi classes that may live in a frame slot (#307): those whose edges
    // move nothing between registers, so that with the whole class in one slot
    // no edge needs a copy. The phi heads its own class, every value it takes
    // is a member, every member is an instruction's result (not a phi, not in
    // a lane group), and neither the phi nor a member is read by another phi
    // or a terminator. As the reference.
    Map* vecPhiSpillCandidates(IRFunc* fn, Array* vecVals)
    {
        Map* r = new Map();
        Map* defined = new Map();
        Map* termRead = new Map();
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1) {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1) {
                IRInsn* n = (IRInsn*)bb.insns().get(i);
                if (n.res() != (IRValue*)0) defined.set((Hashable*)n.res(), (Object*)n.res());
            }
            IRInsn* t = bb.term();
            for (u32 k = (u32)0; t != (IRInsn*)0 && k < t.ops().count(); k = k + (u32)1) {
                IROperand* o = (IROperand*)t.ops().get(k);
                if (o.kind() == (u8)OPK_USE && o.val() != (IRValue*)0) termRead.set((Hashable*)o.val(), (Object*)o.val());
            }
        }
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1) {
            Array* ps = ((IRBlock*)fn.blocks().get(b)).phis();
            for (u32 i = (u32)0; i < ps.count(); i = i + (u32)1) {
                IRInsn* p = (IRInsn*)ps.get(i);
                IRValue* c = p.res();
                if (c == (IRValue*)0 || !isVecTy(c.ty())) continue;
                if (_vecClass.get((Hashable*)c) != (Object*)0 || inMap(termRead, c)
                    || _laneBase.get((Hashable*)c) != (Object*)0 || _laneLeader.get((Hashable*)c) != (Object*)0) continue;
                bool ok = true;
                for (u32 k = (u32)0; ok && k < p.ops().count(); k = k + (u32)1) {
                    IROperand* o = (IROperand*)p.ops().get(k);
                    if (o.kind() == (u8)OPK_BLOCK) continue;
                    if (o.kind() != (u8)OPK_USE || o.val() == (IRValue*)0
                        || (IRValue*)_vecClass.get((Hashable*)o.val()) != c) ok = false;
                }
                Array* ck = _vecClass.allKeys();
                for (u32 q = (u32)0; ok && q < ck.count(); q = q + (u32)1) {
                    IRValue* m = (IRValue*)ck.get(q);
                    if ((IRValue*)_vecClass.get((Hashable*)m) != c) continue;
                    if (!inMap(defined, m) || inMap(_vVecPhis, m) || inMap(termRead, m)
                        || _laneBase.get((Hashable*)m) != (Object*)0 || _laneLeader.get((Hashable*)m) != (Object*)0) ok = false;
                }
                for (u32 qb = (u32)0; ok && qb < fn.blocks().count(); qb = qb + (u32)1) {
                    Array* qs = ((IRBlock*)fn.blocks().get(qb)).phis();
                    for (u32 j = (u32)0; ok && j < qs.count(); j = j + (u32)1) {
                        IRInsn* q = (IRInsn*)qs.get(j);
                        if (q == p) continue;
                        for (u32 k = (u32)0; ok && k < q.ops().count(); k = k + (u32)1) {
                            IROperand* o = (IROperand*)q.ops().get(k);
                            if (o.kind() == (u8)OPK_USE && o.val() != (IRValue*)0
                                && (o.val() == c || (IRValue*)_vecClass.get((Hashable*)o.val()) == c)) ok = false;
                        }
                    }
                }
                if (ok) r.set((Hashable*)c, (Object*)c);
            }
        }
        return r;
    }

    // The scan itself: class -> register, or 0 when the pool runs out. With
    // `remat`, v29-v31 stay out of the pool and a constant splat gives way.
    Map* vecScan(IRFunc* fn, Array* classes, Map* lo, Map* hi, bool remat)
    {
        Array* freePool = new Array();
        // A function with no float scalars leaves the FP allocator's homes
        // (d8-d15) unused, so the vector pool takes v8-v15 too: at the bottom
        // of the stack, used only once v18-v31 are all live, so a function
        // that fits in 14 is allocated exactly as before. Their d halves are
        // callee-saved (_vecCalleeUsed, added to _savedRegs with the frame).
        if (vecFpFree(fn))
            for (u32 r = (u32)8; r <= (u32)15; r = r + (u32)1)
                freePool.add((Object*)Number.with((i32)r));
        for (u32 r = (u32)18; r <= (remat ? _vScratchLo - (u32)1 : (u32)31); r = r + (u32)1)
            freePool.add((Object*)Number.with((i32)r));
        Array* active = new Array();
        Map* regOf = new Map();
        for (u32 c = (u32)0; c < classes.count(); c = c + (u32)1) {
            IRValue* cls = (IRValue*)classes.get(c);
            i32 start = ((Number*)lo.get((Hashable*)cls)).asI32();
            Array* still = new Array();
            for (u32 a = (u32)0; a < active.count(); a = a + (u32)1) {
                IRValue* av = (IRValue*)active.get(a);
                // A borrowed register is the phi class's: expiry does not free it.
                if (((Number*)hi.get((Hashable*)av)).asI32() < start) {
                    if (!inMap(_vBorrowed, av))
                        freePool.add((Object*)regOf.get((Hashable*)av));
                }
                else still.add((Object*)av);
            }
            active = still;
            // Exhaustion is a HARD failure, never a silent reuse of a live
            // register (#1198): the caller retries with remat, then errors.
            if (freePool.count() == (u32)0) {
                if (!remat) return (Map*)0;
                // The candidate that ends last (then starts last: starts are
                // unique) among the live and this one.
                IRValue* victim = (IRValue*)0;
                i32 far = (i32)0 - (i32)1;
                i32 farLo = (i32)0 - (i32)1;
                if (inMap(_vRematOf, cls) || inMap(_vSpillOf, cls) || inMap(_vPhiSpillOf, cls)) {
                    victim = cls;
                    far = ((Number*)hi.get((Hashable*)cls)).asI32();
                    farLo = ((Number*)lo.get((Hashable*)cls)).asI32();
                }
                for (u32 a = (u32)0; a < active.count(); a = a + (u32)1) {
                    IRValue* av = (IRValue*)active.get(a);
                    if ((!inMap(_vRematOf, av) && !inMap(_vSpillOf, av) && !inMap(_vPhiSpillOf, av))
                        || inMap(_vBorrowed, av) || inMap(_vLent, av)) continue;
                    i32 h = ((Number*)hi.get((Hashable*)av)).asI32();
                    i32 l = ((Number*)lo.get((Hashable*)av)).asI32();
                    if (h > far || (h == far && l > farLo)) { far = h; farLo = l; victim = av; }
                }
                if (victim == (IRValue*)0) return (Map*)0;
                // A constant is made again where it is read; anything else
                // lives in a frame slot of its own. A phi class's members
                // share its slot: each is stored where it is defined, and the
                // edges, which move nothing between members of one class, need
                // no copy.
                if (inMap(_vRematOf, victim))
                    _vRemat.set((Hashable*)victim, _vRematOf.get((Hashable*)victim));
                else {
                    _vSpill.set((Hashable*)victim, (Object*)Number.withU32((u32)0));
                    _vSpillOrder.add((Object*)victim);
                    if (inMap(_vPhiSpillOf, victim)) {
                        Array* ck = _vecClass.allKeys();
                        for (u32 q = (u32)0; q < ck.count(); q = q + (u32)1) {
                            IRValue* m = (IRValue*)ck.get(q);
                            if ((IRValue*)_vecClass.get((Hashable*)m) != victim) continue;
                            _vSpill.set((Hashable*)m, (Object*)Number.withU32((u32)0));
                            _vSpillAlias.set((Hashable*)m, (Object*)victim);
                        }
                    }
                }
                if (victim == cls) continue;
                freePool.add(regOf.get((Hashable*)victim));
                regOf.remove((Hashable*)victim);
                Array* keep = new Array();
                for (u32 a = (u32)0; a < active.count(); a = a + (u32)1)
                    if ((IRValue*)active.get(a) != victim) keep.add(active.get(a));
                active = keep;
            }
            // A VAdd may take the register of an operand that dies AT it (the
            // reference explains), the non-product operand first.
            Object* reg = vecReuseFor(fn, cls, start, active, regOf, hi);
            if (reg == (Object*)0) {
                reg = (Object*)freePool.get(freePool.count() - (u32)1);
                freePool.removeAt(freePool.count() - (u32)1);
            }
            regOf.set((Hashable*)cls, reg);
            i32 rn = ((Number*)reg).asI32();
            if (rn >= (i32)8 && rn <= (i32)15) {
                String* dn = String.withFormat("d%ld", rn);
                _vecCalleeUsed.set((Hashable*)dn, (Object*)dn);
            }
            active.add((Object*)cls);
            sortByEnd(active, hi);
        }
        return regOf;
    }

    // The float homes and the vector registers (#20). The vector registers are
    // given out first; a float may then take one over any stretch where no
    // vector value holds it. A register goes from fpCaller altogether when a
    // vector phi or anything coalesced with one holds it (written by edge
    // copies, as a scalar phi's), a lane group fills it (its members are
    // read past their own intervals), a value on it has no interval, or it is
    // the remat and spill scratch v29-v31 once anything was given up. On any
    // other the vector values' intervals are placed first (_fpSeed*), so
    // assignTier fits floats around them. As the reference.
    Array* _fpSeedReg;
    Array* _fpSeedLo;
    Array* _fpSeedHi;
    void vecHomeSeeds(IRFunc* fn, Array* fpCaller)
    {
        Map* phiVal = new Map();
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1) {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            for (u32 i = (u32)0; i < bb.phis().count(); i = i + (u32)1) {
                IRInsn* p = (IRInsn*)bb.phis().get(i);
                if (p.res() == (IRValue*)0 || !isVecTy(p.res().ty())) continue;
                phiVal.set((Hashable*)p.res(), (Object*)p.res());
                for (u32 k = (u32)0; k < p.ops().count(); k = k + (u32)1) {
                    IROperand* o = (IROperand*)p.ops().get(k);
                    if (o.kind() == (u8)OPK_USE && o.val() != (IRValue*)0)
                        phiVal.set((Hashable*)o.val(), (Object*)o.val());
                }
            }
        }
        bool scratch = (_vRemat != (Map*)0 && _vRemat.count() > (u32)0) || (_vSpill != (Map*)0 && _vSpill.count() > (u32)0);
        Map* bad = new Map();
        if (scratch) {
            bad.set((Hashable*)String.withCString("d29"), (Object*)String.withCString("d29"));
            bad.set((Hashable*)String.withCString("d30"), (Object*)String.withCString("d30"));
            bad.set((Hashable*)String.withCString("d31"), (Object*)String.withCString("d31"));
            if (_vScratchLo < (u32)29) {
                bad.set((Hashable*)String.withCString("d27"), (Object*)String.withCString("d27"));
                bad.set((Hashable*)String.withCString("d28"), (Object*)String.withCString("d28"));
            }
        }
        Array* sReg = new Array();
        Array* sLo = new Array();
        Array* sHi = new Array();
        Array* vk = _vecReg == (Map*)0 ? new Array() : _vecReg.allKeys();
        for (u32 i = (u32)0; i < vk.count(); i = i + (u32)1) {
            IRValue* v = (IRValue*)vk.get(i);
            String* g = (String*)_vecReg.get((Hashable*)v);
            if (g == (String*)0 || g.byteLength() < (u32)2) continue;
            String* d = String.withCString("d");
            d.append(g.substringFromByte((u32)1));
            if (inMap(phiVal, v) || _laneLeader.get((Hashable*)v) != (Object*)0 || inMap(_laneSkip, v)
                || _start.get((Hashable*)v) == (Object*)0 || _end.get((Hashable*)v) == (Object*)0) {
                bad.set((Hashable*)d, (Object*)d);
                continue;
            }
            sReg.add((Object*)d);
            sLo.add((Object*)Number.withI32(startOf(v)));
            sHi.add((Object*)Number.withI32(endOf(v)));
        }
        for (u32 i = fpCaller.count(); i > (u32)0; i = i - (u32)1)
            if (bad.get((Hashable*)fpCaller.get(i - (u32)1)) != (Object*)0)
                fpCaller.removeAt(i - (u32)1);
        for (u32 i = (u32)0; i < sReg.count(); i = i + (u32)1) {
            if (bad.get((Hashable*)sReg.get(i)) != (Object*)0) continue;
            _fpSeedReg.add(sReg.get(i));
            _fpSeedLo.add(sLo.get(i));
            _fpSeedHi.add(sHi.get(i));
        }
    }

    // No float scalar anywhere in fn: no value of type F32/F64, defined or
    // read. Then the FP allocator homes nothing and v8-v15 are the vectors'.
    static bool vecFpFree(IRFunc* fn)
    {
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1) {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            for (u32 part = (u32)0; part < (u32)2; part = part + (u32)1) {
                Array* list = part == (u32)0 ? bb.phis() : bb.insns();
                for (u32 i = (u32)0; i < list.count(); i = i + (u32)1) {
                    IRInsn* n = (IRInsn*)list.get(i);
                    if (n.res() != (IRValue*)0 && CgCommon.isFloatTy(n.res().ty())) return false;
                    for (u32 k = (u32)0; k < n.ops().count(); k = k + (u32)1) {
                        IROperand* o = (IROperand*)n.ops().get(k);
                        if (o.kind() == (u8)OPK_USE && o.val() != (IRValue*)0 && CgCommon.isFloatTy(o.val().ty())) return false;
                    }
                }
            }
        }
        return true;
    }

    IRInsn* vecDefOf(IRFunc* fn, IRValue* v)
    {
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1) {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1) {
                IRInsn* n = (IRInsn*)bb.insns().get(i);
                if (n.res() == v) return n;
            }
        }
        return (IRInsn*)0;
    }

    Object* vecReuseFor(IRFunc* fn, IRValue* cls, i32 start, Array* active, Map* regOf, Map* hi)
    {
        IRInsn* def = vecDefOf(fn, cls);
        if (def == (IRInsn*)0 || !def.isOp(opVAdd) || def.ops().count() != 2)
            return (Object*)0;
        IROperand* d0 = (IROperand*)def.ops().get((u32)0);
        IROperand* d1 = (IROperand*)def.ops().get((u32)1);
        if (d0.kind() != (u8)OPK_USE || d1.kind() != (u8)OPK_USE) return (Object*)0;
        for (u32 pass = (u32)0; pass < (u32)2; pass = pass + (u32)1) {
            for (u32 q = (u32)0; q < (u32)2; q = q + (u32)1) {
                IROperand* o = q == (u32)0 ? d0 : d1;
                IRInsn* od = vecDefOf(fn, o.val());
                bool isProduct = od != (IRInsn*)0 && od.isOp(opVMul);
                if ((pass == (u32)0) == isProduct) continue;
                IRValue* ocls = classOfVec(o.val());
                if (ocls == cls || regOf.get((Hashable*)ocls) == (Object*)0) continue;
                u32 ai = active.count();
                for (u32 k = (u32)0; k < active.count(); k = k + (u32)1)
                    if ((IRValue*)active.get(k) == ocls) { ai = k; break; }
                if (ai == active.count()) continue;
                if (((Number*)hi.get((Hashable*)ocls)).asI32() != start) {
                    // The accumulator phi itself, read for the last time here:
                    // its register is free until the back-edge value is
                    // written, so a chain that ends by then can run in it.
                    Object* lu = _vValLast.get((Hashable*)o.val());
                    Object* bd = _vBackDef.get((Hashable*)ocls);
                    if (inMap(_vVecPhis, o.val()) && ocls == o.val() && lu != (Object*)0 &&
                        ((Number*)lu).asI32() == start && bd != (Object*)0 &&
                        ((Number*)hi.get((Hashable*)cls)).asI32() <= ((Number*)bd).asI32()) {
                        _vBorrowed.set((Hashable*)cls, (Object*)cls);
                        _vLent.set((Hashable*)ocls, (Object*)ocls);
                        return regOf.get((Hashable*)ocls);
                    }
                    continue;
                }
                active.removeAt(ai);
                if (inMap(_vBorrowed, ocls)) _vBorrowed.set((Hashable*)cls, (Object*)cls);
                return regOf.get((Hashable*)ocls);
            }
        }
        return (Object*)0;
    }

    // Lane groups (see _laneOf). A broadcast qualifies when it splats a 32-bit
    // scalar Load in its block that nothing else reads, every use of the
    // broadcast is a vector multiply, and the vector is four lanes. Four of
    // them whose loads read `base`, `base+1`, `base+2`, `base+3` (elements)
    // from one memory state (so no store comes between) form a group; the
    // vector load replaces the four scalar ones at the first broadcast, and
    // each multiply reads its lane: the dup and three of every four loads go.
    void computeLaneGroups(IRFunc* fn)
    {
        _laneOf = new Map();
        _laneLeader = new Map();
        _laneBase = new Map();
        _laneOff = new Map();
        _laneSkip = new Map();
        Map* uses = new Map();        // value -> read count
        Map* allMul = new Map();      // value -> false once a non-VMul reads it
        Map* defOf = new Map();
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1) {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            for (u32 part = (u32)0; part < (u32)3; part = part + (u32)1) {
                Array* list = part == (u32)0 ? bb.phis() : bb.insns();
                u32 cnt = part == (u32)2 ? (bb.term() != (IRInsn*)0 ? (u32)1 : (u32)0) : list.count();
                for (u32 i = (u32)0; i < cnt; i = i + (u32)1) {
                    IRInsn* n = part == (u32)2 ? bb.term() : (IRInsn*)list.get(i);
                    if (n.res() != (IRValue*)0) defOf.set((Hashable*)n.res(), (Object*)n);
                    for (u32 k = (u32)0; k < n.ops().count(); k = k + (u32)1) {
                        IROperand* o = (IROperand*)n.ops().get(k);
                        if (o.kind() != (u8)OPK_USE || o.val() == (IRValue*)0) continue;
                        Object* c = uses.get((Hashable*)o.val());
                        uses.set((Hashable*)o.val(), (Object*)Number.withU32(c == (Object*)0 ? (u32)1 : ((Number*)c).asU32() + (u32)1));
                        if (!n.isOp(opVMul))
                            allMul.set((Hashable*)o.val(), (Object*)o.val());
                    }
                }
            }
        }
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1) {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            // Candidates in block order: splat, base value, element offset, memory value.
            Array* cSp = new Array();
            Array* cBase = new Array();
            Array* cOff = new Array();
            Array* cMem = new Array();
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1) {
                IRInsn* sp = (IRInsn*)bb.insns().get(i);
                if (!sp.isOp(opVSplat) || sp.res() == (IRValue*)0 || sp.ops().count() < 1) continue;
                String* lane = laneOf(sp.res().ty());
                // Four 32-bit lanes: `Vec(lane)` is the 16-byte vector.
                if (lane == (String*)0 || width(lane) != (u32)4 || sp.res().ty().byteLength() != lane.byteLength() + (u32)5) continue;
                IROperand* so = (IROperand*)sp.ops().get((u32)0);
                if (so.kind() != (u8)OPK_USE || so.val() == (IRValue*)0) continue;
                Object* uc = uses.get((Hashable*)so.val());
                if (uc == (Object*)0 || ((Number*)uc).asU32() != (u32)1) continue;
                Object* ldo = defOf.get((Hashable*)so.val());
                if (ldo == (Object*)0) continue;
                IRInsn* ld = (IRInsn*)ldo;
                if (!ld.isOp(opLoad) || !hasInsnIn(bb.insns(), ld) || ld.ops().count() < 2) continue;
                IROperand* la0 = (IROperand*)ld.ops().get((u32)0);
                IROperand* la1 = (IROperand*)ld.ops().get((u32)1);
                if (la0.kind() != (u8)OPK_USE || la1.kind() != (u8)OPK_USE) continue;
                if (uses.get((Hashable*)sp.res()) == (Object*)0 || inMap(allMul, sp.res())) continue;
                IRValue* base = la0.val();
                i64 off = (i64)0;
                Object* ado = defOf.get((Hashable*)base);
                if (ado != (Object*)0) {
                    IRInsn* ad = (IRInsn*)ado;
                    if (ad.isOp(opElementAddr) && ad.ops().count() == 2 &&
                        ((IROperand*)ad.ops().get((u32)0)).kind() == (u8)OPK_USE &&
                        ((IROperand*)ad.ops().get((u32)1)).kind() == (u8)OPK_IMMI &&
                        ad.res() != (IRValue*)0 && width(pointeeOf(ad.res().ty())) == (u32)4) {
                        base = ((IROperand*)ad.ops().get((u32)0)).val();
                        off = ((IROperand*)ad.ops().get((u32)1)).imm();
                    }
                }
                cSp.add((Object*)sp);
                cBase.add((Object*)base);
                cOff.add((Object*)Number.withI64(off));
                cMem.add((Object*)la1.val());
            }
            Map* taken = new Map();
            for (u32 i = (u32)0; i < cSp.count(); i = i + (u32)1) {
                IRInsn* lead = (IRInsn*)cSp.get(i);
                if (inMap(taken, lead.res())) continue;
                i64 o0 = ((Number*)cOff.get(i)).asI64();
                if (o0 * (i64)4 < (i64)-256 || o0 * (i64)4 + (i64)16 > (i64)4096 ||
                    (o0 * (i64)4 > (i64)255 && (o0 * (i64)4) % (i64)16 != (i64)0)) continue;
                IRInsn* m0 = (IRInsn*)0;
                IRInsn* m1 = (IRInsn*)0;
                IRInsn* m2 = (IRInsn*)0;
                IRInsn* m3 = (IRInsn*)0;
                for (u32 j = i; j < cSp.count(); j = j + (u32)1) {
                    if (cBase.get(j) != cBase.get(i) || cMem.get(j) != cMem.get(i)) continue;
                    i64 d = ((Number*)cOff.get(j)).asI64() - o0;
                    IRInsn* spj = (IRInsn*)cSp.get(j);
                    if (d < (i64)0 || d > (i64)3 || inMap(taken, spj.res())) continue;
                    if (d == (i64)0) { if (m0 == (IRInsn*)0) m0 = spj; }
                    else if (d == (i64)1) { if (m1 == (IRInsn*)0) m1 = spj; }
                    else if (d == (i64)2) { if (m2 == (IRInsn*)0) m2 = spj; }
                    else if (m3 == (IRInsn*)0) m3 = spj;
                }
                if (m0 == (IRInsn*)0 || m1 == (IRInsn*)0 || m2 == (IRInsn*)0 || m3 == (IRInsn*)0 || m0 != lead) continue;
                for (u32 k = (u32)0; k < (u32)4; k = k + (u32)1) {
                    IRInsn* m = k == (u32)0 ? m0 : (k == (u32)1 ? m1 : (k == (u32)2 ? m2 : m3));
                    taken.set((Hashable*)m.res(), (Object*)m.res());
                    _laneOf.set((Hashable*)m.res(), (Object*)Number.withU32(k));
                    _laneLeader.set((Hashable*)m.res(), (Object*)lead.res());
                    IRValue* sl = ((IROperand*)m.ops().get((u32)0)).val();
                    _laneSkip.set((Hashable*)sl, (Object*)sl);                  // its scalar load
                    if (k != (u32)0) _laneSkip.set((Hashable*)m.res(), (Object*)m.res());   // a member broadcast
                }
                _laneBase.set((Hashable*)lead.res(), (Object*)IROperand.useVal((IRValue*)cBase.get(i)));
                _laneOff.set((Hashable*)lead.res(), (Object*)Number.withI64(o0 * (i64)4));
            }
        }
    }

    static bool hasInsnIn(Array* a, IRInsn* n)
    {
        for (u32 i = (u32)0; i < a.count(); i = i + (u32)1)
            if ((IRInsn*)a.get(i) == n) return true;
        return false;
    }

    IRValue* classOfVec(IRValue* v)
    {
        Object* c = _vecClass.get((Hashable*)v);
        return c == (Object*)0 ? v : (IRValue*)c;
    }

    static void collectVecs(Array* into, Array* list)
    {
        for (u32 i = (u32)0; i < list.count(); i = i + (u32)1) {
            IRInsn* n = (IRInsn*)list.get(i);
            if (n.res() != (IRValue*)0 && isVecTy(n.res().ty()) && !hasVal(into, n.res()))
                into.add((Object*)n.res());
        }
    }

    i32 touchList(Array* list, Array* vecVals, Array* classes, Map* lo, Map* hi, i32 pos)
    {
        for (u32 i = (u32)0; i < list.count(); i = i + (u32)1)
            pos = touchInsn((IRInsn*)list.get(i), vecVals, classes, lo, hi, pos);
        return pos;
    }

    i32 touchInsn(IRInsn* n, Array* vecVals, Array* classes, Map* lo, Map* hi, i32 pos)
    {
        if (n.res() != (IRValue*)0) touchVec(n.res(), vecVals, classes, lo, hi, pos);
        for (u32 k = (u32)0; k < n.ops().count(); k = k + (u32)1) {
            IROperand* o = (IROperand*)n.ops().get(k);
            if (o.kind() == (u8)OPK_USE && o.val() != (IRValue*)0)
                touchVec(o.val(), vecVals, classes, lo, hi, pos);
        }
        return pos + (i32)1;
    }

    void touchVec(IRValue* v, Array* vecVals, Array* classes, Map* lo, Map* hi, i32 pos)
    {
        if (!hasVal(vecVals, v)) return;
        IRValue* cls = classOfVec(v);
        Object* l = lo.get((Hashable*)cls);
        if (l == (Object*)0) {
            classes.add((Object*)cls);
            lo.set((Hashable*)cls, (Object*)Number.withI32(pos));
            hi.set((Hashable*)cls, (Object*)Number.withI32(pos));
            return;
        }
        if (pos < ((Number*)l).asI32()) lo.set((Hashable*)cls, (Object*)Number.withI32(pos));
        if (pos > ((Number*)hi.get((Hashable*)cls)).asI32())
            hi.set((Hashable*)cls, (Object*)Number.withI32(pos));
    }

    static void sortByStart(Array* a, Map* key) { sortByKey(a, key); }
    static void sortByEnd(Array* a, Map* key)   { sortByKey(a, key); }

    // Stable sort on the interval endpoint, n log n (#540; it was an insertion
    // sort). Each key is read once and offset by 2^31, so the unsigned order
    // of the offset keys is the signed order of the endpoints.
    static void sortByKey(Array* a, Map* key)
    {
        Array* keys = new Array();
        for (u32 i = 0; i < a.count(); i = i + 1) {
            i32 k = ((Number*)key.get((Hashable*)(IRValue*)a.get(i))).asI32();
            keys.add((Object*)Number.withU32((u32)k ^ (u32)$80000000));
        }
        SortStable.byU32(a, keys);
    }

    // ── Floating point ───────────────────────────────────────────────────
    //
    // This target is natively IEEE, so a float op is one instruction. s0/s1
    // (d0/d1 for a double) are the FP scratch pair.
    static String* fregName(u32 n, String* ty)
    {
        String* o = String.withCString(
            ty != (String*)0 && IRType.is(ty, tyF64) ? "d" : "s");
        o.appendFormat("%lu", n);
        return o;
    }

    void emitFBin(IRInsn* n, String* mnem)
    {
        if (n.res() == (IRValue*)0 || n.ops().count() < (u32)2) { unsupported(n.op()); return; }
        String* ty = n.res().ty();
        // Half precision (FEAT_FP16): the operands and the result are f16
        // patterns, U16s in core registers (pack-native, float sizes F5a).
        // As the reference.
        if (IRType.is(ty, tyU16)) {
            String* ha = operandReg((IROperand*)n.ops().get(0), String.withCString("w16"));
            _out.appendFormat("    fmov s0, %s\n", ha.cString());
            String* hb = operandReg((IROperand*)n.ops().get(1), String.withCString("w16"));
            _out.appendFormat("    fmov s1, %s\n", hb.cString());
            _out.appendFormat("    %s h0, h0, h1\n", mnem.cString());
            String* hd = resultReg(n.res(), String.withCString("w16"));
            _out.appendFormat("    fmov %s, s0\n", hd.cString());
            storeReg(hd, n.res());
            return;
        }
        String* a = operandReg((IROperand*)n.ops().get((u32)0), fregName((u32)0, ty));
        String* b = operandReg((IROperand*)n.ops().get((u32)1), fregName((u32)1, ty));
        String* d = resultReg(n.res(), fregName((u32)0, ty));
        _out.appendFormat("    %s %s, %s, %s\n", mnem.cString(), d.cString(),
                          a.cString(), b.cString());
        storeReg(d, n.res());
    }

    void emitFUnary(IRInsn* n, String* mnem)
    {
        if (n.res() == (IRValue*)0 || n.ops().count() < (u32)1) { unsupported(n.op()); return; }
        String* ty = n.res().ty();
        if (IRType.is(ty, tyU16)) {   // an f16 pattern (the square root)
            String* ha = operandReg((IROperand*)n.ops().get(0), String.withCString("w16"));
            _out.appendFormat("    fmov s0, %s\n", ha.cString());
            _out.appendFormat("    %s h0, h0\n", mnem.cString());
            String* hd = resultReg(n.res(), String.withCString("w16"));
            _out.appendFormat("    fmov %s, s0\n", hd.cString());
            storeReg(hd, n.res());
            return;
        }
        String* a = operandReg((IROperand*)n.ops().get((u32)0), fregName((u32)0, ty));
        String* d = resultReg(n.res(), fregName((u32)0, ty));
        _out.appendFormat("    %s %s, %s\n", mnem.cString(), d.cString(), a.cString());
        storeReg(d, n.res());
    }

    void emitFCmp(IRInsn* n)
    {
        if (n.res() == (IRValue*)0 || n.ops().count() < (u32)2) { unsupported(n.op()); return; }
        String* cond = emitCompareF(n);
        String* d = resultReg(n.res(), String.withCString("w16"));
        _out.appendFormat("    cset %s, %s\n", d.cString(), cond.cString());
        storeReg(d, n.res());
    }

    // The float compare as a condition: emit the `fcmp` and return what it
    // leaves in the flags. The standalone FCmp materialises a 0/1 with cset;
    // a fused one — its readers all conditions of a Select in the same block —
    // is emitted at the reader instead (the reference explains).
    String* emitCompareF(IRInsn* n)
    {
        String* at = opType((IROperand*)n.ops().get((u32)0));
        // Two f16 patterns (U16s): compared in half precision (FEAT_FP16),
        // which orders them as their f32 values do. As the reference.
        if (at != (String*)0 && IRType.is(at, tyU16)) {
            String* ha = operandReg((IROperand*)n.ops().get(0), String.withCString("w16"));
            _out.appendFormat("    fmov s0, %s\n", ha.cString());
            String* hb = operandReg((IROperand*)n.ops().get(1), String.withCString("w16"));
            _out.appendFormat("    fmov s1, %s\n", hb.cString());
            _out.appendCString("    fcmp h0, h1\n");
            return fcmpCond(n.pred());
        }
        String* a = operandReg((IROperand*)n.ops().get((u32)0), fregName((u32)0, at));
        String* b = operandReg((IROperand*)n.ops().get((u32)1), fregName((u32)1, at));
        _out.appendFormat("    fcmp %s, %s\n", a.cString(), b.cString());
        return fcmpCond(n.pred());
    }

    // The AArch64 condition that holds when `cc` does NOT: what a `b.` needs to
    // branch the other way. A FLAG inversion, not a relation inversion — which
    // is what a short-circuit `&&` needs, and why mi/pl and ls/hi (the float
    // pairs) are not the obvious ones.
    static String* invertCond(String* cc)
    {
        if (cc == (String*)0) return String.withCString("eq");
        if (cc.equals(String.withCString("eq"))) return String.withCString("ne");
        if (cc.equals(String.withCString("ne"))) return String.withCString("eq");
        if (cc.equals(String.withCString("mi"))) return String.withCString("pl");
        if (cc.equals(String.withCString("pl"))) return String.withCString("mi");
        if (cc.equals(String.withCString("gt"))) return String.withCString("le");
        if (cc.equals(String.withCString("le"))) return String.withCString("gt");
        if (cc.equals(String.withCString("ls"))) return String.withCString("hi");
        if (cc.equals(String.withCString("hi"))) return String.withCString("ls");
        if (cc.equals(String.withCString("ge"))) return String.withCString("lt");
        if (cc.equals(String.withCString("lt"))) return String.withCString("ge");
        if (cc.equals(String.withCString("lo"))) return String.withCString("hs");
        if (cc.equals(String.withCString("hs"))) return String.withCString("lo");
        return String.withCString("eq");
    }

    // A select's condition that is a fused comparison: the comparison is emitted
    // here and its condition returned. 0 when the operand does not fuse, and the
    // caller materialises and tests the value as before.
    String* fusedCond(IROperand* c)
    {
        if (c == (IROperand*)0 || c.kind() != (u8)OPK_USE || c.val() == (IRValue*)0) return (String*)0;
        if (!inMap(_fusedCmps, c.val())) return (String*)0;
        IRInsn* cmp = (IRInsn*)_fusedCmps.get((Hashable*)c.val());
        if (cmp == (IRInsn*)0) return (String*)0;
        if (cmp.isOp(opFCmp)) return emitCompareF(cmp);
        return emitCompare(cmp);
    }

    // The AArch64 condition for an ordered float compare. OLT is `mi` and OLE
    // is `ls`, not `lt`/`le`: the unordered case must not compare less-than.
    static String* fcmpCond(String* p)
    {
        if (p == (String*)0) return String.withCString("eq");
        if (p.equals(String.withCString("OEQ"))) return String.withCString("eq");
        if (p.equals(String.withCString("ONE"))) return String.withCString("ne");
        if (p.equals(String.withCString("OLT"))) return String.withCString("mi");
        if (p.equals(String.withCString("OGT"))) return String.withCString("gt");
        if (p.equals(String.withCString("OLE"))) return String.withCString("ls");
        if (p.equals(String.withCString("OGE"))) return String.withCString("ge");
        return String.withCString("eq");
    }

    void emitIntToFp(IRInsn* n)
    {
        if (n.res() == (IRValue*)0 || n.ops().count() < (u32)1) { unsupported(n.op()); return; }
        // The scratch at the operand's width: a 64-bit operand in a frame slot
        // was loaded into w16, and only its low half converted (2026-10-25:
        // a u64 total of 8779000000 printed as 189065408, once a par block in
        // the loop spilled it). A home register is viewed at its width anyway.
        IROperand* src = (IROperand*)n.ops().get((u32)0);
        String* a = operandReg(src, String.withCString(width(opType(src)) >= (u32)8 ? "x16" : "w16"));
        String* d = resultReg(n.res(), fregName((u32)0, n.res().ty()));
        _out.appendFormat("    %s %s, %s\n",
                          n.isOp(opSIToFp) ? "scvtf" : "ucvtf",
                          d.cString(), a.cString());
        storeReg(d, n.res());
    }

    // Float to integer. The spec says an out-of-range conversion produces 0
    // (§3.1, and xt6502 does), whereas fcvtz* alone saturates to INT_MAX/MIN.
    // So convert to 64 bits, re-extend the low bits at the destination width,
    // and compare: equal means it fitted.
    void emitFpToInt(IRInsn* n)
    {
        if (n.res() == (IRValue*)0 || n.ops().count() < (u32)1) { unsupported(n.op()); return; }
        String* at = opType((IROperand*)n.ops().get((u32)0));
        String* src = operandReg((IROperand*)n.ops().get((u32)0), fregName((u32)0, at));
        bool sgn = n.isOp(opFpToSI);
        u32 w = width(n.res().ty());
        // UNCHECKED (C's casts): out of range is undefined, so the convert
        // writes the result's own register at its width, saturating as it
        // likes (#22: perlin's (unsigned)x was fcvtzu x16 then a copy).
        if (n.pred() != (String*)0 && n.pred().equals(String.withCString("unchecked"))) {
            String* d = resultReg(n.res(), String.withCString(w >= (u32)8 ? "x16" : "w16"));
            _out.appendFormat("    %s %s, %s\n", sgn ? "fcvtzs" : "fcvtzu", d.cString(), src.cString());
            canonicalise(d, n.res().ty());
            storeReg(d, n.res());
            return;
        }
        // An out-of-range conversion saturates to the type's end, NaN gives 0
        // (owner, 2026-12-01): fcvtz does exactly that at 32 and 64 bits;
        // an 8- or 16-bit result clamps the 32-bit one to its range.
        bool narrow = w < (u32)8 && !(n.pred() != (String*)0 && n.pred().equals(String.withCString("unchecked")));
        _out.appendFormat("    %s %s, %s\n", sgn ? "fcvtzs" : "fcvtzu", narrow ? "w16" : "x16", src.cString());
        if (narrow && w < (u32)4)
            {
            i32 hi = sgn ? (w == (u32)1 ? (i32)127 : (i32)32767) : (w == (u32)1 ? (i32)255 : (i32)65535);
            _out.appendFormat("    mov w17, #%d\n    cmp w16, w17\n    csel w16, w17, w16, %s\n", hi, sgn ? "gt" : "hi");
            if (sgn)
                _out.appendFormat("    mov w17, #%d\n    cmp w16, w17\n    csel w16, w17, w16, lt\n", w == (u32)1 ? (i32)-128 : (i32)-32768);
            }
        // A 64-bit result is stored from x16 (w16 would write only the low 32
        // bits, bug 173).
        String* outReg = (w >= (u32)8) ? String.withCString("x16")
                                       : String.withCString("w16");
        canonicalise(outReg, n.res().ty());
        storeReg(outReg, n.res());
    }

    void emitFpConvert(IRInsn* n)
    {
        if (n.res() == (IRValue*)0 || n.ops().count() < (u32)1) { unsupported(n.op()); return; }
        String* at = opType((IROperand*)n.ops().get((u32)0));
        // An f16 pattern (a U16) to or from f32/f64: the half-precision fcvt,
        // through h0/h1 (pack-native, float sizes F5a). As the reference.
        if (at != (String*)0 && IRType.is(at, tyU16)) {
            String* ha = operandReg((IROperand*)n.ops().get(0), String.withCString("w16"));
            _out.appendFormat("    fmov s0, %s\n", ha.cString());
            String* hd = resultReg(n.res(), fregName(1, n.res().ty()));
            _out.appendFormat("    fcvt %s, h0\n", hd.cString());
            storeReg(hd, n.res());
            return;
        }
        if (IRType.is(n.res().ty(), tyU16)) {
            String* hs = operandReg((IROperand*)n.ops().get(0), fregName(0, at));
            _out.appendFormat("    fcvt h1, %s\n", hs.cString());
            String* hd = resultReg(n.res(), String.withCString("w16"));
            _out.appendFormat("    fmov %s, s1\n", hd.cString());
            storeReg(hd, n.res());
            return;
        }
        String* src = operandReg((IROperand*)n.ops().get((u32)0), fregName((u32)0, at));
        String* d = resultReg(n.res(), fregName((u32)1, n.res().ty()));
        _out.appendFormat("    fcvt %s, %s\n", d.cString(), src.cString());
        storeReg(d, n.res());
    }

    // ── Aggregates ───────────────────────────────────────────────────────
    //
    // A struct value always lives in a frame slot — it is never homed — so
    // building one is a run of stores and reading a field is one load.
    void emitAggBuild(IRInsn* n)
    {
        if (n.res() == (IRValue*)0) { unsupported(n.op()); return; }
        IRLayout* l = layoutOf(n.res().ty());
        if (l == (IRLayout*)0) { unsupported(String.withCString("AggBuild:layout")); return; }
        u32 base = slotOf(n.res());
        for (u32 i = (u32)0; i < n.ops().count(); i = i + (u32)1) {
            IROperand* f = (IROperand*)n.ops().get(i);
            String* fty = f.kind() == (u8)OPK_USE && f.val() != (IRValue*)0
                        ? f.val().ty() : f.ty();
            u32 fw = fty == (String*)0 ? (u32)8 : fieldWidth(fty);
            String* reg = String.withCString("w17");
            String* st = String.withCString("str");
            if (isPtrTy(fty) || fw >= (u32)8) reg = String.withCString("x17");
            else if (fw >= (u32)4) { }
            else if (fw == (u32)2) st = String.withCString("strh");
            else st = String.withCString("strb");
            materialise(f, reg);
            u32 fo = fieldOffset(l, i);
            emitSpAddr(base, String.withCString("x16"));
            // A field past #4095 in a >4KB aggregate overflows the narrow
            // store immediates (finding #13's family) — fold it into x16.
            if (fo > (u32)4095) { emitAddImm(String.withCString("x16"), String.withCString("x16"), fo); fo = (u32)0; }
            _out.appendFormat("    %s %s, [x16, #%lu]\n", st.cString(), reg.cString(), fo);
        }
    }

    void emitAggExtract(IRInsn* n)
    {
        if (n.ops().count() < (u32)2 || n.res() == (IRValue*)0) { unsupported(n.op()); return; }
        IROperand* src = (IROperand*)n.ops().get((u32)0);
        if (src.kind() != (u8)OPK_USE || src.val() == (IRValue*)0)
            { unsupported(String.withCString("AggExtract:src")); return; }
        IRLayout* l = layoutOf(src.val().ty());
        if (l == (IRLayout*)0) { unsupported(String.withCString("AggExtract:layout")); return; }
        u32 idx = (u32)((IROperand*)n.ops().get((u32)1)).imm();
        String* rty = n.res().ty();
        u32 fw = rty == (String*)0 ? (u32)8 : fieldWidth(rty);
        bool sgn = isSignedTy(rty);
        String* reg = String.withCString("w17");
        String* ld = String.withCString("ldr");
        if (isPtrTy(rty) || fw >= (u32)8) reg = String.withCString("x17");
        else if (fw >= (u32)4) { }
        else if (fw == (u32)2) ld = String.withCString(sgn ? "ldrsh" : "ldrh");
        else ld = String.withCString(sgn ? "ldrsb" : "ldrb");
        u32 fo = fieldOffset(l, idx);
        emitSpAddr(slotOf(src.val()), String.withCString("x16"));
        // A field past #4095 in a >4KB aggregate overflows the narrow
        // load immediates (finding #13's family) — fold it into x16.
        if (fo > (u32)4095) { emitAddImm(String.withCString("x16"), String.withCString("x16"), fo); fo = (u32)0; }
        _out.appendFormat("    %s %s, [x16, #%lu]\n", ld.cString(), reg.cString(), fo);
        storeReg(reg, n.res());
    }

    // Copy `sz` bytes between the frame slot at `slot` and the address in x16,
    // in 8/4/2/1-byte chunks. A single ldr would drop every byte past the
    // first eight — a 12-byte struct came back with only its first two fields.
    void emitAggCopy(u32 sz, u32 slot, bool toFrame)
    {
        _aggFb = String.withCString("sp");
        _aggFbias = slot;
        if (slot + sz > (u32)4095) {          // past the strb/strh immediate
            emitSpAddr(slot, String.withCString("x15"));
            _aggFb = String.withCString("x15");
            _aggFbias = (u32)0;
        }
        // The tail (<8-byte chunks) of a >4KB aggregate can sit past the
        // narrow load/store immediates (strb tops out at #4095 — finding
        // #13's family); aggChunk rebases BOTH pointers once at the first
        // such chunk and _aggReb is subtracted from every later offset.
        _aggReb = (u32)0;
        u32 off = (u32)0;
        off = aggChunk(sz, off, (u32)8, String.withCString("ldr"), String.withCString("str"),
                       String.withCString("x17"), slot, toFrame);
        off = aggChunk(sz, off, (u32)4, String.withCString("ldr"), String.withCString("str"),
                       String.withCString("w17"), slot, toFrame);
        off = aggChunk(sz, off, (u32)2, String.withCString("ldrh"), String.withCString("strh"),
                       String.withCString("w17"), slot, toFrame);
        off = aggChunk(sz, off, (u32)1, String.withCString("ldrb"), String.withCString("strb"),
                       String.withCString("w17"), slot, toFrame);
    }

    u32 aggChunk(u32 sz, u32 off, u32 w, String* ld, String* st, String* reg,
                 u32 slot, bool toFrame)
    {
        while (sz - off >= w) {
            if (w < (u32)8 && _aggReb == (u32)0 && off > (u32)4095) {
                emitAddImm(String.withCString("x16"), String.withCString("x16"), off);
                emitSpAddr(slot + off, String.withCString("x15"));
                _aggFb = String.withCString("x15");
                _aggFbias = (u32)0;
                _aggReb = off;
            }
            if (toFrame) {
                _out.appendFormat("    %s %s, [x16, #%lu]\n", ld.cString(), reg.cString(),
                                  off - _aggReb);
                _out.appendFormat("    %s %s, [%s, #%lu]\n", st.cString(), reg.cString(),
                                  _aggFb.cString(), _aggFbias + off - _aggReb);
            } else {
                _out.appendFormat("    %s %s, [%s, #%lu]\n", ld.cString(), reg.cString(),
                                  _aggFb.cString(), _aggFbias + off - _aggReb);
                _out.appendFormat("    %s %s, [x16, #%lu]\n", st.cString(), reg.cString(),
                                  off - _aggReb);
            }
            off = off + w;
        }
        return off;
    }

    // A homogeneous float aggregate — up to four members of ONE float type,
    // counting through nesting. AAPCS passes and returns one in consecutive
    // v-registers rather than through memory. Zero when it is not an HFA; the
    // element kind comes back in `outIsDouble`.
    u32 aggHFA(IRLayout* l, bool* outIsDouble)
    {
        if (l == (IRLayout*)0 || l.fieldCount() == (u32)0) return (u32)0;
        if (l.isArray() && l.fieldCount() > (u32)4) return (u32)0;   // more than four leaves is never an HFA
        String* ek = (String*)0;
        u32 count = (u32)0;
        for (u32 i = (u32)0; i < l.fieldCount(); i = i + (u32)1) {
            String* ft = l.typeAt(i);
            String* leaf = (String*)0;
            u32 nleaf = (u32)0;
            if (isAggTy(ft)) {
                bool inner = false;
                nleaf = aggHFA(layoutOf(ft), &inner);
                if (nleaf == (u32)0) return (u32)0;      // a nested non-HFA
                leaf = String.withCString(inner ? "F64" : "F32");
            } else if (CgCommon.isFloatTy(ft)) {
                leaf = ft;
                nleaf = (u32)1;
            } else {
                return (u32)0;                            // a non-float leaf
            }
            if (ek == (String*)0) ek = leaf;
            else if (!ek.equals(leaf)) return (u32)0;     // mixed float and double
            count = count + nleaf;
            if (count > (u32)4) return (u32)0;
        }
        if (count == (u32)0 || count > (u32)4) return (u32)0;
        // Trailing padding would break the register mapping, so the element
        // count has to account for the whole aggregate.
        bool dbl = IRType.is(ek, tyF64);
        if (aggSize(l) != count * (dbl ? (u32)8 : (u32)4)) return (u32)0;
        *outIsDouble = dbl;
        return count;
    }

    // The number of consecutive 64-bit GP registers a non-HFA aggregate
    // argument occupies — one per 8 bytes. The caller marshal and the callee
    // spill both read this, so a <=16-byte struct rides x{n}..x{n+1} on both
    // sides.
    u32 gpRegsForAgg(String* t) { return (aggSize(layoutOf(t)) + (u32)7) / (u32)8; }

    // ── Calls ────────────────────────────────────────────────────────────
    //
    // AAPCS64: integer and pointer arguments fill x0..x7, float and double
    // arguments the INDEPENDENT v0..v7 bank, and anything past those goes in
    // the outgoing-argument area at the bottom of the frame.
    // ── Native AAPCS va_list (bug 179) ──────────────────────────────────
    // Bytes the FIXED params spilled to the incoming stack (usually 0 — a few
    // fixed args ride x0-x7 / v0-v7). Lays the fixed param types through the
    // same slot rule the caller marshalled with, so the two cannot disagree.
    u32 fixedParamStackBytes(void)
    {
        u32 nn = _fn.params().count();
        u32 user = nn;
        if (nn > (u32)0 && isMemTy(((IRValue*)_fn.params().get(nn - (u32)1)).ty()))
            user = nn - (u32)1;
        Array* types = new Array();
        for (u32 i = (u32)0; i < user; i = i + (u32)1)
            types.add((Object*)((IRValue*)_fn.params().get(i)).ty());
        offsetsForTypes(types, (u32)0, (i32)-1);
        return _lastOutStack;
    }

    // ap = the FIRST incoming variadic stack arg. Under Darwin's rule every
    // variadic arg is on the stack, above this callee's frame: at sp + frame +
    // fixed-param-stack-bytes. Store ap into the cursor slot (operand 0).
    void emitVaStart(IRInsn* n)
    {
        if (n.ops().count() < (u32)1) return;
        emitSpAddr(_frame + fixedParamStackBytes(), String.withCString("x17"));
        emitDerefAddr((IROperand*)n.ops().get((u32)0));      // x16 = &cursor
        _out.appendCString("    str x17, [x16]\n");
    }

    // Read the next AAPCS arg from the va_list and advance the cursor one 8-byte
    // slot (a struct rides its 8-rounded size, inline). cVarargPromote widened
    // narrow ints to i32 and f32 to f64, so a float result reads the double back.
    void emitVaArg(IRInsn* n)
    {
        if (n.ops().count() < (u32)1 || n.res() == (IRValue*)0) return;
        emitDerefAddr((IROperand*)n.ops().get((u32)0));      // x16 = &cursor
        _out.appendCString("    ldr x17, [x16]\n");
        String* rt = n.res().ty();
        if (isPtrTy(rt) && isAggTy(pointeeOf(rt))) {
            u32 sz  = aggSize(layoutOf(pointeeOf(rt)));
            u32 adv = (sz + (u32)7) & ~(u32)7; if (adv == (u32)0) adv = (u32)8;
            _out.appendFormat("    add x9, x17, #%lu\n    str x9, [x16]\n", adv);
            storeReg(String.withCString("x17"), n.res());
            return;
        }
        _out.appendCString("    add x9, x17, #8\n    str x9, [x16]\n");
        if (IRType.is(rt, tyF32)) {
            _out.appendCString("    ldr d0, [x17]\n    fcvt s0, d0\n    fmov w16, s0\n");
            storeReg(String.withCString("w16"), n.res());
            return;
        }
        bool x = isPtrTy(rt) || width(rt) >= (u32)8;
        String* dst = String.withCString(x ? "x16" : "w16");
        _out.appendFormat("    ldr %s, [x17]\n", dst.cString());
        canonicalise(dst, rt);
        storeReg(dst, n.res());
    }

    // A call straight to a named symbol, whatever the callee's placement. A
    // banked or cloaked callee takes the same arguments in the same places; on
    // arm64 the placement changes nothing, so a variadic one needs its tail on
    // the stack like any other.
    bool isDirectCallOp(u16 op)
    {
        return IROp.has(op, OPF_CALL_DIRECT);
    }

    // YES if this is a DIRECT call, inside a `vaforward` function, to a variadic
    // callee — a `void say(fmt,...) { fmt2(fmt,...); }` forward that re-passes
    // this function's own incoming tail (with no shared buffer, by copying it).
    bool vaForwardRelay(IRInsn* n)
    {
        // Only between C-convention variadics: an xc variadic forwards by
        // passing its pack pointer on, an ordinary argument (#1315).
        IRSymbol* own = symbolNamed(_fn.name());
        if (own == (IRSymbol*)0 || !own.vaforward() || packedSym(own)) return false;
        if (n.isOp(opVTblDispatch)) {
            IRSymbol* m = virtualCallee(n);
            return m != (IRSymbol*)0 && m.variadic() && !packedSym(m);
        }
        if (!isDirectCallOp(n.opc()) || n.ops().count() < 2) return false;
        IROperand* callee = (IROperand*)n.ops().get((u32)0);
        if (callee.kind() != (u8)OPK_SYM) return false;
        IRSymbol* cs = symbolNamed(callee.name());
        return cs != (IRSymbol*)0 && cs.variadic() && !packedSym(cs);
    }

    // An xc variadic: its tail arrives through a pack pointer, its last
    // parameter, so a call to it is an ordinary fixed-argument call (#1315).
    static bool packedSym(IRSymbol* s)
    {
        return s.variadic() && !s.cabi() && !s.attr(String.withCString("exported"));
    }

    // The method a VTblDispatch reaches through its receiver's STATIC class,
    // or 0. The IR names no callee on a virtual call, but the receiver's type
    // is a pointer to the class's layout, every method of that class takes
    // `self` of that type, and the slot indexes `<Class>$vtbl`. Every override
    // of a method has its shape, so the static class's entry answers whether
    // the call is variadic and how many arguments are fixed (bug 572: a
    // variadic method called virtually had its tail left in registers, where
    // its va_start never looks). Mirrors the original.
    // `CallConv::Va<N>` on an instruction: where its variadic tail starts,
    // the receiver counted; $FFFFFFFF when it has no such convention.
    u32 vaFromConv(IRInsn* n)
    {
        String* c = n.cc();
        if (c == (String*)0 || !c.hasPrefix(String.withCString("CallConv::Va"))) return (u32)$FFFFFFFF;
        u32 v = (u32)0;
        for (u32 i = (u32)12; i < c.byteLength(); i = i + (u32)1) {
            u8 b = c.byteAt(i);
            if (b < (u8)'0' || b > (u8)'9') break;
            v = v * (u32)10 + (u32)(b - (u8)'0');
        }
        return v;
    }

    IRSymbol* virtualCallee(IRInsn* n)
    {
        if (!n.isOp(opVTblDispatch) || n.ops().count() < 2) return (IRSymbol*)0;
        IROperand* recv = (IROperand*)n.ops().get((u32)0);
        IROperand* slot = (IROperand*)n.ops().get((u32)1);
        if (recv.kind() != (u8)OPK_USE || recv.val() == (IRValue*)0 || slot.kind() != (u8)OPK_IMMI) return (IRSymbol*)0;
        String* rt = recv.val().ty();
        if (rt == (String*)0 || !rt.hasPrefix(String.withCString("Ptr(Agg("))) return (IRSymbol*)0;
        // The vtable depends only on rt: the first instance method (in symbol
        // order) whose self is that type names it. Found once per type and
        // module; the scan per virtual call was most of a big module's compile
        // (xcc.xc, 2026-11-02). As the original.
        u32 nsyms = _m.syms().count();
        if (_vcIdx == (Map*)0 || _vcIdxM != _m || _vcIdxN != nsyms) {
            _vcIdx = Map.withCapacity((u32)64);
            _vcIdxM = _m;
            _vcIdxN = nsyms;
        }
        if (_vcNone == (String*)0) _vcNone = new String();
        Object* hit = _vcIdx.get((Hashable*)rt);
        if (hit == (Object*)0) {
            hit = (Object*)_vcNone;
            String* lead = String.withCString("(");
            lead.append(rt);
            for (u32 i = (u32)0; i < nsyms; i = i + (u32)1) {
                IRSymbol* s = (IRSymbol*)_m.syms().get(i);
                if (s.kind() != (u8)SYM_FUNCTION || s.signature() == (String*)0) continue;
                u32 d = s.name().indexOfByte((u8)'$');
                if (d == String.notFound() || d == (u32)0) continue;
                String* sig = s.signature();
                // `(Ptr(Agg(70), unbanked)` then `,` or `)`: the whole first
                // parameter, not a prefix of a longer type.
                if (!sig.hasPrefix(lead) || sig.byteLength() <= lead.byteLength()) continue;
                u8 after = sig.byteAt(lead.byteLength());
                if (after != (u8)',' && after != (u8)')') continue;
                String* vtName = s.name().substringBytes((u32)0, d);
                vtName.appendCString("$vtbl");
                IRSymbol* vt = symbolNamed(vtName);
                if (vt == (IRSymbol*)0 || vt.kind() != (u8)SYM_VTABLE) continue;
                // An INSTANCE method of the class: one its vtable lists. A static
                // method whose first parameter happens to be the same class (a
                // `Log.warning(String*)`) is not one.
                bool listed = false;
                for (u32 j = (u32)0; j < vt.slots().count() && !listed; j = j + (u32)1)
                    if (((String*)vt.slots().get(j)).equals(s.name()))
                        listed = true;
                if (!listed) continue;
                hit = (Object*)vt;
                break;
            }
            _vcIdx.set((Hashable*)rt, hit);
        }
        if (hit == (Object*)_vcNone) return (IRSymbol*)0;
        IRSymbol* vt = (IRSymbol*)hit;
        i64 k = slot.imm();
        if (k < (i64)0 || (u64)k >= (u64)vt.slots().count()) return (IRSymbol*)0;
        return symbolNamed((String*)vt.slots().get((u32)k));
    }

    void emitCall(IRInsn* n)
    {
        if (n.ops().count() < (u32)2) { unsupported(n.op()); return; }
        IROperand* callee = (IROperand*)n.ops().get((u32)0);
        if (callee.kind() != (u8)OPK_SYM) { unsupported(String.withCString("Call:indirect")); return; }
        if (!marshalArgs(n, (u32)1, n.ops().count() - (u32)2, (u32)0)) return;
        // Vararg forward relay (bug 179): copy a bounded window of this
        // function's incoming tail into the outgoing slots past the explicit
        // args. tailBase is what marshalArgs just left in _lastOutStack; read it
        // BEFORE fixedParamStackBytes recomputes _lastOutStack.
        if (vaForwardRelay(n)) {
            u32 tailBase = _lastOutStack;
            u32 inVa = _frame + fixedParamStackBytes();
            _out.appendFormat("    // vararg forward: relay 16 words #%lu -> #%lu\n", inVa, tailBase);
            for (u32 i = (u32)0; i < (u32)16; i = i + (u32)1)
                _out.appendFormat("    ldr x9, [sp, #%lu]\n    str x9, [sp, #%lu]\n",
                                  inVa + i * (u32)8, tailBase + i * (u32)8);
        }
        bool sret = emitSretSetupIfNeeded(n);
        _out.appendFormat("    bl _%s\n", callee.name().cString());
        captureResult(n, sret);
    }

    bool marshalAggArg(IRValue* v, String* aty, u32* gp, u32* fp)
    {
        IRLayout* l = layoutOf(aty);
        bool dbl = false;
        u32 hfa = aggHFA(l, &dbl);
        if (hfa > (u32)0) {
            if (*fp + hfa > (u32)8) return false;
            for (u32 k = (u32)0; k < hfa; k = k + (u32)1) {
                String* r = String.withCString(dbl ? "d" : "s");
                r.appendFormat("%lu", *fp + k);
                loadSlotOffset(v, (dbl ? (u32)8 : (u32)4) * k, r);
            }
            *fp = *fp + hfa;
            return true;
        }
        u32 nregs = gpRegsForAgg(aty);
        if (*gp + nregs > (u32)8) { unsupported(String.withCString("Call:AggArgStack")); return false; }
        for (u32 k = (u32)0; k < nregs; k = k + (u32)1) {
            String* r = String.withCString("x");
            r.appendFormat("%lu", *gp + k);
            loadSlotOffset(v, (u32)8 * k, r);
        }
        *gp = *gp + nregs;
        return true;
    }

    // An aggregate is never homed, so a word of it is always a slot read.
    void loadSlotOffset(IRValue* v, u32 off, String* reg)
    { _out.appendFormat("    ldr %s, %s\n", reg.cString(), spMemForOff(slotOf(v) + off, reg).cString()); }

    void storeSlotOffset(IRValue* v, u32 off, String* reg)
    { _out.appendFormat("    str %s, %s\n", reg.cString(), spMemForOff(slotOf(v) + off, reg).cString()); }

    // A >16-byte NON-float aggregate return is written by the callee through a
    // hidden pointer the caller passes in x8, not returned in x0:x1. An HFA
    // (NSRect, four doubles) comes back in v0..v3 even though it is larger, so
    // it does NOT use the indirect result.
    bool emitSretSetupIfNeeded(IRInsn* n)
    {
        // A C byval argument is x86-64 System V's; AAPCS64 passes a copy's
        // address, which the reader gives as a pointer. Never seen here.
        if (isDirectCallOp(n.opc())) {
            IROperand* bc = (IROperand*)n.ops().get((u32)0);
            if (bc.kind() == (u8)OPK_SYM && CgCommon.anyByval(symbolNamed(bc.name()), n.ops().count()))
                unsupported(String.withCString("a C byval argument (System V only)"));
        }
        if (n.res() == (IRValue*)0 || !isAggTy(n.res().ty())) return false;
        IRLayout* l = layoutOf(n.res().ty());
        bool dbl = false;
        if (aggHFA(l, &dbl) > (u32)0) return false;
        if (aggSize(l) <= (u32)16) return false;
        emitSpAddr(slotOf(n.res()), String.withCString("x8"));
        return true;
    }

    void captureAggResult(IRInsn* n, bool sretUsed)
    {
        IRLayout* l = layoutOf(n.res().ty());
        bool dbl = false;
        u32 hfa = aggHFA(l, &dbl);
        if (hfa > (u32)0) {
            for (u32 k = (u32)0; k < hfa; k = k + (u32)1) {
                String* r = String.withCString(dbl ? "d" : "s");
                r.appendFormat("%lu", k);
                storeSlotOffset(n.res(), (dbl ? (u32)8 : (u32)4) * k, r);
            }
            return;
        }
        if (sretUsed) return;        // the callee already filled the slot via x8
        u32 sz = aggSize(l);
        // Past #4095 straight to [sp, #off] while it encodes, as the
        // reference (whose staged form lost the second store's base).
        u32 base = slotOf(n.res());
        if (base > (u32)4095 && base + (u32)8 <= (u32)32760) {
            _out.appendFormat("    str x0, [sp, #%lu]\n", base);
            if (sz > (u32)8) _out.appendFormat("    str x1, [sp, #%lu]\n", base + (u32)8);
            return;
        }
        emitSpAddr(base, String.withCString("x16"));
        _out.appendCString("    str x0, [x16]\n");
        if (sz > (u32)8) _out.appendCString("    str x1, [x16, #8]\n");
    }

    // The type an argument operand passes as.
    static String* argType(IROperand* a)
    {
        if (a.kind() != (u8)OPK_USE || a.val() == (IRValue*)0) return (String*)0;
        return a.val().ty();
    }

    // Where each argument goes: −1 for a register, else its byte offset in the
    // outgoing-argument area. Null when an argument shape is not ported yet.
    // CallConv::Sret (a C call whose first operand is the hidden result
    // pointer, from the C/C++ reader): that operand goes in x8, outside the
    // argument registers, and the rest are laid out as if it were not there.
    static bool isSretCall(IRInsn* n)
    {
        return n.cc() != (String*)0 && n.cc().equals(String.withCString("CallConv::Sret"));
    }

    // A 16-bit float the C ABI passes travels as an F32 holding its bits
    // (the lowering's carrier), and its symbol marks it `half_<i>`. In a
    // register that is all there is to it; on the stack Darwin packs one in
    // two bytes, as clang does, where a float takes four. Plain AAPCS64 gives
    // every stack argument eight bytes, so only Darwin reads the marks, and
    // the classifier sees such an argument as `H16`. As the reference.
    bool halfAt(IRSymbol* s, u32 i)
    {
        return s != (IRSymbol*)0 && s.attr(String.withFormat("half_%u", i));
    }

    // The symbol whose marks a call's arguments take: a direct call's, under
    // Darwin's packing, without a hidden result pointer. 0 otherwise.
    IRSymbol* halfCallee(IRInsn* n, u32 first)
    {
        if (_aapcs64Abi || first != (u32)1 || !isDirectCallOp(n.opc()) || isSretCall(n)) return (IRSymbol*)0;
        IROperand* c = (IROperand*)n.ops().get((u32)0);
        return c.kind() == (u8)OPK_SYM ? symbolNamed(c.name()) : (IRSymbol*)0;
    }

    Array* argStackOffsets(IRInsn* n, u32 first, u32 argc, u32 startGP)
    {
        if (isSretCall(n) && argc > (u32)0) {
            first = first + (u32)1;
            argc = argc - (u32)1;
        }
        Array* types = new Array();
        IRSymbol* hs = halfCallee(n, first);
        for (u32 i = (u32)0; i < argc; i = i + (u32)1) {
            String* t = argType((IROperand*)n.ops().get(first + i));
            if (halfAt(hs, i)) t = String.withCString("H16");
            types.add(t == (String*)0 ? (Object*)String.withCString("") : (Object*)t);
        }
        // A direct call to a variadic C-ABI symbol puts its ENTIRE tail on
        // the stack in 8-byte slots (Darwin's AAPCS deviation) — however many
        // registers remain. The fixed count is the declared parameter list;
        // its signature carries a trailing Mem. Because every call-shaped
        // opcode reaches offsetsForTypes through HERE, the frame sizing and
        // the marshalling cannot disagree. Mirrors the original.
        i32 vfrom = (i32)-1;
        // A dispatch to a variadic method says where its tail starts in its
        // calling convention (`CallConv::Va<N>`, N counting the receiver). A
        // protocol dispatch has no static class to ask, so without it its tail
        // stayed in registers, where the callee's va_start never looks (#664).
        if (n.isOp(opVTblDispatch) || n.isOp(opProtoDispatch)) {
            u32 va = vaFromConv(n);
            if (va != (u32)$FFFFFFFF && va > (u32)0) vfrom = (i32)va - (i32)1;
        }
        if (vfrom < (i32)0 && n.isOp(opVTblDispatch) && first == 2) {
            // An xc method: its tail goes on the stack, like any xc variadic.
            // The index counts the args AFTER the receiver, so self is not one.
            IRSymbol* m = virtualCallee(n);
            if (m != (IRSymbol*)0 && m.variadic()) {
                i32 fixed = sigParamCount(m.signature()) - (i32)1;
                if (fixed >= (i32)0) vfrom = fixed;
            }
        }
        // An Invoke (a C++ call in a try) is a direct call as far as this
        // goes: printf invoked in a try still takes its tail on the stack.
        if ((isDirectCallOp(n.opc()) || n.isOp(opInvoke)) && first == 1) {
            IROperand* callee = (IROperand*)n.ops().get((u32)0);
            if (callee.kind() == (u8)OPK_SYM) {
                IRSymbol* s = symbolNamed(callee.name());
                if (s != 0 && s.variadic()) {
                    // The PRINTED signature carries no trailing Mem (unlike
                    // the original's in-memory paramTypes) — the count IS the
                    // fixed count. Every variadic call (not just a C import)
                    // places its tail on the stack under the native va_list ABI
                    // (bug 179), so an xc variadic is marked too.
                    //
                    // The ONE exception is a C-ABI import on a target whose C
                    // convention puts a variadic argument in a register — plain
                    // AAPCS64, i.e. android. It is an exception precisely
                    // because the CALLEE is not ours: bionic's printf was
                    // compiled by clang and reads its variadic arguments out of
                    // its own register save area, so handing it a stack tail
                    // would give it nothing. Our OWN variadic functions have no
                    // such callee: their va_list is this back end's (the first
                    // incoming STACK argument), so a tail left in registers is
                    // read from an address the caller never wrote — which is
                    // what printed garbage on android and nowhere else.
                    i32 fixed = sigParamCount(s.signature());
                    bool cCallee = _aapcs64Abi && s.cabi();
                    if (fixed >= (i32)0 && !cCallee) vfrom = fixed;
                }
            }
        }
        return offsetsForTypes(types, startGP, vfrom);
    }

    // Top-level parameter count of a `(A, B, Mem) -> …` signature — depth-
    // aware, so a nested `Ptr(U8, unbanked)` keeps its inner comma.
    i32 sigParamCount(String* sig)
    {
        if (sig == 0 || sig.byteLength() < (u32)2) return (i32)0;
        u32 depth = (u32)0;
        i32 count = (i32)0;
        bool any = false;
        for (u32 i = (u32)1; i < sig.byteLength(); i = i + (u32)1) {
            u8 c = sig.byteAt(i);
            if (c == (u8)'(') depth = depth + (u32)1;
            else if (c == (u8)')') {
                if (depth == (u32)0) { if (any) count = count + (i32)1; return count; }
                depth = depth - (u32)1;
            }
            else if (c == (u8)',' && depth == (u32)0) count = count + (i32)1;
            else if (c != (u8)' ') any = true;
        }
        return count;
    }

    // The same classifier the CALLEE spills with, so a stack-passed argument
    // lands where the caller wrote it.
    Array* offsetsForTypes(Array* types, u32 startGP)
    {
        return offsetsForTypes(types, startGP, (i32)-1);
    }

    Array* offsetsForTypes(Array* types, u32 startGP, i32 vfrom)
    {
        Array* offs = new Array();
        u32 gp = startGP;
        u32 fp = (u32)0;
        u32 stk = (u32)0;
        for (u32 i = (u32)0; i < types.count(); i = i + (u32)1) {
            if (vfrom >= (i32)0 && (i32)i >= vfrom) {
                stk = (stk + (u32)7) & ~(u32)7;            // 8-byte slots
                offs.add((Object*)Number.with((i32)stk));
                stk = stk + (u32)8;
                continue;
            }
            String* t = (String*)types.get(i);
            if (t.byteLength() == (u32)0) t = (String*)0;
            if (isAggTy(t)) {
                bool dbl = false;
                u32 hfa = aggHFA(layoutOf(t), &dbl);
                bool fits = false;
                if (hfa > (u32)0) { fits = (fp + hfa <= (u32)8); if (fits) fp = fp + hfa; }
                else { u32 nr = gpRegsForAgg(t); fits = (gp + nr <= (u32)8); if (fits) gp = gp + nr; }
                if (fits) { offs.add((Object*)Number.with(-1)); continue; }
                // Overflow: once an aggregate does not fit the remaining
                // registers it is passed ENTIRELY on the stack (AAPCS C.13),
                // 8-aligned at its natural size, and the register bank is then
                // closed so no later arg backfills the gap (bug 20/21).
                if (hfa > (u32)0) fp = (u32)8; else gp = (u32)8;
                u32 asz = (aggSize(layoutOf(t)) + (u32)7) & ~(u32)7;
                stk = (stk + (u32)7) & ~(u32)7;
                offs.add((Object*)Number.with((i32)stk));
                stk = stk + asz;
                continue;
            }
            bool half = t != (String*)0 && t.equals(String.withCString("H16"));
            if (half || CgCommon.isFloatTy(t)) {
                if (fp < (u32)8) { fp = fp + (u32)1; offs.add((Object*)Number.with(-1)); continue; }
                u32 sz = half ? 2 : IRType.is(t, tyF64) ? 8 : 4;
                if (_aapcs64Abi) sz = (u32)8;
                stk = (stk + sz - (u32)1) & ~(sz - (u32)1);
                offs.add((Object*)Number.with((i32)stk));
                stk = stk + sz;
                continue;
            }
            if (gp < (u32)8) { gp = gp + (u32)1; offs.add((Object*)Number.with(-1)); continue; }
            u32 sz = fieldWidth(t);
            if (sz == (u32)0) sz = (u32)4;
            // Darwin packs an overflow argument to its natural size; AAPCS64
            // rounds every one up to 8 and aligns it to 8. Both the caller's
            // marshalling and the callee's parameter reads come through here,
            // so they cannot disagree about which rule is in force.
            if (_aapcs64Abi) sz = (u32)8;
            stk = (stk + sz - (u32)1) & ~(sz - (u32)1);
            offs.add((Object*)Number.with((i32)stk));
            stk = stk + sz;
        }
        _lastOutStack = (stk + (u32)15) & ~(u32)15;
        return offs;
    }

    u32 _lastOutStack;

    // The outgoing-argument bytes one instruction needs. Every call-shaped
    // opcode has to be counted here AND marshalled the same way, or the frame
    // is sized for one convention and written with another.
    u32 outStackBytesFor(IRInsn* n)
    {
        u32 first = (u32)0;
        u32 argc = (u32)0;
        u32 startGP = (u32)0;
        u16 op = n.opc();
        if (op == opInvoke) {
            if (n.ops().count() < (u32)4) return (u32)0;
            first = (u32)1; argc = n.ops().count() - (u32)4;
        } else
        if (op == opCall || op == opCallBanked
         || op == opCallCloaked || op == opCallIndirect) {
            if (n.ops().count() < (u32)2) return (u32)0;
            first = (u32)1; argc = n.ops().count() - (u32)2;
        } else if (op == opVTblDispatch) {
            if (n.ops().count() < (u32)3) return (u32)0;
            first = (u32)2; argc = n.ops().count() - (u32)3; startGP = (u32)1;  // receiver in x0
        } else if (op == opProtoDispatch) {
            if (n.ops().count() < (u32)4) return (u32)0;
            first = (u32)3; argc = n.ops().count() - (u32)4; startGP = (u32)1;  // receiver in x0
        } else {
            return (u32)0;
        }
        _lastOutStack = (u32)0;
        Array* ignored = argStackOffsets(n, first, argc, startGP);
        u32 base = ignored == (Array*)0 ? (u32)0 : _lastOutStack;
        // A forwarding call re-passes 128 bytes of the incoming tail into the
        // outgoing slots past the explicit args, so the frame must reserve them.
        if (vaForwardRelay(n)) base = base + (u32)16 * (u32)8;
        return base;
    }


    // ── Asm-text peepholes ───────────────────────────────────────────────
    //
    // These run over the generated text rather than the IR, because what they
    // clean up only exists once registers have been chosen: spill round trips,
    // staging moves into scratch, and the block walker's unconditional
    // "branch to the next block".

    static Array* linesOf(String* text) { return text.splitOnByte((u8)'\n'); }

    static String* joinLines(Array* lines)
    {
        String* o = String.withCString("");
        for (u32 i = (u32)0; i < lines.count(); i = i + (u32)1) {
            if (i > (u32)0) o.appendCString("\n");
            o.append((String*)lines.get(i));
        }
        return o;
    }

    // ── Inline asm is the user's ─────────────────────────────────────────
    //
    // emitAsm brackets an asm body with `// inline asm` and `// end inline
    // asm`. The rewriting peepholes never see the body (#306): hideAsm takes
    // each body out into `bodies`, leaving the two markers side by side, and
    // restoreAsm puts them back. Every peephole treats a comment line as a
    // barrier, so the pair drops what each knows about registers, slots and
    // flags; peepholeSpills keeps every store in a function with a body
    // (#305). The slot passes after the chain (expandStagedSlots,
    // elideLeafFrame, tbzInRange) see the restored text.
    static Array* hideAsm(Array* lines, Array* bodies)
    {
        Array* out = new Array();
        Array* body = (Array*)0;
        for (u32 i = (u32)0; i < lines.count(); i = i + (u32)1) {
            String* ln = (String*)lines.get(i);
            String* t = ln.trimmed();
            if (body != (Array*)0) {
                if (!t.equals(String.withCString("// end inline asm"))) { body.add((Object*)ln); continue; }
                bodies.add((Object*)body);
                body = (Array*)0;
            } else if (t.equals(String.withCString("// inline asm")))
                body = new Array();
            out.add((Object*)ln);
        }
        if (body != (Array*)0) bodies.add((Object*)body);    // unterminated: to the end
        return out;
    }

    // The peepholed lines with each body back after its opening marker; the
    // text as emitted (`orig`) when a marker went missing on the way.
    static Array* restoreAsm(Array* lines, Array* bodies, String* orig)
    {
        Array* out = new Array();
        u32 k = (u32)0;
        for (u32 i = (u32)0; i < lines.count(); i = i + (u32)1) {
            String* ln = (String*)lines.get(i);
            out.add((Object*)ln);
            if (ln.trimmed().equals(String.withCString("// inline asm"))) {
                if (k >= bodies.count()) return linesOf(orig);
                out.addAll((Array*)bodies.get(k));
                k = k + (u32)1;
            }
        }
        if (k != bodies.count()) return linesOf(orig);
        return out;
    }

    // The base register a writeback address writes: `[xN, #i]!` (pre-index)
    // and `[xN], #i` / `[xN], xM` (post-index). 0 for any other line.
    static String* writebackBase(String* line)
    {
        String* t = line.trimmed();
        u32 lb = t.indexOfByte((u8)'[');
        if (lb == (u32)$FFFF_FFFF) return (String*)0;
        u32 rb = t.indexOfByte((u8)']');
        if (rb == (u32)$FFFF_FFFF || rb < lb) return (String*)0;
        String* after = t.substringFromByte(rb + (u32)1).trimmed();
        if (!after.hasPrefix(String.withCString("!")) && !after.hasPrefix(String.withCString(",")))
            return (String*)0;
        String* inner = t.substringBytes(lb + (u32)1, rb - lb - (u32)1);
        u32 c = inner.indexOfByte((u8)',');
        return (c == (u32)$FFFF_FFFF ? inner : inner.substringBytes((u32)0, c)).trimmed();
    }

    // Parse `<mnem> <reg>, [sp, #<off>]` (or a bare `[sp]`). The offset comes
    // back as its TEXT, which is all the comparisons need. Returns false when
    // the line is not a frame access.
    // `<mnem> <reg>, [sp, #<off>]` (or a bare `[sp]`) as [mnem, reg, off], or
    // null for anything else. Returned in an array, not through String**
    // out-parameters: an object stored through a pointer into an
    // address-taken local is never released, and this ran on every line the
    // spill peepholes read (some four million leaked strings).
    static Array* parseSp(String* line)
    {
        String* t = line.trimmed();
        u32 sp = t.byteIndexOf(String.withCString(", [sp"));
        if (sp == (u32)$FFFF_FFFF) return (Array*)0;
        String* head = t.substringBytes((u32)0, sp);
        u32 spc = head.indexOfByte((u8)' ');
        if (spc == (u32)$FFFF_FFFF) return (Array*)0;
        String* tail = t.substringFromByte(sp);
        // A write-back form, `[sp, #-16]!` or `[sp], #16`, is a push or a
        // pop, never a frame slot: scored as one, a push nothing reloads by
        // its offset was deleted as a dead store (#636 3b's retain stub).
        if (tail.hasSuffix(String.withCString("!")) || tail.byteIndexOf(String.withCString("], #")) != (u32)$FFFF_FFFF)
            return (Array*)0;
        u32 hash = tail.indexOfByte((u8)'#');
        String* off = (String*)0;
        if (hash == (u32)$FFFF_FFFF) {
            if (!tail.hasSuffix(String.withCString("[sp]"))) return (Array*)0;
            off = String.withCString("0");
        } else {
            u32 close = tail.indexOfByte((u8)']');
            if (close == (u32)$FFFF_FFFF || close < hash) return (Array*)0;
            off = tail.substringBytes(hash + (u32)1, close - hash - (u32)1).trimmed();
        }
        Array* parts = new Array();
        parts.add((Object*)head.substringBytes((u32)0, spc));
        parts.add((Object*)head.substringFromByte(spc + (u32)1).trimmed());
        parts.add((Object*)off);
        return parts;
    }

    // A store into a slot nothing ever loads is dead, and a store immediately
    // followed by a load of the same slot is a register move. The dead-store
    // half is only safe in a CLEAN function: one that never materialises a
    // frame address, because spill memory can then be re-read through a base
    // pointer as [xR, #K], which a literal [sp, #N] scan cannot see.
    // Leading decimal digits of a string, as a number. The peepholes carry slot
    // offsets around as TEXT (parseSp returns the digits), so the one place
    // that has to compare them numerically converts here.
    static u32 parseDecimal(String* s)
    {
        u8* p = s.cString();
        u32 v = (u32)0;
        u32 i = (u32)0;
        while (p[i] >= (u8)'0' && p[i] <= (u8)'9') {
            v = v * (u32)10 + (u32)(p[i] - (u8)'0');
            i = i + (u32)1;
        }
        return v;
    }

    // `ldr/str <w>, [sp, #off]` encodes an offset up to 16380 (32760 for x/d).
    // spMemForOff emits every slot access sp-relative so the peepholes can see
    // it; anything still out of range is staged here, AFTER they have run, so a
    // forwarded or dropped access never pays for the address materialisation.
    Array* expandStagedSlots(Array* lines)
    {
        Array* out = new Array();
        // Two exclusions, and neither can be a running on/off flag: block
        // bodies are laid out in declaration order, so a loop body often sits
        // AFTER the block holding the epilogue, and a flag cleared there would
        // switch the base off for the hottest code in the function.
        //   - anything emitted BEFORE the setup line has no x28 yet, so that
        //     bound is positional;
        //   - the callee-save area is off limits wherever it appears, since
        //     those stores run before the setup and the epilogue's reloads
        //     overwrite x28 partway through.
        u32 setupIdx = (u32)$FFFF_FFFF;
        for (u32 q = (u32)0; q < lines.count(); q = q + (u32)1) {
            if (((String*)lines.get(q)).trimmed().hasPrefix(String.withCString("add x28, sp, #"))) {
                setupIdx = q;
                q = lines.count();
            }
        }
        u32 saveLo = _saveAreaOffset;
        u32 saveHi = _saveAreaOffset + (u32)8 * _savedRegs.count();
        for (u32 i = (u32)0; i < lines.count(); i = i + (u32)1) {
            String* ln = (String*)lines.get(i);
            String* m = (String*)0; String* r = (String*)0; String* o = (String*)0;
            Array* spa = parseSp(ln);
            if (spa != (Array*)0) { m = (String*)spa.get((u32)0); r = (String*)spa.get((u32)1); o = (String*)spa.get((u32)2); }
            if (spa != (Array*)0
             && (m.equals(String.withCString("ldr")) || m.equals(String.withCString("str")))) {
                u32 off = parseDecimal(o);
                u32 max = (r.hasPrefix(String.withCString("w"))
                        || r.hasPrefix(String.withCString("s"))) ? (u32)16380 : (u32)32760;
                if (off > max) {
                    // One instruction through the frame base when it reaches.
                    bool baseLive = (setupIdx != (u32)$FFFF_FFFF && i > setupIdx);
                    bool inSave = (saveHi > saveLo && off >= saveLo && off < saveHi);
                    if (baseLive && _frameBase != (u32)0 && !inSave
                     && off >= _frameBase && (off - _frameBase) <= max
                     && !r.equals(String.withCString("x28"))) {
                        String* fb = String.withCString("    ");
                        fb.append(m);
                        fb.appendCString(" ");
                        fb.append(r);
                        fb.appendFormat(", [x28, #%lu]", off - _frameBase);
                        out.add((Object*)fb);
                        continue;
                    }
                    String* stage = (r.equals(String.withCString("x9"))
                                  || r.equals(String.withCString("w9")))
                                  ? String.withCString("x16") : String.withCString("x9");
                    String* w = String.withCString("w");
                    w.append(stage.substringFromByte((u32)1));
                    if ((off & (u32)$FFF) == (u32)0 && (off >> (u32)12) <= (u32)4095) {
                        String* a = String.withCString("    add ");
                        a.append(stage);
                        a.appendFormat(", sp, #%lu, lsl #12", off >> (u32)12);
                        out.add((Object*)a);
                    } else {
                        String* mv = String.withCString("    mov ");
                        mv.append(w);
                        mv.appendFormat(", #%lu", off & (u32)$FFFF);
                        out.add((Object*)mv);
                        if (off > (u32)$FFFF) {
                            String* mk = String.withCString("    movk ");
                            mk.append(w);
                            mk.appendFormat(", #%lu, lsl #16", off >> (u32)16);
                            out.add((Object*)mk);
                        }
                        String* ad = String.withCString("    add ");
                        ad.append(stage);
                        ad.appendCString(", sp, ");
                        ad.append(stage);
                        out.add((Object*)ad);
                    }
                    String* acc = String.withCString("    ");
                    acc.append(m);
                    acc.appendCString(" ");
                    acc.append(r);
                    acc.appendCString(", [");
                    acc.append(stage);
                    acc.appendCString("]");
                    out.add((Object*)acc);
                    continue;
                }
            }
            out.add((Object*)ln);
        }
        return out;
    }

    // Same physical register, whatever view names it: writing `w16` zeroes the
    // top half of `x16`, so a fact recorded about one view must die with the
    // other. Comparing NAMES rather than numbers let a stale x16 survive a w16
    // write, and the next full-width reload was then wrongly dropped.
    static bool sameArm64Reg(String* a, String* b)
    {
        if (a.equals(b)) return true;
        if (a.byteLength() < (u32)2 || b.byteLength() < (u32)2) return false;
        u8 ca = a.cString()[(u32)0];
        u8 cb = b.cString()[(u32)0];
        // Two views alias when they name the same physical register: w/x in the
        // general file, and b/h/s/d/q/v in the VECTOR file — writing `s8`
        // zeroes the rest of `d8` exactly as `w16` zeroes the top of `x16`.
        // Knowing only about w/x let a `d8` fact survive an `s8` write, and the
        // next reload was wrongly dropped: auto_cloak's Math.pow tests failed.
        bool gpA = (ca == (u8)'w' || ca == (u8)'x');
        bool gpB = (cb == (u8)'w' || cb == (u8)'x');
        bool fpA = (ca == (u8)'b' || ca == (u8)'h' || ca == (u8)'s'
                 || ca == (u8)'d' || ca == (u8)'q' || ca == (u8)'v');
        bool fpB = (cb == (u8)'b' || cb == (u8)'h' || cb == (u8)'s'
                 || cb == (u8)'d' || cb == (u8)'q' || cb == (u8)'v');
        if (!((gpA && gpB) || (fpA && fpB))) return false;
        // A vector instruction names its register with an arrangement or a
        // lane (`v31.4s`, `v31.s[1]`): that is still register 31. Comparing the
        // whole text let a `str q31` fact survive `dup v31.4s, w20`, and the
        // next `ldr q31` from that slot was dropped, so a spilled vector read
        // whatever v31 last held (#601).
        return Arm64.regNumText(a).equals(Arm64.regNumText(b));
    }

    // A register's number as written, without its view letter and without an
    // arrangement or lane suffix.
    static String* regNumText(String* r)
    {
        u32 e = (u32)1;
        while (e < r.byteLength() && r.byteAt(e) != (u8)'.' && r.byteAt(e) != (u8)'[')
            e = e + (u32)1;
        return r.substringBytes((u32)1, e - (u32)1);
    }

    static bool isBranchy(String* m)
    {
        if (m.hasPrefix(String.withCString("b."))) return true;
        return m.equals(String.withCString("b"))    || m.equals(String.withCString("bl"))
            || m.equals(String.withCString("br"))   || m.equals(String.withCString("blr"))
            || m.equals(String.withCString("ret"))  || m.equals(String.withCString("cbz"))
            || m.equals(String.withCString("cbnz")) || m.equals(String.withCString("tbz"))
            || m.equals(String.withCString("tbnz"));
    }

    // The spill peephole forwards a STORE to the load that follows it. It does
    // not notice a slot being LOADED twice into the same register with nothing
    // changing in between, which is what an index or a loop-invariant base
    // looks like when it is slot-homed and read once per use.
    //
    // Within one basic block a reload is redundant when the slot has not been
    // stored to, the destination register has not been written, and no call has
    // intervened. Conservative on every count: a label, branch, call, pair op
    // (ldp/stp writes TWO registers and only the first is named), or a store
    // through any base other than sp — which could land anywhere in the frame,
    // as `c[i] = …` does — drops everything known.
    // A compare the flags already hold: `cmp w2, #0` again, after only
    // instructions that leave the flags and both its registers alone (the
    // fcsels of one condition, each re-testing it: #22, perlin's grad).
    static bool flagsNeutral(String* m)
    {
        return m.equals(String.withCString("fcsel")) || m.equals(String.withCString("csel")) || m.equals(String.withCString("csinc")) || m.equals(String.withCString("csinv")) || m.equals(String.withCString("csneg")) || m.equals(String.withCString("cset")) || m.equals(String.withCString("csetm")) || m.equals(String.withCString("fadd")) || m.equals(String.withCString("fsub")) || m.equals(String.withCString("fmul")) || m.equals(String.withCString("fdiv")) || m.equals(String.withCString("fmadd")) || m.equals(String.withCString("fmsub")) || m.equals(String.withCString("fnmadd")) || m.equals(String.withCString("fnmsub")) || m.equals(String.withCString("fnmul")) || m.equals(String.withCString("fneg")) || m.equals(String.withCString("fabs")) || m.equals(String.withCString("fmov")) || m.equals(String.withCString("mov")) || m.equals(String.withCString("movz")) || m.equals(String.withCString("movk")) || m.equals(String.withCString("and")) || m.equals(String.withCString("orr")) || m.equals(String.withCString("eor")) || m.equals(String.withCString("add")) || m.equals(String.withCString("sub")) || m.equals(String.withCString("lsl")) || m.equals(String.withCString("lsr")) || m.equals(String.withCString("asr")) || m.equals(String.withCString("mul")) || m.equals(String.withCString("madd")) || m.equals(String.withCString("msub")) || m.equals(String.withCString("ldr")) || m.equals(String.withCString("ldrb")) || m.equals(String.withCString("ldrh")) || m.equals(String.withCString("ldrsw")) || m.equals(String.withCString("str")) || m.equals(String.withCString("strb")) || m.equals(String.withCString("strh")) || m.equals(String.withCString("ucvtf")) || m.equals(String.withCString("scvtf")) || m.equals(String.withCString("fcvtzu")) || m.equals(String.withCString("fcvtzs")) || m.equals(String.withCString("fcvt")) || m.equals(String.withCString("sxtw")) || m.equals(String.withCString("uxtw")) || m.equals(String.withCString("ubfx")) || m.equals(String.withCString("sbfx"))
            || m.equals(String.withCString("tbz")) || m.equals(String.withCString("tbnz"));
    }
    // The text as lines, passed from pass to pass without joining and
    // re-splitting between them (#333).
    String* peepholeRedundantCmp(String* text)
    {
        return joinLines(peepholeRedundantCmpLines(linesOf(text)));
    }

    Array* peepholeRedundantCmpLines(Array* text)
    {
        Array* lines = text;
        Array* out = new Array();
        String* last = (String*)0;      // the compare the flags hold, trimmed
        String* ra = (String*)0;
        String* rb = (String*)0;
        for (u32 i = (u32)0; i < lines.count(); i = i + (u32)1) {
            String* ln = (String*)lines.get(i);
            String* t = ln.trimmed();
            if (t.isEmpty() || t.hasSuffix(String.withCString(":")) || t.hasPrefix(String.withCString("."))
                || t.hasPrefix(String.withCString("//"))) {
                last = (String*)0;
                out.add((Object*)ln);
                continue;
            }
            Array* jo = parseAsmLine(ln);
            String* jm = takeMnem(jo);
            if (jo == (Array*)0 || jm == (String*)0) {
                last = (String*)0;
                out.add((Object*)ln);
                continue;
            }
            if (jm.equals(String.withCString("cmp")) && jo.count() == (u32)2) {
                if (last != (String*)0 && last.equals(t))
                    continue;                       // the flags hold it already
                last = t;
                ra = (String*)jo.get((u32)0);
                rb = (String*)jo.get((u32)1);
                out.add((Object*)ln);
                continue;
            }
            if (last != (String*)0) {
                if (!flagsNeutral(jm))
                    last = (String*)0;
                else if (jo.count() >= (u32)1 && mnemWritesReg0(jm)) {
                    String* w = (String*)jo.get((u32)0);
                    if (sameArm64Reg(w, ra) || sameArm64Reg(w, rb))
                        last = (String*)0;
                }
                // A writeback address writes its base too (#306).
                String* wb = writebackBase(ln);
                if (last != (String*)0 && wb != (String*)0 && (sameArm64Reg(wb, ra) || sameArm64Reg(wb, rb)))
                    last = (String*)0;
            }
            out.add((Object*)ln);
        }
        return out;
    }

    // `and D, S, #c` then `cmp D, #0` is `ands D, S, #c`, and a later
    // `cmp D, #0` while D holds goes too, when every flag reader up to the
    // next flag write reads Z alone (eq/ne): ands clears C where cmp #0 sets
    // it (#22: perlin's grad tests three bits of a hash, each per fcsel).
    static bool eqNe(String* c)
    {
        return c.equals(String.withCString("eq")) || c.equals(String.withCString("ne"));
    }
    static bool condSelect(String* m)
    {
        return m.equals(String.withCString("fcsel")) || m.equals(String.withCString("csel"))
            || m.equals(String.withCString("csinc")) || m.equals(String.withCString("csinv"))
            || m.equals(String.withCString("csneg")) || m.equals(String.withCString("cset"))
            || m.equals(String.withCString("csetm")) || m.equals(String.withCString("cinc"))
            || m.equals(String.withCString("cneg"));
    }
    static bool flagsWriter(String* m)
    {
        return m.equals(String.withCString("cmn")) || m.equals(String.withCString("tst"))
            || m.equals(String.withCString("adds")) || m.equals(String.withCString("subs"))
            || m.equals(String.withCString("ands")) || m.equals(String.withCString("bics"))
            || m.equals(String.withCString("negs")) || m.equals(String.withCString("fcmp"))
            || m.equals(String.withCString("fcmpe")) || m.equals(String.withCString("ccmp"))
            || m.equals(String.withCString("ccmn")) || m.equals(String.withCString("fccmp"))
            || m.equals(String.withCString("bl")) || m.equals(String.withCString("blr"))
            || m.equals(String.withCString("b")) || m.equals(String.withCString("ret"))
            || m.equals(String.withCString("br"));
    }
    static bool isAsmBarrier(String* t)
    {
        return t.isEmpty() || t.hasSuffix(String.withCString(":")) || t.hasPrefix(String.withCString("."))
            || t.hasPrefix(String.withCString("//"));
    }
    // The text as lines, passed from pass to pass without joining and
    // re-splitting between them (#333).
    String* peepholeAndsFold(String* text)
    {
        return joinLines(peepholeAndsFoldLines(linesOf(text)));
    }

    Array* peepholeAndsFoldLines(Array* text)
    {
        Array* lines = text;
        Array* skip = new Array();
        for (u32 i = (u32)0; i < lines.count(); i = i + (u32)1)
            skip.add((Object*)Number.withU32((u32)0));
        Array* out = new Array();
        for (u32 i = (u32)0; i < lines.count(); i = i + (u32)1) {
            String* ln = (String*)lines.get(i);
            if (((Number*)skip.get(i)).asU32() != (u32)0)
                continue;
            Array* jo = parseAsmLine(ln);
            String* jm = takeMnem(jo);
            bool done = false;
            if (jm != (String*)0 && jm.equals(String.withCString("and")) && jo.count() == (u32)3
                && ((String*)jo.get((u32)2)).hasPrefix(String.withCString("#")) && i + (u32)1 < lines.count()) {
                String* D = (String*)jo.get((u32)0);
                Array* co = parseAsmLine((String*)lines.get(i + (u32)1));
                String* cm = takeMnem(co);
                if (cm != (String*)0 && cm.equals(String.withCString("cmp")) && co.count() == (u32)2
                    && ((String*)co.get((u32)0)).equals(D) && ((String*)co.get((u32)1)).equals(String.withCString("#0"))) {
                    Array* drop = new Array();
                    bool ok = true;
                    bool dHeld = true;
                    for (u32 j = i + (u32)2; j < lines.count(); j = j + (u32)1) {
                        String* l2 = (String*)lines.get(j);
                        if (isAsmBarrier(l2.trimmed()))
                            break;
                        Array* o2 = parseAsmLine(l2);
                        String* m2 = takeMnem(o2);
                        if (o2 == (Array*)0 || m2 == (String*)0) { ok = false; break; }
                        if (m2.equals(String.withCString("cmp"))) {
                            if (dHeld && o2.count() == (u32)2 && ((String*)o2.get((u32)0)).equals(D)
                                && ((String*)o2.get((u32)1)).equals(String.withCString("#0"))) {
                                drop.add((Object*)Number.withU32(j));
                                continue;
                            }
                            break;
                        }
                        if (m2.hasPrefix(String.withCString("b."))) {
                            if (!eqNe(m2.substringFromByte((u32)2))) { ok = false; break; }
                            continue;
                        }
                        if (condSelect(m2)) {
                            if (o2.count() < (u32)1 || !eqNe((String*)o2.get(o2.count() - (u32)1))) { ok = false; break; }
                            if (sameArm64Reg((String*)o2.get((u32)0), D))
                                dHeld = false;
                            continue;
                        }
                        if (flagsWriter(m2))
                            break;
                        if (!flagsNeutral(m2)) { ok = false; break; }
                        if (o2.count() >= (u32)1 && mnemWritesReg0(m2) && sameArm64Reg((String*)o2.get((u32)0), D))
                            dHeld = false;
                    }
                    if (ok) {
                        // The mnemonic is the first word: keep the indent before it.
                        u32 at = (u32)0;
                        while (at < ln.byteLength() && (ln.byteAt(at) == (u8)' ' || ln.byteAt(at) == (u8)'\t'))
                            at = at + (u32)1;
                        String* nl = new String();
                        nl.append(ln.substringBytes((u32)0, at));
                        nl.appendCString("ands ");
                        nl.append(ln.substringFromByte(at + (u32)4));
                        out.add((Object*)nl);
                        skip.set(i + (u32)1, (Object*)Number.withU32((u32)1));
                        for (u32 k = (u32)0; k < drop.count(); k = k + (u32)1)
                            skip.set(((Number*)drop.get(k)).asU32(), (Object*)Number.withU32((u32)1));
                        done = true;
                    }
                }
            }
            if (!done)
                out.add((Object*)ln);
        }
        return out;
    }

    // ── usra: a shifted term folded into its accumulator (#25) ─────────
    //
    // A vector reduction `acc + ((x >> k1) + (y >> k2))` is emitted as two
    // shifts, an add of the two and an add into acc; NEON's usra/ssra shift
    // and accumulate in one. Integer lanes wrap, so the order of the adds is
    // free: each shift becomes an accumulate into acc where it stands, and the
    // two adds go, when acc is not touched in between, each shifted value is
    // read only by the first add, and the shifted values and their sum are
    // dead after (int_muldiv on a Pi 5 core: 4 instructions of 13 become 2).
    // The SIMD register a NEON/FP operand names (v22.4s, q22, d22, s22), or -1.
    static i32 simdRegNum(String* op)
    {
        String* t = op.trimmed();
        if (t.byteLength() < (u32)2)
            return (i32)-1;
        u8 c = t.byteAt((u32)0);
        if (c != (u8)'v' && c != (u8)'q' && c != (u8)'d' && c != (u8)'s' && c != (u8)'h' && c != (u8)'b')
            return (i32)-1;
        i32 n = (i32)0;
        u32 i = (u32)1;
        while (i < t.byteLength() && t.byteAt(i) >= (u8)'0' && t.byteAt(i) <= (u8)'9') {
            n = n * (i32)10 + (i32)(t.byteAt(i) - (u8)'0');
            i = i + (u32)1;
        }
        if (i == (u32)1)
            return (i32)-1;
        if (i < t.byteLength() && t.byteAt(i) != (u8)'.' && t.byteAt(i) != (u8)'[')
            return (i32)-1;
        return n;
    }
    // Instructions whose first operand is read as well as written.
    static bool accumulates(String* m)
    {
        return m.equals(String.withCString("usra")) || m.equals(String.withCString("ssra"))
            || m.equals(String.withCString("mla")) || m.equals(String.withCString("mls"))
            || m.equals(String.withCString("fmla")) || m.equals(String.withCString("fmls"))
            || m.equals(String.withCString("bsl")) || m.equals(String.withCString("bit"))
            || m.equals(String.withCString("bif")) || m.equals(String.withCString("ins"))
            || m.equals(String.withCString("sli")) || m.equals(String.withCString("sri"))
            || m.equals(String.withCString("umlal")) || m.equals(String.withCString("umlal2"))
            || m.equals(String.withCString("smlal")) || m.equals(String.withCString("smlal2"));
    }
    // 1: the line reads SIMD register r; 2: it writes r without reading it; 0: neither.
    static u32 simdUse(Array* ops, String* m, i32 r)
    {
        if (ops == (Array*)0)
            return (u32)1;
        bool w0 = mnemWritesReg0(m) && !accumulates(m) && ops.count() >= (u32)1
                  && ((String*)ops.get((u32)0)).indexOfByte((u8)'[') == (u32)$FFFF_FFFF;
        for (u32 k = (u32)0; k < ops.count(); k = k + (u32)1) {
            if (k == (u32)0 && w0)
                continue;
            if (simdRegNum((String*)ops.get(k)) == r)
                return (u32)1;
        }
        if (w0 && simdRegNum((String*)ops.get((u32)0)) == r)
            return (u32)2;
        return (u32)0;
    }
    // r is dead after line j: written before any read, within the block.
    static bool simdDeadAfter(Array* lines, u32 j, i32 r)
    {
        for (u32 k = j + (u32)1; k < lines.count(); k = k + (u32)1) {
            String* l = (String*)lines.get(k);
            if (isAsmBarrier(l.trimmed()))
                return false;
            Array* o = parseAsmLine(l);
            String* m = takeMnem(o);
            if (m == (String*)0 || isBranchy(m))
                return false;
            u32 u = simdUse(o, m, r);
            if (u == (u32)1)
                return false;
            if (u == (u32)2)
                return true;
        }
        return false;
    }
    // The text as lines, passed from pass to pass without joining and
    // re-splitting between them (#333).
    String* peepholeUsra(String* text)
    {
        return joinLines(peepholeUsraLines(linesOf(text)));
    }

    Array* peepholeUsraLines(Array* text)
    {
        Array* lines = text;
        for (u32 i = (u32)0; i + (u32)1 < lines.count(); i = i + (u32)1) {
            Array* o3 = parseAsmLine((String*)lines.get(i));
            String* m3 = takeMnem(o3);
            Array* o4 = parseAsmLine((String*)lines.get(i + (u32)1));
            String* m4 = takeMnem(o4);
            if (m3 == (String*)0 || m4 == (String*)0 || !m3.equals(String.withCString("add")) || !m4.equals(String.withCString("add"))
                || o3.count() != (u32)3 || o4.count() != (u32)3)
                continue;
            String* arr = (String*)o3.get((u32)0);
            u32 dot = arr.indexOfByte((u8)'.');
            if (!arr.hasPrefix(String.withCString("v")) || dot == (u32)$FFFF_FFFF)
                continue;
            String* lanes = arr.substringFromByte(dot);
            i32 rc = simdRegNum((String*)o3.get((u32)0));
            i32 rp = simdRegNum((String*)o3.get((u32)1));
            i32 rq = simdRegNum((String*)o3.get((u32)2));
            i32 rd = simdRegNum((String*)o4.get((u32)0));
            i32 r41 = simdRegNum((String*)o4.get((u32)1));
            i32 r42 = simdRegNum((String*)o4.get((u32)2));
            if (rc < (i32)0 || rp < (i32)0 || rq < (i32)0 || rd < (i32)0 || rp == rq)
                continue;
            if (!((r41 == rd && r42 == rc) || (r42 == rd && r41 == rc)) || rd == rc || rd == rp || rd == rq)
                continue;
            if (!((String*)o4.get((u32)0)).hasSuffix(lanes))
                continue;
            // The two shifts, found walking back within the block.
            i32 at[2];
            at[0] = (i32)-1;
            at[1] = (i32)-1;
            i32 want[2];
            want[0] = rp;
            want[1] = rq;
            bool ok = true;
            for (u32 s = (u32)0; s < (u32)2 && ok; s = s + (u32)1) {
                for (i32 k = (i32)i - (i32)1; k >= (i32)0; k = k - (i32)1) {
                    String* l = (String*)lines.get((u32)k);
                    if (isAsmBarrier(l.trimmed())) { ok = false; break; }
                    Array* o = parseAsmLine(l);
                    String* m = takeMnem(o);
                    if (m == (String*)0 || isBranchy(m)) { ok = false; break; }
                    u32 u = simdUse(o, m, want[s]);
                    if (u == (u32)2) {
                        if ((m.equals(String.withCString("ushr")) || m.equals(String.withCString("sshr"))) && o.count() == (u32)3
                            && ((String*)o.get((u32)0)).hasSuffix(lanes) && ((String*)o.get((u32)1)).hasSuffix(lanes))
                            at[s] = k;
                        else
                            ok = false;
                        break;
                    }
                    if (u == (u32)1) { ok = false; break; }    // read before the add
                }
                if (at[s] < (i32)0)
                    ok = false;
            }
            if (!ok)
                continue;
            i32 first = at[0] < at[1] ? at[0] : at[1];
            // acc untouched from the first shift to the adds; a shift's source
            // is read where the shift stands, so nothing else moves.
            for (u32 k = (u32)first + (u32)1; k < i && ok; k = k + (u32)1) {
                if ((i32)k == at[0] || (i32)k == at[1])
                    continue;
                Array* o = parseAsmLine((String*)lines.get(k));
                String* m = takeMnem(o);
                if (m == (String*)0 || simdUse(o, m, rd) != (u32)0)
                    ok = false;
            }
            if (!ok || !simdDeadAfter(lines, i + (u32)1, rc) || !simdDeadAfter(lines, i + (u32)1, rp)
                || !simdDeadAfter(lines, i + (u32)1, rq))
                continue;
            String* dn = (String*)o4.get((u32)0);
            for (u32 s = (u32)0; s < (u32)2; s = s + (u32)1) {
                String* l = (String*)lines.get((u32)at[s]);
                Array* o = parseAsmLine(l);
                String* m = takeMnem(o);
                String* nl = String.withFormat("    %s %s, %s, %s", m.equals(String.withCString("ushr")) ? "usra" : "ssra",
                                               dn.cString(), ((String*)o.get((u32)1)).cString(), ((String*)o.get((u32)2)).cString());
                lines.set((u32)at[s], (Object*)nl);
            }
            lines.removeAt(i + (u32)1);
            lines.removeAt(i);
            i = (u32)first;
        }
        return lines;
    }

    // The text as lines, passed from pass to pass without joining and
    // re-splitting between them (#333).
    String* peepholeRedundantReloads(String* text)
    {
        return joinLines(peepholeRedundantReloadsLines(linesOf(text)));
    }

    Array* peepholeRedundantReloadsLines(Array* text)
    {
        Array* lines = text;
        Array* out = new Array();
        Array* hOff = new Array();      // slot offset, as text
        Array* hReg = new Array();      // the register believed to hold it
        for (u32 i = (u32)0; i < lines.count(); i = i + (u32)1) {
            String* ln = (String*)lines.get(i);
            String* t = ln.trimmed();
            bool barrier = t.isEmpty() || t.hasSuffix(String.withCString(":"))
                        || t.hasPrefix(String.withCString(".")) || t.hasPrefix(String.withCString("//"));
            String* jm = (String*)0;
            Array* jo = (Array*)0;
            if (!barrier) {
                jo = parseAsmLine(ln);
                jm = takeMnem(jo);
                if (jo == (Array*)0 || jm == (String*)0) barrier = true;
                else if (isBranchy(jm)) barrier = true;
                else if (jm.equals(String.withCString("ldp")) || jm.equals(String.withCString("stp")))
                    barrier = true;
            }
            if (barrier) {
                hOff.removeAll();
                hReg.removeAll();
                out.add((Object*)ln);
                continue;
            }
            String* m = (String*)0; String* r = (String*)0; String* o = (String*)0;
            Array* spa = parseSp(ln);
            if (spa != (Array*)0) { m = (String*)spa.get((u32)0); r = (String*)spa.get((u32)1); o = (String*)spa.get((u32)2); }
            if (spa != (Array*)0) {
                if (m.equals(String.withCString("ldr"))) {
                    bool have = false;
                    for (u32 k = (u32)0; k < hOff.count(); k = k + (u32)1)
                        if (((String*)hOff.get(k)).equals(o)
                         && ((String*)hReg.get(k)).equals(r)) have = true;
                    if (have) continue;                    // already there — drop
                    u32 k = (u32)0;                        // this load redefines r
                    while (k < hReg.count()) {
                        if (sameArm64Reg((String*)hReg.get(k), r)) {
                            hOff.removeAt(k); hReg.removeAt(k);
                        } else k = k + (u32)1;
                    }
                    // One register per slot, replacing any earlier claim on it.
                    // The original keeps this map in a dictionary keyed by
                    // offset, so recording a slot REPLACES what it held; a list
                    // that appends remembers several registers for one slot and
                    // then eliminates a reload the original keeps. Both are
                    // sound — each fact dies with its register — but the two
                    // compilers have to emit the same text.
                    k = (u32)0;
                    while (k < hOff.count()) {
                        if (((String*)hOff.get(k)).equals(o)) { hOff.removeAt(k); hReg.removeAt(k); }
                        else k = k + (u32)1;
                    }
                    hOff.add((Object*)o); hReg.add((Object*)r);
                    out.add((Object*)ln);
                    continue;
                }
                if (m.equals(String.withCString("str"))) {
                    u32 k = (u32)0;
                    while (k < hOff.count()) {
                        if (((String*)hOff.get(k)).equals(o)) { hOff.removeAt(k); hReg.removeAt(k); }
                        else k = k + (u32)1;
                    }
                    hOff.add((Object*)o); hReg.add((Object*)r);
                    out.add((Object*)ln);
                    continue;
                }
                hOff.removeAll(); hReg.removeAll();
                out.add((Object*)ln);
                continue;
            }
            if (jm.hasPrefix(String.withCString("st"))) {
                hOff.removeAll(); hReg.removeAll();        // could land anywhere
                out.add((Object*)ln);
                continue;
            }
            if (jo.count() >= (u32)1 && mnemWritesReg0(jm)) {
                String* w = (String*)jo.get((u32)0);
                u32 k = (u32)0;
                while (k < hReg.count()) {
                    if (sameArm64Reg((String*)hReg.get(k), w)) { hOff.removeAt(k); hReg.removeAt(k); }
                    else k = k + (u32)1;
                }
            }
            // A writeback address writes its base too (#306).
            String* wb = writebackBase(ln);
            if (wb != (String*)0) {
                u32 k = (u32)0;
                while (k < hReg.count()) {
                    if (sameArm64Reg((String*)hReg.get(k), wb)) { hOff.removeAt(k); hReg.removeAt(k); }
                    else k = k + (u32)1;
                }
            }
            out.add((Object*)ln);
        }
        return out;
    }

    // The text as lines, passed from pass to pass without joining and
    // re-splitting between them (#333).
    String* peepholeSpills(String* text)
    {
        return joinLines(peepholeSpillsLines(linesOf(text)));
    }

    Array* peepholeSpillsLines(Array* text)
    {
        Array* lines = text;
        bool clean = true;               // no non-frame stp/ldp
        bool spAddrTaken = false;        // some frame address escaped
        Map* loads = new Map();          // slot offset text -> load count
        for (u32 i = (u32)0; i < lines.count(); i = i + (u32)1) {
            String* t = ((String*)lines.get(i)).trimmed();
            // A stack-address materialisation `add/sub Rd, sp, …` with Rd not
            // sp, or a non-frame stp/ldp, makes spill memory aliasable. The
            // frame adjust `add sp, sp, #N` is not a base pointer, so it must
            // NOT disqualify the function.
            if ((t.hasPrefix(String.withCString("add ")) || t.hasPrefix(String.withCString("sub ")))
             && !t.hasPrefix(String.withCString("add sp,")) && !t.hasPrefix(String.withCString("sub sp,"))
             && t.byteIndexOf(String.withCString(", sp,")) != (u32)$FFFF_FFFF)
                spAddrTaken = true;      // only the aliasable RANGE is at risk
            if ((t.hasPrefix(String.withCString("stp ")) || t.hasPrefix(String.withCString("ldp ")))
             && t.byteIndexOf(String.withCString("x29, x30")) == (u32)$FFFF_FFFF)
                clean = false;
            // An inline-asm body may read any slot in its own spelling
            // (`ldr x9,[ sp, #16 ]`), which the load count does not see: a
            // store it reads was deleted as never loaded (#305).
            if (t.equals(String.withCString("// inline asm")))
                clean = false;
            String* m = (String*)0; String* r = (String*)0; String* o = (String*)0;
            Array* spa = parseSp((String*)lines.get(i));
            if (spa != (Array*)0) { m = (String*)spa.get((u32)0); r = (String*)spa.get((u32)1); o = (String*)spa.get((u32)2); }
            if (spa != (Array*)0
             && m.hasPrefix(String.withCString("ldr"))) {
                Object* c = loads.get((Hashable*)o);
                loads.set((Hashable*)o,
                          (Object*)Number.with((i32)((c == (Object*)0 ? (u32)0 : ((Number*)c).asU32()) + (u32)1)));
            }
        }
        Array* out = new Array();
        u32 i = (u32)0;
        while (i < lines.count()) {
            String* ln = (String*)lines.get(i);
            String* sm = (String*)0; String* sr = (String*)0; String* so = (String*)0;
            Array* ssa = parseSp(ln);
            if (ssa != (Array*)0) { sm = (String*)ssa.get((u32)0); sr = (String*)ssa.get((u32)1); so = (String*)ssa.get((u32)2); }
            if (ssa != (Array*)0 && sm.equals(String.withCString("str"))) {
                u32 nloads = countIn(loads, so);
                // Outgoing arguments live at [sp, #0 .. maxOutStack) and are
                // read by the CALLEE, so no `ldr` HERE ever names them. Scoring
                // them "stored, never loaded" deletes the arguments to every
                // stack-passing call.
                u32 soff = parseDecimal(so);
                bool isArg = soff < _maxOutStack;
                bool reachable = spAddrTaken && soff >= _aliasLo && soff < _aliasHi;
                if (clean && !isArg && !reachable && nloads == (u32)0) { i = i + (u32)1; continue; }
                String* lm = (String*)0; String* lr = (String*)0; String* lo = (String*)0;
                Array* lsa = i + (u32)1 < lines.count() ? parseSp((String*)lines.get(i + (u32)1)) : (Array*)0;
                if (lsa != (Array*)0) { lm = (String*)lsa.get((u32)0); lr = (String*)lsa.get((u32)1); lo = (String*)lsa.get((u32)2); }
                if (lsa != (Array*)0
                 && lm.equals(String.withCString("ldr")) && lo.equals(so)
                 && regClass(lr) == regClass(sr)) {
                    bool dropStore = clean && !isArg && !reachable && nloads == (u32)1;
                    if (!dropStore) out.add((Object*)ln);
                    if (!lr.equals(sr)) {
                        u8 cls = regClass(lr);
                        String* mv = String.withCString("    ");
                        mv.appendCString(cls == (u8)'d' || cls == (u8)'s' ? "fmov " : "mov ");
                        mv.append(lr); mv.appendCString(", "); mv.append(sr);
                        out.add((Object*)mv);
                    }
                    i = i + (u32)2;
                    continue;
                }
            }
            out.add((Object*)ln);
            i = i + (u32)1;
        }
        return out;
    }

    static u32 countIn(Map* m, String* k)
    {
        Object* c = m.get((Hashable*)k);
        return c == (Object*)0 ? (u32)0 : ((Number*)c).asU32();
    }

    // The first letter of a register name — its class. A str/ldr pair of the
    // same class moves losslessly through mov/fmov.
    static u8 regClass(String* r) { return r.byteLength() == (u32)0 ? (u8)0 : r.byteAt((u32)0); }

    // Split a trimmed line into its comma-separated operands, with the
    // MNEMONIC appended last (takeMnem removes it). Null for a label,
    // directive, comment or blank.
    //
    // The mnemonic used to come back through a `String**` out-parameter, and
    // an object stored through a pointer into an address-taken local is never
    // released: every assembly line the peepholes read leaked its mnemonic,
    // some 70 million strings and most of the 16 GB this compiler took to
    // compile itself. An array releases what it holds.
    // parseAsmLine's answers for the function the text passes are working on
    // (#333): the seven passes re-parsed every line, each of them. A line is
    // parsed once; each caller gets its own copy, since takeMnem edits it.
    // Live only while one function's passes run (see assembly), so nothing
    // outlives the text it describes.
    static Map* _parseMemo;
    static Array* _parseNone;   // the memo's mark for a line that does not parse
    static Array* parseAsmLine(String* line)
    {
        if (_parseMemo != (Map*)0)
            {
            Object* hit = _parseMemo.get((Hashable*)line);
            if (hit != (Object*)0)
                return (Array*)hit == _parseNone ? (Array*)0 : ((Array*)hit).copy();
            Array* r = parseAsmLineNow(line);
            _parseMemo.set((Hashable*)String.withString(line), (Object*)(r == (Array*)0 ? _parseNone : r.copy()));
            return r;
            }
        return parseAsmLineNow(line);
    }

    static Array* parseAsmLineNow(String* line)
    {
        String* t = line.trimmed();
        if (t.byteLength() == (u32)0 || t.hasSuffix(String.withCString(":"))
         || t.hasPrefix(String.withCString(".")) || t.hasPrefix(String.withCString("//")))
            return (Array*)0;
        u32 sp = t.indexOfByte((u8)' ');
        Array* ops = new Array();
        if (sp == (u32)$FFFF_FFFF) { ops.add((Object*)t); return ops; }   // a bare `ret`
        Array* raw = t.substringFromByte(sp + (u32)1).splitOnByte((u8)',');
        for (u32 i = (u32)0; i < raw.count(); i = i + (u32)1)
            ops.add((Object*)((String*)raw.get(i)).trimmed());
        ops.add((Object*)t.substringBytes((u32)0, sp));
        return ops;
    }

    // The mnemonic parseAsmLine appended, removed from the operands; null for
    // a null line.
    static String* takeMnem(Array* ops)
    {
        if (ops == (Array*)0 || ops.count() == (u32)0)
            return (String*)0;
        String* m = (String*)ops.get(ops.count() - (u32)1);
        ops.removeAt(ops.count() - (u32)1);
        return m;
    }

    // Mnemonics whose FIRST operand is not a written register — stores,
    // compares, branches, returns. A value's liveness has to keep walking past
    // them rather than treating operand 0 as a kill.
    // As a set built once (#333): it built two strings and searched one on
    // every call.
    static Map* _noReg0;
    static bool mnemWritesReg0(String* m)
    {
        if (_noReg0 == (Map*)0)
            {
            _noReg0 = new Map();
            Array* ws = String.withCString("str strb strh stp stur cmp cmn fcmp tst b bl br blr ret cbz cbnz tbz tbnz").splitOnByte((u8)' ');
            for (u32 i = (u32)0; i < ws.count(); i = i + (u32)1)
                _noReg0.set((Hashable*)ws.get(i), ws.get(i));
            }
        return m == (String*)0 || _noReg0.get((Hashable*)m) == (Object*)0;
    }

    static bool isBranchMnem(String* m)
    {
        string list = "b bl br blr ret cbz cbnz tbz tbnz";
        String* hay = String.withCString(" ");
        hay.appendCString(list);
        hay.appendCString(" ");
        String* needle = String.withCString(" ");
        needle.append(m);
        needle.appendCString(" ");
        return hay.byteIndexOf(needle) != (u32)$FFFF_FFFF;
    }

    // Whether `reg` appears as a whole token in the line — including inside a
    // [base, #off] memory operand. Whole-token, so w1 does not match w16.
    static bool mentionsReg(String* line, String* reg)
    {
        u32 r = line.byteIndexOf(reg);
        while (r != (u32)$FFFF_FFFF) {
            u32 e = r + reg.byteLength();
            u8 before = r > (u32)0 ? line.byteAt(r - (u32)1) : (u8)' ';
            u8 after = e < line.byteLength() ? line.byteAt(e) : (u8)' ';
            bool alnumB = (before >= (u8)'0' && before <= (u8)'9')
                       || (before >= (u8)'a' && before <= (u8)'z');
            bool alnumA = (after >= (u8)'0' && after <= (u8)'9')
                       || (after >= (u8)'a' && after <= (u8)'z');
            if (!alnumB && !alnumA) return true;
            r = line.byteIndexOf(reg, e);
        }
        return false;
    }

    // Only these throwaway scratch registers are safe as a propagated move's
    // destination: they are never homed and never carry a value across a block
    // boundary.
    static bool isScratchDst(String* reg)
    {
        if (reg.byteLength() < (u32)2) return false;
        u8 c = reg.byteAt((u32)0);
        String* num = reg.substringFromByte((u32)1);
        if (c == (u8)'s' || c == (u8)'d')
            return num.equals(String.withCString("0")) || num.equals(String.withCString("1"))
                || num.equals(String.withCString("2")) || num.equals(String.withCString("16"));
        if (c == (u8)'w' || c == (u8)'x')
            return num.equals(String.withCString("9")) || num.equals(String.withCString("16"))
                || num.equals(String.withCString("17"));
        return false;
    }

    // A `mov scratch, src` whose ONLY consumer is the very next instruction
    // vanishes: rewrite that consumer to read src directly. Only when the
    // scratch is dead afterwards — it is overwritten there, or nothing reads it
    // again before a rewrite or a branch.
    //
    // reach[k]: the furthest line candidate k read, for the candidates already
    // tried in this pass (#333; x86-64's bug 621). A rewrite at line i removes
    // line i and changes line i + 1, so a candidate that never read as far as
    // i fails again exactly as before: the scan resumes at the first one that
    // did, instead of at line 0. Same rewrites, in the same order.
    u32 _cpFar;
    // The text as lines, passed from pass to pass without joining and
    // re-splitting between them (#333).
    String* peepholeCopyProp(String* text)
    {
        return joinLines(peepholeCopyPropLines(linesOf(text)));
    }

    Array* peepholeCopyPropLines(Array* text)
    {
        Array* lines = text;
        Array* reach = new Array();
        u32 start = (u32)0;
        bool again = true;
        while (again) {
            again = false;
            for (u32 i = start; i + (u32)1 < lines.count() && !again; i = i + (u32)1) {
                while (reach.count() <= i) reach.add((Object*)Number.withU32((u32)0));
                reach.set(i, (Object*)Number.withU32(i));
                String* mm = (String*)0;
                Array* mo = parseAsmLine((String*)lines.get(i));
                mm = takeMnem(mo);
                if (mo == (Array*)0 || mo.count() != (u32)2) continue;
                if (!mm.equals(String.withCString("fmov")) && !mm.equals(String.withCString("mov")))
                    continue;
                String* dst = (String*)mo.get((u32)0);
                String* src = (String*)mo.get((u32)1);
                if (dst.equals(src) || !isScratchDst(dst)) continue;
                // The source must be a plain register — not an immediate, not a
                // shifted or extended form.
                if (src.hasPrefix(String.withCString("#"))
                 || src.indexOfByte((u8)' ') != (u32)$FFFF_FFFF) continue;

                String* cm = (String*)0;
                reach.set(i, (Object*)Number.withU32(i + (u32)1));
                Array* co = parseAsmLine((String*)lines.get(i + (u32)1));
                cm = takeMnem(co);
                if (co == (Array*)0 || co.count() == (u32)0) continue;
                // An FP register source (`s27`/`d5`/`v3` — NOT `sp`) may only be
                // propagated into a reg-reg move, and that move must then be an
                // `fmov`: substituting it into a GP `mov` leaves the invalid
                // `mov w0, s27`, and into any GP arithmetic op an unassemblable
                // operand (bug 203 follow-up). GP↔GP propagation is unchanged.
                bool srcFP = src.byteLength() > (u32)1
                    && (src.hasPrefix(String.withCString("s")) || src.hasPrefix(String.withCString("d"))
                        || src.hasPrefix(String.withCString("v")))
                    && src.byteAt((u32)1) >= (u8)'0' && src.byteAt((u32)1) <= (u8)'9';
                if (srcFP && !((cm.equals(String.withCString("mov")) || cm.equals(String.withCString("fmov")))
                               && co.count() == (u32)2))
                    continue;
                String* outMnem = srcFP ? String.withCString("fmov") : cm;
                // Substitute in the consumer's SOURCE operands only; operand 0
                // is its write target.
                bool used = false;
                Array* no = new Array();
                for (u32 k = (u32)0; k < co.count(); k = k + (u32)1) {
                    String* o = (String*)co.get(k);
                    if (k > (u32)0 && o.equals(dst)) { no.add((Object*)src); used = true; }
                    else no.add((Object*)o);
                }
                // A memory operand names its base inside brackets, so an
                // exact match never fires for `mov x16, x12; ldr w17, [x16]` —
                // the copy survived in front of essentially every load in a hot
                // loop. Rewrite the base of the simple forms `[dst]` and
                // `[dst, #imm]` too, restricted to the LAST operand and to
                // lines with no writeback (`!`), so a pre/post-indexed form —
                // which WRITES its base — is left alone.
                if (!used && !srcFP && src.hasPrefix(String.withCString("x"))
                    && !((String*)lines.get(i + (u32)1)).contains(String.withCString("!"))
                    && no.count() >= (u32)2)
                    {
                    u32 last = no.count() - (u32)1;
                    String* opnd = (String*)no.get(last);
                    String* plain = String.withCString("[");
                    plain.append(dst);
                    plain.appendCString("]");
                    String* pre = String.withCString("[");
                    pre.append(dst);
                    pre.appendCString(", #");
                    if (opnd.equals(plain))
                        {
                        String* rep = String.withCString("[");
                        rep.append(src);
                        rep.appendCString("]");
                        no.set(last, (Object*)rep);
                        used = true;
                        }
                    else if (opnd.hasPrefix(pre) && opnd.hasSuffix(String.withCString("]")))
                        {
                        String* rep = String.withCString("[");
                        rep.append(src);
                        rep.appendCString(", #");
                        rep.append(opnd.substringBytes(pre.byteLength(),
                                                       opnd.byteLength() - pre.byteLength()));
                        no.set(last, (Object*)rep);
                        used = true;
                        }
                    }
                if (!used) continue;
                _cpFar = i + (u32)1;
                bool dead = scratchDeadAfter(lines, i, dst, cm, co);
                reach.set(i, (Object*)Number.withU32(_cpFar));
                if (!dead) continue;
                // Rebuild the consumer, keeping its indentation, and drop the
                // move.
                String* cons = (String*)lines.get(i + (u32)1);
                String* rebuilt = cons.substringBytes((u32)0, cons.byteIndexOf(cm));
                rebuilt.append(outMnem);
                for (u32 k = (u32)0; k < no.count(); k = k + (u32)1) {
                    rebuilt.appendCString(k == (u32)0 ? " " : ", ");
                    rebuilt.append((String*)no.get(k));
                }
                lines.set(i + (u32)1, (Object*)rebuilt);
                lines.removeAt(i);
                u32 from = (u32)0;
                while (((Number*)reach.get(from)).asU32() < i) from = from + (u32)1;
                while (reach.count() > from) reach.removeAt(reach.count() - (u32)1);
                start = from;
                again = true;
            }
        }
        return lines;
    }

    // Sets _cpFar to the furthest line it read.
    bool scratchDeadAfter(Array* lines, u32 i, String* dst, String* cm, Array* co)
    {
        if (mnemWritesReg0(cm) && ((String*)co.get((u32)0)).equals(dst)) return true;
        return scratchDeadFrom(lines, i + (u32)2, dst, (u32)0);
    }

    // A conditional branch (`b.<c>`, cbz, cbnz, tbz, tbnz).
    static bool isCondBranchMnem(String* m)
    {
        return m.hasPrefix(String.withCString("b.")) || m.equals(String.withCString("cbz"))
            || m.equals(String.withCString("cbnz")) || m.equals(String.withCString("tbz"))
            || m.equals(String.withCString("tbnz"));
    }

    // The line `name:` in `lines`, or $FFFFFFFF.
    static u32 labelLine(Array* lines, String* name)
    {
        String* want = String.withString(name);
        want.appendCString(":");
        for (u32 k = (u32)0; k < lines.count(); k = k + (u32)1)
            if (((String*)lines.get(k)).trimmed().equals(want))
                return k;
        return (u32)$FFFFFFFF;
    }

    // Whether `dst` is dead from line `j` on. A conditional branch does not
    // end its life (#1350): it is live if the branch reads it, or if either
    // path reads it before writing it, the fall-through scanned on and the
    // taken path from its label (a few branches deep). An unconditional
    // transfer, a label or a directive ends the scan dead, as before.
    bool scratchDeadFrom(Array* lines, u32 start, String* dst, u32 depth)
    {
        for (u32 j = start; j < lines.count(); j = j + (u32)1) {
            if (j > _cpFar) _cpFar = j;
            String* line = (String*)lines.get(j);
            String* t = line.trimmed();
            if (t.byteLength() == (u32)0) continue;
            if (t.hasSuffix(String.withCString(":"))) return true;   // block edge: dead out
            String* jm = (String*)0;
            Array* jo = parseAsmLine(line);
            jm = takeMnem(jo);
            // A comment or directive ends the scan the same way a label does:
            // it cannot read a register, so the scratch is dead out. (Returning
            // "still live" here instead cost every collapse that happened to
            // have an inline-asm banner downstream.)
            if (jo == (Array*)0) return true;
            if (isCondBranchMnem(jm)) {
                if (mentionsEitherWidth(line, dst)) return false;
                if (depth < (u32)4 && jo.count() > (u32)0) {
                    u32 at = labelLine(lines, ((String*)jo.get(jo.count() - (u32)1)).trimmed());
                    if (at != (u32)$FFFFFFFF && !scratchDeadFrom(lines, at + (u32)1, dst, depth + (u32)1))
                        return false;
                }
                continue;
            }
            if (!mnemWritesReg0(jm)) {
                if (isBranchMnem(jm)) return true;                   // dead out
                if (mentionsEitherWidth(line, dst)) return false;
                continue;
            }
            if (mentionsEitherWidth(line, dst)) {
                // A pure overwrite kills it; a read keeps it live. Writing
                // either width replaces the whole register, except for the
                // instructions that keep part of their destination.
                for (u32 k = (u32)1; k < jo.count(); k = k + (u32)1)
                    if (mentionsEitherWidth((String*)jo.get(k), dst)) return false;
                if (jm.equals(String.withCString("movk")) || jm.equals(String.withCString("bfi"))
                    || jm.equals(String.withCString("bfxil")) || jm.equals(String.withCString("bfm")))
                    return false;
                return mentionsEitherWidth((String*)jo.get((u32)0), dst);
            }
        }
        return true;
    }

    // `reg` (x16 or w16 and so on) or the other width of the same register.
    static bool mentionsEitherWidth(String* line, String* reg)
    {
        if (mentionsReg(line, reg)) return true;
        if (reg.byteLength() < (u32)2) return false;
        u8 c = reg.byteAt((u32)0);
        if (c != (u8)'x' && c != (u8)'w') return false;
        String* other = String.withCString(c == (u8)'x' ? "w" : "x");
        other.append(reg.substringBytes((u32)1, reg.byteLength() - (u32)1));
        return mentionsReg(line, other);
    }

    // The block walker always emits a conditional branch as `b.<c> LT` then
    // `b LF`, never relying on layout fall-through. When the block laid out
    // next is one of the two targets, one branch is redundant: falling through
    // to LF drops the `b LF`, and falling through to LT inverts the condition
    // instead — which turns a loop's TAKEN forward branch into a not-taken one.
    //
    // Safe by construction: the two branch lines have to be ADJACENT to match,
    // so no edge phi-copy sits between them (which an inversion would break).
    // A LEAF that never touches its frame needs no frame. Every function opens
    // with `stp x29, x30, [sp, #-N]!; mov x29, sp`, which for a method such as
    // `return v + k` is four instructions of overhead around two of work, paid
    // on every call. Decided on the FINAL text, after every peephole, because
    // only then is it known that no slot access survived: the function is
    // frameless when nothing but the prologue and its matching
    // `ldp x29, x30, [sp], #N` epilogues names sp, x29, x30 or the frame base
    // x28, and nothing calls (a call needs x30 saved). A checked build keeps
    // every frame: its trap reporter walks the x29 chain.
    static bool tokByte(u8 c)
    {
        return (c >= (u8)'a' && c <= (u8)'z') || (c >= (u8)'A' && c <= (u8)'Z')
            || (c >= (u8)'0' && c <= (u8)'9') || c == (u8)'_' || c == (u8)'$' || c == (u8)'.';
    }

    static bool namesFrameReg(String* t)
    {
        u32 n = t.byteLength();
        u32 i = (u32)0;
        while (i < n) {
            if (!tokByte(t.byteAt(i))) { i = i + (u32)1; continue; }
            u32 j = i;
            while (j < n && tokByte(t.byteAt(j))) j = j + (u32)1;
            String* w = t.substringBytes(i, j - i);
            if (w.equals(String.withCString("sp")) || w.equals(String.withCString("wsp"))
             || w.equals(String.withCString("x29")) || w.equals(String.withCString("w29"))
             || w.equals(String.withCString("fp")) || w.equals(String.withCString("x30"))
             || w.equals(String.withCString("w30")) || w.equals(String.withCString("lr"))
             || w.equals(String.withCString("x28")) || w.equals(String.withCString("w28")))
                return true;
            i = j;
        }
        return false;
    }

    static bool isCallMnemonic(String* m)
    {
        return m.equals(String.withCString("bl")) || m.equals(String.withCString("blr"))
            || m.equals(String.withCString("blraa")) || m.equals(String.withCString("blraaz"))
            || m.equals(String.withCString("blrab")) || m.equals(String.withCString("blrabz"))
            || m.equals(String.withCString("svc")) || m.equals(String.withCString("hvc"))
            || m.equals(String.withCString("smc"));
    }

    Array* elideLeafFrame(Array* lines)
    {
        if (_msFns != (Array*)0) return lines;
        String* pre = String.withCString("stp x29, x30, [sp, #-");
        i32 pro = (i32)-1;
        String* size = (String*)0;
        for (u32 i = (u32)0; i < lines.count(); i = i + (u32)1) {
            String* t = ((String*)lines.get(i)).trimmed();
            if (t.hasPrefix(pre) && t.hasSuffix(String.withCString("]!"))) {
                pro = (i32)i;
                size = t.substringBytes(pre.byteLength(), t.byteLength() - pre.byteLength() - (u32)2);
                break;
            }
        }
        if (pro < (i32)0 || (u32)pro + (u32)1 >= lines.count()) return lines;
        if (!((String*)lines.get((u32)pro + (u32)1)).trimmed().equals(String.withCString("mov x29, sp")))
            return lines;
        String* epi = String.withCString("ldp x29, x30, [sp], #");
        epi.append(size);
        Array* kept = new Array();
        for (u32 i = (u32)0; i < lines.count(); i = i + (u32)1) {
            if (i == (u32)pro || i == (u32)pro + (u32)1) continue;
            String* ln = (String*)lines.get(i);
            String* t = ln.trimmed();
            if (t.equals(epi)) continue;
            u32 sp = t.indexOfByte((u8)' ');
            u32 tb = t.indexOfByte((u8)'\t');
            if (tb < sp) sp = tb;
            String* mnem = sp == (u32)$FFFF_FFFF ? t : t.substringBytes((u32)0, sp);
            if (isCallMnemonic(mnem)) return lines;
            if (namesFrameReg(t)) return lines;
            kept.add((Object*)ln);
        }
        return kept;
    }

    // After a rewrite the scan steps back two real lines rather than starting
    // over: a pattern reads at most three consecutive real lines, so only one
    // starting at most two real lines before the rewrite can see a change, and
    // every earlier line was already found to match nothing. The rewrites are
    // the ones a scan from the top would make, in the same order, without the
    // rescan per rewrite that made a function of thousands of lines quadratic
    // (issue #18).
    static u32 rescanFrom(Array* lines, u32 i)
    {
        u32 back = (u32)0;
        u32 at = i;
        while (at > (u32)0 && back < (u32)2) {
            at = at - (u32)1;
            if (((String*)lines.get(at)).trimmed().byteLength() > (u32)0)
                back = back + (u32)1;
        }
        return at;
    }

    // The text as lines, passed from pass to pass without joining and
    // re-splitting between them (#333).
    String* peepholeFallthrough(String* text)
    {
        return joinLines(peepholeFallthroughLines(linesOf(text)));
    }

    Array* peepholeFallthroughLines(Array* text)
    {
        Array* lines = text;
        u32 i = (u32)0;
        while (i < lines.count()) {
            if (fallthroughAt(lines, i))
                i = rescanFrom(lines, i);
            else
                i = i + (u32)1;
        }
        return lines;
    }

    // One fallthrough rewrite of the branch at line i, if it has one: true
    // when the lines changed.
    static bool fallthroughAt(Array* lines, u32 i)
    {
        String* t = ((String*)lines.get(i)).trimmed();
        // A lone `b L` immediately before `L:` falls through.
        if (t.hasPrefix(String.withCString("b "))) {
            String* tgt = t.substringFromByte((u32)2).trimmed();
            i32 j = nextRealLine(lines, i);
            if (j >= (i32)0) {
                String* lbl = labelOf((String*)lines.get((u32)j));
                if (lbl != (String*)0 && lbl.equals(tgt)) {
                    lines.removeAt(i);
                    return true;
                }
            }
            return false;
        }
        bool isDot = t.hasPrefix(String.withCString("b."));
        bool isTb = t.hasPrefix(String.withCString("tbz "))
                 || t.hasPrefix(String.withCString("tbnz "));
        bool isCb = isTb || t.hasPrefix(String.withCString("cbz "))
                 || t.hasPrefix(String.withCString("cbnz "));
        if (!isDot && !isCb) return false;
        i32 j = nextRealLine(lines, i);
        if (j < (i32)0) return false;
        String* jt = ((String*)lines.get((u32)j)).trimmed();
        if (!jt.hasPrefix(String.withCString("b "))) return false;   // need the pair
        String* lf = jt.substringFromByte((u32)2).trimmed();
        i32 k = nextRealLine(lines, (u32)j);
        if (k < (i32)0) return false;
        String* nextLbl = labelOf((String*)lines.get((u32)k));
        if (nextLbl == (String*)0) return false;
        u32 sp = t.indexOfByte((u8)' ');
        if (sp == (u32)$FFFF_FFFF) return false;
        String* mnem = t.substringBytes((u32)0, sp);
        String* reg = (String*)0;
        String* lt = (String*)0;
        if (isDot) {
            lt = t.substringFromByte(sp + (u32)1).trimmed();
        } else {
            Array* ops = t.substringFromByte(sp + (u32)1).splitOnByte((u8)',');
            if (ops.count() != (isTb ? (u32)3 : (u32)2)) return false;
            // tbz/tbnz: the register and the bit, which stay as they are.
            reg = ((String*)ops.get((u32)0)).trimmed();
            if (isTb) { reg.appendCString(", "); reg.append(((String*)ops.get((u32)1)).trimmed()); }
            lt = ((String*)ops.get(ops.count() - (u32)1)).trimmed();
        }
        if (nextLbl.equals(lf)) {
            lines.removeAt((u32)j);           // fall through to LF
            return true;
        }
        if (nextLbl.equals(lt)) {
            String* cc = isDot ? mnem.substringFromByte((u32)2) : mnem;
            String* ic = invertCC(cc);
            if (ic == (String*)0) return false;
            String* rep = String.withCString("    ");
            if (isDot) { rep.appendCString("b."); rep.append(ic); rep.appendCString(" "); rep.append(lf); }
            else { rep.append(ic); rep.appendCString(" "); rep.append(reg); rep.appendCString(", "); rep.append(lf); }
            lines.set(i, (Object*)rep);
            lines.removeAt((u32)j);
            return true;
        }
        return false;
    }

    // ── tbz/tbnz reach ───────────────────────────────────────────────────
    //
    // tbz/tbnz reach +/-32 KB and the assembler does not relax them, so a test
    // whose target may lie further than 24 KB away (the bound is generous:
    // every instruction counts 4 bytes, every alignment its largest padding)
    // becomes the inverse test over a `b`, which reaches 128 MB.
    static u32 asmLineBytes(String* t)
    {
        if (t.isEmpty() || t.hasSuffix(String.withCString(":")) || t.hasPrefix(String.withCString("//"))) return (u32)0;
        if (!t.hasPrefix(String.withCString("."))) return (u32)4;
        Array* w = t.splitOnByte((u8)' ');
        String* d = ((String*)w.get((u32)0)).trimmed();
        String* rest = t.substringFromByte(d.byteLength()).trimmed();
        u32 n = (u32)0;
        for (u32 i = (u32)0; i < rest.byteLength(); i = i + (u32)1) {
            u8 c = rest.byteAt(i);
            if (c < (u8)'0' || c > (u8)'9') break;
            n = n * (u32)10 + (u32)(c - (u8)'0');
        }
        if (d.equals(String.withCString(".p2align")) || d.equals(String.withCString(".align")))
            return n < (u32)16 ? ((u32)1 << n) : (u32)65536;
        if (d.equals(String.withCString(".balign"))) return n;
        if (d.equals(String.withCString(".space")) || d.equals(String.withCString(".zero"))
         || d.equals(String.withCString(".skip"))) return n;
        u32 items = rest.splitOnByte((u8)',').count();
        if (d.equals(String.withCString(".quad")) || d.equals(String.withCString(".xword"))
         || d.equals(String.withCString(".8byte")) || d.equals(String.withCString(".double"))) return items * (u32)8;
        if (d.equals(String.withCString(".word")) || d.equals(String.withCString(".long"))
         || d.equals(String.withCString(".4byte")) || d.equals(String.withCString(".inst"))
         || d.equals(String.withCString(".float")) || d.equals(String.withCString(".int"))) return items * (u32)4;
        if (d.equals(String.withCString(".hword")) || d.equals(String.withCString(".short"))
         || d.equals(String.withCString(".2byte"))) return items * (u32)2;
        if (d.equals(String.withCString(".byte"))) return items;
        if (d.hasPrefix(String.withCString(".asci")) || d.equals(String.withCString(".string"))) return rest.byteLength();
        return (u32)0;
    }

    Array* tbzInRange(Array* lines)
    {
        String* tbz = String.withCString("tbz ");
        String* tbnz = String.withCString("tbnz ");
        bool any = false;
        for (u32 i = 0; i < lines.count() && !any; i++) {
            String* ln = (String*)lines.get(i);
            any = ln.contains(tbz) || ln.contains(tbnz);
        }
        if (!any) return lines;
        Map* at = new Map();
        Array* off = new Array();
        u32 pos = (u32)0;
        for (u32 i = (u32)0; i < lines.count(); i = i + (u32)1) {
            String* t = ((String*)lines.get(i)).trimmed();
            off.add((Object*)Number.withU32(pos));
            String* l = labelOf(t);
            if (l != (String*)0) at.set((Hashable*)l, (Object*)Number.withU32(pos));
            pos = pos + asmLineBytes(t);
        }
        Array* out = new Array();
        for (u32 i = (u32)0; i < lines.count(); i = i + (u32)1) {
            String* ln = (String*)lines.get(i);
            String* t = ln.trimmed();
            bool tb = t.hasPrefix(String.withCString("tbz ")) || t.hasPrefix(String.withCString("tbnz "));
            if (tb) {
                u32 sp = t.indexOfByte((u8)' ');
                Array* ops = t.substringFromByte(sp + (u32)1).splitOnByte((u8)',');
                if (ops.count() == (u32)3) {
                    String* L = ((String*)ops.get((u32)2)).trimmed();
                    Number* to = (Number*)at.get((Hashable*)L);
                    u32 here = ((Number*)off.get(i)).asU32();
                    bool near = to != (Number*)0
                        && (to.asU32() > here ? to.asU32() - here : here - to.asU32()) <= (u32)24576;
                    if (!near) {
                        String* inv = invertCC(t.substringBytes((u32)0, sp));
                        String* skip = labelFor(String.withCString("tbr"), _labelCounter);
                        _labelCounter = _labelCounter + (u32)1;
                        out.add((Object*)String.withFormat("    %s %s, %s, %s", inv.cString(),
                            ((String*)ops.get((u32)0)).trimmed().cString(), ((String*)ops.get((u32)1)).trimmed().cString(),
                            skip.cString()));
                        out.add((Object*)String.withFormat("    b %s", L.cString()));
                        out.add((Object*)String.withFormat("%s:", skip.cString()));
                        continue;
                    }
                }
            }
            out.add((Object*)ln);
        }
        return out;
    }

    static i32 nextRealLine(Array* lines, u32 i)
    {
        for (u32 j = i + (u32)1; j < lines.count(); j = j + (u32)1)
            if (((String*)lines.get(j)).trimmed().byteLength() > (u32)0) return (i32)j;
        return (i32)-1;
    }

    static String* labelOf(String* line)
    {
        String* t = line.trimmed();
        if (t.byteLength() > (u32)1 && t.hasSuffix(String.withCString(":")))
            return t.substringBytes((u32)0, t.byteLength() - (u32)1);
        return (String*)0;
    }

    static String* invertCC(String* cc)
    {
        if (cc.equals(String.withCString("eq")))   return String.withCString("ne");
        if (cc.equals(String.withCString("ne")))   return String.withCString("eq");
        if (cc.equals(String.withCString("lo")))   return String.withCString("hs");
        if (cc.equals(String.withCString("hs")))   return String.withCString("lo");
        if (cc.equals(String.withCString("ls")))   return String.withCString("hi");
        if (cc.equals(String.withCString("hi")))   return String.withCString("ls");
        if (cc.equals(String.withCString("lt")))   return String.withCString("ge");
        if (cc.equals(String.withCString("ge")))   return String.withCString("lt");
        if (cc.equals(String.withCString("le")))   return String.withCString("gt");
        if (cc.equals(String.withCString("gt")))   return String.withCString("le");
        if (cc.equals(String.withCString("mi")))   return String.withCString("pl");
        if (cc.equals(String.withCString("pl")))   return String.withCString("mi");
        if (cc.equals(String.withCString("cc")))   return String.withCString("cs");
        if (cc.equals(String.withCString("cs")))   return String.withCString("cc");
        if (cc.equals(String.withCString("vs")))   return String.withCString("vc");
        if (cc.equals(String.withCString("vc")))   return String.withCString("vs");
        if (cc.equals(String.withCString("cbz")))  return String.withCString("cbnz");
        if (cc.equals(String.withCString("cbnz"))) return String.withCString("cbz");
        if (cc.equals(String.withCString("tbz")))  return String.withCString("tbnz");
        if (cc.equals(String.withCString("tbnz"))) return String.withCString("tbz");
        return (String*)0;
    }

    // ── Type spelling helpers ────────────────────────────────────────────
    //
    // A pointee is read out of the type's SPELLING: `Ptr(U8, unbanked)` points
    // at U8, `Ptr(Agg(6), unbanked)` at aggregate 6. The comma that ends it is
    // the first one at nesting depth zero, so a nested `Agg(...)` survives.
    static String* pointeeOf(String* t)
    {
        if (!isPtrTy(t)) return (String*)0;
        u32 depth = (u32)0;
        for (u32 i = (u32)4; i < t.byteLength(); i = i + (u32)1) {
            u8 c = t.byteAt(i);
            if (c == (u8)'(') depth = depth + (u32)1;
            else if (c == (u8)')') { if (depth == (u32)0) return t.substringBytes((u32)4, i - (u32)4); depth = depth - (u32)1; }
            else if (c == (u8)',' && depth == (u32)0) return t.substringBytes((u32)4, i - (u32)4);
        }
        return (String*)0;
    }

    // The layout an `Agg(N)` names, or null.
    IRLayout* layoutOf(String* t)
    {
        if (!isAggTy(t)) return (IRLayout*)0;
        u32 n = (u32)0;
        for (u32 i = (u32)4; i < t.byteLength(); i = i + (u32)1) {
            u8 c = t.byteAt(i);
            if (c == (u8)')') break;
            if (c < (u8)'0' || c > (u8)'9') return (IRLayout*)0;
            n = n * (u32)10 + (u32)(c - (u8)'0');
        }
        if (_m == (IRModule*)0 || n >= _m.layouts().count()) return (IRLayout*)0;
        return (IRLayout*)_m.layouts().get(n);
    }

    // A field's width in THIS target's terms. The IR layout's own offsets are
    // computed with a different pointer size, so they are recomputed here from
    // arm64 widths — the back end's half of the type-width invariant.
    u32 fieldWidth(String* t)
    {
        if (t == (String*)0) return (u32)0;
        if (isAggTy(t)) return aggSize(layoutOf(t));
        if (isMemTy(t) || IRType.is(t, tyVoid)) return 0;
        return width(t);
    }

    u32 aggSize(IRLayout* l)
    {
        if (l == (IRLayout*)0) return (u32)0;
        if (l.isArray()) {
            u32 a = l.elemCount() * fieldWidth(l.elemType());
            return a < l.size() ? l.size() : a;
        }
        u32 total = (u32)0;
        for (u32 i = (u32)0; i < l.fieldCount(); i = i + (u32)1)
            total = total + fieldWidth(l.typeAt(i));
        // A field-less aggregate (an opaque byte buffer such as the varargs
        // area) carries its byte count in the layout's size with nothing to
        // sum, so never size below it. A pointer-bearing struct sums HIGHER
        // than the shared layout size, so the sum still wins there.
        if (total < l.size()) total = l.size();
        return total;
    }

    // The RECORDED layout offset (blewit #5): the front end lays fields out
    // once — naturally aligned per target — and every backend reads the same
    // offsets, so FE and backend cannot disagree. Widths still size the
    // loads/stores (the type-width invariant); they no longer place fields.
    u32 fieldOffset(IRLayout* l, u32 idx)
    {
        if (l == (IRLayout*)0 || idx >= l.fieldCount()) return aggSize(l);
        return l.offsetAt(idx);
    }

    // ── Memory ───────────────────────────────────────────────────────────
    //
    // A deref's effective address goes in x16. This is a flat host: a pointer
    // is dereferenced directly, with no address remapping.
    void emitDerefAddr(IROperand* ptr)
    {
        String* p = operandReg(ptr, String.withCString("x16"));
        if (!p.equals(String.withCString("x16"))) emitMove(String.withCString("x16"), p);
    }

    void emitLoad(IRInsn* n)
    {
        if (n.ops().count() < (u32)2 || n.res() == (IRValue*)0) { unsupported(n.op()); return; }
        IROperand* p = (IROperand*)n.ops().get((u32)0);
        bool folded = p.kind() == (u8)OPK_USE && p.val() != (IRValue*)0
                   && _foldInfo.get((Hashable*)p.val()) != (Object*)0;
        if (!folded) emitDerefAddr(p);
        String* pte = n.res().ty();
        if (isAggTy(pte)) {
            // A struct value cannot ride one register: copy its full size from
            // [x16] into the result's slot in chunks.
            emitAggCopy(aggSize(layoutOf(pte)), slotOf(n.res()), true);
            return;
        }
        if (isVecTy(pte)) { unsupported(String.withCString("Load:Vec")); return; }
        String* mnem = String.withCString("ldr");
        String* dest = String.withCString("w17");
        u32 w = width(pte);
        if (CgCommon.isFloatTy(pte)) {
            // An FP load needs an FP scratch. Falling through to w17/x17 put
            // the value in a GP register, and the only way back out is through
            // the frame — `ldr w17,[p]; str w17,[slot]; ldr s0,[slot]` where
            // `ldr s0,[p]` was wanted.
            dest = fregName((u32)16, pte);
        }
        else if (isPtrTy(pte) || w >= (u32)8) { dest = String.withCString("x17"); }
        else if (w >= (u32)4) { dest = String.withCString("w17"); }
        else if (w == (u32)2) { mnem = String.withCString(isSignedTy(pte) ? "ldrsh" : "ldrh"); }
        else                  { mnem = String.withCString(isSignedTy(pte) ? "ldrsb" : "ldrb"); }
        // Load straight into the result's home when it has one; a float home
        // gives a direct `ldr s8/d8`, and the narrow ldrsb/ldrsh forms only
        // fire for GP homes, so the width stays legal.
        // Fold the address FIRST (it materialises base into x16 and the index
        // into x17), then pick the destination: a scratch destination of x17
        // reuses the index register, which is safe because the load has already
        // read both to form the address before it writes the result.
        String* addr = folded ? foldedAddrOperand(n) : String.withCString("[x16]");
        dest = resultReg(n.res(), dest);
        _out.appendFormat("    %s %s, %s\n", mnem.cString(), dest.cString(), addr.cString());
        storeReg(dest, n.res());
    }

    // ── Atomics (C and C++) ─────────────────────────────────────────────
    //
    // The address in x16, an operand in w17/x17, the old value in w15/x15.
    // With LSE (Apple silicon) each read-modify-write is one instruction;
    // without (the armv8-a baseline of arm64 Linux) it is an exclusive
    // load/store loop, its new value in w8/x8 and the store's status in w9
    // (x8 is stowed at entry when it carries a result pointer, and x9 only
    // stages far frame slots, which nothing in the loop touches). An
    // ordering stronger than relaxed takes the acquire and release forms.

    // An atomic's width in bytes: a pointer's is 8.
    u32 atomicWidth(String* t)
    {
        return isPtrTy(t) ? (u32)8 : width(t);
    }

    static u8* atomicSize(u32 w)
    {
        return w == (u32)1 ? "b" : (w == (u32)2 ? "h" : "");
    }

    static String* atomicReg(u32 n, u32 w)
    {
        return String.withFormat(w == (u32)8 ? "x%lu" : "w%lu", n);
    }

    static i64 immOf(IRInsn* n, u32 k)
    {
        return ((IROperand*)n.ops().get(k)).imm();
    }

    // The old value in w15/x15 to the result: a signed byte or halfword is
    // kept sign-extended, as a load of one leaves it.
    void atomicResult(IRInsn* n, u32 w)
    {
        if (n.res() == (IRValue*)0) return;
        if (w < (u32)4 && isSignedTy(n.res().ty()))
            _out.appendFormat("    sxt%s w15, w15\n", atomicSize(w));
        storeReg(atomicReg((u32)15, w), n.res());
    }

    // (addr, value, kind, order) -> the old value.
    void emitAtomicRmw(IRInsn* n)
    {
        if (n.ops().count() < (u32)5 || n.res() == (IRValue*)0) { unsupported(n.op()); return; }
        u32 w = atomicWidth(n.res().ty());
        i64 kind = immOf(n, (u32)2);
        i64 ord = immOf(n, (u32)3);
        String* v = atomicReg((u32)17, w);
        String* old = atomicReg((u32)15, w);
        u8* sz = atomicSize(w);
        emitDerefAddr((IROperand*)n.ops().get((u32)0));
        materialise((IROperand*)n.ops().get((u32)1), v);
        if (_lseAtomics) {
            u8* mn = "swp";
            if (kind == (i64)ATOMIC_RMW_ADD) mn = "ldadd";
            else if (kind == (i64)ATOMIC_RMW_SUB) { mn = "ldadd"; _out.appendFormat("    neg %s, %s\n", v.cString(), v.cString()); }
            else if (kind == (i64)ATOMIC_RMW_AND) { mn = "ldclr"; _out.appendFormat("    mvn %s, %s\n", v.cString(), v.cString()); }
            else if (kind == (i64)ATOMIC_RMW_OR) mn = "ldset";
            else if (kind == (i64)ATOMIC_RMW_XOR) mn = "ldeor";
            u8* o = ord == (i64)ATOMIC_RELAXED ? "" : (ord == (i64)ATOMIC_ACQUIRE ? "a" : (ord == (i64)ATOMIC_RELEASE ? "l" : "al"));
            _out.appendFormat("    %s%s%s %s, %s, [x16]\n", mn, o, sz, v.cString(), old.cString());
        } else {
            String* nv = atomicReg((u32)8, w);
            String* again = localLabel(String.withCString("rmw"));
            _out.appendFormat("%s:\n", again.cString());
            _out.appendFormat("    %s%s %s, [x16]\n", ord == (i64)ATOMIC_RELAXED || ord == (i64)ATOMIC_RELEASE ? "ldxr" : "ldaxr", sz, old.cString());
            if (kind == (i64)ATOMIC_RMW_XCHG) nv = v;
            else {
                u8* op = kind == (i64)ATOMIC_RMW_ADD ? "add" : (kind == (i64)ATOMIC_RMW_SUB ? "sub"
                       : (kind == (i64)ATOMIC_RMW_AND ? "and" : (kind == (i64)ATOMIC_RMW_OR ? "orr" : "eor")));
                _out.appendFormat("    %s %s, %s, %s\n", op, nv.cString(), old.cString(), v.cString());
            }
            _out.appendFormat("    %s%s w9, %s, [x16]\n", ord == (i64)ATOMIC_RELAXED || ord == (i64)ATOMIC_ACQUIRE ? "stxr" : "stlxr", sz, nv.cString());
            _out.appendFormat("    cbnz w9, %s\n", again.cString());
        }
        atomicResult(n, w);
    }

    // (addr, expected, new, order) -> the old value.
    void emitCmpXchg(IRInsn* n)
    {
        if (n.ops().count() < (u32)5 || n.res() == (IRValue*)0) { unsupported(n.op()); return; }
        u32 w = atomicWidth(n.res().ty());
        i64 ord = immOf(n, (u32)3);
        String* nv = atomicReg((u32)17, w);
        String* e = atomicReg((u32)8, w);
        String* old = atomicReg((u32)15, w);
        u8* sz = atomicSize(w);
        emitDerefAddr((IROperand*)n.ops().get((u32)0));
        materialise((IROperand*)n.ops().get((u32)2), nv);
        materialise((IROperand*)n.ops().get((u32)1), e);
        if (_lseAtomics) {
            u8* o = ord == (i64)ATOMIC_RELAXED ? "" : (ord == (i64)ATOMIC_ACQUIRE ? "a" : (ord == (i64)ATOMIC_RELEASE ? "l" : "al"));
            _out.appendFormat("    mov %s, %s\n", old.cString(), e.cString());
            _out.appendFormat("    cas%s%s %s, %s, [x16]\n", o, sz, old.cString(), nv.cString());
        } else {
            String* again = localLabel(String.withCString("cas"));
            String* done = localLabel(String.withCString("cas_done"));
            // The exclusive load zero-extends a byte or halfword: so must
            // the value it is compared with.
            if (w < (u32)4)
                _out.appendFormat("    uxt%s w8, w8\n", sz);
            _out.appendFormat("%s:\n", again.cString());
            _out.appendFormat("    %s%s %s, [x16]\n", ord == (i64)ATOMIC_RELAXED || ord == (i64)ATOMIC_RELEASE ? "ldxr" : "ldaxr", sz, old.cString());
            _out.appendFormat("    cmp %s, %s\n", old.cString(), e.cString());
            _out.appendFormat("    b.ne %s\n", done.cString());
            _out.appendFormat("    %s%s w9, %s, [x16]\n", ord == (i64)ATOMIC_RELAXED || ord == (i64)ATOMIC_ACQUIRE ? "stxr" : "stlxr", sz, nv.cString());
            _out.appendFormat("    cbnz w9, %s\n", again.cString());
            _out.appendFormat("%s:\n", done.cString());
        }
        atomicResult(n, w);
    }

    // (addr, order): relaxed is a plain load, anything stronger ldar.
    void emitAtomicLoad(IRInsn* n)
    {
        if (n.ops().count() < (u32)3 || n.res() == (IRValue*)0) { unsupported(n.op()); return; }
        u32 w = atomicWidth(n.res().ty());
        emitDerefAddr((IROperand*)n.ops().get((u32)0));
        bool plain = immOf(n, (u32)1) == (i64)ATOMIC_RELAXED;
        _out.appendFormat("    %s%s %s, [x16]\n", plain ? "ldr" : "ldar", atomicSize(w), atomicReg((u32)15, w).cString());
        atomicResult(n, w);
    }

    // (addr, value, order): relaxed is a plain store, anything stronger stlr.
    void emitAtomicStore(IRInsn* n)
    {
        if (n.ops().count() < (u32)4) { unsupported(n.op()); return; }
        IROperand* vop = (IROperand*)n.ops().get((u32)1);
        String* vty = vop.kind() == (u8)OPK_USE && vop.val() != (IRValue*)0 ? vop.val().ty() : String.withCString("I64");
        u32 w = atomicWidth(vty);
        emitDerefAddr((IROperand*)n.ops().get((u32)0));
        String* v = atomicReg((u32)17, w);
        materialise(vop, v);
        bool plain = immOf(n, (u32)2) == (i64)ATOMIC_RELAXED;
        _out.appendFormat("    %s%s %s, [x16]\n", plain ? "str" : "stlr", atomicSize(w), v.cString());
    }

    // (order, single-thread): a signal fence orders only what the compiler
    // emits, which the memory token already does; an acquire fence orders
    // loads, any stronger one everything.
    void emitFence(IRInsn* n)
    {
        if (n.ops().count() < (u32)2) { unsupported(n.op()); return; }
        if (immOf(n, (u32)1) != (i64)0) return;
        i64 ord = immOf(n, (u32)0);
        if (ord == (i64)ATOMIC_RELAXED) return;
        _out.appendCString(ord == (i64)ATOMIC_ACQUIRE ? "    dmb ishld\n" : "    dmb ish\n");
    }

    static bool isSignedTy(String* t)
    {
        if (t == (String*)0) return false;
        return IRType.is(t, tyI8) || IRType.is(t, tyI16)
            || IRType.is(t, tyI32) || IRType.is(t, tyI64);
    }

    void emitStore(IRInsn* n)
    {
        if (n.ops().count() < (u32)3) { unsupported(n.op()); return; }
        IROperand* p = (IROperand*)n.ops().get((u32)0);
        bool folded = p.kind() == (u8)OPK_USE && p.val() != (IRValue*)0
                   && _foldInfo.get((Hashable*)p.val()) != (Object*)0;
        if (!folded) emitDerefAddr(p);
        IROperand* vop = (IROperand*)n.ops().get((u32)1);
        String* vty = (vop.kind() == (u8)OPK_USE && vop.val() != (IRValue*)0)
            ? vop.val().ty() : (String*)0;
        if (isAggTy(vty) && vop.kind() == (u8)OPK_USE) {
            emitAggCopy(aggSize(layoutOf(vty)), slotOf(vop.val()), false);
            return;
        }
        if (isVecTy(vty)) { unsupported(String.withCString("Store:Vec")); return; }
        String* mnem = String.withCString("str");
        String* vreg = String.withCString("w17");
        u32 w = vty == (String*)0 ? (u32)4 : width(vty);
        if (isPtrTy(vty) || w >= (u32)8) { vreg = String.withCString("x17"); }
        else if (w >= (u32)4) { vreg = String.withCString("w17"); }
        else if (w == (u32)2) { mnem = String.withCString("strh"); }
        else                  { mnem = String.withCString("strb"); }
        // An integer `Const #0` value stores the zero register directly — no
        // mov, no extend, and (when single-use) its definition is elided too.
        String* addr = folded ? foldedAddrOperand(n) : String.withCString("[x16]");
        if (isIntZeroConst(vop)) {
            vreg = String.withCString((isPtrTy(vty) || w >= (u32)8) ? "xzr" : "wzr");
        } else {
            // With a fold live, x16 (base) and x17 (index) are both needed for
            // the addressing mode, so the value stages in x15/w15 instead.
            // NOT x18: that is the platform-reserved register on Darwin and the
            // kernel may clobber it between the mov and the str.
            if (folded) vreg = String.withCString(vreg.equals(String.withCString("x17")) ? "x15" : "w15");
            vreg = operandReg(vop, vreg);
        }
        _out.appendFormat("    %s %s, %s\n", mnem.cString(), vreg.cString(), addr.cString());
    }

    // A use of an integer/bool `Const #0`: its value IS the zero register, so a
    // consumer can store it without materialising anything.
    bool isIntZeroConst(IROperand* o)
    {
        if (o.kind() != (u8)OPK_USE || o.val() == (IRValue*)0) return false;
        Object* d = _defOf.get((Hashable*)o.val());
        if (d == (Object*)0) return false;
        IRInsn* n = (IRInsn*)d;
        if (!n.isOp(opConst) || n.res() == (IRValue*)0) return false;
        if (CgCommon.isFloatTy(n.res().ty())) return false;
        if (n.ops().count() < (u32)1) return false;
        IROperand* a0 = (IROperand*)n.ops().get((u32)0);
        return a0.kind() == (u8)OPK_IMMI && a0.imm() == (i32)0;
    }

    // `add reg, sp, #off`, safely. The add immediate is 12 bits, so a slot high
    // in a big frame has its offset built into the register first.
    // The frame-slot addressing operand for a load/store of `reg` at
    // [sp + off] — `[sp, #off]` while the scaled immediate encodes (16380
    // for a w/s view, 32760 for x/d), else the address is STAGED in x9 and
    // the access goes register-indirect. This is what lifted the old 16 KB
    // frame budget: a big frame is merely slower at its far end. x16 stands
    // in when x9/w9 itself carries the data.
    String* spMemForOff(u32 off, String* reg)
    {
        u32 max = (reg.hasPrefix(String.withCString("w"))
                || reg.hasPrefix(String.withCString("s"))) ? (u32)16380 : (u32)32760;
        // Always sp-relative HERE, even out of range: the peepholes parse
        // `[sp, #off]` and nothing else, so routing a slot through another base
        // register hides it from store-to-load forwarding and dead-store
        // removal. expandStagedSlots rewrites whatever is still out of range
        // once they have run.
        max = max;
        String* m = String.withCString("[sp, #");
        m.appendFormat("%lu]", off);
        return m;
    }

    // Zero the whole frame, [sp, sp + frame), before the epilogue lets it go
    // (#1605). Up to 1 KB as straight-line stores, so a `:constantTime`
    // function gains no branch; past that, a loop whose trip count is the
    // frame's size. As the reference's emitFrameScrubCtx:.
    void emitFrameScrub(void)
    {
        u32 n = _frame;
        _out.appendCString("    mov x16, sp\n");
        if (n <= (u32)1024) {
            for (u32 o = (u32)0; o < n; o = o + (u32)16)
                _out.appendCString("    stp xzr, xzr, [x16], #16\n");
            return;
        }
        _scrubN = _scrubN + (u32)1;
        emitSpAddr(n, String.withCString("x17"));
        _out.appendFormat("L%s_scrub_%lu:\n", _fnName.cString(), _scrubN);
        _out.appendCString("    stp xzr, xzr, [x16], #16\n");
        _out.appendCString("    cmp x16, x17\n");
        _out.appendFormat("    b.lo L%s_scrub_%lu\n", _fnName.cString(), _scrubN);
    }

    void emitSpAddr(u32 off, String* reg)
    {
        if (off <= (u32)4095) {
            _out.appendFormat("    add %s, sp, #%lu\n", reg.cString(), off);
        } else if ((off & (u32)$FFF) == (u32)0 && (off >> (u32)12) <= (u32)4095) {
            _out.appendFormat("    add %s, sp, #%lu, lsl #12\n", reg.cString(), off >> (u32)12);
        } else {
            String* w = wForm(reg);
            _out.appendFormat("    mov %s, #%lu\n", w.cString(), off & (u32)$FFFF);
            if (off > (u32)$FFFF)
                _out.appendFormat("    movk %s, #%lu, lsl #16\n", w.cString(), off >> (u32)16);
            _out.appendFormat("    add %s, sp, %s\n", reg.cString(), reg.cString());
        }
    }

    // Emit `add <dest>, <base>, #<off>` safely. The add immediate is 12-bit
    // (0-4095, optionally <<12), so a large object-field offset — an ivar
    // sitting behind a 32KB array ivar (finding #13) — splits into
    // `hi, lsl #12` + `lo`, or materialises through x17 past 16MB. `dest` may
    // alias `base`; neither is ever x17 (the operand scratch is x16).
    void emitAddImm(String* dest, String* base, u32 off)
    {
        if (off <= (u32)4095) {
            _out.appendFormat("    add %s, %s, #%lu\n", dest.cString(), base.cString(), off);
        } else if (off <= (u32)$FFFFFF) {
            _out.appendFormat("    add %s, %s, #%lu, lsl #12\n",
                              dest.cString(), base.cString(), off >> (u32)12);
            if ((off & (u32)$FFF) != (u32)0)
                _out.appendFormat("    add %s, %s, #%lu\n",
                                  dest.cString(), dest.cString(), off & (u32)$FFF);
        } else {
            _out.appendFormat("    movz x17, #%lu\n", off & (u32)$FFFF);
            u32 sh = (u32)16;
            while (sh < (u32)64) {
                u32 chunk = (u32)(((u64)off >> (u64)sh) & (u64)$FFFF);
                if (chunk != (u32)0)
                    _out.appendFormat("    movk x17, #%lu, lsl #%lu\n", chunk, sh);
                sh = sh + (u32)16;
            }
            _out.appendFormat("    add %s, %s, x17\n", dest.cString(), base.cString());
        }
    }

    // &symbol, or the address of a pinned local.
    void emitAddrOf(IRInsn* n)
    {
        if (n.ops().count() < (u32)1 || n.res() == (IRValue*)0) { unsupported(n.op()); return; }
        IROperand* op = (IROperand*)n.ops().get((u32)0);
        String* dest = resultReg(n.res(), String.withCString("x16"));
        if (op.kind() == (u8)OPK_SYM && symbolIsHeapLarge(symbolNamed(op.name()))) {
            // Its storage's address is in its cell (#646): the cell itself
            // through its GOT slot when another image or object defines it.
            if (symbolNamed(op.name()).isExtern()) {
                _out.appendFormat("    adrp %s, _%s$xl@GOTPAGE\n", dest.cString(), op.name().cString());
                _out.appendFormat("    ldr %s, [%s, _%s$xl@GOTPAGEOFF]\n", dest.cString(), dest.cString(), op.name().cString());
                _out.appendFormat("    ldr %s, [%s]\n", dest.cString(), dest.cString());
            } else {
                _out.appendFormat("    adrp %s, _%s$xl@PAGE\n", dest.cString(), op.name().cString());
                _out.appendFormat("    ldr %s, [%s, _%s$xl@PAGEOFF]\n", dest.cString(), dest.cString(), op.name().cString());
            }
            storeReg(dest, n.res());
            return;
        }
        if (op.kind() == (u8)OPK_SYM) {
            // A symbol defined in ANOTHER module, or an external function
            // (a body-less prototype resolved at link), has no address fixed
            // at static-link time, so it is taken through the GOT — a direct
            // adrp/add fails with "target does not have address".
            // A large data global (#646) too: the ELF link lays these after all
            // other data, past where adrp reaches from the code. The lowering
            // lets one over 4 GB through only where the target does this.
            if (symbolIsExternal(op.name()) || symbolIsLarge(op.name())) {
                _out.appendFormat("    adrp %s, _%s@GOTPAGE\n", dest.cString(), op.name().cString());
                _out.appendFormat("    ldr %s, [%s, _%s@GOTPAGEOFF]\n",
                                  dest.cString(), dest.cString(), op.name().cString());
            } else {
                _out.appendFormat("    adrp %s, _%s@PAGE\n", dest.cString(), op.name().cString());
                _out.appendFormat("    add %s, %s, _%s@PAGEOFF\n",
                                  dest.cString(), dest.cString(), op.name().cString());
            }
            storeReg(dest, n.res());
            return;
        }
        if (op.kind() == (u8)OPK_USE) {
            emitSpAddr(slotOf(op.val()), dest);
            storeReg(dest, n.res());
            return;
        }
        unsupported(String.withCString("AddrOf:operand"));
    }

    bool symbolIsLarge(String* name)
    {
        IRSymbol* s = symbolNamed(name);
        if (s == (IRSymbol*)0 || s.kind() != (u8)SYM_DATAGLOBAL)
            return false;
        IRLayout* l = layoutOf(s.globalTy());
        // 1 GiB or more on the ELF targets (Android, arm64 Linux), whose link
        // lays it in the large tail; Mach-O has no large path yet (#646).
        return l != (IRLayout*)0 && (l.size64() > (u64)$FFFFFFFF
                                     || (_aapcs64Abi && l.size64() >= (u64)$40000000));
    }

    // A zero-filled data global of 1 GiB or more on Mach-O (#646). An image
    // cannot hold it: dyld maps an executable as one range, which must stay
    // below the shared cache (#1390). So it lives in pages mmap reserves at
    // start-up, reached through an 8-byte cell, `_<name>$xl`, that
    // ___xt_large_init fills before any other constructor of this object.
    // ___xt_large_init (#646): for each zero-filled global of 1 GiB or more
    // this object defines or refers to, a cell still 0 gets fresh pages from
    // mmap(MAP_ANON|MAP_PRIVATE): page-aligned and zero until touched. A cell
    // another object's constructor (or a library's, which runs first) has
    // filled is left alone. Failure says which global and exits with 70.
    // First in __mod_init_func, so it precedes every constructor of this
    // object that could touch the global.
    Array* _heapLarge;

    void emitHeapLargeInit(IRModule* m)
    {
        _heapLarge = new Array();
        for (u32 i = (u32)0; i < m.syms().count(); i = i + (u32)1) {
            IRSymbol* s = (IRSymbol*)m.syms().get(i);
            if (symbolIsHeapLarge(s))
                _heapLarge.add((Object*)s);
        }
        if (_heapLarge.count() == (u32)0)
            return;
        _out.appendCString("\n.p2align 2\n___xt_large_init:\n    stp x29, x30, [sp, #-16]!\n    mov x29, sp\n");
        for (u32 i = (u32)0; i < _heapLarge.count(); i = i + (u32)1) {
            IRSymbol* s = (IRSymbol*)_heapLarge.get(i);
            u64 sz = layoutOf(s.globalTy()).size64();
            if (s.isExtern())
                _out.appendFormat("    adrp x8, _%s$xl@GOTPAGE\n    ldr x8, [x8, _%s$xl@GOTPAGEOFF]\n",
                                  s.name().cString(), s.name().cString());
            else
                _out.appendFormat("    adrp x8, _%s$xl@PAGE\n    add x8, x8, _%s$xl@PAGEOFF\n",
                                  s.name().cString(), s.name().cString());
            _out.appendFormat("    ldr x9, [x8]\n    cbnz x9, ___xt_large_ok%lu\n    str x8, [sp, #-16]!\n    mov x0, #0\n", i);
            _out.appendFormat("    movz x1, #%lu\n    movk x1, #%lu, lsl #16\n    movk x1, #%lu, lsl #32\n    movk x1, #%lu, lsl #48\n",
                              (u32)(sz & (u64)$FFFF), (u32)((sz >> (u64)16) & (u64)$FFFF),
                              (u32)((sz >> (u64)32) & (u64)$FFFF), (u32)((sz >> (u64)48) & (u64)$FFFF));
            _out.appendFormat("    mov w2, #3\n    mov w3, #4098\n    movn w4, #0\n    mov x5, #0\n    bl _mmap\n"
                              "    ldr x8, [sp], #16\n    cmn x0, #1\n    b.eq ___xt_large_fail%lu\n    str x0, [x8]\n___xt_large_ok%lu:\n", i, i);
        }
        _out.appendCString("    ldp x29, x30, [sp], #16\n    ret\n");
        for (u32 i = (u32)0; i < _heapLarge.count(); i = i + (u32)1) {
            IRSymbol* s = (IRSymbol*)_heapLarge.get(i);
            String* msg = String.withFormat("xc: cannot reserve %llu bytes for the global '%s'\n",
                                            layoutOf(s.globalTy()).size64(), s.name().cString());
            _out.appendFormat("___xt_large_fail%lu:\n    mov x0, #2\n    adrp x1, ___xt_large_msg%lu@PAGE\n"
                              "    add x1, x1, ___xt_large_msg%lu@PAGEOFF\n    mov x2, #%lu\n    bl _write\n"
                              "    mov w0, #70\n    bl __exit\n", i, i, i, msg.byteLength());
        }
        _out.appendCString("    .section __DATA,__data\n");
        for (u32 i = (u32)0; i < _heapLarge.count(); i = i + (u32)1) {
            IRSymbol* s = (IRSymbol*)_heapLarge.get(i);
            String* msg = String.withFormat("xc: cannot reserve %llu bytes for the global '%s'\n",
                                            layoutOf(s.globalTy()).size64(), s.name().cString());
            _out.appendFormat("___xt_large_msg%lu:\n", i);
            for (u32 k = (u32)0; k < msg.byteLength(); k = k + (u32)1)
                _out.appendFormat("    .byte %lu\n", (u32)msg.byteAt(k));
        }
        _out.appendCString("    .text\n");
    }

    bool symbolIsHeapLarge(IRSymbol* s)
    {
        if (_aapcs64Abi || s == (IRSymbol*)0 || s.kind() != (u8)SYM_DATAGLOBAL || s.globalTy() == (String*)0)
            return false;
        if (s.attr(String.withCString("instance")))
            return false;
        Array* b = s.bytes();
        if (b != (Array*)0 && b.count() > (u32)0)
            return false;
        IRLayout* l = layoutOf(s.globalTy());
        return l != (IRLayout*)0 && l.size64() >= (u64)$40000000;
    }

    // A library's standard-library state another library may carry too
    // (#1696): a weak definition, so dyld binds every image's uses to one copy.
    void weakDefLine(IRSymbol* sym)
    {
        if (sym.attr(String.withCString("interpose")))
            _out.appendFormat("    .weak_definition _%s\n", sym.name().cString());
    }

    bool symbolIsExternal(String* name)
    {
        IRSymbol* sym = symbolNamed(name);
        if (sym == (IRSymbol*)0) return true;
        if (sym.isExtern()) return true;
        // …and such state is used through its GOT slot, which dyld points at
        // the copy that wins (#1696).
        if (sym.attr(String.withCString("interpose"))) return true;
        if (!sym.isFunc()) return false;
        // A function symbol is external exactly when no function of that name
        // is DEFINED in this module; a local one keeps the direct adrp/add.
        for (u32 i = (u32)0; i < _m.funcs().count(); i = i + (u32)1)
            if (((IRFunc*)_m.funcs().get(i)).name().equals(name)) return false;
        return true;
    }

    IRSymbol* symbolNamed(String* name)
    {
        if (_m == (IRModule*)0) return (IRSymbol*)0;
        u32 n = _m.syms().count();
        if (_symIdx == (Map*)0 || _symIdxM != _m || _symIdxN != n) {
            _symIdx = Map.withCapacity(n + (u32)1);
            for (u32 i = (u32)0; i < n; i = i + (u32)1) {
                IRSymbol* s = (IRSymbol*)_m.syms().get(i);
                if (_symIdx.get((Hashable*)s.name()) == (Object*)0)
                    _symIdx.set((Hashable*)s.name(), (Object*)s);
            }
            _symIdxN = n;
            _symIdxM = _m;
        }
        return (IRSymbol*)_symIdx.get((Hashable*)name);
    }

    void emitFieldAddr(IRInsn* n)
    {
        if (n.ops().count() < (u32)2 || n.res() == (IRValue*)0) { unsupported(n.op()); return; }
        String* base = operandReg((IROperand*)n.ops().get((u32)0), String.withCString("x16"));
        String* dest = resultReg(n.res(), String.withCString("x16"));
        // Safe add: an ivar behind a 32KB array ivar overflows the 12-bit
        // immediate (finding #13).
        emitAddImm(dest, base, fieldByteOffset(n));
        storeReg(dest, n.res());
    }

    u32 fieldByteOffset(IRInsn* n)
    {
        IROperand* b = (IROperand*)n.ops().get((u32)0);
        if (b.kind() != (u8)OPK_USE || b.val() == (IRValue*)0) return (u32)0;
        IRLayout* l = layoutOf(pointeeOf(b.val().ty()));
        if (l == (IRLayout*)0) return (u32)0;
        return fieldOffset(l, (u32)((IROperand*)n.ops().get((u32)1)).imm());
    }

    // The element stride an ElementAddr scales by, in this target's widths.
    u32 elemSize(IRInsn* n)
    {
        IROperand* b = (IROperand*)n.ops().get((u32)0);
        if (b.kind() != (u8)OPK_USE || b.val() == (IRValue*)0) return (u32)1;
        String* pte = pointeeOf(b.val().ty());
        if (pte == (String*)0) return (u32)1;
        if (isAggTy(pte)) return aggSize(layoutOf(pte));
        if (isPtrTy(pte)) return (u32)8;
        u32 w = width(pte);
        return w == (u32)0 ? (u32)1 : w;
    }

    // An ElementAddr index that resolves to a compile-time constant, seen
    // through the ZExt/SExt/Trunc of a Const the lowering emits for a widened
    // literal.
    bool constIndex(IRInsn* ea, i32* out)
    {
        if (ea.ops().count() < (u32)2) return false;
        IROperand* idx = (IROperand*)ea.ops().get((u32)1);
        if (idx.kind() == (u8)OPK_IMMI) { *out = idx.imm(); return true; }
        if (idx.kind() != (u8)OPK_USE) return false;
        i64 c = (i64)0;
        if (!CgCommon.constThrough(_defOf, idx.val(), &c, (u32)0)) return false;
        *out = (i32)c;
        return true;
    }

    void emitElementAddr(IRInsn* n)
    {
        if (n.ops().count() < (u32)2 || n.res() == (IRValue*)0) { unsupported(n.op()); return; }
        u32 es = elemSize(n);
        i32 k = (i32)0;
        // A constant index — the pointer-IV advance `p + step`, or the negated
        // index of `p - N` — is one immediate add or sub when the byte offset
        // fits imm12.
        if (constIndex(n, &k)) {
            i32 mag = k < (i32)0 ? -k : k;
            if ((i32)((u32)mag * es) <= (i32)4095 && mag <= (i32)4095) {
                i32 off = k * (i32)es;
                String* base = operandReg((IROperand*)n.ops().get((u32)0), String.withCString("x16"));
                String* dest = resultReg(n.res(), String.withCString("x16"));
                if (off >= (i32)0)
                    _out.appendFormat("    add %s, %s, #%ld\n", dest.cString(), base.cString(), off);
                else
                    _out.appendFormat("    sub %s, %s, #%ld\n", dest.cString(), base.cString(), -off);
                storeReg(dest, n.res());
                return;
            }
        }
        String* base = operandReg((IROperand*)n.ops().get((u32)0), String.withCString("x16"));
        // A SIGNED index (the negated offset of `p - N`) must be SIGN-extended
        // into the 64-bit address; uxtw would turn −2 into +0xFFFFFFFE and walk
        // off into a wild address. A 64-BIT index needs neither: its home view
        // IS an X register, and the W-only uxtw/sxtw forms are invalid with it
        // (blewit finding #8) — the shifted-register lsl form takes it whole.
        IROperand* io = (IROperand*)n.ops().get((u32)1);
        bool sgn = io.kind() == (u8)OPK_USE && io.val() != (IRValue*)0
                && isSignedTy(io.val().ty());
        bool idx64 = io.kind() == (u8)OPK_USE && io.val() != (IRValue*)0
                  && needsXReg(io.val().ty());
        // The extended-register add both widens the index and scales it, so a
        // homed index — the hot case, where the index IS the induction
        // variable — needs no separate materialise.
        String* idx = operandReg((IROperand*)n.ops().get((u32)1),
                                 String.withCString(idx64 ? "x17" : "w17"));
        String* dest = resultReg(n.res(), String.withCString("x16"));
        String* ext = String.withCString(idx64 ? "lsl" : (sgn ? "sxtw" : "uxtw"));
        if (es == (u32)1) {
            if (idx64)
                _out.appendFormat("    add %s, %s, %s\n", dest.cString(), base.cString(),
                                  idx.cString());
            else
                _out.appendFormat("    add %s, %s, %s, %s\n", dest.cString(), base.cString(),
                                  idx.cString(), ext.cString());
        } else if ((es & (es - (u32)1)) == (u32)0) {
            u32 shift = (u32)0;
            for (u32 v = es; v > (u32)1; v = v >> (u32)1) shift = shift + (u32)1;
            if (shift <= (u32)4 || idx64) {
                // The extended-register form's shift field only reaches 4 (×16);
                // the X-index lsl form reaches 63, so it never splits.
                _out.appendFormat("    add %s, %s, %s, %s #%lu\n", dest.cString(),
                                  base.cString(), idx.cString(), ext.cString(), shift);
            } else {
                _out.appendFormat("    %s x17, %s\n", ext.cString(), idx.cString());
                _out.appendFormat("    add %s, %s, x17, lsl #%lu\n", dest.cString(),
                                  base.cString(), shift);
            }
        } else {
            // A non-power-of-two stride needs a multiply.
            if (idx64)
                _out.appendFormat("    mov x17, %s\n", idx.cString());
            else
                _out.appendFormat("    %s x17, %s\n", ext.cString(), idx.cString());
            _out.appendFormat("    mov x15, #%lu\n", es);
            _out.appendFormat("    madd %s, x17, x15, %s\n", dest.cString(), base.cString());
        }
        storeReg(dest, n.res());
    }

    void emitIntToPtr(IRInsn* n)
    {
        if (n.ops().count() < (u32)1 || n.res() == (IRValue*)0) { unsupported(n.op()); return; }
        // The result is the full 64-bit pointer (bug 360). A 64-bit source is
        // read whole. A narrower one is read 32-bit, because its slot's upper
        // four bytes are stale, and then extended as its signedness says: a
        // signed source is sign-extended, an unsigned one zero-extended (a
        // write to w<n> clears the top half of x<n>). The Map/Set sentinels
        // `(pointer)0` and `(pointer)1` are small integers and come out as 0
        // and 1 either way.
        //
        // A USE goes through loadValue, NOT materialise. materialise rebuilds
        // a constant rather than fetching it — worth it for a call argument,
        // where the alternative is a copy into the argument register — but
        // here the value already has a home and reading it is one instruction
        // against two. The original takes the same branch; taking the other
        // one made every file in arm64-diff differ (bug 222).
        IROperand* a0 = (IROperand*)n.ops().get((u32)0);
        String* st = a0.kind() == (u8)OPK_USE && a0.val() != (IRValue*)0
                   ? a0.val().ty() : a0.ty();
        bool full = width(st) >= (u32)8;
        String* r = String.withCString(full ? "x16" : "w16");
        if (a0.kind() == (u8)OPK_USE)
            loadValue(a0.val(), r);
        else
            materialise(a0, r);
        if (!full && st != (String*)0) {
            if (IRType.is(st, tyI8))
                _out.appendCString("    sxtb x16, w16\n");
            else if (IRType.is(st, tyI16))
                _out.appendCString("    sxth x16, w16\n");
            else if (IRType.is(st, tyI32))
                _out.appendCString("    sxtw x16, w16\n");
            else if (IRType.is(st, tyU8) || IRType.is(st, tyBool))
                _out.appendCString("    uxtb w16, w16\n");
            else if (IRType.is(st, tyU16))
                _out.appendCString("    uxth w16, w16\n");
        }
        storeReg(String.withCString("x16"), n.res());
    }

    void emitPtrToInt(IRInsn* n)
    {
        if (n.res() == (IRValue*)0) return;              // no result: nothing to compute
        if (n.ops().count() < (u32)1) { unsupported(n.op()); return; }
        materialise((IROperand*)n.ops().get((u32)0), String.withCString("x16"));
        String* d = String.withCString(needsXReg(n.res().ty()) ? "x16" : "w16");
        // Canonicalise to the result width: `(u16)ptr` keeps only the low 16
        // bits. Without this the result is the full low 32, which is usually
        // hidden by a call or parameter boundary re-canonicalising — but when
        // the value is consumed directly the high bits make an equal pair
        // miscompare.
        canonicalise(d, n.res().ty());
        storeReg(d, n.res());
    }

    // ── Comparison ───────────────────────────────────────────────────────
    static String* condString(String* pred)
    {
        if (pred == (String*)0) return String.withCString("eq");
        if (pred.equals(String.withCString("EQ")))  return String.withCString("eq");
        if (pred.equals(String.withCString("NE")))  return String.withCString("ne");
        if (pred.equals(String.withCString("SLT"))) return String.withCString("lt");
        if (pred.equals(String.withCString("SGT"))) return String.withCString("gt");
        if (pred.equals(String.withCString("SLE"))) return String.withCString("le");
        if (pred.equals(String.withCString("SGE"))) return String.withCString("ge");
        if (pred.equals(String.withCString("ULT"))) return String.withCString("lo");
        if (pred.equals(String.withCString("UGT"))) return String.withCString("hi");
        if (pred.equals(String.withCString("ULE"))) return String.withCString("ls");
        if (pred.equals(String.withCString("UGE"))) return String.withCString("hs");
        return (String*)0;
    }

    static String* negatePred(String* p)
    {
        if (p.equals(String.withCString("EQ")))  return String.withCString("NE");
        if (p.equals(String.withCString("NE")))  return String.withCString("EQ");
        if (p.equals(String.withCString("SLT"))) return String.withCString("SGE");
        if (p.equals(String.withCString("SGE"))) return String.withCString("SLT");
        if (p.equals(String.withCString("SGT"))) return String.withCString("SLE");
        if (p.equals(String.withCString("SLE"))) return String.withCString("SGT");
        if (p.equals(String.withCString("ULT"))) return String.withCString("UGE");
        if (p.equals(String.withCString("UGE"))) return String.withCString("ULT");
        if (p.equals(String.withCString("UGT"))) return String.withCString("ULE");
        if (p.equals(String.withCString("ULE"))) return String.withCString("UGT");
        return p;
    }

    // The type an operand reads as: a use's value type, else the type the
    // immediate was spelled with.
    static String* opType(IROperand* o)
    {
        if (o.kind() == (u8)OPK_USE) return o.val() == (IRValue*)0 ? (String*)0 : o.val().ty();
        return o.ty();
    }

    // Emit the `cmp` that sets the flags and return its condition string.
    // Shared by the standalone ICmp (→ cset) and the fused CondBranch
    // (→ b.<cond>).
    String* emitCompare(IRInsn* n)
    {
        IROperand* o0 = (IROperand*)n.ops().get((u32)0);
        IROperand* o1 = (IROperand*)n.ops().get((u32)1);
        String* t0 = opType(o0);
        String* t1 = opType(o1);
        // Pointers are 8 bytes here, so comparing them through w-registers
        // would truncate to the low word and two distinct heap pointers whose
        // low halves collide would read equal.
        if (needsXReg(t0) || needsXReg(t1)) {
            materialise(o0, String.withCString("x16"));
            materialise(o1, String.withCString("x17"));
            _out.appendCString("    cmp x16, x17\n");
            return condString(n.pred());
        }
        // A small constant right-hand side folds into `cmp r, #imm`, eliding
        // the `mov` that would otherwise feed the compare — this sits on the
        // loop-control path that gates every back edge.
        i32 k = (i32)0;
        i32 ksh = (i32)0;
        if (!imm12Operand(o1, &k) && imm12Shifted(o1, &ksh)) {
            String* r0s = operandReg(o0, String.withCString("w16"));
            _out.appendFormat("    cmp %s, #%ld, lsl #12\n", r0s.cString(), ksh);
            return condString(n.pred());
        }
        if (imm12Operand(o1, &k)) {
            String* r0 = operandReg(o0, String.withCString("w16"));
            _out.appendFormat("    cmp %s, #%ld\n", r0.cString(), k);
            return condString(n.pred());
        }
        String* r0 = operandReg(o0, String.withCString("w16"));
        String* r1 = operandReg(o1, String.withCString("w17"));
        _out.appendFormat("    cmp %s, %s\n", r0.cString(), r1.cString());
        return condString(n.pred());
    }

    // An operand that is a 0..4095 constant — the `cmp`/`add` imm12 form.
    //
    // `v` is i64, not i32, because imm() IS i64 and the narrowing was a
    // miscompile: a constant that is zero in its low 32 bits but non-zero
    // above them — `1 << 32`, the borrow in a bignum subtract — truncated to
    // 0, passed the 0..4095 test, and folded to `add xD, xN, #0`. The addend
    // did not fail to fit; it VANISHED, silently, in code that had already
    // materialised it correctly with movz/movk. Compare in the full width and
    // narrow only after the range test has passed.
    // The `#N, lsl #12` form of the same imm12 field: add/sub/cmp take a 12-bit
    // immediate shifted left by 12, so a multiple of 4096 no wider than 24 bits
    // is still one instruction. Without it a loop bound of exactly 4096 — an
    // array length, the common case — fell off the cliff at 4095 and
    // materialised through `mov` on the loop-control path.
    bool imm12Shifted(IROperand* o, i32* out)
    {
        i64 v = (i64)0;
        if (o.kind() == (u8)OPK_IMMI) v = o.imm();
        else if (o.kind() == (u8)OPK_USE) {
            Object* d = _defOf.get((Hashable*)o.val());
            if (d == (Object*)0) return false;
            IRInsn* n = (IRInsn*)d;
            if (!n.isOp(opConst)) return false;
            if (n.ops().count() < (u32)1) return false;
            IROperand* a0 = (IROperand*)n.ops().get((u32)0);
            if (a0.kind() != (u8)OPK_IMMI) return false;
            v = a0.imm();
        } else return false;
        if (v <= (i64)4095) return false;
        if ((v & (i64)$FFF) != (i64)0) return false;
        i64 hi = v >> (i64)12;
        if (hi > (i64)4095) return false;
        out[0] = (i32)hi;
        return true;
    }

    // A shift count is narrowed by lowering, so it usually arrives as a
    // ZExt/SExt/Trunc of the literal rather than a bare Const — follow that
    // chain before giving up.
    bool shiftCountConst(IROperand* o, i32* out)
    {
        if (imm12Operand(o, out)) return true;
        IROperand* cur = o;
        for (u32 hop = (u32)0; hop < (u32)4; hop = hop + (u32)1) {
            if (cur.kind() != (u8)OPK_USE) return false;
            Object* d = _defOf.get((Hashable*)cur.val());
            if (d == (Object*)0) return false;
            IRInsn* cd = (IRInsn*)d;
            if (!cd.isOp(opZExt)
             && !cd.isOp(opSExt)
             && !cd.isOp(opTrunc)) return false;
            if (cd.ops().count() < (u32)1) return false;
            cur = (IROperand*)cd.ops().get((u32)0);
            if (imm12Operand(cur, out)) return true;
        }
        return false;
    }

    // Is `v` encodable as an AArch64 logical immediate (the and/orr/eor bitmask
    // form)? The field encodes a value repeating with some period in
    // {2,4,8,16,32,64} where one period is a rotation of a contiguous run of
    // ones. 0x0F0F0F0F is such a value, and clang emits it as
    // `eor w0, w1, #0xf0f0f0f`; this back end built it with movz/movk first.
    static bool logicalImm(u64 v, u32 width)
    {
        if (width != (u32)32 && width != (u32)64) return false;
        u64 wmask = width == (u32)64 ? ~(u64)0 : (u64)$FFFF_FFFF;
        v = v & wmask;
        if (v == (u64)0 || v == wmask) return false;
        u32 e = (u32)2;
        while (e <= width) {
            u64 emask = e == (u32)64 ? ~(u64)0 : (((u64)1 << (u64)e) - (u64)1);
            u64 lo = v & emask;
            bool repeats = true;
            u32 off = e;
            while (off < width) {
                if (((v >> (u64)off) & emask) != lo) repeats = false;
                off = off + e;
            }
            if (repeats && lo != (u64)0 && lo != emask) {
                u32 tz = (u32)0;
                while (((lo >> (u64)tz) & (u64)1) == (u64)0) tz = tz + (u32)1;
                u64 rot = ((lo >> (u64)tz) | (lo << (u64)(e - tz))) & emask;
                if (((rot + (u64)1) & rot) == (u64)0) return true;
            }
            e = e << (u32)1;
        }
        return false;
    }

    bool imm12Operand(IROperand* o, i32* out)
    {
        i64 v = (i64)0;
        if (o.kind() == (u8)OPK_IMMI) {
            v = o.imm();
        } else if (o.kind() == (u8)OPK_USE) {
            Object* d = _defOf.get((Hashable*)o.val());
            if (d == (Object*)0) return false;
            IRInsn* n = (IRInsn*)d;
            if (!n.isOp(opConst)) return false;
            if (n.ops().count() < (u32)1) return false;
            IROperand* a0 = (IROperand*)n.ops().get((u32)0);
            if (a0.kind() != (u8)OPK_IMMI) return false;
            v = a0.imm();
        } else {
            return false;
        }
        if (v < (i64)0 || v > (i64)4095) return false;
        *out = (i32)v;
        return true;
    }

    void emitICmp(IRInsn* n)
    {
        if (n.res() == (IRValue*)0 || n.ops().count() < (u32)2) { unsupported(n.op()); return; }
        String* cond = emitCompare(n);
        if (cond == (String*)0) { unsupported(String.withCString("ICmp:pred")); return; }
        String* d = resultReg(n.res(), String.withCString("w16"));
        _out.appendFormat("    cset %s, %s\n", d.cString(), cond.cString());
        // The result is Bool — already 0/1, so no canonicalisation.
        storeReg(d, n.res());
    }

    // cond ? t : f. The register width follows the value type: a pointer
    // selected through w-registers would have its address truncated.
    // An operand into a specific FP register. A use is loaded straight there; a
    // constant has no FP immediate form on AArch64, so it goes through a GP
    // scratch and `fmov`. Mirrors the original's loadFPOperand: same scratch
    // (x14/w14), same order, so the two back ends emit the same text.
    void loadFPOperand(IROperand* o, String* reg, bool dbl)
    {
        if (o.kind() == (u8)OPK_USE) { loadValue(o.val(), reg); return; }
        String* gp = String.withCString(dbl ? "x14" : "w14");
        materialise(o, gp);
        _out.appendFormat("    fmov %s, %s\n", reg.cString(), gp.cString());
    }

    // The scratch a branch or select condition is tested in: x16 for a pointer
    // or a 64-bit integer, w16 otherwise. A condition is true when ANY of its
    // bits is set, so a 64-bit one tested in w16 read `1 << 32`, or a pointer
    // whose low 32 bits are zero, as false (bug 293).
    static String* condReg(IROperand* c)
    {
        return String.withCString(needsXReg(opType(c)) ? "x16" : "w16");
    }

    void emitSelect(IRInsn* n)
    {
        if (n.res() == (IRValue*)0 || n.ops().count() < (u32)3) { unsupported(n.op()); return; }
        String* ty = n.res().ty();
        // A float/double Select needs the FP bank and `fcsel` — the integer path
        // below would `csel` into a `d` register, which is not a legal
        // instruction. If-conversion turns `if (x < 0.0) x = -x;` into one of
        // these, so ANY float code with a conditional reaches here: this single
        // refusal was 71 of the 74 failures in the first corpus sweep run
        // through the xc compiler.
        if (CgCommon.isFloatTy(ty)) {
            bool dbl = IRType.is(ty, tyF64);
            // d16/d17 ONLY. d15 was the second operand's scratch here, and
            // d15 is in the FP HOME pool (d8-d15) — so an F64 Select quietly
            // clobbered whatever value was homed there. Three values fit in
            // two registers because fcsel reads both operands before writing:
            // op2 loads into d16 and the result lands on top of it.
            String* f1 = fregName((u32)17, ty);
            String* f2 = fregName((u32)16, ty);
            String* f0 = fregName((u32)16, ty);
            // Both candidates already in registers: fcsel takes any two FP
            // registers and reads BOTH before writing, so nothing is staged —
            // read them where they are and select into the result's home. The
            // old form copied both through the fixed s16/s17 scratch and moved
            // the result out: three fmov per select, 16 selects in perlin's
            // octave body, most of the 73 extra instructions its inner loop
            // carried against clang's (the reference explains). An operand that
            // is not in a register keeps the old path, which owns the scratch
            // and knows the FP immediate forms.
            IROperand* q1 = (IROperand*)n.ops().get((u32)1);
            IROperand* q2 = (IROperand*)n.ops().get((u32)2);
            String* h1 = (String*)0;
            String* h2 = (String*)0;
            if (q1.kind() == (u8)OPK_USE && q1.val() != (IRValue*)0) {
                Object* ho = _home.get((Hashable*)q1.val());
                if (ho != (Object*)0) h1 = homeView((String*)ho, q1.val().ty());
            }
            if (q2.kind() == (u8)OPK_USE && q2.val() != (IRValue*)0) {
                Object* ho = _home.get((Hashable*)q2.val());
                if (ho != (Object*)0) h2 = homeView((String*)ho, q2.val().ty());
            }
            bool inPlace = h1 != (String*)0 && h2 != (String*)0;
            // A fused comparison is emitted HERE and the fcsel reads its flags:
            // no cset at the comparison, no `cmp reg,#0` here. The operand loads
            // below are movz/movk/ldr/fmov, none of which touch the flags.
            String* fcond = fusedCond((IROperand*)n.ops().get((u32)0));
            if (fcond != (String*)0) {
                if (inPlace) {
                    String* z0 = resultReg(n.res(), f0);
                    _out.appendFormat("    fcsel %s, %s, %s, %s\n",
                                      z0.cString(), h1.cString(), h2.cString(), fcond.cString());
                    storeReg(z0, n.res());
                    return;
                }
                loadFPOperand((IROperand*)n.ops().get((u32)1), f1, dbl);
                loadFPOperand((IROperand*)n.ops().get((u32)2), f2, dbl);
                _out.appendFormat("    fcsel %s, %s, %s, %s\n",
                                  f0.cString(), f1.cString(), f2.cString(), fcond.cString());
                storeReg(f0, n.res());
                return;
            }
            String* cr = condReg((IROperand*)n.ops().get((u32)0));
            materialise((IROperand*)n.ops().get((u32)0), cr);
            if (inPlace) {
                String* z0 = resultReg(n.res(), f0);
                _out.appendFormat("    cmp %s, #0\n", cr.cString());
                _out.appendFormat("    fcsel %s, %s, %s, ne\n",
                                  z0.cString(), h1.cString(), h2.cString());
                storeReg(z0, n.res());
                return;
            }
            loadFPOperand((IROperand*)n.ops().get((u32)1), f1, dbl);
            loadFPOperand((IROperand*)n.ops().get((u32)2), f2, dbl);
            _out.appendFormat("    cmp %s, #0\n", cr.cString());
            _out.appendFormat("    fcsel %s, %s, %s, ne\n",
                              f0.cString(), f1.cString(), f2.cString());
            storeReg(f0, n.res());
            return;
        }
        bool x = needsXReg(ty);
        // As for the FP select above: a fused comparison is emitted here and the
        // csel reads its flags directly.
        String* icond = fusedCond((IROperand*)n.ops().get((u32)0));
        if (icond != (String*)0) {
            String* q1 = operandReg((IROperand*)n.ops().get((u32)1),
                                    String.withCString(x ? "x17" : "w17"));
            String* q2 = operandReg((IROperand*)n.ops().get((u32)2),
                                    String.withCString(x ? "x15" : "w15"));
            String* q0 = resultReg(n.res(), String.withCString(x ? "x16" : "w16"));
            _out.appendFormat("    csel %s, %s, %s, %s\n", q0.cString(), q1.cString(), q2.cString(),
                              icond.cString());
            canonicalise(q0, ty);
            storeReg(q0, n.res());
            return;
        }
        String* cr = condReg((IROperand*)n.ops().get((u32)0));
        materialise((IROperand*)n.ops().get((u32)0), cr);
        String* r1 = operandReg((IROperand*)n.ops().get((u32)1),
                                String.withCString(x ? "x17" : "w17"));
        String* r2 = operandReg((IROperand*)n.ops().get((u32)2),
                                String.withCString(x ? "x15" : "w15"));
        _out.appendFormat("    cmp %s, #0\n", cr.cString());
        String* r0 = resultReg(n.res(), String.withCString(x ? "x16" : "w16"));
        _out.appendFormat("    csel %s, %s, %s, ne\n", r0.cString(), r1.cString(), r2.cString());
        canonicalise(r0, ty);
        storeReg(r0, n.res());
    }

    // ── C++ exception handlers (C/C++ input, option (a) phase 2) ─────────
    // A function with landing pads gets its LSDA: the call-site table (each
    // Invoke's call and its pad, the rest of the function with none, so a
    // call there passes an exception on), the action table (each pad's
    // clauses, a catch's type index or 0 for a cleanup, chained) and the type
    // table (the typeinfo each catch names, 0 for catch (...)), written as
    // .xc_lsda directives the assembler turns into bytes once the labels are
    // placed. A filter (a dynamic exception specification, #983) is a list of
    // type indices ending in 0 in the exception-spec table after the type
    // table, and its record's value is -(1 + the list's offset there). The
    // personality is __gxx_personality_v0, named by the CIE.
    Array* _ehSites;    // String@ quads: begin label, end label, pad label, action index
    Array* _ehTypes;    // String@ typeinfo symbols ("0" for catch-all), index i+1
    Map* _ehPadAction;  // pad block name -> Number(action index, 1-based; 0 for none)
    String* _ehActions; // the action table as hex bytes
    String* _ehSpecs;   // the exception-spec table as hex bytes
    Map* _ehSelOf;      // a LandingPad -> the EhSelector right after it (emitLandingPad)
    Map* _ehSelDone;    // EhSelectors already copied with their LandingPad
    u32 _ehN;

    static void slebInto(String* hex, i64 v)
    {
        bool more = true;
        while (more) {
            u32 b = (u32)(v & (i64)$7F);
            v = v >> (i64)7;
            if ((v == (i64)0 && (b & (u32)$40) == (u32)0) || (v == (i64)-1 && (b & (u32)$40) != (u32)0)) more = false;
            else b = b | (u32)$80;
            hex.appendFormat("%02x", b);
        }
    }

    static void ulebHexInto(String* hex, u32 v)
    {
        while (true) {
            u32 b = v & (u32)$7F;
            v = v >> (u32)7;
            if (v == (u32)0) { hex.appendFormat("%02x", b); return; }
            hex.appendFormat("%02x", b | (u32)$80);
        }
    }

    // A clause's typeinfo as a 1-based type-table index ("0" for catch
    // (...)), added to the table the first time.
    u32 ehTypeIndex(IROperand* to)
    {
        String* ty = to.kind() == (u8)OPK_SYM ? to.name() : String.withCString("0");
        for (u32 t = (u32)0; t < _ehTypes.count(); t = t + (u32)1)
            if (((String*)_ehTypes.get(t)).equals(ty)) return t + (u32)1;
        _ehTypes.add((Object*)ty);
        return _ehTypes.count();
    }

    // A landing pad's exception arrives in x0 and its selector in x1, and
    // both are copied to their homes as one move: copied one after the
    // other, an exception homed in x1 overwrote the selector before it was
    // read, the catch's type test failed and the resume came back to the
    // same pad for ever (#1034). The EhSelector straight after the
    // LandingPad (as the C++ reader writes them) is done here.
    void emitLandingPad(IRInsn* n)
    {
        if (n.res() == (IRValue*)0)
            return;
        IRInsn* sel = _ehSelOf == (Map*)0 ? (IRInsn*)0 : (IRInsn*)_ehSelOf.get((Hashable*)n);
        if (sel == (IRInsn*)0 || sel.res() == (IRValue*)0) {
            storeReg(String.withCString("x0"), n.res());
            return;
        }
        _ehSelDone.set((Hashable*)sel, (Object*)sel);
        Object* lh = _home.get((Hashable*)n.res());
        Object* sh = _home.get((Hashable*)sel.res());
        bool lpIn1 = lh != (Object*)0 && (((String*)lh).equals(String.withCString("x1")) || ((String*)lh).equals(String.withCString("w1")));
        bool selIn0 = sh != (Object*)0 && (((String*)sh).equals(String.withCString("x0")) || ((String*)sh).equals(String.withCString("w0")));
        if (lpIn1 && selIn0) {
            _out.appendCString("    mov x16, x0\n");
            storeReg(String.withCString("w1"), sel.res());
            storeReg(String.withCString("x16"), n.res());
        } else if (lpIn1) {
            storeReg(String.withCString("w1"), sel.res());
            storeReg(String.withCString("x0"), n.res());
        } else {
            storeReg(String.withCString("x0"), n.res());
            storeReg(String.withCString("w1"), sel.res());
        }
    }

    // The tables a function's pads need, before its blocks are emitted (an
    // EhTypeId may come before the pad it belongs to).
    void ehPrepare(IRFunc* fn)
    {
        _ehSelOf = new Map();
        _ehSelDone = new Map();
        _ehSites = new Array();
        _ehTypes = new Array();
        _ehPadAction = new Map();
        _ehActions = new String();
        _ehSpecs = new String();
        _ehN = (u32)0;
        u32 bytes = (u32)0;
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1) {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            IRInsn* lp = (IRInsn*)0;
            for (u32 k = (u32)0; k < bb.insns().count() && lp == (IRInsn*)0; k = k + (u32)1)
                if (((IRInsn*)bb.insns().get(k)).isOp(opLandingPad))
                    lp = (IRInsn*)bb.insns().get(k);
            if (lp == (IRInsn*)0) continue;
            for (u32 k = (u32)0; k + (u32)1 < bb.insns().count(); k = k + (u32)1)
                if ((IRInsn*)bb.insns().get(k) == lp && ((IRInsn*)bb.insns().get(k + (u32)1)).isOp(opEhSelector))
                    _ehSelOf.set((Hashable*)lp, bb.insns().get(k + (u32)1));
            // Clauses: (#kind, then a typeinfo for a catch).
            Array* filters = new Array();
            u32 q = (u32)0;
            bool cleanup = false;
            while (q < lp.ops().count()) {
                IROperand* ko = (IROperand*)lp.ops().get(q);
                i64 kind = ko.imm();
                q = q + (u32)1;
                if (kind == (i64)2) { cleanup = true; continue; }
                if (q >= lp.ops().count()) break;
                if (kind == (i64)1) {
                    // filter: the count, then its typeinfos.
                    u32 nt = (u32)((IROperand*)lp.ops().get(q)).imm();
                    q = q + (u32)1;
                    u32 off = _ehSpecs.byteLength() / (u32)2;
                    for (u32 j = (u32)0; j < nt && q < lp.ops().count(); j = j + (u32)1) {
                        Arm64.ulebHexInto(_ehSpecs, ehTypeIndex((IROperand*)lp.ops().get(q)));
                        q = q + (u32)1;
                    }
                    _ehSpecs.appendCString("00");
                    filters.add((Object*)Number.with((i64)-1 - (i64)off));
                    continue;
                }
                IROperand* to = (IROperand*)lp.ops().get(q);
                q = q + (u32)1;
                filters.add((Object*)Number.with((i64)ehTypeIndex(to)));
            }
            // A cleanup's record comes last (filter 0), as clang orders them.
            if (cleanup) filters.add((Object*)Number.with((i64)0));
            if (filters.count() == (u32)0) { _ehPadAction.set((Hashable*)bb.name(), (Object*)Number.with((u32)0)); continue; }
            _ehPadAction.set((Hashable*)bb.name(), (Object*)Number.with(bytes + (u32)1));
            for (u32 r = (u32)0; r < filters.count(); r = r + (u32)1) {
                String* rec = new String();
                Arm64.slebInto(rec, ((Number*)filters.get(r)).asI64());
                // The displacement to the next record, from this field: the
                // next record starts right after it (1); 0 ends the chain.
                Arm64.slebInto(rec, r + (u32)1 < filters.count() ? (i64)1 : (i64)0);
                _ehActions.append(rec);
                bytes = bytes + rec.byteLength() / (u32)2;
            }
        }
    }

    void emitInvoke(IRInsn* n)
    {
        u32 nops = n.ops().count();
        if (nops < (u32)4) { unsupported(n.op()); return; }
        IROperand* callee = (IROperand*)n.ops().get((u32)0);
        // Through a pointer (a virtual call in a try): in x16, which no
        // argument register touches, as emitCallIndirect has it.
        bool indirect = callee.kind() != (u8)OPK_SYM;
        IROperand* normal = (IROperand*)n.ops().get(nops - (u32)2);
        IROperand* unwind = (IROperand*)n.ops().get(nops - (u32)1);
        if (normal.kind() != (u8)OPK_BLOCK || unwind.kind() != (u8)OPK_BLOCK) { unsupported(n.op()); return; }
        if (indirect)
            materialise(callee, String.withCString("x16"));
        if (!marshalArgs(n, (u32)1, nops - (u32)4, (u32)0)) return;
        bool sret = emitSretSetupIfNeeded(n);
        _ehN = _ehN + (u32)1;
        String* lb = String.withFormat("Lxceh_%s_%ub", _fn.name().cString(), _ehN);
        String* le = String.withFormat("Lxceh_%s_%ue", _fn.name().cString(), _ehN);
        if (indirect)
            _out.appendFormat("%s:\n    blr x16\n%s:\n", lb.cString(), le.cString());
        else
            _out.appendFormat("%s:\n    bl _%s\n%s:\n", lb.cString(), callee.name().cString(), le.cString());
        Object* act = _ehPadAction != (Map*)0 ? _ehPadAction.get((Hashable*)unwind.blk().name()) : (Object*)0;
        _ehSites.add((Object*)lb);
        _ehSites.add((Object*)le);
        _ehSites.add((Object*)blockLabel(unwind.blk()));
        _ehSites.add((Object*)Number.with(act != (Object*)0 ? ((Number*)act).asU32() : (u32)0));
        captureResult(n, sret);
        emitPhiCopies(_bb, normal.blk());
        _out.appendFormat("    b %s\n", blockLabel(normal.blk()).cString());
    }

    void emitResume(IRInsn* n)
    {
        if (n.ops().count() < (u32)1) { unsupported(n.op()); return; }
        String* r = operandReg((IROperand*)n.ops().get((u32)0), String.withCString("x0"));
        if (!r.equals(String.withCString("x0")))
            _out.appendFormat("    mov x0, %s\n", r.cString());
        _out.appendCString("    bl __Unwind_Resume\n    brk #1\n");
    }

    void emitEhTypeId(IRInsn* n)
    {
        IROperand* t = n.ops().count() > (u32)0 ? (IROperand*)n.ops().get((u32)0) : (IROperand*)0;
        u32 idx = (u32)0;
        for (u32 i = (u32)0; t != (IROperand*)0 && _ehTypes != (Array*)0 && i < _ehTypes.count(); i = i + (u32)1)
            if (((String*)_ehTypes.get(i)).equals(t.name())) idx = i + (u32)1;
        if (idx == (u32)0) { unsupported(String.withCString("EhTypeId:unknown type")); return; }
        String* d = resultReg(n.res(), String.withCString("w16"));
        _out.appendFormat("    mov %s, #%u\n", d.cString(), idx);
        storeReg(d, n.res());
    }

    // The LSDA directives, after the function's last instruction.
    void ehFinish(void)
    {
        if (_ehSites == (Array*)0 || _ehSites.count() == (u32)0) return;
        _out.appendFormat("Lxceh_%s_end:\n", _fn.name().cString());
        _out.appendFormat("    .xc_lsda_begin _%s Lxceh_%s_end\n", _fn.name().cString(), _fn.name().cString());
        for (u32 i = (u32)0; i + (u32)3 < _ehSites.count(); i = i + (u32)4)
            _out.appendFormat("    .xc_lsda_cs %s %s %s %u\n", ((String*)_ehSites.get(i)).cString(),
                              ((String*)_ehSites.get(i + (u32)1)).cString(), ((String*)_ehSites.get(i + (u32)2)).cString(),
                              ((Number*)_ehSites.get(i + (u32)3)).asU32());
        if (_ehActions.byteLength() > (u32)0)
            _out.appendFormat("    .xc_lsda_actions %s\n", _ehActions.cString());
        if (_ehSpecs != (String*)0 && _ehSpecs.byteLength() > (u32)0)
            _out.appendFormat("    .xc_lsda_specs %s\n", _ehSpecs.cString());
        // In the assembly's spelling (Mach-O's leading underscore, which an
        // ELF row's text loses as every symbol's does); "0" for catch (...).
        for (u32 i = (u32)0; i < _ehTypes.count(); i = i + (u32)1) {
            String* t = (String*)_ehTypes.get(i);
            _out.appendFormat(t.equals(String.withCString("0")) ? "    .xc_lsda_type %s\n" : "    .xc_lsda_type _%s\n", t.cString());
        }
        _out.appendCString("    .xc_lsda_end\n");
        _ehSites = (Array*)0;
    }

    // ── Branches ─────────────────────────────────────────────────────────
    String* blockLabel(IRBlock* b)
    {
        String* s = String.withCString("L");
        s.append(_fn.name());
        s.appendCString("_");
        s.append(b.name());
        return s;
    }

    void emitBranch(IRInsn* n)
    {
        if (n.ops().count() < (u32)1) { unsupported(n.op()); return; }
        IROperand* t = (IROperand*)n.ops().get((u32)0);
        if (t.kind() != (u8)OPK_BLOCK) { unsupported(n.op()); return; }
        emitPhiCopies(_bb, t.blk());
        _out.appendFormat("    b %s\n", blockLabel(t.blk()).cString());
    }

    void emitCondBranch(IRInsn* n)
    {
        if (n.ops().count() < (u32)3) { unsupported(n.op()); return; }
        IROperand* c = (IROperand*)n.ops().get((u32)0);
        IRBlock* t = ((IROperand*)n.ops().get((u32)1)).blk();
        IRBlock* f = ((IROperand*)n.ops().get((u32)2)).blk();
        // The same for `||` (computeAddrFold decided it): each comparison jumps
        // to the TRUE edge on its own condition, and the FALSE path - reached
        // from both - runs its copies once, on its own stub.
        if (c.kind() == (u8)OPK_USE && c.val() != (IRValue*)0 && inMap(_fusedOrs, c.val())) {
            Array* both = (Array*)_fusedOrs.get((Hashable*)c.val());
            u32 lbl = _labelCounter;
            _labelCounter = _labelCounter + (u32)1;
            String* LO1 = labelFor(String.withCString("so1"), lbl);
            String* LO2 = labelFor(String.withCString("so2"), lbl);
            for (u32 k = (u32)0; k < (u32)2; k = k + (u32)1) {
                IRInsn* d = (IRInsn*)both.get(k);
                String* cc = d.isOp(opFCmp) ? emitCompareF(d) : emitCompare(d);
                _out.appendFormat("    b.%s %s\n", cc.cString(),
                                  (k == (u32)0 ? LO1 : LO2).cString());
            }
            emitPhiCopies(_bb, f);
            _out.appendFormat("    b %s\n", blockLabel(f).cString());
            _out.appendFormat("%s:\n", LO1.cString());
            emitPhiCopies(_bb, t);
            _out.appendFormat("    b %s\n", blockLabel(t).cString());
            _out.appendFormat("%s:\n", LO2.cString());
            emitPhiCopies(_bb, t);
            _out.appendFormat("    b %s\n", blockLabel(t).cString());
            return;
        }
        // A fused short-circuit `&&` (computeAddrFold decided it): emit each
        // comparison here and jump to the FALSE edge on its inverse, so the
        // and/uxtb and the cmp #0 re-test all go, and the flag test each
        // comparison already made is the one used. The FALSE edge is reached
        // from two places, so its phi copies get their own stub and run on the
        // false path only; the hot path pays nothing.
        if (c.kind() == (u8)OPK_USE && c.val() != (IRValue*)0 && inMap(_fusedAnds, c.val())) {
            Array* both = (Array*)_fusedAnds.get((Hashable*)c.val());
            u32 lbl = _labelCounter;
            _labelCounter = _labelCounter + (u32)1;
            // Both labels from ONE counter value, as the reference does — and
            // namespaced by function, which the assembler requires.
            String* L1 = labelFor(String.withCString("sc1"), lbl);
            String* L2 = labelFor(String.withCString("sc2"), lbl);
            // The comparisons and both edges' copies are built aside first:
            // when neither edge has a copy to make, the stubs would be bare
            // jumps, so the first test goes straight to the FALSE block and the
            // second straight to the TRUE one. A loop's back edge is then one
            // conditional branch, not a conditional exit and a `b` (on a Pi 5
            // mandel_deep's vector loop runs 21 instructions, not 22, and it
            // no longer runs at two speeds by the code laid out before it).
            String* hot = _out;
            Array* cmps = new Array();
            Array* ccs = new Array();
            for (u32 k = (u32)0; k < (u32)2; k = k + (u32)1) {
                IRInsn* d = (IRInsn*)both.get(k);
                _out = String.withCString("");
                ccs.add((Object*)(d.isOp(opFCmp) ? emitCompareF(d) : emitCompare(d)));
                cmps.add((Object*)_out);
            }
            _out = String.withCString("");
            emitPhiCopies(_bb, t);
            String* tCopies = _out;
            _out = String.withCString("");
            emitPhiCopies(_bb, f);
            String* fCopies = _out;
            _out = hot;
            if (tCopies.isEmpty() && fCopies.isEmpty()) {
                _out.append((String*)cmps.get((u32)0));
                _out.appendFormat("    b.%s %s\n", invertCond((String*)ccs.get((u32)0)).cString(),
                                  blockLabel(f).cString());
                _out.append((String*)cmps.get((u32)1));
                _out.appendFormat("    b.%s %s\n", ((String*)ccs.get((u32)1)).cString(),
                                  blockLabel(t).cString());
                _out.appendFormat("    b %s\n", blockLabel(f).cString());
                return;
            }
            for (u32 k = (u32)0; k < (u32)2; k = k + (u32)1) {
                _out.append((String*)cmps.get(k));
                _out.appendFormat("    b.%s %s\n", invertCond((String*)ccs.get(k)).cString(),
                                  (k == (u32)0 ? L1 : L2).cString());
            }
            _out.append(tCopies);
            _out.appendFormat("    b %s\n", blockLabel(t).cString());
            _out.appendFormat("%s:\n", L1.cString());
            _out.append(fCopies);
            _out.appendFormat("    b %s\n", blockLabel(f).cString());
            _out.appendFormat("%s:\n", L2.cString());
            emitPhiCopies(_bb, f);
            _out.appendFormat("    b %s\n", blockLabel(f).cString());
            return;
        }
        // Fused: the condition is a single-use ICmp from this block. Emit the
        // cmp (setting the flags) and branch on the condition directly, skipping
        // the materialised 0/1 bool and its cbnz. The cmp runs FIRST; the phi
        // copies are movs and loads, which do not touch the flags, so they may
        // clobber the cmp's scratch afterwards and the b.<cond> still reads
        // right.
        if (c.kind() == (u8)OPK_USE && c.val() != (IRValue*)0 && inMap(_fusedCmps, c.val())) {
            IRInsn* icmp = (IRInsn*)_fusedCmps.get((Hashable*)c.val());
            // A float compare: `fcmp`, then the branch on its condition, the
            // inverse (where needed) by condition code, which is exact for
            // the unordered case too (mi/pl, ls/hi, gt/le, ge/lt).
            if (icmp.isOp(opFCmp)) {
                String* fc = emitCompareF(icmp);
                if (takenPhiClobbersFallSrc(t, f, _bb)) {
                    String* lf = labelFor(String.withCString("pc"), _labelCounter);
                    _labelCounter = _labelCounter + (u32)1;
                    _out.appendFormat("    b.%s %s\n", invertCond(fc).cString(), lf.cString());
                    emitPhiCopies(_bb, t);
                    _out.appendFormat("    b %s\n", blockLabel(t).cString());
                    _out.appendFormat("%s:\n", lf.cString());
                    emitPhiCopies(_bb, f);
                    _out.appendFormat("    b %s\n", blockLabel(f).cString());
                    return;
                }
                emitPhiCopies(_bb, t);
                _out.appendFormat("    b.%s %s\n", fc.cString(), blockLabel(t).cString());
                emitPhiCopies(_bb, f);
                _out.appendFormat("    b %s\n", blockLabel(f).cString());
                return;
            }
            String* btCond = (String*)0;
            if (_bitTests != (Map*)0 && inMap(_bitTests, c.val())) {
                IRInsn* an = (IRInsn*)_bitTests.get((Hashable*)c.val());
                i32 k = (i32)-1;
                IROperand* x = (IROperand*)0;
                for (u32 q = (u32)0; q < (u32)2; q = q + (u32)1) {
                    i32 kk = powerOfTwoBit((IROperand*)an.ops().get(q));
                    if (kk >= (i32)0 && k < (i32)0) { k = kk; x = (IROperand*)an.ops().get((u32)1 - q); }
                }
                bool eq = icmp.pred().equals(String.withCString("EQ"));
                if (!phiCopiesNeeded(t, _bb) && !phiCopiesNeeded(f, _bb)) {
                    String* reg = operandReg(x, String.withCString(needsXReg(opType(x)) ? "x16" : "w16"));
                    _out.appendFormat("    %s %s, #%d, %s\n", eq ? "tbz" : "tbnz", reg.cString(), k,
                                      blockLabel(t).cString());
                    _out.appendFormat("    b %s\n", blockLabel(f).cString());
                    return;
                }
                // An arm that rejoins: the join's copies go first, then the
                // inverse test to the join, when x has a register those copies
                // do not write.
                Object* xh = _home.get((Hashable*)x.val());
                if (xh != (Object*)0 && t == _nextBB && t != (IRBlock*)0 && !phiCopiesNeeded(t, _bb)
                    && armRejoins(t, f, _bb) && !copiesWrite(f, (String*)xh)) {
                    emitPhiCopies(_bb, f);
                    _out.appendFormat("    %s %s, #%d, %s\n", eq ? "tbnz" : "tbz",
                                      homeView((String*)xh, opType(x)).cString(), k, blockLabel(f).cString());
                    return;
                }
                // Otherwise the flags: tst, and the branch below as for a cmp.
                String* tr = operandReg(x, String.withCString(needsXReg(opType(x)) ? "x16" : "w16"));
                _out.appendFormat("    tst %s, #%lu\n", tr.cString(), (u64)1 << (u64)k);
                btCond = condString(icmp.pred());
            }
            // `x == 0` / `x != 0` becomes cbz/cbnz directly, eliding the cmp #0
            // that gates the branch — the hot loop-control and null-check path.
            // Only when NEITHER out-edge needs phi copies: cbz reads a register
            // rather than the flags, so an intervening copy could clobber the
            // operand.
            IROperand* zval = btCond != (String*)0 ? (IROperand*)0 : icmpZeroTestValue(icmp);
            if (zval != (IROperand*)0
             && !phiCopiesNeeded(t, _bb) && !phiCopiesNeeded(f, _bb)) {
                String* vt = opType(zval);
                String* reg = operandReg(zval, String.withCString(needsXReg(vt) ? "x16" : "w16"));
                bool eq = icmpZeroIsEq(icmp);
                _out.appendFormat("    %s %s, %s\n", eq ? "cbz" : "cbnz", reg.cString(),
                                  blockLabel(t).cString());
                _out.appendFormat("    b %s\n", blockLabel(f).cString());
                return;
            }
            // A zero test whose other edge leaves the loop through a cold stub
            // (below): cbz/cbnz to the stub, which makes the copies after the
            // branch has read the register, so no cmp #0 (sort_small's
            // rotated `j > 0` on the Pi 5, 8 instructions an iteration to 7).
            if (zval != (IROperand*)0 && t == _nextBB && t != (IRBlock*)0 && !phiCopiesNeeded(t, _bb)
                && phiCopiesNeeded(f, _bb) && !takenPhiClobbersFallSrc(t, f, _bb) && !armRejoins(t, f, _bb)
                && edgeLeavesLoop(_bb, f)) {
                String* vt = opType(zval);
                String* reg = operandReg(zval, String.withCString(needsXReg(vt) ? "x16" : "w16"));
                String* ls = labelFor(String.withCString("cold"), _labelCounter);
                _labelCounter = _labelCounter + (u32)1;
                // The branch is to f, taken when the test fails.
                _out.appendFormat("    %s %s, %s\n", icmpZeroIsEq(icmp) ? "cbnz" : "cbz", reg.cString(), ls.cString());
                String* hot = _out;
                _out = String.withCString("");
                _out.appendFormat("%s:\n", ls.cString());
                emitPhiCopies(_bb, f);
                _out.appendFormat("    b %s\n", blockLabel(f).cString());
                _coldStubs.append(_out);
                _out = hot;
                return;
            }
            String* cond = btCond != (String*)0 ? btCond : emitCompare(icmp);
            if (cond == (String*)0) { unsupported(String.withCString("ICmp:pred")); return; }
            if (takenPhiClobbersFallSrc(t, f, _bb)) {
                // The taken copies would clobber a value the fall copies read,
                // so they go on the taken path only — inverted, to skip to fall.
                String* lf = labelFor(String.withCString("pc"), _labelCounter);
                _labelCounter = _labelCounter + (u32)1;
                _out.appendFormat("    b.%s %s\n",
                                  condString(negatePred(icmp.pred())).cString(), lf.cString());
                emitPhiCopies(_bb, t);
                _out.appendFormat("    b %s\n", blockLabel(t).cString());
                _out.appendFormat("%s:\n", lf.cString());
                emitPhiCopies(_bb, f);
                _out.appendFormat("    b %s\n", blockLabel(f).cString());
                return;
            }
            // The next block is an arm that rejoins the other edge's target
            // (a Select made a branch again, #22): the other edge's copies go
            // before the branch. The phi's register is its own, and the arm's
            // own copy rewrites it, so the arm falls through with no stub.
            if (t == _nextBB && t != (IRBlock*)0 && !phiCopiesNeeded(t, _bb) && phiCopiesNeeded(f, _bb)
                && armRejoins(t, f, _bb)) {
                emitPhiCopies(_bb, f);
                _out.appendFormat("    b.%s %s\n", condString(negatePred(icmp.pred())).cString(), blockLabel(f).cString());
                return;
            }
            // The taken edge is the next block and needs no copies, the other
            // edge does: branch out on the inverse to a stub that makes them,
            // and fall through. A rotated loop's back edge is then the only
            // branch it takes (sort_small's insertion loop on the Pi 5).
            if (t == _nextBB && t != (IRBlock*)0 && !phiCopiesNeeded(t, _bb) && phiCopiesNeeded(f, _bb)
                && edgeLeavesLoop(_bb, f)) {
                String* ls = labelFor(String.withCString("cold"), _labelCounter);
                _labelCounter = _labelCounter + (u32)1;
                _out.appendFormat("    b.%s %s\n", condString(negatePred(icmp.pred())).cString(), ls.cString());
                String* hot = _out;
                _out = String.withCString("");
                _out.appendFormat("%s:\n", ls.cString());
                emitPhiCopies(_bb, f);
                _out.appendFormat("    b %s\n", blockLabel(f).cString());
                _coldStubs.append(_out);
                _out = hot;
                return;
            }
            emitPhiCopies(_bb, t);
            _out.appendFormat("    b.%s %s\n", cond.cString(), blockLabel(t).cString());
            emitPhiCopies(_bb, f);
            _out.appendFormat("    b %s\n", blockLabel(f).cString());
            return;
        }
        // The taken-edge phi copies use w16/w17 as scratch, so they run BEFORE
        // the condition is materialised — otherwise a copy clobbers w16 and the
        // cbnz tests a stale value. Doing them unconditionally is safe unless a
        // taken-edge copy DESTINATION is a fall-edge copy SOURCE, in which case
        // the taken copies must run on the taken path only.
        if (takenPhiClobbersFallSrc(t, f, _bb)) {
            String* cr = condReg(c);
            materialise(c, cr);
            String* lf = labelFor(String.withCString("pc"), _labelCounter);
            _labelCounter = _labelCounter + (u32)1;
            _out.appendFormat("    cbz %s, %s\n", cr.cString(), lf.cString());
            emitPhiCopies(_bb, t);
            _out.appendFormat("    b %s\n", blockLabel(t).cString());
            _out.appendFormat("%s:\n", lf.cString());
            emitPhiCopies(_bb, f);
            _out.appendFormat("    b %s\n", blockLabel(f).cString());
            return;
        }
        emitPhiCopies(_bb, t);
        String* cr = condReg(c);
        materialise(c, cr);
        _out.appendFormat("    cbnz %s, %s\n", cr.cString(), blockLabel(t).cString());
        emitPhiCopies(_bb, f);
        _out.appendFormat("    b %s\n", blockLabel(f).cString());
    }

    // A goes only to J, has no phis, and every phi of J taking a value from
    // B takes one from A: so J's copies from B may run before B's branch, as
    // the path through A writes each of them again.
    bool armRejoins(IRBlock* a, IRBlock* j, IRBlock* b)
    {
        IRInsn* at = a.term();
        if (at == (IRInsn*)0 || !at.isOp(opBranch) || at.ops().count() < 1
            || ((IROperand*)at.ops().get((u32)0)).blk() != j || a.phis().count() != (u32)0)
            return false;
        for (u32 i = (u32)0; i < j.phis().count(); i = i + (u32)1) {
            IRInsn* ph = (IRInsn*)j.phis().get(i);
            bool fromB = false;
            bool fromA = false;
            for (u32 q = (u32)0; q + (u32)1 < ph.ops().count(); q = q + (u32)2) {
                IRBlock* pb = ((IROperand*)ph.ops().get(q)).blk();
                if (pb == b) fromB = true;
                if (pb == a) fromA = true;
            }
            if (fromB && !fromA)
                return false;
        }
        return true;
    }

    // ── Phi-edge copies ──────────────────────────────────────────────────
    //
    // A phi is realised by copies on each incoming edge, emitted just before
    // the terminator that takes it.
    void emitPhiCopies(IRBlock* from, IRBlock* to)
    {
        if (to == (IRBlock*)0) return;
        Array* phis = new Array();
        Array* srcs = new Array();
        for (u32 i = (u32)0; i < to.phis().count(); i = i + (u32)1) {
            IRInsn* phi = (IRInsn*)to.phis().get(i);
            if (!phi.isOp(opPhi)) continue;
            // A memory token orders effects and holds no value: no copy (a
            // devirtualised call's join had one, copied through the frame).
            if (phi.res() != (IRValue*)0 && isMemTy(phi.res().ty())) continue;
            // A vector phi is usually a reduction accumulator coalesced onto
            // one v-register at function-emit start (same register ⇒ no-op),
            // and must never route through the w16 scalar scratch below. But a
            // SHARED preheader incoming — one init splat feeding U accumulator
            // phis (#1198) — can coalesce with only ONE of them; the others
            // need a real full-width edge copy (orr = the v-to-v move). The
            // srcs are all the one shared register, so in-order emission
            // cannot lose a copy.
            if (phi.res() != (IRValue*)0 && isVecTy(phi.res().ty())) {
                IROperand* vsrc = phiSourceFrom(phi, from);
                if (vsrc != (IROperand*)0 && vsrc.kind() == (u8)OPK_USE) {
                    Object* dr = _vecReg.get((Hashable*)phi.res());
                    Object* sr = _vecReg.get((Hashable*)vsrc.val());
                    if (dr != (Object*)0 && sr != (Object*)0
                        && !((String*)dr).equals((String*)sr))
                        _out.appendFormat("    orr %s.16b, %s.16b, %s.16b\n",
                                          ((String*)dr).cString(),
                                          ((String*)sr).cString(),
                                          ((String*)sr).cString());
                }
                continue;
            }
            IROperand* src = phiSourceFrom(phi, from);
            if (src == (IROperand*)0) continue;
            phis.add((Object*)phi);
            srcs.add((Object*)src);
        }
        if (phis.count() == (u32)0) return;
        // The copies are a PARALLEL assignment. Emitting them in phi order
        // assumes no phi's incoming value is a SIBLING phi on the same edge,
        // and the loop unroller breaks that: an outer header gets `v <- i`
        // next to `i <- i+1`, and copying i first makes v read the NEW i.
        // So a copy whose result another pending copy reads goes last.
        Array* pending = new Array();
        for (u32 i = (u32)0; i < phis.count(); i = i + (u32)1) pending.add((Object*)phis.get(i));
        while (pending.count() > (u32)0) {
            u32 pick = (u32)$FFFF_FFFF;
            for (u32 i = (u32)0; i < phis.count() && pick == (u32)$FFFF_FFFF; i = i + (u32)1) {
                if (!isPending(pending, (IRInsn*)phis.get(i))) continue;
                IRValue* did = ((IRInsn*)phis.get(i)).res();
                bool blocked = false;
                for (u32 o = (u32)0; o < phis.count() && !blocked; o = o + (u32)1) {
                    if (o == i) continue;
                    if (!isPending(pending, (IRInsn*)phis.get(o))) continue;
                    IROperand* so = (IROperand*)srcs.get(o);
                    if (so.kind() == (u8)OPK_USE && so.val() == did) blocked = true;
                }
                if (!blocked) pick = i;
            }
            if (pick != (u32)$FFFF_FFFF) {
                emitOnePhiCopy((IRInsn*)phis.get(pick), (IROperand*)srcs.get(pick));
                removePending(pending, (IRInsn*)phis.get(pick));
                continue;
            }
            // Only cycles are left: every pending copy's destination is read
            // by exactly one other pending copy. Break one (emitPhiCycle) and
            // go round again for the next.
            Array* cyc = new Array();
            u32 first = (u32)0;
            while (!isPending(pending, (IRInsn*)phis.get(first))) first = first + (u32)1;
            u32 cur = first;
            while (true) {
                cyc.add((Object*)Number.with(cur));
                IRValue* want = ((IROperand*)srcs.get(cur)).val();
                u32 next = phis.count();
                for (u32 j = (u32)0; j < phis.count() && next == phis.count(); j = j + (u32)1)
                    if (isPending(pending, (IRInsn*)phis.get(j)) && ((IRInsn*)phis.get(j)).res() == want)
                        next = j;
                if (next == phis.count() || next == first) break;
                cur = next;
            }
            emitPhiCycle(phis, srcs, cyc);
            for (u32 k = (u32)0; k < cyc.count(); k = k + (u32)1)
                removePending(pending, (IRInsn*)phis.get(((Number*)cyc.get(k)).asU32()));
        }
    }

    // One phi-copy cycle, c0 <- c1 <- ... <- ck-1 <- c0 (copy c(i) reads the
    // destination of c(i+1)). The first destination is saved, the chain runs,
    // and the saved value goes into the last destination, so a cycle of any
    // length needs one register and sp never moves. Every member has the same
    // type. A scalar is saved in x15/w15 or d17/s17: neither is a home, and
    // emitOnePhiCopy stages through x16/d16, with x9 as the address temp for a
    // far slot. An aggregate lives in a slot and goes chunk by chunk (8, 4, 2,
    // then 1 bytes), each chunk a cycle of its own through x15 with x17
    // carrying the data and x9 the address.
    void emitPhiCycle(Array* phis, Array* srcs, Array* cyc)
    {
        u32 k = cyc.count();
        u32 last = ((Number*)cyc.get(k - (u32)1)).asU32();
        String* pty = ((IRInsn*)phis.get(last)).res().ty();
        if (isAggTy(pty)) {
            u32 sz = aggSize(layoutOf(pty));
            u32 off = (u32)0;
            off = phiCycleChunks(phis, srcs, cyc, sz, off, (u32)8, String.withCString("ldr"), String.withCString("str"), String.withCString("x"));
            off = phiCycleChunks(phis, srcs, cyc, sz, off, (u32)4, String.withCString("ldr"), String.withCString("str"), String.withCString("w"));
            off = phiCycleChunks(phis, srcs, cyc, sz, off, (u32)2, String.withCString("ldrh"), String.withCString("strh"), String.withCString("w"));
            off = phiCycleChunks(phis, srcs, cyc, sz, off, (u32)1, String.withCString("ldrb"), String.withCString("strb"), String.withCString("w"));
            return;
        }
        String* save;
        if (CgCommon.isFloatTy(pty))
            save = String.withCString(IRType.is(pty, tyF64) ? "d17" : "s17");
        else
            save = String.withCString(needsXReg(pty) ? "x15" : "w15");
        materialise((IROperand*)srcs.get(last), save);
        for (u32 i = (u32)0; i + (u32)1 < k; i = i + (u32)1) {
            u32 c = ((Number*)cyc.get(i)).asU32();
            emitOnePhiCopy((IRInsn*)phis.get(c), (IROperand*)srcs.get(c));
        }
        storeReg(save, ((IRInsn*)phis.get(last)).res());
    }

    // The `w`-byte chunks of an aggregate cycle from `off` while they fit;
    // returns the offset after them.
    u32 phiCycleChunks(Array* phis, Array* srcs, Array* cyc, u32 sz, u32 off, u32 w,
                       String* ld, String* st, String* view)
    {
        u32 k = cyc.count();
        u32 last = ((Number*)cyc.get(k - (u32)1)).asU32();
        String* save = String.withCString("");
        save.append(view);
        save.appendCString("15");
        String* data = String.withCString("");
        data.append(view);
        data.appendCString("17");
        while (sz - off >= w) {
            emitSpAddr(slotOf(((IROperand*)srcs.get(last)).val()) + off, String.withCString("x9"));
            _out.appendFormat("    %s %s, [x9]\n", ld.cString(), save.cString());
            for (u32 i = (u32)0; i + (u32)1 < k; i = i + (u32)1) {
                u32 c = ((Number*)cyc.get(i)).asU32();
                emitSpAddr(slotOf(((IROperand*)srcs.get(c)).val()) + off, String.withCString("x9"));
                _out.appendFormat("    %s %s, [x9]\n", ld.cString(), data.cString());
                emitSpAddr(slotOf(((IRInsn*)phis.get(c)).res()) + off, String.withCString("x9"));
                _out.appendFormat("    %s %s, [x9]\n", st.cString(), data.cString());
            }
            emitSpAddr(slotOf(((IRInsn*)phis.get(last)).res()) + off, String.withCString("x9"));
            _out.appendFormat("    %s %s, [x9]\n", st.cString(), save.cString());
            off = off + w;
        }
        return off;
    }

    static bool isPending(Array* pending, IRInsn* n)
    {
        for (u32 i = (u32)0; i < pending.count(); i = i + (u32)1)
            if ((IRInsn*)pending.get(i) == n) return true;
        return false;
    }

    static void removePending(Array* pending, IRInsn* n)
    {
        for (u32 i = (u32)0; i < pending.count(); i = i + (u32)1)
            if ((IRInsn*)pending.get(i) == n) { pending.removeAt(i); return; }
    }

    // A phi's incoming value on the edge from `from`, or null when there
    // isn't one — the operands are (block, value) pairs.
    static IROperand* phiSourceFrom(IRInsn* phi, IRBlock* from)
    {
        for (u32 i = (u32)0; i + (u32)1 < phi.ops().count(); i = i + (u32)2) {
            IROperand* b = (IROperand*)phi.ops().get(i);
            if (b.kind() == (u8)OPK_BLOCK && b.blk() == from)
                return (IROperand*)phi.ops().get(i + (u32)1);
        }
        return (IROperand*)0;
    }

    void emitOnePhiCopy(IRInsn* phi, IROperand* vop)
    {
        String* pty = phi.res().ty();
        // An AGGREGATE phi is a slot-to-slot copy, not a register move.
        // Aggregates are never homed, so sizing a register from the phi's type
        // falls back to a 32-bit view and copies the FIRST FOUR BYTES — an
        // 8-byte Rect through a ternary kept its x,y and zeroed its w,h.
        // Compiles clean, naturally.
        if (isAggTy(pty)) {
            if (vop.kind() != (u8)OPK_USE || vop.val() == (IRValue*)0)
                { unsupported(String.withCString("Phi:AggConst")); return; }
            emitSpAddr(slotOf(vop.val()), String.withCString("x16"));
            emitAggCopy(aggSize(layoutOf(pty)), slotOf(phi.res()), true);
            return;
        }
        bool fp = CgCommon.isFloatTy(pty);
        Object* h = _home.get((Hashable*)phi.res());
        if (h != (Object*)0 && vop.kind() == (u8)OPK_USE) {
            // Homed result and an SSA use: materialise straight into the home.
            // A narrow value a 32-bit instruction wrote copies as `mov x, x`
            // (the reference explains).
            String* dest = homeView((String*)h, pty);
            Object* sh = vop.val() != (IRValue*)0 ? _home.get((Hashable*)vop.val()) : (Object*)0;
            if (!fp && dest.hasPrefix(String.withCString("w")) && ((String*)h).hasPrefix(String.withCString("x")) &&
                sh != (Object*)0 && ((String*)sh).hasPrefix(String.withCString("x")) &&
                writesW32((IRInsn*)_defOf.get((Hashable*)vop.val()))) {
                emitMove((String*)h, (String*)sh);
                return;
            }
            loadValue(vop.val(), dest);
            return;
        }
        // Unhomed, or a constant operand (a float immediate has to build
        // through a GP register) — stage via scratch and let storeReg settle it.
        String* scratch = (fp && vop.kind() == (u8)OPK_USE)
            ? String.withCString(IRType.is(pty, tyF64) ? "d16" : "s16")
            : String.withCString(needsXReg(pty) ? "x16" : "w16");
        String* src = operandReg(vop, scratch);
        storeReg(src, phi.res());
    }

    // Whether the copies on the edge from this block to `to` write the
    // register `home`.
    bool copiesWrite(IRBlock* to, String* home)
    {
        for (u32 i = (u32)0; i < to.phis().count(); i = i + (u32)1) {
            IRInsn* phi = (IRInsn*)to.phis().get(i);
            if (phi.res() == (IRValue*)0 || isMemTy(phi.res().ty())) continue;
            if (phiSourceFrom(phi, _bb) == (IROperand*)0) continue;
            Object* h = _home.get((Hashable*)phi.res());
            if (h != (Object*)0 && sameArm64Reg((String*)h, home)) return true;
        }
        return false;
    }

    // The bit width tbz/tbnz may test in a value of this integer type, or 0.
    static u32 bitTestWidth(String* ty)
    {
        return IRType.isInt(ty) ? IRType.bytes(ty) * 8 : 0;
    }

    // The bit an integer constant 2^k sets (an immediate or a Const), or -1.
    i32 powerOfTwoBit(IROperand* o)
    {
        i32 v = (i32)0;
        if (o.kind() == (u8)OPK_IMMI) v = o.imm();
        else if (o.kind() == (u8)OPK_USE && o.val() != (IRValue*)0) {
            Object* d = _defOf.get((Hashable*)o.val());
            if (d == (Object*)0) return (i32)-1;
            IRInsn* n = (IRInsn*)d;
            if (!n.isOp(opConst) || n.res() == (IRValue*)0 || CgCommon.isFloatTy(n.res().ty())
             || n.ops().count() < (u32)1) return (i32)-1;
            IROperand* a0 = (IROperand*)n.ops().get((u32)0);
            if (a0.kind() != (u8)OPK_IMMI) return (i32)-1;
            v = a0.imm();
        } else return (i32)-1;
        if (v <= (i32)0 || (v & (v - (i32)1)) != (i32)0) return (i32)-1;
        i32 k = (i32)0;
        while (v > (i32)1) { v = v >> (i32)1; k = k + (i32)1; }
        return k;
    }

    // A bit test survives the fusions: its And is no fusion site, and its x
    // is computed (not subsumed into another instruction). The 2^k is not
    // asked: a constant folded into an immediate is never read.
    bool btStillValid(IRInsn* an)
    {
        if (_fuseKind != (Map*)0 && _fuseKind.get((Hashable*)an.res()) != (Object*)0) return false;
        for (u32 q = (u32)0; q < an.ops().count(); q = q + (u32)1) {
            IROperand* o = (IROperand*)an.ops().get(q);
            if (o.kind() != (u8)OPK_USE || o.val() == (IRValue*)0 || powerOfTwoBit(o) >= (i32)0) continue;
            if (inMap(_fusedAway, o.val()) || inMap(_foldedAddr, o.val()) || inMap(_laneSkip, o.val())) return false;
        }
        return true;
    }

    void dropBitTest(IRInsn* an)
    {
        _btAnds.remove((Hashable*)an.res());
        Array* ks = _bitTests.allKeys();
        for (u32 i = (u32)0; i < ks.count(); i = i + (u32)1)
            if (_bitTests.get((Hashable*)ks.get(i)) == (Object*)an)
                _bitTests.remove((Hashable*)ks.get(i));
    }

    // An `x == 0` / `x != 0` test (EQ/NE against an integer or pointer zero,
    // either an immediate or a use of a Const #0) returns the non-zero operand,
    // which is what cbz/cbnz tests. Null otherwise.
    IROperand* icmpZeroTestValue(IRInsn* icmp)
    {
        if (icmp == (IRInsn*)0 || icmp.ops().count() < (u32)2) return (IROperand*)0;
        String* pr = icmp.pred();
        if (pr == (String*)0) return (IROperand*)0;
        IROperand* o0 = (IROperand*)icmp.ops().get((u32)0);
        IROperand* o1 = (IROperand*)icmp.ops().get((u32)1);
        IROperand* val = (IROperand*)0;
        bool eqne = pr.equals(String.withCString("EQ")) || pr.equals(String.withCString("NE"));
        // An unsigned test against zero is one too: x > 0 and 0 < x are
        // x != 0, x <= 0 and 0 >= x are x == 0 (sort_small's `j > 0`).
        if (isZeroOperand(o1) && (eqne || pr.equals(String.withCString("UGT")) || pr.equals(String.withCString("ULE"))))
            val = o0;
        else if (isZeroOperand(o0) && (eqne || pr.equals(String.withCString("ULT")) || pr.equals(String.withCString("UGE"))))
            val = o1;
        if (val == (IROperand*)0) return (IROperand*)0;
        // cbz/cbnz are GP-register only. An ICmp never has float operands, but
        // guard anyway.
        if (CgCommon.isFloatTy(opType(val))) return (IROperand*)0;
        return val;
    }

    // The zero test icmpZeroTestValue accepted is x == 0 (cbz), not x != 0.
    bool icmpZeroIsEq(IRInsn* icmp)
    {
        String* pr = icmp.pred();
        return pr.equals(String.withCString("EQ")) || pr.equals(String.withCString("ULE")) || pr.equals(String.withCString("UGE"));
    }

    bool isZeroOperand(IROperand* o)
    {
        if (o.kind() == (u8)OPK_IMMI) return o.imm() == (i32)0;
        return isIntZeroConst(o);
    }

    // Whether branching from `from` to `target` needs edge copies at all.
    static bool phiCopiesNeeded(IRBlock* target, IRBlock* from)
    {
        if (target == (IRBlock*)0) return false;
        for (u32 i = (u32)0; i < target.phis().count(); i = i + (u32)1) {
            IRInsn* phi = (IRInsn*)target.phis().get(i);
            if (!phi.isOp(opPhi)) continue;
            if (phi.res() != (IRValue*)0 && isMemTy(phi.res().ty())) continue;
            if (phiSourceFrom(phi, from) != (IROperand*)0) return true;
        }
        return false;
    }

    // Whether a taken-edge copy DESTINATION is a fall-edge copy SOURCE. When it
    // is, emitting the taken copies unconditionally would destroy a value the
    // fall copies still read — a rotated loop's `pb_i <- i+1` back-edge copy
    // wrecking the exit edge's `last <- pb_i`.
    static bool takenPhiClobbersFallSrc(IRBlock* t, IRBlock* f, IRBlock* from)
    {
        if (t == (IRBlock*)0 || f == (IRBlock*)0) return false;
        Array* dests = new Array();
        for (u32 i = (u32)0; i < t.phis().count(); i = i + (u32)1) {
            IRInsn* phi = (IRInsn*)t.phis().get(i);
            if (!phi.isOp(opPhi) || phi.res() == (IRValue*)0) continue;
            if (phiSourceFrom(phi, from) != (IROperand*)0) dests.add((Object*)phi.res());
        }
        if (dests.count() == (u32)0) return false;
        for (u32 i = (u32)0; i < f.phis().count(); i = i + (u32)1) {
            IRInsn* phi = (IRInsn*)f.phis().get(i);
            if (!phi.isOp(opPhi)) continue;
            IROperand* src = phiSourceFrom(phi, from);
            if (src == (IROperand*)0 || src.kind() != (u8)OPK_USE) continue;
            for (u32 k = (u32)0; k < dests.count(); k = k + (u32)1)
                if ((IRValue*)dests.get(k) == src.val()) return true;
        }
        return false;
    }

    // An integer constant, then canonicalised to its own type's range — a U8
    // Const is `mov` plus `uxtb`, because the mov writes the whole register and
    // the value must read back as a byte.
    // The `fmov` immediate's text for a float: +-(16..31)/16 x 2^(-3..4), in
    // exact decimal (every one is a whole number of 1/128ths), or 0.
    static String* fpImmText(bool neg, u32 m, i32 e)
    {
        if (e < (i32)-3 || e > (i32)4) return (String*)0;
        u32 n = m << (u32)(e + (i32)3);
        String* frac = String.withFormat("%07u", (n % (u32)128) * (u32)78125);
        u32 len = frac.byteLength();
        while (len > (u32)1 && frac.byteAt(len - (u32)1) == (u8)'0') len = len - (u32)1;
        return String.withFormat("%s%u.%s", neg ? "-" : "", n / (u32)128, frac.substringBytes((u32)0, len).cString());
    }

    static String* fpImmText32(u32 b)
    {
        if ((b & (u32)$7FFFF) != (u32)0) return (String*)0;
        i32 e = (i32)((b >> (u32)23) & (u32)$FF) - (i32)127;
        return fpImmText((b >> (u32)31) != (u32)0, (u32)16 + ((b >> (u32)19) & (u32)$F), e);
    }

    // From the IR's 16-digit hex of the double's bits.
    static String* fpImmText64(String* hex)
    {
        if (hex.byteLength() != (u32)16) return (String*)0;
        u32 hi = (u32)0;
        u32 lo = (u32)0;
        for (u32 i = (u32)0; i < (u32)16; i = i + (u32)1) {
            u8 c = hex.byteAt(i);
            u32 d = c >= (u8)'a' ? (u32)(c - (u8)'a' + (u8)10) : (c >= (u8)'A' ? (u32)(c - (u8)'A' + (u8)10) : (u32)(c - (u8)'0'));
            if (i < (u32)8) hi = (hi << (u32)4) | d;
            else lo = (lo << (u32)4) | d;
        }
        if (lo != (u32)0 || (hi & (u32)$FFFF) != (u32)0) return (String*)0;
        i32 e = (i32)((hi >> (u32)20) & (u32)$7FF) - (i32)1023;
        return fpImmText((hi >> (u32)31) != (u32)0, (u32)16 + ((hi >> (u32)16) & (u32)$F), e);
    }

    void emitConst(IRInsn* n)
    {
        if (n.res() == (IRValue*)0 || n.ops().count() < (u32)1) { unsupported(String.withCString("Const")); return; }
        // A non-homed small unsigned Const is rebuilt at each use, so its slot
        // definition is dead — nothing to emit.
        i32 ignored = (i32)0;
        if (rematConst(n.res(), &ignored)) return;
        IROperand* k = (IROperand*)n.ops().get((u32)0);
        String* ty = n.res().ty();
        if (CgCommon.isFloatTy(ty)) {
            // The immediate carries the abstract value as raw IEEE-754 double
            // bits, and this target is natively IEEE, so the pattern goes
            // straight to the slot. An F32 is the double narrowed first.
            //
            // A float-typed Const can also arrive spelled as an INTEGER zero
            // (`Const #0:F32`, the zero-initialiser form); its raw bits are
            // zero, which is what the reference reads off a non-float operand.
            String* hex = k.kind() == (u8)OPK_IMMF
                ? k.fpHex() : String.withCString("0000000000000000");
            // A value homed in a float register, of the form +-(16..31)/16 x
            // 2^(-3..4) (4.0, 2.0, 0.5): one `fmov` immediate, not three
            // instructions through a general register.
            if (_home.get((Hashable*)n.res()) != (Object*)0) {
                String* fh = resultReg(n.res(), String.withCString("w16"));
                if (fh.hasPrefix(String.withCString("s")) || fh.hasPrefix(String.withCString("d"))) {
                    String* ft = IRType.is(ty, tyF64)
                        ? fpImmText64(hex) : fpImmText32(f32BitsOfDoubleHex(hex));
                    if (ft != (String*)0) {
                        _out.appendFormat("    fmov %s, #%s\n", fh.cString(), ft.cString());
                        return;
                    }
                }
            }
            if (IRType.is(ty, tyF64)) {
                emitBits64(hex, String.withCString("x16"));
                storeReg(String.withCString("x16"), n.res());
            } else {
                emitImm32(f32BitsOfDoubleHex(hex), String.withCString("w16"));
                storeReg(String.withCString("w16"), n.res());
            }
            return;
        }
        if (k.kind() != (u8)OPK_IMMI) { unsupported(String.withCString("Const:nonint")); return; }
        // The scratch is sized to the RESULT. Hardcoding w16 meant an UNHOMED
        // 64-bit constant materialised only its low half — materialise() picks
        // its 32-bit path from the register NAME — and storeReg then wrote four
        // bytes where the value is eight, so the next 8-byte load took its top
        // half from frame garbage. Invisible at -O2+, where the constant folds.
        String* dst = resultReg(n.res(), scratchName((u32)16, ty));
        materialise(k, dst);
        // A literal already inside its type's range needs no mask: the
        // arithmetic paths consult noCanon, this one used to mask
        // unconditionally, so `u16 n = 16` emitted `mov w0,#16; uxth w0,w0`.
        canonicaliseUnlessProven(dst, n.res());
        storeReg(dst, n.res());
    }

    // A 32-bit pattern into a w-register: movz, then movk for a non-zero high
    // half.
    void emitImm32(u32 bits, String* reg)
    {
        _out.appendFormat("    movz %s, #%lu\n", reg.cString(), bits & (u32)$FFFF);
        if ((bits >> (u32)16) != (u32)0)
            _out.appendFormat("    movk %s, #%lu, lsl #16\n",
                              reg.cString(), (bits >> (u32)16) & (u32)$FFFF);
    }

    // The IEEE-754 single-precision bits of a double given as 16 hex digits.
    // Done on the bit pattern rather than by arithmetic so it round-trips
    // exactly, and so a host without an f64 type still gets it right: rebias
    // the exponent by (127 - 1023) and take the top 23 mantissa bits.
    // Round-to-nearest-even, matching the C cast the original performs.
    static u32 f32BitsOfDoubleHex(String* hex)
    {
        u32 hi = (hexChunk(hex, (u32)0) << (u32)16) | hexChunk(hex, (u32)1);
        u32 lo = (hexChunk(hex, (u32)2) << (u32)16) | hexChunk(hex, (u32)3);
        u32 sign = (hi >> (u32)31) & (u32)1;
        u32 exp = (hi >> (u32)20) & (u32)$7FF;
        u32 mhi = hi & (u32)$F_FFFF;                  // top 20 mantissa bits
        if (exp == (u32)0 && mhi == (u32)0 && lo == (u32)0) return sign << (u32)31;
        if (exp == (u32)$7FF) {                       // inf / NaN
            u32 m = (mhi != (u32)0 || lo != (u32)0) ? (u32)1 : (u32)0;
            return (sign << (u32)31) | (u32)$7F80_0000 | (m << (u32)22);
        }
        i32 e = (i32)exp - (i32)1023 + (i32)127;
        if (e >= (i32)255) return (sign << (u32)31) | (u32)$7F80_0000;
        // A DENORMAL result (bug 576): the 53-bit significand 1.m shifted right
        // 30 - e places, rounded to nearest even. It was flushed to zero, so
        // `float f = 1e-40;` printed 0. Far below the smallest denormal it is 0.
        if (e <= (i32)0) {
            u32 sh = (u32)((i32)30 - e);
            if (sh >= (u32)54)
                return sign << (u32)31;
            u64 sig = ((u64)((u32)$10_0000 | mhi) << (u32)32) | (u64)lo;
            u64 dm = sig >> sh;
            u64 drest = sig & (((u64)1 << sh) - (u64)1);
            u64 dhalf = (u64)1 << (sh - (u32)1);
            if (drest > dhalf || (drest == dhalf && (dm & (u64)1) != (u64)0))
                dm = dm + (u64)1;
            // 0x800000 after rounding up is the smallest normal, encoded right.
            return (sign << (u32)31) | (u32)dm;
        }
        // 52 mantissa bits down to 23: keep the top 23, round on bit 29.
        u32 m23 = (mhi << (u32)3) | (lo >> (u32)29);
        u32 rest = lo & (u32)$1FFF_FFFF;
        u32 half = (u32)$1000_0000;
        bool up = rest > half || (rest == half && (m23 & (u32)1) != (u32)0);
        if (up) {
            m23 = m23 + (u32)1;
            if (m23 > (u32)$7F_FFFF) { m23 = (u32)0; e = e + (i32)1; }
            if (e >= (i32)255) return (sign << (u32)31) | (u32)$7F80_0000;
        }
        return (sign << (u32)31) | ((u32)e << (u32)23) | m23;
    }

    // Narrow the register to its type's range. A w-register write already
    // zero-extends to 64 bits, so only the sub-word types need masking.
    void canonicalise(String* reg, String* ty)
    {
        if (ty == (String*)0) return;
        if (IRType.is(ty, tyU8) || IRType.is(ty, tyBool))
            _out.appendFormat("    uxtb %s, %s\n", reg.cString(), reg.cString());
        else if (IRType.is(ty, tyU16))
            _out.appendFormat("    uxth %s, %s\n", reg.cString(), reg.cString());
        else if (IRType.is(ty, tyI8))
            _out.appendFormat("    sxtb %s, %s\n", reg.cString(), reg.cString());
        else if (IRType.is(ty, tyI16))
            _out.appendFormat("    sxth %s, %s\n", reg.cString(), reg.cString());
    }

    bool isHomed(IRValue* v)
    { return _home.get((Hashable*)v) != (Object*)0; }

    // The value into x0 (or s0/d0, or the aggregate convention), then the
    // epilogue. Operands are [value, memInput], the value optional — so a
    // single operand is the memory token alone and there is nothing to return.
    void emitReturn(IRInsn* n)
    {
        if (n.ops().count() > (u32)1) {
            IROperand* v = (IROperand*)n.ops().get((u32)0);
            String* ty = (v.kind() == (u8)OPK_USE && v.val() != (IRValue*)0)
                ? v.val().ty() : (String*)0;
            if (isAggTy(ty)) {
                returnAggregate(v.val(), ty);
            } else if (CgCommon.isFloatTy(ty)) {
                loadValue(v.val(), fregName((u32)0, ty));
            } else {
                materialise(v, String.withCString(needsXReg(ty) ? "x0" : "w0"));
            }
        }
        emitEpilogue();
    }

    // AAPCS: an HFA returns in v0..v(n-1); a <=16-byte aggregate in x0:x1; a
    // larger non-HFA is written through the x8 pointer the caller passed, which
    // the prologue stowed.
    void returnAggregate(IRValue* v, String* ty)
    {
        IRLayout* l = layoutOf(ty);
        bool dbl = false;
        u32 hfa = aggHFA(l, &dbl);
        if (hfa > (u32)0) {
            for (u32 k = (u32)0; k < hfa; k = k + (u32)1) {
                String* r = String.withCString(dbl ? "d" : "s");
                r.appendFormat("%lu", k);
                loadSlotOffset(v, (dbl ? (u32)8 : (u32)4) * k, r);
            }
            return;
        }
        u32 sz = aggSize(l);
        if (sz > (u32)16 && _sretSaveOffset != (u32)0) {
            _out.appendFormat("    ldr x16, %s\n",
                              spMemForOff(_sretSaveOffset, String.withCString("x16")).cString());
            emitAggCopy(sz, slotOf(v), false);
            return;
        }
        emitSpAddr(slotOf(v), String.withCString("x16"));
        _out.appendCString("    ldr x0, [x16]\n");
        if (sz > (u32)8) _out.appendCString("    ldr x1, [x16, #8]\n");
    }

    void emitEpilogue(void)
    {
        // The canary first, while sp still addresses the frame: x16 and x17
        // are the scratch pair, and the return value is already in x0/d0.
        if (_canaryOff != (u32)0) {
            _canaryN = _canaryN + (u32)1;
            _out.appendFormat("    ldr x16, %s\n", spMemForOff(_canaryOff, String.withCString("x16")).cString());
            _out.appendCString("    adrp x17, ___xt_stack_guard@PAGE\n");
            _out.appendCString("    ldr x17, [x17, ___xt_stack_guard@PAGEOFF]\n");
            _out.appendCString("    cmp x16, x17\n");
            _out.appendFormat("    b.eq L%s_canary_%lu\n", _fnName.cString(), _canaryN);
            _out.appendCString("    bl ___xt_stack_fail\n");
            _out.appendFormat("L%s_canary_%lu:\n", _fnName.cString(), _canaryN);
        }
        // The caller's DIT back (#1040, rule 6); x0/d0 hold the result.
        if (_ditOff != (u32)0) {
            _ditN = _ditN + (u32)1;
            _out.appendCString("    adrp x16, ___xt_has_dit@PAGE\n");
            _out.appendCString("    ldrb w16, [x16, ___xt_has_dit@PAGEOFF]\n");
            _out.appendFormat("    cbz w16, L%s_dit_%lu\n", _fnName.cString(), _ditN);
            _out.appendFormat("    ldr x16, %s\n", spMemForOff(_ditOff, String.withCString("x17")).cString());
            _out.appendCString("    msr DIT, x16\n");
            _out.appendFormat("L%s_dit_%lu:\n", _fnName.cString(), _ditN);
        }
        emitCalleeSaves(true);
        if (_scrubFrame) {
            // The frame zeroed before it is let go (#1605): x29/x30 read back
            // first; the result is in x0/x1/d0 and the scrub uses x16/x17. As
            // the reference.
            if (_maxOutStack <= (u32)504) {
                _out.appendFormat("    ldp x29, x30, [sp, #%lu]\n", _maxOutStack);
            } else {
                _out.appendFormat("    add x9, sp, #%lu\n", _maxOutStack);
                _out.appendCString("    ldp x29, x30, [x9]\n");
            }
            emitFrameScrub();
            emitSpAdjust(_frame, false);
        } else if (_maxOutStack == (u32)0) {
            if (_frame <= (u32)504) {
                _out.appendFormat("    ldp x29, x30, [sp], #%lu\n", _frame);
            } else {
                _out.appendCString("    ldp x29, x30, [sp]\n");
                emitSpAdjust(_frame, false);
            }
        } else {
            if (_maxOutStack <= (u32)504) {
                _out.appendFormat("    ldp x29, x30, [sp, #%lu]\n", _maxOutStack);
            } else {
                _out.appendFormat("    add x9, sp, #%lu\n", _maxOutStack);
                _out.appendCString("    ldp x29, x30, [x9]\n");
            }
            emitSpAdjust(_frame, false);
        }
        _out.appendCString("    ret\n");
    }

    // ── Register naming ──────────────────────────────────────────────────
    //
    // A home register is stored canonically (x19, d8) and VIEWED at the width
    // the value's type needs: w-form for a narrow integer, x-form for a pointer
    // or 64-bit integer, s/d for float/double. The same physical register,
    // spelled to match the access.
    String* homeView(String* canon, String* ty)
    {
        String* num = canon.substringFromByte((u32)1);
        if (canon.hasPrefix(String.withCString("d"))
         || canon.hasPrefix(String.withCString("s"))) {
            String* o = String.withCString(
                ty != (String*)0 && IRType.is(ty, tyF64) ? "d" : "s");
            o.append(num);
            return o;
        }
        String* o = String.withCString(needsXReg(ty) ? "x" : "w");
        o.append(num);
        return o;
    }

    // Which values need the 64-bit x view. Pointers and memory tokens, and
    // nothing else — the original's irTypeNeedsXReg, matched exactly. An I64
    // therefore rides a w-register here too; widening it would be a change to
    // the code generator, not to its port.
    static bool needsXReg(String* ty)
    {
        if (ty == (String*)0) return false;
        // A 64-bit integer occupies a full X register, and the arithmetic
        // mnemonics are the same at both widths — so naming the register `x`
        // is most of what i64/u64 need on this target.
        return isPtrTy(ty) || isMemTy(ty)
            || IRType.is(ty, tyI64)
            || IRType.is(ty, tyU64);
    }

    // The scratch register (16 or 17) sized to a type.
    static String* scratchName(u32 n, String* ty)
    {
        String* o = String.withCString(needsXReg(ty) ? "x" : "w");
        o.appendFormat("%lu", n);
        return o;
    }

    // Move src to dst, choosing the mnemonic from the register classes: GP to
    // GP is `mov`, anything touching an FP register is `fmov`. Identical
    // registers emit nothing.
    void emitMove(String* dst, String* src)
    {
        if (dst.equals(src)) return;
        bool dFP = dst.hasPrefix(String.withCString("s")) || dst.hasPrefix(String.withCString("d"));
        bool sFP = src.hasPrefix(String.withCString("s")) || src.hasPrefix(String.withCString("d"));
        if (dFP || sFP) { _out.appendFormat("    fmov %s, %s\n", dst.cString(), src.cString()); return; }
        // `mov x, w` and `mov w, x` are illegal. When the widths differ, move
        // in w-form: writing w<n> zero-extends into the whole of x<n>, which is
        // the right semantics both for an unsigned narrow-to-wide widen and for
        // a wide-to-narrow low-word read.
        bool dX = dst.hasPrefix(String.withCString("x"));
        bool sX = src.hasPrefix(String.withCString("x"));
        if (dX != sX) {
            String* wd = dX ? wForm(dst) : dst;
            String* ws = sX ? wForm(src) : src;
            if (wd.equals(ws)) return;
            _out.appendFormat("    mov %s, %s\n", wd.cString(), ws.cString());
            return;
        }
        _out.appendFormat("    mov %s, %s\n", dst.cString(), src.cString());
    }

    static String* wForm(String* r)
    {
        String* o = String.withCString("w");
        o.append(r.substringFromByte((u32)1));
        return o;
    }

    // The register holding an operand, without a load where possible: a homed
    // use returns its home directly and emits nothing, so an op reads it in
    // place. Anything else is materialised into `scratch`.
    String* operandReg(IROperand* op, String* scratch)
    {
        if (op.kind() == (u8)OPK_USE && op.val() != (IRValue*)0) {
            Object* h = _home.get((Hashable*)op.val());
            if (h != (Object*)0) return homeView((String*)h, op.val().ty());
        }
        materialise(op, scratch);
        return scratch;
    }

    // Where an op writes its result: its home register if it has one, so the
    // instruction lands straight in it with no store, else `scratch`, which the
    // caller then commits with storeReg.
    String* resultReg(IRValue* v, String* scratch)
    {
        Object* h = _home.get((Hashable*)v);
        if (h != (Object*)0) return homeView((String*)h, v.ty());
        return scratch;
    }

    void storeReg(String* reg, IRValue* v)
    {
        Object* h = _home.get((Hashable*)v);
        if (h != (Object*)0) { emitMove(homeView((String*)h, v.ty()), reg); return; }
        _out.appendFormat("    str %s, %s\n", reg.cString(),
                          spMemForOff(slotOf(v), reg).cString());
    }

    // Get an operand's value into a specific register.
    void materialise(IROperand* op, String* reg)
    {
        if (op.kind() == (u8)OPK_USE) {
            // A constant is cheaper to REBUILD here than to fetch. Otherwise it
            // goes wherever the allocator put it — a home register, or a frame
            // slot — and arrives by a copy, so passing three constants to a
            // call cost eight instructions in arc_alloc's hot loop: three to
            // materialise, one to mask a constant zero back into its width, and
            // four to copy them into x0-x2.
            //
            // The defining Const is still emitted if anything else reads it;
            // when nothing does, it is dead and goes the usual way.
            Object* d = _defOf.get((Hashable*)op.val());
            if (d != (Object*)0) {
                IRInsn* dn = (IRInsn*)d;
                if (dn.isOp(opConst) && dn.ops().count() >= 1
                    && ((IROperand*)dn.ops().get((u32)0)).kind() == (u8)OPK_IMMI) {
                    materialise((IROperand*)dn.ops().get((u32)0), reg);
                    return;
                }
            }
            loadValue(op.val(), reg);
            return;
        }
        if (op.kind() == (u8)OPK_IMMI) {
            i64 v = op.imm();
            // A small non-negative immediate is one `mov`; anything else is
            // built 16 bits at a time with movz/movk — through the FULL 64
            // bits, because a wide literal reaches here now.
            if (v >= (i64)0 && v <= (i64)$FFFF) {
                _out.appendFormat("    mov %s, #%ld\n", reg.cString(), (i32)v);
            } else if (reg.hasPrefix(String.withCString("x"))) {
                // An X destination takes the FULL 64 bits, built 16 at a time.
                u64 bits = (u64)v;
                _out.appendFormat("    movz %s, #%lu\n", reg.cString(),
                                  (u32)(bits & (u64)$FFFF));
                u32 sh = (u32)16;
                while (sh < (u32)64) {
                    u32 chunk = (u32)((bits >> (u64)sh) & (u64)$FFFF);
                    if (chunk != (u32)0)
                        _out.appendFormat("    movk %s, #%lu, lsl #%lu\n",
                                          reg.cString(), chunk, sh);
                    sh = sh + (u32)16;
                }
            } else {
                // A W destination has no bits above 31, so `movk w, lsl #32`
                // is not a form — only the low two chunks exist.
                u32 bits = (u32)v;
                _out.appendFormat("    movz %s, #%lu\n", reg.cString(), bits & (u32)$FFFF);
                if ((bits >> (u32)16) != (u32)0)
                    _out.appendFormat("    movk %s, #%lu, lsl #16\n",
                                      reg.cString(), (bits >> (u32)16) & (u32)$FFFF);
            }
            return;
        }
        if (op.kind() == (u8)OPK_IMMF) {
            // A float immediate is spelled by its raw bits, so it is built into
            // the x-form of the register whole — a w-form movz would drop the
            // top half of a double.
            String* xr = reg.hasPrefix(String.withCString("w")) ? xForm(reg) : reg;
            emitBits64(op.fpHex(), xr);
            return;
        }
        unsupported(String.withCString("operand"));
    }

    static String* xForm(String* r)
    {
        String* o = String.withCString("x");
        o.append(r.substringFromByte((u32)1));
        return o;
    }

    // Build a 64-bit pattern, given as 16 hex digits, via movz plus a movk per
    // non-zero 16-bit chunk. The zero chunks are skipped exactly as the
    // original does — movz has already cleared them.
    void emitBits64(String* hex, String* xr)
    {
        u32 lo = hexChunk(hex, (u32)3);
        _out.appendFormat("    movz %s, #%lu\n", xr.cString(), lo);
        for (u32 c = (u32)2; ; c = c - (u32)1) {
            u32 v = hexChunk(hex, c);
            if (v != (u32)0)
                _out.appendFormat("    movk %s, #%lu, lsl #%lu\n",
                                  xr.cString(), v, ((u32)3 - c) * (u32)16);
            if (c == (u32)0) break;
        }
    }

    // Chunk 0 is the most significant 16 bits (the first four hex digits).
    static u32 hexChunk(String* hex, u32 chunk)
    {
        u32 v = (u32)0;
        for (u32 i = (u32)0; i < (u32)4; i = i + (u32)1) {
            u32 idx = chunk * (u32)4 + i;
            if (idx >= hex.byteLength()) return v;
            u8 c = hex.byteAt(idx);
            u32 d = (u32)0;
            if (c >= (u8)'0' && c <= (u8)'9')      d = (u32)(c - (u8)'0');
            else if (c >= (u8)'a' && c <= (u8)'f') d = (u32)(c - (u8)'a') + (u32)10;
            else if (c >= (u8)'A' && c <= (u8)'F') d = (u32)(c - (u8)'A') + (u32)10;
            v = v * (u32)16 + d;
        }
        return v;
    }

    // Read a value into `reg`: from its home register when it has one (its slot
    // is never written, so a slot load would be stale), by rematerialising a
    // small unsigned constant inline, else from its stack slot.
    void loadValue(IRValue* v, String* reg)
    {
        if (v == (IRValue*)0) { unsupported(String.withCString("operand")); return; }
        Object* h = _home.get((Hashable*)v);
        if (h != (Object*)0) { emitMove(reg, homeView((String*)h, v.ty())); return; }
        i32 imm = (i32)0;
        if (rematConst(v, &imm)) {
            _out.appendFormat("    mov %s, #%ld\n", reg.cString(), imm);
            return;
        }
        _out.appendFormat("    ldr %s, %s\n", reg.cString(),
                          spMemForOff(slotOf(v), reg).cString());
    }

    // A non-homed integer Const that materialises in a single `mov #imm`
    // already canonical for its type — so a use rebuilds it inline instead of
    // round-tripping through a stack slot. Unsigned only: `mov w,#v` with
    // v <= typeMax needs no uxt, whereas a signed type's sxt could differ from
    // the raw immediate.
    bool rematConst(IRValue* v, i32* out)
    {
        if (_home.get((Hashable*)v) != (Object*)0) return false;
        Object* d = _defOf.get((Hashable*)v);
        if (d == (Object*)0) return false;
        IRInsn* n = (IRInsn*)d;
        if (!n.isOp(opConst)) return false;
        if (n.res() == (IRValue*)0) return false;
        String* k = n.res().ty();
        if (!(IRType.is(k, tyU8) || IRType.is(k, tyU16)
           || IRType.is(k, tyU32) || IRType.is(k, tyBool)))
            return false;
        if (n.ops().count() < (u32)1) return false;
        IROperand* o = (IROperand*)n.ops().get((u32)0);
        if (o.kind() != (u8)OPK_IMMI) return false;
        i32 val = o.imm();
        u32 max = unsignedTypeMax(k);
        if (max > (u32)$FFFF) max = (u32)$FFFF;      // single-mov range
        if (val < (i32)0 || (u32)val > max) return false;
        *out = val;
        return true;
    }

    static u32 unsignedTypeMax(String* t)
    {
        if (IRType.is(t, tyBool) || IRType.is(t, tyU8))
            return (u32)$FF;
        if (IRType.is(t, tyU16)) return $FFFF;
        return (u32)$FFFFFFFF;
    }

    // Print the homing decision, function by function: the callee-saved
    // registers the prologue would save, then each homed value's register.
    // This is how the allocator is checked before any emitter exists.
    void dumpHomes(IRModule* m)
    {
        for (u32 f = (u32)0; f < m.funcs().count(); f = f + (u32)1) {
            IRFunc* fn = (IRFunc*)m.funcs().get(f);
            _fn = fn;
            buildSlots(fn);
            scanUses(fn);
            computeIntervals(fn);
            assignRegisters(fn);
            fn.number();                 // stamp print ids so values are nameable
            Stdio.printf("%s: frame=%lu saved=[", fn.name().cString(), _frame);
            for (u32 i = (u32)0; i < _savedRegs.count(); i = i + (u32)1) {
                if (i > (u32)0) Stdio.printf(" ");
                Stdio.printf("%s", ((String*)_savedRegs.get(i)).cString());
            }
            Stdio.printf("]\n");
            Array* all = new Array();
            collectKeys(all, fn);
            for (u32 i = (u32)0; i < all.count(); i = i + (u32)1) {
                IRValue* v = (IRValue*)all.get(i);
                Object* h = _home.get((Hashable*)v);
                if (h == (Object*)0) continue;
                Stdio.printf("    %%%ld -> %s\n", (i32)v.pid(),
                             ((String*)h).cString());
            }
        }
    }

    // ── Register homing ──────────────────────────────────────────────────
    //
    // arm64 does NOT use the shared XTHomingAllocator the A9, the 68000 and
    // x86-64 share — it has its own, and this is the port of that. Values used
    // inside a loop are the ones whose per-iteration reload dominates, so loop
    // membership (and nesting DEPTH) is the ranking signal rather than a static
    // use count: a value read once per innermost iteration of a nested loop
    // beats one read several times in the enclosing loop, because its dynamic
    // count is multiplied by the outer trip.
    Map*  _home;         // value -> register name
    Array* _savedRegs;   // the callee-saved homes, in prologue/epilogue order

    Map* homes(void) { return _home; }
    Array* savedRegs(void) { return _savedRegs; }

    // Back-edge nesting depth per block. A terminator edge whose target sits at
    // or before its source in declaration order is a back edge, and the
    // contiguous range [target..source] is that loop's body — this front end
    // emits loop bodies as contiguous ranges, so the approximation is tight.
    Array* blockDepths(IRFunc* fn)
    {
        Array* depth = new Array();
        for (u32 i = (u32)0; i < fn.blocks().count(); i = i + (u32)1)
            depth.add((Object*)Number.withU32((u32)0));
        for (u32 si = (u32)0; si < fn.blocks().count(); si = si + (u32)1) {
            IRBlock* b = (IRBlock*)fn.blocks().get(si);
            if (b.term() == (IRInsn*)0) continue;
            for (u32 k = (u32)0; k < b.term().ops().count(); k = k + (u32)1) {
                IROperand* o = (IROperand*)b.term().ops().get(k);
                if (o.kind() != (u8)OPK_BLOCK || o.blk() == (IRBlock*)0) continue;
                u32 ti = blockIndexOf(fn, o.blk());
                if (ti > si) continue;                 // forward edge
                for (u32 b2 = ti; b2 <= si; b2 = b2 + (u32)1)
                    depth.set(b2, (Object*)Number.withU32(
                        ((Number*)depth.get(b2)).asU32() + (u32)1));
            }
        }
        return depth;
    }

    // b's index in fn's block list, or the block count when it is not there.
    // Each block remembers the index it was last given; when that is stale the
    // blocks are numbered again.
    u32 blockIndexOf(IRFunc* fn, IRBlock* b)
    {
        Array* bs = fn.blocks();
        u32 n = bs.count();
        if (b == (IRBlock*)0) return n;
        u32 i = b.bix();
        if (i < n && (IRBlock*)bs.get(i) == b) return i;
        for (u32 k = (u32)0; k < n; k = k + (u32)1)
            ((IRBlock*)bs.get(k)).setBix(k);
        i = b.bix();
        if (i < n && (IRBlock*)bs.get(i) == b) return i;
        return n;
    }

    // Which values are eligible for a home, and how hot each is. Anything whose
    // address is taken has to stay in its slot; so does a memory token, an
    // aggregate, a void and a vector (those go to the NEON pool). A value
    // nothing reads is not worth a register. An `Asm` anywhere homes NOTHING —
    // the body refers to slots directly and cannot be told a value moved.
    Map*  _uses;        // value -> static use count
    Map*  _hotDepth;    // value -> deepest loop nesting it is read at
    Map*  _addrTaken;   // values whose address escapes
    bool  _hasAsm;

    void scanUses(IRFunc* fn)
    {
        _uses = new Map();
        _hotDepth = new Map();
        _addrTaken = new Map();
        _hasAsm = false;
        Array* depth = blockDepths(fn);
        for (u32 bi = (u32)0; bi < fn.blocks().count(); bi = bi + (u32)1) {
            IRBlock* b = (IRBlock*)fn.blocks().get(bi);
            u32 d = ((Number*)depth.get(bi)).asU32();
            scanList(b.phis(), d);
            scanList(b.insns(), d);
            if (b.term() != (IRInsn*)0) scanInsn(b.term(), d);
        }
    }

    void scanList(Array* list, u32 d)
    {
        for (u32 i = (u32)0; i < list.count(); i = i + (u32)1)
            scanInsn((IRInsn*)list.get(i), d);
    }

    void scanInsn(IRInsn* n, u32 d)
    {
        if (n.isOp(opAsm)) _hasAsm = true;
        if (n.isOp(opAddrOf) && n.ops().count() >= 1) {
            IROperand* o = (IROperand*)n.ops().get((u32)0);
            if (o.kind() == (u8)OPK_USE && o.val() != (IRValue*)0)
                _addrTaken.set((Hashable*)o.val(), (Object*)o.val());
        }
        for (u32 k = (u32)0; k < n.ops().count(); k = k + (u32)1) {
            IROperand* o = (IROperand*)n.ops().get(k);
            if (o.kind() != (u8)OPK_USE || o.val() == (IRValue*)0) continue;
            _uses.set((Hashable*)o.val(), (Object*)Number.withU32(useCount(o.val()) + (u32)1));
            if (d == (u32)0) continue;
            if (hotDepthOf(o.val()) < d)
                _hotDepth.set((Hashable*)o.val(), (Object*)Number.withU32(d));
        }
    }

    u32 useCount(IRValue* v)
    {
        Object* o = _uses.get((Hashable*)v);
        return o == (Object*)0 ? (u32)0 : ((Number*)o).asU32();
    }

    u32 hotDepthOf(IRValue* v)
    {
        Object* o = _hotDepth.get((Hashable*)v);
        return o == (Object*)0 ? (u32)0 : ((Number*)o).asU32();
    }

    static bool hasVal(Array* a, IRValue* v)
    {
        for (u32 i = (u32)0; i < a.count(); i = i + (u32)1)
            if ((IRValue*)a.get(i) == v) return true;
        return false;
    }

    // ── Live intervals ───────────────────────────────────────────────────
    //
    // A backward dataflow fixpoint (live-in / live-out per block), then one
    // interval per value. Positions are DOUBLED so a def and a use at the same
    // instruction can be told apart: a def sits at 2p+1 and a read at 2p, which
    // is what lets a value defined by an instruction share a register with one
    // that dies at it.
    Map* _start;        // value -> interval start
    Map* _linearStart;  // the same before loopExtendStarts; see coalescePhiInputs
    Map* _end;          // value -> interval end
    Map* _phiRes;       // values defined by a phi
    Map* _crossCall;    // values live across a call
    u64* _lvLiveIn;     // live-in rows from solveLiveness, for finishIntervals

    i32 startOf(IRValue* v)
    { Object* o = _start.get((Hashable*)v); return o == (Object*)0 ? (i32)0 : ((Number*)o).asI32(); }

    i32 endOf(IRValue* v)
    { Object* o = _end.get((Hashable*)v); return o == (Object*)0 ? (i32)0 : ((Number*)o).asI32(); }

    // Does this opcode emit a call, so that anything live across it must take a
    // callee-saved home? Direct calls plus the opcodes arm64 lowers to a hidden
    // runtime `bl`. Note what is NOT here: Retain is inlined, and the divides
    // are hardware instructions —
    // guessing any of those in would wrongly push values out of the
    // caller-saved tier and change which registers get used.
    static bool emitsCall(u16 op)
    {
        return IROp.has(op, OPF_CLOBBERS);
    }

    // The backward dataflow. Per block: the values it defines, its
    // upward-exposed uses, and the values its SUCCESSORS' phis read along the
    // edge from it. Then live-in / live-out to a fixpoint, and one interval per
    // value.
    //
    // Values are numbered densely per run (lvIndex) as the walk meets them.
    // Each block's defs, uses and phi-edge reads are lists of those numbers,
    // and live-in / live-out are rows of bits, one word per 64 values.
    void computeIntervals(IRFunc* fn)
    {
        _lvRun = _lvRun + 1;
        _lvNext = 0;
        _lvVals = new Array();
        _start = new Map();
        _end = new Map();
        _phiRes = new Map();
        _fwdPhi = new Map();
        _crossCall = new Map();
        u32 nb = fn.blocks().count();
        if (nb == 0) return;

        Array* blkEnd = new Array();
        for (u32 i = (u32)0; i < nb; i = i + (u32)1)
            blkEnd.add((Object*)Number.withI32(0));
        _lvDefBlk = new LiveVec();
        _lvDefPos = new LiveVec();
        _lvLastUse = new LiveVec();
        _lvDefs = new LiveVec();
        _lvDefAt = new LiveVec();
        _lvUe = new LiveVec();
        _lvUeAt = new LiveVec();
        _lvCalls = new LiveVec();
        numberBlocks(fn, nb, blkEnd);
        LiveVec* edge = new LiveVec();
        LiveVec* edgeAt = new LiveVec();
        buildPhiEdges(fn, nb, edge, edgeAt);
        LiveVec* succ = new LiveVec();
        LiveVec* succAt = new LiveVec();
        buildSuccIdx(fn, nb, succ, succAt);
        u32 w = (_lvNext + 63) / 64;
        u64* liveOut = solveLiveness(nb, w, edge, edgeAt, succ, succAt);
        finishIntervals(fn, nb, blkEnd, liveOut, w);
        delete liveOut;
        delete _lvLiveIn;
        _lvLiveIn = (u64*)0;
        edge.release();
        edgeAt.release();
        succ.release();
        succAt.release();
        _lvDefBlk.release();
        _lvDefPos.release();
        _lvLastUse.release();
        _lvDefs.release();
        _lvDefAt.release();
        _lvUe.release();
        _lvUeAt.release();
        _lvCalls.release();
        _blkEnd = blkEnd;   // slot colouring needs the loop spans (see buildSlots)
    }

    static u32 _lvRun;      // the run values are numbered in (IRValue.setLs)
    u32 _lvNext;            // the next number in it
    Array* _lvVals;         // number -> value
    LiveVec* _lvDefBlk;     // number -> 1 + the block that last defined it
    LiveVec* _lvDefPos;     // number -> 1 + its def position, 0 for none
    LiveVec* _lvLastUse;    // number -> 1 + its last read position, 0 for none
    LiveVec* _lvDefs;       // the blocks' defs, block after block
    LiveVec* _lvDefAt;      // where each block's run of _lvDefs starts (nb + 1 entries)
    LiveVec* _lvUe;         // the blocks' upward-exposed uses, the same way
    LiveVec* _lvUeAt;
    LiveVec* _lvCalls;      // undoubled positions of call-emitting instructions, ascending
    Map* _phiOf;         // phi value -> its Phi (finishIntervals), for lookups that must not search
    Map* _fwdPhi;        // phis of forward joins: ordinary intervals (finishIntervals); a map, as a function may hold thousands
    Array* _blkEnd;      // each block's LAST undoubled position

    // v's number in this run, given the first time the run meets it.
    u32 lvIndex(IRValue* v)
    {
        if (v.lsRun() != _lvRun) {
            v.setLs(_lvRun, _lvNext);
            _lvVals.add((Object*)v);
            _lvNext = _lvNext + 1;
        }
        return v.lsIndex();
    }

    // v's entry in a per-number table, 0 when the run never numbered v.
    u32 lvAt(LiveVec* t, IRValue* v)
    {
        return v.lsRun() == _lvRun ? t.at(v.lsIndex()) : 0;
    }

    void lvDef(IRValue* v, u32 bi, i32 pos)
    {
        u32 x = lvIndex(v);
        _lvDefPos.put(x, (u32)pos + 1);
        _lvDefBlk.put(x, bi + 1);
        _lvDefs.push(x);
    }

    // Walk the blocks once, numbering every instruction and recording defs,
    // upward-exposed uses, phi results and call positions.
    void numberBlocks(IRFunc* fn, u32 nb, Array* blkEnd)
    {
        i32 pos = 0;
        for (u32 bi = (u32)0; bi < nb; bi = bi + (u32)1) {
            IRBlock* b = (IRBlock*)fn.blocks().get(bi);
            _lvDefAt.push(_lvDefs.count());
            _lvUeAt.push(_lvUe.count());
            for (u32 i = (u32)0; i < b.phis().count(); i = i + (u32)1) {
                IRInsn* p = (IRInsn*)b.phis().get(i);
                if (p.res() != (IRValue*)0) {
                    lvDef(p.res(), bi, pos);
                    _phiRes.set((Hashable*)p.res(), (Object*)p.res());
                }
                pos = pos + 1;      // a phi's operands are EDGE uses, below
            }
            for (u32 i = (u32)0; i < b.insns().count(); i = i + (u32)1) {
                IRInsn* n = (IRInsn*)b.insns().get(i);
                noteUses(n, bi, pos);
                if (emitsCall(n.opc())) _lvCalls.push((u32)pos);
                if (n.res() != (IRValue*)0) lvDef(n.res(), bi, pos);
                pos = pos + 1;
            }
            if (b.term() != (IRInsn*)0) {
                noteUses(b.term(), bi, pos);
                if (emitsCall(b.term().opc())) _lvCalls.push((u32)pos);
                // An Invoke's result is defined where it ends its block.
                if (b.term().res() != (IRValue*)0) lvDef(b.term().res(), bi, pos);
                pos = pos + 1;
            }
            blkEnd.set(bi, (Object*)Number.withI32(pos - 1));
        }
        _lvDefAt.push(_lvDefs.count());
        _lvUeAt.push(_lvUe.count());
    }

    // Each block's successors, as block indices: succ[succAt[b] .. succAt[b+1]).
    void buildSuccIdx(IRFunc* fn, u32 nb, LiveVec* succ, LiveVec* succAt)
    {
        for (u32 bi = (u32)0; bi < nb; bi = bi + (u32)1) {
            succAt.push(succ.count());
            IRInsn* t = ((IRBlock*)fn.blocks().get(bi)).term();
            if (t != (IRInsn*)0)
                for (u32 k = (u32)0; k < t.ops().count(); k = k + (u32)1) {
                    IROperand* o = (IROperand*)t.ops().get(k);
                    if (o.kind() != (u8)OPK_BLOCK || o.blk() == (IRBlock*)0) continue;
                    u32 si = blockIndexOf(fn, o.blk());
                    if (si < nb) succ.push(si);
                }
        }
        succAt.push(succ.count());
    }

    // A successor's phi reads its incoming value on the edge FROM this block,
    // so that value is live out of the predecessor even though the predecessor
    // never mentions it. Grouped by predecessor: edge[edgeAt[b] .. edgeAt[b+1]).
    void buildPhiEdges(IRFunc* fn, u32 nb, LiveVec* edge, LiveVec* edgeAt)
    {
        LiveVec* pbs = new LiveVec();
        LiveVec* xs = new LiveVec();
        for (u32 si = (u32)0; si < nb; si = si + (u32)1) {
            IRBlock* sb = (IRBlock*)fn.blocks().get(si);
            for (u32 i = (u32)0; i < sb.phis().count(); i = i + (u32)1) {
                IRInsn* phi = (IRInsn*)sb.phis().get(i);
                for (u32 k = (u32)0; k + 1 < phi.ops().count(); k = k + (u32)2) {
                    IROperand* bo = (IROperand*)phi.ops().get(k);
                    IROperand* vo = (IROperand*)phi.ops().get(k + 1);
                    if (bo.kind() != (u8)OPK_BLOCK || bo.blk() == (IRBlock*)0) continue;
                    if (vo.kind() != (u8)OPK_USE || vo.val() == (IRValue*)0) continue;
                    u32 pb = blockIndexOf(fn, bo.blk());
                    if (pb < nb) {
                        pbs.push(pb);
                        xs.push(lvIndex(vo.val()));
                    }
                }
            }
        }
        // A counting sort by predecessor.
        for (u32 b = (u32)0; b <= nb; b = b + (u32)1)
            edgeAt.push(0);
        for (u32 i = (u32)0; i < pbs.count(); i = i + (u32)1)
            edgeAt.set(pbs.get(i) + 1, edgeAt.get(pbs.get(i) + 1) + 1);
        for (u32 b = (u32)0; b < nb; b = b + (u32)1)
            edgeAt.set(b + 1, edgeAt.get(b + 1) + edgeAt.get(b));
        LiveVec* fill = new LiveVec();
        for (u32 b = (u32)0; b < nb; b = b + (u32)1)
            fill.push(edgeAt.get(b));
        edge.put(pbs.count(), 0);
        for (u32 i = (u32)0; i < pbs.count(); i = i + (u32)1) {
            u32 pb = pbs.get(i);
            edge.set(fill.get(pb), xs.get(i));
            fill.set(pb, fill.get(pb) + 1);
        }
        fill.release();
        pbs.release();
        xs.release();
    }

    static void setBit(u64* row, u32 x)
    {
        row[x >> 6] = row[x >> 6] | ((u64)1 << (u64)(x & 63));
    }

    static void clearBit(u64* row, u32 x)
    {
        row[x >> 6] = row[x >> 6] & ~((u64)1 << (u64)(x & 63));
    }

    // Live-out per block, nb rows of w words. Live-in of b is its uses plus
    // its live-out less its defs; live-out is the phi-edge reads plus the
    // successors' live-in. The original also takes a successor's phi results
    // out of its live-in before the union; none is ever in it, since a phi
    // result is a def of that block before anything there reads.
    u64* solveLiveness(u32 nb, u32 w, LiveVec* edge, LiveVec* edgeAt,
                       LiveVec* succ, LiveVec* succAt)
    {
        u32 total = nb * w + 1;
        u64* lin = new u64[total];
        u64* lout = new u64[total];
        for (u32 k = (u32)0; k < total; k = k + (u32)1) {
            lin[k] = 0;
            lout[k] = 0;
        }
        u64* tOut = new u64[w + 1];
        u64* tIn = new u64[w + 1];
        bool changed = true;
        while (changed) {
            changed = false;
            for (u32 r = nb; r > 0; r = r - (u32)1) {
                u32 bi = r - 1;
                for (u32 k = (u32)0; k < w; k = k + (u32)1)
                    tOut[k] = 0;
                for (u32 e = edgeAt.get(bi); e < edgeAt.get(bi + 1); e = e + (u32)1)
                    setBit(tOut, edge.get(e));
                for (u32 s = succAt.get(bi); s < succAt.get(bi + 1); s = s + (u32)1) {
                    u32 sb = succ.get(s) * w;
                    for (u32 k = (u32)0; k < w; k = k + (u32)1)
                        tOut[k] = tOut[k] | lin[sb + k];
                }
                for (u32 k = (u32)0; k < w; k = k + (u32)1)
                    tIn[k] = tOut[k];
                for (u32 d = _lvDefAt.get(bi); d < _lvDefAt.get(bi + 1); d = d + (u32)1)
                    clearBit(tIn, _lvDefs.get(d));
                for (u32 u = _lvUeAt.get(bi); u < _lvUeAt.get(bi + 1); u = u + (u32)1)
                    setBit(tIn, _lvUe.get(u));
                u32 base = bi * w;
                bool same = true;
                for (u32 k = (u32)0; k < w && same; k = k + (u32)1)
                    if (tOut[k] != lout[base + k] || tIn[k] != lin[base + k]) same = false;
                if (!same) {
                    for (u32 k = (u32)0; k < w; k = k + (u32)1) {
                        lout[base + k] = tOut[k];
                        lin[base + k] = tIn[k];
                    }
                    changed = true;
                }
            }
        }
        delete tOut;
        delete tIn;
        _lvLiveIn = lin;
        return lout;
    }

    // A value's interval ends at the later of its last read and the end of any
    // block it is live out of.
    void finishIntervals(IRFunc* fn, u32 nb, Array* blkEnd, u64* liveOut, u32 w)
    {
        LiveVec* endBy = new LiveVec();      // number -> 1 + the latest block end it is live out of
        u64* anyOut = new u64[w + 1];
        for (u32 k = (u32)0; k < w; k = k + (u32)1)
            anyOut[k] = 0;
        for (u32 bi = (u32)0; bi < nb; bi = bi + (u32)1) {
            i32 be = 2 * ((Number*)blkEnd.get(bi)).asI32() + 2;
            u32 base = bi * w;
            for (u32 k = (u32)0; k < w; k = k + (u32)1) {
                u64 bits = liveOut[base + k];
                if (bits == (u64)0) continue;
                anyOut[k] = anyOut[k] | bits;
                for (u32 j = (u32)0; j < 64; j = j + (u32)1) {
                    if (((bits >> (u64)j) & (u64)1) == (u64)0) continue;
                    u32 x = k * 64 + j;
                    u32 cur = endBy.at(x);
                    if (cur == 0 || be > (i32)cur - 1)
                        endBy.put(x, (u32)be + 1);
                }
            }
        }
        // The values live out of some block, in number order, then every other
        // value the function mentions. The order is that of _start's keys,
        // which nothing reads in order.
        Array* all = new Array();
        for (u32 k = (u32)0; k < w; k = k + (u32)1) {
            u64 bits = anyOut[k];
            if (bits == (u64)0) continue;
            for (u32 j = (u32)0; j < 64; j = j + (u32)1)
                if (((bits >> (u64)j) & (u64)1) != (u64)0)
                    all.add(_lvVals.get(k * 64 + j));
        }
        delete anyOut;
        collectKeys(all, fn);
        // A value live into a block placed BEFORE its definition (a layout
        // not in dominance order: clang's, a vectorised loop's exit after a
        // body that clang put past the return) is live from that block's
        // start, which [def..end] does not cover: its register was given to
        // a value of that earlier block and clobbered (#1034, containers.cpp
        // on arm64 Linux). The interval starts at the earliest such block
        // that defines anything; a block that only branches on (xc's error
        // paths at -O0 pass values through such blocks) gives no other value
        // a register, so nothing there can clobber it.
        LiveVec* startBy = new LiveVec();    // number -> 1 + the earliest live-in block start
        for (u32 bi = (u32)0; bi < nb && _lvLiveIn != (u64*)0; bi = bi + (u32)1) {
            IRBlock* lb = (IRBlock*)fn.blocks().get(bi);
            if (lb.phis().count() == (u32)0 && lb.insns().count() == (u32)0
                && (lb.term() == (IRInsn*)0 || lb.term().res() == (IRValue*)0))
                continue;
            i32 bs = bi == (u32)0 ? (i32)0 : 2 * (((Number*)blkEnd.get(bi - (u32)1)).asI32() + 1);
            u32 base = bi * w;
            for (u32 k = (u32)0; k < w; k = k + (u32)1) {
                u64 bits = _lvLiveIn[base + k];
                if (bits == (u64)0) continue;
                for (u32 j = (u32)0; j < 64; j = j + (u32)1) {
                    if (((bits >> (u64)j) & (u64)1) == (u64)0) continue;
                    u32 x = k * 64 + j;
                    u32 cur = startBy.at(x);
                    if (cur == 0 || bs < (i32)cur - 1)
                        startBy.put(x, (u32)bs + 1);
                }
            }
        }

        // Block -> index, and phi value -> its Phi and its block's index, so a
        // forward phi's start is found without a search per value.
        Map* fwdIdx = new Map();
        Map* fwdPhiBlk = new Map();
        _phiOf = new Map();
        for (u32 bi = (u32)0; bi < fn.blocks().count(); bi = bi + (u32)1) {
            IRBlock* b = (IRBlock*)fn.blocks().get(bi);
            fwdIdx.set((Hashable*)b, (Object*)Number.withU32(bi));
            for (u32 q = (u32)0; q < b.phis().count(); q = q + (u32)1) {
                IRInsn* pq = (IRInsn*)b.phis().get(q);
                if (pq.res() == (IRValue*)0) continue;
                _phiOf.set((Hashable*)pq.res(), (Object*)pq);
                fwdPhiBlk.set((Hashable*)pq.res(), (Object*)Number.withU32(bi));
            }
        }
        u32 nCalls = _lvCalls.count();
        for (u32 i = (u32)0; i < all.count(); i = i + (u32)1) {
            IRValue* v = (IRValue*)all.get(i);
            u32 dp = lvAt(_lvDefPos, v);
            // No def position means a parameter or an entry-live value: its
            // interval starts at 0.
            i32 st = dp == 0 ? 0 : 2 * ((i32)dp - 1) + 1;
            i32 en = st;
            u32 lu = lvAt(_lvLastUse, v);
            if (lu != 0) {
                i32 e2 = 2 * ((i32)lu - 1);
                if (e2 > en) en = e2;
            }
            u32 eb = lvAt(endBy, v);
            if (eb != 0) {
                i32 e3 = (i32)eb - 1;
                if (e3 > en) en = e3;
            }
            // A phi whose predecessors all come before its block is written by
            // their edge copies, at their ends and no later: its interval
            // starts at the first of them, and it shares registers like any
            // other value (#22: a Select made a branch adds one per Select).
            // A loop header's keeps its register to itself (assignTier).
            // It crosses a call only from its own block on: each copy is
            // made at its predecessor's end, after any call there, and the
            // blocks between are not on the path from an earlier
            // predecessor (a devirtualised call's join kept its w1).
            u32 sb = lvAt(startBy, v);
            if (sb != 0 && (i32)sb - 1 < st)
                st = (i32)sb - 1;
            i32 cst = st;
            if (dp != 0 && inMap(_phiOf, v)) {
                i32 fs = forwardPhiStart(v, blkEnd, fwdIdx, _phiOf, fwdPhiBlk);
                if (fs >= 0) { st = fs; _fwdPhi.set((Hashable*)v, (Object*)v); }
            }
            _start.set((Hashable*)v, (Object*)Number.withI32(st));
            _end.set((Hashable*)v, (Object*)Number.withI32(en));
            // The first call at or after cst (the positions ascend): v is live
            // across a call when that one is no later than en.
            u32 lo = 0;
            u32 hi = nCalls;
            while (lo < hi) {
                u32 mid = (lo + hi) / 2;
                if (2 * (i32)_lvCalls.get(mid) < cst) lo = mid + 1;
                else hi = mid;
            }
            if (lo < nCalls && 2 * (i32)_lvCalls.get(lo) <= en)
                _crossCall.set((Hashable*)v, (Object*)v);
        }
        endBy.release();
        startBy.release();
    }

    // The doubled position of the earliest predecessor's terminator, where
    // its edge copies are made, when every predecessor of v's block lies
    // before the block; else -1. At the terminator's reads and not after
    // them: a branch whose taken edge has copies makes them before it reads
    // its condition, so the phi must not share the condition's register.
    i32 forwardPhiStart(IRValue* v, Array* blkEnd, Map* idx, Map* phiOf, Map* phiBlk)
    {
        Object* po = phiOf.get((Hashable*)v);
        if (po == (Object*)0 || isMemTy(v.ty())) return (i32)-1;
        IRInsn* ph = (IRInsn*)po;
        u32 bi = ((Number*)phiBlk.get((Hashable*)v)).asU32();
        i32 first = (i32)-1;
        for (u32 q = (u32)0; q + (u32)1 < ph.ops().count(); q = q + (u32)2) {
            IRBlock* pb = ((IROperand*)ph.ops().get(q)).blk();
            Object* pio = pb == (IRBlock*)0 ? (Object*)0 : idx.get((Hashable*)pb);
            if (pio == (Object*)0) return (i32)-1;
            u32 pi = ((Number*)pio).asU32();
            if (pi >= bi) return (i32)-1;
            // The terminator's own reads (2p): a branch may make its
            // copies before it reads its condition.
            i32 at = (i32)2 * ((Number*)blkEnd.get(pi)).asI32();
            if (first < (i32)0 || at < first) first = at;
        }
        return first;
    }

    // Every value the function mentions, so a value whose ONLY consumer is a
    // phi-edge operand still gets a real interval. Such a value has no body def
    // position and no body last-use; left at the default point interval [0,0]
    // it would be judged not to overlap a value defined in that same
    // predecessor, the two would share a register, and the second def would
    // clobber the first before the edge copy read it.
    // Candidates in VALUE-ID order, which is what the allocator's tie-break
    // resolves to: two values of equal hotness and use count are ranked by the
    // lower id. Program order is a different order — a phi and the value that
    // feeds it can be numbered either way round — and the sort is stable, so
    // getting this wrong quietly swaps two registers.
    // Every value the function CONTAINS, in the order the IR printer numbers
    // them: params, pinned locals, then all results and memory-results in block
    // order, then operand-only uses. This is bug 065's ordering, and it is the
    // one order both compilers can agree on — the port reads the printed text,
    // so anything keyed off creation order ties differently for the same
    // program. It feeds BOTH consumers: the frame-slot walk and the register
    // allocator's candidate list, whose insertion sort is stable and therefore
    // breaks equal-hotness ties in exactly this order (which is what the
    // original spells out explicitly in its byUsesDesc comparator).
    //
    // It used to be "every parsed id, then fresh values by creation seq". That
    // over-counted — an id present in the table but nowhere in the function
    // still took a frame slot — and it tied the wrong way in the allocator.
    void collectKeys(Array* all, IRFunc* fn)
    {
        Map* seen = new Map();
        for (u32 i = (u32)0; i < all.count(); i = i + (u32)1)
            seen.set((Hashable*)all.get(i), all.get(i));
        for (u32 i = (u32)0; i < fn.params().count(); i = i + (u32)1)
            seeVal(all, seen, (IRValue*)fn.params().get(i));
        for (u32 i = (u32)0; i < fn.pinned().count(); i = i + (u32)1)
            seeVal(all, seen, ((IRPinned*)fn.pinned().get(i)).val());
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            seeResults(all, seen, blockInsns((IRBlock*)fn.blocks().get(b)));
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            seeUses(all, seen, blockInsns((IRBlock*)fn.blocks().get(b)));
    }

    void collectFrom(Array* all, Array* list)
    {
        for (u32 i = (u32)0; i < list.count(); i = i + (u32)1)
            collectOne(all, (IRInsn*)list.get(i));
    }

    void collectOne(Array* all, IRInsn* n)
    {
        if (n.res() != (IRValue*)0) addVal(all, n.res());
        for (u32 k = (u32)0; k < n.ops().count(); k = k + (u32)1) {
            IROperand* o = (IROperand*)n.ops().get(k);
            if (o.kind() == (u8)OPK_USE && o.val() != (IRValue*)0) addVal(all, o.val());
        }
    }

    void noteUses(IRInsn* n, u32 bi, i32 pos)
    {
        noteOperands(n, bi, pos);
        if (n.ops().count() < (u32)1) return;
        IROperand* p0 = (IROperand*)n.ops().get((u32)0);
        if (p0.kind() != (u8)OPK_USE || p0.val() == (IRValue*)0) return;
        // A Load/Store that folds its FieldAddr/ElementAddr pointer reads that
        // address op's base (and index) at THIS position — the computation moves
        // down to here. Without extending those ranges the allocator sees the
        // index die at the now-elided address op and reuses its register for
        // something defined before the load, clobbering it.
        Object* fa = _foldInfo.get((Hashable*)p0.val());
        if (fa != (Object*)0) noteOperands((IRInsn*)fa, bi, pos);
        // A CondBranch or a Select that fuses its comparison re-emits the
        // cmp/fcmp here, so its operands are read at THIS position, not the
        // elided comparison's. Same hazard: a value defined between the two
        // would otherwise take an operand's register.
        if ((n.isOp(opCondBranch) || n.isOp(opSelect)) && inMap(_fusedCmps, p0.val()))
            noteOperands((IRInsn*)_fusedCmps.get((Hashable*)p0.val()), bi, pos);
        // A divide emitted as a fixed-point convert (`scvtf #k`) reads the
        // convert's integer source HERE, not where the elided convert was: the
        // convert may be far before it, hoisted out of the loop the divide is
        // in, and a value defined in between would take the source's register
        // (#1986).
        if (n.isOp(opFDiv) && n.res() != (IRValue*)0 && _fixedCvts != (Map*)0 && inMap(_fixedCvts, n.res()))
            noteOperands((IRInsn*)_fixedCvts.get((Hashable*)n.res()), bi, pos);
        // A bit test reads the And's x at the branch (tbz/tbnz).
        if (n.isOp(opCondBranch) && _bitTests != (Map*)0 && inMap(_bitTests, p0.val()))
            noteOperands((IRInsn*)_bitTests.get((Hashable*)p0.val()), bi, pos);
        // And the same for a fused short-circuit &&: both comparisons are emitted
        // at the branch, so THEIR operands are read there too.
        if (n.isOp(opCondBranch) && inMap(_fusedAnds, p0.val())) {
            Array* both = (Array*)_fusedAnds.get((Hashable*)p0.val());
            for (u32 k = (u32)0; k < both.count(); k = k + (u32)1)
                noteOperands((IRInsn*)both.get(k), bi, pos);
        }
        // ...and for a fused ||, whose two comparisons are emitted there too.
        if (n.isOp(opCondBranch) && inMap(_fusedOrs, p0.val())) {
            Array* both = (Array*)_fusedOrs.get((Hashable*)p0.val());
            for (u32 k = (u32)0; k < both.count(); k = k + (u32)1)
                noteOperands((IRInsn*)both.get(k), bi, pos);
        }
    }

    // A read of each operand at pos: upward-exposed unless block bi has
    // already defined it.
    void noteOperands(IRInsn* n, u32 bi, i32 pos)
    {
        for (u32 k = (u32)0; k < n.ops().count(); k = k + (u32)1) {
            IROperand* o = (IROperand*)n.ops().get(k);
            if (o.kind() != (u8)OPK_USE || o.val() == (IRValue*)0) continue;
            u32 x = lvIndex(o.val());
            if (_lvDefBlk.at(x) != bi + 1) _lvUe.push(x);
            _lvLastUse.put(x, (u32)pos + 1);
        }
    }

    static void addVal(Array* a, IRValue* v)
    { if (v != (IRValue*)0 && !hasVal(a, v)) a.add((Object*)v); }

    static Array* copyVals(Array* a)
    {
        Array* o = new Array();
        for (u32 i = (u32)0; i < a.count(); i = i + (u32)1) o.add(a.get(i));
        return o;
    }

    static void unionVals(Array* a, Array* b)
    {
        for (u32 i = (u32)0; i < b.count(); i = i + (u32)1) addVal(a, (IRValue*)b.get(i));
    }

    static void minusVals(Array* a, Array* b)
    {
        for (u32 i = a.count(); i > (u32)0; i = i - (u32)1)
            if (hasVal(b, (IRValue*)a.get(i - (u32)1))) a.removeAt(i - (u32)1);
    }

    static bool sameVals(Array* a, Array* b)
    {
        if (a.count() != b.count()) return false;
        for (u32 i = (u32)0; i < a.count(); i = i + (u32)1)
            if (!hasVal(b, (IRValue*)a.get(i))) return false;
        return true;
    }

    // ── Register assignment ──────────────────────────────────────────────
    //
    // Greedy in priority order, letting values whose live ranges do NOT overlap
    // share a register. Two tiers: the caller-saved x10-x14 first, because a
    // home there needs no prologue save, then the callee-saved x19-x27. A value
    // live across a call may only take the callee-saved tier.
    //
    // A phi result takes a register exclusively. Its register is written by the
    // predecessor-edge copies, whose timing the interval model does not track,
    // so sharing it with anything would be unsound.
    void assignRegisters(IRFunc* fn)
    {
        _home = new Map();
        _savedRegs = new Array();
        if (_hasAsm) return;      // an Asm body reads slots directly: home nothing

        // The callee-save area sits just past the value slots, and a 64-bit
        // scaled immediate reaches 32760, so a big slot region pushes it out of
        // range. This used to give up on homing entirely at that point — which
        // meant a function holding a few large arrays on the stack got NO
        // register allocation at all, and reloaded even a loop-invariant base
        // pointer from its slot every iteration. emitCalleeSaves already stages
        // an out-of-range save or restore through x9, so there is nothing left
        // to protect against; the frame ceiling in buildSlotTable is the bound.

        Array* gp = new Array();
        Array* fp = new Array();
        selectCandidates(fn, gp, fp);
        sortByHotness(gp);
        sortByHotness(fp);

        Array* gpCallee = new Array();
        gpCallee.add((Object*)String.withCString("x19"));
        gpCallee.add((Object*)String.withCString("x20"));
        gpCallee.add((Object*)String.withCString("x21"));
        gpCallee.add((Object*)String.withCString("x22"));
        gpCallee.add((Object*)String.withCString("x23"));
        gpCallee.add((Object*)String.withCString("x24"));
        gpCallee.add((Object*)String.withCString("x25"));
        gpCallee.add((Object*)String.withCString("x26"));
        gpCallee.add((Object*)String.withCString("x27"));
        // x9 is the large-frame sp-adjust temp, x15-x17 the load/op/store
        // scratch and x8 the indirect-result register, so the caller-saved
        // tier is exactly x10-x14.
        Array* gpCaller = new Array();
        gpCaller.add((Object*)String.withCString("x10"));
        gpCaller.add((Object*)String.withCString("x11"));
        gpCaller.add((Object*)String.withCString("x12"));
        gpCaller.add((Object*)String.withCString("x13"));
        gpCaller.add((Object*)String.withCString("x14"));
        // ...and the ARGUMENT registers. x0-x7 are dead between calls, and
        // _crossCall is computed inclusively, so a value live AT a call — an
        // outgoing argument included — is already barred from every
        // caller-saved tier. That is what makes these safe despite argument
        // marshalling writing them.
        //
        // PARAMETERS are held out below: they ARRIVE in x0-x7, so homing one
        // there turns the prologue's copies into a parallel move.
        //
        // The pool roughly doubles, 14 -> 22. Measured on the benchmark suite:
        // sieve -45%, mem_copy -40%, bit_ops -15%, array_map -21%, against
        // branch_mix +20% (which is a real regression and not understood —
        // its accumulator moves out of a frame slot into a register, which is
        // strictly less work, and it runs slower; ordering and phi-exclusion
        // variants were both tried and changed nothing).
        gpCaller.add((Object*)String.withCString("x0"));
        gpCaller.add((Object*)String.withCString("x1"));
        gpCaller.add((Object*)String.withCString("x2"));
        gpCaller.add((Object*)String.withCString("x3"));
        gpCaller.add((Object*)String.withCString("x4"));
        gpCaller.add((Object*)String.withCString("x5"));
        gpCaller.add((Object*)String.withCString("x6"));
        gpCaller.add((Object*)String.withCString("x7"));
        Array* fpCallee = new Array();
        fpCallee.add((Object*)String.withCString("d8"));
        fpCallee.add((Object*)String.withCString("d9"));
        fpCallee.add((Object*)String.withCString("d10"));
        fpCallee.add((Object*)String.withCString("d11"));
        fpCallee.add((Object*)String.withCString("d12"));
        fpCallee.add((Object*)String.withCString("d13"));
        fpCallee.add((Object*)String.withCString("d14"));
        fpCallee.add((Object*)String.withCString("d15"));
        // d18-d31 are caller-saved and are the AUTO-VECTORISER's pool. A
        // function that leaves them unused would spill its own FP values with
        // sixteen registers free: float_math unrolls four copies of
        // `acc += (double)(a[i] * b[i])` and wants more than the eight
        // callee-saved d8-d15. The vector registers are given out before this
        // (allocateVectorRegisters), so in a function with vector values the
        // floats take the ones it left: a map loop over its index that
        // vectorised used to put every float in C perlin's main in a slot.
        // _crossCall keeps these off anything live across a call, as it does
        // for the GP argument tier.
        bool fnHasVector = false;
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            {
            IRBlock* vb = (IRBlock*)fn.blocks().get(b);
            for (u32 i = (u32)0; i < vb.insns().count(); i = i + (u32)1)
                {
                IRInsn* vi = (IRInsn*)vb.insns().get(i);
                if (vi.res() != (IRValue*)0 && isVecTy(vi.res().ty()))
                    fnHasVector = true;
                }
            for (u32 i = (u32)0; i < vb.phis().count(); i = i + (u32)1)
                {
                IRInsn* vp = (IRInsn*)vb.phis().get(i);
                if (vp.res() != (IRValue*)0 && isVecTy(vp.res().ty()))
                    fnHasVector = true;
                }
            }
        Array* fpCaller = new Array();
            {
            fpCaller.add((Object*)String.withCString("d18"));
            fpCaller.add((Object*)String.withCString("d19"));
            fpCaller.add((Object*)String.withCString("d20"));
            fpCaller.add((Object*)String.withCString("d21"));
            fpCaller.add((Object*)String.withCString("d22"));
            fpCaller.add((Object*)String.withCString("d23"));
            fpCaller.add((Object*)String.withCString("d24"));
            fpCaller.add((Object*)String.withCString("d25"));
            fpCaller.add((Object*)String.withCString("d26"));
            fpCaller.add((Object*)String.withCString("d27"));
            fpCaller.add((Object*)String.withCString("d28"));
            fpCaller.add((Object*)String.withCString("d29"));
            fpCaller.add((Object*)String.withCString("d30"));
            fpCaller.add((Object*)String.withCString("d31"));
            // ...and the float argument registers, as x0-x7 above: dead
            // between calls, barred by _crossCall from anything live at one,
            // tried last. d0-d2 are the float scratch and d7 the phi-cycle
            // scratch, so d3-d6 (#22: perlin's octave loop spilled around its
            // fcsels with these four free).
            fpCaller.add((Object*)String.withCString("d3"));
            fpCaller.add((Object*)String.withCString("d4"));
            fpCaller.add((Object*)String.withCString("d5"));
            fpCaller.add((Object*)String.withCString("d6"));
            }
        _fpSeedReg = new Array();
        _fpSeedLo = new Array();
        _fpSeedHi = new Array();
        if (fnHasVector)
            vecHomeSeeds(fn, fpCaller);

        assignTier(fn, gp, gpCallee, gpCaller);
        assignTier(fn, fp, fpCallee, fpCaller);
        _fpSeedReg = (Array*)0;
        sortSaved(gpCallee, fpCallee);
        coalescePhiInputs(fn, gpCallee, fpCallee);
        coalesceArmPhis(fn, gpCallee, fpCallee);
    }

    // ── An arm's phi, coalesced (#22) ────────────────────────────────────
    //
    // A Select made a branch is B: ...; branch to A or J. A: w = f(u); J. J:
    // P = phi(u from B, w from A). Its copies are `mov P, u` before B's branch
    // and `mov P, w` at A's end. When u and w both take P's register R, both
    // go: R holds u from its def, A overwrites it with w, J reads R. Sound
    // when nothing reads u after A writes w (u is read only in B, in A up to
    // w's def, and by P), w is read only in A and by P, and no other value
    // homed in R overlaps any of the three.
    void coalesceArmPhis(IRFunc* fn, Array* gpCallee, Array* fpCallee)
    {
        if (_fwdPhi == (Map*)0 || _fwdPhi.count() == (u32)0) return;
        // Once per function, so the test per phi is linear in its blocks: how
        // many operands read each value, and the values homed in each register.
        Map* cnt = new Map();
        Map* refs = new Map();       // block -> the terminator operands that branch to it
        for (u32 bi = (u32)0; bi < fn.blocks().count(); bi = bi + (u32)1) {
            IRBlock* o = (IRBlock*)fn.blocks().get(bi);
            countUses(cnt, o.phis());
            countUses(cnt, o.insns());
            IRInsn* ot = o.term();
            if (ot == (IRInsn*)0) continue;
            countUsesIn(cnt, ot);
            for (u32 k = (u32)0; k < ot.ops().count(); k = k + (u32)1) {
                IRBlock* tb = ((IROperand*)ot.ops().get(k)).blk();
                if (tb == (IRBlock*)0) continue;
                Object* c = refs.get((Hashable*)tb);
                refs.set((Hashable*)tb, (Object*)Number.withU32((c == (Object*)0 ? (u32)0 : ((Number*)c).asU32()) + (u32)1));
            }
        }
        Map* byReg = new Map();
        Array* hk = _home.allKeys();
        for (u32 i = (u32)0; i < hk.count(); i = i + (u32)1)
            regListAdd(byReg, (String*)_home.get((Hashable*)hk.get(i)), (IRValue*)hk.get(i));
        for (u32 ji = (u32)0; ji < fn.blocks().count(); ji = ji + (u32)1) {
            IRBlock* J = (IRBlock*)fn.blocks().get(ji);
            for (u32 pi = (u32)0; pi < J.phis().count(); pi = pi + (u32)1) {
                IRInsn* P = (IRInsn*)J.phis().get(pi);
                IRValue* pv = P.res();
                if (pv == (IRValue*)0 || !inMap(_fwdPhi, pv) || P.ops().count() != (u32)4) continue;
                Object* rh = _home.get((Hashable*)pv);
                if (rh == (Object*)0) continue;
                String* R = (String*)rh;
                // Which incoming block is the arm: one predecessor, B, and
                // one successor, J.
                for (u32 side = (u32)0; side < (u32)2; side = side + (u32)1) {
                    IRBlock* A = ((IROperand*)P.ops().get((u32)2 * side)).blk();
                    IRBlock* B = ((IROperand*)P.ops().get((u32)2 * ((u32)1 - side))).blk();
                    IROperand* wo = (IROperand*)P.ops().get((u32)2 * side + (u32)1);
                    IROperand* uo = (IROperand*)P.ops().get((u32)2 * ((u32)1 - side) + (u32)1);
                    if (A == (IRBlock*)0 || B == (IRBlock*)0 || A == B) continue;
                    if (wo.kind() != (u8)OPK_USE || uo.kind() != (u8)OPK_USE) continue;
                    IRValue* w = wo.val();
                    IRValue* u = uo.val();
                    if (w == (IRValue*)0 || u == (IRValue*)0 || w == u || u == pv || w == pv) continue;
                    if (armPhiOk(fn, J, A, B, P, u, w, R, gpCallee, fpCallee, cnt, byReg, refs)) {
                        for (u32 q = (u32)0; q < (u32)2; q = q + (u32)1) {
                            IRValue* v = q == (u32)0 ? u : w;
                            Object* old = _home.get((Hashable*)v);
                            if (old != (Object*)0) regListRemove(byReg, (String*)old, v);
                            _home.set((Hashable*)v, (Object*)R);
                            regListAdd(byReg, R, v);
                        }
                    }
                    break;
                }
            }
        }
    }

    static void countUses(Map* cnt, Array* list)
    {
        for (u32 i = (u32)0; i < list.count(); i = i + (u32)1)
            countUsesIn(cnt, (IRInsn*)list.get(i));
    }

    static void countUsesIn(Map* cnt, IRInsn* n)
    {
        for (u32 k = (u32)0; k < n.ops().count(); k = k + (u32)1) {
            IROperand* o = (IROperand*)n.ops().get(k);
            if (o.kind() != (u8)OPK_USE || o.val() == (IRValue*)0) continue;
            Object* c = cnt.get((Hashable*)o.val());
            cnt.set((Hashable*)o.val(), (Object*)Number.withU32((c == (Object*)0 ? (u32)0 : ((Number*)c).asU32()) + (u32)1));
        }
    }

    static u32 blockRefs(IRInsn* t, IRBlock* b)
    {
        u32 c = (u32)0;
        if (t != (IRInsn*)0)
            for (u32 k = (u32)0; k < t.ops().count(); k = k + (u32)1)
                if (((IROperand*)t.ops().get(k)).blk() == b) c = c + (u32)1;
        return c;
    }

    static u32 usesOf(IRInsn* n, IRValue* v)
    {
        u32 c = (u32)0;
        for (u32 k = (u32)0; k < n.ops().count(); k = k + (u32)1) {
            IROperand* o = (IROperand*)n.ops().get(k);
            if (o.kind() == (u8)OPK_USE && o.val() == v) c = c + (u32)1;
        }
        return c;
    }

    // The register a home names, whatever its view: `w19` and `x19` are one,
    // `s8`, `d8` and `v8` another (sameArm64Reg).
    static String* regKey(String* r)
    {
        u8 c = r.byteAt((u32)0);
        String* k = String.withCString((c == (u8)'w' || c == (u8)'x') ? "g" : "f");
        k.append(r.substringFromByte((u32)1));
        return k;
    }

    static void regListAdd(Map* byReg, String* r, IRValue* v)
    {
        String* k = regKey(r);
        Array* l = (Array*)byReg.get((Hashable*)k);
        if (l == (Array*)0) { l = new Array(); byReg.set((Hashable*)k, (Object*)l); }
        l.add((Object*)v);
    }

    static void regListRemove(Map* byReg, String* r, IRValue* v)
    {
        Array* l = (Array*)byReg.get((Hashable*)regKey(r));
        if (l == (Array*)0) return;
        for (u32 i = (u32)0; i < l.count(); i = i + (u32)1)
            if ((IRValue*)l.get(i) == v) { l.removeAt(i); return; }
    }

    bool armPhiOk(IRFunc* fn, IRBlock* J, IRBlock* A, IRBlock* B, IRInsn* P, IRValue* u, IRValue* w,
                  String* R, Array* gpCallee, Array* fpCallee, Map* cnt, Map* byReg, Map* refs)
    {
        // A: B's only successor-arm, a single block straight to J.
        IRInsn* at = A.term();
        if (at == (IRInsn*)0 || !at.isOp(opBranch) || at.ops().count() < 1
            || ((IROperand*)at.ops().get((u32)0)).blk() != J || A.phis().count() != (u32)0) return false;
        IRInsn* bt = B.term();
        if (bt == (IRInsn*)0 || !bt.isOp(opCondBranch)) return false;
        bool bToA = false;
        for (u32 k = (u32)1; k < bt.ops().count(); k = k + (u32)1)
            if (((IROperand*)bt.ops().get(k)).blk() == A) bToA = true;
        if (!bToA) return false;
        // A has one predecessor: every branch to it is B's (or A's own).
        Object* ra = refs.get((Hashable*)A);
        if ((ra == (Object*)0 ? (u32)0 : ((Number*)ra).asU32()) != blockRefs(bt, A) + blockRefs(at, A)) return false;
        // Types and kinds.
        for (u32 q = (u32)0; q < (u32)2; q = q + (u32)1) {
            IRValue* v = q == (u32)0 ? u : w;
            String* vt = v.ty();
            if (vt == (String*)0 || isMemTy(vt) || isAggTy(vt) || isVecTy(vt)) return false;
            if (isFPReg(R) != CgCommon.isFloatTy(vt)) return false;
            if (inMap(_phiOf, v) || inSet(_addrTaken, v) || !hasIvl(v)) return false;
            if (inSet(_crossCall, v) && !(hasStr(gpCallee, R) || hasStr(fpCallee, R))) return false;
        }
        // w is made in A; u is read only in B, in A up to w's def, and by P.
        i32 wAt = (i32)-1;
        for (u32 i = (u32)0; i < A.insns().count(); i = i + (u32)1)
            if (((IRInsn*)A.insns().get(i)).res() == w) wAt = (i32)i;
        if (wAt < (i32)0) return false;
        // Counted, not searched: every read of u is in B, in A up to w's
        // def, or P's; every read of w is in A or P's.
        u32 uIn = usesOf(P, u);
        u32 wIn = usesOf(P, w);
        for (u32 i = (u32)0; i < B.insns().count(); i = i + (u32)1)
            uIn = uIn + usesOf((IRInsn*)B.insns().get(i), u);
        if (B.term() != (IRInsn*)0) uIn = uIn + usesOf(B.term(), u);
        for (u32 i = (u32)0; i < A.insns().count(); i = i + (u32)1) {
            if ((i32)i <= wAt) uIn = uIn + usesOf((IRInsn*)A.insns().get(i), u);
            wIn = wIn + usesOf((IRInsn*)A.insns().get(i), w);
        }
        if (A.term() != (IRInsn*)0) wIn = wIn + usesOf(A.term(), w);
        Object* cu = cnt.get((Hashable*)u);
        Object* cw = cnt.get((Hashable*)w);
        if ((cu == (Object*)0 ? (u32)0 : ((Number*)cu).asU32()) != uIn) return false;
        if ((cw == (Object*)0 ? (u32)0 : ((Number*)cw).asU32()) != wIn) return false;
        // Nothing else in R over the hull of u, w and P.
        i32 lo = ivlStart(u);
        i32 hi = ivlEnd(u);
        IRValue* pv = P.res();
        if (ivlStart(w) < lo) lo = ivlStart(w);
        if (ivlEnd(w) > hi) hi = ivlEnd(w);
        if (ivlStart(pv) < lo) lo = ivlStart(pv);
        if (ivlEnd(pv) > hi) hi = ivlEnd(pv);
        Array* ks = (Array*)byReg.get((Hashable*)regKey(R));
        for (u32 i = (u32)0; ks != (Array*)0 && i < ks.count(); i = i + (u32)1) {
            IRValue* v = (IRValue*)ks.get(i);
            if (v == u || v == w || v == pv) continue;
            if (!hasIvl(v)) return false;
            if (ivlStart(v) <= hi && lo <= ivlEnd(v)) return false;
        }
        return true;
    }

    // ── Phi-input coalescing ─────────────────────────────────────────────
    //
    // A loop-carried accumulator `v = phi + x` computes the new value in
    // scratch, spills it, and the back-edge phi copy reloads it into the phi's
    // home R — a spill and a reload every iteration, plus a spill across any
    // call in between. Giving v the SAME home R produces it straight into R and
    // collapses the back-edge copy to the no-op move the phi emitter already
    // drops. Allocation only; nothing about emission changes.
    //
    // Soundness rests on REGISTER liveness, not SSA liveness. Inside the body R
    // holds the current-iteration value P up to the instruction that makes v
    // (which reads P, then writes R), after which P must not be read again in
    // the body. A use of P outside the body is a loop-exit read of the carried
    // value, and after the loop R holds the final v — so those reads are
    // satisfied by R too.
    // In a loop of several blocks, may the back-edge value v take its phi P's
    // register? Yes when, within an iteration, nothing reads P after v is
    // written: no read later in v's block, none in a block reachable from it
    // without passing the header (which is where P becomes v anyway). A read
    // includes one made at a consumer: a fused or folded instruction reads its
    // producer's operands where it is emitted (a shared fmadd, an address fold
    // into a load, a compare fused into a branch), so the readers of P's
    // readers, two levels down, count too. A phi reading P itself is refused
    // outright (its edge copy reads P late); one reading a value made from P
    // reads that value's own register, so it does not count. So is an inner
    // cycle through v's block that does not pass the header. mandelbrot's y = 2*x*y + cy is the case: its
    // copy at the bottom of the loop was 11% of the loop.
    bool coalesceAcross(IRFunc* fn, IRValue* P, IRValue* v, u32 ti)
    {
        u32 nb = fn.blocks().count();
        // Positions as numberBlocks counts them: each phi, insn and terminator.
        Map* posOf = new Map();      // IRInsn -> position
        Map* blkOf = new Map();      // IRInsn -> block index
        i32 pos = (i32)0;
        i32 dBlk = (i32)-1;
        i32 dPos = (i32)-1;
        for (u32 bi = (u32)0; bi < nb; bi = bi + (u32)1) {
            IRBlock* b = (IRBlock*)fn.blocks().get(bi);
            for (u32 i = (u32)0; i < b.phis().count(); i = i + (u32)1) {
                IRInsn* ph = (IRInsn*)b.phis().get(i);
                if (ph.res() == v) return false;          // v a phi: not this case
                if (insnReads(ph, P)) return false;
                pos = pos + (i32)1;
            }
            for (u32 i = (u32)0; i < b.insns().count(); i = i + (u32)1) {
                IRInsn* n = (IRInsn*)b.insns().get(i);
                posOf.set((Hashable*)n, (Object*)Number.withI32(pos));
                blkOf.set((Hashable*)n, (Object*)Number.withI32((i32)bi));
                if (n.res() == v) { dBlk = (i32)bi; dPos = pos; }
                pos = pos + (i32)1;
            }
            if (b.term() != (IRInsn*)0) {
                posOf.set((Hashable*)b.term(), (Object*)Number.withI32(pos));
                blkOf.set((Hashable*)b.term(), (Object*)Number.withI32((i32)bi));
                pos = pos + (i32)1;
            }
        }
        if (dBlk < (i32)0) return false;
        // The values read from P one level down (v aside: its readers read v).
        Array* lvl = new Array();
        lvl.add((Object*)P);
        Array* readers = new Array();    // IRInsn@ reading P or a level-1/2 value
        for (u32 depth = (u32)0; depth < (u32)3; depth = depth + (u32)1) {
            Array* next = new Array();
            for (u32 bi = (u32)0; bi < nb; bi = bi + (u32)1) {
                IRBlock* b = (IRBlock*)fn.blocks().get(bi);
                u32 cnt = b.insns().count() + (b.term() != (IRInsn*)0 ? (u32)1 : (u32)0);
                for (u32 i = (u32)0; i < cnt; i = i + (u32)1) {
                    IRInsn* n = i < b.insns().count() ? (IRInsn*)b.insns().get(i) : b.term();
                    bool hit = false;
                    for (u32 k = (u32)0; k < lvl.count() && !hit; k = k + (u32)1)
                        if (insnReads(n, (IRValue*)lvl.get(k))) hit = true;
                    if (!hit) continue;
                    if (!readers.contains((Object*)n)) readers.add((Object*)n);
                    if (n.res() != (IRValue*)0 && n.res() != v && depth < (u32)2 && !next.contains((Object*)n.res()))
                        next.add((Object*)n.res());
                }
            }
            lvl = next;
            if (lvl.count() == (u32)0) break;
        }
        // Blocks reachable from v's block without entering the header.
        Array* reach = new Array();
        Array* work = new Array();
        work.add((Object*)Number.withI32(dBlk));
        while (work.count() > (u32)0) {
            i32 c = ((Number*)work.get(work.count() - (u32)1)).asI32();
            work.removeAt(work.count() - (u32)1);
            IRInsn* t = ((IRBlock*)fn.blocks().get((u32)c)).term();
            if (t == (IRInsn*)0) continue;
            for (u32 k = (u32)0; k < t.ops().count(); k = k + (u32)1) {
                IROperand* o = (IROperand*)t.ops().get(k);
                if (o.kind() != (u8)OPK_BLOCK || o.blk() == (IRBlock*)0) continue;
                i32 si = blockIndexOf(fn, o.blk());
                if (si < (i32)0 || (u32)si == ti) continue;
                if (si == dBlk) return false;              // a cycle missing the header
                bool seen = false;
                for (u32 q = (u32)0; q < reach.count() && !seen; q = q + (u32)1)
                    if (((Number*)reach.get(q)).asI32() == si) seen = true;
                if (seen) continue;
                reach.add((Object*)Number.withI32(si));
                work.add((Object*)Number.withI32(si));
            }
        }
        for (u32 i = (u32)0; i < readers.count(); i = i + (u32)1) {
            IRInsn* n = (IRInsn*)readers.get(i);
            Object* po = posOf.get((Hashable*)n);
            if (po == (Object*)0) return false;
            i32 rb = ((Number*)blkOf.get((Hashable*)n)).asI32();
            i32 rpos = ((Number*)po).asI32();
            if (rb == dBlk && rpos > dPos) return false;
            for (u32 q = (u32)0; q < reach.count(); q = q + (u32)1)
                if (((Number*)reach.get(q)).asI32() == rb) return false;
        }
        return true;
    }

    static bool insnReads(IRInsn* n, IRValue* x)
    {
        for (u32 k = (u32)0; k < n.ops().count(); k = k + (u32)1) {
            IROperand* o = (IROperand*)n.ops().get(k);
            if (o.kind() == (u8)OPK_USE && o.val() == x) return true;
        }
        return false;
    }

    void coalescePhiInputs(IRFunc* fn, Array* gpCallee, Array* fpCallee)
    {
        u32 nb = fn.blocks().count();
        // Definition block, per value, so "defined inside the loop body" is a
        // question about block indices.
        Map* defBlk = new Map();
        for (u32 bi = (u32)0; bi < nb; bi = bi + (u32)1) {
            IRBlock* b = (IRBlock*)fn.blocks().get(bi);
            noteDefBlocks(defBlk, b.phis(), bi);
            noteDefBlocks(defBlk, b.insns(), bi);
            if (b.term() != (IRInsn*)0 && b.term().res() != (IRValue*)0)
                defBlk.set((Hashable*)b.term().res(), (Object*)Number.with((i32)bi));
        }
        Array* coalesced = new Array();
        for (u32 si = (u32)0; si < nb; si = si + (u32)1) {
            IRBlock* src = (IRBlock*)fn.blocks().get(si);
            IRInsn* term = src.term();
            if (term == (IRInsn*)0) continue;
            for (u32 k = (u32)0; k < term.ops().count(); k = k + (u32)1) {
                IROperand* to = (IROperand*)term.ops().get(k);
                if (to.kind() != (u8)OPK_BLOCK || to.blk() == (IRBlock*)0) continue;
                i32 ti = blockIndexOf(fn, to.blk());
                if (ti < (i32)0 || (u32)ti > si) continue;      // not a back edge
                IRBlock* header = to.blk();
                for (u32 pi = (u32)0; pi < header.phis().count(); pi = pi + (u32)1) {
                    IRInsn* phi = (IRInsn*)header.phis().get(pi);
                    if (phi.res() == (IRValue*)0) continue;
                    if (hasVal(coalesced, phi.res())) continue;
                    Object* rh = _home.get((Hashable*)phi.res());
                    if (rh == (Object*)0) continue;             // the phi is unhomed
                    String* R = (String*)rh;
                    IROperand* vo = phiSourceFrom(phi, src);
                    if (vo == (IROperand*)0 || vo.kind() != (u8)OPK_USE) continue;
                    IRValue* vIn = vo.val();
                    if (vIn == (IRValue*)0 || vIn == phi.res()) continue;
                    // v may already have a home: re-home it onto R, which is
                    // exclusive to the phi so nothing else contends. Not if it
                    // is itself a phi result, though — that is a nested
                    // accumulator, and taking its register just pushes the copy
                    // inward.
                    Object* vh = _home.get((Hashable*)vIn);
                    if (vh != (Object*)0) {
                        if (((String*)vh).equals(R)) continue;
                        if (inSet(_phiRes, vIn)) continue;
                    }
                    if (inSet(_addrTaken, vIn)) continue;
                    String* vt = vIn.ty();
                    if (vt == (String*)0) continue;
                    if (isMemTy(vt) || isAggTy(vt) || IRType.is(vt, tyVoid)) continue;
                    if (isFPReg(R) != CgCommon.isFloatTy(vt)) continue;
                    Object* db = defBlk.get((Hashable*)vIn);
                    if (db == (Object*)0) continue;
                    i32 dbi = ((Number*)db).asI32();
                    if (dbi < ti || dbi > (i32)si) continue;    // must be in the body
                    // PRECISE interference. With doubled positions the back-edge
                    // value `v = P op x` is defined exactly at P's last read, so
                    // v.start = 2p+1 > P.end = 2p and the two are disjoint —
                    // while a value still live past the step (a pointer whose OLD
                    // value is dereferenced after `p = p.next`) overlaps and is
                    // rejected.
                    if (!hasIvl(phi.res()) || !hasIvl(vIn)) continue;
                    i32 ps = ivlStart(phi.res());
                    i32 pe = ivlEnd(phi.res());
                    // In a SINGLE-BLOCK loop (header == latch, as rotation leaves
                    // a simple loop) v's LINEAR start, not the loop-extended
                    // one. The extension drags every value live out of the latch
                    // back to the header, so a register shared with some other
                    // value is not clobbered next iteration. Nothing else shares
                    // here — the phi's register is exclusive to it — and in one
                    // block linear order IS execution order, so the only question
                    // is whether P is read after v is written: the linear test.
                    // Across several blocks linear order is not execution order,
                    // and taking the linear start there miscompiled the compiler.
                    Object* lsv = (_linearStart == (Map*)0 || (u32)ti != si) ? (Object*)0 : _linearStart.get((Hashable*)vIn);
                    i32 vs = lsv != (Object*)0 ? ((Number*)lsv).asI32() : ivlStart(vIn);
                    i32 ve = ivlEnd(vIn);
                    // Across several blocks the extended start always overlaps;
                    // there the question is asked of the CFG instead (see
                    // coalesceAcross).
                    if (vs <= pe && ps <= ve
                        && ((u32)ti == si || !coalesceAcross(fn, phi.res(), vIn, (u32)ti))) continue;
                    // A caller-saved phi home is only safe for v when v crosses
                    // no call: a call AFTER the phi's last body use leaves the
                    // phi caller-saveable but can still sit inside v's range.
                    // Any register outside the callee-saved sets is clobbered
                    // by a call — the argument tier x0-x7 included, which the
                    // caller-saved list does not name.
                    if (inSet(_crossCall, vIn)
                     && !(hasStr(gpCallee, R) || hasStr(fpCallee, R))) continue;
                    _home.set((Hashable*)vIn, (Object*)R);
                    addVal(coalesced, phi.res());
                }
            }
        }
    }

    static void noteDefBlocks(Map* m, Array* list, u32 bi)
    {
        for (u32 i = (u32)0; i < list.count(); i = i + (u32)1) {
            IRInsn* n = (IRInsn*)list.get(i);
            if (n.res() != (IRValue*)0) m.set((Hashable*)n.res(), (Object*)Number.with((i32)bi));
        }
    }

    bool hasIvl(IRValue* v)
    { return _start.get((Hashable*)v) != (Object*)0 && _end.get((Hashable*)v) != (Object*)0; }

    i32 ivlStart(IRValue* v) { return ((Number*)_start.get((Hashable*)v)).asI32(); }
    i32 ivlEnd(IRValue* v)   { return ((Number*)_end.get((Hashable*)v)).asI32(); }

    // Eligible values. Address-taken stays in its slot (something reads it
    // through a pointer); memory tokens, aggregates, voids and vectors are not
    // GP/FP scalars; a value nothing reads is not worth a register.
    //
    // A float is homed ONLY when it is loop-resident. Float homes live in
    // d8-d15, but feeding and retrieving them across call boundaries needs a
    // GP<->FP fmov each way, and in straight-line float code those brackets
    // cost more than the slot traffic they replace. A loop-carried FP
    // accumulator is the case where the per-iteration reload saved dwarfs the
    // one-time bracket. GP values have no such penalty, so they are not gated.
    void selectCandidates(IRFunc* fn, Array* gp, Array* fp)
    {
        Array* all = new Array();
        collectKeys(all, fn);
        for (u32 i = (u32)0; i < all.count(); i = i + (u32)1) {
            IRValue* v = (IRValue*)all.get(i);
            String* t = v.ty();
            if (t == (String*)0) continue;
            if (inSet(_addrTaken, v)) continue;
            if (isMemTy(t) || isAggTy(t) || isVecTy(t)
                || IRType.is(t, tyVoid)) continue;
            if (useCount(v) == (u32)0) continue;
            // Every float is a candidate, in a loop or not (the reference
            // explains); the rank still puts loop values first.
            if (CgCommon.isFloatTy(t)) {
                fp.add((Object*)v);
            } else {
                gp.add((Object*)v);
            }
        }
    }

    // Loop depth first, then use count, both descending; ties keep their
    // order. Each value's key is read once (#335): comparing through the
    // maps cost four lookups per comparison.
    void sortByHotness(Array* a)
    {
        u32 n = a.count();
        if (n < (u32)2) return;
        u64* key = new u64[n];
        for (u32 i = (u32)0; i < n; i = i + (u32)1) {
            IRValue* v = (IRValue*)a.get(i);
            key[i] = ((u64)hotDepthOf(v) << (u64)32) | (u64)useCount(v);
        }
        // A bottom-up merge sort of the indices (#335; was an insertion
        // sort): the right run's element goes first only when its key is
        // strictly greater, so ties keep their order.
        u32* src = new u32[n];
        u32* dst = new u32[n];
        for (u32 i = 0; i < n; i = i + 1)
            src[i] = i;
        u32 width = 1;
        while (width < n) {
            u32 lo = 0;
            while (lo < n) {
                u32 mid = lo + width < n ? lo + width : n;
                u32 hi = mid + width < n ? mid + width : n;
                u32 x = lo;
                u32 y = mid;
                for (u32 k = lo; k < hi; k = k + 1) {
                    if (x >= mid || (y < hi && key[src[y]] > key[src[x]])) {
                        dst[k] = src[y];
                        y = y + 1;
                    } else {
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
        delete key;
    }


    // One tier pass. Registers are tried caller-saved first (no prologue save
    // needed) then callee-saved; a value live across a call skips the caller
    // tier entirely. A register may be shared by values whose intervals do not
    // overlap — which is what lets an unrolled serial chain, each link dead
    // once the next is computed, pack onto one or two registers instead of
    // spilling around the calls between them.
    // x0-x7 and d0-d7: the argument registers, which a PARAMETER may not be
    // homed in.
    static bool isArgReg(String* r)
    {
        return r.equals(String.withCString("d3")) || r.equals(String.withCString("d4"))
            || r.equals(String.withCString("d5")) || r.equals(String.withCString("d6"))
            || r.equals(String.withCString("x0")) || r.equals(String.withCString("x1"))
            || r.equals(String.withCString("x2")) || r.equals(String.withCString("x3"))
            || r.equals(String.withCString("x4")) || r.equals(String.withCString("x5"))
            || r.equals(String.withCString("x6")) || r.equals(String.withCString("x7"));
    }

    static bool gpScalarTy(String* t)
    {
        return t != (String*)0 && !(isAggTy(t) || isVecTy(t) || isMemTy(t) || CgCommon.isFloatTy(t)
                                    || IRType.is(t, tyVoid));
    }

    bool isParamValue(IRFunc* fn, IRValue* v)
    {
        for (u32 i = (u32)0; i < fn.params().count(); i = i + (u32)1)
            if ((IRValue*)fn.params().get(i) == v)
                return true;
        return false;
    }

    void assignTier(IRFunc* fn, Array* cands, Array* callee, Array* caller)
    {
        Array* regs = new Array();
        for (u32 i = (u32)0; i < caller.count(); i = i + (u32)1) regs.add(caller.get(i));
        for (u32 i = (u32)0; i < callee.count(); i = i + (u32)1) regs.add(callee.get(i));
        u32 nCaller = caller.count();

        // A parameter's OWN arrival register (the reference explains): homed
        // there, its prologue move is `mov x0, x0` and vanishes. Only when
        // every parameter is a GP scalar or pointer, so parameter k arrives in
        // xk, and not in a checked build. A C function's hidden result pointer
        // (`abi: sret`) arrives in x8 and the others from x0 as if it were not
        // there (spillParams), so it has no own register and parameter k has
        // x(k-1). Counting it put each one register up: the prologue's copies
        // became a chain that overwrote a parameter before it was read.
        Map* ownArg = new Map();
        if (_msFns == (Array*)0) {
            u32 nUser = fn.params().count();
            if (nUser > (u32)0 && isMemTy(((IRValue*)fn.params().get(nUser - (u32)1)).ty()))
                nUser = nUser - (u32)1;
            u32 first = (fn.sretParam() && nUser > (u32)0) ? (u32)1 : (u32)0;
            bool allGP = nUser - first <= (u32)8;
            for (u32 p = first; p < nUser && allGP; p = p + (u32)1) {
                String* pt = ((IRValue*)fn.params().get(p)).ty();
                if (pt == (String*)0 || isAggTy(pt) || isVecTy(pt) || isMemTy(pt) || CgCommon.isFloatTy(pt)
                    || IRType.is(pt, tyVoid))
                    allGP = false;
            }
            if (allGP)
                for (u32 p = first; p < nUser; p = p + (u32)1) {
                    String* rn = String.withCString("x");
                    rn.append(String.withU32(p - first));
                    ownArg.set((Hashable*)fn.params().get(p), (Object*)rn);
                }
        }
        // The same for a call's integer result, which arrives in x0, and a
        // returned value, which leaves through it (the reference explains).
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1) {
            IRBlock* pb = (IRBlock*)fn.blocks().get(b);
            for (u32 i = (u32)0; i < pb.insns().count(); i = i + (u32)1) {
                IRInsn* pi = (IRInsn*)pb.insns().get(i);
                u16 op = pi.opc();
                if (!(op == opCall || op == opCallIndirect
                      || op == opVTblDispatch
                      || op == opProtoDispatch))
                    continue;
                if (pi.res() == (IRValue*)0 || !gpScalarTy(pi.res().ty())) continue;
                if (ownArg.get((Hashable*)pi.res()) != (Object*)0) continue;
                ownArg.set((Hashable*)pi.res(), (Object*)String.withCString("x0"));
            }
            IRInsn* rt = pb.term();
            if (rt != (IRInsn*)0 && rt.isOp(opReturn))
                for (u32 q = (u32)0; q < rt.ops().count(); q = q + (u32)1) {
                    IROperand* o = (IROperand*)rt.ops().get(q);
                    if (o.kind() != (u8)OPK_USE) continue;
                    IRValue* rv = o.val();
                    if (rv != (IRValue*)0 && gpScalarTy(rv.ty()) && ownArg.get((Hashable*)rv) == (Object*)0)
                        ownArg.set((Hashable*)rv, (Object*)String.withCString("x0"));
                    break;
                }
        }

        // Per register: the intervals already placed there, as start, end
        // pairs, and whether a phi has claimed it exclusively.
        Array* ivl = new Array();
        Array* excl = new Array();
        for (u32 i = (u32)0; i < regs.count(); i = i + (u32)1) {
            ivl.add((Object*)new LiveVec());
            excl.add((Object*)Number.withU32((u32)0));
        }
        // The vector values on the float registers (vecHomeSeeds).
        for (u32 q = (u32)0; _fpSeedReg != (Array*)0 && q < _fpSeedReg.count(); q = q + (u32)1)
            for (u32 r = (u32)0; r < regs.count(); r = r + (u32)1)
                if (((String*)regs.get(r)).equals((String*)_fpSeedReg.get(q))) {
                    LiveVec* sv = (LiveVec*)ivl.get(r);
                    sv.push((u32)((Number*)_fpSeedLo.get(q)).asI32());
                    sv.push((u32)((Number*)_fpSeedHi.get(q)).asI32());
                }

        for (u32 c = (u32)0; c < cands.count(); c = c + (u32)1) {
            IRValue* v = (IRValue*)cands.get(c);
            i32 s = startOf(v);
            i32 e = endOf(v);
            bool isPhi = inSet(_phiRes, v) && !inMap(_fwdPhi, v);
            bool mayCaller = !inSet(_crossCall, v);
            bool isParam = isParamValue(fn, v);
            u32 chosen = regs.count();
            Object* own = (mayCaller && !isPhi) ? ownArg.get((Hashable*)v) : (Object*)0;
            if (own != (Object*)0) {
                for (u32 r = (u32)0; r < regs.count(); r = r + (u32)1) {
                    if (!((String*)regs.get(r)).equals((String*)own)) continue;
                    if (((Number*)excl.get(r)).asU32() != (u32)0) break;
                    if (!overlapsAny((LiveVec*)ivl.get(r), s, e)) chosen = r;
                    break;
                }
            }
            for (u32 r = (u32)0; r < regs.count() && chosen == regs.count(); r = r + (u32)1) {
                if (!mayCaller && r < nCaller) continue;
                if (isParam && isArgReg((String*)regs.get(r))) continue;
                if (((Number*)excl.get(r)).asU32() != (u32)0) continue;
                LiveVec* rv = (LiveVec*)ivl.get(r);
                if (isPhi) {
                    // A phi's register is written by the predecessor-edge
                    // copies, whose timing the interval model does not model,
                    // so it must be untouched by anything else.
                    if (rv.count() == 0) { chosen = r; break; }
                    continue;
                }
                if (!overlapsAny(rv, s, e)) { chosen = r; break; }
            }
            if (chosen == regs.count()) continue;      // unhomed: stays in its slot
            String* reg = (String*)regs.get(chosen);
            _home.set((Hashable*)v, (Object*)reg);
            LiveVec* cv = (LiveVec*)ivl.get(chosen);
            cv.push((u32)s);
            cv.push((u32)e);
            if (isPhi) excl.set(chosen, (Object*)Number.withU32((u32)1));
            if (chosen >= nCaller && !hasStr(_savedRegs, reg))
                _savedRegs.add((Object*)reg);
        }
        for (u32 r = (u32)0; r < ivl.count(); r = r + (u32)1)
            ((LiveVec*)ivl.get(r)).release();
    }

    // Does [s, e] meet any of the start, end pairs in iv?
    static bool overlapsAny(LiveVec* iv, i32 s, i32 e)
    {
        for (u32 k = (u32)0; k + 1 < iv.count(); k = k + (u32)2)
            if (s <= (i32)iv.get(k + 1) && (i32)iv.get(k) <= e) return true;
        return false;
    }

    // The registers fn's asm blocks name in `: clobbers(...)`, as the parser's
    // target-neutral mask (Node.asmClobberBit): an Asm's operand 1, I64 when
    // a list was given, I16 -1 when not (#834).
    static i64 asmClobberMask(IRFunc* fn)
    {
        i64 m = (i64)0;
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1) {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1) {
                IRInsn* n = (IRInsn*)bb.insns().get(i);
                if (!n.isOp(opAsm) || n.ops().count() < (u32)2) continue;
                IROperand* o = (IROperand*)n.ops().get((u32)1);
                if (o.kind() == (u8)OPK_IMMI && o.imm() >= (i64)0)
                    m = m | o.imm();
            }
        }
        return m;
    }

    // The prologue and every epilogue walk _savedRegs together, so the order
    // has to be stable rather than discovery order.
    void sortSaved(Array* gpCallee, Array* fpCallee)
    {
        Array* sorted = new Array();
        for (u32 i = (u32)0; i < gpCallee.count(); i = i + (u32)1)
            if (hasStr(_savedRegs, (String*)gpCallee.get(i))) sorted.add(gpCallee.get(i));
        for (u32 i = (u32)0; i < fpCallee.count(); i = i + (u32)1)
            if (hasStr(_savedRegs, (String*)fpCallee.get(i))) sorted.add(fpCallee.get(i));
        _savedRegs = sorted;
    }

    static bool hasStr(Array* a, String* s)
    {
        for (u32 i = (u32)0; i < a.count(); i = i + (u32)1)
            if (((String*)a.get(i)).equals(s)) return true;
        return false;
    }

    // Each value gets max(8, round8(width)) bytes: 8 for every scalar and
    // pointer, and the rounded aggregate size for an aggregate, so a
    // multi-field tuple fits its slot instead of running into the next one.
    // The outgoing-argument area sits at the bottom of the frame, below the
    // saved x29/x30, for any call that passes past x0..x7 / v0..v7.
    // Defs, use counts and the outgoing-argument area. Split out of buildSlots
    // because computeAddrFold READS _defOf yet must run BEFORE slots are
    // assigned: slot colouring runs the live-interval analysis, and that
    // analysis extends a folded address op's base and index forward to the
    // Load/Store that re-materialises them (see noteUses). Colouring on
    // unextended intervals would reuse a slot while a folded address still had
    // to read it — the register allocator's hazard, one level down.
    void collectDefs(IRFunc* fn)
    {
        _defOf = new Map();
        _defSeq = new Map();
        _useCount = new Map();
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1) {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            noteDefs(bb.phis());
            noteDefs(bb.insns());
            if (bb.term() != (IRInsn*)0) noteDef(bb.term());
        }
        // The outgoing-argument area is sized by the widest call in the
        // function, and sits at the very bottom of the frame.
        _maxOutStack = (u32)0;
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1) {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1) {
                u32 want = outStackBytesFor((IRInsn*)bb.insns().get(i));
                if (want > _maxOutStack) _maxOutStack = want;
            }
            if (bb.term() != (IRInsn*)0) {
                u32 want = outStackBytesFor(bb.term());
                if (want > _maxOutStack) _maxOutStack = want;
            }
        }
    }

    // Stable sort by interval start. The STABILITY is what supplies the
    // original's tie-break: it orders equal starts by value id, and this array
    // is built in exactly that sequence. A bottom-up merge sort of the indices
    // with each start read once (#540; it was an insertion sort): the right
    // run's element goes first only when its start is strictly earlier.
    void sortByIntervalStart(Array* a)
    {
        u32 n = a.count();
        if (n < 2) return;
        i32* key = new i32[n];
        u32* src = new u32[n];
        u32* dst = new u32[n];
        for (u32 i = 0; i < n; i = i + 1) {
            key[i] = startOf((IRValue*)a.get(i));
            src[i] = i;
        }
        u32 width = 1;
        while (width < n) {
            u32 lo = 0;
            while (lo < n) {
                u32 mid = lo + width < n ? lo + width : n;
                u32 hi = mid + width < n ? mid + width : n;
                u32 x = lo;
                u32 y = mid;
                for (u32 k = lo; k < hi; k = k + 1) {
                    if (x >= mid || (y < hi && key[src[y]] < key[src[x]])) {
                        dst[k] = src[y];
                        y = y + 1;
                    } else {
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
        delete key;
    }

    // The width a value occupies in the frame: 8, or a whole number of 8s for
    // an aggregate.
    u32 slotWidthOf(IRValue* v)
    {
        u32 w = (u32)8;
        if (v != (IRValue*)0 && isAggTy(v.ty())) {
            u32 a = aggSize(layoutOf(v.ty()));
            w = (a + (u32)7) & ~(u32)7;
            if (w < (u32)8) w = (u32)8;
        }
        return w;
    }

    // May this value SHARE a frame slot with one whose live range does not
    // overlap? Refused, because a shared slot would be silent corruption:
    //   * any function containing inline asm — an asm body may name a slot
    //     directly, and nothing here can see that reference;
    //   * an ADDRESS-TAKEN value, or a declared pinned local — the pointer
    //     outlives the interval by definition;
    //   * an AGGREGATE — its slot is read through field offsets, so a later
    //     occupant would alias the fields;
    //   * a value with no interval, which means the analysis never saw it.
    // Only a value still DEFINED in this function may be coloured -- passes run
    // before codegen (VaArgExpand runs even at -O0) leave dead result ids
    // registered with no def. Derived from the IR, not from interval-map
    // presence: the two compilers agree on every interval they COMPUTE but not
    // on which dead ids they carry.
    Map* _definedVals;

    void buildDefinedSet(IRFunc* fn)
    {
        _definedVals = new Map();
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1) {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            for (u32 i = (u32)0; i < bb.phis().count(); i = i + (u32)1) {
                IRInsn* p = (IRInsn*)bb.phis().get(i);
                if (p.res() != (IRValue*)0) _definedVals.set((Hashable*)p.res(), (Object*)p.res());
            }
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1) {
                IRInsn* n = (IRInsn*)bb.insns().get(i);
                if (n.res() != (IRValue*)0) _definedVals.set((Hashable*)n.res(), (Object*)n.res());
            }
            if (bb.term() != (IRInsn*)0 && bb.term().res() != (IRValue*)0)
                _definedVals.set((Hashable*)bb.term().res(), (Object*)bb.term().res());
        }
    }

    bool slotShareable(IRValue* v, bool hasAsm, Map* noShare)
    {
        if (hasAsm) return false;
        if (v == (IRValue*)0) return false;
        if (_definedVals == (Map*)0 || _definedVals.get((Hashable*)v) == (Object*)0) return false;
        if (isAggTy(v.ty())) return false;
        if (noShare.get((Hashable*)v) != (Object*)0) return false;
        if (_start.get((Hashable*)v) == (Object*)0) return false;
        if (_end.get((Hashable*)v) == (Object*)0) return false;
        return true;
    }

    // Loop-aware START extension shared by slot colouring and register homing.
    // The intervals are LINEAR and the CFG is not: a value defined mid-loop and
    // live across the BACK EDGE is live again at EARLIER positions next
    // iteration, which [def..end] never covers — so a value confined to that
    // earlier region looks disjoint and would be handed the same slot/register,
    // clobbering the loop-carried one (bug 203, register homing). Pulling the
    // START back to the loop header makes the interval span the loop; only
    // lengthens intervals, so it can remove reuse but never introduce a clobber.
    void loopExtendStarts(IRFunc* fn)
    {
            // Every value's start and end, read once: the keys stay and only
            // starts move, which st follows.
            Array* ks = (Array*)0;
            LiveVec* st = (LiveVec*)0;
            LiveVec* en = (LiveVec*)0;
            for (u32 li = (u32)0; li < fn.blocks().count(); li = li + (u32)1) {
                if (_blkEnd == (Array*)0 || li >= _blkEnd.count()) continue;
                IRBlock* lb = (IRBlock*)fn.blocks().get(li);
                if (lb.term() == (IRInsn*)0) continue;
                for (u32 k = (u32)0; k < lb.term().ops().count(); k = k + (u32)1) {
                    IROperand* o = (IROperand*)lb.term().ops().get(k);
                    if (o.kind() != (u8)OPK_BLOCK || o.blk() == (IRBlock*)0) continue;
                    i32 hb = (i32)blockIndexOf(fn, o.blk());
                    if ((u32)hb > li) continue;   // forward edge (or none), not a loop
                    i32 loopLo = hb == (i32)0 ? (i32)0
                        : (i32)2 * (((Number*)_blkEnd.get((u32)(hb - (i32)1))).asI32() + (i32)1);
                    i32 latchEnd = (i32)2 * ((Number*)_blkEnd.get(li)).asI32() + (i32)2;
                    if (ks == (Array*)0) {
                        ks = _start.allKeys();
                        st = new LiveVec();
                        en = new LiveVec();
                        for (u32 q = (u32)0; q < ks.count(); q = q + (u32)1) {
                            st.push((u32)startOf((IRValue*)ks.get(q)));
                            en.push((u32)endOf((IRValue*)ks.get(q)));
                        }
                    }
                    for (u32 q = (u32)0; q < ks.count(); q = q + (u32)1) {
                        if ((i32)en.get(q) < latchEnd) continue;
                        if ((i32)st.get(q) <= loopLo) continue;
                        // ...and it must be DEFINED IN THIS LOOP. Without this
                        // a value defined entirely AFTER the loop still
                        // matched — its end is past the latch and its start is
                        // past the header — and had its start dragged back
                        // across a loop it has nothing to do with. With
                        // several loops in a function the earliest small one
                        // won, so every value in matrix_mul's main started at
                        // the same position: every interval overlapped every
                        // other, no register could ever be reused, and the
                        // allocator degenerated to "the first 22 by rank win,
                        // the rest spill".
                        if ((i32)st.get(q) > latchEnd) continue;
                        st.set(q, (u32)loopLo);
                        _start.set((Hashable*)ks.get(q), (Object*)Number.withI32(loopLo));
                    }
                }
            }
            if (st != (LiveVec*)0) {
                st.release();
                en.release();
            }
    }

    void buildSlots(IRFunc* fn)
    {
        _slot = new Map();
        buildDefinedSet(fn);
        computeIntervals(fn);   // fold-aware: computeAddrFold has already run

        // Loop-aware extension -- without this the colouring is UNSOUND, and
        // that is what made the first attempt miscompile rather than merely
        // under-perform. The intervals are LINEAR and the CFG is not: a value
        // defined mid-loop and live across the BACK EDGE is live again at
        // EARLIER positions next iteration, which [def..end] never covers, so a
        // value confined to that earlier region looks disjoint and would be
        // handed the same slot.
        //
        // A loop-carried value is exactly one the pass already pushed out to the
        // latch's end, since it is live-out there. Pulling its START back to the
        // loop header makes its interval span the loop. Only lengthens
        // intervals, so it can remove reuse but never introduce a clobber.
        loopExtendStarts(fn);
        // Slots go in VALUE-ID order over every id the function ever allocated,
        // gaps included — the frame layout is a function of the id COUNT, not of
        // which ids survive. Walking definitions instead would miss a pinned
        // local (never an instruction result, but it has a slot and an AddrOf
        // that computes it) and would shift every later slot besides.
        // ── Stack-slot COLOURING ────────────────────────────────────────────
        //
        // A slot used to be handed to every value in turn, so the frame was the
        // SUM of everything the function ever defined — a temporary dead after
        // three instructions cost as much as one live throughout. Values whose
        // live ranges do not overlap now share a slot, exactly as registers do.
        //
        // The sequence colouring runs over is the one the ORIGINAL assigns slots
        // to, and bug 065 CHANGED what that is. It used to be "every parsed id
        // in order, then the lowering passes' values in CREATION order", which
        // is what the two lists below used to build. 065 made the original walk
        // the function instead — params, pinned locals, then every result and
        // memory-result in block order, then operand-only uses — and number
        // slots in THAT order, over only the values the function actually
        // contains. Two consequences, both of which this must mirror or the
        // frames differ for the same program:
        //
        //   * ORDER: results and memory-results come before operand-only uses,
        //     across the whole function — not interleaved per instruction.
        //   * MEMBERSHIP: an id the function does not contain gets NO slot. The
        //     old walk added one per id in the table, gaps included, and each
        //     absent id still advanced the offset.
        //
        // Left unmirrored this is not a crash and not wrong code — both frames
        // are valid. It is every fixture differing by the same 236 lines
        // (xcc-diff 0/968), which is the shape a parity bug takes.
        Array* ordered = new Array();
        collectKeys(ordered, fn);

        // A function with inline asm is refused outright; address-taken values
        // and declared pinned locals keep private slots.
        bool hasAsm = false;
        Map* noShare = new Map();
        // Address-taken ONLY — noShare also carries phi values, and a range
        // built from those would cover most of the frame and prove nothing.
        Map* taken = new Map();
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1) {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1) {
                IRInsn* n = (IRInsn*)bb.insns().get(i);
                if (n.isOp(opAsm)) hasAsm = true;
                if (n.isOp(opAddrOf) && n.ops().count() >= 1) {
                    IROperand* o = (IROperand*)n.ops().get((u32)0);
                    if (o.kind() == (u8)OPK_USE && o.val() != (IRValue*)0) {
                        noShare.set((Hashable*)o.val(), (Object*)o.val());
                        taken.set((Hashable*)o.val(), (Object*)o.val());
                    }
                }
            }
        }
        for (u32 i = (u32)0; i < fn.pinned().count(); i = i + (u32)1) {
            IRPinned* p = (IRPinned*)fn.pinned().get(i);
            if (p.val() != (IRValue*)0) {
                noShare.set((Hashable*)p.val(), (Object*)p.val());
                taken.set((Hashable*)p.val(), (Object*)p.val());
            }
        }
        // PHI results and their inputs never share.
        //
        // A phi is realised as a COPY at the end of each predecessor: the
        // incoming value is read there and the phi's slot written there, both at
        // a point where SSA liveness says the phi result is not yet live. A slot
        // shared with anything live on that edge is clobbered by the copy, and no
        // interval reasoning about the phi result can see it -- an independent
        // liveness verifier over this colouring reports ZERO conflicts while the
        // code is still wrong, which is what pointed here. Same shape as the
        // lost-copy bug the homing allocator hit in #683.
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1) {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            for (u32 i = (u32)0; i < bb.phis().count(); i = i + (u32)1) {
                IRInsn* phi = (IRInsn*)bb.phis().get(i);
                if (phi.res() != (IRValue*)0)
                    noShare.set((Hashable*)phi.res(), (Object*)phi.res());
                for (u32 k = (u32)0; k < phi.ops().count(); k = k + (u32)1) {
                    IROperand* o = (IROperand*)phi.ops().get(k);
                    if (o.kind() == (u8)OPK_USE && o.val() != (IRValue*)0)
                        noShare.set((Hashable*)o.val(), (Object*)o.val());
                }
            }
        }

        u32 cur = _maxOutStack + (u32)16;   // [0..maxOut) args, then x29/x30

        // Pass 1: everything that cannot share keeps its own slot, in sequence
        // order, so a function with nothing colourable lays out exactly as before.
        // The aggregates wait for the top of the frame (below).
        Array* aggs = new Array();
        for (u32 i = (u32)0; i < ordered.count(); i = i + (u32)1) {
            IRValue* v = (IRValue*)ordered.get(i);
            if (slotShareable(v, hasAsm, noShare)) continue;
            if (v != (IRValue*)0 && isAggTy(v.ty())) { aggs.add((Object*)v); continue; }
            u32 w = slotWidthOf(v);
            // An aggregate of 16 bytes or more starts on a 16-byte boundary
            // (sp is 16-aligned), so a 16-byte access to it never straddles a
            // cache line. A local array 8 bytes off was what a vectorised loop
            // over it paid for: mem_copy ran 1.6 s against 0.9 s aligned. Only
            // an aggregate is wider than 8, as in the reference.
            if (w >= (u32)16)
                cur = (cur + (u32)15) & ~(u32)15;
            if (v != (IRValue*)0) _slot.set((Hashable*)v, (Object*)Number.with((i32)cur));
            cur = cur + w;
        }

        // Pass 2: colour the rest, greedily, over intervals sorted by start. A
        // slot is reusable once its previous occupant's interval has ENDED —
        // strictly before this one starts, never equal, since doubled positions
        // make a def and a last-use at the same instruction share a number.
        Array* order = new Array();
        for (u32 i = (u32)0; i < ordered.count(); i = i + (u32)1) {
            IRValue* v = (IRValue*)ordered.get(i);
            if (slotShareable(v, hasAsm, noShare)) order.add((Object*)v);
        }
        sortByIntervalStart(order);
        Array* freeSlots = new Array();     // offsets
        Array* freeUntil = new Array();     // the end position of each one's last occupant
        for (u32 i = (u32)0; i < order.count(); i = i + (u32)1) {
            IRValue* v = (IRValue*)order.get(i);
            i32 st = startOf(v);
            i32 en = endOf(v);
            i32 pick = (i32)-1;
            for (u32 k = (u32)0; k < freeSlots.count(); k = k + (u32)1) {
                if (((Number*)freeUntil.get(k)).asI32() < st) {
                    pick = ((Number*)freeSlots.get(k)).asI32();
                    freeSlots.removeAt(k);
                    freeUntil.removeAt(k);
                    break;
                }
            }
            if (pick < (i32)0) { pick = (i32)cur; cur = cur + (u32)8; }
            _slot.set((Hashable*)v, (Object*)Number.with(pick));
            freeSlots.add((Object*)Number.with(pick));
            freeUntil.add((Object*)Number.with(en));
        }
        // A function returning a >16-byte non-HFA aggregate is handed a hidden
        // result pointer in x8; reserve a slot to stow it, since every `return`
        // writes through it and any call in between would clobber x8.
        _sretSaveOffset = (u32)0;
        String* rt = fn.ret();
        if (isAggTy(rt)) {
            IRLayout* rl = layoutOf(rt);
            bool rdbl = false;
            if (aggHFA(rl, &rdbl) == (u32)0 && aggSize(rl) > (u32)16) {
                _sretSaveOffset = cur;
                cur = cur + (u32)8;
            }
        }
        // The spilled vectors' 16-byte slots (allocateVectorRegisters), in the
        // order they were given up, after the value slots. As the reference.
        if (_vSpillOrder != (Array*)0 && _vSpillOrder.count() > (u32)0) {
            cur = (cur + (u32)15) & ~(u32)15;
            for (u32 i = (u32)0; i < _vSpillOrder.count(); i = i + (u32)1) {
                _vSpill.set((Hashable*)_vSpillOrder.get(i), (Object*)Number.withU32(cur));
                cur = cur + (u32)16;
            }
            Array* ak = _vSpillAlias == (Map*)0 ? new Array() : _vSpillAlias.allKeys();
            for (u32 i = (u32)0; i < ak.count(); i = i + (u32)1)
                _vSpill.set((Hashable*)ak.get(i), _vSpill.get((Hashable*)_vSpillAlias.get((Hashable*)ak.get(i))));
        }
        // The aggregates last (#35), just under the canary: a write that runs
        // off the end of a local array meets the guard before it meets another
        // value, a spilled vector or the saved result pointer, as GCC lays its
        // arrays out. A frame with an aggregate always has the canary.
        for (u32 i = (u32)0; i < aggs.count(); i = i + (u32)1) {
            IRValue* v = (IRValue*)aggs.get(i);
            u32 w = slotWidthOf(v);
            if (w >= (u32)16)
                cur = (cur + (u32)15) & ~(u32)15;
            _slot.set((Hashable*)v, (Object*)Number.with((i32)cur));
            cur = cur + w;
        }
        // The frame byte RANGE a taken address could reach: for every
        // address-taken value and every aggregate — which is only ever touched
        // through one — the span from its slot to slot + size. An aggregate
        // occupies ONE slot but spans thousands of bytes, so a rule built on
        // bare slot offsets misses the addresses a pointer walking it reaches.
        _aliasLo = (u32)$FFFF_FFFF;
        _aliasHi = (u32)0;
        for (u32 i = (u32)0; i < ordered.count(); i = i + (u32)1) {
            IRValue* v = (IRValue*)ordered.get(i);
            if (v == (IRValue*)0) continue;
            if (!isAggTy(v.ty()) && taken.get((Hashable*)v) == (Object*)0) continue;
            u32 off = slotOf(v);
            u32 w = slotWidthOf(v);
            if (off < _aliasLo) _aliasLo = off;
            if (off + w > _aliasHi) _aliasHi = off + w;
        }
        if (_aliasLo == (u32)$FFFF_FFFF) { _aliasLo = (u32)0; _aliasHi = (u32)0; }

        // The stack canary: a frame with an aggregate or a taken address (what
        // a write can run along) gets a guard word just above its value slots,
        // under the save area and the caller's frame that such a write would
        // reach next. Stored on entry, compared on every return.
        _canaryOff = (u32)0;
        if (_aliasHi > _aliasLo)
            {
            cur = (cur + (u32)7) & ~(u32)7;
            _canaryOff = cur;
            cur = cur + (u32)16;
            }
        // A `:constantTime` function saves the caller's PSTATE.DIT here and
        // runs with DIT set (#1040, rule 6).
        _ditOff = (u32)0;
        // A function holding a secret, or a `:constantTime` one, zeroes its
        // frame before each return (#1605).
        _scrubFrame = fn.constantTime() || fn.scrubFrame();
        if (fn.constantTime())
            {
            cur = (cur + (u32)7) & ~(u32)7;
            _ditOff = cur;
            cur = cur + (u32)8;
            }
        _valueSlotEnd = cur;                   // the save area, if any, starts here
        _frame = (cur + (u32)15) & ~(u32)15;   // the stack stays 16-aligned
    }

    void noteDefs(Array* list)
    {
        for (u32 i = (u32)0; i < list.count(); i = i + (u32)1)
            noteDef((IRInsn*)list.get(i));
    }

    void noteDef(IRInsn* n)
    {
        if (n.res() != (IRValue*)0) {
            _defOf.set((Hashable*)n.res(), (Object*)n);
            _defSeq.set((Hashable*)n.res(), (Object*)Number.with(_defSeq.count() + (u32)1));
        }
        for (u32 i = (u32)0; i < n.ops().count(); i = i + (u32)1) {
            IROperand* o = (IROperand*)n.ops().get(i);
            if (o.kind() != (u8)OPK_USE || o.val() == (IRValue*)0) continue;
            Object* c = _useCount.get((Hashable*)o.val());
            u32 v = c == (Object*)0 ? (u32)0 : ((Number*)c).asU32();
            _useCount.set((Hashable*)o.val(), (Object*)Number.with((i32)(v + (u32)1)));
        }
    }

    u32 useCountOf(IRValue* v)
    {
        Object* c = _useCount.get((Hashable*)v);
        return c == (Object*)0 ? (u32)0 : ((Number*)c).asU32();
    }

    static bool inMap(Map* m, IRValue* v)
    { return m.get((Hashable*)v) != (Object*)0; }

    // Membership in a set kept as a map of value -> value; null is in none.
    static bool inSet(Map* m, IRValue* v)
    { return v != (IRValue*)0 && m.get((Hashable*)v) != (Object*)0; }

    // ── Address folding, and the ICmp/CondBranch fusion ──────────────────
    //
    // A single-use FieldAddr/ElementAddr feeding a scalar Load/Store can be
    // addressed by the ldr/str itself, through the [base, #off] and
    // [base, idx, lsl #s] forms — which saves the separate address op AND the
    // x16 staging move. Aggregates keep the multi-chunk path.
    void computeAddrFold(IRFunc* fn)
    {
        _foldedAddr = new Map();
        _foldInfo = new Map();
        _fusedCmps = new Map();

        // A comparison whose readers are ALL the condition operand of a
        // CondBranch or a Select in its own block fuses: each reader emits the
        // cmp/fcmp itself and reads the flags, so neither the materialised 0/1
        // bool nor the `cmp reg,#0` re-test it needs is emitted at all. One
        // `t < 0.5` in perlin's inner body feeds TWO selects, so allowing only a
        // single reader left half of them paying for it (the reference explains).
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1) {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            Array* conds = new Array();
            IRInsn* t0 = bb.term();
            if (t0 != (IRInsn*)0 && t0.isOp(opCondBranch) && t0.ops().count() >= 1) {
                IROperand* c0 = (IROperand*)t0.ops().get((u32)0);
                if (c0.kind() == (u8)OPK_USE && c0.val() != (IRValue*)0) conds.add((Object*)c0.val());
            }
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1) {
                IRInsn* n = (IRInsn*)bb.insns().get(i);
                if (!n.isOp(opSelect) || n.ops().count() < 1) continue;
                IROperand* c0 = (IROperand*)n.ops().get((u32)0);
                if (c0.kind() == (u8)OPK_USE && c0.val() != (IRValue*)0) conds.add((Object*)c0.val());
            }
            for (u32 ci = (u32)0; ci < conds.count(); ci = ci + (u32)1) {
                IRValue* cv = (IRValue*)conds.get(ci);
                Object* d = _defOf.get((Hashable*)cv);
                if (d == (Object*)0) continue;
                IRInsn* cmp = (IRInsn*)d;
                if (!cmp.isOp(opICmp) && !cmp.isOp(opFCmp)) continue;
                if (cmp.res() == (IRValue*)0) continue;
                if (!listContains(bb.insns(), cmp)) continue;
                // Every reference to it in this block must be one of those
                // select conditions, and there must be no reference anywhere
                // else. A branch's condition is the terminator, so a comparison
                // read by a branch lands on zero in-block references.
                u32 inBlock = (u32)0;
                bool allConds = true;
                for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1) {
                    IRInsn* n = (IRInsn*)bb.insns().get(i);
                    for (u32 k = (u32)0; k < n.ops().count(); k = k + (u32)1) {
                        IROperand* o = (IROperand*)n.ops().get(k);
                        if (o.kind() != (u8)OPK_USE || o.val() != cv) continue;
                        if (!(k == 0 && n.isOp(opSelect))) allConds = false;
                        inBlock = inBlock + (u32)1;
                    }
                }
                u32 all = useCountOf(cv);
                if (allConds && all == inBlock && inBlock > (u32)0)
                    _fusedCmps.set((Hashable*)cv, (Object*)cmp);        // selects only
                else if (all == (u32)1 && inBlock == (u32)0)
                    _fusedCmps.set((Hashable*)cv, (Object*)cmp);        // the terminator's
                // A terminator's FCmp takes its own path in emitCondBranch: no
                // zero test, and its inverse by condition code (invertCond),
                // not by negating the predicate.
            }
        }

        // A branch on one bit, `(x & 2^k) == 0` or `!= 0`, is tbz/tbnz on x: the
        // And and its compare go (gcc's form for perlin's hash bits, #22). x is
        // read at the branch, so the liveness pass extends it there
        // (noteOperands below); where phi copies stand in the way the branch
        // is `tst` and a flag test instead (emitCondBranch).
        _bitTests = new Map();
        _btAnds = new Map();
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1) {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            IRInsn* bt = bb.term();
            if (bt == (IRInsn*)0 || !bt.isOp(opCondBranch) || bt.ops().count() < 3) continue;
            IROperand* bc = (IROperand*)bt.ops().get((u32)0);
            if (bc.kind() != (u8)OPK_USE || bc.val() == (IRValue*)0 || !inMap(_fusedCmps, bc.val())) continue;
            IRInsn* cmp = (IRInsn*)_fusedCmps.get((Hashable*)bc.val());
            if (!cmp.isOp(opICmp) || cmp.pred() == (String*)0) continue;
            if (!cmp.pred().equals(String.withCString("EQ")) && !cmp.pred().equals(String.withCString("NE"))) continue;
            IROperand* zv = icmpZeroTestValue(cmp);
            if (zv == (IROperand*)0 || zv.kind() != (u8)OPK_USE || zv.val() == (IRValue*)0) continue;
            if (useCountOf(zv.val()) != (u32)1) continue;
            Object* ad = _defOf.get((Hashable*)zv.val());
            if (ad == (Object*)0) continue;
            IRInsn* an = (IRInsn*)ad;
            if (!an.isOp(opAnd) || an.ops().count() != 2 || an.res() == (IRValue*)0) continue;
            if (!listContains(bb.insns(), an)) continue;
            u32 w = bitTestWidth(an.res().ty());
            if (w == (u32)0) continue;
            i32 k = (i32)-1;
            IROperand* x = (IROperand*)0;
            for (u32 q = (u32)0; q < (u32)2; q = q + (u32)1) {
                i32 kk = powerOfTwoBit((IROperand*)an.ops().get(q));
                if (kk >= (i32)0 && k < (i32)0) { k = kk; x = (IROperand*)an.ops().get((u32)1 - q); }
            }
            if (k < (i32)0 || (u32)k >= w || x == (IROperand*)0 || x.kind() != (u8)OPK_USE || x.val() == (IRValue*)0) continue;
            if (CgCommon.isFloatTy(opType(x))) continue;
            _bitTests.set((Hashable*)bc.val(), (Object*)an);
            _btAnds.set((Hashable*)an.res(), (Object*)an);
        }

        // A short-circuit `&&` fuses as well. If-conversion turns `if (a && b)`
        // into And(c1, c2) - every `while (i < n && a[i] != x)`, mandelbrot's
        // escape header included - and the And is then materialised with
        // and/uxtb and tested with cmp #0 on top of both comparisons' own csets.
        // Decided HERE, not at the branch: emission runs in program order, so
        // the And and both csets are already out by the time the branch is
        // reached (the reference explains).
        _fusedAnds = new Map();
        _fusedOrs = new Map();
        for (u32 ab = (u32)0; ab < fn.blocks().count(); ab = ab + (u32)1) {
            IRBlock* abb = (IRBlock*)fn.blocks().get(ab);
            IRInsn* at = abb.term();
            if (at == (IRInsn*)0 || !at.isOp(opCondBranch) || at.ops().count() < 3) continue;
            IROperand* ac = (IROperand*)at.ops().get((u32)0);
            if (ac.kind() != (u8)OPK_USE || ac.val() == (IRValue*)0) continue;
            Object* ad = _defOf.get((Hashable*)ac.val());
            IRInsn* an = ad != (Object*)0 ? (IRInsn*)ad : (IRInsn*)0;
            bool isOr = an != (IRInsn*)0 && an.isOp(opOr);
            if (an == (IRInsn*)0 || (!an.isOp(opAnd) && !isOr) || an.res() == (IRValue*)0) continue;
            if (!IRType.is(an.res().ty(), tyBool)) continue;
            if (!listContains(abb.insns(), an)) continue;
            if (useCountOf(ac.val()) != (u32)1) continue;
            if (an.ops().count() < (u32)2) continue;
            IRInsn* d1 = (IRInsn*)0;
            IRInsn* d2 = (IRInsn*)0;
            bool aok = true;
            for (u32 k = (u32)0; k < (u32)2; k = k + (u32)1) {
                IROperand* o = (IROperand*)an.ops().get(k);
                if (o.kind() != (u8)OPK_USE || o.val() == (IRValue*)0) { aok = false; break; }
                Object* dd = _defOf.get((Hashable*)o.val());
                IRInsn* d = dd != (Object*)0 ? (IRInsn*)dd : (IRInsn*)0;
                bool isCmp = d != (IRInsn*)0
                          && (d.isOp(opICmp) || d.isOp(opFCmp));
                if (!isCmp || d.res() == (IRValue*)0 || !listContains(abb.insns(), d)
                 || useCountOf(o.val()) != (u32)1) { aok = false; break; }
                if (k == (u32)0) d1 = d; else d2 = d;
            }
            if (!aok) continue;
            Array* pair = new Array();
            pair.add((Object*)d1);
            pair.add((Object*)d2);
            if (isOr) _fusedOrs.set((Hashable*)ac.val(), (Object*)pair);
            else _fusedAnds.set((Hashable*)ac.val(), (Object*)pair);
            _fusedCmps.set((Hashable*)d1.res(), (Object*)d1);
            _fusedCmps.set((Hashable*)d2.res(), (Object*)d2);
        }

        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1) {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1) {
                IRInsn* n = (IRInsn*)bb.insns().get(i);
                u16 op = n.opc();
                bool isLoad = op == opLoad
                           || op == opLoadVolatile;
                bool isStore = op == opStore
                            || op == opStoreVolatile;
                // A Store whose value is a single-use integer Const #0 stores the
                // zero register directly, so the const's mov/extend/spill goes
                // away. A multi-use zero still stores wzr but keeps its def.
                if (isStore && n.ops().count() >= (u32)3) {
                    IROperand* vo = (IROperand*)n.ops().get((u32)1);
                    if (isIntZeroConst(vo) && useCountOf(vo.val()) == (u32)1)
                        _foldedAddr.set((Hashable*)vo.val(), (Object*)vo.val());
                }
                // Bug 070: a 128-bit vector load/store whose address is
                // ElementAddr(base, CONSTANT index) — a pointer-IV unrolled
                // copy's `p + k*vw` — folds the byte offset into the
                // `ldr/str q, [base, #imm]` immediate. The scaled-immediate
                // range is its own: a multiple of 16, up to 65520, NOT the
                // scalar accessWidth rule (which caps at 8 and would reject
                // every offset above 32760).
                //
                // Only the DECISION was missing: vecAddrOperand already asks
                // _foldInfo and defers to foldedAddrOperand, so the emit side
                // has always been able to write this form.
                if (op == opVLoad
                 || op == opVStore) {
                    if (n.ops().count() < (u32)1) continue;
                    IROperand* vp = (IROperand*)n.ops().get((u32)0);
                    if (vp.kind() != (u8)OPK_USE || vp.val() == (IRValue*)0) continue;
                    if (useCountOf(vp.val()) != (u32)1) continue;
                    Object* vd = _defOf.get((Hashable*)vp.val());
                    if (vd == (Object*)0) continue;
                    IRInsn* ea = (IRInsn*)vd;
                    if (!ea.isOp(opElementAddr)) continue;
                    if (ea.res() == (IRValue*)0 || ea.ops().count() < (u32)2) continue;
                    i32 vk = (i32)0;
                    if (!constIndex(ea, &vk) || vk < (i32)0) continue;
                    u32 voff = (u32)vk * elemSize(ea);
                    // A half vector (a 16-bit float map's, P1) is a d register.
                    u32 accV = vecAccessBytes(n);
                    if (voff % accV != (u32)0 || voff > (u32)4095 * accV) continue;
                    _foldInfo.set((Hashable*)vp.val(), (Object*)ea);
                    _foldedAddr.set((Hashable*)ea.res(), (Object*)ea.res());
                    continue;
                }
                if (!isLoad && !isStore) continue;
                if (isLoad && (n.ops().count() < (u32)2 || n.res() == (IRValue*)0)) continue;
                if (isStore && n.ops().count() < (u32)3) continue;
                String* xfer = isLoad ? n.res().ty()
                                      : argType((IROperand*)n.ops().get((u32)1));
                if (isAggTy(xfer)) continue;              // the multi-chunk path
                IROperand* ptr = (IROperand*)n.ops().get((u32)0);
                if (ptr.kind() != (u8)OPK_USE || ptr.val() == (IRValue*)0) continue;
                if (useCountOf(ptr.val()) != (u32)1) continue;
                Object* ad = _defOf.get((Hashable*)ptr.val());
                if (ad == (Object*)0) continue;
                IRInsn* a = (IRInsn*)ad;
                if (a.res() == (IRValue*)0 || a.ops().count() < (u32)2) continue;
                u32 w = accessWidth(xfer);
                if (a.isOp(opElementAddr)) {
                    // The register-offset form needs a power-of-two element no
                    // wider than 8 whose scale equals the transfer size — the
                    // plain array case.
                    u32 es = elemSize(a);
                    if (es == (u32)0 || (es & (es - (u32)1)) != (u32)0) continue;
                    if (es > (u32)8 || es != w) continue;
                    _foldInfo.set((Hashable*)ptr.val(), (Object*)a);
                    _foldedAddr.set((Hashable*)a.res(), (Object*)a.res());
                } else if (a.isOp(opFieldAddr)) {
                    u32 off = fieldByteOffset(a);
                    // The scaled unsigned-immediate field: a multiple of the
                    // access width whose quotient fits 12 bits.
                    if (w == (u32)0 || off % w != (u32)0 || off / w > (u32)4095) continue;
                    _foldInfo.set((Hashable*)ptr.val(), (Object*)a);
                    _foldedAddr.set((Hashable*)a.res(), (Object*)a.res());
                }
            }
        }
    }

    // The transfer size a scalar access uses.
    static u32 accessWidth(String* t)
    {
        if (t == (String*)0) return (u32)1;
        if (needsXReg(t) || width(t) >= (u32)8) return (u32)8;
        if (width(t) >= (u32)4) return (u32)4;
        if (width(t) == (u32)2) return (u32)2;
        return (u32)1;
    }

    static bool listContains(Array* list, IRInsn* n)
    {
        for (u32 i = (u32)0; i < list.count(); i = i + (u32)1)
            if ((IRInsn*)list.get(i) == n) return true;
        return false;
    }

    // Materialise a folded Load/Store's base (and, for an ElementAddr, its
    // index) and return the fused addressing operand. The base lands in x16 or
    // its home; the index extends in place out of w17 or its home. Callers must
    // keep x16/x17 off the value/dest register when a fold is live.
    String* foldedAddrOperand(IRInsn* n)
    {
        IROperand* ptr = (IROperand*)n.ops().get((u32)0);
        IRInsn* a = (IRInsn*)_foldInfo.get((Hashable*)ptr.val());
        String* base = operandReg((IROperand*)a.ops().get((u32)0), String.withCString("x16"));
        if (a.isOp(opFieldAddr)) {
            String* o = String.withCString("[");
            o.appendFormat("%s, #%lu]", base.cString(), fieldByteOffset(a));
            return o;
        }
        // A constant index addresses by immediate — the unrolled pointer-IV
        // copy's [p, #k*scale] — but only inside the access's scaled range;
        // otherwise the extended-register form below, which has no such limit.
        i32 k = (i32)0;
        if (constIndex(a, &k) && k >= (i32)0) {
            u32 off = (u32)k * elemSize(a);
            // A vector access transfers 16 bytes and has its own immediate
            // range (multiple of 16, <= 65520). Running it through the scalar
            // accessWidth — which caps at 8 — would refuse every offset above
            // 32760 that computeAddrFold had already accepted, quietly costing
            // the fold and leaving exactly the diff bug 070 was about.
            bool isVec = n.isOp(opVLoad)
                      || n.isOp(opVStore);
            u32 accW = isVec ? vecAccessBytes(n)
                             : accessWidth(n.isOp(opStore)
                                || n.isOp(opStoreVolatile)
                                   ? argType((IROperand*)n.ops().get((u32)1))
                                   : n.res().ty());
            // 4095 covers both: the scalar scaled-immediate limit, and the
            // vector one (65520 / 16 is exactly 4095).
            if (accW != (u32)0 && off % accW == (u32)0 && off / accW <= (u32)4095) {
                String* o = String.withCString("[");
                o.appendFormat("%s, #%lu]", base.cString(), off);
                return o;
            }
        }
        // The extended-register form widens the 32-bit index in place, so a
        // homed index is read straight from its register with no staging move.
        // A SIGNED index must SIGN-extend: uxtw would turn −4 into +0xFFFC and
        // address a wild page. A 64-BIT index is already address-width — its
        // home view is an X register, and uxtw/sxtw are W-only forms (blewit
        // finding #8) — so it takes the lsl form whole.
        IROperand* io = (IROperand*)a.ops().get((u32)1);
        bool idx64 = io.kind() == (u8)OPK_USE && io.val() != (IRValue*)0
                  && needsXReg(io.val().ty());
        String* idx = operandReg(io, String.withCString(idx64 ? "x17" : "w17"));
        bool sgn = io.kind() == (u8)OPK_USE && io.val() != (IRValue*)0
                && isSignedTy(io.val().ty());
        u32 es = elemSize(a);
        u32 shift = (u32)0;
        for (u32 v = es; v > (u32)1; v = v >> (u32)1) shift = shift + (u32)1;
        String* o = String.withCString("[");
        o.appendFormat("%s, %s, %s #%lu]", base.cString(), idx.cString(),
                       idx64 ? "lsl" : (sgn ? "sxtw" : "uxtw"), shift);
        return o;
    }

    // The 065 walk: first sighting wins, nulls are not values, and a value is
    // enrolled exactly once. `blockInsns` is the original's `all` array — phis,
    // then instructions, then the terminator — so the two traversals visit the
    // same things in the same order.
    Array* blockInsns(IRBlock* bb)
    {
        Array* all = new Array();
        for (u32 i = (u32)0; i < bb.phis().count(); i = i + (u32)1)
            all.add(bb.phis().get(i));
        for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
            all.add(bb.insns().get(i));
        if (bb.term() != (IRInsn*)0) all.add((Object*)bb.term());
        return all;
    }

    void seeVal(Array* into, Map* seen, IRValue* v)
    {
        if (v == (IRValue*)0) return;
        if (seen.get((Hashable*)v) != (Object*)0) return;
        seen.set((Hashable*)v, (Object*)v);
        into.add((Object*)v);
    }

    void seeResults(Array* into, Map* seen, Array* list)
    {
        for (u32 i = (u32)0; i < list.count(); i = i + (u32)1) {
            IRInsn* n = (IRInsn*)list.get(i);
            seeVal(into, seen, n.res());
            // The memory token is a SECOND result, printed like one. Omitting
            // it drops LIVE ids and shrinks the frame.
            seeVal(into, seen, n.memRes());
        }
    }

    void seeUses(Array* into, Map* seen, Array* list)
    {
        for (u32 i = (u32)0; i < list.count(); i = i + (u32)1) {
            IRInsn* n = (IRInsn*)list.get(i);
            for (u32 j = (u32)0; j < n.ops().count(); j = j + (u32)1) {
                IROperand* o = (IROperand*)n.ops().get(j);
                if (o.kind() == (u8)OPK_USE) seeVal(into, seen, o.val());
            }
        }
    }

    u32 slotsFor(Array* vals, u32 cur)
    {
        for (u32 i = (u32)0; i < vals.count(); i = i + (u32)1)
            cur = noteSlot((IRValue*)vals.get(i), cur);
        return cur;
    }

    u32 slotsForInsns(Array* list, u32 cur)
    {
        for (u32 i = (u32)0; i < list.count(); i = i + (u32)1)
            cur = slotsForInsn((IRInsn*)list.get(i), cur);
        return cur;
    }

    u32 slotsForInsn(IRInsn* n, u32 cur)
    {
        if (n.res() != (IRValue*)0)    cur = noteSlot(n.res(), cur);
        if (n.memRes() != (IRValue*)0) cur = noteSlot(n.memRes(), cur);
        return cur;
    }

    u32 noteSlot(IRValue* v, u32 cur)
    {
        if (v == (IRValue*)0) return cur;
        if (_slot.get((Hashable*)v) != (Object*)0) return cur;
        _slot.set((Hashable*)v, (Object*)Number.withU32(cur));
        u32 w = (u32)8;
        if (isAggTy(v.ty())) {
            u32 a = aggSize(layoutOf(v.ty()));
            w = (a + (u32)7) & ~(u32)7;
            if (w < (u32)8) w = (u32)8;
        }
        return cur + w;
    }

    u32 slotOf(IRValue* v)
    {
        Object* o = _slot.get((Hashable*)v);
        return o == (Object*)0 ? (u32)0 : ((Number*)o).asU32();
    }
}
